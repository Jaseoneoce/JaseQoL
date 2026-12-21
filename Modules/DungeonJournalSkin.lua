-------------------------------------------------------------------------------
--  JaseTools: Dungeon Journal skin (the Ledger look)
--
--  Paints the ForeverDungeonJournal window from JaseTools' own palette
--  (JQ.UI), so it sits beside the JaseTools windows:
--    * the window is the window colour with one rule round it, its title in
--      amber, its close button the muted "x" JaseTools windows have;
--    * buttons lose their art: an amber wash under the mouse, a line under
--      the label, ink text (dim while greyed out); scroll bars are a thin
--      muted thumb;
--    * text uses the font JaseTools uses (your EllesmereUI font when it is
--      there), at the journal's own sizes.
--  With EllesmereUI it is applied through its third-party skinning API
--  (EllesmereUI.RegisterSkin), so it shows up in EllesmereUI > Blizzard
--  Skins+ > Window Skins > Third-Party Addons as "ForeverDungeonJournal"
--  (either switch turns it off). Without EllesmereUI it is applied at login.
--
--  The journal draws its own panels with BackdropTemplate and recolours them
--  per dungeon. Those backdrops are flattened to a 1px rule and their dark,
--  tinted fills are shifted to the window colour, lifted by their own
--  brightness, so hover / selected rows still read. Light fills (the
--  parchment quest page, coloured status pills) keep their colour so text on
--  them stays readable.
--
--  Rows the journal builds later are picked up while the window is open.
--  Turning the skin off needs a /reload.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "djSkin"
local SKIN_NAME = "ForeverDungeonJournal"

JQ.AddModule({
    key = KEY,
    label = "Dungeon Journal Skin",
    description = "Gives the Dungeon Journal window the JaseTools Ledger look.",
    longDescription = "Skins the Dungeon Journal (ForeverDungeonJournal) window in the JaseTools Ledger look: the black window, rule-coloured edges and amber title. With EllesmereUI installed it needs EllesmereUI Blizzard Skins+ switched on.",
    default = true,
    needsReload = true,
})

local UI = JQ.UI
local WHITE = "Interface\\Buttons\\WHITE8X8"
local done = setmetatable({}, { __mode = "k" })    -- frames already handled
local busy = setmetatable({}, { __mode = "k" })    -- re-entry guards for hooks
local fonted = setmetatable({}, { __mode = "k" })  -- FontStrings already re-fonted
local reFont = true

do
    local loc = GetLocale and GetLocale() or "enUS"
    -- The EUI font may lack CJK / Cyrillic glyphs: keep the journal's own fonts there.
    if loc == "koKR" or loc == "zhCN" or loc == "zhTW" or loc == "ruRU" then reFont = false end
end

local function Lum(r, g, b) return 0.299 * r + 0.587 * g + 0.114 * b end

-- Dark tinted fills -> the window colour, lifted towards ink by their own
-- brightness (keeps hover/selected contrast); light or strongly coloured
-- fills are left alone.
local function MapFill(r, g, b, a)
    if not r then return r, g, b, a end
    local l = Lum(r, g, b)
    if l >= 0.30 then return r, g, b, a end
    local k = l * 0.75
    local BG, INK = UI.BG, UI.INK
    return BG[1] + (INK[1] - BG[1]) * k, BG[2] + (INK[2] - BG[2]) * k, BG[3] + (INK[3] - BG[3]) * k, a
end

-- Dull borders -> a rule; bright ones (the journal's highlight, glows) keep
-- their colour so selection and status still show.
local function MapBorder(r, g, b, a)
    if not r then return r, g, b, a end
    if Lum(r, g, b) > 0.45 then return r, g, b, a end
    return UI.RGB(UI.RULE, a or 1)
end

local function KeepsTexture(bg)
    if type(bg) ~= "string" then return false end
    local l = bg:lower()
    return l:find("questframe", 1, true) or l:find("parchment", 1, true)
end

local FlattenBackdrop

local function HookBackdrop(f)
    hooksecurefunc(f, "SetBackdropColor", function(self, r, g, b, a)
        if busy[self] then return end
        busy[self] = true
        self:SetBackdropColor(MapFill(r, g, b, a))
        busy[self] = nil
    end)
    hooksecurefunc(f, "SetBackdropBorderColor", function(self, r, g, b, a)
        if busy[self] then return end
        busy[self] = true
        self:SetBackdropBorderColor(MapBorder(r, g, b, a))
        busy[self] = nil
    end)
    -- The journal sometimes re-applies a backdrop (pills, glows): flatten again.
    hooksecurefunc(f, "SetBackdrop", function(self)
        if busy[self] then return end
        FlattenBackdrop(self, true)
    end)
end

function FlattenBackdrop(f, rehook)
    local info = f.backdropInfo
    if not info then return end
    if info._jqFlat then return end
    local r, g, b, a = f:GetBackdropColor()
    local br, bg, bb, ba = f:GetBackdropBorderColor()
    local flat = {
        bgFile = info.bgFile and (KeepsTexture(info.bgFile) and info.bgFile or WHITE) or nil,
        edgeFile = info.edgeFile and WHITE or nil,
        edgeSize = 1,
        tile = info.tile, tileSize = info.tileSize,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
        _jqFlat = true,
    }
    busy[f] = true
    f:SetBackdrop(flat)
    busy[f] = nil
    if not rehook then HookBackdrop(f) end
    if r then f:SetBackdropColor(r, g, b, a) end          -- goes through MapFill
    if br then f:SetBackdropBorderColor(br, bg, bb, ba) end
end

-- The art of a frame (its own textures) made see-through; keep = { [texture] = true }.
local function FadeRegions(f, keep)
    local regions = { f:GetRegions() }
    for i = 1, #regions do
        local rg = regions[i]
        if rg:GetObjectType() == "Texture" and not (keep and keep[rg]) then rg:SetAlpha(0) end
    end
    return regions
end

-- UIPanelScrollFrameTemplate's bar is a Slider with up/down buttons: fade the
-- art, keep the buttons clickable, thin muted thumb like JaseTools' lists.
local function SkinSliderScrollBar(sb)
    if done[sb] then return end
    done[sb] = true
    local thumb = sb.GetThumbTexture and sb:GetThumbTexture()
    FadeRegions(sb, thumb and { [thumb] = true } or nil)
    local name = sb:GetName()
    local up = sb.ScrollUpButton or (name and _G[name .. "ScrollUpButton"])
    local down = sb.ScrollDownButton or (name and _G[name .. "ScrollDownButton"])
    if up then FadeRegions(up) end
    if down then FadeRegions(down) end
    if thumb then
        thumb:SetColorTexture(UI.RGB(UI.MUTED, 0.6))
        thumb:SetWidth(4)
    end
end

local function IsPanelButton(f)
    return f.Left and f.Middle and f.Right and f.GetFontString
end

-- A panel button the way UI.Button draws one: no art, the amber wash under
-- the mouse, one line under the label; the label ink, dim while greyed out.
local function SkinButton(btn)
    FadeRegions(btn)
    for _, getter in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
        local t = btn[getter] and btn[getter](btn)
        if t then t:SetAlpha(0) end
    end
    UI.Hover(btn)
    UI.Rule(btn, "BOTTOM"):SetColorTexture(UI.RGB(UI.MUTED, 0.45))
    local lab = btn.Text or btn:GetFontString()
    if not lab then return end
    -- (a button takes its font object's colour again when it is switched on or off)
    local function reflect()
        lab:SetTextColor(UI.RGB(btn:IsEnabled() and UI.INK or UI.DIM))
    end
    btn:HookScript("OnEnable", reflect)
    btn:HookScript("OnDisable", reflect)
    reflect()
end

-- The window's close button: the muted "x" of a JaseTools window, amber under the mouse.
local function SkinCloseButton(btn)
    if done[btn] then return end
    done[btn] = true
    for _, setter in ipairs({ "SetNormalTexture", "SetPushedTexture", "SetHighlightTexture", "SetDisabledTexture" }) do
        if btn[setter] then btn[setter](btn, "") end
    end
    FadeRegions(btn)
    local x = UI.Text(btn, 13, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "CENTER")
    x:SetPoint("CENTER", -2, 0)
    x:SetText("x")
    btn:HookScript("OnEnter", function() x:SetTextColor(UI.Accent()) end)
    btn:HookScript("OnLeave", function() x:SetTextColor(UI.RGB(UI.MUTED)) end)
end

-- JaseTools' font at the size (and outline) the journal gave the text. Its
-- shadow stays the journal's own: some of its text sits on light parchment.
local function ReFont(fs)
    local _, size, flags = fs:GetFont()
    if not size then return end
    local sr, sg, sb, sa = fs:GetShadowColor()
    local sx, sy = fs:GetShadowOffset()
    UI.SetFont(fs, size, flags ~= "" and flags or nil)
    if sx then fs:SetShadowOffset(sx, sy) end
    if sr then fs:SetShadowColor(sr, sg, sb, sa) end
end

-- The window itself floats on the game world: its own art (rock backdrop,
-- title strip) goes, and it gets the ground every JaseTools window has.
local shellArt
local function FadeShell()
    for i = 1, #(shellArt or {}) do
        local rg = shellArt[i]
        if rg:GetObjectType() == "Texture" then rg:SetAlpha(0) end
    end
end
local function Shell(f)
    shellArt = FadeRegions(f)
    UI.Surface(f)
end

local function SkinTree(root, depth)
    if depth > 14 or not root or (root.IsForbidden and root:IsForbidden()) then return end

    if not done[root] then
        local otype = root:GetObjectType()
        if otype == "Slider" and (root.ScrollUpButton or (root:GetName() and _G[root:GetName() .. "ScrollUpButton"])) then
            SkinSliderScrollBar(root)
        else
            done[root] = true
            if root.backdropInfo and root.SetBackdrop then
                FlattenBackdrop(root)
            end
            if otype == "Button" and IsPanelButton(root) then
                SkinButton(root)
            end
        end
    end

    if reFont then
        local regions = { root:GetRegions() }
        for i = 1, #regions do
            local rg = regions[i]
            if not fonted[rg] and rg:GetObjectType() == "FontString" then
                fonted[rg] = true
                ReFont(rg)
            end
        end
    end

    local kids = { root:GetChildren() }
    for i = 1, #kids do SkinTree(kids[i], depth + 1) end
end

-- Faint parchment overlays the journal lays over its panels.
local PARCHMENTS = {
    "homeParchment", "contentParchment", "headerParchment", "leftParchment",
    "rightParchment", "questLeftParchment", "questRightParchment",
}

local function SkinMain(f)
    if not done[f] then
        done[f] = true
        Shell(f)
        if f.closeButton then SkinCloseButton(f.closeButton) end
        if f.mainTitle then f.mainTitle:SetTextColor(UI.Accent()) end
        for _, k in ipairs(PARCHMENTS) do
            if f[k] and f[k].Hide then f[k]:Hide() end
        end
    end
    SkinTree(f, 0)
end

-- Rows and panels are built on demand, so re-walk while the window is open.
local ticker
local function StartWatching(f)
    if ticker then return end
    ticker = C_Timer.NewTicker(0.5, function()
        if not f:IsShown() then
            ticker:Cancel(); ticker = nil
            return
        end
        SkinTree(f, 0)
    end)
end

local function Attach()
    local f = _G.ForeverDungeonJournalFrame
    if not f then return false end
    SkinMain(f)
    f:HookScript("OnShow", function(self)
        FadeShell()        -- (a backdrop the journal set again shows its art again)
        SkinTree(self, 0)
        StartWatching(self)
    end)
    if f:IsShown() then StartWatching(f) end
    return true
end

local function Apply()
    if Attach() then return end
    -- This runs at PLAYER_LOGIN, which can be before the journal builds
    -- its window (also at PLAYER_LOGIN): retry briefly.
    local tries = 0
    local function retry()
        tries = tries + 1
        if Attach() or tries > 40 then return end
        C_Timer.After(0.25, retry)
    end
    C_Timer.After(0, retry)
end

JQ.byKey[KEY].onLoad = function(enabled)
    if not enabled then return end
    -- The journal is an OptionalDep, so if it is enabled it has loaded by now.
    if not _G.ForeverDungeonJournal_NS then return end
    if EllesmereUI and EllesmereUI.RegisterSkin then
        -- (applied when EllesmereUI says, and under its Third-Party Addons switches)
        EllesmereUI.RegisterSkin(SKIN_NAME, function() Apply() end)
    elseif IsLoggedIn and IsLoggedIn() then
        Apply()
    else
        -- without EllesmereUI: at login, when it would have
        local boot = CreateFrame("Frame")
        boot:RegisterEvent("PLAYER_LOGIN")
        boot:SetScript("OnEvent", function(self)
            self:UnregisterAllEvents()
            JQ.Try("Dungeon Journal skin", Apply)
        end)
    end
end
