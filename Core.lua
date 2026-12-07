-- Guild KoS: shared Kill-on-Sight list for WoW: Forever
-- Core: data, detection, guild sync, slash commands.

local ADDON, ns = ...
local PREFIX = "GKOS1"
local SEP = "^"

local KoS = CreateFrame("Frame")
ns.KoS = KoS

local DEFAULTS = {
    sound        = true,   -- play a sound on new sighting
    raidWarning  = true,   -- big center-screen text
    shareSpotted = true,   -- tell the guild when you spot someone
    showReports  = true,   -- show guildmates' sightings in the alert box
    plateIcon    = true,   -- skull over KoS nameplates
    locked       = false,  -- alert box position locked
    avoidWarn    = true,   -- warn about Avoid-list players (invites, groups, tooltips)
    killPrompt   = true,   -- offer to add whoever killed you
    deathDebug   = false,  -- save each death to deathLog and summarize it in chat
}

local NEARBY_TIMEOUT   = 20    -- seconds a target stays "nearby" after its plate vanishes
local REALERT_COOLDOWN = 90    -- don't re-alarm for the same person within this window
local SPOT_COOLDOWN    = 60    -- don't re-broadcast the same sighting within this window
local REPORT_TIMEOUT   = 300   -- guild sightings shown for 5 minutes

local db
local myName, myRealm, myFull
ns.nearby  = {}   -- key -> { entry, class, classFile, level, lastSeen, plates = {unit=true} }
ns.reports = {}   -- key -> { entry, by, zone, time, level, classFile }
local plateKey   = {}  -- nameplate unit -> key
local lastAlert  = {}
local lastSpot   = {}
local warnedInGroup = {}  -- avoid keys already warned about in the current group

local function KindOf(e) return (e and e.kind == "avoid") and "avoid" or "kos" end
ns.KindOf = KindOf
local KIND_LABEL = { kos = "KoS list", avoid = "Avoid list" }
local KIND_COLOR = { kos = "|cffff5555", avoid = "|cffffa040" }
ns.KIND_LABEL, ns.KIND_COLOR = KIND_LABEL, KIND_COLOR

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffff3333Guild KoS|r: " .. msg)
end
ns.Print = Print

local function StripRealm(r)
    return (r:gsub("[%s%-']", ""))
end

local function NormRealm(r)
    if r == nil or r == "" then return myRealm end
    return StripRealm(r)
end

-- "john   SMITH" -> "John Smith" (Forever names are First + Last)
local function ProperName(n)
    n = n:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return (n:gsub("(%S)(%S*)", function(a, b) return a:upper() .. b:lower() end))
end

local function MakeKey(name, realm)
    return ProperName(name):lower() .. "-" .. NormRealm(realm):lower()
end

local function FirstWord(n) return (n:match("^(%S+)")) end
ns.MakeKey = MakeKey

local function Clean(s, maxLen)
    s = tostring(s or ""):gsub("[%^|\t\r\n]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if maxLen and #s > maxLen then s = s:sub(1, maxLen) end
    return s
end

local function Split(s)
    local t = {}
    for field in (s .. SEP):gmatch("(.-)%" .. SEP) do t[#t + 1] = field end
    return t
end

local function DisplayName(e)
    if e.realm and e.realm ~= myRealm then return e.name .. "-" .. e.realm end
    return e.name
end
ns.DisplayName = DisplayName

-- "First Last", "First Last-Realm" or "First" -> name, realm
-- Some name APIs put the surname in the realm slot ("John Smith", "Smith"),
-- which would be stored and shown as "John Smith-Smith".
local function RealmRepeatsName(name, realm)
    if type(name) ~= "string" or type(realm) ~= "string" or realm == "" then return false end
    local last = name:match("(%S+)%s*$")
    return last ~= nil and StripRealm(last):lower() == StripRealm(realm):lower()
end

local function CleanRealm(name, realm)
    if realm == "" or RealmRepeatsName(name, realm) then return nil end
    return realm
end

local function ParseNameInput(s)
    s = Clean(s):gsub('"', "")
    local n, r = s:match("^([^%-]+)%-(.+)$")
    if n then return ProperName(n), CleanRealm(n, StripRealm(r)) or myRealm end
    if s == "" then return nil end
    return ProperName(s), myRealm
end

-- Pull a name off the front of slash-command text; returns name, realm, rest.
-- Accepts  "First Last" reason   or   First Last reason   (first two words).
local function TakeName(text)
    text = text:gsub("^%s+", "")
    local quoted, after = text:match('^"([^"]+)"%s*(.-)$')
    if quoted then
        local n, r = ParseNameInput(quoted)
        return n, r, after
    end
    local w1, w2, after2 = text:match("^(%S+)%s+(%S+)%s*(.-)$")
    if w1 then
        local n, r = ParseNameInput(w1 .. " " .. w2)
        return n, r, after2
    end
    local n, r = ParseNameInput(text)
    return n, r, ""
end

-- Best full name for a unit. Forever names have two parts; if UnitName only
-- gives the first part, try the other name APIs for one that has both.
local function UnitBestName(unit)
    local ok, n, r = pcall(UnitName, unit)
    if not ok or IsSecret(n) or IsSecret(r) or not n then return end
    if n:find(" ") then return n, CleanRealm(n, r) end
    for _, fn in ipairs({ GetUnitName, UnitFullName }) do
        if fn then
            local ok2, a, b = pcall(fn, unit, true)
            if ok2 and type(a) == "string" and not IsSecret(a) and not IsSecret(b) then
                local nm, rl = a:match("^([^%-]+)%-(.+)$")
                nm = nm or a
                if nm:find(" ") then return nm, CleanRealm(nm, rl or b or r) end
            end
        end
    end
    return n, CleanRealm(n, r)
end

-- Unit tokens for every player the game can currently show us.
local function NearbyUnits()
    local units = { "target", "mouseover", "focus" }
    if C_NamePlate and C_NamePlate.GetNamePlates then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and plates then
            for _, p in ipairs(plates) do
                if p.namePlateUnitToken then units[#units + 1] = p.namePlateUnitToken end
            end
        end
    end
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    else
        for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
    end
    return units
end

local function Zone()
    local zone, sub = GetZoneText() or "", GetSubZoneText() or ""
    if sub ~= "" and sub ~= zone then return sub .. ", " .. zone end
    return zone
end

---------------------------------------------------------------------------
-- Comms (throttled queue; pending keys are dropped if someone else sends first)
---------------------------------------------------------------------------
local rawQueue, keyQueue, pending, queued = {}, {}, {}, {}
local pumping = false

local function EncodeEntry(e)
    if e.removed then
        return table.concat({ "R", e.t, e.by, e.name, e.realm }, SEP)
    end
    return table.concat({ "A", e.t, e.by, e.name, e.realm, e.reason or "", KindOf(e) }, SEP)
end

local function Pump()
    local msg = table.remove(rawQueue, 1)
    while not msg and #keyQueue > 0 do
        local key = table.remove(keyQueue, 1)
        if queued[key] and db.entries[key] then msg = EncodeEntry(db.entries[key]) end
        queued[key] = nil
    end
    if not msg then pumping = false return end
    if IsInGuild() then
        pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, "GUILD")
    end
    C_Timer.After(0.3, Pump)
end

local function StartPump()
    if not pumping then pumping = true; C_Timer.After(0.05, Pump) end
end

local function SendRaw(...)
    if not IsInGuild() then return end
    rawQueue[#rawQueue + 1] = table.concat({ ... }, SEP)
    StartPump()
end

-- Schedule a key to be shared after `delay` seconds unless someone beats us to it.
local function SchedulePending(key, delay)
    local due = GetTime() + delay
    if not pending[key] or pending[key] > due then pending[key] = due end
end

local function CancelPending(key)
    pending[key] = nil
    queued[key] = nil
end

local function ScheduleAll(minDelay, spread)
    for key in pairs(db.entries) do
        SchedulePending(key, minDelay + math.random() * spread)
    end
end

local function FlushDuePending()
    local now = GetTime()
    local any = false
    for key, due in pairs(pending) do
        if due <= now then
            pending[key] = nil
            if not queued[key] then
                queued[key] = true
                keyQueue[#keyQueue + 1] = key
                any = true
            end
        end
    end
    if any then StartPump() end
end

---------------------------------------------------------------------------
-- Data
---------------------------------------------------------------------------
-- Returns true if the incoming version replaced ours.
local function ApplyEntry(name, realm, reason, by, t, removed, kind)
    local key = MakeKey(name, realm)
    local cur = db.entries[key]
    if cur and cur.t >= t then return false, key, cur.t > t end
    db.entries[key] = {
        name = name, realm = realm, reason = reason, by = by, t = t,
        removed = removed or nil,
        kind = (kind == "avoid") and "avoid" or nil,
    }
    return true, key, false
end

function KoS:Add(name, realm, reason, kind)
    kind = (kind == "avoid") and "avoid" or "kos"
    reason = Clean(reason, 100)
    local t = math.max(GetServerTime(), (db.entries[MakeKey(name, realm)] or { t = 0 }).t + 1)
    local _, key = ApplyEntry(name, realm, reason, myName, t, false, kind)
    CancelPending(key)
    local e = db.entries[key]
    ns.nearby[key] = nil
    if IsInGuild() then rawQueue[#rawQueue + 1] = EncodeEntry(e); StartPump() end
    Print(("Added %s%s|r to the %s%s"):format(KIND_COLOR[kind], DisplayName(e), KIND_LABEL[kind],
        reason ~= "" and (" (" .. reason .. ")") or ""))
    KoS:ScanAll()
    ns.Refresh()
end

-- Change just the reason; keeps who originally added them and which list.
function KoS:SetReason(key, reason)
    local e = db.entries[key]
    if not e or e.removed then return end
    reason = Clean(reason, 100)
    if reason == (e.reason or "") then return end
    local t = math.max(GetServerTime(), e.t + 1)
    ApplyEntry(e.name, e.realm, reason, e.by, t, false, KindOf(e))
    CancelPending(key)
    if IsInGuild() then rawQueue[#rawQueue + 1] = EncodeEntry(db.entries[key]); StartPump() end
    Print(("Updated reason for %s%s|r: %s"):format(KIND_COLOR[KindOf(e)], DisplayName(e),
        reason ~= "" and reason or "(none)"))
    ns.Refresh()
end

function KoS:Remove(key)
    local e = db.entries[key]
    if not e or e.removed then return false end
    local t = math.max(GetServerTime(), e.t + 1)
    ApplyEntry(e.name, e.realm, "", myName, t, true)
    CancelPending(key)
    if IsInGuild() then rawQueue[#rawQueue + 1] = EncodeEntry(db.entries[key]); StartPump() end
    ns.nearby[key], ns.reports[key] = nil, nil
    Print(("Removed %s from the %s"):format(DisplayName(e), KIND_LABEL[KindOf(e)]))
    KoS:ScanAll()
    ns.Refresh()
    return true
end

function KoS:ActiveEntries(kind)
    local list = {}
    for key, e in pairs(db.entries) do
        if not e.removed and (not kind or KindOf(e) == kind) then list[#list + 1] = { key = key, e = e } end
    end
    table.sort(list, function(a, b) return a.e.name < b.e.name end)
    return list
end

-- Exact full-name match first; otherwise a unique first-name-only match.
-- kind (optional) limits the search to one list.
function KoS:Find(input, realmHint, kind)
    local name, realm = ParseNameInput(input)
    if not name then return end
    local function ok(e) return e and not e.removed and (not kind or KindOf(e) == kind) end
    local key = MakeKey(name, realmHint or realm)
    if ok(db.entries[key]) then return key end
    local lname = name:lower()
    for k, e in pairs(db.entries) do
        if ok(e) and e.name:lower() == lname then return k end
    end
    if not name:find(" ") then
        local found
        for k, e in pairs(db.entries) do
            if ok(e) and FirstWord(e.name):lower() == lname then
                if found then return nil end   -- ambiguous
                found = k
            end
        end
        return found, found ~= nil
    end
end

ns.ParseNameInput = ParseNameInput
ns.UnitBestName = UnitBestName

---------------------------------------------------------------------------
-- Detection
---------------------------------------------------------------------------
local function SetPlateIcon(unit, show)
    if not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then return end
    local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
    if not ok or not plate or (plate.IsForbidden and plate:IsForbidden()) then return end
    local icon = plate.GuildKoSIcon
    if show and db.settings.plateIcon then
        if not icon then
            icon = plate:CreateTexture(nil, "OVERLAY")
            icon:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_8")
            icon:SetSize(26, 26)
            icon:SetPoint("BOTTOM", plate.UnitFrame or plate, "TOP", 0, 2)
            plate.GuildKoSIcon = icon
        end
        icon:Show()
    elseif icon then
        icon:Hide()
    end
end

local function Alert(key, rec)
    local e = rec.entry
    local color = rec.classFile and RAID_CLASS_COLORS[rec.classFile]
    local nameText = color and color:WrapTextInColorCode(DisplayName(e)) or DisplayName(e)
    local lvl = rec.level and rec.level > 0 and (" (" .. rec.level .. (rec.class and (" " .. rec.class) or "") .. ")") or ""
    local text = "KILL ON SIGHT: " .. nameText .. lvl .. (rec.partial and " (first-name match)" or "")
    if db.settings.raidWarning and RaidNotice_AddMessage and RaidWarningFrame then
        RaidNotice_AddMessage(RaidWarningFrame, text, ChatTypeInfo["RAID_WARNING"])
    end
    if db.settings.sound then
        PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959, "Master")
    end
    Print(text .. (e.reason ~= "" and (" — " .. e.reason) or ""))
    if not rec.test and db.settings.shareSpotted and (not lastSpot[key] or GetTime() - lastSpot[key] > SPOT_COOLDOWN) then
        lastSpot[key] = GetTime()
        SendRaw("S", e.name, e.realm, Clean(Zone(), 60), rec.level or 0, rec.classFile or "")
    end
end

function KoS:CheckUnit(unit, isPlate)
    if not db or not UnitExists(unit) then return end
    local okP, isPlayer = pcall(UnitIsPlayer, unit)
    if not okP or IsSecret(isPlayer) or not isPlayer then return end
    if UnitIsUnit(unit, "player") then return end
    local name, realm = UnitBestName(unit)
    if not name then return end
    local key, partial = MakeKey(name, realm), false
    local e = db.entries[key]
    if (not e or e.removed) and not name:find(" ") then
        -- the game only told us a first name: match it if exactly one entry fits
        local k = KoS:Find(name, realm, "kos")
        if k then key, e, partial = k, db.entries[k], true end
    end
    if isPlate then
        plateKey[unit] = key
    end
    if not e or e.removed or KindOf(e) ~= "kos" then
        if isPlate then SetPlateIcon(unit, false) end
        return
    end

    local rec = ns.nearby[key]
    if not rec then
        rec = { plates = {} }
        ns.nearby[key] = rec
    end
    rec.entry = e
    rec.partial = partial
    rec.lastSeen = GetTime()
    local level = UnitLevel(unit)
    if not IsSecret(level) then rec.level = level end
    local cls, classFile = UnitClass(unit)
    if not IsSecret(cls) and not IsSecret(classFile) then rec.class, rec.classFile = cls, classFile end
    if isPlate then
        rec.plates[unit] = true
        SetPlateIcon(unit, true)
    end

    if not lastAlert[key] or GetTime() - lastAlert[key] > REALERT_COOLDOWN then
        lastAlert[key] = GetTime()
        Alert(key, rec)
    end
    ns.Refresh()
end

function KoS:ScanAll()
    if not C_NamePlate or not C_NamePlate.GetNamePlates then return end
    for _, rec in pairs(ns.nearby) do wipe(rec.plates) end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if ok and plates then
        for _, plate in ipairs(plates) do
            local unit = plate.namePlateUnitToken
            if unit then
                SetPlateIcon(unit, false)
                self:CheckUnit(unit, true)
            end
        end
    end
    self:CheckUnit("target")
end

local function Expire()
    local now = GetTime()
    local changed = false
    for key, rec in pairs(ns.nearby) do
        if not next(rec.plates) and now - rec.lastSeen > NEARBY_TIMEOUT then
            ns.nearby[key] = nil
            changed = true
        end
    end
    for key, r in pairs(ns.reports) do
        if now - r.time > REPORT_TIMEOUT then
            ns.reports[key] = nil
            changed = true
        end
    end
    return changed
end

---------------------------------------------------------------------------
-- Incoming messages
---------------------------------------------------------------------------
local function OnAddonMessage(text, sender)
    if not sender then return end
    local senderShort = Ambiguate(sender, "none")
    if senderShort == myName or sender == myFull then return end
    local f = Split(text)
    local cmd = f[1]

    if cmd == "A" or cmd == "R" then
        local t = tonumber(f[2])
        local by, name, realm = f[3], f[4], f[5]
        if not t or not name or name == "" then return end
        if not realm or realm == "" then realm = myRealm end   -- older versions sent "" on Forever
        if RealmRepeatsName(name, realm) then realm = myRealm end   -- older versions sent "John Smith" / "Smith"
        local reason = cmd == "A" and Clean(f[6], 100) or ""
        local kind = (f[7] == "avoid") and "avoid" or "kos"
        local changed, key, oursNewer = ApplyEntry(name, realm, reason, by, t, cmd == "R", kind)
        if oursNewer then
            SchedulePending(key, 2 + math.random() * 4)  -- correct a stale copy
        else
            CancelPending(key)                            -- they covered it
        end
        if changed then
            if cmd == "R" or kind == "avoid" then ns.nearby[key], ns.reports[key] = nil, nil end
            KoS:ScanAll()
            ns.Refresh()
        end

    elseif cmd == "H" then
        -- someone logged in / asked to sync: share everything, staggered and de-duplicated
        local n = 0
        for _ in pairs(db.entries) do n = n + 1 end
        ScheduleAll(2, math.max(8, n * 0.4))

    elseif cmd == "S" and db.settings.showReports then
        local name, realm, zone = f[2], f[3], f[4] or "?"
        if not name or not realm then return end
        if RealmRepeatsName(name, realm) then realm = myRealm end
        local key = MakeKey(name, realm)
        local e = db.entries[key]
        if not e or e.removed or KindOf(e) ~= "kos" then return end
        local isNew = not ns.reports[key] or GetTime() - ns.reports[key].time > SPOT_COOLDOWN
        ns.reports[key] = {
            entry = e, by = senderShort, zone = zone, time = GetTime(),
            level = tonumber(f[5]), classFile = f[6] ~= "" and f[6] or nil,
        }
        if isNew then
            Print(("%s spotted |cffff5555%s|r in %s"):format(senderShort, DisplayName(e), zone))
            if db.settings.sound then PlaySound((SOUNDKIT and SOUNDKIT.TELL_MESSAGE) or 3081, "Master") end
        end
        ns.Refresh()
    end
end

---------------------------------------------------------------------------
-- Avoid list: warnings about same-faction players you don't want to group with
---------------------------------------------------------------------------
-- Look up a name (as the game gave it) on one list.
local function LookupName(fullName, kind)
    if not fullName or IsSecret(fullName) then return end
    local key = KoS:Find(fullName, nil, kind)
    return key and db.entries[key], key
end

local function AvoidWarn(e, why)
    local kind = KindOf(e)
    if kind == "avoid" and not db.settings.avoidWarn then return end
    local text = ("%s: %s %s"):format(kind == "avoid" and "AVOID" or "KoS", DisplayName(e), why)
    if RaidNotice_AddMessage and RaidWarningFrame then
        local c = kind == "avoid" and { r = 1, g = 0.6, b = 0.15 } or { r = 1, g = 0.25, b = 0.25 }
        RaidNotice_AddMessage(RaidWarningFrame, text, c)
    end
    if db.settings.sound then
        PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959, "Master")
    end
    Print(KIND_COLOR[kind] .. text .. "|r" .. (e.reason ~= "" and (" — " .. e.reason) or "") ..
        " |cff999999(added by " .. (e.by or "?") .. ")|r")
end

ns.AvoidWarn = AvoidWarn
ns.IsSecret = IsSecret

-- Whispers: warn (at most every 5 min per person) and tag the line in chat.
local WHISPER_COOLDOWN = 300
local lastWhisperWarn = {}

local function WhisperEntry(author)
    if type(author) ~= "string" or author == "" or IsSecret(author) then return end
    local key = KoS:Find(author)
    local e = key and db.entries[key]
    if e and not e.removed then return e, key end
end

local function OnWhisper(author)
    local e, key = WhisperEntry(author)
    if not e then return end
    if lastWhisperWarn[key] and GetTime() - lastWhisperWarn[key] < WHISPER_COOLDOWN then return end
    lastWhisperWarn[key] = GetTime()
    AvoidWarn(e, "whispered you")
end

local function WhisperFilter(_, _, msg, author, ...)
    if IsSecret(msg) or IsSecret(author) then return false end
    local ok, e = pcall(WhisperEntry, author)
    if not ok or not e then return false end
    local kind = KindOf(e)
    if kind == "avoid" and not db.settings.avoidWarn then return false end
    local tag = kind == "avoid" and "|cffffa040[AVOID]|r " or "|cffff4040[KoS]|r "
    return false, tag .. msg, author, ...
end

local function HookWhispers()
    local add = ChatFrame_AddMessageEventFilter
        or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
    if not add then return end
    pcall(add, "CHAT_MSG_WHISPER", WhisperFilter)
    pcall(add, "CHAT_MSG_WHISPER_INFORM", WhisperFilter)
end

local function CheckGroup()
    if not IsInGroup() then wipe(warnedInGroup) return end
    local prefix, count = "party", GetNumSubgroupMembers()
    if IsInRaid() then prefix, count = "raid", GetNumGroupMembers() end
    local present = {}
    for i = 1, count do
        local unit = prefix .. i
        if UnitExists(unit) and not UnitIsUnit(unit, "player") then
            local n, r = UnitBestName(unit)
            if n then
                local key = MakeKey(n, r)
                local e = db.entries[key]
                if not (e and not e.removed and KindOf(e) == "avoid") then
                    e, key = LookupName(n, "avoid")
                end
                if e and key then
                    present[key] = true
                    if not warnedInGroup[key] then
                        warnedInGroup[key] = true
                        AvoidWarn(e, "is in your group")
                    end
                end
            end
        end
    end
    for key in pairs(warnedInGroup) do
        if not present[key] then warnedInGroup[key] = nil end
    end
end

local function HookTooltips()
    if not TooltipDataProcessor or not TooltipDataProcessor.AddTooltipPostCall
        or not Enum or not Enum.TooltipDataType then return end
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
        if tooltip ~= GameTooltip then return end
        local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
        if not ok or IsSecret(unit) or not unit then return end
        local okP, isPlayer = pcall(UnitIsPlayer, unit)
        if not okP or IsSecret(isPlayer) or not isPlayer then return end
        local n, r = UnitBestName(unit)
        if not n then return end
        local e = db.entries[MakeKey(n, r)]
        if not e or e.removed then return end
        local kind = KindOf(e)
        if kind == "avoid" and not db.settings.avoidWarn then return end
        local label = kind == "avoid" and "Guild Avoid list" or "Guild KoS"
        local cr, cg, cb = 1, 0.33, 0.33
        if kind == "avoid" then cr, cg, cb = 1, 0.63, 0.25 end
        tooltip:AddLine(label .. (e.reason ~= "" and (": " .. e.reason) or ""), cr, cg, cb, true)
        tooltip:AddLine("added by " .. (e.by or "?"), 0.6, 0.6, 0.6)
    end)
end

---------------------------------------------------------------------------
-- Killed by a player: offer to add them
---------------------------------------------------------------------------
local KILLER_WINDOW = 15   -- last hostile player to hit you within this many seconds
local FLAG_PLAYER  = COMBATLOG_OBJECT_TYPE_PLAYER or 0x400
local FLAG_HOSTILE = COMBATLOG_OBJECT_REACTION_HOSTILE or 0x40
local myGUID
local lastAttacker   -- { guid, name, realm, time }
local combatLogOK = false

-- Best name for a GUID: a visible unit gives the full two-part name; otherwise
-- fall back to the combat log name.
local function NameForGUID(guid, logName)
    for _, u in ipairs(NearbyUnits()) do
        local ok, g = pcall(UnitGUID, u)
        if ok and not IsSecret(g) and g == guid then
            local n, r = UnitBestName(u)
            if n then return n, r end
        end
    end
    local n, r = logName:match("^([^%-]+)%-(.+)$")
    if n then return n, CleanRealm(n, r) end
    return logName, nil
end

local cleuStats = { seen = 0, toMe = 0, secret = 0 }
local lastTargeter   -- { name, realm, time }: last enemy player seen targeting you in combat
local lastTargeterScan = 0

local function SafeBool(fn, ...)
    local ok, v = pcall(fn, ...)
    return ok and not IsSecret(v) and v and true or false
end

-- Raw observations kept for the death log (saved so a real death can be replayed in tests).
local recentHits, recentTargeters = {}, {}
local function Raw(v) if IsSecret(v) then return "<secret>" end return v end
local function Remember(buf, rec)
    buf[#buf + 1] = rec
    if #buf > 10 then table.remove(buf, 1) end
end

-- The combat log can be hidden from addons on the modern client, so also note
-- any enemy player who is targeting you while you're fighting.
local function ScanTargeters()
    for _, u in ipairs(NearbyUnits()) do
        if SafeBool(UnitExists, u) and SafeBool(UnitIsPlayer, u)
            and SafeBool(UnitCanAttack, "player", u) and SafeBool(UnitIsUnit, u .. "target", "player") then
            local n, r = UnitBestName(u)
            if n then
                lastTargeter = { name = n, realm = r, time = GetTime() }
                local last = recentTargeters[#recentTargeters]
                if last and last.name == n then
                    last.time = GetTime()
                else
                    local okN, rawName, rawRealm = pcall(UnitName, u)
                    Remember(recentTargeters, { time = GetTime(), name = n, realm = r,
                        unitName = okN and Raw(rawName) or nil, unitRealm = okN and Raw(rawRealm) or nil })
                end
            end
        end
    end
end

local function OnCombatLog()
    cleuStats.seen = cleuStats.seen + 1
    local _, sub, _, srcGUID, srcName, srcFlags, _, dstGUID = CombatLogGetCurrentEventInfo()
    if IsSecret(dstGUID) then cleuStats.secret = cleuStats.secret + 1 return end
    if dstGUID ~= myGUID then return end
    cleuStats.toMe = cleuStats.toMe + 1
    Remember(recentHits, { time = GetTime(), sub = Raw(sub), srcGUID = Raw(srcGUID),
        srcName = Raw(srcName), srcFlags = Raw(srcFlags) })
    if IsSecret(sub) or IsSecret(srcGUID) or IsSecret(srcName) or IsSecret(srcFlags) then
        cleuStats.secret = cleuStats.secret + 1
        return
    end
    if type(srcName) ~= "string" or type(srcFlags) ~= "number" then return end
    if not (sub:find("_DAMAGE$") or sub == "SPELL_INSTAKILL") then return end
    if bit.band(srcFlags, FLAG_PLAYER) == 0 or bit.band(srcFlags, FLAG_HOSTILE) == 0 then return end
    if lastAttacker and lastAttacker.guid == srcGUID and lastAttacker.name:find(" ") then
        lastAttacker.time = GetTime()
        return
    end
    local n, r = NameForGUID(srcGUID, srcName)
    lastAttacker = { guid = srcGUID, name = n, realm = r, time = GetTime() }
end

-- Re-key entries saved as "John Smith" on realm "Smith", or with an empty realm,
-- under your own realm.
local function FixDoubledNames()
    local bad = {}
    for key, e in pairs(db.entries) do
        if not e.realm or e.realm == "" or RealmRepeatsName(e.name, e.realm) then bad[#bad + 1] = key end
    end
    for _, key in ipairs(bad) do
        local e = db.entries[key]
        db.entries[key] = nil
        e.realm = myRealm
        local newKey = MakeKey(e.name, myRealm)
        local cur = db.entries[newKey]
        if not cur or cur.t < e.t then db.entries[newKey] = e end
    end
end

local function Fresh(rec) return rec and GetTime() - rec.time <= KILLER_WINDOW end

-- Save what the addon saw around a death (last 5 deaths) so it can be turned into a test.
local function LogDeath(itype, a, t, name, source)
    local now = GetTime()
    local function ago(list)
        local out = {}
        for _, r in ipairs(list) do
            local c = {}
            for k, v in pairs(r) do c[k] = v end
            c.time, c.secondsBeforeDeath = nil, math.floor((now - r.time) * 10) / 10
            out[#out + 1] = c
        end
        return out
    end
    db.deathLog = db.deathLog or {}
    table.insert(db.deathLog, {
        when = date("%Y-%m-%d %H:%M:%S"), zone = Zone(), instance = itype,
        combatLog = combatLogOK, seen = cleuStats.seen, toMe = cleuStats.toMe, hidden = cleuStats.secret,
        hits = ago(recentHits), targeters = ago(recentTargeters),
        fromCombatLog = a and a.name, fromTargeting = t and t.name,
        killer = name or "none", source = source or "none",
    })
    while #db.deathLog > 5 do table.remove(db.deathLog, 1) end
end

local function OnPlayerDead()
    pcall(ScanTargeters)
    local a, t = lastAttacker, lastTargeter
    lastAttacker, lastTargeter = nil, nil
    local _, itype = IsInInstance()
    local name, realm, source
    if Fresh(a) then
        name, realm, source = a.name, a.realm, "combat log"
    elseif Fresh(t) then
        name, realm, source = t.name, t.realm, "targeting"
    end
    if db.settings.deathDebug then
        pcall(LogDeath, itype, a, t, name, source)
        Print(("Death debug: killer %s (via %s). Combat log hits seen %d, enemies targeting you %d."):format(
            name or "unknown", source or "nothing", #recentHits, #recentTargeters))
    end
    wipe(recentHits); wipe(recentTargeters)
    if not db.settings.killPrompt then return end
    if itype == "pvp" or itype == "arena" then return end
    if not name then
        return
    end
    name, realm = ProperName(name), NormRealm(realm)
    local e = db.entries[MakeKey(name, realm)]
    if e and not e.removed and KindOf(e) == "kos" then
        Print(("Killed by %s|r — already on the KoS list."):format(KIND_COLOR.kos .. DisplayName(e)))
        return
    end
    ns.PromptKiller(name, realm, Clean("Killed me in " .. Zone(), 100))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
KoS:RegisterEvent("ADDON_LOADED")
KoS:RegisterEvent("PLAYER_LOGIN")

KoS:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        if ... ~= ADDON then return end
        GuildKoSDB = GuildKoSDB or {}
        db = GuildKoSDB
        db.entries = db.entries or {}
        db.settings = db.settings or {}
        for k, v in pairs(DEFAULTS) do
            if db.settings[k] == nil then db.settings[k] = v end
        end
        ns.db = db
        self:UnregisterEvent("ADDON_LOADED")

    elseif event == "PLAYER_LOGIN" then
        myName = UnitName("player")
        -- Forever can report an empty realm name; every guildmate must agree on
        -- the same non-empty value or synced entries get dropped.
        myRealm = StripRealm(GetNormalizedRealmName and GetNormalizedRealmName() or "")
        if myRealm == "" then myRealm = StripRealm(GetRealmName() or "") end
        if myRealm == "" then myRealm = "Forever" end
        myFull = myName .. "-" .. myRealm
        C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
        FixDoubledNames()

        self:RegisterEvent("NAME_PLATE_UNIT_ADDED")
        self:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
        self:RegisterEvent("PLAYER_TARGET_CHANGED")
        self:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
        self:RegisterEvent("CHAT_MSG_ADDON")
        self:RegisterEvent("PLAYER_ENTERING_WORLD")
        self:RegisterEvent("PARTY_INVITE_REQUEST")
        self:RegisterEvent("GROUP_ROSTER_UPDATE")
        self:RegisterEvent("CHAT_MSG_WHISPER")
        self:RegisterEvent("PLAYER_DEAD")
        myGUID = UnitGUID("player")
        combatLogOK = CombatLogGetCurrentEventInfo ~= nil
            and pcall(self.RegisterEvent, self, "COMBAT_LOG_EVENT_UNFILTERED")
        if self.RegisterUnitEvent then pcall(self.RegisterUnitEvent, self, "UNIT_HEALTH", "player") end

        ns.InitUI()
        pcall(HookTooltips)
        HookWhispers()
        CheckGroup()
        C_Timer.NewTicker(1, function()
            if SafeBool(UnitAffectingCombat, "player") then pcall(ScanTargeters) end
            FlushDuePending()
            if Expire() then ns.Refresh() else ns.RefreshTimes() end
        end)

        -- Ask guildmates for their list, and offer ours unless they already cover it.
        C_Timer.After(10, function()
            if IsInGuild() then
                SendRaw("H", "1")
                ScheduleAll(25, 15)
            end
        end)

    elseif event == "NAME_PLATE_UNIT_ADDED" then
        local unit = ...
        SetPlateIcon(unit, false)
        self:CheckUnit(unit, true)

    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        local unit = ...
        SetPlateIcon(unit, false)
        local key = plateKey[unit]
        plateKey[unit] = nil
        local rec = key and ns.nearby[key]
        if rec then
            rec.plates[unit] = nil
            rec.lastSeen = GetTime()
            ns.Refresh()
        end

    elseif event == "PARTY_INVITE_REQUEST" then
        local inviter = ...
        local e = LookupName(inviter, "avoid")
        if e then AvoidWarn(e, "is inviting you to a group") end

    elseif event == "CHAT_MSG_WHISPER" then
        local _, author = ...
        pcall(OnWhisper, author)

    elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
        pcall(OnCombatLog)

    elseif event == "UNIT_HEALTH" then
        if GetTime() - lastTargeterScan > 0.25 then
            lastTargeterScan = GetTime()
            pcall(ScanTargeters)
        end

    elseif event == "PLAYER_DEAD" then
        local ok, err = pcall(OnPlayerDead)
        if not ok then Print("Couldn't work out who killed you: " .. tostring(err)) end

    elseif event == "GROUP_ROSTER_UPDATE" then
        CheckGroup()

    elseif event == "PLAYER_TARGET_CHANGED" then
        self:CheckUnit("target")

    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        self:CheckUnit("mouseover")

    elseif event == "PLAYER_ENTERING_WORLD" then
        wipe(plateKey)
        wipe(ns.nearby)
        ns.Refresh()

    elseif event == "CHAT_MSG_ADDON" then
        local prefix, text, channel, sender = ...
        if prefix == PREFIX and channel == "GUILD" and not IsSecret(text) and not IsSecret(sender) then
            OnAddonMessage(text, sender)
        end
    end
end)

---------------------------------------------------------------------------
-- Right-click menus: "Add to KoS" / "Add to Avoid list"
---------------------------------------------------------------------------
function ns.HookMenus()
    if not Menu or not Menu.ModifyMenu then return end
    local function addButtons(kinds)
        return function(owner, root, ctx)
            if not ctx or not ctx.name then return end
            local name, realm = ctx.name, ctx.server
            if IsSecret(name) or IsSecret(realm) then return end
            name = ProperName(name)
            realm = CleanRealm(name, realm)
            if name == ProperName(myName or "") then return end
            local key = MakeKey(name, realm)
            local e = db.entries[key]
            root:CreateDivider()
            if e and not e.removed then
                local kind = KindOf(e)
                root:CreateButton(KIND_COLOR[kind] .. "Remove from " .. KIND_LABEL[kind] .. "|r",
                    function() KoS:Remove(key) end)
            else
                for _, kind in ipairs(kinds) do
                    root:CreateButton(KIND_COLOR[kind] .. "Add to " .. KIND_LABEL[kind] .. "|r", function()
                        ns.PromptReason(name, NormRealm(realm), kind)
                    end)
                end
            end
        end
    end
    pcall(Menu.ModifyMenu, "MENU_UNIT_ENEMY_PLAYER", addButtons({ "kos" }))
    local both = addButtons({ "avoid", "kos" })
    for _, tag in ipairs({ "MENU_UNIT_PLAYER", "MENU_UNIT_TARGET", "MENU_UNIT_PARTY",
                           "MENU_UNIT_RAID_PLAYER", "MENU_UNIT_FRIEND" }) do
        pcall(Menu.ModifyMenu, tag, both)
    end
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local HELP = {
    "/kos — open the list",
    "/kos <reason> — add your enemy target",
    "/kos First Last <reason> — add by name",
    "/avoid <reason> — add your target to the Avoid list (don't group with)",
    "/avoid First Last <reason> — add to the Avoid list by name",
    "(a name starting with a command word, e.g. Sync: /kos add Sync Smith ...)",
    "/kos remove First Last — removes from whichever list they're on",
    "/kos debug — show how the game reports your target's name",
    "/kos sync — re-sync the full list with online guildmates",
    "/kos lock | unlock — lock/move the alert box",
    "/kos test — show a fake alert",
    "/kos lfgcheck — check the Group Finder tags are hooked in",
    "/kos deathdebug — turn death debugging on/off (saves and summarizes each death)",
    "/kos deathdebug show — show what the killer prompt can see",
}

local COMMANDS = {
    list = true, show = true, add = true, remove = true, del = true, rm = true,
    sync = true, lock = true, unlock = true, test = true, debug = true, help = true,
    lfgcheck = true, deathdebug = true,
}

local function HandleSlash(msg, kind)
    msg = msg or ""
    msg = msg:gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, rest = msg:match("^(%S*)%s*(.-)$")
    cmd = (cmd or ""):lower()
    -- Anything that isn't a command is an add:  /kos First Last reason
    if cmd ~= "" and not COMMANDS[cmd] then cmd, rest = "add", msg end

    if cmd == "" or cmd == "list" or cmd == "show" then
        ns.ToggleList(kind)

    elseif cmd == "add" then
        -- With a suitable target, everything after the command is the reason
        -- (if you also typed their name first, it's stripped off).
        -- KoS: an enemy player.  Avoid: any other player.
        local useTarget = false
        if UnitExists("target") and not UnitIsUnit("target", "player") then
            local okP, isPlayer = pcall(UnitIsPlayer, "target")
            local okF, isFriend = pcall(UnitIsFriend, "player", "target")
            if okP and not IsSecret(isPlayer) and isPlayer then
                if kind == "avoid" then
                    useTarget = true
                else
                    useTarget = okF and not IsSecret(isFriend) and not isFriend
                end
            end
        end

        if useTarget then
            local n, r = UnitBestName("target")
            if not n then Print("Can't read that name right now.") return end
            -- strip their name off the front if you typed it anyway
            local reason = rest:gsub('"', "")
            local lr, ln = reason:lower(), ProperName(n):lower()
            if lr:sub(1, #ln) == ln and (#lr == #ln or lr:sub(#ln + 1, #ln + 1) == " ") then
                reason = reason:sub(#ln + 1)
            end
            KoS:Add(ProperName(n), NormRealm(r), reason, kind)
        elseif rest ~= "" then
            local name, realm, reason = TakeName(rest)
            if name and not name:find(" ") then
                Print(("Forever names have two parts — use: /%s First Last reason"):format(kind))
                return
            end
            KoS:Add(name, realm, reason, kind)
        elseif kind == "avoid" then
            Print("Target a player, or type a name: /avoid First Last reason")
        else
            Print("Target an enemy player, or type a name: /kos First Last reason")
        end

    elseif cmd == "remove" or cmd == "del" or cmd == "rm" then
        local key = KoS:Find(rest)
        if not key then Print("Not on the list (or more than one match): " .. rest) return end
        KoS:Remove(key)

    elseif cmd == "debug" then
        if not UnitExists("target") then Print("Target a player first.") return end
        local function show(label, fn, ...)
            if not fn then Print(label .. ": (not available)") return end
            local ok, a, b = pcall(fn, ...)
            local function q(v) return type(v) == "string" and ('"' .. v .. '"') or tostring(v) end
            Print(("%s: name=%s realm=%s"):format(label, ok and q(a) or "error", ok and q(b) or ""))
        end
        show("UnitName", UnitName, "target")
        show("GetUnitName", GetUnitName, "target", true)
        show("UnitFullName", UnitFullName, "target")
        local n, r = UnitBestName("target")
        Print(('Addon uses: name="%s" realm="%s"'):format(tostring(n), tostring(NormRealm(r))))

    elseif cmd == "deathdebug" and rest:lower() ~= "show" then
        local arg = rest:lower()
        if arg == "on" then db.settings.deathDebug = true
        elseif arg == "off" then db.settings.deathDebug = false
        else db.settings.deathDebug = not db.settings.deathDebug end
        Print("Death debug " .. (db.settings.deathDebug
            and "on: deaths are saved and summarized in chat. /kos deathdebug show for details."
            or "off."))

    elseif cmd == "deathdebug" then
        local function ago(rec)
            if not rec then return "none" end
            return ("%s (%ds ago)"):format(DisplayName({ name = rec.name, realm = NormRealm(rec.realm) }),
                math.floor(GetTime() - rec.time))
        end
        Print(("Killer prompt: %s"):format(db.settings.killPrompt and "on" or "off"))
        Print(("Combat log: %s; events seen %d, aimed at you %d, hidden %d"):format(
            combatLogOK and "registered" or "NOT available", cleuStats.seen, cleuStats.toMe, cleuStats.secret))
        Print("Last enemy player hitting you (combat log): " .. ago(lastAttacker))
        Print("Last enemy player targeting you: " .. ago(lastTargeter))
        local d = db.deathLog and db.deathLog[#db.deathLog]
        if d then
            Print(("Last saved death (%s, %s): killer %s via %s; combat log hits %d, hidden %d, targeters %d"):format(
                d.when, d.zone, d.killer, d.source, #d.hits, d.hidden or 0, #d.targeters))
        else
            Print("No deaths saved yet.")
        end

    elseif cmd == "lfgcheck" then
        if ns.LFGStatus then ns.LFGStatus() end

    elseif cmd == "sync" then
        if not IsInGuild() then Print("You're not in a guild.") return end
        SendRaw("H", "1")
        ScheduleAll(3, 10)
        Print("Sync requested.")

    elseif cmd == "lock" or cmd == "unlock" then
        db.settings.locked = (cmd == "lock")
        ns.Refresh()
        Print("Alert box " .. (db.settings.locked and "locked." or "unlocked — drag it where you want it."))

    elseif cmd == "test" then
        local fake = { name = "Testdummy", realm = myRealm, reason = "ganked the flight master", by = myName, t = 0 }
        local rec = { entry = fake, level = 70, class = "Rogue", classFile = "ROGUE", lastSeen = GetTime(), plates = {}, test = true }
        ns.nearby["__test"] = rec
        Alert("__test", rec)
        ns.Refresh()

    else
        for _, line in ipairs(HELP) do Print(line) end
    end
end

SLASH_GUILDKOS1 = "/kos"
SlashCmdList.GUILDKOS = function(msg) HandleSlash(msg, "kos") end
SLASH_GUILDKOSAVOID1 = "/avoid"
SlashCmdList.GUILDKOSAVOID = function(msg) HandleSlash(msg, "avoid") end
