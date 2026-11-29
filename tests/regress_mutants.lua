-- Who tests the tests: the regression suite's own check (tests/regress.lua).
-- Each mutant below is the shipped 1.5.3 solver with ONE documented fix or rule taken out again - a line or
-- two of Core/Solver.lua put back the way the changelog says it used to be. The suite is run on every
-- mutant and has to go red; a mutant it does not notice is a hole in the suite.
--     lua5.1 tests/regress_mutants.lua <1.5.3 addon dir> <work dir> [-j N] [--quick] [name ...]
--     e.g. lua5.1 tests/regress_mutants.lua .lab/extract/addon/ProjectIncome /tmp/mutants -j 4
-- <1.5.3 addon dir> is an untouched copy of the shipped addon (the edits are plain text of ITS Solver.lua;
-- `git show edfa45d:ProjectIncome/...` has the same text). <work dir> receives one patched copy per mutant
-- and the suite's output on it (<work dir>/<name>/out.txt). Needs a POSIX shell (mkdir, cp, ln, timeout).
-- Each run is `tests/regress.lua --baseline`: the mutant is judged as 1.5.3, so its known failures stay
-- known and only what the edit broke shows. Takes about a minute a mutant, N at a time.
-- Prints CAUGHT (with the tests that failed) or MISSED per mutant; exit status 1 when one was missed.
-- When the solver gains a fix worth protecting, add the test to the suite and - if the fix can be undone by
-- a small edit of 1.5.3's text - a mutant here.
--
-- Result of 2026-11-29 (lua5.1): see the end of this file.

-- { name, what it takes out, { { find, replace }, ... } }: plain text, each `find` exactly once in Solver.lua
local MUTANTS = {
    { "known_is_1", "1.5.0 KNOWING A RECIPE: a known recipe needs skill 1 again", {
        { "        return min(rank, opts.realRank or rank), false",
          "        return 1, false" },
    } },
    { "floor_wall", "1.5.0 CHANCE_FLOOR is a wall again", {
        { "        local floorPenalty = (p < CHANCE_FLOOR and not c.chosenByPlayer) and CHANCE_FLOOR / p or 1",
          "        if p < CHANCE_FLOOR and not c.chosenByPlayer then return nil end\n        local floorPenalty = 1" },
    } },
    { "profit_gain", "1.5.0 a craft that pays for itself counts as a gain", {
        { "    if facts and not facts[4] then sum = max(0, sum - facts[2] * r[F_QTY]) end",
          "    if facts and not facts[4] then sum = sum - facts[2] * r[F_QTY] end" },
    } },
    { "no_merge", "1.5.0 / 1.5.1 split steps are back (no MergeRuns)", {
        { "    if route and route.steps then route.steps = MergeRuns(route.steps, opts.breaks) end",
          "    if false then route.steps = MergeRuns(route.steps, opts.breaks) end" },
    } },
    { "leather_made", "1.4.2 leather is made from scraps again (GATHERED empty)", {
        { "    [2318] = true,    -- Light Leather\n    [2319] = true,    -- Medium Leather\n    [4234] = true,    -- Heavy Leather\n    [4304] = true,    -- Thick Leather\n    [8170] = true,    -- Rugged Leather\n",
          "" },
    } },
    { "sticky_0", "1.5.0 STABLE: no memory of the last route (STICKY = 0)", {
        { "local STICKY = 0.20",
          "local STICKY = 0" },
    } },
    { "no_dominates", "1.5.3 NEVER STABLE AT A LOSS off", {
        { "        return subset and Solver.Chance(c.yellow, c.grey, rank) >= Solver.Chance(w.yellow, w.grey, rank)",
          "        return false" },
    } },
    { "unpriced_free", "1.5.0 a recipe with an unlisted material weighs nothing (not a last resort)", {
        { "        local weight = c.weight or UNPRICED * (c.makeCrafts or 1)",
          "        local weight = c.weight or 0" },
    } },
    { "unpriced_fast", "1.5.0 one unlisted material turns the route into fewest crafts again", {
        { "    if not anyAuctionPrice then\n        for _, c in ipairs(cands) do",
          "    if true then\n        for _, c in ipairs(cands) do" },
    } },
    { "no_lock", "1.5.3 LOCKED ignored in the table", {
        { "        if opts.locked then\n            local was = opts.previous and opts.previous[rank]",
          "        if false then\n            local was = opts.previous and opts.previous[rank]" },
    } },
    { "no_holds", "1.5.3 WHAT YOU HOLD IS USED off", {
        { "        if need > 0 and Holds(opts, info, item, need, have[item] or 0, held, price) then keep[item] = true end",
          "        if false then keep[item] = true end" },
    } },
    { "holds_any", "1.5.3 a few looted cloth are enough to make the bolts first", {
        { "    return crafts * info.qty >= (need - have) / 2",
          "    return true" },
    } },
    { "first_at_step_start", "1.4.3 make-first only looked for where a step begins (no Bolt of Mageweave)", {
        { "               and Solver.Chance(info.yellow, info.grey, p) > 0 then",
          "               and Solver.Chance(info.yellow, info.grey, p) > 0 and p == s.from then" },
    } },
    { "first_must_be_cheaper", "1.4.3 made first only when the bolt is cheaper made than bought", {
        { "    local st = MakeAllStep(info, need, have, rank, cap, price)\n    if st.crafts == 0 or not st.cost then return false end",
          "    local st = MakeAllStep(info, need, have, rank, cap, price)\n    if st.crafts == 0 or not st.cost then return false end\n    if src ~= \"craft\" then return false end" },
    } },
    { "craft_time_0", "1.5.0 a craft's time is worth nothing", {
        { "local CRAFT_TIME = 100",
          "local CRAFT_TIME = 0" },
    } },
    { "cooldown_ok", "cooldown crafts allowed in a route", {
        { "        if (usable(r, opts) or once) and not COOLDOWN[r[F_SPELL]] then     -- no cooldown crafts",
          "        if (usable(r, opts) or once) then" },
    } },
    { "run_through_break", "a step runs through a trainer visit", {
        { "        if pick ~= cur or not step or breaksAt[rank] then",
          "        if pick ~= cur or not step then" },
    } },
    { "luck_per_step", "1.5.3 luck per step again (the whole-list z search off)", {
        { "    if odds < want then\n        -- the smallest z that gets there: odds only grow with z",
          "    if false then\n        -- the smallest z that gets there: odds only grow with z" },
    } },
    { "have_all_units", "1.2.0 / HAVE_DISCOUNT: holding any makes every unit count as owned", {
        { "    return min(1, count / (per * crafts))",
          "    return 1" },
    } },
    { "markup_0", "UNLEARNED_MARKUP and GUESSED_MARKUP off", {
        { "            local markup = unlearned and (learnIsGuess and GUESSED_MARKUP or UNLEARNED_MARKUP) or 0",
          "            local markup = 0" },
    } },
    { "gap_in_middle", "1.4.3 skill missing in the middle (a dropped make-first step leaves no step)", {
        { "        elseif st.to > st.from then",
          "        elseif false then" },
    } },
    { "mat_fraction", "1.4.0 intermediates counted in fractions of a craft", {
        { "        local made = ceil(crafts * m.per - 1e-6)\n        local mm = m.mats or {}",
          "        local made = crafts * m.per\n        local mm = m.mats or {}" },
    } },
    { "one_craft_a_point", "1.4.0 make-your-own steps planned one craft per point (19 cloaks)", {
        { "        step.events = step.events + fewest\n",
          "        step.events = step.events + 1\n" },
    } },
    { "no_tool_prereq", "tools are not put on the route", {
        { "        for _, cat in ipairs(s.tools or {}) do addTool(s.prereqs, cat, s.from) end",
          "" },
    } },
    { "no_station_prereq", "the station is never named", {
        { "        if mr and not builtStation[s.station] then",
          "        if false then" },
    } },
    { "classic_rank", "1.4.0 the stale Classic rank is used even above yellow (no bolts)", {
        { "    if listed and listed <= yellow then return listed, false end",
          "    if listed then return listed, false end" },
    } },
    { "estimate_1", "every estimated requirement is skill 1", {
        { "    return max(1, guess), true",
          "    return 1, true" },
    } },
    { "committed_cheap", "1.5.3 BOUGHT FOR THE ROUTE off: what was bought for the route counts as cheap for any recipe", {
        { "    local have = Uncommitted(prof, opts)       -- what in the bags counts as paid for (BOUGHT FOR THE ROUTE)",
          "    local have = opts.haveMats" },
    } },
    { "no_usemade", "1.4.0 later steps list the made bolts as bought", {
        { "            UseMade(rest.steps, st.item, fresh)",
          "" },
    } },
    { "no_vendor_recipe", "1.5.2 a recipe a vendor sells is only planned at the auction price", {
        { "    if vendor then return vendor, \"vendor\" end\n    return nil\nend\n\n---------",
          "    return nil\nend\n\n---------" },
    } },
    { "chance_formula", "1.5.3 the chance formula is off by one", {
        { "    return (grey - rank) / (grey - yellow)\nend\n\n-- LUCK.",
          "    return (grey - rank) / (grey - yellow + 1)\nend\n\n-- LUCK." },
    } },
    { "switch_0", "SWITCH_PENALTY 0: recipes change at every near-tie", {
        { "local SWITCH_PENALTY = 3 ",
          "local SWITCH_PENALTY = 0 " },
    } },
    { "faction_any", "the other faction's banner is planned", {
        { "    if only and opts.faction and opts.faction ~= only then return false end",
          "" },
    } },
    { "no_prefer", "the player's choice among interchangeable recipes is ignored", {
        { "            if wanted and not g.chosenByPlayer then",
          "            if false then" },
    } },
    { "no_colors", "colours the game showed are ignored in the plan", {
        { "            local seen = opts.colors and opts.colors[r[F_SPELL]]\n            local yellow = (seen and seen.yellow) or r[F_YELLOW]\n            local grey = (seen and seen.grey) or r[F_GREY]\n            -- only guard",
          "            local seen = nil\n            local yellow = (seen and seen.yellow) or r[F_YELLOW]\n            local grey = (seen and seen.grey) or r[F_GREY]\n            -- only guard" },
    } },
    { "recipe_free", "a recipe to buy costs nothing in the plan", {
        { "                    local entry = v + ((not fast and c.once) or 0)",
          "                    local entry = v" },
    } },
    { "first_ignores_time", "1.5.0 make-first ignores the crafts (244 Linen bolts to save a few copper)", {
        { "    local extraCrafts = src == \"craft\" and 0 or st.crafts",
          "    local extraCrafts = 0" },
    } },
    { "made_one_craft", "1.5.0 a recipe eating four made bolts weighs one craft", {
        { "                    c2.weight = planWeight(cost, n + made)   -- the intermediates' crafts take time too",
          "                    c2.weight = planWeight(cost, 1)" },
    } },
    { "no_gap_report", "a route that stops short does not say where or why", {
        { "                res.gapAt, res.gapOptions = rank, Solver.GapOptions(prof, rank, opts, price)",
          "" },
    } },
    { "learn_late_ok", "a recipe is planned 5 points before it can be learned", {
        { "        if (fallback and c.learnFB or c.learn) > rank then return nil end",
          "        if (fallback and c.learnFB or c.learn) > rank + 5 then return nil end" },
    } },
    { "grey_ok", "the table lets a recipe carry the five ranks after it went grey (as if it gave a sure point)", {
        { "        if rank >= c.grey then return nil end                 -- grey: no skill from it",
          "        if rank >= c.grey + 5 then return nil end" },
        { "        local p = Solver.EffChance(c.yellow, c.grey, c.ups, c.make, rank)\n        if p <= 0 then return nil end",
          "        local p = Solver.EffChance(c.yellow, c.grey, c.ups, c.make, rank)\n        if p <= 0 then p = 1 end" },
    } },
    { "overshoot", "a route planned to 225 goes on to 230", {
        { "    local from, to = opts.from or 1, opts.to or 300\n    local fast = opts.mode == \"fast\"",
          "    local from, to = opts.from or 1, opts.to or 300\n    if to == 225 then to = 230 end\n    local fast = opts.mode == \"fast\"" },
    } },
    { "cost_drift", "the route's total is not the sum of its steps", {
        { "    route.crafts, route.knownCost = total, cost\n",
          "    route.crafts, route.knownCost = total + 1, cost\n" },
    } },
    { "crafts_short", "a step plans fewer crafts than its points need", {
        { "    return max(ceil((fewest or 0) - 1e-6), ceil(n - 1e-6))",
          "    return max(1, ceil(n - 1e-6) - 2)" },
    } },
    { "writes_opts", "the solver writes to its options", {
        { "    local from, to = opts.from or 1, opts.to or 300\n    local fast = opts.mode == \"fast\"",
          "    local from, to = opts.from or 1, opts.to or 300\n    if opts.known then rawset(opts.known, 0, true) end\n    local fast = opts.mode == \"fast\"" },
    } },
    { "state_leak", "a second plan differs from the first (state kept between calls)", {
        { "function Solver.Solve(prof, opts)\n    local route = SolveRoute(prof, opts)",
          "local CALLS = 0\nfunction Solver.Solve(prof, opts)\n    CALLS = CALLS + 1\n    local route = SolveRoute(prof, CALLS % 2 == 0 and setmetatable({ breaks = {} }, { __index = opts }) or opts)" },
    } },
    { "vendor_pays_nothing", "ONE ROUTE: what a vendor pays for the crafts is not counted", {
        { "    if facts and not facts[4] then sum = max(0, sum - facts[2] * r[F_QTY]) end",
          "    if false then sum = max(0, sum - facts[2] * r[F_QTY]) end" },
    } },
    { "chosen_floor", "CHANCE_FLOOR also holds back a recipe the player chose", {
        { "        local floorPenalty = (p < CHANCE_FLOOR and not c.chosenByPlayer) and CHANCE_FLOOR / p or 1",
          "        local floorPenalty = (p < CHANCE_FLOOR) and CHANCE_FLOOR / p or 1" },
    } },
    { "have_free_off", "1.2.0 'Plan around what I own' (opts.haveFree) ignored", {
        { "opts.haveFree and 0 or nil",
          "nil", 2 },
    } },
    { "first_margin_0", "1.5.0 STABLE: a make-first step flips at any price move (no STICKY margin)", {
        { "    local margin = STICKY * math.abs(save)",
          "    local margin = 0" },
    } },
    { "priced_to_off", "pricedTo does not say where the unpriced stretch starts", {
        { "             pricedTo = not fast and (unpricedFrom or to) or nil }",
          "             pricedTo = not fast and to or nil }" },
    } },
    { "static_units", "the fewest-crafts weight counts smelted bars at their own sell value (bronze = copper tier)", {
        { "    local made = SW.Data.smelting and SW.Data.smelting[id]\n    local value",
          "    local made = nil\n    local value" },
    } },
    { "once_each_step", "a recipe to buy is bought again at every step that uses it", {
        { "        if s.buyRecipe and not boughtRecipe[s.spell] then",
          "        if s.buyRecipe then" },
    } },
}

---------------------------------------------------------------------------------------------- the run
local SHIPPED = { hash = "430736a4", bytes = 105359 }      -- 1.5.3's Core/Solver.lua without carriage returns

local function fail(msg)
    io.stderr:write(msg .. "\n")
    os.exit(2)
end

local addon, work, jobs, extra, only = nil, nil, 4, "", {}
do
    local i = 1
    while arg[i] do
        local a = arg[i]
        if a == "-j" then i = i + 1 jobs = tonumber(arg[i]) or fail("-j needs a number")
        elseif a == "--quick" then extra = extra .. " --quick"
        elseif not addon then addon = a
        elseif not work then work = a
        else only[a] = true end
        i = i + 1
    end
end
if not (addon and work) then fail("usage: lua5.1 tests/regress_mutants.lua <1.5.3 addon dir> <work dir> [-j N] [--quick] [name ...]") end

local function read(path)
    local fh = io.open(path, "rb")
    if not fh then return nil end
    local s = fh:read("*a")
    fh:close()
    return s
end
local function sh(cmd)
    local ok = os.execute(cmd)
    return ok == 0 or ok == true
end
local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local source = read(addon .. "/Core/Solver.lua") or fail("no " .. addon .. "/Core/Solver.lua")
local crlf = source:find("\r\n", 1, true) ~= nil
do
    local bare = source:gsub("\r", "")
    local h = 5381
    for i = 1, #bare do h = (h * 33 + bare:byte(i)) % 4294967296 end
    if #bare ~= SHIPPED.bytes or ("%08x"):format(h) ~= SHIPPED.hash then
        fail(addon .. "/Core/Solver.lua is not the shipped 1.5.3: the edits below are written against its text")
    end
end
local interp = arg[-1] or "lua5.1"
local suite = (arg[0]:match("^(.*)[/\\][^/\\]*$") or ".") .. "/regress.lua"
local function abs(path)
    if path:sub(1, 1) == "/" then return path end
    local pipe = io.popen("pwd")
    local cwd = pipe:read("*l")
    pipe:close()
    return cwd .. "/" .. path
end
addon, work = abs(addon), abs(work)

-- one patched copy per mutant: Data/ linked, Core/ copied, Solver.lua edited
local todo, broken = {}, {}
for _, m in ipairs(MUTANTS) do
    local name = m[1]
    if not next(only) or only[name] then
        local src, why = source, nil
        for _, e in ipairs(m[3]) do
            local find, repl, want = e[1], e[2], e[3] or 1
            if crlf then find, repl = find:gsub("\n", "\r\n"), repl:gsub("\n", "\r\n") end
            local n, at = 0, 1
            local parts = {}
            while true do
                local a, b = src:find(find, at, true)
                if not a then break end
                parts[#parts + 1] = src:sub(at, a - 1)
                parts[#parts + 1] = repl
                n, at = n + 1, b + 1
            end
            parts[#parts + 1] = src:sub(at)
            if n ~= want then why = ("its text is in Solver.lua %d times, not %d: %s"):format(n, want, e[1]:sub(1, 60)) break end
            src = table.concat(parts)
        end
        local dir = work .. "/" .. name
        if not why and not sh(("rm -rf %s && mkdir -p %s && cp -r %s %s && ln -s %s %s"):format(quote(dir), quote(dir .. "/ProjectIncome"),
                quote(addon .. "/Core"), quote(dir .. "/ProjectIncome/Core"), quote(addon .. "/Data"), quote(dir .. "/ProjectIncome/Data"))) then
            why = "could not make " .. dir
        end
        if not why then
            local fh = assert(io.open(dir .. "/ProjectIncome/Core/Solver.lua", "wb"))
            fh:write(src)
            fh:close()
            if not loadstring(src, "mutant " .. name) then why = "the edited Solver.lua does not parse" end
        end
        if why then broken[#broken + 1] = name .. ": " .. why else todo[#todo + 1] = m end
    end
end

-- the suite on each, `jobs` at a time; a run that takes over 15 minutes is stopped (and counts as caught)
for i = 1, #todo, jobs do
    local cmds = {}
    for k = i, math.min(i + jobs - 1, #todo) do
        local dir = work .. "/" .. todo[k][1]
        cmds[#cmds + 1] = ("(PI_ROOT=%s timeout 900 %s %s --baseline%s > %s 2>&1; echo \"exit $?\" >> %s) &"):format(
            quote(dir .. "/ProjectIncome"), interp, quote(suite), extra, quote(dir .. "/out.txt"), quote(dir .. "/out.txt"))
    end
    sh(table.concat(cmds, " ") .. " wait")
    for k = i, math.min(i + jobs - 1, #todo) do
        local m = todo[k]
        local out = read(work .. "/" .. m[1] .. "/out.txt") or ""
        local failed, code = {}, out:match("exit (%d+)%s*$")
        for line in out:gmatch("[^\n]+") do
            local id = line:match("^FAIL%s+(%S+)")
            if id then failed[#failed + 1] = id .. (line:find("WORSE than", 1, true) and " (worse)" or "") end
        end
        local verdict = (code == "0") and "MISSED" or "CAUGHT"
        if verdict == "MISSED" then m.missed = true end
        local how = code == "124" and "the suite did not finish in 15 minutes" or (#failed > 0 and table.concat(failed, ", ") or "(no test failed)")
        print(("%s  %-22s %s\n        -> %s"):format(verdict, m[1], m[2], how))
        io.stdout:flush()
    end
end

local missed = 0
for _, m in ipairs(todo) do if m.missed then missed = missed + 1 end end
for _, b in ipairs(broken) do print("BROKEN  " .. b) end
print(("\n%d mutants: %d caught, %d MISSED, %d could not be built"):format(#todo + #broken, #todo - missed, missed, #broken))
os.exit((missed > 0 or #broken > 0) and 1 or 0)

-- RESULT, 2026-11-29, lua5.1, against the suite of that day (95 tests):
--   The suite as first written (79 tests): 48 mutants, 44 caught, 3 missed, 1 made the solver loop for good.
--     missed: gap_in_middle (no route of the fixture goes through that branch) -> syn.first.dropped
--             learn_late_ok (steps on the lower guess of a requirement)        -> inv.fallback, syn.fallback
--             grey_ok as first written changed nothing (the grey test sits in two places): now takes both out
--     looped: unpriced_fast                                                    -> the time limit in T.solve
--     two tests skipped where they should have failed: c150.floor (its condition was measured on the route it
--     judges) and c151.onestep (looked only at steps already merged) - both rewritten.
--   After that, 53 mutants: 52 caught, 1 missed (first_margin_0 -> syn.first.sticky); with that test, 53 of 53.
--   Caught by one test only, so keep an eye on these when a test is touched: no_dominates (syn.sticky),
--   holds_any (c153.held.half), have_all_units (syn.have), mat_fraction (syn.counts), one_craft_a_point
--   (inv.crafts.sure), committed_cheap (c153.bought), no_vendor_recipe (syn.vendor), faction_any (syn.sources),
--   no_colors (syn.colors), writes_opts (inv.inputs), once_each_step (inv.sources), chosen_floor
--   (syn.prefer.floor), have_free_off (syn.have.free), priced_to_off (syn.unpriced.around), static_units
--   (syn.static), gap_in_middle (syn.first.dropped), first_margin_0 (syn.first.sticky).
