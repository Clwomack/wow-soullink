-- Reference optimiser, part 3: the OPTIMISATION. Independent of Solver.SolveOnce: it shares the rules and the
-- unit prices (tests/reference_model.lua), not one line of the planning.
--
-- THE PROBLEM. State = skill rank. At rank s the route picks an option o (a recipe, possibly making some of
-- its intermediates on the way); leaving the rank costs  cost_o(s) = (gold_o + L * crafts_o) / p_o(s)  in
-- expectation, exactly (a geometric number of crafts). Some options need something paid once - a recipe item,
-- a tool, a workstation ("resources"). Minimise  sum of what is paid once + sum over ranks.
--
-- EXACT METHOD (O.solveFL). With the set of resources fixed it is a shortest path over ranks (a backward DP;
-- with every recipe giving one point a craft, as all 2,163 shipped recipes do, simply the cheapest allowed
-- option at each rank). The choice of resources is an uncapacitated facility location problem - resources
-- are facilities, ranks are clients - settled by branch and bound: in / out / undecided, bounded by dual
-- ascent (Erlenkotter 1978) and the usual "can never pay / always pays" reductions. Unlike a DP over
-- one-stretch segments this is exact even when a bought recipe is best used in two separate stretches.
--
-- INTERMEDIATES (O.stock*). What the profession makes for itself couples the ranks: a bolt made at 205 for
-- skill is a bolt a robe at 270 does not have to pay for. That is a linear programme over "how many crafts
-- of what at which rank"; it is solved by pricing the stock (a Lagrange multiplier per intermediate), which
-- leaves a problem of the first kind for each price. Every price gives a LOWER BOUND on the best route; the
-- routes it suggests, costed by the evaluator, give an upper bound. Both are reported.
local O = {}

local max, min, huge = math.max, math.min, math.huge

--- The cheapest route through `tab` (tab[s] = options sorted by cost; option = { c, cost, res, ... }).
--- Returns { value, picks = { [rank] = option }, open = { [resource id] = true }, nodes, proven, bound }.
--- cfg.fixed = { [resource id] = true }: only these resources may be used, and no search is made.
function O.solveFL(model, tab, cfg)
    cfg = cfg or {}
    local from, to = model.from, model.to
    local resList = model.resList
    local nres = #resList
    local status = {}                      -- by resource number: 0 undecided, 1 in, -1 out
    for i = 1, nres do status[i] = 0 end
    if cfg.fixed then
        for i = 1, nres do status[i] = cfg.fixed[resList[i].id] and 1 or -1 end
    end
    local separable = true
    for s = from, to - 1 do
        local row = tab[s]
        for i = 1, #row do
            if row[i].c.ups ~= 1 then separable = false end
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
    local nodes, limit, proven = 0, cfg.nodeLimit or 100000, true

    local function inCost()
        local sum = 0
        for i = 1, nres do if status[i] == 1 then sum = sum + resList[i].cost end end
        return sum
    end

    -- a feasible route: exactly these picks, paying for every resource they use
    local function record(picks, sumCost)
        local open, extra = {}, 0
        for _, o in pairs(picks) do
            for _, r in ipairs(o.res) do
                if not open[r.id] then open[r.id] = true extra = extra + r.cost end
            end
        end
        local value = sumCost + extra
        if value < best.value - 1e-9 then best = { value = value, picks = picks, open = open } end
        return value
    end

    if cfg.fixed then
        local v, picks, stuck = path(okIn)
        if v == huge then return { value = huge, stuckAt = stuck, nodes = 0, proven = true } end
        record(picks, v)
        best.nodes, best.proven, best.bound = 0, true, best.value
        return best
    end

    local rootBound

    local function visit(depth)
        nodes = nodes + 1
        if nodes > limit then proven = false return end
        local fixed, vFree, pFree, vIn, pIn, anyComplex
        local bmin, bmax = {}, {}
        local changed = true
        while changed do
            changed = false
            vFree, pFree = path(okFree)
            if vFree == huge then return end                     -- nothing can raise skill somewhere
            fixed = inCost()
            if fixed + vFree >= best.value - 1e-9 then return end
            vIn, pIn = path(okIn)
            if vIn < huge then record(pIn, vIn) end
            local usesFree = false
            for _, o in pairs(pFree) do
                for _, r in ipairs(o.res) do if status[r.n] == 0 then usesFree = true end end
            end
            record(pFree, vFree)
            if not usesFree then                                 -- the free route is feasible: node solved
                if depth == 0 then rootBound = fixed + vFree end
                return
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
        local lb = fixed + vFree
        local pick, score = nil, -huge
        if separable and not anyComplex then
            -- DUAL ASCENT. v[s] is what rank s can be made to pay; an undecided resource may collect no more
            -- than its price from the ranks it would serve. The sum of v is a lower bound.
            local v, cap, levels, tight, slack = {}, {}, {}, {}, {}
            for i = 1, nres do if status[i] == 0 then slack[i] = resList[i].cost end end
            for s = from, to - 1 do
                local row, lv, seen = tab[s], {}, {}
                local c = huge
                for i = 1, #row do
                    local x = row[i]
                    local m, ok = nil, true
                    for _, r in ipairs(x.res) do
                        if status[r.n] < 0 then ok = false break
                        elseif status[r.n] == 0 then m = r.n end
                    end
                    if ok then
                        if not m then c = x.cost break end
                        if not seen[m] then seen[m] = true lv[#lv + 1] = { x.cost, m } end
                    end
                end
                cap[s], levels[s] = c, lv
                v[s] = lv[1] and lv[1][1] or c
                local t = 0
                while lv[t + 1] and lv[t + 1][1] <= v[s] do t = t + 1 end
                tight[s] = t
            end
            local improved = true
            while improved do
                improved = false
                for s = from, to - 1 do
                    if v[s] < cap[s] then
                        local lv, t = levels[s], tight[s]
                        local nxt = lv[t + 1] and lv[t + 1][1] or cap[s]
                        local d = nxt - v[s]
                        for j = 1, t do
                            local sl = slack[lv[j][2]]
                            if sl < d then d = sl end
                        end
                        if d > 1e-9 then
                            v[s] = v[s] + d
                            for j = 1, t do slack[lv[j][2]] = slack[lv[j][2]] - d end
                            improved = true
                        end
                        while lv[t + 1] and lv[t + 1][1] <= v[s] + 1e-12 do t = t + 1 end
                        tight[s] = t
                    end
                end
            end
            lb = fixed
            for s = from, to - 1 do lb = lb + v[s] end
            -- a route from the ascent: open what the ranks have paid for in full, then drop what does not pay
            local openK = {}
            for i = 1, nres do if status[i] == 0 and slack[i] <= 1e-7 then openK[i] = true end end
            local function valueWith()
                local sum, picks = 0, {}
                for s = from, to - 1 do
                    local row = tab[s]
                    for i = 1, #row do
                        local x, ok = row[i], true
                        for _, r in ipairs(x.res) do
                            if status[r.n] < 0 or (status[r.n] == 0 and not openK[r.n]) then ok = false break end
                        end
                        if ok then sum = sum + x.cost picks[s] = x break end
                    end
                    if not picks[s] then return huge end
                end
                return record(picks, sum), picks
            end
            local cur = valueWith()
            local again = cur < huge
            while again do
                again = false
                for i in pairs(openK) do
                    openK[i] = nil
                    local vv = valueWith()
                    if vv < cur - 1e-9 then cur, again = vv, true else openK[i] = true end
                end
            end
            for i = 1, nres do
                if status[i] == 0 and slack[i] <= 1e-7 then
                    local sc = resList[i].cost
                    if sc > score then pick, score = i, sc end
                end
            end
        else
            for i = 1, nres do
                if status[i] == 0 then
                    local sc = resList[i].kind ~= "recipe" and (1e18 - i) or resList[i].cost
                    if sc > score then pick, score = i, sc end
                end
            end
        end
        if depth == 0 then rootBound = lb end
        if lb >= best.value - 1e-6 then return end
        if not pick then return end
        local saved = {}
        for i = 1, nres do saved[i] = status[i] end
        status[pick] = 1
        visit(depth + 1)
        for i = 1, nres do status[i] = saved[i] end
        status[pick] = -1
        visit(depth + 1)
        for i = 1, nres do status[i] = saved[i] end
    end

    visit(0)
    best.nodes, best.proven = nodes, proven
    -- proven: the value is the optimum. Otherwise the root bound is all that is certain.
    best.bound = proven and best.value or min(best.value, rootBound or -huge)
    return best
end

local function sortRow(row)
    table.sort(row, function(a, b)
        if a.cost ~= b.cost then return a.cost < b.cost end
        if a.c.spell ~= b.c.spell then return a.c.spell < b.c.spell end
        return (a.tag or 0) < (b.tag or 0)
    end)
end

--- Per-rank options WITHOUT intermediates' skill ("model A"): every candidate that can be crafted at s, its
--- materials bought or made at the reference's unit prices, its product sold to a vendor.
--- cfg.objective  "floor" (as the solver counts gold: never under nothing a craft) or "net"
--- cfg.penalty    function(p) -> factor on the cost used to DECIDE (the shipped chance floor, for REF-25)
--- cfg.rule       unit prices: "ref" (default) or "ship"
function O.optionsPlain(model, cfg)
    cfg = cfg or {}
    local L, tab = model.L, {}
    local net = cfg.objective == "net"
    for s = model.from, model.to - 1 do
        local row = {}
        for _, c in ipairs(model.cands) do
            if model.avail(c, s) then
                local p = model.chance(c, s)
                local g, k, unpriced = model.matCost(c, s, cfg.rule or "ref")
                local each
                if unpriced > 0 then
                    each = 1e9 * (1 + k)            -- Solver.lua UNPRICED: a last resort, never ranked on a guess
                else
                    each = (net and (g - c.vend) or max(0, g - c.vend)) + L * (1 + k)
                end
                local cost = each / p
                local o = { c = c, cost = cost, pure = cost, res = c.res, p = p, unpriced = unpriced > 0 }
                if cfg.penalty then o.cost = cost * cfg.penalty(p, c, s) end
                row[#row + 1] = o
            end
        end
        sortRow(row)
        tab[s] = row
    end
    return tab
end

------------------------------------------------------------------------------------------------ with stock

--- The static part of the options WITH stock ("model B"): for every rank and candidate, each way of having
--- its intermediates - made on the way (while their recipe still gives skill), or taken as given, where
--- "given" is priced later (O.stockPrice): from the route's own stock at the multiplier, or sourced.
function O.stockOptions(model, cfg)
    cfg = cfg or {}
    local Solver, L = model.Solver, model.L
    local tracked, madeBy = model.tracked, model.madeBy
    local rule = cfg.rule or "ref"
    local base = {}
    local items, seenItem = {}, {}
    for s = model.from, model.to - 1 do
        local row = {}
        for _, c in ipairs(model.cands) do
            if model.avail(c, s) then
                local p = model.chance(c, s)
                -- its tracked materials: which could be made on the way here (and give skill doing it)
                local way = {}
                for _, m in ipairs(c.mats) do
                    local mk = tracked[m.id] and madeBy[m.id]
                    if mk and mk ~= c and model.makeable(mk, s, "first") and model.chance(mk, s) > 0 then
                        way[#way + 1] = m
                    end
                end
                local nsub = 2 ^ min(#way, 4)
                for mask = 0, nsub - 1 do
                    local onway, bits = nil, mask
                    for j = 1, min(#way, 4) do
                        if bits % 2 == 1 then onway = onway or {} onway[way[j].id] = true end
                        bits = (bits - bits % 2) / 2
                    end
                    local o = { c = c, res = c.res, tag = mask, onway = onway, gold = 0, k = 1, unpriced = 0,
                                fed = {}, p = p, vend = c.vend }
                    for _, m in ipairs(c.mats) do
                        local mk = madeBy[m.id]
                        if onway and onway[m.id] then
                            local nm = m.per / mk.qty
                            o.p = o.p + nm * model.chance(mk, s) * (mk.ups / c.ups)
                            local g, k, unp = model.matCost(mk, s, rule)
                            o.gold, o.k, o.unpriced = o.gold + nm * g, o.k + nm * (1 + k), o.unpriced + unp
                        else
                            local u, uk, how = model.unit(m.id, s, rule)
                            if how == "unknown" or not u then
                                o.unpriced = o.unpriced + 1
                            else
                                o.gold, o.k = o.gold + m.per * u, o.k + m.per * uk
                                -- could come from stock instead (once its recipe can have been made)
                                if tracked[m.id] and mk and mk ~= c and model.makeable(mk, s, "first") then
                                    o.fed[#o.fed + 1] = { id = m.id, per = m.per, g = u, k = uk }
                                    if not seenItem[m.id] then seenItem[m.id] = true items[#items + 1] = m.id end
                                end
                            end
                        end
                    end
                    -- what it makes can go to stock
                    if c.item > 0 and tracked[c.item] and not c.once and not Solver.GATHERED[c.item] then
                        o.stocks = c.item
                    end
                    row[#row + 1] = o
                end
            end
        end
        base[s] = row
    end
    table.sort(items)
    -- the most a unit of each item can be worth: what a user would otherwise pay for it
    local top = {}
    for s = model.from, model.to - 1 do
        for _, o in ipairs(base[s]) do
            for _, f in ipairs(o.fed) do
                local v = f.g + L * f.k
                if v > (top[f.id] or 0) then top[f.id] = v end
            end
        end
    end
    return { base = base, items = items, top = top, objective = cfg.objective or "floor", penalty = cfg.penalty }
end

--- Price the options at multipliers `lambda` (item -> copper a unit of stock is worth). Each option takes
--- its cheapest form: a material from stock when the multiplier is under what it would otherwise cost, its
--- product to stock when that is worth more than a vendor pays. Fills o.cost (per point), o.useStock /
--- o.toStock (units per point, for the balance) and returns the sorted table.
function O.stockPrice(model, so, lambda)
    local L, net = model.L, so.objective == "net"
    local tab = {}
    for s = model.from, model.to - 1 do
        local row = so.base[s]
        for i = 1, #row do
            local o = row[i]
            if o.unpriced > 0 then
                o.cost, o.pure, o.useStock, o.toStock = 1e9 * o.k / o.p, 1e9 * o.k / o.p, nil, nil
            else
                -- every material fed from stock that is cheaper there
                local gold, k, lam, use = o.gold, o.k, 0, nil
                local k2, lam2 = o.k, 0
                for j = 1, #o.fed do
                    local f = o.fed[j]
                    local l = lambda[f.id] or huge
                    if l < f.g + L * f.k then
                        gold, k, lam = gold - f.per * f.g, k - f.per * f.k, lam + f.per * l
                        use = use or {}
                        use[f.id] = f.per / o.p
                    end
                    if l < L * f.k then k2, lam2 = k2 - f.per * f.k, lam2 + f.per * l end
                end
                -- product to a vendor ...
                local each
                if net then
                    each = gold - o.vend + L * k + lam
                else
                    -- floored: max(V1, V2) is a lower bound on the best mix of fed and bought units, and
                    -- exact whenever the floor does not bind with everything fed (see O.stock* notes)
                    each = max(gold - o.vend + L * k + lam, L * k2 + lam2)
                end
                local toStock
                -- ... or to stock, at the multiplier
                if o.stocks then
                    local l = lambda[o.stocks]
                    if l then
                        local alt = gold + L * k + lam - o.c.qty * l
                        if alt < each then each, toStock = alt, o.c.qty / o.p end
                    end
                end
                o.pure = each / o.p
                o.cost = o.pure
                -- the chance floor, when asked for: not on crafts made for the stock (they are needed anyway)
                if so.penalty and not toStock then o.cost = o.pure * so.penalty(o.p, o.c, s) end
                o.useStock, o.toStock = use, toStock
            end
        end
        local sorted = {}
        for i = 1, #row do sorted[i] = row[i] end
        sortRow(sorted)
        tab[s] = sorted
    end
    return tab
end

--- units of each item the picks put into stock and take from it (in expectation, per the multipliers)
function O.stockBalance(model, picks)
    local madeU, usedU = {}, {}
    for _, o in pairs(picks) do
        if o.toStock then madeU[o.stocks] = (madeU[o.stocks] or 0) + o.toStock end
        if o.useStock then
            for id, u in pairs(o.useStock) do usedU[id] = (usedU[id] or 0) + u end
        end
    end
    return madeU, usedU
end

local function snapshot(picks)
    local out = {}
    for s, o in pairs(picks) do
        out[s] = { c = o.c, onway = o.onway, res = o.res, cost = o.cost, pure = o.pure, tag = o.tag, p = o.p,
                   useStock = o.useStock, toStock = o.toStock, stocks = o.stocks }
    end
    return out
end

local function samePick(a, b)
    return a and b and a.c == b.c and (a.tag or 0) == (b.tag or 0)
end

--- The best route WITH stock that this search finds, and a lower bound on any route (see INTERMEDIATES).
--- E is the evaluator module. Returns
---   { cells, res (the evaluation of the best route found), bound (lower bound on J, nil with a penalty),
---     lambda, open, nodes, proven, log }
function O.solveStock(model, E, cfg)
    cfg = cfg or {}
    local so = O.stockOptions(model, cfg)
    local items = so.items
    local from, to = model.from, model.to
    local lambda = {}
    for _, id in ipairs(items) do lambda[id] = 0 end
    local evals, bbs = 0, 0

    local function priced(lam) return O.stockPrice(model, so, lam) end
    local function atFixed(lam, open)
        evals = evals + 1
        local sol = O.solveFL(model, priced(lam), { fixed = open })
        if sol.value == huge then return nil end
        local picks = snapshot(sol.picks)
        local madeU, usedU = O.stockBalance(model, picks)
        return picks, sol.value, madeU, usedU
    end
    local function full(lam)
        bbs = bbs + 1
        local sol = O.solveFL(model, priced(lam), { nodeLimit = cfg.nodeLimit })
        sol.picks = snapshot(sol.picks)
        return sol
    end

    local bestRes, bestCells, bestLabel
    local function try(cells, label)
        local res = E.evaluate(model, E.fromCells(model, cells, cfg.rule or "ref", label), {})
        local score = (so.objective == "net") and res.Jnet or res.J
        if not bestRes or score < bestRes.score - 1e-6 then
            res.score = score
            bestRes, bestCells, bestLabel = res, cells, label
        end
        return score
    end

    local bound = -huge
    local sol = full(lambda)
    if sol.value == huge then return nil end
    if not so.penalty then bound = max(bound, sol.bound) end
    try(O.cells(sol.picks), "no stock credit")
    local open = sol.open
    local kink = {}                       -- item -> { below = picks, above = picks }
    local log = {}

    for outer = 1, (cfg.outer or 3) do
        for round = 1, (cfg.rounds or 2) do
            for _, id in ipairs(items) do
                local hiV = so.top[id] * 1.0001 + 1
                local keep = lambda[id]
                -- does the item matter at all? free, does anything use it; dear, does anything stock it
                lambda[id] = 0
                local pLo, _, _, usedLo = atFixed(lambda, open)
                lambda[id] = hiV
                local pHi, _, madeHi = atFixed(lambda, open)
                if not pLo or not pHi or (usedLo[id] or 0) <= 1e-9 or (madeHi[id] or 0) <= 1e-9 then
                    -- nothing would use it even free, or nothing would stock it at any price a user accepts
                    lambda[id] = ((usedLo and usedLo[id] or 0) > 1e-9) and hiV or 0
                    kink[id] = nil
                else
                    local lo, hi = 0, hiV
                    local below, above = pLo, pHi
                    for _ = 1, 40 do
                        if hi - lo < 0.01 then break end
                        local mid = (lo + hi) / 2
                        lambda[id] = mid
                        local picks, _, madeU, usedU = atFixed(lambda, open)
                        if (usedU[id] or 0) > (madeU[id] or 0) then lo, below = mid, picks else hi, above = mid, picks end
                    end
                    lambda[id] = hi
                    kink[id] = { below = below, above = above, at = hi }
                end
                if keep ~= lambda[id] then log[#log + 1] = ("%d: %.1f -> %.1f"):format(id, keep, lambda[id]) end
            end
        end
        sol = full(lambda)
        if not so.penalty and sol.value < huge then bound = max(bound, sol.bound) end
        local same = true
        for id in pairs(sol.open) do if not open[id] then same = false end end
        for id in pairs(open) do if not sol.open[id] then same = false end end
        try(O.cells(sol.picks), "at the stock prices")
        if same then break end
        open = sol.open
    end

    -- ROUTES. The priced solution may make more of an intermediate than it uses, or less; the best route
    -- lies between the two solutions either side of each price ("below": uses more than it makes, "above":
    -- makes at least what it uses), mixed at the ranks where they differ.
    local basePicks = atFixed(lambda, open)
    local cur = basePicks and O.cells(basePicks) or O.cells(sol.picks)
    try(cur, "at the stock prices (resources fixed)")
    cur = bestCells
    for pass = 1, 2 do
        for _, id in ipairs(items) do
            local kk = kink[id]
            if kk then
                local diff = {}
                for s = from, to - 1 do
                    if not samePick(kk.below[s], kk.above[s]) then diff[#diff + 1] = s end
                end
                if #diff > 0 then
                    local bestTheta, bestScore
                    local function build(theta)
                        local cells = {}
                        for s = from, to - 1 do cells[s] = cur[s] end
                        for _, s in ipairs(diff) do
                            local a, b = kk.below[s], kk.above[s]
                            if theta <= 0 then cells[s] = { { c = a.c, w = 1, onway = a.onway } }
                            elseif theta >= 1 then cells[s] = { { c = b.c, w = 1, onway = b.onway } }
                            else
                                cells[s] = { { c = a.c, w = 1 - theta, onway = a.onway },
                                             { c = b.c, w = theta, onway = b.onway } }
                            end
                        end
                        return cells
                    end
                    for step = 0, 10 do
                        local theta = step / 10
                        local score = try(build(theta), "mixed")
                        if not bestScore or score < bestScore then bestTheta, bestScore = theta, score end
                    end
                    -- refine around the best tenth
                    local a, b = max(0, bestTheta - 0.1), min(1, bestTheta + 0.1)
                    for _ = 1, 12 do
                        local m1, m2 = a + (b - a) / 3, b - (b - a) / 3
                        local s1, s2 = try(build(m1), "mixed"), try(build(m2), "mixed")
                        if s1 < s2 then b = m2 else a = m1 end
                        if s1 < bestScore then bestTheta, bestScore = m1, s1 end
                        if s2 < bestScore then bestTheta, bestScore = m2, s2 end
                    end
                    cur = bestCells
                end
            end
        end
    end

    return { cells = bestCells, res = bestRes, label = bestLabel, bound = (not so.penalty) and bound or nil,
             lambda = lambda, open = open, proven = sol.proven, nodes = sol.nodes, evals = evals, bbs = bbs,
             log = log, so = so }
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
