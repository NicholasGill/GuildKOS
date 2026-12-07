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

---------------------------------------------------------------------------
-- When the combat log doesn't reach addons (modern client), fall back to
-- enemy players seen targeting you.
---------------------------------------------------------------------------
local function targeter(extra)
    local u = { name = "Timmy", realm = "Thiick", guid = KILLER_GUID, hostile = true, targetsMe = true }
    for k, v in pairs(extra or {}) do u[k] = v end
    return u
end

test("no combat log: enemy targeting you in combat is offered", function()
    local A = H.New({ forever = true, realm = "", badEvents = { COMBAT_LOG_EVENT_UNFILTERED = true },
        units = { nameplate1 = targeter() }, plates = { { namePlateUnitToken = "nameplate1" } } }).login()
    A.env.__inCombat = true
    A.tick(1)
    A.env.__units.nameplate1.targetsMe = false   -- they've moved on by the time you die
    A.tick(3)
    A.fire("PLAYER_DEAD")
    local p = A.env.__popups[1]
    ok(p, "popup shown")
    eq(p.data.name, "Timmy Thiick", "name")
end)

test("combat log values hidden: falls back to the enemy targeting you", function()
    local A = H.New({ forever = true, realm = "", units = { target = targeter() } }).login()
    A.combatLog(H.SECRET, H.SECRET, H.SECRET, H.SECRET)
    A.fire("PLAYER_DEAD")
    eq(A.env.__popups[1] and A.env.__popups[1].data.name, "Timmy Thiick", "prompted")
end)

test("enemy target who isn't targeting you is not blamed", function()
    local A = H.New({ badEvents = { COMBAT_LOG_EVENT_UNFILTERED = true },
        units = { target = targeter({ targetsMe = false }) } }).login()
    A.fire("PLAYER_DEAD")
    eq(#A.env.__popups, 0, "popups")
end)

test("dying to a mob shows nothing", function()
    local A = H.New({ badEvents = { COMBAT_LOG_EVENT_UNFILTERED = true },
        units = { target = { name = "Murloc Raider", npc = true, hostile = true, targetsMe = true } } }).login()
    A.env.__inCombat = true
    A.tick(1)
    A.env.__chat = {}
    A.fire("PLAYER_DEAD")
    eq(#A.env.__popups, 0, "popups")
    eq(#A.env.__chat, 0, "chat messages")
end)

test("enemy who targeted you long before you died is not blamed", function()
    local A = H.New({ badEvents = { COMBAT_LOG_EVENT_UNFILTERED = true },
        units = { nameplate1 = targeter() }, plates = { { namePlateUnitToken = "nameplate1" } } }).login()
    A.env.__inCombat = true
    A.tick(1)
    A.env.__units.nameplate1 = nil
    A.env.__now = A.env.__now + 30
    A.fire("PLAYER_DEAD")
    eq(#A.env.__popups, 0, "popups")
end)

test("/kos deathdebug reports what it can see", function()
    local A = killerSetup()
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
    A.slash("kos", "deathdebug show")
    ok(A.chatHas("Combat log: registered; events seen 1, aimed at you 1"), "combat log stats")
    ok(A.chatHas("hitting you %(combat log%): John Smith"), "last attacker")
end)

---------------------------------------------------------------------------
-- Death debug (/kos deathdebug): off by default; when on, each death is saved
-- to GuildKoSDB.deathLog and can be replayed.
---------------------------------------------------------------------------
test("death debug is off by default: nothing saved, nothing printed", function()
    local A = killerSetup()
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
    A.env.__chat = {}
    A.fire("PLAYER_DEAD")
    eq(A.db().deathLog, nil, "death log")
    ok(not A.chatHas("Death debug"), "no debug chat")
end)

test("/kos deathdebug toggles on and off", function()
    local A = killerSetup()
    A.slash("kos", "deathdebug")
    eq(A.db().settings.deathDebug, true, "on")
    A.slash("kos", "deathdebug")
    eq(A.db().settings.deathDebug, false, "off")
    A.slash("kos", "deathdebug on")
    eq(A.db().settings.deathDebug, true, "explicit on")
    A.slash("kos", "deathdebug off")
    eq(A.db().settings.deathDebug, false, "explicit off")
end)

test("with death debug on, a death is saved and summarized", function()
    local A = killerSetup()
    A.slash("kos", "deathdebug on")
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
    A.fire("PLAYER_DEAD")
    local rec = A.db().deathLog[1]
    ok(rec, "recorded")
    eq(rec.killer, "John Smith", "killer"); eq(rec.source, "combat log", "source")
    eq(rec.hits[1].srcName, "John Smith", "raw hit saved")
    ok(A.chatHas("Death debug: killer John Smith %(via combat log%)%. Combat log hits seen 1"), "summary line")
end)

test("a saved death replays to the same result", function()
    local A = H.New({ forever = true, realm = "", badEvents = { COMBAT_LOG_EVENT_UNFILTERED = true },
        units = { nameplate1 = targeter() }, plates = { { namePlateUnitToken = "nameplate1" } } }).login()
    A.slash("kos", "deathdebug on")
    A.env.__inCombat = true
    A.tick(1)
    A.fire("PLAYER_DEAD")
    local rec = A.db().deathLog[1]
    eq(rec.source, "targeting", "source")
    local B = H.New({ forever = true, realm = "", badEvents = { COMBAT_LOG_EVENT_UNFILTERED = true } }).login()
    local p = B.replayDeath(rec)
    eq(p and p.data.name, "Timmy Thiick", "replayed killer")
end)

-- Real deaths copied from the game's SavedVariables (tests/deaths/*.lua).
-- Each file returns { record = <a GuildKoSDB.deathLog entry>, expect = "First Last" or "none" }.
local dir = (arg[0]:match("^(.*)/[^/]*$") or ".") .. "/deaths"
local list = io.popen('ls "' .. dir .. '" 2>/dev/null')
for file in list:lines() do
    if file:match("%.lua$") then
        test("recorded death: " .. file, function()
            local fx = dofile(dir .. "/" .. file)
            local A = H.New({ forever = true, realm = "", badEvents = fx.record.combatLog == false
                and { COMBAT_LOG_EVENT_UNFILTERED = true } or nil }).login()
            local p = A.replayDeath(fx.record)
            eq(p and p.data.name or "none", fx.expect, "killer")
        end)
    end
end
list:close()

test("/kos deathdebug shows the last saved death (survives /reload)", function()
    local A = killerSetup()
    A.slash("kos", "deathdebug on")
    A.combatLog("SPELL_DAMAGE", KILLER_GUID, "John Smith", HOSTILE_PLAYER)
    A.fire("PLAYER_DEAD")
    local B = H.New({ db = A.db(), units = {} }).login()   -- simulate /reload with the saved data
    B.slash("kos", "deathdebug show")
    ok(B.chatHas("Last saved death .* killer John Smith via combat log"), "shows saved death")
end)
