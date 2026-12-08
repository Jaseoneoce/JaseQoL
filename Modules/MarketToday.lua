-------------------------------------------------------------------------------
--  JaseTools: today's plan (the Market tab's Today view, and a line at login)
--
--  One list to work down when you log on, from everything the Market side
--  knows: the craft advisor (MarketBrain), material trends (MarketMats), what
--  you and your alts hold, and the last auction scan.
--
--    MAKE   the advisor's proven sellers that are short of stock, best steady
--           gold a day first; then a few tests.
--    POST   finished goods you already hold that the advisor would post.
--    RELIST what you posted that ran out and came back (in your bags: a Post
--           button; still in the mail: it says on whom). Not what the advisor
--           now says to stop.
--    BUY    the materials today's MAKE list is short of (with what they cost,
--           and whether they're cheap or dear against the last 30 days), and
--           materials of those crafts that are cheap now: worth stocking up.
--    SELL   materials you hold whose hint says sell (the sell plan's list).
--    LEARN  trainer recipes none of your characters knows that would pay.
--    FLIP   things listed well under their usual price that should sell back
--           at a profit after the auction cut. The riskiest advice here: it
--           is judged on price history alone, so each says how sure it is.
--           Filled best return first up to a budget (M.FlipBudget), and never
--           more of one thing than about two days of what is seen to sell.
--    VENDOR FLIPS, both ways:
--           auction -> vendor: listed for less than a vendor PAYS for it (the
--             item's own sell price from the game, for every item
--             Auctionator's scan saw): buy it and sell it to any vendor. No
--             risk but being too slow.
--           vendor -> auction: something a vendor SELLS (prices learned when
--             you open a vendor, plus Auctionator's own vendor price list,
--             which is what vendors charge) going for clearly more on the
--             auction house. It still has to sell there, so grey and white
--             weapons and armour are left out and it needs a price history.
--
--  Prices are as fresh as the last full scan: the plan says how old
--  that is, and FLIP and SELL need today's prices.
-------------------------------------------------------------------------------
local _, JQ = ...
local M = JQ.Market
if not M then return end

local KEY, LEDGER_KEY = "marketToday", "salesLedger"
JQ.AddModule({
    key = KEY,
    label = "Today's market plan at login",
    description = "A chat line at login: what there is to make, post, buy, sell and flip today. Needs Sales ledger.",
    default = true,
})

local DAY = 86400
local MAX_MAKE, MAX_TEST, MAX_FLIP, MAX_BUY = 8, 3, 6, 12
local FLIP_UNDER = 0.75     -- now at most this much of the 30-day middle
local FLIP_SELL = 0.90      -- sell it back at this much of the middle (cautious)
local FLIP_MARGIN = 0.20    -- profit after the cut, against what you pay
local FLIP_MIN = 500        -- copper a unit: under this it isn't worth the clicks
local FLIP_DAYS = 7         -- days of history needed
local CHEAP, DEAR = -0.12, 0.12   -- a material against its 30-day middle
local VENDOR_MIN = 200      -- copper a unit a vendor flip must make
local VENDOR_MARGIN = 0.25  -- vendor -> auction: profit after the cut, against the vendor's price
local MAX_VENDOR = 6
local VENDOR_INLINE = 120   -- auction -> vendor: this many items or fewer are checked at once
local VENDOR_CHUNK = 60     -- more are checked this many a frame, so the window never hitches
local FLIP_DAYS_OF_DEMAND = 2   -- a flip buys no more than this many days of what is seen to sell
local BUDGETS = { 100000, 500000, 2000000 }   -- 10g / 50g / 200g, then no limit

local cache, cacheKey, cacheStamp   -- (M.Today's, below)

-- The gold a day's flips may tie up (copper), or nil for no limit.
function M.FlipBudget()
    local v = M.Book().flipBudget
    return type(v) == "number" and v > 0 and v or nil
end
-- 10g -> 50g -> 200g -> no limit -> 10g
function M.CycleFlipBudget()
    local now = M.FlipBudget()
    local nxt = BUDGETS[1]
    for i, v in ipairs(BUDGETS) do
        if now == v then nxt = BUDGETS[i + 1] end
    end
    M.Book().flipBudget = nxt
    cache = nil
    return nxt
end

local function IsVendor(id)
    local R = JQ.Requests
    return R and R.IsVendor and R.IsVendor(id) or false
end

-- This item's price is from the last full scan (MarketSell.lua knows about scans).
local function PriceToday(id)
    return M.PriceToday ~= nil and M.PriceToday(id) or false
end

-- How many a day the scans have seen sell, or nil when they kept no counts.
local function SellDay(t) return t and t.sellDay or nil end

-------------------------------------------------------------------------------
--  Flips and vendor flips: the slow part (every watched item's history, and
--  everything the scan saw). Worked out once per scan, not every refresh.
-------------------------------------------------------------------------------
local slow, slowKey, slowAt

local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
-- what a vendor pays for it, its quality and class (nil until the game has the item loaded)
local function Item(id)
    local ok, _, _, q, _, _, _, _, _, _, _, sell, class = pcall(info, id)
    if ok then return sell, q, class end
end

-- auction -> vendor: everything the last full scan saw listed for less than a
-- vendor PAYS (the item's own sell price, from the game). No risk but being
-- too slow, so it needs no sign of demand. Asking the game about every item
-- the scan saw is the slow part (and the game may not have an item loaded
-- the first time), so a long list is worked through a few a frame: until it
-- is done the plan says "checking", then redraws.
local vjob   -- { key, c = { {id, now, listed} }, i, out, retry, second, done }
local function VendorStep(j, all)
    if j ~= vjob or j.done then return end
    local stop = all and #j.c or math.min(#j.c, j.i + VENDOR_CHUNK - 1)
    for k = j.i, stop do
        local c = j.c[k]
        local sell = Item(c.id)
        if sell == nil and not j.second and not all then
            j.retry[#j.retry + 1] = c
        elseif type(sell) == "number" and sell - c.now >= VENDOR_MIN then
            j.out[#j.out + 1] = { id = c.id, now = c.now, vendor = sell, profit = sell - c.now, listed = c.listed }
        end
    end
    j.i = stop + 1
    if j.i <= #j.c then
        C_Timer.After(0, function() JQ.Try("today: vendor flips", VendorStep, j) end)
        return
    end
    if #j.retry > 0 and not j.second then
        -- (the game had not loaded these: once more, a moment later)
        j.c, j.i, j.retry, j.second = j.retry, 1, {}, true
        C_Timer.After(1.5, function() JQ.Try("today: vendor flips", VendorStep, j) end)
        return
    end
    table.sort(j.out, function(a, b) return a.profit > b.profit end)
    while #j.out > MAX_VENDOR do table.remove(j.out) end
    j.done = true
    if not all then
        cache = nil
        if M.Changed then M.Changed() end
    end
end
-- -> the list, still being checked?
local function ToVendor(key)
    if vjob and vjob.key == key then return vjob.done and vjob.out or {}, not vjob.done end
    local j = { key = key, c = {}, i = 1, out = {}, retry = {} }
    vjob = j
    local adb = Auctionator and Auctionator.Database and Auctionator.Database.db
    local days = M.ScanDays and M.ScanDays() or {}
    if type(adb) == "table" and #days > 0 then
        for dbKey, e in pairs(adb) do
            local id = tonumber(dbKey)
            if id and type(e) == "table" and type(e.m) == "number" and e.m > 0 and e.m < 500000 and type(e.h) == "table" then
                local day
                for _, d in ipairs(days) do
                    if e.h[d] then day = d; break end
                end
                if day then j.c[#j.c + 1] = { id = id, now = e.m, listed = type(e.a) == "table" and e.a[day] or nil } end
            end
        end
    end
    if #j.c <= VENDOR_INLINE or not (C_Timer and C_Timer.After) then
        VendorStep(j, true)
        return j.out, false
    end
    C_Timer.After(0, function() JQ.Try("today: vendor flips", VendorStep, j) end)
    return {}, true
end

local function SlowParts(now, cut)
    local key = tostring(M.ScanStamp and M.ScanStamp() or 0) .. ":" .. tostring(cut)
    if slow and slowKey == key and now - (slowAt or 0) < 300 then return slow end
    local S = { flip = {}, fromVendor = {} }

    -- FLIP: listed well under its usual price, with the history to back it,
    -- and seen to sell: something nobody buys is a trap however cheap it is
    for id in pairs(M.Watched()) do
        if not IsVendor(id) and PriceToday(id) then
            local t = M.MatTrend(id)
            -- (when the scans kept no counts at all there is nothing to see selling:
            -- then only with two weeks of history, and it says so)
            local seen = SellDay(t)
            if t.now and t.med30 and (t.days or 0) >= FLIP_DAYS and t.now <= t.med30 * FLIP_UNDER and t.now >= FLIP_MIN
                and ((seen or 0) > 0 or (seen == nil and t.days >= 14)) then
                local sellAt = t.med30 * FLIP_SELL
                local profit = sellAt * cut - t.now
                -- the 7-day middle must back the 30-day one: a price that has
                -- really moved down for good is not a flip
                local backed = t.med7 and t.med7 >= t.med30 * 0.85
                if profit / t.now >= FLIP_MARGIN and backed then
                    local sure = (seen == nil and "no sales counts: a guess")
                        or ((t.days >= 14 and (t.supply30 or 0) >= 5) and "good history" or "short history")
                    S.flip[#S.flip + 1] = { id = id, now = t.now, sellAt = sellAt, profit = profit, pct = profit / t.now,
                                            listed = t.supplyNow, days = t.days, sure = sure, sellDay = t.sellDay }
                end
            end
        end
    end
    table.sort(S.flip, function(a, b)
        if (a.sure == "good history") ~= (b.sure == "good history") then return a.sure == "good history" end
        return a.profit > b.profit
    end)

    -- (auction -> vendor is ToVendor, above: it can take a few frames)
    -- vendor -> auction: what a vendor SELLS it for (learned at vendors by
    -- JaseTools, and by Auctionator for unlimited stock), against the scan's
    -- auction price. It still has to sell there, so: not grey or white weapons
    -- and armour, only with a price history, and only when the scans have
    -- seen it selling.
    local sold = {}
    local vcache = AUCTIONATOR_VENDOR_PRICE_CACHE
    if type(vcache) == "table" then
        for key, p in pairs(vcache) do
            local id = tonumber(key)
            if id and type(p) == "number" and p > 0 then sold[id] = { p = p } end
        end
    end
    for id, v in pairs(JaseQoLDB.vendorPrices or {}) do
        if type(v) == "table" and type(v.p) == "number" then sold[id] = v end
    end
    for id, v in pairs(sold) do
        if PriceToday(id) then
            local low = M.RobustNow(id)
            local profit = low and (low * cut - v.p) or 0
            if profit >= VENDOR_MIN and profit / v.p >= VENDOR_MARGIN then
                local _, q, class = Item(id)
                local gear = class == 2 or class == 4
                local t = M.MatTrend(id)
                -- its usual price must clear the vendor's too, not just today's
                local usual = t.med30 and t.med30 * cut - v.p >= VENDOR_MIN
                local seen = SellDay(t)
                if q and not (gear and q <= 1) and (t.days or 0) >= FLIP_DAYS and usual
                    and ((seen or 0) > 0 or (seen == nil and t.days >= 14)) then
                    S.fromVendor[#S.fromVendor + 1] = { id = id, vendor = v.p, now = low, profit = profit, pct = profit / v.p,
                                                        limited = v.lim, listed = t.supplyNow, days = t.days, sellDay = t.sellDay }
                end
            end
        end
    end
    table.sort(S.fromVendor, function(a, b) return a.profit > b.profit end)
    while #S.fromVendor > MAX_VENDOR do table.remove(S.fromVendor) end

    slow, slowKey, slowAt = S, key, now
    return S
end

-------------------------------------------------------------------------------
--  The plan
-------------------------------------------------------------------------------
-- {
--   scanAge (seconds, or nil), fresh, scanState ("running" | "failed" | nil),
--   make  = { {id, n, crafts, gpd, profitU, price, mine, maker, test, ev} }
--           (for a test, gpd is the best case: "up to"),
--   post  = { {id, n, price (each), value (total, after the cut), bags (in
--             this character's bags), where = { {who, n} }, test, ev} },
--   buy   = { {id, n, cost (total), unit, vs30, tag = "cheap"|"dear"|nil, why = "today"|"stock"} },
--   sell  = { {id, n, unit, value, hint} }, sellMaybe (how many it might be,
--           when the scan is too old to say), sellSkipped = n,
--   relist = { {id, n, bags, mail = { who, ... }, price, value, t (when it ran out), ev} },
--   flip  = { {id, n (how many to buy), now, sellAt, profit (each), pct, outlay,
--              back (after the cut), listed, days, sure, sellDay} },
--   flipBudget (copper or nil), flipOutlay, flipBack, flipOver (how many the budget left out),
--   toVendor / fromVendor = { {id, now, vendor, profit, ...} }, vendorPending
--   (auction -> vendor is still being checked), scansToday,
--   gold  = { make = gold a day, post, relist, buy, sell, flip }
-- }
function M.Today()
    local now = time()
    local fresh, age = false, nil
    if M.ScanFresh then fresh, age = M.ScanFresh() end
    -- (a new scan, or one going stale, is a new plan)
    local budget = M.FlipBudget()
    local key = tostring(M.version) .. ":" .. tostring(M.ScanStamp and M.ScanStamp() or 0) .. ":" .. tostring(fresh) .. ":" .. tostring(budget)
    if cache and cacheKey == key and now - (cacheStamp or 0) < 30 then return cache end
    local T = { make = {}, post = {}, relist = {}, buy = {}, sell = {}, flip = {},
                gold = { make = 0, post = 0, relist = 0, buy = 0, sell = 0, flip = 0 } }
    T.fresh, T.scanAge = fresh, age
    T.scanState = M.ScanState and M.ScanState() or nil
    T.scansToday = M.ScansToday and M.ScansToday() or 0
    local cut = 1 - (M.Book().cut or 0.05)
    local idx = JaseQoLDB.recipeIndex or {}

    -- MAKE and POST: from the advisor
    local rec = M.Recommend()
    local needs = {}        -- [material] = units today's crafts use
    local usedBy = {}       -- [material] = { crafts a listing period of the proven crafts use }
    local function addNeeds(ev, crafts, into)
        local r = idx[ev.id]
        if not (r and r.r) then return end
        for rid, q in pairs(r.r) do
            if not IsVendor(rid) then into[rid] = (into[rid] or 0) + q * crafts end
        end
    end
    -- finished goods you hold that it would post: up to what it wants up at once
    local function addPost(ev, test)
        local n = math.min(ev.have or 0, math.max(0, (ev.target or ev.have or 0) - (ev.listedMine or 0)))
        if n <= 0 or not ev.price then return end
        T.post[#T.post + 1] = { id = ev.id, n = n, price = ev.price, value = ev.price * n * cut, test = test, ev = ev,
                                bags = M.BagCount and M.BagCount(ev.id) or 0,
                                where = M.StockWhere and M.StockWhere(ev.id) or {} }
        T.gold.post = T.gold.post + ev.price * n * cut
    end
    for _, ev in ipairs(rec.make) do
        addPost(ev, false)
        if (ev.toMake or 0) > 0 and #T.make < MAX_MAKE then
            T.make[#T.make + 1] = { id = ev.id, n = ev.toMake, crafts = ev.crafts, gpd = ev.gpd, profitU = ev.profitU,
                                    price = ev.price, mine = ev.mine, maker = ev.makers and ev.makers[1], ev = ev }
            T.gold.make = T.gold.make + math.max(0, ev.gpd)
            addNeeds(ev, ev.crafts or 0, needs)
        end
        -- a listing period's worth of every proven craft: what stocking up is for
        addNeeds(ev, math.ceil((ev.target or 0) / math.max(1, ev.per or 1)), usedBy)
    end
    local tests = 0
    for _, ev in ipairs(rec.test) do
        -- (a test you've made is still to post: it used to drop off the plan here)
        addPost(ev, true)
        if (ev.toMake or 0) > 0 and tests < MAX_TEST then
            tests = tests + 1
            T.make[#T.make + 1] = { id = ev.id, n = ev.toMake, crafts = ev.crafts, gpd = ev.gpdHigh, profitU = ev.profitU,
                                    price = ev.price, mine = ev.mine, maker = ev.makers and ev.makers[1], test = true, ev = ev }
            addNeeds(ev, ev.crafts or 0, needs)
        end
    end
    -- (what's in your bags, ready to post, first)
    table.sort(T.post, function(a, b)
        if (a.bags > 0) ~= (b.bags > 0) then return a.bags > 0 end
        return a.value > b.value
    end)

    -- RELIST: what you posted that ran out and came back. Not what is already
    -- under Post, on the sell plan, or what the advisor now says to stop.
    do
        local skip = {}
        for _, p in ipairs(T.post) do skip[p.id] = true end
        for _, ev in ipairs(rec.stop or {}) do skip[ev.id] = true end
        local plan = M.SellPlan and M.SellPlan() or nil
        local me = M.Me and M.Me() or nil
        local Alts = JQ.Alts
        for id, e in pairs(M.ExpiredBack and M.ExpiredBack() or {}) do
            if not skip[id] and not (plan and plan.items and plan.items[id]) then
                local bags = M.BagCount and M.BagCount(id) or 0
                local held, mail = bags, {}
                for _, a in ipairs((Alts and Alts.List and Alts.List(true)) or {}) do
                    local inMail = type(a.data) == "table" and type(a.data.mail) == "table" and a.data.mail[id] or 0
                    if inMail > 0 then
                        mail[#mail + 1] = a.name
                        held = held + inMail
                    end
                end
                table.sort(mail, function(x, y) if (x == me) ~= (y == me) then return x == me end return x < y end)
                local n = math.min(e.n, held)
                if n > 0 then
                    local ok, ev = pcall(M.Evaluate, id)
                    if not ok or type(ev) ~= "table" or ev.noPrice then ev = nil end
                    local price = (ev and ev.price) or (M.SellPrice and M.SellPrice(id)) or nil
                    local value = price and price * n * cut or nil
                    T.relist[#T.relist + 1] = { id = id, n = n, bags = bags, mail = mail, price = price, value = value, t = e.t, ev = ev }
                    T.gold.relist = T.gold.relist + (value or 0)
                end
            end
        end
        table.sort(T.relist, function(a, b)
            if (a.bags > 0) ~= (b.bags > 0) then return a.bags > 0 end
            if (a.value or 0) ~= (b.value or 0) then return (a.value or 0) > (b.value or 0) end
            return a.id < b.id
        end)
    end

    -- BUY: what today's crafts are short of, then cheap materials of the proven crafts
    local held = M.HeldAll and M.HeldAll() or {}
    local buying = {}
    for rid, need in pairs(needs) do
        local short = need - (held[rid] or 0)
        if short > 0 then
            local t = M.MatTrend(rid)
            local cost = JQ.CostToBuy and JQ.CostToBuy(rid, short) or (t.now and t.now * short) or nil
            -- the lowest listing is a lowball: it won't cover the order, so cost it at the usual price
            if t.lowball and t.fair then cost = math.max(cost or 0, t.fair * short) end
            buying[rid] = true
            T.buy[#T.buy + 1] = { id = rid, n = short, cost = cost, unit = cost and cost / short or nil, vs30 = t.vs30,
                                  why = "today", lowball = t.lowball,
                                  tag = t.vs30 and ((t.vs30 <= CHEAP and "cheap") or (t.vs30 >= DEAR and "dear")) or nil }
            T.gold.buy = T.gold.buy + (cost or 0)
        end
    end
    for rid, perPeriod in pairs(usedBy) do
        if not buying[rid] then
            local t = M.MatTrend(rid)
            -- cheap against its usual price, and not still dropping
            if t.vs30 and t.vs30 <= CHEAP and t.dir ~= "falling" and (t.days or 0) >= 4 then
                local extra = math.max(0, perPeriod * 3 - (held[rid] or 0))   -- three listing periods' worth
                if extra > 0 then
                    local cost = JQ.CostToBuy and JQ.CostToBuy(rid, extra) or (t.now and t.now * extra) or nil
                    T.buy[#T.buy + 1] = { id = rid, n = extra, cost = cost, unit = cost and cost / extra or nil,
                                          vs30 = t.vs30, why = "stock", tag = "cheap" }
                end
            end
        end
    end
    table.sort(T.buy, function(a, b)
        if a.why ~= b.why then return a.why == "today" end
        return (a.cost or 0) > (b.cost or 0)
    end)
    while #T.buy > MAX_BUY do table.remove(T.buy) end

    -- SELL: the sell plan's candidates (materials whose hint says sell). On an
    -- old scan the hints can't be trusted: only how many there might be.
    local selling = {}
    if M.SellCandidates then
        local c = M.SellCandidates()
        local maybe = 0
        for _, e in ipairs(c.sell) do
            -- (not the ones today's crafts need)
            local keep = needs[e.id] or 0
            local n = e.n - keep
            if n > 0 then
                maybe = maybe + 1
                if fresh then
                    T.sell[#T.sell + 1] = { id = e.id, n = n, unit = e.unit, value = (e.unit or 0) * n * cut, hint = e.hint }
                    T.gold.sell = T.gold.sell + (e.unit or 0) * n * cut
                    selling[e.id] = true
                end
            end
        end
        T.sellSkipped = #c.skipped
        if not fresh then T.sellMaybe = maybe end
    end

    -- LEARN
    T.learn = M.LearnIdeas()

    -- FLIP and VENDOR FLIPS (worked out once per scan)
    T.toVendor, T.fromVendor = {}, {}
    T.gold.toVendor, T.gold.fromVendor = 0, 0
    T.flipBudget, T.flipOutlay, T.flipBack, T.flipOver = budget, 0, 0, 0
    if fresh then
        local S = SlowParts(now, cut)
        -- the best return first (what is seen or measured to sell before the
        -- guesses), each no more than about two days of what sells, until the
        -- budget is spent. How many are listed at the cheap price isn't known:
        -- only the lowest price and the count of all listings.
        local cands = {}
        for _, f in ipairs(S.flip) do
            if not selling[f.id] then cands[#cands + 1] = f end
        end
        table.sort(cands, function(a, b)
            local x, y = (a.sellDay or 0) > 0, (b.sellDay or 0) > 0
            if x ~= y then return x end
            if a.pct ~= b.pct then return a.pct > b.pct end
            return a.id < b.id
        end)
        local left = budget or math.huge
        for _, f in ipairs(cands) do
            if #T.flip >= MAX_FLIP then break end
            local cap = math.max(1, math.floor((f.sellDay or 0) * FLIP_DAYS_OF_DEMAND + 0.5))
            if f.listed then cap = math.max(1, math.min(cap, f.listed)) end
            local n = math.min(cap, math.floor(left / f.now))
            if n >= 1 then
                local e = {}
                for k, v in pairs(f) do e[k] = v end
                e.n, e.outlay, e.back = n, f.now * n, f.sellAt * cut * n
                T.flip[#T.flip + 1] = e
                left = left - e.outlay
                T.flipOutlay, T.flipBack = T.flipOutlay + e.outlay, T.flipBack + e.back
                T.gold.flip = T.gold.flip + (e.back - e.outlay)
            else
                T.flipOver = T.flipOver + 1
            end
        end
        local key2 = tostring(M.ScanStamp and M.ScanStamp() or 0)
        T.toVendor, T.vendorPending = ToVendor(key2)
        T.fromVendor = S.fromVendor
        for _, f in ipairs(T.toVendor) do T.gold.toVendor = T.gold.toVendor + f.profit end
        for _, f in ipairs(T.fromVendor) do T.gold.fromVendor = T.gold.fromVendor + f.profit end
    end

    cache, cacheKey, cacheStamp = T, key, now
    return T
end

-- "Job: send 14 items to Po T. Earn: make 5 kinds (about 40g a day), post 3
--  (120g total), sell 4 materials (210g total), 2 flips. Spend: 35g total on
--  materials. /jt"   (JQ.Print puts "JaseTools: " in front: no second prefix)
function M.TodayLine()
    local T = M.Today()
    local Money = M.Money
    local function s(n) return n == 1 and "" or "s" end
    local parts = {}
    local proven, tests = 0, 0
    for _, m in ipairs(T.make) do
        if m.test then tests = tests + 1 else proven = proven + 1 end
    end
    if proven > 0 then parts[#parts + 1] = ("make %d kind%s (about %s a day)"):format(proven, s(proven), Money(T.gold.make)) end
    if tests > 0 then parts[#parts + 1] = ("%d test%s to try"):format(tests, s(tests)) end
    if #T.post > 0 then parts[#parts + 1] = ("post %d kind%s you hold (%s total)"):format(#T.post, s(#T.post), Money(T.gold.post)) end
    if #(T.relist or {}) > 0 then parts[#parts + 1] = ("relist %d kind%s that ran out"):format(#T.relist, s(#T.relist)) end
    if #T.sell > 0 then parts[#parts + 1] = ("sell %d material%s (%s total)"):format(#T.sell, s(#T.sell), Money(T.gold.sell)) end
    if #T.flip > 0 then parts[#parts + 1] = ("%d flip%s"):format(#T.flip, s(#T.flip)) end
    local vf = #(T.toVendor or {}) + #(T.fromVendor or {})
    if vf > 0 then parts[#parts + 1] = ("%d vendor flip%s"):format(vf, s(vf)) end
    if #(T.learn or {}) > 0 then parts[#parts + 1] = ("%d recipe%s worth learning"):format(#T.learn, s(#T.learn)) end
    local spend = T.gold.buy > 0 and (" Spend: %s total on materials for today's crafts."):format(Money(T.gold.buy)) or ""
    local scan
    if T.scanState == "running" then scan = " A full scan is running."
    elseif not T.scanAge then scan = " No full scan yet: scan for sell and flip advice."
    elseif T.fresh then scan = ""
    else scan = (" Prices are %s old: run a full scan for sell and flip advice."):format(M.Hours(T.scanAge / 3600)) end
    -- one line: the job this character has for an alt's plan first (the Plans
    -- page knows it), then what there is to earn, and where to see it all
    local job
    if JQ.Requests and JQ.Requests.JobLine then
        local ok, j = pcall(JQ.Requests.JobLine)
        if ok and type(j) == "string" and j ~= "" then
            j = j:gsub("%s+$", "")
            if not j:find("[%.!%?]$") then j = j .. "." end
            if not j:lower():find("^job") then j = "Job: " .. j end
            job = j .. " "
        end
    end
    local where = (JQ.byKey.home and JQ.IsEnabled("home")) and "/jt" or "/jmarket"
    local body
    if #parts > 0 then body = "Earn: " .. table.concat(parts, ", ") .. "."
    elseif spend == "" then body = "Nothing stands out by the last full scan."
    else body = "" end
    local out = (job or "") .. body .. spend .. scan
    return (out:gsub("^%s+", ""):gsub("%s+", " ")) .. " " .. where
end

-------------------------------------------------------------------------------
--  Learn: recipes nobody on the account knows yet that would pay
--
--  Every trainer recipe in the list that comes with JaseTools, for a
--  profession one of your characters has at the skill it needs, run through
--  the advisor with its materials priced today. Kept only when it shows a
--  real margin and the made item has been on the auction house on several
--  scanned days (so there is a market for it at all). Unproven, like Test:
--  the gold a day is the advisor's upside, not a promise.
-------------------------------------------------------------------------------
local LEARN_MARGIN = 0.15   -- profit a unit, against what it costs to make
local LEARN_DAYS = 4        -- days the made item has been seen on the auction house
local MAX_LEARN = 6
local learnCache, learnStamp, learnKey

-- { {id, name, prof, skill, who, gpd, profitU, price, cost, listed, sellDay, days} }
function M.LearnIdeas()
    local now = time()
    -- (a new scan is new prices: worked out again)
    local key = tostring(M.ScanStamp and M.ScanStamp() or 0)
    if learnCache and learnKey == key and now - (learnStamp or 0) < 300 then return learnCache end
    local out = {}
    local Alts = JQ.Alts
    -- the best skill in each profession across your characters on this faction
    local best = {}
    for _, a in ipairs(Alts and Alts.List(true) or {}) do
        for prof, rank in pairs(a.data.profs or {}) do
            if not best[prof] or rank > best[prof].rank then best[prof] = { rank = rank, who = a.name } end
        end
    end
    local idx = JaseQoLDB.recipeIndex or {}
    local seen = {}
    for _, blob in ipairs(JQ.TRADE_RECIPES or {}) do
        for prof, name, outS, n, skill, trainer, mats in blob:gmatch("([^\t\n]*)\t([^\t\n]*)\t(%d+)\t(%d+)\t(%d+)\t(%d)\t([^\n]*)\n") do
            local id, b = tonumber(outS), best[prof]
            skill = tonumber(skill) or 0
            if id > 0 and trainer == "1" and b and b.rank >= skill and not seen[id]
                and not (type(idx[id]) == "table" and idx[id].by and next(idx[id].by)) then
                seen[id] = true
                local price = M.MarketNow(id)
                if price then
                    local r = {}
                    for rid, q in mats:gmatch("(%d+):(%d+)") do r[tonumber(rid)] = tonumber(q) end
                    local per = math.max(1, tonumber(n) or 1)
                    local cost = next(r) and not r[id] and M.RecipeCost(r, per, id) or nil
                    if cost and cost > 0 then
                        -- priced at no more than its usual price: one silly-high
                        -- listing isn't what it would sell for
                        local t = M.MatTrend(id)
                        local usual = t.med30 and price > t.med30 * 1.25 and t.med30 or nil
                        local ok, ev = pcall(M.Evaluate, id, { cost = cost, price = usual })
                        -- like a test: only something the scans have seen selling (or,
                        -- when they kept no counts, that at least two people sell), and
                        -- its upside is no more than the whole market is seen to take
                        local seen = t.sellDay
                        if ok and ev and not ev.noPrice and ev.profitU and ev.profitU / cost >= LEARN_MARGIN
                            and (ev.pHigh or 0) > 0.15 and (t.days or 0) >= LEARN_DAYS
                            and ((seen or 0) > 0 or (seen == nil and (ev.listed or 0) >= 2)) then
                            local gpd = ev.gpdHigh
                            if gpd and (seen or 0) > 0 then gpd = math.min(gpd, ev.profitU * seen) end
                            out[#out + 1] = { id = id, name = name, prof = prof, skill = skill, who = b.who,
                                              gpd = gpd, profitU = ev.profitU, price = ev.price, cost = cost,
                                              listed = ev.listed, sellDay = seen, days = t.days }
                        end
                    end
                end
            end
        end
    end
    table.sort(out, function(a, b) return (a.gpd or 0) > (b.gpd or 0) end)
    while #out > MAX_LEARN do table.remove(out) end
    learnCache, learnStamp, learnKey = out, now, key
    return out
end

-------------------------------------------------------------------------------
--  At login
-------------------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function()
    C_Timer.After(12, function()
        if not (JQ.IsEnabled(KEY) and JQ.IsEnabled(LEDGER_KEY)) then return end
        local ok, line = pcall(M.TodayLine)
        if ok and line then JQ.Print(line) elseif not ok then JQ.Error("today's plan", line) end
    end)
end)
local spec = JQ.byKey[KEY]
spec.onLoad = function(enabled) if enabled then frame:RegisterEvent("PLAYER_LOGIN") end end
