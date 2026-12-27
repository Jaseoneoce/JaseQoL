-------------------------------------------------------------------------------
--  JaseTools: Request from alts, on Mastercraft's profession guide
--
--  Mastercraft > Professions shows the step you're on ("Craft 18 Unstable
--  Trigger") with a NEEDS tile. This puts a "Plan mats" button on that tile:
--  one click plans a bank run for what's in this character's own bank or
--  mail, asks your alts for the rest (the Requests plan and its popout take
--  it from there), and what no alt has goes on the shopping list - with
--  Auctionator, straight into the "JaseTools" shopping list.
--
--  Mastercraft keeps its data to itself, so this reads what its page shows:
--  the page frame's guide / step, and the item slots of the NEEDS tile (the
--  materials as Mastercraft worked them out, up to three). A fourth material
--  and on comes from the step's own list, by name. Nothing of Mastercraft's is
--  changed; the button is JaseTools' own.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "mcRequest"

JQ.AddModule({
    key = KEY,
    label = "Plan mats in Mastercraft",
    description = "Adds a Plan mats button to Mastercraft's profession steps. Needs Request mats from alts and Mastercraft.",
    longDescription = "Adds a Plan mats button to the step shown in Mastercraft > Professions: it plans a bank run for what's in your own bank or mail, asks your alts for the rest and puts what no alt has on the shopping list (an Auctionator shopping list when Auctionator is installed). Needs Request mats from alts and Mastercraft.",
    default = true,
})

local UI = JQ.UI
local page, button
local GetItemInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo

-- Mastercraft's Professions page: the frame that holds the step card (.now),
-- the open guide (.guide) and the step (.current, or .focus when another is open).
local function FindPage()
    if page then return page end
    local root = _G.MastercraftFrame
    if not root then return nil end
    local function walk(f, depth)
        if type(f.now) == "table" and type(f.now.tiles) == "table" and f.gate then return f end
        if depth >= 6 then return nil end
        for _, child in ipairs({ f:GetChildren() }) do
            local found = walk(child, depth + 1)
            if found then return found end
        end
    end
    page = walk(root, 0)
    return page
end

-- "2 Mithril Casing, Unstable Trigger" -> { {name, qty}, ... } (Mastercraft's own format)
local function ParseMats(text)
    local out = {}
    if type(text) ~= "string" then return out end
    for part in text:gmatch("[^,/]+") do
        part = part:gsub("^%s+", ""):gsub("%s+$", "")
        local qty, name = part:match("^(%d+)%-?%d*%s+(.+)$")
        if not qty then qty, name = 1, part end
        if name ~= "" and name ~= "shards" then out[#out + 1] = { name = name, qty = tonumber(qty) } end
    end
    return out
end

local function IDByName(name, index)
    local id = index[name:lower()]
    if id then return id end
    local _, link = GetItemInfoFn(name)
    return link and tonumber(link:match("item:(%d+)")) or nil
end

-- The step on show and what it needs: { title, crafts, needs = {{id, need}}, unknown = {names} }
local function StepNeeds()
    local p = FindPage()
    local card = p and p.now
    if not (card and card:IsVisible() and p.guide and type(p.guide.steps) == "table") then return nil end
    local step = (p.focus and p.guide.steps[p.focus]) or p.current
    if not (type(step) == "table" and step.mats) then return nil end
    local tile = card.tiles[1]
    if not (tile and type(tile.slots) == "table") then return nil end
    local out = { title = step.title or "?", needs = {}, unknown = {}, tile = tile }
    local seen = {}
    for _, slot in ipairs(tile.slots) do
        local need = slot:IsShown() and slot.itemID and slot.count and tonumber(slot.count:GetText())
        if need and need > 0 then
            out.needs[#out.needs + 1] = { id = slot.itemID, need = need }
            seen[slot.itemID] = true
        end
    end
    if #out.needs == 0 then return nil end
    out.crafts = tonumber(((card.title and card.title:GetText()) or ""):match("%d+")) or 1
    -- the tile shows three materials at most: the rest by name from the step's list
    local parsed = ParseMats(step.mats)
    if #out.needs >= 3 and #parsed > 3 then
        local index = JQ.Requests.NameIndex()
        for i = 4, #parsed do
            local m = parsed[i]
            local id = IDByName(m.name, index)
            if not id then
                out.unknown[#out.unknown + 1] = m.name
            elseif not seen[id] then
                seen[id] = true
                out.needs[#out.needs + 1] = { id = id, need = m.qty * out.crafts }
            end
        end
    end
    return out
end

local function Label(step)
    return (step.crafts > 1 and (step.crafts .. "x ") or "") .. step.title .. " (Mastercraft)"
end

local function Work(step)
    local list = {}
    for _, n in ipairs(step.needs) do list[#list + 1] = { id = n.id, per = n.need } end
    return JQ.Requests.Breakdown(list, 1)
end

local function Request()
    local R = JQ.Requests
    local step = StepNeeds()
    if not (R and R.PlanFor and step) then return end
    local list = {}
    for _, n in ipairs(step.needs) do list[#list + 1] = { id = n.id, per = n.need } end
    -- the craft itself stays on the plan as its last step until it's made
    local outID = IDByName(step.title, R.NameIndex())
    local rec = outID and JaseQoLDB.recipeIndex and JaseQoLDB.recipeIndex[outID]
    local goal = type(rec) == "table" and { id = outID, n = step.crafts * math.max(1, rec.n or 1) } or nil
    local plan = R.PlanConfirm or R.PlanFor
    plan(Label(step), list, 1, step.title, goal)
    if #step.unknown > 0 then
        JQ.Print("Couldn't work out these materials, add them yourself: " .. table.concat(step.unknown, ", "))
    end
end

local function Tooltip(self)
    local step = StepNeeds()
    if not (step and JQ.Requests) then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Plan the materials", UI.RGB(UI.INK))
    GameTooltip:AddLine(Label(step), UI.Accent())
    local rows = Work(step)
    local bags = JQ.Requests.Holdings(JQ.Alts.MyName())
    for _, e in ipairs(rows) do
        do
            -- what a make needs is listed under it, indented
            local what = (e.kind == "ok" and ((bags[e.id] or 0) >= e.need and "|cff" .. UI.GOOD .. "in your bags|r" or "|cff" .. UI.WARN .. "your bank or mail|r"))
                or (e.kind == "vendor" and "|cff" .. UI.MUTED_HEX .. "from a vendor|r")
                or (e.kind == "alts" and "|cff" .. UI.WARN .. "from alts|r")
                or (e.kind == "make" and UI.Color(UI.WARN, ("make %d"):format(e.makeQty or 0)))
                or (e.help and UI.Color(UI.WARN, JQ.Alts.Display(e.help) .. " makes it"))
                or "|cff" .. UI.BAD .. "buy it|r"
            GameTooltip:AddDoubleLine(("   "):rep(e.depth) .. JQ.Requests.ItemText(e.id, e.need),
                ("have %d, alts %d  %s"):format(e.have, e.alts, what), UI.INK[1], UI.INK[2], UI.INK[3], UI.RGB(UI.MUTED))
        end
    end
    GameTooltip:AddLine("Plans a bank run for what's in your own bank or mail, asks your alts for the rest and plans who sends what. What no alt has goes on the shopping list"
        .. (JQ.Requests.ShoppingListAPI() and " and into Auctionator's JaseTools shopping list." or "."), UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
    GameTooltip:Show()
end

-- Keep the button on the NEEDS tile of a crafting step, and off everything else.
local function Sync()
    local on = JQ.IsEnabled(KEY) and JQ.IsEnabled("altRequest") and JQ.Requests ~= nil
    local step = on and StepNeeds()
    if not step then
        if button then button:Hide() end
        return
    end
    if not button then
        button = UI.Button(step.tile, "Plan mats", 128, 18)
        button:SetScript("OnClick", function() JQ.Try("Mastercraft request", Request) end)
        button:SetScript("OnEnter", function(self) JQ.Try("Mastercraft request tooltip", Tooltip, self) end)
        button:SetScript("OnLeave", UI.HideTip)
    end
    if button:GetParent() ~= step.tile then button:SetParent(step.tile) end
    button:ClearAllPoints()
    button:SetPoint("TOPRIGHT", step.tile, "TOPRIGHT", -6, -4)
    button:SetFrameLevel(step.tile:GetFrameLevel() + 5)
    button:Show()
end

-- Looks at Mastercraft's page a few times a second, but only while
-- Mastercraft is loaded and this switch is on (Arm starts and stops it).
local ticker = CreateFrame("Frame")
local since = 0
local function Poll(_, elapsed)
    since = since + elapsed
    if since < 0.3 then return end
    since = 0
    local root = _G.MastercraftFrame
    if root and root:IsShown() then
        JQ.Try("Mastercraft request button", Sync)
    elseif button and button:IsShown() then
        button:Hide()
    end
end
local function Arm()
    local loaded = _G.MastercraftFrame ~= nil
    if not loaded and C_AddOns and C_AddOns.IsAddOnLoaded then
        local ok, v = pcall(C_AddOns.IsAddOnLoaded, "Mastercraft")
        loaded = ok and v and true or false
    end
    if loaded and JQ.IsEnabled(KEY) then
        ticker:SetScript("OnUpdate", Poll)
    else
        ticker:SetScript("OnUpdate", nil)
        if button then button:Hide() end
    end
end
ticker:RegisterEvent("PLAYER_LOGIN")
ticker:RegisterEvent("ADDON_LOADED")
ticker:SetScript("OnEvent", function(_, event, name)
    if event == "PLAYER_LOGIN" or name == "Mastercraft" then Arm() end
end)

JQ.byKey[KEY].onEnable = Arm
JQ.byKey[KEY].onDisable = Arm

-- for tests
JQ._MastercraftRequest = { ParseMats = ParseMats, StepNeeds = StepNeeds, Request = Request, Sync = Sync }
