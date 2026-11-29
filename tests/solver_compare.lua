-- Old against new: plans the same cases with two copies of the addon's solver and compares the routes.
-- Run from the repo root (Lua 5.1 or LuaJIT):
--
--   lua5.1 tests/solver_compare.lua run [out=<file.tsv>] [profs=129,164,...] [envs=plain,game]
--                                       [lucks=good,average,bad] [hours=1-23] [starts=1,75,150,225,260]
--                                       [targets=225,275,300] [prev=0,1] [old=<addon folder>] [new=<addon folder>]
--       plans every case with both solvers and writes one line a case to `out` (default
--       tests/out/solver_compare.tsv), then prints the report of that file. A case is a profession, the
--       options ("plain": tests/harness.lua's; "game": trainer visits as breaks, stations, special trainers,
--       every data file), a skill range, one of the 23 hourly price snapshots (tests/prices/hourly.lua), a
--       luck setting, and whether the route of the hour before is remembered (opts.previous, previousMade,
--       previousMakes, as Core/Plan.lua hands them over: each solver remembers its OWN last route).
--   lua5.1 tests/solver_compare.lua report <file.tsv> [<file.tsv> ...] [v=1]
--       the totals, the flags and the hour-to-hour stability of what `run` wrote (several files: the same
--       matrix run in parts, e.g. one profession a process). v=1 lists every flagged case, not the first few.
--   lua5.1 tests/solver_compare.lua play [profs=...] [envs=...] [lucks=...] [runs=2000] [which=new|old|both]
--                                        [from=1] [to=300] [behind=grind|next]
--       plays the routes on tests/prices/latest.lua craft by craft (tests/sim.lua): how often the shopping
--       list runs short, and the simulated crafts, casts and net gold against what the route expects.
--
-- old: the untouched 1.5.3 copy (.lab/extract/addon/ProjectIncome); new: the working tree (ProjectIncome).
--
-- WHAT IS MEASURED. The two solvers do not publish the same figures (1.5.3 has no expected counts, and it
-- prices what a cooldown recipe makes as made), so every route is measured here, the same way for both,
-- from its steps alone - ranks, recipe, what is made on the way or made first, the materials a craft:
--   crafts   the crafts the steps are EXPECTED to take (no allowance for luck): each point 1/chance. A
--            make-first step takes what the steps after it use, or what its own points take when that is
--            more (the guide keeps you on it until its rank) - whatever count the route printed.
--   casts    those, with the intermediates made on the way, the materials cheapest made, and tools made.
--   net      expected gold: those crafts' materials at ONE pricer's prices (the new solver's, for both:
--            vendor, else auction, else made - never made by a cooldown recipe), less what a vendor pays
--            for everything made and not used, plus what the steps need first (recipes, tools, stations).
--   plan     the same by the planner's rule (a craft that pays for itself is free, never a gain; a made
--            first material is charged to the step that uses it).
--   list     what the shopping list as planned for luck costs (the route's own counts), with prerequisites.
--   planned  the route's own crafts as planned for luck (sum of step.crafts), and its z.
-- FLAGS, per case:
--   WORSE     new is worse than old on both expected net gold and expected crafts
--   WORSEPLAN new is worse than old on both expected plan gold and expected casts
--   CLAIM     a step has fewer crafts than its points take at the route's own z
--   GAP       the steps do not cover from..to (a hole, an overlap, an empty step, or the route stops short)
--   UNGROUNDED  Solver.Ungrounded is not empty
--   ERROR     the solver threw
--   FIELDS    (new only) route.expectedCrafts / expectedCasts / expectedCost / gold disagree with the above
local floor, ceil, max, min, huge, abs, sqrt = math.floor, math.ceil, math.max, math.min, math.huge, math.abs, math.sqrt

local OLD_ROOT_DEFAULT, NEW_ROOT_DEFAULT = ".lab/extract/addon/ProjectIncome", "ProjectIncome"
local F_SPELL, F_ITEM, F_QTY, F_LEARN = 1, 2, 3, 4
local PROFS = { 129, 164, 165, 171, 185, 197, 202, 333 }
local BREAKS = { 75, 150, 225 }
local LUCKS = { "good", "average", "bad" }

---------------------------------------------------------------------------------------------- arguments
local mode = arg and arg[1] or "run"
local cfg, files = {}, {}
for i = 2, #(arg or {}) do
    local k, v = arg[i]:match("^(%w+)=(.*)$")
    if k then cfg[k] = v else files[#files + 1] = arg[i] end
end
local function numList(s, default)
    if not s then return default end
    local out = {}
    for part in s:gmatch("[^,]+") do
        local a, b = part:match("^(%d+)%-(%d+)$")
        if a then for n = tonumber(a), tonumber(b) do out[#out + 1] = n end else out[#out + 1] = tonumber(part) end
    end
    return out
end
local function strList(s, default)
    if not s then return default end
    local out = {}
    for part in s:gmatch("[^,]+") do out[#out + 1] = part end
    return out
end

---------------------------------------------------------------------------------------------- two solvers
-- tests/harness.lua reads PI_ROOT once, when it is loaded: one harness per copy of the addon.
local function harnessFor(root)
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

local settings = {}       -- SW.Settings() of every solver loaded here: settings.luck switches the luck
local function loadSide(root)
    local H = harnessFor(root)
    local side = { root = root, H = H, SW = {} }
    side.SW.plain = H.newSW(settings)
    side.SW.game = H.newSW(settings)
    H.load({ "Data/RecipeVendors.lua", "Data/Smelting.lua", "Data/TrainerRanks.lua" }, side.SW.game)
    -- the special trainers' requirements, as Plan.Options feeds them (Core/Special.lua S.SPELLS)
    side.special = {}
    local fh = io.open(root .. "/Core/Special.lua", "rb")
    if fh then
        for line in fh:lines() do
            local spell, learn = line:match("^%s*%[(%d+)%]%s*=%s*{%s*npc%s*=%s*\"[^\"]*\"%s*,%s*learn%s*=%s*(%d+)")
            if spell then side.special[tonumber(spell)] = tonumber(learn) end
        end
        fh:close()
    end
    return side
end

local function stationRanks(SW, prof)
    local out, rankOf = {}, {}
    for _, r in ipairs(SW.Data.professions[prof][2]) do rankOf[r[F_SPELL]] = r[F_LEARN] end
    for station, made in pairs(SW.STATION_CRAFT or {}) do
        local rank = rankOf[made[1]]
        if rank and rank > 0 then out[station] = rank end
    end
    return out
end

local function optsFor(side, env, prof, prices, from, to, extra)
    local o
    if env == "game" then
        local breaks = {}
        for _, b in ipairs(BREAKS) do breaks[b] = true end
        o = side.H.opts(prices, from, to, { breaks = breaks, stationRank = stationRanks(side.SW.game, prof),
                                            learnRanks = side.special })
    else
        o = side.H.opts(prices, from, to)
    end
    if extra then for k, v in pairs(extra) do o[k] = v end end
    return o
end

-- What Core/Plan.lua remembers of a route and hands the next plan (Remember, Previous; not locked): the
-- recipe of each rank that is not a make-first step's, what was made first, and which steps made their own.
local function remember(route)
    if not (route and route.steps) then return nil end
    local previous, made, makes = {}, {}, {}
    for _, s in ipairs(route.steps) do
        if s.madeFor then made[s.item] = true end
        if s.spell and s.to > s.from and not s.madeFor then
            for rank = s.from, s.to - 1 do
                previous[rank] = s.spell
                makes[rank] = s.make ~= nil
            end
        end
    end
    return { previous = previous, previousMade = made, previousMakes = makes }
end

---------------------------------------------------------------------------------------------- measuring a route
local function chance(yellow, grey, rank)
    if rank < yellow then return 1 end
    if rank >= grey then return 0 end
    return (grey - rank) / (grey - yellow)
end

-- the crafts one `ups` of skill takes at `rank`: mean, variance, fewest (the solver's PointCrafts, rewritten)
local function pointCrafts(yellow, grey, ups, make, rank)
    local p = chance(yellow, grey, rank)
    if p <= 0 then return nil end
    local mean, var, most = p, p * (1 - p), 1
    for _, m in ipairs(make or {}) do
        if (m.learn or 1) <= rank then
            local q = chance(m.yellow, m.grey, rank)
            local w = (m.ups or 1) / ups
            mean = mean + m.per * q * w
            var = var + m.per * q * (1 - q) * w * w
            if q > 0 then most = most + m.per * w end
        end
    end
    return 1 / mean, var / (mean * mean * mean), 1 / most
end

-- a step's points: the crafts they take on average, their variance, the fewest; and whether a rank of it
-- gives no skill at all (grey, or an empty stretch)
local function stepSums(s)
    local ups = max(1, s.ups or 1)
    local att, var, ev, dead, rank = 0, 0, 0, false, s.from
    local make = (not s.madeFor) and s.make or nil
    while rank < s.to do
        local a, v, f = pointCrafts(s.yellow, s.grey, ups, make, rank)
        if not a then dead = true break end
        att, var, ev = att + a, var + v, ev + f
        rank = rank + ups
    end
    return att, var, ev, dead
end

local function luckCrafts(mean, variance, fewest, z)
    local n = mean + (z or 0) * sqrt(max(0, variance or 0))
    return max(ceil((fewest or 0) - 1e-6), ceil(n - 1e-6))
end

-- units of material `id` that `crafts` crafts of a step take (whole crafts of what it makes on the way)
local function matCount(s, id, per, crafts)
    if not (s.make and s.direct) or s.madeFor then return per * crafts end
    local n = (s.direct[id] or 0) * crafts
    for _, m in ipairs(s.make) do
        local made = ceil(crafts * m.per - 1e-6)
        local mm = m.mats or {}
        for j = 1, #mm, 2 do
            if mm[j] == id then n = n + made * mm[j + 1] end
        end
    end
    return n
end

--- Measures a route (see WHAT IS MEASURED). `price` is the one pricer both sides are measured with,
--- `facts` the item table (vendor price, sell price, stack, bop).
local function measure(route, opts, price, facts)
    local steps = route.steps or {}
    local n = #steps
    local m = { crafts = 0, casts = 0, net = 0, plan = 0, list = 0, planned = 0, prereq = 0, unpriced = 0,
                claims = 0, claimWorst = 0, gap = nil, steps = n, madeFirst = 0, makes = 0 }
    local z = route.luckZ or 0
    -- coverage
    local at = opts.from or 1
    for i, s in ipairs(steps) do
        if s.from ~= at then m.gap = m.gap or ("step %d starts at %d, expected %d"):format(i, s.from, at) end
        if not (s.to > s.from) then m.gap = m.gap or ("step %d is empty (%d-%d)"):format(i, s.from, s.to) end
        at = s.to
    end
    local goal = opts.to or 300
    if at ~= goal then
        m.gap = m.gap or ("stops at %d of %d%s"):format(at, goal, route.gapAt and (" (gapAt " .. route.gapAt .. ")") or "")
    end
    m.reached = at
    -- expected crafts, the skill steps first
    local E, sums = {}, {}
    for i, s in ipairs(steps) do
        local att, var, ev, dead = stepSums(s)
        sums[i] = { att, var, ev }
        if dead then m.gap = m.gap or ("step %d (%d-%d) has a rank its recipe gives no skill at"):format(i, s.from, s.to) end
        if not s.madeFor then E[i] = luckCrafts(att, var, ev, 0) end
        -- does the step have the crafts its points take, at the route's own z?
        local need = luckCrafts(att, var, ev, s.luckZ or z)
        if (s.crafts or 0) < need then
            m.claims = m.claims + 1
            if need - (s.crafts or 0) > m.claimWorst then
                m.claimWorst = need - (s.crafts or 0)
                m.claimAt = ("%d-%d spell %d x%d, its points take %d"):format(s.from, s.to, s.spell, s.crafts or 0, need)
            end
        end
        m.planned = m.planned + (s.crafts or 0)
        if s.madeFor then m.madeFirst = m.madeFirst + 1 end
        if s.make then m.makes = m.makes + 1 end
    end
    -- the make-first steps, from the end: what the later steps take ready made, or their own points
    local extra, used = {}, {}
    for i = n, 1, -1 do
        local s = steps[i]
        if s.madeFor then
            local need = 0
            for k = i + 1, n do
                for _, mt in ipairs(steps[k].mats or {}) do
                    if mt.id == s.item and mt.priceSource == "made" then need = need + matCount(steps[k], mt.id, mt.per, E[k]) end
                end
            end
            local qty = max(1, s.qty or 1)
            local forRoute = ceil(max(0, need - (s.madeFor.have or 0)) / qty - 1e-6)
            local own = luckCrafts(sums[i][1], sums[i][2], sums[i][3], 0)
            E[i] = max(forRoute, own)
            extra[i] = (E[i] - forRoute) * qty
            used[i] = min(need, E[i] * qty)
        end
    end
    -- gold and casts
    local eachMade = {}                   -- item made first -> what one costs to make
    for i, s in ipairs(steps) do
        local crafts = E[i]
        m.crafts, m.casts = m.crafts + crafts, m.casts + crafts
        if not s.madeFor then
            for _, mk in ipairs(s.make or {}) do m.casts = m.casts + ceil(crafts * mk.per - 1e-6) end
        end
        local bought, charged = 0, 0      -- to buy; and as the planner charges it (made-first materials too)
        for _, mt in ipairs(s.mats or {}) do
            local units = matCount(s, mt.id, mt.per, crafts)
            if mt.priceSource == "made" then
                charged = charged + units * (eachMade[mt.id] or 0)
            else
                local unit, src, unitCrafts = price(mt.id)
                if not unit or src == "unknown" then
                    m.unpriced = m.unpriced + 1
                else
                    bought, charged = bought + units * unit, charged + units * unit
                    m.list = m.list + (mt.count or 0) * unit
                    if src == "craft" and unitCrafts and unitCrafts > 0 then m.casts = m.casts + ceil(units * unitCrafts - 1e-6) end
                end
            end
        end
        local f = s.item and s.item > 0 and facts[s.item]
        local sell = f and not f[4] and f[2] or 0
        local qty = max(1, s.qty or 1)
        if s.madeFor then
            local each = crafts > 0 and charged / (crafts * qty) or 0
            eachMade[s.item] = each
            m.net = m.net + bought - extra[i] * sell
            m.plan = m.plan + (crafts * qty - used[i]) * each - extra[i] * min(each, sell)
        else
            m.net = m.net + bought - crafts * qty * sell
            m.plan = m.plan + max(0, charged - crafts * qty * sell)
        end
        for _, t in ipairs(s.prereqs or {}) do
            m.prereq = m.prereq + (t.cost or 0)
            if t.spell and not t.buy then m.casts = m.casts + 1 end
        end
    end
    m.net, m.plan, m.list = m.net + m.prereq, m.plan + m.prereq, m.list + m.prereq
    return m
end

-- which recipe each rank is made with (make-first steps too: what the player reads), and how
local function byRank(route)
    local spell, kind = {}, {}
    for _, s in ipairs(route and route.steps or {}) do
        for rank = s.from, s.to - 1 do
            spell[rank] = s.spell
            kind[rank] = s.spell * 4 + (s.make and 1 or 0) + (s.madeFor and 2 or 0)
        end
    end
    return spell, kind
end

local function hash(str)
    local h = 5381
    for i = 1, #str do h = (h * 33 + str:byte(i)) % 4294967296 end
    return ("%08x"):format(h)
end
local function shape(route)
    local parts = {}
    for _, s in ipairs(route.steps or {}) do
        parts[#parts + 1] = ("%d-%d:%d:%s%s"):format(s.from, s.to, s.spell, s.make and "m" or "-", s.madeFor and "f" or "-")
    end
    return hash(table.concat(parts, " "))
end

---------------------------------------------------------------------------------------------- the file
-- one line a case: the case, then the same columns for old and for new
local CASE = { "prof", "env", "from", "to", "hour", "luck", "prev" }
local SIDE = { "ok", "net", "plan", "crafts", "casts", "list", "planned", "says", "z", "odds", "ms", "steps",
               "claims", "gap", "ungrounded", "unpriced", "changed", "changedKind", "shape", "short", "fields", "note" }
local function header()
    local cols = {}
    for _, c in ipairs(CASE) do cols[#cols + 1] = c end
    for _, side in ipairs({ "old", "new" }) do
        for _, c in ipairs(SIDE) do cols[#cols + 1] = side .. "." .. c end
    end
    return table.concat(cols, "\t")
end
local function cell(v)
    if v == nil then return "" end
    if type(v) == "number" then
        if v == floor(v) and abs(v) < 1e15 then return ("%d"):format(v) end
        return ("%.4f"):format(v)
    end
    return (tostring(v):gsub("[\t\r\n]", " "))
end

local function readRows(paths)
    local rows = {}
    for _, path in ipairs(paths) do
        local fh = assert(io.open(path, "rb"), "cannot read " .. path)
        local names
        for line in fh:lines() do
            local parts = {}
            for part in (line .. "\t"):gmatch("([^\t]*)\t") do parts[#parts + 1] = part end
            if not names then
                names = parts
            elseif #parts >= #CASE then
                local row = { old = {}, new = {} }
                for i, name in ipairs(names) do
                    local v = parts[i]
                    if v == "" then v = nil end
                    local side, col = name:match("^(%w+)%.(%w+)$")
                    local num = v and tonumber(v)
                    if side then row[side][col] = num or v else row[name] = num or v end
                end
                rows[#rows + 1] = row
            end
        end
        fh:close()
    end
    return rows
end

---------------------------------------------------------------------------------------------- report
local function gold(c) return c and ("%.2fg"):format(c / 10000) or "?" end
local profName = {}

local function flagsOf(row)
    local o, n = row.old, row.new
    local out = {}
    if n.ok ~= 1 then out[#out + 1] = "ERROR" end
    if n.ok == 1 then
        if o.ok == 1 and n.net and o.net and n.net > o.net * 1.0005 + 1 and n.crafts > o.crafts then out[#out + 1] = "WORSE" end
        if o.ok == 1 and n.plan and o.plan and n.plan > o.plan * 1.0005 + 1 and n.casts > o.casts then out[#out + 1] = "WORSEPLAN" end
        if (n.claims or 0) > 0 then out[#out + 1] = "CLAIM" end
        if n.gap then out[#out + 1] = "GAP" end
        if (n.ungrounded or 0) > 0 then out[#out + 1] = "UNGROUNDED" end
        if n.fields then out[#out + 1] = "FIELDS" end
    end
    return out
end

local function report(rows, verbose)
    print(("%d cases"):format(#rows))
    if #rows == 0 then return end
    -- totals
    local function total(filter)
        local t = { n = 0, old = {}, new = {} }
        for _, side in ipairs({ "old", "new" }) do
            t[side] = { ok = 0, net = 0, plan = 0, crafts = 0, casts = 0, list = 0, planned = 0, ms = 0, zmax = -huge, zsum = 0,
                        claims = 0, gap = 0, ungrounded = 0, short = 0, unpriced = 0 }
        end
        for _, row in ipairs(rows) do
            if not filter or filter(row) then
                t.n = t.n + 1
                -- gold and crafts only where both planned the case, so the sums are of the same cases
                local both = row.old.ok == 1 and row.new.ok == 1
                for _, side in ipairs({ "old", "new" }) do
                    local r, s = row[side], t[side]
                    if r.ok == 1 then
                        s.ok = s.ok + 1
                        if both then
                            s.net, s.plan, s.crafts, s.casts = s.net + r.net, s.plan + r.plan, s.crafts + r.crafts, s.casts + r.casts
                            s.list, s.planned = s.list + r.list, s.planned + r.planned
                        end
                        s.ms = s.ms + (r.ms or 0)
                        s.zsum = s.zsum + (r.z or 0)
                        if (r.z or 0) > s.zmax then s.zmax = r.z or 0 end
                        if (r.claims or 0) > 0 then s.claims = s.claims + 1 end
                        if r.gap then s.gap = s.gap + 1 end
                        if (r.ungrounded or 0) > 0 then s.ungrounded = s.ungrounded + 1 end
                        if r.short == 1 then s.short = s.short + 1 end
                        if (r.unpriced or 0) > 0 then s.unpriced = s.unpriced + 1 end
                    end
                end
            end
        end
        return t
    end
    local function line(label, t)
        if t.n == 0 then return end
        for _, side in ipairs({ "old", "new" }) do
            local s = t[side]
            print(("%-34s %-3s %6d ok %11s net %11s plan %9d crafts %9d casts | list %11s %9d planned | z max %5.2f mean %5.2f | %8.1f s | claim %d gap %d ungr %d short %d")
                :format(side == "old" and label or "", side, s.ok, gold(s.net), gold(s.plan), s.crafts, s.casts, gold(s.list),
                        s.planned, s.zmax, s.ok > 0 and s.zsum / s.ok or 0, s.ms / 1000, s.claims, s.gap, s.ungrounded, s.short))
        end
        local o, n = t.old, t.new
        if o.net ~= 0 and o.crafts ~= 0 then
            print(("%-34s new/old: net %+.1f%%  plan %+.1f%%  crafts %+.1f%%  casts %+.1f%%  list %+.1f%%  planned crafts %+.1f%%  time x%.2f")
                :format("", 100 * (n.net / o.net - 1), 100 * (n.plan / o.plan - 1), 100 * (n.crafts / o.crafts - 1),
                        100 * (n.casts / o.casts - 1), 100 * (n.list / o.list - 1), 100 * (n.planned / o.planned - 1),
                        o.ms > 0 and n.ms / o.ms or 0))
        end
    end
    print("")
    print("TOTALS (expected net / plan gold with prerequisites, expected crafts and casts: measured here for both; list, planned, z: the route's own)")
    line("all cases", total())
    for _, luck in ipairs(LUCKS) do
        line("luck " .. luck, total(function(r) return r.luck == luck end))
    end
    for _, env in ipairs({ "plain", "game" }) do
        line("options " .. env, total(function(r) return r.env == env end))
    end
    for _, prev in ipairs({ 0, 1 }) do
        line(prev == 1 and "remembering the hour before" or "no memory", total(function(r) return r.prev == prev end))
    end
    line("1-300, average, plain, no memory", total(function(r)
        return r.from == 1 and r.to == 300 and r.luck == "average" and r.env == "plain" and r.prev == 0 end))
    line("1-300, average, game, no memory", total(function(r)
        return r.from == 1 and r.to == 300 and r.luck == "average" and r.env == "game" and r.prev == 0 end))
    local profs, seen = {}, {}
    for _, row in ipairs(rows) do
        if not seen[row.prof] then seen[row.prof] = true profs[#profs + 1] = row.prof end
    end
    table.sort(profs)
    for _, prof in ipairs(profs) do
        line(("%s (average, no memory)"):format(profName[prof] or tostring(prof)), total(function(r)
            return r.prof == prof and r.luck == "average" and r.prev == 0 end))
    end
    -- who wins, case by case
    print("")
    print("CASE BY CASE (expected net gold and expected crafts, new against old; a tie is within 0.05% + 1c)")
    local tally = {}
    for _, row in ipairs(rows) do
        local o, n = row.old, row.new
        if o.ok == 1 and n.ok == 1 then
            local g = (n.net > o.net * 1.0005 + 1) and "dearer" or (n.net < o.net * 0.9995 - 1) and "cheaper" or "same gold"
            local c = (n.crafts > o.crafts) and "more crafts" or (n.crafts < o.crafts) and "fewer crafts" or "same crafts"
            tally[g .. ", " .. c] = (tally[g .. ", " .. c] or 0) + 1
        end
    end
    local keys = {}
    for k in pairs(tally) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do print(("  %-28s %6d"):format(k, tally[k])) end
    -- flags
    print("")
    print("FLAGS (new solver)")
    local byFlag, order = {}, { "ERROR", "WORSE", "WORSEPLAN", "CLAIM", "GAP", "UNGROUNDED", "FIELDS" }
    for _, row in ipairs(rows) do
        for _, f in ipairs(flagsOf(row)) do
            byFlag[f] = byFlag[f] or {}
            byFlag[f][#byFlag[f] + 1] = row
        end
    end
    local function caseText(row)
        return ("%-14s %-5s %3d-%3d hour %2d %-7s %s"):format(profName[row.prof] or row.prof, row.env, row.from, row.to,
            row.hour, row.luck, row.prev == 1 and "memory" or "fresh ")
    end
    for _, f in ipairs(order) do
        local list = byFlag[f] or {}
        print(("  %-10s %d cases"):format(f, #list))
        if f == "WORSE" or f == "WORSEPLAN" then
            -- the worst first
            local key = f == "WORSE" and "net" or "plan"
            table.sort(list, function(a, b) return (a.new[key] - a.old[key]) > (b.new[key] - b.old[key]) end)
        end
        -- by profession and options, so the pattern shows
        local groups, gkeys = {}, {}
        for _, row in ipairs(list) do
            local k = (profName[row.prof] or row.prof) .. " " .. row.env
            if not groups[k] then groups[k] = 0 gkeys[#gkeys + 1] = k end
            groups[k] = groups[k] + 1
        end
        table.sort(gkeys)
        for _, k in ipairs(gkeys) do print(("      %-28s %d"):format(k, groups[k])) end
        for i, row in ipairs(list) do
            if i > (verbose and huge or 12) then print(("      ... and %d more (v=1 lists all)"):format(#list - i + 1)) break end
            local o, n = row.old, row.new
            print(("    %s | old %s net %s plan %d crafts %d casts | new %s net %s plan %d crafts %d casts%s%s%s"):format(caseText(row),
                gold(o.net), gold(o.plan), o.crafts or -1, o.casts or -1, gold(n.net), gold(n.plan), n.crafts or -1, n.casts or -1,
                n.gap and (" | gap: " .. n.gap) or "", n.fields and (" | fields: " .. n.fields) or "",
                n.note and (" | " .. n.note) or ""))
        end
    end
    print("")
    print("THE SAME FLAGS ON THE OLD SOLVER (for comparison)")
    local oc = { error = 0, claims = 0, gap = 0, ungrounded = 0 }
    for _, row in ipairs(rows) do
        local o = row.old
        if o.ok ~= 1 then oc.error = oc.error + 1 else
            if (o.claims or 0) > 0 then oc.claims = oc.claims + 1 end
            if o.gap then oc.gap = oc.gap + 1 end
            if (o.ungrounded or 0) > 0 then oc.ungrounded = oc.ungrounded + 1 end
        end
    end
    print(("  ERROR %d  CLAIM %d  GAP %d  UNGROUNDED %d"):format(oc.error, oc.claims, oc.gap, oc.ungrounded))
    -- luck changes the counts, never the steps
    print("")
    print("LUCK AND THE STEPS (cases whose steps under good or bad luck differ from average's)")
    local shapes = {}
    for _, row in ipairs(rows) do
        local k = table.concat({ row.prof, row.env, row.from, row.to, row.hour, row.prev }, "|")
        shapes[k] = shapes[k] or {}
        shapes[k][row.luck] = row
    end
    for _, side in ipairs({ "old", "new" }) do
        local differ, of = 0, 0
        for _, set in pairs(shapes) do
            local avg = set.average
            for _, luck in ipairs({ "good", "bad" }) do
                local other = set[luck]
                if avg and other and avg[side].ok == 1 and other[side].ok == 1 then
                    of = of + 1
                    if avg[side].shape ~= other[side].shape then differ = differ + 1 end
                end
            end
        end
        print(("  %s: %d of %d"):format(side, differ, of))
    end
    -- stability
    print("")
    print("STABILITY (share of skill points whose recipe differs from the hour before; hours 2..23)")
    local function stab(filter)
        local t = { old = { 0, 0, 0 }, new = { 0, 0, 0 } }
        for _, row in ipairs(rows) do
            if row.hour > 1 and (not filter or filter(row)) then
                for _, side in ipairs({ "old", "new" }) do
                    local r = row[side]
                    if r.ok == 1 and r.changed then
                        t[side][1] = t[side][1] + r.changed
                        t[side][2] = t[side][2] + (r.changedKind or r.changed)
                        t[side][3] = t[side][3] + (row.to - row.from)
                    end
                end
            end
        end
        return t
    end
    local function stabLine(label, t)
        local function pc(x, of) return of > 0 and ("%5.2f%%"):format(100 * x / of) or "    - " end
        print(("  %-44s old %s (%s with how it is made)   new %s (%s)   over %d skill points"):format(label,
            pc(t.old[1], t.old[3]), pc(t.old[2], t.old[3]), pc(t.new[1], t.new[3]), pc(t.new[2], t.new[3]), t.new[3]))
    end
    for _, prev in ipairs({ 1, 0 }) do
        local what = prev == 1 and "remembering" or "no memory "
        stabLine(what .. ", every case", stab(function(r) return r.prev == prev end))
        stabLine(what .. ", average luck", stab(function(r) return r.prev == prev and r.luck == "average" end))
        for _, env in ipairs({ "plain", "game" }) do
            stabLine(what .. ", average, " .. env .. ", 1-300",
                stab(function(r) return r.prev == prev and r.luck == "average" and r.env == env and r.from == 1 and r.to == 300 end))
        end
        for _, prof in ipairs(profs) do
            stabLine(what .. ", average, " .. (profName[prof] or prof),
                stab(function(r) return r.prev == prev and r.luck == "average" and r.prof == prof end))
        end
    end
end

---------------------------------------------------------------------------------------------- run
local function names(side)
    for _, prof in ipairs(PROFS) do
        local d = side.SW.plain.Data.professions[prof]
        profName[prof] = d and d[1] or tostring(prof)
    end
end

local function run()
    local out = cfg.out or "tests/out/solver_compare.tsv"
    local old, new = loadSide(cfg.old or OLD_ROOT_DEFAULT), loadSide(cfg.new or NEW_ROOT_DEFAULT)
    names(new)
    local sides = { old = old, new = new }
    local hourly = dofile("tests/prices/hourly.lua")
    local profs = numList(cfg.profs, PROFS)
    local envs = strList(cfg.envs, { "plain", "game" })
    local lucks = strList(cfg.lucks, LUCKS)
    local hours = numList(cfg.hours, nil)
    if not hours then
        hours = {}
        for h = 1, #hourly do hours[#hours + 1] = h end
    end
    local starts, targets = numList(cfg.starts, { 1, 75, 150, 225, 260 }), numList(cfg.targets, { 225, 275, 300 })
    local prevs = numList(cfg.prev, { 0, 1 })
    local fh = assert(io.open(out, "wb"))
    fh:write(header(), "\n")
    local done, t0 = 0, os.clock()
    for _, prof in ipairs(profs) do
        for _, env in ipairs(envs) do
            for _, from in ipairs(starts) do
                for _, to in ipairs(targets) do
                    if from < to then
                        for _, luck in ipairs(lucks) do
                            for _, prev in ipairs(prevs) do
                                -- one chain an hour after another: each side remembers its own last route
                                local last = { old = nil, new = nil }
                                local lastRank = { old = nil, new = nil }
                                for _, hour in ipairs(hours) do
                                    local prices = hourly[hour][2]
                                    local row, col = { prof, env, from, to, hour, luck, prev }, #CASE
                                    -- the one pricer both are measured with: the new solver's
                                    local measureOpts = optsFor(new, env, prof, prices, from, to)
                                    local price = new.SW[env].Solver.NewPricer(prof, measureOpts)
                                    local facts = new.SW[env].Data.items
                                    for _, sideName in ipairs({ "old", "new" }) do
                                        local side = sides[sideName]
                                        local SW = side.SW[env]
                                        local opts = optsFor(side, env, prof, prices, from, to, prev == 1 and last[sideName] or nil)
                                        settings.luck = luck
                                        local c0 = os.clock()
                                        local ok, route = pcall(SW.Solver.Solve, prof, opts)
                                        local ms = (os.clock() - c0) * 1000
                                        local r = { ms = ms }
                                        if ok and route and route.steps then
                                            local m = measure(route, opts, price, facts)
                                            r.ok, r.net, r.plan, r.crafts, r.casts, r.list = 1, m.net, m.plan, m.crafts, m.casts, m.list
                                            r.planned, r.says, r.z, r.odds, r.steps = m.planned, route.cost, route.luckZ, route.listOdds, m.steps
                                            r.claims, r.gap, r.unpriced = m.claims, m.gap, m.unpriced
                                            r.note = m.claimAt
                                            local okU, bad = pcall(SW.Solver.Ungrounded, prof, route, opts)
                                            r.ungrounded = okU and #bad or -1
                                            r.shape = shape(route)
                                            r.short = route.luckShort and 1 or 0
                                            local spell, kind = byRank(route)
                                            if lastRank[sideName] then
                                                local ch, chk = 0, 0
                                                for rank = from, to - 1 do
                                                    if spell[rank] ~= lastRank[sideName][1][rank] then ch = ch + 1 end
                                                    if kind[rank] ~= lastRank[sideName][2][rank] then chk = chk + 1 end
                                                end
                                                r.changed, r.changedKind = ch, chk
                                            end
                                            lastRank[sideName] = { spell, kind }
                                            last[sideName] = remember(route)
                                            if sideName == "new" then
                                                -- the route's own expected figures against the ones measured here
                                                local off = {}
                                                local function cmp(name, says, measured, tol)
                                                    if says == nil then off[#off + 1] = name .. " missing"
                                                    elseif abs(says - measured) > tol * max(1, abs(measured)) + 1 then
                                                        off[#off + 1] = ("%s says %.0f, measured %.0f"):format(name, says, measured)
                                                    end
                                                end
                                                cmp("expectedCrafts", route.expectedCrafts, m.crafts, 0)
                                                cmp("expectedCasts", route.expectedCasts, m.casts, 0)
                                                if m.unpriced == 0 and route.cost then
                                                    cmp("expectedCost", route.expectedCost, m.plan, 0.01)
                                                    cmp("gold", route.gold, m.net, 0.01)
                                                end
                                                if #off > 0 then r.fields = table.concat(off, "; ") end
                                            end
                                        else
                                            r.ok = 0
                                            r.note = ok and "no route" or tostring(route)
                                            last[sideName], lastRank[sideName] = nil, nil
                                        end
                                        for _, c in ipairs(SIDE) do
                                            col = col + 1
                                            row[col] = r[c]          -- (nil stays a hole: an empty cell)
                                        end
                                    end
                                    local cells = {}
                                    for i = 1, #CASE + 2 * #SIDE do cells[i] = cell(row[i]) end
                                    fh:write(table.concat(cells, "\t"), "\n")
                                    done = done + 1
                                end
                                fh:flush()
                            end
                        end
                    end
                end
            end
            io.stderr:write(("%s %s done: %d cases, %.0f s\n"):format(profName[prof], env, done, os.clock() - t0))
        end
    end
    fh:close()
    print(("wrote %s: %d cases in %.0f s"):format(out, done, os.clock() - t0))
    report(readRows({ out }), cfg.v == "1")
end

---------------------------------------------------------------------------------------------- play
-- The routes on the latest prices, played craft by craft by tests/sim.lua's player.
local function play()
    local Sim = dofile("tests/sim.lua")
    local which = cfg.which or "new"
    local runs = tonumber(cfg.runs) or 2000
    local from, to = tonumber(cfg.from) or 1, tonumber(cfg.to) or 300
    local behind = cfg.behind or "grind"
    local prices = assert(loadfile(cfg.prices or "tests/prices/latest.lua"))()
    local sidesToPlay = {}
    if which == "old" or which == "both" then sidesToPlay[#sidesToPlay + 1] = { "old", loadSide(cfg.old or OLD_ROOT_DEFAULT) } end
    if which == "new" or which == "both" then sidesToPlay[#sidesToPlay + 1] = { "new", loadSide(cfg.new or NEW_ROOT_DEFAULT) } end
    names(sidesToPlay[1][2])
    local promise = { good = 90, average = 50, bad = 10 }
    print(("Played craft by craft: %d runs a route, skill %d-%d, %s, behind=%s"):format(runs, from, to,
        cfg.prices or "tests/prices/latest.lua", behind))
    print("short: runs that needed more of some line of the shopping list than it has (the setting allows: good 90%, average 50%, bad 10%)")
    for _, sp in ipairs(sidesToPlay) do
        local sideName, side = sp[1], sp[2]
        for _, env in ipairs(strList(cfg.envs, { "plain", "game" })) do
            for _, luck in ipairs(strList(cfg.lucks, { "average", "bad", "good" })) do
                print("")
                print(("%s solver, %s options, luck %s (allows %d%% short)"):format(sideName, env, luck, promise[luck]))
                print("  profession        z   says  short% | planned  expects  played  (exp-played) | exp.casts  played | exp.gold    played     list   list lasts | steps behind")
                local T = { planned = 0, exp = 0, crafts = 0, ecasts = 0, casts = 0, egold = 0, net = 0, list = 0 }
                for _, prof in ipairs(numList(cfg.profs, PROFS)) do
                    settings.luck = luck
                    local SW = side.SW[env]
                    local opts = optsFor(side, env, prof, prices, from, to)
                    local okS, route = pcall(SW.Solver.Solve, prof, opts)
                    if not (okS and route and route.steps and #route.steps > 0) then
                        print(("  %-14s no route: %s"):format(profName[prof], tostring(route)))
                    else
                        local m = measure(route, opts, SW.Solver.NewPricer(prof, opts), SW.Data.items)
                        local okP, res = pcall(Sim.simulate, SW, prof, route, opts, { runs = runs, seed = tonumber(cfg.seed) or 1, behind = behind })
                        if not okP then
                            print(("  %-14s the player failed: %s"):format(profName[prof], tostring(res)))
                        else
                            local behindSteps = 0
                            for _, s in ipairs(res.steps) do if s.behind > 0.005 then behindSteps = behindSteps + 1 end end
                            local exp = route.expectedCrafts or m.crafts
                            local ecasts = route.expectedCasts or m.casts
                            local egold = route.gold or m.net
                            print(("  %-14s %5.2f %5.1f%% %5.1f%% | %7d %8d %7.1f  (%+5.1f%%) | %9d %7.1f | %9s %9s %9s  %5.1f%% | %d"):format(
                                profName[prof], route.luckZ or 0, 100 * (1 - (route.listOdds or 0)), 100 * res.short.rate,
                                route.crafts, exp, res.crafts.mean, 100 * (exp / res.crafts.mean - 1),
                                ecasts, res.casts.mean, gold(egold), gold(res.net.mean), gold(res.plan.list),
                                100 * (1 - res.short.rate), behindSteps))
                            T.planned, T.exp, T.crafts = T.planned + route.crafts, T.exp + exp, T.crafts + res.crafts.mean
                            T.ecasts, T.casts, T.egold, T.net = T.ecasts + ecasts, T.casts + res.casts.mean, T.egold + egold, T.net + res.net.mean
                            T.list = T.list + (res.plan.list or 0)
                        end
                    end
                end
                print(("  %-14s                    | %7d %8d %7.1f  (%+5.1f%%) | %9d %7.1f | %9s %9s %9s"):format("TOTAL",
                    T.planned, T.exp, T.crafts, T.crafts > 0 and 100 * (T.exp / T.crafts - 1) or 0, T.ecasts, T.casts,
                    gold(T.egold), gold(T.net), gold(T.list)))
            end
        end
    end
end

---------------------------------------------------------------------------------------------- main
if mode == "run" then
    run()
elseif mode == "report" then
    assert(#files > 0, "report: which file(s)?")
    names(loadSide(cfg.new or NEW_ROOT_DEFAULT))
    report(readRows(files), cfg.v == "1")
elseif mode == "play" then
    play()
else
    print("usage: lua5.1 tests/solver_compare.lua run|report|play ...   (see the top of the file)")
    os.exit(1)
end
