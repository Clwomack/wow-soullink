-- The table the gold-against-crafts decision needs: every profession 1-300 planned with CRAFT_TIME set
-- to each of a list of values, and what the route then takes. Run from the repo root:
--   lua5.1 tests/solver_table.lua                  the harness's plain options, tests/prices/latest.lua
--   lua5.1 tests/solver_table.lua game             the options the game builds (trainer visits, stations)
--   lua5.1 tests/solver_table.lua plain 100,250    per profession for these values only
--   PI_ROOT=<another copy of the addon> ...        that copy instead (one without the new route fields
--                                                  prints what it has: "-" where a field is missing)
-- Columns: expected = no allowance for luck (z = 0): gold as the plan reckons it (steps + what they need
-- first; a craft that pays for itself free), net gold (the list less vendor sales), crafts, casts (with
-- intermediates); planned = with the "average" luck allowance: crafts, casts, gold; z = the route-wide z.
local H = dofile("tests/harness.lua")
local okLib, L = pcall(function() return assert(loadfile("tests/regress_lib.lua"))("tests") end)
local env = arg[1] == "game" and "game" or "plain"
local CTS = { 0, 25, 50, 100, 150, 200, 250, 300, 400, 500, 1000 }
local DETAIL = { [100] = true, [250] = true }
if arg[2] then
    CTS, DETAIL = {}, {}
    for v in arg[2]:gmatch("%d+") do CTS[#CTS + 1] = tonumber(v) DETAIL[tonumber(v)] = true end
end
local PROFS = { 129, 164, 165, 171, 185, 197, 202, 333 }
local prices = H.loadPrices("tests/prices/latest.lua")
local fh = assert(io.open(H.ROOT .. "/Core/Solver.lua", "rb"))
local shipped = tonumber(fh:read("*a"):match("local CRAFT_TIME = (%d+)"))
fh:close()

local function g(c) return c and ("%.2f"):format(c / 10000) or "-" end
local function n(v) return v and ("%d"):format(v) or "-" end
local rows, detail = {}, {}
for _, ct in ipairs(CTS) do
    local patch = ct ~= shipped and { ["Core/Solver.lua"] = { { "local CRAFT_TIME = " .. shipped, "local CRAFT_TIME = " .. ct } } } or nil
    local SW = H.newSW({}, patch)
    if env == "game" then H.load({ "Data/RecipeVendors.lua", "Data/Smelting.lua", "Data/TrainerRanks.lua" }, SW) end
    local sum, has = { 0, 0, 0, 0, 0, 0, 0 }, { true, true, true, true, true, true, true }
    local zMax = 0
    for _, prof in ipairs(PROFS) do
        local opts = (env == "game" and okLib) and L.gameOpts(SW, prof, prices, 1, 300) or H.opts(prices, 1, 300)
        local r = SW.Solver.Solve(prof, opts)
        local v = { r.expectedCost, r.gold, r.expectedCrafts, r.expectedCasts, r.crafts, r.casts, r.cost or r.knownCost }
        for i = 1, 7 do
            if v[i] then sum[i] = sum[i] + v[i] else has[i] = false end
        end
        zMax = math.max(zMax, r.luckZ or 0)
        if DETAIL[ct] then
            detail[#detail + 1] = ("| %d | %s | %s | %s | %s | %s | %s | %s | %s | %.2f |"):format(ct, SW.Data.professions[prof][1],
                g(v[1]), g(v[2]), n(v[3]), n(v[4]), n(v[5]), n(v[6]), g(v[7]), r.luckZ or 0)
        end
    end
    local function s(i, fmt) return has[i] and fmt(sum[i]) or "-" end
    rows[#rows + 1] = ("| %d%s | %s | %s | %s | %s | %s | %s | %s | %.2f |"):format(ct, ct == shipped and "*" or "", s(1, g), s(2, g), s(3, n), s(4, n),
        s(5, n), s(6, n), s(7, g), zMax)
end
print(("All eight professions, skill 1-300, %s options, tests/prices/latest.lua, %s (%s). * = the shipped CRAFT_TIME."):format(env, H.ROOT, jit and jit.version or _VERSION))
print("| CRAFT_TIME | expected gold (plan) | expected gold (net) | expected crafts | expected casts | planned crafts | planned casts | planned gold | highest z |")
print("|---|---|---|---|---|---|---|---|---|")
for _, line in ipairs(rows) do print(line) end
print("")
print("| CRAFT_TIME | profession | expected gold (plan) | expected gold (net) | expected crafts | expected casts | planned crafts | planned casts | planned gold | z |")
print("|---|---|---|---|---|---|---|---|---|---|")
for _, line in ipairs(detail) do print(line) end
