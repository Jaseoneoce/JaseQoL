-------------------------------------------------------------------------------
--  JaseTools: sell plan (the Market tab's Plan sales / Post next buttons)
--
--  Sells the crafting materials whose hint says sell, from every character:
--    1. Plan sales (Market > Today, Mats or Sell): only after a fresh full
--       auction scan (Auctionator's, within the last 3 hours), so the hints are
--       judged on today's prices. Takes every held material whose hint is
--       "sell: high, turning" or "falling: sell soon", leaves out what earns
--       more crafted and what you marked Keep (right-click a row), and sums it
--       up first.
--    2. Gathering uses the request planner (AltRequest.lua): your own bank and
--       mail are a bank run, your alts each get a job (Take from bank, Send)
--       to mail theirs to the character that planned it. The Requests tab and
--       the plan popout show the steps, as for any plan.
--    3. Posting: at the auction house, Post next lists the next material that
--       is in your bags, one click a listing (the game only lets an addon post
--       an auction on a real click, so it can't be hands-free). The window
--       names what the next click posts, how many and at what price. Just
--       before each post the hint is checked again on the fresh scan: a
--       material that no longer says sell is skipped until the next full scan.
--       When the scan has gone stale nothing is posted and nothing is struck
--       off: scan again and carry on.
--       Price: the lowest price in the last full scan, matched (never under it),
--       rounded UP to whole silver for single items (Forever's auction house
--       hangs on copper there). Length: the Market tab's Listing setting.
--    4. Post (Market > Today, "Post what you already hold"): the same one
--       click a listing for things you made, at the advisor's price. It
--       needs a fresh scan too: on old prices "matched" could be an undercut.
--
--  Is the scan fresh? Auctionator stamps a scan when it STARTS, so a scan cut
--  short would read as fresh: its start / finish / failed events are followed
--  here, and a scan that failed doesn't count (the one before it does).
--
--  M.Book().sell = { who, t, items = { [id] = { n, posted, skip, skipAt } },
--                     asked = { [id] = n asked of the alts } }
--  M.Book().noSell = { [id] = true }   (Keep: never put on a sell plan)
--  M.Book().scanOK / scanBad = start time of the last full scan seen to finish / fail
-------------------------------------------------------------------------------
local _, JQ = ...
local M = JQ.Market
if not M then return end

local KEY, LEDGER_KEY = "sellPlan", "salesLedger"
JQ.AddModule({
    key = KEY,
    label = "Sell plan for materials",
    description = "Plan sales gathers materials worth selling; Post next posts them. Needs Sales ledger, plans from alts, Auctionator.",
    default = true,
})

local DAY = 86400
local SCAN_MAX = 3 * 3600      -- a full scan older than this doesn't count as fresh
local SELL_HINT = { [4] = true, [6] = true }   -- falling: sell soon / sell: high, turning
local CRAFT_BETTER = 0.10      -- left out when crafting earns this much more
local LABEL = "Sell on the auction house"
local DUR = { [12] = 1, [24] = 2, [48] = 3 }   -- (only when the ledger can't say: see M.DurIndex)
local LOADED = time()          -- when this session began (see M.PriceToday)

local ahOpen = false
local pending          -- { id, before, at, plan }: a post waiting to show in the bags
local frame = CreateFrame("Frame")

local function On() return JQ.IsEnabled(KEY) and JQ.IsEnabled(LEDGER_KEY) and JaseQoLDB ~= nil end
local function Me() return JQ.Alts and JQ.Alts.MyName() end
local function Money(c) return M.Money(c) end

-------------------------------------------------------------------------------
--  Is the price data fresh? (a full scan, and this item's price from it)
-------------------------------------------------------------------------------
local scanRunning      -- the start stamp of a scan Auctionator says is running (this session)
local watching = false -- Auctionator's scan events are being listened to (this session)

-- When the last full scan SEEN TO FINISH started, on any of the account's
-- characters (Auctionator's own stamp is the account's too), or nil when no
-- "finished" event has ever been seen.
local function EverDone()
    local root = JaseQoLDB and JaseQoLDB.market
    return type(root) == "table" and tonumber(root.scanOK) or nil
end

-- When Auctionator's last full scan started, whatever became of it, or nil.
local function RawStamp()
    local st = Auctionator and Auctionator.SavedState
    if type(st) ~= "table" then return nil end
    -- (which one it keeps depends on the kind of scan the game allows: Forever's is the browse scan)
    local t = math.max(tonumber(st.TimeOfLastBrowseScan) or 0, tonumber(st.TimeOfLastReplicateScan) or 0,
        tonumber(st.TimeOfLastGetAllScan) or 0)
    if t <= 0 then return nil end
    return t
end

-- Auctionator stamps a scan when it STARTS. One that was cut off by a
-- /reload or a crash never says it failed: its stamp is simply newer than the
-- last scan seen to finish, with nothing running. That only shows once a
-- "finished" event has been seen at all (on a game where those never fire,
-- the stamp is all there is, and it is trusted as before).
local function Unfinished(t)
    local ok = EverDone()
    return watching and ok ~= nil and t > ok and scanRunning ~= t
end

-- When the last full scan that counts started (nil: none). A scan that is
-- still running, was seen to fail, or never finished doesn't count: the last
-- one that finished does.
function M.ScanStamp()
    local t = RawStamp()
    if not t then return nil end
    local b = M.Book()
    if scanRunning == t or b.scanBad == t or Unfinished(t) then return b.scanOK end
    return t
end

-- "running" while Auctionator is scanning, "failed" when its last scan was
-- cut short or never finished, else nil.
function M.ScanState()
    local t = RawStamp()
    if not t then return nil end
    if scanRunning == t then return "running" end
    if M.Book().scanBad == t or Unfinished(t) then return "failed" end
    return nil
end

-- Seconds since the last full scan that counts started, or nil.
function M.ScanAge()
    local t = M.ScanStamp()
    if not t then return nil end
    return time() - t
end

function M.ScanFresh()
    local age = M.ScanAge()
    return age ~= nil and age <= SCAN_MAX, age
end

-- Auctionator's own day number for a time (it files prices by day), or nil.
local function ADay(t)
    local d0 = Auctionator and Auctionator.Constants and Auctionator.Constants.SCAN_DAY_0
    if not (d0 and t) then return nil end
    return math.floor((t - d0) / DAY)
end

-- A fresh scan's prices can be filed under yesterday: the scan ran before
-- midnight, or the game has been open since before midnight (Auctionator
-- fixes its day when it loads). Then a price "1 day old" is still this scan's.
local function YesterdayCounts()
    local today = ADay(time())
    if not today or not M.ScanFresh() then return false end
    local stamp = M.ScanStamp()
    return (ADay(stamp) or today) < today or (ADay(LOADED) or today) < today
end

-- The Auctionator day numbers (as it keys them: strings) the fresh scan's prices may be under.
function M.ScanDays()
    local today = ADay(time())
    if not today then return {} end
    if YesterdayCounts() then return { tostring(today), tostring(today - 1) } end
    return { tostring(today) }
end

-- This item's price is from the last full scan.
function M.PriceToday(id)
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if not (api and api.GetAuctionAgeByItemID) then return false end
    local ok, days = pcall(api.GetAuctionAgeByItemID, "JaseTools", id)
    if not ok or type(days) ~= "number" then return false end
    if days <= 0 then return true end
    return days == 1 and YesterdayCounts()
end
local PriceToday = M.PriceToday

-- Does this material still say sell, on fresh prices? -> yes, why not
local function StillSell(id)
    local t = M.MatTrend(id)
    if not SELL_HINT[t.hintKey] then return false, "its hint is now \"" .. tostring(t.hint) .. "\"" end
    return true
end

-- Auctionator's scan events: started, finished, failed.
local scanListener = {}
local scanKind = {}    -- [event name] = "start" | "done" | "fail"
function scanListener:ReceiveEvent(name)
    local kind = scanKind[name]
    if not kind then return end
    JQ.Try("market: scan event", function()
        local t = RawStamp()
        -- (the ledger is off: nothing is kept and nothing redrawn)
        if JaseQoLDB == nil or (M.On ~= nil and not M.On()) then
            scanRunning = (kind == "start") and t or nil
            return
        end
        local b = M.Book()
        if kind == "start" then
            scanRunning = t
            if M.ScanStarted then M.ScanStarted() end
        elseif kind == "done" then
            scanRunning = nil
            if t then
                b.scanOK = t
                JaseQoLDB.market.scanOK = t
                if b.scanBad == t then b.scanBad = nil end
            end
            if M.ScanFinished then M.ScanFinished(t) end
            if M.Snapshot then M.Snapshot() end
        else
            scanRunning = nil
            if t then b.scanBad = t end
        end
        M.Changed()
    end)
end
local function WatchScans()
    if watching then return end
    local bus = Auctionator and Auctionator.EventBus
    if not (type(bus) == "table" and bus.Register) then return end
    local names = {}
    for _, k in ipairs({ "IncrementalScan", "FullScan" }) do
        local ev = type(Auctionator[k]) == "table" and Auctionator[k].Events
        if type(ev) == "table" then
            for field, kind in pairs({ ScanStart = "start", ScanComplete = "done", ScanFailed = "fail" }) do
                if type(ev[field]) == "string" then
                    scanKind[ev[field]] = kind
                    names[#names + 1] = ev[field]
                end
            end
        end
    end
    if #names == 0 then return end
    watching = pcall(bus.Register, bus, scanListener, names) and true or false
end

-------------------------------------------------------------------------------
--  Keep: materials never put on a sell plan
-------------------------------------------------------------------------------
function M.Kept(id) local b = M.Book(); return b.noSell ~= nil and b.noSell[id] == true end
function M.ToggleKept(id)
    local b = M.Book()
    b.noSell = b.noSell or {}
    b.noSell[id] = (not b.noSell[id]) or nil
    local name = M.MatName(id)
    JQ.Print(b.noSell[id] and (name .. ": kept off sell plans.") or (name .. ": can go on sell plans again."))
    return b.noSell[id] == true
end

-------------------------------------------------------------------------------
--  What to sell
-------------------------------------------------------------------------------
-- { sell = { {id, n, mine, alts, unit, value, hint} }, skipped = { {id, why} } }
function M.SellCandidates()
    local R = JQ.Requests
    local out = { sell = {}, skipped = {} }
    if not (R and R.HaveAndAlts) then return out end
    for _, r in ipairs(M.MatRows("")) do
        local t = r.trend
        if r.held > 0 and SELL_HINT[t.hintKey] then
            local id = r.id
            local mine, alts = R.HaveAndAlts(id)
            local n = mine + alts
            if M.Kept(id) then
                out.skipped[#out.skipped + 1] = { id = id, why = "kept" }
            elseif not PriceToday(id) then
                out.skipped[#out.skipped + 1] = { id = id, why = "not in the last full scan" }
            elseif r.gainPct and r.gainPct >= CRAFT_BETTER then
                out.skipped[#out.skipped + 1] = { id = id, why = "worth more crafted" }
            elseif n > 0 then
                local unit = M.SellPrice(id)
                out.sell[#out.sell + 1] = { id = id, n = n, mine = mine, alts = alts, unit = unit, value = (unit or 0) * n, hint = t.hint }
            end
        end
    end
    table.sort(out.sell, function(a, b) return a.value > b.value end)
    return out
end

-- Is it a single item (no stacks)? Those post at whole silver.
local function IsSingle(id)
    local n
    if C_Item and C_Item.GetItemMaxStackSizeByID then
        local ok, v = pcall(C_Item.GetItemMaxStackSizeByID, id)
        if ok and type(v) == "number" then n = v end
    end
    if not n then
        local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        local ok, v = pcall(function() return (select(8, info(id))) end)
        if ok and type(v) == "number" then n = v end
    end
    return n ~= nil and n <= 1
end

-- Whole silver, rounded UP (down would land under the lowest listing: an undercut).
local function WholeSilver(c) return math.max(100, math.ceil(c / 100 - 0.0001) * 100) end

-- The price to post at: the lowest listed in the last full scan, matched, never
-- under it (and never under what a vendor pays). When the lowest listing is a
-- lowball, the last days' middle instead: it sells once the lowball has been
-- bought. No undercutting: at the same price the auction house sells the
-- oldest listing first, so matching just joins the queue without pushing the
-- price down.
function M.SellPrice(id, single)
    local low = M.RobustNow and M.RobustNow(id) or M.MarketNow(id)
    if not low then return nil end
    local unit = math.max(1, math.ceil(low - 0.0001))
    -- (two price sources can disagree: never under the lowest Auctionator's last scan saw)
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if api and api.GetAuctionPriceByItemID and PriceToday(id) then
        local okA, p = pcall(api.GetAuctionPriceByItemID, "JaseTools", id)
        if okA and type(p) == "number" and p > unit then unit = math.ceil(p - 0.0001) end
    end
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local ok, _, _, _, _, _, _, _, _, _, _, vendor = pcall(info, id)
    if ok and type(vendor) == "number" and unit <= vendor then unit = vendor + 1 end
    if single then unit = WholeSilver(unit) end
    return unit
end

-------------------------------------------------------------------------------
--  The plan
-------------------------------------------------------------------------------
local function Sell() local s = M.Book().sell; if s and s.who == Me() then return s end end

-- Is this character's request plan nothing but the sell plan's own bank run
-- and requests? (Then ending the sell plan can drop it too.)
local function OnlySellRequests(r)
    if type(r) ~= "table" then return false end
    for _, label in ipairs(r.recipes or {}) do
        if label ~= LABEL then return false end
    end
    for _, o in pairs(r.own or {}) do
        if type(o) ~= "table" or type(o.by) ~= "table" then return false end
        for label in pairs(o.by) do
            if label ~= LABEL then return false end
        end
    end
    if type(r.make) == "table" and next(r.make) then return false end
    if type(r.vendor) == "table" and next(r.vendor) then return false end
    return true
end

-- Take a sell plan's own asks back out of the request plan r (what it asked
-- of the alts, and its bank run), leaving any other plan's there.
local function TakeBack(s, r)
    for id, n in pairs(s.asked) do
        local e = type(r.items) == "table" and r.items[id]
        if type(e) == "table" then e.need = math.max(e.sent or 0, (e.need or 0) - n) end
    end
    JQ.Requests.CancelFor(LABEL)
end

local function Build(list)
    local R, me = JQ.Requests, Me()
    local s = { who = me, t = time(), items = {}, asked = {} }
    local own, fromAlts = {}, {}
    for _, e in ipairs(list) do
        s.items[e.id] = { n = e.n, posted = 0 }
        if e.mine > 0 then own[e.id] = e.mine end
        if e.alts > 0 then fromAlts[e.id] = e.alts; s.asked[e.id] = e.alts end
    end
    -- a plan it replaces: its asks come back out first, or the alts would be asked twice
    local old = M.Book().sell
    if old and old.who == me then
        local r = R.RequestOf and R.RequestOf(me) or nil
        if r and type(old.asked) == "table" and R.CancelFor then
            JQ.Try("sell plan: drop requests", TakeBack, old, r)
        elseif r and R.Cancel and OnlySellRequests(r) then
            JQ.Try("sell plan: cancel requests", R.Cancel)
        end
    end
    pending = nil
    M.Book().sell = s
    R.AddOwn(me, own, nil, nil, LABEL)
    R.AddRequest(me, fromAlts, LABEL)
    JQ.Print(("Sell plan made: %d material(s). Market > Sell lists what will be posted; the Plans page has the bank run and what your alts send."):format(#list))
    M.Changed()
    if JQ.ToggleMarket then JQ.ToggleMarket("sell") end   -- show the plan
end

-- Plan sales: the button. Says why not, or asks and builds.
function M.PlanSales()
    if not On() then return end
    if not (JQ.Requests and JQ.Requests.AddOwn and JQ.IsEnabled("altRequest")) then
        -- (sell plans are carried out by the Plans page)
        if JQ.OffMessage and JQ.byKey.altRequest then JQ.OffMessage("altRequest")
        else JQ.Print("Sell plans need the Plans page switched on in Settings (/jq).") end
        return
    end
    local fresh, age = M.ScanFresh()
    if not fresh then
        JQ.Print(age and ("The last full scan was %s ago: run a full scan at the auction house (Auctionator), then Plan sales again."):format(M.Hours(age / 3600))
            or "No full scan yet: run a full scan at the auction house (Auctionator), then Plan sales again.")
        return
    end
    local c = M.SellCandidates()
    if #c.sell == 0 then
        local why = {}
        for _, s in ipairs(c.skipped) do why[#why + 1] = M.MatName(s.id) .. " (" .. s.why .. ")" end
        JQ.Print("Nothing to sell: no material you hold has a sell hint on today's prices."
            .. (#why > 0 and (" Left out: " .. table.concat(why, ", ", 1, math.min(#why, 8)) .. ".") or ""))
        return
    end
    local total, units, fromAlts, parts = 0, 0, 0, {}
    for i, e in ipairs(c.sell) do
        total, units, fromAlts = total + e.value, units + e.n, fromAlts + e.alts
        if i <= 8 then parts[#parts + 1] = ("%d %s at %s each"):format(e.n, M.MatName(e.id), e.unit and Money(e.unit) or "?") end
    end
    local cut = 1 - (M.Book().cut or 0.05)
    local text = ("Sell %d material(s), %d units: about %s total after the auction cut.\n\n%s%s\n\n%d of them come from your alts by mail.%s%s"):format(
        #c.sell, units, Money(total * cut), table.concat(parts, ", "), #c.sell > 8 and (" and %d more"):format(#c.sell - 8) or "",
        fromAlts,
        #c.skipped > 0 and ("\n%d left out (kept, worth more crafted, or not in the scan)."):format(#c.skipped) or "",
        Sell() and "\n\nThis replaces the sell plan you have." or "")
    StaticPopupDialogs.JASEQOL_SELL_PLAN = StaticPopupDialogs.JASEQOL_SELL_PLAN or {
        text = "%s", button1 = "Plan it", button2 = CANCEL or "Cancel",
        OnAccept = function(_, data) if data then JQ.Try("sell plan", Build, data) end end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    StaticPopup_Show("JASEQOL_SELL_PLAN", text, nil, c.sell)
end

function M.EndSellPlan(quiet)
    local s = Sell()
    if not s then return end
    M.Book().sell = nil
    pending = nil
    if not quiet then
        local R, me = JQ.Requests, Me()
        local r = R and R.RequestOf and me and R.RequestOf(me) or nil
        if not r then
            JQ.Print("Sell plan ended.")
        elseif R.Cancel and OnlySellRequests(r) then
            JQ.Print("Sell plan ended, and its bank run and jobs for your alts are dropped with it.")
            JQ.Try("sell plan: cancel requests", R.Cancel)
        elseif type(s.asked) == "table" and R.CancelFor then
            JQ.Print("Sell plan ended: its bank run and jobs for your alts are off the Plans page. Your other plan there stays.")
            JQ.Try("sell plan: drop requests", TakeBack, s, r)
        else
            JQ.Print("Sell plan ended. Its bank run and jobs for your alts are mixed in with another plan, so they stay on the Plans page: Cancel plan there drops the lot.")
        end
    end
    M.Changed()
end

-------------------------------------------------------------------------------
--  Posting
-------------------------------------------------------------------------------
local function BagCount(id)
    local C, Alts = C_Container, JQ.Alts
    local n, first = 0, nil
    if not (C and C.GetContainerNumSlots and Alts and Alts.BagIDs) then return 0 end
    for _, bag in ipairs(Alts.BagIDs()) do
        for slot = 1, C.GetContainerNumSlots(bag) or 0 do
            local info = C.GetContainerItemInfo(bag, slot)
            if info and info.itemID == id and not info.isBound and not info.isLocked then
                n = n + (info.stackCount or 1)
                first = first or { bag = bag, slot = slot, count = info.stackCount or 1 }
            end
        end
    end
    return n, first
end
-- How many of id are in this character's bags right now (and free to post).
function M.BagCount(id) return (BagCount(id)) end

-- Is the item in that bag slot ({bag, slot}) sold by the unit (a commodity)?
-- true / false, or nil while the game can't say yet (the item isn't loaded).
-- Where the game has no such thing, false: it is posted as an item.
local function IsCommodity(first)
    local AH, E = C_AuctionHouse, Enum and Enum.ItemCommodityStatus
    if not (first and AH and AH.GetItemCommodityStatus and E and ItemLocation and ItemLocation.CreateFromBagAndSlot) then return false end
    local ok, st = pcall(AH.GetItemCommodityStatus, ItemLocation:CreateFromBagAndSlot(first.bag, first.slot))
    if not ok then return false end
    if st == E.Commodity then return true end
    if E.Unknown ~= nil and st == E.Unknown then return nil end
    return false
end

-- The listing length a post of id uses, in hours, and whether it is the
-- advisor's pick for the item (from how long yours take to sell) rather than
-- the Listing button's. Once the Listing button has been clicked this
-- session, it is the player's choice that counts.
local durByHand = false
function M.SetDurByHand() durByHand = true end
function M.PostHours(id)
    if not durByHand and M.PostLength then
        local ok, h = pcall(M.PostLength, id)
        if ok and h then return h, true end
    end
    return M.Settings().dur, false
end

-- At the auction house the game says what a deposit will be: asked for what
-- is in the bags (things followed on the Market tab), for each listing
-- length, and kept (M.SetGameDeposit) so the advisor needn't guess.
local depAsked = -100
local function LearnDeposits()
    local AH, C, Alts = C_AuctionHouse, C_Container, JQ.Alts
    if not (ahOpen and M.On and M.On() and M.SetGameDeposit and AH and C and C.GetContainerNumSlots and Alts and Alts.BagIDs
        and ItemLocation and ItemLocation.CreateFromBagAndSlot) then return end
    if not (AH.CalculateItemDeposit or AH.CalculateCommodityDeposit) then return end
    if GetTime() - depAsked < 5 then return end
    depAsked = GetTime()
    local watched = M.Watched()
    local done = {}
    local lengths = #(M.DurHours and M.DurHours() or { 1, 2, 3 })
    for _, bag in ipairs(Alts.BagIDs()) do
        for slot = 1, C.GetContainerNumSlots(bag) or 0 do
            local info = C.GetContainerItemInfo(bag, slot)
            local id = info and info.itemID
            if id and watched[id] and not done[id] and not info.isBound and not info.isLocked then
                done[id] = true
                local first = { bag = bag, slot = slot, count = info.stackCount or 1 }
                local commodity = IsCommodity(first)
                for idx = 1, lengths do
                    local ok, dep
                    if commodity == true and AH.CalculateCommodityDeposit then
                        ok, dep = pcall(AH.CalculateCommodityDeposit, id, idx, first.count)
                    elseif commodity == false and AH.CalculateItemDeposit then
                        ok, dep = pcall(AH.CalculateItemDeposit, ItemLocation:CreateFromBagAndSlot(bag, slot), idx, first.count)
                    end
                    if ok and type(dep) == "number" and dep >= 0 then M.SetGameDeposit(id, idx, dep / first.count) end
                end
            end
        end
    end
end
M.LearnDeposits = LearnDeposits

-- What's left, in the order Post next takes it (what can be posted now first,
-- biggest first):
-- { {id, left, bags, ready (can be posted now), unit, skip (struck off until
--    the next scan, and why), hold (why it can't be posted right now)} }
function M.SellLeft()
    local s = Sell()
    local out = {}
    if not s then return out end
    local stamp = M.ScanStamp()
    local fresh = M.ScanFresh()
    for id, e in pairs(s.items) do
        local left = (e.n or 0) - (e.posted or 0)
        if left > 0 then
            -- a skip lasts until the next full scan
            if e.skip and e.skipAt ~= stamp then e.skip, e.skipAt = nil, nil end
            local bags = BagCount(id)
            local hold
            if not e.skip then
                if not fresh then hold = "full scan first"
                elseif not PriceToday(id) then hold = "not in the last full scan" end
            end
            local can = (e.skip or hold) and 0 or math.min(left, bags)
            out[#out + 1] = { id = id, left = left, bags = bags, ready = can, skip = e.skip, hold = hold, unit = M.SellPrice(id) }
        end
    end
    table.sort(out, function(a, b)
        if (a.ready > 0) ~= (b.ready > 0) then return a.ready > 0 end
        local x, y = a.ready * (a.unit or 0), b.ready * (b.unit or 0)
        if x ~= y then return x > y end
        return M.MatName(a.id) < M.MatName(b.id)
    end)
    return out
end

-- How many listings Post next still has to do right now, and the units in them.
function M.SellReady()
    local n, units = 0, 0
    for _, e in ipairs(M.SellLeft()) do
        if e.ready > 0 then n, units = n + 1, units + e.ready end
    end
    return n, units
end

-- What the next click of Post next lists: { id, qty, unit, total (after the
-- auction cut) }, or nil. For showing before the click.
function M.SellNext()
    for _, e in ipairs(M.SellLeft()) do
        if e.ready > 0 then
            -- (the same test the post itself makes, so the click posts what this says)
            local _, first = BagCount(e.id)
            local commodity = IsCommodity(first)
            local single
            if commodity == nil then single = IsSingle(e.id) else single = not commodity end
            local unit = M.SellPrice(e.id, single)
            if unit then
                local qty = single and math.min(e.ready, first and first.count or 1) or e.ready
                local hours, advised = M.PostHours(e.id)
                return { id = e.id, qty = qty, unit = unit, total = unit * qty * (1 - (M.Book().cut or 0.05)),
                         hours = hours, advised = advised }
            end
        end
    end
end

-- A post has left the bags: count it.
local function Settle()
    if not pending then return end
    local now = BagCount(pending.id)
    if now < pending.before then
        local s = pending.plan and Sell()
        local e = s and s.items[pending.id]
        if e then e.posted = (e.posted or 0) + (pending.before - now) end
        pending = nil
        if s and #M.SellLeft() == 0 then
            M.Book().sell = nil
            JQ.Print("Sell plan done: everything is posted.")
        end
        M.Changed()
    elseif GetTime() - pending.at > 8 then
        pending = nil
        M.Changed()
    end
end

-- One listing of id from the bags: up to want units at price each (nil: the
-- lowest price, matched). Must run from a real click. -> true when posted
local function PostOne(id, want, price, plan)
    local AH = C_AuctionHouse
    if not (AH and ItemLocation and ItemLocation.CreateFromBagAndSlot) then
        JQ.Print("This auction house can't be posted to from here.")
        return false
    end
    local bags, first = BagCount(id)
    if not first or want < 1 then return false end
    local loc = ItemLocation:CreateFromBagAndSlot(first.bag, first.slot)
    local commodity = IsCommodity(first)
    if commodity == nil then
        JQ.Print(("The game is still loading %s: click again in a moment."):format(M.MatName(id)))
        return false
    end
    -- never under the lowest listing, whatever price was asked for
    local low = M.SellPrice(id, not commodity)
    local unit = price and math.max(price, low or 0) or low
    if not unit then return false, "no price" end
    unit = math.ceil(unit - 0.0001)
    if not commodity then unit = WholeSilver(unit) end
    local hours = M.PostHours(id)
    local dur = (M.DurIndex and M.DurIndex(hours)) or DUR[hours] or 2
    local qty
    if commodity and AH.PostCommodity then
        qty = math.min(want, bags)
        AH.PostCommodity(loc, dur, qty, unit)
    elseif AH.PostItem then
        qty = math.min(want, first.count)
        AH.PostItem(loc, dur, qty, nil, unit)
    else
        JQ.Print("This auction house can't be posted to from here.")
        return false
    end
    pending = { id = id, before = bags, at = GetTime(), plan = plan }
    JQ.Print(("Posting %d %s at %s each for %dh."):format(qty, M.MatName(id), Money(unit), hours))
    C_Timer.After(1.5, function() JQ.Try("sell plan: settle", Settle) end)
    C_Timer.After(8.5, function() JQ.Try("sell plan: settle", Settle) end)
    M.Changed()
    return true
end

local function Busy()
    if pending then
        Settle()
        if pending then JQ.Print("Still posting the last one...") return true end
    end
    return false
end

-- Post next: must run from a real click. Posts the next ready material.
function M.PostNext()
    if not On() then return end
    local s = Sell()
    if not s then JQ.Print("No sell plan: Plan sales first (Market > Sell).") return end
    if not M.AHOpen() then JQ.Print("Open the auction house to post.") return end
    if Busy() then return end
    local fresh, age = M.ScanFresh()
    if not fresh then
        -- (nothing is struck off: scan and carry on)
        JQ.Print((age and ("The last full scan was %s ago"):format(M.Hours(age / 3600)) or "There is no full scan yet")
            .. ": run a full scan (Auctionator), then Post next. Nothing was posted or skipped.")
        return
    end
    local stamp = M.ScanStamp()
    for _, e in ipairs(M.SellLeft()) do
        if e.ready > 0 then
            local ok, why = StillSell(e.id)
            if not ok then
                s.items[e.id].skip, s.items[e.id].skipAt = why, stamp
                JQ.Print(("%s skipped until the next full scan: %s."):format(M.MatName(e.id), why))
            else
                local posted, err = PostOne(e.id, e.ready, nil, true)
                if posted then return end
                if err then
                    s.items[e.id].skip, s.items[e.id].skipAt = err, stamp
                else
                    return
                end
            end
        end
    end
    M.Changed()
    JQ.Print("Nothing to post right now: what's left isn't in your bags yet (bank run or mail), wasn't in the last full scan, or no longer says sell.")
end

-- Post one listing of a material on the sell plan (the auction house panel's
-- rows): must run from a real click. The same checks as Post next.
function M.PostPlanItem(id)
    if not On() then return end
    local s = Sell()
    if not (s and s.items[id]) then return end
    if not M.AHOpen() then JQ.Print("Open the auction house to post.") return end
    if Busy() then return end
    local fresh, age = M.ScanFresh()
    if not fresh then
        JQ.Print((age and ("The last full scan was %s ago"):format(M.Hours(age / 3600)) or "There is no full scan yet")
            .. ": run a full scan (Auctionator), then post. Nothing was posted or skipped.")
        return
    end
    local stamp = M.ScanStamp()
    for _, e in ipairs(M.SellLeft()) do
        if e.id == id then
            if e.ready <= 0 then
                JQ.Print(("%s can't be posted right now: %s."):format(M.MatName(id),
                    e.skip and ("skipped until the next full scan (" .. e.skip .. ")") or e.hold or "none in your bags yet (bank run or mail)"))
                return
            end
            local ok, why = StillSell(id)
            if not ok then
                s.items[id].skip, s.items[id].skipAt = why, stamp
                JQ.Print(("%s skipped until the next full scan: %s."):format(M.MatName(id), why))
                M.Changed()
                return
            end
            local posted, err = PostOne(id, e.ready, nil, true)
            if not posted and err then
                s.items[id].skip, s.items[id].skipAt = err, stamp
                M.Changed()
            end
            return
        end
    end
end

-- Post something you made (Market > Today): one listing a click, at the
-- advisor's price (never under the lowest listing). want = how many at most.
function M.PostCraft(id, price, want)
    if not (JQ.IsEnabled(LEDGER_KEY) and JaseQoLDB ~= nil and id) then return end
    if not M.AHOpen() then JQ.Print("Open the auction house to post.") return end
    if Busy() then return end
    -- (on old prices the lowest listing may have gone up since: matching it would undercut)
    local fresh, age = M.ScanFresh()
    if not fresh then
        JQ.Print((age and ("The last full scan was %s ago"):format(M.Hours(age / 3600)) or "There is no full scan yet")
            .. ": run a full scan (Auctionator), then Post. Nothing was posted.")
        return
    end
    if BagCount(id) < 1 then
        JQ.Print(("%s isn't in this character's bags: fetch it from the bank or mail (or log the alt that holds it)."):format(M.MatName(id)))
        return
    end
    local posted, err = PostOne(id, math.max(1, want or 1), price, false)
    if not posted and err then JQ.Print(("%s has no auction price yet: run a full scan at the auction house."):format(M.MatName(id))) end
end

-------------------------------------------------------------------------------
--  Requests tab: the sell plan as a section (called from AltRequest's Rows)
-------------------------------------------------------------------------------
function M.SellRows(add)
    if not On() then return end
    local s = Sell()
    if not s then return end
    local left = M.SellLeft()
    add({ head = "To sell on the auction house" })
    local ready, units = M.SellReady()
    local nextUp = M.SellNext()
    for _, e in ipairs(left) do
        local name, q = M.MatName(e.id)
        local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
        local U = JQ.UI
        local note = e.skip and U.Color(U.WARN, "skipped until the next full scan: " .. e.skip)
            or (e.hold and U.Color(U.WARN, "waiting: " .. e.hold))
            or (e.bags >= e.left and U.Color(U.GOOD, "in your bags"))
            or U.Color(U.MUTED_HEX, ("%d in your bags, the rest by bank run or mail"):format(e.bags))
        -- (ordinary items are ink, the rest keep the game's quality colour)
        local hex = (c and (q or 1) ~= 1 and c.hex) or ("|cff" .. U.INK_HEX)
        add({ icon = e.id, indent = true,
              text = ("%d %s%s|r  %s  %s%s"):format(e.left, hex, name,
                  U.Color(U.MUTED_HEX, ("at %s each"):format(e.unit and Money(e.unit) or "?")), note,
                  (nextUp and nextUp.id == e.id) and ("  " .. U.Color(U.GOOD, "(next)")) or "") })
    end
    local fresh = M.ScanFresh()
    local step
    if not fresh then
        step = M.ScanAge() and "Run a full scan first: the last one is over 3 hours old"
            or "Run a full scan first: there isn't a finished one yet"
    elseif nextUp then
        step = ("At the auction house: next is %d %s at %s each (%d listing(s), %d units ready)"):format(
            nextUp.qty, M.MatName(nextUp.id), Money(nextUp.unit), ready, units)
    else
        step = "At the auction house: nothing in your bags to post yet"
    end
    add({ step = step,
          button = pending and "Posting..." or "Post next", enabled = M.AHOpen() and ready > 0 and not pending, action = M.PostNext })
    add({ text = "One click a listing, at the lowest price in your last full scan (matched, never under it).", muted = true, indent = true,
          button = "End sell plan", enabled = true, action = function() M.EndSellPlan() end })
end

-------------------------------------------------------------------------------
--  Events
-------------------------------------------------------------------------------
frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        JQ.Try("market: watch scans", WatchScans)
        return
    end
    if event == "AUCTION_HOUSE_SHOW" then
        ahOpen = true
        JQ.Try("market: watch scans", WatchScans)
        C_Timer.After(1.5, function() JQ.Try("market: deposits", LearnDeposits) end)
    elseif event == "AUCTION_HOUSE_CLOSED" then
        ahOpen = false
        pending = nil
        scanRunning = nil
    elseif event == "BAG_UPDATE_DELAYED" then
        if pending then JQ.Try("sell plan: settle", Settle) end
        if ahOpen then JQ.Try("market: deposits", LearnDeposits) end
        return
    end
    -- (with the ledger off there is nothing to redraw)
    if M.On == nil or M.On() then M.Changed() end
end)
function M.AHOpen()
    return ahOpen or (AuctionHouseFrame ~= nil and AuctionHouseFrame.IsShown ~= nil and AuctionHouseFrame:IsShown()) or false
end
-- This character's sell plan, or nil (also nil while the sell plan is switched off).
function M.SellPlan() if On() then return Sell() end end
function M.SellPending() return pending ~= nil end

M.OnChange(function()
    if JQ.Requests and JQ.Requests.Refresh then JQ.Requests.Refresh() end
end)

-- (the auction house and scans are followed whether or not the sell plan is
-- switched on: Today's advice and its Post buttons need them too)
for _, e in ipairs({ "PLAYER_LOGIN", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "BAG_UPDATE_DELAYED" }) do
    pcall(frame.RegisterEvent, frame, e)
end

local spec = JQ.byKey[KEY]
spec.onDisable = function() pending = nil end
