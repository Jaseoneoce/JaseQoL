-------------------------------------------------------------------------------
--  JaseTools: Alt inventory page  (/jinv)
--
--  Every item on your characters on this realm in one list: icon, name, the
--  total, and who has how many (bags / bank / mail). Search box, a chip per
--  character to narrow it to some of them, and Bags / Bank / Mail chips.
--  Uses the data Alt tracking records.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "altInventory"

JQ.AddModule({
    key = KEY,
    label = "Alt inventory page",
    description = "One list of every item on all your characters, with search and filters (/jinv). Needs Alt tracking.",
    longDescription = "A page listing every item on all your characters on this realm, with search and per-character filters. /jinv opens it. Needs Alt tracking.",
    default = true,
})

local UI = JQ.UI
local win, state
local ROW_H = 30

-- What one of an item sells for at the auction house, by the last scan
-- JaseTools can read (Auctionator or Mastercraft); nil when there is none.
-- Remembered for a minute: the list is redrawn often.
local prices, pricedAt = {}, 0
local function PriceOf(id)
    local now = GetTime()
    if now - pricedAt > 60 then prices, pricedAt = {}, now end
    local p = prices[id]
    if p == nil then
        p = false
        if JQ.CostToBuy then
            local ok, cost = pcall(JQ.CostToBuy, id, 1)
            if ok and type(cost) == "number" and cost > 0 then p = cost end
        end
        prices[id] = p
    end
    return p or nil
end

local function Money(c) return UI.Money(c) end

-- Can an item be asked from the alts here? (Request mats from alts is on.)
local function CanAsk()
    return JQ.IsEnabled("altRequest") and JQ.Requests ~= nil and JQ.Requests.AddRequest ~= nil and JQ.Alts ~= nil
end

-- Right-click on a row: plan some of it from the alts to this character.
local function AskFor(d)
    if not (d and d.id and CanAsk()) then return end
    local me = JQ.Alts.MyName()
    if not me then return end
    local R = JQ.Requests
    local others = 0
    for name, n in pairs(d.per or {}) do
        if name ~= me then others = others + n end
    end
    if others <= 0 then
        JQ.Print(("%s: no other character shown here has any."):format(d.name or "That item"))
        return
    end
    if R.IsVendor and R.IsVendor(d.id) then
        JQ.Print(("%s is sold by vendors: plans never ask alts for those."):format(d.name or "That item"))
        return
    end
    UI.AskNumber(("Send how many %s to this character?\n(your alts have %d)"):format(d.name or "of these", others), others, function(n)
        R.AddRequest(me, { [d.id] = n }, ("Item: %s x%d"):format(d.name or ("item " .. d.id), n))
        JQ.Print(("Planned %d %s from your alts. The Plans page has the steps."):format(n, d.name or "items"))
        if R.Refresh then R.Refresh() end
    end, others)
end

local function Build()
    state = JaseQoLDB.altInventory or {}
    JaseQoLDB.altInventory = state
    state.places = state.places or { bags = true, bank = true, mail = true }
    state.only = state.only or {}
    state.sort = state.sort or {}   -- { key = "name" / "who" / "total", rev = bool }: the heading clicked

    win = JQ.Hub.Page("inventory", "JaseQoLAltInventory", "Inventory")

    -- the figures for what is listed, large, across the top
    win.figures = UI.Figures(win, 12, -34, 4)
    local top = -34 - UI.FIGURES_H - 8

    win.search = UI.SearchBox(win, "Search items", function() win:Refresh() end)
    win.search:SetPoint("TOPLEFT", 10, top)
    win.search:SetPoint("TOPRIGHT", -10, top)

    -- Character chips (multi-select; none selected = everyone)
    win.chipBar = CreateFrame("Frame", nil, win)
    win.chipBar:SetPoint("TOPLEFT", win.search, "BOTTOMLEFT", 0, -8)
    win.chipBar:SetPoint("TOPRIGHT", win.search, "BOTTOMRIGHT", 0, -8)
    win.chipBar:SetHeight(22)
    win.chips = {}

    -- Place chips
    win.placeBar = CreateFrame("Frame", nil, win)
    win.placeBar:SetPoint("TOPLEFT", win.chipBar, "BOTTOMLEFT", 0, -6)
    win.placeBar:SetPoint("TOPRIGHT", win.chipBar, "BOTTOMRIGHT", 0, -6)
    win.placeBar:SetHeight(22)
    local prev
    for _, p in ipairs({ { "bags", "Bags" }, { "bank", "Bank" }, { "mail", "Mail" } }) do
        local b = UI.Button(win.placeBar, p[2], 64, 22)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("LEFT") end
        b.key = p[1]
        b:SetScript("OnClick", function(self)
            state.places[self.key] = not state.places[self.key]
            win:Refresh()
        end)
        win["place_" .. p[1]] = b
        prev = b
    end
    win.summary = UI.Text(win.placeBar, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "RIGHT")
    win.summary:SetPoint("RIGHT")

    -- Column headings: each sorts the list on click
    local head = CreateFrame("Frame", nil, win)
    head:SetPoint("TOPLEFT", win.placeBar, "BOTTOMLEFT", 0, -8)
    head:SetPoint("TOPRIGHT", win.placeBar, "BOTTOMRIGHT", 0, -8)
    head:SetHeight(16)
    win.heads = {}
    local function Sorted()
        for _, h in ipairs(win.heads) do h:Update() end
        win.list.offset = 0
        win:Refresh()
    end
    local hName = UI.SortHeading(head, "Item", "name", state.sort, Sorted)
    hName:SetPoint("LEFT", 40, 0)
    hName:SetWidth(220)
    local hWho = UI.SortHeading(head, "Who has it", "who", state.sort, Sorted)
    hWho:SetPoint("LEFT", 270, 0)
    hWho:SetWidth(160)
    local hTotal = UI.SortHeading(head, "Total", "total", state.sort, Sorted, "RIGHT")
    hTotal:SetPoint("RIGHT", -24, 0)
    hTotal:SetWidth(60)
    -- what the lot sells for (only while an auction scan gives prices)
    local hWorth = UI.SortHeading(head, "Worth", "worth", state.sort, Sorted, "RIGHT")
    hWorth:SetPoint("RIGHT", -94, 0)
    hWorth:SetWidth(90)
    hWorth:Hide()
    win.worthHead = hWorth
    win.heads = { hName, hWho, hWorth, hTotal }

    local panel = UI.Panel(win)
    panel:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
    panel:SetPoint("BOTTOMRIGHT", -10, 10)
    -- (the line under the column headings is the strong one, the lines between rows faint)
    UI.Rule(panel, "TOP", 1, "ARTWORK"):SetColorTexture(UI.RGB(UI.MUTED, 0.8))

    -- shown when the list is empty: what to do about it
    win.empty = UI.Text(panel, 12, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "CENTER")
    win.empty:SetPoint("LEFT", 40, 0)
    win.empty:SetPoint("RIGHT", -40, 0)
    win.empty:SetWordWrap(true)
    win.empty:Hide()

    win.list = UI.List(panel, ROW_H, function(L)
        local row = CreateFrame("Button", nil, L)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        UI.Hover(row)
        row.stripe = UI.Fill(row, UI.INK[1], UI.INK[2], UI.INK[3], 0.03)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetPoint("LEFT", 6, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.total = UI.Text(row, 13, nil, nil, nil, "RIGHT")
        row.total:SetPoint("RIGHT", -10, 0)
        row.total:SetWidth(60)
        row.name = UI.Text(row, 12)
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
        row.name:SetWidth(220)
        row.worth = UI.Text(row, 11, nil, nil, nil, "RIGHT")
        row.worth:SetPoint("RIGHT", row.total, "LEFT", -10, 0)
        row.worth:SetWidth(90)
        row.who = UI.Text(row, 11)
        row.who:SetPoint("LEFT", row.name, "RIGHT", 10, 0)
        row.who:SetPoint("RIGHT", row.total, "LEFT", -10, 0)
        row:SetScript("OnEnter", function(self)
            UI.ItemEnter(self)
            local d = self.data
            if not (d and GameTooltip:IsOwned(self)) then return end
            -- everyone who has it (the column cuts a long list short); not
            -- twice when Alt counts on item tooltips already lists them
            if not (JQ.IsEnabled("altTracker") and JQ.IsEnabled("altTooltip")) then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Who has it", UI.Accent())
                for _, w in ipairs(d.holders or {}) do
                    GameTooltip:AddDoubleLine(("|cff%s%s|r"):format(w.hex, w.display), tostring(w.n), UI.INK[1], UI.INK[2], UI.INK[3], UI.INK[1], UI.INK[2], UI.INK[3])
                end
            end
            if d.worth then
                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine("Worth, by the last auction scan", Money(d.worth), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3])
            end
            if CanAsk() then
                GameTooltip:AddLine("Right-click: send some to this character.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", UI.HideTip)
        row:SetScript("OnClick", function(self, mouse)
            if mouse == "RightButton" then
                JQ.Try("alt inventory: send to this character", AskFor, self.data)
            else
                UI.ItemClick(self)
            end
        end)
        return row
    end, function(row, d, i)
        row.itemID, row.data = d.id, d
        row.stripe:SetShown(i % 2 == 0)
        if row.rule then row.rule:SetColorTexture(UI.RGB(UI.RULE, 0.35)) end
        -- the Worth column is there only while something has a price
        local showWorth = win.showWorth
        row.worth:SetShown(showWorth)
        row.worth:SetText(d.worth and Money(d.worth) or "")
        row.who:SetPoint("RIGHT", showWorth and row.worth or row.total, "LEFT", -10, 0)
        row.icon:SetTexture(UI.ItemIcon(d.id))
        row.name:SetText(d.name)
        row.name:SetTextColor(UI.QualityColor(d.q))
        row.total:SetText(d.total)
        row.who:SetText(d.who)
    end)
    win.list:SetPoint("TOPLEFT", 4, -4)
    win.list:SetPoint("BOTTOMRIGHT", -4, 4)

    -- a picked chip is the inverted block, its name in the window colour (a
    -- class colour does not read on amber); unpicked, the name is class-coloured
    local function ChipOn(c)
        local on = state.only[c.alt] == true and not state.everyone
        c:SetOn(on)
        c.text:SetText(on and (c.plain or "") or (c.coloured or ""))
    end

    function win:BuildChips()
        for _, c in ipairs(self.chips) do c:Hide() end
        -- left to right, onto another line when the bar is full
        local x, line = 0, 0
        local barW = self.chipBar:GetWidth() or 0
        if barW < 100 then barW = 900 end
        for i, e in ipairs(JQ.Alts.List(false)) do
            local c = self.chips[i]
            if not c then
                c = UI.Button(self.chipBar, "", 80, 22)
                c:SetScript("OnClick", function(b)
                    state.only[b.alt] = not state.only[b.alt] or nil
                    win:Refresh()
                end)
                self.chips[i] = c
            end
            c.alt = e.name
            c.plain = tostring(e.display or e.name or "")
            c.coloured = ("|cff%s%s|r"):format(UI.ClassHex(e.data.class), c.plain)
            c.text:SetText(c.coloured)
            local w = c.text:GetStringWidth() + 20
            c:SetWidth(w)
            if x > 0 and x + w > barW then x, line = 0, line + 1 end
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", self.chipBar, "TOPLEFT", x, -line * 26)
            x = x + w + 6
            c:Show()
        end
        local h = (line + 1) * 26 - 4
        if math.abs((self.chipBar:GetHeight() or 0) - h) > 0.5 then self.chipBar:SetHeight(h) end
    end
    -- (a narrower window may need another line of chips)
    win.chipBar:SetScript("OnSizeChanged", function(_, w)
        if win:IsShown() and math.abs((win.chipW or 0) - (w or 0)) > 1 then
            win.chipW = w
            win:BuildChips()
            for _, c in ipairs(win.chips) do ChipOn(c) end
        end
    end)

    function win:Refresh()
        if not self:IsShown() then return end
        self:BuildChips()
        local anyOnly = next(state.only) ~= nil
        for _, c in ipairs(self.chips) do ChipOn(c) end
        for _, k in ipairs({ "bags", "bank", "mail" }) do self["place_" .. k]:SetOn(state.places[k]) end

        local needle = self.search:Needle()
        local byItem, order = {}, {}
        local alts = JQ.Alts.List(false)
        for _, e in ipairs(alts) do
            if not anyOnly or state.only[e.name] then
                for place in pairs(state.places) do
                    if state.places[place] then
                        for id, n in pairs(e.data[place] or {}) do
                            local it = byItem[id]
                            if not it then
                                it = { id = id, total = 0, per = {} }
                                byItem[id] = it
                                order[#order + 1] = it
                            end
                            it.total = it.total + n
                            it.per[e.name] = (it.per[e.name] or 0) + n
                        end
                    end
                end
            end
        end
        -- (every character picked is the same as none picked: no chip is lit)
        local picked = 0
        for _, e in ipairs(alts) do if state.only[e.name] then picked = picked + 1 end end
        state.everyone = #alts > 0 and picked == #alts
        if state.everyone then for k in pairs(state.only) do state.only[k] = nil end end
        local items = {}
        local anyWorth, worthAll, countAll, shownAlts = false, 0, 0, 0
        for _, e in ipairs(alts) do
            if not anyOnly or state.only[e.name] then shownAlts = shownAlts + 1 end
        end
        local classOf = {}
        local displayOf = {}
        for _, e in ipairs(alts) do classOf[e.name] = e.data.class; displayOf[e.name] = e.display end
        for _, it in ipairs(order) do
            it.name, it.q = UI.ItemNameQuality(it.id)
            if needle == "" or it.name:lower():find(needle, 1, true) then
                local names = {}
                for n in pairs(it.per) do names[#names + 1] = n end
                table.sort(names, function(a, b) return it.per[a] > it.per[b] end)
                local parts = {}
                it.holders = {}
                for _, n in ipairs(names) do
                    parts[#parts + 1] = ("|cff%s%s|r %d"):format(UI.ClassHex(classOf[n]), displayOf[n] or n, it.per[n])
                    it.holders[#it.holders + 1] = { hex = UI.ClassHex(classOf[n]), display = displayOf[n] or n, n = it.per[n] }
                end
                local each = PriceOf(it.id)
                it.worth = each and each * it.total or nil
                if it.worth then anyWorth, worthAll = true, worthAll + it.worth end
                countAll = countAll + (it.total or 0)
                it.who = table.concat(parts, "   ")
                it.whoSort = names[1] and (displayOf[names[1]] or names[1]) or ""
                items[#items + 1] = it
            end
        end
        -- A-Z by name unless a heading was clicked (names A-Z, totals biggest first)
        table.sort(items, function(a, b)
            if a.name ~= b.name then return a.name < b.name end
            return a.id < b.id
        end)
        UI.SortBy(items, state.sort, function(it, key)
            if key == "total" then return it.total end
            if key == "worth" then return it.worth end   -- (no price: last)
            if key == "who" then return it.whoSort end
            return it.name
        end)
        local f = { { tostring(#items), #items == 1 and "kind of item" or "kinds of item" },
                    { tostring(countAll), "items in all" },
                    { tostring(shownAlts), shownAlts == 1 and "character counted" or "characters counted" } }
        if anyWorth then f[#f + 1] = { Money(worthAll), "worth, by the last scan" } end
        self.figures:Set(f)
        self.showWorth = anyWorth
        self.worthHead:SetShown(anyWorth)
        self.summary:Hide()   -- (the figures across the top say it now)
        self.summary:SetText(("%d item%s  •  %d character%s%s"):format(#items, #items == 1 and "" or "s", #alts, #alts == 1 and "" or "s",
            anyWorth and ("  •  worth about " .. Money(worthAll)) or ""))
        if #items == 0 then
            local anyPlace = state.places.bags or state.places.bank or state.places.mail
            self.empty:SetText((not anyPlace and "Bags, Bank and Mail are all switched off: click one of them above.")
                or (needle ~= "" and #order > 0 and ("No item has \"" .. needle .. "\" in its name."))
                or (anyOnly and "The characters picked above have nothing here. Click a name again to unpick it.")
                or "Nothing to show yet. Bags are read as you play. Open the bank and a mailbox once on each character so JaseTools can see what is in them.")
        end
        self.empty:SetShown(#items == 0)
        self.list:SetItems(items, true)
    end

    win:SetScript("OnShow", function(self) self:Refresh() end)
    -- (bag changes come in bursts: one redraw for the lot)
    local queued = false
    JQ.Alts.OnChange(function()
        if queued or not win:IsShown() then return end
        queued = true
        C_Timer.After(0.3, function()
            queued = false
            if win:IsShown() then win:Refresh() end
        end)
    end)
    JQ.Hub.Attach(win, "inventory")
end

JQ.Hub.Register({
    key = "inventory", label = "Inventory", group = "Alts",
    enabled = function() return JQ.IsEnabled(KEY) end,
    frame = function() return win end,
    open = function()
        if not JQ.IsEnabled(KEY) then return end
        if not win then Build() end
        return win
    end,
})

local function Toggle()
    if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return end
    JQ.Hub.TogglePage("inventory")
end
JQ.ToggleAltInventory = Toggle

JQ.byKey[KEY].onLoad = function()
    SLASH_JASEQOLINV1 = "/jinv"
    SlashCmdList.JASEQOLINV = Toggle
end
JQ.byKey[KEY].onDisable = function() if win then win:Hide() end end
