-- A fake WoW client, good enough to load ALL of Project Income under plain lua5.1 / luajit and drive it:
--
--     local Stub = dofile("tests/wowstub.lua")            -- run from the repo root (or set PI_ROOT)
--     local C = Stub.new({ professions = { [197] = { rank = 1, max = 75 } } })
--     C:loadAddon()            -- every file of ProjectIncome.toc, in order, in the client's own environment
--     C:login()                -- ADDON_LOADED, PLAYER_LOGIN, PLAYER_ENTERING_WORLD, ...
--     C:advance(30)            -- thirty seconds of frames: timers, OnUpdate, the background planner
--     C:slash("/pi route")
--     local C2 = C:reload()    -- PLAYER_LOGOUT, saved variables written and read back, a fresh Lua state
--
-- and, to act as the player and the game: C:fire(event, ...), C:frame(), C:runUntil(done), C:give / C:loot,
-- C:skillUp, C:learn, C:craft, C:setMarket, C:click, C:hover, C:hoverAll, C:clickAll, C:menuAll, C:popup,
-- C:texts(frame), and in tests/wowstub_api.lua C:openProfession / closeProfession, C:openTrainer,
-- C:openMerchant, C:openAuctionHouse, C:openBank. C:call(label, fn, ...) is for calling the addon's own
-- functions from a test: errors are recorded, not thrown.
--
-- tests/smoke.lua is the full run. The widget half (CreateFrame and everything on a frame) is
-- tests/wowstub_widgets.lua; this file is the client around it: the global environment, the virtual clock,
-- events, saved variables, and the game API the addon calls.
--
-- WHAT THE ADDON SEES
--   * Its own global table, C.G (also _G in there). Nothing of the real Lua state leaks in except the Lua
--     5.1 library WoW has: no os, io, require, dofile, loadfile, debug (WoW's debugstack and
--     debugprofilestop are there). A global the stub does not define reads as nil, exactly as in the game,
--     and is listed in C.undefined with the first place that read it; a global the addon CREATES is listed
--     in C.created. Both are in the smoke report.
--   * A virtual clock. GetTime, time and GetServerTime move only when the test says so (C:frame, C:advance),
--     C_Timer callbacks and OnUpdate handlers run inside those frames.
--   * A work clock for debugprofilestop, which the addon uses to give the planner 6 ms of each frame. Real
--     CPU time there would make the number of frames a route takes depend on how busy this machine is. So
--     under lua5.1 the stub counts Lua VM instructions (a count hook, see WORK below) and debugprofilestop
--     is that count at VM_PER_MS instructions a millisecond: the same every run, and still proportional to
--     the work really done. cfg.sliceClock = "real" puts CPU time back; a number makes every call that many
--     ms later than the one before (the default under luajit, where the hook does not see compiled code).
--   * Errors are never lost. A script, event handler or timer that throws is caught as the client would,
--     and kept with its traceback in C.errors. The addon's own pcall is wrapped too: what it swallows is in
--     C.swallowed, traceback included (see Stub.new, opt.tracePcall).
--
-- WHAT IS CONFIGURABLE (Stub.new(cfg), all optional - DEFAULTS below is the full list)
--   name, realm, faction, class, level, money
--   professions = { [skillLine] = { rank = 150, max = 225, known = "auto" | { spellID, ... } | { [spell]=true } } }
--                 "auto" (the default) is a plausible set: everything auto-learned or trained at or below
--                 the rank (Data/Recipes.lua learn rank, else Data/TrainerRanks.lua, else yellow - 25)
--   bags, bank  = { [itemID] = count }
--   prices      = { [itemID] = copper } market prices (default tests/prices/latest.lua); pricesMin, pricesQty
--                 the lowest price and the quantity for sale; marketAge = how old the snapshot is, in seconds
--   market      = false for a client without the ProjectIncomeMarket addon
--   coldItemCache = true: an item's name is nil the first time it is asked for and arrives two frames
--                 later with GET_ITEM_INFO_RECEIVED, as on a first login
--   saved       = the saved variables to start from (C:reload passes its own)
--   sliceClock  = what debugprofilestop is: "vm" (the default), "real", or milliseconds per call
--   root        = the addon's folder (default: $PI_ROOT, else ProjectIncome beside tests/)
--   afterFile   = function(C, "Core/Solver.lua") called after each file of the toc has run
--
-- WHAT IT MEASURES
--   C.counts[method]   calls of each widget method (CreateFrame: the addon's calls only), C.api[name] calls
--                      of each game API function, C.stats timers / frames / events, C.frames every frame made
--   Stub.work()        Lua VM instructions run so far (WORK below); C.peakWork the largest single burst
--   C.errors, C.swallowed, C.undefined, C.created, C.unknown    what went wrong or looks wrong (above)
--
-- None of the API below was checked against the Forever client (it cannot run here). Return shapes follow
-- how the addon reads them and the retail / Classic documentation; where the addon's own comments say how
-- Forever differs (GetChildProfessionInfo answering professionID 0, GetCoinTextureString living in
-- C_CurrencyInfo, IsPlayerSpell knowing recipe spells) the stub does what the comment says.
local Stub = {}

local HERE = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$") or "."
local Widgets = dofile(HERE .. "/wowstub_widgets.lua")
-- the repository root, so the defaults work from any directory ("ProjectIncome" when run from the root)
local REPO = HERE:match("^(.*)[/\\]tests$") or (HERE == "tests" and "") or (HERE .. "/..")
if REPO ~= "" then REPO = REPO .. "/" end
Stub.HERE, Stub.REPO = HERE, REPO

local real = { pcall = pcall, xpcall = xpcall, error = error, type = type, tostring = tostring,
               select = select, unpack = unpack, pairs = pairs, ipairs = ipairs, clock = os.clock,
               traceback = debug.traceback, getinfo = debug.getinfo, setfenv = setfenv, getfenv = getfenv,
               loadstring = loadstring, date = os.date }

-- WORK: how much Lua ran, in VM instructions. A count hook adds STEP every STEP instructions. A hook
-- belongs to one thread: lua5.1 gives a new coroutine the C side of it but not the Lua function, so the
-- addon's coroutine.create / coroutine.wrap set it again on what they make (buildEnvironment) - the
-- background planner is a coroutine, and without that its work would not be counted at all. Each thread
-- keeps its own remainder, so the total is right to within STEP per thread.
-- It is the one cost figure here that does not depend on the machine or on what else it is doing: the
-- same script gives the same number every run. C functions (string.format, table.sort's own work) count
-- as the one instruction that called them. Under luajit compiled code never reaches the hook: no figure.
local work = { n = 0, on = false }
local STEP = 1000
-- What debugprofilestop calls a millisecond. Measured on the machine this was written on: lua5.1 runs
-- the solver at 140,000 to 160,000 instructions per ms of os.clock, and the window code (mostly calls
-- into the stub) at about 60,000. The planner's slices are solver work, so: 150,000. tests/smoke.lua
-- prints the rate of each run; a gaming PC will not be far off, and WoW's Lua is the same VM.
local VM_PER_MS = 150000
local function tick() work.n = work.n + STEP end
local hook, hookMask = tick, ""
if not jit and debug.sethook then
    debug.sethook(hook, hookMask, STEP)
    work.on = true
end

--- Stub.coverage(): from here on, remember every Lua function that gets called, by file and the line it
--- is defined on: Stub.called["@path/File.lua"][line] = true. Slow (a hook on every call); lua5.1 only.
--- tests/smoke.lua --coverage turns it into "these functions of the addon never ran".
function Stub.coverage()
    if not work.on then return false end
    Stub.called = Stub.called or {}
    local called, getinfo, seen = Stub.called, debug.getinfo, setmetatable({}, { __mode = "k" })
    hook = function(event)
        if event == "count" then work.n = work.n + STEP return end
        local f = getinfo(2, "f").func
        if seen[f] then return end
        seen[f] = true
        local info = getinfo(2, "S")
        if info.what ~= "Lua" then return end
        local file = called[info.source]
        if not file then file = {}; called[info.source] = file end
        file[info.linedefined] = true
    end
    hookMask = "c"
    debug.sethook(hook, hookMask, STEP)
    return true
end
--- VM instructions run so far (nil when they cannot be counted: luajit).
function Stub.work() return work.on and work.n or nil end
Stub.VM_PER_MS = VM_PER_MS

local DEFAULTS = {
    addon = "ProjectIncome",
    root = os.getenv("PI_ROOT") or (REPO .. "ProjectIncome"),   -- the addon's folder
    name = "Stubby", realm = "Stub Realm", faction = "Alliance", class = "MAGE", level = 60,
    money = 2500000,                                       -- 250g
    professions = {},
    bags = {}, bank = {},
    prices = HERE .. "/prices/latest.lua", pricesMin = HERE .. "/prices/latest_min.lua",
    pricesQty = HERE .. "/prices/latest_qty.lua",
    marketAge = 600, market = true,
    epoch = 1795940100,                                    -- 2026-11-29 08:15 UTC: just after latest.lua's hour
    build = 70170, interface = 16001, version = "1.60.1", locale = "enUS",
    screenW = 1365, screenH = 768,
    zone = "Stormwind City", subzone = "Trade District", map = 1453,
    coldItemCache = false,
    tracePcall = true,
    sliceClock = nil,                                      -- "vm" | "real" | ms per call; nil = "vm", or 0.25 under luajit
    echo = false,                                          -- print the chat frame to stdout as it happens
}

local QUALITY = {
    [0] = { 0.62, 0.62, 0.62, "ff9d9d9d" }, [1] = { 1, 1, 1, "ffffffff" }, [2] = { 0.12, 1, 0, "ff1eff00" },
    [3] = { 0, 0.44, 0.87, "ff0070dd" }, [4] = { 0.64, 0.21, 0.93, "ffa335ee" }, [5] = { 1, 0.5, 0, "ffff8000" },
    [6] = { 0.9, 0.8, 0.5, "ffe6cc80" }, [7] = { 0, 0.8, 1, "ff00ccff" },
}
local CLASSES = { WARRIOR = { "Warrior", 1, "ffc79c6e" }, PALADIN = { "Paladin", 2, "fff58cba" },
                  HUNTER = { "Hunter", 3, "ffabd473" }, ROGUE = { "Rogue", 4, "fffff569" },
                  PRIEST = { "Priest", 5, "ffffffff" }, SHAMAN = { "Shaman", 7, "ff0070de" },
                  MAGE = { "Mage", 8, "ff69ccf0" }, WARLOCK = { "Warlock", 9, "ff9482c9" },
                  DRUID = { "Druid", 11, "ffff7d0a" } }
local PROF_NAMES = { [129] = "First Aid", [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy",
                     [182] = "Herbalism", [185] = "Cooking", [186] = "Mining", [197] = "Tailoring",
                     [202] = "Engineering", [333] = "Enchanting", [356] = "Fishing", [393] = "Skinning" }

-- ---------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------
local function copy(t, seen)
    if type(t) ~= "table" then return t end
    seen = seen or {}
    if seen[t] then return seen[t] end
    local out = {}
    seen[t] = out
    for k, v in pairs(t) do out[copy(k, seen)] = copy(v, seen) end
    return out
end
Stub.copy = copy

local function loadTable(path)
    if type(path) == "table" then return path end
    if not path then return {} end
    local f, err = loadfile(path)
    if not f then error("wowstub: cannot read " .. tostring(path) .. ": " .. tostring(err)) end
    return f()
end

-- A saved-variables file, as the client writes one: numbers, strings, booleans and tables of them. Anything
-- else (a function, a frame's userdata) is dropped, and so is a table already written (the client writes
-- nil for a cycle). Keys are sorted, so two runs give the same text.
local function serialize(value, indent, out, seen)
    local t = type(value)
    if t == "number" then
        if value ~= value or value == math.huge or value == -math.huge then out[#out + 1] = "nil" return end
        if value == math.floor(value) and math.abs(value) < 1e15 then out[#out + 1] = ("%d"):format(value)
        else out[#out + 1] = ("%.17g"):format(value) end
    elseif t == "string" then
        out[#out + 1] = ("%q"):format(value)
    elseif t == "boolean" then
        out[#out + 1] = tostring(value)
    elseif t == "table" then
        if seen[value] then out[#out + 1] = "nil" return end
        seen[value] = true
        local keys = {}
        for k in pairs(value) do
            local kt = type(k)
            if kt == "number" or kt == "string" or kt == "boolean" then keys[#keys + 1] = k end
        end
        table.sort(keys, function(a, b)
            local ta, tb = type(a), type(b)
            if ta ~= tb then return ta < tb end
            if ta == "boolean" then return (a and 1 or 0) < (b and 1 or 0) end
            return a < b
        end)
        out[#out + 1] = "{\n"
        local inner = indent .. "\t"
        for _, k in ipairs(keys) do
            local v = value[k]
            local vt = type(v)
            if vt == "number" or vt == "string" or vt == "boolean" or vt == "table" then
                out[#out + 1] = inner
                out[#out + 1] = "["
                serialize(k, inner, out, seen)
                out[#out + 1] = "] = "
                serialize(v, inner, out, seen)
                out[#out + 1] = ",\n"
            end
        end
        out[#out + 1] = indent .. "}"
        seen[value] = nil
    else
        out[#out + 1] = "nil"
    end
end
function Stub.serialize(name, value)
    local out = { name, " = " }
    serialize(value, "", out, {})
    out[#out + 1] = "\n"
    return table.concat(out)
end

-- Is what was read back what was there? (What a saved-variables file cannot hold - functions, frames,
-- nan, a table inside itself - is not expected back.) Returns true, or false and the first path that differs.
local function sameSaved(live, parsed, path, seen)
    local t = type(live)
    if t == "table" then
        if seen[live] then return true end
        if type(parsed) ~= "table" then return false, path end
        seen[live] = true
        for k, v in pairs(live) do
            local kt, vt = type(k), type(v)
            if (kt == "number" or kt == "string" or kt == "boolean")
                and (vt == "number" or vt == "string" or vt == "boolean" or vt == "table") then
                local ok, where = sameSaved(v, parsed[k], path .. "[" .. tostring(k) .. "]", seen)
                if not ok then seen[live] = nil return false, where end
            end
        end
        for k in pairs(parsed) do
            if live[k] == nil then seen[live] = nil return false, path .. "[" .. tostring(k) .. "] (not in the original)" end
        end
        seen[live] = nil
        return true
    elseif t == "number" and (live ~= live or live == math.huge or live == -math.huge) then
        return parsed == nil, path
    end
    return live == parsed, path
end

local function parseToc(root, addon)
    local toc = { files = {}, meta = {}, saved = {}, savedPerChar = {} }
    local path = root .. "/" .. addon .. ".toc"
    local fh = io.open(path, "rb")
    if not fh then error("wowstub: no toc at " .. path) end
    local function addFile(rel)
        rel = rel:gsub("\\", "/")
        if rel:lower():match("%.xml$") then
            -- an XML file: the <Script file=""/> and <Include file=""/> it names, relative to itself
            local dir = rel:match("^(.*)/[^/]*$")
            local xh = io.open(root .. "/" .. rel, "rb")
            if not xh then error("wowstub: toc names a missing file: " .. rel) end
            local xml = xh:read("*a")
            xh:close()
            xml = xml:gsub("<!%-%-.-%-%->", "")
            for tag, file in xml:gmatch("<(%a+)%s+file%s*=%s*\"([^\"]+)\"") do
                if tag == "Script" or tag == "Include" then
                    addFile((dir and (dir .. "/") or "") .. file)
                end
            end
        else
            toc.files[#toc.files + 1] = rel
        end
    end
    for line in fh:lines() do
        line = line:gsub("\r$", ""):gsub("^\239\187\191", "")
        local key, value = line:match("^##%s*([^:]+):%s*(.-)%s*$")
        if key then
            toc.meta[key] = value
            if key == "SavedVariables" or key == "SavedVariablesPerCharacter" then
                local into = key == "SavedVariables" and toc.saved or toc.savedPerChar
                for name in value:gmatch("[^,%s]+") do into[#into + 1] = name end
            end
        elseif not line:match("^%s*#") and line:match("%S") then
            addFile(line:match("^%s*(.-)%s*$"))
        end
    end
    fh:close()
    return toc
end

-- spell and item names: the comments of the generated data files (the client has the real ones)
local function readNames(root)
    local spells, items, madeBy = {}, {}, {}
    for line in io.lines(root .. "/Data/Recipes.lua") do
        local spell, item, name = line:match("^%s*{%s*(%d+),%s*(%d+),.-%-%-%s*(.-)%s*$")
        if spell then
            spells[tonumber(spell)] = name
            item = tonumber(item)
            if item and item > 0 and not madeBy[item] then madeBy[item] = name end
        end
    end
    for line in io.lines(root .. "/Data/Items.lua") do
        local id, name = line:match("^%s*%[(%d+)%]%s*=.-%-%-%s*(.-)%s*$")
        if id then items[tonumber(id)] = name end
    end
    -- a crafted item the item table does not list is named after the recipe that makes it
    for item, name in pairs(madeBy) do if not items[item] then items[item] = name end end
    return spells, items
end

-- ---------------------------------------------------------------------------
-- The client
-- ---------------------------------------------------------------------------
local Client = {}
Client.__index = Client

local installEvents          -- defined with the event dispatcher, below

function Stub.new(cfg)
    local C = setmetatable({}, Client)
    local opt = {}
    for k, v in pairs(DEFAULTS) do opt[k] = v end
    for k, v in pairs(cfg or {}) do opt[k] = v end
    C.cfg = opt

    C.counts, C.unknown = {}, {}            -- widget method calls by name; methods the stub did not know
    C.unknownWhere = {}                     -- ...and the first place that called each
    C.api = {}                              -- game API calls by name
    C.errors, C.swallowed = {}, {}          -- uncaught errors; errors the addon's own pcall caught
    C.undefined, C.created = {}, {}         -- globals read while nil; globals the addon created
    C.chat, C.uiErrors = {}, {}             -- print / chat frame lines; UIErrorsFrame lines
    C.frames, C.byType = {}, {}             -- every frame made, in order; how many of each type
    C.updaters, C.sizeWatch = {}, {}        -- frames with an OnUpdate / OnSizeChanged script
    C.layoutGen = 0
    C.screenW, C.screenH = opt.screenW, opt.screenH
    C.userdata = newproxy and newproxy() or {}
    C.events = {}                           -- [event] = { frame, ... } in registration order
    C.fired = {}                            -- [event] = times fired
    C.stats = { frames = 0, onUpdate = 0, timersRun = 0, timersMade = 0, eventsFired = 0, handlersRun = 0,
                prints = 0, idleSkipped = 0 }
    C.timers, C.timerSeq = {}, 0
    C.start = 1000                          -- GetTime() at login: the machine has been up a while
    C.now = C.start
    C.popups, C.menus, C.waypoints = {}, {}, {}
    C.state = { combat = false, trade = nil, trainer = nil, merchant = nil, auction = false, bank = false,
                itemsLoaded = {}, cooldowns = {} }
    C.saved = opt.saved or { account = {}, char = {} }
    C.session = (opt.session or 0) + 1
    C.burstDepth, C.peakWork, C.sliceTicks = 0, 0, 0

    -- the character: a private copy, so one configuration can start several clients
    C.char = {
        name = opt.name, realm = opt.realm, faction = opt.faction, class = opt.class, level = opt.level,
        money = opt.money, bags = copy(opt.bags), bank = copy(opt.bank), profs = {},
    }
    C.spellNames, C.itemNames = readNames(opt.root)
    C.toc = parseToc(opt.root, opt.addon)

    C:buildEnvironment()
    installEvents(C)
    C.widgets = Widgets.install(C)
    C:installApi()
    for id, p in pairs(opt.professions) do C:setProfession(id, p) end
    if opt.market then
        C:setMarket(loadTable(opt.prices), loadTable(opt.pricesMin), loadTable(opt.pricesQty), opt.marketAge)
    end
    return C
end

-- ---------------------------------------------------------------------------
-- Errors
-- ---------------------------------------------------------------------------
-- Runs fn as the client runs a script: an error is recorded with its traceback and the caller carries on.
function Client:safecall(label, fn, ...)
    local C = self
    local n = select("#", ...)
    local args = { ... }
    local ok, err = xpcall(function() return fn(unpack(args, 1, n)) end, function(e)
        return { message = tostring(e), traceback = real.traceback(tostring(e), 2) }
    end)
    if not ok then
        local rec = type(err) == "table" and err or { message = tostring(err), traceback = tostring(err) }
        rec.where, rec.at, rec.phase = label, C.now, C.phase
        C.errors[#C.errors + 1] = rec
        if C.onError then C.onError(rec) end
    end
    return ok
end

-- A burst is one uninterrupted piece of work the client asked of the addon: a rendered frame (its timers
-- and OnUpdates), an event going round its handlers, a slash command, a click. What a player feels as a
-- hitch is the longest of them, so the largest (in VM instructions) is kept in C.peakWork; a test sets
-- it to 0 where it wants to start looking. Nested calls belong to the burst that is already open.
function Client:burst(fn, ...)
    local C = self
    if C.burstDepth > 0 then return fn(...) end
    C.burstDepth = 1
    local w0 = work.n
    local res = { real.pcall(fn, ...) }
    C.burstDepth = 0
    local spent = work.n - w0
    if spent > C.peakWork then C.peakWork, C.peakWhere = spent, C.burstLabel end
    if not res[1] then error(res[2], 0) end
    return unpack(res, 2, table.maxn(res))
end

--- Run fn without its widget calls being counted: for what the stub builds in Blizzard's place (the
--- profession window, a popup). Returns what fn returns.
function Client:quiet(fn, ...)
    local counts = self.counts
    local saved = {}
    for k, v in pairs(counts) do saved[k] = v end
    local res = { real.pcall(fn, ...) }
    for k in pairs(counts) do counts[k] = saved[k] end
    if not res[1] then error(res[2], 0) end
    return unpack(res, 2, table.maxn(res))
end

--- Call into the addon the way the client would (smoke.lua's own SW.Something() calls go through this):
--- one burst, an error recorded and not thrown. Returns ok, then what fn returned.
function Client:call(label, fn, ...)
    local C = self
    local n = select("#", ...)
    local args = { ... }
    local out
    local ok = C:burst(function()
        return C:safecall(label, function() out = { fn(unpack(args, 1, n)) } end)
    end)
    if not ok or not out then return false end
    return true, unpack(out, 1, table.maxn(out))
end

-- ---------------------------------------------------------------------------
-- The global environment
-- ---------------------------------------------------------------------------
function Client:buildEnvironment()
    local C = self
    local G = {}
    C.G = G
    -- the Lua 5.1 library as WoW has it
    for _, name in ipairs({ "assert", "error", "ipairs", "pairs", "next", "select", "tonumber", "tostring",
                            "type", "unpack", "rawget", "rawset", "rawequal", "setmetatable", "getmetatable",
                            "collectgarbage", "gcinfo", "newproxy" }) do
        G[name] = _G[name]
    end
    G.string, G.table, G.math, G.coroutine = {}, {}, {}, {}
    for k, v in pairs(string) do G.string[k] = v end
    for k, v in pairs(table) do G.table[k] = v end
    for k, v in pairs(math) do G.math[k] = v end
    for k, v in pairs(coroutine) do G.coroutine[k] = v end
    if work.on then                         -- count the work done inside coroutines too (see WORK)
        local create, sethook = coroutine.create, debug.sethook
        G.coroutine.create = function(f)
            local co = create(f)
            sethook(co, hook, hookMask, STEP)
            return co
        end
        G.coroutine.wrap = function(f)
            local co = G.coroutine.create(f)
            return function(...)
                local res = { coroutine.resume(co, ...) }
                if not res[1] then error(res[2], 2) end
                return unpack(res, 2, table.maxn(res))
            end
        end
    end
    -- `("x"):rep(3)` goes through the real string metatable, which is the real string table: fine, they
    -- hold the same functions. WoW's additions are put on both.
    local function strtrim(s, chars)
        if chars then
            local set = "[" .. chars:gsub("[%^%]%-%%]", "%%%0") .. "]*"
            return (s:gsub("^" .. set, ""):gsub(set .. "$", ""))
        end
        return (s:gsub("^[ \t\r\n]+", ""):gsub("[ \t\r\n]+$", ""))
    end
    local function strsplit(sep, s, pieces)
        local out, n, from = {}, 0, 1
        local set = "[" .. sep:gsub("[%^%]%-%%]", "%%%0") .. "]"
        while true do
            if pieces and n + 1 >= pieces then break end
            local a = s:find(set, from)
            if not a then break end
            n = n + 1
            out[n] = s:sub(from, a - 1)
            from = a + 1
        end
        n = n + 1
        out[n] = s:sub(from)
        return unpack(out, 1, n)
    end
    local function strjoin(sep, ...) return table.concat({ ... }, sep) end
    local function wipe(t) for k in pairs(t) do t[k] = nil end return t end
    for name, fn in pairs({ trim = strtrim, split = strsplit, join = strjoin }) do
        G.string[name] = fn
    end
    G.table.wipe = wipe
    G.strtrim, G.strsplit, G.strjoin, G.wipe = strtrim, strsplit, strjoin, wipe
    G.strsplittable = function(sep, s, pieces) return { strsplit(sep, s, pieces) } end
    G.strconcat = function(...) return table.concat({ ... }) end
    G.format, G.gsub, G.gmatch, G.strmatch, G.strfind, G.strsub, G.strlen, G.strlower, G.strupper, G.strrep,
        G.strbyte, G.strchar, G.strrev = string.format, string.gsub, string.gmatch, string.match, string.find,
        string.sub, string.len, string.lower, string.upper, string.rep, string.byte, string.char, string.reverse
    G.tinsert, G.tremove, G.sort, G.tconcat = table.insert, table.remove, table.sort, table.concat
    G.getn = function(t) return #t end
    G.foreach = function(t, f) for k, v in pairs(t) do f(k, v) end end
    G.foreachi = function(t, f) for i, v in ipairs(t) do f(i, v) end end
    G.abs, G.ceil, G.floor, G.max, G.min, G.mod, G.sqrt, G.random, G.exp, G.log, G.log10, G.pow =
        math.abs, math.ceil, math.floor, math.max, math.min, math.fmod, math.sqrt, math.random, math.exp,
        math.log, math.log10, math.pow
    G.sin = function(d) return math.sin(math.rad(d)) end
    G.cos = function(d) return math.cos(math.rad(d)) end
    G.tan = function(d) return math.tan(math.rad(d)) end
    G.PI = math.pi
    G.fastrandom = math.random
    G.tostringall = function(...)
        local out, n = {}, select("#", ...)
        for i = 1, n do out[i] = tostring((select(i, ...))) end
        return unpack(out, 1, n)
    end
    G.tContains = function(t, v) for _, x in pairs(t) do if x == v then return true end end return false end
    G.tDeleteItem = function(t, v)
        local n = 0
        for i = #t, 1, -1 do if t[i] == v then table.remove(t, i) n = n + 1 end end
        return n
    end
    G.tIndexOf = function(t, v) for i, x in ipairs(t) do if x == v then return i end end end
    G.tInvert = function(t) local o = {} for k, v in pairs(t) do o[v] = k end return o end
    G.CopyTable = function(t, shallow)
        local out = {}
        for k, v in pairs(t) do
            out[k] = (type(v) == "table" and not shallow) and G.CopyTable(v) or v
        end
        return out
    end
    G.MergeTable = function(a, b) for k, v in pairs(b) do a[k] = v end return a end
    G.Mixin = function(obj, ...)
        for i = 1, select("#", ...) do
            for k, v in pairs((select(i, ...))) do obj[k] = v end
        end
        return obj
    end
    G.CreateFromMixins = function(...) return G.Mixin({}, ...) end
    G.CreateAndInitFromMixin = function(mixin, ...)
        local o = G.Mixin({}, mixin)
        o:Init(...)
        return o
    end
    G.nop = function() end
    G.Clamp = function(v, lo, hi) return math.min(math.max(v, lo), hi) end
    G.Round = function(v) return math.floor(v + 0.5) end
    G.Lerp = function(a, b, t) return a + (b - a) * t end
    G.Saturate = function(v) return math.min(math.max(v, 0), 1) end

    -- bit: Lua 5.1 has none (luajit does, and it agrees with this for the 32-bit values WoW passes)
    local function bitop(f)
        return function(a, b, ...)
            local r, bitv = 0, 1
            a, b = a % 4294967296, b % 4294967296
            for _ = 1, 32 do
                local x, y = a % 2, b % 2
                if f(x, y) then r = r + bitv end
                a, b, bitv = (a - x) / 2, (b - y) / 2, bitv * 2
            end
            if select("#", ...) > 0 then return bitop(f)(r, ...) end
            return r
        end
    end
    G.bit = {
        band = bitop(function(x, y) return x == 1 and y == 1 end),
        bor = bitop(function(x, y) return x == 1 or y == 1 end),
        bxor = bitop(function(x, y) return x ~= y end),
        bnot = function(a) return 4294967295 - (a % 4294967296) end,
        lshift = function(a, n) return (a * 2 ^ n) % 4294967296 end,
        rshift = function(a, n) return math.floor((a % 4294967296) / 2 ^ n) end,
    }
    G.bit.arshift = G.bit.rshift

    -- environment functions, scoped to this client
    G.getfenv = function(f)
        if f == nil or f == 0 then return G end
        if type(f) == "number" then return real.getfenv(f + 1) end
        return real.getfenv(f)
    end
    G.setfenv = function(f, env)
        if type(f) == "number" then return real.setfenv(f + 1, env) end
        return real.setfenv(f, env)
    end
    G.loadstring = function(src, name)
        local fn, err = real.loadstring(src, name)
        if fn then real.setfenv(fn, G) end
        return fn, err
    end

    -- pcall and xpcall. The addon wraps nearly every handler in pcall and only says so with debug on, so
    -- a handler that dies halfway is invisible in game. Here every failure is kept, with a traceback.
    local tracing = C.cfg.tracePcall
    local function caught(e)
        local msg = tostring(e)
        C.swallowed[#C.swallowed + 1] = { message = msg, traceback = real.traceback(msg, 2), at = C.now,
                                          phase = C.phase, value = e }
        return e
    end
    G.pcall = function(f, ...)
        if not tracing then return real.pcall(f, ...) end
        if type(f) ~= "function" then
            -- pcall(nil) and pcall(callable table): what plain pcall does, recorded like any other failure
            local res = { real.pcall(f, ...) }
            if not res[1] then caught(res[2]) end
            return unpack(res, 1, table.maxn(res))
        end
        local n = select("#", ...)
        if n == 0 then return xpcall(f, caught) end
        local args = { ... }
        return xpcall(function() return f(unpack(args, 1, n)) end, caught)
    end
    G.xpcall = function(f, handler, ...)
        local n = select("#", ...)
        local args = { ... }
        return xpcall(function() return f(unpack(args, 1, n)) end, function(e)
            if tracing then caught(e) end
            return handler(e)
        end)
    end
    local errorHandler = function(e)
        C.errors[#C.errors + 1] = { message = tostring(e), traceback = real.traceback(tostring(e), 2),
                                    where = "geterrorhandler", at = C.now, phase = C.phase }
    end
    G.geterrorhandler = function() return errorHandler end
    G.seterrorhandler = function(fn) errorHandler = fn end
    G.securecallfunction = function(fn, ...) return fn(...) end
    G.securecall = function(fn, ...)
        if type(fn) == "string" then fn = G[fn] end
        return fn(...)
    end
    G.issecurevariable = function() return true, nil end
    G.issecure = function() return false end
    G.forceinsecure = function() end
    G.debugstack = function(start) return real.traceback("", (tonumber(start) or 1) + 1) end
    G.debuglocals = function() return "" end
    local slice = C.cfg.sliceClock
    if slice == nil or (slice == "vm" and not work.on) then slice = work.on and "vm" or 0.25 end
    C.sliceClock = slice
    G.debugprofilestop = function()
        if slice == "vm" then return work.n / VM_PER_MS end
        if slice == "real" then return real.clock() * 1000 end
        C.sliceTicks = C.sliceTicks + 1
        return C.sliceTicks * slice
    end
    G.debugprofilestart = function() end
    G.hooksecurefunc = function(a, b, c)
        local tbl, name, hook = G, a, b
        if type(a) == "table" then tbl, name, hook = a, b, c end
        local orig = tbl[name]
        if type(orig) ~= "function" then
            error(("hooksecurefunc(): %s is not a function"):format(tostring(name)), 2)
        end
        if type(hook) ~= "function" then error("hooksecurefunc(): the hook is not a function", 2) end
        tbl[name] = function(...)
            local res = { orig(...) }
            -- a hook's error does not reach the hooked code in the client either
            C:safecall("hook " .. tostring(name), hook, ...)
            return unpack(res, 1, table.maxn(res))
        end
    end

    G.print = function(...)
        local parts, n = {}, select("#", ...)
        for i = 1, n do parts[i] = tostring((select(i, ...))) end
        local line = table.concat(parts, " ")
        C.chat[#C.chat + 1] = line
        C.stats.prints = C.stats.prints + 1
        if C.cfg.echo then io.write("  [chat] ", line, "\n") end
    end

    -- time
    G.GetTime = function() return C.now end
    G.time = function(t)
        if t then return os.time(t) end
        return C.cfg.epoch + math.floor(C.now - C.start)
    end
    G.GetServerTime = function() return C.cfg.epoch + math.floor(C.now - C.start) end
    G.date = function(fmt, t) return real.date(fmt or "%c", t or G.time()) end
    G.difftime = function(a, b) return a - (b or 0) end
    G.GetFramerate = function() return 60 end
    G.GetTimePreciseSec = function() return real.clock() end

    G._G = G
    -- Nothing else exists. Reads of a missing global are remembered (name -> first place that asked), and
    -- so is every global the addon makes.
    setmetatable(G, {
        __index = function(_, key)
            if C.undefined[key] == nil then
                local info = real.getinfo(2, "Sl")
                C.undefined[key] = info and (info.short_src .. ":" .. (info.currentline or 0)) or "?"
            end
            return nil
        end,
        __newindex = function(t, key, value)
            if C.addonLoading or C.loaded then
                local info = real.getinfo(2, "Sl")
                if C.created[key] == nil then
                    C.created[key] = info and (info.short_src .. ":" .. (info.currentline or 0)) or "?"
                end
            end
            rawset(t, key, value)
        end,
    })
end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------
-- (plain functions on the client: the widget file calls them as C.registerEvent(frame, event))
function installEvents(C)
    function C.registerEvent(frame, event, units)
        local s = frame.__s
        s.events = s.events or {}
        if s.events[event] then return false end
        s.events[event] = units or true
        s.everRegistered = s.everRegistered or {}
        s.everRegistered[event] = true
        local list = C.events[event]
        if not list then list = {}; C.events[event] = list end
        list[#list + 1] = frame
        return true
    end
    function C.unregisterEvent(frame, event)
        local s = frame.__s
        if not s.events then return end
        local function drop(ev)
            s.events[ev] = nil
            local list = C.events[ev]
            for i = #(list or {}), 1, -1 do
                if list[i] == frame then table.remove(list, i) end
            end
        end
        if event then drop(event) else
            local all = {}
            for ev in pairs(s.events) do all[#all + 1] = ev end
            for _, ev in ipairs(all) do drop(ev) end
        end
    end
    function C.isRegistered(frame, event)
        local ev = frame.__s.events
        return (ev and (ev[event] or ev["*"])) and true or false
    end
end

--- Fire a game event at every frame registered for it, in registration order.
function Client:fire(event, ...)
    local C = self
    if C.burstDepth == 0 then return C:burst(C.fire, C, event, ...) end
    C.fired[event] = (C.fired[event] or 0) + 1
    C.stats.eventsFired = C.stats.eventsFired + 1
    local n = 0
    for _, key in ipairs({ event, "*" }) do
        local list = C.events[key]
        if list then
            local snapshot = { unpack(list) }
            for i = 1, #snapshot do
                local frame = snapshot[i]
                local fn = frame.__s.scripts.OnEvent
                local reg = frame.__s.events and (frame.__s.events[event] or frame.__s.events["*"])
                local wanted = reg and true or false
                if type(reg) == "table" then          -- RegisterUnitEvent: only for its units
                    wanted = false
                    local unit = ...
                    for _, u in ipairs(reg) do if u == unit then wanted = true end end
                end
                if fn and wanted then
                    n = n + 1
                    C:safecall("OnEvent " .. event, fn, frame, event, ...)
                end
            end
        end
    end
    C.stats.handlersRun = C.stats.handlersRun + n
    return n
end

-- ---------------------------------------------------------------------------
-- The clock: timers and frames
-- ---------------------------------------------------------------------------
function Client:timer(delay, fn, repeats)
    local C = self
    if type(fn) ~= "function" then error("C_Timer: a function expected, got " .. type(fn), 3) end
    delay = tonumber(delay) or 0
    C.timerSeq = C.timerSeq + 1
    C.stats.timersMade = C.stats.timersMade + 1
    local t = { at = C.now + delay, seq = C.timerSeq, fn = fn, delay = delay, left = repeats, born = C.frameNo or 0 }
    function t.Cancel(self) self.cancelled = true end
    function t.IsCancelled(self) return self.cancelled or false end
    function t.Invoke(self) return self.fn(self) end
    C.timers[#C.timers + 1] = t
    return t
end

--- One rendered frame: the clock moves on by dt, timers that are due run, then every OnUpdate of a
--- visible frame. A timer made during this frame waits for the next one, as C_Timer.After(0) does.
function Client:frame(dt)
    local C = self
    if C.burstDepth == 0 then return C:burst(C.frame, C, dt) end
    dt = dt or (1 / 60)
    if C.beforeFrame then C.beforeFrame(C) end          -- a test's look at the addon as the frame starts
    C.now = C.now + dt
    C.frameNo = (C.frameNo or 0) + 1
    C.stats.frames = C.stats.frames + 1
    local timers = C.timers
    if #timers > 0 then
        local due, keep = {}, {}
        for i = 1, #timers do
            local t = timers[i]
            if t.cancelled then
                -- dropped
            elseif t.at <= C.now + 1e-9 and t.born < C.frameNo then
                due[#due + 1] = t
            else
                keep[#keep + 1] = t
            end
        end
        C.timers = keep
        if #due > 0 then
            table.sort(due, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.seq < b.seq end)
            for i = 1, #due do
                local t = due[i]
                if not t.cancelled then
                    C.stats.timersRun = C.stats.timersRun + 1
                    if t.left then                      -- a ticker
                        t.left = t.left - 1
                        if t.left > 0 then
                            t.at, t.born = t.at + math.max(t.delay, dt), C.frameNo
                            C.timers[#C.timers + 1] = t
                        end
                    elseif t.forever then
                        t.at, t.born = t.at + math.max(t.delay, dt), C.frameNo
                        C.timers[#C.timers + 1] = t
                    end
                    C:safecall("timer", t.fn, t)
                end
            end
        end
    end
    if next(C.updaters) then
        local list = {}
        for f in pairs(C.updaters) do list[#list + 1] = f end
        table.sort(list, function(a, b) return a.__s.id < b.__s.id end)
        for i = 1, #list do
            local f = list[i]
            local fn = f.__s.scripts.OnUpdate
            if fn and f:IsVisible() then
                C.stats.onUpdate = C.stats.onUpdate + 1
                C:safecall("OnUpdate", fn, f, dt)
            end
        end
    end
    if next(C.sizeWatch) then
        local list = {}
        for f in pairs(C.sizeWatch) do list[#list + 1] = f end
        table.sort(list, function(a, b) return a.__s.id < b.__s.id end)
        for i = 1, #list do C.widgets.SizeChanged(list[i]) end
    end
end

local function busy(C)
    for f in pairs(C.updaters) do
        if f.__s.scripts.OnUpdate and f:IsVisible() then return true end
    end
    return false
end

--- Let `seconds` of game time pass, at `fps` frames a second (60). Stretches in which nothing can happen
--- - no visible OnUpdate, no timer due - are jumped over in one frame (counted in C.stats.idleSkipped),
--- so waiting twenty seconds for a login timer does not cost twelve hundred empty frames.
function Client:advance(seconds, fps)
    local C = self
    local dt = 1 / (fps or 60)
    local target = C.now + seconds
    while C.now < target - 1e-9 do
        local step = dt
        if not busy(C) then
            local nextAt = target
            for i = 1, #C.timers do
                local t = C.timers[i]
                if not t.cancelled and t.at < nextAt then nextAt = t.at end
            end
            if nextAt - C.now > dt then
                step = math.min(target, nextAt) - C.now
                C.stats.idleSkipped = C.stats.idleSkipped + math.floor(step / dt) - 1
            end
        end
        if C.now + step > target then step = target - C.now end
        C:frame(step)
    end
end

--- Frames until done() says so (or `limit` frames have passed). Returns the number of frames it took.
function Client:runUntil(done, limit, fps)
    local C = self
    local dt = 1 / (fps or 60)
    local n = 0
    limit = limit or 6000
    while n < limit and not done() do
        C:frame(dt)
        n = n + 1
    end
    return n, done()
end

-- ---------------------------------------------------------------------------
-- The character
-- ---------------------------------------------------------------------------
local function knownSet(C, id, spec)
    local known = {}
    local list = spec.known
    if list == nil or list == "auto" then
        local data = C.recipes and C.recipes[id]
        for _, r in ipairs(data or {}) do
            local source = r[8]
            if source == "a" or source == "t" then
                local learn = (r[4] and r[4] > 0 and r[4]) or (C.trainerRanks and C.trainerRanks[r[1]])
                    or math.max(1, (r[5] or 1) - 25)
                if source == "a" then learn = math.min(learn, r[5] or learn) end
                if learn <= (spec.rank or 1) then known[r[1]] = true end
            end
        end
        return known, true
    end
    for k, v in pairs(list) do
        if type(k) == "number" and v == true then known[k] = true
        elseif type(v) == "number" then known[v] = true end
    end
    return known, false
end

--- Give the character a profession (or change it): { rank, max, known }. nil takes it away.
function Client:setProfession(id, spec)
    local C = self
    if not spec then C.char.profs[id] = nil return end
    local p = { rank = spec.rank or 1, max = spec.max, name = spec.name or PROF_NAMES[id] or ("Profession " .. id),
                spec = spec }
    if not p.max then
        p.max = (p.rank <= 75 and 75) or (p.rank <= 150 and 150) or (p.rank <= 225 and 225) or 300
    end
    p.known, p.auto = knownSet(C, id, spec)
    C.char.profs[id] = p
end

-- "auto" recipe sets need the addon's data, which is only there once it has loaded.
function Client:resolveProfessions()
    local C = self
    local SW = C.G.ProjectIncome
    if not (SW and SW.Data and SW.Data.professions) then return end
    C.recipes, C.trainerRanks = {}, SW.Data.trainerRanks or {}
    C.recipeBySpell = {}
    for id, data in pairs(SW.Data.professions) do
        C.recipes[id] = data[2]
        for _, r in ipairs(data[2]) do C.recipeBySpell[r[1]] = { prof = id, r = r } end
    end
    for id, p in pairs(C.char.profs) do
        if p.auto then p.known = knownSet(C, id, p.spec) end
    end
end

function Client:knows(spell)
    for _, p in pairs(self.char.profs) do
        if p.known[spell] then return true end
    end
    return false
end

--- Put items in the bags (a negative count takes them out). No events: fire those yourself, or use loot().
function Client:give(item, count, where)
    local store = where == "bank" and self.char.bank or self.char.bags
    local n = (store[item] or 0) + count
    store[item] = n > 0 and n or nil
end

--- What looting does: the item lands, BAG_UPDATE for the bag, then BAG_UPDATE_DELAYED once.
function Client:loot(item, count)
    self:give(item, count or 1)
    self:fire("BAG_UPDATE", 0)
    self:fire("BAG_UPDATE_DELAYED")
end

--- One skill point (or `points`) in a profession, with the events a real one brings.
function Client:skillUp(id, points)
    local C = self
    local p = C.char.profs[id]
    if not p then error("wowstub: the character does not have profession " .. tostring(id)) end
    p.rank = math.min(p.max, p.rank + (points or 1))
    if C.state.trade == id and C.G.ProfessionsFrame then
        C.G.ProfessionsFrame.professionInfo.skillLevel = p.rank
    end
    C:fire("CHAT_MSG_SKILL", ("Your skill in %s has increased to %d."):format(p.name, p.rank))
    C:fire("SKILL_LINES_CHANGED")
    if C.state.trade == id then
        C:burst(C.fillRecipeList, C)          -- the colours changed: Blizzard fills its list again
        C:fire("TRADE_SKILL_LIST_UPDATE")
    end
    return p.rank
end

--- Learn a recipe, as from a trainer or a recipe item.
function Client:learn(spell)
    local C = self
    local e = C.recipeBySpell and C.recipeBySpell[spell]
    local p = e and C.char.profs[e.prof]
    if not p then error("wowstub: no profession for recipe " .. tostring(spell)) end
    p.known[spell] = true
    C:fire("NEW_RECIPE_LEARNED", spell)
    if C.state.trade == e.prof then
        C:burst(C.fillRecipeList, C)
        C:fire("TRADE_SKILL_LIST_UPDATE")
    end
end

--- Craft a recipe `count` times: the reagents go, the product arrives, each cast is announced. `skill`
--- is how many of them give a point. Returns how many were made (it stops when the reagents run out).
function Client:craft(spell, count, skill)
    local C = self
    local e = C.recipeBySpell and C.recipeBySpell[spell]
    if not e then error("wowstub: unknown recipe " .. tostring(spell)) end
    local r, bags, made = e.r, C.char.bags, 0
    for i = 1, count or 1 do
        local mats = r[10] or {}
        for j = 1, #mats, 2 do
            if (bags[mats[j]] or 0) < mats[j + 1] then return made end
        end
        for j = 1, #mats, 2 do C:give(mats[j], -mats[j + 1]) end
        if r[2] and r[2] > 0 then C:give(r[2], r[3] or 1) end
        made = made + 1
        local guid = ("Cast-3-0-0-0-%d-%010d"):format(spell, made)
        C:fire("UNIT_SPELLCAST_START", "player", guid, spell)
        C:fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spell)
        C:fire("BAG_UPDATE", 0)
        C:fire("BAG_UPDATE_DELAYED")
        if skill and i <= skill then C:skillUp(e.prof, 1) end
        if C.state.trade == e.prof then C:fire("TRADE_SKILL_LIST_UPDATE") end
        C:frame()
    end
    return made
end

-- ---------------------------------------------------------------------------
-- The market snapshot (the ProjectIncomeMarket addon WoW SoulLink writes)
-- ---------------------------------------------------------------------------
--- ProjectIncomeMarketData in the format MarketFeed.WriteAddon writes: version, written, region and per
--- faction { house, updated, items = { [itemID] = { lowest, market, quantity, listings } } }.
function Client:setMarket(market, lowest, quantity, age)
    local C = self
    local items = {}
    lowest, quantity = lowest or {}, quantity or {}
    for id, price in pairs(market) do
        local qty = quantity[id] or 100
        local low = lowest[id] or price
        items[id] = { low, price, qty, math.max(1, math.floor(qty / 20)) }
    end
    local written = C.G.time() - (age or 600)
    rawset(C.G, "ProjectIncomeMarketData", {
        version = 1, written = written, region = "us",
        factions = { [C.char.faction] = { house = 1, updated = written, items = items } },
    })
    C.marketItems = items
    return items
end

-- ---------------------------------------------------------------------------
-- Loading, login, reload
-- ---------------------------------------------------------------------------
--- Run every file the toc names, in order, as the client does: each gets (addonName, namespace).
--- Returns the list of { file, ms }. A file that throws is recorded in C.errors and the next one runs.
function Client:loadAddon()
    local C = self
    local ns = {}
    C.ns, C.loadTimes = ns, {}
    C.addonLoading = true
    for _, rel in ipairs(C.toc.files) do
        local path = C.cfg.root .. "/" .. rel
        local t0 = real.clock()                 -- compiling the file is part of what loading it costs
        local chunk, err = loadfile(path)
        if not chunk then
            C.errors[#C.errors + 1] = { message = tostring(err), traceback = tostring(err), where = "load " .. rel,
                                        phase = C.phase }
        else
            setfenv(chunk, C.G)
            C:safecall("load " .. rel, chunk, C.cfg.addon, ns)
            C.loadTimes[#C.loadTimes + 1] = { file = rel, ms = (real.clock() - t0) * 1000 }
        end
        -- cfg.afterFile(C, "Core/Solver.lua"): a test's chance to wrap something before later files see it
        if C.cfg.afterFile then C.cfg.afterFile(C, rel) end
    end
    C.addonLoading = false
    C.loaded = true
    -- saved variables arrive after the files have run and before ADDON_LOADED
    local key = C.char.name .. "-" .. C.char.realm
    for _, name in ipairs(C.toc.saved) do
        if C.saved.account[name] ~= nil then rawset(C.G, name, copy(C.saved.account[name])) end
    end
    local mine = C.saved.char[key] or {}
    for _, name in ipairs(C.toc.savedPerChar) do
        if mine[name] ~= nil then rawset(C.G, name, copy(mine[name])) end
    end
    C:resolveProfessions()
    return C.loadTimes
end

--- The login sequence. `reloading` is PLAYER_ENTERING_WORLD's second flag.
function Client:login(reloading)
    local C = self
    C:fire("ADDON_LOADED", C.cfg.addon)
    C:fire("VARIABLES_LOADED")
    C:fire("SPELLS_CHANGED")
    C.loggedIn = true
    C:fire("PLAYER_LOGIN")
    C:fire("PLAYER_ENTERING_WORLD", not reloading, reloading and true or false)
    C:frame()
    C:fire("SKILL_LINES_CHANGED")
    for bag = 0, 4 do C:fire("BAG_UPDATE", bag) end
    C:fire("BAG_UPDATE_DELAYED")
    C:fire("UPDATE_PENDING_MAIL")
    C:frame()
end

--- The saved variables as they stand now, in the text the client would write.
function Client:savedText()
    local C = self
    local parts = {}
    for _, name in ipairs(C.toc.saved) do parts[#parts + 1] = Stub.serialize(name, rawget(C.G, name)) end
    local account = table.concat(parts, "\n")
    parts = {}
    for _, name in ipairs(C.toc.savedPerChar) do parts[#parts + 1] = Stub.serialize(name, rawget(C.G, name)) end
    return account, table.concat(parts, "\n")
end

--- /reload (or a logout and login): PLAYER_LOGOUT, the saved variables go through their text form, and a
--- new client starts from them with the same character. `changes` overrides configuration for the new one.
function Client:reload(changes)
    local C = self
    C:fire("PLAYER_LEAVING_WORLD")
    C:fire("PLAYER_LOGOUT")
    local account, char = C:savedText()
    local function parse(text)
        local env = {}
        local fn, err = loadstring(text, "=SavedVariables")
        if not fn then error("wowstub: the saved variables do not parse: " .. tostring(err)) end
        setfenv(fn, env)
        fn()
        return env
    end
    local saved = { account = parse(account), char = copy(C.saved.char) }
    saved.char[C.char.name .. "-" .. C.char.realm] = parse(char)
    -- the text round trip must not lose anything: compare what the addon had with what the next session gets
    local intact, where = true, nil
    for _, name in ipairs(C.toc.saved) do
        local ok, at = sameSaved(rawget(C.G, name), saved.account[name], name, {})
        if not ok and intact then intact, where = false, at end
    end
    for _, name in ipairs(C.toc.savedPerChar) do
        local ok, at = sameSaved(rawget(C.G, name), saved.char[C.char.name .. "-" .. C.char.realm][name], name, {})
        if not ok and intact then intact, where = false, at end
    end
    local cfg = {}
    for k, v in pairs(C.cfg) do cfg[k] = v end
    cfg.saved, cfg.session = saved, C.session
    cfg.epoch = C.G.time() + 5                    -- five seconds of loading screen
    cfg.money, cfg.bags, cfg.bank = C.char.money, C.char.bags, C.char.bank
    cfg.professions = {}
    for id, p in pairs(C.char.profs) do
        local known = {}
        for spell in pairs(p.known) do known[spell] = true end
        cfg.professions[id] = { rank = p.rank, max = p.max, known = known, name = p.name }
    end
    for k, v in pairs(changes or {}) do cfg[k] = v end
    local C2 = Stub.new(cfg)
    C2.savedBytes = { account = #account, char = #char }
    C2.savedIntact, C2.savedDiff = intact, where
    return C2
end

--- Type a slash command: "/pi route".
function Client:slash(text)
    local C = self
    if C.burstDepth == 0 then return C:burst(C.slash, C, text) end
    local cmd, rest = text:match("^(/%S+)%s*(.-)$")
    if not cmd then error("wowstub: not a slash command: " .. tostring(text)) end
    cmd = cmd:lower()
    for key, handler in pairs(C.G.SlashCmdList) do
        local i = 1
        while true do
            local alias = rawget(C.G, "SLASH_" .. key .. i)
            if not alias then break end
            if alias:lower() == cmd then
                C:safecall("slash " .. text, handler, rest, C.G.ChatFrame1EditBox)
                return true
            end
            i = i + 1
        end
    end
    C.errors[#C.errors + 1] = { message = "no such slash command: " .. cmd, traceback = "", where = "slash",
                                phase = C.phase }
    return false
end

-- ---------------------------------------------------------------------------
-- The mouse
-- ---------------------------------------------------------------------------
function Client:click(frame, button)
    local C = self
    return C:burst(function() return C:safecall("click", function() frame:Click(button or "LeftButton") end) end)
end

function Client:hover(frame)
    local C = self
    if C.burstDepth == 0 then return C:burst(C.hover, C, frame) end
    local s = frame.__s
    C.mouseFocus = frame
    if s.scripts.OnEnter then C:safecall("OnEnter", s.scripts.OnEnter, frame, true) end
    if s.scripts.OnLeave then C:safecall("OnLeave", s.scripts.OnLeave, frame, true) end
    C.mouseFocus = nil
end

--- Use the mouse on everything visible under root: a left and a right click on each button that has an
--- OnClick (enabled ones), mouse down / up on frames with those scripts, the wheel on what scrolls. A
--- click may close or redraw the window, so every target is checked again just before its turn;
--- between(frame) runs after each (a test settles the clock there). Returns clicks made, targets seen.
function Client:clickAll(root, between)
    local C = self
    local targets = {}
    for _, f in ipairs(C:visibleFrames(root)) do
        local sc = f.__s.scripts
        if sc.OnClick or sc.OnMouseDown or sc.OnMouseUp or sc.OnMouseWheel then targets[#targets + 1] = f end
    end
    local done = 0
    for _, f in ipairs(targets) do
        local sc = f.__s.scripts
        for _, button in ipairs({ "LeftButton", "RightButton" }) do
            if f:IsVisible() then
                if sc.OnClick and f.Click and not f.__s.disabled then
                    C:click(f, button)
                    done = done + 1
                elseif sc.OnMouseDown or sc.OnMouseUp then
                    C:burst(function()
                        if sc.OnMouseDown then C:safecall("OnMouseDown", sc.OnMouseDown, f, button) end
                        if sc.OnMouseUp then C:safecall("OnMouseUp", sc.OnMouseUp, f, button, true) end
                    end)
                    done = done + 1
                end
                if between then between(f) end
            end
        end
        if sc.OnMouseWheel and f:IsVisible() then
            C:burst(function()
                C:safecall("OnMouseWheel", sc.OnMouseWheel, f, -1)
                C:safecall("OnMouseWheel", sc.OnMouseWheel, f, 1)
            end)
            done = done + 1
            if between then between(f) end
        end
    end
    return done, #targets
end

--- Press every entry of every context menu opened since `from` (an index into C.menus), submenus too,
--- and ask each checkbox and radio whether it is selected. Returns how many entries were pressed.
function Client:menuAll(from)
    local C = self
    local n = 0
    local function walk(items)
        for _, e in ipairs(items) do
            if e.isSelected then C:safecall("menu isSelected", e.isSelected, e.data) end
            if e.onClick then
                n = n + 1
                C:burst(function() return C:safecall("menu " .. tostring(e.text), e.onClick, e.data) end)
            end
            if e.children then walk(e.children) end
        end
    end
    for i = (from or 0) + 1, #C.menus do walk(C.menus[i].items) end
    return n
end

--- Every frame below `root` (root included) that is visible, depth first.
function Client:visibleFrames(root, out)
    out = out or {}
    if not root:IsVisible() then return out end
    out[#out + 1] = root
    for _, child in ipairs(root.__s.children or {}) do self:visibleFrames(child, out) end
    return out
end

--- Hover everything visible under root that has an OnEnter. Returns how many there were.
function Client:hoverAll(root)
    local n = 0
    for _, f in ipairs(self:visibleFrames(root)) do
        if f.__s.scripts.OnEnter and f:IsVisible() then
            self:hover(f)
            n = n + 1
        end
    end
    return n
end

--- The text on screen under root: every visible font string that has some, in creation order.
function Client:texts(root, out)
    out = out or {}
    if not root:IsVisible() then return out end
    for _, r in ipairs(root.__s.regions or {}) do
        if r.__s.isText and r.__s.shown and r.__s.text and r.__s.text ~= "" then out[#out + 1] = r.__s.text end
    end
    for _, child in ipairs(root.__s.children or {}) do self:texts(child, out) end
    return out
end

--- A snapshot of the work counters, for before / after arithmetic (see tests/smoke.lua).
function Client:counters()
    local C = self
    local c = C.counts
    return {
        clock = real.clock(), work = work.on and work.n or nil,
        frames = c.CreateFrame or 0,
        textures = (c.CreateTexture or 0) + (c.CreateMaskTexture or 0) + (c.CreateLine or 0),
        fontStrings = c.CreateFontString or 0,
        setText = (c.SetText or 0) + (c.SetFormattedText or 0),
        setPoint = (c.SetPoint or 0) + (c.SetAllPoints or 0),
        show = (c.Show or 0) + (c.Hide or 0) + (c.SetShown or 0),
        widgetCalls = C.widgetCalls and C.widgetCalls() or 0,
        timers = C.stats.timersMade, events = C.stats.eventsFired, handlers = C.stats.handlersRun,
        onUpdate = C.stats.onUpdate, rendered = C.stats.frames, prints = C.stats.prints,
        errors = #C.errors, swallowed = #C.swallowed, now = C.now,
    }
end

Stub.Client = Client
Stub.DEFAULTS = DEFAULTS
Stub.PROF_NAMES = PROF_NAMES
Stub.QUALITY = QUALITY
Stub.CLASSES = CLASSES

-- the game API lives in its own file, to keep this one readable
dofile(HERE .. "/wowstub_api.lua")(Stub, Client, real)

return Stub
