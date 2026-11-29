-- Helpers for tests/regress.lua: the environments the routes are planned in, the last-route memory as
-- Core/Plan.lua builds it, deterministic random prices, and the invariants every route must satisfy
-- whatever solver planned it. Nothing here reads a solver internal: only Solver.Solve, the public helpers
-- Solver.LearnRank / Solver.HasTool / Solver.Ungrounded, the data tables, and the route it returns.
local DIR = ... or "tests"
local L = {}
local H = dofile(DIR .. "/harness.lua")
L.H = H

local floor, ceil, max, min, huge = math.floor, math.ceil, math.max, math.min, math.huge

-- recipe row fields (Data/Recipes.lua header)
local F_SPELL, F_ITEM, F_QTY, F_LEARN, F_YELLOW, F_GREY, F_UPS, F_SRC, F_STATION, F_MATS, F_RITEM, F_CAMP, F_TOOLS =
      1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13
L.F = { SPELL = 1, ITEM = 2, QTY = 3, LEARN = 4, YELLOW = 5, GREY = 6, UPS = 7, SRC = 8, STATION = 9, MATS = 10,
        RITEM = 11, CAMP = 12, TOOLS = 13 }

-- The trainer visits of a 300-cap profession (Core.lua SW.TIERS, Plan.Boundaries): no step runs through one.
L.BREAKS = { [75] = true, [150] = true, [225] = true }

-- Crafts on a cooldown, never part of a route (Solver.lua COOLDOWN: every transmute, Mooncloth). Written
-- out here so a solver that loses the list is caught.
L.COOLDOWN = {
    [11479] = true, [11480] = true, [17187] = true, [1317279] = true, [25146] = true,
    [17559] = true, [17560] = true, [17561] = true, [17562] = true,
    [17563] = true, [17564] = true, [17565] = true, [17566] = true,
    [18560] = true,
}
-- Leather comes from skinning: bought, never made on the way or up front (CHANGELOG 1.4.2).
L.GATHERED = { [2318] = true, [2319] = true, [4234] = true, [4304] = true, [8170] = true }
-- Faction Banner: one recipe per faction (Solver.lua FACTION_ONLY).
L.FACTION_ONLY = { [1229504] = "Horde", [1263425] = "Alliance" }

L.PROFS = { 129, 164, 165, 171, 185, 197, 202, 333 }
L.spellNames, L.itemNames = H.names()

function L.spell(id) return L.spellNames[id] or ("spell " .. tostring(id)) end
function L.item(id) return L.itemNames[id] or ("item " .. tostring(id)) end
function L.gold(c) return c and ("%.2fg"):format(c / 10000) or "?" end

-- The requirements the special trainers ask (Core/Special.lua S.SPELLS), which Plan.Options feeds the
-- solver as learnRanks. Read from the source so the two cannot drift apart.
function L.specialRanks()
    local out = {}
    local fh = io.open(H.ROOT .. "/Core/Special.lua", "rb")
    if not fh then return out end
    for line in fh:lines() do
        local spell, learn = line:match("^%s*%[(%d+)%]%s*=%s*{%s*npc%s*=%s*\"[^\"]*\"%s*,%s*learn%s*=%s*(%d+)")
        if spell then out[tonumber(spell)] = tonumber(learn) end
    end
    fh:close()
    return out
end
L.SPECIAL = L.specialRanks()

---------------------------------------------------------------------------------------------- environments

--- `full`: every data file the solver reads in game (ProjectIncome.toc loads them all before Solver.lua).
--- tests/harness.lua loads Recipes and Items only, which is what tests/run_routes.lua plans with; both are
--- kept, because the two disagree on 216 trainer requirements (Data/TrainerRanks.lua).
function L.newSW(full, settings, patches)
    local SW = H.newSW(settings, patches)
    if full then H.load({ "Data/RecipeVendors.lua", "Data/Smelting.lua", "Data/TrainerRanks.lua" }, SW) end
    SW.__full = full or false
    return SW
end

--- The rank a profession can BUILD each workstation at, as Plan.StationRanks works it out.
function L.stationRanks(SW, prof)
    local out, rankOf = {}, {}
    local data = SW.Data.professions[prof]
    for _, r in ipairs(data and data[2] or {}) do rankOf[r[F_SPELL]] = r[F_LEARN] end
    for station, made in pairs(SW.STATION_CRAFT or {}) do
        local rank = rankOf[made[1]]
        if rank and rank > 0 then out[station] = rank end
    end
    return out
end

function L.marketOf(prices)
    return function(id) return prices and prices[id] end
end

--- Options as tests/run_routes.lua builds them ("plain"): no trainer breaks, no stations.
function L.plainOpts(prices, from, to, extra)
    return H.opts(prices, from, to, extra)
end

--- Options as Plan.Options builds them for a fresh character ("game"): the trainer visits as breaks, the
--- stations this profession can build, the special trainers' requirements.
function L.gameOpts(SW, prof, prices, from, to, extra)
    local breaks = {}
    for b in pairs(L.BREAKS) do breaks[b] = true end
    local o = H.opts(prices, from, to, { breaks = breaks, stationRank = L.stationRanks(SW, prof),
                                         learnRanks = L.SPECIAL })
    if extra then for k, v in pairs(extra) do o[k] = v end end
    return o
end

function L.rows(SW, prof)
    local bySpell, byItem = {}, {}
    local data = SW.Data.professions[prof]
    for _, r in ipairs(data and data[2] or {}) do
        bySpell[r[F_SPELL]] = r
        if r[F_ITEM] > 0 and not byItem[r[F_ITEM]] then byItem[r[F_ITEM]] = r end
    end
    return bySpell, byItem
end

---------------------------------------------------------------------------------------------- random prices

-- Park-Miller: exact in doubles, the same on Lua 5.1 and LuaJIT.
function L.rng(seed)
    local s = seed % 2147483647
    if s <= 0 then s = s + 2147483646 end
    return function()
        s = (s * 16807) % 2147483647
        return (s - 1) / 2147483646
    end
end

--- Every price moved by a factor drawn evenly from 1-spread to 1+spread, in item order (deterministic).
function L.perturb(prices, spread, rnd)
    local ids = {}
    for id in pairs(prices) do ids[#ids + 1] = id end
    table.sort(ids)
    local out = {}
    for _, id in ipairs(ids) do
        out[id] = max(1, floor(prices[id] * (1 + spread * (2 * rnd() - 1)) + 0.5))
    end
    return out
end

function L.copy(t)
    local out = {}
    for k, v in pairs(t or {}) do out[k] = v end
    return out
end

---------------------------------------------------------------------------------------------- route shapes

--- rank -> spell over the route (every step, make-first ones too).
function L.byRank(route)
    local out = {}
    for _, s in ipairs(route and route.steps or {}) do
        for rank = s.from, s.to - 1 do out[rank] = s.spell end
    end
    return out
end

--- How many skill points two routes make with a different recipe, and how many they share a rank on.
function L.diffPoints(a, b, lo, hi)
    local ra, rb = L.byRank(a), L.byRank(b)
    local diff, n = 0, 0
    for rank = lo, hi - 1 do
        if ra[rank] or rb[rank] then
            n = n + 1
            if ra[rank] ~= rb[rank] then diff = diff + 1 end
        end
    end
    return diff, n
end

--- The route as a line: "1-36 Bolt of Linen Cloth*, 36-60 Linen Belt ..." (* make first, + makes its own).
function L.shape(route, lo)
    local parts = {}
    for _, s in ipairs(route and route.steps or {}) do
        if not lo or s.to > lo then
            parts[#parts + 1] = ("%d-%d %s%s%s"):format(s.from, s.to, L.spell(s.spell), s.madeFor and "*" or "",
                                                         s.make and "+" or "")
        end
    end
    return table.concat(parts, ", ")
end

--- What identifies a route to the player: each step's skill, recipe, and whether it makes its own.
function L.sig(route, lo)
    local parts = {}
    for _, s in ipairs(route and route.steps or {}) do
        if not lo or s.from >= lo then
            parts[#parts + 1] = ("%d-%d:%d:%s:%s"):format(s.from, s.to, s.spell, s.make and "m" or "-",
                                                           s.madeFor and "f" or "-")
        end
    end
    return table.concat(parts, " ")
end

--- Everything a route says, to the copper: for "same inputs, same route" within a run and across
--- interpreters.
function L.fullSig(route)
    if not route then return "nil" end
    local parts = {}
    for _, s in ipairs(route.steps or {}) do
        local mats = {}
        for _, m in ipairs(s.mats or {}) do
            mats[#mats + 1] = ("%d*%.3f@%s/%s"):format(m.id, m.count or -1, m.unit and ("%.2f"):format(m.unit) or "?",
                                                        tostring(m.priceSource))
        end
        local pre = {}
        for _, t in ipairs(s.prereqs or {}) do
            pre[#pre + 1] = ("%s:%s:%s"):format(t.station and "S" or t.recipe and "R" or "T", tostring(t.item),
                                                 t.cost and ("%.2f"):format(t.cost) or "?")
        end
        parts[#parts + 1] = ("%d-%d:%d:x%d:%s:%s%s[%s][%s]"):format(s.from, s.to, s.spell, s.crafts or -1,
            s.cost and ("%.2f"):format(s.cost) or "?", s.make and "m" or "-", s.madeFor and "f" or "-",
            table.concat(mats, ","), table.concat(pre, ","))
    end
    parts[#parts + 1] = ("crafts=%s cost=%s known=%s gap=%s"):format(tostring(route.crafts),
        route.cost and ("%.2f"):format(route.cost) or "?", route.knownCost and ("%.2f"):format(route.knownCost) or "?",
        tostring(route.gapAt))
    return table.concat(parts, "|")
end

function L.hash(str)
    local h = 5381
    for i = 1, #str do h = (h * 33 + str:byte(i)) % 4294967296 end
    return ("%08x"):format(h)
end

--- The last route as the next plan reads it. A mirror of Core/Plan.lua Remember() + Previous(), which are
--- local there: the recipe each rank was made with (make-first steps only when locked), what was made
--- first, and whether each rank's step made its own intermediates.
function L.remember(route, locked)
    local previous, made, makes = {}, {}, {}
    for _, s in ipairs(route.steps or {}) do
        if s.madeFor then made[s.item] = true end
        if s.spell and s.to > s.from and (not s.madeFor or locked) then
            for rank = s.from, s.to - 1 do
                previous[rank] = s.spell
                makes[rank] = s.make and true or false
            end
        end
    end
    return previous, made, makes
end

--- What the route's shopping list buys: item -> count (everything not made by an earlier step).
function L.shopping(route)
    local list = {}
    for _, s in ipairs(route.steps or {}) do
        for _, m in ipairs(s.mats or {}) do
            if m.priceSource ~= "made" then list[m.id] = (list[m.id] or 0) + (m.count or 0) end
        end
    end
    return list
end

function L.stepWith(route, spell)
    for i, s in ipairs(route and route.steps or {}) do
        if s.spell == spell then return s, i end
    end
end

function L.stepAt(route, rank)
    for i, s in ipairs(route and route.steps or {}) do
        if s.from <= rank and rank < s.to then return s, i end
    end
end

---------------------------------------------------------------------------------------------- the game's rules

-- Skill-up chance (the formula Skillet-Classic, Skillwright and LazyProf use; CHANGELOG 1.5.3).
function L.chance(yellow, grey, rank)
    if rank < yellow then return 1 end
    if rank >= grey then return 0 end
    return (grey - rank) / (grey - yellow)
end

local function colours(row, opts)
    local seen = opts.colors and opts.colors[row[F_SPELL]]
    local yellow = (seen and seen.yellow) or row[F_YELLOW]
    local grey = (seen and seen.grey) or row[F_GREY]
    if seen and grey <= yellow then grey = yellow + 1 end
    return yellow, grey
end
L.colours = colours

--- The skill a recipe needs, judged without what the character knows (which only caps it at their real
--- skill): `safe` is the planner's ordinary estimate, `floor` the lowest it may ever assume (its fallback).
function L.need(SW, row, opts)
    local bare = setmetatable({ known = false }, { __index = opts })
    local safe = SW.Solver.LearnRank(row, bare, false)
    local low = SW.Solver.LearnRank(row, bare, true)
    if opts.known and opts.known[row[F_SPELL]] and opts.realRank then
        safe, low = min(safe, opts.realRank), min(low, opts.realRank)
    end
    return safe, min(low, safe)
end

local function vendorPrice(SW, opts, id)
    local facts = SW.Data.items and SW.Data.items[id]
    return (opts.vendorPrices and opts.vendorPrices[id]) or (facts and facts[1] > 0 and facts[1]) or nil
end

---------------------------------------------------------------------------------------------- invariants
-- Each takes an entry { SW, prof, opts, route, label } and returns a list of violations (strings).
local I = {}
L.I = I

local function where(s)
    return ("%d-%d %s"):format(s.from or -1, s.to or -1, L.spell(s.spell))
end

local function finite(x)
    return type(x) == "number" and x == x and x > -huge and x < huge
end

--- The steps cover from..to with no gap and no overlap; the route reaches the target or says why not.
function I.cover(e)
    local v, r, o = {}, e.route, e.opts
    local from, to = o.from or 1, o.to or 300
    if not (r and r.steps) then return { "no route at all" } end
    local at = from
    for _, s in ipairs(r.steps) do
        if not (finite(s.from) and finite(s.to)) or s.from % 1 ~= 0 or s.to % 1 ~= 0 then
            v[#v + 1] = ("%s: ranks are not whole numbers"):format(where(s))
        else
            if s.from > at then v[#v + 1] = ("no step covers %d-%d"):format(at, s.from)
            elseif s.from < at then v[#v + 1] = ("%s overlaps the step before it (which ends at %d)"):format(where(s), at) end
            if s.to <= s.from then v[#v + 1] = ("%s gives no skill"):format(where(s)) end
            at = s.to
        end
    end
    if at < to then
        if r.gapAt == nil then
            v[#v + 1] = ("stops at %d, short of %d, without saying why (no gapAt)"):format(at, to)
        elseif r.gapAt ~= at then
            v[#v + 1] = ("stops at %d but reports the gap at %s"):format(at, tostring(r.gapAt))
        elseif type(r.gapOptions) ~= "table" then
            v[#v + 1] = ("gap at %d without gapOptions"):format(at)
        end
    elseif at > to then
        v[#v + 1] = ("runs to %d, past the target %d"):format(at, to)
    elseif r.gapAt then
        v[#v + 1] = ("reaches %d and still reports a gap at %s"):format(to, tostring(r.gapAt))
    end
    return v
end

--- No step runs through a trainer visit.
function I.breaks(e)
    local v = {}
    for _, s in ipairs(e.route.steps or {}) do
        for b in pairs(e.opts.breaks or {}) do
            if s.from < b and b < s.to then v[#v + 1] = ("%s runs through the trainer visit at %d"):format(where(s), b) end
        end
    end
    return v
end

--- No split steps: one recipe in two steps side by side, unless a trainer visit separates them (or one of
--- them makes its own intermediates and the other does not - two different shopping lists).
function I.nosplit(e)
    local v, steps = {}, e.route.steps or {}
    for i = 2, #steps do
        local p, s = steps[i - 1], steps[i]
        if p.spell == s.spell and p.to == s.from and not (e.opts.breaks and e.opts.breaks[s.from])
           and (p.make == nil) == (s.make == nil) then
            v[#v + 1] = ("%s and %d-%d are one recipe in two steps"):format(where(p), s.from, s.to)
        end
    end
    return v
end

--- Every step's recipe is makeable over its whole range: learnable by the step's first rank (the lowest
--- the planner may assume), not grey before its last craft, its station buildable, and the same for every
--- intermediate it makes on the way. Solver.Ungrounded must agree.
function I.grounded(e)
    local v, SW, o = {}, e.SW, e.opts
    local bySpell = L.rows(SW, e.prof)
    for _, s in ipairs(e.route.steps or {}) do
        local row = bySpell[s.spell]
        if not row then
            v[#v + 1] = ("%s is not a recipe of this profession"):format(where(s))
        else
            local _, low = L.need(SW, row, o)
            if s.from < low then v[#v + 1] = ("%s starts below the skill it needs (%d)"):format(where(s), low) end
            local yellow, grey = colours(row, o)
            local ups = max(1, row[F_UPS])
            if s.madeFor then
                if s.from >= grey then v[#v + 1] = ("%s is grey from its first craft (grey at %d)"):format(where(s), grey) end
                if s.to > grey + ups - 1 then v[#v + 1] = ("%s claims skill past grey (%d)"):format(where(s), grey) end
            else
                local last = s.from + floor((s.to - s.from - 1) / ups) * ups
                if last >= grey then
                    v[#v + 1] = ("%s is grey (at %d) before its last point"):format(where(s), grey)
                end
            end
            if row[F_CAMP] then
                local st = o.stationRank and o.stationRank[row[F_STATION]]
                if not st then v[#v + 1] = ("%s needs a station this profession cannot build"):format(where(s))
                elseif s.from < st then v[#v + 1] = ("%s starts before its station can be built (%d)"):format(where(s), st) end
            end
            for _, m in ipairs(s.make or {}) do
                local mrow = bySpell[m.spell]
                if not mrow then
                    v[#v + 1] = ("%s makes %s with a recipe this profession does not have"):format(where(s), L.item(m.item))
                else
                    local _, mlow = L.need(SW, mrow, o)
                    if s.from < mlow then
                        v[#v + 1] = ("%s makes %s on the way before it can be learned (%d)"):format(where(s), L.item(m.item), mlow)
                    end
                end
            end
        end
    end
    local ok, bad = pcall(SW.Solver.Ungrounded, e.prof, e.route, o)
    if not ok then
        v[#v + 1] = "Solver.Ungrounded threw: " .. tostring(bad)
    else
        for _, b in ipairs(bad) do
            v[#v + 1] = ("Solver.Ungrounded: %s at %d-%d needs %s"):format(L.spell(b.spell), b.from, b.to, tostring(b.need))
        end
    end
    return v
end

--- The escape hatch stays shut: an intermediate made on the way is learnable by the planner's ordinary
--- estimate, not only by its fallback one (which is "only where the safe estimate leaves no recipe at all").
function I.safeIntermediates(e)
    local v, SW, o = {}, e.SW, e.opts
    local bySpell = L.rows(SW, e.prof)
    for _, s in ipairs(e.route.steps or {}) do
        for _, m in ipairs(s.make or {}) do
            local mrow = bySpell[m.spell]
            if mrow then
                local safe, low = L.need(SW, mrow, o)
                if s.from < safe then
                    v[#v + 1] = ("%s makes %s on the way from %d; the planner's own estimate teaches it at %d (fallback %d)")
                        :format(where(s), L.item(m.item), s.from, safe, low)
                end
            end
        end
    end
    return v
end

--- The lower guess of a requirement is an escape hatch (Solver.lua LEARN_GAP_FALLBACK: "only where the safe
--- estimate leaves no recipe at all, and always flagged to the player as an estimate"). A step that starts
--- below its recipe's ordinary estimate must be flagged, and there must be no recipe the character can simply
--- learn or already knows - a trainer's, not on a cooldown, its station buildable - that gives skill at that
--- rank by its own ordinary estimate. Recipes that need a tool are not counted as such a witness (whether
--- the tool can be had is the planner's business), nor are recipes that would have to be bought.
function I.fallback(e)
    local v, SW, o = {}, e.SW, e.opts
    local bySpell = L.rows(SW, e.prof)
    local data = SW.Data.professions[e.prof]
    local function witness(rank, notSpell)
        for _, row in ipairs(data and data[2] or {}) do
            local spell, src = row[F_SPELL], row[F_SRC]
            local only = L.FACTION_ONLY[spell]
            local can = (o.known and o.known[spell])
                or ((src == "t" or src == "a" or src == "c") and not (only and o.faction and o.faction ~= only))
            if can and spell ~= notSpell and not L.COOLDOWN[spell] and #(row[F_TOOLS] or {}) == 0
               and not (row[F_CAMP] and not (o.stationRank and o.stationRank[row[F_STATION]])) then
                local _, grey = colours(row, o)
                if L.need(SW, row, o) <= rank and rank < grey then return row end
            end
        end
    end
    for _, s in ipairs(e.route.steps or {}) do
        local row = bySpell[s.spell]
        if row then
            local safe, low = L.need(SW, row, o)
            if s.from < safe then
                if not s.learnEstimated then
                    v[#v + 1] = ("%s starts below its recipe's estimate (%d) and does not say it is an estimate"):format(where(s), safe)
                end
                local w = witness(s.from, s.spell)
                if w then
                    v[#v + 1] = ("%s starts at the lower guess of what it needs (%d; the ordinary estimate is %d) where %s can be learned and gives skill")
                        :format(where(s), low, safe, L.spell(w[F_SPELL]))
                end
            end
        end
    end
    return v
end

--- Recipes the character cannot have are not on the route: recipe items unless known or bought (with the
--- purchase on the route, once), quest recipes unless known, another specialization's, the other
--- faction's, anything on a cooldown; leather is never made for the route.
function I.sources(e)
    local v, SW, o = {}, e.SW, e.opts
    local bySpell = L.rows(SW, e.prof)
    local bought = {}
    for _, s in ipairs(e.route.steps or {}) do
        local row = bySpell[s.spell]
        if row then
            local src, known = row[F_SRC], o.known and o.known[s.spell]
            if L.COOLDOWN[s.spell] then v[#v + 1] = ("%s is a cooldown craft"):format(where(s)) end
            local only = L.FACTION_ONLY[s.spell]
            if only and o.faction and o.faction ~= only and not known then
                v[#v + 1] = ("%s is a %s recipe on a %s route"):format(where(s), only, o.faction)
            end
            local spec = src:match("^s:(.+)$")
            if spec and not known and o.spec ~= spec then v[#v + 1] = ("%s needs the %s specialization"):format(where(s), spec) end
            if src == "q" and not known then v[#v + 1] = ("%s is a quest recipe the character does not know"):format(where(s)) end
            local learnedEarlier = bought[s.spell]
            if src == "r" and not known and not learnedEarlier then
                local pre
                for _, t in ipairs(s.prereqs or {}) do
                    if t.recipe and t.spell == s.spell then pre = t end
                end
                if not pre then
                    v[#v + 1] = ("%s is a recipe item the character does not know, and the route does not buy it"):format(where(s))
                elseif not (finite(pre.cost) and pre.cost > 0) then
                    v[#v + 1] = ("%s buys its recipe for no price"):format(where(s))
                else
                    local ah = o.market and o.market(row[F_RITEM])
                    local listed = SW.Data.recipeVendors and SW.Data.recipeVendors[row[F_RITEM]]
                    local vendor = vendorPrice(SW, o, row[F_RITEM]) or (listed and listed.price)
                    local cheapest = min(ah and ah > 0 and ah or huge, vendor or huge)
                    if math.abs(pre.cost - cheapest) > 1e-6 then
                        v[#v + 1] = ("%s buys its recipe for %s; the cheapest source asks %s"):format(where(s),
                            L.gold(pre.cost), cheapest < huge and L.gold(cheapest) or "nothing")
                    end
                end
            elseif src == "r" and not known and learnedEarlier then
                for _, t in ipairs(s.prereqs or {}) do
                    if t.recipe and t.spell == s.spell then
                        v[#v + 1] = ("%s buys a recipe an earlier step already bought"):format(where(s))
                    end
                end
            end
            bought[s.spell] = true
        end
        if s.madeFor and L.GATHERED[s.item] then v[#v + 1] = ("%s makes leather up front"):format(where(s)) end
        if s.madeFor and L.COOLDOWN[s.spell] then v[#v + 1] = ("%s makes a cooldown craft up front"):format(where(s)) end
        for _, m in ipairs(s.make or {}) do
            if L.GATHERED[m.item] then v[#v + 1] = ("%s makes %s on the way"):format(where(s), L.item(m.item)) end
            if L.COOLDOWN[m.spell] then v[#v + 1] = ("%s makes %s (a cooldown craft) on the way"):format(where(s), L.item(m.item)) end
        end
    end
    return v
end

--- What a step needs first is on the route before it: a tool the character does not own, a station.
function I.prereqs(e)
    local v, SW, o = {}, e.SW, e.opts
    local bySpell = L.rows(SW, e.prof)
    local owned, built = {}, {}
    for id, x in pairs(o.owned or {}) do owned[id] = x end
    local stationRow = {}
    for st, made in pairs(SW.STATION_CRAFT or {}) do
        if bySpell[made[1]] then stationRow[st] = bySpell[made[1]] end
    end
    for _, s in ipairs(e.route.steps or {}) do
        for _, t in ipairs(s.prereqs or {}) do
            if t.tool and t.item then owned[t.item] = true end
            if t.station then
                if built[t.station] then v[#v + 1] = ("%s lists a station an earlier step already built"):format(where(s)) end
                built[t.station] = true
            end
            if t.cost ~= nil and not (finite(t.cost) and t.cost >= 0) then
                v[#v + 1] = ("%s has a prerequisite with a cost of %s"):format(where(s), tostring(t.cost))
            end
        end
        local row = bySpell[s.spell]
        if row then
            for _, cat in ipairs(row[F_TOOLS] or {}) do
                if not SW.Solver.HasTool(cat, owned) then
                    v[#v + 1] = ("%s needs a tool (category %d) the route never made or bought"):format(where(s), cat)
                end
            end
            if row[F_CAMP] and stationRow[row[F_STATION]] and not built[row[F_STATION]]
               and not (o.owned and o.owned[stationRow[row[F_STATION]][F_ITEM]]) then
                v[#v + 1] = ("%s needs a station the route never names"):format(where(s))
            end
        end
    end
    return v
end

-- The most skill-ups one craft of a step can give at `rank`, and the mean, in units of the recipe's own
-- skill-ups: its own point, and one for each intermediate it makes on the way that is not grey there.
local function perCraft(SW, e, s, row, rank, bySpell)
    local yellow, grey = colours(row, e.opts)
    local ups = max(1, row[F_UPS])
    local p = L.chance(yellow, grey, rank)
    local mean, most = p, 1
    for _, m in ipairs(s.make or {}) do
        local mrow = bySpell[m.spell]
        if mrow then
            local my, mg = colours(mrow, e.opts)
            local q = L.chance(my, mg, rank)
            local w = max(1, mrow[F_UPS]) / ups
            mean = mean + m.per * q * w
            if q > 0 then most = most + m.per * w end
        end
    end
    return mean, most, ups
end

--- Crafts are whole, at least one, and at least the points divided by the skill-ups a craft can give;
--- with Average or Bad luck, at least what the points take on average.
function I.crafts(e)
    local v, SW = {}, e.SW
    local bySpell = L.rows(SW, e.prof)
    local luck = SW.Solver.Luck and SW.Solver.Luck() or "average"
    for _, s in ipairs(e.route.steps or {}) do
        local row = bySpell[s.spell]
        if not (finite(s.crafts) and s.crafts % 1 == 0 and s.crafts >= 1) then
            v[#v + 1] = ("%s: %s crafts"):format(where(s), tostring(s.crafts))
        elseif row and s.to > s.from then
            local ups = max(1, row[F_UPS])
            if s.madeFor then
                -- made one after the other, each craft at most a point
                if s.crafts * ups < s.to - s.from then
                    v[#v + 1] = ("%s: %d crafts cannot give %d points"):format(where(s), s.crafts, s.to - s.from)
                end
            else
                local fewest, mean, rank = 0, 0, s.from
                while rank < s.to do
                    local m, most = perCraft(SW, e, s, row, rank, bySpell)
                    fewest = fewest + 1 / most
                    mean = mean + (m > 0 and 1 / m or huge)
                    rank = rank + ups
                end
                if s.crafts < ceil(fewest - 1e-6) then
                    v[#v + 1] = ("%s: %d crafts, and the points take at least %d"):format(where(s), s.crafts, ceil(fewest - 1e-6))
                elseif luck ~= "good" and mean < huge and s.crafts < ceil(mean - 1e-6) then
                    v[#v + 1] = ("%s: %d crafts, under the %.1f the points take on average (luck %s)"):format(where(s), s.crafts, mean, luck)
                end
            end
        end
    end
    return v
end

--- Costs are finite and never negative; a step is costed exactly when all its materials are priced.
function I.costs(e)
    local v, r = {}, e.route
    local allPriced = true
    for _, s in ipairs(r.steps or {}) do
        if s.cost ~= nil and not (finite(s.cost) and s.cost >= 0) then
            v[#v + 1] = ("%s costs %s"):format(where(s), tostring(s.cost))
        end
        local priced = true
        for _, m in ipairs(s.mats or {}) do
            if not (m.id and finite(m.per) and m.per > 0 and finite(m.count) and m.count >= 0 and m.priceSource) then
                v[#v + 1] = ("%s: a material without id / per / count / priceSource (item %s)"):format(where(s), tostring(m.id))
            end
            if m.priceSource == "unknown" or m.unit == nil then
                priced = false
            elseif not (finite(m.unit) and m.unit >= 0) then
                v[#v + 1] = ("%s: %s priced at %s"):format(where(s), L.item(m.id), tostring(m.unit))
            end
        end
        if priced and s.cost == nil then v[#v + 1] = ("%s has every material priced and no cost"):format(where(s)) end
        if not priced and s.cost ~= nil then v[#v + 1] = ("%s has an unpriced material and a cost"):format(where(s)) end
        if not priced then allPriced = false end
    end
    if r.knownCost ~= nil and not (finite(r.knownCost) and r.knownCost >= 0) then
        v[#v + 1] = "route.knownCost is " .. tostring(r.knownCost)
    end
    if r.cost ~= nil and not (finite(r.cost) and r.cost >= 0) then v[#v + 1] = "route.cost is " .. tostring(r.cost) end
    if allPriced and r.cost == nil and #(r.steps or {}) > 0 then v[#v + 1] = "every material is priced and the route has no cost" end
    if not allPriced and r.cost ~= nil then v[#v + 1] = "a material is unpriced and the route still states a full cost" end
    return v
end

--- Totals equal the sum of the steps (crafts; costs with what the steps need first).
function I.totals(e)
    local v, r = {}, e.route
    local crafts, cost = 0, 0
    for _, s in ipairs(r.steps or {}) do
        crafts = crafts + (s.crafts or 0)
        cost = cost + (s.cost or 0)
        for _, t in ipairs(s.prereqs or {}) do cost = cost + (t.cost or 0) end
    end
    if r.crafts ~= crafts then v[#v + 1] = ("route.crafts %s, the steps add up to %d"):format(tostring(r.crafts), crafts) end
    if r.knownCost and math.abs(r.knownCost - cost) > 1e-6 * max(1, cost) then
        v[#v + 1] = ("route.knownCost %.2f, the steps and what they need first add up to %.2f"):format(r.knownCost, cost)
    end
    if r.cost and math.abs(r.cost - cost) > 1e-6 * max(1, cost) then
        v[#v + 1] = ("route.cost %.2f, the steps and what they need first add up to %.2f"):format(r.cost, cost)
    end
    if r.from and r.from ~= (e.opts.from or 1) then v[#v + 1] = ("route.from %s, asked from %s"):format(tostring(r.from), tostring(e.opts.from)) end
    return v
end

--- The route's stated cost against what its list spends. However the planner shares the cost out between
--- a make-first step and the steps that use what it made, the whole is no less than what the list buys
--- less what a vendor pays for everything made and not used up by the route ("never a gain": a craft that
--- sells above its materials is free, not income), and no more than what the list buys. Checked where
--- every step is priced and nothing in the bags is discounted.
function I.spend(e)
    local v, SW, o, r = {}, e.SW, e.opts, e.route
    if o.haveMats or r.cost == nil then return v end
    local bySpell = L.rows(SW, e.prof)
    local steps = r.steps or {}
    local bought, sold, stated = 0, 0, 0
    for i, s in ipairs(steps) do
        local row = bySpell[s.spell]
        if not row or s.cost == nil or not finite(s.crafts) then return v end
        stated = stated + s.cost
        for _, m in ipairs(s.mats or {}) do
            if m.priceSource ~= "made" then
                if m.unit == nil then return v end
                -- a step that makes its own intermediates is costed by the craft, its list in whole crafts
                -- of each (Solver.MatCount): the cost's own basis here
                bought = bought + (s.make and m.per * s.crafts or (m.count or 0)) * m.unit
            end
        end
        local facts = row[F_ITEM] > 0 and SW.Data.items and SW.Data.items[row[F_ITEM]]
        local each = (facts and not facts[4]) and facts[2] or 0
        local made = s.crafts * max(1, row[F_QTY])
        if s.madeFor then
            -- only the units beyond what later steps take ready made are there to sell
            local used = 0
            for k = i + 1, #steps do
                for _, m in ipairs(steps[k].mats or {}) do
                    if m.id == s.item and m.priceSource == "made" then used = used + (m.count or 0) end
                end
            end
            made = max(0, made - max(0, used - ((o.held and o.held[s.item]) or 0)))
        end
        sold = sold + made * each
    end
    local tol = 1e-6 * max(1, bought) + 0.01 * #steps
    if stated < bought - sold - tol then
        v[#v + 1] = ("the steps say %.0fc; the list buys %.0fc and a vendor pays %.0fc for what is made and not used: %.0fc spent")
            :format(stated, bought, sold, bought - sold)
    elseif stated > bought + tol then
        v[#v + 1] = ("the steps say %.0fc; the whole list costs %.0fc"):format(stated, bought)
    end
    return v
end

--- A step costs what its list says: its materials at the cheapest price known (vendor or auction), less
--- what a vendor pays for the crafts, never under nothing. Skipped where owned materials are discounted.
function I.stepcost(e)
    local v, SW, o = {}, e.SW, e.opts
    if o.haveMats then return v end
    local bySpell = L.rows(SW, e.prof)
    for _, s in ipairs(e.route.steps or {}) do
        local row = bySpell[s.spell]
        local sum, counted, known = 0, 0, true
        for _, m in ipairs(s.mats or {}) do
            if m.priceSource == "unknown" or m.unit == nil then
                known = false
            else
                sum = sum + m.per * m.unit
                counted = counted + (m.count or 0) * m.unit
                local ah = o.market and o.market(m.id)
                local vendor = vendorPrice(SW, o, m.id)
                local cheapest = min(ah and ah > 0 and ah or huge, vendor or huge)
                if m.priceSource == "ah" and m.unit ~= ah then
                    v[#v + 1] = ("%s: %s at %.0fc, the auction price is %s"):format(where(s), L.item(m.id), m.unit, tostring(ah))
                elseif m.priceSource == "vendor" and m.unit ~= vendor then
                    v[#v + 1] = ("%s: %s at %.0fc, the vendor asks %s"):format(where(s), L.item(m.id), m.unit, tostring(vendor))
                elseif m.priceSource ~= "made" and m.unit > cheapest + 1e-6 then
                    v[#v + 1] = ("%s: %s at %.0fc when %.0fc buys one"):format(where(s), L.item(m.id), m.unit, cheapest)
                end
            end
        end
        if known and s.cost and row and finite(s.crafts) then
            local facts = row[F_ITEM] > 0 and SW.Data.items and SW.Data.items[row[F_ITEM]]
            local sale = (facts and not facts[4]) and facts[2] * row[F_QTY] or 0
            local tol = 1e-6 * max(1, sum * s.crafts) + 0.01
            if s.madeFor then
                -- A make-first step costs at most its materials and never under nothing. How much less is the
                -- planner's bookkeeping, and it has changed: 1.5.3 charged the materials in full (less the sale
                -- of the ones made for skill) and threw away what the users' sales left over; since then the
                -- step is credited that surplus. Either way the route as a whole has to add up: I.spend.
                local hi = sum * s.crafts
                if s.cost > hi + tol or s.cost < -tol then
                    v[#v + 1] = ("%s costs %.0fc; its materials say 0-%.0fc"):format(where(s), s.cost, hi)
                end
            else
                local want = max(0, sum - sale) * s.crafts
                if math.abs(s.cost - want) > tol then
                    v[#v + 1] = ("%s costs %.0fc; %d crafts at materials %.0fc less %.0fc from a vendor is %.0fc")
                        :format(where(s), s.cost, s.crafts, sum, sale, want)
                end
            end
        end
        -- the list is whole crafts of everything: never fewer units than the crafts take
        if row and not s.make then
            for _, m in ipairs(s.mats or {}) do
                if math.abs((m.count or 0) - m.per * s.crafts) > 1e-6 then
                    v[#v + 1] = ("%s lists %s x%s for %d crafts at %s each"):format(where(s), L.item(m.id), tostring(m.count),
                        s.crafts, tostring(m.per))
                end
            end
        end
    end
    return v
end

--- "Make first" steps make what later steps consume: every unit the rest of the route takes ready made,
--- less what the character holds, and nothing a later step lists as made comes from nowhere.
function I.madefirst(e)
    local v, steps, o = {}, e.route.steps or {}, e.opts
    local held = o.held or o.haveMats or {}
    local madeAt = {}
    for i, s in ipairs(steps) do
        if s.madeFor then
            if madeAt[s.item] then v[#v + 1] = ("%s: %s is made first twice"):format(where(s), L.item(s.item)) end
            madeAt[s.item] = i
            local need = 0
            for k = i + 1, #steps do
                for _, m in ipairs(steps[k].mats or {}) do
                    if m.id == s.item then
                        need = need + (m.count or 0)
                        if m.priceSource ~= "made" then
                            v[#v + 1] = ("%s buys %s that %s made first"):format(where(steps[k]), L.item(m.id), where(s))
                        end
                    end
                end
                for _, m in ipairs(steps[k].make or {}) do
                    if m.item == s.item then
                        v[#v + 1] = ("%s makes %s on the way after %s made them first"):format(where(steps[k]), L.item(m.item), where(s))
                    end
                end
            end
            local qty = max(1, s.qty or 1)
            local have = held[s.item] or 0
            local forRoute = ceil(max(0, need - have) / qty - 1e-6)
            local extra = (s.madeFor.extra or 0) / qty
            if need <= 0 then
                v[#v + 1] = ("%s makes %s first and no later step uses one"):format(where(s), L.item(s.item))
            elseif s.madeFor.need ~= need then
                v[#v + 1] = ("%s says the route uses %s; later steps list %s"):format(where(s), tostring(s.madeFor.need), tostring(need))
            elseif math.abs(s.crafts - (forRoute + extra)) > 1e-6 then
                v[#v + 1] = ("%s: %d crafts; the %d later steps use (less %d held) take %d, plus %d for skill")
                    :format(where(s), s.crafts, need, have, forRoute, extra)
            end
        end
        for _, m in ipairs(s.mats or {}) do
            if m.priceSource == "made" then
                if not madeAt[m.id] then
                    v[#v + 1] = ("%s lists %s as made earlier, and no earlier step makes them"):format(where(s), L.item(m.id))
                elseif m.unit ~= 0 then
                    v[#v + 1] = ("%s charges for %s an earlier step made"):format(where(s), L.item(m.id))
                end
            end
        end
    end
    return v
end

--- The luck setting keeps its promise and stays sane: z never under the per-step z of the setting, the
--- list lasting at least as often as the setting says.
local LUCK_Z = { good = -1.2816, average = 0, bad = 1.2816 }
local LUCK_Q = { good = 0.1, average = 0.5, bad = 0.9 }
function I.luck(e)
    local v, r = {}, e.route
    if #(r.steps or {}) == 0 then return v end
    local luck = e.SW.Solver.Luck and e.SW.Solver.Luck() or "average"
    if not finite(r.luckZ) then return { "route.luckZ is " .. tostring(r.luckZ) } end
    if r.luckZ < LUCK_Z[luck] - 1e-9 then v[#v + 1] = ("z %.3f under the setting's own %.3f"):format(r.luckZ, LUCK_Z[luck]) end
    if not finite(r.listOdds) or r.listOdds < LUCK_Q[luck] - 1e-9 then
        v[#v + 1] = ("the list lasts in %s of runs; %s promises %.0f%%"):format(tostring(r.listOdds), luck, LUCK_Q[luck] * 100)
    end
    for _, s in ipairs(r.steps) do
        if s.luckZ ~= r.luckZ then v[#v + 1] = ("%s counted at z %s, the route at %s"):format(where(s), tostring(s.luckZ), tostring(r.luckZ)) break end
    end
    return v
end

---------------------------------------------------------------------------------------------- playing a route

--- Plays a route craft by craft with the real odds, `runs` times, and returns the share of runs in which
--- the shopping list (what the route says to buy) lasted to the target. Independent of the solver's own
--- sampler: its own random numbers, and every craft tossed one at a time. A make-first step makes what
--- the later steps really used that run (it is topped up from the list's materials, like the player would).
function L.playList(e, runs, seed)
    local SW, route = e.SW, e.route
    local bySpell = L.rows(SW, e.prof)
    local rnd = L.rng(seed or 4711)
    local planned = L.shopping(route)
    local steps = route.steps or {}
    local lasted, shortOf = 0, {}
    for _ = 1, runs do
        local use, made, rank = {}, {}, (e.opts.from or 1)
        for _, s in ipairs(steps) do
            local row = bySpell[s.spell]
            local yellow, grey = colours(row, e.opts)
            local ups = max(1, row[F_UPS])
            if s.madeFor then
                -- its crafts are fixed by what the route uses; the skill they give is luck
                for _ = 1, s.crafts do
                    if rnd() < L.chance(yellow, grey, rank) then rank = rank + ups end
                end
            else
                local n = 0
                while rank < s.to and n < 100000 do
                    n = n + 1
                    -- its intermediates first, each a toss of its own, then the craft itself
                    for _, m in ipairs(s.make or {}) do
                        local mrow = bySpell[m.spell]
                        local my, mg = colours(mrow, e.opts)
                        local whole = floor(m.per)
                        local tosses = whole + ((rnd() < m.per - whole) and 1 or 0)
                        for _ = 1, tosses do
                            if rnd() < L.chance(my, mg, rank) then rank = rank + max(1, mrow[F_UPS]) end
                        end
                    end
                    if rnd() < L.chance(yellow, grey, rank) then rank = rank + ups end
                end
                for _, m in ipairs(s.mats or {}) do
                    local t = m.priceSource == "made" and made or use
                    t[m.id] = (t[m.id] or 0) + m.per * n
                end
            end
        end
        for _, s in ipairs(steps) do
            if s.madeFor then
                local qty = max(1, s.qty or 1)
                local have = s.madeFor.have or 0
                local crafts = ceil(max(0, (made[s.item] or 0) - have) / qty - 1e-6) + (s.madeFor.extra or 0) / qty
                for _, m in ipairs(s.mats or {}) do use[m.id] = (use[m.id] or 0) + m.per * crafts end
            end
        end
        local ok = true
        for id, n in pairs(use) do
            if n > (planned[id] or 0) + 1e-6 then
                ok = false
                shortOf[id] = (shortOf[id] or 0) + 1
            end
        end
        if ok then lasted = lasted + 1 end
    end
    return lasted / runs, shortOf
end

---------------------------------------------------------------------------------------------- synthetic data

--- A profession of our own in a fresh SW: `recipes` are rows in the data format, `items` the item facts
--- (vendor price, sell price, stack, bop, level) for anything they name. Returns SW and its skill line.
L.SYNTH = 9001
function L.synth(recipes, items, settings)
    local SW = L.newSW(true, settings)
    SW.Data.professions[L.SYNTH] = { "Synthetic", recipes }
    for id, facts in pairs(items or {}) do SW.Data.items[id] = facts end
    return SW, L.SYNTH
end

--- One recipe row: R{ spell, item, yellow, grey, mats = {id, n, ...}, qty, learn, ups, src, ritem, tools }
function L.R(t)
    return { t[1], t.item or 0, t.qty or 1, t.learn or 0, t.yellow, t.grey, t.ups or 1, t.src or "a", t.station or 0,
             t.mats or {}, t.ritem or 0, t.camp or false, t.tools or {} }
end


---------------------------------------------------------------------------------------------- more situations

function L.knownAll(SW, prof)
    local known = {}
    for _, r in ipairs(SW.Data.professions[prof][2]) do known[r[F_SPELL]] = true end
    return known
end

--- What following `route` to rank `cut` leaves the character with: the recipes it used or bought (and
--- those of what it made on the way), the tools and stations it listed, and the intermediates made first
--- that the steps from `cut` on take ready made. `cut` is a step boundary, or a rank inside a step that
--- is not a make-first step (that step's whole share of the intermediates is then held).
function L.carry(route, cut)
    local known, owned, held = {}, {}, {}
    for _, s in ipairs(route.steps or {}) do
        if s.from < cut then
            known[s.spell] = true
            for _, m in ipairs(s.make or {}) do known[m.spell] = true end
            for _, t in ipairs(s.prereqs or {}) do
                if t.item and (t.tool or t.station) then owned[t.item] = true end
                if t.recipe and t.spell then known[t.spell] = true end
            end
            if s.madeFor then
                local need = 0
                for _, later in ipairs(route.steps) do
                    if later ~= s and later.to > cut then
                        for _, m in ipairs(later.mats or {}) do
                            if m.id == s.item and m.priceSource == "made" then need = need + (m.count or 0) end
                        end
                    end
                end
                if need > 0 then held[s.item] = need end
            end
        end
    end
    return known, owned, held
end

--- The same data with every profession's recipes listed in another order (deterministic): a route must
--- not depend on the order the recipes happen to be read in.
function L.shuffledSW(seed, settings)
    local SW = L.newSW(true, settings)
    local rnd = L.rng(seed)
    for _, prof in ipairs(L.PROFS) do
        local list = SW.Data.professions[prof][2]
        for i = #list, 2, -1 do
            local j = 1 + floor(rnd() * i)
            list[i], list[j] = list[j], list[i]
        end
    end
    return SW
end

--- A copy of an options table one level deep (tables inside are copied, functions shared), to see
--- afterwards whether a solve wrote to its inputs.
function L.snapshot(opts)
    local out = {}
    for k, v in pairs(opts) do
        if type(v) == "table" then
            local t = {}
            for k2, v2 in pairs(v) do t[k2] = v2 end
            out[k] = t
        else
            out[k] = v
        end
    end
    return out
end

function L.sameSnapshot(opts, snap)
    for k, v in pairs(opts) do
        local w = snap[k]
        if type(v) == "table" then
            if type(w) ~= "table" then return false, tostring(k) end
            for k2, v2 in pairs(v) do if w[k2] ~= v2 then return false, tostring(k) .. "." .. tostring(k2) end end
            for k2 in pairs(w) do if v[k2] == nil then return false, tostring(k) .. "." .. tostring(k2) end end
        elseif w ~= v then
            return false, tostring(k)
        end
    end
    for k in pairs(snap) do if opts[k] == nil then return false, tostring(k) end end
    return true
end

---------------------------------------------------------------------------------------------- more invariants

--- Nothing left to chance, nothing left over: a step whose recipe is orange over all of it - and whatever
--- it makes on the way orange too, or grey throughout - takes exactly the fewest crafts its points can,
--- whatever the luck setting ("Linen Cloak 1-20 is 10 cloaks, not 19").
function I.sure(e)
    local v, SW = {}, e.SW
    local bySpell = L.rows(SW, e.prof)
    for _, s in ipairs(e.route.steps or {}) do
        local row = bySpell[s.spell]
        if row and not s.madeFor and s.to > s.from and finite(s.crafts) then
            local yellow, grey = colours(row, e.opts)
            local ups = max(1, row[F_UPS])
            local sure, fewest, rank = true, 0, s.from
            while rank < s.to and sure do
                if L.chance(yellow, grey, rank) < 1 then sure = false end
                local most = 1
                for _, m in ipairs(s.make or {}) do
                    local mrow = bySpell[m.spell]
                    if not mrow then
                        sure = false
                    else
                        local my, mg = colours(mrow, e.opts)
                        local q = L.chance(my, mg, rank)
                        if q > 0 and q < 1 then sure = false end
                        if q > 0 then most = most + m.per * max(1, mrow[F_UPS]) / ups end
                    end
                end
                fewest = fewest + 1 / most
                rank = rank + ups
            end
            if sure and s.crafts ~= ceil(fewest - 1e-6) then
                v[#v + 1] = ("%s: %d crafts for %d sure points; they take exactly %d"):format(where(s), s.crafts,
                    s.to - s.from, ceil(fewest - 1e-6))
            end
        end
    end
    return v
end

--- Everything on a step's list can be had: bought (auction or vendor), made by an earlier make-first
--- step, or honestly unknown. A line at a "craft" price is none of these: an intermediate nobody is
--- asked to buy at that price, that no step makes, whose own crafts and materials are not on the route.
function I.listed(e)
    local v = {}
    for _, s in ipairs(e.route.steps or {}) do
        for _, m in ipairs(s.mats or {}) do
            local src = m.priceSource
            if src ~= "ah" and src ~= "vendor" and src ~= "made" and src ~= "unknown" then
                local ah = e.opts.market and e.opts.market(m.id)
                v[#v + 1] = ("%s lists %s x%s at a %s price of %.0fc (auction: %s) - not bought, not made by any step")
                    :format(where(s), L.item(m.id), tostring(m.count), tostring(src), m.unit or -1, tostring(ah))
            end
        end
    end
    return v
end


--- A recipe's spell / an item's id by its name in the data files' comments (errors when it is not there:
--- a test that names a recipe the data no longer has must say so, not pass quietly).
local spellByName, itemByName
function L.spellId(name)
    if not spellByName then
        spellByName = {}
        for id, n in pairs(L.spellNames) do
            if not spellByName[n] or id < spellByName[n] then spellByName[n] = id end
        end
    end
    return spellByName[name] or error("no recipe called " .. name .. " in Data/Recipes.lua", 2)
end
function L.itemId(name)
    if not itemByName then
        itemByName = {}
        for id, n in pairs(L.itemNames) do
            if not itemByName[n] or id < itemByName[n] then itemByName[n] = id end
        end
    end
    return itemByName[name] or error("no item called " .. name .. " in Data/Items.lua", 2)
end


--- The crafts a route's skill takes on average (each point 1 / its chance, intermediates made on the way
--- counted as points), plus its make-first crafts as they stand: what "Average" used to buy, per step.
function L.expectedCrafts(e)
    local SW = e.SW
    local bySpell = L.rows(SW, e.prof)
    local total = 0
    for _, s in ipairs(e.route.steps or {}) do
        local row = bySpell[s.spell]
        if s.madeFor or not row then
            total = total + (s.crafts or 0)
        else
            local ups, rank = max(1, row[F_UPS]), s.from
            while rank < s.to do
                local mean = perCraft(SW, e, s, row, rank, bySpell)
                if mean <= 0 then return nil end
                total = total + 1 / mean
                rank = rank + ups
            end
        end
    end
    return total
end

--- What a route tells the player to do and buy, prices aside: each step's skill, recipe, crafts and counts.
function L.listSig(route)
    local parts = {}
    for _, s in ipairs(route and route.steps or {}) do
        local mats = {}
        for _, m in ipairs(s.mats or {}) do
            mats[#mats + 1] = ("%d*%s%s"):format(m.id, tostring(m.count), m.priceSource == "made" and "m" or "")
        end
        table.sort(mats)
        parts[#parts + 1] = ("%d-%d:%d:x%s[%s]"):format(s.from, s.to, s.spell, tostring(s.crafts), table.concat(mats, ","))
    end
    return table.concat(parts, " ")
end

--- The make-first step for `item`, if the route has one.
function L.madeFirst(route, item)
    for i, s in ipairs(route and route.steps or {}) do
        if s.madeFor and s.item == item then return s, i end
    end
end


--- What a route costs when each step takes its average crafts (L.expectedCrafts): the gold, and the
--- crafts. Unlike route.cost and route.crafts these do not move with the luck setting or with how the
--- whole-list luck is worked out, so two solvers' routes can be compared on them. nil when a step has
--- no price.
function L.expectedCost(e)
    local SW = e.SW
    local bySpell = L.rows(SW, e.prof)
    local gold, crafts = 0, 0
    for _, s in ipairs(e.route.steps or {}) do
        local row = bySpell[s.spell]
        if s.cost == nil then return nil end
        if s.madeFor or not row or (s.crafts or 0) <= 0 then
            gold, crafts = gold + s.cost, crafts + (s.crafts or 0)
        else
            local n, ups, rank = 0, max(1, row[F_UPS]), s.from
            while rank < s.to do
                local mean = perCraft(SW, e, s, row, rank, bySpell)
                if mean <= 0 then return nil end
                n = n + 1 / mean
                rank = rank + ups
            end
            local each = 1
            for _, m in ipairs(s.make or {}) do each = each + m.per end     -- its intermediates are crafts too
            gold, crafts = gold + s.cost / s.crafts * n, crafts + n * each
        end
        for _, t in ipairs(s.prereqs or {}) do gold = gold + (t.cost or 0) end
    end
    return gold, crafts
end

return L
