-- Reference optimiser, part 2: the EVALUATOR. One way of costing any route - the reference's and the shipped
-- solver's alike - so that the two are compared on the same terms (tests/reference.lua).
--
-- A route is a list of ops, done in order, on a character whose skill is a probability distribution
-- (`mass[rank]`), so every expectation below is exact in the skill-up odds:
--   { kind = "cell", s = rank, parts = { { c = cand, w = share, onway = { [item] = true } }, ... } }
--        at rank s, craft until the point comes; `w` of the time with that part's recipe (shares add to 1)
--   { kind = "until", c = cand, to = rank, onway = set }     craft c until the skill is `to` (a shipped step)
--   { kind = "make",  c = cand, n = crafts }                 craft c exactly n times (a shipped "make first")
-- A craft at rank s gives its point with Solver.Chance, so a rank takes 1/p crafts on average. A part with
-- `onway` makes those intermediates itself, at that rank, each of their crafts a toss of its own
-- (Solver.EffStats: p + sum of per * q) - the shipped "make your own" step, and a mixed cell of the LP.
--
-- GOLD. Each craft pays for its materials: taken from the route's own stock when it has any (what earlier
-- crafts of this route made), else bought or made at that moment at the route's unit prices (model.unit:
-- rule "ship" = Solver.NewPricer's choice, rule "ref" = bought or made, whichever is cheaper at L a craft).
-- What a craft makes goes to stock if a later craft may use it, and what is left at the end goes to a vendor.
--   gold   as the solver counts it: per craft, materials paid less what a vendor pays, never under nothing
--   net    the same without the floor: everything paid less everything a vendor pays ("true net")
-- CRAFTS counts every cast: the recipe's own, intermediates made on the way, and intermediates the unit
-- price says are cheapest made.
-- The stock is kept in EXPECTED units (see the caveats in tests/reference.lua): exact in the skill-ups,
-- a fluid approximation in the inventory.
local E = {}

local max, min, ceil, floor = math.max, math.min, math.ceil, math.floor

local function newEntry(list, s, c, n)
    local e = { s = s, c = c, n = n, paid = 0, k = 0, unpriced = 0, fed = nil }
    list[#list + 1] = e
    return e
end

--- Evaluate `route` on `model`. opt:
---   stock      false: no stock at all - products go to a vendor, materials are always sourced (Model A)
---   startRank  where the character starts (default model.from)
---   stockInit  { [item] = units } already held (used to count what a tail of a route consumes)
---   tally      true: also return every unit bought, by item (res.bought)
function E.evaluate(model, route, opt)
    opt = opt or {}
    local Solver, L = model.Solver, model.L
    local rule = route.rule or "ref"
    local from, to = opt.startRank or model.from, model.to
    local useStock = opt.stock ~= false
    local tracked, madeBy = model.tracked, model.madeBy
    local mass = {}
    for s = model.from, to do mass[s] = 0 end
    mass[from] = 1
    local stock, made, used = {}, {}, {}
    for id, n in pairs(opt.stockInit or {}) do stock[id] = n end
    local entries = {}
    local paidRes, once = {}, 0
    local rankOnce = {}
    local flags = { stuck = 0, ungrounded = 0, makerContinued = 0, unpricedCrafts = 0, onwayBought = 0 }
    local bought = opt.tally and {} or nil
    local lastMaker

    local function tally(id, units, s)
        if not bought then return end
        local _, _, how = model.unit(id, s, rule)
        if how == "craft" then
            local mk = model.pricerMaker[id]
            for _, mm in ipairs(mk.mats) do tally(mm.id, units * mm.per / mk.qty, s) end
        else
            bought[id] = (bought[id] or 0) + units
        end
    end

    local function pay(c, s)
        for _, res in ipairs(c.res or {}) do
            if not paidRes[res.id] then
                paidRes[res.id] = s
                local cost = res.costAt and res.costAt(s) or res.cost
                once = once + cost
                rankOnce[s] = (rankOnce[s] or 0) + cost
            end
        end
    end

    -- n crafts of c at rank s (n in expectation). onway: the intermediates this part makes itself.
    local function craft(c, s, n, onway, permissive)
        if n <= 0 then return end
        pay(c, s)
        local e = newEntry(entries, s, c, n)
        for _, m in ipairs(c.mats) do
            local need = n * m.per
            local mk = onway and onway[m.id] and madeBy[m.id]
            if mk and mk ~= c and model.makeable(mk, s, permissive) then
                -- made on the way: need / qty crafts of the maker, its materials sourced
                local nm = need / mk.qty
                e.k = e.k + nm
                for _, mm in ipairs(mk.mats) do
                    local u, uk, how = model.unit(mm.id, s, rule)
                    if how == "unknown" or not u then
                        e.unpriced = e.unpriced + 1
                    else
                        e.paid = e.paid + nm * mm.per * u
                        e.k = e.k + nm * mm.per * uk
                        if bought then tally(mm.id, nm * mm.per, s) end
                    end
                end
            else
                if mk and onway and onway[m.id] then flags.onwayBought = flags.onwayBought + need end
                local take = 0
                if useStock and tracked[m.id] then
                    local have = stock[m.id] or 0
                    if have > 0 then
                        take = min(have, need)
                        stock[m.id] = have - take
                        used[m.id] = (used[m.id] or 0) + take
                        e.fed = e.fed or {}
                        e.fed[m.id] = (e.fed[m.id] or 0) + take
                    end
                end
                local rest = need - take
                if rest > 1e-12 then
                    local u, uk, how = model.unit(m.id, s, rule)
                    if how == "unknown" or not u then
                        e.unpriced = e.unpriced + 1
                    else
                        e.paid = e.paid + rest * u
                        e.k = e.k + rest * uk
                        if bought then tally(m.id, rest, s) end
                    end
                end
            end
        end
        if useStock and c.item > 0 and tracked[c.item] and madeBy[c.item] and not c.once
           and not Solver.GATHERED[c.item] then
            local units = n * c.qty
            stock[c.item] = (stock[c.item] or 0) + units
            made[c.item] = (made[c.item] or 0) + units
            e.stocked = c.item
        end
        if e.unpriced > 0 then flags.unpricedCrafts = flags.unpricedCrafts + n end
        return e
    end

    -- skill-ups a craft of c gives at s, in units of c.ups, counting what it makes on the way
    local function eff(c, s, onway, permissive)
        local p = Solver.Chance(c.yellow, c.grey, s)
        if p <= 0 then return 0 end
        if onway then
            for _, m in ipairs(c.mats) do
                local mk = onway[m.id] and madeBy[m.id]
                if mk and mk ~= c and model.makeable(mk, s, permissive) then
                    p = p + (m.per / mk.qty) * Solver.Chance(mk.yellow, mk.grey, s) * (mk.ups / c.ups)
                end
            end
        end
        return p
    end
    E.eff = eff

    local function cell(s, parts, permissive)
        local f = mass[s]
        if f <= 0 or s >= to then return end
        mass[s] = 0
        for _, part in ipairs(parts) do
            local c, w = part.c, part.w or 1
            if w > 0 then
                local p = eff(c, s, part.onway, permissive)
                if p <= 0 then
                    flags.stuck = flags.stuck + f * w
                    mass[min(s + 1, to)] = mass[min(s + 1, to)] + f * w
                else
                    craft(c, s, f * w / p, part.onway, permissive)
                    local nxt = min(s + c.ups, to)
                    mass[nxt] = mass[nxt] + f * w
                end
            end
        end
    end

    local function usableAt(c, s, permissive)
        if Solver.Chance(c.yellow, c.grey, s) <= 0 then return false end
        if model.strict then return model.learnAt(c, s) <= s end
        return (permissive and c.first or model.learnAt(c, s)) <= s
    end

    for _, op in ipairs(route.ops) do
        if op.kind == "cell" then
            cell(op.s, op.parts, op.permissive)
        elseif op.kind == "until" then
            local c = op.c
            for s = from, min(op.to, to) - 1 do
                if mass[s] > 0 then
                    local who, onway = c, op.onway
                    if not usableAt(c, s, op.permissive) then
                        if lastMaker and usableAt(lastMaker, s, op.permissive) then
                            -- a make-first step that fell short of the rank the next recipe needs:
                            -- its recipe carries on (as Solver.lua's SampleRuns has the next step start lower)
                            who, onway = lastMaker, nil
                            flags.makerContinued = flags.makerContinued + mass[s]
                        elseif Solver.Chance(c.yellow, c.grey, s) > 0 then
                            flags.ungrounded = flags.ungrounded + mass[s]
                        end
                    end
                    cell(s, { { c = who, w = 1, onway = onway } }, op.permissive)
                end
            end
        elseif op.kind == "make" then
            local c, n = op.c, op.n or 0
            lastMaker = c
            -- n crafts on the distribution: each a toss at the rank it is made at
            local left = n
            local perRank = {}
            while left > 1e-9 do
                local w = min(1, left)
                left = left - w
                local moved = {}
                for s = from, to do
                    local f = mass[s]
                    if f > 0 then
                        perRank[s] = (perRank[s] or 0) + f * w
                        if s < to then
                            local p = Solver.Chance(c.yellow, c.grey, s) * w
                            if p > 0 then
                                moved[#moved + 1] = { s, f * p }
                            end
                        end
                    end
                end
                for _, mv in ipairs(moved) do
                    local s = mv[1]
                    mass[s] = mass[s] - mv[2]
                    local nxt = min(s + c.ups, to)
                    mass[nxt] = mass[nxt] + mv[2]
                end
            end
            for s = from, to do
                if perRank[s] then craft(c, s, perRank[s], nil, op.permissive) end
            end
        else
            error("unknown op " .. tostring(op.kind))
        end
    end

    -- where the route ends: everything should be at `to`
    local short = 0
    for s = model.from, to - 1 do short = short + mass[s] end
    flags.short = short

    -- the share of each stocked item that a later craft used; the rest goes to a vendor
    local share = {}
    for id, n in pairs(made) do share[id] = n > 0 and min(1, (used[id] or 0) / n) or 0 end

    local res = { gold = 0, net = 0, crafts = 0, once = once, flags = flags, made = made, used = used,
                  bought = bought, rank = {}, entries = entries, paidRes = paidRes, L = L }
    local rank = res.rank
    for _, e in ipairs(entries) do
        local c, n = e.c, e.n
        local floored, net
        if e.stocked then
            local sh = share[e.stocked] or 0
            local each = e.paid / n
            floored = n * (sh * each + (1 - sh) * max(0, each - c.vend))
            net = e.paid - (1 - sh) * n * c.vend
        else
            floored = max(0, e.paid - n * c.vend)
            net = e.paid - n * c.vend
        end
        local crafts = n + e.k
        res.gold, res.net, res.crafts = res.gold + floored, res.net + net, res.crafts + crafts
        local r = rank[e.s]
        if not r then
            r = { gold = 0, net = 0, crafts = 0, J = 0, who = {} }
            rank[e.s] = r
        end
        r.gold, r.net, r.crafts = r.gold + floored, r.net + net, r.crafts + crafts
        r.who[c] = (r.who[c] or 0) + n
        -- for the band analysis: what was made here and used later is credited here and charged there, at
        -- what the user would otherwise have paid for it (gold and crafts at L)
        local J = floored + L * crafts
        if e.fed then
            for id, units in pairs(e.fed) do
                local u, uk = model.unit(id, e.s, rule)
                J = J + units * ((u or 0) + L * (uk or 0))
                res.transfer = res.transfer or {}
                res.transfer[id] = (res.transfer[id] or 0) + units * ((u or 0) + L * (uk or 0))
            end
        end
        r.J = r.J + J
        e.J = J
    end
    -- credit the makers, in proportion to what they made
    for _, e in ipairs(entries) do
        if e.stocked and res.transfer and res.transfer[e.stocked] and (made[e.stocked] or 0) > 0 then
            local credit = res.transfer[e.stocked] * (e.n * e.c.qty) / made[e.stocked]
            rank[e.s].J = rank[e.s].J - credit
            e.J = e.J - credit
        end
    end
    for s, cost in pairs(rankOnce) do
        local r = rank[s]
        if not r then
            r = { gold = 0, net = 0, crafts = 0, J = 0, who = {} }
            rank[s] = r
        end
        r.once = cost
        r.J = r.J + cost
    end
    res.gold, res.net = res.gold + once, res.net + once
    res.J = res.gold + L * res.crafts
    res.Jnet = res.net + L * res.crafts
    return res
end

--- A route of the shipped solver (Solver.Solve's result) as ops. A "make first" step makes what the steps
--- after it are expected to use (as SolveMadeFirst counts it, before luck), then - when the planner merged a
--- run for skill into it - carries on to the step's rank.
function E.fromShipped(model, shipped)
    local steps = shipped.steps
    local ops, opOf = {}, {}
    for i, s in ipairs(steps) do
        local c = assert(model.bySpell[s.spell], "shipped step uses a recipe the model does not have: " .. tostring(s.spell))
        if s.madeFor then
            local mk = { kind = "make", c = c, n = 0, item = s.item, step = i, permissive = true }
            ops[#ops + 1] = mk
            opOf[i] = #ops
            if (s.madeFor.extra or 0) > 0 then
                ops[#ops + 1] = { kind = "until", c = c, to = s.to, step = i, permissive = true }
            end
        else
            local onway
            if s.make then
                onway = {}
                for _, m in ipairs(s.make) do onway[m.item] = true end
            end
            ops[#ops + 1] = { kind = "until", c = c, to = s.to, onway = onway, step = i, permissive = true }
            opOf[i] = #ops
        end
    end
    local route = { ops = ops, rule = "ship", label = "shipped" }
    -- how many each make-first step makes: what the ops after it use, from the last one backwards
    for i = #steps, 1, -1 do
        local s = steps[i]
        if s.madeFor then
            local at = opOf[i]
            local tail = { ops = {}, rule = "ship" }
            for k = at + 1, #ops do tail.ops[#tail.ops + 1] = ops[k] end
            local res = E.evaluate(model, tail, { startRank = min(s.to, model.to), stockInit = { [s.item] = 1e12 } })
            local need = (res.used[s.item] or 0) - (res.made[s.item] or 0)
            -- what the tail itself makes for skill covers part of it only in the planner's merged step
            need = (res.used[s.item] or 0)
            ops[at].n = ceil(max(0, need) / ops[at].c.qty - 1e-6)
            ops[at].need = need
        end
    end
    return route
end

--- A per-rank plan (rank -> { parts }) as a route of cells.
function E.fromCells(model, cells, rule, label)
    local ops = {}
    for s = model.from, model.to - 1 do
        local parts = cells[s]
        if parts then ops[#ops + 1] = { kind = "cell", s = s, parts = parts } end
    end
    return { ops = ops, rule = rule or "ref", label = label }
end

return E
