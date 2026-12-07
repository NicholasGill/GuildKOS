-- Killer detection from Blizzard's death recap (C_DeathRecap), the main method
-- on Forever where the combat log is hidden from addons.
local H = require("harness")
local test, eq, ok = H.test, H.eq, H.ok

local NO_CLEU = { COMBAT_LOG_EVENT_UNFILTERED = true }

-- One recap entry. The first entry in a recap is the killing blow.
local function hit(sourceName, sourceGUID, extra)
    local e = { event = "SPELL_DAMAGE", spellName = "Sinister Strike", amount = 300, timestamp = 100,
        sourceName = sourceName, sourceGUID = sourceGUID }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end

local function setup(opts)
    opts = opts or {}
    opts.forever, opts.realm, opts.badEvents = true, "", NO_CLEU
    return H.New(opts).login()
end

local function die(A)
    A.fire("PLAYER_DEAD")
    A.runTimers()
    return A.env.__popups[#A.env.__popups]
end

local function enemyTargetingMe(name, realm)
    return { name = name, realm = realm, guid = "Player-1-" .. name, hostile = true, targetsMe = true }
end

test("player killing blow in the recap is offered", function()
    local A = setup({ recap = { hit("Timmy Thiick", "Player-1-ABC"), hit("Timmy Thiick", "Player-1-ABC") } })
    local p = die(A)
    ok(p, "popup shown")
    eq(p.data.name, "Timmy Thiick", "name")
end)

test("mob killing blow is not blamed on a player who was targeting you", function()
    local A = setup({
        recap = { hit("Murloc Raider", "Creature-0-1-2-3-4"), hit("Timmy Thiick", "Player-1-ABC") },
        units = { nameplate1 = enemyTargetingMe("Timmy", "Thiick") },
        plates = { { namePlateUnitToken = "nameplate1" } },
    })
    A.env.__inCombat = true
    A.tick(1)
    eq(die(A), nil, "no popup")
end)

test("first-name-only recap name is completed from a player seen targeting you", function()
    local A = setup({
        recap = { hit("Timmy", nil, { sourceFlags = 0x400 + 0x40 }) },
        units = { nameplate1 = enemyTargetingMe("Timmy", "Thiick") },
        plates = { { namePlateUnitToken = "nameplate1" } },
    })
    A.env.__inCombat = true
    A.tick(1)
    A.env.__units.nameplate1 = nil   -- gone from view by the time you die
    A.env.__plates = {}
    eq(die(A).data.name, "Timmy Thiick", "name")
end)

test("recap with no GUID or flags: name matching a player you saw counts as a player", function()
    local A = setup({
        recap = { hit("Timmy Thiick", nil) },
        units = { target = enemyTargetingMe("Timmy", "Thiick") },
    })
    eq(die(A).data.name, "Timmy Thiick", "name")
end)

test("recap with no GUID or flags: unknown name is not treated as a player", function()
    local A = setup({ recap = { hit("Defias Bandit", nil) } })
    eq(die(A), nil, "no popup")
end)

test("killing blow from a pet falls back to the player who hit you before it", function()
    local A = setup({ recap = {
        hit("Wolf", "Pet-0-1-2-3-4"),
        hit("Timmy Thiick", "Player-1-ABC"),
    } })
    eq(die(A).data.name, "Timmy Thiick", "name")
end)

test("falling to death after a player hit you blames the player", function()
    local A = setup({ recap = {
        { event = "ENVIRONMENTAL_DAMAGE", environmentalType = "Falling", amount = 900, timestamp = 100 },
        hit("Timmy Thiick", "Player-1-ABC"),
    } })
    eq(die(A).data.name, "Timmy Thiick", "name")
end)

test("waits for a recap that shows up a moment after death", function()
    local A = setup({ recapAPI = true })
    A.fire("PLAYER_DEAD")
    eq(#A.env.__popups, 0, "nothing yet")
    A.runTimers(2)
    A.env.__recap = { hit("Timmy Thiick", "Player-1-ABC") }
    A.runTimers()
    eq(A.env.__popups[1] and A.env.__popups[1].data.name, "Timmy Thiick", "name")
end)

test("does not reuse the previous death's recap", function()
    local A = setup({ recap = { hit("Timmy Thiick", "Player-1-ABC") } })
    die(A)
    eq(#A.env.__popups, 1, "first death prompted")
    A.fire("PLAYER_DEAD")       -- recap still shows the first death
    A.runTimers(3)
    eq(#A.env.__popups, 1, "old recap not reused")
    A.env.__recap = { hit("Burts Gg", "Player-1-DEF") }
    A.env.__recapId = 2
    A.runTimers()
    eq(#A.env.__popups, 2, "second death prompted")
    eq(A.env.__popups[2].data.name, "Burts Gg", "second killer")
end)

test("no recap at all: falls back to the enemy who was targeting you", function()
    local A = setup({ recapAPI = true, units = { target = enemyTargetingMe("Timmy", "Thiick") } })
    eq(die(A) and A.env.__popups[1].data.name, "Timmy Thiick", "name")
end)

test("hidden recap values: falls back to the enemy who was targeting you", function()
    local A = setup({
        recap = { hit(H.SECRET, H.SECRET, { hideCaster = false }) },
        units = { target = enemyTargetingMe("Timmy", "Thiick") },
    })
    eq(die(A).data.name, "Timmy Thiick", "name")
end)

test("recap kill is still skipped in battlegrounds", function()
    local A = setup({ recap = { hit("Timmy Thiick", "Player-1-ABC") }, instance = "pvp" })
    eq(die(A), nil, "no popup")
end)

test("death debug saves the raw recap, and it replays to the same killer", function()
    local A = setup({ recap = { hit("Timmy", nil, { sourceFlags = 0x440 }), hit("Timmy", nil, { sourceFlags = 0x440 }) },
        units = { target = enemyTargetingMe("Timmy", "Thiick") } })
    A.slash("kos", "deathdebug on")
    die(A)
    local rec = A.db().deathLog[1]
    eq(rec.source, "death recap", "source")
    eq(rec.recap[1].sourceName, "Timmy", "raw recap saved")
    ok(A.chatHas("via death recap"), "summary line")
    local B = setup()
    eq(B.replayDeath(rec).data.name, "Timmy Thiick", "replayed killer")
end)
