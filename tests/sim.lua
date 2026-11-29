-- Monte Carlo player: follows a route from SW.Solver.Solve craft by craft, with the game's skill-up odds,
-- and reports what it really took against what the route planned.
--
--   lua5.1 tests/sim.lua [profession|all] [runs=2000] [seed=1] [prices=tests/prices/latest.lua]
--                        [ct=<CRAFT_TIME>] [from=1] [to=300] [luck=average] [behind=next|grind] [steps=0]
--                        [root=<addon folder>] [audit=1]
--   lua5.1 tests/sim.lua selftest          checks the simulator itself (random numbers, known answers, books)
--   e.g.  lua5.1 tests/sim.lua tailoring runs=5000        lua5.1 tests/sim.lua all ct=300 steps=0
--   (run from the repo root; LuaJIT works too and gives the same numbers, about five times faster)
--   The addon it plays is the harness's: root=, else PI_ROOT, else the working tree's ProjectIncome.
--
-- As a module:  local Sim = dofile("tests/sim.lua")
--               local res = Sim.simulate(SW, prof, route, opts, { runs = 500, seed = 1 })
--               res.crafts / res.casts / res.gross / res.net  are Sim.stats (mean, sd, se, q(p), cdf(v));
--               res.perRun.crafts / .casts / .gross / .net are the same, run by run, in the order played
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
--     as cheapest crafted ("craft") is crafted (and its craft can give a point, which the plan does not
--     count); everything else is bought, one craft's worth at a time, at the price the route itself used:
--     the fixture's market price, or a vendor's where that is lower.
--   * Products: kept while a later step uses them, else sold to a vendor at the item's sell price
--     (Data/Items.lua field 2). What is left of a kept product is sold once nothing later uses it.
--   * Tools and recipes a step needs first are bought or made once, at the route's own price.
--
-- CRAFTS are the crafts of the steps' own recipes (what route.crafts counts); CASTS add the intermediates
-- made for them and the tools. GOLD: gross = copper spent on materials (and prerequisites); net = gross
-- less vendor sales; profit = what the steps that sold for more than they cost brought in (the plan counts
-- such a craft as free, never as a gain, so its cost is over the net by that much before anything else).
-- THE LIST is the route's shopping list for a fresh character: every step's materials that are not made
-- earlier in the route, plus the prerequisites. A run is SHORT when it needs more of any line than that.
local Sim = {}

local floor, ceil, max, min, sqrt, abs = math.floor, math.ceil, math.max, math.min, math.sqrt, math.abs

-- recipe row fields (Data/Recipes.lua)
local F_SPELL, F_ITEM, F_QTY, F_YELLOW, F_GREY, F_UPS, F_MATS = 1, 2, 3, 5, 6, 7, 10

local GUARD = 50000        -- crafts in one step before it is called stuck

------------------------------------------------------------------------------------------------- random
-- L'Ecuyer's combined generator (1988): two multiplicative generators, period about 2.3e18. Every product
-- stays under 2^53, so it is exact in doubles and gives the same stream on Lua 5.1, LuaJIT and in game.
local M1, A1, M2, A2 = 2147483563, 40014, 2147483399, 40692
local function lecuyer(s1, s2)             -- s1 in 1..M1-1, s2 in 1..M2-1
    return function()
        s1 = (A1 * s1) % M1
        s2 = (A2 * s2) % M2
        local z = s1 - s2
        if z < 1 then z = z + (M1 - 1) end
        return z / M1                      -- strictly between 0 and 1
    end
end

--- A generator of uniform numbers in (0, 1) from one or two integer seeds.
function Sim.rng(seed, seed2)
    seed = floor(seed or 1)
    local g = lecuyer(seed % (M1 - 1) + 1, floor(seed2 or (seed * 7 + 3)) % (M2 - 1) + 1)
    for _ = 1, 30 do g() end               -- nearby seeds start far apart
    return g
end

--- A source of independent generators, one per call: the simulator takes one for each run, so run 37 is
--- the same run 37 whether 500 or 5000 are played. Each is seeded with two numbers DRAWN from a master
--- generator. Seeding run k by a formula in k (seed + k * constant) is what the first version of this file
--- did, and it is wrong for this kind of generator: the n-th number of run k is then an arithmetic
--- progression in k, the runs are not independent, and the mean of 300 Tailoring runs scattered 1.7 times
--- wider from seed to seed than its own standard error said (selftest checks this now).
function Sim.streams(seed)
    local m = Sim.rng(seed)
    m = Sim.rng(floor(m() * (M1 - 1)), floor(m() * (M2 - 1)))      -- once through its own output
    return function()
        local a = floor(m() * (M1 - 1))
        local b = floor(m() * (M2 - 1))
        return lecuyer(a % (M1 - 1) + 1, b % (M2 - 1) + 1)
    end
end

-------------------------------------------------------------------------------------------------- stats
--- mean, sample standard deviation, standard error and quantiles of a list of numbers.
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

------------------------------------------------------------------------------------------------ harness
--- tests/harness.lua, reading the addon from `root` (nil: PI_ROOT, else the working tree's ProjectIncome).
--- The harness takes its root from the environment as it loads, so that is where it is told.
function Sim.harness(root)
    if not root or root == "" then return dofile("tests/harness.lua") end
    local getenv = os.getenv
    os.getenv = function(name)
        if name == "PI_ROOT" then return root end
        return getenv(name)
    end
    local ok, H = pcall(dofile, "tests/harness.lua")
    os.getenv = getenv
    if not ok then error(H, 0) end
    return H
end

--- The solver's CRAFT_TIME as its source has it, and the harness patch that makes it `ct` (nil when it is
--- that already). Read from the file, not assumed to be 100: the solver under test may have moved it.
function Sim.craftTime(H, ct)
    local fh = assert(io.open(H.ROOT .. "/Core/Solver.lua", "rb"))
    local src = fh:read("*a")
    fh:close()
    local line, value = src:match("\n(local CRAFT_TIME = ([%d%.]+))")
    assert(line, H.ROOT .. "/Core/Solver.lua has no line 'local CRAFT_TIME = <number>': it cannot be swept")
    value = tonumber(value)
    if ct == nil or ct == value then return value, nil end
    return value, { ["Core/Solver.lua"] = { { line, "local CRAFT_TIME = " .. ("%.14g"):format(ct) } } }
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

    -- the one price each bought item has in this route (for the books, and for what a short list costs)
    local buyUnit = {}
    local function noteUnit(id, unit)
        if buyUnit[id] and abs(buyUnit[id] - unit) > 1e-6 then
            warn(("item %d is bought at two prices in one route (%s and %s)"):format(id, tostring(buyUnit[id]), tostring(unit)))
        end
        buyUnit[id] = unit
    end

    -- An input of a craft: { id, n (per craft), mode, unit | maker }
    --   buy    bought at `unit`
    --   craft  the plan priced it as cheapest crafted: made from its own materials
    --   made   made earlier in the route (a make-first step): from the bags, made again when they run out
    -- `src` and `unit` are the route's own (a step material's priceSource and unit); without them the
    -- route's pricer is asked, as for what an intermediate is itself made of.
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
        for j = 1, #mats, 2 do mk.inputs[#mk.inputs + 1] = inputFor(mats[j], mats[j + 1], nil, nil, depth + 1) end
        return mk
    end
    function inputFor(id, n, src, unit, depth)
        if src == nil then unit, src = price(id) end
        local inp = { id = id, n = n }
        if src == "made" or src == "craft" then
            inp.maker = makerFor(id, depth or 0)
            if inp.maker then
                inp.mode = src
                return inp
            end
            warn(("item %d should be made but no recipe was found: bought instead"):format(id))
            unit, src = nil, "unknown"
        end
        inp.mode = "buy"
        if src ~= "ah" and src ~= "vendor" then unit = shopPrice(id) end
        if not unit then
            unit, inp.unpriced = 0, true
            warn(("item %d has no price: counted as free"):format(id))
        end
        inp.unit = unit
        noteUnit(id, unit)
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
                    warnings = warnings, list = list, listUnit = listUnit, buyUnit = buyUnit, rowBySpell = rowBySpell }
    local planExpected, planList, planCasts, planPrereq, planStepCost = 0, 0, 0, 0, 0
    local expCasts, expCost, expCostKnown = 0, 0, true
    for i, s in ipairs(steps) do
        local cs = { i = i, from = s.from, to = s.to, spell = s.spell, item = s.item or 0, qty = max(1, s.qty or 1),
                     ups = s.ups or 1, chance = chanceTable(s.yellow, s.grey), learn = s.learn or 1,
                     planCrafts = s.crafts or 0, planExpected = s.attempts, planCost = s.cost,
                     planAvgCost = s.costEach and s.costEach * (s.attempts or s.crafts or 0) or nil,
                     inputs = {}, prereqs = {}, kind = "skill" }
        local item = cs.item > 0 and facts[cs.item]
        cs.sell = item and item[2] or 0
        local srcOf, unitOf, stepList = {}, {}, 0
        for _, m in ipairs(s.mats or {}) do
            srcOf[m.id], unitOf[m.id] = m.priceSource, m.unit
            if m.priceSource ~= "made" then
                addList(m.id, m.count or 0, m.unit)
                stepList = stepList + (m.count or 0) * (m.unit or 0)
            end
        end
        cs.planList = stepList
        local hidden, perCraft = 0, 0     -- intermediate crafts: for the planned count, and per craft
        if s.make then
            -- intermediates made on the way; step.mats is the expanded row, so the recipe's own inputs
            -- are step.direct
            cs.inter = {}
            for _, m in ipairs(s.make) do
                local mk = { item = m.item, spell = m.spell, qty = max(1, m.qty or 1), ups = m.ups or 1,
                             learn = m.learn or 1, chance = chanceTable(m.yellow, m.grey), inputs = {} }
                local mm = m.mats or {}
                for j = 1, #mm, 2 do
                    mk.inputs[#mk.inputs + 1] = inputFor(mm[j], mm[j + 1], srcOf[mm[j]], unitOf[mm[j]])
                end
                cs.inter[#cs.inter + 1] = { maker = mk, units = m.per * mk.qty }
                hidden = hidden + ceil(cs.planCrafts * m.per - 1e-6)
                perCraft = perCraft + m.per
                -- the route's own word on when this recipe can be learned (its make-first steps use it)
                local info = route.makers and route.makers[m.item]
                if info and info.learn and info.learn > s.from then
                    warn(("step %d (%d-%d) makes item %d on the way from %d, but the route's own learn rank for that recipe is %d")
                        :format(i, s.from, s.to, m.item, s.from, info.learn))
                end
            end
            local ids = {}
            for id in pairs(s.direct or {}) do ids[#ids + 1] = id end
            table.sort(ids)
            for _, id in ipairs(ids) do
                cs.inputs[#cs.inputs + 1] = inputFor(id, s.direct[id], srcOf[id], unitOf[id])
            end
        else
            for _, m in ipairs(s.mats or {}) do
                cs.inputs[#cs.inputs + 1] = inputFor(m.id, m.per, m.priceSource, m.unit)
            end
        end
        for _, inp in ipairs(cs.inputs) do
            hidden = hidden + cs.planCrafts * inp.n * hiddenCasts(inp)
            perCraft = perCraft + inp.n * hiddenCasts(inp)
        end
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
                    -- its materials are bought at the route's price, whatever that price is made of
                    -- (the second books need it: a rod's Strange Dust is bought like a step's)
                    noteUnit(m.id, m.unit or 0)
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
        local avg = s.attempts or s.crafts or 0
        planExpected = planExpected + avg
        planList = planList + stepList
        planCasts = planCasts + cs.planCrafts + hidden
        planStepCost = planStepCost + (s.cost or 0)
        expCasts = expCasts + avg * (1 + perCraft)
        if cs.planAvgCost then expCost = expCost + cs.planAvgCost else expCostKnown = false end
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

    local planListTotal, prereqSim = planList, 0
    for _, cs in ipairs(model.steps) do
        for _, pq in ipairs(cs.prereqs) do prereqSim = prereqSim + pq.cost end
    end
    planListTotal = planListTotal + prereqSim
    model.plan = {
        crafts = route.crafts,              -- what the route shows: its crafts, luck included
        expected = planExpected,            -- the planner's own average (sum of step.attempts)
        casts = planCasts,                  -- route.crafts plus the intermediates those crafts need made
        expectedCasts = expCasts,           -- the same at the planner's average
        cost = route.cost or route.knownCost, costKnown = route.cost ~= nil,
        stepCost = planStepCost, prereqCost = planPrereq,
        -- the planner's average cost: each step's cost a craft times its average crafts, and the prerequisites
        expectedCost = expCost + planPrereq, expectedCostKnown = expCostKnown,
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
--- cfg.audit keeps a second set of books for every run - the crafts of each recipe, counted, times the
--- recipe's own row in Data/Recipes.lua - and fails if the gold the player paid is not what those say.
function Sim.play(model, cfg)
    cfg = cfg or {}
    local N, seed = cfg.runs or 2000, cfg.seed or 1
    local grind = cfg.behind == "grind"
    local audit = cfg.audit
    local steps, target, sellOf = model.steps, model.target, model.sellOf
    local nsteps = #steps
    local list = model.list

    local tCrafts, tCasts, tGross, tIncome, tNet, tExtra, tSpare, tProfit = {}, {}, {}, {}, {}, {}, {}, {}
    local sCrafts, sInter, sGross, sIncome, sNet, sEnd = {}, {}, {}, {}, {}, {}
    local behindRuns, behindPts, forcedSum = {}, {}, {}
    for i = 1, nsteps do
        sCrafts[i], sInter[i], sGross[i], sIncome[i], sNet[i], sEnd[i] = {}, {}, {}, {}, {}, {}
        behindRuns[i], behindPts[i], forcedSum[i] = 0, 0, 0
    end
    local shortRuns, shortBy, shortUnits, usedSum = 0, {}, {}, {}
    local unfinished, stuck, bopIncome, belowLearn = 0, 0, 0, 0
    local prereqCost, prereqCasts = 0, 0
    local audited = 0

    -- the run in progress
    local rnd, skill, inv, used, spare, origin
    local gross, inter, main = 0, 0, 0
    local cur = 0
    local castsOf, soldOf, keptOf            -- audit: crafts by spell, units sold, tools kept

    local obtain
    -- one craft of an intermediate
    local function craft(mk, listed)
        local inputs = mk.inputs
        for j = 1, #inputs do obtain(inputs[j], inputs[j].n, listed) end
        inter = inter + 1
        if castsOf then castsOf[mk.spell] = (castsOf[mk.spell] or 0) + 1 end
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
        if castsOf then castsOf[cs.spell] = (castsOf[cs.spell] or 0) + 1 end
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

    local nextStream = Sim.streams(seed)
    for k = 1, N do
        rnd = nextStream()
        skill, inv, used, spare, origin = model.from, {}, {}, {}, {}
        for id, n in pairs(model.have) do inv[id] = n end
        if audit then castsOf, soldOf, keptOf = {}, {}, {} end
        local runCrafts, runCasts, runGross, runIncome = 0, 0, 0, 0
        local runPrereqBought = 0
        local stepGross, stepIncome = {}, {}
        for i = 1, nsteps do stepIncome[i] = 0 end
        for i = 1, nsteps do
            local cs = steps[i]
            cur, gross, inter, main = i, 0, 0, 0
            -- the recipe or tool it needs first
            for _, pq in ipairs(cs.prereqs) do
                prereqCost = prereqCost + pq.cost
                runGross = runGross + pq.cost
                for _, u in ipairs(pq.uses) do used[u[1]] = (used[u[1]] or 0) + u[2] end
                if pq.casts > 0 then
                    prereqCasts = prereqCasts + pq.casts
                    runCasts = runCasts + pq.casts
                    if castsOf and pq.spell then
                        castsOf[pq.spell] = (castsOf[pq.spell] or 0) + 1
                        keptOf[pq.item] = (keptOf[pq.item] or 0) + 1
                    end
                    local p = pq.chance and pq.chance[skill] or 0
                    if p >= 1 or (p > 0 and rnd() < p) then skill = min(target, skill + (pq.ups or 1)) end
                else
                    runPrereqBought = runPrereqBought + pq.cost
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
                    if soldOf then soldOf[id] = (soldOf[id] or 0) + n end
                    inv[id] = nil
                end
            end
            stepGross[i] = gross
            sCrafts[i][k], sInter[i][k], sEnd[i][k] = main, inter, skill
            runCrafts, runCasts, runGross = runCrafts + main, runCasts + main + inter, runGross + gross
        end
        if skill < target then unfinished = unfinished + 1 end
        local runProfit = 0       -- what the steps that sold for more than they cost brought in
        for i = 1, nsteps do
            local net = stepGross[i] - stepIncome[i]
            sGross[i][k], sIncome[i][k], sNet[i][k] = stepGross[i], stepIncome[i], net
            runIncome = runIncome + stepIncome[i]
            if net < 0 then runProfit = runProfit - net end
        end
        tCrafts[k], tCasts[k], tGross[k], tIncome[k], tNet[k] = runCrafts, runCasts, runGross, runIncome, runGross - runIncome
        tProfit[k] = runProfit
        if audit then
            -- THE SECOND BOOKS. What every craft uses and makes, from the recipe rows alone:
            --   bought = used + sold + kept (tools) - made - held at the start,   for every item
            -- and the gold is that many of each at its price, plus the recipes and tools bought outright.
            local usedN, madeN = {}, {}
            for spell, n in pairs(castsOf) do
                local row = model.rowBySpell[spell]
                assert(row, "audit: no recipe row for spell " .. tostring(spell))
                local mats = row[F_MATS]
                for j = 1, #mats, 2 do usedN[mats[j]] = (usedN[mats[j]] or 0) + n * mats[j + 1] end
                if row[F_ITEM] > 0 then madeN[row[F_ITEM]] = (madeN[row[F_ITEM]] or 0) + n * max(1, row[F_QTY]) end
            end
            local ids = {}
            for id in pairs(usedN) do ids[id] = true end
            for id in pairs(madeN) do ids[id] = true end
            for id in pairs(soldOf) do ids[id] = true end
            local expectGross, expectIncome = runPrereqBought, 0
            for id in pairs(ids) do
                local bought = (usedN[id] or 0) + (soldOf[id] or 0) + (keptOf[id] or 0) - (madeN[id] or 0)
                    - (model.have[id] or 0)
                assert(bought > -1e-6, ("audit: run %d ends with %g of item %d unaccounted for"):format(k, -bought, id))
                if bought > 1e-6 then
                    local unit = model.buyUnit[id]
                    assert(unit, ("audit: run %d bought %g of item %d, which has no buying price"):format(k, bought, id))
                    expectGross = expectGross + bought * unit
                end
                expectIncome = expectIncome + (soldOf[id] or 0) * (sellOf(id))
            end
            assert(abs(expectGross - runGross) <= 1e-6 * max(1, abs(runGross)),
                ("audit: run %d paid %.4f, the recipe rows say %.4f"):format(k, runGross, expectGross))
            assert(abs(expectIncome - runIncome) <= 1e-6 * max(1, abs(runIncome)),
                ("audit: run %d sold for %.4f, the recipe rows say %.4f"):format(k, runIncome, expectIncome))
            for id, n in pairs(inv) do
                assert(n == 0, ("audit: run %d ends with %g of item %d in the bags"):format(k, n, id))
            end
            audited = audited + 1
        end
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
        income = Sim.stats(tIncome), net = Sim.stats(tNet), profit = Sim.stats(tProfit),
        perRun = { crafts = tCrafts, casts = tCasts, gross = tGross, net = tNet },
        prereqCost = prereqCost / N, prereqCasts = prereqCasts / N,
        short = { rate = shortRuns / N, extra = Sim.stats(tExtra), spare = Sim.stats(tSpare), items = {} },
        unfinished = unfinished, stuck = stuck, bopIncome = bopIncome / N, belowLearn = belowLearn / N,
        audited = audited, steps = {}, warnings = model.warnings,
    }
    for i = 1, nsteps do
        local cs = steps[i]
        res.steps[i] = {
            i = i, from = cs.from, to = cs.to, spell = cs.spell, kind = cs.kind, makes = cs.inter ~= nil,
            planCrafts = cs.planCrafts, planExpected = cs.planExpected, planCost = cs.planCost,
            planAvgCost = cs.planAvgCost, planList = cs.planList, planInter = cs.planInter,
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
    if not whole or abs(whole) < 1e-9 then return "   n/a" end
    return ("%+5.1f%%"):format(100 * part / abs(whole))
end
Sim.pct = pct

--- Prints one route's result. `spells`, `items`: names from the harness (H.names()). cfg.steps = false
--- leaves out the per-step tables; cfg.items is how many list lines to show (default 6).
function Sim.report(title, res, spells, items, cfg)
    cfg = cfg or {}
    local out = cfg.print or print
    local plan = res.plan
    out(("%s   %d runs, seed %d"):format(title, res.runs, res.seed))
    if cfg.steps ~= false then
        local function label(s)
            local tag = s.kind == "makefirst" and "F" or s.kind == "merged" and "F+" or s.makes and "M" or ""
            return ("  %2d%-2s %3d-%-3d  %-28s"):format(s.i, tag, s.from, s.to,
                ((spells and spells[s.spell]) or tostring(s.spell)):sub(1, 28))
        end
        out("  CRAFTS by step                              |  plan   avg* |    sim     sd   p10   p50   p90 | plan-sim  avg*-sim | +made")
        for _, s in ipairs(res.steps) do
            local avg = s.planExpected or s.planCrafts
            out(("%s | %5d %6.1f | %6.1f %6.1f %5.0f %5.0f %5.0f | %+8.1f  %+8.1f | %5.1f"):format(
                label(s), s.planCrafts, avg, s.crafts.mean, s.crafts.sd, s.crafts.q(0.1), s.crafts.q(0.5),
                s.crafts.q(0.9), s.planCrafts - s.crafts.mean, avg - s.crafts.mean, s.inter.mean))
        end
        out("  GOLD by step                                |  plan cost    avg* |  sim NET       sd      p10      p90 |      list | sim GROSS       sd      p10      p90")
        for _, s in ipairs(res.steps) do
            out(("%s | %9s %9s | %9s %8s %8s %8s | %9s | %9s %8s %8s %8s"):format(
                label(s), gold(s.planCost), gold(s.planAvgCost), gold(s.net.mean), gold(s.net.sd), gold(s.net.q(0.1)),
                gold(s.net.q(0.9)), gold(s.planList), gold(s.gross.mean), gold(s.gross.sd), gold(s.gross.q(0.1)),
                gold(s.gross.q(0.9))))
        end
        if plan.prereqCost > 0 or res.prereqCost > 0 then
            out(("      recipes and tools bought or made first    | %9s %9s | %9s %38s %9s"):format(
                gold(plan.prereqCost), gold(plan.prereqCost), gold(res.prereqCost), "|", gold(res.prereqCost)))
        end
        out("        F make-first step   F+ make-first merged with a run for skill   M makes its intermediates on the way")
        out("        plan: step.crafts and step.cost as shown (luck included)   avg*: the planner's own average (step.attempts)")
        out("        NET: materials less vendor sales, the sales credited to the step that made the item   +made: intermediate crafts")
    end
    out(("  CRAFTS  plan %d (planner's average %.1f)   sim mean %.1f  sd %.1f  p10 %.0f  p50 %.0f  p90 %.0f   plan is %s of sim (its %.0fth percentile), the average %s")
        :format(plan.crafts, plan.expected, res.crafts.mean, res.crafts.sd, res.crafts.q(0.1), res.crafts.q(0.5),
                res.crafts.q(0.9), pct(plan.crafts - res.crafts.mean, res.crafts.mean), 100 * res.crafts.cdf(plan.crafts),
                pct(plan.expected - res.crafts.mean, res.crafts.mean)))
    out(("  CASTS   every craft, intermediates and tools too: plan %.0f (average %.1f)   sim mean %.1f  sd %.1f  p10 %.0f  p50 %.0f  p90 %.0f")
        :format(plan.casts + res.prereqCasts, plan.expectedCasts + res.prereqCasts, res.casts.mean, res.casts.sd,
                res.casts.q(0.1), res.casts.q(0.5), res.casts.q(0.9)))
    out(("  NET     plan cost %s%s (steps %s + recipes and tools %s; planner's average %s)   sim mean %s  sd %s  p10 %s  p50 %s  p90 %s   plan is %s of sim, the average %s")
        :format(gold(plan.cost), plan.costKnown and "" or " (some unpriced)", gold(plan.stepCost), gold(plan.prereqCost),
                gold(plan.expectedCost), gold(res.net.mean), gold(res.net.sd), gold(res.net.q(0.1)), gold(res.net.q(0.5)),
                gold(res.net.q(0.9)), pct(plan.cost - res.net.mean, res.net.mean),
                pct(plan.expectedCost - res.net.mean, res.net.mean)))
    if res.profit.mean > 0 then
        -- the plan never counts a craft under nothing (ONE ROUTE in Solver.lua): what that leaves out
        out(("  PROFIT  steps that sell for more than they cost bring in %s a run, which the plan counts as nothing: with it the planner's average would be %s, %s of sim")
            :format(gold(res.profit.mean), gold(plan.expectedCost - res.profit.mean),
                    pct(plan.expectedCost - res.profit.mean - res.net.mean, res.net.mean)))
    end
    out(("  GROSS   shopping list %s   sim mean %s  sd %s  p10 %s  p50 %s  p90 %s   list is %s of sim; vendor sales mean %s")
        :format(gold(plan.list), gold(res.gross.mean), gold(res.gross.sd), gold(res.gross.q(0.1)), gold(res.gross.q(0.5)),
                gold(res.gross.q(0.9)), pct(plan.list - res.gross.mean, res.gross.mean), gold(res.income.mean)))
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

----------------------------------------------------------------------------------------------- selftest
-- Checks of the simulator itself, on things whose answer is known without it. Returns true, or false and
-- prints what failed.
function Sim.selftest(H, out)
    out = out or print
    local fails = 0
    local function check(ok, what, detail)
        out(("  %s  %s%s"):format(ok and "ok  " or "FAIL", what, detail and ("   " .. detail) or ""))
        if not ok then fails = fails + 1 end
    end

    -- 1. the random numbers: uniform, and the same on every Lua
    do
        local g = Sim.rng(12345)
        local first = { g(), g(), g() }
        local n, sum, sq, bins, lag, prev = 200000, 0, 0, {}, 0, 0.5
        for i = 1, 20 do bins[i] = 0 end
        g = Sim.rng(7)
        for _ = 1, n do
            local u = g()
            sum, sq = sum + u, sq + u * u
            bins[floor(u * 20) + 1] = bins[floor(u * 20) + 1] + 1
            lag = lag + (u - 0.5) * (prev - 0.5)
            prev = u
        end
        local mean, var = sum / n, sq / n - (sum / n) ^ 2
        local chi = 0
        for i = 1, 20 do chi = chi + (bins[i] - n / 20) ^ 2 / (n / 20) end
        check(abs(mean - 0.5) < 0.003 and abs(var - 1 / 12) < 0.001, "uniform numbers: mean and variance",
            ("mean %.4f  variance %.4f (1/12 = 0.0833)"):format(mean, var))
        check(chi < 43.8, "uniform numbers: 20 bins, chi-square under the 0.1% line (43.8)", ("%.1f"):format(chi))
        check(abs(lag / n * 12) < 0.01, "uniform numbers: one does not predict the next", ("correlation %.4f"):format(lag / n * 12))
        -- pinned: these three must never change, or old results cannot be reproduced
        check(("%.12f %.12f %.12f"):format(first[1], first[2], first[3]) == "0.137384404744 0.106762202491 0.304450855999",
            "the stream of seed 12345 is the pinned one", ("%.12f %.12f %.12f"):format(first[1], first[2], first[3]))
    end

    -- 2. runs are independent: the mean of 200 runs, drawn again for 150 seeds, must scatter as widely as
    --    its standard error says and no wider (the first version of this file failed this at 1.7)
    do
        local probs = {}
        for r = 1, 60 do probs[r] = 0.2 + 0.8 * ((r * 37) % 60) / 60 end
        local mu, var = 0, 0
        for r = 1, 60 do mu, var = mu + 1 / probs[r], var + (1 - probs[r]) / probs[r] ^ 2 end
        local zs = {}
        for seed = 1, 150 do
            local nextStream = Sim.streams(seed)
            local total = 0
            for _ = 1, 200 do
                local rnd = nextStream()
                for r = 1, 60 do
                    local n = 1
                    while rnd() >= probs[r] do n = n + 1 end
                    total = total + n
                end
            end
            zs[seed] = (total / 200 - mu) / sqrt(var / 200)
        end
        local st = Sim.stats(zs)
        check(abs(st.mean) < 0.3 and st.sd > 0.8 and st.sd < 1.22, "runs are independent draws",
            ("z of the mean over 150 seeds: mean %+.2f  sd %.2f  (1.00 when independent)"):format(st.mean, st.sd))
    end

    if not H then return fails == 0 end

    -- 3. a made-up profession, planned by the real solver, with answers known by hand
    local SW = H.newSW()
    local PROF = 990001
    local A, B, C, D, E, CLOTH, BOLT, SHIRT, THREAD = 990101, 990102, 990103, 990104, 990105, 990201, 990202, 990203, 990204
    SW.Data.items[A] = { 0, 30, 20, false, 1 }          -- sells for 30c
    SW.Data.items[B] = { 0, 0, 20, false, 1 }
    SW.Data.items[C] = { 0, 7, 20, false, 1 }
    SW.Data.items[CLOTH] = { 10, 1, 20, false, 1 }      -- a vendor has it for 10c
    SW.Data.items[THREAD] = { 0, 1, 20, false, 1 }      -- auction house only (40c in the prices below)
    SW.Data.items[BOLT] = { 0, 5, 20, false, 1 }
    SW.Data.items[SHIRT] = { 0, 60, 20, false, 1 }
    local prices = { [THREAD] = 40 }
    local function solve(rows, from, to)
        SW.Data.professions[PROF] = { "Selftest", rows }
        local opts = H.opts(prices, from, to)
        local route = SW.Solver.Solve(PROF, opts)
        assert(route and route.steps and #route.steps > 0, "selftest: the solver gave no route")
        return route, opts
    end
    -- 3a. always orange: 50 crafts, 2 cloth each, each product sold for 30c
    do
        local route, opts = solve({ { 990001, A, 1, 1, 400, 500, 1, "t", 0, { CLOTH, 2 }, 0, false, {} } }, 1, 51)
        local res = Sim.simulate(SW, PROF, route, opts, { runs = 200, seed = 3, audit = true })
        check(res.crafts.mean == 50 and res.crafts.sd == 0, "orange recipe 1-51: exactly 50 crafts", ("%.2f"):format(res.crafts.mean))
        check(res.gross.mean == 1000 and res.net.mean == 1000 - 50 * 30 and res.short.rate == 0,
            "its gold: 50 x 2 cloth at 10c, less 50 sold at 30c", ("gross %.0f  net %.0f"):format(res.gross.mean, res.net.mean))
        check(route.cost == 0, "the planner calls the same route free (a profit counts as nothing: ONE ROUTE)",
            ("plan %.0f  sim net %.0f"):format(route.cost or -1, res.net.mean))
    end
    -- 3b. yellow from 10, grey at 30, skill 1 to 25: geometric crafts a point
    do
        local route, opts = solve({ { 990002, B, 1, 1, 10, 30, 1, "t", 0, { CLOTH, 1 }, 0, false, {} } }, 1, 25)
        local mu, var = 9, 0
        for r = 10, 24 do
            local p = (30 - r) / 20
            mu, var = mu + 1 / p, var + (1 - p) / (p * p)
        end
        local res = Sim.simulate(SW, PROF, route, opts, { runs = 20000, seed = 5, audit = true })
        local z = (res.crafts.mean - mu) / sqrt(var / res.runs)
        check(abs(z) < 3.5, "yellow recipe 1-25: mean crafts is the sum of 1/p",
            ("exact %.3f  sim %.3f  (z %+.2f)   planner's average %.3f"):format(mu, res.crafts.mean, z, res.plan.expected))
        check(abs(res.crafts.sd / sqrt(var) - 1) < 0.03, "...and their spread is the geometric one",
            ("exact sd %.3f  sim %.3f"):format(sqrt(var), res.crafts.sd))
        check(abs(res.plan.expected - mu) < 1e-6, "the planner's own average (step.attempts) is the same sum")
        check(abs(res.gross.mean - 10 * res.crafts.mean) < 1e-6, "gold follows the crafts: 10c each")
    end
    -- 3c. two points a craft, three made a craft
    do
        local route, opts = solve({ { 990003, C, 3, 1, 400, 500, 2, "t", 0, { CLOTH, 1 }, 0, false, {} } }, 1, 41)
        local res = Sim.simulate(SW, PROF, route, opts, { runs = 100, seed = 1, audit = true })
        check(res.crafts.mean == 20 and res.income.mean == 20 * 3 * 7, "two points and three items a craft: 20 crafts, 60 sold",
            ("crafts %.1f  sold for %.0f"):format(res.crafts.mean, res.income.mean))
    end
    -- 3d. bolts and shirts: whatever the solver makes of it (bolts first, on the way, or bought), the
    --     books must balance in every run and every run must reach the target
    do
        local rows = {
            { 990004, BOLT, 1, 1, 20, 40, 1, "t", 0, { CLOTH, 2 }, 0, false, {} },
            { 990005, SHIRT, 1, 1, 30, 70, 1, "t", 0, { BOLT, 2, THREAD, 1 }, 0, false, {} },
            { 990006, D, 1, 40, 60, 90, 1, "t", 0, { BOLT, 1, CLOTH, 3 }, 0, false, {} },
        }
        SW.Data.items[D] = { 0, 2, 20, false, 1 }
        local route, opts = solve(rows, 1, 80)
        local res = Sim.simulate(SW, PROF, route, opts, { runs = 3000, seed = 11, audit = true })
        local kinds = {}
        for _, s in ipairs(res.steps) do kinds[#kinds + 1] = (s.kind == "skill" and s.makes and "make" or s.kind) end
        check(res.audited == 3000 and res.unfinished == 0 and res.stuck == 0,
            "bolts and shirts 1-80: every run reaches 80 and its books balance",
            ("%d steps (%s)  crafts %.1f  casts %.1f  net %.0f"):format(#res.steps, table.concat(kinds, ", "),
                res.crafts.mean, res.casts.mean, res.net.mean))
        local res2 = Sim.simulate(SW, PROF, route, opts, { runs = 3000, seed = 11, audit = true })
        check(res2.net.mean == res.net.mean and res2.casts.mean == res.casts.mean and res2.short.rate == res.short.rate,
            "the same seed gives the same answer")
        local res3 = Sim.simulate(SW, PROF, route, opts, { runs = 500, seed = 11 })
        local same = true
        for i = 1, 500 do
            if res3.perRun.net[i] ~= res.perRun.net[i] or res3.perRun.casts[i] ~= res.perRun.casts[i] then same = false break end
        end
        check(same, "500 runs are the first 500 of 3000, run for run")
        local res4 = Sim.simulate(SW, PROF, route, opts, { runs = 500, seed = 12 })
        check(res4.perRun.casts[1] ~= res.perRun.casts[1] or res4.perRun.casts[2] ~= res.perRun.casts[2]
              or res4.perRun.casts[3] ~= res.perRun.casts[3], "another seed gives other runs")
        SW.Data.professions[PROF] = nil
    end

    -- 4. the real routes: the books of every run, for every profession, at the shipped setting
    do
        local real = H.loadPrices("tests/prices/latest.lua")
        if real then
            local SW2 = H.newSW()
            local ids = {}
            for id in pairs(SW2.Data.professions) do ids[#ids + 1] = id end
            table.sort(ids)
            local runs, ok, why = 0, true, nil
            for _, prof in ipairs(ids) do
                local opts = H.opts(real, 1, 300)
                local route = SW2.Solver.Solve(prof, opts)
                local model = Sim.compile(SW2, prof, route, opts)
                for _, behind in ipairs({ "next", "grind" }) do
                    local good, res = pcall(Sim.play, model, { runs = 150, seed = 2, audit = true, behind = behind })
                    if not good then ok, why = false, SW2.Data.professions[prof][1] .. ": " .. tostring(res) break end
                    runs = runs + res.audited
                end
                if not ok then break end
                -- run for run: 60 runs are the first 60 of 150
                local a = Sim.play(model, { runs = 60, seed = 2 })
                local b = Sim.play(model, { runs = 150, seed = 2 })
                for i = 1, 60 do
                    if a.perRun.net[i] ~= b.perRun.net[i] or a.perRun.casts[i] ~= b.perRun.casts[i] then
                        ok, why = false, ("%s: run %d of 60 is not run %d of 150"):format(SW2.Data.professions[prof][1], i, i)
                        break
                    end
                end
                if not ok then break end
            end
            check(ok, "real routes, all eight professions, behind=next and behind=grind: the books balance in every run, and runs replay",
                why or (runs .. " runs audited"))
        else
            check(false, "tests/prices/latest.lua could not be loaded")
        end
    end
    return fails == 0
end

---------------------------------------------------------------------------------------------------- cli
local function main(argv)
    local cfg = { runs = 2000, seed = 1, prices = "tests/prices/latest.lua", from = 1, to = 300 }
    local which = "all"
    for _, a in ipairs(argv) do
        local k, v = a:match("^(%w+)=(.*)$")
        if k then cfg[k] = tonumber(v) or v else which = a:lower() end
    end
    local H = Sim.harness(cfg.root and tostring(cfg.root))
    if which == "selftest" then
        print("sim.lua self test (addon: " .. H.ROOT .. ")")
        local ok = Sim.selftest(H)
        print(ok and "self test passed" or "SELF TEST FAILED")
        os.exit(ok and 0 or 1)
    end
    local shippedCT, patches = Sim.craftTime(H, tonumber(cfg.ct))
    cfg.ct = tonumber(cfg.ct) or shippedCT
    local SW = H.newSW(cfg.luck and { luck = cfg.luck } or nil, patches)
    local prices = H.loadPrices(cfg.prices)
    assert(prices, "cannot load prices from " .. tostring(cfg.prices))
    local spells, items = H.names()
    local ids = {}
    for id in pairs(SW.Data.professions) do ids[#ids + 1] = id end
    table.sort(ids)
    print(("Monte Carlo of Project Income routes (%s): %s, skill %d-%d, CRAFT_TIME %s%s, luck %s, behind=%s")
        :format(H.ROOT, cfg.prices, cfg.from, cfg.to, tostring(cfg.ct), cfg.ct == shippedCT and " (as shipped)" or "",
                cfg.luck or "average", cfg.behind or "next"))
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
                local res = Sim.simulate(SW, prof, route, opts, { runs = cfg.runs, seed = cfg.seed, behind = cfg.behind,
                                                                  audit = cfg.audit == 1 })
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
        print("SUMMARY          plan x  avg* x   sim x   bias  avg*bias   casts |  plan cost  avg* cost    sim net    bias avg*bias     profit |  list cost  sim gross    bias | list short")
        local pc, pe, sc, pk, pa, sk, pl, sg, ca, pf = 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        for _, r in ipairs(rows) do
            local p, s = r.res.plan, r.res
            local cost = p.cost or 0           -- what it could price, when a material has no price
            print(("%-16s %6d %7.1f %7.1f %s %s %8.1f | %10s %10s %10s %s %s %10s | %10s %10s %s | %8.1f%%"):format(r.name,
                p.crafts, p.expected, s.crafts.mean, pct(p.crafts - s.crafts.mean, s.crafts.mean),
                pct(p.expected - s.crafts.mean, s.crafts.mean), s.casts.mean,
                gold(cost), gold(p.expectedCost), gold(s.net.mean), pct(cost - s.net.mean, s.net.mean),
                pct(p.expectedCost - s.net.mean, s.net.mean), gold(s.profit.mean),
                gold(p.list), gold(s.gross.mean), pct(p.list - s.gross.mean, s.gross.mean), 100 * s.short.rate))
            pc, pe, sc, pk, pa, sk = pc + p.crafts, pe + p.expected, sc + s.crafts.mean, pk + cost, pa + p.expectedCost, sk + s.net.mean
            pl, sg, ca, pf = pl + p.list, sg + s.gross.mean, ca + s.casts.mean, pf + s.profit.mean
        end
        print(("%-16s %6d %7.1f %7.1f %s %s %8.1f | %10s %10s %10s %s %s %10s | %10s %10s %s |"):format("TOTAL", pc, pe, sc,
            pct(pc - sc, sc), pct(pe - sc, sc), ca, gold(pk), gold(pa), gold(sk), pct(pk - sk, sk), pct(pa - sk, sk), gold(pf),
            gold(pl), gold(sg), pct(pl - sg, sg)))
        print("plan x / plan cost: the route's own totals as shown (route.crafts, route.cost: luck included). avg*: the planner's own")
        print("average (sum of step.attempts, and those times each step's cost a craft). bias = that over the simulated mean.")
        print("profit: what steps that sell for more than they cost bring in a run; the plan counts those crafts as free, not as a gain.")
        print("casts: every craft, with the intermediates and tools. list short: runs that needed more of some line than the list has.")
    end
end

if arg and arg[0] and arg[0]:gsub("\\", "/"):match("([^/]+)$") == "sim.lua" then
    main(arg)
end

return Sim
