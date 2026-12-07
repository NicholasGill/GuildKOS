-- Guild KoS: Group Finder integration.
--
-- Forever's "Looking For Group" window is its own UI, not the modern Group Finder,
-- so instead of hooking Blizzard functions by name this finds the window on screen,
-- reads the names it shows, and tags rows whose name is on a list. The tooltip
-- (leader + members) gets a line for anyone listed, and a group whose tooltip showed
-- a listed member keeps its tag afterwards. Everything is wrapped in pcall: if
-- something goes wrong it reports once and switches itself off until /reload.

local ADDON, ns = ...
local KoS = ns.KoS

local function IsSecret(v) return ns.IsSecret(v) end

-- Blizzard marks some frames "forbidden": reading their state from addon code
-- throws "calling ... on bad self". Check that BEFORE calling anything on a frame.
local function Forbidden(f)
    if type(f) ~= "table" and type(f) ~= "userdata" then return true end
    if not f.IsForbidden then return false end
    local ok, forb = pcall(f.IsForbidden, f)
    if not ok then return true end
    return forb and true or false
end
-- IsShown/IsVisible/GetHeight can return secret values on newer clients;
-- testing or comparing one throws, so treat secret as "no".
local function SafeShown(f)
    if Forbidden(f) then return false end
    local ok, shown = pcall(f.IsShown, f)
    if not ok or IsSecret(shown) then return false end
    return shown and true or false
end
local function SafeVisible(f)
    if Forbidden(f) then return false end
    local ok, vis = pcall(f.IsVisible, f)
    if not ok or IsSecret(vis) then return false end
    return vis and true or false
end
local function SafeHeight(f)
    local ok, h = pcall(f.GetHeight, f)
    if not ok or IsSecret(h) or type(h) ~= "number" then return 0 end
    return h
end

local TAG_TEXT = { kos = "|cffff4040[KoS]|r", avoid = "|cffffa040[AVOID]|r" }
local TINT     = { kos = { 1, 0.15, 0.15 }, avoid = { 1, 0.55, 0.1 } }
local TITLES   = { ["looking for group"] = true, ["group finder"] = true }

local root                 -- the LFG window, once found
local lastFind = 0
local tagged = {}          -- row frame -> true
local memberHit = {}       -- lowercase leader name -> { entry, time } (from tooltips)
local disabled = false
local stats = { scans = 0, names = 0, rows = 0 }

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function Strip(text)
    if type(text) ~= "string" or IsSecret(text) then return end
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
               :gsub("|T.-|t", ""):gsub("|A.-|a", "")
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    return text
end

-- lowercase full name -> entry, for everyone active on either list
local function NameMap()
    local map = {}
    for _, e in pairs(ns.db.entries) do
        if not e.removed then map[e.name:lower()] = e end
    end
    return map
end

local function Better(a, b)
    if not a then return b end
    if not b then return a end
    if ns.KindOf(b) == "avoid" and ns.KindOf(a) ~= "avoid" then return b end
    return a
end

local function Fail(where, err)
    disabled = true
    ns.Print(("Group Finder tags hit an error in %s and are off until /reload: %s"):format(where, tostring(err)))
end

---------------------------------------------------------------------------
-- Tagging a row
---------------------------------------------------------------------------
local function SetTag(row, nameFS, e)
    local tag, tint = row.GuildKoSTag, row.GuildKoSTint
    if not e then
        if tag then tag:Hide(); tint:Hide() end
        tagged[row] = nil
        return
    end
    if not tag then
        tag = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        tint = row:CreateTexture(nil, "BACKGROUND", nil, 7)
        tint:SetPoint("TOPLEFT", 2, -2)
        tint:SetPoint("BOTTOMRIGHT", -2, 2)
        row.GuildKoSTag, row.GuildKoSTint = tag, tint
    end
    local kind = ns.KindOf(e)
    tag:SetText(TAG_TEXT[kind])
    tag:ClearAllPoints()
    local w = 0
    pcall(function() w = math.min(nameFS:GetStringWidth() or 0, nameFS:GetWidth() or 9999) end)
    tag:SetPoint("LEFT", nameFS, "LEFT", w + 6, 0)
    local c = TINT[kind]
    tint:SetColorTexture(c[1], c[2], c[3], 0.22)
    tag:Show(); tint:Show()
    tagged[row] = true
end

---------------------------------------------------------------------------
-- Finding the window
---------------------------------------------------------------------------
local function HasTitle(frame, depth)
    if Forbidden(frame) then return false end
    for _, r in ipairs({ frame:GetRegions() }) do
        if not Forbidden(r) and r.GetText then
            local t = Strip(r:GetText())
            if t and TITLES[t:lower()] then return true end
        end
    end
    if depth > 0 then
        for _, c in ipairs({ frame:GetChildren() }) do
            if HasTitle(c, depth - 1) then return true end
        end
    end
    return false
end

local function FindRoot()
    local localized = LOOKING_FOR_GROUP and LOOKING_FOR_GROUP:lower()
    if localized then TITLES[localized] = true end
    for _, f in ipairs({ UIParent:GetChildren() }) do
        if SafeShown(f) and SafeHeight(f) > 200 and HasTitle(f, 3) then
            return f
        end
    end
end

---------------------------------------------------------------------------
-- Scanning the window
---------------------------------------------------------------------------
local function Walk(frame, depth, map, seen)
    if depth > 10 or Forbidden(frame) or not SafeVisible(frame) then return end
    for _, r in ipairs({ frame:GetRegions() }) do
        if not Forbidden(r) and r.GetText and SafeVisible(r) then
            local t = Strip(r:GetText())
            if t and t:find(" ") and #t <= 40 then
                stats.names = stats.names + 1
                local lt = t:lower()
                local e = map[lt]
                local hit = memberHit[lt]
                if hit and GetTime() - hit.time < 900 then e = Better(e, hit.entry) end
                local row = r:GetParent()
                if e and row ~= root then
                    local cur = seen[row]
                    if not cur or Better(cur.e, e) == e then seen[row] = { e = e, fs = r } end
                end
            end
        end
    end
    for _, c in ipairs({ frame:GetChildren() }) do
        Walk(c, depth + 1, map, seen)
    end
end

local function Scan()
    if disabled then return end
    if not root or Forbidden(root) or not SafeShown(root) then
        if root and not Forbidden(root) and not SafeShown(root) then return end   -- known window, just closed
        if GetTime() - lastFind < 3 then return end
        lastFind = GetTime()
        root = FindRoot()
        if not root then return end
    end
    stats.scans, stats.names = stats.scans + 1, 0
    local seen = {}
    Walk(root, 0, NameMap(), seen)
    for row in pairs(tagged) do
        if not seen[row] then SetTag(row, nil, nil) end
    end
    stats.rows = 0
    for row, v in pairs(seen) do
        SetTag(row, v.fs, v.e)
        stats.rows = stats.rows + 1
    end
end

---------------------------------------------------------------------------
-- Tooltip: leader + members
---------------------------------------------------------------------------
local function OnTooltipShow(tt)
    if disabled or tt.GuildKoSBusy then return end
    -- Only touch tooltips belonging to the LFG window; reading and editing every
    -- GameTooltip spreads taint into Blizzard's own tooltip code.
    if not root or not SafeShown(root) then return end
    local okO, owner = pcall(tt.GetOwner, tt)
    if not okO or IsSecret(owner) or not owner then return end
    local p, depth = owner, 0
    while p and p ~= root and depth < 12 do
        if Forbidden(p) then return end
        p, depth = p:GetParent(), depth + 1
    end
    if p ~= root then return end
    local okU, _, unit = pcall(tt.GetUnit, tt)
    if okU and (IsSecret(unit) or unit) then return end   -- unit tooltips are handled in Core
    local okN, numLines = pcall(tt.NumLines, tt)
    if not okN or IsSecret(numLines) or type(numLines) ~= "number" then return end
    local map, found, leader = NameMap(), {}, nil
    for i = 1, math.min(numLines, 30) do
        local fs = _G[tt:GetName() .. "TextLeft" .. i]
        local t = fs and Strip(fs:GetText())
        if t and t:find(" ") then
            leader = leader or t:lower()
            local e = map[t:lower()]
            if e then found[#found + 1] = e end
        end
    end
    if #found == 0 then return end
    -- remember it so the row stays tagged even when the listed person isn't the leader
    if leader then
        local best
        for _, e in ipairs(found) do best = Better(best, e) end
        memberHit[leader] = { entry = best, time = GetTime() }
    end
    tt.GuildKoSBusy = true
    tt:AddLine(" ")
    for _, e in ipairs(found) do
        local kind = ns.KindOf(e)
        local c = TINT[kind]
        tt:AddLine(("%s %s%s"):format(TAG_TEXT[kind], ns.DisplayName(e),
            e.reason ~= "" and (": " .. e.reason) or ""), c[1], math.min(1, c[2] + 0.3), math.min(1, c[3] + 0.3), true)
    end
    tt:Show()
    tt.GuildKoSBusy = nil
end

---------------------------------------------------------------------------
-- Applicants to your own listing (only if Forever exposes the modern API)
---------------------------------------------------------------------------
local warnedApplicant = {}
local function CheckApplicants()
    if not C_LFGList or not C_LFGList.GetApplicants or not C_LFGList.GetApplicantMemberInfo then return end
    local ok, ids = pcall(C_LFGList.GetApplicants)
    if not ok or type(ids) ~= "table" then return end
    local map = NameMap()
    for _, id in ipairs(ids) do
        if not IsSecret(id) then
            for i = 1, 5 do
                local okN, name = pcall(C_LFGList.GetApplicantMemberInfo, id, i)
                if not okN or type(name) ~= "string" or IsSecret(name) then break end
                local e = map[(Strip(name) or ""):lower()]
                local key = tostring(id) .. ":" .. name
                if e and not warnedApplicant[key] then
                    warnedApplicant[key] = true
                    ns.AvoidWarn(e, "applied to your group")
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Wiring
---------------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("LFG_LIST_APPLICANT_LIST_UPDATED")
f:RegisterEvent("LFG_LIST_APPLICANT_UPDATED")
f:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        GameTooltip:HookScript("OnShow", function(tt)
            local ok, err = pcall(OnTooltipShow, tt)
            if not ok then Fail("tooltip", err) end
        end)
        C_Timer.NewTicker(0.5, function()
            local ok, err = pcall(Scan)
            if not ok then Fail("scan", err) end
        end)
    else
        pcall(CheckApplicants)
    end
end)

-- /kos lfgcheck, with the Looking For Group window open
function ns.LFGStatus()
    if disabled then ns.Print("Group Finder tags are switched off after an error. /reload to retry.") return end
    if not root then lastFind = 0; pcall(Scan) end
    if not root then
        ns.Print("Couldn't find the Looking For Group window. Open it and run /kos lfgcheck again.")
        return
    end
    ns.Print(("Window found: %s. Last scan read %d names, tagged %d rows."):format(
        root:GetName() or "(unnamed frame)", stats.names, stats.rows))
end
