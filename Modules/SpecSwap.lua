-------------------------------------------------------------------------------
--  JaseTools: spec swap
--
--  A small panel with a button for each of your two specs (WoW Forever's
--  dual spec: the talent window's Primary and Secondary tabs). Click the one
--  you aren't in and JaseTools switches to it and, once the switch has
--  landed, equips the gear set, switches to the EllesmereUI profile and sets
--  the group role you picked for it. Clicking the spec you are already in puts
--  its gear set, profile and role back on.
--
--  The role (tank / healer / damage) is the one shown on group frames. The
--  game only has a role for you while you are in a party or raid, so it is set
--  on a switch made in a group and again when you join one. A dungeon finder
--  group locks roles and is left alone.
--
--  The gear set and profile also follow a switch made any other way (the
--  talent window, EllesmereUI's Dual Spec block), so the three never drift.
--
--  Set up: the window's "Set up" button shows three pickers per spec. Click
--  one to step through your gear sets / EllesmereUI profiles / roles
--  (right-click steps back); "none" leaves that part alone.
--
--  The switch is a cast the game refuses in combat. A gear set or profile
--  that can't be changed in a fight is applied when the fight ends.
--
--  /jspec         show or hide the window
--  /jspec swap    switch to the other spec
--  /jspec 1 | 2   switch to the primary / secondary spec
--
--  JaseQoLDB.specSwap = { pos, shown, setup, chars = { ["Name-Realm"] =
--      { [1] = { set = "gear set name", profile = "profile name", role = "TANK" | "HEALER" | "DAMAGER" },
--        [2] = ... } } }
-------------------------------------------------------------------------------
local _, JQ = ...
local UI = JQ.UI
local KEY = "specSwap"

JQ.AddModule({
    key = KEY,
    label = "Spec swap",
    description = "A small panel to switch spec with its gear set, EllesmereUI profile and group role (/jspec).",
    longDescription = "A small panel with a button for each of your two specs. Click one to switch to it; JaseTools then equips the gear set, switches to the EllesmereUI profile and sets the group role (tank, healer, damage) you picked for that spec. Set up in the window: pick a gear set, a profile and a role for each spec. /jspec shows or hides it, /jspec swap switches to the other spec.",
    default = true,
})

local GROUP_NAME = { "Primary spec", "Secondary spec" }
local ROLE_LABEL = { TANK = "Tank", HEALER = "Healer", DAMAGER = "Damage" }
local ROLES = { { name = "TANK" }, { name = "HEALER" }, { name = "DAMAGER" } }
local function Roles() return ROLES end
local W, BTN_H, ROW_H, PAD = 250, 40, 20, 8

local win, enabled
local last          -- the spec group last seen active (nil until the first look)
local pending       -- a spec group whose gear set / profile waits for combat to end
local grouped       -- in a party or raid at the last look
local roleWait      -- joined a group in combat: the role is set when the fight ends

local function DB()
    JaseQoLDB.specSwap = JaseQoLDB.specSwap or {}
    local d = JaseQoLDB.specSwap
    d.chars = d.chars or {}
    return d
end

-- This character's picks: [1] and [2] = { set, profile, role }
local function Char()
    local key = (UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "")
    local chars = DB().chars
    chars[key] = chars[key] or {}
    local c = chars[key]
    c[1] = c[1] or {}
    c[2] = c[2] or {}
    return c
end

-------------------------------------------------------------------------------
--  The game: spec groups, gear sets, EllesmereUI profiles
-------------------------------------------------------------------------------
local function NumGroups()
    local ok, n = pcall(function() return GetNumSpecGroups and GetNumSpecGroups() end)
    return (ok and tonumber(n)) or 1
end

local function ActiveGroup()
    local SI = C_SpecializationInfo
    local ok, g = pcall(function() return SI and SI.GetActiveSpecGroup and SI.GetActiveSpecGroup() end)
    return (ok and tonumber(g)) or 1
end

-- A spec group's name (the talent tree with the most points) and its points
-- per tree ("31 / 20 / 0"), read through EllesmereUI when it's there.
local function GroupInfo(group)
    local name, points = GROUP_NAME[group], nil
    local read = EllesmereUI and EllesmereUI.ForeverSpecGroupTalents
    local ok, d = pcall(function() return read and read(group) end)
    if ok and type(d) == "table" and type(d.trees) == "table" then
        local lead = d.lead and d.trees[d.lead]
        if lead and lead.name then name = lead.name end
        local p = {}
        for i, t in ipairs(d.trees) do p[i] = tostring(t.spent or 0) end
        if #p > 0 then points = table.concat(p, " / ") end
    end
    return name, points
end

-- { { name, id, icon }, ... } by name
local function GearSets()
    local out = {}
    local ES = C_EquipmentSet
    if not (ES and ES.GetEquipmentSetIDs and ES.GetEquipmentSetInfo) then return out end
    local ok, ids = pcall(ES.GetEquipmentSetIDs)
    for _, id in ipairs((ok and ids) or {}) do
        local ok2, name, icon = pcall(ES.GetEquipmentSetInfo, id)
        if ok2 and name then out[#out + 1] = { name = name, id = id, icon = icon } end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

local function FindSet(name)
    for _, s in ipairs(GearSets()) do
        if s.name == name then return s end
    end
end

-- { { name }, ... } in EllesmereUI's own order; empty without EllesmereUI
local function Profiles()
    local out = {}
    if not (EllesmereUI and EllesmereUI.GetProfileList) then return out end
    local ok, order, profiles = pcall(EllesmereUI.GetProfileList)
    if not ok or type(profiles) ~= "table" then return out end
    local seen = {}
    for _, n in ipairs(type(order) == "table" and order or {}) do
        if profiles[n] and not seen[n] then seen[n] = true; out[#out + 1] = { name = n } end
    end
    local rest = {}
    for n in pairs(profiles) do
        if type(n) == "string" and not seen[n] then rest[#rest + 1] = n end
    end
    table.sort(rest)
    for _, n in ipairs(rest) do out[#out + 1] = { name = n } end
    return out
end

local function HasProfile(name)
    for _, p in ipairs(Profiles()) do
        if p.name == name then return true end
    end
    return false
end

-------------------------------------------------------------------------------
--  Applying a spec's gear set and profile
-------------------------------------------------------------------------------
local Refresh

local function EquipSet(name)
    local set = FindSet(name)
    if not set then return false, ("gear set \"%s\" no longer exists"):format(name) end
    local ok, result
    if EquipmentManager_EquipSet then
        ok = pcall(EquipmentManager_EquipSet, set.id)
    else
        ok, result = pcall(C_EquipmentSet.UseEquipmentSet, set.id)
    end
    if not ok or result == false then return false, ("couldn't equip gear set \"%s\""):format(name) end
    return true
end

-- As EllesmereUI's own profile keybind does it: switch, refresh its addons,
-- and let it ask for a reload when the profile changes fonts, skins or style.
local function SwitchProfile(name)
    local E = EllesmereUI
    if not (E and E.SwitchProfile) then return false, "EllesmereUI isn't loaded" end
    if not HasProfile(name) then return false, ("EllesmereUI profile \"%s\" no longer exists"):format(name) end
    if E.GetActiveProfileName and E.GetActiveProfileName() == name then return true end
    local _, profiles = E.GetProfileList()
    local data = profiles and profiles[name]
    local font = E.ProfileChangesFont and E.ProfileChangesFont(data)
    local skins = E.ProfileChangesWindowSkins and E.ProfileChangesWindowSkins(data)
    local style = E.ProfileChangesStyle and E.ProfileChangesStyle(data)
    E.SwitchProfile(name)
    if E.RefreshAllAddons then E.RefreshAllAddons(true) end
    if (font or skins or style) and E.ShowConfirmPopup then
        E:ShowConfirmPopup({
            title = "Reload Required",
            message = font and "Font changed. A UI reload is needed to apply the new font."
                or skins and "Window skins changed for this profile. A UI reload is needed to apply them."
                or "Style changed for this profile. A UI reload is needed to apply it.",
            confirmText = "Reload Now", cancelText = "Later", reload = true,
        })
    elseif E.RefreshPage then
        E:RefreshPage()
    end
    return true
end

local function InGroup()
    local ok, on = pcall(function() return IsInGroup and IsInGroup() end)
    return ok and on and true or false
end

-- Set the spec group's role on yourself. True when it changed. Only in a
-- party or raid (the game has no role for you outside one), and not in a
-- dungeon finder group, where the role you queued as is locked.
local function SetRole(group)
    local role = Char()[group].role
    if not (role and ROLE_LABEL[role]) then return false end
    if not (UnitSetRole and UnitGroupRolesAssigned and InGroup()) then return false end
    local okL, lfg = pcall(function() return IsPartyLFG and IsPartyLFG() end)
    if okL and lfg then return false end
    local ok, cur = pcall(UnitGroupRolesAssigned, "player")
    if not ok or cur == role then return false end
    return pcall(UnitSetRole, "player", role) and true or false
end

local function Apply(group)
    if not enabled then return end
    local cfg = Char()[group]
    if not (cfg.set or cfg.profile or cfg.role) then return end
    if InCombatLockdown() then
        pending = group
        JQ.Print(("%s: its gear set, profile and role go on when the fight ends."):format((GroupInfo(group))))
        return
    end
    pending = nil
    local done, failed = {}, {}
    if cfg.set then
        local ok, why = EquipSet(cfg.set)
        if ok then done[#done + 1] = "gear set " .. cfg.set else failed[#failed + 1] = why end
    end
    if cfg.profile then
        local ok, res, why = pcall(SwitchProfile, cfg.profile)
        if ok and res then
            done[#done + 1] = "profile " .. cfg.profile
        else
            failed[#failed + 1] = (ok and why) or ("couldn't switch to profile \"" .. cfg.profile .. "\"")
        end
    end
    if SetRole(group) then done[#done + 1] = "role " .. ROLE_LABEL[cfg.role] end
    roleWait = nil
    local name = GroupInfo(group)
    if #done > 0 then JQ.Print(("%s: %s."):format(name, table.concat(done, ", "))) end
    if #failed > 0 then JQ.Print(("%s: %s."):format(name, table.concat(failed, "; "))) end
end

-- Switch to a spec group (1 / 2). Already in it: its gear set and profile go
-- back on. The switch is a cast; its gear and profile follow when it lands.
local function Swap(target)
    if not enabled then JQ.OffMessage(KEY) return end
    if target ~= 1 and target ~= 2 then return end
    if InCombatLockdown() then JQ.Print("You can't change spec in combat.") return end
    if ActiveGroup() == target then Apply(target) return end
    if NumGroups() < 2 then JQ.Print("Dual Specialization isn't learned on this character.") return end
    local set = C_SpecializationInfo and C_SpecializationInfo.SetActiveSpecGroup
    if not set then JQ.Print("This game version has no way for an addon to switch spec.") return end
    if not pcall(set, target) then JQ.Print("The game refused the spec switch.") end
end

-------------------------------------------------------------------------------
--  The window
-------------------------------------------------------------------------------
local function PickTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(self.tipTitle, 1, 1, 1)
    GameTooltip:AddLine("Click to pick from a list. \"none\" leaves it alone when you switch.", 0.62, 0.62, 0.66, true)
    if self.tipMore then GameTooltip:AddLine(self.tipMore, 0.62, 0.62, 0.66, true) end
    GameTooltip:Show()
end

-- The pick list: every choice on its own line, "none" first. One shared frame,
-- opened under the button that was clicked; a click anywhere else closes it.
local pickMenu
local function OpenPick(anchor, options, current, onPick)
    if not pickMenu then
        pickMenu = CreateFrame("Frame", "JaseQoLSpecPick", UIParent)
        pickMenu:SetFrameStrata("DIALOG")
        pickMenu:SetClampedToScreen(true)
        pickMenu:EnableMouse(true)
        UI.Fill(pickMenu, 0.06, 0.06, 0.07, 0.98)
        UI.Border(pickMenu)
        pickMenu.rows = {}
        pickMenu:Hide()
        tinsert(UISpecialFrames, "JaseQoLSpecPick")
        pcall(pickMenu.RegisterEvent, pickMenu, "GLOBAL_MOUSE_DOWN")
        pickMenu:SetScript("OnEvent", function(self)
            if self:IsShown() and not self:IsMouseOver() and not (self.anchor and self.anchor:IsMouseOver()) then
                self:Hide()
            end
        end)
    end
    local m = pickMenu
    if m:IsShown() and m.anchor == anchor then m:Hide() return end
    m.anchor = anchor
    local list = { { label = "|cff" .. UI.MUTED_HEX .. "none|r" } }
    for _, e in ipairs(options) do list[#list + 1] = { label = ROLE_LABEL[e.name] or e.name, value = e.name } end
    for i, e in ipairs(list) do
        local r = m.rows[i]
        if not r then
            r = UI.Button(m, "", 10, 20)
            r.text:SetJustifyH("LEFT")
            m.rows[i] = r
        end
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 3, -3 - (i - 1) * 21)
        r:SetPoint("TOPRIGHT", -3, -3 - (i - 1) * 21)
        r:SetOn(e.value == current)
        r.text:SetText(e.label)
        r:SetScript("OnClick", function()
            m:Hide()
            onPick(e.value)
        end)
        r:Show()
    end
    for i = #list + 1, #m.rows do m.rows[i]:Hide() end
    m:SetSize(math.max(150, anchor:GetWidth() or 150), #list * 21 + 5)
    m:ClearAllPoints()
    m:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    m:Show()
end

-- A picker row: a label and a button that opens the list of choices
local function MakePick(parent, group, field, label, list)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_H)
    row.label = UI.Text(row, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "LEFT")
    row.label:SetPoint("LEFT", 2, 0)
    row.label:SetWidth(64)
    row.label:SetText(label)
    row.btn = UI.Button(row, "", 10, ROW_H - 2)
    row.btn:SetPoint("LEFT", 68, 0)
    row.btn:SetPoint("RIGHT", 0, 0)
    row.btn.arrow = UI.Text(row.btn, 10, 0.7, 0.7, 0.72, "RIGHT")
    row.btn.arrow:SetPoint("RIGHT", -6, 0)
    row.btn.arrow:SetText("v")
    row.btn.text:SetPoint("RIGHT", row.btn.arrow, "LEFT", -4, 0)
    row.btn.tipTitle = ("%s for %s"):format(label, GROUP_NAME[group]:lower())
    row.btn:SetScript("OnEnter", PickTip)
    row.btn:SetScript("OnLeave", UI.HideTip)
    row.btn:SetScript("OnClick", function(self)
        local cfg = Char()[group]
        OpenPick(self, list(), cfg[field], function(value)
            Char()[group][field] = value
            Refresh()
        end)
    end)
    return row
end

local function Build()
    local d = DB()
    win = CreateFrame("Frame", "JaseQoLSpecSwap", UIParent)
    win:SetWidth(W)
    win:SetFrameStrata("MEDIUM")
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        d.pos = { p, rp, x, y }
    end)
    if d.pos then win:SetPoint(d.pos[1], UIParent, d.pos[2], d.pos[3], d.pos[4]) else win:SetPoint("TOPLEFT", UIParent, "LEFT", 16, 30) end   -- (left edge, under the J button)
    UI.Fill(win, 0.045, 0.045, 0.05, 0.94)
    UI.Border(win)

    win.title = UI.Text(win, 12)
    win.title:SetPoint("TOPLEFT", PAD, -6)
    win.title:SetText("Spec swap")

    local close = UI.Button(win, "x", 18, 16)
    close:SetPoint("TOPRIGHT", -4, -4)
    close:SetScript("OnClick", function() d.shown = false; win:Hide() end)

    win.setupBtn = UI.Button(win, "Set up", 54, 16)
    win.setupBtn:SetPoint("RIGHT", close, "LEFT", -4, 0)
    win.setupBtn:SetScript("OnClick", function()
        d.setup = not d.setup
        if pickMenu then pickMenu:Hide() end
        Refresh()
    end)
    win:SetScript("OnHide", function() if pickMenu then pickMenu:Hide() end end)

    win.note = UI.Text(win, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "LEFT")
    win.note:SetWidth(W - 2 * PAD)
    win.note:SetWordWrap(true)   -- (the notes are longer than the panel is wide)

    win.groups = {}
    for g = 1, 2 do
        local b = UI.Button(win, "", W - 2 * PAD, BTN_H)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(BTN_H - 10, BTN_H - 10)
        b.icon:SetPoint("LEFT", 5, 0)
        b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.text:ClearAllPoints()
        b.text:SetPoint("TOPLEFT", BTN_H, -6)
        b.text:SetPoint("TOPRIGHT", -6, -6)
        b.text:SetJustifyH("LEFT")
        b.sub = UI.Text(b, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "LEFT")
        b.sub:SetPoint("BOTTOMLEFT", BTN_H, 6)
        b.sub:SetPoint("BOTTOMRIGHT", -6, 6)
        if b.sub.SetWordWrap then b.sub:SetWordWrap(false) end
        b:SetScript("OnClick", function() Swap(g) end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local name, points = GroupInfo(g)
            GameTooltip:SetText(name .. (points and ("  " .. points) or ""), 1, 1, 1)
            local cfg = Char()[g]
            GameTooltip:AddDoubleLine("Gear set", cfg.set or "none", 0.62, 0.62, 0.66, 1, 1, 1)
            GameTooltip:AddDoubleLine("EllesmereUI profile", cfg.profile or "none", 0.62, 0.62, 0.66, 1, 1, 1)
            GameTooltip:AddDoubleLine("Group role", ROLE_LABEL[cfg.role] or "none", 0.62, 0.62, 0.66, 1, 1, 1)
            GameTooltip:AddLine(ActiveGroup() == g and "Click to put its gear set, profile and role back on."
                or "Click to switch to this spec, with its gear set, profile and role.", 0.62, 0.62, 0.66, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", UI.HideTip)
        b.setRow = MakePick(win, g, "set", "Gear set", GearSets)
        b.profRow = MakePick(win, g, "profile", "Profile", Profiles)
        b.roleRow = MakePick(win, g, "role", "Role", Roles)
        b.roleRow.btn.tipMore = "Your role on group frames. Set when you switch in a party or raid, and when you join one."
        win.groups[g] = b
    end
end

function Refresh()
    if not (win and win:IsShown()) then return end
    local d, c = DB(), Char()
    local active, num = ActiveGroup(), NumGroups()
    local hasEUI = EllesmereUI and EllesmereUI.SwitchProfile and true or false
    win.setupBtn:SetOn(d.setup and true or false)
    local y = -26
    for g = 1, 2 do
        local b, cfg = win.groups[g], c[g]
        local show = g <= num or g == active
        b:SetShown(show)
        b.setRow:SetShown(show and d.setup and true or false)
        b.profRow:SetShown(show and d.setup and hasEUI)
        b.roleRow:SetShown(show and d.setup and true or false)
        if show then
            local name, points = GroupInfo(g)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", PAD, y)
            y = y - BTN_H - 4
            b:SetOn(g == active)
            b.text:SetText(name .. (g == active and "  |cff" .. UI.MUTED_HEX .. "active|r" or ""))
            local set = cfg.set and FindSet(cfg.set)
            -- (the talent points are in the tooltip: the line is short on room)
            local parts = {}
            if cfg.set then parts[#parts + 1] = set and cfg.set or ("|cff" .. UI.BAD .. "" .. cfg.set .. " (gone)|r") end
            if cfg.profile then
                parts[#parts + 1] = (not hasEUI or HasProfile(cfg.profile)) and cfg.profile or ("|cff" .. UI.BAD .. "" .. cfg.profile .. " (gone)|r")
            end
            if ROLE_LABEL[cfg.role] then parts[#parts + 1] = ROLE_LABEL[cfg.role] end
            if not (cfg.set or cfg.profile or cfg.role) then parts[#parts + 1] = "nothing picked yet" end
            b.sub:SetText(table.concat(parts, "  -  "))
            b.icon:SetTexture((set and set.icon) or "Interface\\Icons\\INV_Misc_QuestionMark")
            b.icon:SetDesaturated(g ~= active)
            if d.setup then
                b.setRow:ClearAllPoints()
                b.setRow:SetPoint("TOPLEFT", PAD, y)
                b.setRow:SetPoint("RIGHT", win, "RIGHT", -PAD, 0)
                b.setRow.btn.text:SetText(cfg.set or "|cff" .. UI.MUTED_HEX .. "none|r")
                y = y - ROW_H - 2
                if hasEUI then
                    b.profRow:ClearAllPoints()
                    b.profRow:SetPoint("TOPLEFT", PAD, y)
                    b.profRow:SetPoint("RIGHT", win, "RIGHT", -PAD, 0)
                    b.profRow.btn.text:SetText(cfg.profile or "|cff" .. UI.MUTED_HEX .. "none|r")
                    y = y - ROW_H - 2
                end
                b.roleRow:ClearAllPoints()
                b.roleRow:SetPoint("TOPLEFT", PAD, y)
                b.roleRow:SetPoint("RIGHT", win, "RIGHT", -PAD, 0)
                b.roleRow.btn.text:SetText(ROLE_LABEL[cfg.role] or "|cff" .. UI.MUTED_HEX .. "none|r")
                y = y - ROW_H - 2
                y = y - 4
            end
        end
    end
    local note
    if num < 2 then
        note = "Dual Specialization isn't learned on this character."
    elseif d.setup and #GearSets() == 0 then
        note = "No gear sets yet: save one in the character window's equipment manager."
    elseif d.setup and not hasEUI then
        note = "EllesmereUI isn't loaded, so there are no profiles to pick."
    end
    win.note:SetShown(note ~= nil)
    if note then
        win.note:ClearAllPoints()
        win.note:SetPoint("TOPLEFT", PAD, y)
        win.note:SetText(note)
        y = y - math.max(12, win.note:GetStringHeight() or 12) - 4
    end
    win:SetHeight(-y + PAD - 4)
end

local function Show(on)
    if not win then Build() end
    DB().shown = on and true or false
    win:SetShown(on and true or false)
    if on then Refresh() end
end

-- Is the panel to show at login? As you left it. Never shown or set up (a new
-- install): it starts hidden; the J button's menu, the JaseTools window's
-- Panels list and /jspec show it.
local function WantShown()
    local d = DB()
    if d.shown == nil then
        local used = d.pos ~= nil
        for _, c in pairs(d.chars) do
            for g = 1, 2 do
                local cfg = type(c) == "table" and c[g]
                if type(cfg) == "table" and (cfg.set or cfg.profile or cfg.role) then used = true end
            end
        end
        d.shown = used
    end
    return d.shown
end

-------------------------------------------------------------------------------
--  Events: the switch landing, combat ending, gear sets changing
-------------------------------------------------------------------------------
local ev = CreateFrame("Frame")
local queued

-- A change of spec group, however it was made, brings its gear set and
-- profile along (a moment later: the game is still settling the talents).
local function Look()
    queued = false
    if not enabled then return end
    local g = ActiveGroup()
    if last and g ~= last then
        last = g
        JQ.Try("spec swap: gear set and profile", Apply, g)
    end
    last = g
    JQ.Try("spec swap window", Refresh)
end

ev:SetScript("OnEvent", function(_, event)
    if not enabled then return end
    if event == "PLAYER_REGEN_ENABLED" then
        if pending then
            local g = pending
            pending = nil
            -- only if that's still the spec you're in
            if g == ActiveGroup() then JQ.Try("spec swap: after the fight", Apply, g) end
        end
        if roleWait then
            roleWait = nil
            local g = ActiveGroup()
            if SetRole(g) then JQ.Print(("%s: role %s."):format((GroupInfo(g)), ROLE_LABEL[Char()[g].role])) end
        end
        return
    end
    if event == "GROUP_ROSTER_UPDATE" then
        -- joining a party or raid: the active spec's role goes on (once, so a
        -- role you or the leader change afterwards stays)
        local now = InGroup()
        if now and grouped == false then
            if InCombatLockdown() then
                roleWait = true
            else
                local g = ActiveGroup()
                if SetRole(g) then JQ.Print(("%s: role %s."):format((GroupInfo(g)), ROLE_LABEL[Char()[g].role])) end
            end
        end
        grouped = now
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then grouped = InGroup() end
    if not queued then
        queued = true
        C_Timer.After(0.4, Look)
    end
end)

local EVENTS = { "PLAYER_ENTERING_WORLD", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED",
    "EQUIPMENT_SETS_CHANGED", "EQUIPMENT_SWAP_FINISHED", "PLAYER_REGEN_ENABLED", "GROUP_ROSTER_UPDATE" }

local function Enable()
    enabled = true
    for _, e in ipairs(EVENTS) do pcall(ev.RegisterEvent, ev, e) end   -- (an event this client doesn't know is skipped)
    last, grouped, roleWait = nil, nil, nil
    if IsLoggedIn and IsLoggedIn() then
        last = ActiveGroup()
        grouped = InGroup()
        if WantShown() then Show(true) end
    end
end

local function Disable()
    enabled = false
    ev:UnregisterAllEvents()
    pending, roleWait = nil, nil
    if win then win:Hide() end
end

-- the window comes up at login when it was left open (and the first time)
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    if not enabled then return end
    last = ActiveGroup()
    if WantShown() then JQ.Try("spec swap window", Show, true) end
end)

JQ.byKey[KEY].onLoad = function(on) if on then Enable() end end
JQ.byKey[KEY].onEnable = Enable
JQ.byKey[KEY].onDisable = Disable

-- For the loot wishlist's character panel: the gear of a spec by its name
-- ("Holy"). The gear set picked here for the spec group whose leading talent
-- tree has that name; else one picked here whose own name says the spec; else
-- any gear set named after it. { name = the set's, items = { [slot ID] = item
-- ID }, active = that spec group is the one you're in }, or nil.
JQ.SpecSwap = {}

-- For the loot wishlist: which of these spec names ({ "Holy", "Protection",
-- ... }) is the spec group you are in. Its leading talent tree's name; else the
-- gear set picked here for it, when its name says a spec ("Prot" is
-- Protection). nil when neither tells.
function JQ.SpecSwap.ActiveSpec(specs)
    local g = ActiveGroup()
    local name = GroupInfo(g)
    if type(name) == "string" then
        for _, s in ipairs(specs) do
            if s:lower() == name:lower() then return s end
        end
    end
    if not JQ.IsEnabled(KEY) then return nil end
    local c = Char()
    local set = c[g] and c[g].set
    if type(set) ~= "string" then return nil end
    set = set:lower()
    for _, s in ipairs(specs) do
        if set:find(s:lower(), 1, true) then return s end
    end
    if #set >= 3 then
        for _, s in ipairs(specs) do
            if s:lower():sub(1, #set) == set then return s end
        end
    end
    return nil
end
function JQ.SpecSwap.GearFor(spec)
    local ES = C_EquipmentSet
    if type(spec) ~= "string" or spec == "" or not (ES and ES.GetItemIDs) then return nil end
    local want = spec:lower()
    local found, group
    if JQ.IsEnabled(KEY) then
        local c = Char()
        for g = 1, NumGroups() do
            local name = GroupInfo(g)
            if not found and c[g].set and type(name) == "string" and name:lower() == want then
                found, group = FindSet(c[g].set), g
            end
        end
        for g = 1, NumGroups() do
            if not found and c[g].set and c[g].set:lower():find(want, 1, true) then
                found, group = FindSet(c[g].set), g
            end
        end
    end
    if not found then
        for _, set in ipairs(GearSets()) do
            if not found and set.name:lower():find(want, 1, true) then found = set end
        end
    end
    if not found then return nil end
    local ok, ids = pcall(ES.GetItemIDs, found.id)
    if not ok or type(ids) ~= "table" then return nil end
    local items = {}
    for slot, id in pairs(ids) do
        if type(slot) == "number" and type(id) == "number" and id > 0 then items[slot] = id end
    end
    return { name = found.name, items = items, active = group ~= nil and group == ActiveGroup() }
end

-- The JaseTools window's menu and the J button's micro menu
JQ.Hub.Register({
    key = "specSwapNow", label = "Swap spec", group = "Panels", microOnly = true, micro = "Swap spec",
    icon = "Interface\\Icons\\Ability_DualWield",
    tip = "Switches to your other spec, with its gear set and the rest of what Spec swap is set up to bring.",
    enabled = function() return JQ.IsEnabled(KEY) end,
    click = function() Swap(ActiveGroup() == 1 and 2 or 1) end,
})
JQ.Hub.Register({
    key = "specSwapPanel", label = "Spec swap", group = "Panels", micro = "Spec panel",
    icon = "Interface\\Icons\\INV_Misc_Book_09",
    tip = "Shows or hides the Spec swap panel (/jspec).",
    enabled = function() return JQ.IsEnabled(KEY) end,
    click = function() Show(not (win and win:IsShown())) end,
    on = function() return win ~= nil and win:IsShown() end,
})

-- Reset panel positions
UI.OnResetPositions(function()
    if not JaseQoLDB then return end
    DB().pos = nil
    if win then
        win:ClearAllPoints()
        win:SetPoint("TOPLEFT", UIParent, "LEFT", 16, 30)
    end
end)

SLASH_JASEQOLSPEC1 = "/jspec"
SlashCmdList.JASEQOLSPEC = function(msg)
    msg = strtrim(msg or ""):lower()
    if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return end
    if msg == "swap" then
        Swap(ActiveGroup() == 1 and 2 or 1)
    elseif msg == "1" or msg == "2" then
        Swap(tonumber(msg))
    else
        Show(not (win and win:IsShown()))
    end
end
