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

-- [name - realm] = { name, class, faction, at, bags = { [item] = n }, bank = { [item] = n }, bankAt }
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

-- WHO COUNTS AS "YOUR OTHER CHARACTERS". Every record but this character's used to: one on another realm,
-- or of the other faction, kept lowering "to buy" by materials nobody can mail over, and the row said to
-- mail them. Those are left out now (a record with no faction - written before 1.5.4 - still counts,
-- until that character logs in again). A character that was deleted stays on record until told to go:
-- /pi stock forget <name>. Not dropped by age: a bank alt nobody logs into is what this file is for.
local function Reachable(key, rec, realm, faction)
    if realm and key:sub(-(#realm + 3)) ~= " - " .. realm then return false, "another realm" end
    if faction and rec.faction and rec.faction ~= faction then return false, "the other faction" end
    return true
end

local function MyFaction()
    return UnitFactionGroup and UnitFactionGroup("player") or nil
end

-- Who else holds each item, worked out once a session: the other characters' records cannot change while
-- this one is logged in, and one redraw of the shopping list used to build and sort a list per material
-- again and again. S.Forget starts it afresh.
local elsewhere = {}
local NOBODY = {}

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
    rec.faction = MyFaction() or rec.faction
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

--- /pi stock: every character on record, what it holds, whether its bank has been seen, when it was
--- last on, and whether the shopping list counts it. `/pi stock forget <name>` is S.Forget.
function S.Print()
    S.Record()          -- this character as it is now (nothing else writes it down between logins)
    local all, keys = All(), {}
    for k in pairs(all) do keys[#keys + 1] = k end
    table.sort(keys)
    if #keys == 0 then
        SW.msg("no materials written down yet: log into each character once, and open its bank.")
        return
    end
    local me, realm, faction = Me(), GetRealmName and GetRealmName() or nil, MyFaction()
    SW.msg("materials on record, as of each character's last login:")
    for _, k in ipairs(keys) do
        local r = all[k]
        local days = r.at and math.floor((time() - r.at) / 86400) or 0
        local ok, why = Reachable(k, r, realm, faction)
        SW.msg("  %s: %d kinds in bags, %s%s%s", r.name or k, Kinds(r.bags),
            r.bankSeen and ("%d in the bank"):format(Kinds(r.bank)) or "bank not seen yet - open it once",
            (k ~= me and days >= 2) and (", last on %d days ago"):format(days) or "",
            (k ~= me and not ok) and (" |cff8a8a8a(%s: not counted)|r"):format(why) or "")
    end
    SW.msg("a character that is gone: |cffffd100/pi stock forget <name>|r takes it off the record.")
end

--- /pi stock forget <name>: takes a character off the record (a deleted one, or one you no longer mail
--- from). Never this one - it is written down again at once. Returns how many records went.
function S.Forget(name)
    name = name and strtrim(name):lower() or ""
    if name == "" then return 0 end
    local all, me, gone = All(), Me(), {}
    for key, rec in pairs(all) do
        if key ~= me and (key:lower() == name or (rec.name or ""):lower() == name) then gone[#gone + 1] = key end
    end
    for _, key in ipairs(gone) do all[key] = nil end
    if #gone == 0 then
        SW.msg("no other character called '%s' on record - /pi stock lists them.", name)
        return 0
    end
    wipe(elsewhere)
    if SW.Plan and SW.Plan.ForgetShopping then SW.Plan.ForgetShopping() end
    if SW.RefreshWindow then SW.RefreshWindow() end
    table.sort(gone)
    SW.msg("off the record: %s. The shopping list no longer counts their materials.", table.concat(gone, ", "))
    return #gone
end

--- Who else holds `item`: { { name, bags, bank, total }, ... }, most first. Never this character -
--- its own bags and bank are counted live. The list is shared: read it, do not change it.
function S.Elsewhere(item)
    local out = elsewhere[item]
    if out then return out end
    out = NOBODY
    local me, realm, faction = Me(), GetRealmName and GetRealmName() or nil, MyFaction()
    for key, rec in pairs(All()) do
        if key ~= me and Reachable(key, rec, realm, faction) then
            local bags = rec.bags and rec.bags[item] or 0
            local bank = rec.bank and rec.bank[item] or 0
            if bags + bank > 0 then
                if out == NOBODY then out = {} end
                out[#out + 1] = { name = rec.name or key, bags = bags, bank = bank, total = bags + bank,
                                  at = rec.at }
            end
        end
    end
    if #out > 1 then
        table.sort(out, function(a, b)
            if a.total ~= b.total then return a.total > b.total end
            return a.name < b.name
        end)
    end
    elsewhere[item] = out
    return out
end

--- This character's own bank as last written down, while this session has not seen the bank yet
--- (bankKnown, above): until then the client answers "none in the bank", and the list counted every
--- other character's bank but not your own. nil once the bank has been seen - then the client knows.
local ownRec        -- this character's record, looked up once: Plan.Count asks per material per redraw
function S.OwnBank(item)
    if bankKnown then return nil end
    if not ownRec then
        ownRec = All()[Me()]
        if not ownRec then return nil end
    end
    local bank = ownRec.bank
    return bank and bank[item] or nil
end

--- How many of `item` the other characters hold, all told.
function S.ElsewhereTotal(item)
    local n = 0
    for _, e in ipairs(S.Elsewhere(item)) do n = n + e.total end
    return n
end

-- NOT ON EVERY BAG CHANGE. The record was written again two seconds after any bag update - a thousand
-- bag questions to the client (two per material of every profession) for each two seconds of looting,
-- on every character, guide open or not - and nobody reads this character's own record while it is
-- logged in: the others' lists only ever see what is saved at logout, which the logout record below
-- writes anyway. So: at login, when the bank opens, at logout, for /pi stock - and, in case a logout
-- ever goes unseen, at most once in RECORD_EVERY seconds of bag activity.
local RECORD_EVERY = 300
SW.On("BAG_UPDATE_DELAYED", function()
    SW.Coalesce("stockRecord", RECORD_EVERY, S.Record)
end)
SW.On("BANKFRAME_OPENED", function()
    bankKnown = true
    S.Record("bank")
end)
SW.On("PLAYERBANKSLOTS_CHANGED", function()
    bankKnown = true
    SW.Coalesce("stockRecord", RECORD_EVERY, S.Record)
end)
SW.On("PLAYER_LOGOUT", function() S.Record() end)
SW.Listen("LOGIN", function()
    C_Timer.After(6, function() S.Record("login") end)
end)
-- "/pi stock forget <name>": the command list is Core.lua's, which hands /pi stock over without the
-- rest of the line. So this listens after it: the list is printed, then the name is dropped.
if hooksecurefunc and SlashCmdList and SlashCmdList.PROJECTINCOME then
    pcall(hooksecurefunc, SlashCmdList, "PROJECTINCOME", function(input)
        local name = (input or ""):match("^%s*[Ss][Tt][Oo][Cc][Kk]%s+[Ff][Oo][Rr][Gg][Ee][Tt]%s+(.-)%s*$")
        if name and name ~= "" then S.Forget(name) end
    end)
end
