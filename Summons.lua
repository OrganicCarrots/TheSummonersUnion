local _, ns = ...

local MIN_LEVEL = 20
local MAX_PRICE = 99990000
local NOTE_LEN = 40
local HEARTBEAT = 300
local EXPIRE = 720
local BOARD_CAP = 100
local SEND_GAP = 30
local SETTLE = 5
local ZONE_DELAY = 10
local REQUEST_WAIT = 120
local LOCK_COOLDOWN = 120
local REQUEST_WINDOW, REQUEST_CAP = 600, 5
local INCOMING_REPEAT = 120
local INCOMING_WINDOW, INCOMING_CAP = 300, 6
local AGREED_SECONDS = 3600
local QUEUE_CAP, QUEUE_AGE = 3, 90

ns.SUMMON_MIN_LEVEL = MIN_LEVEL
ns.SUMMON_LIMITS = {
    heartbeat = HEARTBEAT, expire = EXPIRE, cap = BOARD_CAP, gap = SEND_GAP, wait = REQUEST_WAIT,
    cooldown = LOCK_COOLDOWN, requestWindow = REQUEST_WINDOW, requestCap = REQUEST_CAP,
    incomingRepeat = INCOMING_REPEAT, incomingWindow = INCOMING_WINDOW, incomingCap = INCOMING_CAP,
}

local board, listed, listedZone, lastSend, dirty, checkDue = {}, false, nil, 0, false, false
local pending, cooldowns, sentTimes, heardFrom, heardTimes, agreed = nil, {}, {}, {}, {}, {}
local queue = {}

function ns.ResetSummons()
    board, listed, listedZone, lastSend, dirty, checkDue = {}, false, nil, 0, false, false
    pending, cooldowns, sentTimes, heardFrom, heardTimes, agreed = nil, {}, {}, {}, {}, {}
    queue = {}
end

function ns.ParsePrice(s)
    s = ns.Trim(s):lower():gsub("%s+", "")
    if s == "" then return nil end
    if s == "free" then return 0 end
    local n = tonumber(s)
    if n then
        if n < 0 or n ~= n then return nil end
        return math.min(MAX_PRICE, math.floor(n * 10000 + 0.5))
    end
    local total, rest, seen = 0, s, {}
    while rest ~= "" do
        local num, unit, after = rest:match("^(%d+%.?%d*)([gsc])(.*)$")
        if not num or seen[unit] then return nil end
        seen[unit] = true
        total = total + tonumber(num) * ({ g = 10000, s = 100, c = 1 })[unit]
        rest = after
    end
    return math.min(MAX_PRICE, math.floor(total + 0.5))
end

function ns.MoneyText(copper)
    copper = math.floor(tonumber(copper) or 0)
    if copper <= 0 then return "free" end
    local parts = {}
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end

function ns.CleanNote(s)
    s = tostring(s or ""):gsub("[^\32-\126]", ""):gsub("[~|^]", "")
    return (ns.Trim(s):sub(1, NOTE_LEN))
end

local function level() return (UnitLevel and UnitLevel("player")) or 0 end

local function currentZone()
    local z = GetRealZoneText and GetRealZoneText()
    if not z or ns.IsSecret(z) then return "" end
    return z
end

local function keyOf(name)
    if not name or ns.IsSecret(name) then return nil end
    local key = ns.PlayerKey(name)
    if key and ns.HomeRealm() == "" then key = ns.PersonKey(key) end
    return key
end

function ns.SummonsEligible()
    return ns.isWarlock and level() >= MIN_LEVEL or false
end

function ns.OfferingSummons()
    local st = ns.db.settings
    return st.offerSummons and st.summonCharacter == ns.playerKey and ns.SummonsEligible() or false
end

function ns.SummonsPaused()
    if UnitIsAFK and UnitIsAFK("player") then return true end
    if InCombatLockdown and InCombatLockdown() then return true end
    if UnitAffectingCombat and UnitAffectingCombat("player") then return true end
    if IsInInstance and IsInInstance() then return true end
    if IsInRaid() then return true end
    return false
end

function ns.SummonsListed() return listed end

local function advert()
    local st = ns.db.settings
    return ns.EncodeSummon("on", tostring(math.floor(st.summonPrice or 0)), tostring(level()), currentZone(), ns.CleanNote(st.summonNote))
end

local check
local function later(delay)
    if checkDue then return end
    checkDue = true
    C_Timer.After(delay or SETTLE, function()
        checkDue = false
        check()
    end)
end

check = function()
    if not ns.db then return end
    local want = ns.OfferingSummons() and not ns.SummonsPaused()
    if not want and not listed then return end
    local zone = currentZone()
    if want and listed and not dirty and zone == listedZone then return end
    local wait = SEND_GAP - (time() - lastSend)
    if wait > 0 then return later(wait) end
    dirty, lastSend = false, time()
    if want then
        listed, listedZone = true, zone
        ns.BroadcastPresence(advert())
    else
        listed, listedZone = false, nil
        ns.BroadcastPresence(ns.EncodeSummon("off"))
    end
end
ns.CheckSummonListing = check

local function stopNow()
    if not listed then return end
    listed, listedZone, lastSend = false, nil, time()
    ns.BroadcastPresence(ns.EncodeSummon("off"))
end

function ns.SetSummonOffer(on, price)
    if not on then
        ns.SetSetting("offerSummons", false)
        ns.Print("You're no longer listed for summons.")
        return true
    end
    if not ns.isWarlock then
        ns.Print("Only warlocks can list themselves for summons.")
        return false
    end
    if level() < MIN_LEVEL then
        ns.Print(("You can list yourself for summons from level %d."):format(MIN_LEVEL))
        return false
    end
    if price then ns.SetSetting("summonPrice", price) end
    ns.SetSetting("summonCharacter", ns.playerKey)
    ns.SetSetting("offerSummons", true)
    ns.Print(("You're listed for summons at %s. Other addon users in your guild, group and the union channel see it in their Summons tab and can send you a request. It goes out in hidden addon messages, never chat, and pauses while you're AFK, in combat, in an instance or in a raid. /su summons off to stop."):format(
        ns.MoneyText(ns.db.settings.summonPrice)))
    return true
end

ns.Listen("SETTING_CHANGED", function(field, value)
    if field == "offerSummons" and not value then
        stopNow()
    elseif field == "offerSummons" or field == "summonCharacter" or field == "summonPrice" or field == "summonNote" then
        dirty = true
        later(1)
    elseif field == "showSummonBoard" and not value then
        board = {}
        ns.Fire("SUMMONS_CHANGED")
    end
end)

local function usableLock(key)
    local db = ns.db
    if not db.settings.showSummonBoard or db.distrust[key] then return false end
    return not ns.Status(key).flagged
end

local function dropLock(key)
    if not board[key] then return end
    board[key] = nil
    ns.Fire("SUMMONS_CHANGED")
end

local function hearAdvert(key, sender, channel, m)
    local price, lvl = m.price, m.level
    if not price or price < 0 or price > MAX_PRICE or price ~= math.floor(price) then return end
    if not lvl or lvl < MIN_LEVEL or lvl > 100 or lvl ~= math.floor(lvl) then return end
    if not usableLock(key) then return dropLock(key) end
    local e = board[key]
    if not e then
        if ns.Count(board) >= BOARD_CAP then
            local oldest
            for k, v in pairs(board) do
                if not oldest or v.seen < board[oldest].seen then oldest = k end
            end
            board[oldest] = nil
        end
        e = {}
        board[key] = e
    end
    local _, display = ns.PlayerKey(sender)
    e.name, e.target, e.price, e.level = display or sender, sender, price, lvl
    e.zone, e.note, e.seen, e.via = m.zone or "", ns.CleanNote(m.note), time(), channel
    ns.Fire("SUMMONS_CHANGED")
end

local function prune(list, window)
    local now, out = time(), {}
    for _, t in ipairs(list) do
        if now - t < window then out[#out + 1] = t end
    end
    return out
end

local function hearRequest(key, sender, m)
    if not listed or not ns.OfferingSummons() or ns.SummonsPaused() then return end
    local now = time()
    if heardFrom[key] and now - heardFrom[key] < INCOMING_REPEAT then return end
    heardTimes = prune(heardTimes, INCOMING_WINDOW)
    if #heardTimes >= INCOMING_CAP then return end
    heardFrom[key] = now
    heardTimes[#heardTimes + 1] = now
    local _, display = ns.PlayerKey(sender)
    local d = { key = key, name = display or sender, target = sender, zone = m.zone or "",
        price = ns.db.settings.summonPrice or 0, at = now }
    if ns.SummonRequestShowing() then
        if #queue < QUEUE_CAP then queue[#queue + 1] = d end
        return
    end
    ns.ShowSummonRequest(d)
end

function ns.NextSummonRequest()
    if not ns.db or ns.SummonRequestShowing() then return end
    if not listed or not ns.OfferingSummons() or ns.SummonsPaused() then
        queue = {}
        return
    end
    while #queue > 0 do
        local d = table.remove(queue, 1)
        if time() - d.at <= QUEUE_AGE then return ns.ShowSummonRequest(d) end
    end
end

local function answered(key, how)
    if not pending or pending.key ~= key then return end
    local p = pending
    pending = nil
    ns.Print(("%s %s."):format(p.name, how))
    ns.Fire("SUMMONS_CHANGED")
end

function ns.OnSummonMessage(key, sender, channel, m)
    if not ns.db or not key or not sender then return end
    local whisper = channel == "WHISPER"
    if m.verb == "on" and not whisper then
        hearAdvert(key, sender, channel, m)
    elseif m.verb == "off" and not whisper then
        dropLock(key)
    elseif m.verb == "req" and whisper then
        hearRequest(key, sender, m)
    elseif m.verb == "ok" and whisper then
        answered(key, "invited you")
    end
end

ns.On("PARTY_INVITE_REQUEST", function(inviter)
    if not ns.db or not pending then return end
    local key = keyOf(inviter)
    if key then answered(key, "invited you") end
end)

function ns.AcceptSummonRequest(d)
    if not d or not d.target then return end
    if IsInGroup() and not IsInRaid() and GetNumGroupMembers() >= 5 then
        ns.Print("Your group is full.")
        return
    end
    local invite = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
    if not invite or not pcall(invite, d.target) then
        ns.Print(("Couldn't invite %s."):format(d.name or d.target))
        return
    end
    agreed[d.key] = { price = d.price or 0, at = time() }
    if not ns.Status(d.key).flagged then ns.Send(ns.EncodeSummon("ok"), "WHISPER", d.target, true) end
end

function ns.AgreedPrice(key)
    local a = key and agreed[key]
    if a and time() - a.at <= AGREED_SECONDS then return a.price end
end

function ns.SummonBoard()
    local out, now = {}, time()
    for key, e in pairs(board) do
        if now - e.seen <= EXPIRE and usableLock(key) then
            out[#out + 1] = { list = "summons", key = key, name = e.name, price = e.price, level = e.level,
                              zone = e.zone, note = e.note, seen = e.seen, when = e.seen }
        end
    end
    table.sort(out, function(a, b)
        if a.seen ~= b.seen then return a.seen > b.seen end
        return a.key < b.key
    end)
    return out
end

function ns.PruneSummonBoard()
    local now, gone = time(), false
    for key, e in pairs(board) do
        if now - e.seen > EXPIRE then
            board[key] = nil
            gone = true
        end
    end
    return gone
end

function ns.PendingSummonRequest() return pending end

function ns.RequestSummon(key)
    local e = key and board[key]
    if not e or time() - e.seen > EXPIRE or not usableLock(key) then
        ns.Print("That warlock isn't listed anymore.")
        return false
    end
    local now = time()
    if pending then
        ns.Print(("You already asked %s. Give them a couple of minutes."):format(pending.name))
        return false
    end
    if cooldowns[key] and now - cooldowns[key] < LOCK_COOLDOWN then
        ns.Print(("You asked %s a moment ago. Try again in a couple of minutes."):format(e.name))
        return false
    end
    sentTimes = prune(sentTimes, REQUEST_WINDOW)
    if #sentTimes >= REQUEST_CAP then
        ns.Print("That's a lot of requests. Wait a few minutes before sending more.")
        return false
    end
    if not ns.Send(ns.EncodeSummon("req", currentZone()), "WHISPER", e.target, true) then return false end
    sentTimes[#sentTimes + 1] = now
    cooldowns[key] = now
    local p = { key = key, name = e.name, at = now }
    pending = p
    ns.Print(("Request sent to %s."):format(e.name))
    C_Timer.After(REQUEST_WAIT, function()
        if pending ~= p then return end
        pending = nil
        ns.Print(("No answer from %s."):format(p.name))
        ns.Fire("SUMMONS_CHANGED")
    end)
    ns.Fire("SUMMONS_CHANGED")
    return true
end

function ns.SlashSummons(rest)
    local sub, arg = ns.Trim(rest):match("^(%S*)%s*(.-)$")
    sub = (sub or ""):lower()
    local st = ns.db.settings
    if sub == "on" then
        local price
        if arg ~= "" then
            price = ns.ParsePrice(arg)
            if not price then
                ns.Print("Usage: /su summons on [price], like 5g, 50s or 5g50s. A plain number is gold.")
                return
            end
        end
        ns.SetSummonOffer(true, price)
    elseif sub == "off" then
        ns.SetSummonOffer(false)
    elseif sub == "price" then
        local price = ns.ParsePrice(arg)
        if not price then
            ns.Print("Usage: /su summons price <price>, like 5g, 50s or 5g50s. A plain number is gold.")
            return
        end
        ns.SetSetting("summonPrice", price)
        ns.Print(("Your summon price is %s."):format(ns.MoneyText(price)))
    elseif sub == "note" then
        local note = ns.CleanNote(arg)
        ns.SetSetting("summonNote", note)
        ns.Print(note == "" and "Note cleared." or ('Note set to "%s".'):format(note))
    elseif sub == "hide" or sub == "show" then
        ns.SetSetting("showSummonBoard", sub == "show")
        ns.Print(sub == "show" and "Showing warlocks who offer summons in the list window."
            or "Hiding warlocks who offer summons. /su summons show brings them back.")
    else
        if ns.OfferingSummons() then
            ns.Print(("You're listed for summons at %s%s."):format(ns.MoneyText(st.summonPrice),
                listed and "" or " (paused right now)"))
        else
            ns.Print("You're not listed for summons.")
        end
        ns.Print("Usage: /su summons on [price] | off | price <price> | note <text> | hide | show")
    end
end

local function onChange() later() end
local function onZone() later(ZONE_DELAY) end
ns.On("PLAYER_ENTERING_WORLD", onZone)
ns.On("ZONE_CHANGED_NEW_AREA", onZone)
ns.On("PLAYER_FLAGS_CHANGED", onChange)
ns.On("PLAYER_REGEN_DISABLED", onChange)
ns.On("PLAYER_REGEN_ENABLED", onChange)
ns.On("GROUP_ROSTER_UPDATE", onChange)
ns.On("PLAYER_LEVEL_UP", onChange)
ns.On("PLAYER_LOGOUT", function()
    if listed and ns.db then ns.BroadcastNow(ns.EncodeSummon("off")) end
end)

ns.OnReady(function()
    later(ZONE_DELAY)
    C_Timer.NewTicker(SEND_GAP, function()
        if time() - lastSend < HEARTBEAT then return end
        dirty = true
        check()
    end)
    C_Timer.NewTicker(60, function()
        if not ns.db then return end
        ns.PruneSummonBoard()
        ns.Fire("SUMMONS_CHANGED")
    end)
end)
