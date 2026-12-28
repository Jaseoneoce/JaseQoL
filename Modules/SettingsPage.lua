-------------------------------------------------------------------------------
--  JaseTools: Settings page, and the Help page
--
--  The JaseTools window's Settings page, the only settings page:
--    * groups down the left, with how many of their switches are on
--    * the group's switches on the right: name, what it does, an on/off
--      switch; settings that only work with another one on sit indented under
--      it and are greyed out while it's off. A setting with a value (its
--      module has choice = { get, next }) gets a button showing the value
--      instead of a switch: a click moves to the next value
--    * a search box that looks through every switch (name, text, /jq key)
--    * "Reload UI" appears once a switch that needs a reload is changed
--  /jq, and a right-click on the J button or the minimap button, open it.
-------------------------------------------------------------------------------
local _, JQ = ...
local UI = JQ.UI
local AR, AG, AB = UI.Accent()
local IR, IG, IB = UI.RGB(UI.INK)
local MR, MG, MB = UI.RGB(UI.MUTED)

-- Groups of switches. An entry is a module key, or { key, { child keys } }:
-- children only work while their parent is on.
-- The first groups are the window's menu groups, in the menu's order.
local GROUPS = {
    { "Today", "The Today page: what to do on this character now", { "home" } },
    { "Gold", "Market, professions, selling, gold per hour and the auction house", {
        { "salesLedger", { "salesTooltip", "sellPlan", "sellPlanPanel", "marketToday" } },
        "profView", "mcRequest", "planConfirm", { "planSubMats", { "planMakeCheaper" } }, "craftProgress",
        { "goldTracker", { "goldPanel", "goldRunSay" } },
        "boeGuard", "ahCopperWarn" } },
    { "Alts", "Plans, Send mats, the alt inventory, crates and buff timers", {
        { "altTracker", { "altTooltip", "altInventory", "bankMail", "altRequest", "requestMini", "requestMiniAttach" } }, "questPlan",
        { "buffTimers", { "buffRested" } } } },
    { "Gear", "Wishlist and the Dungeon Journal", { "wishlist", "wishlistTracker", "djOverhaul", "djSkin" } },
    { "Panels", "The small panels and the buttons that open JaseTools", {
        { "handInCounter", { "handInRepBar" } }, "specSwap",
        { "hubButton", { "hubMenuDown", "hubButtonSize" } }, "minimapButton" } },
    { "JaseTools", "Error log and debug tools", { "errorNotify", "ahDebug" } },
    { "Look", "Window opacity, fading while you move and keyboard shortcuts", {
        "windowOpacity", { "fadeMoving", { "fadeMovingLevel" } }, "hubKeys" } },
    { "Quests", "Quest items and escorts", {
        "questItemGuard", "questBagCategory", { "escortGuard", { "escortAnnounce" } } } },
    { "Chat", "Chat tabs for new characters", { "chatSetup" } },
    { "Experience", "XP in chat and XP colours", {
        { "xpChat", { "xpBreakdown", "xpMissedRested", "xpMissedFood" } }, "xpLevelColor" } },
    { "Combat", "HoT and DoT forecast, the combat log and your character's outline", {
        { "tickForecast", { "tickHots", "tickDots", "tickSkull", "tickUnitFrames", "tickGroupFrames", "tickNameplates" } },
        { "autoCombatLog", { "autoLogRaids", "autoLogDungeons", "autoLogNotify" } }, "selfOutline" } },
    { "Exploring", "Legacy Challenges and the map", {
        { "exploreWaypoints", { "exploreShowZone", "exploreShowAll" } } } },
    { "Skins", "The Ledger look for other addons, and extras for EllesmereUI", { "mcSkin", "gosSkin", "clockZones" } },
}
local SLASH = {
    home = "/jt", salesLedger = "/jmarket", altRequest = "/jplan",
    djOverhaul = "/jdj", altInventory = "/jinv", bankMail = "/jmats", ahDebug = "/jahlog", errorNotify = "/jq errors",
    handInCounter = "/jhandin", specSwap = "/jspec", chatSetup = "/jchat", buffTimers = "/jbuff", wishlist = "/jwish", profView = "/jprof", goldTracker = "/jgold",
}

-- Switches whose feature has a window or panel: the row gets an Open button
-- (a page of the JaseTools window, or a panel shown if it is hidden).
local OPENS = {
    home = "home",
    djOverhaul = "journal", wishlist = "wishlist", altInventory = "inventory", bankMail = "mats", buffTimers = "buffs",
    altRequest = "requests", salesLedger = "market", errorNotify = "errors",
    handInCounter = "handInPanel", specSwap = "specSwapPanel", goldTracker = "gold",
}
local function OpenFor(key)
    local target = OPENS[key]
    local tab = target and JQ.Hub.byKey[target]
    if not tab then return end
    if tab.on then
        -- a panel: show it (a click on one already showing would hide it)
        local ok, up = pcall(tab.on)
        if ok and up then return end
    end
    JQ.Hub.Show(target)
end

-- Switches that only work with another one on, though they sit in a different
-- group from it (a module can also say so itself: needs = "key"). They are
-- greyed out and say "needs ..." while that one is off, like indented children.
local NEEDS = {
    planConfirm = "altRequest", planSubMats = "altRequest", craftProgress = "altRequest", mcRequest = "altRequest",
    profView = "altRequest", questPlan = "altRequest", wishlistTracker = "wishlist",
    requestMini = "altRequest",   -- (it sits beside Request mats from alts, under Alt tracking)
    requestMiniAttach = "requestMini",
}
local PARENT = {}   -- child key -> the switch it is indented under
for _, g in ipairs(GROUPS) do
    for _, entry in ipairs(g[3]) do
        if type(entry) == "table" then
            for _, ck in ipairs(entry[2]) do PARENT[ck] = entry[1] end
        end
    end
end

local win, db
local reloadPending = false
local ROW_H, SIDE_W, GROUP_H = 54, 206, 34

-------------------------------------------------------------------------------
--  The rows: each group's switches, children right after their parent
-------------------------------------------------------------------------------
local placed = {}   -- keys that have a group

local function GroupRows(g)
    local rows = {}
    for _, entry in ipairs(g[3]) do
        local key, children = entry, nil
        if type(entry) == "table" then key, children = entry[1], entry[2] end
        local spec = JQ.byKey[key]
        if spec then
            rows[#rows + 1] = { spec = spec }
            placed[key] = true
            for _, ck in ipairs(children or {}) do
                local cspec = JQ.byKey[ck]
                if cspec then
                    rows[#rows + 1] = { spec = cspec, parent = key }
                    placed[ck] = true
                end
            end
        end
    end
    return rows
end

-- All groups, plus "More" for any switch not given a group yet. Every group is
-- always listed: one whose switches didn't load says so instead of vanishing.
local function AllGroups()
    local out = {}
    for _, g in ipairs(GROUPS) do
        out[#out + 1] = { name = g[1], blurb = g[2], rows = GroupRows(g) }
    end
    local extra = {}
    for _, spec in ipairs(JQ.modules) do
        if not placed[spec.key] then extra[#extra + 1] = { spec = spec } end
    end
    if #extra > 0 then out[#out + 1] = { name = "More", blurb = "Everything else", rows = extra } end
    return out
end

-- The switch (its key) that has to be on before this one does anything, if
-- it is off: the one it is indented under, the one it needs, or one of theirs.
local function Unmet(key, depth)
    depth = depth or 0
    if depth > 6 then return nil end
    local spec = JQ.byKey[key]
    local deps = {}
    if PARENT[key] then deps[#deps + 1] = PARENT[key] end
    if NEEDS[key] then deps[#deps + 1] = NEEDS[key] end
    if spec and type(spec.needs) == "string" then deps[#deps + 1] = spec.needs end
    for _, dep in ipairs(deps) do
        if JQ.byKey[dep] then
            if not JQ.IsEnabled(dep) then return dep end
            local further = Unmet(dep, depth + 1)
            if further then return further end
        end
    end
    return nil
end

local function Blocked(row) return row.spec and Unmet(row.spec.key) or nil end

local function CountOn(rows)
    local on, total = 0, 0
    for _, r in ipairs(rows) do
        if not r.spec.choice then     -- (a value, not a switch)
            total = total + 1
            if JQ.IsEnabled(r.spec.key) and not Blocked(r) then on = on + 1 end
        end
    end
    return on, total
end

local function Matches(spec, needle)
    if needle == "" then return true end
    return (spec.label or ""):lower():find(needle, 1, true)
        or (spec.description or ""):lower():find(needle, 1, true)
        or (spec.longDescription or ""):lower():find(needle, 1, true)
        or spec.key:lower():find(needle, 1, true)
end

-------------------------------------------------------------------------------
--  An on/off switch: a block with a knob in it. On is amber with the knob at
--  the right, off is greyed with the knob at the left. No outline.
-------------------------------------------------------------------------------
local function Switch(parent)
    local s = CreateFrame("Button", nil, parent)
    s:SetSize(40, 20)
    s.track = s:CreateTexture(nil, "BACKGROUND")
    s.track:SetAllPoints()
    s.track:SetColorTexture(UI.RGB(UI.DIM, 1))
    s.knob = s:CreateTexture(nil, "ARTWORK")
    s.knob:SetSize(14, 14)
    s.knob:SetColorTexture(UI.RGB(UI.BG, 1))
    UI.Hover(s)
    function s:SetState(on, blocked)
        self.knob:ClearAllPoints()
        if on then
            self.track:SetColorTexture(AR, AG, AB, blocked and 0.35 or 1)
            self.knob:SetPoint("RIGHT", -3, 0)
        else
            self.track:SetColorTexture(UI.RGB(UI.DIM, 1))
            self.knob:SetPoint("LEFT", 3, 0)
        end
        self.knob:SetAlpha(blocked and 0.4 or 1)
        self:SetAlpha(blocked and 0.6 or 1)
    end
    return s
end

-------------------------------------------------------------------------------
--  Tooltip
-------------------------------------------------------------------------------
local function RowTooltip(row)
    local spec = row.spec
    if not spec then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText(spec.label, IR, IG, IB)
    -- the row shows the short text; the tooltip has the whole story
    GameTooltip:AddLine(spec.longDescription or spec.description or "", IR, IG, IB, true)
    local unmet = Blocked(row)
    if unmet then
        local p = JQ.byKey[unmet]
        GameTooltip:AddLine("Needs " .. (p and p.label or unmet) .. " switched on.", UI.BAD_RGB[1], UI.BAD_RGB[2], UI.BAD_RGB[3], true)
    end
    if SLASH[spec.key] then GameTooltip:AddLine("Open with " .. SLASH[spec.key], MR, MG, MB) end
    if spec.needsReload then GameTooltip:AddLine("Changes after /reload.", UI.RGB(UI.WARN_RGB)) end
    GameTooltip:AddLine((spec.choice and "Next value: /jq " or "Toggle: /jq ") .. spec.key, UI.RGB(UI.DIM))
    GameTooltip:Show()
end

local function Toggle(row)
    local spec = row.spec
    if not spec then return end
    local unmet = Blocked(row)
    -- (a switch that is on can always be switched off, whatever it is waiting for)
    if unmet and (spec.choice or not JQ.IsEnabled(spec.key)) then
        local parent = JQ.byKey and JQ.byKey[unmet]
        JQ.Print(("%s needs %s switched on first."):format(spec.label or spec.key, parent and parent.label or unmet))
        return
    end
    if spec.choice then
        JQ.Try(spec.key .. " (next value)", spec.choice.next)
        win:Refresh()
        return
    end
    JQ.SetEnabled(spec.key, not JQ.IsEnabled(spec.key))
    if spec.needsReload then reloadPending = true end
    win:Refresh()
end

-------------------------------------------------------------------------------
--  Window
-------------------------------------------------------------------------------
local function Build()
    JaseQoLDB.settingsWin = JaseQoLDB.settingsWin or {}
    db = JaseQoLDB.settingsWin
    win = JQ.Hub.Page("settings", "JaseQoLSettings", "Settings")

    -- top bar: search, how many are on, Reload UI
    win.search = UI.SearchBox(win, "Search all settings", function() win:Refresh() end)
    win.search:SetPoint("TOPLEFT", 10, -32)
    win.search:SetWidth(SIDE_W + 70)

    win.reload = UI.Button(win, "Reload UI", 100, 22)
    win.reload:SetPoint("TOPRIGHT", -12, -31)
    win.reload:SetScript("OnClick", function() ReloadUI() end)
    win.reload:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Reload UI", IR, IG, IB)
        GameTooltip:AddLine("Some of the switches you changed only take effect after a reload.", IR, IG, IB, true)
        GameTooltip:Show()
    end)
    win.reload:SetScript("OnLeave", UI.HideTip)
    win.reload:Hide()

    win.reset = UI.Button(win, "Reset panel positions", 160, 22)
    win.reset:SetPoint("LEFT", win.search, "RIGHT", 10, 0)
    win.reset:SetScript("OnClick", function() UI.ResetPositions() end)
    win.reset:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Reset panel positions", IR, IG, IB)
        GameTooltip:AddLine("Puts every JaseTools button and panel you can drag back where a new install has it.", IR, IG, IB, true)
        GameTooltip:Show()
    end)
    win.reset:SetScript("OnLeave", UI.HideTip)

    win.summary = UI.Text(win, 11, MR, MG, MB, "RIGHT")
    win.summary:SetPoint("RIGHT", win.reload, "LEFT", -12, 0)
    -- (how many are on is the first of the figures now)
    win.summary:Hide()

    -- how many switches are on, off and waiting, large, across the top
    win.figures = UI.Figures(win, 12, -62, 4, 180)

    -- left: the groups
    local side = UI.Panel(win)
    side:SetPoint("TOPLEFT", 10, -60 - UI.FIGURES_H - 8)
    side:SetPoint("BOTTOMLEFT", 10, 10)
    side:SetWidth(SIDE_W)
    win.groupButtons = {}
    local function GroupButton(i)
        local b = win.groupButtons[i]
        if b then return b end
        b = CreateFrame("Button", nil, side)
        b.bg = UI.Fill(b, AR, AG, AB, 0)   -- the group picked is the inverted block
        UI.Hover(b)
        b.name = UI.Text(b, 12)
        b.name:SetPoint("LEFT", 12, 0)
        b.count = UI.Text(b, 10, MR, MG, MB, "RIGHT")
        b.count:SetPoint("RIGHT", -10, 0)
        b.name:SetPoint("RIGHT", b.count, "LEFT", -6, 0)
        b:SetScript("OnClick", function(self)
            db.group = self.groupName
            win.search:SetText("")
            win.search:ClearFocus()
            win:Refresh()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.groupName, IR, IG, IB)
            if self.blurb then GameTooltip:AddLine(self.blurb, IR, IG, IB, true) end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", UI.HideTip)
        win.groupButtons[i] = b
        return b
    end
    -- a short window squeezes the groups so none is ever cut off
    win.side = side
    side:SetScript("OnSizeChanged", function() if win.Refresh then win:Refresh() end end)

    -- right: the switches
    local main = UI.Panel(win)
    main:SetPoint("TOPLEFT", side, "TOPRIGHT", 8, 0)
    main:SetPoint("BOTTOMRIGHT", -10, 10)
    win.heading = UI.Heading(main, nil, 14)
    win.heading:SetPoint("TOPLEFT", 12, -10)
    win.blurb = UI.Text(main, 11, MR, MG, MB)
    win.blurb:SetPoint("LEFT", win.heading, "RIGHT", 10, 0)
    win.blurb:SetPoint("RIGHT", main, "RIGHT", -12, 0)
    local rule = main:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
    rule:SetPoint("TOPLEFT", 8, -32); rule:SetPoint("TOPRIGHT", -8, -32); rule:SetHeight(1)

    win.list = UI.List(main, ROW_H, function(L)
        -- The row itself only shows its tooltip. What toggles: the name (it
        -- lights up under the mouse) and the switch. The description is for
        -- reading: a click on it changes nothing.
        local row = CreateFrame("Frame", nil, L)
        row:EnableMouse(true)
        row.hit = CreateFrame("Button", nil, row)
        UI.Hover(row.hit)
        row.hit.row = row
        row.hit:SetScript("OnClick", function(self) Toggle(self.row) end)
        row.hit:SetScript("OnEnter", function(self) RowTooltip(self.row) end)
        row.hit:SetScript("OnLeave", UI.HideTip)
        -- group heading (search results)
        row.head = UI.Text(row, 13)
        row.head:SetPoint("BOTTOMLEFT", 10, 8)
        -- a switch
        row.guide = row:CreateTexture(nil, "ARTWORK")
        row.guide:SetColorTexture(UI.RGB(UI.RULE, 1))
        row.guide:SetWidth(2)
        row.guide:SetPoint("TOPLEFT", 20, 0)
        row.guide:SetPoint("BOTTOMLEFT", 20, 0)
        row.switch = Switch(row)
        row.switch:SetPoint("RIGHT", -14, 0)
        row.switch.row = row
        row.switch:SetScript("OnClick", function(self) Toggle(self.row) end)
        row.switch:SetScript("OnEnter", function(self) RowTooltip(self.row) end)
        row.switch:SetScript("OnLeave", UI.HideTip)
        -- a setting with a value: the value, on a button
        row.value = UI.Button(row, "", 60, 20)
        row.value:SetPoint("RIGHT", -14, 0)
        row.value.row = row
        row.value:SetScript("OnClick", function(self) Toggle(self.row) end)
        row.value:SetScript("OnEnter", function(self) RowTooltip(self.row) end)
        row.value:SetScript("OnLeave", UI.HideTip)
        -- its window or panel, one click away
        row.open = UI.Button(row, "Open", 48, 20)
        row.open:SetPoint("RIGHT", row.switch, "LEFT", -10, 0)
        row.open.row = row
        row.open:SetScript("OnClick", function(self)
            local spec = self.row.spec
            if spec then JQ.Try("settings: open " .. spec.key, OpenFor, spec.key) end
        end)
        row.open:SetScript("OnEnter", function(self)
            local spec = self.row.spec
            if not spec then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Open " .. spec.label, IR, IG, IB)
            GameTooltip:Show()
        end)
        row.open:SetScript("OnLeave", UI.HideTip)
        row.tag = UI.Text(row, 10, MR, MG, MB, "RIGHT")
        row.label = UI.Text(row, 13)
        row.desc = UI.Text(row, 11, MR, MG, MB)
        row.desc:SetWordWrap(true)
        if row.desc.SetMaxLines then row.desc:SetMaxLines(2) end
        row.desc:SetJustifyV("TOP")
        -- (the list draws the rule under each row)
        row:SetScript("OnEnter", RowTooltip)
        row:SetScript("OnLeave", UI.HideTip)
        return row
    end, function(row, d)
        row.spec, row.parent = d.spec, d.parent
        -- a heading carries the strong line, the switches under it a faint one
        if row.rule then
            if d.header then row.rule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
            else row.rule:SetColorTexture(UI.RGB(UI.RULE, 0.35)) end
        end
        if d.header or d.note then
            UI.SetFont(row.head, d.note and 11 or 13)
            row.head:SetText(d.note and UI.Color(UI.WARN, d.note)
                or ("|cff%s%s|r"):format(UI.AccentHex(), d.header:upper()))
            row.head:Show(); row.hit:Hide(); row.open:Hide(); row.guide:Hide()
            row.switch:Hide(); row.value:Hide(); row.tag:Hide(); row.label:Hide(); row.desc:Hide()
            return
        end
        row.head:Hide(); row.hit:Show()
        local choice = d.spec.choice
        row.switch:SetShown(not choice); row.value:SetShown(choice ~= nil)
        row.label:Show(); row.desc:Show(); row.tag:Show()
        local x = d.parent and 34 or 14
        row.guide:SetShown(d.parent ~= nil)
        local blocked = Blocked(d)
        local on = choice ~= nil or JQ.IsEnabled(d.spec.key)
        local lit = on and not blocked
        -- Open: only while the feature is on (its window is there to open)
        local opens = lit and not choice and OPENS[d.spec.key] ~= nil and JQ.Hub.byKey[OPENS[d.spec.key]] ~= nil
        row.open:SetShown(opens)
        local edge = opens and row.open or row.switch
        row.tag:ClearAllPoints()
        row.tag:SetPoint("RIGHT", edge, "LEFT", -12, 0)
        row.label:ClearAllPoints()
        row.label:SetPoint("TOPLEFT", x, -8)
        row.label:SetPoint("RIGHT", row.tag, "LEFT", -10, 0)
        row.desc:ClearAllPoints()
        row.desc:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -3)
        -- (stops short of the slash command, never under it)
        row.desc:SetPoint("RIGHT", row.tag, "LEFT", -10, 0)
        row.desc:SetHeight(28)
        if choice then
            local ok, v = pcall(choice.get)
            row.value.text:SetText(ok and tostring(v or "") or "?")
            row.value:SetEnabledLook(not blocked)
        end
        UI.SetFont(row.label, d.parent and 12 or 13)
        row.label:SetText(d.spec.label)
        -- the part that toggles: as wide as the name
        row.hit:ClearAllPoints()
        row.hit:SetPoint("TOPLEFT", x - 6, -4)
        row.hit:SetSize(math.max(40, (row.label:GetStringWidth() or 0) + 12), 22)
        row.label:SetTextColor(UI.RGB(lit and UI.INK or UI.DIM))
        row.desc:SetText(d.spec.description or "")
        row.desc:SetAlpha(blocked and 0.45 or 1)
        row.switch:SetState(on, blocked)
        if blocked then
            -- what has to be switched on first
            local p = JQ.byKey[blocked]
            row.tag:SetText("needs " .. (p and p.label or blocked))
            row.tag:SetTextColor(UI.RGB(UI.BAD_RGB))
        else
            row.tag:SetText(d.spec.needsReload and "reload" or (SLASH[d.spec.key] or ""))
            row.tag:SetTextColor(UI.RGB(d.spec.needsReload and UI.WARN_RGB or UI.MUTED))
        end
    end)
    win.list:SetPoint("TOPLEFT", 4, -38)
    win.list:SetPoint("BOTTOMRIGHT", -4, 4)

    function win:Refresh()
        if not self:IsShown() then return end
        self.reload:SetShown(reloadPending)
        local groups = AllGroups()
        local needle = self.search:Needle()

        -- summary
        local on, total = 0, 0
        for _, g in ipairs(groups) do
            local a, b = CountOn(g.rows)
            on, total = on + a, total + b
        end
        self.summary:SetText(("%d of %d switched on"):format(on, total))
        -- (switched on itself, but the switch it needs is off)
        local waiting = 0
        for _, g in ipairs(groups) do
            for _, r in ipairs(g.rows) do
                if not r.spec.choice and JQ.IsEnabled(r.spec.key) and Blocked(r) then waiting = waiting + 1 end
            end
        end

        -- the selected group (first one by default)
        local current
        for _, g in ipairs(groups) do if g.name == db.group then current = g end end
        current = current or groups[1]
        if current then db.group = current.name end

        -- sidebar
        local sideH = self.side:GetHeight() or 0
        local gh = GROUP_H
        if sideH > 0 and #groups > 0 then
            gh = math.max(16, math.min(GROUP_H, math.floor((sideH - 4) / #groups)))
        end
        for i, g in ipairs(groups) do
            local b = GroupButton(i)
            b:SetHeight(gh)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", 2, -2 - (i - 1) * gh)
            b:SetPoint("TOPRIGHT", -2, -2 - (i - 1) * gh)
            b.groupName, b.blurb = g.name, g.blurb
            b.name:SetText(g.name)
            local a, n = CountOn(g.rows)
            b.count:SetText(a .. "/" .. n)
            local sel = needle == "" and g == current
            b.bg:SetVertexColor(AR, AG, AB, sel and 1 or 0)
            UI.InvertText(b.name, sel)
            UI.InvertText(b.count, sel, MR, MG, MB)
            b:Show()
        end
        for i = #groups + 1, #self.groupButtons do self.groupButtons[i]:Hide() end

        -- main list: the group, or search results across every group
        local items = {}
        local last      -- the last figure: the group shown, or what the search found
        if needle ~= "" then
            local hits = 0
            for _, g in ipairs(groups) do
                local found = {}
                for _, r in ipairs(g.rows) do
                    if Matches(r.spec, needle) then found[#found + 1] = r end
                end
                if #found > 0 then
                    items[#items + 1] = { header = g.name }
                    for _, r in ipairs(found) do items[#items + 1] = r end
                    hits = hits + #found
                end
            end
            self.heading:SetText("Search")
            self.blurb:SetText(hits == 0 and "Nothing matches." or (hits .. " found"))
            last = { tostring(hits), "found by the search" }
        elseif current then
            for _, r in ipairs(current.rows) do items[#items + 1] = r end
            if #items == 0 then
                items[1] = { note = "These didn't load. Quit the game fully and start it again." }
            end
            self.heading:SetText(current.name)
            self.blurb:SetText(current.blurb or "")
            local a, n = CountOn(current.rows)
            if n > 0 then last = { a .. "/" .. n, "on in " .. tostring(current.name) } end
        end
        local figures = { { tostring(on), "switched on" }, { tostring(total - on), "switched off" },
            { waiting > 0 and UI.Color(UI.WARN, waiting) or "0", "waiting on another switch" } }
        figures[#figures + 1] = last
        self.figures:Set(figures)
        self.list:SetItems(items, true)
    end
    win:SetScript("OnShow", function(self) self:Refresh() end)
    JQ.Hub.Attach(win, "settings")
end

JQ.Hub.Register({
    key = "settings", label = "Settings", group = "JaseTools", order = 10,
    frame = function() return win end,
    open = function()
        if not win then Build() end
        return win
    end,
})

function JQ.OpenSettings() JQ.Hub.Show("settings") end

-------------------------------------------------------------------------------
--  Help page: every slash command, Reset panel positions, what's new
-------------------------------------------------------------------------------
local help
local function BuildHelp()
    help = JQ.Hub.Page("help", "JaseQoLHelp", "Help")
    -- the version, the commands and the switches, large, across the top
    help.figures = UI.Figures(help, 12, -34, 3, 180)
    -- (no rule of its own along the top: each section's heading has one)
    local panel = CreateFrame("Frame", nil, help)
    panel:SetPoint("TOPLEFT", 10, -32 - UI.FIGURES_H - 8)
    panel:SetPoint("BOTTOMRIGHT", -10, 10)
    -- a section: its heading in amber capitals, a rule beneath
    local function Section(text, w)
        local h = UI.Heading(panel, text, 13)
        local line = panel:CreateTexture(nil, "ARTWORK")
        line:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
        line:SetHeight(1)
        line:SetPoint("TOPLEFT", h, "BOTTOMLEFT", 0, -5)
        if w then line:SetWidth(w) else line:SetPoint("RIGHT", panel, "RIGHT", -12, 0) end
        h.line = line
        return h
    end
    local head = Section("Slash commands", 418)
    head:SetPoint("TOPLEFT", 12, -10)
    help.cmds = UI.Text(panel, 12, AR, AG, AB)
    help.cmds:SetPoint("TOPLEFT", 12, -38)
    help.cmds:SetWidth(110)
    help.cmds:SetJustifyV("TOP")
    help.what = UI.Text(panel, 12)
    help.what:SetPoint("TOPLEFT", 130, -38)
    help.what:SetWidth(300)
    help.what:SetJustifyV("TOP")
    if help.cmds.SetSpacing then help.cmds:SetSpacing(3); help.what:SetSpacing(3) end

    local phead = Section("Panels", 418)
    phead:SetPoint("TOPLEFT", help.cmds, "BOTTOMLEFT", 0, -24)
    help.reset = UI.Button(panel, "Reset panel positions", 170, 24)
    help.reset:SetPoint("TOPLEFT", phead, "BOTTOMLEFT", 0, -16)
    help.reset:SetScript("OnClick", function() UI.ResetPositions() end)
    help.resetNote = UI.Text(panel, 11, MR, MG, MB)
    help.resetNote:SetPoint("LEFT", help.reset, "RIGHT", 10, 0)
    help.resetNote:SetText("Puts every button and panel you can drag back where it started.")

    -- what's new: on the right, so a long list of commands never pushes it off
    help.newHead = Section("What's new")
    help.newHead:SetPoint("TOPLEFT", 460, -10)
    help.news = UI.Text(panel, 12)
    help.news:SetPoint("TOPLEFT", help.newHead, "BOTTOMLEFT", 0, -15)
    help.news:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -12, 10)
    help.news:SetWordWrap(true)
    help.news:SetJustifyV("TOP")
    if help.news.SetSpacing then help.news:SetSpacing(3) end

    function help:Refresh()
        local cmds = {}
        for cmd in pairs(JQ.Slash or {}) do cmds[#cmds + 1] = cmd end
        table.sort(cmds)
        local what = {}
        for i, cmd in ipairs(cmds) do what[i] = tostring(JQ.Slash[cmd]) end
        self.cmds:SetText(table.concat(cmds, "\n"))
        self.what:SetText(table.concat(what, "\n"))
        local news = type(JQ.WHATS_NEW) == "string" and JQ.WHATS_NEW or ""
        self.newHead:SetShown(news ~= "")
        self.newHead.line:SetShown(news ~= "")
        self.news:SetShown(news ~= "")
        self.news:SetText(news)
        -- the figures: the version installed, how many commands, how many switches are on
        local figures = {}
        local okv, version = pcall(function()
            return C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("JaseQoL", "Version")
        end)
        if okv and type(version) == "string" and version ~= "" then figures[#figures + 1] = { version, "version installed" } end
        figures[#figures + 1] = { tostring(#cmds), #cmds == 1 and "slash command" or "slash commands" }
        local on, total = 0, 0
        for _, g in ipairs(AllGroups()) do
            local a, b = CountOn(g.rows)
            on, total = on + a, total + b
        end
        if total > 0 then figures[#figures + 1] = { on .. "/" .. total, "switches on" } end
        self.figures:Set(figures)
    end
    help:SetScript("OnShow", function(self) self:Refresh() end)
    JQ.Hub.Attach(help, "help")
end

JQ.Hub.Register({
    key = "help", label = "Help", group = "JaseTools", order = 20,
    frame = function() return help end,
    open = function()
        if not help then BuildHelp() end
        return help
    end,
})

-- Changes made elsewhere (/jq) show here too.
local origApply = JQ.ApplyChange
function JQ.ApplyChange(key, value)
    origApply(key, value)
    local spec = JQ.byKey[key]
    if spec and spec.needsReload then reloadPending = true end
    if win and win:IsShown() then win:Refresh() end
end

-- for tests
JQ._Settings = { AllGroups = AllGroups, Matches = Matches }
