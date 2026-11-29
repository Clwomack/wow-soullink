-- The table the gold-against-crafts decision needs: every profession 1-300 planned with CRAFT_TIME set
-- to each of a list of values, and what the route then takes. Run from the repo root:
--   lua5.1 tests/solver_table.lua                  the harness's plain options, tests/prices/latest.lua
--   lua5.1 tests/solver_table.lua game             the options the game builds (trainer visits, stations)
--   lua5.1 tests/solver_table.lua plain 100,250    per profession for these values only
--   lua5.1 tests/solver_table.lua game hours       the average over latest.lua and every snapshot of
--                                                  tests/prices/hourly.lua (24 price lists): the table in
--                                                  the comment above CRAFT_TIME in Core/Solver.lua.
--                                                  One hour's prices put a knee in the curve that the
--                                                  next hour's put somewhere else; the average has none.
--   lua5.1 tests/solver_table.lua game 100,300 hours     both
--   PI_ROOT=<another copy of the addon> ...        that copy instead (one without the new route fields
--                                                  prints what it has: "-" where a field is missing)
-- LuaJIT runs it too (the same routes, several times faster: worth it for `hours`).
-- Columns: expected = no allowance for luck (z = 0): gold as the plan reckons it (steps + what they need
-- first; a craft that pays for itself free), net gold (the list less vendor sales), crafts, casts (with
-- intermediates); planned = with the "average" luck allowance: crafts, casts, gold; z = the route-wide z
-- (the highest of any profession, on any of the price lists).
-- Last column: what a cast saved costs against the row above, in silver - the rise in expected gold
-- (plan) over the fall in expected casts.
local H = dofile("tests/harness.lua")
local okLib, L = pcall(function() return assert(loadfile("tests/regress_lib.lua"))("tests") end)
local env, list, hours = "plain", nil, false
for _, a in ipairs(arg) do
    if a == "game" or a == "plain" then env = a
    elseif a == "hours" then hours = true
    elseif a:find("^[%d,]+$") then list = a
    else io.stderr:write("unknown argument " .. a .. " (see the head of tests/solver_table.lua)\n") os.exit(2) end
end
local CTS = { 0, 25, 50, 100, 150, 200, 250, 300, 400, 500, 1000 }
local DETAIL = { [100] = true, [300] = true }
if list then
    CTS, DETAIL = {}, {}
    for v in list:gmatch("%d+") do CTS[#CTS + 1] = tonumber(v) DETAIL[tonumber(v)] = true end
end
local PROFS = { 129, 164, 165, 171, 185, 197, 202, 333 }
local SNAPS = { H.loadPrices("tests/prices/latest.lua") }
if hours then
    for _, h in ipairs(dofile("tests/prices/hourly.lua")) do SNAPS[#SNAPS + 1] = h[2] end
end
local fh = assert(io.open(H.ROOT .. "/Core/Solver.lua", "rb"))
local shipped = tonumber(fh:read("*a"):match("local CRAFT_TIME = (%d+)"))
fh:close()

local function g(c) return c and ("%.2f"):format(c / 10000) or "-" end
local function n(v) return v and ("%.0f"):format(v) or "-" end
local rows, detail = {}, {}
local prev
for _, ct in ipairs(CTS) do
    local patch = ct ~= shipped and { ["Core/Solver.lua"] = { { "local CRAFT_TIME = " .. shipped, "local CRAFT_TIME = " .. ct } } } or nil
    local SW = H.newSW({}, patch)
    if env == "game" then H.load({ "Data/RecipeVendors.lua", "Data/Smelting.lua", "Data/TrainerRanks.lua" }, SW) end
    local sum, has = { 0, 0, 0, 0, 0, 0, 0 }, { true, true, true, true, true, true, true }
    local zMax = 0
    for _, prof in ipairs(PROFS) do
        local own, ownHas, z = { 0, 0, 0, 0, 0, 0, 0 }, { true, true, true, true, true, true, true }, 0
        for _, prices in ipairs(SNAPS) do
            local opts = (env == "game" and okLib) and L.gameOpts(SW, prof, prices, 1, 300) or H.opts(prices, 1, 300)
            local r = SW.Solver.Solve(prof, opts)
            local v = { r.expectedCost, r.gold, r.expectedCrafts, r.expectedCasts, r.crafts, r.casts, r.cost or r.knownCost }
            for i = 1, 7 do
                if v[i] then own[i] = own[i] + v[i] / #SNAPS else ownHas[i] = false end
            end
            z = math.max(z, r.luckZ or 0)
        end
        for i = 1, 7 do
            if ownHas[i] then sum[i] = sum[i] + own[i] else has[i] = false end
        end
        zMax = math.max(zMax, z)
        if DETAIL[ct] then
            local function o(i, fmt) return ownHas[i] and fmt(own[i]) or "-" end
            detail[#detail + 1] = ("| %d | %s | %s | %s | %s | %s | %s | %s | %s | %.2f |"):format(ct, SW.Data.professions[prof][1],
                o(1, g), o(2, g), o(3, n), o(4, n), o(5, n), o(6, n), o(7, g), z)
        end
    end
    local function s(i, fmt) return has[i] and fmt(sum[i]) or "-" end
    local price = "-"
    if prev and has[1] and has[4] and prev[1] and prev[4] and prev[4] - sum[4] >= 0.5 then
        price = ("%.1f"):format((sum[1] - prev[1]) / (prev[4] - sum[4]) / 100)
    end
    rows[#rows + 1] = ("| %d%s | %s | %s | %s | %s | %s | %s | %s | %.2f | %s |"):format(ct, ct == shipped and "*" or "", s(1, g), s(2, g), s(3, n), s(4, n),
        s(5, n), s(6, n), s(7, g), zMax, price)
    prev = { has[1] and sum[1] or nil, nil, nil, has[4] and sum[4] or nil }
end
print(("All eight professions, skill 1-300, %s options, %s, %s (%s). * = the shipped CRAFT_TIME."):format(env,
    hours and ("the average of %d price lists (tests/prices/latest.lua and hourly.lua)"):format(#SNAPS) or "tests/prices/latest.lua",
    H.ROOT, jit and jit.version or _VERSION))
print("| CRAFT_TIME | expected gold (plan) | expected gold (net) | expected crafts | expected casts | planned crafts | planned casts | planned gold | highest z | silver a cast saved |")
print("|---|---|---|---|---|---|---|---|---|---|")
for _, line in ipairs(rows) do print(line) end
print("")
print("| CRAFT_TIME | profession | expected gold (plan) | expected gold (net) | expected crafts | expected casts | planned crafts | planned casts | planned gold | z |")
print("|---|---|---|---|---|---|---|---|---|---|")
for _, line in ipairs(detail) do print(line) end
