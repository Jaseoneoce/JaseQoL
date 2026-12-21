-------------------------------------------------------------------------------
--  JaseTools: error log
--
--  Every JaseTools error ends up in JaseQoLDB.errors (Core.lua, JQ.Error):
--    * errors JaseTools catches itself (code that must never break the game's
--      own windows runs through JQ.Try),
--    * errors from JaseTools' files that reach the game's error handler (it's
--      passed through: the game, BugSack etc. still see everything),
--    * actions the game blocked because of JaseTools ("taint").
--  /jq errors        the log, in a window you can copy from
--  /jq errors clear  empty it
-------------------------------------------------------------------------------
local _, JQ = ...
local UI = JQ.UI

JQ.AddModule({
    key = "errorNotify",
    label = "Tell me about JaseTools errors",
    description = "Says in chat the first time a JaseTools error turns up. The log is always kept (/jq errors).",
    longDescription = "Every JaseTools error is logged (see /jq errors: copy it from there to report it). With this on, chat also says so the first time an error turns up in a session.",
    default = true,
})

-------------------------------------------------------------------------------
--  Errors from JaseTools' files that reach the game's error handler
-------------------------------------------------------------------------------
local function Mine(msg)
    return type(msg) == "string" and (msg:find("AddOns[/\\]JaseQoL[/\\]") or msg:find("JaseQoL[/\\]Modules"))
end

local function WhereFrom(msg)
    local file = msg:match("JaseQoL[/\\]Modules[/\\]([%w_]+)%.lua") or msg:match("JaseQoL[/\\]([%w_]+)%.lua")
    return file and (file .. " (uncaught)") or "uncaught"
end

local hooked = false
local function HookErrorHandler()
    if hooked or not (geterrorhandler and seterrorhandler) then return end
    local orig = geterrorhandler()
    if type(orig) ~= "function" then return end
    hooked = true
    seterrorhandler(function(msg, ...)
        pcall(function()
            if Mine(msg) and msg ~= JQ._lastError then JQ.Error(WhereFrom(msg), msg) end
        end)
        return orig(msg, ...)
    end)
end

-- Actions the game blocked because JaseTools' code was involved
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("ADDON_ACTION_BLOCKED")
ev:RegisterEvent("ADDON_ACTION_FORBIDDEN")
ev:SetScript("OnEvent", function(_, event, addon, action)
    if event == "PLAYER_LOGIN" then
        HookErrorHandler()
        return
    end
    if addon == "JaseQoL" then
        JQ.Error("blocked action", ("%s: %s"):format(event == "ADDON_ACTION_FORBIDDEN" and "forbidden" or "blocked", tostring(action)))
    end
end)

-------------------------------------------------------------------------------
--  /jq errors
-------------------------------------------------------------------------------
local win

local function When(t)
    if not t or t == 0 then return "?" end
    return date("%d/%m %H:%M", t)
end

local function LogText()
    local log = JaseQoLDB and JaseQoLDB.errors or {}
    if #log == 0 then return "No JaseTools errors logged." end
    local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("JaseQoL", "Version") or "?"
    local out = { ("JaseTools %s - %d error(s), newest first"):format(version, #log), "" }
    for i, e in ipairs(log) do
        out[#out + 1] = ("[%d] %s  -  %dx, first %s, last %s%s"):format(i, e.where or "?", e.count or 1,
            When(e.first), When(e.last), e.version and (" (" .. e.version .. ")") or "")
        out[#out + 1] = tostring(e.msg)
        if e.stack and e.stack ~= "" then
            for line in e.stack:gmatch("[^\n]+") do out[#out + 1] = "    " .. line end
        end
        out[#out + 1] = ""
    end
    return table.concat(out, "\n")
end

-- The figures across the top of the page, from the log as it stands: how many
-- errors, how many times they happened in all, when the last one was, and how
-- many were actions the game blocked.
local function Figures()
    local log = JaseQoLDB and type(JaseQoLDB.errors) == "table" and JaseQoLDB.errors or {}
    local times, last, blocked = 0, 0, 0
    for _, e in ipairs(log) do
        if type(e) == "table" then
            times = times + (tonumber(e.count) or 1)
            local t = tonumber(e.last) or tonumber(e.first) or 0
            if t > last then last = t end
            if e.where == "blocked action" then blocked = blocked + 1 end
        end
    end
    local out = { { UI.Color(#log > 0 and UI.BAD or UI.GOOD, #log), #log == 1 and "error logged" or "errors logged" } }
    if #log > 0 then
        out[#out + 1] = { tostring(times), times == 1 and "time in all" or "times in all" }
        if last > 0 then out[#out + 1] = { When(last), "the last one" } end
        if blocked > 0 then out[#out + 1] = { tostring(blocked), blocked == 1 and "blocked action" or "blocked actions" } end
    end
    return out
end

local function Build()
    win = JQ.Hub.Page("errors", "JaseQoLErrors", "Errors")
    local hint = UI.Text(win, 11, UI.RGB(UI.MUTED))
    hint:SetPoint("TOPLEFT", 12, -32)
    hint:SetText("Press Ctrl+C to copy it. If nothing is selected, press Select all first.")

    win.clear = UI.Button(win, "Clear", 90, 22)
    win.clear:SetPoint("TOPRIGHT", -12, -28)
    win.clear:SetScript("OnClick", function()
        JaseQoLDB.errors = {}
        win:Refresh()
        if JQ.Hub and JQ.Hub.UpdateTabs then JQ.Hub.UpdateTabs() end
    end)
    -- one press selects the whole log, ready for Ctrl+C
    win.selectAll = UI.Button(win, "Select all", 90, 22)
    win.selectAll:SetPoint("RIGHT", win.clear, "LEFT", -6, 0)
    win.selectAll:SetScript("OnClick", function()
        win.edit:SetFocus()
        win.edit:HighlightText()
    end)

    -- the log's figures, large, across the top
    win.figures = UI.Figures(win, 12, -58, 4, 180)

    -- the log itself: a heading with a rule beneath, then the text
    local head = UI.Heading(win, "The log, newest first", 13)
    head:SetPoint("TOPLEFT", 12, -106)
    local panel = CreateFrame("Frame", nil, win)
    panel:SetPoint("TOPLEFT", 10, -124)
    panel:SetPoint("BOTTOMRIGHT", -10, 10)
    local rule = UI.Rule(panel, "TOP")
    rule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
    -- (a plain scroll frame: the mouse wheel moves it, and a thin thumb shows where you are)
    local scroll = CreateFrame("ScrollFrame", nil, panel)
    scroll:SetPoint("TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", -28, 6)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    UI.SetFont(edit, 11)
    edit:SetTextColor(UI.RGB(UI.INK))
    edit:SetWidth(560)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    -- read-only: typing puts the log back
    edit:SetScript("OnTextChanged", function(self, user) if user then self:SetText(LogText()) end end)
    scroll:SetScrollChild(edit)
    local thumb = panel:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(UI.RGB(UI.MUTED, 0.6))
    thumb:SetWidth(4)
    local function PlaceThumb()
        local range = scroll:GetVerticalScrollRange() or 0
        local h = scroll:GetHeight() or 0
        thumb:SetShown(range > 0 and h > 0)
        if range <= 0 or h <= 0 then return end
        local at = math.min(range, math.max(0, scroll:GetVerticalScroll() or 0))
        local th = math.max(20, h * h / (h + range))
        thumb:SetHeight(th)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 10, -(h - th) * at / range)
    end
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local range = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.min(range, math.max(0, (self:GetVerticalScroll() or 0) - delta * 40)))
        PlaceThumb()
    end)
    scroll:SetScript("OnScrollRangeChanged", PlaceThumb)
    scroll:SetScript("OnVerticalScroll", PlaceThumb)
    scroll:SetScript("OnSizeChanged", function(self, w) edit:SetWidth(math.max(200, (w or 560) - 4)) end)
    win.edit = edit

    function win:Refresh()
        if not self:IsShown() then return end
        self.figures:Set(Figures())
        self.edit:SetText(LogText())
        self.edit:SetCursorPosition(0)
    end
    -- opened with something in it: selected already, so Ctrl+C is the only step (Esc lets go of it)
    win:SetScript("OnShow", function(self)
        self:Refresh()
        if JaseQoLDB.errors and #JaseQoLDB.errors > 0 then
            self.edit:SetFocus()
            self.edit:HighlightText()
        end
    end)
    JQ.Hub.Attach(win, "errors")
end

-- The page, for the JaseTools window's menu (build: make it if it isn't there yet).
function JQ.ErrorWindow(build)
    if build and not win then Build() end
    return win
end

function JQ.ErrorCommand(arg)
    arg = (arg or ""):lower()
    if arg == "clear" then
        JaseQoLDB.errors = {}
        JQ.Print("Error log cleared.")
        if JQ.Hub and JQ.Hub.UpdateTabs then JQ.Hub.UpdateTabs() end
        if win and win:IsShown() then win:Refresh() end
        return
    end
    JQ.Hub.Show("errors")
end

-- for tests
JQ._ErrorLog = { LogText = LogText, Mine = Mine, WhereFrom = WhereFrom }
