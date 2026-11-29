-- The gold against crafts frontier of the route solver.
-- Plans every crafting profession (fresh character, 1 to 300) at a sweep of the solver's CRAFT_TIME - what
-- one craft's time is worth in copper - plays each route with tests/sim.lua, and marks every setting that
-- another setting of the same solver beats on both gold and crafts. An exact optimiser of gold + CRAFT_TIME
-- x crafts can produce no such point (more CRAFT_TIME can only take crafts off and put gold on), so every
-- one of them measures a defect: in the search, or in what the plan counts.
--
--   lua5.1 tests/frontier.lua [root=<addon folder>] [runs=500] [seed=1] [prices=tests/prices/latest.lua]
--                             [out=tests/out/frontier] [ct=0,25,50,100,...] [prof=<name>] [from=1] [to=300]
--                             [audit=1] [behind=next|grind] [base=<an earlier frontier.csv>]
--   root   the addon to measure: root=, else PI_ROOT, else the working tree's ProjectIncome.
--          the shipped 1.5.3:  PI_ROOT=.lab/extract/addon/ProjectIncome lua5.1 tests/frontier.lua
--          the working tree:   lua5.1 tests/frontier.lua out=tests/out/frontier_tree base=tests/out/frontier.csv
--   out    writes <out>.csv (one row a profession and setting) and <out>.md (the readable report)
--   ct     the settings to try; the solver's own value is always among them
--   audit  keeps the simulator's second set of books for every run (slower; fails loudly if they differ)
--   base   an earlier .csv to set this one against, profession by profession (the solver before a repair)
--   (run from the repo root. The two files hold no times or dates: the same solver, prices, runs and seed
--   write the same bytes again. LuaJIT runs it too, five times faster in the playing, but lua5.1 - the game's
--   Lua - is the reference: where the solver breaks a tie by table order the two plan different routes. On
--   1.5.3 that is Tailoring and Engineering at CRAFT_TIME 0; from 25 up the two agree to the last digit.)
--
-- WHAT IS COMPARED. Three pairs of numbers, each marked on its own:
--   played   the simulated mean of every craft made (the steps' own, the intermediates made for them and the
--            tools: sim.lua's "casts") against the simulated mean net gold (materials less vendor sales).
--            The truth of following the route as written, to within the standard errors shown.
--   planned  the route's own totals: its crafts with the intermediates its steps make on the way, against
--            route.cost. What the route says of itself, luck padding and all.
--   average  the planner's own expectation before the luck padding: the sum of step.attempts (with those
--            intermediates), against each step's cost a craft times its attempts. The plan's own currency.
-- Crafts are counted WITH intermediates on purpose: route.crafts leaves out a bolt made on the way but counts
-- the same bolt made first, so it calls two ways of doing the same work different amounts of work.
-- A point is DOMINATED when another setting's route is cheaper AND takes fewer crafts. Played numbers carry
-- sampling noise, so there a point is DOMINATED only when both margins are over two standard errors of the
-- difference; a smaller margin is marked "within noise". Planned and average numbers are exact.
local Sim = dofile("tests/sim.lua")

local sqrt, abs = math.sqrt, math.abs

local SWEEP = { 0, 25, 50, 100, 200, 300, 500, 1000, 2000, 5000, 100000 }
local SIGMAS = 2          -- margins under this many standard errors are "within noise"

local function gold(c) return ("%.2f"):format(c / 10000) end
local function num(v) return ("%.14g"):format(v) end
-- a change, with its sign: "+12", "-3", and "+0" rather than "-0"
local function signed(v, fmt)
    local text = (fmt or "%+.0f"):format(v)
    if not text:find("[1-9]") then text = text:gsub("^%-", "+") end
    return text
end

-- Adler-32 of a file: which solver a result belongs to, without trusting its path
local function fingerprint(path)
    local fh = io.open(path, "rb")
    if not fh then return "missing", 0 end
    local src = fh:read("*a")
    fh:close()
    local a, b = 1, 0
    for i = 1, #src do
        a = (a + src:byte(i)) % 65521
        b = (b + a) % 65521
    end
    return ("%04x%04x"):format(b, a), #src
end

-- two settings that plan the same steps and counts are one route
local function signature(route)
    local t = {}
    for i, s in ipairs(route.steps) do
        t[i] = ("%d-%d:%d%s%s*%d"):format(s.from or 0, s.to or 0, s.spell or 0, s.make and "m" or "",
            s.madeFor and "f" or "", s.crafts or 0)
    end
    return table.concat(t, "|")
end

--- Marks every point another point beats. `g`, `c`: the fields holding gold and crafts; `gse`, `cse`: their
--- standard errors (nil: exact numbers). Sets p[flag] and p[flag .. "By"] (the point that beats it):
---   DOMINATED  cheaper and fewer crafts - with standard errors, both by more than SIGMAS of them
---   noise      cheaper and fewer crafts, but a margin is inside the noise
---   weak       the same on one count and better on the other (exact numbers only)
--- Of several that beat it, the one named is the surest, then the lowest gold + timeWorth x crafts.
local RANK = { DOMINATED = 3, noise = 2, weak = 1 }
local function mark(points, g, c, gse, cse, flag, timeWorth)
    for _, p in ipairs(points) do
        p[flag], p[flag .. "By"] = nil, nil
        local bestClass, bestScore, bestQ
        for _, q in ipairs(points) do
            if q ~= p and q.sig ~= p.sig and q.reaches == p.reaches and p[g] and q[g] and p[c] and q[c] then
                local dg, dc = p[g] - q[g], p[c] - q[c]
                local class
                if dg > 1e-9 and dc > 1e-9 then
                    local sg = gse and sqrt(p[gse] ^ 2 + q[gse] ^ 2) or 0
                    local sc = cse and sqrt(p[cse] ^ 2 + q[cse] ^ 2) or 0
                    class = (dg > SIGMAS * sg and dc > SIGMAS * sc) and "DOMINATED" or "noise"
                elseif not gse and dg >= -1e-9 and dc >= -1e-9 and (dg > 1e-9 or dc > 1e-9) then
                    class = "weak"
                end
                if class then
                    local score = q[g] + timeWorth * q[c]
                    if not bestClass or RANK[class] > RANK[bestClass]
                       or (RANK[class] == RANK[bestClass] and score < bestScore) then
                        bestClass, bestScore, bestQ = class, score, q
                    end
                end
            end
        end
        if bestClass then p[flag], p[flag .. "By"] = bestClass, bestQ end
    end
end

--- The played frontier of `points`: those nothing beats on both counts (noise or not), one per route, from
--- the cheapest to the fewest crafts. Sets p.onFrontier, and p.rate on each but the first: the copper one
--- craft saved costs against the frontier point before it.
local function frontierOf(points)
    local out, seen = {}, {}
    for _, p in ipairs(points) do
        if not p.simDom and not seen[p.sig] then
            seen[p.sig] = true
            out[#out + 1] = p
        end
    end
    table.sort(out, function(a, b)
        if a.simCasts ~= b.simCasts then return a.simCasts > b.simCasts end
        return a.ct < b.ct
    end)
    for i, p in ipairs(out) do
        p.onFrontier = true
        local prev = out[i - 1]
        if prev and prev.simCasts - p.simCasts > 1e-9 then
            p.rate = (p.simNet - prev.simNet) / (prev.simCasts - p.simCasts)
        end
    end
    return out
end

local function parseArgs(argv)
    local cfg = { runs = 500, seed = 1, prices = "tests/prices/latest.lua", out = "tests/out/frontier", from = 1, to = 300 }
    for _, a in ipairs(argv) do
        local k, v = a:match("^(%w+)=(.*)$")
        assert(k, "arguments are key=value (see the top of tests/frontier.lua): " .. a)
        cfg[k] = tonumber(v) or v
    end
    local sweep = SWEEP
    if cfg.ct then
        sweep = {}
        for v in tostring(cfg.ct):gmatch("[^,]+") do sweep[#sweep + 1] = assert(tonumber(v), "ct= takes numbers: " .. v) end
    end
    return cfg, sweep
end

-- an earlier frontier.csv, as a list of rows with the columns by name
local function readCsv(path)
    local fh = io.open(path, "r")
    if not fh then return nil end
    local head, rows = nil, {}
    for line in fh:lines() do
        line = line:gsub("\r$", "")
        local cells = {}
        for cell in (line .. ","):gmatch("([^,]*),") do cells[#cells + 1] = cell end
        if not head then
            head = cells
        elseif #cells > 1 then
            local row = {}
            for i, name in ipairs(head) do row[name] = tonumber(cells[i]) or cells[i] end
            rows[#rows + 1] = row
        end
    end
    fh:close()
    return rows
end

local function main(argv)
    local cfg, sweep = parseArgs(argv)
    local H = Sim.harness(cfg.root and tostring(cfg.root))
    local shippedCT = Sim.craftTime(H)
    local hasShipped = false
    for _, ct in ipairs(sweep) do if ct == shippedCT then hasShipped = true end end
    if not hasShipped then
        sweep[#sweep + 1] = shippedCT
        table.sort(sweep)
    end
    local prices = H.loadPrices(cfg.prices)
    assert(prices, "cannot load prices from " .. tostring(cfg.prices))
    local solverSum, solverSize = fingerprint(H.ROOT .. "/Core/Solver.lua")
    local recipesSum = fingerprint(H.ROOT .. "/Data/Recipes.lua")
    local itemsSum = fingerprint(H.ROOT .. "/Data/Items.lua")
    local pricesSum = fingerprint(cfg.prices)

    io.write(("frontier: %s (Core/Solver.lua %s, %d bytes), CRAFT_TIME as shipped %s, %s, skill %d-%d, %d runs, seed %s\n")
        :format(H.ROOT, solverSum, solverSize, num(shippedCT), cfg.prices, cfg.from, cfg.to, cfg.runs, tostring(cfg.seed)))
    io.write("  each cell: played crafts / played net gold\n")

    ---------------------------------------------------------------------------------------- the sweep
    local profs, byProf = {}, {}        -- byProf[id] = { name, points = { ... in sweep order } }
    local solveTime, simTime = 0, 0
    for _, ct in ipairs(sweep) do
        local _, patches = Sim.craftTime(H, ct)
        local SW = H.newSW(nil, patches)
        if #profs == 0 then
            for id in pairs(SW.Data.professions) do
                local name = SW.Data.professions[id][1]
                if not cfg.prof or name:lower():find(tostring(cfg.prof):lower(), 1, true) == 1 then
                    profs[#profs + 1] = id
                    byProf[id] = { id = id, name = name, points = {}, sigs = {}, nsigs = 0 }
                end
            end
            table.sort(profs)
            assert(#profs > 0, "no profession matches prof=" .. tostring(cfg.prof))
        end
        local line = {}
        for _, id in ipairs(profs) do
            local P = byProf[id]
            local opts = H.opts(prices, cfg.from, cfg.to)
            local t0 = os.clock()
            local ok, route = pcall(SW.Solver.Solve, id, opts)
            local t1 = os.clock()
            solveTime = solveTime + (t1 - t0)
            local p = { prof = id, name = P.name, ct = ct, shipped = ct == shippedCT }
            if not ok then
                p.error = "solve: " .. tostring(route)
            elseif not (route and route.steps and #route.steps > 0) then
                p.error = "no route"
            else
                local good, res = pcall(Sim.simulate, SW, id, route, opts,
                    { runs = cfg.runs, seed = cfg.seed, audit = cfg.audit == 1, behind = cfg.behind })
                simTime = simTime + (os.clock() - t1)
                if not good then
                    p.error = "sim: " .. tostring(res)
                else
                    local plan = res.plan
                    p.sig = signature(route)
                    if not P.sigs[p.sig] then
                        P.nsigs = P.nsigs + 1
                        P.sigs[p.sig] = P.nsigs
                    end
                    p.route = P.sigs[p.sig]
                    p.steps = #route.steps
                    p.reaches = route.steps[#route.steps].to
                    p.z, p.listOdds = plan.luckZ or 0, plan.listOdds or 0
                    p.planCrafts = plan.crafts
                    p.planCasts = plan.casts + res.prereqCasts
                    p.planGold, p.planGoldKnown = plan.cost or 0, plan.costKnown
                    p.planStepGold, p.planPrereqGold, p.planList = plan.stepCost, plan.prereqCost, plan.list
                    p.avgCrafts, p.avgCasts = plan.expected, plan.expectedCasts + res.prereqCasts
                    p.avgGold = plan.expectedCostKnown and plan.expectedCost or nil
                    p.runs = res.runs
                    p.simCrafts, p.simCraftsSE = res.crafts.mean, res.crafts.se
                    p.simCasts, p.simCastsSE = res.casts.mean, res.casts.se
                    p.simCastsP10, p.simCastsP90 = res.casts.q(0.1), res.casts.q(0.9)
                    p.simGross, p.simGrossSE = res.gross.mean, res.gross.se
                    p.simNet, p.simNetSE = res.net.mean, res.net.se
                    p.simNetP10, p.simNetP90 = res.net.q(0.1), res.net.q(0.9)
                    p.simIncome, p.simProfit = res.income.mean, res.profit.mean
                    p.short = res.short.rate
                    p.unfinished = res.unfinished
                end
            end
            P.points[#P.points + 1] = p
            line[#line + 1] = p.error and "ERROR" or ("%.0f/%s"):format(p.simCasts, gold(p.simNet))
        end
        io.write(("  CRAFT_TIME %-7s %s\n"):format(num(ct), table.concat(line, "  ")))
        io.flush()
    end

    ------------------------------------------------------------------------------------ what beats what
    local timeWorth = shippedCT
    local function score(p) return p.simNet + timeWorth * p.simCasts end
    local SUMS = { "planCrafts", "planCasts", "planGold", "planList", "avgCrafts", "avgCasts", "simCrafts", "simCasts",
                   "simGross", "simNet" }
    local totals = {}                  -- per setting, over the professions
    for i, ct in ipairs(sweep) do
        local t = { ct = ct, shipped = ct == shippedCT, sig = "", reaches = 0, avgGold = 0, castsVar = 0, netVar = 0, errors = 0 }
        for _, k in ipairs(SUMS) do t[k] = 0 end
        totals[i] = t
    end
    local function markAll(points)
        mark(points, "simNet", "simCasts", "simNetSE", "simCastsSE", "simDom", timeWorth)
        mark(points, "planGold", "planCasts", nil, nil, "planDom", timeWorth)
        mark(points, "avgGold", "avgCasts", nil, nil, "avgDom", timeWorth)
        return frontierOf(points)
    end
    for _, id in ipairs(profs) do
        local P = byProf[id]
        P.good = {}
        for i, p in ipairs(P.points) do
            local t = totals[i]
            if p.error then
                t.errors = t.errors + 1
            else
                P.good[#P.good + 1] = p
                t.sig = t.sig .. p.route .. "."
                t.reaches = t.reaches + p.reaches
                for _, k in ipairs(SUMS) do t[k] = t[k] + p[k] end
                t.avgGold = t.avgGold and p.avgGold and t.avgGold + p.avgGold or nil
                t.castsVar, t.netVar = t.castsVar + p.simCastsSE ^ 2, t.netVar + p.simNetSE ^ 2
            end
        end
        P.frontier = markAll(P.good)
    end
    local goodTotals = {}
    for _, t in ipairs(totals) do
        t.simCastsSE, t.simNetSE = sqrt(t.castsVar), sqrt(t.netVar)
        if t.errors == 0 then goodTotals[#goodTotals + 1] = t end
    end
    markAll(goodTotals)

    -- per profession: the shipped point, what beats it, the ends
    local count = { points = 0, DOMINATED = 0, noise = 0, plan = 0, avg = 0 }
    local summary = {}
    for _, id in ipairs(profs) do
        local P = byProf[id]
        local S = { P = P, domSim = {}, domPlan = {}, domAvg = {}, cheapest = P.frontier[1], fewest = P.frontier[#P.frontier] }
        for _, p in ipairs(P.good) do
            count.points = count.points + 1
            if p.shipped then S.shipped = p end
            if p.simDom == "DOMINATED" then S.domSim[#S.domSim + 1] = p count.DOMINATED = count.DOMINATED + 1 end
            if p.simDom == "noise" then count.noise = count.noise + 1 end
            if p.planDom == "DOMINATED" then S.domPlan[#S.domPlan + 1] = p count.plan = count.plan + 1 end
            if p.avgDom == "DOMINATED" then S.domAvg[#S.domAvg + 1] = p count.avg = count.avg + 1 end
            if not S.best or score(p) < score(S.best) then S.best = p end
        end
        summary[#summary + 1] = S
    end

    -------------------------------------------------------------------------------------------- the csv
    local dir = cfg.out:match("^(.*)/[^/]*$")
    if dir and dir ~= "" then os.execute('mkdir -p "' .. dir .. '"') end
    local COLS = {
        "profession", "prof_id", "craft_time", "shipped", "solver", "route", "steps", "reaches", "luck_z", "plan_list_odds",
        "plan_crafts", "plan_casts", "plan_gold", "plan_step_gold", "plan_prereq_gold", "plan_list_gold",
        "avg_crafts", "avg_casts", "avg_gold",
        "sim_runs", "sim_crafts", "sim_crafts_se", "sim_casts", "sim_casts_se", "sim_casts_p10", "sim_casts_p90",
        "sim_gross_gold", "sim_gross_se", "sim_net_gold", "sim_net_se", "sim_net_p10", "sim_net_p90", "sim_vendor_gold", "sim_profit_gold",
        "list_short", "unfinished_runs", "on_frontier", "copper_per_craft_saved",
        "played_dominated", "played_dominated_by", "planned_dominated", "planned_dominated_by",
        "average_dominated", "average_dominated_by", "error",
    }
    local function g4(c) return c and ("%.4f"):format(c / 10000) or "" end
    local function f2(v) return v and ("%.2f"):format(v) or "" end
    local function f3(v) return v and ("%.3f"):format(v) or "" end
    local function by(p, flag) return p[flag .. "By"] and num(p[flag .. "By"].ct) or "" end
    local csv = { table.concat(COLS, ",") }
    for _, id in ipairs(profs) do
        for _, p in ipairs(byProf[id].points) do
            local cells
            if p.error then
                cells = {}
                for i = 1, #COLS do cells[i] = "" end
                cells[1], cells[2], cells[3], cells[4], cells[5] = p.name, p.prof, num(p.ct), p.shipped and 1 or 0, solverSum
                cells[#COLS] = (p.error:gsub("[,\r\n]", " "))
            else
                cells = {
                    p.name, p.prof, num(p.ct), p.shipped and 1 or 0, solverSum, p.route, p.steps, p.reaches, f3(p.z), ("%.4f"):format(p.listOdds),
                    p.planCrafts, ("%.0f"):format(p.planCasts), g4(p.planGold), g4(p.planStepGold), g4(p.planPrereqGold), g4(p.planList),
                    f2(p.avgCrafts), f2(p.avgCasts), g4(p.avgGold),
                    p.runs, f2(p.simCrafts), f3(p.simCraftsSE), f2(p.simCasts), f3(p.simCastsSE), f2(p.simCastsP10), f2(p.simCastsP90),
                    g4(p.simGross), g4(p.simGrossSE), g4(p.simNet), g4(p.simNetSE), g4(p.simNetP10), g4(p.simNetP90), g4(p.simIncome), g4(p.simProfit),
                    f3(p.short), p.unfinished, p.onFrontier and 1 or 0, p.rate and ("%.1f"):format(p.rate) or "",
                    p.simDom or "", by(p, "simDom"), p.planDom or "", by(p, "planDom"), p.avgDom or "", by(p, "avgDom"), "",
                }
            end
            assert(#cells == #COLS, "csv row and header differ")
            csv[#csv + 1] = table.concat(cells, ",")
        end
    end
    local fh = assert(io.open(cfg.out .. ".csv", "w"))
    fh:write(table.concat(csv, "\n"), "\n")
    fh:close()

    --------------------------------------------------------------------------------------- the report
    local md = {}
    local function w(fmt, ...) md[#md + 1] = select("#", ...) > 0 and fmt:format(...) or fmt end
    local function ctName(p) return num(p.ct) .. (p.shipped and "*" or "") end
    local function point(p) return p and ("%s: %.0f / %sg"):format(ctName(p), p.simCasts, gold(p.simNet)) or "-" end
    local function playedCell(p)
        local q = p.simDomBy
        if not q then return "" end
        if p.simDom == "DOMINATED" then return "**DOMINATED** by " .. num(q.ct) end
        return "by " .. num(q.ct) .. " (within noise)"
    end
    local function exactCell(p, flag)
        local q = p[flag .. "By"]
        if not q then return "" end
        return num(q.ct) .. (p[flag] == "weak" and " (tie on one)" or "")
    end
    local function rateCell(p) return p.rate and ("%.2fs"):format(p.rate / 100) or (p.onFrontier and "start" or "") end
    local function names(list)
        local t = {}
        for _, p in ipairs(list) do t[#t + 1] = ctName(p) end
        return #t > 0 and table.concat(t, ", ") or "none"
    end
    local function delta(p, s)
        return ("%s crafts, %sg"):format(signed(p.simCasts - s.simCasts), signed((p.simNet - s.simNet) / 10000, "%+.2f"))
    end
    local function beatsShipped(S)
        local s = S.shipped
        if not (s and s.simDomBy) then return "nothing found" end
        return ("%s (%s%s)"):format(point(s.simDomBy), delta(s.simDomBy, s), s.simDom == "DOMINATED" and "" or ", within noise")
    end
    local function between(S)
        local lo, hi = S.cheapest, S.fewest
        if not (lo and hi) then return "-" end
        local dc, dg = lo.simCasts - hi.simCasts, hi.simNet - lo.simNet
        if lo == hi or dc <= 1e-9 then return "one point" end
        return ("%.0f fewer crafts for %sg more: %.2fs a craft"):format(dc, gold(dg), dg / dc / 100)
    end

    w("# Gold against crafts: the CRAFT_TIME frontier")
    w("")
    w("Written by `tests/frontier.lua`; every number is in `%s.csv`. Do not edit: run it again.", (cfg.out:gsub("^.*/", "")))
    w("")
    w("- Addon measured: `%s` (Core/Solver.lua %s, %d bytes; Data/Recipes.lua %s; Data/Items.lua %s)", H.ROOT, solverSum,
        solverSize, recipesSum, itemsSum)
    w("- Prices: `%s` (%s). Fresh character, skill %d to %d, luck \"average\", no trainer breaks (as `tests/run_routes.lua`).",
        cfg.prices, pricesSum, cfg.from, cfg.to)
    w("- Each route played %d times by `tests/sim.lua`, seed %s%s. CRAFT_TIME as shipped: **%s** (marked `*`).", cfg.runs,
        tostring(cfg.seed), cfg.behind and (", behind=" .. cfg.behind) or "", num(shippedCT))
    w("- Run on %s. The game runs Lua 5.1; where the solver breaks a tie by table order, LuaJIT plans another route.",
        jit and jit.version or _VERSION)
    w("")
    w("## How to read it")
    w("")
    w("CRAFT_TIME is what the solver takes one craft's time to be worth, in copper. More of it should buy fewer")
    w("crafts for more gold and nothing else: the points of an exact optimiser fall on one falling line. A setting")
    w("is **DOMINATED** when another setting of the same solver gives a route that is cheaper *and* takes fewer")
    w("crafts. Every such point is a defect: of the search, or of what the plan counts.")
    w("")
    w("Three pairs of numbers, each marked on its own:")
    w("")
    w("- **played**: means over the simulated runs of a player following the route as written. `crafts` is every")
    w("  craft made (the steps' own, the intermediates made for them, the tools); `net` is materials, recipes and")
    w("  tools less what a vendor pays for the products; `gross` is before those sales. `±` is one standard error.")
    w("  On played numbers a point is DOMINATED only when both margins are over %d standard errors of the", SIGMAS)
    w("  difference; a smaller margin says \"within noise\".")
    w("- **planned**: the route's own totals, luck padding (`z`) included: `route.cost`, and its crafts with the")
    w("  intermediates its steps make on the way (in brackets `route.crafts`, which leaves those out).")
    w("- **average**: the planner's own expectation before the padding: the sum of `step.attempts` with those")
    w("  intermediates, and each step's cost a craft times its attempts.")
    w("")
    w("`route`: settings with the same number planned the same steps and counts. `per craft saved`: along the")
    w("played frontier (the points nothing beats), what one craft fewer costs against the frontier point before it,")
    w("in silver. An optimiser that counted exactly these two numbers would pay between the two settings'")
    w("CRAFT_TIME for it (100 copper = 1s); the solver counts gold its own way (a craft that sells at a profit is")
    w("free, never a gain), so where its routes sell well the played price of a craft saved runs above that.")
    w("`list short`: the share of runs that needed more of some line than the route's shopping list has.")
    w("")

    w(#profs == 1 and "## Totals (%d profession)" or "## All %d professions together", #profs)
    w("")
    w("| CRAFT_TIME | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | beaten on played | on planned | on average |")
    w("|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|")
    for _, t in ipairs(totals) do
        if t.errors > 0 then
            w("| %s | %d routes failed | | | | | | | | | | |", ctName(t), t.errors)
        else
            w("| %s | %.0f (%d) | %sg | %.1f | %s | %.1f ± %.1f | %sg | %sg ± %s | %s | %s | %s | %s |", ctName(t), t.planCasts,
                t.planCrafts, gold(t.planGold), t.avgCasts, t.avgGold and (gold(t.avgGold) .. "g") or "?", t.simCasts,
                t.simCastsSE, gold(t.simGross), gold(t.simNet), gold(t.simNetSE), rateCell(t), playedCell(t),
                exactCell(t, "planDom"), exactCell(t, "avgDom"))
        end
    end
    w("")

    -- what another setting would buy, from the shipped one
    local shippedTotal
    for _, t in ipairs(goodTotals) do if t.shipped then shippedTotal = t end end
    if shippedTotal and #goodTotals > 1 then
        w("### Moving CRAFT_TIME from %s (these totals, played)", num(shippedCT))
        w("")
        w("| to | crafts | net gold | gross gold | one craft fewer costs / one craft more saves |")
        w("|---:|---:|---:|---:|---:|")
        for _, t in ipairs(goodTotals) do
            if t ~= shippedTotal then
                local dc, dg = t.simCasts - shippedTotal.simCasts, t.simNet - shippedTotal.simNet
                w("| %s | %s | %sg | %sg | %s |", num(t.ct), signed(dc), signed(dg / 10000, "%+.2f"),
                    signed((t.simGross - shippedTotal.simGross) / 10000, "%+.2f"),
                    abs(dc) > 1e-9 and ("%.2fs"):format(-dg / dc / 100) or "-")
            end
        end
        w("")
    end

    w("## Summary")
    w("")
    w("Of %d points (profession and setting), **%d are DOMINATED on played numbers** (%d more within noise), %d on", count.points,
        count.DOMINATED, count.noise, count.plan)
    w("planned numbers and %d on the planner's own average.", count.avg)
    w("")
    w("- *beats shipped on both*: a setting whose route is cheaper and takes fewer crafts than the shipped one, played.")
    w("- *lowest net + time*: the setting with the lowest played net gold + %s copper a played craft - the shipped price", num(timeWorth))
    w("  of a craft, applied to what the routes really took. The planner counts a craft that sells at a profit as free,")
    w("  never as a gain (ONE ROUTE in Solver.lua); played net counts the profit, so a setting that makes many crafts")
    w("  that sell well can come out lowest here without the planner having meant it.")
    w("- *the ends*: the cheapest and the fewest-crafts points that nothing beats, and what the crafts between them cost.")
    w("")
    w("| profession | shipped (CRAFT_TIME %s): crafts / net | beats shipped on both | lowest net + time | against shipped | cheapest end | fewest-crafts end | between the ends | DOMINATED on played | on planned | on average |",
        num(shippedCT))
    w("|:---|:---|:---|:---|:---|:---|:---|:---|:---|:---|:---|")
    for _, S in ipairs(summary) do
        local s, b = S.shipped, S.best
        w("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |", S.P.name,
            s and ("%.0f / %sg"):format(s.simCasts, gold(s.simNet)) or "-", beatsShipped(S), point(b),
            (s and b) and (b.sig == s.sig and "the shipped route" or delta(b, s)) or "-", point(S.cheapest), point(S.fewest),
            between(S), names(S.domSim), names(S.domPlan), names(S.domAvg))
    end
    w("")

    w("## The shipped setting: planned against played")
    w("")
    w("What the route says of itself at CRAFT_TIME %s against what following it took. Here `crafts` are the steps'", num(shippedCT))
    w("own crafts, as `route.crafts` counts them, so that shown and played compare. `profit`: what the steps that")
    w("sell for more than they cost bring in a run - the plan counts such a craft as free, never as a gain, so its")
    w("gold is over the played net by that much before anything else.")
    w("")
    w("| profession | z | crafts: shown | average | played | shown is | gold: planned | average | played net | planned is | average is | profit | shopping list | played gross | list is | list short |")
    w("|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    local function pc(a, b) return (a and b and abs(b) > 1e-9) and ("%+.1f%%"):format(100 * (a - b) / abs(b)) or "n/a" end
    do
        local T = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
        for _, S in ipairs(summary) do
            local p = S.shipped
            if p then
                w("| %s | %.2f | %d | %.1f | %.1f | %s | %sg | %s | %sg | %s | %s | %sg | %sg | %sg | %s | %.1f%% |", p.name, p.z,
                    p.planCrafts, p.avgCrafts, p.simCrafts, pc(p.planCrafts, p.simCrafts), gold(p.planGold),
                    p.avgGold and (gold(p.avgGold) .. "g") or "?", gold(p.simNet), pc(p.planGold, p.simNet),
                    pc(p.avgGold, p.simNet), gold(p.simProfit), gold(p.planList), gold(p.simGross), pc(p.planList, p.simGross),
                    100 * p.short)
                T[1], T[2], T[3] = T[1] + p.planCrafts, T[2] + p.avgCrafts, T[3] + p.simCrafts
                T[4], T[5], T[6] = T[4] + p.planGold, T[5] + (p.avgGold or 0), T[6] + p.simNet
                T[7], T[8], T[9] = T[7] + p.planList, T[8] + p.simGross, T[9] + p.simProfit
            end
        end
        w("| **all** | | %d | %.1f | %.1f | %s | %sg | %sg | %sg | %s | %s | %sg | %sg | %sg | %s | |", T[1], T[2], T[3], pc(T[1], T[3]),
            gold(T[4]), gold(T[5]), gold(T[6]), pc(T[4], T[6]), pc(T[5], T[6]), gold(T[9]), gold(T[7]), gold(T[8]), pc(T[7], T[8]))
    end
    w("")

    w("## Every point")
    for _, S in ipairs(summary) do
        local P = S.P
        w("")
        w("### %s", P.name)
        w("")
        w("| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |")
        w("|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|")
        for _, p in ipairs(P.points) do
            if p.error then
                w("| %s | | | | | | | | | | | | %s | | |", ctName(p), (p.error:gsub("|", "/")))
            else
                local note = ""
                if p.reaches ~= cfg.to then note = (" (stops at %d)"):format(p.reaches) end
                if p.unfinished > 0 then note = note .. (" (%d runs unfinished)"):format(p.unfinished) end
                if not p.planGoldKnown then note = note .. " (some unpriced)" end
                w("| %s | %d | %.2f | %.0f (%d) | %sg | %.1f | %s | %.1f ± %.1f | %sg | %sg ± %s | %s | %.0f%% | %s | %s | %s |",
                    ctName(p), p.route, p.z, p.planCasts, p.planCrafts, gold(p.planGold), p.avgCasts,
                    p.avgGold and (gold(p.avgGold) .. "g") or "?", p.simCasts, p.simCastsSE, gold(p.simGross), gold(p.simNet),
                    gold(p.simNetSE), rateCell(p), 100 * p.short, playedCell(p) .. note, exactCell(p, "planDom"),
                    exactCell(p, "avgDom"))
            end
        end
    end
    w("")

    -- against an earlier run
    if cfg.base then
        local rows = readCsv(tostring(cfg.base))
        w("## Against `%s`", tostring(cfg.base))
        w("")
        if not rows then
            w("The file could not be read.")
        else
            local baseSolver, baseDom, baseShipped = nil, {}, {}
            for _, r in ipairs(rows) do
                baseSolver = baseSolver or r.solver
                if r.played_dominated == "DOMINATED" then baseDom[r.profession] = (baseDom[r.profession] or 0) + 1 end
                if tonumber(r.shipped) == 1 and tonumber(r.sim_casts) then baseShipped[r.profession] = r end
            end
            w("That run measured Core/Solver.lua %s; this one %s%s. Per profession, each run's own shipped setting", tostring(baseSolver),
                solverSum, tostring(baseSolver) == solverSum and " (the same file)" or "")
            w("(played crafts / played net), and how many settings are DOMINATED on played numbers in each.")
            w("")
            w("| profession | then | now | change | DOMINATED then | now |")
            w("|:---|:---|:---|:---|---:|---:|")
            local tc, tn, nc, nn = 0, 0, 0, 0
            for _, S in ipairs(summary) do
                local p, was = S.shipped, baseShipped[S.P.name]
                if p and was then
                    local wc, wn = tonumber(was.sim_casts), tonumber(was.sim_net_gold) * 10000
                    tc, tn, nc, nn = tc + wc, tn + wn, nc + p.simCasts, nn + p.simNet
                    w("| %s | %.0f / %sg | %.0f / %sg | %s crafts, %sg | %d | %d |", S.P.name, wc, gold(wn), p.simCasts,
                        gold(p.simNet), signed(p.simCasts - wc), signed((p.simNet - wn) / 10000, "%+.2f"),
                        baseDom[S.P.name] or 0, #S.domSim)
                else
                    w("| %s | - | %s | | %d | %d |", S.P.name, p and ("%.0f / %sg"):format(p.simCasts, gold(p.simNet)) or "-",
                        baseDom[S.P.name] or 0, #S.domSim)
                end
            end
            w("| **all** | %.0f / %sg | %.0f / %sg | %s crafts, %sg | | |", tc, gold(tn), nc, gold(nn), signed(nc - tc),
                signed((nn - tn) / 10000, "%+.2f"))
        end
        w("")
    end

    fh = assert(io.open(cfg.out .. ".md", "w"))
    fh:write(table.concat(md, "\n"), "\n")
    fh:close()

    ------------------------------------------------------------------------------------------- stdout
    io.write("\n")
    io.write(("%-15s %-17s %-40s %-25s %-25s %-48s %s\n"):format("profession", "shipped", "beats shipped on both",
        "cheapest end", "fewest-crafts end", "between the ends", "DOMINATED on played | planned | average"))
    for _, S in ipairs(summary) do
        local s = S.shipped
        io.write(("%-15s %-17s %-40s %-25s %-25s %-48s %s | %s | %s\n"):format(S.P.name,
            s and ("%.0f / %sg"):format(s.simCasts, gold(s.simNet)) or "-", beatsShipped(S), point(S.cheapest), point(S.fewest),
            between(S), names(S.domSim), names(S.domPlan), names(S.domAvg)))
    end
    io.write("\n")
    io.write(("%-10s %14s %13s %14s %13s %14s %13s %13s %10s   %s\n"):format("CRAFT_TIME", "planned crafts", "planned gold",
        "average crafts", "average gold", "played crafts", "played gross", "played net", "per craft", "beaten on played | planned | average"))
    for _, t in ipairs(totals) do
        if t.errors == 0 then
            io.write(("%-10s %14.0f %12sg %14.1f %12sg %14.1f %12sg %12sg %10s   %s | %s | %s\n"):format(ctName(t), t.planCasts,
                gold(t.planGold), t.avgCasts, t.avgGold and gold(t.avgGold) or "?", t.simCasts, gold(t.simGross), gold(t.simNet),
                rateCell(t), t.simDomBy and (num(t.simDomBy.ct) .. (t.simDom == "DOMINATED" and "" or " (within noise)")) or "-",
                t.planDomBy and exactCell(t, "planDom") or "-", t.avgDomBy and exactCell(t, "avgDom") or "-"))
        else
            io.write(("%-10s %d routes failed\n"):format(ctName(t), t.errors))
        end
    end
    io.write(("\n%d points: %d DOMINATED on played numbers (%d more within noise), %d on planned numbers, %d on the planner's average\n")
        :format(count.points, count.DOMINATED, count.noise, count.plan, count.avg))
    io.write(("wrote %s.csv and %s.md   (solving %.1fs, playing %.1fs)\n"):format(cfg.out, cfg.out, solveTime, simTime))
    local failed = 0
    for _, t in ipairs(totals) do failed = failed + t.errors end
    if failed > 0 then
        io.write(failed .. " routes FAILED (see the error column)\n")
        os.exit(1)
    end
end

if arg and arg[0] and arg[0]:gsub("\\", "/"):match("([^/]+)$") == "frontier.lua" then
    main(arg)
end

return { main = main, mark = mark, frontierOf = frontierOf, fingerprint = fingerprint }
