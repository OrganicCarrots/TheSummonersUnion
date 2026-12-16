package.path = "./tests/?.lua;" .. package.path
local M = require("wowmock")
local ADDON = "TheSummonersUnion"
local DIR = ""

local ns = {}
for line in io.lines(DIR .. ADDON .. ".toc") do
    local file = line:match("^([%w_]+%.lua)%s*$")
    if file then assert(loadfile(DIR .. file))(ADDON, ns) end
end
M.Fire("ADDON_LOADED", ADDON)
M.Fire("PLAYER_LOGIN")

local passed, failed = 0, 0
local function test(name, fn)
    M.Advance(120)
    M.Reset()
    ns.ResetSync()
    ns.ResetSummons()
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnHide()
    SummonersUnionDB = ns.ApplyDefaults({}, ns.DEFAULTS)
    SummonersUnionDB.settings.strangerThreshold = 2
    ns.db = SummonersUnionDB
    local ok, err = pcall(fn)
    if ok then passed = passed + 1; print("PASS  " .. name)
    else failed = failed + 1; print("FAIL  " .. name .. "\n      " .. tostring(err)) end
end
local function eq(a, b, what)
    if a ~= b then error(("%s: expected %s, got %s"):format(what or "value", tostring(b), tostring(a)), 2) end
end
local function ok(v, what) if not v then error((what or "condition") .. " was false", 2) end end

local function joinBadGroup()
    M.SetGroup({ { name = "Badlead", guild = "Greedy Raiders", leader = true }, { name = "Tank" }, { name = "Healer", realm = "Faerlina" } })
    M.Fire("GROUP_JOINED")
    M.Fire("GROUP_ROSTER_UPDATE")
end
local function summon(target, guid)
    M.Fire("UNIT_SPELLCAST_SENT", "player", target, guid, 698)
    M.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, 698)
end
local function getKicked()
    M.Fire("CHAT_MSG_SYSTEM", ERR_UNINVITE_YOU)
    M.SetGroup(nil)
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Fire("GROUP_LEFT")
    M.Advance(3)
end

test("player keys add the home realm and ignore case", function()
    eq(ns.PlayerKey("badlead"), "badlead-whitemane", "bare name")
    eq(ns.PlayerKey("Badlead-Whitemane"), "badlead-whitemane", "full name")
    eq(ns.PlayerKey("Badlead", "Area 52"), "badlead-area52", "realm with a space")
    local _, display = ns.PlayerKey("badlead")
    eq(display, "Badlead-Whitemane", "display name")
    eq(ns.GuildKey("Greedy Raiders"), "greedy raiders@whitemane", "guild key")
end)

test("summon then kick asks to flag the leader and their guild", function()
    joinBadGroup()
    summon("Tank", "c1"); summon("Healer", "c2"); summon("Dps", "c3")
    M.Advance(60)
    getKicked()
    eq(#M.popups, 1, "prompts shown")
    local d = M.popups[1].data
    eq(d.key, "badlead-whitemane", "flag target")
    eq(d.guild, "Greedy Raiders", "guild")
    eq(d.summons, 3, "summons counted")
    eq(d.kind, "kick", "kind")
    eq(table.concat(d.targets, ","), "Tank,Healer,Dps", "summon targets")
    ok(M.popups[1].text:find("removed you from the group", 1, true), "prompt wording")
    StaticPopupDialogs.SUMMONERSUNION_KICKED.OnAlt(nil, d)
    ok(ns.db.players["badlead-whitemane"], "player flagged")
    ok(ns.db.guilds["greedy raiders@whitemane"], "guild flagged")
    eq(ns.db.players["badlead-whitemane"].source, "you", "source")
    eq(ns.db.players["badlead-whitemane"].private, nil, "shared, you were grouped with them")
    eq(ns.db.guilds["greedy raiders@whitemane"].private, nil, "guild shared too")
end)

test("leaving on your own never prompts", function()
    joinBadGroup()
    summon("Tank", "c1")
    LeaveParty()
    M.Fire("CHAT_MSG_SYSTEM", ERR_LEFT_GROUP_YOU)
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Fire("GROUP_LEFT")
    M.Advance(3)
    eq(#M.popups, 0, "prompts shown")
end)

test("a kick long after the last summon doesn't prompt", function()
    joinBadGroup()
    summon("Tank", "c1")
    M.Advance(30 * 60)
    getKicked()
    eq(#M.popups, 0, "prompts shown")
end)

test("a kick without any summons doesn't prompt", function()
    joinBadGroup()
    getKicked()
    eq(#M.popups, 0, "prompts shown")
end)

test("a disband after summons prompts with disband wording", function()
    joinBadGroup()
    summon("Tank", "c1")
    M.Fire("CHAT_MSG_SYSTEM", ERR_GROUP_DISBANDED)
    M.SetGroup(nil)
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Advance(3)
    eq(#M.popups, 1, "prompts shown")
    eq(M.popups[1].data.kind, "disband", "kind")
    ok(M.popups[1].text:find("disbanded the group", 1, true), "prompt wording")
end)

test("the leader is whoever led at the moment of the kick", function()
    joinBadGroup()
    summon("Tank", "c1")
    M.units.party1.leader = false
    M.units.party2.leader = true
    M.Fire("PARTY_LEADER_CHANGED")
    getKicked()
    eq(M.popups[1].data.key, "tank-whitemane", "flag target")
end)

test("summons by a non-warlock are ignored", function()
    ns.isWarlock = false
    joinBadGroup()
    summon("Tank", "c1")
    getKicked()
    ns.isWarlock = true
    eq(#M.popups, 0, "prompts shown")
end)

test("an invite from a flagged player raises an alert", function()
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", summons = 3, source = "you" }, true)
    M.Fire("PARTY_INVITE_REQUEST", "Badlead")
    eq(#M.alerts, 1, "alerts")
    ok(M.alerts[1]:find("Watch out: Badlead-Whitemane invited you to a group. You reported Badlead-Whitemane on", 1, true), "alert text: " .. tostring(M.alerts[1]))
    eq(M.declined, 0, "declined")
end)

test("autodecline declines flagged invites only", function()
    ns.db.settings.autoDecline = true
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", source = "you" }, true)
    M.Fire("PARTY_INVITE_REQUEST", "Goodfriend")
    eq(M.declined, 0, "declined a clean invite")
    M.Fire("PARTY_INVITE_REQUEST", "Badlead-Whitemane")
    eq(M.declined, 1, "declined the flagged invite")
end)

test("your flags remember which of your characters made them", function()
    ok(ns.playerKey, "player key")
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", source = "you" }, true)
    eq(ns.db.players["badlead-whitemane"].by, ns.playerKey, "flagged by")
    ns.FlagGuild("greedy raiders@whitemane", { name = "Greedy Raiders", kind = "kick", source = "you" }, true)
    eq(ns.db.guilds["greedy raiders@whitemane"].by, ns.playerKey, "guild flagged by")
    ns.FlagPlayer("other-whitemane", { name = "Other-Whitemane", kind = "manual", source = "import" }, true)
    eq(ns.db.players["other-whitemane"].by, nil, "imported flag")
end)

test("a flagged guild member in your group is warned once", function()
    ns.FlagGuild("greedy raiders@whitemane", { name = "Greedy Raiders", kind = "kick", source = "you" }, true)
    joinBadGroup()
    M.Fire("GROUP_ROSTER_UPDATE")
    eq(#M.alerts, 1, "alerts")
    ok(M.alerts[1]:find("(group leader)", 1, true), "mentions leader")
    ok(M.alerts[1]:find("Badlead-Whitemane's guild <Greedy Raiders> has been reported only by you", 1, true),
        "names their guild: " .. tostring(M.alerts[1]))
end)

test("the group warning is about the other player, not you", function()
    M.SetGroup(nil)
    M.Fire("GROUP_ROSTER_UPDATE")
    for _, who in ipairs({ "Stranger-Faerlina", "Other-Mankrik" }) do
        M.Fire("CHAT_MSG_ADDON", "SUMUNION", ns.EncodeFlag("P", "badlead-whitemane",
            { name = "Badlead-Whitemane", kind = "kick", when = time() }), "CHANNEL", who)
    end
    ns.NoteGrouped("badlead-whitemane")
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", source = "you" }, true)
    joinBadGroup()
    eq(#M.alerts, 1, "alerts")
    local text = M.alerts[1]:gsub("^Summoners Union: ", "")
    eq(text:sub(1, 11), "Watch out: ", "starts with a warning")
    ok(text:find("Badlead-Whitemane (group leader) is in your group. Badlead-Whitemane has been reported by 3 union members, you included (3 reports in all)", 1, true), text)
    ok(text:find("; you reported them on", 1, true), text)
end)

test("a new flag is broadcast to guild and group, throttled", function()
    joinBadGroup()
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", guildKey = "greedy raiders@whitemane",
        guild = "Greedy Raiders", kind = "kick", summons = 3, source = "you" }, true)
    eq(#M.sent, 0, "nothing sent before the throttle tick")
    M.Advance(5)
    eq(#M.sent, 2, "messages sent")
    eq(M.sent[1].chatType, "GUILD", "first scope")
    eq(M.sent[2].chatType, "PARTY", "second scope")
    local m = ns.DecodeMessage(M.sent[1].text)
    eq(m.key, "badlead-whitemane", "decoded key")
    eq(m.guildKey, "greedy raiders@whitemane", "decoded guild")
    eq(m.summons, 3, "decoded summons")
end)

test("imported flags are not re-broadcast as your own", function()
    local ok2 = ns.ImportText(ns.Export({ players = { ["x-whitemane"] = { name = "X-Whitemane", when = time(), kind = "kick" } }, guilds = {} }))
    ok(ok2, "import worked")
    M.Advance(5)
    eq(#M.sent, 0, "messages sent")
end)

test("community reports need the threshold, one vote each", function()
    local msg = ns.EncodeFlag("P", "badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", summons = 2, when = time() })
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", msg, "CHANNEL", "Stranger-Faerlina")
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", msg, "CHANNEL", "Stranger-Faerlina")
    local s = ns.Status("badlead-whitemane")
    eq(s.cPlayer, 1, "one reporter counted once")
    eq(s.flagged, false, "not shown below threshold")
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", msg, "CHANNEL", "Other-Mankrik")
    s = ns.Status("badlead-whitemane")
    eq(s.cPlayer, 2, "two reporters")
    eq(s.flagged, true, "shown at threshold")
    ns.Slash("distrust Other-Mankrik")
    eq(ns.Status("badlead-whitemane").flagged, false, "distrusted reporter no longer counts")
end)

test("a single guildmate report is trusted", function()
    local msg = ns.EncodeFlag("P", "badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", when = time() })
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", msg, "GUILD", "Buddy-Whitemane")
    eq(ns.Status("badlead-whitemane").flagged, true, "shown")
end)

test("a retraction removes the reporter's report", function()
    local rec = { name = "Badlead-Whitemane", kind = "kick", when = time() }
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", ns.EncodeFlag("P", "badlead-whitemane", rec), "GUILD", "Buddy-Whitemane")
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", ns.EncodeRetract("P", "badlead-whitemane", rec), "GUILD", "Buddy-Whitemane")
    eq(ns.Status("badlead-whitemane").cPlayer, 0, "reports left")
end)

test("garbage and other addons' messages are ignored", function()
    M.Fire("CHAT_MSG_ADDON", "OTHERADDON", "1~F~P~X-Y~~1~1~kick", "GUILD", "A-B")
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", "nonsense", "GUILD", "A-B")
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", "1~F~P~nohyphen~~1~1~kick", "GUILD", "A-B")
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", "1~F~P~X-Y~~1~99999999~kick", "GUILD", "A-B")
    local n = 0
    for _ in pairs(ns.db.community.players) do n = n + 1 end
    eq(n, 0, "stored reports")
end)

test("a query is answered with your own recent flags after a delay", function()
    ns.NoteGrouped("badlead-whitemane")
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", source = "you" }, true)
    M.Advance(5)
    M.sent = {}
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", ns.EncodeQuery(ns.Today() - 30), "GUILD", "Buddy-Whitemane")
    M.Advance(20)
    eq(#M.sent, 1, "replies")
    eq(M.sent[1].chatType, "GUILD", "reply scope")
    M.sent = {}
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", ns.EncodeQuery(ns.Today() - 30), "GUILD", "Buddy-Whitemane")
    M.Advance(20)
    eq(#M.sent, 0, "second query within the cooldown is ignored")
end)

test("Retail secret values are skipped instead of erroring", function()
    issecretvalue = function(v) return v == "SECRET" end
    M.units.party1 = { name = "SECRET" }
    eq(ns.UnitKey("party1"), nil, "secret name ignored")
    M.Fire("CHAT_MSG_SYSTEM", "SECRET")
    M.Fire("PARTY_INVITE_REQUEST", "SECRET")
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", "SECRET", "GUILD", "A-B")
    issecretvalue = nil
end)

test("export round-trips and rejects tampering", function()
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", guildKey = "greedy raiders@whitemane",
        guild = "Greedy Raiders", kind = "kick", summons = 3, source = "you" }, true)
    ns.FlagGuild("greedy raiders@whitemane", { name = "Greedy Raiders", kind = "kick", source = "you" }, true)
    local text = ns.Export(ns.db)
    local list = assert(ns.ParseExport(text))
    eq(#list, 2, "entries")
    local bad, err = ns.ParseExport(text:gsub("Badlead", "Goodlead"))
    eq(bad, nil, "tampered parse")
    ok(err:find("checksum"), "tamper reason")
    eq((ns.ParseExport("hello")), nil, "non-export")
    local fresh = { players = {}, guilds = {}, community = { players = {}, guilds = {} }, distrust = {}, reporterCounts = {}, settings = ns.db.settings }
    ns.db = fresh
    local okImport, res = ns.ImportText(text)
    ok(okImport, "import")
    eq(res.players, 1, "players imported")
    eq(res.guilds, 1, "guilds imported")
    eq(fresh.players["badlead-whitemane"].summons, 3, "summons kept")
    eq(fresh.players["badlead-whitemane"].source, "import", "marked as imported")
    eq(fresh.players["badlead-whitemane"].class, "WARLOCK", "class kept")
    local _, again = ns.ImportText(text)
    eq(again.skipped, 2, "re-import skips existing")
end)

test("slash commands flag, check and unflag", function()
    ns.Slash("flag Badlead stole the summons")
    ok(ns.db.players["badlead-whitemane"], "flagged")
    eq(ns.db.players["badlead-whitemane"].reason, "stole the summons", "reason")
    ns.Slash("flagguild Greedy Raiders")
    ok(ns.db.guilds["greedy raiders@whitemane"], "guild flagged")
    ns.Slash("check Badlead")
    ok(table.concat(M.chat, "\n"):find("You reported Badlead-Whitemane on", 1, true), "check output")
    ok(M.chat[#M.chat]:find("private", 1, true), "says the flag is private")
    ns.Slash("unflag Badlead")
    eq(ns.db.players["badlead-whitemane"], nil, "unflagged")
    ns.Slash("set window 45")
    eq(ns.db.settings.summonWindowMinutes, 45, "setting changed")
    ns.Slash("share channel off")
    eq(ns.db.settings.shareChannel, false, "share setting")
end)

test("two part names are typed First-Last, same as a flag from the target", function()
    M.units.target = { name = "First", realm = "Last" }
    ns.Slash("flag")
    eq(ns.db.players["first-last"].name, "First-Last", "flag from the target")
    M.units.target = nil
    ns.Slash("unflag first-last")
    eq(ns.db.players["first-last"], nil, "typed the same way, it unflags")
    ns.Slash("flag first-last left right after")
    eq(ns.db.players["first-last"].name, "First-Last", "shows the same as the target flag")
    eq(ns.db.players["first-last"].reason, "left right after", "the rest is the reason")
    ns.Slash("check first-last")
    ok(table.concat(M.chat, "\n"):find("You reported First-Last on", 1, true), "check finds it")
    ns.Slash("flag Bob ran off")
    eq(ns.db.players["bob-whitemane"].reason, "ran off", "one word names get your realm")
end)

test("unflagguild by name finds a guild flagged from a target on another realm", function()
    M.units.target = { name = "Farlead", realm = "Faerlina", guild = "Far Guild" }
    ns.Slash("flagguild")
    ok(ns.db.guilds["far guild@faerlina"], "guild flagged from the target")
    M.units.target = nil
    ns.Slash("unflagguild Far Guild")
    eq(ns.db.guilds["far guild@faerlina"], nil, "guild unflagged by name")

    ns.FlagGuild("twins@faerlina", { name = "Twins", kind = "manual", source = "you" }, true)
    ns.FlagGuild("twins@mankrik", { name = "Twins", kind = "manual", source = "you" }, true)
    ns.Slash("unflagguild Twins")
    ok(ns.db.guilds["twins@faerlina"] and ns.db.guilds["twins@mankrik"], "nothing removed when it's on two realms")
    ok(M.chat[#M.chat]:find("more than one realm", 1, true), "asks for the realm")
    ns.Slash("unflagguild Twins@Mankrik")
    eq(ns.db.guilds["twins@mankrik"], nil, "the realm picks one")
end)

local function noRealms(fn)
    M.realm = ""
    local ok2, err = pcall(fn)
    M.realm = "Whitemane"
    if not ok2 then error(err, 0) end
end

test("with no realms, names have no stray hyphen and a guild has one key", function()
    noRealms(function()
        local key, display = ns.PlayerKey("bob")
        eq(key, "bob-", "key")
        eq(display, "Bob", "no stray hyphen")
        eq(select(2, ns.PlayerKey("Kyle", "Selten")), "Kyle-Selten", "last name in the realm slot")
        eq(ns.DisplayName("bob-"), "Bob", "display name from a key")
        eq(ns.PlayerKey("John Warcarft"), "john-warcarft", "message senders come as First Last")
        eq(select(2, ns.PlayerKey("John Warcarft")), "John-Warcarft", "shown the same as from a target")
        local me = ns.playerKey
        ns.playerKey = "john-warcarft"
        local ok3, err3 = pcall(M.Fire, "CHAT_MSG_ADDON", "SUMUNION",
            ns.EncodeFlag("P", "bob-", { name = "Bob", kind = "kick", when = time() }), "GUILD", "John Warcarft")
        ns.playerKey = me
        if not ok3 then error(err3, 0) end
        eq(ns.db.community.players["bob-"], nil, "your own message coming back is ignored")
        M.units.target = { name = "Kyle", realm = "Selten", guild = "Salty Tears" }
        M.units.party1 = { name = "Ann", realm = "Other", guild = "Salty Tears" }
        eq(ns.UnitGuild("target"), "salty tears@", "guild key ignores the last name")
        eq(ns.UnitGuild("party1"), "salty tears@", "same key for every member")
        ns.Slash("flagguild Salty Tears")
        ok(ns.db.guilds["salty tears@"], "a typed guild gets the same key")

        local m = ns.DecodeMessage(ns.EncodeFlag("P", "bob-", { name = "Bob", guildKey = "salty tears@", guild = "Salty Tears", kind = "kick", when = time() }))
        eq(m.key, "bob-", "player key survives sharing")
        eq(m.guildKey, "salty tears@", "their guild survives sharing")
        local g = ns.DecodeMessage(ns.EncodeFlag("G", "salty tears@", { name = "Salty Tears", kind = "kick", when = time() }))
        eq(g.key, "salty tears@", "guild flag survives sharing")
        ns.FlagPlayer("bob-", { name = "Bob", kind = "manual", source = "you" }, true)
        local list = assert(ns.ParseExport(ns.Export(ns.db)))
        eq(#list, 2, "export keeps both")
    end)
end)

test("with no realms, old per-member guild keys and stray hyphens get cleaned up", function()
    noRealms(function()
        ns.db.guilds["salty tears@selten"] = { name = "Salty Tears", when = 100, source = "you" }
        ns.db.guilds["salty tears@other"] = { name = "Salty Tears", when = 200, source = "you" }
        ns.db.players["kyle-selten"] = { name = "Kyle-Selten", guildKey = "salty tears@selten" }
        ns.db.players["bob-"] = { name = "Bob-" }
        ns.db.community.guilds["salty tears@selten"] = { ["ann-other"] = { d = 1 } }
        ns.db.community.players["bob-"] = { ["ann-other"] = { n = "Bob-", g = "salty tears@other", d = 1 },
            ["kyle selten-"] = { n = "Bob-", d = 2, rl = "evil doer-" } }
        ns.db.distrust["evil doer-"] = true
        ns.FixRealmless(ns.db)
        local moved = ns.db.community.players["bob-"]["kyle-selten"]
        ok(moved and not ns.db.community.players["bob-"]["kyle selten-"], "old First Last sender keys moved to First-Last")
        eq(moved.rl, "evil-doer", "who passed it on too")
        ok(ns.db.distrust["evil-doer"] and not ns.db.distrust["evil doer-"], "distrust follows them")
        ok(ns.db.guilds["salty tears@"] and not ns.db.guilds["salty tears@selten"], "folded into one key")
        eq(ns.db.guilds["salty tears@"].when, 200, "the newest one kept")
        eq(ns.db.players["kyle-selten"].guildKey, "salty tears@", "player's guild folded")
        eq(ns.db.players["kyle-selten"].name, "Kyle-Selten", "real last names left alone")
        eq(ns.db.players["bob-"].name, "Bob", "stray hyphen dropped")
        ok(ns.db.community.guilds["salty tears@"]["ann-other"], "reports folded")
        eq(ns.db.community.players["bob-"]["ann-other"].g, "salty tears@", "report's guild folded")
        eq(ns.db.community.players["bob-"]["ann-other"].n, "Bob", "report's name cleaned")
    end)
end)

test("reports say which class the reporter was", function()
    local function report(sender, class)
        local msg = ns.EncodeFlag("P", "badlead-whitemane", { name = "Badlead-Whitemane", kind = "manual", when = time(), class = class })
        M.Fire("CHAT_MSG_ADDON", "SUMUNION", msg, "CHANNEL", sender)
    end
    report("Lock-Faerlina", "WARLOCK")
    report("Oldversion-Mankrik", nil)
    report("Healer-Mankrik", "PRIEST")
    local reports = ns.db.community.players["badlead-whitemane"]
    eq(reports["lock-faerlina"].cl, "WARLOCK", "class stored")
    eq(reports["oldversion-mankrik"].cl, nil, "older versions send no class")
    eq(ns.ReporterClasses("players", "badlead-whitemane"), "1 warlock, 1 priest", "warlocks first")
    ns.Slash("check Badlead")
    ok(table.concat(M.chat, "\n"):find("Reported by: 1 warlock, 1 priest.", 1, true), "check lists the classes")

    local passed
    for _, text in ipairs(ns.SyncMessages(0, nil, "asker-whitemane")) do
        for _, m in ipairs(ns.DecodeMessages(text)) do
            if m.reporter == "lock-faerlina" then passed = m.class end
        end
    end
    eq(passed, "WARLOCK", "passed-on reports keep the class")
    ns.FlagPlayer("other-whitemane", { name = "Other-Whitemane", kind = "manual", source = "you" }, true)
    eq(ns.db.players["other-whitemane"].class, "WARLOCK", "your own flags remember your class")
end)

test("the reset button in the options asks first, then restores the defaults", function()
    local _, panel = ns.OptionControls()
    ns.Slash("set autodecline on")
    panel.resetButton.scripts.OnClick(panel.resetButton)
    eq(M.popups[#M.popups].which, "SUMMONERSUNION_RESET", "asks first")
    eq(ns.db.settings.autoDecline, true, "nothing changes before you confirm")
    StaticPopupDialogs.SUMMONERSUNION_RESET.OnAccept()
    eq(ns.db.settings.autoDecline, false, "defaults back")
end)

test("the import box shows a hint until there's text", function()
    ns.Slash("import")
    local box = _G.SummonersUnionIO
    ok(box.hint.shown, "hint while empty")
    box.edit:SetText("something")
    box.edit.scripts.OnTextChanged(box.edit)
    ok(not box.hint.shown, "hint goes once there's text")
    ns.Slash("export")
    ok(not box.hint.shown, "no hint over the export")
end)

test("the right-click menu flags and unflags a player and their guild", function()
    M.units.target = { name = "Badlead", guild = "Greedy Raiders" }
    local function entries()
        local root = M.OpenMenu("MENU_UNIT_PLAYER", { unit = "target" })
        local sub = root.items[#root.items]
        eq(sub.text, "The Summoners Union", "our submenu")
        local out = {}
        for _, e in ipairs(sub.items) do out[e.text] = e end
        return out
    end
    local e = entries()
    e["Flag Badlead-Whitemane"].fn()
    ok(ns.db.players["badlead-whitemane"], "player flagged")
    e["Flag guild <Greedy Raiders>"].fn()
    ok(ns.db.guilds["greedy raiders@whitemane"], "guild flagged")
    e = entries()
    e["Unflag Badlead-Whitemane"].fn()
    eq(ns.db.players["badlead-whitemane"], nil, "player unflagged")
    e["Unflag guild <Greedy Raiders>"].fn()
    eq(ns.db.guilds["greedy raiders@whitemane"], nil, "guild unflagged")
    eq(#M.OpenMenu("MENU_UNIT_PLAYER", { unit = "player" }).items, 0, "nothing on yourself")
    eq(#M.OpenMenu("MENU_UNIT_FRIEND", { name = "Chatter", server = "Faerlina" }).items[2].items, 1, "chat names get the player entry")
end)

test("windows build and refresh without errors", function()
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", source = "you" }, true)
    ns.Slash("")
    ns.Slash("export")
    ns.Slash("import")
    ns.Slash("test")
    ok(#M.popups == 1 and M.popups[1].data.test, "test prompt shown")
    StaticPopupDialogs.SUMMONERSUNION_KICKED.OnAccept(nil, M.popups[1].data)
    eq(ns.db.players["example-realm"], nil, "preview flags nothing")
end)

test("slash settings are clamped to sensible ranges", function()
    ns.Slash("set threshold 0")
    eq(ns.db.settings.communityThreshold, 1, "threshold floor")
    ns.Slash("set window 9999")
    eq(ns.db.settings.summonWindowMinutes, 240, "window ceiling")
    ns.Slash("set expiry -5")
    eq(ns.db.settings.communityExpiryDays, 0, "expiry floor")
    ns.Slash("set minsummons 2.7")
    eq(ns.db.settings.minSummons, 2, "whole numbers")
    ns.Slash("set bogus 1")
    ok(M.chat[#M.chat]:find("Options:", 1, true), "lists the options")
end)

test("the options panel registers and its controls change settings", function()
    local controls, panel, category = ns.OptionControls()
    ok(category and M.addonCategory == category, "registered in the settings window")
    eq(category.name, "The Summoners Union", "category name")
    panel:Show()
    eq(controls.summonWindowMinutes.value.text, "20 min", "stepper shows the setting")
    eq(controls.autoDecline:GetChecked(), false, "checkbox shows the setting")

    controls.autoDecline:SetChecked(true)
    controls.autoDecline.scripts.OnClick(controls.autoDecline)
    eq(ns.db.settings.autoDecline, true, "checkbox writes the setting")

    controls.summonWindowMinutes.Step(1)
    eq(ns.db.settings.summonWindowMinutes, 25, "stepper up")
    eq(controls.summonWindowMinutes.value.text, "25 min", "open panel refreshes")
    ns.Slash("set window 37")
    controls.summonWindowMinutes.Step(1)
    eq(ns.db.settings.summonWindowMinutes, 45, "steps up from a custom value")
    ns.Slash("set window 37")
    controls.summonWindowMinutes.Step(-1)
    eq(ns.db.settings.summonWindowMinutes, 30, "steps down from a custom value")

    local expiry = controls.communityExpiryDays
    expiry.Step(1)
    eq(ns.db.settings.communityExpiryDays, 365, "180 -> 365")
    expiry.Step(1)
    eq(ns.db.settings.communityExpiryDays, 0, "365 -> never")
    eq(expiry.value.text, "Never", "never label")
    eq(expiry.plus.enabled, false, "can't go past never")
    expiry.Step(1)
    eq(ns.db.settings.communityExpiryDays, 0, "stays at never")
    expiry.Step(-1)
    eq(ns.db.settings.communityExpiryDays, 365, "never -> 365")

    panel.OnDefault()
    eq(ns.db.settings.autoDecline, false, "defaults restored")
    eq(ns.db.settings.summonWindowMinutes, 20, "defaults restored")
    panel:Hide()

    ns.Slash("options")
    eq(M.openedCategory, 4242, "/su options opens our page")
end)

test("turning the union channel on and off joins and leaves it", function()
    ns.Slash("share channel on")
    eq(M.channels.SummonersUnion, 5, "joined")
    M.Advance(8)
    local q = ns.DecodeMessage(M.sent[#M.sent].text)
    eq(q and q.type, "Q", "asks the channel for recent flags")
    eq(M.sent[#M.sent].chatType, "CHANNEL", "on the channel")
    ns.Slash("share channel off")
    eq(M.leftChannels[1], "SummonersUnion", "left")
end)

test("the union channel moves below channels joined after it", function()
    M.channels = { General = 1, Trade = 2 }
    ns.Slash("share channel on")
    eq(M.channels.SummonersUnion, 3, "took the first free number")
    M.Advance(8)
    eq(#M.swaps, 0, "already last, nothing to move")
    M.JoinChannel("World")
    M.JoinChannel("MyGuildAlts")
    eq(M.channels.World, 4, "world joined after it")
    M.Fire("CHAT_MSG_CHANNEL_NOTICE")
    M.Fire("CHANNEL_UI_UPDATE")
    M.Advance(3)
    eq(M.channels.World, 3, "world gets its normal number")
    eq(M.channels.MyGuildAlts, 4, "the next one too")
    eq(M.channels.SummonersUnion, 5, "union channel at the bottom")
    eq(#M.swaps, 2, "one step at a time")
    M.Fire("CHANNEL_UI_UPDATE")
    M.Advance(3)
    eq(#M.swaps, 2, "its own swaps don't set it off again")
    ns.Send(ns.EncodeQuery(ns.Today() - 1, true), "CHANNEL", 3)
    M.Advance(3)
    eq(M.sent[#M.sent].target, 5, "messages queued for the old number go to the new one")
end)

test("the union channel moves down right after joining", function()
    M.channels = { General = 1, World = 3 }
    ns.Slash("share channel on")
    eq(M.channels.SummonersUnion, 2, "took the gap")
    M.Advance(8)
    eq(M.channels.SummonersUnion, 3, "moved below world")
    eq(M.channels.World, 2, "world moved up one")
    local q = ns.DecodeMessage(M.sent[#M.sent].text)
    eq(q and q.type, "Q", "still asks the channel for recent flags")
    eq(M.sent[#M.sent].target, 3, "on its new number")
end)

test("the union channel stops at a gap and leaves channels alone when sharing is off", function()
    M.channels = { General = 1, SummonersUnion = 2, World = 4 }
    ns.db.settings.shareChannel = true
    eq(ns.KeepUnionChannelLast(), 0, "no channel right below it")
    eq(M.channels.World, 4, "world untouched")
    M.channels = { General = 1, SummonersUnion = 2, World = 3 }
    ns.db.settings.shareChannel = false
    M.Fire("CHANNEL_UI_UPDATE")
    M.Advance(3)
    eq(#M.swaps, 0, "sharing off, nothing moved")
    ns.db.settings.shareChannel = true
    local swap = C_ChatInfo.SwapChatChannelsByChannelIndex
    C_ChatInfo.SwapChatChannelsByChannelIndex = nil
    M.Fire("CHANNEL_UI_UPDATE")
    M.Advance(3)
    C_ChatInfo.SwapChatChannelsByChannelIndex = swap
    eq(M.channels.SummonersUnion, 2, "no swap function, nothing moved")
end)

test("the minimap button shows, hides, drags and clicks", function()
    local b = ns.MinimapButton()
    ok(b and b.shown, "created and shown at login")
    ns.Slash("minimap")
    eq(b.shown, false, "hidden")
    ns.Slash("minimap")
    eq(b.shown, true, "shown again")

    M.cursor = { 600, 400 }
    b.scripts.OnDragStart(b)
    b.scripts.OnUpdate(b)
    eq(ns.db.settings.minimapAngle, 0, "angle east")
    eq(b.point[4], 75, "on the edge, x")
    eq(math.floor(b.point[5] + 0.5), 0, "on the edge, y")
    M.cursor = { 500, 300 }
    b.scripts.OnUpdate(b)
    eq(ns.db.settings.minimapAngle, 270, "angle south")
    eq(math.floor(b.point[5] + 0.5), -75, "on the edge, y")
    b.scripts.OnDragStop(b)
    eq(b.scripts.OnUpdate, nil, "stops following the cursor")

    local list = _G.SummonersUnionFrame
    local before = list and list.shown or false
    b.scripts.OnClick(b, "LeftButton")
    eq(_G.SummonersUnionFrame.shown, not before, "left-click toggles the list")
    b.scripts.OnClick(b, "RightButton")
    eq(M.openedCategory, 4242, "right-click opens the options")

    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick" }, true)
    ns.db.community.players["grief-whitemane"] = { ["guildie-whitemane"] = { d = ns.Today(), via = "GUILD" } }
    b.scripts.OnEnter(b)
    local tip = table.concat(M.tooltip, "\n")
    ok(tip:find("Your flags: 1 player, 0 guilds", 1, true), "tooltip counts your flags")
    ok(tip:find("Flagged by other members: 1 player, 0 guilds", 1, true), "tooltip counts other members' flags")
end)

test("the list window's All tab shows your flags and community reports together", function()
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick" }, true)
    ns.FlagGuild("bad guild@whitemane", { name = "Bad Guild", kind = "kick" }, true)
    ns.db.community.players["grief-whitemane"] = { ["guildie-whitemane"] = { d = ns.Today(), n = "Grief-Whitemane", via = "GUILD" } }
    if not ns.ListWindow() then ns.ToggleWindow() end
    local frame, rows, tabs = ns.ListWindow()
    if not frame:IsShown() then frame:Show() end

    local function shownRows()
        local out = {}
        for _, row in ipairs(rows) do if row.shown then out[row.name.text] = row end end
        return out
    end
    tabs.all.scripts.OnClick(tabs.all)
    local all = shownRows()
    ok(all["Badlead-Whitemane"] and all["<Bad Guild>"] and all["Grief-Whitemane"], "player, guild and community rows")
    ok(all["Badlead-Whitemane"].remove.shown, "your flags can be removed")
    ok(not all["Grief-Whitemane"].remove.shown, "community reports can't")

    all["Badlead-Whitemane"].remove.scripts.OnClick(all["Badlead-Whitemane"].remove)
    eq(ns.db.players["badlead-whitemane"], nil, "remove works from the All tab")
    all = shownRows()
    ok(all["<Bad Guild>"] and all["Grief-Whitemane"] and not all["Badlead-Whitemane"], "row gone after removing")

    tabs.players.scripts.OnClick(tabs.players)
    eq(next(shownRows()), nil, "players tab is empty now")
    tabs.guilds.scripts.OnClick(tabs.guilds)
    ok(shownRows()["<Bad Guild>"], "guilds tab still has the guild")
end)

test("your reasons show in the list unless you turn them off", function()
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "manual", reason = "left after the summon", source = "you" }, true)
    if not ns.ListWindow() then ns.ToggleWindow() end
    local frame, rows, tabs = ns.ListWindow()
    if not frame:IsShown() then frame:Show() end
    tabs.players.scripts.OnClick(tabs.players)
    ok(rows[1].what.text:find("left after the summon", 1, true), "reason shown")
    rows[1].scripts.OnEnter(rows[1])
    ok(table.concat(M.tooltip, "\n"):find("left after the summon", 1, true), "full reason on hover")
    ns.Slash("set reasons off")
    ok(not rows[1].what.text:find("left after the summon", 1, true), "hidden when turned off")
    ns.Slash("check Badlead")
    ok(table.concat(M.chat, "\n"):find("Your reason: left after the summon", 1, true), "check shows it")
end)

test("the addon compartment entry opens the list and options", function()
    SummonersUnion_OnAddonCompartmentClick("TheSummonersUnion", "RightButton")
    eq(M.openedCategory, 4242, "right-click, older clients")
    M.openedCategory = nil
    SummonersUnion_OnAddonCompartmentClick("TheSummonersUnion", { buttonName = "RightButton" })
    eq(M.openedCategory, 4242, "right-click, newer clients")
    local before = _G.SummonersUnionFrame.shown
    SummonersUnion_OnAddonCompartmentClick("TheSummonersUnion", "LeftButton")
    eq(_G.SummonersUnionFrame.shown, not before, "left-click toggles the list")
    SummonersUnion_OnAddonCompartmentEnter("TheSummonersUnion", CreateFrame("Button"))
    ok(table.concat(M.tooltip, "\n"):find("Right-click: options", 1, true), "tooltip")
    SummonersUnion_OnAddonCompartmentLeave()
end)

test("dungeon finder groups share over INSTANCE_CHAT", function()
    joinBadGroup()
    M.instance = true
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", source = "you" }, true)
    M.Advance(5)
    eq(#M.sent, 2, "messages sent")
    eq(M.sent[2].chatType, "INSTANCE_CHAT", "group scope")
end)

local function report(sender, daysAgo, channel)
    local msg = ns.EncodeFlag("P", "badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", when = time() - daysAgo * 86400 })
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", msg, channel or "CHANNEL", sender)
end

test("old community reports stop counting and are pruned", function()
    report("Stale-Faerlina", 200)
    eq(ns.db.community.players["badlead-whitemane"], nil, "a report past the expiry isn't stored")
    report("Stranger-Faerlina", 100)
    report("Other-Mankrik", 100)
    eq(ns.Status("badlead-whitemane").flagged, true, "two recent reports count")
    ns.Slash("set expiry 90")
    eq(ns.Status("badlead-whitemane").flagged, false, "they stop counting once past the expiry")
    eq(ns.db.reporterCounts["stranger-faerlina"], 1, "still stored before pruning")
    local removed = ns.Prune()
    eq(removed, 2, "reports pruned")
    eq(ns.db.community.players["badlead-whitemane"], nil, "entry removed")
    eq(ns.db.reporterCounts["stranger-faerlina"], nil, "reporter counts recounted")
    ns.Slash("set expiry 0")
    report("Ancient-Faerlina", 2000)
    eq(ns.Status("badlead-whitemane").cPlayer, 1, "with expiry off, old reports are kept")
end)

test("your own flags are only forgotten at login, and only if you ask", function()
    ns.FlagPlayer("old-whitemane", { name = "Old-Whitemane", kind = "kick", when = time() - 400 * 86400 }, true)
    ns.FlagPlayer("new-whitemane", { name = "New-Whitemane", kind = "kick" }, true)
    local _, forgotten = ns.Prune()
    eq(forgotten, 0, "kept forever by default")
    ns.Slash("set flagexpiry 365")
    ok(ns.db.players["old-whitemane"], "changing the setting deletes nothing by itself")
    _, forgotten = ns.Prune()
    eq(forgotten, 1, "forgotten at the next prune")
    eq(ns.db.players["old-whitemane"], nil, "old flag gone")
    ok(ns.db.players["new-whitemane"], "recent flag kept")
end)

local function hear(text, channel, sender)
    M.Fire("CHAT_MSG_ADDON", "SUMUNION", text, channel or "CHANNEL", sender)
end
local function flagMsg(daysAgo, count)
    return ns.EncodeFlag("P", "badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick",
        when = time() - (daysAgo or 0) * 86400, times = count })
end
local function relayMsg(reporter, daysAgo, count, target)
    return ("1~R~P~%s~~0~%d~kick~%d~%s"):format(target or "Badlead-Whitemane", ns.Today() - (daysAgo or 0), count or 1, reporter)
end

test("warnings say how many times and by how many members", function()
    hear(flagMsg(0, 3), "CHANNEL", "Stranger-Faerlina")
    hear(flagMsg(0, 1), "CHANNEL", "Other-Mankrik")
    M.Fire("PARTY_INVITE_REQUEST", "Badlead")
    ok(M.alerts[1]:find("Badlead-Whitemane has been reported by 2 union members (4 reports in all)", 1, true), "alert: " .. tostring(M.alerts[1]))
    ns.NoteGrouped("badlead-whitemane")
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", source = "you" }, true)
    local text = ns.Describe(ns.Status("badlead-whitemane"))
    ok(text:find("reported by 3 union members, you included (5 reports in all)", 1, true), text)
    ok(text:find("you reported them on", 1, true), text)
end)

test("one person's count is capped and flags without a count count once", function()
    hear(flagMsg(0, 99), "CHANNEL", "Stranger-Faerlina")
    hear("1~F~P~Badlead-Whitemane~~2~" .. ns.Today() .. "~kick", "CHANNEL", "Old-Mankrik")
    local n, _, _, total = ns.Community("players", "badlead-whitemane")
    eq(n, 2, "members")
    eq(total, ns.LIMITS.countCap + 1, "total")
end)

test("relayed reports count, but one relayer only counts once toward the threshold", function()
    hear(relayMsg("Ann-Faerlina"), "GUILD", "Relayer-Whitemane")
    hear(relayMsg("Bob-Faerlina"), "GUILD", "Relayer-Whitemane")
    local s = ns.Status("badlead-whitemane")
    eq(s.cPlayer, 2, "both stored")
    eq(s.cPlayerRelayed, 2, "both relayed")
    eq(s.flagged, false, "one relayer is one source, even over guild chat")
    hear(flagMsg(0), "CHANNEL", "Carl-Mankrik")
    s = ns.Status("badlead-whitemane")
    eq(s.flagged, true, "a second source makes it show")
    ok(ns.Describe(s):find("reported by 3 union members (3 reports in all)", 1, true), ns.Describe(s))
    ns.Slash("distrust Relayer-Whitemane")
    eq(ns.Status("badlead-whitemane").cPlayer, 1, "distrusting the relayer drops what they passed on")
end)

test("a relayer can only pass on a few reports about one target", function()
    for i = 1, 6 do hear(relayMsg("Fake" .. string.char(96 + i) .. "-Faerlina"), "GUILD", "Liar-Whitemane") end
    eq(ns.Status("badlead-whitemane").cPlayer, ns.LIMITS.relaysPerTarget, "capped")
end)

test("relays can be switched off", function()
    ns.Slash("set relays off")
    hear(relayMsg("Ann-Faerlina"), "GUILD", "Relayer-Whitemane")
    eq(ns.Status("badlead-whitemane").cPlayer, 0, "ignored")
end)

test("a first hand report beats relayed news about it", function()
    hear(flagMsg(1, 1), "GUILD", "Ann-Faerlina")
    hear(relayMsg("Ann-Faerlina", 0, 5), "GUILD", "Relayer-Whitemane")
    local r = ns.db.community.players["badlead-whitemane"]["ann-faerlina"]
    eq(r.rl, nil, "still first hand")
    eq(r.c, 1, "count untouched")
    hear("1~B~Y~P~Badlead-Whitemane~ann-faerlina~" .. ns.Today(), "GUILD", "Relayer-Whitemane")
    ok(ns.db.community.players["badlead-whitemane"], "a relayed retraction can't remove a first hand report")
end)

test("retractions stick, so relays can't bring a report back", function()
    hear(flagMsg(2), "GUILD", "Ann-Faerlina")
    hear(ns.EncodeRetract("P", "badlead-whitemane", { name = "Badlead-Whitemane" }), "GUILD", "Ann-Faerlina")
    eq(ns.Status("badlead-whitemane").cPlayer, 0, "retracted")
    hear(relayMsg("Ann-Faerlina", 2), "GUILD", "Relayer-Whitemane")
    eq(ns.Status("badlead-whitemane").cPlayer, 0, "stale relay ignored")
    hear(flagMsg(0), "GUILD", "Ann-Faerlina")
    eq(ns.Status("badlead-whitemane").cPlayer, 1, "a new first hand report still counts")
    hear(relayMsg("Bob-Faerlina", 1), "GUILD", "Relayer-Whitemane")
    eq(ns.Status("badlead-whitemane").cPlayer, 2, "relayed copy stored")
    hear("1~B~Y~P~Badlead-Whitemane~bob-faerlina~" .. ns.Today(), "GUILD", "Other-Whitemane")
    eq(ns.Status("badlead-whitemane").cPlayer, 2, "someone else can't withdraw it")
    hear("1~B~Y~P~Badlead-Whitemane~bob-faerlina~" .. ns.Today(), "GUILD", "Relayer-Whitemane")
    eq(ns.Status("badlead-whitemane").cPlayer, 1, "whoever passed it on can")
end)

test("someone filing lots of reports in a day gets ignored", function()
    for i = 1, ns.LIMITS.dailyReports + 1 do
        local target = "Victim" .. string.char(96 + i) .. "-Whitemane"
        hear(ns.EncodeFlag("P", target:lower(), { name = target, kind = "kick" }), "GUILD", "Spammer-Whitemane")
    end
    eq(ns.db.distrust["spammer-whitemane"], "auto", "auto distrusted")
    ok(table.concat(M.chat, "\n"):find("Ignoring reports from Spammer-Whitemane", 1, true), "tells you")
    eq(ns.Status("victima-whitemane").cPlayer, 0, "their earlier reports stop counting too")
    ns.Slash("trust Spammer-Whitemane")
    eq(ns.Status("victima-whitemane").cPlayer, 1, "trusting them again restores them")
    hear(ns.EncodeFlag("P", "newvictim-whitemane", { name = "Newvictim-Whitemane", kind = "kick" }), "GUILD", "Spammer-Whitemane")
    eq(ns.Status("newvictim-whitemane").cPlayer, 1, "and their daily count starts over")
end)

local function ignoreLines()
    local n = 0
    for _, line in ipairs(M.chat) do
        if line:find("Ignoring reports from", 1, true) then n = n + 1 end
    end
    return n
end

test("going over the daily limit today warns once and ignores them", function()
    for i = 1, ns.LIMITS.dailyReports + 3 do
        local target = "Victim" .. string.char(96 + i) .. "-Whitemane"
        hear(relayMsg("Spammer-Faerlina", 0, 1, target), "GUILD", "Relayer" .. string.char(96 + i) .. "-Whitemane")
    end
    eq(ns.db.distrust["spammer-faerlina"], "auto", "auto distrusted")
    eq(ignoreLines(), 1, "told once")
end)

test("old synced reports over the limit are refused quietly", function()
    for i = 1, ns.LIMITS.dailyReports + 3 do
        local target = "Victim" .. string.char(96 + i) .. "-Whitemane"
        hear(relayMsg("Spammer-Faerlina", 3, 1, target), "GUILD", "Relayer" .. string.char(96 + i) .. "-Whitemane")
    end
    eq(ns.db.reporterCounts["spammer-faerlina"], ns.LIMITS.dailyReports, "only the daily limit stored")
    eq(ns.db.distrust["spammer-faerlina"], nil, "not distrusted")
    eq(ignoreLines(), 0, "no message")
end)

test("with no realms, someone ignored last login stays ignored without a new message", function()
    noRealms(function()
        local today = ns.Today()
        ns.db.distrust["spam mer-"] = "auto"
        ns.db.filed["spam mer-|" .. today] = ns.LIMITS.dailyReports + 1
        ns.FixRealmless(ns.db)
        ns.ResetSync()
        eq(ns.db.distrust["spam-mer"], "auto", "distrust re-keyed")
        eq(ns.db.filed["spam-mer|" .. today], ns.LIMITS.dailyReports + 1, "daily count re-keyed")
        hear(relayMsg("Spam Mer-", 0, 1, "Victim-"), "GUILD", "Relay Guy")
        eq(ns.db.community.players["victim-"], nil, "old style relay still ignored")
        eq(ns.db.distrust["spam mer-"], nil, "no old style key added")
        eq(ignoreLines(), 0, "no new message")
        hear(ns.EncodeFlag("P", "other-", { name = "Other", kind = "kick" }), "GUILD", "Spam Mer")
        eq(ns.db.community.players["other-"], nil, "their own reports too")
    end)
end)

test("with no realms, old style reporter names count as the same person", function()
    noRealms(function()
        for i = 1, ns.LIMITS.dailyReports + 1 do
            local target = "Victim" .. string.char(96 + i) .. "-"
            local reporter = i % 2 == 0 and "Spam Mer-" or "Spam-Mer"
            hear(relayMsg(reporter, 0, 1, target), "GUILD", "Relay" .. string.char(96 + i) .. " Guy")
        end
        eq(ns.db.distrust["spam-mer"], "auto", "one key for both spellings")
        eq(ns.db.distrust["spam mer-"], nil, "no old style key")
        eq(ignoreLines(), 1, "told once")
        ok(table.concat(M.chat, "\n"):find("Ignoring reports from Spam-Mer:", 1, true), "shown as First-Last")
    end)
end)

test("flags on people you haven't grouped with stay private", function()
    ns.Slash("flag Stranger-Mankrik rude")
    local r = ns.db.players["stranger-mankrik"]
    eq(r.private, true, "private")
    ok(M.chat[#M.chat]:find("Only you will see it", 1, true), "says so")
    M.Advance(5)
    eq(#M.sent, 0, "nothing broadcast")
    eq(#ns.SyncMessages(0), 0, "not in sync answers either")
    eq(ns.Status("stranger-mankrik").flagged, true, "still warns you")
    ns.NoteGrouped("stranger-mankrik")
    ns.Slash("flag Stranger-Mankrik rude again")
    eq(ns.db.players["stranger-mankrik"].private, nil, "shared once you've grouped")
    M.Advance(5)
    eq(#M.sent, 1, "broadcast to guild")
end)

test("with no realms, a first name finds the person you grouped with", function()
    noRealms(function()
        M.SetGroup({ { name = "Primarch", realm = "Stitch" } })
        M.Fire("GROUP_ROSTER_UPDATE")
        M.SetGroup(nil)
        M.Fire("GROUP_ROSTER_UPDATE")
        ns.Slash("flag Primarch rude")
        local r = ns.db.players["primarch-stitch"]
        ok(r, "flagged the grouped player")
        eq(r.private, nil, "shared")
        eq(r.name, "Primarch-Stitch", "shown as First-Last")
        eq(ns.db.players["primarch-"], nil, "no one-word key")
        ok(not M.chat[#M.chat]:find("Only you will see it", 1, true), "no private note")
        ns.Slash("check Primarch")
        ok(table.concat(M.chat, "\n"):find("Primarch-Stitch", 1, true), "check finds them")
        ns.Slash("unflag Primarch")
        eq(ns.db.players["primarch-stitch"], nil, "unflag finds them")

        ns.NoteGrouped("primarch-vale")
        M.SetGroup({ { name = "Primarch", realm = "Stitch" } })
        ns.Slash("flag Primarch")
        ok(ns.db.players["primarch-stitch"] and not ns.db.players["primarch-vale"], "your current group comes first")
    end)
end)

test("with no realms, a first name shared by two people asks which one", function()
    noRealms(function()
        ns.NoteGrouped("primarch-stitch")
        ns.NoteGrouped("primarch-vale")
        ns.Slash("flag Primarch")
        eq(next(ns.db.players), nil, "nothing flagged")
        local line = M.chat[#M.chat]
        ok(line:find("Primarch-Stitch, Primarch-Vale", 1, true) and line:find("Which one?", 1, true), line)
        eq(#M.chat, 1, "one line")
    end)
end)

test("with no realms, a first name nobody matches works as before", function()
    noRealms(function()
        ns.NoteGrouped("primarch-stitch")
        ns.Slash("flag Nobody")
        eq(ns.db.players["nobody-"].private, true, "same key and private flag as before")
        M.Advance(8 * 86400)
        ns.Slash("flag Primarch")
        eq(ns.db.players["primarch-"].private, true, "someone grouped over a week ago isn't matched")
    end)
end)

test("with no realms, an old one-word flag can still be checked and removed by name", function()
    noRealms(function()
        ns.Slash("flag Primarch")
        eq(ns.db.players["primarch-"].private, true, "private one-word flag")
        M.SetGroup({ { name = "Primarch", realm = "Stitch" } })
        M.Fire("GROUP_ROSTER_UPDATE")
        ns.Slash("check Primarch")
        ok(M.chat[#M.chat]:find("private", 1, true), "check finds the old flag")
        ns.Slash("unflag Primarch")
        eq(ns.db.players["primarch-"], nil, "old flag removed")
        ok(M.chat[#M.chat]:find("Removed your flag on Primarch.", 1, true), M.chat[#M.chat])
        ns.Slash("flag Primarch")
        eq(ns.db.players["primarch-stitch"].private, nil, "flagging again finds the grouped player")
    end)
end)

test("on a realm, a first name still means your own realm", function()
    ns.NoteGrouped("primarch-stitch")
    ns.Slash("flag Primarch")
    eq(ns.db.players["primarch-stitch"], nil, "not matched by first name")
    eq(ns.db.players["primarch-whitemane"].private, true, "home realm as before")
end)

test("grouping with someone is remembered for a week", function()
    joinBadGroup()
    ok(ns.GroupedRecently("badlead-whitemane"), "leader")
    ok(ns.GroupedRecently("greedy raiders@whitemane", true), "their guild")
    M.SetGroup(nil)
    M.Advance(8 * 86400)
    eq(ns.GroupedRecently("badlead-whitemane"), false, "forgotten after a week")
end)

test("sync answers pack everything we know into a few messages", function()
    ns.NoteGrouped("badlead-whitemane")
    ns.FlagPlayer("badlead-whitemane", { name = "Badlead-Whitemane", kind = "kick", source = "you" }, true)
    ns.NoteGrouped("gone-whitemane")
    ns.FlagPlayer("gone-whitemane", { name = "Gone-Whitemane", kind = "kick", source = "you" }, true)
    ns.UnflagPlayer("gone-whitemane")
    for i = 1, 8 do hear(ns.EncodeFlag("P", ("target%d-mankrik"):format(i), { name = ("Target%d-Mankrik"):format(i), kind = "kick" }), "CHANNEL", "Ann-Faerlina") end
    hear(flagMsg(0), "CHANNEL", "Asker-Whitemane")
    M.Advance(10)
    M.sent = {}
    local msgs = ns.SyncMessages(0, nil, "asker-whitemane")
    local types, reporters = {}, {}
    for _, text in ipairs(msgs) do
        ok(#text <= 255, "fits in one addon message")
        for _, m in ipairs(ns.DecodeMessages(text)) do
            types[m.type] = (types[m.type] or 0) + 1
            if m.reporter then reporters[m.reporter] = true end
        end
    end
    eq(types.F, 1, "your shared flag")
    eq(types.X, 1, "your retraction")
    eq(types.R, 8, "reports you heard from others")
    eq(reporters["asker-whitemane"], nil, "the asker's own reports aren't sent back")
    ok(#msgs < 10, "batched (" .. #msgs .. " messages)")
end)

test("upgraded sync sends every same-day record while legacy sync stays capped", function()
    for i = 1, 150 do
        ns.db.players["target" .. i .. "-mankrik"] = { source = "you", when = time(), kind = "kick" }
    end
    local function count(messages)
        local total = 0
        for _, text in ipairs(messages) do total = total + #ns.DecodeMessages(text) end
        return total
    end
    eq(count(ns.SyncMessages(0)), 120, "legacy cap")
    eq(count(ns.SyncMessages(0, nil, nil, true)), 150, "all records")
    eq(ns.DecodeMessage(ns.EncodeQuery(0, true)).full, true, "full sync request")
end)

test("full replies never go past 400 records", function()
    for i = 1, 450 do
        ns.db.players["target" .. i .. "-mankrik"] = { source = "you", when = time(), kind = "kick" }
    end
    local total = 0
    for _, text in ipairs(ns.SyncMessages(0, nil, nil, true)) do total = total + #ns.DecodeMessages(text) end
    eq(total, 400, "capped")
end)

test("a passed-on withdrawal with a future day can't block the reporter's own flag", function()
    local key, reporter = "badlead-whitemane", "ann-faerlina"
    local id = ns.RecordId("P", key, reporter)
    hear(relayMsg(reporter), "GUILD", "Relayer-Whitemane")
    eq(ns.Status(key).cPlayer, 1, "relayed report stored")
    hear(("1~Y~P~Badlead-Whitemane~Ann-Faerlina~%d~%d"):format(ns.Today() + 1, time() + 86000), "GUILD", "Relayer-Whitemane")
    eq(ns.Status(key).cPlayer, 0, "withdrawal applied")
    ok(ns.db.retracted[id] <= ns.Today(), "day clamped")
    ok(ns.db.withdrawalRev[id] <= time(), "rev clamped")
    hear(flagMsg(0), "GUILD", "Ann-Faerlina")
    eq(ns.Status(key).cPlayer, 1, "their own flag went through")
    eq(ns.db.retracted[id], nil, "marker cleared")
end)

test("a passed-on withdrawal from someone who didn't relay is ignored", function()
    hear(relayMsg("ann-faerlina"), "GUILD", "Relayer-Whitemane")
    hear(("1~Y~P~Badlead-Whitemane~Ann-Faerlina~%d~%d"):format(ns.Today(), time()), "GUILD", "Other-Whitemane")
    eq(ns.Status("badlead-whitemane").cPlayer, 1, "still there")
    eq(ns.db.retracted[ns.RecordId("P", "badlead-whitemane", "ann-faerlina")], nil, "no marker")
end)

test("the reporter's own withdrawal still blocks an older passed-on report", function()
    local id = ns.RecordId("P", "badlead-whitemane", "ann-faerlina")
    hear(flagMsg(0), "GUILD", "Ann-Faerlina")
    hear(ns.EncodeRetract("P", "badlead-whitemane", nil, ns.Today(), time()), "GUILD", "Ann-Faerlina")
    eq(ns.db.retractedBy[id], "self", "marked as theirs")
    hear(relayMsg("ann-faerlina", 1), "GUILD", "Relayer-Whitemane")
    eq(ns.Status("badlead-whitemane").cPlayer, 0, "not brought back")
end)

test("late direct flags and withdrawals do not undo newer edits", function()
    local sender = "Ann-Faerlina"
    local key = "target-mankrik"
    local id = ns.RecordId("P", key, "ann-faerlina")
    local rev = time()
    local flag = ns.EncodeFlag("P", key, { kind = "kick", rev = rev })
    local withdrawal = ns.EncodeRetract("P", key, nil, nil, rev + 1)
    hear(flag, "CHANNEL", sender)
    hear(withdrawal, "CHANNEL", sender)
    hear(flag, "CHANNEL", sender)
    eq(ns.db.withdrawalRev[id], rev + 1, "withdrawal survived")
    eq(ns.db.community.players[key], nil, "old flag ignored")
    hear(ns.EncodeFlag("P", key, { kind = "kick", rev = rev + 2 }), "CHANNEL", sender)
    hear(withdrawal, "CHANNEL", sender)
    eq(ns.db.community.players[key]["ann-faerlina"].rev, rev + 2, "new flag survived")
end)

test("a query isn't answered with what someone else already sent", function()
    hear(flagMsg(0), "GUILD", "Ann-Faerlina")
    M.Advance(10)
    M.sent = {}
    hear(ns.EncodeQuery(0), "GUILD", "Asker-Whitemane")
    hear("1~B~" .. relayMsg("ann-faerlina"):sub(3), "GUILD", "Quick-Whitemane")
    M.Advance(20)
    eq(#M.sent, 0, "nothing left to add")
end)

test("no answers on a scope you don't share with", function()
    hear(flagMsg(0), "GUILD", "Ann-Faerlina")
    ns.Slash("share guild off")
    M.Advance(10)
    M.sent = {}
    hear(ns.EncodeQuery(0), "GUILD", "Asker-Whitemane")
    M.Advance(20)
    eq(#M.sent, 0, "stayed quiet")
end)

test("joining a group asks it for its lists", function()
    joinBadGroup()
    M.Advance(10)
    local asked = false
    for _, m in ipairs(M.sent) do
        local d = ns.DecodeMessage(m.text)
        if d and d.type == "Q" and m.chatType == "PARTY" then asked = true end
    end
    ok(asked, "query sent to the party")
end)

test("pruning keeps the report store bounded", function()
    local old = ns.LIMITS.total
    ns.LIMITS.total = 3
    hear(flagMsg(5), "GUILD", "Ann-Faerlina")
    hear(flagMsg(1), "GUILD", "Bob-Faerlina")
    hear(relayMsg("Cat-Faerlina", 0), "GUILD", "Relayer-Whitemane")
    hear(relayMsg("Dan-Faerlina", 0), "GUILD", "Relayer-Whitemane")
    ns.Prune()
    ns.LIMITS.total = old
    local reports = ns.db.community.players["badlead-whitemane"]
    local n = 0
    for _ in pairs(reports) do n = n + 1 end
    eq(n, 3, "capped")
    ok(reports["ann-faerlina"] and reports["bob-faerlina"], "first hand reports kept over relayed ones")
    eq(ns.db.relayCounts["relayer-whitemane"], 1, "relay counts recounted")
end)

local function sentRecords(kind)
    local out = {}
    for _, s in ipairs(M.sent) do
        for _, m in ipairs(ns.DecodeMessages(s.text) or {}) do
            if not kind or m.type == kind then out[#out + 1] = { chatType = s.chatType, m = m } end
        end
    end
    return out
end
local function onScope(list, chatType)
    local n = 0
    for _, x in ipairs(list) do if x.chatType == chatType then n = n + 1 end end
    return n
end

test("a new report is passed on to your other channels within seconds", function()
    joinBadGroup()
    ns.Slash("share channel on")
    M.Advance(10)
    M.sent = {}
    hear(flagMsg(0, 2), "GUILD", "Ann-Faerlina")
    M.Advance(12)
    local relays = sentRecords("R")
    eq(onScope(relays, "PARTY"), 1, "to the group")
    eq(onScope(relays, "CHANNEL"), 1, "to the union channel")
    eq(onScope(relays, "GUILD"), 0, "not back where it came from")
    eq(relays[1].m.reporter, "ann-faerlina", "keeps the original reporter")
    eq(relays[1].m.count, 2, "and their count")
    M.sent = {}
    hear(flagMsg(0, 2), "GUILD", "Ann-Faerlina")
    M.Advance(12)
    eq(#sentRecords("R"), 0, "only passed on the first time")
end)

test("reports aren't passed on where someone else already did", function()
    joinBadGroup()
    M.Advance(10)
    M.sent = {}
    hear(flagMsg(0), "GUILD", "Ann-Faerlina")
    hear(relayMsg("ann-faerlina"), "PARTY", "Quick-Whitemane")
    M.Advance(12)
    eq(#sentRecords("R"), 0, "nothing left to pass on")
end)

test("retractions are passed on too", function()
    joinBadGroup()
    hear(flagMsg(1), "GUILD", "Ann-Faerlina")
    M.Advance(20)
    M.sent = {}
    hear(ns.EncodeRetract("P", "badlead-whitemane", { name = "Badlead-Whitemane" }), "GUILD", "Ann-Faerlina")
    M.Advance(12)
    local y = sentRecords("Y")
    eq(#y, 1, "retraction passed on")
    eq(y[1].chatType, "PARTY", "to the group")
    eq(y[1].m.reporter, "ann-faerlina", "for the right reporter")
end)

test("passing on can be switched off and is rate limited", function()
    joinBadGroup()
    M.Advance(10)
    ns.Slash("set forward off")
    M.sent = {}
    hear(flagMsg(0), "GUILD", "Ann-Faerlina")
    M.Advance(12)
    eq(#sentRecords("R"), 0, "off")
    ns.Slash("set forward on")
    local old = ns.LIMITS.forwardPerMinute
    ns.LIMITS.forwardPerMinute = 2
    for i = 1, 4 do hear(flagMsg(0), "GUILD", ("Rep%s-Faerlina"):format(string.char(96 + i))) end
    M.Advance(12)
    ns.LIMITS.forwardPerMinute = old
    eq(#sentRecords("R"), 2, "capped per minute, the rest waits for the next sync")
end)

test("passed-on reports count as whoever passed them on, even under real people's names", function()
    hear(ns.EncodeQuery(0), "CHANNEL", "Ann-Faerlina")
    hear(ns.EncodeQuery(0), "CHANNEL", "Bob-Faerlina")
    hear(relayMsg("ann-faerlina"), "GUILD", "Liar-Whitemane")
    hear(relayMsg("bob-faerlina"), "GUILD", "Liar-Whitemane")
    hear(relayMsg("carl-faerlina"), "GUILD", "Liar-Whitemane")
    local s = ns.Status("badlead-whitemane")
    eq(s.cPlayer, 3, "all three stored")
    eq(s.flagged, false, "one person passing them on is one source, even with names we've heard from")
    hear(relayMsg("dana-faerlina"), "GUILD", "Relayer-Whitemane")
    eq(ns.Status("badlead-whitemane").flagged, true, "a second person passing one on makes two")
end)

test("anyone sending too many messages in a minute gets ignored", function()
    for i = 1, ns.LIMITS.floodPerMinute do hear(ns.EncodeQuery(0), "CHANNEL", "Flooder-Faerlina") end
    eq(ns.db.distrust["flooder-faerlina"], nil, "up to the limit is fine")
    hear(ns.EncodeQuery(0), "CHANNEL", "Flooder-Faerlina")
    eq(ns.db.distrust["flooder-faerlina"], "auto", "one more and they're ignored")
    ok(M.chat[#M.chat]:find("more than 60 messages in a minute", 1, true), "says why")
    hear(flagMsg(0), "CHANNEL", "Flooder-Faerlina")
    eq(ns.db.community.players["badlead-whitemane"], nil, "nothing from them counts after that")
    hear(flagMsg(0), "CHANNEL", "Honest-Faerlina")
    ok(ns.db.community.players["badlead-whitemane"]["honest-faerlina"], "other people are fine")
    M.Advance(61)
    for i = 1, 30 do hear(ns.EncodeQuery(0), "CHANNEL", "Busy-Faerlina") end
    M.Advance(61)
    for i = 1, 30 do hear(ns.EncodeQuery(0), "CHANNEL", "Busy-Faerlina") end
    eq(ns.db.distrust["busy-faerlina"], nil, "the count starts over every minute")
end)

test("strangers need more reporters than people you know", function()
    ns.db.settings.strangerThreshold = 4
    for i = 1, 3 do hear(flagMsg(0), "CHANNEL", ("Alt%s-Faerlina"):format(string.char(96 + i))) end
    eq(ns.Status("badlead-whitemane").flagged, false, "three strangers on the channel aren't enough")
    hear(flagMsg(0), "CHANNEL", "Altd-Faerlina")
    eq(ns.Status("badlead-whitemane").flagged, true, "four are")
    ns.Slash("set strangers off")
    eq(ns.db.settings.countStrangers, false, "/su set strangers off")
    eq(ns.Status("badlead-whitemane").flagged, false, "strangers turned off don't count at all")
    eq(ns.Status("badlead-whitemane").cPlayer, 4, "their reports are still kept")
    ns.Slash("set strangers on")
    eq(ns.Status("badlead-whitemane").flagged, true, "and count again when turned back on")
end)

test("two people you know are enough", function()
    ns.db.settings.strangerThreshold = 4
    ns.db.settings.trustGuildmates = false
    ns.NoteGrouped("friend-faerlina")
    hear(flagMsg(0), "CHANNEL", "Friend-Faerlina")
    hear(flagMsg(0), "CHANNEL", "Stranger-Faerlina")
    eq(ns.Status("badlead-whitemane").flagged, false, "one person you know and one stranger isn't enough")
    hear(flagMsg(0), "GUILD", "Guildie-Whitemane")
    eq(ns.Status("badlead-whitemane").flagged, true, "a second person you know is")
    ns.Slash("set strangers off")
    eq(ns.Status("badlead-whitemane").flagged, true, "people you know still count with strangers off")
    ns.Slash("set strangers 3")
    eq(ns.db.settings.strangerThreshold, 3, "/su set strangers <n> still sets the number")
    local controls = ns.OptionControls()
    ok(controls.strangerThreshold and controls.countStrangers, "both are in the options")
end)

test("purge clears other people's reports and keeps your own flags", function()
    ns.FlagPlayer("mine-whitemane", { name = "Mine-Whitemane", kind = "kick", source = "you" }, true)
    hear(flagMsg(0), "CHANNEL", "Chan-Faerlina")
    hear(flagMsg(0), "GUILD", "Guildie-Whitemane")
    hear(relayMsg("Ann-Faerlina"), "GUILD", "Relayer-Whitemane")
    local reports = ns.db.community.players["badlead-whitemane"]
    ok(reports["chan-faerlina"].at, "arrival time kept")
    eq(reports["ann-faerlina"].ch, "GUILD", "arrival channel kept for passed-on reports")

    ns.Slash("purge channel")
    eq(reports["chan-faerlina"], nil, "the channel report is gone")
    ok(reports["guildie-whitemane"] and reports["ann-faerlina"], "the rest stay")
    ns.Slash("purge relays")
    eq(reports["ann-faerlina"], nil, "the passed-on report is gone")
    ok(reports["guildie-whitemane"], "the first hand guild report stays")
    reports["guildie-whitemane"].at = time() - 7200
    ns.Slash("purge since 1")
    ok(reports["guildie-whitemane"], "anything older than the hour stays")
    ns.db.retracted[ns.RecordId("P", "x-whitemane", "someone-whitemane")] = ns.Today()
    ns.db.retracted[ns.RecordId("P", "y-whitemane", ns.playerKey)] = ns.Today()
    ns.Slash("purge all")
    eq(ns.db.community.players["badlead-whitemane"], nil, "everything from others is gone")
    ok(ns.db.players["mine-whitemane"], "your own flag is untouched")
    eq(ns.db.reporterCounts["guildie-whitemane"] or 0, 0, "counts kept in step")
    eq(ns.db.retracted[ns.RecordId("P", "x-whitemane", "someone-whitemane")], nil, "other people's withdrawals cleared")
    ok(ns.db.retracted[ns.RecordId("P", "y-whitemane", ns.playerKey)], "your own withdrawals kept")
    ns.Slash("purge")
    ok(M.chat[#M.chat]:find("Usage: /su purge", 1, true), "usage without a scope")
end)

test("the clear community reports button asks first", function()
    local _, panel = ns.OptionControls()
    hear(flagMsg(0), "GUILD", "Guildie-Whitemane")
    panel.purgeButton.scripts.OnClick(panel.purgeButton)
    eq(M.popups[#M.popups].which, "SUMMONERSUNION_PURGE", "asks first")
    ok(ns.db.community.players["badlead-whitemane"], "nothing cleared yet")
    StaticPopupDialogs.SUMMONERSUNION_PURGE.OnAccept()
    eq(ns.db.community.players["badlead-whitemane"], nil, "cleared")
end)

test("a forged report in your name gets withdrawn", function()
    M.Advance(10)
    M.sent = {}
    hear(relayMsg("mylock-whitemane"), "GUILD", "Liar-Whitemane")
    M.Advance(3)
    local x = sentRecords("X")
    eq(#x, 1, "withdrawal sent")
    eq(x[1].chatType, "GUILD", "where the forgery showed up")
    eq(ns.Status("badlead-whitemane").cPlayer, 0, "not stored")
    ok(ns.db.retracted[ns.RecordId("P", "badlead-whitemane", "mylock-whitemane")], "kept so syncs carry it")
    ns.NoteGrouped("realone-whitemane")
    ns.FlagPlayer("realone-whitemane", { name = "Realone-Whitemane", kind = "kick", source = "you" }, true)
    M.Advance(10)
    M.sent = {}
    hear(relayMsg("mylock-whitemane", 0, 1, "Realone-Whitemane"), "GUILD", "Friend-Whitemane")
    M.Advance(3)
    eq(#sentRecords("X"), 0, "nothing withdrawn")
end)

test("you're asked once to join the union channel, and it stays opt-in", function()
    eq(ns.db.settings.shareChannel, false, "off by default")
    ns.SuggestChannel()
    eq(#M.popups, 1, "asked")
    eq(M.popups[1].which, "SUMMONERSUNION_CHANNEL", "the channel prompt")
    ns.SuggestChannel()
    eq(#M.popups, 1, "only once")
    eq(ns.db.settings.shareChannel, false, "nothing joined without a click")
    StaticPopupDialogs.SUMMONERSUNION_CHANNEL.OnAccept()
    eq(ns.db.settings.shareChannel, true, "joined after clicking")
    eq(M.channels.SummonersUnion, 5, "in the channel")
    ok(M.chat[#M.chat]:find("every union member on your realm", 1, true), "says what it does")
    ns.ResetSettings()
    ns.SuggestChannel()
    eq(#M.popups, 1, "resetting the options doesn't ask again")
end)

test("people already in the channel aren't asked", function()
    ns.db.settings.shareChannel = true
    ns.SuggestChannel()
    eq(#M.popups, 0, "not asked")
end)


test("protected units from the game are left alone instead of erroring", function()
    local secret = setmetatable({}, { __tostring = function() return "<secret>" end })
    local oldSecret, oldIsPlayer, oldExists = issecretvalue, UnitIsPlayer, UnitExists
    issecretvalue = function(v) return v == secret end
    UnitIsPlayer = function(u) if u == secret then error("Secret values are only allowed during untainted execution") end return oldIsPlayer(u) end
    UnitExists = function(u) if u == secret then error("Secret values are only allowed during untainted execution") end return oldExists(u) end
    local okKey, key = pcall(ns.UnitKey, secret)
    issecretvalue, UnitIsPlayer, UnitExists = oldSecret, oldIsPlayer, oldExists
    ok(okKey, "UnitKey didn't error")
    eq(key, nil, "no key for a protected unit")
end)

local function kickAndFlag(guid)
    joinBadGroup()
    summon("Tank", guid .. "a"); summon("Healer", guid .. "b"); summon("Dps", guid .. "c")
    M.Advance(120)
    getKicked()
    local d = M.popups[#M.popups].data
    StaticPopupDialogs.SUMMONERSUNION_KICKED.OnAccept(nil, d)
    return ns.db.players["badlead-whitemane"], d
end

test("a confirmed summon-kick is remembered as its own incident", function()
    local r, d = kickAndFlag("k1")
    eq(#r.incidents, 1, "incidents")
    local inc = r.incidents[1]
    eq(inc.zone, "Molten Core", "zone")
    eq(inc.summons, 3, "summons")
    eq(inc.kind, "kick", "kind")
    eq(inc.lastSummon, d.lastSummon, "last summon")
    ok(inc.when >= d.lastSummon + 120, "when")
    eq(table.concat(inc.summoned, ","), "Tank,Healer,Dps", "who was summoned")
    M.Advance(600)
    r = kickAndFlag("k2")
    eq(#r.incidents, 2, "second kick appends")
    eq(r.times, 2, "times")
    ok(r.incidents[2].when > r.incidents[1].when, "newest last")
    for i = 1, 12 do ns.FlagPlayer("badlead-whitemane", { kind = "kick", summons = 1, source = "you",
        incident = { when = time() + i, zone = "Z" .. i, summons = 1, kind = "kick" } }, true) end
    eq(#r.incidents, 10, "history capped")
    eq(r.incidents[10].zone, "Z12", "newest kept")
    eq(r.incidents[1].zone, "Z3", "oldest dropped")
    ns.FlagByHand("badlead-whitemane", "Badlead-Whitemane")
    eq(#r.incidents, 10, "a hand flag keeps the history")
end)

test("hand flags record no incident and can't be drafted", function()
    ns.Slash("flag Badlead")
    eq(ns.db.players["badlead-whitemane"].incidents, nil, "no incidents")
    ns.Slash("report Badlead")
    ok(M.chat[#M.chat]:find("You flagged them by hand", 1, true), "hand-flag reason")
    local text, why = ns.ReportDraft("badlead-whitemane")
    eq(text, nil, "no draft")
    ok(why:find("by hand", 1, true), "reason returned")
    ns.Slash("report Nobody")
    ok(M.chat[#M.chat]:find("You haven't flagged them.", 1, true), "not flagged reason")
end)

test("imported or passed-on flags can't be drafted", function()
    ns.ImportText(ns.Export({ players = { ["x-whitemane"] = { name = "X-Whitemane", when = time(), kind = "kick" } }, guilds = {} }))
    ns.Slash("report X")
    ok(M.chat[#M.chat]:find("This flag came from other players", 1, true), "imported reason")
    ns.FlagPlayer("y-whitemane", { name = "Y-Whitemane", kind = "kick", source = "community" }, true)
    local text, why = ns.ReportDraft("y-whitemane")
    eq(text, nil, "no draft")
    ok(why:find("other players", 1, true), "community reason")
end)

test("the report draft lists what you saw and sends nothing", function()
    local r = kickAndFlag("d1")
    M.Advance(5)
    M.sent = {}
    local text = assert(ns.ReportDraft("badlead-whitemane"))
    ok(text:find("Summon-kicking: Badlead-Whitemane", 1, true), "name")
    ok(text:find(ns.TimeText(r.incidents[1].when) .. " Molten Core: I summoned 3 players for them, then they removed me from the group 2 min later.", 1, true), "incident line")
    ok(text:find("https://us.support.blizzard.com/en/help/article/42673", 1, true), "code of conduct")
    ok(text:find("Blizzard penalizes false reports", 1, true), "false report reminder")
    local short = text:match("^(.-)\n\n")
    ok(#short < 250, "short enough for the comment box")
    ok(not text:find("[\128-\255]"), "ascii only")
    ns.Slash("report Badlead")
    local box = _G.SummonersUnionIO
    eq(box.title.text, "Report draft for Badlead-Whitemane", "window title")
    eq(box.edit:GetText(), text, "draft in the box")
    M.Advance(30)
    eq(#M.sent, 0, "nothing sent")
end)

test("report drafts word disbands and quick kicks, newest first, five at most", function()
    local now = time()
    for i = 1, 7 do
        local last = now
        if i == 6 then last = now + i * 86400 - 30 elseif i == 5 then last = nil end
        ns.FlagPlayer("z-whitemane", { name = "Z-Whitemane", kind = "kick", summons = 1, source = "you",
            incident = { when = now + i * 86400, zone = "Zone" .. i, summons = i, kind = i == 7 and "disband" or "kick",
                lastSummon = last } }, true)
    end
    local text = ns.ReportDraft("z-whitemane")
    local block = text:match("^(.-)\n\n")
    local lines = {}
    for l in (block .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = l end
    eq(#lines, 6, "header plus five incidents")
    ok(lines[2]:find("Zone7: I summoned 7 players for them, then they disbanded the group", 1, true), "disband, newest first")
    ok(lines[3]:find("less than a minute later.", 1, true), "under a minute")
    ok(lines[4]:find("removed me from the group.$"), "no timing without a last summon")
    ok(not block:find("Zone2", 1, true), "older ones left out")
    ns.FlagPlayer("one-whitemane", { kind = "kick", source = "you", incident = { when = now, summons = 1, kind = "kick", lastSummon = now - 60 } }, true)
    ok(ns.ReportDraft("one-whitemane"):find(": I summoned 1 player for them, then they removed me from the group 1 min later.", 1, true), "one summon")
end)

test("incidents never go out in shared messages or exports", function()
    local r = kickAndFlag("n1")
    M.Advance(5)
    ok(r.incidents, "has incidents")
    local msg = ns.EncodeFlag("P", "badlead-whitemane", r)
    ok(not msg:find("Molten Core", 1, true), "no zone in the message")
    ok(not msg:find("Tank", 1, true), "no summoned names in the message")
    ok(#M.sent > 0, "the flag itself was shared")
    for _, s in ipairs(M.sent) do ok(not s.text:find("Molten Core", 1, true) and not s.text:find("Tank", 1, true), "nothing sent has incidents") end
    local text = ns.Export(ns.db)
    ok(not text:find("Molten Core", 1, true), "no zone in the export")
    ok(not text:find("Tank", 1, true), "no names in the export")
    local fresh = { players = {}, guilds = {}, community = { players = {}, guilds = {} }, distrust = {}, reporterCounts = {}, settings = ns.db.settings }
    ns.db = fresh
    local okImport, res = ns.ImportText(text)
    ok(okImport, "import works")
    eq(res.players, 1, "player imported")
    eq(fresh.players["badlead-whitemane"].incidents, nil, "no incidents imported")
end)

test("the right-click menu offers a report draft only with incidents", function()
    local function entries()
        M.units.target = { name = "Badlead", guild = "Greedy Raiders" }
        local root = M.OpenMenu("MENU_UNIT_PLAYER", { unit = "target" })
        M.units.target = nil
        local out = {}
        for _, e in ipairs(root.items[#root.items].items) do out[e.text] = e end
        return out
    end
    eq(entries()["Draft a Blizzard report"], nil, "not flagged")
    ns.FlagByHand("badlead-whitemane", "Badlead-Whitemane")
    eq(entries()["Draft a Blizzard report"], nil, "hand flag")
    kickAndFlag("m1")
    local e = entries()["Draft a Blizzard report"]
    ok(e, "shown with incidents")
    e.fn()
    eq(_G.SummonersUnionIO.title.text, "Report draft for Badlead-Whitemane", "opens the draft")
    ns.UnflagPlayer("badlead-whitemane")
    eq(entries()["Draft a Blizzard report"], nil, "gone after unflag")
end)

local function importOne(kind, key, rec)
    local data = { players = {}, guilds = {} }
    data[kind == "P" and "players" or "guilds"][key] = rec
    ok(ns.ImportText(ns.Export(data)), "import worked")
end

test("your flag on an imported player stays private until you group with them", function()
    importOne("P", "x-whitemane", { name = "X-Whitemane", when = time(), kind = "kick" })
    M.Advance(5)
    M.sent = {}
    ns.FlagPlayer("x-whitemane", { name = "X-Whitemane", kind = "manual", source = "you" }, true)
    local r = ns.db.players["x-whitemane"]
    eq(r.source, "you", "now yours")
    eq(r.private, true, "private")
    M.Advance(5)
    for _, x in ipairs(sentRecords("F")) do ok(x.m.key ~= "x-whitemane", "not sent") end
    for _, m in ipairs(ns.SyncMessages(0)) do ok(not m:find("x-whitemane", 1, true), "not in sync answers") end
end)

test("your flag on an imported player you grouped with is shared", function()
    importOne("P", "x-whitemane", { name = "X-Whitemane", when = time(), kind = "kick" })
    ns.NoteGrouped("x-whitemane")
    M.Advance(5)
    M.sent = {}
    ns.FlagPlayer("x-whitemane", { name = "X-Whitemane", kind = "manual", source = "you" }, true)
    local r = ns.db.players["x-whitemane"]
    eq(r.source, "you", "now yours")
    eq(r.private, nil, "not private")
    M.Advance(5)
    local n = 0
    for _, x in ipairs(sentRecords("F")) do if x.m.key == "x-whitemane" then n = n + 1 end end
    ok(n > 0, "shared")
end)

test("your flag on an imported guild stays private without grouping", function()
    importOne("G", "greedy raiders@whitemane", { name = "Greedy Raiders", when = time(), kind = "kick" })
    M.Advance(5)
    M.sent = {}
    ns.FlagGuild("greedy raiders@whitemane", { name = "Greedy Raiders", kind = "manual", source = "you" }, true)
    local r = ns.db.guilds["greedy raiders@whitemane"]
    eq(r.source, "you", "now yours")
    eq(r.private, true, "private")
    M.Advance(5)
    for _, x in ipairs(sentRecords("F")) do ok(x.m.key ~= "greedy raiders@whitemane", "not sent") end
end)

test("flagging someone again keeps your earlier flag's sharing", function()
    ns.NoteGrouped("y-whitemane")
    ns.FlagPlayer("y-whitemane", { name = "Y-Whitemane", kind = "manual", source = "you" }, true)
    eq(ns.db.players["y-whitemane"].private, nil, "shared first")
    ns.db.seen["y-whitemane"] = nil
    ns.FlagPlayer("y-whitemane", { name = "Y-Whitemane", kind = "manual", source = "you" }, true)
    eq(ns.db.players["y-whitemane"].private, nil, "still shared")
    ns.FlagPlayer("z-whitemane", { name = "Z-Whitemane", kind = "manual", source = "you" }, true)
    ns.FlagPlayer("z-whitemane", { name = "Z-Whitemane", kind = "manual", source = "you" }, true)
    eq(ns.db.players["z-whitemane"].private, true, "private twice stays private")
end)

local function leadCustomers(...)
    M.units.player.leader = true
    local members = {}
    for i, name in ipairs({ ... }) do members[i] = { name = name, guild = name == "Buyer" and "Cheap Folk" or nil } end
    M.SetGroup(members)
    M.Fire("GROUP_JOINED")
    M.Fire("GROUP_ROSTER_UPDATE")
end
local function memberLeaves(name)
    local left = {}
    for i = 1, 4 do
        local m = M.units["party" .. i]
        if m and m.name ~= name then left[#left + 1] = m end
    end
    M.SetGroup(left)
    M.Fire("GROUP_ROSTER_UPDATE")
end

test("someone leaving right after you summon them asks if they paid", function()
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    M.Advance(150)
    memberLeaves("Buyer")
    eq(#M.popups, 1, "prompts shown")
    eq(M.popups[1].which, "SUMMONERSUNION_LEFT", "the leave prompt")
    eq(M.popups[1].text, "Buyer-Whitemane left the group 2 minutes after your summon. Did they pay?\n\nNo trade from them seen. If they paid another way, click They paid.", "wording")
    local d = M.popups[1].data
    eq(d.key, "buyer-whitemane", "who")
    eq(StaticPopupDialogs.SUMMONERSUNION_LEFT.button1, "Flag player", "flag button")
    eq(StaticPopupDialogs.SUMMONERSUNION_LEFT.button2, "They paid", "paid button")
    eq(StaticPopupDialogs.SUMMONERSUNION_LEFT.OnCancel, nil, "they paid does nothing")
    eq(ns.db.players["buyer-whitemane"], nil, "nothing flagged before you click")
    M.sent = {}
    StaticPopupDialogs.SUMMONERSUNION_LEFT.OnAccept(nil, d)
    M.Advance(5)
    local r = ns.db.players["buyer-whitemane"]
    ok(r, "flagged")
    eq(r.kind, "manual", "kind every client and the server knows")
    eq(r.reason, "left without paying after a summon", "reason")
    eq(r.guild, "Cheap Folk", "guild kept")
    eq(r.source, "you", "your flag")
    eq(r.private, nil, "shared, you grouped with them")
    eq(ns.db.guilds["cheap folk@whitemane"], nil, "guild not flagged")
    local shared = false
    for _, m in ipairs(M.sent) do
        if m.text:find("Buyer-Whitemane", 1, true) then shared = true end
    end
    ok(shared, "the flag was shared")
end)

test("the leave prompt only asks about the person you summoned", function()
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    memberLeaves("Friend")
    eq(#M.popups, 0, "someone you didn't summon")
    memberLeaves("Buyer")
    eq(#M.popups, 1, "the one you summoned")
end)

test("without a known summon target anyone leaving in the window counts", function()
    leadCustomers("Buyer", "Friend")
    summon(nil, "c1")
    memberLeaves("Friend")
    eq(#M.popups, 1, "prompts shown")
    eq(M.popups[1].data.key, "friend-whitemane", "who")
end)

test("leaving after the leave window doesn't prompt", function()
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    M.Advance(6 * 60)
    memberLeaves("Buyer")
    eq(#M.popups, 0, "prompts shown")
    ns.Slash("set leftwindow 10")
    eq(ns.db.settings.leaveWindowMinutes, 10, "window set")
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c2")
    M.Advance(6 * 60)
    memberLeaves("Buyer")
    eq(#M.popups, 1, "longer window prompts")
end)

test("leaving without being summoned or with the prompt off doesn't ask", function()
    leadCustomers("Buyer", "Friend")
    memberLeaves("Buyer")
    eq(#M.popups, 0, "no summons")
    ns.Slash("set leftprompt off")
    eq(ns.db.settings.promptOnLeave, false, "setting off")
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    memberLeaves("Buyer")
    eq(#M.popups, 0, "prompt off")
end)

test("kicking someone yourself doesn't ask if they paid", function()
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    UninviteUnit("Buyer")
    M.Fire("GROUP_ROSTER_UPDATE")
    eq(#M.popups, 0, "kicked in a bigger party")
    leadCustomers("Buyer")
    summon("Buyer", "c2")
    UninviteUnit("Buyer")
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Fire("GROUP_LEFT")
    M.Advance(3)
    eq(#M.popups, 0, "kicked the only other person")
end)

test("the last customer leaving a two person party still asks", function()
    leadCustomers("Buyer")
    summon("Buyer", "c1")
    M.SetGroup(nil)
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Fire("CHAT_MSG_SYSTEM", ERR_GROUP_DISBANDED)
    M.Fire("GROUP_LEFT")
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Advance(3)
    eq(#M.popups, 1, "asked once")
    eq(M.popups[1].which, "SUMMONERSUNION_LEFT", "the leave prompt")
    eq(M.popups[1].data.key, "buyer-whitemane", "who")
end)

test("leaving or disbanding a group yourself doesn't ask", function()
    leadCustomers("Buyer")
    summon("Buyer", "c1")
    LeaveParty()
    M.Fire("CHAT_MSG_SYSTEM", ERR_LEFT_GROUP_YOU)
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Fire("GROUP_LEFT")
    M.Advance(3)
    eq(#M.popups, 0, "you left")
    leadCustomers("Buyer", "Friend")
    summon(nil, "c2")
    M.Fire("CHAT_MSG_SYSTEM", ERR_GROUP_DISBANDED)
    M.SetGroup(nil)
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Advance(3)
    eq(#M.popups, 0, "a bigger group going away all at once")
end)

test("the leave prompt skips raids, followers and repeat askers", function()
    leadCustomers("Buyer", "Friend")
    M.raid = true
    summon("Buyer", "c1")
    memberLeaves("Buyer")
    eq(#M.popups, 0, "raid")
    M.raid = false
    M.units.player.leader = nil
    leadCustomers("Buyer", "Friend")
    M.units.player.leader = nil
    M.Fire("GROUP_ROSTER_UPDATE")
    summon("Buyer", "c2")
    memberLeaves("Buyer")
    eq(#M.popups, 0, "you weren't leading")
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c3")
    memberLeaves("Buyer")
    eq(#M.popups, 1, "asked")
    M.units.party2 = { name = "Buyer" }
    M.Fire("GROUP_ROSTER_UPDATE")
    summon("Buyer", "c4")
    memberLeaves("Buyer")
    eq(#M.popups, 1, "only once per person per group")
end)

test("the leave prompt ignores secret summon targets", function()
    local old = issecretvalue
    issecretvalue = function(v) return v == "SECRET" end
    leadCustomers("Buyer", "Friend")
    local okCall = pcall(summon, "SECRET", "c1")
    issecretvalue = old
    ok(okCall, "no error")
    eq(#ns.CurrentSession().targets, 0, "secret target not kept")
end)

test("/su test left previews the leave prompt", function()
    ns.Slash("test left")
    eq(#M.popups, 1, "shown")
    eq(M.popups[1].which, "SUMMONERSUNION_LEFT", "the leave prompt")
    StaticPopupDialogs.SUMMONERSUNION_LEFT.OnAccept(nil, M.popups[1].data)
    eq(ns.db.players["example-realm"], nil, "preview flags nothing")
    ns.Slash("test")
    eq(M.popups[2].which, "SUMMONERSUNION_KICKED", "plain test still shows the kick prompt")
end)

test("someone who traded you money isn't asked about when they leave", function()
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    M.Trade("Buyer", 30000, true)
    eq(ns.PaidBy("buyer-whitemane"), 30000, "payment counted")
    M.Trade("Buyer", 20000, true, true)
    eq(ns.PaidBy("buyer-whitemane"), 50000, "old style message counts and trades add up")
    memberLeaves("Buyer")
    eq(#M.popups, 0, "no prompt for a payer")
end)

test("paying before the summon counts", function()
    leadCustomers("Buyer", "Friend")
    M.Trade("Buyer", 50000, true)
    summon("Buyer", "c1")
    memberLeaves("Buyer")
    eq(#M.popups, 0, "no prompt")
end)

test("a cancelled trade counts for nothing", function()
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    M.Trade("Buyer", 50000, false)
    M.Advance(10)
    M.Fire("UI_INFO_MESSAGE", 230, ERR_TRADE_COMPLETE)
    M.Trade("Buyer", 50000, false)
    M.Fire("UI_INFO_MESSAGE", 231, ERR_TRADE_CANCELLED)
    M.Fire("UI_INFO_MESSAGE", 230, ERR_TRADE_COMPLETE)
    eq(ns.PaidBy("buyer-whitemane"), 0, "nothing counted")
    memberLeaves("Buyer")
    eq(#M.popups, 1, "still asked")
    ok(M.popups[1].text:find("No trade from them seen", 1, true), "no trade line: " .. M.popups[1].text)
end)

test("a few copper is enough when no price was agreed", function()
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    M.Trade("Buyer", 50, true)
    memberLeaves("Buyer")
    eq(#M.popups, 0, "no prompt")
end)

test("trades outside a group or from someone else are ignored", function()
    M.Trade("Buyer", 50000, true)
    leadCustomers("Buyer", "Friend")
    eq(ns.PaidBy("buyer-whitemane"), 0, "not in a group")
    M.Trade("Friend", 50000, true)
    summon("Buyer", "c1")
    memberLeaves("Buyer")
    eq(#M.popups, 1, "someone else paying doesn't count for them")
end)

test("secret trade partners are skipped", function()
    local old = issecretvalue
    issecretvalue = function(v) return v == "SECRET" end
    leadCustomers("Buyer", "Friend")
    local okCall = pcall(M.Trade, "SECRET", 50000, true)
    issecretvalue = old
    ok(okCall, "no error")
    eq(ns.PaidBy("secret-whitemane"), 0, "nothing kept")
end)

test("the leave prompt never asks when your price is free", function()
    ns.db.settings.summonPrice = 0
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    memberLeaves("Buyer")
    eq(#M.popups, 0, "free summons")
end)

test("a leader who paid you isn't offered as a summon-kicker", function()
    joinBadGroup()
    M.Trade("Badlead", 100000, true)
    summon("Tank", "c1"); summon("Healer", "c2")
    getKicked()
    eq(#M.popups, 0, "paid leader kick")
    joinBadGroup()
    M.Trade("Badlead", 100000, true)
    summon("Tank", "c3")
    M.Fire("CHAT_MSG_SYSTEM", ERR_GROUP_DISBANDED)
    M.SetGroup(nil)
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Advance(3)
    eq(#M.popups, 0, "paid leader disband")
    joinBadGroup()
    M.Trade("Tank", 100000, true)
    summon("Tank", "c4")
    getKicked()
    eq(#M.popups, 1, "someone else paying doesn't cover the leader")
    eq(M.popups[1].which, "SUMMONERSUNION_KICKED", "kick prompt")
end)

test("the leave settings are in the options panel", function()
    local controls, panel = ns.OptionControls()
    panel:Show()
    eq(controls.promptOnLeave:GetChecked(), true, "on by default")
    eq(controls.leaveWindowMinutes.value.text, "5 min", "five minutes by default")
    controls.leaveWindowMinutes.Step(1)
    eq(ns.db.settings.leaveWindowMinutes, 10, "stepper up")
end)

local function summonMsgs(verb, chatType)
    local out = {}
    for _, s in ipairs(M.sent) do
        local v = s.text:match("^1~S~(%a+)")
        if v and (not verb or v == verb) and (not chatType or s.chatType == chatType) then out[#out + 1] = s end
    end
    return out
end
local function listMe(price)
    ns.Slash("summons on " .. (price or "5g"))
    M.Advance(3)
end
local function advertFrom(sender, price, zone, note, level, channel)
    hear(ns.EncodeSummon("on", tostring(price or 50000), tostring(level or 60), zone or "Orgrimmar", note or ""), channel or "GUILD", sender)
end
local function chatHas(text)
    return table.concat(M.chat, "\n"):find(text, 1, true) ~= nil
end
local function noChatText()
    eq(#M.chatSent, 0, "chat messages sent")
    for _, s in ipairs(M.sent) do eq(s.prefix, "SUMUNION", "addon prefix") end
end

test("only warlocks level 20 and up can offer summons", function()
    ns.isWarlock = false
    ns.Slash("summons on 5g")
    ns.isWarlock = true
    eq(ns.db.settings.offerSummons, false, "non-warlock refused")
    ok(chatHas("Only warlocks can list themselves"), "told why")
    M.level = 19
    ns.Slash("summons on 5g")
    eq(ns.db.settings.offerSummons, false, "low level refused")
    ok(chatHas("from level 20"), "level explained")
    M.level = 20
    M.chat = {}
    ns.Slash("summons on 5g")
    eq(ns.db.settings.offerSummons, true, "level 20 warlock can")
    eq(ns.db.settings.summonCharacter, "mylock-whitemane", "remembers which character")
    eq(#M.chat, 1, "one line explaining it")
    ok(chatHas("hidden addon messages"), "says how it's shared")
    ns.db.settings.summonCharacter = "otherlock-whitemane"
    eq(ns.OfferingSummons(), false, "another character's listing doesn't carry over")
    noChatText()
end)

test("summon prices parse gold, silver and plain numbers", function()
    eq(ns.ParsePrice("5g"), 50000, "5g")
    eq(ns.ParsePrice("5"), 50000, "plain number is gold")
    eq(ns.ParsePrice("50s"), 5000, "silver")
    eq(ns.ParsePrice("5g50s"), 55000, "gold and silver")
    eq(ns.ParsePrice("5g 50s"), 55000, "with a space")
    eq(ns.ParsePrice("1.5g"), 15000, "decimal gold")
    eq(ns.ParsePrice("2.5"), 25000, "decimal plain")
    eq(ns.ParsePrice("10c"), 10, "copper")
    eq(ns.ParsePrice("free"), 0, "free")
    eq(ns.ParsePrice("0"), 0, "zero")
    eq(ns.ParsePrice("abc"), nil, "garbage")
    eq(ns.ParsePrice("-1"), nil, "negative")
    eq(ns.ParsePrice("5g5g"), nil, "gold twice")
    eq(ns.ParsePrice(""), nil, "empty")
    eq(ns.ParsePrice("999999"), 99990000, "capped")
    eq(ns.MoneyText(55000), "5g 50s", "format")
    eq(ns.MoneyText(50000), "5g", "format gold")
    eq(ns.MoneyText(5010), "50s 10c", "format silver")
    eq(ns.MoneyText(0), "free", "format free")
    ns.Slash("summons on 7g50s")
    eq(ns.db.settings.summonPrice, 75000, "price from on")
    ns.Slash("summons price 3")
    eq(ns.db.settings.summonPrice, 30000, "price command")
    ns.Slash("summons price nope")
    eq(ns.db.settings.summonPrice, 30000, "bad price ignored")
    ns.Slash("summons on nope")
    ok(chatHas("Usage: /su summons on"), "usage on a bad price")
end)

test("summon notes are short plain text", function()
    eq(ns.CleanNote("  Org bank, fast ~|^ x  "), "Org bank, fast  x", "separators stripped")
    eq(ns.CleanNote("caf\195\169 time"), "caf time", "non-ASCII stripped")
    eq(#ns.CleanNote(string.rep("a", 80)), 40, "capped")
    ns.Slash("summons note  Ask for |cffff0000 Org~ ")
    eq(ns.db.settings.summonNote, "Ask for cffff0000 Org", "stored clean")
    ns.Slash("summons note")
    eq(ns.db.settings.summonNote, "", "cleared")
end)

test("turning summons on broadcasts once, then a heartbeat", function()
    ns.Slash("summons note Org bank")
    listMe("5g")
    local on = summonMsgs("on")
    eq(#on, 1, "one advert")
    eq(on[1].chatType, "GUILD", "on the guild scope")
    eq(on[1].text, "1~S~on~50000~60~Molten Core~Org bank", "advert format")
    ok(#on[1].text <= 255, "fits one message")
    ok(ns.SummonsListed(), "listed")
    M.sent = {}
    M.Advance(60)
    eq(#summonMsgs(), 0, "nothing more without a reason")
    M.Advance(230)
    eq(#summonMsgs(), 0, "no heartbeat before five minutes")
    M.Advance(45)
    eq(#summonMsgs("on"), 1, "one heartbeat after five minutes")
    M.Advance(240)
    eq(#summonMsgs("on"), 1, "and not another one right away")
    noChatText()
end)

test("summon adverts go to every sharing scope and follow zone changes", function()
    ns.Slash("share channel on")
    M.Advance(10)
    M.SetGroup({ { name = "Friend" } })
    listMe()
    M.Advance(30)
    local scopes = {}
    for _, s in ipairs(summonMsgs("on")) do scopes[s.chatType] = true end
    ok(scopes.GUILD and scopes.PARTY and scopes.CHANNEL, "guild, party and channel")
    M.sent = {}
    local old = GetRealZoneText
    GetRealZoneText = function() return "Orgrimmar" end
    M.Fire("ZONE_CHANGED_NEW_AREA")
    M.Advance(45)
    GetRealZoneText = old
    local on = summonMsgs("on", "GUILD")
    eq(#on, 1, "one new advert after the zone change")
    ok(on[1].text:find("~Orgrimmar~", 1, true), "new zone")
end)

test("summon adverts pause while AFK, in combat, in an instance or a raid", function()
    listMe()
    local function pausedBy(set, clear, event)
        M.sent = {}
        set()
        M.Fire(event, "player")
        M.Advance(40)
        eq(#summonMsgs("off"), 1, event .. ": unavailable sent")
        eq(ns.SummonsListed(), false, event .. ": not listed")
        eq(ns.db.settings.offerSummons, true, event .. ": setting kept")
        M.sent = {}
        M.Advance(310)
        eq(#summonMsgs("on"), 0, event .. ": no heartbeat while paused")
        clear()
        M.Fire(event, "player")
        M.Advance(40)
        eq(#summonMsgs("on"), 1, event .. ": back on")
        ok(ns.SummonsListed(), event .. ": listed again")
        M.sent = {}
        M.Advance(240)
        eq(#summonMsgs("on"), 0, event .. ": no second advert right after coming back")
    end
    pausedBy(function() M.afk = true end, function() M.afk = false end, "PLAYER_FLAGS_CHANGED")
    pausedBy(function() M.combat = true end, function() M.combat = false end, "PLAYER_REGEN_DISABLED")
    pausedBy(function() M.inInstance = true end, function() M.inInstance = false end, "PLAYER_ENTERING_WORLD")
    pausedBy(function() M.raid = true end, function() M.raid = false end, "GROUP_ROSTER_UPDATE")
    noChatText()
end)

test("a short fight doesn't send anything", function()
    listMe()
    M.Advance(60)
    M.sent = {}
    M.combat = true
    M.Fire("PLAYER_REGEN_DISABLED")
    M.Advance(2)
    M.combat = false
    M.Fire("PLAYER_REGEN_ENABLED")
    M.Advance(20)
    eq(#summonMsgs(), 0, "no messages")
end)

test("turning summons off sends unavailable right away", function()
    listMe()
    M.sent = {}
    ns.Slash("summons off")
    M.Advance(2)
    eq(#summonMsgs("off"), 1, "unavailable sent")
    eq(summonMsgs("off")[1].text, "1~S~off", "format")
    eq(ns.db.settings.offerSummons, false, "setting off")
    M.sent = {}
    M.Advance(400)
    eq(#summonMsgs(), 0, "nothing after")
    listMe()
    M.sent = {}
    M.Fire("PLAYER_LOGOUT")
    eq(#summonMsgs("off"), 1, "unavailable at logout without waiting for the queue")
end)

test("the summon board adds, refreshes, expires and drops warlocks", function()
    advertFrom("Lockone-Whitemane", 50000, "Orgrimmar", "fast")
    local b = ns.SummonBoard()
    eq(#b, 1, "added")
    eq(b[1].name, "Lockone-Whitemane", "name")
    eq(b[1].price, 50000, "price")
    eq(b[1].zone, "Orgrimmar", "zone")
    eq(b[1].note, "fast", "note")
    eq(b[1].level, 60, "level")
    M.Advance(600)
    advertFrom("Lockone-Whitemane", 30000, "Undercity")
    b = ns.SummonBoard()
    eq(#b, 1, "refreshed, not doubled")
    eq(b[1].price, 30000, "new price")
    eq(b[1].zone, "Undercity", "new zone")
    M.Advance(700)
    eq(#ns.SummonBoard(), 1, "still there inside 12 minutes")
    M.Advance(30)
    eq(#ns.SummonBoard(), 0, "expired")
    advertFrom("Locktwo-Whitemane")
    eq(#ns.SummonBoard(), 1, "second lock")
    hear(ns.EncodeSummon("off"), "GUILD", "Locktwo-Whitemane")
    eq(#ns.SummonBoard(), 0, "dropped on unavailable")
    advertFrom("Mylock-Whitemane")
    eq(#ns.SummonBoard(), 0, "your own advert ignored")
    advertFrom("Lowlock-Whitemane", 50000, "Org", "", 12)
    advertFrom("Badprice-Whitemane", -5)
    advertFrom("Whisperlock-Whitemane", 50000, "Org", "", 60, "WHISPER")
    eq(#ns.SummonBoard(), 0, "bad adverts and whispered adverts ignored")
    hear("1~S~on~50000~60~|cffff0000Org~|Hitem:1|h", "GUILD", "Colors-Whitemane")
    eq(ns.SummonBoard()[1].zone, "cffff0000Org", "no escape codes in the zone")
    eq(ns.SummonBoard()[1].note, "Hitem:1h", "no escape codes in the note")
end)

test("the summon board is capped", function()
    for i = 1, 105 do
        local name = "Lock" .. string.char(96 + math.floor((i - 1) / 26) + 1) .. string.char(96 + (i - 1) % 26 + 1) .. "-Whitemane"
        advertFrom(name)
        M.Advance(1)
    end
    eq(#ns.SummonBoard(), 100, "100 at most")
end)

test("distrusted and flagged warlocks never show on the board", function()
    ns.Slash("distrust Shady")
    advertFrom("Shady-Whitemane")
    eq(#ns.SummonBoard(), 0, "distrusted")
    advertFrom("Kicker-Whitemane")
    eq(#ns.SummonBoard(), 1, "listed")
    ns.FlagPlayer("kicker-whitemane", { name = "Kicker-Whitemane", kind = "kick", source = "you" }, true)
    eq(#ns.SummonBoard(), 0, "hidden once flagged")
    advertFrom("Kicker-Whitemane")
    eq(#ns.SummonBoard(), 0, "and not added back")
    hear(flagMsg(0), "GUILD", "Guildie-Whitemane")
    advertFrom("Badlead-Whitemane")
    eq(#ns.SummonBoard(), 0, "community-flagged lock ignored")
    eq(ns.RequestSummon("kicker-whitemane"), false, "can't request a flagged lock")
    eq(#summonMsgs("req"), 0, "nothing sent to them")
end)

test("hiding the summon board ignores adverts and hides the tab", function()
    advertFrom("Lockone-Whitemane")
    if not ns.ListWindow() then ns.ToggleWindow() end
    local frame, _, tabs = ns.ListWindow()
    if not frame:IsShown() then frame:Show() end
    tabs.summons.scripts.OnClick(tabs.summons)
    ok(tabs.summons.shown, "tab shown")
    ns.Slash("summons hide")
    eq(ns.db.settings.showSummonBoard, false, "setting off")
    eq(#ns.SummonBoard(), 0, "board cleared")
    ok(not tabs.summons.shown, "tab hidden")
    advertFrom("Lockone-Whitemane")
    eq(#ns.SummonBoard(), 0, "adverts ignored")
    ns.Slash("summons show")
    ok(tabs.summons.shown, "tab back")
    advertFrom("Lockone-Whitemane")
    eq(#ns.SummonBoard(), 1, "adverts heard again")
    tabs.all.scripts.OnClick(tabs.all)
end)

test("summon messages are ignored by the flag code and old clients", function()
    local texts = {
        ns.EncodeSummon("on", "50000", "60", "Orgrimmar", "note"), ns.EncodeSummon("off"),
        ns.EncodeSummon("req", "Orgrimmar"), ns.EncodeSummon("ok"),
    }
    local oldTypes = { F = true, X = true, R = true, Y = true, Q = true, B = true }
    for _, text in ipairs(texts) do
        local t = text:match("^1~(%a+)~")
        eq(t, "S", "type letter")
        ok(not oldTypes[t], "a letter older versions throw away")
        hear(text, "GUILD", "Lockone-Whitemane")
        hear(text, "WHISPER", "Lockone-Whitemane")
    end
    eq(next(ns.db.community.players), nil, "no player reports")
    eq(next(ns.db.community.guilds), nil, "no guild reports")
    eq(#(ns.DecodeMessages("1~B~S~on~50000~60~Org~^S~off")), 0, "not accepted inside a batch")
    eq(#(ns.DecodeMessages("1~S~bogus~1")), 0, "unknown verb ignored")
    hear("1~S~on~lots~sixty~Org~", "GUILD", "Weird-Whitemane")
    eq(#ns.SummonBoard(), 0, "junk numbers ignored")
end)

test("a summon request goes through end to end", function()
    advertFrom("Lockone-Whitemane", 50000, "Orgrimmar")
    if not ns.ListWindow() then ns.ToggleWindow() end
    local frame, rows, tabs = ns.ListWindow()
    if not frame:IsShown() then frame:Show() end
    tabs.summons.scripts.OnClick(tabs.summons)
    ok(rows[1].shown, "row shown")
    ok(rows[1].name.text:find("Lockone-Whitemane", 1, true), "name in the row")
    ok(rows[1].what.text:find("5g, Orgrimmar", 1, true), "price and zone in the row")
    eq(rows[1].date.text, "just now", "seen just now")
    eq(rows[1].remove.text, "Request", "request button")
    rows[1].remove.scripts.OnClick(rows[1].remove)
    M.Advance(2)
    local req = summonMsgs("req")
    eq(#req, 1, "request sent")
    eq(req[1].chatType, "WHISPER", "as a hidden whisper")
    eq(req[1].target, "Lockone-Whitemane", "to the lock")
    eq(req[1].text, "1~S~req~Molten Core", "with your zone")
    ok(chatHas("Request sent to Lockone-Whitemane."), "told it went")
    M.Advance(120)
    eq(rows[1].date.text, "2 min ago", "age shown")
    tabs.all.scripts.OnClick(tabs.all)

    local requestText = req[1].text
    ns.ResetSummons()
    M.sent, M.chat = {}, {}
    listMe("5g")
    hear(requestText, "WHISPER", "Buyer-Whitemane")
    eq(#M.popups, 1, "lock gets a popup")
    eq(M.popups[1].which, "SUMMONERSUNION_SUMMON_REQUEST", "the request popup")
    eq(M.popups[1].text, "Buyer-Whitemane in Molten Core wants a summon for 5g.", "popup text")
    M.sent = {}
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnAccept(nil, M.popups[1].data)
    eq(M.invited[1], "Buyer-Whitemane", "invited")
    M.Advance(2)
    local acc = summonMsgs("ok")
    eq(#acc, 1, "accepted sent")
    eq(acc[1].chatType, "WHISPER", "hidden whisper")
    eq(acc[1].target, "Buyer-Whitemane", "back to the requester")

    local okText = acc[1].text
    ns.ResetSummons()
    M.chat = {}
    advertFrom("Lockone-Whitemane")
    ns.RequestSummon("lockone-whitemane")
    hear(okText, "WHISPER", "Lockone-Whitemane")
    ok(chatHas("Lockone-Whitemane invited you."), "requester told")
    M.Advance(130)
    ok(not chatHas("No answer"), "no timeout after an answer")
    noChatText()
end)

test("a declined request just times out without a reason", function()
    listMe()
    hear(ns.EncodeSummon("req", "Orgrimmar"), "WHISPER", "Buyer-Whitemane")
    M.sent = {}
    local cancel = StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnCancel
    if cancel then cancel(nil, M.popups[1].data) end
    M.Advance(5)
    eq(#summonMsgs(nil, "WHISPER"), 0, "decline sends nothing")
    eq(#M.invited, 0, "nobody invited")

    ns.ResetSummons()
    M.chat = {}
    advertFrom("Lockone-Whitemane")
    ns.RequestSummon("lockone-whitemane")
    M.Advance(119)
    ok(not chatHas("No answer"), "waits two minutes")
    M.Advance(2)
    eq(M.chat[#M.chat], "|cff9b6fd8Summoners Union|r: No answer from Lockone-Whitemane.", "plain timeout")
    eq(ns.PendingSummonRequest(), nil, "free to ask again")
end)

test("an invite from the warlock counts as an answer", function()
    advertFrom("Lockone-Whitemane")
    ns.RequestSummon("lockone-whitemane")
    M.Fire("PARTY_INVITE_REQUEST", "Lockone-Whitemane")
    ok(chatHas("Lockone-Whitemane invited you."), "told")
    eq(ns.PendingSummonRequest(), nil, "answered")
end)

test("summon requests are limited on the requester's side", function()
    for _, n in ipairs({ "Locka", "Lockb", "Lockc", "Lockd", "Locke", "Lockf" }) do advertFrom(n .. "-Whitemane") end
    eq(ns.RequestSummon("locka-whitemane"), true, "first")
    eq(ns.RequestSummon("lockb-whitemane"), false, "one open request at a time")
    hear(ns.EncodeSummon("ok"), "WHISPER", "Locka-Whitemane")
    eq(ns.RequestSummon("locka-whitemane"), false, "cooldown per lock")
    for _, n in ipairs({ "lockb", "lockc", "lockd", "locke" }) do
        eq(ns.RequestSummon(n .. "-whitemane"), true, n)
        hear(ns.EncodeSummon("ok"), "WHISPER", ns.DisplayName(n .. "-whitemane"))
    end
    eq(ns.RequestSummon("lockf-whitemane"), false, "five per ten minutes")
    ok(chatHas("That's a lot of requests"), "told to wait")
    M.Advance(601)
    for _, n in ipairs({ "Locka", "Lockf" }) do advertFrom(n .. "-Whitemane") end
    eq(ns.RequestSummon("lockf-whitemane"), true, "fine again later")
    M.Advance(2)
    eq(#summonMsgs("req"), 6, "six requests went out in all")
    hear(ns.EncodeSummon("ok"), "WHISPER", "Stranger-Whitemane")
    ok(ns.PendingSummonRequest(), "an answer from someone else doesn't count")
    hear(ns.EncodeSummon("ok"), "GUILD", "Lockf-Whitemane")
    ok(ns.PendingSummonRequest(), "an answer outside a whisper doesn't count")
    eq(ns.RequestSummon("nobody-whitemane"), false, "unlisted lock")
    noChatText()
end)

test("incoming summon requests are limited on the warlock's side", function()
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Early-Whitemane")
    eq(#M.popups, 0, "ignored when not listed")
    listMe()
    hear(ns.EncodeSummon("req", "Org"), "GUILD", "Buyer-Whitemane")
    eq(#M.popups, 0, "ignored outside a whisper")
    local hide = StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnHide
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer-Whitemane")
    hide()
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer-Whitemane")
    eq(#M.popups, 1, "repeat within two minutes ignored")
    for i = 1, 8 do
        hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer" .. string.char(96 + i) .. "-Whitemane")
        hide()
    end
    eq(#M.popups, 6, "six per five minutes")
    M.Advance(301)
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer-Whitemane")
    eq(#M.popups, 7, "fine again later")
    M.afk = true
    M.Fire("PLAYER_FLAGS_CHANGED", "player")
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Late-Whitemane")
    eq(#M.popups, 7, "ignored while AFK")
    noChatText()
end)

test("a flagged requester shows a Flagged line and gets no reply", function()
    ns.FlagPlayer("buyer-whitemane", { name = "Buyer-Whitemane", kind = "manual", reason = "left without paying", source = "you" }, true)
    listMe()
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer-Whitemane")
    eq(#M.popups, 1, "still asked")
    ok(M.popups[1].text:find("\n\nFlagged: You reported Buyer-Whitemane on", 1, true), "flagged line: " .. M.popups[1].text)
    M.sent = {}
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnAccept(nil, M.popups[1].data)
    M.Advance(3)
    eq(M.invited[1], "Buyer-Whitemane", "the lock can still invite")
    eq(#summonMsgs(nil, "WHISPER"), 0, "no message to a flagged player")
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Clean-Whitemane")
    ok(not M.popups[2].text:find("Flagged", 1, true), "clean requester has no flagged line")
end)

test("the agreed price shows in the did-they-pay prompt", function()
    listMe("5g")
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer-Whitemane")
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnAccept(nil, M.popups[1].data)
    eq(ns.AgreedPrice("buyer-whitemane"), 50000, "remembered")
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    memberLeaves("Buyer")
    local p = M.popups[#M.popups]
    eq(p.which, "SUMMONERSUNION_LEFT", "leave prompt")
    ok(p.text:find("Did they pay? They agreed to 5g.", 1, true), "agreed price: " .. p.text)
    M.SetGroup(nil)
    M.Fire("GROUP_ROSTER_UPDATE")
    M.Fire("GROUP_LEFT")
    M.Advance(61 * 60)
    eq(ns.AgreedPrice("buyer-whitemane"), nil, "forgotten after an hour")
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c2")
    memberLeaves("Buyer")
    p = M.popups[#M.popups]
    eq(p.which, "SUMMONERSUNION_LEFT", "leave prompt again")
    ok(not p.text:find("agreed", 1, true), "no price once it's old")
    ok(p.text:find("Did they pay?", 1, true), "still asks")
end)

test("paying less than agreed still asks and shows both amounts", function()
    listMe("5g")
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer-Whitemane")
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnAccept(nil, M.popups[1].data)
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    M.Trade("Buyer", 15000, true)
    local before = #M.popups
    memberLeaves("Buyer")
    eq(#M.popups, before + 1, "asked")
    local p = M.popups[#M.popups]
    eq(p.which, "SUMMONERSUNION_LEFT", "leave prompt")
    ok(p.text:find("They traded you 1g 50s; they agreed to 5g.", 1, true), "amounts: " .. p.text)
    ok(not p.text:find("No trade", 1, true), "no no-trade line")
    eq(p.data.paid, 15000, "paid kept")
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c2")
    M.Trade("Buyer", 50000, true)
    before = #M.popups
    memberLeaves("Buyer")
    eq(#M.popups, before, "paid in full")
end)

test("an agreed free summon never asks", function()
    listMe("free")
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer-Whitemane")
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnAccept(nil, M.popups[1].data)
    eq(ns.AgreedPrice("buyer-whitemane"), 0, "free agreed")
    ns.db.settings.summonPrice = 50000
    leadCustomers("Buyer", "Friend")
    summon("Buyer", "c1")
    local before = #M.popups
    memberLeaves("Buyer")
    eq(#M.popups, before, "not asked")
end)

test("no ok is sent when the invite can't go out", function()
    listMe("5g")
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer-Whitemane")
    local data = M.popups[1].data
    local real = C_PartyInfo.InviteUnit
    C_PartyInfo.InviteUnit = function() error("nope") end
    M.sent = {}
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnAccept(nil, data)
    M.Advance(3)
    eq(#summonMsgs("ok"), 0, "no ok when the invite fails")
    eq(ns.AgreedPrice("buyer-whitemane"), nil, "no price remembered")
    ok(chatHas("Couldn't invite Buyer-Whitemane."), "lock told")
    C_PartyInfo.InviteUnit = nil
    local oldInvite = InviteUnit
    InviteUnit = nil
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnAccept(nil, data)
    M.Advance(3)
    eq(#summonMsgs("ok"), 0, "no ok without an invite function")
    C_PartyInfo.InviteUnit, InviteUnit = real, oldInvite
    M.SetGroup({ { name = "A" }, { name = "B" }, { name = "C" }, { name = "D" } })
    M.chat = {}
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnAccept(nil, data)
    M.Advance(3)
    eq(#M.invited, 0, "nobody invited into a full group")
    eq(#summonMsgs("ok"), 0, "no ok when the group is full")
    ok(chatHas("Your group is full."), "lock told the group is full")
    M.SetGroup({ { name = "A" }, { name = "B" }, { name = "C" } })
    StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST.OnAccept(nil, data)
    M.Advance(3)
    eq(M.invited[1], "Buyer-Whitemane", "invited with room left")
    eq(#summonMsgs("ok"), 1, "ok once the invite went out")
    eq(ns.AgreedPrice("buyer-whitemane"), 50000, "price remembered")
    noChatText()
end)

test("a second request waits for the first popup to close", function()
    listMe()
    local dialog = StaticPopupDialogs.SUMMONERSUNION_SUMMON_REQUEST
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Buyer-Whitemane")
    for _, n in ipairs({ "Two", "Three", "Four", "Five" }) do hear(ns.EncodeSummon("req", "Org"), "WHISPER", n .. "-Whitemane") end
    eq(#M.popups, 1, "only the first popup shows")
    dialog.OnAccept(nil, M.popups[1].data)
    dialog.OnHide()
    M.Advance(1)
    eq(#M.popups, 2, "next one after the first closes")
    ok(M.popups[2].text:find("^Two%-Whitemane"), "in order: " .. M.popups[2].text)
    dialog.OnCancel()
    dialog.OnHide()
    M.Advance(1)
    eq(#M.popups, 3, "then the third")
    ok(M.popups[3].text:find("^Three%-Whitemane"), "third: " .. M.popups[3].text)
    M.Advance(95)
    dialog.OnHide()
    M.Advance(1)
    eq(#M.popups, 3, "old queued requests are dropped")
    eq(#M.invited, 1, "only the accepted one invited")

    M.Advance(301)
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Six-Whitemane")
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Seven-Whitemane")
    eq(#M.popups, 4, "a new request shows straight away")
    M.afk = true
    M.Fire("PLAYER_FLAGS_CHANGED", "player")
    M.Advance(40)
    dialog.OnHide()
    M.Advance(1)
    eq(#M.popups, 4, "nothing queued shows once paused")
    M.afk = false
    M.Fire("PLAYER_FLAGS_CHANGED", "player")
    M.Advance(40)
    hear(ns.EncodeSummon("req", "Org"), "WHISPER", "Eight-Whitemane")
    eq(#M.popups, 5, "fresh request after coming back")
    ok(M.popups[5].text:find("^Eight%-Whitemane"), "not the old queued one: " .. M.popups[5].text)
    noChatText()
end)

test("the summons options refuse non-warlocks and set the price", function()
    local controls, panel = ns.OptionControls()
    panel:Show()
    eq(controls.offerSummons:GetChecked(), false, "off by default")
    eq(controls.showSummonBoard:GetChecked(), true, "board shown by default")
    eq(controls.summonPrice.value.text, "5g", "5g by default")
    ns.isWarlock = false
    controls.offerSummons:SetChecked(true)
    controls.offerSummons.scripts.OnClick(controls.offerSummons)
    ns.isWarlock = true
    eq(ns.db.settings.offerSummons, false, "refused")
    eq(controls.offerSummons:GetChecked(), false, "box unticked again")
    controls.offerSummons:SetChecked(true)
    controls.offerSummons.scripts.OnClick(controls.offerSummons)
    eq(ns.db.settings.offerSummons, true, "warlock can")
    controls.summonPrice.Step(1)
    eq(ns.db.settings.summonPrice, 100000, "stepper up")
    eq(controls.summonPrice.value.text, "10g", "shown")
    M.Advance(40)
    ok(summonMsgs("on")[#summonMsgs("on")].text:find("~100000~", 1, true), "new price advertised")
    ns.Slash("summons")
    ok(chatHas("You're listed for summons at 10g"), "status")
    ok(table.concat(M.chat, "\n"):find("/su summons on", 1, true), "usage")
    noChatText()
end)

test("help lists the summons commands", function()
    ns.Slash("help")
    ok(chatHas("/su summons on [price]"), "on")
    ok(chatHas("/su summons hide|show"), "hide")
end)

print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
