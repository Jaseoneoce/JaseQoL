-------------------------------------------------------------------------------
--  JaseTools: one window with a side menu, and the J button's micro menu
--
--  Every JaseTools page (Today, Market, Plans, Send mats, Inventory,
--  Wishlist, Dungeon Journal, Settings, Help, Errors) is drawn inside one
--  window: a menu down the left picks the page, the page fills the rest.
--  The menu's order is set here (TOP, GROUP_ORDER, ORDER), not by the order
--  the files load in. A module makes its page
--  with Hub.Page (in place of UI.Window) and lists it with Hub.Register.
--  The menu also lists the small on-screen panels (Spec swap, Hand-in
--  counter): a click shows or hides one.
--
--  The J button (drag it anywhere) opens the window. Hovering it opens a
--  micro menu of icons: the quick actions and panels modules registered.
--  Settings > Buttons lays it out across or down (hubMenuDown) and sets the
--  size of the button and its menu (hubButtonSize).
--
--  JaseQoLDB.hub = { win = { pos, w, h }, lastTab, button = { p, rp, x, y },
--    minimapAngle, micro = { scale = number } }
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "hubButton"

JQ.AddModule({
    key = KEY,
    label = "JaseTools button",
    description = "A J button you can drag anywhere: click for the JaseTools window, hover for quick icons.",
    longDescription = "A J button you can drag anywhere on screen. Click it for the JaseTools window; hover it for a micro menu of icons: swap spec, show or hide the Spec swap and Hand-in panels (lit while showing). Also in the minimap's addon menu.",
    default = true,
})

local DOWN_KEY = "hubMenuDown"
JQ.AddModule({
    key = DOWN_KEY,
    label = "Button menu goes down",
    description = "The J button's hover menu opens downwards instead of to the right.",
    longDescription = "The J button's micro menu is laid out down from the button. Off: across, to its right. Near the edge of the screen it opens the other way so it stays on screen.",
    default = false,
})

-- A setting with a value instead of an on/off switch: the Settings page draws
-- a button showing choice.get(), and a click calls choice.next().
local SIZE_KEY = "hubButtonSize"
local SCALES = { 0.8, 1, 1.2, 1.4 }
local ResizeButton
JQ.AddModule({
    key = SIZE_KEY,
    label = "Button size",
    description = "The size of the J button and its micro menu: 80%, 100%, 120% or 140%. Click for the next size.",
    default = true,
    choice = {
        get = function()
            local m = JaseQoLDB and JaseQoLDB.hub and JaseQoLDB.hub.micro
            return ("%d%%"):format(((m and m.scale) or 1) * 100 + 0.5)
        end,
        next = function() ResizeButton() end,
    },
})

local MM_KEY = "minimapButton"
JQ.AddModule({
    key = MM_KEY,
    label = "Minimap button",
    description = "A J button on the minimap: click for the JaseTools window, right-click for settings.",
    longDescription = "A J button on the edge of the minimap: click for the JaseTools window, right-click for settings. Drag it around the minimap to move it.",
    default = true,
})

local KEYS_KEY = "hubKeys"
JQ.AddModule({
    key = KEYS_KEY,
    label = "Keyboard shortcuts",
    description = "With the mouse over the JaseTools window, Alt+1 to Alt+9 switch page. Every other key still goes to the game.",
    longDescription = "While the mouse is over the JaseTools window, Alt+1 to Alt+9 open the first nine pages of its menu (each page shows its number). Every other key still does what it normally does, and the shortcuts are off in combat and while the mouse is elsewhere.",
    default = true,
    onEnable = function() if JQ.Hub then JQ.Hub.UpdateTabs() end end,
    onDisable = function() if JQ.Hub then JQ.Hub.UpdateTabs() end end,
})

-- The addon folder keeps its old name (JaseQoL), so its files live there.
local ICON = "Interface\\AddOns\\JaseQoL\\Media\\icon"

local UI = JQ.UI
local AR, AG, AB = UI.Accent()
local IR, IG, IB = UI.RGB(UI.INK)
local MR, MG, MB = UI.RGB(UI.MUTED)
local Hub = { tabs = {}, byKey = {} }
JQ.Hub = Hub
local db
local shell, current, switching
local SIDE_W = 138
-- The menu, top to bottom: the pages in TOP (no heading), then the groups
-- in this order, each page by its number in ORDER (else its own order, else 50).
local TOP = { home = true }
local GROUP_ORDER = { "Gold", "Alts", "Gear", "Panels", "JaseTools" }
local ORDER = {
    home = 1,
    market = 10, professions = 20,
    requests = 10, mats = 20, inventory = 30, buffs = 40,
    wishlist = 10, journal = 20,
    settings = 10, help = 20, errors = 90,
}
local openedThisSession = false

local function DB()
    if not db then
        JaseQoLDB.hub = JaseQoLDB.hub or {}
        db = JaseQoLDB.hub
    end
    return db
end

-- A page:   { key, label, group, order, enabled = fn, open = fn -> frame, frame = fn -> frame|nil,
--             hidden = fn -> true while it is left out of the menu (it still opens),
--             menuLabel = fn -> its wording in the menu }
-- A switch: { key, label, group, order, enabled = fn, click = fn, on = fn -> bool, tip = text,
--             micro = its name on the J button's menu, icon = texture (or fn -> texture) drawn there,
--             microOnly = not in the window's menu }
function Hub.Register(spec)
    if Hub.byKey[spec.key] then return end
    spec.index = #Hub.tabs + 1
    Hub.tabs[#Hub.tabs + 1] = spec
    Hub.byKey[spec.key] = spec
end

local function On(spec) return not spec.enabled or spec.enabled() end

local function ByOrder(a, b)
    local x, y = ORDER[a.key] or a.order or 50, ORDER[b.key] or b.order or 50
    if x ~= y then return x < y end
    return a.index < b.index
end

-- In the menu? (Switched on, and not hiding itself: the error log is only
-- listed while it holds something, or while it is the page open.)
local function Listed(t, open)
    if t.microOnly or not On(t) then return false end
    if t.hidden and open ~= t.key then
        local ok, hide = pcall(t.hidden)
        if ok and hide then return false end
    end
    return true
end

-- The menu's entries: the top pages, then group by group.
local function Entries(open)
    local out = {}
    local seen = {}
    local order = {}
    local first = {}
    for _, t in ipairs(Hub.tabs) do
        if TOP[t.key] and Listed(t, open) then first[#first + 1] = t end
    end
    table.sort(first, ByOrder)
    for _, t in ipairs(first) do out[#out + 1] = { spec = t } end
    for _, g in ipairs(GROUP_ORDER) do order[#order + 1] = g; seen[g] = true end
    for _, t in ipairs(Hub.tabs) do
        local g = t.group or "More"
        if not seen[g] then seen[g] = true; order[#order + 1] = g end
    end
    for _, g in ipairs(order) do
        local list = {}
        for _, t in ipairs(Hub.tabs) do
            if (t.group or "More") == g and not TOP[t.key] and Listed(t, open) then list[#list + 1] = t end
        end
        table.sort(list, ByOrder)
        if #list > 0 then
            out[#out + 1] = { head = g }
            for _, t in ipairs(list) do out[#out + 1] = { spec = t } end
        end
    end
    return out
end

local function Shell()
    if shell then return shell end
    local d = DB()
    d.win = d.win or {}
    shell = UI.Window("JaseQoLHub", "JaseTools", 1120, 620, d.win)
    -- (960 wide at least: the three-column pages need it)
    if shell.SetResizeBounds then shell:SetResizeBounds(960, 440, 1800, 1200) end
    if shell:GetWidth() < 960 then shell:SetWidth(960); d.win.w = 960 end
    shell.title:SetText("JASETOOLS")
    -- the close button and the resize grip stay above the page
    local top = (shell:GetFrameLevel() or 1) + 60
    if shell.close then shell.close:SetFrameLevel(top) end
    if shell.grip then shell.grip:SetFrameLevel(top) end

    -- the menu: no box, one rule down its right-hand side
    local side = CreateFrame("Frame", nil, shell)
    side:SetPoint("TOPLEFT", 8, -30)
    side:SetPoint("BOTTOMLEFT", 8, 8)
    side:SetWidth(SIDE_W)
    local rule = side:CreateTexture(nil, "BORDER")
    rule:SetColorTexture(UI.RULE[1], UI.RULE[2], UI.RULE[3], 1)
    rule:SetPoint("TOPRIGHT"); rule:SetPoint("BOTTOMRIGHT"); rule:SetWidth(1)
    shell.side = side
    shell.heads, shell.btns, shell.pageKeys = {}, {}, {}
    shell.hint = UI.Text(side, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    shell.hint:SetPoint("BOTTOMLEFT", 12, 18)
    shell.hint:SetText(("|cff%sALT+1-9|r  PAGE"):format(UI.AccentHex()))
    shell.hint2 = UI.Text(side, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    shell.hint2:SetPoint("BOTTOMLEFT", 12, 4)
    shell.hint2:SetText(("|cff%sESC|r  CLOSE"):format(UI.AccentHex()))

    -- Alt+1..9 open a page, only while the mouse is over the window and out of
    -- combat; every other key is passed on to the game.
    shell:EnableKeyboard(false)
    shell:SetScript("OnKeyDown", function(self, key)
        local n = tonumber(key)
        local page = n and IsAltKeyDown and IsAltKeyDown() and self.pageKeys[n] or nil
        self:SetPropagateKeyboardInput(not page)
        if page then Hub.Show(page) end
    end)
    local acc = 0
    shell:SetScript("OnUpdate", function(self, dt)
        acc = acc + (dt or 0)
        if acc < 0.1 then return end
        acc = 0
        local live = self.SetPropagateKeyboardInput ~= nil and JQ.IsEnabled(KEYS_KEY)
            and self:IsMouseOver() and not (InCombatLockdown and InCombatLockdown())
        live = live and true or false
        if live ~= self.keysLive then
            self.keysLive = live
            self:EnableKeyboard(live)
        end
    end)

    shell.content = CreateFrame("Frame", nil, shell)
    shell.content:SetPoint("TOPLEFT", SIDE_W + 8, 0)
    shell.content:SetPoint("BOTTOMRIGHT", 0, 0)

    shell:HookScript("OnShow", function() Hub.UpdateTabs() end)
    -- Closed: the page is hidden too, so a module's win:IsShown() stays true
    -- to what is on screen. (A frame later: the page's own OnHide has run.)
    shell:HookScript("OnHide", function()
        C_Timer.After(0, function()
            if shell:IsShown() or not current then return end
            switching = true
            current:Hide()
            switching = false
        end)
    end)
    return shell
end

-- A module's page: a frame filling the window beside the menu. Its heading
-- (page.title) sits where a window's title would, so a page is laid out just
-- like a UI.Window.
function Hub.Page(key, name, title)
    local s = Shell()
    local f = CreateFrame("Frame", name, s.content)
    f:SetAllPoints(s.content)
    f:Hide()
    f.title = UI.Text(f, 13, AR, AG, AB)
    f.title:SetPoint("TOPLEFT", 12, -6)
    -- headings are in capitals (text with colour codes in it is left as written)
    local set = f.title.SetText
    f.title.SetText = function(self, text)
        if type(text) == "string" and not text:find("|", 1, true) then text = text:upper() end
        return set(self, text)
    end
    -- a page is headed with the same words as its menu entry (unless it gives its own)
    local spec = Hub.byKey[key]
    f.title:SetText(title or (spec and spec.label) or "")
    f.hubKey = key
    return f
end

-- Called once the page is built (after its own OnShow / OnHide are set):
-- hiding the page, as a module does to close its window, closes the window.
function Hub.Attach(frame, key)
    if not frame or frame.hubAttached then return end
    frame.hubAttached = true
    frame.hubKey = key or frame.hubKey
    frame:HookScript("OnHide", function()
        if switching or not shell or not shell:IsShown() then return end
        if current == frame then shell:Hide() end
    end)
end

function Hub.IsOpen() return shell ~= nil and shell:IsShown() end

function Hub.Current() return Hub.IsOpen() and current and current.hubKey or nil end

function Hub.Show(key)
    local spec = Hub.byKey[key]
    if spec and spec.click then
        if On(spec) then spec.click() end
        Hub.UpdateTabs()
        return
    end
    if not spec or not On(spec) then
        if spec then JQ.Print(("%s is switched off. Turn it on in Settings (/jq)."):format(spec.label or key)) end
        -- fall back to the first page that's switched on
        spec = nil
        for _, e in ipairs(Entries()) do
            if e.spec and e.spec.open then spec = e.spec; break end
        end
        if not spec then JQ.Print("Every JaseTools page is switched off (/jq).") return end
    end
    openedThisSession = true
    local s = Shell()
    local target = spec.open()
    if not target then return end
    if current and current ~= target then
        switching = true
        current:Hide()
        switching = false
    end
    current = target
    s:Show()
    target:Show()
    if s.Raise then s:Raise() end
    DB().lastTab = spec.key
    Hub.UpdateTabs()
end

-- Where the window lands when nothing says otherwise: Today, else Market.
local function Landing()
    for _, key in ipairs({ "home", "market" }) do
        local spec = Hub.byKey[key]
        if spec and spec.open and On(spec) then return key end
    end
    return nil
end

-- The J button and the minimap button: the first time after logging in (and
-- when no page was ever opened) the window opens on Today; after that, on the
-- page it was left on.
function Hub.Toggle()
    if Hub.IsOpen() then shell:Hide() return end
    local last = DB().lastTab
    if last and not (Hub.byKey[last] and Hub.byKey[last].open and On(Hub.byKey[last])) then last = nil end
    Hub.Show((not openedThisSession and Landing()) or last or Landing() or "settings")
end

-- Show a page, or close the window when that page is the one open.
function Hub.TogglePage(key)
    if Hub.Current() == key then shell:Hide() else Hub.Show(key) end
end

local function MenuButton(i)
    local b = shell.btns[i]
    if b then return b end
    b = CreateFrame("Button", nil, shell.side)
    b:SetHeight(24)
    b.bg = UI.Fill(b, 1, 1, 1, 0)
    UI.Hover(b)
    b.name = UI.Text(b, 12)
    b.name:SetPoint("LEFT", 12, 0)
    -- a panel says "on" (lit) while it is on screen, "off" while it is not
    b.state = UI.Text(b, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "RIGHT")
    b.state:SetPoint("RIGHT", -8, 0)
    b.state:SetWidth(18)
    b.name:SetPoint("RIGHT", -28, 0)
    b:SetScript("OnClick", function(self) Hub.Show(self.key) end)
    b:SetScript("OnEnter", function(self)
        local spec = Hub.byKey[self.key]
        if not (spec and spec.tip) then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(spec.label, UI.RGB(UI.INK))
        GameTooltip:AddLine(spec.tip, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        if spec.on then
            GameTooltip:AddLine(spec.on() and "Showing: click to hide" or "Hidden: click to show", UI.Accent())
        end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    shell.btns[i] = b
    return b
end

-- Redraws the menu: which pages exist, which one is open, which panels are up.
-- (Core calls it when a module is switched on or off.)
function Hub.UpdateTabs()
    if Hub.UpdateMicro then Hub.UpdateMicro() end
    if not shell or not shell:IsShown() then return end
    local r, g, bl = UI.Accent()
    local open = current and current:IsShown() and current.hubKey
    local y, nh, nb, np = -6, 0, 0, 0
    local keys = JQ.IsEnabled(KEYS_KEY)
    for i = 1, 9 do shell.pageKeys[i] = nil end
    shell.hint:SetShown(keys)
    shell.hint2:SetShown(keys)
    for _, e in ipairs(Entries(open)) do
        if e.head then
            nh = nh + 1
            local h = shell.heads[nh]
            if not h then
                h = UI.Text(shell.side, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
                shell.heads[nh] = h
            end
            if nh > 1 or nb > 0 then y = y - 8 end
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", 12, y)
            h:SetText(e.head:upper())
            h:Show()
            y = y - 16
        else
            nb = nb + 1
            local b = MenuButton(nb)
            local spec = e.spec
            b.key = spec.key
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", 2, y)
            b:SetPoint("TOPRIGHT", -2, y)
            -- (a page can word its own entry: the error log says how many it holds)
            local label = spec.label
            if spec.menuLabel then
                local ok, text = pcall(spec.menuLabel)
                if ok and type(text) == "string" then label = text end
            end
            local sel = spec.open ~= nil and open == spec.key
            -- (on the amber block a label's own colour does not read: plain there)
            if sel then label = label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
            b.name:SetText(label)
            local up = spec.on and spec.on() and true or false
            -- the open page is the Ledger's inverted block: black on amber
            b.bg:SetVertexColor(r, g, bl, sel and 1 or 0)
            if sel then
                b.name:SetTextColor(UI.BG[1], UI.BG[2], UI.BG[3])
            else
                b.name:SetTextColor(UI.INK[1], UI.INK[2], UI.INK[3])
            end
            b.name:SetShadowColor(0, 0, 0, sel and 0 or 0.8)
            b.state:SetShadowColor(0, 0, 0, sel and 0 or 0.8)
            -- a panel says on / off; a page says its Alt+number (the first nine)
            local num
            if spec.open and spec.on == nil and np < 9 then
                np = np + 1
                shell.pageKeys[np] = spec.key
                if keys then num = np end
            end
            b.state:SetShown(spec.on ~= nil or num ~= nil)
            if spec.on ~= nil then
                b.state:SetText(up and "on" or "off")
            else
                b.state:SetText(num and tostring(num) or "")
            end
            if sel then
                b.state:SetTextColor(UI.BG[1], UI.BG[2], UI.BG[3])
            elseif up then
                b.state:SetTextColor(r, g, bl)
            else
                b.state:SetTextColor(UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
            end
            b.name:SetPoint("RIGHT", (spec.on ~= nil or num ~= nil) and -28 or -6, 0)
            b:Show()
            y = y - 24
        end
    end
    for i = nh + 1, #shell.heads do shell.heads[i]:Hide() end
    for i = nb + 1, #shell.btns do shell.btns[i]:Hide() end
end

-- The error log (Modules\ErrorLog.lua loads before this file)
if JQ.ErrorWindow then
    Hub.Register({
        key = "errors", label = "Errors", group = "JaseTools", order = 90,
        -- listed only while the log holds something: in red, with how many
        hidden = function()
            return not (JaseQoLDB and JaseQoLDB.errors and #JaseQoLDB.errors > 0)
        end,
        menuLabel = function()
            local n = JaseQoLDB and JaseQoLDB.errors and #JaseQoLDB.errors or 0
            return n > 0 and ("|cff" .. UI.BAD .. "Errors (%d)|r"):format(n) or "Errors"
        end,
        frame = function() return JQ.ErrorWindow(false) end,
        open = function() return JQ.ErrorWindow(true) end,
    })
end

-------------------------------------------------------------------------------
--  Floating J button (drag anywhere; position saved) and its micro menu
-------------------------------------------------------------------------------
local button, micro

local function Micro()
    local d = DB()
    d.micro = d.micro or {}
    return d.micro
end

local function Tooltip(owner)
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    GameTooltip:SetText("JaseTools", IR, IG, IB)
    GameTooltip:AddLine("Click: the JaseTools window", MR, MG, MB)
    GameTooltip:AddLine("Right-click: settings", MR, MG, MB)
    GameTooltip:AddLine("Drag: move it anywhere", MR, MG, MB)
    GameTooltip:Show()
end

local function OpenSettings()
    if SlashCmdList.JASEQOL then SlashCmdList.JASEQOL("") end
end

local function SavePos()
    local p, _, rp, x, y = button:GetPoint()
    db.button = { p, rp, x, y }
end

-- Where it was dragged to, else at the left edge of the screen (clear of the
-- action bars and the cast bar in the bottom middle).
local function PlaceButton()
    if not button then return end
    button:ClearAllPoints()
    local pos = db.button
    if pos then
        button:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        button:SetPoint("LEFT", UIParent, "LEFT", 16, 60)
    end
end

local MICRO = 30   -- a micro menu button, square

-- The next size (Settings > Buttons > Button size). The button stays where it
-- is: its place is kept in its own scaled units.
ResizeButton = function()
    local m = Micro()
    local at = 2
    for i, v in ipairs(SCALES) do if math.abs(v - (m.scale or 1)) < 0.01 then at = i end end
    m.scale = SCALES[at % #SCALES + 1]
    if not button then return end
    local was, left, top = button:GetEffectiveScale(), button:GetLeft(), button:GetTop()
    button:SetScale(m.scale)
    local now = button:GetEffectiveScale()
    if was and now and left and top and now > 0 then
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left * was / now, top * was / now)
        SavePos()
    end
    Hub.UpdateMicro()
end

local function MicroButton(i)
    local b = micro.btns[i]
    if b then return b end
    b = CreateFrame("Button", nil, micro)
    b:SetSize(MICRO, MICRO)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 2, -2)
    b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    b.text = UI.Text(b, 10, nil, nil, nil, "CENTER")
    b.text:SetPoint("CENTER")
    -- lit (a panel that is showing): the inverted block. Under an icon it
    -- shows as an amber frame round it.
    b.lit = UI.Fill(b, AR, AG, AB, 0)
    UI.Hover(b)
    function b:SetOn(on)
        self.lit:SetVertexColor(AR, AG, AB, on and 1 or 0)
        UI.InvertText(self.text, on and true or false)
        if self.dim then self.icon:SetDesaturated(not on); self.icon:SetAlpha(on and 1 or 0.6) end
    end
    b:SetScript("OnClick", function(self)
        if self.run then JQ.Try("JaseTools button menu", self.run) end
        Hub.UpdateTabs()
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(self.tipTitle or "", IR, IG, IB)
        if self.tip then GameTooltip:AddLine(self.tip, IR, IG, IB, true) end
        if self.state then GameTooltip:AddLine(self.state, UI.Accent()) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    micro.btns[i] = b
    return b
end

-- Lays the menu out beside the J button: across (to its right) or down.
function Hub.UpdateMicro()
    if not (micro and button) then return end
    local m = Micro()
    local scale = m.scale or 1
    button:SetScale(scale)
    if not micro:IsShown() then return end
    local down = JQ.IsEnabled(DOWN_KEY)
    local list = {}
    for _, t in ipairs(Hub.tabs) do
        if t.micro and t.click and On(t) then
            local icon = t.icon
            if type(icon) == "function" then
                local ok, v = pcall(icon)
                icon = ok and v or nil
            end
            list[#list + 1] = { label = t.micro, icon = icon, run = t.click, on = t.on, tipTitle = t.label, tip = t.tip }
        end
    end
    if #list == 0 then micro:Hide() return end

    local GAP, PAD = 3, 4
    local x, y = PAD, -PAD
    for i, e in ipairs(list) do
        local b = MicroButton(i)
        b.run, b.tip, b.tipTitle, b.state = e.run, e.tip, e.tipTitle, e.state
        b.dim = e.on ~= nil      -- a panel's icon is greyed while the panel is hidden
        if e.icon then
            b.icon:SetTexture(e.icon)
            b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            b.icon:SetDesaturated(false)
            b.icon:SetAlpha(1)
            b.icon:Show()
            b.text:SetText("")
        else
            b.icon:Hide()
            b.text:SetText(e.label or "")
        end
        if e.on then
            local up = e.on() and true or false
            b.state = up and "Showing: click to hide" or "Hidden: click to show"
            b:SetOn(up)
        else
            b:SetOn(false)
        end
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", x, y)
        b:Show()
        if down then y = y - MICRO - GAP else x = x + MICRO + GAP end
    end
    for i = #list + 1, #micro.btns do micro.btns[i]:Hide() end
    if down then
        micro:SetSize(MICRO + 2 * PAD, #list * (MICRO + GAP) - GAP + 2 * PAD)
    else
        micro:SetSize(#list * (MICRO + GAP) - GAP + 2 * PAD, MICRO + 2 * PAD)
    end
    -- towards the middle of the screen: up or left when the button is near that edge
    micro:ClearAllPoints()
    local es = button:GetEffectiveScale() or 1
    local us = UIParent:GetEffectiveScale() or 1
    if down then
        local bottom = button:GetBottom()
        if bottom and bottom < (micro:GetHeight() or 0) + 4 then
            micro:SetPoint("BOTTOM", button, "TOP", 0, 2)
        else
            micro:SetPoint("TOP", button, "BOTTOM", 0, -2)
        end
    else
        local right, screen = button:GetRight(), UIParent:GetWidth()
        if right and screen and right + (micro:GetWidth() or 0) + 4 > screen * us / es then
            micro:SetPoint("RIGHT", button, "LEFT", -2, 0)
        else
            micro:SetPoint("LEFT", button, "RIGHT", 2, 0)
        end
    end
end

local function BuildMicro()
    -- (a child of the button: it takes the button's size setting with it)
    micro = CreateFrame("Frame", "JaseQoLMicroMenu", button)
    micro:SetFrameStrata("HIGH")   -- over the action bars
    micro:EnableMouse(true)
    UI.Surface(micro, 0.97)
    micro.btns = {}
    micro:Hide()
    -- stays while the mouse is on the button or the menu, and a moment after
    local away = 0
    micro:SetScript("OnUpdate", function(self, elapsed)
        local over = (self.IsMouseOver and self:IsMouseOver(6, -6, -6, 6)) or (button.IsMouseOver and button:IsMouseOver())
        if over then away = 0 return end
        away = away + (elapsed or 0)
        if away > 0.35 then self:Hide() end
    end)
    micro:SetScript("OnShow", function() away = 0 end)
end

local function ShowMicro()
    if not micro then BuildMicro() end
    micro:Show()
    Hub.UpdateMicro()
end

local function BuildButton()
    button = CreateFrame("Button", "JaseQoLButton", UIParent)
    button:SetSize(36, 36)
    button:SetFrameStrata("MEDIUM")
    button:SetClampedToScreen(true)
    button:SetMovable(true)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetScale(Micro().scale or 1)
    PlaceButton()
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ICON)
    icon:SetAllPoints()
    UI.Hover(button)
    button:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then OpenSettings() else Hub.Toggle() end
    end)
    button:SetScript("OnEnter", function(self)
        JQ.Try("JaseTools button menu", ShowMicro)
        Tooltip(self)
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- Dragging only starts once the mouse moves, so a click never nudges it.
    button:SetScript("OnDragStart", function(self)
        if micro then micro:Hide() end
        self:StartMoving()
    end)
    button:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePos()
    end)
end

-------------------------------------------------------------------------------
--  Minimap button (round, sits on the minimap's edge; drag to move round it)
-------------------------------------------------------------------------------
local mmButton

local function PlaceMinimapButton()
    local angle = math.rad(db.minimapAngle or 225)
    local radius = ((Minimap:GetWidth() or 140) / 2) + 6
    mmButton:ClearAllPoints()
    mmButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function BuildMinimapButton()
    if mmButton or not Minimap then return end
    mmButton = CreateFrame("Button", "JaseQoLMinimapButton", Minimap)
    mmButton:SetSize(30, 30)
    mmButton:SetFrameStrata("MEDIUM")
    mmButton:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 8)
    mmButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    mmButton:RegisterForDrag("LeftButton")
    local bg = mmButton:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(26, 26)
    bg:SetPoint("CENTER")
    bg:SetColorTexture(0, 0, 0, 0.6)
    local icon = mmButton:CreateTexture(nil, "ARTWORK")
    icon:SetSize(22, 22)
    icon:SetPoint("CENTER")
    icon:SetTexture(ICON)
    local hl = mmButton:CreateTexture(nil, "HIGHLIGHT")
    hl:SetSize(26, 26)
    hl:SetPoint("CENTER")
    hl:SetColorTexture(AR, AG, AB, 0.12)   -- (the same wash as UI.Hover, cut round)
    -- round it off
    if mmButton.CreateMaskTexture then
        for _, tex in ipairs({ bg, icon, hl }) do
            local m = mmButton:CreateMaskTexture()
            if m and tex.AddMaskTexture then
                m:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
                m:SetAllPoints(tex)
                tex:AddMaskTexture(m)
            end
        end
    end
    mmButton:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then OpenSettings() else Hub.Toggle() end
    end)
    mmButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("JaseTools", IR, IG, IB)
        GameTooltip:AddLine("Click: the JaseTools window", MR, MG, MB)
        GameTooltip:AddLine("Right-click: settings", MR, MG, MB)
        GameTooltip:AddLine("Drag: move it round the minimap", MR, MG, MB)
        GameTooltip:Show()
    end)
    mmButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
    mmButton:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            if not (mx and cx) then return end
            db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            PlaceMinimapButton()
        end)
    end)
    mmButton:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    PlaceMinimapButton()
end

-- Minimap addon menu (AddonCompartmentFunc in the toc)
function JaseQoL_OnAddonCompartmentClick(_, mouse)
    if mouse == "RightButton" then OpenSettings() else Hub.Toggle() end
end
function JaseQoL_OnAddonCompartmentEnter(_, frame) Tooltip(frame) end
function JaseQoL_OnAddonCompartmentLeave() GameTooltip:Hide() end

JQ.byKey[KEY].onLoad = function(enabled)
    DB()
    local boot = CreateFrame("Frame")
    boot:RegisterEvent("PLAYER_LOGIN")
    boot:SetScript("OnEvent", function()
        BuildButton()
        button:SetShown(JQ.IsEnabled(KEY))
        BuildMinimapButton()
        if mmButton then mmButton:SetShown(JQ.IsEnabled(MM_KEY)) end
    end)
end
-- Reset panel positions: the J button and the minimap button.
UI.OnResetPositions(function()
    DB()
    db.button, db.minimapAngle = nil, nil
    PlaceButton()
    if mmButton then PlaceMinimapButton() end
end)

-- /jt: Today.  /jplan: Plans.
SLASH_JASEQOLTODAY1 = "/jt"
SlashCmdList.JASEQOLTODAY = function()
    if Hub.byKey.home and not JQ.IsEnabled("home") then JQ.OffMessage("home") return end
    Hub.Show(Hub.byKey.home and "home" or (Landing() or "settings"))
end
SLASH_JASEQOLPLAN1 = "/jplan"
SlashCmdList.JASEQOLPLAN = function()
    if Hub.byKey.requests and JQ.IsEnabled("altRequest") then Hub.Show("requests") else JQ.OffMessage("altRequest") end
end

JQ.byKey[MM_KEY].onEnable = function() if mmButton then mmButton:Show() end end
JQ.byKey[MM_KEY].onDisable = function() if mmButton then mmButton:Hide() end end
JQ.byKey[KEY].onEnable = function() if button then button:Show() end end
JQ.byKey[KEY].onDisable = function() if button then button:Hide() end end
