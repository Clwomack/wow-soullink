-- Project Income - recipes a vendor sells, and where. Data/Items.lua has a vendor price for almost no
-- recipe item, so the plan only ever saw the auction house's: 70s for a recipe the Darnassus alchemy
-- vendor sells for 30s. Each entry here names its source; a vendor price the player's own visit records
-- (ProjectIncomeDB.vendor) still wins over the one written here.
local ADDON, SW = ...
SW.Data = SW.Data or {}

-- [recipe item] = { price = copper, Alliance = "where", Horde = "where" }
SW.Data.recipeVendors = {
    -- Recipe: Great Rage Potion (Alchemy 175). Sold in Darnassus, Orgrimmar and Desolace:
    -- https://www.wowhead.com/forever/item=5643 (vendor locations). 30s at the Darnassus alchemy vendor:
    -- the player, 2026-11-28 ("saves 40 silver" against the 70s auction price).
    [5643] = { price = 3000, Alliance = "the alchemy supplies vendor in Darnassus", Horde = "a vendor in Orgrimmar" },
}

--- Where this faction buys recipe item `item` from a vendor, or nil.
function SW.RecipeVendorWhere(item)
    local e = item and SW.Data.recipeVendors[item]
    if not e then return nil end
    local faction = UnitFactionGroup and UnitFactionGroup("player") or "Alliance"
    return e[faction] or e.Alliance or e.Horde
end
