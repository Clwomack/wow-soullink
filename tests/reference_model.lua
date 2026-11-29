-- Reference optimiser, part 1: the MODEL. What can be made when, and what a craft costs - the rules of
-- Core/Solver.lua restated for an independent optimiser (tests/reference.lua). Nothing here optimises.
--
-- The rules are the shipped ones: usable / buyable (which recipes a fresh character may plan), COOLDOWN,
-- GATHERED, Solver.LearnRank with and without the fallback estimate, the tool rule (toolHow), and the unit
-- prices of Solver.NewPricer. usable, buyable, craftCost and toolHow are locals of Solver.lua, so they are
-- written out again here; `reference.lua --selfcheck` loads a patched copy of the solver that exports the
-- originals and compares them with these on every recipe, so a change in the shipped rules fails loudly.
local M = {}

local F_SPELL, F_ITEM, F_QTY, F_LEARN, F_YELLOW, F_GREY, F_UPS, F_SRC, F_STATION, F_MATS, F_RITEM, F_CAMP, F_TOOLS =
      1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13
M.F = { SPELL = 1, ITEM = 2, QTY = 3, LEARN = 4, YELLOW = 5, GREY = 6, UPS = 7, SRC = 8, STATION = 9, MATS = 10,
        RITEM = 11, CAMP = 12, TOOLS = 13 }

-- Solver.lua: FACTION_ONLY (local there)
local FACTION_ONLY = { [1229504] = "Horde", [1263425] = "Alliance" }

local max, min, huge = math.max, math.min, math.huge

--- Solver.lua `usable`, word for word in behaviour.
function M.usable(SW, r, opts)
    local Solver = SW.Solver
    if r[F_CAMP] and not Solver.StationRank(r, opts) then return false end
    if opts.known and opts.known[r[F_SPELL]] then return true end
    local only = FACTION_ONLY[r[F_SPELL]]
    if only and opts.faction and opts.faction ~= only then return false end
    local src = r[F_SRC]
    if src == "t" or src == "a" or src == "c" then return true end
    local spec = src:match("^s:(.+)$")
    if spec then return opts.spec ~= nil and opts.spec == spec end
    return false
end

--- Solver.lua `buyable`: the price of a recipe item the route may buy, and where.
function M.buyable(SW, r, opts)
    local Solver = SW.Solver
    if not opts.buyRecipes or r[F_SRC] ~= "r" then return nil end
    if opts.known and opts.known[r[F_SPELL]] then return nil end
    local ritem = r[F_RITEM]
    if not ritem or ritem <= 0 then return nil end
    if r[F_CAMP] and not Solver.StationRank(r, opts) then return nil end
    local only = FACTION_ONLY[r[F_SPELL]]
    if only and opts.faction and opts.faction ~= only then return nil end
    local facts = SW.Data.items and SW.Data.items[ritem]
    local listed = SW.Data.recipeVendors and SW.Data.recipeVendors[ritem]
    local vendor = (opts.vendorPrices and opts.vendorPrices[ritem]) or (facts and facts[1] > 0 and facts[1])
        or (listed and listed.price) or nil
    local ah = opts.market and opts.market(ritem)
    if ah and ah > 0 and (not vendor or ah < vendor) then return ah, "ah" end
    if vendor then return vendor, "vendor" end
    return nil
end

--- The rank each workstation can be built at, as Plan.StationRanks works it out in the game (the headless
--- harness passes none, which keeps every station recipe out).
function M.stationRanks(SW, prof)
    local out, data = {}, SW.Data.professions[prof]
    local rankOf = {}
    for _, r in ipairs(data[2]) do rankOf[r[F_SPELL]] = r[F_LEARN] end
    for station, made in pairs(SW.STATION_CRAFT or {}) do
        local rank = rankOf[made[1]]
        if rank and rank > 0 then out[station] = rank end
    end
    return out
end

--- Builds the model of one profession.
--- cfg.L       copper one craft is worth (the solver's CRAFT_TIME)
--- cfg.strict  true: an intermediate can only be MADE (on the way, or as the cheaper way to have it) from the
---             rank its own recipe can be learned at, by the same LearnRank rule as any other recipe.
---             false: as the shipped solver assumes - the pricer makes anything at any rank, and a recipe
---             making its own intermediates takes them from the lower (fallback) estimate.
function M.build(SW, prof, opts, cfg)
    local Solver = SW.Solver
    local data = assert(SW.Data.professions[prof], "no such profession")
    local L = cfg.L or 100
    local strict = cfg.strict and true or false
    local from, to = opts.from or 1, opts.to or 300
    local items = SW.Data.items or {}
    local model = { SW = SW, Solver = Solver, prof = prof, name = data[1], opts = opts, L = L, strict = strict,
                    from = from, to = to }
    local price = Solver.NewPricer(prof, opts)
    model.price = price

    ------------------------------------------------------------------ candidates
    local cands, bySpell = {}, {}
    for idx, r in ipairs(data[2]) do
        local us = M.usable(SW, r, opts)
        local once, onceSrc
        if not us then once, onceSrc = M.buyable(SW, r, opts) end
        if (us or once) and not Solver.COOLDOWN[r[F_SPELL]] then
            local learn, est = Solver.LearnRank(r, opts, false)
            local learnFB = Solver.LearnRank(r, opts, true)
            local facts = r[F_ITEM] > 0 and items[r[F_ITEM]]
            local mats = {}
            for i = 1, #r[F_MATS], 2 do mats[#mats + 1] = { id = r[F_MATS][i], per = r[F_MATS][i + 1] } end
            local c = {
                k = #cands + 1, idx = idx, r = r, spell = r[F_SPELL], item = r[F_ITEM], qty = max(1, r[F_QTY]),
                rawQty = r[F_QTY],
                yellow = r[F_YELLOW], grey = r[F_GREY], ups = max(1, r[F_UPS]), src = r[F_SRC],
                learn = learn, learnFB = learnFB, first = min(learn, learnFB), est = est or false,
                once = once, onceSrc = onceSrc, tools = r[F_TOOLS] or {}, mats = mats,
                station = r[F_CAMP] and r[F_STATION] or nil,
                -- what a vendor pays for one craft's product (craftCost: not for soulbound products)
                vend = (facts and not facts[4]) and facts[2] * r[F_QTY] or 0,
            }
            cands[#cands + 1] = c
            bySpell[c.spell] = c
        end
    end
    model.cands, model.bySpell = cands, bySpell

    function model.chance(c, s) return Solver.Chance(c.yellow, c.grey, s) end

    ------------------------------------------------------------------ tools (Solver.lua toolHow)
    -- ctx.makers in SolveOnce: the first candidate (usable or to buy) that makes each item
    local toolMakers = {}
    for _, c in ipairs(cands) do
        if c.item > 0 and not toolMakers[c.item] then toolMakers[c.item] = c end
    end
    local owned = opts.owned or {}
    local function toolHow(cat, rank, depth)
        if Solver.HasTool(cat, owned) then return "owned" end
        depth = depth or 0
        if depth > 3 then return nil end
        for _, t in ipairs(Solver.ToolItems(cat)) do
            local maker = toolMakers[t.id]
            if maker and Solver.LearnRank(maker.r, opts) <= rank then
                local ok = true
                for _, sub in ipairs(maker.tools) do
                    if not toolHow(sub, rank, depth + 1) then ok = false break end
                end
                if ok then return { maker = maker, id = t.id } end
            end
        end
        for _, t in ipairs(Solver.ToolItems(cat)) do
            local facts = items[t.id]
            local vendor = (opts.vendorPrices and opts.vendorPrices[t.id]) or (facts and facts[1] > 0 and facts[1])
            if vendor then return { buy = t.id, price = vendor } end
        end
        return nil
    end
    model.toolHow = toolHow
    local toolFrom = {}       -- category -> first rank it can be had at (nil: never)
    local function toolRank(cat)
        local v = toolFrom[cat]
        if v == nil then
            v = false
            for rank = 1, to do
                if toolHow(cat, rank) then v = rank break end
            end
            toolFrom[cat] = v
        end
        return v or nil
    end
    model.toolRank = toolRank

    ------------------------------------------------------------------ when a recipe can be made
    -- fbRank[s]: nothing can raise skill at s on the ordinary estimates, so SolveOnce's second pass plans
    -- that rank on the fallback estimates (for every recipe).
    local function availWith(c, s, learn)
        if s >= c.grey or learn > s then return false end
        if Solver.Chance(c.yellow, c.grey, s) <= 0 then return false end
        for _, cat in ipairs(c.tools) do
            local tr = toolRank(cat)
            if not tr or tr > s then return false end
        end
        return true
    end
    local fbRank = {}
    for s = from, to - 1 do
        local any = false
        for _, c in ipairs(cands) do
            if availWith(c, s, c.learn) then any = true break end
        end
        fbRank[s] = not any
    end
    model.fbRank = fbRank
    --- the skill recipe c needs at rank s (the fallback estimate only where SolveOnce would use it)
    function model.learnAt(c, s) return fbRank[s] and c.learnFB or c.learn end
    --- can c be crafted for skill at rank s?
    function model.avail(c, s) return availWith(c, s, fbRank[s] and c.learnFB or c.learn) end

    ------------------------------------------------------------------ intermediates
    -- pricer makers (NewPricer): the first USABLE recipe that makes an item - recipes to buy never price one
    local pricerMaker = {}
    for _, r in ipairs(data[2]) do
        if r[F_ITEM] > 0 and M.usable(SW, r, opts) and not pricerMaker[r[F_ITEM]] then
            pricerMaker[r[F_ITEM]] = bySpell[r[F_SPELL]] or { r = r, spell = r[F_SPELL], item = r[F_ITEM],
                qty = max(1, r[F_QTY]), cooldown = true, learn = Solver.LearnRank(r, opts, false),
                learnFB = Solver.LearnRank(r, opts, true), yellow = r[F_YELLOW], grey = r[F_GREY], mats = (function()
                    local t = {}
                    for i = 1, #r[F_MATS], 2 do t[#t + 1] = { id = r[F_MATS][i], per = r[F_MATS][i + 1] } end
                    return t
                end)(), tools = r[F_TOOLS] or {} }
        end
    end
    model.pricerMaker = pricerMaker
    -- SolveOnce `madeBy`: what a recipe may make on the way, and what "make them first" makes: the first
    -- candidate making the item that is not a recipe to buy, and never a gathered material
    local madeBy = {}
    for _, c in ipairs(cands) do
        if c.item > 0 and not c.once and not madeBy[c.item] and not Solver.GATHERED[c.item] then madeBy[c.item] = c end
    end
    model.madeBy = madeBy
    -- items the route can hold a stock of: made by a candidate (madeBy) and used by another
    local tracked = {}
    for _, c in ipairs(cands) do
        for _, m in ipairs(c.mats) do
            local mk = madeBy[m.id]
            if mk and mk ~= c then tracked[m.id] = true end
        end
    end
    model.tracked = tracked

    --- can the maker of an intermediate be crafted at rank s? (grey or not: making is always possible once
    --- learned). Strict: by the ordinary rule. Shipped assumption: `permissive` says which one -
    --- "first" (a make-on-the-way step: the lower of the two estimates) or "any" (the pricer: always).
    function model.makeable(mk, s, permissive)
        if strict then return (fbRank[s] and mk.learnFB or mk.learn) <= s end
        if permissive == "any" then return true end
        return min(mk.learn, mk.learnFB) <= s
    end

    ------------------------------------------------------------------ unit prices
    local function buyPrice(id)
        local facts = items[id]
        local best, src
        local vendor = (opts.vendorPrices and opts.vendorPrices[id]) or (facts and facts[1] > 0 and facts[1])
        if vendor then best, src = vendor, "vendor" end
        local ah = opts.market and opts.market(id)
        if ah and ah > 0 and (not best or ah < best) then best, src = ah, "ah" end
        return best, src
    end
    model.buyPrice = buyPrice

    -- One unit of `id` at rank s: gold, crafts of intermediates it takes, and how ("vendor", "ah", "craft",
    -- "unknown"). rule "ship": the pricer's choice, by gold alone (Solver.NewPricer, identical when not
    -- strict). rule "ref": bought or made, whichever is cheaper counting the crafts at L.
    local memo = { ship = {}, ref = {} }
    local function unit(id, s, rule, busy)
        local key = strict and (id * 512 + s) or id
        local m = memo[rule][key]
        if m then return m[1], m[2], m[3] end
        local g, k, how
        if rule == "ship" and not strict then
            g, how, k = price(id)
            k = k or 0
        else
            local b, bsrc = buyPrice(id)
            g, k, how = b, 0, bsrc
            local mk = pricerMaker[id]
            busy = busy or {}
            if mk and not busy[id] and not (Solver.GATHERED[id] and b) and model.makeable(mk, s, "any") then
                busy[id] = true
                local sum, sub, ok = 0, 1, true
                for _, mm in ipairs(mk.mats) do
                    local u, uk, usrc = unit(mm.id, s, rule, busy)
                    if usrc == "unknown" or not u then ok = false break end
                    sum = sum + mm.per * u
                    sub = sub + mm.per * uk
                end
                busy[id] = nil
                if ok then
                    sum, sub = sum / mk.qty, sub / mk.qty
                    local better
                    if not b then better = true
                    elseif rule == "ship" then better = sum < b
                    else better = sum + L * sub < b end
                    if better then g, k, how = sum, sub, "craft" end
                end
            end
            if not g then how = "unknown" end
            if next(busy) then return g, k or 0, how end     -- inside a cycle guard: not a final answer
        end
        memo[rule][key] = { g, k or 0, how }
        return g, k or 0, how
    end
    model.unit = unit

    --- The materials of one craft of c at rank s: gold, crafts of intermediates, how many have no price.
    --- `skip` (item -> true) leaves those materials out (they come from stock, or are made on the way).
    local matMemo = { ship = {}, ref = {} }
    function model.matCost(c, s, rule, skip)
        local key
        if not skip then
            key = strict and (c.k * 512 + s) or c.k
            local m = matMemo[rule][key]
            if m then return m[1], m[2], m[3] end
        end
        local gold, crafts, unpriced = 0, 0, 0
        for _, m in ipairs(c.mats) do
            if not (skip and skip[m.id]) then
                local u, uk, how = unit(m.id, s, rule)
                if how == "unknown" or not u then
                    unpriced = unpriced + 1
                else
                    gold = gold + m.per * u
                    crafts = crafts + m.per * uk
                end
            end
        end
        if key then matMemo[rule][key] = { gold, crafts, unpriced } end
        return gold, crafts, unpriced
    end

    ------------------------------------------------------------------ one-time costs ("resources")
    -- A recipe to buy, a tool, a workstation: paid once, whenever the route first needs it.
    local resources, resList = {}, {}
    local function resource(id, fields)
        local res = resources[id]
        if not res then
            res = fields
            res.id, res.n = id, #resList + 1
            resources[id], resList[res.n] = res, res
        end
        return res
    end
    -- what a tool costs, as SolveOnce's addTool counts it: the maker's craft (its candidate cost, floored,
    -- at the shipped prices), or the vendor's price. Sub-tools are resources of their own.
    local function toolCost(cat, rank)
        local how = toolHow(cat, rank)
        if type(how) ~= "table" then return 0, how, {} end
        if how.maker then
            local mk = how.maker
            local g, _, unpriced = model.matCost(mk, rank, "ship")
            local cost = unpriced == 0 and max(0, g - mk.vend) or 0
            return cost, how, mk.tools
        end
        return how.price, how, {}
    end
    model.toolCost = toolCost
    local function toolResource(cat)
        local id = "T:" .. cat
        if resources[id] then return resources[id] end
        local tr = toolRank(cat)
        if not tr then return nil end
        if Solver.HasTool(cat, owned) then return nil end
        local cost, how, subs = toolCost(cat, tr)
        local res = resource(id, { kind = "tool", cat = cat, cost = cost, from = tr,
            item = how.maker and how.id or how.buy, maker = how.maker, needs = {} })
        for _, sub in ipairs(subs) do
            local sr = toolResource(sub)
            if sr then res.needs[#res.needs + 1] = sr end
        end
        -- later ranks may have a different way to have it (a maker learned later is preferred to the vendor)
        res.costAt = function(rank) return (toolCost(cat, max(rank, tr))) end
        return res
    end
    local stationRow = {}
    do
        local stationOf = {}
        for st, made in pairs(SW.STATION_CRAFT or {}) do stationOf[made[1]] = st end
        for _, r in ipairs(data[2]) do
            local st = stationOf[r[F_SPELL]]
            if st then stationRow[st] = r end
        end
    end
    for _, c in ipairs(cands) do
        local res = {}
        local function add(x)
            if not x then return end
            for _, y in ipairs(res) do if y == x then return end end
            res[#res + 1] = x
            for _, sub in ipairs(x.needs or {}) do add(sub) end
        end
        if c.once then
            add(resource("R:" .. c.spell, { kind = "recipe", cost = c.once, spell = c.spell, item = c.r[F_RITEM],
                src = c.onceSrc }))
        end
        for _, cat in ipairs(c.tools) do add(toolResource(cat)) end
        if c.station and stationRow[c.station] then
            local mr = stationRow[c.station]
            local id = "S:" .. c.station
            if not resources[id] then
                -- craftCost(mr, price): the station's materials at the shipped prices, less its vendor value
                local g, unpriced = 0, 0
                for i = 1, #mr[F_MATS], 2 do
                    local u, how = price(mr[F_MATS][i])
                    if how == "unknown" or not u then unpriced = unpriced + 1 else g = g + mr[F_MATS][i + 1] * u end
                end
                local facts = mr[F_ITEM] > 0 and items[mr[F_ITEM]]
                if facts and not facts[4] then g = max(0, g - facts[2] * mr[F_QTY]) end
                resource(id, { kind = "station", station = c.station, spell = mr[F_SPELL], item = mr[F_ITEM],
                    cost = unpriced == 0 and g or 0, unpriced = unpriced > 0 })
            end
            add(resources[id])
        end
        c.res = res
    end
    model.resources, model.resList = resources, resList

    return model
end

return M
