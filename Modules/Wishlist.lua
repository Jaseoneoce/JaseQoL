-------------------------------------------------------------------------------
--  JaseTools: Loot wishlist
--
--  A ranked list of the drops you want, per gear slot and per character (like
--  a best-in-slot sheet). Items are added from the Dungeon Journal's new view
--  (right-click a loot card, or search in its Wishlist page).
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
    description = "A ranked wishlist of dungeon drops per gear slot. Right-click loot in the Dungeon Journal (new view) to add it, use its Wishlist page, or import a Wowhead best-in-slot guide there. When a wishlist item drops you get an alert that says whether to roll Need.",
    default = true,
})

local W = {}
JQ.Wishlist = W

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

local charKey
local function CharKey()
    if charKey then return charKey end
    local name = JQ.Alts and JQ.Alts.MyName and JQ.Alts.MyName()
    if type(name) ~= "string" or name == "" then
        local n = UnitName and UnitName("player")
        local r = GetRealmName and GetRealmName()
        if type(n) == "string" and not Secret(n) and n ~= "" then
            name = n .. ((type(r) == "string" and not Secret(r)) and ("-" .. r) or "")
        end
    end
    if type(name) == "string" and name ~= "" then charKey = name end
    return charKey or "?"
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

-- This character's record: { spec = the one picked, specs = { [spec] = { [slot] = { entry, ... } } } }
local function Char()
    JaseQoLDB.wishlist = JaseQoLDB.wishlist or {}
    local db = JaseQoLDB.wishlist
    db.chars = db.chars or {}
    local key = CharKey()
    local c = db.chars[key]
    if not c then c = { specs = {} }; db.chars[key] = c end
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
    local hex = c and c.hex or "|cffffffff"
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
    JQ.Print(("Wishlist: added %s as pick #%d for %s%s."):format(Link(entry), #list, slot,
        #W.Specs() > 1 and (" (" .. W.Spec() .. ")") or ""))
    Changed()
    return #list
end

function W.Remove(id)
    local slot, rank, _, e = W.Find(id)
    if not slot then return end
    local lists = W.Lists()
    table.remove(lists[slot], rank)
    if #lists[slot] == 0 then lists[slot] = nil end
    JQ.Print(("Wishlist: removed %s."):format(Link(e)))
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
local TIER_HEX = { BiS = "|cff59d959", Great = "|cff4da6ff", Good = "|cffffd233", Option = "|cff9e9ea8" }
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
    return rank and ("|cffffd233#" .. rank .. "|r") or ""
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

-- Mark a pick as best in slot, or take the mark off.
function W.ToggleBis(id)
    local _, _, _, e = W.Find(id)
    if not e then return end
    SetTier(e, W.Tier(e) ~= "BiS" and "BiS" or nil)
    Changed()
end

-- The rating button: none -> BiS -> Great -> Good -> Option -> none
function W.CycleTier(id)
    local _, _, _, e = W.Find(id)
    if not e then return end
    local now = W.Tier(e)
    local nextTier = W.TIERS[1]
    for i, t in ipairs(W.TIERS) do
        if t == now then nextTier = W.TIERS[i + 1] end
    end
    SetTier(e, nextTier)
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
function W.Move(id, delta)
    local slot, rank, count = W.Find(id)
    if not slot then return end
    local to = rank + delta
    if to < 1 or to > count then return end
    local list = W.Lists()[slot]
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
    -- what beats it: a higher pick you have, or a BIS you have wherever it's ranked
    local have, first, firstRank = 0, nil, nil
    for i = 1, #list do
        if i ~= rank and (i < rank or list[i].bis) and W.Owned(list[i].id) then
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
--  Journal's loot, the items JaseTools has seen, Polestar's item list when
--  that addon is installed, or the game itself (which only knows items it has
--  shown you). What can't be found is listed, to add by item ID.
-------------------------------------------------------------------------------
local RANK_WORD = {
    bis = "BiS", best = "BiS", great = "Great", good = "Good",
    option = "Option", optional = "Option", alternative = "Option", situational = "Option",
}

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
            if source == "" then source = nil end
        end
        rows[#rows + 1] = { slot = slot, tier = tier, names = list, source = source }
    end
    local i = 1
    while i <= #lines do
        local raw = lines[i]
        local flat = Trim(raw)
        local heading = flat:match("^Best in Slot (.-) for ") or flat:match("^Best (.-) for ")
        local cells = {}
        for cell in (raw .. "\t"):gmatch("(.-)\t") do cells[#cells + 1] = Trim(cell) end
        local tier = RANK_WORD[(cells[1] or ""):lower()]
        if heading then
            slot = HeadingSlot(heading) or slot
        elseif tier and #cells >= 2 then
            -- "BiS <tab> Living Crown <tab> source"
            put(tier, names(cells[2]), cells[3])
        elseif tier then
            -- a cell a line: the item is the next line, its source the one after
            local item, source = lines[i + 1] and Trim(lines[i + 1]), lines[i + 2] and Trim(lines[i + 2])
            if item and not RANK_WORD[item:lower()] then
                if source and (RANK_WORD[(source:match("^%S+") or ""):lower()] or source:find("^Best ")) then source = nil end
                put(tier, names(item), source)
                i = i + (source and 2 or 1)
            end
        else
            -- the tabs are gone: "BiS Living Crown Living Crown (Leatherworking)"
            local word, rest = flat:match("^(%S+) (.+)$")
            tier = word and RANK_WORD[word:lower()]
            if tier and slot then
                local words = {}
                for w in rest:gmatch("%S+") do words[#words + 1] = w end
                local found
                if known then
                    for n = #words, 1, -1 do
                        local list, all = names(table.concat(words, " ", 1, n)), true
                        for _, name in ipairs(list) do
                            if not known(name) then all = false break end
                        end
                        if all and #list > 0 then
                            put(tier, list, table.concat(words, " ", n + 1))
                            found = true
                            break
                        end
                    end
                end
                -- no name in it: a short line is still shown as not found, a sentence is skipped
                if not found and #words <= 8 then put(tier, { rest }, nil) end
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

-- Every item name outside the journal that can be found, built for one import
-- and dropped after it: [lower name] = { {id, name, q}, ... } from the items
-- JaseTools has seen and Polestar's item list (its Codex, loaded on demand).
local nameIndex
local function NameIndex()
    if nameIndex then return nameIndex end
    nameIndex = {}
    local function add(id, name, q)
        local lower = name:lower()
        local list = nameIndex[lower]
        if not list then list = {}; nameIndex[lower] = list end
        for _, e in ipairs(list) do
            if e.id == id then return end
        end
        list[#list + 1] = { id = id, name = name, q = q or 1 }
    end
    for id, it in pairs((JaseQoLDB and JaseQoLDB.items) or {}) do
        if type(id) == "number" and type(it) == "table" and type(it.n) == "string" then add(id, it.n, it.q) end
    end
    local C = _G.Polestar and _G.Polestar.Codex
    if type(C) == "table" and type(C.Each) == "function" then
        if type(C.Load) == "function" then pcall(C.Load) end
        pcall(C.Each, "item", function(id, name, quality, status)
            if type(id) == "number" and type(name) == "string" and status ~= "retired" then add(id, name, quality) end
        end)
    end
    return nameIndex
end

-- The item a name stands for: { id, name, q, slotText, from } or nil. A name
-- several items share (a cloak per rank) is the one with the highest item
-- level the game can tell, or else the lowest ID.
local function ResolveName(name)
    local lower = name:lower()
    for _, fn in ipairs(W.nameLookups) do
        local ok, e = pcall(fn, lower)
        if ok and type(e) == "table" and e.id then return e end
    end
    local best, bestLevel
    for _, e in ipairs(NameIndex()[lower] or {}) do
        local lv = Level(e.id) or -1
        if not best or lv > bestLevel or (lv == bestLevel and e.id < best.id) then best, bestLevel = e, lv end
    end
    if not best then return W.EntryFromGame(name) end
    local g = W.EntryFromGame(best.id)      -- the game's own words for it, when it has them ("Head, Plate")
    return g or { id = best.id, name = best.name, q = best.q }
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

-- Put a parsed guide (W.ParseBis) on a spec's list. Each slot the guide covers
-- becomes the guide's items in its order, rated; picks of yours it doesn't
-- mention stay, underneath. Returns { added, updated, kept, missing = { names } }.
function W.ImportBis(rows, spec)
    spec = spec or W.Spec()
    local lists = W.Lists(spec)
    local old = {}          -- [id] = the entry it was
    for _, list in pairs(lists) do
        for _, e in ipairs(list) do old[e.id] = e end
    end
    local res = { added = 0, updated = 0, kept = 0, missing = {} }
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
                    e.from = r.source or W.NO_SOURCE
                end
                new[r.slot] = new[r.slot] or {}
                table.insert(new[r.slot], e)
                if was then res.updated = res.updated + 1 else res.added = res.added + 1 end
            end
        end
    end
    -- your own picks the guide doesn't mention: under the guide's, in the slot they were in
    for slot, list in pairs(lists) do
        for _, e in ipairs(list) do
            if not placed[e.id] then
                new[slot] = new[slot] or {}
                table.insert(new[slot], e)
                res.kept = res.kept + 1
            end
        end
    end
    for slot in pairs(lists) do lists[slot] = nil end
    for slot, list in pairs(new) do lists[slot] = list end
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
    t.bg = t:CreateTexture(nil, "BACKGROUND")
    t.bg:SetAllPoints()
    t.bg:SetColorTexture(0.045, 0.045, 0.05, 0.94)
    t.edge = t:CreateTexture(nil, "BORDER")       -- the coloured strip down the left: green = roll Need
    t.edge:SetPoint("TOPLEFT"); t.edge:SetPoint("BOTTOMLEFT"); t.edge:SetWidth(3)
    t.icon = t:CreateTexture(nil, "ARTWORK")
    t.icon:SetSize(40, 40)
    t.icon:SetPoint("LEFT", 12, 0)
    t.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local function text(size)
        local fs = t:CreateFontString(nil, "OVERLAY")
        fs:SetFont(STANDARD_TEXT_FONT, size, "")
        fs:SetShadowOffset(1, -1)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        return fs
    end
    t.title = text(10)
    t.title:SetPoint("TOPLEFT", t.icon, "TOPRIGHT", 10, 1)
    t.title:SetTextColor(1, 0.82, 0.2)
    t.name = text(13)
    t.name:SetPoint("TOPLEFT", t.title, "BOTTOMLEFT", 0, -2)
    t.name:SetPoint("RIGHT", -10, 0)
    t.line = text(11)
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
function W.Toast(entry, what, verdict, need)
    if not (CreateFrame and UIParent) then return end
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
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[entry.q or 1]
    t.title:SetText("WISHLIST DROP")
    t.name:SetText(tostring(entry.name or ("item " .. tostring(entry.id))))
    t.name:SetTextColor(c and c.r or 1, c and c.g or 1, c and c.b or 1)
    t.line:SetText(what:gsub("^%l", string.upper) .. ": " .. verdict)
    t.line:SetTextColor(0.9, 0.9, 0.92)
    if need then t.edge:SetColorTexture(0.35, 0.85, 0.35, 1) else t.edge:SetColorTexture(0.5, 0.5, 0.55, 1) end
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
        W.Toast({ id = 2319, name = "Sample wishlist item", q = 3 }, "your BIS for Head", "|cff59d959roll NEED|r", true)
    end
end

-------------------------------------------------------------------------------
--  Alerts
-------------------------------------------------------------------------------
local alerted = {}   -- [id] = GetTime() of the last alert (a roll and the loot window both see a drop)

local function Alert(id, link)
    -- the picked spec's list first, then any other spec that lists it
    local spec = W.Spec()
    local slot, rank, count, better, betterRank = W.Verdict(id, spec)
    if not slot then
        for _, s in ipairs(W.Specs()) do
            if s ~= spec then
                slot, rank, count, better, betterRank = W.Verdict(id, s)
                if slot then spec = s; break end
            end
        end
    end
    if not slot then return end
    local now = GetTime()
    if alerted[id] and now - alerted[id] < 20 then return end
    alerted[id] = now
    local _, _, _, e = W.Find(id, spec)
    if #W.Specs() > 1 then slot = slot .. ", " .. spec end
    local item = (type(link) == "string" and not Secret(link) and link) or Link(e)
    local have = W.Owned(id)
    local what, verdict
    -- "a Great pick for Head", or "pick #2 of 5 for Head" when it has no rating
    local tier = W.Tier(e)
    local pick = tier and ("%s for %s"):format(W.Phrase(e, rank), slot)
        or ("pick #%d of %d for %s"):format(rank, count, slot)
    if have then
        what = pick
        verdict = "|cff9e9ea8you already have it|r"
    elseif better then
        what = pick
        local bt = W.Tier(better)
        verdict = ("|cffffd233you already have your %s (%s): no need|r"):format(
            bt and (W.Label(better) .. (bt ~= "BiS" and " pick" or "")) or ("#" .. betterRank .. " pick"), tostring(better.name))
    elseif tier == "BiS" then
        what = pick
        verdict = "|cff59d959roll NEED|r"
    elseif rank == 1 then
        what = tier and pick or ("your #1 for %s"):format(slot)
        verdict = "|cff59d959roll NEED|r"
    else
        what = pick
        verdict = "|cff59d959roll NEED|r |cff9e9ea8(nothing higher on your list yet)|r"
    end
    JQ.Print(("|cffffd233WISHLIST DROP|r %s - %s: %s"):format(item, what, verdict))
    local need = not have and not better
    JQ.Try("wishlist: toast", W.Toast, e, what, verdict, need)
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
local function Coins(c)
    local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local t = {}
    if g > 0 then t[#t + 1] = g .. "g" end
    if s > 0 then t[#t + 1] = s .. "s" end
    if k > 0 or #t == 0 then t[#t + 1] = k .. "c" end
    return table.concat(t, " ")
end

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
                    JQ.Print(("Wishlist: this vendor sells %s (%s for %s)%s."):format(Link(e),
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
-------------------------------------------------------------------------------
local SHEET = {
    [1] = "Head", [2] = "Neck", [3] = "Shoulder", [15] = "Back", [5] = "Chest", [9] = "Wrist", [10] = "Hands",
    [6] = "Waist", [7] = "Legs", [8] = "Feet", [11] = "Finger0", [12] = "Finger1", [13] = "Trinket0",
    [14] = "Trinket1", [16] = "MainHand", [17] = "SecondaryHand", [18] = "Ranged",
}
local marks = {}   -- [slot id] = the font string on that slot's button
local sheetHooked = false

local function UpdateSheet()
    if not (PaperDollFrame and PaperDollFrame:IsShown() and JaseQoLDB) then return end
    local on = W.On()
    for slotID, name in pairs(SHEET) do
        local btn = _G["Character" .. name .. "Slot"]
        if btn then
            local text = ""
            if on and GetInventoryItemID then
                local id = GetInventoryItemID("player", slotID)
                if type(id) == "number" and not Secret(id) then
                    local slot, rank, _, e = W.Find(id)
                    if slot then text = W.Tag(e, rank) end
                end
            end
            local fs = marks[slotID]
            if text ~= "" and not fs then
                fs = btn:CreateFontString(nil, "OVERLAY")
                fs:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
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
    for _, spec in ipairs(W.Specs()) do
        for _, list in pairs(W.Lists(spec)) do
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
    if event == "PLAYER_LOGIN" then JQ.Try("wishlist: vendor sources", PullSources) end
    if event == "PLAYER_EQUIPMENT_CHANGED" or event == "PLAYER_LOGIN" then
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
for _, e in ipairs({ "START_LOOT_ROLL", "LOOT_OPENED", "MERCHANT_SHOW", "PLAYER_LOGIN", "PLAYER_EQUIPMENT_CHANGED" }) do pcall(ev.RegisterEvent, ev, e) end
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
    description = "In a dungeon, the Dungeon Journal's boss tracker gets a list underneath of the wishlist picks you still need from each boss, and a count on each boss portrait.",
    default = true,
})

local trackPanel
local trackVersion = 0          -- goes up when the wishlist changes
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
    line.text = line:CreateFontString(nil, "OVERLAY")
    line.text:SetFont(STANDARD_TEXT_FONT, 11, "")
    line.text:SetShadowOffset(1, -1)
    line.text:SetJustifyH("LEFT")
    line.text:SetWordWrap(false)
    line.text:SetAllPoints()
    line:SetScript("OnEnter", function(self)
        if not self.itemID then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetItemByID(self.itemID)
        GameTooltip:Show()
    end)
    line:SetScript("OnLeave", function() GameTooltip:Hide() end)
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
        if #need > 0 then
            rows[#rows + 1] = { name = b.name, items = need, dead = killed[b.name] }
            local f = portrait[b.name]
            if f then
                if not f.jqWish then
                    f.jqWish = f:CreateFontString(nil, "OVERLAY")
                    f.jqWish:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
                    f.jqWish:SetPoint("BOTTOMRIGHT", 2, -2)
                end
                f.jqWish:SetText((bis and "|cff59d959" or "|cffffd233") .. #need .. "|r")
            end
        end
    end
    if #rows == 0 then
        if trackPanel then trackPanel:Hide() end
        return
    end
    local p = trackPanel
    if not p or p:GetParent() ~= t then
        p = CreateFrame("Frame", nil, t)
        p.bg = p:CreateTexture(nil, "BACKGROUND")
        p.bg:SetAllPoints()
        p.bg:SetColorTexture(0.07, 0.065, 0.06, 0.88)
        p.head = p:CreateFontString(nil, "OVERLAY")
        p.head:SetFont(STANDARD_TEXT_FONT, 10, "")
        p.head:SetPoint("TOPLEFT", 8, -6)
        p.head:SetTextColor(1, 0.82, 0.2)
        p.lines = {}
        trackPanel = p
    end
    p:ClearAllPoints()
    p:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -3)
    p:SetPoint("TOPRIGHT", t, "BOTTOMRIGHT", 0, -3)
    p.head:SetText("WISHLIST" .. (#W.Specs() > 1 and ("  |cff9e9ea8" .. W.Spec() .. "|r") or ""))
    local n, y = 0, 20
    local function put(text, indent, itemID, alpha)
        n = n + 1
        local line = TrackLine(p, n)
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", 8 + indent, -y)
        line:SetPoint("RIGHT", -6, 0)
        line.text:SetText(text)
        line.itemID = itemID
        line:EnableMouse(itemID ~= nil)
        line:SetAlpha(alpha)
        line:Show()
        y = y + 14
    end
    for _, r in ipairs(rows) do
        local alpha = r.dead and 0.45 or 1
        put((r.dead and "|cff9e9ea8" or "|cffffffff") .. r.name .. (r.dead and "  (killed)" or "") .. "|r", 0, nil, alpha)
        for _, it in ipairs(r.items) do
            local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[it.q or 1]
            put(it.tag .. " " .. ((c and c.hex) or "|cffffffff") .. tostring(it.name) .. "|r"
                .. (it.spec and ("  |cff9e9ea8" .. it.spec .. "|r") or ""), 10, it.id, alpha)
        end
        y = y + 3
    end
    for i = n + 1, #p.lines do p.lines[i]:Hide() end
    p:SetHeight(y + 4)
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
