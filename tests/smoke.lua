-- Smoke test: loads the WHOLE addon in the fake client (tests/wowstub.lua) and uses it the way a player does.
--
--     lua5.1 tests/smoke.lua                      the working tree, both characters, two sessions each
--     PI_ROOT=<folder of another copy> lua5.1 tests/smoke.lua
--     lua5.1 tests/smoke.lua --against .lab/extract/addon/ProjectIncome      what changed since 1.5.3
--     luajit tests/smoke.lua --only tailor -v
--
--   --only tailor|blacksmith|newcomer   one character    --no-reload   skip the second session (after /reload)
--   --runs N                   repeat the whole run N times and print the fastest time of each phase
--   --real-slices              let the planner's "6 ms a frame" be real CPU time (the counts then vary a
--                              little from run to run: see SLICES below)
--   --events                   list the game events the addon registered and how often each was fired
--   --no-clicks                skip the last phase (the mouse on every button of every tab)
--   --against FOLDER           run the same on a second copy of the addon (say the untouched 1.5.3) and
--                              print, phase by phase, every count that differs between the two, and
--                              every text that is on one screen and not the other when the phase ends
--   --coverage                 list every function of the addon that never ran (lua5.1 and luac5.1 needed;
--                              three to five times slower, and the kVM figures of such a run mean nothing)
--   -v                         each phase as it finishes, load time per file, the whole chat frame
--   --chat                     print every chat line as it is written
--
-- THREE CHARACTERS: a fresh Tailor at skill 1; a Blacksmith at 150 with the trainer's recipes (one still to
-- buy), Mining, and bars in the bags and the bank; and a newcomer with gathering professions only, who gets
-- the profession picker instead of a route (a shorter run: the last block of Session below).
--
-- WHAT IT DOES, per character and twice (a first login, then the same again after a simulated /reload):
--   load      every file of ProjectIncome.toc, in order
--   login     ADDON_LOADED, VARIABLES_LOADED, SPELLS_CHANGED, PLAYER_LOGIN, PLAYER_ENTERING_WORLD,
--             SKILL_LINES_CHANGED, BAG_UPDATE x5 + BAG_UPDATE_DELAYED, then 3 s of frames (the rank scan is at 2 s)
--   plan      the first route for the character's profession: frames until the background planner is done
--   window    /pi, then each tab; the tabs again; every other /pi and /pilib command
--   events    one skill point; 50 bag changes in one frame, then 50 more over 50 frames; a new price snapshot
--   self test SW.SelfTest.Run() and /pilib test
--   the rest  the profession window (the guide opens beside it), one craft, a trainer, a fight, a quest,
--             a disenchant, the guild, a merchant, an auction scan, the bank, the mouse over everything
--             visible, the minimap button, thirty idle seconds
--   /reload   PLAYER_LOGOUT, the saved variables through their text form, a new client
--   clicks    at the very end of the last session: a left and a right click on every button of every tab
--             and of the settings window, every entry of every menu that opens, every popup answered;
--             then the same on the guide beside the open profession window (materials in the bags, so
--             the Craft buttons have work), on the shopping list with the auction house open, and on
--             the guide at a trainer
--
-- IT FAILS (exit code 1, every traceback printed) on:
--   * any Lua error, wherever it happened: loading a file, an event handler, a timer, a script, a slash
--     command. The addon wraps nearly all of its handlers in pcall and says nothing unless debug is on; the
--     stub's pcall keeps those too, and they count exactly like the others.
--   * a call to a widget method the stub does not know (frame:SetWidht(...)): in the game a method that
--     does not exist is a Lua error. If the client really has it, teach the stub (tests/wowstub_widgets.lua)
--     or list it in KNOWN_METHODS below.
--   * an expectation below that does not hold (no route, an empty window, a self test that reports a failure).
-- A global the addon read while it was nil is listed at the end and is not a failure: that is how an
-- addon asks whether another addon or a Blizzard window is there. But a name there that is not on the
-- expected list is the first thing to look at after a change: 1.5.3 has one that is a real bug (`tool`,
-- read in Core/Plan.lua two lines before the `local tool` that was meant).
--
-- THE TABLE. One row per phase: what the phase cost from its trigger until the addon had nothing left to do
-- (no route being planned, no timer of its own still due).
--   ms        CPU time of this process (os.clock). The stub's own bookkeeping is in it, and it moves by
--             10-30% from run to run: compare runs of this script with each other, never with the game.
--   kVM       thousands of Lua VM instructions run (lua5.1 only). The same script gives the same number on
--             every run and every machine (to within a few kVM: the count is kept in steps of 1000), so
--             THIS is the figure to hold a "now faster" claim against. The stub's share is in it too, but
--             it is the same stub for both copies of the addon.
--   peak      the largest single burst of the phase, in kVM: one rendered frame (timers + OnUpdate), one
--             event, one slash command or one click. A burst is what a player feels as a hitch. At the
--             stub's 150 kVM = 1 ms (about what lua5.1 does in the solver here), the planner's 6 ms a
--             frame is 900 and a whole 60 fps frame is 2500.
--   frames    CreateFrame calls made by the addon (the stub's own frames - template children, the fake
--             Blizzard windows - are not counted)
--   regions   textures + font strings the addon created
--   SetText   SetText + SetFormattedText calls, on anything
--   Solve / Once   calls to SW.Solver.Solve and SW.Solver.SolveOnce
--   plan      rendered frames that began with a route still being planned (Plan.Solving())
--   timers    C_Timer timers and tickers the addon started
--
-- SLICES. Plan.lua gives the planner 6 ms of each frame, measured with debugprofilestop. Real CPU time
-- there makes the number of frames a route takes - and so which redraw sees the finished route - depend on
-- how busy this machine is, and the counts then move from run to run. By default the stub's
-- debugprofilestop is therefore the VM instruction count at 150,000 a millisecond (tests/wowstub.lua, WORK):
-- reproducible, and a long stretch of solving still costs what it costs. --real-slices puts CPU time
-- back. Under luajit instructions cannot be counted: there every debugprofilestop call is 0.25 ms after
-- the one before, kVM and peak print as "-", and the plan column means little.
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
        elseif a == "--events" then args.events = true
        elseif a == "--no-clicks" then args.noClicks = true
        elseif a == "--against" then i = i + 1; args.against = arg[i]
        elseif a == "--coverage" then args.coverage = true
        elseif a == "--only" then i = i + 1; args.only = arg[i]
        elseif a == "--runs" then i = i + 1; args.runs = math.max(1, tonumber(arg[i]) or 1)
        else
            io.stderr:write("usage: lua5.1 tests/smoke.lua [--only tailor|blacksmith|newcomer] [--no-reload] [--runs N] "
                .. "[--real-slices] [--events] [--no-clicks] [--against FOLDER] [--coverage] [-v] [--chat]\n")
            os.exit((a == "-h" or a == "--help") and 0 or 2)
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
    -- rank is 150 or less (the stub's "auto" set) except the newest of them, which is still to be bought
    -- (unbought: the trainer phase buys it). Mining too, as most blacksmiths have. A hammer, bars and
    -- stones in the bags, more bars in the bank.
    { key = "blacksmith", title = "a Blacksmith at 150 of 225 (trainer recipes to 150 known bar one, Mining 165, 41g)",
      prof = 164, loot = 3575, unbought = true,
      cfg = { name = "Anvil", class = "WARRIOR", level = 34, money = 412300,
              professions = { [164] = { rank = 150, max = 225 }, [186] = { rank = 165, max = 225 } },
              bags = { [5956] = 1, [2901] = 1, [3575] = 14, [2841] = 9, [3478] = 6, [2838] = 12, [3859] = 4,
                       [3466] = 5 },
              bank = { [2840] = 20, [2842] = 6 } } },
}

-- A character with no crafting profession sees another window (the profession picker, UI/Dashboard.lua)
-- and has no route: a shorter run, the same checks.
CHARACTERS[#CHARACTERS + 1] = { key = "newcomer", title = "a newcomer with Mining and Herbalism only (no crafting profession)",
    cfg = { name = "Pebble", class = "PRIEST", level = 6, money = 3400, bags = { [2770] = 7, [765] = 4 },
            professions = { [186] = { rank = 12, max = 75 }, [182] = { rank = 9, max = 75 } } } }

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
    LibQuestieDB = "addon (Questie)", NpcDB = "addon (Questie)", ZoneDB = "addon (Questie)",
}

-- Widget methods the client has and the stub does not ("Type:Method" = why it is fine). Empty today.
local KNOWN_METHODS = {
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
        timers = C.stats.timersMade, plan = C.planFrames or 0, work = Stub.work() or 0,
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
            C:runUntil(function() return not Plan.Solving() end, 30000)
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

--- Everything readable on screen as the phase ends: the visible text of every top-level frame (the
--- addon's windows, and the fake profession window with the addon's marks on its rows), tooltips aside.
local function screen(C)
    local out = {}
    local ui = rawget(C.G, "UIParent")
    for _, f in ipairs(C.frames) do
        local s = f.__s
        if (s.parent == ui or s.parent == nil) and f ~= ui and s.type ~= "GameTooltip" and f:IsVisible() then
            C:texts(f, out)
        end
    end
    return out
end

--- Run one phase and record what it cost. fn may return a short note for the table.
function Session:phase(name, fn, settle)
    local C = self.C
    C.phase = name
    C.peakWork = 0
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
    row.peak = C.peakWork
    row.screen = screen(C)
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

function Session:runBare(isLast)
    local S, C = self, self.C
    local G = C.G
    local SW
    S:phase("load the addon", function()
        C:loadAddon()
        SW = rawget(G, "ProjectIncome")
        S:expect(type(SW) == "table", "the addon did not create its ProjectIncome table")
        if S.number > 1 then
            S:expect(C.savedIntact ~= false, "the saved variables changed on their way through the file, at "
                .. tostring(C.savedDiff))
        end
        return ("%d files"):format(#C.toc.files)
    end, false)
    if type(SW) ~= "table" or not (SW.Plan and SW.Prof and SW.Solver) then
        S:expect(false, "Core did not load: nothing else can run")
        return
    end
    if not C.solver then wrapSolver(C) end
    C.beforeFrame = function() if SW.Plan.Solving() then C.planFrames = C.planFrames + 1 end end
    local function window() return rawget(G, "ProjectIncomeFrame") end
    S:phase("login", function()
        C:login(S.number > 1)
        C:advance(3)
        S:expect(SW.Prof.NoCrafting() == true, "the addon thinks this character has a crafting profession")
        return "no crafting profession"
    end)
    S:phase("/pi (window opens)", function()
        C:slash("/pi")
        S:settle()
        local win = window()
        S:expect(win ~= nil and win:IsShown(), "/pi did not show the window")
        local t = win and C:texts(win) or {}
        S:expect(#t >= 5, ("the window shows only %d texts"):format(#t))
        return ("%d texts visible, %d tooltips"):format(#t, win and C:hoverAll(win) or 0)
    end, false)
    S:phase("every / command", function()
        local list = { "/pi route", "/pi guide", "/pi shop", "/pi trainers", "/pi income", "/pi config", "/pi help",
                       "/pi stock", "/pi prices", "/pi check", "/pi de", "/pi cheap", "/pi fast", "/pi target 150",
                       "/pi target off", "/pi from 50", "/pi from off", "/pi luck bad", "/pi luck avg", "/pi lock",
                       "/pi unlock", "/pi split", "/pi split", "/pi nonsense", "/pilib", "/pilib test", "/income", "/income" }
        for _, cmd in ipairs(list) do
            C:slash(cmd)
            S:settle(0.4)
        end
        local welcome = rawget(G, "LibForeverWelcome")
        if welcome then welcome:Hide() end
        return ("%d commands"):format(#list)
    end)
    S:phase("bags, a skill point, the rest", function()
        for _ = 1, 50 do C:give(2770, 1) C:fire("BAG_UPDATE", 0) end
        C:fire("BAG_UPDATE_DELAYED")
        C:skillUp(186, 1)
        C:openMerchant({ { id = 2901, price = 81 }, { id = 2880, price = 100 } })
        S:settle()
        C:closeMerchant()
        C:openBank()
        C:closeBank()
        C:call("PRICES_CHANGED", SW.Fire, "PRICES_CHANGED")
        C:advance(4.5)
        local _, ok, msg = C:call("SW.SelfTest.Run", SW.SelfTest.Run)
        S:expect(ok == true, "SW.SelfTest.Run(): " .. tostring(msg))
        return tostring(msg)
    end)
    if isLast and not args.noClicks then
        S:phase("every button", function()
            local clicks, entries = 0, 0
            if not SW.WindowShown() then C:slash("/pi") S:settle(0.3) end
            local win = window()
            local seen = #C.menus
            if win and win:IsShown() then
                clicks = (C:clickAll(win, function()
                    entries = entries + C:menuAll(seen)
                    seen = #C.menus
                    while #C.popups > 0 do C:popup(C.popups[#C.popups].which, false) end
                    S:settle(0.3)
                    if not win:IsShown() then C:slash("/pi") S:settle(0.3) end
                end))
            end
            return ("%d clicks, %d menu entries"):format(clicks, entries)
        end)
    end
    if not isLast then
        S:phase("/reload (logout half)", function()
            S.next = C:reload()
            return ("saved variables: %d + %d bytes"):format(S.next.savedBytes.account, S.next.savedBytes.char)
        end, false)
    end
end

function Session:run(isLast)
    if not self.def.prof then return self:runBare(isLast) end
    local S, C, def = self, self.C, self.def
    local G = C.G
    local SW, LIB
    local prof = def.prof

    -- load ------------------------------------------------------------------------------------------
    S:phase("load the addon", function()
        C:loadAddon()
        SW = rawget(G, "ProjectIncome")
        S:expect(type(SW) == "table", "the addon did not create its ProjectIncome table")
        if S.number > 1 then
            -- after /reload: the saved variables went through their text form and came back whole
            S:expect(C.savedIntact ~= false, "the saved variables changed on their way through the file, at "
                .. tostring(C.savedDiff))
            for _, name in ipairs(C.toc.saved) do
                S:expect(type(rawget(G, name)) == "table", name .. " is not there after /reload")
            end
            for _, name in ipairs(C.toc.savedPerChar) do
                S:expect(type(rawget(G, name)) == "table", name .. " is not there after /reload")
            end
        end
        return ("%d files"):format(#C.toc.files)
    end, false)
    if type(SW) ~= "table" or not (SW.Plan and SW.Prof and SW.Solver) then
        S:expect(false, "Core did not load: nothing else can run")
        return
    end
    LIB = SW.LIB
    if not C.solver then wrapSolver(C) end        -- the file hook did not see Core/Solver.lua by that name
    -- the plan column: every rendered frame that starts with a route still being worked out
    C.beforeFrame = function() if SW.Plan.Solving() then C.planFrames = C.planFrames + 1 end end
    if def.unbought and S.number == 1 then
        -- the newest trainer recipe the character could have bought: not bought yet
        local p = C.char.profs[prof]
        local spell, at
        for _, r in ipairs(C.recipes[prof] or {}) do
            local rank = (r[4] and r[4] > 0 and r[4]) or C.trainerRanks[r[1]]
            if r[8] == "t" and p.known[r[1]] and rank and rank <= p.rank
                and (not at or rank > at or (rank == at and r[1] < spell)) then
                spell, at = r[1], rank
            end
        end
        if spell then p.known[spell] = nil end
        S.unbought = spell
    end

    -- login -----------------------------------------------------------------------------------------
    S:phase("login", function()
        C:login(S.number > 1)
        C:advance(3)
        local mine = SW.Prof.Mine()
        S:expect(SW.CharProf(prof).has == true, "the character's profession was not found by the rank scan")
        S:expect(SW.Prof.Rank(prof) == C.char.profs[prof].rank, "the scanned rank is not the character's")
        S:expect(SW.Prices.Status() == "addon", "the market snapshot was not read (status " .. tostring(SW.Prices.Status()) .. ")")
        S:expect(SW.DB() == rawget(G, "ProjectIncomeDB"), "SW.DB() is not the ProjectIncomeDB saved variable")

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
        C:call("Plan.Route", SW.Plan.Route, prof)       -- what the guide asks the moment it is shown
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

    -- fifty bag changes, twice -----------------------------------------------------------------------------
    -- In one frame: what opening a full mailbox or a trade does. The client sends BAG_UPDATE for every
    -- slot that changed and BAG_UPDATE_DELAYED once, after the last of them.
    S:phase("50 x BAG_UPDATE in one frame", function()
        local item = def.loot
        for _ = 1, 50 do
            C:give(item, 1)
            C:fire("BAG_UPDATE", 0)
        end
        C:fire("BAG_UPDATE_DELAYED")
        C:advance(4.5)                -- the addon folds bag changes into one re-read 3 s after the first
        S:settle()
        S:expect(SW.Plan.Count(item) == C.char.bags[item], "the addon's count of the looted item is wrong")
        return ("+50 %s"):format(C.itemName(item))
    end, false)
    -- One a frame for fifty frames: looting a pile, or fifty crafts' worth of bag traffic.
    S:phase("50 x BAG_UPDATE in 50 frames", function()
        local item = def.loot
        for _ = 1, 50 do
            C:give(item, 1)
            C:fire("BAG_UPDATE", 0)
            C:fire("BAG_UPDATE_DELAYED")
            C:frame()
        end
        C:advance(4.5)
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
        C:call("PRICES_CHANGED", SW.Fire, "PRICES_CHANGED")
        S:settle()
        local after, route = routeLine()
        S:expect(route ~= nil, "no route after the price change")
        return ("%s (was %s)"):format(tostring(after), tostring(before))
    end, false)

    -- the self tests ------------------------------------------------------------------------------------
    S:phase("SW.SelfTest.Run()", function()
        local _, ok, msg = C:call("SW.SelfTest.Run", SW.SelfTest.Run)
        S:expect(ok == true, "SW.SelfTest.Run(): " .. tostring(msg))
        return tostring(msg)
    end)
    S:phase("/pilib test", function()
        local ran, passed, failed = C:call("LIB.RunSelfTests", LIB.RunSelfTests)
        S:expect(ran and (failed or 0) == 0, ("/pilib test: %s failed"):format(tostring(failed)))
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
        C:advance(4.5)                -- the bags are read again 3 s after they change
        C:slash("/pi guide")          -- the page with the Craft button
        S:settle()
        -- The guide's own Craft button: it must ask the client for this recipe (one-click crafting). The
        -- stub's C_TradeSkillUI.CraftRecipe only writes the request down; C:craft below does the crafting.
        local now = SW.Plan.Current(prof) or {}
        local tool = now.tool
        local pressed = "no Craft button on the guide (" .. ((tool and ((tool.recipe and "the card says buy a recipe first: "
            or "the card wants a tool or station first: ") .. tostring(C.spellName(tool.spell) or C.itemName(tool.item or 0))))
            or (not now.known and "the card says the recipe is not known")
            or ((now.craftable or 0) <= 0 and "the card counts nothing craftable") or "reason not found") .. ")"
        local win = window()
        for _, f in ipairs(win and C:visibleFrames(win) or {}) do
            local label = f.__s.type == "Button" and f.__s.scripts.OnClick and f:GetText()
            if label and (label:find("^Craft %d") or label:find("^Enchant")) then
                local before = #(C.state.crafted or {})
                C:click(f)
                local asked = (C.state.crafted or {})[before + 1]
                S:expect(asked ~= nil, ("pressing [%s] asked the client for nothing"):format(label))
                pressed = ("[%s] asked for %s x%s"):format(label, asked and (C.spellName(asked.spell) or asked.spell) or "?",
                    asked and tostring(asked.n) or "?")
                break
            end
        end
        S:settle(0.3)
        local made = C:craft(step.spell, 2, 1)
        C:advance(4.5)
        S:settle()
        C:slash("/pi route")
        S:settle()
        return ("%s; %s x%d made, one skill point"):format(pressed, C.spellName(step.spell) or step.spell, made)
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
            if kind == "available" then C:call("BuyTrainerService", G.BuyTrainerService, i) bought = i break end
        end
        S:settle()
        C:closeTrainer()
        S:settle()
        return ("%d services, %s"):format(#services, bought and "one bought" or "none to buy")
    end, false)
    -- What is left of the events the addon listens for: a fight, a quest handed in, a disenchant and its
    -- loot line, item data arriving, the guild, the two "replace this enchant?" prompts.
    S:phase("a fight, a quest, loot, guild", function()
        C.state.combat = true
        C:fire("PLAYER_REGEN_DISABLED")
        C:advance(1)
        C.state.combat = false
        C:fire("PLAYER_REGEN_ENABLED")
        C:fire("QUEST_TURNED_IN", 1578, 420, 0)
        local guid = "Cast-3-0-0-0-13262-0000000001"
        C:fire("UNIT_SPELLCAST_SENT", "player", C.itemName(def.loot), guid, 13262)
        C:fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, 13262)
        C:fire("CHAT_MSG_LOOT", ("You receive loot: %sx2."):format(C.itemLink(10940)))
        C:fire("GET_ITEM_INFO_RECEIVED", def.loot, true)
        C:fire("GET_ITEM_INFO_RECEIVED")
        C:fire("GUILD_ROSTER_UPDATE", false)
        C:fire("PLAYER_GUILD_UPDATE", "player")
        C:fire("ADDON_RESTRICTION_STATE_CHANGED", 0, 0)
        C:fire("REPLACE_ENCHANT", "Minor Health", "Minor Stamina")
        C:fire("REPLACE_TRADESKILL_ENCHANT", "Minor Health", "Minor Stamina")
        C:advance(3)
    end)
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
        if can and SW.Prices.StartScan then C:call("Prices.StartScan", SW.Prices.StartScan) end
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
        C:call("compartment enter", G.ProjectIncome_OnAddonCompartmentEnter, nil, G.Minimap)
        C:call("compartment leave", G.ProjectIncome_OnAddonCompartmentLeave)
        C:call("compartment click", G.ProjectIncome_OnAddonCompartmentClick, nil, "LeftButton")
        S:settle(0.4)
        C:call("compartment click", G.ProjectIncome_OnAddonCompartmentClick, nil, "LeftButton")
        S:settle(0.4)
        C:call("compartment click", G.ProjectIncome_OnAddonCompartmentClick, nil, "RightButton")
        S:settle(0.4)
        local welcome = rawget(G, "LibForeverWelcome")
        if welcome then welcome:Hide() end
        return ("%d minimap button%s"):format(n, n == 1 and "" or "s")
    end, false)
    S:phase("30 idle seconds, window open", function()
        if not SW.WindowShown() then C:slash("/pi") end
        C:advance(30)
        return "1800 frames' worth"
    end)

    -- Last of all, in the last session only (it changes settings, and the rows above are the baseline):
    -- the mouse on every button of every tab, every entry of every menu that opens, every popup answered.
    if isLast and not args.noClicks then
        S:phase("every button on every tab", function()
            local clicks, entries, popups = 0, 0, 0
            local function tidy()
                entries = entries + C:menuAll(S.menusSeen or 0)
                S.menusSeen = #C.menus
                while #C.popups > 0 do
                    popups = popups + 1
                    C:popup(C.popups[#C.popups].which, popups % 2 == 0)     -- cancel, accept, cancel ...
                end
                S:settle(0.3)
            end
            S.menusSeen = #C.menus
            for _, tab in ipairs(TABS) do
                C:slash(tab[2])
                S:settle(0.3)
                local win = window()
                if win and not win:IsShown() then C:slash(tab[2]) S:settle(0.3) end
                if win and win:IsShown() then
                    clicks = clicks + (C:clickAll(win, function()
                        tidy()
                        if not win:IsShown() then C:slash(tab[2]) S:settle(0.3) end
                    end))
                end
            end
            local welcome = rawget(G, "LibForeverWelcome")
            C:slash("/pi config")
            S:settle(0.3)
            if welcome and welcome:IsShown() then
                clicks = clicks + (C:clickAll(welcome, function()
                    tidy()
                    if not welcome:IsShown() then C:slash("/pi config") S:settle(0.3) end
                end))
                welcome:Hide()
            end
            -- The guide beside the open profession window, with the materials for its step in the bags:
            -- now the Craft buttons have something to do. Then the shopping list at the auction house.
            local win = window()
            if win then
                local function again(cmd)
                    return function()
                        tidy()
                        if not win:IsShown() then C:slash(cmd) S:settle(0.3) end
                    end
                end
                C:openProfession(prof)
                S:settle(0.3)
                local cur = SW.Plan.Current(prof)
                local e = cur and cur.step and C.recipeBySpell[cur.step.spell]
                if e and not C:knows(cur.step.spell) then C:learn(cur.step.spell) end
                for i = 1, e and #(e.r[10] or {}) or 0, 2 do C:give(e.r[10][i], e.r[10][i + 1] * 3) end
                C:fire("BAG_UPDATE", 0)
                C:fire("BAG_UPDATE_DELAYED")
                C:advance(4.5)                  -- the bags are read again 3 s after they change
                C:slash("/pi guide")
                S:settle()
                if win:IsShown() then clicks = clicks + (C:clickAll(win, again("/pi guide"))) end
                C:closeProfession()
                C:openAuctionHouse()
                C:slash("/pi shop")
                S:settle()
                if win:IsShown() then clicks = clicks + (C:clickAll(win, again("/pi shop"))) end
                C:closeAuctionHouse()
                C:openTrainer(prof)
                C:slash("/pi guide")
                S:settle()
                if win:IsShown() then clicks = clicks + (C:clickAll(win, again("/pi guide"))) end
                C:closeTrainer()
                S:settle(0.3)
            end
            return ("%d clicks, %d menu entries, %d popups"):format(clicks, entries, popups)
        end)
    end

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
local function runCharacter(def, root)
    local cfg = {}
    for k, v in pairs(def.cfg) do cfg[k] = v end
    cfg.echo = args.chat
    cfg.sliceClock = args.realSlices and "real" or nil      -- nil: the stub's work clock (see SLICES)
    cfg.root = root                                         -- nil: PI_ROOT, or the working tree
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
local printEvents

local function printTable(S, best)
    local C = S.C
    io.write(("\n  session %d - %s\n"):format(S.number, S.number == 1 and "first login, no saved variables"
        or "after /reload, saved variables kept"))
    local counted = Stub.work() ~= nil
    local function kvm(n) return counted and ("%d"):format(n / 1000 + 0.5) or "-" end
    io.write(("  %-30s %8s %8s %7s %6s %7s %7s %5s %5s %5s %6s  %s\n"):format("phase", "ms", "kVM", "peak", "frames",
        "regions", "SetText", "Solve", "Once", "plan", "timers", "what happened"))
    io.write("  " .. ("-"):rep(140) .. "\n")
    local tot = { ms = 0, work = 0, frames = 0, regions = 0, setText = 0, solve = 0, once = 0, plan = 0, timers = 0 }
    local peak = 0
    for i, r in ipairs(S.rows) do
        local ms = best and best[i] or r.ms
        io.write(("  %-30s %8.1f %8s %7s %6d %7d %7d %5d %5d %5d %6d  %s%s\n"):format(r.name, ms, kvm(r.work),
            kvm(r.peak), r.frames, r.regions, r.setText, r.solve, r.once, r.plan, r.timers, r.note or "",
            (r.errors + r.swallowed > 0) and ("  ** %d ERROR(S) **"):format(r.errors + r.swallowed) or ""))
        tot.ms = tot.ms + ms
        for k in pairs(tot) do if k ~= "ms" then tot[k] = tot[k] + r[k] end end
        if r.peak > peak then peak = r.peak end
    end
    io.write("  " .. ("-"):rep(140) .. "\n")
    io.write(("  %-30s %8.1f %8s %7s %6d %7d %7d %5d %5d %5d %6d\n"):format("total", tot.ms, kvm(tot.work), kvm(peak),
        tot.frames, tot.regions, tot.setText, tot.solve, tot.once, tot.plan, tot.timers))
    S.totals = tot
    local byType = {}
    for t, n in pairs(C.byType) do byType[#byType + 1] = ("%s %d"):format(t, n) end
    table.sort(byType)
    io.write(("  frames alive at the end: %d (%s); frames rendered %d; events fired %d; chat lines %d\n"):format(
        #C.frames, table.concat(byType, ", "), C.stats.frames, C.stats.eventsFired, #C.chat))
end

-- The texts on one screen and not on the other (each as often as it is extra), in screen order.
local function screenDifference(old, new)
    local function extra(a, b)
        local have = {}
        for _, t in ipairs(b) do have[t] = (have[t] or 0) + 1 end
        local out = {}
        for _, t in ipairs(a) do
            if (have[t] or 0) > 0 then have[t] = have[t] - 1 else out[#out + 1] = t end
        end
        return out
    end
    return extra(old, new), extra(new, old)
end

-- Phase by phase, what differs between a baseline copy of the addon and the one under test. Counts are
-- exact, so any difference is shown; kVM and peak only when they moved by more than 2% (and 25 kVM).
-- The texts on screen at the end of each phase are compared too (not icons, not positions).
local function printDifference(sessions, base, baseRoot)
    local COLS = { { "work", "kVM", 1000 }, { "peak", "peak", 1000 }, { "frames", "frames" }, { "regions", "regions" },
                   { "setText", "SetText" }, { "solve", "Solve" }, { "once", "Once" }, { "plan", "plan" },
                   { "timers", "timers" } }
    io.write(("\n  DIFFERENCE: %s  ->  this copy.   \"=\" is no change; kVM and peak count as changed beyond 2%%.\n")
        :format(baseRoot))
    for si, S in ipairs(sessions) do
        local B = base[si]
        local byName = {}
        for _, r in ipairs(B and B.rows or {}) do byName[r.name] = r end
        io.write(("  session %d\n  %-30s"):format(si, "phase"))
        for _, c in ipairs(COLS) do io.write((" %15s"):format(c[2])) end
        io.write("\n  " .. ("-"):rep(30 + 16 * #COLS) .. "\n")
        local same, shown, screens = 0, 0, 0
        local function line(name, r, b)
            local cells, any = {}, false
            for i, c in ipairs(COLS) do
                local old, new = b[c[1]], r[c[1]]
                local changed = old ~= new
                if c[3] then
                    changed = math.abs(new - old) > math.max(25000, 0.02 * math.max(old, new))
                    old, new = math.floor(old / c[3] + 0.5), math.floor(new / c[3] + 0.5)
                end
                if changed then
                    any = true
                    cells[i] = (" %15s"):format(("%d > %d"):format(old, new))
                else
                    cells[i] = (" %15s"):format("=")
                end
            end
            return any, ("  %-30s%s\n"):format(name, table.concat(cells))
        end
        local totR, totB = {}, {}
        for _, r in ipairs(S.rows) do
            local b = byName[r.name]
            if not b then
                io.write(("  %-30s (not in the baseline run)\n"):format(r.name))
            else
                byName[r.name] = nil
                for _, c in ipairs(COLS) do
                    if c[1] == "peak" then
                        totR.peak, totB.peak = math.max(totR.peak or 0, r.peak), math.max(totB.peak or 0, b.peak)
                    else
                        totR[c[1]], totB[c[1]] = (totR[c[1]] or 0) + r[c[1]], (totB[c[1]] or 0) + b[c[1]]
                    end
                end
                local any, text = line(r.name, r, b)
                local gone, come = screenDifference(b.screen or {}, r.screen or {})
                local notes = (r.note or "") ~= (b.note or "")
                if any or notes or #gone + #come > 0 then
                    shown = shown + 1
                    io.write(any and text or ("  %-30s same counts\n"):format(r.name))
                    if notes then
                        io.write(("  %-30s      was: %s\n  %-30s      now: %s\n"):format("", b.note or "", "", r.note or ""))
                    end
                    if #gone + #come > 0 then
                        screens = screens + 1
                        io.write(("  %-30s      the screen differs at the end of the phase: %d text%s only before, %d only now\n")
                            :format("", #gone, #gone == 1 and "" or "s", #come))
                        for i = 1, math.min(4, #gone) do io.write(("  %-30s        - %s\n"):format("", gone[i]:sub(1, 110))) end
                        for i = 1, math.min(4, #come) do io.write(("  %-30s        + %s\n"):format("", come[i]:sub(1, 110))) end
                    end
                else
                    same = same + 1
                end
            end
        end
        for name in pairs(byName) do io.write(("  %-30s (only in the baseline run)\n"):format(name)) end
        io.write("  " .. ("-"):rep(30 + 16 * #COLS) .. "\n")
        local _, text = line("total", totR, totB)
        io.write(text)
        io.write(("  %d phases differ, %d are the same in every count and every text; the screen differs after %d\n")
            :format(shown, same, screens))
    end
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
    local list, bad = {}, 0
    for name, n in pairs(unknown) do
        if KNOWN_METHODS[name] then
            list[#list + 1] = ("%s x%d"):format(name, n)
        else
            bad = bad + 1
            local where
            for _, S in ipairs(sessions) do where = where or S.C.unknownWhere[name] end
            io.write(("\n  UNKNOWN WIDGET METHOD  %s, called %d time%s, first at %s\n"):format(name, n,
                n == 1 and "" or "s", tostring(where)))
            io.write("    The stub has no such method on that widget type. A typo is a Lua error in the game; if the\n"
                .. "    client has it, add it to tests/wowstub_widgets.lua or to KNOWN_METHODS in tests/smoke.lua.\n")
        end
    end
    table.sort(list)
    if #list > 0 then
        io.write(("  widget methods the stub does not model (listed in KNOWN_METHODS): %s\n"):format(table.concat(list, ", ")))
    end
    return bad
end

-- The game events the addon registered for, and how often this run fired each. One it listens for that
-- was never fired is a handler this test did not reach.
function printEvents(sessions)
    local registered, fired = {}, {}
    for _, S in ipairs(sessions) do
        for ev, list in pairs(S.C.events) do
            if #list > 0 then registered[ev] = true end
        end
        for _, f in ipairs(S.C.frames) do                 -- and those it has since unregistered
            for ev in pairs(f.__s.everRegistered or {}) do registered[ev] = true end
        end
        for ev, n in pairs(S.C.fired) do fired[ev] = (fired[ev] or 0) + n end
    end
    local hit, missed = {}, {}
    for ev in pairs(registered) do
        if fired[ev] then hit[#hit + 1] = ("%s x%d"):format(ev, fired[ev]) else missed[#missed + 1] = ev end
    end
    table.sort(hit)
    table.sort(missed)
    io.write(("\ngame events the addon listens for: %d, fired by this run: %d\n"):format(#hit + #missed, #hit))
    if #missed > 0 then io.write("  never fired: " .. table.concat(missed, ", ") .. "\n") end
    if args.events then io.write("  fired: " .. table.concat(hit, ", ") .. "\n") end
end

-- ---------------------------------------------------------------------------
-- Main
-- ---------------------------------------------------------------------------
-- Which functions of the addon never ran. The list of all of them is luac's (one "function <file:from,to>"
-- per function); what ran is the stub's call hook. Generated data files and the bundled libraries are
-- summed up in one line each: the list is for the addon's own code.
local function printCoverage(root, files)
    local called = Stub.called or {}
    io.write("\nFUNCTIONS OF THE ADDON THAT NEVER RAN in this test (file: ran of all; then each one that did not)\n")
    local totalRan, totalAll = 0, 0
    for _, rel in ipairs(files) do
        local path = root .. "/" .. rel
        local pipe = io.popen(("luac5.1 -l -p %q 2>/dev/null"):format(path))
        local listing = pipe and pipe:read("*a") or ""
        if pipe then pipe:close() end
        local lines = {}
        for line in io.lines(path) do lines[#lines + 1] = line end
        local ran, all, missed = 0, 0, {}
        local seen = called["@" .. path] or {}
        for from, to in listing:gmatch("\nfunction <[^\n]-:(%d+),(%d+)>") do
            from, to = tonumber(from), tonumber(to)
            all = all + 1
            if seen[from] then ran = ran + 1 else
                missed[#missed + 1] = ("      %5d-%-5d %s"):format(from, to, ((lines[from] or ""):gsub("^%s+", ""):gsub("%s+$", "")):sub(1, 100))
            end
        end
        totalRan, totalAll = totalRan + ran, totalAll + all
        local quiet = rel:find("^Libs/LibStub") or rel:find("^Libs/CallbackHandler") or rel:find("^Libs/LibDataBroker")
            or rel:find("^Libs/LibDBIcon") or rel:find("^Data/")
        io.write(("  %-46s %4d of %4d%s\n"):format(rel, ran, all, (quiet and all > ran) and "   (not listed: a library or data)" or ""))
        if not quiet then for _, m in ipairs(missed) do io.write(m .. "\n") end end
    end
    io.write(("  %-46s %4d of %4d functions ran (%.0f%%)\n"):format("ALL FILES", totalRan, totalAll,
        totalAll > 0 and 100 * totalRan / totalAll or 0))
end

local started = clock()
local startedWork = Stub.work()
if args.coverage and not Stub.coverage() then
    io.stderr:write("--coverage needs lua5.1 (luajit's compiled code does not reach the call hook)\n")
    os.exit(2)
end
local tocFiles
local everySession = {}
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
        tocFiles = tocFiles or sessions[1].C.toc.files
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
                        for _, k in ipairs({ "frames", "regions", "setText", "solve", "once", "plan", "timers" }) do
                            if r[k] ~= f[k] then
                                unstable[("session %d, %s: %s was %d, then %d"):format(si, r.name, k, f[k], r[k])] = true
                            end
                        end
                        -- the instruction count is kept in steps of 1000 per coroutine: a few kVM either way
                        for _, k in ipairs({ "work", "peak" }) do
                            if math.abs(r[k] - f[k]) > math.max(25000, 0.001 * f[k]) then
                                unstable[("session %d, %s: %s was %d kVM, then %d"):format(si, r.name,
                                    k == "work" and "kVM" or "peak", f[k] / 1000, r[k] / 1000)] = true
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
        local lines = {}
        for line in pairs(unstable) do lines[#lines + 1] = line end
        table.sort(lines)
        for _, line in ipairs(lines) do io.write("  NOT REPRODUCIBLE: " .. line .. "\n") end
        if args.runs > 1 and #lines == 0 then
            io.write(("\n  %d runs: every count was the same in each (times are the fastest seen)\n"):format(args.runs))
        end
        for _, S in ipairs(sessions) do everySession[#everySession + 1] = S end
        totalBad = totalBad + printLoose(sessions)
        for _, S in ipairs(sessions) do totalBad = totalBad + printProblems(S) end
        if args.against then
            local base = runCharacter(def, args.against)
            printDifference(sessions, base, args.against)
            local bad = 0
            for _, S in ipairs(base) do bad = bad + #S.C.errors + #S.C.swallowed + #S.failed end
            if bad > 0 then
                io.write(("\n  THE BASELINE COPY ITSELF HAS %d PROBLEM(S):\n"):format(bad))
                for _, S in ipairs(base) do totalBad = totalBad + printProblems(S) end
            end
        end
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
if ran > 0 then printEvents(everySession) end
if args.coverage and tocFiles then printCoverage(root, tocFiles) end
if startedWork then
    local kvm, secs = (Stub.work() - startedWork) / 1000, clock() - started
    io.write(("\nwork clock: %d kVM in %.1f s of CPU = %.0f instructions per ms here (the stub's millisecond is %d)\n")
        :format(kvm, secs, kvm / secs, Stub.VM_PER_MS))
else
    io.write("\nwork clock: none under luajit (kVM and peak are '-'; the planner's slices are 0.25 ms per clock call)\n")
end
io.write(("\n%s  (%.1f s)\n"):format(totalBad == 0 and "SMOKE TEST PASSED: no Lua errors, every expectation held"
    or ("SMOKE TEST FAILED: %d problem%s above"):format(totalBad, totalBad == 1 and "" or "s"), clock() - started))
os.exit(totalBad == 0 and 0 or 1)
