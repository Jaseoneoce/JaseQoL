-------------------------------------------------------------------------------
--  JaseTools: buff timers
--
--  Remembers, for every character, how long was left on the buffs you watch
--  when you logged out, so you can tell which alt still has its world buffs
--  without logging in. The Buffs page (/jbuff) lists every character with a
--  column per watched buff.
--
--  The watch list is by spell ID. It starts with 22888 (Rallying Cry of the
--  Dragonslayer) and 460939; add and remove others on the page or with
--  /jbuff add <spell ID> and /jbuff remove <spell ID>.
--
--  The reading is taken every time your buffs change (not only at logout, so
--  a crash or a disconnect still leaves one), and once more as you log out.
--  Buffs can't always be read in combat: then the last reading is kept and
--  counted down.
--
--  Whether a buff's timer keeps running while you are logged out depends on
--  the server. JaseTools works it out: at login it compares what is left with
--  what was left at logout. Until it has seen that once, the page shows the
--  time as it was at logout; after that it shows the time left now.
--
--  /jbuff                    the Buffs page
--  /jbuff add <spell ID>     watch a buff
--  /jbuff remove <spell ID>  stop watching it
--  /jbuff list               the watch list, in chat
--  /jbuff here               every buff on you now, with its spell ID
--
--  JaseQoLDB.buffTimers = { ids = { spell IDs }, names = { [id] = name },
--      offline = "paused" | "ticking" (nil = not known yet), sort = { key, rev },
--      chars = { ["Name-Realm"] = { name, realm, class, at = time() of the
--          reading, out = true once logged out, buffs = { [id] = seconds left;
--          -1 = up with no timer; absent = not up } } } }
-------------------------------------------------------------------------------
local _, JQ = ...
local UI = JQ.UI
local KEY = "buffTimers"
local DEFAULT_IDS = { 22888, 460939 }
local MAX_IDS = 6          -- columns the page has room for
local NO_TIMER = -1

JQ.AddModule({
    key = KEY,
    label = "Buff timers",
    description = "Remembers how long each character had left on the buffs you watch when you logged out (/jbuff).",
    longDescription = "Remembers, for every character, how long was left on the buffs you watch when you logged out, and lists them on the Buffs page (/jbuff) so you can see which alt still has its world buffs. It starts with Rallying Cry of the Dragonslayer (22888) and 460939. Add another on the page or with /jbuff add <spell ID>; right-click a column heading or /jbuff remove <spell ID> stops watching one.",
    default = true,
})
JQ.Slash["/jbuff"] = "Buffs: time left on watched buffs, per character"

local function Plain(v) return not (issecretvalue and issecretvalue(v)) end

local function DB()
    JaseQoLDB.buffTimers = JaseQoLDB.buffTimers or {}
    local d = JaseQoLDB.buffTimers
    if type(d.ids) ~= "table" then
        d.ids = {}
        for i, id in ipairs(DEFAULT_IDS) do d.ids[i] = id end
    end
    d.names = d.names or {}
    d.icons = d.icons or {}
    d.chars = d.chars or {}
    -- v1.32.0 filed characters under their first name only: those records
    -- can't be told apart, so they go (the next login reads them again)
    if not d.fullNames then
        d.fullNames = true
        for key, c in pairs(d.chars) do
            if type(c) ~= "table" or not c.full then d.chars[key] = nil end
        end
    end
    d.sort = d.sort or {}
    return d
end

local function Realm()
    local r = GetRealmName and GetRealmName()
    if type(r) == "string" and r ~= "" and Plain(r) then return r end
    return JQ.Alts and JQ.Alts.Realm and JQ.Alts.Realm() or "?"
end

-- (the whole name, "First Last": two characters can share a first name)
local function CharKey()
    return (JQ.CharName() or "?") .. "-" .. Realm()
end

-- A spell's name, remembered once the game gives it ("Spell 460939" until then).
local function SpellName(id)
    local d = DB()
    local n
    if C_Spell and C_Spell.GetSpellName then
        local ok, v = pcall(C_Spell.GetSpellName, id)
        if ok then n = v end
    end
    if not n and GetSpellInfo then
        local ok, v = pcall(GetSpellInfo, id)
        if ok then n = v end
    end
    if type(n) == "string" and n ~= "" and Plain(n) then d.names[id] = n end
    return d.names[id] or ("Spell " .. id)
end

-- A spell's icon, remembered once the game gives it.
local function SpellIcon(id)
    local d = DB()
    local icon
    if C_Spell and C_Spell.GetSpellTexture then
        local ok, v = pcall(C_Spell.GetSpellTexture, id)
        if ok then icon = v end
    end
    if not icon and GetSpellTexture then
        local ok, v = pcall(GetSpellTexture, id)
        if ok then icon = v end
    end
    if icon and Plain(icon) and (type(icon) == "number" or type(icon) == "string") then d.icons[id] = icon end
    return d.icons[id] or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-------------------------------------------------------------------------------
--  Reading the buffs
-------------------------------------------------------------------------------
-- Seconds left from an aura's expiry time (0 = no timer). nil = the game
-- won't say (a hidden value).
local function FromExpiry(expires)
    if expires == nil or not Plain(expires) or type(expires) ~= "number" then return nil end
    if expires == 0 then return NO_TIMER end
    return math.max(1, math.floor(expires - GetTime() + 0.5))
end

-- Time left on one buff: seconds, NO_TIMER (up, no timer), 0 (not up), or nil
-- (can't tell right now).
-- Buff number i on you: name, icon, expiry time, spell ID; nil at the end of
-- the list; false when this game version has no way to list buffs, or the
-- game refused.
local function BuffAt(i)
    local AU = C_UnitAuras
    local byIndex = AU and (AU.GetBuffDataByIndex or AU.GetAuraDataByIndex)
    if byIndex then
        local ok, a = pcall(byIndex, "player", i, "HELPFUL")
        if not ok then return false end
        if a == nil then return nil end
        if not Plain(a) or type(a) ~= "table" then return false end
        return a.name, a.icon, a.expirationTime, a.spellId
    end
    if UnitBuff then
        local ok, name, icon, _, _, _, expires, _, _, _, spellId = pcall(UnitBuff, "player", i)
        if not ok then return false end
        return name, icon, expires, spellId
    end
    return false
end

-- (a name and icon seen on the buff itself are the surest ones)
local function Learnt(id, name, icon)
    local d = DB()
    if type(name) == "string" and name ~= "" and Plain(name) then d.names[id] = name end
    if icon and Plain(icon) and (type(icon) == "number" or type(icon) == "string") then d.icons[id] = icon end
end

local function ReadLeft(id)
    local AU = C_UnitAuras
    local asked = false
    -- the straight question first
    if AU and AU.GetPlayerAuraBySpellID then
        local ok, a = pcall(AU.GetPlayerAuraBySpellID, id)
        if ok then
            asked = true
            if a ~= nil then
                if not Plain(a) or type(a) ~= "table" then return nil end
                Learnt(id, a.name, a.icon)
                return FromExpiry(a.expirationTime)
            end
        end
    end
    -- That can answer "no" for a buff that is up (the game only answers it
    -- for some spells), so look through the buffs themselves: by spell ID,
    -- and by name, for a server that gives the buff a different ID.
    local want = DB().names[id]
    local unsure = false
    for i = 1, 80 do
        local name, icon, expires, spellId = BuffAt(i)
        if name == false then
            if i == 1 and not asked then return nil end
            unsure = i > 1 or unsure
            break
        end
        if name == nil then break end
        if not Plain(spellId) or not Plain(name) then
            unsure = true
        elseif spellId == id or (want and name == want) then
            Learnt(id, name, icon)
            return FromExpiry(expires)
        end
    end
    if unsure then return nil end
    return 0
end

-- Every buff on you now, for /jbuff here: { { id, name, left }, ... }
local function Here()
    local out = {}
    for i = 1, 80 do
        local name, _, expires, spellId = BuffAt(i)
        if not name then break end
        if Plain(name) and Plain(spellId) then
            out[#out + 1] = { id = spellId, name = name, left = FromExpiry(expires) }
        end
    end
    return out
end

-- (an aura the game hides can throw when looked into: that is "can't tell" too)
local function Left(id)
    local ok, left = pcall(ReadLeft, id)
    if ok then return left end
    return nil
end

-- This character's record. nil while the game doesn't know who you are yet
-- (very early in a login the name reads as "Unknown").
local function Me()
    local d = DB()
    local name = JQ.CharName()
    if not name or Realm() == "?" then return nil end
    local key = CharKey()
    local c = d.chars[key]
    if type(c) ~= "table" then
        c = { buffs = {} }
        d.chars[key] = c
    end
    c.buffs = c.buffs or {}
    c.name, c.realm, c.full = name, Realm(), true
    local _, class = UnitClass("player")
    if type(class) == "string" and Plain(class) then c.class = class end
    return c
end

-- Take a reading. A buff the game won't tell about keeps its last figure,
-- less the time gone by since.
local function Scan()
    if not JQ.IsEnabled(KEY) then return end
    local d, c = DB(), Me()
    if not c then return end
    local now = time()
    local gone = c.at and not c.out and math.max(0, now - c.at) or 0
    local buffs = {}
    for _, id in ipairs(d.ids) do
        local left = Left(id)
        if left == nil then
            left = c.buffs[id]
            if left and left > 0 then
                left = left - gone
                if left <= 0 then left = nil end
            end
        elseif left == 0 then
            left = nil
        end
        buffs[id] = left
    end
    c.buffs, c.at, c.out = buffs, now, nil
end

-- At login: does a timer run while logged out? Compare what is left now with
-- the figure from logout. Needs a buff that was up then and still is, and a
-- few minutes away, or the two answers look the same.
local AWAY_MIN, CLOSE = 180, 45
local function Learn()
    local d = DB()
    local c = d.chars[CharKey()]
    if type(c) ~= "table" or not (c.out and c.at and type(c.buffs) == "table") then return end
    local away = time() - c.at
    if away < AWAY_MIN then return end
    for _, id in ipairs(d.ids) do
        local was, now = c.buffs[id], Left(id)
        if was and was > 0 and now and now > 0 then
            if math.abs(now - was) <= CLOSE then
                d.offline = "paused"
                return
            elseif math.abs(now - (was - away)) <= CLOSE then
                d.offline = "ticking"
                return
            end
        end
    end
end

-- What to show for a character's buff: seconds left (NO_TIMER = up with no
-- timer, nil = not up), and whether that is the figure as it was at logout
-- (true) or as it stands now.
local function Shown(c, id, isMe)
    local left = type(c.buffs) == "table" and c.buffs[id] or nil
    if not left then return nil, false end
    if left == NO_TIMER then return NO_TIMER, false end
    local gone = math.max(0, time() - (c.at or time()))
    if isMe and not c.out then
        left = left - gone
    elseif DB().offline == "ticking" then
        left = left - gone
    elseif DB().offline ~= "paused" then
        return left, true
    end
    if left <= 0 then return nil, false end
    return left, false
end

local function Span(s)
    if s == NO_TIMER then return "up" end
    if s >= 3600 then return ("%dh %02dm"):format(math.floor(s / 3600), math.floor(s % 3600 / 60)) end
    if s >= 60 then return ("%dm"):format(math.floor(s / 60)) end
    return ("%ds"):format(s)
end

local function Ago(t)
    local s = math.max(0, time() - (t or time()))
    if s < 90 then return "just now" end
    if s < 3600 then return ("%dm ago"):format(math.floor(s / 60)) end
    if s < 86400 then return ("%dh ago"):format(math.floor(s / 3600)) end
    return ("%dd ago"):format(math.floor(s / 86400))
end

-------------------------------------------------------------------------------
--  The watch list
-------------------------------------------------------------------------------
local win

local function Redraw()
    if win and win:IsShown() then win:Refresh() end
end

local function Watching(id)
    for i, v in ipairs(DB().ids) do
        if v == id then return i end
    end
end

-- True, or false and why.
local function Add(id)
    id = tonumber(id)
    if not id or id < 1 or id ~= math.floor(id) then return false, "that isn't a spell ID (a whole number, such as 22888)" end
    local d = DB()
    if Watching(id) then return false, SpellName(id) .. " is already watched" end
    if #d.ids >= MAX_IDS then return false, ("the page has room for %d buffs: remove one first"):format(MAX_IDS) end
    d.ids[#d.ids + 1] = id
    if IsLoggedIn and IsLoggedIn() then Scan() end
    Redraw()
    return true
end

local function Remove(id)
    id = tonumber(id)
    local at = id and Watching(id)
    if not at then return false, "that spell ID isn't on the watch list" end
    local d = DB()
    table.remove(d.ids, at)
    for _, c in pairs(d.chars) do
        if type(c) == "table" and type(c.buffs) == "table" then c.buffs[id] = nil end
    end
    if d.sort.key == id then d.sort.key, d.sort.rev = nil, nil end
    Redraw()
    return true
end

-------------------------------------------------------------------------------
--  The page
-------------------------------------------------------------------------------
local ROW_H, NAME_W, SEEN_W = 24, 150, 90
local IR, IG, IB = UI.RGB(UI.INK)
local MR, MG, MB = UI.RGB(UI.MUTED)

local function ColW()
    local n = math.max(1, #DB().ids)
    local room = (win and win.head and win.head:GetWidth() or 0) - NAME_W - SEEN_W - 40
    if not room or room <= 0 then room = 420 end
    return math.max(60, math.min(130, math.floor(room / n)))
end

local function Rows()
    local d = DB()
    local mine = CharKey()
    local rows = {}
    for key, c in pairs(d.chars) do
        if type(c) == "table" then
            local row = { key = key, c = c, isMe = key == mine, name = c.name or key, left = {}, old = {} }
            local any = false
            for _, id in ipairs(d.ids) do
                row.left[id], row.old[id] = Shown(c, id, row.isMe)
                if row.left[id] then any = true end
            end
            row.any = any
            rows[#rows + 1] = row
        end
    end
    -- the list's own order: this character, then those with a buff up, then by name
    table.sort(rows, function(a, b)
        if a.isMe ~= b.isMe then return a.isMe end
        if a.any ~= b.any then return a.any end
        return a.name:lower() < b.name:lower()
    end)
    UI.SortBy(rows, d.sort, function(r, key)
        if key == "name" then return r.name end
        if key == "seen" then return r.isMe and time() or (r.c.at or 0) end
        local left = r.left[key]
        if left == NO_TIMER then return 1e9 end
        return left
    end)
    return rows
end

local function Note()
    local off = DB().offline
    if off == "paused" then return "Timers stop while a character is logged out, so each figure is what it will have at its next login." end
    if off == "ticking" then return "Timers keep running while a character is logged out: each figure is what is left now." end
    return "Not known yet whether timers run while logged out, so each figure is as it was at logout. JaseTools works it out the next time you log in on a character whose buff is still up."
end

local function Build()
    local d = DB()
    win = JQ.Hub.Page("buffs", "JaseQoLBuffs", "Buffs")

    win.note = UI.Text(win, 11, MR, MG, MB, "LEFT")
    win.note:SetPoint("TOPLEFT", 12, -30)
    win.note:SetPoint("RIGHT", -12, 0)
    win.note:SetWordWrap(true)

    -- add a buff by spell ID
    win.box = UI.SearchBox(win, "Spell ID", function() end)
    win.box:SetPoint("TOPLEFT", 12, -64)
    win.box:SetWidth(110)
    win.add = UI.Button(win, "Watch this buff", 110, 22)
    win.add:SetPoint("LEFT", win.box, "RIGHT", 6, 0)
    local function AddFromBox()
        local text = strtrim(win.box:GetText() or "")
        if text == "" then return end
        local ok, why = Add(text)
        if ok then
            win.box:SetText("")
            win.box:ClearFocus()
        else
            JQ.Print("Buffs: " .. why .. ".")
        end
    end
    win.add:SetScript("OnClick", AddFromBox)
    win.box:SetScript("OnEnterPressed", AddFromBox)
    win.hint = UI.Text(win, 10, MR, MG, MB, "LEFT")
    win.hint:SetPoint("LEFT", win.add, "RIGHT", 10, 0)
    win.hint:SetText("Right-click a buff's heading to stop watching it.")

    -- column headings: each sorts the list on click
    local head = CreateFrame("Frame", nil, win)
    head:SetPoint("TOPLEFT", 12, -96)
    head:SetPoint("TOPRIGHT", -12, -96)
    head:SetHeight(16)
    win.head = head
    local function Sorted()
        for _, h in ipairs(win.heads) do h:Update() end
        win.list.offset = 0
        win:Refresh()
    end
    win.Sorted = Sorted
    win.hName = UI.SortHeading(head, "Character", "name", d.sort, Sorted)
    win.hName:SetPoint("LEFT", 8, 0)
    win.hName:SetWidth(NAME_W)
    win.hSeen = UI.SortHeading(head, "Read", "seen", d.sort, Sorted, "RIGHT")
    win.hSeen:SetPoint("RIGHT", -14, 0)
    win.hSeen:SetWidth(SEEN_W)
    win.buffHeads = {}
    win.heads = { win.hName, win.hSeen }

    local panel = UI.Panel(win)
    panel:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
    panel:SetPoint("BOTTOMRIGHT", -10, 10)
    UI.Rule(panel, "TOP", 1, "ARTWORK"):SetColorTexture(UI.RGB(UI.MUTED, 0.8))

    win.empty = UI.Text(panel, 12, MR, MG, MB, "CENTER")
    win.empty:SetPoint("LEFT", 40, 0)
    win.empty:SetPoint("RIGHT", -40, 0)
    win.empty:SetWordWrap(true)
    win.empty:Hide()

    win.list = UI.List(panel, ROW_H, function(L)
        local row = CreateFrame("Button", nil, L)
        UI.Hover(row)
        row.name = UI.Text(row, 12)
        row.name:SetPoint("LEFT", 8, 0)
        row.name:SetWidth(NAME_W)
        if row.name.SetWordWrap then row.name:SetWordWrap(false) end
        row.seen = UI.Text(row, 11, MR, MG, MB, "RIGHT")
        row.seen:SetPoint("RIGHT", -4, 0)
        row.seen:SetWidth(SEEN_W)
        row.cols = {}
        row:SetScript("OnEnter", function(self)
            local r = self.data
            if not r then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(("|cff%s%s|r"):format(UI.ClassHex(r.c.class), r.name), IR, IG, IB)
            for _, id in ipairs(DB().ids) do
                local left = r.left[id]
                local text = left and Span(left) or "not up"
                if left and r.old[id] then text = text .. " at logout" end
                GameTooltip:AddDoubleLine(SpellName(id), text, MR, MG, MB, IR, IG, IB)
            end
            GameTooltip:AddLine(r.isMe and "This character: read as you play." or ("Logged out " .. Ago(r.c.at) .. "."), MR, MG, MB, true)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", UI.HideTip)
        return row
    end, function(row, r)
        row.data = r
        row.name:SetText(("|cff%s%s|r"):format(UI.ClassHex(r.c.class), r.name))
        row.seen:SetText(r.isMe and "now" or Ago(r.c.at))
        local ids, w = DB().ids, win.colW or 100
        for i, id in ipairs(ids) do
            local fs = row.cols[i]
            if not fs then
                fs = UI.Text(row, 12, IR, IG, IB, "LEFT")
                if fs.SetWordWrap then fs:SetWordWrap(false) end
                row.cols[i] = fs
            end
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", NAME_W + 18 + (i - 1) * w, 0)
            fs:SetWidth(w - 8)
            local left = r.left[id]
            if not left then
                fs:SetText("|cff" .. UI.MUTED_HEX .. "-|r")
            elseif left ~= NO_TIMER and left < 600 then
                fs:SetText(UI.Color(UI.WARN, Span(left)))
            else
                fs:SetText(Span(left))
            end
            fs:Show()
        end
        for i = #ids + 1, #row.cols do row.cols[i]:Hide() end
    end)
    win.list:SetAllPoints(panel)

    function win:Refresh()
        if not self:IsShown() then return end
        local ids = DB().ids
        self.note:SetText(Note())
        self.colW = ColW()
        -- a heading per watched buff (made as they are needed; a heading keeps
        -- its own column number and looks its spell up each time)
        self.heads = { self.hName }
        for i, id in ipairs(ids) do
            local h = self.buffHeads[i]
            if not h or h.key ~= id then
                if h then h:Hide() end
                h = UI.SortHeading(self.head, SpellName(id), id, DB().sort, self.Sorted)
                h:RegisterForClicks("LeftButtonUp", "RightButtonUp")
                local sortClick = h:GetScript("OnClick")
                h:SetScript("OnClick", function(me, button)
                    if button == "RightButton" then
                        JQ.Print(("Buffs: no longer watching %s (%d)."):format(SpellName(me.key), me.key))
                        Remove(me.key)
                    else
                        sortClick(me, button)
                    end
                end)
                -- the buff's icon before its name, and the game's own tooltip for it
                h.icon = h:CreateTexture(nil, "ARTWORK")
                h.icon:SetSize(14, 14)
                h.icon:SetPoint("RIGHT", h, "LEFT", -3, 0)
                h.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                h:SetScript("OnEnter", function(me)
                    GameTooltip:SetOwner(me, "ANCHOR_TOP")
                    local shown = GameTooltip.SetSpellByID and pcall(GameTooltip.SetSpellByID, GameTooltip, me.key)
                    if not shown or (GameTooltip.NumLines and (GameTooltip:NumLines() or 0) == 0) then
                        GameTooltip:SetText(SpellName(me.key), IR, IG, IB)
                    end
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine(("Spell ID %d"):format(me.key), MR, MG, MB)
                    GameTooltip:AddLine("Click to sort by it. Right-click to stop watching it.", MR, MG, MB, true)
                    GameTooltip:Show()
                end)
                self.buffHeads[i] = h
            end
            h.label = SpellName(id)
            h.icon:SetTexture(SpellIcon(id))
            h:ClearAllPoints()
            h:SetPoint("LEFT", NAME_W + 18 + 17 + (i - 1) * self.colW, 0)
            h:SetWidth(self.colW - 8 - 17)
            h:Show()
            h:Update()
            self.heads[#self.heads + 1] = h
        end
        for i = #ids + 1, #self.buffHeads do self.buffHeads[i]:Hide() end
        self.heads[#self.heads + 1] = self.hSeen
        local rows = Rows()
        self.empty:SetShown(#rows == 0 or #ids == 0)
        if #ids == 0 then
            self.empty:SetText("No buffs watched. Type a spell ID above and press Watch this buff.")
        elseif #rows == 0 then
            self.empty:SetText("Nothing read yet.")
        end
        self.list:SetItems(rows, true)
    end

    -- the figures count down while the page is open
    local ticker
    win:SetScript("OnShow", function(self)
        if JQ.IsEnabled(KEY) and not leaving and not (InCombatLockdown and InCombatLockdown()) then JQ.Try("buff timers", Scan) end
        self:Refresh()
        if not ticker then ticker = C_Timer.NewTicker(10, function() JQ.Try("buffs page", Redraw) end) end
    end)
    win:SetScript("OnHide", function()
        if ticker then ticker:Cancel(); ticker = nil end
    end)
    JQ.Hub.Attach(win, "buffs")
end

JQ.Hub.Register({
    key = "buffs", label = "Buffs", group = "Alts", order = 40,
    enabled = function() return JQ.IsEnabled(KEY) end,
    frame = function() return win end,
    open = function()
        if not JQ.IsEnabled(KEY) then return end
        if not win then Build() end
        return win
    end,
})

-------------------------------------------------------------------------------
--  Events
-------------------------------------------------------------------------------
local ev = CreateFrame("Frame")
local queued
local leaving   -- on the way out (a loading screen or a logout): buffs can read as gone, so nothing is read

local function ScanSoon()
    if queued then return end
    queued = true
    C_Timer.After(0.5, function()
        queued = false
        if leaving then return end
        JQ.Try("buff timers", Scan)
        JQ.Try("buffs page", Redraw)
    end)
end

ev:SetScript("OnEvent", function(_, event, unit)
    if event == "PLAYER_LOGOUT" then
        -- The last reading, counted down to now and marked as the one from
        -- logout. Not read again here: by now the game can say every buff
        -- is gone, which would wipe the figures.
        JQ.Try("buff timers (logging out)", function()
            local c = Me()
            if not (c and c.at) then return end
            local now = time()
            local gone = c.out and 0 or math.max(0, now - c.at)
            for id, left in pairs(c.buffs) do
                if left > 0 then
                    left = left - gone
                    c.buffs[id] = left > 0 and left or nil
                end
            end
            c.at, c.out = now, true
        end)
    elseif event == "PLAYER_LEAVING_WORLD" then
        leaving = true
    elseif event == "PLAYER_ENTERING_WORLD" then
        leaving = false
        -- (before the first reading replaces the one from logout)
        JQ.Try("buff timers (login)", Learn)
        ScanSoon()
    elseif event == "UNIT_AURA" then
        if unit == "player" then ScanSoon() end
    else
        ScanSoon()
    end
end)

local EVENTS = { "PLAYER_ENTERING_WORLD", "PLAYER_LEAVING_WORLD", "PLAYER_LOGOUT", "UNIT_AURA", "PLAYER_REGEN_ENABLED" }

local function Enable()
    for _, e in ipairs(EVENTS) do pcall(ev.RegisterEvent, ev, e) end
    if IsLoggedIn and IsLoggedIn() then ScanSoon() end
end

local function Disable()
    ev:UnregisterAllEvents()
    if win then win:Hide() end
end

JQ.byKey[KEY].onLoad = function(on) if on then Enable() end end
JQ.byKey[KEY].onEnable = Enable
JQ.byKey[KEY].onDisable = Disable

SLASH_JASEQOLBUFF1 = "/jbuff"
SlashCmdList.JASEQOLBUFF = function(msg)
    if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return end
    local cmd, arg = strtrim(msg or ""):lower():match("^(%S*)%s*(.-)$")
    if cmd == "add" or cmd == "remove" then
        local id = tonumber(arg)
        local ok, why = (cmd == "add" and Add or Remove)(arg)
        if ok then
            JQ.Print(("Buffs: %s %s (%d)."):format(cmd == "add" and "now watching" or "no longer watching", SpellName(id), id))
        else
            JQ.Print("Buffs: " .. why .. ".")
        end
    elseif cmd == "here" then
        -- every buff on you with its spell ID: the number to give /jbuff add
        local out = {}
        for _, b in ipairs(Here()) do
            out[#out + 1] = ("%s (%d)%s"):format(b.name, b.id, b.left and b.left > 0 and (" " .. Span(b.left)) or "")
        end
        JQ.Print("Buffs on you: " .. (#out > 0 and table.concat(out, ", ") or "none that the game will show") .. ".")
    elseif cmd == "list" then
        local out = {}
        for _, id in ipairs(DB().ids) do out[#out + 1] = ("%s (%d)"):format(SpellName(id), id) end
        JQ.Print("Buffs watched: " .. (#out > 0 and table.concat(out, ", ") or "none") .. ".")
    else
        JQ.Hub.TogglePage("buffs")
    end
end

-- for tests
JQ._BuffTimers = { Scan = Scan, Learn = Learn, Shown = Shown, Rows = Rows, Add = Add, Remove = Remove, Span = Span, NO_TIMER = NO_TIMER }
