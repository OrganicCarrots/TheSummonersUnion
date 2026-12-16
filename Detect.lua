local _, ns = ...

local RITUAL_IDS = { [698] = true }
local ritualName
local session
local removal
local leftAt = 0
local selfGone = 0
local pendingTargets = {}
local uninvited = {}
local trade
local EVAL_DELAY = 2
local UNINVITE_GRACE = 30

local function spellName(id)
    if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
    if GetSpellInfo then return (GetSpellInfo(id)) end
end

local function isRitual(spellID)
    if RITUAL_IDS[spellID] then return true end
    ritualName = ritualName or spellName(698)
    return ritualName ~= nil and spellID ~= nil and spellName(spellID) == ritualName
end

local function newSession()
    return { started = time(), summons = 0, lastSummon = 0, targets = {}, members = {},
             summoned = {}, asked = {}, paid = {}, zone = GetRealZoneText and GetRealZoneText() or "" }
end

local function inInstanceGroup()
    return LE_PARTY_CATEGORY_INSTANCE ~= nil and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and true or false
end

function ns.ConsiderLeaver(s, key)
    local st = ns.db.settings
    if not st.promptOnLeave or not ns.isWarlock or s.raid or s.instance then return end
    if not key or key == ns.playerKey or s.asked[key] then return end
    if uninvited[key] and time() - uninvited[key] <= UNINVITE_GRACE then return end
    local at = s.summoned[key] or s.blindSummon
    if not at or time() - at > st.leaveWindowMinutes * 60 then return end
    if (st.summonPrice or 0) <= 0 then return end
    local agreed = ns.AgreedPrice and ns.AgreedPrice(key)
    local paid = (s.paid and s.paid[key]) or 0
    if agreed and agreed <= 0 then return end
    if paid > 0 and (not agreed or paid >= agreed) then return end
    s.asked[key] = true
    local m = s.members[key] or {}
    ns.ShowLeftPrompt({
        key = key, name = m.name or ns.DisplayName(key), guildKey = m.guildKey, guild = m.guild,
        zone = s.zone, lastSummon = at, at = time(), agreed = agreed, paid = paid,
    })
end

local function scanRoster()
    if not IsInGroup() then return end
    session = session or newSession()
    session.raid = IsInRaid()
    session.instance = inInstanceGroup()
    local present, complete = {}, true
    for _, unit in ipairs(ns.GroupUnits()) do
        local key, display = ns.UnitKey(unit)
        if key then
            present[key] = true
            local gkey, gname = ns.UnitGuild(unit)
            if key ~= ns.playerKey then ns.NoteGrouped(key, gkey) end
            local m = session.members[key] or {}
            m.name, m.guildKey, m.guild = display, gkey or m.guildKey, gname or m.guild
            session.members[key] = m
            if UnitIsGroupLeader(unit) then session.leader = key end
        else
            complete = false
        end
    end
    if not complete then return end
    local before = session.present
    session.present = present
    if before and not session.raid and UnitIsGroupLeader("player") then
        for key in pairs(before) do
            if not present[key] then ns.ConsiderLeaver(session, key) end
        end
    end
end

local function lastOneOut()
    local s = session
    if not s or s.goneChecked or not s.present then return end
    s.goneChecked = true
    if s.raid or s.leader ~= ns.playerKey then return end
    local other
    for key in pairs(s.present) do
        if key ~= ns.playerKey then
            if other then return end
            other = key
        end
    end
    if not other then return end
    C_Timer.After(EVAL_DELAY, function()
        if time() - math.max(leftAt, selfGone) <= 10 then return end
        ns.ConsiderLeaver(s, other)
    end)
end

local function evaluate()
    if IsInGroup() or not session then return end
    local s, kind = session, removal
    session, removal = nil, nil
    if not kind then
        if time() - leftAt <= 10 then return end
        kind = "disband"
    end
    if kind == "left" then return end
    ns.ConsiderKick(s, kind)
end

local function later() C_Timer.After(EVAL_DELAY, evaluate) end

function ns.ConsiderKick(s, kind)
    local st = ns.db.settings
    if kind == "kick" and not st.promptOnKick then return end
    if kind == "disband" and not st.promptOnDisband then return end
    if (s.summons or 0) < st.minSummons then return end
    if time() - (s.lastSummon or 0) > st.summonWindowMinutes * 60 then return end
    if not s.leader or s.leader == ns.playerKey then return end
    if ((s.paid and s.paid[s.leader]) or 0) > 0 then return end
    local leader = s.members[s.leader] or {}
    ns.ShowKickPrompt({
        key = s.leader, name = leader.name or s.leader, guildKey = leader.guildKey, guild = leader.guild,
        summons = s.summons, zone = s.zone, kind = kind, lastSummon = s.lastSummon, targets = s.targets, at = time(),
    })
end

ns.On("GROUP_JOINED", function()
    session, removal = newSession(), nil
    scanRoster()
end)
ns.On("GROUP_ROSTER_UPDATE", function()
    if IsInGroup() then
        scanRoster()
    elseif session then
        lastOneOut()
        later()
    end
end)
ns.On("PARTY_LEADER_CHANGED", scanRoster)
ns.On("GROUP_LEFT", function() if session then later() end end)

ns.On("CHAT_MSG_SYSTEM", function(msg)
    if not msg or ns.IsSecret(msg) then return end
    if msg == ERR_UNINVITE_YOU then
        removal = "kick"
        selfGone = time()
    elseif msg == ERR_GROUP_DISBANDED then
        removal = removal or "disband"
    elseif msg == ERR_LEFT_GROUP_YOU or (ERR_RAID_YOU_LEFT and msg == ERR_RAID_YOU_LEFT) then
        removal = "left"
        selfGone = time()
    else
        return
    end
    if session then later() end
end)

local function markLeave() leftAt = time() end

local function markUninvite(who)
    if type(who) ~= "string" or ns.IsSecret(who) or who == "" then return end
    local key = ns.UnitKey(who) or ns.PlayerKey(who)
    if key then uninvited[key] = time() end
end

ns.OnReady(function()
    if type(LeaveParty) == "function" then hooksecurefunc("LeaveParty", markLeave) end
    if C_PartyInfo and type(C_PartyInfo.LeaveParty) == "function" then hooksecurefunc(C_PartyInfo, "LeaveParty", markLeave) end
    if type(UninviteUnit) == "function" then hooksecurefunc("UninviteUnit", markUninvite) end
    if C_PartyInfo and type(C_PartyInfo.UninviteUnit) == "function" then hooksecurefunc(C_PartyInfo, "UninviteUnit", markUninvite) end
    if IsInGroup() then scanRoster() end
end)

ns.On("UNIT_SPELLCAST_SENT", function(unit, target, castGUID, spellID)
    if unit ~= "player" or not ns.isWarlock or not castGUID then return end
    if isRitual(spellID) then pendingTargets[castGUID] = target end
end)

ns.On("UNIT_SPELLCAST_SUCCEEDED", function(unit, castGUID, spellID)
    if unit ~= "player" or not ns.isWarlock or not isRitual(spellID) or not IsInGroup() then return end
    scanRoster()
    session.summons = session.summons + 1
    session.lastSummon = time()
    session.zone = (GetRealZoneText and GetRealZoneText()) or session.zone
    local t = castGUID and pendingTargets[castGUID]
    if castGUID then pendingTargets[castGUID] = nil end
    local key = t and not ns.IsSecret(t) and t ~= "" and ns.PlayerKey(t)
    if key then
        table.insert(session.targets, t)
        session.summoned[key] = time()
    else
        session.blindSummon = time()
    end
end)

function ns.CurrentSession() return session end

function ns.PaidBy(key)
    return (key and session and session.paid and session.paid[key]) or 0
end

local function tradeMoney()
    if not trade or type(GetTargetTradeMoney) ~= "function" then return end
    local money = GetTargetTradeMoney()
    if ns.IsSecret(money) then return end
    money = tonumber(money)
    if money then trade.money = math.max(0, math.floor(money)) end
end

ns.On("TRADE_SHOW", function()
    trade = nil
    local key = ns.UnitKey("NPC")
    if not key and type(UnitName) == "function" then
        local name, realm = UnitName("NPC")
        if type(name) == "string" and not ns.IsSecret(name) and not ns.IsSecret(realm) and name ~= "" then
            key = ns.PlayerKey(name, type(realm) == "string" and realm or nil)
        end
    end
    if not key or key == ns.playerKey then return end
    trade = { key = key, money = 0 }
    tradeMoney()
end)
ns.On("TRADE_MONEY_CHANGED", tradeMoney)
ns.On("TRADE_ACCEPT_UPDATE", tradeMoney)
ns.On("TRADE_CLOSED", function()
    if trade and not trade.closed then trade.closed = time() end
end)

local function tradeDone()
    local t = trade
    trade = nil
    if not t or t.money <= 0 or not IsInGroup() then return end
    if not session then scanRoster() end
    if not session then return end
    session.paid[t.key] = (session.paid[t.key] or 0) + t.money
end

local function says(a, b, want)
    if not want then return false end
    for _, msg in pairs({ a, b }) do
        if type(msg) == "string" and not ns.IsSecret(msg) and msg == want then return true end
    end
    return false
end

ns.On("UI_INFO_MESSAGE", function(a, b)
    if not trade then return end
    if trade.closed and time() - trade.closed > 5 then
        trade = nil
    elseif says(a, b, ERR_TRADE_COMPLETE) then
        tradeDone()
    elseif says(a, b, ERR_TRADE_CANCELLED) then
        trade = nil
    end
end)
