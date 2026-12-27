-------------------------------------------------------------------------------
--  JaseTools: US times in EllesmereUI's clock tooltip
--
--  EllesmereUI has two clock tooltips: the clock on its data bars, and the
--  minimap's (the calendar button, or the clock with its lockouts tooltip on).
--  Each has a "Server Time" row; this puts the time on the US East coast and
--  in Los Angeles right under it, moving the rows below down.
--
--  Both draw a plain frame of font strings and show it through
--  EllesmereUI.ShowTooltipFrame, so one hook covers both, and no other
--  tooltip has that row. Without EllesmereUI this does nothing.
--
--  US daylight saving (since 2007): from the second Sunday of March to the
--  first Sunday of November, changing at 2:00 in the morning local time.
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "clockZones"

-- std = hours from UTC in winter
local ZONES = {
    { label = "US East", std = -5 },
    { label = "Los Angeles", std = -8 },
}
local HOUR, DAY = 3600, 86400
local COL_GAP = 18
local DAYS = { [0] = "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

JQ.AddModule({
    key = KEY,
    label = "US times in the clock tooltip",
    description = "Adds US East and Los Angeles time to EllesmereUI's clock tooltip. Needs EllesmereUI.",
    longDescription = "Hovering EllesmereUI's data bar clock, or its minimap calendar or clock tooltip, also shows the current time on the US East coast and in Los Angeles (Pacific), under Server Time. Daylight saving is worked out for you, and the day is named when it isn't the same day there as on your computer. Does nothing without EllesmereUI.",
    default = true,
})

-------------------------------------------------------------------------------
--  The time there
-------------------------------------------------------------------------------
-- Days from 1 Jan 1970 to a date (the usual civil calendar sum).
local function DayNumber(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    return era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy - 719468
end

-- The nth Sunday of a month, as a day number (day 0 was a Thursday).
local function NthSunday(y, m, n)
    local first = DayNumber(y, m, 1)
    return first + (7 - (first + 4) % 7) % 7 + (n - 1) * 7
end

local function YearOf(day)
    local y = 1970 + math.floor(day / 365.2425)
    if day < DayNumber(y, 1, 1) then return y - 1 end
    if day >= DayNumber(y + 1, 1, 1) then return y + 1 end
    return y
end

-- Hours from UTC in a US zone at a moment (epoch seconds).
local function Offset(std, epoch)
    local y = YearOf(math.floor((epoch + std * HOUR) / DAY))
    -- 2:00 standard time in March; 2:00 daylight time (1:00 standard) in November
    local from = NthSunday(y, 3, 2) * DAY + (2 - std) * HOUR
    local to = NthSunday(y, 11, 1) * DAY + (1 - std) * HOUR
    return (epoch >= from and epoch < to) and std + 1 or std
end

-- hour, minute, weekday (0 = Sunday)
local function TimeIn(std, epoch)
    local t = epoch + Offset(std, epoch) * HOUR
    local day = math.floor(t / DAY)
    local s = t - day * DAY
    return math.floor(s / HOUR), math.floor(s % HOUR / 60), (day + 4) % 7
end

local function Text(std, epoch, use24, today)
    local h, m, wd = TimeIn(std, epoch)
    local out
    if use24 then
        out = ("%02d:%02d"):format(h, m)
    else
        out = ("%d:%02d %s"):format((h + 11) % 12 + 1, m, h >= 12 and "PM" or "AM")
    end
    return (today and wd ~= today) and DAYS[wd] .. " " .. out or out
end

-------------------------------------------------------------------------------
--  The tooltip
-------------------------------------------------------------------------------
local added = {}      -- [tooltip frame] = { rows = { {left, right}, ... }, moved = { {fs, y}, ... }, height }

local function Usable(v)
    return v ~= nil and not (issecretvalue and issecretvalue(v))
end

local function IsServerTime(text)
    if not Usable(text) or type(text) ~= "string" then return false end
    if text:lower() == "server time" then return true end
    local L = EllesmereUI.L
    return type(L) == "function" and (text == L("Server Time") or text == L("Server time"))
end

-- A font string's place when it hangs from the tooltip's top edge.
local function TopY(fs, tip)
    local point, rel, _, x, y = fs:GetPoint(1)
    if Usable(point) and rel == tip and point:find("^TOP") and Usable(y) then return y, point, x end
end

-- Shown again without being laid out again: ours are already in place.
local function StillPlaced(a, tip)
    if not a.height or math.abs(tip:GetHeight() - a.height) > 0.5 then return false end
    for _, m in ipairs(a.moved) do
        local y = TopY(m.fs, tip)
        if not y or math.abs(y - m.y) > 0.1 then return false end
    end
    return true
end

local function AddTimes(tip)
    if type(tip) ~= "table" or not tip.GetRegions then return end
    local a = added[tip]
    local on = JQ.IsEnabled(KEY)
    local ours, list, server = {}, {}, nil
    for _, r in ipairs(a and a.rows or {}) do ours[r.left], ours[r.right] = true, true end
    if on then
        for _, fs in ipairs({ tip:GetRegions() }) do
            if not ours[fs] and fs:GetObjectType() == "FontString" and fs:IsShown() then
                list[#list + 1] = fs
                if not server and IsServerTime(fs:GetText()) then server = fs end
            end
        end
    end
    if server and a and StillPlaced(a, tip) then return end
    -- (the data bars use one tooltip for every block: ours go when it isn't the clock's)
    for _, r in ipairs(a and a.rows or {}) do r.left:Hide(); r.right:Hide() end
    if a then a.height, a.moved = nil, {} end
    if not server then return end
    local top, _, pad = TopY(server, tip)
    if not top then return end

    local right, nextY
    local below = {}
    for _, fs in ipairs(list) do
        local y, point = TopY(fs, tip)
        if y and fs ~= server then
            if math.abs(y - top) < 0.1 and point == "TOPRIGHT" then
                right = fs
            elseif y < top - 0.1 then
                below[#below + 1] = { fs = fs, y = y }
                if not nextY or y > nextY then nextY = y end
            end
        end
    end
    if not right then return end
    local step = nextY and top - nextY or (server:GetStringHeight() or 11) + 3

    if not a then a = { rows = {}, moved = {} }; added[tip] = a end
    local font, size, flags = server:GetFont()
    -- (12 or 24 hours: as the row above says it)
    local shown = right:GetText()
    local use24 = not (Usable(shown) and shown:find("[AP]M"))
    local epoch = (GetServerTime or time)()
    local today = tonumber(date("%w"))
    local width = tip:GetWidth()
    for i, z in ipairs(ZONES) do
        local r = a.rows[i]
        if not r then
            r = { left = tip:CreateFontString(nil, "OVERLAY"), right = tip:CreateFontString(nil, "OVERLAY") }
            r.left:SetJustifyH("LEFT")
            r.right:SetJustifyH("RIGHT")
            a.rows[i] = r
        end
        r.left:SetFont(font, size, flags)
        r.right:SetFont(font, size, flags)
        r.left:SetTextColor(server:GetTextColor())
        r.right:SetTextColor(right:GetTextColor())
        r.left:SetText(z.label)
        r.right:SetText(Text(z.std, epoch, use24, today))
        r.left:ClearAllPoints()
        r.left:SetPoint("TOPLEFT", tip, "TOPLEFT", pad, top - step * i)
        r.right:ClearAllPoints()
        r.right:SetPoint("TOPRIGHT", tip, "TOPRIGHT", -pad, top - step * i)
        r.left:Show()
        r.right:Show()
        width = math.max(width, pad * 2 + (r.left:GetStringWidth() or 0) + COL_GAP + (r.right:GetStringWidth() or 0))
    end
    local extra = step * #ZONES
    for _, b in ipairs(below) do
        local point, rel, relPoint, x, y = b.fs:GetPoint(1)
        b.fs:SetPoint(point, rel, relPoint, x, y - extra)
        a.moved[#a.moved + 1] = { fs = b.fs, y = y - extra }
    end
    tip:SetSize(width, tip:GetHeight() + extra)
    a.height = tip:GetHeight()
    -- its background and outline are fitted to its size
    if EllesmereUI.PaintTooltipLook then EllesmereUI.PaintTooltipLook(tip) end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
    if type(EllesmereUI) ~= "table" or type(EllesmereUI.ShowTooltipFrame) ~= "function" then return end
    hooksecurefunc(EllesmereUI, "ShowTooltipFrame", function(tip) JQ.Try("US times in the clock tooltip", AddTimes, tip) end)
end)

JQ._ClockZones = { TimeIn = TimeIn, Text = Text, AddTimes = AddTimes }
