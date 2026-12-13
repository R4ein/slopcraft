-- Slopcraft: reagents sold by vendors in unlimited supply, copper per unit.
-- These are best-known Classic prices and may be off on Forever. They only seed
-- the maths: whenever you open a merchant that sells one of these, the real
-- price is recorded in SlopcraftDB.vendor and used instead.

local _, ns = ...

ns.VENDOR = {
    -- Vials
    [3371]  = 4,      -- Empty Vial
    [3372]  = 40,     -- Leaded Vial
    [8925]  = 500,    -- Crystal Vial
    -- Thread
    [2320]  = 10,     -- Coarse Thread
    [2321]  = 100,    -- Fine Thread
    [4291]  = 500,    -- Silken Thread
    [8343]  = 2000,   -- Heavy Silken Thread
    [14341] = 5000,   -- Rune Thread
    -- Dyes and bleach
    [2604]  = 50,     -- Red Dye
    [2605]  = 100,    -- Green Dye
    [6260]  = 50,     -- Blue Dye
    [4341]  = 500,    -- Yellow Dye
    [6261]  = 1000,   -- Orange Dye
    [4340]  = 350,    -- Gray Dye
    [2325]  = 1000,   -- Black Dye
    [4342]  = 2500,   -- Purple Dye
    [10290] = 2500,   -- Pink Dye
    [2324]  = 25,     -- Bleach
    -- Smithing and engineering
    [2880]  = 100,    -- Weak Flux
    [3466]  = 2000,   -- Strong Flux
    [3857]  = 500,    -- Coal
    [4399]  = 200,    -- Wooden Stock
    [4400]  = 2000,   -- Heavy Stock
    -- Leatherworking
    [4289]  = 50,     -- Salt
    -- Cooking
    [2678]  = 10,     -- Mild Spices
    [2692]  = 40,     -- Hot Spices
    [3713]  = 160,    -- Soothing Spices
    [159]   = 25,     -- Refreshing Spring Water
    [1179]  = 125,    -- Ice Cold Milk
    -- Enchanting
    [6217]  = 124,    -- Copper Rod
    [4470]  = 38,     -- Simple Wood
    [11291] = 4500,   -- Star Wood
}

-- Prices generated from the client item table replace the hand-written ones.
for itemID, price in pairs(ns.VENDOR_BUY or {}) do
    if ns.VENDOR[itemID] then ns.VENDOR[itemID] = price end
end
