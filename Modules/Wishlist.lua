-------------------------------------------------------------------------------
--  JaseTools: Loot wishlist
--
--  A list of the gear you want, per gear slot, per spec and per character
--  (a best-in-slot sheet). Its window is WishlistView.lua (/jwish): search
--  every item, or paste a Wowhead best-in-slot guide. This file is the data,
--  the alerts and the import; it needs no other addon. The Dungeon Journal
--  view, when ForeverDungeonJournal is installed, adds right-click on its loot
--  and says where picks drop.
--
--  When a wishlist item drops - a loot roll starts, or it is in the loot
--  window you open - an alert says where it sits on your list and whether to
--  roll Need: your #1 for the slot, a lower pick, or one you no longer need
--  because you already have a higher pick.
--
--  Data: JaseQoLDB.wishlist.chars[character][slot] = { entry, ... } in rank
--  order; entry = { id, name, q (quality), slotText ("Head, Cloth"), from,
--  tier ("BiS" / "Great" / "Good" / "Option": its rating, from a Wowhead guide
--  or set by hand) }. A whole Wowhead best-in-slot guide can be pasted in.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "wishlist"

JQ.AddModule({
    key = KEY,
    label = "Loot wishlist",
    description = "The gear you want per slot and spec, rated; a drop alert says whether to roll Need. /jwish",
    default = true,
})

local W = JQ.Wishlist or {}
JQ.Wishlist = W
local UI = JQ.UI or {}
-- (the shared colours for coloured text; set here too so the lists still load without UI.lua)
UI.GOOD, UI.BAD, UI.WARN = UI.GOOD or "9fd08a", UI.BAD or "ff8a65", UI.WARN or "ffb040"
UI.MUTED_HEX, UI.INK_HEX, UI.ACCENT_HEX = UI.MUTED_HEX or "9a9484", UI.INK_HEX or "e8e3d5", UI.ACCENT_HEX or "ffb000"

W.SLOTS = { "Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet",
    "Finger", "Trinket", "Weapon", "Off hand", "Ranged", "Other" }
local SLOT_OF = {
    Head = "Head", Neck = "Neck", Shoulder = "Shoulder", Back = "Back", Chest = "Chest", Wrist = "Wrist",
    Hands = "Hands", Waist = "Waist", Legs = "Legs", Feet = "Feet", Finger = "Finger", Trinket = "Trinket",
    ["One-Hand"] = "Weapon", ["Main Hand"] = "Weapon", ["Two-Hand"] = "Weapon",
    ["Off Hand"] = "Off hand", ["Held In Off-hand"] = "Off hand", ["Held In Off-Hand"] = "Off hand",
    Ranged = "Ranged", Thrown = "Ranged", Relic = "Ranged",
}

-- "Head, Cloth" -> "Head"; what isn't gear -> "Other"
function W.SlotOf(slotText)
    local s = tostring(slotText or ""):match("^%s*([^,]*)") or ""
    s = s:gsub("%s+$", "")
    return SLOT_OF[s] or "Other"
end

function W.On() return JQ.IsEnabled(KEY) end

local function Secret(v) return issecretvalue ~= nil and issecretvalue(v) or false end

-- The name this character's lists are filed under: its full name from Alt
-- tracking ("First Last"), else "Name-Realm". Asked afresh each time, never
-- kept: early in loading Alt tracking doesn't know the name yet, and a name
-- kept from then filed the session under the wrong one (every list empty).
local function CharKey()
    local name = JQ.Alts and JQ.Alts.MyName and JQ.Alts.MyName()
    if type(name) ~= "string" or name == "" then
        local n = UnitName and UnitName("player")
        local r = GetRealmName and GetRealmName()
        -- (in the first seconds of a login the game answers "Unknown" and a blank realm:
        -- neither is a name to file anything under)
        if type(n) == "string" and not Secret(n) and n ~= "" and n ~= UNKNOWNOBJECT and n ~= "Unknown"
            and type(r) == "string" and not Secret(r) and r ~= "" then
            name = n .. "-" .. r
        end
    end
    return (type(name) == "string" and name ~= "") and name or "?"
end

-- A wishlist per spec. The spec you're looking at (and that the character
-- sheet and the dungeon ranking use) is picked on the Wishlist page and
-- remembered per character; drop alerts look at every spec's list.
local CLASS_SPECS = {
    WARRIOR = { "Arms", "Fury", "Protection" }, PALADIN = { "Holy", "Protection", "Retribution" },
    HUNTER = { "Beast Mastery", "Marksmanship", "Survival" }, ROGUE = { "Assassination", "Combat", "Subtlety" },
    PRIEST = { "Discipline", "Holy", "Shadow" }, SHAMAN = { "Elemental", "Enhancement", "Restoration" },
    MAGE = { "Arcane", "Fire", "Frost" }, WARLOCK = { "Affliction", "Demonology", "Destruction" },
    DRUID = { "Balance", "Feral", "Restoration" },
}
local SLOT_NAME = {}
for _, s in ipairs(W.SLOTS) do SLOT_NAME[s] = true end

function W.Specs()
    local class
    if UnitClass then class = select(2, UnitClass("player")) end
    return (type(class) == "string" and not Secret(class) and CLASS_SPECS[class]) or { "Main" }
end

-- A copied Wowhead cell can say a link's words twice (its icon and its text):
-- "Living Crown Living Crown (Leatherworking Leatherworking)" is said once.
local function Once(s)
    local words = {}
    for w in s:gmatch("%S+") do words[#words + 1] = w end
    local n = #words
    if n < 2 or n % 2 == 1 then return s end
    for i = 1, n / 2 do
        if words[i] ~= words[i + n / 2] then return s end
    end
    return table.concat(words, " ", 1, n / 2)
end
function W.Undouble(s)
    local a, b = s:match("^(.-) %((.-)%)$")
    if a then return Once(a) .. " (" .. Once(b) .. ")" end
    return Once(s)
end

-- Any run of words said twice in a row is said once ("X The Light The Light" -> "X The Light").
local function NoRepeats(s)
    local w = {}
    for word in s:gmatch("%S+") do w[#w + 1] = word end
    local again = true
    while again do
        again = false
        for k = math.floor(#w / 2), 1, -1 do
            for i = 1, #w - 2 * k + 1 do
                local same = true
                for j = 0, k - 1 do
                    if w[i + j] ~= w[i + k + j] then same = false; break end
                end
                if same then
                    for _ = 1, k do table.remove(w, i + k) end
                    again = true
                    break
                end
            end
            if again then break end
        end
    end
    return table.concat(w, " ")
end

-- A guide's source cell for an item, tidied: repeated words once, and without
-- the item's own name in front ("Living Crown (Leatherworking)" -> "Leatherworking",
-- "Royal Seal of Eldre'Thalas The Light and How To Swing It (Dire Maul)" ->
-- "The Light and How To Swing It (Dire Maul)").
function W.CleanSource(source, name)
    if type(source) ~= "string" then return source end
    local a, b = source:match("^(.-) ?%((.-)%)$")
    a = NoRepeats(a or source)
    b = b and NoRepeats(b)
    if type(name) == "string" and name ~= "" and a:sub(1, #name):lower() == name:lower()
        and (#a == #name or a:sub(#name + 1, #name + 1) == " ") then
        a = a:sub(#name + 2)
    end
    if a == "" then return (b and b ~= "") and b or source end
    return b and (a .. " (" .. b .. ")") or a
end

-------------------------------------------------------------------------------
--  Crafted gear: what it is made from (Data\Recipes.lua, JaseTools' own list)
--  and what those materials cost at the auction house.
-------------------------------------------------------------------------------
local recipes, matInfo

-- { prof = "Leatherworking", skill, mats = { { id, n, name, q }, ... } }, or nil when it isn't crafted.
function W.Recipe(id)
    if not recipes then
        recipes, matInfo = {}, {}
        for _, blob in ipairs(JQ.RECIPE_MATS or {}) do
            for mid, q, name in blob:gmatch("(%d+)\t(%d*)\t([^\n]*)\n") do
                matInfo[tonumber(mid)] = { name = name, q = tonumber(q) or 1 }
            end
        end
        for _, blob in ipairs(JQ.RECIPES or {}) do
            for made, prof, skill, mats in blob:gmatch("(%d+)\t([^\t\n]*)\t(%d*)\t([^\n]*)\n") do
                local list = {}
                for mid, n in mats:gmatch("(%d+):(%d+)") do
                    mid = tonumber(mid)
                    local info = matInfo[mid]
                    list[#list + 1] = { id = mid, n = tonumber(n), name = info and info.name or ("item " .. mid), q = info and info.q or 1 }
                end
                recipes[tonumber(made)] = { prof = prof, skill = tonumber(skill) or 0, mats = list }
            end
        end
    end
    return recipes[id]
end

-- Money as text ("12g 05s 00c"): JaseTools' one way of writing it (UI.Money).
local function Coins(c)
    c = math.floor(c + 0.5)
    if UI.Money then
        local ok, s = pcall(UI.Money, c)
        if ok and type(s) == "string" then return s end
    end
    local g, s, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    return (g > 0 and (g .. "g ") or "") .. ((g > 0 or s > 0) and (s .. "s ") or "") .. cc .. "c"
end

W.Coins = Coins

-- A crafted item's materials with what you hold and what the rest costs:
-- { prof, mats = { { id, n, name, q, have, need, cost (nil: no price), short (fewer listed) } },
--   total (of the priced ones), unpriced = how many have no price, priced = any price at all }
function W.CraftCost(id)
    local r = W.Recipe(id)
    if not r then return nil end
    local out = { prof = r.prof, mats = {}, total = 0, unpriced = 0, priced = false }
    for _, m in ipairs(r.mats) do
        local have = 0
        if GetItemCount then
            local ok, n = pcall(GetItemCount, m.id, true)
            if ok and type(n) == "number" then have = n end
        end
        local need = math.max(0, m.n - have)
        local row = { id = m.id, n = m.n, name = m.name, q = m.q, have = have, need = need }
        if need > 0 then
            local cost, enough
            if JQ.CostToBuy then
                local ok, c, e = pcall(JQ.CostToBuy, m.id, need)
                if ok then cost, enough = c, e end
            end
            if cost then
                row.cost, row.short = cost, enough == false
                out.total = out.total + cost
                out.priced = true
            else
                out.unpriced = out.unpriced + 1
            end
        end
        out.mats[#out.mats + 1] = row
    end
    return out
end

-- Adds a crafted item's materials and their cost to a tooltip. True when it added any.
function W.CraftTip(tip, id)
    local c = W.CraftCost(id)
    if not c then return false end
    local ar, ag, ab = UI.Accent()
    tip:AddLine(" ")
    tip:AddLine("Crafted: " .. c.prof, ar, ag, ab)
    for _, m in ipairs(c.mats) do
        local r, g, b = UI.QualityColor(m.q)
        local left = ("%dx %s"):format(m.n, m.name)
        local right
        if m.need == 0 then
            right = "|cff" .. UI.GOOD .. "have it|r"
        else
            right = m.cost and (Coins(m.cost) .. (m.short and " |cff" .. UI.WARN .. "(few listed)|r" or "")) or "|cff" .. UI.MUTED_HEX .. "no price|r"
            if m.have > 0 then right = ("|cff" .. UI.MUTED_HEX .. "have %d|r  "):format(m.have) .. right end
        end
        tip:AddDoubleLine(left, right, r, g, b, UI.RGB(UI.INK))
    end
    if c.priced then
        tip:AddDoubleLine("Materials to buy", Coins(c.total) .. (c.unpriced > 0 and (" |cff" .. UI.MUTED_HEX .. "+ %d with no price|r"):format(c.unpriced) or ""),
            ar, ag, ab, UI.RGB(UI.INK))
    elseif c.unpriced > 0 then
        tip:AddLine("No auction prices yet: they come from an Auctionator or Mastercraft scan.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
    else
        tip:AddLine("You hold every material.", UI.RGB(UI.GOOD_RGB))
    end
    return true
end

-- A slot's list is kept in rating order (BIS, Great, Good, Option, then picks
-- with no rating); picks with the same rating keep the order you gave them.
local SortSlot   -- (below, with the ratings)

-- This character's record: { spec = the one picked, specs = { [spec] = { [slot] = { entry, ... } } } }
local function Char()
    JaseQoLDB.wishlist = JaseQoLDB.wishlist or {}
    local db = JaseQoLDB.wishlist
    db.chars = db.chars or {}
    local key = CharKey()
    local c = db.chars[key]
    -- (no name yet: an empty list for now, not one saved under "?")
    if not c and key == "?" then return { specs = {} } end
    if not c then c = { specs = {} }; db.chars[key] = c end
    if (db.tidied or 0) < 2 then
        -- sources imported before doubled words and the item's own name were taken out
        db.tidied = 2
        for _, ch in pairs(db.chars) do
            for _, lists in pairs(ch.specs or {}) do
                for _, list in pairs(lists) do
                    for _, e in ipairs(list) do
                        if type(e.from) == "string" and not e.vendor then e.from = W.CleanSource(e.from, e.name) end
                    end
                end
            end
        end
    end
    if (db.tidied or 0) < 3 then
        -- empty records left under a "Name-Realm" name by a session filed
        -- under the wrong name (see CharKey)
        db.tidied = 3
        for k, ch in pairs(db.chars) do
            if k ~= key and type(k) == "string" and k:find("-", 1, true) then
                local picks = 0
                for _, lists in pairs(type(ch) == "table" and ch.specs or {}) do
                    for _, list in pairs(lists) do picks = picks + #list end
                end
                if picks == 0 then db.chars[k] = nil end
            end
        end
    end
    if (db.tidied or 0) < 4 then
        -- lists from before a slot was kept in rating order
        db.tidied = 4
        for _, ch in pairs(db.chars) do
            -- (how many picks go under a better-rated one: that character is told once, at login)
            local dropped = 0
            for _, lists in pairs(type(ch) == "table" and ch.specs or {}) do
                for _, list in pairs(lists) do
                    if type(list) == "table" then
                        for i, e in ipairs(list) do
                            for k = i + 1, #list do
                                if W.TierOrder(list[k]) < W.TierOrder(e) then dropped = dropped + 1; break end
                            end
                        end
                        SortSlot(list)
                    end
                end
            end
            if type(ch) == "table" and dropped > 0 then ch.resorted = dropped end
        end
    end
    if not c.specs then
        -- a list from before specs: it becomes the first spec's
        local old = {}
        for k, v in pairs(c) do
            if SLOT_NAME[k] then old[k] = v; c[k] = nil end
        end
        c.specs = { [W.Specs()[1]] = old }
    end
    return c
end

function W.Spec()
    local c = Char()
    local specs = W.Specs()
    for _, s in ipairs(specs) do
        if s == c.spec then return s end
    end
    c.spec = specs[1]
    return c.spec
end

-- The spec you are in right now ("Protection"), or nil when it can't be told
-- (the Spec swap module reads it; without it the picked spec stands in).
function W.ActiveSpec()
    local specs = W.Specs()
    if #specs < 2 then return specs[1] end
    local read = JQ.SpecSwap and JQ.SpecSwap.ActiveSpec
    if not read then return nil end
    local ok, s = pcall(read, specs)
    return ok and s or nil
end

-- A spec's lists (the picked spec's when none is named): { [slot] = { entry, ... } }
function W.Lists(spec)
    local c = Char()
    spec = spec or W.Spec()
    c.specs[spec] = c.specs[spec] or {}
    return c.specs[spec]
end

local listeners = {}
function W.OnChange(fn) listeners[#listeners + 1] = fn end
local function Changed()
    for _, fn in ipairs(listeners) do JQ.Try("wishlist: refresh", fn) end
end

function W.SetSpec(spec)
    for _, s in ipairs(W.Specs()) do
        if s == spec then
            Char().spec = s
            Changed()
            return
        end
    end
end

-- slot, rank, how many in that slot, the entry (nil when it isn't listed)
function W.Find(id, spec)
    if not id then return nil end
    for slot, list in pairs(W.Lists(spec)) do
        for i, e in ipairs(list) do
            if e.id == id then return slot, i, #list, e end
        end
    end
end

function W.Count(spec)
    local n = 0
    for _, list in pairs(W.Lists(spec)) do n = n + #list end
    return n
end

local function Link(e)
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.q or 1]
    local hex = c and c.hex or ("|cff" .. UI.INK_HEX)
    return hex .. "[" .. tostring(e.name or ("item " .. tostring(e.id))) .. "]|r"
end

-- Where an item the journal doesn't list comes from, as learned at a vendor
-- ("Pix Xizzix (Stranglethorn Vale): 50 Pix"), or nil.
W.NO_SOURCE = "not in the journal"
function W.Source(id)
    local db = JaseQoLDB and JaseQoLDB.wishlist
    return db and db.sources and db.sources[id] or nil
end

-- entry = { id, name, q, slotText, from }; slot = the list it goes on (its own slot when nil)
function W.Add(entry, slot)
    if not (entry and type(entry.id) == "number") or W.Find(entry.id) then return end
    slot = slot or W.SlotOf(entry.slotText)
    local lists = W.Lists()
    lists[slot] = lists[slot] or {}
    local list = lists[slot]
    local from, vendor = entry.from, nil
    if not from or from == W.NO_SOURCE or entry.vendor then
        local src = W.Source(entry.id)
        if src then from, vendor = src, true end
    end
    list[#list + 1] = { id = entry.id, name = entry.name, q = entry.q, slotText = entry.slotText, from = from, vendor = vendor }
    JQ.Print(("Added %s to your wishlist as pick #%d for %s%s."):format(Link(entry), #list, slot,
        #W.Specs() > 1 and (" (" .. W.Spec() .. ")") or ""))
    Changed()
    return #list
end

-- The pick taken off last can be put back for a little while (Undo remove in the Wishlist window).
local UNDO_TIME = 15
local lastRemoved   -- { spec, slot, rank, e, at }
W.UNDO_TIME = UNDO_TIME

function W.Remove(id)
    local slot, rank, _, e = W.Find(id)
    if not slot then return end
    local lists = W.Lists()
    table.remove(lists[slot], rank)
    if #lists[slot] == 0 then lists[slot] = nil end
    lastRemoved = { spec = W.Spec(), slot = slot, rank = rank, e = e, at = GetTime and GetTime() or 0 }
    JQ.Print(("Removed %s from your wishlist; Undo remove on the Wishlist page puts it back for %d seconds."):format(Link(e), UNDO_TIME))
    Changed()
end

-- The entry Undo remove would put back and how many seconds it still can, or nil.
function W.CanUndoRemove()
    local r = lastRemoved
    local gone = r and ((GetTime and GetTime() or 0) - r.at)
    if not r or gone > UNDO_TIME then return nil end
    if r.spec ~= W.Spec() or W.Find(r.e.id) then return nil end
    return r.e, math.max(0, UNDO_TIME - gone)
end

function W.UndoRemove()
    local r = lastRemoved
    if not W.CanUndoRemove() then return end
    lastRemoved = nil
    local lists = W.Lists()
    lists[r.slot] = lists[r.slot] or {}
    local list = lists[r.slot]
    table.insert(list, math.max(1, math.min(r.rank, #list + 1)), r.e)
    SortSlot(list)
    JQ.Print(("%s is back on your wishlist."):format(Link(r.e)))
    Changed()
end

function W.Toggle(entry, slot)
    if not entry then return end
    if W.Find(entry.id) then W.Remove(entry.id) else W.Add(entry, slot) end
end

-- A pick's rating, as Wowhead's guides give it: BiS, Great, Good or Option.
-- entry.tier holds it (entry.bis is kept true for BiS: older lists only have that).
W.TIERS = { "BiS", "Great", "Good", "Option" }
local TIER_LABEL = { BiS = "BIS", Great = "Great", Good = "Good", Option = "Option" }
local TIER_HEX = { BiS = "|cff" .. UI.GOOD, Great = "|cff" .. UI.ACCENT_HEX, Good = "|cff" .. UI.INK_HEX, Option = "|cff" .. UI.MUTED_HEX }
local TIER_ORDER = { BiS = 1, Great = 2, Good = 3, Option = 4 }

function W.Tier(e)
    if not e then return nil end
    if e.tier and TIER_LABEL[e.tier] then return e.tier end
    return e.bis and "BiS" or nil
end

-- "BIS", "Great" ... or "#2" for a pick with no rating
function W.Label(e, rank)
    local t = W.Tier(e)
    return t and TIER_LABEL[t] or (rank and ("#" .. rank) or "")
end

-- the same, coloured
function W.Tag(e, rank)
    local t = W.Tier(e)
    if t then return TIER_HEX[t] .. TIER_LABEL[t] .. "|r" end
    return rank and ("|cff" .. UI.WARN .. "#" .. rank .. "|r") or ""
end

-- "your BIS" / "a Great pick" / "pick #2"
function W.Phrase(e, rank)
    local t = W.Tier(e)
    if t == "BiS" then return "your BIS" end
    if t == "Option" then return "an Option pick" end
    if t then return "a " .. TIER_LABEL[t] .. " pick" end
    return "pick #" .. tostring(rank)
end

-- for sorting: BiS first, unrated last
function W.TierOrder(e) return TIER_ORDER[W.Tier(e) or ""] or 5 end

local function SetTier(e, tier)
    e.tier = tier
    e.bis = (tier == "BiS") or nil
end

-- Rating order, the order you gave them within a rating (table.sort alone would shuffle those).
-- True when anything moved.
function SortSlot(list)
    local at, before = {}, {}
    for i, e in ipairs(list) do at[e] = i; before[i] = e end
    table.sort(list, function(a, b)
        local x, y = W.TierOrder(a), W.TierOrder(b)
        if x ~= y then return x < y end
        return at[a] < at[b]
    end)
    for i, e in ipairs(list) do
        if before[i] ~= e then return true end
    end
    return false
end

-- Put every slot of this character back in rating order (see W.CycleTier's
-- hold). Says so to the listeners only when something moved.
function W.Settle()
    local moved = false
    for _, spec in ipairs(W.Specs()) do
        for _, list in pairs(W.Lists(spec)) do
            if type(list) == "table" and SortSlot(list) then moved = true end
        end
    end
    if moved then Changed() end
    return moved
end

-- Mark a pick as best in slot, or take the mark off.
function W.ToggleBis(id)
    local slot, _, _, e = W.Find(id)
    if not e then return end
    SetTier(e, W.Tier(e) ~= "BiS" and "BiS" or nil)
    SortSlot(W.Lists()[slot])
    Changed()
end

-- Give a pick a rating outright ("BiS", "Great", "Good", "Option", or nil for
-- none): the Rate menu. It goes to its rating's place on the list.
function W.SetTier(id, tier)
    local slot, _, _, e = W.Find(id)
    if not e then return end
    if tier ~= nil and not TIER_LABEL[tier] then return end
    SetTier(e, tier)
    SortSlot(W.Lists()[slot])
    Changed()
end

-- True when the item is on any spec's list of this character.
function W.Listed(id)
    for _, s in ipairs(W.Specs()) do
        if W.Find(id, s) then return true end
    end
    return false
end

-- The rating button: none -> BiS -> Great -> Good -> Option -> none.
-- The pick moves to its rating's place on the list (under the ones already rated the same).
-- hold = leave it where it is for now: the Wishlist window's Rate button is
-- clicked several times in a row to reach a rating, and a row that moved away
-- under the mouse would hand the next click to another pick. W.Settle() then
-- puts the list in order (the window calls it when the mouse leaves the button).
-- The drop verdict goes by the ratings, not by where a pick sits meanwhile.
function W.CycleTier(id, hold)
    local slot, _, _, e = W.Find(id)
    if not e then return end
    local now = W.Tier(e)
    local nextTier = W.TIERS[1]
    for i, t in ipairs(W.TIERS) do
        if t == now then nextTier = W.TIERS[i + 1] end
    end
    SetTier(e, nextTier)
    if not hold then SortSlot(W.Lists()[slot]) end
    Changed()
end

-- An item the journal doesn't list, from the game's own item data:
-- { id, name, q, slotText } or nil while the game hasn't loaded it yet (it is
-- asked to). slotText uses the journal's words ("One-Hand, Sword").
local EQUIP = {
    INVTYPE_HEAD = "Head", INVTYPE_NECK = "Neck", INVTYPE_SHOULDER = "Shoulder", INVTYPE_CLOAK = "Back",
    INVTYPE_CHEST = "Chest", INVTYPE_ROBE = "Chest", INVTYPE_WRIST = "Wrist", INVTYPE_HAND = "Hands",
    INVTYPE_WAIST = "Waist", INVTYPE_LEGS = "Legs", INVTYPE_FEET = "Feet", INVTYPE_FINGER = "Finger",
    INVTYPE_TRINKET = "Trinket", INVTYPE_WEAPON = "One-Hand", INVTYPE_WEAPONMAINHAND = "Main Hand",
    INVTYPE_2HWEAPON = "Two-Hand", INVTYPE_WEAPONOFFHAND = "Off Hand", INVTYPE_SHIELD = "Off Hand",
    INVTYPE_HOLDABLE = "Held In Off-hand", INVTYPE_RANGED = "Ranged", INVTYPE_RANGEDRIGHT = "Ranged",
    INVTYPE_THROWN = "Thrown", INVTYPE_RELIC = "Relic",
}
local InfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
function W.EntryFromGame(id)
    if not InfoFn then return nil end
    local ok, name, link, q, _, _, _, sub, _, equipLoc = pcall(InfoFn, id)
    if not ok or type(name) ~= "string" or Secret(name) then
        if type(id) == "number" and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
        return nil
    end
    local itemID = type(id) == "number" and id or (type(link) == "string" and tonumber(link:match("item:(%d+)")))
    if not itemID then return nil end
    local word = EQUIP[equipLoc or ""]
    local hasSub = type(sub) == "string" and sub ~= "" and sub ~= "Miscellaneous"
    local slotText = word and (word .. (hasSub and (", " .. sub) or "")) or (hasSub and sub or nil)
    return { id = itemID, name = name, q = type(q) == "number" and q or 1, slotText = slotText }
end

-- delta = -1 (a rank up) or 1 (a rank down)
-- Up and Down move a pick among the picks with the same rating: the list stays in rating order.
function W.CanMove(id, delta)
    local slot, rank, count = W.Find(id)
    if not slot then return false end
    local to = rank + delta
    if to < 1 or to > count then return false end
    local list = W.Lists()[slot]
    return W.TierOrder(list[rank]) == W.TierOrder(list[to])
end

function W.Move(id, delta)
    local slot, rank, count = W.Find(id)
    if not slot then return end
    local to = rank + delta
    if to < 1 or to > count then return end
    local list = W.Lists()[slot]
    if W.TierOrder(list[rank]) ~= W.TierOrder(list[to]) then
        JQ.Print(("%s can't go %s a pick with a different rating: change its rating with the Rate button to move it there."):format(
            Link(list[rank]), delta < 0 and "above" or "below"))
        return
    end
    list[rank], list[to] = list[to], list[rank]
    Changed()
end

local CountFn = (C_Item and C_Item.GetItemCount) or GetItemCount
function W.Owned(id)
    if not CountFn then return false end
    local ok, n = pcall(CountFn, id, true)
    return ok and type(n) == "number" and not Secret(n) and n > 0
end

-- For a listed item: slot, rank, count, and the higher pick of that slot you
-- already have (its entry and rank), if any. You wear two rings and two
-- trinkets: there it takes two higher picks before a lower one isn't needed.
local WORN = { Finger = 2, Trinket = 2 }
function W.Verdict(id, spec)
    local slot, rank, count = W.Find(id, spec)
    if not slot then return nil end
    local list = W.Lists(spec)[slot]
    -- what beats it: a pick you have with a better rating, or one with the same
    -- rating that is higher on the list (the list shows them in that order)
    local have, first, firstRank = 0, nil, nil
    local mine = W.TierOrder(list[rank])
    for i = 1, #list do
        local theirs = W.TierOrder(list[i])
        if i ~= rank and (theirs < mine or (theirs == mine and i < rank)) and W.Owned(list[i].id) then
            have = have + 1
            if not first then first, firstRank = list[i], i end
        end
    end
    if have >= (WORN[slot] or 1) then return slot, rank, count, first, firstRank end
    return slot, rank, count
end

-- Still worth getting: on the list, not owned, and not beaten by higher picks you have.
function W.Needed(id, spec)
    local slot, _, _, better = W.Verdict(id, spec)
    return slot ~= nil and not better and not W.Owned(id)
end

-- What a pick is worth when ranking where to go: BIS 5, Great 3, Good 2,
-- Option 1; a pick with no rating: #1 3, #2 2, lower 1.
local TIER_POINTS = { BiS = 5, Great = 3, Good = 2, Option = 1 }
function W.Points(entry, rank)
    local t = W.Tier(entry)
    if t then return TIER_POINTS[t] end
    return (rank == 1 and 3) or (rank == 2 and 2) or 1
end

-------------------------------------------------------------------------------
--  Import: a Wowhead best-in-slot guide, pasted
--
--  Wowhead's class guides (wowhead.com/forever/guide/classes/<class>/<spec>/
--  bis-gear) rate the gear for each slot. Like the profession leveling plans,
--  the page has no export, so it comes in as text: Ctrl+A on the page, copy,
--  paste into the import box on the Wishlist page. The part that is read is
--  each slot's table:
--      Best in Slot Head Armor for Holy Paladin in WoW: Forever
--      Rank    Item              Source
--      BiS     Living Crown      Living Crown (Leatherworking)
--      Great   Soulforge Crown   Tier 0.5
--  The cells are split by tabs. Should the paste lose them, the item is the
--  longest run of words after the rank that is an item's name. "A / B" in the
--  item cell is two items of the same rank. The summary table at the top
--  ("Head  Living Crown ...") has no ranks and is left out, as is everything
--  else on the page.
--
--  The text only has names; the item behind a name is found in the Dungeon
--  Journal's loot (which also knows where it drops), JaseTools' own list of
--  everything that can be equipped (Data/ItemNames.lua), the items JaseTools
--  has seen, or the game itself (which only knows items it has shown you).
--  What still can't be found is listed, to add by item ID.
-------------------------------------------------------------------------------
local RANK_WORD = {
    bis = "BiS", best = "BiS", great = "Great", good = "Good",
    option = "Option", optional = "Option", alternative = "Option", situational = "Option",
}
-- A guide can say what a rank is for: "BiS Offensive", "Defensive Great",
-- "BiS Non-Set", "BIS vs Undead". These are the words that go with a rank.
local RANK_NOTE = {
    offensive = true, defensive = true, balanced = true, set = true, ["non-set"] = true, nonset = true,
    threat = true, mitigation = true, alliance = true, horde = true, pvp = true, pve = true,
}
-- A table's rank cell -> its rating, or nil: a rank word alone, or up to four
-- words with one in them. loose = any other words will do (a cell of a tabbed
-- row); otherwise they must be ones that go with a rank, or follow "vs" (a line
-- of its own, which could be anything on the page).
local function RankCell(cell, loose)
    cell = (cell or ""):lower()
    if RANK_WORD[cell] then return RANK_WORD[cell] end
    local tier, n, vs = nil, 0, false
    for w in cell:gmatch("%S+") do
        n = n + 1
        if n > 4 then return nil end
        if w ~= "best" and RANK_WORD[w] then
            tier = tier or RANK_WORD[w]
        elseif w == "vs" or w == "vs." then
            vs = true
        elseif not (loose or vs or RANK_NOTE[w]) then
            return nil
        end
    end
    return tier
end

-- "Shoulder Armor" / "Offhands" / "Librams" -> the list it goes on, or nil
local HEADING_SLOTS = {   -- in this order: "offhand" and "main hand" before "hand"
    { "off%-?%s?hand", "Off hand" }, { "shield", "Off hand" },
    { "main%-?%s?hand", "Weapon" }, { "two%-?%s?hand", "Weapon" }, { "weapon", "Weapon" },
    { "libram", "Ranged" }, { "idol", "Ranged" }, { "totem", "Ranged" }, { "relic", "Ranged" }, { "ranged", "Ranged" },
    { "wand", "Ranged" },
    { "head", "Head" }, { "helm", "Head" }, { "neck", "Neck" }, { "shoulder", "Shoulder" },
    { "back", "Back" }, { "cloak", "Back" }, { "chest", "Chest" }, { "wrist", "Wrist" }, { "bracer", "Wrist" },
    { "hand", "Hands" }, { "glove", "Hands" }, { "waist", "Waist" }, { "belt", "Waist" }, { "leg", "Legs" },
    { "feet", "Feet" }, { "boot", "Feet" }, { "ring", "Finger" }, { "finger", "Finger" }, { "trinket", "Trinket" },
}
local function HeadingSlot(words)
    words = words:lower()
    for _, h in ipairs(HEADING_SLOTS) do
        if words:find(h[1]) then return h[2] end
    end
end

local function Trim(s) return (s:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end

-- Pasted guide text -> { { slot, tier, names = { "Living Crown" }, source }, ... } in page order,
-- or nil and why not. known(name) says whether a name is an item's (used when the tabs are gone).
function W.ParseBis(text, known)
    text = tostring(text or ""):gsub("\r", "\n"):gsub("\194\160", " "):gsub("\226\128\153", "'")
    local lines = {}
    for line in text:gmatch("[^\n]+") do
        if line:find("%S") then lines[#lines + 1] = line end
    end
    local rows, slot = {}, nil
    local function names(cell)
        local out = {}
        for part in (cell .. " / "):gmatch("(.-) / ") do
            part = Trim(part)
            if part ~= "" then out[#out + 1] = part end
        end
        return out
    end
    local function put(tier, list, source)
        if not slot or #list == 0 then return end
        if source then
            source = Trim(source):gsub("%( ", "("):gsub(" %)", ")")
            source = W.Undouble(source)
            if source == "" then source = nil end
        end
        rows[#rows + 1] = { slot = slot, tier = tier, names = list, source = source }
    end
    -- "Living Crown Living Crown (Leatherworking)": the item is the longest run of
    -- words from the start that is an item's name (or names, "A / B"), the rest its source
    -- doubled = only when the name is said again right after it, as the guide's source cell
    -- does ("Living Crown Living Crown (Leatherworking)"): for a row whose own cell isn't a name
    local function fromWords(tier, rest, doubled)
        if not known then return false end
        local words = {}
        for w in rest:gmatch("%S+") do words[#words + 1] = w end
        for n = #words, 1, -1 do
            local list, all = names(table.concat(words, " ", 1, n)), true
            for _, name in ipairs(list) do
                if not known(name) then all = false break end
            end
            if all and doubled then
                for k = 1, n do
                    if words[n + k] ~= words[k] then all = false break end
                end
            end
            if all and #list > 0 then
                put(tier, list, table.concat(words, " ", n + 1))
                return true
            end
        end
        return false
    end
    local function allKnown(list)
        if not known then return true end
        for _, name in ipairs(list) do
            if not known(name) then return false end
        end
        return true
    end
    local i = 1
    while i <= #lines do
        local raw = lines[i]
        local flat = Trim(raw)
        local heading = flat:match("^Best in Slot (.-) for ") or flat:match("^Best (.-) for ")
        local cells = {}
        for cell in (raw .. "\t"):gmatch("(.-)\t") do cells[#cells + 1] = Trim(cell) end
        local tier = RankCell(cells[1], #cells >= 2)
        if heading then
            slot = HeadingSlot(heading) or slot
        elseif tier and #cells >= 2 then
            -- "BiS <tab> Living Crown <tab> source"
            -- (a row that kept only its first tab has the item and its source in one cell)
            local list = names(cells[2])
            if allKnown(list) or not fromWords(tier, table.concat(cells, " ", 2), true) then
                put(tier, list, cells[3])
            end
        elseif tier then
            -- a cell a line: the item is the next line, its source the one after
            local item, source = lines[i + 1] and Trim(lines[i + 1]), lines[i + 2] and Trim(lines[i + 2])
            if item and not RankCell(item) then
                if source and (RankCell(source) or RANK_WORD[(source:match("^%S+") or ""):lower()] or source:find("^Best ")) then source = nil end
                local list = names(item)
                if allKnown(list) then
                    put(tier, list, source)
                    i = i + (source and 2 or 1)
                elseif fromWords(tier, item, true) then     -- (the item and its source on one line)
                    i = i + 1
                else
                    put(tier, list, source)
                    i = i + (source and 2 or 1)
                end
            end
        else
            -- the tabs are gone: "BiS Living Crown Living Crown (Leatherworking)"
            -- (the rank is the first words: "BiS", "BiS Offensive", "Defensive Great")
            local words = {}
            for w in flat:gmatch("%S+") do words[#words + 1] = w end
            local first     -- how many words in the rank ends: the shortest it can be
            tier = nil
            for k = 1, math.min(4, #words - 1) do
                local w = words[k]:lower()
                if RANK_WORD[w] and (w ~= "best" or k == 1) then
                    tier, first = RANK_WORD[w], k
                    break
                elseif not RANK_NOTE[w] then
                    break
                end
            end
            -- ("Best in Slot Guides", a link on the page, is not a row rated Best)
            if tier and slot and not flat:find("^[Bb]est [Ii]n [Ss]lot") then
                -- a word after the rank can be its note or the item's first word: the item's first
                local last = first
                while last < math.min(4, #words - 1) and RANK_NOTE[words[last + 1]:lower()] do last = last + 1 end
                local found, rest = false, nil
                for k = first, last do
                    rest = table.concat(words, " ", k + 1)
                    found = fromWords(tier, rest)
                    if found then break end
                end
                local _, count = rest:gsub("%S+", "")
                -- no name in it: a short line is still shown as not found, a sentence is skipped
                if not found and count <= 8 then put(tier, { rest }, nil) end
            end
        end
        i = i + 1
    end
    if #rows == 0 then
        return nil, "No rated items found in that text. Copy a Wowhead best-in-slot guide (Ctrl+A on the page): its tables have lines like \"BiS  Living Crown\"."
    end
    return rows
end

-- Other modules can add ways to find an item by name: fn(lower name) -> entry or nil.
-- (The Dungeon Journal view adds its loot, which also knows where it drops.)
W.nameLookups = {}

local function Level(id)
    if not InfoFn then return nil end
    local ok, name, _, _, level = pcall(InfoFn, id)
    if ok and type(name) == "string" and type(level) == "number" and not Secret(level) then return level end
end

-- JaseTools' own item list (Data/ItemNames.lua, made from the game's item
-- tables): a line per item that can be equipped.
local ITEM_LINE = "(%d+)\t(%d*)\t(%d*)\t(%d*)\t(%d*)\t([%d%.]*)\t([^\n]*)\n"
-- the game's slot number and kind, in the words the wishlist uses ("One-Hand, Sword")
local INV_WORD = {
    [1] = "Head", [2] = "Neck", [3] = "Shoulder", [5] = "Chest", [6] = "Waist", [7] = "Legs", [8] = "Feet",
    [9] = "Wrist", [10] = "Hands", [11] = "Finger", [12] = "Trinket", [13] = "One-Hand", [14] = "Off Hand",
    [15] = "Ranged", [16] = "Back", [17] = "Two-Hand", [20] = "Chest", [21] = "Main Hand", [22] = "Off Hand",
    [23] = "Held In Off-hand", [25] = "Thrown", [26] = "Ranged", [28] = "Relic",
}
local KIND_WORD = {
    ["4.1"] = "Cloth", ["4.2"] = "Leather", ["4.3"] = "Mail", ["4.4"] = "Plate", ["4.6"] = "Shield",
    ["4.7"] = "Libram", ["4.8"] = "Idol", ["4.9"] = "Totem",
    ["2.0"] = "Axe", ["2.1"] = "Axe", ["2.2"] = "Bow", ["2.3"] = "Gun", ["2.4"] = "Mace", ["2.5"] = "Mace",
    ["2.6"] = "Polearm", ["2.7"] = "Sword", ["2.8"] = "Sword", ["2.10"] = "Staff", ["2.13"] = "Fist Weapon",
    ["2.15"] = "Dagger", ["2.16"] = "Thrown", ["2.18"] = "Crossbow", ["2.19"] = "Wand", ["2.20"] = "Fishing Pole",
}
local function SlotWords(inv, kind)
    local word, sub = INV_WORD[inv or 0], KIND_WORD[kind or ""]
    if word == "Back" or word == "Thrown" then sub = nil end      -- (a cloak is cloth, a thrown weapon thrown)
    return word and (word .. (sub and (", " .. sub) or "")) or sub
end

-- Every item name outside the journal, built for one import and dropped after
-- it: [lower name] = { {id, name, q, lv (item level), cls (class bits or nil), slotText}, ... }
-- from JaseTools' own item list and the items JaseTools has seen.
local nameIndex
local function NameIndex()
    if nameIndex then return nameIndex end
    nameIndex = {}
    local known = {}
    local function add(id, name, q, lv, cls, slotText)
        if known[id] then return end
        known[id] = true
        local lower = name:lower()
        local list = nameIndex[lower]
        if not list then list = {}; nameIndex[lower] = list end
        list[#list + 1] = { id = id, name = name, q = q or 1, lv = lv, cls = cls, slotText = slotText }
    end
    for _, blob in ipairs(JQ.ITEM_NAMES or {}) do
        for id, q, lv, cls, inv, kind, name in blob:gmatch(ITEM_LINE) do
            add(tonumber(id), name, tonumber(q), tonumber(lv), tonumber(cls), SlotWords(tonumber(inv), kind))
        end
    end
    for id, it in pairs((JaseQoLDB and JaseQoLDB.items) or {}) do
        if type(id) == "number" and type(it) == "table" and type(it.n) == "string" then add(id, it.n, it.q) end
    end
    return nameIndex
end

-- Your class as a bit of an item's class list (bit = class ID - 1), or nil
local function ClassBit()
    local id = UnitClass and select(3, UnitClass("player"))
    if type(id) == "number" and not Secret(id) and id >= 1 and id <= 31 then return 2 ^ (id - 1) end
end
local function ClassFits(cls, mine)
    return not (cls and mine) or math.floor(cls / mine) % 2 == 1
end

-- Where an item drops, when another addon's data says: fn(id) -> { {dn = dungeon,
-- boss = name}, ... } or nil. (The Dungeon Journal view adds ForeverDungeonJournal's
-- loot when that addon is installed; the wishlist works without.)
W.dropLookups = {}
function W.Drops(id)
    for _, fn in ipairs(W.dropLookups) do
        local ok, list = pcall(fn, id)
        if ok and type(list) == "table" and list[1] then return list end
    end
end

-- Search the item list: part of a name, or an item ID. slot = only that list's
-- items (nil = any); usable = only what your class can use. Returns up to
-- `limit` entries { id, name, q, lv, slotText, slot, from }, best first, and
-- how many matched in all.
local searchKept   -- the last search: redrawing the same one (after a click on a result) doesn't read the whole item list again
function W.Search(needle, slot, usable, limit)
    needle = tostring(needle or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local out, total = {}, 0
    local wantID = tonumber(needle) or tonumber(needle:match("item:(%d+)"))
    if needle == "" and not slot then return out, 0 end
    local key = needle .. "\t" .. tostring(slot) .. "\t" .. tostring(usable and true or false) .. "\t" .. tostring(limit)
    if searchKept and searchKept.key == key then return searchKept.out, searchKept.total, searchKept.wantID end
    local mine = usable and ClassBit() or nil
    local seen = {}
    for _, blob in ipairs(JQ.ITEM_NAMES or {}) do
        for id, q, lv, cls, inv, kind, name in blob:gmatch(ITEM_LINE) do
            local hit
            if wantID then
                hit = tonumber(id) == wantID
            else
                hit = needle == "" or name:lower():find(needle, 1, true) ~= nil
            end
            if hit then
                local slotText = SlotWords(tonumber(inv), kind)
                local s = W.SlotOf(slotText)
                if (wantID or not slot or s == slot) and (wantID or ClassFits(tonumber(cls), mine)) then
                    total = total + 1
                    seen[tonumber(id)] = true
                    out[#out + 1] = { id = tonumber(id), name = name, q = tonumber(q) or 1, lv = tonumber(lv) or 0,
                        slotText = slotText, slot = s }
                end
            end
        end
    end
    -- an ID the list doesn't have: the game may know it
    if wantID and #out == 0 then
        local g = W.EntryFromGame(math.floor(wantID))
        if g then
            g.slot, g.lv = W.SlotOf(g.slotText), 0
            out[1], total = g, 1
        end
    end
    table.sort(out, function(a, b)
        if a.q ~= b.q then return a.q > b.q end
        if a.lv ~= b.lv then return a.lv > b.lv end
        return a.name < b.name
    end)
    for i = #out, (limit or 200) + 1, -1 do out[i] = nil end
    for _, e in ipairs(out) do
        local drops = W.Drops(e.id)
        e.from = (drops and (drops[1].dn .. (drops[1].boss and (": " .. drops[1].boss) or ""))) or W.Source(e.id)
    end
    -- (an ID the game is still loading is asked for again)
    if total > 0 then searchKept = { key = key, out = out, total = total, wantID = wantID } end
    return out, total, wantID
end

-- Where to go for a pick, from its source text: the place and who or what there.
--   "Stratholme: Ramstein the Gorger"          (a journal's)  -> Stratholme, Ramstein the Gorger
--   "Ramstein the Gorger (Stratholme)"         (a guide's)    -> Stratholme, Ramstein the Gorger
--   "Pix Xizzix (Stranglethorn Vale): 75 Pix"  (a vendor's)   -> Stranglethorn Vale, Pix Xizzix
--   "PvP", "Tier 0.5"                                         -> itself
W.ELSEWHERE = "No source known"
function W.Place(from)
    if type(from) ~= "string" or from == "" or from == W.NO_SOURCE then return W.ELSEWHERE, nil end
    local who, place = from:match("^(.-) %((.-)%)")
    if who and place and place ~= "" then return place, who end
    local dn, boss = from:match("^(.-): (.+)$")
    if dn and dn ~= "" then return dn, boss end
    return from, nil
end

-- Where the picks you still need come from: { {name = place, value, items, bis,
-- great, list = { {e, rank, slot, boss, pts}, ... }}, ... }. A pick counts for
-- every place it drops; what you have, or have a higher pick for, doesn't count.
function W.Places(spec)
    local by, rows = {}, {}
    for slot, list in pairs(W.Lists(spec)) do
        for rank, e in ipairs(list) do
            if W.Needed(e.id, spec) then
                local pts = W.Points(e, rank)
                local drops = W.Drops(e.id)
                if not drops then
                    local place, who = W.Place(e.from)
                    drops = { { dn = place, boss = who } }
                end
                local seenDn = {}
                for _, d in ipairs(drops) do
                    if not seenDn[d.dn] then
                        seenDn[d.dn] = true
                        local g = by[d.dn]
                        if not g then
                            g = { name = d.dn, value = 0, items = 0, bis = 0, great = 0, list = {} }
                            by[d.dn] = g
                            rows[#rows + 1] = g
                        end
                        g.value, g.items = g.value + pts, g.items + 1
                        local tier = W.Tier(e)
                        if tier == "BiS" then g.bis = g.bis + 1 end
                        if tier == "Great" then g.great = g.great + 1 end
                        g.list[#g.list + 1] = { e = e, rank = rank, slot = slot, boss = d.boss, pts = pts }
                    end
                end
            end
        end
    end
    for _, g in ipairs(rows) do
        table.sort(g.list, function(a, b)
            if a.pts ~= b.pts then return a.pts > b.pts end
            return (a.e.name or "") < (b.e.name or "")
        end)
    end
    return rows
end

-- The Home page's "Gear" section: the best run for the picked spec's wishlist
-- and up to two more ("Scholomance", "4 picks still to get", Open). Called as
-- HomeRows(head, line): head(title, note), line(left, right, tipItemID, button).
-- Nothing with the module off or with no pick left to get. Worked out once and
-- kept until the wishlist changes (or ten seconds: a pick looted meanwhile).
local homeRows, homeAt
W.OnChange(function() homeRows = nil end)
function W.HomeRows(head, line)
    if not (W.On() and JaseQoLDB) or type(head) ~= "function" or type(line) ~= "function" then return end
    local now = GetTime and GetTime() or 0
    if not homeRows or now - (homeAt or 0) > 10 then
        homeAt, homeRows = now, {}
        local rows = W.Places()
        table.sort(rows, function(a, b)
            if a.value ~= b.value then return a.value > b.value end
            if a.items ~= b.items then return a.items > b.items end
            return a.name < b.name
        end)
        for _, g in ipairs(rows) do
            if #homeRows >= 3 then break end
            if g.name ~= W.ELSEWHERE then
                homeRows[#homeRows + 1] = { name = g.name, items = g.items, bis = g.bis, id = g.list[1] and g.list[1].e.id or nil }
            end
        end
    end
    if #homeRows == 0 then return end
    head("Gear", #W.Specs() > 1 and ("your " .. W.Spec() .. " wishlist") or "your wishlist")
    for _, r in ipairs(homeRows) do
        local name = r.name
        line(name, ("%d pick%s still to get%s"):format(r.items, r.items == 1 and "" or "s",
                r.bis > 0 and (", %d of them BIS"):format(r.bis) or ""), r.id,
            { label = "Open", on = true, click = function()
                -- the dungeon's page in the Dungeon Journal with My picks lit, else the Wishlist page
                local J = JQ.JournalDungeon
                if J and J.Has(name) then
                    JQ.Try("wishlist: open the dungeon", J.Open, name, true)
                elseif W.Open then
                    JQ.Try("wishlist: open", W.Open)
                end
            end })
    end
end

-- The item a name stands for: { id, name, q, slotText, from } or nil. A name
-- several items share is the one your class can use (a trinket per class),
-- then the one with the highest item level (a cloak per rank), then the
-- lowest ID.
local function ResolveName(name)
    local lower = name:lower()
    for _, fn in ipairs(W.nameLookups) do
        local ok, e = pcall(fn, lower)
        if ok and type(e) == "table" and e.id then return e end
    end
    local mine = ClassBit()
    local best, bestFit, bestLevel
    for _, e in ipairs(NameIndex()[lower] or {}) do
        local fit = 1
        if e.cls and mine then fit = ClassFits(e.cls, mine) and 2 or 0 end
        local lv = e.lv or Level(e.id) or -1
        if not best or fit > bestFit or (fit == bestFit and (lv > bestLevel or (lv == bestLevel and e.id < best.id))) then
            best, bestFit, bestLevel = e, fit, lv
        end
    end
    if not best then return W.EntryFromGame(name) end
    local slotText = best.slotText
    if not slotText then        -- (an item JaseTools has only seen: the game's words for it)
        local g = W.EntryFromGame(best.id)
        slotText = g and g.slotText or nil
    end
    return { id = best.id, name = best.name, q = best.q, slotText = slotText }
end

-- Is this an item's name? (for W.ParseBis, when the pasted text lost its tabs)
function W.KnownName(name)
    local lower = name:lower()
    for _, fn in ipairs(W.nameLookups) do
        local ok, e = pcall(fn, lower)
        if ok and e then return true end
    end
    return NameIndex()[lower] ~= nil
end

-- Put a parsed guide (W.ParseBis) on a spec's list, in place of everything
-- that was on it: the list becomes the guide's items in its order, rated, and
-- picks and ratings of your own are not kept. When nothing in the guide can be
-- found by name the list is left as it was.
-- Returns { added, replaced, skipped, missing = { names } }.
function W.ImportBis(rows, spec)
    spec = spec or W.Spec()
    local lists = W.Lists(spec)
    local old = {}          -- [id] = the entry it was (only its source is read)
    local res = { added = 0, replaced = 0, skipped = 0, missing = {} }
    for _, list in pairs(lists) do
        for _, e in ipairs(list) do old[e.id] = e; res.replaced = res.replaced + 1 end
    end
    local new, placed, saidMissing = {}, {}, {}
    for _, r in ipairs(rows) do
        for _, name in ipairs(r.names) do
            local f = ResolveName(name)
            if not f then
                if not saidMissing[name] then
                    saidMissing[name] = true
                    res.missing[#res.missing + 1] = name
                end
            elseif not placed[f.id] then      -- (listed twice on the page: its first, higher, rank counts)
                placed[f.id] = true
                local was = old[f.id]
                local e = { id = f.id, name = f.name or name, q = f.q or (was and was.q) or 1,
                    slotText = f.slotText or (was and was.slotText), tier = r.tier, bis = (r.tier == "BiS") or nil }
                -- where it comes from: the journal's or a vendor's word for it, else the guide's
                local src = W.Source(f.id)
                if f.from then
                    e.from = f.from
                elseif src then
                    e.from, e.vendor = src, true
                elseif was and was.from and was.from ~= W.NO_SOURCE then
                    e.from, e.vendor = was.from, was.vendor
                else
                    e.from = (r.source and W.CleanSource(r.source, e.name)) or W.NO_SOURCE
                end
                new[r.slot] = new[r.slot] or {}
                table.insert(new[r.slot], e)
                res.added = res.added + 1
            end
        end
    end
    if res.added == 0 then res.replaced = 0 return res end
    -- a slot you already have one of the guide's items for: everything with that
    -- item's rating or a higher one goes on, and the lower rated ones are left
    -- out (two rings and two trinkets are worn: there the second best you have
    -- sets the bar).
    for slot, list in pairs(new) do
        local have = {}
        for _, e in ipairs(list) do
            if W.Owned(e.id) then have[#have + 1] = W.TierOrder(e) end
        end
        table.sort(have)
        local bar = have[WORN[slot] or 1]
        if bar then
            local keep = {}
            for _, e in ipairs(list) do
                if W.TierOrder(e) <= bar or W.Owned(e.id) then
                    keep[#keep + 1] = e
                else
                    res.skipped = res.skipped + 1
                    res.added = res.added - 1
                end
            end
            new[slot] = keep
        end
    end
    for slot in pairs(lists) do lists[slot] = nil end
    for slot, list in pairs(new) do
        SortSlot(list)
        lists[slot] = list
    end
    nameIndex = nil
    Changed()
    return res
end

-------------------------------------------------------------------------------
--  Toast: a small card near the top of the screen for a wishlist drop - the
--  item's icon and name, where it is on the list, and the verdict. Up to
--  three stack downwards; each fades after a while, or on a click.
-------------------------------------------------------------------------------
local TOAST_W, TOAST_H, TOAST_TIME, TOAST_MAX = 360, 58, 10, 3
local toasts = {}   -- the cards, top one first
local shown = {}    -- the ones on screen, in the order they came up

local function PlaceToasts()
    for i, t in ipairs(shown) do
        t:ClearAllPoints()
        t:SetPoint("TOP", UIParent, "TOP", 0, -150 - (i - 1) * (TOAST_H + 6))
    end
end

local function HideToast(t)
    t:Hide()
    for i, s in ipairs(shown) do
        if s == t then table.remove(shown, i); break end
    end
    PlaceToasts()
end

local function NewToast()
    local t = CreateFrame("Button", nil, UIParent)
    t:SetSize(TOAST_W, TOAST_H)
    t:SetFrameStrata("HIGH")
    t.bg = UI.Surface(t, 0.94)     -- it floats on the game world
    t.edge = t:CreateTexture(nil, "BORDER")       -- the coloured strip down the left: green = roll Need
    t.edge:SetPoint("TOPLEFT"); t.edge:SetPoint("BOTTOMLEFT"); t.edge:SetWidth(3)
    t.icon = t:CreateTexture(nil, "ARTWORK")
    t.icon:SetSize(40, 40)
    t.icon:SetPoint("LEFT", 12, 0)
    t.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    t.title = UI.Text(t, 10, UI.Accent())
    t.title:SetPoint("TOPLEFT", t.icon, "TOPRIGHT", 10, 1)
    t.title:SetPoint("RIGHT", -10, 0)
    t.name = UI.Text(t, 13)
    t.name:SetPoint("TOPLEFT", t.title, "BOTTOMLEFT", 0, -2)
    t.name:SetPoint("RIGHT", -10, 0)
    t.line = UI.Text(t, 11)
    t.line:SetPoint("BOTTOMLEFT", t.icon, "BOTTOMRIGHT", 10, -1)
    t.line:SetPoint("RIGHT", -10, 0)
    t:SetScript("OnClick", function(self) HideToast(self) end)
    t:SetScript("OnUpdate", function(self, elapsed)
        self.left = (self.left or 0) - elapsed
        if self.left <= 0 then
            HideToast(self)
        elseif self.left < 1 then
            self:SetAlpha(self.left)
        end
    end)
    t:Hide()
    return t
end

local IconFn = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
-- entry = the wishlist pick; what = "your BIS for Head, Holy"; verdict = the coloured advice
function W.Toast(entry, what, verdict, need, title)
    if not (CreateFrame and UIParent and UI.Text) then return end
    local t
    for _, c in ipairs(toasts) do
        if not c:IsShown() then t = c; break end
    end
    if not t then
        if #toasts < TOAST_MAX then
            t = NewToast()
            toasts[#toasts + 1] = t
        else
            t = shown[1]          -- all three are up: the oldest makes way
            HideToast(t)
        end
    end
    t.title:SetText(title or "WISHLIST DROP")
    if need then t.title:SetTextColor(UI.RGB(UI.GOOD_RGB)) else t.title:SetTextColor(UI.Accent()) end
    t.name:SetText(tostring(entry.name or ("item " .. tostring(entry.id))))
    t.name:SetTextColor(UI.QualityColor(entry.q))
    t.line:SetText(what:gsub("^%l", string.upper) .. ": " .. verdict)
    t.line:SetTextColor(UI.RGB(UI.INK))
    if need then t.edge:SetColorTexture(UI.RGB(UI.GOOD_RGB, 1)) else t.edge:SetColorTexture(UI.RGB(UI.MUTED, 1)) end
    local ok, icon = pcall(IconFn or function() end, entry.id)
    t.icon:SetTexture((ok and icon) or 134400)
    t.left = TOAST_TIME
    t:SetAlpha(1)
    shown[#shown + 1] = t
    PlaceToasts()
    t:Show()
end

-- /jwishtoast: a sample toast, to see what a drop looks like
if SlashCmdList then
    SLASH_JASEQOLWISHTOAST1 = "/jwishtoast"
    SlashCmdList.JASEQOLWISHTOAST = function()
        if not W.On() then JQ.OffMessage(KEY) return end
        W.Toast({ id = 2319, name = "Sample wishlist item", q = 3 }, "your BIS for Head", "|cff" .. UI.GOOD .. "roll NEED|r", true, "WISHLIST DROP  -  ROLL NEED")
    end
end

-------------------------------------------------------------------------------
--  Alerts
-------------------------------------------------------------------------------
local alerted = {}   -- [id] = GetTime() of the last alert (a roll and the loot window both see a drop)

-- What a drop is to one spec's list: nil when it isn't on it, else
-- { spec, e, what = "a Great pick for Head", verdict = coloured advice, need = roll for it }
local function SpecVerdict(id, spec, many)
    local slot, rank, count, better, betterRank = W.Verdict(id, spec)
    if not slot then return nil end
    local _, _, _, e = W.Find(id, spec)
    if many then slot = slot .. ", " .. spec end
    local have = W.Owned(id)
    local what, verdict
    -- "a Great pick for Head", or "pick #2 of 5 for Head" when it has no rating
    local tier = W.Tier(e)
    local pick = tier and ("%s for %s"):format(W.Phrase(e, rank), slot)
        or ("pick #%d of %d for %s"):format(rank, count, slot)
    if have then
        what = pick
        verdict = "|cff" .. UI.MUTED_HEX .. "you already have it|r"
    elseif better then
        what = pick
        local bt = W.Tier(better)
        verdict = ("|cff" .. UI.WARN .. "you already have your %s (%s): no need|r"):format(
            bt and (W.Label(better) .. (bt ~= "BiS" and " pick" or "")) or ("#" .. betterRank .. " pick"), tostring(better.name))
    elseif tier == "BiS" then
        what = pick
        verdict = "|cff" .. UI.GOOD .. "roll NEED|r"
    elseif rank == 1 then
        what = tier and pick or ("your #1 for %s"):format(slot)
        verdict = "|cff" .. UI.GOOD .. "roll NEED|r"
    else
        what = pick
        verdict = "|cff" .. UI.GOOD .. "roll NEED|r |cff" .. UI.MUTED_HEX .. "(nothing higher on your list yet)|r"
    end
    return { spec = spec, e = e, what = what, verdict = verdict, need = not have and not better,
        short = (have and "YOU HAVE IT") or (better and "NO NEED") or "ROLL NEED",
        label = tier and W.Label(e) or ("#" .. rank) }
end

-- A drop on any spec's list is told: the spec picked in the Wishlist window
-- first, else the first other spec that still needs it (an OFFSPEC drop, named
-- in the alert). Every other spec that needs it too is added at the end.
local function Alert(id, link)
    local mine = W.Spec()
    local specs = W.Specs()
    local hits = {}
    local first = SpecVerdict(id, mine, #specs > 1)
    if first then hits[1] = first end
    for _, s in ipairs(specs) do
        if s ~= mine then
            local v = SpecVerdict(id, s, #specs > 1)
            if v then hits[#hits + 1] = v end
        end
    end
    if #hits == 0 then return end
    local now = GetTime()
    if alerted[id] and now - alerted[id] < 20 then return end
    alerted[id] = now
    -- the one to tell: the picked spec's when it needs it, else a spec that does, else the first
    local main = hits[1]
    if not main.need then
        for _, v in ipairs(hits) do
            if v.need then main = v; break end
        end
    end
    local also = {}
    for _, v in ipairs(hits) do
        if v ~= main and v.need then also[#also + 1] = ("%s for %s"):format(v.label, v.spec) end
    end
    local offspec = main.spec ~= mine
    local item = (type(link) == "string" and not Secret(link) and link) or Link(main.e)
    local verdict = main.verdict
    if #also > 0 then verdict = verdict .. "  |cff" .. UI.WARN .. "also " .. table.concat(also, ", ") .. "|r" end
    local title = offspec and ("WISHLIST DROP  -  OFFSPEC: " .. main.spec:upper()) or "WISHLIST DROP"
    JQ.Print(("|cff" .. UI.WARN .. "%s|r %s - %s: %s"):format(title, item, main.what, verdict))
    -- (the card's top line says what to do: its one line of detail can be cut short)
    local card = (offspec and ("OFFSPEC " .. main.spec:upper()) or "WISHLIST DROP") .. "  -  " .. main.short
    JQ.Try("wishlist: toast", W.Toast, main.e, main.what, verdict, main.need, card)
    if PlaySound then pcall(PlaySound, (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959, "Master") end
end

local function IDOf(link)
    if type(link) ~= "string" or Secret(link) then return nil end
    return tonumber(link:match("item:(%d+)"))
end

local function OnRoll(rollID)
    if Secret(rollID) or not GetLootRollItemLink then return end
    local link = GetLootRollItemLink(rollID)
    local id = IDOf(link)
    if id then Alert(id, link) end
end

local function OnLoot()
    if not (GetNumLootItems and GetLootSlotLink) then return end
    local n = GetNumLootItems()
    if type(n) ~= "number" or Secret(n) then return end
    for i = 1, n do
        local link = GetLootSlotLink(i)
        local id = IDOf(link)
        if id then Alert(id, link) end
    end
end

-------------------------------------------------------------------------------
--  Vendors: opening one that sells a wishlist item records it as that item's
--  source, with what it costs ("Pix Xizzix (Stranglethorn Vale): 50 Pix").
--  The gear a vendor sells is remembered too (JaseQoLDB.wishlist.sources), so
--  an item added later already knows where it comes from.
-------------------------------------------------------------------------------
local function Coins(c) return W.Coins(c) end      -- (a vendor's price: the same money text)

local function MerchantCost(i)
    local price
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local info = C_MerchantFrame.GetItemInfo(i)
        price = info and info.price
    elseif GetMerchantItemInfo then
        price = select(3, GetMerchantItemInfo(i))
    end
    local parts = {}
    if GetMerchantItemCostInfo and GetMerchantItemCostItem then
        local n = GetMerchantItemCostInfo(i)
        if type(n) == "number" and not Secret(n) then
            for j = 1, n do
                local _, value, link, currency = GetMerchantItemCostItem(i, j)
                if type(value) == "number" and not Secret(value) and value > 0 then
                    local name = (type(currency) == "string" and not Secret(currency) and currency ~= "" and currency)
                        or (type(link) == "string" and not Secret(link) and link:match("%[(.-)%]")) or nil
                    parts[#parts + 1] = value .. (name and (" " .. name) or "")
                end
            end
        end
    end
    if type(price) == "number" and not Secret(price) and price > 0 then parts[#parts + 1] = Coins(price) end
    return #parts > 0 and table.concat(parts, " + ") or nil
end

local toldVendor = {}   -- [item id] = true: already said this session
local function OnMerchant()
    if not (GetMerchantNumItems and GetMerchantItemLink) then return end
    local n = GetMerchantNumItems()
    if type(n) ~= "number" or Secret(n) or n == 0 then return end
    local who = UnitName and UnitName("npc")
    if type(who) ~= "string" or Secret(who) or who == "" then who = "A vendor" end
    local zone = GetRealZoneText and GetRealZoneText()
    local where = who .. ((type(zone) == "string" and not Secret(zone) and zone ~= "") and (" (" .. zone .. ")") or "")
    W.Lists()
    local db = JaseQoLDB.wishlist
    db.sources = db.sources or {}
    local changed = false
    for i = 1, n do
        local link = GetMerchantItemLink(i)
        local id = IDOf(link)
        if id then
            local cost = MerchantCost(i)
            local text = where .. (cost and (": " .. cost) or "")
            -- on the picked spec's list, or else any other spec's
            local slot, rank, _, e = W.Find(id)
            for _, s in ipairs(W.Specs()) do
                local s2, r2, _, e2 = W.Find(id, s)
                if e2 and e2 ~= e and (not e2.from or e2.from == W.NO_SOURCE or e2.vendor) and e2.from ~= text then
                    e2.from, e2.vendor, changed = text, true, true
                end
                if e2 and not e then slot, rank, e = s2, r2, e2 end
            end
            local gear = e ~= nil
            if not gear then
                local g = W.EntryFromGame(id)
                gear = g ~= nil and W.SlotOf(g.slotText) ~= "Other"
            end
            if gear then db.sources[id] = text end
            -- a listed item with no source of its own (or an older vendor note) takes this one
            if e and (not e.from or e.from == W.NO_SOURCE or e.vendor) then
                if e.from ~= text then e.from, e.vendor, changed = text, true, true end
                if not toldVendor[id] then
                    toldVendor[id] = true
                    JQ.Print(("This vendor sells %s from your wishlist (%s for %s)%s."):format(Link(e),
                        W.Phrase(e, rank), slot, cost and (" for " .. cost) or ""))
                end
            end
        end
    end
    if changed then Changed() end
end

-------------------------------------------------------------------------------
--  Character sheet: what you're wearing that is on the list gets its rank
--  ("#2") in the corner of its slot, or "BIS" when it's marked best in slot.
--  Rated against the list of the spec you are in, not the one picked in the
--  Wishlist window: holy gloves worn as Protection are not Protection's BIS.
-------------------------------------------------------------------------------
local SHEET = {
    [1] = "Head", [2] = "Neck", [3] = "Shoulder", [15] = "Back", [5] = "Chest", [9] = "Wrist", [10] = "Hands",
    [6] = "Waist", [7] = "Legs", [8] = "Feet", [11] = "Finger0", [12] = "Finger1", [13] = "Trinket0",
    [14] = "Trinket1", [16] = "MainHand", [17] = "SecondaryHand", [18] = "Ranged",
}
local marks = {}   -- [slot id] = the font string on that slot's button
local sheetHooked = false

local function UpdateSheet()
    -- (IsVisible, not IsShown: the sheet counts as shown inside a closed character window)
    if not (PaperDollFrame and PaperDollFrame:IsVisible() and JaseQoLDB) then return end
    local on = W.On()
    local spec = W.ActiveSpec() or W.Spec()
    for slotID, name in pairs(SHEET) do
        local btn = _G["Character" .. name .. "Slot"]
        if btn then
            local text = ""
            if on and GetInventoryItemID then
                local id = GetInventoryItemID("player", slotID)
                if type(id) == "number" and not Secret(id) then
                    local slot, rank, _, e = W.Find(id, spec)
                    if slot then text = W.Tag(e, rank) end
                end
            end
            local fs = marks[slotID]
            if text ~= "" and not fs then
                fs = UI.Text(btn, 11)
                UI.SetFont(fs, 11, "OUTLINE")
                fs:SetPoint("TOPLEFT", 2, -2)
                marks[slotID] = fs
            end
            if fs then fs:SetText(text) end
        end
    end
end

local function HookSheet()
    if sheetHooked or not PaperDollFrame then return end
    sheetHooked = true
    PaperDollFrame:HookScript("OnShow", function() JQ.Try("wishlist: character sheet", UpdateSheet) end)
end
W.OnChange(UpdateSheet)
JQ.byKey[KEY].onEnable = function() JQ.Try("wishlist: character sheet", UpdateSheet) end
JQ.byKey[KEY].onDisable = function() JQ.Try("wishlist: character sheet", UpdateSheet) end

-- Vendor sources are shared by every character (JaseQoLDB.wishlist.sources):
-- at login, this character's picks take any source another character learned.
local function PullSources()
    if not (W.On() and JaseQoLDB) then return end
    -- the one-off sort into rating order (see Char) moved picks of this character: said once
    local c = Char()
    if type(c.resorted) == "number" then
        local n = c.resorted
        c.resorted = nil
        local say = function()
            JQ.Print(("Your wishlist picks are now ordered by rating: %d moved under a better-rated pick (Up and Down order picks with the same rating)."):format(n))
        end
        if C_Timer and C_Timer.After then C_Timer.After(4, say) else say() end
    end
    for _, spec in ipairs(W.Specs()) do
        for _, list in pairs(W.Lists(spec)) do
            -- (in rating order, whatever the last session left: a list from before specs, a rating half set)
            SortSlot(list)
            for _, e in ipairs(list) do
                -- (an imported pick the game hadn't loaded then: its slot words now)
                if not e.slotText then
                    local g = W.EntryFromGame(e.id)
                    if g then e.slotText, e.q = g.slotText, g.q end
                end
                local src = W.Source(e.id)
                if src and e.from ~= src and (not e.from or e.from == W.NO_SOURCE or e.vendor) then
                    e.from, e.vendor = src, true
                end
            end
        end
    end
end

local ev = CreateFrame("Frame")
ev:SetScript("OnEvent", function(_, event, a1)
    HookSheet()
    -- nothing before login: talent events come while the game is still loading
    if IsLoggedIn and not IsLoggedIn() then return end
    if event == "PLAYER_LOGIN" then JQ.Try("wishlist: vendor sources", PullSources) end
    if event == "PLAYER_EQUIPMENT_CHANGED" or event == "PLAYER_LOGIN" or event == "ACTIVE_TALENT_GROUP_CHANGED"
        or event == "PLAYER_TALENT_UPDATE" then
        JQ.Try("wishlist: character sheet", UpdateSheet)
        return
    end
    if not W.On() or not JaseQoLDB then return end
    if event == "START_LOOT_ROLL" then
        JQ.Try("wishlist: loot roll", OnRoll, a1)
    elseif event == "MERCHANT_SHOW" then
        -- (a moment for the vendor's list to arrive)
        C_Timer.After(0.4, function() JQ.Try("wishlist: vendor", OnMerchant) end)
    else
        JQ.Try("wishlist: loot window", OnLoot)
    end
end)
for _, e in ipairs({ "START_LOOT_ROLL", "LOOT_OPENED", "MERCHANT_SHOW", "PLAYER_LOGIN", "PLAYER_EQUIPMENT_CHANGED",
    "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE" }) do pcall(ev.RegisterEvent, ev, e) end
W._OnMerchant = OnMerchant

-------------------------------------------------------------------------------
--  Dungeon tracker: the Dungeon Journal's in-dungeon window (its boss
--  portraits) gets a panel underneath listing, boss by boss, the wishlist
--  picks you still need from this dungeon, and a small count on each
--  portrait. Nothing of the journal's is changed: the panel is our own frame
--  hung under its window, redrawn after each of its updates (once a second).
--  Its own switch: "Wishlist in the dungeon tracker".
-------------------------------------------------------------------------------
local TRACK_KEY = "wishlistTracker"
JQ.AddModule({
    key = TRACK_KEY,
    label = "Wishlist in the dungeon tracker",
    description = "In a dungeon, lists the wishlist picks still to get from each boss alive. Needs the Dungeon Journal addon.",
    default = true,
})

local trackPanel
local TRACK_BOSSES, TRACK_ITEMS = 4, 5   -- how many bosses the panel lists, and picks a boss
-- One line a boss ("Boss  3 picks"): every boss alive fits. The boss under the
-- mouse and the one you target show their picks. Click the panel's heading to
-- switch; JaseQoLDB.wishlist.trackCompact keeps it.
local function TrackCompact()
    local db = JaseQoLDB and JaseQoLDB.wishlist
    return db ~= nil and db.trackCompact == true
end
local trackSoon = false
local function TrackSoon()
    if trackSoon or not (C_Timer and C_Timer.After) then return end
    trackSoon = true
    C_Timer.After(0.05, function()
        trackSoon = false
        if W._UpdateTrackPanel then JQ.Try("wishlist: dungeon tracker", W._UpdateTrackPanel) end
    end)
end
local trackVersion = 0         -- goes up when the wishlist changes
local trackCache = {}           -- { dungeon, version, bosses = { {name, items = {...}}, ... } }
W.OnChange(function() trackVersion = trackVersion + 1 end)

-- { {name = boss, items = { {id, name, q, rank, bis, spec}, ... }}, ... } in the journal's boss order
local function TrackBosses(FDJ, dungeon)
    if trackCache.dungeon == dungeon and trackCache.version == trackVersion then return trackCache.bosses end
    local d = FDJ.DB and FDJ.DB[dungeon]
    local picked, specs = W.Spec(), W.Specs()
    local out = {}
    for _, b in ipairs((d and d.bosses) or {}) do
        if type(b) == "table" and type(b.name) == "string" then
            local items, seen = {}, {}
            local function take(loot)
                for _, it in ipairs(type(loot) == "table" and loot or {}) do
                    local id = it[1]
                    if type(id) == "number" and not seen[id] then
                        -- the picked spec's list first, then the others (named)
                        for pass = 1, 2 do
                            for _, s in ipairs(specs) do
                                if (pass == 1) == (s == picked) and not seen[id] then
                                    local slot, rank, _, e = W.Find(id, s)
                                    if slot then
                                        seen[id] = true
                                        items[#items + 1] = { id = id, name = it[2] or e.name, q = it[4] or e.q, rank = rank,
                                            bis = W.Tier(e) == "BiS" or nil, tag = W.Tag(e, rank), order = W.TierOrder(e),
                                            spec = s ~= picked and s or nil, forSpec = s }
                                    end
                                end
                            end
                        end
                    end
                end
            end
            take(b.loot); take(b.probableLoot)
            if #items > 0 then
                table.sort(items, function(x, y)
                    if x.order ~= y.order then return x.order < y.order end
                    if x.rank ~= y.rank then return x.rank < y.rank end
                    return tostring(x.name) < tostring(y.name)
                end)
                out[#out + 1] = { name = b.name, items = items }
            end
        end
    end
    trackCache.dungeon, trackCache.version, trackCache.bosses = dungeon, trackVersion, out
    return out
end

local function TrackLine(panel, i)
    local line = panel.lines[i]
    if line then return line end
    line = CreateFrame("Button", nil, panel)
    line:SetHeight(14)
    line.text = UI.Text(line, 11)
    line.text:SetAllPoints()
    line:SetScript("OnEnter", function(self)
        -- (one line a boss: the boss under the mouse opens)
        if self.boss and panel.open ~= self.boss then TrackSoon() end
        if self.more then
            -- a "+ 3 more" line: what it stands for
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText(self.moreTitle or "Also still to get here", UI.RGB(UI.INK))
            for _, text in ipairs(self.more) do GameTooltip:AddLine(text, UI.RGB(UI.INK)) end
            GameTooltip:Show()
            return
        end
        if not self.itemID then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetItemByID(self.itemID)
        if self.forSpec then GameTooltip:AddLine(("On your %s wishlist"):format(self.forSpec), UI.RGB(UI.MUTED)) end
        GameTooltip:Show()
    end)
    line:SetScript("OnLeave", function(self)
        GameTooltip:Hide()
        if self.boss then TrackSoon() end
    end)
    panel.lines[i] = line
    return line
end

local function ClearBadges(t)
    for _, f in ipairs((t and t.portraits) or {}) do
        if f.jqWish then f.jqWish:SetText("") end
    end
end

local function UpdateTrackPanel()
    local FDJ = _G.ForeverDungeonJournal_NS
    local t = _G.ForeverDungeonJournalRunTracker
    if not (FDJ and t) then return end
    local dungeon = t.run and t.run.dungeon
    if not (t:IsShown() and JaseQoLDB and W.On() and JQ.IsEnabled(TRACK_KEY) and type(dungeon) == "string") then
        if trackPanel then trackPanel:Hide() end
        ClearBadges(t)
        return
    end
    -- which bosses are down, and their portraits (for the counts)
    local killed, portrait = {}, {}
    for _, f in ipairs(t.portraits or {}) do
        if f:IsShown() and type(f.boss) == "table" and type(f.boss.name) == "string" then
            portrait[f.boss.name] = f
            if f.kill then killed[f.boss.name] = true end
        end
    end
    ClearBadges(t)
    -- what is still needed, boss by boss
    local rows = {}
    for _, b in ipairs(TrackBosses(FDJ, dungeon)) do
        local need, bis = {}, false
        for _, it in ipairs(b.items) do
            if W.Needed(it.id, it.forSpec) then
                need[#need + 1] = it
                if it.bis then bis = true end
            end
        end
        -- bosses already down this run are left out: nothing more to get from them
        if #need > 0 and not killed[b.name] then
            rows[#rows + 1] = { name = b.name, items = need }
            local f = portrait[b.name]
            if f then
                if not f.jqWish then
                    f.jqWish = UI.Text(f, 12)
                    UI.SetFont(f.jqWish, 12, "OUTLINE")
                    f.jqWish:SetPoint("BOTTOMRIGHT", 2, -2)
                end
                f.jqWish:SetText((bis and "|cff" .. UI.GOOD or "|cff" .. UI.WARN) .. #need .. "|r")
            end
        end
    end
    if #rows == 0 then
        -- an empty wishlist has nothing to say here; one with picks says there's nothing left to get
        local any = false
        for _, s in ipairs(W.Specs()) do
            if W.Count(s) > 0 then any = true end
        end
        if not any then
            if trackPanel then trackPanel:Hide() end
            return
        end
    end
    local p = trackPanel
    if not p or p:GetParent() ~= t then
        p = CreateFrame("Frame", nil, t)
        p.bg = UI.Surface(p, 0.88)     -- it floats on the game world, under the dungeon tracker
        p.head = UI.Text(p, 10, UI.Accent())
        p.head:SetPoint("TOPLEFT", 8, -6)
        -- the heading is a button: one line a boss, or every pick
        p.headBtn = CreateFrame("Button", nil, p)
        p.headBtn:SetPoint("TOPLEFT", 4, -2)
        p.headBtn:SetPoint("TOPRIGHT", -4, -2)
        p.headBtn:SetHeight(16)
        UI.Hover(p.headBtn)
        p.headBtn:SetScript("OnClick", function()
            local db = JaseQoLDB and JaseQoLDB.wishlist
            if not db then return end
            db.trackCompact = (not db.trackCompact) or nil
            if W._UpdateTrackPanel then JQ.Try("wishlist: dungeon tracker", W._UpdateTrackPanel) end
            GameTooltip:Hide()
        end)
        p.headBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText("Wishlist picks in this dungeon", UI.RGB(UI.INK))
            GameTooltip:AddLine(TrackCompact()
                and "One line a boss: point at a boss to see his picks. The boss you target stays open.\nClick: list every pick again."
                or "Click: one line a boss, so every boss still alive fits. Point at a boss to see his picks.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
            GameTooltip:Show()
        end)
        p.headBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        p.lines = {}
        trackPanel = p
    end
    local compact = TrackCompact()
    -- (hung above the tracker, the panel grows upwards and its lines would slide
    -- from under the mouse: there a boss's picks come in his tooltip instead)
    local inline = compact and not p.above
    local open
    if inline then
        for _, line in ipairs(p.lines) do
            if line:IsShown() and line.boss and line:IsMouseOver() then open = line.boss end
        end
    end
    p.open = open
    p:ClearAllPoints()
    p:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -3)
    p:SetPoint("TOPRIGHT", t, "BOTTOMRIGHT", 0, -3)
    p.head:SetText("WISHLIST" .. (#W.Specs() > 1 and ("  |cff" .. UI.MUTED_HEX .. W.Spec() .. "|r") or "")
        .. (compact and "  |cff" .. UI.MUTED_HEX .. "one line a boss|r" or ""))
    local n, y = 0, 20
    -- boss = the boss the line belongs to (one line a boss: the mouse on it keeps him open)
    local function put(text, indent, itemID, forSpec, more, boss, moreTitle)
        n = n + 1
        local line = TrackLine(p, n)
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", 8 + indent, -y)
        line:SetPoint("RIGHT", -6, 0)
        line.text:SetText(text)
        line.itemID, line.forSpec, line.more, line.boss, line.moreTitle = itemID, forSpec, more, boss, moreTitle
        line:EnableMouse(itemID ~= nil or more ~= nil or boss ~= nil)
        line:Show()
        y = y + 14
    end
    local function itemText(it)
        local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[it.q or 1]
        -- another spec's pick: its spec in front, short ("Prot"), where it can't be cut off
        return it.tag .. (it.spec and (" |cff" .. UI.MUTED_HEX .. it.spec:sub(1, 4) .. "|r") or "") .. " "
            .. ((c and (it.q or 1) ~= 1 and c.hex) or ("|cff" .. UI.INK_HEX)) .. tostring(it.name) .. "|r"
    end
    if #rows == 0 then
        put("|cff" .. UI.MUTED_HEX .. "Nothing you still need here|r", 0)
    end
    -- The boss you have targeted comes first, with every pick of his: the
    -- list is cut short below, and must not cut the boss you are on.
    local here
    if UnitName then
        local ok, who = pcall(UnitName, "target")
        if ok and type(who) == "string" and not Secret(who) then
            for i, r in ipairs(rows) do
                if r.name == who then
                    here = r
                    table.remove(rows, i)
                    table.insert(rows, 1, r)
                    break
                end
            end
        end
    end
    -- the next few bosses only: the panel must not run off the screen
    for i, r in ipairs(rows) do
        if not compact and i > TRACK_BOSSES then
            local more, rest = #rows - TRACK_BOSSES, {}
            for k = i, #rows do
                rest[#rest + 1] = ("%s  |cff" .. UI.MUTED_HEX .. "%d pick%s|r"):format(rows[k].name, #rows[k].items, #rows[k].items == 1 and "" or "s")
            end
            put(("|cff" .. UI.MUTED_HEX .. "+ %d more boss%s with picks|r"):format(more, more == 1 and "" or "es"), 0, nil, nil, rest)
            break
        end
        local whole = not compact or r == here or (open ~= nil and r.name == open)
        if whole then
            put("|cff" .. UI.INK_HEX .. r.name .. "|r" .. (r == here and "  |cff" .. UI.GOOD .. "your target|r" or ""), 0, nil, nil, nil,
                inline and r.name or nil)
            for k, it in ipairs(r.items) do
                if k > TRACK_ITEMS and r ~= here and not compact then
                    local rest = {}
                    for m = k, #r.items do rest[#rest + 1] = itemText(r.items[m]) end
                    put(("|cff" .. UI.MUTED_HEX .. "+ %d more|r"):format(#rest), 10, nil, nil, rest)
                    break
                end
                put(itemText(it), 10, it.id, it.spec, nil, inline and r.name or nil)
            end
            y = y + 3
        else
            -- one line: the boss and how many picks (green when one is a BIS)
            local bis, rest = false, nil
            for _, it in ipairs(r.items) do
                if it.bis then bis = true end
            end
            if not inline then
                rest = {}
                for _, it in ipairs(r.items) do rest[#rest + 1] = itemText(it) end
            end
            put(("|cff" .. UI.INK_HEX .. "%s|r  %s%d pick%s|r"):format(r.name, bis and "|cff" .. UI.GOOD or "|cff" .. UI.WARN, #r.items, #r.items == 1 and "" or "s"),
                0, nil, nil, rest, inline and r.name or nil, r.name)
            y = y + 1
        end
    end
    for i = n + 1, #p.lines do p.lines[i]:Hide() end
    p:SetHeight(y + 4)
    -- no room under the tracker: above it instead
    -- (one line a boss: by the height with the longest boss open, so pointing
    -- at a boss can't flip the panel from under the tracker to above it)
    local tall = y
    if compact then
        local most = 0
        for _, r in ipairs(rows) do most = math.max(most, #r.items) end
        tall = y + most * 14 + 3
    end
    local bottom = t.GetBottom and t:GetBottom()
    p.above = false
    if type(bottom) == "number" and bottom - (tall + 4) - 3 < 0 then
        p.above = true
        p:ClearAllPoints()
        p:SetPoint("BOTTOMLEFT", t, "TOPLEFT", 0, 3)
        p:SetPoint("BOTTOMRIGHT", t, "TOPRIGHT", 0, 3)
    end
    p:Show()
end
W._UpdateTrackPanel = UpdateTrackPanel

local trackHooked = false
local function HookTracker()
    local FDJ = _G.ForeverDungeonJournal_NS
    if trackHooked or not (hooksecurefunc and type(FDJ) == "table" and type(FDJ.UpdateRunTracker) == "function") then return end
    trackHooked = true
    hooksecurefunc(FDJ, "UpdateRunTracker", function() JQ.Try("wishlist: dungeon tracker", UpdateTrackPanel) end)
end
local trackEv = CreateFrame("Frame")
trackEv:SetScript("OnEvent", function() HookTracker() end)
pcall(trackEv.RegisterEvent, trackEv, "PLAYER_LOGIN")
pcall(trackEv.RegisterEvent, trackEv, "PLAYER_ENTERING_WORLD")

-- for tests
W._Alert = Alert
