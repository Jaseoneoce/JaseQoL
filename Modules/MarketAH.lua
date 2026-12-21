-------------------------------------------------------------------------------
--  JaseTools: the sell plan at the auction house
--
--  While this character has a sell plan (Market > Sell, Plan sales) and the
--  auction house is open, a panel sits at the auction house window's right
--  edge listing what is left to post:
--
--    Item | To post | In bags | Each
--
--  The row the next click posts is marked. Post next lists it (one click a
--  listing: the game only posts an auction on a real click); a click on a row
--  posts one listing of that material instead. A greyed row can't be posted
--  yet and its tooltip says why (not in your bags, full scan needed, skipped).
--  Every heading sorts on click. The x hides the panel until the auction house
--  is opened again.
--
--  All of the posting, prices and checks are MarketSell.lua's: this is only
--  the window onto them.
-------------------------------------------------------------------------------
local _, JQ = ...
local M = JQ.Market
local UI = JQ.UI
if not (M and UI) then return end

local KEY, PLAN_KEY = "sellPlanPanel", "sellPlan"
JQ.AddModule({
    key = KEY,
    label = "Sell plan at the auction house",
    description = "A panel beside the auction house listing what your sell plan has left to post. Needs Sell plan.",
    longDescription = "While you have a sell plan and the auction house is open, a panel at its right edge lists what is left to post, how many are in your bags and the price each. Post next lists the marked row; a click on a row posts one listing of that material. Headings sort on click.",
    default = true,
    needs = PLAN_KEY,
})

local ROW_H, LIST_MAX, WIDTH = 24, 12, 340
local panel
local dismissed = false
local ahOpen = false

local function Money(c) return M.Money(c) end

local function DB()
    JaseQoLDB.sellPanel = JaseQoLDB.sellPanel or {}
    local d = JaseQoLDB.sellPanel
    d.sort = d.sort or {}
    return d
end

local function AHFrame()
    local f = _G.AuctionHouseFrame or _G.AuctionFrame
    if type(f) == "table" and f.IsShown and f:IsShown() then return f end
end

-- Why a row can't be posted now (nil when it can).
local function WhyNot(e)
    if e.skip then return "Skipped until the next full scan: " .. e.skip .. "." end
    if e.hold then return "Waiting: " .. e.hold .. "." end
    if e.bags <= 0 then return "None in your bags yet: it comes by bank run or mail (see Plans)." end
    return nil
end

local function Build(parent)
    panel = CreateFrame("Frame", "JaseQoLSellPanel", parent)
    panel:SetSize(WIDTH, 200)
    panel:SetFrameStrata("HIGH")
    panel:EnableMouse(true)
    UI.Surface(panel)   -- (it floats beside the game's own window)
    panel:Hide()

    local title = UI.Text(panel, 13, UI.Accent())
    title:SetPoint("TOPLEFT", 10, -8)
    title:SetText("Sell plan")
    panel.count = UI.Text(panel, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    panel.count:SetPoint("LEFT", title, "RIGHT", 8, 0)
    local close = UI.Button(panel, "x", 20, 20)
    close:SetPoint("TOPRIGHT", -8, -6)
    close:SetScript("OnClick", function()
        dismissed = true
        panel:Refresh()
    end)
    close:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Hide", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Until the auction house is opened again. The plan is kept.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end)
    close:SetScript("OnLeave", UI.HideTip)

    panel.scan = UI.Text(panel, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    panel.scan:SetPoint("TOPLEFT", 10, -30)
    panel.scan:SetPoint("RIGHT", -10, 0)
    panel.scan:SetWordWrap(true)

    local head = CreateFrame("Frame", nil, panel)
    head:SetPoint("TOPLEFT", panel.scan, "BOTTOMLEFT", -2, -8)
    head:SetPoint("RIGHT", -8, 0)
    head:SetHeight(16)
    local sort = DB().sort
    local heads = {}
    local function Sorted()
        for _, h in ipairs(heads) do h:Update() end
        panel.list.offset = 0
        panel:Refresh()
    end
    local hName = UI.SortHeading(head, "Item", "name", sort, Sorted)
    hName:SetPoint("LEFT", 28, 0); hName:SetWidth(110)
    local hEach = UI.SortHeading(head, "Each", "unit", sort, Sorted, "RIGHT")
    hEach:SetPoint("RIGHT", -8, 0); hEach:SetWidth(78)
    local hBags = UI.SortHeading(head, "In bags", "bags", sort, Sorted, "RIGHT")
    hBags:SetPoint("RIGHT", -90, 0); hBags:SetWidth(54)
    local hLeft = UI.SortHeading(head, "To post", "left", sort, Sorted, "RIGHT")
    hLeft:SetPoint("RIGHT", -148, 0); hLeft:SetWidth(56)
    heads = { hName, hLeft, hBags, hEach }

    local box = UI.Panel(panel)
    box:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
    box:SetPoint("RIGHT", -8, 0)
    box:SetHeight(ROW_H + 6)
    panel.box = box
    panel.list = UI.List(box, ROW_H, function(L)
        local row = CreateFrame("Button", nil, L)
        UI.Hover(row)
        -- the row Post next lists is an inverted block (amber, off until it is that row)
        row.mark = UI.Fill(row, UI.RGB(UI.ACCENT, 0))
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("LEFT", 6, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.unit = UI.Text(row, 12, UI.INK[1], UI.INK[2], UI.INK[3], "RIGHT")
        row.unit:SetPoint("RIGHT", -6, 0); row.unit:SetWidth(80)
        row.bags = UI.Text(row, 12, UI.INK[1], UI.INK[2], UI.INK[3], "RIGHT")
        row.bags:SetPoint("RIGHT", -88, 0); row.bags:SetWidth(44)
        row.left = UI.Text(row, 12, UI.INK[1], UI.INK[2], UI.INK[3], "RIGHT")
        row.left:SetPoint("RIGHT", -146, 0); row.left:SetWidth(44)
        row.name = UI.Text(row, 12)
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.name:SetPoint("RIGHT", row.left, "LEFT", -6, 0)
        row.name:SetWordWrap(false)
        row:SetScript("OnEnter", function(self)
            local e = self.entry
            if not e then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local name, q = M.MatName(e.id)
            local r, g, b = UI.QualityColor(q)
            GameTooltip:SetText(name, r, g, b)
            GameTooltip:AddDoubleLine("Left to post", tostring(e.left), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3])
            GameTooltip:AddDoubleLine("In your bags", tostring(e.bags), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3])
            if e.unit then
                GameTooltip:AddDoubleLine("Price each", Money(e.unit), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3])
                GameTooltip:AddDoubleLine("All of it, after the cut",
                    Money(e.unit * e.left * (1 - (M.Book().cut or 0.05))), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3])
            end
            local why = WhyNot(e)
            if why then
                GameTooltip:AddLine(why, UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3], true)
            else
                GameTooltip:AddLine(self.isNext and "Post next lists this one. Click to post one listing of it."
                    or "Click to post one listing of it.", UI.GOOD_RGB[1], UI.GOOD_RGB[2], UI.GOOD_RGB[3], true)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", UI.HideTip)
        -- (a real click: the game posts an auction on nothing else)
        row:SetScript("OnClick", function(self)
            if ((IsShiftKeyDown and IsShiftKeyDown()) or (IsControlKeyDown and IsControlKeyDown())) and self.itemID then return UI.ItemClick(self) end
            if self.entry then M.PostPlanItem(self.entry.id) end
        end)
        return row
    end, function(row, e)
        row.entry, row.itemID = e, e.id
        row.isNext = panel.nextID == e.id
        row.icon:SetTexture(UI.ItemIcon(e.id))
        local name, q = M.MatName(e.id)
        row.name:SetText(name)
        row.left:SetText(e.left)
        row.bags:SetText(e.bags)
        row.unit:SetText(e.unit and Money(e.unit) or "?")
        local ready = e.ready > 0
        row:SetAlpha(ready and 1 or 0.45)
        local bags = (e.bags >= e.left and UI.GOOD_RGB) or (e.bags > 0 and UI.WARN_RGB) or UI.MUTED
        local on = row.isNext and true or false
        row.mark:SetVertexColor(UI.RGB(UI.ACCENT, on and 1 or 0))
        UI.InvertText(row.name, on, UI.QualityColor(q))
        UI.InvertText(row.left, on)
        UI.InvertText(row.bags, on, UI.RGB(bags))
        UI.InvertText(row.unit, on)
    end)
    panel.list:SetPoint("TOPLEFT", 3, -3)
    panel.list:SetPoint("BOTTOMRIGHT", -3, 3)

    panel.next = UI.Text(panel, 11)
    panel.next:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 2, -8)
    panel.next:SetPoint("RIGHT", -10, 0)
    panel.next:SetWordWrap(true)

    panel.post = UI.Button(panel, "Post next", 200, 26)
    panel.post:SetPoint("BOTTOMLEFT", 10, 30)
    panel.post:SetScript("OnClick", function() M.PostNext() end)
    panel.post:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Post next", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Lists the marked row: one click a listing, at the lowest price in your last full scan (matched, never under it).", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end)
    panel.post:SetScript("OnLeave", UI.HideTip)
    panel.stop = UI.Button(panel, "End plan", 100, 26)
    panel.stop:SetPoint("BOTTOMRIGHT", -10, 30)
    panel.stop:SetScript("OnClick", function() M.EndSellPlan() end)
    panel.stop:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("End sell plan", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Drops what is left of the plan. Nothing already posted is touched.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end)
    panel.stop:SetScript("OnLeave", UI.HideTip)

    panel.summary = UI.Text(panel, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    panel.summary:SetPoint("BOTTOMLEFT", 10, 10)
    panel.summary:SetPoint("RIGHT", -10, 0)

    -- Right of the auction house window, or left of it with no room there.
    function panel:Place(ah)
        local side = "right"
        local sw, r = UIParent:GetRight(), ah:GetRight()
        if sw and r and r + 8 + WIDTH > sw then side = "left" end
        local sig = tostring(ah) .. side
        if self.placed == sig then return end
        self.placed = sig
        self:ClearAllPoints()
        if side == "right" then
            self:SetPoint("TOPLEFT", ah, "TOPRIGHT", 8, 0)
        else
            self:SetPoint("TOPRIGHT", ah, "TOPLEFT", -8, 0)
        end
    end

    function panel:Refresh()
        local ah = AHFrame()
        local plan = ah and not dismissed and JQ.IsEnabled(KEY) and M.SellPlan()
        if not plan then
            if self:IsShown() then
                self:Hide()
                if JQ.QueuePlanPopout then JQ.QueuePlanPopout() end
            end
            return
        end
        self:Place(ah)
        local left = M.SellLeft()
        local nextUp = M.SellNext()
        self.nextID = nextUp and nextUp.id or nil
        local ready, units = M.SellReady()
        local waiting = #left - ready

        local fresh, age = M.ScanFresh()
        if fresh then
            self.scan:SetText(age and ("Prices from your full scan %s ago."):format(M.Hours(age / 3600)) or "Prices from your last full scan.")
            self.scan:SetTextColor(UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
        else
            self.scan:SetText(age and ("Run a full scan first (Auctionator): the last one was %s ago."):format(M.Hours(age / 3600))
                or "Run a full scan first (Auctionator): there isn't a finished one yet.")
            self.scan:SetTextColor(UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3])
        end

        self.count:SetText(("%d left"):format(#left))
        UI.SortBy(left, DB().sort, function(e, key)
            if key == "name" then return (M.MatName(e.id)) end
            return e[key]
        end)

        local pending = M.SellPending()
        if nextUp then
            self.next:SetText(("Next click: |cff%s%d %s|r at %s each for %dh. About %s after the cut."):format(
                UI.INK_HEX, nextUp.qty, M.MatName(nextUp.id), Money(nextUp.unit), nextUp.hours or 0, Money(nextUp.total)))
        elseif not fresh then
            self.next:SetText("Nothing is posted on old prices: scan, then carry on.")
        else
            self.next:SetText("Nothing to post right now: what's left isn't in your bags yet (bank run or mail), or is skipped.")
        end
        self.post.text:SetText(pending and "Posting..." or "Post next")
        self.post:SetEnabledLook(ready > 0 and not pending)
        self.summary:SetText(("%d listing%s ready (%d units)%s"):format(ready, ready == 1 and "" or "s", units,
            waiting > 0 and ("  •  %d waiting"):format(waiting) or ""))

        -- as tall as the list (up to LIST_MAX rows, then it scrolls)
        local rows = math.max(1, math.min(#left, LIST_MAX))
        local boxH = rows * ROW_H + 6
        self.box:SetHeight(boxH)
        local scanH = math.max(12, self.scan:GetStringHeight() or 12)
        local nextH = math.max(12, self.next:GetStringHeight() or 12)
        self:SetHeight(30 + scanH + 8 + 16 + 2 + boxH + 8 + nextH + 12 + 26 + 30)
        self.list:SetItems(left, true)

        if not self:IsShown() then
            self:Show()
            if JQ.QueuePlanPopout then JQ.QueuePlanPopout() end
        end
    end
end

local function Refresh()
    if not panel then
        local ah = AHFrame()
        if not (ah and JQ.IsEnabled(KEY) and M.SellPlan()) then return end
        Build(ah)
    end
    panel:Refresh()
end
local function RefreshSafe() JQ.Try("sell plan panel", Refresh) end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event)
    if event == "AUCTION_HOUSE_SHOW" then
        ahOpen, dismissed = true, false
        -- (the window may not be on screen yet when the event comes)
        RefreshSafe()
        C_Timer.After(0.2, RefreshSafe)
    else
        ahOpen = false
        if panel then
            panel.placed = nil
            RefreshSafe()
        end
    end
end)
pcall(frame.RegisterEvent, frame, "AUCTION_HOUSE_SHOW")
pcall(frame.RegisterEvent, frame, "AUCTION_HOUSE_CLOSED")

M.OnChange(function() if ahOpen then RefreshSafe() end end)
JQ.OnBags(function() if ahOpen then RefreshSafe() end end)

local spec = JQ.byKey[KEY]
spec.onEnable = RefreshSafe
spec.onDisable = RefreshSafe
