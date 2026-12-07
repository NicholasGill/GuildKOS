-- Guild KoS: alert box and list manager.

local ADDON, ns = ...
local KoS = ns.KoS
local SKULL = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:14:14|t "
local CROSS = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_7:14:14|t "

local alert, list

local function Ago(sec)
    sec = math.floor(sec)
    if sec < 60 then return sec .. "s" end
    return math.floor(sec / 60) .. "m"
end

local function ClassName(e, classFile)
    local c = classFile and RAID_CLASS_COLORS[classFile]
    local n = ns.DisplayName(e)
    return c and c:WrapTextInColorCode(n) or ("|cffff5555" .. n .. "|r")
end

local function SetCheckLabel(cb, text)
    local fs = cb.Text or cb.text
    if not fs then
        fs = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        fs:SetPoint("LEFT", cb, "RIGHT", 0, 1)
    end
    fs:SetText(text)
end

---------------------------------------------------------------------------
-- Alert box
---------------------------------------------------------------------------
local MAX_ROWS = 10

local function BuildAlert()
    alert = CreateFrame("Frame", "GuildKoSAlertFrame", UIParent, "BackdropTemplate")
    alert:SetSize(260, 40)
    alert:SetFrameStrata("MEDIUM")
    alert:SetClampedToScreen(true)
    alert:SetMovable(true)
    alert:EnableMouse(true)
    alert:RegisterForDrag("LeftButton")
    alert:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    alert:SetBackdropColor(0.15, 0, 0, 0.85)
    alert:SetBackdropBorderColor(0.9, 0.15, 0.15, 1)

    local pos = ns.db.alertPos
    if pos then
        alert:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        alert:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end

    alert:SetScript("OnDragStart", function(self)
        if not ns.db.settings.locked then self:StartMoving() end
    end)
    alert:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        ns.db.alertPos = { p, rp, x, y }
    end)
    alert:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then ns.ToggleList() end
    end)

    alert.title = alert:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    alert.title:SetPoint("TOPLEFT", 8, -7)
    alert.title:SetText(SKULL .. "|cffff4040Kill on Sight|r")

    alert.rows = {}
    for i = 1, MAX_ROWS do
        local fs = alert:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 10, -10 - i * 15)
        fs:SetPoint("RIGHT", -8, 0)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        alert.rows[i] = fs
    end
end

function ns.Refresh()
    if not alert then return end
    local now = GetTime()
    local lines = {}

    local nearby = {}
    for key, rec in pairs(ns.nearby) do nearby[#nearby + 1] = rec end
    table.sort(nearby, function(a, b) return a.lastSeen > b.lastSeen end)
    for _, rec in ipairs(nearby) do
        local here = next(rec.plates) ~= nil or now - rec.lastSeen < 3
        local status = here and "|cffff2020NEARBY|r" or ("|cffaaaaaaseen " .. Ago(now - rec.lastSeen) .. " ago|r")
        local lvl = rec.level and rec.level > 0 and (" |cffcccccc" .. rec.level .. "|r") or ""
        local reason = rec.entry.reason ~= "" and (" |cff999999— " .. rec.entry.reason .. "|r") or ""
        lines[#lines + 1] = ClassName(rec.entry, rec.classFile) .. lvl .. "  " .. status .. reason
    end

    if ns.db.settings.showReports then
        local reps = {}
        for key, r in pairs(ns.reports) do
            if not ns.nearby[key] then reps[#reps + 1] = r end
        end
        table.sort(reps, function(a, b) return a.time > b.time end)
        for _, r in ipairs(reps) do
            lines[#lines + 1] = ClassName(r.entry, r.classFile) .. " |cffffd100" .. r.zone ..
                "|r |cffaaaaaa(" .. r.by .. ", " .. Ago(now - r.time) .. ")|r"
        end
    end

    local unlocked = not ns.db.settings.locked
    if #lines == 0 and unlocked then
        lines[1] = "|cff888888Drag to move. /kos lock when done.|r"
    end

    for i = 1, MAX_ROWS do
        local fs = alert.rows[i]
        if lines[i] then fs:SetText(lines[i]); fs:Show() else fs:Hide() end
    end
    local shown = math.min(#lines, MAX_ROWS)
    alert:SetHeight(28 + shown * 15)
    alert:SetShown(#lines > 0)

    if list and list:IsShown() then ns.RefreshList() end
end

function ns.RefreshTimes()
    if alert and alert:IsShown() then ns.Refresh() end
end

---------------------------------------------------------------------------
-- Reason prompt (used by right-click menu)
---------------------------------------------------------------------------
local function PopupEditBox(popup)
    return (popup.GetEditBox and popup:GetEditBox()) or popup.editBox or popup.EditBox
end

StaticPopupDialogs["GUILDKOS_REASON"] = {
    text = "Add %s to the %s.\nReason (optional):",
    button1 = ACCEPT,
    button2 = CANCEL,
    hasEditBox = true,
    maxLetters = 100,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = function(self, data)
        KoS:Add(data.name, data.realm, PopupEditBox(self):GetText(), data.kind)
    end,
    EditBoxOnEnterPressed = function(self, data)
        local popup = self:GetParent()
        KoS:Add(data.name, data.realm, self:GetText(), data.kind)
        popup:Hide()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
}

StaticPopupDialogs["GUILDKOS_EDIT_REASON"] = {
    text = "Reason for %s:",
    button1 = SAVE or "Save",
    button2 = CANCEL,
    hasEditBox = true,
    maxLetters = 100,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self, data)
        data = data or self.data or {}
        local eb = PopupEditBox(self)
        eb:SetText(data.reason or "")
        eb:HighlightText()
    end,
    OnAccept = function(self, data)
        data = data or self.data or {}
        KoS:SetReason(data.key, PopupEditBox(self):GetText())
    end,
    EditBoxOnEnterPressed = function(self, data)
        KoS:SetReason(data.key, self:GetText())
        self:GetParent():Hide()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
}

StaticPopupDialogs["GUILDKOS_KILLED"] = {
    text = "You were killed by %s.\nAdd this person to the KoS list?\nReason (optional):",
    button1 = ADD or "Add",
    button2 = NO or "No",
    hasEditBox = true,
    maxLetters = 100,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self, data)
        data = data or self.data or {}
        local eb = PopupEditBox(self)
        eb:SetText(data.reason or "")
        eb:HighlightText()
    end,
    OnAccept = function(self, data)
        data = data or self.data or {}
        KoS:Add(data.name, data.realm, PopupEditBox(self):GetText(), "kos")
    end,
    EditBoxOnEnterPressed = function(self, data)
        data = data or self:GetParent().data or {}
        KoS:Add(data.name, data.realm, self:GetText(), "kos")
        self:GetParent():Hide()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
}

function ns.PromptKiller(name, realm, reason)
    StaticPopup_Show("GUILDKOS_KILLED", "|cffff5555" .. ns.DisplayName({ name = name, realm = realm }) .. "|r",
        nil, { name = name, realm = realm, reason = reason })
end

function ns.EditReason(key)
    local e = ns.db.entries[key]
    if not e or e.removed then return end
    StaticPopup_Show("GUILDKOS_EDIT_REASON", ns.DisplayName(e), nil, { key = key, reason = e.reason })
end

function ns.PromptReason(name, realm, kind)
    kind = kind or "kos"
    StaticPopup_Show("GUILDKOS_REASON", name, ns.KIND_LABEL[kind], { name = name, realm = realm, kind = kind })
end

---------------------------------------------------------------------------
-- List manager
---------------------------------------------------------------------------
local ROW_H = 34
local rows = {}

local function BuildList()
    list = CreateFrame("Frame", "GuildKoSListFrame", UIParent, "BasicFrameTemplateWithInset")
    list:SetSize(380, 530)
    list:SetPoint("CENTER")
    list:SetFrameStrata("DIALOG")
    list:SetMovable(true)
    list:EnableMouse(true)
    list:RegisterForDrag("LeftButton")
    list:SetScript("OnDragStart", list.StartMoving)
    list:SetScript("OnDragStop", list.StopMovingOrSizing)
    list:Hide()
    tinsert(UISpecialFrames, "GuildKoSListFrame")

    list.header = list:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    list.header:SetPoint("TOP", 0, -5)
    list.kind = "kos"

    -- Tabs: Kill on Sight | Avoid
    list.tabs = {}
    for i, t in ipairs({ { "kos", "Kill on Sight" }, { "avoid", "Avoid (don't group)" } }) do
        local b = CreateFrame("Button", nil, list, "UIPanelButtonTemplate")
        b:SetSize(165, 22)
        b:SetPoint("TOPLEFT", 16 + (i - 1) * 175, -30)
        b:SetText(t[2])
        b:SetScript("OnClick", function() list.kind = t[1]; ns.RefreshList() end)
        b.kind = t[1]
        list.tabs[i] = b
    end

    -- Name row
    local nameLabel = list:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    nameLabel:SetPoint("TOPLEFT", 16, -64)
    nameLabel:SetText("Name")
    local nameBox = CreateFrame("EditBox", nil, list, "InputBoxTemplate")
    nameBox:SetSize(150, 20)
    nameBox:SetPoint("LEFT", nameLabel, "LEFT", 52, 0)
    nameBox:SetAutoFocus(false)
    nameBox:SetMaxLetters(60)

    local fromTarget = CreateFrame("Button", nil, list, "UIPanelButtonTemplate")
    fromTarget:SetSize(90, 22)
    fromTarget:SetPoint("LEFT", nameBox, "RIGHT", 8, 0)
    fromTarget:SetText("Use target")
    fromTarget:SetScript("OnClick", function()
        if not UnitExists("target") or not UnitIsPlayer("target") then
            ns.Print("Target a player first.")
            return
        end
        local n, r = ns.UnitBestName("target")
        if not n then return end
        nameBox:SetText(r and r ~= "" and (n .. "-" .. r) or n)
    end)

    -- Reason row
    local reasonLabel = list:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    reasonLabel:SetPoint("TOPLEFT", 16, -90)
    reasonLabel:SetText("Reason")
    local reasonBox = CreateFrame("EditBox", nil, list, "InputBoxTemplate")
    reasonBox:SetSize(220, 20)
    reasonBox:SetPoint("LEFT", reasonLabel, "LEFT", 52, 0)
    reasonBox:SetAutoFocus(false)
    reasonBox:SetMaxLetters(100)

    local addBtn = CreateFrame("Button", nil, list, "UIPanelButtonTemplate")
    addBtn:SetSize(70, 22)
    addBtn:SetPoint("LEFT", reasonBox, "RIGHT", 8, 0)
    addBtn:SetText("Add")
    local function doAdd()
        local name, realm = ns.ParseNameInput(nameBox:GetText())
        if not name then ns.Print("Enter a name.") return end
        KoS:Add(name, realm, reasonBox:GetText(), list.kind)
        nameBox:SetText(""); reasonBox:SetText("")
        nameBox:ClearFocus(); reasonBox:ClearFocus()
    end
    addBtn:SetScript("OnClick", doAdd)
    nameBox:SetScript("OnEnterPressed", function() reasonBox:SetFocus() end)
    reasonBox:SetScript("OnEnterPressed", doAdd)
    nameBox:SetScript("OnTabPressed", function() reasonBox:SetFocus() end)
    reasonBox:SetScript("OnTabPressed", function() nameBox:SetFocus() end)

    -- Scrolling list
    local scroll = CreateFrame("ScrollFrame", nil, list, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -118)
    scroll:SetPoint("BOTTOMRIGHT", -32, 100)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(330, 1)
    scroll:SetScrollChild(content)
    list.content = content

    list.empty = content:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    list.empty:SetPoint("TOP", 0, -20)
    list.empty:SetText("Nobody on the list yet.")

    -- Settings
    local opts = {
        { "sound",        "Sound" },
        { "raidWarning",  "Center-screen warning" },
        { "plateIcon",    "Skull on nameplates" },
        { "shareSpotted", "Share my sightings" },
        { "showReports",  "Show guild sightings" },
        { "locked",       "Lock alert box" },
        { "avoidWarn",    "Warn about Avoid players" },
        { "killPrompt",   "Ask to add my killer" },
    }
    for i, o in ipairs(opts) do
        local cb = CreateFrame("CheckButton", nil, list, "UICheckButtonTemplate")
        cb:SetSize(22, 22)
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        cb:SetPoint("BOTTOMLEFT", 14 + col * 175, 74 - row * 22)
        SetCheckLabel(cb, o[2])
        cb:SetScript("OnShow", function(self) self:SetChecked(ns.db.settings[o[1]]) end)
        cb:SetScript("OnClick", function(self)
            ns.db.settings[o[1]] = self:GetChecked() and true or false
            if o[1] == "plateIcon" then KoS:ScanAll() end
            ns.Refresh()
        end)
    end
end

local function GetRow(i)
    if rows[i] then return rows[i] end
    local r = CreateFrame("Button", nil, list.content)
    r:SetSize(330, ROW_H)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    r:SetScript("OnClick", function(self) if self.key then ns.EditReason(self.key) end end)
    r:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Click to edit the reason")
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)

    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0)

    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.name:SetPoint("TOPLEFT", 6, -3)
    r.name:SetPoint("RIGHT", -34, 0)
    r.name:SetJustifyH("LEFT")

    r.info = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    r.info:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
    r.info:SetPoint("RIGHT", -34, 0)
    r.info:SetJustifyH("LEFT")
    r.info:SetWordWrap(false)

    r.del = CreateFrame("Button", nil, r, "UIPanelButtonTemplate")
    r.del:SetSize(26, 20)
    r.del:SetPoint("RIGHT", -4, 0)
    r.del:SetText("X")
    r.del:SetScript("OnClick", function(self) if self.key then KoS:Remove(self.key) end end)

    rows[i] = r
    return r
end

function ns.RefreshList()
    local kind = list.kind
    local entries = KoS:ActiveEntries(kind)
    for _, b in ipairs(list.tabs) do
        if b.kind == kind then b:LockHighlight() else b:UnlockHighlight() end
    end
    list.header:SetText(("Guild %s — %d player%s"):format(kind == "avoid" and "Avoid list" or "KoS",
        #entries, #entries == 1 and "" or "s"))
    list.empty:SetText(kind == "avoid" and "Nobody on the Avoid list yet." or "Nobody on the KoS list yet.")
    for i, item in ipairs(entries) do
        local r = GetRow(i)
        local e = item.e
        local near = ns.nearby[item.key] and "  |cffff2020(nearby)|r" or ""
        r.name:SetText((kind == "avoid" and CROSS or SKULL) .. ns.KIND_COLOR[kind] .. ns.DisplayName(e) .. "|r" .. near)
        local reason = e.reason ~= "" and e.reason or "no reason given"
        r.info:SetText(reason .. "  ·  added by " .. (e.by or "?") .. (e.t > 0 and ("  ·  " .. date("%b %d", e.t)) or ""))
        r.del.key = item.key
        r.key = item.key
        r:Show()
    end
    for i = #entries + 1, #rows do rows[i]:Hide() end
    list.content:SetHeight(math.max(1, #entries * ROW_H))
    list.empty:SetShown(#entries == 0)
end

function ns.ToggleList(kind)
    if list:IsShown() and (not kind or kind == list.kind) then list:Hide() return end
    if kind then list.kind = kind end
    list:Show(); ns.RefreshList()
end

function ns.InitUI()
    BuildAlert()
    BuildList()
    ns.HookMenus()
    ns.Refresh()
end
