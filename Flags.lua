local _, ns = ...
local L = ns.L

ns.REASONS = {
    kick = L["summon-kicked"],
    disband = L["disbanded after summons"],
    manual = L["flagged by hand"],
}

ns.MAX_INCIDENTS = 10

local function addIncident(r, inc)
    if type(inc) ~= "table" then return end
    local list = type(r.incidents) == "table" and r.incidents or {}
    list[#list + 1] = inc
    while #list > ns.MAX_INCIDENTS do table.remove(list, 1) end
    r.incidents = list
end

local function upsert(store, key, rec)
    local old = store[key]
    local inc = rec.incident
    rec.incident = nil
    if old then
        old.times = (old.times or 1) + 1
        old.when = rec.when or time()
        old.summons = (old.summons or 0) + (rec.summons or 0)
        local fresh = rec.source == "you" and old.source ~= "you"
        for _, f in ipairs({ "name", "guild", "guildKey", "zone", "kind", "reason", "note", "source", "class", "by" }) do
            if rec[f] ~= nil and rec[f] ~= "" then old[f] = rec[f] end
        end
        if fresh then
            old.private = rec.private
        else
            old.private = (old.private and rec.private) or nil
        end
        addIncident(old, inc)
        return old
    end
    rec.times = 1
    rec.when = rec.when or time()
    rec.incidents = nil
    addIncident(rec, inc)
    store[key] = rec
    return rec
end

function ns.NoteGrouped(key, guildKey)
    local now = time()
    if key then ns.db.seen[key] = now end
    if guildKey then ns.db.seenGuilds[guildKey] = now end
end

function ns.GroupedRecently(key, isGuild)
    local t = key and (isGuild and ns.db.seenGuilds or ns.db.seen)[key]
    return t ~= nil and time() - t <= ns.LIMITS.groupedDays * 86400
end

local PRIVATE_NOTE = L[" Only you will see it: you haven't been in a group with %s in the last %d days, so it isn't shared."]

function ns.FlagPlayer(key, rec, quiet)
    if not key then return end
    if rec.source == "you" then
        rec.private = not ns.GroupedRecently(key) or nil
        rec.class = rec.class or ns.playerClass
        rec.by = rec.by or ns.playerKey
    end
    local r = upsert(ns.db.players, key, rec)
    ns.Fire("FLAGS_CHANGED")
    if rec.source == "you" then ns.Fire("FLAG_ADDED", "P", key, r) end
    if not quiet then
        local msg = (L["Flagged %s%s."]):format(r.name or key, r.guild and (" <" .. r.guild .. ">") or "")
        if r.private then msg = msg .. PRIVATE_NOTE:format("them", ns.LIMITS.groupedDays) end
        ns.Print(msg)
    end
    return r
end

function ns.FlagGuild(key, rec, quiet)
    if not key then return end
    if rec.source == "you" then
        rec.private = not ns.GroupedRecently(key, true) or nil
        rec.class = rec.class or ns.playerClass
        rec.by = rec.by or ns.playerKey
    end
    local r = upsert(ns.db.guilds, key, rec)
    ns.Fire("FLAGS_CHANGED")
    if rec.source == "you" then ns.Fire("FLAG_ADDED", "G", key, r) end
    if not quiet then
        local msg = (L["Flagged guild <%s>."]):format(r.name or key)
        if r.private then msg = msg .. PRIVATE_NOTE:format(L["a member"], ns.LIMITS.groupedDays) end
        ns.Print(msg)
    end
    return r
end

local function unflag(store, kind, key)
    local old = key and store[key]
    if not old then return false end
    store[key] = nil
    ns.Fire("FLAGS_CHANGED")
    if old.source == "you" then ns.Fire("FLAG_REMOVED", kind, key, old) end
    return true
end
function ns.UnflagPlayer(key) return unflag(ns.db.players, "P", key) end
function ns.UnflagGuild(key) return unflag(ns.db.guilds, "G", key) end

function ns.ReportExpired(day)
    local days = ns.db.settings.communityExpiryDays or 0
    return days > 0 and (tonumber(day) or 0) < ns.Today() - days
end

function ns.ReportUsable(reporter, r)
    local db = ns.db
    if db.distrust[reporter] or ns.ReportExpired(r.d) then return false end
    if r.rl and (not db.settings.acceptRelays or db.distrust[r.rl]) then return false end
    return true
end

local KNOWN_CHANNELS = { GUILD = true, PARTY = true, RAID = true, INSTANCE_CHAT = true }

function ns.Community(bucket, key)
    local reports = key and ns.db.community[bucket][key]
    local n, total, relayed, trusted, latest = 0, 0, 0, false, nil
    local sources = {}
    if reports then
        local cap = ns.LIMITS.countCap
        for reporter, r in pairs(reports) do
            if ns.ReportUsable(reporter, r) then
                n = n + 1
                total = total + math.min(r.c or 1, cap)
                if r.rl then relayed = relayed + 1 end
                local src = r.rl or reporter
                sources[src] = sources[src] or KNOWN_CHANNELS[r.ch or r.via] or ns.db.seen[src] ~= nil
                if r.via == "GUILD" and not r.rl and ns.db.settings.trustGuildmates then trusted = true end
                if not latest or (r.d or 0) > (latest.d or 0) then latest = r end
            end
        end
    end
    local nSources, nKnown = 0, 0
    for _, known in pairs(sources) do
        nSources = nSources + 1
        if known then nKnown = nKnown + 1 end
    end
    local st = ns.db.settings
    local shown = n > 0 and (trusted or nKnown >= st.communityThreshold
        or (st.countStrangers and nSources >= st.strangerThreshold))
    return n, shown, latest, total, relayed
end

function ns.Status(playerKey, guildKey)
    local s = {}
    if playerKey then
        s.player = ns.db.players[playerKey]
        s.cPlayer, s.cPlayerShown, s.cPlayerLatest, s.cPlayerTotal, s.cPlayerRelayed = ns.Community("players", playerKey)
        if not guildKey then
            guildKey = (s.player and s.player.guildKey) or (s.cPlayerLatest and s.cPlayerLatest.g) or nil
        end
    end
    if guildKey then
        s.guildKey = guildKey
        s.guild = ns.db.guilds[guildKey]
        s.cGuild, s.cGuildShown, s.cGuildLatest, s.cGuildTotal = ns.Community("guilds", guildKey)
    end
    s.flagged = (s.player or s.guild or s.cPlayerShown or s.cGuildShown) and true or false
    return s
end

local function plural(n, word)
    if ns.LocalPlural then return ns.LocalPlural(n, word) end
    return n .. " " .. word .. (n == 1 and "" or "s")
end
ns.Plural = plural

function ns.ClassName(token)
    local name = LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[token] or token
    return tostring(name or "?"):lower()
end

function ns.ReporterClasses(bucket, key)
    local counts, order = {}, {}
    for reporter, r in pairs(key and ns.db.community[bucket][key] or {}) do
        if r.cl and ns.ReportUsable(reporter, r) then
            if not counts[r.cl] then counts[r.cl], order[#order + 1] = 0, r.cl end
            counts[r.cl] = counts[r.cl] + 1
        end
    end
    if #order == 0 then return nil end
    table.sort(order, function(a, b)
        if (a == "WARLOCK") ~= (b == "WARLOCK") then return a == "WARLOCK" end
        if counts[a] ~= counts[b] then return counts[a] > counts[b] end
        return a < b
    end)
    local parts = {}
    for i, cl in ipairs(order) do parts[i] = plural(counts[cl], ns.ClassName(cl)) end
    return table.concat(parts, ", ")
end

local function tally(total, members, mine)
    if mine and members == 1 then
        return L["reported only by you"] .. (total > 1 and (" (" .. plural(total, "report") .. L[" in all)"]) or "")
    end
    return (L["reported by %s%s (%s in all)"]):format(plural(members, "union member"),
        mine and L[", you included"] or "", plural(total, "report"))
end

local function yours(p, name)
    local times = p.times or 1
    return ("%s %s (%s%s)"):format(name and (L["You reported "] .. name) or L["you reported them"],
        times > 1 and (times .. L[" times, last on "] .. ns.TimeText(p.when)) or (L["on "] .. ns.TimeText(p.when)),
        ns.REASONS[p.kind] or p.kind or L["flagged"], (p.summons or 0) > 0 and (", " .. p.summons .. L[" summons"]) or "")
end

function ns.Describe(s, who)
    local parts, cap = {}, ns.LIMITS.countCap
    local p, g = s.player, s.guild
    if s.cPlayerShown then
        local total, members = s.cPlayerTotal or s.cPlayer, s.cPlayer
        if p then total, members = total + math.min(p.times or 1, cap), members + 1 end
        parts[#parts + 1] = (who and (who .. L[" has been "]) or "") .. tally(total, members, p ~= nil)
    end
    if p then parts[#parts + 1] = yours(p, #parts == 0 and who or nil) end
    if g or s.cGuildShown then
        local total, members = 0, 0
        if s.cGuildShown then total, members = s.cGuildTotal or s.cGuild, s.cGuild end
        if g then total, members = total + math.min(g.times or 1, cap), members + 1 end
        local name = (g and g.name) or (s.cGuildLatest and s.cGuildLatest.n) or s.guildKey
        local owner = (#parts == 0 and who) and (who .. L["'s"]) or L["their"]
        parts[#parts + 1] = (L["%s guild <%s> has been %s"]):format(owner, name, tally(total, members, g ~= nil))
    end
    return table.concat(parts, "; ")
end

function ns.Alert(msg)
    ns.Print("|cffff5050" .. msg .. "|r")
    if RaidNotice_AddMessage and RaidWarningFrame and ChatTypeInfo and ChatTypeInfo.RAID_WARNING then
        RaidNotice_AddMessage(RaidWarningFrame, "Summoners Union: " .. msg, ChatTypeInfo.RAID_WARNING)
    end
    if PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then PlaySound(SOUNDKIT.RAID_WARNING) end
end

ns.On("PARTY_INVITE_REQUEST", function(inviter)
    if not ns.db.settings.warnOnInvite or not inviter or ns.IsSecret(inviter) then return end
    local key, display = ns.PlayerKey(inviter)
    local s = ns.Status(key)
    if not s.flagged then return end
    ns.Alert((L["Watch out: %s invited you to a group. %s."]):format(display, ns.Describe(s, display)))
    if ns.db.settings.autoDecline then
        DeclineGroup()
        if StaticPopup_Hide then StaticPopup_Hide("PARTY_INVITE") end
        ns.Print(L["Invite declined automatically (/su set autodecline off to stop this)."])
    end
end)

local warnedPlayers, warnedGuilds = {}, {}
local function scanGroup()
    if not IsInGroup() then
        warnedPlayers, warnedGuilds = {}, {}
        return
    end
    if not ns.db.settings.warnInGroup then return end
    for _, unit in ipairs(ns.GroupUnits()) do
        local key, display = ns.UnitKey(unit)
        if key and key ~= ns.playerKey and not warnedPlayers[key] then
            local gkey = ns.UnitGuild(unit)
            local s = ns.Status(key, gkey)
            local personal = s.player or s.cPlayerShown
            local guildOnly = not personal and (s.guild or s.cGuildShown)
            if personal or (guildOnly and not warnedGuilds[gkey]) then
                warnedPlayers[key] = true
                if gkey then warnedGuilds[gkey] = true end
                local lead = UnitIsGroupLeader(unit) and L[" (group leader)"] or ""
                ns.Alert((L["Watch out: %s%s is in your group. %s."]):format(display, lead, ns.Describe(s, display)))
            end
        end
    end
end
ns.On("GROUP_ROSTER_UPDATE", scanGroup)
ns.OnReady(scanGroup)

function ns.Prune()
    local db = ns.db
    local reportsRemoved, flagsRemoved = 0, 0
    local kept = {}
    for _, bucket in ipairs({ "players", "guilds" }) do
        local all = db.community[bucket]
        for key, reports in pairs(all) do
            for reporter, r in pairs(reports) do
                if ns.ReportExpired(r.d) then
                    reports[reporter] = nil
                    reportsRemoved = reportsRemoved + 1
                else
                    kept[#kept + 1] = { all, key, reporter, r }
                end
            end
            if next(reports) == nil then all[key] = nil end
        end
    end
    if #kept > ns.LIMITS.total then
        table.sort(kept, function(a, b)
            if (a[4].rl ~= nil) ~= (b[4].rl ~= nil) then return a[4].rl ~= nil end
            return (a[4].d or 0) < (b[4].d or 0)
        end)
        while #kept > ns.LIMITS.total do
            local k = table.remove(kept, 1)
            k[1][k[2]][k[3]] = nil
            if next(k[1][k[2]]) == nil then k[1][k[2]] = nil end
            reportsRemoved = reportsRemoved + 1
        end
    end
    local counts, relays = {}, {}
    for _, k in ipairs(kept) do
        counts[k[3]] = (counts[k[3]] or 0) + 1
        if k[4].rl then relays[k[4].rl] = (relays[k[4].rl] or 0) + 1 end
    end
    db.reporterCounts, db.relayCounts = counts, relays

    for id, day in pairs(db.retracted) do
        if ns.ReportExpired(day) then db.retracted[id], db.withdrawalRev[id], db.retractedBy[id] = nil, nil, nil end
    end
    local today = ns.Today()
    for k in pairs(db.filed) do
        local day = tonumber(k:match("|(%d+)$"))
        if not day or day < today - 1 then db.filed[k] = nil end
    end
    local cutoff = time() - ns.LIMITS.seenDays * 86400
    for _, seen in ipairs({ db.seen, db.seenGuilds }) do
        for k, t in pairs(seen) do
            if t < cutoff then seen[k] = nil end
        end
    end

    local days = db.settings.flagExpiryDays or 0
    if days > 0 then
        local cutoff = time() - days * 86400
        for _, store in ipairs({ db.players, db.guilds }) do
            for key, r in pairs(store) do
                if (r.when or 0) < cutoff then
                    store[key] = nil
                    flagsRemoved = flagsRemoved + 1
                end
            end
        end
        if flagsRemoved > 0 then
            ns.Print((L["Forgot %d flag(s) older than %d days (/su set flagexpiry 0 keeps them forever)."]):format(flagsRemoved, days))
        end
    end
    if reportsRemoved > 0 or flagsRemoved > 0 then ns.Fire("FLAGS_CHANGED") end
    return reportsRemoved, flagsRemoved
end
ns.OnReady(ns.Prune)

local function byFirstName(name)
    if ns.HomeRealm() ~= "" or name:find("[%-%s]") then return {} end
    local prefix = ns.PlayerKey(name)
    local found, list = {}, {}
    local function add(key, display)
        if key and key ~= ns.playerKey and not found[key] and key:sub(1, #prefix) == prefix then
            found[key] = true
            list[#list + 1] = { key, display or ns.DisplayName(key) }
        end
    end
    for _, unit in ipairs(ns.GroupUnits()) do add(ns.UnitKey(unit)) end
    if #list == 0 then
        for key in pairs(ns.db.seen) do
            if ns.GroupedRecently(key) then add(key) end
        end
    end
    table.sort(list, function(a, b) return a[1] < b[1] end)
    return list
end

local function resolvePlayer(rest, exact)
    local name, reason = ns.Trim(rest):match("^(%S+)%s*(.-)$")
    if name then
        local key, display = ns.PlayerKey(name)
        local matches = (exact and ns.db.players[key]) and {} or byFirstName(name)
        if #matches > 1 then
            local names = {}
            for i, m in ipairs(matches) do names[i] = m[2] end
            ns.Print((L["You've grouped with more than one %s: %s. Which one? Type it as First-Last."]):format(
                display, table.concat(names, ", ")))
            return false
        elseif #matches == 1 then
            key, display = matches[1][1], matches[1][2]
        end
        for _, unit in ipairs(ns.GroupUnits()) do
            if ns.UnitKey(unit) == key then
                local gk, gn = ns.UnitGuild(unit)
                return key, display, gk, gn, reason
            end
        end
        if UnitExists("target") and ns.UnitKey("target") == key then
            local gk, gn = ns.UnitGuild("target")
            return key, display, gk, gn, reason
        end
        return key, display, nil, nil, reason
    end
    if UnitExists("target") and UnitIsPlayer("target") then
        local key, display = ns.UnitKey("target")
        local gk, gn = ns.UnitGuild("target")
        return key, display, gk, gn, ""
    end
end

local function resolveGuild(rest)
    rest = ns.Trim(rest)
    if rest ~= "" then
        local g, realm = rest:match("^(.-)@(.+)$")
        return ns.GuildKey(g or rest, realm)
    end
    if UnitExists("target") then return ns.UnitGuild("target") end
end

function ns.FlagByHand(key, display, gk, gn, reason)
    return ns.FlagPlayer(key, {
        name = display, guildKey = gk, guild = gn, kind = "manual", summons = 0, source = "you",
        reason = (reason and reason ~= "" and reason) or nil, zone = GetRealZoneText and GetRealZoneText() or nil,
    })
end

function ns.FlagGuildByHand(gk, gn)
    return ns.FlagGuild(gk, { name = gn, kind = "manual", summons = 0, source = "you" })
end

local function guildOnAnyRealm(key)
    local store = ns.db.guilds
    if store[key] then return key end
    local want, found = key:match("^(.-)@"), nil
    for k in pairs(store) do
        if k:match("^(.-)@") == want then
            if found then return nil, true end
            found = k
        end
    end
    return found
end

function ns.SlashFlag(rest)
    local key, display, gk, gn, reason = resolvePlayer(rest)
    if key == false then return end
    if not key then
        ns.Print(L["Usage: /su flag <name> [reason], or target the player first. Two part names go as First-Last."])
        return
    end
    ns.FlagByHand(key, display, gk, gn, reason)
end

function ns.SlashFlagGuild(rest)
    local gk, gn = resolveGuild(rest)
    if not gk then
        ns.Print(L["Usage: /su flagguild <guild name>, or target a member of the guild."])
        return
    end
    ns.FlagGuildByHand(gk, gn)
end

function ns.SlashUnflag(rest)
    local key, display = resolvePlayer(rest, true)
    if key == false then return end
    if key and ns.UnflagPlayer(key) then
        ns.Print(L["Removed your flag on "] .. display .. ".")
    else
        ns.Print(L["You haven't flagged that player."])
    end
end

function ns.SlashUnflagGuild(rest)
    local gk, gn = resolveGuild(rest)
    local many
    if gk and not rest:find("@", 1, true) then gk, many = guildOnAnyRealm(gk) end
    local rec = gk and ns.db.guilds[gk]
    if rec and ns.UnflagGuild(gk) then
        ns.Print(L["Removed your flag on <"] .. (rec.name or gn) .. ">.")
    elseif many then
        ns.Print(L["You flagged that guild name on more than one realm. Add the realm: /su unflagguild Guild@Realm"])
    else
        ns.Print(L["You haven't flagged that guild."])
    end
end

function ns.SlashCheck(rest)
    local key, display, gk = resolvePlayer(rest, true)
    if key == false then return end
    if not key then
        ns.Print(L["Usage: /su check <name>, or target the player first."])
        return
    end
    local s = ns.Status(key, gk)
    if s.flagged then
        ns.Print(ns.Describe(s, display) .. ".")
        local why = s.player and (s.player.reason or s.player.note)
        if why then ns.Print(L["  Your reason: "] .. why) end
        local classes = ns.ReporterClasses("players", key)
        if classes then ns.Print(L["  Reported by: "] .. classes .. ".") end
        if (s.cPlayerRelayed or 0) > 0 then
            ns.Print((L["  %d of the union reports were passed on by other members rather than sent by the reporter."]):format(s.cPlayerRelayed))
        end
        if s.player and s.player.private then ns.Print(L["  Your flag on them is private (you hadn't grouped with them)."]) end
    elseif (s.cPlayer or 0) > 0 or (s.cGuild or 0) > 0 then
        ns.Print((L["%s: %d report(s) on them and %d on their guild, not enough yet (%d people you know, or %d in all)."]):format(
            display, s.cPlayer or 0, s.cGuild or 0, ns.db.settings.communityThreshold, ns.db.settings.strangerThreshold))
    else
        ns.Print(display .. L[" isn't flagged."])
    end
end

function ns.SlashList()
    local list = {}
    for key, r in pairs(ns.db.players) do list[#list + 1] = { r.when or 0, ("%s%s - %s, %s"):format(r.name or key,
        r.guild and (" <" .. r.guild .. ">") or "", ns.REASONS[r.kind] or r.kind or "", ns.TimeText(r.when)) } end
    for key, r in pairs(ns.db.guilds) do list[#list + 1] = { r.when or 0, (L["guild <%s> - %s, %s"]):format(r.name or key,
        ns.REASONS[r.kind] or r.kind or "", ns.TimeText(r.when)) } end
    table.sort(list, function(a, b) return a[1] > b[1] end)
    if #list == 0 then
        ns.Print(L["You haven't flagged anyone yet."])
        return
    end
    ns.Print((L["%d flag(s), newest first:"]):format(#list))
    for i = 1, math.min(#list, 15) do ns.Print("  " .. list[i][2]) end
    if #list > 15 then ns.Print(L["  ...open /su for the full list."]) end
end

function ns.ImportText(text)
    local list, err = ns.ParseExport(text)
    if not list then return false, err end
    local res = { players = 0, guilds = 0, skipped = 0 }
    for _, e in ipairs(list) do
        local store = e.kind == "P" and ns.db.players or ns.db.guilds
        if store[e.key] then
            res.skipped = res.skipped + 1
        else
            e.rec.source, e.rec.times = "import", 1
            store[e.key] = e.rec
            if e.kind == "P" then res.players = res.players + 1 else res.guilds = res.guilds + 1 end
        end
    end
    ns.Fire("FLAGS_CHANGED")
    return true, res
end

local REPORT_TIPS = {
    L["How to report: right-click their name or portrait, choose Report, pick the closest category and paste the lines above in the comment."],
    L["Code of Conduct: https://us.support.blizzard.com/en/help/article/42673"],
    L["How to report a player: https://battle.net/support/article/99516"],
    L["Only report what you saw yourself. Blizzard penalizes false reports."],
}

local function incidentLine(inc)
    local n = tonumber(inc.summons) or 0
    local what = inc.kind == "disband" and L["disbanded the group"] or L["removed me from the group"]
    local later = ""
    if tonumber(inc.lastSummon) and tonumber(inc.when) then
        local mins = math.max(0, math.floor((inc.when - inc.lastSummon) / 60))
        later = mins == 0 and L[" less than a minute later"] or (" " .. mins .. L[" min later"])
    end
    local zone = (inc.zone and inc.zone ~= "") and (" " .. inc.zone) or ""
    if ns.LocalIncident then return ns.LocalIncident(inc, n, later, zone) end
    return (L["%s%s: I summoned %s for them, then they %s%s."]):format(
        ns.TimeText(inc.when), zone, plural(n, "player"), what, later)
end

function ns.ReportDraft(key)
    local r = key and ns.db.players[key]
    if not r then return nil, L["You haven't flagged them."] end
    local list = type(r.incidents) == "table" and r.incidents or {}
    if #list == 0 then
        if r.source ~= "you" then
            return nil, L["This flag came from other players, so there's nothing you saw yourself to report."]
        end
        return nil, L["You flagged them by hand, so there's no recorded summon-kick to report. Only kicks the addon saw after your summons can be drafted."]
    end
    local lines = { L["Summon-kicking: "] .. (r.name or key) }
    for i = #list, math.max(1, #list - 4), -1 do lines[#lines + 1] = incidentLine(list[i]) end
    lines[#lines + 1] = ""
    for _, tip in ipairs(REPORT_TIPS) do lines[#lines + 1] = tip end
    return table.concat(lines, "\n")
end

function ns.HasIncidents(key)
    local r = key and ns.db.players[key]
    return r ~= nil and type(r.incidents) == "table" and #r.incidents > 0
end

function ns.ShowReportFor(key, display)
    local text, why = ns.ReportDraft(key)
    if not text then
        ns.Print(why)
        return
    end
    local r = ns.db.players[key]
    ns.ShowReportDraft((r and r.name) or display or key, text)
end

function ns.SlashReport(rest)
    local key, display = resolvePlayer(rest, true)
    if key == false then return end
    if not key then
        ns.Print(L["Usage: /su report <name>, or target the player first."])
        return
    end
    ns.ShowReportFor(key, display)
end
