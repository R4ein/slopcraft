-- Slopcraft: what the Auction House did between scans.
-- Raw snapshots are not kept (thousands of items each). Instead every new scan is
-- compared with the previous one and folded into two running numbers per item:
--   avg   - usual price, an exponential moving average over scans
--   moved - units that disappeared between scans, which is roughly units sold
-- "Roughly": expired and cancelled auctions also disappear (overcounts), and new
-- listings hide sales that happened in the same interval (undercounts).

local _, ns = ...

local MAX_GAP = 36 * 3600     -- longer than this between scans: mostly expirations, not counted
local MIN_AVG_GAP = 30 * 60   -- scans closer than this do not move the average again
local AVG_WEIGHT = 0.3        -- weight of the newest price in the average
local MIN_OBSERVED = 2 * 3600 -- watch time needed before a per-day figure is shown

local function Stats(bucket, create)
    local stats = ns.db.stats[bucket]
    if not stats and create then
        stats = { observed = 0, scans = 0, avg = {}, moved = {} }
        ns.db.stats[bucket] = stats
    end
    return stats
end

-- Called by the scan right before the new snapshot replaces the old one.
function ns.RecordSnapshot(bucket, old, new)
    local stats = Stats(bucket, true)
    stats.scans = stats.scans + 1

    if not stats.lastAvg or new.time - stats.lastAvg >= MIN_AVG_GAP then
        local avg = stats.avg
        for id, price in pairs(new.prices) do
            local previous = avg[id]
            avg[id] = previous and math.floor(previous * (1 - AVG_WEIGHT) + price * AVG_WEIGHT + 0.5) or price
        end
        stats.lastAvg = new.time
    end

    if old and not old.partial and not new.partial then
        local gap = new.time - old.time
        if gap > 0 and gap <= MAX_GAP then
            local moved = stats.moved
            for id, quantity in pairs(old.qty) do
                local drop = quantity - (new.qty[id] or 0)
                if drop > 0 then moved[id] = (moved[id] or 0) + drop end
            end
            stats.observed = stats.observed + gap
        end
    end
end

-- Units per day that left the Auction House, or nil until enough has been watched.
function ns.MovedPerDay(itemID)
    local stats = Stats(ns.Bucket())
    if not stats or stats.observed < MIN_OBSERVED then return nil end
    return (stats.moved[itemID] or 0) / (stats.observed / 86400)
end

function ns.AvgPrice(itemID)
    local stats = Stats(ns.Bucket())
    return stats and stats.avg[itemID]
end

-- "5 scans over 31 h", for tooltips and the header.
function ns.HistorySummary()
    local stats = Stats(ns.Bucket())
    if not stats or stats.scans == 0 then return "no scan history yet" end
    return string.format("%d scans, %.0f h watched", stats.scans, stats.observed / 3600)
end

ns.commands.history = function(arg)
    if arg == "reset" then
        ns.db.stats[ns.Bucket()] = nil
        ns.Invalidate()
        ns.Print("scan history for " .. ns.Bucket() .. " cleared.")
        return
    end
    ns.Print("history for " .. ns.Bucket() .. ": " .. ns.HistorySummary()
        .. ". Sold-per-day figures appear after two scans at least 2 hours apart in total. /sc history reset clears it.")
end
