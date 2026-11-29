-- Project Income - core: namespace, saved variables, events and slash commands.
-- Everything cross-file hangs off the SW table (the addon's second vararg).
local ADDON, SW = ...
_G.ProjectIncome = SW

local LIB = LibStub("ProjectIncomeLib-1.0")
SW.LIB = LIB

SW.VERSION = C_AddOns.GetAddOnMetadata(ADDON, "Version") or "0.0.0"

SW.CREAM = "ffebdec2"
SW.GOLD = "ffe6b34d"
SW.GRAY = "ff8a8a8a"

-- Crafting professions Project Income plans, by skill line ID (the IDs the data and the client share).
SW.PROFESSIONS = {
    [171] = { name = "Alchemy", icon = "Interface\\Icons\\Trade_Alchemy" },
    [164] = { name = "Blacksmithing", icon = "Interface\\Icons\\Trade_BlackSmithing" },
    [185] = { name = "Cooking", icon = "Interface\\Icons\\INV_Misc_Food_15" },
    [333] = { name = "Enchanting", icon = "Interface\\Icons\\Trade_Engraving" },
    [202] = { name = "Engineering", icon = "Interface\\Icons\\Trade_Engineering",
              specs = { "Gnomish", "Goblin" } },
    [129] = { name = "First Aid", icon = "Interface\\Icons\\INV_Misc_Bandage_08" },
    [165] = { name = "Leatherworking", icon = "Interface\\Icons\\Trade_LeatherWorking",
              specs = { "Dragonscale", "Elemental", "Tribal" } },
    [197] = { name = "Tailoring", icon = "Interface\\Icons\\Trade_Tailoring" },
}
-- Every profession line, so ranks of gathering professions don't get mistaken for crafting ones.
-- The workstations Forever added, from the client's own spellfocusobject table (build
-- 1.60.1.70170). A recipe that needs one can only be made standing at it, and they stand in fixed
-- places in the world - what a campfire puts down is an ordinary anvil, not one of these. Three
-- professions' routes end where they do because of them, and the card used to blame something else.
SW.STATIONS = {
    [2248] = "Fermenter",        [2249] = "Tanning Rack",   [2250] = "Spinning Wheel",
    [2251] = "Arcane Fragmenter",[2252] = "Engraving Kit",  [2253] = "Centrifuge",
    [2254] = "Exotic Materials Guide", [2255] = "Sewing Kit", [2256] = "Arcane Salvager",
    [2257] = "Iron Oven",        [2258] = "Seed Hybridizer",[2259] = "Molten Foundry",
    [2260] = "Bait Workshop",    [2261] = "Master Forge",   [2262] = "Lapidary",
    [2263] = "Alchemy Laboratory", [2264] = "Sewing Machine", [2265] = "Loom",
    [2266] = "Arcane Forge",     [2267] = "Anarchist's Workbench",
}

-- How each of those is MADE: { spell, item }. The player builds the station and carries it - none of
-- this is somewhere you travel to, which is what we assumed when we dropped every recipe that needs
-- one. Three are made at 140 and reach a levelling player; the other six need 300 in the same
-- profession the route is trying to carry to 300, so the rank excludes them without a flag.
SW.STATION_CRAFT = {
    [2248] = { 1263005, 279970 },  -- Fermenter, made at 140
    [2249] = { 1263031, 279941 },  -- Tanning Rack, made at 140
    [2250] = { 1263032, 279943 },  -- Spinning Wheel, made at 140
    [2256] = { 1263056, 279985 },  -- Arcane Salvager, made at 140
    [2257] = { 1263067, 279982 },  -- Iron Oven, made at 300
    [2261] = { 1263073, 279955 },  -- Master Forge, made at 300
    [2263] = { 1263078, 279990 },  -- Alchemy Laboratory, made at 300
    [2264] = { 1263079, 279945 },  -- Sewing Machine, made at 300
    [2265] = { 1263080, 279959 },  -- Loom, made at 300
    [2266] = { 1263082, 279987 },  -- Arcane Forge, made at 300
    [2267] = { 1263083, 279989 },  -- Anarchist's Workbench, made at 300
}

-- Placing a station may well consume the item, and nothing in the API reports a placed object. So
-- the first time one is seen in the bags it is remembered, and the route stops asking for it.
function SW.StationBuilt(station)
    local built = SW.CharDB().stationsBuilt
    return (built and built[station]) == true
end

function SW.MarkStationBuilt(station)
    local db = SW.CharDB()
    if not db then return end
    db.stationsBuilt = db.stationsBuilt or {}
    db.stationsBuilt[station] = true
end

SW.ALL_LINES = { [164] = true, [165] = true, [171] = true, [182] = true, [185] = true, [186] = true,
                 [197] = true, [202] = true, [333] = true, [356] = true, [393] = true, [129] = true }

-- The four vanilla trainer tiers: the rank cap each one lifts to and the skill needed to learn it.
-- WoW: Forever adds a FIFTH rank above Artisan - every profession has a child skill line at
-- ParentTierIndex 4 with four rank spells of its own - and its cap is not in the client data. Nothing
-- here may pretend to know it.
SW.TIERS = {
    { cap = 75, name = "Apprentice", need = 1 },
    { cap = 150, name = "Journeyman", need = 50 },
    { cap = 225, name = "Expert", need = 125 },
    { cap = 300, name = "Artisan", need = 200 },
}

-- 300 is the end of a profession, and this is not an assumption carried over from Classic - it is what
-- this build's own data says. Of the recipes we ship, the highest skill any of them needs to be LEARNED
-- is 300, and not one needs more. 520 of them have a grey rank above 300, which is the ordinary Classic
-- shape of a top recipe: it stays yellow all the way to the cap instead of going grey before it. Grey is
-- not reach. Forever's data also carries a fifth skill line per profession (a child line at
-- ParentTierIndex 4 with four rank spells), but those lines have no abilities at all, so it is the retail
-- data model coming along with the code, not content. SkillTiers, which would state a tier's maximum
-- rank outright, is in none of the four builds we have.
SW.MAX_RANK = 300

-- How far the recipes themselves reach: the highest rank at which any of them can still give a point.
-- Not a planning target - a grey rank above 300 only means a top recipe stays yellow all the way to the
-- cap - but it is a real ceiling, because no plan can go past its last recipe whatever the game allows.
local reach = {}
function SW.DataReach(prof)
    local known = reach[prof]
    if known then return known end
    local top, data = 0, SW.Data and SW.Data.professions and SW.Data.professions[prof]
    for _, r in ipairs(data and data[2] or {}) do
        if (r[6] or 0) > top then top = r[6] end        -- r[6] is the grey rank
    end
    reach[prof] = top > 0 and top or SW.MAX_RANK
    return reach[prof]
end

-- How far to plan: 300, unless a real character has stood higher, and never past the last recipe.
-- The floor is 300 because the data says so; the override is SW.CapSeen because if Forever ever turns
-- the fifth rank on, a maxRank above 300 is the first place it will show, and we would rather follow the
-- game than our own table. A canary, not a source.
function SW.Ceiling(prof)
    local seen = SW.CapSeen(prof) or 0
    return math.min(SW.DataReach(prof), seen > SW.MAX_RANK and seen or SW.MAX_RANK)
end

-- [local mod: target skill] The skill the route is planned and costed to, per character and
-- profession, like CraftPath's target. Unset (or reached) means the whole profession.
function SW.Target(prof)
    local ceiling = SW.Ceiling(prof)
    if not prof then return ceiling end
    local cp = SW.CharProf(prof)
    local t = cp.target
    if not t then return ceiling end
    if t >= ceiling then cp.target = nil return ceiling end
    local rank = SW.PlanRank(prof)
    if cp.has and rank >= t then
        cp.target = nil
        SW.msg("target |cffffd100%d|r reached in %s - planning to %d again.", t, SW.ProfName(prof), ceiling)
        return ceiling
    end
    return t
end

function SW.SetTarget(prof, n)
    if not prof then return end
    local cp = SW.CharProf(prof)
    local ceiling = SW.Ceiling(prof)
    n = tonumber(n)
    n = n and math.floor(n) or nil
    local rank = SW.PlanRank(prof)
    if not n or n <= 0 or n >= ceiling then
        if not cp.target then return end
        cp.target = nil
        SW.msg("%s: planning the whole way to %d.", SW.ProfName(prof), ceiling)
    elseif cp.has and n <= rank then
        SW.msg("%s is already %d - pick a target above that.", SW.ProfName(prof), rank)
        if SW.RefreshWindow then SW.RefreshWindow() end
        return
    else
        if cp.target == n then return end
        cp.target = n
        SW.msg("%s: route and cost planned to |cffffd100%d|r.", SW.ProfName(prof), n)
    end
    SW.Plan.Invalidate(prof)
end

-- Plan from a skill other than the character's own: to read the guide for an alt, or for a profession
-- this character has not learned, from where that alt stands. Per character and profession, beside the
-- target; unset means the character's own skill. Only the plan reads it - the route, its costs, the
-- shopping list. What the character really has (skill-ups, the spent journal, transmutes) keeps
-- reading SW.Prof.Rank.
function SW.From(prof)
    return prof and SW.CharProf(prof).from or nil
end

--- The skill the plan starts from: the one entered for an alt, else the character's own.
function SW.PlanRank(prof)
    return SW.From(prof) or (SW.Prof and SW.Prof.Rank and SW.Prof.Rank(prof)) or 0
end

function SW.SetFrom(prof, n)
    if not prof then return end
    local cp = SW.CharProf(prof)
    n = tonumber(n)
    n = n and math.floor(n) or nil
    -- 0 (or less) is the lowest skill there is, and that is 1: plan from 1 rather than read it as "clear".
    -- An empty box (nil) is what goes back to the character's own skill.
    if n and n < 1 then n = 1 end
    local own = (SW.Prof and SW.Prof.Rank and SW.Prof.Rank(prof)) or 0
    if not n or (cp.has and n == own) then
        if not cp.from then return end
        cp.from = nil
        SW.msg("%s: planning from your own skill again.", SW.ProfName(prof))
    elseif n >= SW.Ceiling(prof) then
        SW.msg("%s stops at %d - pick a starting skill below that.", SW.ProfName(prof), SW.Ceiling(prof))
        return
    else
        if cp.from == n then return end
        cp.from = n
        SW.msg("%s: planning from skill |cffffd100%d|r. Clear the box (or /pi from) to plan from your own.",
            SW.ProfName(prof), n)
    end
    -- a target at or below the new start would leave nothing to plan
    if cp.target and cp.target <= SW.PlanRank(prof) then cp.target = nil end
    SW.Plan.Invalidate(prof)
end

-- The highest maxRank any character on this account has reached in a profession, recorded as we see it
-- (Professions.ScanRanks). It exists to catch the day the answer above stops being true: nothing in the
-- client data would tell us, so the game itself has to.
function SW.CapSeen(prof)
    return (SW.DB().caps or {})[prof]
end

function SW.ProfName(id)
    local db = SW.DB()
    return (db.profNames and db.profNames[id]) or (SW.PROFESSIONS[id] and SW.PROFESSIONS[id].name) or ("Profession " .. tostring(id))
end
function SW.ProfIcon(id)
    return SW.PROFESSIONS[id] and SW.PROFESSIONS[id].icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end

function SW.msg(fmt, ...)
    local text = select("#", ...) > 0 and fmt:format(...) or fmt
    print("|cffe6b34dProject Income|r: " .. text)
end

function SW.dbg(fmt, ...)
    if SW.debug then SW.msg("|cff888888" .. fmt .. "|r", ...) end
end

function SW.Now() return GetServerTime() end

-- Item names come from the client's item cache, which may not have them yet. Ask for the data and say how
-- many times we've had to wait, so the UI can show "Loading..." and then give up gracefully.
local nameWaits, nameCache = {}, {}
function SW.ItemName(id)
    if not id or id == 0 then return nil, 0 end
    local cached = nameCache[id]
    if cached then return cached, 0 end
    local name = C_Item.GetItemNameByID(id) or C_Item.GetItemInfo(id)
    if name then
        nameWaits[id], nameCache[id] = nil, name
        return name, 0
    end
    nameWaits[id] = (nameWaits[id] or 0) + 1
    C_Item.RequestLoadItemDataByID(id)
    return nil, nameWaits[id]
end

-- Was a name asked for that the client did not have yet? GET_ITEM_INFO_RECEIVED arrives for every
-- item the client loads, whoever asked; the guide draws again only for one it is waiting on.
function SW.WaitingForItem(id)
    return id ~= nil and nameWaits[id] ~= nil
end

-- Recipe items (a "Pattern: ..." on a vendor) to the recipe they teach. Built on first use: it is only
-- needed when a merchant is open.
local recipeItems
function SW.RecipeByItem(id)
    if not id then return nil end
    if not recipeItems then
        recipeItems = {}
        for prof, data in pairs(SW.Data.professions) do
            for _, r in ipairs(data[2]) do
                if (r[11] or 0) > 0 then recipeItems[r[11]] = { prof = prof, spell = r[1] } end
            end
        end
    end
    return recipeItems[id]
end

-- Where we have seen a recipe sold, learned by opening merchants. Account-wide, like the trainers.
function SW.RecipeSource(spell)
    local db = SW.DB()
    return db.sources and db.sources[spell]
end

-- Crafting, buying and training don't work in combat: say so instead of failing silently.
function SW.CombatBlocked(action)
    if not InCombatLockdown() then return false end
    SW.msg("|cffff6060can't %s in combat|r - try again when the fight is over.", action)
    return true
end

-- Money with the coin icons. GetCoinTextureString is NOT a global in Forever - it lives in
-- C_CurrencyInfo - and calling the bare global broke the vendor buy confirmation (found by the self test
-- the day it shipped). Resolve it once, call it through pcall, and write plain text if neither exists.
local CoinText = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString
function SW.Money(copper)
    copper = math.floor((copper or 0) + 0.5)
    if CoinText then
        local ok, text = pcall(CoinText, copper)
        if ok and text then return text end
    end
    return SW.MoneyPlain(copper)
end

-- The same amount in plain words, for when the client can't draw the coins.
function SW.MoneyPlain(copper)
    copper = math.floor((copper or 0) + 0.5)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g > 0 then return ("%dg %ds %dc"):format(g, s, c) end
    if s > 0 then return ("%ds %dc"):format(s, c) end
    return ("%dc"):format(c)
end

-- Short money text for tight rows: "12g", "4s 20c", "35c".
function SW.MoneyShort(copper)
    copper = math.floor((copper or 0) + 0.5)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g >= 100 then return ("|cffffd100%dg|r"):format(g) end
    if g > 0 then return ("|cffffd100%dg|r |cffc7c7cf%ds|r"):format(g, s) end
    if s > 0 then return ("|cffc7c7cf%ds|r |cffeda55f%dc|r"):format(s, c) end
    return ("|cffeda55f%dc|r"):format(c)
end

-- ---------------------------------------------------------------------------
-- Events and internal callbacks (thin wrappers over LibForever)
-- ---------------------------------------------------------------------------
SW.On = LIB.On
SW.Debounce = LIB.Debounce

-- Run at most once per window: later calls while one is pending are folded into it.
local coalesced = {}
function SW.Coalesce(key, delay, fn)
    if coalesced[key] then return end
    coalesced[key] = C_Timer.NewTimer(delay, function()
        coalesced[key] = nil
        fn()
    end)
end

local listeners = {}
function SW.Listen(name, fn)
    listeners[name] = listeners[name] or {}
    table.insert(listeners[name], fn)
end
function SW.Fire(name, ...)
    local list = listeners[name]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok then SW.dbg("%s: %s", name, tostring(err)) end
    end
end

-- ---------------------------------------------------------------------------
-- Saved variables
-- ---------------------------------------------------------------------------
-- Account-wide: settings plus facts learned from the game, shared by every character.
local DEFAULTS = {
    settings = {
        attach = true,           -- open beside the profession window
        autoOpen = true,         -- open with the profession window
        minimal = false,         -- small window: step, materials, Craft
        -- Whether the guide is wanted at all. Set by the X on it and by its tab on the
        -- profession window, and by nothing else: closing the profession window, or Escape, is
        -- the window going away rather than a decision about the guide.
        guideClosed = false,
        -- which of its groups are open, one at a time. All shut by default: the list is four
        -- hundred rows, and building them all to show four headings is what made it appear
        -- broken and then settle.
        trainGroupOpen = {},
        routeOpen = true,        -- the route itself, on the Route page

        maxPriceAge = 3,         -- days before our own auction scan counts as stale (and is ignored)
        useOwned = true,        -- count materials already in the bags or bank as (nearly) free
        ownedFirst = false,      -- the Route's "Plan around what I own": what you have counts as free
        luck = "average",        -- crafts planned on yellow/green recipes: "good", "average" or "bad" luck
        buyTier = false,         -- Shopping list: only the next skill tier (true) or the whole route
        autoReplaceEnchant = false, -- accept "replace enchant?" for enchants Project Income started
        deepTrainerScan = true,  -- read a trainer's hidden services once per visit (the list blinks once)
        -- Lines on other people's tooltips are someone else's screen. Both off until asked for.
        tooltipPrice = false,    -- one line on item tooltips: the auction price, and where it came from
        tooltipDisenchant = false, -- one line for an enchanter: what items like this have disenchanted into
        -- SoulLink's hourly prices into Auctionator's price database, so its tooltip shows them. On: the
        -- player asked for it (2026-11-28), and a scan at the auction house still wins over it.
        auctionatorFeed = true,
        -- A * in the profession window's recipe list: you have everything but the vendor materials.
        -- On: it is a mark in a list, it acts for nobody, and the player asked for it (2026-11-07).
        recipeMarks = true,
        -- each known recipe's skill-up chance beside it there (RecipeMarks): asked for 2026-11-28, as the
        -- other levelling addons show it
        chanceMarks = true,
        -- Select the guide's recipe (and fill in the amount) when the profession window opens, and
        -- follow the route while it stays open.
        followRoute = true,
        -- one chat line at login when a cooldown craft that pays is ready
        cooldownReminder = true,
    },
    learnRanks = {},             -- [recipeSpellID] = skill needed, read off trainers
    trainerSeen = {},            -- [recipeSpellID] = true when a trainer offers it
    specReq = {},                -- [recipeSpellID] = specialization name a trainer asked for
    vendor = {},                 -- [itemID] = unit price seen on a merchant
    ah = {},                     -- [itemID] = { unitPrice, scannedAt }
    ahScanned = 0,
    profNames = {},              -- [skillLineID] = localized name
    caps = {},                   -- [skillLineID] = the highest maxRank any character here has reached
    migrations = {},             -- one-off fixes to saved data, by name, so each runs at most once
}

-- Defaults are filled in once per saved table (not on every call: this runs in sort comparators).
local merged
function SW.DB()
    local db = ProjectIncomeDB
    if db and db == merged then return db end
    db = db or {}
    ProjectIncomeDB = db
    for k, v in pairs(DEFAULTS) do
        if db[k] == nil then db[k] = (type(v) == "table") and CopyTable(v) or v end
    end
    for k, v in pairs(DEFAULTS.settings) do
        if db.settings[k] == nil then db.settings[k] = v end
    end
    merged = db
    return db
end

function SW.Settings() return SW.DB().settings end

-- WoW: Forever used to fail to load saved variables. Everything we know - prices, the skill each
-- trainer recipe needs, the colours we learned, which recipe you were following - then started empty, and
-- the guide would silently look as if the player had never used it. We say so instead, once.
-- Nothing an addon can do preserves the file: the client rewrites it at logout either way.
-- Client build 70009 fixed it. On a client that can no longer lose them, an empty store means a first
-- install - saying anything about lost data there would be a lie to every new player. The library owns
-- that judgement (LIB.SavedVariablesBugPossible); we never read the build ourselves, and an older
-- embedded library without the check keeps behaving as before.
SW.dataLost = false
SW.Listen("LOGIN", function()
    local LIB = SW.LIB
    if not (LIB and LIB.Listen) then return end
    -- Our two stores join the library's check: it compares several addons' tables before it decides, and
    -- ours are the ones that matter to this guide.
    if LIB.RegisterSavedTable then
        LIB.RegisterSavedTable(SW.DB())
        LIB.RegisterSavedTable(SW.CharDB())
    end
    LIB.Listen("SAVED_VARIABLES_EMPTY", function()
        if LIB.SavedVariablesBugPossible and not LIB.SavedVariablesBugPossible() then return end
        SW.dataLost = true
        SW.Fire("DATA_LOST")
    end)
end)

-- 1.5 plans one route (Solver.lua, ONE ROUTE): the Cheapest / Fastest, Vendor / AH return and "prefer
-- vendor materials" settings are gone, so their saved values go too. Returns whether the player had
-- been looking at a different route (Fastest, or AH return), so they can be told why it changed.
-- Runs at most once (ProjectIncomeDB.migrations).
local function MigrateOneRoute()
    local db = SW.DB()
    if db.migrations.oneRoute then return false end
    db.migrations.oneRoute = true
    local s = SW.Settings()
    local changed = s.mode == "fast" or s.returns == "ah"
    s.mode, s.modeChosen, s.returns, s.preferVendor = nil, nil, nil, nil
    return changed
end

-- The tooltip lines used to be on, and one of them could not be turned off at all. They are off
-- now. Someone who turned the price line OFF keeps it off; nobody can have meaningfully turned it
-- ON, because it was already on - so there is no choice here to overrule, only a default.
local function MigrateTooltipsOff()
    local db = SW.DB()
    if db.migrations.tooltipsQuiet then return end
    db.migrations.tooltipsQuiet = true
    SW.Settings().tooltipPrice = false
end

SW.Listen("LOGIN", function()
    MigrateTooltipsOff()
    if MigrateOneRoute() then
        SW.msg("there is |cffffd100one route|r now: the cheapest, counting what a vendor pays for your "
            .. "crafts, and taking the big savings in crafts that cost next to nothing.")
    end
end)

-- Per character: profession ranks, learned recipes and the chosen specialization.
function SW.CharDB()
    ProjectIncomeCharDB = ProjectIncomeCharDB or {}
    local c = ProjectIncomeCharDB
    c.profs = c.profs or {}      -- [skillLineID] = { rank, max, known = { [spell] = true }, spec }
    c.gathering = c.gathering or {}   -- [skillLineID] = true for Herbalism, Mining, Skinning
    return c
end

function SW.CharProf(id)
    local profs = SW.CharDB().profs
    local p = profs[id]
    if not p then
        p = { rank = 0, max = 0, known = {} }
        profs[id] = p
    end
    p.known = p.known or {}
    return p
end

-- ---------------------------------------------------------------------------
-- Startup
-- ---------------------------------------------------------------------------
SW.On("PLAYER_LOGIN", function()
    if not C_Weather then
        SW.msg("|cffff6060made for WoW: Forever - it won't work properly in this version of the game.|r")
    end
    SW.DB()
    SW.CharDB()
    SW.Fire("LOGIN")
end)

-- ---------------------------------------------------------------------------
-- Slash commands
-- ---------------------------------------------------------------------------
SLASH_PROJECTINCOME1 = "/pi"
SLASH_PROJECTINCOME2 = "/income"
SlashCmdList.PROJECTINCOME = function(input)
    local cmd = (strtrim(input or ""):match("^(%S*)") or ""):lower()
    if cmd == "" then
        SW.ToggleWindow()
    elseif cmd == "config" or cmd == "settings" then
        SW.OpenSettings()
    elseif cmd == "options" then
        SW.OpenBlizzardOptions()
    elseif cmd == "cheap" or cmd == "fast" then
        -- typed from memory of 1.4: say why nothing switched rather than falling through to the help
        SW.msg("there is one route now: the cheapest, which also takes the big savings in crafts that "
            .. "cost next to nothing.")
    elseif cmd == "stock" then
        SW.Stock.Print()
    elseif cmd == "prices" then
        SW.Prices.PrintStatus()
    elseif cmd == "split" then
        -- shopping panel beside the route, on / off
        if SW.SetSplitShop then SW.SetSplitShop(SW.Settings().splitShop == false) end
    elseif cmd == "target" then
        -- /pi target 250 plans and costs the route to 250; /pi target (or off) clears it
        local arg = strtrim(input or ""):match("^%S+%s+(%S+)")
        local prof = (SW.WindowProf and SW.WindowProf()) or (SW.DefaultProf and SW.DefaultProf())
        if not prof then SW.msg("open the guide on a profession first.") return end
        if arg and tonumber(arg) then
            SW.SetTarget(prof, tonumber(arg))
        else
            SW.SetTarget(prof, nil)
        end
        if SW.RefreshWindow then SW.RefreshWindow() end
    elseif cmd == "luck" then
        -- /pi luck good|average|bad: how many crafts the plan counts on yellow and green recipes
        local arg = (strtrim(input or ""):match("^%S+%s+(%S+)") or ""):lower()
        if arg == "avg" then arg = "average" end
        if arg == "good" or arg == "average" or arg == "bad" then
            SW.SetLuck(arg)
        else
            SW.msg("planning for |cffffd100%s|r luck. /pi luck good, average or bad to change it.", SW.Solver.Luck())
        end
        if SW.RefreshWindow then SW.RefreshWindow() end
    elseif cmd == "lock" or cmd == "unlock" then
        -- /pi lock toggles; /pi lock on|off, /pi unlock: hold the route as it is (Plan.SetLocked)
        local arg = (strtrim(input or ""):match("^%S+%s+(%S+)") or ""):lower()
        local prof = (SW.WindowProf and SW.WindowProf()) or (SW.DefaultProf and SW.DefaultProf())
        if not prof then SW.msg("open the guide on a profession first.") return end
        local on
        if cmd == "unlock" or arg == "off" then on = false
        elseif arg == "on" then on = true
        else on = not SW.Plan.Locked(prof) end
        SW.Plan.SetLocked(prof, on)
        if SW.RefreshWindow then SW.RefreshWindow() end
    elseif cmd == "from" then
        -- /pi from 150 plans the route from skill 150 (an alt's); /pi from (or off) plans from your own
        local arg = strtrim(input or ""):match("^%S+%s+(%S+)")
        local prof = (SW.WindowProf and SW.WindowProf()) or (SW.DefaultProf and SW.DefaultProf())
        if not prof then SW.msg("open the guide on a profession first.") return end
        SW.SetFrom(prof, arg and tonumber(arg) or nil)
        if SW.RefreshWindow then SW.RefreshWindow() end
    elseif cmd == "guide" or cmd == "route" or cmd == "shop" or cmd == "trainers" or cmd == "income" then
        SW.ShowWindow(nil, cmd == "guide" and "now" or cmd)
    elseif cmd == "check" then
        SW.CraftFlow.Check()
    elseif cmd == "help" or cmd == "intro" then
        if SW.ShowHelp then SW.ShowHelp() end
    elseif cmd == "de" or cmd == "disenchant" then
        SW.Disenchant.Print()
    elseif cmd == "debug" and strtrim(input or ""):lower():match("^debug%s+drift") then
        SW.Drift.Print(false)
    elseif cmd == "debug" then
        SW.debug = not SW.debug
        SW.msg("debug %s", SW.debug and "on" or "off")
    else
        SW.msg("|cffffd100/pi|r guide, |cffffd100/pi route|r, |cffffd100shop|r, |cffffd100trainers|r or |cffffd100income|r a tab, |cffffd100/pi help|r walkthrough, "
            .. "|cffffd100/pi target 250|r plan and cost to a skill, "
            .. "|cffffd100/pi from 150|r plan from another skill (an alt's), "
            .. "|cffffd100/pi lock|r hold the route as it is (again to unlock), "
            .. "|cffffd100/pi luck bad|r plan for good, average or bad luck, "
            .. "|cffffd100/pi stock|r materials on each character, |cffffd100/pi prices|r price sources, |cffffd100/pi config|r settings (also under Options > AddOns > "
            .. "Project Income, or |cffffd100/pi options|r)")
    end
end
