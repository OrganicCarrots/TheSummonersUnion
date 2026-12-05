local _, ns = ...
local L = ns.L

local MENUS = { "MENU_UNIT_PLAYER", "MENU_UNIT_PARTY", "MENU_UNIT_RAID_PLAYER", "MENU_UNIT_ENEMY_PLAYER", "MENU_UNIT_FRIEND" }

local function who(context)
    local unit = context and context.unit
    if unit and not ns.IsSecret(unit) and UnitExists(unit) then
        if not UnitIsPlayer(unit) then return end
        local key, display = ns.UnitKey(unit)
        local gk, gn = ns.UnitGuild(unit)
        return key, display, gk, gn
    end
    local name = context and context.name
    if not name or ns.IsSecret(name) or ns.IsSecret(context.server) then return end
    local key, display = ns.PlayerKey(name, context.server)
    local rec = key and ns.db.players[key]
    return key, display, rec and rec.guildKey, rec and rec.guild
end

local function addEntries(_, root, context)
    if not ns.db then return end
    local key, display, gk, gn = who(context)
    if not key or key == ns.playerKey then return end
    root:CreateDivider()
    local sub = root:CreateButton(ns.TITLE)
    if ns.db.players[key] then
        sub:CreateButton(L["Unflag "] .. display, function()
            if ns.UnflagPlayer(key) then ns.Print(L["Removed your flag on "] .. display .. ".") end
        end)
    else
        sub:CreateButton(L["Flag "] .. display, function() ns.FlagByHand(key, display, gk, gn) end)
    end
    if ns.HasIncidents(key) then
        sub:CreateButton(L["Draft a Blizzard report"], function() ns.ShowReportFor(key, display) end)
    end
    if gk and gn then
        if ns.db.guilds[gk] then
            sub:CreateButton(L["Unflag guild <"] .. gn .. ">", function()
                if ns.UnflagGuild(gk) then ns.Print(L["Removed your flag on <"] .. gn .. ">.") end
            end)
        else
            sub:CreateButton(L["Flag guild <"] .. gn .. ">", function() ns.FlagGuildByHand(gk, gn) end)
        end
    end
end

if Menu and Menu.ModifyMenu then
    for _, tag in ipairs(MENUS) do Menu.ModifyMenu(tag, addEntries) end
end
