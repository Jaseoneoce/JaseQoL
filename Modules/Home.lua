-------------------------------------------------------------------------------
--  JaseTools: the Today page ("what do I do now on this character")
--
--  One list to work down, drawn with the same lines as Market > Today (the
--  row comes from MarketView.lua: M.TextRow), from what the other modules
--  already know. Only sections that have something, in this order:
--
--    Prices            how fresh the last full scan is (Market)
--    job / plan        this character's job for an alt's plan, your own
--                      plan's next step (the Plans page: JQ.Requests.HomeRows)
--    Post, Relist      Post next, finished goods to post, what ran out (Market)
--    Make              today's crafts this character makes (Market)
--    Buy, Sell materials, Flip    one line each (Market)
--    Other characters  who to log in next (Plans page, and crafts an alt makes)
--    crates, quest items          (Plans page)
--    gear, hand-ins    (JQ.Wishlist.HomeRows, JQ.HandIns.HomeRows)
--    Errors            only when some are logged
--
--  The other modules hand their sections over through providers, each called
--  as Provider(head, line):
--    head(title, note, where)       where (optional) = "here" | "others" |
--                                   "extras": where on the page it belongs.
--                                   Without it a title that names other
--                                   characters goes with them, one that names
--                                   crates or quest items goes after, and the
--                                   rest is work for this character.
--    line(left, right, tipItemID, button)
--                                   button = nil or { label, on = bool,
--                                   why = "reason when off", click = fn }
--  Every provider is optional and guarded: with the Market or the Plans page
--  switched off its sections just aren't there.
--
--  Nothing here runs while the page is hidden: it redraws when shown, when
--  the Market or alt data changes, and a moment after the bags change.
-------------------------------------------------------------------------------
local _, JQ = ...
local UI = JQ.UI
local KEY = "home"

JQ.AddModule({
    key = KEY,
    label = "Today page",
    description = "One page that says what to do now on this character: jobs, posting, crafting, buying, selling (/jt).",
    default = true,
})

local M = JQ.Market
local TOP = 3                   -- rows a section shows before "N more in Market"
local page, list
local Refresh

local GOOD, BAD, WARN = UI.GOOD or "9fd08a", UI.BAD or "ff8a65", UI.WARN or "ffb040"
local function Colour(hex, s) if UI.Color then return UI.Color(hex, s) end return "|cff" .. hex .. s .. "|r" end
local function Muted(s) return Colour(UI.MUTED_HEX or "9a9484", s) end
local function Money(c) return (UI.Money and UI.Money(c)) or (M and M.Money and M.Money(c)) or tostring(c) end
local function AltName(n) return JQ.Alts and JQ.Alts.Display and JQ.Alts.Display(n) or n end
local function MyName()
    local n = (JQ.Alts and JQ.Alts.MyName and JQ.Alts.MyName()) or (UnitName and UnitName("player")) or "this character"
    return AltName(n)
end
local function s(n) return n == 1 and "" or "s" end

-- Is the Market side there and switched on?
local function MarketOn()
    return M ~= nil and M.On ~= nil and M.On() and M.Today ~= nil and M.TextRow ~= nil
end

-- What a provider hands over: { {title, note, where, lines = { {left, right, tip, button} } } }
local function Collect(what, provider)
    local out = {}
    if type(provider) ~= "function" then return out end
    local cur
    local function head(title, note, where)
        cur = { title = tostring(title or ""), note = note, where = where, lines = {} }
        out[#out + 1] = cur
    end
    local function line(left, right, tip, button)
        if not cur then head("") end
        cur.lines[#cur.lines + 1] = { left = tostring(left or ""), right = right, tip = tip, button = type(button) == "table" and button or nil }
    end
    local ok, err = pcall(provider, head, line)
    if not ok then
        JQ.Error("today page: " .. what, err)
        return {}
    end
    return out
end

-- Where a section of the Plans page's belongs: "here", "others" or "extras".
local function Where(sec)
    if sec.where == "here" or sec.where == "others" or sec.where == "extras" then return sec.where end
    local t = sec.title:lower()
    if t:find("other character", 1, true) or t:find("log in", 1, true) then return "others" end
    if t:find("crate", 1, true) or t:find("quest", 1, true) then return "extras" end
    return "here"
end

-- The page's lines, and how many things there are to do here / elsewhere.
local function Rows()
    local rows = {}
    local here, others, extras = 0, 0, 0
    local stats = {}
    local function head(text, note, open)
        -- (a gap above every section but the first)
        if #rows > 0 then rows[#rows + 1] = { text = " ", space = true } end
        rows[#rows + 1] = { text = ("|cff%s%s|r"):format(UI.AccentHex and UI.AccentHex() or "ffb000", tostring(text):upper()),
                            right = note and Muted(note) or nil, head = true, title = text,
                            action = open }   -- (the whole heading line opens the page)
    end
    -- o = { id, ev, trend, btn, on, action, tip, w, plain (a tooltip of words), plainTitle }
    local function line(l, r, o)
        o = o or {}
        rows[#rows + 1] = { text = "  " .. l, right = r, tipID = o.id, ev = o.ev, trendID = o.trend,
                            btn = o.btn, action = o.action, btnOn = o.on ~= false, btnTip = o.tip, btnW = o.w,
                            tip = o.plain, tipTitle = o.plainTitle }
    end
    -- a provider's sections, as they are
    local function put(secs, open)
        local n = 0
        for _, sec in ipairs(secs) do
            if #sec.lines > 0 then
                head(sec.title, sec.note, open)
                for _, l in ipairs(sec.lines) do
                    local b = l.button
                    local label = b and tostring(b.label or "") or nil
                    local on = b and b.on ~= false and type(b.click) == "function"
                    line(l.left, l.right, {
                        id = l.tip, btn = label, on = on, w = label and math.max(96, 18 + 7 * #label) or nil,
                        action = b and type(b.click) == "function" and function() JQ.Try("today page: button", b.click) end or nil,
                        tip = b and ((not on and b.why) or b.tip) or nil })
                    n = n + 1
                end
            end
        end
        return n
    end
    local function openPage(key)
        return function() if JQ.Hub and JQ.Hub.Show then JQ.Hub.Show(key) end end
    end
    local function openView(view)
        return function() if M and M.OpenView then M.OpenView(view) end end
    end

    local market = MarketOn()
    local T
    if market then
        local ok, t = pcall(M.Today)
        if ok and type(t) == "table" then T = t else market = false; if not ok then JQ.Error("today page: market", t) end end
    end

    -- the Plans page's sections, sorted into their places
    local R = JQ.Requests
    local plans = { here = {}, others = {}, extras = {} }
    for _, sec in ipairs(Collect("plans", R and R.HomeRows)) do
        local w = Where(sec)
        plans[w][#plans[w] + 1] = sec
    end
    local toPlans = (JQ.Hub and JQ.Hub.byKey and JQ.Hub.byKey.requests) and openPage("requests") or nil

    -- 1. PRICES
    if market then
        head("Prices", nil, openView("today"))
        line(M.ScanLine and M.ScanLine(T) or "", nil, {
            plainTitle = "Full scan",
            plain = "At the auction house, open Auctionator and press its Full Scan button. JaseTools reads the prices when it finishes. Sell, flip and post advice need a full scan from the last 3 hours; two or three a day let it measure real sales." })
    end

    -- 2. JOB, and your plan's next step
    here = here + put(plans.here, toPlans)

    if market then
        local atAH = M.AHOpen and M.AHOpen() or false
        local posting = M.SellPending and M.SellPending() or false
        local plan = M.SellPlan and M.SellPlan() or nil
        local me = M.Me and M.Me() or nil

        -- 3. POST: the sell plan's Post next, finished goods you hold, then what ran out
        if plan or #T.post > 0 then
            if #T.post > 0 then stats.post = T.gold.post end
            head("Post", #T.post > 0 and ("about %s total after the cut"):format(Money(T.gold.post)) or nil, openView(plan and "sell" or "today"))
            if plan then
                local label, on = M.PostNextState()
                line(M.NextText() or Muted("Sell plan: nothing ready to post yet (the rest comes by bank run or mail)."), nil,
                    { btn = label, on = on, w = 220, action = function() M.PostNext() end, tip = M.POST_NEXT_TIP })
                here = here + 1
            end
            for i, e in ipairs(T.post) do
                if i > TOP then
                    line(Muted(("%d more in Market"):format(#T.post - TOP)), nil, { btn = "Open", w = 64, action = openView("today") })
                    break
                end
                local n = math.min(e.n, math.max(e.bags, 0))
                local label, on, tip = M.PostButton(e.id, n, e.bags, atAH, posting)
                local where = e.bags > 0 and (e.bags .. " in your bags") or "not in this character's bags"
                line(M.ItemLabel(e.id, e.n) .. Muted("  " .. where),
                    ("post at %s each  %s"):format(Money(e.price), Muted("= " .. Money(e.value) .. " total after the cut")),
                    { id = e.id, ev = e.ev, btn = label, on = on, w = 160, tip = tip,
                      action = function() if M.PostCraft then M.PostCraft(e.id, e.price, n) end end })
                here = here + 1
            end
        end
        if #(T.relist or {}) > 0 then
            head("Relist", "ran out and came back", openView("today"))
            for i, e in ipairs(T.relist) do
                if i > TOP then
                    line(Muted(("%d more in Market"):format(#T.relist - TOP)), nil, { btn = "Open", w = 64, action = openView("today") })
                    break
                end
                local n = math.min(e.n, math.max(e.bags, 0))
                local label, on, tip = M.PostButton(e.id, n, e.bags, atAH, posting)
                if e.bags < 1 then label = "In the mail" end
                if not e.price then label, on = "No price", false end
                local where = e.bags > 0 and (e.bags .. " in your bags")
                    or ((e.mail and e.mail[1]) and (e.mail[1] == me and "in your mail" or ("in the mail on " .. AltName(e.mail[1]))) or "in the mail")
                line(M.ItemLabel(e.id, e.n) .. Muted("  " .. where),
                    e.price and ("post at %s each  %s"):format(Money(e.price), Muted("= " .. Money(e.value) .. " total after the cut"))
                        or Muted("not in the last full scan"),
                    { id = e.id, ev = e.ev, btn = label, on = on, w = 160, tip = tip,
                      action = function() if M.PostCraft and e.price then M.PostCraft(e.id, e.price, n) end end })
                here = here + 1
            end
        end

        -- 4. MAKE: what this character makes today
        local mine, theirs = {}, {}
        for _, m in ipairs(T.make) do
            if m.mine then
                mine[#mine + 1] = m
            elseif m.maker then
                theirs[m.maker] = (theirs[m.maker] or 0) + 1
            end
        end
        if #mine > 0 then
            local day = 0
            for _, m in ipairs(mine) do day = day + (m.gpd or 0) end
            stats.make = day
            head("Make", "today's crafts on this character", openView("make"))
            for i, m in ipairs(mine) do
                if i > TOP then
                    line(Muted(("%d more in Market"):format(#mine - TOP)), nil, { btn = "Open", w = 64, action = openView("today") })
                    break
                end
                local tag = M.ConfidenceTag and (M.ConfidenceTag(m.id, m.ev) .. "  ") or ""
                line(M.ItemLabel(m.id, m.n),
                    tag .. ("%s%s a day  %s"):format(m.test and "up to " or "", Money(m.gpd), Muted(Money(math.max(0, m.profitU or 0)) .. " profit each")),
                    { id = m.id, ev = m.ev, btn = "Make " .. m.n,
                      action = function() if M.MakeItem then M.MakeItem({ id = m.id, n = m.n }) end end,
                      tip = "Opens the profession with this recipe picked and the Crafts box filled in. Materials your bags are short of go on a plan." })
                here = here + 1
            end
        end

        -- 5. BUY
        if #T.buy > 0 then
            if T.gold.buy > 0 then stats.buy = T.gold.buy end
            head("Buy", nil, openView("today"))
            line(("Buy materials: %d kind%s%s"):format(#T.buy, s(#T.buy),
                    T.gold.buy > 0 and (", about %s total for today's crafts"):format(Money(T.gold.buy)) or ", cheap now: worth stocking up"), nil,
                { btn = "Shopping list", w = 110, action = function() M.ShoppingList(T.buy, "JaseTools: today") end,
                  tip = "Makes the Auctionator shopping list \"JaseTools: today\" with every material and how many of each." })
            here = here + 1
        end

        -- 6. SELL MATERIALS (with no sell plan yet: a plan in progress is under Post)
        if not plan then
            if T.fresh and #T.sell > 0 then
                local can = M.PlanSales ~= nil and JQ.IsEnabled("sellPlan")
                head("Sell materials", nil, openView("sell"))
                line(("Sell materials: %d kind%s, about %s total after the cut"):format(#T.sell, s(#T.sell), Money(T.gold.sell)), nil,
                    { btn = "Plan sales", w = 110, on = can, action = function() if M.PlanSales then M.PlanSales() end end,
                      tip = can and "Asks first, saying what it will sell and for how much. Then your bank run and what each alt sends are on the Plans page."
                          or "Sell plan is switched off: switch it on in Settings (/jq)." })
                here = here + 1
            elseif not T.fresh and (T.sellMaybe or 0) > 0 then
                head("Sell materials", nil, openView("sell"))
                line(Colour(WARN, ("%d material%s may be worth selling."):format(T.sellMaybe, s(T.sellMaybe))) .. Muted("  Run a full scan to confirm."))
            end
        end

        -- 7. FLIP
        if #T.flip > 0 then
            local budget = T.flipBudget
            head("Flip", budget and ("budget %dg"):format(math.floor(budget / 10000 + 0.5)) or nil, openView("today"))
            line(("Flip: %d item%s, outlay %s, expect about %s back after the cut"):format(#T.flip, s(#T.flip), Money(T.flipOutlay or 0), Money(T.flipBack or 0)), nil,
                { btn = "Shopping list", w = 110, action = function() M.ShoppingList(T.flip, "JaseTools: flips") end,
                  tip = "Makes the Auctionator shopping list \"JaseTools: flips\" with these items and how many of each. Only the cheapest listings are that cheap: buy those." })
            here = here + 1
        end

        -- 8. OTHER CHARACTERS: the Plans page's, and crafts an alt makes
        others = others + put(plans.others, toPlans)
        local names = {}
        for who in pairs(theirs) do names[#names + 1] = who end
        table.sort(names)
        if #names > 0 then
            if others == 0 then head("Other characters", "log in next") end
            for _, who in ipairs(names) do
                line(("%s: makes %d kind%s"):format(AltName(who), theirs[who], s(theirs[who])), nil,
                    { btn = "Open", w = 64, action = openView("make"), tip = "Opens Market > Make: what each character makes, and Plan to get the materials to them." })
                others = others + 1
            end
        end
    else
        others = others + put(plans.others, toPlans)
    end

    -- 9. CRATES AND QUEST ITEMS
    extras = extras + put(plans.extras, toPlans)

    -- 10. GEAR, HAND-INS
    local W, H = JQ.Wishlist, JQ.HandIns
    extras = extras + put(Collect("wishlist", W and W.HomeRows), (JQ.Hub and JQ.Hub.byKey and JQ.Hub.byKey.wishlist) and openPage("wishlist") or nil)
    extras = extras + put(Collect("hand-ins", H and H.HomeRows))

    -- nothing at all: say what would fill the page
    if here + others + extras == 0 then
        rows[#rows + 1] = { text = " " }
        rows[#rows + 1] = { center = true, empty = true,
            text = Muted("Nothing to do right now. This page fills from a full scan at the auction house, a plan on the Plans page, and each alt logged in once.") }
    end

    -- 11. ERRORS
    local errs = JaseQoLDB and type(JaseQoLDB.errors) == "table" and #JaseQoLDB.errors or 0
    if errs > 0 then
        head("Errors")
        line(Colour(BAD, ("%d error%s logged."):format(errs, s(errs))) .. Muted("  Nothing is broken for good: the log says what went wrong."), nil,
            { btn = "Open", w = 64, action = openPage("errors"), tip = "Opens the Errors page." })
    end
    -- how many lines each section has, beside its heading
    local cur, n
    local function count()
        if cur and n > 1 then cur.text = cur.text .. Muted("   " .. n) end
    end
    for _, r in ipairs(rows) do
        if r.head then count(); cur, n = r, 0
        elseif cur and not r.space and not r.empty then n = n + 1 end
    end
    count()
    -- the figures across the top of the page
    local figures = { { tostring(here), "to do here" }, { tostring(others), "on other characters" } }
    if stats.post then figures[#figures + 1] = { Money(stats.post), "to post, after the cut" } end
    if stats.make then figures[#figures + 1] = { Money(stats.make), "a day from today's crafts" } end
    if stats.buy then figures[#figures + 1] = { Money(stats.buy), "of materials to buy" } end
    return rows, here, others, extras, figures
end

local function Summary(here, others, extras)
    local parts = {}
    if here > 0 then parts[#parts + 1] = ("%d thing%s to do here"):format(here, s(here)) end
    if others > 0 then parts[#parts + 1] = ("%d on other characters"):format(others) end
    if #parts == 0 then
        return extras > 0 and "Nothing pressing on this character." or "Nothing to do right now."
    end
    return table.concat(parts, ", ") .. "."
end

function Refresh()
    if not (page and page:IsShown()) then return end
    local ok, rows, here, others, extras, figures = pcall(Rows)
    if not ok then
        JQ.Error("today page", rows)
        rows, here, others, extras, figures = { { text = Colour(BAD, "Something went wrong building this page (logged: /jq errors).") } }, 0, 0, 0, nil
    end
    page.title:SetText("Today on " .. MyName())
    page.sum:SetText(Summary(here, others, extras))
    -- (as many figures as the window has room for)
    page.figures:Set(figures)
    list:SetItems(rows, true)
end

local function Build()
    page = JQ.Hub.Page("home", "JaseQoLHome", "Today on " .. MyName())
    page.sum = UI.Text(page, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    page.sum:SetPoint("TOPLEFT", 12, -30)
    -- the day's figures, large, across the top
    page.figures = UI.Figures(page, 12, -54, 5)

    local panel = UI.Panel(page)
    panel:SetPoint("TOPLEFT", 10, -104)
    panel:SetPoint("BOTTOMRIGHT", -10, 10)
    list = UI.List(panel, M.TextRow.HEIGHT, M.TextRow.Create, M.TextRow.Update)
    list:SetPoint("TOPLEFT", 4, -4)
    list:SetPoint("BOTTOMRIGHT", -4, 4)

    -- bags (a craft, mail taken, a post): a moment after the last change, and
    -- only while the page is up. Scans and errors: looked at every few seconds.
    local watch = CreateFrame("Frame", nil, page)
    local queued = false
    watch:SetScript("OnEvent", function()
        if queued or not page:IsShown() then return end
        queued = true
        C_Timer.After(1.5, function()
            queued = false
            Refresh()
        end)
    end)
    local function Key()
        local k = tostring(JaseQoLDB and type(JaseQoLDB.errors) == "table" and #JaseQoLDB.errors or 0)
        if MarketOn() and M.ScanFresh then
            k = k .. ":" .. tostring(M.ScanStamp and M.ScanStamp() or 0) .. ":" .. tostring((M.ScanFresh())) .. ":" .. tostring(M.ScanState and M.ScanState() or "")
                .. ":" .. tostring(M.AHOpen and M.AHOpen() or false)
        end
        return k
    end
    local since, last = 0, ""
    watch:SetScript("OnUpdate", function(_, elapsed)
        since = since + (elapsed or 0)
        if since < 3 then return end
        since = 0
        local k = Key()
        if k ~= last then
            last = k
            Refresh()
        end
    end)
    page:SetScript("OnShow", function()
        pcall(watch.RegisterEvent, watch, "BAG_UPDATE_DELAYED")
        last = Key()
        Refresh()
    end)
    page:SetScript("OnHide", function()
        pcall(watch.UnregisterEvent, watch, "BAG_UPDATE_DELAYED")
    end)
    JQ.Hub.Attach(page, "home")
end

-- (hidden: Refresh does nothing)
if M and M.OnChange then M.OnChange(function() Refresh() end) end
-- (alt data changes with every mail event at a mailbox: one redraw for the lot)
local altQueued = false
if JQ.Alts and JQ.Alts.OnChange then
    JQ.Alts.OnChange(function()
        if altQueued or not (page and page:IsShown()) then return end
        altQueued = true
        C_Timer.After(0.5, function()
            altQueued = false
            Refresh()
        end)
    end)
end

if JQ.Hub and JQ.Hub.Register and M and M.TextRow then
    JQ.Hub.Register({
        key = "home", label = "Today",
        enabled = function() return JQ.IsEnabled(KEY) end,
        frame = function() return page end,
        open = function()
            if not JQ.IsEnabled(KEY) then return end
            if not page then Build() end
            return page
        end,
    })
end

local spec = JQ.byKey[KEY]
if spec then
    spec.onDisable = function() if page then page:Hide() end end
end

JQ.Home = { Refresh = function() Refresh() end }
-- for tests
JQ._Home = { Rows = Rows, Summary = Summary, Refresh = function() Refresh() end, Window = function() return page end }
