-- Slopcraft: Auction House scan. Runs only when you click the button or type
-- /sc scan with the Auction House open. One scan per request, read-only.
--
-- Default method is a browse scan: one empty search, paged to the end. Each row
-- is one item with its lowest price and total quantity listed. "/sc scan full"
-- uses the game's full dump instead, which has a 15-minute account-wide cooldown.

local _, ns = ...

local STALL_TIMEOUT = 26      -- seconds without any answer before giving up; leaves 8 s after the last retry
local REPLICATE_CHUNK = 2000  -- full-dump rows read per frame
local RETRY_AFTER = 6         -- seconds of silence before asking for the next page again
local MAX_RETRIES = 3
local LOG_LINES = 400

local AH = C_AuctionHouse
local ahOpen = false
local scan            -- state of the running scan, nil when idle
local scanButton, openButton

-- Debug log, kept in the saved variables while "/sc debug on" is set.
local function Log(fmt, ...)
    if not ns.db or not ns.db.debug then return end
    local log = ns.db.debugLog
    if not log then
        log = {}
        ns.db.debugLog = log
    end
    local at = scan and scan.started and (GetTime() - scan.started) or 0
    log[#log + 1] = string.format("%s +%.1fs ", date("%H:%M:%S"), at) .. string.format(fmt, ...)
    while #log > LOG_LINES do table.remove(log, 1) end
end

ns.Log = Log

local function SetButtonText(text)
    if scanButton then scanButton:SetText(text) end
end

local function Stop()
    if scan and scan.ticker then scan.ticker:Cancel() end
    scan = nil
    SetButtonText("Scan Auction")
end

local function Abort(reason)
    if not scan then return end
    Log("ABORT: %s (rows so far %d)", reason, scan.count or 0)
    Stop()
    ns.Print("scan stopped: " .. reason)
end

local function Save(prices, qty, count, skipped, partial)
    if count == 0 then
        Stop()
        ns.Print("scan returned no usable prices" .. (skipped > 0 and (" (" .. skipped .. " rows unreadable)") or "")
            .. ". The previous snapshot is kept.")
        return
    end
    local took = GetTime() - scan.started
    Log("SAVE: %d items, %d rows skipped, %.1f s, partial=%s, retries=%d, throttle waits=%d, longest silence %.1f s",
        count, skipped, took, tostring(partial), scan.retriesTotal or 0, scan.waits or 0, scan.longest or 0)
    Stop()
    local bucket = ns.Bucket()
    local snapshot = {
        time = time(), count = count, partial = partial or nil, prices = prices, qty = qty,
    }
    -- Fold the difference to the previous scan into the price/sales history.
    local previous = ns.db.snapshots[bucket]
    ns.RecordSnapshot(bucket, previous, snapshot)
    -- An incomplete scan is cheapest-first, so the expensive items are missing.
    -- Keep their prices from the previous snapshot instead of losing them.
    local carried = 0
    if partial and previous then
        for id, price in pairs(previous.prices) do
            if not prices[id] then
                prices[id] = price
                qty[id] = previous.qty[id]
                carried = carried + 1
            end
        end
        snapshot.count = count + carried
        Log("SAVE: kept %d older prices from the previous snapshot", carried)
    end
    ns.db.snapshots[bucket] = snapshot
    ns.Invalidate()
    ns.Print(string.format("scan done: %d items in %.0f s%s%s. /sc to see the results.",
        count, took,
        skipped > 0 and (", " .. skipped .. " rows skipped") or "",
        partial and string.format(", INCOMPLETE (the server stopped answering; %s, scan again)",
            carried > 0 and (carried .. " items keep their older price") or "the most expensive items are missing") or ""))
end

---------------------------------------------------------------------------
-- Browse scan
---------------------------------------------------------------------------

local function FinishBrowse(partial)
    local results = AH.GetBrowseResults()
    local prices, qty, count, skipped = {}, {}, 0, 0
    local seen, repeats = {}, 0
    Log("READ: %d rows, full=%s, partial=%s", #results, tostring(AH.HasFullBrowseResults()), tostring(partial))
    for i = 1, #results do
        local row = results[i]
        local key = row.itemKey
        local id = key and key.itemID
        local price, quantity = row.minPrice, row.totalQuantity
        -- A page asked for twice may arrive twice: count each variant once.
        local variant
        if id and not ns.IsSecret(id) then
            variant = id .. ":" .. tostring(key.itemLevel) .. ":" .. tostring(key.itemSuffix) .. ":" .. tostring(key.battlePetSpeciesID)
        end
        if variant and seen[variant] then
            repeats = repeats + 1
        elseif id and price and not ns.IsSecret(id) and not ns.IsSecret(price) and price > 0 then
            -- Gear appears once per variant (suffix, level): keep the cheapest.
            seen[variant] = true
            if not prices[id] then
                count = count + 1
                prices[id] = price
            elseif price < prices[id] then
                prices[id] = price
            end
            if quantity and not ns.IsSecret(quantity) then
                qty[id] = (qty[id] or 0) + quantity
            end
        else
            skipped = skipped + 1
        end
    end
    if repeats > 0 then Log("READ: %d repeated rows ignored", repeats) end
    if results[1] then
        ns.lastBrowseSample = { ns.Describe(results[1], 3), ns.Describe(results[#results], 3) }
    end
    Save(prices, qty, count, skipped, partial)
end

local function SendBrowse()
    if not scan or scan.sent then return end
    if not AH.IsThrottledMessageSystemReady() then return end  -- retried on the ready event
    scan.sent = true
    scan.last = GetTime()
    Log("SEND: empty browse search")
    local sorts = {}
    if Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price then
        sorts[1] = { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false }
    end
    scan.sending = true
    local ok, err = pcall(AH.SendBrowseQuery, {
        searchString = "", sorts = sorts, filters = {}, itemClassFilters = {},
    })
    if scan then scan.sending = false end
    if not ok then Abort("the game rejected the search (" .. tostring(err) .. ")") end
end

local function RequestMore()
    if not scan or scan.mode ~= "browse" then return end
    if AH.IsThrottledMessageSystemReady() then
        scan.waiting = false
        scan.asked = GetTime()
        AH.RequestMoreBrowseResults()
    else
        if not scan.waiting then
            scan.waits = (scan.waits or 0) + 1
            Log("WAIT: server throttle not ready at %d rows", scan.count)
        end
        scan.waiting = true
    end
end

local function OnBrowseResults(added)
    if not scan or scan.mode ~= "browse" or not scan.sent then return end
    local silence = GetTime() - scan.last
    if silence > (scan.longest or 0) then scan.longest = silence end
    scan.last = GetTime()
    scan.retries = 0
    if type(added) == "table" then
        scan.count = scan.count + #added
    else
        scan.count = #AH.GetBrowseResults()
    end
    SetButtonText("Scanning " .. scan.count)
    Log("PAGE: %s, +%s rows, total %d, full=%s, after %.1f s", type(added) == "table" and "added" or "updated",
        type(added) == "table" and #added or "?", scan.count, tostring(AH.HasFullBrowseResults()), silence)
    if AH.HasFullBrowseResults() then
        FinishBrowse(false)
    else
        RequestMore()
    end
end

---------------------------------------------------------------------------
-- Full dump (ReplicateItems)
---------------------------------------------------------------------------

local function ReadReplicate()
    if not scan or scan.mode ~= "replicate" then return end
    local total = scan.total
    local last = math.min(scan.index + REPLICATE_CHUNK - 1, total - 1)
    for i = scan.index, last do
        local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = AH.GetReplicateItemInfo(i)
        if id and buyout and count and not ns.IsSecret(id) and not ns.IsSecret(buyout)
            and not ns.IsSecret(count) and buyout > 0 and count > 0 then
            local unit = buyout / count
            if not scan.prices[id] then
                scan.items = scan.items + 1
                scan.prices[id] = unit
            elseif unit < scan.prices[id] then
                scan.prices[id] = unit
            end
            scan.qty[id] = (scan.qty[id] or 0) + count
        else
            scan.skipped = scan.skipped + 1
        end
    end
    scan.index = last + 1
    scan.last = GetTime()
    SetButtonText(string.format("Reading %d%%", math.floor(scan.index / total * 100)))
    if scan.index >= total then
        Save(scan.prices, scan.qty, scan.items, scan.skipped, false)
    else
        -- Continue next frame, but only if this same scan is still the running one.
        local mine = scan
        C_Timer.After(0, function()
            if scan == mine then ReadReplicate() end
        end)
    end
end

-- The result event is unreliable on Forever, so the row count is polled instead.
local function PollReplicate()
    if not scan or scan.mode ~= "replicate" or scan.reading then return end
    local n = AH.GetNumReplicateItems()
    if type(n) == "number" and n > 0 then
        if n == scan.seen then
            scan.reading = true
            scan.total, scan.index = n, 0
            ns.lastReplicateSample = { n = n, first = ns.Describe({ AH.GetReplicateItemInfo(0) }, 1) }
            ReadReplicate()
        else
            scan.seen = n
            scan.last = GetTime()
            SetButtonText("Receiving " .. n)
        end
    end
end

---------------------------------------------------------------------------
-- Start / watchdog
---------------------------------------------------------------------------

local function Watchdog()
    if not scan then return end
    if scan.mode == "replicate" then PollReplicate() end
    if not scan then return end
    if scan.mode == "browse" and scan.sent and scan.count > 0 then
        if scan.waiting then
            RequestMore()  -- in case the "ready" event never came
        elseif (scan.retries or 0) < MAX_RETRIES and GetTime() - (scan.asked or scan.last) > RETRY_AFTER
            and not AH.HasFullBrowseResults() and AH.IsThrottledMessageSystemReady() then
            -- The server sometimes drops a page request when it is busy: ask again.
            scan.retries = (scan.retries or 0) + 1
            scan.retriesTotal = (scan.retriesTotal or 0) + 1
            Log("RETRY %d: no answer for %.1f s at %d rows", scan.retries, GetTime() - scan.last, scan.count)
            RequestMore()
        end
    end
    if GetTime() - scan.last > STALL_TIMEOUT then
        if scan.mode == "browse" and scan.count > 0 then
            Log("STALL: no answer for %d s at %d rows", STALL_TIMEOUT, scan.count)
            FinishBrowse(not AH.HasFullBrowseResults())
        elseif scan.mode == "replicate" then
            Abort("no full dump arrived. It is limited to one per 15 minutes per account; use the normal scan instead.")
        else
            Abort("the Auction House did not answer.")
        end
    end
end

function ns.StartScan(mode)
    if not ahOpen then
        ns.Print("open the Auction House first.")
        return
    end
    if scan then
        ns.Print("a scan is already running.")
        return
    end
    if not (AH and AH.SendBrowseQuery and AH.GetBrowseResults) then
        ns.Print("this client has no Auction House scan API.")
        return
    end
    scan = { mode = mode, started = GetTime(), last = GetTime(), count = 0 }
    scan.ticker = C_Timer.NewTicker(1, Watchdog)
    Log("START: %s scan, %s, throttle ready=%s", mode, ns.Bucket(), tostring(AH.IsThrottledMessageSystemReady and AH.IsThrottledMessageSystemReady()))
    SetButtonText("Scanning...")
    if mode == "replicate" then
        scan.prices, scan.qty, scan.items, scan.skipped = {}, {}, 0, 0
        local ok, err = pcall(AH.ReplicateItems)
        if not ok then Abort("the game rejected the full dump (" .. tostring(err) .. ")") end
    else
        SendBrowse()
    end
end

-- Any other search replaces the result list the scan is reading. If one starts
-- while a browse scan runs (you clicked something in the Auction House window),
-- the scan is dropped and the previous snapshot is kept, instead of saving a
-- filtered list as if it were everything.
local function OnForeignSearch()
    if scan and scan.mode == "browse" and not scan.sending then
        Abort("another Auction House search started. Leave the window alone while scanning, then scan again.")
    end
end
-- The watch is installed once at login and cannot be removed again, so the
-- "/sc hooks off" switch takes effect after a /reload. It exists to test whether
-- the watch is what another Auction House addon trips over.
ns.OnReady(function()
    if ns.db.hooks == false or not (AH and hooksecurefunc) then return end
    for _, name in ipairs({ "SendBrowseQuery", "SearchForFavorites", "SearchForItemKeys" }) do
        if AH[name] then hooksecurefunc(AH, name, OnForeignSearch) end
    end
end)

ns.commands.hooks = function(arg)
    if arg == "on" or arg == "off" then
        ns.db.hooks = arg == "on"
        ns.Print("Auction House search watch will be " .. arg .. " after /reload.")
        return
    end
    ns.Print("Auction House search watch is " .. (ns.db.hooks == false and "off" or "on")
        .. ". It cancels a Slopcraft scan when another search starts. Usage: /sc hooks on|off, then /reload")
end

-- The game names the addon and the function whenever it blocks an action
-- ("Interface action failed because of an AddOn"). Keep the last few, and say
-- so in chat while the debug log is on.
local function OnBlocked(kind, addon, func)
    local line = string.format("%s %s: addon %s, function %s", date("%H:%M:%S"), kind, tostring(addon), tostring(func))
    if ns.db then
        ns.db.blocked = ns.db.blocked or {}
        table.insert(ns.db.blocked, line)
        while #ns.db.blocked > 20 do table.remove(ns.db.blocked, 1) end
        if ns.db.debug then ns.Print("the game blocked an action - " .. line) end
    end
    Log("BLOCKED: %s", line)
end
ns.On("ADDON_ACTION_BLOCKED", function(addon, func) OnBlocked("blocked", addon, func) end)
ns.On("ADDON_ACTION_FORBIDDEN", function(addon, func) OnBlocked("forbidden", addon, func) end)

ns.commands.blocked = function()
    local list = ns.db.blocked or {}
    ns.Print(#list .. " blocked actions recorded" .. (#list > 0 and ":" or "."))
    for _, line in ipairs(list) do print("  " .. line) end
end

ns.commands.scan = function(arg)
    ns.StartScan(arg == "full" and "replicate" or "browse")
end

ns.commands.debug = function(arg)
    arg = string.lower(arg or "")
    if arg == "on" or arg == "off" then
        ns.db.debug = arg == "on" or nil
        ns.Print("scan debug log is " .. arg .. ".")
    elseif arg == "clear" then
        ns.db.debugLog = nil
        ns.Print("scan debug log cleared.")
    else
        local log = ns.db.debugLog or {}
        local lines = tonumber(arg) or 25
        ns.Print(string.format("scan debug log is %s, %d lines kept. Last %d:", ns.db.debug and "on" or "off", #log, math.min(lines, #log)))
        for i = math.max(1, #log - lines + 1), #log do print("  " .. log[i]) end
        print("  Usage: /sc debug on|off|clear|<lines>. The whole log is in the SlopcraftDB saved variables file after /reload.")
    end
end

ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function() OnBrowseResults(nil) end)
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(added) OnBrowseResults(added) end)
ns.On("AUCTION_HOUSE_BROWSE_FAILURE", function()
    if scan and scan.mode == "browse" then Abort("the Auction House reported a search failure.") end
end)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function()
    if not scan or scan.mode ~= "browse" then return end
    if not scan.sent then
        SendBrowse()
    elseif scan.waiting then
        RequestMore()
    end
end)

---------------------------------------------------------------------------
-- Buttons above the Auction House window
---------------------------------------------------------------------------

local function CreateButtons()
    if scanButton then return end
    local parent = UIParent  -- PlaceButtons moves them onto the Auction House window

    scanButton = CreateFrame("Button", "SlopcraftScanButton", parent, "UIPanelButtonTemplate")
    scanButton:SetSize(130, 22)
    scanButton:SetText("Scan Auction")
    scanButton:SetScript("OnClick", function() ns.StartScan("browse") end)
    scanButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Slopcraft")
        GameTooltip:AddLine("Reads the lowest price of everything listed and saves it as the snapshot used for crafting profit. Leave the Auction House window alone until it finishes.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    scanButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    openButton = CreateFrame("Button", "SlopcraftOpenButton", parent, "UIPanelButtonTemplate")
    openButton:SetSize(130, 22)
    openButton:SetText("Crafting Profit")
    openButton:SetScript("OnClick", function() ns.ToggleUI() end)

    openButton:SetPoint("RIGHT", scanButton, "LEFT", -4, 0)
end

-- With Auctionator as the price source there is nothing for our own scan to do.
function ns.UpdateScanButton()
    if scanButton then scanButton:SetShown(ahOpen and not (ns.UsingAuctionator and ns.UsingAuctionator())) end
end

-- The Auction House window is created on demand and may not exist yet when the
-- first show event reaches us, so placement is re-checked on every open.
local function PlaceButtons()
    CreateButtons()
    local target = AuctionHouseFrame
    if target then
        if scanButton:GetParent() ~= target then
            scanButton:SetParent(target)
            openButton:SetParent(target)
        end
        scanButton:ClearAllPoints()
        scanButton:SetPoint("BOTTOMRIGHT", target, "TOPRIGHT", -4, 2)
    else
        scanButton:ClearAllPoints()
        scanButton:SetPoint("TOP", UIParent, "TOP", 70, -40)
    end
    openButton:Show()
    ns.UpdateScanButton()
end

ns.On("AUCTION_HOUSE_SHOW", function()
    ahOpen = true
    PlaceButtons()
    if not AuctionHouseFrame then
        C_Timer.After(0.5, function()
            if ahOpen then PlaceButtons() end
        end)
    end
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
    ahOpen = false
    Abort("the Auction House was closed.")
    if scanButton then
        scanButton:Hide()
        openButton:Hide()
    end
end)
