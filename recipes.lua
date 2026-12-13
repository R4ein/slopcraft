-- Slopcraft: recipe sources.
-- Two sources are merged: the bundled database (data_recipes.lua) and recipes read
-- from profession windows you open in game. The client only serves recipe details
-- while that profession's window is open, so they are cached in SavedVariables.
-- Where both know a recipe, the in-game one wins: it is what the game really does.

local _, ns = ...

local merged      -- [professionID] = { name, recipes = { recipe, ... } }
local byItem      -- [itemID] = { recipe, ... } recipes that produce the item
local reagentSet  -- [itemID] = true for anything used as a reagent
local live        -- [spellID] = true for recipes seen in a real profession window

local function Build()
    merged, byItem, reagentSet, live = {}, {}, {}, {}
    local bySpell = {}

    for profID, prof in pairs(ns.RECIPES) do
        local list = {}
        merged[profID] = { name = prof.name, recipes = list }
        bySpell[profID] = {}
        for _, recipe in ipairs(prof.recipes) do
            list[#list + 1] = recipe
            bySpell[profID][recipe.spell] = #list
        end
    end

    for harvestID, prof in pairs(ns.db.harvest) do
        local profID = harvestID
        -- The game may report a profession under a different ID than the bundled
        -- data (a per-expansion child line). Map it by ID first; the name match
        -- is a fallback and only works on an English client.
        local parent = ns.PROFESSION_PARENT and ns.PROFESSION_PARENT[profID]
        if not merged[profID] and parent and merged[parent] then
            profID = parent
        end
        if not merged[profID] then
            for bundledID, bundled in pairs(merged) do
                if bundled.name == prof.name and ns.RECIPES[bundledID] then
                    profID = bundledID
                    break
                end
            end
        end
        if not merged[profID] then
            merged[profID] = { name = prof.name, recipes = {} }
            bySpell[profID] = {}
        end
        local list = merged[profID].recipes
        for spell, recipe in pairs(prof.recipes) do
            live[spell] = true
            local index = bySpell[profID][spell]
            if index then
                -- Keep generator-only facts the game does not give us.
                recipe.cd = recipe.cd or list[index].cd
                recipe.skill = recipe.skill or list[index].skill
                list[index] = recipe
            else
                list[#list + 1] = recipe
            end
        end
    end

    for _, prof in pairs(merged) do
        for _, recipe in ipairs(prof.recipes) do
            if recipe.item then
                byItem[recipe.item] = byItem[recipe.item] or {}
                table.insert(byItem[recipe.item], recipe)
            end
            for _, reagent in ipairs(recipe.reagents) do
                reagentSet[reagent[1]] = true
            end
        end
    end
end

function ns.Professions()
    if not merged then Build() end
    return merged
end

function ns.RecipesFor(itemID)
    if not merged then Build() end
    return byItem[itemID]
end

function ns.IsReagent(itemID)
    if not merged then Build() end
    return reagentSet[itemID] == true
end

function ns.IsLive(spellID)
    if not merged then Build() end
    return live[spellID] == true
end

function ns.RecipesChanged()
    merged = nil
    ns.Invalidate()
end

---------------------------------------------------------------------------
-- Harvest from the open profession window
---------------------------------------------------------------------------

local BASIC_REAGENT = (Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic) or 1

local function ReadRecipe(T, recipeID)
    local info = T.GetRecipeInfo(recipeID)
    if type(info) ~= "table" then return nil end
    if info.isRecraft or info.isSalvageRecipe or info.isGatheringRecipe or info.isDummyRecipe then
        return nil
    end
    local schematic = T.GetRecipeSchematic(recipeID, false)
    if type(schematic) ~= "table" then return nil end

    local reagents = {}
    for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
        if slot.reagentType == BASIC_REAGENT and slot.required ~= false then
            local first = slot.reagents and slot.reagents[1]
            local itemID = first and first.itemID
            local count = slot.quantityRequired
            if itemID and count and not ns.IsSecret(itemID) and not ns.IsSecret(count) and count > 0 then
                reagents[#reagents + 1] = { itemID, count }
            end
        end
    end
    if #reagents == 0 then return nil end

    local item = schematic.outputItemID
    if ns.IsSecret(item) or item == 0 then item = nil end
    local qmin, qmax = schematic.quantityMin, schematic.quantityMax
    local qty = 1
    if type(qmin) == "number" and type(qmax) == "number" and not ns.IsSecret(qmin) and qmin > 0 then
        qty = (qmin + qmax) / 2
    end

    return {
        spell = recipeID,
        name = info.name,
        item = item,
        qty = qty,
        reagents = reagents,
    }, info.learned == true
end

local announced = {}
local harvested = {}  -- [professionID] = recipe count read this session
local force = false   -- a recipe was learned: read again even if the count is unchanged

local function Harvest()
    local T = C_TradeSkillUI
    if not (T and T.GetAllRecipeIDs and T.GetRecipeInfo and T.GetRecipeSchematic and T.GetBaseProfessionInfo) then
        return
    end
    -- Someone else's linked profession, a guild view or an NPC crafter is still
    -- valid recipe data, but "known" must only come from your own window.
    local own = true
    if (T.IsTradeSkillLinked and T.IsTradeSkillLinked())
        or (T.IsTradeSkillGuild and T.IsTradeSkillGuild())
        or (T.IsNPCCrafting and T.IsNPCCrafting()) then
        own = false
    end

    local ok, base = pcall(T.GetBaseProfessionInfo)
    if not ok or type(base) ~= "table" then return end
    local profID, profName = base.professionID, base.professionName
    if type(profID) ~= "number" or profID == 0 or not profName then return end

    local ok2, ids = pcall(T.GetAllRecipeIDs)
    if not ok2 or type(ids) ~= "table" or #ids == 0 then return end

    -- The list can contain other professions' recipes on this client. Filter by
    -- skill line when the game can tell us; if that rejects everything, keep all.
    if T.IsRecipeInSkillLine then
        local filtered = {}
        for _, id in ipairs(ids) do
            local okIn, isIn = pcall(T.IsRecipeInSkillLine, id, profID)
            if okIn and isIn then filtered[#filtered + 1] = id end
        end
        if #filtered > 0 then ids = filtered end
    end

    -- The list-update event fires on every craft and bag change. Reading every
    -- schematic each time stutters, so a profession is read once per session
    -- unless its recipe list grew or a recipe was learned.
    if harvested[profID] == #ids and not force then return end
    force = false

    local store = ns.db.harvest[profID]
    if not store then
        store = { name = profName, recipes = {} }
        ns.db.harvest[profID] = store
    end
    store.name = profName

    local count = 0
    for _, id in ipairs(ids) do
        local okRead, recipe, learned = pcall(ReadRecipe, T, id)
        if okRead and recipe then
            store.recipes[id] = recipe
            count = count + 1
            if own and learned then ns.db.known[id] = true end
        end
    end

    if count > 0 then
        harvested[profID] = #ids  -- only once something was actually read
        ns.RecipesChanged()
        if announced[profID] ~= count then
            announced[profID] = count
            ns.Print("cached " .. count .. " " .. profName .. " recipes.")
        end
    end
end

local pending = false
local function QueueHarvest()
    if pending then return end
    pending = true
    C_Timer.After(0.5, function()
        pending = false
        if ns.db then Harvest() end
    end)
end

ns.On("TRADE_SKILL_SHOW", QueueHarvest)
ns.On("TRADE_SKILL_LIST_UPDATE", QueueHarvest)
ns.On("TRADE_SKILL_DATA_SOURCE_CHANGED", QueueHarvest)
ns.On("NEW_RECIPE_LEARNED", function()
    force = true
    QueueHarvest()
end)

---------------------------------------------------------------------------
-- Vendor prices, learned at merchants
---------------------------------------------------------------------------

ns.On("MERCHANT_SHOW", function()
    if not (ns.db and GetMerchantNumItems and GetMerchantItemID) then return end
    local changed = false
    for index = 1, GetMerchantNumItems() do
        local itemID = GetMerchantItemID(index)
        if itemID and ns.IsReagent(itemID) then
            local price, stack, available, extended
            if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
                local info = C_MerchantFrame.GetItemInfo(index)
                if type(info) == "table" then
                    price, stack, available, extended =
                        info.price, info.stackCount, info.numAvailable, info.hasExtendedCost
                end
            elseif GetMerchantItemInfo then
                local _
                _, _, price, stack, available, _, _, extended = GetMerchantItemInfo(index)
            end
            -- Only unlimited stock paid in plain money counts as a vendor reagent.
            if type(price) == "number" and not ns.IsSecret(price) and price > 0
                and available == -1 and not extended then
                local unit = price / math.max(stack or 1, 1)
                if ns.db.vendor[itemID] ~= unit then
                    ns.db.vendor[itemID] = unit
                    changed = true
                end
            end
        end
    end
    if changed then ns.Invalidate() end
end)

ns.commands.recipes = function()
    local total = 0
    for _, prof in pairs(ns.Professions()) do
        ns.Print(prof.name .. ": " .. #prof.recipes .. " recipes")
        total = total + #prof.recipes
    end
    if total == 0 then
        ns.Print("no recipes yet. Open a profession window to cache its recipes.")
    end
end
