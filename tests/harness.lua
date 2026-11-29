-- Headless harness: loads Project Income's data and route solver outside the game (Lua 5.1 / LuaJIT).
-- Usage:  local H = dofile("tests/harness.lua")  (run from the repo root, or set PI_ROOT)
local H = {}
local ROOT = os.getenv("PI_ROOT") or "ProjectIncome"
H.ROOT = ROOT

-- patches: { ["Core/Solver.lua"] = { { "plain text to find", "replacement" }, ... } }. Each find must match
-- exactly once (plain text, not a pattern), so a sweep over a constant fails loudly if the source moved.
function H.load(files, SW, patches)
    SW = SW or {}
    for _, f in ipairs(files) do
        local path = ROOT .. "/" .. f
        local chunk, err
        local edits = patches and patches[f]
        if edits then
            local fh = assert(io.open(path, "rb"))
            local src = fh:read("*a")
            fh:close()
            for _, e in ipairs(edits) do
                local a, b = src:find(e[1], 1, true)
                assert(a, "patch text not found in " .. f .. ": " .. e[1])
                assert(not src:find(e[1], b + 1, true), "patch text matches twice in " .. f .. ": " .. e[1])
                src = src:sub(1, a - 1) .. e[2] .. src:sub(b + 1)
            end
            chunk, err = loadstring(src, "@" .. path)
        else
            chunk, err = loadfile(path)
        end
        if not chunk then error(err) end
        chunk("ProjectIncome", SW)
    end
    return SW
end

-- The minimum of Core.lua the solver reads.
-- e.g. H.newSW(nil, { ["Core/Solver.lua"] = { { "local CRAFT_TIME = 100", "local CRAFT_TIME = 300" } } })
function H.newSW(settings, patches)
    local SW = { MAX_RANK = 300 }
    SW.STATION_CRAFT = {
        [2248] = { 1263005, 279970 }, [2249] = { 1263031, 279941 }, [2250] = { 1263032, 279943 },
        [2256] = { 1263056, 279985 }, [2257] = { 1263067, 279982 }, [2261] = { 1263073, 279955 },
        [2263] = { 1263078, 279990 }, [2264] = { 1263079, 279945 }, [2265] = { 1263080, 279959 },
        [2266] = { 1263082, 279987 }, [2267] = { 1263083, 279989 },
    }
    local s = settings or {}
    SW.Settings = function() return s end
    H.load({ "Data/Recipes.lua", "Data/Items.lua", "Core/Solver.lua" }, SW, patches)
    return SW
end

-- prices: table itemID -> copper (market). Returns opts for a fresh character.
function H.opts(prices, from, to, extra)
    local o = {
        from = from or 1, to = to or 300, realRank = from or 1,
        breaks = {}, known = {}, learnRanks = {}, vendorPrices = {},
        market = function(id) return prices and prices[id] end,
        stationRank = {}, owned = {}, buyRecipes = true, faction = "Alliance",
    }
    if extra then for k, v in pairs(extra) do o[k] = v end end
    return o
end

function H.loadPrices(path)
    local f = loadfile(path)
    return f and f() or nil
end

-- name comments from the generated data files: spell -> name, item -> name
function H.names()
    local spells, items = {}, {}
    for line in io.lines(ROOT .. "/Data/Recipes.lua") do
        local spell, name = line:match("^%s*{%s*(%d+),.-%-%-%s*(.-)%s*$")
        if spell then spells[tonumber(spell)] = name end
    end
    for line in io.lines(ROOT .. "/Data/Items.lua") do
        local id, name = line:match("^%s*%[(%d+)%]%s*=.-%-%-%s*(.-)%s*$")
        if id then items[tonumber(id)] = name end
    end
    return spells, items
end

return H
