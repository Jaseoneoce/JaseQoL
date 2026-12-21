-------------------------------------------------------------------------------
--  JaseTools: gold tracker
--
--  Gold per hour and gold per dungeon run, live and kept as history.
--
--  A session runs from logging in to logging out (a /reload carries on with
--  the same one). A dungeon run is stamped when you zone in and when you zone
--  out. Both count the coin that reaches your bags while they last.
--
--  Gold made = the coin you loot (and quest coin) + what the items you loot
--  are worth - what you spend at a vendor (repairs, buying). An item's worth is
--  fixed when it drops: what it sells for on the auction house less the cut,
--  when JaseTools has a scan price for it and it is not soulbound, else what a
--  vendor pays. Each looted item can be left out of the count with a click.
--  Selling loot to a vendor is not counted again (the item already was). Coin
--  moved by mail, the auction house or a trade is not gold made: posting 500g
--  to an alt would otherwise read as losing 500g an hour. The wallet change is
--  kept beside it, so both figures can be shown.
--
--  Coin only counts as looted when the game says so in chat ("You loot 3
--  Silver", a quest reward) within a couple of seconds of it arriving. Coin
--  that comes or goes with no window open and no such line is "other": shown,
--  not counted. Before 17 Dec 2026 all of it was read as loot or as spending,
--  and runs in a dungeon with no vendor in it showed 30g of expenses.
--
--  A run you leave as a ghost and walk back into (the same instance, within
--  15 minutes) is one run. Leaving alive and coming back is a new run: that is
--  what a reset run looks like.
--
--  The game lets an account into 5 different instances an hour. Each one you
--  zone into is kept (for every character) and counted until an hour after you
--  were last inside it. Which instance it is comes from the ID in the GUID of
--  any creature in it (your target, the mouse, a nameplate): walking back into
--  the same ID is not counted again. Until a creature has been seen, or where
--  the game hides GUIDs, each zone-in counts as one.
--
--  JaseQoLDB.gold = {
--    inst     = { { id ("map:zone uid", once seen), map, name, who, class, s, e (last inside), out }, ... }   newest first
--    runs     = { { who, class, name, n (its number), kind, map, diff, s, e, coin, exp, items, wallet, other }, ... }   newest first
--    sessions = { { who, class, s, e, coin, exp, items, wallet, by = { loot, vendor, mail, ah, trade, other } }, ... }
--    items    = { [itemID] = { n = count, v = worth of the lot, t = last looted, src = "ah"|"vendor", off = left out } }
--    live     = { ["Name-Realm"] = { session = {...}, run = {...}, paused = { s, map, at } } }
--    panel = { pos }, sort = { [view] = { key, rev } }, view = "runs" }
--  s and e are time() stamps; money is in copper.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY, PANEL_KEY, SAY_KEY = "goldTracker", "goldPanel", "goldRunSay"
local UI = JQ.UI
local AR, AG, AB = UI.Accent()
local IR, IG, IB = UI.RGB(UI.INK)
local MR, MG, MB = UI.RGB(UI.MUTED)
local G = {}
JQ.Gold = G

local MAX_RUNS, MAX_SESSIONS = 500, 300
local RELOAD_GAP = 300          -- seconds: a session or run last seen this recently carries on
local GHOST_GAP = 900           -- seconds to walk back in after dying
local LEAVE_CONFIRM = 2         -- seconds outside before a run is closed (a loading screen can read as outside)
local RECHECKS = { 0, 2, 5, 10 }
local TICK = 5
local AH_CUT = 0.05
local LOOT_WINDOW = 2           -- seconds between coin arriving and the chat line that says it was looted
local INST_CAP = 5              -- instances the game lets you into...
local INST_WINDOW = 3600        -- ...in this many seconds, counted from when you were last inside each
local MAX_INST = 30

G.now = function() return time() end        -- (tests put their own clock here)
local function Now() return G.now() end
local function Secret(v) return issecretvalue ~= nil and issecretvalue(v) or false end

local changeFns = {}
function G.OnChange(fn) changeFns[#changeFns + 1] = fn end
local function Changed()
    for i, fn in ipairs(changeFns) do JQ.Try("gold tracker: changed (" .. i .. ")", fn) end
end

local function DB()
    JaseQoLDB.gold = JaseQoLDB.gold or {}
    local d = JaseQoLDB.gold
    d.runs, d.sessions, d.live = d.runs or {}, d.sessions or {}, d.live or {}
    d.sort, d.panel, d.inst = d.sort or {}, d.panel or {}, d.inst or {}
    if (d.v or 1) < 2 then
        -- Runs kept before "other" coin was told apart: what they hold as expenses
        -- was coin that left with no window open (a vendor's is rare in a dungeon).
        -- Coin that came in and went straight out again cancels.
        for _, r in ipairs(d.runs) do
            local exp = r.exp or 0
            if exp > 0 then
                if (r.coin or 0) >= exp then r.coin = r.coin - exp end
                r.other, r.exp = (r.other or 0) - exp, 0
            end
        end
        d.v = 2
    end
    return d
end

local function Me()
    local name = UnitName and UnitName("player")
    if type(name) ~= "string" or Secret(name) or name == "" or name == UNKNOWNOBJECT then return nil end
    local realm = GetRealmName and GetRealmName()
    if type(realm) == "string" and realm ~= "" then return name .. "-" .. realm end
    return name
end

local function Class()
    local _, token = UnitClass("player")
    return type(token) == "string" and token or nil
end

-- This character's live record, or nil before the game knows who you are.
local function Live()
    if not JaseQoLDB then return nil end
    local me = Me()
    if not me then return nil end
    local live = DB().live
    live[me] = live[me] or {}
    return live[me], me
end

-------------------------------------------------------------------------------
--  Words
-------------------------------------------------------------------------------
function G.Duration(secs)
    secs = math.max(0, math.floor((secs or 0) + 0.5))
    local h, m, s = math.floor(secs / 3600), math.floor(secs / 60) % 60, secs % 60
    if h > 0 then return ("%dh %02dm"):format(h, m) end
    if m > 0 then return ("%dm %02ds"):format(m, s) end
    return s .. "s"
end

-- Copper an hour, or nil for a stretch too short to mean anything.
function G.PerHour(copper, secs)
    if not copper or not secs or secs < 30 then return nil end
    return copper * 3600 / secs
end

local function Stamp(t) return t and date("%d %b %H:%M", t) or "" end
local function Clock(t) return t and date("%H:%M", t) or "" end

local function Who(rec)
    local name = tostring(rec.who or "?"):match("^[^-]+") or "?"
    return ("|cff%s%s|r"):format(UI.ClassHex(rec.class), name), name
end

-------------------------------------------------------------------------------
--  What a session or a run made
-------------------------------------------------------------------------------
-- The worth of its looted items that are counted.
function G.ItemsWorth(rec)
    local sum = 0
    for _, it in pairs(rec.items or {}) do
        if not it.off then sum = sum + (it.v or 0) end
    end
    return sum
end

-- Gold made: coin + items - expenses.
function G.Made(rec)
    return (rec.coin or 0) + G.ItemsWorth(rec) - (rec.exp or 0)
end

-------------------------------------------------------------------------------
--  Sessions
-------------------------------------------------------------------------------
local function Trim(list, max)
    for i = #list, max + 1, -1 do list[i] = nil end
end

local function CloseSession(L)
    local s = L.session
    L.session = nil
    -- (a login of a few seconds in which nothing happened is not kept)
    if s and ((s.e or s.s) - s.s >= 60 or (s.wallet or 0) ~= 0 or next(s.items or {})) then
        local list = DB().sessions
        table.insert(list, 1, s)
        Trim(list, MAX_SESSIONS)
    end
end

local function StartSession(L, me)
    local t = Now()
    L.session = { who = me, class = Class(), s = t, e = t, coin = 0, exp = 0, items = {}, wallet = 0, by = {} }
end

-- A new counter from now: the one running goes to the history.
function G.NewSession()
    local L, me = Live()
    if not L then return end
    if L.session then L.session.e = Now() end
    CloseSession(L)
    StartSession(L, me)
    Changed()
end

-- The session running now: its record, and how long it has run.
function G.Session()
    local L = Live()
    local s = L and L.session
    if not s then return nil end
    return s, math.max(0, Now() - s.s)
end

-------------------------------------------------------------------------------
--  Dungeon runs
-------------------------------------------------------------------------------
local outSince, outGhost     -- first seen outside with a run open (not yet closed)

local function Inside()
    if not IsInInstance then return nil end
    local inside, kind = IsInInstance()
    if not inside or (kind ~= "party" and kind ~= "raid") then return nil end
    local name, diff, map
    if GetInstanceInfo then
        local n, _, _, d, _, _, _, id = GetInstanceInfo()
        if type(n) == "string" and n ~= "" then name = n end
        if type(d) == "string" and d ~= "" then diff = d end
        if type(id) == "number" then map = id end
    end
    if not name and GetRealZoneText then name = GetRealZoneText() end
    return { name = name or "Dungeon", kind = kind, map = map or name or 0, diff = diff }
end

-- "Zul'Farrak 7": the dungeon and which run of it this is for the character.
function G.RunName(r)
    return tostring(r.name or "Dungeon") .. (r.n and (" " .. r.n) or "")
end

local function Say(r)
    if not JQ.IsEnabled(SAY_KEY) then return end
    local secs = (r.e or r.s) - r.s
    local made = G.Made(r)
    local rate = G.PerHour(made, secs)
    JQ.Print(("%s: %s in %s%s."):format(G.RunName(r), UI.Money(made), G.Duration(secs),
        rate and (" (" .. UI.Money(rate) .. " an hour)") or ""))
end

local function EndRun(L, at, ghost)
    local r = L.run
    if not r then return end
    L.run = nil
    outSince, outGhost = nil, nil
    r.e = math.max(at or r.e or r.s, r.s)
    local list = DB().runs
    table.insert(list, 1, r)
    Trim(list, MAX_RUNS)
    if ghost then
        -- you may be walking back: that would be the same run
        L.paused = { s = r.s, map = r.map, at = r.e }
    else
        L.paused = nil
        Say(r)
    end
    Changed()
end

local function StartRun(L, me, here)
    local t = Now()
    local n = 1
    for _, r in ipairs(DB().runs) do
        if r.who == me and r.name == here.name then n = n + 1 end
    end
    L.run = { who = me, class = Class(), name = here.name, n = n, kind = here.kind, map = here.map, diff = here.diff,
        s = t, e = t, coin = 0, exp = 0, items = {}, wallet = 0 }
    L.paused = nil
    Changed()
end

-- Back in after dying: the run that was closed when you left as a ghost is opened again.
local function Resume(L, me)
    local p = L.paused
    L.paused = nil
    local list = DB().runs
    for i = 1, math.min(#list, 10) do
        local r = list[i]
        if r.who == me and r.s == p.s and r.map == p.map then
            table.remove(list, i)
            r.e = Now()
            L.run = r
            Changed()
            return true
        end
    end
    return false
end

-------------------------------------------------------------------------------
--  Instances this hour (the game's cap of 5)
-------------------------------------------------------------------------------
local curInst, instOut      -- the instance you are in now; first seen outside of it

local function TrackInstance(here, me)
    local t = Now()
    if here then
        instOut = nil
        if curInst and curInst.map ~= here.map then curInst.out, curInst = true, nil end
        if not curInst then
            local list = DB().inst
            -- (a /reload inside: carry on with the one last seen a moment ago)
            for _, e in ipairs(list) do
                if not e.out and e.who == me and e.map == here.map and t - (e.e or e.s) <= RELOAD_GAP then curInst = e break end
            end
            if not curInst then
                curInst = { map = here.map, name = here.name, who = me, class = Class(), s = t, e = t }
                table.insert(list, 1, curInst)
                Trim(list, MAX_INST)
                Changed()
            end
        end
        curInst.e = t
    elseif curInst then
        if not instOut then
            instOut = t
        elseif t - instOut >= LEAVE_CONFIRM then
            curInst.out, curInst, instOut = true, nil, nil
            Changed()
        end
    end
end

-- A creature here tells which copy of the instance this is. One already
-- counted this hour (you walked back in) is the same one, not another.
local function SeeUnit(unit)
    if not curInst or curInst.id or not UnitGUID then return end
    local ok, guid = pcall(UnitGUID, unit)
    if not ok or type(guid) ~= "string" or Secret(guid) then return end
    local kind, map, uid = guid:match("^(%a+)%-%d+%-%d+%-(%d+)%-(%d+)%-")
    if kind ~= "Creature" and kind ~= "Vehicle" then return end
    if type(curInst.map) == "number" and tonumber(map) ~= curInst.map then return end
    local id = map .. ":" .. uid
    local list = DB().inst
    for i, e in ipairs(list) do
        if e ~= curInst and e.id == id then
            for j, c in ipairs(list) do
                if c == curInst then table.remove(list, j) break end
            end
            e.e, e.out = Now(), nil
            curInst = e
            Changed()
            return
        end
    end
    curInst.id = id
    Changed()
end

-- How many instances count against the cap now, the cap, the seconds until the
-- next one drops off (nil while none will), and the list of them.
function G.Instances()
    local t, out, free = Now(), {}, nil
    if not JaseQoLDB then return 0, INST_CAP, nil, out end
    for _, e in ipairs(DB().inst) do
        local inside = e == curInst
        local left = INST_WINDOW - (t - (e.e or e.s))
        if inside or left > 0 then
            out[#out + 1] = { rec = e, inside = inside, left = left }
            if not inside and (not free or left < free) then free = left end
        end
    end
    return #out, INST_CAP, free, out
end

-- "Instances 4/5 this hour  •  next frees in 12m"
local function InstText(short)
    local n, cap, free = G.Instances()
    local hex = n >= cap and UI.BAD or (n == cap - 1 and UI.WARN or UI.GOOD)
    local count = UI.Color(hex, n .. "/" .. cap)
    if short then
        return ("Instances %s%s"):format(count, free and ("  •  next in " .. G.Duration(free)) or " this hour")
    end
    return ("Instances %s this hour"):format(count), free and ("next frees in " .. G.Duration(free)) or nil
end

local function CheckZone()
    if not JQ.IsEnabled(KEY) then return end
    local L, me = Live()
    if not L then return end
    local here = Inside()
    TrackInstance(here, me)
    local r = L.run
    if here then
        outSince, outGhost = nil, nil
        if r and r.map == here.map then
            r.e = Now()
            return
        end
        if r then EndRun(L, r.e) end      -- (straight from one instance into another)
        local p = L.paused
        if p and p.map == here.map and Now() - p.at <= GHOST_GAP and Resume(L, me) then return end
        StartRun(L, me, here)
    elseif r then
        if not outSince then
            outSince = Now()
            outGhost = UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") and true or false
            if C_Timer then C_Timer.After(LEAVE_CONFIRM + 0.1, function() JQ.Try("gold tracker: zone", CheckZone) end) end
        elseif Now() - outSince >= LEAVE_CONFIRM then
            EndRun(L, outSince, outGhost)
        end
    end
end

local function CheckSoon()
    for _, delay in ipairs(RECHECKS) do
        if delay == 0 then CheckZone() else C_Timer.After(delay, function() JQ.Try("gold tracker: zone", CheckZone) end) end
    end
end

-- The run you are in now: its record, and how long it has run.
function G.Run()
    local L = Live()
    local r = L and L.run
    if not r then return nil end
    return r, math.max(0, Now() - r.s)
end

-------------------------------------------------------------------------------
--  Coin
-------------------------------------------------------------------------------
local lastMoney, tradeAt
local lootAt        -- GetTime() of the last chat line saying coin was looted or paid by a quest

-- Where a change in coin came from, by what is open when it happens.
local function Shown(name)
    local f = _G[name]
    return f and f.IsShown and f:IsShown() or false
end
local function Source()
    if Shown("TradeFrame") or (tradeAt and GetTime() - tradeAt < 3) then return "trade" end
    if Shown("MailFrame") then return "mail" end
    if Shown("AuctionHouseFrame") or Shown("AuctionFrame") then return "ah" end
    if Shown("MerchantFrame") then return "vendor" end
    return "loot"
end

local function Money()
    local m = GetMoney and GetMoney()
    if type(m) ~= "number" or Secret(m) then return nil end
    return m
end

local function OnMoney()
    local m = Money()
    if not m then return end
    if not lastMoney then lastMoney = m return end
    local d = m - lastMoney
    lastMoney = m
    if d == 0 or not JQ.IsEnabled(KEY) then return end
    local L = Live()
    local s = L and L.session
    if not s then return end
    local src = Source()
    s.wallet = (s.wallet or 0) + d
    s.by = s.by or {}
    local r = L.run
    if r then r.wallet = (r.wallet or 0) + d end
    local function Looted()
        s.by.loot = (s.by.loot or 0) + d
        s.coin = (s.coin or 0) + d
        if r then r.coin = (r.coin or 0) + d end
    end
    local function Other()
        s.by.other = (s.by.other or 0) + d
        if r then r.other = (r.other or 0) + d end
    end
    if src ~= "loot" then
        s.by[src] = (s.by[src] or 0) + d
        -- coin spent at a vendor is an expense. (What a vendor pays you is loot
        -- cashed in: its items were counted.)
        if src == "vendor" and d < 0 then
            s.exp = (s.exp or 0) - d
            if r then r.exp = (r.exp or 0) - d end
        end
    elseif d < 0 then
        Other()         -- left with no window open: not something the run or session spent
    elseif not DB().lootSaid or (lootAt and GetTime() - lootAt <= LOOT_WINDOW) then
        -- (lootSaid: until this game has once been seen to say "You loot ...", every such coin counts)
        Looted()
    else
        -- no chat line yet: it may be a moment behind the coin
        local at = GetTime()
        C_Timer.After(LOOT_WINDOW + 0.1, function()
            JQ.Try("gold tracker: coin", function()
                if lootAt and lootAt >= at then Looted() else Other() end
                Changed()
            end)
        end)
    end
    Changed()
end

-- The game said coin was looted, or a quest paid some.
local function OnLootSaid()
    lootAt = GetTime()
    if JaseQoLDB then DB().lootSaid = true end
end

-------------------------------------------------------------------------------
--  Looted items
-------------------------------------------------------------------------------
local InfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo

-- What one of an item is worth, and by which price ("ah" or "vendor"); nil
-- while the game hasn't loaded the item.
function G.Worth(id)
    if not InfoFn then return nil end
    local ok, name, _, _, _, _, _, _, _, _, _, sell, _, _, bind = pcall(InfoFn, id)
    if not ok or type(name) ~= "string" or Secret(name) then return nil end
    sell = (type(sell) == "number" and not Secret(sell)) and sell or 0
    if bind ~= 1 and JQ.CostToBuy then          -- (1 = binds when picked up: it can't be auctioned)
        local ok2, cost = pcall(JQ.CostToBuy, id, 1)
        if ok2 and type(cost) == "number" and cost > 0 then
            local net = math.floor(cost * (1 - AH_CUT))
            if net > sell then return net, "ah" end
        end
    end
    return sell, "vendor"
end

local function AddLoot(id, n, again)
    if not JQ.IsEnabled(KEY) then return end
    local L = Live()
    if not (L and L.session) then return end
    local each, src = G.Worth(id)
    if not each and not again then
        C_Timer.After(1, function() JQ.Try("gold tracker: loot", AddLoot, id, n, true) end)
        return
    end
    each = each or 0
    for _, rec in ipairs({ L.session, L.run }) do
        rec.items = rec.items or {}
        local it = rec.items[id]
        if not it then
            it = { n = 0, v = 0 }
            rec.items[id] = it
        end
        it.n, it.v, it.t, it.src = it.n + n, it.v + each * n, Now(), src or it.src
    end
    Changed()
end

-- "You receive loot: [Ripsaw]." / "...: [Wool Cloth]x3." as patterns, from the game's own words
local lootPatterns
local function LootPatterns()
    if lootPatterns then return lootPatterns end
    lootPatterns = {}
    for _, g in ipairs({ "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF" }) do
        local fmt = _G[g]
        if type(fmt) == "string" then
            local pat = fmt:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
            lootPatterns[#lootPatterns + 1] = "^" .. pat .. "$"
        end
    end
    return lootPatterns
end

local function OnLoot(msg)
    if type(msg) ~= "string" or Secret(msg) then return end
    for _, pat in ipairs(LootPatterns()) do
        local link, count = msg:match(pat)
        if link then
            local id = tonumber(link:match("item:(%d+)"))
            if id then AddLoot(id, tonumber(count) or 1) end
            return
        end
    end
end

-------------------------------------------------------------------------------
--  Starting up, ticking
-------------------------------------------------------------------------------
local started = false

-- Once per load, when the game knows who you are: carry on with the session
-- (a /reload) or start a new one (a login).
local function Begin(isLogin, isReload)
    local L, me = Live()
    if not L then return false end
    started = true
    lastMoney = Money()
    local t = Now()
    local s = L.session
    local carryOn = s ~= nil and not isLogin and (isReload or t - (s.e or s.s) <= RELOAD_GAP)
    if not carryOn then
        CloseSession(L)
        StartSession(L, me)
    end
    -- a run left open by a logout inside: closed at the moment it was last seen
    local r = L.run
    if r and (isLogin or t - (r.e or r.s) > RELOAD_GAP) and not carryOn then
        EndRun(L, r.e)
    end
    if L.paused and t - (L.paused.at or 0) > GHOST_GAP then L.paused = nil end
    return true
end

local function Tick()
    if not JQ.IsEnabled(KEY) then return end
    local L = Live()
    if not L then return end
    if not started and not Begin() then return end
    if L.session then L.session.e = Now() end
    OnMoney()          -- (a change no event told us about)
    CheckZone()
    SeeUnit("target")
end

local frame, ticker
local function OnEvent(_, event, a, b, c)
    if event == "PLAYER_ENTERING_WORLD" then
        if not started then Begin(a == true, b == true) end
        CheckSoon()
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        CheckSoon()
    elseif event == "PLAYER_MONEY" then
        OnMoney()
    elseif event == "CHAT_MSG_LOOT" then
        OnLoot(a)
    elseif event == "CHAT_MSG_MONEY" then
        OnLootSaid()
    elseif event == "QUEST_TURNED_IN" then
        if type(c) == "number" and c > 0 and JaseQoLDB and DB().lootSaid then lootAt = GetTime() end
    elseif event == "TRADE_SHOW" or event == "TRADE_CLOSED" or event == "TRADE_ACCEPT_UPDATE" then
        tradeAt = GetTime()
    elseif event == "PLAYER_TARGET_CHANGED" then
        SeeUnit("target")
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        SeeUnit("mouseover")
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        if type(a) == "string" then SeeUnit(a) end
    elseif event == "PLAYER_LOGOUT" then
        local L = Live()
        if L and L.session then L.session.e = Now() end
        if L and L.run then L.run.e = Now() end
    end
end

local EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_MONEY", "CHAT_MSG_LOOT", "CHAT_MSG_MONEY",
    "QUEST_TURNED_IN", "TRADE_SHOW", "TRADE_CLOSED", "TRADE_ACCEPT_UPDATE", "PLAYER_LOGOUT",
    "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "NAME_PLATE_UNIT_ADDED" }

local function Enable()
    if not frame then
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", function(...) JQ.Try("gold tracker", OnEvent, ...) end)
    end
    for _, e in ipairs(EVENTS) do frame:RegisterEvent(e) end
    if not ticker then ticker = C_Timer.NewTicker(TICK, function() JQ.Try("gold tracker", Tick) end) end
    -- switched on while playing: start counting from now
    if IsLoggedIn and IsLoggedIn() then
        started = false
        JQ.Try("gold tracker", Tick)
    end
    if G.UpdatePanel then G.UpdatePanel() end
end

local function Disable()
    if frame then frame:UnregisterAllEvents() end
    if ticker then ticker:Cancel(); ticker = nil end
    -- what was running goes to the history as it stands
    local L = Live()
    if L then
        if L.run then EndRun(L, Now()) end
        if L.session then L.session.e = Now() end
        CloseSession(L)
        L.paused = nil
    end
    started, lastMoney, outSince = false, nil, nil
    if curInst then curInst.out = true end
    curInst, instOut = nil, nil
    if G.UpdatePanel then G.UpdatePanel() end
    Changed()
end

-------------------------------------------------------------------------------
--  History, as lists for the page
-------------------------------------------------------------------------------
-- Every run, newest first; the one you are in comes first, marked live.
function G.Runs()
    local out = {}
    for _, L in pairs(DB().live) do
        if L.run then out[#out + 1] = { rec = L.run, live = true } end
    end
    for _, r in ipairs(DB().runs) do out[#out + 1] = { rec = r } end
    return out
end

function G.Sessions()
    local out = {}
    local me = Me()
    for who, L in pairs(DB().live) do
        if L.session and who == me then out[#out + 1] = { rec = L.session, live = true } end
    end
    for _, s in ipairs(DB().sessions) do out[#out + 1] = { rec = s } end
    return out
end

-- The finished runs added up by dungeon.
function G.Dungeons()
    local by, out = {}, {}
    for _, r in ipairs(DB().runs) do
        local key = tostring(r.name) .. (r.diff and (" (" .. r.diff .. ")") or "")
        local d = by[key]
        if not d then
            d = { name = key, runs = 0, secs = 0, gold = 0, best = nil, last = 0 }
            by[key] = d
            out[#out + 1] = d
        end
        local secs = math.max(0, (r.e or r.s) - r.s)
        local made = G.Made(r)
        d.runs, d.secs, d.gold = d.runs + 1, d.secs + secs, d.gold + made
        if not d.best or made > d.best then d.best = made end
        if r.s > d.last then d.last = r.s end
    end
    return out
end

local function Forget(list, rec)
    for i, r in ipairs(list) do
        if r == rec then table.remove(list, i) return true end
    end
    return false
end

-------------------------------------------------------------------------------
--  The live panel: a small card you can drag anywhere
-------------------------------------------------------------------------------
local panel

local function PanelWanted() return JQ.IsEnabled(KEY) and JQ.IsEnabled(PANEL_KEY) end

local function PanelText()
    local s, secs = G.Session()
    local made = s and G.Made(s) or 0
    local rate = s and G.PerHour(made, secs)
    local hex = UI.AccentHex()
    local line1 = ("|cff%sGold|r  %s"):format(hex, rate and (UI.Money(rate) .. " an hour") or "counting...")
    local line2 = s and ("%s in %s this session"):format(UI.Money(made), G.Duration(secs)) or ""
    local line3
    local r, rsecs = G.Run()
    if r then
        local rmade = G.Made(r)
        local rrate = G.PerHour(rmade, rsecs)
        line3 = ("%s  %s  %s%s"):format(G.RunName(r), G.Duration(rsecs), UI.Money(rmade),
            rrate and ("  (" .. UI.Money(rrate) .. " an hour)") or "")
    end
    return line1, line2, line3, InstText(true)
end

-- The lines that add up to gold made, then where the rest of the wallet change came from.
local OTHER = { { "vendor", "Vendors (sales less buying)" }, { "mail", "Mail" }, { "ah", "Auction house" }, { "trade", "Trades" },
    { "other", "Other coin (not counted)" } }
local function TipLines(rec, withOther)
    GameTooltip:AddDoubleLine("Coins", UI.Money(rec.coin or 0), MR, MG, MB, IR, IG, IB)
    GameTooltip:AddDoubleLine("Items (estimated)", UI.Money(G.ItemsWorth(rec)), MR, MG, MB, IR, IG, IB)
    GameTooltip:AddDoubleLine("Expenses", UI.Money(rec.exp or 0), MR, MG, MB, IR, IG, IB)
    GameTooltip:AddDoubleLine("Gold made", UI.Money(G.Made(rec)), AR, AG, AB, IR, IG, IB)
    if withOther then
        for _, src in ipairs(OTHER) do
            local v = rec.by and rec.by[src[1]]
            if v and v ~= 0 then GameTooltip:AddDoubleLine(src[2], UI.Money(v), MR, MG, MB, IR, IG, IB) end
        end
    elseif (rec.other or 0) ~= 0 then
        GameTooltip:AddDoubleLine("Other coin (not counted)", UI.Money(rec.other), MR, MG, MB, IR, IG, IB)
    end
    GameTooltip:AddDoubleLine("Wallet change", UI.Money(rec.wallet or 0), MR, MG, MB, IR, IG, IB)
end

local function PanelTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:SetText("Gold tracker", IR, IG, IB)
    local s, secs = G.Session()
    if s then
        local rate = G.PerHour(G.Made(s), secs)
        GameTooltip:AddDoubleLine("Rate", rate and (UI.Money(rate) .. " an hour") or "counting...", MR, MG, MB, IR, IG, IB)
        GameTooltip:AddDoubleLine("Measured", G.Duration(secs), MR, MG, MB, IR, IG, IB)
        TipLines(s, true)
    end
    local n, cap, _, list = G.Instances()
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Instances this hour", n .. " of " .. cap, AR, AG, AB, IR, IG, IB)
    for _, it in ipairs(list) do
        local e = it.rec
        GameTooltip:AddDoubleLine(("%s  %s  %s"):format(tostring(e.name or "Dungeon"), (Who(e)), Clock(e.s)),
            it.inside and UI.Color(UI.GOOD, "inside now") or ("frees in " .. G.Duration(it.left)), MR, MG, MB, IR, IG, IB)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("An instance counts until an hour after you were last inside it. Walking back into the same one is not counted again.", MR, MG, MB, true)
    GameTooltip:AddLine("Gold made = looted coins + looted items - vendor spending. Mail, the auction house, trades and coin that moves with no loot line are left out.", MR, MG, MB, true)
    GameTooltip:AddLine("Click: the history. Right-click: a new session. Drag to move.", MR, MG, MB, true)
    GameTooltip:Show()
end

local function BuildPanel()
    local d = DB().panel
    panel = CreateFrame("Button", "JaseQoLGoldPanel", UIParent)
    panel:SetSize(230, 55)
    if d.pos then
        panel:SetPoint(d.pos[1], UIParent, d.pos[2], d.pos[3], d.pos[4])
    else
        panel:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end
    panel:SetFrameStrata("LOW")
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    panel:RegisterForDrag("LeftButton")
    panel:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    UI.Surface(panel, 0.85)
    panel.l1 = UI.Text(panel, 12)
    panel.l1:SetPoint("TOPLEFT", 8, -6)
    panel.l1:SetPoint("RIGHT", -8, 0)
    panel.l2 = UI.Text(panel, 10, MR, MG, MB)
    panel.l2:SetPoint("TOPLEFT", 8, -22)
    panel.l2:SetPoint("RIGHT", -8, 0)
    panel.l3 = UI.Text(panel, 10, IR, IG, IB)
    panel.l3:SetPoint("TOPLEFT", 8, -37)
    panel.l3:SetPoint("RIGHT", -8, 0)
    panel.l4 = UI.Text(panel, 10, MR, MG, MB)
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        DB().panel.pos = { p, rp, x, y }
    end)
    panel:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then
            JQ.Try("gold tracker: new session", G.NewSession)
            JQ.Print("Gold tracker: a new session starts now.")
        else
            JQ.Try("gold tracker: open", G.Open)
        end
    end)
    panel:SetScript("OnEnter", PanelTip)
    panel:SetScript("OnLeave", UI.HideTip)
    function panel:Redraw()
        local a, b, c, inst = PanelText()
        self.l1:SetText(a)
        self.l2:SetText(b)
        self.l3:SetText(c or "")
        self.l3:SetShown(c ~= nil)
        self.l4:ClearAllPoints()
        self.l4:SetPoint("TOPLEFT", 8, c and -52 or -37)
        self.l4:SetPoint("RIGHT", -8, 0)
        self.l4:SetText(inst)
        self:SetHeight(c and 70 or 55)
        if GameTooltip:IsOwned(self) then PanelTip(self) end
    end
    local wait = 0
    panel:SetScript("OnUpdate", function(self, elapsed)
        wait = wait + (elapsed or 0)
        if wait < 1 then return end
        wait = 0
        JQ.Try("gold tracker: panel", self.Redraw, self)
    end)
end

function G.UpdatePanel()
    if not JaseQoLDB then return end
    local want = PanelWanted()
    if want and not panel then BuildPanel() end
    if not panel then return end
    panel:SetShown(want)
    if want then panel:Redraw() end
    if JQ.Hub and JQ.Hub.UpdateTabs then JQ.Hub.UpdateTabs() end
end

G.OnChange(function() if panel and panel:IsShown() then panel:Redraw() end end)

UI.OnResetPositions(function()
    if not JaseQoLDB then return end
    DB().panel.pos = nil
    if panel then
        panel:ClearAllPoints()
        panel:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end
end)

-------------------------------------------------------------------------------
--  The page: what is running now, and the history in three lists
-------------------------------------------------------------------------------
local win
local ROW_H, GAP = 22, 10

-- column = { key, label, width, right-aligned }
local VIEWS = {
    { key = "runs", label = "Dungeon runs", cols = {
        { "name", "Dungeon", 170 }, { "who", "Character", 100 }, { "s", "Zoned in", 105 }, { "e", "Zoned out", 62 },
        { "time", "Time", 70, true }, { "gold", "Gold", 90, true }, { "rate", "An hour", 90, true } } },
    { key = "dungeons", label = "By dungeon", cols = {
        { "name", "Dungeon", 170 }, { "runs", "Runs", 50, true }, { "time", "Average time", 86, true },
        { "gold", "Average gold", 90, true }, { "rate", "An hour", 90, true }, { "best", "Best run", 90, true },
        { "last", "Last run", 105 } } },
    { key = "sessions", label = "Sessions", cols = {
        { "who", "Character", 120 }, { "s", "Started", 105 }, { "e", "Ended", 105 }, { "time", "Time", 70, true },
        { "gold", "Gold made", 90, true }, { "rate", "An hour", 90, true }, { "wallet", "Wallet change", 100, true } } },
}
local VIEW = {}
for _, v in ipairs(VIEWS) do VIEW[v.key] = v end

-- A row of a list: { text = { [col key] = shown }, val = { [col key] = sorted by }, rec, live }
local function RunRow(it)
    local r, now = it.rec, Now()
    local e = it.live and now or (r.e or r.s)
    local secs = math.max(0, e - r.s)
    local made = G.Made(r)
    local rate = G.PerHour(made, secs)
    local who, plain = Who(r)
    local name = G.RunName(r) .. (r.diff and (" |cff" .. UI.MUTED_HEX .. r.diff .. "|r") or "")
    return { rec = r, live = it.live, kind = "run",
        text = { name = name, who = who, s = Stamp(r.s), e = it.live and UI.Color(UI.GOOD, "now") or Clock(e),
            time = G.Duration(secs), gold = UI.Money(made), rate = rate and UI.Money(rate) or "" },
        val = { name = G.RunName(r), who = plain, s = r.s, e = e, time = secs, gold = made, rate = rate } }
end

local function SessionRow(it)
    local s, now = it.rec, Now()
    local e = it.live and now or (s.e or s.s)
    local secs = math.max(0, e - s.s)
    local made = G.Made(s)
    local rate = G.PerHour(made, secs)
    local who, plain = Who(s)
    return { rec = s, live = it.live, kind = "session",
        text = { who = who, s = Stamp(s.s), e = it.live and UI.Color(UI.GOOD, "now") or Stamp(e), time = G.Duration(secs),
            gold = UI.Money(made), rate = rate and UI.Money(rate) or "", wallet = UI.Money(s.wallet or 0) },
        val = { who = plain, s = s.s, e = e, time = secs, gold = made, rate = rate, wallet = s.wallet or 0 } }
end

local function DungeonRow(d)
    local avgSecs, avgGold = d.secs / d.runs, d.gold / d.runs
    local rate = G.PerHour(d.gold, d.secs)
    return { kind = "dungeon",
        text = { name = d.name, runs = tostring(d.runs), time = G.Duration(avgSecs), gold = UI.Money(avgGold),
            rate = rate and UI.Money(rate) or "", best = UI.Money(d.best or 0), last = Stamp(d.last) },
        val = { name = d.name, runs = d.runs, time = avgSecs, gold = avgGold, rate = rate, best = d.best or 0, last = d.last } }
end

local function Rows(view)
    local out = {}
    if view == "runs" then
        for _, it in ipairs(G.Runs()) do out[#out + 1] = RunRow(it) end
    elseif view == "sessions" then
        for _, it in ipairs(G.Sessions()) do out[#out + 1] = SessionRow(it) end
    else
        for _, d in ipairs(G.Dungeons()) do out[#out + 1] = DungeonRow(d) end
        table.sort(out, function(a, b) return a.val.last > b.val.last end)
    end
    return out
end

local function Build()
    local d = DB()
    if not VIEW[d.view or ""] then d.view = "runs" end
    win = JQ.Hub.Page("gold", "JaseQoLGold")

    -- the session, the instances and the run, large, across the top
    win.figures = UI.Figures(win, 12, -34, 4, 180)
    for _, c in ipairs(win.figures.cells) do
        -- (a long dungeon name is cut short, never run into the next figure)
        c.num:SetWidth(170); c.label:SetWidth(170)
    end

    -- what is running now: a heading with a rule beneath, then its lines
    win.now = UI.Text(win, 13)
    win.now:SetPoint("TOPLEFT", 12, -82)
    win.now:SetPoint("RIGHT", -150, 0)
    local nowRule = win:CreateTexture(nil, "ARTWORK")
    nowRule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
    nowRule:SetPoint("TOPLEFT", 12, -99); nowRule:SetPoint("TOPRIGHT", -12, -99); nowRule:SetHeight(1)
    win.now2 = UI.Text(win, 11, MR, MG, MB)
    win.now2:SetPoint("TOPLEFT", 12, -106)
    win.now2:SetPoint("RIGHT", -150, 0)
    win.run = UI.Text(win, 12)
    win.run:SetPoint("TOPLEFT", 12, -122)
    win.run:SetPoint("RIGHT", -156, 0)
    win.inst = UI.Text(win, 11, IR, IG, IB, "RIGHT")
    win.inst:SetPoint("TOPRIGHT", -12, -106)
    win.inst:SetWidth(140)

    local fresh = UI.Button(win, "New session", 110, 22)
    fresh:SetPoint("TOPRIGHT", -12, -34)
    fresh:SetScript("OnClick", function()
        JQ.Try("gold tracker: new session", G.NewSession)
        win:Refresh()
    end)
    fresh:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("New session", IR, IG, IB)
        GameTooltip:AddLine("Starts the gold per hour counter again from now. The session so far goes to the history.", MR, MG, MB, true)
        GameTooltip:Show()
    end)
    fresh:SetScript("OnLeave", UI.HideTip)

    -- the three lists
    win.viewBtns = {}
    local prev
    for _, v in ipairs(VIEWS) do
        local b = UI.Button(win, v.label, 110, 22)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("TOPLEFT", 12, -144) end
        b:SetScript("OnClick", function()
            DB().view = v.key
            win.list.offset = 0
            win:Refresh()
        end)
        win.viewBtns[v.key] = b
        prev = b
    end
    win.summary = UI.Text(win, 11, MR, MG, MB, "RIGHT")
    win.summary:SetPoint("TOPRIGHT", -12, -148)
    win.summary:SetPoint("LEFT", prev, "RIGHT", 10, 0)

    -- column headings, a set per list: each sorts on click
    win.heads = {}
    for _, v in ipairs(VIEWS) do
        local head = CreateFrame("Frame", nil, win)
        head:SetPoint("TOPLEFT", 12, -174)
        head:SetPoint("TOPRIGHT", -12, -174)
        head:SetHeight(16)
        head.hs = {}
        d.sort[v.key] = d.sort[v.key] or {}
        local state = d.sort[v.key]
        local function Sorted()
            for _, h in ipairs(head.hs) do h:Update() end
            win.list.offset = 0
            win:Refresh()
        end
        local x = 8
        for _, c in ipairs(v.cols) do
            local h = UI.SortHeading(head, c[2], c[1], state, Sorted, c[4] and "RIGHT" or nil)
            h:SetPoint("LEFT", x, 0)
            h:SetWidth(c[3])
            head.hs[#head.hs + 1] = h
            x = x + c[3] + GAP
        end
        head:Hide()
        win.heads[v.key] = head
    end

    local box = UI.Panel(win)
    box:SetPoint("TOPLEFT", 10, -192)
    box:SetPoint("BOTTOMRIGHT", -10, 204)
    win.empty = UI.Text(box, 12, MR, MG, MB, "CENTER")
    win.empty:SetPoint("LEFT", 40, 0)
    win.empty:SetPoint("RIGHT", -40, 0)
    win.empty:SetWordWrap(true)
    win.empty:Hide()

    win.list = UI.List(box, ROW_H, function(L)
        local row = CreateFrame("Button", nil, L)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        UI.Hover(row)
        row.stripe = UI.Fill(row, IR, IG, IB, 0.03)
        row.picked = UI.Fill(row, AR, AG, AB, 1)   -- picked: the inverted block
        row.cells = {}
        for i = 1, 7 do row.cells[i] = UI.Text(row, 11) end
        row:SetScript("OnEnter", function(self)
            local it = self.data
            if not it or it.kind == "dungeon" then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local r = it.rec
            GameTooltip:SetText(it.kind == "run" and G.RunName(r) or "Session", IR, IG, IB)
            GameTooltip:AddDoubleLine(it.kind == "run" and "Zoned in" or "Started", date("%d %b %Y %H:%M:%S", r.s), MR, MG, MB, IR, IG, IB)
            if not it.live then
                GameTooltip:AddDoubleLine(it.kind == "run" and "Zoned out" or "Ended", date("%d %b %Y %H:%M:%S", r.e or r.s), MR, MG, MB, IR, IG, IB)
            end
            TipLines(r, it.kind == "session")
            GameTooltip:AddLine("Click: its income below.", MR, MG, MB, true)
            if not it.live then GameTooltip:AddLine("Right-click: remove it from the history.", MR, MG, MB, true) end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", UI.HideTip)
        row:SetScript("OnClick", function(self, mouse)
            local it = self.data
            if not it or it.kind == "dungeon" then return end
            if mouse ~= "RightButton" then
                win.sel = it.rec
                win:Refresh()
                return
            end
            if it.live then return end
            local gone = Forget(it.kind == "run" and DB().runs or DB().sessions, it.rec)
            if gone then
                if win.sel == it.rec then win.sel = nil end
                GameTooltip:Hide()
                Changed()
            end
        end)
        return row
    end, function(row, it, i)
        row.data = it
        if row.rule then row.rule:SetColorTexture(UI.RGB(UI.RULE, 0.35)) end
        local on = it.rec ~= nil and it.rec == win.shown
        row.stripe:SetShown(i % 2 == 0 and not on)
        row.picked:SetShown(on)
        local cols = VIEW[DB().view].cols
        local x = 8
        for n, cell in ipairs(row.cells) do
            local c = cols[n]
            if c then
                cell:ClearAllPoints()
                cell:SetPoint("LEFT", x, 0)
                cell:SetWidth(c[3])
                cell:SetJustifyH(c[4] and "RIGHT" or "LEFT")
                cell:SetText(it.text[c[1]] or "")
                UI.InvertText(cell, on)
                cell:Show()
                x = x + c[3] + GAP
            else
                cell:Hide()
            end
        end
    end)
    win.list:SetPoint("TOPLEFT", 4, -4)
    win.list:SetPoint("BOTTOMRIGHT", -4, 4)

    -- the income of the run or session picked above (the one running, when none is)
    -- (a section of its own: the heading line, a rule beneath, then its columns)
    win.incTitle = UI.Text(win, 13)
    win.incTitle:SetPoint("BOTTOMLEFT", 12, 180)
    win.incTitle:SetPoint("RIGHT", -12, 0)
    local incRule = win:CreateTexture(nil, "ARTWORK")
    incRule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
    incRule:SetPoint("BOTTOMLEFT", 12, 175); incRule:SetPoint("BOTTOMRIGHT", -12, 175); incRule:SetHeight(1)
    local ihead = CreateFrame("Frame", nil, win)
    ihead:SetPoint("BOTTOMLEFT", 12, 154)
    ihead:SetPoint("BOTTOMRIGHT", -12, 154)
    ihead:SetHeight(16)
    d.sort.income = d.sort.income or {}
    local ICOLS = { { "t", "Last", 62 }, { "name", "Item", 250 }, { "n", "Count", 50, true }, { "each", "Each", 90, true },
        { "v", "Total", 90, true }, { "src", "Price from", 80 }, { "on", "Counted", 60 } }
    local ihs = {}
    local function ISorted()
        for _, h in ipairs(ihs) do h:Update() end
        win.income.offset = 0
        win:Refresh()
    end
    local ix = 8
    for _, c in ipairs(ICOLS) do
        local h = UI.SortHeading(ihead, c[2], c[1], d.sort.income, ISorted, c[4] and "RIGHT" or nil)
        h:SetPoint("LEFT", ix + (c[1] == "name" and 26 or 0), 0)
        h:SetWidth(c[3] - (c[1] == "name" and 26 or 0))
        ihs[#ihs + 1] = h
        ix = ix + c[3] + GAP
    end
    local ibox = UI.Panel(win)
    ibox:SetPoint("TOPLEFT", win, "BOTTOMLEFT", 10, 152)
    ibox:SetPoint("BOTTOMRIGHT", -10, 10)
    win.incEmpty = UI.Text(ibox, 12, MR, MG, MB, "CENTER")
    win.incEmpty:SetPoint("LEFT", 40, 0)
    win.incEmpty:SetPoint("RIGHT", -40, 0)
    win.incEmpty:SetText("Nothing looted yet.")
    win.incEmpty:Hide()
    win.income = UI.List(ibox, ROW_H, function(L)
        local row = CreateFrame("Button", nil, L)
        UI.Hover(row)
        row.stripe = UI.Fill(row, IR, IG, IB, 0.03)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.cells = {}
        local x = 8
        for n, c in ipairs(ICOLS) do
            local cell = UI.Text(row, 11, IR, IG, IB, c[4] and "RIGHT" or "LEFT")
            cell:SetPoint("LEFT", x + (c[1] == "name" and 26 or 0), 0)
            cell:SetWidth(c[3] - (c[1] == "name" and 26 or 0))
            if c[1] == "name" then row.icon:SetPoint("LEFT", x, 0) end
            row.cells[n] = cell
            x = x + c[3] + GAP
        end
        row:SetScript("OnEnter", function(self)
            local it = self.data
            if not it then return end
            if it.id then
                UI.ItemEnter(self)
                if not GameTooltip:IsOwned(self) then return end
                GameTooltip:AddLine(" ")
            else
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(it.name, IR, IG, IB)
            end
            GameTooltip:AddLine(it.tip or (it.on and "Click: leave it out of the gold made." or "Click: count it in the gold made."), MR, MG, MB, true)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", UI.HideTip)
        row:SetScript("OnClick", function(self)
            local it = self.data
            if not (it and it.item) then return end
            if IsModifiedClick and (IsModifiedClick("CHATLINK") or IsModifiedClick("DRESSUP")) then UI.ItemClick(self) return end
            it.item.off = (not it.item.off) or nil
            Changed()
            win:Refresh()
        end)
        return row
    end, function(row, it, i)
        row.data, row.itemID = it, it.id
        if row.rule then row.rule:SetColorTexture(UI.RGB(UI.RULE, 0.35)) end
        row.stripe:SetShown(i % 2 == 0)
        row.icon:SetTexture(it.icon)
        row:SetAlpha(it.on and 1 or 0.45)
        for n, c in ipairs(ICOLS) do row.cells[n]:SetText(it.text[c[1]] or "") end
    end)
    win.income:SetPoint("TOPLEFT", 4, -4)
    win.income:SetPoint("BOTTOMRIGHT", -4, 4)

    -- The income rows of a run or session: its items, then its coins and expenses.
    local function IncomeRows(rec)
        local out = {}
        for id, item in pairs(rec.items or {}) do
            local name, q = UI.ItemNameQuality(id)
            local r, g, b = UI.QualityColor(q)
            local each = (item.n or 0) > 0 and (item.v or 0) / item.n or 0
            local on = not item.off
            out[#out + 1] = { id = id, item = item, name = name, icon = UI.ItemIcon(id), on = on,
                text = { t = Clock(item.t), name = ("|cff%02x%02x%02x%s|r"):format(r * 255, g * 255, b * 255, name),
                    n = tostring(item.n or 0), each = UI.Money(each), v = UI.Money(item.v or 0),
                    src = item.src == "ah" and "Auction" or "Vendor", on = on and UI.Color(UI.GOOD, "Yes") or UI.Color(UI.MUTED_HEX, "No") },
                val = { t = item.t, name = name, n = item.n, each = each, v = item.v, src = item.src == "ah" and "Auction" or "Vendor",
                    on = on and "a" or "b" } }
        end
        table.sort(out, function(a, b)
            if (a.val.v or 0) ~= (b.val.v or 0) then return (a.val.v or 0) > (b.val.v or 0) end
            return a.id < b.id
        end)
        UI.SortBy(out, DB().sort.income, function(it, key) return it.val[key] end)
        -- (coins and expenses stay at the foot whatever the sort)
        if (rec.coin or 0) ~= 0 then
            out[#out + 1] = { name = "Coins", icon = "Interface\\Icons\\INV_Misc_Coin_01", on = true,
                tip = "Coin looted and from quests.", text = { name = "Coins dropped", v = UI.Money(rec.coin) } }
        end
        if (rec.exp or 0) ~= 0 then
            out[#out + 1] = { name = "Expenses", icon = "Interface\\Icons\\Trade_BlackSmithing", on = true,
                tip = "Repairs and buying at a vendor.",
                text = { name = "Expenses", v = UI.Color(UI.BAD, "-" .. UI.Money(rec.exp)) } }
        end
        local other = rec.other or (rec.by and rec.by.other) or 0
        if other ~= 0 then
            out[#out + 1] = { name = "Other coin", icon = "Interface\\Icons\\INV_Misc_Coin_02", on = false,
                tip = "Coin that came or went with no vendor, mail, auction or trade window open and no loot line in chat. Not counted in the gold made.",
                text = { name = "Other coin (not counted)", v = UI.Money(other) } }
        end
        return out
    end
    win.IncomeRows = IncomeRows

    -- (the figure that matters in ink, the words round it muted)
    local function Ink(t) return UI.Color(UI.INK_HEX, t) end
    local function Mute(t) return UI.Color(UI.MUTED_HEX, t) end

    function win:DrawNow()
        local inst, free = InstText()
        self.inst:SetText(inst .. (free and ("\n" .. UI.Color(UI.MUTED_HEX, free)) or ""))
        local figures = {}
        local s, secs = G.Session()
        if s then
            local made = G.Made(s)
            local rate = G.PerHour(made, secs)
            self.now:SetText(("|cff%sTHIS SESSION|r  %s"):format(UI.AccentHex(),
                rate and (UI.Money(rate) .. " an hour") or "counting..."))
            self.now2:SetText(("%s made in %s  •  coins %s  •  items %s  •  expenses %s  •  started %s"):format(Ink(UI.Money(made)),
                Ink(G.Duration(secs)), Ink(UI.Money(s.coin or 0)), Ink(UI.Money(G.ItemsWorth(s))), Ink(UI.Money(s.exp or 0)), Ink(Clock(s.s))))
            figures[#figures + 1] = { rate and UI.Money(rate) or "counting...", "an hour this session" }
            figures[#figures + 1] = { UI.Money(made), "made in " .. G.Duration(secs) }
        else
            self.now:SetText("No session is running.")
            self.now2:SetText("")
        end
        local r, rsecs = G.Run()
        if r then
            local made = G.Made(r)
            local rate = G.PerHour(made, rsecs)
            self.run:SetText(("|cff%s%s|r  " .. Mute("zoned in") .. " %s  •  %s  •  %s%s"):format(UI.AccentHex(), G.RunName(r), Clock(r.s),
                G.Duration(rsecs), UI.Money(made), rate and ("  •  " .. UI.Money(rate) .. " an hour") or ""))
        else
            self.run:SetText(UI.Color(UI.MUTED_HEX, "Not in a dungeon. A run is timed from zoning in to zoning out."))
        end
        -- the figures: the instances this hour, then the run you are in (else the last one kept)
        local n, cap, nextFree = G.Instances()
        figures[#figures + 1] = { UI.Color(n >= cap and UI.BAD or (n == cap - 1 and UI.WARN or UI.GOOD), n .. "/" .. cap),
            nextFree and ("instances, next in " .. G.Duration(nextFree)) or "instances this hour" }
        local last = not r and JaseQoLDB and DB().runs[1] or nil
        if r then
            figures[#figures + 1] = { UI.Money(G.Made(r)), G.RunName(r) .. ", " .. G.Duration(rsecs) }
        elseif last then
            figures[#figures + 1] = { UI.Money(G.Made(last)), "last run, " .. G.RunName(last) }
        end
        self.figures:Set(figures)
    end

    function win:Refresh()
        if not self:IsShown() then return end
        local view = DB().view
        for key, b in pairs(self.viewBtns) do b:SetOn(key == view) end
        for key, head in pairs(self.heads) do head:SetShown(key == view) end
        self:DrawNow()
        -- whose income is listed below: the row picked, else the run you are in, else the session
        local rec = self.sel
        if rec then
            local found = false
            for _, list in ipairs({ G.Runs(), G.Sessions() }) do
                for _, it in ipairs(list) do
                    if it.rec == rec then found = true end
                end
            end
            if not found then rec, self.sel = nil, nil end
        end
        rec = rec or (G.Run()) or (G.Session())
        self.shown = rec
        if rec then
            local isRun = rec.map ~= nil
            self.incTitle:SetText(("|cff%sINCOME|r  %s" .. Mute(", %s  •  coins ") .. "%s" .. Mute("  •  items ") .. "%s"
                .. Mute("  •  expenses ") .. "%s" .. Mute("  •  ") .. "|cff" .. UI.ACCENT_HEX .. "%s made|r"):format(
                UI.AccentHex(), isRun and G.RunName(rec) or "Session", Stamp(rec.s), UI.Money(rec.coin or 0),
                UI.Money(G.ItemsWorth(rec)), UI.Money(rec.exp or 0), UI.Money(G.Made(rec))))
        else
            self.incTitle:SetText("")
        end
        local inc = rec and IncomeRows(rec) or {}
        self.incEmpty:SetShown(#inc == 0)
        self.income:SetItems(inc, true)
        local items = Rows(view)
        UI.SortBy(items, DB().sort[view], function(it, key) return it.val[key] end)
        -- the totals of what is listed
        local gold, secs, n = 0, 0, 0
        for _, it in ipairs(items) do
            if it.kind ~= "dungeon" then
                gold, secs, n = gold + (it.val.gold or 0), secs + (it.val.time or 0), n + 1
            else
                gold, secs, n = gold + it.val.gold * it.val.runs, secs + it.val.time * it.val.runs, n + it.val.runs
            end
        end
        local rate = G.PerHour(gold, secs)
        self.summary:SetText(n == 0 and "" or ("%d %s  •  %s in %s%s"):format(n,
            view == "sessions" and (n == 1 and "session" or "sessions") or (n == 1 and "run" or "runs"),
            UI.Money(gold), G.Duration(secs), rate and ("  •  " .. UI.Money(rate) .. " an hour") or ""))
        if #items == 0 then
            self.empty:SetText(view == "sessions" and "No sessions yet. One is kept each time you log out."
                or "No dungeon runs yet. Zone into a dungeon or raid and the run is timed until you zone out.")
        end
        self.empty:SetShown(#items == 0)
        self.list:SetItems(items, true)
    end

    win:SetScript("OnShow", function(self) self:Refresh() end)
    local wait, slow = 0, 0
    win:SetScript("OnUpdate", function(self, elapsed)
        wait, slow = wait + (elapsed or 0), slow + (elapsed or 0)
        if wait < 1 then return end
        wait = 0
        -- the figures at the top every second; the lists (a live row's time) every ten
        if slow >= 10 then
            slow = 0
            JQ.Try("gold tracker: page", self.Refresh, self)
        else
            JQ.Try("gold tracker: page", self.DrawNow, self)
        end
    end)
    local queued = false
    G.OnChange(function()
        if queued or not win:IsShown() then return end
        queued = true
        C_Timer.After(0.3, function()
            queued = false
            if win:IsShown() then win:Refresh() end
        end)
    end)
    JQ.Hub.Attach(win, "gold")
end

function G.Open()
    if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return end
    JQ.Hub.Show("gold")
end

local function Toggle()
    if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return end
    JQ.Hub.TogglePage("gold")
end

-------------------------------------------------------------------------------
--  Switches, menu, slash command
-------------------------------------------------------------------------------
JQ.AddModule({
    key = KEY,
    label = "Gold tracker",
    description = "Gold per hour for each session and gold per dungeon run, live and kept as history (/jgold).",
    longDescription = "Counts what you make: looted coin, plus what the items you loot are worth, less what you spend at vendors. A session runs from login to logout; a dungeon run is stamped when you zone in and when you zone out, and numbered. The panel and the page also count the instances you have been into this hour against the game's cap of 5, by instance ID, so walking back into the same one is not counted twice. An item is worth its auction price less the cut when JaseTools has a scan price and it isn't soulbound, else its vendor price; click an item in the income list to leave it out. Mail, the auction house, trades and any coin that moves without a loot line in chat are kept apart as the wallet change. The Gold per hour page lists every run and session with its income, and the runs added up by dungeon.",
    default = true,
    onEnable = Enable,
    onDisable = function()
        Disable()
        if win then win:Hide() end
    end,
    onLoad = function(enabled)
        SLASH_JASEQOLGOLD1 = "/jgold"
        SlashCmdList.JASEQOLGOLD = Toggle
        if enabled then Enable() end
    end,
})

JQ.AddModule({
    key = PANEL_KEY,
    label = "Gold panel",
    description = "A small card on screen with your gold per hour, and the dungeon run you are in. Drag it anywhere. Needs Gold tracker.",
    default = true,
    onEnable = function() G.UpdatePanel() end,
    onDisable = function() G.UpdatePanel() end,
    onLoad = function()
        -- (the panel is built once the game knows who you are)
        C_Timer.After(1, function() JQ.Try("gold tracker: panel", G.UpdatePanel) end)
    end,
})

JQ.AddModule({
    key = SAY_KEY,
    label = "Say the gold of a run",
    description = "A chat line when you zone out of a dungeon: the gold made, how long it took and the rate. Needs Gold tracker.",
    default = true,
})

JQ.Slash["/jgold"] = "Gold per hour"

JQ.Hub.Register({
    key = "gold", label = "Gold per hour", group = "Gold", order = 30,
    enabled = function() return JQ.IsEnabled(KEY) end,
    frame = function() return win end,
    open = function()
        if not JQ.IsEnabled(KEY) then return end
        if not win then Build() end
        return win
    end,
})
JQ.Hub.Register({
    key = "goldPanel", label = "Gold panel", group = "Panels", micro = "Gold panel",
    icon = "Interface\\Icons\\INV_Misc_Coin_01",
    tip = "Shows or hides the gold per hour panel.",
    enabled = function() return JQ.IsEnabled(KEY) end,
    click = function() JQ.SetEnabled(PANEL_KEY, not JQ.IsEnabled(PANEL_KEY)) end,
    on = function() return panel ~= nil and panel:IsShown() end,
})

-- for tests
JQ._Gold = { CheckZone = CheckZone, OnMoney = OnMoney, Begin = Begin, Tick = Tick, Live = Live, SeeUnit = SeeUnit,
    Reset = function()
        started, lastMoney, outSince, outGhost, tradeAt = false, nil, nil, nil, nil
        curInst, instOut = nil, nil
    end }
