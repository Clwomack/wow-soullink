-- Project Income - special trainers, and map pins to any NPC the guide names.
-- Special trainers: recipes WoW: Forever teaches only at one NPC, not at the profession trainers.
-- Map pins: coordinates come from Questie's database (LibQuestieDB + Questie's ZoneDB), so nothing here
-- guesses a location; without Questie the guide still names the NPC and place.
local ADDON, SW = ...
local S = {}
SW.Special = S

local function Faction()
    return UnitFactionGroup and UnitFactionGroup("player") or "Alliance"
end

-- Who, where, and anything to do first. Sources: warcraft.wiki.gg (Odd Child), kovarel.com,
-- Profession Planner's notes, Nov 2026.
S.NPCS = {
    -- Quest-gated: the quests come first (IDs, items and levels from QuestieDB; rewards from Wowhead).
    discolored = {
        Alliance = { who = "Odd Child", where = "the barn in Moonbrook, Westfall",
            unlock = "She only teaches these after her two quests (level 10, Alchemy learned).",
            quests = {
                { id = 92109, name = "My First Alchemy Set", level = 10,
                  need = "bring 5 Empty Vial, 5 Peacebloom, 5 Silverleaf",
                  items = { { 3371, 5 }, { 2447, 5 }, { 765, 5 } } },
                { id = 92110, name = "My First Real Potion", level = 10, need = "bring 3 Murloc Eye",
                  items = { { 730, 3 } },
                  note = "Murloc Eyes drop from Bluegill Raiders and Vile Fin murlocs. Rewards Recipe: Minor Discolored Healing Potion." },
            } },
        Horde = { who = "Apothecary Renferrel", where = "The Sepulcher, Silverpine Forest",
            unlock = "The Horde version of the Odd Child's quests is Wild Eyes, after Wild Hearts and Return to Quinn.",
            quests = {
                { id = 429, name = "Wild Hearts", level = 10, need = "bring 6 Discolored Worg Heart",
                  items = { { 3164, 6 } } },
                { id = 430, name = "Return to Quinn", level = 10, need = "take Quinn's potion to Quinn Yorick" },
                { id = 91920, name = "Wild Eyes", level = 10, need = "bring 3 Murloc Eye", items = { { 730, 3 } } },
            } },
    },
}

-- [recipe spell] = { npc, learn = the skill that NPC asks for }
S.SPELLS = {
    [1244645] = { npc = "discolored", learn = 85 },    -- Lesser Discolored Healing Potion
    [1244646] = { npc = "discolored", learn = 135 },   -- Discolored Healing Potion
    [1244647] = { npc = "discolored", learn = 175 },   -- Greater Discolored Healing Potion
    [1244648] = { npc = "discolored", learn = 230 },   -- Superior Discolored Healing Potion
}

-- Special trainers, books and quests for the Trainers tab: everything you can't get from an ordinary
-- profession trainer. Positions from QuestieDB (Forever data); facts from Wowhead / Warcraft Wiki / guides.
-- kind: "quest" = a quest gives it (or unlocks the NPC), "book" = a book you buy and read, "trainer".
S.TRAINERS = {
    { prof = 171, who = "Odd Child", f = "A", kind = "quest", quests = "discolored",
      what = "Discolored Healing Potions, after her two quests", where = "Moonbrook barn, Westfall",
      m = 1436, x = 42.8, y = 72.8 },
    { prof = 171, who = "Apothecary Renferrel", f = "H", kind = "quest", quests = "discolored",
      what = "Discolored Healing Potions, after his quest chain", where = "The Sepulcher, Silverpine Forest",
      m = 1421, x = 42.8, y = 40.9 },
    { prof = 171, who = "Master Mycologist Shurome", f = "AH", kind = "trainer",
      what = "Artisan Alchemy (new in Forever, both factions)", where = "Emerald Sanctuary, Felwood",
      m = 1448, x = 51.5, y = 82.0 },
    { prof = 129, who = "Deneb Walker", f = "A", kind = "book",
      what = "Expert First Aid - Under Wraps (book, First Aid 125) and bandage manuals",
      where = "Stromgarde Keep, Arathi Highlands", m = 1417, x = 27.0, y = 58.8 },
    { prof = 129, who = "Balai Lok'Wein", f = "H", kind = "book",
      what = "Expert First Aid - Under Wraps (book, First Aid 125) and bandage manuals",
      where = "Brackenwall Village, Dustwallow Marsh", m = 1445, x = 36.5, y = 30.4 },
    { prof = 129, who = "Doctor Gustaf VanHowzen", f = "A", kind = "quest",
      what = "Artisan First Aid: the Triage quest (level 35, First Aid 225)",
      where = "Theramore Isle, Dustwallow Marsh", m = 1445, x = 67.8, y = 49.0 },
    { prof = 129, who = "Doctor Gregory Victor", f = "H", kind = "quest",
      what = "Artisan First Aid: the Triage quest (level 35, First Aid 225)",
      where = "Hammerfall, Arathi Highlands", m = 1417, x = 73.4, y = 36.9 },
    { prof = 185, who = "Shandrina", f = "A", kind = "book",
      what = "Expert Cookbook (1 gold, Cooking 125) - no trainer teaches Expert Cooking",
      where = "Silverwind Refuge, Ashenvale", m = 1440, x = 49.5, y = 67.1 },
    { prof = 185, who = "Wulan", f = "H", kind = "book",
      what = "Expert Cookbook (1 gold, Cooking 125) - no trainer teaches Expert Cooking",
      where = "Shadowprey Village, Desolace", m = 1443, x = 26.2, y = 69.7 },
    { prof = 185, who = "Dirge Quikcleave", f = "AH", kind = "quest",
      what = "Artisan Cooking: turn in the Artisan quest here", where = "Gadgetzan, Tanaris",
      m = 1446, x = 52.6, y = 28.1 },
}

-- A faction's quests for a quest-gated NPC group, annotated with live done/not done.
function S.QuestsFor(key, faction)
    local npc = S.NPCS[key] and S.NPCS[key][faction or Faction()]
    if not (npc and npc.quests) then return nil end
    local out = { unlock = npc.unlock, quests = {}, unlocked = true, who = npc.who, where = npc.where }
    for _, q in ipairs(npc.quests) do
        local done = S.QuestDone(q.id)
        if not done then out.unlocked = false end
        out.quests[#out.quests + 1] = setmetatable({ done = done }, { __index = q })
    end
    return out
end

-- Rank trainers Forever added on top of the Classic ones (both factions).
S.EXTRA_RANK = {
    [171] = { Artisan = { who = "Master Mycologist Shurome", where = "Emerald Sanctuary, Felwood" } },
}

local function QuestDone(id)
    return (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(id)) or false
end
S.QuestDone = QuestDone

-- { who, where, note, learn, unlock, quests = { {id, name, level, need, items, note, done} }, unlocked }
-- for a recipe only a special NPC teaches, or nil. `done` is live: the game's own quest-completed flag.
function S.For(spell)
    local e = spell and S.SPELLS[spell]
    if not e then return nil end
    local npc = S.NPCS[e.npc] and S.NPCS[e.npc][Faction()]
    if not npc then return nil end
    local out = { who = npc.who, where = npc.where, note = npc.note, learn = e.learn, unlock = npc.unlock,
                  key = e.npc, unlocked = true }
    if npc.quests then
        out.quests = {}
        for _, q in ipairs(npc.quests) do
            local done = QuestDone(q.id)
            if not done then out.unlocked = false end
            out.quests[#out.quests + 1] = setmetatable({ done = done }, { __index = q })
        end
    end
    return out
end

-- The quests still to do, in one line: "My First Alchemy Set (bring ...), then My First Real Potion (...)".
function S.QuestLine(sp)
    local parts = {}
    for _, q in ipairs(sp and sp.quests or {}) do
        if not q.done then parts[#parts + 1] = ("%s (%s)"):format(q.name, q.need or "") end
    end
    return #parts > 0 and table.concat(parts, ", then ") or nil
end

-- Items the unfinished quests still need, for the shopping list: { {itemID, count}, ... }
function S.QuestItems(sp)
    local out = {}
    for _, q in ipairs(sp and sp.quests or {}) do
        if not q.done then
            for _, it in ipairs(q.items or {}) do out[#out + 1] = it end
        end
    end
    return out
end

-- The skill the special NPC asks for (a trainer visit Project Income recorded still wins).
function S.LearnRank(spell)
    local e = spell and S.SPELLS[spell]
    return e and e.learn or nil
end

-- { who, where } of the NPC who teaches `tier` of `prof` for this faction, or nil (books/quests have no NPC).
function S.RankTrainer(prof, tier)
    local byTier = SW.Data.trainerHints and SW.Data.trainerHints[prof]
    local e = byTier and byTier[tier] and byTier[tier][Faction()]
    if e and e.who then return { who = e.who, where = e.where } end
end

function S.ExtraRankTrainer(prof, tier)
    local e = S.EXTRA_RANK[prof]
    return e and e[tier]
end

-- ---------------------------------------------------------------------------
-- Map pins
-- ---------------------------------------------------------------------------
local P = {}
SW.Pins = P
local found = {}

local function NpcDB()
    local lib = _G.LibQuestieDB
    return (lib and lib.Npc) or _G.NpcDB
end

local function ZoneDB()
    if QuestieLoader and QuestieLoader.ImportModule then
        local ok, z = pcall(QuestieLoader.ImportModule, QuestieLoader, "ZoneDB")
        if ok then return z end
    end
end

-- uiMapID, x, y (0-1) of where `name` stands, preferring one friendly to you; or nil, reason.
function P.Find(name)
    local hit = found[name]
    if hit then return hit[1], hit[2], hit[3] end
    local db, zdb = NpcDB(), ZoneDB()
    if not (db and db.IdsByName and db.spawns) then return nil, "Questie isn't loaded" end
    if not (zdb and zdb.GetUiMapIdByAreaId) then return nil, "Questie's zone data isn't ready" end
    local ok, ids = pcall(db.IdsByName, name)
    if not ok or not ids or #ids == 0 then return nil, "not in Questie's database" end
    local mine = Faction() == "Horde" and "H" or "A"
    for pass = 1, 2 do
        for _, id in ipairs(ids) do
            local friendly = db.friendlyToFaction and db.friendlyToFaction(id)
            if pass == 2 or not friendly or tostring(friendly):find(mine, 1, true) then
                local spawns = db.spawns(id)
                if spawns then
                    local main = db.zoneID and db.zoneID(id)
                    local zones = {}
                    if main and spawns[main] then zones[1] = main end
                    for areaId in pairs(spawns) do
                        if areaId ~= main then zones[#zones + 1] = areaId end
                    end
                    for _, areaId in ipairs(zones) do
                        local c = spawns[areaId] and spawns[areaId][1]
                        local okMap, map = pcall(zdb.GetUiMapIdByAreaId, zdb, areaId)
                        if okMap and map and map > 0 and c and c[1] and c[2] and c[1] >= 0 and c[2] >= 0 then
                            found[name] = { map, c[1] / 100, c[2] / 100 }
                            return map, c[1] / 100, c[2] / 100
                        end
                    end
                end
            end
        end
    end
    return nil, "no spawn point known"
end

-- Put the game's own map pin on `name`, track it, and open the map there.
function P.Drop(name, where)
    local map, x, y = P.Find(name)
    if not map then
        SW.msg("no map pin for |cffffd100%s|r (%s)%s", name, tostring(x or "?"),
            where and (" - it's in " .. where) or "")
        return false
    end
    return P.DropAt(map, x, y, name)
end

-- The same, for a position we already have (x, y as 0-1, or as 0-100 when above 1).
function P.DropAt(map, x, y, name)
    if x > 1 or y > 1 then x, y = x / 100, y / 100 end
    local info = C_Map.GetMapInfo and C_Map.GetMapInfo(map)
    local zone = info and info.name or "?"
    if (C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(map)) or not UiMapPoint then
        SW.msg("|cffffd100%s|r: %s %.1f, %.1f (this map can't hold a pin)", name, zone, x * 100, y * 100)
        return false
    end
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(map, x, y))
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    end
    SW.msg("map pin: |cffffd100%s|r - %s (%.1f, %.1f)", name, zone, x * 100, y * 100)
    if OpenWorldMap then pcall(OpenWorldMap, map) end
    return true
end

-- Questie builds its NPC name index on the first name lookup: one pass over every NPC. Build it in the
-- background a little after login, so the first click on a pin doesn't stall the game.
SW.Listen("LOGIN", function()
    if not (C_Timer and C_Timer.After) then return end
    C_Timer.After(20, function()
        local db = NpcDB()
        if not (db and db.BuildNameIndexAsync) then return end
        local co = coroutine.create(function() db.BuildNameIndexAsync(200) end)
        local f = CreateFrame("Frame")
        f:SetScript("OnUpdate", function(self)
            local ok = coroutine.resume(co)
            if not ok or coroutine.status(co) == "dead" then self:SetScript("OnUpdate", nil) end
        end)
    end)
end)
