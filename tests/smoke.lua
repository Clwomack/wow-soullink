-- Smoke test: loads the WHOLE addon in the fake client (tests/wowstub.lua) and uses it the way a player does.
--
--     lua5.1 tests/smoke.lua                      the working tree, both characters, two sessions each
--     PI_ROOT=<folder of another copy> lua5.1 tests/smoke.lua
--     luajit tests/smoke.lua --only tailor -v
--
--   --only tailor|blacksmith   one character          --no-reload   skip the second session (after /reload)
--   --runs N                   repeat the whole run N times and print the fastest time of each phase
--   --real-slices              let the planner's "6 ms a frame" be real CPU time (the counts then vary a
--                              little from run to run: see SLICES below)
--   -v                         load time per file, the chat frame, the stub's unknown-method list
--   --chat                     print every chat line as it is written
--
-- WHAT IT DOES, per character and twice (a first login, then the same again after a simulated /reload):
--   load      every file of ProjectIncome.toc, in order
--   login     ADDON_LOADED, VARIABLES_LOADED, SPELLS_CHANGED, PLAYER_LOGIN, PLAYER_ENTERING_WORLD,
--             SKILL_LINES_CHANGED, BAG_UPDATE x5 + BAG_UPDATE_DELAYED, then 3 s of frames (the rank scan is at 2 s)
--   plan      the first route for the character's profession: frames until the background planner is done
--   window    /pi, then each tab; the tabs again; every other /pi and /pilib command
--   events    one skill point; 50 bag changes in 50 frames; a new price snapshot
--   self test SW.SelfTest.Run() and /pilib test
--   the rest  the profession window (the guide opens beside it), one craft, a trainer, a merchant, an auction
--             scan, the bank, the mouse over everything visible, the minimap button, thirty idle seconds
--   /reload   PLAYER_LOGOUT, the saved variables through their text form, a new client
--
-- IT FAILS (exit code 1, every traceback printed) on:
--   * any Lua error, wherever it happened: loading a file, an event handler, a timer, a script, a slash
--     command. The addon wraps nearly all of its handlers in pcall and says nothing unless debug is on; the
--     stub's pcall keeps those too, and they count exactly like the others.
--   * an expectation below that does not hold (no route, an empty window, a self test that reports a failure).
-- A global the addon read that the stub does not define, and a widget method the stub does not know, are
-- listed at the end. They are not failures: both happen in the real client too (optional addons, frames that
-- only exist while open) - but a new name there after a change is the first thing to look at.
--
-- THE TABLE. One row per phase: what the phase cost from its trigger until the addon had nothing left to do
-- (no route being planned, no timer of its own still due).
--   ms        CPU time of this process (os.clock). The stub's own bookkeeping is in it: compare runs of this
--             script with each other, never with the game.
--   frames    CreateFrame calls made by the addon (template children the client would build are not counted)
--   regions   textures + font strings created
--   SetText   SetText + SetFormattedText calls, on anything
--   Solve / Once   calls to SW.Solver.Solve and SW.Solver.SolveOnce
--   plan      frames the background planner needed (Plan.Solving() was true at their start)
--   rendered  frames the phase lasted
--
-- SLICES. Plan.lua gives the planner 6 ms of each frame, measured with debugprofilestop. Real CPU time
-- there makes the number of frames a route takes - and so which redraw sees the finished route - depend on
-- how busy this machine is, and the SetText count then moves by a few from run to run. By default the
-- stub's debugprofilestop is therefore a counter: every call is 0.25 ms later than the one before, which
-- gives the planner 24 steps a frame, every run. --real-slices puts real time back.
local HERE = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$") or "."
local Stub = dofile(HERE .. "/wowstub.lua")

-- ---------------------------------------------------------------------------
-- Arguments
-- ---------------------------------------------------------------------------
local args = { runs = 1 }
do
    local i = 1
    while arg and arg[i] do
        local a = arg[i]
        if a == "-v" or a == "--verbose" then args.verbose = true
        elseif a == "--chat" then args.chat = true
        elseif a == "--no-reload" then args.noReload = true
        elseif a == "--real-slices" then args.realSlices = true
        elseif a == "--only" then i = i + 1; args.only = arg[i]
        elseif a == "--runs" then i = i + 1; args.runs = math.max(1, tonumber(arg[i]) or 1)
        else
            io.stderr:write("usage: lua5.1 tests/smoke.lua [--only tailor|blacksmith] [--no-reload] [--runs N] "
                .. "[--real-slices] [-v] [--chat]\n")
            os.exit(a == "-h" or a == "--help" and 0 or 2)
        end
        i = i + 1
    end
end

-- ---------------------------------------------------------------------------
-- The two characters
-- ---------------------------------------------------------------------------
local CHARACTERS = {
    { key = "tailor", title = "a fresh Tailor at skill 1 (nothing in the bags, 1g 50s)", prof = 197, loot = 2589,
      cfg = { name = "Stitch", class = "MAGE", level = 8, money = 15000,
              professions = { [197] = { rank = 1, max = 75 } } } },
    -- 150 of 225: Expert already trained. Known recipes: every trainer and auto-learned recipe whose learn
    -- rank is 150 or less (the stub's "auto" set). Mining too, as most blacksmiths have. A hammer, bars
    -- and stones in the bags, more bars in the bank.
    { key = "blacksmith", title = "a Blacksmith at 150 of 225 (trainer recipes to 150 known, Mining 165, 41g)",
      prof = 164, loot = 3575,
      cfg = { name = "Anvil", class = "WARRIOR", level = 34, money = 412300,
              professions = { [164] = { rank = 150, max = 225 }, [186] = { rank = 165, max = 225 } },
              bags = { [5956] = 1, [2901] = 1, [3575] = 14, [2841] = 9, [3478] = 6, [2838] = 12, [3859] = 4,
                       [3466] = 5 },
              bank = { [2840] = 20, [2842] = 6 } } },
}

-- Globals the addon reads that are nil in a plain client: other addons it works with when they are
-- there, Blizzard frames that exist only while their window is open, its own saved variables on a first
-- login, and names it tests for before making them.
local OPTIONAL_GLOBALS = {
    Auctionator = "addon", TSM_API = "addon", Questie = "addon", QuestieDB = "addon", QuestieLoader = "addon",
    TomTom = "addon", AUCTIONATOR_PRICE_DATABASE = "addon", AUCTIONATOR_CONFIG = "addon",
    ProjectIncomeDB = "saved variable, first login", ProjectIncomeCharDB = "saved variable, first login",
    ProjectIncomeMarketData = "the market addon is not installed",
    MerchantFrame = "frame of a closed window", AuctionHouseFrame = "frame of a closed window",
    AuctionFrame = "frame of a closed window", ProfessionsFrame = "frame of a closed window",
    ClassTrainerFrame = "frame of a closed window", ClassTrainerFrame_Update = "function of a closed window",
    TradeSkillFrame = "frame of a closed window", CraftFrame = "frame of a closed window",
    LibStub = "tested before it is made", ChatFrame1EditBox = "the stub's own (slash commands)",
    GetCoinTextureString = "not a global in Forever (Core.lua)",
}

-- ---------------------------------------------------------------------------
-- One session
-- ---------------------------------------------------------------------------
local clock = os.clock

local function wrapSolver(C)
    local SW = rawget(C.G, "ProjectIncome")
    local Solver = SW and SW.Solver
    C.solver = { solve = 0, once = 0 }
    if not Solver then return end
    local solve, once = Solver.Solve, Solver.SolveOnce
    if solve then
        Solver.Solve = function(...) C.solver.solve = C.solver.solve + 1 return solve(...) end
    end
    if once then
        Solver.SolveOnce = function(...) C.solver.once = C.solver.once + 1 return once(...) end
    end
end

local function snap(C)
    local k = C.counts
    return {
        t = clock(),
        frames = k.CreateFrame or 0,
        regions = (k.CreateTexture or 0) + (k.CreateMaskTexture or 0) + (k.CreateLine or 0) + (k.CreateFontString or 0),
        setText = (k.SetText or 0) + (k.SetFormattedText or 0),
        solve = C.solver and C.solver.solve or 0, once = C.solver and C.solver.once or 0,
        rendered = C.stats.frames, plan = C.planFrames or 0,
        errors = #C.errors, swallowed = #C.swallowed, chat = #C.chat,
    }
end

local Session = {}
Session.__index = Session

local function newSession(def, C, number)
    local S = setmetatable({ def = def, C = C, number = number, rows = {}, failed = {}, notes = {} }, Session)
    C.planFrames = 0
    return S
end

function Session:expect(ok, what)
    if not ok then self.failed[#self.failed + 1] = ("[%s] %s"):format(self.C.phase or "?", what) end
    return ok
end

--- Frames until the addon is idle: no route being planned, and a second later still none (the redraws are
--- debounced by 0.1 s, the rank and recipe scans by up to 1 s, and any of them may ask for a route).
function Session:settle(seconds)
    local C = self.C
    local SW = C.G.ProjectIncome
    local Plan = SW and SW.Plan
    for _ = 1, 40 do
        if Plan and Plan.Solving and Plan.Solving() then
            local n = C:runUntil(function() return not Plan.Solving() end, 30000)
            C.planFrames = C.planFrames + n
            if Plan.Solving() then
                self:expect(false, "the background planner was still running after 30000 frames")
                return
            end
        end
        C:advance(seconds or 1.2)
        if not (Plan and Plan.Solving and Plan.Solving()) then return end
    end
    self:expect(false, "planning kept restarting: forty rounds and still a route in the works")
end

--- Run one phase and record what it cost. fn may return a short note for the table.
function Session:phase(name, fn, settle)
    local C = self.C
    C.phase = name
    local a = snap(C)
    local note
    C:safecall("phase: " .. name, function()
        note = fn()
        if settle ~= false then self:settle(type(settle) == "number" and settle or nil) end
    end)
    local b = snap(C)
    local row = { name = name, note = note }
    for k, v in pairs(b) do row[k] = v - a[k] end
    row.ms = row.t * 1000
    self.rows[#self.rows + 1] = row
    if args.verbose then
        io.write(("    %-28s %8.1f ms\n"):format(name, row.ms))
        io.flush()
    end
    return row
end

local function texts(C, frame)
    if not frame then return {} end
    return C:texts(frame)
end

local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

function Session:run(isLast)
    local S, C, def = self, self.C, self.def
    local G = C.G
    local SW, LIB
    local prof = def.prof

    -- load ------------------------------------------------------------------------------------------
    S:phase("load the addon", function()
        C:loadAddon()
        SW = rawget(G, "ProjectIncome")
        S:expect(type(SW) == "table", "the addon did not create its ProjectIncome table")
        return ("%d files"):format(#C.toc.files)
    end, false)
    if type(SW) ~= "table" or not (SW.Plan and SW.Prof and SW.Solver) then
        S:expect(false, "Core did not load: nothing else can run")
        return
    end
    LIB = SW.LIB
    if not C.solver then wrapSolver(C) end        -- the file hook did not see Core/Solver.lua by that name

    -- login -----------------------------------------------------------------------------------------
    S:phase("login", function()
        C:login(S.number > 1)
        C:advance(3)
        local mine = SW.Prof.Mine()
        S:expect(SW.CharProf(prof).has == true, "the character's profession was not found by the rank scan")
        S:expect(SW.Prof.Rank(prof) == C.char.profs[prof].rank, "the scanned rank is not the character's")
        S:expect(SW.Prices.Status() == "addon", "the market snapshot was not read (status " .. tostring(SW.Prices.Status()) .. ")")
        return ("%s %d/%d, %d recipes known, prices: %s"):format(SW.ProfName(prof), SW.Prof.Rank(prof),
            SW.CharProf(prof).max or 0, count(SW.CharProf(prof).known or {}), tostring(SW.Prices.Status())), mine
    end)

    -- the first route ---------------------------------------------------------------------------------
    local function routeLine()
        local route = SW.Plan.RouteIfReady and SW.Plan.RouteIfReady(prof) or SW.Plan.Route(prof)
        if not (route and route.steps) then return nil end
        local crafts, cost = 0, 0
        for _, s in ipairs(route.steps) do crafts = crafts + (s.crafts or 0); cost = cost + (s.cost or 0) end
        return ("%d-%d: %d steps, %d crafts, %.2fg"):format(route.from or 0, route.to or 0, #route.steps, crafts,
            cost / 10000), route
    end
    S:phase("first route", function()
        SW.Plan.Route(prof)           -- what the guide asks the moment it is shown
        S:settle()
        local line, route = routeLine()
        S:expect(route ~= nil, "no route after planning")
        S:expect(route == nil or #route.steps > 0, "the route has no steps")
        return line
    end, false)

    -- the window --------------------------------------------------------------------------------------
    local function window() return rawget(G, "ProjectIncomeFrame") end
    S:phase("/pi (window opens)", function()
        C:slash("/pi")
        S:settle()
        local win = window()
        S:expect(win ~= nil and win:IsShown(), "/pi did not show the window")
        local t = texts(C, win)
        S:expect(#t >= 10, ("the window shows only %d texts"):format(#t))
        return ("%d texts visible"):format(#t)
    end, false)

    local TABS = { { "route", "/pi route" }, { "guide", "/pi guide" }, { "shopping", "/pi shop" },
                   { "trainers", "/pi trainers" }, { "income", "/pi income" } }
    local splitShop = SW.Settings().splitShop ~= false
    for _, tab in ipairs(TABS) do
        S:phase("tab: " .. tab[1], function()
            if tab[1] == "shopping" and splitShop then C:slash("/pi split") end   -- else it is beside the route
            C:slash(tab[2])
            S:settle()
            local win = window()
            S:expect(win and win:IsShown(), tab[2] .. " did not show the window")
            local t = texts(C, win)
            S:expect(#t >= 5, ("%s shows only %d texts"):format(tab[2], #t))
            local hovered = win and C:hoverAll(win) or 0
            if tab[1] == "shopping" and splitShop then C:slash("/pi split") S:settle() end
            return ("%d texts, %d tooltips"):format(#t, hovered)
        end, false)
    end
    S:phase("tab: settings (/pi config)", function()
        C:slash("/pi config")
        S:settle()
        local welcome = rawget(G, "LibForeverWelcome")
        local shown = (welcome and welcome:IsShown()) or (rawget(G, "SettingsPanel") and G.SettingsPanel:IsShown())
        S:expect(shown, "/pi config opened nothing")
        local n = welcome and #texts(C, welcome) or 0
        if welcome and welcome:IsShown() then C:hoverAll(welcome) end
        C:slash("/pi options")
        S:settle()
        if welcome then welcome:Hide() end
        if rawget(G, "SettingsPanel") then G.SettingsPanel:Hide() end
        return ("%d texts"):format(n)
    end, false)
    S:phase("all five tabs again", function()
        for _, tab in ipairs(TABS) do
            C:slash(tab[2])
            S:settle(0.3)
        end
        C:slash("/pi route")
    end)

    -- every other command -----------------------------------------------------------------------------
    S:phase("the other / commands", function()
        local rank = SW.Prof.Rank(prof)
        local list = {
            "/pi help", "/pi intro", "/pi stock", "/pi prices", "/pi check", "/pi de", "/pi disenchant",
            "/pi cheap", "/pi fast", "/pi debug drift", "/pi nonsense",
            "/pi target " .. math.min(299, rank + 60), "/pi target", "/pi target off",
            "/pi from " .. math.min(250, rank + 40), "/pi from", "/pi from off",
            "/pi luck", "/pi luck bad", "/pi luck good", "/pi luck avg", "/pi luck average",
            "/pi lock", "/pi lock", "/pi lock on", "/pi lock off", "/pi unlock",
            "/pi split", "/pi split",
            "/income", "/income",                       -- the alias: closes the window, opens it again
            "/pilib", "/pilib settings", "/pilib debug",
        }
        for _, cmd in ipairs(list) do
            local before = #C.errors + #C.swallowed
            C:slash(cmd)
            S:settle(0.4)
            if #C.errors + #C.swallowed > before then S.notes[#S.notes + 1] = "error during " .. cmd end
        end
        local welcome = rawget(G, "LibForeverWelcome")
        if welcome then welcome:Hide() end
        S:expect(SW.Solver.Luck() == "average", "luck was not put back to average")
        S:expect(not SW.Plan.Locked(prof), "the route was left locked")
        S:expect(SW.CharProf(prof).target == nil and SW.CharProf(prof).from == nil, "target or from was left set")
        C:slash("/pi route")
        return ("%d commands"):format(#list)
    end)

    -- a skill point -----------------------------------------------------------------------------------
    S:phase("skill-up (1 point)", function()
        local before = SW.Prof.Rank(prof)
        C:skillUp(prof, 1)
        S:settle()
        S:expect(SW.Prof.Rank(prof) == before + 1, ("the addon still says %d after a skill-up from %d"):format(SW.Prof.Rank(prof), before))
        return ("%d -> %d"):format(before, SW.Prof.Rank(prof))
    end, false)

    -- fifty bag changes ---------------------------------------------------------------------------------
    S:phase("50 x BAG_UPDATE in 50 frames", function()
        local item = def.loot
        for _ = 1, 50 do
            C:give(item, 1)
            C:fire("BAG_UPDATE", 0)
            C:fire("BAG_UPDATE_DELAYED")
            C:frame()
        end
        C:advance(4.5)                -- the addon folds bag changes into one re-read 3 s after the first
        S:settle()
        S:expect(SW.Plan.Count(item) == C.char.bags[item], "the addon's count of the looted item is wrong")
        return ("+50 %s"):format(C.itemName(item))
    end, false)

    -- new prices ----------------------------------------------------------------------------------------
    -- In the game a snapshot is a Lua file: it arrives with a login or a /reload, which is what the second
    -- session is. Within a session the only thing that tells the planner prices moved is its own
    -- PRICES_CHANGED (an auction scan ends with it), so that is what is fired here, on a snapshot six hours
    -- older than the one the session began with.
    S:phase("new price snapshot", function()
        local hourly = dofile(HERE .. "/prices/hourly.lua")
        local pick = hourly[math.max(1, #hourly - 6)]
        local before = routeLine()
        C:setMarket(pick[2], nil, nil, 60)
        SW.Fire("PRICES_CHANGED")
        S:settle()
        local after, route = routeLine()
        S:expect(route ~= nil, "no route after the price change")
        return ("%s (was %s)"):format(tostring(after), tostring(before))
    end, false)

    -- the self tests ------------------------------------------------------------------------------------
    S:phase("SW.SelfTest.Run()", function()
        local ok, msg = SW.SelfTest.Run()
        S:expect(ok == true, "SW.SelfTest.Run(): " .. tostring(msg))
        return tostring(msg)
    end)
    S:phase("/pilib test", function()
        local passed, failed = LIB.RunSelfTests()
        S:expect((failed or 0) == 0, ("/pilib test: %s failed"):format(tostring(failed)))
        C:slash("/pilib test")
        return ("%s passed, %s failed"):format(tostring(passed), tostring(failed))
    end)

    -- the rest of the game --------------------------------------------------------------------------------
    S:phase("profession window opens", function()
        C:slash("/pi")                                   -- shut, as when a player walks up to an anvil
        S:expect(not SW.WindowShown(), "/pi did not close the window")
        SW.Settings().guideClosed = false                -- the X is a decision; undo it, we only tidied up
        C:openProfession(prof)
        S:settle()
        S:expect(SW.Prof.OpenLine() == prof, "the addon did not notice the profession window")
        S:expect(SW.WindowShown(), "the guide did not open beside the profession window")
        local host = rawget(G, "ProjectIncomeHostTab")
        local win = window()
        local hovered = win and win:IsShown() and C:hoverAll(win) or 0
        if rawget(G, "ProfessionsFrame") then hovered = hovered + C:hoverAll(G.ProfessionsFrame) end
        return ("guide %s, side tab %s, %d tooltips"):format(SW.WindowShown() and "open" or "closed",
            host and "made" or "missing", hovered)
    end, false)
    S:phase("one craft", function()
        local cur = SW.Plan.Current(prof)
        local step = cur and cur.step
        if not (step and step.spell) then return "no current step" end
        local e = C.recipeBySpell[step.spell]
        if not e then return "the step's recipe is not in the data" end
        local mats = e.r[10] or {}
        for i = 1, #mats, 2 do C:give(mats[i], mats[i + 1] * 2) end
        C:fire("BAG_UPDATE", 0)
        C:fire("BAG_UPDATE_DELAYED")
        if not C:knows(step.spell) then C:learn(step.spell) end
        S:settle()
        local made = C:craft(step.spell, 2, 1)
        C:advance(4.5)
        S:settle()
        return ("%s x%d, one skill point"):format(C.spellName(step.spell) or step.spell, made)
    end, false)
    S:phase("profession window closes", function()
        C:closeProfession()
        S:settle()
        S:expect(SW.Prof.OpenLine() == nil, "the addon still thinks the profession window is open")
    end, false)
    S:phase("a trainer", function()
        local services = C:openTrainer(prof)
        S:settle()
        local bought
        for i = 1, G.GetNumTrainerServices() do
            local _, kind = G.GetTrainerServiceInfo(i)
            if kind == "available" then G.BuyTrainerService(i) bought = i break end
        end
        S:settle()
        C:closeTrainer()
        S:settle()
        return ("%d services, %s"):format(#services, bought and "one bought" or "none to buy")
    end, false)
    S:phase("a merchant", function()
        C:openMerchant({ { id = 2320, price = 10 }, { id = 2880, price = 100 }, { id = 3466, price = 2000 },
                         { id = 2901, price = 81 }, { id = 5956, price = 18 } })
        S:settle()
        G.BuyMerchantItem(1, 5)
        C:fire("PLAYER_MONEY")
        C:fire("BAG_UPDATE", 0)
        C:fire("BAG_UPDATE_DELAYED")
        C:fire("MERCHANT_UPDATE")
        S:settle()
        C:closeMerchant()
        C:advance(4.5)
        S:settle()
    end, false)
    S:phase("an auction scan", function()
        C:openAuctionHouse()
        S:settle()
        local can = SW.Prices.CanScan and SW.Prices.CanScan()
        if can and SW.Prices.StartScan then SW.Prices.StartScan() end
        C:advance(3)
        S:settle()
        local scanning = SW.Prices.Scanning and SW.Prices.Scanning()
        C:closeAuctionHouse()
        C:advance(3)
        S:settle()
        return ("%d listings, scan %s"):format(#(C.state.replicate or {}), not can and "not offered"
            or (scanning and "did not finish") or "finished")
    end, false)
    S:phase("the bank", function()
        C:openBank()
        S:settle()
        C:fire("PLAYERBANKSLOTS_CHANGED", 1)
        C:closeBank()
        S:settle()
    end, false)
    S:phase("minimap button and compartment", function()
        local n = 0
        for _, f in ipairs(C.frames) do
            local name = f.__s.name
            if name and name:find("^LibDBIcon10_") then
                C:hover(f)
                n = n + 1
            end
        end
        G.ProjectIncome_OnAddonCompartmentEnter(nil, G.Minimap)
        G.ProjectIncome_OnAddonCompartmentLeave()
        G.ProjectIncome_OnAddonCompartmentClick(nil, "LeftButton")
        S:settle(0.4)
        G.ProjectIncome_OnAddonCompartmentClick(nil, "LeftButton")
        S:settle(0.4)
        G.ProjectIncome_OnAddonCompartmentClick(nil, "RightButton")
        S:settle(0.4)
        local welcome = rawget(G, "LibForeverWelcome")
        if welcome then welcome:Hide() end
        return ("%d minimap button%s"):format(n, n == 1 and "" or "s")
    end, false)
    S:phase("30 idle seconds, window open", function()
        if not SW.WindowShown() then C:slash("/pi") end
        C:advance(30)
        return ("%d frames drawn"):format(1800)
    end)

    if not isLast then
        S:phase("/reload (logout half)", function()
            S.next = C:reload()
            return ("saved variables: %d + %d bytes"):format(S.next.savedBytes.account, S.next.savedBytes.char)
        end, false)
    end
end

-- ---------------------------------------------------------------------------
-- A whole run for one character: the first session, then the second after /reload
-- ---------------------------------------------------------------------------
local function runCharacter(def)
    local cfg = {}
    for k, v in pairs(def.cfg) do cfg[k] = v end
    cfg.echo = args.chat
    cfg.sliceClock = args.realSlices and "real" or 0.25
    cfg.afterFile = function(C, rel) if rel == "Core/Solver.lua" then wrapSolver(C) end end
    local sessions = {}
    local C = Stub.new(cfg)
    local n = 1
    while C do
        local S = newSession(def, C, n)
        sessions[n] = S
        local last = args.noReload or n == 2
        local ok, err = xpcall(function() S:run(last) end, debug.traceback)
        if not ok then
            C.errors[#C.errors + 1] = { message = "the smoke test itself broke", traceback = tostring(err),
                                        where = "smoke.lua", phase = C.phase }
        end
        C = S.next
        n = n + 1
    end
    return sessions
end

-- ---------------------------------------------------------------------------
-- Reporting
-- ---------------------------------------------------------------------------
local function printTable(S, best)
    local C = S.C
    io.write(("\n  session %d - %s\n"):format(S.number, S.number == 1 and "first login, no saved variables"
        or "after /reload, saved variables kept"))
    io.write(("  %-32s %9s %7s %8s %8s %6s %6s %6s %9s  %s\n"):format("phase", "ms", "frames", "regions", "SetText",
        "Solve", "Once", "plan", "rendered", "what happened"))
    io.write("  " .. ("-"):rep(132) .. "\n")
    local tot = { ms = 0, frames = 0, regions = 0, setText = 0, solve = 0, once = 0, plan = 0, rendered = 0 }
    for i, r in ipairs(S.rows) do
        local ms = best and best[i] or r.ms
        io.write(("  %-32s %9.1f %7d %8d %8d %6d %6d %6d %9d  %s%s\n"):format(r.name, ms, r.frames, r.regions,
            r.setText, r.solve, r.once, r.plan, r.rendered, r.note or "",
            (r.errors + r.swallowed > 0) and ("  ** %d ERROR(S) **"):format(r.errors + r.swallowed) or ""))
        tot.ms = tot.ms + ms
        for k in pairs(tot) do if k ~= "ms" then tot[k] = tot[k] + r[k] end end
    end
    io.write("  " .. ("-"):rep(132) .. "\n")
    io.write(("  %-32s %9.1f %7d %8d %8d %6d %6d %6d %9d\n"):format("total", tot.ms, tot.frames, tot.regions,
        tot.setText, tot.solve, tot.once, tot.plan, tot.rendered))
    local byType = {}
    for t, n in pairs(C.byType) do byType[#byType + 1] = ("%s %d"):format(t, n) end
    table.sort(byType)
    io.write(("  frames alive at the end: %d (%s); timers made %d; events fired %d; chat lines %d\n"):format(
        #C.frames, table.concat(byType, ", "), C.stats.timersMade, C.stats.eventsFired, #C.chat))
end

local function printProblems(S)
    local C = S.C
    local bad = 0
    local function show(kind, list)
        for i, e in ipairs(list) do
            bad = bad + 1
            io.write(("\n  %s #%d  [session %d, phase: %s%s]\n"):format(kind, i, S.number, tostring(e.phase),
                e.where and (", in: " .. e.where) or ""))
            io.write("    " .. tostring(e.traceback or e.message):gsub("\n", "\n    ") .. "\n")
        end
    end
    show("LUA ERROR", C.errors)
    show("LUA ERROR CAUGHT BY THE ADDON'S OWN pcall (silent in game)", C.swallowed)
    for _, f in ipairs(S.failed) do
        bad = bad + 1
        io.write(("\n  EXPECTATION FAILED  [session %d] %s\n"):format(S.number, f))
    end
    return bad
end

local function printLoose(sessions)
    -- undefined globals and unknown widget methods, over both sessions
    local undefined, unknown = {}, {}
    for _, S in ipairs(sessions) do
        for name, where in pairs(S.C.undefined) do
            if type(name) == "string" and not undefined[name] then undefined[name] = where end
        end
        for name, n in pairs(S.C.unknown) do unknown[name] = (unknown[name] or 0) + n end
    end
    local known, new = {}, {}
    for name, where in pairs(undefined) do
        local why = OPTIONAL_GLOBALS[name] or (name:find("^ProjectIncomeFont") and "its own font, tested before it is made")
            or (name:find("^LibDBIcon") and "LibDBIcon's own") or (name:find("^SLASH_") and "the stub looking for aliases")
        if why then known[#known + 1] = name else new[#new + 1] = ("%s (first read at %s)"):format(name, where) end
    end
    table.sort(known)
    table.sort(new)
    io.write(("\n  globals read while nil: %d expected (%s)\n"):format(#known, table.concat(known, ", ")))
    if #new > 0 then
        io.write(("  globals read while nil that are NOT on the expected list: %d\n"):format(#new))
        for _, line in ipairs(new) do io.write("    " .. line .. "\n") end
    end
    local list = {}
    for name, n in pairs(unknown) do list[#list + 1] = ("%s x%d"):format(name, n) end
    table.sort(list)
    if #list > 0 then
        io.write(("  widget methods the stub has no entry for (answered with nothing): %s\n"):format(table.concat(list, ", ")))
    end
    return #new, #list
end

-- ---------------------------------------------------------------------------
-- Main
-- ---------------------------------------------------------------------------
local started = clock()
local root = Stub.DEFAULTS.root
io.write(("Project Income smoke test - addon at %s - %s\n"):format(root, _VERSION .. (jit and (" / " .. jit.version) or "")))
local totalBad = 0
local ran = 0
for _, def in ipairs(CHARACTERS) do
    if not args.only or args.only == def.key then
        ran = ran + 1
        io.write(("\n== %s ==\n"):format(def.title))
        io.flush()
        local sessions = runCharacter(def)
        -- more runs: the counts must not move, the times are the fastest seen
        local best = {}
        for si, S in ipairs(sessions) do
            best[si] = {}
            for i, r in ipairs(S.rows) do best[si][i] = r.ms end
        end
        local unstable = {}
        for _ = 2, args.runs do
            local again = runCharacter(def)
            for si, S in ipairs(again) do
                local first = sessions[si]
                for i, r in ipairs(S.rows) do
                    local f = first and first.rows[i]
                    if f then
                        if r.ms < best[si][i] then best[si][i] = r.ms end
                        for _, k in ipairs({ "frames", "regions", "setText", "solve", "once" }) do
                            if r[k] ~= f[k] then
                                unstable[("session %d, %s: %s was %d, then %d"):format(si, r.name, k, f[k], r[k])] = true
                            end
                        end
                    end
                end
            end
        end
        if args.verbose then
            local C = sessions[1].C
            io.write("\n  load time per file (session 1):\n")
            local times = {}
            for _, t in ipairs(C.loadTimes or {}) do times[#times + 1] = t end
            table.sort(times, function(a, b) return a.ms > b.ms end)
            for i = 1, math.min(12, #times) do io.write(("    %7.1f ms  %s\n"):format(times[i].ms, times[i].file)) end
        end
        for si, S in ipairs(sessions) do
            printTable(S, best[si])
            for _, note in ipairs(S.notes) do io.write("  note: " .. note .. "\n") end
        end
        for line in pairs(unstable) do io.write("  NOT REPRODUCIBLE: " .. line .. "\n") end
        printLoose(sessions)
        for _, S in ipairs(sessions) do totalBad = totalBad + printProblems(S) end
        if args.verbose then
            for _, S in ipairs(sessions) do
                io.write(("\n  chat frame, session %d (%d lines):\n"):format(S.number, #S.C.chat))
                for _, line in ipairs(S.C.chat) do io.write("    " .. line:sub(1, 240) .. "\n") end
            end
        end
    end
end
if ran == 0 then
    io.stderr:write("no such character: " .. tostring(args.only) .. "\n")
    os.exit(2)
end
io.write(("\n%s  (%.1f s)\n"):format(totalBad == 0 and "SMOKE TEST PASSED: no Lua errors, every expectation held"
    or ("SMOKE TEST FAILED: %d problem%s above"):format(totalBad, totalBad == 1 and "" or "s"), clock() - started))
os.exit(totalBad == 0 and 0 or 1)
