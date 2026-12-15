-- Slopcraft: price source (own scan or Auctionator), minimap button, settings window.

local _, ns = ...

---------------------------------------------------------------------------
-- Auctionator as a price source
---------------------------------------------------------------------------
-- Auctionator keeps its own price database and offers other addons a small
-- read-only API. With it selected, Slopcraft takes prices from there and its own
-- Scan Auction button is not needed. Units listed are read from Auctionator's
-- price history where possible; "Sold/day" still comes from Slopcraft's own
-- scan history, if there is any.

local CALLER = "slopcraft"   -- Auctionator wants the calling addon's name

local function AuctionatorAPI()
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if type(api) == "table" and type(api.GetAuctionPriceByItemID) == "function" then return api end
    return nil
end

function ns.AuctionatorAvailable()
    return AuctionatorAPI() ~= nil
end

-- True when prices should come from Auctionator: chosen and actually loaded.
function ns.UsingAuctionator()
    return ns.db ~= nil and ns.db.source == "auctionator" and AuctionatorAPI() ~= nil
end

-- Units listed are not part of Auctionator's public API, but its price history
-- records how many were available on each day it saw the item. This reads the
-- newest such entry from Auctionator's own database, carefully: the layout is
-- Auctionator's private business and may differ between versions, so anything
-- unexpected just means "unknown".
local function NewestAvailable(list, dayField, countField)
    local bestDay, best
    for key, entry in pairs(list) do
        local day, count
        if dayField then
            if type(entry) == "table" then day, count = tonumber(entry[dayField]), entry[countField] end
        else
            day, count = tonumber(key), entry
        end
        if day and type(count) == "number" and (not bestDay or day > bestDay) then
            bestDay, best = day, count
        end
    end
    return best
end

local function AuctionatorQuantity(itemID)
    local db = Auctionator and Auctionator.Database
    if type(db) ~= "table" then return nil end
    local key = tostring(itemID)
    -- Preferred: the history accessor, which hides how entries are stored.
    if type(db.GetHistory) == "function" then
        local ok, history = pcall(db.GetHistory, db, key)
        if ok and type(history) == "table" then
            local count = NewestAvailable(history, "rawDay", "available")
            if count then return count end
        end
    end
    -- Fallback: the raw entry, { a = { [day] = units available } }.
    local raw = type(db.db) == "table" and db.db[key]
    if type(raw) == "table" and type(raw.a) == "table" then
        return NewestAvailable(raw.a)
    end
    return nil
end

local external   -- stands in for a snapshot; prices are looked up on demand

function ns.AuctionatorSnapshot()
    if not external then
        local prices = setmetatable({}, { __index = function(_, itemID)
            local api = AuctionatorAPI()
            if not api then return nil end
            local ok, price = pcall(api.GetAuctionPriceByItemID, CALLER, itemID)
            if ok and type(price) == "number" and not ns.IsSecret(price) and price > 0 then return price end
            return nil
        end })
        external = { external = "Auctionator", time = time(), prices = prices }
        local snapshot = external
        external.qty = setmetatable({}, { __index = function(_, itemID)
            local ok, count = pcall(AuctionatorQuantity, itemID)
            if ok and type(count) == "number" and not ns.IsSecret(count) and count >= 0 then
                snapshot.qtyWorks = true  -- this Auctionator version does give quantities
                return count
            end
            return nil
        end })
    end
    external.time = time()
    return external
end

function ns.SetSource(source)
    ns.db.source = source
    ns.Invalidate()
    if ns.UpdateScanButton then ns.UpdateScanButton() end
end

StaticPopupDialogs["SLOPCRAFT_USE_AUCTIONATOR"] = {
    text = "Slopcraft: Auctionator is installed.\n\nUse Auctionator's prices for crafting profit instead of Slopcraft's own Auction House scan?\n\nYou can change this later in Slopcraft's settings.",
    button1 = YES, button2 = NO,
    OnAccept = function()
        ns.SetSource("auctionator")
        ns.Print("using Auctionator's prices. Scan with Auctionator as usual.")
    end,
    OnCancel = function()
        ns.SetSource("own")
        ns.Print("using Slopcraft's own scan.")
    end,
    timeout = 0, whileDead = true, hideOnEscape = false,
}

ns.On("PLAYER_LOGIN", function()
    C_Timer.After(4, function()
        if not ns.db then return end
        local api = AuctionatorAPI()
        if not api then return end
        -- Recalculate when Auctionator's prices change (after one of its scans).
        if type(api.RegisterForDBUpdate) == "function" then
            pcall(api.RegisterForDBUpdate, CALLER, function()
                if ns.UsingAuctionator() then ns.Invalidate() end
            end)
        end
        if ns.db.source == nil then StaticPopup_Show("SLOPCRAFT_USE_AUCTIONATOR") end
    end)
end)

ns.commands.source = function(arg)
    arg = string.lower(arg or "")
    if arg == "own" or arg == "slopcraft" then
        ns.SetSource("own")
    elseif arg == "auctionator" then
        if not ns.AuctionatorAvailable() then
            ns.Print("Auctionator is not loaded.")
            return
        end
        ns.SetSource("auctionator")
    end
    ns.Print("prices come from " .. (ns.UsingAuctionator() and "Auctionator" or "Slopcraft's own scan")
        .. ". Usage: /sc source own|auctionator")
end

---------------------------------------------------------------------------
-- Settings window
---------------------------------------------------------------------------

local settings
local controls = {}

local function RefreshSettings()
    if not settings or not settings:IsShown() then return end
    for _, control in ipairs(controls) do control.refresh() end
end

local function Header(text, y)
    local label = settings:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("TOPLEFT", 16, y)
    label:SetText(text)
end

local function Hint(owner, title, text)
    owner:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title)
        GameTooltip:AddLine(text, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    owner:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function Check(label, y, get, set, hint)
    local box = CreateFrame("CheckButton", nil, settings, "UICheckButtonTemplate")
    box:SetSize(24, 24)
    box:SetPoint("TOPLEFT", 16, y)
    local text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("LEFT", box, "RIGHT", 4, 0)
    text:SetText(label)
    box:SetHitRectInsets(0, -text:GetStringWidth() - 6, 0, 0)  -- the label is clickable too
    box:SetScript("OnClick", function(self)
        set(self:GetChecked() and true or false)
        RefreshSettings()
    end)
    box.refresh = function() box:SetChecked(get() and true or false) end
    if hint then Hint(box, label, hint) end
    controls[#controls + 1] = box
    return box
end

-- A labelled number box. `set` receives the number typed, or nil if it is not one.
local function Number(label, y, get, set, hint)
    local text = settings:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("TOPLEFT", 20, y - 5)
    text:SetText(label)
    local box = CreateFrame("EditBox", nil, settings, "InputBoxTemplate")
    box:SetSize(56, 20)
    box:SetPoint("TOPLEFT", 290, y - 1)
    box:SetAutoFocus(false)
    box:SetMaxLetters(6)
    local function Apply(self)
        set(tonumber(self:GetText()))
        self:ClearFocus()
        RefreshSettings()
    end
    box:SetScript("OnEnterPressed", Apply)
    box:SetScript("OnEditFocusLost", function(self) self:SetText(get()) end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    box.refresh = function()
        if not box:HasFocus() then box:SetText(get()) end
    end
    if hint then Hint(box, label, hint .. "\n\nType a number and press Enter.") end
    controls[#controls + 1] = box
    return box
end

local function Button(label, x, y, width, onClick, hint)
    local button = CreateFrame("Button", nil, settings, "UIPanelButtonTemplate")
    button:SetSize(width, 22)
    button:SetPoint("TOPLEFT", x, y)
    button:SetText(label)
    button:SetScript("OnClick", function(self)
        onClick(self)
        RefreshSettings()
    end)
    if hint then Hint(button, label, hint) end
    return button
end

local function CreateSettings()
    settings = CreateFrame("Frame", "SlopcraftSettingsFrame", UIParent, "BackdropTemplate")
    settings:SetSize(380, 566)
    settings:SetFrameStrata("DIALOG")
    settings:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    settings:SetBackdropColor(0, 0, 0, 0.97)
    settings:SetPoint("CENTER")
    settings:SetClampedToScreen(true)
    settings:SetMovable(true)
    settings:EnableMouse(true)
    settings:RegisterForDrag("LeftButton")
    settings:SetScript("OnDragStart", settings.StartMoving)
    settings:SetScript("OnDragStop", settings.StopMovingOrSizing)
    table.insert(UISpecialFrames, "SlopcraftSettingsFrame")  -- Escape closes it

    local title = settings:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText("Slopcraft settings")
    local close = CreateFrame("Button", nil, settings, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 0, 0)

    local y = -44
    Header("Prices", y)
    y = y - 20
    local source = Button("", 16, y, 348, function()
        if ns.UsingAuctionator() then
            ns.SetSource("own")
        elseif ns.AuctionatorAvailable() then
            ns.SetSource("auctionator")
        else
            ns.Print("Auctionator is not loaded, so only Slopcraft's own scan is available.")
        end
    end, "Slopcraft's own scan: the Scan Auction button above the Auction House window.\n\nAuctionator: prices from Auctionator's database, kept current by Auctionator's own scans. Units listed are taken from Auctionator's price history when it has them.")
    source.refresh = function()
        local text = "Price source: " .. (ns.UsingAuctionator() and "|cff40ff40Auctionator|r" or "|cff40ff40Slopcraft scan|r")
        if not ns.AuctionatorAvailable() then text = text .. " |cff808080(Auctionator not installed)|r" end
        source:SetText(text)
    end
    controls[#controls + 1] = source
    y = y - 28
    Number("Auction House cut, percent", y,
        function() return string.format("%g", ns.db.cut * 100) end,
        function(n)
            if n and n >= 0 and n <= 50 then
                ns.db.cut = n / 100
                ns.Invalidate()
            end
        end, "Taken off every sale in the profit maths. 5 for your faction's house; the neutral house takes more. 0 to 50.")
    y = y - 26
    Number("Hide items with fewer units listed than", y,
        function() return tostring(ns.db.minSupply) end,
        function(n)
            if n and n >= 0 then
                ns.db.minSupply = math.floor(n)
                ns.Invalidate()
            end
        end, "Filters out thin markets where one silly listing sets the price. Ignored with Auctionator prices if this Auctionator version gives no quantities.")
    y = y - 28
    Check("Cost a reagent as crafted when that is cheaper", y,
        function() return ns.db.subcraft end,
        function(on) ns.db.subcraft = on; ns.Invalidate() end,
        "Only recipes the game listed in one of your own profession windows count.")

    y = y - 36
    Header("Profit list", y)
    y = y - 20
    for _, def in ipairs({
        { "hideIncomplete", "Hide recipes with a missing price" },
        { "onlyKnown",      "Only recipes I know" },
        { "hideCooldown",   "Hide cooldown crafts" },
    }) do
        local key = def[1]
        Check(def[2], y, function() return ns.db.filters[key] end,
            function(on) ns.db.filters[key] = on; ns.Invalidate() end)
        y = y - 24
    end

    y = y - 12
    Header("Master Chef (cooking talent)", y)
    y = y - 20
    local chef = Button("", 16, y, 348, function()
        -- auto -> off -> by hand (keeps the last percentage) -> auto
        if ns.db.chef == nil then
            ns.db.chef = false
        elseif ns.db.chef == false then
            ns.db.chef = ns.db.chefByHand or 0.5
        else
            ns.db.chef = nil
        end
        ns.Invalidate()
    end, "Chance that a cooking recipe makes its product twice; cooking profits count the average yield.\n\nAuto reads your talent points (10% each). Off ignores the talent. By hand uses the percentage below.")
    chef.refresh = function()
        local chance, why = ns.ChefChance()
        local mode = ns.db.chef == nil and "auto" or ns.db.chef == false and "off" or "by hand"
        chef:SetText(string.format("Mode: |cff40ff40%s|r  (%g%%, %s)", mode, chance * 100, why))
    end
    controls[#controls + 1] = chef
    y = y - 28
    Number("Chance by hand, percent", y,
        function()
            local n = type(ns.db.chef) == "number" and ns.db.chef or ns.db.chefByHand or 0.5
            return string.format("%g", n * 100)
        end,
        function(n)
            if n and n >= 0 and n <= 100 then
                ns.db.chefByHand = n / 100
                ns.db.chef = n / 100
                ns.Invalidate()
            end
        end, "Typing a value here switches the mode to 'by hand'. 0 to 100.")

    y = y - 36
    Header("Interface", y)
    y = y - 20
    Check("Auction House price on item tooltips", y,
        function() return ns.db.tooltip ~= false end,
        function(on) ns.db.tooltip = on end,
        "Lowest price from your last scan on every item tooltip. Not shown while Auctionator is the price source, since Auctionator adds its own.")
    y = y - 24
    Check("Minimap button", y,
        function() return not ns.db.minimap.hide end,
        function(on) ns.db.minimap.hide = not on; ns.UpdateMinimapButton() end,
        "Left-click opens the crafting profit window, right-click opens a menu, drag moves it around the minimap.")
    y = y - 24
    Check("Scan debug log", y,
        function() return ns.db.debug == true end,
        function(on) ns.db.debug = on or nil end,
        "Records what each Auction House scan did (pages, waits, retries, stalls). Use it to track down scans that stop early.")

    y = y - 36
    Header("Tools", y)
    y = y - 22
    Button("Print debug log", 16, y, 170, function() ns.commands.debug("40") end,
        "Prints the last 40 lines of the scan debug log to chat.")
    Button("Clear debug log", 194, y, 170, function() ns.commands.debug("clear") end)
    y = y - 26
    Button("Reset scan history", 16, y, 170, function() StaticPopup_Show("SLOPCRAFT_RESET_HISTORY") end,
        "Forgets the usual prices and sold-per-day figures collected from your scans for this faction.")
    Button("Recipe counts", 194, y, 170, function() ns.commands.recipes() end,
        "Prints how many recipes are loaded per profession.")

    StaticPopupDialogs["SLOPCRAFT_RESET_HISTORY"] = {
        text = "Clear Slopcraft's scan history (usual prices, sold per day) for this faction?",
        button1 = YES, button2 = NO,
        OnAccept = function() ns.commands.history("reset") end,
        timeout = 0, whileDead = true, hideOnEscape = true,
    }

    local note = settings:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    note:SetPoint("BOTTOM", 0, 12)
    note:SetText("Every setting also has a chat command: /sc help")

    settings:SetScript("OnShow", RefreshSettings)
    settings:Hide()
end

function ns.ShowSettings()
    if not settings then CreateSettings() end
    settings:Show()
    settings:Raise()
    RefreshSettings()
end

function ns.ToggleSettings()
    if settings and settings:IsShown() then
        settings:Hide()
    else
        ns.ShowSettings()
    end
end

ns.RefreshSettings = RefreshSettings
ns.commands.settings = function() ns.ToggleSettings() end
ns.commands.config = ns.commands.settings

---------------------------------------------------------------------------
-- Minimap button
---------------------------------------------------------------------------

local minimapButton

local function PlaceMinimapButton()
    local angle = math.rad(ns.db.minimap.angle or 215)
    local radius = Minimap:GetWidth() / 2 + 5
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function ShowMinimapMenu(owner)
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(owner, function(_, root)
            root:CreateTitle("Slopcraft")
            root:CreateButton("Crafting profit", function() ns.ToggleUI() end)
            root:CreateButton("Farm sessions", function() ns.ShowFarm() end)
            root:CreateButton("Settings", function() ns.ShowSettings() end)
        end)
    else
        ns.ShowSettings()  -- no menu system on this client: go straight to settings
    end
end

local function CreateMinimapButton()
    if not Minimap then return end
    minimapButton = CreateFrame("Button", "SlopcraftMinimapButton", Minimap)
    minimapButton:SetSize(31, 31)
    minimapButton:SetFrameStrata("MEDIUM")
    minimapButton:SetFrameLevel(8)
    minimapButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    minimapButton:RegisterForDrag("LeftButton")
    minimapButton:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local icon = minimapButton:CreateTexture(nil, "BACKGROUND")
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER", 0, 1)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02")
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    local border = minimapButton:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    minimapButton:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            ShowMinimapMenu(self)
        else
            ns.ToggleUI()
        end
    end)
    minimapButton:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            ns.db.minimap.angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            PlaceMinimapButton()
        end)
    end)
    minimapButton:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    minimapButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Slopcraft")
        GameTooltip:AddLine("Left-click: crafting profit window", 1, 1, 1)
        GameTooltip:AddLine("Right-click: menu and settings", 1, 1, 1)
        GameTooltip:AddLine("Drag: move around the minimap", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    minimapButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

function ns.UpdateMinimapButton()
    if not ns.db then return end
    if not minimapButton then
        if ns.db.minimap.hide then return end
        CreateMinimapButton()
        if not minimapButton then return end
    end
    PlaceMinimapButton()
    minimapButton:SetShown(not ns.db.minimap.hide)
end

ns.On("PLAYER_LOGIN", function() ns.UpdateMinimapButton() end)

ns.commands.minimap = function(arg)
    if arg == "on" or arg == "off" then
        ns.db.minimap.hide = arg == "off"
        ns.UpdateMinimapButton()
        RefreshSettings()
    end
    ns.Print("minimap button is " .. (ns.db.minimap.hide and "off" or "on") .. ". Usage: /sc minimap on|off")
end
