local H = require("harness")
local test, eq, ok = H.test, H.eq, H.ok

-- A Looking For Group-like window: title region plus one row showing a name.
local function LFGWindow(opts)
    local nameFS = { GetText = function() return opts.rowName end, IsVisible = function() return true end }
    local row = {
        GetRegions = function() return nameFS end,
        GetChildren = function() end,
        IsVisible = function() return true end,
        CreateFontString = function() return H.Mock() end,
        CreateTexture = function() return H.Mock() end,
    }
    nameFS.GetParent = function() return row end
    local title = { GetText = function() return "Looking For Group" end, IsVisible = function() return true end }
    local win = {
        IsShown = function() return opts.shown end,
        IsVisible = function() return opts.shown end,
        GetHeight = function() return opts.height end,
        GetRegions = function() return title end,
        GetChildren = function() return row end,
        GetName = function() return "ForeverLFGFrame" end,
    }
    title.GetParent = function() return win end
    return win, row
end

test("LFG scan survives a window whose IsShown/GetHeight return secret values", function()
    local A = H.New().login()
    local win = LFGWindow({ shown = H.SECRET, height = H.SECRET, rowName = "John Smith" })
    A.env.__uiChildren = { win }
    A.tick(5)
    ok(not A.chatHas("hit an error"), "no error reported")
    A.slash("kos", "lfgcheck")
    ok(A.chatHas("Couldn't find"), "secret-shown window is skipped, not crashed on")
end)

test("LFG scan tags a listed player's row", function()
    local A = H.New().login()
    A.ns.KoS:Add("John Smith", "NightSlayer", "", "kos")
    local win, row = LFGWindow({ shown = true, height = 400, rowName = "John Smith" })
    A.env.__uiChildren = { win }
    A.tick(5)
    ok(not A.chatHas("hit an error"), "no error reported")
    ok(row.GuildKoSTag, "row tagged")
end)

test("tooltips not owned by the LFG window are left alone", function()
    local A = H.New().login()
    local touched = false
    local tt = A.env.GameTooltip
    rawset(tt, "GetOwner", function() return A.env.UIParent end)
    rawset(tt, "AddLine", function() touched = true end)
    tt.__scripts.OnShow(tt)
    ok(not touched, "tooltip not modified")
end)
