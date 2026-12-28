-------------------------------------------------------------------------------
--  JaseTools: Outline my character
--
--  The game's own Self Highlight outline, on everywhere instead of only in
--  raids or battlegrounds. It draws nothing while the graphics Outline Mode is
--  off (WoW Forever can have it at 0), so that is raised to 1 when it is 0. A
--  graphics preset can set it back to 0, so it is looked at again after one.
--
--  JaseQoLDB.selfOutlineWas keeps the values from before, by CVar name.
--  Switching off always takes the outline away; the other settings go back to
--  what they were, unless you changed them since.
--  (NPC and object outlines, the Outline CVar, did not draw in WoW Forever
--  when tried on 2026-12-28, so there is no switch for them.)
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "selfOutline"

local OUTLINE = "findYourselfModeOutline"
local ANYWHERE = "findYourselfAnywhere"
local QUALITY = { "graphicsOutlineMode", "raidGraphicsOutlineMode" }
local PRESETS = { graphicsquality = true, raidgraphicsquality = true }

local frame

local function Get(name)
    local fn = (C_CVar and C_CVar.GetCVar) or GetCVar
    if not fn then return nil end
    local ok, v = pcall(fn, name)
    return ok and v or nil
end

local function Set(name, value)
    local fn = (C_CVar and C_CVar.SetCVar) or SetCVar
    if fn then pcall(fn, name, value) end
end

-- Set a CVar, keeping the value it had the first time.
local function Hold(name, value)
    local cur = Get(name)
    if not cur or cur == value then return end
    local was = JaseQoLDB.selfOutlineWas or {}
    JaseQoLDB.selfOutlineWas = was
    if was[name] == nil then was[name] = cur end
    Set(name, value)
end

local function HoldQuality()
    for _, name in ipairs(QUALITY) do
        if tonumber(Get(name)) == 0 then Hold(name, "1") end
    end
end

local function Restore()
    local was = JaseQoLDB.selfOutlineWas or {}
    if Get(OUTLINE) == "1" then Set(OUTLINE, "0") end
    for name, value in pairs(was) do
        -- (still "1" = still ours)
        if name ~= OUTLINE and Get(name) == "1" then Set(name, value) end
    end
    JaseQoLDB.selfOutlineWas = nil
end

local function Apply()
    if InCombatLockdown and InCombatLockdown() then
        frame:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    frame:UnregisterEvent("PLAYER_REGEN_ENABLED")
    if JQ.IsEnabled(KEY) then
        Hold(OUTLINE, "1")
        Hold(ANYWHERE, "1")
        HoldQuality()
        frame:RegisterEvent("CVAR_UPDATE")
    else
        frame:UnregisterEvent("CVAR_UPDATE")
        Restore()
    end
end

local function OnEvent(_, event, name)
    if event == "CVAR_UPDATE" then
        if type(name) ~= "string" or not PRESETS[name:lower()] then return end
        -- let the preset finish writing its own settings first
        C_Timer.After(0.5, function()
            if JQ.IsEnabled(KEY) then JQ.Try("self outline", Apply) end
        end)
        return
    end
    JQ.Try("self outline", Apply)
end

local function Start()
    if not frame then
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", OnEvent)
    end
    Apply()
end

JQ.AddModule({
    key = KEY,
    label = "Outline my character",
    description = "A glowing outline around your own character everywhere, so you can find yourself in a crowd.",
    longDescription = "Turns on the game's Self Highlight outline everywhere, not only in raids or battlegrounds. The outline needs the graphics setting Outline Mode, so that is turned up if it is off, and again if a graphics preset turns it off. Switching this off takes the outline away and puts the other settings back. Changes made in combat wait until you leave combat.",
    default = false,
    onEnable = Start,
    onDisable = Start,
    onLoad = function(enabled)
        if not enabled then return end
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", function(self, event, ...)
            if event == "PLAYER_ENTERING_WORLD" then self:UnregisterEvent(event) end
            OnEvent(self, event, ...)
        end)
        frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    end,
})
