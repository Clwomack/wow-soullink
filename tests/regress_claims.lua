-- Regression suite, part 2: what the CHANGELOG (1.4.0 - 1.5.3) and the comments in Core/Solver.lua say the
-- route does, checked on the real prices in tests/prices/ - as PROPERTIES, since these are not the prices
-- of the day each claim was written. Where a claim needs a particular price, that one price is set on top
-- of the real ones (and the test says so). Claims that need a whole situation of their own are in
-- tests/regress_synth.lua.
return function(T)
    local L = T.L
    local test = T.test
    local market = T.market
    local floor, max, min = math.floor, math.max, math.min

    local function game(prof, prices, from, to, extra, what)
        local SW = T.SW("game")
        return T.solve(SW, prof, L.gameOpts(SW, prof, prices, from, to, extra),
            ("%s %s"):format(T.profName(prof), what or "claim"))
    end

    -- the last route as the next plan reads it (Core/Plan.lua Remember + Previous)
    local function memory(route, locked, extra)
        local previous, made, makes = L.remember(route, locked)
        local o = { previous = previous, previousMade = made, previousMakes = makes, locked = locked or nil }
        for k, v in pairs(extra or {}) do o[k] = v end
        return o
    end

    -- what the list of `route` has the player holding once bought: all of it (held), and the part worth
    -- counting as paid for (Plan.HaveMats leaves out anything over a gold a unit)
    local function bought(route, prices)
        local held, have = L.shopping(route), {}
        for id, n in pairs(held) do
            if (prices[id] or 0) <= 10000 then have[id] = n end
        end
        return { held = held, haveMats = have }
    end

    local function with(a, b)
        local o = {}
        for k, v in pairs(a or {}) do o[k] = v end
        for k, v in pairs(b or {}) do o[k] = v end
        return o
    end

    ------------------------------------------------------------------------------------------ 1.5.3

    test("c153.chance", "Skill-up chance: 100% while orange, then (grey - skill) / (grey - yellow), nothing at grey",
        "CHANGELOG 1.5.3 'Skill-up chance'; Solver.Chance", function()
        local C = T.SW("game").Solver.Chance
        local bag = T.bag()
        local cases = { { 100, 140, 1, 1 }, { 100, 140, 99, 1 }, { 100, 140, 100, 1 }, { 100, 140, 110, 0.75 },
                        { 100, 140, 130, 0.25 }, { 100, 140, 139, 0.025 }, { 100, 140, 140, 0 }, { 100, 140, 300, 0 },
                        { 10, 15, 11, 0.8 }, { 205, 205, 204, 1 }, { 205, 205, 205, 0 } }
        for _, c in ipairs(cases) do
            local got = C(c[1], c[2], c[3])
            if math.abs(got - c[4]) > 1e-9 then
                bag:add("yellow %d grey %d at %d: %s, should be %s", c[1], c[2], c[3], tostring(got), tostring(c[4]))
            end
        end
        return bag:result(#cases .. " values")
    end)

    test("c153.force", "Alchemy 1-10 is never Elixir of Minor Defense while Minor Force needs no more of any material - also when the last route said Defense",
        "CHANGELOG 1.5.3 'Never stable at a loss'; Solver NEVER STABLE AT A LOSS", function()
        local prof = 171
        local SW = T.SW("game")
        local force, defense = L.spellId("Elixir of Minor Force"), L.spellId("Elixir of Minor Defense")
        local rows = L.rows(SW, prof)
        local F = L.F
        -- the claim's condition, from the data: Force's materials are among Defense's, and it is as sure
        local has = {}
        for i = 1, #rows[defense][F.MATS], 2 do has[rows[defense][F.MATS][i]] = rows[defense][F.MATS][i + 1] end
        for i = 1, #rows[force][F.MATS], 2 do
            if (has[rows[force][F.MATS][i]] or 0) < rows[force][F.MATS][i + 1] then
                return nil, "Elixir of Minor Force now needs a material Minor Defense does not: the claim's condition is gone"
            end
        end
        -- the ranks the claim is about: while Force is orange, a sure point like Defense's ("1-10": Force
        -- turns yellow at 10)
        local last = 0
        for rank = 1, 74 do
            if rank >= rows[force][F.YELLOW] or rank >= rows[defense][F.YELLOW] then break end
            last = rank
        end
        if last < 1 then return nil, "Elixir of Minor Force is never orange: the claim's condition is gone" end
        local bag = T.bag()
        local function check(route, what)
            local by = L.byRank(route)
            for rank = 1, last do
                if by[rank] == defense then
                    bag:add("%s: rank %d is Elixir of Minor Defense (route starts %s)", what, rank, L.shape(route):sub(1, 70))
                    return
                end
            end
        end
        local base = T.route(prof, "game 1-300")
        check(base, "planned afresh")
        local mem = memory(base)
        for rank = 1, last do mem.previous[rank], mem.previousMakes[rank] = defense, false end
        check(game(prof, market, 1, 300, mem, "remembering Defense"), "last route said Defense")
        local rnd = L.rng(1531)
        for trial = 1, 3 do
            check(game(prof, L.perturb(market, 0.15, rnd), 1, 300, mem, "remembering Defense, prices moved"),
                "last route said Defense, prices moved 15% (" .. trial .. ")")
        end
        return bag:result(("skill 1 to %d: never Minor Defense, afresh and against a remembered Defense (4 price sets)"):format(last + 1))
    end)

    test("c153.lock.prices", "A locked route does not change: steps, crafts and list are the same at the same prices and at prices moved by up to 30%",
        "CHANGELOG 1.5.3 'Lock route'; Solver LOCKED", function()
        local bag, n = T.bag(), 0
        local rnd = L.rng(99)
        for _, prof in ipairs(L.PROFS) do
            local base = T.route(prof, "game 1-300")
            local mem = memory(base, true)
            local want = L.listSig(base)
            for trial = 0, 2 do
                local prices = trial == 0 and market or L.perturb(market, 0.30, rnd)
                local r = game(prof, prices, 1, 300, mem, "locked")
                n = n + 1
                if L.sig(r) ~= L.sig(base) then
                    bag:add("%s (%s): %d of 299 points changed", T.profName(prof), trial == 0 and "same prices" or "prices moved",
                        (L.diffPoints(base, r, 1, 300)))
                elseif L.listSig(r) ~= want then
                    bag:add("%s (%s): the same steps, but crafts or list counts changed (%d crafts, were %d)", T.profName(prof),
                        trial == 0 and "same prices" or "prices moved", r.crafts, base.crafts)
                end
            end
        end
        return bag:result(n .. " locked re-plans identical in steps, crafts and counts")
    end)

    test("c153.lock.follow", "A locked route moves on only as skill passes each step: planned again at each step boundary, the rest is unchanged",
        "CHANGELOG 1.5.3 'move on only as your skill passes each step'", function()
        local bag, n = T.bag(), 0
        for _, prof in ipairs(L.PROFS) do
            local base = T.route(prof, "game 1-300")
            local mem = memory(base, true)
            for i = 2, #base.steps do
                local cut = base.steps[i].from
                local known, owned, held = L.carry(base, cut)
                local r = game(prof, market, cut, 300, with(mem, { known = known, owned = owned, held = held, haveMats = held,
                    realRank = cut }), "locked from " .. cut)
                n = n + 1
                local d = L.diffPoints(base, r, cut, 300)
                if d > 0 then
                    bag:add("%s from %d: %d points differ (%s)", T.profName(prof), cut, d, L.shape(r):sub(1, 90))
                end
            end
        end
        return bag:result(n .. " step boundaries: the rest of the locked route is the same")
    end, { slow = true })

    test("c153.bought", "Buying what the list says never moves the route: with the remembered route's materials in the bags it stays at least as close to that route as without them",
        "CHANGELOG 1.5.3 'Buying never changes the route', 'Materials bought for the route ...'; Solver BOUGHT FOR THE ROUTE", function()
        local bag, n, worst = T.bag(), 0, 0
        local rnd = L.rng(7)
        for _, prof in ipairs(L.PROFS) do
            local base = T.route(prof, "game 1-300")
            local mem = memory(base)
            local bags = bought(base, market)
            for trial = 0, 1 do
                local prices = trial == 0 and market or L.perturb(market, 0.03, rnd)
                local without = game(prof, prices, 1, 300, mem, "remembered")
                local holding = game(prof, prices, 1, 300, with(mem, bags), "remembered, list bought")
                n = n + 1
                -- how far each is from the route the list was bought for
                local dWithout, dHolding = L.diffPoints(base, without, 1, 300), L.diffPoints(base, holding, 1, 300)
                worst = max(worst, dHolding)
                if dHolding > dWithout then
                    bag:add("%s (%s): %d of 299 points off the remembered route with the list in the bags, %d without", T.profName(prof),
                        trial == 0 and "same prices" or "prices moved 3%", dHolding, dWithout)
                end
            end
        end
        return bag:result(("%d pairs of plans: holding the bought list never moves the route (at most %d points off the remembered one)"):format(n, worst))
    end, { slow = true })

    -- Tailoring 1-150 at prices where Linen bolts cost a little more than their cloth, so the route makes
    -- them first: the changelog's Tailor at skill 1.
    local CLOTH, BOLT = 2589, 2996
    local heldCase
    local function HeldCase()
        if heldCase then return heldCase end
        local prof = 197
        local p0 = L.copy(market)
        p0[BOLT] = 2 * p0[CLOTH] + 3
        local base = game(prof, p0, 1, 150, nil, "bolts dearer than cloth")
        local c = { prof = prof, p0 = p0, base = base, step = L.madeFirst(base, BOLT) }
        if c.step then
            c.cloth = L.shopping(base)[CLOTH] or 0
            c.mem = memory(base)
        end
        heldCase = c
        return c
    end
    local function boltPrices(c)
        local list = {}
        for _, bolt in ipairs({ 2 * c.p0[CLOTH] - 3, 2 * c.p0[CLOTH] - 20, 1 }) do
            local p = L.copy(c.p0)
            p[BOLT] = max(1, bolt)
            list[#list + 1] = p
        end
        return list
    end

    test("c153.held.keeps", "Holding the cloth the list said to buy keeps 'make the bolts first', whatever a ready-made bolt costs this hour",
        "CHANGELOG 1.5.3 'What you hold is used'; Solver WHAT YOU HOLD IS USED", function()
        local c = HeldCase()
        if not c.step then return nil, "the route makes no Linen bolts first even with bolts dearer than their cloth: " .. L.shape(c.base):sub(1, 80) end
        local bag = T.bag()
        local bags = { held = { [CLOTH] = c.cloth }, haveMats = { [CLOTH] = c.cloth } }
        for _, p in ipairs(boltPrices(c)) do
            local r = game(c.prof, p, 1, 150, with(c.mem, bags), "cloth held")
            local what = ("bolt at %dc (cloth %dc)"):format(p[BOLT], p[CLOTH])
            if not L.madeFirst(r, BOLT) then
                bag:add("%s: the bolts step is gone (%s)", what, L.shape(r):sub(1, 70))
            elseif (L.shopping(r)[BOLT] or 0) > 0 then
                bag:add("%s: the list buys %d Bolts of Linen Cloth", what, L.shopping(r)[BOLT])
            end
        end
        return bag:result(("%d Linen Cloth held, bolt 3c / 20c under its cloth and at 1c: bolts stay made first, none bought"):format(c.cloth))
    end)

    test("c153.held.list", "...and the list bought is the list still: after bolts fall 3 copper it asks for no more cloth than was bought (within a quarter)",
        "CHANGELOG 1.5.3 'Buying never changes the route'; Solver 'buying what the list said must never make the list change'", function()
        local c = HeldCase()
        if not c.step then return nil, "the route makes no Linen bolts first even with bolts dearer than their cloth" end
        local p = boltPrices(c)[1]
        local r = game(c.prof, p, 1, 150, with(c.mem, { held = { [CLOTH] = c.cloth }, haveMats = { [CLOTH] = c.cloth } }), "cloth held")
        local now = L.shopping(r)[CLOTH] or 0
        local step = L.madeFirst(r, BOLT)
        if now > c.cloth * 1.25 then
            return false, ("the list said %d Linen Cloth (bolts step x%d); bought, and bolts 3c cheaper, it says %d (bolts step x%s): %d more to buy")
                :format(c.cloth, c.step.crafts, now, step and tostring(step.crafts) or "-", now - c.cloth)
        end
        return true, ("%d Linen Cloth bought, %d on the list after the price moved"):format(c.cloth, now)
    end)

    test("c153.held.half", "A fresh plan makes the bolts first when the cloth held covers at least half of what the route needs - and not for a few looted",
        "Solver WHAT YOU HOLD IS USED 'at least half ... Not on a few looted while levelling'", function()
        local c = HeldCase()
        local p = L.copy(c.p0)
        p[BOLT] = max(1, 2 * p[CLOTH] - 3)        -- a bolt 3c cheaper than its cloth: bought, with nothing held
        local none = game(c.prof, p, 1, 150, nil, "nothing held")
        local buys = L.shopping(none)[BOLT] or 0
        if L.madeFirst(none, BOLT) or buys == 0 then
            return nil, "with bolts 3c under their cloth the route still does not buy Linen bolts: not exercised"
        end
        local bag = T.bag()
        local few = game(c.prof, p, 1, 150, { held = { [CLOTH] = 2 }, haveMats = { [CLOTH] = 2 } }, "2 cloth held")
        if L.sig(few) ~= L.sig(none) then
            bag:add("2 Linen Cloth in the bags changed the route on %d points", (L.diffPoints(none, few, 1, 150)))
        end
        local all = { [CLOTH] = 2 * buys }
        local full = game(c.prof, p, 1, 150, { held = all, haveMats = all }, "cloth for every bolt held")
        if not L.madeFirst(full, BOLT) then
            bag:add("holding %d Linen Cloth (all %d bolts' worth) the route still buys %s bolts and makes none first", 2 * buys, buys,
                tostring(L.shopping(full)[BOLT]))
        end
        return bag:result(("route buys %d bolts; 2 cloth held changes nothing, %d cloth held makes them first"):format(buys, 2 * buys))
    end)

    test("c153.luck.lasts", "The shopping list lasts: played craft by craft with the real odds, Average lasts in about half of runs, Bad about 9 in 10, Good about 1 in 10",
        "CHANGELOG 1.5.3 'The shopping list lasts'", function()
        local bag = T.bag(6)
        local RUNS = 200
        -- 200 runs: the share played is within about 0.07 of the truth, so the bounds leave that much room
        local atLeast = { good = 0.04, average = 0.42, bad = 0.83 }
        local atMost = { good = 0.35, average = 0.80 }
        local seen = {}
        for _, luck in ipairs({ "good", "average", "bad" }) do
            local lo, hi = 1, 0
            for _, prof in ipairs(L.PROFS) do
                local e = T.entry(prof, luck == "average" and "game 1-300" or ("game %s 1-300"):format(luck))
                if e.route then
                    local odds = L.playList(e, RUNS, 4711 + prof)
                    lo, hi = min(lo, odds), max(hi, odds)
                    if odds < atLeast[luck] then
                        bag:add("%s %s: the list lasted in %.2f of %d play-throughs (the route says %.2f)", T.profName(prof), luck, odds,
                            RUNS, e.route.listOdds or -1)
                    elseif atMost[luck] and odds > atMost[luck] then
                        bag:add("%s %s: the list lasted in %.2f of runs - far more than '%s' means (z %.2f)", T.profName(prof), luck,
                            odds, luck, e.route.luckZ or -1)
                    end
                end
            end
            seen[#seen + 1] = ("%s %.2f-%.2f"):format(luck, lo, hi)
        end
        return bag:result("share of play-throughs the list lasted: " .. table.concat(seen, ", "))
    end, { slow = true })

    test("c153.luck.cost", "Average buys about 8% more crafts than the expected count; Bad no more than half as much again",
        "CHANGELOG 1.5.3 'It costs about 8% more materials on Average'", function()
        local bag = T.bag()
        local seen = {}
        for _, luck in ipairs({ "average", "bad" }) do
            local limit = luck == "average" and 1.20 or 1.50
            local crafts, expected = 0, 0
            for _, prof in ipairs(L.PROFS) do
                local e = T.entry(prof, luck == "average" and "game 1-300" or "game bad 1-300")
                local want = e.route and L.expectedCrafts(e)
                if want and want > 0 then
                    crafts, expected = crafts + e.route.crafts, expected + want
                    if e.route.crafts > limit * want then
                        bag:add("%s %s: %d crafts, %.0f%% over the %.0f expected (z %.2f)", T.profName(prof), luck, e.route.crafts,
                            100 * (e.route.crafts / want - 1), want, e.route.luckZ or -1)
                    end
                end
            end
            seen[#seen + 1] = ("%s +%.1f%%"):format(luck, 100 * (crafts / expected - 1))
        end
        return bag:result("crafts over the expected count, all professions: " .. table.concat(seen, ", "))
    end)

    test("c153.luck.recipes", "Luck changes only the counts, never which recipes the route picks",
        "CHANGELOG 1.5.3 'The recipes the route picks don't change'; Solver LUCK 'Only the COUNTS change'", function()
        local bag = T.bag()
        for _, prof in ipairs(L.PROFS) do
            local avg = T.route(prof, "game 1-300")
            for _, luck in ipairs({ "good", "bad" }) do
                local r = T.route(prof, ("game %s 1-300"):format(luck))
                if L.sig(r) ~= L.sig(avg) then
                    bag:add("%s: %s luck differs from average on %d of 299 points", T.profName(prof), luck, (L.diffPoints(avg, r, 1, 300)))
                end
            end
        end
        return bag:result("8 professions: the same steps under Good, Average and Bad")
    end)

    ------------------------------------------------------------------------------------------ 1.5.0

    test("c150.known", "Knowing a recipe only caps what it needs at your own skill: planning from 1 with everything known puts no step below its recipe's skill",
        "CHANGELOG 1.5.0 'Fixed: routes that made recipes you can't make yet'; Solver KNOWING A RECIPE", function()
        local bag, n, held = T.bag(), 0, 0
        for _, name in ipairs({ "game known@231 1-300", "plain known@231 1-300", "game known@300 1-300", "game known@231 120-300" }) do
            for _, prof in ipairs(L.PROFS) do
                local e = T.entry(prof, name)
                if e.route then
                    local rows = L.rows(e.SW, prof)
                    for _, s in ipairs(e.route.steps) do
                        local row = rows[s.spell]
                        if row then
                            local _, need = L.need(e.SW, row, e.opts)     -- already capped at the real skill
                            n = n + 1
                            if need > 1 then held = held + 1 end
                            if s.from < need then
                                bag:add("%s: %d-%d %s starts below %d", e.label, s.from, s.to, L.spell(s.spell), need)
                            end
                        end
                    end
                end
            end
        end
        return bag:result(("%d steps of known recipes, %d of them needing more than skill 1: none early"):format(n, held))
    end)

    test("c150.noprices", "Without prices the route still plans, invents no cost, and says so",
        "CHANGELOG 1.5.0 'Without prices it still plans the fewest crafts'; Solver UNPRICED 'nothing is guessed'", function()
        local bag, n = T.bag(), 0
        for _, name in ipairs({ "game none 1-300", "plain none 1-300" }) do
            for _, prof in ipairs(L.PROFS) do
                local e = T.entry(prof, name)
                local r = e.route
                if r then
                    n = n + 1
                    if #r.steps == 0 then bag:add("%s: no steps at all", e.label) end
                    if r.cost ~= nil then bag:add("%s: states a full cost of %s", e.label, L.gold(r.cost)) end
                    if not r.pricesUnknown then bag:add("%s: does not say its prices are unknown", e.label) end
                    for _, s in ipairs(r.steps) do
                        for _, m in ipairs(s.mats or {}) do
                            local facts = e.SW.Data.items[m.id]
                            local vendor = facts and facts[1] > 0
                            if m.unit and m.priceSource ~= "vendor" and m.priceSource ~= "made" and m.priceSource ~= "craft" then
                                bag:add("%s: %s priced at %sc from '%s' with no prices given", e.label, L.item(m.id), tostring(m.unit),
                                    tostring(m.priceSource))
                            elseif m.priceSource == "vendor" and not vendor then
                                bag:add("%s: %s called a vendor item; the data has no vendor price", e.label, L.item(m.id))
                            end
                        end
                    end
                end
            end
        end
        return bag:result(n .. " routes without prices: no invented costs")
    end)

    -- prices moved at random by up to 15%, planned with the last route remembered and afresh
    local stable
    local function Stable()
        if stable then return stable end
        local TRIALS = 4
        local rnd = L.rng(20261129)
        local s = { rows = {}, d = 0, n = 0, d0 = 0, n0 = 0, mem = 0, fresh = 0 }
        for _, prof in ipairs(L.PROFS) do
            local base = T.route(prof, "game 1-300")
            local mem = memory(base)
            local row = { prof = prof, d = 0, n = 0, d0 = 0, n0 = 0 }
            for _ = 1, TRIALS do
                local prices = L.perturb(market, 0.15, rnd)
                local kept = game(prof, prices, 1, 300, mem, "prices moved 15%, remembered")
                local fresh = game(prof, prices, 1, 300, nil, "prices moved 15%, afresh")
                local a, b = L.diffPoints(base, kept, 1, 300)
                local a0, b0 = L.diffPoints(base, fresh, 1, 300)
                row.d, row.n, row.d0, row.n0 = row.d + a, row.n + b, row.d0 + a0, row.n0 + b0
                s.mem, s.fresh = s.mem + (kept.knownCost or 0), s.fresh + (fresh.knownCost or 0)
            end
            s.rows[#s.rows + 1] = row
            s.d, s.n, s.d0, s.n0 = s.d + row.d, s.n + row.n, s.d0 + row.d0, s.n0 + row.n0
        end
        stable = s
        return s
    end

    test("c150.stable.few", "A stable route: with the last route remembered, prices moved by up to 15% change the recipe on only a few percent of skill points",
        "CHANGELOG 1.5.0 'A stable route ... 3% of its skill points (Tailoring: 0.9%)'; Solver STABLE", function()
        local s = Stable()
        local bag = T.bag(9)
        local OVERALL, EACH = 5, 10          -- percent: "a few", with room for prices that are not the author's
        local all = 100 * s.d / s.n
        if all > OVERALL then bag:add("all professions: %.1f%% of skill points changed recipe (limit %d%%; 1.5.0 claims 3%%)", all, OVERALL) end
        local parts = {}
        for _, row in ipairs(s.rows) do
            local pct = 100 * row.d / row.n
            parts[#parts + 1] = ("%s %.1f"):format(T.profName(row.prof), pct)
            if pct > EACH then bag:add("%s: %.1f%% (limit %d%%)", T.profName(row.prof), pct, EACH) end
        end
        return bag:result(("%.1f%% of skill points changed recipe (%s)"):format(all, table.concat(parts, ", ")))
    end, { slow = true })

    test("c150.stable.better", "Remembering the route makes it change less than planning afresh at the moved prices",
        "CHANGELOG 1.5.0 'A stable route'; Solver STABLE 'without memory, on 14%'", function()
        local s = Stable()
        local kept, fresh = 100 * s.d / s.n, 100 * s.d0 / s.n0
        if kept >= fresh then
            return false, ("with the route remembered %.1f%% of points change, planned afresh %.1f%%"):format(kept, fresh)
        end
        return true, ("remembered %.1f%%, afresh %.1f%%"):format(kept, fresh)
    end, { slow = true })

    test("c150.stable.free", "Holding to the last route costs nothing measurable against planning afresh (within 2%)",
        "CHANGELOG 1.5.0 'holding to it costs nothing measurable'", function()
        local s = Stable()
        local ratio = s.mem / s.fresh
        if ratio > 1.02 then
            return false, ("the remembered routes cost %.1f%% more than fresh plans at the same prices"):format(100 * (ratio - 1))
        end
        return true, ("cost of remembered routes / fresh plans = %.4f"):format(ratio)
    end, { slow = true })

    test("c150.stable.fixed", "Remembering the route does not itself change it: planned again at the same prices, it is the same route",
        "CHANGELOG 1.5.0 'only swaps a recipe when another is at least a fifth cheaper'; 1.5.3 'Buying never changes the route'", function()
        local bag = T.bag(8)
        for _, prof in ipairs(L.PROFS) do
            local base = T.route(prof, "game 1-300")
            local again = game(prof, market, 1, 300, memory(base), "same prices, remembered")
            local d = L.diffPoints(base, again, 1, 300)
            if d > 0 then
                local at
                local a, b = L.byRank(base), L.byRank(again)
                for rank = 1, 299 do if a[rank] ~= b[rank] then at = rank break end end
                bag:add("%s: %d points move (first at %d: %s -> %s)", T.profName(prof), d, at, L.spell(a[at]), L.spell(b[at]))
            end
        end
        return bag:result("8 professions: the remembered route is planned again unchanged")
    end)

    test("c150.stable.hourly", "Hour to hour on the real price history, the remembered route changes recipe on only a few percent of skill points",
        "CHANGELOG 1.5.0 'A stable route' (on tests/prices/hourly.lua, the last 9 snapshots)", function()
        local hourly = T.hourly()
        local first = max(1, #hourly - 8)
        local bag = T.bag(9)
        local OVERALL, EACH = 5, 10
        local D, N, parts = 0, 0, {}
        for _, prof in ipairs(L.PROFS) do
            local last, d, n, worst = nil, 0, 0, 0
            for h = first, #hourly do
                local r = game(prof, hourly[h][2], 1, 300, last and memory(last) or nil, "hour " .. h)
                if last then
                    local a, b = L.diffPoints(last, r, 1, 300)
                    d, n, worst = d + a, n + b, max(worst, a)
                end
                last = r
            end
            local pct = 100 * d / max(1, n)
            parts[#parts + 1] = ("%s %.1f"):format(T.profName(prof), pct)
            if pct > EACH then bag:add("%s: %.1f%% of points an hour (worst hour %d points; limit %d%%)", T.profName(prof), pct, worst, EACH) end
            D, N = D + d, N + n
        end
        local all = 100 * D / max(1, N)
        if all > OVERALL then bag:add("all professions: %.1f%% of skill points change recipe from one hour to the next (limit %d%%)", all, OVERALL) end
        return bag:result(("%.1f%% of skill points an hour (%s)"):format(all, table.concat(parts, ", ")))
    end, { slow = true })

    -- the on-route materials to unlist: auction materials of the base route, three spread over the list
    local function pick(ids, k)
        table.sort(ids)
        if #ids <= k then return ids end
        local out = {}
        for i = 1, k do out[i] = ids[1 + floor((i - 1) * (#ids - 1) / (k - 1))] end
        return out
    end

    test("c150.unlisted", "One unlisted material does not wreck the rest of the route: it still reaches the target, and no unpriced recipe replaces one that is still priced",
        "CHANGELOG 1.5.0 'One unlisted material no longer wrecks the rest of the route'; Solver A RECIPE WE CANNOT PRICE", function()
        local bag, n = T.bag(6), 0
        for _, prof in ipairs(L.PROFS) do
            local base, e = T.route(prof, "game 1-300")
            local reach = base.steps[#base.steps] and base.steps[#base.steps].to or 1
            local ids = {}
            for id in pairs(L.shopping(base)) do
                local facts = e.SW.Data.items[id]
                if market[id] and not (facts and facts[1] > 0) then ids[#ids + 1] = id end
            end
            for _, gone in ipairs(pick(ids, 3)) do
                local prices = L.copy(market)
                prices[gone] = nil
                local r = game(prof, prices, 1, 300, nil, "without a price for " .. L.item(gone))
                n = n + 1
                local what = ("%s without %s"):format(T.profName(prof), L.item(gone))
                local last = r.steps[#r.steps]
                if (last and last.to or 1) < reach then
                    bag:add("%s: stops at %s (with it: %d)", what, tostring(last and last.to), reach)
                end
                if r.mode == "fast" then bag:add("%s: the whole route fell back to fewest crafts", what) end
                -- a rank the base route makes with a recipe that does not touch the material is still priced:
                -- the new route may not use an unpriced recipe there
                for _, s in ipairs(r.steps) do
                    if s.cost == nil then
                        for rank = s.from, s.to - 1 do
                            local b = L.stepAt(base, rank)
                            local clean = b and not b.madeFor and b.cost ~= nil
                            for _, m in ipairs(b and b.mats or {}) do
                                if m.id == gone or m.priceSource == "made" or m.priceSource == "craft" then clean = false end
                            end
                            if clean then
                                bag:add("%s: rank %d is %s (unpriced) where %s is still priced", what, rank, L.spell(s.spell), L.spell(b.spell))
                                break
                            end
                        end
                    end
                end
                local ent = { SW = e.SW, prof = prof, opts = L.gameOpts(e.SW, prof, prices, 1, 300), route = r }
                for _, v in ipairs(L.I.cover(ent)) do bag:add("%s: %s", what, v) end
                for _, v in ipairs(L.I.costs(ent)) do bag:add("%s: %s", what, v) end
            end
        end
        return bag:result(n .. " routes, each with one of its own materials unlisted: all reach the target, priced around it")
    end, { slow = true })

    test("c150.unlisted.off", "Unlisting a material the route does not use leaves the route as it was (a few points at most)",
        "CHANGELOG 1.5.0 'the route stays priced around it'", function()
        local bag, n, moved = T.bag(6), 0, 0
        for _, prof in ipairs(L.PROFS) do
            local base, e = T.route(prof, "game 1-300")
            local used = {}
            for _, s in ipairs(base.steps) do
                for _, m in ipairs(s.mats or {}) do used[m.id] = true end
                if s.item then used[s.item] = true end
                for _, t in ipairs(s.prereqs or {}) do
                    if t.item then used[t.item] = true end
                    for _, m in ipairs(t.mats or {}) do used[m.id] = true end
                end
            end
            local ids, seen = {}, {}
            for _, row in ipairs(e.SW.Data.professions[prof][2]) do
                local mats = row[L.F.MATS]
                for i = 1, #mats, 2 do
                    if market[mats[i]] and not used[mats[i]] and not seen[mats[i]] then
                        seen[mats[i]] = true
                        ids[#ids + 1] = mats[i]
                    end
                end
            end
            for _, gone in ipairs(pick(ids, 2)) do
                local prices = L.copy(market)
                prices[gone] = nil
                local r = game(prof, prices, 1, 300, nil, "without a price for " .. L.item(gone))
                n = n + 1
                local d = L.diffPoints(base, r, 1, 300)
                if d > 0 then moved = moved + 1 end
                if d > 5 or math.abs((r.knownCost or 0) - (base.knownCost or 0)) > 0.01 * (base.knownCost or 0) + 1 then
                    bag:add("%s without %s (not on the route): %d points differ, %s (was %s)", T.profName(prof), L.item(gone), d,
                        L.gold(r.knownCost), L.gold(base.knownCost))
                end
            end
        end
        return bag:result(("%d routes with an unused material unlisted: %d moved at all, none by more than 5 points or 1%% of cost"):format(n, moved))
    end, { slow = true })

    test("c150.floor", "The 25% chance floor is a penalty, not a wall: Tailoring's last points are Runecloth Shoulders past their best, not Mooncloth at many times the price",
        "CHANGELOG 1.5.0 'The 25% chance floor is a penalty, not a wall'; Solver CHANCE_FLOOR", function()
        local prof = 197
        local SW = T.SW("game")
        local shoulders, circlet = L.spellId("Runecloth Shoulders"), L.spellId("Mooncloth Circlet")
        local rows = L.rows(SW, prof)
        local F = L.F
        local extra = { known = { [shoulders] = true, [circlet] = true }, realRank = 280, buyRecipes = false }
        local both = game(prof, market, 280, 300, extra, "knows Shoulders and Circlet")
        local only = game(prof, market, 280, 300, { known = { [circlet] = true }, realRank = 280, buyRecipes = false }, "knows the Circlet")
        local low, lowest = 0, 1
        for _, s in ipairs(both.steps) do
            if s.spell == shoulders then
                for rank = s.from, s.to - 1 do
                    local p = L.chance(rows[shoulders][F.YELLOW], rows[shoulders][F.GREY], rank)
                    if p < 0.25 then low, lowest = low + 1, min(lowest, p) end
                end
            end
        end
        -- The claim's condition, worked out from the data and the prices - not from the route it judges (a
        -- solver with a wall plans Shoulders to 25% and Circlets after, and that mixed route must not be the
        -- yardstick): Shoulders alone from 280 to 300, a craft a point over its chance, bought materials less
        -- what a vendor pays, against the route of someone who knows only the Circlet.
        local alone = 0
        do
            local row = rows[shoulders]
            local each = 0
            for i = 1, #row[F.MATS], 2 do
                local id = row[F.MATS][i]
                local facts = SW.Data.items[id]
                local unit = min(market[id] or math.huge, facts and facts[1] > 0 and facts[1] or math.huge)
                each = each + unit * row[F.MATS][i + 1]
            end
            local facts = row[F.ITEM] > 0 and SW.Data.items[row[F.ITEM]]
            if facts and not facts[4] then each = max(0, each - facts[2] * row[F.QTY]) end
            for rank = 280, 299 do
                local p = L.chance(row[F.YELLOW], row[F.GREY], rank)
                alone = alone + (p > 0 and each / p or math.huge)
            end
        end
        if alone == math.huge then return nil, "Runecloth Shoulders are grey before 300 or have an unlisted material: the claim's condition is gone" end
        if not L.stepWith(only, circlet) or not only.knownCost or only.knownCost < 10 * alone then
            return nil, ("Mooncloth Circlets are not the dear alternative at these prices (Circlet route %s, Shoulders alone %s)")
                :format(L.gold(only.knownCost), L.gold(alone))
        end
        if L.stepWith(both, circlet) then
            return false, ("knowing both, 280-300 still uses Mooncloth Circlet: %s for %s (Shoulders are under 25%% from %d of these ranks)")
                :format(L.shape(both), L.gold(both.knownCost), low)
        end
        if low == 0 then return nil, "Runecloth Shoulders never fall under 25% in 280-300 with this data: the floor is not exercised" end
        return true, ("280-300: %s for %s (%d ranks under 25%%, lowest %.0f%%) instead of Circlets for %s"):format(L.shape(both),
            L.gold(both.knownCost), low, 100 * lowest, L.gold(only.knownCost))
    end)

    test("c150.reach", "With prices every profession is planned all the way to 300, priced to the end",
        "CHANGELOG 1.5.0 'Engineering reaches 300 for 30g', 'the route stays priced around it'", function()
        local bag = T.bag(8)
        for _, name in ipairs({ "game 1-300", "plain 1-300", "game min 1-300" }) do
            for _, prof in ipairs(L.PROFS) do
                local e = T.entry(prof, name)
                local r = e.route
                if r then
                    local last = r.steps[#r.steps]
                    if not last or last.to ~= 300 then bag:add("%s stops at %s", e.label, tostring(last and last.to)) end
                    if r.cost == nil then bag:add("%s has unpriced steps (priced to %s)", e.label, tostring(r.pricedTo)) end
                end
            end
        end
        return bag:result("24 routes reach 300 with a full cost")
    end)

    -- THE RATCHET. What 1.5.3's routes take on tests/prices/latest.lua, "game" options, skill 1-300: the gold
    -- with each step at its average crafts, and those crafts. The two are weighed by the measure of the
    -- solver under test - gold plus ITS CRAFT_TIME a craft - so the ratchet asks the same question whatever
    -- a craft is worth: is 1.5.3's route, judged as this solver judges routes, the cheaper one?
    -- (With a craft at a silver, as in 1.5.3, the sums are the ones this table held as single numbers:
    -- 70631, 2070059, 728662, 225944, 70447, 4285285, 353897, 561367.)
    -- A solver that plans a dearer way to 300 on the same prices fails here. When a change makes the routes
    -- cheaper, lower these to the new numbers (the test prints them with -v); raising one needs a reason
    -- written beside it.
    local BASELINE = {       -- { copper, crafts }; 1.5.3 under lua5.1 and LuaJIT alike
        [129] = { 31589.34, 390.4151 },       -- First Aid
        [164] = { 2021255.77, 488.0370 },     -- Blacksmithing
        [165] = { 692535.67, 361.2587 },      -- Leatherworking
        [171] = { 186801.08, 391.4301 },      -- Alchemy
        [185] = { 35005.96, 354.4088 },       -- Cooking
        [197] = { 4150115.24, 1351.7009 },    -- Tailoring
        [202] = { 305794.31, 481.0293 },      -- Engineering
        [333] = { 523851.34, 375.1587 },      -- Enchanting
    }
    test("c150.cheapest", "The routes are no dearer than 1.5.3's on the same prices (gold at average crafts plus what the solver says a craft is worth): 2% in all, 10% for any one profession",
        "CHANGELOG 1.5.0 'One route ... the cheapest one', 'Big savings in crafts for next to nothing are taken'", function()
        local bag = T.bag(9)
        local total, was, parts = 0, 0, {}
        for _, prof in ipairs(L.PROFS) do
            local e = T.entry(prof, "game 1-300")
            local gold, crafts = nil, nil
            if e.route then gold, crafts = L.expectedCost(e) end
            if not gold then
                bag:add("%s: no full cost", T.profName(prof))
            else
                local CT = T.CRAFT_TIME
                local weight = gold + CT * crafts
                parts[#parts + 1] = ("[%d] = { %.2f, %.4f }"):format(prof, gold, crafts)
                local base = BASELINE[prof] and BASELINE[prof][1] + CT * BASELINE[prof][2]
                if base then
                    total, was = total + weight, was + base
                    if weight > base * 1.10 then
                        bag:add("%s: %s and %.0f crafts = %.0f, 1.5.3: %.0f (+%.1f%%)", T.profName(prof), L.gold(gold), crafts, weight,
                            base, 100 * (weight / base - 1))
                    end
                end
            end
        end
        if was == 0 then return nil, "no baseline yet: " .. table.concat(parts, ", ") end
        if total > was * 1.02 then bag:add("all professions: %.0f against 1.5.3's %.0f (+%.1f%%)", total, was, 100 * (total / was - 1)) end
        return bag:result(("%.1f%% of 1.5.3's cost at %dc a craft { %s }"):format(100 * total / was, T.CRAFT_TIME, table.concat(parts, ", ")))
    end)

    ------------------------------------------------------------------------------------------ 1.5.1

    test("c151.onestep", "Bolts made for the route and more of them made for skill are one step, counted apart (so many the route uses, so many more to sell)",
        "CHANGELOG 1.5.1 'Bolts in one step'; Solver MergeRuns", function()
        local bag, merged = T.bag(), 0
        for _, e in ipairs((T.matrix())) do
            for i, s in ipairs(e.route.steps) do
                local mf = s.madeFor
                -- the changelog's own picture: "1-26 Bolt of Linen Cloth" made first, then "26-36 Bolt of Linen Cloth" for skill
                local nxt = e.route.steps[i + 1]
                if mf and (mf.extra or 0) == 0 and nxt and nxt.spell == s.spell and not nxt.madeFor and nxt.from == s.to
                   and not (e.opts.breaks and e.opts.breaks[nxt.from]) then
                    bag:add("%s: %s twice in a row (%d-%d made first, %d-%d for skill)", e.label, L.spell(s.spell), s.from, s.to, nxt.from, nxt.to)
                end
                if mf and (mf.extra or 0) > 0 then
                    merged = merged + 1
                    local qty = max(1, s.qty or 1)
                    local forRoute = math.ceil(max(0, (mf.need or 0) - (mf.have or 0)) / qty - 1e-6)
                    if s.crafts ~= forRoute + mf.extra / qty then
                        bag:add("%s: %d-%d %s x%d is not the %d the route uses plus %s for skill", e.label, s.from, s.to, L.spell(s.spell),
                            s.crafts, forRoute, tostring(mf.extra / qty))
                    end
                    local nxt = e.route.steps[i + 1]
                    if nxt and nxt.spell == s.spell and not (e.opts.breaks and e.opts.breaks[nxt.from]) then
                        bag:add("%s: %s is still two steps (%d-%d, %d-%d)", e.label, L.spell(s.spell), s.from, s.to, nxt.from, nxt.to)
                    end
                end
            end
        end
        if merged == 0 and bag.n == 0 then return nil, "no route of the matrix makes an intermediate first and then more for skill" end
        return bag:result(merged .. " merged steps, each the route's share plus the extra")
    end)

    ------------------------------------------------------------------------------------------ 1.4.x

    test("c143.mageweave", "Bolts of Mageweave are found at 140-150, inside a step, and made first there when that is the cheaper way by gold and a craft's time - also with the auction house a little under their cloth",
        "CHANGELOG 1.4.3 'Bolts of Mageweave are back', 'Made first when it pays'", function()
        local prof = 197
        local MCLOTH, MBOLT = L.itemId("Mageweave Cloth"), L.itemId("Bolt of Mageweave")
        local bag = T.bag(6)
        local function uses(r)
            local n = 0
            for _, s in ipairs(r.steps) do
                if not (s.madeFor and s.item == MBOLT) then
                    for _, m in ipairs(s.mats or {}) do if m.id == MBOLT then n = n + (m.count or 0) end end
                    for _, m in ipairs(s.make or {}) do if m.item == MBOLT then n = n + 1 end end
                end
            end
            return n
        end
        -- the bolt step where the changelog has it: opening inside the route (the bolt gives skill from 140 to
        -- 150 only, in the middle of "135-150 Small Silk Pack"), not through the trainer visit, the cloth on the list
        local function inside(what, r)
            local step = L.madeFirst(r, MBOLT)
            if not step then
                bag:add("%s: the route uses %d Bolts of Mageweave and makes none first (buys %s): %s", what, uses(r),
                    tostring(L.shopping(r)[MBOLT]), L.shape(r):sub(1, 110))
                return nil
            end
            if step.from <= 135 then bag:add("%s: the bolt step starts at %d, not inside the route", what, step.from) end
            if step.to > 150 then bag:add("%s: the bolt step runs to %d, through the trainer visit", what, step.to) end
            if (L.shopping(r)[MBOLT] or 0) > 0 then bag:add("%s: the list still buys %d bolts", what, L.shopping(r)[MBOLT]) end
            if not L.stepAt(r, step.from - 1) then bag:add("%s: nothing covers the ranks before the bolt step", what) end
            return step
        end
        -- what a route takes by the solver's own measure: gold with each step at its average crafts, and its
        -- CRAFT_TIME a craft (the route's own expected figures where it has them; 1.5.3 has not)
        local function measure(r, p, extra)
            local gold, crafts = r.expectedCost, r.expectedCasts
            if not (gold and crafts) then
                local SW = T.SW("game")
                gold, crafts = L.expectedCost({ SW = SW, prof = prof, opts = L.gameOpts(SW, prof, p, 135, 300, extra), route = r })
            end
            return gold and gold + T.CRAFT_TIME * crafts
        end

        -- 1. "It now looks at every rank." A bolt dearer at auction than its cloth is made in any case, so
        -- making them while they still give skill costs nothing more, whatever a craft is worth: made first.
        local p = L.copy(market)
        p[MBOLT] = 5 * p[MCLOTH] + 100
        local r = game(prof, p, 135, 300, nil, "from 135, bolt a silver over its cloth")
        if uses(r) == 0 then return nil, "no step of the route from 135 uses Bolt of Mageweave at these prices: " .. L.shape(r):sub(1, 100) end
        local over = inside("bolt a silver over its cloth", r)

        -- 2. "Made first when it pays, even when the auction house is a little cheaper": the changelog's
        -- situation, a bolt about a silver UNDER its cloth. Every bolt made is then a craft the route would not
        -- otherwise make, some eighty of them for the ten points bolts give - so whether they are made first
        -- turns on what a craft is worth (at a silver, as in 1.4.3, they are; at three they are bought). What
        -- has to hold at any value is the weighing: "made first where that costs less than the crafts it
        -- replaces". So the other way is planned as well - with the cloth in hand the bolts are made first
        -- whatever one costs (1.5.3, What you hold is used), and nothing else is different - and the route has
        -- to be the cheaper of the two by the solver's own measure (to a quarter of a percent: it decides on an
        -- estimate of the crafts replaced).
        p = L.copy(market)
        p[MBOLT] = 5 * p[MCLOTH] - 100
        local holding = { held = { [MCLOTH] = 5000 } }
        local own = game(prof, p, 135, 300, nil, "from 135, bolt a silver under its cloth")
        local held = game(prof, p, 135, 300, holding, "from 135, bolt a silver under its cloth, the cloth held")
        local forced = inside("bolt a silver under its cloth, the cloth for them held", held)
        local mine = L.madeFirst(own, MBOLT)
        if mine then inside("bolt a silver under its cloth", own) end
        local a, b = measure(own, p), measure(held, p, holding)
        if not (a and b) then
            bag:add("bolt a silver under its cloth: a route without a full cost (%s, %s)", tostring(a), tostring(b))
        elseif forced and a > b * 1.0025 then
            bag:add("bolt a silver under its cloth: the route %s (%s by gold and %dc a craft) where making them first comes to %s",
                mine and ("makes " .. mine.crafts .. " first") or "buys its bolts", L.gold(a), T.CRAFT_TIME, L.gold(b))
        end
        return bag:result(("a silver over its cloth: %s; a silver under: %s (%s by gold and %dc a craft; made first %s)"):format(
            over and ("%d-%d x%d made first"):format(over.from, over.to, over.crafts) or "?",
            mine and ("%d-%d x%d made first"):format(mine.from, mine.to, mine.crafts) or "bought", L.gold(a), T.CRAFT_TIME, L.gold(b)))
    end)

    test("c142.leather", "Leather is bought (or skinned), never made from scraps or lighter leather - even with scraps at a copper and leather five times its price",
        "CHANGELOG 1.4.2 'Leather is bought (or skinned), not made from scraps'; Solver GATHERED", function()
        local prof = 165
        local p = L.copy(market)
        p[L.itemId("Ruined Leather Scraps")] = 1
        for id in pairs(L.GATHERED) do if p[id] then p[id] = p[id] * 5 end end
        local r = game(prof, p, 1, 300, nil, "scraps 1c, leather x5")
        local bag, lines = T.bag(), 0
        for _, s in ipairs(r.steps) do
            if s.madeFor and L.GATHERED[s.item] then bag:add("%d-%d makes %s first for later steps", s.from, s.to, L.item(s.item)) end
            for _, m in ipairs(s.make or {}) do
                if L.GATHERED[m.item] then bag:add("%d-%d %s makes its %s on the way", s.from, s.to, L.spell(s.spell), L.item(m.item)) end
            end
            for _, m in ipairs(s.mats or {}) do
                if L.GATHERED[m.id] then
                    lines = lines + 1
                    if m.priceSource ~= "ah" and m.priceSource ~= "vendor" then
                        bag:add("%d-%d %s: %s is '%s', not bought", s.from, s.to, L.spell(s.spell), L.item(m.id), tostring(m.priceSource))
                    elseif m.unit ~= p[m.id] and m.priceSource == "ah" then
                        bag:add("%d-%d %s: %s at %sc, the auction price is %dc", s.from, s.to, L.spell(s.spell), L.item(m.id), tostring(m.unit), p[m.id])
                    end
                end
            end
        end
        if lines == 0 then return nil, "the route lists no leather at all at these prices" end
        return bag:result(lines .. " leather lines on the route, all bought at the auction price")
    end)

    test("c140.estimate", "Every trainer recipe is learnable before it goes grey (bolts, stones and hides whose colours Forever lowered are estimated from them, flagged)",
        "CHANGELOG 1.4.0 'Bolts of cloth are back in the plans'; Solver requirement()", function()
        local bag, n = T.bag(), 0
        local SW = T.SW("game")
        local F = L.F
        for _, prof in ipairs(L.PROFS) do
            local opts = L.gameOpts(SW, prof, market, 1, 300)
            for _, row in ipairs(SW.Data.professions[prof][2]) do
                local src = row[F.SRC]
                local reachable = not row[F.CAMP] or opts.stationRank[row[F.STATION]]
                if (src == "t" or src == "a") and row[F.GREY] > row[F.YELLOW] and row[F.YELLOW] <= 300 and reachable then
                    n = n + 1
                    local learn = SW.Solver.LearnRank(row, opts, false)
                    if learn >= row[F.GREY] then
                        bag:add("%s: learned at %d, grey at %d", L.spell(row[F.SPELL]), learn, row[F.GREY])
                    end
                end
            end
        end
        local bolt = L.rows(SW, 197)[L.spellId("Bolt of Runecloth")]
        local learn, est = SW.Solver.LearnRank(bolt, L.gameOpts(SW, 197, market, 1, 300), false)
        if not est then bag:add("Bolt of Runecloth's requirement (%d) is not flagged as an estimate", learn) end
        return bag:result(("%d trainer recipes; Bolt of Runecloth estimated at %d (grey %d)"):format(n, learn, bolt[F.GREY]))
    end)

    ------------------------------------------------------------------------------------------ solver comments

    -- every recipe known, and what the cooldown crafts are made of nearly free: the best case for them
    local function cooldownRoute(prof)
        local SW = T.SW("game")
        local p = L.copy(market)
        for _, row in ipairs(SW.Data.professions[prof][2]) do
            if L.COOLDOWN[row[L.F.SPELL]] then
                for i = 1, #row[L.F.MATS], 2 do p[row[L.F.MATS][i]] = 1 end
            end
        end
        return game(prof, p, 1, 300, { known = L.knownAll(SW, prof), realRank = 300 }, "cooldown materials at 1c, all known"), SW
    end

    test("s.cooldown.steps", "Cooldown crafts (transmutes, Mooncloth) are never steps of a route, however cheap their materials",
        "Solver COOLDOWN 'a route used 69 Iron to Gold transmutes - one an hour'", function()
        local bag = T.bag()
        for _, prof in ipairs({ 171, 197 }) do
            local r = cooldownRoute(prof)
            for _, s in ipairs(r.steps) do
                if L.COOLDOWN[s.spell] then bag:add("%s: %d-%d %s is a step", T.profName(prof), s.from, s.to, L.spell(s.spell)) end
                for _, m in ipairs(s.make or {}) do
                    if L.COOLDOWN[m.spell] then bag:add("%s: %d-%d %s makes %s on the way", T.profName(prof), s.from, s.to, L.spell(s.spell), L.item(m.item)) end
                end
            end
        end
        return bag:result("Alchemy and Tailoring, every recipe known, cooldown materials at 1c: no cooldown craft on the route")
    end)

    test("s.cooldown.priced", "...and nothing on the list is priced as if a cooldown craft could be made at will (Mooncloth at the price of its Felcloth)",
        "Solver COOLDOWN 'can't be repeated in a route'", function()
        local bag = T.bag()
        for _, prof in ipairs({ 171, 197 }) do
            local r, SW = cooldownRoute(prof)
            local madeBy = {}
            for _, row in ipairs(SW.Data.professions[prof][2]) do
                if L.COOLDOWN[row[L.F.SPELL]] and row[L.F.ITEM] > 0 then madeBy[row[L.F.ITEM]] = row[L.F.SPELL] end
            end
            for _, s in ipairs(r.steps) do
                for _, m in ipairs(s.mats or {}) do
                    if madeBy[m.id] and m.priceSource ~= "ah" and m.priceSource ~= "vendor" and m.priceSource ~= "unknown" then
                        bag:add("%s: %d-%d %s takes %s x%s at %.0fc ('%s': the price of the %s cooldown; auction %s)", T.profName(prof),
                            s.from, s.to, L.spell(s.spell), L.item(m.id), tostring(m.count), m.unit or -1, tostring(m.priceSource),
                            L.spell(madeBy[m.id]), tostring(market[m.id]))
                    end
                end
            end
        end
        return bag:result("no material priced through a cooldown craft")
    end)
end
