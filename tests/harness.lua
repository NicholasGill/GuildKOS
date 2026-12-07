-- Fake WoW environment: loads the real addon files into a sandbox per test.

local H = {}

local ROOT = (arg and arg[0] and arg[0]:match("^(.*)/tests/")) or "."

-- A stand-in for any frame/region: every method call is a no-op returning nil,
-- and any field read gives another mock, so UI code can build without a client.
local function Mock()
    local m = {}
    return setmetatable(m, {
        __index = function(t, k) local v = Mock(); rawset(t, k, v); return v end,
        __call = function() end,
    })
end
H.Mock = Mock

-- Something issecretvalue() reports as secret. Comparing it to a number errors,
-- like a real secret value does.
H.SECRET = setmetatable({}, {
    __lt = function() error("attempt to compare a secret value") end,
    __le = function() error("attempt to compare a secret value") end,
    __tostring = function() return "<secret>" end,
})

local function NewFrame(env)
    local f = Mock()
    rawset(f, "__events", {})
    rawset(f, "__scripts", {})
    rawset(f, "__shown", true)
    rawset(f, "RegisterEvent", function(self, ev)
        if env.__badEvents[ev] then error("Attempt to register unknown event \"" .. ev .. "\"") end
        self.__events[ev] = true
    end)
    rawset(f, "RegisterUnitEvent", function(self, ev) self.__events[ev] = true end)
    rawset(f, "UnregisterEvent", function(self, ev) self.__events[ev] = nil end)
    rawset(f, "SetScript", function(self, k, fn) self.__scripts[k] = fn end)
    rawset(f, "GetScript", function(self, k) return self.__scripts[k] end)
    rawset(f, "HookScript", function(self, k, fn) self.__scripts[k] = fn end)
    rawset(f, "IsShown", function(self) return self.__shown end)
    rawset(f, "Show", function(self) self.__shown = true end)
    rawset(f, "Hide", function(self) self.__shown = false end)
    rawset(f, "SetShown", function(self, v) self.__shown = v and true or false end)
    rawset(f, "CreateFontString", function() return NewFrame(env) end)
    rawset(f, "CreateTexture", function() return NewFrame(env) end)
    env.__frames[#env.__frames + 1] = f
    return f
end

-- opts.units: unit token -> { name, realm, guid, hostile, level, class, classFile }
function H.New(opts)
    opts = opts or {}
    local env = setmetatable({}, { __index = _G })
    env._G = env
    env.__frames, env.__timers, env.__tickers, env.__chat, env.__popups, env.__sent = {}, {}, {}, {}, {}, {}
    env.__badEvents = opts.badEvents or {}
    env.__now = 1000
    env.__units = opts.units or {}
    env.__plates = opts.plates or {}
    env.__inGuild = opts.inGuild ~= false
    env.__instance = opts.instance or "none"
    env.__zone, env.__subzone = opts.zone or "Duskwood", opts.subzone or ""

    local function U(unit) return env.__units[unit] end

    -- frames and UI
    env.CreateFrame = function() return NewFrame(env) end
    env.UIParent = NewFrame(env)
    env.__uiChildren = {}
    rawset(env.UIParent, "GetChildren", function() return unpack(env.__uiChildren) end)
    env.GameTooltip = NewFrame(env)
    env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) env.__chat[#env.__chat + 1] = msg end }
    env.StaticPopupDialogs = {}
    env.StaticPopup_Show = function(which, a, b, data)
        env.__popups[#env.__popups + 1] = { which = which, text1 = a, text2 = b, data = data }
    end
    env.UISpecialFrames = {}
    env.SlashCmdList = {}
    env.RAID_CLASS_COLORS = {}
    env.ChatTypeInfo = { RAID_WARNING = {} }
    env.RaidWarningFrame = Mock()
    env.RaidNotice_AddMessage = function() end
    env.PlaySound = function() end
    env.SOUNDKIT = {}
    env.ACCEPT, env.CANCEL = "Accept", "Cancel"
    env.ChatFrame_AddMessageEventFilter = function() end

    -- timers
    env.GetTime = function() return env.__now end
    env.GetServerTime = function() return 1700000000 + env.__now end
    env.C_Timer = {
        After = function(_, fn) env.__timers[#env.__timers + 1] = fn end,
        NewTicker = function(_, fn) env.__tickers[#env.__tickers + 1] = fn; return Mock() end,
    }

    -- chat/guild
    env.C_ChatInfo = {
        RegisterAddonMessagePrefix = function() end,
        SendAddonMessage = function(_, msg) env.__sent[#env.__sent + 1] = msg end,
    }
    env.IsInGuild = function() return env.__inGuild end
    env.Ambiguate = function(n) return (n:gsub("%-.*$", "")) end

    -- world
    env.GetZoneText = function() return env.__zone end
    env.GetSubZoneText = function() return env.__subzone end
    env.IsInInstance = function() return env.__instance ~= "none", env.__instance end
    env.GetRealmName = function() return opts.realm or "Night Slayer" end
    env.GetNormalizedRealmName = function() return ((opts.realm or "Night Slayer"):gsub(" ", "")) end
    env.IsInGroup = function() return false end
    env.IsInRaid = function() return false end
    env.GetNumGroupMembers = function() return 0 end
    env.GetNumSubgroupMembers = function() return 0 end

    -- units
    env.UnitName = function(unit)
        if unit == "player" then return opts.me or "Haveno Brightblade", nil end
        local u = U(unit)
        if u then return u.name, u.realm end
    end
    -- Same as Blizzard's Lua GetUnitName (built on UnitName). opts.forever copies
    -- what the Forever client does: surname in the realm slot, joined with a space.
    env.GetUnitName = function(unit, showServer)
        local n, s = env.UnitName(unit)
        if opts.forever then
            if s and s ~= "" then return n .. " " .. s, nil end
            return n, nil
        end
        if s and s ~= "" then return showServer and (n .. "-" .. s) or (n .. " (*)") end
        return n
    end
    env.UnitFullName = function(unit)
        local u = U(unit)
        if u and u.fullName then return u.fullName, u.fullRealm end
        return env.UnitName(unit)
    end
    env.UnitExists = function(unit) return unit == "player" or U(unit) ~= nil end
    env.UnitIsPlayer = function(unit) return unit == "player" or (U(unit) ~= nil and not U(unit).npc) end
    env.UnitIsUnit = function(a, b)
        if a == b then return true end
        local base = b == "player" and a:match("^(.+)target$")
        return base ~= nil and U(base) ~= nil and U(base).targetsMe == true
    end
    env.__inCombat = false
    env.UnitAffectingCombat = function() return env.__inCombat end
    env.UnitIsFriend = function(_, unit) local u = U(unit); return u ~= nil and not u.hostile end
    env.UnitCanAttack = function(_, unit) local u = U(unit); return u ~= nil and u.hostile == true end
    env.UnitGUID = function(unit)
        if unit == "player" then return "Player-1-ME" end
        local u = U(unit); return u and u.guid
    end
    env.UnitLevel = function(unit) local u = U(unit); return u and u.level or 60 end
    env.UnitClass = function(unit) local u = U(unit); if u then return u.class, u.classFile end end
    env.C_NamePlate = {
        GetNamePlates = function() return env.__plates end,
        GetNamePlateForUnit = function() return nil end,
    }

    -- combat log
    env.COMBATLOG_OBJECT_TYPE_PLAYER = 0x400
    env.COMBATLOG_OBJECT_REACTION_HOSTILE = 0x40
    env.COMBATLOG_OBJECT_REACTION_FRIENDLY = 0x10
    env.__cleu = {}
    env.CombatLogGetCurrentEventInfo = function() return unpack(env.__cleu, 1, 11) end
    env.bit = bit or require("bit")

    -- Death recap API: absent unless the test gives one (opts.recap = events, or
    -- opts.recapAPI = true to start with no recap yet).
    env.__recap = opts.recap
    env.__recapId = 1
    if opts.recap or opts.recapAPI then
        env.C_DeathRecap = {
            HasRecapEvents = function() return env.__recap ~= nil and #env.__recap > 0 end,
            GetRecapEvents = function() return env.__recap or {} end,
            GetRecapLink = function() return "|Hdeath:" .. env.__recapId .. "|h[Death]|h" end,
        }
    end

    env.issecretvalue = function(v) return v == H.SECRET end
    env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    env.tinsert = table.insert
    env.date = os.date

    env.GuildKoSDB = opts.db

    local ns = {}
    for _, file in ipairs({ "Core.lua", "UI.lua", "LFG.lua" }) do
        local chunk = assert(loadfile(ROOT .. "/" .. file))
        setfenv(chunk, env)
        chunk("GuildKoS", ns)
    end

    local A = { env = env, ns = ns }

    function A.fire(event, ...)
        for _, f in ipairs(env.__frames) do
            local fn = f.__scripts.OnEvent
            if f.__events[event] and fn then fn(f, event, ...) end
        end
    end

    function A.login()
        A.fire("ADDON_LOADED", "GuildKoS")
        A.fire("PLAYER_LOGIN")
        return A
    end

    function A.tick(sec)
        env.__now = env.__now + (sec or 1)
        for _, fn in ipairs(env.__tickers) do fn() end
    end

    -- Run pending C_Timer.After callbacks (including ones they schedule).
    function A.runTimers(limit)
        for _ = 1, limit or 200 do
            local fn = table.remove(env.__timers, 1)
            if not fn then return end
            env.__now = env.__now + 0.25
            fn()
        end
    end

    function A.slash(cmd, text) env.SlashCmdList[cmd == "avoid" and "GUILDKOSAVOID" or "GUILDKOS"](text) end
    function A.db() return env.GuildKoSDB end
    function A.entry(key) return env.GuildKoSDB.entries[key] end

    function A.chatHas(pat)
        for _, m in ipairs(env.__chat) do if m:find(pat) then return true end end
        return false
    end

    function A.combatLog(sub, srcGUID, srcName, srcFlags, dstGUID)
        env.__cleu = { env.__now, sub, false, srcGUID, srcName, srcFlags, 0, dstGUID or "Player-1-ME", "Me", 0, 0 }
        A.fire("COMBAT_LOG_EVENT_UNFILTERED")
    end

    -- Feed a death recorded in GuildKoSDB.deathLog back through the addon.
    function A.replayDeath(rec)
        local deathAt = env.__now + 100
        local function val(v) if v == "<secret>" then return H.SECRET end return v end
        local steps = {}
        for _, h in ipairs(rec.hits or {}) do steps[#steps + 1] = { at = h.secondsBeforeDeath, hit = h } end
        for i, t in ipairs(rec.targeters or {}) do steps[#steps + 1] = { at = t.secondsBeforeDeath, tgt = t, i = i } end
        table.sort(steps, function(a, b) return a.at > b.at end)
        env.__instance = rec.instance or "none"
        if rec.recap then
            local recap = {}
            for i, ev in ipairs(rec.recap) do
                local c = {}
                for k, v in pairs(ev) do c[k] = val(v) end
                recap[i] = c
            end
            env.__recap = recap
            env.C_DeathRecap = env.C_DeathRecap or {
                HasRecapEvents = function() return env.__recap ~= nil and #env.__recap > 0 end,
                GetRecapEvents = function() return env.__recap or {} end,
                GetRecapLink = function() return "|Hdeath:" .. env.__recapId .. "|h[Death]|h" end,
            }
        end
        for _, s in ipairs(steps) do
            env.__now = deathAt - s.at
            if s.hit then
                local h = s.hit
                A.combatLog(val(h.sub), val(h.srcGUID), val(h.srcName), val(h.srcFlags))
            else
                local token = "nameplate" .. s.i
                env.__units[token] = { name = val(s.tgt.unitName), realm = val(s.tgt.unitRealm),
                    guid = "Player-1-" .. tostring(s.tgt.name), hostile = true, targetsMe = true }
                env.__plates[#env.__plates + 1] = { namePlateUnitToken = token }
                A.fire("UNIT_HEALTH", "player")
            end
        end
        env.__now = deathAt
        A.fire("PLAYER_DEAD")
        A.runTimers()
        return env.__popups[#env.__popups]
    end

    return A
end

---------------------------------------------------------------------------
-- Tiny test runner
---------------------------------------------------------------------------
local tests = {}
function H.test(name, fn) tests[#tests + 1] = { name = name, fn = fn } end

function H.eq(actual, expected, what)
    if actual ~= expected then
        error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2)
    end
end

function H.ok(v, what)
    if not v then error((what or "expected true"), 2) end
end

function H.run()
    local failed = 0
    for _, t in ipairs(tests) do
        local ok, err = pcall(t.fn)
        if ok then
            print("  ok   " .. t.name)
        else
            failed = failed + 1
            print("  FAIL " .. t.name .. "\n       " .. tostring(err))
        end
    end
    print(("%d passed, %d failed\n"):format(#tests - failed, failed))
    tests = {}
    return failed == 0
end

return H
