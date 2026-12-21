-------------------------------------------------------------------------------
--  JaseTools: Hand-in counter
--
--  Pick items (from your bags, by drag and drop, or by ID) and currencies.
--  Each one gets a live count. Give it a hand-in size (say 8 beads a hand-in)
--  plus the rep and XP one hand-in pays, and it shows how many hand-ins you
--  hold and what they are worth. Hand-ins for the faction you are watching
--  are drawn on EllesmereUI's reputation bar as a lighter stretch after the
--  fill: where the bar will be once everything in your bags is handed in
--  (its own switch, handInRepBar).
--
--  The three numbers can be typed in, or learned: when you complete a quest
--  the module sees how many of a tracked item left your bags, the rep gained
--  and the XP paid, and stores them (per tracker, can be switched off).
--
--  Saved in JaseQoLDB.handIn = { trackers = { { kind = "item"|"currency", id,
--  per, rep, xp, factionID, factionName, auto } }, factions = { { id, name } },
--  pos, shown }.
--
--  /jhandin            show or hide the window
--  /jhandin add 12345  count an item by ID    /jhandin addcur 123  a currency
-------------------------------------------------------------------------------
local _, JQ = ...
local UI = JQ.UI
local KEY, BAR_KEY = "handInCounter", "handInRepBar"

JQ.AddModule({
    key = KEY,
    label = "Hand-in counter",
    description = "A small panel that counts your hand-in items and the rep and XP they will pay (/jhandin).",
    longDescription = "/jhandin: a small panel that counts the items and currencies you pick (from your bags, by dropping one on it, or by ID) and shows how many hand-ins they make, how many more you need for the next, and the reputation and XP they pay. Hand-in size, rep and XP can be typed in, or are learned when you hand in. Under the counters is a reputation bar for each faction they hand in to, with the hand-ins drawn on it; + Add > Reputations adds a bar for any other faction.",
    default = true,
})
JQ.AddModule({
    key = BAR_KEY,
    label = "Hand-ins on the reputation bar",
    description = "Draws your waiting hand-ins on EllesmereUI's reputation bar. Needs Hand-in counter.",
    longDescription = "Draws the hand-ins in your bags on EllesmereUI's reputation bar: a lighter stretch after the fill, up to where the bar will be once they are handed in, and the same numbers in the bar's tooltip. Only for the faction you are watching.",
    default = true,
})

local floor, min, max = math.floor, math.min, math.max

local DB
local AR, AG, AB = UI.Accent()
local IR, IG, IB = UI.RGB(UI.INK)
local MR, MG, MB = UI.RGB(UI.MUTED)

local function Secret(v) return issecretvalue ~= nil and issecretvalue(v) or false end
local function Num(n) return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n) end

-------------------------------------------------------------------------------
--  Data
-------------------------------------------------------------------------------
local function Count(t)
    if t.kind == "currency" then
        local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo.GetCurrencyInfo(t.id)
        local q = info and info.quantity
        if type(q) ~= "number" or Secret(q) then return 0 end
        return q
    end
    local n
    if C_Item and C_Item.GetItemCount then n = C_Item.GetItemCount(t.id, false)
    elseif GetItemCount then n = GetItemCount(t.id, false) end
    if type(n) ~= "number" or Secret(n) then return 0 end
    return n
end

local function NameIcon(t)
    if t.kind == "currency" then
        local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo.GetCurrencyInfo(t.id)
        if info and info.name then
            t.name = info.name
            return info.name, info.iconFileID
        end
        return t.name or ("Currency " .. t.id), 134400
    end
    local name
    if C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(t.id)
    elseif GetItemInfo then name = GetItemInfo(t.id) end
    local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(t.id)
    if name then
        t.name = name
    elseif C_Item and C_Item.RequestLoadItemDataByID then
        C_Item.RequestLoadItemDataByID(t.id)    -- GET_ITEM_INFO_RECEIVED repaints
    end
    return name or t.name or ("Item " .. t.id), icon or 134400
end

local function HandIns(t, count)
    local per = t.per or 0
    if per <= 0 then return 0, 0 end
    return floor(count / per), count % per
end

local function Find(kind, id)
    for i, t in ipairs(DB.trackers) do
        if t.kind == kind and t.id == id then return i, t end
    end
end

local Refresh, QueueRefresh, OpenEditor     -- forward

local function AddTracker(kind, id)
    id = tonumber(id)
    if not id or id <= 0 then return end
    id = floor(id)
    local i = Find(kind, id)
    if i then
        JQ.Print("Already counting that one.")
        return i
    end
    -- items are taken as given: the name fills in once the game has it
    if kind == "currency" then
        local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo.GetCurrencyInfo(id)
        if not info or not info.name or info.name == "" then
            JQ.Print("No currency with ID " .. id .. ".")
            return
        end
    end
    DB.trackers[#DB.trackers + 1] = { kind = kind, id = id, per = 0, rep = 0, xp = 0, auto = true }
    Refresh()
    return #DB.trackers
end

-- An item on the cursor (dragged from a bag) becomes a tracker.
local function TakeCursor()
    local what, id = GetCursorInfo()
    if what == "item" and id then
        ClearCursor()
        AddTracker("item", id)
        return true
    end
end

-------------------------------------------------------------------------------
--  Watched faction (the one on the reputation bar)
-------------------------------------------------------------------------------
local function Watched()
    local d = C_Reputation and C_Reputation.GetWatchedFactionData and C_Reputation.GetWatchedFactionData()
    if d and d.name and d.name ~= "" then return d.factionID, d.name end
    if GetWatchedFactionInfo then
        local name, _, _, _, _, factionID = GetWatchedFactionInfo()
        if name then return factionID, name end
    end
end

local function IsWatched(t, wid, wname)
    if not wname then return false end
    if t.factionID and wid and t.factionID == wid then return true end
    return t.factionName ~= nil and t.factionName == wname
end

local function FactionIDByName(name)
    local wid, wname = Watched()
    if wname == name then return wid end
    if C_Reputation and C_Reputation.GetNumFactions and C_Reputation.GetFactionDataByIndex then
        for i = 1, C_Reputation.GetNumFactions() do
            local d = C_Reputation.GetFactionDataByIndex(i)
            if d and d.name == name then return d.factionID end
        end
    end
end

-------------------------------------------------------------------------------
--  Small widgets
-------------------------------------------------------------------------------
local function Panel(name, parent, w, h)
    local f = CreateFrame("Frame", name, parent or UIParent)
    f:SetSize(w, h)
    UI.Surface(f)   -- (it floats on the game world)
    f:EnableMouse(true)
    return f
end

-- A number box: no box, one rule under the figure.
local function NumBox(parent, w)
    local e = CreateFrame("EditBox", nil, parent)
    e:SetSize(w or 70, 20)
    e:SetAutoFocus(false)
    e:SetTextInsets(4, 4, 0, 0)
    UI.SetFont(e, 12)
    e:SetTextColor(IR, IG, IB)
    UI.Rule(e, "BOTTOM"):SetColorTexture(UI.RGB(UI.MUTED, 0.7))
    e:SetNumeric(true)
    e:SetMaxLetters(9)
    e:SetScript("OnEnterPressed", e.ClearFocus)
    e:SetScript("OnEscapePressed", e.ClearFocus)
    return e
end

-------------------------------------------------------------------------------
--  Main window: one row per tracker
-------------------------------------------------------------------------------
local ROW_H, WIDTH, HEAD = 38, 280, 24
local main, editor, picker
local rows = {}

-------------------------------------------------------------------------------
--  Reputation bars: one under the counters for every faction a counter hands
--  in to, and for any faction added from the picker's Reputations tab
--  (DB.factions = { { id, name } }). The game only watches one faction; these
--  read each faction's standing themselves, and draw its hand-ins the same
--  way as on the big bar.
-------------------------------------------------------------------------------
local BAR_H = 24
local BAR_W = WIDTH - 14
local repBars = {}
local PaintRows   -- forward

-- name, standing text, current, maximum, reaction, capped
local function FactionData(id)
    local d = id and C_Reputation and C_Reputation.GetFactionDataByID and C_Reputation.GetFactionDataByID(id)
    if not d or not d.name then return end
    local reaction = d.reaction or 4
    local standing = _G["FACTION_STANDING_LABEL" .. reaction] or ""
    local lo, hi, cur = d.currentReactionThreshold or 0, d.nextReactionThreshold or 0, d.currentStanding or 0
    local f = C_GossipInfo and C_GossipInfo.GetFriendshipReputation and C_GossipInfo.GetFriendshipReputation(id)
    if f and f.friendshipFactionID and f.friendshipFactionID > 0 then
        standing, lo, cur = f.reaction or standing, f.reactionThreshold or 0, f.standing or 0
        hi = f.nextThreshold or lo
    end
    if Secret(cur) or Secret(lo) or Secret(hi) then return end
    if hi - lo <= 0 then return d.name, standing, 1, 1, reaction, true end
    return d.name, standing, cur - lo, hi - lo, reaction, false
end

local function HasFaction(id)
    for i, f in ipairs(DB.factions) do
        if f.id == id then return i end
    end
end

-- Every bar to show: the ones you added first, then the counters' factions.
-- Each gets the hand-ins (count and rep) the counters hold for it.
local function BarList()
    local list, seen = {}, {}
    local function add(id, name, index)
        local key = id or name
        if not key or seen[key] then return end
        local e = { id = id, name = name, index = index, gain = 0, count = 0 }
        seen[key] = e
        list[#list + 1] = e
    end
    for i, f in ipairs(DB.factions) do add(f.id, f.name, i) end
    for _, t in ipairs(DB.trackers) do
        if t.factionName and not t.factionID then t.factionID = FactionIDByName(t.factionName) end
        add(t.factionID, t.factionName)
        local e = seen[t.factionID or t.factionName or false]
        if e and (t.rep or 0) > 0 then
            local n = HandIns(t, Count(t))
            e.gain, e.count = e.gain + n * t.rep, e.count + n
        end
    end
    return list
end

local function BarTooltip(self)
    local e = self.entry
    if not e then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(e.shown or e.name or "?", IR, IG, IB)
    if e.maximum then
        GameTooltip:AddDoubleLine("Standing", e.standing or "", IR, IG, IB, IR, IG, IB)
        if not e.capped then
            GameTooltip:AddDoubleLine("Reputation", ("%s / %s (%.1f%%)"):format(Num(e.current), Num(e.maximum),
                e.current / e.maximum * 100), IR, IG, IB, IR, IG, IB)
        end
        if e.gain > 0 then
            GameTooltip:AddDoubleLine("Hand-ins in your bags", e.count .. "  (+" .. Num(e.gain) .. ")", AR, AG, AB, IR, IG, IB)
            if not e.capped then
                local after = e.current + e.gain
                if after >= e.maximum then
                    GameTooltip:AddDoubleLine("After handing in", "next rank, +" .. Num(after - e.maximum) .. " into it", IR, IG, IB, IR, IG, IB)
                else
                    GameTooltip:AddDoubleLine("After handing in", ("%s / %s (%.1f%%)"):format(Num(after), Num(e.maximum),
                        after / e.maximum * 100), IR, IG, IB, IR, IG, IB)
                end
            end
        end
    else
        GameTooltip:AddLine("The game hasn't told JaseTools about this faction yet.", MR, MG, MB, true)
    end
    if e.index then GameTooltip:AddLine("Right-click to take this bar away.", MR, MG, MB) end
    GameTooltip:Show()
end

local function MakeBar(i)
    local b = CreateFrame("Button", nil, main)
    b:SetSize(BAR_W, BAR_H - 4)
    -- no outline: the unfilled part of the bar is the rule colour
    UI.Fill(b, UI.RGB(UI.RULE, 1))
    b.bar = CreateFrame("StatusBar", nil, b)
    b.bar:SetPoint("TOPLEFT", 1, -1)
    b.bar:SetPoint("BOTTOMRIGHT", -1, 1)
    b.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    b.bar:SetMinMaxValues(0, 1)
    local top = CreateFrame("Frame", nil, b.bar)
    top:SetAllPoints()
    b.gain = top:CreateTexture(nil, "ARTWORK")
    b.gain:SetColorTexture(UI.RGB(UI.INK, 0.30))
    b.mark = top:CreateTexture(nil, "OVERLAY")
    b.mark:SetColorTexture(UI.RGB(UI.INK, 0.95))
    b.mark:SetWidth(2)
    b.value = UI.Text(top, 10, nil, nil, nil, "RIGHT")
    b.value:SetPoint("RIGHT", -5, 0)
    b.name = UI.Text(top, 10)
    b.name:SetPoint("LEFT", 5, 0)
    b.name:SetPoint("RIGHT", b.value, "LEFT", -6, 0)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnEnter", BarTooltip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnClick", function(self, button)
        local e = self.entry
        if button == "RightButton" and e and e.index and DB.factions[e.index] then
            table.remove(DB.factions, e.index)
            GameTooltip:Hide()
            Refresh()
        end
    end)
    repBars[i] = b
    return b
end

-- Lays the bars out from `top` (pixels below the window's top edge); returns
-- the height they take.
local function PaintBars(top)
    local list = BarList()
    local inner = BAR_W - 2
    for i, e in ipairs(list) do
        local b = repBars[i] or MakeBar(i)
        b.entry = e
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 7, -(top + 4 + (i - 1) * BAR_H))
        local name, standing, current, maximum, reaction, capped = FactionData(e.id)
        e.shown, e.standing, e.current, e.maximum, e.capped = name, standing, current, maximum, capped
        b.name:SetText(name or e.name or "?")
        local c = FACTION_BAR_COLORS and FACTION_BAR_COLORS[reaction or 4]
        if c then b.bar:SetStatusBarColor(c.r, c.g, c.b, 0.85) else b.bar:SetStatusBarColor(AR, AG, AB, 0.85) end
        local plus = e.gain > 0 and ("  |cff" .. UI.AccentHex() .. "+" .. Num(e.gain) .. "|r") or ""
        if not maximum then
            b.bar:SetValue(0)
            b.value:SetText(plus)
            b.gain:Hide(); b.mark:Hide()
        elseif capped then
            b.bar:SetValue(1)
            b.value:SetText(standing .. plus)
            b.gain:Hide(); b.mark:Hide()
        else
            local from = min(1, max(0, current / maximum))
            local to = min(1, (current + e.gain) / maximum)
            b.bar:SetValue(from)
            b.value:SetText(standing .. "  " .. Num(current) .. "/" .. Num(maximum) .. plus)
            local show = e.gain > 0
            b.gain:SetShown(show); b.mark:SetShown(show)
            if show then
                b.gain:ClearAllPoints()
                b.gain:SetPoint("TOPLEFT", b.bar, "TOPLEFT", from * inner, 0)
                b.gain:SetPoint("BOTTOMLEFT", b.bar, "BOTTOMLEFT", from * inner, 0)
                b.gain:SetWidth(max(1, (to - from) * inner))
                b.mark:ClearAllPoints()
                b.mark:SetPoint("TOPLEFT", b.bar, "TOPLEFT", max(0, to * inner - 2), 0)
                b.mark:SetPoint("BOTTOMLEFT", b.bar, "BOTTOMLEFT", max(0, to * inner - 2), 0)
            end
        end
        b:Show()
    end
    for i = #list + 1, #repBars do repBars[i]:Hide() end
    return #list > 0 and (#list * BAR_H + 6) or 0
end

local function RowTooltip(self)
    local t = DB.trackers[self.index]
    if not t then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if t.kind == "currency" and GameTooltip.SetCurrencyByID then
        GameTooltip:SetCurrencyByID(t.id)
    elseif t.kind == "item" and GameTooltip.SetItemByID then
        GameTooltip:SetItemByID(t.id)
    else
        GameTooltip:SetText((NameIcon(t)))
    end
    local c = Count(t)
    local n, left = HandIns(t, c)
    GameTooltip:AddLine(" ")
    if (t.per or 0) > 0 then
        GameTooltip:AddDoubleLine("Hand-ins ready", n .. "  (" .. t.per .. " each)", IR, IG, IB, AR, AG, AB)
        if left > 0 then
            GameTooltip:AddDoubleLine("For the next one", (t.per - left) .. " more", IR, IG, IB, IR, IG, IB)
        end
        if (t.rep or 0) > 0 then
            GameTooltip:AddDoubleLine("Reputation" .. (t.factionName and (" (" .. t.factionName .. ")") or ""),
                "+" .. Num(n * t.rep), IR, IG, IB, IR, IG, IB)
        end
        if (t.xp or 0) > 0 then
            GameTooltip:AddDoubleLine("Experience", "+" .. Num(n * t.xp), IR, IG, IB, IR, IG, IB)
        end
    end
    GameTooltip:AddLine("Click to set up the hand-in.", MR, MG, MB)
    GameTooltip:Show()
end

local function MakeRow(i)
    local r = CreateFrame("Button", nil, main)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", 1, -(HEAD + (i - 1) * ROW_H))
    r:SetPoint("TOPRIGHT", -1, -(HEAD + (i - 1) * ROW_H))
    UI.Hover(r)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(28, 28)
    r.icon:SetPoint("LEFT", 6, 0)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.count = UI.Text(r, 15, nil, nil, nil, "RIGHT")
    r.count:SetPoint("TOPRIGHT", -8, -4)
    r.name = UI.Text(r, 12)
    r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 0)
    r.name:SetPoint("RIGHT", r.count, "LEFT", -6, 0)
    r.sub = UI.Text(r, 11)
    r.sub:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, 0)
    r.reward = UI.Text(r, 11, nil, nil, nil, "RIGHT")
    r.reward:SetPoint("BOTTOMRIGHT", -8, 5)
    r.reward:SetTextColor(MR, MG, MB)
    -- the count on the left stops where the reward on the right begins: they never run into each other
    r.sub:SetPoint("RIGHT", r.reward, "LEFT", -6, 0)
    r.index = i
    r:SetScript("OnEnter", RowTooltip)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r:SetScript("OnClick", function(self)
        if TakeCursor() then return end
        OpenEditor(self.index)
    end)
    r:SetScript("OnReceiveDrag", TakeCursor)
    rows[i] = r
    return r
end

function PaintRows()
    if not main or not main:IsShown() then return end
    local list = DB.trackers
    for i, t in ipairs(list) do
        local r = rows[i] or MakeRow(i)
        local name, icon = NameIcon(t)
        local c = Count(t)
        local n, left = HandIns(t, c)
        r.icon:SetTexture(icon)
        r.name:SetText(name)
        r.count:SetText(Num(c))
        if (t.per or 0) > 0 then
            if n > 0 then
                r.count:SetTextColor(AR, AG, AB)
                r.sub:SetFormattedText("|cff%s%d hand-in%s|r%s", UI.AccentHex(), n, n == 1 and "" or "s",
                    left > 0 and ("  +" .. left .. "/" .. t.per) or "")
            else
                r.count:SetTextColor(IR, IG, IB)
                r.sub:SetFormattedText("|cff" .. UI.MUTED_HEX .. "%d more for a hand-in|r", t.per - left)
            end
            local parts = {}
            if (t.rep or 0) > 0 and n > 0 then parts[#parts + 1] = "+" .. Num(n * t.rep) .. " rep" end
            if (t.xp or 0) > 0 and n > 0 then parts[#parts + 1] = "+" .. Num(n * t.xp) .. " xp" end
            r.reward:SetText(table.concat(parts, "  "))
        else
            r.count:SetTextColor(IR, IG, IB)
            r.sub:SetText("|cff" .. UI.MUTED_HEX .. "click to set the hand-in|r")
            r.reward:SetText("")
        end
        r:Show()
    end
    for i = #list + 1, #rows do rows[i]:Hide() end
    main.empty:SetShown(#list == 0)
    local top = HEAD + max(1, #list) * ROW_H
    main:SetHeight(top + PaintBars(top) + 1)
end

local BuildEditor, BuildPicker   -- forward

-- The editor and the "+ Add" picker open beside the counter: on its right,
-- or on its left when the right would be off the screen.
local function PlaceBeside(f)
    if not (f and main) then return end
    local right, screen = main:GetRight(), UIParent:GetRight()
    f:ClearAllPoints()
    if right and screen and right + 4 + (f:GetWidth() or 0) > screen then
        f:SetPoint("TOPRIGHT", main, "TOPLEFT", -4, 0)
    else
        f:SetPoint("TOPLEFT", main, "TOPRIGHT", 4, 0)
    end
end

local function BuildMain()
    main = Panel("HandInCounterFrame", UIParent, WIDTH, HEAD + ROW_H)
    main:SetFrameStrata("MEDIUM")
    main:SetClampedToScreen(true)
    main:SetMovable(true)
    main:RegisterForDrag("LeftButton")
    local p = DB.pos
    if p then
        main:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        main:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
    end
    main:SetScript("OnDragStart", main.StartMoving)
    main:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        -- keep the top edge fixed: the window grows downward as rows are added
        local left, top = self:GetLeft(), self:GetTop()
        self:ClearAllPoints()
        self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        DB.pos = { "TOPLEFT", "BOTTOMLEFT", left, top }
    end)
    main:SetScript("OnMouseUp", TakeCursor)
    main:SetScript("OnReceiveDrag", TakeCursor)
    main:SetScript("OnShow", function() DB.shown = true; PaintRows() end)
    main:SetScript("OnHide", function() DB.shown = false end)

    local title = UI.Text(main, 13)
    title:SetPoint("TOPLEFT", 8, -6)
    title:SetText("Hand-in counter")
    title:SetTextColor(AR, AG, AB)

    local close = UI.Button(main, "x", 18, 18)
    close:SetPoint("TOPRIGHT", -3, -3)
    close:SetScript("OnClick", function() main:Hide() end)

    local add = UI.Button(main, "+ Add", 50, 18)
    add:SetPoint("RIGHT", close, "LEFT", -3, 0)
    add:SetScript("OnClick", function()
        if not picker then BuildPicker() end
        if editor then editor:Hide() end
        PlaceBeside(picker)
        picker:SetShown(not picker:IsShown())
    end)

    main.empty = UI.Text(main, 11, nil, nil, nil, "CENTER")
    main.empty:SetPoint("TOPLEFT", 8, -HEAD)
    main.empty:SetPoint("TOPRIGHT", -8, -HEAD)
    main.empty:SetHeight(ROW_H)
    main.empty:SetWordWrap(true)
    main.empty:SetTextColor(MR, MG, MB)
    main.empty:SetText("Press + Add, or drop an item from your bags here.")
end

-------------------------------------------------------------------------------
--  Editor: the hand-in for one tracker
-------------------------------------------------------------------------------
function BuildEditor()
    editor = Panel("HandInCounterEditor", main, 250, 216)
    editor:SetPoint("TOPLEFT", main, "TOPRIGHT", 4, 0)
    editor:SetFrameStrata("HIGH")
    editor:Hide()

    editor.title = UI.Text(editor, 13)
    editor.title:SetPoint("TOPLEFT", 10, -8)
    editor.title:SetPoint("RIGHT", -10, 0)

    local function Field(label, y, key)
        local l = UI.Text(editor, 11)
        l:SetPoint("TOPLEFT", 10, y - 4)
        l:SetText(label)
        local e = NumBox(editor, 76)
        e:SetPoint("TOPRIGHT", -10, y)
        e:SetScript("OnTextChanged", function(self, user)
            if not user then return end
            local t = DB.trackers[editor.index]
            if not t then return end
            t[key] = tonumber(self:GetText()) or 0
            QueueRefresh()
        end)
        editor[key] = e
    end
    Field("Items per hand-in", -32, "per")
    Field("Reputation per hand-in", -58, "rep")
    Field("XP per hand-in", -84, "xp")

    local fl = UI.Text(editor, 11)
    fl:SetPoint("TOPLEFT", 10, -114)
    fl:SetText("Faction")
    editor.faction = UI.Text(editor, 11, nil, nil, nil, "RIGHT")
    editor.faction:SetPoint("TOPRIGHT", -10, -114)
    editor.faction:SetPoint("LEFT", fl, "RIGHT", 6, 0)

    local use = UI.Button(editor, "Use the faction on my rep bar", 230, 20)
    use:SetPoint("TOPLEFT", 10, -132)
    use:SetScript("OnClick", function()
        local t = DB.trackers[editor.index]
        if not t then return end
        local id, name = Watched()
        if not name then
            JQ.Print("You are not watching a faction. Open your Reputation list, click a faction and tick \"Show as experience bar\", then press this again.")
            return
        end
        t.factionID, t.factionName = id, name
        OpenEditor(editor.index)
        Refresh()
    end)

    -- a switch: the inverted block when it is on
    local cb = UI.Button(editor, "Update these when I hand in", 230, 20)
    cb:SetPoint("TOPLEFT", 10, -157)
    function cb:SetChecked(on) self:SetOn(on and true or false) end
    function cb:GetChecked() return self.on and true or false end
    cb:SetScript("OnClick", function(self)
        self:SetChecked(not self:GetChecked())
        local t = DB.trackers[editor.index]
        if t then t.auto = self:GetChecked() and true or false end
    end)
    editor.auto = cb

    local remove = UI.Button(editor, "Stop counting", 110, 20)
    remove:SetPoint("BOTTOMLEFT", 10, 10)
    remove:SetScript("OnClick", function()
        if DB.trackers[editor.index] then table.remove(DB.trackers, editor.index) end
        editor:Hide()
        Refresh()
    end)
    local done = UI.Button(editor, "Done", 110, 20)
    done:SetPoint("BOTTOMRIGHT", -10, 10)
    done:SetScript("OnClick", function() editor:Hide() end)
end

function OpenEditor(index)
    local t = DB.trackers[index]
    if not t then return end
    if not editor then BuildEditor() end
    if picker then picker:Hide() end
    editor.index = index
    editor.title:SetText((NameIcon(t)))
    editor.per:SetText(tostring(t.per or 0))
    editor.rep:SetText(tostring(t.rep or 0))
    editor.xp:SetText(tostring(t.xp or 0))
    editor.faction:SetText(t.factionName or "|cff" .. UI.MUTED_HEX .. "none|r")
    editor.auto:SetChecked(t.auto ~= false)
    PlaceBeside(editor)
    editor:Show()
end

-------------------------------------------------------------------------------
--  Picker: bag items, currencies, or an ID
-------------------------------------------------------------------------------
local COLS, CELL = 7, 34
local cells = {}

local function BagItems()
    local seen, list = {}, {}
    if not (C_Container and C_Container.GetContainerNumSlots) then return list end
    local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
    for bag = 0, last do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local id = info and info.itemID
            if id then
                local e = seen[id]
                if not e then
                    e = { kind = "item", id = id, icon = info.iconFileID, count = 0 }
                    seen[id] = e
                    list[#list + 1] = e
                end
                e.count = e.count + (info.stackCount or 1)
            end
        end
    end
    return list
end

local function Currencies()
    local list = {}
    local C = C_CurrencyInfo
    if not (C and C.GetCurrencyListSize and C.GetCurrencyListInfo) then return list end
    for i = 1, C.GetCurrencyListSize() do
        local info = C.GetCurrencyListInfo(i)
        if info and not info.isHeader and info.name then
            local id = info.currencyID
            if not id and C.GetCurrencyListLink then
                local link = C.GetCurrencyListLink(i)
                id = link and tonumber(link:match("currency:(%d+)"))
            end
            if id then
                list[#list + 1] = { kind = "currency", id = id, icon = info.iconFileID, count = info.quantity or 0 }
            end
        end
    end
    return list
end

local function MakeCell(i)
    local b = CreateFrame("Button", nil, picker.child)
    b:SetSize(CELL - 2, CELL - 2)
    local col, row = (i - 1) % COLS, floor((i - 1) / COLS)
    b:SetPoint("TOPLEFT", col * CELL, -row * CELL)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    UI.Hover(b)
    b.count = UI.Text(b, 10, nil, nil, nil, "RIGHT")
    UI.SetFont(b.count, 10, "OUTLINE")   -- (it sits on an icon)
    b.count:SetPoint("BOTTOMRIGHT", -1, 1)
    b.tick = b:CreateTexture(nil, "OVERLAY")
    b.tick:SetAllPoints()
    b.tick:SetColorTexture(AR, AG, AB, 0.35)
    b:SetScript("OnEnter", function(self)
        local e = self.entry
        if not e then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if e.kind == "currency" and GameTooltip.SetCurrencyByID then
            GameTooltip:SetCurrencyByID(e.id)
        elseif e.kind == "item" and GameTooltip.SetItemByID then
            GameTooltip:SetItemByID(e.id)
        end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnClick", function(self)
        local e = self.entry
        if not e then return end
        local i = Find(e.kind, e.id)
        if i then
            OpenEditor(i)
        else
            local added = AddTracker(e.kind, e.id)
            if added then OpenEditor(added) end
        end
    end)
    cells[i] = b
    return b
end

local REP_H = 20
local repRows = {}

local function Factions()
    local list = {}
    local R = C_Reputation
    if not (R and R.GetNumFactions and R.GetFactionDataByIndex) then return list end
    for i = 1, R.GetNumFactions() do
        local d = R.GetFactionDataByIndex(i)
        if d and d.name and d.factionID and d.factionID > 0 and (not d.isHeader or d.isHeaderWithRep) then
            list[#list + 1] = { id = d.factionID, name = d.name,
                standing = _G["FACTION_STANDING_LABEL" .. (d.reaction or 4)] or "" }
        end
    end
    return list
end

local function MakeRepRow(i)
    local b = CreateFrame("Button", nil, picker.child)
    b:SetSize(COLS * CELL, REP_H)
    b:SetPoint("TOPLEFT", 0, -(i - 1) * REP_H)
    b.tick = UI.Fill(b, AR, AG, AB, 1)   -- picked: the inverted block
    UI.Hover(b)
    b.standing = UI.Text(b, 10, MR, MG, MB, "RIGHT")
    b.standing:SetPoint("RIGHT", -4, 0)
    b.name = UI.Text(b, 11)
    b.name:SetPoint("LEFT", 4, 0)
    b.name:SetPoint("RIGHT", b.standing, "LEFT", -6, 0)
    b:SetScript("OnClick", function(self)
        local e = self.entry
        if not e then return end
        local at = HasFaction(e.id)
        if at then
            table.remove(DB.factions, at)
        else
            DB.factions[#DB.factions + 1] = { id = e.id, name = e.name }
        end
        Refresh()
    end)
    repRows[i] = b
    return b
end

local function PaintPicker()
    if not picker or not picker:IsShown() then return end
    local mode = picker.mode
    picker.bagsBtn:SetOn(mode == "item")
    picker.curBtn:SetOn(mode == "currency")
    picker.repBtn:SetOn(mode == "rep")
    local items = mode == "currency" and Currencies() or mode == "item" and BagItems() or {}
    local reps = mode == "rep" and Factions() or {}
    for i, e in ipairs(items) do
        local b = cells[i] or MakeCell(i)
        b.entry = e
        b.icon:SetTexture(e.icon or 134400)
        b.count:SetText(e.count > 1 and (e.count > 9999 and floor(e.count / 1000) .. "k" or e.count) or "")
        b.tick:SetShown(Find(e.kind, e.id) ~= nil)
        b:Show()
    end
    for i = #items + 1, #cells do cells[i]:Hide() end
    for i, e in ipairs(reps) do
        local b = repRows[i] or MakeRepRow(i)
        b.entry = e
        b.name:SetText(e.name)
        b.standing:SetText(e.standing)
        local on = HasFaction(e.id) ~= nil
        b.tick:SetShown(on)
        UI.InvertText(b.name, on)
        UI.InvertText(b.standing, on, MR, MG, MB)
        b:Show()
    end
    for i = #reps + 1, #repRows do repRows[i]:Hide() end
    picker.child:SetHeight(max(1, mode == "rep" and #reps * REP_H or math.ceil(#items / COLS) * CELL))
    picker.none:SetShown(#items + #reps == 0)
    picker.none:SetText(mode == "rep" and "No reputations. Open your reputation list (U) once, with its headings expanded." or "Nothing here.")
end

function BuildPicker()
    picker = Panel("HandInCounterPicker", main, COLS * CELL + 44, 300)
    picker:SetPoint("TOPLEFT", main, "TOPRIGHT", 4, 0)
    picker:SetFrameStrata("HIGH")
    picker:Hide()
    picker.mode = "item"

    picker.bagsBtn = UI.Button(picker, "My bags", 84, 20)
    picker.bagsBtn:SetPoint("TOPLEFT", 10, -8)
    picker.bagsBtn:SetScript("OnClick", function() picker.mode = "item"; PaintPicker() end)
    picker.curBtn = UI.Button(picker, "Currencies", 84, 20)
    picker.curBtn:SetPoint("LEFT", picker.bagsBtn, "RIGHT", 4, 0)
    picker.curBtn:SetScript("OnClick", function() picker.mode = "currency"; PaintPicker() end)
    picker.repBtn = UI.Button(picker, "Reputations", 84, 20)
    picker.repBtn:SetPoint("LEFT", picker.curBtn, "RIGHT", 4, 0)
    picker.repBtn:SetScript("OnClick", function() picker.mode = "rep"; PaintPicker() end)

    -- (a plain scroll frame: the mouse wheel moves it, and a thin thumb shows where you are)
    local scroll = CreateFrame("ScrollFrame", "HandInCounterPickerScroll", picker)
    scroll:SetPoint("TOPLEFT", 10, -34)
    scroll:SetPoint("BOTTOMRIGHT", -30, 40)
    picker.child = CreateFrame("Frame", nil, scroll)
    picker.child:SetSize(COLS * CELL, 1)
    scroll:SetScrollChild(picker.child)
    local thumb = picker:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(UI.RGB(UI.MUTED, 0.6))
    thumb:SetWidth(4)
    local function PlaceThumb()
        local range = scroll:GetVerticalScrollRange() or 0
        local h = scroll:GetHeight() or 0
        thumb:SetShown(range > 0 and h > 0)
        if range <= 0 or h <= 0 then
            if (scroll:GetVerticalScroll() or 0) ~= 0 then scroll:SetVerticalScroll(0) end
            return
        end
        local now = scroll:GetVerticalScroll() or 0
        local at = min(range, max(0, now))
        if at ~= now then scroll:SetVerticalScroll(at) end
        local th = max(20, h * h / (h + range))
        thumb:SetHeight(th)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 8, -(h - th) * at / range)
    end
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local range = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(min(range, max(0, (self:GetVerticalScroll() or 0) - delta * CELL)))
        PlaceThumb()
    end)
    scroll:SetScript("OnScrollRangeChanged", PlaceThumb)

    picker.none = UI.Text(picker, 11, nil, nil, nil, "CENTER")
    picker.none:SetPoint("CENTER", scroll, "CENTER")
    picker.none:SetText("Nothing here.")
    picker.none:SetWidth(COLS * CELL - 10)
    picker.none:SetWordWrap(true)
    picker.none:SetTextColor(MR, MG, MB)

    -- by ID, for things you do not hold yet
    local l = UI.Text(picker, 11)
    l:SetPoint("BOTTOMLEFT", 10, 15)
    l:SetText("ID")
    local box = NumBox(picker, 70)
    box:SetPoint("LEFT", l, "RIGHT", 10, 0)
    local function AddID(kind)
        local i = AddTracker(kind, box:GetText())
        if i then
            box:SetText("")
            box:ClearFocus()
            OpenEditor(i)
        end
    end
    box:SetScript("OnEnterPressed", function() AddID("item") end)
    local addItem = UI.Button(picker, "Add item", 74, 20)
    addItem:SetPoint("LEFT", box, "RIGHT", 6, 0)
    addItem:SetScript("OnClick", function() AddID("item") end)
    local addCur = UI.Button(picker, "Add currency", 86, 20)
    addCur:SetPoint("LEFT", addItem, "RIGHT", 4, 0)
    addCur:SetScript("OnClick", function() AddID("currency") end)

    picker:SetScript("OnShow", PaintPicker)
end

-------------------------------------------------------------------------------
--  Reputation bar overlay (EllesmereUI's bar: EllesmereEAB_RepBar)
--
--  The bar stashes the numbers it shows (_tipCurrent / _tipMaximum, already
--  right for friendships, paragon and renown), so the overlay reads those.
-------------------------------------------------------------------------------
local overlay

local function BuildOverlay(holder, bar)
    overlay = CreateFrame("Frame", nil, bar)
    overlay:SetAllPoints(bar)
    overlay:SetFrameLevel(bar:GetFrameLevel() + 1)
    overlay.fill = overlay:CreateTexture(nil, "ARTWORK")
    overlay.fill:SetColorTexture(UI.RGB(UI.INK, 0.30))
    overlay.mark = overlay:CreateTexture(nil, "OVERLAY")
    overlay.mark:SetColorTexture(UI.RGB(UI.INK, 0.95))
    overlay.label = UI.Text(overlay, 10, nil, nil, nil, "RIGHT")
    overlay.label:SetPoint("RIGHT", bar, "RIGHT", -5, 0)
    overlay.holder = holder
    holder:HookScript("OnEnter", function(self)
        local o = overlay
        if not (o:IsShown() and o.gain and GameTooltip:IsOwned(self)) then return end
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Hand-ins in your bags", o.count .. "  (+" .. Num(o.gain) .. ")",
            AR, AG, AB, IR, IG, IB)
        if o.over > 0 then
            GameTooltip:AddDoubleLine("After handing in", "next rank, +" .. Num(o.over) .. " into it", IR, IG, IB, IR, IG, IB)
        else
            GameTooltip:AddDoubleLine("After handing in",
                ("%s / %s (%.1f%%)"):format(Num(o.after), Num(o.maximum), o.after / o.maximum * 100), IR, IG, IB, IR, IG, IB)
        end
        GameTooltip:Show()
    end)
    holder:HookScript("OnSizeChanged", function() QueueRefresh() end)
    holder:HookScript("OnShow", function() QueueRefresh() end)
end

local function PaintOverlay()
    local holder = _G.EllesmereEAB_RepBar
    local bar = holder and holder._bar
    if not bar then return end
    if not overlay and not (DB and JQ.IsEnabled(KEY) and JQ.IsEnabled(BAR_KEY)) then return end
    if not overlay then BuildOverlay(holder, bar) end
    local o = overlay
    local cur, maximum = holder._tipCurrent, holder._tipMaximum
    local wid, wname = Watched()
    if not JQ.IsEnabled(KEY) or not JQ.IsEnabled(BAR_KEY) or not wname or type(cur) ~= "number" or type(maximum) ~= "number"
        or Secret(cur) or Secret(maximum) or maximum <= 0 then
        o:Hide()
        return
    end
    local gain, count = 0, 0
    for _, t in ipairs(DB.trackers) do
        if (t.rep or 0) > 0 and IsWatched(t, wid, wname) then
            local n = HandIns(t, Count(t))
            gain, count = gain + n * t.rep, count + n
        end
    end
    if gain <= 0 then
        o:Hide()
        return
    end
    local from = min(1, max(0, cur / maximum))
    local to = min(1, (cur + gain) / maximum)
    o.gain, o.count, o.maximum = gain, count, maximum
    o.after = cur + gain
    o.over = max(0, cur + gain - maximum)

    local vertical = bar.GetOrientation and bar:GetOrientation() == "VERTICAL"
    local reverse = bar.GetReverseFill and bar:GetReverseFill()
    local fill, mark = o.fill, o.mark
    fill:ClearAllPoints()
    mark:ClearAllPoints()
    if vertical then
        local h = bar:GetHeight()
        local a, sign = reverse and "TOP" or "BOTTOM", reverse and -1 or 1
        fill:SetPoint(a .. "LEFT", bar, a .. "LEFT", 0, sign * from * h)
        fill:SetPoint(a .. "RIGHT", bar, a .. "RIGHT", 0, sign * from * h)
        fill:SetHeight(max(1, (to - from) * h))
        mark:SetPoint(a .. "LEFT", bar, a .. "LEFT", 0, sign * (to * h - 1))
        mark:SetPoint(a .. "RIGHT", bar, a .. "RIGHT", 0, sign * (to * h - 1))
        mark:SetHeight(2)
        o.label:SetText("")
    else
        local w = bar:GetWidth()
        local a, sign = reverse and "RIGHT" or "LEFT", reverse and -1 or 1
        fill:SetPoint("TOP" .. a, bar, "TOP" .. a, sign * from * w, 0)
        fill:SetPoint("BOTTOM" .. a, bar, "BOTTOM" .. a, sign * from * w, 0)
        fill:SetWidth(max(1, (to - from) * w))
        mark:SetPoint("TOP" .. a, bar, "TOP" .. a, sign * (to * w - 1), 0)
        mark:SetPoint("BOTTOM" .. a, bar, "BOTTOM" .. a, sign * (to * w - 1), 0)
        mark:SetWidth(2)
        if o.over > 0 then
            o.label:SetFormattedText("%dx  next rank +%s", count, Num(o.over))
        else
            o.label:SetFormattedText("%dx  +%s", count, Num(gain))
        end
        o.label:SetShown(w >= 260)
    end
    o:Show()
end

-------------------------------------------------------------------------------
--  Refresh
-------------------------------------------------------------------------------
function Refresh()
    PaintRows()
    PaintPicker()
    PaintOverlay()
end

local queued = false
function QueueRefresh()
    if queued then return end
    queued = true
    -- a moment later, so EllesmereUI's bar has its new numbers first
    C_Timer.After(0.15, function()
        queued = false
        JQ.Try("hand-in counter", Refresh)
    end)
end

-------------------------------------------------------------------------------
--  Learning a hand-in from the game
--
--  QUEST_COMPLETE (the reward page opens): note every tracker's count.
--  QUEST_TURNED_IN: it gives the XP paid. A moment later, any tracker whose
--  count dropped was handed in: the drop is the hand-in size, and the rep
--  comes from the "Reputation with X increased by N." lines in between.
-------------------------------------------------------------------------------
local learn
local REP_PATTERN

local function RepPattern()
    if REP_PATTERN == nil then
        local s = FACTION_STANDING_INCREASED
        if type(s) == "string" then
            s = s:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
            s = s:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
            REP_PATTERN = "^" .. s
        else
            REP_PATTERN = false
        end
    end
    return REP_PATTERN
end

local function Snapshot()
    learn = { counts = {}, gains = {}, xp = 0 }
    for _, t in ipairs(DB.trackers) do learn.counts[t] = Count(t) end
end

local function OnRepMessage(msg)
    if not learn or type(msg) ~= "string" or Secret(msg) then return end
    local pattern = RepPattern()
    if not pattern then return end
    local name, amount = msg:match(pattern)
    amount = tonumber(amount)
    if name and amount then
        learn.gains[#learn.gains + 1] = { name = name, amount = amount }
    end
end

local function FinishLearning()
    local l = learn
    learn = nil
    if not l then return end
    for _, t in ipairs(DB.trackers) do
        local before = l.counts[t]
        local used = before and (before - Count(t)) or 0
        if used > 0 and t.auto ~= false then
            local changed = {}
            if t.per ~= used then
                t.per = used
                changed[#changed + 1] = used .. " per hand-in"
            end
            -- this tracker's own faction if it gained, otherwise the biggest gain
            local best
            for _, g in ipairs(l.gains) do
                if g.name == t.factionName then best = g break end
                if not best or g.amount > best.amount then best = g end
            end
            if best then
                if t.rep ~= best.amount or t.factionName ~= best.name then
                    changed[#changed + 1] = "+" .. best.amount .. " " .. best.name
                end
                t.rep, t.factionName = best.amount, best.name
                t.factionID = FactionIDByName(best.name) or t.factionID
            end
            if l.xp > 0 and t.xp ~= l.xp then
                t.xp = l.xp
                changed[#changed + 1] = "+" .. l.xp .. " xp"
            end
            if #changed > 0 then
                JQ.Print((NameIcon(t)) .. ": " .. table.concat(changed, ", ") .. " (learned from that hand-in).")
            end
        end
    end
    if editor and editor:IsShown() then OpenEditor(editor.index) end
    Refresh()
end

-------------------------------------------------------------------------------
--  Switches, events and slash command
-------------------------------------------------------------------------------
local EVENTS = { "PLAYER_ENTERING_WORLD", "UPDATE_FACTION", "CURRENCY_DISPLAY_UPDATE",
    "GET_ITEM_INFO_RECEIVED", "QUEST_COMPLETE", "QUEST_TURNED_IN", "CHAT_MSG_COMBAT_FACTION_CHANGE" }
local ev = CreateFrame("Frame")

local function ShowWindow(show)
    if show and not main then BuildMain() end
    if main then main:SetShown(show) end
end

local function OnEvent(event, a, b)
    if event == "PLAYER_ENTERING_WORLD" then
        if not main and DB.shown then ShowWindow(true) end
        QueueRefresh()
        C_Timer.After(2, function() JQ.Try("hand-in counter", Refresh) end)   -- the rep bar is built during login
    elseif event == "QUEST_COMPLETE" then
        Snapshot()
    elseif event == "QUEST_TURNED_IN" then
        if not learn then return end
        if type(b) == "number" and not Secret(b) then learn.xp = b end
        C_Timer.After(0.8, function() JQ.Try("hand-in counter (learning)", FinishLearning) end)
    elseif event == "CHAT_MSG_COMBAT_FACTION_CHANGE" then
        OnRepMessage(a)
    else
        QueueRefresh()
    end
end
ev:SetScript("OnEvent", function(_, event, a, b) JQ.Try("hand-in counter", OnEvent, event, a, b) end)

local function Enable()
    JaseQoLDB.handIn = JaseQoLDB.handIn or {}
    DB = JaseQoLDB.handIn
    DB.trackers = DB.trackers or {}
    DB.factions = DB.factions or {}
    -- never shown before: it starts hidden (the J button's menu, the JaseTools
    -- window's Panels list and /jhandin show it). Once shown or hidden by you, it stays that way.
    if DB.shown == nil then DB.shown = #DB.trackers > 0 end
    for _, e in ipairs(EVENTS) do pcall(ev.RegisterEvent, ev, e) end
    if IsLoggedIn and IsLoggedIn() then
        if DB.shown then ShowWindow(true) end
        Refresh()
    end
end

local function Disable()
    ev:UnregisterAllEvents()
    learn = nil
    if main then
        local shown = DB.shown
        main:Hide()
        DB.shown = shown    -- hidden by the switch, not by you
    end
    if overlay then overlay:Hide() end
end

JQ.byKey[KEY].onLoad = function(enabled) if enabled then Enable() end end
JQ.byKey[KEY].onEnable = Enable
JQ.byKey[KEY].onDisable = Disable
JQ.byKey[BAR_KEY].onEnable = function() if DB then Refresh() end end
JQ.byKey[BAR_KEY].onDisable = function() if overlay then overlay:Hide() end end

-- The JaseTools window's menu and the J button's micro menu
JQ.Hub.Register({
    key = "handInPanel", label = "Hand-ins", group = "Panels", micro = "Hand-ins",
    icon = "Interface\\Icons\\INV_Misc_Bag_09",
    tip = "Shows or hides the Hand-in counter (/jhandin).",
    enabled = function() return JQ.IsEnabled(KEY) and DB ~= nil end,
    click = function() ShowWindow(not (main and main:IsShown())) end,
    on = function() return main ~= nil and main:IsShown() end,
})

-- The bags changed (JaseTools' one shared, debounced notice).
JQ.OnBags(function()
    if DB and JQ.IsEnabled(KEY) then QueueRefresh() end
end)

-- Reset panel positions
UI.OnResetPositions(function()
    if not DB then return end
    DB.pos = nil
    if main then
        main:ClearAllPoints()
        main:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
    end
end)

-- The Today page: a line for each tracked hand-in that is ready.
JQ.HandIns = {
    HomeRows = function(head, line)
        if not (DB and JQ.IsEnabled(KEY)) then return end
        local ready = {}
        for _, t in ipairs(DB.trackers or {}) do
            local n = HandIns(t, Count(t))
            if n > 0 then ready[#ready + 1] = { t = t, n = n } end
        end
        if #ready == 0 then return end
        head("Hand-ins", nil)
        for i = 1, math.min(#ready, 4) do
            local t, n = ready[i].t, ready[i].n
            local name = t.factionName or (NameIcon(t))
            line(("%s: %d hand-in%s ready"):format(name, n, n == 1 and "" or "s"),
                t.factionName and (NameIcon(t)) or nil, t.kind == "item" and t.id or nil,
                i == 1 and { label = "Show panel", on = not (main and main:IsShown()), why = "The panel is already showing.",
                    click = function() ShowWindow(true) end } or nil)
        end
        if #ready > 4 then line(("and %d more"):format(#ready - 4), nil, nil, nil) end
    end,
}

SLASH_JASEQOLHANDIN1 = "/jhandin"
SlashCmdList.JASEQOLHANDIN = function(msg)
    if not JQ.IsEnabled(KEY) or not DB then
        JQ.OffMessage(KEY)
        return
    end
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
    if cmd == "add" or cmd == "addcur" then
        local id = tonumber(arg) or tonumber(arg:match("item:(%d+)") or arg:match("currency:(%d+)") or "")
        if not id then
            JQ.Print("Give an ID, like /jhandin add 12345.")
            return
        end
        ShowWindow(true)
        local i = AddTracker(cmd == "addcur" and "currency" or "item", id)
        if i then OpenEditor(i) end
    elseif cmd == "" then
        ShowWindow(not (main and main:IsShown()))
    else
        JQ.Print("/jhandin shows or hides the panel. /jhandin add <item ID>, /jhandin addcur <currency ID>.")
    end
end
