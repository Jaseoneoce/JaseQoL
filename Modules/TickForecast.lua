-------------------------------------------------------------------------------
--  JaseTools: HoT and DoT forecast  (on EllesmereUI's health bars)
--
--  Shows what your own heals and damage over time still have left to do, drawn
--  on the health bar the way EllesmereUI draws shields:
--
--    DoT  a striped section over the END of the mob's current health, as wide
--         as the damage your DoTs still have to deal. When the section covers
--         all the health that is left, a skull shows: the DoTs finish it off.
--    HoT  a striped section over the missing health next to current health, as
--         wide as the healing your HoTs still have to do.
--
--  Drawn on EllesmereUI's player / target / focus / pet frames, its raid and
--  party frames and its nameplates. Each has its own switch.
--
--  How it works on this client (no combat log; health, auras and hit amounts
--  are hidden from addons in combat):
--    * Only YOUR casts are tracked. UNIT_SPELLCAST_SENT names the target,
--      UNIT_SPELLCAST_SUCCEEDED starts the effect.
--    * The amount and duration are read from the spell's own description
--      ("... 120 damage over 15 sec", "... 200 over 12 sec"). The game's
--      description is in the client's language; only English is understood.
--    * The section is a StatusBar over 0..max health, anchored to the edge of
--      EllesmereUI's health fill. The bar widget does the sum with the hidden
--      health; no Lua code ever compares or adds a hidden number. The skull is
--      a very long bar over 0..current health whose end is only visible when
--      the damage left is at least the health left.
--    * An effect ends when its time is up, when you recast it, when the unit
--      is seen dead, or (DoTs) when you leave combat or the cast is seen to
--      miss. A dispel or a cancelled HoT is NOT seen: the section stays until
--      the time is up.
--    * When a tick's size can be read (out of combat, not in a group) it is
--      compared with the description and the difference remembered per spell.
--
--  /jtick test    a 12 second sample DoT on your target and HoT on you
--  /jtick list    what is being tracked now
--  /jtick reset   forget the learned tick sizes
--
--  EllesmereUI's files and settings are never changed: the sections are extra
--  frames laid over its health bars and are hidden when this is switched off.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "tickForecast"

JQ.AddModule({
    key = KEY,
    label = "HoT and DoT forecast",
    description = "Marks on the health bar what your HoTs and DoTs still have left to do. Needs EllesmereUI.",
    longDescription = "Draws a striped section on EllesmereUI's health bars for what your own heals and damage over time still have left: DoT damage over the end of the mob's health (with a skull when the DoTs will finish it off), HoT healing over the missing health. Only your own casts are tracked, amounts come from the spell's description, and a dispel is not seen. /jtick test shows a sample.",
    default = true,
    onEnable = function() JQ.TickForecast.Enable() end,
    onDisable = function() JQ.TickForecast.Disable() end,
    onLoad = function(enabled) if enabled then JQ.TickForecast.Enable() end end,
})
local SUB = {
    { "tickHots", "Show HoTs", "The healing your heals over time still have to do, over the missing health." },
    { "tickDots", "Show DoTs", "The damage your damage over time still has to deal, over the end of the health." },
    { "tickSkull", "Skull when DoTs will kill", "A skull at the empty end of the health bar when your DoTs have enough damage left to finish the mob off." },
    { "tickUnitFrames", "On unit frames", "Draw on EllesmereUI's player, target, focus and pet frames." },
    { "tickGroupFrames", "On raid and party frames", "Draw on EllesmereUI's raid and party frames." },
    { "tickNameplates", "On nameplates", "Draw on EllesmereUI's nameplates." },
}
for _, s in ipairs(SUB) do
    JQ.AddModule({ key = s[1], label = s[2], description = s[3], default = true, needs = KEY,
        onEnable = function() JQ.TickForecast.Refresh() end,
        onDisable = function() JQ.TickForecast.Refresh() end })
end

local TF = {}
JQ.TickForecast = TF

local GetTime, floor, max, min, pairs, ipairs, type, pcall = GetTime, math.floor, math.max, math.min, pairs, ipairs, type, pcall
local issecret = issecretvalue

-- v when addon code may read it, else nil (hidden values can't be compared or
-- used as table keys).
local function Plain(v)
    if v == nil then return nil end
    if issecret and issecret(v) then return nil end
    return v
end
local function PlainCall(fn, ...)
    if not fn then return nil end
    local ok, v = pcall(fn, ...)
    if not ok then return nil end
    return Plain(v)
end

-------------------------------------------------------------------------------
--  Reading a spell: is it a DoT or a HoT, how much, how long
-------------------------------------------------------------------------------
-- Seconds between ticks where it isn't 3.
local INTERVAL = {
    ["Insect Swarm"] = 2, ["Curse of Agony"] = 2, ["Bane of Agony"] = 2, ["Fireball"] = 2, ["Holy Fire"] = 2,
    ["Rip"] = 2, ["Rupture"] = 2, ["Wild Growth"] = 1,
}
-- Ticks that aren't all the same size (weights per tick).
local AGONY = { 0.5, 0.5, 0.5, 0.5, 1, 1, 1, 1, 1.5, 1.5, 1.5, 1.5 }
local SHAPE = { ["Curse of Agony"] = AGONY, ["Bane of Agony"] = AGONY }
-- Ground effects, channels and others whose description reads like a DoT or
-- HoT but which don't sit on one unit for a set time.
local IGNORE = {}
for name in ([[Rain of Fire;Hellfire;Blizzard;Flamestrike;Consecration;Hurricane;Volley;Drain Mana;Health Funnel;
Starshards;Explosive Trap;Immolation Trap;Wyvern Sting;Drain Life;Drain Soul;Mind Flay;Arcane Missiles;Tranquility;
Lightwell;Healing Stream Totem;Mend Pet;Penance;First Aid]]):gmatch("[^;\n]+") do
    IGNORE[strtrim(name)] = true
end

local parsed = {}     -- [spellID] = spec or false
local isChannel = {}  -- [spellID] = true once seen to start a channel

local function SpellName(spellID)
    local n = C_Spell and C_Spell.GetSpellName and PlainCall(C_Spell.GetSpellName, spellID)
    if not n and GetSpellInfo then n = PlainCall(GetSpellInfo, spellID) end
    return type(n) == "string" and n or nil
end

local function Describe(spellID)
    local d = C_Spell and C_Spell.GetSpellDescription and PlainCall(C_Spell.GetSpellDescription, spellID)
    if (not d or d == "") and GetSpellDescription then d = PlainCall(GetSpellDescription, spellID) end
    if type(d) ~= "string" or d == "" then return nil end
    d = d:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    d = d:gsub("(%d),(%d%d%d)", "%1%2"):gsub("(%d),(%d%d%d)", "%1%2")
    return d
end

-- The description text -> { kind, total, duration, interval?, points? } or nil.
-- (Its own function so the offline tests can feed it text.)
function TF.ParseText(desc)
    local points
    for n, total, dur in desc:gmatch("(%d) points?%s*:%s*(%d+) damage over (%d+%.?%d*) sec") do
        points = points or {}
        points[tonumber(n)] = { total = tonumber(total), duration = tonumber(dur) }
    end
    if points then return { kind = "dot", points = points } end

    local total, dur
    for t, d in desc:gmatch("(%d+)%s*[%a ]-%s*damage over (%d+%.?%d*) sec") do total, dur = t, d end
    if total then return { kind = "dot", total = tonumber(total), duration = tonumber(dur) } end

    local per, every = desc:match("(%d+)%s*[%a ]-%s*damage every (%d+%.?%d*) sec")
    if per then
        dur = desc:match("for (%d+%.?%d*) sec") or desc:match("[Ll]asts (%d+%.?%d*) sec")
        every, dur = tonumber(every), tonumber(dur)
        if dur and every and every > 0 then
            return { kind = "dot", total = tonumber(per) * dur / every, duration = dur, interval = every }
        end
    end
    per, dur = desc:match("(%d+)%s*[%a ]-%s*damage each second for (%d+%.?%d*) sec")
    if per then
        return { kind = "dot", total = tonumber(per) * tonumber(dur), duration = tonumber(dur), interval = 1 }
    end

    if not desc:lower():find("heal", 1, true) then return nil end
    per, every, dur = desc:match("(%d+) healing to an ally, instantly and every (%d+%.?%d*) sec for (%d+%.?%d*) sec")
    if not per then
        per, every = desc:match("(%d+) health every (%d+%.?%d*) sec")
        dur = per and (desc:match("for (%d+%.?%d*) sec") or desc:match("[Ll]asts (%d+%.?%d*) sec"))
    end
    if per and dur then
        every, dur = tonumber(every), tonumber(dur)
        if every and every > 0 then
            return { kind = "hot", total = tonumber(per) * dur / every, duration = dur, interval = every }
        end
    end
    total, dur = nil, nil
    for t, d in desc:gmatch("(%d+)%s+over%s+(%d+%.?%d*)%s+sec") do total, dur = t, d end
    if total then return { kind = "hot", total = tonumber(total), duration = tonumber(dur) } end
    return nil
end

local function Parse(spellID)
    local spec = parsed[spellID]
    if spec ~= nil then return spec end
    local name = SpellName(spellID)
    if not name then return false end
    if IGNORE[name] then parsed[spellID] = false return false end
    local desc = Describe(spellID)
    if not desc then return false end   -- not loaded yet: ask again next cast
    spec = TF.ParseText(desc) or false
    if spec then
        spec.name, spec.spellID = name, spellID
        spec.interval = spec.interval or INTERVAL[name] or 3
        spec.shape = SHAPE[name]
    end
    parsed[spellID] = spec
    return spec
end

-------------------------------------------------------------------------------
--  What is running:  effects[unit key][spell name] = effect
-------------------------------------------------------------------------------
local effects = {}
local ticker
local enabled = false

local function DB()
    JaseQoLDB.tickForecast = JaseQoLDB.tickForecast or {}
    local d = JaseQoLDB.tickForecast
    d.learned = d.learned or {}   -- [spellID] = { m = real tick / described tick, n = samples }
    return d
end

-- A unit's key: its GUID; where that is hidden, the token for target and focus
-- (dropped when you change target) or the name for players.
local function KeyOf(unit)
    if not unit then return nil end
    local guid = PlainCall(UnitGUID, unit)
    if guid then return guid end
    if unit == "target" or unit == "focus" then return "tok:" .. unit end
    if PlainCall(UnitIsUnit, unit, "target") == true then return "tok:target" end
    if PlainCall(UnitIsPlayer, unit) == true then
        local name = PlainCall(UnitName, unit)
        if name then return "name:" .. name end
    end
    return nil
end

local function NewEffect(spec, total, duration, now)
    local ticks = max(1, floor(duration / spec.interval + 0.5))
    local shape = spec.shape
    if shape and #shape ~= ticks then shape = nil end
    local learned = JaseQoLDB and DB().learned[spec.spellID]
    local e = { kind = spec.kind, name = spec.name, spellID = spec.spellID, start = now, duration = duration,
        ticks = ticks, interval = duration / ticks, shape = shape,
        total = total * ((learned and learned.m) or 1) }
    if shape then
        local sum = 0
        for i = 1, ticks do sum = sum + shape[i] end
        e.shapeSum = sum
    end
    return e
end

-- What the effect still has to do at `now` (steps down as each tick lands).
local function Remaining(e, now)
    local done = floor((now - e.start) / e.interval + 0.05)
    if done >= e.ticks then return 0 end
    if done < 0 then done = 0 end
    if e.shape then
        local left = 0
        for i = done + 1, e.ticks do left = left + e.shape[i] end
        return e.total * left / e.shapeSum
    end
    return e.total * (e.ticks - done) / e.ticks
end

local function Put(key, e)
    effects[key] = effects[key] or {}
    effects[key][e.name] = e
end

local function Drop(key, name)
    local list = effects[key]
    if not list then return end
    if name then list[name] = nil else effects[key] = nil return end
    if not next(list) then effects[key] = nil end
end

local function Prune(now)
    for key, list in pairs(effects) do
        for name, e in pairs(list) do
            if now > e.start + e.duration + 0.3 then list[name] = nil end
        end
        if not next(list) then effects[key] = nil end
    end
end

-- hot, dot still to come on the unit with this key
local function Totals(key, now)
    local list = key and effects[key]
    if not list then return 0, 0 end
    local hot, dot = 0, 0
    for _, e in pairs(list) do
        local left = Remaining(e, now)
        if e.kind == "hot" then hot = hot + left else dot = dot + left end
    end
    if not JQ.IsEnabled("tickHots") then hot = 0 end
    if not JQ.IsEnabled("tickDots") then dot = 0 end
    return hot, dot
end

-------------------------------------------------------------------------------
--  The sections on a health bar
-------------------------------------------------------------------------------
local WHITE = "Interface\\Buttons\\WHITE8X8"
local SKULL = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"
local SKULL_BAR = 10000
local hosts = {}   -- [health bar] = host
local pass = 0

local function StripeTex()
    local t = EllesmereUI and EllesmereUI.ABSORB_STYLE_TEX
    return (t and t.striped) or WHITE
end

local function NewBar(parent, r, g, b, a)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:SetStatusBarTexture(StripeTex())
    bar:SetStatusBarColor(r, g, b, a)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    bar:Hide()
    return bar
end

local function HostFor(health)
    local h = hosts[health]
    if h then return h end
    h = { health = health }
    -- Bounded by the health bar's own box (plain anchors), so a section never
    -- runs past either end of the bar.
    local clip = CreateFrame("Frame", nil, health)
    clip:SetAllPoints(health)
    clip:SetClipsChildren(true)
    clip:Hide()
    h.clip = clip
    h.hot = NewBar(clip, 0.45, 1.00, 0.55, 0.60)
    h.dot = NewBar(clip, 0.28, 0.00, 0.00, 0.90)   -- ultra dark red

    -- The skull: a very long bar over 0..current health holding the damage
    -- left, seen through a skull-sized window at its far end. The skull rides
    -- the end of the fill, so it is in the window only when the damage left is
    -- at least the health left. It sits on its own unclipped layer above the
    -- bar so it can be taller than the bar and overhang it.
    local over = CreateFrame("Frame", nil, health)
    over:SetAllPoints(health)
    over:Hide()
    h.over = over
    local window = CreateFrame("Frame", nil, over)
    window:SetClipsChildren(true)
    window:Hide()
    local skullBar = CreateFrame("StatusBar", nil, window)
    skullBar:SetStatusBarTexture(WHITE)
    skullBar:SetStatusBarColor(1, 1, 1, 0)
    skullBar:SetPoint("RIGHT", window, "RIGHT", 0, 0)
    skullBar:SetMinMaxValues(0, 1)
    skullBar:SetValue(0)
    local skull = skullBar:CreateTexture(nil, "OVERLAY")
    skull:SetTexture(SKULL)
    skull:SetPoint("RIGHT", skullBar:GetStatusBarTexture(), "RIGHT", 0, 0)
    h.window, h.skullBar, h.skull = window, skullBar, skull

    hosts[health] = h
    return h
end

local function HideHost(h)
    if h.shown then
        h.shown = false
        h.clip:Hide()
        h.over:Hide()
    end
end

-- Seat the sections on the health fill's moving edge. Re-run when the fill
-- object, the fill direction or the bar's size changes; never per paint.
local function Layout(h)
    local health = h.health
    local fill = health:GetStatusBarTexture()
    if not fill then return false end
    local rev = health:GetReverseFill() and true or false
    local vert = health:GetOrientation() == "VERTICAL"
    local w, ht = health:GetWidth(), health:GetHeight()
    if h.fill == fill and h.rev == rev and h.vert == vert and h.w == w and h.ht == ht then return true end
    h.fill, h.rev, h.vert, h.w, h.ht = fill, rev, vert, w, ht

    local hot, dot = h.hot, h.dot
    h.clip:SetFrameLevel(health:GetFrameLevel() + 3)
    h.over:SetFrameLevel(health:GetFrameLevel() + 6)
    for _, bar in ipairs({ hot, dot }) do
        bar:SetOrientation(vert and "VERTICAL" or "HORIZONTAL")
        bar:SetSize(max(w, 1), max(ht, 1))
        bar:ClearAllPoints()
    end
    -- edge = the side of the fill where current health ends
    -- HoT grows away from the fill (into missing health), DoT back into it.
    if vert then
        local edge = rev and "BOTTOM" or "TOP"
        local away = rev and "TOP" or "BOTTOM"
        hot:SetReverseFill(rev)
        hot:SetPoint(away .. "LEFT", fill, edge .. "LEFT", 0, 0)
        hot:SetPoint(away .. "RIGHT", fill, edge .. "RIGHT", 0, 0)
        dot:SetReverseFill(not rev)
        dot:SetPoint(edge .. "LEFT", fill, edge .. "LEFT", 0, 0)
        dot:SetPoint(edge .. "RIGHT", fill, edge .. "RIGHT", 0, 0)
    else
        local edge = rev and "LEFT" or "RIGHT"
        local away = rev and "RIGHT" or "LEFT"
        hot:SetReverseFill(rev)
        hot:SetPoint("TOP" .. away, fill, "TOP" .. edge, 0, 0)
        hot:SetPoint("BOTTOM" .. away, fill, "BOTTOM" .. edge, 0, 0)
        dot:SetReverseFill(not rev)
        dot:SetPoint("TOP" .. edge, fill, "TOP" .. edge, 0, 0)
        dot:SetPoint("BOTTOM" .. edge, fill, "BOTTOM" .. edge, 0, 0)
    end

    -- Skull at the empty end of a horizontal bar: bigger than the bar is tall,
    -- centred on it, overhanging above and below.
    local size = floor(max(20, min(ht * 1.7, 34)))
    local empty = rev and "RIGHT" or "LEFT"
    h.window:SetSize(size, size)
    h.window:ClearAllPoints()
    h.window:SetPoint(empty, health, empty, rev and -1 or 1, 0)
    h.skullBar:SetSize(SKULL_BAR, size)
    h.skull:SetSize(size, size)
    return true
end

local function Paint(h, unit, hot, dot)
    if not Layout(h) then HideHost(h) return end
    -- May be hidden: it only ever goes into the bars (never compared).
    local maxHealth = UnitHealthMax(unit) or 0
    if hot > 0 then
        h.hot:SetMinMaxValues(0, maxHealth)
        h.hot:SetValue(hot)
        h.hot:Show()
    else
        h.hot:Hide()
    end
    if dot > 0 then
        h.dot:SetMinMaxValues(0, maxHealth)
        h.dot:SetValue(dot)
        h.dot:Show()
    else
        h.dot:Hide()
    end
    if dot > 0 and not h.vert and JQ.IsEnabled("tickSkull") then
        h.skullBar:SetMinMaxValues(0, UnitHealth(unit) or 0)
        h.skullBar:SetValue(dot)
        h.window:Show()
    else
        h.window:Hide()
    end
    h.pass = pass
    if not h.shown then
        h.shown = true
        h.clip:Show()
        h.over:Show()
    end
end

-- One unit on one health bar. Also where a dead unit's effects are dropped.
local function Visit(health, unit, now)
    local key = KeyOf(unit)
    if not key or not effects[key] then return end
    if PlainCall(UnitIsDeadOrGhost, unit) == true then
        Drop(key)
        return
    end
    local hot, dot = Totals(key, now)
    if hot <= 0 and dot <= 0 then return end
    Paint(HostFor(health), unit, hot, dot)
end

-- The health bar of an EllesmereUI raid / party button (it carries
-- _euiUniformRef; the button itself is the game's and holds nothing of ours).
local raidHealth = setmetatable({}, { __mode = "k" })
local function RaidHealth(button)
    local hb = raidHealth[button]
    if hb ~= nil then return hb or nil end
    hb = false
    for _, child in ipairs({ button:GetChildren() }) do
        if child._euiUniformRef and child.GetStatusBarTexture then hb = child break end
    end
    raidHealth[button] = hb
    return hb or nil
end

local UNIT_FRAMES = {
    player = "EllesmereUIUnitFrames_Player", target = "EllesmereUIUnitFrames_Target",
    focus = "EllesmereUIUnitFrames_Focus", pet = "EllesmereUIUnitFrames_Pet",
}

local function GroupUnits(fn)
    fn("player")
    if IsInRaid and IsInRaid() then
        for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do fn("raid" .. i) end
    elseif IsInGroup and IsInGroup() then
        for i = 1, 4 do fn("party" .. i) end
    end
end

local function RefreshNow()
    pass = pass + 1
    if enabled and next(effects) then
        local now = GetTime()
        if JQ.IsEnabled("tickUnitFrames") then
            for unit, name in pairs(UNIT_FRAMES) do
                local frame = _G[name]
                local health = frame and frame.Health
                if health and health.GetStatusBarTexture and frame:IsVisible() then Visit(health, unit, now) end
            end
        end
        local EUI = EllesmereUI
        if EUI and EUI.GetUnitFrame and JQ.IsEnabled("tickGroupFrames") then
            GroupUnits(function(unit)
                local key = KeyOf(unit)
                if not key or not effects[key] then return end
                local button = EUI.GetUnitFrame(unit)
                local health = button and RaidHealth(button)
                if health then Visit(health, unit, now) end
            end)
        end
        local NP = _G.EllesmereNameplates_NS
        if NP and JQ.IsEnabled("tickNameplates") then
            for i = 1, 2 do
                local plates = (i == 1) and NP.plates or NP.friendlyPlates
                if type(plates) == "table" then
                    for unit, plate in pairs(plates) do
                        local health = type(unit) == "string" and type(plate) == "table" and plate.health
                        if health and health.GetStatusBarTexture and health:IsVisible() then Visit(health, unit, now) end
                    end
                end
            end
        end
    end
    for _, h in pairs(hosts) do
        if h.pass ~= pass then HideHost(h) end
    end
end

function TF.Refresh()
    JQ.Try("HoT and DoT forecast", RefreshNow)
end

local function StopTicker()
    if ticker then ticker:Cancel() ticker = nil end
end

local function Tick()
    Prune(GetTime())
    TF.Refresh()
    if not next(effects) then StopTicker() end
end

local function StartTicker()
    if not ticker and enabled then ticker = C_Timer.NewTicker(0.1, Tick) end
end

local function Track(key, spec, total, duration)
    if not key or not total or total <= 0 or not duration or duration <= 0 then return end
    Put(key, NewEffect(spec, total, duration, GetTime()))
    StartTicker()
    TF.Refresh()
end

-------------------------------------------------------------------------------
--  Your casts
-------------------------------------------------------------------------------
local sent   -- the last UNIT_SPELLCAST_SENT: { spellID, t, named, key, cp }

local function NameIs(unit, name)
    local n = PlainCall(UnitName, unit)
    if n and n == name then return true end
    local full = GetUnitName and PlainCall(GetUnitName, unit, true)
    return full ~= nil and full == name
end

-- The unit a cast named `name` went to. Target first: two mobs can share a
-- name, and a cast at your target is the usual one.
local function FindUnit(name)
    for _, unit in ipairs({ "target", "mouseover", "focus", "player", "pet" }) do
        if NameIs(unit, name) then return unit end
    end
    local found
    GroupUnits(function(unit) if not found and NameIs(unit, name) then found = unit end end)
    if found then return found end
    local NP = _G.EllesmereNameplates_NS
    for i = 1, 2 do
        local plates = NP and ((i == 1) and NP.plates or NP.friendlyPlates)
        if type(plates) == "table" then
            for unit in pairs(plates) do
                if type(unit) == "string" and NameIs(unit, name) then return unit end
            end
        end
    end
    return nil
end

local function OnSent(targetName, spellID)
    spellID = Plain(spellID)
    if not spellID then sent = nil return end
    targetName = Plain(targetName)
    local named = type(targetName) == "string" and targetName ~= ""
    local unit = named and FindUnit(targetName) or nil
    sent = { spellID = spellID, t = GetTime(), named = named, key = KeyOf(unit),
        cp = GetComboPoints and PlainCall(GetComboPoints, "player", "target") or 0 }
end

local function OnSucceeded(spellID)
    spellID = Plain(spellID)
    if not spellID or isChannel[spellID] then return end
    local spec = Parse(spellID)
    if not spec then return end
    local s = sent
    if s and (s.spellID ~= spellID or GetTime() - s.t > 6) then s = nil end
    local key
    if s and s.named then
        key = s.key            -- nil: the target could not be told apart; skip
    elseif spec.kind == "hot" then
        key = KeyOf("player")
    else
        key = KeyOf("target")
    end
    if not key then return end
    local total, duration = spec.total, spec.duration
    if spec.points then
        local cp = (s and s.cp) or 0
        local p = spec.points[cp]
        -- points unknown: the most points at or under the count, else the fewest listed
        for n = cp - 1, 1, -1 do
            if p then break end
            p = spec.points[n]
        end
        for n = 1, 5 do
            if p then break end
            p = spec.points[n]
        end
        if not p then return end
        total, duration = p.total, p.duration
    end
    Track(key, spec, total, duration)
end

local function OnChannelStart(spellID)
    spellID = Plain(spellID)
    if not spellID then return end
    isChannel[spellID] = true
    -- its "cast succeeded" may have come first: take that back
    local now = GetTime()
    for key, list in pairs(effects) do
        for name, e in pairs(list) do
            if e.spellID == spellID and now - e.start < 0.5 then Drop(key, name) end
        end
    end
end

-------------------------------------------------------------------------------
--  Hits on a unit: a missed DoT, and tick sizes where they can be read
-------------------------------------------------------------------------------
local AVOID = { MISS = true, DODGE = true, PARRY = true, RESIST = true, IMMUNE = true, EVADE = true,
    REFLECT = true, DEFLECT = true }

local function OnUnitCombat(unit, action, flag, amount)
    action = Plain(action)
    if not action then return end
    local key = KeyOf(Plain(unit))
    local list = key and effects[key]
    if not list then return end
    local now = GetTime()
    if AVOID[action] then
        -- a DoT you cast a moment ago didn't land
        for name, e in pairs(list) do
            if e.kind == "dot" and now - e.start < 0.6 then Drop(key, name) end
        end
        TF.Refresh()
        return
    end
    -- Learn a tick's real size: only when nobody else can be the source, the
    -- amount is readable, it isn't a crit, and exactly one effect fits.
    amount = Plain(amount)
    local kind = (action == "HEAL" and "hot") or (action == "WOUND" and "dot") or nil
    if not kind or type(amount) ~= "number" or amount <= 0 or Plain(flag) == "CRITICAL" then return end
    if IsInGroup and IsInGroup() then return end
    local one
    for _, e in pairs(list) do
        if e.kind == kind then
            if one then return end
            one = e
        end
    end
    if not one or one.shape then return end
    local sinceTick = (now - one.start) % one.interval
    if min(sinceTick, one.interval - sinceTick) > 0.4 or now - one.start < one.interval * 0.5 then return end
    local ratio = amount / (one.total / one.ticks)
    if ratio < 0.5 or ratio > 3 then return end
    local learned = DB().learned
    local l = learned[one.spellID] or { m = 1, n = 0 }
    l.m = (l.m * l.n + l.m * ratio) / (l.n + 1)
    l.n = min(l.n + 1, 20)
    learned[one.spellID] = l
    one.total = one.total * ratio
end

-------------------------------------------------------------------------------
--  Events and the switch
-------------------------------------------------------------------------------
local frame = CreateFrame("Frame")
local UNIT_EVENTS = { "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_CHANNEL_START" }
local EVENTS = { "UNIT_COMBAT", "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "PLAYER_REGEN_ENABLED",
    "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD" }

local function RefreshSoon()
    -- (the ticker runs until the pass after the last effect went, so a section
    -- whose effect was just dropped is still cleared here)
    if next(effects) or ticker then C_Timer.After(0, TF.Refresh) end
end

local function OnEvent(_, event, a, b, c, d)
    if event == "UNIT_SPELLCAST_SENT" then
        -- (unit, target name, cast GUID, spell ID)
        OnSent(b, d)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        -- (unit, cast GUID, spell ID)
        OnSucceeded(c)
    elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
        OnChannelStart(c)
    elseif event == "UNIT_COMBAT" then
        OnUnitCombat(a, b, c, d)
    elseif event == "PLAYER_TARGET_CHANGED" then
        Drop("tok:target")
        RefreshSoon()
    elseif event == "PLAYER_FOCUS_CHANGED" then
        Drop("tok:focus")
        RefreshSoon()
    elseif event == "PLAYER_REGEN_ENABLED" then
        -- out of combat: whatever had your DoTs on it is dead or has reset
        for key, list in pairs(effects) do
            for name, e in pairs(list) do
                if e.kind == "dot" and not e.sample then list[name] = nil end
            end
            if not next(list) then effects[key] = nil end
        end
        RefreshSoon()
    elseif event == "PLAYER_ENTERING_WORLD" then
        for key in pairs(effects) do effects[key] = nil end
        TF.Refresh()
    else
        RefreshSoon()
    end
end
frame:SetScript("OnEvent", function(...) JQ.Try("HoT and DoT forecast (event)", OnEvent, ...) end)

function TF.Enable()
    if enabled then return end
    enabled = true
    for _, e in ipairs(UNIT_EVENTS) do pcall(frame.RegisterUnitEvent, frame, e, "player") end
    for _, e in ipairs(EVENTS) do pcall(frame.RegisterEvent, frame, e) end
end

function TF.Disable()
    if not enabled then return end
    enabled = false
    frame:UnregisterAllEvents()
    StopTicker()
    for key in pairs(effects) do effects[key] = nil end
    sent = nil
    TF.Refresh()
end

-------------------------------------------------------------------------------
--  /jtick
-------------------------------------------------------------------------------
local function Sample()
    local made = 0
    local function Add(unit, kind)
        local key = KeyOf(unit)
        if not key or PlainCall(UnitExists, unit) ~= true then return end
        local maxHealth = PlainCall(UnitHealthMax, unit)
        local total = (type(maxHealth) == "number" and maxHealth > 0) and maxHealth * 0.3 or 500
        local e = NewEffect({ kind = kind, name = "Sample " .. kind, spellID = 0, interval = 3 }, total, 12, GetTime())
        e.sample = true
        Put(key, e)
        made = made + 1
    end
    Add("player", "hot")
    Add("target", "dot")
    StartTicker()
    TF.Refresh()
    JQ.Print(made > 0 and "Sample sections for 12 seconds: a HoT on you (shows in missing health) and a DoT on your target."
        or "Nothing to put a sample on.")
end

local function List()
    local now, any = GetTime(), false
    for key, list in pairs(effects) do
        for _, e in pairs(list) do
            any = true
            JQ.Print(("%s %s: %d left, %.0f s (%s)"):format(e.kind == "hot" and "HoT" or "DoT", e.name,
                Remaining(e, now), max(0, e.start + e.duration - now), key))
        end
    end
    if not any then JQ.Print("No HoTs or DoTs of yours are being tracked.") end
end

JQ.Slash["/jtick test"] = "A sample HoT and DoT section"
JQ.Slash["/jtick list"] = "The HoTs and DoTs being tracked"
JQ.Slash["/jtick reset"] = "Forget learned tick sizes"
SLASH_JASEQOLTICK1 = "/jtick"
SlashCmdList.JASEQOLTICK = function(msg)
    msg = strtrim(msg or ""):lower()
    if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return end
    if msg == "test" then
        Sample()
    elseif msg == "list" then
        List()
    elseif msg == "reset" then
        DB().learned = {}
        JQ.Print("Learned tick sizes forgotten.")
    else
        JQ.Print("/jtick test (a sample), /jtick list (what is tracked), /jtick reset (forget learned tick sizes).")
    end
end
