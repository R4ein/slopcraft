-- Slopcraft: results window. Professions on the left, sortable recipe list on the right.

local _, ns = ...

local WIDTH, HEIGHT = 988, 498
local SIDEBAR = 140
local ROW_HEIGHT = 20
local VISIBLE_ROWS = 17
local LIST_TOP = -84

-- key, header label, width, justify, header label in the farm list
local COLUMNS = {
    { "name",   "Item",            236, "LEFT",  "Session" },
    { "cost",   "Cost",             84, "RIGHT", "Time" },
    { "vendor", "Vendor (each)",    84, "RIGHT", "Zone" },
    { "sale",   "Sells at (each)", 104, "RIGHT", "Worth today" },
    { "profit", "Profit",           94, "RIGHT", "Per hour today" },
    { "margin", "Margin",           60, "RIGHT", "vs then" },
    { "supply", "Listed",           56, "RIGHT", "Items" },
    { "moved",  "Sold/day",         64, "RIGHT", "Date" },
}

-- Room for the "no price: ..." message: the profit column plus the sale column left of it.
local WIDE_STATUS = 0
for _, column in ipairs(COLUMNS) do
    if column[1] == "profit" or column[1] == "sale" then WIDE_STATUS = WIDE_STATUS + column[3] end
end

local FARM = "farm"  -- value of selectedProf while the farm sessions list is shown

local GREY = "|cff808080"

local window
local rowFrames = {}
local profButtons = {}
local headerButtons = {}
local filterButtons = {}
local slider, infoText, emptyText, farmButton, chefButton

local selectedProf = nil     -- nil = all professions
local sortKey, sortDesc = "profit", true
local searchText = ""        -- lower-case text typed into the search box
local offset = 0
local view = {}              -- filtered and sorted rows

---------------------------------------------------------------------------
-- Data -> view
---------------------------------------------------------------------------

local function SortValue(row, key)
    if key == "name" then return row.sortName end
    if key == "supply" then return row.supply or 0 end
    if key == "vendor" and row.farm then return row.farm.zone end
    return row[key]
end

local function SortView()
    table.sort(view, function(a, b)
        -- Rows with a full calculation always come before incomplete ones.
        local aok, bok = a.status == "ok", b.status == "ok"
        if aok ~= bok then return aok end
        local av, bv = SortValue(a, sortKey), SortValue(b, sortKey)
        if av ~= bv then
            -- A missing value sorts after every real one, in both directions.
            if av == nil then return false end
            if bv == nil then return true end
            if sortDesc then return av > bv end
            return av < bv
        end
        if a.sortName ~= b.sortName then return a.sortName < b.sortName end
        return a.order < b.order
    end)
end

local function BuildView()
    wipe(view)
    if selectedProf == FARM then
        for _, row in ipairs(ns.FarmRows()) do
            if searchText == "" or string.find(string.lower(row.sortName), searchText, 1, true) then
                view[#view + 1] = row
            end
        end
        SortView()
        return
    end
    -- If Auctionator gives no quantities, the supply filter cannot apply.
    local snapshot = ns.Snapshot()
    local external = snapshot and snapshot.external
    local filters = ns.db.filters
    for _, row in ipairs(ns.Rows()) do
        local keep = selectedProf == nil or row.profID == selectedProf
        if keep and filters.hideIncomplete and row.status ~= "ok" then keep = false end
        if keep and filters.onlyKnown and not ns.db.known[row.recipe.spell] then keep = false end
        if keep and filters.hideCooldown and row.recipe.cd then keep = false end
        if keep and row.status == "ok" and not (external and not snapshot.qtyWorks) and row.supply < ns.db.minSupply then keep = false end
        if keep and searchText ~= "" then
            -- Names not loaded yet are requested here, so they can match once they arrive.
            local name = string.lower(ns.RowName(row))
            if not string.find(name, searchText, 1, true) then keep = false end
        end
        if keep then
            -- Names are resolved once here, not inside the comparator. Missing ones
            -- are only requested from the server when the list is sorted by name.
            row.sortName = ns.RowName(row, sortKey ~= "name")
            row.order = row.recipe.spell
            view[#view + 1] = row
        end
    end
    SortView()
end

local function Duration(seconds)
    local minutes = math.floor(seconds / 60 + 0.5)
    if minutes < 60 then return minutes .. " min" end
    return string.format("%dh %02dm", math.floor(minutes / 60), minutes % 60)
end

local function Percent(fraction)
    local colour = fraction >= 0 and "|cff40ff40" or "|cffff4040"
    return colour .. string.format("%+d%%", math.floor(fraction * 100 + 0.5)) .. "|r"
end

local function Age(seconds)
    if seconds < 90 then return "just now" end
    if seconds < 5400 then return math.floor(seconds / 60 + 0.5) .. " min ago" end
    if seconds < 172800 then return math.floor(seconds / 3600 + 0.5) .. " h ago" end
    return math.floor(seconds / 86400 + 0.5) .. " days ago"
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function StatusText(row)
    if row.status == "nosale" then return GREY .. "not on AH|r" end
    if row.status == "noreagent" then return GREY .. "no price: " .. ns.ItemName(row.missing) .. "|r" end
    if row.status == "notsellable" then return GREY .. "makes no item|r" end
    return ""
end

local function DrawRows()
    local maxOffset = math.max(0, #view - VISIBLE_ROWS)
    if offset > maxOffset then offset = maxOffset end
    if offset < 0 then offset = 0 end

    slider.updating = true
    slider:SetMinMaxValues(0, maxOffset)
    slider:SetValue(offset)
    slider.updating = false
    slider:SetShown(maxOffset > 0)

    for i = 1, VISIBLE_ROWS do
        local frame = rowFrames[i]
        local row = view[i + offset]
        frame.row = row
        if not row then
            frame:Hide()
        elseif row.farm then
            local cells = frame.cells
            frame.icon:SetTexture("Interface\\Icons\\INV_Misc_Bag_08")
            cells.name:SetText(row.farm.name .. (row.running and " |cff40ff40(running)|r" or ""))
            cells.name:SetTextColor(1, 1, 1)
            cells.cost:SetText(Duration(row.cost))
            cells.vendor:SetText(row.farm.zone or "")
            cells.sale:SetText(ns.Money(row.sale))
            cells.profit:SetText(ns.Money(row.profit))
            cells.margin:SetText(row.margin and Percent(row.margin) or "")
            cells.supply:SetText(tostring(row.supply))
            cells.moved:SetText(date("%d %b", row.moved))
            frame:Show()
        else
            local cells = frame.cells
            frame.icon:SetTexture(row.item and ns.ItemIcon(row.item) or 134400)
            cells.name:SetText(ns.RowName(row))
            cells.cost:SetText(row.cost and ns.Money(row.cost) or "")
            -- Green when a vendor pays more than the Auction House would after its cut.
            local vendor = ""
            if row.vendor then
                vendor = ns.Money(row.vendor)
                if row.sale and row.vendor >= row.sale * (1 - ns.db.cut) then vendor = "|cff40ff40" .. vendor .. "|r" end
            end
            cells.vendor:SetText(vendor)
            -- The "no price: ..." message spills into this column, so leave it empty then.
            -- The sale price is per unit; one craft can make several, so say how many.
            local sale = ""
            if row.sale and row.status ~= "noreagent" then
                sale = ns.Money(row.sale)
                if row.qty ~= 1 then sale = sale .. string.format(" |cffffd100x%g|r", row.qty) end
            end
            cells.sale:SetText(sale)
            cells.supply:SetText(row.supply > 0 and tostring(row.supply) or "")
            cells.moved:SetText(row.moved and string.format("%d", math.floor(row.moved + 0.5)) or "")
            if row.status == "ok" then
                local colour = row.profit >= 0 and "|cff40ff40" or "|cffff4040"
                cells.profit:SetText(ns.Money(row.profit))
                cells.margin:SetText(colour .. string.format("%d%%", math.floor(row.margin * 100 + 0.5)) .. "|r")
                cells.name:SetTextColor(1, 1, 1)
            else
                cells.profit:SetText(StatusText(row))
                cells.margin:SetText("")
                cells.name:SetTextColor(0.6, 0.6, 0.6)
            end
            frame:Show()
        end
    end

    emptyText:SetShown(#view == 0)
end

local function DrawChrome()
    -- Profession buttons: "All" plus one per profession with recipes, by name.
    local profs = {}
    for id, prof in pairs(ns.Professions()) do
        if #prof.recipes > 0 then profs[#profs + 1] = { id = id, name = prof.name } end
    end
    table.sort(profs, function(a, b) return a.name < b.name end)
    table.insert(profs, 1, { id = nil, name = "All professions" })
    table.insert(profs, 1, { id = FARM, name = "|cff40ff40Farming|r" })
    local farming = selectedProf == FARM

    for i, prof in ipairs(profs) do
        local button = profButtons[i]
        if not button then
            button = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
            button:SetSize(SIDEBAR - 12, 20)
            button:SetPoint("TOPLEFT", window, "TOPLEFT", 10, -40 - (i - 1) * 22)
            button:SetScript("OnClick", function(self)
                selectedProf = self.profID
                offset = 0
                ns.RefreshUI()
            end)
            profButtons[i] = button
        end
        button.profID = prof.id
        button:SetText(prof.name)
        if prof.id == selectedProf then button:LockHighlight() else button:UnlockHighlight() end
        button:Show()
    end
    for i = #profs + 1, #profButtons do profButtons[i]:Hide() end

    for _, header in ipairs(headerButtons) do
        local arrow = ""
        if header.key == sortKey then arrow = sortDesc and " v" or " ^" end
        header:SetText((farming and header.farmLabel or header.label) .. arrow)
    end

    local filters = ns.db.filters
    for _, button in ipairs(filterButtons) do
        local on = filters[button.key]
        button:SetText((on and "|cff40ff40[x]|r " or "[  ] ") .. button.label)
        button:SetShown(not farming)  -- recipe filters mean nothing for farm sessions
    end
    local chance, why = ns.ChefChance()
    chefButton:SetText(string.format("Master Chef: %s", ns.db.chef == nil and string.format("auto (%g%%)", chance * 100)
        or ns.db.chef == false and "off" or string.format("%g%%", chance * 100)))
    chefButton.why = why
    chefButton:SetShown(not farming)
    farmButton:SetText(ns.db.farm.active and "|cffff8040Stop farming|r" or "Start farming")

    local snapshot = ns.Snapshot()
    if farming then
        infoText:SetText(string.format("Your farm sessions, valued at today's prices (snapshot: %s)  |  right-click a session to delete it",
            snapshot and (snapshot.external or Age(time() - snapshot.time)) or "none, vendor prices only"))
        emptyText:SetText("No farm sessions yet.\nClick Start farming, go and farm, then click Stop farming.")
        return
    end
    local total = 0
    for _, prof in pairs(ns.Professions()) do total = total + #prof.recipes end
    if not snapshot then
        infoText:SetText("|cffff8040No Auction House snapshot for " .. ns.Bucket()
            .. ".|r Talk to an auctioneer and click Scan Auction.")
    elseif snapshot.external then
        infoText:SetText(string.format("Prices: %s  |  cut %g%%  |  %d recipes, %d shown  |  %s",
            snapshot.external, ns.db.cut * 100, total, #view, ns.HistorySummary()))
    else
        infoText:SetText(string.format("Snapshot: %s%s, %s, %d items priced  |  cut %g%%  |  %d recipes, %d shown  |  %s",
            Age(time() - snapshot.time), snapshot.partial and " (incomplete)" or "",
            ns.Bucket(), snapshot.count or 0, ns.db.cut * 100, total, #view, ns.HistorySummary()))
    end

    if total == 0 then
        emptyText:SetText("No recipes loaded yet.\nOpen a profession window to cache its recipes.")
    elseif not snapshot then
        emptyText:SetText("No prices yet. Scan the Auction House first.")
    else
        emptyText:SetText("Nothing matches the current filters.")
    end
end

function ns.RefreshUI()
    if not window or not window:IsShown() then return end
    BuildView()
    DrawChrome()
    DrawRows()
end

---------------------------------------------------------------------------
-- Tooltip
---------------------------------------------------------------------------

local function ShowFarmTooltip(frame, row)
    local session = row.farm
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    GameTooltip:SetText(session.name)
    GameTooltip:AddLine(string.format("%s, %s, %s", session.zone or "?", date("%d %b %Y", session.start), Duration(row.cost)), 0.7, 0.7, 0.7)
    GameTooltip:AddLine(" ")
    -- Most valuable loot first, at today's prices.
    local items = {}
    for id, count in pairs(session.loot) do
        local unit, source = ns.ItemValue(id)
        items[#items + 1] = { id = id, count = count, value = unit * count, source = source }
    end
    table.sort(items, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.id < b.id
    end)
    for i = 1, math.min(#items, 15) do
        local item = items[i]
        GameTooltip:AddDoubleLine(
            string.format("%dx %s %s(%s)|r", item.count, ns.ItemName(item.id), GREY, item.source or "no price"),
            ns.Money(item.value), 1, 1, 1, 1, 1, 1)
    end
    if #items > 15 then GameTooltip:AddLine("... and " .. (#items - 15) .. " more items", 0.6, 0.6, 0.6) end
    if (session.money or 0) > 0 then
        GameTooltip:AddDoubleLine("Money picked up", ns.Money(session.money), 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Worth today", ns.Money(row.sale), 1, 0.82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine("Per hour today", ns.Money(row.profit), 1, 0.82, 0, 1, 1, 1)
    if session.rateThen then
        GameTooltip:AddDoubleLine("Per hour when farmed", ns.Money(session.rateThen), 1, 0.82, 0, 1, 1, 1)
    end
    GameTooltip:AddLine("Auction prices are the lowest listing after the cut; items nobody lists count at vendor price.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

local function ShowTooltip(frame)
    local row = frame.row
    if not row then return end
    if row.farm then
        ShowFarmTooltip(frame, row)
        return
    end
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    if row.item then
        GameTooltip:SetHyperlink("item:" .. row.item)
    else
        GameTooltip:SetText(ns.RowName(row))
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Slopcraft: " .. row.prof .. (row.recipe.cd and " (has a cooldown)" or ""), 0.2, 1, 0.6)
    if row.chef then
        local _, why = ns.ChefChance()
        GameTooltip:AddLine(string.format("Master Chef (%s): %g%% chance of a double yield, counted as x%g", why, row.chef * 100, row.qty), 0.2, 1, 0.6)
    end
    if row.detail then
        for _, reagent in ipairs(row.detail) do
            GameTooltip:AddDoubleLine(
                string.format("%gx %s %s(%s)|r", reagent.count, ns.ItemName(reagent.id), GREY, reagent.source),
                ns.Money(reagent.unit * reagent.count), 1, 1, 1, 1, 1, 1)
        end
        GameTooltip:AddDoubleLine("Cost", ns.Money(row.cost), 1, 0.82, 0, 1, 1, 1)
    elseif row.missing then
        GameTooltip:AddLine("No price for reagent: " .. ns.ItemName(row.missing), 1, 0.4, 0.4)
    end
    if row.vendor then
        GameTooltip:AddDoubleLine("Vendor pays (each)", ns.Money(row.vendor), 1, 0.82, 0, 1, 1, 1)
    end
    if row.status == "ok" then
        GameTooltip:AddDoubleLine(string.format("Sale x%g after %g%% cut", row.qty, ns.db.cut * 100),
            ns.Money(row.revenue), 1, 0.82, 0, 1, 1, 1)
        GameTooltip:AddDoubleLine("Profit per craft", ns.Money(row.profit), 1, 0.82, 0, 1, 1, 1)
        local usual = ns.AvgPrice(row.item)
        if usual and usual > 0 then
            GameTooltip:AddDoubleLine("Usual price (today " .. Percent(row.sale / usual - 1) .. ")",
                ns.Money(usual), 1, 0.82, 0, 1, 1, 1)
        end
        if row.moved then
            GameTooltip:AddDoubleLine("Sold per day, roughly", string.format("%d", math.floor(row.moved + 0.5)), 1, 0.82, 0, 1, 1, 1)
            GameTooltip:AddDoubleLine("Whole market per day", ns.Money(row.profit * row.moved / row.qty), 1, 0.82, 0, 1, 1, 1)
        end
        local snapshot = ns.Snapshot()
        GameTooltip:AddLine((snapshot and snapshot.external and (snapshot.external .. " prices; " .. (snapshot.qtyWorks and (row.supply .. " listed when it last saw the item.") or "units listed are not known."))
            or (row.supply .. " listed. Prices are the lowest listing.")) .. " Sold per day counts units that left the Auction House between your scans ("
            .. ns.HistorySummary() .. "), which includes expired auctions.", 0.6, 0.6, 0.6, true)
    end
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------

local function CreateWindow()
    window = CreateFrame("Frame", "SlopcraftFrame", UIParent, "BackdropTemplate")
    window:SetSize(WIDTH, HEIGHT)
    window:SetFrameStrata("HIGH")
    window:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    window:SetBackdropColor(0, 0, 0, 0.95)
    window:SetClampedToScreen(true)
    window:SetMovable(true)
    window:EnableMouse(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint(1)
        ns.db.ui.pos = { point, relPoint, x, y }
    end)
    local pos = ns.db.ui.pos
    if pos then
        window:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        window:SetPoint("CENTER")
    end
    table.insert(UISpecialFrames, "SlopcraftFrame")  -- Escape closes it

    local title = window:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 12, -12)
    title:SetText("Slopcraft - crafting profit")

    local close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 0, 0)

    -- Search box, top right. The game's search template gives the magnifier icon
    -- and clear button; a plain input box is the fallback if it does not exist.
    local ok, search = pcall(CreateFrame, "EditBox", "SlopcraftSearchBox", window, "SearchBoxTemplate")
    if not ok or not search then
        search = CreateFrame("EditBox", "SlopcraftSearchBox", window, "InputBoxTemplate")
    end
    search:SetSize(200, 20)
    search:SetPoint("TOPRIGHT", window, "TOPRIGHT", -40, -10)
    search:SetAutoFocus(false)
    search:SetMaxLetters(40)
    search:HookScript("OnTextChanged", function(self)
        local text = string.lower(strtrim(self:GetText() or ""))
        if text ~= searchText then
            searchText = text
            offset = 0
            ns.RefreshUI()
        end
    end)
    search:HookScript("OnEscapePressed", function(self) self:ClearFocus() end)
    search:HookScript("OnEnterPressed", function(self) self:ClearFocus() end)

    local settingsButton = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    settingsButton:SetSize(80, 22)
    settingsButton:SetPoint("RIGHT", search, "LEFT", -12, 0)
    settingsButton:SetText("Settings")
    settingsButton:SetScript("OnClick", function() ns.ToggleSettings() end)

    infoText = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    infoText:SetPoint("TOPLEFT", SIDEBAR + 6, -40)
    infoText:SetPoint("RIGHT", window, "RIGHT", -30, 0)
    infoText:SetJustifyH("LEFT")

    -- Column headers
    local x = SIDEBAR + 6 + ROW_HEIGHT + 4
    for _, column in ipairs(COLUMNS) do
        local key, label, width = column[1], column[2], column[3]
        local header = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
        header:SetSize(width, 20)
        header:SetPoint("TOPLEFT", window, "TOPLEFT", x, -60)
        header.key, header.label, header.farmLabel = key, label, column[5]
        header:SetScript("OnClick", function(self)
            if sortKey == self.key then
                sortDesc = not sortDesc
            else
                sortKey, sortDesc = self.key, self.key ~= "name"
            end
            ns.RefreshUI()
        end)
        headerButtons[#headerButtons + 1] = header
        x = x + width
    end
    local listRight = x

    -- Rows
    for i = 1, VISIBLE_ROWS do
        local frame = CreateFrame("Button", nil, window)
        frame:SetSize(listRight - SIDEBAR - 6, ROW_HEIGHT)
        frame:SetPoint("TOPLEFT", window, "TOPLEFT", SIDEBAR + 6, LIST_TOP - (i - 1) * ROW_HEIGHT)

        local highlight = frame:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetColorTexture(1, 1, 1, 0.08)
        if i % 2 == 0 then
            local stripe = frame:CreateTexture(nil, "BACKGROUND")
            stripe:SetAllPoints()
            stripe:SetColorTexture(1, 1, 1, 0.03)
        end

        frame.icon = frame:CreateTexture(nil, "ARTWORK")
        frame.icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
        frame.icon:SetPoint("LEFT", 0, 0)

        frame.cells = {}
        local cx = ROW_HEIGHT + 4
        for _, column in ipairs(COLUMNS) do
            local key, _, width, justify = column[1], column[2], column[3], column[4]
            local cell = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            cell:SetPoint("LEFT", frame, "LEFT", cx + 2, 0)
            cell:SetWidth(width - 4)
            cell:SetJustifyH(justify)
            cell:SetWordWrap(false)
            frame.cells[key] = cell
            cx = cx + width
        end
        -- Status messages ("no price: ...") need more room than the profit column.
        frame.cells.profit:ClearAllPoints()
        frame.cells.profit:SetPoint("RIGHT", frame.cells.margin, "LEFT", -4, 0)
        frame.cells.profit:SetWidth(WIDE_STATUS - 8)

        frame:SetScript("OnEnter", ShowTooltip)
        frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
        frame:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        frame:SetScript("OnClick", function(self, button)
            local row = self.row
            if row and row.farm then
                -- Right-click a stored farm session to delete it, after a confirmation.
                if button == "RightButton" and not row.running then
                    local popup = StaticPopup_Show("SLOPCRAFT_DELETE_FARM", row.farm.name)
                    if popup then popup.data = row.farm end
                end
                return
            end
            -- Shift links to chat, Ctrl previews; the game's handler decides which.
            if row and row.item and (IsShiftKeyDown() or IsControlKeyDown()) and HandleModifiedItemClick then
                local link = ns.ItemLink(row.item)
                if link then HandleModifiedItemClick(link) end
            end
        end)
        rowFrames[i] = frame
    end

    emptyText = window:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("TOP", window, "TOPLEFT", (SIDEBAR + listRight) / 2, LIST_TOP - 80)

    -- Scrolling: mouse wheel anywhere on the window, plus a plain slider.
    window:EnableMouseWheel(true)
    window:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        DrawRows()
    end)

    slider = CreateFrame("Slider", nil, window)
    slider:SetOrientation("VERTICAL")
    slider:SetSize(14, VISIBLE_ROWS * ROW_HEIGHT)
    slider:SetPoint("TOPLEFT", window, "TOPLEFT", listRight + 4, LIST_TOP)
    slider:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
    local track = slider:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(1, 1, 1, 0.06)
    slider:SetMinMaxValues(0, 0)
    slider:SetValueStep(1)
    slider:SetValue(0)
    slider:SetScript("OnValueChanged", function(self, value)
        if self.updating then return end
        offset = math.floor(value + 0.5)
        DrawRows()
    end)

    -- Filters along the bottom
    local filters = {
        { "hideIncomplete", "Hide incomplete prices", 170 },
        { "onlyKnown",      "Only recipes I know",    160 },
        { "hideCooldown",   "Hide cooldown crafts",   160 },
    }
    local fx = SIDEBAR + 6
    for _, def in ipairs(filters) do
        local button = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
        button:SetSize(def[3], 22)
        button:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", fx, 28)
        button.key, button.label = def[1], def[2]
        button:SetScript("OnClick", function(self)
            ns.db.filters[self.key] = not ns.db.filters[self.key]
            offset = 0
            ns.RefreshUI()
        end)
        filterButtons[#filterButtons + 1] = button
        fx = fx + def[3] + 6
    end

    -- Master Chef: click to step through auto, off, and 10% to 50% by hand.
    chefButton = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    chefButton:SetSize(170, 22)
    chefButton:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", fx, 28)
    chefButton:SetScript("OnClick", function()
        local now = ns.db.chef
        if now == nil then
            ns.db.chef = false
        elseif now == false then
            ns.db.chef = 0.10
        elseif now >= 0.45 then
            ns.db.chef = nil
        else
            ns.db.chef = math.floor(now * 10 + 0.5) / 10 + 0.10
        end
        ns.Invalidate()
    end)
    chefButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Master Chef talent")
        GameTooltip:AddLine("Chance that a cooking recipe makes its product twice. Cooking profits count the average yield.", 1, 1, 1, true)
        GameTooltip:AddLine("auto: 10% per talent point, read from your talents (now: " .. (self.why or "?") .. "); off if the game will not say.", 1, 1, 1, true)
        GameTooltip:AddLine("Click to step through auto, off, 10% ... 50%. Any other value: /sc chef <percent>.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    chefButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Farm session start/stop, bottom right, visible in every view.
    farmButton = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
    farmButton:SetSize(130, 22)
    farmButton:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -12, 28)
    farmButton:SetScript("OnClick", function()
        if ns.db.farm.active then
            ns.FarmStop()
        else
            ns.FarmStart()
        end
        selectedProf = FARM
        offset = 0
        ns.RefreshUI()
    end)

    local credits = window:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    credits:SetPoint("BOTTOM", window, "BOTTOM", 0, 10)
    credits:SetText(ns.CREDITS)

    StaticPopupDialogs["SLOPCRAFT_DELETE_FARM"] = {
        text = "Delete the farm session \"%s\"?",
        button1 = YES, button2 = NO,
        OnAccept = function(_, session) ns.FarmDelete(session) end,
        timeout = 0, whileDead = true, hideOnEscape = true,
    }

    window:SetScript("OnShow", ns.RefreshUI)
    window:Hide()
end

-- Open the window on the farm sessions list.
function ns.ShowFarm()
    if not window then CreateWindow() end
    selectedProf = FARM
    sortKey, sortDesc = "profit", true
    offset = 0
    if window:IsShown() then
        ns.RefreshUI()
    else
        window:Show()
    end
end

function ns.ToggleUI()
    if not window then CreateWindow() end
    if window:IsShown() then
        window:Hide()
    else
        window:Show()
    end
end

-- Open the window on one profession. Accepts the ID the game reports, which
-- may be a per-expansion child of the bundled profession.
function ns.ShowProfession(profID)
    if not window then CreateWindow() end
    local profs = ns.Professions()
    if profID and not profs[profID] and ns.PROFESSION_PARENT then
        profID = ns.PROFESSION_PARENT[profID]
    end
    if profID and profs[profID] then
        selectedProf = profID
        offset = 0
    end
    if window:IsShown() then
        ns.RefreshUI()
    else
        window:Show()
    end
end

---------------------------------------------------------------------------
-- Button above the Professions window
---------------------------------------------------------------------------

local profButton

local function PlaceProfessionButton()
    local target = ProfessionsFrame or TradeSkillFrame
    if not target then return false end
    if not profButton then
        profButton = CreateFrame("Button", "SlopcraftProfessionButton", target, "UIPanelButtonTemplate")
        profButton:SetSize(130, 22)
        profButton:SetText("Crafting Profit")
        profButton:SetScript("OnClick", function()
            -- Jump straight to the profession whose window is open.
            local profID
            local T = C_TradeSkillUI
            if T and T.GetBaseProfessionInfo then
                local ok, base = pcall(T.GetBaseProfessionInfo)
                if ok and type(base) == "table" then profID = base.professionID end
            end
            ns.ShowProfession(profID)
        end)
    end
    if profButton:GetParent() ~= target then profButton:SetParent(target) end
    profButton:ClearAllPoints()
    profButton:SetPoint("BOTTOMRIGHT", target, "TOPRIGHT", -4, 2)
    profButton:Show()
    return true
end

-- The Professions window is created on demand and may not exist yet when the
-- first show event arrives, so try again shortly after.
ns.On("TRADE_SKILL_SHOW", function()
    if not PlaceProfessionButton() then
        C_Timer.After(0.5, PlaceProfessionButton)
    end
end)

-- Item names and icons arrive asynchronously: redraw shortly after they do.
local redrawQueued = false
ns.On("GET_ITEM_INFO_RECEIVED", function()
    if redrawQueued or not window or not window:IsShown() then return end
    redrawQueued = true
    C_Timer.After(0.3, function()
        redrawQueued = false
        ns.RefreshUI()
    end)
end)
