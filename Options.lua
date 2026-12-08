-------------------------------------------------------------------------------
--  JaseTools: slash commands
--
--  Every setting lives on the JaseTools window's Settings page only
--  (Modules\SettingsPage.lua); nothing is added to EllesmereUI's options or
--  to the game's Options > AddOns list.
--    /jq            open the Settings page  (also /jasetools, /jaseqol)
--    /jq help       every JaseTools slash command (JQ.Slash, see Core.lua)
--    /jq list       list every module and whether it is on
--    /jq <key>      toggle a module, e.g. /jq xpLevelColor, /jq djSkin
--    /jq escort ... escort quest marks (see Modules\EscortGuard.lua)
--    /jq errors     JaseTools' error log (/jq errors clear empties it)
-------------------------------------------------------------------------------
local _, JQ = ...

local function List()
    JQ.Print("Every switch (type /jq <key> to flip one):")
    for _, spec in ipairs(JQ.modules) do
        if spec.choice then     -- a value, not a switch: /jq <key> moves to the next
            JQ.Print(("|cffffd233%s|r  %s  |cff" .. JQ.UI.MUTED_HEX .. "%s|r"):format(tostring(spec.choice.get()), spec.label, spec.key))
        else
            local on = JQ.IsEnabled(spec.key)
            JQ.Print(("%s%s|r  |cff" .. JQ.UI.MUTED_HEX .. "%s|r  %s"):format(
                on and "|cff" .. JQ.UI.GOOD .. "ON  " or "|cff" .. JQ.UI.BAD .. "OFF ", spec.label, spec.key,
                spec.needsReload and "(reload)" or ""))
        end
    end
end

-- Every slash command, in one list.
local function Help()
    local cmds = {}
    for cmd in pairs(JQ.Slash or {}) do cmds[#cmds + 1] = cmd end
    table.sort(cmds)
    JQ.Print("Slash commands:")
    for _, cmd in ipairs(cmds) do
        print(("   |cffffd233%s|r  %s"):format(cmd, tostring(JQ.Slash[cmd])))
    end
end

SLASH_JASEQOL1 = "/jq"
SLASH_JASEQOL2 = "/jaseqol"
SLASH_JASEQOL3 = "/jasetools"
SlashCmdList.JASEQOL = function(msg)
    msg = strtrim(msg or "")
    if msg == "" then
        if JQ.OpenSettings then return JQ.OpenSettings() end
        return List()
    end
    if msg == "list" then return List() end
    if msg:lower() == "help" or msg == "?" then return Help() end
    local sub, rest = msg:match("^(%S+)%s*(.-)$")
    if sub and sub:lower() == "escort" and JQ.EscortCommand then return JQ.EscortCommand(rest) end
    if sub and sub:lower() == "errors" and JQ.ErrorCommand then return JQ.ErrorCommand(rest) end
    for _, spec in ipairs(JQ.modules) do
        if spec.key:lower() == msg:lower() then
            if spec.choice then
                spec.choice.next()
                return JQ.Print(("%s: %s."):format(spec.label, tostring(spec.choice.get())))
            end
            return JQ.SetEnabled(spec.key, not JQ.IsEnabled(spec.key))
        end
    end
    JQ.Print("There is no setting called '" .. msg .. "'. Type /jq help for every command.")
end
