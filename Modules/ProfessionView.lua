-------------------------------------------------------------------------------
--  JaseTools: Professions (one window)
--
--  Opening a profession shows this window instead of the game's:
--    left    : your recipes, grouped as the game groups them, with the
--              game's skill-up chevrons, the profit of one craft and how many
--              you can make; search, filters, and sorting by profit
--    middle  : the recipe you picked: what it needs for N crafts (you have /
--              your alts have, and what would be made or bought), what the
--              materials cost on the auction house - buying each one, or
--              making it yourself from its own materials where that is
--              cheaper - Make, Make all and Plan mats. An enchant also
--              gets the item to put it on, picked here under its materials
--    right   : two tabs. Plan: the request plan with its Take from bank /
--              Send / Make buttons and auto ticks, docked here while the
--              window is open. Guide: a leveling plan imported from Wowhead
--              (pasted in as text); the step your skill is on is drawn here
--              as an order of work - what has to be made first (sub-crafts,
--              each with its own Make), then the main craft.
--  "Classic view" opens the game's own window until you close it.
--  While your character moves (running, jumping, falling - not on a flight
--  path) the window fades to 20% so you can see where you're going, like the
--  world map; it's whole again when you stop, or while the mouse is over it.
--  WoW Forever's all-professions book (K, the micro-menu button) opens this
--  window straight away on the profession you used last; its "All
--  professions" button opens the book itself. Forever's book has no
--  ProfessionsBookFrame (the debug log showed it): it is caught where it is
--  opened, ToggleProfessionsBook.
--
--  The game's window is still open underneath: a profession's data and
--  crafting only work while it is, and hiding it would close the profession.
--  So it is moved off the screen and made see-through (never resized: that
--  breaks its layout), and put back whenever this window closes or Classic
--  view is asked for.
--
--  JaseQoLDB.profView = { win = {...}, canMake = bool, skillUps = bool,
--    sort = nil | "desc" | "asc" (by profit), tab = "plan" | "guide",
--    guides = { [profession] = { name, steps = {...}, at } } (the Wowhead plans imported), lastLine = skill line last open,
--    skip = { ["Character|Profession"] = { [step key] = true } } (guide steps you skipped here),
--    debug = bool, debugLog = { "time  text", ... } (/jprof debug: what opening professions does),
--    hideGold = bool (the list's Gold button off), crafts = { [recipe id] = the count you last typed for it },
--    toldOff = bool (the line about the game's window, said once when the module is switched off) }
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "profView"

JQ.AddModule({
    key = KEY,
    label = "Professions: one window",
    description = "One window for a profession: recipes, materials, gold, your plan and a leveling guide. Needs "
        .. ((JQ.byKey and JQ.byKey.altRequest and JQ.byKey.altRequest.label) or "Request mats from alts") .. ".",
    default = false,
})

local UI = JQ.UI
-- (the shared colours; set here too in case UI.lua is an older one)
UI.GOOD, UI.BAD, UI.WARN = UI.GOOD or "9fd08a", UI.BAD or "ff8a65", UI.WARN or "ffb040"
local win, db
local classic = false      -- the game's own window was asked for, until it closes
local tucked               -- the game's window's own scale and alpha while it is out of sight
local recipes = {}         -- the open profession's learned recipes
local byID = {}
local byOut = {}           -- [item made] = recipe
local byName = {}
local selected             -- recipe id
local pending = false
local RefreshDetail, RefreshGuide, SetList, RefreshFigures   -- forward (below)
local PlanGuideStep, PlanGuideTo, NextOrderEntry, SetTab   -- forward (the guide, below)

-- Skill lines, to switch profession from this window (the game's own tabs are out of sight).
local LINES = {
    Alchemy = 171, Blacksmithing = 164, Cooking = 185, Enchanting = 333, Engineering = 202,
    ["First Aid"] = 129, Inscription = 773, Jewelcrafting = 755, Leatherworking = 165,
    Mining = 186, Tailoring = 197,
}

-------------------------------------------------------------------------------
--  Debug log (/jprof debug): every step of opening a profession, kept in
--  JaseQoLDB.profView.debugLog (saved on /reload or logout) so it can be read.
-------------------------------------------------------------------------------
local function Dbg(fmt, ...)
    if not (db and db.debug) then return end
    local ok, text = pcall(string.format, fmt, ...)
    if not ok then text = tostring(fmt) end
    db.debugLog = db.debugLog or {}
    table.insert(db.debugLog, ("%.2f  %s"):format(GetTime and GetTime() or 0, text))
    while #db.debugLog > 400 do table.remove(db.debugLog, 1) end
end

-- Your professions as the game lists them (the spellbook's), name -> the skill line
-- the game opens it with. Those are what opening a profession needs.
local function GameLines()
    local out = {}
    if not (GetProfessions and GetProfessionInfo) then return out end
    local ok, a, b, c, d, e, f = pcall(GetProfessions)
    if not ok then return out end
    for _, idx in pairs({ a, b, c, d, e, f }) do
        if idx then
            local ok2, name, _, _, _, _, _, line = pcall(GetProfessionInfo, idx)
            if ok2 and name and line then out[name] = line end
        end
    end
    return out
end

-- The skill line to open a profession with: the game's own list first, then what
-- this window learned while it was open, then the usual IDs.
local function LineFor(prof)
    if not prof then return nil end
    local game = GameLines()
    if game[prof] then return game[prof] end
    if prof == "Smelting" and game.Mining then return game.Mining end
    local learned = db and db.lines
    if learned and learned[prof] then return learned[prof] end
    if prof == "Mining" and learned and learned.Smelting then return learned.Smelting end
    return LINES[prof] or (prof == "Smelting" and LINES.Mining) or nil
end

local LINES_BY_ID = {}
for _, id in pairs(LINES) do LINES_BY_ID[id] = true end

local DIFF = {   -- skill-up chance, as the game colours it
    [0] = { 1.00, 0.50, 0.25 }, [1] = { 1.00, 1.00, 0.00 }, [2] = { 0.25, 0.75, 0.25 }, [3] = { 0.50, 0.50, 0.50 },
}
-- The game's own skill-up chevrons (its recipe list's art), by skill-up chance; none when trivial.
local SKILL_ATLAS = { [0] = "Professions-Icon-Skill-High", [1] = "Professions-Icon-Skill-Medium", [2] = "Professions-Icon-Skill-Low" }
local SKILL_TEXT = { [0] = "^^^", [1] = "^^", [2] = "^" }      -- where that art isn't in the client
local SKILL_WORD = { [0] = "high", [1] = "medium", [2] = "low", [3] = "none" }
local atlasOK = {}
local function HasAtlas(name)
    if atlasOK[name] == nil then
        local ok, info = pcall(function() return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) end)
        atlasOK[name] = (ok and info) and true or false
    end
    return atlasOK[name]
end
local RecipeProfit   -- forward (the gold section below)
local ShowSwitch     -- forward (the button on the game's own window, below)
local OpenBook       -- forward (WoW Forever's all-professions book, below)
local ProfessionInfo -- forward (the open profession, below)

local ItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local function T() return C_TradeSkillUI end

-- Gold figures come from the auction prices another addon has read: Auctionator
-- or Mastercraft. Without either, the gold column and lines are left out and
-- the window says why (everything else works the same).
local function HasPrices()
    local a = _G.Auctionator
    return (type(a) == "table" and type(a.API) == "table" and a.API.v1 ~= nil) or type(_G.MastercraftDB) == "table"
end
-- (the module this window is built on, by the name Settings shows for it)
local PLANS_MODULE = (JQ.byKey and JQ.byKey.altRequest and JQ.byKey.altRequest.label) or "Request mats from alts"
local NEEDS_REQUESTS = ("The Professions window needs \"%s\" switched on too: turn it on in Settings (/jq), then open a profession."):format(PLANS_MODULE)
local NO_PRICE_HINT ="No auction price yet: scan the auction house with Auctionator or Mastercraft."

local function Blizzard() return _G.ProfessionsFrame end

-- Someone else's profession (a chat link, a guild member's): the game's window shows those.
local function IsOwnProfession()
    local t = T()
    if not t then return false end
    if t.IsTradeSkillLinked and t.IsTradeSkillLinked() then return false end
    if t.IsTradeSkillGuild and t.IsTradeSkillGuild() then return false end
    if t.IsNPCCrafting and t.IsNPCCrafting() then return false end
    return true
end

-------------------------------------------------------------------------------
--  The game's window: out of sight but open
-------------------------------------------------------------------------------
-- Off the screen, where nothing of it can be seen or clicked.
local function Park(f)
    f:ClearAllPoints()
    f:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", -4000, -4000)
end

local parkHooked = false
local function Tuck(on)
    local f = Blizzard()
    if not f then return end
    if on then
        if not tucked then
            -- where it was, to put it back exactly
            local points = {}
            for i = 1, (f.GetNumPoints and f:GetNumPoints() or 0) do points[i] = { f:GetPoint(i) } end
            tucked = { alpha = f:GetAlpha(), points = points }
        end
        if not parkHooked and hooksecurefunc and UpdateUIPanelPositions then
            parkHooked = true
            -- the game lays its windows out again now and then: keep it parked while tucked
            hooksecurefunc("UpdateUIPanelPositions", function()
                local pf = Blizzard()
                if tucked and pf and pf:IsShown() then Park(pf) end
            end)
        end
        f:SetAlpha(0)
        Park(f)
    elseif tucked then
        local t = tucked
        tucked = nil
        f:ClearAllPoints()
        for _, pt in ipairs(t.points or {}) do
            if pt[1] then f:SetPoint(pt[1], pt[2] or UIParent, pt[3] or pt[1], pt[4] or 0, pt[5] or 0) end
        end
        if #(t.points or {}) == 0 and UpdateUIPanelPositions then pcall(UpdateUIPanelPositions, f) end
        f:SetAlpha(t.alpha or 1)
    end
    -- (an earlier version shrank it instead: undo that if this session still has it)
    if f.GetScale and f:GetScale() < 0.05 then f:SetScale(1) end
end

-------------------------------------------------------------------------------
--  Recipes
-------------------------------------------------------------------------------
local function CanMake(r)
    local n
    for _, g in ipairs(r.reagents) do
        local have = ItemCount and ItemCount(g.id) or 0
        local k = math.floor((have or 0) / math.max(1, g.per))
        if not n or k < n then n = k end
    end
    return n or 0
end

local function ReadRecipes()
    recipes, byID, byOut, byName = {}, {}, {}, {}
    local t = T()
    if not (t and t.GetAllRecipeIDs and t.GetRecipeInfo) then return end
    local cats = {}
    for _, rid in ipairs(t.GetAllRecipeIDs() or {}) do
        local ok, info = pcall(t.GetRecipeInfo, rid)
        if ok and info and info.learned and info.name then
            local r = { id = rid, name = info.name, icon = info.icon, diff = info.relativeDifficulty,
                ups = info.numSkillUps, reagents = {}, per = 1, enchant = info.isEnchantingRecipe and true or nil }
            local ok2, sch = pcall(t.GetRecipeSchematic, rid, false)
            if ok2 and sch then
                r.out = sch.outputItemID
                r.per = (sch.quantityMin and sch.quantityMin > 0) and sch.quantityMin or 1
                r.icon = r.icon or sch.icon
                for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
                    local basic = not (Enum and Enum.CraftingReagentType) or slot.reagentType == Enum.CraftingReagentType.Basic
                    local reagent = slot.reagents and slot.reagents[1]
                    if basic and reagent and reagent.itemID then
                        r.reagents[#r.reagents + 1] = { id = reagent.itemID, per = slot.quantityRequired or 1 }
                    end
                end
            end
            local cat = info.categoryID and cats[info.categoryID]
            if info.categoryID and cat == nil then
                cat = false
                if t.GetCategoryInfo then
                    local ok3, c = pcall(t.GetCategoryInfo, info.categoryID)
                    if ok3 and c and c.name then cat = { name = c.name, order = c.uiOrder or 0 } end
                end
                cats[info.categoryID] = cat
            end
            r.cat = cat and cat.name or "Recipes"
            r.catOrder = cat and cat.order or 0
            recipes[#recipes + 1] = r
            byID[rid] = r
            byName[r.name] = r
            if r.out and not byOut[r.out] then byOut[r.out] = r end
        end
    end
    table.sort(recipes, function(a, b)
        if a.catOrder ~= b.catOrder then return a.catOrder < b.catOrder end
        if a.cat ~= b.cat then return a.cat < b.cat end
        local da, dbb = a.diff or 9, b.diff or 9
        if da ~= dbb then return da < dbb end
        return a.name < b.name
    end)
end

-- What a recipe needs besides its materials (an anvil, a forge, a tool) and
-- you don't have here: { "Anvil", ... }, or nil when nothing is missing. The
-- game says so per recipe; where a client can't, the game's own error from the
-- last Make on it is used instead (kept a little while).
local makeError = {}   -- [recipe id] = { text, at }
local lastMake         -- { id, at }
local function Missing(r)
    local t = T()
    if t and t.GetRecipeRequirements then
        local ok, list = pcall(t.GetRecipeRequirements, r.id)
        if ok and type(list) == "table" then
            local out
            for _, need in ipairs(list) do
                if type(need) == "table" and need.met == false and need.name then
                    out = out or {}
                    out[#out + 1] = need.name
                end
            end
            return out
        end
    end
    local e = makeError[r.id]
    if e and (GetTime() - e.at) < 30 then return { e.text } end
end

local function MissingText(miss)
    return miss and ("Needs " .. table.concat(miss, ", ") .. " nearby") or nil
end

-- The sales advisor's gold a day for what a recipe makes (Sales ledger), kept until the next refresh of prices.
local dayCache = {}
local function PerDay(r)
    if not (r.out and JQ.Market and JQ.Market.On()) then return nil end
    local v = dayCache[r.id]
    if v == nil then
        v = JQ.Market.Score(r.out) or false
        dayCache[r.id] = v
    end
    return v or nil
end

-- The recipe list's gold columns: Per day (the sales advisor on) and Profit (a
-- price addon here). Neither shows with the Gold button off (db.hideGold), or
-- in a window too narrow for them (narrow: a small screen, see Fit).
local narrow = false
local function GoldCols()
    if db.hideGold or narrow then return false, false end
    return (JQ.Market ~= nil and JQ.Market.On()) and true or false, HasPrices() and true or false
end

-- The recipe list is in the game's order, under its headings, until a column
-- heading is clicked: db.sortCol = "name" | "skill" | "profit" | "gpd" | "can",
-- db.sortDesc = high (or Z) first. A third click on the heading clears it.
local function ListItems()
    local needle = win and win.search:Needle() or ""
    local shown = {}
    local nCan, nUps = 0, 0      -- (for the figures across the top: of every recipe, not only those listed)
    for _, r in ipairs(recipes) do
        local can = CanMake(r)
        if can > 0 then nCan = nCan + 1 end
        if r.diff and r.diff < 3 then nUps = nUps + 1 end
        local show = needle == "" or r.name:lower():find(needle, 1, true) ~= nil
        if show and db.canMake and can < 1 then show = false end
        if show and db.skillUps and r.diff == 3 then show = false end
        if show then shown[#shown + 1] = { r = r, can = can } end
    end
    local items = {}
    local col = db.sortCol
    local dayCol, profitCol = GoldCols()
    if col == "gpd" and not dayCol then col = nil end
    if col == "profit" and not profitCol then col = nil end
    if col then
        -- one list by that column; what has nothing in it (no price) goes last
        for _, e in ipairs(shown) do
            if col == "name" then
                e.key = e.r.name:lower()
            elseif col == "skill" then
                e.key = e.r.diff and (3 - e.r.diff) or nil      -- (orange, the best chance, is highest)
            elseif col == "can" then
                e.key = e.can
            elseif col == "gpd" then
                e.key = PerDay(e.r)
            else
                e.key = RecipeProfit(e.r)
            end
        end
        local desc = db.sortDesc
        table.sort(shown, function(a, b)
            local x, y = a.key, b.key
            if (x == nil) ~= (y == nil) then return x ~= nil end
            if x == nil or x == y then return a.r.name < b.r.name end
            if desc then return x > y end
            return x < y
        end)
        items = shown
    else
        local lastCat
        for _, e in ipairs(shown) do
            if e.r.cat ~= lastCat then
                lastCat = e.r.cat
                items[#items + 1] = { head = e.r.cat }
            end
            items[#items + 1] = e
        end
    end
    if #items == 0 then
        -- (said in the middle of the list, as every JaseTools page says what it needs)
        items.empty = (#recipes == 0 and "Reading your recipes...")
            or (needle ~= "" and "No recipe matches your search.")
            or "No recipe passes the lit buttons above (Can make, Skill ups). Switch one off to see more."
    end
    items.canNow, items.ups = nCan, nUps
    return items
end

-- Draw the recipe list again (keep = stay where it is scrolled to) and its headings.
function SetList(keep)
    if not win then return end
    local items = ListItems()
    win.list:SetItems(items, keep)
    if win.listEmpty then
        win.listEmpty:SetText(items.empty or "")
        win.listEmpty:SetShown(items.empty ~= nil)
    end
    if win.LayoutHeads then win.LayoutHeads() end
    if RefreshFigures then JQ.Try("professions window: figures", RefreshFigures, items) end
end

-- A click on a recipe-list heading, as on every JaseTools list: sort by it
-- (first = its first direction, true for high first), again for the other way
-- round, a third time for the game's own order under its group names.
local function SortBy(col, first)
    first = first and true or false
    if db.sortCol ~= col then
        db.sortCol, db.sortDesc = col, first
    elseif (db.sortDesc and true or false) == first then
        db.sortDesc = not first
    else
        db.sortCol, db.sortDesc = nil, nil
    end
    SetList()
end

-- A click on a materials heading: sort the materials by it, again for the
-- other way round, a third time for the recipe's own order.
local function MatSortBy(col, first)
    first = first and true or false
    local s = db.matSort
    if s and s.col == col then
        if s.desc == first then s.desc = not first else db.matSort = nil end
    else
        db.matSort = { col = col, desc = first }
    end
    RefreshDetail()
end

-- The materials in the order asked for. A material made from others keeps
-- those (the indented rows) under it: only the recipe's own materials are sorted.
local function SortMats(rows)
    local s = db.matSort
    if not s or #rows < 2 then return rows end
    local groups = {}
    for _, e in ipairs(rows) do
        if (e.depth or 0) == 0 or #groups == 0 then
            groups[#groups + 1] = { head = e, at = #groups + 1, e }
        else
            table.insert(groups[#groups], e)
        end
    end
    local function key(e)
        if s.col == "name" then return tostring((UI.ItemNameQuality(e.id)) or ""):lower() end
        return e[s.col] or 0
    end
    table.sort(groups, function(a, b)
        local x, y = key(a.head), key(b.head)
        if x == y then return a.at < b.at end
        if s.desc then return x > y end
        return x < y
    end)
    local out = {}
    for _, g in ipairs(groups) do
        for _, e in ipairs(g) do out[#out + 1] = e end
    end
    return out
end

-- A heading button for a list column (text at the left or the right), with a tooltip.
-- It looks and behaves as UI.SortHeading does (the label lit, "v" for its first
-- direction and "^" for the other, before a right-aligned label and after a
-- left-aligned one); it is its own button for the tooltip that says what the column is.
local function HeadButton(parent, label, justify, tipTitle, tipText, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(18)
    UI.Hover(b)
    b.text = UI.Text(b, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], justify)
    b.text:SetAllPoints()
    b.label = label:upper()   -- (column headings are capitals, as UI.SortHeading's are)
    b.text:SetText(b.label)
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(tipTitle, UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine(tipText, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:AddLine("Click to sort by it, again to reverse, a third time for the usual order.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", UI.HideTip)
    -- on = this is the column sorted by; desc = high (or Z) first
    local right = justify == "RIGHT"
    function b:Mark(on, desc)
        if on then
            -- (numbers start high first, names A first: the other way is "reversed")
            local arrow = ((desc and true or false) == right) and "v" or "^"
            self.text:SetText(right and (arrow .. " " .. self.label) or (self.label .. " " .. arrow))
            self.text:SetTextColor(UI.Accent())
        else
            self.text:SetText(self.label)
            self.text:SetTextColor(UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
        end
    end
    return b
end

-- A line that can be cut short (a long recipe name): the whole of it in a
-- tooltip while the mouse is on it. Clicks pass through.
local function CutTip(fs, parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetAllPoints(fs)
    f:EnableMouse(true)
    if f.SetMouseClickEnabled then f:SetMouseClickEnabled(false) end
    f:SetScript("OnEnter", function(self)
        if not (fs.IsTruncated and fs:IsTruncated()) then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(fs:GetText() or "", UI.INK[1], UI.INK[2], UI.INK[3], 1, true)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", UI.HideTip)
    return f
end

-- A small menu or box that opens over the window's own contents: it needs a
-- ground of its own, or what is under it would show through.
local function Popup(parent)
    local f = CreateFrame("Frame", nil, parent)
    UI.Surface(f, 1)
    return f
end

-- An edit box is an underline, not a box.
local function Underline(box)
    UI.Rule(box, "BOTTOM"):SetColorTexture(UI.RGB(UI.MUTED, 0.7))
end

-- The picked row is an inverted block (amber, its text in the window colour).
-- Colour codes inside the text would stay as they are on the amber, so the
-- picked row's text goes in without them.
local function Plain(text)
    return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function SetPicked(fs, on, text, r, g, b)
    fs:SetText(on and Plain(text) or text)
    UI.InvertText(fs, on, r, g, b)
end

-------------------------------------------------------------------------------
--  The picked recipe
-------------------------------------------------------------------------------
local function Crafts()
    local n = win and tonumber(win.count:GetText()) or 1
    if not n or n < 1 then n = 1 end
    return math.floor(n)
end

-- The Crafts box changed. A number you typed is remembered for that recipe
-- (db.crafts[recipe id]) and is back in the box the next time you pick it.
local function CountChanged(_, userInput)
    if userInput and selected and db then
        local n = Crafts()
        db.crafts = db.crafts or {}
        db.crafts[selected] = n > 1 and n or nil
    end
    if win and win.detail and win.detail.make then RefreshDetail() end
end

-- How many of an item you hold (bags, bank, mail) and how many your other
-- characters do, as Alt tracking last saw them (nil for the alts: none known).
local function OwnCounts(id)
    local R, A = JQ.Requests, JQ.Alts
    if not (id and R and R.Holdings and A and A.RealmTable) then return nil end
    local me = A.MyName()
    local mine = 0
    local bags, bank, mail = R.Holdings(me)
    mine = ((bags and bags[id]) or 0) + ((bank and bank[id]) or 0) + ((mail and mail[id]) or 0)
    local alts, any = 0, false
    for name, data in pairs(A.RealmTable() or {}) do
        if name ~= me and type(data) == "table" then
            any = true
            alts = alts + (A.Count(data, id))
        end
    end
    return mine, any and alts or nil
end

local function ReagentList(r)
    local list = {}
    for _, g in ipairs(r.reagents) do list[#list + 1] = { id = g.id, per = g.per } end
    return list
end

-------------------------------------------------------------------------------
--  Gold: what the materials cost on the auction house (the last Mastercraft
--  or Auctionator scan). A material you can make yourself is priced both
--  ways - bought, or made from its own materials (up to three levels down) -
--  and the cheaper one counts. Vendor goods have no auction price: they are
--  left out and said so.
-------------------------------------------------------------------------------
-- cost (copper, nil when nothing has a price), "buy" | "make" | "vendor", buy cost, make cost
local function BestCost(id, qty, depth, seen)
    local R = JQ.Requests
    if qty <= 0 then return 0, "buy" end
    if R.IsVendor(id) then return 0, "vendor" end
    local buy = JQ.CostToBuy and JQ.CostToBuy(id, qty) or nil
    local make
    if depth < 3 and not seen[id] then
        local rec, can = R.MakeRecipe(id, JQ.Alts.MyName())
        if rec and can and rec.r then
            seen[id] = true
            local crafts = math.ceil(qty / math.max(1, rec.n or 1))
            local total, priced = 0, true
            for rid, q in pairs(rec.r) do
                local c = BestCost(rid, q * crafts, depth + 1, seen)
                if not c then priced = false; break end
                total = total + c
            end
            seen[id] = nil
            if priced then make = total end
        end
    end
    if buy and make then
        if make < buy then return make, "make", buy, make end
        return buy, "buy", buy, make
    end
    if buy then return buy, "buy", buy, nil end
    if make then return make, "make", nil, make end
    return nil
end

-- Money as text ("12g 05s 00c"): JaseTools' one way of writing it (UI.Money).
local function Gold(copper)
    copper = math.floor(copper + 0.5)
    if UI.Money then
        local ok, s = pcall(UI.Money, copper)
        if ok and type(s) == "string" then return s end
    end
    local R = JQ.Requests
    return R and R.Money and R.Money(copper) or tostring(copper)
end

-- The same for a narrow list column: no copper from a gold up, no silver from a hundred gold.
local function GoldShort(copper)
    copper = math.floor(copper + 0.5)
    if copper >= 1000000 then
        copper = math.floor(copper / 10000 + 0.5) * 10000
    elseif copper >= 10000 then
        copper = math.floor(copper / 100 + 0.5) * 100
    end
    return Gold(copper)
end

-- What one craft of a recipe costs in materials (each bought or made,
-- whichever is cheaper): cost or nil when nothing is priced, and how many
-- materials had no price. Kept until the next refresh.
local costCache = {}

-- "My stock" (db.ownStock): materials you already have - this character's and
-- your alts' bags, bank and mail - count as free, so a craft only costs what
-- would still be bought. Short(id, qty) = how many of qty that doesn't cover.
local ownStock
local function Short(id, qty)
    if not db.ownStock then return qty end
    if not ownStock then
        ownStock = {}
        local R = JQ.Requests
        if R and R.Holdings and JQ.Alts then
            local me = JQ.Alts.MyName()
            local realm = JQ.Alts.RealmTable() or {}
            local faction = realm[me] and realm[me].faction
            local function add(...)
                for _, t in ipairs({ ... }) do
                    for iid, n in pairs(t or {}) do ownStock[iid] = (ownStock[iid] or 0) + n end
                end
            end
            add(R.Holdings(me))
            -- alts that can mail it over (same faction), as last recorded
            for name, data in pairs(realm) do
                if name ~= me and (not faction or not data.faction or data.faction == faction) then
                    add(data.bags, data.bank, data.mail)
                end
            end
        end
    end
    return math.max(0, qty - (ownStock[id] or 0))
end

local function RecipeCost(r)
    local c = costCache[r.id]
    if c then return c.cost, c.unpriced end
    local total, unpriced, priced = 0, 0, 0
    for _, g in ipairs(r.reagents) do
        local cost, how = BestCost(g.id, Short(g.id, g.per), 0, {})
        if how == "vendor" then
            -- no auction price counted
        elseif cost then
            total, priced = total + cost, priced + 1
        else
            unpriced = unpriced + 1
        end
    end
    c = { cost = priced > 0 and total or nil, unpriced = unpriced }
    costCache[r.id] = c
    return c.cost, c.unpriced
end

-- The profit of one craft: what it makes sells for, less its materials. nil
-- when either side has no price.
function RecipeProfit(r)
    local cost, unpriced = RecipeCost(r)
    if not cost or (unpriced or 0) > 0 or not r.out then return nil end
    local worth = JQ.CostToBuy and JQ.CostToBuy(r.out, r.per)
    if not worth then return nil end
    return worth - cost
end

-- The gold lines under a recipe: everything for N crafts, what's still to
-- buy after your own stock and your alts, and what the result is worth.
local function CostLines(r, n, rows)
    if not HasPrices() then
        -- (two short lines: one line here can't wrap)
        return { "|cff" .. UI.MUTED_HEX .. "Gold costs aren't shown: they need auction prices,|r",
            "|cff" .. UI.MUTED_HEX .. "read by the Auctionator or Mastercraft addon.|r" }
    end
    local lines = {}
    local all, unpriced, vendor, made = 0, 0, false, 0
    for _, g in ipairs(r.reagents) do
        local c, how = BestCost(g.id, g.per * n, 0, {})
        if how == "vendor" then vendor = true
        elseif c then
            all = all + c
            if how == "make" then made = made + 1 end
        else unpriced = unpriced + 1 end
    end
    local note = {}
    if made > 0 then note[#note + 1] = ("making %d of them yourself"):format(made) end
    if unpriced > 0 then note[#note + 1] = ("%d with no price yet"):format(unpriced) end
    if vendor then note[#note + 1] = "vendor goods not counted" end
    local noteText = #note > 0 and ("  |cff" .. UI.MUTED_HEX .. "(" .. table.concat(note, ", ") .. ")|r") or ""
    if all > 0 or unpriced == 0 then
        lines[#lines + 1] = ("Materials for %d: |cff" .. UI.INK_HEX .. "%s|r%s%s"):format(n, Gold(all),
            n > 1 and ("  |cff" .. UI.MUTED_HEX .. "" .. Gold(all / n) .. " each|r") or "", noteText)
    else
        lines[#lines + 1] = "No price yet: scan with Auctionator or Mastercraft." .. noteText
    end
    -- what your stock and your alts don't cover
    local toBuy, missing = 0, 0
    for _, e in ipairs(rows) do
        if e.kind == "missing" and (e.buyQty or 0) > 0 then
            missing = missing + 1
            local c = JQ.CostToBuy and JQ.CostToBuy(e.id, e.buyQty)
            if c then toBuy = toBuy + c end
        end
    end
    if missing > 0 then
        -- (the figure first: the end of a line is the part a narrow window cuts off)
        lines[#lines + 1] = ("Still to buy: |cff" .. UI.INK_HEX .. "%s|r  |cff" .. UI.MUTED_HEX .. "(what you and your alts don't have)|r"):format(Gold(toBuy))
    elseif #rows > 0 then
        lines[#lines + 1] = "|cff" .. UI.GOOD .. "Nothing to buy: you and your alts have it all.|r"
    end
    -- what it makes
    local worth = r.out and JQ.CostToBuy and JQ.CostToBuy(r.out, r.per * n)
    if worth and all > 0 and unpriced == 0 then
        local spend, note2 = all, ""
        if db.ownStock then
            -- only what this character's own stock doesn't cover is paid for
            spend = 0
            for _, g in ipairs(r.reagents) do
                local c, how = BestCost(g.id, Short(g.id, g.per * n), 0, {})
                if how ~= "vendor" and c then spend = spend + c end
            end
            note2 = "  |cff" .. UI.MUTED_HEX .. "(your and your alts' stock counted as free)|r"
        end
        local diff = worth - spend
        lines[#lines + 1] = ("Sells for about |cff" .. UI.INK_HEX .. "%s|r: |cff%s%s %s|r%s"):format(Gold(worth),
            diff >= 0 and UI.GOOD or UI.BAD, diff >= 0 and "profit" or "loss", Gold(math.abs(diff)), note2)
    end
    return lines
end

-- A material row's tooltip: the item, then buying against making it.
local function RowEnter(self)
    if not self.itemID then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(self.itemID)
    local qty = self.need or 0
    if qty > 0 and JQ.Requests then
        local _, how, buy, make = BestCost(self.itemID, qty, 0, {})
        if not HasPrices() and how ~= "vendor" then
            GameTooltip:AddLine("Gold costs need the Auctionator or Mastercraft addon.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        elseif how == "vendor" then
            GameTooltip:AddLine("Sold by vendors: no auction price counted.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        else
            if buy then GameTooltip:AddDoubleLine(("Buy %d"):format(qty), Gold(buy), UI.INK[1], UI.INK[2], UI.INK[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
            if make then
                GameTooltip:AddDoubleLine(("Make %d yourself"):format(qty), Gold(make), UI.INK[1], UI.INK[2], UI.INK[3], UI.INK[1], UI.INK[2], UI.INK[3])
                local rec = JQ.Requests.MakeRecipe(self.itemID, JQ.Alts.MyName())
                local crafts = rec and math.ceil(qty / math.max(1, rec.n or 1)) or 0
                for rid, q in pairs(rec and rec.r or {}) do
                    local c = BestCost(rid, q * crafts, 1, { [self.itemID] = true })
                    GameTooltip:AddDoubleLine("   " .. (q * crafts) .. " " .. (UI.ItemNameQuality(rid)),
                        c and Gold(c) or "no price", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
                end
            end
            if buy and make then
                GameTooltip:AddLine(make < buy and "Cheaper to make." or "Cheaper to buy.", UI.RGB(UI.GOOD_RGB))
            elseif not buy and not make then
                GameTooltip:AddLine(NO_PRICE_HINT, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
            end
        end
        if self.sub then
            local crafts = math.max(1, math.ceil((self.makeQty or 1) / math.max(1, self.sub.per or 1)))
            GameTooltip:AddLine(("Click: make %d here (%d craft%s)."):format(crafts * math.max(1, self.sub.per or 1), crafts, crafts == 1 and "" or "s"), UI.ACCENT[1], UI.ACCENT[2], UI.ACCENT[3], true)
        end
        -- can be made: plans may make it, or always buy it (right-click)
        local R = JQ.Requests
        if R.MakeRecipe(self.itemID, JQ.Alts.MyName()) and R.BuyOnly then
            if not JQ.IsEnabled("planSubMats") then
                GameTooltip:AddLine("Plans buy it: Plans make sub-materials is switched off.", UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3], true)
            elseif R.BuyOnly(self.itemID) then
                GameTooltip:AddLine("Plans always buy it. Right-click: let plans make it again.", UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3], true)
            else
                GameTooltip:AddLine("Right-click: plans always buy it, never make it.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
            end
        end
    end
    GameTooltip:Show()
end

-- Right-click on a material: always buy it rather than make it in plans (or undo that).
local function RowRightClick(self)
    local R = JQ.Requests
    if not (self.itemID and R and R.ToggleBuyOnly and R.MakeRecipe(self.itemID, JQ.Alts.MyName())) then return end
    R.ToggleBuyOnly(self.itemID)
    RefreshDetail()
    if db.tab == "guide" then RefreshGuide() end
    if GameTooltip:IsOwned(self) then RowEnter(self) end
end

-- where a material comes from, as a small icon and a word
local ICON = {
    bags = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12:12|t",
    bank = "|TInterface\\Minimap\\Tracking\\Banker:12:12|t",
    alts = "|TInterface\\Minimap\\Tracking\\Mailbox:12:12|t",
    make = "|TInterface\\Icons\\Trade_BlackSmithing:12:12:0:0:64:64:5:59:5:59|t",
    buy = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12|t",
    vendor = "|TInterface\\GossipFrame\\VendorGossipIcon:12:12|t",
}
local KIND_TEXT = {
    ok = ICON.bags .. " |cff" .. UI.GOOD .. "in bags|r", alts = ICON.alts .. " |cff" .. UI.WARN .. "from alts|r",
    vendor = ICON.vendor .. " |cff" .. UI.MUTED_HEX .. "vendor|r", missing = ICON.buy .. " |cff" .. UI.BAD .. "buy|r",
}

-------------------------------------------------------------------------------
--  Enchants: the item it goes on, picked in this window. The game lists the
--  items an enchant fits (what you wear and what's in your bags); the one you
--  pick shows under the materials and Make puts the enchant straight on it,
--  as the game's own window does with its Optional Target. With none picked,
--  Make gives the game's enchant cursor, as before. An enchant is a cast,
--  not a craft: the crafting progress bar shows it all the same (it watches
--  CraftEnchant too). The pick is kept while
--  the window is open, for as long as it fits the recipe shown (the same robe
--  for every chest enchant while levelling). Items in your bags are listed
--  first: on those the game casts the whole count without asking, while a worn
--  item gets one cast a click and a "replace?" question each time.
-------------------------------------------------------------------------------
local enchantTarget   -- item GUID
local targetMenu
local enchantRun      -- GetTime() of the last enchant this window put on the picked item (or its last cast done)

-- "Do you want to replace <enchant> with <enchant>?": the game asks before
-- every enchant over an old one - every cast while levelling on one robe.
-- An addon can't answer it (ReplaceTradeskillEnchant is the game's alone:
-- pressing its Yes from here is a blocked action), and each cast needs its
-- own click anyway. So for an enchant started from this window on its picked
-- item, the question is moved so its Yes is under the mouse: the click that
-- asked for the enchant and the click that says yes are in the same place -
-- click, click. Where the game puts the question next time is its own again.
local function YesUnderMouse(which)
    local dlg = StaticPopup_FindVisible and StaticPopup_FindVisible(which)
    if not dlg then return false end
    local yes = (dlg.GetButton1 and dlg:GetButton1()) or dlg.button1
        or (dlg.ButtonContainer and dlg.ButtonContainer.Button1)
        or (dlg.GetName and dlg:GetName() and _G[dlg:GetName() .. "Button1"])
    if not (yes and yes.GetCenter and GetCursorPosition) then return false end
    local scale = dlg:GetEffectiveScale()
    local bx, by = yes:GetCenter()
    local dx, dy = dlg:GetCenter()
    if not (bx and dx and scale and scale > 0) then return false end
    local k = (yes:GetEffectiveScale() or scale) / scale
    local cx, cy = GetCursorPosition()
    dlg:ClearAllPoints()
    dlg:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx / scale + (dx - bx * k), cy / scale + (dy - by * k))
    return true
end

local function ConfirmReplace(event)
    local ours = enchantRun and GetTime() - enchantRun < 20 and win and win:IsShown()
    Dbg("%s: ours=%s", tostring(event), tostring(ours and true or false))
    if not ours then return end
    -- (the question arrives while CraftEnchant is still running: its box is up a frame later)
    C_Timer.After(0, function()
        JQ.Try("professions window: replace enchant", function()
            local moved = YesUnderMouse(event) or YesUnderMouse("REPLACE_TRADESKILL_ENCHANT") or YesUnderMouse("REPLACE_ENCHANT")
            Dbg("  its Yes put under the mouse: %s", tostring(moved))
        end)
    end)
end

local function GuidLocation(guid)
    if C_Item and C_Item.GetItemLocation then
        local ok, loc = pcall(C_Item.GetItemLocation, guid)
        if ok and loc then return loc end
    end
    if Item and Item.CreateFromItemGUID then
        local ok, it = pcall(Item.CreateFromItemGUID, Item, guid)
        if ok and it and it.GetItemLocation then
            local ok2, loc = pcall(it.GetItemLocation, it)
            if ok2 and loc then return loc end
        end
    end
end

-- The items an enchant can go on: { {guid, loc, link, name, icon, worn}, ... }, carried ones first
-- (on an item in your bags the game casts the whole count in a row without asking; on one you
-- wear it asks "replace?" before every cast and stops after each).
-- nil when the recipe isn't an enchant (or this client can't say what it fits).
local function EnchantTargets(r)
    local t = T()
    if not (r and t and t.GetEnchantItems and t.CraftEnchant) then return nil end
    if not (r.enchant or not r.out) then return nil end
    local ok, guids = pcall(t.GetEnchantItems, r.id)
    if not ok or type(guids) ~= "table" then return r.enchant and {} or nil end
    local list = {}
    local ci = C_Item or {}
    for _, guid in ipairs(guids) do
        local loc = GuidLocation(guid)
        if loc then
            local e = { guid = guid, loc = loc }
            local ok2, v
            if ci.GetItemLinkByGUID then ok2, v = pcall(ci.GetItemLinkByGUID, guid); e.link = ok2 and v or nil end
            if ci.GetItemIconByGUID then ok2, v = pcall(ci.GetItemIconByGUID, guid); e.icon = ok2 and v or nil end
            if not e.link and ci.GetItemLink then ok2, v = pcall(ci.GetItemLink, loc); e.link = ok2 and v or nil end
            if not e.icon and ci.GetItemIcon then ok2, v = pcall(ci.GetItemIcon, loc); e.icon = ok2 and v or nil end
            if loc.IsEquipmentSlot then ok2, v = pcall(loc.IsEquipmentSlot, loc); e.worn = ok2 and v and true or false end
            e.name = type(e.link) == "string" and e.link:match("%[(.-)%]") or "Item"
            list[#list + 1] = e
        end
    end
    if #list == 0 and not r.enchant then return nil end
    table.sort(list, function(a, b)
        if a.worn ~= b.worn then return b.worn end
        if a.name ~= b.name then return a.name < b.name end
        return a.guid < b.guid
    end)
    return list
end

-- The item picked, when it is one of these.
local function PickedTarget(targets)
    if not (targets and enchantTarget) then return nil end
    for _, e in ipairs(targets) do
        if e.guid == enchantTarget then return e end
    end
end

local function TargetTip(owner, e)
    if not e then return false end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    local ok = GameTooltip.SetItemByGUID and pcall(GameTooltip.SetItemByGUID, GameTooltip, e.guid)
    if not ok and e.link then pcall(GameTooltip.SetHyperlink, GameTooltip, e.link) end
    return true
end

local TARGET_MAX = 14   -- rows in the menu

local function ShowTargetMenu(anchor)
    local targets = anchor.targets or {}
    if #targets == 0 then
        JQ.Print("Nothing you wear or carry takes this enchant.")
        return
    end
    if targetMenu and targetMenu:IsShown() then targetMenu:Hide() return end
    if not targetMenu then
        targetMenu = Popup(win)
        targetMenu:SetFrameStrata("DIALOG")
        targetMenu:EnableMouse(true)
        targetMenu.buttons = {}
        targetMenu.head = UI.Text(targetMenu, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
        targetMenu.head:SetPoint("TOPLEFT", 8, -6)
        targetMenu.more = UI.Text(targetMenu, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
        targetMenu.more:SetPoint("BOTTOMLEFT", 8, 6)
    end
    targetMenu.head:SetText("Enchant which item?  (worn ones ask before every cast)")
    for _, b in ipairs(targetMenu.buttons) do b:Hide() end
    local n = math.min(#targets, TARGET_MAX)
    for i = 1, n do
        local e = targets[i]
        local b = targetMenu.buttons[i]
        if not b then
            b = UI.Button(targetMenu, "", 268, 20)
            b.text:SetJustifyH("LEFT")
            b:SetPoint("TOPLEFT", 6, -20 - (i - 1) * 22)
            b:SetScript("OnClick", function(self)
                targetMenu:Hide()
                enchantTarget = self.entry and self.entry.guid or nil
                JQ.Try("professions window: enchant target", RefreshDetail)
            end)
            b:SetScript("OnEnter", function(self) if TargetTip(self, self.entry) then GameTooltip:Show() end end)
            b:SetScript("OnLeave", UI.HideTip)
            targetMenu.buttons[i] = b
        end
        b.entry = e
        b:SetOn(e.guid == enchantTarget)
        b.text:SetText((e.worn and "|cff" .. UI.WARN .. "worn|r  " or "") .. (e.link or e.name))
        b:Show()
    end
    local extra = #targets - n
    targetMenu.more:SetText(extra > 0 and ("and %d more: take what you don't mean out of your bags"):format(extra) or "")
    targetMenu:SetSize(280, 26 + n * 22 + (extra > 0 and 16 or 0))
    targetMenu:ClearAllPoints()
    targetMenu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    targetMenu:Show()
    -- gone after a while, when the mouse has left it
    targetMenu.at = GetTime()
    targetMenu:SetScript("OnUpdate", function(self)
        if GetTime() - self.at > 1 and not self:IsMouseOver() and not anchor:IsMouseOver() then self:Hide() end
    end)
end

-- The target row under the materials (shown = how many material rows are above it).
local function RefreshTarget(r, shown)
    local row = win.detail.target
    local targets = EnchantTargets(r)
    row.targets, row.pick = targets, nil
    if not targets then
        row:Hide()
        if targetMenu then targetMenu:Hide() end
        return
    end
    local e = PickedTarget(targets)
    row.pick = e
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 12, -118 - shown * 36 - 8)
    row:SetPoint("RIGHT", -12, 0)
    local tag = ("|cff%sENCHANT ON|r   "):format(UI.AccentHex())
    if e then
        row.icon:SetTexture(e.icon or 134400)
        row.name:SetText(e.link or e.name)
        row.info:SetText(tag .. (e.worn and "|cff" .. UI.WARN .. "worn: the game asks before every cast|r" or "click to change"))
    elseif #targets > 0 then
        row.icon:SetTexture(134400)
        row.name:SetText("Pick the item to enchant")
        row.info:SetText(tag .. ("%d item%s it fits: click to pick"):format(#targets, #targets == 1 and "" or "s"))
    else
        row.icon:SetTexture(134400)
        row.name:SetText("|cff" .. UI.MUTED_HEX .. "No item for it here|r")
        row.info:SetText(tag .. "nothing you wear or carry takes this enchant")
    end
    row:Show()
end

function RefreshDetail()
    local d = win.detail
    local r = selected and byID[selected]
    if not r then
        d.icon:Hide()
        d.name:SetText("Pick a recipe")
        d.sub:SetText("")
        d.summary:SetText("")
        d.req:SetText("")
        for _, g in ipairs(d.gold) do g:SetText("") end
        if d.goldHead then d.goldHead:Hide(); d.goldRule:Hide() end
        for _, row in ipairs(d.rows) do row:Hide() end
        d.target.pick = nil
        d.target:Hide()
        if targetMenu then targetMenu:Hide() end
        d.make:SetEnabledLook(false); d.makeAll:SetEnabledLook(false); d.plan:SetEnabledLook(false)
        d.missing, d.short = nil, nil
        return
    end
    local R = JQ.Requests
    local n = Crafts()
    local can = CanMake(r)
    d.icon.itemID = r.out
    d.icon.tex:SetTexture(r.icon or (r.out and UI.ItemIcon(r.out)) or 134400)
    d.icon:Show()
    d.name:SetText(r.name)
    d.name:SetTextColor(UI.RGB(UI.INK))
    local dc = DIFF[r.diff or -1]
    -- (one line that can't wrap: kept short so all of it shows)
    d.sub:SetText(("Makes |cff" .. UI.INK_HEX .. "%d|r  •  can make |cff%s%d|r now%s"):format(r.per, can > 0 and UI.GOOD or UI.BAD, can,
        (dc and SKILL_WORD[r.diff]) and ("  •  skill-up: |cff%02x%02x%02x%s|r"):format(dc[1] * 255, dc[2] * 255, dc[3] * 255, SKILL_WORD[r.diff]) or ""))
    local miss = Missing(r)
    win.missKey = table.concat(miss or {}, ",")   -- (the tick redraws when this changes)
    -- the line under it: how many of it your plan still has to make, and what's missing here besides materials
    local left = R and R.GoalLeft and r.out and R.GoalLeft(r.out)
    local planNote = (left and left > 0) and ("|cff%sIn your plan: make %d|r"):format(UI.AccentHex(), left) or nil
    local under
    if miss and planNote then
        under = planNote .. "  •  |cff" .. UI.BAD .. MissingText(miss) .. "|r"
    elseif miss then
        under = ("|cff" .. UI.BAD .. "%s: you can't make it here.|r"):format(MissingText(miss))
    else
        under = planNote or ""
    end
    -- how many of what it makes you already have, and your alts (Alt tracking)
    if r.out then
        local ok, mine, alts = pcall(OwnCounts, r.out)
        if ok and mine and mine + (alts or 0) > 0 then
            local own = ("|cff" .. UI.MUTED_HEX .. "You have %d%s|r"):format(mine, alts and (", alts have %d"):format(alts) or "")
            under = under ~= "" and (under .. "  •  " .. own) or own
        end
    end
    d.req:SetText(under)

    local rows, request, tot = {}, {}, { request = 0, vendor = 0, still = 0 }
    if R and #r.reagents > 0 then rows, request, tot = R.Breakdown(ReagentList(r), n) end
    rows = SortMats(rows)
    if d.MarkHeads then d.MarkHeads() end
    local priced = HasPrices()
    -- only the rows there is room for (the gold lines and the summary sit under them)
    local fit = #d.rows
    local midH = d.mid and d.mid:GetHeight() or 0
    -- (d.roomy: the Gold heading has a line of its own above the gold lines)
    if midH > 0 then fit = math.max(1, math.min(fit, math.floor((midH - 118 - (d.roomy and 122 or 96)) / 36))) end
    if (r.enchant or not r.out) and fit > 1 then fit = fit - 1 end   -- (the Enchant on row goes under them)
    local bags = R and R.Holdings(JQ.Alts.MyName()) or {}
    for i, row in ipairs(d.rows) do
        local e = i <= fit and rows[i] or nil
        if e then
            local name, q = UI.ItemNameQuality(e.id)
            row.itemID = e.id
            row.icon:ClearAllPoints()
            row.icon:SetPoint("TOPLEFT", e.depth * 18, -5)
            row.icon:SetTexture(UI.ItemIcon(e.id))
            row.name:SetText(name)
            row.name:SetTextColor(UI.QualityColor(q))
            local inBags = bags[e.id] or 0
            local tag = KIND_TEXT[e.kind] or ""
            if e.kind == "make" then
                tag = ICON.make .. (" |cff" .. UI.WARN .. "make %d|r"):format(e.makeQty or 0)
            elseif e.kind == "ok" and inBags < e.need then
                tag = ICON.bank .. " |cff" .. UI.WARN .. "your bank / mail|r"
            elseif e.help then
                tag = ICON.alts .. (" |cff" .. UI.WARN .. "%s makes it|r"):format(JQ.Alts.Display(e.help))
            end
            row.need = e.need
            -- made in this window: a click makes what's short in your bags (or one craft)
            row.sub = byOut[e.id]
            row.makeQty = ((e.makeQty or 0) > 0 and e.makeQty)
                or (e.need > inBags and (e.need - inBags))
                or (row.sub and row.sub.per) or 1
            if row.sub and e.kind ~= "make" then tag = tag .. (tag ~= "" and "  " or "") .. ICON.make end
            local cost, how = BestCost(e.id, e.need, 0, {})
            local price = (how == "vendor" and "|cff" .. UI.MUTED_HEX .. "vendor|r")
                or (cost and ((how == "make" and "|cff" .. UI.WARN .. "cheaper made:|r " or "") .. Gold(cost)))
                or (priced and "|cff" .. UI.MUTED_HEX .. "no price|r") or ""
            -- second line: where it comes from, and what the lot costs
            row.info:SetText((tag ~= "" and (tag .. "   ") or "") .. price)
            -- need, have, alts: a cell each, under its heading
            row.cells[1]:SetText(e.need)
            row.cells[2]:SetText(("|cff%s%d|r"):format(e.have >= e.need and UI.GOOD or UI.BAD, e.have))
            row.cells[3]:SetText(e.alts)
            row:Show()
        else
            row:Hide()
        end
    end
    JQ.Try("professions window: enchant target", RefreshTarget, r, math.min(#rows, fit))
    local parts = {}
    local toFetch = 0
    for _, e in ipairs(rows) do
        if e.kind == "ok" and (bags[e.id] or 0) < e.need then toFetch = toFetch + 1 end
    end
    if toFetch > 0 then parts[#parts + 1] = ("%d material(s) are in your own bank or mail."):format(toFetch) end
    if tot.request - tot.still > 0 then parts[#parts + 1] = ("%d to ask your alts for."):format(tot.request - tot.still) end
    if tot.still > 0 then parts[#parts + 1] = ("|cff" .. UI.BAD .. "%d on no alt: to buy.|r"):format(tot.still) end
    if tot.vendor > 0 then parts[#parts + 1] = ("|cff" .. UI.MUTED_HEX .. "%d from a vendor.|r"):format(tot.vendor) end
    if #parts == 0 and #rows > 0 then
        parts[1] = can >= n and (miss and "Every material is in your bags." or "|cff" .. UI.GOOD .. "Everything is in your bags.|r") or ""
    end
    -- (first: the summary is two lines at most, and this one must not be the part cut off)
    if #rows > fit then table.insert(parts, 1, ("|cff" .. UI.WARN .. "%d more material rows: make the window taller.|r"):format(#rows - fit)) end
    d.summary:SetText(table.concat(parts, "  "))
    -- gold: one line each (a wrapped text misplaces the coin icons)
    local gold = (R and #r.reagents > 0) and CostLines(r, n, rows) or {}
    for i, g in ipairs(d.gold) do g:SetText(gold[i] or "") end
    if d.goldHead then
        local on = (d.roomy and gold[1] ~= nil) and true or false
        d.goldHead:SetShown(on)
        d.goldRule:SetShown(on)
    end

    d.make.text:SetText(((d.target.pick and "Enchant %d" or "Make %d")):format(math.min(n, math.max(can, 1))))
    d.make:SetEnabledLook(can > 0 and not miss)
    -- (d.tight: a narrow middle column, on a small screen: shorter words)
    d.makeAll.text:SetText(can > 0 and ((d.tight and "All (%d)" or "Make all (%d)")):format(can) or "Make all")
    d.makeAll:SetEnabledLook(can > 0 and not miss)
    d.missing = miss
    d.short = can < 1      -- (for the greyed Make buttons' tooltip)
    d.plan:SetEnabledLook(#r.reagents > 0 and R ~= nil)
    if d.subBtn then
        local on = JQ.IsEnabled("planSubMats")
        d.subBtn.text:SetText((d.tight and "Sub-mats: " or "Sub-materials: ") .. (on and "make" or "buy"))
        d.subBtn:SetOn(not on)
    end
end

-------------------------------------------------------------------------------
--  Crafting. The game's own Create button is used wherever it can be: the
--  recipe is picked in the game's (hidden) window as you pick it here, the
--  count is put in its box, and its Create button is pressed - exactly what a
--  click on it would do. Only if that's not possible is the craft asked for
--  directly. Either way, if no craft has started a moment later, chat says so.
-------------------------------------------------------------------------------
local craftWatch   -- { name, at } while waiting for the craft's cast to begin

-- The recipe the game's own window shows.
local function GameFormRecipe()
    local f = Blizzard()
    local form = f and f.CraftingPage and f.CraftingPage.SchematicForm
    if not (form and form.GetRecipeInfo) then return nil end
    local ok, info = pcall(form.GetRecipeInfo, form)
    return ok and info and info.recipeID or nil
end

-- Pick a recipe in the game's window too, so its Create button makes this one.
local function PickInGame(rid)
    local t = T()
    if rid and t and t.OpenRecipe and GameFormRecipe() ~= rid and not InCombatLockdown() then
        pcall(t.OpenRecipe, rid)
    end
end

-- Make n of a recipe (a click must have led here). Returns true when a craft was asked for.
local function CraftNow(rid, n, name, quiet)
    n = math.max(1, math.floor(n or 1))
    local f = Blizzard()
    local page = f and f.CraftingPage
    local asked = false
    if page and GameFormRecipe() == rid then
        local box = page.CreateMultipleInputBox
        if box and box.SetValue then pcall(box.SetValue, box, n) end
        local btn = (n > 1 and page.CreateAllButton and box == nil) and page.CreateAllButton or page.CreateButton
        if btn and btn.IsEnabled and btn:IsEnabled() and btn.Click then
            btn:Click()
            asked = true
        end
    end
    if not asked then
        local t = T()
        if t and t.CraftRecipe then
            t.CraftRecipe(rid, n)
            asked = true
        end
    end
    if asked and not quiet then
        local at = GetTime()
        craftWatch = { name = name or "it", at = at }
        C_Timer.After(1.5, function()
            if craftWatch and craftWatch.at == at then
                craftWatch = nil
                JQ.Print(("The game didn't start making %s: press Make again, or press Classic view and use the game's own Create button."):format(name or "it"))
            end
        end)
    end
    return asked
end

-- crafts: put that count in the Crafts box. Without it, a recipe your plan
-- is for gets the crafts the plan still has to make.
local function Select(id, crafts)
    selected = id
    JQ.Try("professions window: pick in the game's window", PickInGame, id)
    if not crafts then
        local r = byID[id]
        local left = r and r.out and JQ.Requests and JQ.Requests.GoalLeft and JQ.Requests.GoalLeft(r.out)
        if left and left > 0 then crafts = math.ceil(left / math.max(1, r.per or 1)) end
        -- (else the number you last typed for this recipe, or one)
        if not crafts then crafts = (type(db.crafts) == "table" and tonumber(db.crafts[id])) or 1 end
    end
    if crafts and win then win.count:SetText(tostring(math.max(1, math.floor(crafts)))) end
    if win and win:IsShown() then
        win.list:Render()
        RefreshDetail()
    end
end

-- A row of the guide's order of work: pick its recipe in the middle with the
-- crafts the guide asks for, ready for Make or Plan mats.
local function PickFromGuide(e)
    if not e then return end
    local r = e.recipe
    if not r then
        JQ.Print(("%s is made in another profession: its Make button opens that one."):format((UI.ItemNameQuality(e.id))))
        return
    end
    local crafts = e.main and e.need or math.ceil(((e.make or 0) > 0 and e.make or e.need) / math.max(1, r.per or 1))
    Select(r.id, crafts)
end

local function Make(all)
    local r = selected and byID[selected]
    local t = T()
    if InCombatLockdown() then JQ.Print("You can't craft in combat.") return end
    if not r then JQ.Print("Pick a recipe first.") return end
    if not (t and t.CraftRecipe) then return end
    local can = CanMake(r)
    if can < 1 then JQ.Print(("You can't make %s yet: the materials aren't in your bags."):format(r.name)) return end
    local miss = Missing(r)
    if miss then JQ.Print(("You can't make %s here: %s."):format(r.name, MissingText(miss):lower())) return end
    lastMake = { id = r.id, at = GetTime() }
    local n = all and can or math.min(Crafts(), can)
    -- an enchant with its item picked here goes straight onto it
    local pick = PickedTarget(EnchantTargets(r))
    if pick then
        -- (the game asks its "replace?" question while this call is still running: say it's ours first)
        local was = enchantRun
        enchantRun = GetTime()
        local ok, err = pcall(t.CraftEnchant, r.id, n, {}, pick.loc)
        if not ok then enchantRun = was end
        Dbg("CraftEnchant(%s, %d) on %s: %s %s", tostring(r.id), n, tostring(pick.name), tostring(ok), tostring(err))
        if ok then return end
        JQ.Print(("The game wouldn't put it on %s from here: click the item with the enchant cursor instead."):format(pick.link or pick.name))
    end
    PickInGame(r.id)
    CraftNow(r.id, n, r.name)
end

-- A material made in this window: make what the recipe is short of (a click led here).
local function MakeSub(row)
    local sub = row.sub
    if not sub then
        local R = JQ.Requests
        if row.itemID and R and R.MakeRecipe and R.MakeRecipe(row.itemID, JQ.Alts.MyName()) then
            JQ.Print(("%s is made in another profession: open that one to make it."):format(UI.ItemNameQuality(row.itemID) or "It"))
        end
        return
    end
    if InCombatLockdown() then JQ.Print("You can't craft in combat.") return end
    local can = CanMake(sub)
    if can < 1 then JQ.Print(("You can't make %s yet: its materials aren't in your bags."):format(sub.name)) return end
    local miss = Missing(sub)
    if miss then JQ.Print(("You can't make %s here: %s."):format(sub.name, MissingText(miss):lower())) return end
    local crafts = math.min(can, math.max(1, math.ceil((row.makeQty or 1) / math.max(1, sub.per or 1))))
    lastMake = { id = sub.id, at = GetTime() }
    PickInGame(sub.id)
    CraftNow(sub.id, crafts, sub.name)
end

-- who: plan it for that character (its alts send to it, it makes it); this one by default
local function Plan(who)
    local r = selected and byID[selected]
    local R = JQ.Requests
    if not (r and R and R.PlanFor) then return end
    local n = Crafts()
    local plan = R.PlanConfirm or R.PlanFor
    plan((n > 1 and (n .. "x ") or "") .. r.name, ReagentList(r), n, r.name,
        r.out and { id = r.out, n = n * math.max(1, r.per or 1) } or nil, who, function()
            if win and win:IsShown() then RefreshDetail() end
        end)
end

-- Right-click on Plan mats: the characters known to make it, to plan it for one of them.
local planMenu
local function PlanForMenu(anchor)
    local r = selected and byID[selected]
    local R = JQ.Requests
    if not (r and r.out and R and R.Makers) then return end
    local me = JQ.Alts.MyName()
    local who = R.Makers(r.out)
    local others = {}
    for _, name in ipairs(who) do if name ~= me then others[#others + 1] = name end end
    if #others == 0 then
        JQ.Print(("No other character is known to make %s yet: open the profession on that character once and JaseTools learns it."):format(r.name))
        return
    end
    if not planMenu then
        planMenu = Popup(win)
        planMenu:SetFrameStrata("DIALOG")
        planMenu.buttons = {}
        planMenu.head = UI.Text(planMenu, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
        planMenu.head:SetPoint("TOPLEFT", 8, -6)
        planMenu.head:SetText("Plan it for")
    end
    for _, b in ipairs(planMenu.buttons) do b:Hide() end
    for i, name in ipairs(others) do
        local b = planMenu.buttons[i]
        if not b then
            b = UI.Button(planMenu, "", 140, 20)
            b:SetPoint("TOPLEFT", 6, -20 - (i - 1) * 22)
            b:SetScript("OnClick", function(self)
                planMenu:Hide()
                JQ.Try("professions window: plan for", Plan, self.who)
            end)
            planMenu.buttons[i] = b
        end
        b.who = name
        b.text:SetText(JQ.Alts.Display(name))
        b:Show()
    end
    planMenu:SetSize(152, 26 + #others * 22)
    planMenu:ClearAllPoints()
    planMenu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    planMenu:Show()
    -- gone after a while, or when the mouse leaves it
    planMenu.at = GetTime()
    planMenu:SetScript("OnUpdate", function(self)
        if GetTime() - self.at > 1 and not self:IsMouseOver() and not anchor:IsMouseOver() then self:Hide() end
    end)
end

-------------------------------------------------------------------------------
--  Header: which profession, how far, and the others you have
-------------------------------------------------------------------------------
local function RefreshHeader()
    local t = T()
    local info
    if t and t.GetBaseProfessionInfo then
        local ok, v = pcall(t.GetBaseProfessionInfo)
        info = ok and v or nil
    end
    local name = info and info.professionName
    if info and info.professionID and info.professionName and info.professionName ~= "" then
        -- what this client calls this profession's window, learned as it is open
        db.lines = db.lines or {}
        db.lines[info.professionName] = info.professionID
        db.lastLine = info.professionID
    end
    local r, g, b = UI.Accent()
    local title = name and name ~= "" and name or "Professions"
    if info and info.skillLevel and info.maxSkillLevel and info.maxSkillLevel > 0 then
        title = title .. ("  |cff" .. UI.MUTED_HEX .. "%d / %d|r"):format(info.skillLevel, info.maxSkillLevel)
    end
    win.title:SetText(("|cff%02x%02x%02x%s|r"):format(r * 255, g * 255, b * 255, title))

    -- your other professions
    local me = JQ.Alts and JQ.Alts.MyName()
    local data = me and JQ.Alts.RealmTable()[me]
    local names = {}
    for prof in pairs(data and data.profs or {}) do
        if LINES[prof] then names[#names + 1] = prof end
    end
    table.sort(names)
    local prev
    for i = 1, math.max(#names, #win.profs) do
        local bt = win.profs[i]
        local prof = names[i]
        if prof then
            if not bt then
                bt = UI.Button(win, "", 100, 20)
                bt:SetScript("OnClick", function(self)
                    local tt = T()
                    self.line = LineFor(self.prof) or self.line
                    Dbg("header button %s: OpenTradeSkill(%s)", tostring(self.prof), tostring(self.line))
                    if tt and tt.OpenTradeSkill and not InCombatLockdown() then pcall(tt.OpenTradeSkill, self.line) end
                    -- say so when the game didn't switch
                    local want = self.prof
                    C_Timer.After(0.6, function()
                        local now = ProfessionInfo()
                        local name = now and now.professionName
                        Dbg("  0.6s later the game shows: %s", tostring(name))
                        if name and name ~= want and not (want == "Mining" and name == "Smelting") then
                            JQ.Print(("The game didn't open %s from here: open it from your spellbook once, and this button knows it after that."):format(want == "Mining" and "Smelting" or want))
                        end
                    end)
                end)
                win.profs[i] = bt
            end
            bt.line = LineFor(prof)
            bt.prof = prof
            bt.text:SetText(prof == "Mining" and "Smelting" or prof)
            bt:SetWidth(math.max(70, bt.text:GetStringWidth() + 22))
            bt:ClearAllPoints()
            if prev then bt:SetPoint("LEFT", prev, "RIGHT", 4, 0) else bt:SetPoint("TOPLEFT", win, "TOPLEFT", 12, -30) end
            bt:SetOn(info and (info.professionID == bt.line or info.professionName == prof
                or (prof == "Mining" and info.professionName == "Smelting")))
            bt:Show()
            prev = bt
        elseif bt then
            bt:Hide()
        end
    end
end

-------------------------------------------------------------------------------
--  The guide: a Wowhead leveling plan, imported
--
--  Wowhead's profession leveling guides (wowhead.com/forever/
--  profession-leveling-guides) plan the way to 300. That page has no export
--  for addons, so the plan comes in as text: select its Steps list (or the
--  whole page), copy, and paste it into the import box here. One step of that
--  text reads, a line each:
--      20 → 79                            the skill it takes you from and to
--      Enchant Chest - Inferior Stamina   (" makes 3" after it for some; a recipe
--                                         you swapped in has a "Used instead
--                                         of ..." line under it)
--      15 / 70 / 90 / 110                 orange, yellow, green, grey
--      MATERIALS, then "60 Strange Dust"  the step's totals; a line without a
--                                         number is a tool it needs
--      SOURCE, then "Trainer 50"          what learning it costs, in copper;
--                                         then the crafts and "62 to be safe"
--      ALTERNATIVES ...                   (left out)
--  A block that starts with TOOL instead of a range is a rod to make once and
--  keep: it is the step to do until you have one. A range followed by a
--  sentence instead of a recipe is a step with nothing to craft (disenchant to
--  20). "Train Journeyman before 75" is a reminder, shown on the step after.
--  Buttons the page has between those lines ("I'm at 79", "Avoid recipe",
--  "Use instead") don't matter, and nor does the rest of the page.
--
--  The step you are on is worked out from your skill; its recipe and what
--  that needs come from the open profession. Anything it needs that you can
--  make yourself is a sub-craft: those come first, numbered, each with what
--  you have and how many to make, and the main craft is last.
--
--  Kept per profession for the whole account: JaseQoLDB.profView.guides.
-------------------------------------------------------------------------------
local importWin
local ARROW = "\226\134\146"   -- "→"
local IMPORT_HELP = "On wowhead.com/forever/profession-leveling-guides pick this profession and a guide (Easiest, Tried & Tested or a community one). Select its Steps list with the mouse - or Ctrl+A for the whole page - and copy it. Then press Import from Wowhead here and paste."

function ProfessionInfo()
    local t = T()
    if t and t.GetBaseProfessionInfo then
        local ok, info = pcall(t.GetBaseProfessionInfo)
        if ok and type(info) == "table" then return info end
    end
end

-- Text copied from a Wowhead leveling guide -> { step, ... }, or nil and why not.
-- step = { min, max, title, count, mats = "60 Strange Dust, Runed Copper Rod", source, cost (copper), safe,
--          per, diff = {orange, yellow, green, grey}, tool = true, note = true + text, remind }
local function ParseWowhead(text)
    local lines = {}
    text = tostring(text or ""):gsub("\r", "\n"):gsub("\194\160", " ")
    for line in text:gmatch("[^\n]+") do
        line = line:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
        if line ~= "" then lines[#lines + 1] = line end
    end
    local function num(l) return l and l:match("^%d+$") and tonumber(l) or nil end
    local steps, cur, mode, remind = {}, nil, nil, nil
    local i = 1
    while i <= #lines do
        local l = lines[i]
        local a, b = l:match("^(%d+) ?" .. ARROW .. " ?(%d+)$")
        if not a then a, b = l:match("^(%d+) ?%-+> ?(%d+)$") end
        local tool = (l == "TOOL")
        if a or tool then
            local j = i + 1
            if lines[j] and lines[j]:find("^I'm at %d+$") then j = j + 1 end
            local name = lines[j]
            if not name then break end
            cur = { min = tonumber(a), max = tonumber(b), tool = tool or nil, remind = remind, matList = {} }
            remind, mode = nil, nil
            -- the four skill-up numbers come under the name: straight after it, or after
            -- a line or two of the page's own ("Used instead of Enchant Chest - Minor Absorption.")
            local d1, d2, d3, d4
            for skip = 0, 3 do
                local at = lines[j + 1 + skip]
                if not at or at == "TOOL" or at == "MATERIALS" or at:find(ARROW, 1, true) then break end
                local n1, n2, n3, n4 = num(at), num(lines[j + 2 + skip]), num(lines[j + 3 + skip]), num(lines[j + 4 + skip])
                if n1 and n2 and n3 and n4 then
                    d1, d2, d3, d4 = n1, n2, n3, n4
                    j = j + skip
                    break
                end
            end
            if d1 then
                cur.per = tonumber(name:match(" makes (%d+)$"))
                cur.title = (name:gsub(" makes %d+$", ""))
                cur.diff = { d1, d2, d3, d4 }
                i = j + 4
            elseif tool then
                cur.title = name
                i = j
            else
                cur.note, cur.text = true, name
                cur.title = ("Skill %d to %d"):format(cur.min, cur.max)
                i = j
            end
            steps[#steps + 1] = cur
        elseif l:find("^Train .+ before %d+$") then
            remind = l
            if lines[i + 1] and lines[i + 1]:find("^Needs ") then
                remind = remind .. ". " .. lines[i + 1]
                i = i + 1
            end
            cur = nil
        elseif cur and not cur.note then
            if l == "MATERIALS" then
                mode = "mats"
            elseif l == "SOURCE" then
                mode = "source"
            elseif l == "ALTERNATIVES" then
                mode = "alts"
            elseif l == "Avoid recipe" or l == "Use instead" then
                -- (the page's buttons)
            elseif l:find("^%d+ to be safe$") then
                cur.safe = cur.safe or tonumber(l:match("^%d+"))
            elseif mode == nil then
                -- the page with its headings once at the top and none per step: under the
                -- four numbers come the materials ("41 Light Leather"), where the recipe is
                -- from ("Trainer", "Trainer • 50", "Vendor • who, where • 25"), the crafts
                -- on average ("41"), "43 to be safe" or "guaranteed", then other recipes
                -- you could use instead and the page's notes
                if cur.count then
                    if not cur.warn and (l:find("^Limited stock") or l:find("^Needs ") or l:find("^Low odds")) then cur.warn = l end
                elseif num(l) then
                    cur.count = num(l)
                elseif l == "guaranteed" then
                    -- (every craft gives a point)
                elseif not cur.source and l:find("^%d+ %D") then
                    cur.matList[#cur.matList + 1] = l
                elseif not cur.source then
                    local who, cost = l:match("^(.-) \226\128\162 (%d+)$")
                    cur.source = ((who or l):gsub(" \226\128\162 ", ": "))
                    cur.cost = tonumber(cost)
                end
            elseif mode == "mats" then
                cur.matList[#cur.matList + 1] = l
            elseif mode == "source" then
                if num(l) then
                    cur.count = cur.count or num(l)
                elseif l:find("^%d+ to be safe$") then
                    cur.safe = tonumber(l:match("^%d+"))
                elseif l ~= "guaranteed" and not cur.source and not cur.count then
                    local who, cost = l:match("^(.-) (%d+)$")
                    cur.source, cur.cost = who or l, tonumber(cost)
                end
            end
        end
        i = i + 1
    end
    -- a tool is the step to do just before the one it comes ahead of
    local crafts = 0
    for k, st in ipairs(steps) do
        st.mats = table.concat(st.matList, ", ")
        st.matList = nil
        if st.tool then
            st.count = 1
            for m = k + 1, #steps do
                if not steps[m].tool then st.min, st.max = steps[m].min, steps[m].max break end
            end
            if not st.min then
                for m = k - 1, 1, -1 do
                    if not steps[m].tool then st.min, st.max = steps[m].max, steps[m].max + 1 break end
                end
            end
            if not st.min then st.min, st.max = 1, 2 end
        elseif not st.note then
            st.count = st.count or math.max(1, st.max - st.min)
            crafts = crafts + 1
        end
    end
    if crafts == 0 then
        return nil, "No steps found in that text. Copy the Steps list of a Wowhead leveling guide: lines like \"20 " .. ARROW .. " 79\" with the recipe under them."
    end
    return steps
end

-- The plan imported for the open profession, and that profession's name.
local function Guide()
    local info = ProfessionInfo()
    local prof = info and info.professionName
    if not (prof and prof ~= "") then return nil, nil end
    if prof == "Smelting" then prof = "Mining" end
    return db.guides and db.guides[prof] or nil, prof
end

-- What a step is skipped under (the same recipe can come twice in a guide).
local function StepKey(st)
    return (st.tool and "tool:" or "") .. tostring(st.title) .. "@" .. tostring(st.min)
end

-- The guide steps you skipped in this window, for this character and profession.
local function Skipped(g, create)
    local me = JQ.Alts and JQ.Alts.MyName()
    if not (me and g) then return {} end
    local key = me .. "|" .. tostring(g.name or g.key or "?")
    db.skip = db.skip or {}
    if not db.skip[key] and create then db.skip[key] = {} end
    return db.skip[key] or {}
end

-- A tool step is done once you have the tool (bags or bank).
local function ToolOwned(st)
    local r = st.title and byName[st.title]
    if not (r and r.out and ItemCount) then return false end
    local ok, n = pcall(ItemCount, r.out, true)
    return ok and (n or 0) > 0
end

-- How many crafts take a step from one skill to another: the guide's "to be
-- safe" count when it gives one (skill-ups aren't certain, so the average runs
-- short about half the time), else its average; a share of it when only part
-- of the step is left or wanted.
local function StepCrafts(st, from, to)
    if st.tool then return 1 end
    local full = math.max(1, st.safe or st.count or 1)
    from, to = math.max(from or st.min, st.min), math.min(to or st.max, st.max)
    if from <= st.min and to >= st.max then return full end
    return math.max(1, math.ceil(full * math.max(0, to - from) / math.max(1, st.max - st.min)))
end

-- A recipe by its name from the list that comes with JaseTools, in the shape of
-- a learned one ({ name, out, per, reagents = { {id, per}, ... }, bundled = true }):
-- for guide steps whose recipe this character hasn't learned yet.
local bundled
local function BundledRecipe(prof, title)
    if not (prof and title) then return nil end
    if not bundled then
        bundled = {}
        for _, blob in ipairs(JQ.TRADE_RECIPES or {}) do
            for p, name, out, per, mats in blob:gmatch("([^\t\n]*)\t([^\t\n]*)\t(%d+)\t(%d+)\t%d+\t%d\t([^\n]*)\n") do
                local r = { name = name, per = tonumber(per) or 1, reagents = {}, bundled = true }
                if tonumber(out) and tonumber(out) > 0 then r.out = tonumber(out) end
                for id, n in mats:gmatch("(%d+):(%d+)") do r.reagents[#r.reagents + 1] = { id = tonumber(id), per = tonumber(n) } end
                bundled[p] = bundled[p] or {}
                bundled[p][name:lower()] = r
            end
        end
    end
    local list = bundled[prof]
    return list and list[title:lower()] or nil
end

-- A guide step's recipe: the one you've learned, else the bundled one.
local function StepRecipe(st, prof)
    if not (st and st.title) then return nil end
    return byName[st.title] or BundledRecipe(prof, st.title)
end

-- The first step your skill hasn't passed and you haven't skipped, the one after it, and how many crafts it is about.
-- upTo (optional): a skill the step is cut short at (your rank's cap, the skill you planned to).
local function GuideStep(g, skill, skipped, upTo)
    skipped = skipped or {}
    local step, nextStep
    for _, st in ipairs(g.steps) do
        if type(st) == "table" and st.max and st.min and not skipped[StepKey(st)] and not (st.tool and ToolOwned(st)) then
            if not step then
                if skill < st.max then step = st end
            else
                nextStep = st
                break
            end
        end
    end
    if not step then return nil end
    if step.tool or step.note then return step, nextStep, 1 end
    local to = step.max
    if upTo and upTo > skill and upTo > step.min and upTo < to then to = upTo end
    return step, nextStep, StepCrafts(step, skill, to), to
end

-- The import box: paste the copied text, Import reads it for the open profession.
local function ShowImport()
    local g, prof = Guide()
    if not prof then
        JQ.Print("Open a profession first: the guide is imported for the one that's open.")
        return
    end
    if importWin and importWin:IsShown() then importWin:Hide() return end
    if not importWin then
        local f = Popup(win)
        importWin = f
        f:SetFrameStrata("DIALOG")
        f:SetSize(560, 440)
        f:SetPoint("CENTER", win, "CENTER", 0, 0)
        f:EnableMouse(true)
        f.title = UI.Text(f, 14)
        f.title:SetPoint("TOPLEFT", 12, -10)
        f.help = UI.Text(f, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
        f.help:SetPoint("TOPLEFT", 12, -32)
        f.help:SetPoint("RIGHT", -12, 0)
        f.help:SetWordWrap(true)
        f.help:SetText("On wowhead.com/forever/profession-leveling-guides pick this profession and a guide. Select its Steps list with the mouse (or Ctrl+A for the whole page) and copy it with Ctrl+C. Click in the box below, paste with Ctrl+V, then press Import.")
        local box = UI.Panel(f)
        UI.Rule(box, "BOTTOM")   -- (the paste area: a rule above and one below)
        box:SetPoint("TOPLEFT", 10, -84)
        box:SetPoint("BOTTOMRIGHT", -10, 70)
        local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 6, -6)
        scroll:SetPoint("BOTTOMRIGHT", -28, 6)
        local edit = CreateFrame("EditBox", nil, scroll)
        edit:SetMultiLine(true)
        edit:SetAutoFocus(false)
        edit:SetMaxLetters(0)
        UI.SetFont(edit, 11)
        edit:SetWidth(500)
        edit:SetScript("OnEscapePressed", function() f:Hide() end)
        scroll:SetScrollChild(edit)
        scroll:SetScript("OnSizeChanged", function(_, w) edit:SetWidth(math.max(200, (w or 500) - 4)) end)
        box:EnableMouse(true)
        box:SetScript("OnMouseDown", function() edit:SetFocus() end)
        f.edit = edit
        f.status = UI.Text(f, 11, UI.RGB(UI.BAD_RGB))
        -- (its own two lines across the box, above the buttons: the reason an import failed shows whole)
        f.status:SetPoint("BOTTOMLEFT", 12, 38)
        f.status:SetPoint("RIGHT", -12, 0)
        f.status:SetHeight(28)
        f.status:SetWordWrap(true)
        f.status:SetJustifyV("TOP")
        f.cancel = UI.Button(f, "Cancel", 80, 22)
        f.cancel:SetPoint("BOTTOMRIGHT", -10, 10)
        f.cancel:SetScript("OnClick", function() f:Hide() end)
        f.ok = UI.Button(f, "Import", 90, 22)
        f.ok:SetPoint("RIGHT", f.cancel, "LEFT", -6, 0)
        f.ok:SetScript("OnClick", function()
            JQ.Try("professions window: import a guide", function()
                local _, into = Guide()
                if not into then f.status:SetText("Open a profession first.") return end
                local steps, why = ParseWowhead(f.edit:GetText())
                if not steps then f.status:SetText(why) return end
                db.guides = db.guides or {}
                db.guides[into] = { name = into, steps = steps, at = time and time() or 0, source = "Wowhead" }
                local me = JQ.Alts and JQ.Alts.MyName()
                if me and db.skip then db.skip[me .. "|" .. into] = nil end
                local crafts, tools, known = 0, 0, 0
                for _, st in ipairs(steps) do
                    if st.tool then tools = tools + 1 elseif not st.note then crafts = crafts + 1 end
                    if not st.note and byName[st.title] then known = known + 1 end
                end
                JQ.Print(("Imported the Wowhead guide for %s: %d crafting step%s%s, to skill %d."):format(into, crafts, crafts == 1 and "" or "s",
                    tools > 0 and (" and %d tool%s"):format(tools, tools == 1 and "" or "s") or "", steps[#steps].max or 0))
                if known == 0 and #recipes > 0 then
                    JQ.Print(("None of its recipes are ones you know in %s: check it's the %s guide you copied."):format(into, into))
                end
                f:Hide()
                SetTab("guide")
            end)
        end)
        f.remove = UI.Button(f, "Remove guide", 100, 22)
        f.remove:SetPoint("RIGHT", f.ok, "LEFT", -6, 0)
        f.remove:SetScript("OnClick", function()
            local _, into = Guide()
            if into and db.guides then db.guides[into] = nil end
            f:Hide()
            JQ.Try("professions window: guide step", RefreshGuide)
        end)
    end
    importWin.title:SetText(("|cff%sWowhead leveling guide|r  for %s"):format(UI.AccentHex(), prof))
    importWin.status:SetText("")
    importWin.remove:SetShown(g ~= nil)
    importWin.edit:SetText("")
    importWin:Show()
    importWin.edit:SetFocus()
end

-- { {id, need, have, make, recipe | other}, ..., {main = true, recipe, need} }: what to make, in order.
local function WorkOrder(main, crafts)
    local R = JQ.Requests
    local me = JQ.Alts.MyName()
    local bags, bank, mail = R.Holdings(me)
    local order, seen = {}, {}
    local function add(id, qty, depth)
        if seen[id] then
            seen[id].need = seen[id].need + qty
            seen[id].make = math.max(0, seen[id].need - seen[id].have)
            return
        end
        local sub = byOut[id]                    -- made in the open profession
        local per, list, other, learn = nil, nil, false, nil
        if sub then
            per, list = sub.per, sub.reagents
        else
            local rec, can = R.MakeRecipe(id, me)   -- or by another profession of yours (bars from ore)
            if rec and can and rec.r then
                per, list, other = rec.n or 1, {}, true
                for rid, q in pairs(rec.r) do list[#list + 1] = { id = rid, per = q } end
            else
                -- or by a recipe you haven't learned yet: it's still a sub-craft, after the trainer
                learn = R.Learnable and R.Learnable(id, me, true)
                if learn then
                    per, list = learn.n or 1, {}
                    for rid, q in pairs(learn.r) do list[#list + 1] = { id = rid, per = q } end
                end
            end
        end
        if not per then return end
        if R.MakeAllowed and not R.MakeAllowed(id) then return end   -- to buy, not make (Plans make sub-materials)
        local have = (bags[id] or 0) + (bank[id] or 0) + (mail[id] or 0)
        local e = { id = id, need = qty, have = have, make = math.max(0, qty - have), recipe = sub, other = other, per = per, learn = learn }
        if e.make > 0 and depth < 3 then
            local n = math.ceil(e.make / math.max(1, per))
            for _, g in ipairs(list) do add(g.id, g.per * n, depth + 1) end   -- what it needs comes before it
        end
        seen[id] = e
        order[#order + 1] = e
    end
    for _, g in ipairs(main.reagents) do add(g.id, g.per * crafts, 1) end
    order[#order + 1] = { main = true, recipe = main, need = crafts }
    return order
end

local function MakeOrderEntry(e)
    local t = T()
    if not e then return end
    if InCombatLockdown() then JQ.Print("You can't craft in combat.") return end
    if e.main or e.recipe then
        local r = e.recipe
        local can = CanMake(r)
        if can < 1 then
            JQ.Print(("You can't make %s yet: the materials aren't in your bags."):format(r.name))
            return
        end
        local miss = Missing(r)
        if miss then
            JQ.Print(("You can't make %s here: %s."):format(r.name, MissingText(miss):lower()))
            return
        end
        lastMake = { id = r.id, at = GetTime() }
        local want = e.main and e.need or math.ceil(e.make / math.max(1, r.per))
        PickInGame(r.id)
        CraftNow(r.id, math.max(1, math.min(want, can)), r.name)
    elseif e.learn then
        JQ.Print(("You haven't learned %s yet: %s."):format(e.learn.name, JQ.Requests.LearnText(e.learn)))
    elseif JQ.Requests.MakeNow then
        JQ.Requests.MakeNow(e.id, e.make)   -- another profession's: it opens that one
    end
end

local SKIP_UNDO = 15   -- seconds Undo skip takes back just the last one

-- Plan one guide step (its main craft as the plan's goal), after the confirm box.
function PlanGuideStep(main, crafts, label, upTo)
    local R = JQ.Requests
    if not (main and R and R.PlanFor) then return end
    local _, prof = Guide()
    -- the leveling plan (To skill) already has this step's materials: planning it
    -- again would count them twice and send you back to the auction house
    local me = JQ.Alts and JQ.Alts.MyName()
    local covered = me and prof and db.guideTo and db.guideTo[me .. "|" .. prof]
    local r = covered and R.RequestOf and R.RequestOf(me)
    local level = prof and (prof .. " leveling (guide)")
    if r and upTo and covered >= upTo and ((r.uses and r.uses[level]) or (r.plans and r.plans[level])) then
        JQ.Print(("%s is already in your %s plan (to skill %d) with its materials planned: plan again with To skill to refresh it."):format(main.name, prof, covered))
        JQ.Try("professions window: tab", SetTab, "plan")
        return
    end
    local list = {}
    for _, g in ipairs(main.reagents) do list[#list + 1] = { id = g.id, per = g.per } end
    local plan = R.PlanConfirm or R.PlanFor
    plan(label, list, crafts, main.name, main.out and { id = main.out, n = crafts * math.max(1, main.per or 1) } or nil, nil,
        function() JQ.Try("professions window: tab", SetTab, "plan") end, (prof and upTo) and { [prof] = upTo } or nil)
end

-- The skill Plan to offers first: the next rank's cap above yours, as far as the guide goes.
local function GuideTarget(g, skill)
    local last = 0
    for _, st in ipairs(g.steps) do
        if type(st) == "table" and st.max and not st.tool then last = math.max(last, st.max) end
    end
    for _, cap in ipairs({ 75, 150, 225, 300 }) do
        if cap > skill and cap <= last then return cap, last end
    end
    return last, last
end

-- Every guide step from your skill up to a skill you name, as one plan: the
-- materials of all of them added up (what an earlier step makes and a later
-- one uses isn't counted twice), so it's one bank run, one round of alts and
-- one buy list. Steps you skipped stay out; recipes you haven't learned yet
-- are planned from the list that comes with JaseTools. Planning it again
-- replaces the earlier one.
function PlanGuideTo(target)
    local R = JQ.Requests
    local g, prof = Guide()
    if not g then JQ.Print("Import a leveling guide first (Import from Wowhead).") return end
    if not (R and R.PlanFor) then JQ.Print(("Planning needs \"%s\" switched on in Settings (/jq)."):format(PLANS_MODULE)) return end
    local info = ProfessionInfo()
    local skill = info and info.skillLevel or 0
    local _, last = GuideTarget(g, skill)
    target = math.floor(tonumber(target) or 0)
    if target > last then target = last end
    if target <= skill then
        JQ.Print(("Plan to a skill above your %d: this guide goes to %d."):format(skill, last))
        return
    end
    local skipped = Skipped(g)
    local need, order, made = {}, {}, {}
    local parts, unknown, crafts = {}, {}, 0
    for _, st in ipairs(g.steps) do
        if type(st) == "table" and st.max and st.min and not st.note and not skipped[StepKey(st)]
            and not (st.tool and ToolOwned(st)) and st.max > skill and st.min < target then
            local r = StepRecipe(st, prof)
            if r and #r.reagents > 0 then
                local n = StepCrafts(st, skill, target)
                for _, m in ipairs(r.reagents) do
                    local q = m.per * n
                    local from = math.min(q, made[m.id] or 0)     -- an earlier step made these
                    if from > 0 then
                        made[m.id] = made[m.id] - from
                        q = q - from
                    end
                    if q > 0 then
                        if not need[m.id] then order[#order + 1] = m.id end
                        need[m.id] = (need[m.id] or 0) + q
                    end
                end
                if r.out then made[r.out] = (made[r.out] or 0) + n * math.max(1, r.per or 1) end
                crafts = crafts + n
                parts[#parts + 1] = ("%dx %s"):format(n, r.name)
            else
                unknown[#unknown + 1] = tostring(st.title)
            end
        end
    end
    if #unknown > 0 then
        JQ.Print(("Left out of the plan (JaseTools doesn't know %s): %s."):format(#unknown == 1 and "its materials" or "their materials", table.concat(unknown, ", ")))
    end
    if #order == 0 then
        JQ.Print(("Nothing to plan from %d to %d."):format(skill, target))
        return
    end
    JQ.Print(("%s %d to %d, %d crafts: %s."):format(prof, skill, target, crafts, table.concat(parts, ", ")))
    local list = {}
    for _, id in ipairs(order) do list[#list + 1] = { id = id, per = need[id] } end
    local plan = R.PlanConfirm or R.PlanFor
    local me = JQ.Alts and JQ.Alts.MyName()
    if me then
        db.guideTo = db.guideTo or {}
        db.guideTo[me .. "|" .. prof] = target
    end
    plan(prof .. " leveling (guide)", list, 1, ("%s to %d"):format(prof, target), nil, nil,
        function() JQ.Try("professions window: tab", SetTab, "plan") end, { [prof] = target })
end

-- The next thing to make in an order of work: the first sub-craft still short, then the main craft.
function NextOrderEntry(order)
    for _, e in ipairs(order or {}) do
        if e.main then return e end
        if (e.make or 0) > 0 and (e.recipe or e.other or e.learn) then return e end
    end
end

function RefreshGuide()
    local card = win and win.guideCard
    if not card or db.tab ~= "guide" then return end
    for _, row in ipairs(card.rows) do row:Hide() end
    card.planBtn:Hide()
    card.skipBtn:Hide()
    card.unskipBtn:Hide()
    card.makeNext:Hide()
    card.skillBg:Hide()
    card.skillBar:Hide()
    if card.rule then card.rule:Hide() end
    card.order = nil
    card.hint:SetText("")
    card.next:SetText("")
    local g, prof = Guide()
    local info = ProfessionInfo()
    local skill = info and info.skillLevel or 0
    win.importBtn.text:SetText(g and "Import again" or "Import from Wowhead")
    card.guide = g
    card.planLabel:SetShown(g ~= nil)
    win.toBox:SetShown(g ~= nil)
    win.toBtn:SetShown(g ~= nil)
    if g and not win.toBox:HasFocus() and (win.toBox.guide ~= g or (tonumber(win.toBox:GetText()) or 0) <= skill) then
        win.toBox.guide = g
        win.toBox:SetText(tostring((GuideTarget(g, skill))))
    end
    if not g then
        card.head:SetText("")
        card.title:SetText(prof and ("No %s guide yet"):format(prof) or "No guide yet")
        card.sub:SetText(IMPORT_HELP)
        return
    end
    local skipped = Skipped(g)
    local nSkipped = 0
    for _ in pairs(skipped) do nSkipped = nSkipped + 1 end
    if nSkipped > 0 then
        local last = card.lastSkip
        card.unskipBtn.text:SetText((last and GetTime() - last.at <= SKIP_UNDO) and "Undo skip" or ("Undo skips (%d)"):format(nSkipped))
        card.unskipBtn:Show()
    end
    -- a step that runs past where you can or mean to go is cut there: your rank's
    -- cap (140 / 150: no points past 150 until the trainer), or the skill your
    -- leveling plan (To skill) stops at, whichever comes first
    local upTo
    local cap = info and info.maxSkillLevel
    if cap and cap > skill then upTo = cap end
    local me = JQ.Alts and JQ.Alts.MyName()
    local planned = me and prof and db.guideTo and db.guideTo[me .. "|" .. prof]
    if planned and planned > skill and (not upTo or planned < upTo) then upTo = planned end
    local step, nextStep, crafts, stepTo = GuideStep(g, skill, skipped, upTo)
    stepTo = stepTo or (step and step.max)
    if not step then
        card.head:SetText("")
        card.title:SetText(nSkipped > 0 and "No step left" or "Guide complete")
        card.sub:SetText(nSkipped > 0 and ("You skipped the rest (%d). Undo skips to see them again."):format(nSkipped)
            or ("Every step is done: you're at %d."):format(skill))
        return
    end
    card.skipBtn.key = StepKey(step)
    card.skipBtn:Show()
    card.next:SetText(nextStep and ("|cff" .. UI.MUTED_HEX .. "Next: %d+  %s|r"):format(nextStep.min or 0, tostring(nextStep.title or "")) or "")
    -- a trainer to see before this step's skill runs out
    local remind
    if step.remind and skill < (tonumber(step.remind:match("before (%d+)")) or 0) then
        remind = "|cff" .. UI.WARN .. step.remind .. "|r"
    end
    if step.tool then
        card.head:SetText(("|cff%sTOOL|r  |cff" .. UI.MUTED_HEX .. "make one and keep it|r"):format(UI.AccentHex()))
    else
        card.head:SetText(("|cff%sNOW|r  |cff" .. UI.MUTED_HEX .. "skill %d - %d|r  |cff" .. UI.INK_HEX .. "%d|r"):format(UI.AccentHex(), step.min, step.max, skill))
        -- how far into this step your skill is
        local span = math.max(1, step.max - step.min)
        local frac = math.max(0, math.min(1, (skill - step.min) / span))
        local ar, ag, ab = UI.Accent()
        card.skillBar:SetColorTexture(ar, ag, ab, 0.9)
        card.skillBg:Show()
        local w = card.skillBg:GetWidth() or 0
        card.skillBar:SetWidth(math.max(0.01, w * frac))
        card.skillBar:SetShown(frac > 0 and w > 0)
    end
    if step.note then
        -- nothing to craft (disenchant to 20): the guide's own words
        card.title:SetText("Nothing to craft")
        card.sub:SetText(step.text or "")
        card.hint:SetText(remind or "Not a recipe: it moves on when your skill passes it, or with Skip step.")
        return
    end
    local main = step.title and byName[step.title]
    if not main then
        local from = step.source or "a trainer"
        if step.cost and step.cost > 0 then from = from .. " (" .. Gold(step.cost) .. ")" end
        card.title:SetText(tostring(step.title or "?"))
        card.sub:SetText(("|cff" .. UI.WARN .. "You haven't learned this recipe yet.|r %s Learn from: %s."):format(
            step.tool and "One craft once you have." or ("%s%d crafts once you have."):format(step.safe and "" or "About ", crafts), from))
        card.hint:SetText(((step.mats or "") ~= "" and ("The step needs: " .. step.mats) or "")
            .. (step.warn and ("\n|cff" .. UI.WARN .. step.warn .. "|r") or "") .. (remind and ("\n" .. remind) or ""))
        -- its materials can be planned all the same, from the list that comes with JaseTools
        local known = BundledRecipe(prof, step.title)
        if known and #known.reagents > 0 then
            card.planBtn.label = (crafts > 1 and (crafts .. "x ") or "") .. known.name .. " (guide)"
            card.planBtn.main, card.planBtn.crafts, card.planBtn.upTo = known, crafts, stepTo or step.max
            card.planBtn:Show()
        end
        return
    end
    card.title:SetText(("%s  |cff" .. UI.MUTED_HEX .. "x%d%s%s|r"):format(main.name, crafts, step.safe and " to be safe" or "",
        stepTo < step.max and (", to %d"):format(stepTo) or ""))
    local order = WorkOrder(main, crafts)
    local subs = #order - 1
    card.sub:SetText(subs > 0
        and ("|cff" .. UI.WARN .. "%d sub-craft%s first|r, then the main craft. Work down the list:"):format(subs, subs == 1 and "" or "s")
        or "Nothing to make first: straight to the main craft.")
    card.hint:SetText(remind or (step.warn and ("|cff" .. UI.WARN .. step.warn .. "|r")) or "")
    card.order = order
    if card.rule then card.rule:Show() end
    -- only the rows there is room for (the hint, the Next line and the buttons sit under them);
    -- when the order is longer, its first steps and the main craft, numbered as in the whole order
    local fit = #card.rows
    local cardH = card:GetHeight() or 0
    if cardH > 0 then fit = math.max(2, math.min(fit, math.floor((cardH - 86 - 100) / 42))) end
    local shownAt = {}
    if #order <= fit then
        for i = 1, #order do shownAt[i] = i end
    else
        for i = 1, fit - 1 do shownAt[i] = i end
        shownAt[fit] = #order
    end
    for slot, row in ipairs(card.rows) do
        local i = shownAt[slot]
        local e = i and order[i]
        if e then
            row.entry = e
            local r = e.recipe
            local picked = r ~= nil and r.id == selected
            row.sel:SetShown(picked)
            if e.main then
                local can = CanMake(r)
                row.itemID = r.out
                row.icon:SetTexture(r.icon or (r.out and UI.ItemIcon(r.out)) or 134400)
                SetPicked(row.name, picked, ("%d. %d %s"):format(i, e.need, r.name))
                local miss = Missing(r)
                -- none can be made: what one craft is short of, and where that is
                local short
                if can < 1 and not miss and ItemCount then
                    for _, g in ipairs(r.reagents) do
                        local inBags = ItemCount(g.id) or 0
                        if not short and inBags < g.per then
                            local ok, all = pcall(ItemCount, g.id, true)
                            short = ("no %s%s"):format((UI.ItemNameQuality(g.id)),
                                (ok and (all or 0) >= g.per and " in your bags (it's in the bank)")
                                or (JQ.Requests and JQ.Requests.IsVendor and JQ.Requests.IsVendor(g.id) and ": a vendor sells it") or "")
                        end
                    end
                end
                -- (the reason comes first: the end of the line is the part that gets cut off)
                local tail = ("   |cff%smain craft|r"):format(UI.AccentHex())
                SetPicked(row.info, picked, (miss and ("|cff" .. UI.BAD .. "%s|r"):format(MissingText(miss))
                    or short and ("|cff" .. UI.BAD .. "%s|r"):format(short)
                    or ("can make |cff%s%d|r now"):format(can > 0 and UI.GOOD or UI.BAD, can)) .. tail, UI.RGB(UI.MUTED))
                row.btn.text:SetText(("Make %d"):format(math.max(1, math.min(e.need, math.max(can, 1)))))
                row.btn:SetEnabledLook(can > 0 and not miss)
                row.btn:Show()
                row.done:Hide()
            else
                row.itemID = e.id
                row.icon:SetTexture(UI.ItemIcon(e.id))
                SetPicked(row.name, picked, ("%d. %d %s"):format(i, e.need, (UI.ItemNameQuality(e.id))))
                if e.make <= 0 then
                    SetPicked(row.info, picked, ("|cff" .. UI.GOOD .. "have %d: enough|r"):format(e.have), UI.RGB(UI.MUTED))
                    row.btn:Hide()
                    row.done:Show()
                else
                    local can = r and CanMake(r) or nil
                    local miss = r and Missing(r) or nil
                    -- (what stops it first, then the counts)
                    local why = (e.learn and ("|cff" .. UI.WARN .. JQ.Requests.LearnText(e.learn) .. "|r   ")) or (e.other and "|cff" .. UI.MUTED_HEX .. "another profession|r   ")
                        or (miss and ("|cff" .. UI.BAD .. MissingText(miss) .. "|r   "))
                        or (can and can < 1 and "|cff" .. UI.BAD .. "materials not in your bags|r   ") or ""
                    SetPicked(row.info, picked, ("%s|cff" .. UI.INK_HEX .. "make %d|r   have %d"):format(why, e.make, e.have), UI.RGB(UI.MUTED))
                    -- (Learn stays clickable: it says in chat where the recipe is learned)
                    row.btn.text:SetText(e.learn and "Learn" or ("Make %d"):format(e.make))
                    row.btn:SetEnabledLook((e.learn or e.other or (can ~= nil and can > 0 and not miss)) and true or false)
                    row.btn:Show()
                    row.done:Hide()
                end
            end
            row:Show()
        end
    end
    if #order > fit then
        local was = card.hint:GetText()
        card.hint:SetText(((was and was ~= "") and (was .. "\n") or "") .. ("|cff" .. UI.WARN .. "%d more step%s hidden above the main craft: make the window taller.|r"):format(#order - fit, #order - fit == 1 and "" or "s"))
    end
    card.planBtn.label = (crafts > 1 and (crafts .. "x ") or "") .. main.name .. " (guide)"
    card.planBtn.main, card.planBtn.crafts, card.planBtn.upTo = main, crafts, stepTo
    card.planBtn:Show()
    card.makeNext:Show()
    card.next:SetText(nextStep and ("|cff" .. UI.MUTED_HEX .. "Next: %d+  %s|r"):format(nextStep.min or 0, tostring(nextStep.title or "")) or "")
end

-- The right column's tabs: Plan (the docked request plan) or Guide (the step as an order of work).
function SetTab(tab)
    db.tab = tab
    win.tabPlan:SetOn(tab == "plan")
    win.tabGuide:SetOn(tab == "guide")
    win.planHost:SetShown(tab == "plan")
    win.guideHost:SetShown(tab == "guide")
    if tab == "guide" then
        win.planEmpty:Hide()
        RefreshGuide()
    elseif importWin then
        importWin:Hide()
    end
end

-------------------------------------------------------------------------------
--  Window
-------------------------------------------------------------------------------
local LEFT_W, RIGHT_W = 400, 320
local MIN_W, MIN_H = 1120, 600   -- (smaller than this the three columns run into each other)
-- A screen narrower than that (a 4:3 one, a big UI scale) gets a narrower
-- window: the gold columns go first, then the recipe list narrows to LEFT_MIN,
-- then the middle column (shorter button words) down to a window of FLOOR_W.
local LEFT_MIN, MID_W, FLOOR_W = 296, 368, 960

-- The least and the most the window can be on this screen: minW, minH, maxW, maxH.
local function Bounds()
    local sw = (UIParent and UIParent.GetWidth and UIParent:GetWidth()) or 0
    local sh = (UIParent and UIParent.GetHeight and UIParent:GetHeight()) or 0
    if type(sw) ~= "number" or sw < 200 then sw = 4000 end      -- (not known: no limit from it)
    if type(sh) ~= "number" or sh < 200 then sh = 4000 end
    local minW = math.max(FLOOR_W, math.min(MIN_W, math.floor(sw)))
    local minH = math.max(440, math.min(MIN_H, math.floor(sh)))
    return minW, minH, math.max(minW, math.min(1800, math.floor(sw))), math.max(minH, math.min(1200, math.floor(sh)))
end

local function ApplyBounds()
    local minW, minH, maxW, maxH = Bounds()
    if win.SetResizeBounds then
        win:SetResizeBounds(minW, minH, maxW, maxH)
    elseif win.SetMinResize then
        win:SetMinResize(minW, minH)      -- (a client from before SetResizeBounds)
    end
    local w, h = win:GetWidth() or minW, win:GetHeight() or minH
    local w2, h2 = math.max(minW, math.min(maxW, w)), math.max(minH, math.min(maxH, h))
    if math.abs(w2 - w) > 0.5 or math.abs(h2 - h) > 0.5 then win:SetSize(w2, h2) end
end

-- The three columns for the window's width (see LEFT_MIN above).
local function Fit()
    if not (win and win.left and win.detail) then return end
    local d = win.detail
    local w = win:GetWidth() or MIN_W
    if w < 200 then return end
    local was = narrow
    narrow = w < MIN_W - 0.5
    local spare = w - 32 - RIGHT_W                 -- (what the recipe list and the middle share)
    local leftW = narrow and math.max(LEFT_MIN, math.min(LEFT_W, spare - MID_W)) or LEFT_W
    win.left:SetWidth(leftW)
    local tight = spare - leftW < MID_W - 0.5
    local changed = d.tight ~= tight
    if changed and d.make then
        d.tight = tight
        win.count:SetWidth(tight and 36 or 44)
        d.make:SetWidth(tight and 70 or 72)
        d.makeAll:SetWidth(tight and 72 or 92)
        d.plan:SetWidth(tight and 48 or 80)
        d.plan.text:SetText(tight and "Plan" or "Plan mats")
        d.subBtn:SetWidth(tight and 112 or 150)
        d.heads.name:SetPoint("TOPLEFT", tight and 130 or 170, -98)
    end
    -- the figures across the top, in a window tall enough for them (a small
    -- screen's shorter window keeps the room for its recipes and materials)
    local strip = (win:GetHeight() or MIN_H) >= MIN_H - 0.5
    local stripChanged = win.strip ~= strip
    if stripChanged then
        win.strip, d.roomy = strip, strip
        local top = strip and (58 + UI.FIGURES_H + 8) or 58
        win.left:SetPoint("TOPLEFT", 10, -top)
        win.right:SetPoint("TOPRIGHT", -10, -top)
    end
    if was ~= narrow and win.list then SetList(true) end
    if (changed or stripChanged) and d.summary and win:IsShown() then JQ.Try("professions window: resize", RefreshDetail) end
    -- (a wider window has room for more of them)
    if win.figures then JQ.Try("professions window: figures", RefreshFigures) end
end

-- Reading every recipe from the game is the slow part, so it is done only when
-- the game says recipes or skill changed (not for every bag change), and at
-- most once a second while crafting. Prices are kept for a minute.
local needRead, forceRead, lastRead, costAt, readFor, retry = true, false, 0, 0, nil, false
local pricesSeen           -- JQ.Market.priceVersion when the costs were last worked out
local Queue

-- The figures across the top: your skill, how many recipes you know, how many
-- you can make now, how many still give skill points and the best profit of
-- one craft. All from what the window has already read; the profit is worked
-- out once for the open profession and kept a minute (or until prices change).
local best = { at = 0 }
local function BestProfit()
    if db.hideGold or not HasPrices() then return nil end
    local key = tostring(readFor) .. "|" .. #recipes .. "|" .. tostring(db.ownStock) .. "|" .. tostring(pricesSeen)
    local now = GetTime()
    if best.key ~= key or now - best.at > 60 then
        best.key, best.at, best.v = key, now, nil
        for _, r in ipairs(recipes) do
            local ok, p = pcall(RecipeProfit, r)
            if ok and type(p) == "number" and (not best.v or p > best.v) then best.v = p end
        end
    end
    return best.v
end

local figCounts   -- { canNow, ups } as the recipe list last counted them
function RefreshFigures(items)
    if not (win and win.figures) then return end
    if items and items.canNow then figCounts = { canNow = items.canNow, ups = items.ups or 0 } end
    if not win.strip then win.figures:Set(nil) return end
    local list = {}
    local info = ProfessionInfo()
    if info and type(info.skillLevel) == "number" then
        local name = type(info.professionName) == "string" and info.professionName ~= "" and info.professionName or nil
        local max = type(info.maxSkillLevel) == "number" and info.maxSkillLevel > 0 and info.maxSkillLevel or nil
        list[#list + 1] = { max and ("%d|cff%s / %d|r"):format(info.skillLevel, UI.MUTED_HEX, max) or tostring(info.skillLevel),
            name and (name .. " skill") or "skill" }
    end
    if #recipes > 0 then
        list[#list + 1] = { tostring(#recipes), "recipes known" }
        if figCounts then
            list[#list + 1] = { tostring(figCounts.canNow), "can make now" }
            list[#list + 1] = { tostring(figCounts.ups), "give skill points" }
        end
        local profit = BestProfit()
        if profit then
            list[#list + 1] = { ("|cff%s%s%s|r"):format(profit >= 0 and UI.GOOD or UI.BAD, profit >= 0 and "+" or "-", GoldShort(math.abs(profit))),
                "best profit a craft" }
        end
    end
    win.figures:Set(list)
end

local function Refresh()
    pending = false
    if not (win and win:IsShown()) then return end
    local now = GetTime()
    if needRead then
        local info = ProfessionInfo()
        local prof = tostring(info and (info.professionID or info.professionName) or "")
        if forceRead or #recipes == 0 or prof ~= readFor or now - lastRead >= 1 then
            ReadRecipes()
            needRead, forceRead, lastRead, readFor, costAt = false, false, now, prof, 0
        elseif not retry then
            retry = true
            C_Timer.After(math.max(0.1, 1.05 - (now - lastRead)), function()
                retry = false
                if needRead then Queue() end
            end)
        end
    end
    -- (a minute at most; at once when the Sales ledger read new prices, or the auction house closed: costAt = 0)
    local version = JQ.Market and JQ.Market.priceVersion or nil
    if db.ownStock or now - costAt > 60 or version ~= pricesSeen then
        costCache = {}
        wipe(dayCache)
        costAt = now
        pricesSeen = version
    end
    ownStock = nil
    if not (selected and byID[selected]) then selected = recipes[1] and recipes[1].id or nil end
    RefreshHeader()
    SetList(true)
    RefreshDetail()
    JQ.Try("professions window: guide step", RefreshGuide)
end

-- full = the recipes may have changed (read them again); now = don't wait to.
function Queue(full, now)
    if full then needRead = true end
    if now then forceRead = true end
    if pending then return end
    pending = true
    C_Timer.After(0.15, function() JQ.Try("professions window", Refresh) end)
end

local function Chip(parent, label, key, width, after)
    local b = UI.Button(parent, label, width or 80, 20)
    b:SetScript("OnClick", function(self)
        db[key] = not db[key] or nil
        self:SetOn(db[key])
        if after then after() end
        SetList()
    end)
    b:SetOn(db[key])
    return b
end

-- The recipe list's column headings: each sorts the list on a click. They sit
-- over the row's columns (see the row in Build), and move with the scrollbar.
local COL_CAN, COL_DAY, COL_PROFIT = 40, 52, 68

-- Where a row's columns end, counted from its right edge: Per day (nil with the
-- sales advisor off), Profit (nil with no price addon), and the skill arrows.
local function Cols()
    local x = -6 - COL_CAN - 4
    local day, profit
    local dayCol, profitCol = GoldCols()
    if dayCol then day = x; x = x - COL_DAY - 4 end
    if profitCol then profit = x; x = x - COL_PROFIT - 4 end
    return day, profit, x
end

local function BuildHeads(left)
    local heads = CreateFrame("Frame", nil, left)
    heads:SetPoint("TOPLEFT", 4, -30)
    heads:SetPoint("TOPRIGHT", -4, -30)
    heads:SetHeight(18)
    UI.Rule(heads, "BOTTOM"):SetColorTexture(UI.RGB(UI.MUTED, 0.8))   -- (the headings' own rule)
    local h = {}
    h.name = HeadButton(heads, "Recipe", "LEFT", "Recipe", "The recipe's name.", function() SortBy("name", false) end)
    h.skill = HeadButton(heads, "Skill", "RIGHT", "Skill-up chance", "Arrows: how likely one craft is to give a skill point. Three is certain or nearly, none is no chance.", function() SortBy("skill", true) end)
    h.profit = HeadButton(heads, "Profit", "RIGHT", "Profit of one craft", "What one craft sells for at the auction house, less what its materials cost there. Green pays, red costs.", function() SortBy("profit", true) end)
    h.gpd = HeadButton(heads, "Per day", "RIGHT", "Gold a day", "What the sales advisor reckons this item earns you a day, from your own sales ledger.", function() SortBy("gpd", true) end)
    h.can = HeadButton(heads, "Make", "RIGHT", "Can make now", "How many you can make with what's in your bags. Orange: something else it needs (an anvil, a forge) isn't here.", function() SortBy("can", true) end)
    win.heads = h
    -- Gold: the Profit and Per day columns, or without them a wider Recipe column (saved)
    win.goldBtn = UI.Button(left, "Gold", 44, 20)
    win.goldBtn:SetPoint("LEFT", win.chipOwn, "RIGHT", 4, 0)
    win.goldBtn:SetScript("OnClick", function()
        db.hideGold = (not db.hideGold) or nil
        SetList(true)
    end)
    win.goldBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Gold columns", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine(db.hideGold and "Off: the list has no Profit or Per day column, so recipe names have more room. Click to show them again."
            or "Lit: the list shows Profit and Per day. Click to hide them, so recipe names have more room. The gold is still in each recipe's tooltip and under its materials.",
            UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    win.goldBtn:SetScript("OnLeave", UI.HideTip)
    -- shown when the list has nothing in it: what is needed
    win.listEmpty = UI.Text(left, 12, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "CENTER")
    win.listEmpty:SetPoint("LEFT", 30, 0)
    win.listEmpty:SetPoint("RIGHT", -30, 0)
    win.listEmpty:SetWordWrap(true)
    win.listEmpty:Hide()
    function win.LayoutHeads()
        local pad = (win.list and win.list.bar:IsShown()) and 10 or 0
        local advisor, priced = GoldCols()
        -- (the button is there while there is a gold column to show or hide, and room for one)
        win.goldBtn:SetShown(not narrow and (HasPrices() or (JQ.Market ~= nil and JQ.Market.On())) and true or false)
        win.goldBtn:SetOn(not db.hideGold)
        local x = -(pad + 4)
        h.can:ClearAllPoints()
        h.can:SetPoint("TOPRIGHT", x, 0)
        h.can:SetWidth(COL_CAN + 2)
        x = x - (COL_CAN + 2) - 4
        h.gpd:SetShown(advisor)
        if advisor then
            h.gpd:ClearAllPoints()
            h.gpd:SetPoint("TOPRIGHT", x, 0)
            h.gpd:SetWidth(COL_DAY)
            x = x - COL_DAY - 4
        end
        h.profit:SetShown(priced)
        if priced then
            h.profit:ClearAllPoints()
            h.profit:SetPoint("TOPRIGHT", x, 0)
            h.profit:SetWidth(COL_PROFIT)
            x = x - COL_PROFIT - 4
        end
        h.skill:ClearAllPoints()
        h.skill:SetPoint("TOPRIGHT", x, 0)
        h.skill:SetWidth(38)
        h.name:ClearAllPoints()
        h.name:SetPoint("TOPLEFT", 28, 0)
        h.name:SetPoint("RIGHT", h.skill, "LEFT", -2, 0)
        local col = db.sortCol
        if (col == "gpd" and not advisor) or (col == "profit" and not priced) then col = nil end
        for key, b in pairs(h) do b:Mark(col == key, db.sortDesc) end
        if win.chipOwn then win.chipOwn:SetShown(HasPrices() and true or false) end
    end
end

-- Why Make / Make all are greyed out (their tooltip shows while they are).
local function MakeTip(self)
    local d = win and win.detail
    if not d then return end
    if d.missing then
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Can't make it here", UI.RGB(UI.BAD_RGB))
        GameTooltip:AddLine(MissingText(d.missing) .. ".", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    elseif d.short then
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Materials aren't in your bags", UI.RGB(UI.BAD_RGB))
        GameTooltip:AddLine("The red numbers under \"have\" are what you're short of. Press Plan mats to get them from your bank, your alts or the buy list.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end
end

-- The tooltip of a recipe in the list: the item (or the enchant's name), then its gold.
local function RecipeRowEnter(self)
    local r = self.rid and byID[self.rid]
    if not r then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if r.out then GameTooltip:SetItemByID(r.out) else GameTooltip:SetText(r.name, UI.RGB(UI.INK)) end
    -- (a name the column cut short: all of it)
    if r.out and self.name and self.name.IsTruncated and self.name:IsTruncated() then
        GameTooltip:AddLine(r.name, UI.INK[1], UI.INK[2], UI.INK[3], true)
    end
    local miss = Missing(r)
    if miss then GameTooltip:AddLine("Can't make it here: " .. MissingText(miss):lower() .. ".", UI.BAD_RGB[1], UI.BAD_RGB[2], UI.BAD_RGB[3], true) end
    if not HasPrices() then
        GameTooltip:AddLine("Gold costs need the Auctionator or Mastercraft addon.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
        return
    end
    -- gold: what one craft costs in materials, and what it sells for
    local cost, unpriced = RecipeCost(r)
    if cost then
        GameTooltip:AddDoubleLine(db.ownStock and "Still to buy for one craft" or "Materials for one craft", Gold(cost), UI.INK[1], UI.INK[2], UI.INK[3], UI.INK[1], UI.INK[2], UI.INK[3])
        local worth = r.out and JQ.CostToBuy and JQ.CostToBuy(r.out, r.per)
        if worth then
            GameTooltip:AddDoubleLine(r.per > 1 and ("Sells for (%d made)"):format(r.per) or "Sells for", Gold(worth), UI.INK[1], UI.INK[2], UI.INK[3], UI.INK[1], UI.INK[2], UI.INK[3])
            local diff = worth - cost
            GameTooltip:AddDoubleLine(diff >= 0 and "Profit" or "Loss", Gold(math.abs(diff)),
                UI.INK[1], UI.INK[2], UI.INK[3], UI.RGB(diff >= 0 and UI.GOOD_RGB or UI.BAD_RGB))
        end
    end
    local day = PerDay(r)
    if day then GameTooltip:AddDoubleLine("Gold a day (sales advisor)", Gold(day), UI.INK[1], UI.INK[2], UI.INK[3], UI.INK[1], UI.INK[2], UI.INK[3]) end
    if (unpriced or 0) > 0 then
        GameTooltip:AddLine(("%d material%s with no price. %s"):format(unpriced, unpriced == 1 and "" or "s", NO_PRICE_HINT), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
    end
    GameTooltip:Show()
end

-- The Wowhead guide tab's card: the step you're on as an order of work (part of Build).
local function BuildGuideCard()
    local card = UI.Panel(win.guideHost)
    win.guideCard = card
    card:SetPoint("TOPLEFT", 0, -24)
    card:SetPoint("BOTTOMRIGHT", 0, 0)
    card.head = UI.Text(card, 13)
    card.head:SetPoint("TOPLEFT", 10, -9)
    card.title = UI.Text(card, 15)
    card.title:SetPoint("TOPLEFT", 10, -28)
    card.title:SetPoint("RIGHT", -10, 0)
    card.sub = UI.Text(card, 11)
    card.sub:SetPoint("TOPLEFT", 10, -50)
    card.sub:SetPoint("RIGHT", -10, 0)
    card.sub:SetWordWrap(true)
    -- the order of work is a section: a rule over its first row, a faint one under each
    card.rule = card:CreateTexture(nil, "BORDER")
    card.rule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
    card.rule:SetHeight(1)
    card.rule:SetPoint("TOPLEFT", 8, -83)
    card.rule:SetPoint("TOPRIGHT", -8, -83)
    card.rule:Hide()
    card.rows = {}
    for i = 1, 9 do
        local row = CreateFrame("Button", nil, card)
        row:SetHeight(38)
        row:SetPoint("TOPLEFT", 8, -86 - (i - 1) * 42)
        row:SetPoint("RIGHT", -8, 0)
        UI.Rule(row, "BOTTOM", 0.35)
        UI.Hover(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(26, 26)
        row.icon:SetPoint("LEFT", 6, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.btn = UI.Button(row, "Make", 76, 22)
        row.btn:SetPoint("RIGHT", -6, 0)
        row.btn:SetScript("OnClick", function(self)
            JQ.Try("professions window: guide make", MakeOrderEntry, self:GetParent().entry)
        end)
        -- another profession's sub-craft: the press opens that profession, the release makes it
        row.btn:SetScript("OnMouseDown", function(self, button)
            local e = self:GetParent().entry
            if e and e.other and button == "LeftButton" and JQ.Requests and JQ.Requests.MakePrepare then
                JQ.Try("professions window: guide make", JQ.Requests.MakePrepare, e.id)
            end
        end)
        row.done = row:CreateTexture(nil, "OVERLAY")
        row.done:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
        row.done:SetSize(18, 18)
        row.done:SetPoint("RIGHT", -32, 0)
        row.name = UI.Text(row, 12)
        row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, 0)
        row.name:SetPoint("RIGHT", row.btn, "LEFT", -6, 0)
        row.info = UI.Text(row, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
        row.info:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
        row.info:SetPoint("RIGHT", row.btn, "LEFT", -6, 0)
        -- picked: the inverted block, up to the row's own button
        row.sel = UI.Fill(row, UI.RGB(UI.ACCENT, 1))
        row.sel:ClearAllPoints()
        row.sel:SetPoint("TOPLEFT")
        row.sel:SetPoint("BOTTOMRIGHT", -88, 0)
        row.sel:Hide()
        row:SetScript("OnEnter", function(self)
            UI.ItemEnter(self)
            local e = self.entry
            if not (e and GameTooltip:IsOwned(self)) then return end
            if e.recipe then
                local n = e.main and e.need or math.ceil(((e.make or 0) > 0 and e.make or e.need) / math.max(1, e.recipe.per or 1))
                GameTooltip:AddLine(("Click: pick it in the middle with %d craft%s, ready for Make or Plan mats."):format(n, n == 1 and "" or "s"), UI.ACCENT[1], UI.ACCENT[2], UI.ACCENT[3], true)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", UI.HideTip)
        row:SetScript("OnClick", function(self)
            if IsModifiedClick("CHATLINK") then UI.ItemClick(self) return end
            JQ.Try("professions window: guide pick", PickFromGuide, self.entry)
            JQ.Try("professions window: guide step", RefreshGuide)
        end)
        card.rows[i] = row
    end
    card.hint = UI.Text(card, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    card.hint:SetPoint("BOTTOMLEFT", 10, 68)   -- (above the Next line)
    card.hint:SetPoint("RIGHT", -10, 0)
    card.hint:SetWordWrap(true)
    if card.hint.SetMaxLines then card.hint:SetMaxLines(3) end
    -- one row for planning materials: this step, or every step up to a skill
    card.planLabel = UI.Text(card, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    card.planLabel:SetPoint("BOTTOMLEFT", 10, 31)
    card.planLabel:SetText("Plan mats")
    card.planBtn = UI.Button(card, "This step", 76, 22)
    card.planBtn:SetPoint("BOTTOMLEFT", 72, 26)
    win.toBtn = UI.Button(card, "To skill", 66, 22)
    win.toBtn:SetPoint("LEFT", card.planBtn, "RIGHT", 6, 0)
    win.toBox = CreateFrame("EditBox", nil, card)
    win.toBox:SetSize(40, 22)
    win.toBox:SetPoint("LEFT", win.toBtn, "RIGHT", 6, 0)
    win.toBox:SetAutoFocus(false)
    win.toBox:SetNumeric(true)
    win.toBox:SetMaxLetters(3)
    win.toBox:SetJustifyH("CENTER")
    UI.SetFont(win.toBox, 12)
    Underline(win.toBox)
    local function planTo()
        win.toBox:ClearFocus()
        JQ.Try("professions window: plan the guide to a skill", PlanGuideTo, win.toBox:GetText())
    end
    win.toBtn:SetScript("OnClick", planTo)
    win.toBox:SetScript("OnEnterPressed", planTo)
    win.toBox:SetScript("OnEscapePressed", win.toBox.ClearFocus)
    win.toBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Plan mats to this skill", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Adds up the materials of every guide step from your skill to the one in the box, with the guide's \"to be safe\" crafts, into one plan: one bank run, one round of alts, one buy list. Steps you skipped stay out. Planning again replaces it.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    win.toBtn:SetScript("OnLeave", UI.HideTip)
    card.planBtn:SetScript("OnClick", function(self)
        JQ.Try("professions window: plan the guide step", PlanGuideStep, self.main, self.crafts, self.label, self.upTo)
    end)
    card.planBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Plan mats for this step", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Everything this step needs, sub-crafts included: bank run, alts, make and buy. The craft itself stays on the plan as its last step until it's made.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    card.planBtn:SetScript("OnLeave", UI.HideTip)
    -- the next thing to make in the order of work, one click at a time
    card.makeNext = UI.Button(card, "Make next", 90, 20)
    card.makeNext:SetPoint("TOPRIGHT", -10, -8)
    card.makeNext:SetScript("OnClick", function()
        JQ.Try("professions window: make next", MakeOrderEntry, NextOrderEntry(card.order))
    end)
    card.makeNext:SetScript("OnMouseDown", function(_, button)
        local e = NextOrderEntry(card.order)
        if e and e.other and button == "LeftButton" and JQ.Requests and JQ.Requests.MakePrepare then
            JQ.Try("professions window: make next", JQ.Requests.MakePrepare, e.id)
        end
    end)
    card.makeNext:SetScript("OnEnter", function(self)
        local e = NextOrderEntry(card.order)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Make the next one", UI.INK[1], UI.INK[2], UI.INK[3])
        if e then
            local name = e.main and e.recipe.name or (UI.ItemNameQuality(e.id))
            GameTooltip:AddLine(("Next: %d %s%s."):format(e.main and e.need or e.make, name, e.main and " (the main craft)" or ""), UI.INK[1], UI.INK[2], UI.INK[3], true)
        end
        GameTooltip:AddLine("Works down the list: each click makes the next sub-craft still short, then the main craft. Crafting needs a click each time.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    card.makeNext:SetScript("OnLeave", UI.HideTip)
    card.makeNext:Hide()
    -- where your skill is in this step
    card.skillBg = card:CreateTexture(nil, "ARTWORK")
    card.skillBg:SetColorTexture(UI.RGB(UI.RULE))
    card.skillBg:SetHeight(5)
    card.skillBg:SetPoint("LEFT", card.head, "RIGHT", 8, 0)
    card.skillBg:SetPoint("RIGHT", card.makeNext, "LEFT", -10, 0)
    card.skillBar = card:CreateTexture(nil, "OVERLAY")
    card.skillBar:SetHeight(5)
    card.skillBar:SetPoint("LEFT", card.skillBg, "LEFT")
    card.skillBg:Hide()
    card.skillBar:Hide()
    -- skip the step shown (a recipe you won't make, mats you won't buy), and get skipped ones back
    card.skipBtn = UI.Button(card, "Skip step", 70, 18)
    card.skipBtn:SetPoint("BOTTOMRIGHT", -10, 5)
    card.skipBtn:SetScript("OnClick", function(self)
        if not (self.key and card.guide) then return end
        Skipped(card.guide, true)[self.key] = true
        -- a moment to take it back: Undo skip brings just this one back
        card.lastSkip = { key = self.key, at = GetTime() }
        C_Timer.After(SKIP_UNDO + 0.1, function()
            if win and win:IsShown() and db.tab == "guide" then JQ.Try("professions window: guide step", RefreshGuide) end
        end)
        JQ.Try("professions window: guide step", RefreshGuide)
    end)
    card.skipBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Skip this step", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Moves on to the next step of the guide, for this character. Undo skips brings them back.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    card.skipBtn:SetScript("OnLeave", UI.HideTip)
    card.unskipBtn = UI.Button(card, "Undo skips", 96, 18)
    card.unskipBtn:SetPoint("RIGHT", card.skipBtn, "LEFT", -6, 0)
    card.unskipBtn:SetScript("OnClick", function()
        if not card.guide then return end
        local last = card.lastSkip
        if last and GetTime() - last.at <= SKIP_UNDO then
            Skipped(card.guide)[last.key] = nil   -- just the one skipped a moment ago
        else
            local me = JQ.Alts and JQ.Alts.MyName()
            if me and db.skip then db.skip[me .. "|" .. tostring(card.guide.name or card.guide.key or "?")] = nil end
        end
        card.lastSkip = nil
        JQ.Try("professions window: guide step", RefreshGuide)
    end)
    card.next = UI.Text(card, 11)
    -- (a line of its own across the card: beside the skip buttons it had room for a few letters)
    card.next:SetPoint("BOTTOMLEFT", 10, 52)
    card.next:SetPoint("RIGHT", -10, 0)
    card.next:SetWordWrap(false)
    card.next:SetJustifyH("LEFT")
end

-- What the window does when it opens, closes and while it is open (part of
-- Build: a function of its own, as one function can only use 60 of the
-- file's locals and Build is close to that).
local function BuildScripts()
    win:SetScript("OnSizeChanged", function() JQ.Try("professions window: resize", Fit) end)
    win:SetScript("OnShow", function()
        -- (the screen or the UI scale may have changed since it was last open)
        JQ.Try("professions window: size", ApplyBounds)
        JQ.Try("professions window: resize", Fit)
        if JQ.Requests and JQ.Requests.Dock then JQ.Requests.Dock(win.planHost) end
        if JQ.Requests and JQ.Requests.DockBar then
            local docked = JQ.Requests.DockBar(win.barHost)
            -- (with the bar switched off, the panels use the strip)
            win.left:SetPoint("BOTTOMLEFT", 10, docked and 36 or 10)
            win.right:SetPoint("BOTTOMRIGHT", -10, docked and 36 or 10)
        end
        JQ.Try("professions window: tab", SetTab, db.tab or "plan")
        Queue(true, true)
    end)
    win:SetScript("OnHide", function()
        if JQ.Requests and JQ.Requests.Undock then JQ.Requests.Undock() end
        if JQ.Requests and JQ.Requests.DockBar then JQ.Requests.DockBar(nil) end
        if targetMenu then targetMenu:Hide() end
        if importWin then importWin:Hide() end
        enchantRun = nil
        if classic then return end   -- the game's window takes over, the profession stays open
        Tuck(false)
        -- closing this window closes the profession, as closing the game's would
        local t, f = T(), Blizzard()
        if f and f:IsShown() and not InCombatLockdown() then
            if HideUIPanel then pcall(HideUIPanel, f) elseif t and t.CloseTradeSkill then pcall(t.CloseTradeSkill) end
        end
    end)
    local since = 0
    win:HookScript("OnUpdate", function(_, elapsed)
        since = since + elapsed
        if since < 0.1 then return end
        since = 0
        -- moving: 20%, so the window doesn't hide where you're going; whole when still or under the mouse
        -- (on a flight path you're not steering: it stays whole)
        local onTaxi = UnitOnTaxi and UnitOnTaxi("player")
        local moving = not onTaxi and ((GetUnitSpeed and (GetUnitSpeed("player") or 0) > 0) or (IsFalling and IsFalling())) or false
        local want = (moving and not win:IsMouseOver()) and 0.2 or 1
        if math.abs((win:GetAlpha() or 1) - want) > 0.01 then win:SetAlpha(want) end
        -- walking up to (or away from) an anvil or forge changes what can be made here
        local r = selected and byID[selected]
        local key = r and table.concat(Missing(r) or {}, ",") or ""
        if key ~= (win.missKey or "") then
            win.missKey = key
            JQ.Try("professions window: needs", function()
                RefreshDetail()
                win.list:Render()
                if db.tab == "guide" then RefreshGuide() end
            end)
        end
        if JQ.Requests and JQ.Requests.PlanShown then
            win.planEmpty:SetShown(db.tab ~= "guide" and not JQ.Requests.PlanShown())
        end
        -- the Sales ledger read new prices: the list's gold is worked out again
        if (JQ.Market and JQ.Market.priceVersion or nil) ~= pricesSeen then Queue() end
        local R = JQ.Requests
        local canUndo = R ~= nil and R.CanUndoCancel ~= nil and R.CanUndoCancel()
        win.clearBtn.text:SetText(canUndo and "Undo cancel" or "Cancel plan")
        win.clearBtn:SetShown(db.tab ~= "guide" and R ~= nil and ((R.HasPlan ~= nil and R.HasPlan()) or canUndo))
    end)
end

local function Build()
    db.win = db.win or {}
    -- (a size saved by an older, smaller window is brought up to the least that
    -- fits; and no size is more than the screen has)
    local minW, minH, maxW, maxH = Bounds()
    if db.win.w then db.win.w = math.max(minW, math.min(maxW, db.win.w)) end
    if db.win.h then db.win.h = math.max(minH, math.min(maxH, db.win.h)) end
    win = UI.Window("JaseQoLProfessions", "Professions", math.max(minW, math.min(maxW, 1160)), math.max(minH, math.min(maxH, 700)), db.win)
    ApplyBounds()
    win.profs = {}

    local classicBtn = UI.Button(win, "Classic view", 96, 20)
    classicBtn:SetPoint("TOPRIGHT", -34, -6)
    win.bookBtn = UI.Button(win, "All professions", 110, 20)
    win.bookBtn:SetPoint("TOPRIGHT", -34, -30)
    win.bookBtn:SetScript("OnClick", function() JQ.Try("professions window: professions book", OpenBook) end)
    win.search = UI.SearchBox(win, "Search recipes", function() SetList() end)
    win.search:SetWidth(220)
    win.search:SetPoint("RIGHT", classicBtn, "LEFT", -8, 0)
    -- the open profession's figures, large, across the top (see Fit: left off in a short window)
    win.figures = UI.Figures(win, 12, -58, 5, 200)

    -- left: recipes
    local left = UI.Panel(win)
    win.left = left
    left:SetPoint("TOPLEFT", 10, -58)
    left:SetPoint("BOTTOMLEFT", 10, 36)
    left:SetWidth(LEFT_W)
    win.chipCan = Chip(left, "Can make", "canMake", 70)
    win.chipCan:SetPoint("TOPLEFT", 6, -6)
    win.chipUps = Chip(left, "Skill ups", "skillUps", 66)
    win.chipUps:SetPoint("LEFT", win.chipCan, "RIGHT", 4, 0)
    -- profit with the materials you already have counted as free
    win.chipOwn = Chip(left, "My stock", "ownStock", 66, function()
        costCache, ownStock = {}, nil
        RefreshDetail()
    end)
    win.chipOwn:SetPoint("LEFT", win.chipUps, "RIGHT", 4, 0)
    win.chipOwn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Profit using my stock", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("On: materials you and your alts already have (bags, bank and mail) count as free, so profit is what a craft sells for less only what you'd still have to buy.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:AddLine("Off: every material is priced at the auction house, as if bought.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end)
    win.chipOwn:SetScript("OnLeave", UI.HideTip)
    -- (sorting: a click on a column heading; a third click is the game's order again, under its group names)
    BuildHeads(left)
    win.list = UI.List(left, 24, function(L)
        local row = CreateFrame("Button", nil, L)
        row.sel = UI.Fill(row, UI.RGB(UI.ACCENT, 1))   -- picked: the inverted block
        UI.Hover(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("LEFT", 6, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.can = UI.Text(row, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "RIGHT")
        row.can:SetPoint("RIGHT", -6, 0)
        row.can:SetWidth(COL_CAN)
        -- (the columns between the name and Make are placed when the row is drawn: see Cols)
        row.day = UI.Text(row, 10, nil, nil, nil, "RIGHT")    -- the sales advisor's gold a day
        row.day:SetWidth(COL_DAY)
        row.cost = UI.Text(row, 10, nil, nil, nil, "RIGHT")   -- the profit of one craft
        row.cost:SetWidth(COL_PROFIT)
        row.skill = row:CreateTexture(nil, "ARTWORK")          -- the game's skill-up chevrons
        row.skill:SetSize(14, 14)
        row.skillText = UI.Text(row, 10, nil, nil, nil, "RIGHT")
        row.skillText:SetWidth(26)
        row.name = UI.Text(row, 12)
        row.name:SetPoint("LEFT", 30, 0)
        row.name:SetPoint("RIGHT", -6, 0)
        row:SetScript("OnClick", function(self) if self.rid then Select(self.rid) end end)
        row:SetScript("OnEnter", RecipeRowEnter)
        row:SetScript("OnLeave", UI.HideTip)
        return row
    end, function(row, data)
        -- a group's name is a section heading: larger, a rule of its own under it; recipes get a faint one
        local big = data.head and true or false
        if row.big ~= big then
            row.big = big
            UI.SetFont(row.name, big and 13 or 12)
            if row.rule then row.rule:SetColorTexture(UI.RGB(big and UI.MUTED or UI.RULE, big and 0.8 or 0.35)) end
        end
        if data.head then
            row.rid = nil
            row.icon:Hide()
            row.sel:Hide()
            UI.InvertText(row.name, false)
            row.can:SetText("")
            row.cost:SetText("")
            row.day:SetText("")
            row.skill:Hide()
            row.skillText:SetText("")
            row.name:ClearAllPoints()
            row.name:SetPoint("LEFT", 6, 0)
            row.name:SetPoint("RIGHT", -6, 0)
            row.name:SetText(("|cff%s%s|r"):format(UI.AccentHex(), data.head:upper()))
            row:EnableMouse(false)
        else
            local r = data.r
            row.rid = r.id
            row:EnableMouse(true)
            row.icon:SetTexture(r.icon or (r.out and UI.ItemIcon(r.out)) or 134400)
            row.icon:Show()
            local picked = r.id == selected
            row.sel:SetShown(picked)
            -- the columns, from the right: Make, Per day (sales advisor on), Profit (a price addon here), Skill
            local dayX, profitX, skillX = Cols()
            row.name:ClearAllPoints()
            row.name:SetPoint("LEFT", 30, 0)
            row.name:SetPoint("RIGHT", skillX - 30, 0)
            -- (every enchant starts with "Enchant ": without it the part that tells them apart fits the column)
            SetPicked(row.name, picked, r.enchant and (r.name:gsub("^Enchant ", "")) or r.name)
            -- profit of one craft: green when it pays, red when it costs
            local profit = profitX and RecipeProfit(r)
            row.cost:ClearAllPoints()
            if profit then
                row.cost:SetPoint("RIGHT", profitX, 0)
                SetPicked(row.cost, picked, (profit >= 0 and "|cff" .. UI.GOOD .. "+" or "|cff" .. UI.BAD .. "-") .. GoldShort(math.abs(profit)) .. "|r")
            else
                row.cost:SetText("")
            end
            -- gold a day, as the sales advisor reckons it
            local day = dayX and PerDay(r)
            row.day:ClearAllPoints()
            if day then
                row.day:SetPoint("RIGHT", dayX, 0)
                SetPicked(row.day, picked, GoldShort(day))
            else
                row.day:SetText("")
            end
            -- skill-up chance: the game's chevrons (and how many points, when more than one)
            local atlas = SKILL_ATLAS[r.diff or -1]
            local c = DIFF[r.diff or -1]
            local many = (type(r.ups) == "number" and r.ups > 1) and tostring(r.ups) or ""
            row.skill:ClearAllPoints()
            row.skill:SetPoint("RIGHT", skillX, 0)
            row.skillText:ClearAllPoints()
            if atlas and HasAtlas(atlas) then
                row.skill:SetAtlas(atlas)
                row.skill:Show()
                row.skillText:SetPoint("RIGHT", row.skill, "LEFT", -1, 0)
                row.skillText:SetText(many)
            else
                row.skill:Hide()
                row.skillText:SetPoint("RIGHT", skillX, 0)
                row.skillText:SetText((SKILL_TEXT[r.diff or -1] or "") .. many)
            end
            -- (the game's own skill-up colour; the window colour on the picked row)
            UI.InvertText(row.skillText, picked, c and c[1], c and c[2], c and c[3])
            local can = data.can or CanMake(r)
            -- the count is orange while something else it needs isn't here (an anvil, a forge)
            SetPicked(row.can, picked, can > 0 and ((Missing(r) and "|cff" .. UI.WARN or "|cff" .. UI.GOOD) .. can .. "|r") or "", UI.RGB(UI.MUTED))
        end
    end)
    win.list:SetPoint("TOPLEFT", 4, -50)
    win.list:SetPoint("BOTTOMRIGHT", -4, 4)
    win.list:HookScript("OnSizeChanged", function() if win.LayoutHeads then win.LayoutHeads() end end)

    -- right: Plan | Guide
    local right = CreateFrame("Frame", nil, win)
    win.right = right
    right:SetPoint("TOPRIGHT", -10, -58)
    right:SetPoint("BOTTOMRIGHT", -10, 36)
    -- the bottom strip: the crafting progress bar, across the whole window
    win.barHost = CreateFrame("Frame", nil, win)
    win.barHost:SetPoint("BOTTOMLEFT", 10, 10)
    win.barHost:SetPoint("BOTTOMRIGHT", -20, 10)
    win.barHost:SetHeight(20)
    right:SetWidth(RIGHT_W)
    win.tabPlan = UI.Button(right, "Plan", 90, 20)
    win.tabPlan:SetPoint("TOPLEFT", 0, 0)
    win.tabPlan:SetScript("OnClick", function() JQ.Try("professions window: tab", SetTab, "plan") end)
    win.tabGuide = UI.Button(right, "Wowhead guide", 110, 20)
    win.tabGuide:SetPoint("LEFT", win.tabPlan, "RIGHT", 4, 0)
    win.tabGuide:SetScript("OnClick", function() JQ.Try("professions window: tab", SetTab, "guide") end)
    win.planHost = CreateFrame("Frame", nil, right)
    win.planHost:SetPoint("TOPLEFT", 0, -26)
    win.planHost:SetSize(RIGHT_W, 10)
    win.planEmpty = UI.Text(right, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    win.planEmpty:SetPoint("TOPLEFT", 2, -32)
    win.planEmpty:SetPoint("RIGHT", -2, 0)
    win.planEmpty:SetWordWrap(true)
    win.planEmpty:SetText("Nothing planned. Pick a recipe and press Plan mats: what's in your bank, what your alts send, what to make and what to buy all show here.")
    -- this character's plan can be dropped from here
    win.clearBtn = UI.Button(right, "Cancel plan", 90, 20)
    win.clearBtn:SetPoint("TOPRIGHT", 0, 0)
    win.clearBtn:SetScript("OnClick", function()
        local R = JQ.Requests
        if R and R.CanUndoCancel and R.CanUndoCancel() then
            R.UndoCancel()
        elseif R and R.Cancel then
            R.Cancel()
        end
        RefreshDetail()
    end)
    win.clearBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Cancel plan", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Drops this character's whole plan: what it asked alts for, its bank run and what it was going to make. Nothing already sent is taken back. For a few seconds after, the button brings it back.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    win.clearBtn:SetScript("OnLeave", UI.HideTip)
    win.clearBtn:Hide()
    win.guideHost = CreateFrame("Frame", nil, right)
    win.guideHost:SetPoint("TOPLEFT", 0, -26)
    win.guideHost:SetPoint("BOTTOMRIGHT", 0, 0)
    -- the Guide tab: the step you're on as an order of work, from the plan imported from Wowhead
    win.importBtn = UI.Button(win.guideHost, "Import from Wowhead", 150, 20)
    win.importBtn:SetPoint("TOPRIGHT", 0, 0)
    win.importBtn:SetScript("OnClick", function() JQ.Try("professions window: import a guide", ShowImport) end)
    win.importBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Import a Wowhead leveling plan", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine(IMPORT_HELP, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    win.importBtn:SetScript("OnLeave", UI.HideTip)
    BuildGuideCard()

    -- middle: the picked recipe
    local mid = UI.Panel(win)
    mid:SetPoint("TOPLEFT", left, "TOPRIGHT", 6, 0)
    mid:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT", -6, 0)
    UI.Rule(mid, "LEFT")
    UI.Rule(mid, "RIGHT")
    local d = { rows = {}, mid = mid }
    -- (a taller or shorter window shows more or fewer material rows)
    mid:SetScript("OnSizeChanged", function()
        if d.sizing or not d.summary then return end
        d.sizing = true
        C_Timer.After(0.1, function()
            d.sizing = nil
            if not win:IsShown() then return end
            JQ.Try("professions window: resize", RefreshDetail)
            JQ.Try("professions window: guide step", RefreshGuide)
        end)
    end)
    win.detail = d
    d.icon = CreateFrame("Button", nil, mid)
    d.icon:SetSize(40, 40)
    d.icon:SetPoint("TOPLEFT", 12, -12)
    d.icon.tex = d.icon:CreateTexture(nil, "ARTWORK")
    d.icon.tex:SetAllPoints()
    d.icon.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    d.icon:SetScript("OnEnter", UI.ItemEnter)
    d.icon:SetScript("OnLeave", UI.HideTip)
    d.icon:SetScript("OnClick", UI.ItemClick)
    d.name = UI.Text(mid, 16)
    d.name:SetPoint("TOPLEFT", d.icon, "TOPRIGHT", 10, -2)
    d.name:SetPoint("RIGHT", -12, 0)
    d.name:SetWordWrap(false)
    CutTip(d.name, mid)
    d.sub = UI.Text(mid, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    d.sub:SetPoint("TOPLEFT", d.name, "BOTTOMLEFT", 0, -6)
    d.sub:SetPoint("RIGHT", -12, 0)
    -- what's missing besides materials (an anvil, a forge, a tool): red, under it
    d.req = UI.Text(mid, 11, UI.RGB(UI.BAD_RGB))
    d.req:SetPoint("TOPLEFT", d.sub, "BOTTOMLEFT", 0, -3)
    d.req:SetPoint("RIGHT", -12, 0)
    d.req:SetWordWrap(false)
    CutTip(d.req, mid)

    local countLabel = UI.Text(mid, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    countLabel:SetPoint("TOPLEFT", 12, -70)
    countLabel:SetText("Crafts")
    win.count = CreateFrame("EditBox", nil, mid)
    win.count:SetSize(44, 22)
    win.count:SetPoint("LEFT", countLabel, "RIGHT", 8, 0)
    win.count:SetAutoFocus(false)
    win.count:SetNumeric(true)
    win.count:SetMaxLetters(4)
    win.count:SetJustifyH("CENTER")
    UI.SetFont(win.count, 12)
    Underline(win.count)
    win.count:SetText("1")
    win.count:SetScript("OnTextChanged", CountChanged)
    win.count:SetScript("OnEnterPressed", win.count.ClearFocus)
    win.count:SetScript("OnEscapePressed", win.count.ClearFocus)
    d.make = UI.Button(mid, "Make", 72, 22)
    d.make:SetPoint("LEFT", win.count, "RIGHT", 8, 0)
    d.make:SetScript("OnClick", function() JQ.Try("professions window: make", Make, false) end)
    d.make:SetScript("OnEnter", MakeTip)
    d.make:SetScript("OnLeave", UI.HideTip)
    d.makeAll = UI.Button(mid, "Make all", 92, 22)
    d.makeAll:SetPoint("LEFT", d.make, "RIGHT", 4, 0)
    d.makeAll:SetScript("OnClick", function() JQ.Try("professions window: make", Make, true) end)
    d.makeAll:SetScript("OnEnter", MakeTip)
    d.makeAll:SetScript("OnLeave", UI.HideTip)
    d.plan = UI.Button(mid, "Plan mats", 80, 22)
    d.plan:SetPoint("LEFT", d.makeAll, "RIGHT", 4, 0)
    d.plan:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    d.plan:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            JQ.Try("professions window: plan for", PlanForMenu, self)
        else
            JQ.Try("professions window: plan", Plan)
        end
    end)
    d.plan:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Plan the materials", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Plans a bank run for what's in your own bank or mail, asks your alts for the rest, adds a make step for what you can craft, and puts what nobody has on the buy list. The plan shows on the right.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:AddLine("Right-click: plan it for another character that makes it.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    d.plan:SetScript("OnLeave", UI.HideTip)

    -- Plans make sub-materials: one click to buy them all instead (the switch in Settings too)
    d.subBtn = UI.Button(mid, "Sub-materials: make", 150, 18)
    d.subBtn:SetPoint("TOPLEFT", 12, -98)
    d.subBtn:SetScript("OnClick", function()
        JQ.SetEnabled("planSubMats", not JQ.IsEnabled("planSubMats"))
        RefreshDetail()
        if db.tab == "guide" then JQ.Try("professions window: guide step", RefreshGuide) end
    end)
    d.subBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Sub-materials", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine(JQ.IsEnabled("planSubMats")
            and "Make: when nobody has enough of a material you can make (bars, heavier leather), the plan makes it from its own materials. Click to buy them instead."
            or "Buy: materials nobody has go on the buy list, even ones you could make. Click to make them again.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:AddLine("Right-click a material to always buy just that one.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        GameTooltip:Show()
    end)
    d.subBtn:SetScript("OnLeave", UI.HideTip)
    -- the materials' headings: a click sorts the materials by that column
    d.heads = {
        name = HeadButton(mid, "Material", "LEFT", "Material", "The material's name.", function() MatSortBy("name", false) end),
        need = HeadButton(mid, "need", "RIGHT", "Need", "How many the crafts in the box need.", function() MatSortBy("need", true) end),
        have = HeadButton(mid, "have", "RIGHT", "Have", "How many this character has. Green: enough.", function() MatSortBy("have", true) end),
        alts = HeadButton(mid, "alts", "RIGHT", "Alts", "How many your other characters have.", function() MatSortBy("alts", true) end),
    }
    d.heads.alts:SetPoint("TOPRIGHT", -12, -98)
    d.heads.alts:SetWidth(36)
    d.heads.have:SetPoint("RIGHT", d.heads.alts, "LEFT", 0, 0)
    d.heads.have:SetWidth(36)
    d.heads.need:SetPoint("RIGHT", d.heads.have, "LEFT", 0, 0)
    d.heads.need:SetWidth(36)
    d.heads.name:SetPoint("TOPLEFT", 170, -98)
    d.heads.name:SetPoint("RIGHT", d.heads.need, "LEFT", -4, 0)
    -- (the headings' own rule, as over the recipe list)
    local headRule = mid:CreateTexture(nil, "BORDER")
    headRule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
    headRule:SetHeight(1)
    headRule:SetPoint("TOPLEFT", 12, -117)
    headRule:SetPoint("TOPRIGHT", -12, -117)
    function d.MarkHeads()
        local s = db.matSort
        for key, b in pairs(d.heads) do b:Mark(s ~= nil and s.col == key, s and s.desc) end
    end
    -- two lines a material: its name, then where it comes from and what the lot costs
    for i = 1, 11 do
        local row = CreateFrame("Button", nil, mid)
        row:SetHeight(34)
        row:SetPoint("TOPLEFT", 12, -118 - (i - 1) * 36)
        row:SetPoint("RIGHT", -12, 0)
        UI.Rule(row, "BOTTOM", 0.35)
        UI.Hover(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(24, 24)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        -- need, have, alts: a cell each, under its heading
        row.cells = {}
        for c = 1, 3 do
            local cell = UI.Text(row, 11, nil, nil, nil, "RIGHT")
            cell:SetPoint("RIGHT", -(3 - c) * 36, 0)
            cell:SetWidth(34)
            row.cells[c] = cell
        end
        row.name = UI.Text(row, 12)
        row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 1)
        row.name:SetPoint("RIGHT", -114, 0)
        row.info = UI.Text(row, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
        row.info:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -2)
        row.info:SetPoint("RIGHT", -114, 0)
        row:SetScript("OnEnter", function(self) JQ.Try("professions window: material tooltip", RowEnter, self) end)
        row:SetScript("OnLeave", UI.HideTip)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, button)
            if button == "RightButton" then
                JQ.Try("professions window: buy, don't make", RowRightClick, self)
            elseif IsModifiedClick() or not self.sub then
                UI.ItemClick(self)
                if not IsModifiedClick() then JQ.Try("professions window: make material", MakeSub, self) end
            else
                JQ.Try("professions window: make material", MakeSub, self)
            end
        end)
        d.rows[i] = row
    end
    -- an enchant: the item it goes on, picked here (placed under its materials)
    d.target = CreateFrame("Button", nil, mid)
    d.target:SetHeight(36)
    -- (no box: a rule above and one below set it apart from the materials)
    UI.Rule(d.target, "TOP")
    UI.Rule(d.target, "BOTTOM")
    UI.Hover(d.target)
    d.target.icon = d.target:CreateTexture(nil, "ARTWORK")
    d.target.icon:SetSize(24, 24)
    d.target.icon:SetPoint("LEFT", 6, 0)
    d.target.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    d.target.name = UI.Text(d.target, 12)
    d.target.name:SetPoint("TOPLEFT", d.target.icon, "TOPRIGHT", 6, 1)
    d.target.name:SetPoint("RIGHT", -6, 0)
    d.target.info = UI.Text(d.target, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    d.target.info:SetPoint("TOPLEFT", d.target.name, "BOTTOMLEFT", 0, -2)
    d.target.info:SetPoint("RIGHT", -6, 0)
    d.target:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    d.target:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            enchantTarget = nil
            if targetMenu then targetMenu:Hide() end
            JQ.Try("professions window: enchant target", RefreshDetail)
        else
            JQ.Try("professions window: enchant target", ShowTargetMenu, self)
        end
    end)
    d.target:SetScript("OnEnter", function(self)
        if not TargetTip(self, self.pick) then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Item to enchant", UI.INK[1], UI.INK[2], UI.INK[3])
        end
        GameTooltip:AddLine(self.pick and "Make puts the enchant on this item. Click: pick another. Right-click: none."
            or "Click: pick one of the items you wear or carry that this enchant fits. Make then puts it straight on that item.", UI.ACCENT[1], UI.ACCENT[2], UI.ACCENT[3], true)
        if not self.pick then
            GameTooltip:AddLine("With none picked, Make gives you the game's enchant cursor to click an item with.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        elseif self.pick.worn then
            GameTooltip:AddLine("You're wearing it: the game asks \"replace?\" before every cast over an old enchant, and casts one a click. Its Yes comes up under your mouse, so click again.", UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3], true)
            GameTooltip:AddLine("To cast the whole count in one go with no question, pick an item that's in your bags.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        else
            GameTooltip:AddLine("It's in your bags: one click casts the whole count in a row, without the game asking.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
        end
        GameTooltip:Show()
    end)
    d.target:SetScript("OnLeave", UI.HideTip)
    d.target:Hide()
    d.summary = UI.Text(mid, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    d.summary:SetPoint("BOTTOMLEFT", 12, 8)
    d.summary:SetPoint("RIGHT", -12, 0)
    d.summary:SetHeight(28)
    d.summary:SetWordWrap(true)
    d.summary:SetJustifyV("TOP")
    if d.summary.SetMaxLines then d.summary:SetMaxLines(2) end
    -- gold: three single lines above it
    d.gold = {}
    for i = 1, 3 do
        local g = UI.Text(mid, 11)
        g:SetPoint("BOTTOMLEFT", 12, 40 + (3 - i) * 16)
        g:SetPoint("RIGHT", -12, 0)
        d.gold[i] = g
    end
    -- their heading, in a window with the room for it (d.roomy, see Fit)
    d.goldHead = UI.Heading(mid, "Gold", 13)
    d.goldHead:SetPoint("BOTTOMLEFT", 12, 96)
    d.goldRule = mid:CreateTexture(nil, "BORDER")
    d.goldRule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
    d.goldRule:SetHeight(1)
    d.goldRule:SetPoint("BOTTOMLEFT", 12, 92)
    d.goldRule:SetPoint("BOTTOMRIGHT", -12, 92)
    d.goldHead:Hide()
    d.goldRule:Hide()

    classicBtn:SetScript("OnClick", function()
        classic = true
        Tuck(false)
        win:Hide()
        JQ.Try("professions window: switch button", ShowSwitch)   -- the way back
    end)

    BuildScripts()
    Fit()
end

-- Should a profession that opens now get this window?
local function Wanted()
    return JQ.IsEnabled(KEY) and JQ.IsEnabled("altRequest") and not classic
end

local function Open()
    local f = Blizzard()
    Dbg("Open: wanted=%s classic=%s frame=%s shown=%s own=%s", tostring(Wanted()), tostring(classic),
        tostring(f ~= nil), tostring(f and f:IsShown()), tostring(IsOwnProfession()))
    if not Wanted() or not (f and f:IsShown()) or not IsOwnProfession() then
        -- the game's window after all (someone else's profession, Classic view)
        if not (win and win:IsShown()) then Tuck(false) end
        return
    end
    if not win then Build() end
    Tuck(true)
    if JQ.Requests and JQ.Requests.HideSide then JQ.Requests.HideSide() end
    win:Show()
    Queue(true, true)
end

-- On the game's own profession window: a button back to this one, while you
-- are in Classic view. With the module switched off there is nothing of
-- JaseTools on the game's window (the way back is /jq, Professions).
local switchBtn
function ShowSwitch()
    local f = Blizzard()
    if not (f and f:IsShown()) or not JQ.IsEnabled("altRequest") or not JQ.IsEnabled(KEY) then
        if switchBtn then switchBtn:Hide() end
        return
    end
    if not switchBtn then
        switchBtn = UI.Button(f, "JaseTools view", 124, 22)
        switchBtn:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", -8, 2)
        switchBtn:SetScript("OnClick", function(self)
            if not JQ.IsEnabled(KEY) then self:Hide() return end
            classic = false
            Open()
            if switchBtn then switchBtn:SetShown(not (win and win:IsShown())) end
        end)
        switchBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("JaseTools professions window", UI.INK[1], UI.INK[2], UI.INK[3])
            GameTooltip:AddLine("One window for recipes, materials, gold, your plan and a Wowhead leveling guide. Click to go back to it from Classic view.",
                UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
            GameTooltip:Show()
        end)
        switchBtn:SetScript("OnLeave", UI.HideTip)
    end
    switchBtn:SetShown(IsOwnProfession() and classic and not (win and win:IsShown()))
end

-------------------------------------------------------------------------------
--  WoW Forever's all-professions book: opening it opens this window instead,
--  on the profession you had open last (or your first crafting profession).
--  With no crafting profession, or after "All professions", the book stays.
-------------------------------------------------------------------------------
local tradeOpen = false    -- a profession is open (between TRADE_SKILL_SHOW and its close)
local allowBook = false   -- the book was asked for from this window: leave it open once
local bookHooked = false

local function FirstLine()
    if db.lastLine then return db.lastLine end
    local game = GameLines()
    local names = {}
    for prof in pairs(game) do
        if LINES[prof] and prof ~= "Mining" then names[#names + 1] = prof end
    end
    table.sort(names)
    if names[1] then return game[names[1]] end
    local me = JQ.Alts and JQ.Alts.MyName()
    local data = me and JQ.Alts.RealmTable()[me]
    local names = {}
    for prof in pairs(data and data.profs or {}) do
        if LINES[prof] and prof ~= "Mining" then names[#names + 1] = prof end
    end
    table.sort(names)
    if names[1] then return LINES[names[1]] end
    return data and data.profs and data.profs.Mining and LINES.Mining or nil
end

-- set once ToggleProfessionsBook is hooked: from then on BookToggled does the work
local toggleHooked = false

local function BookShown(book)
    Dbg("professions book: OnShow (allowBook=%s wanted=%s combat=%s)", tostring(allowBook), tostring(Wanted()), tostring(InCombatLockdown()))
    if toggleHooked then return end   -- (the toggle hook does it)
    if allowBook then allowBook = false return end
    if not Wanted() or InCombatLockdown() then return end
    local line = FirstLine()
    local t = T()
    if not (line and t and t.OpenTradeSkill) then return end   -- nothing to craft: the book is all there is
    local ok, err = pcall(t.OpenTradeSkill, line)
    Dbg("  book -> OpenTradeSkill(%s): %s %s", tostring(line), tostring(ok), tostring(err))
    if not ok then return end
    -- once the profession is up, the book goes
    C_Timer.After(0, function()
        local f = Blizzard()
        if f and f:IsShown() and book:IsShown() and not InCombatLockdown() then
            if HideUIPanel then pcall(HideUIPanel, book) else book:Hide() end
        end
    end)
end

local panelsHooked = false
local function HookPanels()
    if panelsHooked or not hooksecurefunc then return end
    panelsHooked = true
    local function name(f) return type(f) == "table" and f.GetName and f:GetName() or tostring(f) end
    if ShowUIPanel then hooksecurefunc("ShowUIPanel", function(f) Dbg("ShowUIPanel %s", name(f)) end) end
    if HideUIPanel then hooksecurefunc("HideUIPanel", function(f) Dbg("HideUIPanel %s", name(f)) end) end
    for _, fn in ipairs({ "ToggleProfessionsBook", "ToggleSpellBook", "ProfessionsFrame_LoadUI", "ProfessionsBook_LoadUI" }) do
        if type(_G[fn]) == "function" then hooksecurefunc(fn, function(...) Dbg("%s(%s)", fn, table.concat({ tostringall(...) }, ", ")) end) end
    end
end

-- The book was toggled (K, the micro-menu button). When that opened it, and no
-- profession is open yet, open the profession you used last instead.
local function BookToggled()
    local book = _G.ProfessionsBookFrame
    local pf = Blizzard()
    Dbg("book toggled: allowBook=%s wanted=%s combat=%s tradeOpen=%s book=%s profFrame=%s ours=%s", tostring(allowBook),
        tostring(Wanted()), tostring(InCombatLockdown()), tostring(tradeOpen), tostring(book and book:IsShown()),
        tostring(pf and pf:IsShown()), tostring(win and win:IsShown()))
    if allowBook then allowBook = false return end
    if not Wanted() or InCombatLockdown() or tradeOpen or (win and win:IsShown()) then return end
    -- a toggle that closed it: nothing to do
    local opened = (book and book:IsShown()) or (pf and pf:IsShown())
    if not opened then return end
    local line = FirstLine()
    local t = T()
    if not (line and t and t.OpenTradeSkill) then return end   -- nothing to craft: the book is all there is
    local ok, err = pcall(t.OpenTradeSkill, line)
    Dbg("  book -> OpenTradeSkill(%s): %s %s", tostring(line), tostring(ok), tostring(err))
    if ok and book and book:IsShown() then
        C_Timer.After(0, function()
            if book:IsShown() and tradeOpen and not InCombatLockdown() then
                if HideUIPanel then pcall(HideUIPanel, book) else book:Hide() end
            end
        end)
    end
end

local function HookToggle()
    if toggleHooked or not (hooksecurefunc and type(_G.ToggleProfessionsBook) == "function") then return end
    toggleHooked = true
    hooksecurefunc("ToggleProfessionsBook", function() JQ.Try("professions window: professions book", BookToggled) end)
end

local function HookBook()
    local book = _G.ProfessionsBookFrame
    Dbg("HookBook: ProfessionsBookFrame %s, already hooked %s", book and "exists" or "missing", tostring(bookHooked))
    if bookHooked or not book then return end
    bookHooked = true
    book:HookScript("OnShow", function(self) JQ.Try("professions window: professions book", BookShown, self) end)
    book:HookScript("OnHide", function() Dbg("professions book: OnHide") end)
end

function OpenBook()
    allowBook = true
    if ToggleProfessionsBook then
        pcall(ToggleProfessionsBook)
    elseif _G.ProfessionsBookFrame and ShowUIPanel then
        pcall(ShowUIPanel, _G.ProfessionsBookFrame)
    else
        allowBook = false
        JQ.Print("The professions book isn't available.")
    end
end

-- A profession has opened. The game's window can take a moment to appear
-- (it is loaded on first use), and the game a moment to say whose profession
-- it is: so this tries until our window is open or it is clear it shouldn't be.
local blizzHooked = false
local Close   -- forward

local function TryOpen(n)
    n = n or 1
    local f = Blizzard()
    Dbg("TryOpen #%d: tradeOpen=%s frame=%s shown=%s ours=%s", n, tostring(tradeOpen), tostring(f ~= nil),
        tostring(f and f:IsShown()), tostring(win and win:IsShown()))
    if f and not blizzHooked then
        blizzHooked = true
        f:HookScript("OnShow", function() Dbg("game's profession window: OnShow") end)
        -- the game's window can close without the close event reaching us:
        -- then Classic view would stick, and the next profession would open in the game's window
        f:HookScript("OnHide", function()
            Dbg("game's profession window: OnHide")
            JQ.Try("professions window: closing", Close)
        end)
    end
    if not tradeOpen then return end
    if f and f:IsShown() then
        if Wanted() then Tuck(true) end
        Open()
        ShowSwitch()
    end
    if (win and win:IsShown()) or not Wanted() or n >= 10 then return end
    C_Timer.After(0.15, function() JQ.Try("professions window: opening", TryOpen, n + 1) end)
end

function Close()
    tradeOpen = false
    classic = false
    if win and win:IsShown() then
        classic = true      -- (the profession is closing already: don't close it again)
        win:Hide()
        classic = false
    end
    Tuck(false)
end

-- "Professions" in the JaseTools window's menu (under Gold). The window is
-- the open profession's, so the entry is a button, not a page: it brings the
-- window up when a profession is open, opens the profession you had open last
-- where the game lets it, and otherwise says what to do.
local function FromMenu()
    if not JQ.IsEnabled(KEY) then
        if JQ.OffMessage then JQ.OffMessage(KEY) else JQ.Print("Professions: one window is switched off. Turn it on in Settings (/jq).") end
        return
    end
    if not JQ.IsEnabled("altRequest") then JQ.Print(NEEDS_REQUESTS) return end
    if win and win:IsShown() then
        if win.Raise then win:Raise() end
        return
    end
    classic = false
    Open()
    if win and win:IsShown() then return end
    -- no profession open: the last one, where the game opens it from here
    local t, line = T(), FirstLine()
    if line and t and t.OpenTradeSkill and not InCombatLockdown() then pcall(t.OpenTradeSkill, line) end
    C_Timer.After(0.6, function()
        if not (win and win:IsShown()) then JQ.Print("Open a profession (your spellbook) and it appears here.") end
    end)
end
if JQ.Hub and JQ.Hub.Register then
    JQ.Hub.Register({
        key = "professions", label = "Professions", group = "Gold", order = 30,
        enabled = function() return JQ.IsEnabled(KEY) end,
        click = function() JQ.Try("professions window: from the menu", FromMenu) end,
        on = function() return win ~= nil and win:IsShown() end,
        tip = "Your open profession in one window: recipes, materials, gold, your plan and a leveling guide. Open a profession first (your spellbook).",
    })
end

local ev = CreateFrame("Frame")
ev:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        local name = ...
        if type(name) == "string" and name:find("Profession", 1, true) then Dbg("ADDON_LOADED %s", name) end
        if name == "Blizzard_ProfessionsBook" then
            JQ.Try("professions window: professions book", HookToggle)
            JQ.Try("professions window: professions book", HookBook)
        end
        return
    end
    if event ~= "BAG_UPDATE_DELAYED" and event ~= "UNIT_SPELLCAST_START" and event ~= "UNIT_SPELLCAST_SUCCEEDED" then
        Dbg("event %s", event)
    end
    if event == "TRADE_SKILL_SHOW" and db and db.debug then
        local t = T()
        local ok, info = pcall(function() return t and t.GetBaseProfessionInfo and t.GetBaseProfessionInfo() end)
        Dbg("  base profession: %s id=%s skill=%s", tostring(ok and info and info.professionName), tostring(ok and info and info.professionID),
            tostring(ok and info and info.skillLevel))
        local list = {}
        for name, line in pairs(GameLines()) do list[#list + 1] = name .. "=" .. line end
        Dbg("  game's profession lines: %s", #list > 0 and table.concat(list, ", ") or "(none: GetProfessions not here)")
        Dbg("  linked=%s guild=%s npc=%s", tostring(t and t.IsTradeSkillLinked and t.IsTradeSkillLinked()),
            tostring(t and t.IsTradeSkillGuild and t.IsTradeSkillGuild()), tostring(t and t.IsNPCCrafting and t.IsNPCCrafting()))
    end
    if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_SUCCEEDED" then
        if ... == "player" then
            craftWatch = nil
            -- several casts in a row on the picked item: each one's question is still ours to place
            if enchantRun and event == "UNIT_SPELLCAST_SUCCEEDED" and GetTime() - enchantRun < 20 then enchantRun = GetTime() end
        end
        return
    end
    if event == "REPLACE_ENCHANT" or event == "REPLACE_TRADESKILL_ENCHANT" then
        JQ.Try("professions window: replace enchant", ConfirmReplace, event)
        return
    end
    if event == "UI_ERROR_MESSAGE" then
        craftWatch = nil   -- (the game said why itself)
        -- the game refused a Make of ours (no anvil, wrong place): say why on that recipe
        local _, text = ...
        if lastMake and type(text) == "string" and (GetTime() - lastMake.at) < 2 then
            makeError[lastMake.id] = { text = text, at = GetTime() }
            lastMake = nil
            if win and win:IsShown() then Queue() end
        end
        return
    end
    if event == "AUCTION_HOUSE_CLOSED" then
        -- (you may have scanned: the gold is worked out again, not a minute later)
        costAt = 0
        if win and win:IsShown() then Queue() end
        return
    end
    if event == "TRADE_SKILL_SHOW" then
        -- out of sight straight away (no flash of the game's window); a moment
        -- later the game can say whose profession it is, and this window opens
        tradeOpen = true
        JQ.Try("professions window: opening", TryOpen, 1)
    elseif event == "TRADE_SKILL_CLOSE" then
        JQ.Try("professions window: closing", Close)
    elseif win and win:IsShown() then
        Queue(event ~= "BAG_UPDATE_DELAYED", event == "NEW_RECIPE_LEARNED")
    end
end)

JQ.byKey[KEY].onLoad = function()
    JaseQoLDB.profView = JaseQoLDB.profView or {}
    db = JaseQoLDB.profView
    -- (the old Sort button's setting becomes a sorted column)
    if db.sort then
        db.sortCol = (db.sort == "gpd") and "gpd" or "profit"
        db.sortDesc = db.sort ~= "asc"
        db.sort = nil
    end
    -- (a saved sort this version doesn't know would sort by nothing a heading shows)
    local cols = { name = true, skill = true, profit = true, gpd = true, can = true }
    if db.sortCol ~= nil and not cols[db.sortCol] then db.sortCol, db.sortDesc = nil, nil end
    if db.matSort ~= nil and (type(db.matSort) ~= "table" or type(db.matSort.col) ~= "string") then db.matSort = nil end
    for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_UPDATE",
        "BAG_UPDATE_DELAYED", "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "UI_ERROR_MESSAGE", "ADDON_LOADED", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED",
        "REPLACE_ENCHANT", "REPLACE_TRADESKILL_ENCHANT", "AUCTION_HOUSE_CLOSED" }) do
        pcall(ev.RegisterEvent, ev, e)
    end
    if db.debug then JQ.Try("professions window: debug", HookPanels) end
    JQ.Try("professions window: professions book", HookToggle)
    JQ.Try("professions window: professions book", HookBook)   -- (already loaded)
    SLASH_JASEQOLPROF1 = "/jprof"
    JQ.Slash = JQ.Slash or {}
    JQ.Slash["/jprof"] = "Professions"
    -- "Reset positions" in Settings: the window back in the middle of the screen
    if UI.OnResetPositions then
        UI.OnResetPositions(function()
            if db.win then db.win.pos = nil end
            if win then
                win:ClearAllPoints()
                win:SetPoint("CENTER")
            end
        end)
    end
    SlashCmdList.JASEQOLPROF = function(msg)
        msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
        if msg == "debug" then
            db.debug = not db.debug or nil
            if db.debug then
                db.debugLog = {}
                HookPanels()
            end
            JQ.Print(db.debug and "Professions debug log ON. Open your professions the usual way (and press make in the plan), then /reload so it's saved. /jprof debug again turns it off."
                or ("Professions debug log off (%d lines kept until it's turned on again)."):format(#(db.debugLog or {})))
            return
        end
        if win and win:IsShown() then
            win:Hide()
        elseif not JQ.IsEnabled(KEY) then
            if JQ.OffMessage then JQ.OffMessage(KEY) else JQ.Print("Professions: one window is switched off. Turn it on in Settings (/jq).") end
        elseif not JQ.IsEnabled("altRequest") then
            JQ.Print(NEEDS_REQUESTS)
        else
            classic = false
            Open()
            if not (win and win:IsShown()) then JQ.Print("Open a profession first: its window becomes the JaseTools one.") end
        end
    end
end
JQ.byKey[KEY].onEnable = function()
    -- (it does nothing without the module it is built on: say so, rather than leave the game's window with no reason)
    if not JQ.IsEnabled("altRequest") then JQ.Print(NEEDS_REQUESTS) end
    -- a profession that's open right now gets the window straight away
    classic = false
    local f = Blizzard()
    tradeOpen = f ~= nil and f:IsShown() and true or false
    JQ.Try("professions window: opening", Open)
    JQ.Try("professions window: switch button", ShowSwitch)
end
JQ.byKey[KEY].onDisable = function()
    C_Timer.After(0, function() JQ.Try("professions window: switch button", ShowSwitch) end)
    -- (said once: with it off nothing on the game's window leads back here)
    if db and not db.toldOff then
        db.toldOff = true
        JQ.Print("The game's own profession window is back with nothing of JaseTools on it: to get the one window again, switch \"Professions: one window\" on in Settings (/jq).")
    end
    if win and win:IsShown() then
        classic = true
        win:Hide()
        classic = false
    end
    Tuck(false)
end

-- A plan's craft is made. When it was a guide step's, offer to plan the next.
local function GoalDone(label, id, n)
    if not (type(label) == "string" and (label:find("%(guide%)$") or label:find("%(Mastercraft%)$"))) then return end
    if not (StaticPopup_Show and StaticPopupDialogs) then return end
    StaticPopupDialogs.JASEQOL_NEXT_STEP = StaticPopupDialogs.JASEQOL_NEXT_STEP or {
        text = "%s", button1 = "Plan next step", button2 = CANCEL or "Not now",
        OnAccept = function()
            if not (win and win:IsShown()) then
                JQ.Print("Open the profession to plan the guide's next step: the Wowhead guide tab has it.")
                return
            end
            SetTab("guide")
            local b = win.guideCard and win.guideCard.planBtn
            if b and b:IsShown() and b.main then
                PlanGuideStep(b.main, b.crafts, b.label, b.upTo)
            else
                JQ.Print("The guide's next step has nothing to plan here (a recipe to learn, or nothing to craft).")
            end
        end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    StaticPopup_Show("JASEQOL_NEXT_STEP", ("Made %d %s: that guide step's plan is done.\n\nPlan the next step's materials?"):format(n or 0, (UI.ItemNameQuality(id))))
end
if JQ.Requests and JQ.Requests.OnGoalDone then JQ.Requests.OnGoalDone(function(...) JQ.Try("professions window: next step", GoalDone, ...) end) end

JQ.ProfView = { Active = function() return win ~= nil and win:IsShown() end, Wanted = Wanted,
    CraftNow = function(rid, n, name, quiet) PickInGame(rid); return CraftNow(rid, n, name, quiet) end,
    LineFor = LineFor, Debug = Dbg,
    -- show the recipe that makes an item (once its profession is open)
    SelectOutput = function(itemID)
        if not (win and win:IsShown()) then return false end
        ReadRecipes()
        local r = byOut[itemID]
        if r then Select(r.id); SetList(true) end
        return r ~= nil
    end,
    -- pick the recipe that makes an item with the Crafts box set for n of it;
    -- plan = true also plans the materials when the bags can't make them all.
    -- -> recipe name, crafts, crafts makeable now (nil when it isn't in this window)
    Prefill = function(itemID, n, plan)
        if not (win and win:IsShown()) then return nil end
        ReadRecipes()
        local r = byOut[itemID]
        if not r then return nil end
        local crafts = math.max(1, math.ceil((n or 1) / math.max(1, r.per or 1)))
        if db and db.tab == "guide" then JQ.Try("professions window: tab", SetTab, "plan") end
        Select(r.id, crafts)
        SetList(true)
        local can = CanMake(r)
        if plan and can < crafts then Plan() end
        return r.name, crafts, can
    end,
    Line = function(prof) return db and db.lines and db.lines[prof] end }

-- for tests
JQ._ProfView = { HookToggleAgain = function() toggleHooked = false; HookToggle() end, LineFor = LineFor, GameLines = GameLines, CraftNow = CraftNow, GameFormRecipe = GameFormRecipe, FirstLine = FirstLine, HookBook = HookBook, Missing = Missing, Switch = function() return switchBtn end, GuideStep = GuideStep, WorkOrder = WorkOrder, ParseWowhead = ParseWowhead, EnchantTargets = EnchantTargets, RefreshGuide = RefreshGuide, SetTab = SetTab,
    RecipeProfit = function(r) return RecipeProfit(r) end, RecipeCost = RecipeCost, BestCost = BestCost, CostLines = CostLines, ReadRecipes = function() ReadRecipes(); return recipes end, ListItems = ListItems, CanMake = CanMake,
    Open = Open, Close = Close, Select = Select, Make = Make, Plan = Plan, Refresh = function() needRead, forceRead = true, true; return Refresh() end,
    Tucked = function() return tucked end, Window = function() return win end }
