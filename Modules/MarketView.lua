-------------------------------------------------------------------------------
--  JaseTools: Market tab (/jmarket, /jsales)
--
--  Views:
--    Today    the day's plan in one list, in the order you'd do it: post what
--             you hold, buy, sell, flip (all at the auction house), then make,
--             learn and vendor flips (MarketToday.lua). The view the tab opens
--             on each time you log in. A line's button does the thing: Post,
--             Shopping list, Plan sales, Post next, Make.
--    Make     proven sellers, best steady gold a day first: how many to make
--             (one listing period's worth, less what you and your alts hold
--             and have up), the price to post at, chance and time to sell.
--             Make crafts it when this character knows the recipe.
--    Test     look good on paper but you've not sold them yet: make 1-2 and
--             see. Only things the scans have seen selling; they move to Make
--             once proven.
--    Stop     what isn't paying its way, and why.
--    Items    everything you've posted, with its record.
--    Log      every post, newest first, and what became of it.
--    Mats     crafting materials you and your alts hold: worth now, against
--             the last 30 days, the trend, a sell / hold hint, and what a
--             unit earns crafted into something (your best known recipe)
--             against selling it raw (MarketMats.lua).
--    Sell     the sell plan: each material it will post, at what price, how
--             many, and whether they're in your bags yet, in the order Post
--             next takes them. With no plan, what Plan sales would take
--             (MarketSell.lua).
--    Summary  income, deposits lost, how much sells, how right the forecasts
--             have been, and what it has learned about pricing.
--  Style (Steady / Balanced / Bold) sets how cautious the ranking is;
--  Listing sets the auction length you use (the game's own three lengths:
--  M.DurHours, 2, 8 or 24 h on Forever). Post and Post next use a shorter one
--  for an item that usually sells you faster (M.PostLength), until Listing is
--  clicked: then that length is used for the rest of the session.
--  Hover any row for the full working, and any heading for what its column
--  means; click a heading to sort by it.
-------------------------------------------------------------------------------
local _, JQ = ...
local M = JQ.Market
if not M then return end
local UI = JQ.UI
local KEY = "salesLedger"

local win, db
local MarketMake, Refresh   -- forward (below)
local ROW_H = 26
local SECTION_ROWS = 5      -- rows a Today section shows before "and N more"
local Money, Hours = M.Money, M.Hours

local TEXT_VIEW = { summary = true, today = true }   -- lists of lines, no columns
local VIEWS = {
    { key = "today", label = "Today" },
    { key = "make", label = "Make" },
    { key = "test", label = "Test" },
    { key = "stop", label = "Stop" },
    -- ("mats" is the view's name inside; on screen it is Materials, so it can't
    -- be mixed up with the Send mats page)
    { key = "mats", label = "Materials", wide = 14 },
    { key = "sell", label = "Sell" },
    -- what to do comes first; after a gap, the records
    { key = "items", label = "Items", gap = 12 },
    { key = "log", label = "Log" },
    { key = "summary", label = "Summary", wide = 18 },
}
-- other names a view answers to (/jmarket materials)
local VIEW_ALIAS = { materials = "mats", material = "mats" }

-- column headings, widths and what each means (right to left after the name);
-- main = the column whose figure matters most in that view (drawn larger)
local NAME_TIP = "The item. Hover a row for the full working; shift-click a row to link it in chat."
local POST_TIP = "The price each to post at: the lowest listing in your last full scan, matched or a little over. Never under it."
local SURE_TIP = "How sure the advice is. proven: you have sold it several times. measured: your scans, hours apart, have measured it selling. seen leaving: the listed count falls from day to day, which is sales but also listings running out. guess: price history alone."
local COLS = {
    make = { main = 1, who = "Made by", whoTip = "Which of your characters know the recipe. * marks this character.",
        { "Gold/day", 78, "Steady gold a day once the full amount is up on the auction house: the profit each, times how many sell a day, marked down for risk by your Style." },
        { "Profit each", 78, "What one sale clears: the price after the auction cut, less the materials and the deposits lost when a listing runs out." },
        { "Post at", 74, POST_TIP },
        { "Sells in", 58, "How long one usually takes to sell, from your own sales." },
        { "Chance", 52, "The chance one sells before the listing runs out (your Listing length)." },
        { "Have / want", 76, "What you and your alts hold plus what is up on the auction house / how many it wants up at once." },
        { "Sure", 84, SURE_TIP } },
    test = { main = 1, who = "Made by", whoTip = "Which of your characters know the recipe. * marks this character.",
        { "Upside/day", 78, "The best case gold a day, if it sells as well as similar items do. Untested: a guess until you have sold some." },
        { "Profit each", 78, "What one sale would clear: the price after the auction cut, less the materials and the deposits lost when a listing runs out." },
        { "Post at", 74, POST_TIP },
        { "Sells in", 58, "A guess at how long one takes to sell, from similar items." },
        { "Chance", 52, "A guess at the chance one sells before the listing runs out (your Listing length)." },
        { "Have / want", 76, "What you and your alts hold plus what is up on the auction house / how many to test with." },
        { "Sure", 84, SURE_TIP } },
    stop = { main = 3, who = "Why", whoTip = "Why it isn't paying its way.",
        { "Sold", 64, "Units sold / units whose listing has finished (sold, expired or cancelled)." },
        { "Deposits lost", 86, "The total in deposits lost on listings that expired or were cancelled." },
        { "Profit", 78, "The total profit so far, after the auction cut and materials. ? means the cost to make isn't known." } },
    items = { main = 5, who = "Last sale", whoTip = "When one last sold.",
        { "Sold", 64, "Units sold / units whose listing has finished (sold, expired or cancelled)." },
        { "Sold %", 62, "The share of finished units that sold. The rest expired or were cancelled." },
        { "Time to sell", 80, "The usual time from posting to selling." },
        { "Avg sale", 78, "The average price each sold for, before the auction cut." },
        { "Profit", 78, "The total profit so far, after the auction cut and materials. ? means the cost to make isn't known." },
        { "Up now", 52, "Units of yours on the auction house now." } },
    mats = { main = 6, nameW = 200, who = "Hint", whoTip = "What to do with it, from its price history. Hover the row for why. 'craft: X' means it earns 10% or more made into X first.",
        { "Trend/wk", 64, "How fast the price is moving: the change a week over the last two weeks." },
        { "vs 30d", 56, "Today's price against the middle of the last 30 days. Plus is dear, minus is cheap." },
        { "Price each", 70, "The lowest listing in your last full scan (the usual price instead when that listing is a lowball)." },
        { "Crafted", 74, "What one unit earns EXTRA (+) or LESS (-) made into your best known recipe than sold as it is, after the auction cut." },
        { "Held", 52, "How many you and your alts hold: bags, bank and mail." },
        { "Total after cut", 100, "What all you hold would bring at today's price, after the auction cut." } },
    sell = { main = 5, who = "Status", whoTip = "Whether Post next can post it yet. Sorted the way Post next takes them.",
        { "Posted", 56, "Units already posted from this plan." },
        { "To post", 56, "Units still to post." },
        { "In bags", 56, "Units in this character's bags now. The rest come by bank run or mail (the Plans page)." },
        { "Price each", 78, "The price each it posts at: the lowest listing in your last full scan, matched. Never under it." },
        { "Total after cut", 100, "What the units still to post bring in total, after the auction cut." } },
    log = { who = "What happened", whoTip = "What became of the listing.",
        { "Qty", 44, "Units in the listing." },
        { "Price each", 78, "The price each it was posted at." },
        { "Posted", 70, "When it was posted." },
        { "By", 90, "The character that posted it." } },
    summary = { who = "" },
    today = { who = "" },
}

local function Pct(v) return v and ("%d%%"):format(math.floor(v * 100 + 0.5)) or "-" end

-- (the shell's good / bad / warning colours when it has them)
local GOOD, BAD, WARN = UI.GOOD or "9fd08a", UI.BAD or "ff8a65", UI.WARN or "ffb040"
local function Green(s) return "|cff" .. GOOD .. s .. "|r" end
local function Red(s) return "|cff" .. BAD .. s .. "|r" end
local function Amber(s) return "|cff" .. WARN .. s .. "|r" end
local MUTED_HEX, INK_HEX, DIM_HEX = UI.MUTED_HEX or "9a9484", UI.INK_HEX or "e8e3d5", UI.DIM_HEX or "6b665c"
local function Muted(s) return "|cff" .. MUTED_HEX .. s .. "|r" end
local function Signed(c) if not c then return Muted("?") end return c >= 0 and Green(Money(c)) or Red(Money(c)) end

local function AltName(n) return JQ.Alts and JQ.Alts.Display and JQ.Alts.Display(n) or n end

local function WhoText(names)
    if not names or #names == 0 then return Muted("-") end
    local me = M.Me()
    local parts = {}
    for i, n in ipairs(names) do
        if i > 2 then parts[#parts + 1] = Muted("+" .. (#names - 2)); break end
        local data = JQ.Alts.RealmTable()[n]
        local disp = AltName(n)
        parts[#parts + 1] = ("|cff%s%s|r"):format(UI.ClassHex(data and data.class), n == me and (disp .. "*") or disp)
    end
    return table.concat(parts, ", ")
end

-------------------------------------------------------------------------------
--  Rows for each view
-------------------------------------------------------------------------------
local function Matches(name)
    local needle = win.search:Needle()
    return needle == "" or (name or ""):lower():find(needle, 1, true) ~= nil
end

local function EvRows(list, upside)
    local out = {}
    for _, ev in ipairs(list) do
        local name, q = UI.ItemNameQuality(ev.id)
        if Matches(name) then
            -- how sure it is, as a column that sorts (surest first)
            local sureKey, sureLabel, sureRank, sureHex = "guess", "guess", 1, MUTED_HEX
            if M.Confidence then sureKey, sureLabel, sureRank, sureHex = M.Confidence(ev.id, ev) end
            if sureKey == "measured" then sureLabel = "measured" end
            out[#out + 1] = {
                id = ev.id, name = name, q = q, ev = ev, who = WhoText(ev.makers),
                cols = {
                    Signed(upside and ev.gpdHigh or ev.gpd),
                    Signed(ev.profitU),
                    Money(ev.price),
                    Hours(ev.hours),
                    Pct(ev.p),
                    ("%d|cff" .. MUTED_HEX .. "/%d|r"):format((ev.have or 0) + (ev.listedMine or 0), ev.target or 0),
                    ("|cff%s%s|r"):format(sureHex, sureLabel),
                },
                keys = { upside and ev.gpdHigh or ev.gpd, ev.profitU, ev.price, ev.hours, ev.p, (ev.have or 0) + (ev.listedMine or 0), sureRank },
                whoKey = ev.makers and ev.makers[1] or "",
                make = ev.mine and (ev.toMake or 0) > 0 and ev.toMake or nil,
                makeAlt = not ev.mine and (ev.toMake or 0) > 0 and ev.toMake or nil,
                maker = not ev.mine and ev.makers and ev.makers[1] or nil,
            }
        end
    end
    return out
end

local function StopRows(list)
    local out = {}
    for _, ev in ipairs(list) do
        local it = ev.item
        local name, q = UI.ItemNameQuality(ev.id)
        if it and Matches(name) then
            out[#out + 1] = {
                id = ev.id, name = name, q = q, ev = ev, who = Amber(table.concat(ev.reasons, "; ")),
                whoKey = table.concat(ev.reasons, "; "),
                keys = { it.soldN, it.depLost, it.profitU > 0 and it.profit or nil },
                cols = {
                    ("%d/%d"):format(it.soldN, it.soldN + it.expN + it.canN),
                    it.depLost > 0 and Red(Money(it.depLost)) or Muted("-"),
                    it.profitU > 0 and Signed(it.profit) or Muted("?"),
                },
            }
        end
    end
    return out
end

local function ItemRows()
    local st = M.Stats()
    local out = {}
    for id, it in pairs(st.items) do
        local name, q = UI.ItemNameQuality(id)
        if Matches(name) then
            local done = it.soldN + it.expN + it.canN
            local med = M.Median(it.hours)
            out[#out + 1] = {
                id = id, name = name, q = q, item = it, who = Muted(M.Ago(it.lastSale)), sortKey = it.net,
                whoKey = it.lastSale or 0,
                keys = { it.soldN, done > 0 and it.soldN / done or nil, med, it.soldN > 0 and it.rev / it.soldN or nil,
                    it.profitU > 0 and it.profit or nil, it.live },
                cols = {
                    ("%d/%d"):format(it.soldN, done),
                    done > 0 and Pct(it.soldN / done) or Muted("-"),
                    med and Hours(med) or Muted("-"),
                    it.soldN > 0 and Money(it.rev / it.soldN) or Muted("-"),
                    it.profitU > 0 and Signed(it.profit) or Muted("?"),
                    it.live > 0 and tostring(it.live) or Muted("-"),
                },
            }
        end
    end
    table.sort(out, function(a, b) return (a.sortKey or 0) > (b.sortKey or 0) end)
    return out
end

local function Status(L)
    local left = M.Left(L)
    if L.st == "pend" and not L.conf then return Muted("posting...") end
    if L.st ~= "done" then
        local ends = (L.t or 0) + (L.dur or 48) * 3600
        local sold = (L.sold or 0) > 0 and (Green(("%d sold"):format(L.sold)) .. ", ") or ""
        return sold .. ("up, %s left"):format(Hours(math.max(0, ends - time()) / 3600))
    end
    local parts = {}
    if (L.sold or 0) > 0 then
        local h = (L.sT and L.sold > 0) and L.sT / L.sold or nil
        parts[#parts + 1] = Green(((L.sold == L.q) and "sold" or ("%d sold"):format(L.sold))
            .. ((h and not L.adopt) and (" in " .. Hours(h)) or ""))
            .. ((L.est or 0) > 0 and Muted(" (no mail yet)") or "")
    end
    if (L.exp or 0) > 0 then parts[#parts + 1] = Red(((L.exp == L.q) and "expired" or ("%d expired"):format(L.exp))) .. ((L.inf or 0) > 0 and Muted(" (by the clock)") or "") end
    if (L.can or 0) > 0 then parts[#parts + 1] = Amber((L.can == L.q) and "cancelled" or ("%d cancelled"):format(L.can)) end
    if left > 0 then parts[#parts + 1] = left .. " unaccounted" end
    return table.concat(parts, ", ")
end

local function LogRows()
    local out = {}
    for _, L in pairs(M.Book().listings) do
        local name = L.name or (L.id and UI.ItemNameQuality(L.id)) or "?"
        if Matches(name) then
            local _, q = L.id and UI.ItemNameQuality(L.id)
            local status = Status(L)
            out[#out + 1] = {
                id = L.id, name = name, q = q, L = L, who = status, t = L.t or 0,
                whoKey = (status:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")),
                keys = { L.q, L.u, L.t or 0, L.who or "" },
                cols = {
                    tostring(L.q or "?"),
                    Money(L.u),
                    L.adopt and Muted("before") or M.Ago(L.t),
                    WhoText({ L.who }),
                },
            }
        end
    end
    table.sort(out, function(a, b) return a.t > b.t end)
    while #out > 300 do table.remove(out) end
    return out
end

-- Crafting materials: price now against their history, and what to do.
local HINT_COLOUR = { [6] = WARN, [5] = WARN, [4] = WARN, [3] = MUTED_HEX, [2] = GOOD, [1] = GOOD, [0] = BAD, [-1] = DIM_HEX }
local function PctSigned(v)
    if not v then return Muted("-") end
    local s = ("%s%d%%"):format(v >= 0 and "+" or "", math.floor(v * 100 + (v >= 0 and 0.5 or -0.5)))
    if v >= 0.05 then return Green(s) elseif v <= -0.05 then return Red(s) end
    return s
end
local function MatRows()
    local out = {}
    for _, r in ipairs(M.MatRows(win.search:Needle())) do
        local t = r.trend
        local name, q = M.MatName(r.id)
        out[#out + 1] = {
            id = r.id, name = name, q = q, mat = r,
            -- (the lowball note and the rest of the story are in the row's tooltip: the cell stays short)
            -- (what to craft it into comes before "kept", and the name column is
            -- narrower in this view, so a long recipe name has room)
            who = ("|cff%s%s|r"):format(HINT_COLOUR[t.hintKey] or MUTED_HEX, t.hint)
                .. ((r.gainPct and r.gainPct >= 0.1) and ("  " .. Green("craft: " .. (M.MatName(r.best.out)))) or "")
                .. ((M.Kept and M.Kept(r.id)) and Muted("  kept") or ""),
            whoKey = t.hintKey,
            keys = { t.weekPct, t.vs30, t.now, r.gain, r.held, r.value },
            cols = {
                PctSigned(t.weekPct),
                PctSigned(t.vs30),
                t.now and Money(t.now) or Muted("-"),
                -- (the sign is written out: red and green alone don't say which way)
                r.gain and ((r.gain >= 0 and Green("+" .. Money(r.gain)) or Red(Money(r.gain)))
                    .. (r.gainPct and Muted((" %s%d%%"):format(r.gainPct >= 0 and "+" or "-", math.floor(math.abs(r.gainPct) * 100 + 0.5))) or ""))
                    or Muted("-"),
                r.held > 0 and tostring(r.held) or Muted("-"),
                r.value and Money(r.value) or Muted("-"),
            },
        }
    end
    -- the usual order: what your stock is worth, most first
    table.sort(out, function(a, b)
        local x, y = a.mat.value or -1, b.mat.value or -1
        if x ~= y then return x > y end
        return a.name < b.name
    end)
    return out
end

-- An Auctionator shopping list of items = { {id, n} } (n: how many, or nil).
local function ShoppingList(items, listName, what)
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if not (api and api.CreateShoppingList and api.ConvertToSearchString) then
        JQ.Print("A shopping list needs Auctionator.")
        return
    end
    local terms = {}
    for _, e in ipairs(items) do
        local name = M.MatName(e.id)
        local ok, str = pcall(api.ConvertToSearchString, "JaseTools", { searchString = name, isExact = true, quantity = e.n })
        terms[#terms + 1] = (ok and type(str) == "string") and str or name
    end
    local ok = pcall(api.CreateShoppingList, "JaseTools", listName, terms)
    JQ.Print(ok and ("Auctionator shopping list \"%s\" made with %d item(s)%s: open Auctionator's Shopping tab at the auction house."):format(listName, #terms, what or "")
        or "Auctionator couldn't make the shopping list.")
end

local function ItemLabel(id, n)
    local name, q = M.MatName(id)
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
    -- (ordinary items are ink, the rest keep the game's quality colour)
    return (n and (n .. " ") or "") .. ((c and (q or 1) ~= 1 and c.hex) or ("|cff" .. INK_HEX)) .. name .. "|r"
end

-- The Post next button: its label (with the reason when it can't be pressed),
-- whether it can be pressed, and how many listings are ready.
local function PostNextState()
    if not (M.SellPlan and M.SellPlan()) then return "Post next: no plan", false, 0 end
    local ready = M.SellReady()
    if M.SellPending() then return "Posting...", false, ready end
    if not M.ScanFresh() then return "Post next: full scan first", false, ready end
    if ready < 1 then return "Post next: none in bags", false, ready end
    if not M.AHOpen() then return ("Post next (%d): go to auction house"):format(ready), false, ready end
    return ("Post next (%d)"):format(ready), true, ready
end

-- What the next click of Post next lists, in words (nil: nothing ready).
local function NextText()
    local nx = M.SellNext and M.SellNext()
    if not nx then return nil end
    return ("Next: %s at %s each%s = %s total after the cut"):format(ItemLabel(nx.id, nx.qty), Money(nx.unit),
        nx.hours and (" for %dh"):format(nx.hours) or "", Money(nx.total))
end

local POST_NEXT_TIP = "At the auction house: posts the sell plan's next material that is in your bags, one click a listing, at the lowest price in your last full scan (matched, never under it). The line beside it says what the next click posts and for how long. A material whose hint no longer says sell is skipped until the next full scan."

-- A Post button for n of id that are in the bags: its label, whether it can
-- be pressed, and its tooltip (with the listing length it will use and the
-- deposit for it).
local POST_TIP_ROW = "At the auction house, with it in this character's bags: posts one listing a click at this price (the lowest in your last full scan, matched or a little over: never under it)."
local function PostButton(id, n, bags, atAH, posting)
    local hours, advised
    if M.PostHours then hours, advised = M.PostHours(id) end
    local tip = POST_TIP_ROW
    if hours then
        local usual = advised and M.PostLength and select(2, M.PostLength(id)) or nil
        tip = tip .. (" Posts for %dh: %s."):format(hours, usual
            and ("the shortest length that covers how long yours take to sell (most within %s)"):format(Hours(usual))
            or "your Listing length")
        if M.DepositFor then
            local ok, dep, from = pcall(M.DepositFor, id, hours)
            if ok and type(dep) == "number" then
                tip = tip .. (" Deposit about %s%s."):format(Money(dep * math.max(1, n)), from == "guess" and " (estimated)" or "")
            end
        end
    end
    local label, on
    if posting then label, on = "Posting...", false
    elseif bags < 1 then label, on = "Not in bags", false
    elseif not atAH then label, on = "Post: go to auction house", false
    elseif M.ScanFresh and not M.ScanFresh() then label, on = "Post: full scan first", false
    else label, on = ("Post %d%s"):format(n, (hours and advised) and (" for %dh"):format(hours) or ""), true end
    return label, on, tip
end

-- How fresh the prices are, as one coloured line (Market > Today and the Today page start with it).
local function ScanLine(T)
    if T.scanState == "running" then
        return (Amber("A full scan is running.") .. Muted("  The plan redraws by itself when it finishes."))
    elseif not T.scanAge then
        return (Red(T.scanState == "failed" and "The last full scan didn't finish: scan again." or "No full scan yet.")
            .. Muted("  Run Auctionator's full scan at the auction house: sell, flip and vendor advice need today's prices."))
    elseif T.fresh then
        local n = T.scansToday or 0
        return (Green(("Prices: full scan %s ago."):format(Hours(T.scanAge / 3600)))
            .. (T.scanState == "failed" and Muted("  (A later scan didn't finish and isn't counted: scan again.)")
                or (n > 0 and Muted(("  %d scan%s today feed%s the measured sales."):format(n, n == 1 and "" or "s", n == 1 and "s" or "")) or "")))
    elseif T.scanState == "failed" then
        return (Red("The last full scan didn't finish: scan again.") .. Muted(("  Prices are %s old."):format(Hours(T.scanAge / 3600))))
    elseif T.scanAge <= 12 * 3600 then
        return (Amber(("Prices are %s old."):format(Hours(T.scanAge / 3600)))
            .. Muted("  Scan now: sell and flip advice need it, and a second scan today lets JaseTools measure real sales."))
    else
        return (Amber(("Prices are %s old."):format(Hours(T.scanAge / 3600))) .. Muted("  Run a full scan: sell, flip and vendor advice only show on today's prices."))
end
end

-- Today's plan, as lines to work down. Sections with nothing to do are named
-- in one line at the end. Which sections are shown in full (this session):
local expanded = {}

local function TodayRows()
    local T = M.Today()
    local rows = {}
    local nothing = {}
    local function head(text, right) rows[#rows + 1] = { text = ("|cff%s%s|r"):format(UI.AccentHex(), text:upper()), right = right and Muted(right) or nil, head = true } end
    -- o = { id (item tooltip), ev (the advisor's working), trend (an item id: its price history),
    --       btn, action, on, tip (the button's tooltip), w (its width) }
    local function line(l, r, o)
        o = o or {}
        rows[#rows + 1] = { text = "  " .. l, right = r, tipID = o.id, ev = o.ev, trendID = o.trend,
                            btn = o.btn, action = o.action, btnOn = o.on ~= false, btnTip = o.tip, btnW = o.w }
    end
    -- a section's rows, the first few (Show all opens the rest)
    local function each(key, list, fn)
        local cap = expanded[key] and #list or SECTION_ROWS
        for i, e in ipairs(list) do
            if i > cap then
                line(Muted(("and %d more"):format(#list - cap)), nil,
                    { btn = "Show all", action = function() expanded[key] = true; Refresh() end })
                break
            end
            fn(e)
        end
        if expanded[key] and #list > SECTION_ROWS then
            line(Muted(("showing all %d"):format(#list)), nil,
                { btn = "Show less", action = function() expanded[key] = nil; Refresh() end })
        end
    end
    -- how sure a suggestion is, as a short coloured tag that starts the right-hand text
    local function sure(id, ev) return M.ConfidenceTag and (M.ConfidenceTag(id, ev) .. "  ") or "" end
    local atAH = M.AHOpen and M.AHOpen() or false
    local posting = M.SellPending and M.SellPending() or false
    local plan = M.SellPlan and M.SellPlan() or nil
    local vendorN = #(T.toVendor or {}) + #(T.fromVendor or {})

    -- how fresh the prices are
    line(ScanLine(T))

    -- the whole day in one line
    do
        local parts = {}
        local function count(label, n) if n > 0 then parts[#parts + 1] = ("%s |cff" .. INK_HEX .. "%d|r"):format(label, n) end end
        count("Post", #T.post); count("Relist", #(T.relist or {})); count("Buy", #T.buy)
        count("Sell", plan and #M.SellLeft() or #T.sell)
        count("Flip", #T.flip); count("Make", #T.make); count("Learn", #(T.learn or {})); count("Vendor flips", vendorN)
        line(#parts > 0 and ("Today:   " .. table.concat(parts, Muted("   |   "))) or Muted("Today: nothing stands out by the last full scan."))
    end

    -- POST: finished goods you hold
    if #T.post > 0 then
        head("Post what you already hold", ("about %s total after the cut"):format(Money(T.gold.post)))
        each("post", T.post, function(e)
            local me, where = M.Me(), {}
            if e.bags > 0 then where[#where + 1] = e.bags .. " in your bags" end
            for _, w in ipairs(e.where or {}) do
                if w.who == me then
                    if w.n > e.bags then where[#where + 1] = (w.n - e.bags) .. " in your bank or mail" end
                else
                    where[#where + 1] = ("%d on %s"):format(w.n, AltName(w.who))
                end
            end
            local n = math.min(e.n, math.max(e.bags, 0))
            local label, on, tip = PostButton(e.id, n, e.bags, atAH, posting)
            line(ItemLabel(e.id, e.n) .. (e.test and Muted("  test") or "") .. (#where > 0 and Muted("  " .. table.concat(where, ", ")) or ""),
                ("post at %s each  %s"):format(Money(e.price), Muted("= " .. Money(e.value) .. " total after the cut")),
                { id = e.id, ev = e.ev, btn = label, on = on, w = 160,
                  action = function() if M.PostCraft then M.PostCraft(e.id, e.price, n) end end, tip = tip })
        end)
    else
        nothing[#nothing + 1] = "post"
    end

    -- RELIST: what ran out and came back
    if #(T.relist or {}) > 0 then
        head("Relist: expired and back in your bags or mail", T.gold.relist > 0 and ("about %s total after the cut"):format(Money(T.gold.relist)) or nil)
        each("relist", T.relist, function(e)
            local me, where = M.Me(), {}
            if e.bags > 0 then where[#where + 1] = e.bags .. " in your bags" end
            for _, who in ipairs(e.mail or {}) do
                where[#where + 1] = who == me and "in your mail" or ("in the mail on " .. AltName(who))
            end
            local n = math.min(e.n, math.max(e.bags, 0))
            local label, on, tip = PostButton(e.id, n, e.bags, atAH, posting)
            if e.bags < 1 then label = "In the mail" end
            if not e.price then label, on = "No price", false end
            line(ItemLabel(e.id, e.n) .. Muted(("  ran out %s%s"):format(M.Ago(e.t), #where > 0 and (", " .. table.concat(where, ", ")) or "")),
                e.price and ("post at %s each  %s"):format(Money(e.price), Muted("= " .. Money(e.value) .. " total after the cut"))
                    or Muted("not in the last full scan: no price to post at"),
                { id = e.id, ev = e.ev, trend = (not e.ev) and e.id or nil, btn = label, on = on, w = 160,
                  action = function() if M.PostCraft and e.price then M.PostCraft(e.id, e.price, n) end end, tip = tip })
        end)
    end

    -- BUY: materials
    if #T.buy > 0 then
        head("Buy", T.gold.buy > 0 and ("about %s total for today's crafts"):format(Money(T.gold.buy)) or "cheap now: worth stocking up")
        each("buy", T.buy, function(e)
            local tag = (e.tag == "cheap" and Green(("cheap now, %d%% under usual"):format(math.floor(-e.vs30 * 100 + 0.5))))
                or (e.tag == "dear" and Red(("dear now, %d%% over usual"):format(math.floor(e.vs30 * 100 + 0.5)))) or ""
            line(ItemLabel(e.id, e.n) .. Muted(e.why == "stock" and "  stock up while it's cheap" or "  for today's crafts"),
                (e.cost and ("%s each = %s total"):format(Money(e.unit), Money(e.cost)) or Muted("no price")) .. (tag ~= "" and ("  " .. tag) or "")
                    .. (e.lowball and Muted("  a lowball is listed: grab it") or ""), { id = e.id, trend = e.id })
        end)
        line(Muted("Everything in this section as one Auctionator shopping list."), nil,
            { btn = "Shopping list", action = function() ShoppingList(T.buy, "JaseTools: today") end,
              tip = "Makes the Auctionator shopping list \"JaseTools: today\" with every material in this section and how many of each." })
    else
        nothing[#nothing + 1] = "buy"
    end

    -- SELL: materials (a sell plan in progress, or what Plan sales would take)
    if plan then
        local left = M.SellLeft()
        local ready, waiting = 0, 0
        for _, e in ipairs(left) do
            if e.ready > 0 then ready = ready + 1 else waiting = waiting + 1 end
        end
        head("Sell materials", ("sell plan: %d ready to post, %d waiting"):format(ready, waiting))
        local label, on = PostNextState()
        line(NextText() or Muted("Nothing ready to post yet: the rest comes by bank run or mail (the Plans page)."), nil,
            { btn = label, on = on, action = function() M.PostNext() end, w = 220, tip = POST_NEXT_TIP })
        each("plan", left, function(e)
            local note = e.skip and Amber("skipped until the next full scan: " .. e.skip)
                or (e.hold and Amber("waiting: " .. e.hold))
                or (e.ready >= e.left and Green("ready")) or (e.ready > 0 and Green(e.ready .. " ready"))
                or Muted("waiting: bank run or mail")
            line(ItemLabel(e.id, e.left), (e.unit and (Money(e.unit) .. " each  ") or "") .. note, { id = e.id, trend = e.id })
        end)
    elseif not T.fresh then
        if (T.sellMaybe or 0) > 0 then
            head("Sell materials")
            line(Amber(("%d material(s) may be worth selling."):format(T.sellMaybe)) .. Muted("  Run a full scan to confirm: the hints are only trusted on today's prices."))
        else
            nothing[#nothing + 1] = "sell"
        end
    elseif #T.sell > 0 then
        head("Sell materials", ("about %s total after the cut"):format(Money(T.gold.sell)))
        each("sell", T.sell, function(e)
            line(ItemLabel(e.id, e.n), (e.unit and ("%s each = %s total after the cut"):format(Money(e.unit), Money(e.value)) or "")
                .. Muted("  " .. (e.hint or "")), { id = e.id, trend = e.id })
        end)
        if M.PlanSales and JQ.IsEnabled("sellPlan") then
            line(Muted("Gathers them from your bank, mail and alts, then Post next posts them."), nil,
                { btn = "Plan sales", action = function() M.PlanSales() end,
                  tip = "Asks first, saying what it will sell and for how much. Then your bank run and what each alt sends are on the Plans page." })
        else
            line(Muted("Switch on \"Sell plan for materials\" in Settings (/jq) to gather and post them in a few clicks."))
        end
    else
        nothing[#nothing + 1] = "sell"
    end

    -- FLIP
    if #T.flip > 0 or (T.flipOver or 0) > 0 then
        head("Flip", "buy now, relist near the usual price")
        each("flip", T.flip, function(f)
            local seen = M.DemandText and M.DemandText(f.id)
            line(ItemLabel(f.id, f.n) .. Muted(("  %s%s"):format(f.listed and (f.listed .. " listed") or "? listed", seen and (", " .. seen) or "")),
                sure(f.id) .. ("buy %d at %s, relist at %s each  %s"):format(f.n or 1, Money(f.now), Money(f.sellAt),
                    Green(("+%s (%d%%)"):format(Money((f.back or 0) - (f.outlay or 0)), math.floor(f.pct * 100 + 0.5)))),
                { id = f.id, trend = f.id })
        end)
        local budget = T.flipBudget
        local over = (T.flipOver or 0) > 0 and Muted(("  %d more left out by the budget."):format(T.flipOver)) or ""
        line((#T.flip > 0 and ("Outlay %s total, expect about %s back after the cut."):format(Money(T.flipOutlay or 0), Money(T.flipBack or 0))
                or Amber("The budget is too small for any of today's flips.")) .. over, nil,
            { btn = "Budget: " .. (budget and (math.floor(budget / 10000 + 0.5) .. "g") or "no limit"), w = 112,
              action = function() if M.CycleFlipBudget then M.CycleFlipBudget(); Refresh() end end,
              tip = "The most gold today's flips may tie up. Click to change: 10g, 50g, 200g, no limit. The list fills best return first, and never buys more of one thing than about two days of what is seen to sell." })
        if #T.flip > 0 then
            line(Muted("Only the cheapest listings are that cheap: buy those, up to the number shown."), nil,
                { btn = "Shopping list", action = function() ShoppingList(T.flip, "JaseTools: flips") end,
                  tip = "Makes the Auctionator shopping list \"JaseTools: flips\" with these items and how many of each, to search for them at the auction house." })
        end
    else
        nothing[#nothing + 1] = "flip"
    end

    -- MAKE
    if #T.make > 0 then
        head("Make", T.gold.make > 0 and ("about %s a day once it's all up"):format(Money(T.gold.make)) or "tests: 1-2 of each, to see if they sell")
        each("make", T.make, function(m)
            local who = (not m.mine and m.maker) and Muted("  (" .. AltName(m.maker) .. ")") or ""
            local proof = M.EvidenceText and m.ev and M.EvidenceText(m.ev) or nil
            -- (the price to post at is in the row's tooltip: with a button there is no room for it here)
            line(ItemLabel(m.id, m.n) .. who .. Muted("  " .. (proof or "")),
                sure(m.id, m.ev) .. ("%s%s a day  %s"):format(m.test and "up to " or "", Signed(m.gpd), Muted(("%s profit each"):format(Money(math.max(0, m.profitU))))),
                { id = m.id, ev = m.ev, btn = (m.mine and "Make " or "Plan ") .. m.n,
                  action = function() MarketMake({ id = m.id, n = m.mine and m.n or nil, altN = (not m.mine) and m.n or nil, maker = (not m.mine) and m.maker or nil }) end,
                  tip = m.mine and "Opens the profession with this recipe picked and the Crafts box filled in. Materials your bags are short of go on a plan (your alts send them, the rest is a buy list)."
                      or "Plans the materials for the alt that makes it (your other alts send theirs)." })
        end)
    else
        nothing[#nothing + 1] = "make"
    end

    -- LEARN
    if #(T.learn or {}) > 0 then
        head("Learn", "trainer recipes that would pay (untested, like Test)")
        each("learn", T.learn, function(l)
            line(ItemLabel(l.id) .. Muted(("  %s %d, %s"):format(l.prof, l.skill, AltName(l.who))),
                ("up to %s a day  %s"):format(Signed(l.gpd), Muted(("%s profit each: costs %s each, sells about %s each"):format(Money(l.profitU), Money(l.cost), Money(l.price)))),
                { id = l.id, trend = l.id })
        end)
    end

    -- VENDOR FLIPS, both ways
    if T.vendorPending then
        head("Vendor flips: auction to vendor", "buy on the auction house, sell to any vendor")
        line(Muted("checking... (everything the scan saw, against what a vendor pays: it fills in by itself)"))
    elseif #(T.toVendor or {}) > 0 then
        head("Vendor flips: auction to vendor", "buy on the auction house, sell to any vendor")
        each("toVendor", T.toVendor, function(f)
            line(ItemLabel(f.id) .. (f.listed and Muted(("  %d listed"):format(f.listed)) or ""),
                ("buy at %s each, vendor pays %s each  %s"):format(Money(f.now), Money(f.vendor), Green("+" .. Money(f.profit) .. " each")), { id = f.id })
        end)
        line(Muted("Only the cheapest listings are under the vendor's price: buy those."), nil,
            { btn = "Shopping list", action = function() ShoppingList(T.toVendor, "JaseTools: vendor flips") end,
              tip = "Makes the Auctionator shopping list \"JaseTools: vendor flips\" with these items, to search for them at the auction house." })
    end
    if #(T.fromVendor or {}) > 0 then
        head("Vendor flips: vendor to auction", "buy from a vendor, post on the auction house")
        each("fromVendor", T.fromVendor, function(f)
            local seen = M.DemandText and M.DemandText(f.id)
            line(ItemLabel(f.id) .. Muted("  " .. (seen or "") .. (f.limited and ", limited supply" or "")),
                ("vendor %s each, auction %s each  %s"):format(Money(f.vendor), Money(f.now), Green(("+%s each (%d%%)"):format(Money(f.profit), math.floor(f.pct * 100 + 0.5)))),
                { id = f.id, trend = f.id })
        end)
    end
    if vendorN == 0 and not T.vendorPending then nothing[#nothing + 1] = "vendor flips" end

    -- everything with nothing to do, in one line
    if #nothing > 0 then
        local why = ""
        if not T.fresh then
            why = "  Sell, flip and vendor advice need a fresh full scan."
        elseif #T.make == 0 then
            why = "  Your proven sellers are stocked: the Test view may have things to try."
        end
        line(Muted("Nothing today for: " .. table.concat(nothing, ", ") .. "." .. why))
    end
    return rows
end

-- The sell plan, item by item, in the order Post next takes them. With no
-- plan yet, what Plan sales would put on one (and what it would leave out).
local function SellViewRows()
    local out = {}
    if not M.SellPlan then return out end
    local cut = 1 - (M.Book().cut or 0.05)
    local function row(id, status, key, posted, left, bags, unit)
        local name, q = M.MatName(id)
        if not Matches(name) then return end
        local total = unit and left and left > 0 and unit * left * cut or nil
        out[#out + 1] = {
            id = id, name = name, q = q, who = status, whoKey = key, sell = true, ord = #out + 1,
            keys = { posted, left, bags, unit, total },
            cols = {
                posted and posted > 0 and tostring(posted) or Muted("-"),
                left and left > 0 and tostring(left) or Muted("-"),
                bags and tostring(bags) or Muted("-"),
                unit and Money(unit) or Muted("-"),
                total and Money(total) or Muted("-"),
            },
        }
    end
    local plan = M.SellPlan()
    if plan then
        local nx = M.SellNext and M.SellNext()
        local seen = {}
        -- (already in Post next's order)
        for _, e in ipairs(M.SellLeft()) do
            seen[e.id] = true
            local it = plan.items[e.id] or {}
            if e.skip then
                row(e.id, Amber("skipped until the next full scan: " .. e.skip), 1, it.posted or 0, e.left, e.bags, e.unit)
            elseif e.hold then
                row(e.id, Amber("waiting: " .. e.hold), 1, it.posted or 0, e.left, e.bags, e.unit)
            elseif nx and nx.id == e.id then
                row(e.id, Green(("next: Post next posts %d"):format(nx.qty)), 5, it.posted or 0, e.left, e.bags, nx.unit)
            elseif e.bags >= e.left then
                row(e.id, Green("ready"), 4, it.posted or 0, e.left, e.bags, e.unit)
            elseif e.bags > 0 then
                row(e.id, Green(("%d ready"):format(e.bags)) .. Muted(", the rest by bank run or mail"), 3, it.posted or 0, e.left, e.bags, e.unit)
            else
                row(e.id, Muted("waiting: bank run or mail"), 2, it.posted or 0, e.left, e.bags, e.unit)
            end
        end
        for id, it in pairs(plan.items) do
            if not seen[id] then row(id, Muted("posted"), 0, it.posted or 0, 0, nil, M.SellPrice(id)) end
        end
    else
        local c = M.SellCandidates()
        -- (on old prices nothing is promised: the hints are only trusted on today's)
        local fresh = not M.ScanFresh or M.ScanFresh()
        for _, e in ipairs(c.sell) do
            row(e.id, (fresh and "would go on the plan" or (Amber("full scan first") .. ": may go on the plan"))
                .. Muted(("  %d yours, %d from alts"):format(e.mine, e.alts)), 4, 0, e.n, nil, e.unit)
        end
        for _, e in ipairs(c.skipped) do
            row(e.id, Muted("left out: " .. e.why), 1, 0, nil, nil, M.SellPrice(e.id))
        end
    end
    return out
end

local function SummaryRows()
    local st = M.Stats()
    local T = st.totals
    local rows = {}
    local function head(s) rows[#rows + 1] = { text = ("|cff%s%s|r"):format(UI.AccentHex(), s:upper()), head = true } end
    local function line(l, r) rows[#rows + 1] = { text = l, right = r } end
    local set = M.Settings()

    head("Income (totals, after the auction house cut)")
    line("Today", Money(T.day))
    line("Last 7 days", ("%s   |cff" .. MUTED_HEX .. "profit %s, deposits lost %s|r"):format(Money(T.week), Money(T.profitWeek), Money(T.depWeek)))
    line("Last 30 days", ("%s   |cff" .. MUTED_HEX .. "profit %s, deposits lost %s|r"):format(Money(T.month), Money(T.profitMonth), Money(T.depMonth)))
    line("Average a day (30 days)", Money((T.month - T.depMonth) / 30) .. Muted("   after deposits lost"))
    line("Up on the auction house now", ("%d units, %s total at the prices you listed"):format(T.liveUnits, Money(T.liveValue)))

    head("How things sell")
    local done = T.soldMonth + T.failMonth
    line("Sold % (30 days)", done > 0 and ("%s  |cff" .. MUTED_HEX .. "(%d sold, %d expired or cancelled)|r"):format(Pct(T.soldMonth / done), T.soldMonth, T.failMonth) or Muted("nothing finished yet"))
    local med = M.Median(st.G.hours)
    line("Typical time to sell", med and Hours(med) or Muted("-"))
    line("Auction house cut", ("%.1f%%%s"):format((st.cut or 0.05) * 100, M.Book().cut and "" or Muted("  (assumed until a sale mail is read)")))

    head("How right the forecasts have been")
    local cal = st.cal.g
    if cal.cnt > 0 and cal.n > 0 then
        line("Listings checked", tostring(cal.cnt))
        line("Forecast against what happened", ("it said %s would sell; %s did"):format(Pct(cal.pred / cal.n), Pct(cal.out / cal.n)))
        local bias = cal.err / (cal.n + 10)
        line("So guesses for new items are moved", ("%s%d%%"):format(bias >= 0 and "+" or "", math.floor(bias * 100 + 0.5)))
    else
        line(Muted("Every post records a forecast; once listings finish they are checked here."))
    end

    -- (only at the lowest and over it: JaseTools never posts under the lowest
    -- listing, so the under-the-lowest rows would only suggest undercutting)
    head("What it has learned about price")
    line(Muted("JaseTools never posts under the lowest listing: at the same price the oldest listing sells first."))
    for i, bk in ipairs(M.BUCKETS) do
        local d = st.buckets[i]
        if bk.max > 0.97 then
            line("Posted " .. bk.label, i == 3 and ("the usual speed  |cff" .. MUTED_HEX .. "(what the others are measured against)|r")
                or ("sells %.2fx as fast  |cff" .. MUTED_HEX .. "(%d%% from your sales, %d%% a starting guess)|r"):format(d.mult / math.max(0.01, st.buckets[3].mult), d.weight * 100, (1 - d.weight) * 100))
        end
    end

    head("Top earners (all time, total profit or income)")
    local top = {}
    for id, it in pairs(st.items) do
        local v = it.profitU > 0 and it.profit or it.net
        if v > 0 then top[#top + 1] = { id = id, v = v, it = it } end
    end
    table.sort(top, function(a, b) return a.v > b.v end)
    for i = 1, math.min(6, #top) do
        local e = top[i]
        local name = UI.ItemNameQuality(e.id)
        local hrs = M.Median(e.it.hours)
        line("  " .. name, ("%s  |cff" .. MUTED_HEX .. "%d sold%s|r"):format(Signed(e.v), e.it.soldN, hrs and (", ~" .. Hours(hrs)) or ""))
    end
    if #top == 0 then line(Muted("Post something on the auction house to start the ledger.")) end

    head("Settings")
    line("Style", M.STYLE[set.style].label .. Muted("  - Steady ranks by a cautious estimate; Bold by the average"))
    line("Listing length", set.dur .. "h" .. Muted("  - the auction length you post at"))
    line("Ledger started", date("%d %b %Y", M.Book().firstT))
    return rows
end

-------------------------------------------------------------------------------
--  Make: fill in the Professions window (recipe picked, Crafts box set) and
--  plan what the bags are short of. Made by an alt: plan it for that alt.
-------------------------------------------------------------------------------
-- Plan n of an item from the recipe on record (read from a profession window once).
local function PlanFromIndex(id, n, who)
    local R = JQ.Requests
    local plan = R and (R.PlanConfirm or R.PlanFor)
    local rec = JaseQoLDB.recipeIndex and JaseQoLDB.recipeIndex[id]
    local name = UI.ItemNameQuality(id) or "it"
    if not (plan and type(rec) == "table" and type(rec.r) == "table" and next(rec.r)) then
        JQ.Print(("No recipe on record for %s: open the profession that makes it once, so JaseTools reads it."):format(name))
        return false
    end
    local per = math.max(1, rec.n or 1)
    local crafts = math.max(1, math.ceil(n / per))
    local list = {}
    for rid, q in pairs(rec.r) do list[#list + 1] = { id = rid, per = q } end
    table.sort(list, function(a, b) return a.id < b.id end)
    plan((crafts > 1 and (crafts .. "x ") or "") .. name, list, crafts, name, { id = id, n = crafts * per }, who)
    return true
end

-- The Professions window is open with the recipe: fill it in. -> true when done
local function Prefill(id, n)
    local PV = JQ.ProfView
    if not (PV and PV.Prefill and PV.Active and PV.Active()) then return false end
    local name, crafts, can = PV.Prefill(id, n, true)
    if not name then return false end
    local s = crafts == 1 and "" or "s"
    if can >= crafts then
        JQ.Print(("%s: %d craft%s in the Crafts box, materials in your bags. Press Make."):format(name, crafts, s))
    else
        JQ.Print(("%s: %d craft%s in the Crafts box. Your bags have the materials for %d: the rest go on a plan."):format(name, crafts, s, can))
    end
    return true
end

function MarketMake(btn)
    local id = btn.id
    if not id then return end
    if InCombatLockdown() then JQ.Print("Not in combat: try again when the fight is over.") return end
    local n, altN, maker = btn.n, btn.altN, btn.maker
    if n then
        if Prefill(id, n) then return end
        -- open the profession that makes it, then fill it in once it's up
        local R = JQ.Requests
        if R and R.MakePrepare then R.MakePrepare(id) end
        local tries = 0
        local function wait()
            tries = tries + 1
            if Prefill(id, n) then return end
            if tries < 10 then C_Timer.After(0.25, wait) return end
            -- no JaseTools Professions window to fill (Classic view, or it's off): plan it
            PlanFromIndex(id, n)
        end
        C_Timer.After(0.25, wait)
    elseif altN then
        PlanFromIndex(id, altN, maker)
    else
        JQ.Print(("%s is stocked: you and your alts hold or have up enough for a listing period."):format(UI.ItemNameQuality(id) or "It"))
    end
end

-------------------------------------------------------------------------------
--  Sorting: click a heading to sort by it, again to reverse, a third time for
--  the view's own order (the ranking). Kept per view.
-------------------------------------------------------------------------------
-- (small: a heading with its arrow must still fit its column)

local function SortKey(d, col)
    if col == "name" then return (d.name or ""):lower() end
    if col == "who" then
        local k = d.whoKey
        return type(k) == "string" and k:lower() or k
    end
    return d.keys and d.keys[col]
end

local function SortRows(items, view)
    local s = db.sort and db.sort[view]
    if not s or #items < 2 or items[1].text then return end
    for i, d in ipairs(items) do d._i = i end
    table.sort(items, function(a, b)
        local x, y = SortKey(a, s.col), SortKey(b, s.col)
        if x == nil and y == nil then return a._i < b._i end
        if x == nil then return false end   -- blanks last either way
        if y == nil then return true end
        if type(x) ~= type(y) then x, y = tostring(x), tostring(y) end
        if x ~= y then
            if s.desc then return x > y end
            return x < y
        end
        return a._i < b._i
    end)
end

local function HeadLabel(text, view, col)
    local s = db.sort and db.sort[view]
    -- (capitals, and amber with an arrow when the list is sorted by it: as UI.SortHeading draws one)
    text = text:upper()
    if text == "" or not (s and s.col == col) then return text end
    return ("|cff%s%s %s|r"):format(UI.AccentHex(), text, s.desc and "v" or "^")
end

-------------------------------------------------------------------------------
--  Window
-------------------------------------------------------------------------------
-- Lays a row's columns out from the right. In a narrow window the item name
-- gives up room first, so the columns never run into each other.
local function Layout(row, view)
    local spec = COLS[view]
    local x = -8
    if view == "make" or view == "test" then
        row.make:Show()
        row.make:ClearAllPoints()
        row.make:SetPoint("RIGHT", x, 0)
        x = x - 72
    else
        row.make:Hide()
    end
    for i = 1, #row.c do
        local c = row.c[i]
        local idx = #spec - i + 1
        local col = spec[idx]
        if idx >= 1 and col then
            c:ClearAllPoints()
            c:SetPoint("RIGHT", x, 0)
            c:SetWidth(col[2])
            c:Show()
            c.slot = idx
            -- (the figure that matters is a size up; the heading row is left alone)
            if not row.isHead then
                local size = idx == spec.main and 13 or 11
                if c.size ~= size then c.size = size; UI.SetFont(c, size) end
            end
            x = x - col[2] - 6
        else
            c:Hide()
            c.slot = nil
        end
    end
    local w = row:GetWidth() or 0
    local whoLeft = spec.nameW or 250
    if w > 0 then whoLeft = math.max(150, math.min(whoLeft, w + x - 70)) end
    row.name:SetWidth(whoLeft - 40)
    row.who:ClearAllPoints()
    row.who:SetPoint("RIGHT", x, 0)
    row.who:SetPoint("LEFT", row, "LEFT", whoLeft, 0)
    -- (no room at all: better no text than text over the next column)
    row.who:SetShown(w <= 0 or w + x - whoLeft >= 24)
    return x
end

-- A material's price history, as tooltip lines.
local function TrendLines(id, t)
    local function L2(l, v) GameTooltip:AddDoubleLine(l, v, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
    L2("Lowest in the last full scan", t.now and (Money(t.now) .. " each") or "-")
    if t.lowball then
        L2("Judged at", Money(t.fair) .. " each")
        GameTooltip:AddLine("The lowest listing is far under the last days' prices: a lowball, not the market. The hint, your stock's value and the sell price use the last days' middle. Buy the lowball if you want it.", UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3], true)
    end
    if t.med7 then L2("Middle of the last 7 days", Money(t.med7) .. " each") end
    if t.med30 then L2("Middle of the last 30 days", Money(t.med30) .. " each") end
    if t.lo30 then L2("30-day low / high", Money(t.lo30) .. " / " .. Money(t.hi30)) end
    if t.weekPct then L2("Trend (last 2 weeks)", PctSigned(t.weekPct) .. " a week") end
    if t.supplyNow or t.supply30 then
        L2("Listed now / usual", (t.supplyNow and tostring(t.supplyNow) or "?") .. " / " .. (t.supply30 and tostring(math.floor(t.supply30 + 0.5)) or "?"))
    end
    local seen = M.DemandText and M.DemandText(id)
    L2(t.sellScans and "Selling (measured)" or "Leaving the auction house", seen or "no counts kept yet")
    if t.sellScans then
        L2("Measured over", ("%d scans, %d hours"):format(t.sellScans, math.floor(t.sellHours + 0.5)))
        if (t.sellDay or 0) > 0 then
            L2("Sold for sure", (t.sellLow or 0) >= 0.5 and ("at least %d a day"):format(math.floor(t.sellLow + 0.5)) or "can't tell from expiries yet")
        end
    end
    L2("Price history", ("%d days%s"):format(t.days or 0, (t.from and t.from ~= "") and (" (" .. t.from .. ")") or ""))
end

local function RowEnter(self)
    local d = self.data
    if not d then return end
    if d.text then
        -- a line of Today: the item, then the working behind the advice
        if not d.tipID then
            -- (a line with words of its own to say: d.tip)
            if d.tip then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(d.tipTitle or "", UI.INK[1], UI.INK[2], UI.INK[3])
                GameTooltip:AddLine(d.tip, UI.INK[1], UI.INK[2], UI.INK[3], true)
                GameTooltip:Show()
            end
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(d.tipID)
        if d.ev and not d.ev.noPrice and M.Explain then
            GameTooltip:AddLine(" ")
            for _, l in ipairs(M.Explain(d.ev)) do
                if l[2] then GameTooltip:AddDoubleLine(l[1], l[2], UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3])
                else GameTooltip:AddLine(l[1], UI.INK[1], UI.INK[2], UI.INK[3], true) end
            end
        elseif d.trendID and M.MatTrend then
            GameTooltip:AddLine(" ")
            TrendLines(d.trendID, M.MatTrend(d.trendID))
            local tr = M.MatTrend(d.trendID)
            GameTooltip:AddLine(tr.sellScans
                and "Measured: what left the auction house between your scans a few hours apart, with listings that may have simply run out allowed for. Scan two or three times a day to keep it sharp."
                or "\"Leaving the auction house\" is the listed count falling from one day to the next: sales, but also listings running out, so it is not a sales figure. Scan two or three times a day and JaseTools measures real sales instead.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        end
        GameTooltip:Show()
        return
    end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if d.id then GameTooltip:SetItemByID(d.id) else GameTooltip:SetText(d.name or "?", UI.INK[1], UI.INK[2], UI.INK[3]) end
    local ev = d.ev
    if not ev and d.id and (d.item or d.L) then
        local ok, e = pcall(M.Evaluate, d.id)
        if ok then ev = e end
    end
    if d.mat then
        local r, t = d.mat, d.mat.trend
        local function L2(l, v) GameTooltip:AddDoubleLine(l, v, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
        GameTooltip:AddLine(" ")
        TrendLines(d.id, t)
        if r.held > 0 then L2("You and your alts hold", ("%d (%d on this character)"):format(r.held, r.mine)) end
        GameTooltip:AddLine(" ")
        local tips = {
            [6] = "Above its usual price and no longer climbing: a good time to sell what you don't need.",
            [5] = "Above its usual price and still climbing: selling now is fine; waiting may get a little more.",
            [4] = "Falling but not yet cheap: sell what you don't need before it drops further.",
            [3] = "Close to its usual price.",
            [2] = "Cheap and recovering: holding should pay; a good time to buy what you'll need.",
            [1] = "Below its usual price: hold, and buy what you'll need while it's cheap.",
            [0] = "Already well below its usual price and still dropping: selling now locks in a low price. If you can wait, hold until it turns, or buy what you'll need once it stops falling.",
            [-1] = "Not enough price history yet: run a full scan on a few more days.",
        }
        GameTooltip:AddLine(tips[t.hintKey] or "", UI.INK[1], UI.INK[2], UI.INK[3], true)
        -- sell raw, or craft it first
        local conv, rawNet = M.Conversions(d.id)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Sell raw or craft first (each unit, after the auction house cut)", UI.Accent())
        L2("Sold as it is", rawNet and Money(rawNet) or "no price")
        for i, c in ipairs(conv) do
            if i > 5 then GameTooltip:AddLine(("  and %d more"):format(#conv - 5), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3]) break end
            local who = c.known and (c.makers and c.makers[1] and AltName(c.makers[1]) or "known")
                or (c.trainer and "not learned (trainer)" or "not learned (recipe)")
            local better = rawNet and c.perUnit > rawNet
            GameTooltip:AddDoubleLine(("%s  |cff" .. MUTED_HEX .. "%s, %s|r"):format(M.MatName(c.out), c.prof, who),
                (better and Green or Red)(Money(math.max(0, c.perUnit))) .. (c.perUnit < 0 and Red(" (loss)") or ""),
                unpack(c.known and UI.INK or UI.MUTED))
        end
        if #conv == 0 then GameTooltip:AddLine("No priced recipe makes an item from it.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true) end
        if r.best and r.held > 0 and r.gain and r.gain > 0 then
            GameTooltip:AddLine(("Crafting all %d into %s: about %s more in total than selling raw, if it sells (%s up now)."):format(
                r.held, M.MatName(r.best.out), Money(r.gain * r.held), r.best.listed and tostring(r.best.listed) or "?"), UI.GOOD_RGB[1], UI.GOOD_RGB[2], UI.GOOD_RGB[3], true)
        end
        if M.Kept then
            GameTooltip:AddLine(M.Kept(d.id) and "Kept off sell plans. Right-click to allow it again." or "Right-click to keep it off sell plans.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        end
        GameTooltip:AddLine("Craft prices: what it's made into at today's lowest price, other materials bought today. Deposits and how fast it sells aren't counted. A guide from past prices, not a forecast.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
    elseif d.sell then
        if M.MatTrend then
            GameTooltip:AddLine(" ")
            TrendLines(d.id, M.MatTrend(d.id))
        end
        GameTooltip:AddLine("Posts at the lowest price in your last full scan, matched: never under it. Single items are rounded up to whole silver.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
    elseif d.L then
        local L = d.L
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Posted", ("%d x %s each for %dh by %s"):format(L.q or 0, Money(L.u), L.dur or 48, L.who or "?"), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3])
        if L.mkt then GameTooltip:AddDoubleLine("Lowest on the auction house then", Money(L.mkt) .. " each", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
        if L.dep then GameTooltip:AddDoubleLine("Deposit", Money(L.dep) .. " total", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
        if L.cost then GameTooltip:AddDoubleLine("Cost to make then", Money(L.cost) .. " each", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
        if L.pP then GameTooltip:AddDoubleLine("Forecast", ("%s chance, ~%s"):format(Pct(L.pP), Hours(L.pH)), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
        if (L.rev or 0) > 0 then GameTooltip:AddDoubleLine("Taken", Money(L.rev) .. " total", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
    elseif ev and not ev.noPrice then
        GameTooltip:AddLine(" ")
        for _, l in ipairs(M.Explain(ev)) do
            if l[2] then GameTooltip:AddDoubleLine(l[1], l[2], UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.INK[1], UI.INK[2], UI.INK[3])
            else GameTooltip:AddLine(l[1], UI.INK[1], UI.INK[2], UI.INK[3], true) end
        end
        if d.make then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(("Make %d: opens the profession with this recipe picked and the Crafts box filled in. Materials your bags are short of are planned (your alts send them, the rest is a buy list)."):format(d.make), UI.GOOD_RGB[1], UI.GOOD_RGB[2], UI.GOOD_RGB[3], true)
        elseif d.makeAlt then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(("Plan %d: plans the materials for %s, who makes it (your other alts send theirs)."):format(d.makeAlt,
                d.maker and AltName(d.maker) or "the alt"), UI.GOOD_RGB[1], UI.GOOD_RGB[2], UI.GOOD_RGB[3], true)
        end
    elseif ev and ev.noPrice then
        GameTooltip:AddLine("No auction price yet: run a full scan at the auction house.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
    end
    GameTooltip:Show()
end

local TEXT_BTN_W = 170
local function CreateRow(L)
    local row = CreateFrame("Button", nil, L)
    UI.Hover(row)
    row.stripe = UI.Fill(row, UI.RGB(UI.INK, 0.03))
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("LEFT", 6, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.name = UI.Text(row, 12)
    row.name:SetPoint("LEFT", 32, 0)
    row.name:SetWidth(210)
    -- (the words beside the name are secondary: the figures carry the weight)
    row.who = UI.Text(row, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    row.c = {}
    for i = 1, 7 do row.c[i] = UI.Text(row, 11, UI.INK[1], UI.INK[2], UI.INK[3], "RIGHT") end
    row.make = UI.Button(row, "Make", 64, 20)
    row.make:SetScript("OnClick", function(self)
        -- (a line's own button runs straight from the click: posting needs the real click)
        if self.action then self.action() else JQ.Try("market: make", MarketMake, self) end
    end)
    -- the button says what it does (and, greyed out, its label says why not)
    row.make:SetScript("OnEnter", function(self)
        local d = row.data
        if d and d.text then
            if not d.btnTip then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(d.btn or "", UI.INK[1], UI.INK[2], UI.INK[3])
            GameTooltip:AddLine(d.btnTip, UI.INK[1], UI.INK[2], UI.INK[3], true)
            GameTooltip:Show()
        else
            RowEnter(row)
        end
    end)
    row.make:SetScript("OnLeave", UI.HideTip)
    row.text = UI.Text(row, 12)
    row.text:SetPoint("LEFT", 10, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row.right = UI.Text(row, 12, UI.INK[1], UI.INK[2], UI.INK[3], "LEFT")
    row.right:SetWordWrap(false)
    row.right:SetPoint("LEFT", 260, 0)
    row.right:SetPoint("RIGHT", -10, 0)
    -- (a heading line that opens a page says so at its right-hand end)
    row.more = UI.Text(row, 10, UI.DIM[1], UI.DIM[2], UI.DIM[3], "RIGHT")
    row.more:SetPoint("RIGHT", -10, 0)
    row.more:SetText("OPEN >")
    row.more:Hide()
    row:SetScript("OnEnter", RowEnter)
    row:SetScript("OnLeave", UI.HideTip)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", function(self, mouse)
        local d = self.data
        if d and d.head and d.action then
            JQ.Try("heading: open", d.action)
            return
        end
        if mouse == "RightButton" and d and d.mat and M.ToggleKept and JQ.IsEnabled("sellPlan") then
            M.ToggleKept(d.id)
            M.Changed()
            return
        end
        UI.ItemClick(self, mouse)
    end)
    return row
end

local function UpdateRow(row, d, i)
    row.data = d
    row.itemID = d.id
    row.stripe:SetShown(i % 2 == 0)
    local view = db and db.view     -- (nil when the row is drawn for another page: lines only)
    row:EnableMouse(not d.space)
    row.more:Hide()
    if row.rule then
        -- headings carry the strong line, the lines under them a faint one, gaps none
        row.rule:SetShown(not d.space)
        if d.text and d.head then row.rule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
        elseif d.text then row.rule:SetColorTexture(UI.RGB(UI.RULE, 0.35))
        else row.rule:SetColorTexture(UI.RGB(UI.RULE, 0.7)) end
    end
    if d.text then
        UI.SetFont(row.text, d.head and 14 or 12)
        row.text:SetJustifyH(d.center and "CENTER" or "LEFT")
        row.icon:Hide(); row.name:Hide(); row.who:Hide(); row.make:Hide()
        for _, c in ipairs(row.c) do c:Hide() end
        row.text:Show(); row.right:Show()
        row.text:SetText(d.text)
        row.right:SetText(d.right or "")
        row.stripe:SetShown(false)
        row.itemID = d.tipID
        -- (Today's lines are longer on the left, and a button takes room on the right;
        -- in a narrow window the right-hand text moves in rather than being cut short)
        local rightX = (d.tipID or d.head) and 430 or 260
        local w = row:GetWidth() or 0
        if rightX == 430 and w > 0 and w < 900 then rightX = math.max(300, 430 - (900 - w)) end
        -- (every line's button is one width, so the right-hand column lines up)
        local bw = d.btn and TEXT_BTN_W or 0
        local edge = d.btn and -(bw + 16) or -10
        local openable = d.head and d.action and not d.btn
        if openable then row.more:Show(); edge = -70 end
        local textX = 10
        if d.tipID and not d.head then
            row.icon:ClearAllPoints()
            row.icon:SetPoint("LEFT", 24, 0)
            row.icon:SetTexture(UI.ItemIcon(d.tipID))
            row.icon:Show()
            textX = 42
        end
        row.right:ClearAllPoints()
        row.right:SetPoint("LEFT", rightX, 0)
        row.right:SetPoint("RIGHT", edge, 0)
        row.text:ClearAllPoints()
        row.text:SetPoint("LEFT", textX, 0)
        if d.right and d.right ~= "" then
            -- (the label always stops short of the value: cut short, never run over it)
            row.text:SetPoint("RIGHT", row, "LEFT", rightX - 12, 0)
        else
            row.text:SetPoint("RIGHT", edge, 0)
        end
        if d.btn then
            row.make:ClearAllPoints()
            row.make:SetPoint("RIGHT", -8, 0)
            row.make:SetWidth(bw)
            row.make.text:SetText(d.btn)
            row.make.action = d.action
            row.make:SetEnabledLook(d.btnOn and true or false)
            row.make:Show()
        end
        return
    end
    row.text:Hide(); row.right:Hide()
    row.make.action = nil
    row.make:SetWidth(64)
    row.icon:Show(); row.name:Show(); row.who:Show()
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", 6, 0)
    row.icon:SetTexture(d.id and UI.ItemIcon(d.id) or 134400)
    row.name:SetText(d.name or "?")
    row.name:SetTextColor(UI.QualityColor(d.q))
    Layout(row, view)
    row.who:SetText(d.who or "")
    for _, c in ipairs(row.c) do
        if c.slot then c:SetText((d.cols and d.cols[c.slot]) or "") end
    end
    if view == "make" or view == "test" then
        row.make.id = d.id
        row.make.n = d.make
        row.make.altN = d.makeAlt
        row.make.maker = d.maker
        if d.make then
            row.make.text:SetText("Make " .. d.make)
            row.make:SetEnabledLook(true)
        elseif d.makeAlt then
            row.make.text:SetText("Plan " .. d.makeAlt)
            row.make:SetEnabledLook(true)
        else
            row.make.text:SetText("Stocked")
            row.make:SetEnabledLook(false)
        end
    end
end

-- The view buttons and the search box share the top row with Style and
-- Listing: in a narrow window the buttons and the box shrink to fit.
local function TopBar()
    if not win then return end
    local w = win:GetWidth() or 0
    if w <= 0 then return end
    local n = #win.viewBtns
    local right = 10 + 96 + 6 + 120 + 10          -- Listing and Style, and a gap before them
    -- (longer names get a little more; the gap before the records is kept)
    local extra = 0
    for _, b in ipairs(win.viewBtns) do extra = extra + (b.wide or 0) + (b.gap or 0) end
    local room = w - 10 - right - (n - 1) * 4 - extra - 10 - 70
    local bw = math.max(40, math.min(54, math.floor(room / n)))
    for _, b in ipairs(win.viewBtns) do b:SetWidth(bw + (b.wide or 0)) end
    local used = 10 + n * bw + (n - 1) * 4 + extra + 10
    win.search:SetWidth(math.max(50, math.min(160, w - right - used)))
end

-- The heading row: lined up with the list's rows (which give way to the
-- scroll bar when there is one), its labels and which of them can be clicked.
local function Headings()
    if not (win and win.head) then return end
    local view = db.view
    local spec = COLS[view]
    local pad = win.list.bar:IsShown() and 10 or 0
    win.head:ClearAllPoints()
    win.head:SetPoint("BOTTOMLEFT", win.panel, "TOPLEFT", 4, 2)
    win.head:SetPoint("BOTTOMRIGHT", win.panel, "TOPRIGHT", -4 - pad, 2)
    win.headName:SetText(TEXT_VIEW[view] and "" or HeadLabel("Item", view, "name"))
    win.head.who:SetText(HeadLabel(spec.who or "", view, "who"))
    Layout(win.head, view)
    win.head.make:Hide()
    for _, c in ipairs(win.head.c) do
        c:SetText(c.slot and spec[c.slot] and HeadLabel(spec[c.slot][1], view, c.slot) or "")
        -- (a heading with its sort arrow that is a touch too wide takes the gap
        -- to its left rather than being cut short)
        if c.slot and spec[c.slot] and c.GetUnboundedStringWidth then
            local need = (c:GetUnboundedStringWidth() or 0) + 1
            if need > spec[c.slot][2] then c:SetWidth(math.min(need, spec[c.slot][2] + 6)) end
        end
    end
    win.head:SetShown(not TEXT_VIEW[view])
    if win.headRule then win.headRule:SetShown(not TEXT_VIEW[view]) end
    for _, b in ipairs(win.headBtns) do
        b:SetShown(not TEXT_VIEW[view] and b.fs:IsShown() and (b.fs:GetText() or "") ~= "" and (b.col ~= "c" or b.fs.slot ~= nil))
    end
end

function Refresh()
    if not (win and win:IsShown()) then return end
    local view = db.view
    for _, b in ipairs(win.viewBtns) do b:SetOn(b.key == view) end
    local set = M.Settings()
    win.styleBtn.text:SetText("Style: " .. M.STYLE[set.style].label)
    win.durBtn.text:SetText("Listing: " .. set.dur .. "h")
    TopBar()
    -- (the lists of lines have nothing to search)
    win.search:SetShown(not TEXT_VIEW[view])

    -- the sell plan's buttons (Mats and Sell views)
    local selling = (view == "mats" or view == "sell") and M.PlanSales ~= nil and JQ.IsEnabled("sellPlan")
    win.planBtn:SetShown(selling)
    win.postBtn:SetShown(selling)
    win.hint:SetShown(not selling and view ~= "summary")
    -- (short: at the narrowest window it shares the line with the status)
    local planOff = (view == "mats" or view == "sell") and M.PlanSales ~= nil and not JQ.IsEnabled("sellPlan")
    win.hint:SetText((planOff and Amber("Sell plan is switched off: switch it on in Settings (/jq) to plan and post from here."))
        or (view == "today" and "Hover a line or a button for details.")
        or ((view == "make" or view == "test") and "Hover a row or a heading for details.  * = this character")
        or "Hover a row or a heading for details.")
    if selling then
        local fresh = M.ScanFresh()
        win.planBtn.text:SetText(not fresh and "Plan sales: full scan first" or (M.SellPlan() and "Plan sales again" or "Plan sales"))
        win.planBtn:SetEnabledLook(fresh)
        local label, on = PostNextState()
        win.postBtn.text:SetText(label)
        win.postBtn:SetEnabledLook(on)
    end
    win.status:ClearAllPoints()
    win.status:SetPoint("BOTTOMLEFT", 14, 10)
    win.status:SetPoint("RIGHT", selling and win.planBtn or win.hint, "LEFT", -10, 0)

    local items
    local ok, err = pcall(function()
        if view == "make" or view == "test" or view == "stop" then
            local rec = M.Recommend()
            if view == "make" then items = EvRows(rec.make, false)
            elseif view == "test" then items = EvRows(rec.test, true)
            else items = StopRows(rec.stop) end
        elseif view == "items" then items = ItemRows()
        elseif view == "log" then items = LogRows()
        elseif view == "mats" then items = MatRows()
        elseif view == "sell" then items = SellViewRows()
        elseif view == "today" then items = TodayRows()
        else items = SummaryRows() end
    end)
    if ok and not TEXT_VIEW[view] then SortRows(items, view) end
    if not ok then
        JQ.Error("market window", err)
        items = { { text = Red("Something went wrong building this view (logged: /jq errors).") } }
    end
    if #items == 0 then
        local empty = {
            make = "Nothing proven yet. Items move here once they've sold " .. 3 .. " times: try some from Test.",
            test = "Nothing to test. A test is only suggested once the scans have seen the item on 4 days and seen some leave the auction house: open your professions (so JaseTools knows your recipes) and keep scanning.",
            stop = "Nothing to stop: everything you've posted is paying its way.",
            items = "Nothing posted yet. Post on the auction house and it's recorded here.",
            log = "No posts yet.",
            sell = (M.ScanFresh and not M.ScanFresh()) and "Run a full scan first: the sell plan is judged on today's prices."
                or "Nothing to sell: no material you hold has a sell hint today. (Materials shows every material and its hint.)",
            mats = "No crafting materials held (as far as JaseTools has seen). Type two letters or more in Search to look up any material.",
        }
        items = { { text = Muted(empty[view] or "") } }
    end
    win.list:SetItems(items, true)
    Headings()
    local st = M.Stats()
    -- the figures across the top: the ledger's totals (a missing one is left off)
    do
        local t = type(st) == "table" and st.totals or nil
        local figs = {}
        local function fig(v, label, money)
            if type(v) == "number" then figs[#figs + 1] = { money and Money(v) or tostring(v), label } end
        end
        if type(t) == "table" then
            fig(t.day, "today, after the cut", true)
            fig(t.week, "last 7 days", true)
            fig(t.month, "last 30 days", true)
            fig(t.liveUnits, "units up now")
            fig(t.liveValue, "up now, at your prices", true)
        end
        win.figList = figs
        win.figures:Set(figs)
    end
    if view == "sell" and M.SellPlan then
        local total, n = 0, 0
        for _, d in ipairs(items) do
            if d.keys and d.keys[5] and d.whoKey ~= 1 then total, n = total + d.keys[5], n + 1 end
        end
        if M.SellPlan() then
            win.status:SetText(NextText() or ("Sell plan: nothing ready yet (%d to come, about %s after the cut)"):format(n, Money(total)))
        elseif not JQ.IsEnabled("sellPlan") then
            win.status:SetText(("%d material(s) to sell, about %s after the cut"):format(n, Money(total)))
        else
            win.status:SetText(("Plan sales would take %d material(s): about %s after the cut"):format(n, Money(total)))
        end
    else
        win.status:SetText(("After the cut: 7 days %s  |  30 days %s  |  %d up now"):format(Money(st.totals.week), Money(st.totals.month), st.totals.liveUnits))
    end
end

local function Build()
    JaseQoLDB.marketView = JaseQoLDB.marketView or {}
    db = JaseQoLDB.marketView
    db.view = "today"   -- each time you log in it opens on the day's plan
    win = JQ.Hub.Page("market", "JaseQoLMarket", "Market")

    win.viewBtns = {}
    local prev
    for _, v in ipairs(VIEWS) do
        local b = UI.Button(win, v.label, 54, 22)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 4 + (v.gap or 0), 0) else b:SetPoint("TOPLEFT", 10, -32) end
        b.wide, b.gap = v.wide or 0, v.gap or 0
        -- (a little more room for the label when the window is narrow)
        b.text:ClearAllPoints()
        b.text:SetPoint("LEFT", 2, 0); b.text:SetPoint("RIGHT", -2, 0)
        b.key = v.key
        b:SetScript("OnClick", function(self) db.view = self.key; win.list.offset = 0; Refresh() end)
        win.viewBtns[#win.viewBtns + 1] = b
        prev = b
    end
    win.search = UI.SearchBox(win, "Search", function() Refresh() end)
    win.search:SetPoint("LEFT", prev, "RIGHT", 10, 0)
    win.search:SetWidth(120)

    win.durBtn = UI.Button(win, "", 96, 22)
    win.durBtn:SetPoint("TOPRIGHT", -10, -32)
    win.durBtn:SetScript("OnClick", function()
        -- (the game's own three lengths, whatever they are here)
        local s = M.Settings()
        local hours = M.DurHours and M.DurHours() or { 12, 24, 48 }
        local at = 0
        for i, h in ipairs(hours) do if h == s.dur then at = i end end
        s.dur = hours[at % #hours + 1]
        -- (chosen by hand: Post and Post next use it for the rest of the session)
        if M.SetDurByHand then M.SetDurByHand() end
        Refresh()
    end)
    win.durBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Listing length", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("The auction length you usually post at. Chances to sell, deposits and how many to make are worked out for it.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:AddLine("Post and Post next pick the shortest length that covers how long an item usually takes you to sell (the button says which); click here and they use this length for the rest of the session.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end)
    win.durBtn:SetScript("OnLeave", UI.HideTip)
    win.styleBtn = UI.Button(win, "", 120, 22)
    win.styleBtn:SetPoint("RIGHT", win.durBtn, "LEFT", -6, 0)
    win.styleBtn:SetScript("OnClick", function()
        local s = M.Settings()
        s.style = (s.style == "steady" and "balanced") or (s.style == "balanced" and "bold") or "steady"
        Refresh()
    end)
    win.styleBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Style", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Steady: ranks by a cautious estimate of gold a day, and marks down items whose price jumps about or whose supply has piled up. Best for reliable income.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:AddLine("Balanced: halfway.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:AddLine("Bold: ranks by the average estimate and ignores market risk.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end)
    win.styleBtn:SetScript("OnLeave", UI.HideTip)

    -- the ledger's figures, large, under the top row (as many as there is room for)
    win.figures = UI.Figures(win, 12, -62, 5, 190)

    local panel = UI.Panel(win)
    panel:SetPoint("TOPLEFT", 10, -84 - UI.FIGURES_H - 8)
    panel:SetPoint("BOTTOMRIGHT", -10, 30)
    win.panel = panel
    -- (the line under the column headings is the strong one)
    win.headRule = panel:CreateTexture(nil, "ARTWORK")
    win.headRule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
    win.headRule:SetPoint("TOPLEFT"); win.headRule:SetPoint("TOPRIGHT")
    win.headRule:SetHeight(1)

    -- column headings (a row built like the list's, without the stripe)
    win.head = CreateRow(win)
    win.head.isHead = true
    win.head:SetHeight(18)
    win.head:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", 4, 2)
    win.head:SetPoint("BOTTOMRIGHT", panel, "TOPRIGHT", -14, 2)
    win.head:EnableMouse(false)
    win.head.icon:Hide()
    win.head.stripe:Hide()
    win.head.text:Hide(); win.head.right:Hide()
    win.headName = win.head.name
    for _, fs in ipairs({ win.head.name, win.head.who, unpack(win.head.c) }) do fs:SetTextColor(UI.MUTED[1], UI.MUTED[2], UI.MUTED[3]) end
    -- every heading sorts, and says what its column means
    win.headBtns = {}
    local function HeadClick(self)
        local view = db.view
        local col = self.col == "c" and self.fs.slot or self.col
        if TEXT_VIEW[view] or not col then return end
        db.sort = db.sort or {}
        local s = db.sort[view]
        if s and s.col == col then
            if s.desc == s.first then s.desc = not s.desc else db.sort[view] = nil end
        else
            -- numbers and dates: biggest / newest first; words: A-Z
            local words = col == "name" or (col == "who" and (view == "make" or view == "test" or view == "stop" or view == "log"))
            db.sort[view] = { col = col, desc = not words, first = not words }
        end
        win.list.offset = 0
        Refresh()
    end
    local function HeadEnter(self)
        local view = db.view
        local spec = COLS[view] or {}
        local col = self.col == "c" and self.fs.slot or self.col
        local label = (col == "name" and "Item") or (col == "who" and spec.who) or (type(col) == "number" and spec[col] and spec[col][1]) or ""
        local tip = (col == "name" and NAME_TIP) or (col == "who" and spec.whoTip) or (type(col) == "number" and spec[col] and spec[col][3]) or nil
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(label, UI.INK[1], UI.INK[2], UI.INK[3])
        if tip then GameTooltip:AddLine(tip, UI.INK[1], UI.INK[2], UI.INK[3], true) end
        GameTooltip:AddLine("Click to sort by it, again to reverse, a third time for the usual order.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end
    local heads = { { win.head.name, "name" }, { win.head.who, "who" } }
    for _, c in ipairs(win.head.c) do heads[#heads + 1] = { c, "c" } end
    for _, h in ipairs(heads) do
        local b = CreateFrame("Button", nil, win.head)
        b.fs, b.col = h[1], h[2]
        b:SetPoint("TOPLEFT", h[1], "TOPLEFT", -2, 3)
        b:SetPoint("BOTTOMRIGHT", h[1], "BOTTOMRIGHT", 2, -3)
        UI.Hover(b)
        b:SetScript("OnClick", HeadClick)
        b:SetScript("OnEnter", HeadEnter)
        b:SetScript("OnLeave", UI.HideTip)
        win.headBtns[#win.headBtns + 1] = b
    end

    win.list = UI.List(panel, ROW_H, CreateRow, UpdateRow)
    win.list:SetPoint("TOPLEFT", 4, -4)
    win.list:SetPoint("BOTTOMRIGHT", -4, 4)
    -- (resized: the headings follow the rows)
    win.list:HookScript("OnSizeChanged", function() if win:IsShown() then Headings() end end)

    win.status = UI.Text(win, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    win.status:SetPoint("BOTTOMLEFT", 14, 10)
    win.hint = UI.Text(win, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "RIGHT")
    win.hint:SetPoint("BOTTOMRIGHT", -24, 10)
    win.hint:SetText("Hover a row for the working.  * = this character")

    win.postBtn = UI.Button(win, "Post next", 220, 20)
    win.postBtn:SetPoint("BOTTOMRIGHT", -24, 6)
    win.postBtn:SetScript("OnClick", function() if M.PostNext then M.PostNext() end end)
    win.postBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Post next", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine(POST_NEXT_TIP, UI.INK[1], UI.INK[2], UI.INK[3], true)
        local nx = NextText()
        if nx then GameTooltip:AddLine(nx, UI.GOOD_RGB[1], UI.GOOD_RGB[2], UI.GOOD_RGB[3], true) end
        -- the listing length it will use, and the deposit for it
        local n2 = M.SellNext and M.SellNext()
        if n2 and n2.hours and M.DepositFor then
            local ok, dep, from = pcall(M.DepositFor, n2.id, n2.hours)
            if ok and type(dep) == "number" then
                GameTooltip:AddLine(("Posts for %dh (%s). Deposit about %s%s."):format(n2.hours,
                    n2.advised and "the shortest length that covers how long yours take to sell" or "your Listing length",
                    Money(dep * (n2.qty or 1)), from == "guess" and " (estimated)" or ""), UI.INK[1], UI.INK[2], UI.INK[3], true)
            end
        end
        local fresh, age = M.ScanFresh()
        if age then
            GameTooltip:AddLine(("Your last full scan was %s ago%s."):format(M.Hours(age / 3600), fresh and "" or ": too old to post on, scan again"),
                unpack(fresh and { UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true } or { UI.BAD_RGB[1], UI.BAD_RGB[2], UI.BAD_RGB[3], true }))
        end
        GameTooltip:Show()
    end)
    win.postBtn:SetScript("OnLeave", UI.HideTip)
    win.planBtn = UI.Button(win, "Plan sales", 180, 20)
    win.planBtn:SetPoint("RIGHT", win.postBtn, "LEFT", -6, 0)
    win.planBtn:SetScript("OnClick", function() if M.PlanSales then M.PlanSales() end end)
    win.planBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Plan sales", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Takes every material you and your alts hold whose hint says sell (sell: high, turning / falling: sell soon) and plans getting it to this character: your bank and mail, and a job for each alt. Then Post next posts it.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        local fresh, age = M.ScanFresh()
        GameTooltip:AddLine(fresh and ("Full scan %s ago: fresh."):format(M.Hours(age / 3600))
            or "Needs a full scan (Auctionator) from the last 3 hours, so the hints are on today's prices.", unpack(fresh and { UI.GOOD_RGB[1], UI.GOOD_RGB[2], UI.GOOD_RGB[3], true } or { UI.BAD_RGB[1], UI.BAD_RGB[2], UI.BAD_RGB[3], true }))
        GameTooltip:AddLine("Left out: what earns 10% more crafted, and materials you right-clicked to keep.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    win.planBtn:SetScript("OnLeave", UI.HideTip)

    -- Things that change what the window should say while it is open: bags (a
    -- craft, mail taken, a bank run), and a scan starting, finishing or going
    -- stale. Bags: a second after the last change. Scans: looked at every 2 s.
    local watch = CreateFrame("Frame", nil, win)
    pcall(watch.RegisterEvent, watch, "BAG_UPDATE_DELAYED")
    local bagQueued = false
    watch:SetScript("OnEvent", function()
        if bagQueued or not win:IsShown() then return end
        bagQueued = true
        C_Timer.After(1.5, function()
            bagQueued = false
            if not win:IsShown() then return end
            -- (the advisor's lists count what you hold, so they are worked out again;
            -- the other views only need redrawing)
            local v = db.view
            if v == "today" or v == "make" or v == "test" then M.Changed() else Refresh() end
        end)
    end)
    local function ScanKey()
        local fresh = M.ScanFresh and M.ScanFresh() or false
        return tostring(M.ScanStamp and M.ScanStamp() or 0) .. ":" .. tostring(fresh) .. ":" .. tostring(M.ScanState and M.ScanState() or "")
    end
    local since, lastScan = 0, ScanKey()
    watch:SetScript("OnUpdate", function(_, elapsed)
        since = since + elapsed
        if since < 2 then return end
        since = 0
        local k = ScanKey()
        if k ~= lastScan then
            lastScan = k
            M.Changed()
        end
    end)

    win:SetScript("OnShow", Refresh)
    win:HookScript("OnSizeChanged", function()
        TopBar()
        -- (wider or narrower: more or fewer figures fit)
        if win.figList then win.figures:Set(win.figList) end
    end)
    M.OnChange(Refresh)
    JQ.Hub.Attach(win, "market")
end

JQ.Hub.Register({
    key = "market", label = "Market", group = "Gold",
    enabled = function() return JQ.IsEnabled(KEY) end,
    frame = function() return win end,
    open = function()
        if not JQ.IsEnabled(KEY) then return end
        if not win then Build() end
        return win
    end,
})

-- /jmarket: the day's plan (or closes the window when it's open);
-- /jmarket make, sell, ...: that view.
local function Toggle(msg)
    if not JQ.IsEnabled(KEY) then
        if JQ.OffMessage then JQ.OffMessage(KEY) else JQ.Print("The Sales ledger is switched off. Turn it on in Settings (/jq).") end
        return
    end
    msg = strtrim(msg or ""):lower()
    msg = VIEW_ALIAS[msg] or msg
    if win and win:IsShown() and msg == "" then win:Hide() return end
    if msg == "" and db then db.view = "today" end
    JQ.Hub.Show("market")
    for _, v in ipairs(VIEWS) do
        if db and msg == v.key then db.view = v.key; Refresh() end
    end
end
JQ.ToggleMarket = Toggle
JQ.Slash = JQ.Slash or {}
JQ.Slash["/jmarket"] = "Market (add a view name: today, make, materials, sell...)"

-- Open the Market page on one of its views ("make", "materials", ...), from another page.
function M.OpenView(view)
    if not JQ.IsEnabled(KEY) or not (JQ.Hub and JQ.Hub.Show) then return end
    JQ.Hub.Show("market")
    view = view and (VIEW_ALIAS[view] or view)
    if db and view and COLS[view] then
        db.view = view
        if win and win.list then win.list.offset = 0 end
        Refresh()
    end
end

-- For the Today page (Home.lua), which is drawn with the same lines:
-- the row a line is drawn in, and the pieces of Market > Today it shows.
--   M.TextRow.Create(list) -> row; M.TextRow.Update(row, d, i) with d = { text,
--   right, head, center, tipID (an item), ev, trendID, tip / tipTitle (words
--   for a tooltip), btn, btnOn, btnTip, btnW, action }
M.TextRow = { Create = function(L) return CreateRow(L) end, Update = function(row, d, i) return UpdateRow(row, d, i) end, HEIGHT = ROW_H }
M.ScanLine = ScanLine               -- (T = M.Today()) -> how fresh the prices are, one coloured line
M.PostButton = PostButton           -- (id, n, bags, atAH, posting) -> label, can be pressed, tooltip
M.PostNextState = PostNextState     -- () -> label, can be pressed, listings ready
M.NextText = NextText               -- () -> what the next click of Post next posts, or nil
M.POST_NEXT_TIP = POST_NEXT_TIP
M.ShoppingList = ShoppingList       -- (items = { {id, n} }, list name)
M.ItemLabel = ItemLabel             -- (id, n) -> "3 Name" in the item's colour
M.MakeItem = function(t) JQ.Try("market: make", MarketMake, t) end   -- t = { id, n | altN, maker }

local function Init()
    SLASH_JASEQOLMARKET1 = "/jmarket"
    SLASH_JASEQOLMARKET2 = "/jsales"
    SlashCmdList.JASEQOLMARKET = Toggle
end
local prevLoad = JQ.byKey[KEY].onLoad
JQ.byKey[KEY].onLoad = function(enabled)
    if prevLoad then prevLoad(enabled) end
    Init()
end
local prevDisable = JQ.byKey[KEY].onDisable
JQ.byKey[KEY].onDisable = function()
    if prevDisable then prevDisable() end
    if win then win:Hide() end
end

-- for tests
JQ._MarketView = { Refresh = Refresh, SummaryRows = SummaryRows, LogRows = LogRows, ItemRows = ItemRows, Window = function() return win end }
