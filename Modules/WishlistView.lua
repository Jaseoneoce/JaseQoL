-------------------------------------------------------------------------------
--  JaseTools: Wishlist window  (/jwish)
--
--  The loot wishlist's own window: it needs no other addon. Your picks per
--  gear slot for the spec picked at the top, each with its rating (BIS, Great,
--  Good, Option) or its place on the list, where it comes from, and buttons to
--  rate it, move it up or down and take it off.
--
--    Search         every item that can be equipped (JaseTools' own item list),
--                   by part of its name or by item ID. "+ Add" on a slot
--                   heading searches that slot only. Click a result to put it
--                   on the list or take it off.
--    Import         a Wowhead best-in-slot guide, pasted (see Wishlist.lua).
--    Where to go    the places the picks you still need come from, ranked.
--                   Click a heading to sort.
--    Slots          at the left, your character as on the character screen:
--                   the model between two columns of gear slots, the weapons
--                   underneath (what you wear, its item level, its rating if
--                   it is on the list, how many picks the slot has). With
--                   another spec's list open the slots show that spec's gear
--                   set instead (Spec swap's pick for it, or a gear set named
--                   after the spec), and say so above your character. The
--                   character screen has a Wishlist button that opens this
--                   page. Click a slot: the list
--                   shows that slot only, each pick with lines under it: where
--                   it drops, and for crafted gear its materials and their cost.
--                   Click it again for the whole list.
--
--  Where a pick drops comes from its own source text (the guide's, a vendor's)
--  and, when ForeverDungeonJournal is installed, from that addon's loot.
--
--  Window place and view: JaseQoLDB.wishlistView.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "wishlist"
local UI = JQ.UI
local W = JQ.Wishlist

UI.GOOD, UI.BAD, UI.WARN = UI.GOOD or "9fd08a", UI.BAD or "ff8a65", UI.WARN or "ffb040"

local win, state
local ROW_H = 38
local FIG = (UI.FIGURES_H or 44) + 8    -- the figures across the top: everything under them starts this much lower
local RESULT_MAX = 200

local IMPORT_HELP = "On Wowhead open the best-in-slot gear guide for your spec (wowhead.com/forever/guide/classes, then your class, spec and BiS Gear). Press Ctrl+A to select the whole page, Ctrl+C to copy, then paste here with Ctrl+V. The guide replaces this whole wishlist: every slot becomes the guide's items in its order, rated BIS, Great, Good or Option, and picks and ratings of your own are not kept (you are asked first). Where you already have one of a slot's items, everything with its rating or a higher one goes on and the lower rated ones are left out."

-- Where to go: key, heading, width, sorts high-first by default
local PLACE_COLS = {
    { "name", "Where", nil, false }, { "value", "Value", 60, true }, { "items", "Items", 56, true },
    { "bis", "BIS", 50, true }, { "great", "Great", 56, true },
}

local function Tip(owner, title, text)
    GameTooltip:SetOwner(owner, "ANCHOR_TOP")
    GameTooltip:SetText(title, UI.RGB(UI.INK))
    if text then GameTooltip:AddLine(text, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true) end
    GameTooltip:Show()
end

local function Adding()
    return state.add ~= nil or (win and win.search:Needle() ~= "")
end

-------------------------------------------------------------------------------
--  Up and Down: the pick moves on the list at once (the drop alert goes by
--  it), but its row stays where it is, lit, saying its new place, until the
--  mouse leaves the row: a row that moved away under the mouse would give the
--  next click to another pick. held = { e, spec, slot, order = the slot's
--  picks as they were shown, row }.
-------------------------------------------------------------------------------
local held

local function MoveHeld(row, delta)
    local e = row.entry
    if not e then return end
    local slot = W.Find(e.id)
    if not slot or not W.CanMove(e.id, delta) then
        W.Move(e.id, delta)     -- (says why it can't)
        return
    end
    if not (held and held.e == e) then
        local order = {}
        for i, x in ipairs(W.Lists()[slot]) do order[i] = x end
        held = { e = e, spec = W.Spec(), slot = slot, order = order }
    end
    held.row = row
    win.holdWatch:Show()
    W.Move(e.id, delta)
end

-- A slot's picks in the order they are shown: as they were while one is held.
local function ShownOrder(slot, list)
    if not (held and held.slot == slot and held.spec == W.Spec()) then return list end
    local on, out, seen = {}, {}, {}
    for _, e in ipairs(list) do on[e] = true end
    for _, e in ipairs(held.order) do
        if on[e] then out[#out + 1] = e; seen[e] = true end
    end
    for _, e in ipairs(list) do
        if not seen[e] then out[#out + 1] = e end
    end
    return out
end

-------------------------------------------------------------------------------
--  The Rate menu: one small box for every row, under the Rate button clicked.
-------------------------------------------------------------------------------
local rateMenu
local RATE_CHOICES = { { "BiS", "BIS" }, { "Great", "Great" }, { "Good", "Good" }, { "Option", "Option" }, { nil, "No rating" } }

local function HideRateMenu()
    if rateMenu then rateMenu:Hide() end
end

local function ShowRateMenu(btn, row)
    local e = row.entry
    if not e then return end
    local m = rateMenu
    if m and m:IsShown() and m.entry == e then m:Hide() return end
    if not m then
        m = CreateFrame("Frame", nil, win)
        rateMenu = m
        m:SetFrameStrata("DIALOG")
        m:SetSize(96, #RATE_CHOICES * 22 + 6)
        m:EnableMouse(true)
        if m.SetClampedToScreen then m:SetClampedToScreen(true) end
        UI.Surface(m, 0.98)     -- a popup over the page
        m.btns = {}
        for i, c in ipairs(RATE_CHOICES) do
            local b = UI.Button(m, c[2], 88, 20)
            b:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 22)
            b.tier = c[1]
            b:SetScript("OnClick", function(self)
                local entry = m.entry
                m:Hide()
                if entry then JQ.Try("wishlist: rating", W.SetTier, entry.id, self.tier) end
            end)
            m.btns[i] = b
        end
        -- it goes away by itself: the row scrolled or changed, or the mouse left it and the button
        m:SetScript("OnUpdate", function(self, elapsed)
            local o = self.owner
            if not (o and o:IsVisible() and self.row and self.row.entry == self.entry) then self:Hide() return end
            if self:IsMouseOver() or o:IsMouseOver() then
                self.away = 0
            else
                self.away = (self.away or 0) + elapsed
                if self.away > 0.8 then self:Hide() end
            end
        end)
    end
    m.entry, m.owner, m.row, m.away = e, btn, row, 0
    local tier = W.Tier(e)
    for _, b in ipairs(m.btns) do b:SetOn(b.tier == tier) end
    m:ClearAllPoints()
    -- (under the button, or above it at the foot of the window)
    local low = (btn:GetBottom() or 0) - m:GetHeight() - 4 < (win:GetBottom() or 0)
    if low then
        m:SetPoint("BOTTOMRIGHT", btn, "TOPRIGHT", 0, 2)
    else
        m:SetPoint("TOPRIGHT", btn, "BOTTOMRIGHT", 0, -2)
    end
    m:Show()
end

-------------------------------------------------------------------------------
--  The list's rows. One frame does every kind of line:
--    head   a slot heading with its "+ Add"
--    pick   one of your picks (rating, icon, name, source; Rate / Up / Down / x)
--    found  a search result (click: on or off the list)
--    place  a place to go, with the picks it has
--    info   two lines about the pick above it (one slot shown: drops, materials)
--    note   a line of text
-------------------------------------------------------------------------------
local function CreateRow(L)
    local row = CreateFrame("Button", nil, L)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.hover = UI.Hover(row)
    row.plate = UI.Fill(row, UI.RGB(UI.INK, 0.03))
    row.line = UI.Rule(row, "BOTTOM", 1, "ARTWORK")
    row.line:SetColorTexture(UI.RGB(UI.MUTED, 0.8))     -- (a section's rule: the lines under it only have a faint one)
    row.line:ClearAllPoints()
    row.line:SetPoint("BOTTOMLEFT", 0, 2); row.line:SetPoint("BOTTOMRIGHT", 0, 2); row.line:SetHeight(1)

    row.head = UI.Text(row, 13)
    row.head:SetPoint("BOTTOMLEFT", 4, 7)
    row.note = UI.Text(row, 12, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "CENTER")
    row.note:SetPoint("LEFT", 8, 0); row.note:SetPoint("RIGHT", -8, 0)

    row.rank = UI.Text(row, 11, UI.ACCENT[1], UI.ACCENT[2], UI.ACCENT[3], "CENTER")
    row.rank:SetPoint("LEFT", 2, 0)
    row.rank:SetWidth(44)
    row.iconBorder = row:CreateTexture(nil, "ARTWORK", nil, 0)
    row.iconBorder:SetSize(30, 30)
    row.iconBorder:SetPoint("LEFT", 48, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK", nil, 1)
    row.icon:SetPoint("TOPLEFT", row.iconBorder, 1, -1)
    row.icon:SetPoint("BOTTOMRIGHT", row.iconBorder, -1, 1)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.check = row:CreateTexture(nil, "OVERLAY")
    row.check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    row.check:SetSize(14, 14)
    row.check:SetPoint("BOTTOMRIGHT", row.iconBorder, 4, -4)
    row.name = UI.Text(row, 12)
    row.sub = UI.Text(row, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    row.tag = UI.Text(row, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "RIGHT")
    row.tag:SetPoint("RIGHT", -8, 0)
    row.tag:SetWidth(210)     -- ("on your list: Option for Off hand" whole)

    row.del = UI.Button(row, "x", 22, 20)
    row.del:SetPoint("RIGHT", -6, 0)
    row.del:SetScript("OnClick", function() if row.entry then W.Remove(row.entry.id) end end)
    row.down = UI.Button(row, "Down", 46, 20)
    row.down:SetPoint("RIGHT", row.del, "LEFT", -4, 0)
    row.down:SetScript("OnClick", function() JQ.Try("wishlist: move a pick", MoveHeld, row, 1) end)
    row.down:SetScript("OnEnter", function(self)
        Tip(self, "Down", "One place down among the picks with the same rating. The row stays under your mouse while you click, and goes to its new place when the mouse leaves it.")
    end)
    row.down:SetScript("OnLeave", UI.HideTip)
    row.up = UI.Button(row, "Up", 36, 20)
    row.up:SetPoint("RIGHT", row.down, "LEFT", -4, 0)
    row.up:SetScript("OnClick", function() JQ.Try("wishlist: move a pick", MoveHeld, row, -1) end)
    row.up:SetScript("OnEnter", function(self)
        Tip(self, "Up", "One place up among the picks with the same rating. The row stays under your mouse while you click, and goes to its new place when the mouse leaves it.")
    end)
    row.up:SetScript("OnLeave", UI.HideTip)
    row.rate = UI.Button(row, "Rate", 52, 20)
    row.rate:SetPoint("RIGHT", row.up, "LEFT", -4, 0)
    -- (the pick stays put while you click through the ratings, and moves to its
    -- rating's place once the mouse leaves the button: a row that moved away
    -- under the mouse would give the next click to another pick)
    -- Click: the menu of ratings. Right-click: the next rating, as before.
    row.rate:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.rate:SetScript("OnClick", function(self, button)
        if not row.entry then return end
        if button == "RightButton" then
            HideRateMenu()
            W.CycleTier(row.entry.id, true)
        else
            JQ.Try("wishlist: rating menu", ShowRateMenu, self, row)
        end
    end)
    row.rate:SetScript("OnEnter", function(self)
        Tip(self, "Rating", "Click: pick a rating from a short list (BIS, Great, Good, Option or none).\nRight-click: step through them one at a time; the pick then goes to its rating's place when the mouse leaves the button.\nThe list is kept best first, and the drop alert goes by it. Up and Down order picks that have the same rating.")
    end)
    row.rate:SetScript("OnLeave", function()
        UI.HideTip()
        JQ.Try("wishlist: rating order", W.Settle)
    end)

    -- two lines about a pick: words at the left, a value at the right
    row.info = {}
    for n = 1, 2 do
        local l = UI.Text(row, 11)
        local r = UI.Text(row, 11, nil, nil, nil, "RIGHT")
        local y = n == 1 and 9 or -8
        r:SetPoint("RIGHT", -14, y)
        l:SetPoint("LEFT", 86, y)
        l:SetPoint("RIGHT", r, "LEFT", -8, 0)
        row.info[n] = { l = l, r = r }
    end

    row.add = UI.Button(row, "+ Add", 60, 18)
    row.add:SetPoint("BOTTOMRIGHT", -2, 6)
    row.add:SetScript("OnClick", function()
        state.add = row.slot
        win.search:SetText("")
        win.search:SetFocus()
        win:Refresh()
    end)

    -- a place's numbers, at the right
    row.cols = {}
    local x = -8
    for i = #PLACE_COLS, 2, -1 do
        local c = PLACE_COLS[i]
        local fs = UI.Text(row, 12, nil, nil, nil, "RIGHT")
        fs:SetPoint("RIGHT", row, "RIGHT", x, 0)
        fs:SetWidth(c[3])
        row.cols[c[1]] = fs
        x = x - c[3] - 4
    end
    row.colsLeft = x

    row:SetScript("OnEnter", function(self)
        if self.kind == "place" and self.group then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.group.name, UI.RGB(UI.INK))
            for _, p in ipairs(self.group.list) do
                local r, g, b = UI.QualityColor(p.e.q)
                GameTooltip:AddDoubleLine(W.Tag(p.e, p.rank) .. " " .. (p.e.name or "?"),
                    (p.slot or "") .. (p.boss and ("  " .. p.boss) or ""), r, g, b, UI.RGB(UI.MUTED))
            end
            if self.opens then GameTooltip:AddLine("Click: open it in the Dungeon Journal, showing your picks", UI.RGB(UI.MUTED)) end
            GameTooltip:Show()
        elseif self.itemID then
            UI.ItemEnter(self)
            -- crafted gear: its materials and what they cost
            local ok, added = JQ.Try("wishlist: crafting cost", W.CraftTip, GameTooltip, self.itemID)
            if ok and added then GameTooltip:Show() end
            if self.kind == "found" then
                GameTooltip:AddLine(W.Find(self.itemID) and "Click: take it off your wishlist" or "Click: add it to your wishlist", UI.RGB(UI.MUTED))
                GameTooltip:Show()
            elseif self.kind == "pick" then
                GameTooltip:AddLine("Right-click: take it off your wishlist (Undo remove puts it back)", UI.RGB(UI.MUTED))
                GameTooltip:Show()
            end
        end
    end)
    row:SetScript("OnLeave", UI.HideTip)
    row:SetScript("OnClick", function(self, button)
        -- a place that is a dungeon: its page in the Dungeon Journal
        if self.kind == "place" and self.opens and self.group and button == "LeftButton" then
            JQ.Try("wishlist: open the dungeon", JQ.JournalDungeon.Open, self.group.name, true)
            return
        end
        local e = self.entry
        if not e then return end
        if IsModifiedClick("CHATLINK") or IsModifiedClick("DRESSUP") then return UI.ItemClick(self) end
        if self.kind == "found" then
            W.Toggle(e, state.add)
        elseif self.kind == "pick" and button == "RightButton" then
            W.Remove(e.id)
        end
    end)
    return row
end

local function UpdateRow(row, d)
    local kind = d.kind
    row.kind, row.entry, row.itemID, row.group, row.slot = kind, d.entry, d.entry and d.entry.id or nil, d.group, d.slot
    local item = kind == "pick" or kind == "found"
    local pick, place = kind == "pick", kind == "place"
    row:EnableMouse(item or place)
    -- (a place lights up under the mouse only when a click opens it)
    row.opens = place and JQ.JournalDungeon ~= nil and JQ.JournalDungeon.Has(d.group.name) or false
    row.hover:SetVertexColor(UI.RGB(UI.ACCENT, (place and not row.opens) and 0 or 0.12))
    row.plate:SetShown(item or place)
    -- (the pick Up or Down just moved: lit until the mouse leaves its row)
    local isHeld = pick and held ~= nil and held.e == d.entry
    if isHeld then
        local ar, ag, ab = UI.Accent()
        row.plate:SetVertexColor(ar, ag, ab, 0.2)
    else
        row.plate:SetVertexColor(UI.RGB(UI.INK, 0.03))
    end
    row.line:SetShown(kind == "head")
    -- (the list's own rule under a row: faint under a pick or a place, none
    -- under a heading, which has its own, or between a pick and its lines)
    if row.rule then
        row.rule:SetColorTexture(UI.RGB(UI.RULE, 0.35))
        row.rule:SetShown(item or place)
    end
    row.head:SetShown(kind == "head")
    row.note:SetShown(kind == "note")
    row.add:SetShown(kind == "head" and d.slot ~= nil)
    row.rank:SetShown(item); row.iconBorder:SetShown(item); row.icon:SetShown(item)
    row.name:SetShown(item or place); row.sub:SetShown(item or place)
    row.rate:SetShown(pick); row.up:SetShown(pick); row.down:SetShown(pick); row.del:SetShown(pick)
    row.tag:SetShown(kind == "found")
    row.check:Hide()
    for _, fs in pairs(row.cols) do fs:SetShown(place) end
    for n, pair in ipairs(row.info) do
        local line = kind == "info" and d.lines[n] or nil
        pair.l:SetShown(line ~= nil); pair.r:SetShown(line ~= nil)
        if line then
            pair.l:SetText(line[1] or "")
            pair.r:SetText(line[2] or "")
            local c = line[3]
            if c then pair.l:SetTextColor(c[1], c[2], c[3]) else pair.l:SetTextColor(UI.RGB(UI.INK)) end
            -- (the value's width first, so the words get the rest)
            pair.r:SetWidth(math.max(1, (pair.r:GetStringWidth() or 0) + 2))
        end
    end
    row.name:ClearAllPoints(); row.sub:ClearAllPoints()

    if kind == "head" then
        row.head:SetText(d.text)
        row.head:SetTextColor(UI.Accent())
    elseif kind == "note" then
        row.note:SetText(d.text)
    elseif item then
        local e = d.entry
        local r, g, b = UI.QualityColor(e.q)
        row.iconBorder:SetColorTexture(r * 0.8, g * 0.8, b * 0.8, 1)
        row.icon:SetTexture(UI.ItemIcon(e.id))
        row.name:SetPoint("TOPLEFT", row.iconBorder, "TOPRIGHT", 8, -1)
        row.name:SetPoint("RIGHT", pick and -190 or -224, 0)
        row.sub:SetPoint("BOTTOMLEFT", row.iconBorder, "BOTTOMRIGHT", 8, 1)
        row.sub:SetPoint("RIGHT", pick and -190 or -224, 0)
        row.name:SetText(e.name or ("item " .. tostring(e.id)))
        row.name:SetTextColor(r, g, b)
        local sub = {}
        if e.slotText and e.slotText ~= "" then sub[#sub + 1] = e.slotText end
        if e.from and e.from ~= "" then sub[#sub + 1] = e.from end
        row.sub:SetText(table.concat(sub, "  •  "))
        row.check:SetShown(W.Owned(e.id))
        local slot, rank, count, listed = W.Find(e.id)
        if isHeld and rank then
            row.sub:SetText(("|cff" .. UI.WARN .. "Now %d of %d for %s.|r It goes there when your mouse leaves this row."):format(rank, count, slot))
        end
        row.rank:SetText(listed and W.Tag(listed, rank) or "")
        if pick then
            local tier = W.Tier(listed)
            row.rate.text:SetText(tier and W.Label(listed) or "Rate")
            row.rate:SetOn(tier ~= nil)
            row.up:SetAlpha(W.CanMove(e.id, -1) and 1 or 0.3)
            row.down:SetAlpha(W.CanMove(e.id, 1) and 1 or 0.3)
        else
            row.tag:SetText(slot and ("|cff" .. UI.WARN .. "on your list: %s for %s|r"):format(W.Label(listed, rank), slot) or "click to add")
        end
    elseif place then
        local g = d.group
        row.name:SetPoint("TOPLEFT", 8, -5)
        row.name:SetPoint("RIGHT", row, "RIGHT", row.colsLeft, 0)
        row.sub:SetPoint("BOTTOMLEFT", 8, 6)
        row.sub:SetPoint("RIGHT", row, "RIGHT", row.colsLeft, 0)
        row.name:SetText(g.name)
        row.name:SetTextColor(UI.RGB(UI.INK))
        local parts = {}
        for i, p in ipairs(g.list) do
            if i > 6 then parts[#parts + 1] = ("+%d more"):format(#g.list - 6); break end
            parts[#parts + 1] = W.Tag(p.e, p.rank) .. " " .. (p.e.name or "?")
        end
        row.sub:SetText(table.concat(parts, "  •  "))
        row.cols.value:SetText(g.value)
        row.cols.value:SetTextColor(UI.Accent())
        row.cols.items:SetText(g.items)
        row.cols.bis:SetText(g.bis > 0 and ("|cff" .. UI.GOOD .. g.bis .. "|r") or UI.Color(UI.MUTED_HEX, "-"))
        row.cols.great:SetText(g.great > 0 and UI.Color(UI.ACCENT_HEX, g.great) or UI.Color(UI.MUTED_HEX, "-"))
    end
end

-------------------------------------------------------------------------------
--  What the list shows
-------------------------------------------------------------------------------
-- Where to go is in its usual order (the most value first) until a heading is
-- clicked: state.placeSort = { key, rev }, as every JaseTools list heading
-- (UI.SortHeading: sort, the other way round, the usual order again).
local function PlaceItems()
    local rows = W.Places()
    table.sort(rows, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.name < b.name
    end)
    UI.SortBy(rows, state.placeSort, function(g, key) return g[key] end)
    local items = {}
    for _, g in ipairs(rows) do items[#items + 1] = { kind = "place", group = g } end
    if #rows == 0 then
        -- (said in the middle of the page, as every JaseTools page says what it needs)
        items.empty = W.Count() == 0
            and "Your wishlist is empty. Search for an item above or import a Wowhead guide, and the places your picks come from are ranked here."
            or "Nothing left to get: you have every pick on this wishlist, or a better one for its slot."
    end
    return items
end

local function SearchItems()
    local needle, slot = win.search:Needle(), state.add
    local found, total, idNeedle = W.Search(needle, slot, state.usable, RESULT_MAX)
    local items = { { kind = "head", text = ("Add to %s  (%d found)"):format(slot or "your wishlist", total):upper() } }
    for _, e in ipairs(found) do items[#items + 1] = { kind = "found", entry = e } end
    if total > #found then
        items[#items + 1] = { kind = "note", text = ("%d more: type more of the name to narrow it down"):format(total - #found) }
    elseif total == 0 then
        if idNeedle then
            -- the game may be loading it: look again shortly (a few times)
            win.tries = (win.triesFor == needle) and (win.tries or 0) + 1 or 1
            win.triesFor = needle
            if win.tries <= 8 then
                items[#items + 1] = { kind = "note", text = ("Looking up item %d..."):format(idNeedle) }
                C_Timer.After(0.4, function()
                    if win:IsShown() and win.search:Needle() == needle then win:Refresh(true) end
                end)
            else
                items[#items + 1] = { kind = "note", text = ("No item you can equip has the ID %d"):format(idNeedle) }
            end
        else
            table.remove(items, 1)
            items.empty = "Nothing matches. Type part of an item's name, or its item ID."
        end
    end
    return items
end

-- What is known about a pick, as lines { words, value, colour }: where it
-- drops, what it is crafted from and what that costs, whether you have it.
local function InfoLines(e)
    local lines = {}
    local ar, ag, ab = UI.Accent()
    local drops = W.Drops(e.id)
    local craft = W.CraftCost(e.id)
    if drops then
        for i, d in ipairs(drops) do
            if i > 6 then lines[#lines + 1] = { ("+ %d more places"):format(#drops - 6), "", UI.MUTED }; break end
            lines[#lines + 1] = { (i == 1 and "Drops:  " or "            ") .. (d.boss or "?"), d.dn or "" }
        end
    elseif not craft and e.from and e.from ~= "" and e.from ~= W.NO_SOURCE then
        local place, who = W.Place(e.from)
        lines[#lines + 1] = { "From:  " .. (who or place), who and place or "" }
    end
    if craft then
        lines[#lines + 1] = { "Crafted:  " .. craft.prof, "", { ar, ag, ab } }
        for _, m in ipairs(craft.mats) do
            local value
            if m.need == 0 then
                value = "|cff" .. UI.GOOD .. "have it|r"
            else
                value = m.cost and (W.Coins(m.cost) .. (m.short and " |cff" .. UI.WARN .. "(few listed)|r" or "")) or UI.Color(UI.MUTED_HEX, "no price")
                if m.have > 0 then value = ("|cff" .. UI.MUTED_HEX .. "have %d|r  "):format(m.have) .. value end
            end
            local r, g, b = UI.QualityColor(m.q)
            lines[#lines + 1] = { ("    %dx %s"):format(m.n, m.name), value, { r, g, b } }
        end
        if craft.priced then
            lines[#lines + 1] = { "Materials to buy", W.Coins(craft.total)
                .. (craft.unpriced > 0 and (" |cff" .. UI.MUTED_HEX .. "+ %d with no price|r"):format(craft.unpriced) or ""), { ar, ag, ab } }
        elseif craft.unpriced > 0 then
            lines[#lines + 1] = { "No auction prices yet (they come from an Auctionator or Mastercraft scan)", "", UI.MUTED }
        else
            lines[#lines + 1] = { "You hold every material", "", UI.GOOD_RGB }
        end
    end
    if #lines == 0 then lines[1] = { "Where it comes from isn't known", "", UI.MUTED } end
    if W.Owned(e.id) then lines[#lines + 1] = { "You have it", "", UI.GOOD_RGB } end
    return lines
end

local function ListItems()
    local items = {}
    local lists = W.Lists()
    for _, slot in ipairs(W.SLOTS) do
        local list = lists[slot] or {}
        local only = state.slot == slot
        if (not state.slot and (slot ~= "Other" or #list > 0)) or only then
            items[#items + 1] = { kind = "head", slot = slot,
                text = slot:upper() .. (#list > 0 and ("  (" .. #list .. ")") or "  |cff" .. UI.MUTED_HEX .. "nothing yet|r") }
            for i, e in ipairs(ShownOrder(slot, list)) do
                items[#items + 1] = { kind = "pick", entry = e, rank = i, count = #list }
                if only then
                    -- one slot shown: what is known about each pick, two lines a row
                    local lines = InfoLines(e)
                    for n = 1, #lines, 2 do
                        items[#items + 1] = { kind = "info", lines = { lines[n], lines[n + 1] } }
                    end
                end
            end
            if only and #list == 0 then
                items[#items + 1] = { kind = "note", text = "Nothing on your " .. slot .. " list yet: + Add searches this slot's items." }
            end
        end
    end
    return items
end

-------------------------------------------------------------------------------
--  The slots, as on the character sheet: what you wear in each, and a click
--  shows that slot's picks only.
-------------------------------------------------------------------------------
-- Laid out like the character screen: a column of slots each side of your
-- character, the weapons underneath. { wishlist slot, the game's slot ID, the
-- name the game knows its empty picture by, where: L, R or B (bottom) }
local DOLL = {
    { "Head", 1, "HeadSlot", "L" }, { "Neck", 2, "NeckSlot", "L" }, { "Shoulder", 3, "ShoulderSlot", "L" },
    { "Back", 15, "BackSlot", "L" }, { "Chest", 5, "ChestSlot", "L" }, { "Wrist", 9, "WristSlot", "L" },
    { "Hands", 10, "HandsSlot", "R" }, { "Waist", 6, "WaistSlot", "R" }, { "Legs", 7, "LegsSlot", "R" },
    { "Feet", 8, "FeetSlot", "R" }, { "Finger", 11, "Finger0Slot", "R" }, { "Finger", 12, "Finger1Slot", "R" },
    { "Trinket", 13, "Trinket0Slot", "R" }, { "Trinket", 14, "Trinket1Slot", "R" },
    { "Weapon", 16, "MainHandSlot", "B" }, { "Off hand", 17, "SecondaryHandSlot", "B" }, { "Ranged", 18, "RangedSlot", "B" },
}
local DOLL_MAX, DOLL_GAP, DOLL_PAD, DOLL_ROWS = 36, 4, 8, 8
local DOLL_W = 240
local DOLL_TOP = 92 + FIG     -- where the panel starts, down from the top of the page

local function Worn(slotID)
    if not GetInventoryItemID then return nil end
    local ok, id = pcall(GetInventoryItemID, "player", slotID)
    if ok and type(id) == "number" and not (issecretvalue and issecretvalue(id)) then return id end
end

-- The panel shows the gear of the spec whose list is open: that spec's gear set
-- (the one Spec swap puts on for it, or a gear set named after the spec) when
-- it isn't the spec you're in, else what you're wearing.
local dollSet    -- { name, items = { [slot ID] = item ID } } while a gear set is shown
local function Held(slotID)
    if dollSet then return dollSet.items[slotID] end
    return Worn(slotID)
end

-- The item level of what is in a slot, and its quality.
local function WornLevel(slotID, id)
    local level, q
    if not dollSet and GetInventoryItemLink and GetDetailedItemLevelInfo then
        local ok, link = pcall(GetInventoryItemLink, "player", slotID)
        if ok and link then
            local ok2, n = pcall(GetDetailedItemLevelInfo, link)
            if ok2 and type(n) == "number" then level = n end
        end
    end
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if info then
        local ok, _, _, quality, n = pcall(info, id)
        if ok then
            q = quality
            if not level and type(n) == "number" then level = n end
        end
    end
    return level, q
end

local function DollTip(self)
    local d = self.def
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(d[1], UI.RGB(UI.INK))
    local id = Held(d[2])
    if id then
        local name, q = UI.ItemNameQuality(id)
        local r, g, b = UI.QualityColor(q)
        local _, rank, _, e = W.Find(id)
        GameTooltip:AddDoubleLine(name or ("item " .. id), e and W.Tag(e, rank) or UI.Color(UI.MUTED_HEX, "not on your list"), r, g, b, UI.RGB(UI.INK))
    else
        GameTooltip:AddLine(dollSet and "Nothing in this gear set" or "Nothing worn", UI.RGB(UI.MUTED))
    end
    if dollSet then GameTooltip:AddLine(("From your gear set %s"):format(dollSet.name), UI.Accent()) end
    local n = #(W.Lists()[d[1]] or {})
    GameTooltip:AddLine(n == 0 and "No picks on your list" or (n == 1 and "1 pick on your list" or (n .. " picks on your list")), UI.RGB(UI.INK))
    GameTooltip:AddLine(state.slot == d[1] and "Click: back to every slot" or "Click: show only this slot, with where each pick comes from",
        UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
    GameTooltip:Show()
end

local function BuildDoll(parent)
    local doll = UI.Panel(parent)
    doll:SetWidth(DOLL_W)
    doll.btns = {}

    -- your character, between the two columns
    local okModel, model = pcall(CreateFrame, "PlayerModel", nil, doll)
    if okModel and model then doll.model = model end
    -- whose gear the slots show, when it isn't what you're wearing
    doll.caption = UI.Text(doll, 10, UI.ACCENT[1], UI.ACCENT[2], UI.ACCENT[3], "CENTER")
    UI.SetFont(doll.caption, 10, "OUTLINE")
    doll.caption:SetPoint("TOP", 0, -DOLL_PAD)

    for i, def in ipairs(DOLL) do
        local b = CreateFrame("Button", nil, doll)
        b.def = def
        b.edge = UI.Fill(b, UI.RGB(UI.BG, 1))
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetPoint("TOPLEFT", 2, -2)
        b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
        UI.Hover(b)
        -- the rating of what you wear (top left), how many picks the slot has (bottom right)
        b.tag = UI.Text(b, 9)
        UI.SetFont(b.tag, 9, "OUTLINE")
        b.tag:SetPoint("TOPLEFT", 1, -1)
        b.count = UI.Text(b, 10)
        UI.SetFont(b.count, 10, "OUTLINE")
        b.count:SetPoint("BOTTOMRIGHT", -1, 1)
        -- its item level, on the side towards your character (weapons: above)
        b.level = UI.Text(b, 10)
        UI.SetFont(b.level, 10, "OUTLINE")
        if def[4] == "L" then
            b.level:SetPoint("LEFT", b, "RIGHT", 3, 0)
        elseif def[4] == "R" then
            b.level:SetPoint("RIGHT", b, "LEFT", -3, 0)
        else
            b.level:SetPoint("BOTTOM", b, "TOP", 0, 2)
        end
        b:SetScript("OnClick", function(self)
            state.slot = (state.slot ~= self.def[1]) and self.def[1] or nil
            state.add, state.view = nil, nil
            win.search:SetText("")
            win.search:ClearFocus()
            win.list.offset = 0
            win:Refresh()
            if GameTooltip:IsOwned(self) then DollTip(self) end
        end)
        b:SetScript("OnEnter", DollTip)
        b:SetScript("OnLeave", UI.HideTip)
        doll.btns[i] = b
    end

    -- Eight slots down each side, the weapons under them; the panel is only as
    -- tall as that needs, and the slots shrink when the window is shorter still.
    function doll:Layout()
        local h = (parent:GetHeight() or 0) - DOLL_TOP - 10
        if h < 60 then h = 400 end
        local size = math.floor((h - 2 * DOLL_PAD - 16) / (DOLL_ROWS + 1)) - DOLL_GAP
        size = math.max(18, math.min(DOLL_MAX, size))
        if size == self.size then return end
        self.size = size
        self:SetHeight(2 * DOLL_PAD + DOLL_ROWS * (size + DOLL_GAP) + 16 + size)
        local at = { L = 0, R = 0, B = 0 }
        local across = 3 * size + 2 * DOLL_GAP
        for _, b in ipairs(self.btns) do
            local where = b.def[4]
            local n = at[where]
            at[where] = n + 1
            b:SetSize(size, size)
            b:ClearAllPoints()
            if where == "L" then
                b:SetPoint("TOPLEFT", DOLL_PAD, -DOLL_PAD - n * (size + DOLL_GAP))
            elseif where == "R" then
                b:SetPoint("TOPRIGHT", -DOLL_PAD, -DOLL_PAD - n * (size + DOLL_GAP))
            else
                b:SetPoint("BOTTOMLEFT", (DOLL_W - across) / 2 + n * (size + DOLL_GAP), DOLL_PAD)
            end
        end
        if self.model then
            self.model:ClearAllPoints()
            self.model:SetPoint("TOPLEFT", DOLL_PAD + size + 2, -DOLL_PAD)
            self.model:SetPoint("BOTTOMRIGHT", -(DOLL_PAD + size + 2), DOLL_PAD + size + 14)
        end
    end
    parent:HookScript("OnSizeChanged", function() doll:Layout() end)
    doll:SetScript("OnShow", function(self)
        self:Layout()
        if self.model and self.model.SetUnit then pcall(self.model.SetUnit, self.model, "player") end
    end)

    function doll:Refresh(gearChanged)
        self:Layout()
        if gearChanged and self.model and self.model.SetUnit then pcall(self.model.SetUnit, self.model, "player") end
        local lists = W.Lists()
        local ar, ag, ab = UI.Accent()
        dollSet = nil
        if JQ.SpecSwap and JQ.SpecSwap.GearFor then
            local ok, set = pcall(JQ.SpecSwap.GearFor, W.Spec())
            if ok and set and not set.active and next(set.items) then dollSet = set end
        end
        self.caption:SetText(dollSet and ("Gear set: " .. dollSet.name) or "")
        self.caption:SetTextColor(ar, ag, ab)
        for _, b in ipairs(self.btns) do
            local def = b.def
            local id = Held(def[2])
            local tex = id and UI.ItemIcon(id) or nil
            if not tex and GetInventorySlotInfo then
                local ok, _, empty = pcall(GetInventorySlotInfo, def[3])
                if ok then tex = empty end
            end
            b.icon:SetTexture(tex or "Interface\\PaperDoll\\UI-Backpack-EmptySlot")
            if id then b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) else b.icon:SetTexCoord(0, 1, 0, 1) end
            b.icon:SetDesaturated(not id)
            local tag, level, q = "", nil, nil
            if id then
                local _, rank, _, e = W.Find(id)
                if e then tag = W.Tag(e, rank) end
                level, q = WornLevel(def[2], id)
            end
            b.tag:SetText(tag)
            b.level:SetText(level and tostring(level) or "")
            if level then b.level:SetTextColor(UI.QualityColor(q)) end
            local n = #(lists[def[1]] or {})
            b.count:SetText(n > 0 and n or "")
            if state.slot == def[1] then
                b.edge:SetVertexColor(ar, ag, ab, 1)
            else
                b.edge:SetVertexColor(UI.RGB(UI.BG, 1))
            end
        end
    end
    return doll
end

-------------------------------------------------------------------------------
--  The figures across the top, from the list that is open: how many picks it
--  has, how many are still to get, how many of the BIS ones you have, and how
--  many gear slots have no pick yet.
-------------------------------------------------------------------------------
local function Figures(n)
    local lists = W.Lists()
    local have, bis, bisHave, bare = 0, 0, 0, 0
    for _, slot in ipairs(W.SLOTS) do
        local list = lists[slot] or {}
        if #list == 0 and slot ~= "Other" then bare = bare + 1 end
        for _, e in ipairs(list) do
            local owned = W.Owned(e.id)
            if owned then have = have + 1 end
            if W.Tier(e) == "BiS" then
                bis = bis + 1
                if owned then bisHave = bisHave + 1 end
            end
        end
    end
    n = n or 0
    local figs = {
        { tostring(n), n == 1 and "pick on this list" or "picks on this list" },
        { tostring(math.max(0, n - have)), "still to get" },
    }
    if bis > 0 then figs[#figs + 1] = { bisHave .. UI.Color(UI.MUTED_HEX, " / " .. bis), "BIS picks you have" } end
    figs[#figs + 1] = { tostring(bare), bare == 1 and "slot with no pick" or "slots with no pick" }
    return figs
end

-------------------------------------------------------------------------------
--  Import box: paste a Wowhead best-in-slot guide
-------------------------------------------------------------------------------
local function ShowImport()
    local f = win.import
    if f and f:IsShown() then f:Hide() return end
    if not f then
        -- a popup over the page: the floating ground
        f = CreateFrame("Frame", nil, win)
        UI.Surface(f, 0.98)
        win.import = f
        f:SetFrameStrata("DIALOG")
        f:SetSize(560, 440)
        f:SetPoint("CENTER", win, "CENTER", 0, 0)
        f:EnableMouse(true)
        f.title = UI.Text(f, 14)
        f.title:SetPoint("TOPLEFT", 12, -10)
        f.help = UI.Text(f, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
        f.help:SetPoint("TOPLEFT", 12, -32)
        f.help:SetPoint("RIGHT", -12, 0)
        f.help:SetWordWrap(true)
        f.help:SetText(IMPORT_HELP)
        local box = UI.Panel(f)
        UI.Rule(box, "BOTTOM")
        box:SetPoint("TOPLEFT", 10, -100)
        box:SetPoint("BOTTOMRIGHT", -10, 70)
        local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 6, -6)
        scroll:SetPoint("BOTTOMRIGHT", -28, 6)
        local edit = CreateFrame("EditBox", nil, scroll)
        edit:SetMultiLine(true)
        edit:SetAutoFocus(false)
        edit:SetMaxLetters(0)
        UI.SetFont(edit, 11)
        edit:SetWidth(500)
        edit:SetScript("OnEscapePressed", function() f:Hide() end)
        scroll:SetScrollChild(edit)
        scroll:SetScript("OnSizeChanged", function(_, w) edit:SetWidth(math.max(200, (w or 500) - 4)) end)
        box:EnableMouse(true)
        box:SetScript("OnMouseDown", function() edit:SetFocus() end)
        f.edit = edit
        f.status = UI.Text(f, 11, UI.RGB(UI.BAD_RGB))
        -- (its own line across the box, above the buttons: the whole message shows)
        f.status:SetPoint("BOTTOMLEFT", 12, 38)
        f.status:SetPoint("RIGHT", -12, 0)
        f.status:SetHeight(28)
        f.status:SetWordWrap(true)
        f.status:SetJustifyV("TOP")
        f.cancel = UI.Button(f, "Close", 80, 22)
        f.cancel:SetPoint("BOTTOMRIGHT", -10, 10)
        f.cancel:SetScript("OnClick", function() f:Hide() end)
        f.ok = UI.Button(f, "Import", 90, 22)
        f.ok:SetPoint("RIGHT", f.cancel, "LEFT", -6, 0)
        f.ok:SetScript("OnClick", function()
            JQ.Try("wishlist: import a guide", function()
                local rows, why = W.ParseBis(f.edit:GetText(), W.KnownName)
                if not rows then f.status:SetText(why) return end
                local spec = W.Spec()
                -- a list with picks on it is wiped: say so, and go on a second click
                local text, had = f.edit:GetText(), W.Count(spec)
                if had > 0 and f.armed ~= text then
                    f.armed = text
                    f.ok.text:SetText("Replace")
                    f.status:SetText(("This replaces all %d pick%s on your %s, your own picks and ratings included. Click Replace to go ahead."):format(
                        had, had == 1 and "" or "s", #W.Specs() > 1 and (spec .. " wishlist") or "wishlist"))
                    return
                end
                f.armed = nil
                f.ok.text:SetText("Import")
                local res = W.ImportBis(rows, spec)
                local n = res.added
                local skipped = res.skipped or 0
                if n == 0 then
                    f.status:SetText("None of the guide's items could be found by name, so your wishlist is as it was. Check it is a best-in-slot gear guide you copied.")
                    return
                end
                JQ.Print(("Imported the Wowhead guide as your %s: %d item%s%s%s."):format(
                    #W.Specs() > 1 and (spec .. " wishlist") or "wishlist", n, n == 1 and "" or "s",
                    res.replaced > 0 and (", in place of the %d pick%s that were on it"):format(res.replaced, res.replaced == 1 and "" or "s") or "",
                    skipped > 0 and (", %d left out (rated lower than what you already have)"):format(skipped) or ""))
                state.add, state.view = nil, nil
                win.search:SetText("")
                win:Refresh()
                if #res.missing > 0 then
                    -- the box stays, saying which: they are the ones to add by item ID
                    local list = table.concat(res.missing, ", ")
                    JQ.Print(("Couldn't find %d of the guide's items by name (add them by item ID in the Wishlist page's search box): %s."):format(
                        #res.missing, list))
                    f.status:SetText(("Imported %d. Not found: %s"):format(n, list))
                    return
                end
                f:Hide()
            end)
        end)
    end
    f.title:SetText(("|cff%sWowhead best-in-slot guide|r%s"):format(UI.AccentHex(),
        #W.Specs() > 1 and ("  for your " .. W.Spec() .. " list") or ""))
    f.status:SetText("")
    f.armed = nil
    f.ok.text:SetText("Import")
    f.edit:SetText("")
    f:Show()
    f.edit:SetFocus()
end

-------------------------------------------------------------------------------
--  Window
-------------------------------------------------------------------------------
local function Build()
    JaseQoLDB.wishlistView = JaseQoLDB.wishlistView or {}
    state = JaseQoLDB.wishlistView
    state.add = nil

    win = JQ.Hub.Page("wishlist", "JaseQoLWishlist", "Wishlist")

    -- top row: a button per spec; Import and Where to go at the right
    win.specs = {}
    -- the list's figures, large, across the top
    if UI.Figures then win.figures = UI.Figures(win, 12, -32, 4, 180) end
    win.placesBtn = UI.Button(win, "Where to go", 100, 22)
    win.placesBtn:SetPoint("TOPRIGHT", -10, -32 - FIG)
    win.placesBtn:SetScript("OnClick", function()
        state.view = state.view ~= "places" and "places" or nil
        state.add, state.slot = nil, nil
        win.search:SetText("")
        win:Refresh()
    end)
    win.placesBtn:SetScript("OnEnter", function(self)
        Tip(self, "Where to go", "Ranks the places the picks you still need come from: BIS counts 5, Great 3, Good 2, Option 1 (a pick with no rating: #1 counts 3, #2 2, lower 1). What you already have, or have a higher pick for, doesn't count. Click a heading to sort.")
    end)
    win.placesBtn:SetScript("OnLeave", UI.HideTip)
    win.importBtn = UI.Button(win, "Import from Wowhead", 140, 22)
    win.importBtn:SetPoint("RIGHT", win.placesBtn, "LEFT", -6, 0)
    win.importBtn:SetScript("OnClick", function() JQ.Try("wishlist: import a guide", ShowImport) end)
    win.importBtn:SetScript("OnEnter", function(self) Tip(self, "Import a Wowhead best-in-slot guide", IMPORT_HELP) end)
    win.importBtn:SetScript("OnLeave", UI.HideTip)
    -- the pick taken off a moment ago, back on the list
    win.undoBtn = UI.Button(win, "Undo remove", 100, 22)
    win.undoBtn:SetPoint("RIGHT", win.importBtn, "LEFT", -6, 0)
    win.undoBtn:SetScript("OnClick", function() JQ.Try("wishlist: undo remove", W.UndoRemove) end)
    win.undoBtn:SetScript("OnEnter", function(self)
        local e = W.CanUndoRemove()
        Tip(self, "Undo remove", e and ("Puts %s back on your list, with its rating."):format(e.name or "the pick") or nil)
    end)
    win.undoBtn:SetScript("OnLeave", UI.HideTip)
    win.undoBtn:Hide()

    -- second row: search, the slot being added to, only what my class can use, back
    win.search = UI.SearchBox(win, "Item name or item ID to add", function() win:Refresh() end)
    win.search:SetPoint("TOPLEFT", 10, -62 - FIG)
    win.search:SetWidth(240)
    win.slotBtn = UI.Button(win, "Any slot", 110, 22)
    win.slotBtn:SetPoint("LEFT", win.search, "RIGHT", 6, 0)
    win.slotBtn:SetScript("OnClick", function() state.add = nil; win:Refresh() end)
    win.slotBtn:SetScript("OnEnter", function(self)
        Tip(self, state.add and ("Adding to " .. state.add) or "Any slot",
            state.add and "Only this slot's items are listed. Click to search every slot."
            or "Every slot's items are listed: each goes on its own slot's list.")
    end)
    win.slotBtn:SetScript("OnLeave", UI.HideTip)
    win.usableBtn = UI.Button(win, "My class only", 100, 22)
    win.usableBtn:SetPoint("LEFT", win.slotBtn, "RIGHT", 6, 0)
    win.usableBtn:SetScript("OnClick", function() state.usable = (not state.usable) or nil; win:Refresh() end)
    win.usableBtn:SetScript("OnEnter", function(self)
        Tip(self, "My class only", "Leaves out items that say another class is the only one that can use them (class sets, class trinkets).")
    end)
    win.usableBtn:SetScript("OnLeave", UI.HideTip)
    win.backBtn = UI.Button(win, "Back to my list", 104, 22)
    win.backBtn:SetPoint("LEFT", win.usableBtn, "RIGHT", 6, 0)
    win.backBtn:SetScript("OnClick", function()
        state.add = nil
        win.search:SetText("")
        win.search:ClearFocus()
        win:Refresh()
    end)
    win.summary = UI.Text(win, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "RIGHT")
    win.summary:SetPoint("TOPRIGHT", -12, -66 - FIG)
    win.summary:SetPoint("LEFT", win.backBtn, "RIGHT", 8, 0)

    -- down the left: the character's slots; a click shows that slot only
    win.doll = BuildDoll(win)
    win.doll:SetPoint("TOPLEFT", 10, -DOLL_TOP)
    local gear = CreateFrame("Frame", nil, win)
    gear:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    gear:SetScript("OnEvent", function()
        if not win:IsShown() then return end
        win.doll:Refresh(true)      -- (your character is drawn again in the new gear)
        win:Refresh(true)
    end)

    local panel = UI.Panel(win)
    panel:SetPoint("TOPLEFT", win.doll, "TOPRIGHT", 6, 0)
    panel:SetPoint("BOTTOMRIGHT", -10, 10)
    win.doll:Layout()

    -- Where to go: its headings. Each sorts on click (again: the other way).
    win.heads = CreateFrame("Frame", nil, panel)
    win.heads:SetPoint("TOPLEFT", 4, -4)
    win.heads:SetPoint("TOPRIGHT", -4, -4)
    win.heads:SetHeight(22)
    win.heads.btns = {}
    state.sort = nil                                    -- (the setting of the old two-click headings)
    if type(state.placeSort) ~= "table" then state.placeSort = {} end
    local known = false
    for _, c in ipairs(PLACE_COLS) do
        if state.placeSort.key == c[1] then known = true end
    end
    if not known then state.placeSort.key, state.placeSort.rev = nil, nil end
    local function head(c, i)
        local b = UI.SortHeading(win.heads, c[2], c[1], state.placeSort, function() win:Refresh() end, i == 1 and "LEFT" or "RIGHT")
        win.heads.btns[#win.heads.btns + 1] = b
        return b
    end
    local x = -8
    for i = #PLACE_COLS, 2, -1 do
        local c = PLACE_COLS[i]
        local b = head(c, i)
        b:SetPoint("RIGHT", win.heads, "RIGHT", x, 0)
        b:SetWidth(c[3])
        x = x - c[3] - 4
    end
    local nameHead = head(PLACE_COLS[1], 1)
    nameHead:SetPoint("LEFT", 8, 0)
    nameHead:SetPoint("RIGHT", win.heads, "RIGHT", x, 0)

    win.list = UI.List(panel, ROW_H, CreateRow, UpdateRow)
    win.list:SetPoint("BOTTOMRIGHT", -4, 4)
    -- shown when there is nothing to list: what is needed
    win.empty = UI.Text(panel, 12, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "CENTER")
    win.empty:SetPoint("LEFT", 40, 0)
    win.empty:SetPoint("RIGHT", -40, 0)
    win.empty:SetWordWrap(true)
    win.empty:Hide()

    function win:Refresh(keep)
        if not self:IsShown() then return end
        local specs, spec = W.Specs(), W.Spec()
        -- spec buttons
        local prev
        for i, s in ipairs(specs) do
            local b = self.specs[i]
            if not b then
                b = UI.Button(self, "", 110, 22)
                b:SetScript("OnClick", function(btn) W.SetSpec(btn.spec) end)
                b:SetScript("OnEnter", function(btn)
                    Tip(btn, btn.spec .. " wishlist", "Each spec has its own list. The one picked here is what your character sheet and Where to go show; drop alerts check every spec's list.")
                end)
                b:SetScript("OnLeave", UI.HideTip)
                self.specs[i] = b
            end
            b.spec = s
            local count = W.Count(s)
            -- (the list that is open is an inverted block: its count is not greyed on the amber)
            b.text:SetText(s .. (count > 0 and ("  " .. (s == spec and count or UI.Color(UI.MUTED_HEX, count))) or ""))
            b:SetOn(s == spec)
            b:ClearAllPoints()
            if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("TOPLEFT", 10, -32 - FIG) end
            b:SetShown(#specs > 1)
            prev = b
        end
        for i = #specs + 1, #self.specs do self.specs[i]:Hide() end

        local adding = Adding()
        local places = not adding and state.view == "places"
        self.doll:Refresh()
        self.slotBtn:SetShown(adding)
        self.slotBtn.text:SetText(state.add and (state.add .. "  x") or "Any slot")
        self.slotBtn:SetOn(state.add ~= nil)
        self.usableBtn:SetShown(adding)
        self.usableBtn:SetOn(state.usable)
        self.backBtn:SetShown(adding)
        self.placesBtn:SetOn(places)
        -- Undo remove: there for a few seconds after a pick is taken off
        local undoEntry, undoLeft = W.CanUndoRemove()
        local undo = undoEntry ~= nil
        self.undoBtn:SetShown(undo)
        if undo and not self.undoTimer then
            -- (for as long as this pick can still be put back: a timer left
            -- over from an earlier one comes round sooner and sets the next)
            self.undoTimer = true
            C_Timer.After((undoLeft or W.UNDO_TIME) + 0.2, function()
                win.undoTimer = nil
                if win:IsShown() then win:Refresh(true) end
            end)
        end
        local n = W.Count()
        self.summary:SetText(adding and "" or ("%s%d item%s"):format(#specs > 1 and (spec .. ": ") or "", n, n == 1 and "" or "s"))
        if self.figures then
            local ok, figs = pcall(Figures, n)
            self.figList = ok and figs or nil
            self.figures:Set(self.figList)
        end

        self.heads:SetShown(places)
        if places then
            for _, b in ipairs(self.heads.btns) do b:Update() end     -- (which one is sorted by, and which way)
        end
        self.list:ClearAllPoints()
        self.list:SetPoint("TOPLEFT", 4, places and -28 or -4)
        self.list:SetPoint("BOTTOMRIGHT", -4, 4)

        local items
        if adding then
            items = SearchItems()
        elseif places then
            items = PlaceItems()
        else
            items = ListItems()
        end
        -- (the same view redrawn keeps its place; another view starts at the top)
        local mode = adding and "add" or (places and "places" or ("list" .. (state.slot or "")))
        self.list:SetItems(items, keep or self.mode == mode)
        self.mode = mode
        self.empty:SetText(items.empty or "")
        self.empty:SetShown(items.empty ~= nil)
    end

    -- a pick held where it was (Up, Down): let go when the mouse leaves its row
    win.holdWatch = CreateFrame("Frame", nil, win)
    win.holdWatch:Hide()
    local since = 0
    win.holdWatch:SetScript("OnUpdate", function(self, elapsed)
        since = since + elapsed
        if since < 0.1 then return end
        since = 0
        local r = held and held.row
        if r and r:IsVisible() and r.entry == held.e and r:IsMouseOver() then return end
        held = nil
        self:Hide()
        win:Refresh(true)
    end)

    -- (a wider window has room for more of the figures)
    win:HookScript("OnSizeChanged", function(self)
        if self.figures and self:IsShown() then self.figures:Set(self.figList) end
    end)
    win:SetScript("OnShow", function(self) self:Refresh() end)
    win:SetScript("OnHide", function(self)
        held = nil
        self.holdWatch:Hide()
        HideRateMenu()
        if self.import then self.import:Hide() end
        JQ.Try("wishlist: rating order", W.Settle)     -- (a rating left half set: see the Rate button)
    end)
    W.OnChange(function() if win:IsShown() then win:Refresh(true) end end)
    JQ.Hub.Attach(win, "wishlist")
end

JQ.Hub.Register({
    key = "wishlist", label = "Wishlist", group = "Gear", order = 10,
    enabled = function() return JQ.IsEnabled(KEY) end,
    frame = function() return win end,
    open = function()
        if not JQ.IsEnabled(KEY) then return end
        if not win then Build() end
        return win
    end,
})

local function Toggle()
    if not JQ.IsEnabled(KEY) then
        if JQ.OffMessage then JQ.OffMessage(KEY) else JQ.Print("Loot wishlist is switched off. Turn it on in Settings (/jq).") end
        return
    end
    JQ.Hub.TogglePage("wishlist")
end
JQ.ToggleWishlist = Toggle

-- Open it adding to a slot, or just open it (for other modules).
function W.Open(slot)
    if not JQ.IsEnabled(KEY) then return end
    JQ.Hub.Show("wishlist")
    if win and slot then
        state.add = slot
        win:Refresh()
    end
end

-- A Wishlist button on the character screen, beside its close button.
local sheetBtn
local function SheetButton()
    if sheetBtn or not PaperDollFrame then return end
    sheetBtn = UI.Button(PaperDollFrame, "Wishlist", 70, 20)
    sheetBtn:SetFrameLevel((PaperDollFrame:GetFrameLevel() or 1) + 20)
    local close = _G.CharacterFrameCloseButton
    if close then
        sheetBtn:SetPoint("RIGHT", close, "LEFT", -6, 0)
    else
        sheetBtn:SetPoint("TOPRIGHT", CharacterFrame or PaperDollFrame, "TOPRIGHT", -40, -8)
    end
    sheetBtn:SetScript("OnClick", function() JQ.Hub.TogglePage("wishlist") end)
    sheetBtn:SetScript("OnEnter", function(self)
        Tip(self, "Wishlist", "Opens your loot wishlist: the gear you want per slot, rated, with where each piece comes from (/jwish).")
    end)
    sheetBtn:SetScript("OnLeave", UI.HideTip)
    sheetBtn:SetShown(JQ.IsEnabled(KEY))
end
if CreateFrame then
    local boot = CreateFrame("Frame")
    boot:RegisterEvent("PLAYER_LOGIN")
    boot:SetScript("OnEvent", function()
        if not PaperDollFrame then return end
        PaperDollFrame:HookScript("OnShow", function()
            JQ.Try("wishlist: character screen button", SheetButton)
            if sheetBtn then sheetBtn:SetShown(JQ.IsEnabled(KEY)) end
        end)
    end)
end

if SlashCmdList then
    SLASH_JASEQOLWISH1 = "/jwish"
    SLASH_JASEQOLWISH2 = "/jwishlist"
    SlashCmdList.JASEQOLWISH = Toggle
    JQ.Slash = JQ.Slash or {}
    JQ.Slash["/jwish"] = "Wishlist"
end

-- (set here so the wishlist's own onDisable, for the character sheet, still runs)
local mod = JQ.byKey[KEY]
local wasDisable = mod.onDisable
mod.onDisable = function(...)
    if win then win:Hide() end
    if sheetBtn then sheetBtn:Hide() end
    if wasDisable then return wasDisable(...) end
end
