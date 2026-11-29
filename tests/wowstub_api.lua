-- The game API half of the fake WoW client (tests/wowstub.lua loads this; it is not used on its own).
-- Every global the addon reads that is not Lua and not a widget is defined here, and each call is counted
-- by name in C.api. A function is listed under the part of the game it belongs to; the scenario helpers
-- (C:openProfession, C:openTrainer, C:openMerchant, C:openAuctionHouse, C:openBank) are at the end.
--
-- Which globals the addon reads was taken from `luac -l` over every file of the toc (GETGLOBAL / SETGLOBAL)
-- plus a search for _G[...] and member names; tests/smoke.lua prints any it still finds undefined.
return function(Stub, Client, real)

local copy = Stub.copy
local QUALITY, CLASSES, PROF_NAMES = Stub.QUALITY, Stub.CLASSES, Stub.PROF_NAMES

local function norm(realm) return (tostring(realm or ""):gsub("[%s%-']", "")) end

function Client:installApi()
    local C = self
    local G = C.G
    local char, state, cfg = C.char, C.state, C.cfg
    local api = C.api

    -- define a counted global function / a counted member of a namespace table
    local function fn(name, f)
        rawset(G, name, function(...)
            api[name] = (api[name] or 0) + 1
            return f(...)
        end)
    end
    local function ns(name)
        local t = rawget(G, name)
        if not t then t = {}; rawset(G, name, t) end
        return function(member, f)
            local label = name .. "." .. member
            t[member] = function(...)
                api[label] = (api[label] or 0) + 1
                return f(...)
            end
        end
    end
    local function const(name, value) rawset(G, name, value) end

    -- -----------------------------------------------------------------------
    -- Constants and tables the UI code reads
    -- -----------------------------------------------------------------------
    const("WOW_PROJECT_MAINLINE", 1)
    const("WOW_PROJECT_CLASSIC", 2)
    const("WOW_PROJECT_ID", 2)                 -- a Classic-era ruleset on the modern client
    const("LE_REALM_RELATION_SAME", 1)
    const("LE_REALM_RELATION_COALESCED", 2)
    const("LE_REALM_RELATION_VIRTUAL", 3)
    const("NUM_BAG_SLOTS", 4)
    const("NUM_TOTAL_EQUIPPED_BAG_SLOTS", 4)
    const("NUM_BANKBAGSLOTS", 6)
    const("BANK_CONTAINER", -1)
    const("STANDARD_TEXT_FONT", "Fonts\\FRIZQT__.TTF")
    const("UNIT_NAME_FONT", "Fonts\\FRIZQT__.TTF")
    const("DAMAGE_TEXT_FONT", "Fonts\\FRIZQT__.TTF")
    const("YES", "Yes")
    const("NO", "No")
    const("OKAY", "Okay")
    const("CANCEL", "Cancel")
    const("DONE", "Done")
    const("CLOSE", "Close")
    const("ACCEPT", "Accept")
    const("UNKNOWN", "Unknown")
    const("UNKNOWNOBJECT", "Unknown")
    const("ERR_SKILL_UP_SI", "Your skill in %s has increased to %d.")
    const("ERR_LEARN_RECIPE_S", "You have learned how to create a new item: %s.")
    const("LOOT_ITEM_CREATED_SELF", "You create: %s.")
    const("LOOT_ITEM_CREATED_SELF_MULTIPLE", "You create: %sx%d.")
    const("LOOT_ITEM_SELF", "You receive loot: %s.")
    const("LOOT_ITEM_SELF_MULTIPLE", "You receive loot: %sx%d.")
    const("LOOT_ITEM_PUSHED_SELF", "You receive item: %s.")
    const("LOOT_ITEM_PUSHED_SELF_MULTIPLE", "You receive item: %sx%d.")
    const("UISpecialFrames", {})
    const("UIPanelWindows", {})
    const("StaticPopupDialogs", {})
    const("SlashCmdList", {})
    const("BackdropTemplateMixin", {})

    local qualityColors = {}
    for q, c in pairs(QUALITY) do
        qualityColors[q] = { r = c[1], g = c[2], b = c[3], hex = "|c" .. c[4],
                             color = { r = c[1], g = c[2], b = c[3], a = 1,
                                       GetRGB = function() return c[1], c[2], c[3] end,
                                       WrapTextInColorCode = function(_, text) return "|c" .. c[4] .. text .. "|r" end } }
    end
    const("ITEM_QUALITY_COLORS", qualityColors)
    local classColors = {}
    for file, c in pairs(CLASSES) do
        local hex = c[3]
        classColors[file] = { r = tonumber(hex:sub(3, 4), 16) / 255, g = tonumber(hex:sub(5, 6), 16) / 255,
                              b = tonumber(hex:sub(7, 8), 16) / 255, colorStr = hex }
    end
    const("RAID_CLASS_COLORS", classColors)

    const("Enum", {
        SendAddonMessageResult = { Success = 0, InvalidPrefix = 1, InvalidMessage = 2, AddonMessageThrottle = 3,
                                   InvalidChatType = 4, NotInGroup = 5, TargetRequired = 6, InvalidChannel = 7,
                                   ChannelThrottle = 8, GeneralError = 9, NotInGuild = 10,
                                   AddOnMessageLockdown = 11, TargetOffline = 12 },
        TooltipDataType = { Item = 0, Spell = 1, Unit = 2, Corpse = 3, Object = 4, Currency = 5 },
        TradeskillRelativeDifficulty = { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 },
        ItemQuality = { Poor = 0, Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5 },
        ItemClass = { Consumable = 0, Container = 1, Weapon = 2, Gem = 3, Armor = 4, Reagent = 5,
                      Projectile = 6, Tradegoods = 7, Recipe = 9, Miscellaneous = 15 },
        UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3, Dungeon = 4, Micro = 5, Orphan = 6 },
        BagIndex = { Backpack = 0, Bag_1 = 1, Bag_2 = 2, Bag_3 = 3, Bag_4 = 4, Bank = -1 },
    })
    const("Constants", { CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = " " } })
    const("C_Weather", {})                     -- only Forever has it: the addon's "made for Forever" test

    -- -----------------------------------------------------------------------
    -- The client itself
    -- -----------------------------------------------------------------------
    fn("GetBuildInfo", function() return cfg.version, tostring(cfg.build), "Nov 20 2026", cfg.interface end)
    fn("GetLocale", function() return cfg.locale end)
    fn("GetCVar", function(name) return C.cvars and C.cvars[name] or nil end)
    fn("GetCVarBool", function(name) return (C.cvars and C.cvars[name]) and true or false end)
    fn("SetCVar", function(name, value) C.cvars = C.cvars or {}; C.cvars[name] = value end)
    fn("InCombatLockdown", function() return state.combat end)
    fn("UnitAffectingCombat", function() return state.combat end)
    fn("IsLoggedIn", function() return C.loggedIn or false end)
    fn("GetCursorPosition", function() return C.screenW / 2, C.screenH / 2 end)
    fn("GetScreenWidth", function() return C.screenW end)
    fn("GetScreenHeight", function() return C.screenH end)
    fn("GetPhysicalScreenSize", function() return 1920, 1080 end)
    fn("IsShiftKeyDown", function() return state.shift or false end)
    fn("IsControlKeyDown", function() return state.ctrl or false end)
    fn("IsAltKeyDown", function() return state.alt or false end)
    fn("IsModifiedClick", function() return state.modified or false end)
    fn("IsModifierKeyDown", function() return state.shift or state.ctrl or state.alt or false end)
    fn("HandleModifiedItemClick", function(link) C.itemClicks = C.itemClicks or {}; table.insert(C.itemClicks, link) return true end)
    fn("PlaySound", function() end)
    fn("PlaySoundFile", function() end)
    fn("GetMinimapShape", function() return "ROUND" end)
    fn("ShowUIPanel", function(frame) if frame then frame:Show() end end)
    fn("HideUIPanel", function(frame) if frame then frame:Hide() end end)
    fn("ToggleFrame", function(frame) if frame then frame:SetShown(not frame:IsShown()) end end)
    fn("Ambiguate", function(full, context)
        local name, realm = tostring(full):match("^(.-)%-(.+)$")
        if not name then return full end
        if norm(realm) == norm(char.realm) then return name end
        return full
    end)

    local addons = ns("C_AddOns")
    addons("GetAddOnMetadata", function(addon, field)
        if addon == cfg.addon then return C.toc.meta[field] end
        return nil
    end)
    addons("IsAddOnLoaded", function(addon)
        if addon == cfg.addon then return C.loaded or false, C.loaded or false end
        if addon == "ProjectIncomeMarket" then return cfg.market and true or false, cfg.market and true or false end
        return false, false
    end)
    addons("GetNumAddOns", function() return cfg.market and 2 or 1 end)
    addons("LoadAddOn", function() return false, "MISSING" end)
    const("GetAddOnMetadata", nil)             -- not a global in the modern client

    -- -----------------------------------------------------------------------
    -- Timers
    -- -----------------------------------------------------------------------
    local timer = ns("C_Timer")
    timer("After", function(delay, f) C:timer(delay, f) end)
    timer("NewTimer", function(delay, f) return C:timer(delay, f) end)
    timer("NewTicker", function(delay, f, iterations)
        local t = C:timer(delay, f, iterations)
        if not iterations then t.forever = true end
        return t
    end)

    -- -----------------------------------------------------------------------
    -- Who am I
    -- -----------------------------------------------------------------------
    local GUID = "Player-4321-0ABCDEF1"
    local function unitName(unit)
        if unit == "player" then return char.name, nil end
        if unit == "npc" or unit == "target" then return state.npc, nil end
        return nil
    end
    fn("UnitName", unitName)
    fn("UnitNameUnmodified", unitName)
    fn("GetUnitName", function(unit) return (unitName(unit)) end)
    fn("UnitFullName", function(unit)
        if unit == "player" then return char.name, norm(char.realm) end
        return unitName(unit)
    end)
    fn("UnitGUID", function(unit) if unit == "player" then return GUID end return nil end)
    fn("UnitExists", function(unit) return unit == "player" or ((unit == "npc" or unit == "target") and state.npc ~= nil) end)
    fn("UnitIsUnit", function(a, b) return a == b end)
    fn("UnitClass", function(unit)
        if unit ~= "player" then return nil end
        local c = CLASSES[char.class]
        return c[1], char.class, c[2]
    end)
    fn("UnitRace", function() return "Human", "Human", 1 end)
    fn("UnitSex", function() return 2 end)
    fn("UnitLevel", function(unit) return unit == "player" and char.level or 0 end)
    fn("UnitFactionGroup", function(unit)
        if unit ~= "player" then return nil end
        return char.faction, char.faction
    end)
    fn("UnitRealmRelationship", function(unit) if unit == "player" then return 1 end return nil end)
    fn("UnitNameFromGUID", function(guid) if guid == GUID then return char.name, nil end return nil end)
    fn("GetPlayerInfoByGUID", function(guid)
        if guid ~= GUID then return nil end
        local c = CLASSES[char.class]
        return c[1], char.class, "Human", "Human", 2, char.name, ""
    end)
    fn("GetRealmName", function() return char.realm end)
    fn("GetNormalizedRealmName", function() return norm(char.realm) end)
    fn("RegionalUniqueNamesEnabled", function() return cfg.surnames ~= false end)
    fn("issecretvalue", function() return false end)
    fn("GetMoney", function() return char.money end)
    local playerInfo = ns("C_PlayerInfo")
    playerInfo("ShouldDisplaySurname", function() return true end)
    playerInfo("GUIDIsPlayer", function(guid) return guid == GUID end)

    -- guild: none
    fn("IsInGuild", function() return false end)
    fn("GetGuildInfo", function() return nil end)
    fn("GetNumGuildMembers", function() return 0, 0, 0 end)
    fn("GetGuildRosterInfo", function() return nil end)
    local chat = ns("C_ChatInfo")
    chat("InChatMessagingLockdown", function() return false end)
    chat("SendAddonMessage", function() return 0 end)
    chat("RegisterAddonMessagePrefix", function() return true end)

    -- -----------------------------------------------------------------------
    -- Where am I
    -- -----------------------------------------------------------------------
    fn("GetRealZoneText", function() return cfg.zone end)
    fn("GetZoneText", function() return cfg.zone end)
    fn("GetSubZoneText", function() return cfg.subzone end)
    fn("GetMinimapZoneText", function() return cfg.subzone end)
    local map = ns("C_Map")
    map("GetBestMapForUnit", function(unit) return unit == "player" and cfg.map or nil end)
    map("GetPlayerMapPosition", function(_, unit)
        if unit ~= "player" then return nil end
        return { x = 0.612, y = 0.447, GetXY = function(self) return self.x, self.y end }
    end)
    map("GetMapInfo", function(id)
        if not id then return nil end
        return { mapID = id, name = id == cfg.map and cfg.zone or ("Map " .. id), mapType = 3, parentMapID = 1415 }
    end)
    map("CanSetUserWaypointOnMap", function() return true end)
    map("SetUserWaypoint", function(point) C.waypoints[#C.waypoints + 1] = point end)
    map("ClearUserWaypoint", function() C.waypoints = {} end)
    map("HasUserWaypoint", function() return #C.waypoints > 0 end)
    local track = ns("C_SuperTrack")
    track("SetSuperTrackedUserWaypoint", function(on) state.superTracked = on and true or false end)
    const("UiMapPoint", { CreateFromCoordinates = function(mapID, x, y, z)
        return { uiMapID = mapID, position = { x = x, y = y, GetXY = function(self) return self.x, self.y end }, z = z }
    end })
    fn("OpenWorldMap", function(mapID) state.worldMap = mapID end)
    local quest = ns("C_QuestLog")
    quest("IsQuestFlaggedCompleted", function(id) return (C.questsDone and C.questsDone[id]) or false end)
    local texture = ns("C_Texture")
    texture("GetAtlasInfo", function(name)
        if C.missingAtlas and C.missingAtlas[name] then return nil end
        return { width = 64, height = 64, file = "Interface\\Stub", leftTexCoord = 0, rightTexCoord = 1,
                 topTexCoord = 0, bottomTexCoord = 1 }
    end)

    -- -----------------------------------------------------------------------
    -- Items
    -- -----------------------------------------------------------------------
    local function itemID(x)
        if type(x) == "number" then return x end
        if type(x) == "string" then return tonumber(x:match("item:(%d+)")) or tonumber(x) end
        return nil
    end
    local function itemData(id)
        local SW = rawget(G, "ProjectIncome")
        return SW and SW.Data and SW.Data.items and SW.Data.items[id]
    end
    -- The item cache: warm unless the configuration says cold. Cold, an item is unknown until it has
    -- been asked for, and its data arrives two frames later with GET_ITEM_INFO_RECEIVED.
    local function cached(id)
        if not cfg.coldItemCache then return true end
        return state.itemsLoaded[id] == true
    end
    local function request(id)
        if not cfg.coldItemCache or state.itemsLoaded[id] ~= nil then return end
        state.itemsLoaded[id] = false
        C:timer(1 / 30, function()
            state.itemsLoaded[id] = true
            C:fire("GET_ITEM_INFO_RECEIVED", id, true)
        end)
    end
    local function itemName(id) return C.itemNames[id] or ("Item " .. tostring(id)) end
    local function itemQuality(id)
        if C.itemQuality and C.itemQuality[id] then return C.itemQuality[id] end
        return 1
    end
    local function itemLink(id)
        return ("|c%s|Hitem:%d::::::::%d:::::|h[%s]|h|r"):format(QUALITY[itemQuality(id)][4], id, char.level, itemName(id))
    end
    C.itemName, C.itemLink = itemName, itemLink
    local function itemInfo(x)
        local id = itemID(x)
        if not id or id <= 0 then return nil end
        if not cached(id) then request(id) return nil end
        local d = itemData(id)
        local sell, stack, ilvl = d and d[2] or 0, d and d[3] or 1, d and d[5] or 1
        -- name, link, quality, itemLevel, minLevel, type, subType, stackCount, equipLoc, texture, sellPrice,
        -- classID, subclassID, bindType, expansionID, setID, isCraftingReagent
        return itemName(id), itemLink(id), itemQuality(id), ilvl, math.max(0, ilvl - 5), "Trade Goods", "Trade Goods",
            stack, "", 134400, sell, 7, 0, (d and d[4]) and 1 or 0, 0, nil, true
    end
    fn("GetItemInfo", itemInfo)
    local function count(id, withBank)
        id = itemID(id)
        if not id then return 0 end
        local n = char.bags[id] or 0
        if withBank then n = n + (char.bank[id] or 0) end
        return n
    end
    fn("GetItemCount", count)
    local item = ns("C_Item")
    item("GetItemInfo", itemInfo)
    item("GetItemNameByID", function(x)
        local id = itemID(x)
        if not id or id <= 0 then return nil end
        if not cached(id) then request(id) return nil end
        return itemName(id)
    end)
    item("GetItemInfoInstant", function(x)
        local id = itemID(x)
        if not id then return nil end
        return id, "Trade Goods", "Trade Goods", "", 134400, 7, 0
    end)
    item("GetItemIconByID", function(x) return itemID(x) and 134400 or nil end)
    item("GetItemQualityByID", function(x)
        local id = itemID(x)
        if not id or not cached(id) then return nil end
        return itemQuality(id)
    end)
    item("GetItemCount", count)
    item("RequestLoadItemDataByID", function(x) local id = itemID(x) if id then request(id) end end)
    item("IsItemDataCachedByID", function(x) local id = itemID(x) return id ~= nil and cached(id) end)
    item("DoesItemExistByID", function(x) return itemID(x) ~= nil end)
    -- item locations (Enchant.lua): a bag slot the layout below fills, or nothing in an equipment slot
    local function slotItem(loc)
        if type(loc) ~= "table" or not loc.bag then return nil end
        local bag = C:bagLayout()[loc.bag]
        return bag and bag[loc.slot] or nil
    end
    item("DoesItemExist", function(loc) return slotItem(loc) ~= nil end)
    item("GetItemGUID", function(loc)
        local e = slotItem(loc)
        if not e then error("Usage: C_Item.GetItemGUID(itemLocation): the location holds no item", 2) end
        return ("Item-4321-0-%08X%04X"):format(e.id, loc.bag * 100 + loc.slot)
    end)
    item("GetItemID", function(loc) local e = slotItem(loc) return e and e.id or nil end)
    item("GetItemLink", function(loc) local e = slotItem(loc) return e and itemLink(e.id) or nil end)
    item("ReplaceEnchant", function() state.replacedEnchant = (state.replacedEnchant or 0) + 1 end)
    item("ReplaceTradeskillEnchant", function() state.replacedEnchant = (state.replacedEnchant or 0) + 1 end)
    const("ItemLocation", {
        CreateFromBagAndSlot = function(_, bag, slot)
            return { bag = bag, slot = slot, IsValid = function(self) return slotItem(self) ~= nil end,
                     IsBagAndSlot = function() return true end, IsEquipmentSlot = function() return false end,
                     GetBagAndSlot = function(self) return self.bag, self.slot end }
        end,
        CreateFromEquipmentSlot = function(_, slot)
            return { equip = slot, IsValid = function() return false end, IsBagAndSlot = function() return false end,
                     IsEquipmentSlot = function() return true end, GetEquipmentSlot = function(self) return self.equip end }
        end,
    })

    -- Bags: the counts in C.char.bags laid out in slots, stack by stack. Rebuilt when the counts change.
    local container = ns("C_Container")
    container("GetContainerNumSlots", function(bag)
        if bag == 0 then return 16 end
        if bag >= 1 and bag <= 4 then return 18 end
        return 0
    end)
    container("GetContainerItemInfo", function(bag, slot)
        local row = C:bagLayout()[bag]
        local e = row and row[slot]
        if not e then return nil end
        return { itemID = e.id, stackCount = e.n, hyperlink = itemLink(e.id), quality = itemQuality(e.id),
                 iconFileID = 134400, isLocked = false, isBound = false, hasNoValue = false, itemName = itemName(e.id) }
    end)
    container("GetContainerItemID", function(bag, slot)
        local row = C:bagLayout()[bag]
        return row and row[slot] and row[slot].id or nil
    end)
    container("GetContainerItemLink", function(bag, slot)
        local row = C:bagLayout()[bag]
        return row and row[slot] and itemLink(row[slot].id) or nil
    end)
    container("GetContainerNumFreeSlots", function() return 4, 0 end)

    local currency = ns("C_CurrencyInfo")
    currency("GetCoinTextureString", function(copper)
        if type(copper) ~= "number" then error("bad argument #1 to 'GetCoinTextureString' (number expected)", 2) end
        local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
        local out = {}
        if g > 0 then out[#out + 1] = g .. "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t" end
        if s > 0 or g > 0 then out[#out + 1] = s .. "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t" end
        out[#out + 1] = c .. "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
        return table.concat(out, " ")
    end)
    -- NOT a global in Forever (Core.lua says so, and the self test found it the hard way): left undefined.

    -- -----------------------------------------------------------------------
    -- Spells and skills
    -- -----------------------------------------------------------------------
    local EXTRA_SPELLS = { [2656] = "Smelting", [13262] = "Disenchant", [2550] = "Cooking", [3273] = "First Aid" }
    local function spellName(id)
        if type(id) ~= "number" then return nil end
        return C.spellNames[id] or EXTRA_SPELLS[id]
    end
    C.spellName = spellName
    local spell = ns("C_Spell")
    spell("GetSpellName", spellName)
    spell("GetSpellTexture", function(id) return spellName(id) and 136243 or nil end)
    spell("GetSpellInfo", function(id)
        local name = spellName(id)
        if not name then return nil end
        return { name = name, iconID = 136243, castTime = 3000, minRange = 0, maxRange = 0, spellID = id }
    end)
    local function cooldown(id)
        local cd = state.cooldowns[id]
        if cd and cd.start + cd.duration > C.now then return cd.start, cd.duration end
        return 0, 0
    end
    spell("GetSpellCooldown", function(id)
        local start, duration = cooldown(id)
        return { startTime = start, duration = duration, isEnabled = true, modRate = 1 }
    end)
    spell("DoesSpellExist", function(id) return spellName(id) ~= nil end)
    fn("GetSpellInfo", function(id)
        local name = spellName(id)
        if not name then return nil end
        return name, nil, 136243, 3000, 0, 0, id
    end)
    fn("GetSpellCooldown", function(id) local s, d = cooldown(id) return s, d, 1, 1 end)
    fn("GetSpellTexture", function(id) return spellName(id) and 136243 or nil end)
    fn("IsPlayerSpell", function(id) return C:knows(id) end)
    fn("IsSpellKnown", function(id) return C:knows(id) end)

    local skill = ns("C_SkillInfo")
    skill("GetSkillLineInfoByID", function(id)
        local p = char.profs[id]
        if not p then return nil end
        return { name = p.name, rank = p.rank, maxRank = p.max, isHeader = false, skillLineID = id, modifier = 0 }
    end)

    -- -----------------------------------------------------------------------
    -- The profession window
    -- -----------------------------------------------------------------------
    local function recipeInfo(id)
        local e = C.recipeBySpell and C.recipeBySpell[id]
        if not e then return nil end
        local p = char.profs[e.prof]
        local rank = p and p.rank or 0
        local r = e.r
        local difficulty = (rank < (r[5] or 0) and 0) or (rank < ((r[5] or 0) + (r[6] or 0)) / 2 and 1)
            or (rank < (r[6] or 0) and 2) or 3
        local can = math.huge
        local mats = r[10] or {}
        for i = 1, #mats, 2 do can = math.min(can, math.floor((char.bags[mats[i]] or 0) / mats[i + 1])) end
        return { recipeID = id, name = spellName(id), learned = (p and p.known[id]) and true or false,
                 relativeDifficulty = difficulty, numAvailable = can == math.huge and 0 or can, icon = 136243,
                 craftable = true, disabled = false, favorite = false, numSkillUps = r[7] or 1,
                 skillLineAbilityID = id, categoryID = 1, isRecraft = false, hyperlink = nil }
    end
    local trade = ns("C_TradeSkillUI")
    trade("IsTradeSkillReady", function() return state.trade ~= nil and state.tradeReady ~= false end)
    trade("IsTradeSkillLinked", function() return false end)
    trade("IsTradeSkillGuild", function() return false end)
    trade("IsNPCCrafting", function() return false end)
    -- Forever has no expansion tiers: the child profession is "none" and the addon reads
    -- ProfessionsFrame.professionInfo instead (Professions.lua, ReadOpen).
    trade("GetChildProfessionInfo", function() return { professionID = 0 } end)
    trade("GetBaseProfessionInfo", function()
        error("AddOn tried to call the protected function 'C_TradeSkillUI.GetBaseProfessionInfo()'", 2)
    end)
    trade("GetRecipeInfo", recipeInfo)
    C.recipeInfo = recipeInfo
    trade("GetAllRecipeIDs", function()
        local out = {}
        for _, r in ipairs(state.trade and C.recipes[state.trade] or {}) do out[#out + 1] = r[1] end
        return out
    end)
    trade("GetEnchantItems", function() return {} end)
    trade("CraftRecipe", function(id, n)
        state.crafted = state.crafted or {}
        table.insert(state.crafted, { spell = id, n = n or 1 })
    end)
    trade("CraftEnchant", function(id, n, _, location)
        state.crafted = state.crafted or {}
        table.insert(state.crafted, { spell = id, n = n or 1, location = location })
    end)
    trade("CloseTradeSkill", function() C:closeProfession() end)
    const("Professions", { InLocalCraftingMode = function() return state.trade ~= nil end })

    -- -----------------------------------------------------------------------
    -- Trainers
    -- -----------------------------------------------------------------------
    local function services()
        local t = state.trainer
        if not t then return {} end
        local out = {}
        for _, svc in ipairs(t.services) do
            if t.filters[svc.kind] then out[#out + 1] = svc end
        end
        return out
    end
    fn("GetNumTrainerServices", function() return #services() end)
    fn("GetTrainerServiceInfo", function(i)
        local svc = services()[i]
        if not svc then return nil end
        return svc.name, svc.kind, 136243, 1
    end)
    fn("GetTrainerServiceItemLink", function(i)
        local svc = services()[i]
        if not (svc and svc.item and svc.item > 0) then return nil end
        return itemLink(svc.item)
    end)
    fn("GetTrainerServiceSkillReq", function(i)
        local svc = services()[i]
        if not svc then return nil end
        local t = state.trainer
        local p = char.profs[t.prof]
        return PROF_NAMES[t.prof], svc.rank, (p and p.rank or 0) >= svc.rank
    end)
    fn("GetTrainerServiceCost", function(i)
        local svc = services()[i]
        return svc and svc.cost or 0, 0, 0
    end)
    fn("GetTrainerServiceNumAbilityReq", function() return 0 end)
    fn("GetTrainerServiceAbilityReq", function() return nil end)
    fn("GetTrainerServiceLevelReq", function() return 1 end)
    fn("GetTrainerServiceTypeFilter", function(kind) return state.trainer and state.trainer.filters[kind] or false end)
    fn("SetTrainerServiceTypeFilter", function(kind, on)
        if not state.trainer then return end
        state.trainer.filters[kind] = on and true or false
        C:fire("TRAINER_UPDATE")
    end)
    fn("BuyTrainerService", function(i)
        local svc = services()[i]
        if not svc or svc.kind ~= "available" or char.money < svc.cost then return end
        char.money = char.money - svc.cost
        svc.kind = "used"
        local p = char.profs[state.trainer.prof]
        if p then p.known[svc.spell] = true end
        C:fire("PLAYER_MONEY")
        C:fire("NEW_RECIPE_LEARNED", svc.spell)
        C:fire("TRAINER_UPDATE")
    end)
    fn("CloseTrainer", function() C:closeTrainer() end)

    -- -----------------------------------------------------------------------
    -- Merchants and the auction house
    -- -----------------------------------------------------------------------
    fn("GetMerchantNumItems", function() return state.merchant and #state.merchant or 0 end)
    fn("GetMerchantItemID", function(i) local m = state.merchant and state.merchant[i] return m and m.id or nil end)
    fn("GetMerchantItemMaxStack", function(i)
        local m = state.merchant and state.merchant[i]
        local d = m and itemData(m.id)
        return d and d[3] or 20
    end)
    fn("BuyMerchantItem", function(i, n)
        local m = state.merchant and state.merchant[i]
        if not m then return end
        n = n or 1
        local cost = m.price * n
        if char.money < cost then return end
        char.money = char.money - cost
        C:give(m.id, n * (m.stack or 1))
        state.bought = state.bought or {}
        table.insert(state.bought, { id = m.id, n = n * (m.stack or 1) })
        C.pendingBagEvent = true
    end)
    local merchant = ns("C_MerchantFrame")
    merchant("GetItemInfo", function(i)
        local m = state.merchant and state.merchant[i]
        if not m then return nil end
        return { name = itemName(m.id), texture = 134400, price = m.price, stackCount = m.stack or 1,
                 numAvailable = m.limited or -1, isPurchasable = true, isUsable = true, hasExtendedCost = false }
    end)
    merchant("GetNumItems", function() return state.merchant and #state.merchant or 0 end)

    local ah = ns("C_AuctionHouse")
    ah("ReplicateItems", function()
        state.replicateAsked = (state.replicateAsked or 0) + 1
        if state.auction then C:timer(0.5, function() C:fire("REPLICATE_ITEM_LIST_UPDATE") end) end
    end)
    ah("GetNumReplicateItems", function() return state.replicate and #state.replicate or 0 end)
    ah("GetReplicateItemInfo", function(index)
        local row = state.replicate and state.replicate[index + 1]
        if not row then return nil end
        -- name, texture, count, qualityID, usable, level, levelType, minBid, minIncrement, buyoutPrice,
        -- bidAmount, highBidder, bidderFullName, owner, ownerFullName, saleStatus, itemID, hasAllInfo
        return itemName(row[1]), 134400, row[3], 1, true, 1, "", row[2] * row[3], 0, row[2] * row[3], 0, nil, nil,
            "Seller", nil, 0, row[1], true
    end)
    ah("ConfirmCommoditiesPurchase", function() end)
    ah("PlaceBid", function() end)
    fn("PlaceAuctionBid", function() end)
    fn("GetAuctionItemInfo", function() return nil end)

    -- -----------------------------------------------------------------------
    -- Blizzard UI the addon talks to
    -- -----------------------------------------------------------------------
    fn("StaticPopup_Show", function(which, text1, text2, data)
        local info = G.StaticPopupDialogs[which]
        if not info then return nil end
        local dialog = C.widgets.CreateFrame("Frame", nil, G.UIParent)
        dialog.which, dialog.data, dialog.text1, dialog.text2 = which, data, text1, text2
        C:quiet(function()
            dialog.text = dialog:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
            dialog.text:SetText((info.text or ""):format(text1, text2))
        end)
        C.popups[#C.popups + 1] = dialog
        if info.OnShow then C:safecall("StaticPopup OnShow", info.OnShow, dialog, data) end
        return dialog
    end)
    fn("StaticPopup_Hide", function(which)
        for i = #C.popups, 1, -1 do
            if C.popups[i].which == which then
                C.popups[i]:Hide()
                table.remove(C.popups, i)
            end
        end
    end)
    fn("StaticPopup_Visible", function(which)
        for _, d in ipairs(C.popups) do if d.which == which then return which, d end end
        return nil
    end)

    -- The Options window (Settings) and its panel
    local nextCategory = 0
    const("Settings", {
        RegisterCanvasLayoutCategory = function(frame, name)
            api["Settings.RegisterCanvasLayoutCategory"] = (api["Settings.RegisterCanvasLayoutCategory"] or 0) + 1
            nextCategory = nextCategory + 1
            local id = nextCategory
            local category = { ID = id, name = name, frame = frame, GetID = function(self) return self.ID end,
                               GetName = function(self) return self.name end }
            C.settingsCategories = C.settingsCategories or {}
            C.settingsCategories[id] = category
            if frame and frame.Hide then frame:Hide() end        -- a panel shows only when its category opens
            return category, { GetID = function() return id end }
        end,
        RegisterCanvasLayoutSubcategory = function(parent, frame, name)
            nextCategory = nextCategory + 1
            local id = nextCategory
            local category = { ID = id, name = name, frame = frame, parent = parent,
                               GetID = function(self) return self.ID end }
            C.settingsCategories = C.settingsCategories or {}
            C.settingsCategories[id] = category
            return category
        end,
        RegisterAddOnCategory = function(category)
            api["Settings.RegisterAddOnCategory"] = (api["Settings.RegisterAddOnCategory"] or 0) + 1
            category.registered = true
        end,
        OpenToCategory = function(id)
            api["Settings.OpenToCategory"] = (api["Settings.OpenToCategory"] or 0) + 1
            local category = C.settingsCategories and C.settingsCategories[id]
            if not category then return false end
            state.settingsCategory = id
            G.SettingsPanel:Show()
            if category.frame then
                category.frame:SetParent(G.SettingsPanel)
                category.frame:Show()
            end
            return true
        end,
    })
    local panel = C.widgets.CreateFrame("Frame", "SettingsPanel", G.UIParent)
    panel:SetSize(920, 724)
    panel:SetPoint("CENTER")
    panel:Hide()
    panel.Close = function(self) self:Hide() end
    panel.Open = function(self) self:Show() end
    panel:SetScript("OnHide", function()
        local category = C.settingsCategories and C.settingsCategories[state.settingsCategory or 0]
        if category and category.frame then category.frame:Hide() end
    end)

    -- Context menus: the generator runs at once against a description that records what it was given
    -- (C.menus[n] = { owner, items = { { kind, text, ... } } }); C:menuClick(text) presses an entry.
    local function describe(items)
        local d = {}
        local function element(e)
            items[#items + 1] = e
            local el = {}
            function el:SetEnabled(on) e.enabled = (type(on) == "function") and on() or on return self end
            function el:SetTooltip(f) e.tooltip = f return self end
            function el:SetResponse() return self end
            function el:AddInitializer(f) e.initializer = f return self end
            function el:SetTitleAndTextTooltip(title, text) e.tipTitle, e.tipText = title, text return self end
            function el:SetData(data) e.data = data return self end
            function el:IsEnabled() return e.enabled ~= false end
            e.children = {}
            local sub = describe(e.children)
            for k, v in pairs(sub) do if el[k] == nil then el[k] = v end end
            return el
        end
        function d:CreateTitle(text) return element({ kind = "title", text = text }) end
        function d:CreateButton(text, onClick, data) return element({ kind = "button", text = text, onClick = onClick, data = data }) end
        function d:CreateCheckbox(text, isSelected, setSelected, data)
            return element({ kind = "checkbox", text = text, isSelected = isSelected, onClick = setSelected, data = data })
        end
        function d:CreateRadio(text, isSelected, setSelected, data)
            return element({ kind = "radio", text = text, isSelected = isSelected, onClick = setSelected, data = data })
        end
        function d:CreateDivider() return element({ kind = "divider" }) end
        function d:CreateSpacer() return element({ kind = "spacer" }) end
        function d:QueueDivider() return element({ kind = "divider" }) end
        function d:QueueTitle(text) return element({ kind = "title", text = text }) end
        function d:CreateTemplate(template) return element({ kind = "template", template = template }) end
        function d:SetTag(tag) items.tag = tag end
        function d:SetScrollMode() end
        function d:SetMinimumWidth() end
        function d:SetGridMode() end
        function d:AddInitializer() end
        return d
    end
    const("MenuUtil", {
        CreateContextMenu = function(owner, generator)
            api["MenuUtil.CreateContextMenu"] = (api["MenuUtil.CreateContextMenu"] or 0) + 1
            local menu = { owner = owner, items = {} }
            C.menus[#C.menus + 1] = menu
            generator(owner, describe(menu.items))
            return menu
        end,
        CreateButton = function(text, onClick) return { kind = "button", text = text, onClick = onClick } end,
    })
    const("ScrollUtil", {
        -- Blizzard's list calls these each time it (re)fills a row: callback(owner, row, node). The fake
        -- recipe list below does the same (C:fillRecipeList).
        AddInitializedFrameCallback = function(box, callback, owner)
            api["ScrollUtil.AddInitializedFrameCallback"] = (api["ScrollUtil.AddInitializedFrameCallback"] or 0) + 1
            C.scrollCallbacks = C.scrollCallbacks or {}
            table.insert(C.scrollCallbacks, { box = box, callback = callback, owner = owner })
        end,
        AddAcquiredFrameCallback = function() end,
    })
    local postCalls = {}
    const("TooltipDataProcessor", {
        AddTooltipPostCall = function(kind, callback)
            postCalls[kind] = postCalls[kind] or {}
            table.insert(postCalls[kind], callback)
        end,
    })
    C.tooltipPostCall = function(tooltip, kind, data)
        local key = G.Enum.TooltipDataType[kind]
        for _, callback in ipairs(postCalls[key] or {}) do
            C:safecall("tooltip post call", callback, tooltip, data)
        end
    end
    const("AddonCompartmentFrame", {
        registeredAddons = {},
        RegisterAddon = function(self, info) table.insert(self.registeredAddons, info) end,
        UpdateDisplay = function() end,
    })
    -- frames that exist only while their window is open are made by the scenario helpers below
end

-- ---------------------------------------------------------------------------
-- Bags as slots
-- ---------------------------------------------------------------------------
function Client:bagLayout()
    local C = self
    local sig, ids = {}, {}
    for id, n in pairs(C.char.bags) do ids[#ids + 1] = id; sig[#sig + 1] = id .. ":" .. n end
    table.sort(ids)
    table.sort(sig)
    sig = table.concat(sig, ",")
    if C.bagSig == sig then return C.bagSlots end
    local SW = rawget(C.G, "ProjectIncome")
    local data = SW and SW.Data and SW.Data.items or {}
    local bags, bag, slot = { [0] = {} }, 0, 0
    local function size(b) return b == 0 and 16 or 18 end
    for _, id in ipairs(ids) do
        local left, stack = C.char.bags[id], (data[id] and data[id][3]) or 20
        while left > 0 and bag <= 4 do
            slot = slot + 1
            if slot > size(bag) then
                bag, slot = bag + 1, 1
                bags[bag] = {}
                if bag > 4 then break end
            end
            local n = math.min(left, math.max(1, stack))
            bags[bag][slot] = { id = id, n = n }
            left = left - n
        end
    end
    C.bagSig, C.bagSlots = sig, bags
    return bags
end

-- ---------------------------------------------------------------------------
-- Scenarios: the windows the player opens
-- ---------------------------------------------------------------------------
-- Blizzard_Professions is loaded on demand, so ProfessionsFrame does not exist before the first profession
-- window. Only what the addon touches is here: professionInfo, the side tabs and RefreshRightTabs, and a
-- CraftingPage with a recipe list (rows with a Label and a Count, as UI/RecipeMarks.lua reads them), a
-- schematic form and the Create-All box. None of it counts as the addon's work (C:quiet).
local function buildProfessionsFrame(C)
    local G = C.G
    local f = C.widgets.CreateFrame("Frame", "ProfessionsFrame", G.UIParent)
    f:SetSize(942, 658)
    f:SetPoint("TOPLEFT", G.UIParent, "TOPLEFT", 16, -116)
    f:Hide()
    f.TitleContainer = C.widgets.CreateFrame("Frame", nil, f)
    f.CloseButton = C.widgets.CreateFrame("Button", nil, f, "UIPanelCloseButton")
    f.CloseButton:SetPoint("TOPRIGHT")
    f.rightProfessionTabs = {}
    f.RefreshRightTabs = function(self)
        local n = 0
        for id in pairs(C.char.profs) do
            n = n + 1
            local tab = self.rightProfessionTabs[n]
            if not tab then
                tab = C.widgets.CreateFrame("CheckButton", nil, self, "ProfessionsFrameRightTabTemplateWrapper")
                self.rightProfessionTabs[n] = tab
                if n == 1 then tab:SetPoint("TOPLEFT", self, "TOPRIGHT", 0, -60)
                else tab:SetPoint("TOPLEFT", self.rightProfessionTabs[n - 1], "BOTTOMLEFT", 0, -2) end
            end
            tab.professionID = id
            tab:Show()
        end
        for i = n + 1, #self.rightProfessionTabs do self.rightProfessionTabs[i]:Hide() end
    end
    local page = C.widgets.CreateFrame("Frame", nil, f)
    page:SetAllPoints(f)
    f.CraftingPage = page
    local list = C.widgets.CreateFrame("Frame", nil, page)
    list:SetPoint("TOPLEFT", 5, -72)
    list:SetSize(274, 580)
    local box = C.widgets.CreateFrame("Frame", nil, list)
    box:SetAllPoints(list)
    box.rows = {}
    box.ForEachFrame = function(self, fn)
        for _, row in ipairs(self.rows) do
            if row:IsShown() then fn(row, row.node) end
        end
    end
    list.ScrollBox = box
    list.SelectRecipe = function(self, info, scroll)
        if not (info and info.learned) then return nil end
        page.selected = info
        return { GetData = function() return { recipeInfo = info } end }
    end
    page.RecipeList = list
    page.SelectRecipe = function(self, info) self.selected = info end
    local form = C.widgets.CreateFrame("Frame", nil, page)
    form:SetPoint("TOPLEFT", list, "TOPRIGHT", 2, 0)
    form:SetSize(655, 553)
    form.Background = form:CreateTexture(nil, "BACKGROUND")
    form.Background:SetAtlas("Professions-Recipe-Background-" .. "Tailoring")
    form.GetRecipeInfo = function() return page.selected end
    page.SchematicForm = form
    local input = C.widgets.CreateFrame("EditBox", nil, page)
    input:SetSize(50, 20)
    input.SetValue = function(self, v) self.value = v; C.widgets.EditSet(self, tostring(v), false) end
    input.GetValue = function(self) return self.value or 1 end
    page.CreateMultipleInputBox = input
    page.CreateButton = C.widgets.CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    page.CreateAllButton = C.widgets.CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    f:SetScript("OnHide", function() if C.state.trade then C:closeProfession(true) end end)
    return f
end

--- (Re)fill the recipe list of the open profession window, as Blizzard does when its data changes: one
--- row per recipe the character knows (at most 60, highest skill first), then every callback an addon
--- registered with ScrollUtil.AddInitializedFrameCallback, once per row. Returns the number of rows.
function Client:fillRecipeList()
    local C = self
    local f = rawget(C.G, "ProfessionsFrame")
    local id = C.state.trade
    local p = id and C.char.profs[id]
    if not (f and p) then return 0 end
    local box = f.CraftingPage.RecipeList.ScrollBox
    local known = {}
    for _, r in ipairs(C.recipes[id] or {}) do
        if p.known[r[1]] then known[#known + 1] = r end
    end
    table.sort(known, function(a, b)
        if (a[5] or 0) ~= (b[5] or 0) then return (a[5] or 0) > (b[5] or 0) end
        return a[1] < b[1]
    end)
    local n = math.min(#known, 60)
    C:quiet(function()
        for i = 1, n do
            local row = box.rows[i]
            if not row then
                row = C.widgets.CreateFrame("Button", nil, box)
                row:SetSize(270, 20)
                row:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -20 * (i - 1))
                row.Label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
                row.Label:SetPoint("LEFT", row, "LEFT", 4, 0)
                row.Count = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
                row.Count:SetPoint("LEFT", row.Label, "RIGHT", 0, 0)
                box.rows[i] = row
            end
            local spell = known[i][1]
            local info = C.recipeInfo(spell)
            row.node = { GetData = function() return { recipeInfo = info } end }
            row.Label:SetText(info.name or ("Recipe " .. spell))
            row.Count:SetText((" [%d] "):format(info.numAvailable))
            row.Count:SetShown(info.numAvailable > 0)
            row:Show()
        end
        for i = n + 1, #box.rows do box.rows[i]:Hide() end
    end)
    for i = 1, n do
        for _, cb in ipairs(C.scrollCallbacks or {}) do
            if cb.box == box then
                C:safecall("recipe list row callback", cb.callback, cb.owner, box.rows[i], box.rows[i].node)
            end
        end
    end
    return n
end

--- Open the character's own profession window. `ready` = false leaves the data "not ready" (the addon
--- retries); set C.state.tradeReady = true and fire TRADE_SKILL_LIST_UPDATE to deliver it.
function Client:openProfession(id, ready)
    local C = self
    local p = C.char.profs[id]
    if not p then error("wowstub: the character does not have profession " .. tostring(id)) end
    local f = rawget(C.G, "ProfessionsFrame") or C:quiet(buildProfessionsFrame, C)
    C.state.trade, C.state.tradeReady = id, ready ~= false
    f.professionInfo = { professionID = id, professionName = p.name, skillLevel = p.rank, maxSkillLevel = p.max,
                         skillModifier = 0, isPrimaryProfession = true, parentProfessionID = nil,
                         parentProfessionName = nil, expansionName = "" }
    f.CraftingPage.selected = nil
    f:RefreshRightTabs()
    C.G.ShowUIPanel(f)
    C:fire("TRADE_SKILL_SHOW")
    C:fire("TRADE_SKILL_DATA_SOURCE_CHANGED")
    C:burst(C.fillRecipeList, C)
    C:fire("TRADE_SKILL_LIST_UPDATE")
    return f
end

function Client:closeProfession(fromHide)
    local C = self
    if not C.state.trade then return end
    C.state.trade = nil
    local f = rawget(C.G, "ProfessionsFrame")
    if f and not fromHide then f:Hide() end
    C:fire("TRADE_SKILL_CLOSE")
end

--- A profession trainer: everything the data says a trainer teaches for `prof`, coloured for this
--- character. Filters start as the game's: available and unavailable on, already-known off.
function Client:openTrainer(prof, name)
    local C = self
    local p = C.char.profs[prof]
    local svc = {}
    for _, r in ipairs(C.recipes[prof] or {}) do
        if r[8] == "t" or (type(r[8]) == "string" and r[8]:sub(1, 2) == "s:") then
            local rank = (r[4] and r[4] > 0 and r[4]) or C.trainerRanks[r[1]] or math.max(1, (r[5] or 1) - 25)
            local kind = (p and p.known[r[1]]) and "used" or ((p and p.rank >= rank) and "available" or "unavailable")
            svc[#svc + 1] = { spell = r[1], name = C.spellNames[r[1]] or ("Recipe " .. r[1]), item = r[2], rank = rank,
                              kind = kind, cost = 100 + rank * 20 }
        end
    end
    table.sort(svc, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.spell < b.spell end)
    C.state.trainer = { prof = prof, services = svc, filters = { available = true, unavailable = true, used = false } }
    C.state.npc = name or "Stub the Trainer"
    if not rawget(C.G, "ClassTrainerFrame") then
        local f = C.widgets.CreateFrame("Frame", "ClassTrainerFrame", C.G.UIParent)
        f:SetSize(338, 424)
        f:SetPoint("TOPLEFT", 16, -116)
        rawset(C.G, "ClassTrainerFrame_Update", function() C.trainerRedraws = (C.trainerRedraws or 0) + 1 end)
    end
    C.G.ClassTrainerFrame:Show()
    C:fire("TRAINER_SHOW")
    C:fire("TRAINER_UPDATE")
    return svc
end

function Client:closeTrainer()
    local C = self
    if not C.state.trainer then return end
    C.state.trainer, C.state.npc = nil, nil
    if rawget(C.G, "ClassTrainerFrame") then C.G.ClassTrainerFrame:Hide() end
    C:fire("TRAINER_CLOSED")
end

--- A merchant: items = { { id = 2320, price = 10, stack = 1, limited = nil }, ... } (price per purchase).
function Client:openMerchant(items, name)
    local C = self
    C.state.merchant, C.state.npc = items, name or "Stub the Merchant"
    if not rawget(C.G, "MerchantFrame") then
        local f = C.widgets.CreateFrame("Frame", "MerchantFrame", C.G.UIParent)
        f:SetSize(336, 444)
        f:SetPoint("TOPLEFT", 16, -116)
    end
    C.G.MerchantFrame:Show()
    C:fire("MERCHANT_SHOW")
end

function Client:closeMerchant()
    local C = self
    if not C.state.merchant then return end
    C.state.merchant, C.state.npc = nil, nil
    C.G.MerchantFrame:Hide()
    C:fire("MERCHANT_CLOSED")
end

--- The auction house. `listings` = { { itemID, unitPrice, count }, ... } is what a full scan
--- (C_AuctionHouse.ReplicateItems) will read; by default one listing per item of the market snapshot.
function Client:openAuctionHouse(listings)
    local C = self
    if not listings then
        listings = {}
        local ids = {}
        for id in pairs(C.marketItems or {}) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local e = C.marketItems[id]
            listings[#listings + 1] = { id, e[1], 1 }
            listings[#listings + 1] = { id, e[2], math.max(1, math.min(200, e[3])) }
        end
    end
    C.state.auction, C.state.replicate = true, listings
    if not rawget(C.G, "AuctionHouseFrame") then
        local f = C.widgets.CreateFrame("Frame", "AuctionHouseFrame", C.G.UIParent)
        f:SetSize(800, 538)
        f:SetPoint("TOPLEFT", 16, -116)
    end
    C.G.AuctionHouseFrame:Show()
    C:fire("AUCTION_HOUSE_SHOW")
end

function Client:closeAuctionHouse()
    local C = self
    if not C.state.auction then return end
    C.state.auction = false
    C.G.AuctionHouseFrame:Hide()
    C:fire("AUCTION_HOUSE_CLOSED")
end

function Client:openBank()
    self.state.bank = true
    self:fire("BANKFRAME_OPENED")
end

function Client:closeBank()
    self.state.bank = false
    self:fire("BANKFRAME_CLOSED")
end

--- Press the entry of the last context menu whose text contains `text` (plain). True when one was found.
function Client:menuClick(text)
    local C = self
    local menu = C.menus[#C.menus]
    if not menu then return false end
    local function search(items)
        for _, e in ipairs(items) do
            if e.text and tostring(e.text):find(text, 1, true) and e.onClick then
                C:safecall("menu " .. text, e.onClick, e.data)
                return true
            end
            if e.children and search(e.children) then return true end
        end
        return false
    end
    return search(menu.items)
end

--- Answer a StaticPopup: accept (default) or cancel the newest one of that name.
function Client:popup(which, accept)
    local C = self
    for i = #C.popups, 1, -1 do
        local d = C.popups[i]
        if d.which == which then
            table.remove(C.popups, i)
            local info = C.G.StaticPopupDialogs[which]
            local handler = (accept == false) and info.OnCancel or info.OnAccept
            if handler then C:safecall("StaticPopup " .. which, handler, d, d.data) end
            d:Hide()
            return true
        end
    end
    return false
end

end
