-- Regression suite, part 3: claims that need a particular price situation. Each test builds a small
-- profession of its own - two or three made-up recipes with exactly the prices that create the situation
-- the changelog or the solver's comments describe - so the outcome does not depend on today's auction
-- house. Recipes are L.R{ spell, item = , yellow = , grey = , mats = { item, count, ... }, ... } (see
-- tests/regress_lib.lua); every route is planned with the options tests/run_routes.lua uses unless said.
-- The arithmetic each case relies on is in the comment beside it: a craft's weight is its gold plus
-- CRAFT_TIME per craft, divided by its chance of a point.
-- WHAT A CRAFT IS WORTH is the solver's to say, not this file's. CRAFT_TIME was a silver through 1.5.3 and
-- these cases were written in it ("KNOWN 100c + time = 200"); at another value the same prices are another
-- situation, and a case can pass or fail for a reason that has nothing to do with what it guards. So where
-- a case weighs gold against crafts its prices go through c(): hundredths of a craft's worth. c(100) is one
-- craft's time in gold, the comments' arithmetic reads the same at any CRAFT_TIME, and at a silver a craft
-- c(x) is x copper - the cases exactly as they were written. Cases that compare gold with gold over the
-- same crafts, or what a switch costs (that has a silver of its own, the solver's SWITCH_TIME), stay in
-- plain copper.
return function(T)
    local L = T.L
    local R = L.R
    local test = T.test
    local CT = T.CRAFT_TIME
    -- (a solver whose crafts are worth nothing has nothing to scale by: its cases stay in copper)
    local function c(x) return CT > 0 and x * CT / 100 or x end

    local function facts(sell, vendor) return { vendor or 0, sell or 0, 20, false, 1 } end

    -- items: only the ones that need something other than "no vendor, sells for nothing"
    local function world(recipes, items, settings)
        local all = {}
        for _, r in ipairs(recipes) do
            if r[2] > 0 then all[r[2]] = facts() end
            for i = 1, #r[10], 2 do all[r[10][i]] = facts() end
            if r[11] > 0 then all[r[11]] = facts() end
        end
        for id, f in pairs(items or {}) do all[id] = f end
        local SW, prof = L.synth(recipes, all, settings)
        local names = {}
        for _, r in ipairs(recipes) do names[r[1]] = r.name or tostring(r[1]) end
        return SW, prof, names
    end

    local function N(name, row) row.name = name return row end

    -- the route as "100-110 FAST x10 400c; ..." for the evidence
    local function show(route, names)
        local parts = {}
        for _, s in ipairs(route.steps or {}) do
            parts[#parts + 1] = ("%d-%d %s x%s %sc%s"):format(s.from, s.to, names[s.spell] or tostring(s.spell), tostring(s.crafts),
                s.cost and ("%.0f"):format(s.cost) or "?", s.madeFor and " (made first)" or (s.make and " (makes its own)" or ""))
        end
        if route.gapAt then parts[#parts + 1] = "gap at " .. route.gapAt end
        return #parts > 0 and table.concat(parts, "; ") or "(no steps)"
    end

    local function plan(recipes, prices, from, to, extra, items, tweak)
        local SW, prof, names = world(recipes, items)
        if tweak then tweak(SW) end
        local opts = L.plainOpts(prices, from, to, extra)
        local route = T.solve(SW, prof, opts, "synthetic")
        return route, names, { SW = SW, prof = prof, opts = opts, route = route, label = "synthetic" }
    end

    -- which recipe makes rank `rank`, by name
    local function at(route, names, rank)
        local s = L.stepAt(route, rank)
        return s and (names[s.spell] or tostring(s.spell)) or "(nothing)"
    end

    local function only(route, names, name, from, to)
        for rank = from, to - 1 do
            if at(route, names, rank) ~= name then return false end
        end
        return true
    end

    ------------------------------------------------------------------------------------------ 1.5.0

    test("syn.time", "Big savings in crafts for next to nothing are taken; a handful of crafts for real gold is not",
        "CHANGELOG 1.5.0 'Each craft is worth a silver of not having to do it'; Solver CRAFT_TIME", function()
        local bag = T.bag()
        local function case(fast)
            return plan({
                N("SURE", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),      -- a point a craft
                N("HALF", R{ 2, item = 902, yellow = 1, grey = 201, mats = { 912, 1 } }),         -- about one in two here
            }, { [911] = c(fast), [912] = c(10) }, 100, 110)
        end
        -- (prices in hundredths of a craft's worth: see c() at the top)
        -- SURE at 40: 10 crafts, 400. HALF at 10: about 21 crafts, 210. Eleven crafts saved for 190, not two
        -- crafts' worth: taken.
        local r, names = case(40)
        if not only(r, names, "SURE", 100, 110) then bag:add("11 crafts saved for the worth of 1.9 crafts are not taken: %s", show(r, names)) end
        -- SURE at 2000 a craft: 20000 against 210 to save eleven crafts: not taken.
        r, names = case(2000)
        if not only(r, names, "HALF", 100, 110) then bag:add("pays the worth of 198 crafts to save 11: %s", show(r, names)) end
        return bag:result("10 sure crafts at 0.4 of a craft's worth beat ~21 at 0.1; at 20 crafts' worth each they do not")
    end)

    test("syn.selfpay", "A craft that pays for itself counts as free, never as a gain: of two that sell above their materials the surer is made",
        "CHANGELOG 1.5.0 'counts as free, never as a gain'; Solver ONE ROUTE", function()
        -- both cost 50c of materials; SURE sells for 50c, PROFIT (one point in two) for 5s. Counting profit as a
        -- gain would rank PROFIT first: twice the crafts, twice the profit.
        local r, names = plan({
            N("SURE", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),
            N("PROFIT", R{ 2, item = 902, yellow = 1, grey = 201, mats = { 911, 1 } }),
        }, { [911] = 50 }, 100, 110, nil, { [901] = facts(50), [902] = facts(500) })
        local bag = T.bag()
        if not only(r, names, "SURE", 100, 110) then bag:add("the harder, more profitable recipe is preferred: %s", show(r, names)) end
        for _, s in ipairs(r.steps) do
            if s.cost and s.cost < 0 then bag:add("a step costs %s", tostring(s.cost)) end
        end
        if r.cost ~= 0 then bag:add("the route costs %s, not 0", tostring(r.cost)) end
        return bag:result(show(r, names))
    end)

    -- U needs a material nobody lists; P1 is orange up to 30 and gives nothing after; P3 is learned at 40.
    -- Only U gives skill from 30 to 40.
    local function unpricedCase()
        return plan({
            N("U", R{ 1, item = 901, yellow = 100, grey = 200, mats = { 919, 1 } }),
            N("P1", R{ 2, item = 902, yellow = 30, grey = 30, mats = { 911, 1 } }),
            N("P3", R{ 4, item = 904, yellow = 100, grey = 200, learn = 40, src = "t", mats = { 913, 1 } }),
        }, { [911] = 50, [913] = 5 }, 1, 60)
    end

    test("syn.unpriced.around", "An unlisted material does not wreck the route: it is planned through the recipe that needs it and stays priced around it",
        "CHANGELOG 1.5.0 'One unlisted material no longer wrecks the rest of the route'", function()
        local r, names, e = unpricedCase()
        local bag = T.bag()
        for _, v in ipairs(L.I.cover(e)) do bag:add("%s", v) end
        for _, v in ipairs(L.I.costs(e)) do bag:add("%s", v) end
        if r.mode == "fast" then bag:add("the whole route fell back to fewest crafts") end
        for _, s in ipairs(r.steps) do
            local name = names[s.spell]
            if name ~= "U" and s.cost == nil then bag:add("%d-%d %s has no cost", s.from, s.to, name) end
            if name == "U" and s.cost ~= nil then bag:add("%d-%d U is costed at %s with an unlisted material", s.from, s.to, tostring(s.cost)) end
            if name == "U" and s.to > 40 then bag:add("U runs to %d, past 40 where P3 is priced", s.to) end
        end
        if r.cost ~= nil then bag:add("the route states a full cost (%s) with an unpriced step", tostring(r.cost)) end
        if not (r.knownCost and r.knownCost > 0) then bag:add("nothing of the route is priced") end
        if not r.pricesUnknown then bag:add("the route does not say part of it is unpriced") end
        -- "for the page to say out loud": pricedTo is where the first step without a price starts
        for _, s in ipairs(r.steps) do
            if s.cost == nil then
                if r.pricedTo ~= s.from then bag:add("pricedTo is %s; the first unpriced step starts at %d", tostring(r.pricedTo), s.from) end
                break
            end
        end
        return bag:result(show(r, names))
    end)

    test("syn.unpriced.last", "...and that recipe is a last resort: it takes no rank where a priced recipe still gives a sure point",
        "Solver A RECIPE WE CANNOT PRICE 'never chosen while anything priced gives skill there'", function()
        local r, names = unpricedCase()
        local early = {}
        for rank = 1, 29 do
            if at(r, names, rank) == "U" then early[#early + 1] = rank end
        end
        if #early > 0 then
            return false, ("rank %s made with U (unpriced) where P1 is orange and 50c: %s"):format(table.concat(early, ", "), show(r, names)), #early
        end
        return true, show(r, names)
    end)

    test("syn.floor", "Under the 25% floor a recipe costs more a point, and still wins when everything else is far dearer",
        "CHANGELOG 1.5.0 'The 25% chance floor is a penalty, not a wall'; Solver CHANCE_FLOOR", function()
        local bag = T.bag()
        local function case(high)
            return plan({
                N("LOW", R{ 1, item = 901, yellow = 60, grey = 110, mats = { 911, 1 } }),       -- 10% at 105
                N("HIGH", R{ 2, item = 902, yellow = 300, grey = 400, mats = { 912, 1 } }),
            }, { [911] = c(100), [912] = c(high) }, 105, 106)
        end
        -- (hundredths of a craft's worth) LOW: (100 + 100 of time) / 10% = 2000 a point; under the floor that
        -- counts 2.5 times, 5000. HIGH at 3000 (3100 with its time) wins: without the penalty LOW would...
        local r, names = case(3000)
        if at(r, names, 105) ~= "HIGH" then bag:add("no penalty: a 10%% recipe at 20 crafts' worth a point beats a sure one at 31 (%s)", show(r, names)) end
        -- ...and at 100000 a point LOW wins: a penalty, not a wall.
        r, names = case(100000)
        if at(r, names, 105) ~= "LOW" then bag:add("a wall: the 10%% recipe is refused against a thousand crafts' worth a point (%s)", show(r, names)) end
        return bag:result("a 10% recipe (20 crafts' worth a point) loses to a sure one at 31 and beats one at 1001")
    end)

    test("syn.madecrafts", "Things you make count as crafts: a recipe eating four made parts is not planned as one craft, and bought parts cost no crafts",
        "CHANGELOG 1.5.0 'Bolts and other things you make count as crafts'; Solver planWeight", function()
        local bag = T.bag()
        local function case(ah)
            return plan({
                N("A", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 921, 4 } }),          -- four X a craft
                N("X", R{ 2, item = 921, yellow = 0, grey = 1, mats = { 912, 1 } }),               -- X: 10c, no skill
                N("B", R{ 3, item = 903, yellow = 300, grey = 400, mats = { 913, 1 } }),
            }, { [912] = c(10), [913] = c(340), [921] = ah and c(ah) }, 100, 110)
        end
        -- (hundredths of a craft's worth) X made: A is 40 and five crafts, 540 a point; B is 340 and one craft,
        -- 440. As one craft A would be 140.
        local r, names = case(nil)
        if not only(r, names, "B", 100, 110) then bag:add("with X made by hand A is planned as if it were one craft: %s", show(r, names)) end
        -- X for 9 at auction: A is 36 and one craft.
        r, names = case(9)
        if not only(r, names, "A", 100, 110) then bag:add("with X on the auction house for less than its materials A is not taken: %s", show(r, names)) end
        local list = L.shopping(r)
        if (list[921] or 0) ~= 4 * (r.crafts or 0) then bag:add("the list does not buy the X (%s for %s crafts)", tostring(list[921]), tostring(r.crafts)) end
        return bag:result("four made parts weigh five crafts; bought for a little less they weigh one")
    end)

    test("syn.madecrafts.buy", "...and a part the auction house sells for a little more than its materials is bought, not made at a craft's time each",
        "CHANGELOG 1.5.0 'it no longer makes 244 Linen bolts to save a few copper on bolts the auction house sells'", function()
        -- (hundredths of a craft's worth) X: 10 to make, 11 to buy. A with bought X is 44 and one craft (144 a
        -- point); B is 340 (440 a point). Made, the four X are four crafts: 540 a point.
        local r, names = plan({
            N("A", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 921, 4 } }),
            N("X", R{ 2, item = 921, yellow = 0, grey = 1, mats = { 912, 1 } }),
            N("B", R{ 3, item = 903, yellow = 300, grey = 400, mats = { 913, 1 } }),
        }, { [912] = c(10), [913] = c(340), [921] = c(11) }, 100, 110)
        if not only(r, names, "A", 100, 110) or (r.knownCost or 1e9) > c(1000) then
            return false, ("X costs %.0fc made, %.0fc bought: the route is %s (%s) where A with bought X is %.0fc; with X at %.0fc it is A for %.0fc")
                :format(c(10), c(11), show(r, names), L.gold(r.knownCost), c(440), c(9), c(360))
        end
        return true, show(r, names)
    end)

    test("syn.noprices", "With no prices at all the route is the fewest crafts, and no cost is invented",
        "CHANGELOG 1.5.0 'Without prices it still plans the fewest crafts'; Solver WITHOUT PRICES THE ROUTE COUNTS CRAFTS", function()
        local r, names = plan({
            N("SURE", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),
            N("HALF", R{ 2, item = 902, yellow = 1, grey = 201, mats = { 912, 1 } }),
        }, nil, 100, 110)
        local bag = T.bag()
        if not only(r, names, "SURE", 100, 110) then bag:add("not the fewest crafts: %s", show(r, names)) end
        if r.crafts ~= 10 then bag:add("%s crafts for ten sure points", tostring(r.crafts)) end
        if r.cost ~= nil then bag:add("a cost of %s without prices", tostring(r.cost)) end
        if not r.pricesUnknown then bag:add("does not say the prices are unknown") end
        return bag:result(show(r, names))
    end)

    ------------------------------------------------------------------------------------------ stable

    test("syn.sticky", "The remembered recipe holds against one a little cheaper, gives way to one a fifth cheaper - and to one that needs no more of any material",
        "CHANGELOG 1.5.0 'A stable route', 1.5.3 'Never stable at a loss'; Solver STABLE, NEVER STABLE AT A LOSS", function()
        local bag = T.bag()
        -- (hundredths of a craft's worth) W (remembered): X 100 + Y 15 = 115, 215 with its time. The other
        -- recipe is in a group of its own.
        local function case(otherMats, prices)
            local recipes = {
                N("W", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1, 912, 1 } }),
                N("C", R{ 2, item = 902, yellow = 301, grey = 400, mats = otherMats }),
            }
            local previous = {}
            for rank = 100, 119 do previous[rank] = 1 end
            return plan(recipes, prices, 100, 120, { previous = previous, previousMade = {}, previousMakes = {} })
        end
        -- another material, 8% cheaper all told (198 against 215): the route holds
        local r, names = case({ 913, 1 }, { [911] = c(100), [912] = c(15), [913] = c(98) })
        if not only(r, names, "W", 100, 120) then bag:add("an 8%% saving swaps the remembered recipe: %s", show(r, names)) end
        -- another material, 37% cheaper (135 against 215): the route swaps
        r, names = case({ 913, 1 }, { [911] = c(100), [912] = c(15), [913] = c(35) })
        if not only(r, names, "C", 100, 120) then bag:add("a 37%% saving does not swap it: %s", show(r, names)) end
        -- the same X and no Y, 7% cheaper (200 against 215): needs no more of anything, as sure - never held
        r, names = case({ 911, 1 }, { [911] = c(100), [912] = c(15) })
        if not only(r, names, "C", 100, 120) then bag:add("held to a recipe that needs an extra material for nothing: %s", show(r, names)) end
        return bag:result("holds at 8% cheaper, swaps at 37%, and at once for a recipe using a subset of the materials")
    end)

    ------------------------------------------------------------------------------------------ learning

    test("syn.markup", "A recipe still to learn must beat one in the spellbook by a margin (more when its requirement is a guess), and wins when it halves the cost",
        "Solver UNLEARNED_MARKUP, GUESSED_MARKUP", function()
        local bag = T.bag()
        local function case(price, learn, from, extra)
            local o = { known = { [1] = true }, realRank = from }
            for k, v in pairs(extra or {}) do o[k] = v end
            return plan({
                N("KNOWN", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),
                N("NEW", R{ 2, item = 902, yellow = 301, grey = 400, learn = learn, src = "t", mats = { 912, 1 } }),
            }, { [911] = c(100), [912] = c(price) }, from, from + 10, o)
        end
        -- (hundredths of a craft's worth) KNOWN 100 + time = 200. NEW at 85: 185 x 1.15 = 213: not worth the trip.
        local r, names = case(85, 1, 100)
        if not only(r, names, "KNOWN", 100, 110) then bag:add("sent to a trainer for a craft 7%% lighter (gold and time): %s", show(r, names)) end
        -- NEW at 20: 120 x 1.15 = 138: taken.
        r, names = case(20, 1, 100)
        if not only(r, names, "NEW", 100, 110) then bag:add("a recipe at a fifth of the price is not taken: %s", show(r, names)) end
        -- NEW at 55, requirement unknown (a guess): 155 x 1.40 = 217: not taken ...
        r, names = case(55, 0, 280)
        if not only(r, names, "KNOWN", 280, 290) then bag:add("a guessed requirement is trusted like a known one: %s", show(r, names)) end
        -- ... and with the trainer's own word for it: 155 x 1.15 = 178: taken.
        r, names = case(55, 0, 280, { learnRanks = { [2] = 250 } })
        if not only(r, names, "NEW", 280, 290) then bag:add("with the trainer's word a 45%% cheaper recipe is still refused: %s", show(r, names)) end
        return bag:result("15% for the trip, 40% on a guess; a real saving still wins")
    end)

    test("syn.markup.group", "...and the same margin holds between two interchangeable recipes: a copper cheaper is no reason to visit a trainer",
        "Solver UNLEARNED_MARKUP 'nine crafts of something unlearned beat ten crafts of something in the spellbook'", function()
        -- the same skill, colours and tools: one group. KNOWN 100c, NEW 99c: with the 15% for the trip NEW
        -- weighs more whatever a craft's time is worth (99 x 1.15 > 100, and the time counts 1.15 times too).
        local r, names = plan({
            N("KNOWN", R{ 1, item = 901, yellow = 300, grey = 400, learn = 1, src = "t", mats = { 911, 1 } }),
            N("NEW", R{ 2, item = 902, yellow = 300, grey = 400, learn = 1, src = "t", mats = { 912, 1 } }),
        }, { [911] = 100, [912] = 99 }, 100, 110, { known = { [1] = true }, realRank = 100 })
        if not only(r, names, "KNOWN", 100, 110) then
            return false, ("the character knows KNOWN (100c a craft); the route is %s - a recipe to go and learn, to save 1c a craft"):format(show(r, names))
        end
        return true, show(r, names)
    end)

    test("syn.known", "Knowing a recipe caps what it needs at your own skill - and no lower",
        "CHANGELOG 1.5.0 'Knowing a recipe now only caps what it needs at your own skill'; Solver KNOWING A RECIPE", function()
        -- Z needs 205 (the game's own number); Z2 has no number: estimated 250, but the character at 231 knows it.
        local r, names, e = plan({
            N("BASE", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),
            N("Z", R{ 2, item = 902, yellow = 210, grey = 215, learn = 205, src = "t", mats = { 912, 1 } }),
            N("Z2", R{ 3, item = 903, yellow = 280, grey = 310, learn = 0, src = "t", mats = { 912, 1 } }),
        }, { [911] = 100, [912] = 1 }, 1, 300, { known = { [2] = true, [3] = true }, realRank = 231 })
        local bag = T.bag()
        for rank = 1, 204 do
            if at(r, names, rank) == "Z" then bag:add("Z (needs 205) is made at %d because it is known", rank) break end
        end
        for rank = 1, 230 do
            if at(r, names, rank) == "Z2" then bag:add("Z2 (known at 231) is made at %d", rank) break end
        end
        if at(r, names, 205) ~= "Z" then bag:add("Z, 1c against 1s, is not made at 205 (%s)", at(r, names, 205)) end
        if at(r, names, 231) ~= "Z2" then bag:add("Z2 is not made at 231, the skill it is known at (%s): the estimate (250) was not capped", at(r, names, 231)) end
        for _, v in ipairs(e.SW.Solver.Ungrounded(e.prof, r, e.opts)) do bag:add("Ungrounded flags %s at %d", names[v.spell], v.from) end
        return bag:result(show(r, names))
    end)

    test("syn.learnrank", "The skill a recipe needs: a trainer's word, then the item's requirement, the Classic list if not above yellow, else an estimate (flagged)",
        "Solver requirement(), LearnRank, LEARN_BAND_MAX, LEARN_GAP, LEARN_GAP_FALLBACK", function()
        local SW = L.newSW(true)
        local LR = SW.Solver.LearnRank
        local bag = T.bag(6)
        local function row(spell, learn, yellow, grey, src, camp) return R{ spell, item = 0, yellow = yellow, grey = grey, learn = learn, src = src or "t",
            station = camp and 9100 or 0, camp = camp or false } end
        local function expect(what, got, est, wantRank, wantEst)
            if got ~= wantRank or (est or false) ~= wantEst then
                bag:add("%s: %s%s, should be %s%s", what, tostring(got), est and " (estimate)" or "", tostring(wantRank), wantEst and " (estimate)" or "")
            end
        end
        local o = L.plainOpts(nil, 1, 300)
        SW.Data.trainerRanks = SW.Data.trainerRanks or {}
        SW.Data.trainerRanks[990001], SW.Data.trainerRanks[990002] = 50, 250
        expect("the item's own requirement", select(1, LR(row(990010, 120, 150, 180), o)), select(2, LR(row(990010, 120, 150, 180), o)), 120, false)
        local seen = L.plainOpts(nil, 1, 300, { learnRanks = { [990010] = 77 } })
        expect("a trainer's word over the item's", select(1, LR(row(990010, 120, 150, 180), seen)), select(2, LR(row(990010, 120, 150, 180), seen)), 77, false)
        expect("auto-learned", select(1, LR(row(990011, 0, 30, 60, "a"), o)), select(2, LR(row(990011, 0, 30, 60, "a"), o)), 1, false)
        expect("the Classic list, not above yellow", select(1, LR(row(990001, 0, 100, 130), o)), select(2, LR(row(990001, 0, 100, 130), o)), 50, false)
        -- Classic says 250, the recipe goes yellow at 205 and grey at 215: stale, estimated no earlier than yellow - 10
        expect("a stale Classic rank (above yellow)", select(1, LR(row(990002, 0, 205, 215), o)), select(2, LR(row(990002, 0, 205, 215), o)), 195, true)
        expect("estimate: yellow less its orange band", select(1, LR(row(990012, 0, 100, 130), o)), select(2, LR(row(990012, 0, 100, 130), o)), 70, true)
        expect("estimate: the band capped at 40", select(1, LR(row(990013, 0, 100, 200), o)), select(2, LR(row(990013, 0, 100, 200), o)), 60, true)
        expect("estimate: no usable grey, 10 under yellow", select(1, LR(row(990014, 0, 100, 100), o)), select(2, LR(row(990014, 0, 100, 100), o)), 90, true)
        expect("estimate: never under 1", select(1, LR(row(990015, 0, 20, 60), o)), select(2, LR(row(990015, 0, 20, 60), o)), 1, true)
        expect("the fallback: at least 30 under yellow", select(1, LR(row(990016, 0, 100, 110), o, true)), select(2, LR(row(990016, 0, 100, 110), o, true)), 70, true)
        expect("the fallback is never above the ordinary estimate", select(1, LR(row(990013, 0, 100, 200), o, true)), select(2, LR(row(990013, 0, 100, 200), o, true)), 60, true)
        local known = L.plainOpts(nil, 1, 300, { known = { [990010] = true, [990012] = true }, realRank = 50 })
        expect("known: capped at the character's skill", select(1, LR(row(990012, 0, 100, 130), known)), select(2, LR(row(990012, 0, 100, 130), known)), 50, false)
        known.realRank = 231
        expect("known: not lowered", select(1, LR(row(990010, 120, 150, 180), known)), select(2, LR(row(990010, 120, 150, 180), known)), 120, false)
        local station = L.plainOpts(nil, 1, 300, { stationRank = { [9100] = 140 }, known = { [990017] = true }, realRank = 300 })
        expect("a station recipe waits for its station, known or not", select(1, LR(row(990017, 100, 120, 160, "t", true), station)),
            false, 140, false)
        return bag:result("14 cases")
    end)

    test("syn.fallback", "The lower guess of a requirement is an escape hatch: not used while another recipe gives skill, used (and flagged) where nothing else does",
        "Solver LEARN_GAP_FALLBACK 'only where the safe estimate leaves no recipe at all, and always flagged to the player as an estimate'", function()
        local bag = T.bag()
        -- EARLY: a trainer recipe nobody has seen a requirement for, yellow at 100, grey at 110: estimated 90, at the lowest 70
        local function case(withSafe, from)
            local recipes = { N("EARLY", R{ 2, item = 902, yellow = 100, grey = 110, learn = 0, src = "t", mats = { 912, 1 } }) }
            if withSafe then recipes[2] = N("SAFE", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }) end
            return plan(recipes, { [911] = c(1000), [912] = c(1) }, from, 100)
        end
        -- SAFE costs a thousand times as much (ten crafts' worth against a hundredth) and gives skill: EARLY
        -- still waits for 90
        local r, names = case(true, 80)
        for rank = 80, 89 do
            if at(r, names, rank) == "EARLY" then bag:add("EARLY (estimated 90) is planned at %d although SAFE gives skill there: %s", rank, show(r, names)) break end
        end
        if at(r, names, 90) ~= "EARLY" then bag:add("EARLY, a thousandth of the price, is not planned at 90: %s", show(r, names)) end
        -- nothing else: the lower guess (70) carries the route from 80, and says it is a guess
        r, names = case(false, 80)
        local s = r.steps[1]
        if not s or s.from ~= 80 or not only(r, names, "EARLY", 80, 100) then
            bag:add("with nothing else to make, the route does not use the lower guess from 80: %s", show(r, names))
        else
            if not s.learnEstimated then bag:add("the step made on the lower guess is not flagged as an estimate") end
            if (s.learn or 0) > 80 then bag:add("the step from 80 says it is learned at %s", tostring(s.learn)) end
        end
        -- below even the lower guess there is nothing to plan: the route says where it stops
        r, names = case(false, 60)
        if #r.steps > 0 or r.gapAt ~= 60 then bag:add("from 60, under the lowest guess: %s (gap reported at %s)", show(r, names), tostring(r.gapAt)) end
        return bag:result("waits for 90 while SAFE gives skill; from 80 on the lower guess, flagged; nothing below 70")
    end)

    ------------------------------------------------------------------------------------------ what you have

    test("syn.have", "Only the units in the bags count as paid for: ten of a material do not make a fifty-craft step look free",
        "Solver HAVE_DISCOUNT '27 Murloc Eyes make a 56-eye step look nearly free'", function()
        local bag = T.bag()
        local function case(n)
            return plan({
                N("A", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),     -- X, 1s each
                N("B", R{ 2, item = 902, yellow = 301, grey = 400, mats = { 912, 1 } }),     -- Y, 60c each
            }, { [911] = 100, [912] = 60 }, 1, 51, n > 0 and { haveMats = { [911] = n }, held = { [911] = n } } or nil)
        end
        local r, names = case(0)
        if not only(r, names, "B", 1, 51) then bag:add("with nothing held the dearer recipe is planned: %s", show(r, names)) end
        r, names = case(10)                 -- a fifth of what A would use: A is 82c a craft, still dearer than B
        if not only(r, names, "B", 1, 51) then bag:add("10 X in the bags turn 50 crafts over to A: %s", show(r, names)) end
        r, names = case(50)                 -- all of it: A is 10c a craft
        if not only(r, names, "A", 1, 51) then bag:add("50 X in the bags, enough for the whole step, are not used: %s", show(r, names)) end
        return bag:result("10 of 50 held changes nothing, 50 of 50 is used up")
    end)

    test("syn.have.free", "\"Plan around what I own\": the units in the bags cost nothing, so using them up wins over the cheapest thing to buy",
        "CHANGELOG 1.2.0 'Plan around what I own'; Solver opts.haveFree 'the units you have cost nothing'", function()
        local bag = T.bag()
        local function case(free)
            return plan({
                N("A", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),     -- X, 1s each, ten in the bags
                N("B", R{ 2, item = 902, yellow = 301, grey = 400, mats = { 912, 1 } }),     -- Y, 5c each
            }, { [911] = 100, [912] = 5 }, 100, 110, { haveMats = { [911] = 10 }, held = { [911] = 10 }, haveFree = free or nil })
        end
        -- held units count a tenth of their price: A is 10c a craft, B 5c
        local r, names = case(false)
        if not only(r, names, "B", 100, 110) then bag:add("without the switch, 10c of owned X beats 5c of Y: %s", show(r, names)) end
        -- with the switch they count nothing: A is free
        r, names = case(true)
        if not only(r, names, "A", 100, 110) then bag:add("with the switch on, the ten X in the bags are not used up: %s", show(r, names)) end
        return bag:result("owned at a tenth of the price B (5c) wins; owned for free A is used up")
    end)

    ------------------------------------------------------------------------------------------ shape

    test("syn.breaks", "A craft worth three points still ends its run at a trainer visit",
        "Solver 'a craft that jumps over one (three skill points from 74 to 77) still ends its run there'", function()
        local r, names, e = plan({
            N("TRIPLE", R{ 1, item = 901, yellow = 300, grey = 400, ups = 3, mats = { 911, 1 } }),
        }, { [911] = 10 }, 1, 100, { breaks = { [50] = true } })
        local bag = T.bag()
        for _, check in ipairs({ L.I.cover, L.I.breaks, L.I.crafts, L.I.totals }) do
            for _, v in ipairs(check(e)) do bag:add("%s", v) end
        end
        if #r.steps ~= 2 or r.steps[1].to ~= 50 then bag:add("not two runs meeting at 50: %s", show(r, names)) end
        return bag:result(show(r, names))
    end)

    -- A is orange all the way; B can be made at 105 and 106 only (learned at 105, grey at 107).
    local function switchCase(a, b)
        return plan({
            N("A", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),
            N("B", R{ 2, item = 902, yellow = 107, grey = 107, learn = 105, src = "t", mats = { 912, 1 } }),
        }, { [911] = a, [912] = b }, 100, 110)
    end

    test("syn.switch", "Changing recipe costs about three skill points: two points a little cheaper are not worth two changes, a real saving is",
        "Solver SWITCH_PENALTY 'switching recipe costs as much as ~3 skill points (fewer, longer steps)'", function()
        local bag = T.bag()
        -- A 1s, B 50c: 1s saved over two points, against two changes of recipe - each three times the cheapest
        -- step there with a craft's time at a silver (the solver's SWITCH_TIME, whatever CRAFT_TIME is): 4s50c
        -- to change to B, 6s to change back
        local r, names = switchCase(100, 50)
        if #r.steps ~= 1 or not only(r, names, "A", 100, 110) then bag:add("a recipe 50c cheaper for two points cuts the run in three: %s", show(r, names)) end
        -- A 50s: B saves 49s50c a point
        r, names = switchCase(5000, 50)
        if at(r, names, 105) ~= "B" then bag:add("a recipe a hundredth of the price is not taken where it can be made: %s", show(r, names)) end
        return bag:result("one step when B saves 50c a point; B taken when it saves 49s")
    end)

    test("syn.switch.whole", "...and a recipe worth changing to is made while it stays the cheapest: not left a point early for one forty times the price",
        "Solver SWITCH_PENALTY; CHANGELOG 1.5.0 'One route ... the cheapest one'", function()
        -- A 20s, B 50c at 105 and 106. B for both points costs no more changes of recipe than B for one.
        local r, names = switchCase(2000, 50)
        if at(r, names, 105) == "B" and at(r, names, 106) ~= "B" then
            return false, ("%s - B (50c) is made at 105 and dropped at 106 for A (20s), where B still gives a sure point: 19s50c dearer for the same steps and crafts")
                :format(show(r, names))
        end
        return true, show(r, names)
    end)

    test("syn.gap", "Where nothing can raise skill the route stops there and names what would carry it on; with that recipe for sale it buys it and goes on",
        "Solver 'nothing can raise skill at this rank ... plan up to the gap', GapOptions, buyable", function()
        local bag = T.bag()
        local function case(recipePrice)
            return plan({
                N("G1", R{ 1, item = 901, yellow = 20, grey = 30, mats = { 911, 1 } }),
                N("G2", R{ 2, item = 902, yellow = 100, grey = 200, learn = 40, src = "t", mats = { 911, 1 } }),
                N("BRIDGE", R{ 3, item = 903, yellow = 100, grey = 200, learn = 25, src = "r", ritem = 990, mats = { 911, 1 } }),
            }, { [911] = 10, [990] = recipePrice }, 1, 60)
        end
        local r, names, e = case(nil)
        for _, v in ipairs(L.I.cover(e)) do bag:add("no recipe for sale: %s", v) end
        if r.gapAt ~= 30 then bag:add("no recipe for sale: gap reported at %s, not 30 (%s)", tostring(r.gapAt), show(r, names)) end
        local offered = false
        for _, g in ipairs(r.gapOptions or {}) do if g.spell == 3 then offered = true end end
        if not offered then bag:add("the gap does not name BRIDGE, the recipe that would carry the route on") end
        r, names, e = case(500)
        for _, v in ipairs(L.I.cover(e)) do bag:add("recipe at 5s: %s", v) end
        for _, v in ipairs(L.I.sources(e)) do bag:add("recipe at 5s: %s", v) end
        for _, v in ipairs(L.I.totals(e)) do bag:add("recipe at 5s: %s", v) end
        if r.gapAt or (r.steps[#r.steps] and r.steps[#r.steps].to) ~= 60 then bag:add("recipe at 5s: the route does not reach 60 (%s)", show(r, names)) end
        return bag:result("stops at 30 naming the recipe; buys it at 5s and reaches 60")
    end)

    test("syn.recipe.worth", "A recipe for sale is bought when it saves more than it costs, and only then: its price counts, once",
        "Solver 'starting on a recipe you have to buy costs the recipe, once'; CHANGELOG 1.0.0 'recipes bought on the AH planned in, with their price'", function()
        local bag = T.bag()
        -- ten crafts: DEAR at 10s each, BOUGHT at 10c each once its recipe is bought - 99s saved
        local function case(recipePrice)
            return plan({
                N("DEAR", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),
                N("BOUGHT", R{ 2, item = 902, yellow = 301, grey = 400, learn = 1, src = "r", ritem = 990, mats = { 912, 1 } }),
            }, { [911] = 1000, [912] = 10, [990] = recipePrice }, 100, 110)
        end
        local r, names = case(5000)
        if not only(r, names, "BOUGHT", 100, 110) then bag:add("a recipe at 50s that saves 99s is not bought: %s", show(r, names)) end
        if r.cost ~= 5100 then bag:add("the route with the recipe bought costs %s, not 51s (ten crafts and the recipe once)", tostring(r.cost)) end
        r, names = case(50000)
        if not only(r, names, "DEAR", 100, 110) then bag:add("a recipe at 5g is bought to save 99s: %s", show(r, names)) end
        return bag:result("bought at 50s to save 99s (51s in all); not bought at 5g")
    end)

    test("syn.vendor", "A recipe a vendor sells is planned at the vendor's price when that is under the auction's (and at a price the player saw, first); bought once",
        "CHANGELOG 1.5.2 'Recipes a vendor sells say which vendor'; Solver buyable", function()
        local bag = T.bag()
        local function case(ah, seen, buy)
            return plan({
                N("DEAR", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),
                N("BOUGHT", R{ 2, item = 902, yellow = 301, grey = 400, learn = 1, src = "r", ritem = 990, mats = { 912, 1 } }),
            }, { [911] = 1000, [912] = 10, [990] = ah }, 100, 150,
               { vendorPrices = seen and { [990] = seen } or {}, buyRecipes = buy },
               nil, function(SW) SW.Data.recipeVendors = { [990] = { price = 300 } } end)
        end
        local function recipe(r)
            for _, s in ipairs(r.steps) do
                for _, t in ipairs(s.prereqs or {}) do if t.recipe then return t end end
            end
        end
        local function check(what, ah, seen, wantCost, wantSrc)
            local r, names, e = case(ah, seen, true)
            local t = recipe(r)
            if not only(r, names, "BOUGHT", 100, 150) or not t then
                bag:add("%s: the recipe is not bought (%s)", what, show(r, names))
            elseif t.cost ~= wantCost or t.priceSource ~= wantSrc then
                bag:add("%s: planned at %sc from '%s', should be %dc from '%s'", what, tostring(t.cost), tostring(t.priceSource), wantCost, wantSrc)
            end
            for _, v in ipairs(L.I.sources(e)) do bag:add("%s: %s", what, v) end
            for _, v in ipairs(L.I.totals(e)) do bag:add("%s: %s", what, v) end
        end
        check("auction 7s, vendor 3s", 700, nil, 300, "vendor")
        check("auction 2s, vendor 3s", 200, nil, 200, "ah")
        check("auction 7s, the player saw it for 1s50c", 700, 150, 150, "vendor")
        local r, names = case(700, nil, false)
        if not only(r, names, "DEAR", 100, 150) then bag:add("with recipe buying off the route still uses a recipe it does not know: %s", show(r, names)) end
        return bag:result("3s vendor under a 7s auction, 2s auction under the vendor, a seen 1s50c under both; not used when buying is off")
    end)

    test("syn.sources", "Recipes the character cannot have are not planned: quest and other specializations' recipes, the other faction's, cooldown crafts",
        "Solver usable, FACTION_ONLY, COOLDOWN", function()
        local bag = T.bag()
        local HORDE, ALLIANCE, MOONCLOTH = 1229504, 1263425, 18560
        local recipes = function()
            return {
                N("BASE", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),                                -- 10s a craft
                N("QUEST", R{ 2, item = 902, yellow = 301, grey = 400, src = "q", mats = { 912, 1 } }),
                N("SPEC", R{ 3, item = 903, yellow = 302, grey = 400, learn = 1, src = "s:Gnomish", mats = { 912, 1 } }),
                N("HORDE", R{ HORDE, item = 904, yellow = 303, grey = 400, learn = 1, src = "t", mats = { 912, 1 } }),
                N("ALLIANCE", R{ ALLIANCE, item = 905, yellow = 304, grey = 400, learn = 1, src = "t", mats = { 913, 1 } }),
                N("COOLDOWN", R{ MOONCLOTH, item = 906, yellow = 305, grey = 400, learn = 1, src = "t", mats = { 912, 1 } }),
            }
        end
        local prices = { [911] = 1000, [912] = 1, [913] = 2 }
        local function case(what, extra, want)
            local r, names = plan(recipes(), prices, 100, 110, extra)
            if not only(r, names, want, 100, 110) then bag:add("%s: %s (should be %s)", what, show(r, names), want) end
        end
        case("an Alliance character", { faction = "Alliance" }, "ALLIANCE")
        case("a Horde character", { faction = "Horde" }, "HORDE")
        case("a Horde character with the Gnomish specialization", { faction = "Horde", spec = "Gnomish" }, "SPEC")
        case("another specialization", { faction = "Horde", spec = "Goblin" }, "HORDE")
        case("the quest recipe known", { faction = "Alliance", known = { [2] = true }, realRank = 100 }, "QUEST")
        -- with the faction recipes out of the way only BASE is left: the cooldown craft is never planned, known or not
        local r, names = plan({ recipes()[1], recipes()[6] }, prices, 100, 110, { known = { [MOONCLOTH] = true }, realRank = 100 })
        if not only(r, names, "BASE", 100, 110) then bag:add("a known cooldown craft at 1c: %s", show(r, names)) end
        return bag:result("6 characters: each planned with the cheapest recipe it may use")
    end)

    test("syn.tools", "A tool the character lacks is put on the route before the step that needs it - made if the profession can, else bought; none to be had, no step",
        "Solver 'Tools: before the first step that needs one the player doesn't have'", function()
        local bag = T.bag()
        local CAT, TOOL = 9001, 950
        local function case(what, toolVendor, withMaker, owned, wantName, wantPrereq)
            local recipes = {
                N("BASE", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),                        -- 10s a craft
                N("NEEDS", R{ 2, item = 902, yellow = 301, grey = 400, mats = { 912, 1 }, tools = { CAT } }),      -- 10c, needs the tool
            }
            if withMaker then recipes[#recipes + 1] = N("TOOLMAKER", R{ 3, item = TOOL, yellow = 302, grey = 400, mats = { 913, 2 } }) end
            local r, names, e = plan(recipes, { [911] = 1000, [912] = 10, [913] = 50 }, 100, 120,
                { owned = owned and { [TOOL] = true } or {} }, { [TOOL] = facts(0, toolVendor) },
                function(SW) SW.Data.tools[CAT] = { 99, 1, { TOOL } } end)
            if not only(r, names, wantName, 100, 120) then bag:add("%s: %s (should be %s)", what, show(r, names), wantName) return end
            local t = r.steps[1].prereqs and r.steps[1].prereqs[1]
            if wantPrereq == "none" then
                if t then bag:add("%s: a prerequisite is listed all the same", what) end
            elseif not (t and t.tool and t.item == TOOL) then
                bag:add("%s: the tool is not on the route before the step", what)
            elseif wantPrereq == "buy" and not (t.buy and t.cost == toolVendor) then
                bag:add("%s: the tool should be bought for %dc (cost %s)", what, toolVendor, tostring(t.cost))
            elseif wantPrereq == "make" and not (t.spell == 3 and t.cost == 100) then
                bag:add("%s: the tool should be made (recipe %s, cost %s)", what, tostring(t.spell), tostring(t.cost))
            end
            for _, v in ipairs(L.I.prereqs(e)) do bag:add("%s: %s", what, v) end
            for _, v in ipairs(L.I.totals(e)) do bag:add("%s: %s", what, v) end
        end
        case("a vendor sells the tool for 5s", 500, false, false, "NEEDS", "buy")
        case("the profession makes the tool", nil, true, false, "NEEDS", "make")
        case("the tool is in the bags", nil, false, true, "NEEDS", "none")
        case("no way to get the tool", nil, false, false, "BASE", "none")
        return bag:result("bought, made, already owned, or the recipe left out")
    end)

    test("syn.station", "A recipe that needs a workstation waits until the profession can build it, names the station once, and is out when it cannot be built",
        "Solver stationRank, usable 'You build the station'; 'reached 300 through 74 Spinning Wheel crafts and never mentioned a wheel'", function()
        local bag = T.bag()
        local STATION, WHEEL = 9100, 960
        local function case(stationRank)
            return plan({
                N("BASE", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),                                              -- 10s
                N("ATWHEEL", R{ 2, item = 902, yellow = 301, grey = 400, learn = 100, src = "t", station = STATION, camp = true, mats = { 912, 1 } }),
                N("WHEEL", R{ 3, item = WHEEL, yellow = 140, grey = 160, learn = 140, src = "r", ritem = 991, mats = { 913, 1 } }),
            }, { [911] = 1000, [912] = 10, [913] = 77 }, 100, 180, { stationRank = stationRank, breaks = { [150] = true } },
               nil, function(SW) SW.STATION_CRAFT[STATION] = { 3, WHEEL } end)
        end
        local r, names, e = case({ [STATION] = 140 })
        for rank = 100, 139 do
            if at(r, names, rank) == "ATWHEEL" then bag:add("the station recipe is made at %d; the station can be built at 140", rank) break end
        end
        if not only(r, names, "ATWHEEL", 140, 180) then bag:add("from 140 the 10c station recipe is not used: %s", show(r, names)) end
        local named = 0
        for _, s in ipairs(r.steps) do
            for _, t in ipairs(s.prereqs or {}) do
                if t.station == STATION then
                    named = named + 1
                    if t.item ~= WHEEL or t.cost ~= 77 then bag:add("the station is listed as item %s for %sc", tostring(t.item), tostring(t.cost)) end
                    if s.spell ~= 2 or s.from ~= 140 then bag:add("the station is listed at %d-%d %s, not before its first use", s.from, s.to, names[s.spell]) end
                end
            end
        end
        if named ~= 1 then bag:add("the station is named %d times on the route", named) end
        for _, v in ipairs(L.I.totals(e)) do bag:add("%s", v) end
        r, names = case({})
        if not only(r, names, "BASE", 100, 180) then bag:add("a station this profession cannot build is planned anyway: %s", show(r, names)) end
        return bag:result("used from 140, the wheel named once at 77c; unused when no rank builds it")
    end)

    test("syn.prefer", "Of interchangeable recipes the cheapest is planned and the others offered; the player's choice among them is the one planned",
        "Solver 'Interchangeable recipes ... the cheapest, or the one the player asked for'", function()
        local bag = T.bag()
        local function case(prefer)
            return plan({
                N("CHEAP", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),
                N("DEAR", R{ 2, item = 902, yellow = 300, grey = 400, mats = { 912, 1 } }),
            }, { [911] = 10, [912] = 30 }, 100, 110, { prefer = prefer })
        end
        local r, names = case(nil)
        if not only(r, names, "CHEAP", 100, 110) then bag:add("the dearer of two interchangeable recipes is planned: %s", show(r, names)) end
        local alts = r.steps[1] and r.steps[1].alts
        if not (alts and alts[1] and alts[1].spell == 2) then bag:add("the other recipe is not offered as an alternative") end
        r, names = case({ [2] = true })
        if not only(r, names, "DEAR", 100, 110) then bag:add("the player's choice is not planned: %s", show(r, names)) end
        return bag:result("the cheaper by default with the other offered; the chosen one when asked")
    end)

    test("syn.prefer.floor", "...and the 25% floor does not hold a chosen recipe back: it decides what is recommended, never what a player may make",
        "Solver CHANCE_FLOOR 'unless they asked for this one ... A choice outranks our judgement about the odds'", function()
        local bag = T.bag()
        -- (hundredths of a craft's worth) LOW1 and LOW2 are interchangeable, 10% at 105: 2000 and 2100 a point,
        -- 5000 and 5250 under the floor. HIGH: 3100.
        local function case(prefer)
            return plan({
                N("LOW1", R{ 1, item = 901, yellow = 60, grey = 110, mats = { 911, 1 } }),
                N("LOW2", R{ 2, item = 902, yellow = 60, grey = 110, mats = { 913, 1 } }),
                N("HIGH", R{ 3, item = 903, yellow = 300, grey = 400, mats = { 912, 1 } }),
            }, { [911] = c(100), [913] = c(110), [912] = c(3000) }, 105, 106, { prefer = prefer })
        end
        local r, names = case(nil)
        if at(r, names, 105) ~= "HIGH" then bag:add("nothing chosen: the 10%% recipe is recommended over a sure one at 31 crafts' worth (%s)", show(r, names)) end
        r, names = case({ [2] = true })
        if at(r, names, 105) ~= "LOW2" then bag:add("LOW2 chosen by the player (21 crafts' worth a point against 31) is refused for its odds: %s", show(r, names)) end
        return bag:result("unchosen, a 10% recipe loses to a sure one at 31 crafts' worth a point; chosen, it is planned")
    end)

    test("syn.colors", "Colours the game itself showed beat the datamined ones",
        "Solver 'Thresholds the game itself showed us beat our datamined ones'", function()
        local bag = T.bag()
        local function case(colors)
            return plan({
                N("DATA", R{ 1, item = 901, yellow = 300, grey = 400, mats = { 911, 1 } }),       -- orange by the data, 10c
                N("OTHER", R{ 2, item = 902, yellow = 301, grey = 400, mats = { 912, 1 } }),      -- 1s
            }, { [911] = 10, [912] = 100 }, 110, 120, { colors = colors })
        end
        local r, names = case(nil)
        if not only(r, names, "DATA", 110, 120) then bag:add("by the data alone: %s", show(r, names)) end
        r, names = case({ [1] = { yellow = 100, grey = 105 } })        -- the game showed it grey at 105
        if not only(r, names, "OTHER", 110, 120) then bag:add("a recipe the game showed grey at 105 is planned at 110: %s", show(r, names)) end
        return bag:result("a recipe seen grey at 105 is not planned at 110")
    end)

    ------------------------------------------------------------------------------------------ make first

    -- BOLT (two X) is what USER is made of, one a craft. Nothing here sells to a vendor, so a cost is what is spent.
    local BOLT, X = 921, 911
    local function boltCase(yellow, grey, prices, from, to, extra)
        return plan({
            N("BOLT", R{ 1, item = BOLT, yellow = yellow, grey = grey, mats = { X, 2 } }),
            N("USER", R{ 2, item = 902, yellow = 300, grey = 400, mats = { BOLT, 1 } }),
        }, prices, from, to, extra)
    end
    -- crafts in all: the steps' own and the intermediates made on the way for them
    local function casts(route)
        local n = 0
        for _, s in ipairs(route.steps or {}) do
            n = n + (s.crafts or 0)
            for _, m in ipairs(s.make or {}) do n = n + math.ceil((s.crafts or 0) * m.per - 1e-6) end
        end
        return n
    end

    test("syn.first", "Bolts first, all of them: cheaper made than bought and still giving skill, they are one step of their own; the steps after it take them ready made and the list buys the cloth",
        "CHANGELOG 1.4.0 'Bolts first, all of them', 1.4.3 'Made first when it pays, even when the auction house is a little cheaper'; Solver MAKE THEM FIRST", function()
        local bag = T.bag(6)
        local function check(what, r, names, e, held)
            local step = L.madeFirst(r, BOLT)
            if not step then bag:add("%s: no step makes the bolts first (%s)", what, show(r, names)) return end
            if step.from ~= 100 then bag:add("%s: the bolts step starts at %d, not where the route starts", what, step.from) end
            local list = L.shopping(r)
            if (list[BOLT] or 0) > 0 then bag:add("%s: the list still buys %s bolts", what, tostring(list[BOLT])) end
            if (list[X] or 0) ~= 2 * step.crafts then bag:add("%s: the list buys %s X for %d bolts (two each)", what, tostring(list[X]), step.crafts) end
            local used = 0
            for _, s in ipairs(r.steps) do
                for _, m in ipairs(s.mats or {}) do
                    if m.id == BOLT then
                        used = used + (m.count or 0)
                        if m.priceSource ~= "made" or m.unit ~= 0 then bag:add("%s: %d-%d %s takes its bolts as '%s' at %sc", what, s.from, s.to, names[s.spell], tostring(m.priceSource), tostring(m.unit)) end
                    end
                end
            end
            if used == 0 then bag:add("%s: bolts are made first and nothing uses one (%s)", what, show(r, names)) end
            if step.crafts < used - (held or 0) then bag:add("%s: %d bolts made (%d held) for %d used", what, step.crafts, held or 0, used) end
            for _, check in ipairs({ L.I.cover, L.I.madefirst, L.I.totals, L.I.costs, L.I.nosplit }) do
                for _, v in ipairs(check(e)) do bag:add("%s: %s", what, v) end
            end
        end
        -- bolts orange to 110, grey at 115: 20c made, 25c bought
        local r, names, e = boltCase(110, 115, { [X] = 10, [BOLT] = 25 }, 100, 130)
        check("bolt 25c at auction, 20c made", r, names, e)
        -- five of them already in the bags: five fewer to make
        r, names, e = boltCase(110, 115, { [X] = 10, [BOLT] = 25 }, 100, 130, { held = { [BOLT] = 5 }, haveMats = { [BOLT] = 5 } })
        check("5 bolts held", r, names, e, 5)
        -- orange bolts a twentieth cheaper bought (19s against 20s of X): made first all the same, for the skill they give
        r, names, e = boltCase(120, 140, { [X] = 1000, [BOLT] = 1900 }, 100, 130)
        check("bolt 19s at auction, 20s made", r, names, e)
        return bag:result("made first when cheaper made, less the five held, and when a twentieth cheaper bought")
    end)

    test("syn.first.reach", "A make-first step claims no more skill than its crafts can give",
        "Solver MakeAllStep 'the skill they are expected to reach'; any solver", function()
        local r, names, e = boltCase(120, 140, { [X] = 1000, [BOLT] = 1900 }, 100, 130)
        local bag = T.bag()
        for _, v in ipairs(L.I.crafts(e)) do bag:add("%s", v) end
        for _, v in ipairs(L.I.cover(e)) do bag:add("%s", v) end
        return bag:result(show(r, names))
    end)

    test("syn.first.bought", "Bought cheaper than made, it stays bought - and a bolt that gives next to no skill is not made first for a copper",
        "CHANGELOG 1.4.0 'Bought cheaper than made (Rugged Leather), it stays bought', 1.5.0 'it no longer makes 244 Linen bolts to save a few copper'; Solver PaysToMakeFirst", function()
        local bag = T.bag()
        local function check(what, r, names)
            local made = L.madeFirst(r, BOLT)
            for _, s in ipairs(r.steps) do
                if s.make then made = made or s end
            end
            if made then bag:add("%s: the bolts are made (%s)", what, show(r, names)) return end
            local list = L.shopping(r)
            if (list[BOLT] or 0) <= 0 or (list[X] or 0) > 0 then bag:add("%s: the list buys %s bolts and %s X", what, tostring(list[BOLT]), tostring(list[X])) end
        end
        -- a bolt for 5c at auction, 20c of X to make: USER with bought bolts is the route
        local r, names = boltCase(120, 140, { [X] = 10, [BOLT] = 5 }, 100, 130)
        check("bolt 5c at auction, 20c made", r, names)
        -- a bolt a copper cheaper bought, and nearly grey (one point in ten): ten crafts for a point are not worth making
        r, names = boltCase(10, 110, { [X] = 10, [BOLT] = 19 }, 100, 110)
        check("bolt 19c at auction, 20c made, 10% a point", r, names)
        return bag:result("bought at a quarter of the price; bought when a copper cheaper and making them gives a tenth of a point each")
    end)

    test("syn.first.sticky", "The last route's choice about making them first stands against a small move in price, either way, and gives way to a big one",
        "Solver STABLE 'a make-first step only when it pays by that much more (or less)'; PaysToMakeFirst 'the last route's choice stands unless the other way is STICKY better'", function()
        -- (prices in hundredths of a craft's worth; "10s" below is 1000 of them, ten crafts' worth)
        -- X 10s (a bolt made: 20s). Planned afresh, the bolts are bought up to 10s at auction and made first from 10s50c.
        local function case(auction, last)
            local extra
            if last then
                local previous, made, makes = L.remember(last, false)
                extra = { previous = previous, previousMade = made, previousMakes = makes }
            end
            return boltCase(120, 140, { [X] = c(1000), [BOLT] = c(auction) }, 100, 130, extra)
        end
        local madeLast, boughtLast = case(1900), case(500)
        if not L.madeFirst(madeLast, BOLT) or L.madeFirst(boughtLast, BOLT) then
            return nil, "bolts at 19s are not made first, or bolts at 5s are: the situation is not there"
        end
        local bag = T.bag()
        local function first(auction, last) return L.madeFirst(case(auction, last), BOLT) ~= nil end
        if first(1000, nil) then bag:add("planned afresh with the bolt at 10s, the bolts are made first: the test's own yardstick moved") end
        if not first(1100, nil) then bag:add("planned afresh with the bolt at 11s, the bolts are not made first: the test's own yardstick moved") end
        if not first(1000, madeLast) then bag:add("the last route made the bolts first; at 10s a bolt (afresh: bought) the step is dropped") end
        if first(1100, boughtLast) then bag:add("the last route bought its bolts; at 11s a bolt (afresh: made first) a make-first step appears") end
        if first(700, madeLast) then bag:add("the last route made the bolts first; at 7s a bolt, a third of their cost made, they are still made first") end
        if not first(1500, boughtLast) then bag:add("the last route bought its bolts; at 15s a bolt they are still not made first") end
        return bag:result("made first last time: kept at 10s, dropped at 7s; bought last time: kept at 11s, made first at 15s")
    end)

    test("syn.first.undone", "Deciding against 'make them first' leaves the route no worse than it was: never dearer and longer than making the bolts on the way",
        "Solver MAKE THEM FIRST 'could not plan the rest that way: keep the route as it was'; CHANGELOG 1.5.0 'One route ... the cheapest one'", function()
        -- (hundredths of a craft's worth) bolts orange to 120: USER making its own bolt is two points for 20
        -- and two crafts - 16 of each for the 30 points (the last ten with the bolt yellow), 320. BOLT alone
        -- is a point a craft: 34 crafts, 680. Judged by the solver's own measure: gold and CRAFT_TIME a craft.
        local r, names = boltCase(120, 140, { [X] = c(10), [BOLT] = c(25) }, 100, 130)
        local gold, n = r.knownCost or math.huge, casts(r)
        local best = c(320) + CT * 32
        if gold + CT * n > best * 1.05 then
            return false, ("%s: %.0fc and %d crafts, where USER making its own bolts takes %.0fc and 32 crafts (%+.0f%% by gold and a craft's time, %dc)")
                :format(show(r, names), gold, n, c(320), 100 * ((gold + CT * n) / best - 1), CT)
        end
        return true, ("%s: %.0fc, %d crafts"):format(show(r, names), gold, n)
    end)

    test("syn.first.dropped", "A 'make them first' step that turns out not to be needed leaves no hole: its ranks are planned like any other",
        "CHANGELOG 1.4.3 'Fixed: routes with skill missing in the middle'; Solver 'the rest needs none after all'", function()
        -- USER takes five bolts, and both it and the bolt turn yellow at 110. Making the bolts the plan first
        -- asked for carries the skill so far that what is left needs fewer, and the count never settles
        -- (found by search: this drives 1.5.3 through 'the rest needs none after all'; with that branch
        -- taken out, the route has no step at all from 100 to 130).
        local bag = T.bag()
        for _, auction in ipairs({ 1900, 1990 }) do
            local r, names, e = plan({
                N("BOLT", R{ 1, item = BOLT, yellow = 110, grey = 130, mats = { X, 2 } }),
                N("USER", R{ 2, item = 902, yellow = 110, grey = 140, mats = { BOLT, 5 } }),
            }, { [X] = 1000, [BOLT] = auction }, 100, 130)
            for _, check in ipairs({ L.I.cover, L.I.crafts, L.I.madefirst, L.I.totals, L.I.costs }) do
                for _, v in ipairs(check(e)) do bag:add("bolt %dc at auction: %s (%s)", auction, v, show(r, names)) end
            end
        end
        return bag:result("every rank from 100 to 130 has a step, with the bolt at 19s and at 19s90c")
    end)

    ------------------------------------------------------------------------------------------ arithmetic

    test("syn.static", "The fewest-crafts fallback weighs materials by the vendor value of what they are smelted from: six Bronze Bars are half again dearer than twelve Copper",
        "Solver 'how heavy the materials are': '6 bronze bars expand to 3 copper + 3 tin ore = 90c, against 12 copper bars = 60c'", function()
        local SW = T.SW("game")
        if not SW.Data.smelting then return nil, "Data/Smelting.lua is not loaded" end
        local bronze = SW.Solver.StaticWeight(R{ 1, yellow = 1, grey = 2, mats = { L.itemId("Bronze Bar"), 6 } })
        local copper, kinds = SW.Solver.StaticWeight(R{ 2, yellow = 1, grey = 2, mats = { L.itemId("Copper Bar"), 12 } })
        local bag = T.bag()
        if bronze ~= 90 then bag:add("6 Bronze Bars weigh %s, not 90", tostring(bronze)) end
        if copper ~= 60 then bag:add("12 Copper Bars weigh %s, not 60", tostring(copper)) end
        if kinds ~= 1 then bag:add("one kind of material counted as %s", tostring(kinds)) end
        return bag:result("6 bronze 90c, 12 copper 60c")
    end)

    test("syn.counts", "Counting: a cloak and its bolt are two points; parts that come two at a time are whole crafts; luck never goes under the fewest crafts",
        "CHANGELOG 1.4.0 'Linen Cloak 1-20 is 10 cloaks, not 19', 'made in whole crafts'; Solver EffStats, PointCrafts, MatCount, LuckCrafts", function()
        local S = L.newSW(true).Solver
        local bag = T.bag(6)
        local function near(what, got, want)
            if type(got) ~= "number" or math.abs(got - want) > 1e-9 then bag:add("%s: %s, should be %s", what, tostring(got), tostring(want)) end
        end
        local bolt = { { per = 1, yellow = 300, grey = 400, ups = 1, learn = 1 } }
        local mean, var, most = S.EffStats(300, 400, 1, bolt, 10)
        near("skill-ups a craft, cloak + orange bolt", mean, 2)
        near("their variance", var, 0)
        near("the most a craft gives", most, 2)
        local crafts, spread, fewest = S.PointCrafts(300, 400, 1, bolt, 10)
        near("crafts a point, cloak + orange bolt", crafts, 0.5)
        near("fewest crafts a point", fewest, 0.5)
        near("spread", spread, 0)
        crafts, spread, fewest = S.PointCrafts(100, 140, 1, nil, 130)      -- 25%: geometric
        near("crafts a point at 25%", crafts, 4)
        near("their variance at 25%", spread, 12)
        near("fewest at 25%", fewest, 1)
        if S.PointCrafts(100, 140, 1, nil, 140) ~= nil then bag:add("a grey recipe has a crafts-per-point") end
        local greyBolt = { { per = 1, yellow = 10, grey = 20, ups = 1, learn = 1 } }
        near("a grey bolt adds nothing", (S.EffStats(300, 400, 1, greyBolt, 50)), 1)
        -- Fire Oil comes two at a time: 15 elixirs take 8 crafts of oil and 16 Firefin Snapper
        local step = { make = { { per = 0.5, qty = 2, mats = { 6359, 2 } } }, direct = { [3371] = 1 } }
        near("snapper for 15 elixirs", S.MatCount(step, 6359, 1, 15), 16)
        near("vials for 15 elixirs", S.MatCount(step, 3371, 1, 15), 15)
        near("a plain step's count", S.MatCount({}, 2589, 2, 15), 30)
        near("average luck, no spread", S.LuckCrafts(10, 0, 10, 0), 10)
        near("bad luck adds 1.28 deviations", S.LuckCrafts(10.2, 4, 5, 1.2816), 13)
        near("good luck never under the fewest", S.LuckCrafts(10.2, 400, 10, -1.2816), 10)
        return bag:result("17 values")
    end)
end
