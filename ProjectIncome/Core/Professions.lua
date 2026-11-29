-- Project Income - professions: ranks, learned recipes and the open profession window.
local ADDON, SW = ...
local P = {}
SW.Prof = P

-- Map a skill line (possibly a child tier line) to the base profession line we plan with.
local function BaseLine(id, parent)
    if SW.ALL_LINES[id] then return id end
    if parent and SW.ALL_LINES[parent] then return parent end
    return nil
end

local function RememberName(id, name)
    if id and name and name ~= "" then SW.DB().profNames[id] = name end
end

local GATHERING = { [182] = true, [186] = true, [393] = true }   -- Herbalism, Mining, Skinning
local SECONDARY = { [185] = true, [129] = true }                 -- Cooking, First Aid

-- Ranks of every profession the character has, without opening any window. Asked per skill line ID:
-- walking the skill list by index only sees lines under expanded headers, and a collapsed
-- "Professions" header would make every profession look forgotten.
function P.ScanRanks()
    if not (C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID) then return end
    local changed = false
    for id in pairs(SW.ALL_LINES) do
        local s = C_SkillInfo.GetSkillLineInfoByID(id)
        local has = s and not s.isHeader and (s.rank or 0) > 0
        if has then RememberName(id, s.name) end
        if GATHERING[id] then
            local g = SW.CharDB().gathering
            if (g[id] or false) ~= (has or false) then
                g[id] = has or nil
                changed = true
            end
        end
        if SW.PROFESSIONS[id] then
            local p = SW.CharProf(id)
            if has then
                -- TAKEN UP AGAIN. Dropping a profession cleared what was known (below) and left the
                -- rest: back at skill 1 the guide showed the old gold as "spent", the old crafts as
                -- made, the old target, and a lock on a route that no longer exists. Those start over -
                -- but only when the skill really came back lower than it left. A skill line that was
                -- merely unreadable for a moment comes back as it was, and nothing is touched.
                if p.droppedAt then
                    if s.rank < p.droppedAt then
                        p.journey, p.locked, p.target, p.from = nil, nil, nil, nil
                        p.lastRoute, p.active, p.prefer, p.specName = nil, nil, nil, nil
                        local made = SW.CharDB().made
                        if made then made[id] = nil end
                        if SW.Plan and SW.Plan.Invalidate then SW.Plan.Invalidate(id) end
                    end
                    p.droppedAt = nil
                end
                if not p.has or p.rank ~= s.rank or p.max ~= s.maxRank then
                    p.has, p.rank, p.max = true, s.rank, s.maxRank or 0
                    changed = true
                end
                -- The canary for the day 300 stops being the end (SW.Ceiling). Account-wide and only
                -- upwards: one character at Journeyman must not lower what another has shown us.
                local caps = SW.DB().caps
                if (s.maxRank or 0) > (caps[id] or 0) then
                    caps[id] = s.maxRank
                    if s.maxRank > SW.MAX_RANK and not SW.DB().capNoticed then
                        SW.DB().capNoticed = true
                        SW.msg("|cffffd100%s goes to %d here|r - higher than the 300 every recipe in the "
                            .. "game data stops at. Project Income will plan that far.", SW.ProfName(id), s.maxRank)
                    end
                end
            elseif p.has then
                -- Forgotten at a trainer. `known` MUST be cleared here, together with has and rank:
                -- P.Knows falls back to this table when the client says no, so a leftover entry would
                -- claim they still know recipes they have to train all over again if they take the
                -- profession back up - and the guide would skip those steps.
                p.droppedAt = math.max(p.droppedAt or 0, p.rank or 0)     -- see TAKEN UP AGAIN, above
                p.has, p.rank, p.known = nil, 0, {}
                changed = true
            end
        end
    end
    P.scanned = true
    if changed then SW.Fire("RANKS_CHANGED") end
end

-- The character has no crafting profession Project Income plans (gathering ones don't count, nor do Cooking and
-- First Aid). False until the skill lines have been read once, so a slow login never flashes "choose one".
function P.NoCrafting()
    if not P.scanned then return false end
    for id in pairs(SW.PROFESSIONS) do
        if not SECONDARY[id] and SW.CharProf(id).has then return false end
    end
    return true
end

-- The character's gathering professions (skill line IDs, in a fixed order).
function P.Gathering()
    local list, g = {}, SW.CharDB().gathering
    for _, id in ipairs({ 186, 182, 393 }) do
        if g[id] then list[#list + 1] = id end
    end
    return list
end

-- A RECIPE LEARNED IS NEWS, WHOEVER NOTICES IT FIRST. P.Knows (below) writes a recipe into `known` the
-- moment the client says it is learned, so the next question is a table lookup. The scans then found
-- nothing "added": train a recipe, let anything redraw the guide in the second before the scan (the
-- trainer window does, so does a recipe item leaving the bags), and RECIPES_CHANGED never fired - the
-- route still told you to go and learn what you had just learned. So whoever writes a recipe down first
-- says so. Not on the spot: P.Knows is asked in the middle of redraws and of the route being worked
-- out, and an event there would re-plan under their feet.
local announce = {}     -- [profession] = true: a recipe was written down, RECIPES_CHANGED still to fire
local function Announce()
    for id in pairs(announce) do
        announce[id] = nil
        SW.Fire("RECIPES_CHANGED", id)
    end
end
local function NoteKnown(id, spell)
    local p = SW.CharProf(id)
    p.known = p.known or {}
    if p.known[spell] then return end
    p.known[spell] = true
    announce[id] = true
    SW.Coalesce("knownNews", 0.5, Announce)
end

-- Learned recipes without opening the profession window: IsPlayerSpell knows recipe spells in Forever
-- (verified in game), so the route and shopping list are right even before the window has been opened.
-- It only ever adds: the window scan (below) stays the full truth while the window is open.
function P.ScanKnownSpells()
    if not IsPlayerSpell then return end
    for id, data in pairs(SW.Data.professions) do
        local p = SW.CharDB().profs[id]
        if p and p.has then
            p.known = p.known or {}
            local added = false
            for _, r in ipairs(data[2]) do
                if not p.known[r[1]] and IsPlayerSpell(r[1]) then
                    p.known[r[1]] = true
                    added = true
                end
            end
            if added then SW.Fire("RECIPES_CHANGED", id) end
        end
    end
end

function P.Rank(id)
    return SW.CharProf(id).rank or 0
end

-- Professions this character has that Project Income can plan, sorted by name.
function P.Mine()
    local list = {}
    for id in pairs(SW.PROFESSIONS) do
        local p = SW.CharDB().profs[id]
        if p and p.has then list[#list + 1] = id end
    end
    table.sort(list, function(a, b) return SW.ProfName(a) < SW.ProfName(b) end)
    return list
end

-- Every plannable profession: the character's own first, then the rest (for previewing).
function P.All()
    local mine, seen, list = P.Mine(), {}, {}
    for _, id in ipairs(mine) do list[#list + 1] = id; seen[id] = true end
    local rest = {}
    for id in pairs(SW.PROFESSIONS) do if not seen[id] then rest[#rest + 1] = id end end
    table.sort(rest, function(a, b) return SW.ProfName(a) < SW.ProfName(b) end)
    for _, id in ipairs(rest) do list[#list + 1] = id end
    return list
end

-- ---------------------------------------------------------------------------
-- The open profession window
-- ---------------------------------------------------------------------------
local function ViewingOwnProfession()
    local T = C_TradeSkillUI
    if not T or not T.IsTradeSkillReady or not T.IsTradeSkillReady() then return false end
    if T.IsTradeSkillLinked and T.IsTradeSkillLinked() then return false end
    if T.IsTradeSkillGuild and T.IsTradeSkillGuild() then return false end
    if T.IsNPCCrafting and T.IsNPCCrafting() then return false end
    return true
end

-- The profession window that is open (own professions only): { id = base line, info = profession info }.
-- Read when it opens and kept until it closes, so refreshes don't keep asking the client.
-- Where it comes from: GetChildProfessionInfo(), and when that has no profession (professionID 0: Forever has
-- no expansion tiers) the info Blizzard's own window stored, ProfessionsFrame.professionInfo. Blizzard gets
-- that one from GetBaseProfessionInfo, which addon code can't call (it raises the "blocked action" dialog).
local open = nil
local windowOpen = false     -- between TRADE_SKILL_SHOW and TRADE_SKILL_CLOSE
local pendingOpen = false    -- the window opened and the guide hasn't been told yet
local retries = 0
local MAX_RETRIES = 12
-- How long to wait before each read. The client usually has the profession ready within a frame or two,
-- so the first tries are quick and only a stubborn window falls back to half a second; the old fixed
-- 0.5 s made every profession swap feel slow even when the data was there immediately.
local WAITS = { 0.05, 0.1, 0.15, 0.25, 0.4 }
local function WaitFor(n) return WAITS[n] or 0.5 end
-- ONE QUESTION PER RECIPE, NOT ONE PER CRAFT. The client sends TRADE_SKILL_LIST_UPDATE after every craft,
-- and a second later the scan below asked it about every recipe in the data again - 437 questions for
-- Blacksmithing, 512 for Leatherworking, each answered with a new table - to rebuild a list a craft
-- cannot change. The recipes are now asked for when the window opens, when it shows another profession,
-- when the client says a recipe was learned, and otherwise at most every RESCAN_AFTER seconds (a
-- safety net: nothing here can prove the client announces every way a recipe is learned). In between
-- a rescan reads the skill only.
local recipesDirty = true    -- the recipes may have changed since the last full scan
local scannedFor, scannedAt = nil, 0     -- the profession of the last full scan, and when (GetTime)
local RESCAN_AFTER = 30
-- What the open window said about a recipe, kept until it can have changed (the same events) and never
-- longer than KNOWS_FOR seconds: one redraw asked the client about the same recipes 85 times.
local openKnows, openKnowsAt = {}, 0
local KNOWS_FOR = 2

local function ReadOpen()
    if not ViewingOwnProfession() then return nil end
    local child = C_TradeSkillUI.GetChildProfessionInfo()
    if child and child.professionID and child.professionID ~= 0 then
        local id = BaseLine(child.professionID, child.parentProfessionID)
        if id then return { id = id, info = child } end
    end
    local shown = ProfessionsFrame and ProfessionsFrame.professionInfo
    if shown and shown.professionID and shown.professionID ~= 0 then
        local id = BaseLine(shown.professionID, shown.parentProfessionID)
        if id then return { id = id, info = shown } end
    end
    return nil
end

function P.OpenLine()
    if open then return open.id, open.info end
end

-- PROFESSION_OPEN once per opening of the profession window (as soon as its data is there - also when it is
-- the same profession as last time) and when it switches profession; rescans of an open window (a craft, a
-- new recipe) fire PROFESSION_UPDATED, which only refreshes - so a guide you closed stays closed.
local ScanOpen
ScanOpen = function()
    if not windowOpen then return end
    local before = open and open.id
    open = ReadOpen()
    local id, info = P.OpenLine()
    if not id then
        -- not ready yet: try again shortly while the opening is still unannounced
        if pendingOpen and retries < MAX_RETRIES then
            retries = retries + 1
            SW.Debounce("scanTrade", WaitFor(retries), ScanOpen)
        end
        return
    end
    if not SW.PROFESSIONS[id] then
        -- A gathering profession: nothing to plan, but the guide still has to KNOW, or it sits there
        -- showing another profession's route beside a window it has nothing to do with. Announced the
        -- same way as any other, so whoever is listening decides what that means for them.
        local was = pendingOpen
        pendingOpen = false
        if was or (before and id ~= before) then SW.Fire("PROFESSION_OPEN", id) end
        return
    end
    RememberName(id, (info.parentProfessionName and info.parentProfessionName ~= "") and info.parentProfessionName or info.professionName)
    local p = SW.CharProf(id)
    local level, maxLevel = info.skillLevel, info.maxSkillLevel
    if not level or level == 0 then level, maxLevel = p.rank, p.max end
    local rankChanged = p.rank ~= level or p.max ~= maxLevel
    p.has = true
    p.rank, p.max = level or p.rank, maxLevel or p.max

    -- Ask the client about every recipe in the data; the window's filters can't hide any this way.
    -- Only when they can have changed (ONE QUESTION PER RECIPE, above).
    local changed = false
    local now = GetTime()
    if recipesDirty or scannedFor ~= id or now - scannedAt > RESCAN_AFTER then
        local known = {}
        local data = SW.Data.professions[id]
        if data then
            for _, r in ipairs(data[2]) do
                local ri = C_TradeSkillUI.GetRecipeInfo(r[1])
                if ri and ri.learned then known[r[1]] = true end
            end
        end
        p.known = p.known or {}
        for spell in pairs(known) do if not p.known[spell] then changed = true end end
        for spell in pairs(p.known) do if not known[spell] then changed = true end end
        p.known = known
        recipesDirty, scannedFor, scannedAt = false, id, now
        wipe(openKnows)
    end
    SW.dbg("scanned %s: rank %d/%d", SW.ProfName(id), p.rank, p.max)
    if changed then SW.Fire("RECIPES_CHANGED", id) end
    if rankChanged then SW.Fire("RANKS_CHANGED", id) end
    if pendingOpen or (before and id ~= before) then
        pendingOpen = false
        SW.Fire("PROFESSION_OPEN", id)
    else
        SW.Fire("PROFESSION_UPDATED", id)
    end
end

function P.IsOpen(id)
    local current = P.OpenLine()
    return current ~= nil and current == id
end

-- Learned right now? Three answers, best first: the open profession window, then the client's own
-- IsPlayerSpell (which works with no window open in Forever), then the last scan. The scan alone is not
-- enough: it goes stale the moment the player trains a recipe, and then the guide tells them to learn
-- something they already own - which is exactly what happened with a Mining window in front.
function P.Knows(id, spell)
    if P.IsOpen(id) then
        local now = GetTime()
        if now - openKnowsAt > KNOWS_FOR then
            wipe(openKnows)
            openKnowsAt = now
        end
        local learned = openKnows[spell]
        if learned == nil then
            local ri = C_TradeSkillUI.GetRecipeInfo(spell)
            if ri ~= nil then
                learned = ri.learned or false
                openKnows[spell] = learned
                -- learned with the window open and not written down yet: that is news (NoteKnown)
                if learned then NoteKnown(id, spell) end
            end
        end
        if learned ~= nil then return learned end
    end
    if IsPlayerSpell and IsPlayerSpell(spell) then
        NoteKnown(id, spell)             -- remember it, so the next question is a table lookup
        return true
    end
    return SW.CharProf(id).known[spell] or false
end

SW.On("TRADE_SKILL_SHOW", function()
    windowOpen, pendingOpen, retries = true, true, 0
    open = nil                                   -- a new window: what we knew is about the old one
    recipesDirty = true
    wipe(openKnows)
    SW.Debounce("scanTrade", 0.05, ScanOpen)     -- the guide should follow the window, not trail it
end)
SW.On("TRADE_SKILL_LIST_UPDATE", function()
    if not windowOpen then return end
    -- Only a switch invalidates what we know; a rescan of the same window (a craft, a new recipe)
    -- must not throw it away, or every craft would blink the guide.
    local now = ReadOpen()
    if open and (not now or now.id ~= open.id) then
        open = nil
        pendingOpen, retries = true, 0            -- a different profession: the guide has to catch up
        recipesDirty = true
    end
    wipe(openKnows)                               -- the list changed: ask the window again
    -- THE SLOW PROFESSION SWITCH. Debounce CANCELS the pending timer and starts a new one, so a flat
    -- one second here threw away the 0.05 s retry that TRADE_SKILL_SHOW had just scheduled - and this
    -- event fires again and again while the list fills, each time pushing the scan another second
    -- into the future. The fast ladder was measured and put in place months ago and never once ran.
    -- While the guide has not caught up with this window, this event is part of the OPENING.
    SW.Debounce("scanTrade", pendingOpen and 0.05 or 1, ScanOpen)
end)
SW.On("NEW_RECIPE_LEARNED", function()
    recipesDirty = true
    wipe(openKnows)
    if windowOpen then SW.Debounce("scanTrade", 1, ScanOpen) else SW.Debounce("scanKnown", 1, P.ScanKnownSpells) end
end)
SW.On("TRADE_SKILL_CLOSE", function()
    windowOpen, pendingOpen, open = false, false, nil
    recipesDirty, scannedFor = true, nil
    wipe(openKnows)
    SW.Debounce("scanTrade", 0, function() end)   -- drop a scan still waiting for the closed window
    SW.Fire("PROFESSION_CLOSED")
    SW.Debounce("scanRanks", 0.5, P.ScanRanks)
end)
SW.On("SKILL_LINES_CHANGED", function() SW.Debounce("scanRanks", 0.5, P.ScanRanks) end)
SW.On("CHAT_MSG_SKILL", function() SW.Debounce("scanRanks", 0.3, P.ScanRanks) end)
SW.Listen("LOGIN", function()
    C_Timer.After(2, function()
        P.ScanRanks()
        P.ScanKnownSpells()
    end)
end)
