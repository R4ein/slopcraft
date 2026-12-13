-- Slopcraft: farm sessions. Start, go farm, stop: the addon records what ended up
-- in your bags and how long it took. Every stored session is valued again with
-- the latest Auction House snapshot, so the list shows what the things you have
-- actually farmed are worth per hour today.
--
-- Tracking is by bag contents, not chat messages: it sees loot, gathering,
-- skinning and anything else, in any language. Items and money that change
-- hands at a merchant, mailbox, bank, Auction House or in a trade are ignored,
-- so buying or selling during a session does not count as farming.

local _, ns = ...

local BAGS = { 0, 1, 2, 3, 4, 5 }  -- backpack, four bags, reagent bag
local MIN_SESSION = 60             -- seconds; shorter sessions are thrown away

local bags          -- [itemID] = count at the last look, nil until a baseline exists
local lastMoney
local open = {}     -- [window kind] = true while a window where items change hands is open
local settleUntil = 0   -- gear is being swapped: wait for bags and equipment to agree
local bagsDeferred = false
local graceUntil = 0
local resumedAt     -- GetTime() when the running session was started or resumed

local function Active() return ns.db.farm.active end

-- Everything you carry: bags plus worn equipment, so that taking gear off (or
-- putting it on) is not mistaken for loot gained or lost.
local function ReadBags()
    local counts = {}
    if GetInventoryItemID then
        for slot = 0, 19 do
            local id = GetInventoryItemID("player", slot)
            if id and not ns.IsSecret(id) then counts[id] = (counts[id] or 0) + 1 end
        end
    end
    if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then
        return counts
    end
    for _, bag in ipairs(BAGS) do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local id = info and info.itemID
            if id and not ns.IsSecret(id) then
                local count = info.stackCount
                if not count or ns.IsSecret(count) then count = 1 end
                counts[id] = (counts[id] or 0) + count
            end
        end
    end
    return counts
end

local function ReadMoney()
    local money = GetMoney and GetMoney()
    if not money or ns.IsSecret(money) then return nil end
    return money
end

local function Trading()
    return next(open) ~= nil or GetTime() < graceUntil
end

local function Elapsed(session)
    local total = session.elapsed or 0
    if session == Active() and resumedAt then total = total + (GetTime() - resumedAt) end
    return total
end

---------------------------------------------------------------------------
-- Valuation
---------------------------------------------------------------------------

-- What one unit is worth to you today: the Auction House price after the cut,
-- or the vendor sell price for things nobody lists.
function ns.ItemValue(itemID)
    local snapshot = ns.Snapshot()
    local price = snapshot and snapshot.prices[itemID]
    if price then return price * (1 - ns.db.cut), "AH" end
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getInfo then
        local sell = select(11, getInfo(itemID))
        if sell and not ns.IsSecret(sell) and sell > 0 then return sell, "vendor" end
    end
    return 0, nil
end

-- Returns total copper, units, and gold per hour (copper/hour) at today's prices.
function ns.FarmValue(session)
    local total, units = session.money or 0, 0
    for id, count in pairs(session.loot) do
        total = total + ns.ItemValue(id) * count
        units = units + count
    end
    local seconds = math.max(Elapsed(session), 1)
    return total, units, total / (seconds / 3600)
end

function ns.FarmElapsed(session) return Elapsed(session) end

---------------------------------------------------------------------------
-- Watching bags and money
---------------------------------------------------------------------------

local refreshQueued = false
local function QueueRefresh()
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(1, function()
        refreshQueued = false
        ns.RefreshUI()
    end)
end

local function OnBags()
    if not ns.db or not bags then return end
    -- Mid gear swap the item can be in neither place for a moment: look again
    -- once it has settled, against the unchanged baseline.
    if GetTime() < settleUntil then
        if not bagsDeferred then
            bagsDeferred = true
            C_Timer.After(0.6, function()
                bagsDeferred = false
                OnBags()
            end)
        end
        return
    end
    local now = ReadBags()
    local session = Active()
    if session and not Trading() then
        local loot = session.loot
        for id, count in pairs(now) do
            local gained = count - (bags[id] or 0)
            if gained > 0 then loot[id] = (loot[id] or 0) + gained end
        end
        -- Something left the bags (used, smelted, destroyed): it is no longer part
        -- of the haul. Only what this session gained can be taken away again.
        for id, count in pairs(bags) do
            local lost = count - (now[id] or 0)
            if lost > 0 and loot[id] then
                local left = loot[id] - lost
                loot[id] = left > 0 and left or nil
            end
        end
        QueueRefresh()
    end
    bags = now
end

local function OnMoney()
    local money = ReadMoney()
    if not money then return end
    local session = ns.db and Active()
    if session and lastMoney and money > lastMoney and not Trading() then
        session.money = (session.money or 0) + (money - lastMoney)
        QueueRefresh()
    end
    lastMoney = money
end

ns.On("BAG_UPDATE_DELAYED", OnBags)
ns.On("PLAYER_EQUIPMENT_CHANGED", function()
    settleUntil = GetTime() + 0.5
    OnBags()
end)
ns.On("PLAYER_MONEY", OnMoney)

-- Bags are not fully loaded at login. Take the baseline a moment later, and
-- until then count nothing, so a whole bag is never mistaken for loot.
ns.On("PLAYER_ENTERING_WORLD", function()
    bags = nil
    C_Timer.After(3, function()
        bags = ReadBags()
        lastMoney = ReadMoney()
    end)
end)

local function Close()
    graceUntil = GetTime() + 1.5  -- the last bag update can arrive after the window closed
end
for _, pair in ipairs({
    { "MERCHANT_SHOW", "MERCHANT_CLOSED" }, { "MAIL_SHOW", "MAIL_CLOSED" },
    { "BANKFRAME_OPENED", "BANKFRAME_CLOSED" }, { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" },
    { "TRADE_SHOW", "TRADE_CLOSED" },
}) do
    -- A flag per window kind: these events can fire twice, and a counter would get stuck.
    local kind = pair[1]
    ns.On(pair[1], function() open[kind] = true end)
    ns.On(pair[2], function()
        open[kind] = nil
        Close()
    end)
end

---------------------------------------------------------------------------
-- Start / stop
---------------------------------------------------------------------------

function ns.FarmStart(name)
    if Active() then
        ns.Print("a farm session is already running: " .. Active().name .. ". /sc farm stop ends it.")
        return
    end
    local zone = (GetRealZoneText and GetRealZoneText()) or "Unknown"
    if ns.IsSecret(zone) or zone == "" then zone = "Unknown" end
    ns.db.farm.active = {
        name = (name and name ~= "") and name or zone,
        zone = zone, start = time(), elapsed = 0, loot = {}, money = 0,
    }
    resumedAt = GetTime()
    bags = ReadBags()
    lastMoney = ReadMoney()
    ns.Print("farm session started: " .. ns.db.farm.active.name .. ". Stop it with /sc farm stop or the button in the window.")
    ns.RefreshUI()
end

function ns.FarmStop()
    local session = Active()
    if not session then
        ns.Print("no farm session is running.")
        return
    end
    OnBags()  -- pick up anything looted in the last moment
    session.elapsed = Elapsed(session)
    ns.db.farm.active = nil
    resumedAt = nil

    local total, units, rate = ns.FarmValue(session)
    if session.elapsed < MIN_SESSION or total <= 0 then
        ns.Print("farm session discarded (under a minute, or nothing of value picked up).")
        ns.RefreshUI()
        return
    end
    session.rateThen = rate
    table.insert(ns.db.farm.sessions, session)
    ns.Print(string.format("farm session saved: %s, %d min, %d items worth %s = %s per hour.",
        session.name, math.floor(session.elapsed / 60 + 0.5), units, ns.Money(total), ns.Money(rate)))
    ns.RefreshUI()
end

function ns.FarmDelete(session)
    for i, stored in ipairs(ns.db.farm.sessions) do
        if stored == session then
            table.remove(ns.db.farm.sessions, i)
            break
        end
    end
    ns.RefreshUI()
end

-- A running session survives /reload and relogging: only time in game counts.
ns.On("PLAYER_LOGOUT", function()
    local session = ns.db and Active()
    if session then
        session.elapsed = Elapsed(session)
        resumedAt = nil
    end
end)
ns.OnReady(function()
    if Active() then
        resumedAt = GetTime()
        C_Timer.After(5, function()
            if Active() then ns.Print("farm session still running: " .. Active().name .. ".") end
        end)
    end
end)

-- Rows for the window: the running session first, then stored ones.
function ns.FarmRows()
    local rows = {}
    local function Add(session, running, order)
        local total, units, rate = ns.FarmValue(session)
        rows[#rows + 1] = {
            farm = session, running = running, status = "ok", order = order,
            sortName = session.name,
            cost = Elapsed(session),            -- time
            sale = total,                       -- worth now
            profit = rate,                      -- per hour now
            margin = session.rateThen and session.rateThen > 0 and (rate / session.rateThen - 1) or nil,
            supply = units,
            moved = session.start,              -- date
        }
    end
    if Active() then Add(Active(), true, 0) end
    for i, session in ipairs(ns.db.farm.sessions) do Add(session, false, i) end
    return rows
end

ns.commands.farm = function(arg)
    local cmd, rest = string.match(arg or "", "^(%S*)%s*(.-)$")
    cmd = string.lower(cmd or "")
    if cmd == "start" then
        ns.FarmStart(rest)
    elseif cmd == "stop" then
        ns.FarmStop()
    elseif cmd == "status" then
        local session = Active()
        if not session then
            ns.Print("no farm session is running. /sc farm start [name] begins one.")
        else
            local total, units, rate = ns.FarmValue(session)
            ns.Print(string.format("%s: %d min, %d items worth %s = %s per hour so far.",
                session.name, math.floor(Elapsed(session) / 60 + 0.5), units, ns.Money(total), ns.Money(rate)))
        end
    else
        ns.ShowFarm()
    end
end
