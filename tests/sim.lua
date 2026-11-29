-- Monte Carlo player: follows a route from SW.Solver.Solve craft by craft, with the game's skill-up odds,
-- and reports what it really took against what the route planned.
--
--   lua5.1 tests/sim.lua [profession|all] [runs=2000] [seed=1] [prices=tests/prices/latest.lua]
--                        [ct=<CRAFT_TIME>] [from=1] [to=300] [luck=average] [behind=next|grind] [steps=0]
--   e.g.  lua5.1 tests/sim.lua tailoring runs=5000        lua5.1 tests/sim.lua all ct=300
--   (run from the repo root; LuaJIT works too and gives the same numbers)
--
-- As a module:  local Sim = dofile("tests/sim.lua")
--               local res = Sim.simulate(SW, prof, route, opts, { runs = 500, seed = 1 })
--
-- WHAT THE PLAYER DOES
--   * A skill step: crafts its recipe until the skill reaches the step's `to`. Each craft gives `ups`
--     points with Solver.Chance(yellow, grey, skill) at the skill the player has at that moment.
--   * A step that makes its own intermediates (step.make): before each craft it makes the intermediates
--     that craft needs, one craft at a time, each with its own skill-up toss; it stops the moment the
--     step's rank is reached, even between two bolts.
--   * A make-first step (step.madeFor): makes exactly the number the route planned (step.crafts), whatever
--     the skill does. If that leaves the skill short of the step's `to`, the next step starts lower and
--     crafts more (behind=next, the solver's own assumption in SampleRuns), unless its recipe cannot be
--     learned yet - then this one is made until it can. behind=grind instead keeps making the make-first
--     recipe until the step's rank, which is what the guide's step index shows (Plan.StepIndex).
--     A make-first step merged with a run of the same recipe for skill (madeFor.extra) is made until both
--     are done: the skill reached and the number the route uses in the bags.
--   * Materials: what the player made earlier is used first. A material the route takes ready made
--     (priceSource "made") and has run out of is made again from its own materials; one the plan priced
--     as cheapest crafted ("craft") is crafted; everything else is bought, one craft's worth at a time,
--     at the price the route itself used (the lower of vendor and fixture market price).
--   * Products: kept while a later step uses them, else sold to a vendor at the item's sell price
--     (Data/Items.lua field 2). What is left of a kept product is sold once nothing later uses it.
--   * Tools, stations and recipes a step needs first are bought or made once, at the route's own price.
--
-- GOLD.  gross = copper spent on materials (and prerequisites); net = gross less vendor sales.
-- THE LIST is the route's shopping list for a fresh character: every step's materials that are not made
-- earlier in the route, plus the prerequisites. A run is SHORT when it needs more of any line than that.
local Sim = {}

local floor, ceil, max, min, sqrt = math.floor, math.ceil, math.max, math.min, math.sqrt

-- recipe row fields (Data/Recipes.lua)
local F_SPELL, F_ITEM, F_QTY, F_YELLOW, F_GREY, F_UPS, F_MATS = 1, 2, 3, 5, 6, 7, 10

local GUARD = 50000        -- crafts in one step before it is called stuck

------------------------------------------------------------------------------------------------- random
-- L'Ecuyer's combined LCG (1988): two multiplicative generators, period about 2.3e18. Every product
-- stays under 2^53, so it is exact in doubles and gives the same stream on Lua 5.1, LuaJIT and in game.
-- (seed, stream) picks an independent stream: the simulator uses one per run, so run 37 is the same
-- run 37 whether 500 or 5000 are played.
local M1, A1, M2, A2 = 2147483563, 40014, 2147483399, 40692
function Sim.rng(seed, stream)
    seed = floor(seed or 1) % 2147483647
    stream = floor(stream or 0) % 2147483647
    local s1 = (seed * 48271 + stream * 16807 + 1) % (M1 - 1) + 1
    local s2 = (seed * 69621 + stream * 39373 + 7) % (M2 - 1) + 1
    local function nextU()
        s1 = (A1 * s1) % M1
        s2 = (A2 * s2) % M2
        local z = s1 - s2
        if z < 1 then z = z + (M1 - 1) end
        return z / M1                      -- strictly between 0 and 1
    end
    for _ = 1, 20 do nextU() end           -- nearby seeds start far apart
    return nextU
end

-------------------------------------------------------------------------------------------------- stats
--- mean, sample standard deviation and quantiles of a list of numbers.
function Sim.stats(list)
    local n = #list
    local s = {}
    local sum = 0
    for i = 1, n do s[i] = list[i] sum = sum + list[i] end
    table.sort(s)
    local mean = n > 0 and sum / n or 0
    local var = 0
    for i = 1, n do var = var + (s[i] - mean) * (s[i] - mean) end
    local st = { n = n, mean = mean, sd = n > 1 and sqrt(var / (n - 1)) or 0, min = s[1] or 0, max = s[n] or 0,
                 sorted = s }
    st.se = n > 0 and st.sd / sqrt(n) or 0
    function st.q(p)
        if n == 0 then return 0 end
        local x = 1 + (n - 1) * p
        local lo = floor(x)
        local hi = min(n, lo + 1)
        return s[lo] + (s[hi] - s[lo]) * (x - lo)
    end
    --- the share of runs at or under `v`
    function st.cdf(v)
        local lo, hi = 0, n
        while lo < hi do
            local mid = floor((lo + hi) / 2) + 1
            if s[mid] <= v then lo = mid else hi = mid - 1 end
        end
        return n > 0 and lo / n or 0
    end
    return st
end

------------------------------------------------------------------------------------------------ compile
--- Turns a route into what the player needs to know: for each step its odds by rank, what each craft
--- uses and how each of those is come by, what the route planned, and the shopping list.
function Sim.compile(SW, prof, route, opts)
    local Solver, data = SW.Solver, SW.Data
    local facts = data.items or {}
    local price = Solver.NewPricer(prof, opts)
    local steps = route.steps or {}
    assert(#steps > 0, "route has no steps")
    local target = steps[#steps].to
    local warnings = {}
    local function warn(msg)
        if not warnings[msg] then warnings[msg] = true warnings[#warnings + 1] = msg end
    end

    local chances = {}
    local function chanceTable(yellow, grey)
        local key = yellow .. ":" .. grey
        local t = chances[key]
        if not t then
            t = {}
            for r = 0, target + 10 do t[r] = Solver.Chance(yellow, grey, r) end
            chances[key] = t
        end
        return t
    end

    local rowByItem, rowBySpell = {}, {}
    for _, r in ipairs(data.professions[prof][2]) do
        rowBySpell[r[F_SPELL]] = r
        if r[F_ITEM] > 0 and not rowByItem[r[F_ITEM]] then rowByItem[r[F_ITEM]] = r end
    end

    -- what a shop or the auction house asks for one (never "make it yourself")
    local function shopPrice(id)
        local f = facts[id]
        local unit = (opts.vendorPrices and opts.vendorPrices[id]) or (f and f[1] > 0 and f[1]) or nil
        local ah = opts.market and opts.market(id)
        if ah and ah > 0 and (not unit or ah < unit) then unit = ah end
        return unit
    end

    -- An input of a craft: { id, n (per craft), mode, unit | maker }
    --   buy    bought at `unit`
    --   craft  the plan priced it as cheapest crafted: made from its own materials
    --   made   made earlier in the route (a make-first step): from the bags, made again when they run out
    local makers = {}
    local inputFor
    local function makerFor(id, depth)
        local mk = makers[id]
        if mk ~= nil then return mk or nil end
        local info = route.makers and route.makers[id]
        local row, qty, yellow, grey, ups, learn
        if info then
            row, qty, yellow, grey, ups, learn = info.row, info.qty, info.yellow, info.grey, info.ups, info.learn
        elseif rowByItem[id] then
            row = rowByItem[id]
            qty, yellow, grey, ups, learn = max(1, row[F_QTY]), row[F_YELLOW], row[F_GREY], max(1, row[F_UPS]), 1
            warn(("item %d is made with spell %d, which the route does not list as a maker"):format(id, row[F_SPELL]))
        end
        if not row or depth > 6 then makers[id] = false return nil end
        mk = { item = id, spell = row[F_SPELL], qty = max(1, qty or 1), ups = ups or 1, learn = learn or 1,
               chance = chanceTable(yellow, grey), inputs = {} }
        makers[id] = mk
        local mats = row[F_MATS]
        for j = 1, #mats, 2 do mk.inputs[#mk.inputs + 1] = inputFor(mats[j], mats[j + 1], nil, depth + 1) end
        return mk
    end
    function inputFor(id, n, forced, depth)
        local unit, src = price(id)
        local mode = forced or (src == "craft" and "craft") or "buy"
        local inp = { id = id, n = n, mode = mode }
        if mode ~= "buy" then
            inp.maker = makerFor(id, depth or 0)
            if not inp.maker then
                mode, inp.mode = "buy", "buy"
                warn(("item %d should be made but no recipe was found: bought instead"):format(id))
            end
        end
        if mode == "buy" then
            if src ~= "ah" and src ~= "vendor" then unit = shopPrice(id) end
            if not unit then
                unit, inp.unpriced = 0, true
                warn(("item %d has no price: counted as free"):format(id))
            end
            inp.unit = unit
        end
        return inp
    end

    -- crafts hidden inside one unit of a "craft" input (its own, and those of what it is made from)
    local function hiddenCasts(inp)
        if inp.mode ~= "craft" or not inp.maker then return 0 end
        local n = 1
        for _, sub in ipairs(inp.maker.inputs) do n = n + sub.n * hiddenCasts(sub) end
        return n / inp.maker.qty
    end

    local list, listUnit = {}, {}
    local function addList(id, n, unit)
        list[id] = (list[id] or 0) + n
        if unit then listUnit[id] = unit end
    end

    local model = { prof = prof, from = route.from or steps[1].from, target = target, steps = {}, have = {},
                    warnings = warnings, list = list, listUnit = listUnit }
    local planExpected, planList, planCasts, planPrereq, planStepCost = 0, 0, 0, 0, 0
    for i, s in ipairs(steps) do
        local cs = { i = i, from = s.from, to = s.to, spell = s.spell, item = s.item or 0, qty = max(1, s.qty or 1),
                     ups = s.ups or 1, chance = chanceTable(s.yellow, s.grey), learn = s.learn or 1,
                     planCrafts = s.crafts or 0, planExpected = s.attempts, planCost = s.cost,
                     inputs = {}, prereqs = {}, kind = "skill" }
        local item = cs.item > 0 and facts[cs.item]
        cs.sell = item and item[2] or 0
        local srcOf, stepList = {}, 0
        for _, m in ipairs(s.mats or {}) do
            srcOf[m.id] = m.priceSource
            if m.priceSource ~= "made" then
                addList(m.id, m.count or 0, m.unit)
                stepList = stepList + (m.count or 0) * (m.unit or 0)
            end
        end
        cs.planList = stepList
        local hidden = 0
        if s.make then
            -- intermediates made on the way; step.mats is the expanded row, so the recipe's own inputs
            -- are step.direct
            cs.inter = {}
            for _, m in ipairs(s.make) do
                local mk = { item = m.item, spell = m.spell, qty = max(1, m.qty or 1), ups = m.ups or 1,
                             learn = m.learn or 1, chance = chanceTable(m.yellow, m.grey), inputs = {} }
                local mm = m.mats or {}
                for j = 1, #mm, 2 do
                    mk.inputs[#mk.inputs + 1] = inputFor(mm[j], mm[j + 1], srcOf[mm[j]] == "made" and "made" or nil)
                end
                cs.inter[#cs.inter + 1] = { maker = mk, units = m.per * mk.qty }
                hidden = hidden + ceil(cs.planCrafts * m.per - 1e-6)
            end
            local ids = {}
            for id in pairs(s.direct or {}) do ids[#ids + 1] = id end
            table.sort(ids)
            for _, id in ipairs(ids) do
                cs.inputs[#cs.inputs + 1] = inputFor(id, s.direct[id], srcOf[id] == "made" and "made" or nil)
            end
        else
            for _, m in ipairs(s.mats or {}) do
                cs.inputs[#cs.inputs + 1] = inputFor(m.id, m.per, m.priceSource == "made" and "made" or nil)
            end
        end
        for _, inp in ipairs(cs.inputs) do hidden = hidden + cs.planCrafts * inp.n * hiddenCasts(inp) end
        cs.planInter = hidden
        if s.madeFor then
            cs.kind = s.madeFor.extra and "merged" or "makefirst"
            cs.needUnits = max(0, (s.madeFor.need or 0) - (s.madeFor.have or 0))
            if (s.madeFor.have or 0) > 0 then model.have[cs.item] = s.madeFor.have end
        end
        for _, t in ipairs(s.prereqs or {}) do
            local pq = { planCost = t.cost or 0, cost = 0, casts = 0, uses = {}, item = t.item, spell = t.spell,
                         what = t.recipe and "recipe" or t.station and "station" or "tool" }
            if t.buy then
                pq.cost = t.cost or 0
                pq.uses[1] = { t.item, 1 }
                addList(t.item, 1, t.cost)
            else
                for _, m in ipairs(t.mats or {}) do
                    pq.cost = pq.cost + (m.per or 0) * (m.unit or 0)
                    pq.uses[#pq.uses + 1] = { m.id, m.per or 0 }
                    addList(m.id, m.per or 0, m.unit)
                    if not m.unit then warn(("prerequisite material %d has no price: counted as free"):format(m.id)) end
                end
                pq.casts = 1
                local row = t.spell and rowBySpell[t.spell]
                if t.yellow and t.grey then
                    pq.chance, pq.ups = chanceTable(t.yellow, t.grey), row and max(1, row[F_UPS]) or 1
                end
            end
            planPrereq = planPrereq + pq.planCost
            cs.prereqs[#cs.prereqs + 1] = pq
        end
        if not s.cost then warn(("step %d (%d-%d) has no planned cost: a material has no price"):format(i, s.from, s.to)) end
        planExpected = planExpected + (s.attempts or s.crafts or 0)
        planList = planList + stepList
        planCasts = planCasts + cs.planCrafts + hidden
        planStepCost = planStepCost + (s.cost or 0)
        model.steps[i] = cs
    end

    -- what each step may still take from the bags: everything a later step uses, at any depth
    local function collect(set, inp, depth)
        set[inp.id] = true
        if inp.maker and depth < 8 then
            for _, sub in ipairs(inp.maker.inputs) do collect(set, sub, depth + 1) end
        end
    end
    local keep = {}
    for i = #model.steps, 1, -1 do
        local cs = model.steps[i]
        cs.keep = {}
        for id in pairs(keep) do cs.keep[id] = true end
        for _, inp in ipairs(cs.inputs) do collect(keep, inp, 0) end
        for _, it in ipairs(cs.inter or {}) do
            keep[it.maker.item] = true
            for _, sub in ipairs(it.maker.inputs) do collect(keep, sub, 0) end
        end
    end

    local planListTotal = planList
    for _, cs in ipairs(model.steps) do
        for _, pq in ipairs(cs.prereqs) do planListTotal = planListTotal + pq.cost end
    end
    model.plan = {
        crafts = route.crafts,              -- what the route shows: its crafts, luck included
        expected = planExpected,            -- the planner's own average (sum of step.attempts)
        casts = planCasts,                  -- route.crafts plus the intermediates those crafts need made
        cost = route.cost or route.knownCost, costKnown = route.cost ~= nil,
        stepCost = planStepCost, prereqCost = planPrereq,
        list = planListTotal,               -- the shopping list at the route's prices
        luckZ = route.luckZ, listOdds = route.listOdds,
    }
    model.sellOf = function(id)
        local f = facts[id]
        return f and f[2] or 0, f and f[4] or false
    end
    return model
end

--------------------------------------------------------------------------------------------------- play
--- Plays the compiled route cfg.runs times. Returns totals and per-step statistics (see Sim.report).
function Sim.play(model, cfg)
    cfg = cfg or {}
    local N, seed = cfg.runs or 2000, cfg.seed or 1
    local grind = cfg.behind == "grind"
    local steps, target, sellOf = model.steps, model.target, model.sellOf
    local nsteps = #steps
    local list = model.list

    local tCrafts, tCasts, tGross, tIncome, tNet, tExtra, tSpare = {}, {}, {}, {}, {}, {}, {}
    local sCrafts, sInter, sGross, sIncome, sNet, sEnd = {}, {}, {}, {}, {}, {}
    local behindRuns, behindPts, forcedSum = {}, {}, {}
    for i = 1, nsteps do
        sCrafts[i], sInter[i], sGross[i], sIncome[i], sNet[i], sEnd[i] = {}, {}, {}, {}, {}, {}
        behindRuns[i], behindPts[i], forcedSum[i] = 0, 0, 0
    end
    local shortRuns, shortBy, shortUnits, usedSum = 0, {}, {}, {}
    local unfinished, stuck, bopIncome, belowLearn = 0, 0, 0, 0
    local prereqCost, prereqCasts = 0, 0

    -- the run in progress
    local rnd, skill, inv, used, spare, origin
    local gross, inter, main = 0, 0, 0
    local cur = 0

    local obtain
    -- one craft of an intermediate
    local function craft(mk, listed)
        local inputs = mk.inputs
        for j = 1, #inputs do obtain(inputs[j], inputs[j].n, listed) end
        inter = inter + 1
        if mk.learn > skill then belowLearn = belowLearn + 1 end
        local p = mk.chance[skill]
        if p >= 1 or (p > 0 and rnd() < p) then
            skill = skill + mk.ups
            if skill > target then skill = target end
        end
        local id = mk.item
        inv[id] = (inv[id] or 0) + mk.qty
        origin[id] = cur
    end
    -- `n` of an input, from the bags first. `listed`: this input is a line of the shopping list.
    function obtain(inp, n, listed)
        local id = inp.id
        local have = inv[id]
        if have and have > 0 then
            local take = have < n and have or n
            if listed and inp.mode == "craft" then
                -- units left over from an earlier batch of these were bought for the list too
                local sp = spare[id] or 0
                if sp > 0 then
                    local t = sp < take and sp or take
                    spare[id] = sp - t
                    used[id] = (used[id] or 0) + t
                end
            end
            inv[id] = have - take
            n = n - take
            if n <= 0 then return end
        end
        local mode = inp.mode
        if mode == "buy" then
            gross = gross + n * inp.unit
            if listed then used[id] = (used[id] or 0) + n end
            return
        end
        local mk = inp.maker
        local batches = ceil(n / mk.qty - 1e-9)
        if mode == "craft" then
            -- the list names this item, not what it is made of
            if listed then
                used[id] = (used[id] or 0) + n
                spare[id] = (spare[id] or 0) + batches * mk.qty - n
            end
            for _ = 1, batches do craft(mk, false) end
        else
            -- ran out of what the make-first step made: its materials are lines of the list
            for _ = 1, batches do craft(mk, listed) end
        end
        inv[id] = inv[id] - n
    end
    -- one craft of the step's own recipe; with `stopAt`, gives up (false) when the intermediates alone
    -- reach that skill
    local function mainCraft(cs, stopAt)
        local it = cs.inter
        if it then
            for j = 1, #it do
                local mk, units = it[j].maker, it[j].units
                local id = mk.item
                while (inv[id] or 0) < units do
                    craft(mk, true)
                    if stopAt and skill >= stopAt then return false end
                end
            end
        end
        local inputs = cs.inputs
        for j = 1, #inputs do obtain(inputs[j], inputs[j].n, true) end
        if it then
            for j = 1, #it do
                local id = it[j].maker.item
                inv[id] = inv[id] - it[j].units
            end
        end
        main = main + 1
        local p = cs.chance[skill]
        if p >= 1 or (p > 0 and rnd() < p) then
            skill = skill + cs.ups
            if skill > target then skill = target end
        end
        local id = cs.item
        if id > 0 then
            inv[id] = (inv[id] or 0) + cs.qty
            origin[id] = cur
        end
        return true
    end
    -- can this step's crafting raise the skill at all from here?
    local function canGain(cs)
        if cs.chance[skill] > 0 then return true end
        for _, it in ipairs(cs.inter or {}) do
            if it.maker.chance[skill] > 0 then return true end
        end
        return false
    end

    for k = 1, N do
        rnd = Sim.rng(seed, k)
        skill, inv, used, spare, origin = model.from, {}, {}, {}, {}
        for id, n in pairs(model.have) do inv[id] = n end
        local runCrafts, runCasts, runGross, runIncome = 0, 0, 0, 0
        local stepGross, stepIncome = {}, {}
        for i = 1, nsteps do stepIncome[i] = 0 end
        for i = 1, nsteps do
            local cs = steps[i]
            cur, gross, inter, main = i, 0, 0, 0
            -- the recipe, tool or station it needs first
            for _, pq in ipairs(cs.prereqs) do
                prereqCost = prereqCost + pq.cost
                runGross = runGross + pq.cost
                for _, u in ipairs(pq.uses) do used[u[1]] = (used[u[1]] or 0) + u[2] end
                if pq.casts > 0 then
                    prereqCasts = prereqCasts + pq.casts
                    runCasts = runCasts + pq.casts
                    local p = pq.chance and pq.chance[skill] or 0
                    if p >= 1 or (p > 0 and rnd() < p) then skill = min(target, skill + (pq.ups or 1)) end
                end
            end
            local to = cs.to
            if cs.kind == "skill" then
                while skill < to do
                    if main >= GUARD or not canGain(cs) then stuck = stuck + 1 break end
                    if not mainCraft(cs, to) then break end
                end
            elseif cs.kind == "merged" then
                local made = 0
                while skill < to or made * cs.qty < cs.needUnits do
                    if main >= GUARD or (skill < to and made * cs.qty >= cs.needUnits and not canGain(cs)) then
                        stuck = stuck + 1
                        break
                    end
                    mainCraft(cs)
                    made = made + 1
                end
            else
                for _ = 1, cs.planCrafts do mainCraft(cs) end
                if skill < to then
                    behindRuns[i] = behindRuns[i] + 1
                    behindPts[i] = behindPts[i] + (to - skill)
                    local last = i == nsteps
                    local goal = (grind or last) and to or min(to, steps[i + 1].learn)
                    local forced = 0
                    while skill < goal and canGain(cs) and forced < GUARD do
                        mainCraft(cs)
                        forced = forced + 1
                    end
                    forcedSum[i] = forcedSum[i] + forced
                    if skill < goal then stuck = stuck + 1 end
                end
            end
            -- sell what nothing later uses; the money goes to the step that made it
            local keep = cs.keep
            for id, n in pairs(inv) do
                if n > 0 and not keep[id] then
                    local each, bop = sellOf(id)
                    local got = n * each
                    local by = origin[id] or i
                    stepIncome[by] = stepIncome[by] + got
                    if bop then bopIncome = bopIncome + got end
                    inv[id] = nil
                end
            end
            stepGross[i] = gross
            sCrafts[i][k], sInter[i][k], sEnd[i][k] = main, inter, skill
            runCrafts, runCasts, runGross = runCrafts + main, runCasts + main + inter, runGross + gross
        end
        if skill < target then unfinished = unfinished + 1 end
        for i = 1, nsteps do
            sGross[i][k], sIncome[i][k], sNet[i][k] = stepGross[i], stepIncome[i], stepGross[i] - stepIncome[i]
            runIncome = runIncome + stepIncome[i]
        end
        tCrafts[k], tCasts[k], tGross[k], tIncome[k], tNet[k] = runCrafts, runCasts, runGross, runIncome, runGross - runIncome
        -- the shopping list against what the run took
        local short, extra, left = false, 0, 0
        for id, n in pairs(used) do
            usedSum[id] = (usedSum[id] or 0) + n
            local over = n - (list[id] or 0)
            if over > 1e-6 then
                short = true
                shortBy[id] = (shortBy[id] or 0) + 1
                shortUnits[id] = (shortUnits[id] or 0) + over
                extra = extra + over * (model.listUnit[id] or 0)
            end
        end
        for id, n in pairs(list) do
            local spareUnits = n - (used[id] or 0)
            if spareUnits > 1e-6 then left = left + spareUnits * (model.listUnit[id] or 0) end
        end
        if short then shortRuns = shortRuns + 1 end
        tExtra[k], tSpare[k] = extra, left
    end

    local res = {
        runs = N, seed = seed, behind = grind and "grind" or "next", plan = model.plan, model = model,
        crafts = Sim.stats(tCrafts), casts = Sim.stats(tCasts), gross = Sim.stats(tGross),
        income = Sim.stats(tIncome), net = Sim.stats(tNet),
        prereqCost = prereqCost / N, prereqCasts = prereqCasts / N,
        short = { rate = shortRuns / N, extra = Sim.stats(tExtra), spare = Sim.stats(tSpare), items = {} },
        unfinished = unfinished, stuck = stuck, bopIncome = bopIncome / N, belowLearn = belowLearn / N,
        steps = {}, warnings = model.warnings,
    }
    for i = 1, nsteps do
        local cs = steps[i]
        res.steps[i] = {
            i = i, from = cs.from, to = cs.to, spell = cs.spell, kind = cs.kind, makes = cs.inter ~= nil,
            planCrafts = cs.planCrafts, planExpected = cs.planExpected, planCost = cs.planCost,
            planList = cs.planList, planInter = cs.planInter,
            crafts = Sim.stats(sCrafts[i]), inter = Sim.stats(sInter[i]), gross = Sim.stats(sGross[i]),
            income = Sim.stats(sIncome[i]), net = Sim.stats(sNet[i]), endSkill = Sim.stats(sEnd[i]),
            behind = behindRuns[i] / N, behindPts = behindRuns[i] > 0 and behindPts[i] / behindRuns[i] or 0,
            forced = forcedSum[i] / N,
        }
    end
    local ids = {}
    for id in pairs(list) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        res.short.items[#res.short.items + 1] = {
            id = id, planned = list[id], used = (usedSum[id] or 0) / N, rate = (shortBy[id] or 0) / N,
            over = (shortBy[id] or 0) > 0 and shortUnits[id] / shortBy[id] or 0, unit = model.listUnit[id],
        }
    end
    table.sort(res.short.items, function(a, b)
        if a.rate ~= b.rate then return a.rate > b.rate end
        return a.id < b.id
    end)
    return res
end

--- Compile and play in one call.
function Sim.simulate(SW, prof, route, opts, cfg)
    return Sim.play(Sim.compile(SW, prof, route, opts), cfg)
end

------------------------------------------------------------------------------------------------- report
local function gold(c)
    if not c then return "?" end
    return ("%.2fg"):format(c / 10000)
end
Sim.gold = gold

local function pct(part, whole)
    if not whole or whole == 0 then return "   n/a" end
    return ("%+5.1f%%"):format(100 * part / whole)
end

--- Prints one route's result. `names`: spells and items from the harness (H.names()). cfg.steps = false
--- leaves out the per-step table; cfg.items is how many list lines to show (default 6).
function Sim.report(title, res, spells, items, cfg)
    cfg = cfg or {}
    local out = cfg.print or print
    local plan = res.plan
    out(("%s   %d runs, seed %d"):format(title, res.runs, res.seed))
    if cfg.steps ~= false then
        out("  step  ranks    recipe                        |  plan  avg*   sim  p10  p90  plan-sim | +made |  plan cost  list cost  sim gross    sim net")
        for _, s in ipairs(res.steps) do
            local tag = s.kind == "makefirst" and "F" or s.kind == "merged" and "F+" or s.makes and "M" or ""
            out(("  %2d%-2s %3d-%-3d  %-29s | %5d %5.1f %5.1f %4.0f %4.0f  %+7.1f | %5.1f | %10s %10s %10s %10s"):format(
                s.i, tag, s.from, s.to, ((spells and spells[s.spell]) or tostring(s.spell)):sub(1, 29),
                s.planCrafts, s.planExpected or s.planCrafts, s.crafts.mean, s.crafts.q(0.1), s.crafts.q(0.9),
                s.planCrafts - s.crafts.mean, s.inter.mean,
                gold(s.planCost), gold(s.planList), gold(s.gross.mean), gold(s.net.mean)))
        end
        out("        F make-first step  F+ make-first merged with a run for skill  M makes its intermediates on the way")
        out("        avg* the planner's own average (step.attempts)  +made intermediate crafts on top of the step's own")
    end
    out(("  CRAFTS  plan %d (planner's average %.1f)   sim mean %.1f  sd %.1f  p10 %.0f  p50 %.0f  p90 %.0f   plan is %s of sim, at its %.0fth percentile")
        :format(plan.crafts, plan.expected, res.crafts.mean, res.crafts.sd, res.crafts.q(0.1), res.crafts.q(0.5),
                res.crafts.q(0.9), pct(plan.crafts - res.crafts.mean, res.crafts.mean), 100 * res.crafts.cdf(plan.crafts)))
    out(("          every cast (intermediates and tools too): plan %.0f   sim mean %.1f  sd %.1f  p10 %.0f  p90 %.0f")
        :format(plan.casts + res.prereqCasts, res.casts.mean, res.casts.sd, res.casts.q(0.1), res.casts.q(0.9)))
    out(("  GOLD    plan cost %s%s (steps %s + prerequisites %s)   sim NET mean %s  sd %s  p10 %s  p90 %s   plan is %s of sim")
        :format(gold(plan.cost), plan.costKnown and "" or " (some unpriced)", gold(plan.stepCost), gold(plan.prereqCost),
                gold(res.net.mean), gold(res.net.sd), gold(res.net.q(0.1)), gold(res.net.q(0.9)),
                pct(plan.cost - res.net.mean, math.abs(res.net.mean))))
    out(("          shopping list %s   sim GROSS mean %s  sd %s  p10 %s  p90 %s   list is %s of sim; vendor sales mean %s")
        :format(gold(plan.list), gold(res.gross.mean), gold(res.gross.sd), gold(res.gross.q(0.1)), gold(res.gross.q(0.9)),
                pct(plan.list - res.gross.mean, res.gross.mean), gold(res.income.mean)))
    out(("  LIST    short of something in %.1f%% of runs (the route itself says it lasts %.0f%%, z %.2f); when short, %s more to buy on average")
        :format(100 * res.short.rate, 100 * (plan.listOdds or 0), plan.luckZ or 0,
                gold(res.short.rate > 0 and res.short.extra.mean / res.short.rate or 0)))
    out(("          bought in full it leaves %s unused on average (%.1f%% of the list)")
        :format(gold(res.short.spare.mean), plan.list > 0 and 100 * res.short.spare.mean / plan.list or 0))
    local shown = 0
    for _, it in ipairs(res.short.items) do
        if it.rate <= 0 or shown >= (cfg.items or 6) then break end
        shown = shown + 1
        out(("          %-26s list %6.0f  used %7.1f  short in %5.1f%% of runs, by %.1f"):format(
            ((items and items[it.id]) or tostring(it.id)):sub(1, 26), it.planned, it.used, 100 * it.rate, it.over))
    end
    for _, s in ipairs(res.steps) do
        if s.behind > 0 then
            out(("  BEHIND  step %d (%d-%d %s) ends short of %d in %.1f%% of runs, by %.1f points; %.2f extra crafts of it a run")
                :format(s.i, s.from, s.to, (spells and spells[s.spell]) or tostring(s.spell), s.to, 100 * s.behind,
                        s.behindPts, s.forced))
        end
    end
    if res.bopIncome > 0 then
        out(("  NOTE    %s of the vendor sales is for bind-on-pickup products (the planner credits none of that)"):format(gold(res.bopIncome)))
    end
    if res.belowLearn > 0 then
        out(("  NOTE    %.2f crafts a run made an intermediate below the skill its recipe needs"):format(res.belowLearn))
    end
    if res.unfinished > 0 or res.stuck > 0 then
        out(("  WARNING %d runs did not reach %d; %d steps got stuck on a recipe that gives no skill"):format(
            res.unfinished, res.model.target, res.stuck))
    end
    for _, w in ipairs(res.warnings) do out("  WARNING " .. w) end
end

---------------------------------------------------------------------------------------------------- cli
local function main(argv)
    local H = dofile("tests/harness.lua")
    local cfg = { runs = 2000, seed = 1, prices = "tests/prices/latest.lua", from = 1, to = 300 }
    local which = "all"
    for _, a in ipairs(argv) do
        local k, v = a:match("^(%w+)=(.*)$")
        if k then cfg[k] = tonumber(v) or v else which = a:lower() end
    end
    local patches
    if cfg.ct and cfg.ct ~= 100 then
        patches = { ["Core/Solver.lua"] = { { "local CRAFT_TIME = 100", "local CRAFT_TIME = " .. cfg.ct } } }
    end
    local SW = H.newSW(cfg.luck and { luck = cfg.luck } or nil, patches)
    local prices = H.loadPrices(cfg.prices)
    assert(prices, "cannot load prices from " .. tostring(cfg.prices))
    local spells, items = H.names()
    local ids = {}
    for id in pairs(SW.Data.professions) do ids[#ids + 1] = id end
    table.sort(ids)
    print(("Monte Carlo of Project Income routes: %s, skill %d-%d, CRAFT_TIME %s, luck %s, behind=%s")
        :format(cfg.prices, cfg.from, cfg.to, tostring(cfg.ct or 100), cfg.luck or "average", cfg.behind or "next"))
    local found = false
    local rows = {}
    for _, prof in ipairs(ids) do
        local name = SW.Data.professions[prof][1]
        if which == "all" or name:lower():find(which, 1, true) == 1 or tostring(prof) == which then
            found = true
            local opts = H.opts(prices, cfg.from, cfg.to)
            local route = SW.Solver.Solve(prof, opts)
            if not (route and route.steps and #route.steps > 0) then
                print(name .. ": no route")
            else
                local t0 = os.clock()
                local res = Sim.simulate(SW, prof, route, opts, { runs = cfg.runs, seed = cfg.seed, behind = cfg.behind })
                print("")
                Sim.report(("%s %d-%d"):format(name, route.steps[1].from, route.steps[#route.steps].to), res, spells,
                           items, { steps = cfg.steps ~= 0 })
                if route.gapAt then print(("  NOTE    the route stops at %d: nothing known gives skill there"):format(route.gapAt)) end
                print(("  (%.1fs)"):format(os.clock() - t0))
                rows[#rows + 1] = { name = name, res = res }
            end
        end
    end
    if not found then
        print("no profession matches '" .. which .. "'")
        os.exit(1)
    end
    if #rows > 1 then
        print("")
        print("SUMMARY            plan x   sim x  bias    every cast   plan cost    sim net    bias   list cost  sim gross    bias  list short")
        local pc, sc, pk, sk, pl, sg, ca = 0, 0, 0, 0, 0, 0, 0
        for _, r in ipairs(rows) do
            local p, s = r.res.plan, r.res
            print(("%-16s %7d %7.1f %s %10.1f %11s %10s %s %10s %10s %s %8.1f%%"):format(r.name, p.crafts, s.crafts.mean,
                pct(p.crafts - s.crafts.mean, s.crafts.mean), s.casts.mean, gold(p.cost), gold(s.net.mean),
                pct(p.cost - s.net.mean, math.abs(s.net.mean)), gold(p.list), gold(s.gross.mean),
                pct(p.list - s.gross.mean, s.gross.mean), 100 * s.short.rate))
            pc, sc, pk, sk = pc + p.crafts, sc + s.crafts.mean, pk + p.cost, sk + s.net.mean
            pl, sg, ca = pl + p.list, sg + s.gross.mean, ca + s.casts.mean
        end
        print(("%-16s %7d %7.1f %s %10.1f %11s %10s %s %10s %10s %s"):format("TOTAL", pc, sc, pct(pc - sc, sc), ca,
            gold(pk), gold(sk), pct(pk - sk, math.abs(sk)), gold(pl), gold(sg), pct(pl - sg, sg)))
        print("bias = plan over simulated mean. plan x / plan cost are the route's own totals (route.crafts, route.cost).")
    end
end

if arg and arg[0] and arg[0]:gsub("\\", "/"):match("([^/]+)$") == "sim.lua" then
    main(arg)
end

return Sim
