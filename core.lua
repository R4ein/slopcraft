-- Slopcraft: core. Namespace, saved data, events, slash commands, small helpers.
-- Read-only by design: nothing in this addon buys, bids, posts or cancels auctions.

local ADDON, ns = ...

ns.VERSION = "0.2.1"

local issecret = issecretvalue

-- The Forever client can hand addons "secret" values that look like numbers but
-- cannot be compared or used in arithmetic. Every value read from the game that
-- is used in maths goes through this first.
function ns.IsSecret(v)
    return issecret ~= nil and issecret(v) == true
end

function ns.Print(msg)
    print("|cff33ff99Slopcraft|r: " .. tostring(msg))
end

-- Shown at the bottom of the window. \194\169 is the copyright sign in UTF-8.
ns.CREDITS = "\194\169 raein@systhors.com [Slopfury Industries, EU PvP], and |cffffffffClaude Fable 5.2|r"

-- The game's own coin icons, sized to the text they sit in (height 0 = font height).
local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

-- 123456 -> 12 gold 34 silver, 1234 -> 12 silver 34 copper, 12 -> 12 copper, each
-- number followed by its coin icon. Copper is dropped once gold shows.
function ns.Money(copper)
    if not copper then return "-" end
    local neg = copper < 0
    local c = math.floor(math.abs(copper) + 0.5)
    local g, s, k = math.floor(c / 10000), math.floor(c % 10000 / 100), c % 100
    local out
    if g > 0 then
        out = string.format("%d%s %02d%s", g, GOLD, s, SILVER)
    elseif s > 0 then
        out = string.format("%d%s %02d%s", s, SILVER, k, COPPER)
    else
        out = string.format("%d%s", k, COPPER)
    end
    return neg and ("-" .. out) or out
end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------

local requested = {}  -- item data is asked for at most once per session

-- `quiet` returns the placeholder without asking the server for the item.
function ns.ItemName(id, quiet)
    local name
    if C_Item and C_Item.GetItemNameByID then
        name = C_Item.GetItemNameByID(id)
    elseif GetItemInfo then
        name = GetItemInfo(id)
    end
    if name then return name end
    -- Not cached yet: ask for it. GET_ITEM_INFO_RECEIVED redraws the window.
    if not quiet and not requested[id] and C_Item and C_Item.RequestLoadItemDataByID then
        requested[id] = true
        pcall(C_Item.RequestLoadItemDataByID, id)
    end
    return "item:" .. id
end

function ns.ItemLink(id)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getInfo then return nil end
    local _, link = getInfo(id)
    return link
end

function ns.ItemIcon(id)
    if C_Item and C_Item.GetItemIconByID then
        return C_Item.GetItemIconByID(id)
    end
    return nil
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
local handlers = {}

-- Events that do not exist on this client are ignored instead of raising an error.
function ns.On(event, fn)
    if not handlers[event] then
        handlers[event] = {}
        pcall(frame.RegisterEvent, frame, event)
    end
    table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for i = 1, #list do
        list[i](...)
    end
end)

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------

local DEFAULTS = {
    cut = 0.05,        -- auction house cut on a sale (the API does not expose it)
    minSupply = 0,     -- hide results with fewer units listed than this
    subcraft = true,   -- cost a reagent as "crafted" when that is cheaper than buying it
    snapshots = {},    -- [bucket] = { time, count, prices = {[itemID]=copper}, qty = {[itemID]=n} }
    stats = {},        -- [bucket] = { observed, scans, avg = {[itemID]=copper}, moved = {[itemID]=units} }
    farm = { sessions = {} },  -- farm sessions; farm.active is the running one
    vendor = {},       -- [itemID] = copper per unit, learned at merchants
    harvest = {},      -- [professionID] = { name, recipes = { [spellID] = recipe } }
    known = {},        -- [spellID] = true for recipes one of your characters knows
    filters = { hideIncomplete = true, onlyKnown = false, hideCooldown = false },
    ui = {},
    minimap = {},      -- minimap button: angle in degrees, hide
}

local ready = {}
function ns.OnReady(fn) table.insert(ready, fn) end

ns.On("ADDON_LOADED", function(name)
    if name ~= ADDON then return end
    if type(SlopcraftDB) ~= "table" then SlopcraftDB = {} end
    local db = SlopcraftDB
    for key, value in pairs(DEFAULTS) do
        if db[key] == nil then
            if type(value) == "table" then
                local copy = {}
                for k, v in pairs(value) do copy[k] = v end
                db[key] = copy
            else
                db[key] = value
            end
        end
    end
    for k, v in pairs(DEFAULTS.filters) do
        if db.filters[k] == nil then db.filters[k] = v end
    end
    ns.db = db
    for i = 1, #ready do ready[i]() end
end)

-- Prices are kept per faction (and Hardcore), because those do not share an
-- Auction House. The client gives no reliable realm name, and PvE and PvP
-- rulesets cannot be told apart from here: rescan after switching between them.
function ns.Bucket()
    local faction = UnitFactionGroup("player") or "Neutral"
    local hardcore = false
    if C_GameRules and C_GameRules.IsHardcoreActive then
        local ok, value = pcall(C_GameRules.IsHardcoreActive)
        hardcore = ok and value == true
    end
    return faction .. (hardcore and "-Hardcore" or "")
end

---------------------------------------------------------------------------
-- Probe: a debug dump of what this client exposes, saved for inspection.
---------------------------------------------------------------------------

local function Describe(value, depth)
    if ns.IsSecret(value) then return "<secret>" end
    local t = type(value)
    if t ~= "table" then
        if t == "function" or t == "userdata" then return "<" .. t .. ">" end
        return value
    end
    if depth <= 0 then return "<table>" end
    local out, n = {}, 0
    for k, v in pairs(value) do
        n = n + 1
        if n > 40 then out["..."] = "truncated" break end
        out[tostring(k)] = Describe(v, depth - 1)
    end
    return out
end
ns.Describe = Describe

local PROBE_FUNCS = {
    "C_AuctionHouse.SendBrowseQuery", "C_AuctionHouse.GetBrowseResults",
    "C_AuctionHouse.RequestMoreBrowseResults", "C_AuctionHouse.HasFullBrowseResults",
    "C_AuctionHouse.IsThrottledMessageSystemReady", "C_AuctionHouse.ReplicateItems",
    "C_AuctionHouse.GetNumReplicateItems", "C_AuctionHouse.GetReplicateItemInfo",
    "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeInfo",
    "C_TradeSkillUI.GetRecipeSchematic", "C_TradeSkillUI.GetBaseProfessionInfo",
    "C_TradeSkillUI.IsRecipeInSkillLine", "C_TradeSkillUI.IsTradeSkillLinked",
    "C_Item.GetItemNameByID", "C_Item.GetItemInfo", "C_Item.GetItemIconByID",
    "C_MerchantFrame.GetItemInfo", "GetMerchantItemInfo", "GetMerchantItemID",
    "C_GameRules.IsHardcoreActive", "GetNormalizedRealmName", "issecretvalue",
}

local function Lookup(path)
    local value = _G
    for part in string.gmatch(path, "[^.]+") do
        if type(value) ~= "table" then return nil end
        value = value[part]
    end
    return value
end

local function Probe()
    local probe = { time = time(), funcs = {}, build = { GetBuildInfo() } }
    local missing = {}
    for _, path in ipairs(PROBE_FUNCS) do
        local exists = Lookup(path) ~= nil
        probe.funcs[path] = exists
        if not exists then missing[#missing + 1] = path end
    end
    probe.bucket = ns.Bucket()
    probe.auctionFrame = AuctionHouseFrame ~= nil
    if GetNormalizedRealmName then probe.realm = Describe(GetNormalizedRealmName(), 1) end

    local T = C_TradeSkillUI
    if T and T.GetBaseProfessionInfo then
        local ok, base = pcall(T.GetBaseProfessionInfo)
        if ok then probe.profession = Describe(base, 2) end
        if T.GetAllRecipeIDs then
            local ok2, ids = pcall(T.GetAllRecipeIDs)
            if ok2 and type(ids) == "table" and ids[1] then
                probe.recipeCount = #ids
                local ok3, info = pcall(T.GetRecipeInfo, ids[1])
                if ok3 then probe.recipeInfo = Describe(info, 2) end
                local ok4, schematic = pcall(T.GetRecipeSchematic, ids[1], false)
                if ok4 then probe.schematic = Describe(schematic, 5) end
            end
        end
    end
    if ns.lastBrowseSample then probe.browseSample = ns.lastBrowseSample end
    if ns.lastReplicateSample then probe.replicateSample = ns.lastReplicateSample end

    ns.db.probe = probe
    ns.Print("probe saved. Missing API: " .. (#missing > 0 and table.concat(missing, ", ") or "none")
        .. ". Bucket: " .. probe.bucket .. ". /reload to write it to SavedVariables.")
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------

ns.commands = {}

ns.commands.probe = Probe

ns.commands.cut = function(arg)
    local n = tonumber(arg)
    if not n or n < 0 or n > 50 then
        ns.Print(string.format("auction house cut is %g%%. Usage: /sc cut <0-50>", ns.db.cut * 100))
        return
    end
    ns.db.cut = n / 100
    ns.Invalidate()
    ns.Print(string.format("auction house cut set to %g%%.", n))
end

ns.commands.minsupply = function(arg)
    local n = tonumber(arg)
    if not n or n < 0 then
        ns.Print("minimum supply is " .. ns.db.minSupply .. ". Usage: /sc minsupply <units>")
        return
    end
    ns.db.minSupply = math.floor(n)
    ns.RefreshUI()
    ns.Print("results with fewer than " .. ns.db.minSupply .. " units listed are hidden.")
end

ns.commands.subcraft = function(arg)
    if arg == "on" or arg == "off" then
        ns.db.subcraft = arg == "on"
        ns.Invalidate()
    end
    ns.Print("costing reagents as crafted is " .. (ns.db.subcraft and "on" or "off") .. ". Usage: /sc subcraft on|off")
end

ns.commands.help = function()
    ns.Print("commands:")
    print("  /sc - open or close the results window")
    print("  /sc scan - scan the Auction House (window must be open); /sc scan full uses the 15-minute full dump")
    print("  /sc top [profession] - print the ten most profitable recipes")
    print("  /sc farm - open the farm sessions list; /sc farm start [name], /sc farm stop, /sc farm status")
    print("  /sc tooltip on|off - show the last scanned Auction House price on item tooltips")
    print("  /sc history -how much scan history there is; /sc history reset clears it")
    print("  /sc cut <percent> - auction house cut used in the maths (default 5)")
    print("  /sc minsupply <units> - hide items with fewer units listed")
    print("  /sc subcraft on|off - allow costing a reagent as crafted by a recipe from your profession windows")
    print("  /sc chef auto|off|<percent> - Master Chef talent: chance of a double cooking yield")
    print("  /sc debug on|off|clear|<lines> - log what each Auction House scan did, to track down stuck scans")
    print("  /sc blocked - list actions the game blocked, with the addon and function it blamed")
    print("  /sc hooks on|off - Auction House search watch, for testing clashes with other addons (needs /reload)")
    print("  /sc settings - open the settings window (also: right-click the minimap button)")
    print("  /sc source own|auctionator - where prices come from")
    print("  /sc minimap on|off - show or hide the minimap button")
    print("  /sc recipes - how many recipes are loaded per profession")
    print("  /sc probe - save a debug dump of the client API")
end

SLASH_SLOPCRAFT1 = "/slopcraft"
SLASH_SLOPCRAFT2 = "/sc"
SlashCmdList["SLOPCRAFT"] = function(msg)
    if not ns.db then return end
    local cmd, rest = string.match(msg or "", "^%s*(%S*)%s*(.-)%s*$")
    cmd = string.lower(cmd or "")
    if cmd == "" then
        ns.ToggleUI()
        return
    end
    local fn = ns.commands[cmd]
    if fn then
        fn(rest)
    else
        ns.commands.help()
    end
end
