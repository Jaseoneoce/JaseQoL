-------------------------------------------------------------------------------
--  JaseTools: chat windows for new characters
--
--  A new character starts with the game's General and Combat Log tabs only.
--  This adds the three extra tabs Jase runs on every character, docked after
--  them in this order, each showing only its own kind of chat:
--
--      Whisper   whispers and Battle.net whispers
--      Party     party, raid, raid warnings and instance chat
--      Guild     guild, officer, guild achievements and the guild's Discord
--
--  (Copied from Jaseone-Bourneagain's chat settings, 25 Dec 2026: text size
--  14, black background at a quarter strength, locked.)
--
--  It runs once per character, a few seconds after login: a tab that is
--  already there (by name) is left exactly as it is, the missing ones are
--  made, and the character is marked done. A tab closed afterwards stays
--  closed. General is not touched.
--
--  Making a chat window from an addon leaves the new tabs "tainted" until the
--  next /reload (the game then loads them itself from its saved chat
--  settings), and a tainted tab's right-click menu can throw errors. So a
--  box offers the reload as soon as the tabs are made.
--
--  /jchat          make the missing tabs on this character now
--
--  JaseQoLDB.chatSetup = { chars = { ["Name-Realm"] = true (done) } }
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "chatSetup"

local WINDOWS = {
    { name = "Whisper", also = { "whipser", "whispers" },
      groups = { "WHISPER", "BN_WHISPER" } },
    { name = "Party", also = { "group", "party/raid" },
      groups = { "PARTY", "PARTY_LEADER", "RAID", "RAID_LEADER", "RAID_WARNING", "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER" } },
    { name = "Guild", also = {},
      groups = { "GUILD", "OFFICER", "GUILD_ACHIEVEMENT", "GUILD_DISCORD" } },
}
local FONT_SIZE, BG_ALPHA = 14, 0.25
local LOGIN_DELAY = 4      -- seconds after login: the game has loaded its own chat settings by then

JQ.AddModule({
    key = KEY,
    label = "Chat windows for new characters",
    description = "Adds Whisper, Party and Guild chat tabs to a character that doesn't have them yet (/jchat).",
    longDescription = "The first time you log in on a character, JaseTools adds three chat tabs after General and Combat Log: Whisper (whispers), Party (party, raid, raid warnings and instance chat) and Guild (guild, officer, guild achievements). A tab the character already has is left as it is, and General is not changed. It happens once per character, so a tab you close afterwards stays closed. A box then offers a reload, which the new tabs need. /jchat makes any missing tabs on this character now.",
    default = false,
})
JQ.Slash["/jchat"] = "Make the Whisper, Party and Guild chat tabs on this character"

local function DB()
    JaseQoLDB.chatSetup = JaseQoLDB.chatSetup or {}
    local d = JaseQoLDB.chatSetup
    d.chars = d.chars or {}
    return d
end

-- (the whole name: two characters can share a first name)
local function CharKey()
    local name = JQ.CharName()
    return name and (name .. "-" .. (GetRealmName and GetRealmName() or ""))
end

-- The number of the chat window in use under this name (or one of its other
-- spellings), or nil. A closed window keeps its number but is neither shown
-- nor docked.
local function Find(spec)
    if not GetChatWindowInfo then return nil end
    local want = { [spec.name:lower()] = true }
    for _, n in ipairs(spec.also) do want[n] = true end
    for i = 1, NUM_CHAT_WINDOWS or 10 do
        local ok, name, _, _, _, _, _, shown, _, docked = pcall(GetChatWindowInfo, i)
        if ok and type(name) == "string" and want[strtrim(name):lower()] and (shown or docked) then return i end
    end
    return nil
end

-- Old and new clients: a method on the chat frame, or a ChatFrame_ function.
local function Call(frame, method, ...)
    if type(frame[method]) == "function" then return pcall(frame[method], frame, ...) end
    local fn = _G["ChatFrame_" .. method]
    if type(fn) == "function" then return pcall(fn, frame, ...) end
    return false
end

-- Make one tab. True, or false and why.
local function Make(spec)
    if type(FCF_OpenNewWindow) ~= "function" then return false, "this game version can't open a chat window from an addon" end
    local ok, frame = pcall(FCF_OpenNewWindow, spec.name, true)   -- (true: none of the game's default chat types)
    if not ok then return false, "the game refused the new window" end
    if type(frame) ~= "table" then
        -- older clients return nothing: it is the window that now has the name
        local id = Find(spec)
        frame = id and _G["ChatFrame" .. id]
    end
    if type(frame) ~= "table" then return false, "no room for another chat window" end
    Call(frame, "RemoveAllMessageGroups")
    Call(frame, "RemoveAllChannels")
    for _, group in ipairs(spec.groups) do Call(frame, "AddMessageGroup", group) end
    local id = frame.GetID and frame:GetID()
    if FCF_SetChatWindowFontSize then pcall(FCF_SetChatWindowFontSize, nil, frame, FONT_SIZE) end
    if FCF_SetWindowColor then pcall(FCF_SetWindowColor, frame, 0, 0, 0) end
    if FCF_SetWindowAlpha then pcall(FCF_SetWindowAlpha, frame, BG_ALPHA) end
    -- (locked through the saved setting only: the reload brings it in cleanly)
    if id and SetChatWindowLocked then pcall(SetChatWindowLocked, id, true) end
    return true
end

local function OfferReload(made)
    local text = ("JaseTools made the %s chat tab%s.\n\nReload now to finish setting %s up?"):format(
        table.concat(made, ", "), #made == 1 and "" or "s", #made == 1 and "it" or "them")
    if not (StaticPopup_Show and StaticPopupDialogs) then
        JQ.Print("Type /reload to finish setting up the new chat tabs.")
        return
    end
    StaticPopupDialogs.JASEQOL_CHAT_SETUP = StaticPopupDialogs.JASEQOL_CHAT_SETUP or {
        text = "%s", button1 = "Reload now", button2 = "Later",
        OnAccept = function() ReloadUI() end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    StaticPopup_Show("JASEQOL_CHAT_SETUP", text)
end

-- Make every missing tab. Returns the names made, the names already there,
-- and the first reason one could not be made.
local function Setup()
    local made, had, why = {}, {}, nil
    for _, spec in ipairs(WINDOWS) do
        if Find(spec) then
            had[#had + 1] = spec.name
        else
            local ok, err = Make(spec)
            if ok then made[#made + 1] = spec.name else why = why or err end
        end
    end
    if #made > 0 then
        -- back to General: each new tab opened in front
        if FCF_SelectDockFrame and ChatFrame1 then pcall(FCF_SelectDockFrame, ChatFrame1) end
    end
    return made, had, why
end

local waiting   -- wanted in combat: runs when the fight ends
local frame = CreateFrame("Frame")

-- by hand (/jchat) or at a character's first login
local function Run(byHand)
    if InCombatLockdown and InCombatLockdown() then
        waiting = byHand and "hand" or "auto"
        frame:RegisterEvent("PLAYER_REGEN_ENABLED")
        if byHand then JQ.Print("Chat tabs: after the fight.") end
        return
    end
    local d, key = DB(), CharKey()
    if not key then return end   -- (the game doesn't know who you are yet)
    if not byHand and d.chars[key] then return end
    local made, had, why = Setup()
    if #made > 0 then
        JQ.Print(("Chat tabs made: %s."):format(table.concat(made, ", ")))
        OfferReload(made)
    elseif byHand and not why then
        JQ.Print(("This character already has its chat tabs (%s)."):format(table.concat(had, ", ")))
    end
    if why then
        JQ.Print(("Chat tabs: %s."):format(why))
        -- (not marked done: the next login tries again)
    else
        d.chars[key] = true
    end
end

frame:SetScript("OnEvent", function(self, event, isLogin, isReload)
    if event == "PLAYER_REGEN_ENABLED" then
        self:UnregisterEvent(event)
        local how = waiting
        waiting = nil
        if how and JQ.IsEnabled(KEY) then JQ.Try("chat windows", Run, how == "hand") end
        return
    end
    -- PLAYER_ENTERING_WORLD: once, at login or a reload, not on every loading screen
    if not (isLogin or isReload) then return end
    C_Timer.After(LOGIN_DELAY, function()
        if JQ.IsEnabled(KEY) then JQ.Try("chat windows", Run, false) end
    end)
end)

local function Enable()
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    -- switched on in the middle of a session: this character now
    if IsLoggedIn and IsLoggedIn() then JQ.Try("chat windows", Run, false) end
end

local function Disable()
    frame:UnregisterAllEvents()
    waiting = nil
end

JQ.byKey[KEY].onLoad = function(on) if on then frame:RegisterEvent("PLAYER_ENTERING_WORLD") end end
JQ.byKey[KEY].onEnable = Enable
JQ.byKey[KEY].onDisable = Disable

SLASH_JASEQOLCHAT1 = "/jchat"
SlashCmdList.JASEQOLCHAT = function()
    if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return end
    JQ.Try("chat windows", Run, true)
end

-- for tests
JQ._ChatSetup = { Run = Run, Find = Find, WINDOWS = WINDOWS }
