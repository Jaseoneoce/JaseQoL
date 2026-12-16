-------------------------------------------------------------------------------
--  JaseTools: auto combat log
--
--  Keeps the combat log (/combatlog) running whenever you are inside a raid
--  or dungeon, and stops it half a minute after you leave.
--
--  Why not rely on one zone event: a check made once, a moment after
--  ZONE_CHANGED_NEW_AREA, can run before the instance has finished loading
--  (or the event never comes when you run back in as a ghost), and then
--  nothing looks again. That cost a whole Onyxia kill on 13 Dec 2026. So this
--  looks again on every zone event, a few seconds after each one, on every
--  boss pull, every time you enter combat, and on a slow ticker. While the
--  switch is on and you are inside, logging is on.
--
--  Only a log this module started is ever stopped: one you started by hand
--  with /combatlog outside an instance is left alone.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY, RAID_KEY, PARTY_KEY, NOTIFY_KEY = "autoCombatLog", "autoLogRaids", "autoLogDungeons", "autoLogNotify"

local STOP_DELAY = 30            -- seconds after leaving before the log stops
local RECHECKS = { 0, 2, 5, 10 } -- seconds after a zone event to look again
local TICK = 15                  -- the slow safety net
local UNSURE_GAP = 30            -- seconds between tries while the game won't say if it is logging

local mine = false       -- this module started the log that is running
local stopTimer, ticker
local lastTry            -- when this module last asked for the log to start
local frame

local function Want()
    if not JQ.IsEnabled(KEY) then return false end
    if not IsInInstance then return false end
    local inside, kind = IsInInstance()
    if not inside then return false end
    if kind == "raid" then return JQ.IsEnabled(RAID_KEY) end
    if kind == "party" then return JQ.IsEnabled(PARTY_KEY) end
    return false
end

local function Say(msg)
    if JQ.IsEnabled(NOTIFY_KEY) then JQ.Print(msg) end
end

local function CancelStop()
    if stopTimer then stopTimer:Cancel(); stopTimer = nil end
end

-- The game limits how often LoggingCombat may be called. A limited call does
-- nothing and returns nil, for a question as much as for a change, so nil
-- means "don't know", not "off". Reading it as "off" made this module start
-- the log again on every check and say so each time (Zul'Farrak, 16 Dec 2026,
-- with two other loggers asking at the same moment).
-- Returns true (on), false (off) or nil (the game would not say).
-- Only the game is asked: other loggers (Archon, EllesmereUI) missed logs
-- before this module existed, so their word is not taken for it.
local function IsLogging()
    return LoggingCombat()
end

local function Stop()
    stopTimer = nil
    if Want() then return end
    if mine and IsLogging() ~= false then
        LoggingCombat(false)
        Say("Combat log stopped.")
    end
    mine = false
end

local function Check()
    if not LoggingCombat then return end
    if Want() then
        CancelStop()
        local state = IsLogging()
        if state then return end
        local now = GetTime and GetTime() or 0
        -- Not sure it is off: still try, but not on every check.
        if state == nil and lastTry and now - lastTry < UNSURE_GAP then return end
        lastTry = now
        -- Log sites need the advanced format; switch it on with the log.
        if GetCVar and SetCVar and GetCVar("advancedCombatLogging") ~= "1" then
            pcall(SetCVar, "advancedCombatLogging", "1")
        end
        -- Only claim the log, and only say so, when the game confirms it is on.
        if LoggingCombat(true) then
            mine = true
            Say("Combat log started.")
        end
    elseif mine then
        if IsLogging() == false then
            mine = false           -- something else already stopped it
            CancelStop()
        elseif not stopTimer then
            stopTimer = C_Timer.NewTimer(STOP_DELAY, Stop)
        end
    end
end

local function CheckSoon()
    for _, delay in ipairs(RECHECKS) do
        if delay == 0 then Check() else C_Timer.After(delay, Check) end
    end
end

local EVENTS = {
    PLAYER_ENTERING_WORLD = CheckSoon,
    ZONE_CHANGED_NEW_AREA = CheckSoon,
    ENCOUNTER_START = Check,
    PLAYER_REGEN_DISABLED = Check,
}

local function Enable()
    if not frame then
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", function(_, event)
            local fn = EVENTS[event]
            if fn then JQ.Try("auto combat log", fn) end
        end)
    end
    for event in pairs(EVENTS) do frame:RegisterEvent(event) end
    if not ticker then ticker = C_Timer.NewTicker(TICK, function() JQ.Try("auto combat log", Check) end) end
    CheckSoon()
end

local function Disable()
    if frame then frame:UnregisterAllEvents() end
    if ticker then ticker:Cancel(); ticker = nil end
    CancelStop()
    if mine and LoggingCombat and IsLogging() ~= false then
        LoggingCombat(false)
        Say("Combat log stopped.")
    end
    mine = false
end

JQ.AddModule({
    key = KEY,
    label = "Auto combat log",
    description = "Keeps the combat log running while you are in a raid or dungeon, and stops it when you leave.",
    longDescription = "Starts the combat log (/combatlog) when you enter a raid or dungeon and stops it 30 seconds after you leave. It looks again on every zone change, every boss pull and every time you enter combat, so a run back in after a wipe is never missed. Advanced combat logging is switched on with it. To stop logging inside an instance, switch this off.",
    default = true,
    onEnable = Enable,
    onDisable = Disable,
    onLoad = function(enabled) if enabled then Enable() end end,
})

for _, sub in ipairs({
    { RAID_KEY, "Log raids", "Logs every raid. Needs Auto combat log.", true },
    { PARTY_KEY, "Log dungeons", "Logs 5-player dungeons too. Needs Auto combat log.", true },
    { NOTIFY_KEY, "Say when the log starts and stops", "A chat line each time the combat log is started or stopped. Needs Auto combat log.", true },
}) do
    JQ.AddModule({
        key = sub[1], label = sub[2], description = sub[3], default = sub[4],
        onEnable = function() if JQ.IsEnabled(KEY) then Check() end end,
        onDisable = function() if JQ.IsEnabled(KEY) then Check() end end,
    })
end

-- for tests
JQ._AutoCombatLog = { Check = Check, Want = Want, IsMine = function() return mine end }
