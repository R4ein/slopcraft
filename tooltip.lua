-- Slopcraft: Auction House price on item tooltips.
-- Any item tooltip (bags, bank, loot, chat links, vendors) gets the lowest price
-- from your last scan, how old that scan is, and the usual price and units sold
-- per day once there is scan history. Read-only; nothing is queried from the
-- server when a tooltip opens.

local _, ns = ...

local LABEL = "|cff33ff99AH|r"
local reported = {}  -- tooltip errors already written to the debug log

local function Age(seconds)
    if seconds < 5400 then return math.max(1, math.floor(seconds / 60 + 0.5)) .. " min ago" end
    if seconds < 172800 then return math.floor(seconds / 3600 + 0.5) .. " h ago" end
    return math.floor(seconds / 86400 + 0.5) .. " days ago"
end

-- Stack size of the bag slot (or similar button) the tooltip belongs to, if any.
local function OwnerCount(tooltip)
    local owner = tooltip.GetOwner and tooltip:GetOwner()
    local count = owner and owner.count
    if type(count) == "number" and not ns.IsSecret(count) and count > 1 then return count end
    return nil
end

local function AddPrice(tooltip, itemID)
    if not ns.db or ns.db.tooltip == false then return end
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
    if type(itemID) ~= "number" or ns.IsSecret(itemID) then return end
    local snapshot = ns.Snapshot()
    if not snapshot then return end
    if snapshot.external then return end  -- Auctionator is the source and adds its own tooltip lines

    local price = snapshot.prices[itemID]
    local age = Age(time() - snapshot.time)
    if not price then
        -- Only say "not listed" for things that were on the Auction House before;
        -- otherwise every soulbound item and quest item would get a useless line.
        if ns.AvgPrice(itemID) then
            tooltip:AddDoubleLine(LABEL .. " not listed", "|cff808080" .. age .. "|r", 0.6, 0.6, 0.6)
            tooltip:AddDoubleLine(LABEL .. " usual price", ns.Money(ns.AvgPrice(itemID)), 0.6, 0.6, 0.6, 1, 1, 1)
        end
        return
    end

    tooltip:AddDoubleLine(LABEL .. " lowest |cff808080(" .. age .. ")|r", ns.Money(price), 1, 1, 1, 1, 1, 1)
    local count = OwnerCount(tooltip)
    if count then
        tooltip:AddDoubleLine(LABEL .. " stack of " .. count, ns.Money(price * count), 1, 1, 1, 1, 1, 1)
    end
    local usual = ns.AvgPrice(itemID)
    if usual and usual > 0 and usual ~= price then
        local change = math.floor((price / usual - 1) * 100 + 0.5)
        local colour = change >= 0 and "|cff40ff40" or "|cffff4040"
        tooltip:AddDoubleLine(string.format("%s usual %s(today %+d%%)|r", LABEL, colour, change),
            ns.Money(usual), 1, 1, 1, 1, 1, 1)
    end
    local listed = snapshot.qty[itemID]
    local moved = ns.MovedPerDay(itemID)
    if listed or moved then
        tooltip:AddDoubleLine(LABEL .. " listed" .. (moved and " / sold per day" or ""),
            (listed or 0) .. (moved and (" / " .. math.floor(moved + 0.5)) or ""), 1, 1, 1, 1, 1, 1)
    end
end

-- The modern client hands every item tooltip to registered callbacks; older
-- clients fire a script on the tooltip frame instead. Use whichever exists.
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
        if type(data) ~= "table" then return end
        local ok, err = pcall(AddPrice, tooltip, data.id)
        -- Errors go to the debug log (/sc debug), once each, never to chat.
        if not ok and ns.Log and not reported[tostring(err)] then
            reported[tostring(err)] = true
            ns.Log("TOOLTIP: %s", tostring(err))
        end
    end)
else
    local function OnItem(tooltip)
        if not tooltip.GetItem then return end
        local _, link = tooltip:GetItem()
        local id = link and tonumber(string.match(link, "item:(%d+)"))
        if id then pcall(AddPrice, tooltip, id) end
    end
    for _, tooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
        if tooltip and tooltip.HasScript and tooltip:HasScript("OnTooltipSetItem") then
            tooltip:HookScript("OnTooltipSetItem", OnItem)
        end
    end
end

ns.commands.tooltip = function(arg)
    if arg == "on" or arg == "off" then
        ns.db.tooltip = arg == "on"
    end
    ns.Print("Auction House price on item tooltips is " .. (ns.db.tooltip == false and "off" or "on")
        .. ". Usage: /sc tooltip on|off")
end
