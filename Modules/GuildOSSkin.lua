-------------------------------------------------------------------------------
--  JaseTools: GuildOS skin (the Ledger look)
--
--  GuildOS paints everything from one palette (GuildOS.Colors, named tokens it
--  re-points in place for its styles) and sets every font through
--  GuildOS:ApplyFont. On its flat "GuildOS" style this skin:
--    * re-points the palette to JaseTools' own (JQ.UI): the window colour
--      for windows and panels, rule-coloured lines, ink and muted text, and
--      amber in place of GuildOS's gold (status colours stay);
--    * draws text in your EllesmereUI font at GuildOS's own sizes (GuildOS
--      keeps its own font when EllesmereUI is not there);
--    * shows under EllesmereUI's Third-Party Addons switches as "GuildOS".
--  GuildOS's "WoW: Forever" style (bronze art) is left as it is: pick the
--  GuildOS style in its settings to use this skin. Switching off needs a /reload.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "gosSkin"

JQ.AddModule({
    key = KEY,
    label = "GuildOS skin",
    description = "Gives GuildOS the JaseTools Ledger look. Needs GuildOS.",
    longDescription = "Skins GuildOS in the JaseTools Ledger look: black windows, rule-coloured lines, amber instead of GuildOS's gold, and the game font EllesmereUI is set to when it is installed. Works on GuildOS's flat 'GuildOS' style (its 'WoW: Forever' style is left alone).",
    default = true,
    needsReload = true,
})

local S   -- EllesmereUI skin facade (only its font is used)

-- one of JQ.UI's palette colours, in the shape GuildOS keeps its own
local function rgb(c, k)
    k = k or 1
    return { r = math.min(1, c[1] * k), g = math.min(1, c[2] * k), b = math.min(1, c[3] * k), a = 1 }
end

-- The Ledger has no panel colour: windows, panels, popups and wells are all
-- the window colour, told apart by GuildOS's lines (now rule-coloured).
local function Palette()
    local UI = JQ.UI
    return {
        bg       = rgb(UI.BG),
        panel    = rgb(UI.BG),
        popup    = rgb(UI.BG),
        well     = rgb(UI.BG),
        line     = rgb(UI.RULE),
        lineHi   = rgb(UI.DIM),
        text     = rgb(UI.INK),
        textSoft = rgb(UI.MUTED),
        label    = rgb(UI.MUTED),
        labelDim = rgb(UI.DIM),
        disabled = rgb(UI.DIM),
        gold       = rgb(UI.ACCENT),
        -- (GuildOS shows hover and press as a lighter and a darker gold: the
        -- same amber, lifted and lowered)
        goldHover  = rgb(UI.ACCENT, 1.18),
        goldActive = rgb(UI.ACCENT, 0.82),
        onGold     = rgb(UI.BG),
    }
end

-- The font EllesmereUI is set to (the lookup JQ.UI.SetFont does); nil when
-- EllesmereUI is not there, and GuildOS's own font stays.
local function EUIFont()
    if S and S.GetFont then
        local p, f = S.GetFont()
        if p then return p, f or "" end
    elseif EllesmereUI and EllesmereUI.GetFontPath then
        local ok, p = pcall(EllesmereUI.GetFontPath)
        if ok and type(p) == "string" then return p, "" end
    end
end

local function Repoint()
    if GuildOS and GuildOS.RepointColors and GuildOS.Colors then
        JQ.Try("GuildOS skin", GuildOS.RepointColors, GuildOS, Palette())
    end
end

local function UsingFlatStyle()
    local st = GuildOS and GuildOS.Style
    return not st or not st.current or st.current == "guildos"
end

local function WrapFonts()
    if not (GuildOS and GuildOS.ApplyFont) or GuildOS.__jqFont then return end
    GuildOS.__jqFont = true
    local orig = GuildOS.ApplyFont
    function GuildOS.ApplyFont(self, fontString, size, role)
        local file, px = orig(self, fontString, size, role)
        if GuildOS.GameFontOnly then return file, px end
        local path, flags = EUIFont()
        if path and px and fontString:SetFont(path, px, flags or "") ~= false then
            return path, px
        end
        return file, px
    end
end

JQ.byKey[KEY].onLoad = function(enabled)
    if not enabled then return end
    if not (GuildOS and GuildOS.Colors) then return end   -- GuildOS not loaded
    if not UsingFlatStyle() then return end
    -- before GuildOS builds anything (it builds at login and on demand)
    Repoint()
    WrapFonts()
    if EllesmereUI and EllesmereUI.RegisterSkin then
        EllesmereUI.RegisterSkin("GuildOS", function(facade)
            S = facade
            Repoint()
            if S.OnLooksChanged then S.OnLooksChanged(Repoint) end
        end)
    end
end
