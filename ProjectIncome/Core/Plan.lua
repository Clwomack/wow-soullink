-- Project Income - plan: runs the route solver for a character's profession and keeps the result
-- until something that changes the answer happens (learned recipes, prices, trainer facts, luck).
-- There is one route per profession: the cheapest (Solver.lua, ONE ROUTE).
local ADDON, SW = ...
local Plan = {}
SW.Plan = Plan

local cache = {}    -- [prof] = route
local jobs = {}     -- [prof] = { prof, co = coroutine, rank = the rank it was started from }

local stale = {}      -- [prof] = the route we were showing before a re-plan started

-- NOTHING CHANGED, NOTHING MOVES. Planning is asked for again by events that often change nothing the
-- solver reads: a trainer window read that concerned another profession, the first look at a recipe's
-- colours, a scan that found the same prices. Each cost a solve - and the solver, given its own route
-- as memory, does not always hand that route back, so each could move the route and the list a little
-- (Blacksmithing: seven different plans from seven solves of the same thing). "If I buy materials for
-- it the list better not change." So what a route was planned from is written down as one string
-- (Signature, below), and a re-plan that would start from the same string puts the route we had back
-- instead (Unchanged). Left out of the string on purpose: your skill and what is in your bags, which
-- never re-plan a route by themselves (BUYING NEVER CHANGES THE ROUTE, at the end of this file) and so
-- must not turn a no-change event into a change either; and the route memory, which is that route.
local failed = {}     -- [prof] = GetTime() when its route last could not be worked out (StartJob, Drive)
local failedSaid = {} -- [prof] = true once that has been said in chat this session
local RETRY_AFTER = 10
local signed = {}     -- [prof] = what the route in `cache` (or `stale`) was planned from
local again = {}      -- [prof] = true: plan again whatever the string says (AdoptSwap, Prefer, unlock)
local Signature       -- (prof, opts) -> string; defined below, once what it reads is

local function Unchanged(prof, rank, sig)
    local old = stale[prof]
    if not old or again[prof] or signed[prof] ~= sig then return false end
    if not (old.from == rank or (rank >= old.from and rank < old.to)) then return false end
    cache[prof], stale[prof] = old, nil
    SW.dbg("%s: nothing the route depends on has changed - kept as it was", SW.ProfName(prof))
    return true
end

local function Cached(prof)
    return cache[prof]
end

-- The route we had before the current re-plan. Opening a profession window scans it, which changes the
-- known recipes and the ranks, which invalidates the plan - so the guide would blank to "working out
-- your route..." for a few frames every single time. Showing the previous plan until the new one lands
-- is both calmer and no less true: it is what we said a moment ago, and it is replaced the instant the
-- real answer arrives.
local function Stale(prof)
    return stale[prof]
end


-- What the route showed, for the next one to hold to (Solver.lua, STABLE): the recipe each stretch of
-- skill is made with, and what it makes first. Per character, so it outlasts a reload and today's prices.
local function Remember(prof, route)
    local runs, made = {}, {}
    for _, s in ipairs(route.steps or {}) do
        if s.madeFor then made[#made + 1] = s.item end
        if s.spell and s.to > s.from then
            -- 4th: 1 when the step makes its own intermediates (cloth on the list, not bolts), else 0.
            -- 5th: 1 for a make-first step - its ranks are held only by a locked route (Previous)
            runs[#runs + 1] = { s.from, s.to, s.spell, s.make and 1 or 0, s.madeFor and 1 or nil }
        end
    end
    -- LOCKED, THE MEMORY IS ADDED TO, NOT REPLACED. Every plan used to overwrite it with the span just
    -- planned, so a locked route looked at through a nearer target (/pi target) or from another skill
    -- (/pi from, for an alt) lost everything outside that span: back on the whole route, the rest was
    -- planned afresh - Tailoring changed the recipe on 173 skills and 21 list lines - and under a lock
    -- nothing that was not remembered may be made first. So while locked, what is remembered outside the
    -- span just planned stays (a run across its edge keeps the part outside), with what was made first.
    local cp = SW.CharProf(prof)
    local last = cp.lastRoute
    if cp.locked and last and last.runs then
        local lo, hi = route.from or 1, route.to or SW.Target(prof)
        for _, run in ipairs(last.runs) do
            if run[2] <= lo or run[1] >= hi then
                runs[#runs + 1] = run
            else
                if run[1] < lo then runs[#runs + 1] = { run[1], lo, run[3], run[4], run[5] } end
                if run[2] > hi then runs[#runs + 1] = { hi, run[2], run[3], run[4], run[5] } end
            end
        end
        table.sort(runs, function(a, b) return a[1] < b[1] end)
        local seen = {}
        for _, item in ipairs(made) do seen[item] = true end
        for _, item in ipairs(last.made or {}) do
            if not seen[item] then seen[item] = true; made[#made + 1] = item end
        end
    end
    cp.lastRoute = { runs = runs, made = made }
end

local specAt = {}     -- [prof] = the specialization the route in `cache` was planned for
local function Keep(prof, route)
    cache[prof] = route
    specAt[prof] = Plan.Spec(prof) or false
    Remember(prof, route)
end

-- THE GUIDE AND THE ROUTE AGREE. The guide (Plan.Current) swaps the step you are on for a recipe that is
-- cheaper to finish from what you have - Elixir of Minor Force at Alchemy 1, where the route said Minor
-- Defense: the remembered route (STABLE) plus a switch for ten points held the dearer one. The craft
-- screen then said one thing and the Route tab another. So the guide's pick becomes the remembered recipe
-- for that stretch, and the route is planned again: the stable route now holds the guide's recipe.
-- Nothing happens when it is already remembered. That alone did not stop it looping: the solver may keep
-- its own recipe there (a recipe to buy that is far cheaper than the stand-in), Remember then writes the
-- solver's route back over this one, and the next redraw handed the stand-in over again - a full re-plan
-- every 0.75 s for as long as the guide was on screen at a step whose recipe has to be bought. So the
-- solver is asked ONCE per pair (the route's recipe, the guide's): asking again cannot change its answer.
-- A recipe the player picks (Plan.Prefer) starts afresh.
local adoptTried = {}   -- [prof] = { ["route's spell:guide's spell"] = true }, for this session
local function AdoptSwap(prof, s, rank, routeSpell)
    if Plan.Locked(prof) then return end          -- a locked route is not rewritten, not even by the guide
    local last = SW.CharProf(prof).lastRoute
    if not (last and last.runs and s.spell) then return end
    local to = math.max(rank + 1, s.to or rank + 1)
    for _, run in ipairs(last.runs) do
        if run[1] <= rank and rank < run[2] and run[3] == s.spell then return end
    end
    local tried = adoptTried[prof]
    if not tried then tried = {}; adoptTried[prof] = tried end
    local pair = (routeSpell or 0) .. ":" .. s.spell
    if tried[pair] then return end                -- asked already, and the solver kept its own
    tried[pair] = true
    local runs = {}
    for _, run in ipairs(last.runs) do
        if run[2] <= rank or run[1] >= to then
            runs[#runs + 1] = run
        else
            if run[1] < rank then runs[#runs + 1] = { run[1], rank, run[3], run[4], run[5] } end
            if run[2] > to then runs[#runs + 1] = { to, run[2], run[3], run[4], run[5] } end
        end
    end
    runs[#runs + 1] = { rank, to, s.spell }
    table.sort(runs, function(a, b) return a[1] < b[1] end)
    last.runs = runs
    again[prof] = true      -- the memory is part of the question now: plan again (NOTHING CHANGED ...)
    SW.Debounce("adoptSwap", 0.5, function() Plan.Invalidate(prof) end)
end

-- LOCK ROUTE. "If I buy materials for it the list better not change." Locked, the route holds to what it
-- showed (Solver, LOCKED): new prices, scans and what you buy only cost it again, and skill-ups only move
-- you along it. Per character and profession; unlocking plans it afresh (still STABLE).
function Plan.Locked(prof)
    return prof ~= nil and SW.CharProf(prof).locked == true
end

function Plan.SetLocked(prof, on)
    local cp = SW.CharProf(prof)
    on = on and true or nil
    if cp.locked == on then return end
    cp.locked = on
    if on then
        SW.msg("%s route |cffffd100locked|r: it stays as it is - prices and what you buy no longer change it. "
            .. "/pi lock again to unlock.", SW.ProfName(prof))
    else
        SW.msg("%s route |cffffd100unlocked|r: planned again at today's prices.", SW.ProfName(prof))
        again[prof] = true
        return Plan.Invalidate(prof)        -- (which says PLAN_CHANGED itself)
    end
    SW.Fire("PLAN_CHANGED", prof)
end

-- The last route as the solver reads it (opts.previous, opts.previousMade), or nil when there is none.
local function Previous(prof)
    local last = SW.CharProf(prof).lastRoute
    if not (last and last.runs) then return nil, nil, nil end
    local byRank, made, makes = {}, {}, {}
    -- A make-first step's ranks hold only a locked route: unlocked, the make-first decision is the
    -- solver's own (PaysToMakeFirst, STICKY) and what it planned there before is no guide to it.
    -- Locked, without them "25-75 Rough Grinding Stone" (make-first, then more for skill) came back as
    -- "25-69", and Runed Copper Pants took the rest - a different shopping list.
    local locked = SW.CharProf(prof).locked
    for _, run in ipairs(last.runs) do
        if not run[5] or locked then
            for rank = run[1], run[2] - 1 do
                byRank[rank] = run[3]
                if run[4] then makes[rank] = run[4] == 1 end      -- nil: saved before 1.5.3, either way
            end
        end
    end
    for _, item in ipairs(last.made or {}) do made[item] = true end
    return byRank, made, makes
end
local runner        -- the frame that drives the background solving
local Stop          -- takes that frame's OnUpdate away again (defined below)
local SLICE_MS = 6  -- time per frame given to solving: enough to be quick, small enough not to be seen
local COMBAT_MS = 2 -- ...and in a fight, where the frame matters more than the route does
local usual = 0     -- how long one stretch of solving (resume to yield) usually runs, in ms
local SYNC_SPAN = 20 -- ranks still to go that are quick enough (about 8 ms) to work out on the spot

-- How many you have, in the bags or with the bank. YOUR OWN BANK BEFORE YOU HAVE OPENED IT: until the
-- bank has been seen this session the client answers "none there" (Stock.lua, bankKnown), so the list
-- counted every other character's bank and not your own - 2,000 Runecloth in the bank read "0 owned" at
-- the auction house. Until then last session's record of it stands in (SW.Stock.OwnBank): nothing can
-- leave the bank without opening it.
function Plan.Count(id, withBank)
    local n = C_Item.GetItemCount(id, withBank) or 0
    if withBank then
        local saved = SW.Stock and SW.Stock.OwnBank and SW.Stock.OwnBank(id)
        if saved and saved > 0 then
            local bags = C_Item.GetItemCount(id, false) or 0
            n = bags + math.max(n - bags, saved)
        end
    end
    return n
end

function Plan.Invalidate(prof)
    Plan.ForgetShopping(prof)
    Plan.ForgetOrange(prof)
    if prof then
        if cache[prof] then stale[prof] = cache[prof] end
        cache[prof] = nil
        failed[prof] = nil
        for key, job in pairs(jobs) do
            if job.prof == prof then jobs[key] = nil end
        end
    else
        for p, route in pairs(cache) do stale[p] = route end
        wipe(cache)
        wipe(jobs)
        wipe(failed)
    end
    if not next(jobs) then Stop() end
    SW.Fire("PLAN_CHANGED", prof)
end

-- True while a route is still being worked out (the guide says so instead of showing nothing).
function Plan.Solving(prof)
    if prof then return jobs[prof] ~= nil end
    return next(jobs) ~= nil
end

-- Runs the solving coroutines a few milliseconds per frame. Nothing to solve: the handler goes away again.
function Stop()
    if runner then
        runner:SetScript("OnUpdate", nil)
        runner:Hide()
    end
end

local function Drive()
    if not next(jobs) then return Stop() end
    local started = debugprofilestop and debugprofilestop()
    -- The clock is only looked at when a stretch of solving comes back, so a frame used to get the
    -- whole slice and then one stretch more. Now the frame stops as soon as the usual stretch would
    -- no longer fit. One stretch always runs, and an unusually long one still runs over - only the
    -- solver can break those up (its yield points).
    local slice = InCombatLockdown() and COMBAT_MS or SLICE_MS
    for key, job in pairs(jobs) do
        local prof = job.prof
        while true do
            local before = started and debugprofilestop()
            local ok, res = coroutine.resume(job.co)
            if before then usual = usual + (debugprofilestop() - before - usual) * 0.25 end
            if not ok then
                SW.dbg("route for %s failed: %s", SW.ProfName(prof), tostring(res))
                jobs[key] = nil
                -- Not again on the next redraw (StartJob): the same question fails the same way, and it
                -- used to be asked - a whole solve - every time anything drew. Said once, so a guide
                -- that stays empty does not leave anyone guessing why.
                failed[prof] = GetTime()
                if not failedSaid[prof] then
                    failedSaid[prof] = true
                    SW.msg("could not work out the %s route (%s). /pi debug shows more; a /reload starts it afresh.",
                        SW.ProfName(prof), tostring(res):sub(1, 120))
                end
                break
            end
            if coroutine.status(job.co) == "dead" then
                jobs[key] = nil
                if not res then failed[prof] = GetTime() end     -- no route at all: not asked again at once
                if res then
                    Keep(prof, res)
                    stale[prof] = nil
                    signed[prof], again[prof] = job.sig, nil
                    if job.t then SW.dbg("solved %s from %d in %.0f ms", SW.ProfName(prof), job.rank,
                        debugprofilestop() - job.t) end
                end
                SW.Fire("PLAN_CHANGED", prof)
                break
            end
            if not started or debugprofilestop() - started + usual >= slice then return end
        end
        if not started or debugprofilestop() - started + usual >= slice then return end
    end
    if not next(jobs) then Stop() end
end

local function StartJob(prof, rank)
    if jobs[prof] then return end
    -- a route that could not be worked out is tried again when something changes (Plan.Invalidate) or
    -- after a while, not on every redraw
    if failed[prof] and GetTime() - failed[prof] < RETRY_AFTER then return end
    local opts = Plan.Options(prof, rank)
    local sig = Signature(prof, opts)
    if Unchanged(prof, rank, sig) then return end     -- the route we had is back in the cache
    opts.yield = coroutine.yield
    jobs[prof] = {
        prof = prof, rank = rank, sig = sig,
        t = debugprofilestop and debugprofilestop(),
        co = coroutine.create(function() return SW.Solver.Solve(prof, opts) end),
    }
    if not runner then runner = CreateFrame("Frame") end
    runner:SetScript("OnUpdate", Drive)
    runner:Show()
end

-- How to plan for skill-up luck: "good", "average" or "bad" (Solver.LuckCrafts). The craft counts of
-- every route change with it, so every route is solved again; the recipes they pick do not.
local LUCK_SAYS = {
    good = "|cffffd100good luck|r - less to buy: the whole list lasts in about 1 run in 10; top up if you run short",
    average = "|cffffd100average luck|r - the whole list lasts to the end in about half of runs",
    bad = "|cffffd100bad luck|r - the whole list lasts in about 9 runs in 10: buy once",
}
function SW.SetLuck(luck)
    if not LUCK_SAYS[luck] or SW.Settings().luck == luck then return end
    SW.Settings().luck = luck
    Plan.Invalidate()                    -- (which says PLAN_CHANGED itself)
    SW.msg("planning for %s.", LUCK_SAYS[luck])
end

-- The specialization key the data uses ("Dragonscale", "Goblin" ...) for a character's profession.
function Plan.Spec(prof)
    local cp = SW.CharProf(prof)
    if cp.spec then return cp.spec end
    local specs = SW.PROFESSIONS[prof] and SW.PROFESSIONS[prof].specs
    if specs and cp.specName then
        for _, key in ipairs(specs) do
            if cp.specName:find(key, 1, true) then return key end
        end
    end
end

function Plan.Options(prof, from)
    local db, cp = SW.DB(), SW.CharProf(prof)
    local s = SW.Settings()
    -- Plan the whole profession. The route used to stop at the character's current cap, which read as
    -- "this is where Blacksmithing ends" to someone at 81/150 - and the trainer visit that lifts the cap
    -- is part of the road, not a footnote beside it (Plan.Boundaries puts it in the list).
    -- A step must not run through a trainer visit: it would hide the visit inside a range.
    local breaks = {}
    for _, b in ipairs(Plan.Boundaries(prof)) do breaks[b.at] = true end
    local previous, previousMade, previousMakes = Previous(prof)
    local have, held
    if s.useOwned ~= false or s.ownedFirst then have, held = Plan.HaveMats(prof) end
    return {
        from = math.max(1, from or cp.rank or 1),
        -- the character's own skill: a recipe they know needs no more than this, but no less than it
        -- really does (Solver, KNOWING A RECIPE) - planning from lower must not make it free to start
        realRank = cp.rank,
        to = SW.Target(prof),            -- was SW.Ceiling(prof)
        breaks = breaks,
        colors = db.colors,
        known = cp.known,
        -- recorded trainer visits first, then what the special trainers are known to ask
        learnRanks = setmetatable({}, { __index = function(_, spell)
            local seen = db.learnRanks and db.learnRanks[spell]
            if seen then return seen end
            return SW.Special and SW.Special.LearnRank(spell) or nil
        end }),
        vendorPrices = db.vendor,
        market = SW.Prices.Market,
        -- Recipes that need one of Forever's workstations, and the rank this profession can
        -- BUILD each station at. You make the station and carry it; we used to drop all nine
        -- without looking, which cost Tailoring 45 skill for a Spinning Wheel it makes at 140.
        stationRank = Plan.StationRanks(prof),
        owned = Plan.OwnedTools(),
        haveMats = have,
        held = held,
        -- "Plan around what I own" (the Route's checkbox): owned units cost nothing at all
        haveFree = s.ownedFirst or nil,
        spec = Plan.Spec(prof),
        prefer = SW.CharProf(prof).prefer,
        buyRecipes = true,   -- the route may buy recipe items (AH / vendor), price included
        faction = UnitFactionGroup and UnitFactionGroup("player") or nil,
        -- the route shown last time: a recipe is swapped only when another is clearly cheaper
        previous = previous,
        previousMade = previousMade,
        previousMakes = previousMakes,
        locked = cp.locked or nil,
    }
end

-- The Forever workstations this profession can make for itself, and the rank it can make each
-- one at. Six of the nine need 300 in the profession that uses them - the rank alone keeps those
-- out of a levelling route, which is why no flag is needed any more.
local stationRankCache = {}
function Plan.StationRanks(prof)
    local cached = stationRankCache[prof]
    if cached then return cached end
    local out = {}
    local data = SW.Data.professions[prof]
    if data then
        local rankOf = {}
        for _, r in ipairs(data[2]) do rankOf[r[1]] = r[4] end
        for station, made in pairs(SW.STATION_CRAFT) do
            local rank = rankOf[made[1]]
            if rank and rank > 0 then out[station] = rank end
        end
    end
    stationRankCache[prof] = out
    return out
end

-- Materials this profession's recipes use, worked out once per profession.
local matsOf = {}
local function ProfessionMats(prof)
    local set = matsOf[prof]
    if set then return set end
    set = {}
    for _, r in ipairs(SW.Data.professions[prof][2]) do
        local mats = r[10]
        for i = 1, #mats, 2 do set[mats[i]] = true end
    end
    matsOf[prof] = set
    return set
end

-- What a route is planned from, as one string (NOTHING CHANGED, NOTHING MOVES, at the top): everything
-- Plan.Options hands the solver and the solver reads for itself, read the way the solver reads it -
-- the target, the trainer breaks (the ceiling), the settings, the lock, what is known, the colours and
-- learn ranks of every recipe, and the vendor and market price of everything it may price (materials,
-- recipe items, tools). Not the skill, the bags or the route memory: see there. A new input to the
-- solver belongs in here, or a change of it will not plan again.
local pricedIds = {}     -- [prof] = sorted ids
function Signature(prof, opts)
    local data = SW.Data.professions[prof]
    if not data then return "" end
    local ids = pricedIds[prof]
    if not ids then
        local seen = {}
        ids = {}
        local function want(id)
            if id and id > 0 and not seen[id] then seen[id] = true; ids[#ids + 1] = id end
        end
        for id in pairs(ProfessionMats(prof)) do want(id) end
        for _, r in ipairs(data[2]) do want(r[11]) end              -- the item that teaches the recipe
        for _, t in pairs(SW.Data.tools or {}) do
            for _, id in ipairs(t[3]) do want(id) end
        end
        table.sort(ids)
        pricedIds[prof] = ids
    end
    local s = SW.Settings()
    local out = { tostring(opts.to), tostring(SW.From(prof)), tostring(SW.Ceiling(prof)), tostring(s.luck),
                  tostring(s.useOwned ~= false), tostring(s.ownedFirst), tostring(opts.locked),
                  tostring(opts.spec), tostring(opts.faction) }
    local n = #out
    local prefer = {}
    for spell in pairs(opts.prefer or {}) do prefer[#prefer + 1] = spell end
    table.sort(prefer)
    n = n + 1
    out[n] = table.concat(prefer, ",")
    local known, colors, learn = opts.known or {}, opts.colors or {}, opts.learnRanks or {}
    for _, r in ipairs(data[2]) do
        local spell = r[1]
        local c, l = colors[spell], learn[spell]
        -- the colours as the solver will use them; an entry that says what the data says is no
        -- difference (the first look at a recipe in the profession window writes one for each)
        local y, g
        if c then
            y, g = c.yellow or r[5], c.grey or r[6]
            if g <= y then g = y + 1 end
            if y == r[5] and g == r[6] then y, g = nil, nil end
        end
        if known[spell] or y or l then
            n = n + 1
            out[n] = ("%d%s:%s:%s:%s"):format(spell, known[spell] and "k" or "", tostring(y), tostring(g),
                tostring(l))
        end
    end
    local vendor, market = opts.vendorPrices or {}, opts.market
    for _, id in ipairs(ids) do
        local v = vendor[id]
        local m = market and market(id)
        if v or m then
            n = n + 1
            out[n] = ("%d=%s/%s"):format(id, tostring(v), tostring(m))
        end
    end
    return table.concat(out, "|")
end

-- Materials in the bags or bank the route may use as already paid for: item -> how many you have. Any
-- amount counts - the solver only discounts the units you have, so a small pile tips a close call and
-- no more. Not something you'd regret burning: nothing worth more than HAVE_MAX_VALUE each, nothing rare.
local HAVE_MAX_VALUE = 10000     -- 1g per unit

local haveCache = {}
function Plan.HaveMats(prof)
    -- One client call per material of the whole profession: far too heavy to repeat per redraw, and the
    -- answer only changes when the bags do.
    local c = haveCache[prof]
    if c and c.bags == (Plan.bagSig or 0) then return c.have, c.held end
    -- `held`: every one of them, whatever it is worth - the solver makes an intermediate from what you
    -- hold rather than buy it ready made (Solver, WHAT YOU HOLD IS USED)
    local have, held = {}, {}
    for id in pairs(ProfessionMats(prof)) do
        local count = Plan.Count(id, true)
        if count > 0 then
            held[id] = count
            local quality = C_Item.GetItemQualityByID(id)
            local facts = SW.Data.items[id]
            local unit = SW.Prices.Market(id)
                or (facts and facts[1] > 0 and facts[1])
                or (facts and facts[2] * 4)
                or 0
            if (not quality or quality < 3) and unit <= HAVE_MAX_VALUE then
                have[id] = count
            end
        end
    end
    haveCache[prof] = { bags = Plan.bagSig or 0, have = have, held = held }
    return have, held
end

-- Tools the character has (bags or bank): rods, hammers, spanners ...
local ownedCache
function Plan.OwnedTools()
    -- Counting every tool in the bags is a client call per item, and this runs several times per redraw:
    -- the answer only changes when the bags do.
    if ownedCache and ownedCache.bags == (Plan.bagSig or 0) then return ownedCache.owned, ownedCache.sig end
    local owned, sig = {}, {}
    for _, t in pairs(SW.Data.tools or {}) do
        for _, id in ipairs(t[3]) do
            if Plan.Count(id, true) > 0 then
                owned[id] = true
                sig[#sig + 1] = id
            end
        end
    end
    -- A station is an item you craft and carry. Placing it may consume it and nothing reports a
    -- placed object, so seeing it once is the only chance we get to know the player has one.
    for station, made in pairs(SW.STATION_CRAFT or {}) do
        if Plan.Count(made[2], true) > 0 then
            owned[made[2]] = true
            SW.MarkStationBuilt(station)
        end
    end
    table.sort(sig)
    local text = table.concat(sig, ",")
    ownedCache = { bags = Plan.bagSig or 0, owned = owned, sig = text }
    return owned, text
end

-- The first tool a step still needs, live (it disappears the moment the tool is in your bags).
function Plan.PendingTool(step, owned)
    owned = owned or Plan.OwnedTools()
    for _, t in ipairs(step.prereqs or {}) do
        -- not HasTool: a station prereq has no tool category, and HasTool(nil, ...) errors
        if not SW.Solver.PrereqDone(t, owned) then return t end
    end
end

-- The route for a profession from the character's current rank. Solved from rank 1 for professions
-- the character doesn't have (preview). Re-solved when the rank leaves the cached route.
function Plan.Route(prof)
    local rank = math.max(1, SW.PlanRank(prof))
    local r = Cached(prof)
    if r and (r.from == rank or (rank >= r.from and rank < r.to)) then return r end
    if r and rank >= r.to and not r.gapAt and r.to >= SW.Target(prof) then return r end
    -- The last stretch is short enough to work out on the spot, so the guide stays instant where it is
    -- used most. A longer route takes tens of milliseconds - a visible stutter - so that one is solved in
    -- the background, a few milliseconds per frame, while the guide says it is working.
    if SW.Target(prof) - rank <= SYNC_SPAN then return Plan.RouteNow(prof) end
    StartJob(prof, rank)
    if cache[prof] then return cache[prof] end      -- nothing had changed: no job, the route we had
    -- rather than blanking the page for the few frames the new plan takes
    local previous = Stale(prof)
    if previous and rank >= previous.from and (rank < previous.to or previous.to >= SW.Target(prof)) then
        return previous
    end
    return nil
end

--- What the materials already in your bags are worth in skill, for recipes you know. This answers the
--- question a player asks the guide silently: "I have forty Rough Stone left - should I just use them
--- up and hope?" The guide used to say nothing, so they had to guess, and guessing against the plan
--- feels like the plan missed something. It did not: forty Rough Stone at skill 82 is twenty crafts at
--- 7.5%, which is one or two points. That is not advice, it is the number - and with it in front of
--- them the choice is theirs and the guide has stopped hiding.
--- Returns a list, best first: { spell, crafts, chance, points }.
function Plan.Leftovers(prof, exceptSpell)
    local rank = math.max(1, SW.PlanRank(prof))
    local cur = Plan.Current(prof)
    local to = (cur and cur.step and cur.step.to) or SW.Target(prof)
    local out = {}
    for _, o in ipairs(Plan.Orange(prof, rank, to)) do
        local can = o.canMake or 0
        if can > 0 and o.spell ~= exceptSpell then
            local p = SW.Solver.Chance(o.yellow, o.grey, rank)
            if p > 0 then
                -- where it lands you, craft by craft: the odds fall as the rank climbs, so walking it
                -- is the only honest way to say "this takes you to 91".
                local at, left = rank, can
                while left > 0 do
                    local step = SW.Solver.Chance(o.yellow, o.grey, at)
                    if step <= 0 then break end
                    at = at + step            -- expected points from one craft
                    left = left - 1
                end
                out[#out + 1] = { spell = o.spell, crafts = can, chance = p,
                                  points = at - rank, reaches = math.floor(at) }
            end
        end
    end
    table.sort(out, function(a, b) return a.points > b.points end)
    return out
end

--- How far the gold in your pocket takes you along the route. Every material is bought - that is the
--- model, and what you already carry is simply gold you do not have to spend again - so "the rest costs
--- 16g" is only useful next to what you have. Walks the route spending as it goes and stops where the
--- purse does, counting a part-finished step for the skill it would actually buy.
--- Returns the rank your money reaches, and the cost of the whole rest, or nil when we cannot price it.
function Plan.GoldReach(prof)
    local route = Plan.Route(prof)
    if not route or not GetMoney then return nil end
    local purse = GetMoney() or 0
    local rank = math.max(1, SW.PlanRank(prof))
    local left, reach, total = purse, rank, 0
    for _, s in ipairs(route.steps) do
        if Plan.StepOpen(s, rank) then
            local crafts = rank > s.from and Plan.CraftsLeft(s, rank) or s.crafts
            local each, known = Plan.StepCost(s)
            if not known or each == nil then return nil end        -- a step we cannot price: no answer
            local cost = each * crafts
            total = total + cost
            if left >= cost then
                left = left - cost
                reach = math.max(reach, s.to)     -- (a make-first step still open behind you ends below it)
            elseif cost > 0 and left > 0 then
                -- part of the way: the skill the remaining gold would actually buy
                local span = s.to - math.max(rank, s.from)
                reach = math.max(reach, math.floor(math.max(rank, s.from) + span * (left / cost)))
                left = 0
            end
        end
    end
    return reach, total, purse
end

-- The route we already have, or nil. Never starts a solve: for callers that are only asking a question,
-- such as another addon wondering whether an item matters.
function Plan.RouteIfReady(prof)
    local rank = math.max(1, SW.PlanRank(prof))
    local r = Cached(prof)
    if r and (r.from == rank or (rank >= r.from and rank < r.to)) then return r end
    return nil
end

-- Start working the route out in the background, for a caller that will ask again later and has
-- nothing to show meanwhile (the minimap tooltip). Never solved on the spot, however short it is.
function Plan.Warm(prof)
    local rank = math.max(1, SW.PlanRank(prof))
    local r = Cached(prof)
    if r and (r.from == rank or (rank >= r.from and rank < r.to)) then return end
    StartJob(prof, rank)
end

-- The route, solved here and now (no waiting). Used by anything that can't come back for the answer.
function Plan.RouteNow(prof)
    local rank = math.max(1, SW.PlanRank(prof))
    local r = Cached(prof)
    if r and (r.from == rank or (rank >= r.from and rank < r.to)) then return r end
    local opts = Plan.Options(prof, rank)
    local sig = Signature(prof, opts)
    if Unchanged(prof, rank, sig) then return cache[prof] end
    r = SW.Solver.Solve(prof, opts)
    if r then
        Keep(prof, r)
        signed[prof], again[prof] = sig, nil
    end
    return r
end

-- Which of several interchangeable recipes the player would rather make. Remembered per character and
-- profession; nil means "whichever is cheapest".
function Plan.Prefer(prof, spell)
    local cp = SW.CharProf(prof)
    cp.prefer = cp.prefer or {}
    wipe(cp.prefer)                      -- one choice per group, and groups can't overlap
    if spell then cp.prefer[spell] = true end
    adoptTried[prof] = nil               -- their choice is a new question for the solver (AdoptSwap)
    again[prof] = true                   -- ...and is always planned for
    -- and it becomes the step being followed, until it goes grey or its target is reached
    if spell then
        local route = Cached(prof)
        local rank = math.max(1, SW.PlanRank(prof))
        local to
        for _, st in ipairs(route and route.steps or {}) do
            if rank < st.to then to = st.to break end
        end
        Plan.SetActive(prof, spell, to)
    else
        Plan.SetActive(prof, nil)
    end
    Plan.Invalidate(prof)
end

function Plan.Preferred(prof, spell)
    local cp = SW.CharProf(prof)
    return cp.prefer ~= nil and cp.prefer[spell] == true
end

-- Of several recipes that all give a guaranteed skill-up, the one that costs least to FINISH from here:
-- materials already in the bags or bank are paid for, so only what is still missing counts. That is the
-- user's rule - "number of materials against cost to craft, lowest wins" - and it falls out naturally:
-- a recipe you have the materials for costs nothing more, however dear it would be to buy.
local orangeCache = {}

function Plan.ForgetOrange(prof)
    if prof then orangeCache[prof] = nil else wipe(orangeCache) end
end

-- crafts you could do right now from what you hold, and what the rest would cost to buy
local function Affordability(opt, crafts)
    local canMake, missing, unpriced = nil, 0, 0
    for i = 1, #opt.mats, 2 do
        local id, per = opt.mats[i], opt.mats[i + 1]
        local have = Plan.Count(id, true)
        local possible = math.floor(have / math.max(1, per))
        canMake = (canMake == nil or possible < canMake) and possible or canMake
        local short = math.max(0, per * crafts - have)
        if short > 0 then
            -- a real price or none: a vendor price and an auction scan are facts, anything else is not
            local unit = SW.Prices.Market(id) or SW.DB().vendor[id]
            if unit then missing = missing + short * unit else unpriced = unpriced + 1 end
        end
    end
    return canMake or 0, missing, unpriced
end

-- The alternatives for the step the player is on, best first. Worked out once per profession, rank and
-- bag state, so it can't shuffle while they craft.
function Plan.Orange(prof, rank, to)
    local sig = ("%d:%d"):format(rank, to)
    local cached = orangeCache[prof]
    if cached and cached.sig == sig and cached.bags == Plan.bagSig then return cached.list end
    local opts = Plan.Options(prof, rank)
    local list = SW.Solver.Interchangeable(prof, rank, opts)
    for _, o in ipairs(list) do
        -- what THIS recipe would take to carry the player to the same skill: an orange one needs fewer
        -- crafts than a yellow one, which is half of why the choice matters
        o.crafts = math.max(1, Plan.CraftsLeft({ from = rank, to = to, yellow = o.yellow, grey = o.grey }, rank))
        o.canMake, o.missing, o.unpriced = Affordability(o, o.crafts)
        o.total = o.cost and o.cost * o.crafts or nil
        o.chosen = Plan.Preferred(prof, o.spell) or nil
    end
    table.sort(list, function(a, b)
        if (a.chosen or false) ~= (b.chosen or false) then return a.chosen end
        -- what we would still have to buy, when we know it; an unknown price never pretends to be cheap
        if (a.unpriced or 0) ~= (b.unpriced or 0) then return (a.unpriced or 0) < (b.unpriced or 0) end
        if a.missing ~= b.missing then return a.missing < b.missing end
        if (a.cost or 0) ~= (b.cost or 0) then return (a.cost or 0) < (b.cost or 0) end
        return a.spell < b.spell
    end)
    orangeCache[prof] = { sig = sig, bags = Plan.bagSig, list = list }
    return list
end

-- WHAT A TRAINER WILL TEACH YOU, in the three groups the class trainer uses: what you can learn
-- standing there, what is close, and what is a long way off. Recipes you already know are left
-- out - the player said it plainly: "jeg bryr meg ikke om det jeg allerede har laert."
--
-- Nothing is scanned for this. The requirement comes from db.learnRanks when a trainer has been
-- visited, from the recipe data when it carries one, and otherwise from Solver.LearnRank, which is
-- our estimate and is marked as one.
-- EVERYTHING YOU HAVE NOT LEARNED, split at the one question that decides what you can do about
-- it: do you have the skill for it. That is the shape of the list the user asked for.
--
-- Having the skill is not the whole story for most of Forever's recipes - they come from a drop or
-- a vendor, so you can meet the requirement and still not be able to learn it. Rather than invent
-- a third group, each row carries where it comes from and the ones that need a recipe say so.
-- "Learnable now" has to mean what it says.
local LEARN_SOURCE = {
    t = nil,                            -- a trainer: nothing to add, this is the plain case
    a = "automatic",
    r = "needs the recipe",
    q = "from a quest",
    c = "from a quest",
}

function Plan.Trainable(prof)
    local data = SW.Data.professions[prof]
    if not data then return nil end
    local rank = math.max(1, SW.PlanRank(prof))
    local opts = Plan.Options(prof, rank)
    local db = SW.DB()
    local now, recipe, soon, dead = {}, {}, {}, {}
    for _, r in ipairs(data[2]) do
        local spell = r[1]
        if not SW.Prof.Knows(prof, spell) then
            local need, estimated = db.learnRanks[spell], false
            if not need or need <= 0 then
                need, estimated = SW.Solver.LearnRank(r, opts)
            end
            local src = r[8]
            local row = {
                spell = spell, item = r[2], need = need, estimated = estimated or nil,
                colour = SW.Solver.Color(r[5], r[6], rank),
                source = src,
                note = LEARN_SOURCE[src] or (type(src) == "string" and src:match("^s:(.+)$")
                    and ("%s only"):format(src:match("^s:(.+)$"))) or nil,
            }
            -- WHAT CAN THIS RECIPE STILL DO FOR ME. A recipe whose grey is at or below the
            -- player's skill is finished: learning it can never raise the skill again, and a list
            -- that opens with seventy of those is a list nobody reads. They go last, counted.
            --
            -- Everything else is one of three errands - go to a trainer, go and find the recipe,
            -- or come back when you are better.
            row.grey = r[6]
            local reach = need <= rank
            local fromTrainer = src == "t" or src == "a"
            local into = (r[6] <= rank and dead)
                or (not reach and soon)
                or (fromTrainer and now)
                or recipe
            into[#into + 1] = row
        end
    end
    -- The live groups are sorted by how much skill is LEFT in them, not by what they cost to
    -- learn: the recipe that stays useful longest is the one worth walking for. The ones you
    -- cannot reach yet are sorted by what they need, because there the question is "what is next".
    local function byHeadroom(a, b)
        if a.grey ~= b.grey then return a.grey > b.grey end
        return a.spell < b.spell
    end
    local function bySkill(a, b)
        if a.need ~= b.need then return a.need < b.need end
        return a.spell < b.spell
    end
    table.sort(now, byHeadroom)
    table.sort(recipe, byHeadroom)
    table.sort(soon, bySkill)
    table.sort(dead, bySkill)
    return { now = now, recipe = recipe, soon = soon, dead = dead, rank = rank }
end

-- WHAT ENDS THE ROUTE, when a workstation does - and it is never "you would have to travel to
-- one", which is what this said first. You BUILD the station. What stops Blacksmithing at 285 is
-- that making a Master Forge needs 300 Blacksmithing, the rank the route was trying to reach: the
-- 62 recipes behind it can only ever be used by someone who no longer needs them. A station the
-- profession can build in time is not a gap at all, it is a step, and the route now contains it.
function Plan.GapStations(prof, past)
    local data = SW.Data.professions[prof]
    if not (data and past) then return nil end
    local ranks = Plan.StationRanks(prof)
    local count, best, needs = {}, {}, {}
    for _, r in ipairs(data[2]) do
        local station = r[9]
        local build = ranks[station]
        -- only the ones still out of reach: a station you could already have built is not what
        -- ends the route, and saying it was would be the same mistake in the other direction
        if r[12] and SW.STATIONS[station] and (r[6] or 0) > past and (not build or build > past) then
            local name = SW.STATIONS[station]
            count[name] = (count[name] or 0) + 1
            best[name] = math.max(best[name] or 0, r[6])
            needs[name] = build
        end
    end
    local out = {}
    for name, n in pairs(count) do
        out[#out + 1] = { name = name, count = n, to = best[name], build = needs[name] }
    end
    if #out == 0 then return nil end
    table.sort(out, function(a, b) return a.to > b.to end)
    return out
end

-- The step the player is following, remembered per character and profession (so it survives a /reload).
-- A guide that changes its mind while you follow it is worse than one that is slightly suboptimal, so a
-- step is only given up when it stops giving skill, when it is finished, or when the player says so.
-- Running out of materials is NOT a reason: the guide says what is missing instead.
function Plan.Active(prof)
    return SW.CharProf(prof).active
end

function Plan.SetActive(prof, spell, to)
    local cp = SW.CharProf(prof)
    if not spell then
        cp.active = nil
        return
    end
    local a = cp.active
    if a and a.spell == spell and a.to == to then return end
    cp.active = { spell = spell, to = to }
end

-- Is the recipe we are following still worth following at this skill?
local function StillGood(prof, spell, rank)
    local data = SW.Data.professions[prof]
    if not data then return nil end
    local cp = SW.CharProf(prof)
    if not SW.Prof.Knows(prof, spell) then return nil end
    for _, r in ipairs(data[2]) do
        if r[1] == spell then
            local colors = SW.DB().colors and SW.DB().colors[spell]
            local yellow = (colors and colors.yellow) or r[5]
            local grey = (colors and colors.grey) or r[6]
            if SW.Solver.Chance(yellow, grey, rank) <= 0 then return nil end   -- grey: no skill left in it
            return r, yellow, grey
        end
    end
end

--- SKILL-UP CHANCE: how likely one craft of `spell` is to give a point at `rank`, 0 to 1, with its yellow
--- and grey; nil for a recipe we have no data for. Solver.Chance - an orange recipe always, then falling in
--- a straight line from yellow to grey: (grey - rank) / (grey - yellow). That is the formula Skillet-
--- Classic, Skillwright, LazyProf and Professionator use; none of them measured it (the roll is the
--- server's, nothing to datamine), and the crafts this addon has recorded do not run worse than it.
--- With the colours the game showed us where it has (ProjectIncomeDB.colors), else the datamined ones.
local recipeBySpell
function Plan.SkillUpChance(spell, rank)
    if not recipeBySpell then
        recipeBySpell = {}
        for _, data in pairs(SW.Data.professions) do
            for _, r in ipairs(data[2]) do recipeBySpell[r[1]] = r end
        end
    end
    local r = spell and rank and recipeBySpell[spell]
    if not r then return nil end
    local seen = SW.DB().colors and SW.DB().colors[spell]
    local yellow, grey = (seen and seen.yellow) or r[5], (seen and seen.grey) or r[6]
    if seen and grey <= yellow then grey = yellow + 1 end   -- as the solver guards what the game showed
    return SW.Solver.Chance(yellow, grey, rank), yellow, grey
end

--- A chance as the guide writes it: "100%", "72%", never "0%" for one that can still give a point.
function Plan.ChanceText(p)
    if not p then return "" end
    if p >= 1 then return "100%" end
    if p <= 0 then return "0%" end
    return ("%d%%"):format(math.max(1, math.floor(p * 100 + 0.5)))
end

-- A MAKE-FIRST STEP IS NOT DONE WHEN ITS SKILL IS. "205-215 Bolt of Runecloth x974" makes every bolt the
-- rest of the route uses, and the skill is at 215 after sixteen of them. Everything here went by skill
-- alone, so at 215 the card moved on to the belts, the Runecloth for the other 958 bolts left the
-- shopping list (244g off "still to buy"), and no line anywhere said to make them. Such a step now
-- stays open - on the card, the list, the Route and in the totals - until the steps that use its item
-- have what they still need. It is the same count the solver's luck allows for (Solver SampleRuns:
-- a make-first step takes what its own points take or what the route uses, whichever is more).
--- Crafts a make-first step still owes the route once its own skill is behind you: what the steps that
--- use its item need from here, as they stand now, less what you hold. 0 for any other step.
function Plan.MadeShort(step, rank)
    local mf = step.madeFor
    if not mf or rank < step.to then return 0 end
    local need = 0
    for _, u in ipairs(mf.users or {}) do
        if Plan.StepOpen(u, rank) then
            local crafts = rank >= u.from and Plan.CraftsLeft(u, rank) or u.crafts
            for _, m in ipairs(u.mats or {}) do
                if m.id == step.item then need = need + SW.Solver.MatCount(u, m.id, m.per, crafts) end
            end
        end
    end
    return math.max(0, math.ceil((need - Plan.Count(step.item, true)) / (step.qty or 1) - 1e-6))
end

--- Is there still something to craft in this step at `rank`? Its skill is not reached, or it is a
--- make-first step whose count is not made yet (Plan.MadeShort).
function Plan.StepOpen(step, rank)
    return rank < step.to or (step.madeFor ~= nil and Plan.MadeShort(step, rank) > 0)
end

-- Index of the first step with something left to craft at this rank (#steps + 1 when past the route).
function Plan.StepIndex(route, rank)
    for i, s in ipairs(route.steps) do
        if Plan.StepOpen(s, rank) then return i end
    end
    return #route.steps + 1
end

local Count = function(...) return Plan.Count(...) end

-- Crafts left in a step from `rank` (the solver's numbers, re-summed from where you are now), under the
-- player's luck setting: the same sum and spread the solver uses, so the two never disagree.
function Plan.CraftsLeft(step, rank)
    -- the intermediates made up front: as many as the rest of the route uses, less those you have
    local short
    if step.madeFor then
        -- its skill is behind you: what the steps that use them still need (Plan.MadeShort)
        if rank >= step.to then return Plan.MadeShort(step, rank) end
        short = math.max(0, math.ceil((step.madeFor.need - Plan.Count(step.item, true)) / (step.qty or 1) - 1e-6))
        -- ...and when the step also makes more of them for skill (Solver MergeRuns), until its skill is
        -- reached as well: whichever takes more crafts from here
        if not step.madeFor.extra then return short end
    end
    local sum, variance, fewest, r = 0, 0, 0, math.max(rank, step.from)
    local ups = 1
    while r < step.to do
        -- with the skill-ups from intermediates it makes itself, as the solver counted them
        local avg, spread, least = SW.Solver.PointCrafts(step.yellow, step.grey, 1, step.make, r)
        if not avg then break end
        sum, variance, fewest = sum + avg, variance + spread, fewest + least
        r = r + ups
    end
    local forSkill = SW.Solver.LuckCrafts(sum, variance, fewest, step.luckZ)
    return short and math.max(short, forSkill) or forSkill
end

-- Everything the guide shows about the step you're on.
function Plan.Current(prof)
    local route = Plan.Route(prof)
    if not route then return nil end
    local rank = math.max(1, SW.PlanRank(prof))
    local idx = Plan.StepIndex(route, rank)
    -- The recipe being followed wins wherever this route also uses it here: that is what keeps the guide
    -- still across a mode switch, a re-plan, or a reload.
    local active = Plan.Active(prof)
    if active then
        for i, s in ipairs(route.steps) do
            if s.spell == active.spell and rank >= s.from and rank < s.to then idx = i break end
        end
    end
    local step = route.steps[idx]
    if not step then return { route = route, done = true, rank = rank } end
    local left = math.max(1, Plan.CraftsLeft(step, rank))

    -- What the character can actually make here: every recipe they KNOW that still gives skill, the
    -- orange ones marked as guaranteed. The one to suggest is the one that costs least to finish from
    -- here, with what is already in the bags counting as paid for; a guaranteed one wins a tie, because
    --3 certain crafts beat 11 hopeful ones. Once one is being followed it stays: only losing its
    -- skill-ups, reaching its target, or the player choosing changes it.
    -- The route's own step may not be among them - it can be a recipe they have not learned yet - and
    -- when that happens the card has to say so rather than quietly grinding something else.
    -- Can the player simply go and learn what the route wants? Then that is the answer, and the card
    -- must say so: substituting a grind for a recipe they could train right now hides the cheaper step.
    -- Only when it is genuinely out of reach (needs more skill, or a rank they have not trained) does a
    -- substitute become the honest suggestion.
    local learnable
    if not SW.Prof.Knows(prof, step.spell) and step.source ~= "r" then
        local needs = step.learn or 1
        local capOK = (SW.CharProf(prof).max or 0) <= 0 or needs <= (SW.CharProf(prof).max or 0)
        learnable = rank >= needs and capOK
    end

    -- A make-first step kept open behind your skill (Plan.MadeShort): nothing else makes its item, so
    -- there are no alternatives to weigh and nothing to swap it for.
    local forRoute = (step.madeFor and rank >= step.to) or nil
    local alts, swapped, meanwhile = nil, nil, nil
    do
        alts = forRoute and {} or Plan.Orange(prof, rank, step.to)
        local active = Plan.Active(prof)
        if active and (rank >= (active.to or step.to) or not StillGood(prof, active.spell, rank)) then
            Plan.SetActive(prof, nil)                 -- finished, or it has gone grey
            active = nil
        end
        local pick
        -- An automatic substitution also lands in `active`, and that one must not outrank "go and
        -- learn this". A recipe the PLAYER picked must: they asked for it, and the answer to a
        -- request cannot be a different recipe.
        local chosen = active and Plan.Preferred(prof, active.spell)
        if learnable and not chosen then
            -- keep the route's step as the headline so the "go and learn this" panel fires; offer the
            -- best thing they can make meanwhile as a second line, never as the instruction
            pick = nil
            local best
            for _, o in ipairs(alts) do
                if o.spell ~= step.spell and (not best or o.missing < best.missing) then best = o end
            end
            meanwhile = best
        elseif active then
            for _, o in ipairs(alts) do
                if o.spell == active.spell then pick = o break end
            end
            -- it may be out of the "orange" list only because we have no price for it: keep it anyway
            if not pick and StillGood(prof, active.spell, rank) then pick = { spell = active.spell } end
        elseif #alts > 0 and not SW.Prof.Knows(prof, step.spell) then
            -- THE ROUTE IS THE GUIDE. It already weighed price against the number of crafts, over the
            -- whole way to 300; second-guessing it per step on "what would I still have to buy" is how
            -- the card came to suggest 180 green Heavy Linen Bandages over 45 Wool Bandages - and to
            -- claim they would carry the player to 115, when that recipe goes grey at 100.
            -- So nothing is substituted while the route's own recipe can be made. When it cannot, the
            -- best thing they CAN make is offered: guaranteed skill first, then fewest crafts, then what
            -- they already hold the materials for.
            local function worse(a, b)
                if (a.guaranteed and 1 or 0) ~= (b.guaranteed and 1 or 0) then return not a.guaranteed end
                if (a.crafts or 0) ~= (b.crafts or 0) then return (a.crafts or 0) > (b.crafts or 0) end
                return a.missing > b.missing
            end
            local best = alts[1]
            for _, o in ipairs(alts) do
                if worse(best, o) then best = o end
            end
            pick = best
            Plan.SetActive(prof, pick.spell, step.to)
        end
        if pick and pick.spell ~= step.spell then
            if not pick.mats then                     -- kept without a price: fill it in from the data
                for _, o in ipairs(Plan.Orange(prof, rank, left)) do
                    if o.spell == pick.spell then pick = o break end
                end
            end
            if pick.mats then
                -- a copy: the route itself is left alone, only what the guide shows changes
                local copy = {}
                for k, v in pairs(step) do copy[k] = v end
                copy.spell, copy.item, copy.qty = pick.spell, pick.item, pick.qty
                copy.costEach, copy.yellow, copy.grey = pick.cost, pick.yellow, pick.grey
                -- the alternatives carry per-craft prices; a step's materials also need `count`
                copy.mats = {}
                for _, m in ipairs(pick.priced or {}) do
                    copy.mats[#copy.mats + 1] = { id = m.id, per = m.per, count = m.per * left,
                                                  unit = m.unit, full = m.full or m.unit,
                                                  priceSource = m.priceSource }
                end
                copy.vendorOnly, copy.haveMats = pick.vendorOnly, pick.haveMats
                -- and how it is described: these belonged to the recipe being replaced
                copy.source, copy.recipeItem = pick.source or copy.source, pick.recipeItem
                copy.station, copy.tools = pick.station, pick.tools or copy.tools
                copy.learn, copy.learnEstimated = pick.learn or copy.learn, pick.learnEstimated
                copy.alts, copy.chosenByPlayer = nil, Plan.Preferred(prof, pick.spell) or nil
                -- the route's own recipe made its intermediates (on the way, or all of them up front);
                -- this one buys
                copy.make, copy.row, copy.direct, copy.madeFor = nil, nil, nil, nil
                -- what the route wanted here, and whether the player could learn it now
                if not SW.Prof.Knows(prof, step.spell) then
                    copy.blockedBy = { spell = step.spell, learn = step.learn, source = step.source,
                                       learnEstimated = step.learnEstimated, crafts = step.crafts }
                end
                -- A substitute can only carry them as far as its own grey. Keeping the route's target
                -- here promised "80 to 115" from a recipe that dies at 100.
                copy.to = math.min(step.to, pick.grey or step.to)
                -- Its own count, over its own range: the route's belonged to the recipe it replaced.
                -- Leaving this nil put a hole in a table everything else treats as a route step, and
                -- Plan.Remaining hit it the day a swap happened at exactly the step's first rank.
                copy.crafts = Plan.CraftsLeft(copy, copy.from)
                local routeSpell = step.spell         -- what the route had here, before the copy replaces it
                step, swapped = copy, true
                left = math.max(1, Plan.CraftsLeft(step, rank))
                AdoptSwap(prof, copy, rank, routeSpell)
            end
        end
    end
    -- A tool still to make (or buy) comes first: the step can't be crafted without it.
    -- (Looked up before the line below: that line read `tool` when it was declared after it, which made
    -- it a global - nil unless some other addon leaks one of that name, and then no step was ever followed.)
    local tool = Plan.PendingTool(step)
    -- Whatever ends up on the card - the route's own recipe or a substitute - is what the player is
    -- following, and it stays theirs until it goes grey, finishes, or they pick another. While the card
    -- is asking for a tool it is the tool they are after, not the recipe yet.
    if not tool and step.spell then Plan.SetActive(prof, step.spell, step.to) end

    local srcMats = step.mats
    if tool then
        left = 1
        srcMats = tool.mats
    end
    local mats, craftable = {}, nil
    for _, m in ipairs(srcMats) do
        local need = tool and m.per * left or SW.Solver.MatCount(step, m.id, m.per, left)
        local have = Count(m.id, true)
        local bags = Count(m.id, false)
        mats[#mats + 1] = { id = m.id, per = m.per, need = need, have = have, bank = math.max(0, have - bags),
                            short = math.max(0, need - have), unit = m.unit, full = m.full or m.unit,
                            priceSource = m.priceSource }
        local can = math.floor(bags / m.per)
        craftable = craftable and math.min(craftable, can) or can
    end
    -- Is this grind actually preparation? A step's product can be a material of a later one.
    local feeds
    if step.item and step.item > 0 and route then
        for i = (idx or 1) + 1, #route.steps do
            local later = route.steps[i]
            for _, m in ipairs(later.mats or {}) do
                if m.id == step.item then feeds = later.spell break end
            end
            if feeds then break end
        end
    end

    -- What the player still has to buy, at real prices - the solver's own cost counts materials they
    -- already hold as nearly free, which is right for choosing a recipe and wrong for a number on screen.
    local enough, missingCost, unpricedMats = true, 0, 0
    for _, m in ipairs(mats) do
        if m.short > 0 then
            enough = false
            local unit = m.full or m.unit
            if unit then missingCost = missingCost + m.short * unit else unpricedMats = unpricedMats + 1 end
        end
    end

    local craftSpell = tool and tool.spell or step.spell
    return {
        route = route, idx = idx, step = step, rank = rank, left = left, mats = mats, tool = tool,
        orange = alts, swapped = swapped, blockedBy = step.blockedBy, feeds = feeds,
        enough = enough, missingCost = missingCost, unpricedMats = unpricedMats,
        learnable = learnable, meanwhile = meanwhile,
        -- true for a make-first step whose skill is behind you: `left` are for the route, not for skill
        forRoute = forRoute,
        craftable = math.min(craftable or (tool and 1 or 0), left),
        known = craftSpell and SW.Prof.Knows(prof, craftSpell) or false,
        color = tool and tool.yellow and SW.Solver.Color(tool.yellow, tool.grey, rank)
            or SW.Solver.Color(step.yellow, step.grey, rank),
    }
end

-- Materials for the rest of the route, grouped by trainer tier. Current step counted from the rank.
-- The answer only changes with the route, the rank or what's in the bags, so it is kept until then.
local shopCache = {}
function Plan.ForgetShopping(prof)
    if prof then shopCache[prof] = nil else wipe(shopCache) end
end

-- What you have of each material is read fresh every time, cached list or not.
-- What you own covers the route in order: the first tier that needs a material takes it from the bags,
-- then from the bank, and only what is left over counts towards the next tier. Every tier used to see
-- all of it, so a material needed at Expert and again at Artisan was owned twice and the list bought
-- too little of it.
--   have   what you own that this tier can still use (all of it, not capped at the need)
--   bank   how many of this tier's need come out of the bank - take those out before buying more
--   alts   how many come from your other characters (SW.Stock) - mail those over before buying more
--   short  what is still to buy for this tier
--   elsewhere  who else holds it (SW.Stock.Elsewhere), for the Shopping row to list
-- and per tier, toBuy: what its shortfall costs at today's prices.
--
-- ONE COUNT PER REDRAW. One redraw of the guide asks for this list five times (the tiles, the spent
-- numbers twice, the shopping panel and its footer), and each used to count every material in the bags
-- and look every one up on the other characters again. While the window is drawing (Plan.Drawing, set
-- around its redraw) the first count answers all five. The next redraw, and anyone asking outside
-- one, still reads the bags afresh. The time is checked too, so a redraw that stopped on an error
-- cannot leave an old count standing: GetTime() does not move within a frame.
local drawing, counted, countedAt = false, nil, nil
function Plan.Drawing(on)
    drawing, counted = on and true or false, nil
end

local function CountThem(groups)
    if drawing then
        local now = GetTime()
        if counted == groups and countedAt == now then return groups end
        counted, countedAt = groups, now
    end
    local bagsLeft, bankLeft, altsLeft, whereOf = {}, {}, {}, {}
    for _, g in ipairs(groups) do
        g.toBuy = 0
        for _, e in ipairs(g.order) do
            if bagsLeft[e.id] == nil then
                local bags = Count(e.id, false)
                bagsLeft[e.id] = bags
                bankLeft[e.id] = math.max(0, Count(e.id, true) - bags)
                -- asked once per material: the total for the sums here, the list for the Shopping row
                local others, total = SW.Stock and SW.Stock.Elsewhere(e.id), 0
                if others then
                    for i = 1, #others do total = total + others[i].total end
                end
                altsLeft[e.id], whereOf[e.id] = total, others or false
            end
            e.elsewhere = whereOf[e.id] or nil
            local fromBags = math.min(bagsLeft[e.id], e.need)
            local fromBank = math.min(bankLeft[e.id], e.need - fromBags)
            local fromAlts = math.min(altsLeft[e.id], e.need - fromBags - fromBank)
            e.have = bagsLeft[e.id] + bankLeft[e.id] + altsLeft[e.id]
            e.bank = fromBank
            e.alts = fromAlts
            e.short = e.need - fromBags - fromBank - fromAlts
            bagsLeft[e.id] = bagsLeft[e.id] - fromBags
            bankLeft[e.id] = bankLeft[e.id] - fromBank
            altsLeft[e.id] = altsLeft[e.id] - fromAlts
            if e.unit then g.toBuy = g.toBuy + e.short * e.unit end
        end
    end
    return groups
end

function Plan.Shopping(prof)
    local route = Plan.Route(prof)
    if not route then return {} end
    local rank = math.max(1, SW.PlanRank(prof))
    local cached = shopCache[prof]
    if cached and cached.route == route and cached.rank == rank then return CountThem(cached.groups) end
    local owned = Plan.OwnedTools()
    local groups, byTier = {}, {}
    local questItemsAdded = {}   -- 
    -- WHAT YOU MAKE YOURSELF IS LISTED AS WHAT IT IS MADE OF. Once a make-first step's skill is behind you
    -- the solver cannot plan it again (a bolt gives no skill by then), so the next plan - any /reload -
    -- priced the bolts as "made from their own materials" and the list read "Bolt of Runecloth x847":
    -- 219g to buy at a price nobody sells them for, with the 4,300 Runecloth bought for them on no line
    -- (and "To Auctionator" searched for bolts). Such a material is now listed as its maker's materials,
    -- for as many crafts as are still to make after the ones you hold (handed out once, in route order).
    -- And a step that makes its own intermediates no longer asks for the materials of the ones you
    -- already hold - where making them gives no skill; while it does, the plan counted on those points.
    local makers = route.makers or {}
    local interLeft, pricer = {}, nil
    local function price(id)
        pricer = pricer or SW.Solver.NewPricer(prof, Plan.Options(prof, rank))
        return pricer(id)
    end
    local function stillToMake(item, units)      -- of `units` of an intermediate, those you do not hold
        if interLeft[item] == nil then interLeft[item] = Plan.Count(item, true) end
        local held = math.min(interLeft[item], units)
        interLeft[item] = interLeft[item] - held
        return units - held
    end
    for _, s in ipairs(route.steps) do
        if Plan.StepOpen(s, rank) then
            local tier
            for _, t in ipairs(SW.TIERS) do
                if s.from < t.cap then tier = t break end
            end
            tier = tier or SW.TIERS[#SW.TIERS]
            local g = byTier[tier.cap]
            if not g then
                g = { tier = tier, mats = {}, order = {}, cost = 0 }
                byTier[tier.cap] = g
                groups[#groups + 1] = g
            end
            local crafts = rank >= s.from and Plan.CraftsLeft(s, rank) or s.crafts
            local function add(id, qty, unit, src)
                local e = g.mats[id]
                if not e then
                    e = { id = id, need = 0, unit = unit, priceSource = src }
                    g.mats[id] = e
                    g.order[#g.order + 1] = e
                end
                e.need = e.need + qty
                -- only what we can actually price counts towards the total; the rest is listed, not guessed
                if unit then g.cost = g.cost + qty * unit else g.unpriced = (g.unpriced or 0) + 1 end
            end
            for _, t in ipairs(s.prereqs or {}) do
                if not SW.Solver.PrereqDone(t, owned) then
                    if t.buy then
                        add(t.item, 1, t.cost or 0, t.priceSource or "vendor")   -- recipes come from the AH
                    else
                        for _, m in ipairs(t.mats) do add(m.id, m.per, m.full or m.unit, m.priceSource) end
                    end
                end
            end
            -- the materials of `units` of an intermediate, in place of it (and of theirs, three deep:
            -- cured hides); one the route has no maker for stays on the list as itself
            local function addMade(item, units, unit, src, depth)
                local maker = makers[item]
                if not (maker and maker.row and depth <= 3) then return add(item, units, unit, src) end
                local short = stillToMake(item, units)
                if short <= 0 then return end
                local n = math.ceil(short / math.max(1, maker.qty or 1) - 1e-6)
                local mm = maker.row[10]
                for i = 1, #mm, 2 do
                    local u, usrc = price(mm[i])
                    if usrc == "craft" then
                        addMade(mm[i], mm[i + 1] * n, u, usrc, depth + 1)
                    else
                        add(mm[i], mm[i + 1] * n, u, usrc)
                    end
                end
            end
            -- a step that makes its own: crafts of each intermediate, less those held (see above)
            local madeOf
            if s.make and s.direct then
                madeOf = {}
                for k, m in ipairs(s.make) do
                    local made = math.ceil(crafts * m.per - 1e-6)
                    if made > 0 and m.yellow and m.grey
                       and SW.Solver.Chance(m.yellow, m.grey, math.max(rank, s.from)) <= 0 then
                        local qty = math.max(1, m.qty or 1)
                        made = math.ceil(stillToMake(m.item, made * qty) / qty - 1e-6)
                    end
                    madeOf[k] = made
                end
            end
            for _, m in ipairs(s.mats) do
                -- made earlier in the route (its own step buys their materials): nothing to buy here
                if m.priceSource == "made" then
                    -- nothing
                elseif m.priceSource == "craft" then
                    addMade(m.id, SW.Solver.MatCount(s, m.id, m.per, crafts), m.full or m.unit, m.priceSource, 1)
                elseif madeOf then
                    -- Solver.MatCount's sum, with the crafts of each intermediate as counted above
                    local n = (s.direct[m.id] or 0) * crafts
                    for k, mk in ipairs(s.make) do
                        local mm = mk.mats or {}
                        for j = 1, #mm, 2 do
                            if mm[j] == m.id then n = n + madeOf[k] * mm[j + 1] end
                        end
                    end
                    if n > 0 then add(m.id, n, m.full or m.unit, m.priceSource) end
                else
                    add(m.id, SW.Solver.MatCount(s, m.id, m.per, crafts), m.full or m.unit, m.priceSource)
                end
            end
            -- a quest-gated trainer: what its open quests ask you to bring
            local spq = not SW.Prof.Knows(prof, s.spell) and SW.Special and SW.Special.For(s.spell)
            if spq and not spq.unlocked and not questItemsAdded[spq.key] then
                questItemsAdded[spq.key] = true
                for _, it in ipairs(SW.Special.QuestItems(spq)) do
                    local u = SW.Transmutes and SW.Transmutes.Price(it[1])
                    add(it[1], it[2], u, u and "ah" or "unknown")
                end
            end
        end
    end
    shopCache[prof] = { route = route, rank = rank, groups = groups }
    return CountThem(groups)
end

-- The part of the shopping list to buy now: the whole route, or - with "This tier" - only the first
-- tier still ahead, so a lucky or unlucky run in one tier never turns into materials bought for the
-- next. The counts are Plan.Shopping's, where what you own is shared out ONCE across the tiers in route
-- order: the first tier's shortfall is the same number either way, and nothing is counted twice.
function Plan.BuyGroups(prof)
    local groups = Plan.Shopping(prof) or {}
    if SW.Settings().buyTier and #groups > 1 then return { groups[1] } end
    return groups
end

-- Totals for the rest of the route: crafts and gold still to spend.
-- Shop price of one craft of a step, from the same materials the card lists.
-- Shop price of one craft, plus whether every material in it had a price at all.
function Plan.StepCost(step)
    if not (step and step.mats) then return 0, true end
    local sum, known = 0, true
    for _, m in ipairs(step.mats) do
        local unit = m.full or m.unit
        if unit then sum = sum + (m.per or 0) * unit else known = false end
    end
    return sum, known
end

-- A step's crafts as business: what their materials cost, what a vendor pays for the products, and the
-- difference. Crafts are valued at the vendor's price only (Solver.lua, ONE ROUTE): a vendor always
-- pays it. Enchants make nothing to sell. Returns cost, value, net, how ("vendor" / "used" / nil) and
-- whether every material had a price (`known` false makes cost a lower bound).

--- What a vendor pays for one of `item`, and "vendor" - or 0 and nil when it pays nothing.
function Plan.ItemValue(item)
    if not item or item <= 0 then return 0, nil end
    local facts = SW.Data.items and SW.Data.items[item]
    local vendor = facts and facts[2] or 0
    if vendor > 0 then return vendor, "vendor" end
    return 0, nil
end

function Plan.StepProfit(step, crafts)
    local each, known = Plan.StepCost(step)
    local cost = crafts * each
    -- intermediates made up front for the steps after (Solver "make them first") are used, not sold -
    -- except the ones made beyond that for skill (madeFor.extra), the last to be made: those sell
    if step.madeFor then
        local sold = math.min(step.madeFor.extra or 0, crafts * (step.qty or 1))
        local value = sold * (Plan.ItemValue(step.item))
        return cost, value, value - cost, "used", known
    end
    local unit, how = Plan.ItemValue(step.item)
    local value = crafts * (step.qty or 1) * unit
    return cost, value, value - cost, how, known
end

-- ---------------------------------------------------------------------------
-- ACTUALS: what the crafts really came to. Every craft of a profession recipe is counted, per character,
-- at the skill it was made at - CharDB.made[prof][spell][rank] = crafts - so the Route can set what was
-- made beside what is planned. Priced like the plan (today's prices, the same returns), so the two differ
-- by how many crafts it really took: the luck the plan allowed for, and what came of it.
-- ---------------------------------------------------------------------------
local profOfSpell
local function ProfOf(spell)
    if not profOfSpell then
        profOfSpell = {}
        for prof, data in pairs(SW.Data.professions or {}) do
            for _, r in ipairs(data[2]) do profOfSpell[r[1]] = profOfSpell[r[1]] or prof end
        end
    end
    return profOfSpell[spell]
end

local function MadeLog(prof)
    local made = SW.CharDB().made
    return made and made[prof]
end

--- Crafts of `spell` this character has made at skill `from` up to (not including) `to`.
function Plan.Made(prof, spell, from, to)
    local byRank = MadeLog(prof) and MadeLog(prof)[spell]
    if not byRank then return 0 end
    local n = 0
    for rank, k in pairs(byRank) do
        if rank >= from and rank < to then n = n + k end
    end
    return n
end

local madeRows = {}     -- [prof] = { [spell] = its row in the data }, for Plan.MadeProfit

--- Everything this character made at skill `from` up to `to`, as business: materials, what the products
--- fetch, and whether every material had a price. An intermediate that another of these crafts used (a
--- bolt for a shirt) is counted inside that craft, at what one costs to buy, not sold again on its own.
--- `getPrice` returns the pricer to use (Solver.NewPricer); asked only when something was made.
function Plan.MadeProfit(prof, from, to, getPrice)
    local log = MadeLog(prof)
    local data = SW.Data.professions[prof]
    if not (log and data) then return 0, 0, true, 0 end
    -- the spell -> row map is the data's and never changes: built once per profession, not once per
    -- tier on every redraw (it was 103 KB of garbage a redraw for Blacksmithing's 437 recipes)
    local rowOf, counts, used = madeRows[prof], {}, {}
    if not rowOf then
        rowOf = {}
        for _, r in ipairs(data[2]) do rowOf[r[1]] = rowOf[r[1]] or r end
        madeRows[prof] = rowOf
    end
    for spell in pairs(log) do
        local n, r = Plan.Made(prof, spell, from, to), rowOf[spell]
        if n > 0 and r then
            counts[spell] = n
            for i = 1, #r[10], 2 do used[r[10][i]] = true end
        end
    end
    if not next(counts) then return 0, 0, true, 0 end
    local price = getPrice and getPrice() or SW.Solver.NewPricer(prof, Plan.Options(prof))
    local cost, value, known, crafts = 0, 0, true, 0
    for spell, n in pairs(counts) do
        local r = rowOf[spell]
        if not used[r[2]] then
            crafts = crafts + n
            local mats = r[10]
            for i = 1, #mats, 2 do
                local unit, src = price(mats[i])
                if unit and src ~= "unknown" then cost = cost + n * mats[i + 1] * unit else known = false end
            end
            value = value + n * r[3] * (Plan.ItemValue(r[2]))
        end
    end
    return cost, value, known, crafts
end

SW.On("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spell)
    if unit ~= "player" then return end
    local prof = ProfOf(spell)
    if not prof then return end
    -- the skill it was made at: the rank the skill-up that may follow has not been read into yet
    local rank = SW.Prof.Rank(prof)
    if not rank or rank <= 0 then return end
    local db = SW.CharDB()
    db.made = db.made or {}
    db.made[prof] = db.made[prof] or {}
    local bySpell = db.made[prof]
    bySpell[spell] = bySpell[spell] or {}
    bySpell[spell][rank] = (bySpell[spell][rank] or 0) + 1
    -- No hurry: the bags change a moment after every craft and that redraw shows this count too. Asked
    -- for on its own it was one more full redraw per craft that showed nothing new. The wait is only
    -- for a craft that somehow leaves the bags alone.
    if SW.RefreshWindow then SW.RefreshWindow("made", 0.3) end
end)

function Plan.Remaining(prof)
    local route = Plan.Route(prof)
    if not route then return 0, 0 end
    local rank = math.max(1, SW.PlanRank(prof))
    local owned = Plan.OwnedTools()
    local crafts, cost, priced = 0, 0, true
    local questCosted = {}   -- 
    -- The step the guide is actually showing can differ from the route's own (a recipe they chose, or one
    -- they can make while the route's is unlearned). Counting the route's version here made the card say
    -- 180 crafts while the total said 98.
    local cur = Plan.Current(prof)
    local shown = cur and not cur.done and cur.step or nil
    for i, s in ipairs(route.steps) do
        if Plan.StepOpen(s, rank) then
            if shown and i == cur.idx then s = shown end
            local n = rank >= s.from and Plan.CraftsLeft(s, rank) or s.crafts
            crafts = crafts + n
            local each, known = Plan.StepCost(s)
            cost = cost + n * each
            if not known then priced = false end
            for _, t in ipairs(s.prereqs or {}) do
                if not SW.Solver.PrereqDone(t, owned) then cost = cost + (t.cost or 0) end
            end
            -- a quest-gated trainer's open quests cost their items
            local spq = not SW.Prof.Knows(prof, s.spell) and SW.Special and SW.Special.For(s.spell)
            if spq and not spq.unlocked and not questCosted[spq.key] then
                questCosted[spq.key] = true
                for _, it in ipairs(SW.Special.QuestItems(spq)) do
                    local u = SW.Transmutes and SW.Transmutes.Price(it[1])
                    if u then cost = cost + u * it[2] end
                end
            end
        end
    end
    return crafts, cost, priced
end

--- Where the route has to stop for a trainer: each rank cap it crosses, with the rank that lifts it.
--- The fifth entry has no name - Forever's rank above Artisan is in the client data as a skill line
--- and four rank spells, but nothing there says what it is called or where it ends, so we say
--- "the next rank" rather than invent one.
function Plan.Boundaries(prof)
    local out, ceiling = {}, SW.Ceiling(prof)
    for i, t in ipairs(SW.TIERS) do
        local nextTier = SW.TIERS[i + 1]
        if t.cap < ceiling then
            out[#out + 1] = { at = t.cap, name = nextTier and nextTier.name, need = nextTier and nextTier.need }
        end
    end
    return out
end

--- The route as the Route tab reads it: the crafting steps with the trainer visits in their place.
--- A cap the character has already lifted is not a step; it is history.
function Plan.Rows(prof)
    local route = Plan.Route(prof)
    if not route then return nil end
    local trained = SW.CharProf(prof).max or 0
    local rows, bounds, bi = {}, Plan.Boundaries(prof), 1
    local function trainRowsUpTo(rank)
        while bounds[bi] and bounds[bi].at <= rank do
            local b = bounds[bi]
            if b.at >= trained and b.at >= route.from then rows[#rows + 1] = { train = b } end
            bi = bi + 1
        end
    end
    for _, s in ipairs(route.steps) do
        trainRowsUpTo(s.from)
        rows[#rows + 1] = { step = s }
    end
    trainRowsUpTo(route.to)
    return rows, route
end


-- The next trainer tier to learn, when the rank is close to (or at) the current cap.
function Plan.TrainingDue(prof)
    local cp = SW.CharProf(prof)
    local rank, max = cp.rank or 0, cp.max or 0
    if max <= 0 or max >= SW.Ceiling(prof) then return nil end
    for _, t in ipairs(SW.TIERS) do
        if t.cap > max then
            if rank >= t.need and rank >= max - 10 then return t end
            return nil
        end
    end
end

for _, ev in ipairs({ "RECIPES_CHANGED", "TRAINER_FACTS", "PRICES_CHANGED", "COLORS_CHANGED" }) do
    SW.Listen(ev, function(prof)
        if type(prof) == "number" then Plan.Invalidate(prof) else Plan.Invalidate() end
    end)
end
-- A specialization first seen at a trainer (Trainer.lua writes the name it read) opens that
-- specialization's recipes to the route, and nothing said so: the trainer only announces new learn ranks.
SW.Listen("TRAINER_CHANGED", function()
    local changed
    for prof in pairs(cache) do
        if specAt[prof] ~= nil and specAt[prof] ~= (Plan.Spec(prof) or false) then
            changed = changed or {}
            changed[#changed + 1] = prof
        end
    end
    -- (afterwards: invalidating can plan again, and that writes into the table being walked)
    for _, prof in ipairs(changed or {}) do Plan.Invalidate(prof) end
end)
-- A tool arriving in (or leaving) the bags changes which recipes are possible.
-- Picking things up shouldn't re-plan constantly: only when the set of tools, or of materials we have
-- enough of, actually changes - and then at most once every few seconds.
-- The bank is part of what you have: opening it (the client learns what is in it) and moving things in
-- or out of it count like a bag change. They used to leave the owned tools and materials as they were
-- until something in the bags moved.
local function BagsChanged()
    SW.Coalesce("bagsChanged", 3, function()
        -- what is in the bags decides which guaranteed recipe is cheapest to finish: let that list go
        -- stale on a timer, never mid-craft
        Plan.bagSig = (Plan.bagSig or 0) + 1
        Plan.ForgetOrange()
        wipe(haveCache)
        -- BUYING NEVER CHANGES THE ROUTE (the user: "if I buy materials for it the list better not
        -- change"). This used to re-plan on materials or tools gained, and buying the Linen Cloth the
        -- first tier listed turned the route into one with no Linen bolts in it. The counts on screen
        -- still follow the bags (have / need, still to buy); the route itself does not.
        Plan.ForgetShopping()
        -- "settled": the pages that follow the bags draw again (tools owned, the order of the
        -- alternatives); the Trainers tab, which shows nothing of them, does not. The window spaces
        -- its own redraws now, so the second timer that used to stand here is gone.
        if SW.RefreshWindow then SW.RefreshWindow("settled") end
    end)
end
SW.On("BAG_UPDATE_DELAYED", BagsChanged)
SW.On("BANKFRAME_OPENED", BagsChanged)
SW.On("PLAYERBANKSLOTS_CHANGED", BagsChanged)
-- Prices seen at a vendor are kept for the next plan; closing the vendor no longer re-plans (as above).
