-------------------------------------------------------------------------------
--  JaseTools: Request mats from alts
--
--  1. Profession window (the game's own; Enchanting's craft window too): a
--     side panel shows the selected recipe's reagents for N crafts: how many
--     you need, have (bags + bank + incoming mail) and your alts hold.
--     "Request" asks your alts for the shortfall, for this character.
--  2. Plan: who sends what. Fewest logins first (alts that cover the most of
--     what's still needed), then alts parked in a town with a bank, then items
--     already in bags (no bank trip). Alts of the other faction can't mail you.
--  3. Plans page (JaseTools window): your requests, the plan as an action list
--     ("Log in on Herbie S. - Ironforge / Bank: take ... / Mailbox: send to
--     ..."), and on a supplying alt its job with two buttons:
--       Take from bank  - moves exactly what's needed from the bank to bags
--       Send            - mails exactly that to the requester (12 per mail)
--     It opens by itself when that alt opens a bank or mailbox.
--  Keep amounts: right-click a requested item to leave at least N on each alt.
--
--  JaseQoLDB.altRequest = { requests = {[realm] = {[recipient] =
--      {items = {[itemID] = {need = n, sent = n}}, recipes = {...},
--       done = {[alt] = {[itemID] = n}}, own = {[itemID] = {n = n, base = n}},
--       make = {[itemID] = {n = n, base = n}}}}},
--    keep = {[itemID] = n}, win = {...},
--    auto = { bank = bool, send = bool, mail = bool } (the plan popout's "auto" ticks) }
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "altRequest"

JQ.AddModule({
    key = KEY,
    label = "Request mats from alts",
    description = "Plans a recipe's missing materials from your alts, with one-click bank and mail steps. Needs Alt tracking.",
    longDescription = "In your profession window, plan a recipe's missing materials from your alts. JaseTools plans who sends what (fewest logins, alts parked in bank towns, bags before bank) and gives each alt a job with Take from bank and Send buttons. Plans page in the JaseTools window. Needs Alt tracking.",
    default = true,
})
local SUB_KEY = "planSubMats"
JQ.AddModule({
    key = SUB_KEY,
    label = "Plans make sub-materials",
    description = "Plans make missing materials you can craft (bars from ore) instead of buying them. Needs Request mats from alts.",
    longDescription = "When nobody has enough of a material you can make yourself (bars from ore, heavy leather from light), the plan adds a make step for it from its own materials. Switch off to put those materials on the shopping list instead. Right-click a material in the Professions window to always buy just that one. Needs Request mats from alts.",
    default = true,
})
local CHEAP_KEY = "planMakeCheaper"
JQ.AddModule({
    key = CHEAP_KEY,
    label = "Make sub-materials only when cheaper",
    description = "Only make a sub-material when that is cheaper than buying it. Needs Plans make sub-materials.",
    longDescription = "A plan makes a sub-material (heavy leather from light, bars from ore) only when buying its materials costs less than buying it made, by the last auction scan. Without prices it still makes it. Off: it's always made, however far down (medium leather from light leather from scraps). Needs Plans make sub-materials.",
    default = true,
})
local CONFIRM_KEY = "planConfirm"
JQ.AddModule({
    key = CONFIRM_KEY,
    label = "Confirm plans first",
    description = "Shows a summary and asks before a plan is made. Needs Request mats from alts.",
    longDescription = "Before a plan is made, a box sums it up - the bank run, what alts send, what's made and what's bought, with its gold - and asks to go ahead. Needs Request mats from alts.",
    default = true,
})
local QUEST_KEY = "questPlan"
JQ.AddModule({
    key = QUEST_KEY,
    label = "Plan quest items",
    description = "The Plans page lists items your quests need, each with a Plan button. Needs Request mats from alts.",
    longDescription = "The Plans page lists the items your quests still need (20 Thorium Bar, 10 Rugged Leather...) with a Plan button: the bank run, your alts, what to make and the shopping list, as for a recipe. Quest-only and bind on pickup items are left out. Needs Request mats from alts.",
    default = true,
})

local UI = JQ.UI
local Alts, db
local C = C_Container
local MAX_ATTACH = ATTACHMENTS_MAX_SEND or 12
local mailOpen = false

-------------------------------------------------------------------------------
--  Counts
-------------------------------------------------------------------------------
local function NumSlots(bag) return (C and C.GetContainerNumSlots and C.GetContainerNumSlots(bag)) or 0 end
local function Info(bag, slot) return C and C.GetContainerItemInfo and C.GetContainerItemInfo(bag, slot) end

-- Live unbound counts in some containers.
local function Live(bagIDs)
    local t = {}
    for _, bag in ipairs(bagIDs) do
        for slot = 1, NumSlots(bag) do
            local i = Info(bag, slot)
            if i and i.itemID and not i.isBound then t[i.itemID] = (t[i.itemID] or 0) + (i.stackCount or 1) end
        end
    end
    return t
end

local function Keep(id) return (db.keep and db.keep[id]) or 0 end

-- What a character's own quests need (they keep it: never asked for, never
-- mailed). Live on this character, as last recorded on the others.
local function QuestKeep(alt, id)
    if alt == (Alts and Alts.MyName()) and JQ.QuestReserve then
        local ok, t = pcall(JQ.QuestReserve)
        return ok and t and t[id] or 0
    end
    local d = alt and Alts and Alts.RealmTable()[alt]
    return d and d.quests and d.quests[id] or 0
end

-- Record this character's quest needs, for plans made on the others.
local function RecordQuests()
    local me = Alts and Alts.MyName()
    local d = me and Alts.RealmTable()[me]
    if not (d and JQ.QuestReserve) then return end
    local ok, t = pcall(JQ.QuestReserve)
    if ok and t then d.quests = next(t) and t or nil end
end

-- May a plan make this item from its own materials? (Off for all with the
-- switch; off for one item when it's on the always-shopping list, db.buyOnly.)
local function MakeAllowed(id)
    if not JQ.IsEnabled(SUB_KEY) then return false end
    return not (db and db.buyOnly and db.buyOnly[id])
end

local function ToggleBuyOnly(id)
    if not (db and id) then return end
    db.buyOnly = db.buyOnly or {}
    db.buyOnly[id] = (not db.buyOnly[id]) or nil
    local name = UI.ItemNameQuality(id)
    JQ.Print(db.buyOnly[id] and ("Plans will buy %s, never make it. Right-click it again to undo."):format(name)
        or ("Plans may make %s again when nobody has enough."):format(name))
end

-- bags / bank / mailbox counts for a character: bags (and an open bank) live
-- for me, the rest as last recorded.
local function Holdings(alt)
    local d = Alts.RealmTable()[alt] or {}
    if alt == Alts.MyName() then
        local bank = Alts.IsBankOpen() and Live(Alts.BankIDs()) or (d.bank or {})
        return Live(Alts.BagIDs()), bank, d.mail or {}
    end
    return d.bags or {}, d.bank or {}, d.mail or {}
end

-- How many of id this alt can give: total minus the keep amount. Bags first,
-- then the mailbox (they're at one to send anyway), then the bank.
-- Returns take, fromBags, fromBank, fromMail.
-- res = {[id] = n} its own plans count on (left with it).
local function Give(bags, bank, id, want, mail, alt, res)
    local b, m, k = bags[id] or 0, (mail and mail[id]) or 0, bank[id] or 0
    local take = math.min(want, math.max(0, b + m + k - Keep(id) - (alt and QuestKeep(alt, id) or 0) - (res and res[id] or 0)))
    local fromBags = math.min(take, b)
    local fromMail = math.min(take - fromBags, m)
    return take, fromBags, take - fromBags - fromMail, fromMail
end

-------------------------------------------------------------------------------
--  Requests
-------------------------------------------------------------------------------
local function RealmRequests()
    local realm = Alts.Realm()
    -- (the realm isn't known in the first seconds of a first login: nothing is kept under "?")
    if realm == "?" then return db.requests[realm] or {} end
    db.requests[realm] = db.requests[realm] or {}
    return db.requests[realm]
end

local function RequestOf(recipient, create)
    local t = RealmRequests()
    if not t[recipient] and create then t[recipient] = { items = {}, recipes = {} } end
    return t[recipient]
end

-- {[id] = still needed} for a recipient
local IsVendor   -- forward (vendor list below): vendor items are never requested
local QueueMini  -- forward (plan popout below): redraw it shortly
local Plan       -- forward (the planner below)
local FinishRequest  -- forward (plan popout below): this character's plan is over
local PlanFor        -- forward (bottom): plan the materials of N crafts
local ItemText       -- forward (Plans page): "15 Thorium Tube", in its colour
local goalListeners = {}   -- fn(label, itemID, n): a plan's craft has been made
local PlanConfirm, CancelPlan, CanUndoCancel, UndoCancel   -- forward (bottom)
local NextMake, StartChain   -- forward (craft order, with the plan popout)
local MakeRecipe             -- forward (how an item is made, below)
local Learn                  -- forward (what can be made or learned, below)

local function Remaining(recipient)
    local r = RequestOf(recipient)
    local out = {}
    for id, e in pairs(r and r.items or {}) do
        local left = (e.need or 0) - (e.sent or 0)
        if left > 0 and not IsVendor(id) then out[id] = left end
    end
    return out
end

local function Tidy(recipient)
    local r = RequestOf(recipient)
    if not r then return end
    for id, e in pairs(r.items) do
        -- done, or something you buy from a vendor (requests made before that rule)
        if (e.need or 0) - (e.sent or 0) <= 0 or IsVendor(id) then r.items[id] = nil end
    end
    if not next(r.items) then
        r.crates = nil
        -- all sent: the request stays, as "collect the mail", until none of
        -- it is left in its owner's mailbox (r.done = what each alt sent)
        -- or while its owner still has a bank run of its own to do (r.own)
        -- or something of its own to make (r.make)
        -- or vendor materials of a plan still to buy (r.vendor)
        if not (r.done and next(r.done)) and not (r.own and next(r.own)) and not (r.make and next(r.make))
            and not (r.vendor and next(r.vendor)) then
            Learn.KeepTrade(recipient, r.trade)
            RealmRequests()[recipient] = nil
        end
    end
end

local function AddRequest(recipient, wants, label)
    local r = RequestOf(recipient, true)
    local bags, bank, mail
    for id, n in pairs(wants) do
        if n > 0 and not IsVendor(id) then
            local e = r.items[id] or { need = 0, sent = 0 }
            e.need = e.need + n
            if not e.base then
                bags, bank, mail = bags or Holdings(recipient)
                if not bank then bags, bank, mail = Holdings(recipient) end
                e.base = (bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0)
            end
            r.items[id] = e
        end
    end
    if label then table.insert(r.recipes, label) end
    Tidy(recipient)
    QueueMini(true)
end

-------------------------------------------------------------------------------
--  Own bank run: what a request needs that its owner already has, but in its
--  own bank or mail rather than its bags. r.own[id] = { n = how many to
--  fetch, base = how many were in bags when it was asked for }.
-------------------------------------------------------------------------------
-- wants = {[id] = total needed}; madeInto = {[id] = the item it's a reagent of}
-- (that part of the run is over once that item has been made).
-- Returns how many items the bank run got.
-- pre = {[id] = n} other plans already count on (from bags first, then bank and
-- mail); label = the plan this is for (o.by[label]), so planning it again can
-- take its part back out.
local function AddOwn(recipient, wants, madeInto, pre, label)
    local bags, bank, mail = Holdings(recipient)
    local r, added = nil, 0
    for id, need in pairs(wants or {}) do
        local b = bags[id] or 0
        local used = (pre and pre[id]) or 0
        local inBags = math.max(0, b - used)
        local all = math.max(0, b + (bank[id] or 0) + (mail[id] or 0) - used)
        local fetch = math.min(need, all) - math.min(need, inBags)
        if fetch > 0 then
            r = r or RequestOf(recipient, true)
            r.own = r.own or {}
            local o = r.own[id]
            if o then
                o.n = (o.n or 0) + fetch
            else
                o = { n = fetch, base = b, of = madeInto and madeInto[id] or nil }
                r.own[id] = o
            end
            if label then
                o.by = o.by or {}
                o.by[label] = (o.by[label] or 0) + fetch
            end
            added = added + fetch
        end
    end
    if added > 0 then QueueMini(true) end
    return added
end

-- What's still to fetch: { {id, bank = n, mail = n}, ... } by name. Bags (and
-- an open bank) are counted live on the owner, as last seen on anyone else.
local function OwnFetch(recipient)
    local out = {}
    local r = recipient and RequestOf(recipient)
    if not (r and r.own) then return out end
    local bags, bank, mail = Holdings(recipient)
    for id, o in pairs(r.own) do
        local left = math.max(0, (o.base or 0) + (o.n or 0) - (bags[id] or 0))
        local fromBank = math.min(left, bank[id] or 0)
        local fromMail = math.min(left - fromBank, mail[id] or 0)
        if fromBank + fromMail > 0 then out[#out + 1] = { id = id, bank = fromBank, mail = fromMail } end
    end
    table.sort(out, function(a, b) return UI.ItemNameQuality(a.id) < UI.ItemNameQuality(b.id) end)
    return out
end

-- To make: what the plan has its owner smelt or craft because nobody has
-- enough of it, from reagents the plan also gathers. r.make[id] = { n = how
-- many to make, base = how many it had (bags + bank + mail) when planned }.
local function AddMake(recipient, makes, label)
    local bags, bank, mail = Holdings(recipient)
    local added = 0
    for id, n in pairs(makes or {}) do
        if n > 0 then
            local r = RequestOf(recipient, true)
            r.make = r.make or {}
            local m = r.make[id]
            if m then
                m.n = (m.n or 0) + n
            else
                m = { n = n, base = (bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0) }
                r.make[id] = m
            end
            if label then
                m.by = m.by or {}
                m.by[label] = (m.by[label] or 0) + n
            end
            added = added + n
        end
    end
    if added > 0 then QueueMini(true) end
    return added
end

-- How many of id a character has for a plan's goal: bags + bank + mail, and on
-- this character the game's own count too (a crafted item that binds when made
-- isn't in Holdings, which counts what can be mailed).
local GetCountFn = (C_Item and C_Item.GetItemCount) or GetItemCount
local function GoalCount(recipient, id)
    local bags, bank, mail = Holdings(recipient)
    local n = (bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0)
    if recipient == Alts.MyName() and GetCountFn then
        local ok, c = pcall(GetCountFn, id, true)
        if ok and type(c) == "number" then n = math.max(n, c + (mail[id] or 0)) end
    end
    return n
end

-- The goal of a plan: the craft it was planned for (15 Thorium Tube), kept in
-- r.make with goal = the plan's label, so the plan stays until it's made.
local function AddGoal(recipient, goal, label)
    if not (goal and goal.id and (goal.n or 0) > 0) then return end
    local r = RequestOf(recipient, true)
    r.make = r.make or {}
    r.make[goal.id] = { n = goal.n, base = GoalCount(recipient, goal.id), goal = label }
    QueueMini(true)
end

-- What's still to make: { {id, n, goal}, ... }: what it's made from first (by
-- name), the plans' goals last. What alts have sent of it doesn't count as made.
local function MakeLeft(recipient)
    local out = {}
    local r = recipient and RequestOf(recipient)
    if not (r and r.make) then return out end
    local bags, bank, mail = Holdings(recipient)
    for id, m in pairs(r.make) do
        local sent = 0
        for _, list in pairs(r.done or {}) do sent = sent + (list[id] or 0) end
        local total = m.goal and GoalCount(recipient, id) or ((bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0))
        local left = (m.base or 0) + (m.n or 0) + sent - total
        if left > 0 then out[#out + 1] = { id = id, n = math.min(left, m.n or left), goal = m.goal, total = m.n } end
    end
    -- what something is made from is made first: a level per item (0 = needs
    -- nothing else on the list, 1 = needs a level-0 one...), then the goals, then by name
    local inList, level = {}, {}
    for _, e in ipairs(out) do inList[e.id] = true end
    local function Level(id, seen)
        if level[id] then return level[id] end
        seen = seen or {}
        if seen[id] then return 0 end
        seen[id] = true
        local rec = Learn.Recipe(id, recipient)
        local lv = 0
        for rid in pairs((rec and rec.r) or {}) do
            if inList[rid] and rid ~= id then lv = math.max(lv, Level(rid, seen) + 1) end
        end
        seen[id] = nil
        level[id] = lv
        return lv
    end
    for _, e in ipairs(out) do
        e.level = Level(e.id)
        -- the first thing on the list it waits for
        local rec = Learn.Recipe(e.id, recipient)
        for rid in pairs((rec and rec.r) or {}) do
            if inList[rid] and rid ~= e.id and (not e.after or Level(rid) > Level(e.after)) then e.after = rid end
        end
    end
    table.sort(out, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        if (a.goal ~= nil) ~= (b.goal ~= nil) then return b.goal ~= nil end
        return UI.ItemNameQuality(a.id) < UI.ItemNameQuality(b.id)
    end)
    return out
end

-- Vendor items what's left to make still needs: { {id, n = to buy, need, have}, ... }
-- by name. Vendor items are never requested from alts or put on the auction
-- list, so this is the only place a plan counts them. (have: bags, bank and mail)
local function VendorLeft(recipient, makes)
    local need = {}
    for _, m in ipairs(makes or MakeLeft(recipient)) do
        local rec = Learn.Recipe(m.id, recipient)
        if rec and rec.r then
            local crafts = math.ceil(m.n / math.max(1, rec.n or 1))
            for rid, q in pairs(rec.r) do
                if (rec.vendor and rec.vendor[rid]) or IsVendor(rid) then need[rid] = (need[rid] or 0) + crafts * q end
            end
        end
    end
    -- and what a plan with no craft of its own (a profession leveled to a skill)
    -- uses straight from a vendor: r.vendor[plan] = { [id] = how many }. Bought
    -- once: it comes off the list when you hold that many.
    local r = RequestOf(recipient)
    local bags, bank, mail = Holdings(recipient)
    if r and r.vendor then
        for label, list in pairs(r.vendor) do
            for id, k in pairs(list) do
                if (bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0) >= k then
                    list[id] = nil
                else
                    need[id] = (need[id] or 0) + k
                end
            end
            if not next(list) then r.vendor[label] = nil end
        end
        if not next(r.vendor) then r.vendor = nil end
    end
    local out = {}
    if not next(need) then return out end
    for id, k in pairs(need) do
        local have = (bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0)
        if have < k then out[#out + 1] = { id = id, n = k - have, need = k, have = have } end
    end
    table.sort(out, function(a, b) return UI.ItemNameQuality(a.id) < UI.ItemNameQuality(b.id) end)
    return out
end

-- Items of id this character's plan still has it make as a goal (nil: none).
local function GoalLeft(id)
    local me = Alts and Alts.MyName()
    for _, m in ipairs(MakeLeft(me)) do
        if m.id == id and m.goal then return m.n, m.goal end
    end
end

-- From a Breakdown's rows: the bank run for everything it counts on from this
-- character's own bank and mail (reagents of what's to be made included), and
-- what's to be made. Returns items in the bank run, items to make.
local function PlanOwn(recipient, rows, pre, label)
    local wants, makes, madeInto = {}, {}, {}
    local makeAt = {}   -- [depth] = the item being made at that depth
    for _, e in ipairs(rows or {}) do
        wants[e.id] = (wants[e.id] or 0) + e.need
        if e.depth > 0 and makeAt[e.depth - 1] then madeInto[e.id] = makeAt[e.depth - 1] end
        makeAt[e.depth] = nil
        if e.kind == "make" and (e.makeQty or 0) > 0 then
            makes[e.id] = (makes[e.id] or 0) + e.makeQty
            makeAt[e.depth] = e.id
        end
    end
    -- what's to be made first: the bank run's reagents refer to it
    local made = AddMake(recipient, makes, label)
    return AddOwn(recipient, wants, madeInto, pre, label), made
end

-- On the owner: drop what has been fetched or made (or is no longer there to
-- fetch). Not while the mail window is open: the inbox may still be loading.
local function TidyOwn()
    local me = db and Alts and Alts.MyName()
    local r = me and RequestOf(me)
    if not (r and (r.own or r.make or next(r.items))) or (MailFrame and MailFrame:IsShown()) then return end
    local changed = false
    local _, short, coming = Plan(me)
    -- a plan from before alts were asked to craft: ask them now, once
    if not r.helped then
        r.helped = true
        for id, n in pairs(short or {}) do
            if Learn.WouldHelp(id, n, me) and Learn.Help(me, id, n, (r.recipes or {})[1]) then changed = true end
        end
        if changed then _, short, coming = Plan(me) end
    end
    -- what no alt had and you've since bought (or farmed): that part is done,
    -- an alt that was to make it needn't
    if coming and next(coming) then
        local all = {}
        for id, n in pairs(short or {}) do all[id] = n end
        for id, c in pairs(coming) do all[id] = (all[id] or 0) + c.n end
        short = all
    end
    if short and next(short) then
        local bags, bank, mail = Holdings(me)
        for id, left in pairs(short) do
            local e = r.items[id]
            local have = (bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0)
            if e and e.base and have - e.base >= left then
                e.need = math.max(e.sent or 0, (e.need or 0) - left)
                e.base = e.base + left
                changed = true
            end
        end
    end
    local made = {}
    if r.make then
        local still = {}
        for _, e in ipairs(MakeLeft(me)) do still[e.id] = true end
        for id, m in pairs(r.make) do
            if not still[id] then
                if m.goal then
                    made[#made + 1] = { id = id, n = m.n, label = m.goal }
                    if r.uses then r.uses[m.goal] = nil end
                end
                r.make[id] = nil
            end
        end
        if not next(r.make) then r.make, changed = nil, true end
    end
    if r.own then
        local still = {}
        for _, e in ipairs(OwnFetch(me)) do still[e.id] = true end
        for id, o in pairs(r.own) do
            -- fetched, gone, or a reagent of something that has since been made
            if not still[id] or (o.of and not (r.make and r.make[o.of])) then r.own[id] = nil end
        end
        if not next(r.own) then r.own, changed = nil, true end
    end
    if changed then Tidy(me) end
    Learn.SweepHelp()
    -- a plan's craft is made: say so, and let the Professions window offer the next step
    for _, g in ipairs(made) do
        JQ.Print(("Made %s: that's %s done."):format(ItemText(g.id, g.n), g.label))
        for _, fn in ipairs(goalListeners) do pcall(fn, g.label, g.id, g.n) end
    end
end

-------------------------------------------------------------------------------
--  Planner
-------------------------------------------------------------------------------
-- steps = { {alt, items = {[id] = {bags = n, bank = n, mail = n}}, bankTown}, ... }, short = {[id] = n},
-- coming = {[id] = { n, who }}: what an alt is to make for it (not in short)
function Plan(recipient)
    -- while the Requests list is being drawn, each character's plan is worked out once
    local memo = Learn and Learn.memo
    if memo then
        local m = memo["plan:" .. recipient]
        if not m then
            memo["plan:" .. recipient] = {}   -- (so the sums below don't land here again)
            Learn.memo = nil
            local ok, steps, short, coming = pcall(Plan, recipient)
            Learn.memo = memo
            if not ok then error(steps, 0) end
            m = { steps, short, coming }
            memo["plan:" .. recipient] = m
        end
        return m[1], m[2], m[3]
    end
    local rem = Remaining(recipient)
    if not next(rem) then return nil end
    local realm = Alts.RealmTable()
    local helping = RequestOf(recipient).helper
    helping = helping and next(helping) and true or false
    local faction = realm[recipient] and realm[recipient].faction
    local cands = {}
    for name, data in pairs(realm) do
        if name ~= recipient and (not faction or not data.faction or data.faction == faction) then
            local bags, bank, mail = Holdings(name)
            cands[#cands + 1] = { name = name, bags = bags, bank = bank, mail = mail, town = Alts.InBankTown(name),
                res = helping and Learn.Uses(name) or nil }
        end
    end
    table.sort(cands, function(a, b) return a.name < b.name end)
    local steps, used = {}, {}
    while next(rem) do
        local best, bestScore
        for _, c in ipairs(cands) do
            if not used[c.name] then
                local cover, fromBags = 0, 0
                for id, want in pairs(rem) do
                    local take, fb, _, fm = Give(c.bags, c.bank, id, want, c.mail, c.name, c.res)
                    cover, fromBags = cover + take, fromBags + fb + fm
                end
                if cover > 0 then
                    -- fewest logins: most units first; bank towns and bag stock break ties
                    local score = cover * (c.town and 1 or 0.6) + fromBags * 0.05
                    if not bestScore or score > bestScore then best, bestScore = c, score end
                end
            end
        end
        if not best then break end
        used[best.name] = true
        local step = { alt = best.name, items = {}, town = best.town, needsBank = false }
        for id, want in pairs(rem) do
            local take, fb, fk, fm = Give(best.bags, best.bank, id, want, best.mail, best.name, best.res)
            if take > 0 then
                step.items[id] = { bags = fb, bank = fk, mail = fm }
                if fk > 0 then step.needsBank = true end
                rem[id] = want - take
                if rem[id] <= 0 then rem[id] = nil end
            end
        end
        steps[#steps + 1] = step
    end
    -- what an alt is still to make for it isn't short
    local coming = {}
    for who, hr in pairs(RealmRequests()) do
        if who ~= recipient and hr.helper and next(hr.helper) then
            local left
            for _, h in pairs(hr.helper) do
                if h.to == recipient and rem[h.id] then
                    if not left then
                        left = {}
                        for _, m in ipairs(MakeLeft(who)) do left[m.id] = m.n end
                    end
                    local n = math.min(rem[h.id], h.n or 0, left[h.id] or 0)
                    if n > 0 then
                        local c = coming[h.id] or { n = 0, who = who }
                        c.n = c.n + n
                        coming[h.id] = c
                        left[h.id] = left[h.id] - n
                        rem[h.id] = rem[h.id] > n and rem[h.id] - n or nil
                    end
                end
            end
        end
    end
    return steps, rem, coming
end

-- This character's jobs: { {to = recipient, items = {[id] = {bags, bank, mail}}, needsBank}, ... }
local function MyJobs()
    local jobs = {}
    local me = Alts.MyName()
    for recipient in pairs(RealmRequests()) do
        if recipient ~= me then
            local steps = Plan(recipient)
            for _, s in ipairs(steps or {}) do
                if s.alt == me then
                    jobs[#jobs + 1] = { to = recipient, items = s.items, needsBank = s.needsBank }
                end
            end
        end
    end
    table.sort(jobs, function(a, b) return a.to < b.to end)
    return jobs
end

-------------------------------------------------------------------------------
--  Bank pull: exactly what the jobs need from the bank, into free bag slots
-------------------------------------------------------------------------------
local Status   -- forward (Plans page status line + chat)

local function FreeBagSlots()
    local out = {}
    for _, bag in ipairs(Alts.BagIDs()) do
        for slot = 1, NumSlots(bag) do
            if not Info(bag, slot) then out[#out + 1] = { bag, slot } end
        end
    end
    return out
end

-- {[id] = how many to take out of the bank}, and whether any of it is for an alt's job
local function BankPulls()
    local want, fromBank = {}, {}
    for _, job in ipairs(MyJobs()) do
        for id, e in pairs(job.items) do
            want[id] = (want[id] or 0) + (e.bags or 0) + (e.bank or 0) + (e.mail or 0)
            fromBank[id] = (fromBank[id] or 0) + (e.bank or 0)
        end
    end
    local inBags = Live(Alts.BagIDs())
    local pulls, forJobs = {}, false
    for id, total in pairs(want) do
        local n = math.min(fromBank[id] or 0, total - (inBags[id] or 0))
        if n > 0 then pulls[id], forJobs = n, true end
    end
    -- this character's own bank run
    for _, e in ipairs(OwnFetch(Alts.MyName())) do
        if e.bank > 0 then pulls[e.id] = (pulls[e.id] or 0) + e.bank end
    end
    return pulls, forJobs
end

local function PullFromBank()
    if not Alts.IsBankOpen() then Status("Open your bank first.") return end
    if InCombatLockdown() then return end
    local pulls, forJobs = BankPulls()
    local free = FreeBagSlots()
    local moved, short = 0, false
    ClearCursor()
    for id, pull in pairs(pulls) do
        for _, bag in ipairs(Alts.BankIDs()) do
            if pull <= 0 then break end
            for slot = 1, NumSlots(bag) do
                if pull <= 0 then break end
                local i = Info(bag, slot)
                if i and i.itemID == id and not i.isBound and not i.isLocked then
                    local dest = table.remove(free, 1)
                    if not dest then short = true; break end
                    local n = i.stackCount or 1
                    if n <= pull then
                        C.PickupContainerItem(bag, slot)
                    else
                        C.SplitContainerItem(bag, slot, pull)
                        n = pull
                    end
                    C.PickupContainerItem(dest[1], dest[2])
                    ClearCursor()
                    pull, moved = pull - n, moved + 1
                end
            end
        end
    end
    if short then
        Status(("Bags full: moved %d stack(s). Make room and take from the bank again."):format(moved))
    elseif moved > 0 then
        Status(forJobs and ("Moved %d stack(s) from the bank. Now go to a mailbox and press Send."):format(moved)
            or ("Moved %d stack(s) from the bank into your bags."):format(moved))
    else
        Status("Nothing to take from the bank: it's all in your bags already.")
    end
end

-------------------------------------------------------------------------------
--  Sending: exact amounts, 12 attachments per mail, next mail on success
-------------------------------------------------------------------------------
local job   -- { to, left = {[id] = n}, batch, mails, sent }

local function FirstFree()
    for i = 1, MAX_ATTACH do
        if not HasSendMailItem(i) then return i end
    end
end

local SendNext
local function FinishSend(msg)
    job = nil
    Status(msg)
end

function SendNext()
    if not job then return end
    if not (MailFrame and MailFrame:IsShown()) then return FinishSend("Mailbox closed: stopped.") end
    if MailFrameTab2 and MailFrameTab2.Click and not (SendMailFrame and SendMailFrame:IsShown()) then MailFrameTab2:Click() end
    local attached, batch = 0, {}
    ClearCursor()
    for id, left in pairs(job.left) do
        if left > 0 then
            for _, bag in ipairs(Alts.BagIDs()) do
                for slot = 1, NumSlots(bag) do
                    if attached >= MAX_ATTACH or job.left[id] <= 0 then break end
                    local i = Info(bag, slot)
                    if i and i.itemID == id and not i.isBound and not i.isLocked then
                        local at = FirstFree()
                        if not at then break end
                        local n = i.stackCount or 1
                        if n <= job.left[id] then
                            C.PickupContainerItem(bag, slot)
                        else
                            C.SplitContainerItem(bag, slot, job.left[id])
                            n = job.left[id]
                        end
                        ClickSendMailItemButton(at)
                        ClearCursor()
                        attached = attached + 1
                        job.left[id] = job.left[id] - n
                        batch[id] = (batch[id] or 0) + n
                    end
                end
            end
        end
    end
    if attached == 0 then
        local done = job.mails
        local missing = 0
        for _, n in pairs(job.left) do missing = missing + math.max(0, n) end
        if missing > 0 then
            return FinishSend(("Sent %d mail(s). %d item(s) weren't in your bags - pull them from the bank or take them out of your mail first."):format(done, missing))
        end
        local to = job.to
        job = nil   -- (so the plan is read as it now stands)
        local nx = Learn.NextLogin()
        return FinishSend(("Done here: %d mail(s) sent to %s.%s"):format(done, Alts.Display(to), nx and (" Next: " .. nx .. ".") or ""))
    end
    if (GetSendMailPrice and GetSendMailPrice() or 0) > GetMoney() then
        ClearSendMail()
        return FinishSend("Not enough money for postage.")
    end
    job.batch = batch
    job.mails = job.mails + 1
    Status(("Sending mail %d to %s..."):format(job.mails, Alts.Display(job.to)), true)
    -- (no body text: a mail with a body stays in the inbox after its items are taken)
    -- (the name and subject also go on the page: if the game refuses the send,
    -- the mail is ready and one press of Send finishes it)
    local to, subject = Alts.MailName(job.to), "Requested mats (JaseTools)"
    if SendMailNameEditBox and SendMailNameEditBox.SetText then SendMailNameEditBox:SetText(to) end
    if SendMailSubjectEditBox and SendMailSubjectEditBox.SetText then SendMailSubjectEditBox:SetText(subject) end
    SendMail(to, subject, "")
end

local function StartSend(recipient)
    if job then return end
    if not mailOpen then Status("Open a mailbox first.") return end
    if InCombatLockdown() then return end
    if not Alts.HasFullName(recipient) then JQ.Try("requests: learning names", Alts.LearnNames) end
    if not Alts.HasFullName(recipient) then
        Status("Mail needs " .. recipient .. "'s full name. Log in on " .. recipient .. " once so JaseTools learns it.")
        return
    end
    for i = 1, MAX_ATTACH do
        if HasSendMailItem(i) then Status("Clear the attachments already on the Send Mail page first.") return end
    end
    local left = {}
    for _, j in ipairs(MyJobs()) do
        if j.to == recipient then
            for id, e in pairs(j.items) do left[id] = (left[id] or 0) + (e.bags or 0) + (e.bank or 0) + (e.mail or 0) end
        end
    end
    -- what this character's quests need stays here
    local inBags = Live(Alts.BagIDs())
    local kept = {}
    for id, n in pairs(left) do
        local q = QuestKeep(Alts.MyName(), id)
        if q > 0 then
            local can = math.max(0, (inBags[id] or 0) - q)
            if can < n then
                kept[#kept + 1] = ("%d %s"):format(n - can, (UI.ItemNameQuality(id)))
                left[id] = can > 0 and can or nil
            end
        end
    end
    if #kept > 0 then Status("Kept for your quests, not sent: " .. table.concat(kept, ", ") .. ".") end
    if not next(left) then Status("Nothing to send to " .. Alts.Display(recipient)) return end
    job = { to = recipient, left = left, mails = 0 }
    SendNext()
end

-------------------------------------------------------------------------------
--  Taking out of the mail: what the plan has in this character's mailbox -
--  what alts sent it, its own bank run's mail part, and what a job of its own
--  says is in its mail. One attachment at a time; mails with a COD are left.
-------------------------------------------------------------------------------
local taking      -- { want = {[id] = n}, n = stacks taken }
local inboxSeen = false   -- the inbox has loaded since the mailbox was opened

-- {[id] = how many to take}, never more than the mailbox held when last looked at
local function MailWants()
    local me = Alts.MyName()
    local want = {}
    local r = RequestOf(me)
    for _, sent in pairs(r and r.done or {}) do
        for id, n in pairs(sent) do want[id] = (want[id] or 0) + n end
    end
    for _, e in ipairs(OwnFetch(me)) do
        if e.mail > 0 then want[e.id] = (want[e.id] or 0) + e.mail end
    end
    for _, j in ipairs(MyJobs()) do
        for id, e in pairs(j.items) do
            if (e.mail or 0) > 0 then want[id] = (want[id] or 0) + e.mail end
        end
    end
    local data = Alts.RealmTable()[me]
    local mail = (data and data.mail) or {}
    for id, n in pairs(want) do
        local have = mail[id] or 0
        want[id] = have > 0 and math.min(n, have) or nil
    end
    return want
end

local TakeNext
local function FinishTake(msg)
    taking = nil
    Status(msg)
end

function TakeNext()
    if not taking then return end
    if not (MailFrame and MailFrame:IsShown()) then return FinishTake("Mailbox closed: stopped.") end
    if #FreeBagSlots() == 0 then
        return FinishTake(("Bags full: took %d stack(s) out of your mail. Make room and take from the mail again."):format(taking.n))
    end
    local maxAttach = ATTACHMENTS_MAX_RECEIVE or 16
    for i = (GetInboxNumItems and GetInboxNumItems() or 0), 1, -1 do
        local _, _, _, _, _, cod = GetInboxHeaderInfo(i)
        if (cod or 0) == 0 then
            for a = 1, maxAttach do
                local name, id, _, count = GetInboxItem(i, a)
                if name and id and (taking.want[id] or 0) > 0 then
                    taking.want[id] = taking.want[id] - (count or 1)
                    taking.n = taking.n + 1
                    TakeInboxItem(i, a)
                    C_Timer.After(0.6, TakeNext)   -- the next one once this has landed
                    return
                end
            end
        end
    end
    FinishTake(taking.n > 0 and ("Took %d stack(s) out of your mail."):format(taking.n)
        or "None of it is in your mail right now.")
end

local function StartTake()
    if taking or job then return end
    if not mailOpen then Status("Open a mailbox first.") return end
    local want = MailWants()
    if not next(want) then Status("None of it is in your mail right now.") return end
    taking = { want = want, n = 0 }
    TakeNext()
end

-------------------------------------------------------------------------------
--  Automatic steps: with a step's "auto" ticked in the plan popout, its
--  button presses itself when the bank or mailbox is opened - once per visit.
-------------------------------------------------------------------------------
local autoDone = {}

-- Is a step's "auto" on? Taking the plan's mail out is, until you untick it.
local function AutoOn(kind)
    local v = db and db.auto and db.auto[kind]
    if v == nil then return kind == "mail" end
    return v and true or false
end

local function AutoRun()
    if not (db and db.auto and Alts and Alts.MyName()) or InCombatLockdown() then return end
    if not (JQ.IsEnabled(KEY) and JQ.IsEnabled("requestMini")) then return end
    local auto = { bank = AutoOn("bank"), mail = AutoOn("mail"), send = AutoOn("send") }
    if not Alts.IsBankOpen() then
        autoDone.bank = nil
    elseif auto.bank and not autoDone.bank and next((BankPulls())) then
        autoDone.bank = true
        PullFromBank()
    end
    if not (mailOpen and MailFrame and MailFrame:IsShown()) then
        for k in pairs(autoDone) do
            if k ~= "bank" then autoDone[k] = nil end
        end
        return
    end
    if taking or job or not inboxSeen then return end
    if auto.mail and not autoDone.mail and next(MailWants()) then
        autoDone.mail = true
        StartTake()
        return
    end
    if auto.send then
        for _, j in ipairs(MyJobs()) do
            local inMail = 0
            for _, e in pairs(j.items) do inMail = inMail + (e.mail or 0) end
            -- only when it's all in the bags: nothing left in the bank or the mail
            if not autoDone["send:" .. j.to] and not j.needsBank and inMail == 0 then
                autoDone["send:" .. j.to] = true
                StartSend(j.to)
                return
            end
        end
    end
end

local ev = CreateFrame("Frame")

-------------------------------------------------------------------------------
--  Plans page
-------------------------------------------------------------------------------
local win
local ROW_H = 26

function ItemText(id, n)
    local name, q = UI.ItemNameQuality(id)
    local r, g, b = UI.QualityColor(q)
    return ("%d |cff%02x%02x%02x%s|r"):format(n, r * 255, g * 255, b * 255, name)
end

local function NameOf(alt)
    local d = Alts.RealmTable()[alt]
    return ("|cff%s%s|r"):format(UI.ClassHex(d and d.class), Alts.Display(alt))
end

-------------------------------------------------------------------------------
--  Waylaid crates: a crate takes any ONE bundle from the list on its tooltip
--  ("Use: Fill the crate with any bundle from the following list:" then
--  "- 10 Golden Sansam" lines). For each crate in your bags JaseTools picks
--  the bundle your characters can fill most easily and can request it.
-------------------------------------------------------------------------------
local CRATE_MARK = "bundle from the following list"

-- tooltip text lines (split on line breaks) for a bag slot, or for raw lines
local scanTip
local function SlotLines(bag, slot)
    local out = {}
    if C_TooltipInfo and C_TooltipInfo.GetBagItem then
        local ok, data = pcall(C_TooltipInfo.GetBagItem, bag, slot)
        if ok and data and data.lines then
            for _, l in ipairs(data.lines) do
                if type(l.leftText) == "string" then out[#out + 1] = l.leftText end
            end
            return out
        end
    end
    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "JaseQoLScanTip", nil, "GameTooltipTemplate")
    end
    scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
    scanTip:SetBagItem(bag, slot)
    for i = 1, scanTip:NumLines() do
        local fs = _G["JaseQoLScanTipTextLeft" .. i]
        local t = fs and fs:GetText()
        if t then out[#out + 1] = t end
    end
    scanTip:Hide()
    return out
end

-- { {n = 10, name = "Golden Sansam"}, ... } from tooltip lines, or nil
local function ParseBundles(lines)
    local found, list = false, {}
    for _, text in ipairs(lines) do
        if type(text) == "string" then
            if text:find(CRATE_MARK, 1, true) then found = true end
            for part in (text .. "\n"):gmatch("(.-)\n") do
                local n, name = part:match("^%s*%-%s*(%d+)%s*x?%s+(.-)%s*$")
                if n and name ~= "" then list[#list + 1] = { n = tonumber(n), name = name } end
            end
        end
    end
    if found and #list > 0 then return list end
end

-- item name (lower case) -> item ID, from everything JaseTools has seen
local function NameIndex()
    local idx = {}
    for id, it in pairs(JaseQoLDB.items or {}) do
        if type(it) == "table" and type(it.n) == "string" then idx[it.n:lower()] = id end
    end
    return idx
end

-- Crates in my bags: { {bag, slot, id, name, bundles}, ... } (bundles cached per crate type)
local function MyCrates()
    db.crates = db.crates or {}
    local out = {}
    for _, bag in ipairs(Alts.BagIDs()) do
        for slot = 1, NumSlots(bag) do
            local i = Info(bag, slot)
            local id = i and i.itemID
            if id then
                local cached = db.crates[id]
                if cached == nil then
                    local name = ((C_Item and C_Item.GetItemInfo) or GetItemInfo)(id)
                    if name and name:find("Waylaid", 1, true) then
                        local bundles = ParseBundles(SlotLines(bag, slot))
                        if bundles then
                            cached = { name = name, bundles = bundles }
                            db.crates[id] = cached
                        end
                    elseif name then
                        db.crates[id] = false   -- not a crate
                    end
                end
                if cached then
                    for _ = 1, (i.stackCount or 1) do
                        out[#out + 1] = { bag = bag, slot = slot, id = id, name = cached.name, bundles = cached.bundles }
                    end
                end
            end
        end
    end
    return out
end

-- Smelting (Mining): bars from ore, known up front so a crate can count ore as
-- bars before you've opened the smelting window. Coal is bought from a vendor.
-- [bar] = { n = bars per smelt, r = {[reagent] = qty}, skill = Mining needed }
local SMELT = {
    [2840]  = { n = 1, r = { [2770] = 1 }, skill = 1 },                  -- Copper Bar <- Copper Ore
    [3576]  = { n = 1, r = { [2771] = 1 }, skill = 65 },                 -- Tin Bar <- Tin Ore
    [2841]  = { n = 2, r = { [2840] = 1, [3576] = 1 }, skill = 65 },     -- Bronze Bar x2 <- Copper Bar + Tin Bar
    [2842]  = { n = 1, r = { [2775] = 1 }, skill = 75 },                 -- Silver Bar <- Silver Ore
    [3575]  = { n = 1, r = { [2772] = 1 }, skill = 125 },                -- Iron Bar <- Iron Ore
    [3577]  = { n = 1, r = { [2776] = 1 }, skill = 155 },                -- Gold Bar <- Gold Ore
    [3859]  = { n = 1, r = { [3575] = 1, [3857] = 1 }, skill = 165, vendor = { [3857] = true } }, -- Steel Bar <- Iron Bar + Coal
    [3860]  = { n = 1, r = { [3858] = 1 }, skill = 175 },                -- Mithril Bar <- Mithril Ore
    [6037]  = { n = 1, r = { [7911] = 1 }, skill = 230 },                -- Truesilver Bar <- Truesilver Ore
    -- (not Dark Iron Bar: a quest in Blackrock Depths teaches it, not Mining skill. It is
    -- only a make step for a character whose Smelting window has shown it.)
    [12359] = { n = 1, r = { [10620] = 1 }, skill = 250 },               -- Thorium Bar <- Thorium Ore
}

-- How id is made, whether I can make it, and who can.
-- Learned recipes (opened profession windows) first, then smelting.
function MakeRecipe(id, me)
    local learned = JaseQoLDB.recipeIndex and JaseQoLDB.recipeIndex[id]
    if type(learned) == "table" and learned.r and next(learned.r) then
        local makers = {}
        for who in pairs(learned.by or {}) do makers[#makers + 1] = who end
        local mine = (learned.by or {})[me] and true or false
        -- (a bar an alt's Smelting window showed: this character's own Mining makes it too)
        if not mine and SMELT[id] then
            local data = Alts.RealmTable()[me]
            local rank = data and data.profs and data.profs.Mining
            if rank and rank >= SMELT[id].skill then
                mine = true
                makers[#makers + 1] = me
            end
        end
        return { n = learned.n or 1, r = learned.r }, mine, makers
    end
    local smelt = SMELT[id]
    if not smelt then return nil end
    local makers, mine = {}, false
    for name, data in pairs(Alts.RealmTable()) do
        local rank = data.profs and data.profs.Mining
        if rank and rank >= smelt.skill then
            makers[#makers + 1] = name
            if name == me then mine = true end
        end
    end
    return smelt, mine, makers
end

-- A recipe a character hasn't learned but can: the list that comes with
-- JaseTools has one a trainer teaches that makes the item, in a profession the
-- character has.
-- reach: true = at any skill; { [profession] = skill } = the skill a leveling
-- plan takes that profession to; nil = only what its skill allows now.
-- Returns { n, r = { [reagent] = qty }, prof, skill, name } or nil.
Learn = {}
function Learn.Able(id, who, reach)
    if not Learn.byOut then
        Learn.byOut = {}
        for _, blob in ipairs(JQ.TRADE_RECIPES or {}) do
            for prof, name, out, n, skill, trainer, mats in blob:gmatch("([^\t\n]*)\t([^\t\n]*)\t(%d+)\t(%d+)\t(%d+)\t(%d)\t([^\n]*)\n") do
                out = tonumber(out)
                if out > 0 and trainer == "1" then      -- (not what a drop or a vendor's pattern teaches)
                    local e = { n = math.max(1, tonumber(n) or 1), r = {}, prof = prof, skill = tonumber(skill) or 0, name = name }
                    for rid, q in mats:gmatch("(%d+):(%d+)") do e.r[tonumber(rid)] = tonumber(q) end
                    if next(e.r) and not e.r[out] then
                        Learn.byOut[out] = Learn.byOut[out] or {}
                        table.insert(Learn.byOut[out], e)
                    end
                end
            end
        end
    end
    local list = Learn.byOut[id]
    if not list then return nil end
    local data = who and Alts.RealmTable()[who]
    local profs = data and data.profs
    if not profs then return nil end
    for _, e in ipairs(list) do
        local rank = profs[e.prof]
        if rank then
            local upTo = reach == true and math.huge or math.max(rank, type(reach) == "table" and reach[e.prof] or 0)
            if upTo >= e.skill then return e end
        end
    end
end

-- A make step's recipe this character still has to learn (nil: it knows it, or
-- there's none to learn): { prof, skill, name, n, r }.
function Learn.To(id, who)
    local rec, can = MakeRecipe(id, who)
    if rec and can then return nil end
    return Learn.Able(id, who, true)
end

-- How a make step is made by the character it's for: the learned recipe, else one it can learn.
function Learn.Recipe(id, who)
    local rec, can = MakeRecipe(id, who)
    if rec and can then return rec end
    return Learn.Able(id, who, true) or rec
end

-- Who else can make id when who can't, now or by learning it: a character's
-- name, false when its maker is gone, nil when who can make it itself (or nobody
-- is known to).
function Learn.OtherMaker(id, who)
    local rec, can, makers = MakeRecipe(id, who)
    if not rec or can or Learn.Able(id, who, true) then return nil end
    table.sort(makers or {})
    local realm = Alts.RealmTable()
    local mine = realm[who] and realm[who].faction
    for _, m in ipairs(makers or {}) do
        local d = realm[m]
        if m ~= who and d and (not mine or not d.faction or d.faction == mine) then return m end
    end
    return false
end

-- "learn it first" for a recipe: where and at what skill.
function Learn.Text(l)
    return ("learn it first: %s trainer%s"):format(l.prof, (l.skill or 0) > 1 and (", skill " .. l.skill) or "")
end

-- How a bundle can be filled. used = { bags = {[id] = n}, alts = {[id] = n} }:
-- what other crates and earlier requests already take from my bags / the alts.
-- Returns { id, n, mine, alts = {{alt, n}}, short, logins }.
local function Coverage(bundle, idx, used)
    local id = idx[bundle.name:lower()]
    local r = { name = bundle.name, n = bundle.n, id = id, mine = 0, alts = {}, short = bundle.n, logins = 99 }
    if not id then return r end
    local me = Alts.MyName()
    -- mine: my bags (live), my mailbox and my own bank (live while open, else as
    -- last seen); claims by other crates come off bags first, then mail, then bank
    local myBags, myBank, myMail = Holdings(me)
    local claimed = used.bags[id] or 0
    local function after(have) local t = math.min(have, claimed); claimed = claimed - t; return have - t end
    local inBags = after(myBags[id] or 0)
    local inMail = after(myMail[id] or 0)
    local inBank = after(myBank[id] or 0)
    local spoken = used.alts[id] or 0
    r.mine = math.min(inBags + inMail + inBank, bundle.n)
    r.fromMail = math.min(inMail, math.max(0, r.mine - inBags))
    r.fromBank = math.max(0, r.mine - inBags - r.fromMail)
    local left = bundle.n - r.mine
    local realm = Alts.RealmTable()
    local faction = realm[me] and realm[me].faction

    -- What can make this item (smelting ore into bars, or a learned recipe), and
    -- whether I can: then my own reagents come before anyone else's bars.
    local rec, canMake, makers = MakeRecipe(id, me)
    r.makers, r.rec, r.canMake = makers, rec, canMake
    local myReagents = {}
    if rec then
        for rid in pairs(rec.r) do
            local b, k, m = Holdings(me)
            local have = (b[rid] or 0) + (k[rid] or 0) + (m[rid] or 0) - (used.bags[rid] or 0)
            myReagents[rid] = math.max(0, have)
        end
    end
    local function CraftsFrom(avail)
        local c = math.huge
        for rid, q in pairs(rec.r) do
            if not (rec.vendor and rec.vendor[rid]) and not IsVendor(rid) then
                c = math.min(c, math.floor((avail[rid] or 0) / q))
            end
        end
        return c == math.huge and 0 or c
    end
    if left > 0 and rec and canMake then
        local crafts = math.min(math.ceil(left / rec.n), CraftsFrom(myReagents))
        if crafts > 0 then
            local bars = math.min(left, crafts * rec.n)
            r.make = { bars = bars, crafts = crafts, mine = {}, ask = {}, n = rec.n, r = rec.r, vendor = rec.vendor }
            for rid, q in pairs(rec.r) do r.make.mine[rid] = crafts * q end
            left = left - bars
        end
    end

    -- other characters' bars
    local offers = {}
    for name, data in pairs(realm) do
        if name ~= me and (not faction or not data.faction or data.faction == faction) then
            local bags, bank, mail = Holdings(name)
            local give = Give(bags, bank, id, math.huge, mail, name)
            if give > 0 then offers[#offers + 1] = { alt = name, n = give } end
        end
    end
    table.sort(offers, function(a, b) return a.n > b.n end)
    for _, o in ipairs(offers) do
        local avail = o.n
        if spoken > 0 then local s = math.min(spoken, avail); avail = avail - s; spoken = spoken - s end
        if left > 0 and avail > 0 then
            local take = math.min(left, avail)
            r.alts[#r.alts + 1] = { alt = o.alt, n = take, has = o.n }
            left = left - take
        end
    end

    -- still short: other characters' reagents, sent to me to make the rest
    local extraLogins = 0
    if left > 0 and rec and canMake then
        local crafts = math.ceil(left / rec.n)
        local ask, ok, who = {}, true, {}
        for rid, q in pairs(rec.r) do
            if not (rec.vendor and rec.vendor[rid]) and not IsVendor(rid) then
                local usedMine = r.make and r.make.mine[rid] or 0
                local need = crafts * q - math.max(0, (myReagents[rid] or 0) - usedMine)
                if need > 0 then
                    local got, spokenR = 0, used.alts[rid] or 0
                    for name, data in pairs(realm) do
                        if name ~= me and (not faction or not data.faction or data.faction == faction) then
                            local bags, bank, mail = Holdings(name)
                            local give = Give(bags, bank, rid, math.huge, mail, name)
                            local s = math.min(spokenR, give); give = give - s; spokenR = spokenR - s
                            if give > 0 and got < need then
                                got = got + give
                                who[name] = true
                            end
                        end
                    end
                    if got < need then ok = false end
                    ask[rid] = need
                end
            end
        end
        if ok then
            r.make = r.make or { bars = 0, crafts = 0, mine = {}, ask = {}, n = rec.n, r = rec.r, vendor = rec.vendor }
            r.make.bars = r.make.bars + left
            r.make.crafts = r.make.crafts + crafts
            for rid, n in pairs(ask) do r.make.ask[rid] = n end
            for rid, q in pairs(rec.r) do
                r.make.mine[rid] = math.min(myReagents[rid] or 0, (r.make.mine[rid] or 0) + crafts * q - (ask[rid] or 0))
            end
            for _ in pairs(who) do extraLogins = extraLogins + 1 end
            left = 0
        end
    end
    r.short = left
    r.logins = left > 0 and 99 or (#r.alts + extraLogins)
    return r
end

-- the easiest bundle: fillable by you now, else fewest alt logins; when none
-- can be filled, the one you're furthest along with (share of it you have)
local function Better(c, best)
    if not best then return true end
    if c.logins ~= best.logins then return c.logins < best.logins end
    if c.logins >= 99 then
        local fc, fb = (c.n - c.short) / c.n, (best.n - best.short) / best.n
        if fc ~= fb then return fc > fb end
        return c.short < best.short
    end
    if c.mine ~= best.mine then return c.mine > best.mine end
    return (c.fromBank or 0) < (best.fromBank or 0)
end

-------------------------------------------------------------------------------
--  Auction house prices, read from the last scan of Mastercraft (its saved
--  prices: listed price tiers, so it knows what buying 12 really costs) or
--  Auctionator (its public API: the lowest price only), whichever is newer.
-------------------------------------------------------------------------------
local function MastercraftEntry(id)
    local mdb = _G.MastercraftDB
    if type(mdb) ~= "table" or type(mdb.prices) ~= "table" then return nil end
    local faction = (UnitFactionGroup and UnitFactionGroup("player")) or ""
    local best
    for key, book in pairs(mdb.prices) do
        if type(key) == "string" and key:sub(-(#faction + 1)) == "-" .. faction
            and type(book) == "table" and type(book.items) == "table" then
            local e = book.items[id]
            if type(e) == "table" and type(e.p) == "number" and (not best or (e.t or 0) > (best.t or 0)) then best = e end
        end
    end
    return best
end

local function AuctionatorPrice(id)
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if not (api and api.GetAuctionPriceByItemID) then return nil end
    local ok, price = pcall(api.GetAuctionPriceByItemID, "JaseTools", id)
    if not (ok and type(price) == "number" and price > 0) then return nil end
    local age
    if api.GetAuctionAgeByItemID then
        local ok2, days = pcall(api.GetAuctionAgeByItemID, "JaseTools", id)
        if ok2 and type(days) == "number" then age = days end
    end
    return price, age
end

-- What buying qty of id costs now: cost, enough (false: fewer listed), source, age in days.
-- nil when no scan has a price for it.
local function CostToBuy(id, qty)
    local e = MastercraftEntry(id)
    local aPrice, aAge = AuctionatorPrice(id)
    local mAge = e and math.floor((time() - (e.t or 0)) / 86400)
    if e and not (aPrice and aAge and aAge < mAge) then
        if e.gone then return nil end
        if type(e.tiers) == "table" and #e.tiers > 0 then
            local left, cost = qty, 0
            for _, tier in ipairs(e.tiers) do
                local take = math.min(left, tier[2] or 0)
                cost = cost + take * (tier[1] or 0)
                left = left - take
                if left <= 0 then break end
            end
            if left > 0 then cost = cost + left * (e.tiers[#e.tiers][1] or e.p) end
            return cost, left <= 0, "Mastercraft", mAge
        end
        return e.p * qty, not (e.n and qty > e.n), "Mastercraft", mAge
    end
    if aPrice then return aPrice * qty, true, "Auctionator", aAge end
    return nil
end
JQ.CostToBuy = CostToBuy

-- The cheapest way to buy what a bundle is short: the item itself, or (when
-- you can make it) its reagents. { cost, id, qty, make, source, age, enough }
local function BuyPlan(c)
    if not c.id or c.short <= 0 then return nil end
    local plan
    local cost, enough, source, age = CostToBuy(c.id, c.short)
    if cost then plan = { cost = cost, id = c.id, qty = c.short, source = source, age = age, enough = enough } end
    local rec = c.rec
    if rec and c.canMake then
        local crafts = math.ceil(c.short / rec.n)
        local total, parts, ok = 0, {}, true
        for rid, q in pairs(rec.r) do
            if not ((rec.vendor and rec.vendor[rid]) or IsVendor(rid)) then
                local rc, renough, rsource, rage = CostToBuy(rid, crafts * q)
                if not rc then ok = false; break end
                total = total + rc
                parts[#parts + 1] = { id = rid, qty = crafts * q, source = rsource, age = rage, enough = renough }
            end
        end
        if ok and #parts > 0 and (not plan or total < plan.cost) then
            plan = { cost = total, make = true, crafts = crafts, parts = parts, id = c.id, qty = c.short, vendor = rec.vendor, r = rec.r }
        end
    end
    return plan
end

local function BestBundle(crate, idx, used)
    local best, all = nil, {}
    for _, b in ipairs(crate.bundles) do
        local c = Coverage(b, idx, used)
        all[#all + 1] = c
        if Better(c, best) then best = c end
    end
    -- nothing can be filled from your characters: the cheapest to finish off the auction house
    if best and best.short > 0 then
        local cheapest
        for _, c in ipairs(all) do
            c.buy = BuyPlan(c)
            if c.buy and (not cheapest or c.buy.cost < cheapest.buy.cost) then cheapest = c end
        end
        if cheapest then best = cheapest end
    end
    return best, all
end

-- What earlier requests and requested crates already take: { bags, alts }, and
-- how many crates of each kind are requested.
local function CrateUsed(me)
    local used = { bags = {}, alts = {} }
    for id, n in pairs(Remaining(me)) do used.alts[id] = n end
    local requested = {}
    local mine = RequestOf(me)
    for _, c in ipairs(mine and mine.crates or {}) do
        requested[c.label] = (requested[c.label] or 0) + 1
        used.bags[c.id] = (used.bags[c.id] or 0) + (c.mine or 0)
        for rid, n in pairs(c.reagents or {}) do used.bags[rid] = (used.bags[rid] or 0) + n end
    end
    return used, requested
end

-- Take a picked bundle out of what's left, so the next crate doesn't count it.
local function Claim(used, best)
    -- a crate finished off the auction house still uses what your characters have
    if not best or (best.short > 0 and not best.buy) then return end
    used.bags[best.id] = (used.bags[best.id] or 0) + best.mine
    local fromAlts = 0
    for _, a in ipairs(best.alts) do fromAlts = fromAlts + a.n end
    used.alts[best.id] = (used.alts[best.id] or 0) + fromAlts
    if best.make then
        for rid, n in pairs(best.make.mine) do used.bags[rid] = (used.bags[rid] or 0) + n end
        for rid, n in pairs(best.make.ask) do used.alts[rid] = (used.alts[rid] or 0) + n end
    end
end

local function ItemName(id) return (UI.ItemNameQuality(id)) end

-- One line about the pick, shared by the Plans page and the crate tooltip.
-- Returns text, and the request it needs ({[id] = n}, or nil when you can fill it yourself).
local function Money(c) return UI.Money(c) end

local function FromScan(source, age)
    return source .. (age and (age == 0 and ", today" or (", " .. age .. "d old")) or "")
end

local function Describe(best)
    if not best then return "|cff" .. UI.BAD .. "can't fill yet|r" end
    if best.short > 0 and best.buy then
        local b = best.buy
        local what
        if b.make then
            local list = {}
            for _, p in ipairs(b.parts) do
                list[#list + 1] = p.qty .. " " .. ItemName(p.id) .. (p.enough == false and " (fewer listed)" or "")
            end
            what = ("buy %s for |cff" .. UI.INK_HEX .. "%s|r and make %d %s"):format(table.concat(list, " + "), Money(b.cost), b.qty, best.name)
            local vend = {}
            for rid, q in pairs(b.r or {}) do
                if (b.vendor and b.vendor[rid]) or IsVendor(rid) then vend[#vend + 1] = (b.crafts * q) .. " " .. ItemName(rid) end
            end
            if #vend > 0 then what = what .. " (+ " .. table.concat(vend, ", ") .. " from a vendor)" end
            what = what .. " |cff" .. UI.MUTED_HEX .. "(" .. FromScan(b.parts[1].source, b.parts[1].age) .. ")|r"
        else
            what = ("buy %d %s for |cff" .. UI.INK_HEX .. "%s|r%s |cff" .. UI.MUTED_HEX .. "(%s)|r"):format(b.qty, best.name, Money(b.cost),
                b.enough == false and " - fewer are listed" or "", FromScan(b.source, b.age))
        end
        local have = best.n - best.short
        local wants
        local parts = {}
        local inBags = best.mine - (best.fromMail or 0) - (best.fromBank or 0)
        if inBags > 0 then parts[#parts + 1] = inBags .. " in your bags" end
        if (best.fromMail or 0) > 0 then parts[#parts + 1] = best.fromMail .. " in your mail" end
        if (best.fromBank or 0) > 0 then parts[#parts + 1] = best.fromBank .. " in your bank" end
        if best.make and best.make.bars > 0 then parts[#parts + 1] = "make " .. best.make.bars end
        for _, a in ipairs(best.alts) do
            parts[#parts + 1] = NameOf(a.alt) .. " " .. a.n
            wants = wants or {}
            wants[best.id] = (wants[best.id] or 0) + a.n
        end
        local text = ("|cff" .. UI.ACCENT_HEX .. "cheapest to finish|r %d %s: %s"):format(best.n, best.name, what)
        if have > 0 then text = text .. " - plus " .. table.concat(parts, ", ") end
        return text, wants
    end
    if best.short > 0 then
        local text = ("|cff" .. UI.BAD .. "can't fill yet|r - closest: %d %s (have %d, short %d)"):format(
            best.n, best.name, best.n - best.short, best.short)
        local others = {}
        for _, m in ipairs(best.makers or {}) do
            if m ~= Alts.MyName() then others[#others + 1] = NameOf(m) end
        end
        if #others > 0 then text = text .. " - " .. table.concat(others, ", ") .. " can make it" end
        return text
    end
    local parts = {}
    local inBags = best.mine - (best.fromMail or 0) - (best.fromBank or 0)
    if inBags > 0 then parts[#parts + 1] = inBags .. " in your bags" end
    if (best.fromMail or 0) > 0 then parts[#parts + 1] = best.fromMail .. " in your mail" end
    if (best.fromBank or 0) > 0 then parts[#parts + 1] = best.fromBank .. " in your bank" end
    local mk = best.make
    local buy = {}
    if mk and mk.bars > 0 then
        local rs = {}
        for rid, q in pairs(mk.r) do
            rs[#rs + 1] = (mk.crafts * q) .. " " .. ItemName(rid)
            if (mk.vendor and mk.vendor[rid]) or IsVendor(rid) then buy[#buy + 1] = (mk.crafts * q) .. " " .. ItemName(rid) end
        end
        parts[#parts + 1] = "make " .. mk.bars .. " from " .. table.concat(rs, " + ")
    end
    local wants = {}
    for _, a in ipairs(best.alts) do
        parts[#parts + 1] = NameOf(a.alt) .. " " .. a.n
        wants[best.id] = (wants[best.id] or 0) + a.n
    end
    if mk then
        for rid, n in pairs(mk.ask) do wants[rid] = (wants[rid] or 0) + n end
    end
    local needAlts = next(wants) ~= nil
    local text = ("%s with |cff" .. UI.INK_HEX .. "%d %s|r: %s"):format(needAlts and "|cff" .. UI.WARN .. "can fill|r" or "|cff" .. UI.GOOD .. "fill it now|r",
        best.n, best.name, table.concat(parts, ", "))
    if mk and next(mk.ask) then
        local a = {}
        for rid, n in pairs(mk.ask) do a[#a + 1] = n .. " " .. ItemName(rid) end
        text = text .. " - ask alts for " .. table.concat(a, ", ")
    end
    if #buy > 0 then text = text .. " - buy " .. table.concat(buy, ", ") end
    return text, needAlts and wants or nil
end

-- Every crate in my bags with its pick, in bag order (each claims its items).
local function CrateResults(me)
    -- (worked out once while the Requests list is being drawn)
    local memo = Learn and Learn.memo
    if memo and memo.crates then return memo.crates end
    local crates = MyCrates()
    if #crates == 0 then return {} end
    local idx = NameIndex()
    local used, requested = CrateUsed(me)
    local out = {}
    for _, crate in ipairs(crates) do
        local label = crate.name:gsub("^Waylaid Crate:%s*", "")
        local e = { crate = crate, label = label }
        if (requested[label] or 0) > 0 then
            requested[label] = requested[label] - 1
            e.requested = true
        else
            e.best, e.all = BestBundle(crate, idx, used)
            Claim(used, e.best)
        end
        out[#out + 1] = e
    end
    if memo then memo.crates = out end
    return out
end

local function RequestCrate(me, e)
    local best = e.best
    local _, wants = Describe(best)
    if not wants then return end
    AddRequest(me, wants, "Crate: " .. e.label)
    local r = RequestOf(me, true)
    r.crates = r.crates or {}
    r.crates[#r.crates + 1] = { label = e.label, id = best.id, n = best.n, mine = best.mine,
        reagents = best.make and best.make.mine or nil }
    local list = {}
    for id, n in pairs(wants) do list[#list + 1] = n .. " " .. ItemName(id) end
    Status(("Planned %s from your alts for %s. The plan is above."):format(table.concat(list, ", "), e.label))
end

-------------------------------------------------------------------------------
--  Shopping list: what the plan says to buy (crates' cheapest shortfall, request
--  items no alt has), and an Auctionator shopping list made from it.
-------------------------------------------------------------------------------
local SHOP_LIST = "JaseTools"

local function ShoppingListAPI()
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if api and api.CreateShoppingList and api.ConvertToSearchString then return api end
end

-- toBuy = {[id] = qty}, order = { id, ... } (in the order they come up)
local function BuyList(me)
    local toBuy, order = {}, {}
    local function want(id, n)
        if not id or not n or n <= 0 or IsVendor(id) then return end
        if not toBuy[id] then order[#order + 1] = id end
        toBuy[id] = (toBuy[id] or 0) + n
    end
    for _, e in ipairs(CrateResults(me)) do
        local b = not e.requested and e.best and e.best.buy
        if b then
            if b.make then
                for _, p in ipairs(b.parts) do want(p.id, p.qty) end
            else
                want(b.id, b.qty)
            end
        end
    end
    local mine = RequestOf(me)
    if mine and next(mine.items) then
        local _, short = Plan(me)
        for id, n in pairs(short or {}) do want(id, n) end
    end
    -- and what an alt needs to craft something for this character
    for who in pairs(RealmRequests()) do
        if who ~= me and Learn.HelpsWho(who, me) then
            local _, short = Plan(who)
            for id, n in pairs(short or {}) do want(id, n) end
        end
    end
    return toBuy, order
end

local function MakeShoppingList(order, toBuy)
    local api = ShoppingListAPI()
    if not api then return end
    local terms = {}
    for _, id in ipairs(order) do
        local name = ItemName(id)
        local ok, s = pcall(api.ConvertToSearchString, "JaseTools",
            { searchString = name, isExact = true, quantity = toBuy[id] })
        terms[#terms + 1] = (ok and type(s) == "string") and s or name
    end
    local ok, err = pcall(api.CreateShoppingList, "JaseTools", SHOP_LIST, terms)
    if ok then
        local ahOpen = (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (AuctionFrame and AuctionFrame:IsShown())
        Status(("Auctionator shopping list \"%s\" made with %d item(s)%s"):format(SHOP_LIST, #terms,
            ahOpen and " - Auctionator is searching it now." or ". Open it in Auctionator's Shopping tab at the auction house."))
    else
        Status("Auctionator couldn't make the list: " .. tostring(err))
    end
end

local function CrateRows(add, me)
    local results = CrateResults(me)
    if #results == 0 then return end
    add({ head = "Waylaid crates in your bags" })
    for _, e in ipairs(results) do
        local crate = e.crate
        if e.requested then
            add({ icon = crate.id, itemID = crate.id, noKeep = true,
                  text = "|cff" .. UI.ACCENT_HEX .. e.label .. "|r  |cff" .. UI.MUTED_HEX .. "planned - see the plan above|r" })
        else
            local text, wants = Describe(e.best)
            local button, enabled, action
            if wants then
                button, enabled, action = "Plan", true, function() RequestCrate(me, e) end
            elseif e.best and e.best.buy then
                -- Auctionator can search the auction house for what to buy
                local api = Auctionator and Auctionator.API and Auctionator.API.v1
                if api and api.MultiSearchExact then
                    local names = {}
                    if e.best.buy.make then
                        for _, p in ipairs(e.best.buy.parts) do names[#names + 1] = ItemName(p.id) end
                    else
                        names[1] = e.best.name
                    end
                    local ahOpen = (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (AuctionFrame and AuctionFrame:IsShown())
                    button, enabled = "Search", ahOpen and true or false
                    action = function()
                        if not ((AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (AuctionFrame and AuctionFrame:IsShown())) then
                            Status("Open the auction house first.")
                            return
                        end
                        pcall(api.MultiSearchExact, "JaseTools", names)
                    end
                end
            end
            add({ icon = crate.id, itemID = crate.id, noKeep = true, text = "|cff" .. UI.ACCENT_HEX .. e.label .. "|r  " .. text,
                  button = button, enabled = enabled, action = action })
            for _, c in ipairs(e.all or {}) do
                local total = c.mine + (c.make and c.make.bars or 0)
                for _, a in ipairs(c.alts) do total = total + a.n end
                local mark = c.short == 0 and "|cff" .. UI.GOOD .. "ok|r" or ("|cff" .. UI.MUTED_HEX .. (c.id and ("have " .. total) or "none seen") .. "|r")
                if c.short > 0 and c.buy then
                    mark = mark .. ("|cff" .. UI.MUTED_HEX .. " - buying the rest: %s%s|r"):format(Money(c.buy.cost), c.buy.make and " (as reagents)" or "")
                end
                add({ text = ("%d %s  %s"):format(c.n, c.name, mark), indent = true, muted = c.short > 0 })
            end
        end
    end
end

-- Crate tooltips: can I fill it, and from where.
local function CrateTooltip(tt, data)
    if tt ~= GameTooltip and tt ~= ItemRefTooltip then return end
    if not (JQ.IsEnabled(KEY) and JaseQoLDB and Alts.MyName()) then return end
    local id = data and data.id
    if not id and tt.GetItem then
        local _, link = tt:GetItem()
        id = link and tonumber(link:match("item:(%d+)"))
    end
    local cached = id and db and db.crates and db.crates[id]
    if not cached then return end
    local me = Alts.MyName()
    local pick
    for _, e in ipairs(CrateResults(me)) do
        if e.crate.id == id then pick = e; break end
    end
    if not pick then
        -- not in my bags: judge it on its own
        local used = CrateUsed(me)
        pick = { best = (BestBundle({ bundles = cached.bundles }, NameIndex(), used)) }
    end
    tt:AddLine(" ")
    if pick.requested then
        tt:AddLine("|cff" .. UI.ACCENT_HEX .. "JaseTools:|r planned from your alts - see the Plans page", UI.INK[1], UI.INK[2], UI.INK[3], true)
    else
        tt:AddLine("|cff" .. UI.ACCENT_HEX .. "JaseTools:|r " .. (Describe(pick.best)), UI.INK[1], UI.INK[2], UI.INK[3], true)
    end
    tt:Show()
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data) JQ.Try("crate tooltip", CrateTooltip, tt, data) end)
else
    for _, tt in ipairs({ GameTooltip, ItemRefTooltip }) do
        if tt then pcall(tt.HookScript, tt, "OnTooltipSetItem", function(self) JQ.Try("crate tooltip", CrateTooltip, self) end) end
    end
end

-------------------------------------------------------------------------------
--  Quest items: what the quests in the log still need, planned like a recipe's
--  materials (bank run, alts, make, buy). Items only a quest gives (quest
--  items, bind on pickup) can't come from alts or the auction house: left out.
-------------------------------------------------------------------------------
local ItemInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local function QuestOnly(id)
    local ok, _, _, _, _, _, _, _, _, _, _, _, classID, _, bindType = pcall(ItemInfoFn, id)
    if not ok then return false end
    return classID == 12 or bindType == 1 or bindType == 4
end

-- A material's ID by its name, from the list that comes with JaseTools (for a
-- quest item this account hasn't seen yet).
function Learn.MatID(name)
    if not Learn.matNames then
        Learn.matNames = {}
        for _, blob in ipairs(JQ.RECIPE_MATS or {}) do
            for id, mat in blob:gmatch("(%d+)\t%d*\t([^\n]*)\n") do Learn.matNames[mat:lower()] = tonumber(id) end
        end
    end
    return Learn.matNames[name:lower()]
end

-- { {quest, items = {{id, total, have}}, unknown = {names}}, ... }: quests with something still to collect
local function QuestPlanRows()
    if not (JQ.IsEnabled(QUEST_KEY) and JQ.QuestItemObjectives) then return {} end
    local idx = NameIndex()
    local byQuest, order = {}, {}
    for _, o in ipairs(JQ.QuestItemObjectives()) do
        if o.have < o.total then
            local q = byQuest[o.quest]
            if not q then
                q = { quest = o.quest, items = {}, unknown = {} }
                byQuest[o.quest], order[#order + 1] = q, q
            end
            local id = idx[o.name:lower()]
            if not id then
                local ok, _, link = pcall(ItemInfoFn, o.name)
                id = ok and link and tonumber(link:match("item:(%d+)")) or nil
            end
            if not id then id = Learn.MatID(o.name) end
            -- anything that can change hands: made by one of your characters, held
            -- by an alt or bought at the auction house. Quest items and bind on
            -- pickup drops can't be planned.
            if id and not QuestOnly(id) then
                q.items[#q.items + 1] = { id = id, total = o.total, have = o.have }
            elseif not id then
                q.unknown[#q.unknown + 1] = o.name
            end
        end
    end
    local out = {}
    for _, q in ipairs(order) do
        if #q.items > 0 then out[#out + 1] = q end
    end
    return out
end

local function PlanQuest(q)
    local list = {}
    for _, it in ipairs(q.items) do list[#list + 1] = { id = it.id, per = it.total } end
    if #list == 0 then return end
    PlanConfirm("Quest: " .. q.quest, list, 1, q.quest, nil, nil, function()
        if win and win:IsShown() then win:Refresh() end
    end)
end

-- Where to go next once this character has done its part of the plans: the
-- next alt with something to send (and where it is parked), or the character
-- whose mail is waiting. nil when no plan is open or nothing is left elsewhere.
function Learn.NextLogin()
    local me = Alts and Alts.MyName()
    if not (me and db and JQ.IsEnabled(KEY)) then return nil end
    local collect
    for recipient, r in pairs(RealmRequests()) do
        if next(r.items) then
            local ok, steps = pcall(Plan, recipient)
            for _, s in ipairs(ok and steps or {}) do
                if s.alt ~= me then
                    local where = Alts.WhereText(s.alt)
                    return ("log in on %s%s"):format(NameOf(s.alt), where and (" (" .. where .. ")") or "")
                end
            end
        elseif recipient ~= me and r.done and next(r.done) then
            collect = collect or ("log in on %s and collect the mail"):format(NameOf(recipient))
        elseif recipient ~= me and r.helper and next(r.helper) and #MakeLeft(recipient) > 0 then
            collect = collect or ("log in on %s and make what it's asked for"):format(NameOf(recipient))
        end
    end
    return collect
end

-------------------------------------------------------------------------------
--  Mats to trade: a recipe priced and planned for someone else to make (an
--  enchant) leaves its materials listed once the plan is over, with a button
--  that puts the right amounts in the trade window. What is traded comes off
--  the list, however it got into the window.
--  JaseQoLDB.altRequest.toTrade = {[realm] = {[character] = {[label] = {[id] = n}}}}
-------------------------------------------------------------------------------
do
    local TRADE_SLOTS = 6   -- (the seventh is the "will not be traded" slot)
    Learn.TRADE_EVENTS = { TRADE_SHOW = true, TRADE_CLOSED = true, TRADE_ACCEPT_UPDATE = true,
        TRADE_PLAYER_ITEM_CHANGED = true, TRADE_REQUEST_CANCEL = true, UI_INFO_MESSAGE = true }

    local function ListsOf(who, create)
        local realm = Alts and Alts.Realm()
        if not (db and who and realm and realm ~= "?") then return nil end
        db.toTrade = db.toTrade or {}
        local t = db.toTrade[realm]
        if not t then
            if not create then return nil end
            t = {}
            db.toTrade[realm] = t
        end
        if not t[who] and create then t[who] = {} end
        return t[who]
    end

    local function Redraw()
        if win and win:IsShown() then win:Refresh() end
        QueueMini()
    end

    local function Drop(who, label)
        local lists = ListsOf(who)
        if not lists then return end
        lists[label] = nil
        if not next(lists) then db.toTrade[Alts.Realm()][who] = nil end
    end

    -- A plan is over (not cancelled): its lists stay, as what to hand over.
    function Learn.KeepTrade(who, trade)
        if not (trade and next(trade)) then return end
        local lists = ListsOf(who, true)
        if not lists then return end
        for label, mats in pairs(trade) do
            if type(mats) == "table" and next(mats) then lists[label] = mats end
        end
    end

    -- A recipe was planned with nobody here to make it: what it takes, in all.
    -- It rides on the plan (r.trade) until the plan is over; with no plan
    -- (everything is in the bags already) it is listed straight away.
    function Learn.PlanTrade(who, label, list, crafts)
        local mats = {}
        for _, m in ipairs(list or {}) do
            if m.id and (m.per or 0) > 0 then mats[m.id] = (mats[m.id] or 0) + m.per * (crafts or 1) end
        end
        if not next(mats) then return end
        Drop(who, label)
        local r = RequestOf(who)
        if r then
            r.trade = r.trade or {}
            r.trade[label] = mats
        else
            Learn.KeepTrade(who, { [label] = mats })
        end
    end

    local function Title(label) return (label:gsub("^Recipe: ", "")) end

    local function SortedIDs(mats)
        local ids = {}
        for id in pairs(mats) do ids[#ids + 1] = id end
        table.sort(ids, function(a, b)
            local na, nb = UI.ItemNameQuality(a), UI.ItemNameQuality(b)
            if na ~= nb then return na < nb end
            return a < b
        end)
        return ids
    end

    local function TradeOpen() return TradeFrame ~= nil and TradeFrame:IsShown() and true or false end

    -- What I have put in the trade window: {[id] = n}, and the empty slots.
    local function Offer()
        local t, free = {}, {}
        for i = 1, TRADE_SLOTS do
            local link = GetTradePlayerItemLink and GetTradePlayerItemLink(i)
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            if id then
                local n = 1
                if GetTradePlayerItemInfo then
                    local _, _, q = GetTradePlayerItemInfo(i)
                    if type(q) == "number" and q > 0 then n = q end
                end
                t[id] = (t[id] or 0) + n
            elseif not link then
                free[#free + 1] = i
            end
        end
        return t, free
    end

    -- Is my side of the window this list and nothing else, in the right amounts?
    -- Returns exact (true: all of it, nothing more), wrong = { what must come
    -- out }, missing = { what is still to go in }.
    local function Check(mats, inTrade)
        local wrong, missing = {}, {}
        local ids = {}
        for id in pairs(inTrade) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local n, want = inTrade[id], mats[id] or 0
            if want == 0 then
                wrong[#wrong + 1] = ItemText(id, n) .. " (not for this)"
            elseif n > want then
                wrong[#wrong + 1] = ItemText(id, n - want) .. " too many"
            end
        end
        for _, id in ipairs(SortedIDs(mats)) do
            local left = mats[id] - (inTrade[id] or 0)
            if left > 0 then missing[#missing + 1] = ItemText(id, left) end
        end
        return #wrong == 0 and #missing == 0, wrong, missing
    end

    -- Once the items have landed in the window: say whether it is right.
    local function Verify(label)
        local lists = ListsOf(Alts.MyName())
        local mats = lists and lists[label]
        if not (mats and TradeOpen()) then return end
        local exact, wrong, missing = Check(mats, (Offer()))
        if exact then
            Status(("Checked: the trade window has exactly the mats for %s."):format(Title(label)))
        elseif #wrong > 0 then
            Status(("Don't accept yet. Take out of the trade window: %s."):format(table.concat(wrong, ", ")))
        else
            Status(("Checked: only mats for %s are in the trade window. Still to go in: %s."):format(Title(label), table.concat(missing, ", ")))
        end
        Redraw()
    end

    -- Put what one list still needs into the trade window: whole stacks where
    -- they fit, a split stack for the rest. What is in the window already counts.
    function Learn.FillTrade(label)
        local me = Alts.MyName()
        local lists = ListsOf(me)
        local mats = lists and lists[label]
        if not mats then return end
        if not TradeOpen() then Status("Open a trade first.") return end
        if not (ClickTradeButton and C and C.PickupContainerItem and C.SplitContainerItem and ClearCursor) then
            Status("This version of the game doesn't let an addon fill the trade window.")
            return
        end
        local inTrade, free = Offer()
        -- (nothing is added to a window that has the wrong things in it)
        local _, wrong = Check(mats, inTrade)
        if #wrong > 0 then
            Status(("Take out of the trade window first: %s."):format(table.concat(wrong, ", ")))
            return
        end
        local stacks, short, full = 0, {}, false
        ClearCursor()
        for _, id in ipairs(SortedIDs(mats)) do
            local need = mats[id] - (inTrade[id] or 0)
            for _, bag in ipairs(Alts.BagIDs()) do
                if need <= 0 or full then break end
                for slot = 1, NumSlots(bag) do
                    if need <= 0 then break end
                    local i = Info(bag, slot)
                    if i and i.itemID == id and not i.isBound and not i.isLocked then
                        local to = table.remove(free, 1)
                        if not to then full = true; break end
                        local n = i.stackCount or 1
                        if n <= need then
                            C.PickupContainerItem(bag, slot)
                        else
                            C.SplitContainerItem(bag, slot, need)
                            n = need
                        end
                        ClickTradeButton(to)
                        ClearCursor()
                        need, stacks = need - n, stacks + 1
                    end
                end
            end
            if need > 0 and not full then short[#short + 1] = ItemText(id, need) end
        end
        local msg
        if stacks > 0 then
            msg = ("Put %d stack%s in the trade window."):format(stacks, stacks == 1 and "" or "s")
        elseif not full and #short == 0 then
            msg = "It's all in the trade window already."
        else
            msg = "Nothing was put in the trade window."
        end
        if full then msg = msg .. " The window is full: make this trade, then fill again for the rest." end
        if #short > 0 then msg = msg .. " Not in your bags: " .. table.concat(short, ", ") .. "." end
        Status(msg)
        if C_Timer and C_Timer.After then
            C_Timer.After(0.7, function() JQ.Try("requests: checking the trade", Verify, label) end)
        end
    end

    -- A trade went through: what was in my side of the window comes off the lists.
    local function Traded(given)
        local me = Alts.MyName()
        local lists = ListsOf(me)
        if not (lists and next(lists)) then return end
        local labels = {}
        for label in pairs(lists) do labels[#labels + 1] = label end
        table.sort(labels)
        for _, label in ipairs(labels) do
            local mats, took = lists[label], false
            for id, n in pairs(given) do
                local take = math.min(mats[id] or 0, n)
                if take > 0 then
                    mats[id] = mats[id] - take
                    if mats[id] <= 0 then mats[id] = nil end
                    given[id] = n - take
                    took = true
                end
            end
            if took then
                if not next(mats) then
                    Drop(me, label)
                    JQ.Print(("Traded everything for %s."):format(Title(label)))
                else
                    local parts = {}
                    for _, id in ipairs(SortedIDs(mats)) do parts[#parts + 1] = ItemText(id, mats[id]) end
                    JQ.Print(("Still to trade for %s: %s."):format(Title(label), table.concat(parts, ", ")))
                end
            end
        end
    end

    local offered   -- {[id] = n}: my side of the window as last seen
    function Learn.TradeEvent(event, a, b)
        if event == "UI_INFO_MESSAGE" then
            local done = ERR_TRADE_COMPLETE ~= nil and (a == ERR_TRADE_COMPLETE or b == ERR_TRADE_COMPLETE)
            local off = ERR_TRADE_CANCELLED ~= nil and (a == ERR_TRADE_CANCELLED or b == ERR_TRADE_CANCELLED)
            if not (done or off) then return end
            if done and offered then Traded(offered) end
            offered = nil
        elseif event == "TRADE_SHOW" or event == "TRADE_REQUEST_CANCEL" then
            offered = nil
        elseif event == "TRADE_PLAYER_ITEM_CHANGED" or event == "TRADE_ACCEPT_UPDATE" then
            offered = Offer()
        end
        Redraw()
    end

    -- The list this trade is about: the one the window has something of, else the first.
    local function Active(lists, inTrade)
        local labels = {}
        for label in pairs(lists) do labels[#labels + 1] = label end
        table.sort(labels)
        for _, label in ipairs(labels) do
            for id in pairs(inTrade) do
                if lists[label][id] then return label, labels end
            end
        end
        return labels[1], labels
    end

    -- For the plan popout while a trade is open: the lists, as its lines (nil: none).
    function Learn.TradeLines()
        if not TradeOpen() then return nil end
        local me = Alts.MyName()
        local lists = ListsOf(me)
        if not (lists and next(lists)) then return nil end
        local bags = Holdings(me)
        local inTrade = Offer()
        local active, labels = Active(lists, inTrade)
        local lines = {}
        for _, label in ipairs(labels) do
            local mats = lists[label]
            lines[#lines + 1] = { head = true, text = "To trade for " .. Title(label) }
            for _, id in ipairs(SortedIDs(mats)) do
                local n, have = mats[id], bags[id] or 0
                local there = label == active and (inTrade[id] or 0) or 0
                local tag
                if there > n then
                    tag = ("|cff" .. UI.BAD .. "%d too many|r"):format(there - n)
                elseif there == n then
                    tag = "|cff" .. UI.GOOD .. "in the trade|r"
                elseif have + there >= n then
                    tag = ("in bags %d"):format(have)
                else
                    tag = ("|cff" .. UI.WARN .. "in bags %d|r"):format(have)
                end
                lines[#lines + 1] = { item = id, text = ItemText(id, n), tag = tag, now = true, sub = true }
            end
            if label == active and next(inTrade) then
                local exact, wrong, missing = Check(mats, inTrade)
                lines[#lines + 1] = { now = true, sub = true,
                    text = exact and ("|cff" .. UI.GOOD .. "The trade window has exactly these mats.|r")
                        or #wrong > 0 and ("|cff" .. UI.BAD .. "Take out of the trade window: " .. table.concat(wrong, ", ") .. "|r")
                        or ("|cff" .. UI.WARN .. "Still to go in: " .. table.concat(missing, ", ") .. "|r") }
            end
        end
        return lines
    end

    -- And its button: { label, run, can it be pressed, nil, why not }.
    function Learn.TradeStep()
        local lists = ListsOf(Alts.MyName())
        if not (lists and next(lists) and TradeOpen()) then return nil end
        local label = Active(lists, (Offer()))
        local exact, wrong = Check(lists[label], (Offer()))
        return { "Fill trade", function() Learn.FillTrade(label) end, not exact and #wrong == 0, nil,
            exact and "The trade window already has exactly these mats."
                or ("Take out of the trade window first: " .. table.concat(wrong, ", ") .. ".") }
    end

    function Learn.TradeRows(add)
        local me = Alts.MyName()
        local lists = ListsOf(me)
        if not (lists and next(lists)) then return end
        local open = TradeOpen()
        local bags = Holdings(me)
        local inTrade = open and (Offer()) or {}
        local active, labels = Active(lists, inTrade)
        add({ head = "Mats to trade" })
        for _, label in ipairs(labels) do
            local mats = lists[label]
            add({ text = "|cff" .. UI.ACCENT_HEX .. Title(label) .. "|r", indent = true, button = "Fill trade", enabled = open,
                  why = "Open a trade with whoever is making it first.",
                  action = function() Learn.FillTrade(label) end })
            for _, id in ipairs(SortedIDs(mats)) do
                local n, have = mats[id], bags[id] or 0
                local there = label == active and (inTrade[id] or 0) or 0
                local note
                if there > n then
                    note = ("|cff" .. UI.BAD .. "%d too many in the trade window|r"):format(there - n)
                elseif there == n then
                    note = "|cff" .. UI.GOOD .. "in the trade window|r"
                elseif have + there >= n then
                    note = ("|cff" .. UI.MUTED_HEX .. "in your bags: %d|r"):format(have)
                else
                    note = ("|cff" .. UI.WARN .. "in your bags: %d|r"):format(have)
                end
                add({ icon = id, indent = 2, text = ItemText(id, n) .. "  " .. note })
            end
            if open and label == active then
                local exact, wrong, missing = Check(mats, inTrade)
                if next(inTrade) then
                    add({ indent = 2, text = exact and ("|cff" .. UI.GOOD .. "The trade window has exactly these mats.|r")
                        or #wrong > 0 and ("|cff" .. UI.BAD .. "Take out of the trade window: " .. table.concat(wrong, ", ") .. "|r")
                        or ("|cff" .. UI.WARN .. "Still to go in: " .. table.concat(missing, ", ") .. "|r") })
                end
            end
            add({ text = "Handed over another way, or not needed any more?", muted = true, indent = 2,
                  button = "Remove", enabled = true,
                  action = function() Drop(me, label); Redraw() end })
        end
    end
end

local function Rows()
    local rows = {}
    local stats = {}   -- (the figures across the top of the page: counted as the lines are built)
    local function add(r) rows[#rows + 1] = r end
    local me = Alts.MyName()

    -- A recipe being priced (the search box): what it was looked up for, so first.
    JQ.Try("requests: recipe prices", Learn.PriceRows, add)

    -- Finished plans for something someone else makes: what to hand over.
    JQ.Try("requests: mats to trade", Learn.TradeRows, add)

    -- A sell plan (Market > Mats > Plan sales): what's left to post, and Post next.
    if JQ.Market and JQ.Market.SellRows then JQ.Try("requests: sell plan", JQ.Market.SellRows, add) end

    -- Jobs for this character first: that's what to do right now.
    local jobs = MyJobs()
    stats.jobs = #jobs
    if #jobs > 0 then
        add({ head = "Job for this character" })
        for _, j in ipairs(jobs) do
            local fromBank, fromMail, list = 0, 0, {}
            for id, e in pairs(j.items) do
                fromBank = fromBank + (e.bank or 0)
                fromMail = fromMail + (e.mail or 0)
                list[#list + 1] = { id = id, n = (e.bags or 0) + (e.bank or 0) + (e.mail or 0), bank = e.bank or 0, mail = e.mail or 0 }
            end
            table.sort(list, function(a, b) return UI.ItemNameQuality(a.id) < UI.ItemNameQuality(b.id) end)
            add({ text = "For " .. NameOf(j.to) .. ":", muted = true })
            for _, it in ipairs(list) do
                local where = {}
                if it.bank > 0 then where[#where + 1] = it.bank .. " from bank" end
                if it.mail > 0 then where[#where + 1] = it.mail .. " from your mail" end
                add({ icon = it.id, text = ItemText(it.id, it.n) .. (#where > 0 and ("  |cff" .. UI.MUTED_HEX .. "(" .. table.concat(where, ", ") .. ")|r") or ""), indent = true })
            end
            if fromBank > 0 then
                add({ step = "1. At a bank: take what's needed out", button = "Take from bank",
                      enabled = Alts.IsBankOpen(), why = "Open your bank first.", action = PullFromBank })
            end
            add({ step = (fromBank > 0 and "2" or "1") .. ". At a mailbox: " .. (fromMail > 0 and "take the items out of your mail, then " or "") .. "send to " .. NameOf(j.to), button = "Send",
                  enabled = mailOpen and not job, why = "Open a mailbox first.", action = function() StartSend(j.to) end })
        end
    end

    -- This character's plan as a whole: what it's for, what to do next, and a
    -- way to drop all of it. Its parts follow in the order they are done: your
    -- own bank and mail, what alts send, what to buy, what to make.
    local plan = RequestOf(me)
    local planRow, nextRow, nextUp   -- (the "Next:" line is filled in once the parts below are known)
    if plan then
        add({ head = "Your plan" })
        local what = (plan.recipes and #plan.recipes > 0) and table.concat(plan.recipes, ", ") or "Planned items"
        planRow = { text = what, indent = true, button = "Cancel plan", enabled = true,
              action = function() CancelPlan("Plan cancelled.") end }
        add(planRow)
        nextRow = { text = "", indent = true }   -- (its own line: a long plan name never cuts it off)
        add(nextRow)
        -- the popout was closed with its x: a way to get it back
        if Learn.MiniHidden and Learn.MiniHidden() then
            add({ text = "The plan popout is hidden.", muted = true, indent = true, button = "Show popout", enabled = true,
                  action = function() QueueMini(true) end })
        end
    elseif CanUndoCancel() then
        add({ head = "Your plan" })
        add({ text = "Plan cancelled.", indent = true, button = "Undo cancel", enabled = true, action = UndoCancel })
    end

    -- This character's own bank run: what its requests need from its own bank or mail.
    local ownRun = OwnFetch(me)
    if #ownRun > 0 then
        nextUp = nextUp or "take what you have out of your bank and mail"
        add({ head = "From your own bank and mail" })
        local anyBank = false
        for _, e in ipairs(ownRun) do
            local where = {}
            if e.bank > 0 then where[#where + 1] = e.bank .. " in your bank"; anyBank = true end
            if e.mail > 0 then where[#where + 1] = e.mail .. " in your mail" end
            add({ icon = e.id, indent = true,
                  text = ItemText(e.id, e.bank + e.mail) .. "  |cff" .. UI.MUTED_HEX .. "(" .. table.concat(where, ", ") .. ")|r" })
        end
        if anyBank then
            add({ step = "At a bank: take them out", button = "Take from bank",
                  enabled = Alts.IsBankOpen(), why = "Open your bank first.", action = PullFromBank })
        end
    end

    -- What's to make, and the suggestions (quests, crates), come after the
    -- rest of the plan: see the end of this function.
    local function LaterRows()
    local toMake = MakeLeft(me)
    stats.make = #toMake
    if #toMake > 0 then
        if not nextUp then
            nextUp = "make what the plan needs"
            if nextRow then nextRow.making = true end
        end
        add({ head = "To make on this character" })
        -- one Make button, on the step the craft order is at (parts first)
        local nx = NextMake(me)
        for _, m in ipairs(toMake) do
            local first = nx and nx.id == m.id
            local other = Learn.OtherMaker(m.id, me)
            add({ icon = m.id, indent = true, text = ItemText(m.id, m.n) .. (other ~= nil and ("  |cff" .. UI.BAD .. "(%s)|r"):format(
                    other and "this character can't make it: " .. NameOf(other) .. " can" or "this character can't make it")
                or m.goal and "  |cff" .. UI.MUTED_HEX .. "(what the plan is for)|r"
                or "  |cff" .. UI.MUTED_HEX .. "(once the materials are in your bags)|r"),
                button = first and "Make" or nil, enabled = first and not InCombatLockdown(), why = "You can't craft in combat.",
                prep = first and function() JQ.Requests.MakePrepare(m.id) end or nil,
                action = first and function() StartChain(m) end or nil })
        end
    end

    -- Items the quests in the log still need: one Plan button a quest.
    local quests = QuestPlanRows()
    if #quests > 0 then
        stats.quests, stats.questCost = #quests, 0
        add({ head = "Items your quests need" })
        local planned = {}
        for _, label in ipairs((plan and plan.recipes) or {}) do planned[label] = true end
        for _, q in ipairs(quests) do
            local cost, priced = 0, 0
            for _, it in ipairs(q.items) do
                local c = CostToBuy(it.id, it.total - it.have)
                if c then cost, priced = cost + c, priced + 1 end
            end
            stats.questCost = stats.questCost + cost
            local about = priced > 0 and ("about %s to buy%s"):format(Money(cost),
                priced < #q.items and (" (%d without a price)"):format(#q.items - priced) or "") or ""
            add({ text = ("|cff" .. UI.ACCENT_HEX .. "%s|r  |cff" .. UI.MUTED_HEX .. "%s|r"):format(q.quest, about), indent = true,
                  button = #q.items > 0 and (planned["Quest: " .. q.quest] and "Plan again" or "Plan") or nil,
                  enabled = #q.items > 0, action = function() PlanQuest(q) end })
            -- an item a line: how many you have of how many
            for _, it in ipairs(q.items) do
                add({ icon = it.id, indent = 2, muted = true, text = ("%d/%d %s"):format(it.have, it.total, ItemName(it.id)) })
            end
            if #q.unknown > 0 then
                add({ text = "Not seen yet (open your bags or search the auction house for it once): " .. table.concat(q.unknown, ", "),
                      muted = true, indent = 2 })
            end
        end
    end

    -- Waylaid crates in my bags: can they be filled, and from whom.
    CrateRows(add, me)
    end   -- LaterRows

    -- My requests, and the plan for them.
    local mine = RequestOf(me)
    -- Remove on an item's row: it comes off the plan (whoever was to send it).
    local function RemoveItem(id)
        return function()
            if not mine then return end
            mine.items[id] = nil
            for i = #(mine.crates or {}), 1, -1 do
                if mine.crates[i].id == id then table.remove(mine.crates, i) end
            end
            Tidy(me)
            Learn.SweepHelp()
            if win then win:Refresh() end
            QueueMini()
        end
    end
    if mine and next(mine.items) then
        local steps, short, coming = Plan(me)
        stats.alts = steps and #steps or 0
        -- one list: under each alt, what it sends (with Remove, and how many
        -- each alt keeps: right-click a row to change that)
        add({ head = "From your alts" })
        if (not steps or #steps == 0) and next(short or {}) then
            add({ text = "None of your alts on this faction has these (as far as JaseTools has seen): they are on the shopping list below.", muted = true, indent = true })
        end
        -- an item a line, under the alt that has it
        local function byName(a, b) return UI.ItemNameQuality(a.id) < UI.ItemNameQuality(b.id) end
        for n, s in ipairs(steps or {}) do
            if n == 1 then nextUp = nextUp or ("log in on " .. NameOf(s.alt) .. " to send its part") end
            local where = Alts.WhereText(s.alt)
            add({ step = ("%d. Log in on %s%s"):format(n, NameOf(s.alt),
                where and ("  |cff" .. UI.MUTED_HEX .. where .. (s.town and " (bank town)" or " - not in a bank town") .. "|r") or "  |cff" .. UI.MUTED_HEX .. "location not known yet|r") })
            local list = {}
            for id, e in pairs(s.items) do
                local parts = {}
                if (e.bank or 0) > 0 then parts[#parts + 1] = e.bank .. " in the bank" end
                if (e.bags or 0) > 0 then parts[#parts + 1] = e.bags .. " in bags" end
                if (e.mail or 0) > 0 then parts[#parts + 1] = e.mail .. " in their mail" end
                local total = (e.bank or 0) + (e.bags or 0) + (e.mail or 0)
                if total > 0 then list[#list + 1] = { id = id, n = total, where = table.concat(parts, ", ") } end
            end
            table.sort(list, byName)
            for _, it in ipairs(list) do
                local e = mine.items[it.id]
                local sent = e and (e.sent or 0) or 0
                add({ icon = it.id, itemID = it.id, indent = true,
                      text = ItemText(it.id, it.n) .. "  |cff" .. UI.MUTED_HEX .. "(" .. it.where .. ")"
                          .. (sent > 0 and ("  %d of %d sent already"):format(sent, e.need or sent) or "")
                          .. ("  keep %d on alts|r"):format(Keep(it.id)),
                      button = "Remove", enabled = true, action = RemoveItem(it.id) })
            end
            add({ text = "Then at a mailbox: send to " .. NameOf(me), indent = true, muted = true })
        end
        -- what an alt makes for this character
        local made = {}
        for id, c in pairs(coming or {}) do made[#made + 1] = { id = id, n = c.n, who = c.who } end
        table.sort(made, byName)
        for _, c in ipairs(made) do
            nextUp = nextUp or ("log in on " .. NameOf(c.who) .. " to make its part and send it")
            add({ icon = c.id, itemID = c.id, indent = true,
                  text = ItemText(c.id, c.n) .. ("  %s |cff"):format(NameOf(c.who)) .. UI.MUTED_HEX .. "makes it and sends it|r",
                  button = "Remove", enabled = true, action = RemoveItem(c.id) })
        end
        -- (what no alt has is listed once, just below: the shopping list)
    end

    if mine and not next(mine.items) and mine.done and next(mine.done) then
        nextUp = nextUp or "collect what was sent from a mailbox"
        add({ head = "Sent by your alts" })
        add({ text = "Everything has been sent. Collect it from a mailbox.", indent = true })
    end

    -- Everything the plan says to buy, as one Auctionator shopping list.
    local toBuy, order = BuyList(me)
    if #order > 0 then
        nextUp = nextUp or "buy the rest on the auction house"
        add({ head = "Not on your alts: buy on the auction house, or farm" })
        -- by item type (Leather, Metal & Stone...), an item a line with its price
        local groups, gorder = {}, {}
        local total, unpriced, from = 0, 0, nil
        for _, id in ipairs(order) do
            local ok, _, _, _, _, _, itemType = pcall(ItemInfoFn, id)
            local kind = (ok and itemType) or "Other"
            if not groups[kind] then groups[kind] = {}; gorder[#gorder + 1] = kind end
            local c, _, src, age = CostToBuy(id, toBuy[id])
            if c then total = total + c else unpriced = unpriced + 1 end
            if src then from = FromScan(src, age) end
            -- (Remove: only on what the plan asked your alts for; the shopping for a crate has none)
            local asked = mine and mine.items[id] ~= nil
            groups[kind][#groups[kind] + 1] = { icon = id, indent = 2,
                text = ItemText(id, toBuy[id]) .. (c and ("  |cff" .. UI.MUTED_HEX .. Money(c) .. "|r") or "  |cff" .. UI.MUTED_HEX .. "no price yet|r"),
                button = asked and "Remove" or nil, enabled = asked, action = asked and RemoveItem(id) or nil }
        end
        stats.buy, stats.cost = #order, total
        table.sort(gorder)
        for _, kind in ipairs(gorder) do
            add({ text = ("|cff" .. UI.ACCENT_HEX .. "%s|r"):format(kind), indent = true })
            for _, r in ipairs(groups[kind]) do add(r) end
        end
        local can = ShoppingListAPI() ~= nil
        add({ text = (total > 0 and ("About %s in all"):format(Money(total)) or "No prices yet")
                .. (unpriced > 0 and total > 0 and (", %d without a price"):format(unpriced) or "")
                .. (from and ("  |cff" .. UI.MUTED_HEX .. "(prices: %s)|r"):format(from) or ""), indent = true,
              button = can and "Shopping list" or nil, enabled = can,
              action = can and function() MakeShoppingList(order, toBuy) end or nil })
        if not can then
            add({ text = "With Auctionator installed, this becomes a shopping list in one click.", muted = true, indent = true })
        end
    end

    -- What the plan needs from a vendor (never requested, never on the auction list).
    local vend = VendorLeft(me)
    if #vend > 0 then
        nextUp = nextUp or "buy what a vendor sells"
        add({ head = "Buy from a vendor" })
        for _, v in ipairs(vend) do add({ icon = v.id, indent = true, text = ItemText(v.id, v.n) }) end
    end

    -- Last in the plan: what to make. Then the suggestions (quests, crates).
    LaterRows()
    -- The "Next:" line, with the same button the plan popout shows when the
    -- step can be done on this character. When something has to happen
    -- elsewhere first (an alt to log in on, mail to collect), it says that instead.
    if nextRow then
        local ok, pick = pcall(Learn.NextStep)
        if not ok then pick = nil end
        if pick and (pick.make or pick.done) and nextUp and not nextRow.making then pick = nil end
        if pick then
            nextRow.text = "|cff" .. UI.ACCENT_HEX .. "Next:|r " .. (pick.say or pick[1]) .. "."
            nextRow.button, nextRow.enabled, nextRow.why = pick.short or pick[1], pick[3] and true or false, pick[5]
            nextRow.action, nextRow.prep = pick[2], pick[4]
        elseif nextUp then
            nextRow.text = "|cff" .. UI.ACCENT_HEX .. "Next:|r " .. nextUp .. "."
        else
            for i, r in ipairs(rows) do
                if r == nextRow then table.remove(rows, i); break end
            end
        end
    end

    -- Requests other characters have made (as information).
    for recipient, r in pairs(RealmRequests()) do
        if recipient ~= me and next(r.items) then
            local placed = false
            for _, j in ipairs(jobs) do if j.to == recipient then placed = true end end
            if not placed then
                local n = 0
                for _ in pairs(r.items) do n = n + 1 end
                add({ text = NameOf(recipient) .. ("  |cff" .. UI.MUTED_HEX .. "has a plan for %d %s; this character has none of them.|r"):format(n, n == 1 and "item" or "items"), muted = true })
            end
        end
    end
    if #rows == 0 then
        add({ text = "No plan yet.", muted = true })
        add({ text = "To make one: open a profession window, pick a recipe and press Plan.", muted = true })
        add({ text = "To price a recipe first: type its name in the box above.", muted = true })
    end
    return rows, stats
end

local AskKeep   -- forward (defined with the prompt below)

-------------------------------------------------------------------------------
--  Fill crate: one click fills the next crate you can fill from your bags.
--  Using an item needs a real click on a secure button, and a secure button
--  can't be touched in combat: so it isn't part of the Requests window (which
--  must stay free to open and close in a fight) but floats over a spot in it.
-------------------------------------------------------------------------------
local fillBtn

-- Crates whose pick is all in my bags right now (nothing to make, fetch or wait for).
local function FillableCrates(me)
    local out, seen = {}, {}
    for _, e in ipairs(CrateResults(me)) do
        local b = e.best
        if not e.requested and b and b.short == 0 and #b.alts == 0 and not b.make
            and (b.fromMail or 0) == 0 and (b.fromBank or 0) == 0 then
            local key = e.crate.bag .. ":" .. e.crate.slot
            if not seen[key] then
                seen[key] = true
                out[#out + 1] = e.crate
            end
        end
    end
    return out
end

local function PlaceFill()
    if not (fillBtn and win and win.fillSpot) or InCombatLockdown() then return end
    local x, y = win.fillSpot:GetLeft(), win.fillSpot:GetTop()
    if not (x and y) or (x == fillBtn.x and y == fillBtn.y) then return end
    fillBtn.x, fillBtn.y = x, y
    fillBtn:ClearAllPoints()
    fillBtn:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
end

local function SyncFill()
    if InCombatLockdown() then return end   -- again when the fight ends
    local me = Alts and Alts.MyName()
    -- (IsVisible, not IsShown: the page still counts as shown when the JaseTools window
    -- around it is closed, and the button floats on the screen, not in the window)
    local crates = (me and win and win:IsVisible() and JQ.IsEnabled(KEY)) and FillableCrates(me) or {}
    if #crates == 0 then
        if fillBtn then fillBtn:Hide() end
        return
    end
    if not fillBtn then
        fillBtn = CreateFrame("Button", "JaseQoLFillCrate", UIParent, "SecureActionButtonTemplate")
        fillBtn:SetSize(150, 20)
        fillBtn:SetFrameStrata("HIGH")
        fillBtn:RegisterForClicks("AnyUp", "AnyDown")
        fillBtn:SetAttribute("type", "macro")
        -- (a secure button, so not a UI.Button: drawn like one, a solid block, brighter under the mouse)
        UI.Fill(fillBtn, UI.RGB(UI.RULE, 1))
        UI.Fill(fillBtn, UI.ACCENT[1], UI.ACCENT[2], UI.ACCENT[3], 0.28, "HIGHLIGHT")
        fillBtn.text = UI.Text(fillBtn, 11, nil, nil, nil, "CENTER")
        fillBtn.text:SetPoint("CENTER")
        fillBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText("Fill crate", UI.INK[1], UI.INK[2], UI.INK[3])
            GameTooltip:AddLine("Uses the next waylaid crate you can fill from your bags, one per click.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
            if self.crateName then GameTooltip:AddLine("Next: " .. self.crateName, UI.ACCENT[1], UI.ACCENT[2], UI.ACCENT[3], true) end
            GameTooltip:Show()
        end)
        fillBtn:SetScript("OnLeave", UI.HideTip)
    end
    local c = crates[1]
    fillBtn.crateName = c.name
    fillBtn:SetAttribute("macrotext", ("/use %d %d"):format(c.bag, c.slot))
    fillBtn.text:SetText(#crates > 1 and ("Fill crate (%d to fill)"):format(#crates) or "Fill crate")
    PlaceFill()
    fillBtn:Show()
end

local function Build()
    db.win = db.win or {}
    win = JQ.Hub.Page("requests", "JaseQoLRequests", "Plans")
    win.fillSpot = CreateFrame("Frame", nil, win)   -- where the Fill crate button sits
    win.fillSpot:SetSize(150, 20)
    win.fillSpot:SetPoint("TOPRIGHT", -12, -30)
    -- (two lines: a long message wraps instead of being cut off)
    win.status = UI.Text(win, 11, UI.Accent())
    win.status:SetPoint("TOPLEFT", 12, -23)
    win.status:SetPoint("RIGHT", win.fillSpot, "LEFT", -8, 0)
    win.status:SetWordWrap(true)
    win.status:SetJustifyV("TOP")
    if win.status.SetMaxLines then win.status:SetMaxLines(2) end
    -- the plan's figures, large, across the top
    win.figures = UI.Figures(win, 12, -54, 5)
    local below = UI.FIGURES_H + 8   -- (everything under the figures sits this much lower)
    -- price a recipe: its name (part of it) and how many crafts
    win.find = UI.SearchBox(win, "Price a recipe: type its name (Thorium Bar...)", function()
        Learn.priceFind.pick = nil
        win:Refresh()
    end)
    win.find:SetPoint("TOPLEFT", 10, -54 - below)
    win.find:SetWidth(340)
    win.count = CreateFrame("EditBox", nil, win)
    win.count:SetSize(44, 20)
    win.count:SetAutoFocus(false)
    win.count:SetNumeric(true)
    win.count:SetMaxLetters(4)
    win.count:SetJustifyH("CENTER")
    UI.SetFont(win.count, 12)
    UI.Rule(win.count, "BOTTOM"):SetColorTexture(UI.RGB(UI.MUTED, 0.7))   -- no box: an underline
    win.count:SetText("1")
    win.count:SetPoint("LEFT", win.find, "RIGHT", 6, 0)
    win.count:SetScript("OnEnterPressed", win.count.ClearFocus)
    win.count:SetScript("OnEscapePressed", win.count.ClearFocus)
    win.count:SetScript("OnTextChanged", function(_, user)
        if user then win:Refresh() end
    end)
    local craftsLabel = UI.Text(win, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    craftsLabel:SetPoint("LEFT", win.count, "RIGHT", 6, 0)
    craftsLabel:SetText("crafts")
    Learn.priceFind.box, Learn.priceFind.countBox = win.find, win.count
    local panel = UI.Panel(win)
    panel:SetPoint("TOPLEFT", 10, -80 - below)
    panel:SetPoint("BOTTOMRIGHT", -10, 10)
    win.list = UI.List(panel, ROW_H, function(L)
        local row = CreateFrame("Button", nil, L)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        UI.Hover(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.btn = UI.Button(row, "", 110, 20)
        row.btn:SetPoint("RIGHT", -6, 0)
        row.btn:SetScript("OnClick", function(self)
            local d = self.row.data
            if d and d.action then d.action() end
            if win:IsShown() then win:Refresh() end
        end)
        row.btn.row = row
        -- a step that must be readied on the press itself (Make: the right recipe open)
        row.btn:HookScript("OnMouseDown", function(self, button)
            -- (no redraw between the press and the release: the click must land on the row it was aimed at)
            if button == "LeftButton" then win.pressing = true end
            local d = self.row.data
            if d and d.prep and d.enabled and button == "LeftButton" then JQ.Try("requests: ready a step", d.prep) end
        end)
        -- a greyed button says what it is waiting for
        row.btn:HookScript("OnEnter", function(self)
            local d = self.row.data
            if d and d.why and not d.enabled then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(d.why, UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3], 1, true)
                GameTooltip:Show()
            end
        end)
        row.btn:HookScript("OnLeave", UI.HideTip)
        row.text = UI.Text(row, 12)
        row.text:SetPoint("RIGHT", row.btn, "LEFT", -8, 0)
        -- the item's tooltip; a line too long for the window shows in full
        row:SetScript("OnEnter", function(self)
            local d = self.data
            if self.itemID then
                UI.ItemEnter(self)
                -- (cut short by the window: the whole line under the item's own tooltip)
                if d and d.text and self.text.IsTruncated and self.text:IsTruncated() and GameTooltip:IsOwned(self) then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine(d.text, UI.INK[1], UI.INK[2], UI.INK[3], true)
                    GameTooltip:Show()
                end
                -- a material: how many each alt keeps back, and how to change it
                if d and d.itemID and not d.noKeep and GameTooltip:IsOwned(self) then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine(("Each alt keeps %d of these. Right-click to change that."):format(Keep(d.itemID)), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
                    GameTooltip:Show()
                end
            elseif d and d.spell then
                -- an enchant: what it gives
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                local ok = GameTooltip.SetSpellByID and pcall(GameTooltip.SetSpellByID, GameTooltip, d.spell)
                if not ok then ok = pcall(GameTooltip.SetHyperlink, GameTooltip, "spell:" .. d.spell) end
                if ok and GameTooltip:NumLines() > 0 then GameTooltip:Show() else GameTooltip:Hide() end
            elseif d and self.text.IsTruncated and self.text:IsTruncated() then
                GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
                GameTooltip:SetText(d.head or d.step or d.text or "", UI.INK[1], UI.INK[2], UI.INK[3], 1, true)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", UI.HideTip)
        row:SetScript("OnClick", function(self, mouse)
            local d = self.data
            if mouse == "RightButton" and d and d.itemID and not d.noKeep then
                AskKeep(d.itemID)
            else
                UI.ItemClick(self)
            end
        end)
        return row
    end, function(row, d)
        row.data = d
        row.itemID = d.icon
        -- headings carry the strong line, the lines under them a faint one, gaps none
        row:EnableMouse(not d.space)
        if row.rule then
            row.rule:SetShown(not d.space)
            if d.head then row.rule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
            else row.rule:SetColorTexture(UI.RGB(UI.RULE, 0.35)) end
        end
        local x = (d.indent == 2 and 52) or (d.indent and 30) or 8
        row.icon:ClearAllPoints()
        if d.icon then
            row.icon:SetPoint("LEFT", x, 0)
            row.icon:SetTexture(UI.ItemIcon(d.icon))
            row.icon:Show()
            x = x + 24
        else
            row.icon:Hide()
        end
        -- a line with no button gets the whole width
        row.text:ClearAllPoints()
        row.text:SetPoint("LEFT", x, 0)
        if d.button then
            row.text:SetPoint("RIGHT", row.btn, "LEFT", -8, 0)
        else
            row.text:SetPoint("RIGHT", row, "RIGHT", -8, 0)
        end
        if d.head then
            UI.SetFont(row.text, 14)
            row.text:SetText(("|cff%s%s|r"):format(UI.AccentHex(), d.head:upper()))
        elseif d.step then
            UI.SetFont(row.text, 12)
            row.text:SetText(d.step)
            row.text:SetTextColor(UI.RGB(UI.INK))
        else
            UI.SetFont(row.text, 12)
            row.text:SetText(d.text or "")
            if d.muted then row.text:SetTextColor(UI.MUTED[1], UI.MUTED[2], UI.MUTED[3]) else row.text:SetTextColor(UI.RGB(UI.INK)) end
        end
        if d.button then
            row.btn.text:SetText(d.button)
            row.btn:SetEnabledLook(d.enabled and true or false)
            row.btn:Show()
        else
            row.btn:Hide()
        end
    end)
    win.list:SetPoint("TOPLEFT", 4, -4)
    win.list:SetPoint("BOTTOMRIGHT", -4, 4)
    -- Redraw. Bags, mail and the bank all ask for one, often several at once:
    -- the first is drawn at once, the rest within a quarter second become one.
    function win:Refresh()
        if not self:IsShown() then return end
        local now = GetTime()
        -- a row's button is held down: wait for the release
        local held = false
        if self.pressing then
            held = IsMouseButtonDown ~= nil and IsMouseButtonDown("LeftButton") and true or false
            if not held then self.pressing = nil end
        end
        if held or (self.drawnAt and now - self.drawnAt < 0.25) then
            if not self.redraw then
                self.redraw = true
                C_Timer.After(0.25, function()
                    self.redraw = nil
                    self.drawnAt = nil
                    self:Refresh()
                end)
            end
            return
        end
        self.drawnAt = now
        -- the same sums (who sends what, crates) are asked for more than once a redraw
        -- (and forgotten again before anything else can go wrong: a sum kept
        -- past the redraw would be read as today's by the planner)
        Learn.memo = {}
        local ok, rows, stats = pcall(Rows)
        if ok then JQ.Try("requests: fill crate button", SyncFill) end
        Learn.memo = nil
        if ok then
            -- a clear gap above every section but the first (the lines themselves are as Rows gives them)
            local shown = {}
            for _, r in ipairs(rows) do
                if r.head and #shown > 0 then shown[#shown + 1] = { space = true } end
                shown[#shown + 1] = r
            end
            -- only what the page has something of (an empty page says so with noughts)
            stats = stats or {}
            local trades = 0
            for _, r in ipairs(rows or {}) do if r.button == "Fill trade" then trades = trades + 1 end end
            local f = {}
            local function fig(n, label) if (n or 0) > 0 then f[#f + 1] = { tostring(n), label } end end
            fig(stats.jobs, "jobs to send from here")
            fig(stats.alts, "alts to log in on")
            fig(stats.make, "kinds to make here")
            fig(stats.buy, "kinds to buy")
            if (stats.cost or 0) > 0 then f[#f + 1] = { Money(stats.cost), "to buy at auction" } end
            fig(trades, trades == 1 and "recipe to hand over" or "recipes to hand over")
            fig(stats.quests, stats.quests == 1 and "quest to plan for" or "quests to plan for")
            if (stats.questCost or 0) > 0 then f[#f + 1] = { Money(stats.questCost), "to buy for quests" } end
            if #f == 0 then
                f = { { "0", "jobs to send from here" }, { "0", "alts to log in on" }, { "0", "kinds to make here" } }
            end
            self.figures:Set(f)
            self.list:SetItems(shown, true)
        else
            JQ.Error("requests: list", rows)
        end
    end
    win:SetScript("OnShow", function(self) self:Refresh() end)
    win:HookScript("OnHide", function() JQ.Try("requests: fill crate button", SyncFill) end)
    -- the button follows the window as it's moved or resized
    local since = 0
    win:HookScript("OnUpdate", function(_, elapsed)
        since = since + elapsed
        if since < 0.1 then return end
        since = 0
        if fillBtn and fillBtn:IsShown() then PlaceFill() end
    end)
    JQ.Hub.Attach(win, "requests")
end

function Status(text, quiet)
    if win and win.status then
        win.status:SetText(text or "")
        -- old news goes away by itself (unless something newer took its place)
        if text and text ~= "" then
            C_Timer.After(12, function()
                if win.status:GetText() == text then win.status:SetText("") end
            end)
        end
    end
    if text and text ~= "" and not quiet then JQ.Print(text) end
    if win and win:IsShown() then win:Refresh() end
    QueueMini()
end

JQ.Hub.Register({
    key = "requests", label = "Plans", group = "Alts",
    enabled = function() return JQ.IsEnabled(KEY) end,
    frame = function() return win end,
    open = function()
        if not JQ.IsEnabled(KEY) then return end
        if not win then Build() end
        return win
    end,
})

-------------------------------------------------------------------------------
--  Plan popout: while a request is open, a small list of its steps on every
--  character: who has sent (ticked, kept in the request as r.done), who is
--  next, and this character's own step with its button. Drag it to move it.
-------------------------------------------------------------------------------
local MINI_KEY = "requestMini"
JQ.AddModule({
    key = MINI_KEY,
    label = "Plan popout",
    description = "A small box with the plan's steps and the button for the step you're on. Needs Request mats from alts.",
    longDescription = "While a plan is open, a small list of the plan's steps shows on every character: your own bank run, who has sent, who is next, and this character's own step with its Take from bank / Take from mail / Send button. Tick auto on a step and its button presses itself when you open the bank or mailbox. Drag it to move it. Needs Request mats from alts.",
    default = true,
})

local MINI_W, MINI_LINE = 320, 14
local TICK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12:12|t"
local MINI_EVENTS = {
    PLAYER_LOGIN = true, BAG_UPDATE_DELAYED = true, MAIL_SHOW = true, MAIL_CLOSED = true, MAIL_INBOX_UPDATE = true,
    MAIL_SEND_SUCCESS = true, MAIL_FAILED = true, BANKFRAME_OPENED = true, BANKFRAME_CLOSED = true,
    PLAYER_INTERACTION_MANAGER_FRAME_SHOW = true, PLAYER_INTERACTION_MANAGER_FRAME_HIDE = true, MERCHANT_SHOW = true,
    AUCTION_HOUSE_SHOW = true, AUCTION_HOUSE_CLOSED = true,
}
local mini, miniHidden, miniQueued
function Learn.MiniHidden() return miniHidden and JQ.IsEnabled(MINI_KEY) and true or false end
local dockHost   -- a frame of another JaseTools window the plan sits in while that window is open

-- Plan popout follows the window: while the trade, mail, auction house or bank
-- window is open the popout sits at its right edge, where the step is done,
-- and goes back to where you left it when that window closes.
JQ.AddModule({
    key = "requestMiniAttach",
    label = "Plan popout follows the window",
    description = "The plan popout sits beside the trade, mail, auction house or bank window while one is open. Needs Plan popout.",
    longDescription = "While the trade, mail, auction house or bank window is open, the plan popout moves to that window's right edge, so the step you do there and its button are next to it. It goes back to where you dragged it when the window closes. With a trade open and mats to trade listed, it shows those mats and the Fill trade button instead of the plan.",
    default = true,
})
-- The window the popout sits beside right now, or nil.
function Learn.AttachTo()
    if dockHost or not (JQ.IsEnabled(MINI_KEY) and JQ.IsEnabled("requestMiniAttach")) then return nil end
    for _, name in ipairs({ "TradeFrame", "MailFrame", "AuctionHouseFrame", "AuctionFrame", "BankFrame" }) do
        local f = _G[name]
        if type(f) == "table" and f.IsShown and f:IsShown() then
            -- JaseTools' own side panel sits at that window's right edge too
            -- (Send mats at the mailbox, the sell plan at the auction house):
            -- go beside it, not under it.
            local mats = (name == "MailFrame" and _G.JaseQoLSendMats)
                or ((name == "AuctionHouseFrame" or name == "AuctionFrame") and _G.JaseQoLSellPanel)
            if mats then
                if not mats.jqMiniHooked then
                    mats.jqMiniHooked = true
                    mats:HookScript("OnShow", function() QueueMini() end)
                    mats:HookScript("OnHide", function() QueueMini() end)
                end
                local ml, fr = mats:GetLeft(), f:GetRight()
                if mats:IsShown() and ml and fr and ml >= fr - 1 then return mats end
            end
            return f
        end
    end
    return nil
end
JQ.byKey.requestMiniAttach.onEnable = function() QueueMini() end
JQ.byKey.requestMiniAttach.onDisable = function() QueueMini() end

local function Sum(t)
    local n = 0
    for _, v in pairs(t or {}) do n = n + v end
    return n
end

-- Make n of an item now, in the open profession window (the plan's "make"
-- step). Crafting needs a real click, so this only ever runs from one.
local MINING_LINE = 186   -- the Mining skill line: its window is Smelting

-------------------------------------------------------------------------------
--  Crafting progress bar: whenever a batch is crafted in a profession window
--  (the game's Create / Create All / Enchant, Mastercraft's Craft button, the plan's
--  "make"), one bar for the whole batch: a tick per craft, how many are done
--  and the time left. While the Professions window is open it is that
--  window's bottom strip; otherwise it floats where you drag it.
--  JaseQoLDB.altRequest.bar = { w, h, pos = { point, relPoint, x, y } }
-------------------------------------------------------------------------------
local BAR_KEY = "craftProgress"
JQ.AddModule({
    key = BAR_KEY,
    label = "Crafting progress bar",
    description = "A bar for the batch you are crafting: crafts done and time left. Needs Request mats from alts.",
    longDescription = "While you craft a batch in a profession window, a bar shows the whole batch: a tick for every craft, how many are done and the time left. Works for every craft, however it was started. In the Professions window it is the bottom strip; otherwise drag it where you like. Needs Request mats from alts.",
    default = true,
})

-- The batch being made:
-- { rid = recipe spell, name, total = crafts, done, per = seconds a craft,
--   castStart, castEnd (GetTime), idleAt = when it last had nothing casting }
local making
local craftBar

local function StopMaking()
    making = nil
end

local BAR_W, BAR_H = 280, 18
local barDock   -- a frame of the Professions window the bar fills while that window is open
local function BarCfg()
    db.bar = db.bar or {}
    if db.barPos then   -- where an earlier version kept it
        db.bar.pos = db.bar.pos or { point = db.barPos[1], relPoint = db.barPos[2], x = db.barPos[3], y = db.barPos[4] }
        db.barPos = nil
    end
    return db.bar
end

-- Size and place the bar from its settings.
local function ApplyCraftBar()
    local bar = craftBar
    if not bar then return end
    if barDock then
        -- docked: the Professions window's whole bottom strip, always there
        bar:SetParent(barDock)
        bar:ClearAllPoints()
        bar:SetAllPoints(barDock)
        bar:SetFrameLevel(barDock:GetFrameLevel() + 2)
        bar.total = nil
        UI.SetFont(bar.text, 11)
        bar.text:Show()
        return
    end
    bar:SetParent(UIParent)
    bar:SetFrameStrata("MEDIUM")
    local c = BarCfg()
    local w, h = math.max(60, c.w or BAR_W), math.max(6, c.h or BAR_H)
    bar:SetSize(w, h)
    bar.total = nil   -- the ticks are laid out again for the new width
    UI.SetFont(bar.text, math.max(8, math.min(14, math.floor(h - 6))))
    bar.text:SetShown(h >= 12)
    bar:ClearAllPoints()
    local pos = c.pos
    if pos and pos.point then
        bar:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
    else
        -- (top middle: clear of the cast bar and the action bars)
        bar:SetPoint("TOP", UIParent, "TOP", 0, -150)
    end
end

local function BuildCraftBar()
    local bar = CreateFrame("Frame", "JaseQoLCraftBar", UIParent)
    craftBar = bar
    bar:SetFrameStrata("MEDIUM")
    bar:SetClampedToScreen(true)
    bar:SetMovable(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function(self) if not barDock then self:StartMoving() end end)
    bar:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if barDock then return end
        local p, _, rp, x, y = self:GetPoint()
        BarCfg().pos = { point = p, relPoint = rp, x = x, y = y }
    end)
    UI.Surface(bar, 0.92)
    bar.fill = bar:CreateTexture(nil, "ARTWORK")
    bar.fill:SetPoint("TOPLEFT", 1, -1)
    bar.fill:SetPoint("BOTTOMLEFT", 1, 1)
    do
        local r, g, b = UI.Accent()
        bar.fill:SetColorTexture(r, g, b, 0.7)
    end
    bar.text = UI.Text(bar, 11, nil, nil, nil, "CENTER")
    bar.text:SetPoint("LEFT", 6, 0)
    bar.text:SetPoint("RIGHT", -6, 0)
    bar.ticks = {}
    function bar:Layout(total)
        if self.total == total then return end
        self.total = total
        local w = self:GetWidth() - 2
        local n = total <= 100 and total - 1 or 0   -- too many to tell apart: no ticks
        for i = 1, n do
            local t = self.ticks[i]
            if not t then
                t = self:CreateTexture(nil, "OVERLAY")
                t:SetColorTexture(0, 0, 0, 0.65)
                t:SetWidth(1)
                self.ticks[i] = t
            end
            t:ClearAllPoints()
            t:SetPoint("TOP", self, "TOPLEFT", 1 + w * i / total, -1)
            t:SetPoint("BOTTOM", self, "BOTTOMLEFT", 1 + w * i / total, 1)
            t:Show()
        end
        for i = n + 1, #self.ticks do self.ticks[i]:Hide() end
    end
    -- The bar is always there and invisible while nothing is being made
    -- (docked in the Professions window it stays visible, empty).
    function bar:SetIdle(idle)
        if self.idle == idle then return end
        self.idle = idle
        self:SetAlpha(idle and 0 or 1)
        self:EnableMouse(not idle)
    end
    -- Runs every frame only while something is being made or the bar is
    -- docked (bar:Wake starts it; it stops itself once idle and floating).
    bar.Tick = function(self)
        -- docked: put back in the Professions window's strip if anything moved it
        if barDock and self:GetParent() ~= barDock then ApplyCraftBar() end
        local m = making
        if not m and barDock then
            -- docked and idle: an empty bar that says so
            self:SetIdle(false)
            self:Layout(1)
            self.fill:SetWidth(0.001)
            self.text:SetText("|cff" .. UI.MUTED_HEX .. "Crafting progress: nothing being made|r")
            return
        end
        if not m then
            self:SetIdle(true)
            self:SetScript("OnUpdate", nil)
            return
        end
        self:SetIdle(false)
        local now = GetTime()
        -- over: finished a moment ago, or nothing has been casting for a while
        if (m.finished and now - m.finished > 1.5) or (not m.castStart and m.idleAt and now - m.idleAt > 2.5) then
            StopMaking()
            return
        end
        local frac = 0
        if m.castStart and m.castEnd and m.castEnd > m.castStart then
            frac = math.max(0, math.min(1, (now - m.castStart) / (m.castEnd - m.castStart)))
        end
        local done = math.min(m.total, m.done + frac)
        self:Layout(m.total)
        self.fill:SetWidth(math.max(0.001, (self:GetWidth() - 2) * done / m.total))
        local left = m.per and math.ceil((m.total - done) * m.per)
        local count = ("%d / %d"):format(m.done, m.total)
        if left then count = count .. ("   %d:%02d left"):format(math.floor(left / 60), left % 60) end
        self.text:SetText(m.name and (m.name .. "   " .. count) or count)
    end
    function bar:Wake() self:SetScript("OnUpdate", self.Tick) end
    ApplyCraftBar()
    bar:SetIdle(true)
end


-- A batch of count crafts of a recipe has just been started.
-- exact: the count is the whole truth (an enchant: the "how many" box isn't about it).
local function StartMaking(rid, count, exact)
    if not (db and JQ.IsEnabled(KEY) and JQ.IsEnabled(BAR_KEY)) then return end
    local total = math.max(1, math.floor(tonumber(count) or 1))
    if total <= 1 and not exact then
        -- some ways of crafting don't pass the count on: the profession window's "how many" box has it
        local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
        local box = page and page.CreateMultipleInputBox
        if box and box.GetValue then
            local ok, v = pcall(box.GetValue, box)
            if ok and tonumber(v) and tonumber(v) > total then total = math.floor(tonumber(v)) end
        end
    end
    local name
    if rid and C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo then
        local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, rid)
        name = ok and info and info.name or nil
    end
    making = { rid = rid, name = name, total = total, done = 0, idleAt = GetTime() }
    if not craftBar then BuildCraftBar() end
    craftBar.total = nil
    craftBar:Show()
    craftBar:SetIdle(false)
    craftBar:Wake()
end

-- Every way a batch gets started ends in one of these calls (an enchant is
-- a cast on an item, started with CraftEnchant: the bar shows it the same way).
local craftsHooked = false
local function HookCrafts()
    if craftsHooked or not hooksecurefunc then return end
    craftsHooked = true
    if C_TradeSkillUI and C_TradeSkillUI.CraftRecipe then
        hooksecurefunc(C_TradeSkillUI, "CraftRecipe", function(rid, count)
            JQ.Try("crafting progress bar", StartMaking, rid, count)
        end)
    end
    if C_TradeSkillUI and C_TradeSkillUI.CraftEnchant then
        hooksecurefunc(C_TradeSkillUI, "CraftEnchant", function(rid, count)
            JQ.Try("crafting progress bar", StartMaking, rid, count, true)
        end)
    end
    if DoTradeSkill then
        hooksecurefunc("DoTradeSkill", function(_, count)
            JQ.Try("crafting progress bar", StartMaking, nil, count)
        end)
    end
end

-- UNIT_SPELLCAST_* for the player while a batch is being made
-- How many crafts of the batch the game still has queued, where the client can say (nil otherwise).
local function RepeatsLeft()
    for _, fn in ipairs({ C_TradeSkillUI and C_TradeSkillUI.GetRemainingRepeatCount, _G.GetTradeskillRepeatCount }) do
        if type(fn) == "function" then
            local ok, n = pcall(fn)
            if ok and type(n) == "number" and n >= 0 then return n end
        end
    end
end

local function CastEvent(event, unit, _, spellID)
    if not making or unit ~= "player" then return end
    -- the first cast after starting says which spell the batch is (recipe IDs aren't always the spell)
    if event == "UNIT_SPELLCAST_START" and not making.spell then making.spell = spellID end
    if making.spell and spellID and spellID ~= making.spell then return end
    local now = GetTime()
    if event == "UNIT_SPELLCAST_START" then
        local startMS, endMS
        if UnitCastingInfo then
            local _, _, _, s, e = UnitCastingInfo("player")
            startMS, endMS = s, e
        end
        if startMS and endMS and endMS > startMS then
            making.castStart, making.castEnd = startMS / 1000, endMS / 1000
            making.per = making.castEnd - making.castStart
        else
            making.castStart, making.castEnd = now, now + (making.per or 2)
        end
        making.idleAt = nil
        making.finished = nil
        -- another craft of the batch: never more done than the batch holds
        local left = RepeatsLeft()
        if left and left > 0 then making.total = math.max(making.total, making.done + left) end
        if making.done >= making.total then making.total = making.done + 1 end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        making.done = making.done + 1
        making.castStart, making.castEnd = nil, nil
        making.idleAt = now
        if making.done >= making.total and not making.finished then
            making.finished = now   -- the full bar stays a moment (unless another craft starts)
        end
    else
        -- interrupted or failed: over unless the next craft starts straight away
        making.castStart, making.castEnd = nil, nil
        making.idleAt = now
    end
end

-- The recipe in the open profession window that makes an item, or nil.
local function OpenRecipeFor(id)
    local T = C_TradeSkillUI
    if not (T and T.GetAllRecipeIDs and ProfessionsFrame and ProfessionsFrame:IsShown()) then return nil end
    for _, rid in ipairs(T.GetAllRecipeIDs() or {}) do
        local info = T.GetRecipeInfo and T.GetRecipeInfo(rid)
        local sch = info and info.learned and T.GetRecipeSchematic and T.GetRecipeSchematic(rid, false)
        if sch and sch.outputItemID == id then return rid end
    end
end

-- On the button's press: open the profession that makes it, so the release
-- (a second click of its own, a moment later) finds it open and makes it.
-- One click does both: switching profession and crafting each need a click.
local function MakePrepare(id)
    if not id or InCombatLockdown() or OpenRecipeFor(id) then return end
    local T = C_TradeSkillUI
    local known = JaseQoLDB.recipeIndex and JaseQoLDB.recipeIndex[id]
    local PV = JQ.ProfView
    local line = (type(known) == "table" and known.line)
        or (SMELT[id] and ((PV and PV.LineFor and PV.LineFor("Mining")) or MINING_LINE)) or nil
    if PV and PV.Debug then PV.Debug("make press %s: open line %s first", ItemName(id), tostring(line)) end
    if line and T and T.OpenTradeSkill then pcall(T.OpenTradeSkill, line) end
end

local function MakeNow(id, n, quiet)
    if not id or InCombatLockdown() then return end
    local name = ItemName(id)
    local learn = Learn.To(id, Alts.MyName())
    if learn then
        Status(("You haven't learned %s yet: %s."):format(learn.name or name, Learn.Text(learn)))
        return
    end
    local T = C_TradeSkillUI
    if T and T.GetAllRecipeIDs and T.CraftRecipe and ProfessionsFrame then
        local open = ProfessionsFrame:IsShown()
        if open then
            for _, rid in ipairs(T.GetAllRecipeIDs() or {}) do
                local info = T.GetRecipeInfo and T.GetRecipeInfo(rid)
                local sch = info and info.learned and T.GetRecipeSchematic and T.GetRecipeSchematic(rid, false)
                if sch and sch.outputItemID == id then
                    local crafts = math.ceil(n / math.max(1, sch.quantityMin or 1))
                    local can = info.numAvailable
                    if can and can < 1 then
                        Status(("You can't make %s yet: the materials aren't in your bags."):format(name))
                        return
                    end
                    if can then crafts = math.min(crafts, can) end
                    if JQ.ProfView and JQ.ProfView.Debug then
                        JQ.ProfView.Debug("plan make %s: recipe %s in the open window, crafting %d (can %s)", name, tostring(rid), crafts, tostring(can))
                    end
                    -- through the Professions window (the game's own Create button) when it's there
                    if JQ.ProfView and JQ.ProfView.Active() and JQ.ProfView.CraftNow then
                        JQ.ProfView.CraftNow(rid, crafts, info.name or name, quiet)
                    else
                        T.CraftRecipe(rid, crafts)
                    end
                    Status(("Making %d %s."):format(crafts * math.max(1, sch.quantityMin or 1), name), true)
                    return
                end
            end
        end
        -- not in the open window (or none open): open the profession that makes
        -- it (remembered from when its recipes were read; bars are smelted)
        local known = JaseQoLDB.recipeIndex and JaseQoLDB.recipeIndex[id]
        local PV = JQ.ProfView
        local smelt = SMELT[id] and ((PV and PV.LineFor and PV.LineFor("Mining")) or MINING_LINE)
        local line = (type(known) == "table" and known.line) or smelt or nil
        local before = T.GetBaseProfessionInfo and select(2, pcall(T.GetBaseProfessionInfo))
        if PV and PV.Debug then PV.Debug("plan make %s: open line %s (known=%s smelt=%s)", name, tostring(line),
            tostring(type(known) == "table" and known.line), tostring(smelt)) end
        if line and T.OpenTradeSkill and pcall(T.OpenTradeSkill, line) then
            -- only say it opened once it has: check a moment later
            C_Timer.After(0.6, function()
                local ok, now = pcall(T.GetBaseProfessionInfo)
                local opened = ok and type(now) == "table" and now.professionID == line
                    and not (type(before) == "table" and before.professionID == line)
                if PV and PV.Debug then PV.Debug("  0.6s later: %s id=%s", tostring(ok and now and now.professionName), tostring(ok and now and now.professionID)) end
                if opened then
                    -- the recipe ready in the window: the next click makes it
                    if PV and PV.SelectOutput then pcall(PV.SelectOutput, id) end
                    Status(("Opened %s for %s. Click make again."):format(now.professionName or "the profession", name))
                else
                    Status(("The game didn't open the profession for %s from here. Open %s yourself (spellbook), then click make: from then on it's known."):format(
                        name, SMELT[id] and "Smelting" or "it"))
                end
            end)
            return
        end
        Status(open and ("%s isn't in the open profession window. Open the profession that makes it, then click make."):format(name)
            or ("Open the profession that makes %s, then click make."):format(name))
        return
    end
    -- the old trade skill window
    if TradeSkillFrame and TradeSkillFrame:IsShown() and GetNumTradeSkills and DoTradeSkill then
        for i = 1, GetNumTradeSkills() do
            local link = GetTradeSkillItemLink and GetTradeSkillItemLink(i)
            if link and tonumber(link:match("item:(%d+)")) == id then
                local per = GetTradeSkillNumMade and GetTradeSkillNumMade(i) or 1
                local crafts = math.ceil(n / math.max(1, per))
                DoTradeSkill(i, crafts)
                return
            end
        end
    end
    Status(("Open the profession that makes %s, then click make."):format(name))
end

-------------------------------------------------------------------------------
--  Craft order: the plan's make steps one after another. A press makes the
--  next one that can be made (its parts first); when a batch is over the next
--  starts by itself while the profession is open. If the game wants a press
--  for each batch, the plan's button says what's next instead.
-------------------------------------------------------------------------------
local chain   -- { at, tried = id } while the plan's crafts are being worked through

-- Can this character make n of id right now, in the open profession window? -> recipe ID
local function ReadyToMake(id)
    local T = C_TradeSkillUI
    local rid = OpenRecipeFor(id)
    if not (rid and T and T.GetRecipeInfo) then return nil end
    local ok, info = pcall(T.GetRecipeInfo, rid)
    return (ok and info and (info.numAvailable or 0) > 0) and rid or nil
end

-- The next make step: the first in craft order that can be made now, else the first in order.
function NextMake(who)
    local list = MakeLeft(who)
    for i = #list, 1, -1 do
        if Learn.OtherMaker(list[i].id, who) ~= nil then table.remove(list, i) end
    end
    if who == Alts.MyName() then
        for _, m in ipairs(list) do
            if ReadyToMake(m.id) then return m end
        end
    end
    return list[1]
end

-- Make the next step (a click led here); the rest follow as each batch ends.
function StartChain(clicked)
    local me = Alts.MyName()
    local nx = NextMake(me)
    if not nx then return end
    -- a step that waits for another: its parts first
    if clicked and clicked.id ~= nx.id and ReadyToMake(clicked.id) then nx = clicked end
    if clicked and clicked.id ~= nx.id then
        Status(("%s needs %s first: making that."):format(ItemName(clicked.id), ItemName(nx.id)), true)
    end
    chain = { at = GetTime() }
    MakeNow(nx.id, nx.n)
end

-- A batch is over (no cast, no repeats left): start the next, if the game lets an addon.
local function ChainNext()
    if not chain or InCombatLockdown() then return end
    if (UnitCastingInfo and UnitCastingInfo("player")) or (RepeatsLeft() or 0) > 0 then return end
    local me = Alts.MyName()
    local nx = NextMake(me)
    if not nx then
        chain = nil
        JQ.Print("Craft order done: everything on the plan is made.")
        return
    end
    if not ReadyToMake(nx.id) then
        chain = nil
        JQ.Print(("Next: %s - %s. Press the plan's Make button."):format(ItemText(nx.id, nx.n),
            OpenRecipeFor(nx.id) and "its materials aren't in your bags yet" or "it's made in another profession"))
        QueueMini()
        return
    end
    if db.chainNeedsClick then
        JQ.Print(("Next: %s. Press the plan's Make button."):format(ItemText(nx.id, nx.n)))
        if PlaySound and SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then pcall(PlaySound, SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) end
        QueueMini()
        return
    end
    -- try it; if no cast starts, the game wants a click for each batch: remember that
    local at = GetTime()
    chain.tried, chain.triedAt = nx.id, at
    JQ.Try("craft order: next", MakeNow, nx.id, nx.n, true)
    C_Timer.After(1.5, function()
        if chain and chain.triedAt == at and not chain.started then
            db.chainNeedsClick = true
            chain = nil
            JQ.Print(("The game wants a click for each batch. Next: %s - press the plan's Make button."):format(ItemText(nx.id, nx.n)))
            QueueMini()
        end
    end)
end

local function ChainEvent(event)
    if not chain then return end
    if event == "UNIT_SPELLCAST_START" then
        chain.started = true
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED" then
        chain.started = nil
        chain.triedAt = nil
        C_Timer.After(0.8, function() JQ.Try("craft order", ChainNext) end)
    end
end

-- One row per item of a step kept in one place (field = "bags" / "bank" /
-- "mail"), by name: its icon, "40 Rugged Leather" and the place on the right.
local function PlaceRows(lines, items, field, tag, now)
    local ids = {}
    for id, e in pairs(items) do
        if (e[field] or 0) > 0 then ids[#ids + 1] = id end
    end
    table.sort(ids, function(a, b) return ItemName(a) < ItemName(b) end)
    for _, id in ipairs(ids) do
        lines[#lines + 1] = { sub = true, now = now, item = id, text = ItemText(id, items[id][field]), tag = tag }
    end
end

-- The step to do now is the first one still listed (done ones are gone or
-- ticked): it gets the NOW marker and the plan's heading names it. Later steps
-- are dimmed, except this character's own job for someone else's plan.
local function MarkCurrent(lines, first)
    local head = lines[first]
    local cur, state
    for i = first + 1, #lines do
        local d = lines[i]
        if d.gap then
            if not cur then
                cur, state = d, "cur"
                d.cur, d.now = true, true
                d.text = ("|cff%sNOW|r  "):format(UI.AccentHex()) .. d.text
            else
                state = d.mine and "mine" or "later"
                if state == "later" then d.now = false end
            end
        elseif state == "later" then
            d.now = false
        end
    end
    if head and head.head and cur and cur.what then
        head.text = head.text .. ("  |cff%s- %s|r"):format(UI.AccentHex(), cur.what)
    end
end

-- A step's heading: what to do is the part to see ("Vendor run"), then who does
-- it: muted for this character, "log in on ..." when it's another one.
local function StepHead(n, what, mine, recipient)
    what = what:sub(1, 1):upper() .. what:sub(2)
    if mine then return ("%d. |cff" .. UI.ACCENT_HEX .. "%s|r  |cff" .. UI.MUTED_HEX .. "this character|r"):format(n, what) end
    return ("%d. |cff" .. UI.ACCENT_HEX .. "%s|r  log in on %s"):format(n, what, NameOf(recipient))
end

-- { {text, now, head, sub, gap, item, tag, auto}, ... } for every open request on
-- this realm: a line per step, under it a row per item (where it is) and what
-- to do with them
local function MiniLines()
    local me = Alts.MyName()
    local lines, names = {}, {}
    for recipient in pairs(RealmRequests()) do names[#names + 1] = recipient end
    table.sort(names, function(a, b)
        -- (an alt crafting for this character: its part comes first)
        local ha, hb = Learn.HelpsWho(a, me), Learn.HelpsWho(b, me)
        if ha ~= hb then return ha end
        if (a == me) ~= (b == me) then return a == me end
        return a < b
    end)
    for _, recipient in ipairs(names) do
        local first = #lines + 1
        local r = RequestOf(recipient)
        local steps, short, coming = Plan(recipient)
        steps = steps or {}
        local await = {}      -- what an alt makes for it: { {id, n, who}, ... }
        for id, c in pairs(coming or {}) do await[#await + 1] = { id = id, n = c.n, who = c.who } end
        table.sort(await, function(a, b)
            if a.who ~= b.who then return a.who < b.who end
            return ItemName(a.id) < ItemName(b.id)
        end)
        local helpsTo = Learn.HelpsOnly(r)
        local forMe = Learn.HelpsWho(recipient, me)
        local inPlan, sent = {}, {}
        for _, s in ipairs(steps) do inPlan[s.alt] = true end
        -- an alt with more still to send shows as a step, not as done
        for alt in pairs(r.done or {}) do
            if not inPlan[alt] then sent[#sent + 1] = alt end
        end
        table.sort(sent)
        local own = OwnFetch(recipient)
        -- collecting is a step while an alt still has something to send, or while
        -- something sent is still in the mailbox (as last recorded: the sender
        -- adds it, the inbox takes it off) - not once it has all been taken out
        local collect = #steps > 0 or #await > 0
        if not collect and #sent > 0 then
            local data = Alts.RealmTable()[recipient]
            local inMail = (data and data.mail) or {}
            for _, list in pairs(r.done or {}) do
                for id in pairs(list) do
                    if (inMail[id] or 0) > 0 then collect = true end
                end
            end
        end
        local makes = MakeLeft(recipient)
        local buy = {}
        for id, k in pairs(short or {}) do buy[#buy + 1] = { id = id, n = k } end
        table.sort(buy, function(a, b) return ItemName(a.id) < ItemName(b.id) end)
        local vend = VendorLeft(recipient, makes)
        local total = #sent + #steps + (#own > 0 and 1 or 0) + (collect and 1 or 0) + (#buy > 0 and 1 or 0)
            + (#vend > 0 and 1 or 0) + (#makes > 0 and 1 or 0) + (#await > 0 and 1 or 0) + (helpsTo and #makes > 0 and 1 or 0)
        do
            local title = helpsTo and ("%s crafts for %s"):format(NameOf(recipient), NameOf(helpsTo)) or ("For " .. NameOf(recipient))
            lines[#lines + 1] = { head = true, text = total > 0 and ("%s  |cff" .. UI.MUTED_HEX .. "step %d of %d|r"):format(
                title, math.min(#sent + 1, total), total) or title,
                prog = total > 1 and { done = #sent, total = total } or nil }
            for _, alt in ipairs(sent) do
                lines[#lines + 1] = { text = ("%s %s  |cff" .. UI.MUTED_HEX .. "sent %d|r"):format(TICK, NameOf(alt), Sum(r.done[alt])) }
            end
            local n = #sent
            -- the requester's own bank run comes first: it needs no one else
            if #own > 0 then
                n = n + 1
                local mineStep = recipient == me
                lines[#lines + 1] = { now = true, gap = true, what = mineStep and "your bank run" or ("bank run on " .. NameOf(recipient)),
                    text = StepHead(n, "bank run", mineStep, recipient) }
                local fromBank = 0
                for _, e in ipairs(own) do
                    if e.bank > 0 then
                        fromBank = fromBank + e.bank
                        lines[#lines + 1] = { sub = true, now = true, item = e.id, text = ItemText(e.id, e.bank), tag = "in your bank" }
                    end
                end
                for _, e in ipairs(own) do
                    if e.mail > 0 then
                        lines[#lines + 1] = { sub = true, now = true, item = e.id, text = ItemText(e.id, e.mail), tag = "take out of your mail" }
                    end
                end
                if fromBank > 0 then
                    lines[#lines + 1] = { sub = true, now = true, auto = "bank", text = mineStep
                        and ("|cff" .. UI.INK_HEX .. "Bank:|r open it and press Take from bank (%d item%s)"):format(fromBank, fromBank == 1 and "" or "s")
                        or ("|cff" .. UI.INK_HEX .. "Bank:|r take out %d item%s"):format(fromBank, fromBank == 1 and "" or "s") }
                end
                local fromMail = 0
                for _, e in ipairs(own) do fromMail = fromMail + e.mail end
                if fromMail > 0 then
                    lines[#lines + 1] = { sub = true, now = true, auto = "mail",
                        text = ("|cff" .. UI.INK_HEX .. "Mailbox:|r take %d item%s out of the mail"):format(fromMail, fromMail == 1 and "" or "s") }
                end
            end
            -- what no alt has: the auction house (or farm it), before anything is made from it
            local function BuyStep()
                if #buy == 0 then return end
                n = n + 1
                -- (for an alt crafting for this character: bought here, then sent with the rest)
                local mineStep = recipient == me or forMe
                local bags, bank, mail = Holdings(recipient)
                lines[#lines + 1] = { now = true, gap = true, mine = forMe, what = "buy at the auction house", text = StepHead(n, "auction house", mineStep, recipient) }
                local cost, priced, priceFrom = 0, 0, nil
                for i, b in ipairs(buy) do
                    if i > 6 then
                        lines[#lines + 1] = { sub = true, text = ("and %d more - see Details"):format(#buy - 6) }
                        break
                    end
                    local e = r.items[b.id]
                    local have = (bags[b.id] or 0) + (bank[b.id] or 0) + (mail[b.id] or 0)
                    local got = e and e.base and math.max(0, have - e.base) or 0
                    local price, _, src, age = CostToBuy(b.id, b.n)
                    if src then priceFrom = FromScan(src, age) end
                    if price then cost, priced = cost + price, priced + 1 end
                    lines[#lines + 1] = { sub = true, now = true, item = b.id, text = ItemText(b.id, b.n),
                        tag = got > 0 and ("|cff" .. UI.GOOD .. "bought %d|r"):format(math.min(got, b.n))
                            or (price and Money(price)) or "no price yet" }
                end
                local api = ShoppingListAPI() ~= nil
                lines[#lines + 1] = { sub = true, now = true, text = ("|cff" .. UI.INK_HEX .. "Auction house:|r buy %s%s"):format(
                    #buy == 1 and "it" or "them",
                    (priced > 0 and ("  |cff" .. UI.MUTED_HEX .. "about %s%s|r"):format(Money(cost), priceFrom and (" (" .. priceFrom .. ")") or "") or "")
                    .. (api and (mineStep and "  |cff" .. UI.MUTED_HEX .. "(press Shopping list there)|r" or "") or "  |cff" .. UI.MUTED_HEX .. "(or farm it)|r")) }
            end
            -- (for an alt crafting for this character: bought first, so it all goes in one mail)
            if forMe then BuyStep() end
            for i, s in ipairs(steps) do
                n = n + 1
                local mineStep = s.alt == me
                local now = (i == 1) or mineStep
                local count, inBank, inMail = 0, 0, 0
                for _, e in pairs(s.items) do
                    count = count + (e.bags or 0) + (e.bank or 0) + (e.mail or 0)
                    inBank, inMail = inBank + (e.bank or 0), inMail + (e.mail or 0)
                end
                local where = not mineStep and Alts.WhereText(s.alt)
                lines[#lines + 1] = { now = now, gap = true, mine = mineStep and recipient ~= me,
                    what = mineStep and "send from this character" or ("log in on " .. NameOf(s.alt)),
                    text = ("%d. %s%s"):format(n,
                    mineStep and "|cff" .. UI.ACCENT_HEX .. "This character|r" or ("Log in on " .. NameOf(s.alt)),
                    where and ("  |cff" .. UI.MUTED_HEX .. where .. (s.town and "" or " - no bank here") .. "|r") or "") }
                PlaceRows(lines, s.items, "bank", "in the bank", now)
                PlaceRows(lines, s.items, "mail", "in the mail", now)
                PlaceRows(lines, s.items, "bags", "in bags", now)
                if inBank > 0 then
                    lines[#lines + 1] = { sub = true, now = now, auto = "bank",
                        text = ("|cff" .. UI.INK_HEX .. "Bank:|r take %d item%s out"):format(inBank, inBank == 1 and "" or "s") }
                end
                if inMail > 0 then
                    lines[#lines + 1] = { sub = true, now = now, auto = "mail",
                        text = ("|cff" .. UI.INK_HEX .. "Mailbox:|r take %d item%s out of the mail"):format(inMail, inMail == 1 and "" or "s") }
                end
                lines[#lines + 1] = { sub = true, now = now, auto = "send", text = ("|cff" .. UI.INK_HEX .. "Mailbox:|r send %d item%s to %s"):format(
                    count, count == 1 and "" or "s", NameOf(recipient)) }
            end
            if #await > 0 then
                n = n + 1
                local now = #steps == 0
                lines[#lines + 1] = { now = now, gap = true, what = await[1].who == me and "made on this character" or "wait for " .. NameOf(await[1].who),
                    text = ("%d. |cff" .. UI.ACCENT_HEX .. "Made by an alt|r"):format(n) }
                for _, c in ipairs(await) do
                    lines[#lines + 1] = { sub = true, now = now, item = c.id, text = ItemText(c.id, c.n), tag = NameOf(c.who) .. " makes and sends" }
                end
            end
            if collect then
                lines[#lines + 1] = { now = #steps == 0, gap = true, what = "collect the mail", text = ("%d. %s"):format(n + 1,
                    recipient == me and "|cff" .. UI.ACCENT_HEX .. "This character|r" or ("Log in on " .. NameOf(recipient))) }
                lines[#lines + 1] = { sub = true, now = #steps == 0, auto = "mail", text = "|cff" .. UI.INK_HEX .. "Mailbox:|r collect the mail" }
            end
            if collect then n = n + 1 end
            if not forMe then BuyStep() end
            -- what a vendor sells: nobody is asked for it and it isn't on the auction list
            if #vend > 0 then
                n = n + 1
                local mineStep = recipient == me
                lines[#lines + 1] = { now = true, gap = true, what = "buy from a vendor", text = StepHead(n, "vendor run", mineStep, recipient) }
                local count = 0
                for i, v in ipairs(vend) do
                    count = count + v.n
                    if i <= 6 then
                        lines[#lines + 1] = { sub = true, now = true, item = v.id, text = ItemText(v.id, v.n),
                            tag = ("|cff" .. UI.MUTED_HEX .. "need %d, have %d|r"):format(v.need, v.have) }
                    elseif i == 7 then
                        lines[#lines + 1] = { sub = true, text = ("and %d more - see Details"):format(#vend - 6) }
                    end
                end
                lines[#lines + 1] = { sub = true, now = true, text = ("|cff" .. UI.INK_HEX .. "Vendor:|r buy %s"):format(
                    (#vend == 1 and count == 1) and "it" or "them") }
            end
            -- last: what the requester makes itself once the materials are in its bags
            if #makes > 0 then
                local ready = #steps == 0 and #own == 0 and #buy == 0 and #vend == 0 and #await == 0
                lines[#lines + 1] = { now = ready, gap = true, what = "make it", text = StepHead(n + 1, "make", recipient == me, recipient) }
                local bags, bank, mail = Holdings(recipient)
                local nextUp = recipient == me and NextMake(me) or nil
                for mi, m in ipairs(makes) do
                    local rec = Learn.Recipe(m.id, recipient)
                    local learn = Learn.To(m.id, recipient)
                    local other = Learn.OtherMaker(m.id, recipient)
                    local word = (other ~= nil and ("|cff" .. UI.BAD .. "%s|r"):format(other and "make on " .. NameOf(other) or "can't make this"))
                        or (learn and ("|cff" .. UI.WARN .. Learn.Text(learn) .. "|r"))
                        or (nextUp and nextUp.id == m.id and ("|cff%snext: click|r"):format(UI.AccentHex()))
                        or (m.after and ("|cff" .. UI.MUTED_HEX .. "after %s|r"):format(ItemName(m.after)))
                        or (recipient == me and "click to make" or "make")
                    lines[#lines + 1] = { sub = true, now = ready, item = m.id, text = ("%d. %s"):format(mi, ItemText(m.id, m.n)),
                        tag = (m.goal and "|cff" .. UI.ACCENT_HEX .. "the goal|r  " or "") .. word,
                        make = recipient == me and other == nil and m or nil,
                        prog = (m.total or 0) > m.n and { done = m.total - m.n, total = m.total } or nil }
                    -- what it's made from, each with what's on hand (bags, then bank / mail)
                    local crafts = rec and math.ceil(m.n / math.max(1, rec.n or 1)) or 0
                    local ids = {}
                    for rid in pairs(rec and rec.r or {}) do ids[#ids + 1] = rid end
                    table.sort(ids, function(a, b) return ItemName(a) < ItemName(b) end)
                    for _, rid in ipairs(ids) do
                        local need = crafts * rec.r[rid]
                        local inBags = bags[rid] or 0
                        local away = (bank[rid] or 0) + (mail[rid] or 0)
                        local col = inBags >= need and UI.GOOD or (inBags + away >= need and UI.WARN or UI.BAD)
                        lines[#lines + 1] = { deep = true, now = ready, item = rid, text = ItemText(rid, need),
                            tag = ("|cff%shave %d|r%s"):format(col, inBags, away > 0 and ("  |cff" .. UI.MUTED_HEX .. "+%d bank/mail|r"):format(away) or ""),
                            soh = { need = need, bags = inBags, bank = bank[rid] or 0, mail = mail[rid] or 0, who = recipient } }
                    end
                end
                -- and what it was made for: back to who asked
                if helpsTo then
                    lines[#lines + 1] = { gap = true, what = "send it", text = StepHead(n + 2, "send to " .. NameOf(helpsTo), recipient == me, recipient) }
                    for _, m in ipairs(makes) do
                        lines[#lines + 1] = { sub = true, item = m.id, text = ItemText(m.id, m.n), tag = "once made" }
                    end
                end
            end
        end
        MarkCurrent(lines, first)
    end
    return lines
end

-- This character's own request is over: drop it and say so.
-- cancelled: nothing of it stays (a finished plan's mats to trade do).
function FinishRequest(msg, cancelled)
    local me = Alts.MyName()
    if not (me and RealmRequests()[me]) then return end
    if not cancelled then Learn.KeepTrade(me, RealmRequests()[me].trade) end
    RealmRequests()[me] = nil
    Learn.DropHelp(me)      -- (nobody crafts for a plan that is over)
    if msg then JQ.Print(msg) end
    if win and win:IsShown() then win:Refresh() end
    QueueMini()
end

-- Everything was sent to this character and none of it is in its mailbox any
-- more (as the mailbox was when last looked at): the request is finished.
-- Not decided while the mail window is open: the inbox may still be loading.
local function CheckCollected()
    local me = db and Alts and Alts.MyName()
    local r = me and RequestOf(me)
    if not r or next(r.items) or not (r.done and next(r.done)) then return end
    if MailFrame and MailFrame:IsShown() then return end
    local data = Alts.RealmTable()[me]
    local mail = (data and data.mail) or {}
    for _, sent in pairs(r.done) do
        for id in pairs(sent) do
            if (mail[id] or 0) > 0 then return end
        end
    end
    local hasOwn, hasMake = r.own and next(r.own), r.make and next(r.make)
    if hasOwn or hasMake then
        -- the mail is in; the bank run and what's to be made stay on the plan.
        -- What alts sent of something to be made is in hand now: it goes into
        -- that item's starting count, as r.done no longer says so (MakeLeft).
        for id, m in pairs(r.make or {}) do
            for _, sent in pairs(r.done) do m.base = (m.base or 0) + (sent[id] or 0) end
        end
        r.done = nil
        JQ.Print(hasOwn and "Everything sent has been collected. Your own bank run is still on the plan."
            or "All the materials are in. What's left to make is still on the plan.")
        QueueMini()
        return
    end
    FinishRequest("Plan finished: everything has been collected.")
end

-- The "auto" tick at the right of an action line. One setting per kind of
-- action (bank / mail / send): every line of that kind shows the same tick.
local AUTO_TIP = {
    bank = "Takes the items out of the bank by itself as soon as you open the bank.",
    mail = "Takes the items out of the mail by itself as soon as you open a mailbox.",
    send = "Sends the mail by itself as soon as you open a mailbox, once everything is in your bags.",
}
local function AutoCheck(row)
    -- (no tick box: the word itself is the switch, an inverted block while on)
    local c = UI.Button(row, "auto", 46, 14)
    c:SetPoint("TOPRIGHT", 0, 0)
    UI.SetFont(c.text, 10)
    c.text:ClearAllPoints()   -- the usual side padding leaves no room for the word
    c.text:SetPoint("CENTER")
    c:SetScript("OnClick", function(self)
        db.auto[self.kind] = not AutoOn(self.kind)
        QueueMini()
    end)
    c:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Automatic", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine(AUTO_TIP[self.kind] or "", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:AddLine("One switch for every step of this kind, on all your characters.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    c:SetScript("OnLeave", UI.HideTip)
    return c
end

local function BuildMini()
    db.mini = db.mini or {}
    mini = CreateFrame("Frame", "JaseQoLRequestMini", UIParent)
    mini:SetWidth(MINI_W)
    mini:SetFrameStrata("MEDIUM")
    mini:SetClampedToScreen(true)
    -- its ground is a frame of its own: there while it floats, gone while it
    -- is docked in a JaseTools window (nothing inside a window is boxed)
    mini.ground = CreateFrame("Frame", nil, mini)
    mini.ground:SetAllPoints()
    mini.ground:SetFrameLevel(mini:GetFrameLevel())
    UI.Surface(mini.ground, 0.92)
    -- anchored by its top left corner, so it grows downwards as steps are added
    function mini:Place()
        self:ClearAllPoints()
        if dockHost then
            -- docked: part of that window, not a floating box
            self:SetParent(dockHost)
            self:SetPoint("TOPLEFT", dockHost, "TOPLEFT", 0, 0)
            self:SetFrameLevel(dockHost:GetFrameLevel() + 2)
            self.ground:Hide()
            -- (that window has its own heading and close button)
            if self.title then self.title:Hide() end
            if self.close then self.close:Hide() end
            if self.compactBtn then self.compactBtn:Hide() end
            return
        end
        if self.compactBtn then self.compactBtn:Show() end
        if self.title then self.title:Show() end
        if self.close then self.close:Show() end
        self.ground:Show()
        self:SetParent(UIParent)
        self:SetFrameStrata("MEDIUM")
        -- beside the window in use (not dragged there: its own place is kept)
        local beside = Learn.AttachTo()
        self.beside = beside
        if beside then
            self:SetPoint("TOPLEFT", beside, "TOPRIGHT", 6, 0)
            return
        end
        local pos = db.mini.pos
        if pos then
            self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
        else
            self:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -220)
        end
    end
    mini:Place()
    mini:EnableMouse(true)
    mini:SetMovable(true)
    mini:RegisterForDrag("LeftButton")
    mini:SetScript("OnDragStart", function(self) if not dockHost and not self.beside then self:StartMoving() end end)
    mini:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if dockHost or self.beside then return end
        local x, y = self:GetLeft(), self:GetTop()
        if x and y then db.mini.pos = { x, y } end
        self:Place()
    end)

    mini.title = UI.Text(mini, 12, UI.Accent())
    mini.title:SetPoint("TOPLEFT", 10, -8)
    mini.title:SetText("Plan")
    local close = UI.Button(mini, "x", 18, 18)
    mini.close = close
    close:SetPoint("TOPRIGHT", -5, -5)
    close.text:ClearAllPoints()   -- the usual side padding leaves no room for the x
    close.text:SetPoint("CENTER")
    -- compact: just the step to do now
    mini.compactBtn = UI.Button(mini, db.mini.compact and "+" or "-", 18, 18)
    mini.compactBtn:SetPoint("RIGHT", close, "LEFT", -3, 0)
    mini.compactBtn.text:ClearAllPoints()
    mini.compactBtn.text:SetPoint("CENTER")
    mini.compactBtn:SetScript("OnClick", function(self)
        -- (a long plan starts short by itself: the choice made here is kept)
        db.mini.compact = not mini.compactNow
        mini.compactNow = db.mini.compact
        self.text:SetText(db.mini.compact and "+" or "-")
        QueueMini()
    end)
    mini.compactBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(mini.compactNow and "Show every step" or "Just the step to do now", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:Show()
    end)
    mini.compactBtn:SetScript("OnLeave", UI.HideTip)
    if dockHost then mini.compactBtn:Hide() end
    close:SetScript("OnClick", function()
        miniHidden = true
        mini:Hide()
        JQ.Print("The plan popout is hidden until you log in again or make a new plan (Show popout on the Plans page brings it back sooner).")
        if win and win:IsShown() then win:Refresh() end
    end)

    mini.lines = {}
    mini.action = UI.Button(mini, "", 144, 22)
    mini.action:SetPoint("BOTTOMLEFT", 10, 8)
    mini.action:SetScript("OnClick", function(self)
        if self.run then JQ.Try("request plan popout: button", self.run) end
        QueueMini()
    end)
    mini.action:SetScript("OnMouseDown", function(self, button)
        if self.prep and button == "LeftButton" and self:IsEnabled() then JQ.Try("request plan popout: button", self.prep) end
    end)
    -- greyed: what it is waiting for
    mini.action:HookScript("OnEnter", function(self)
        if self.why then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self.why, UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3], 1, true)
            GameTooltip:Show()
        end
    end)
    mini.action:HookScript("OnLeave", UI.HideTip)
    mini.details = UI.Button(mini, "Details", 144, 22)
    mini.details:SetPoint("BOTTOMRIGHT", -10, 8)
    -- shows the Plans page, or closes it when it's the one already open
    mini.details:SetScript("OnClick", function()
        if win and win:IsShown() then win:Hide() else JQ.Hub.Show("requests") end
    end)
end

-- This character's next step, as one button: for the plan popout and for the
-- "Next:" line of the Plans page. { label, run, can it be pressed now, what to
-- ready on the press, why it is greyed, say = the step in words, short = a
-- label for a narrow button, make / done = which kind } or nil.
function Learn.NextStep()
    local me = Alts.MyName()
    local mine = MyJobs()[1]
    local req = RequestOf(me)
    local cands = {}
    if next((BankPulls())) then
        -- for an alt's job or this character's own bank run: one press moves it all
        cands[#cands + 1] = { "Take from bank", PullFromBank, Alts.IsBankOpen(), nil, "Open your bank first.",
            say = "take what the plan needs out of your bank" }
    end
    if next(MailWants()) then
        cands[#cands + 1] = { "Take from mail", StartTake, mailOpen and not taking and not job, nil, "Open a mailbox first.",
            say = "take the plan's items out of your mail" }
    end
    if mine then
        cands[#cands + 1] = { "Send", function() StartSend(mine.to) end, mailOpen and not job and not taking, nil, "Open a mailbox first.",
            say = "send " .. NameOf(mine.to) .. " what it asked for" }
    end
    -- at the auction house: the shopping list of what no alt has
    local ahOpen = (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (AuctionFrame and AuctionFrame:IsShown())
    if ahOpen and ShoppingListAPI() then
        local toBuy, order = BuyList(me)
        if #order > 0 then
            table.insert(cands, 1, { "Shopping list", function() MakeShoppingList(order, toBuy) end, true,
                say = "buy what no alt has (Shopping list searches for it)" })
        end
    end
    local toMake = NextMake(me)
    if toMake then
        local name = ItemName(toMake.id)
        if #name > 16 then name = name:sub(1, 15) .. "." end
        cands[#cands + 1] = { ("Make %d %s"):format(toMake.n, name), function() StartChain() end, true,
            function() MakePrepare(toMake.id) end, nil,
            say = "make " .. ItemText(toMake.id, toMake.n), short = "Make", make = true }
    end
    if #cands == 0 and req and not next(req.items) then
        -- nothing left for anyone to send: finish by hand if it's still listed
        cands[1] = { "Done", function() FinishRequest("Plan finished.") end, true, nil, nil,
            say = "nothing is left to do: Done closes the plan", done = true }
    end
    -- what can be done right here first; making comes last, once nothing is left to fetch
    local pick = cands[1]
    for _, c in ipairs(cands) do
        if c[3] and (c ~= cands[#cands] or not toMake or #cands == 1) then pick = c; break end
    end
    return pick
end

local function RefreshMini()
    -- docked in the Professions window it always shows (that window asked for it)
    -- a trade is open and there are mats to hand over: those, not the plan
    local trading = (db and Alts and Alts.MyName() and not dockHost and JQ.IsEnabled(KEY)) and Learn.TradeLines() or nil
    local show = db and Alts and Alts.MyName() and JQ.IsEnabled(KEY) and (next(RealmRequests()) ~= nil or trading ~= nil)
        and (dockHost ~= nil or (not miniHidden and JQ.IsEnabled(MINI_KEY)))
    local lines = show and (trading or MiniLines()) or {}
    -- compact (floating only): each plan's heading and the step to do now.
    -- A long plan starts that way until the - / + button says otherwise.
    local compact = db.mini and db.mini.compact
    if compact == nil then compact = #lines > 24 end
    if mini then
        mini.compactNow = compact
        if mini.compactBtn then mini.compactBtn.text:SetText(compact and "+" or "-") end
    end
    if compact and not dockHost and not trading and #lines > 0 then
        local out, inCur = {}, false
        for _, d in ipairs(lines) do
            if d.head then
                out[#out + 1] = d
                inCur = false
            elseif d.gap then
                inCur = d.cur and true or false
                if inCur then out[#out + 1] = d end
            elseif inCur then
                out[#out + 1] = d
            end
        end
        lines = out
    end
    if #lines == 0 then
        if mini then mini:Hide() end
        return
    end
    if not mini then
        BuildMini()
        mini.compactNow = compact
        mini.compactBtn.text:SetText(compact and "+" or "-")
    end
    if mini.dockedTo ~= dockHost then
        mini.dockedTo = dockHost
        mini:Place()
    elseif mini.beside ~= Learn.AttachTo() then
        mini:Place()
    end
    -- text lines wrap, so each row is placed under the one before by its real height
    local y = dockHost and 8 or 30
    for i, d in ipairs(lines) do
        local row = mini.lines[i]
        if not row then
            row = CreateFrame("Button", nil, mini)
            UI.Hover(row)
            row.icon = row:CreateTexture(nil, "ARTWORK")
            row.icon:SetSize(14, 14)
            row.icon:SetPoint("LEFT", 1, 0)
            row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            row.tag = UI.Text(row, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "RIGHT")
            row.tag:SetPoint("RIGHT", -2, 0)
            row.text = UI.Text(row, 11)
            row.text:SetJustifyV("TOP")
            row:SetScript("OnEnter", function(self)
                UI.ItemEnter(self)
                -- a material: what's on hand, where, and on your alts
                local soh = self.soh
                if not (soh and self.itemID and GameTooltip:IsOwned(self)) then return end
                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine("Needed", tostring(soh.need), UI.ACCENT[1], UI.ACCENT[2], UI.ACCENT[3], UI.INK[1], UI.INK[2], UI.INK[3])
                local function line(label, n, r, g, b)
                    if n > 0 then GameTooltip:AddDoubleLine(label, tostring(n), r or UI.INK[1], g or UI.INK[2], b or UI.INK[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
                end
                line("In bags", soh.bags, UI.RGB(UI.GOOD_RGB))
                line("In the bank", soh.bank)
                line("In the mail", soh.mail)
                if soh.bags + soh.bank + soh.mail == 0 then GameTooltip:AddLine("None on this character", UI.RGB(UI.BAD_RGB)) end
                for name, data in pairs(Alts.RealmTable()) do
                    if name ~= soh.who then
                        local b, k, m = Holdings(name)
                        local n = (b[self.itemID] or 0) + (k[self.itemID] or 0) + (m[self.itemID] or 0)
                        if n > 0 then
                            GameTooltip:AddDoubleLine(Alts.Display(name), tostring(n), UI.QualityColor(1))
                        end
                    end
                end
                local missing = soh.need - soh.bags
                if missing > 0 then
                    GameTooltip:AddLine(soh.bags + soh.bank + soh.mail >= soh.need
                        and ("Take %d out of the bank or mail first."):format(missing)
                        or ("Short by %d."):format(soh.need - soh.bags - soh.bank - soh.mail), UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3], true)
                end
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", UI.HideTip)
            row:SetScript("OnMouseDown", function(self, button)
                if self.make and button == "LeftButton" and not IsModifiedClick("CHATLINK") then
                    local nx = NextMake(Alts.MyName())
                    JQ.Try("request plan popout: make", MakePrepare, (nx or self.make).id)
                end
            end)
            row:SetScript("OnClick", function(self)
                -- a "make" row crafts; any other item row links the item with shift
                if self.make and not IsModifiedClick("CHATLINK") then
                    JQ.Try("request plan popout: make", StartChain, self.make)
                else
                    UI.ItemClick(self)
                end
            end)
            -- dragging a row moves the popout, like dragging its background
            row:RegisterForDrag("LeftButton")
            row:SetScript("OnDragStart", function() mini:GetScript("OnDragStart")(mini) end)
            row:SetScript("OnDragStop", function() mini:GetScript("OnDragStop")(mini) end)
            mini.lines[i] = row
        end
        local indent = (d.deep and 32) or (d.sub and 16) or 0
        local w = MINI_W - 20 - indent
        if d.gap or d.head then y = y + (i > 1 and 6 or 0) end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 10 + indent, -y)
        row:SetWidth(w)
        row.itemID = d.item
        row.make = d.make
        row.soh = d.soh
        row.text:ClearAllPoints()
        local h
        if d.item then
            row.icon:SetTexture(UI.ItemIcon(d.item))
            row.icon:Show()
            row.tag:SetText(d.tag or "")
            row.tag:Show()
            row.text:SetWordWrap(false)
            row.text:SetPoint("TOPLEFT", 20, -2)
            row.text:SetPoint("RIGHT", row.tag, "LEFT", -6, 0)
            row.icon:ClearAllPoints()
            row.icon:SetPoint("TOPLEFT", 1, -1)
            row.tag:ClearAllPoints()
            row.tag:SetPoint("TOPRIGHT", -2, -2)
            row.text:SetText(d.text)
            row:EnableMouse(true)
            h = 17
        else
            row.icon:Hide()
            row.tag:Hide()
            row.text:SetWordWrap(true)
            row.text:SetPoint("TOPLEFT")
            row.text:SetWidth(w - (d.auto and 50 or 0))
            -- (the step to do now is an inverted block: its text in one colour, the window's)
            row.text:SetText(d.cur and (d.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) or d.text)
            row:EnableMouse(false)
            h = math.max(MINI_LINE, math.ceil(row.text:GetStringHeight() or 0))
        end
        if d.auto then
            row.check = row.check or AutoCheck(row)
            row.check.kind = d.auto
            row.check:SetOn(AutoOn(d.auto))
            row.check:Show()
        elseif row.check then
            row.check:Hide()
        end
        if d.cur then
            UI.InvertText(row.text, true)
        elseif d.head or d.now then
            UI.InvertText(row.text, false)
        else
            UI.InvertText(row.text, false, UI.RGB(UI.MUTED))
        end
        -- the step to do now: an amber block behind it (not under its auto switch)
        if d.cur and not row.curBg then
            row.curBg = row:CreateTexture(nil, "BACKGROUND")
            row.curBg:SetColorTexture(UI.RGB(UI.ACCENT, 1))
        end
        if row.curBg then
            row.curBg:ClearAllPoints()
            row.curBg:SetPoint("TOPLEFT", -7, 1)
            row.curBg:SetPoint("BOTTOMRIGHT", d.auto and -48 or 2, -1)
            row.curBg:SetShown(d.cur and true or false)
        end
        row:SetAlpha((d.item and not d.now) and 0.6 or ((d.gap and not d.now) and 0.6 or 1))
        -- progress: a thin bar under the row (made so far, steps done)
        if d.prog and d.prog.total > 0 then
            if not row.bar then
                row.barBg = row:CreateTexture(nil, "ARTWORK")
                row.barBg:SetColorTexture(UI.RGB(UI.INK, 0.10))
                row.barBg:SetHeight(3)
                row.bar = row:CreateTexture(nil, "OVERLAY")
                row.bar:SetHeight(3)
            end
            -- (on the amber block of the step to do now, the bar is drawn in the window's colour)
            if d.cur then
                row.barBg:SetColorTexture(UI.RGB(UI.BG, 0.25))
                row.bar:SetColorTexture(UI.RGB(UI.BG, 1))
            else
                row.barBg:SetColorTexture(UI.RGB(UI.INK, 0.10))
                row.bar:SetColorTexture(UI.RGB(UI.ACCENT, 0.9))
            end
            h = h + 5
            row.barBg:ClearAllPoints()
            row.barBg:SetPoint("BOTTOMLEFT", d.item and 20 or 0, 0)
            row.barBg:SetPoint("BOTTOMRIGHT", 0, 0)
            local frac = math.max(0, math.min(1, d.prog.done / d.prog.total))
            local width = (w - (d.item and 20 or 0)) * frac
            row.bar:ClearAllPoints()
            row.bar:SetPoint("BOTTOMLEFT", row.barBg, "BOTTOMLEFT")
            row.bar:SetWidth(math.max(0.01, width))
            row.bar:SetShown(frac > 0)
            row.barBg:Show()
        elseif row.bar then
            row.bar:Hide()
            row.barBg:Hide()
        end
        row:SetHeight(h)
        row:Show()
        y = y + h + 2
    end
    for i = #lines + 1, #mini.lines do mini.lines[i]:Hide() end

    -- this character's step, as one button (the Plans page's "Next:" line has the same one)
    local b = mini.action
    local pick = trading and Learn.TradeStep() or Learn.NextStep()
    if pick then
        b.text:SetText(pick[1])
        b.run = pick[2]
        b.prep = pick[4]
        b.why = (not pick[3]) and pick[5] or nil
        b:SetEnabledLook(pick[3] and true or false)
        b:Show()
    else
        b:Hide()
    end
    mini:SetHeight(y + 38)
    mini:Show()
end

-- Redraw shortly (many events arrive together). show = a hidden popout comes back.
function QueueMini(show)
    if not (db and JQ.IsEnabled(KEY)) then return end
    if show then miniHidden = false end
    if miniQueued then return end
    miniQueued = true
    C_Timer.After(0.3, function()
        miniQueued = false
        JQ.Try("requests: checking the bank run", TidyOwn)
        JQ.Try("requests: checking the mail was collected", CheckCollected)
        JQ.Try("requests: automatic steps", AutoRun)
        JQ.Try("request plan popout", RefreshMini)
    end)
end

-- (the Send mats panel calls this when it moves: the popout sits beside it)
JQ.QueuePlanPopout = function() QueueMini() end

JQ.byKey[MINI_KEY].onEnable = function() QueueMini(true) end
JQ.byKey[MINI_KEY].onDisable = function() if mini then mini:Hide() end end

-------------------------------------------------------------------------------
--  Profession window side panel
-------------------------------------------------------------------------------
local side

-- The modern profession window (ProfessionsFrame, which WoW Forever uses):
-- the recipe its form shows, and that recipe's basic reagents.
local function ModernForm()
    local page = ProfessionsFrame and ProfessionsFrame:IsShown() and ProfessionsFrame.CraftingPage
    local form = page and page:IsShown() and page.SchematicForm
    return form, page
end

local function ModernReagents()
    local form = ModernForm()
    if not (form and form.GetRecipeInfo) then return nil end
    local ok, info = pcall(form.GetRecipeInfo, form)
    if not (ok and info and info.recipeID) then return nil end
    local T = C_TradeSkillUI
    local schematic = T and T.GetRecipeSchematic and T.GetRecipeSchematic(info.recipeID, false)
    local list = {}
    for _, slot in ipairs(schematic and schematic.reagentSlotSchematics or {}) do
        local basic = not (Enum and Enum.CraftingReagentType) or slot.reagentType == Enum.CraftingReagentType.Basic
        local reagent = slot.reagents and slot.reagents[1]
        if basic and reagent and reagent.itemID then
            list[#list + 1] = { id = reagent.itemID, per = slot.quantityRequired or 1 }
        end
    end
    return info.name or (schematic and schematic.name), list, info.recipeID
end

-- The game's own "how many" box under the recipe, if there is one.
local function GameCraftCount()
    local _, page = ModernForm()
    local box = page and page.CreateMultipleInputBox
    if box and box.GetValue then
        local ok, v = pcall(box.GetValue, box)
        if ok and tonumber(v) then return tonumber(v) end
    end
    if TradeSkillInputBox and TradeSkillInputBox.GetNumber then return TradeSkillInputBox:GetNumber() end
end

local function Reagents()
    -- returns recipeName, { {id, perCraft}, ... }
    local list = {}
    if ProfessionsFrame and ProfessionsFrame:IsShown() then
        return ModernReagents()
    end
    if CraftFrame and CraftFrame:IsShown() and GetCraftSelectionIndex then
        local i = GetCraftSelectionIndex()
        if not i or i == 0 then return nil end
        local name = GetCraftInfo(i)
        for j = 1, (GetCraftNumReagents(i) or 0) do
            local _, _, count = GetCraftReagentInfo(i, j)
            local link = GetCraftReagentItemLink(i, j)
            local id = link and tonumber(link:match("item:(%d+)"))
            if id then list[#list + 1] = { id = id, per = count or 1 } end
        end
        return name, list
    end
    if TradeSkillFrame and TradeSkillFrame:IsShown() and GetTradeSkillSelectionIndex then
        local i = GetTradeSkillSelectionIndex()
        if not i or i == 0 then return nil end
        local name, kind = GetTradeSkillInfo(i)
        if kind == "header" or kind == "subheader" then return nil end
        for j = 1, (GetTradeSkillNumReagents(i) or 0) do
            local _, _, count = GetTradeSkillReagentInfo(i, j)
            local link = GetTradeSkillReagentItemLink(i, j)
            local id = link and tonumber(link:match("item:(%d+)"))
            if id then list[#list + 1] = { id = id, per = count or 1 } end
        end
        return name, list
    end
end

-- What this character has (bags live + recorded bank + incoming mail) and what alts can give.
-- What who (this character by default) has of id, and what the others of its
-- faction can give it.
local function HaveAndAlts(id, who)
    local me = Alts.MyName()
    who = who or me
    local data = Alts.RealmTable()[who] or {}
    local bags, bank = Holdings(who)
    local have = (bags[id] or 0) + (bank[id] or 0) + ((data.mail or {})[id] or 0)
    local alts = 0
    local faction = who == me and UnitFactionGroup("player") or data.faction
    for name, d in pairs(Alts.RealmTable()) do
        if name ~= who and (not faction or not d.faction or d.faction == faction) then
            local b, k, m = Holdings(name)
            alts = alts + math.max(0, (b[id] or 0) + (k[id] or 0) + (m[id] or 0) - Keep(id) - QuestKeep(name, id))
        end
    end
    return have, alts
end

-------------------------------------------------------------------------------
--  Price a recipe: type any profession recipe (learned or not, any profession,
--  enchants too) in the Plans page and see what its materials cost by the
--  last auction scan, what you and your alts already hold, and a Plan button.
-------------------------------------------------------------------------------
do
local priceFind = { pick = nil }
Learn.priceFind = priceFind

local allRecipes, matNames
local function AllRecipes()
    if allRecipes then return allRecipes end
    allRecipes = {}
    -- (an enchant makes no item: its spell is what has a tooltip)
    local spells = {}
    for _, blob in ipairs(JQ.RECIPE_SPELLS or {}) do
        for prof, name, spell in blob:gmatch("([^\t\n]*)\t([^\t\n]*)\t(%d+)\n") do spells[prof .. "\t" .. name] = tonumber(spell) end
    end
    for _, blob in ipairs(JQ.TRADE_RECIPES or {}) do
        for prof, name, out, n, skill, trainer, mats in blob:gmatch("([^\t\n]*)\t([^\t\n]*)\t(%d+)\t(%d+)\t(%d+)\t(%d)\t([^\n]*)\n") do
            local e = { prof = prof, name = name, out = tonumber(out), n = math.max(1, tonumber(n) or 1),
                        skill = tonumber(skill) or 0, trainer = trainer == "1", mats = {} }
            for rid, q in mats:gmatch("(%d+):(%d+)") do e.mats[#e.mats + 1] = { id = tonumber(rid), q = tonumber(q) } end
            if e.out == 0 then e.spell = spells[prof .. "\t" .. name] end
            if #e.mats > 0 then allRecipes[#allRecipes + 1] = e end
        end
    end
    table.sort(allRecipes, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.prof < b.prof
    end)
    return allRecipes
end

-- A material's name: live item info, else the list that comes with JaseTools.
local function MatName(id)
    local name, q = UI.ItemNameQuality(id)
    if name:sub(1, 5) ~= "item:" then return name, q end
    if not matNames then
        matNames = {}
        for _, blob in ipairs(JQ.RECIPE_MATS or {}) do
            for mid, mq, mat in blob:gmatch("(%d+)\t(%d*)\t([^\n]*)\n") do matNames[tonumber(mid)] = { mat, tonumber(mq) or 1 } end
        end
    end
    local m = matNames[id]
    if m then return m[1], m[2] end
    return name, q
end

local function MatText(id, n)
    local name, q = MatName(id)
    local r, g, b = UI.QualityColor(q)
    return ("%d |cff%02x%02x%02x%s|r"):format(n, r * 255, g * 255, b * 255, name)
end

-- What making qty of a material from its own materials costs (by a trainer
-- recipe that makes it), or nil: cost, recipe.
local function MakeCost(id, qty)
    Learn.Able(0)   -- builds Learn.byOut
    local best, bestRec
    for _, rec in ipairs((Learn.byOut or {})[id] or {}) do
        local crafts = math.ceil(qty / rec.n)
        local total, ok = 0, true
        for rid, q in pairs(rec.r) do
            if not IsVendor(rid) then
                local c = CostToBuy(rid, crafts * q)
                if not c then ok = false; break end
                total = total + c
            end
        end
        if ok and (not best or total < best) then best, bestRec = total, rec end
    end
    return best, bestRec
end

local function Crafts()
    local n = tonumber(priceFind.countBox and priceFind.countBox:GetText() or "") or 1
    return math.max(1, math.min(n, 9999))
end

local function PriceMatches(needle)
    local out = {}
    for _, e in ipairs(AllRecipes()) do
        if e.name:lower():find(needle, 1, true) then out[#out + 1] = e end
    end
    return out
end

-- One material of n crafts: the cheaper of buying it and making it.
-- Returns cost (nil: no price), text, source.
local function MatPrice(id, qty)
    if IsVendor(id) then return 0, "  |cff" .. UI.MUTED_HEX .. "vendor|r" end
    local c, enough, src, age = CostToBuy(id, qty)
    local mk, rec = MakeCost(id, qty)
    local from = src and FromScan(src, age)
    if c and mk and mk < c then
        return mk, ("  |cff" .. UI.INK_HEX .. "%s|r  |cff" .. UI.GOOD .. "or make for %s (%s)|r"):format(Money(c), Money(mk), rec.prof), from
    elseif c then
        return c, ("  |cff" .. UI.INK_HEX .. "%s|r%s"):format(Money(c), enough == false and "  |cff" .. UI.WARN .. "(fewer listed)|r" or ""), from
    elseif mk then
        return mk, ("  |cff" .. UI.GOOD .. "make for %s (%s)|r"):format(Money(mk), rec.prof), from
    end
    return nil, "  |cff" .. UI.BAD .. "no price yet|r", from
end

local function RecipeCost(e, n)
    local total, unpriced = 0, 0
    for _, m in ipairs(e.mats) do
        local c = MatPrice(m.id, m.q * n)
        if c then total = total + c else unpriced = unpriced + 1 end
    end
    return total, unpriced
end

local MAX_MATCHES = 12

function Learn.PriceRows(add)
    local box = priceFind.box
    local needle = box and box:Needle() or ""
    if #needle < 3 then return end
    local matches = PriceMatches(needle)
    local n = Crafts()
    add({ head = "Recipe prices" })
    if #matches == 0 then
        add({ text = "No recipe has \"" .. needle .. "\" in its name.", muted = true, indent = true })
        return
    end
    local pick
    for _, e in ipairs(matches) do
        if priceFind.pick == e or e.name:lower() == needle then pick = pick or e end
    end
    if #matches == 1 then pick = matches[1] end

    if not pick then
        for i, e in ipairs(matches) do
            if i > MAX_MATCHES then
                add({ text = ("and %d more: type more of the name"):format(#matches - MAX_MATCHES), muted = true, indent = true })
                break
            end
            local total, unpriced = RecipeCost(e, n)
            add({ icon = e.out > 0 and e.out or nil, spell = e.spell, indent = true,
                  text = ("%s  |cff" .. UI.MUTED_HEX .. "%s %d - %s|r"):format(e.name, e.prof, e.skill,
                      total > 0 and (("about %s"):format(Money(total)) .. (unpriced > 0 and (", %d unpriced"):format(unpriced) or "")) or "no prices yet"),
                  button = "Price", enabled = true, action = function() priceFind.pick = e end })
        end
        return
    end

    local e = pick
    add({ icon = e.out > 0 and e.out or nil, spell = e.spell, indent = true,
          text = ("|cff" .. UI.ACCENT_HEX .. "%s|r  |cff" .. UI.MUTED_HEX .. "%s %d, %s%s|r"):format(e.name, e.prof, e.skill,
              e.trainer and "from a trainer" or "from a recipe or pattern",
              n > 1 and (" - for " .. n .. " crafts") or ""),
          button = #matches > 1 and "Back to list" or nil, enabled = true,
          action = #matches > 1 and function() priceFind.pick = nil end or nil })
    local total, unpriced, from = 0, 0, nil
    local list = {}
    for _, m in ipairs(e.mats) do
        local qty = m.q * n
        list[#list + 1] = { id = m.id, per = m.q }
        local have, alts = HaveAndAlts(m.id)
        local c, priceText, src = MatPrice(m.id, qty)
        if c then total = total + c else unpriced = unpriced + 1 end
        from = from or src
        add({ icon = m.id, itemID = m.id, indent = true,
              text = MatText(m.id, qty) .. priceText .. ("  |cff" .. UI.MUTED_HEX .. "you %d, alts %d|r"):format(have, alts) })
    end
    add({ indent = true,
          text = (total > 0 and ("About |cff" .. UI.INK_HEX .. "%s|r for it all"):format(Money(total)) or "No prices yet")
              .. (unpriced > 0 and total > 0 and (", %d without a price"):format(unpriced) or "")
              .. (from and ("  |cff" .. UI.MUTED_HEX .. "(prices: %s)|r"):format(from) or ""),
          button = "Plan", enabled = true,
          action = function()
              PlanConfirm("Recipe: " .. e.name, list, n, e.name, nil, nil, function()
                  if win and win:IsShown() then win:Refresh() end
              end)
          end })
    -- what the made item sells for (Market, when it's on): one more line
    if e.out > 0 and JQ.Market and JQ.Market.PriceLine then
        -- (item made, what one craft's materials cost: nil unless every one has a price,
        -- how many a craft makes)
        local ok, line = pcall(JQ.Market.PriceLine, e.out, (total > 0 and unpriced == 0) and total / n or nil, e.n)
        if ok and type(line) == "string" and line ~= "" then
            add({ icon = e.out, indent = true, muted = true, text = line })
        end
    end
    if total == 0 and unpriced > 0 then
        add({ text = "Scan the auction house with Mastercraft or Auctionator to get prices.", muted = true, indent = true })
    end
end
end -- price a recipe

-------------------------------------------------------------------------------
--  Vendor items (never requested) and the recipe index (for drill-down)
-------------------------------------------------------------------------------
-- Common reagents sold by vendors; any item a vendor sells unlimited is added
-- when you open that vendor (JaseQoLDB.vendorItems), so Forever's own count too.
local VENDOR = {}
for _, id in ipairs({
    2320, 2321, 4291, 8343, 14341,                               -- threads
    2324, 2325, 2604, 2605, 4340, 4341, 4342, 6260, 6261, 10290,  -- bleach, dyes
    3371, 3372, 8925, 18256,                                      -- vials
    2880, 3466, 3857,                                             -- flux, coal
    4289, 2678, 2692, 3713, 17194, 159, 1179, 2596,              -- salt, spices, drinks
    6217, 4470, 11291,                                            -- rods, wood
    4399, 4400, 5140, 10647, 10648, 7191,                         -- engineering
    2928, 2930, 5173, 8923, 8924,                                 -- poison reagents
}) do VENDOR[id] = true end

function IsVendor(id)
    return VENDOR[id] or (JaseQoLDB.vendorItems and JaseQoLDB.vendorItems[id]) or false
end

local function LearnVendor()
    if not (GetMerchantNumItems and GetMerchantItemInfo) then return end
    JaseQoLDB.vendorItems = JaseQoLDB.vendorItems or {}
    for i = 1, GetMerchantNumItems() or 0 do
        local id = GetMerchantItemID and GetMerchantItemID(i)
        if not id then
            local link = GetMerchantItemLink and GetMerchantItemLink(i)
            id = link and tonumber(link:match("item:(%d+)"))
        end
        local _, _, price, quantity, numAvailable = GetMerchantItemInfo(i)
        if id and numAvailable == -1 then JaseQoLDB.vendorItems[id] = true end
        -- what it costs here, for vendor flips (MarketToday.lua): p = copper each, lim = limited supply
        if id and type(price) == "number" and price > 0 then
            JaseQoLDB.vendorPrices = JaseQoLDB.vendorPrices or {}
            JaseQoLDB.vendorPrices[id] = { p = math.ceil(price / math.max(1, quantity or 1)), lim = numAvailable ~= -1 or nil }
        end
    end
end

-- What makes what: recorded from your profession windows.
-- JaseQoLDB.recipeIndex[outputItemID] = { n = made per craft, r = {[reagentID] = qty}, by = {[character] = true} }
local function Index()
    JaseQoLDB.recipeIndex = JaseQoLDB.recipeIndex or {}
    return JaseQoLDB.recipeIndex
end

-- line: the skill line of the profession window it was read in (so "make"
-- can open that window by itself later)
local function Record(outID, n, reagents, line)
    if not outID or not next(reagents) then return end
    local idx = Index()
    local e = idx[outID] or { by = {} }
    e.n, e.r = math.max(1, n or 1), reagents
    if line then e.line = line end
    e.by[Alts.MyName()] = true
    idx[outID] = e
end

local function ScanRecipes()
    local T = C_TradeSkillUI
    if T and T.GetAllRecipeIDs and ProfessionsFrame and ProfessionsFrame:IsShown() then
        if (T.IsTradeSkillLinked and T.IsTradeSkillLinked()) or (T.IsTradeSkillGuild and T.IsTradeSkillGuild()) then return end
        local line
        if T.GetBaseProfessionInfo then
            local ok, prof = pcall(T.GetBaseProfessionInfo)
            line = ok and type(prof) == "table" and prof.professionID or nil
        end
        for _, id in ipairs(T.GetAllRecipeIDs() or {}) do
            local info = T.GetRecipeInfo and T.GetRecipeInfo(id)
            if info and info.learned then
                local sch = T.GetRecipeSchematic and T.GetRecipeSchematic(id, false)
                if sch and sch.outputItemID then
                    local r = {}
                    for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
                        local basic = not (Enum and Enum.CraftingReagentType) or slot.reagentType == Enum.CraftingReagentType.Basic
                        local reagent = slot.reagents and slot.reagents[1]
                        if basic and reagent and reagent.itemID then r[reagent.itemID] = slot.quantityRequired or 1 end
                    end
                    Record(sch.outputItemID, sch.quantityMin, r, line)
                end
            end
        end
        return
    end
    if TradeSkillFrame and TradeSkillFrame:IsShown() and GetNumTradeSkills then
        if IsTradeSkillLinked and IsTradeSkillLinked() then return end
        for i = 1, GetNumTradeSkills() do
            local _, kind = GetTradeSkillInfo(i)
            local link = kind ~= "header" and GetTradeSkillItemLink and GetTradeSkillItemLink(i)
            local out = link and tonumber(link:match("item:(%d+)"))
            if out then
                local r = {}
                for j = 1, GetTradeSkillNumReagents(i) or 0 do
                    local _, _, q = GetTradeSkillReagentInfo(i, j)
                    local rl = GetTradeSkillReagentItemLink(i, j)
                    local rid = rl and tonumber(rl:match("item:(%d+)"))
                    if rid then r[rid] = q or 1 end
                end
                Record(out, GetTradeSkillNumMade and GetTradeSkillNumMade(i) or 1, r)
            end
        end
    end
end

-- The full picture for N crafts: what you have, what alts send, what's bought
-- from a vendor, and - when nobody has enough of something you can make - the
-- crafts and their own reagents (up to three levels down).
-- rows: { id, need, have, alts, depth, kind = ok|alts|vendor|make|missing, make }
-- Is making still the cheaper way (the "only when cheaper" switch)? Buying it
-- made against buying what it's made from, by the last scan; no price: make.
-- sure: a missing price means no (for a chain: medium leather from light
-- leather from scraps is only followed down when the prices say so).
local function CheaperToMake(id, qty, rec, sure)
    if not JQ.IsEnabled(CHEAP_KEY) then return true end
    local buy = CostToBuy(id, qty)
    if not buy then return not sure end
    local makes = math.ceil(qty / math.max(1, rec.n or 1))
    local cost = 0
    for rid, q in pairs(rec.r) do
        if not IsVendor(rid) then
            local c = CostToBuy(rid, q * makes)
            if not c then return not sure end
            cost = cost + c
        end
    end
    return cost < buy
end

-- Is having an alt make qty of id worth it? What anyone already holds of its
-- materials costs nothing (less what this plan counts on: used, usedAlts);
-- the rest is priced against buying it made.
function Learn.WouldHelp(id, qty, who, used, usedAlts)
    if not MakeAllowed(id) then return false end
    local maker = Learn.OtherMaker(id, who)
    local rec = maker and MakeRecipe(id, maker)
    if not (rec and rec.r) then return false end
    if not JQ.IsEnabled(CHEAP_KEY) then return true end
    local buy = CostToBuy(id, qty)
    if not buy then return true end
    local crafts, cost = math.ceil(qty / math.max(1, rec.n or 1)), 0
    for rid, q in pairs(rec.r) do
        if not IsVendor(rid) then
            local h, a = HaveAndAlts(rid, who)
            local short = q * crafts - math.max(0, h - (used and used[rid] or 0)) - math.max(0, a - (usedAlts and usedAlts[rid] or 0))
            if short > 0 then
                local c = CostToBuy(rid, short)
                if not c then return true end
                cost = cost + c
            end
        end
    end
    return cost < buy
end

-- opts = { who = the character it's for (this one), preHave / preAlts = {[id] = n}
-- what other plans already count on from its own stock / from the alts,
-- helping = true: it crafts this for an alt (made whatever it costs, and
-- nobody else is asked to craft for it) }.
-- Also returns usedHave: what this plan counts on from who's stock (pre included).
local function Breakdown(list, crafts, opts)
    opts = opts or {}
    local rows, request = {}, {}
    local tot = { request = 0, vendor = 0, still = 0, help = 0 }
    local usedHave, usedAlts = {}, {}
    for id, n in pairs(opts.preHave or {}) do usedHave[id] = n end
    for id, n in pairs(opts.preAlts or {}) do usedAlts[id] = n end
    local idx = Index()
    local me = opts.who or Alts.MyName()
    local function walk(id, need, depth, seen, nested)
        local haveAll, altsAll = HaveAndAlts(id, me)
        local row = { id = id, need = need, have = haveAll, alts = altsAll, depth = depth }
        rows[#rows + 1] = row
        local have = math.max(0, haveAll - (usedHave[id] or 0))
        local fromHave = math.min(need, have)
        usedHave[id] = (usedHave[id] or 0) + fromHave
        local short = need - fromHave
        if short <= 0 then row.kind = "ok"; return end
        if IsVendor(id) then
            row.kind, row.buy = "vendor", short
            tot.vendor = tot.vendor + short
            return
        end
        local alts = math.max(0, altsAll - (usedAlts[id] or 0))
        local fromAlts = math.min(short, alts)
        usedAlts[id] = (usedAlts[id] or 0) + fromAlts
        if fromAlts > 0 then request[id] = (request[id] or 0) + fromAlts end
        local still = short - fromAlts
        if still <= 0 then row.kind = "alts"; return end
        -- only what this character makes itself: an alt's recipe is no use to it
        local rec = idx[id]
        local theirs
        if rec and not (rec.r and rec.by and rec.by[me]) then rec = nil end
        if not rec then
            -- not read from its own profession window: smelting is known up front
            local known, can = MakeRecipe(id, me)
            if known and can then rec = { n = known.n, r = known.r, by = { [me] = true } } end
        end
        -- a recipe this character hasn't learned but can (the trainer has it at its
        -- skill, or the leveling plan gets there): made all the same, after learning it
        local learn
        if not (rec and rec.r and rec.by and rec.by[me]) then
            learn = Learn.Able(id, me, opts.reach)
            if learn then rec = { n = learn.n, r = learn.r, by = { [me] = true } } end
        end
        if not rec then theirs = Learn.OtherMaker(id, me) or nil end
        -- what a made material is made from is bought rather than made in its
        -- turn, unless making it is known to be cheaper or what it takes is
        -- already with you or your alts (ore in the bank for the bars)
        local deeper = true
        if nested and rec and rec.r then
            deeper = CheaperToMake(id, still, rec, true)
            if not deeper then
                deeper = true
                local crafts = math.ceil(still / (rec.n or 1))
                for rid, q in pairs(rec.r) do
                    if not IsVendor(rid) then
                        local h, a = HaveAndAlts(rid, me)
                        if math.max(0, h - (usedHave[rid] or 0)) + math.max(0, a - (usedAlts[rid] or 0)) < q * crafts then deeper = false end
                    end
                end
            end
        end
        if rec and rec.r and depth < 3 and not seen[id] and ((opts.helping and depth == 0) or (MakeAllowed(id) and deeper and CheaperToMake(id, still, rec))) then
            local makes = math.ceil(still / (rec.n or 1))
            row.kind, row.make, row.makeQty = "make", makes, still
            row.maker = "you"
            row.learn = learn
            seen[id] = true
            for rid, q in pairs(rec.r) do walk(rid, q * makes, depth + 1, seen, true) end
            seen[id] = nil
        else
            -- not seen anywhere yet: still asked for, the plan lists it as short
            -- (theirs: the alt that could make it)
            row.kind, row.buyQty, row.theirs = "missing", still, theirs
            request[id] = (request[id] or 0) + still
            -- (help: that alt is to make it and send it)
            if theirs and not opts.helping and Learn.WouldHelp(id, still, me, usedHave, usedAlts) then
                row.help = theirs
                tot.help = tot.help + still
            else
                tot.still = tot.still + still
            end
        end
    end
    for _, e in ipairs(list or {}) do walk(e.id, e.per * crafts, 0, {}) end
    for _, n in pairs(request) do tot.request = tot.request + n end
    return rows, request, tot, usedHave
end

local function BuildSide(parent)
    side = CreateFrame("Frame", "JaseQoLRequestPanel", UIParent)
    -- (never narrower or shorter than the panel now lets you drag it: a size saved before the columns came)
    side:SetSize(math.max(280, (db.sideSize and db.sideSize[1]) or 340), math.max(240, (db.sideSize and db.sideSize[2]) or 320))
    side:SetResizable(true)
    if side.SetResizeBounds then side:SetResizeBounds(280, 240, 700, 800) end
    side:SetFrameStrata("HIGH")
    UI.Surface(side, 0.96)
    side:EnableMouse(true)
    side:SetMovable(true)
    side:RegisterForDrag("LeftButton")
    side:SetScript("OnDragStart", side.StartMoving)
    side:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        db.sidePos = { p, rp, x, y }
    end)

    side.title = UI.Text(side, 13, UI.Accent())
    side.title:SetPoint("TOPLEFT", 10, -8)
    side.title:SetText("Plan mats")
    -- x: away until the profession window is opened again
    local closeSide = UI.Button(side, "x", 18, 18)
    closeSide:SetPoint("TOPRIGHT", -6, -6)
    closeSide.text:ClearAllPoints()
    closeSide.text:SetPoint("CENTER")
    closeSide:SetScript("OnClick", function() side:Hide() end)
    closeSide:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Hide until you open the profession window again", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:Show()
    end)
    closeSide:SetScript("OnLeave", UI.HideTip)
    side.recipe = UI.Text(side, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    side.recipe:SetPoint("TOPLEFT", 10, -26)
    side.recipe:SetPoint("RIGHT", -30, 0)

    local qtyLabel = UI.Text(side, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    qtyLabel:SetPoint("TOPLEFT", 10, -48)
    qtyLabel:SetText("Crafts")
    side.qty = CreateFrame("EditBox", nil, side)
    side.qty:SetSize(50, 20)
    side.qty:SetPoint("LEFT", qtyLabel, "RIGHT", 8, 0)
    side.qty:SetAutoFocus(false)
    side.qty:SetNumeric(true)
    side.qty:SetMaxLetters(4)
    side.qty:SetJustifyH("CENTER")
    UI.SetFont(side.qty, 12)
    UI.Rule(side.qty, "BOTTOM"):SetColorTexture(UI.RGB(UI.MUTED, 0.7))
    side.qty:SetText("1")
    side.qty:SetScript("OnTextChanged", function() side:Refresh() end)
    side.qty:SetScript("OnEnterPressed", side.qty.ClearFocus)
    side.qty:SetScript("OnEscapePressed", side.qty.ClearFocus)
    -- headings, each over its own column: click one to sort by it (the usual
    -- order is the recipe's own, with what a material is made from under it)
    db.sideSort = db.sideSort or {}
    side.heads = {}
    do
        local function resort()
            for _, o in ipairs(side.heads) do o:Update() end
            side:Refresh()
        end
        local prev
        for i, c in ipairs({ { "Alts", "alts" }, { "Have", "have" }, { "Need", "need" } }) do
            local h = UI.SortHeading(side, c[1], c[2], db.sideSort, resort, "RIGHT")
            h:SetWidth(44)
            if prev then h:SetPoint("RIGHT", prev, "LEFT", 0, 0) else h:SetPoint("TOPRIGHT", -10, -72) end
            prev = h
            side.heads[i] = h
        end
        local h = UI.SortHeading(side, "Material", "name", db.sideSort, resort, "LEFT")
        h:SetWidth(90)
        h:SetPoint("TOPLEFT", 10, -72)
        side.heads[4] = h
    end

    side.rows = {}
    for i = 1, 20 do
        local r = CreateFrame("Button", nil, side)
        r:SetHeight(22)
        r:SetPoint("TOPLEFT", 10, -90 - (i - 1) * 24)
        r:SetPoint("RIGHT", side, "RIGHT", -10, 0)
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(18, 18)
        r.icon:SetPoint("LEFT")
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        -- a column a number, each under its heading
        r.alts = UI.Text(r, 11, nil, nil, nil, "RIGHT")
        r.alts:SetPoint("RIGHT")
        r.alts:SetWidth(44)
        r.have = UI.Text(r, 11, nil, nil, nil, "RIGHT")
        r.have:SetPoint("RIGHT", r.alts, "LEFT", 0, 0)
        r.have:SetWidth(44)
        r.need = UI.Text(r, 11, nil, nil, nil, "RIGHT")
        r.need:SetPoint("RIGHT", r.have, "LEFT", 0, 0)
        r.need:SetWidth(44)
        r.name = UI.Text(r, 11)
        r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
        r.name:SetPoint("RIGHT", r.need, "LEFT", -4, 0)
        r:SetScript("OnEnter", function(self)
            UI.ItemEnter(self)
            -- the note beside the name (make 3, learn it first...) in full
            if self.note and GameTooltip:IsOwned(self) then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(self.note, UI.ACCENT[1], UI.ACCENT[2], UI.ACCENT[3], true)
                GameTooltip:Show()
            end
        end)
        r:SetScript("OnLeave", UI.HideTip)
        r:SetScript("OnClick", UI.ItemClick)
        side.rows[i] = r
    end

    side.summary = UI.Text(side, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    side.summary:SetPoint("BOTTOMLEFT", 10, 40)
    if side.summary.SetMaxLines then side.summary:SetMaxLines(3) end
    side.summary:SetPoint("RIGHT", -10, 0)
    side.summary:SetWordWrap(true)

    side.request = UI.Button(side, "Plan", 110, 24)
    side.request:SetPoint("BOTTOMLEFT", 10, 10)
    side.request:SetScript("OnClick", function()
        local name, reagents = Reagents()
        if not (name and reagents and #reagents > 0) then return end
        local n = math.max(1, math.floor(tonumber(side.qty:GetText()) or 1))
        PlanConfirm((n > 1 and (n .. "x ") or "") .. name, reagents, n, name, nil, nil, function()
            if side:IsShown() then side:Refresh() end
            if win and win:IsShown() then win:Refresh() end
        end)
    end)
    local open = UI.Button(side, "Plans", 110, 24)
    open:SetPoint("BOTTOMRIGHT", -10, 10)
    open:SetScript("OnClick", function() JQ.Hub.Show("requests") end)

    local grip = CreateFrame("Button", nil, side)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function() side:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
        side:StopMovingOrSizing()
        db.sideSize = { side:GetWidth(), side:GetHeight() }
        local p, _, rp, x, y = side:GetPoint()
        db.sidePos = { p, rp, x, y }
        side:Refresh()
    end)
    side:SetScript("OnSizeChanged", function(self) if self:IsShown() then self:Refresh() end end)

    function side:Place(frame)
        self:ClearAllPoints()
        if db.sidePos then
            self:SetPoint(db.sidePos[1], UIParent, db.sidePos[2], db.sidePos[3], db.sidePos[4])
        else
            if frame == ProfessionsFrame then
                -- left side: Mastercraft and others put buttons on its right edge
                self:SetPoint("TOPRIGHT", frame, "TOPLEFT", -6, 0)
            else
                self:SetPoint("TOPLEFT", frame, "TOPRIGHT", -30, -12)
            end
        end
    end

    function side:Refresh()
        if not self:IsShown() then return end
        local name, list = Reagents()
        self.recipeName = name
        local n = tonumber(self.qty:GetText()) or 1
        if n < 1 then n = 1 end
        self.recipe:SetText(name and (name .. "  x" .. n) or "Pick a recipe")
        local rows, request, tot = Breakdown(list, n)
        -- sorted by a heading: one flat list (a copy: the sums below read rows as it came)
        local shown, flat = rows, false
        if db.sideSort and db.sideSort.key then
            shown, flat = {}, true
            for i, e in ipairs(rows) do shown[i] = e end
            UI.SortBy(shown, db.sideSort, function(e, key)
                if key == "name" then return (UI.ItemNameQuality(e.id)) or "" end
                return e[key] or 0
            end)
        end
        -- as many rows as the panel's height fits (it can be resized)
        local fits = math.max(1, math.floor((self:GetHeight() - 90 - 76) / 24))
        local hidden = math.max(0, #shown - math.min(fits, #self.rows))
        for i, r in ipairs(self.rows) do
            local e = shown[i]
            if e and i > fits then e = nil end
            if e then
                local iname, q = UI.ItemNameQuality(e.id)
                r.itemID = e.id
                local indent = flat and 0 or e.depth * 14
                r.icon:ClearAllPoints()
                r.icon:SetPoint("LEFT", indent, 0)
                r.icon:SetTexture(UI.ItemIcon(e.id))
                r.icon:SetDesaturated(e.kind == "vendor")
                local tag = ""
                if e.kind == "vendor" then
                    tag = "  |cff" .. UI.MUTED_HEX .. "vendor|r"
                elseif e.kind == "make" then
                    tag = ("  |cff" .. UI.ACCENT_HEX .. "make %d|r"):format(e.make)
                        .. (e.learn and ("  |cff" .. UI.WARN .. Learn.Text(e.learn) .. "|r") or "")
                elseif e.theirs then
                    tag = ("  |cff" .. UI.WARN .. "%s %s|r"):format(Alts.Display(e.theirs), e.help and "makes " .. (e.buyQty or 0) or "can make it")
                end
                r.name:SetText(iname .. tag)
                r.note = tag ~= "" and (tag:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s+", "")) or nil
                if e.kind == "vendor" then r.name:SetTextColor(UI.RGB(UI.MUTED)) else r.name:SetTextColor(UI.QualityColor(q)) end
                local hc = (e.kind == "ok") and UI.GOOD or (e.kind == "vendor" and UI.MUTED_HEX or UI.BAD)
                r.need:SetText(e.need)
                r.have:SetText(("|cff%s%d|r"):format(hc, e.have))
                r.alts:SetText(e.alts)
                r:Show()
            else
                r:Hide()
            end
        end
        self.short = request
        local parts = {}
        -- (first, so the three lines of room never cut it off)
        if hidden > 0 then parts[#parts + 1] = ("|cff" .. UI.WARN .. "%d more %s: drag the corner to make the panel taller.|r"):format(hidden, hidden == 1 and "row" or "rows") end
        if tot.request > 0 then parts[#parts + 1] = ("Plan: %d from your alts."):format(tot.request) end
        for _, e in ipairs(rows) do
            if e.kind == "make" then
                parts[#parts + 1] = ("Make %d %s."):format(e.make, (UI.ItemNameQuality(e.id)))
            end
        end
        if tot.help > 0 then parts[#parts + 1] = ("%d made by an alt."):format(tot.help) end
        if tot.vendor > 0 then parts[#parts + 1] = ("|cff" .. UI.MUTED_HEX .. "Buy %d from a vendor.|r"):format(tot.vendor) end
        if tot.still > 0 then parts[#parts + 1] = ("|cff" .. UI.BAD .. "%d not seen on any alt.|r"):format(tot.still) end
        if not list or #list == 0 then
            self.summary:SetText("")
        elseif tot.request == 0 and tot.vendor == 0 and #parts == 0 then
            self.summary:SetText("|cff" .. UI.GOOD .. "You have everything for this.|r")
        else
            self.summary:SetText(#parts > 0 and table.concat(parts, " ") or "|cff" .. UI.GOOD .. "You have everything you can't buy.|r")
        end
        -- (anything to fetch, ask for, make or buy: there is a plan to make)
        self.request:SetEnabledLook(list ~= nil and #list > 0)
    end

    side.elapsed = 0
    side:SetScript("OnUpdate", function(self, e)
        self.elapsed = self.elapsed + e
        if self.elapsed < 0.4 then return end
        self.elapsed = 0
        local name = Reagents()
        if name ~= self.lastName then
            self.lastName = name
            local n = GameCraftCount()
            if n and n > 0 and not self.qty:HasFocus() then self.qty:SetText(tostring(n)) end
            self:Refresh()
        end
    end)
end

local function ShowSide(frame)
    if not JQ.IsEnabled(KEY) or not frame then return end
    -- the Professions window has its own materials pane
    if JQ.ProfView and (JQ.ProfView.Active() or (frame == ProfessionsFrame and JQ.ProfView.Wanted())) then return end
    if not side then BuildSide() end
    side.host = frame
    side:Place(frame)
    side:Show()
    side:Refresh()
end

local function HideSide()
    if side then side:Hide() end
end

-------------------------------------------------------------------------------
--  Events
-------------------------------------------------------------------------------
local profHooked, mailHooked = false, false

-- At the auction house: remember the shopping list; on leaving, say what of it was
-- bought and what's still to buy (the plan drops what's bought by itself).
local questQueued, ahBefore = false, nil

-- Something was bought at the auction house: it's in the mailbox now. Put it in
-- this character's recorded mail, so the plan counts it as bought straight away.
-- (Not read from the "You won an auction" chat line: the game hands that to
-- addons as a secret string that can't be looked into. The purchase itself is
-- watched instead.)
local function IsSecret(v) return issecretvalue ~= nil and issecretvalue(v) or false end
local function Bought(id, n)
    if IsSecret(id) or IsSecret(n) or type(id) ~= "number" then return end
    n = tonumber(n) or 1
    if n <= 0 then return end
    Alts.AddMail(Alts.MyName(), { [id] = n })
    QueueMini()
    if win and win:IsShown() then win:Refresh() end
end

local buysHooked = false
local buyCommodity          -- { id, n }: the commodity purchase just confirmed
local buyAuction = {}       -- [auctionID] = { id, n }: buyouts waiting for the game's "done"
local buyClassic = {}       -- { {id, n, paid, money, at}, ... }: old-style buyouts, counted once the gold has left
local function HookBuys()
    if buysHooked or not hooksecurefunc then return end
    buysHooked = true
    local AH = C_AuctionHouse
    if AH and AH.ConfirmCommoditiesPurchase then
        hooksecurefunc(AH, "ConfirmCommoditiesPurchase", function(itemID, quantity)
            if IsSecret(itemID) or IsSecret(quantity) then return end
            buyCommodity = { id = itemID, n = quantity }
        end)
    end
    if AH and AH.PlaceBid then
        hooksecurefunc(AH, "PlaceBid", function(auctionID, bid)
            if IsSecret(auctionID) or IsSecret(bid) then return end
            pcall(function()
                local info = AH.GetAuctionInfoByID and AH.GetAuctionInfoByID(auctionID)
                local key = info and info.itemKey
                if not (key and key.itemID) then return end
                local qty, buyout = nil, info.buyoutAmount
                local count = AH.GetNumItemSearchResults and AH.GetNumItemSearchResults(key) or 0
                for i = 1, count do
                    local r = AH.GetItemSearchResultInfo(key, i)
                    if r and r.auctionID == auctionID then qty, buyout = r.quantity, r.buyoutAmount or buyout; break end
                end
                -- a buyout only: a bid may still be outbid
                if buyout and buyout > 0 and bid and bid >= buyout then
                    buyAuction[auctionID] = { id = key.itemID, n = qty or info.quantity or 1 }
                end
            end)
        end)
    end
    if PlaceAuctionBid and GetAuctionItemInfo then
        hooksecurefunc("PlaceAuctionBid", function(listType, index, bid)
            pcall(function()
                local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = GetAuctionItemInfo(listType, index)
                local money = GetMoney and GetMoney()
                if IsSecret(itemID) or IsSecret(count) or IsSecret(buyout) or IsSecret(bid) or IsSecret(money) then return end
                if itemID and money and buyout and buyout > 0 and bid and bid >= buyout then
                    buyClassic[#buyClassic + 1] = { id = itemID, n = count or 1, paid = buyout, money = money, at = GetTime() }
                end
            end)
        end)
    end
end

-- Old-style buyouts: the gold leaving your bags is what says it went through.
local function ClassicPaid()
    if #buyClassic == 0 or not GetMoney then return end
    local now, t = GetMoney(), GetTime()
    if IsSecret(now) then return end
    while buyClassic[1] do
        local p = buyClassic[1]
        if p.money - now >= p.paid then
            table.remove(buyClassic, 1)
            Bought(p.id, p.n)
            local nxt = buyClassic[1]
            if nxt then nxt.money = math.min(nxt.money, p.money - p.paid) end
        elseif t - p.at > 10 then
            table.remove(buyClassic, 1)
        else
            break
        end
    end
end

local function BuyEvent(event, a1, a2)
    if event == "PLAYER_MONEY" then
        ClassicPaid()
    elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
        if IsSecret(a1) then return end
        local b = buyAuction[a1]
        if b then
            buyAuction[a1] = nil
            Bought(b.id, b.n)
        end
    elseif event == "COMMODITY_PURCHASE_SUCCEEDED" or event == "COMMODITY_PURCHASED" then
        -- (clients differ in which of the two they send: the first one counts it, once)
        local b = buyCommodity
        buyCommodity = nil
        if b then Bought(b.id, b.n) end
    elseif event == "COMMODITY_PURCHASE_FAILED" then
        buyCommodity = nil
    end
end
local BUY_EVENTS = { PLAYER_MONEY = true, AUCTION_HOUSE_PURCHASE_COMPLETED = true, COMMODITY_PURCHASE_SUCCEEDED = true,
    COMMODITY_PURCHASED = true, COMMODITY_PURCHASE_FAILED = true }
local function AHOpened()
    local me = Alts.MyName()
    local toBuy = BuyList(me)
    ahBefore = nil
    if not next(toBuy or {}) then return end
    local bags, bank, mail = Holdings(me)
    ahBefore = {}
    for id, n in pairs(toBuy) do
        ahBefore[id] = { n = n, had = (bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0) }
    end
end

local function AHClosed()
    local before = ahBefore
    ahBefore = nil
    if not before then return end
    local me = Alts.MyName()
    local bags, bank, mail = Holdings(me)
    local got, still = {}, {}
    for id, b in pairs(before) do
        local now = (bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0)
        local bought = math.max(0, now - b.had)
        if bought > 0 then got[#got + 1] = ItemText(id, math.min(bought, b.n)) end
        if bought < b.n then still[#still + 1] = ItemText(id, b.n - bought) end
    end
    if #got == 0 and #still == 0 then return end
    table.sort(got); table.sort(still)
    JQ.Print((#got > 0 and ("Bought for the plan: %s. "):format(table.concat(got, ", ")) or "Nothing from the shopping list was bought. ")
        .. (#still > 0 and ("Still to buy: %s."):format(table.concat(still, ", ")) or "The shopping list is done."))
    QueueMini()
end

ev:SetScript("OnEvent", function(_, event, ...)
    if not JQ.IsEnabled(KEY) then return end
    if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_SUCCEEDED"
        or event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED" then
        if making then JQ.Try("crafting progress bar", CastEvent, event, ...) end
        if chain and ... == "player" then JQ.Try("craft order", ChainEvent, event) end
        return
    end
    if Learn.TRADE_EVENTS[event] then
        JQ.Try("requests: mats to trade", Learn.TradeEvent, event, ...)
        return
    end
    if MINI_EVENTS[event] then QueueMini() end
    if event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then
        JQ.Try("requests: learning vendor items", LearnVendor)
        for recipient in pairs(RealmRequests()) do Tidy(recipient) end
        return
    elseif event == "TRADE_SKILL_LIST_UPDATE" then
        C_Timer.After(0.3, function() JQ.Try("requests: reading recipes", ScanRecipes) end)
        return
    end
    if event == "TRADE_SKILL_SHOW" then
        C_Timer.After(0.5, function() JQ.Try("requests: reading recipes", ScanRecipes) end)
        C_Timer.After(0, function()
            local f = (ProfessionsFrame and ProfessionsFrame:IsShown() and ProfessionsFrame) or TradeSkillFrame
            ShowSide(f)
            -- the modern window can close without TRADE_SKILL_CLOSE reaching us first
            if f == ProfessionsFrame and not profHooked then
                profHooked = true
                ProfessionsFrame:HookScript("OnHide", HideSide)
            end
        end)
    elseif event == "CRAFT_SHOW" then
        C_Timer.After(0, function() ShowSide(CraftFrame) end)
    elseif event == "TRADE_SKILL_CLOSE" or event == "CRAFT_CLOSE" then
        HideSide()
    elseif event == "TRADE_SKILL_UPDATE" or event == "CRAFT_UPDATE" then
        if side and side:IsShown() then side:Refresh() end
    elseif event == "MAIL_SHOW" then
        mailOpen = true
        -- the window closing is what settles whether the mail was collected
        if MailFrame and not mailHooked then
            mailHooked = true
            MailFrame:HookScript("OnHide", function() QueueMini() end)
        end
    elseif event == "MAIL_INBOX_UPDATE" then
        inboxSeen = true
    elseif event == "MAIL_CLOSED" then
        mailOpen, inboxSeen, taking = false, false, nil
        if job then FinishSend("Mailbox closed: stopped.") end
        if win and win:IsShown() then win:Refresh() end
    elseif event == "BANKFRAME_OPENED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW"
        and Enum and Enum.PlayerInteractionType and (... == Enum.PlayerInteractionType.Banker
        or ... == Enum.PlayerInteractionType.CharacterBanker)) then
        if win and win:IsShown() then C_Timer.After(0.2, function() win:Refresh() end) end
    elseif event == "BANKFRAME_CLOSED" then
        if win and win:IsShown() then win:Refresh() end
    elseif event == "BAG_UPDATE_DELAYED" then
        if win and win:IsShown() then win:Refresh() end
        if side and side:IsShown() then side:Refresh() end
    elseif event == "MAIL_SEND_SUCCESS" then
        if not job then return end
        Learn.Sent(job.to, job.batch or {})
        job.batch = nil
        C_Timer.After(0.4, SendNext)
    elseif event == "MAIL_FAILED" then
        if job then ClearSendMail(); FinishSend("The mail failed: stopped.") end
    elseif event == "PLAYER_REGEN_ENABLED" then
        JQ.Try("requests: fill crate button", SyncFill)
    elseif event == "QUEST_LOG_UPDATE" then
        -- (many arrive together)
        if not questQueued then
            questQueued = true
            C_Timer.After(1, function()
                questQueued = false
                JQ.Try("requests: recording quest items", RecordQuests)
                if win and win:IsShown() then win:Refresh() end
            end)
        end
    elseif BUY_EVENTS[event] then
        JQ.Try("requests: auction bought", BuyEvent, event, ...)
    elseif event == "AUCTION_HOUSE_SHOW" then
        HookBuys()
        JQ.Try("requests: shopping list at the auction house", AHOpened)
    elseif event == "AUCTION_HOUSE_CLOSED" then
        C_Timer.After(0.5, function() JQ.Try("requests: what you bought", AHClosed) end)
    elseif event == "PLAYER_LOGIN" then
        for recipient in pairs(RealmRequests()) do Tidy(recipient) end
        C_Timer.After(2, function() JQ.Try("requests: recording quest items", RecordQuests) end)
        C_Timer.After(3, function()
            -- (with Market's login line on, that one line carries the job: JQ.Requests.JobLine)
            if JQ.IsEnabled("marketToday") and JQ.IsEnabled("salesLedger") then return end
            local jobs = MyJobs()
            if #jobs == 0 then return end
            for _, j in ipairs(jobs) do
                local n, bank, names = 0, false, {}
                for id, e in pairs(j.items) do
                    local k = (e.bags or 0) + (e.bank or 0) + (e.mail or 0)
                    n = n + k
                    if (e.bank or 0) > 0 then bank = true end
                    names[#names + 1] = ItemText(id, k)
                end
                table.sort(names)
                local list = #names > 3 and (table.concat(names, ", ", 1, 3) .. (" and %d more"):format(#names - 3)) or table.concat(names, ", ")
                JQ.Print(("Job for %s: send %s to %s%s. The plan has the steps."):format(
                    Alts.Display(Alts.MyName()), list, Alts.Display(j.to), bank and " (some are in your bank: take them out first)" or ""))
                -- on screen too, so it isn't lost in chat
                if UIErrorsFrame and UIErrorsFrame.AddMessage then
                    UIErrorsFrame:AddMessage(("JaseTools: send %d item(s) to %s"):format(n, Alts.Display(j.to)), UI.RGB(UI.GOOD_RGB))
                end
            end
            -- (nothing opens by itself: the Today page and the plan popout show the job)
        end)
    end
end)

-------------------------------------------------------------------------------
--  Keep amount prompt (JaseTools's own little box: the game's StaticPopup
--  system is left alone, so its protected confirmations never get tainted)
-------------------------------------------------------------------------------
local prompt
function AskKeep(id)
    if not prompt then
        prompt = CreateFrame("Frame", "JaseQoLKeepPrompt", UIParent)
        prompt:SetSize(300, 110)
        prompt:SetPoint("CENTER", 0, 120)
        prompt:SetFrameStrata("DIALOG")
        prompt:EnableMouse(true)
        UI.Surface(prompt, 0.97)
        tinsert(UISpecialFrames, "JaseQoLKeepPrompt")
        prompt.text = UI.Text(prompt, 12, nil, nil, nil, "CENTER")
        prompt.text:SetPoint("TOPLEFT", 10, -12)
        prompt.text:SetPoint("TOPRIGHT", -10, -12)
        prompt.text:SetWordWrap(true)
        prompt.box = CreateFrame("EditBox", nil, prompt)
        prompt.box:SetSize(80, 22)
        prompt.box:SetPoint("TOP", 0, -46)
        prompt.box:SetAutoFocus(true)
        prompt.box:SetNumeric(true)
        prompt.box:SetMaxLetters(5)
        prompt.box:SetJustifyH("CENTER")
        UI.SetFont(prompt.box, 12)
        UI.Rule(prompt.box, "BOTTOM"):SetColorTexture(UI.RGB(UI.MUTED, 0.7))
        local function Accept()
            local n = tonumber(prompt.box:GetText())
            if n and prompt.itemID then db.keep[prompt.itemID] = n > 0 and math.floor(n) or nil end
            prompt:Hide()
            if win and win:IsShown() then win:Refresh() end
            QueueMini()
        end
        prompt.box:SetScript("OnEnterPressed", Accept)
        prompt.box:SetScript("OnEscapePressed", function() prompt:Hide() end)
        local ok = UI.Button(prompt, "OK", 90, 22)
        ok:SetPoint("BOTTOMRIGHT", prompt, "BOTTOM", -4, 10)
        ok:SetScript("OnClick", Accept)
        local cancel = UI.Button(prompt, "Cancel", 90, 22)
        cancel:SetPoint("BOTTOMLEFT", prompt, "BOTTOM", 4, 10)
        cancel:SetScript("OnClick", function() prompt:Hide() end)
    end
    prompt.itemID = id
    prompt.text:SetText(("Keep at least how many %s on each alt?"):format(UI.ItemNameQuality(id)))
    prompt.box:SetText(tostring(Keep(id)))
    prompt:Show()
    prompt.box:SetFocus()
    prompt.box:HighlightText()
end

-------------------------------------------------------------------------------
--  Load
-------------------------------------------------------------------------------
JQ.byKey[KEY].onLoad = function()
    Alts = JQ.Alts
    JaseQoLDB.altRequest = JaseQoLDB.altRequest or {}
    db = JaseQoLDB.altRequest
    db.requests = db.requests or {}
    db.keep = db.keep or {}
    db.auto = db.auto or {}
    HookCrafts()
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_UPDATE",
        "TRADE_SKILL_LIST_UPDATE", "MERCHANT_SHOW", "MERCHANT_UPDATE",
        "CRAFT_SHOW", "CRAFT_CLOSE", "CRAFT_UPDATE", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE", "MAIL_SEND_SUCCESS", "MAIL_FAILED",
        "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED",
        "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
        "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "QUEST_LOG_UPDATE",
        "PLAYER_MONEY", "AUCTION_HOUSE_PURCHASE_COMPLETED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASED",
        "COMMODITY_PURCHASE_FAILED", "TRADE_SHOW", "TRADE_CLOSED", "TRADE_ACCEPT_UPDATE", "TRADE_PLAYER_ITEM_CHANGED",
        "TRADE_REQUEST_CANCEL", "UI_INFO_MESSAGE" }) do
        pcall(ev.RegisterEvent, ev, e)
    end
    HookBuys()
    Alts.OnChange(function()
        if win and win:IsShown() then win:Refresh() end
        QueueMini()
    end)
end
JQ.byKey[KEY].onEnable = function() QueueMini(true) end
JQ.byKey[KEY].onDisable = function()
    HideSide()
    if win then win:Hide() end
    if mini then mini:Hide() end
    StopMaking()
    if JQ.Requests and JQ.Requests.DockBar then JQ.Requests.DockBar(nil) end
end
JQ.byKey[BAR_KEY].onDisable = function()
    StopMaking()
    -- (docked in the Professions window: it leaves that too)
    if JQ.Requests and JQ.Requests.DockBar then JQ.Requests.DockBar(nil) end
end

-- What a character's other plans already count on: from its own stock
-- (r.uses) and from the alts (r.plans). except = the plan being made again.
local function PreUsed(who, except)
    local preHave, preAlts = {}, {}
    local r = who and RequestOf(who)
    for label, u in pairs((r and r.uses) or {}) do
        if label ~= except then
            for id, n in pairs(u) do preHave[id] = (preHave[id] or 0) + n end
        end
    end
    for label, p in pairs((r and r.plans) or {}) do
        if label ~= except then
            for id, n in pairs(p) do preAlts[id] = (preAlts[id] or 0) + n end
        end
    end
    return preHave, preAlts
end

-- Take a plan's part back out of its character's request (planning it again).
-- Returns true when it was there.
local function TakeOut(r, label)
    if not r then return false end
    for id, n in pairs((r.plans and r.plans[label]) or {}) do
        local e = r.items[id]
        if e then e.need = math.max(e.sent or 0, (e.need or 0) - n) end
    end
    if r.plans then r.plans[label] = nil end
    if r.uses then r.uses[label] = nil end
    if r.vendor then r.vendor[label] = nil end
    if r.trade then r.trade[label] = nil end
    if r.helper then r.helper[label] = nil end
    for id, m in pairs(r.make or {}) do
        if m.goal == label then
            r.make[id] = nil
        elseif m.by and m.by[label] then
            m.n = (m.n or 0) - m.by[label]
            m.by[label] = nil
            if m.n <= 0 then r.make[id] = nil end
        end
    end
    for id, o in pairs(r.own or {}) do
        if o.by and o.by[label] then
            o.n = (o.n or 0) - o.by[label]
            o.by[label] = nil
            if o.n <= 0 then r.own[id] = nil end
        end
    end
    local again = false
    for i = #(r.recipes or {}), 1, -1 do
        if r.recipes[i] == label then
            table.remove(r.recipes, i)
            again = true
        end
    end
    return again
end

-------------------------------------------------------------------------------
--  Crafted by an alt: a plan needs something its character can't make and an
--  alt can. The alt gets a plan of its own for it (materials sent to it, the
--  vendor run, the craft), and what it makes is sent on, as anything an alt
--  holds for a plan is.
--  r.helper = { [its label there] = { to, label = the plan it's for, id, n } }
-------------------------------------------------------------------------------
-- What a character's own plans count on from its own stock: {[id] = n}.
function Learn.Uses(who)
    local out, r = {}, RequestOf(who)
    for _, u in pairs((r and r.uses) or {}) do
        for id, n in pairs(u) do out[id] = (out[id] or 0) + n end
    end
    return out
end

-- Does who craft something for to (that item, when one is named)?
function Learn.HelpsWho(who, to, id)
    local r = RequestOf(who)
    for _, h in pairs((r and r.helper) or {}) do
        if h.to == to and (not id or h.id == id) then return true end
    end
    return false
end

-- Who a request crafts for, when that is all it is for (one character); else nil.
function Learn.HelpsOnly(r)
    local to
    for _, label in ipairs((r and r.recipes) or {}) do
        local h = r.helper and r.helper[label]
        if not h or (to and to ~= h.to) then return nil end
        to = h.to
    end
    return to
end

-- What maker needs to make n of id for to. uses = what to's own plans count on.
function Learn.HelpRows(maker, id, n, uses, label)
    local preHave, preAlts = PreUsed(maker, label)
    for rid, k in pairs(uses or {}) do preAlts[rid] = (preAlts[rid] or 0) + k end
    preHave[id], preAlts[id] = 1e9, 1e9     -- (what there is of it is counted already: these are made)
    local rows, request, tot, used = Breakdown({ { id = id, per = n } }, 1, { who = maker, preHave = preHave, preAlts = preAlts, helping = true })
    used[id] = nil
    return rows, request, tot, used, preHave
end

-- Have the alt that can make it make n of id for a character's plan. True when planned.
function Learn.Help(to, id, n, forLabel)
    local maker = Learn.OtherMaker(id, to)
    if not maker or (n or 0) <= 0 then return false end
    local label = ("%s for %s%s"):format(ItemName(id), Alts.Display(to), forLabel and (" (" .. forLabel .. ")") or "")
    TakeOut(RequestOf(maker), label)
    local rows, request, _, used, preHave = Learn.HelpRows(maker, id, n, Learn.Uses(to), label)
    if not (rows[1] and rows[1].kind == "make") then
        Tidy(maker)
        return false
    end
    PlanOwn(maker, rows, preHave, label)
    AddRequest(maker, request, label)
    local r = RequestOf(maker)
    if not r then return false end
    r.helped = true
    r.helper = r.helper or {}
    r.helper[label] = { to = to, label = forLabel, id = id, n = n }
    local u = {}
    for rid, k in pairs(used) do
        local own = k - (preHave[rid] or 0)
        if own > 0 then u[rid] = own end
    end
    if next(u) then
        r.uses = r.uses or {}
        r.uses[label] = u
    end
    if next(request) then
        r.plans = r.plans or {}
        r.plans[label] = {}
        for rid, k in pairs(request) do r.plans[label][rid] = k end
    end
    return true
end

-- Nobody crafts for to's plan any more (label: only that part of it).
function Learn.DropHelp(to, label)
    for who, r in pairs(RealmRequests()) do
        local gone = {}
        for l, h in pairs(r.helper or {}) do
            if h.to == to and (label == nil or h.label == label) then gone[#gone + 1] = l end
        end
        for _, l in ipairs(gone) do TakeOut(r, l) end
        if #gone > 0 then Tidy(who) end
    end
end

-- A mail of batch = {[id] = n} went out to a character: noted on its plan.
function Learn.Sent(to, batch)
    local me, r = Alts.MyName(), RequestOf(to)
    local own = me and RequestOf(me)
    for id, n in pairs(batch) do
        local e = r and r.items[id]
        if e then
            e.sent = (e.sent or 0) + n
            -- (it's in the recipient's mail from here on: not something it bought)
            if e.base then e.base = e.base + n end
        end
        -- crafted for it: what has gone out still counts as made
        local m = own and own.make and own.make[id]
        if m and Learn.HelpsWho(me, to, id) then m.base = (m.base or 0) - n end
    end
    -- what I've sent, so the plan popout can tick this step off on every character
    if r and me and next(batch) then
        r.done = r.done or {}
        r.done[me] = r.done[me] or {}
        for id, n in pairs(batch) do r.done[me][id] = (r.done[me][id] or 0) + n end
    end
    Alts.AddMail(to, batch)
    Tidy(to)
end

-- Crafting jobs whose item is no longer needed (all sent, bought, or taken off the plan).
function Learn.SweepHelp()
    for who, r in pairs(RealmRequests()) do
        local gone = {}
        for l, h in pairs(r.helper or {}) do
            if not Remaining(h.to)[h.id] then gone[#gone + 1] = l end
        end
        for _, l in ipairs(gone) do TakeOut(r, l) end
        if #gone > 0 then Tidy(who) end
    end
end

-- What no alt has, for a character other than this one (its crates aren't known here).
local function ShortList(who)
    local toBuy, order = {}, {}
    local _, short = Plan(who)
    for id, n in pairs(short or {}) do
        if not IsVendor(id) then
            toBuy[id] = n
            order[#order + 1] = id
        end
    end
    table.sort(order, function(a, b) return ItemName(a) < ItemName(b) end)
    return toBuy, order
end

-- Plan the materials of N crafts of something: the bank run, the request to
-- alts, what to make, and the shopping list (an Auctionator shopping list when
-- Auctionator is there). Planning the same label again takes the earlier plan's
-- asks back out first, so nothing doubles; other plans of the same character
-- add up (what one counts on, the next doesn't count again). list = { {id, per}, ... }.
-- goal = { id = the item made, n = how many } (optional): the craft itself stays
-- on the plan as its last step until that many have been made.
-- who = the character it's for (this one by default): its alts send to it.
-- reach = { [profession] = skill } (optional): a leveling plan takes that
-- profession there, so recipes learned on the way count as ones it can make.
function PlanFor(label, list, crafts, title, goal, who, reach)
    if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return false end
    local me = Alts and Alts.MyName()
    if not (me and label) then return false end
    who = who or me
    title = title or label
    local whose = who ~= me and (" (for " .. Alts.Display(who) .. ")") or ""
    local again = TakeOut(RequestOf(who), label)
    Learn.DropHelp(who, label)
    local preHave, preAlts = PreUsed(who, label)
    local rows, request, tot, used = Breakdown(list, crafts or 1, { who = who, preHave = preHave, preAlts = preAlts, reach = reach })
    local own, made = PlanOwn(who, rows, preHave, label)
    -- what the plan uses straight from a vendor (thread, salt, dye). With a goal
    -- the craft's own make step lists them; with none nothing would, so they're kept
    local vend = {}
    if not (goal and goal.id) then
        for _, e in ipairs(rows) do
            if e.depth == 0 and e.kind == "vendor" and (e.buy or 0) > 0 then vend[e.id] = (vend[e.id] or 0) + e.need end
        end
    end
    -- (before AddRequest: its tidy-up keeps a plan only while it has something left)
    AddGoal(who, goal, label)
    local function remember()
        local r = RequestOf(who)
        if not r then return end
        local u = {}
        for id, n in pairs(used or {}) do
            local mineN = n - (preHave[id] or 0)
            if mineN > 0 then u[id] = mineN end
        end
        if next(u) then
            r.uses = r.uses or {}
            r.uses[label] = u
        end
        if next(request) then
            r.plans = r.plans or {}
            r.plans[label] = {}
            for id, n in pairs(request) do r.plans[label][id] = n end
        end
    end
    local function vendorStep(quiet)
        if not next(vend) then return end
        local r = RequestOf(who, true)
        r.vendor = r.vendor or {}
        r.vendor[label] = vend
        local parts = {}
        for id, n in pairs(vend) do parts[#parts + 1] = ItemText(id, n) end
        table.sort(parts)
        if not quiet then JQ.Print(("From a vendor for %s%s: %s."):format(label, whose, table.concat(parts, ", "))) end
        QueueMini(true)
    end
    -- (a recipe priced and planned with no craft step: someone else makes it)
    local toTrade = not (goal and goal.id) and label:find("^Recipe: ") ~= nil
    if not next(request) and own == 0 and made == 0 and next(vend) then
        vendorStep()
        AddRequest(who, {}, label)
        if toTrade then Learn.PlanTrade(who, label, list, crafts) end
        return true
    end
    if not next(request) and own == 0 and made == 0 then
        if goal and goal.id then
            AddRequest(who, {}, label)
            remember()
            JQ.Print(("Everything for %s%s is on hand: the plan keeps the craft as its step."):format(label, whose))
            return true
        end
        if again then AddRequest(who, {}, nil) end   -- tidies away what was taken back out
        if toTrade and tot.vendor == 0 then
            Learn.PlanTrade(who, label, list, crafts)
            JQ.Print(("Everything for %s is in %s bags: it's on the Plans page under Mats to trade."):format(title,
                who == me and "your" or (Alts.Display(who) .. "'s")))
            return false
        end
        JQ.Print(tot.vendor > 0 and ("Nothing to plan for %s: the rest is sold by vendors."):format(title)
            or ("Nothing to plan for %s: it's all in %s bags."):format(title, who == me and "your" or (Alts.Display(who) .. "'s")))
        return false
    end
    AddRequest(who, request, label)
    remember()
    -- what an alt has to make: a plan of its own for each
    local help, helpN = {}, 0
    for _, e in ipairs(rows) do
        if e.help then help[e.id] = (help[e.id] or 0) + (e.buyQty or 0) end
    end
    for id, n in pairs(help) do
        if Learn.Help(who, id, n, label) then helpN = helpN + 1 end
    end
    if RequestOf(who) then RequestOf(who).helped = true end
    vendorStep(true)
    if toTrade then Learn.PlanTrade(who, label, list, crafts) end
    local toBuy, order
    if who == me then toBuy, order = BuyList(me) else toBuy, order = ShortList(who) end
    -- one line for the whole plan: the Plans page has the items
    do
        local parts = {}
        local function count(t) local k = 0; for _ in pairs(t) do k = k + 1 end; return k end
        if own > 0 then parts[#parts + 1] = ("%d from %s own bank or mail"):format(own, who == me and "your" or "its") end
        if count(request) > helpN then parts[#parts + 1] = ("%d from your alts"):format(count(request) - helpN) end
        if helpN > 0 then parts[#parts + 1] = ("%d for an alt to make and send"):format(helpN) end
        if made > 0 then parts[#parts + 1] = ("%d to make"):format(made) end
        if next(vend) then parts[#parts + 1] = ("%d from a vendor"):format(count(vend)) end
        if #order > 0 then parts[#parts + 1] = ("%d to buy"):format(#order) end
        JQ.Print(("Planned %s%s%s: %s. The Plans page has the steps."):format(label, whose,
            again and " again, from what you have now" or "",
            #parts > 0 and table.concat(parts, ", ") or "everything is on hand"))
    end
    if #order > 0 and ShoppingListAPI() then MakeShoppingList(order, toBuy) end
    return true
end

-- A plan in numbers, before it's made: { bank, alts, make, buy, vendor, cost, unpriced, buyList }.
local function Preview(list, crafts, who, label, reach)
    who = who or Alts.MyName()
    local preHave, preAlts = PreUsed(who, label)
    local rows, _, _, used = Breakdown(list, crafts or 1, { who = who, preHave = preHave, preAlts = preAlts, reach = reach })
    local bags = Holdings(who)
    local p = { bank = 0, alts = 0, make = 0, buy = 0, vendor = 0, cost = 0, unpriced = 0, buyList = {} }
    -- what an alt is to make: named, and what that takes counted with the rest
    for i = 1, #rows do
        local e = rows[i]
        if e.help then
            p.help = p.help or {}
            p.help[#p.help + 1] = ("%s makes %s"):format(Alts.Display(e.help), ItemText(e.id, e.buyQty or 0))
            for _, s in ipairs((Learn.HelpRows(e.help, e.id, e.buyQty or 0, used))) do
                if s.kind == "missing" or s.kind == "vendor" then rows[#rows + 1] = s end
            end
        end
    end
    for _, e in ipairs(rows) do
        if e.help then
            -- (said on a line of its own)
        elseif e.kind == "ok" and (bags[e.id] or 0) < e.need then
            p.bank = p.bank + 1
        elseif e.kind == "alts" then
            p.alts = p.alts + 1
        elseif e.kind == "make" then
            p.make = p.make + 1
            if e.learn then
                p.learn = p.learn or {}
                p.learn[#p.learn + 1] = ("%s (%s trainer%s)"):format(e.learn.name, e.learn.prof, (e.learn.skill or 0) > 1 and (", skill " .. e.learn.skill) or "")
            end
        elseif e.kind == "vendor" then
            p.vendor = p.vendor + 1
        elseif e.kind == "missing" then
            p.buy = p.buy + 1
            p.buyList[#p.buyList + 1] = ItemText(e.id, e.buyQty or 0)
                .. (e.theirs and (" (%s can make it)"):format(Alts.Display(e.theirs)) or "")
            local c = CostToBuy(e.id, e.buyQty or 0)
            if c then p.cost = p.cost + c else p.unpriced = p.unpriced + 1 end
        end
    end
    return p
end

local function PreviewText(label, p, who)
    local parts = {}
    local other = who and who ~= Alts.MyName()
    local function mats(n) return n == 1 and "1 material" or (n .. " materials") end
    if p.bank > 0 then parts[#parts + 1] = ("%s from %s bank or mail"):format(mats(p.bank), other and "its own" or "your") end
    if p.alts > 0 then parts[#parts + 1] = ("%d from your alts"):format(p.alts) end
    if p.make > 0 then parts[#parts + 1] = ("%d to make"):format(p.make) end
    if p.vendor > 0 then parts[#parts + 1] = ("%d from a vendor"):format(p.vendor) end
    if p.buy > 0 then
        parts[#parts + 1] = ("%d to buy%s"):format(p.buy, p.cost > 0 and (" (about " .. Money(p.cost)
            .. (p.unpriced > 0 and (", %d without a price"):format(p.unpriced) or "") .. ")") or "")
    end
    local text = ("Plan %s%s?\n\n%s"):format(label, (who and who ~= Alts.MyName()) and (" for " .. Alts.Display(who)) or "",
        #parts > 0 and table.concat(parts, "\n") or "Everything is on hand.")
    if p.help then text = text .. "\n\n" .. table.concat(p.help, "\n") .. "\n(the plan has you send the materials, and the alt send it back)" end
    if #p.buyList > 0 then
        text = text .. "\n\nTo buy: " .. table.concat(p.buyList, ", ", 1, math.min(#p.buyList, 6))
            .. (#p.buyList > 6 and (" and %d more"):format(#p.buyList - 6) or "")
    end
    if p.learn then text = text .. "\n\nTo learn on the way: " .. table.concat(p.learn, ", ") end
    return text
end

-- PlanFor, after a box that sums the plan up (unless Confirm plans first is off).
-- after (optional): run once it's planned.
function PlanConfirm(label, list, crafts, title, goal, who, after, reach)
    if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return false end
    if not (JQ.IsEnabled(CONFIRM_KEY) and StaticPopup_Show and StaticPopupDialogs) then
        local ok = PlanFor(label, list, crafts, title, goal, who, reach)
        if after then pcall(after) end
        return ok
    end
    StaticPopupDialogs.JASEQOL_PLAN_CONFIRM = StaticPopupDialogs.JASEQOL_PLAN_CONFIRM or {
        text = "%s", button1 = "Plan it", button2 = CANCEL or "Cancel",
        OnAccept = function(_, data)
            if not data then return end
            JQ.Try("plan", PlanFor, data[1], data[2], data[3], data[4], data[5], data[6], data.reach)
            if data.after then pcall(data.after) end
        end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    local p = Preview(list, crafts, who, label, reach)
    local data = { label, list, crafts, title, goal, who, after = after, reach = reach }
    StaticPopup_Show("JASEQOL_PLAN_CONFIRM", PreviewText(label, p, who), nil, data)
    return true
end

-- Cancel plan, with an undo for a little while after.
local undo   -- { who, data, at }
local UNDO_SECS = 15
local function Copy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = Copy(v) end
    return o
end
function CancelPlan(msg)
    local me = Alts.MyName()
    local r = me and RequestOf(me)
    if r then
        undo = { who = me, data = Copy(r), at = GetTime(), helpers = {} }
        for who, hr in pairs(RealmRequests()) do
            if who ~= me and Learn.HelpsWho(who, me) then undo.helpers[who] = Copy(hr) end
        end
    end
    FinishRequest(msg or "Plan cancelled.", true)
    if r then
        JQ.Print(("Undo cancel on the Plans page brings the plan back for the next %d seconds."):format(UNDO_SECS))
        C_Timer.After(UNDO_SECS + 0.1, function()
            if win and win:IsShown() then win:Refresh() end
        end)
    end
end
function CanUndoCancel()
    return undo ~= nil and undo.who == Alts.MyName() and GetTime() - undo.at <= UNDO_SECS and not RealmRequests()[undo.who]
end
function UndoCancel()
    if not CanUndoCancel() then return false end
    RealmRequests()[undo.who] = undo.data
    for who, hr in pairs(undo.helpers or {}) do RealmRequests()[who] = hr end
    undo = nil
    JQ.Print("Plan back, as it was.")
    if win and win:IsShown() then win:Refresh() end
    QueueMini(true)
    return true
end

-- for other modules (Mastercraft's Request from alts button)
JQ.Requests = {
    PlanFor = PlanFor, HideSide = function() HideSide() end, MakeNow = MakeNow, MakePrepare = MakePrepare,
    -- the crafting progress bar along the bottom of another window (nil: back where you put it)
    DockBar = function(host)
        if not (JQ.IsEnabled(KEY) and JQ.IsEnabled(BAR_KEY)) then host = nil end
        barDock = host
        if host and not craftBar then BuildCraftBar() end
        if craftBar then
            craftBar.idle = nil
            ApplyCraftBar()
            craftBar:Show()
            if not making and not host then craftBar:SetIdle(true) end
            craftBar:Wake()   -- (it stops itself when there is nothing to show)
        end
        return host ~= nil
    end,
    -- this character's own plan: is there one, and drop all of it
    HasPlan = function() local me = Alts and Alts.MyName(); return me ~= nil and RequestOf(me) ~= nil end,
    Cancel = function() CancelPlan("Plan cancelled.") end, CanUndoCancel = function() return CanUndoCancel() end,
    UndoCancel = function() return UndoCancel() end, PlanConfirm = function(...) return PlanConfirm(...) end,
    -- fn(label, itemID, n) when a plan's craft has been made
    OnGoalDone = function(fn) goalListeners[#goalListeners + 1] = fn end,
    MakeRecipe = MakeRecipe, IsVendor = function(id) return IsVendor(id) end, Money = Money,
    -- for the sell plan (MarketSell.lua): gather items to this character, and redraw the tab
    AddOwn = AddOwn, AddRequest = AddRequest, HaveAndAlts = HaveAndAlts,
    Refresh = function() if win and win:IsShown() then win:Refresh() end end,
    -- a recipe a character hasn't learned but can (see Learnable), and the words for it
    Learnable = Learn.Able, ToLearn = Learn.To, LearnText = Learn.Text,
    Dock = function(host) dockHost = host; QueueMini() end,
    Undock = function()
        dockHost = nil
        if mini then
            mini.dockedTo = nil
            mini:Place()
        end
        QueueMini()
    end,
    PlanShown = function() return mini ~= nil and mini:IsShown() end, Breakdown = Breakdown, AddRequest = AddRequest, RequestOf = RequestOf, BuyList = BuyList,
    AddOwn = AddOwn, OwnFetch = OwnFetch, Holdings = Holdings, PlanOwn = PlanOwn, MakeLeft = MakeLeft,
    MakeShoppingList = MakeShoppingList, ShoppingListAPI = ShoppingListAPI, ItemText = ItemText, NameIndex = NameIndex,
    -- sub-materials: may a plan make this one, and the always-shopping list
    MakeAllowed = MakeAllowed, ToggleBuyOnly = ToggleBuyOnly,
    BuyOnly = function(id) return db and db.buyOnly and db.buyOnly[id] or false end,
    -- the craft a plan was made for: how many of it are still to make
    GoalLeft = GoalLeft,
    -- what this character's other plans already count on (for an honest preview)
    PreUsed = function(who) return PreUsed(who or Alts.MyName()) end,
    -- the characters known to make an item (from their profession windows), this one first
    Makers = function(id)
        local known = JaseQoLDB.recipeIndex and JaseQoLDB.recipeIndex[id]
        local me, out = Alts.MyName(), {}
        for who in pairs((type(known) == "table" and known.by) or {}) do
            if who ~= me then out[#out + 1] = who end
        end
        table.sort(out)
        if type(known) == "table" and known.by and known.by[me] then table.insert(out, 1, me) end
        return out
    end }

-- Drop one part of a plan and leave the rest. label: the part's exact label
-- ("Recipe: Thorium Bar", "Quest: ...", "Crate: ..."), or a function(label)
-- that says yes to each part to drop. who: the character (default: this one).
-- Returns how many parts were dropped.
function JQ.Requests.CancelFor(label, who)
    who = who or (Alts and Alts.MyName())
    local r = who and RequestOf(who)
    if not r then return 0 end
    local drop = {}
    for _, l in ipairs(r.recipes or {}) do
        local yes = l == label
        if type(label) == "function" then
            local ok, res = pcall(label, l)
            yes = ok and res and true or false
        end
        if yes then drop[#drop + 1] = l end
    end
    local n = 0
    for _, l in ipairs(drop) do
        if TakeOut(r, l) then n = n + 1 end
        Learn.DropHelp(who, l)
    end
    if n > 0 then
        Tidy(who)
        if win and win:IsShown() then win:Refresh() end
        QueueMini()
    end
    return n
end

-- Where to log in next for the plans that are open (for the mailbox panel too), or nil.
function JQ.Requests.NextLogin() return Learn.NextLogin() end

-- The bags changed (JaseTools' one shared, debounced notice).
JQ.OnBags(function()
    if not (db and JQ.IsEnabled(KEY)) then return end
    QueueMini()
    if win and win:IsShown() then win:Refresh() end
    if side and side:IsShown() then side:Refresh() end
end)

-- Reset panel positions: the crafting bar, the plan popout and the side panel.
UI.OnResetPositions(function()
    if not db then return end
    if db.bar then db.bar.pos = nil end
    db.barPos = nil
    if db.mini then db.mini.pos = nil end
    db.sidePos = nil
    ApplyCraftBar()
    if mini then mini:Place() end
    if side and side:IsShown() then side:Place(side.host) end
end)

-------------------------------------------------------------------------------
--  The Today page (Modules\Home.lua) and the login line
-------------------------------------------------------------------------------
-- "Job: send 14 items to Po T." for the one login chat line, or nil.
function JQ.Requests.JobLine()
    if not (db and JQ.IsEnabled(KEY) and Alts and Alts.MyName()) then return nil end
    local ok, jobs = pcall(MyJobs)
    if not ok or #jobs == 0 then return nil end
    local n = 0
    for _, e in pairs(jobs[1].items) do n = n + (e.bags or 0) + (e.bank or 0) + (e.mail or 0) end
    return ("Job: send %d item%s to %s%s"):format(n, n == 1 and "" or "s", NameOf(jobs[1].to),
        #jobs > 1 and (" (and %d more job%s)"):format(#jobs - 1, #jobs == 2 and "" or "s") or "")
end

-- A step of Learn.NextStep as a Today page button.
function Learn.HomeButton(pick)
    if not pick then return nil end
    return {
        label = pick.short or pick[1], on = pick[3] and true or false, why = pick[5],
        click = function()
            if pick[4] then JQ.Try("today: ready the step", pick[4]) end
            JQ.Try("today: " .. tostring(pick[1]), pick[2])
        end,
    }
end

-- Sections for the Today page: head(title, note, where), line(left, right, tipItemID, button)
-- (where = "here", "others" or "extras": the part of the page it belongs to).
-- Only what has something to say; a few lines each.
function JQ.Requests.HomeRows(head, line)
    if not (db and JQ.IsEnabled(KEY) and Alts and Alts.MyName()) then return end
    local me = Alts.MyName()
    local okPick, pick = pcall(Learn.NextStep)
    if not okPick then pick = nil end
    local fetch = pick and not (pick.make or pick.done or pick[1] == "Shopping list")
    local used = false

    -- 1. what this character owes another alt's plan
    local jobs = MyJobs()
    if #jobs > 0 then
        head("Job for this character", #jobs > 1 and (#jobs .. " jobs") or nil, "here")
        for i = 1, math.min(#jobs, 4) do
            local j = jobs[i]
            local n, bank, mail, first = 0, 0, 0, nil
            for id, e in pairs(j.items) do
                n = n + (e.bags or 0) + (e.bank or 0) + (e.mail or 0)
                bank, mail = bank + (e.bank or 0), mail + (e.mail or 0)
                if not first or id < first then first = id end
            end
            local where = {}
            if bank > 0 then where[#where + 1] = bank .. " in your bank" end
            if mail > 0 then where[#where + 1] = mail .. " in your mail" end
            local button
            if i == 1 and fetch then button, used = Learn.HomeButton(pick), true end
            line(("Send %d item%s to %s"):format(n, n == 1 and "" or "s", NameOf(j.to)),
                #where > 0 and table.concat(where, ", ") or nil, first, button)
        end
    end

    -- 2. this character's own plan: the step to do now
    local plan = RequestOf(me)
    if plan then
        local what = (plan.recipes and #plan.recipes > 0) and table.concat(plan.recipes, ", ") or "Planned items"
        if #what > 60 then what = what:sub(1, 57) .. "..." end
        head("Your plan: next step", what, "here")
        if pick and not used then
            local say = pick.say or pick[1]
            line(say:sub(1, 1):upper() .. say:sub(2), nil, nil, Learn.HomeButton(pick))
        else
            local nx = Learn.NextLogin()
            line(nx and (nx:sub(1, 1):upper() .. nx:sub(2)) or (used and "Do the job above first" or "Waiting for your alts to send"),
                nil, nil, nil)
        end
    end

    -- 3. the alts with something to send or collect
    local perAlt, order = {}, {}
    for recipient, r in pairs(RealmRequests()) do
        if next(r.items) then
            local ok, steps = pcall(Plan, recipient)
            for _, s in ipairs(ok and steps or {}) do
                if s.alt ~= me then
                    local n = 0
                    for _ in pairs(s.items) do n = n + 1 end
                    if not perAlt[s.alt] then perAlt[s.alt] = { send = 0 }; order[#order + 1] = s.alt end
                    perAlt[s.alt].send = perAlt[s.alt].send + n
                end
            end
        elseif recipient ~= me and r.done and next(r.done) then
            if not perAlt[recipient] then perAlt[recipient] = { send = 0 }; order[#order + 1] = recipient end
            perAlt[recipient].collect = true
        end
    end
    if #order > 0 then
        table.sort(order)
        head("Other characters", nil, "others")
        for i = 1, math.min(#order, 4) do
            local alt, e = order[i], perAlt[order[i]]
            local where = Alts.WhereText(alt)
            local todo = e.send > 0 and ("send %d thing%s"):format(e.send, e.send == 1 and "" or "s") or "collect the mail"
            line(("%s%s: %s"):format(NameOf(alt), where and (" (" .. where .. ")") or "", todo), nil, nil, nil)
        end
        if #order > 4 then line(("and %d more"):format(#order - 4), nil, nil, nil) end
    end

    -- 4. crates and quest items that could be planned (counted every few seconds at most)
    local c = Learn.homeCount
    local now = GetTime()
    if not c or now - c.at > 5 then
        c = { at = now, crates = 0, quests = 0 }
        local ok, res = pcall(CrateResults, me)
        for _, e in ipairs(ok and res or {}) do
            if not e.requested then c.crates = c.crates + 1 end
        end
        local okQ, quests = pcall(QuestPlanRows)
        c.quests = okQ and #quests or 0
        Learn.homeCount = c
    end
    if c.crates > 0 or c.quests > 0 then
        local parts = {}
        if c.crates > 0 then parts[#parts + 1] = ("%d crate%s to plan"):format(c.crates, c.crates == 1 and "" or "s") end
        if c.quests > 0 then parts[#parts + 1] = ("%d quest%s with items to plan"):format(c.quests, c.quests == 1 and "" or "s") end
        head("Crates and quest items", nil, "extras")
        line(table.concat(parts, ", "), nil, nil,
            { label = "Plans", on = true, click = function() JQ.Hub.Show("requests") end })
    end
end

-- for tests
JQ._AltRequest = { Learnable = Learn.Able, Breakdown = Breakdown, ScanRecipes = ScanRecipes, IsVendor = IsVendor, Plan = Plan, MyJobs = MyJobs, AddRequest = AddRequest, Remaining = Remaining,
    PullFromBank = PullFromBank, StartSend = StartSend, Rows = Rows, FillableCrates = FillableCrates,
    MailWants = MailWants, BankPulls = BankPulls, AutoRun = AutoRun, MakeNow = MakeNow, MakePrepare = MakePrepare,
    MakeLeft = MakeLeft, GoalLeft = GoalLeft, TidyOwn = TidyOwn, Bought = function(id, n) return Bought(id, n) end,
    CheckCollected = CheckCollected, Sent = Learn.Sent, Cancel = CancelPlan, Undo = UndoCancel,
    NextMake = function(w) return NextMake(w) end, AHOpened = function() return AHOpened() end, AHClosed = function() return AHClosed() end, MiniLines = function() return MiniLines() end, QuestRows = function() return QuestPlanRows() end,
    Making = function() return making end, StartMaking = StartMaking, CastEvent = CastEvent,
    BarFrame = function() return craftBar end,
    ApplyCraftBar = function() ApplyCraftBar() end,
    ParseBundles = ParseBundles, MyCrates = MyCrates, BestBundle = BestBundle, NameIndex = NameIndex }
