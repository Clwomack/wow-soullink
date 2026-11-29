-- Reference optimiser, part 3: the OPTIMISATION. Independent of Solver.SolveOnce: it shares the rules and the
-- unit prices (tests/reference_model.lua), not one line of the planning.
--
-- THE PROBLEM. State = skill rank. At rank s the route picks an option o (a recipe, possibly making some of
-- its intermediates on the way); leaving the rank costs  cost_o(s) = (gold_o + L * crafts_o) / p_o(s)  in
-- expectation, exactly (a geometric number of crafts). Some options need something paid once - a recipe item,
-- a tool, a workstation ("resources"). Minimise  sum of what is paid once + sum over ranks.
--
-- EXACT METHOD. With the set of resources fixed it is a shortest path over ranks (a backward DP; with every
-- recipe giving one point a craft, as all 2,163 shipped recipes do, simply the cheapest allowed option at
-- each rank). The choice of resources is settled by branch and bound over them - in / out / undecided - with
-- the undecided ones free as the lower bound, tightened by the facility-location bounds below. Unlike a DP
-- over one-stretch segments this is exact even when a bought recipe is best used in two stretches.
local O = {}

local max, min, huge = math.max, math.min, math.huge

--- The cheapest route through `tab` (tab[s] = options sorted by cost; option = { c, cost, res, ... }).
--- Returns { value, picks = { [rank] = option }, open = { [resource id] = true }, nodes, proven }.
function O.solveFL(model, tab, cfg)
    cfg = cfg or {}
    local from, to = model.from, model.to
    local resList = model.resList
    local nres = #resList
    local status = {}                      -- by resource number: 0 undecided, 1 in, -1 out
    for i = 1, nres do status[i] = 0 end
    local separable = true
    for s = from, to - 1 do
        for _, o in ipairs(tab[s] or {}) do
            if o.c.ups ~= 1 then separable = false end
        end
    end

    local function okFree(o)
        local res = o.res
        for i = 1, #res do if status[res[i].n] < 0 then return false end end
        return true
    end
    local function okIn(o)
        local res = o.res
        for i = 1, #res do if status[res[i].n] < 1 then return false end end
        return true
    end

    -- the shortest path with the options `ok` allows: value, and the option at every rank it visits
    local function path(ok)
        if separable then
            local sum, picks = 0, {}
            for s = from, to - 1 do
                local row, pick = tab[s], nil
                for i = 1, #row do
                    if ok(row[i]) then pick = row[i] break end
                end
                if not pick then return huge, picks, s end
                sum = sum + pick.cost
                picks[s] = pick
            end
            return sum, picks
        end
        local V, at = { [to] = 0 }, {}
        for s = to - 1, from, -1 do
            local best, bo = huge, nil
            local row = tab[s]
            for i = 1, #row do
                local o = row[i]
                if ok(o) then
                    local v = o.cost + V[min(s + o.c.ups, to)]
                    if v < best then best, bo = v, o end
                end
            end
            V[s], at[s] = best, bo
        end
        local picks, s = {}, from
        while s < to do
            local o = at[s]
            if not o then return huge, picks, s end
            picks[s] = o
            s = min(s + o.c.ups, to)
        end
        return V[from], picks
    end

    local best = { value = huge }
    local nodes, limit, proven = 0, cfg.nodeLimit or 200000, true

    local function inCost()
        local sum = 0
        for i = 1, nres do if status[i] == 1 then sum = sum + resList[i].cost end end
        return sum
    end

    local function record(value, picks)
        if value < best.value - 1e-9 then
            local open = {}
            for _, o in pairs(picks) do
                for _, r in ipairs(o.res) do open[r.id] = true end
            end
            best = { value = value, picks = picks, open = open }
        end
    end

    local function visit()
        nodes = nodes + 1
        if nodes > limit then proven = false return end
        local changed = true
        local vFree, pFree, vIn, pIn, bmin, bmax, anyComplex
        while changed do
            changed = false
            vFree, pFree = path(okFree)
            if vFree == huge then return end                     -- nothing can raise skill somewhere
            local fixed = inCost()
            if fixed + vFree >= best.value - 1e-9 then return end
            vIn, pIn = path(okIn)
            -- a feasible route: only what is decided in
            if vIn < huge then record(fixed + vIn, pIn) end
            -- another: everything undecided the free route uses, paid for
            do
                local extra, seen = 0, {}
                for _, o in pairs(pFree) do
                    for _, r in ipairs(o.res) do
                        if status[r.n] == 0 and not seen[r.n] then seen[r.n] = true extra = extra + r.cost end
                    end
                end
                record(fixed + extra + vFree, pFree)
                if extra == 0 then return end                    -- the free route is feasible: this node is solved
            end
            -- undecided tools and stations go first: an option needing one AND a recipe is not a plain
            -- facility, and the bounds below assume one undecided resource per option
            anyComplex = false
            for i = 1, nres do
                if status[i] == 0 and resList[i].kind ~= "recipe" then anyComplex = true break end
            end
            bmin, bmax = {}, {}
            if separable and not anyComplex then
                -- b_min: what resource i saves with every other undecided one open (the least it can save)
                -- b_max: what it saves with every other undecided one closed (the most it can save)
                for s = from, to - 1 do
                    local row, o = tab[s], pFree[s]
                    local n = nil
                    for _, r in ipairs(o.res) do if status[r.n] == 0 then n = r.n end end
                    if n then
                        local alt = huge
                        for i = 1, #row do
                            local x = row[i]
                            if okFree(x) then
                                local uses = false
                                for _, r in ipairs(x.res) do if r.n == n then uses = true end end
                                if not uses then alt = x.cost break end
                            end
                        end
                        bmin[n] = (bmin[n] or 0) + (alt - o.cost)
                    end
                    local base = pIn[s] and pIn[s].cost or huge
                    -- the best option of each undecided resource at this rank (first in sorted order)
                    local seen = {}
                    for i = 1, #row do
                        local x = row[i]
                        if x.cost >= base then break end
                        local m, ok = nil, true
                        for _, r in ipairs(x.res) do
                            if status[r.n] < 0 then ok = false
                            elseif status[r.n] == 0 then m = r.n end
                        end
                        if ok and m and not seen[m] then
                            seen[m] = true
                            bmax[m] = (bmax[m] or 0) + (base - x.cost)
                        end
                    end
                end
                for i = 1, nres do
                    if status[i] == 0 then
                        local cost = resList[i].cost
                        if (bmax[i] or 0) <= cost then
                            status[i] = -1 changed = true           -- can never pay for itself here
                        elseif (bmin[i] or 0) >= cost then
                            status[i] = 1 changed = true            -- pays for itself whatever else is open
                        end
                    end
                end
            end
        end
        local fixed = inCost()
        local lb = fixed + vFree
        if separable and not anyComplex then
            for i = 1, nres do
                if status[i] == 0 then lb = lb + min(resList[i].cost, bmin[i] or 0) end
            end
        end
        if lb >= best.value - 1e-9 then return end
        -- branch
        local pick, score = nil, -huge
        for i = 1, nres do
            if status[i] == 0 then
                local sc
                if resList[i].kind ~= "recipe" then sc = 1e18 - i
                else sc = (bmax[i] or 0) - resList[i].cost end
                -- only resources the free route uses matter when the bounds are off
                if sc > score then pick, score = i, sc end
            end
        end
        if not pick then return end
        local saved = {}
        for i = 1, nres do saved[i] = status[i] end
        status[pick] = 1
        visit()
        for i = 1, nres do status[i] = saved[i] end
        status[pick] = -1
        visit()
        for i = 1, nres do status[i] = saved[i] end
    end

    visit()
    best.nodes, best.proven = nodes, proven
    return best
end

--- Per-rank options without intermediates' skill: every candidate that can be crafted at s, its materials
--- bought or made at the reference's unit prices.
--- cfg.objective  "floor" (as the solver counts gold: never under nothing a craft) or "net"
--- cfg.decide     optional function(c, s, p, cost) -> cost used to DECIDE (the shipped penalties, for ablation)
function O.optionsPlain(model, cfg)
    cfg = cfg or {}
    local L, tab = model.L, {}
    local net = cfg.objective == "net"
    for s = model.from, model.to - 1 do
        local row = {}
        for _, c in ipairs(model.cands) do
            if model.avail(c, s) and not (cfg.exclude and cfg.exclude(c, s)) then
                local p = model.chance(c, s)
                local g, k, unpriced = model.matCost(c, s, cfg.rule or "ref")
                local each
                if unpriced > 0 then
                    each = 1e9 * (1 + k)            -- Solver.lua UNPRICED: a last resort, never ranked on a guess
                else
                    each = (net and (g - c.vend) or max(0, g - c.vend)) + L * (1 + k)
                end
                local cost = each / p
                local o = { c = c, cost = cost, true_ = cost, res = c.res, p = p, unpriced = unpriced > 0 }
                if cfg.decide then o.cost = cfg.decide(c, s, p, cost) end
                row[#row + 1] = o
            end
        end
        table.sort(row, function(a, b)
            if a.cost ~= b.cost then return a.cost < b.cost end
            return a.c.spell < b.c.spell
        end)
        tab[s] = row
    end
    return tab
end

--- picks (rank -> option) as evaluator cells
function O.cells(picks)
    local cells = {}
    for s, o in pairs(picks) do
        cells[s] = o.parts or { { c = o.c, w = 1, onway = o.onway } }
    end
    return cells
end

return O
