-- Plans every crafting profession 1-300 and prints each route: lua5.1 tests/run_routes.lua [prices.lua] [verbose]
local H = dofile("tests/harness.lua")
local SW = H.newSW()
local prices = arg[1] and arg[1] ~= "-" and H.loadPrices(arg[1]) or nil
local verbose = arg[2]
local spells = H.names()
local ids = {}
for id in pairs(SW.Data.professions) do ids[#ids + 1] = id end
table.sort(ids)
local totC, totN, totT = 0, 0, 0
for _, prof in ipairs(ids) do
    local name = SW.Data.professions[prof][1]
    local t0 = os.clock()
    local ok, route = pcall(SW.Solver.Solve, prof, H.opts(prices, 1, 300))
    local dt = os.clock() - t0
    if not ok then
        print(("%-16s ERROR %s"):format(name, tostring(route)))
    elseif not (route and route.steps) then
        print(("%-16s no route"):format(name))
    else
        local crafts, cost, last = 0, 0, 1
        for _, s in ipairs(route.steps) do
            crafts = crafts + (s.crafts or 0)
            cost = cost + (s.cost or 0)
            if s.to and s.to > last then last = s.to end
            if verbose then
                print(("   %3d-%3d %-34s x%-4d %9.2fg%s"):format(s.from or 0, s.to or 0,
                    (spells[s.spell] or tostring(s.spell)):sub(1, 34), s.crafts or 0, (s.cost or 0) / 10000,
                    s.make and "  (make first)" or ""))
            end
        end
        print(("%-16s %2d steps  reaches %3d  %5d crafts  %9.2fg  solve %.3fs"):format(
            name, #route.steps, last, crafts, cost / 10000, dt))
        totC, totN, totT = totC + cost, totN + crafts, totT + dt
    end
end
print(("TOTAL %d crafts  %.2fg  %.3fs"):format(totN, totC / 10000, totT))
