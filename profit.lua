-- Slopcraft: profit maths.
-- cost    = sum of reagents, each bought the cheapest way (vendor, AH, or crafted)
-- revenue = lowest AH price of the product x quantity made x (1 - AH cut)
-- profit  = revenue - cost. Deposits are not modelled.

local _, ns = ...

local MAX_DEPTH = 3   -- how deep "craft the reagent yourself" is followed

local rows   -- cached result list, nil when stale
local memo   -- [itemID] = { cost, source } or false, valid for one calculation pass

-- The prices in use: Auctionator's database when that source is chosen and
-- loaded (see settings.lua), otherwise the last scan of this faction's house.
function ns.Snapshot()
    if ns.UsingAuctionator and ns.UsingAuctionator() then return ns.AuctionatorSnapshot() end
    return ns.db.snapshots[ns.Bucket()]
end

function ns.VendorPrice(itemID)
    return ns.db.vendor[itemID] or ns.VENDOR[itemID]
end

-- What a vendor pays for one unit: bundled client data first, then the game's
-- item info (only there once the item has been loaded).
function ns.VendorSell(itemID)
    local sell = ns.VENDOR_SELL and ns.VENDOR_SELL[itemID]
    if sell then return sell end
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getInfo then
        sell = select(11, getInfo(itemID))
        if sell and not ns.IsSecret(sell) and sell > 0 then return sell end
    end
    return nil
end

---------------------------------------------------------------------------
-- Master Chef: a legacy talent, 10% chance per point (5 points) to make a
-- cooking recipe's product twice. On average that is 1 + chance times the yield.
---------------------------------------------------------------------------

local COOKING = 185
-- Where the talent sits in the client's talent tables (build 1.60.1.71346).
local CHEF_SYSTEM, CHEF_TREE, CHEF_NODE = 45, 1187, 110289
local CHEF_PER_POINT = 0.10

-- Points spent in Master Chef, or nil when the game gives no answer.
local function ChefRank()
    local T = C_Traits
    if not T or not T.GetNodeInfo then return nil end
    local config
    if T.GetConfigIDBySystemID then
        local ok, id = pcall(T.GetConfigIDBySystemID, CHEF_SYSTEM)
        if ok and type(id) == "number" and id > 0 then config = id end
    end
    if not config and T.GetConfigIDByTreeID then
        local ok, id = pcall(T.GetConfigIDByTreeID, CHEF_TREE)
        if ok and type(id) == "number" and id > 0 then config = id end
    end
    if not config then return nil end
    local ok, node = pcall(T.GetNodeInfo, config, CHEF_NODE)
    if not ok or type(node) ~= "table" or not node.ID or node.ID == 0 then return nil end
    local rank = node.activeRank or node.currentRank or node.ranksPurchased
    if type(rank) ~= "number" or ns.IsSecret(rank) then return nil end
    return rank
end

-- Chance of a double yield (0..1) and a short text saying where it came from.
-- ns.db.chef: nil = work it out from the talent, false = off, number = fixed chance.
function ns.ChefChance()
    local setting = ns.db.chef
    if setting == false then return 0, "off" end
    if type(setting) == "number" then return setting, "set by hand" end
    local rank = ChefRank()
    if rank then return rank * CHEF_PER_POINT, rank .. (rank == 1 and " point" or " points") end
    -- No answer from the game: assume no talent rather than inflate cooking profits.
    return 0, "points unknown, set it by hand"
end

local chefMult = 1    -- 1 + chance, for the calculation pass in progress
local cooking = {}    -- [recipe] = true for cooking recipes

local function Yield(recipe)
    local qty = recipe.qty or 1
    if cooking[recipe] then return qty * chefMult end
    return qty
end

local UnitCost

-- Returns total cost and a per-reagent breakdown, or nil plus the reagent with no price.
local function RecipeCost(recipe, depth, visiting)
    local total, detail = 0, {}
    for i, reagent in ipairs(recipe.reagents) do
        local unit, source = UnitCost(reagent[1], depth, visiting)
        if not unit then return nil, nil, reagent[1] end
        total = total + unit * reagent[2]
        detail[i] = { id = reagent[1], count = reagent[2], unit = unit, source = source }
    end
    return total, detail
end

-- Cheapest way to get one unit of an item. `visiting` stops recipe loops
-- (A is made from B, B is made from A).
UnitCost = function(itemID, depth, visiting)
    local cached = memo[itemID]
    if cached ~= nil then
        if cached == false then return nil end
        return cached[1], cached[2]
    end

    local best, source
    local vendor = ns.VendorPrice(itemID)
    if vendor then best, source = vendor, "vendor" end

    local snapshot = ns.Snapshot()
    local auction = snapshot and snapshot.prices[itemID]
    if auction and (not best or auction < best) then best, source = auction, "AH" end

    if depth < MAX_DEPTH and not visiting[itemID] then
        local makers = ns.RecipesFor(itemID)
        if makers then
            visiting[itemID] = true
            for _, recipe in ipairs(makers) do
                -- Only recipes the game itself listed in one of your profession
                -- windows count: the bundled data also holds recipes nobody can learn.
                if not recipe.cd and ns.db.subcraft and ns.IsLive(recipe.spell) then
                    local cost = RecipeCost(recipe, depth + 1, visiting)
                    if cost then
                        cost = cost / Yield(recipe)
                        if not best or cost < best then best, source = cost, "crafted" end
                    end
                end
            end
            visiting[itemID] = nil
        end
    end

    -- Only results computed from the top are complete enough to reuse.
    if depth == 0 then
        memo[itemID] = best and { best, source } or false
    end
    return best, source
end

function ns.Rows()
    if rows then return rows end
    rows, memo = {}, {}
    local snapshot = ns.Snapshot()
    local cut = ns.db.cut

    chefMult = 1 + ns.ChefChance()
    wipe(cooking)
    local cooks = ns.Professions()[COOKING]
    if cooks then
        for _, recipe in ipairs(cooks.recipes) do cooking[recipe] = true end
    end

    for profID, prof in pairs(ns.Professions()) do
        for _, recipe in ipairs(prof.recipes) do
            local row = {
                recipe = recipe, profID = profID, prof = prof.name,
                item = recipe.item, qty = Yield(recipe), supply = 0,
                chef = cooking[recipe] and chefMult > 1 and (chefMult - 1) or nil,
            }
            if not recipe.item then
                row.status = "notsellable"
            else
                local cost, detail, missing = RecipeCost(recipe, 0, {})
                row.cost, row.detail, row.missing = cost, detail, missing
                row.sale = snapshot and snapshot.prices[recipe.item]
                row.supply = snapshot and snapshot.qty[recipe.item] or 0
                row.moved = ns.MovedPerDay(recipe.item)  -- nil until there is scan history
                row.vendor = ns.VendorSell(recipe.item)
                if not row.sale then
                    row.status = "nosale"
                elseif not cost then
                    row.status = "noreagent"
                else
                    row.status = "ok"
                    row.revenue = row.sale * row.qty * (1 - cut)
                    row.profit = row.revenue - cost
                    row.margin = cost > 0 and (row.profit / cost) or 0
                end
            end
            rows[#rows + 1] = row
        end
    end
    memo = nil
    return rows
end

function ns.RowName(row, quiet)
    if row.item then return ns.ItemName(row.item, quiet) end
    return row.recipe.name or ("spell:" .. row.recipe.spell)
end

-- Anything the numbers depend on changed: recompute on next use and redraw.
function ns.Invalidate()
    rows = nil
    if ns.RefreshUI then ns.RefreshUI() end
    if ns.RefreshSettings then ns.RefreshSettings() end
end

ns.commands.top = function(arg)
    local snapshot = ns.Snapshot()
    if not snapshot then
        ns.Print("no Auction House snapshot for " .. ns.Bucket() .. " yet. Scan first.")
        return
    end
    local wanted = string.lower(arg or "")
    local list = {}
    for _, row in ipairs(ns.Rows()) do
        if row.status == "ok" and row.supply >= ns.db.minSupply
            and (wanted == "" or string.find(string.lower(row.prof), wanted, 1, true)) then
            list[#list + 1] = row
        end
    end
    if #list == 0 then
        ns.Print("nothing to rank" .. (wanted ~= "" and (" for '" .. wanted .. "'") or "")
            .. ". Recipes loaded: see /sc recipes.")
        return
    end
    table.sort(list, function(a, b) return a.profit > b.profit end)
    ns.Print("most profitable" .. (wanted ~= "" and (" (" .. wanted .. ")") or "") .. ":")
    for i = 1, math.min(10, #list) do
        local row = list[i]
        print(string.format("  %d. %s [%s]  profit %s  (cost %s, sells %s x%g, %d listed)",
            i, ns.ItemLink(row.item) or ns.RowName(row), row.prof,
            ns.Money(row.profit), ns.Money(row.cost), ns.Money(row.sale), row.qty, row.supply))
    end
end

ns.commands.chef = function(arg)
    arg = string.lower(arg or "")
    local percent = tonumber(arg)
    if arg == "auto" then
        ns.db.chef = nil
    elseif arg == "off" then
        ns.db.chef = false
    elseif percent and percent >= 0 and percent <= 100 then
        ns.db.chef = percent / 100
    end
    ns.Invalidate()
    local chance, why = ns.ChefChance()
    ns.Print(string.format("Master Chef: %g%% chance of a double cooking yield (%s). Usage: /sc chef auto|off|<percent>",
        chance * 100, why))
end

-- Talent points changed: cooking yields change with them.
local function ChefChanged() C_Timer.After(0.5, ns.Invalidate) end
ns.On("TRAIT_CONFIG_UPDATED", ChefChanged)
ns.On("TRAIT_NODE_CHANGED", ChefChanged)
ns.On("TRAIT_TREE_CURRENCY_INFO_UPDATED", ChefChanged)
