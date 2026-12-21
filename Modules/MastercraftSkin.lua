-------------------------------------------------------------------------------
--  JaseTools: Mastercraft skin (the Ledger look)
--
--  Mastercraft has four looks of its own; its flat "Classic" one is built from
--  plain coloured panels (1px-bordered backdrops). With this skin on:
--    * Mastercraft is put on Classic as it loads (JaseTools loads first, so the
--      switch lands before Mastercraft reads it; your previous choice is kept
--      and given back when the skin is switched off);
--    * its colours are re-mapped to JaseTools' own palette (JQ.UI): windows
--      and panels the window colour, their edges rule-coloured, plain text ink
--      or muted, Mastercraft's blue accent amber, and text in your EllesmereUI
--      font. With EllesmereUI it runs through its third-party skinning API (and
--      shows under its Third-Party Addons switches); without, at login.
--  Mastercraft builds its pages on demand, so new rows are picked up while a
--  window is open. Turning the skin off needs a /reload.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "mcSkin"
local SKIN_NAME = "Mastercraft"

JQ.AddModule({
    key = KEY,
    label = "Mastercraft skin",
    description = "Gives Mastercraft the JaseTools Ledger look. Needs Mastercraft.",
    longDescription = "Skins Mastercraft in the JaseTools Ledger look: black windows, rule-coloured lines, amber instead of Mastercraft's blue, and the game font EllesmereUI is set to when it is installed. Puts Mastercraft on its flat Classic look underneath (your own choice comes back if you switch this off).",
    default = true,
    needsReload = true,
})

-- Mastercraft's windows, and its small on-screen panels.
local WINDOWS = {
    "MastercraftFrame", "MastercraftDetails", "MastercraftRecipePanel", "MastercraftMiniGuide",
    "MastercraftGoals", "MastercraftAltView", "MastercraftTradeBoard", "MastercraftLFGPanel",
    "MastercraftFishWindow", "MastercraftNeverBank", "MastercraftCompact",
}
local SMALL = { "MastercraftFarmHUD", "MastercraftFishBar", "MastercraftFishRecap" }

local UI = JQ.UI
local S          -- EllesmereUI skin facade, if present (only its font is used)
local applied    -- the skin is on (set when EllesmereUI hands over, or at login without it)
local done = setmetatable({}, { __mode = "k" })
local fonted = setmetatable({}, { __mode = "k" })
local busy = setmetatable({}, { __mode = "k" })
local reFont = true
do
    local loc = GetLocale and GetLocale() or "enUS"
    if loc == "koKR" or loc == "zhCN" or loc == "zhTW" or loc == "ruRU" then reFont = false end
end

-------------------------------------------------------------------------------
--  Colour mapping: Mastercraft Classic's blue-tinted palette -> the Ledger
-------------------------------------------------------------------------------
local function Lum(r, g, b) return 0.299 * r + 0.587 * g + 0.114 * b end

local function IsAccentBlue(r, g, b)
    return r and b and b > 0.85 and r < 0.5 and g > 0.55 and g < 0.8
end

local function AccentRGB()
    return UI.Accent()
end

local function MapFill(r, g, b, a)
    if not r then return r, g, b, a end
    if IsAccentBlue(r, g, b) then
        local ar, ag, ab = AccentRGB()
        return ar, ag, ab, a
    end
    -- dark, blue-tinted greys (windows, panels, rows) -> the window colour:
    -- the Ledger has no panel colour, the rule-coloured edges tell them apart
    if Lum(r, g, b) < 0.32 and b >= r then
        return UI.BG[1], UI.BG[2], UI.BG[3], a
    end
    return r, g, b, a
end

local function MapBorder(r, g, b, a)
    if not r then return r, g, b, a end
    if IsAccentBlue(r, g, b) then
        local ar, ag, ab = AccentRGB()
        return ar, ag, ab, a
    end
    if Lum(r, g, b) < 0.35 and b >= r then return UI.RULE[1], UI.RULE[2], UI.RULE[3], a or 1 end
    return r, g, b, a
end

-- Plain text (white, or a neutral / blue-tinted grey) becomes ink, muted or
-- dim by its brightness; text with a colour of its own (item quality, class,
-- green / red status) passes through.
local function MapText(r, g, b, a)
    if not (r and g and b) then return r, g, b, a end
    if IsAccentBlue(r, g, b) then
        local ar, ag, ab = AccentRGB()
        return ar, ag, ab, a
    end
    local hi, lo = math.max(r, g, b), math.min(r, g, b)
    if hi - lo <= 0.16 and b >= r then
        local l = Lum(r, g, b)
        local c = (l >= 0.8 and UI.INK) or (l >= 0.45 and UI.MUTED) or (l >= 0.2 and UI.DIM) or nil
        if c then return c[1], c[2], c[3], a end
    end
    return r, g, b, a
end

-- The font EllesmereUI is set to (the lookup JQ.UI.SetFont does); nil when
-- EllesmereUI is not there, and Mastercraft's own font stays.
local function EUIFont()
    if S and S.GetFont then
        local p = S.GetFont()
        if p then return p end
    elseif EllesmereUI and EllesmereUI.GetFontPath then
        local ok, p = pcall(EllesmereUI.GetFontPath)
        if ok and type(p) == "string" then return p end
    end
end

-------------------------------------------------------------------------------
--  Hooks on backdrops, flat textures and text
-------------------------------------------------------------------------------
local function HookBackdrop(f)
    if not f.SetBackdropColor then return end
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
    -- re-apply to what's there now
    local r, g, b, a = f:GetBackdropColor()
    if r then f:SetBackdropColor(r, g, b, a) end
    local br, bg, bb, ba = f:GetBackdropBorderColor()
    if br then f:SetBackdropBorderColor(br, bg, bb, ba) end
end

local function HookTexture(t)
    if done[t] then return end
    done[t] = true
    -- flat colour textures (SetColorTexture) carry their colour as vertex colour
    hooksecurefunc(t, "SetColorTexture", function(self, r, g, b, a)
        if busy[self] then return end
        busy[self] = true
        self:SetColorTexture(MapFill(r, g, b, a))
        busy[self] = nil
    end)
    hooksecurefunc(t, "SetVertexColor", function(self, r, g, b, a)
        if busy[self] then return end
        local nr, ng, nb, na = MapFill(r, g, b, a)
        if nr == r and ng == g and nb == b then return end
        busy[self] = true
        self:SetVertexColor(nr, ng, nb, na)
        busy[self] = nil
    end)
    -- re-apply what's there now (the hook leaves a colour that maps to itself)
    local r, g, b, a = t:GetVertexColor()
    if r then t:SetVertexColor(r, g, b, a) end
end

local function HookText(fs)
    if fonted[fs] then return end
    fonted[fs] = true
    if reFont then
        -- the same text at its own size and flags, in the EllesmereUI font
        local path = EUIFont()
        local _, size, flags = fs:GetFont()
        if path and size then fs:SetFont(path, size, flags or "") end
    end
    hooksecurefunc(fs, "SetTextColor", function(self, r, g, b, a)
        if busy[self] then return end
        local nr, ng, nb, na = MapText(r, g, b, a)
        if nr == r and ng == g and nb == b then return end
        busy[self] = true
        self:SetTextColor(nr, ng, nb, na)
        busy[self] = nil
    end)
    local r, g, b, a = fs:GetTextColor()
    if r then fs:SetTextColor(r, g, b, a) end
end

local function SkinTree(root, depth)
    if depth > 16 or not root or (root.IsForbidden and root:IsForbidden()) then return end
    if not done[root] then
        done[root] = true
        HookBackdrop(root)
    end
    local regions = { root:GetRegions() }
    for i = 1, #regions do
        local rg = regions[i]
        local ot = rg:GetObjectType()
        if ot == "FontString" then
            HookText(rg)
        elseif ot == "Texture" and not done[rg] then
            -- the mapping only touches dark blue-tinted greys and the blue accent,
            -- so icons and art (white / own colours) pass through untinted
            HookTexture(rg)
        end
    end
    local kids = { root:GetChildren() }
    for i = 1, #kids do SkinTree(kids[i], depth + 1) end
end

-------------------------------------------------------------------------------
--  Windows: walk once, then re-walk while open (pages are built on demand)
-------------------------------------------------------------------------------
local watching = {}

local function Watch(f)
    if watching[f] then return end
    watching[f] = true
    -- (no frame of our own round it: Mastercraft's Classic windows are a flat
    -- backdrop with a 1px border, which the mapping turns into the window
    -- colour and a rule)
    SkinTree(f, 0)
    local ticker
    local function Start()
        if ticker then return end
        ticker = C_Timer.NewTicker(0.5, function()
            if not f:IsShown() then ticker:Cancel(); ticker = nil; return end
            SkinTree(f, 0)
        end)
    end
    f:HookScript("OnShow", function()
        SkinTree(f, 0); Start()
        -- a Mastercraft window opening is when its other windows get made
        if JQ._mcFind then JQ._mcFind(10) end
    end)
    if f:IsShown() then Start() end
end

-- Looks for Mastercraft's windows once a second, for a bounded number of
-- tries (it makes most of them the first time they are opened): a minute at
-- login, and ten seconds more each time one of its windows opens.
local finder, triesLeft = nil, 0
local function FindWindows()
    triesLeft = triesLeft - 1
    local missing = false
    for _, n in ipairs(WINDOWS) do
        local f = _G[n]
        if f then Watch(f) else missing = true end
    end
    for _, n in ipairs(SMALL) do
        local f = _G[n]
        if f then Watch(f) else missing = true end
    end
    if (not missing or triesLeft <= 0) and finder then finder:Cancel(); finder = nil end
end
JQ._mcFind = function(tries)
    if not applied then return end
    triesLeft = math.max(triesLeft, tries or 10)
    if not finder then finder = C_Timer.NewTicker(1, FindWindows) end
end

local function Apply(facade)
    S = facade
    applied = true
    FindWindows()
    -- Mastercraft creates most windows the first time they are opened
    JQ._mcFind(60)
end

-------------------------------------------------------------------------------
--  Theme switch at Mastercraft's load, and registration
-------------------------------------------------------------------------------
local loadFrame = CreateFrame("Frame")
loadFrame:RegisterEvent("ADDON_LOADED")
loadFrame:SetScript("OnEvent", function(self, _, name)
    if name ~= "Mastercraft" then return end
    self:UnregisterEvent("ADDON_LOADED")
    if not (JaseQoLDB and JQ.IsEnabled(KEY)) then
        -- skin off: give back the look Mastercraft had before we switched it
        local prev = JaseQoLDB and JaseQoLDB.mcPrevTheme
        if prev and MastercraftDB and MastercraftDB.settings and MastercraftDB.settings.theme == "classic" then
            MastercraftDB.settings.theme = prev
        end
        if JaseQoLDB then JaseQoLDB.mcPrevTheme = nil end
        return
    end
    MastercraftDB = MastercraftDB or {}
    MastercraftDB.settings = MastercraftDB.settings or {}
    local st = MastercraftDB.settings
    if st.theme ~= "classic" then
        JaseQoLDB.mcPrevTheme = st.theme or "wow"
    end
    st.theme = "classic"
    st.wowStyleV2 = true   -- stops Mastercraft's one-time switch to its WoW look
end)

JQ.byKey[KEY].onLoad = function(enabled)
    if not enabled then return end
    if EllesmereUI and EllesmereUI.RegisterSkin then
        EllesmereUI.RegisterSkin(SKIN_NAME, Apply)
    else
        -- no EllesmereUI: the look is JaseTools' own, so it goes on at login
        -- (when EllesmereUI would have handed over)
        local at = CreateFrame("Frame")
        at:RegisterEvent("PLAYER_LOGIN")
        at:SetScript("OnEvent", function(self)
            self:UnregisterEvent("PLAYER_LOGIN")
            JQ.Try("Mastercraft skin", Apply)
        end)
    end
end
