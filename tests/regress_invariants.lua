-- Regression suite, part 1: what must hold for ANY route from ANY solver, checked on every profession in
-- every situation of the matrix (tests/regress.lua, T.SCEN), plus "the same inputs give the same route".
-- The checks themselves are in tests/regress_lib.lua (L.I); they read only the route and the data.
return function(T)
    local L = T.L
    local I = L.I
    local test = T.test

    test("inv.solves", "Every route of the matrix is planned without an error", "any solver", function()
        local list, failed = T.matrix()
        local bag = T.bag()
        for _, e in ipairs(failed) do bag:add("%s: %s", e.label, e.err) end
        return bag:result(("%d routes: %d professions x %d situations"):format(#list, #L.PROFS, #T.MATRIX))
    end)

    local function inv(id, title, source, check)
        test(id, title, source, function()
            local bag, n = T.overMatrix(check)
            return bag:result(n .. " routes")
        end)
    end

    inv("inv.cover", "Steps cover from..to with no gap and no overlap; the route reaches the target or says why not",
        "any solver; CHANGELOG 1.4.3 'skill missing in the middle'", I.cover)
    inv("inv.makeable", "Every step's recipe can be made over its whole range (learnable, not grey, station buildable)",
        "any solver; CHANGELOG 1.5.0 'recipes you can't make yet'; Solver GROUNDED", I.grounded)
    inv("inv.crafts", "Crafts are whole and at least the points divided by the skill-ups a craft can give",
        "any solver; Solver LUCK", I.crafts)
    inv("inv.crafts.sure", "A step with nothing left to chance takes exactly the fewest crafts (10 cloaks, not 19)",
        "CHANGELOG 1.4.0 'make-your-own steps planned one craft per point'", I.sure)
    inv("inv.costs", "Costs are finite and never negative; a step is costed exactly when all its materials are priced",
        "any solver; CHANGELOG 1.5.0 'counts as free, never as a gain'", I.costs)
    inv("inv.totals", "The route's crafts and cost equal the sum of its steps (and what they need first)",
        "any solver", I.totals)
    inv("inv.stepcost", "A step costs its materials at the cheapest known price less what a vendor pays, never under nothing (a make-first step: at most its materials)",
        "Solver ONE ROUTE, craftCost", I.stepcost)
    inv("inv.spend", "The route never says it costs less than it spends (what the list buys, less what a vendor pays for what is made and not used) nor more than its list",
        "any solver; CHANGELOG 1.5.0 'counts as free, never as a gain', 1.4.0 'their cloth is on the bolt step, counted once'", I.spend)
    inv("inv.breaks", "No step runs through a trainer visit (75 / 150 / 225)",
        "Solver 'Ranks a step may not run through'", I.breaks)
    inv("inv.nosplit", "No split steps: one recipe is never two steps side by side, unless a trainer visit parts them",
        "CHANGELOG 1.5.0 'No split steps', 1.5.1 'Bolts in one step'", I.nosplit)
    inv("inv.madefirst", "'Make first' steps make exactly what later steps take ready made (less what is held, plus any for skill)",
        "CHANGELOG 1.4.0 'Bolts first, all of them'; Solver MAKE THEM FIRST", I.madefirst)
    inv("inv.listed", "Everything on a step's list is bought, made by an earlier step, or honestly unknown - never a 'craft' price",
        "CHANGELOG 1.4.0 'Later steps list the bolts as made earlier, not bought'", I.listed)
    inv("inv.sources", "No cooldown crafts, other faction's or unlearnable recipes; a recipe to buy is bought once, at the cheapest price; leather is never made",
        "Solver COOLDOWN, FACTION_ONLY, usable, buyable, GATHERED; CHANGELOG 1.4.2", I.sources)
    inv("inv.prereqs", "A tool or station a step needs is on the route at or before that step",
        "Solver 'Tools: before the first step that needs one'", I.prereqs)
    inv("inv.safe", "An intermediate made on the way is learnable by the planner's ordinary estimate, not only its fallback",
        "Solver LEARN_GAP_FALLBACK 'only where the safe estimate leaves no recipe at all'", I.safeIntermediates)
    inv("inv.fallback", "A step starts below its recipe's ordinary estimate only where nothing else can be learned that gives skill, and says it is an estimate",
        "Solver LEARN_GAP_FALLBACK 'the escape hatch: only where the safe estimate leaves no recipe at all, and always flagged'", I.fallback)
    inv("inv.luck", "The luck setting keeps its promise: one z per route, never under the setting's own, the list lasting as often as promised",
        "CHANGELOG 1.5.3 'The shopping list lasts'; Solver THE WHOLE LIST", I.luck)

    test("inv.ungrounded", "Solver.Ungrounded returns nothing: from 1 and from mid-skill, with and without known recipes",
        "CHANGELOG 1.5.0; Core/SelfTest.lua 'grounded'", function()
        local bag, n = T.bag(), 0
        for _, name in ipairs({ "game 1-300", "game 87-300", "game 150-300", "plain 1-300", "game known@300 1-300",
                                "game known@231 1-300", "game known@231 120-300", "plain known@231 1-300" }) do
            for _, prof in ipairs(L.PROFS) do
                local e = T.entry(prof, name)
                if e.route then
                    n = n + 1
                    for _, b in ipairs(e.SW.Solver.Ungrounded(prof, e.route, e.opts)) do
                        bag:add("%s: %s at %d-%d needs %s", e.label, L.spell(b.spell), b.from, b.to, tostring(b.need))
                    end
                end
            end
        end
        return bag:result(n .. " routes")
    end)

    test("inv.ungrounded.teeth", "Solver.Ungrounded does flag a step below its recipe's skill, known or not (the 231 Tailor's bolts at 50)",
        "CHANGELOG 1.5.0 '50-75 Bolt of Runecloth (it needs about 205)'", function()
        local SW, prof = T.SW("game"), 197
        local bolt = L.spellId("Bolt of Runecloth")
        local fake = { steps = { { spell = bolt, from = 50, to = 75 } } }
        local bag = T.bag()
        for _, known in ipairs({ false, true }) do
            local opts = L.gameOpts(SW, prof, T.market, 1, 300,
                known and { known = L.knownAll(SW, prof), realRank = 231 } or nil)
            local bad = SW.Solver.Ungrounded(prof, fake, opts)
            if #bad ~= 1 then
                bag:add("a Bolt of Runecloth step at 50-75 (%s) is not flagged", known and "recipe known at 231" or "unknown")
            elseif bad[1].need < 150 then
                bag:add("flagged, but as needing only %s", tostring(bad[1].need))
            end
        end
        return bag:result("flagged with and without the recipe known")
    end)

    test("inv.targets", "A target of 225 or 275 gives a route that stops there",
        "any solver; Plan.Options 'to = SW.Target(prof)'", function()
        local bag, n = T.bag(), 0
        for _, target in ipairs({ 225, 275 }) do
            for _, prof in ipairs(L.PROFS) do
                local e = T.entry(prof, ("game 1-%d"):format(target))
                if e.route then
                    n = n + 1
                    local r = e.route
                    local last = r.steps[#r.steps]
                    local reach = last and last.to or 1
                    for _, s in ipairs(r.steps) do
                        if s.to > target then bag:add("%s: step %d-%d %s passes %d", e.label, s.from, s.to, L.spell(s.spell), target) end
                    end
                    if reach ~= target and r.gapAt ~= reach then
                        bag:add("%s: ends at %d with no gap reported", e.label, reach)
                    end
                    if r.to and r.to ~= target then bag:add("%s: route.to is %s", e.label, tostring(r.to)) end
                else
                    bag:add("%s: %s", e.label, tostring(e.err))
                end
            end
        end
        return bag:result(n .. " routes end exactly at their target")
    end)

    test("inv.edges", "Degenerate ranges plan without an error: 300-300, 299-300, 1-2, a target below the start",
        "any solver", function()
        local bag, n = T.bag(), 0
        local SW = T.SW("game")
        for _, prof in ipairs(L.PROFS) do
            for _, range in ipairs({ { 300, 300 }, { 299, 300 }, { 1, 2 }, { 200, 150 }, { 74, 76 } }) do
                local opts = L.gameOpts(SW, prof, T.market, range[1], range[2])
                local label = ("%s %d-%d"):format(T.profName(prof), range[1], range[2])
                local ok, route = pcall(T.solve, SW, prof, opts, label)
                n = n + 1
                if not ok then
                    bag:add("%s", tostring(route))
                elseif not (route and route.steps) then
                    bag:add("%s: no route table", label)
                else
                    local e = { SW = SW, prof = prof, opts = opts, route = route, label = label }
                    if range[2] <= range[1] then
                        if #route.steps > 0 then bag:add("%s: %d steps for no skill", label, #route.steps) end
                    else
                        for _, check in ipairs({ I.cover, I.crafts, I.costs, I.totals, I.breaks }) do
                            for _, s in ipairs(check(e)) do bag:add("%s: %s", label, s) end
                        end
                    end
                end
            end
        end
        return bag:result(n .. " ranges")
    end)

    test("inv.inputs", "Planning a route writes nothing to its inputs (the options, the tables in them, the prices)",
        "any solver", function()
        local bag = T.bag()
        local SW = T.SW("game")
        for _, prof in ipairs({ 197, 202, 164 }) do
            local prices = L.copy(T.market)
            local base = T.route(prof, "game 1-300")
            local previous, made, makes = L.remember(base, false)
            local opts = L.gameOpts(SW, prof, prices, 1, 300, { previous = previous, previousMade = made, previousMakes = makes,
                known = {}, owned = {}, haveMats = { [2589] = 40 }, held = { [2589] = 40 } })
            local before, pricesBefore = L.snapshot(opts), L.copy(prices)
            T.solve(SW, prof, opts, T.profName(prof) .. " inputs")
            local same, where = L.sameSnapshot(opts, before)
            if not same then bag:add("%s: the solve changed opts.%s", T.profName(prof), tostring(where)) end
            for id, p in pairs(pricesBefore) do if prices[id] ~= p then bag:add("%s: price of %s changed", T.profName(prof), L.item(id)) break end end
        end
        return bag:result("3 professions, options and prices untouched")
    end)

    ------------------------------------------------------------------------------------------ the same route

    test("inv.same.twice", "The same inputs give the same route: planned again, and by a freshly loaded solver",
        "any solver", function()
        local bag, n = T.bag(), 0
        local fresh = L.newSW(true, { luck = "average" })
        for _, prof in ipairs(L.PROFS) do
            local first, e = T.route(prof, "game 1-300")
            local sig = L.fullSig(first)
            local _, opts = T.SCEN["game 1-300"](prof)
            local again = T.solve(e.SW, prof, opts, e.label .. " again")
            if L.fullSig(again) ~= sig then
                bag:add("%s differs when planned again: %d of 299 points", e.label, (L.diffPoints(first, again, 1, 300)))
            end
            local other = T.solve(fresh, prof, L.gameOpts(fresh, prof, T.market, 1, 300), e.label .. " fresh")
            if L.fullSig(other) ~= sig then
                bag:add("%s differs on a freshly loaded solver: %d of 299 points", e.label, (L.diffPoints(first, other, 1, 300)))
            end
            n = n + 2
        end
        return bag:result(n .. " re-plans identical to the copper")
    end)

    test("inv.same.yield", "Planned in slices in the background (opts.yield) the route is the same as planned in one go",
        "Solver 'opts.yield ... a long route can be spread over several frames'", function()
        local bag, calls = T.bag(), 0
        for _, prof in ipairs({ 171, 197 }) do
            local first, e = T.route(prof, "game 1-300")
            local _, opts = T.SCEN["game 1-300"](prof)
            opts.yield = function() calls = calls + 1 end
            local sliced = T.solve(e.SW, prof, opts, e.label .. " with yield")
            if L.fullSig(sliced) ~= L.fullSig(first) then
                bag:add("%s: %d of 299 points differ when planned with opts.yield", T.profName(prof), (L.diffPoints(first, sliced, 1, 300)))
            end
        end
        if calls == 0 then bag:add("opts.yield was never called: a long route would freeze a frame") end
        return bag:result(("Alchemy and Tailoring identical; yield called %d times"):format(calls))
    end)

    -- the first step two route lines (L.shape) disagree on
    local function firstDifference(a, b)
        local pa, pb = {}, {}
        for part in (a .. ", "):gmatch("(.-), ") do pa[#pa + 1] = part end
        for part in (b .. ", "):gmatch("(.-), ") do pb[#pb + 1] = part end
        for i = 1, math.max(#pa, #pb) do
            if pa[i] ~= pb[i] then return tostring(pa[i]), tostring(pb[i]) end
        end
        return "(same steps, other counts or costs)", "(same steps, other counts or costs)"
    end

    -- The fingerprint routes (T.FINGERPRINT) as another process plans them, compared with this one's:
    -- `interp` runs this suite with --fingerprint (same PI_ROOT, same prices). nil when it cannot be run.
    local function againstProcess(interp, who)
        local script = (arg and arg[0]) or (T.DIR .. "/regress.lua")
        local pipe = io.popen(('%s "%s" --fingerprint 2>&1'):format(interp, script))
        if not pipe then return nil end
        local theirs, got = {}, 0
        for line in pipe:lines() do
            local label, hash, shape = line:match("^(.-)\t(%S+)\t(.*)$")
            if label then theirs[label] = { hash = hash, shape = shape } got = got + 1 end
        end
        pipe:close()
        if got == 0 then return nil end
        local bag, n = T.bag(), 0
        for _, name in ipairs(T.FINGERPRINT) do
            for _, prof in ipairs(L.PROFS) do
                local e = T.entry(prof, name)
                local t = theirs[e.label]
                n = n + 1
                if not t then
                    bag:add("%s: %s printed no line for it", e.label, who)
                elseif not e.route then
                    bag:add("%s: %s", e.label, tostring(e.err))
                elseif t.hash ~= L.hash(L.fullSig(e.route)) then
                    local mine, his = firstDifference(L.shape(e.route), t.shape)
                    bag:add("%s: here '%s', %s '%s'", e.label, mine, who, his)
                end
            end
        end
        return bag, n
    end

    test("inv.same.process", "The same inputs give the same route in another run of the same interpreter (nothing decided by a hash seed or an address)",
        "any solver", function()
        -- the command this interpreter was started as; LuaJIT 2.1 seeds its string hash anew in every process
        local me = (arg and arg[-1]) or (type(jit) == "table" and "luajit" or "lua5.1")
        local bag, n = againstProcess(me, "a second run")
        if not bag then return nil, "cannot run " .. tostring(me) .. " a second time: not compared" end
        return bag:result(("%d routes identical in two runs of %s"):format(n, T.interpreter))
    end, { slow = true })

    test("inv.same.interp", "Lua 5.1 and LuaJIT plan the same routes (nothing decided by the order a table is walked in)",
        "any solver", function()
        local other = type(jit) == "table" and "lua5.1" or "luajit"
        local bag, n = againstProcess(other, other)
        if not bag then return nil, other .. " is not installed (or printed nothing): not compared" end
        return bag:result(("%d routes identical under %s and %s"):format(n, T.interpreter, other))
    end, { slow = true })

    test("inv.same.order", "The route does not depend on the order the recipes are listed in the data",
        "any solver", function()
        local bag = T.bag()
        local shuffled = L.shuffledSW(20261129, { luck = "average" })
        for _, prof in ipairs(L.PROFS) do
            local first, e = T.route(prof, "game 1-300")
            local other = T.solve(shuffled, prof, L.gameOpts(shuffled, prof, T.market, 1, 300), e.label .. " shuffled")
            if L.sig(other) ~= L.sig(first) then
                local d = L.diffPoints(first, other, 1, 300)
                local mine, his = firstDifference(L.shape(first), L.shape(other))
                bag:add("%s: %d of 299 points differ ('%s' / shuffled '%s'), %s / %s", T.profName(prof), d, mine, his,
                    L.gold(first.knownCost), L.gold(other.knownCost))
            end
        end
        return bag:result("8 professions, recipes shuffled: the same steps")
    end)

    ------------------------------------------------------------------------------------------ from mid-skill

    test("inv.from150", "Planning from 150 gives the same recipes as the 150+ part of the plan from 1 (nothing owned)",
        "any solver (the plan from 1 should already be the best way on from 150)", function()
        local bag = T.bag(8)
        for _, kind in ipairs({ "game", "plain" }) do
            for _, prof in ipairs(L.PROFS) do
                local a = T.route(prof, kind .. " 1-300")
                local b
                if kind == "game" then
                    b = T.route(prof, "game 150-300")
                else
                    b = T.solve(T.SW("plain"), prof, L.plainOpts(T.market, 150, 300), T.profName(prof) .. " plain 150-300")
                end
                local d, n = L.diffPoints(a, b, 150, 300)
                if d > 0 then
                    local mine, his = firstDifference(L.shape(a, 150), L.shape(b))
                    bag:add("%s %s: %d of %d points (from 1 '%s', from 150 '%s')", T.profName(prof), kind, d, n, mine, his)
                end
            end
        end
        return bag:result("16 routes (game and plain): the 150+ part is the plan from 150")
    end)

    test("inv.from.carry", "Followed to 150 or 225 with what it taught and made, the plan from there is the rest of the plan from 1",
        "any solver (a plan should not change its mind because it was followed)", function()
        local bag = T.bag(8)
        local SW = T.SW("game")
        for _, cut in ipairs({ 150, 225 }) do
            for _, prof in ipairs(L.PROFS) do
                local a = T.route(prof, "game 1-300")
                local known, owned, held = L.carry(a, cut)
                local b = T.solve(SW, prof, L.gameOpts(SW, prof, T.market, cut, 300,
                    { known = known, owned = owned, held = held, realRank = cut }), T.profName(prof) .. " carried to " .. cut)
                local d, n = L.diffPoints(a, b, cut, 300)
                if d > 0 then
                    local mine, his = firstDifference(L.shape(a, cut), L.shape(b))
                    bag:add("%s at %d: %d of %d points (from 1 '%s', once there '%s')", T.profName(prof), cut, d, n, mine, his)
                end
            end
        end
        return bag:result("16 continuations identical")
    end)
end
