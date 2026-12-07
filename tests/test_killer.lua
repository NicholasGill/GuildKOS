local H = require("harness")
local test, eq, ok = H.test, H.eq, H.ok

local HOSTILE_PLAYER = 0x400 + 0x40
local FRIENDLY_PLAYER = 0x400 + 0x10
local KILLER_GUID = "Player-1-KILLER"

local function killerSetup(opts)
    opts = opts or {}
    opts.units = opts.units or { target = { name = "John Smith", guid = KILLER_GUID, hostile = true } }
    return H.New(opts).login()
end

test("killed by a hostile player: prompts to add them", function()
    local A = killerSetup()
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John", HOSTILE_PLAYER)
    A.fire("PLAYER_DEAD")
    local p = A.env.__popups[1]
    ok(p, "popup shown")
    eq(p.which, "GUILDKOS_KILLED", "popup")
    eq(p.data.name, "John Smith", "full name taken from the visible unit, not the log")
    eq(p.data.reason, "Killed me in Duskwood", "default reason")
end)

test("accepting the prompt adds them to the KoS list", function()
    local A = killerSetup()
    A.combatLog("SWING_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
    A.fire("PLAYER_DEAD")
    local p = A.env.__popups[1]
    local dialog = A.env.StaticPopupDialogs[p.which]
    local fakePopup = { GetEditBox = function() return { GetText = function() return "ganked at the FP" end } end }
    dialog.OnAccept(fakePopup, p.data)
    local e = A.entry("john smith-nightslayer")
    ok(e, "added"); eq(e.reason, "ganked at the FP", "reason"); eq(A.ns.KindOf(e), "kos", "list")
end)

test("killer name from the log when they aren't visible", function()
    local A = killerSetup({ units = {} })
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith-Stormrage", HOSTILE_PLAYER)
    A.fire("PLAYER_DEAD")
    local p = A.env.__popups[1]
    eq(p.data.name, "John Smith", "name"); eq(p.data.realm, "Stormrage", "realm")
end)

test("no prompt when the last player hit was too long ago", function()
    local A = killerSetup()
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
    A.env.__now = A.env.__now + 30
    A.fire("PLAYER_DEAD")
    eq(#A.env.__popups, 0, "popups")
end)

test("no prompt for friendly players or damage to someone else", function()
    local A = killerSetup()
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", FRIENDLY_PLAYER)
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER, "Player-1-SOMEONE")
    A.fire("PLAYER_DEAD")
    eq(#A.env.__popups, 0, "popups")
end)

test("no prompt in battlegrounds or arenas", function()
    for _, inst in ipairs({ "pvp", "arena" }) do
        local A = killerSetup({ instance = inst })
        A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
        A.fire("PLAYER_DEAD")
        eq(#A.env.__popups, 0, inst .. " popups")
    end
end)

test("no prompt when already on the KoS list", function()
    local A = killerSetup()
    A.ns.KoS:Add("John Smith", "NightSlayer", "", "kos")
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
    A.fire("PLAYER_DEAD")
    eq(#A.env.__popups, 0, "popups")
    ok(A.chatHas("already on the KoS list"), "told in chat")
end)

test("no prompt when the setting is off", function()
    local A = killerSetup()
    A.db().settings.killPrompt = false
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
    A.fire("PLAYER_DEAD")
    eq(#A.env.__popups, 0, "popups")
end)

test("only one prompt per death", function()
    local A = killerSetup()
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
    A.fire("PLAYER_DEAD")
    A.fire("PLAYER_DEAD")
    eq(#A.env.__popups, 1, "popups")
end)

test("without a combat log, falls back to an enemy player target", function()
    local A = killerSetup({ badEvents = { COMBAT_LOG_EVENT_UNFILTERED = true } })
    A.fire("PLAYER_DEAD")
    eq(A.env.__popups[1] and A.env.__popups[1].data.name, "John Smith", "prompted for target")
end)
