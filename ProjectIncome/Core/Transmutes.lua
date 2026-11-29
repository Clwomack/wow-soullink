-- Project Income - transmute and profession-cooldown profitability, and the Arcanite goal.
-- Prices come from the same place as the route (Auctionator / TSM / own scan, then vendor prices).
-- Cooldowns are WoW: Forever's, from timesaver.gg (Nov 12 2026): Forever cut each one by an hour.
local ADDON, SW = ...
local T = {}
SW.Transmutes = T

local AH_CUT = 0.95

-- cd = cooldown in hours (0 = none). src = where the recipe comes from, when we know it.
local PESTLEZUGG = "Alchemist Pestlezugg, Gadgetzan (Tanaris)"
T.LIST = {
    { prof = 171, spell = 17187, cd = 47, group = "xmute", src = PESTLEZUGG, npc = "Alchemist Pestlezugg" },   -- Transmute: Arcanite
    { prof = 171, spell = 1317279, cd = 47, group = "xmute",
      src = "rare drop: Felguard Sentinel, Mazzogore (Hyjal); or the AH", npc = "Felguard Sentinel" },  -- Legionite
    { prof = 171, spell = 17559, cd = 23, group = "xmute" },                                    -- Air to Fire
    { prof = 171, spell = 17560, cd = 23, group = "xmute" },                                    -- Fire to Earth
    { prof = 171, spell = 17561, cd = 23, group = "xmute" },                                    -- Earth to Water
    { prof = 171, spell = 17562, cd = 23, group = "xmute", src = "Magnus Frostwake, Western Plaguelands", npc = "Magnus Frostwake" }, -- Water to Air
    { prof = 171, spell = 17563, cd = 23, group = "xmute" },                                    -- Undeath to Water
    { prof = 171, spell = 17564, cd = 23, group = "xmute" },                                    -- Water to Undeath
    { prof = 171, spell = 17565, cd = 23, group = "xmute" },                                    -- Life to Earth
    { prof = 171, spell = 17566, cd = 23, group = "xmute" },                                    -- Earth to Life
    { prof = 171, spell = 11479, cd = 1, src = PESTLEZUGG, npc = "Alchemist Pestlezugg" },    -- Iron to Gold
    { prof = 171, spell = 11480, cd = 1, src = PESTLEZUGG, npc = "Alchemist Pestlezugg" },    -- Mithril to Truesilver
    { prof = 171, spell = 25146, cd = 0 },                                     -- Elemental Fire (no cooldown in Classic)
    { prof = 197, spell = 18560, cd = 95, note = "made at a moonwell" },       -- Mooncloth
    -- Not a recipe: the Salt Shaker is a Leatherworking tool you use on Deeprock Salt.
    { prof = 165, name = "Salt Shaker: Refined Deeprock Salt", item = 15409, qty = 1, mats = { 8150, 1 },
      learn = 250, cd = 71, tool = 15846, castSpell = 19566, note = "use a Salt Shaker (Leatherworking 250)" },
}

-- The goal the Arcanite tab is about.
T.ARCANITE = 17187
T.LEGIONITE = 1317279          -- shares Arcanite's 47-hour cooldown: one or the other
T.LEGIONITE_RECIPE = 284871
T.PHILOSOPHERS_STONE = 11459
T.ARCANITE_SKILL = 275

local function Row(prof, spell)
    local data = SW.Data.professions[prof]
    if not data then return nil end
    for _, r in ipairs(data[2]) do
        if r[1] == spell then return r end
    end
end
T.Row = Row

-- Unit price of an item: the lower of a live market price and a known vendor price.
function T.Price(id)
    local market = SW.Prices and SW.Prices.Market and SW.Prices.Market(id)
    local facts = SW.Data.items and SW.Data.items[id]
    local vendor = facts and facts[1] and facts[1] > 0 and facts[1] or nil
    if market and vendor then return math.min(market, vendor) end
    return market or vendor
end

local function SpellName(spell)
    if C_Spell and C_Spell.GetSpellName then
        local n = C_Spell.GetSpellName(spell)
        if n then return n end
    end
    if GetSpellInfo then
        local n = GetSpellInfo(spell)
        if n then return n end
    end
    return "Spell " .. spell
end

-- One cooldown craft, worked out from live prices.
-- Returns { name, prof, spell, item, qty, cd, learn, src, note, known, mats = { {id, count, unit} },
--           cost, value, profit (per cast), perDay (nil for cooldowns under 20h), missing = n }
function T.Evaluate(e)
    local item, qty, mats, learn, ritem = e.item, e.qty or 1, e.mats, e.learn, nil
    if e.spell then
        local r = Row(e.prof, e.spell)
        if not r then return nil end
        item, qty, mats, learn, ritem = r[2], math.max(1, r[3]), r[10], r[4], r[11]
    end
    local out = { name = e.name or SpellName(e.spell), prof = e.prof, spell = e.spell, item = item, qty = qty, npc = e.npc,
                  cd = e.cd, learn = learn, src = e.src, note = e.note, recipeItem = ritem, tool = e.tool,
                  mats = {}, missing = 0 }
    local cost = 0
    for i = 1, #mats, 2 do
        local u = T.Price(mats[i])
        out.mats[#out.mats + 1] = { id = mats[i], count = mats[i + 1], unit = u }
        if u then cost = cost + u * mats[i + 1] else out.missing = out.missing + 1 end
    end
    local sell = T.Price(item)
    out.cost = cost
    out.unitSell = sell
    out.value = sell and sell * qty * AH_CUT or nil
    if out.value and out.missing == 0 then
        out.profit = out.value - cost
        if e.cd and e.cd >= 20 then out.perDay = out.profit * 24 / e.cd end
    end
    if e.spell then
        out.known = SW.Prof and SW.Prof.Knows and SW.Prof.Knows(e.prof, e.spell) or false
    elseif e.tool then
        out.known = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(e.tool, true) or 0) > 0
    end
    return out
end

-- Every cooldown craft, best first: by gold per day where the cooldown is a day or more, else by one
-- cast a day (a 1-hour transmute is not something anyone casts 24 times). Unpriced ones go last.
function T.All()
    local list = {}
    for _, e in ipairs(T.LIST) do
        local v = T.Evaluate(e)
        if v then list[#list + 1] = v end
    end
    local function key(v)
        if not v.profit then return -math.huge end
        return v.perDay or v.profit
    end
    table.sort(list, function(a, b) return key(a) > key(b) end)
    return list
end

function T.Get(spell)
    for _, e in ipairs(T.LIST) do
        if e.spell == spell then return T.Evaluate(e) end
    end
end

-- "+12.61g" / "-3.48g", coloured.
function T.Gold(copper)
    if copper == nil then return "|cff8a8a8ano price|r" end
    local g = copper / 10000
    local col = g > 0.005 and "|cff40d040" or (g < -0.005 and "|cffff5050" or "|cffcccccc")
    return ("%s%s%.2fg|r"):format(col, g >= 0 and "+" or "-", math.abs(g))
end

-- ---------------------------------------------------------------------------
-- Timers: when each cooldown is ready again. The client's own spell cooldown when it says, else
-- the time this character last cast it (recorded below) plus the cooldown. Transmutes that share a
-- timer count as one: casting any of them starts all of them.
-- ---------------------------------------------------------------------------
local GROUP_NAME = { xmute = "Transmute" }

-- Account-wide, one record per character, so every character's timers can be seen from any of them:
-- [name - realm] = { name, class, known = { [spell] = true }, log = { [spell] = time() of last cast }, seen }
local function Me() return ("%s - %s"):format(UnitName("player") or "?", GetRealmName and GetRealmName() or "?") end

local function Records()
    local db = SW.DB()
    db.cdChars = db.cdChars or {}
    return db.cdChars
end

local function MyRecord()
    local all, key = Records(), Me()
    local r = all[key]
    if not r then
        r = { name = UnitName("player"), known = {}, log = {} }
        all[key] = r
    end
    r.known, r.log = r.known or {}, r.log or {}
    -- casts recorded per character before the timers were account-wide
    local old = SW.CharDB().cooldowns
    if old then
        for spell, at in pairs(old) do r.log[spell] = math.max(r.log[spell] or 0, at) end
        SW.CharDB().cooldowns = nil
    end
    return r, key
end

local function EntryFor(spell)
    for _, e in ipairs(T.LIST) do
        if e.spell == spell or e.castSpell == spell then return e end
    end
end

-- A cooldown that started before this game client did can come back with its start about 49.7 days
-- in the FUTURE: the game keeps it in 32-bit milliseconds, and it wraps. Read as it came, a 4-day
-- Mooncloth showed 51 days left ("1242h"), and that went into the cast log as a cast in the future.
local WRAP = 2 ^ 32 / 1000

local function ApiRemaining(spell)
    local start, dur
    if C_Spell and C_Spell.GetSpellCooldown then
        local ok, info = pcall(C_Spell.GetSpellCooldown, spell)
        if ok and type(info) == "table" then start, dur = info.startTime, info.duration end
    elseif GetSpellCooldown then
        local ok, s, d = pcall(GetSpellCooldown, spell)
        if ok then start, dur = s, d end
    end
    if not (start and dur and dur > 2) then return nil end
    local now = GetTime()
    if start > now then start = start - WRAP end
    return math.max(0, start + dur - now)
end

-- Seconds left on a timer from a character's cast log (shared timers: the latest cast of any of them).
local function FromLog(log, e, now)
    local left = 0
    for _, o in ipairs(T.LIST) do
        if o == e or (e.group and o.group == e.group) then
            local at = log[o.castSpell or o.spell or 0]
            -- a cast in the future is the wrapped timer above, saved before it was unwrapped
            if at and at > now then at = at - WRAP end
            if at then left = math.max(left, at + o.cd * 3600 - now) end
        end
    end
    return math.max(0, left)
end

--- Seconds until this cooldown (or its shared group) can be cast again; 0 = ready. nil for none.
--- `rec` is another character's record; without it, this character (the game's own timer first).
function T.Remaining(e, rec)
    if not e.cd or e.cd < 1 then return nil end
    if not rec then
        local spell = e.castSpell or e.spell
        local api = spell and ApiRemaining(spell)
        if api and api > 0 then return api end
        rec = MyRecord()
    end
    return FromLog(rec.log or {}, e, time())
end

--- "ready" in green, or "3d 07h" / "13h 20m" / "42m". Days, because a 47-hour transmute or a
--- weeks-long cooldown in hours ("1242h") was a number nobody can read at a glance.
function T.When(seconds)
    if not seconds then return "|cff8a8a8a-|r" end
    if seconds <= 0 then return "|cff40d040ready|r" end
    local d = math.floor(seconds / 86400)
    local h, m = math.floor(seconds % 86400 / 3600), math.floor(seconds % 3600 / 60)
    if d > 0 then return ("|cffffd100%dd %02dh|r"):format(d, h) end
    if h > 0 then return ("|cffffd100%dh %02dm|r"):format(h, m) end
    return ("|cffffd100%dm|r"):format(math.max(1, m))
end

-- The clock the player set in the game: 24-hour if they chose it, else 12-hour with AM/PM.
local function Clock(at)
    if GetCVarBool and GetCVarBool("timeMgrUseMilitaryTime") then return date("%H:%M", at) end
    return (date("%I:%M %p", at):gsub("^0", ""))
end

--- When a cooldown unlocks, in this computer's local time: "now" once it has, the time alone later
--- today, the weekday within the week ("Sat 2:14 PM"), the date beyond that ("Dec 14 2:14 PM").
--- `long` gives the full date and time, for tooltips.
function T.UnlockAt(seconds, long)
    if not seconds then return "" end
    if seconds <= 0 then return "|cff40d040now|r" end
    local now = time()
    local at = now + seconds
    if long then return (date("%A, %B %d", at):gsub(" 0", " ")) .. ", " .. Clock(at) end
    if date("%Y%j", at) == date("%Y%j", now) then return Clock(at) end
    if seconds < 6 * 86400 then return date("%a ", at) .. Clock(at) end
    return (date("%b %d ", at):gsub(" 0", " ")) .. Clock(at)
end

-- One line per timer a character can cast: for a shared timer, the one that pays most today.
local function Slots(knows, rec)
    local out, seen = {}, {}
    for _, e in ipairs(T.LIST) do
        if e.cd and e.cd >= 20 then
            local v = T.Evaluate(e)
            if v and knows(e, v) then
                local key = e.group or e.spell or e.item
                local slot = seen[key]
                if not slot then
                    slot = { name = e.group and GROUP_NAME[e.group] or v.name, group = e.group, entry = e,
                             best = v, remaining = T.Remaining(e, rec), count = 0 }
                    seen[key] = slot
                    out[#out + 1] = slot
                end
                slot.count = slot.count + 1
                if (v.profit or -math.huge) > (slot.best.profit or -math.huge) then slot.best, slot.entry = v, e end
            end
        end
    end
    table.sort(out, function(a, b)
        local ar, br = (a.remaining or 0) <= 0, (b.remaining or 0) <= 0
        if ar ~= br then return ar end
        return (a.best.profit or 0) > (b.best.profit or 0)
    end)
    return out
end

--- This character's cooldowns. { name, group, best (Evaluate result), remaining, entry }
function T.Mine()
    return Slots(function(_, v) return v.known end, nil)
end

--- Every other character's cooldowns, as last seen: { { name, key, seen, slots }, ... }, readiest first.
function T.Alts()
    local out, me = {}, Me()
    for key, rec in pairs(Records()) do
        if key ~= me and rec.known and next(rec.known) then
            local slots = Slots(function(e) return rec.known[e.castSpell or e.spell or 0] end, rec)
            if #slots > 0 then out[#out + 1] = { name = rec.name or key, key = key, seen = rec.seen, slots = slots } end
        end
    end
    -- soonest ready first
    table.sort(out, function(a, b)
        local ar, br = a.slots[1].remaining or math.huge, b.slots[1].remaining or math.huge
        if ar ~= br then return ar < br end
        return a.name < b.name
    end)
    return out
end

-- What this character knows, and what the game says about its timers, into its record.
local function Remember()
    local rec = MyRecord()
    rec.name, rec.seen = UnitName("player"), time()
    rec.class = select(2, UnitClass("player"))
    for _, e in ipairs(T.LIST) do
        if e.cd and e.cd >= 20 then
            local v = T.Evaluate(e)
            local id = e.castSpell or e.spell
            if v and id then
                rec.known[id] = v.known or nil
                -- the game's own timer, turned back into a cast time so alts can count it down
                local left = v.known and ApiRemaining(id)
                if left and left > 0 then
                    local at = time() - (e.cd * 3600 - left)
                    if not rec.log[id] or math.abs(rec.log[id] - at) > 120 then rec.log[id] = at end
                end
            end
        end
    end
end

SW.On("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spell)
    if unit ~= "player" then return end
    local e = EntryFor(spell)
    if e and e.cd and e.cd >= 1 then
        local rec = MyRecord()
        rec.log[spell] = time()
        rec.known[spell] = true
        if SW.RefreshWindow then SW.RefreshWindow() end
    end
end)
SW.Listen("RECIPES_CHANGED", function() pcall(Remember) end)

local function ReadyText(slot)
    return ("%s%s %s"):format(slot.name, slot.group and (" (" .. slot.best.name .. ")") or "", T.Gold(slot.best.profit))
end

-- At login: one line when a cooldown that pays is ready - on this character or any other.
SW.Listen("LOGIN", function()
    C_Timer.After(8, function()
        pcall(Remember)
        if SW.Settings().cooldownReminder == false then return end
        local here, there = {}, {}
        for _, slot in ipairs(T.Mine()) do
            if (slot.remaining or 1) <= 0 and slot.best.profit and slot.best.profit > 0 then here[#here + 1] = ReadyText(slot) end
        end
        for _, alt in ipairs(T.Alts()) do
            for _, slot in ipairs(alt.slots) do
                if (slot.remaining or 1) <= 0 and slot.best.profit and slot.best.profit > 0 then
                    there[#there + 1] = ("%s on |cffffffff%s|r"):format(slot.name, alt.name)
                end
            end
        end
        if #here > 0 then SW.msg("ready to cast: %s - |cffffd100/pi income|r", table.concat(here, ", ")) end
        if #there > 0 then SW.msg("also ready on your other characters: %s", table.concat(there, ", ")) end
    end)
end)

function T.ProfName(prof)
    return (SW.ProfName and SW.ProfName(prof)) or tostring(prof)
end
