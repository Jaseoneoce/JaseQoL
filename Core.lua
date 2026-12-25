-------------------------------------------------------------------------------
--  JaseTools: Core
--
--  Every tweak lives in Modules\ and registers itself here with JQ.AddModule.
--  Each module gets an on/off switch saved in JaseQoLDB.modules[key]
--  (true = on). Switches show on the JaseTools window's Settings page (/jq).
--  Modules marked needsReload only change after a /reload.
-------------------------------------------------------------------------------
local ADDON_NAME, JQ = ...
_G.JaseQoL = JQ

JQ.modules = {}      -- ordered list of module specs
JQ.byKey = {}

-- spec = { key, label, description, default (bool), needsReload (bool),
--          onEnable(fn), onDisable(fn), onLoad(fn, enabled) }
function JQ.AddModule(spec)
    if not spec or not spec.key or JQ.byKey[spec.key] then return end
    if spec.default == nil then spec.default = true end
    JQ.modules[#JQ.modules + 1] = spec
    JQ.byKey[spec.key] = spec
end

-- Before SavedVariables load (DB nil) a module reads as its default.
function JQ.IsEnabled(key)
    local spec = JQ.byKey[key]
    local db = JaseQoLDB and JaseQoLDB.modules
    if db and db[key] ~= nil then return db[key] end
    return spec and spec.default or false
end

-- This character's whole name. WoW Forever characters have a last name
-- (UnitName gives it second) and two of them can share a first name, so
-- anything kept per character is filed under "First Last". nil while the game
-- doesn't know who you are yet (very early in a login).
function JQ.CharName()
    local first, last = (UnitNameUnmodified or UnitName)("player")
    local function ok(s)
        return type(s) == "string" and s ~= "" and s ~= UNKNOWNOBJECT and s ~= "Unknown" and not (issecretvalue and issecretvalue(s))
    end
    if not ok(first) then return nil end
    if ok(last) then return first .. " " .. last end
    return first
end

function JQ.Print(msg)
    print("|cffffb000JaseTools|r: " .. tostring(msg))
end

-- The one line said when something is asked of a feature that is switched off.
function JQ.OffMessage(key)
    local spec = JQ.byKey[key]
    JQ.Print(("%s is switched off. Turn it on in Settings (/jq)."):format(spec and spec.label or tostring(key)))
end

-- Every slash command and what it opens: /jq help and the Help page list
-- them. A module adds its own: JQ.Slash["/jmarket"] = "Market".
JQ.Slash = JQ.Slash or {}
for cmd, what in pairs({
    ["/jq"] = "Settings (also /jasetools)",
    ["/jq help"] = "This list",
    ["/jq list"] = "Every switch and whether it is switched on",
    ["/jq errors"] = "The error log",
    ["/jq escort"] = "Escort quest marks",
    ["/jt"] = "Today",
    ["/jplan"] = "Plans",
    ["/jmarket"] = "Market (also /jsales)",
    ["/jprof"] = "Professions",
    ["/jgold"] = "Gold per hour",
    ["/jinv"] = "Inventory",
    ["/jmats"] = "Send mats",
    ["/jwish"] = "Wishlist (also /jwishlist)",
    ["/jwishtoast"] = "A test wishlist drop card",
    ["/jdj"] = "Dungeon Journal",
    ["/jhandin"] = "Hand-in counter panel",
    ["/jspec"] = "Spec swap panel",
    ["/jahlog"] = "Auction house debug log",
}) do
    if JQ.Slash[cmd] == nil then JQ.Slash[cmd] = what end
end

-- What changed in this version, for the Help page (the release process fills
-- it in; empty = the section is hidden).
JQ.WHATS_NEW = "v1.23.0: the window opens on a Today page (/jt) that lists what to do on this character now. Market has a Sell view, flips with a budget, relisting, and selling speed measured between your scans. Requests is now Plans, with a Do next button. Every list heading sorts on click. See Help for the commands."

-- One shared "the bags changed" notice: fn() runs 0.3 s after the last bag
-- event, however many came. Each module checks its own switch inside fn.
local bagFns, bagFrame, bagWaiting = {}, nil, false
function JQ.OnBags(fn)
    if type(fn) ~= "function" then return end
    bagFns[#bagFns + 1] = fn
    if bagFrame then return end
    bagFrame = CreateFrame("Frame")
    bagFrame:RegisterEvent("BAG_UPDATE_DELAYED")
    bagFrame:SetScript("OnEvent", function()
        if bagWaiting then return end
        bagWaiting = true
        C_Timer.After(0.3, function()
            bagWaiting = false
            for i, f in ipairs(bagFns) do JQ.Try("bags changed (" .. i .. ")", f) end
        end)
    end)
end

-------------------------------------------------------------------------------
--  Error log: JaseTools' own errors, kept in JaseQoLDB.errors (newest first,
--  50 at most; the same error again just counts up). Code that must never
--  break the game's own windows runs through JQ.Try, which records the error
--  instead of throwing. /jq errors shows the log (Modules\ErrorLog.lua).
-------------------------------------------------------------------------------
local MAX_ERRORS = 50
local seenThisSession = {}

function JQ.Error(where, err)
    local msg = tostring(err or "?")
    JQ._lastError = msg
    local stack = debugstack and debugstack(3, 8, 0) or ""
    -- keep our own lines of the stack: they say where it went wrong
    local ours = {}
    for line in stack:gmatch("[^\n]+") do
        if line:find("JaseQoL", 1, true) then ours[#ours + 1] = line:gsub("^.-AddOns[/\\]", "") end
        if #ours >= 4 then break end
    end
    local now = time and time() or 0
    if JaseQoLDB then
        local log = JaseQoLDB.errors or {}
        JaseQoLDB.errors = log
        for i, e in ipairs(log) do
            if e.msg == msg and e.where == where then
                e.count, e.last = (e.count or 1) + 1, now
                table.remove(log, i)
                table.insert(log, 1, e)
                return
            end
        end
        table.insert(log, 1, { where = where, msg = msg, stack = table.concat(ours, "\n"),
            count = 1, first = now, last = now,
            version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("JaseQoL", "Version") })
        while #log > MAX_ERRORS do table.remove(log) end
    end
    -- (the window's menu counts them)
    if JQ.Hub and JQ.Hub.UpdateTabs then pcall(JQ.Hub.UpdateTabs) end
    -- a short note the first time an error turns up in a session
    local key = where .. "|" .. msg
    if not seenThisSession[key] then
        seenThisSession[key] = true
        if JQ.IsEnabled("errorNotify") then
            JQ.Print("|cffff8a65Error in " .. where .. "|r (logged; type /jq errors to see it).")
        end
    end
end

-- Run fn(...) and record any error instead of throwing it. Returns pcall's results.
function JQ.Try(where, fn, ...)
    local results = { pcall(fn, ...) }
    if not results[1] then JQ.Error(where, results[2]) end
    return unpack(results)
end

function JQ.SetEnabled(key, value)
    local spec = JQ.byKey[key]
    if not spec then return end
    value = value and true or false
    if JQ.IsEnabled(key) == value then return end
    JaseQoLDB.modules[key] = value
    JQ.ApplyChange(key, value)
end

-- Side effects of a switch that was already saved (the game's Settings panel
-- writes JaseQoLDB.modules itself, then calls this).
function JQ.ApplyChange(key, value)
    local spec = JQ.byKey[key]
    if not spec then return end
    if spec.needsReload then
        JQ.Print(spec.label .. (value and " switched on" or " switched off") .. " (type /reload to apply).")
        return
    end
    local fn = value and spec.onEnable or spec.onDisable
    if fn then JQ.Try(spec.key .. (value and " (switching on)" or " (switching off)"), fn) end
    if JQ.Hub then JQ.Try("window tabs", JQ.Hub.UpdateTabs) end
    JQ.Print(spec.label .. (value and " switched on." or " switched off."))
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(self, _, name)
    if name ~= ADDON_NAME then return end
    self:UnregisterEvent("ADDON_LOADED")
    JaseQoLDB = JaseQoLDB or {}
    JaseQoLDB.modules = JaseQoLDB.modules or {}
    for _, spec in ipairs(JQ.modules) do
        if spec.onLoad then
            local ok, err = pcall(spec.onLoad, JQ.IsEnabled(spec.key))
            if not ok then
                JQ.Error(spec.key .. " (loading)", err)
                geterrorhandler()(err)
            end
        end
    end
end)
