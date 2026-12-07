-------------------------------------------------------------------------------
--  JaseTools: material price trends (the Market tab's Mats view)
--
--  For every crafting material you and your alts hold: what it's worth now,
--  where its price sits against the last 7 and 30 days, which way it's going,
--  and a plain hint (sell while it's high, hold while it's low...). Also what
--  a unit earns crafted into something first, against selling it raw.
--
--  Price history, by day (lowest price seen that day):
--    * Auctionator's own history (every item its scans have seen, about the
--      last few weeks). Read from Auctionator.Database:GetPriceHistory, which
--      is Auctionator's internal code, not its public API: if an update
--      changes it, this quietly falls back to the next source.
--    * JaseTools' own daily snapshots (MarketLedger.lua), which now include
--      every crafting material, so history builds up even without Auctionator.
--  Where both have a day, the lower price wins (both are "lowest listed").
-------------------------------------------------------------------------------
local _, JQ = ...
local M = JQ.Market
if not M then return end

local DAY = 86400
local MIN_DAYS = 4          -- days of history before a trend is shown
local MOVE = 0.05           -- a week's change that counts as rising / falling
local FAR = 0.15            -- how far from the 30-day middle counts as high / low

-- Every crafting material (from the list that comes with JaseTools): { [id] = name }
local matIDs
function M.MatIDs()
    if matIDs then return matIDs end
    matIDs = {}
    for _, blob in ipairs(JQ.RECIPE_MATS or {}) do
        for id, name in blob:gmatch("(%d+)\t%d*\t([^\n]*)\n") do matIDs[tonumber(id)] = name end
    end
    return matIDs
end

-- A material's name: live item info, else the list that comes with JaseTools.
function M.MatName(id)
    local name, q = JQ.UI.ItemNameQuality(id)
    if name:sub(1, 5) == "item:" and M.MatIDs()[id] then return M.MatIDs()[id], q end
    return name, q
end

-- Auctionator's daily lows for id: { [day] = {p, n} } (day = days since 1970), or nil.
local function AuctionatorHistory(id)
    local db = Auctionator and Auctionator.Database
    local day0 = Auctionator and Auctionator.Constants and Auctionator.Constants.SCAN_DAY_0
    if not (db and db.GetPriceHistory and day0) then return nil end
    local ok, list = pcall(db.GetPriceHistory, db, tostring(id))
    if not (ok and type(list) == "table") then return nil end
    local out, any = {}, false
    for _, e in ipairs(list) do
        local raw = tonumber(e.rawDay)
        local p = tonumber(e.minSeen) or tonumber(e.maxSeen)
        if raw and p and p > 0 then
            local day = math.floor((raw * DAY + day0 + DAY / 2) / DAY)
            out[day] = { p, tonumber(e.available) }
            any = true
        end
    end
    return any and out or nil
end

-- Both sources merged: { [day] = {p, n} }, and where it came from.
local function History(id)
    local hist, from = {}, {}
    local a = AuctionatorHistory(id)
    if a then
        for day, v in pairs(a) do hist[day] = { v[1], v[2] } end
        from[#from + 1] = "Auctionator"
    end
    local s = M.Book().snaps[id]
    if s and s.d and next(s.d) then
        for day, v in pairs(s.d) do
            local p, n = v[1], v[2]
            if p then
                local h = hist[day]
                if not h then hist[day] = { p, n }
                else
                    if p < h[1] then h[1] = p end
                    if n and not h[2] then h[2] = n end
                end
            end
        end
        from[#from + 1] = "JaseTools"
    end
    return hist, table.concat(from, " + ")
end

local function Median(t)
    if #t == 0 then return nil end
    table.sort(t)
    local m = math.floor((#t + 1) / 2)
    if #t % 2 == 1 then return t[m] end
    return (t[m] + t[m + 1]) / 2
end

-- The trend of one material:
-- { now, med7, med30, lo30, hi30, days, weekPct (change a week, by a fitted
--   line), vs30 (now against the 30-day middle), supplyNow, supply30, from,
--   dir = "falling"|"rising"|"steady"|nil, hint, hintKey }
function M.MatTrend(id)
    local today = math.floor(time() / DAY)
    local hist, from = History(id)
    local now, nowN = M.MarketNow(id)
    local t = { from = from, days = 0 }
    local p7, p30, n30, xs, ys = {}, {}, {}, {}, {}
    local lastDay
    for day, v in pairs(hist) do
        local age = today - day
        if age >= 0 and age < 30 then
            t.days = t.days + 1
            p30[#p30 + 1] = v[1]
            if v[2] then n30[#n30 + 1] = v[2] end
            if age < 7 then p7[#p7 + 1] = v[1] end
            if age < 14 then xs[#xs + 1] = -age; ys[#ys + 1] = math.log(v[1]) end
            t.lo30 = math.min(t.lo30 or v[1], v[1])
            t.hi30 = math.max(t.hi30 or v[1], v[1])
            if not lastDay or day > lastDay then lastDay = day; t.lastP = v[1] end
        end
    end
    t.now = now or t.lastP
    t.supplyNow = nowN
    t.med7 = Median(p7)
    t.med30 = Median(p30)
    t.supply30 = Median(n30)
    -- a line through the last two weeks (log prices, so it's a % a day)
    if #xs >= 3 then
        local mx, my = 0, 0
        for i = 1, #xs do mx, my = mx + xs[i], my + ys[i] end
        mx, my = mx / #xs, my / #xs
        local sxy, sxx = 0, 0
        for i = 1, #xs do
            sxy = sxy + (xs[i] - mx) * (ys[i] - my)
            sxx = sxx + (xs[i] - mx) ^ 2
        end
        if sxx > 0 then t.weekPct = math.exp(sxy / sxx * 7) - 1 end
    end
    if t.now and t.med30 and t.med30 > 0 then t.vs30 = t.now / t.med30 - 1 end
    if t.days < MIN_DAYS or not t.weekPct then
        t.hint, t.hintKey = "too little history", -1
        return t
    end
    t.dir = (t.weekPct <= -MOVE and "falling") or (t.weekPct >= MOVE and "rising") or "steady"
    local vs = t.vs30 or 0
    -- hintKey orders the hints for sorting: most urgent to sell first
    if vs >= FAR and t.dir ~= "rising" then
        t.hint, t.hintKey = "sell: high, turning", 6
    elseif vs >= FAR then
        t.hint, t.hintKey = "high, still rising", 5
    elseif t.dir == "falling" and vs > -FAR then
        t.hint, t.hintKey = "falling: sell soon", 4
    elseif vs <= -FAR and t.dir == "rising" then
        t.hint, t.hintKey = "low, recovering: hold", 2
    elseif vs <= -FAR and t.dir == "falling" then
        t.hint, t.hintKey = "low, still falling", 0
    elseif vs <= -FAR then
        t.hint, t.hintKey = "low: hold or buy", 1
    elseif t.dir == "rising" then
        t.hint, t.hintKey = "rising: hold", 3
    else
        t.hint, t.hintKey = "steady", 3
    end
    return t
end

-------------------------------------------------------------------------------
--  Sell raw or craft first: for a material, every recipe that uses it and
--  makes an item, and what each unit of the material earns that way:
--    (what the made items sell for, after the AH cut
--     - the other materials, bought at today's price) / units of this material
--  against selling the material itself (after the cut). One step only (ore
--  to bars, or ore to a finished item, not both chained). Deposits and how
--  fast the made item sells aren't in it: the tooltip shows how many are up.
-------------------------------------------------------------------------------
local usesOf   -- { [matID] = { {out, n, r = {[id] = q}, name, prof, trainer} } } from the recipe list
local function UsesOf(id)
    if not usesOf then
        usesOf = {}
        for _, blob in ipairs(JQ.TRADE_RECIPES or {}) do
            for prof, name, out, n, _, trainer, mats in blob:gmatch("([^\t\n]*)\t([^\t\n]*)\t(%d+)\t(%d+)\t(%d+)\t(%d)\t([^\n]*)\n") do
                out = tonumber(out)
                if out > 0 then
                    local e = { out = out, n = math.max(1, tonumber(n) or 1), r = {}, name = name, prof = prof, trainer = trainer == "1" }
                    for rid, q in mats:gmatch("(%d+):(%d+)") do e.r[tonumber(rid)] = tonumber(q) end
                    for rid in pairs(e.r) do
                        usesOf[rid] = usesOf[rid] or {}
                        table.insert(usesOf[rid], e)
                    end
                end
            end
        end
    end
    return usesOf[id] or {}
end

local function IsVendorItem(id)
    local R = JQ._AltRequest
    return R and R.IsVendor and R.IsVendor(id) or false
end

-- Who on the account knows the recipe that makes out (JaseTools reads it from
-- the profession window): its real reagents, and the makers' names.
local function Known(out)
    local e = JaseQoLDB.recipeIndex and JaseQoLDB.recipeIndex[out]
    if type(e) == "table" and type(e.r) == "table" and next(e.r) then
        local who = {}
        for name in pairs(e.by or {}) do who[#who + 1] = name end
        table.sort(who)
        return e, who
    end
end

-- Ways to turn id into gold, best first:
-- { { out, name, prof, perUnit (copper a unit of id earns), outPrice, made,
--     known, makers, listed, otherCost, unpriced } }, and the raw price after the cut.
function M.Conversions(id)
    local cut = 1 - (M.Book().cut or 0.05)
    local raw = M.MarketNow(id)
    local rawNet = raw and raw * cut or nil
    local out, seen = {}, {}
    for _, e in ipairs(UsesOf(id)) do
        if not seen[e.out] and e.out ~= id then
            seen[e.out] = true
            local rec, makers = Known(e.out)
            local r, n = (rec and rec.r) or e.r, (rec and rec.n) or e.n
            local q = r[id]
            local price, listed = M.MarketNow(e.out)
            if q and q > 0 and price then
                local other, unpriced = 0, 0
                for rid, rq in pairs(r) do
                    if rid ~= id and not IsVendorItem(rid) then
                        local p = M.MarketNow(rid)
                        if p then other = other + p * rq else unpriced = unpriced + 1 end
                    end
                end
                if unpriced == 0 then
                    out[#out + 1] = {
                        out = e.out, name = e.name, prof = e.prof, outPrice = price, made = n, listed = listed,
                        perUnit = (price * n * cut - other) / q, otherCost = other, q = q,
                        known = rec ~= nil, makers = makers, trainer = e.trainer,
                    }
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.known ~= b.known then return a.known end
        return a.perUnit > b.perUnit
    end)
    return out, rawNet
end

-- The best way your characters can use id right now, against selling it raw:
-- best (a row of M.Conversions, known recipes only, or nil), gain a unit (copper), gain %.
function M.BestUse(id)
    local list, rawNet = M.Conversions(id)
    local best = list[1]
    if not (best and best.known) then return nil, nil, nil, list, rawNet end
    local gain = rawNet and (best.perUnit - rawNet) or nil
    local pct = gain and rawNet and rawNet > 0 and gain / rawNet or nil
    return best, gain, pct, list, rawNet
end

-- My bags, live: { [id] = n }
local function LiveBags()
    local out, C, Alts = {}, C_Container, JQ.Alts
    if not (C and C.GetContainerNumSlots and Alts and Alts.BagIDs) then return nil end
    for _, bag in ipairs(Alts.BagIDs()) do
        for slot = 1, C.GetContainerNumSlots(bag) or 0 do
            local info = C.GetContainerItemInfo(bag, slot)
            if info and info.itemID then out[info.itemID] = (out[info.itemID] or 0) + (info.stackCount or 1) end
        end
    end
    return out
end

-- How many of each material you and your alts on this faction hold (bags,
-- bank, mail; your own bags live): { [id] = all }, { [id] = mine }
local function HeldAll()
    local all, mine = {}, {}
    local Alts = JQ.Alts
    if not Alts then return all, mine end
    local mats, me, live = M.MatIDs(), Alts.MyName(), LiveBags()
    for _, a in ipairs(Alts.List(true)) do
        local isMe = a.name == me
        local parts = { (isMe and live) or a.data.bags or {}, a.data.bank or {}, a.data.mail or {} }
        for _, part in ipairs(parts) do
            for id, n in pairs(part) do
                if mats[id] and n > 0 then
                    all[id] = (all[id] or 0) + n
                    if isMe then mine[id] = (mine[id] or 0) + n end
                end
            end
        end
    end
    return all, mine
end

-- Rows for the Mats view: held materials (or, with a search, every match).
-- { id, held, mine, value, trend }
function M.MatRows(needle)
    local out = {}
    local all, mine = HeldAll()
    local ids = {}
    if needle and needle ~= "" then
        for id in pairs(M.MatIDs()) do
            if (M.MatName(id)):lower():find(needle, 1, true) then ids[#ids + 1] = id end
        end
    else
        for id in pairs(all) do ids[#ids + 1] = id end
    end
    for _, id in ipairs(ids) do
        local held = all[id] or 0
        local tr = M.MatTrend(id)
        local best, gain, pct = M.BestUse(id)
        out[#out + 1] = { id = id, held = held, mine = mine[id] or 0, trend = tr,
                          value = tr.now and held > 0 and tr.now * held or nil,
                          best = best, gain = gain, gainPct = pct }
    end
    return out
end
