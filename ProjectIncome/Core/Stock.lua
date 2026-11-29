-- Project Income - what every character owns. The shopping list only ever knew the bags and bank of
-- the character on screen, so the Runecloth on the bank alt was bought again. Each character now writes
-- down its profession materials - bags and bank apart - account-wide, keyed like the cooldown timers
-- ("Name - Realm"), and every character's list can say who holds what (Plan's CountThem, Window).
local ADDON, SW = ...
local S = {}
SW.Stock = S

local function Me()
    return ("%s - %s"):format(UnitName("player") or "?", GetRealmName and GetRealmName() or "?")
end

-- [name - realm] = { name, class, at, bags = { [item] = n }, bank = { [item] = n }, bankAt }
local function All()
    local db = SW.DB()
    db.stock = db.stock or {}
    return db.stock
end

-- The items worth writing down: whatever any profession's recipes use. Every item would be thousands of
-- lines of saved data for nothing a route asks about.
local wanted
local function Wanted()
    if wanted then return wanted end
    wanted = {}
    for _, p in pairs(SW.Data.professions or {}) do
        for _, r in ipairs(p[2] or {}) do
            local mats = r[10] or {}
            for i = 1, #mats, 2 do wanted[mats[i]] = true end
        end
    end
    return wanted
end

-- Whether this session's bank numbers can be trusted. GetItemCount(id, true) counts the bank only once
-- the client has the bank's contents; before that it answers "none in the bank", and writing that down
-- would wipe a bank record that was right. Opening the bank settles it; so does any item counted there.
local bankKnown = false

local function Kinds(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

--- Writes down what this character has, bags and bank apart. `say` ("login" or "bank") puts it in chat,
--- so there is something to see: a list that stays empty must never leave anyone guessing why.
function S.Record(say)
    local all, key = All(), Me()
    local rec = all[key] or {}
    local bags, bank, anyBank = {}, {}, false
    for id in pairs(Wanted()) do
        local inBags = C_Item.GetItemCount(id, false) or 0
        local total = C_Item.GetItemCount(id, true) or 0
        if inBags > 0 then bags[id] = inBags end
        if total > inBags then
            bank[id] = total - inBags
            anyBank = true
        end
    end
    rec.name = UnitName("player")
    rec.class = select(2, UnitClass("player"))
    rec.at = time()
    rec.bags = bags
    if anyBank or bankKnown or not rec.bank then
        rec.bank, rec.bankAt = bank, time()
        if anyBank or bankKnown then rec.bankSeen = true end
    end
    all[key] = rec
    if say == "bank" then
        SW.msg("noted %s's bank: %d kinds of profession materials. Your other characters' shopping lists show them.",
            rec.name, Kinds(rec.bank))
    elseif say == "login" then
        SW.msg("noted %s's materials: %d kinds in bags, %d in the bank%s.", rec.name, Kinds(rec.bags), Kinds(rec.bank),
            rec.bankSeen and "" or " - open the bank once so it counts too")
    end
end

--- /pi stock: every character on record, what it holds, and whether its bank has been seen.
function S.Print()
    local all, keys = All(), {}
    for k in pairs(all) do keys[#keys + 1] = k end
    table.sort(keys)
    if #keys == 0 then
        SW.msg("no materials written down yet: log into each character once, and open its bank.")
        return
    end
    SW.msg("materials on record, as of each character's last login:")
    for _, k in ipairs(keys) do
        local r = all[k]
        SW.msg("  %s: %d kinds in bags, %s", r.name or k, Kinds(r.bags),
            r.bankSeen and ("%d in the bank"):format(Kinds(r.bank)) or "bank not seen yet - open it once")
    end
end

--- Who else holds `item`: { { name, bags, bank, total }, ... }, most first. Never this character -
--- its own bags and bank are counted live.
function S.Elsewhere(item)
    local out, me = {}, Me()
    for key, rec in pairs(All()) do
        if key ~= me then
            local bags = rec.bags and rec.bags[item] or 0
            local bank = rec.bank and rec.bank[item] or 0
            if bags + bank > 0 then
                out[#out + 1] = { name = rec.name or key, bags = bags, bank = bank, total = bags + bank,
                                  at = rec.at }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.total ~= b.total then return a.total > b.total end
        return a.name < b.name
    end)
    return out
end

--- How many of `item` the other characters hold, all told.
function S.ElsewhereTotal(item)
    local n = 0
    for _, e in ipairs(S.Elsewhere(item)) do n = n + e.total end
    return n
end

SW.On("BAG_UPDATE_DELAYED", function()
    SW.Coalesce("stockRecord", 2, S.Record)
end)
SW.On("BANKFRAME_OPENED", function()
    bankKnown = true
    S.Record("bank")
end)
SW.On("PLAYERBANKSLOTS_CHANGED", function()
    bankKnown = true
    SW.Coalesce("stockRecord", 2, S.Record)
end)
SW.On("PLAYER_LOGOUT", function() S.Record() end)
SW.Listen("LOGIN", function()
    C_Timer.After(6, function() S.Record("login") end)
end)
