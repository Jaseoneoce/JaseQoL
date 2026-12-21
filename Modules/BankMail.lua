-------------------------------------------------------------------------------
--  JaseTools: Send mats to bank alts
--
--  Setup (/jmats, or "Setup" on the mailbox panel):
--    * Categories = professions (+ "Bank" for anything a pure bank alt keeps).
--    * Assign items to one or more categories: drop an item on the box, or add
--      it (or a whole item type) from the "In your bags" list.
--    * Who gets what: each alt receives the categories of the professions it
--      has (read by Alt tracking); tick or untick categories per alt to change it.
--  Mailbox: a panel beside the mail window lists your alts on this realm and
--  faction. Pick one, check the list of what will go, press "Send mats": every
--  unbound stack in your bags assigned to that alt's categories is mailed,
--  12 attachments per mail, as many mails as needed.
--
--  JaseQoLDB.bankMail = { mats = {[itemID] = {[category]=true}},
--    receives = {[realm] = {[alt] = {[category]=true|false}}}, lastAlt,
--    boeGear = {[category]=bool}, recipes = {[category]=bool} }
-------------------------------------------------------------------------------
local _, JQ = ...
local KEY = "bankMail"

JQ.AddModule({
    key = KEY,
    label = "Send mats to bank alts",
    description = "At the mailbox, send materials to the alt with that profession in one click (/jmats). Needs Alt tracking.",
    longDescription = "Assign materials to professions, then send them from the mailbox to the alt with that profession in one click. /jmats sets it up. Needs Alt tracking.",
    default = true,
})

local UI = JQ.UI
local Alts
local db
local C = C_Container
local MAX_ATTACH = ATTACHMENTS_MAX_SEND or 12
local BANK_CAT = "Bank"

local function Categories()
    local out = {}
    for _, p in ipairs(Alts.PROFESSIONS) do out[#out + 1] = p end
    out[#out + 1] = BANK_CAT
    return out
end

-------------------------------------------------------------------------------
--  Rules
-------------------------------------------------------------------------------
local function ReceivesTable(alt)
    local realm = Alts.Realm()
    db.receives[realm] = db.receives[realm] or {}
    db.receives[realm][alt] = db.receives[realm][alt] or {}
    return db.receives[realm][alt]
end

-- Does this alt get this category? Override first, else "has the profession".
local function Receives(alt, cat)
    local o = ReceivesTable(alt)[cat]
    if o ~= nil then return o end
    local data = Alts.RealmTable()[alt]
    return data and data.profs and data.profs[cat] ~= nil or false
end

-- Switch whether alt gets cat; going back to the default clears the override.
local function ToggleReceive(alt, cat)
    local t = ReceivesTable(alt)
    local data = Alts.RealmTable()[alt]
    local default = data and data.profs and data.profs[cat] ~= nil or false
    local now = not Receives(alt, cat)
    if now ~= default then t[cat] = now else t[cat] = nil end
end

-- Who gets cat, as shown in the category list: "Po T.", "Po T. +1", or nil.
local function WhoSummary(cat)
    local names = {}
    for _, e in ipairs(Alts.List(true)) do
        if Receives(e.name, cat) then
            names[#names + 1] = ("|cff%s%s|r"):format(UI.ClassHex(e.data.class), e.display)
        end
    end
    if #names == 0 then return nil, 0 end
    return names[1] .. (#names > 1 and ("|cff" .. UI.MUTED_HEX .. " +" .. (#names - 1) .. "|r") or ""), #names
end

local function AltCategories(alt)
    local out = {}
    for _, c in ipairs(Categories()) do
        if Receives(alt, c) then out[#out + 1] = c end
    end
    return out
end

local function ItemGoesTo(id, alt)
    local cats = db.mats[id]
    if not cats then return false end
    for c in pairs(cats) do
        if Receives(alt, c) then return true end
    end
    return false
end

-- "Also send all BoE gear" per category (Enchanting on by default):
-- unbound Bind-on-Equip weapons and armour go to alts receiving that category.
local GetItemInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local BIND_ON_EQUIP = (Enum and Enum.ItemBind and Enum.ItemBind.OnEquip) or 2
local GEAR_CLASS = { [2] = true, [4] = true }   -- Weapon, Armor

local function BoEGearOn(cat)
    local v = db.boeGear[cat]
    if v == nil then return cat == "Enchanting" end
    return v
end

local function IsBoEGear(link)
    if not link then return false end
    local _, _, _, _, _, _, _, _, _, _, _, classID, _, bindType = GetItemInfoFn(link)
    return bindType == BIND_ON_EQUIP and GEAR_CLASS[classID] or false
end

local function GetsBoEGear(alt)
    for _, c in ipairs(Categories()) do
        if BoEGearOn(c) and Receives(alt, c) then return true end
    end
    return false
end

-- "Also send its recipes" per profession (on by default): unbound recipes
-- (patterns, plans, schematics, formulas...) go to alts receiving the
-- profession they teach. Keyed by the Recipe item class's subclass ID.
local InstantFn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local RECIPE_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Recipe) or 9
local RECIPE_CAT = {
    [1] = "Leatherworking", [2] = "Tailoring", [3] = "Engineering",
    [4] = "Blacksmithing", [5] = "Cooking", [6] = "Alchemy",
    [7] = "First Aid", [8] = "Enchanting", [9] = "Fishing",
}
local HAS_RECIPES = {}
for _, c in pairs(RECIPE_CAT) do HAS_RECIPES[c] = true end

local function RecipesOn(cat)
    if not HAS_RECIPES[cat] then return false end
    local v = db.recipes[cat]
    if v == nil then return true end
    return v
end

-- The profession an item teaches, or nil if it isn't a profession recipe.
local function RecipeCategory(id)
    if not id then return nil end
    local _, _, _, _, _, classID, subClassID = InstantFn(id)
    return classID == RECIPE_CLASS and RECIPE_CAT[subClassID] or nil
end

local function RecipeGoesTo(id, alt)
    local cat = RecipeCategory(id)
    return cat ~= nil and RecipesOn(cat) and Receives(alt, cat)
end

local function Assign(id, cat, on)
    if not id or not cat then return end
    db.mats[id] = db.mats[id] or {}
    db.mats[id][cat] = on and true or nil
    if not next(db.mats[id]) then db.mats[id] = nil end
end

-- Stacks in my bags for an alt: { {bag, slot, id, count}, ... } (unbound only).
-- Items a quest in this character's log needs stay here: kept = {[id] = true}.
local function StacksFor(alt)
    local out, kept = {}, {}
    local boe = GetsBoEGear(alt)
    local quest = {}
    if JQ.QuestReserve then
        local ok, t = pcall(JQ.QuestReserve)
        if ok and t then quest = t end
    end
    for _, bag in ipairs(Alts.BagIDs()) do
        local n = (C and C.GetContainerNumSlots and C.GetContainerNumSlots(bag)) or 0
        for slot = 1, n do
            local id, count, isBound, link = Alts.SlotInfo(bag, slot)
            if id and not isBound and (ItemGoesTo(id, alt) or RecipeGoesTo(id, alt) or (boe and IsBoEGear(link))) then
                if quest[id] then
                    kept[id] = true
                else
                    out[#out + 1] = { bag = bag, slot = slot, id = id, count = count or 1 }
                end
            end
        end
    end
    return out, kept
end

-------------------------------------------------------------------------------
--  Sending (12 attachments per mail, next mail after MAIL_SEND_SUCCESS)
-------------------------------------------------------------------------------
local job          -- { to, queue, sentNow = {[id]=n}, mails, cancelled }
local panel        -- mailbox panel (forward)

-- On the panel (two lines, wrapped) and, unless it's a progress line, in chat.
local function Status(text, quiet)
    if panel and panel.status then panel.status:SetText(text or "") end
    if text and text ~= "" and not quiet then JQ.Print(text) end
end

local function FirstFreeAttachSlot()
    for i = 1, MAX_ATTACH do
        if not HasSendMailItem(i) then return i end
    end
end

local function AnyAttached()
    for i = 1, MAX_ATTACH do
        if HasSendMailItem(i) then return true end
    end
    return false
end

-- Send to all: every alt with something in your bags, one after another.
local all          -- { list = { alt, ... }, at = the one being sent to, done = how many got mail }
local NextAll      -- forward

-- A plan open on the Plans tab: where to go once the mail here is done.
local function NextLogin()
    local R = JQ.Requests
    local ok, text = pcall(function() return R and R.NextLogin and R.NextLogin() end)
    return ok and type(text) == "string" and (" Next: " .. text .. ".") or ""
end

-- ok: the send went through (Send to all goes on to the next alt).
local function Finish(msg, ok)
    if job and job.to and next(job.sent) then Alts.AddMail(job.to, job.sent) end
    job = nil
    if all and ok then
        Status(msg, true)
        -- (starting = NextAll is calling: it goes on by itself)
        if not all.starting then C_Timer.After(0.6, function() NextAll() end) end
    else
        all = nil
        Status(msg .. (ok and NextLogin() or ""))
    end
    if panel then panel:Refresh() end
end

local SendNext

local function OpenSendTab()
    if MailFrameTab2 and MailFrameTab2.Click and not (SendMailFrame and SendMailFrame:IsShown()) then
        MailFrameTab2:Click()
    end
end

function SendNext()
    if not job then return end
    if not (MailFrame and MailFrame:IsShown()) then return Finish("Mailbox closed: stopped.") end
    OpenSendTab()
    local attached, batch = 0, {}
    while attached < MAX_ATTACH and #job.queue > 0 do
        local e = table.remove(job.queue, 1)
        local id, count, isBound = Alts.SlotInfo(e.bag, e.slot)
        if id == e.id and not isBound then
            local slotIndex = FirstFreeAttachSlot()
            if not slotIndex then break end
            ClearCursor()
            C.PickupContainerItem(e.bag, e.slot)
            ClickSendMailItemButton(slotIndex)
            ClearCursor()
            attached = attached + 1
            batch[id] = (batch[id] or 0) + (count or 1)
        end
    end
    if attached == 0 then
        return Finish(job.mails > 0 and ("Done here: " .. job.mails .. " mail(s) sent to " .. Alts.Display(job.to) .. ".") or "Nothing left to send.", true)
    end
    local price = GetSendMailPrice and GetSendMailPrice() or 0
    if price > GetMoney() then
        ClearSendMail()
        return Finish("Not enough money for postage.")
    end
    job.batch = batch
    job.mails = job.mails + 1
    local cats = table.concat(AltCategories(job.to), ", ")
    Status(("%sSending mail %d to %s..."):format(all and ("Alt %d of %d. "):format(all.at, #all.list) or "",
        job.mails, Alts.Display(job.to)), true)
    -- (no body text: a mail with a body stays in the inbox after its items are taken)
    -- (the name and subject also go on the page: if the game refuses the send,
    -- the mail is ready and one press of Send finishes it)
    local to, subject = Alts.MailName(job.to), "Mats" .. (cats ~= "" and (": " .. cats) or "")
    if SendMailNameEditBox and SendMailNameEditBox.SetText then SendMailNameEditBox:SetText(to) end
    if SendMailSubjectEditBox and SendMailSubjectEditBox.SetText then SendMailSubjectEditBox:SetText(subject) end
    SendMail(to, subject, "")
end

local function StartSend(alt)
    if job then return end
    if not (MailFrame and MailFrame:IsShown()) then return end
    if alt == Alts.MyName() then return end
    if InCombatLockdown() then Status("Not in combat.") return end
    OpenSendTab()
    if AnyAttached() then
        Status("Clear the attachments already on the Send Mail page first.")
        return
    end
    local queue, kept = StacksFor(alt)
    if next(kept) then
        local names = {}
        for id in pairs(kept) do names[#names + 1] = (UI.ItemNameQuality(id)) end
        table.sort(names)
        JQ.Print("Kept for your quests, not sent: " .. table.concat(names, ", ") .. ".")
    end
    if #queue == 0 then Status("Nothing in your bags for " .. Alts.Display(alt)) return end
    if not Alts.HasFullName(alt) then JQ.Try("send mats: learning names", Alts.LearnNames) end
    if not Alts.HasFullName(alt) then
        Status("Can't send yet: mail needs " .. alt .. "'s full name. Log in on " .. alt .. " once so JaseTools learns their last name.")
        return
    end
    job = { to = alt, queue = queue, sent = {}, mails = 0 }
    SendNext()
end

-- The alts with something in your bags for them, in the panel's order.
local function AltsWithMats()
    local out = {}
    for _, e in ipairs(Alts.List(true)) do
        if e.name ~= Alts.MyName() then
            local stacks = StacksFor(e.name)
            if #stacks > 0 then out[#out + 1] = { name = e.name, display = e.display, stacks = #stacks } end
        end
    end
    return out
end

function NextAll()
    if not all or job then return end
    if not (MailFrame and MailFrame:IsShown()) then
        all = nil
        Status("Mailbox closed: stopped.")
        if panel then panel:Refresh() end
        return
    end
    while all do
        all.at = all.at + 1
        local alt = all.list[all.at]
        if not alt then
            local n = all.done
            all = nil
            Status(("Done here: mail sent to %d alt%s.%s"):format(n, n == 1 and "" or "s", NextLogin()))
            break
        end
        db.lastAlt = alt
        all.starting = true
        local ok = JQ.Try("send mats: send to all", StartSend, alt)
        if not all then break end   -- (stopped, or the send failed outright)
        all.starting = nil
        if not ok then all = nil; break end
        if job then all.done = all.done + 1; break end
        -- nothing went (nothing left for this one, or its full name isn't known): the next alt
    end
    if panel then panel:Refresh() end
end

local function StartAll()
    if job or all then return end
    if not (MailFrame and MailFrame:IsShown()) then return end
    if InCombatLockdown() then Status("Not in combat.") return end
    OpenSendTab()
    if AnyAttached() then
        Status("Clear the attachments already on the Send Mail page first.")
        return
    end
    local list = {}
    for _, e in ipairs(AltsWithMats()) do list[#list + 1] = e.name end
    if #list == 0 then Status("Nothing in your bags for any alt.") return end
    all = { list = list, at = 0, done = 0 }
    NextAll()
end

-- Stop: the mail on its way is the last one.
local function StopAll()
    if not all then return end
    all = nil
    if job then job.queue = {} end
    Status("Stopping: the mail being sent now is the last.", true)
    if panel then panel:Refresh() end
end

local ev = CreateFrame("Frame")
ev:SetScript("OnEvent", function(_, event)
    if event == "MAIL_SHOW" then
        if panel then panel:Refresh() end
        return
    end
    if not job then return end
    if event == "MAIL_SEND_SUCCESS" then
        for id, n in pairs(job.batch or {}) do job.sent[id] = (job.sent[id] or 0) + n end
        job.batch = nil
        C_Timer.After(0.4, SendNext)
    elseif event == "MAIL_FAILED" then
        ClearSendMail()
        Finish("The mail failed: stopped after " .. (job.mails - 1) .. " mail(s).")
    elseif event == "MAIL_CLOSED" then
        Finish("Mailbox closed: stopped.")
    end
end)

-------------------------------------------------------------------------------
--  Mailbox panel
-------------------------------------------------------------------------------
local OpenSetup

local function BuildPanel()
    panel = CreateFrame("Frame", "JaseQoLSendMats", MailFrame)
    panel:SetSize(270, 430)
    -- Beside the mail window, or beside EllesmereUI's alt list when it sits
    -- on the right of the Send Mail page.
    -- Right of everything the mailbox has open: the mail window, an open
    -- letter (OpenMailFrame, shown beside it while reading a mail) and
    -- EllesmereUI's alt list. With no room on the right of the screen it goes
    -- on the left of the leftmost of them instead.
    local hooked = setmetatable({}, { __mode = "k" })
    local function Watch(f)
        if f and not hooked[f] and f.HookScript then
            hooked[f] = true
            local again = function() C_Timer.After(0, function() panel.anchorSig = nil; panel:Reanchor() end) end
            f:HookScript("OnShow", again)
            f:HookScript("OnHide", again)
        end
    end
    function panel:Reanchor()
        local frames = { MailFrame }
        local letter, eui = _G.OpenMailFrame, _G.EllesmereUIMailAltList
        Watch(letter); Watch(eui)
        if letter and letter:IsVisible() then frames[#frames + 1] = letter end
        if eui and eui:IsVisible() then frames[#frames + 1] = eui end
        local rightmost, leftmost = MailFrame, MailFrame
        for _, f in ipairs(frames) do
            local r, l = f:GetRight(), f:GetLeft()
            if r and rightmost:GetRight() and r > rightmost:GetRight() then rightmost = f end
            if l and leftmost:GetLeft() and l < leftmost:GetLeft() then leftmost = f end
        end
        local side = "right"
        local sw = UIParent:GetRight()
        local rr = rightmost:GetRight()
        if rr and sw and rr + 8 + self:GetWidth() > sw then side = "left" end
        local to = side == "right" and rightmost or leftmost
        local sig = tostring(to) .. side
        if self.anchorSig == sig then return end
        self.anchorSig = sig
        self:ClearAllPoints()
        if side == "right" then
            self:SetPoint("TOPLEFT", to, "TOPRIGHT", 8, 0)
        else
            self:SetPoint("TOPRIGHT", to, "TOPLEFT", -8, 0)
        end
        -- the plan popout sits beside this panel while it is on the right
        if JQ.QueuePlanPopout then JQ.QueuePlanPopout() end
    end
    panel:Reanchor()
    UI.Surface(panel)   -- (it floats beside the game's mail window)
    panel:EnableMouse(true)

    local title = UI.Text(panel, 13, UI.Accent())
    title:SetPoint("TOPLEFT", 10, -8)
    title:SetText("Send mats")
    local setup = UI.Button(panel, "Setup", 60, 20)
    setup:SetPoint("TOPRIGHT", -8, -6)
    setup:SetScript("OnClick", function() OpenSetup() end)

    local altHead = UI.Heading(panel, "Send to")
    altHead:SetPoint("TOPLEFT", 10, -34)

    panel.altButtons = {}
    panel.altArea = CreateFrame("Frame", nil, panel)
    panel.altArea:SetPoint("TOPLEFT", 8, -50)
    panel.altArea:SetPoint("TOPRIGHT", -8, -50)
    panel.altArea:SetHeight(10)

    panel.listHead = UI.Text(panel, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    panel.listHead:SetPoint("TOPLEFT", panel.altArea, "BOTTOMLEFT", 2, -10)
    panel.listHead:SetPoint("RIGHT", panel, "RIGHT", -10, 0)
    panel.listHead:SetWordWrap(true)   -- (the hints are longer than the panel is wide)

    local box = UI.Panel(panel)
    box:SetPoint("TOPLEFT", panel.listHead, "BOTTOMLEFT", -2, -4)
    box:SetPoint("RIGHT", -8, 0)
    box:SetPoint("BOTTOM", 0, 102)
    panel.box = box
    -- The list is as tall as what is in it (up to LIST_MAX rows, then it
    -- scrolls; no box at all when there is nothing), and the panel with it.
    local ROW_H, LIST_MAX = 24, 12
    function panel:Fit(nItems)
        local rows = math.min(nItems or 0, LIST_MAX)
        local boxH = rows > 0 and (rows * ROW_H + 6) or 0
        self.box:SetShown(rows > 0)
        local headH = math.max(12, self.listHead:GetStringHeight() or 12)
        self:SetHeight(50 + self.altArea:GetHeight() + 10 + headH + 4 + boxH + (rows > 0 and 102 or 96))
    end
    panel.list = UI.List(box, ROW_H, function(L)
        local row = CreateFrame("Button", nil, L)
        UI.Hover(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("LEFT", 4, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.count = UI.Text(row, 12, UI.INK[1], UI.INK[2], UI.INK[3], "RIGHT")
        row.count:SetPoint("RIGHT", -6, 0)
        row.name = UI.Text(row, 12)
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.name:SetPoint("RIGHT", row.count, "LEFT", -6, 0)
        row:SetScript("OnEnter", UI.ItemEnter)
        row:SetScript("OnLeave", UI.HideTip)
        row:SetScript("OnClick", UI.ItemClick)
        return row
    end, function(row, d)
        row.itemID = d.id
        row.icon:SetTexture(UI.ItemIcon(d.id))
        local name, q = UI.ItemNameQuality(d.id)
        row.name:SetText(name)
        row.name:SetTextColor(UI.QualityColor(q))
        row.count:SetText(d.count .. (d.stacks > 1 and ("  |cff" .. UI.MUTED_HEX .. "(" .. d.stacks .. ")|r") or ""))
    end)
    panel.list:SetPoint("TOPLEFT", 3, -3)
    panel.list:SetPoint("BOTTOMRIGHT", -3, 3)

    panel.summary = UI.Text(panel, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
    panel.summary:SetPoint("BOTTOMLEFT", 10, 82)
    panel.summary:SetPoint("RIGHT", -10, 0)

    panel.send = UI.Button(panel, "Send mats", 120, 26)
    panel.send:SetPoint("BOTTOMLEFT", 10, 50)
    -- every alt in turn, without picking each one
    panel.sendAll = UI.Button(panel, "Send to all", 120, 26)
    panel.sendAll:SetPoint("BOTTOMRIGHT", -10, 50)
    panel.sendAll:SetScript("OnClick", function()
        if all then StopAll() else StartAll() end
    end)
    panel.sendAll:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        if all then
            GameTooltip:SetText("Stop", UI.INK[1], UI.INK[2], UI.INK[3])
            GameTooltip:AddLine("Stops after the mail being sent now.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        else
            GameTooltip:SetText("Send to all", UI.INK[1], UI.INK[2], UI.INK[3])
            local list = AltsWithMats()
            if #list == 0 then
                GameTooltip:AddLine("Nothing in your bags is assigned to any alt (Setup assigns materials).", UI.INK[1], UI.INK[2], UI.INK[3], true)
            else
                GameTooltip:AddLine("Mails every alt its materials, one alt after another:", UI.INK[1], UI.INK[2], UI.INK[3], true)
                for _, e in ipairs(list) do
                    GameTooltip:AddDoubleLine(e.display, e.stacks .. (e.stacks == 1 and " stack" or " stacks"), UI.INK[1], UI.INK[2], UI.INK[3], UI.MUTED[1], UI.MUTED[2], UI.MUTED[3])
                end
            end
        end
        GameTooltip:Show()
    end)
    panel.sendAll:SetScript("OnLeave", UI.HideTip)
    panel.send:SetScript("OnEnter", function(self)
        if self:IsEnabled() then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Send mats", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine((job and "Sending now: wait for it to finish.")
            or (db.lastAlt and "Nothing in your bags is assigned to this alt (Setup assigns materials).")
            or "Pick an alt above first.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end)
    panel.send:SetScript("OnLeave", UI.HideTip)
    panel.send:SetScript("OnClick", function()
        if db.lastAlt then StartSend(db.lastAlt) end
    end)

    panel.status = UI.Text(panel, 11, UI.WARN_RGB[1], UI.WARN_RGB[2], UI.WARN_RGB[3])
    panel.status:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 8, 47)
    panel.status:SetPoint("BOTTOMRIGHT", -8, 2)
    panel.status:SetJustifyH("CENTER")
    panel.status:SetJustifyV("TOP")
    panel.status:SetWordWrap(true)
    if panel.status.SetMaxLines then panel.status:SetMaxLines(3) end

    function panel:Refresh()
        if not self:IsShown() then return end
        self:Reanchor()
        -- Only the alts something in your bags goes to are listed.
        local withMats, anyMats = {}, false
        for _, e in ipairs(AltsWithMats()) do withMats[e.name], anyMats = e.stacks, true end
        local alts, known = {}, 0
        for _, e in ipairs(Alts.List(true)) do
            if e.name ~= Alts.MyName() then
                known = known + 1
                if withMats[e.name] then alts[#alts + 1] = e end
            end
        end
        -- the one picked has nothing (left) to send: go to the first that has
        local valid = false
        for _, e in ipairs(alts) do if e.name == db.lastAlt then valid = true end end
        if not valid and alts[1] and not job then
            db.lastAlt = alts[1].name
            valid = true
        end
        -- alt buttons, two per row. With many alts they go down to one line
        -- each (what an alt gets is in its tooltip) and the panel grows, so
        -- the item list and the Send button always keep their room.
        for _, b in ipairs(self.altButtons) do b:Hide() end
        local w = (self.altArea:GetWidth() - 6) / 2
        local compact = #alts > 8
        local bh, pitch = compact and 22 or 36, compact and 26 or 40
        for i, e in ipairs(alts) do
            local b = self.altButtons[i]
            if not b then
                b = UI.Button(self.altArea, "", w, bh)
                b.sub = UI.Text(b, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "CENTER")
                b.sub:SetPoint("BOTTOMLEFT", 4, 4); b.sub:SetPoint("BOTTOMRIGHT", -4, 4)
                b:SetScript("OnClick", function(self2)
                    db.lastAlt = self2.alt
                    panel.status:SetText("")
                    panel:Refresh()
                end)
                b:SetScript("OnEnter", function(self2)
                    GameTooltip:SetOwner(self2, "ANCHOR_RIGHT")
                    GameTooltip:SetText(Alts.Display(self2.alt), UI.INK[1], UI.INK[2], UI.INK[3])
                    local cats = AltCategories(self2.alt)
                    GameTooltip:AddLine(#cats > 0 and ("Gets: " .. table.concat(cats, ", "))
                        or "Nothing assigned yet: press Setup.", UI.INK[1], UI.INK[2], UI.INK[3], true)
                    local n = self2.stacks or 0
                    if n > 0 then
                        GameTooltip:AddLine(("In your bags for them: %d stack%s."):format(n, n == 1 and "" or "s"), UI.GOOD_RGB[1], UI.GOOD_RGB[2], UI.GOOD_RGB[3], true)
                    end
                    GameTooltip:Show()
                end)
                b:SetScript("OnLeave", UI.HideTip)
                self.altButtons[i] = b
            end
            b.alt = e.name
            b:SetSize(w, bh)
            b:ClearAllPoints()
            local col, rowI = (i - 1) % 2, math.floor((i - 1) / 2)
            b:SetPoint("TOPLEFT", col * (w + 6), -rowI * pitch)
            b.text:ClearAllPoints()
            if compact then
                b.text:SetPoint("LEFT", 4, 0); b.text:SetPoint("RIGHT", -4, 0)
            else
                b.text:SetPoint("TOPLEFT", 4, -4); b.text:SetPoint("TOPRIGHT", -4, -4)
            end
            b.text:SetText(("|cff%s%s|r"):format(UI.ClassHex(e.data.class), e.display))
            local cats = AltCategories(e.name)
            b.sub:SetText(#cats > 0 and table.concat(cats, ", ") or "|cff" .. UI.BAD .. "nothing assigned|r")
            b.sub:SetShown(not compact)
            b.stacks = withMats[e.name] or 0
            b:SetOn(db.lastAlt == e.name)
            b:Show()
        end
        local altH = math.max(1, math.ceil(#alts / 2) * pitch)
        self.altArea:SetHeight(altH)
        -- Send to all (Stop while it runs)
        self.sendAll.text:SetText(all and "Stop" or "Send to all")
        self.sendAll:SetOn(all ~= nil)
        self.sendAll:SetEnabledLook(all ~= nil or (not job and anyMats))

        if #alts == 0 then
            self.listHead:SetText(known == 0 and "Log in on your alts once so JaseTools knows them."
                or "Nothing in your bags for any alt. Setup picks what goes to whom.")
            self:Fit(0)
            self.list:SetItems({})
            self.summary:SetText("")
            self.send:SetEnabledLook(false)
            return
        end
        if not valid then
            self.listHead:SetText("Pick an alt to see what goes to them.")
            self:Fit(0)
            self.list:SetItems({})
            self.summary:SetText("")
            self.send:SetEnabledLook(false)
            return
        end
        local stacks, kept = StacksFor(db.lastAlt)
        local nKept = 0
        for _ in pairs(kept or {}) do nKept = nKept + 1 end
        local byId, items = {}, {}
        for _, s in ipairs(stacks) do
            local it = byId[s.id]
            if not it then
                it = { id = s.id, count = 0, stacks = 0 }
                byId[s.id] = it
                items[#items + 1] = it
            end
            it.count = it.count + s.count
            it.stacks = it.stacks + 1
        end
        table.sort(items, function(a, b) return UI.ItemNameQuality(a.id) < UI.ItemNameQuality(b.id) end)
        self.listHead:SetText("In your bags for " .. Alts.Display(db.lastAlt))
        self:Fit(#items)
        self.list:SetItems(items)
        local mails = math.ceil(#stacks / MAX_ATTACH)
        self.summary:SetText((#stacks == 0 and "Nothing in your bags for them right now."
            or (#stacks .. " stacks  •  " .. mails .. " mail" .. (mails > 1 and "s" or "")))
            .. (nKept > 0 and ("  •  " .. UI.Color(UI.WARN, ("%d kept for quests"):format(nKept))) or ""))
        self.send:SetEnabledLook(#stacks > 0 and not job and not all)
    end

    panel:SetScript("OnShow", function(self) self:Refresh() end)
    -- follow EllesmereUI's alt list as it appears / moves (Send tab)
    if SendMailFrame then
        SendMailFrame:HookScript("OnShow", function() C_Timer.After(0.05, function() panel.anchorSig = nil; panel:Refresh() end) end)
        SendMailFrame:HookScript("OnHide", function() C_Timer.After(0.05, function() panel.anchorSig = nil; panel:Refresh() end) end)
    end
    Alts.OnChange(function() if panel:IsShown() then panel:Refresh() end end)
end

-------------------------------------------------------------------------------
--  Setup window
-------------------------------------------------------------------------------
local setup

local function BuildSetup()
    setup = JQ.Hub.Page("mats", "JaseQoLMatsSetup", "Send mats")
    setup.cat = Alts.PROFESSIONS[1]

    -- The "who gets it" dropdown: one shared list of your characters with a
    -- tick each, opened from a category's row.
    local menu = CreateFrame("Frame", "JaseQoLMatsWhoMenu", setup)
    menu:SetFrameStrata("DIALOG")
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    UI.Surface(menu, 0.98)   -- (a popup over the page)
    menu:Hide()
    menu.rows = {}
    tinsert(UISpecialFrames, "JaseQoLMatsWhoMenu")
    setup.whoMenu = menu
    function menu:Fill()
        local cat = self.cat
        local list = Alts.List(true)
        for i, e in ipairs(list) do
            local r = self.rows[i]
            if not r then
                r = CreateFrame("Button", nil, self)
                r:SetHeight(24)
                UI.Hover(r)
                r.check = r:CreateTexture(nil, "ARTWORK")
                r.check:SetSize(16, 16)
                r.check:SetPoint("LEFT", 6, 0)
                r.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
                r.box = r:CreateTexture(nil, "BACKGROUND")
                r.box:SetSize(14, 14)
                r.box:SetPoint("CENTER", r.check, "CENTER")
                r.box:SetColorTexture(UI.RGB(UI.INK, 0.08))
                r.name = UI.Text(r, 12)
                r.name:SetPoint("LEFT", r.check, "RIGHT", 6, 0)
                r.rank = UI.Text(r, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "RIGHT")
                r.rank:SetPoint("RIGHT", -8, 0)
                r:SetScript("OnClick", function(b)
                    ToggleReceive(b.alt, menu.cat)
                    menu:Fill()
                    setup:Refresh()
                end)
                self.rows[i] = r
            end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 24)
            r:SetPoint("TOPRIGHT", -4, -4 - (i - 1) * 24)
            r.alt = e.name
            r.name:SetText(("|cff%s%s|r"):format(UI.ClassHex(e.data.class), e.display))
            local rank = e.data.profs and e.data.profs[cat]
            r.rank:SetText(rank and tostring(rank) or "")
            r.check:SetShown(Receives(e.name, cat))
            r:Show()
        end
        for i = #list + 1, #self.rows do self.rows[i]:Hide() end
        self:SetHeight(8 + #list * 24)
    end
    function menu:Open(anchor, cat)
        if self:IsShown() and self.cat == cat then self:Hide() return end
        self.cat, self.anchor = cat, anchor
        self:SetWidth(math.max(180, anchor:GetWidth()))
        self:ClearAllPoints()
        self:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
        self:Fill()
        self:Show()
    end
    -- a click anywhere else closes it
    menu:RegisterEvent("GLOBAL_MOUSE_DOWN")
    menu:SetScript("OnEvent", function(self)
        if self:IsShown() and not self:IsMouseOver() and not (self.anchor and self.anchor:IsMouseOver()) then
            self:Hide()
        end
    end)
    setup:HookScript("OnHide", function() menu:Hide() end)

    -- the setup's figures, large, across the top
    setup.figures = UI.Figures(setup, 12, -32, 4, 190)
    -- the strong line under a column's heading
    local function HeadRule(p, y)
        local t = p:CreateTexture(nil, "ARTWORK")
        t:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
        t:SetPoint("TOPLEFT", 6, y); t:SetPoint("TOPRIGHT", -6, y)
        t:SetHeight(1)
    end

    -- Categories column: name, how many items, and who gets it
    local left = UI.Panel(setup)
    left:SetPoint("TOPLEFT", 10, -32 - UI.FIGURES_H - 8)
    left:SetPoint("BOTTOMLEFT", 10, 10)
    left:SetWidth(310)
    -- the headings sort the list: click one, again to reverse, a third time
    -- for the usual order (professions in the game's order)
    db.setupSort = db.setupSort or {}
    setup.heads = {}
    local function Sorted()
        for _, h in ipairs(setup.heads) do h:Update() end
        setup:Refresh()
    end
    local colHead = UI.SortHeading(left, "Profession", "name", db.setupSort, Sorted)
    colHead:SetPoint("TOPLEFT", 12, -6)
    colHead:SetWidth(90)
    local colCount = UI.SortHeading(left, "Items", "n", db.setupSort, Sorted, "RIGHT")
    colCount:SetPoint("TOPRIGHT", left, "TOPLEFT", 162, -6)
    colCount:SetWidth(52)
    local colWho = UI.SortHeading(left, "Who gets it", "who", db.setupSort, Sorted)
    colWho:SetPoint("TOPLEFT", 172, -6)
    colWho:SetWidth(110)
    setup.heads = { colHead, colCount, colWho }
    HeadRule(left, -23)
    setup.cats = UI.List(left, 30, function(L)
        local row = CreateFrame("Button", nil, L)
        UI.Hover(row)
        -- the picked profession is an inverted block (amber, off until it is picked)
        row.sel = UI.Fill(row, UI.RGB(UI.ACCENT, 0))
        row.name = UI.Text(row, 12)
        row.name:SetPoint("LEFT", 10, 0)
        row.count = UI.Text(row, 12, UI.INK[1], UI.INK[2], UI.INK[3], "RIGHT")
        row.count:SetPoint("RIGHT", row, "LEFT", 160, 0)
        row.who = UI.Button(row, "", 140, 22)
        row.who:SetPoint("LEFT", 168, 0)
        row.who:SetPoint("RIGHT", -6, 0)
        row.who.text:SetJustifyH("LEFT")
        row.who.arrow = UI.Text(row.who, 10, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "RIGHT")
        row.who.arrow:SetPoint("RIGHT", -6, 0)
        row.who.arrow:SetText("v")
        row.who.text:SetPoint("RIGHT", row.who.arrow, "LEFT", -4, 0)
        row.who.row = row
        row.who:SetScript("OnClick", function(self)
            local r = self.row
            setup.cat = r.cat
            setup:Refresh()
            menu:Open(self, r.cat)
        end)
        row.who:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Who gets " .. self.row.cat, UI.INK[1], UI.INK[2], UI.INK[3])
            local any = false
            for _, e in ipairs(Alts.List(true)) do
                if Receives(e.name, self.row.cat) then
                    GameTooltip:AddLine(e.display, UI.INK[1], UI.INK[2], UI.INK[3])
                    any = true
                end
            end
            if not any then GameTooltip:AddLine("Nobody yet.", UI.BAD_RGB[1], UI.BAD_RGB[2], UI.BAD_RGB[3]) end
            GameTooltip:AddLine("Click to pick. Alts with the profession get it by default.", UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], true)
            GameTooltip:Show()
        end)
        row.who:SetScript("OnLeave", UI.HideTip)
        row:SetScript("OnClick", function(self) setup.cat = self.cat; setup:Refresh() end)
        return row
    end, function(row, d)
        row.cat = d.cat
        local sel = d.cat == setup.cat
        row.sel:SetVertexColor(UI.RGB(UI.ACCENT, sel and 1 or 0))
        UI.InvertText(row.name, sel)
        UI.InvertText(row.count, sel)
        UI.InvertText(row.who.text, sel)
        UI.InvertText(row.who.arrow, sel, UI.RGB(UI.MUTED))
        row.name:SetText(d.cat)
        row.count:SetText(d.n > 0 and d.n or "")
        local who = WhoSummary(d.cat) or "|cff" .. UI.BAD .. "nobody|r"
        -- (on the amber block the names lose their own colours: one ink on it)
        if sel then who = who:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
        row.who.text:SetText(who)
    end)
    setup.cats:SetPoint("TOPLEFT", 2, -24)
    setup.cats:SetPoint("BOTTOMRIGHT", -2, 2)

    -- Assigned items column
    local mid = UI.Panel(setup)
    mid:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
    mid:SetPoint("BOTTOMLEFT", left, "BOTTOMRIGHT", 8, 0)
    mid:SetWidth(270)
    setup.midHead = UI.Text(mid, 13, UI.Accent())
    setup.midHead:SetPoint("TOPLEFT", 8, -8)
    HeadRule(mid, -25)
    -- two "also send" switches under the heading: BoE gear and recipes
    setup.boeBtn = UI.Button(mid, "All BoE gear: off", 126, 20)
    setup.boeBtn:SetPoint("TOPLEFT", 6, -32)
    setup.recipeBtn = UI.Button(mid, "Recipes: on", 126, 20)
    setup.recipeBtn:SetPoint("TOPRIGHT", -6, -32)
    setup.recipeBtn:SetScript("OnClick", function()
        if not HAS_RECIPES[setup.cat] then return end
        db.recipes[setup.cat] = not RecipesOn(setup.cat)
        setup:Refresh()
    end)
    setup.recipeBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Also send " .. setup.cat .. " recipes", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Every unbound " .. setup.cat .. " recipe in your bags (patterns, plans, schematics, formulas and the like) goes to the alts who get " .. setup.cat .. ", without adding each one here. On by default.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end)
    setup.recipeBtn:SetScript("OnLeave", UI.HideTip)
    setup.boeBtn:SetScript("OnClick", function()
        db.boeGear[setup.cat] = not BoEGearOn(setup.cat)
        setup:Refresh()
    end)
    setup.boeBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Also send all BoE gear", UI.INK[1], UI.INK[2], UI.INK[3])
        GameTooltip:AddLine("Every unbound Bind on Equip weapon and armour piece in your bags goes to the alts who get " .. setup.cat .. ", on top of the items listed here.", UI.INK[1], UI.INK[2], UI.INK[3], true)
        GameTooltip:Show()
    end)
    setup.boeBtn:SetScript("OnLeave", UI.HideTip)

    local drop = CreateFrame("Button", nil, mid)
    drop:SetPoint("TOPLEFT", 6, -58)
    drop:SetPoint("TOPRIGHT", -6, -58)
    drop:SetHeight(34)
    -- (no box: a line under it, as an edit box has)
    UI.Hover(drop)
    UI.Rule(drop, "BOTTOM"):SetColorTexture(UI.RGB(UI.MUTED, 0.7))
    drop.text = UI.Text(drop, 11, UI.MUTED[1], UI.MUTED[2], UI.MUTED[3], "CENTER")
    drop.text:SetPoint("CENTER")
    drop.text:SetText("Drop an item here to assign it")
    local function TakeCursor()
        local kind, id = GetCursorInfo()
        if kind == "item" and id then
            Assign(id, setup.cat, true)
            ClearCursor()
            setup:Refresh()
        end
    end
    drop:SetScript("OnReceiveDrag", TakeCursor)
    drop:SetScript("OnClick", TakeCursor)

    setup.assigned = UI.List(mid, 26, function(L)
        local row = CreateFrame("Button", nil, L)
        UI.Hover(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetPoint("LEFT", 4, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.del = UI.Button(row, "×", 22, 20)
        row.del:SetPoint("RIGHT", -4, 0)
        row.del:SetScript("OnClick", function(self)
            Assign(self:GetParent().itemID, setup.cat, false)
            setup:Refresh()
        end)
        row.name = UI.Text(row, 12)
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.name:SetPoint("RIGHT", row.del, "LEFT", -6, 0)
        row:SetScript("OnEnter", UI.ItemEnter)
        row:SetScript("OnLeave", UI.HideTip)
        row:SetScript("OnClick", UI.ItemClick)
        return row
    end, function(row, d)
        row.itemID = d.id
        row.icon:SetTexture(UI.ItemIcon(d.id))
        local name, q = UI.ItemNameQuality(d.id)
        row.name:SetText(name)
        row.name:SetTextColor(UI.QualityColor(q))
    end)
    setup.assigned:SetPoint("TOPLEFT", drop, "BOTTOMLEFT", 0, -6)
    setup.assigned:SetPoint("BOTTOMRIGHT", -4, 4)

    -- Your bags column (grouped by item type)
    local right = UI.Panel(setup)
    right:SetPoint("TOPLEFT", mid, "TOPRIGHT", 8, 0)
    right:SetPoint("BOTTOMRIGHT", -10, 10)
    local rightHead = UI.Heading(right, "In your bags", 13)
    rightHead:SetPoint("TOPLEFT", 8, -8)
    HeadRule(right, -25)
    setup.bags = UI.List(right, 26, function(L)
        local row = CreateFrame("Button", nil, L)
        UI.Hover(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetPoint("LEFT", 4, 0)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.add = UI.Button(row, "+", 40, 20)
        row.add:SetPoint("RIGHT", -4, 0)
        row.add:SetScript("OnClick", function(self)
            local d = self:GetParent().data
            if d.header then
                for _, id in ipairs(d.ids) do Assign(id, setup.cat, true) end
            else
                Assign(d.id, setup.cat, true)
            end
            setup:Refresh()
        end)
        row.name = UI.Text(row, 12)
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.name:SetPoint("RIGHT", row.add, "LEFT", -6, 0)
        row:SetScript("OnEnter", UI.ItemEnter)
        row:SetScript("OnLeave", UI.HideTip)
        row:SetScript("OnClick", UI.ItemClick)
        return row
    end, function(row, d)
        row.data = d
        -- an item type's heading carries the strong line, its items a faint one, the gap above it none
        if row.rule then
            row.rule:SetShown(not d.space)
            if d.header then row.rule:SetColorTexture(UI.RGB(UI.MUTED, 0.8))
            else row.rule:SetColorTexture(UI.RGB(UI.RULE, 0.35)) end
        end
        row:EnableMouse(not d.space)
        row.add:SetShown(not d.space)
        if d.space then
            row.itemID = nil
            row.icon:Hide()
            row.name:SetText("")
            return
        end
        UI.SetFont(row.name, d.header and 13 or 12)
        if d.header then
            row.itemID = nil
            row.icon:Hide()
            row.name:ClearAllPoints()
            row.name:SetPoint("LEFT", 6, 0)
            row.name:SetPoint("RIGHT", row.add, "LEFT", -6, 0)
            row.name:SetText(("|cff%s%s|r  |cff" .. UI.MUTED_HEX .. "(%d)|r"):format(UI.AccentHex(), tostring(d.text):upper(), #d.ids))
            row.add.text:SetText("+ all")
        else
            row.itemID = d.id
            row.icon:Show()
            row.icon:SetTexture(UI.ItemIcon(d.id))
            row.name:ClearAllPoints()
            row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
            row.name:SetPoint("RIGHT", row.add, "LEFT", -6, 0)
            local name, q = UI.ItemNameQuality(d.id)
            row.name:SetText(name .. (d.assigned and "  |TInterface\\RaidFrame\\ReadyCheck-Ready:12|t" or "")
                .. (d.elsewhere and ("  |cff" .. UI.MUTED_HEX .. "(" .. d.elsewhere .. ")|r") or ""))
            row.name:SetTextColor(UI.QualityColor(q))
            row.add.text:SetText("+")
        end
        row.add:SetEnabledLook(d.header or not d.assigned)
    end)
    setup.bags:SetPoint("TOPLEFT", 2, -30)
    setup.bags:SetPoint("BOTTOMRIGHT", -2, 2)

    function setup:Refresh()
        if not self:IsShown() then return end
        local cat = self.cat
        -- categories with counts
        local counts = {}
        for _, cats in pairs(db.mats) do
            for c in pairs(cats) do counts[c] = (counts[c] or 0) + 1 end
        end
        local catItems = {}
        for _, c in ipairs(Categories()) do
            catItems[#catItems + 1] = { cat = c, n = counts[c] or 0, who = WhoSummary(c) or "~" }   -- ("~": nobody sorts last)
        end
        UI.SortBy(catItems, db.setupSort, function(it, key)
            if key == "n" then return it.n end
            if key == "who" then return (it.who:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
            return it.cat
        end)
        self.cats:SetItems(catItems, true)

        -- assigned to this category
        local assigned = {}
        for id, cats in pairs(db.mats) do
            if cats[cat] then assigned[#assigned + 1] = { id = id } end
        end
        table.sort(assigned, function(a, b) return UI.ItemNameQuality(a.id) < UI.ItemNameQuality(b.id) end)
        self.midHead:SetText(cat:upper() .. "  |cff" .. UI.INK_HEX .. #assigned .. "|r|cff" .. UI.MUTED_HEX .. " items|r")
        self.boeBtn:SetOn(BoEGearOn(cat))
        self.boeBtn.text:SetText(BoEGearOn(cat) and "All BoE gear: on" or "All BoE gear: off")
        self.recipeBtn:SetShown(HAS_RECIPES[cat] or false)
        self.recipeBtn:SetOn(RecipesOn(cat))
        self.recipeBtn.text:SetText(RecipesOn(cat) and "Recipes: on" or "Recipes: off")
        self.assigned:SetItems(assigned, true)

        -- bag items grouped by type (unbound only)
        local seen, groups, gOrder = {}, {}, {}
        local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
        for _, bag in ipairs(Alts.BagIDs()) do
            local n = (C and C.GetContainerNumSlots and C.GetContainerNumSlots(bag)) or 0
            for slot = 1, n do
                local id, _, isBound = Alts.SlotInfo(bag, slot)
                if id and not isBound and not seen[id] then
                    seen[id] = true
                    local _, itemType, subType = instant(id)
                    local g = (subType and subType ~= "" and subType ~= itemType) and (itemType .. ": " .. subType) or (itemType or "Other")
                    if not groups[g] then groups[g] = {}; gOrder[#gOrder + 1] = g end
                    table.insert(groups[g], id)
                end
            end
        end
        table.sort(gOrder)
        local rows = {}
        for _, g in ipairs(gOrder) do
            local ids = groups[g]
            table.sort(ids, function(a, b) return UI.ItemNameQuality(a) < UI.ItemNameQuality(b) end)
            -- (a gap above every item type but the first)
            if #rows > 0 then rows[#rows + 1] = { space = true } end
            rows[#rows + 1] = { header = true, text = g, ids = ids }
            for _, id in ipairs(ids) do
                -- other categories this item is already assigned to
                local others = {}
                for c in pairs(db.mats[id] or {}) do
                    if c ~= cat then others[#others + 1] = c end
                end
                table.sort(others)
                rows[#rows + 1] = { id = id, assigned = db.mats[id] and db.mats[id][cat] or false,
                    elsewhere = #others > 0 and table.concat(others, ", ") or nil }
            end
        end
        self.bags:SetItems(rows, true)

        -- the figures across the top, from what was just counted
        local total, nobody, inBags, sending = 0, 0, 0, 0
        for _ in pairs(db.mats) do total = total + 1 end
        for _, it in ipairs(catItems) do
            if it.n > 0 and it.who == "~" then nobody = nobody + 1 end
        end
        for id in pairs(seen) do
            inBags = inBags + 1
            if db.mats[id] then sending = sending + 1 end
        end
        self.figures:Set({
            { tostring(total), "materials assigned" },
            { nobody > 0 and UI.Color(UI.BAD, nobody) or "0", "professions with nobody" },
            { tostring(sending), "in your bags, assigned" },
            { tostring(inBags - sending), "in bags, not assigned" },
        })

        if panel and panel:IsShown() then panel:Refresh() end
    end

    setup:SetScript("OnShow", function(self) self:Refresh() end)
    Alts.OnChange(function() if setup:IsShown() then setup:Refresh() end end)
    JQ.Hub.Attach(setup, "mats")
end

JQ.Hub.Register({
    key = "mats", label = "Send mats", group = "Alts",
    enabled = function() return JQ.IsEnabled(KEY) end,
    frame = function() return setup end,
    open = function()
        if not JQ.IsEnabled(KEY) then return end
        if not setup then BuildSetup() end
        return setup
    end,
})

function OpenSetup()
    JQ.Hub.Show("mats")
end

-------------------------------------------------------------------------------
--  Load
-------------------------------------------------------------------------------
JQ.byKey[KEY].onLoad = function(enabled)
    Alts = JQ.Alts
    JaseQoLDB.bankMail = JaseQoLDB.bankMail or {}
    db = JaseQoLDB.bankMail
    db.mats = db.mats or {}
    db.receives = db.receives or {}
    db.boeGear = db.boeGear or {}
    db.recipes = db.recipes or {}

    SLASH_JASEQOLMATS1 = "/jmats"
    SlashCmdList.JASEQOLMATS = function()
        if not JQ.IsEnabled(KEY) then JQ.OffMessage(KEY) return end
        OpenSetup()
    end

    for _, e in ipairs({ "MAIL_SHOW", "MAIL_SEND_SUCCESS", "MAIL_FAILED", "MAIL_CLOSED" }) do
        ev:RegisterEvent(e)
    end
    local boot = CreateFrame("Frame")
    boot:RegisterEvent("PLAYER_LOGIN")
    boot:SetScript("OnEvent", function()
        if MailFrame then
            BuildPanel()
            panel:SetShown(JQ.IsEnabled(KEY))
        end
    end)
end

JQ.byKey[KEY].onEnable = function() if panel then panel:Show(); panel:Refresh() end end
JQ.byKey[KEY].onDisable = function()
    if panel then panel:Hide() end
    if setup then setup:Hide() end
end
