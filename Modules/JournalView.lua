-------------------------------------------------------------------------------
--  JaseTools: Dungeon Journal (new view)
--
--  A lighter, list-based window over ForeverDungeonJournal's own data
--  (FDJ.DB / FDJ.ORDER). It never edits that addon; it reads its tables and
--  swaps its window for this one. "Classic view" opens the original.
--
--  Layout
--    title bar   : title, search (dungeons, bosses, items, quests), Classic view, close
--    sidebar     : dungeons with level range coloured for you + quests done
--    header      : icon, name, level / location, description, Map button
--    tabs        : Bosses | Loot | Quests, with filter chips on the right
--    content     : one virtual list (rows are pooled and only the visible ones
--                  exist), so long loot / quest pages stay cheap.
--
--  Updates: quest log / bag changes only re-render the visible rows, and only
--  while the window is open. Last dungeon, tab, filters, size and position are
--  saved in JaseQoLDB.journal.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "djOverhaul"

JQ.AddModule({
    key = KEY,
    label = "Dungeon Journal: new view",
    description = "A cleaner Dungeon Journal: bosses, loot, quests, search. /jdj. Needs the Dungeon Journal addon.",
    default = true,
})

local UI = JQ.UI

local FDJ                       -- ForeverDungeonJournal namespace
local win                       -- main window, built on first open
local state                     -- JaseQoLDB.journal
local allowClassic = false      -- true while the user asked for the old window

local BOSS_ICON = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
local TRASH_ICON = "Interface\\Icons\\INV_Misc_Bag_10"
local QUEST_ICON = "Interface\\GossipFrame\\AvailableQuestIcon"
local MISSING_ICON = 134400

-------------------------------------------------------------------------------
--  Look: all of it is JQ.UI's (the Ledger). Its colours, by name.
-------------------------------------------------------------------------------
local INK, MUTED, ACCENT = UI.INK, UI.MUTED, UI.ACCENT
local INK_HEX, MUTED_HEX, ACCENT_HEX = UI.INK_HEX, UI.MUTED_HEX, UI.ACCENT_HEX

-- Text without its colour codes: on an inverted (amber) block every word is
-- the window colour.
local function Plain(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- A heading in capitals, its colour codes left as they were.
local function Caps(s)
    s = tostring(s or ""):upper()
    return (s:gsub("|C(%x%x%x%x%x%x%x%x)", function(h) return "|c" .. h:lower() end):gsub("|R", "|r"))
end

-------------------------------------------------------------------------------
--  Data helpers
-------------------------------------------------------------------------------
local GetItemCountFn = (C_Item and C_Item.GetItemCount) or GetItemCount
local GetItemInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local function ItemIcon(id)
    if C_Item and C_Item.GetItemIconByID then
        local i = C_Item.GetItemIconByID(id)
        if i then return i end
    end
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if instant then
        local icon = select(5, instant(id))
        if icon then return icon end
    end
    return MISSING_ICON
end

local function Owned(id)
    if not GetItemCountFn then return false end
    local ok, n = pcall(GetItemCountFn, id, true)
    return ok and type(n) == "number" and n > 0
end

local function PlayerLevel()
    return UnitLevel("player") or 1
end

local function LevelColor(lvl)
    if type(lvl) == "number" and GetQuestDifficultyColor then
        local c = GetQuestDifficultyColor(lvl)
        if c and c.r then return c.r, c.g, c.b end
    end
    return UI.Accent()
end

local function ParseRange(s)
    local lo, hi = tostring(s or ""):match("(%d+)%s*%-%s*(%d+)")
    return tonumber(lo), tonumber(hi)
end

-- Classic proficiencies, for the "Usable by me" chip. Non-gear (recipes,
-- reagents, quest items...) always passes.
local ARMOR = {
    Cloth = true, Leather = { WARRIOR = 1, PALADIN = 1, HUNTER = 1, ROGUE = 1, SHAMAN = 1, DRUID = 1 },
    Mail = { WARRIOR = 1, PALADIN = 1, HUNTER = 40, SHAMAN = 40 },
    Plate = { WARRIOR = 40, PALADIN = 40 },
}
local W_ALL = { "1H Sword", "2H Sword", "1H Axe", "2H Axe", "1H Mace", "2H Mace", "Dagger",
    "Fist Weapon", "Polearm", "Staff", "Bow", "Crossbow", "Gun", "Thrown" }
local WEAPONS = {
    PALADIN = { "1H Sword", "2H Sword", "1H Axe", "2H Axe", "1H Mace", "2H Mace", "Polearm", "Shield" },
    HUNTER  = { "1H Sword", "2H Sword", "1H Axe", "2H Axe", "Dagger", "Fist Weapon", "Polearm", "Staff", "Bow", "Crossbow", "Gun", "Thrown" },
    ROGUE   = { "1H Sword", "1H Mace", "Dagger", "Fist Weapon", "Bow", "Crossbow", "Gun", "Thrown" },
    PRIEST  = { "1H Mace", "Dagger", "Staff", "Wand" },
    SHAMAN  = { "1H Axe", "2H Axe", "1H Mace", "2H Mace", "Dagger", "Fist Weapon", "Staff", "Shield" },
    MAGE    = { "1H Sword", "Dagger", "Staff", "Wand" },
    WARLOCK = { "1H Sword", "Dagger", "Staff", "Wand" },
    DRUID   = { "1H Mace", "2H Mace", "Dagger", "Fist Weapon", "Staff", "Polearm" },
    WARRIOR = W_ALL,
}
local RELIC = { Totem = "SHAMAN", Libram = "PALADIN", Idol = "DRUID" }
local GEAR_SLOTS = { Head = 1, Shoulder = 1, Chest = 1, Waist = 1, Legs = 1, Feet = 1, Wrist = 1, Hands = 1 }
local HANDS = { ["One-Hand"] = "1H", ["Main Hand"] = "1H", ["Off Hand"] = "1H", ["Two-Hand"] = "2H" }

local weaponSet
local function CanUse(slotText)
    local _, class = UnitClass("player")
    if not class then return true end
    if not weaponSet then
        weaponSet = {}
        for _, w in ipairs(WEAPONS[class] or W_ALL) do weaponSet[w] = true end
        if class == "WARRIOR" then weaponSet.Shield = true end
    end
    local slot, sub = tostring(slotText or ""):match("^([^,]+),%s*(.+)$")
    slot = slot or slotText
    if GEAR_SLOTS[slot] and sub then
        local rule = ARMOR[sub]
        if rule == true or rule == nil then return true end
        local need = rule[class]
        return need ~= nil and PlayerLevel() >= need
    end
    if slot == "Relic" and sub then return RELIC[sub] == class end
    if slot == "Ranged" and sub then return weaponSet[sub] or false end
    if slot == "Thrown" then return weaponSet.Thrown or false end
    if sub == "Shield" then return weaponSet.Shield or false end
    local hand = HANDS[slot]
    if hand and sub then
        if sub == "Sword" or sub == "Axe" or sub == "Mace" then
            return weaponSet[hand .. " " .. sub] or false
        end
        return weaponSet[sub] or false
    end
    return true
end

local function QuestInLog(id)
    if FDJ.IsQuestInLog then
        local ok, v = pcall(FDJ.IsQuestInLog, id)
        if ok then return v and true or false end
    end
    if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
        local i = C_QuestLog.GetLogIndexForQuestID(id)
        return i ~= nil and i > 0
    end
    if GetQuestLogIndexByID then return (GetQuestLogIndexByID(id) or 0) > 0 end
    return false
end

local function QuestDone(id)
    -- The journal's own check also knows its hand-made steps (e.g. holding
    -- the Sacred Mallet counts as that step done).
    if FDJ.QuestTurnedIn then
        local ok, v = pcall(FDJ.QuestTurnedIn, id)
        if ok then return v and true or false end
    end
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
        return C_QuestLog.IsQuestFlaggedCompleted(id) and true or false
    end
    if IsQuestFlaggedCompleted then return IsQuestFlaggedCompleted(id) and true or false end
    return false
end

-- Live objective text for a quest in your log ("Uncracked Scarab Shell: 0/5"),
-- finished objectives in green. nil when not in the log / no objectives.
local function QuestProgress(id)
    if not (id and C_QuestLog and C_QuestLog.GetQuestObjectives) then return nil end
    local ok, objs = pcall(C_QuestLog.GetQuestObjectives, id)
    if not ok or type(objs) ~= "table" or #objs == 0 then return nil end
    local parts = {}
    for _, o in ipairs(objs) do
        if type(o.text) == "string" and o.text ~= "" then
            parts[#parts + 1] = (o.finished and "|cff" .. UI.GOOD or "|cff" .. INK_HEX) .. o.text .. "|r"
        end
    end
    return #parts > 0 and table.concat(parts, "  •  ") or nil
end

local questIndex
local function QuestByID(id)
    if not questIndex then
        questIndex = {}
        for _, page in pairs(FDJ.DB) do
            if type(page) == "table" then
                for _, q in ipairs(page.quests or {}) do
                    if q.id and not questIndex[q.id] then questIndex[q.id] = q end
                end
            end
        end
    end
    return questIndex[id]
end

-- Step details: the journal's prerequisite notes, filled in from the full
-- quest when the step is a quest it lists somewhere (items, maps, warning).
local function StepDet(id)
    local det = FDJ.QUEST_PREREQ_DETAILS and FDJ.QUEST_PREREQ_DETAILS[id]
    local fq = QuestByID(id)
    if not fq then return det end
    local out = {}
    for k, v in pairs(fq) do out[k] = v end
    out.map = (FDJ.QUEST_START_MAPS and FDJ.QUEST_START_MAPS[id]) or fq.startMap
    for k, v in pairs(det or {}) do out[k] = v end
    return out
end

-- Side chains the journal keeps on pages of their own (questChainPage with a
-- parentDungeon + parentBoss, e.g. "Mallet of Zul'Farrak", which summons
-- Gahz'rilla). They are prerequisites of the dungeon quest for that boss, so
-- their steps are folded into that quest's chain instead of being listed as
-- quests. sideSteps[questID] = { step, ... } (each with .det and .summon).
local sideSteps
local function SideDet(pq)
    return {
        objective = pq.objective, pickup = pq.pickup, turnin = pq.turnin, note = pq.note,
        map = pq.startMap, providedItem = pq.rewardItems and pq.rewardItems[1],
    }
end

local function EnsureSideSteps()
    if sideSteps then return end
    sideSteps = {}
    for pageName, page in pairs(FDJ.DB) do
        local parent = type(page) == "table" and page.questChainPage and page.parentDungeon and FDJ.DB[page.parentDungeon]
        local boss = parent and page.parentBoss
        if boss then
            local target
            for _, q in ipairs(parent.quests or {}) do
                if q.name == boss then target = q; break end
            end
            if not target then
                for _, q in ipairs(parent.quests or {}) do
                    if q.objective and q.objective:find(boss, 1, true) then target = q; break end
                end
            end
            if target and target.id then
                local list = sideSteps[target.id] or {}
                for _, pq in ipairs(page.quests or {}) do
                    for _, st in ipairs((FDJ.QUEST_PREREQ_CHAINS and FDJ.QUEST_PREREQ_CHAINS[pq.id]) or {}) do
                        list[#list + 1] = { id = st.id, name = st.name, summon = true, page = pageName,
                            det = StepDet(st.id) }
                    end
                    list[#list + 1] = { id = pq.id, name = pq.name, summon = true, page = pageName, det = SideDet(pq) }
                end
                sideSteps[target.id] = list
            end
        end
    end
end

-- Real prerequisites first, then side-chain steps; nil when there are none.
local function FullChain(q)
    if not q.id then return nil end
    EnsureSideSteps()
    local real = FDJ.QUEST_PREREQ_CHAINS and FDJ.QUEST_PREREQ_CHAINS[q.id]
    local side = sideSteps[q.id]
    if not real and not side then return nil end
    local out = {}
    for _, st in ipairs(real or {}) do
        out[#out + 1] = { id = st.id, name = st.name, det = StepDet(st.id) }
    end
    for _, st in ipairs(side or {}) do out[#out + 1] = st end
    return #out > 0 and out or nil
end

-- Chain status: steps done, total, the first step not done (+ in your log?),
-- and whether a real prerequisite is still open (side-chain steps such as the
-- Mallet don't stop you picking the quest up, so they never lock it).
local function ChainStatus(q)
    local chain = FullChain(q)
    if not chain then return nil end
    local nDone, nextIdx, locked = 0, nil, false
    for i, step in ipairs(chain) do
        if QuestDone(step.id) then
            nDone = nDone + 1
        else
            if not nextIdx then nextIdx = i end
            if not step.summon then locked = true end
        end
    end
    local nextStep = nextIdx and chain[nextIdx]
    return nDone, #chain, nextStep, nextIdx, nextStep and QuestInLog(nextStep.id), locked
end

-- "done" | "log" | "locked" | "available" | "low" | nil (not for this character)
-- The journal's own words for one of its text keys (translated when it has
-- them); the fallback, or the key itself, when it doesn't know the key.
local function FL(key, fallback, ...)
    if FDJ and type(FDJ.L) == "function" and type(key) == "string" then
        local ok, text = pcall(FDJ.L, key, ...)
        if ok and type(text) == "string" and text ~= "" and text ~= key then return text end
    end
    return fallback or key
end

-- One of the journal's own functions, when this version of it has it.
local function Call(name, ...)
    local fn = FDJ and FDJ[name]
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if ok then return value end
end

local function IsRepeatable(q) return q.repeatable or Call("IsRepeatableQuest", q) or false end

-- Why a quest can't be done on this character, or nil: not in WoW Forever for
-- now, not for this race, or lost (the journal's "read the warning" quests).
local function Unavailable(q)
    if Call("IsQuestRaceUnavailable", q) then
        return ("Not available to %s characters"):format(UnitRace and UnitRace("player") or "your race")
    end
    if Call("IsQuestUnavailable", q) then return "Not available in WoW Forever for now" end
    if Call("IsQuestLost", q) then return "No longer available: read the warning" end
end

local function QuestState(q)
    local faction = UnitFactionGroup("player")
    if q.faction and q.faction ~= "Both" and faction and q.faction ~= faction then
        return state and state.bothFactions and "faction" or nil
    end
    if Unavailable(q) then
        -- (the journal's own option to leave these out of the list)
        if ForeverDungeonJournalDB and ForeverDungeonJournalDB.hideUnavailableQuests then return nil end
        return "unavailable"
    end
    if FDJ.QuestCountsForCharacter and not FDJ.QuestCountsForCharacter(q) then return nil end
    -- a repeatable entry is always there: never "done"
    if q.id and not IsRepeatable(q) and QuestDone(q.id) then return "done" end
    if q.id and QuestInLog(q.id) then return "log" end
    local nDone, _, _, _, _, locked = ChainStatus(q)
    if nDone and locked then return "locked" end
    if q.requires and PlayerLevel() < q.requires then return "low" end
    return "available"
end

local STATE_LABEL = {
    done = { "Done", UI.RGB(UI.GOOD_RGB) },
    log = { "In log", UI.RGB(UI.WARN_RGB) },
    locked = { "Chain", UI.RGB(UI.BAD_RGB) },
    faction = { "Other faction", UI.RGB(UI.DIM) },
    available = { "Available", UI.RGB(INK) },
    low = { "Too low", UI.RGB(UI.DIM) },
    unavailable = { "Not available", UI.RGB(UI.DIM) },
}

-- Side-chain pages the journal adds (e.g. "Mallet of Zul'Farrak", which
-- summons Gahz'rilla): pages with questChainPage + parentDungeon. Their quests
-- are listed under the parent dungeon, tagged with the page name.
local sideChains
local function SideChainsFor(dungeonName)
    if not sideChains then
        sideChains = {}
        for pageName, page in pairs(FDJ.DB) do
            if type(page) == "table" and page.questChainPage and page.parentDungeon then
                local list = sideChains[page.parentDungeon] or {}
                list[#list + 1] = { name = pageName, page = page }
                sideChains[page.parentDungeon] = list
            end
        end
    end
    return sideChains[dungeonName]
end

-- The quests to list, how many are done, and how many count (a quest that
-- isn't available or is repeatable is listed but never counted).
local function QuestsFor(d, dungeonName)
    local out, done, total = {}, 0, 0
    local function add(q, side)
        if q.hideFromMainList then return end   -- shown inside the quest that links it
        local st = QuestState(q)
        if st then
            out[#out + 1] = { q = q, state = st, side = side }
            if st ~= "unavailable" and not IsRepeatable(q) then
                total = total + 1
                if st == "done" then done = done + 1 end
            end
        end
    end
    for _, q in ipairs(d.quests or {}) do add(q) end
    return out, done, total
end

-------------------------------------------------------------------------------
--  Party check: the game says who has a quest in their log; party members who
--  run JaseTools too answer with done / in log / not started (addon messages).
-------------------------------------------------------------------------------
local PARTY_PREFIX = "JaseQoL"
local party = {}            -- [first name] = { [questID] = "d" | "l" | "n" }
local partyAskedAt = 0
local PartyRefresh          -- set by the window (redraw after answers)
if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, PARTY_PREFIX)
end

local function FirstName(n) return n and (tostring(n):gsub("%-.*$", ""):match("^(%S+)")) end

local function PartyMembers()
    local out = {}
    if not IsInGroup or not IsInGroup() then return out end
    for i = 1, (GetNumSubgroupMembers and GetNumSubgroupMembers() or 0) do
        local unit = "party" .. i
        local name = UnitName(unit)
        if name then out[#out + 1] = { unit = unit, name = FirstName(name) } end
    end
    return out
end

local function PartySend(msg)
    if not (IsInGroup and IsInGroup() and C_ChatInfo and C_ChatInfo.SendAddonMessage) then return end
    pcall(C_ChatInfo.SendAddonMessage, PARTY_PREFIX, msg, (IsInRaid and IsInRaid()) and "RAID" or "PARTY")
end

-- "Q?" / "Q=" + comma list, split under the 255-byte message limit
local function PartySendList(tag, items)
    local buf = tag
    for _, it in ipairs(items) do
        if #buf + #it + 1 > 240 then PartySend(buf); buf = tag end
        buf = buf .. (buf == tag and "" or ",") .. it
    end
    if buf ~= tag then PartySend(buf) end
end

local QuestDone, QuestInLog = QuestDone, QuestInLog

-- state for a party member: "d" / "l" / "n", or nil when unknown; known = from JaseTools
local function PartyState(m, id)
    local t = party[m.name]
    if t and t[id] then return t[id], true end
    if m.unit and C_QuestLog and C_QuestLog.IsUnitOnQuest then
        local ok, v = pcall(C_QuestLog.IsUnitOnQuest, m.unit, id)
        if ok and v then return "l", false end
    end
    return nil, false
end

local function PartyAsk(ids)
    if #PartyMembers() == 0 then return false end
    local list = {}
    for _, id in ipairs(ids) do if id and id > 0 then list[#list + 1] = tostring(id) end end
    if #list == 0 then return false end
    partyAskedAt = GetTime()
    PartySendList("Q?", list)
    return true
end

local partyEv = CreateFrame("Frame")
partyEv:RegisterEvent("CHAT_MSG_ADDON")
partyEv:SetScript("OnEvent", function(_, _, prefix, msg, _, sender)
    if prefix ~= PARTY_PREFIX or type(msg) ~= "string" or not JQ.IsEnabled(KEY) then return end
    local who = FirstName(Ambiguate and Ambiguate(sender or "", "short") or sender)
    if not who or who == FirstName(UnitName("player")) then return end
    local tag, body = msg:sub(1, 2), msg:sub(3)
    if tag == "Q?" then
        if not (FDJ and QuestDone) then return end
        local out = {}
        for id in body:gmatch("%-?%d+") do
            id = tonumber(id)
            local st = QuestDone(id) and "d" or (QuestInLog(id) and "l" or "n")
            out[#out + 1] = id .. ":" .. st
        end
        PartySendList("Q=", out)
    elseif tag == "Q=" then
        party[who] = party[who] or {}
        for id, st in body:gmatch("(%-?%d+):(%a)") do party[who][tonumber(id)] = st end
        if PartyRefresh then PartyRefresh() end
    end
end)

local STATE_HEX = { d = UI.GOOD, l = UI.WARN, n = MUTED_HEX }
-- "Bob Sue Tim" coloured by state for one quest
local function PartyNames(id)
    local parts = {}
    for _, m in ipairs(PartyMembers()) do
        local st = PartyState(m, id)
        parts[#parts + 1] = ("|cff%s%s|r"):format(st and STATE_HEX[st] or INK_HEX, m.name)
    end
    return table.concat(parts, " ")
end

-- Quest by id across a dungeon (main list + hidden + side chains).
local function FindQuest(d, dungeonName, id)
    for _, q in ipairs(d.quests or {}) do if q.id == id then return q end end
    for _, sc in ipairs(dungeonName and SideChainsFor(dungeonName) or {}) do
        for _, q in ipairs(sc.page.quests or {}) do if q.id == id then return q end end
    end
end

-- Puts a pin on the world map (and the journal's waypoint arrow) through the
-- journal's own marker system, so pins behave exactly like the original's.
local function ShowOnMap(loc, text, questID, title, turnIn)
    if not (loc and FDJ.MapMarkers and FDJ.MapMarkers.ShowRecordedLocationOnMap) then return end
    FDJ.pendingMarkerQuestTitle = title
    FDJ.pendingMarkerQuestID = questID
    FDJ.pendingMarkerTurnIn = turnIn or nil
    JQ.Try("journal: show on map", FDJ.MapMarkers.ShowRecordedLocationOnMap, loc, text)
end

-- Lower-case search index per dungeon (names of dungeon, bosses, items, quests).
local searchIndex = {}
local function IndexFor(name)
    local idx = searchIndex[name]
    if idx then return idx end
    idx = { name:lower() }
    local d = FDJ.DB[name]
    for _, b in ipairs(d.bosses or {}) do
        -- (listHidden: on no tab, so a match there would be a match nothing shows)
        if not b.listHidden then
            idx[#idx + 1] = (b.name or ""):lower()
            for _, it in ipairs(b.loot or {}) do idx[#idx + 1] = (it[2] or ""):lower() end
            for _, it in ipairs(type(b.probableLoot) == "table" and b.probableLoot or {}) do idx[#idx + 1] = (it[2] or ""):lower() end
        end
    end
    for _, q in ipairs(d.quests or {}) do idx[#idx + 1] = (q.name or ""):lower() end
    searchIndex[name] = idx
    return idx
end

local function SearchHits(name, needle)
    if needle == "" then return 0 end
    local n = 0
    for _, s in ipairs(IndexFor(name)) do
        if s:find(needle, 1, true) then n = n + 1 end
    end
    return n
end

local function Match(s, needle)
    return needle == "" or (s or ""):lower():find(needle, 1, true) ~= nil
end

-------------------------------------------------------------------------------
--  Tooltips and item clicks
-------------------------------------------------------------------------------
local function ItemEnter(self)
    if not self.itemID then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(self.itemID)
    if self.source then
        GameTooltip:AddLine("Drops from: " .. self.source, MUTED[1], MUTED[2], MUTED[3])
    end
    -- a loot card carries the journal's item: its notes go under the tooltip
    local it = self.item
    if type(it) == "table" then
        if type(it[6]) == "string" and it[6] ~= "" then
            GameTooltip:AddLine(FL(it[6]), UI.RGB(UI.GOOD_RGB))   -- "<Random enchantment>"
        end
        if it.dropNote then GameTooltip:AddLine(FL(it.dropNote), UI.RGB(UI.WARN_RGB)) end   -- "Extremely rare drop"
        local from = (it.sourceTip and (Call("LocalizeSourceTip", it.sourceTip) or it.sourceTip))
            or (it.allTrash and FL("ALL_TRASH", "ALL Trash"))
            or (type(it[5]) == "string" and it[5] ~= "" and it[5]) or nil
        if from then GameTooltip:AddLine("From: " .. from, MUTED[1], MUTED[2], MUTED[3], true) end
        if type(it.makes) == "table" then
            local halves = {}
            for _, h in ipairs(it.makes.from or {}) do
                halves[#halves + 1] = (h[2] or "?") .. (h[3] and (" (" .. h[3] .. ")") or "")
            end
            GameTooltip:AddLine(("Makes %s%s"):format(it.makes[2] or "?",
                #halves > 0 and (": combine " .. table.concat(halves, " and ")) or ""), UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3], true)
        end
        for _, line in ipairs(type(it.tip) == "table" and it.tip or {}) do
            if type(line) == "table" then
                GameTooltip:AddDoubleLine(tostring(line[1] or ""), tostring(line[2] or ""), INK[1], INK[2], INK[3], INK[1], INK[2], INK[3])
            elseif type(line) == "string" then
                GameTooltip:AddLine(line, INK[1], INK[2], INK[3], true)
            end
        end
        if self.removed then
            GameTooltip:AddLine(FL("LOOT_NOTE_LOOT_REMOVED", "This boss's loot has been removed for now."), UI.BAD_RGB[1], UI.BAD_RGB[2], UI.BAD_RGB[3], true)
        elseif self.probable then
            GameTooltip:AddLine("Not confirmed, but a probable drop", MUTED[1], MUTED[2], MUTED[3], true)
        end
        -- loot wishlist: where it sits, or how to add it
        local wl = JQ.Wishlist
        if wl and wl.On() then
            local slot, rank, count, we = wl.Find(self.itemID)
            if slot then
                local tier = wl.Tier(we)
                GameTooltip:AddLine(("On your wishlist: pick #%d of %d for %s%s. Right-click to remove."):format(rank, count, slot,
                    tier and (", rated " .. wl.Label(we)) or ""), ACCENT[1], ACCENT[2], ACCENT[3], true)
            else
                GameTooltip:AddLine("Right-click: add to your wishlist (alerts you when it drops)", MUTED[1], MUTED[2], MUTED[3], true)
            end
        end
    end
    GameTooltip:Show()
end

local function ItemClick(self, button)
    if not self.itemID then return end
    if button == "RightButton" then
        -- a loot card: on or off the wishlist
        local wl = JQ.Wishlist
        if wl and wl.On() and type(self.item) == "table" then
            wl.Toggle({ id = self.itemID, name = self.item[2], q = self.item[4], slotText = self.item[3],
                from = (state.dungeon or "?") .. (self.source and (": " .. self.source) or "") })
            if GameTooltip:IsOwned(self) then ItemEnter(self) end
        end
        return
    end
    local _, link = GetItemInfoFn(self.itemID)
    if not link then return end
    if IsModifiedClick("CHATLINK") then
        ChatEdit_InsertLink(link)
    elseif IsModifiedClick("DRESSUP") and DressUpItemLink then
        DressUpItemLink(link)
    end
end

local function HideTip() GameTooltip:Hide() end

-------------------------------------------------------------------------------
--  Virtual list: items = { {kind=, height=, data=}, ... }. Only rows inside
--  the visible window exist; they come from per-kind pools.
-------------------------------------------------------------------------------
local function NewList(parent, kinds)
    local L = CreateFrame("Frame", nil, parent)
    L:SetClipsChildren(true)
    L.kinds = kinds
    L.items, L.offsets, L.total, L.scroll = {}, {}, 0, 0
    L.free, L.used = {}, {}

    local bar = CreateFrame("Slider", nil, L)
    bar:SetOrientation("VERTICAL")
    bar:SetWidth(6)
    bar:SetPoint("TOPRIGHT", 0, -2)
    bar:SetPoint("BOTTOMRIGHT", 0, 2)
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(UI.RGB(MUTED, 0.6))
    thumb:SetSize(4, 40)
    bar:SetThumbTexture(thumb)
    bar:SetMinMaxValues(0, 0)
    bar:SetValueStep(1)
    bar:SetObeyStepOnDrag(false)
    L.bar, L.thumb = bar, thumb

    function L:MaxScroll()
        return math.max(0, self.total - self:GetHeight())
    end

    function L:SetScroll(v, fromBar)
        v = math.max(0, math.min(v or 0, self:MaxScroll()))
        self.scroll = v
        if not fromBar then
            self.settingBar = true
            bar:SetValue(v)
            self.settingBar = nil
        end
        self:Render()
    end

    bar:SetScript("OnValueChanged", function(_, v)
        if not L.settingBar then L:SetScroll(v, true) end
    end)
    L:EnableMouseWheel(true)
    L:SetScript("OnMouseWheel", function(self, delta)
        self:SetScroll(self.scroll - delta * 70)
    end)

    function L:SetItems(items, keepScroll)
        self.items = items
        local y = 0
        for i, it in ipairs(items) do
            self.offsets[i] = y
            y = y + it.height
        end
        for i = #items + 1, #self.offsets do self.offsets[i] = nil end
        self.total = y
        local h = self:GetHeight()
        local maxS = self:MaxScroll()
        bar:SetMinMaxValues(0, maxS)
        bar:SetShown(maxS > 0)
        if h > 0 and y > 0 then thumb:SetHeight(math.max(24, h * h / y)) end
        self:SetScroll(keepScroll and self.scroll or 0)
    end

    function L:Release()
        for row in pairs(self.used) do
            row:Hide()
            row:ClearAllPoints()
            local pool = self.free[row.kind]
            pool[#pool + 1] = row
        end
        wipe(self.used)
    end

    function L:Acquire(kind)
        self.free[kind] = self.free[kind] or {}
        local pool = self.free[kind]
        local row = table.remove(pool)
        if not row then
            row = self.kinds[kind].create(self)
            row.kind = kind
        end
        self.used[row] = true
        return row
    end

    function L:Render()
        self:Release()
        local items, offs = self.items, self.offsets
        local n = #items
        if n == 0 then return end
        local top, bottom = self.scroll, self.scroll + self:GetHeight()
        -- binary search for the first row ending below the top edge
        local lo, hi = 1, n
        while lo < hi do
            local mid = math.floor((lo + hi) / 2)
            if offs[mid] + items[mid].height <= top then lo = mid + 1 else hi = mid end
        end
        local rightPad = bar:IsShown() and 10 or 0
        for i = lo, n do
            local y = offs[i]
            if y >= bottom then break end
            local it = items[i]
            local row = self:Acquire(it.kind)
            row:SetPoint("TOPLEFT", self, "TOPLEFT", 0, -(y - top))
            row:SetPoint("RIGHT", self, "RIGHT", -rightPad, 0)
            row:SetHeight(it.height)
            self.kinds[it.kind].update(row, it.data, self)
            row:Show()
        end
    end

    L:SetScript("OnSizeChanged", function(self)
        if self.onResize then self.onResize(self) else self:SetItems(self.items, true) end
    end)
    return L
end

-------------------------------------------------------------------------------
--  Row kinds
-------------------------------------------------------------------------------
local Refresh          -- forward: Refresh(what)
local SelectDungeon, SelectTab
local sideCount = {}   -- [dungeon] = { done, total, inLog }: the sidebar's quest counts, kept until the next refresh

-- The Loot wishlist module, when it is switched on (else nil).
local function Wish()
    local wl = JQ.Wishlist
    return wl ~= nil and wl.On() and wl or nil
end

-- [dungeon] = how many wishlist picks (the list picked in the Wishlist window)
-- are still to get there. Worked out once, kept until the wishlist changes,
-- your bags change or the window opens again.
local wishCounts
local function WishCount(dungeon)
    local wl = Wish()
    if not (wl and wl.Places) then return 0 end
    if not wishCounts then
        wishCounts = {}
        local ok, rows = pcall(wl.Places)
        for _, g in ipairs(ok and type(rows) == "table" and rows or {}) do
            if type(g.name) == "string" then wishCounts[g.name] = g.items end
        end
    end
    return wishCounts[dungeon] or 0
end

-- The Loot tab's "My picks" chip, while the wishlist is switched on.
local function PicksOnly()
    return state.picks and Wish() ~= nil
end

-- A list row: no plate of its own. A rule under it, the amber wash under the
-- mouse, and row.bg for the picked / open state (amber, see-through until then).
local function RowBase(L, height)
    local row = CreateFrame("Button", nil, L)
    row:SetHeight(height)
    row.bg = UI.Fill(row, UI.RGB(ACCENT, 0))
    row.hl = UI.Hover(row)
    UI.Rule(row, "BOTTOM", 0.35)    -- (faint: the section headings carry the strong rule)
    return row
end

-- Sidebar: one dungeon
local DungeonRow = {
    -- Name + level range on top; quest progress under it ("4/9 quests",
    -- "3 in log"), and a thin bar along the bottom filled by quests done.
    create = function(L)
        local row = RowBase(L, 40)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(24, 24)
        row.icon:SetPoint("LEFT", 8, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.right = UI.Text(row, 10, MUTED[1], MUTED[2], MUTED[3], "RIGHT")
        row.right:SetPoint("TOPRIGHT", -8, -6)
        row.name = UI.Text(row, 12)
        row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, 1)
        row.name:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
        -- wishlist picks still to get here (the Loot wishlist module), at the right of the quest line
        row.picks = UI.Text(row, 10, ACCENT[1], ACCENT[2], ACCENT[3], "RIGHT")
        row.picks:SetPoint("BOTTOMRIGHT", -8, 7)
        row.prog = UI.Text(row, 10, MUTED[1], MUTED[2], MUTED[3])
        row.prog:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 8, -1)
        row.prog:SetPoint("RIGHT", row.picks, "LEFT", -4, 0)
        row:SetScript("OnEnter", function(self)
            if not (self.wishN and self.wishN > 0) then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.dungeon or "", INK[1], INK[2], INK[3])
            GameTooltip:AddLine(("%d wishlist pick%s still to get here. The Loot tab's My picks button shows them."):format(
                self.wishN, self.wishN == 1 and "" or "s"), INK[1], INK[2], INK[3], true)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", HideTip)
        row.track = row:CreateTexture(nil, "ARTWORK")
        row.track:SetColorTexture(UI.RGB(UI.RULE, 1))
        row.track:SetPoint("BOTTOMLEFT", 40, 3)
        row.track:SetPoint("BOTTOMRIGHT", -8, 3)
        row.track:SetHeight(2)
        row.fill = row:CreateTexture(nil, "OVERLAY")
        row.fill:SetPoint("TOPLEFT", row.track)
        row.fill:SetPoint("BOTTOMLEFT", row.track)
        row:SetScript("OnClick", function(self) SelectDungeon(self.dungeon) end)
        return row
    end,
    update = function(row, data, L)
        row.dungeon = data.name
        -- the open dungeon is the inverted block: amber, its text in the window colour
        local sel = data.name == state.dungeon
        row.bg:SetVertexColor(UI.RGB(ACCENT, sel and 1 or 0))
        row.icon:SetTexture(data.d.icon or BOSS_ICON)
        row.name:SetText(data.name)
        UI.InvertText(row.name, sel)
        if data.hits and data.hits > 0 then
            row.right:SetText(data.hits .. " match" .. (data.hits > 1 and "es" or ""))
            UI.InvertText(row.right, sel, UI.Accent())
        else
            local lo, hi = ParseRange(data.d.level)
            row.right:SetText(data.d.level or "")
            if lo and hi then
                UI.InvertText(row.right, sel, LevelColor(math.floor((lo + hi) / 2)))
            else
                UI.InvertText(row.right, sel, UI.RGB(MUTED))
            end
        end

        local picks = WishCount(data.name)
        row.wishN = picks
        row.picks:SetText(picks > 0 and (picks .. (picks == 1 and " pick" or " picks")) or "")
        UI.InvertText(row.picks, sel, UI.Accent())
        -- (an empty count takes no room from the quest line)
        row.picks:SetWidth(picks > 0 and math.max(1, math.ceil(row.picks:GetStringWidth() or 0) + 2) or 1)

        -- Quest progress for this character (worked out once a refresh, not on every scroll).
        local count = sideCount[data.name]
        if not count then
            local list, nDone, nTotal = QuestsFor(data.d, data.name)
            local nLog = 0
            for _, e in ipairs(list) do
                if e.state == "log" then nLog = nLog + 1 end
            end
            count = { nDone, nTotal, nLog }
            sideCount[data.name] = count
        end
        local done, total, inLog = count[1], count[2], count[3]
        UI.InvertText(row.prog, sel, UI.RGB(MUTED))
        if total == 0 then
            row.prog:SetText("No quests")
            row.track:Hide(); row.fill:Hide()
        else
            local txt
            if done == total then
                txt = "|cff" .. UI.GOOD .. "All " .. total .. " quests done|r"
            else
                txt = done .. "/" .. total .. " quests"
                if inLog > 0 then txt = txt .. "  •  |cff" .. UI.WARN .. inLog .. " in log|r" end
            end
            row.prog:SetText(sel and Plain(txt) or txt)
            row.track:SetColorTexture(UI.RGB(sel and UI.BG or UI.RULE, sel and 0.3 or 1))
            row.track:Show()
            local w = (L:GetWidth() - (L.bar:IsShown() and 10 or 0)) - 48
            if done > 0 and w > 0 then
                row.fill:SetWidth(math.max(1, w * done / total))
                if sel then row.fill:SetColorTexture(UI.RGB(UI.BG, 0.9))
                elseif done == total then row.fill:SetColorTexture(UI.RGB(UI.GOOD_RGB, 0.9))
                else row.fill:SetColorTexture(UI.RGB(ACCENT, 0.9)) end
                row.fill:Show()
            else
                row.fill:Hide()
            end
        end
    end,
}

-- Content: boss row
local BossRow = {
    create = function(L)
        local row = RowBase(L, 46)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(34, 34)
        row.icon:SetPoint("LEFT", 8, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.name = UI.Text(row, 13)
        row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 10, -2)
        row.sub = UI.Text(row, 11, MUTED[1], MUTED[2], MUTED[3])
        row.sub:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 10, 2)
        row.sub:SetPoint("RIGHT", -170, 0)
        row.right = UI.Text(row, 11, MUTED[1], MUTED[2], MUTED[3], "RIGHT")
        row.right:SetPoint("RIGHT", -12, 0)
        row.right:SetWidth(150)
        -- (the name stops short of the count at the right, or of the Summon button)
        row.name:SetPoint("RIGHT", row.right, "LEFT", -8, 0)
        -- "Summon with" item (e.g. Gahz'rilla's Mallet of Zul'Farrak): tooltip,
        -- and a click opens the quest chain that gets it.
        row.summon = UI.Button(row, "", 170, 22)
        row.summon:SetPoint("RIGHT", row.right, "LEFT", -12, 0)
        row.summon:SetScript("OnEnter", ItemEnter)
        row.summon:SetScript("OnLeave", HideTip)
        row.summon:SetScript("OnClick", function(self)
            if IsModifiedClick("CHATLINK") then return ItemClick(self) end
            local sc = self.chain
            if not sc then
                ItemClick(self)
                if not IsModifiedClick() then JQ.Print("No quest chain known for this summoning item: shift-click links it.") end
                return
            end
            EnsureSideSteps()
            local target
            for qid, steps in pairs(sideSteps) do
                for _, st in ipairs(steps) do
                    if st.page == sc.page then target = qid end
                end
            end
            if target then
                state.openQuests[target] = true
                state.scrollTo = target
                SelectTab("quests")
            else
                JQ.Print("That quest chain isn't in the journal's quest list.")
            end
        end)
        row:SetScript("OnClick", function(self)
            state.boss = self.bossName
            SelectTab("loot")
        end)
        -- a name or line cut short: the whole of it
        row:SetScript("OnEnter", function(self)
            local cut = (self.name.IsTruncated and self.name:IsTruncated()) or (self.sub.IsTruncated and self.sub:IsTruncated())
            if not cut then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self.fullName or "", INK[1], INK[2], INK[3])
            if self.fullSub and self.fullSub ~= "" then GameTooltip:AddLine(self.fullSub, INK[1], INK[2], INK[3], true) end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", HideTip)
        return row
    end,
    update = function(row, data, L)
        local b = data.boss
        row.bossName = b.name
        row.icon:SetTexture(b.customIcon or (b.trash and TRASH_ICON) or BOSS_ICON)
        local tags = ""
        if b.rare then
            -- the journal's own label where it has one ("Paladin Mount Quest Boss", "0.5 Quest Event")
            local label = b.rareLabel and (Call("RareLabelText", b.rareLabel) or b.rareLabel) or "RARE"
            tags = tags .. "  |cff" .. ACCENT_HEX .. tostring(label):upper() .. "|r"
        end
        if b.optional then tags = tags .. "  |cff" .. MUTED_HEX .. "OPTIONAL|r" end
        if b.childOf then tags = tags .. "  |cff" .. MUTED_HEX .. tostring(b.childOf):upper() .. "|r" end
        if b.factionOnly then tags = tags .. "  |cff" .. UI.BAD .. b.factionOnly:upper() .. " ONLY|r" end
        row.name:SetText((b.name or "?") .. tags)
        row.fullName = (b.name or "?") .. tags
        local subs = {}
        local desc = b.description or (b.lootChest and (b.chestLabel or "Tribute Chest"))
            or (b.trash and "Drops from trash in this dungeon") or nil
        if desc then subs[#subs + 1] = desc end
        if b.lootNote then subs[#subs + 1] = "|cff" .. UI.BAD .. FL(b.lootNote) .. "|r" end   -- "Can drop 2 items"
        if type(b.questLink) == "table" and b.questLink.name then
            subs[#subs + 1] = "|cff" .. UI.WARN .. "Quest: " .. b.questLink.name .. "|r"
        end
        if type(b.spawnQuest) == "table" and b.spawnQuest.quest then
            local sq = QuestByID(b.spawnQuest.quest)
            subs[#subs + 1] = "|cff" .. UI.WARN .. "Spawns at the end of " .. (sq and sq.name or "a quest") .. "|r"
        end
        row.sub:SetText(table.concat(subs, "  •  "))
        row.fullSub = table.concat(subs, "\n")
        local n, own = 0, 0
        for _, it in ipairs(b.loot or {}) do
            n = n + 1
            if Owned(it[1]) then own = own + 1 end
        end
        row.right:SetText(n .. " items" .. (own > 0 and ("  •  |cff" .. UI.GOOD .. own .. " owned|r") or "") .. "   ›")
        if b.summonItem then
            local name = GetItemInfoFn(b.summonItem)
            if not name and b.summonChain then
                local page = FDJ.DB[b.summonChain.page]
                for _, q in ipairs(page and page.quests or {}) do
                    for _, it in ipairs(q.rewardItems or {}) do
                        if it[1] == b.summonItem then name = it[2] end
                    end
                end
            end
            name = name or "summon item"
            row.summon.itemID = b.summonItem
            row.summon.source = nil
            row.summon.chain = b.summonChain
            local have = Owned(b.summonItem)
            row.summon.text:SetText((have and "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t " or "") .. "Summon: " .. name .. (b.summonChain and "  ›" or ""))
            -- (the button gives way before the boss's name does: in a narrow
            -- window it is cut short, and its tooltip still names the item)
            local rowW = (L and L:GetWidth() or 0) - ((L and L.bar and L.bar:IsShown()) and 10 or 0)
            local room = rowW > 0 and (rowW - 52 - 174 - 190 - 8) or 240
            row.summon:SetWidth(math.max(90, math.min(240, row.summon.text:GetStringWidth() + 20, room)))
            row.summon:SetOn(have)
            row.summon:Show()
            if not b.description then
                row.sub:SetText("Summoned with " .. name)
                row.fullSub = "Summoned with " .. name
            end
            row.sub:SetPoint("RIGHT", row.summon, "LEFT", -8, 0)
            row.name:SetPoint("RIGHT", row.summon, "LEFT", -8, 0)
        else
            row.summon:Hide()
            row.sub:SetPoint("RIGHT", -170, 0)
            row.name:SetPoint("RIGHT", row.right, "LEFT", -8, 0)
        end
        -- The tags (RARE, OPTIONAL...) go down to the second line when the name
        -- and they don't fit side by side: the name is what must be read.
        if tags ~= "" then
            local rowW = (L and L:GetWidth() or 0) - ((L and L.bar and L.bar:IsShown()) and 10 or 0)
            local room = rowW - 52 - 174 - (row.summon:IsShown() and (row.summon:GetWidth() + 12) or 0)
            local need = row.name.GetUnboundedStringWidth and row.name:GetUnboundedStringWidth() or row.name:GetStringWidth()
            if rowW > 0 and (need or 0) > room then
                row.name:SetText(b.name or "?")
                local sub = row.sub:GetText() or ""
                row.sub:SetText((tags:gsub("^%s+", "")) .. (sub ~= "" and ("  •  " .. sub) or ""))
            end
        end
    end,
}

-- Content: section header (boss name over its loot)
local HeaderRow = {
    create = function(L)
        local row = CreateFrame("Frame", nil, L)
        row.text = UI.Text(row, 13, UI.Accent())
        row.text:SetPoint("BOTTOMLEFT", 4, 6)
        row.line = row:CreateTexture(nil, "ARTWORK")
        row.line:SetColorTexture(UI.RGB(MUTED, 0.8))
        row.line:SetPoint("BOTTOMLEFT", 0, 2); row.line:SetPoint("BOTTOMRIGHT", 0, 2); row.line:SetHeight(1)
        return row
    end,
    update = function(row, data)
        -- (a section heading: amber capitals)
        row.text:SetText(Caps(data.text))
    end,
}

-- Content: a row of item cards (the loot grid)
local CARD_W, CARD_GAP = 230, 6
local function MakeCard(row)
    local c = CreateFrame("Button", nil, row)
    -- (no plate: a rule under the card, the amber wash under the mouse)
    c.hl = UI.Hover(c)
    UI.Rule(c, "BOTTOM", 0.35)
    c.iconBorder = c:CreateTexture(nil, "ARTWORK", nil, 0)
    c.iconBorder:SetSize(34, 34)
    c.iconBorder:SetPoint("LEFT", 5, 0)
    c.icon = c:CreateTexture(nil, "ARTWORK", nil, 1)
    c.icon:SetPoint("TOPLEFT", c.iconBorder, 1, -1)
    c.icon:SetPoint("BOTTOMRIGHT", c.iconBorder, -1, 1)
    c.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    c.check = c:CreateTexture(nil, "OVERLAY")
    c.check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    c.check:SetSize(14, 14)
    c.check:SetPoint("BOTTOMRIGHT", c.iconBorder, 4, -4)
    c.name = UI.Text(c, 12)
    c.name:SetPoint("TOPLEFT", c.iconBorder, "TOPRIGHT", 8, -2)
    c.name:SetPoint("RIGHT", -6, 0)
    c.sub = UI.Text(c, 10, MUTED[1], MUTED[2], MUTED[3])
    c.sub:SetPoint("BOTTOMLEFT", c.iconBorder, "BOTTOMRIGHT", 8, 2)
    c.sub:SetPoint("RIGHT", -6, 0)
    c:SetScript("OnEnter", ItemEnter)
    c:SetScript("OnLeave", HideTip)
    c:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    c:SetScript("OnClick", ItemClick)
    return c
end

local CardRow = {
    create = function(L)
        local row = CreateFrame("Frame", nil, L)
        row.cards = {}
        return row
    end,
    update = function(row, data, L)
        local cols = data.cols
        local w = (L:GetWidth() - (L.bar:IsShown() and 10 or 0) - CARD_GAP * (cols - 1)) / cols
        for i = 1, math.max(cols, #row.cards) do
            local entry = data.items[i]
            local c = row.cards[i]
            if entry then
                if not c then c = MakeCard(row); row.cards[i] = c end
                local it = entry.item
                c:ClearAllPoints()
                c:SetPoint("TOPLEFT", row, "TOPLEFT", (i - 1) * (w + CARD_GAP), -2)
                c:SetSize(w, 44)
                c.itemID = it[1]
                c.item = it
                c.source = entry.boss
                c.removed, c.probable = entry.removed, entry.probable
                local r, g, b = UI.QualityColor(it[4])
                c.iconBorder:SetColorTexture(r * 0.8, g * 0.8, b * 0.8, 1)
                c.icon:SetTexture(ItemIcon(it[1]))
                -- on the wishlist: its rank in front of the name
                local wl, rank = JQ.Wishlist, nil
                local wished
                if wl and wl.On() then
                    local _, wr, _, we = wl.Find(it[1])
                    rank, wished = wr, we
                end
                c.name:SetText((wished and (wl.Tag(wished, rank) .. " ") or "") .. (it[2] or "?"))
                c.name:SetTextColor(r, g, b)
                local parts = { it[3] or "" }
                local src = (it.sourceTip and (Call("LocalizeSourceTip", it.sourceTip) or it.sourceTip))
                    or (it.allTrash and "all trash")
                    or (type(it[5]) == "string" and it[5] ~= "" and it[5]) or nil
                if src then parts[#parts + 1] = src end
                if type(it[6]) == "string" and it[6] ~= "" then parts[#parts + 1] = "|cff" .. UI.GOOD .. FL(it[6]) .. "|r" end
                if it.dropNote then parts[#parts + 1] = "|cff" .. UI.WARN .. FL(it.dropNote) .. "|r" end
                if type(it.makes) == "table" then parts[#parts + 1] = "|cff" .. UI.WARN .. "makes " .. (it.makes[2] or "?") .. "|r" end
                if entry.probable then parts[#parts + 1] = "|cff" .. MUTED_HEX .. "not confirmed|r" end
                c.sub:SetText(table.concat(parts, "  •  "))
                c.check:SetShown(entry.owned)
                c.icon:SetDesaturated(entry.removed and true or false)
                c:SetAlpha(entry.removed and 0.5 or 1)
                c:Show()
            elseif c then
                c:Hide()
            end
        end
    end,
}

-- Content: quest row (click to expand). The expanded part is a stack of
-- "lines": warning, objective, start (+ Show on map), start object / items
-- you need / items you are given (with tooltips and their own map spots),
-- turn-in (+ Show turn-in), the prerequisite chain with a tick per step and
-- the next step's details, an optional intro quest, rewards and notes.
local QUEST_H = 48
local LINE_LEFT, LABEL_W, ICON_W, MAPBTN_W = 38, 74, 20, 104
local measure

local function ItemDesc(it)
    if type(it[4]) == "string" then return it[4] end
    if type(it[5]) == "string" then return it[5] end
end

local function TextWidth(line, rowWidth)
    local w = rowWidth - LINE_LEFT - 12
    if line.label then w = w - LABEL_W end
    if line.icon or line.item or line.step then w = w - ICON_W end
    if line.map or line.action then w = w - MAPBTN_W end
    return math.max(80, w)
end

local function Measure(text, width, size)
    if not measure then
        measure = UI.Text(UIParent, size or 12)
        measure:Hide()
        measure:SetWordWrap(true)
    end
    UI.SetFont(measure, size or 12)
    measure:SetWidth(width)
    measure:SetText(text)
    return math.ceil(measure:GetStringHeight())
end

-- Colours by kind of line: its label's (a label not listed here is muted),
-- and the colour of an item's description.
local LABEL_HEX = {
    ["You need"] = UI.WARN, ["Starts from"] = UI.WARN, ["Given"] = UI.GOOD, ["Gives"] = UI.GOOD,
    ["Note"] = UI.WARN, ["Rewards"] = UI.GOOD, ["Summon"] = UI.BAD, ["Progress"] = ACCENT_HEX,
    ["Requires"] = UI.WARN, ["Later"] = UI.GOOD,
}
local DESC_HEX = { ["You need"] = UI.WARN, ["Starts from"] = UI.WARN, ["Given"] = UI.GOOD, ["Gives"] = UI.GOOD }

-- Reward item names in a rewards line become item links (quality coloured),
-- so hovering one shows its tooltip and shift-click links it in chat.
local function RewardLinks(text, items)
    if type(items) ~= "table" then return text end
    for _, it in ipairs(items) do
        local id, name = it[1], it[2]
        if id and type(name) == "string" and name ~= "" then
            local r, g, b = UI.QualityColor(it[3])
            local link = ("|cff%02x%02x%02x|Hitem:%d|h%s|h|r"):format(r * 255, g * 255, b * 255, id, name)
            local s, e = text:find(name, 1, true)
            if s then text = text:sub(1, s - 1) .. link .. text:sub(e + 1) end
        end
    end
    return text
end

-- A reward item ({id, name, quality, count}) as a link with its colour.
local function RewardItemText(it)
    local r, g, b = UI.QualityColor(it[3])
    local text = ("|cff%02x%02x%02x|Hitem:%d|h%s|h|r"):format(r * 255, g * 255, b * 255, it[1] or 0, it[2] or "?")
    if type(it[4]) == "number" and it[4] > 1 then text = text .. " x" .. it[4] end
    return text
end

-- The XP a quest gives: live from your quest log, else what the journal recorded.
local function QuestXP(q)
    if q.id and GetQuestLogRewardXP and QuestInLog(q.id) then
        local ok, xp = pcall(GetQuestLogRewardXP, q.id)
        if ok and type(xp) == "number" and xp > 0 then return xp end
    end
    local known = q.id and type(FDJ.FOREVER_QUEST_XP_FALLBACK) == "table" and FDJ.FOREVER_QUEST_XP_FALLBACK[q.id]
    return known or q.liveXPFallback
end

-- The Rewards line. The journal keeps rewards in two forms: one ready-made
-- text (rewards), or - most quests - the parts: reward items (choose one, or
-- all), items everyone also gets, XP, and a summary of money and reputation.
local function RewardText(q)
    if q.rewardSummary == nil then
        if type(q.rewards) ~= "string" or q.rewards == "" then return nil end
        local text = q.rewards:gsub("\n", "  •  ")
        return RewardLinks(text, q.rewardItems)
    end
    local parts = {}
    local function names(list)
        local out = {}
        for _, it in ipairs(type(list) == "table" and list or {}) do out[#out + 1] = RewardItemText(it) end
        return out
    end
    local items = names(q.rewardItems)
    if #items > 1 and q.rewardChoice then
        parts[#parts + 1] = "Choose one: " .. table.concat(items, " or ")
    elseif #items > 0 then
        parts[#parts + 1] = table.concat(items, ", ")
    end
    local also = names(q.additionalRewardItems)
    if #also > 0 then parts[#parts + 1] = "also " .. table.concat(also, ", ") end
    local xp = QuestXP(q)
    if type(xp) == "number" and (xp > 0 or q.showZeroXP) then
        parts[#parts + 1] = (BreakUpLargeNumbers and BreakUpLargeNumbers(xp) or tostring(xp)) .. " XP"
    end
    -- money and reputation ("7s  •  Gadgetzan +100"); an XP figure written into it is already shown
    local summary = tostring(q.rewardSummary):gsub("^%s*[%d,%.]+%s*XP%s*", ""):gsub("^\226\128\162%s*", "")
    summary = Call("LocalizeFreeText", summary) or summary
    if summary ~= "" then parts[#parts + 1] = summary end
    if #parts == 0 then return nil end
    return (q.rewardHeader and ("|cff" .. UI.WARN .. q.rewardHeader .. ":|r  ") or "") .. table.concat(parts, "  •  ")
end

-- A chain step done inside the dungeon, by the journal's own rule.
local function IsDungeonStep(det, dungeonName)
    if type(det) ~= "table" or det.dungeonStep == false then return false end
    return det.dungeonStep == true or det.startsInDungeon == true
        or Call("ObjectiveInsideDungeon", det, dungeonName)
        or (det.pickup and Call("StartsInsideDungeon", det.pickup))
        or Call("StartItemDropsIn", det, dungeonName) or false
end

-- What a quest needs in reputation: "Neutral with Timbermaw Hold", green once
-- you have it, with where you stand.
local function RepLines(q, add)
    for _, need in ipairs(type(q.repNeeds) == "table" and q.repNeeds or {}) do
        local want = need.standing or 0
        local name, standing, cur, max = need.name, nil, nil, nil
        if GetFactionInfoByID then
            local n, _, st, lo, hi, value = GetFactionInfoByID(need.faction)
            if n then name, standing = n, st end
            if lo and hi and value then cur, max = value - lo, hi - lo end
        elseif C_Reputation and C_Reputation.GetFactionDataByID then
            local f = C_Reputation.GetFactionDataByID(need.faction)
            if f then
                name, standing = f.name or name, f.reaction
                if f.currentStanding and f.currentReactionThreshold and f.nextReactionThreshold then
                    cur = f.currentStanding - f.currentReactionThreshold
                    max = f.nextReactionThreshold - f.currentReactionThreshold
                end
            end
        end
        local function label(n) return _G["FACTION_STANDING_LABEL" .. tostring(n)] or ("standing " .. tostring(n)) end
        local mine = standing and (label(standing) .. ((cur and max and max > 0) and (" %d/%d"):format(cur, max) or ""))
            or "not met them yet"
        add({ label = "Requires", text = ("|cff%s%s with %s|r  |cff" .. MUTED_HEX .. "(you: %s)|r"):format(
            (standing and standing >= want) and UI.GOOD or UI.BAD, label(want), name or "?", mine) })
    end
end

-- Open a quest on its own dungeon's page (a "Leads to" link).
local function OpenQuest(id, dungeon)
    if not dungeon then
        for name, page in pairs(FDJ.DB) do
            if type(page) == "table" and not page.questChainPage then
                for _, pq in ipairs(page.quests or {}) do
                    if pq.id == id then dungeon = name; break end
                end
            end
            if dungeon then break end
        end
    end
    if dungeon and FDJ.DB[dungeon] and dungeon ~= state.dungeon then SelectDungeon(dungeon) end
    state.openQuests[id] = true
    state.scrollTo = id
    SelectTab("quests")
end

local function LineText(line)
    if line.custom then
        return (line.text or "") .. (line.owned and "  |cff" .. UI.GOOD .. "(you have it)|r" or "")
    end
    if line.item then
        local it = line.item
        local r, g, b = UI.QualityColor(it[3])
        local s = ("|cff%02x%02x%02x%s|r"):format(r * 255, g * 255, b * 255, it[2] or "?")
        local desc = ItemDesc(it)
        if desc then s = s .. "  |cff" .. (DESC_HEX[line.label] or MUTED_HEX) .. desc .. "|r" end
        return s
    end
    return line.text or ""
end

local function QuestLines(q, dungeonName, d, rowWidth)
    local lines = {}
    local function add(l) lines[#lines + 1] = l end
    local starts = FDJ.QUEST_START_MAPS or {}

    -- A quest boss that has to be summoned first (Gahz'rilla: the Mallet).
    local help = type(q.summonHelp) == "table" and q.summonHelp
    if help then
        local have = help.item and Owned(help.item)
        add({ item = help.item and { help.item, help.itemName or "summon item", 1 } or nil,
              label = "Summon",
              text = ("|cff" .. UI.BAD .. "%s has to be summoned: use the %s at the gong by his pool.|r"):format(help.boss or "The boss", help.itemName or "summon item"),
              custom = true, owned = have })
    end
    local why = Unavailable(q)
    if why then add({ text = "|cff" .. UI.BAD .. why .. "|r" }) end
    if q.warning and q.warning ~= "" then add({ text = "|cff" .. UI.WARN .. q.warning .. "|r" }) end
    if IsRepeatable(q) then add({ text = "|cff" .. ACCENT_HEX .. "Repeatable: you can do this one again and again.|r" }) end
    RepLines(q, add)
    local prog = QuestInLog(q.id) and QuestProgress(q.id)
    if prog then add({ label = "Progress", text = prog }) end
    if q.id and FDJ.IsQuestShareable and FDJ.IsQuestShareable(q.id) then
        if FDJ.IsQuestShareableNow and FDJ.IsQuestShareableNow(q.id) then
            add({ label = "Party", text = "Share this quest with your group", mapText = "Share",
                  action = function() FDJ.ShareQuestByID(q.id) end })
        else
            add({ label = "Party", text = "|cff" .. MUTED_HEX .. "Shareable once it's in your quest log|r" })
        end
    end
    if q.objective and q.objective ~= "" then add({ text = q.objective }) end
    if q.pickup then
        add({ label = "Start", text = q.pickup, map = starts[q.id] or q.startMap, mapText = "Show on map",
              qid = q.id, title = q.name })
    end
    if q.startObject then
        local o = q.startObject
        add({ label = "Starts from", icon = o[2], text = (o[1] or "") .. (o[3] and ("  |cff" .. MUTED_HEX .. o[3] .. "|r") or "") })
    end
    if q.startItem then add({ label = "Starts from", item = q.startItem, map = q.startItem.map, mapText = "Show on map" }) end
    if q.noteItem then add({ label = "You need", item = q.noteItem, map = q.noteItemMap or q.noteItem.map, mapText = "Show on map" }) end
    if q.requiredItem then add({ label = "You need", item = q.requiredItem, map = q.requiredItem.map, mapText = "Show on map" }) end
    for _, it in ipairs(q.requiredItems or {}) do
        add({ label = "You need", item = it, map = it.map, mapText = "Show on map" })
    end
    if q.providedItem then add({ label = "Given", item = q.providedItem }) end
    if q.turnin then
        add({ label = "Turn in", text = q.turnin, map = q.turninMap, mapText = "Show turn-in",
              qid = q.id, title = q.name, turnIn = true })
    end

    -- Optional intro quest (hidden from the main list, linked from here).
    if q.noteQuestLink and q.noteQuestLink.id then
        local link = q.noteQuestLink
        local lq = FindQuest(d, dungeonName, link.id)
        add({ label = "Optional", step = true, done = QuestDone(link.id),
              text = (link.name or (lq and lq.name) or "?") ..
                  (lq and lq.pickup and ("  |cff" .. MUTED_HEX .. lq.pickup .. "|r") or ""),
              map = starts[link.id], mapText = "Show on map", qid = link.id, title = link.name })
    end

    -- Party: where each member is (whole chain when there is one)
    local members = PartyMembers()
    local chainForParty = FullChain(q)
    local at = {}   -- [step index] = { names }
    if #members > 0 then
        local ids = {}
        for _, st in ipairs(chainForParty or {}) do ids[#ids + 1] = st.id end
        ids[#ids + 1] = q.id
        local parts = {}
        for _, m in ipairs(members) do
            local where, col = nil, INK_HEX
            local allKnown = true
            for i, id in ipairs(ids) do
                local st, known = PartyState(m, id)
                if not known then allKnown = false end
                if st == "l" then
                    where, col = (#ids > 1 and ("in log, step %d of %d"):format(i, #ids) or "in log"), STATE_HEX.l
                    at[i] = at[i] or {}; table.insert(at[i], m.name)
                    break
                elseif st ~= "d" and known then
                    where, col = (#ids > 1 and ("needs step %d of %d"):format(i, #ids) or "not started"), STATE_HEX.n
                    at[i] = at[i] or {}; table.insert(at[i], m.name)
                    break
                end
            end
            if not where then
                local st = PartyState(m, q.id)
                if st == "d" then where, col = "done", STATE_HEX.d
                elseif allKnown then where, col = "done", STATE_HEX.d
                else where = "unknown (no JaseTools)" end
            end
            parts[#parts + 1] = ("|cff%s%s|r |cff" .. MUTED_HEX .. "%s|r"):format(col, m.name, where)
        end
        add({ label = "Party", text = table.concat(parts, "  •  ") })
    end

    -- Prerequisite chain: steps in order, then this quest.
    local chain = chainForParty
    if chain then
        local nDone, nextIdx = 0, nil
        for i, step in ipairs(chain) do
            if QuestDone(step.id) then nDone = nDone + 1 elseif not nextIdx then nextIdx = i end
        end
        local accentHex = UI.AccentHex()
        add({ header = true, text = ("|cff%sQUEST CHAIN|r  |cff" .. MUTED_HEX .. "%d of %d steps done|r"):format(accentHex, nDone, #chain) })
        for i, step in ipairs(chain) do
            local det = step.det
            local isNext = i == nextIdx
            local done = QuestDone(step.id)
            local inLog = not done and QuestInLog(step.id)
            local txt = i .. ". " .. (step.name or "?")
            if step.summon then txt = txt .. "  |cff" .. MUTED_HEX .. "(to summon the boss)|r" end
            if not step.summon and IsDungeonStep(det, dungeonName) then txt = txt .. "  |cff" .. MUTED_HEX .. "(done inside the dungeon)|r" end
            if at[i] then txt = txt .. "  |cff" .. ACCENT_HEX .. "<- " .. table.concat(at[i], ", ") .. "|r" end
            if isNext then
                txt = ("|cff%s%s  (%s)|r"):format(accentHex, txt, inLog and "in your log" or "next")
                local prog = inLog and QuestProgress(step.id)
                if prog then txt = txt .. "\n" .. prog end
            elseif done then
                txt = "|cff" .. MUTED_HEX .. txt .. "|r"
            end
            if isNext and det then
                if det.warning and det.warning ~= "" then txt = txt .. "\n|cff" .. UI.WARN .. det.warning .. "|r" end
                if det.objective then txt = txt .. "\n|cff" .. INK_HEX .. det.objective .. "|r" end
                if det.pickup then txt = txt .. "\n|cff" .. MUTED_HEX .. "Start:|r " .. det.pickup end
                if det.turnin then txt = txt .. "\n|cff" .. MUTED_HEX .. "Turn in:|r " .. det.turnin end
                if det.note then txt = txt .. "\n|cff" .. UI.WARN .. "Note:|r " .. det.note end
            end
            add({ step = true, done = done, inLog = inLog, text = txt,
                  map = (det and (det.map or det.hubMap)) or starts[step.id],
                  mapText = "Show on map", qid = step.id, title = step.name })
            if isNext and det then
                if det.startItem then add({ label = "Starts from", item = det.startItem, map = det.startItem.map, mapText = "Show on map" }) end
                if det.noteItem then add({ label = "You need", item = det.noteItem, map = det.noteItemMap or det.noteItem.map, mapText = "Show on map" }) end
                if det.requiredItem then add({ label = "You need", item = det.requiredItem, map = det.requiredItem.map, mapText = "Show on map" }) end
                for _, it in ipairs(det.requiredItems or {}) do
                    add({ label = "You need", item = it, map = it.map, mapText = "Show on map" })
                end
                if det.providedItem then add({ label = "Gives", item = det.providedItem }) end
                if det.turninMap then
                    add({ label = "Turn in", text = det.turnin or step.name, map = det.turninMap,
                          mapText = "Show turn-in", qid = step.id, title = step.name, turnIn = true })
                end
            end
        end
        add({ step = true, done = QuestDone(q.id), inLog = QuestInLog(q.id), text = (#chain + 1) .. ". " .. (q.name or "?") .. "  |cff" .. MUTED_HEX .. "(this quest)|r"
            .. (at[#chain + 1] and ("  |cff" .. ACCENT_HEX .. "<- " .. table.concat(at[#chain + 1], ", ") .. "|r") or "") })
    end

    local rewardText = RewardText(q)
    if rewardText then add({ label = "Rewards", text = rewardText, links = true }) end
    -- (a note that only introduces the linked optional quest is already the Optional line)
    if q.note and q.note ~= "" and not (q.noteQuestLink and q.note:match(":%s*$")) then
        add({ label = "Note", text = q.note })
    end
    -- what a follow-up quest offers later (the note says which)
    for _, it in ipairs(type(q.noteRewardItems) == "table" and q.noteRewardItems or {}) do
        add({ label = "Later", item = it, custom = true, text = RewardItemText(it), links = true })
    end
    -- the quest this one leads to, on its own dungeon's page
    local lead = type(q.leadsToQuestLink) == "table" and q.leadsToQuestLink
    if lead and lead.id and not (q.noteQuestLink and q.noteQuestLink.id) then
        add({ label = "Leads to", text = (lead.name or "the next quest") .. (lead.dungeon and ("  |cff" .. MUTED_HEX .. lead.dungeon .. "|r") or ""),
              mapText = "Open quest", action = function() OpenQuest(lead.id, lead.dungeon) end })
    end

    -- heights
    local total = 6
    for _, l in ipairs(lines) do
        local h = Measure(LineText(l), TextWidth(l, rowWidth), 12)
        if l.map or l.action then h = math.max(h, 20) end
        l.height = math.max(18, h) + (l.header and 10 or 5)
        total = total + l.height
    end
    return lines, total + 6
end

local function MakeLine(row)
    local f = CreateFrame("Button", nil, row)
    f.label = UI.Text(f, 11, MUTED[1], MUTED[2], MUTED[3])
    f.label:SetPoint("TOPLEFT", 0, -2)
    f.label:SetWidth(LABEL_W - 6)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(16, 16)
    f.text = UI.Text(f, 12)
    f.text:SetWordWrap(true)
    f.text:SetJustifyV("TOP")
    f.map = UI.Button(f, "Show on map", MAPBTN_W - 8, 20)
    f.map:SetPoint("TOPRIGHT", 0, 0)
    f.map:SetScript("OnClick", function(self)
        local l = self:GetParent().line
        if l and l.action then
            JQ.Try("journal: button", l.action)
            Refresh(nil, true)
        elseif l then
            ShowOnMap(l.map, l.title or l.text, l.qid, l.title, l.turnIn)
        end
    end)
    f:SetScript("OnEnter", function(self)
        if self.itemID then ItemEnter(self) end
    end)
    f:SetScript("OnLeave", HideTip)
    f:SetScript("OnClick", function(self)
        if self.itemID then ItemClick(self) end
    end)
    -- reward item links in the text
    if f.SetHyperlinksEnabled then f:SetHyperlinksEnabled(true) end
    f:SetScript("OnHyperlinkEnter", function(self, link)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if not pcall(GameTooltip.SetHyperlink, GameTooltip, link) then
            local id = tonumber(tostring(link):match("item:(%d+)"))
            if id then GameTooltip:SetItemByID(id) end
        end
        GameTooltip:Show()
    end)
    f:SetScript("OnHyperlinkLeave", HideTip)
    f:SetScript("OnHyperlinkClick", function(_, link)
        local id = tonumber(tostring(link):match("item:(%d+)"))
        local full = id and select(2, GetItemInfoFn(id))
        if not full then return end
        if IsModifiedClick("CHATLINK") then
            ChatEdit_InsertLink(full)
        elseif IsModifiedClick("DRESSUP") and DressUpItemLink then
            DressUpItemLink(full)
        end
    end)
    return f
end

local QuestRow = {
    create = function(L)
        local row = RowBase(L, QUEST_H)
        -- (an open quest's inverted block is its heading only: the lines under it stay readable)
        row.bg:ClearAllPoints()
        row.bg:SetPoint("TOPLEFT"); row.bg:SetPoint("TOPRIGHT"); row.bg:SetHeight(QUEST_H)
        row.dot = row:CreateTexture(nil, "ARTWORK")
        row.dot:SetSize(4, 30)
        row.dot:SetPoint("TOPLEFT", 0, -9)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("TOPLEFT", 12, -15)
        row.name = UI.Text(row, 13)
        row.name:SetPoint("TOPLEFT", LINE_LEFT, -8)
        row.name:SetPoint("RIGHT", -230, 0)
        row.sub = UI.Text(row, 11, MUTED[1], MUTED[2], MUTED[3])
        row.sub:SetPoint("TOPLEFT", LINE_LEFT, -27)
        row.sub:SetPoint("RIGHT", -230, 0)
        row.status = UI.Text(row, 11, nil, nil, nil, "RIGHT")
        row.status:SetPoint("TOPRIGHT", -12, -17)
        row.status:SetWidth(90)
        row.rewards = {}
        for i = 1, 4 do
            local r = CreateFrame("Button", nil, row)
            r:SetSize(24, 24)
            r.border = r:CreateTexture(nil, "ARTWORK", nil, 0)
            r.border:SetAllPoints()
            r.icon = r:CreateTexture(nil, "ARTWORK", nil, 1)
            r.icon:SetPoint("TOPLEFT", 1, -1); r.icon:SetPoint("BOTTOMRIGHT", -1, 1)
            r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            r:SetPoint("TOPRIGHT", row, "TOPRIGHT", -106 - (i - 1) * 28, -12)
            r:SetScript("OnEnter", ItemEnter)
            r:SetScript("OnLeave", HideTip)
            r:SetScript("OnClick", ItemClick)
            row.rewards[i] = r
        end
        row.lines = {}
        row:SetScript("OnClick", function(self)
            if not self.questID then return end
            local open = state.openQuests
            open[self.questID] = not open[self.questID] or nil
            Refresh("content", true)
        end)
        return row
    end,
    update = function(row, data)
        local q, st = data.q, data.state
        local open = data.open and true or false
        row.questID = q.id
        local lbl = STATE_LABEL[st]
        row.dot:SetColorTexture(lbl[2], lbl[3], lbl[4], st == "available" and 0.35 or 0.9)
        row.icon:SetTexture(QUEST_ICON)
        row.icon:SetDesaturated(st == "done" or st == "low" or st == "unavailable")
        local tags = ""
        if FullChain(q) then tags = tags .. "  |cff" .. ACCENT_HEX .. "CHAIN|r" end
        if q.requiredItem or q.requiredItems or q.noteItem then tags = tags .. "  |cff" .. UI.WARN .. "ITEM NEEDED|r" end
        if q.startItem or q.startObject then tags = tags .. "  |cff" .. UI.WARN .. "STARTS FROM ITEM|r" end
        if q.classOnly then tags = tags .. "  |cff" .. ACCENT_HEX .. tostring(q.classOnly):upper() .. "|r" end
        if q.profession and not q.classOnly then
            tags = tags .. "  |cff" .. ACCENT_HEX .. FL("PROF_" .. tostring(q.profession), tostring(q.profession)):upper() .. "|r"
        end
        if q.attunement and not q.classOnly and not q.profession then
            tags = tags .. "  |cff" .. ACCENT_HEX .. FL("ATTUNE_" .. tostring(q.attunement), tostring(q.attunement) .. " attunement"):upper() .. "|r"
        end
        if IsRepeatable(q) then tags = tags .. "  |cff" .. ACCENT_HEX .. "REPEATABLE|r" end
        if type(q.repNeeds) == "table" and q.repNeeds[1] then tags = tags .. "  |cff" .. UI.WARN .. "REPUTATION|r" end
        -- open: the heading is the inverted block (amber, every word in the window colour)
        row.bg:SetVertexColor(UI.RGB(ACCENT, open and 1 or 0))
        local name = (q.name or "?") .. tags
        row.name:SetText(open and Plain(name) or name)
        if st == "unavailable" then
            UI.InvertText(row.name, open, UI.RGB(UI.DIM))
        else
            UI.InvertText(row.name, open, LevelColor(q.level))
        end
        -- The line under the name is one line that can be cut short at the right,
        -- so what to do comes first: the chain step to do first, or the live
        -- progress from your quest log. Then the party, then the plain facts.
        local parts = {}
        local _, total, nextStep, nextIdx, nextInLog = ChainStatus(q)
        if st == "locked" and nextStep then
            local prog = nextInLog and QuestProgress(nextStep.id)
            parts[#parts + 1] = ("|cff" .. UI.WARN .. "Do first: %s|r"):format(nextStep.name or "?")
                .. (nextInLog and "  |cff" .. UI.WARN .. "(in log)|r" or "")
                .. (prog and ("  " .. prog) or "")
        elseif st == "log" then
            if nextStep and nextStep.summon then
                parts[#parts + 1] = ("|cff" .. UI.WARN .. "Needs: %s|r"):format(nextStep.page or nextStep.name or "?")
            end
            local prog = QuestProgress(q.id)
            if prog then parts[#parts + 1] = prog end
        elseif nextStep and nextStep.summon then
            parts[#parts + 1] = ("|cff" .. UI.WARN .. "Needs %s to summon|r"):format(nextStep.page or nextStep.name or "?")
        end
        if q.id and #PartyMembers() > 0 then parts[#parts + 1] = "Party: " .. PartyNames(q.id) end
        if q.level then parts[#parts + 1] = "Level " .. tostring(q.level) end
        -- (the level it asks for is only worth saying while you're under it)
        if type(q.requires) == "number" and PlayerLevel() < q.requires then
            parts[#parts + 1] = "|cff" .. UI.BAD .. "Requires level " .. q.requires .. "|r"
        end
        if q.faction and q.faction ~= "Both" then parts[#parts + 1] = q.faction end
        if data.side then parts[#parts + 1] = "|cff" .. MUTED_HEX .. data.side .. "|r" end
        if q.startsInDungeon then parts[#parts + 1] = "starts inside" end
        local sub = table.concat(parts, "  •  ")
        row.sub:SetText(open and Plain(sub) or sub)
        UI.InvertText(row.sub, open, UI.RGB(MUTED))
        local statusText = lbl[1]
        if st == "low" then
            statusText = "Level " .. (q.requires or "?")
        elseif st == "faction" then
            statusText = (q.faction or "?") .. " only"
        elseif st == "locked" and nextIdx then
            statusText = ("Step %d/%d"):format(nextIdx, total + 1)
        end
        row.status:SetText(statusText)
        UI.InvertText(row.status, open, lbl[2], lbl[3], lbl[4])
        local items = q.rewardItems or {}
        for i, r in ipairs(row.rewards) do
            local it = items[i]
            if it then
                r.itemID = it[1]
                r.source = nil
                r.icon:SetTexture(ItemIcon(it[1]))
                local cr, cg, cb = UI.QualityColor(it[3])
                r.border:SetColorTexture(cr * 0.8, cg * 0.8, cb * 0.8, 1)
                r:Show()
            else
                r:Hide()
            end
        end

        local lines = data.open and data.lines or {}
        local y = -QUEST_H
        for i = 1, math.max(#lines, #row.lines) do
            local l = lines[i]
            local f = row.lines[i]
            if l then
                if not f then f = MakeLine(row); row.lines[i] = f end
                f.line = l
                f:ClearAllPoints()
                f:SetPoint("TOPLEFT", row, "TOPLEFT", LINE_LEFT, y)
                f:SetPoint("RIGHT", row, "RIGHT", -12, 0)
                f:SetHeight(l.height)
                local lh = l.label and LABEL_HEX[l.label]
                f.label:SetText(l.label and (lh and ("|cff" .. lh .. l.label .. "|r") or l.label) or "")
                f.label:SetShown(l.label ~= nil)
                local x = l.label and LABEL_W or 0
                local iconTex
                if l.item then
                    iconTex = ItemIcon(l.item[1])
                    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                elseif l.step then
                    iconTex = (l.done and "Interface\\RaidFrame\\ReadyCheck-Ready")
                        or (l.inLog and "Interface\\GossipFrame\\IncompleteQuestIcon")
                        or "Interface\\RaidFrame\\ReadyCheck-Waiting"
                    f.icon:SetTexCoord(0, 1, 0, 1)
                elseif l.icon then
                    iconTex = l.icon
                    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                end
                f.icon:ClearAllPoints()
                if iconTex then
                    f.icon:SetTexture(iconTex)
                    f.icon:SetPoint("TOPLEFT", x, 0)
                    f.icon:Show()
                    x = x + ICON_W
                else
                    f.icon:Hide()
                end
                UI.SetFont(f.text, 12)
                f.text:SetTextColor(UI.RGB(INK))
                f.text:ClearAllPoints()
                f.text:SetPoint("TOPLEFT", x, -2)
                f.text:SetWidth(TextWidth(l, data.width))
                f.text:SetText(LineText(l))
                f.itemID = l.item and l.item[1] or nil
                f.source = nil
                if l.map or l.action then
                    f.map.text:SetText(l.mapText or "Show on map")
                    f.map:Show()
                else
                    f.map:Hide()
                end
                f:Show()
                y = y - l.height
            elseif f then
                f:Hide()
            end
        end
    end,
}

local EmptyRow = {
    create = function(L)
        local row = CreateFrame("Frame", nil, L)
        row.text = UI.Text(row, 12, MUTED[1], MUTED[2], MUTED[3], "CENTER")
        row.text:SetPoint("LEFT", 40, 0)
        row.text:SetPoint("RIGHT", -40, 0)
        row.text:SetWordWrap(true)
        return row
    end,
    update = function(row, data) row.text:SetText(data.text) end,
}

-------------------------------------------------------------------------------
--  Building the item lists
-------------------------------------------------------------------------------
local function Needle()
    local s = (win and win.search:GetText() or ""):lower()
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function SidebarItems()
    local needle = Needle()
    local items = {}
    for _, name in ipairs(FDJ.ORDER or {}) do
        local d = FDJ.DB[name]
        if d then
            local hits = SearchHits(name, needle)
            if needle == "" or hits > 0 then
                items[#items + 1] = { kind = "dungeon", height = 42, data = { name = name, d = d, hits = hits } }
            end
        end
    end
    if #items == 0 then
        items[1] = { kind = "empty", height = 60, data = { text = "No dungeon matches your search." } }
    end
    return items
end

local function BossItems(d, needle)
    local items = {}
    for _, b in ipairs(d.bosses or {}) do
        -- (listHidden: the journal keeps these off its boss list)
        local show = not b.listHidden and Match(b.name, needle)
        if not show and not b.listHidden then
            for _, it in ipairs(b.loot or {}) do
                if Match(it[2], needle) then show = true; break end
            end
            -- (the Loot tab lists these too, and the search counts them)
            for _, it in ipairs(type(b.probableLoot) == "table" and b.probableLoot or {}) do
                if show then break end
                if Match(it[2], needle) then show = true end
            end
        end
        if show then items[#items + 1] = { kind = "boss", height = 48, data = { boss = b } } end
    end
    return items
end

local function LootItems(d, needle, width)
    local cols = math.max(1, math.floor((width + CARD_GAP) / (CARD_W + CARD_GAP)))
    local items = {}
    -- (the My picks chip: the wishlist itself while it is lit, to ask what is on a list)
    local picksOnly = PicksOnly() and Wish() or nil
    if picksOnly and not picksOnly.Listed then picksOnly = nil end
    local function section(title, list)
        if #list == 0 then return end
        items[#items + 1] = { kind = "header", height = 38, data = { text = title .. "  (" .. #list .. ")" } }
        for i = 1, #list, cols do
            local chunk = {}
            for j = i, math.min(i + cols - 1, #list) do chunk[#chunk + 1] = list[j] end
            items[#items + 1] = { kind = "cards", height = 50, data = { items = chunk, cols = cols } }
        end
    end
    for _, b in ipairs(d.bosses or {}) do
        if not b.listHidden and (not state.boss or state.boss == b.name) then
            local function collect(loot, probable)
                local list = {}
                for _, it in ipairs(type(loot) == "table" and loot or {}) do
                    local owned = Owned(it[1])
                    local ok = Match(it[2], needle) or Match(b.name, needle)
                    if ok and state.usable and not CanUse(it[3]) then ok = false end
                    if ok and state.hideOwned and owned then ok = false end
                    if ok and picksOnly and not picksOnly.Listed(it[1]) then ok = false end
                    if ok then
                        list[#list + 1] = { item = it, boss = b.name, owned = owned,
                            probable = probable, removed = b.lootRemoved and true or nil }
                    end
                end
                return list
            end
            local list = collect(b.loot)
            -- the journal pins some drops first (Deathcharger's Reins): keep its order otherwise
            local pinned, rest = {}, {}
            for _, e in ipairs(list) do
                if type(e.item.lootFirst) == "number" then pinned[#pinned + 1] = e else rest[#rest + 1] = e end
            end
            if #pinned > 0 then
                table.sort(pinned, function(x, y) return x.item.lootFirst < y.item.lootFirst end)
                for _, e in ipairs(rest) do pinned[#pinned + 1] = e end
                list = pinned
            end
            section((b.name or "?") .. (b.lootRemoved and "  |cff" .. UI.BAD .. "loot removed for now|r" or ""), list)
            section((b.name or "?") .. "  |cff" .. MUTED_HEX .. "not confirmed, but probable|r", collect(b.probableLoot, true))
        end
    end
    return items
end

-- For the loot wishlist (its own window): every gear drop the journal knows, once each:
-- { {id, name, q, slotText, from, slot, lower}, ... }
local wishIndex
local wishInJournal = {}   -- [item id] = true: the journal lists it
local wishDrops = {}       -- [item id] = { {dn = dungeon, boss = name}, ... }
local function WishIndex()
    if wishIndex then return wishIndex end
    wishIndex = {}
    local seen = wishInJournal
    local W = JQ.Wishlist
    for _, dn in ipairs(FDJ.ORDER or {}) do
        local d = FDJ.DB[dn]
        for _, b in ipairs((d and d.bosses) or {}) do
            local function take(loot)
                for _, it in ipairs(type(loot) == "table" and loot or {}) do
                    if type(it[1]) == "number" then
                        -- every place it drops (the dungeons-by-value view)
                        wishDrops[it[1]] = wishDrops[it[1]] or {}
                        table.insert(wishDrops[it[1]], { dn = dn, boss = b.name })
                    end
                    if type(it[1]) == "number" and type(it[2]) == "string" and not seen[it[1]] then
                        seen[it[1]] = true
                        wishIndex[#wishIndex + 1] = { id = it[1], name = it[2], q = it[4], slotText = it[3],
                            from = dn .. (b.name and (": " .. b.name) or ""), slot = W.SlotOf(it[3]), lower = it[2]:lower() }
                    end
                end
            end
            take(b.loot); take(b.probableLoot)
        end
    end
    return wishIndex
end

-- The wishlist's import (a pasted Wowhead guide only has names) finds dungeon
-- drops here by name: they come with where they drop.
local wishByName
if JQ.Wishlist and JQ.Wishlist.nameLookups then
    table.insert(JQ.Wishlist.nameLookups, function(lower)
        if not FDJ then return nil end
        if not wishByName then
            wishByName = {}
            for _, e in ipairs(WishIndex()) do
                if not wishByName[e.lower] then wishByName[e.lower] = e end
            end
        end
        local e = wishByName[lower]
        return e and { id = e.id, name = e.name, q = e.q, slotText = e.slotText, from = e.from } or nil
    end)
    -- where a pick drops: every dungeon and boss that has it
    table.insert(JQ.Wishlist.dropLookups, function(id)
        if not FDJ then return nil end
        WishIndex()
        return wishDrops[id]
    end)
end


local function QuestItems(d, needle, width)
    local items = {}
    local list = QuestsFor(d, state.dungeon)
    for _, e in ipairs(list) do
        local q = e.q
        if (Match(q.name, needle) or Match(e.side, needle)) and not (state.hideDone and e.state == "done") then
            local open = state.openQuests[q.id] and true or false
            local lines, extra
            if open then lines, extra = QuestLines(q, state.dungeon, d, width) end
            items[#items + 1] = { kind = "quest", height = QUEST_H + (extra or 0) + 2,
                data = { q = q, state = e.state, open = open, lines = lines, width = width, side = e.side } }
        end
    end
    return items
end

-------------------------------------------------------------------------------
--  Window
-------------------------------------------------------------------------------
local TABS = { { key = "bosses", label = "Bosses" }, { key = "loot", label = "Loot" }, { key = "quests", label = "Quests" } }

local function UpdateHeader()
    local d = FDJ.DB[state.dungeon]
    if not d then return end
    win.hIcon:SetTexture(d.icon or BOSS_ICON)
    win.hName:SetText(state.dungeon)
    local lo, hi = ParseRange(d.level)
    local lvl = d.level and ("Level " .. d.level) or ""
    if lo and hi then
        local r, g, b = LevelColor(math.floor((lo + hi) / 2))
        lvl = ("|cff%02x%02x%02x%s|r"):format(r * 255, g * 255, b * 255, lvl)
    end
    win.hMeta:SetText(lvl .. (d.location and ("   |cff" .. MUTED_HEX .. d.location .. "|r") or ""))
    win.hDesc:SetText(d.description or "")
    win.mapBtn:SetShown(FDJ.OpenDungeonMap ~= nil)
    win.trackBtn:SetShown(FDJ.ToggleQuestTracking ~= nil)
    local tracked = false
    local cdb = ForeverDungeonJournalCharacterDB
    for _, n in ipairs((type(cdb) == "table" and type(cdb.trackedDungeons) == "table" and cdb.trackedDungeons) or {}) do
        if n == state.dungeon then tracked = true end
    end
    win.trackBtn:SetOn(tracked)
    win.trackBtn.text:SetText(tracked and "Tracking" or "Track")

    -- tab counts
    local nb, nl = 0, 0
    for _, b in ipairs(d.bosses or {}) do
        nb = nb + 1
        nl = nl + #(b.loot or {})
    end
    local quests, done, questTotal = QuestsFor(d, state.dungeon)
    -- the dungeon's figures, large, under its description
    if win.figures then
        local inLog, open = 0, 0
        for _, e in ipairs(quests or {}) do
            if e.state == "log" then inLog = inLog + 1
            elseif e.state == "available" and not IsRepeatable(e.q) then open = open + 1 end
        end
        local figs = {
            { (done or 0) .. UI.Color(MUTED_HEX, " / " .. (questTotal or 0)), "quests done" },
            { tostring(inLog), "in your log" },
            { tostring(open), "to pick up" },
        }
        if Wish() then
            local picks = WishCount(state.dungeon)
            figs[#figs + 1] = { tostring(picks), picks == 1 and "wishlist pick to get" or "wishlist picks to get" }
        end
        figs[#figs + 1] = { tostring(nb), nb == 1 and "boss" or "bosses" }
        figs[#figs + 1] = { tostring(nl), nl == 1 and "item of loot" or "items of loot" }
        win.figList = figs
        win.figures:Set(figs)
    end
    local counts = { bosses = tostring(nb), loot = tostring(nl), quests = done .. "/" .. questTotal }
    for _, t in ipairs(win.tabs) do
        -- the open tab is the inverted block: amber, its words in the window colour
        local on = t.key == state.tab
        t.text:SetText(t.label .. "  " .. (on and counts[t.key] or UI.Color(MUTED_HEX, counts[t.key])))
        t.bg:SetVertexColor(UI.RGB(ACCENT, on and 1 or 0))
        UI.InvertText(t.text, on)
    end

    -- chips for this tab
    win.chipUsable:SetShown(state.tab == "loot")
    win.chipOwned:SetShown(state.tab == "loot")
    win.chipPicks:SetShown(state.tab == "loot" and Wish() ~= nil)
    win.chipPicks:SetOn(PicksOnly())
    win.chipDone:SetShown(state.tab == "quests")
    win.chipFaction:SetShown(state.tab == "quests")
    win.chipParty:SetShown(state.tab == "quests" and #PartyMembers() > 0)
    win.chipFaction:SetOn(state.bothFactions)
    win.chipBoss:SetShown(state.tab == "loot" and state.boss ~= nil)
    win.chipUsable:SetOn(state.usable)
    win.chipOwned:SetOn(state.hideOwned)
    win.chipDone:SetOn(state.hideDone)
    if state.boss then
        -- (the x first: it still shows when a long name is cut short)
        win.chipBoss.text:SetText("×  " .. state.boss)
        win.chipBoss:SetOn(true)
    end
    win.LayoutChips()
end

local function UpdateContent(keepScroll)
    local d = FDJ.DB[state.dungeon]
    local L = win.content
    if not d then L:SetItems({}); return end
    local needle = Needle()
    -- (a search for the dungeon itself shows the whole dungeon)
    if needle ~= "" and Match(state.dungeon, needle) then needle = "" end
    local width = L:GetWidth()
    if width < 50 then width = 600 end
    local items
    if state.tab == "loot" then
        items = LootItems(d, needle, width - 12)
    elseif state.tab == "quests" then
        items = QuestItems(d, needle, width)
    else
        items = BossItems(d, needle)
    end
    if #items == 0 then
        local filtered = (state.tab == "loot" and (state.usable or state.hideOwned or state.boss or PicksOnly()))
            or (state.tab == "quests" and state.hideDone)
        local msg = (needle ~= "" and (filtered and "No match on this tab with its filters on. Switch a filter off (the lit buttons above), or try another tab."
                or "No match on this tab. Try another tab, or a dungeon in the list at the left."))
            or (state.tab == "quests" and "This dungeon has no quests to show.") or "Nothing matches these filters. Switch one off (the lit buttons above)."
        -- (in the middle of the page, as every JaseTools page says what it needs)
        items[1] = { kind = "empty", height = math.max(80, (L:GetHeight() or 0) - 8), data = { text = msg } }
    end
    L:SetItems(items, keepScroll)
    -- jump to a quest (from a boss's summon link)
    if state.scrollTo then
        for i, it in ipairs(items) do
            if it.kind == "quest" and it.data.q.id == state.scrollTo then
                L:SetScroll(L.offsets[i])
                break
            end
        end
        state.scrollTo = nil
    end
end

-- Typing in the search box takes you to the match: the first dungeon that has
-- one when the open dungeon has none, and the tab the match is on when the
-- open tab would be empty (an item: Loot, a boss: Bosses, a quest: Quests).
-- Emptying the box takes you back to the dungeon, tab and boss you were on when
-- you started typing, unless you went somewhere yourself meanwhile (a click on
-- a dungeon or a tab: then you stay where you went).
local searchFrom    -- { dungeon, tab, boss } | false (you moved: nothing to go back to) | nil (not searching)

local function GoToMatch()
    local needle = Needle()
    if needle == "" then
        local from = searchFrom
        searchFrom = nil
        if from and FDJ and FDJ.DB and FDJ.DB[from.dungeon or ""] then
            state.dungeon, state.tab, state.boss = from.dungeon, from.tab or state.tab, from.boss
        end
        return
    end
    if not (FDJ and FDJ.DB) then return end
    if searchFrom == nil then searchFrom = { dungeon = state.dungeon, tab = state.tab, boss = state.boss } end
    -- Would this tab of a dungeon list anything for the search? Asked of the
    -- lists themselves, so the answer is what the tab will really show (its
    -- filters, a boss picked on the Loot tab, quests of the other faction).
    local d
    local function has(tab)
        if tab == "loot" then return #LootItems(d, needle, 600) > 0 end
        if tab == "quests" then
            for _, e in ipairs(QuestsFor(d, state.dungeon)) do
                if (Match(e.q.name, needle) or Match(e.side, needle)) and not (state.hideDone and e.state == "done") then return true end
            end
            return false
        end
        return #BossItems(d, needle) > 0
    end
    if not (FDJ.DB[state.dungeon or ""] and SearchHits(state.dungeon, needle) > 0) then
        -- the first dungeon with a match a tab would show (else the first with any match)
        local to, first
        local wasBoss = state.boss
        state.boss = nil
        for _, name in ipairs(FDJ.ORDER or {}) do
            d = FDJ.DB[name]
            if d and SearchHits(name, needle) > 0 then
                first = first or name
                if Match(name, needle) or has("loot") or has("bosses") or has("quests") then to = name; break end
            end
        end
        to = to or first
        if not to then state.boss = wasBoss; return end
        state.dungeon = to
    end
    if Match(state.dungeon, needle) then return end   -- the dungeon itself: every tab shows
    d = FDJ.DB[state.dungeon]
    if has(state.tab) then return end
    -- the Loot tab narrowed to one boss, and the match is another boss's: every boss again
    if state.tab == "loot" and state.boss then
        state.boss = nil
        if has("loot") then return end
    end
    -- an item's name: Loot; a boss's: Bosses; a quest's: Quests
    local item, boss = false, false
    for _, b in ipairs(d.bosses or {}) do
        if not b.listHidden then
            if Match(b.name, needle) then boss = true end
            for _, it in ipairs(b.loot or {}) do
                if Match(it[2], needle) then item = true end
            end
            for _, it in ipairs(type(b.probableLoot) == "table" and b.probableLoot or {}) do
                if Match(it[2], needle) then item = true end
            end
        end
    end
    local order = (item or not boss) and { "loot", "bosses", "quests" } or { "bosses", "loot", "quests" }
    for _, tab in ipairs(order) do
        if tab ~= state.tab and has(tab) then
            state.tab = tab
            state.boss = nil
            return
        end
    end
end

function Refresh(what, keepScroll)
    if not (win and win:IsShown()) then return end
    wipe(sideCount)
    if what == nil or what == "sidebar" then win.side:SetItems(SidebarItems(), true) end
    if what == nil or what == "header" or what == "content" then UpdateHeader() end
    if what == nil or what == "content" or what == "header" then UpdateContent(keepScroll) end
end

function SelectDungeon(name)
    if not FDJ.DB[name] then return end
    if searchFrom then searchFrom = false end     -- (you chose where to be: emptying the search box leaves you there)
    state.dungeon = name
    state.boss = nil
    state.wish, state.wishAdd = nil, nil
    Refresh()
end

function SelectTab(key)
    if key == "quests" and win and win.AskParty then win.AskParty(false) end
    if searchFrom then searchFrom = false end
    state.tab = key
    if key ~= "loot" then state.boss = nil end
    Refresh("content")
end

local function OpenClassic()
    allowClassic = true
    win:Hide()
    if ForeverDungeonJournalDB then ForeverDungeonJournalDB.lastDungeon = state.dungeon end
    local f = _G.ForeverDungeonJournalFrame
    if f then f:Show() elseif _G.ForeverDungeonJournal_Toggle then _G.ForeverDungeonJournal_Toggle() end
end

local function Build()
    -- A page of the JaseTools window (its heading is the window's title line).
    win = JQ.Hub.Page("journal", "JaseQoLJournalFrame", "Dungeon Journal")

    local classic = UI.Button(win, "Classic view", 92, 20)
    classic:SetPoint("TOPRIGHT", -32, -3)
    classic:SetScript("OnClick", OpenClassic)

    -- (the search box every JaseTools page has: UI.SearchBox)
    local search = UI.SearchBox(win, "Search dungeons, bosses, items, quests", function()
        JQ.Try("journal: search", GoToMatch)
        Refresh()
    end)
    search:SetWidth(260)
    search:SetPoint("RIGHT", classic, "LEFT", -10, 0)
    win.search = search

    -- Loot wishlist module: a button for its window (the wishlist is JaseTools' own, /jwish)
    if JQ.Wishlist and JQ.Wishlist.On() then
        win.wishBtn = UI.Button(win, "Wishlist", 76, 20)
        win.wishBtn:SetPoint("RIGHT", search, "LEFT", -10, 0)
        win.wishBtn:SetScript("OnClick", function()
            if JQ.Wishlist.Open then JQ.Wishlist.Open() end
        end)
        win.wishBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText("Wishlist", INK[1], INK[2], INK[3])
            GameTooltip:AddLine("Opens your wishlist: the gear you want per slot, rated. Right-click loot here to add it; you're alerted when one drops.", INK[1], INK[2], INK[3], true)
            GameTooltip:Show()
        end)
        win.wishBtn:SetScript("OnLeave", HideTip)
        JQ.Wishlist.OnChange(function()
            wishCounts = nil
            Refresh(nil, true)
        end)
    end

    -- Sidebar
    local side = CreateFrame("Frame", nil, win)
    side:SetPoint("TOPLEFT", 8, -32)
    side:SetPoint("BOTTOMLEFT", 8, 8)
    side:SetWidth(230)
    UI.Rule(side, "RIGHT")      -- (no box: one rule between the list and the page)
    win.side = NewList(side, { dungeon = DungeonRow, empty = EmptyRow })
    win.side:SetPoint("TOPLEFT", 1, -1)
    win.side:SetPoint("BOTTOMRIGHT", -1, 1)

    -- Main area
    local main = CreateFrame("Frame", nil, win)
    main:SetPoint("TOPLEFT", side, "TOPRIGHT", 8, 0)
    main:SetPoint("BOTTOMRIGHT", -8, 8)

    -- Header
    win.hIcon = main:CreateTexture(nil, "ARTWORK")
    win.hIcon:SetSize(44, 44)
    win.hIcon:SetPoint("TOPLEFT", 14, -14)
    win.hIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    win.hName = UI.Text(main, 20)
    win.hName:SetPoint("TOPLEFT", win.hIcon, "TOPRIGHT", 12, 0)
    win.hName:SetPoint("RIGHT", main, "RIGHT", -174, 0)     -- (short of the Track and Map buttons)
    win.hMeta = UI.Text(main, 12, MUTED[1], MUTED[2], MUTED[3])
    win.hMeta:SetPoint("TOPLEFT", win.hName, "BOTTOMLEFT", 0, -5)
    win.hMeta:SetPoint("RIGHT", main, "RIGHT", -14, 0)
    win.hDesc = UI.Text(main, 12, MUTED[1], MUTED[2], MUTED[3])
    win.hDesc:SetPoint("TOPLEFT", win.hIcon, "BOTTOMLEFT", 0, -10)
    win.hDesc:SetPoint("RIGHT", main, "RIGHT", -14, 0)
    win.hDesc:SetWordWrap(true)
    win.hDesc:SetMaxLines(2)

    -- the open dungeon's figures (UpdateHeader fills them); the tabs start under them
    local FIG = 0
    if UI.Figures then
        FIG = (UI.FIGURES_H or 44) + 8
        win.figures = UI.Figures(main, 14, -100, 6, 150)
    end

    win.mapBtn = UI.Button(main, "Map", 70, 22)
    win.mapBtn:SetPoint("TOPRIGHT", -14, -14)
    win.trackBtn = UI.Button(main, "Track", 70, 22)
    win.trackBtn:SetPoint("RIGHT", win.mapBtn, "LEFT", -6, 0)
    win.trackBtn:SetScript("OnClick", function()
        if FDJ.ToggleQuestTracking then JQ.Try("journal: track quests", FDJ.ToggleQuestTracking, state.dungeon) end
        UpdateHeader()
    end)
    win.trackBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(self.on and "Stop tracking" or "Track", INK[1], INK[2], INK[3])
        if not self.on then
            GameTooltip:AddLine("Shows this dungeon's quests on your screen with your progress.", INK[1], INK[2], INK[3], true)
        end
        GameTooltip:Show()
    end)
    win.trackBtn:SetScript("OnLeave", HideTip)
    win.mapBtn:SetScript("OnClick", function()
        if FDJ.OpenDungeonMap then JQ.Try("journal: dungeon map", FDJ.OpenDungeonMap, state.dungeon) end
    end)

    -- Tabs
    local tabBar = CreateFrame("Frame", nil, main)
    tabBar:SetPoint("TOPLEFT", 8, -98 - FIG)
    tabBar:SetPoint("TOPRIGHT", -8, -98 - FIG)
    tabBar:SetHeight(30)
    UI.Rule(tabBar, "BOTTOM")
    win.tabs = {}
    local prev
    for _, t in ipairs(TABS) do
        local b = CreateFrame("Button", nil, tabBar)
        b:SetSize(96, 30)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 2, 0) else b:SetPoint("LEFT", 0, 0) end
        b.bg = UI.Fill(b, UI.RGB(ACCENT, 0))     -- (amber while it is the open tab: UpdateHeader)
        UI.Hover(b)
        b.text = UI.Text(b, 13, nil, nil, nil, "CENTER")
        b.text:SetPoint("CENTER", 0, 1)
        b.key, b.label = t.key, t.label
        b:SetScript("OnClick", function(self) SelectTab(self.key) end)
        win.tabs[#win.tabs + 1] = b
        prev = b
    end

    local function Chip(label, field)
        local c = UI.Button(tabBar, label, 110, 22)
        c:SetScript("OnClick", function()
            state[field] = not state[field]
            Refresh("content")
        end)
        return c
    end
    win.chipOwned = Chip("Hide owned", "hideOwned")
    win.chipOwned:SetPoint("RIGHT", tabBar, "RIGHT", 0, 1)
    win.chipUsable = Chip("Usable by me", "usable")
    win.chipUsable:SetPoint("RIGHT", win.chipOwned, "LEFT", -6, 0)
    -- only what is on your wishlist (any spec's list); there while the Loot wishlist module is on
    win.chipPicks = Chip("My picks", "picks")
    win.chipPicks:SetPoint("RIGHT", win.chipUsable, "LEFT", -6, 0)
    win.chipPicks:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("My picks", INK[1], INK[2], INK[3])
        GameTooltip:AddLine("Shows only the loot that is on your wishlist (/jwish), whichever spec's list it is on.", INK[1], INK[2], INK[3], true)
        GameTooltip:Show()
    end)
    win.chipPicks:SetScript("OnLeave", HideTip)
    win.chipDone = Chip("Hide done", "hideDone")
    win.chipDone:SetPoint("RIGHT", tabBar, "RIGHT", 0, 1)
    win.chipFaction = Chip("Both factions", "bothFactions")
    win.chipFaction:SetPoint("RIGHT", win.chipDone, "LEFT", -6, 0)
    win.chipParty = UI.Button(tabBar, "Party check", 100, 22)
    win.chipParty:SetPoint("RIGHT", win.chipFaction, "LEFT", -6, 0)
    win.chipParty:SetScript("OnClick", function()
        if not win.AskParty(true) then JQ.Print("You're not in a party, so there is nobody to check.") end
    end)
    win.chipParty:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Party check", INK[1], INK[2], INK[3])
        GameTooltip:AddLine("Who in your party has these quests. Names are coloured:", INK[1], INK[2], INK[3], true)
        GameTooltip:AddLine("|cff" .. UI.GOOD .. "done|r  |cff" .. UI.WARN .. "in their log|r  |cff" .. MUTED_HEX .. "not started|r  |cff" .. INK_HEX .. "unknown|r", UI.RGB(INK))
        GameTooltip:AddLine("Done and chain steps come from party members who also run JaseTools; for others the game only tells \"in their log\".", MUTED[1], MUTED[2], MUTED[3], true)
        GameTooltip:Show()
    end)
    win.chipParty:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Every quest of this dungeon and its chains, for the party check.
    function win.AskParty(force)
        if not force and GetTime() - partyAskedAt < 30 then return true end
        local d = FDJ.DB[state.dungeon]
        if not d then return false end
        local ids, seen = {}, {}
        local function add(id) if id and not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
        for _, e in ipairs(QuestsFor(d, state.dungeon)) do
            add(e.q.id)
            for _, st in ipairs(FullChain(e.q) or {}) do add(st.id) end
            if e.q.noteQuestLink then add(e.q.noteQuestLink.id) end
        end
        local ok = PartyAsk(ids)
        if ok and force then JQ.Print("Party check sent: party members with JaseTools answer in a moment.") end
        return ok
    end
    PartyRefresh = function()
        if win:IsShown() and state.tab == "quests" then Refresh("content", true) end
    end
    win.chipBoss = UI.Button(tabBar, "", 120, 22)
    win.chipBoss:SetPoint("RIGHT", win.chipUsable, "LEFT", -6, 0)
    win.chipBoss:SetScript("OnClick", function()
        state.boss = nil
        Refresh("content")
    end)
    win.chipBoss:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(state.boss or "", INK[1], INK[2], INK[3])
        GameTooltip:AddLine("Only this boss's loot is shown. Click to show every boss again.", INK[1], INK[2], INK[3], true)
        GameTooltip:Show()
    end)
    win.chipBoss:SetScript("OnLeave", HideTip)

    -- The chips sit at the right of the tab row, each as wide as its words, in
    -- the room the three tabs leave. Those that don't fit there go on a row of
    -- their own under the tabs (the list starts lower then): none is cut short.
    local TABS_W = #TABS * 96 + (#TABS - 1) * 2
    -- (the width of a label's whole text, not of what a narrow chip shows of it)
    local function TextW(fs)
        local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
        return math.ceil(w or 0)
    end
    function win.LayoutChips()
        local room = (tabBar:GetWidth() or 0)
        if room < 50 then room = 700 end
        room = room - TABS_W - 12
        local whole = room + TABS_W + 12       -- (the second row has the bar's whole width)
        local chips = {}
        for _, c in ipairs({ win.chipOwned, win.chipDone, win.chipUsable, win.chipPicks, win.chipFaction, win.chipParty, win.chipBoss }) do
            if c:IsShown() then
                c.want = math.max(56, TextW(c.text) + (c == win.chipBoss and 24 or 20))
                if c == win.chipBoss then c.want = math.min(220, c.want) end
                chips[#chips + 1] = c
            end
        end
        local x, x2, below = 0, 0, false
        for _, c in ipairs(chips) do
            c:ClearAllPoints()
            if not below and x + c.want > room then below = true end
            if below then
                local w = math.max(30, math.min(c.want, whole - x2))
                c:SetPoint("RIGHT", tabBar, "RIGHT", -x2, -27)
                c:SetWidth(w)
                x2 = x2 + w + 6
            else
                c:SetPoint("RIGHT", tabBar, "RIGHT", -x, 1)
                c:SetWidth(c.want)
                x = x + c.want + 6
            end
        end
        -- (the list starts under the second row while there is one)
        if win.content and win.chipsBelow ~= below then
            win.chipsBelow = below
            win.content:SetPoint("TOPLEFT", tabBar, "BOTTOMLEFT", 0, below and -34 or -8)
        end
    end

    -- Content list
    win.content = NewList(main, {
        boss = BossRow, header = HeaderRow, cards = CardRow, quest = QuestRow, empty = EmptyRow,
    })
    win.content:SetPoint("TOPLEFT", tabBar, "BOTTOMLEFT", 0, -8)
    win.content:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -8, 8)
    -- loot columns / quest heights depend on width: rebuild on resize
    win.content.onResize = function()
        if win.figures and win.figList then win.figures:Set(win.figList) end     -- (as many as there is room for)
        win.LayoutChips()
        UpdateContent(true)
    end

    -- Live updates while open only.
    local ev = CreateFrame("Frame", nil, win)
    local pendingEv
    ev:SetScript("OnEvent", function()
        if pendingEv then return end
        pendingEv = C_Timer.NewTimer(0.3, function()
            pendingEv = nil
            wishCounts = nil        -- (a pick just looted is no longer one to get)
            Refresh(nil, true)
        end)
    end)
    win:SetScript("OnShow", function()
        wishCounts = nil
        if state.tab == "quests" and win.AskParty then win.AskParty(false) end
        for _, e in ipairs({ "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "GROUP_ROSTER_UPDATE" }) do
            pcall(ev.RegisterEvent, ev, e)
        end
        Refresh()
    end)
    win:SetScript("OnHide", function()
        ev:UnregisterAllEvents()
        if win.search:HasFocus() then win.search:ClearFocus() end
        -- (a search doesn't outlive the window: it would open filtered next time.
        -- You stay on the page the search took you to.)
        if win.search:GetText() ~= "" then
            searchFrom = false
            win.search:SetText("")
        end
    end)
    JQ.Hub.Attach(win, "journal")
end

-- Without the ForeverDungeonJournal addon the page is still in the menu: it
-- says what it needs, in the middle, instead of not being there.
local missing
local function MissingPage()
    if not missing then
        missing = JQ.Hub.Page("journal", "JaseQoLJournalMissing", "Dungeon Journal")
        local t = UI.Text(missing, 12, MUTED[1], MUTED[2], MUTED[3], "CENTER")
        t:SetPoint("LEFT", 40, 0)
        t:SetPoint("RIGHT", -40, 0)
        t:SetWordWrap(true)
        t:SetText("This page shows the dungeons, bosses, loot and quests of the ForeverDungeonJournal addon, which isn't loaded. Install it, or switch it on in the game's AddOns list, then type /reload.")
        JQ.Hub.Attach(missing, "journal")
    end
    return missing
end

local function Toggle(show)
    if not JQ.IsEnabled(KEY) then
        if JQ.OffMessage then JQ.OffMessage(KEY) else JQ.Print("Dungeon Journal: new view is switched off. Turn it on in Settings (/jq).") end
        return
    end
    if not (FDJ and FDJ.DB) then
        -- (the page that says what is missing)
        if show == false then
            if missing and missing:IsShown() then missing:Hide() end
        else
            JQ.Hub.TogglePage("journal")
        end
        return
    end
    if show == nil then show = not (win and win:IsShown()) end
    if show then
        JQ.Hub.Show("journal")
    elseif win and win:IsShown() then
        win:Hide()
    end
end
JQ.ToggleJournalView = Toggle

-- In the JaseTools window's menu while ForeverDungeonJournal is loaded.
JQ.Hub.Register({
    key = "journal", label = "Dungeon Journal", group = "Gear", order = 20,
    enabled = function() return JQ.IsEnabled(KEY) end,
    frame = function() return win or missing end,
    open = function()
        if not (FDJ and FDJ.DB) then return MissingPage() end
        if not win then Build() end
        if not FDJ.DB[state.dungeon or ""] then
            local last = ForeverDungeonJournalDB and ForeverDungeonJournalDB.lastDungeon
            state.dungeon = (last and FDJ.DB[last] and last) or (FDJ.ORDER and FDJ.ORDER[1])
        end
        local orig = _G.ForeverDungeonJournalFrame
        if orig and orig:IsShown() and not InCombatLockdown() then orig:Hide() end
        return win
    end,
})

-------------------------------------------------------------------------------
--  Hook-up: take over the original window's opening while this is enabled.
-------------------------------------------------------------------------------
local function HookOriginal()
    local orig = _G.ForeverDungeonJournalFrame
    if not orig or orig._jqHooked then return orig ~= nil end
    orig._jqHooked = true
    orig:HookScript("OnShow", function(self)
        if allowClassic or not JQ.IsEnabled(KEY) then return end
        -- The journal window holds action buttons (target / mark the quest
        -- giver): hiding it in combat is blocked, so in combat it stays as it is.
        if InCombatLockdown() then return end
        self:Hide()
        Toggle(true)
    end)
    orig:HookScript("OnHide", function() allowClassic = false end)
    return true
end

-- For the wishlist's Where to go: is this place one of the journal's dungeons, and open its page.
JQ.JournalDungeon = {
    Has = function(name)
        return FDJ ~= nil and type(FDJ.DB) == "table" and type(name) == "string" and FDJ.DB[name] ~= nil
            and state ~= nil and JQ.IsEnabled(KEY)
    end,
    -- picks = true: on the Loot tab with My picks lit (the wishlist's Where to go)
    Open = function(name, picks)
        if not JQ.JournalDungeon.Has(name) then return false end
        JQ.Hub.Show("journal")
        if win and win:IsShown() then
            -- (a search left in the box would filter the page just asked for)
            if win.search and win.search:GetText() ~= "" then
                searchFrom = false
                win.search:SetText("")
            end
            if picks and Wish() then
                state.tab, state.picks = "loot", true
            end
            SelectDungeon(name)
        end
        return true
    end,
}

JQ.byKey[KEY].onLoad = function()
    FDJ = _G.ForeverDungeonJournal_NS
    -- (/jdj is there without the journal too: it says what is missing)
    SLASH_JASEQOLDJ1 = "/jdj"
    SlashCmdList.JASEQOLDJ = function() Toggle() end
    JQ.Slash = JQ.Slash or {}
    JQ.Slash["/jdj"] = "Dungeon Journal"
    if not (FDJ and FDJ.DB) then return end
    JaseQoLDB.journal = JaseQoLDB.journal or {}
    state = JaseQoLDB.journal
    state.tab = state.tab or "bosses"
    state.openQuests = {}     -- expanded quests: per session only
    state.boss = nil
    state.wish, state.wishAdd = nil, nil

    local boot = CreateFrame("Frame")
    boot:RegisterEvent("PLAYER_LOGIN")
    boot:SetScript("OnEvent", function()
        boot:UnregisterAllEvents()
        if HookOriginal() then return end
        local tries = 0
        local function retry()
            tries = tries + 1
            if HookOriginal() or tries > 20 then return end
            C_Timer.After(0.5, retry)
        end
        C_Timer.After(0.5, retry)
    end)
end

-- for tests
JQ._Journal = { Set = function(ns, st) FDJ, state = ns, st end, RewardText = RewardText, QuestState = QuestState,
    QuestsFor = QuestsFor, QuestLines = QuestLines, LootItems = LootItems, BossItems = BossItems, IsDungeonStep = IsDungeonStep }

JQ.byKey[KEY].onDisable = function()
    if win and win:IsShown() then win:Hide() end
    if missing and missing:IsShown() then missing:Hide() end
end
