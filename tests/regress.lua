-- Regression suite for Project Income's route solver (Core/Solver.lua). It protects what the CHANGELOG
-- (1.4.0 - 1.5.3) and the solver's comments say the route does, and checks the things every route must
-- satisfy whatever solver planned it. Run from the repo root:
--     lua5.1 tests/regress.lua                               the working tree's ProjectIncome/
--     PI_ROOT=<path>/ProjectIncome lua5.1 tests/regress.lua  another copy (the shipped 1.5.3, say)
--     luajit tests/regress.lua                               the same suite under LuaJIT
-- Options:
--     -v, --verbose    show the evidence of passing tests too
--     --only <text>    only the tests whose id contains <text> (plain text; may be repeated)
--     --quick          leave out the slow tests
--     --strict         count the known failures of 1.5.3 as failures
--     --baseline       judge the solver as if it were the shipped 1.5.3, whatever its text (see KNOWN)
--     --list           list the tests and exit
--     --fingerprint    print one line per route of the fingerprint set and exit (the tests that compare
--                      two processes run the suite with this)
-- Output: one line per test - PASS, FAIL (with the evidence), KNOWN (fails the way 1.5.3 does: see the
-- KNOWN table below) or SKIP (the fixture's prices do not create the situation; it says why) - then a
-- summary. Exit status 1 when a test fails that is not a known failure of 1.5.3, a known one got worse,
-- or one that was fixed since fails again; 2 when the suite could not start; else 0.
--
-- The tests live in tests/regress_invariants.lua (any route, any solver), tests/regress_claims.lua (the
-- CHANGELOG's claims on the real prices in tests/prices/) and tests/regress_synth.lua (claims that need a
-- particular price situation, built from a few made-up recipes). Helpers: tests/regress_lib.lua.
-- The fixture's prices are not the author's prices of the day a claim was written, so a test asserts the
-- PROPERTY ("no step below the skill its recipe needs"), never a route copied from the changelog.
-- The suite has a test of its own, tests/regress_mutants.lua: 1.5.3 with one documented fix taken out
-- again, some fifty times over, and the suite has to go red on each.

local DIR = (arg and arg[0] or "tests/regress.lua"):match("^(.*)[/\\][^/\\]*$") or "."

---------------------------------------------------------------------------------------------- known failures
-- KNOWN FAILURES OF 1.5.3. Each is a FINDING: something the shipped solver does that its own changelog or
-- comments say it does not (or that no route should). A test listed here prints KNOWN instead of FAIL and
-- does not fail the run - unless it finds more violations than `atMost` (the most 1.5.3 shows, under
-- lua5.1 or LuaJIT), which is a regression on top of the finding.
-- `evidence` is what the shipped 1.5.3 printed (PI_ROOT = the untouched copy, tests/prices/latest.lua).
-- `cause` is where in Core/Solver.lua the reviewer traced it to (a pointer for the fix, not part of the test).
-- `fixed` marks a finding the working tree has since fixed (the date it first passed here, under lua5.1 and
-- LuaJIT). The entry stays, because the shipped 1.5.3 still fails it - but on any other solver the test must
-- now pass: failing there is a REGRESSION and fails the run. The suite tells the two apart by the text of
-- Core/Solver.lua (SHIPPED_SOLVER below; --baseline says "judge this one as 1.5.3", for a patched copy of it).
-- When a fix lands for an entry that has no `fixed` yet, its line reads "PASS (a known failure of 1.5.3
-- that passes here ...)": add `fixed` then, so the test guards the fix.
-- `sometimes` says when 1.5.3 fails a test only now and then (a passing run on 1.5.3 is then no surprise).
local SHIPPED_SOLVER = { hash = "430736a4", bytes = 105359 }   -- 1.5.3's Core/Solver.lua, carriage returns left out
local KNOWN = {
    ["inv.crafts"] = { atMost = 1, fixed = "2026-11-29",
        why = "a make-first step claims more skill than its crafts can give",
        evidence = "Engineering plain 1-300: '240-260 Dense Blasting Powder x15' - 15 crafts cannot give 20 points; the next step starts at 260",
        cause = "SolveMadeFirst: `fresh.to = st.to` keeps the range of an earlier, larger count after the count settled lower" },
    ["inv.listed"] = { atMost = 8, fixed = "2026-11-29",
        why = "a step lists an intermediate at a 'craft' price: not bought, not made by any step, its crafts and materials off the route",
        evidence = "Tailoring game 150-300: '150-180 Black Silk Pack' lists Bolt of Silk Cloth x170 at 800c 'craft' (auction 855c). 4 lines in 128 routes under lua5.1, 4-7 under LuaJIT",
        cause = "SolveOnce: a recipe priced with its part 'made' ties with its make-your-own twin once the part gives no skill, and either may win; the pricer's 'craft' source reaches the list" },
    ["inv.prereqs"] = { atMost = 4, fixed = "2026-11-29",
        why = "a make-first step that needs a tool comes before the route says to get the tool",
        evidence = "Engineering game 150-300: '150-157 Gold Power Core' (made first; needs Blacksmith Hammer and Arclight Spanner) - both are listed at '170-175 Gyrochronatom'",
        cause = "MakeAllStep returns prereqs = {}; tools are added in SolveOnce, before the make-first step exists" },
    ["inv.safe"] = { atMost = 8, fixed = "2026-11-29",
        why = "an intermediate is made on the way 5-10 points before the planner's own estimate says a trainer teaches it",
        evidence = "Tailoring plain 1-300: '195-205 Runecloth Belt' makes Bolt of Runecloth from 195; estimate 205, fallback 180. 7 steps in 128 routes",
        cause = "SolveOnce MAKE YOUR OWN: `learn = m.first`, the LOWER (fallback) estimate, is what baseCost checks in both passes" },
    ["inv.luck"] = { atMost = 1, fixed = "2026-11-29",
        why = "'Bad' luck misses its promise and the counts balloon: the z search runs into its cap",
        evidence = "Leatherworking game, Bad: the list lasts in 0.7825 of runs (promised 0.90) at z = 9.28 - 674 crafts / 128.72g against Average's 405 / 78.73g",
        cause = "ListLuck: '100-125 Hillman's Belt' is a sure step (no variance, so z adds nothing to it) right after the make-first '80-100 Cured Medium Hide', "
            .. "which falls short of 100 in some runs; the Belt then needs up to 4 more Elixir of Wisdom than planned whatever z is, and z climbs to lo + 8" },
    ["inv.same.interp"] = { atMost = 6, fixed = "2026-11-29",
        why = "exact ties are settled by the order a table happens to be walked in: Lua 5.1 and LuaJIT disagree, and LuaJIT disagrees with itself from run to run",
        evidence = "Tailoring game none 1-300: lua5.1 '195-210 Dreamweave Gloves', LuaJIT 'Mageweave Bag'; Engineering game none: 'Green Tinted Goggles' / 'Explosive Sheep'; "
            .. "Leatherworking and Tailoring game 150-300 flip between LuaJIT runs. 2-4 of 40 routes",
        cause = "SolveOnce: `for _, g in pairs(groups)` (string keys) orders the candidates; the forward walk's `for ci, v in pairs(row)` takes the first of equals" },
    ["inv.same.order"] = { atMost = 3, fixed = "2026-11-29",
        why = "the route depends on the order the recipes are listed in the data",
        evidence = "recipes shuffled: Blacksmithing 31 of 299 points differ ('1-25 Rough Sharpening Stone' / 'Rough Weightstone', same cost); "
            .. "Cooking 25 points ('50-75 Longjaw Mud Snapper' / 'Rainbow Fin Albacore', 3.54g / 3.52g)",
        cause = "SolveOnce grouping: `c.score < g.best.score` keeps the first of equals; `makers[item]` is the first recipe listed" },
    ["inv.from150"] = { atMost = 6,
        why = "the plan from 150 is not the 150+ part of the plan from 1 (why: see `cause`)",
        evidence = "game: Cooking 6 of 150 points ('150-156 Gooey Spider Cake' / '150-175 Goblin Deviled Clams'), Tailoring 30; plain: Leatherworking 25, Cooking 6, Engineering 5",
        cause = "(1) the forward walk stays on the recipe it arrives with while that is within the switch penalty, also across a trainer visit; "
            .. "(2) what was made first before 150 changes which candidates the rest has (Tailoring: no make-your-own twin for a bolt already made)" },
    ["inv.from.carry"] = { atMost = 7,
        why = "the plan changes its mind once it has been followed: re-planned at 150 or 225 with what the route taught and made, the rest differs",
        evidence = "Cooking at 225: from 1 '225-300 Spotted Yellowtail', once there '225-264 Spider Sausage, 264-300 Nightfin Soup' (75 of 75 points); "
            .. "also Alchemy 2 and Cooking 6 at 150; Blacksmithing 4, Alchemy 3, Enchanting 1 at 225",
        cause = "SolveOnce: a recipe the route itself has taught or bought at an earlier step still carries UNLEARNED_MARKUP (and its `once` price) later in the same plan, "
            .. "and loses both the moment the character really knows it; plus the walk's hysteresis (see inv.from150)" },
    ["c153.held.list"] = { atMost = 1,
        why = "holding the cloth keeps the bolts step, but a 3-copper move still rewrites the route around it: the list wants six times the cloth just bought",
        evidence = "Tailoring 1-150: the list said 80 Linen Cloth (bolts x40); bought, and bolts 3c cheaper, it says 506 (bolts x253) - 426 more to buy",
        cause = "the remembered route does not hold a make-first step's ranks (Plan.Previous, unlocked), so those ranks are planned afresh; `keep[item]` then makes every bolt the new route uses" },
    ["c153.luck.cost"] = { atMost = 1, fixed = "2026-11-29",
        why = "'Bad' luck buys 73% more crafts than expected for Leatherworking (the z cap, see inv.luck)",
        evidence = "Leatherworking Bad: 674 crafts, 73% over the 389 expected (z 9.28)",
        cause = "see inv.luck" },
    ["c153.luck.recipes"] = { atMost = 4, fixed = "2026-11-29",
        why = "the luck setting moves step boundaries, not only counts",
        evidence = "Leatherworking: Good differs from Average on 12 of 299 points, Bad on 1; Engineering: Good 3, Bad 2 ('150-154 / 150-157 / 150-159 Gold Power Core')",
        cause = "SolveOnce counts crafts with the per-step luck z (LuckCrafts) before SolveMadeFirst; those counts are the Demand that sizes each make-first step and the skill it reaches" },
    ["c150.stable.few"] = { atMost = 4,
        why = "with the route remembered, prices moved by up to 15% still change 6% of skill points - 14% of Tailoring's (the changelog says 3% and 0.9%)",
        evidence = "4 trials a profession: 6.2% overall; Tailoring 14.5%, Engineering 12.7%, Leatherworking 8.4%, Cooking 7.3% (planned afresh: 12.0%)",
        cause = "make-first steps are outside the memory (their ranks are not remembered unlocked) and flip with PaysToMakeFirst; when one goes, its ranks and its users are planned afresh" },
    ["c150.stable.fixed"] = { atMost = 8,
        why = "remembering the route changes it: planned again at the same prices, 7 of 8 professions move a step boundary by a point or two",
        evidence = "First Aid 243, Blacksmithing 250, Leatherworking 289, Alchemy 10, Tailoring 35, Engineering 124, Enchanting 139 "
            .. "(Tailoring's bolts: 1-36 -> 1-35 -> 1-34 -> 1-29 -> 1-28 over four re-plans)",
        cause = "SolveOnce: STICKY raises the other recipes' cost at each remembered rank, which moves bestStep[] - and the switch penalty is 3 x bestStep at the rank of the switch, "
            .. "so the cheapest place to switch shifts by a rank" },
    ["c150.stable.hourly"] = { atMost = 3,
        why = "on the real hourly prices the remembered route still changes 7% of skill points an hour (Tailoring 17%)",
        evidence = "last 9 snapshots: 6.9% overall, Tailoring 17.1% (worst hour 124 of 299 points). All 23 snapshots: 7.1% overall, Tailoring 16.8%, Cooking 9.3%, Leatherworking 8.9%",
        cause = "see c150.stable.few" },
    ["s.cooldown.priced"] = { atMost = 2, fixed = "2026-11-29",
        why = "a known cooldown recipe still prices its product as made at will: 256 Mooncloth at the price of their Felcloth",
        evidence = "Tailoring, every recipe known, Felcloth 1c: '245-270 Mooncloth Leggings' takes Mooncloth x100 and '270-300 Mooncloth Vest' x156 at 2c 'craft' (auction 54g 99s 99c each)",
        cause = "NewPricer: `makers` takes any usable recipe, COOLDOWN ones included" },
    ["inv.same.process"] = { atMost = 6, sometimes = "under LuaJIT, in some runs (Lua 5.1 walks its tables the same way every run)", fixed = "2026-11-29",
        why = "under LuaJIT the same inputs give another route from one run to the next",
        evidence = "3 runs of `luajit tests/regress.lua --fingerprint` on 1.5.3: run 1 and run 2 differ in 2 of 40 routes (Leatherworking and Tailoring game 150-300)",
        cause = "see inv.same.interp: LuaJIT 2.1 seeds its string hash per process, and `pairs(groups)` (string keys) settles exact ties" },
    ["syn.switch.whole"] = { atMost = 1,
        why = "a recipe a fortieth of the price is entered for one point and left while it still gives a sure point",
        evidence = "A 20s, B 50c makeable at 105 and 106 only: '100-105 A x5; 105-106 B x1; 106-110 A x4' - 19s50c dearer than making B twice, with the same steps and crafts",
        cause = "SolveOnce: the switch penalty is 3 x bestStep at the rank of the switch, so leaving B at 106 (3 x 150) is 'cheaper' than leaving it at 107 (3 x 2100) - see syn.unpriced.last" },
    ["syn.first.reach"] = { atMost = 1, fixed = "2026-11-29",
        why = "a make-first step claims more skill than its crafts can give (inv.crafts, with two recipes)",
        evidence = "bolt 19s at auction, 20s of X to make, USER takes one: '100-116 BOLT x14 (made first); 116-130 USER x14' - 14 crafts cannot give 16 points",
        cause = "see inv.crafts" },
    ["syn.first.undone"] = { atMost = 1,
        why = "deciding against 'make them first' leaves a dearer, longer route than the one the planner started from",
        evidence = "BOLT orange to 120 (20c of X; 25c at auction), USER takes one, skill 100-130: Solver.SolveOnce plans '100-130 USER x16 (makes its own)' for 3s20c and 32 crafts; "
            .. "Solver.Solve returns '100-130 BOLT x34' for 6s80c and 34 crafts",
        cause = "SolveMadeFirst: the rest is planned with opts.madeFirst set (USER may not make its own bolt, and a made bolt still weighs a craft), so it prefers BOLT for skill; "
            .. "the need settles at 0, no step is made first - and what is returned is that rest, planned from the start with madeFirst still set, not `route`" },
    ["syn.unpriced.last"] = { atMost = 1,
        why = "a recipe that cannot be priced takes a rank from a priced, orange one",
        evidence = "'1-29 P1 x28; 29-40 U x11; 40-60 P3': rank 29 is made with U (unlisted material) where P1 is orange at 50c",
        cause = "SolveOnce: the switch penalty is 3 x bestStep[next rank]; entering U a rank early pays UNPRICED once to dodge 3 x UNPRICED" },
    ["syn.madecrafts.buy"] = { atMost = 1,
        why = "a part a copper cheaper to make than to buy is priced as made and charged a craft's time each: the recipe that uses it is priced out",
        evidence = "X: 10c made, 11c at auction. Route '100-110 B x10' for 3400c; A with bought X is 440c (and with X at 9c the route is A for 360c)",
        cause = "NewPricer picks 'craft' over 'ah' on gold alone; craftCost then adds the part's crafts to the weight (planWeight) - CRAFT_TIME is not in the pricer's comparison" },
    ["syn.markup.group"] = { atMost = 1, fixed = "2026-11-29",
        why = "between two interchangeable recipes the unlearned one wins by a copper: no margin for the trip to a trainer",
        evidence = "the character knows KNOWN (100c a craft); the route is '100-110 NEW x10' (99c a craft, still to learn)",
        cause = "SolveOnce grouping keeps the cheaper by `c.score` (weight without the markup) before UNLEARNED_MARKUP is ever applied" },
}

---------------------------------------------------------------------------------------------- arguments
local opt = { only = {} }
do
    local i = 1
    while arg and arg[i] do
        local a = arg[i]
        if a == "-v" or a == "--verbose" then opt.verbose = true
        elseif a == "--quick" then opt.quick = true
        elseif a == "--strict" then opt.strict = true
        elseif a == "--baseline" then opt.baseline = true
        elseif a == "--list" then opt.list = true
        elseif a == "--fingerprint" then opt.fingerprint = true
        elseif a == "--only" then i = i + 1 opt.only[#opt.only + 1] = arg[i]
        else
            io.stderr:write("unknown option " .. tostring(a) .. " (see the head of tests/regress.lua)\n")
            os.exit(2)
        end
        i = i + 1
    end
end

---------------------------------------------------------------------------------------------- start
local libChunk, libErr = loadfile(DIR .. "/regress_lib.lua")
if not libChunk then
    io.stderr:write("cannot load " .. DIR .. "/regress_lib.lua: " .. tostring(libErr) .. "\n")
    os.exit(2)
end
do
    local root = os.getenv("PI_ROOT") or "ProjectIncome"
    local fh = io.open(root .. "/Core/Solver.lua", "rb")
    if not fh then
        io.stderr:write(("no solver at %s/Core/Solver.lua - run from the repo root, or set PI_ROOT\n"):format(root))
        os.exit(2)
    end
    fh:close()
end
local L = libChunk(DIR)
local H = L.H

local T = { L = L, H = H, DIR = DIR, opt = opt, KNOWN = KNOWN }
T.interpreter = (type(jit) == "table" and jit.version) or _VERSION
-- Is the solver under test the shipped 1.5.3? By its text, line endings aside (the shipped file has CRLF,
-- a checkout may not).
do
    local fh = assert(io.open(H.ROOT .. "/Core/Solver.lua", "rb"))
    local src = fh:read("*a"):gsub("\r", "")
    fh:close()
    T.shipped = opt.baseline or (#src == SHIPPED_SOLVER.bytes and L.hash(src) == SHIPPED_SOLVER.hash)
    -- What the solver under test says a craft's time is worth, in copper (its CRAFT_TIME: 100 in 1.5.3).
    -- Read, never assumed: the tests whose arithmetic rests on it state their prices in it (regress_synth.lua).
    T.CRAFT_TIME = tonumber(src:match("\nlocal CRAFT_TIME = (%d+)"))
    if not T.CRAFT_TIME then
        io.stderr:write("no `local CRAFT_TIME = <number>` in " .. H.ROOT .. "/Core/Solver.lua: the suite reads what a craft is worth from there\n")
        os.exit(2)
    end
    T.solverName = opt.baseline and "judged as the shipped 1.5.3 (--baseline)"
        or (T.shipped and "the shipped 1.5.3" or "not the shipped 1.5.3: its fixed findings must stay fixed")
end
T.market = assert(H.loadPrices(DIR .. "/prices/latest.lua"), "no tests/prices/latest.lua")
T.minPrices = assert(H.loadPrices(DIR .. "/prices/latest_min.lua"), "no tests/prices/latest_min.lua")
function T.hourly()
    T._hourly = T._hourly or assert(H.loadPrices(DIR .. "/prices/hourly.lua"), "no tests/prices/hourly.lua")
    return T._hourly
end

--- The solver in one of the two environments ("game": every data file, as in the client; "plain": what
--- tests/run_routes.lua loads), with a luck setting. One instance of each is shared by all tests.
local instances = {}
function T.SW(kind, luck)
    luck = luck or "average"
    local key = kind .. ":" .. luck
    if not instances[key] then instances[key] = L.newSW(kind == "game", { luck = luck }) end
    return instances[key]
end

function T.profName(prof)
    local d = T.SW("game").Data.professions[prof]
    return d and d[1] or tostring(prof)
end

T.solves, T.solveTime, T.slowest, T.slowestLabel = 0, 0, 0, "-"
-- A solve that never comes back must fail its test and name the route, not hang the suite: a count hook
-- stops one after SOLVE_LIMIT seconds of processor time (a full route takes 1 to 3), and after HUNG_LIMIT
-- of those no further route is planned. Lua 5.1 only in effect: LuaJIT's compiled code calls no hooks.
local SOLVE_LIMIT, HUNG_LIMIT, hung = 30, 3, 0
--- Solver.Solve, timed and counted. An error in the solver is raised with the label of the route.
function T.solve(SW, prof, opts, label)
    if hung >= HUNG_LIMIT then
        error(("not planned (%s): the solver already ran out of time on %d routes"):format(label or "?", hung), 0)
    end
    local t0 = os.clock()
    debug.sethook(function()
        if os.clock() - t0 > SOLVE_LIMIT then
            debug.sethook()
            hung = hung + 1
            error(("no route after %d s"):format(SOLVE_LIMIT), 0)
        end
    end, "", 1000000)
    local ok, route = pcall(SW.Solver.Solve, prof, opts)
    debug.sethook()
    local took = os.clock() - t0
    T.solves, T.solveTime = T.solves + 1, T.solveTime + took
    if took > T.slowest then T.slowest, T.slowestLabel = took, label or "?" end
    if not ok then error(("Solver.Solve threw for %s: %s"):format(label or "?", tostring(route)), 0) end
    return route
end

-- The routes the invariants are checked on: every profession in each of these situations.
-- name -> function(prof) -> SW, opts
local market, minPrices = T.market, T.minPrices
T.SCEN = {
    ["plain 1-300"] = function(prof) return T.SW("plain"), L.plainOpts(market, 1, 300) end,
    ["game 1-300"] = function(prof) local SW = T.SW("game") return SW, L.gameOpts(SW, prof, market, 1, 300) end,
    ["game 150-300"] = function(prof) local SW = T.SW("game") return SW, L.gameOpts(SW, prof, market, 150, 300) end,
    ["game 87-300"] = function(prof) local SW = T.SW("game") return SW, L.gameOpts(SW, prof, market, 87, 300) end,
    ["game 1-225"] = function(prof) local SW = T.SW("game") return SW, L.gameOpts(SW, prof, market, 1, 225) end,
    ["game 1-275"] = function(prof) local SW = T.SW("game") return SW, L.gameOpts(SW, prof, market, 1, 275) end,
    ["game min 1-300"] = function(prof) local SW = T.SW("game") return SW, L.gameOpts(SW, prof, minPrices, 1, 300) end,
    ["game none 1-300"] = function(prof) local SW = T.SW("game") return SW, L.gameOpts(SW, prof, nil, 1, 300) end,
    ["plain none 1-300"] = function(prof) return T.SW("plain"), L.plainOpts(nil, 1, 300) end,
    ["game horde 1-300"] = function(prof)
        local SW = T.SW("game") return SW, L.gameOpts(SW, prof, market, 1, 300, { faction = "Horde" })
    end,
    ["game bad 1-300"] = function(prof) local SW = T.SW("game", "bad") return SW, L.gameOpts(SW, prof, market, 1, 300) end,
    ["game good 1-300"] = function(prof) local SW = T.SW("game", "good") return SW, L.gameOpts(SW, prof, market, 1, 300) end,
    -- a character who knows every recipe, planning from below their own skill ("Start at skill", an alt)
    ["game known@300 1-300"] = function(prof)
        local SW = T.SW("game")
        return SW, L.gameOpts(SW, prof, market, 1, 300, { known = L.knownAll(SW, prof), realRank = 300 })
    end,
    ["game known@231 1-300"] = function(prof)
        local SW = T.SW("game")
        return SW, L.gameOpts(SW, prof, market, 1, 300, { known = L.knownAll(SW, prof), realRank = 231 })
    end,
    ["game known@231 120-300"] = function(prof)
        local SW = T.SW("game")
        return SW, L.gameOpts(SW, prof, market, 120, 300, { known = L.knownAll(SW, prof), realRank = 231 })
    end,
    ["plain known@231 1-300"] = function(prof)
        return T.SW("plain"), L.plainOpts(market, 1, 300, { known = L.knownAll(T.SW("plain"), prof), realRank = 231 })
    end,
}
T.MATRIX = {
    "plain 1-300", "game 1-300", "game 150-300", "game 87-300", "game 1-225", "game 1-275", "game min 1-300",
    "game none 1-300", "plain none 1-300", "game horde 1-300", "game bad 1-300", "game good 1-300",
    "game known@300 1-300", "game known@231 1-300", "game known@231 120-300", "plain known@231 1-300",
}
-- the routes compared between interpreters (and printed by --fingerprint)
T.FINGERPRINT = { "plain 1-300", "game 1-300", "game 150-300", "game min 1-300", "game none 1-300" }

local entries = {}
--- One route of the matrix: { SW, prof, opts, route, label } (or { err } when the solver threw), planned once.
function T.entry(prof, name)
    local key = prof .. ":" .. name
    local e = entries[key]
    if not e then
        local SW, opts = assert(T.SCEN[name], "no scenario " .. tostring(name))(prof)
        e = { SW = SW, prof = prof, opts = opts, name = name, label = T.profName(prof) .. " " .. name }
        local ok, route = pcall(T.solve, SW, prof, opts, e.label)
        if ok then e.route = route else e.err = tostring(route) end
        entries[key] = e
    end
    return e
end

--- The route itself; raises when the solver threw for it.
function T.route(prof, name)
    local e = T.entry(prof, name)
    if e.err then error(e.err, 0) end
    return e.route, e
end

--- Every entry of the matrix that has a route, and the ones the solver threw for.
function T.matrix()
    local list, failed = {}, {}
    for _, name in ipairs(T.MATRIX) do
        for _, prof in ipairs(L.PROFS) do
            local e = T.entry(prof, name)
            if e.route then list[#list + 1] = e else failed[#failed + 1] = e end
        end
    end
    return list, failed
end

--- A collector of violations: bag:add(fmt, ...) and return bag:result("what passed").
function T.bag(show)
    local b = { n = 0, list = {}, show = show or 4 }
    function b:add(fmt, ...)
        self.n = self.n + 1
        if #self.list < self.show then self.list[#self.list + 1] = select("#", ...) > 0 and fmt:format(...) or fmt end
    end
    function b:result(passed)
        if self.n == 0 then return true, passed end
        local more = self.n > #self.list and (" | ... %d more"):format(self.n - #self.list) or ""
        return false, ("%d violation%s: %s%s"):format(self.n, self.n == 1 and "" or "s", table.concat(self.list, " | "), more), self.n
    end
    return b
end

--- An invariant of tests/regress_lib.lua (L.I[name]) over the whole matrix.
function T.overMatrix(check)
    local bag = T.bag()
    local list = T.matrix()
    for _, e in ipairs(list) do
        local ok, v = pcall(check, e)
        if not ok then
            bag:add("%s: the check itself threw: %s", e.label, tostring(v))
        else
            for _, s in ipairs(v) do bag:add("%s: %s", e.label, s) end
        end
    end
    return bag, #list
end

local tests, byId = {}, {}
--- T.test(id, title, source, fn [, { slow = true }]). `source` says where the claim is written.
--- fn(T) returns ok, evidence [, how many violations]; ok == nil means "not exercised" (SKIP, with why).
function T.test(id, title, source, fn, flags)
    assert(not byId[id], "two tests with id " .. id)
    local t = { id = id, title = title, source = source, fn = fn, slow = flags and flags.slow }
    tests[#tests + 1] = t
    byId[id] = t
end

local groupErrors = {}
for _, group in ipairs({ "regress_invariants", "regress_claims", "regress_synth" }) do
    local chunk, err = loadfile(DIR .. "/" .. group .. ".lua")
    if not chunk then
        groupErrors[#groupErrors + 1] = ("%s.lua did not load: %s"):format(group, tostring(err))
    else
        local ok, register = pcall(chunk, DIR)
        if ok and type(register) == "function" then ok, register = pcall(register, T) end
        if not ok then groupErrors[#groupErrors + 1] = ("%s.lua: %s"):format(group, tostring(register)) end
    end
end

---------------------------------------------------------------------------------------------- modes
if opt.fingerprint then
    for _, name in ipairs(T.FINGERPRINT) do
        for _, prof in ipairs(L.PROFS) do
            local e = T.entry(prof, name)
            print(("%s\t%s\t%s"):format(e.label, e.route and L.hash(L.fullSig(e.route)) or "ERROR",
                e.route and L.shape(e.route) or tostring(e.err)))
        end
    end
    os.exit(0)
end

if opt.list then
    for _, t in ipairs(tests) do
        print(("%-22s %s%s  [%s]"):format(t.id, t.title, t.slow and " (slow)" or "", t.source))
    end
    os.exit(0)
end

local function wanted(t)
    if opt.quick and t.slow then return false end
    if #opt.only == 0 then return true end
    for _, text in ipairs(opt.only) do
        if t.id:find(text, 1, true) then return true end
    end
    return false
end

---------------------------------------------------------------------------------------------- run
local started = os.clock()
print(("Project Income route solver - regression suite. Solver: %s - %s  (%s)"):format(H.ROOT, T.solverName, T.interpreter))

local count = { PASS = 0, FAIL = 0, KNOWN = 0, SKIP = 0 }
local failed, stillKnown, nowPassing, regressed, unexpected = {}, {}, {}, {}, {}
for _, msg in ipairs(groupErrors) do
    count.FAIL = count.FAIL + 1
    failed[#failed + 1] = "(suite)"
    print(("FAIL  %-22s %s"):format("(suite)", msg))
end

local function firstLines(text, n)
    local out = {}
    for line in tostring(text):gmatch("[^\n]+") do
        out[#out + 1] = line:gsub("^%s+", "")
        if #out >= n then break end
    end
    return table.concat(out, " / ")
end

for _, t in ipairs(tests) do
    if wanted(t) then
        local results = { xpcall(function() return t.fn(T) end, debug.traceback) }
        local status, evidence, n, threw
        if not results[1] then
            status, evidence, threw = "FAIL", "the test threw: " .. firstLines(results[2], 3), true
        elseif results[2] == nil then
            status, evidence = "SKIP", results[3] or "not exercised"
        elseif results[2] then
            status, evidence = "PASS", results[3]
        else
            status, evidence, n = "FAIL", results[3] or "(no evidence given)", results[4] or 1
        end
        local known, note = KNOWN[t.id], ""
        if known and status == "FAIL" then
            if threw then
                note = "  [a known failure of 1.5.3 must fail by its check, not by an error]"
            elseif known.fixed and not T.shipped then
                note = ("  [REGRESSION: a failure of 1.5.3 that was fixed (%s) fails again]"):format(known.fixed)
                regressed[#regressed + 1] = t.id
            elseif known.atMost and n > known.atMost then
                note = ("  [WORSE than the known failure of 1.5.3, which shows at most %d]"):format(known.atMost)
            else
                status = "KNOWN"
            end
        elseif known and status == "PASS" then
            if T.shipped then
                if known.sometimes then
                    note = ("  (1.5.3 fails this %s)"):format(known.sometimes)
                else
                    note = "  (expected to FAIL on 1.5.3: see its KNOWN entry - has the test lost its teeth?)"
                    unexpected[#unexpected + 1] = t.id
                end
            elseif known.fixed then
                note = "  (a known failure of 1.5.3, fixed here)"
            else
                note = "  (a known failure of 1.5.3 that passes here: mark its KNOWN entry `fixed` so it stays fixed)"
                nowPassing[#nowPassing + 1] = t.id
            end
        end
        count[status] = count[status] + 1
        if status == "FAIL" then failed[#failed + 1] = t.id end
        if status == "KNOWN" then stillKnown[#stillKnown + 1] = t.id end
        local line = ("%-5s %-22s %s  [%s]"):format(status, t.id, t.title, t.source)
        if evidence and (status ~= "PASS" or opt.verbose) then line = line .. "  ::  " .. tostring(evidence):gsub("\n", " / ") end
        print(line .. note)
        io.stdout:flush()
    end
end

---------------------------------------------------------------------------------------------- summary
local ran = count.PASS + count.FAIL + count.KNOWN + count.SKIP
print(("\n%d tests: %d passed, %d FAILED, %d known failures of 1.5.3, %d skipped   (%d routes planned in %.1fs, the slowest %.2fs: %s; %.1fs in all)")
    :format(ran, count.PASS, count.FAIL, count.KNOWN, count.SKIP, T.solves, T.solveTime, T.slowest, T.slowestLabel, os.clock() - started))
if #failed > 0 then print("FAILED: " .. table.concat(failed, ", ")) end
if #regressed > 0 then print("REGRESSIONS (fixed after 1.5.3, failing again): " .. table.concat(regressed, ", ")) end
if #unexpected > 0 then print("Known failures of 1.5.3 that PASSED on 1.5.3 (check these tests): " .. table.concat(unexpected, ", ")) end
if #stillKnown > 0 then
    print("Known failures of 1.5.3 still failing (findings, see KNOWN in tests/regress.lua):")
    for _, id in ipairs(stillKnown) do print(("    %-22s %s"):format(id, KNOWN[id].why or "")) end
end
if #nowPassing > 0 then print("Known failures of 1.5.3 that pass here (mark them `fixed` in KNOWN): " .. table.concat(nowPassing, ", ")) end
local bad = count.FAIL > 0 or (opt.strict and count.KNOWN > 0)
os.exit(bad and 1 or 0)
