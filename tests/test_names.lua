local H = require("harness")
local test, eq, ok = H.test, H.eq, H.ok

local function enemy(name, realm, extra)
    local u = { name = name, realm = realm, guid = "Player-1-" .. name, hostile = true, class = "Rogue", classFile = "ROGUE" }
    for k, v in pairs(extra or {}) do u[k] = v end
    return u
end

test("target name with no realm is used as-is", function()
    local A = H.New({ units = { target = enemy("John Smith", nil) } }).login()
    local n, r = A.ns.UnitBestName("target")
    eq(n, "John Smith", "name"); eq(r, nil, "realm")
end)

test("surname reported in the realm slot is dropped (no 'John Smith-Smith')", function()
    local A = H.New({ units = { target = enemy("John Smith", "Smith") } }).login()
    local n, r = A.ns.UnitBestName("target")
    eq(n, "John Smith", "name"); eq(r, nil, "realm")
    A.slash("kos", "ganked me")
    local e = A.entry("john smith-nightslayer")
    ok(e, "stored under your own realm")
    eq(A.ns.DisplayName(e), "John Smith", "display name")
    eq(A.entry("john smith-smith"), nil, "no doubled key")
end)

test("a real other realm is kept", function()
    local A = H.New({ units = { target = enemy("John Smith", "Stormrage") } }).login()
    local n, r = A.ns.UnitBestName("target")
    eq(n, "John Smith", "name"); eq(r, "Stormrage", "realm")
    A.slash("kos", "add")
    eq(A.ns.DisplayName(A.entry("john smith-stormrage")), "John Smith-Stormrage", "display name")
end)

test("first name only from UnitName falls back to UnitFullName", function()
    local A = H.New({ units = { target = enemy("John", nil, { fullName = "John Smith" }) } }).login()
    local n = A.ns.UnitBestName("target")
    eq(n, "John Smith", "name")
end)

test("fallback name with surname in the realm slot is cleaned too", function()
    local A = H.New({ units = { target = enemy("John", nil, { fullName = "John Smith", fullRealm = "Smith" }) } }).login()
    local n, r = A.ns.UnitBestName("target")
    eq(n, "John Smith", "name"); eq(r, nil, "realm")
end)

test("typing the target's name before the reason doesn't put it in the reason", function()
    local A = H.New({ units = { target = enemy("John Smith", nil) } }).login()
    A.slash("kos", "john smith camped the flight path")
    eq(A.entry("john smith-nightslayer").reason, "camped the flight path", "reason")
end)

test("add by name without a target", function()
    local A = H.New().login()
    A.slash("kos", "jane DOE ganked me twice")
    local e = A.entry("jane doe-nightslayer")
    ok(e, "entry exists")
    eq(e.name, "Jane Doe", "name"); eq(e.reason, "ganked me twice", "reason")
end)

test("a single-word name is rejected", function()
    local A = H.New().login()
    A.slash("kos", "Jane")
    ok(A.chatHas("two parts"), "warned about two-part names")
end)

test("typed 'Name-Surname' doubled form is cleaned; 'Name-Realm' kept", function()
    local A = H.New().login()
    local n, r = A.ns.ParseNameInput("John Smith-Smith")
    eq(n, "John Smith", "name"); eq(r, "NightSlayer", "realm")
    n, r = A.ns.ParseNameInput("john smith-Storm rage")
    eq(n, "John Smith", "name"); eq(r, "Stormrage", "realm")
end)

test("entries already saved doubled are fixed on login", function()
    local db = { entries = {
        ["john smith-smith"] = { name = "John Smith", realm = "Smith", reason = "old", by = "X", t = 5 },
        ["ann lee-stormrage"] = { name = "Ann Lee", realm = "Stormrage", reason = "", by = "X", t = 5 },
    } }
    local A = H.New({ db = db }).login()
    eq(A.entry("john smith-smith"), nil, "old key removed")
    local e = A.entry("john smith-nightslayer")
    ok(e, "moved to your realm"); eq(e.reason, "old", "kept reason"); eq(e.realm, "NightSlayer", "realm")
    ok(A.entry("ann lee-stormrage"), "other-realm entry untouched")
end)

test("doubled entries from guildmates on older versions are cleaned on receipt", function()
    local A = H.New().login()
    A.fire("CHAT_MSG_ADDON", "GKOS1", "A^100^Bob^John Smith^Smith^ganker^kos", "GUILD", "Bob-NightSlayer")
    ok(A.entry("john smith-nightslayer"), "stored under your realm")
    eq(A.entry("john smith-smith"), nil, "no doubled key")
end)

test("KoS target with surname in the realm slot still triggers an alert", function()
    local A = H.New({ units = { target = enemy("John Smith", "Smith") } }).login()
    A.ns.KoS:Add("John Smith", "NightSlayer", "ganker", "kos")
    ok(A.chatHas("KILL ON SIGHT"), "alerted")
    ok(A.ns.nearby["john smith-nightslayer"], "shown as nearby")
end)

---------------------------------------------------------------------------
-- The Forever client, as reported by /kos debug in game:
--   UnitName      -> "Timmy", "Thiick"
--   GetUnitName   -> "Timmy Thiick", nil
--   UnitFullName  -> "Timmy", "Thiick"
--   realm name    -> ""
---------------------------------------------------------------------------
local function forever(units, db)
    return H.New({ forever = true, realm = "", units = units, db = db }).login()
end

test("Forever: target name is 'Timmy Thiick', not 'Timmy Thiick-Thiick'", function()
    local A = forever({ target = enemy("Timmy", "Thiick") })
    local n, r = A.ns.UnitBestName("target")
    eq(n, "Timmy Thiick", "name"); eq(r, nil, "realm")
    A.slash("kos", "ganked me")
    local e = A.entry("timmy thiick-forever")
    ok(e, "stored")
    eq(A.ns.DisplayName(e), "Timmy Thiick", "display name")
end)

test("Forever: an empty realm name becomes 'Forever' so entries sync", function()
    local A = forever({ target = enemy("Timmy", "Thiick") })
    A.slash("kos", "ganked me")
    A.env.__timers[#A.env.__timers]()   -- run the send queue
    local msg = A.env.__sent[1]
    ok(msg, "entry sent to guild")
    ok(msg:find("^A%^%d+%^[^^]*%^Timmy Thiick%^Forever%^"), "sent with a non-empty realm: " .. tostring(msg))
end)

test("Forever: entries from guildmates with an empty realm are accepted", function()
    local A = forever()
    A.fire("CHAT_MSG_ADDON", "GKOS1", "A^100^Bob^Timmy Thiick^^ganker^kos", "GUILD", "Bob")
    ok(A.entry("timmy thiick-forever"), "stored")
end)

test("Forever: entries saved by older versions are fixed on login", function()
    local db = { entries = {
        ["timmy thiick-thiick"] = { name = "Timmy Thiick", realm = "Thiick", reason = "a", by = "X", t = 5 },
        ["ann lee-"] = { name = "Ann Lee", realm = "", reason = "b", by = "X", t = 5 },
    } }
    local A = forever({}, db)
    ok(A.entry("timmy thiick-forever"), "doubled entry fixed")
    ok(A.entry("ann lee-forever"), "empty-realm entry fixed")
    eq(A.entry("timmy thiick-thiick"), nil, "old doubled key gone")
    eq(A.entry("ann lee-"), nil, "old empty key gone")
end)

test("Forever: a listed target triggers a KoS alert", function()
    local A = forever({ target = enemy("Timmy", "Thiick") })
    A.ns.KoS:Add("Timmy Thiick", "Forever", "ganker", "kos")
    ok(A.chatHas("KILL ON SIGHT"), "alerted")
end)
