-- Project Income - route solver.
-- Plans the cheapest way from the current skill to the target, from the datamined recipe table: what the
-- materials cost less what a vendor pays for the crafts, with each craft's time worth a little gold too.
-- Where nothing can be priced it plans the fewest crafts instead (the "fast" objective, internal only).
-- Pure Lua (no WoW API) so it can be tested outside the game: everything live comes in through `opts`.
local ADDON, SW = ...

local floor, ceil, max, min, huge = math.floor, math.ceil, math.max, math.min, math.huge

-- recipe field positions in SW.Data.professions[prof][2][i]
local F_SPELL, F_ITEM, F_QTY, F_LEARN, F_YELLOW, F_GREY, F_UPS, F_SRC, F_STATION, F_MATS, F_RITEM, F_CAMP, F_TOOLS =
      1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13

-- Trainers don't publish the skill a recipe needs to learn; this estimate is replaced by the real value as
-- soon as the player opens a trainer (ProjectIncomeDB.learnRanks). Conservative on purpose: planning a recipe
-- slightly late costs little, planning it before it can be learned puts a step in the route that cannot
-- be done at all.
--
-- The gap is measured, and the measurement is worth keeping because the obvious calibration is wrong.
--
-- Of the 2163 recipes we ship, the 1621 that carry a real learn rank are ALL recipe items ("r"). Not one
-- trainer recipe has one - 394 of 394 are blank, which is why the estimate exists at all. So calibrating
-- against "every recipe whose requirement we know" measures drop and vendor recipes and applies the
-- answer to trainer recipes: a different population, and usable() only plans an "r" once the player
-- already knows it, where this estimate is never consulted.
--
-- Against 45 REAL trainer observations (learn ranks this account has read off trainers), yellow sits
-- this far above the true learn rank: nine at +0, two at +5, then a long cluster at +30 and +40, max +55.
--     yellow - 10   too early for 11 of 45, never by more than 10 points; too late by 30 (median)
--     yellow - 5    too early for  9 of 45, never by more than  5 points; too late by 30
--     yellow        too early for  0 of 45;                               too late by 30, up to 55
-- Being late is not free: a trainer recipe is learned while it is still orange and stays orange for
-- another 30-40 points, so estimating `yellow` holds a recipe back for that whole band and the route
-- grinds a nearly-grey one instead. Measured on a real scan, moving to `yellow` turned a 159-craft
-- route into a 254-craft one, including 44 crafts of a recipe four points from grey.
-- Ten points early, self-corrected the moment they open a trainer, beats thirty points late.
-- How far below yellow a trainer teaches a recipe. A flat 10 was a guess that read 20 skill LATE
-- more often than not; the width of the recipe's own orange band is not a guess at all. Scored against
-- the 45 requirements this addon has recorded from real trainers, `yellow - (grey - yellow)` is exact
-- 31 times with a mean error of 5, where the flat 10 was exact 0 times with a mean error of 21. The
-- same rule over the 1629 recipes whose requirement IS in the client data - a population it was never
-- derived from - is exact 788 times, mean error 8. See DECISIONS.md. LEARN_GAP survives for recipes
-- with no usable grey, and the fallback stays the escape hatch for when nothing else is learnable.
-- WHEN A TRAINER TEACHES A RECIPE, before we have met that trainer. The game carries no such number
-- for trainer recipes, so this is ours: yellow minus the recipe's own orange band, capped at 40.
--
-- This was settled three times in one day, and the trail is worth keeping because the two obvious
-- answers are wrong in opposite directions. What we can check is 49 EXACT requirements (45 read off
-- Blacksmithing trainers by this addon, 4 from wowhead's Forever First Aid tables) and 91 UPPER
-- BOUNDS - a recipe that a Forever beta levelling guide has you making at rank N must be learnable
-- at or below N - across all seven crafting professions:
--
--     rule              exact     mean error   EARLY             provably LATE
--     yellow              12/49        25.1     none              64 of 91, by up to 54
--     yellow - 10          0/49        20.4     14, up to 10      38 of 91
--     band, capped 40     31/49         7.3     15, up to 40       2 of 91
--
-- `yellow` is the only rule that is never early, and for half a day it was what we shipped. The 91
-- bounds are what settled it: it holds a recipe back in 64 of 91 steps a real player was making, by
-- up to 54 skill, which makes the plan worse for everyone who has not yet opened a trainer.
--
-- The band rule's early cases have one shape: every recipe it gets early is one whose requirement is
-- EXACTLY yellow. A requirement is either yellow or roughly yellow-30, and nothing in the data
-- separates the two populations - not band width, not profession. So there is no rule here that is
-- both accurate and never early, only a choice of which way to be wrong.
--
-- We choose accuracy, because being early no longer costs what it did: an unlearned recipe is charged
-- UNLEARNED_MARKUP, and GUESSED_MARKUP when the requirement is a guess, so the route will not send
-- anyone walking for a small gain, and the card never states a guess as a fact. 40 is the widest band
-- the exact measurements cover; past that we stop extrapolating. LEARN_GAP is the escape hatch below
-- it, for a rank where nothing else can raise skill at all.
--
-- All of it evaporates on the first trainer visit, which records the real number for every recipe
-- that trainer lists, and the game's own GetTrainerServiceSkillReq always wins.
local LEARN_BAND_MAX = 40
local LEARN_GAP = 10
local LEARN_GAP_FALLBACK = 30    -- the escape hatch: only where the safe estimate leaves no recipe at all,
                                 -- and always flagged to the player as an estimate
local YIELD_EVERY = 20        -- ranks between breaks when solving in the background
local SWITCH_PENALTY = 3         -- switching recipe costs as much as ~3 skill points (fewer, longer steps)
-- ...of the cheapest recipe there, with a craft's time at SWITCH_TIME: the silver CRAFT_TIME was when
-- this was set. It is its own number so that what a craft is worth can change without changing what a
-- switch costs: priced at CRAFT_TIME, three silver a craft tripled the price of every switch too, and
-- Alchemy 1-75 stayed on Elixir of Minor Defense rather than start on Minor Force and switch.
local SWITCH_TIME = 100
-- What a recipe you have not learned has to beat a recipe you have BY, before we send you to a
-- trainer. Charging nothing for the trip let nine crafts of something unlearned beat ten crafts of
-- something in the spellbook - and the player had not even met that trainer. A margin, not a ban: a
-- recipe that genuinely halves the work still wins, and for a character who knows nothing yet every
-- candidate carries the same markup, so it changes no route there.
local UNLEARNED_MARKUP = 0.15    -- a trip to a trainer
local GUESSED_MARKUP = 0.40      -- ...and we are only GUESSING you can learn it yet
-- WITHOUT PRICES THE ROUTE COUNTS CRAFTS. Nothing else (opts.mode "fast", which only the solver sets,
-- for the stretch past the last rank it can price). It weighs no materials and asks nothing about the
-- player's gold: the standing assumption is that whatever a step needs can be bought or farmed.
-- Until 1.5 this was also a switch ("Fastest"); now it is only what the route falls back to.
--
-- What this replaced: a weighting by VENDOR SELL VALUE, which does not mean what it looks like. No
-- vendor sells an Iron Bar, so its sell price says nothing about getting one. It also produced a
-- Truesilver Skeleton Key step - 26 bars at 500 each ranked "lighter" than 372 Iron Bars at 150 -
-- which no player would agree with, next to a Blacksmithing guide that puts iron there.
--
-- Recipes that are interchangeable for the plan (same skill to learn, same yellow, same grey, same
-- skill-ups, same tools and station) still need ONE of them picked, and that choice is made in the
-- grouping below. That is a choice between recipes of the same tier doing the same job, not a
-- judgement about the route.
-- ONE ROUTE. There used to be three switches on it - Cheapest or Fastest, Vendor or AH return, and
-- "prefer vendor materials" - and the user's call was that they were too many: one route, the cheapest,
-- counting what a vendor pays for the crafts (a vendor always pays; an auction may not sell), and stable.
-- What made the switches look needed is folded in here instead:
--   * TIME. A craft is worth CRAFT_TIME copper of not having to do it, so a route that saves many crafts
--     for a few copper each takes them, and one that saves a handful for real gold does not.
--   * A craft that pays for itself costs nothing - never less: the route levels a skill, it does not farm
--     gold, and counting a profit as a gain would rank a low-odds recipe ABOVE a sure one (more crafts,
--     more profit). So among crafts that pay for themselves, the fewest crafts win.
-- "Prefer vendor materials" counted auction materials at 2.5 times their price. On Tailoring, where no
-- vendor sells cloth, that only steered the route off cloth-heavy crafts that sell well, and cost 4.4g.
-- CRAFT_TIME, measured over all eight professions as far as each could be priced (Alliance prices,
-- 2026-11-28), against 1.4's default route (88.96g, 2808 crafts):
--     0     79.76g  2962 crafts        100   80.43g  2566 crafts
--     50    79.14g  2676 crafts        200   85.61g  2515 crafts
-- That table is why it was a silver until 1.6: doubling it seemed to buy 51 crafts for 5 gold. But
-- those numbers came out of a planner that padded and double-counted after its search (1.6 in the
-- CHANGELOG), which is also why 50 looked cheaper than 0. Measured again on the repaired solver:
-- every profession from 1 to 300, the game's own options, before luck, the average over 24 hours of
-- prices (2026-11-28 and 29; `tests/solver_table.lua game hours` prints it):
--     0     670.53g  6556 crafts       300   692.25g  3879 crafts  <- here
--     50    677.04g  4480 crafts       400   697.62g  3755 crafts
--     100   680.15g  4158 crafts       500   701.09g  3702 crafts
--     200   684.18g  4038 crafts       1000  717.49g  3546 crafts
-- (crafts count the bolts and bars made on the way). Gold now only rises and crafts only fall, so the
-- question is what a craft is worth. Up to a silver they come off for next to nothing: 2,398 crafts
-- for 9.6 gold. From there each one costs real silver, and more the further it goes: 3.4 a craft from
-- 100 to 200, 5.1 to 300, 4.3 to 400, 6.5 to 500, nine and more past 600. There is no knee in that to
-- read a value off. One hour's prices do show one - on those of 2026-11-29 a craft costs three silver
-- up to 400 and nine after - but the next hour's show it somewhere else, and the average shows none.
-- So three silver is a judgement, and this is what it buys against a silver: 279 crafts of 4,158 for
-- 12 gold of 680; and counted as the list is bought, with the allowance for average luck (which
-- shrinks as the chancy crafts go), 394 crafts for under 5 gold. That is what BALANCED means here:
-- the cheapest steps, but not at any number of crafts.
-- What a switch costs does not move with it (SWITCH_TIME, above).
local CRAFT_TIME = 300
-- STABLE. Two recipes within a few percent of each other trade places every time the auction house
-- moves, and a route that reads differently each hour is not one a player can follow. So the route
-- remembers what it last showed (opts.previous: rank -> spell; opts.previousMade: item -> true, its
-- make-first steps) and swaps a recipe only when another is STICKY cheaper per skill point there, and
-- a make-first step only when it pays by that much more (or less). With auction prices moved at random
-- by up to 15%, 1.4's route changed recipe on 8% of its skill points and this one, without memory, on
-- 14% (29% of Tailoring's): near-ties flipping, worth nothing. Remembering, it changes on 4.2% at a
-- 10% margin, 3.6% at 15% and 3.0% at 20% (Tailoring 0.9%) - and holding to the last route cost
-- nothing against planning afresh at the new prices, at any of them (within half a percent, both ways).
-- So a swap has to be worth a fifth of what that stretch of skill costs.
local STICKY = 0.20

-- Below this chance a recipe stops being something you make and becomes something you throw materials
-- at. With real prices, a nearly-grey recipe with cheap reagents wins on gold per skill point every
-- time - 34 crafts of a 7.5% Rough Grinding Stone for two points was the cheapest thing on a real
-- player's route - and no guide should recommend that. So under it a recipe costs CHANCE_FLOOR / p times
-- as much a point: a 10% recipe two and a half times, on top of its ten crafts a point (CRAFT_TIME).
-- Until 1.5 it was a wall instead, and a wall has no sense of proportion: Tailoring 297-300 bought
-- Mooncloth Circlets for 1,368g rather than make Runecloth Shoulders a little past their best for ~50g.
-- A judgement, not a measurement. The skill-up recording will say whether a quarter is the right line;
-- until then it is set where "one in four" stops feeling like crafting.
local CHANCE_FLOOR = 0.25
-- A material with no vendor price and no auction price has no price here either: nothing is guessed from
-- its sell price. A recipe that needs one weighs UNPRICED copper a craft - a last resort, chosen only
-- where nothing priced gives skill (see A RECIPE WE CANNOT PRICE in SolveOnce).
local UNPRICED = 1e9

-- Materials already in your bags or bank (opts.haveMats, item -> count) are paid for: the units you have
-- count this fraction of their price. Only the units you have - the rest of what a recipe would use is
-- bought at the market like anything else. Pricing every unit as owned once you held ten of them is what
-- let 27 Murloc Eyes make a 56-eye step look nearly free and take the route over.
local HAVE_DISCOUNT = 0.1

SW.Solver = SW.Solver or {}
local Solver = SW.Solver
-- Read by the UI: a menu that offers what the planner would refuse is the guide arguing with itself.
Solver.CHANCE_FLOOR = CHANCE_FLOOR

local function itemFacts(id)
    return SW.Data.items and SW.Data.items[id]
end

-- Skill-up chance at `rank` (vanilla formula): orange 100%, yellow/green fall linearly to 0 at grey.
function Solver.Chance(yellow, grey, rank)
    if rank < yellow then return 1 end
    if rank >= grey then return 0 end
    return (grey - rank) / (grey - yellow)
end

-- LUCK. A yellow or green recipe gives its point with chance p, so the crafts one point takes are a
-- geometric draw: 1/p on average, variance (1-p)/p^2. Over a step those add up, and the plan used the
-- average alone - so a lucky run left materials over and an unlucky one sent you back to the auction
-- house mid-route. The player picks how to plan for it (Settings, or /pi luck):
--   average  the expected count, as the plan always did (until 1.5.3: see below)
--   bad      enough for bad luck: about 9 runs in 10 need no more (the 90th percentile) - buy once
--   good     planned for good luck: about 1 run in 10 does it this cheaply (the 10th percentile) -
--            buy less and top up if it runs out
-- The percentiles are the normal approximation, 1.28 standard deviations either side of the mean,
-- and never fewer crafts than the fewest the points can take: one a point for an orange recipe, fewer
-- only for one that makes its own intermediates (each of those crafts is a point of its own).
-- Only the COUNTS change, never which recipes the route picks.
-- Those are per STEP. What the player buys is the whole list, and that is what the setting now means
-- (see THE WHOLE LIST, Solver.ListLuck): the z the route's counts use is worked out per route, and is
-- never under these.
Solver.LUCK = { "good", "average", "bad" }
local LUCK_Z = { good = -1.2816, average = 0, bad = 1.2816 }
-- how many runs in ten the whole shopping list lasts to the end, under each setting
local LUCK_Q = { good = 0.1, average = 0.5, bad = 0.9 }

function Solver.Luck()
    local luck = SW.Settings and SW.Settings().luck
    return LUCK_Z[luck] and luck or "average"
end

--- Crafts for a stretch of skill whose per-point counts add up to `mean` with `variance`, and can take
--- no fewer than `fewest` crafts (Solver.PointCrafts), `z` standard deviations over the mean - by
--- default the per-step z of the player's luck setting; a route's own is on its steps (step.luckZ).
function Solver.LuckCrafts(mean, variance, fewest, z)
    local n = mean + (z or LUCK_Z[Solver.Luck()]) * math.sqrt(math.max(0, variance or 0))
    return max(ceil((fewest or 0) - 1e-6), ceil(n - 1e-6))
end


--- Skill-ups per craft at `rank`, in units of the recipe's own `ups`: the mean, its variance, and the
--- most one craft can give. The recipe's own point is a coin toss with chance p. A recipe that makes its
--- own intermediates (`make`, see "make your own" in Solve) adds a toss for each one it makes, while
--- they are not grey - so the mean can pass 1: a bolt and the cloak it goes into are two points.
function Solver.EffStats(yellow, grey, ups, make, rank)
    local p = Solver.Chance(yellow, grey, rank)
    if p <= 0 then return 0, 0, 1 end
    local mean, var, most = p, p * (1 - p), 1
    for _, m in ipairs(make or {}) do
        if (m.learn or 1) <= rank then
            local q = Solver.Chance(m.yellow, m.grey, rank)
            local w = (m.ups or 1) / ups
            mean = mean + m.per * q * w
            var = var + m.per * q * (1 - q) * w * w
            if q > 0 then most = most + m.per * w end
        end
    end
    return mean, var, most
end

--- Expected skill-ups per craft at `rank`, as a share of `ups` (the mean of Solver.EffStats).
function Solver.EffChance(yellow, grey, ups, make, rank)
    return (Solver.EffStats(yellow, grey, ups, make, rank))
end

--- The crafts one `ups` of skill takes at `rank`: on average, their variance, and the fewest it can
--- take. For a plain recipe that is the geometric 1/p and (1-p)/p^2, and one craft at best; with
--- intermediates several tosses land per craft, and the variance is var/mean^3 (the renewal-theory form
--- of the same thing). nil when the recipe gives no skill there.
function Solver.PointCrafts(yellow, grey, ups, make, rank)
    local mean, var, most = Solver.EffStats(yellow, grey, ups, make, rank)
    if mean <= 0 then return nil end
    return 1 / mean, var / (mean * mean * mean), 1 / most
end

function Solver.Color(yellow, grey, rank)
    if rank < yellow then return "orange" end
    if rank >= grey then return "grey" end
    if rank < floor((yellow + grey) / 2) then return "yellow" end
    return "green"
end

-- Returns learnRank, isEstimate
-- The rank at which this profession could build the station a recipe needs, when it needs one.
-- Six of the nine stations need 300 in the profession that uses them, so this is also what keeps
-- their recipes out of a levelling route - no flag, just the rank.
local function stationRank(r, opts)
    if not r[F_CAMP] then return nil end
    return opts and opts.stationRank and opts.stationRank[r[F_STATION]]
end
Solver.StationRank = stationRank

local requirement
local function baseLearnRank(r, opts, fallback)
    local rank, est = requirement(r, opts, fallback)
    -- KNOWING A RECIPE DOES NOT LOWER WHAT IT NEEDS. It used to count as needing skill 1, so a route
    -- planned from below the character's own skill ("Start at skill", or for an alt) put Bolt of Runecloth
    -- at 50 on a Tailor who knew it - orange there, a sure point a craft - when no one can make one under
    -- about 205. What knowing it does prove is that it needs no more than the skill the character has: so
    -- an estimate above that is wrong, and the real skill (opts.realRank) caps it.
    if opts.known and opts.known[r[F_SPELL]] then
        return min(rank, opts.realRank or rank), false
    end
    return rank, est
end

-- The skill a recipe needs to be learned and made, from the best source we have: a trainer's own word,
-- the recipe item's requirement, the Classic list where Forever kept it, else our estimate (flagged).
function requirement(r, opts, fallback)
    local spell = r[F_SPELL]
    local seen = opts.learnRanks and opts.learnRanks[spell]
    if seen then return seen, false end
    if r[F_LEARN] > 0 then return r[F_LEARN], false end
    local yellow, grey = r[F_YELLOW], r[F_GREY] or 0
    -- the published Classic requirement (Data/TrainerRanks.lua) - after a real trainer's word, which
    -- wins because Forever moved a few (Elixir of Lion's Strength: Classic 1, Forever 15)
    local listed = SW.Data.trainerRanks and SW.Data.trainerRanks[spell]
    -- ...unless this game's own colours say Forever moved the recipe. Classic never asks more to learn a
    -- trainer recipe than its yellow rank; Forever lowered the colours of 126 of them (every bolt of
    -- cloth, the leathers and cured hides, the stones) and left the Classic rank above them - Bolt of
    -- Runecloth "learned at 250" goes grey at 215, so no plan could ever use a bolt. Those ranks are
    -- stale: estimate as for Forever's own recipes (flagged, and replaced by the trainer's real word).
    if listed and listed <= yellow then return listed, false end
    if r[F_SRC] == "a" then return 1, false end
    -- left to here: Forever's own recipes (no source but their trainer), and the ones it moved
    local guess = grey > yellow and (yellow - min(grey - yellow, LEARN_BAND_MAX)) or (yellow - LEARN_GAP)
    -- a moved recipe: no earlier than LEARN_GAP under its yellow, as Classic teaches most of them -
    -- planning a recipe a little late costs little, planning one the trainer will not teach yet a lot
    if listed then guess = max(guess, yellow - LEARN_GAP) end
    -- the escape hatch has to go LOWER than the ordinary guess, whichever way the band falls
    if fallback then guess = min(guess, yellow - LEARN_GAP_FALLBACK) end
    return max(1, guess), true
end

--- When the recipe can first be used. A recipe needing a workstation cannot be used before the
--- player can BUILD that station, however early the trainer teaches the recipe itself - and knowing
--- the recipe already does not change that either, which is why the gate sits outside every return.
function Solver.LearnRank(r, opts, fallback)
    local rank, est = baseLearnRank(r, opts, fallback)
    local station = stationRank(r, opts)
    if station and station > rank then return station, est end
    return rank, est
end

--- GROUNDED. Steps no route may contain: one starting below the skill its recipe needs - judged without
--- what the character knows, which only caps the need at their real skill (KNOWING A RECIPE) - or on a
--- recipe already grey there. Returns { { spell, from, to, need }, ... }, empty when the route is sound.
--- The self test (/pilib test) asks this of every route, so a planner bug shows in game, not in a guide.
function Solver.Ungrounded(prof, route, opts)
    local bySpell, out = {}, {}
    for _, r in ipairs(SW.Data.professions[prof] and SW.Data.professions[prof][2] or {}) do
        bySpell[r[F_SPELL]] = r
    end
    local bare = setmetatable({ known = false }, { __index = opts })
    for _, s in ipairs(route and route.steps or {}) do
        local r = bySpell[s.spell]
        if r then
            -- the lowest the planner itself may ever assume (its fallback estimate), so this never
            -- flags a step the planner was entitled to make
            local need = Solver.LearnRank(r, bare, true)
            if opts.known and opts.known[s.spell] and opts.realRank then need = min(need, opts.realRank) end
            if s.from < need or (s.grey and s.from >= s.grey) then
                out[#out + 1] = { spell = s.spell, from = s.from, to = s.to, need = need, grey = s.grey }
            end
        end
    end
    return out
end

-- Recipes only one faction can learn (the data lists both as trainer recipes).
local FACTION_ONLY = { [1229504] = "Horde", [1263425] = "Alliance" }   -- Faction Banner

-- Whether a recipe may be used at all (source + station rules), independent of rank.
local function usable(r, opts)
    -- Not "this needs a station, so no". You build the station; the only recipes genuinely out of
    -- reach are the ones whose station this profession has no recipe for. LearnRank holds the rest
    -- back to the rank where the station can be made.
    if r[F_CAMP] and not stationRank(r, opts) then return false end
    if opts.known and opts.known[r[F_SPELL]] then return true end
    local only = FACTION_ONLY[r[F_SPELL]]
    if only and opts.faction and opts.faction ~= only then return false end
    local src = r[F_SRC]
    -- "c": the tier-1 camp recipe, from the quest "Camping 101" at skill 20 (open to everyone)
    if src == "t" or src == "a" or src == "c" then return true end
    -- specialization recipes: when the player has (or plans) that specialization
    local spec = src:match("^s:(.+)$")
    if spec then return opts.spec ~= nil and opts.spec == spec end
    -- recipe items ("r") and quest rewards ("q"): only once learned, their sources aren't known yet
    return false
end

-- Crafts with a cooldown can't be repeated in a route: every transmute (1 hour to 47 hours in
-- WoW: Forever, Elemental Fire 10 minutes) and Mooncloth (95 hours). The data has no cooldowns, so they
-- are named here. Without this a route used 69 Iron to Gold transmutes - one an hour.
local COOLDOWN = {
    [11479] = true, [11480] = true, [17187] = true, [1317279] = true, [25146] = true,
    [17559] = true, [17560] = true, [17561] = true, [17562] = true,
    [17563] = true, [17564] = true, [17565] = true, [17566] = true,
    [18560] = true,
}
Solver.COOLDOWN = COOLDOWN

-- Materials a profession can make that also come from gathering: the leathers drop from skinning, and
-- Leatherworking's conversions (three Ruined Leather Scraps into a Light Leather, four Light into a
-- Medium ...) are a way to level, not where leather comes from. They are bought (or skinned), never
-- made on the way or made up front - planning 454 Light Leather out of 1,362 scraps was nobody's
-- route - and their own recipes stay steps like any other.
local GATHERED = {
    [2318] = true,    -- Light Leather
    [2319] = true,    -- Medium Leather
    [4234] = true,    -- Heavy Leather
    [4304] = true,    -- Thick Leather
    [8170] = true,    -- Rugged Leather
}
Solver.GATHERED = GATHERED

-- A recipe item you could BUY: its price and where ("ah" or "vendor"), or nil.
-- Only for recipe-item recipes you don't know, whose recipe item has a real price somewhere.
local function buyable(r, opts)
    if not opts.buyRecipes or r[F_SRC] ~= "r" then return nil end
    if opts.known and opts.known[r[F_SPELL]] then return nil end
    local ritem = r[F_RITEM]
    if not ritem or ritem <= 0 then return nil end
    if r[F_CAMP] and not stationRank(r, opts) then return nil end
    local only = FACTION_ONLY[r[F_SPELL]]
    if only and opts.faction and opts.faction ~= only then return nil end
    local facts = itemFacts(ritem)
    -- a vendor's price: seen on a merchant by the player, else the item data, else Data/RecipeVendors.lua
    -- (Items.lua knows almost no recipe item's vendor price, so the auction house's was all the plan saw)
    local listed = SW.Data.recipeVendors and SW.Data.recipeVendors[ritem]
    local vendor = (opts.vendorPrices and opts.vendorPrices[ritem]) or (facts and facts[1] > 0 and facts[1])
        or (listed and listed.price) or nil
    local ah = opts.market and opts.market(ritem)
    if ah and ah > 0 and (not vendor or ah < vendor) then return ah, "ah" end
    if vendor then return vendor, "vendor" end
    return nil
end

---------------------------------------------------------------------------------------------------- prices

-- Price of one unit, in copper, plus where it came from: "ah", "vendor", "craft" or "unknown".
-- opts.market(id) -> copper|nil is the live market price (auction scan, Auctionator, TSM ...).
function Solver.NewPricer(prof, opts)
    local cache, busy = {}, {}
    -- of two recipes for one item, the lower spell: the same answer whatever order they are read in.
    -- NOT ONE ON A COOLDOWN. A recipe you can cast once in 95 hours does not make an item something you
    -- can make as many of as a step needs: a Tailor who knew Mooncloth had it priced at its Felcloth
    -- (0.96g, against 55g at auction) and got a step that needed 66 of them. The route itself never
    -- plans a cooldown craft (SolveOnce); this is the same test for what its materials may be made by.
    local makers = {}
    for _, r in ipairs(SW.Data.professions[prof][2]) do
        local was = r[F_ITEM] > 0 and not COOLDOWN[r[F_SPELL]] and usable(r, opts) and makers[r[F_ITEM]]
        if was == nil or (was and r[F_SPELL] < was[F_SPELL]) then makers[r[F_ITEM]] = r end
    end
    -- A third answer for what is cheapest made: how many crafts one unit takes, its own and those of
    -- what it is made from - the time the plan charges for it (planWeight). 0 for anything bought.
    local pricer
    pricer = function(id)
        local c = cache[id]
        if c then return c[1], c[2], c[3] end
        local facts = itemFacts(id)
        local best, src, crafts = nil, nil, 0
        local vendor = (opts.vendorPrices and opts.vendorPrices[id]) or (facts and facts[1] > 0 and facts[1])
        if vendor then best, src = vendor, "vendor" end
        local ah = opts.market and opts.market(id)
        if ah and ah > 0 and (not best or ah < best) then best, src = ah, "ah" end
        -- an intermediate this profession makes (bolts of cloth, cured leather, bars ...)
        local maker = makers[id]
        -- a gathered material is priced as bought; its recipe is only a fallback with no price at all
        if maker and not busy[id] and not (GATHERED[id] and best) then
            busy[id] = true
            local sum, mats, ok, sub = 0, maker[F_MATS], true, 1
            for i = 1, #mats, 2 do
                local u, usrc, ucrafts = pricer(mats[i])
                if usrc == "unknown" or not u then ok = false break end
                sum = sum + mats[i + 1] * u
                sub = sub + mats[i + 1] * (ucrafts or 0)
            end
            busy[id] = nil
            if not ok then sum = nil end
            if sum then
                local qty = max(1, maker[F_QTY])
                sum = sum / qty
                if not best or sum < best then best, src, crafts = sum, "craft", sub / qty end
            end
        end
        if not best then src = "unknown" end     -- no vendor, no auction, not craftable: we do not know
        -- What is already in the bags is not priced here: a unit price cannot say how many you have.
        -- craftCost discounts the share of a recipe's materials you own (OwnedShare).
        cache[id] = { best, src, crafts }
        return best, src, crafts
    end
    return pricer
end

-- About how many crafts a recipe takes from rank `a` to rank `b`: one per skill-up chance, over the
-- ranks where the plan would still use it (not below CHANCE_FLOOR, where it stops recommending it).
-- An estimate on purpose: it decides how much of a pile of materials a recipe would eat, and the long
-- side is the safe side - it never lets a small pile look like enough.
function Solver.CraftsOver(yellow, grey, ups, a, b)
    local n, rank = 0, a
    while rank < b do
        local p = Solver.Chance(yellow, grey, rank)
        if p < CHANCE_FLOOR then break end
        n = n + 1 / p
        rank = rank + ups
    end
    return max(1, n)
end

-- How much of what a recipe would use, over `crafts` crafts, is already in the bags: 0 to 1.
local function OwnedShare(have, id, per, crafts)
    local count = have and have[id]
    if not (count and count > 0 and crafts and crafts > 0) then return 0 end
    return min(1, count / (per * crafts))
end

-- What one craft costs in gold, when we can say: its materials less what a vendor pays for what it makes,
-- and never under nothing (see ONE ROUTE). Materials we have no price for (no vendor, no auction scan)
-- make the answer unknown: nil rather than invented. Also returns whether every material comes from a
-- vendor, whether the bags hold all of them, how many materials have no price at all, and how many crafts
-- of intermediates the materials take (the ones cheapest made, less what the bags hold).
-- With `have` (item -> count) and `crafts` (how many this recipe would be made), the share of each
-- material already owned costs `discount` of its price (HAVE_DISCOUNT unless given); without them every
-- unit is bought.
local function craftCost(r, price, have, crafts, discount)
    discount = discount or HAVE_DISCOUNT
    local sum, vendorSum, made, mats = 0, 0, 0, r[F_MATS]
    local haveAll, unpriced = #mats > 0, 0
    for i = 1, #mats, 2 do
        local unit, src, unitCrafts = price(mats[i])
        if src == "unknown" or not unit then
            unpriced = unpriced + 1
            haveAll = false
        else
            local owned = OwnedShare(have, mats[i], mats[i + 1], crafts)
            local full = mats[i + 1] * unit
            local paid, buy = full * owned * discount, full * (1 - owned)
            sum = sum + paid + buy
            made = made + mats[i + 1] * (1 - owned) * (unitCrafts or 0)
            if owned < 1 then haveAll = false end
            -- what you own counts like a vendor material: there is nothing left to go and fetch
            vendorSum = vendorSum + paid + (src == "vendor" and buy or 0)
        end
    end
    local vendorOnly = unpriced == 0 and vendorSum >= sum
    if unpriced > 0 then return nil, vendorOnly, haveAll, unpriced, made end
    local facts = r[F_ITEM] > 0 and itemFacts(r[F_ITEM])
    if facts and not facts[4] then sum = max(0, sum - facts[2] * r[F_QTY]) end
    return sum, vendorOnly, haveAll, 0, made
end

--- What the plan ranks a craft by: its gold (craftCost) and its time - the craft itself and every
--- intermediate made for it (`crafts`, 1 for a plain recipe whose materials are all bought). Counting only
--- the craft itself let a recipe eating four made bolts look as quick as one eating bought thread.
--- nil when the gold is unknown.
local function planWeight(cost, crafts)
    return cost and cost + CRAFT_TIME * (crafts or 1) or nil
end

--- The same with a craft's time at SWITCH_TIME: what the price of a switch is worked out from.
local function switchWeight(cost, crafts)
    return cost and cost + SWITCH_TIME * (crafts or 1) or nil
end

---------------------------------------------------------------------------- how heavy the materials are

-- What a recipe's materials weigh, with no prices involved at all: the vendor sell value of the raw
-- materials, after resolving anything Mining smelts back to the ore it came from. Static, the same on
-- every server, straight out of the client data - which is what the fewest-crafts fallback needs, since
-- it is only used where the auction house has no answer.
--
-- Two other measures were tried first and both rank wrongly, so do not bring them back:
--   * chain depth (ore is 0, a bar is 1, bronze is 2). Says a copper belt beats bronze leggings. Wrong:
--     Smelt Bronze makes TWO bars, so a bronze bar costs half a copper ore plus half a tin ore.
--   * raw unit count after expansion. Says the same bronze bar and copper bar are equal - one ore each -
--     so 6 bronze (6 ore) beats 12 copper (12 ore). Also wrong: tin is not copper. Tin ore sells for 25c
--     against copper's 5c and is mined a whole tier later.
-- Sell value gets it right because the game already ranks materials that way: 6 bronze bars expand to
-- 3 copper + 3 tin ore = 90c, against 12 copper bars = 60c. Bronze is half again dearer, not half price.
local weightCache = {}
local function rawValue(id, depth)
    local cached = weightCache[id]
    if cached then return cached end
    local made = SW.Data.smelting and SW.Data.smelting[id]
    local value
    if made and (depth or 0) < 6 then
        local qty, mats = made[1], made[2]
        local sum = 0
        for i = 1, #mats, 2 do
            sum = sum + mats[i + 1] * rawValue(mats[i], (depth or 0) + 1)
        end
        value = sum / max(1, qty)
    else
        local facts = itemFacts(id)
        value = (facts and facts[2] or 0)
    end
    weightCache[id] = value
    return value
end

--- Does a vendor stock every material? Static: the datamined vendor price, not an auction or a scan.
--- Only 35 of the 513 materials recipes use have one, so this separates few recipes - but when it does,
--- "walk to a shop" really is easier than "go and mine it", and that is worth a nudge.
function Solver.AllFromVendor(r)
    local mats = r[F_MATS]
    if #mats == 0 then return false end
    for i = 1, #mats, 2 do
        local facts = itemFacts(mats[i])
        if not (facts and (facts[1] or 0) > 0) then return false end
    end
    return true
end

--- The static weight of one craft, plus how many different materials it needs.
function Solver.StaticWeight(r)
    local mats, sum, kinds = r[F_MATS], 0, 0
    for i = 1, #mats, 2 do
        sum = sum + mats[i + 1] * rawValue(mats[i], 0)
        kinds = kinds + 1
    end
    return sum, kinds
end

---------------------------------------------------------------------------------------------------- tools

-- Pure-arithmetic bitwise AND for the (small, positive) tool masks: WoW's Lua has no & operator.
local function band(a, b)
    local r, bit = 0, 1
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then r = r + bit end
        a, b, bit = floor(a / 2), floor(b / 2), bit * 2
    end
    return r
end

local toolItemCache = {}
-- Items that count as tool category `cat`, lowest tier first (a Runed Silver Rod counts for copper-rod recipes).
-- Known recipes that still give skill at `rank`, orange ones marked as guaranteed. The guide offers these
-- as alternatives to the step, so the player can make what they actually hold materials for.
function Solver.Interchangeable(prof, rank, opts)
    local data = SW.Data.professions[prof]
    if not (data and opts and opts.known) then return {} end
    local price = Solver.NewPricer(prof, opts)
    local out = {}
    for _, r in ipairs(data[2]) do
        if opts.known[r[F_SPELL]] and not (r[F_CAMP] and not stationRank(r, opts)) then
            local seen = opts.colors and opts.colors[r[F_SPELL]]
            local yellow = (seen and seen.yellow) or r[F_YELLOW]
            local grey = (seen and seen.grey) or r[F_GREY]
            if Solver.Chance(yellow, grey, rank) > 0 then
                local toolsOK = true
                for _, cat in ipairs(r[F_TOOLS] or {}) do
                    if not Solver.HasTool(cat, opts.owned or {}) then toolsOK = false break end
                end
                if toolsOK then
                    -- per craft, and as bought: how many crafts this would take (and so how much of
                    -- it the bags cover) depends on where the player is - Plan.Current works that out
                    local cost, vendorOnly = craftCost(r, price)
                    local haveAll = #r[F_MATS] > 0   -- enough in the bags for one craft of each
                    local priced = {}
                    for i = 1, #r[F_MATS], 2 do
                        local unit, src = price(r[F_MATS][i])
                        if OwnedShare(opts.haveMats, r[F_MATS][i], r[F_MATS][i + 1], 1) < 1 then haveAll = false end
                        priced[#priced + 1] = { id = r[F_MATS][i], per = r[F_MATS][i + 1], unit = unit,
                                                full = unit, priceSource = src }
                    end
                    local learn, learnEst = Solver.LearnRank(r, opts)
                    out[#out + 1] = { spell = r[F_SPELL], item = r[F_ITEM], qty = r[F_QTY], mats = r[F_MATS],
                                      cost = cost, ups = max(1, r[F_UPS]), vendorOnly = vendorOnly,
                                      yellow = yellow, grey = grey, guaranteed = rank < yellow or nil,
                                      priced = priced, haveMats = haveAll,
                                      -- what it IS, so a card showing it does not describe the recipe
                                      -- it replaced: where it comes from, what it needs, what it uses
                                      source = r[F_SRC], recipeItem = r[F_RITEM], station = r[F_STATION],
                                      tools = r[F_TOOLS], learn = learn, learnEstimated = learnEst }
                end
            end
        end
    end
    return out
end

function Solver.ToolItems(cat)
    local cached = toolItemCache[cat]
    if cached then return cached end
    local list = {}
    local req = SW.Data.tools and SW.Data.tools[cat]
    if req and req[2] > 0 then
        for _, t in pairs(SW.Data.tools) do
            if t[1] == req[1] and t[2] > 0 and band(t[2], req[2]) == req[2] then
                for _, id in ipairs(t[3]) do list[#list + 1] = { id = id, mask = t[2] } end
            end
        end
        table.sort(list, function(a, b)
            if a.mask ~= b.mask then return a.mask < b.mask end
            return a.id < b.id
        end)
    end
    toolItemCache[cat] = list
    return list
end

local function hasTool(cat, owned)
    for _, t in ipairs(Solver.ToolItems(cat)) do
        if owned[t.id] then return true end
    end
    return false
end
Solver.HasTool = hasTool

--- Whether a step's prerequisite is already met. Tools are answered by the bags; a station is an
--- item too, but placing one may consume it and nothing reports a placed object, so having built it
--- once counts. Not HasTool for both: a station prereq has no category, and HasTool(nil, ...) errors
--- on the cache write before it can return anything.
function Solver.PrereqDone(t, owned)
    owned = owned or {}
    if t.recipe then   -- 
        return (SW.Prof and SW.Prof.Knows and SW.Prof.Knows(t.prof, t.spell)) or false
    end
    if t.station then
        return owned[t.item] == true or (SW.StationBuilt and SW.StationBuilt(t.station) or false)
    end
    return hasTool(t.category, owned)
end

-- How a tool category can be had at `rank`: "owned", { maker = recipe, id } or { buy = itemID, price }, or nil.
local function toolHow(cat, rank, ctx, depth)
    if hasTool(cat, ctx.owned) then return "owned" end
    depth = depth or 0
    if depth > 3 then return nil end
    for _, t in ipairs(Solver.ToolItems(cat)) do
        local maker = ctx.makers[t.id]
        if maker and Solver.LearnRank(maker, ctx.opts) <= rank then
            local ok = true
            for _, sub in ipairs(maker[F_TOOLS] or {}) do
                if not toolHow(sub, rank, ctx, depth + 1) then ok = false break end
            end
            if ok then return { maker = maker, id = t.id } end
        end
    end
    for _, t in ipairs(Solver.ToolItems(cat)) do
        local facts = itemFacts(t.id)
        local vendor = (ctx.opts.vendorPrices and ctx.opts.vendorPrices[t.id]) or (facts and facts[1] > 0 and facts[1])
        if vendor then return { buy = t.id, price = vendor } end
    end
    return nil
end

-- Recipes the player can't use yet (recipe items, quests, specializations) that would carry the route past
-- `rank`: orange or yellow there and learnable by then. Cheapest per skill-up first.
function Solver.GapOptions(prof, rank, opts, price, limit)
    local list = {}
    for _, r in ipairs(SW.Data.professions[prof][2]) do
        -- (not a cooldown craft: one cast in an hour, or in 95, carries a route nowhere)
        if not usable(r, opts) and not COOLDOWN[r[F_SPELL]] and not (r[F_CAMP] and not stationRank(r, opts)) then
            local learn = Solver.LearnRank(r, opts, true)
            local p = Solver.Chance(r[F_YELLOW], r[F_GREY], rank)
            if learn <= rank and p >= 0.5 then
                local cost = craftCost(r, price)
                list[#list + 1] = { spell = r[F_SPELL], item = r[F_ITEM], source = r[F_SRC], recipeItem = r[F_RITEM],
                                    yellow = r[F_YELLOW], grey = r[F_GREY], learn = learn,
                                    -- no price for its materials: rank it by crafts, not by a guess
                                    score = (cost or 0) / p, cost = cost }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.score ~= b.score then return a.score < b.score end
        return a.spell < b.spell
    end)
    for i = (limit or 6) + 1, #list do list[i] = nil end
    return list
end

---------------------------------------------------------------------------------------------------- solve

-- A step's materials, in the one shape everything downstream expects:
--   { id, per (one craft), count (the whole step), unit (copper each), priceSource }
-- Anything that builds this table by hand must fill in all five - a missing `count` used to throw in the
-- route tooltip, which only runs on hover, so nothing caught it until a player did.
-- A recipe row with the intermediates in `byItem` (item -> the row that makes it) replaced by what they
-- are made of, per craft: Brown Linen Vest's bolt becomes its two Linen Cloth. Duplicates are merged.
local function ExpandRow(r, byItem)
    local r2 = {}
    for k, v in pairs(r) do r2[k] = v end
    local out, at = {}, {}
    local function add(id, n)
        local i = at[id]
        if i then
            out[i + 1] = out[i + 1] + n
        else
            out[#out + 1] = id
            out[#out + 1] = n
            at[id] = #out - 1
        end
    end
    local mats = r[F_MATS]
    for i = 1, #mats, 2 do
        local maker = byItem[mats[i]]
        if maker then
            local per = mats[i + 1] / max(1, maker[F_QTY])
            local mm = maker[F_MATS]
            for j = 1, #mm, 2 do add(mm[j], mm[j + 1] * per) end
        else
            add(mats[i], mats[i + 1])
        end
    end
    r2[F_MATS] = out
    return r2
end

--- How many of material `id` (`per` a craft) `crafts` of a step take. A step that makes its own
--- intermediates makes WHOLE crafts of each: Fire Oil comes two at a time, so 15 oils are 8 crafts and
--- 16 Firefin Snapper - the per-craft average (`per`, from the expanded row) would say 15.
function Solver.MatCount(step, id, per, crafts)
    if not (step and step.make and step.direct) then return per * crafts end
    local n = (step.direct[id] or 0) * crafts
    for _, m in ipairs(step.make) do
        local made = ceil(crafts * m.per - 1e-6)
        local mm = m.mats or {}
        for j = 1, #mm, 2 do
            if mm[j] == id then n = n + made * mm[j + 1] end
        end
    end
    return n
end

local function matsOf(r, crafts, price)
    local out, mats = {}, r[F_MATS]
    for i = 1, #mats, 2 do
        local unit, src, unitCrafts = price(mats[i])
        -- what the shop would charge for one; what is already in the bags is counted where the step is
        -- shown (Plan), against the real counts. `full` is kept for the callers that read it.
        -- craftsEach: for a material that is cheapest made ("craft"), the crafts one of them takes -
        -- crafts the player makes too, though no step names them (route.casts counts them).
        out[#out + 1] = { id = mats[i], count = mats[i + 1] * crafts, per = mats[i + 1], unit = unit,
                          full = unit, priceSource = src,
                          craftsEach = src == "craft" and unitCrafts and unitCrafts > 0 and unitCrafts or nil }
    end
    return out
end

-- opts:
--   from, to      skill range (to defaults to 300)
--   mode          "fast" plans the fewest crafts and reads no prices; anything else, the cheapest route.
--                 Only the solver asks for "fast", for the stretch past the last price it has.
--   known         { [spell] = true } recipes the character has learned
--   learnRanks    { [spell] = rank } skill needed to learn, seen at trainers
--   vendorPrices  { [item] = copper } unit prices seen on merchants
--   market        function(item) -> copper|nil
--   haveMats      { [item] = count } materials already in the bags or bank, worth counting as good as owned
--   held          { [item] = count } every material in the bags or bank, whatever it is worth: an
--                 intermediate whose materials you hold is made from them (see WHAT YOU HOLD IS USED)
--   owned         { [item] = true } tools the character already has
--   breaks        { [rank] = true } ranks no step may run through (trainer visits)
--   stationRank   { [station] = rank } the rank this profession can BUILD each workstation at
--   previous      { [rank] = spell } the recipe the last route made each rank with (see STABLE)
--   previousMade  { [item] = true } what the last route made first; nil when there is no last route
--   previousMakes { [rank] = true|false } whether the last route's step there made its own intermediates
--   locked        hold to `previous`, `previousMakes` and `previousMade` wherever they still give skill
--                 (see LOCKED)
-- Returns { steps = { step, ... }, crafts = n, cost = copper, gapAt = rank|nil }
-- step = { from, to, spell, item, qty, crafts, mats = { {id, count, per, unit, priceSource}, ... }, cost, source,
--          learn, learnEstimated, vendorOnly, prereqs = { tool, ... } }
-- tool = { tool = true, category, item, cost, and either spell/qty/mats/source/learn (craft it) or buy = true }
-- BOUGHT FOR THE ROUTE. What is in the bags counts as (nearly) paid for (HAVE_DISCOUNT) - except the
-- materials the last route already uses (opts.previous, opts.previousMade): those were bought for it.
-- Counted as cheap for any recipe, the Linen Cloth bought for a route's bolts made Red Linen Bags (eight
-- cloth a bag, made into bolts on the way) look nearly free at the next price feed, and the list the
-- player had just bought asked for 40 more cloth. What the last route does not use still counts: the
-- leftovers worth using up. The materials of what those recipes make on the way count as used too.
local function Uncommitted(prof, opts)
    local have = opts.haveMats
    if not (have and (opts.previous or opts.previousMade)) then return have end
    local rows, byItem = {}, {}
    for _, r in ipairs(SW.Data.professions[prof][2]) do
        rows[r[F_SPELL]] = r
        if r[F_ITEM] > 0 and not byItem[r[F_ITEM]] then byItem[r[F_ITEM]] = r end
    end
    local used = {}
    local function mark(r, depth)
        local mats = r[F_MATS]
        for i = 1, #mats, 2 do
            used[mats[i]] = true
            local maker = depth < 2 and byItem[mats[i]]
            if maker then mark(maker, depth + 1) end
        end
    end
    local done = {}
    for _, spell in pairs(opts.previous or {}) do
        if not done[spell] and rows[spell] then done[spell] = true mark(rows[spell], 0) end
    end
    for item in pairs(opts.previousMade or {}) do
        if byItem[item] then mark(byItem[item], 1) end
    end
    local out = {}
    for id, n in pairs(have) do
        if not used[id] then out[id] = n end
    end
    return out
end

-- The pricer for these options: one per set of known recipes (what is known decides what can be made,
-- nothing else in a Solve changes a price), kept for the Solve (opts.memo: see ONE SOLVE, EACH PIECE ONCE).
local function PricerFor(prof, opts)
    local memo = opts.memo
    if not memo then return Solver.NewPricer(prof, opts) end
    local key = "price|" .. (opts.knownSig or "")
    local price = memo[key]
    if not price then
        price = Solver.NewPricer(prof, opts)
        memo[key] = price
    end
    return price
end

-- THE TABLE IS KEPT. What a recipe costs at a rank, and what the cheapest way on from there is, does not
-- depend on where the route starts: planning the rest of a route from 240, then 254, then 247 (as the
-- make-first search does, see WHERE THE STEP ENDS) is one table read from three places. So within a
-- Solve the candidates and the table are built once per target, mode and the three sets that name a
-- piece (see ONE SOLVE, EACH PIECE ONCE), and only carried further down when a piece starts lower.
-- Not when the bags hold something the plan counts as paid for: how much of it a recipe would use up
-- depends on where the route starts (CraftsOver from `from`), so that table is its own.
local function BuildTable(prof, opts, data, from, to, price, have)
    local fast = opts.mode == "fast"
    local pricesUnknown = false
    local cands, bySpell, makers = {}, {}, {}
    for _, r in ipairs(data[2]) do
        local once, onceSrc
        local can = usable(r, opts)
        if not can then once, onceSrc = buyable(r, opts) end
        if (can or once) and not COOLDOWN[r[F_SPELL]] then     -- no cooldown crafts
            -- the skill each recipe needs and gives, worked out once: the rank loop below runs 300 times
            local learn, learnIsGuess = Solver.LearnRank(r, opts, false)
            local learnFB = Solver.LearnRank(r, opts, true)
            -- Thresholds the game itself showed us beat our datamined ones (Forever moved some)
            local seen = opts.colors and opts.colors[r[F_SPELL]]
            local yellow = (seen and seen.yellow) or r[F_YELLOW]
            local grey = (seen and seen.grey) or r[F_GREY]
            -- only guard numbers we learned in game: the datamined pairs may legitimately be equal
            if seen and grey <= yellow then grey = yellow + 1 end
            -- how much of what is in the bags this recipe would use up, if it carried every rank it can
            local crafts = have and Solver.CraftsOver(yellow, grey, max(1, r[F_UPS]),
                max(from, min(learn, learnFB)), min(grey, to))
            -- "Plan around what I own": the units you have cost nothing, so using them up wins
            local cost, vendorOnly, haveAll, unpriced, made =
                craftCost(r, price, have, crafts, opts.haveFree and 0 or nil)
            local unlearned = not (opts.known and opts.known[r[F_SPELL]])
            local markup = unlearned and (learnIsGuess and GUESSED_MARKUP or UNLEARNED_MARKUP) or 0
            local staticWeight, kinds = Solver.StaticWeight(r)
            local c = { r = r, cost = cost, vendorOnly = vendorOnly, weight = planWeight(cost, 1 + made),
                        switchWeight = switchWeight(cost, 1 + made), haveMats = haveAll,
                        unpriced = unpriced, staticWeight = staticWeight, kinds = kinds,
                        learn = learn, learnFB = learnFB, first = learn < learnFB and learn or learnFB,
                        markup = markup, learnEst = learnIsGuess or nil,
                        yellow = yellow, grey = grey, ups = max(1, r[F_UPS]),
                        needsTools = (r[F_TOOLS] and #r[F_TOOLS] > 0) or nil,
                        -- a recipe to buy: paid once, when the route starts on it
                        once = once, onceSrc = onceSrc }
            cands[#cands + 1] = c
            bySpell[r[F_SPELL]] = c
            local was = r[F_ITEM] > 0 and makers[r[F_ITEM]]
            if was == nil or (was and r[F_SPELL] < was[F_SPELL]) then makers[r[F_ITEM]] = r end
        end
    end
    -- Recipes that behave the same in the plan - same skill to learn, same yellow/grey, same skill-ups and
    -- tools - differ only in price, and the dearer one can never win, neither as the next craft nor as the one
    -- to stay on. Keeping just the cheapest of each group is what makes a full route fast enough for one frame.
    -- Interchangeable recipes: same skill to learn, same yellow/grey, same skill-ups, tools and station.
    -- Only one of each group can ever win (the cheapest, or the one the player asked for), but the others
    -- are kept on it as alternatives, so the guide can offer "or make this instead".
    -- DEARER MEANS BOTH PRICES. A recipe to buy has two: what a craft costs and what the recipe costs,
    -- once. Until 1.5.4 only the craft was compared, so Tailoring kept Wizardweave Turban (2.05g a craft,
    -- its pattern 160g at auction) and dropped Runecloth Shoulders (3.47g a craft, pattern about 1g) before
    -- the table ever saw them: 95g of the 721g all eight professions cost. A member is dropped only when
    -- another of its group is no dearer on BOTH (a craft, as the table charges it, and the recipe); what is
    -- left of a group of recipes to buy is the few worth weighing, and the table does that.
    -- every candidate, before the grouping below keeps one per group: the recipes that MAKE something
    -- (a bolt) are looked up here, since a bolt can share a group with a cheaper recipe and be dropped
    local everyCand = cands
    do
        local prefer = opts.prefer or {}
        -- LOCKED: of interchangeable recipes, the ones the locked route uses stay, whatever the auction
        -- house says of the others this hour
        local lockedSpells
        if opts.locked and opts.previous then
            lockedSpells = {}
            for _, spell in pairs(opts.previous) do lockedSpells[spell] = true end
        end
        local groups, order, kept = {}, {}, {}
        for _, c in ipairs(cands) do
            local r = c.r
            local tools = r[F_TOOLS]
            local key = ("%d:%d:%d:%d:%d:%s:%s:%s"):format(c.learn, c.learnFB, c.yellow, c.grey, c.ups,
                tools and #tools > 0 and table.concat(tools, ",") or "-", r[F_STATION],
                c.once and "buy" or "-")   -- 
            c.score = fast and (c.staticWeight + c.kinds * 0.01 + (Solver.AllFromVendor(r) and 0 or 0.001))
                or (c.weight or math.huge)
            -- what the table charges a craft of it (baseCost): a recipe still to learn carries its markup
            c.charged = (fast and 1 or c.score) * (1 + (c.markup or 0))
            local g = groups[key]
            if not g then
                g = { members = {} }
                groups[key] = g
                order[#order + 1] = g
            end
            g.members[#g.members + 1] = c
            -- the one the player asked for (of two, the lower spell: never the order they were read in)
            if prefer[r[F_SPELL]] and (not g.chosen or r[F_SPELL] < g.chosen.r[F_SPELL]) then g.chosen = c end
        end
        -- cheapest a craft first, then the cheaper recipe; the spell settles an exact tie, so the answer
        -- never depends on the order the recipes were read in
        local function cheaper(a, b)
            if a.charged ~= b.charged then return a.charged < b.charged end
            if a.score ~= b.score then return a.score < b.score end
            local ao, bo = a.once or 0, b.once or 0
            if ao ~= bo then return ao < bo end
            return a.r[F_SPELL] < b.r[F_SPELL]
        end
        for _, g in ipairs(order) do
            -- the members worth keeping: the player's choice alone, else each one that no other is as
            -- cheap as on both counts - down the list by craft, a member stays only when its recipe costs
            -- less than every one before it. Recipes that are not bought all cost nothing once: one stays.
            local front = { g.chosen }
            if not g.chosen then
                table.sort(g.members, cheaper)
                local least = huge
                for _, c in ipairs(g.members) do
                    if (c.once or 0) < least then
                        front[#front + 1] = c
                        least = c.once or 0
                    end
                end
            end
            local isKept = {}
            for _, best in ipairs(front) do
                isKept[best] = true
                if #g.members > 1 then
                    best.alts = {}
                    for _, c in ipairs(g.members) do
                        if c ~= best then
                            -- yellow/grey travel with it: whoever offers this to the player has to be
                            -- able to ask whether it is grey for them, and the group's own thresholds
                            -- are not the answer when the player is above them.
                            best.alts[#best.alts + 1] = { spell = c.r[F_SPELL], item = c.r[F_ITEM],
                                                          cost = c.cost, yellow = c.yellow, grey = c.grey }
                        end
                    end
                    -- a cost we do not know sorts last rather than throwing
                    table.sort(best.alts, function(a, b)
                        if a.cost and b.cost and a.cost ~= b.cost then return a.cost < b.cost end
                        if a.cost and not b.cost then return true end
                        if b.cost and not a.cost then return false end
                        return a.spell < b.spell
                    end)
                    best.chosenByPlayer = g.chosen and true or nil
                end
                kept[#kept + 1] = best
            end
            -- locked: each recipe the route holds stays a candidate of its own, even when it shares a group
            -- (Solid Sharpening and Solid Grinding Stone, both 175/185: one for skill, one made first)
            if lockedSpells then
                for _, c in ipairs(g.members) do
                    if not isKept[c] and lockedSpells[c.r[F_SPELL]] then kept[#kept + 1] = c end
                end
            end
        end
        cands = kept
    end
    -- MAKE YOUR OWN. A recipe that needs something this profession makes - a bolt of cloth, cured
    -- leather, a bar - can have it made on the way, and while that recipe is not grey its crafts raise
    -- the skill too: two Linen Cloth into a bolt is a point, and the shirt that uses it another. Pricing
    -- the bolt as bought hid that, so the plan never said "make your bolts". Each such recipe gets a
    -- second candidate that makes them itself: raw materials in place of the intermediate, and the
    -- intermediates' skill-ups counted (Solver.EffChance). The table takes whichever is cheaper per point.
    -- Added after the grouping above, which would keep only the cheaper of the two.
    -- what makes each intermediate, for Solver.Solve to make them up front (item -> maker)
    local makerInfo = {}
    do
        local madeBy = {}
        for _, c in ipairs(everyCand) do
            local item = c.r[F_ITEM]
            if item > 0 and not c.once and not GATHERED[item]
               and (not madeBy[item] or c.r[F_SPELL] < madeBy[item].r[F_SPELL]) then
                madeBy[item] = c
                makerInfo[item] = { row = c.r, spell = c.r[F_SPELL], qty = max(1, c.r[F_QTY]), yellow = c.yellow,
                                    grey = c.grey, ups = c.ups, learn = c.learn, learnEst = c.learnEst }
            end
        end
        local extra = {}
        for _, c in ipairs(cands) do
            local r, make, byItem, direct = c.r, nil, nil, {}
            local mats = r[F_MATS]
            for i = 1, #mats, 2 do
                local m = madeBy[mats[i]]
                -- not one Solver.Solve already makes up front: those come from that step, ready made
                if m and m ~= c and not (opts.madeFirst and opts.madeFirst[mats[i]]) then
                    make, byItem = make or {}, byItem or {}
                    -- per: crafts of the intermediate per craft (half a craft when it comes two at a time);
                    -- qty and mats: what one of those crafts makes and uses, for whole-craft counts
                    -- learn: the ordinary estimate, as for a step of its own. Through 1.5.3 it was the
                    -- lower guess (the escape hatch), so "45-55 Woolen Cape" made its bolts ten points
                    -- before the planner's own estimate said a trainer teaches them.
                    make[#make + 1] = { item = mats[i], spell = m.r[F_SPELL], per = mats[i + 1] / max(1, m.r[F_QTY]),
                                        qty = max(1, m.r[F_QTY]), mats = m.r[F_MATS], row = m.r, learnEst = m.learnEst,
                                        yellow = m.yellow, grey = m.grey, ups = m.ups, learn = m.learn }
                    byItem[mats[i]] = m.r
                else
                    direct[mats[i]] = (direct[mats[i]] or 0) + mats[i + 1]
                end
            end
            if make then
                local r2 = ExpandRow(r, byItem)
                local crafts = have and Solver.CraftsOver(c.yellow, c.grey, c.ups, max(from, c.first), min(c.grey, to))
                local cost, vendorOnly, haveAll, unpriced, made =
                    craftCost(r2, price, have, crafts, opts.haveFree and 0 or nil)
                -- one we cannot price would move the price horizon for a choice we can already price
                if unpriced == 0 or opts.mode == "fast" then
                    local c2 = {}
                    for k, v in pairs(c) do c2[k] = v end
                    local n = 1
                    for _, m in ipairs(make) do n = n + m.per end
                    c2.r, c2.make, c2.direct, c2.alts, c2.chosenByPlayer = r2, make, direct, nil, nil
                    c2.cost, c2.vendorOnly, c2.haveMats, c2.unpriced = cost, vendorOnly, haveAll, unpriced
                    c2.weight = planWeight(cost, n + made)   -- the intermediates' crafts take time too
                    c2.switchWeight = switchWeight(cost, n + made)
                    c2.makeCrafts = n                  -- crafts per craft of the recipe itself
                    extra[#extra + 1] = c2
                end
            end
        end
        for _, c2 in ipairs(extra) do cands[#cands + 1] = c2 end
    end
    -- A RECIPE WE CANNOT PRICE IS ONE WE CANNOT RECOMMEND - NOT A REASON TO STOP PRICING. Until 1.5 the
    -- first rank where any such recipe could be reached ended the cheapest route: everything past it was
    -- planned for the fewest crafts, whatever they cost, and recipes to buy were dropped. One reagent nobody
    -- had listed that hour sent Tailoring 255-300 through 41 Mooncloth Boots (9,348g), stopped Engineering
    -- at 290, and put Blacksmithing at 961g one hour and 241g the next. Now such a recipe weighs UNPRICED a
    -- craft: never chosen while anything priced gives skill there, and the route stays on price around it.
    -- Only with no auction prices at all (nothing past vendor goods has one) is there no gold to rank by,
    -- and then the route is the fewest crafts.
    local anyAuctionPrice = false
    for _, c in ipairs(cands) do
        if c.weight and not c.vendorOnly then anyAuctionPrice = true break end
    end
    if not anyAuctionPrice then
        for _, c in ipairs(cands) do
            if (c.unpriced or 0) > 0 and c.first < to then fast, pricesUnknown = true, true break end
        end
    end


    -- lowest skill needed first, so the loop can stop where the rest are still out of reach
    -- A TOTAL ORDER: the walk below settles an exact tie by a candidate's place in this list, so no two
    -- may compare equal - a recipe and its make-your-own twin did, and which came first was the sort's
    -- business (table.sort is not stable). The twin goes first: tied, they cost the same and take the
    -- same crafts, and the twin's list names the raw materials, not an intermediate at a price nobody
    -- sells it for.
    table.sort(cands, function(a, b)
        if a.first ~= b.first then return a.first < b.first end
        if a.r[F_SPELL] ~= b.r[F_SPELL] then return a.r[F_SPELL] < b.r[F_SPELL] end
        return a.make ~= nil and b.make == nil
    end)
    local ctx = { owned = opts.owned or {}, makers = makers, opts = opts }

    -- can every tool the recipe needs be had by `rank`? (memoised per category and rank)
    local toolMemo = {}
    local function toolsOK(r, rank)
        local tools = r[F_TOOLS]
        if not tools or #tools == 0 then return true end
        for _, cat in ipairs(tools) do
            local key = cat * 1000 + rank
            local ok = toolMemo[key]
            if ok == nil then
                ok = toolHow(cat, rank, ctx) ~= nil
                toolMemo[key] = ok
            end
            if not ok then return false end
        end
        return true
    end

    -- per-attempt cost of recipe c at rank `rank`, or nil when it can't give a skill-up there; and the
    -- same with a craft's time at SWITCH_TIME, which is what a switch is priced by (the fewest-crafts
    -- stretch has no second figure: there a switch is priced by the first)
    -- NEVER STABLE AT A LOSS. A recipe that needs no more of any material than the remembered one, and
    -- gives a point at least as surely, is never held back by STABLE: Elixir of Minor Force (Silverleaf,
    -- vial) against the remembered Minor Defense (Silverleaf, Peacebloom, vial) at Alchemy 1 - keeping the
    -- dearer of two such recipes is not stability, it is a mistake.
    local dominance = {}
    local function Dominates(c, wasSpell, rank)
        local w = bySpell[wasSpell]
        if not w then return false end
        local key = c.r[F_SPELL] .. ":" .. wasSpell
        local subset = dominance[key]
        if subset == nil then
            local has = {}
            local wm = w.r[F_MATS]
            for i = 1, #wm, 2 do has[wm[i]] = (has[wm[i]] or 0) + wm[i + 1] end
            subset = true
            local cm = c.r[F_MATS]
            for i = 1, #cm, 2 do
                if (has[cm[i]] or 0) < cm[i + 1] then subset = false break end
            end
            dominance[key] = subset
        end
        return subset and Solver.Chance(c.yellow, c.grey, rank) >= Solver.Chance(w.yellow, w.grey, rank)
    end

    -- (This runs for every recipe at every rank of every piece planned: the chance of a plain recipe is
    -- worked out in place - Solver.Chance's own sum - and what does not change with the recipe is read
    -- once, outside.)
    local previous = opts.previous
    local EffChance = Solver.EffChance
    local function baseCost(c, rank, fallback)
        local grey = c.grey
        if rank >= grey then return nil end                 -- grey: no skill from it
        if (fallback and c.learnFB or c.learn) > rank then return nil end
        local r = c.r
        local p
        local make = c.make
        if make then
            -- making your own intermediates needs their recipes by now, too
            for _, m in ipairs(make) do
                if (m.learn or 1) > rank then return nil end
            end
            p = EffChance(c.yellow, grey, c.ups, make, rank)
        else
            local yellow = c.yellow
            p = rank < yellow and 1 or (grey - rank) / (grey - yellow)
        end
        if p <= 0 then return nil end
        -- Under the floor a recipe costs CHANCE_FLOOR / p times as much a point (see CHANCE_FLOOR) -
        -- unless they asked for this one: the floor decides what we RECOMMEND, never what a player is
        -- allowed to make. A choice outranks our judgement about the odds.
        local floorPenalty = (p < CHANCE_FLOOR and not c.chosenByPlayer) and CHANCE_FLOOR / p or 1
        if c.needsTools and not toolsOK(r, rank) then return nil end
        if fast and c.once then return nil end   -- buying recipes is a gold decision
        if fast then
            -- one craft (and the intermediates made for it). The markup is not a material cost - it is
            -- what a trip to a trainer is worth.
            return (1 + (c.markup or 0)) * (c.makeCrafts or 1) * floorPenalty / p
        end
        -- Ranking by gold, and this one has no gold figure: it is the last resort, never the cheapest
        -- answer (see A RECIPE WE CANNOT PRICE) - not a guess at its price, a refusal to rank it above any
        -- real one. Among last resorts, the fewest crafts.
        local weight = c.weight or UNPRICED * (c.makeCrafts or 1)
        -- STABLE: a recipe other than the one the last route had here must beat it by STICKY
        local was = previous and previous[rank]
        local sticky = (was and was ~= r[F_SPELL] and not Dominates(c, was, rank)) and (1 + STICKY) or 1
        return weight * (1 + (c.markup or 0)) * sticky * floorPenalty / p,
               (c.switchWeight or weight) * (1 + (c.markup or 0)) * sticky * floorPenalty / p
    end

    -- LOCKED (opts.locked, the Route's "Lock route"): wherever the remembered route's recipe still gives
    -- skill, it is the only one - prices, scans and purchases cost the route again, they do not change it.
    -- Where it can't (gone grey, a rank it never covered), the route is planned as usual.
    -- That includes whether the step makes its own intermediates (opts.previousMakes: rank -> true / false):
    -- Linen Bags making their bolts list cloth, Linen Bags from bought bolts list bolts - one recipe, two
    -- shopping lists.
    local lockedAt = {}
    local function Matches(c, was, makes)
        return c.r[F_SPELL] == was and (makes == nil or (c.make ~= nil) == makes)
    end
    local function LockedHolds(was, makes, rank, fallback)
        local key = rank * 2 + (fallback and 1 or 0)
        local v = lockedAt[key]
        if v == nil then
            v = false
            for _, c in ipairs(cands) do
                if Matches(c, was, makes) and baseCost(c, rank, fallback) then v = true break end
            end
            lockedAt[key] = v
        end
        return v
    end
    local stepCost = baseCost
    if opts.locked then
        local previousMakes = opts.previousMakes
        stepCost = function(c, rank, fallback)
            local was = previous and previous[rank]
            local makes = previousMakes and previousMakes[rank]
            if was and not Matches(c, was, makes) and LockedHolds(was, makes, rank, fallback) then return nil end
            return baseCost(c, rank, fallback)
        end
    end

    -- f[rank][ci] = cost of reaching `to` from `rank` crafting cands[ci] now
    local f, best, bestStep, fb = {}, {}, {}, {}
    best[to], bestStep[to] = 0, 0
    -- the rank drops every round, so recipes needing more skill than this can be left out from here on
    local last = #cands
    -- `yield` (opts.yield, set when the plan is solved in the background) is called every so often so a
    -- long route can be spread over several frames instead of freezing one.
    local sinceYield = 0
    -- Ranks a step may not run through: the trainer visits. A run of one recipe that spans 75 would put
    -- "70-90 Rough Grinding Stone" on the page with the visit hidden somewhere inside it. Ending the run
    -- at the cap costs one switch and makes the list readable in the order you do it. nextBreak[rank] is
    -- the first cap above that rank, so a craft that jumps over one (three skill points from 74 to 77)
    -- still ends its run there.
    local breaksAt = opts.breaks or {}
    local nextBreak = {}
    do
        local caps = {}
        for rank in pairs(opts.breaks or {}) do caps[#caps + 1] = rank end
        table.sort(caps)
        local i = 1
        for rank = 0, to do
            while caps[i] and caps[i] <= rank do i = i + 1 end
            nextBreak[rank] = caps[i]
        end
    end
    local T = { cands = cands, bySpell = bySpell, makers = makers, makerInfo = makerInfo, ctx = ctx,
                f = f, best = best, bestStep = bestStep, fb = fb, nextBreak = nextBreak, breaksAt = breaksAt,
                fast = fast, pricesUnknown = pricesUnknown, low = to }
    -- The table from as far down as it already goes to rank `downTo`. Returns the rank where nothing can
    -- raise skill with what we know, when there is one at or above `downTo` (the table stops there).
    function T.extend(downTo, yield)
        if T.gapAt then return T.gapAt >= downTo and T.gapAt or nil end
        for rank = T.low - 1, downTo, -1 do
            if yield then
                sinceYield = sinceYield + 1
                if sinceYield >= YIELD_EVERY then
                    sinceYield = 0
                    yield()
                end
            end
            while last > 0 and cands[last].first > rank do last = last - 1 end
            local row, b, bs = {}, huge, huge
            local usedFallback = false
            for pass = 1, 2 do
                local fallback = pass == 2
                for ci = 1, last do
                    local c = cands[ci]
                    -- (most of the list is grey by the upper ranks: passed over here, not asked)
                    local sc, forSwitch
                    if rank < c.grey then sc, forSwitch = stepCost(c, rank, fallback) end
                    if sc then
                        local cap = nextBreak[rank]
                        local nxt = min(rank + c.ups, cap or to, to)
                        local tail
                        if nxt >= to then
                            tail = 0
                        else
                            -- at a cap the run is over, whatever continuing would have cost
                            local stay = not (cap and nxt >= cap) and f[nxt] and f[nxt][ci]
                            local switch = best[nxt] + SWITCH_PENALTY * bestStep[nxt]
                            tail = (stay and stay < switch) and stay or switch
                        end
                        local v = sc + tail
                        row[ci] = v
                        -- starting on a recipe you have to buy costs the recipe, once
                        local entry = v + ((not fast and c.once) or 0)
                        if entry < b then b = entry end
                        -- (the cheapest step here as a switch counts it: see SWITCH_TIME)
                        forSwitch = forSwitch or sc
                        if forSwitch < bs then bs = forSwitch end
                    end
                end
                if b < huge then usedFallback = fallback break end
            end
            if b == huge then
                -- nothing can raise skill at this rank with what we know: the table stops here
                T.gapAt = rank
                return rank
            end
            f[rank], best[rank], bestStep[rank], fb[rank] = row, b, bs, usedFallback
            T.low = rank
        end
    end
    return T
end

function Solver.SolveOnce(prof, opts)
    local data = SW.Data.professions[prof]
    if not data then return nil end
    local from, to = opts.from or 1, opts.to or 300
    local memo = opts.memo                     -- set when Solver.Solve plans the pieces (ONE SOLVE)
    local price = PricerFor(prof, opts)
    local have                                 -- what in the bags counts as paid for (BOUGHT FOR THE ROUTE)
    if memo and memo.haveSet then
        have = memo.have
    else
        have = Uncommitted(prof, opts)
        if memo then memo.have, memo.haveSet = have, true end
    end
    -- the candidates and the table: this Solve's own if it has one for this piece (THE TABLE IS KEPT)
    local T, key
    if memo and not (have and next(have)) then
        key = ("table|%s|%s|%s|%s|%s"):format(tostring(to), tostring(opts.mode), opts.madeSig or "",
            opts.knownSig or "", opts.ownedSig or "")
        T = memo[key]
    end
    if not T then
        T = BuildTable(prof, opts, data, from, to, price, have)
        if key then memo[key] = T end
    end
    local gapAt = T.extend(from, opts.yield)
    if gapAt then
        -- nothing can raise skill at that rank with what we know: plan up to the gap instead
        local res = Solver.SolveOnce(prof, setmetatable({ to = gapAt }, { __index = opts }))
        if res and not res.gapAt then
            res.gapAt, res.gapOptions = gapAt, Solver.GapOptions(prof, gapAt, opts, price)
        end
        return res
    end
    local cands, bySpell, makers, makerInfo, ctx = T.cands, T.bySpell, T.makers, T.makerInfo, T.ctx
    local f, best, bestStep, fb, nextBreak, breaksAt = T.f, T.best, T.bestStep, T.fb, T.nextBreak, T.breaksAt
    local fast, pricesUnknown = T.fast, T.pricesUnknown

    -- walk the table forward and collapse consecutive ranks on the same recipe into steps
    local steps, total, cost = {}, 0, 0
    local rank, cur = from, nil
    while rank < to do
        local row = f[rank]
        local pick
        if cur and row[cur] and row[cur] <= best[rank] + SWITCH_PENALTY * bestStep[rank] then
            pick = cur
        else
            -- in the candidates' own order (not pairs(): that is no order at all), so of two that cost
            -- exactly the same the first in the list wins, on every machine
            local bv = huge
            for ci = 1, #cands do
                local v = row[ci]
                if v then
                    local e = v + ((not fast and cands[ci].once) or 0)   -- same rule as above
                    if e < bv then bv, pick = e, ci end
                end
            end
        end
        local c = cands[pick]
        local r = c.r
        local ups = c.ups
        local avg, spread, fewest = Solver.PointCrafts(c.yellow, c.grey, ups, c.make, rank)
        local step = steps[#steps]
        if pick ~= cur or not step or breaksAt[rank] then
            local learn, est = Solver.LearnRank(r, opts, fb[rank])
            step = { from = rank, to = rank, spell = r[F_SPELL], item = r[F_ITEM], qty = r[F_QTY], ups = ups,
                     yellow = c.yellow, grey = c.grey, source = r[F_SRC], recipeItem = r[F_RITEM],
                     station = r[F_STATION], learn = learn, learnEstimated = est, vendorOnly = c.vendorOnly,
                     haveMats = c.haveMats,
                     attempts = 0, variance = 0, events = 0, costEach = c.cost, tools = r[F_TOOLS],
                     alts = c.alts, chosenByPlayer = c.chosenByPlayer,
                     -- making its own intermediates: which, and the row with them made from scratch
                     make = c.make, row = c.make and r or nil, direct = c.direct,
                     -- where the recipe comes from, and what it costs if you buy it
                     buyRecipe = c.once and { item = r[F_RITEM], cost = c.once, src = c.onceSrc } or nil }
            steps[#steps + 1] = step
        end
        step.attempts = step.attempts + avg
        step.variance = step.variance + spread
        -- the fewest crafts these points can take: one each, or fewer when its bolts are points too.
        -- Counting one each made "Linen Cloak 1-20, make your bolts" 19 cloaks instead of 10.
        step.events = step.events + fewest
        rank = min(rank + ups, nextBreak[rank] or to, to)
        step.to = rank
        cur = pick
    end

    -- Tools: before the first step that needs one the player doesn't have, add "make/buy this first".
    local planned = {}
    for id in pairs(ctx.owned) do planned[id] = true end
    local plannedCtx = { owned = planned, makers = makers, opts = opts }
    local function addTool(list, cat, atRank, depth)
        depth = depth or 0
        if hasTool(cat, planned) or depth > 3 then return end
        local how = toolHow(cat, atRank, plannedCtx)
        if type(how) ~= "table" then return end
        if how.maker then
            for _, sub in ipairs(how.maker[F_TOOLS] or {}) do addTool(list, sub, atRank, depth + 1) end
            local mr = how.maker
            local learn, est = Solver.LearnRank(mr, opts)
            local tc = bySpell[mr[F_SPELL]]
            list[#list + 1] = { tool = true, category = cat, item = how.id, spell = mr[F_SPELL], qty = mr[F_QTY],
                                source = mr[F_SRC], learn = learn, learnEstimated = est,
                                yellow = mr[F_YELLOW], grey = mr[F_GREY],
                                mats = matsOf(mr, 1, price), cost = tc and tc.cost or (craftCost(mr, price)) }
            planned[how.id] = true
        else
            list[#list + 1] = { tool = true, buy = true, category = cat, item = how.buy, cost = how.price, mats = {} }
            planned[how.buy] = true
        end
    end

    local costKnown = true
    -- Station crafts come from the raw rows, not from bySpell: they are made from plans, so they
    -- are not usable candidates and never entered it. Looking there found nothing, which is how
    -- the route came to use 74 Spinning Wheel recipes without ever naming a Spinning Wheel.
    local stationOf, stationRow = {}, {}
    for st, made in pairs(SW.STATION_CRAFT or {}) do stationOf[made[1]] = st end
    for _, r in ipairs(data[2]) do
        local st = stationOf[r[F_SPELL]]
        if st then stationRow[st] = r end
    end
    local builtStation = {}
    local boughtRecipe = {}   -- recipes already put on the list
    for _, s in ipairs(steps) do
        -- the EXPECTED crafts (z = 0), whatever the luck setting: the route is planned on them - what is
        -- made first, how many, where that step ends - and only then counted for luck (Solver.ListLuck).
        -- Planned on the padded counts of "bad" luck, the make-first steps ended elsewhere and the route
        -- had other steps than on "average", which the setting promises it never does.
        s.crafts = Solver.LuckCrafts(s.attempts, s.variance, s.events, 0)
        s.cost = s.costEach and s.crafts * s.costEach or nil
        s.mats = matsOf(s.row or bySpell[s.spell].r, s.crafts, price)
        for _, m in ipairs(s.mats) do m.count = Solver.MatCount(s, m.id, m.per, s.crafts) end
        -- "you have the mats" means enough for this step's own crafts, not for every rank it could carry
        s.haveMats = #s.mats > 0 or nil
        for _, m in ipairs(s.mats) do
            if OwnedShare(opts.haveMats, m.id, m.per, s.crafts) < 1 then s.haveMats = nil break end
        end
        s.prereqs = {}
        -- buy the recipe before the first step that uses it
        if s.buyRecipe and not boughtRecipe[s.spell] then
            boughtRecipe[s.spell] = true
            s.prereqs[#s.prereqs + 1] = { recipe = true, buy = true, prof = prof, spell = s.spell,
                                          item = s.buyRecipe.item, cost = s.buyRecipe.cost,
                                          priceSource = s.buyRecipe.src, mats = {} }
        end
        for _, cat in ipairs(s.tools or {}) do addTool(s.prereqs, cat, s.from) end
        -- The station a step needs, once, before the first step that needs it. Without this the
        -- Tailoring route reached 300 through 74 Spinning Wheel crafts and never mentioned a wheel.
        local mr = s.station and stationRow[s.station]
        if mr and not builtStation[s.station] then
            builtStation[s.station] = true
            local learn, est = Solver.LearnRank(mr, opts)
            s.prereqs[#s.prereqs + 1] = { station = s.station, item = mr[F_ITEM], spell = mr[F_SPELL],
                                          qty = mr[F_QTY], source = mr[F_SRC], learn = learn,
                                          learnEstimated = est, yellow = mr[F_YELLOW], grey = mr[F_GREY],
                                          mats = matsOf(mr, 1, price), cost = craftCost(mr, price) }
        end
        total = total + s.crafts
        if s.cost then cost = cost + s.cost else costKnown = false end
        for _, t in ipairs(s.prereqs) do cost = cost + (t.cost or 0) end
    end
    -- `cost` covers only what we could price; pricesUnknown says the rest exists and was not invented.
    -- pricedTo: where the first step that needs an unpriced material starts (a last resort, see A RECIPE
    -- WE CANNOT PRICE), for the page to say out loud; nil when there were no auction prices at all.
    local unpricedFrom
    for _, s in ipairs(steps) do
        if not s.cost then unpricedFrom = s.from break end
    end
    local staticWeight = 0
    for _, s in ipairs(steps) do
        staticWeight = staticWeight + s.crafts * (Solver.StaticWeight(s.row or bySpell[s.spell].r))
    end
    return { steps = steps, crafts = total, weight = staticWeight, makers = makerInfo, toolMakers = makers,
             cost = costKnown and cost or nil, knownCost = cost,
             pricesUnknown = pricesUnknown or not costKnown, from = from, to = to, mode = opts.mode,
             pricedTo = not fast and (unpricedFrom or to) or nil }
end

-- ---------------------------------------------------------------------------
-- MAKE THEM FIRST. The table plans a recipe that needs a bolt as "make its bolt on the way", one shirt
-- at a time. Nobody plays it so: you make every bolt the route will use while bolts still give skill,
-- then the shirts, belts and bags that use them - and the plan has to say so, with the cloth for all
-- of them on the list, or the materials are wrong. So the route is walked: at the first rank where an
-- intermediate the rest of the route uses (made on the way, or bought) can be learned, still gives
-- skill, and making them there costs less than the crafts it replaces, a step makes all of them - less
-- what the player has - and the rest is planned again from the skill that leaves, with those ready
-- made (opts.madeFirst). A rank inside a step splits it: the step is planned again up to there.
-- Intermediates that give no skill by then stay "made on the way" (or bought).
-- THE STEP ENDS WHERE ITS CRAFTS REACH. How many to make depends on where the rest starts, and where
-- the rest starts on how many are made: 43 Dense Blasting Powder reach 260, the rest from 260 uses 15,
-- 15 reach 254, the rest from 254 uses 39 (Dense Dynamite, which eats them) - round and round. Until
-- 1.5.4 that was tried three times and then the last count was put on an earlier pass's ranks:
-- "240-260 Dense Blasting Powder x15", twenty points from fifteen crafts, six of which nobody made.
-- Now the step's end is searched for (see SolveMadeFirst): the lowest rank where what the rest uses
-- from there does not carry the skill past it. The step makes what the rest uses and never fewer
-- crafts than its own points take on average; any made beyond the route's need are for skill
-- (madeFor.extra, as when a run for skill is joined to it). No step claims points its crafts do not give.
-- ---------------------------------------------------------------------------
local MAKE_FIRST_PASSES = 3      -- straight tries at "make what the rest uses" before the search

-- How many of `item` steps i..n use: made on the way (make) or as a material.
local function Demand(steps, i, item)
    local n = 0
    for k = i, #steps do
        local s = steps[k]
        for _, m in ipairs(s.make or {}) do
            if m.item == item then n = n + ceil(s.crafts * m.per - 1e-6) * (m.qty or 1) end
        end
        for _, m in ipairs(s.mats or {}) do
            if m.id == item then n = n + (m.count or 0) end
        end
    end
    return n
end

-- The rank a step from `rank` may not run past: the next trainer visit, or the target.
local function NextCap(opts, rank, to)
    local cap = to
    for b in pairs(opts.breaks or {}) do
        if b > rank and b < cap then cap = b end
    end
    return cap
end

-- The crafts an intermediate's points take from `rank`, on average: reach[k] for its first k points,
-- as far as it gives any (not past `cap`, not past its grey), and at[k], the rank those reach.
-- The same sum a skill step counts its crafts by (Solver.PointCrafts), so a make-first step and a
-- skill step of one recipe over the same ranks take the same crafts.
local function ReachTable(info, rank, cap)
    local reach, at = { [0] = 0 }, { [0] = rank }
    local ups, r, k = info.ups or 1, rank, 0
    while r < cap do
        local avg = Solver.PointCrafts(info.yellow, info.grey, ups, nil, r)
        if not avg then break end
        k, r = k + 1, min(r + ups, cap)
        reach[k], at[k] = reach[k - 1] + avg, r
    end
    return reach, at
end

-- How many points `crafts` crafts are expected to give: the most whose crafts they cover.
local function Reached(reach, crafts)
    local k = 0
    while reach[k + 1] and reach[k + 1] <= crafts + 1e-6 do k = k + 1 end
    return k
end

-- A make-first step's crafts at luck `z` (0: the expected ones): every one the rest of the route uses
-- less what you hold (madeFor.need, madeFor.have) - or what its own points take, when that is more.
-- Those beyond the route's need are made for skill and sold: madeFor.extra, in units, nil when none
-- (Plan.CraftsLeft counts both down; Plan.StepProfit sells them).
local function CountMadeFirst(s, z)
    local mf = s.madeFor
    local qty = max(1, s.qty or 1)
    local forRoute = ceil(max(0, mf.need - (mf.have or 0)) / qty - 1e-6)
    local forSkill = Solver.LuckCrafts(s.attempts or 0, s.variance, s.events, z or 0)
    s.crafts = max(forRoute, forSkill)
    mf.extra = s.crafts > forRoute and (s.crafts - forRoute) * qty or nil
    for _, m in ipairs(s.mats or {}) do m.count = m.per * s.crafts end
    if s.costEach then s.cost = s.costEach * s.crafts end
end

-- The step that makes `need` of an intermediate (`have` of them already owned) over the skill from
-- `rank` to `to`: its crafts (CountMadeFirst), its materials and their cost. What its points take is
-- counted like any step's (attempts, variance, events), so luck can raise it like any step.
local function MakeFirstStep(info, need, have, rank, to, price)
    local ups = info.ups or 1
    local attempts, variance, events, r = 0, 0, 0, rank
    while r < to do
        local avg, spread, fewest = Solver.PointCrafts(info.yellow, info.grey, ups, nil, r)
        if not avg then break end
        attempts, variance, events = attempts + avg, variance + spread, events + fewest
        r = r + ups
    end
    local row = info.row
    local mats = matsOf(row, 0, price)
    local each, known = 0, true
    for _, m in ipairs(mats) do
        if m.unit and m.priceSource ~= "unknown" then each = each + m.per * m.unit else known = false end
    end
    local st = {
        from = rank, to = to, spell = info.spell, item = row[F_ITEM], qty = info.qty,
        crafts = 0, yellow = info.yellow, grey = info.grey, ups = info.ups,
        learn = info.learn, learnEstimated = info.learnEst, source = row[F_SRC], recipeItem = row[F_RITEM],
        station = row[F_STATION] ~= 0 and row[F_STATION] or nil, tools = row[F_TOOLS], mats = mats,
        costEach = known and each or nil, prereqs = {},
        attempts = attempts, variance = variance, events = events,
        -- every one the rest of the route uses, counting what you have (Plan.CraftsLeft counts down
        -- from it as they reach your bags), and the steps that use them
        madeFor = { need = need, users = {}, have = have },
    }
    CountMadeFirst(st, 0)
    return st
end

-- THE TOOLS A MAKE-FIRST STEP NEEDS. The table lists a tool before the first of its own steps that needs
-- it (SolveOnce); a make-first step is put in afterwards, and nothing listed what it needs: "110-116
-- Gold Power Core" without the Arclight Spanner and hammer it takes - named only at a later step, or
-- never. Now the step asks for them itself: one a later step already lists moves up to here, any other
-- is made or bought here, as the table would have had it. `owned` is what the player has by then.
local function ToolsFirst(step, rest, owned, makers, opts, price)
    local planned = {}
    for id, v in pairs(owned or {}) do planned[id] = v end
    local ctx = { owned = planned, makers = makers or {}, opts = opts }
    local function add(cat, depth)
        if hasTool(cat, planned) or depth > 3 then return end
        for _, s in ipairs(rest) do
            for j, t in ipairs(s.prereqs or {}) do
                if t.tool and t.item and hasTool(cat, { [t.item] = true }) then
                    table.remove(s.prereqs, j)
                    step.prereqs[#step.prereqs + 1] = t
                    planned[t.item] = true
                    return
                end
            end
        end
        local how = toolHow(cat, step.from, ctx)
        if type(how) ~= "table" then return end
        if how.maker then
            local mr = how.maker
            for _, sub in ipairs(mr[F_TOOLS] or {}) do add(sub, depth + 1) end
            local learn, est = Solver.LearnRank(mr, opts)
            step.prereqs[#step.prereqs + 1] = { tool = true, category = cat, item = how.id, spell = mr[F_SPELL],
                qty = mr[F_QTY], source = mr[F_SRC], learn = learn, learnEstimated = est,
                yellow = mr[F_YELLOW], grey = mr[F_GREY], mats = matsOf(mr, 1, price), cost = (craftCost(mr, price)) }
            planned[how.id] = true
        else
            step.prereqs[#step.prereqs + 1] = { tool = true, buy = true, category = cat, item = how.buy,
                                                cost = how.price, mats = {} }
            planned[how.buy] = true
        end
    end
    for _, cat in ipairs(step.tools or {}) do add(cat, 0) end
end

-- The rest of the route takes them ready made: on each step's list, so its counts stay right, but not
-- to buy and not costed twice - the step that makes them carries their materials (and is charged for
-- them less what the steps that use them earn over their own: see WHAT A MAKE-FIRST STEP COSTS).
local function UseMade(steps, item, makeStep)
    for _, s in ipairs(steps) do
        for _, m in ipairs(s.mats or {}) do
            if m.id == item and m.priceSource ~= "made" then
                local was = (m.unit or 0) * (m.count or 0)
                m.unit, m.full, m.priceSource, m.craftsEach = 0, 0, "made", nil
                if s.cost then s.cost = max(0, s.cost - was) end
                if s.cost and s.crafts > 0 then s.costEach = s.cost / s.crafts end
                if makeStep then makeStep.madeFor.users[#makeStep.madeFor.users + 1] = s end
            end
        end
    end
end

-- What `steps` really spend on the skill from rank a to rank b: materials less what a vendor pays for the
-- products, each step's share by its ranks. Not the step's planning cost, which never goes under nothing
-- (see ONE ROUTE): here a profit is a profit, and giving it up costs. nil when a material has no price.
-- Also returns the crafts they take there, intermediates made on the way included (for CRAFT_TIME).
local function NetOver(steps, a, b, price)
    local sum, casts = 0, 0
    for _, s in ipairs(steps) do
        local lo, hi = max(a, s.from), min(b, s.to)
        if hi > lo and s.to > s.from then
            local each, perCraft = 0, 1
            for _, m in ipairs(s.mats or {}) do
                if not m.unit or m.priceSource == "unknown" then return nil end
                each = each + m.per * m.unit
                if m.priceSource == "craft" then perCraft = perCraft + m.per * (select(3, price(m.id)) or 0) end
            end
            for _, m in ipairs(s.make or {}) do perCraft = perCraft + m.per end
            local facts = not s.madeFor and s.item and s.item > 0 and itemFacts(s.item)
            if facts and not facts[4] then each = each - facts[2] * max(1, s.qty or 1) end
            local share = s.crafts * (hi - lo) / (s.to - s.from)
            sum, casts = sum + share * each, casts + share * perCraft
        end
    end
    return sum, casts
end

-- Whether to make an intermediate up front from `rank`: when making them all there costs less than the
-- crafts they replace. Making them costs their materials less what the route would pay for them anyway
-- (bought, or made on the way) - a little more where the auction house sells them for less than their
-- cloth (Bolt of Mageweave: 28s 49c, five Mageweave Cloth 29s 50c). The skill they give is skill the
-- route does not pay for with other crafts (Small Silk Packs) - unless those crafts sell to a vendor at a
-- profit, and then making bolts in their place loses it.
-- Time counts too (CRAFT_TIME), as it does in the table: bolts the route would buy are crafts it would
-- not otherwise make, and 244 Linen bolts made to save a few copper on the auction house is not cheaper.
-- Bolts it would make anyway (on the way) cost no extra crafts when made first instead.
-- The fewest-crafts stretch (no prices) counts crafts, not gold: there, made first when made is the
-- cheaper way to have them.
local function PaysToMakeFirst(opts, steps, info, item, need, have, rank, cap, price)
    local unit, src = price(item)
    if opts.mode == "fast" then return src == "craft" end
    if not unit then return false end
    -- the step as it would be: all of them, ending where that many crafts are expected to reach
    local crafts = ceil(max(0, need - have) / info.qty - 1e-6)
    if crafts == 0 then return false end
    local reach, at = ReachTable(info, rank, cap)
    local st = MakeFirstStep(info, need, have, rank, at[Reached(reach, crafts)], price)
    if not st.cost then return false end
    local saved, replaced = NetOver(steps, rank, st.to, price)
    if saved == nil then return false end
    local extraCrafts = src == "craft" and 0 or st.crafts
    local spend = st.cost - st.crafts * info.qty * unit + CRAFT_TIME * extraCrafts
    local save = saved + CRAFT_TIME * replaced
    -- STABLE: the last route's choice stands unless the other way is STICKY better
    local margin = STICKY * math.abs(save)
    if opts.previousMade and opts.previousMade[item] then return spend < save + margin end
    if opts.previousMade then return spend < save - margin end
    return spend < save
end

-- WHAT YOU HOLD IS USED. When the bags or bank hold the materials for an intermediate - the Linen Cloth
-- the last list told you to buy for its bolts - it is made from them, up front, whatever the auction
-- house asks for a ready-made one this hour. A Tailor at 1 bought the cloth for 122 bolts, prices moved
-- 3 copper a bolt, and the route dropped its make-bolts step and put 122 Bolts of Linen Cloth on the
-- list while the cloth sat in their bags: buying what the list said must never make the list change.
-- `held` (item -> count) is everything in the bags and bank. It decides when the last route made them
-- first (that is what the cloth was bought for), or when it covers at least half of what the route
-- needs. Not on a few looted while levelling: two Linen Cloth would add 134 crafts of bolts to a route
-- that buys them, and a route that flips on what drops is the same broken promise the other way round.
local function HeldCrafts(row, held, price)
    if not held then return 0 end
    local mats, crafts = row[F_MATS], nil
    for i = 1, #mats, 2 do
        local _, src = price(mats[i])
        if src ~= "vendor" then        -- a vendor material is no reason: anyone can fetch it
            local n = floor((held[mats[i]] or 0) / mats[i + 1])
            crafts = crafts and min(crafts, n) or n
        end
    end
    return crafts or 0
end

local function Holds(opts, info, item, need, have, held, price)
    local crafts = HeldCrafts(info.row, held, price)
    if crafts < 1 then return false end
    if opts.previousMade and opts.previousMade[item] then return true end
    return crafts * info.qty >= (need - have) / 2
end

-- ONE SOLVE, EACH PIECE ONCE. Planning the rest of the route after a make-first step asks for the same
-- piece again and again - the same skill range with the same things made first, recipes learned and
-- tools made by then: Tailoring planned 52 pieces for one route and Engineering 61, more than half of
-- them exact repeats, and that was nearly all of the half second each took. A piece is now planned once
-- per Solve and handed out as a copy (opts.memo, set by Solver.Solve; SolveRoute, CopyRoute): the route
-- is the same, the wait is not. What names a piece: from, to, and the three sets below (madeSig,
-- knownSig, ownedSig) - everything else in the options is the same for the whole Solve.
local function SetSig(set)
    local ids = {}
    for id in pairs(set) do ids[#ids + 1] = id end
    table.sort(ids)
    return table.concat(ids, ",")
end

-- Options for planning a piece of the route: the caller's, with `over` on top. Never a chain of them:
-- a piece's own settings are copied down, so reading an option costs the same however deep the
-- planning has gone (eleven deep, every `opts.known` of every recipe walked eleven tables).
local OVER = { "from", "to", "madeFirst", "madeSig", "known", "learned", "knownSig", "owned", "tools", "ownedSig" }
local function Child(opts, over)
    local top = opts.top
    if not top then return setmetatable(over, { __index = opts }) end
    for _, k in ipairs(OVER) do
        if over[k] == nil then over[k] = rawget(opts, k) end
    end
    return setmetatable(over, top.childMeta)
end

-- What the steps before `rest` leave the player with: their recipes learned, their tools made - put
-- into `over`, the options the rest is planned with. All that was learned and made on the way so far
-- is one set each (learned, tools) over what the character had when the route began (opts.baseKnown,
-- opts.owned), and each set has a name for the memo.
local function After(opts, steps, over)
    local learned, tools, owned = {}, {}, {}
    for spell in pairs(opts.learned or {}) do learned[spell] = true end
    for id in pairs(opts.tools or {}) do tools[id] = true end
    for id, v in pairs(opts.owned or {}) do owned[id] = v end
    for _, s in ipairs(steps) do
        learned[s.spell] = true
        for _, t in ipairs(s.prereqs or {}) do
            if t.item then owned[t.item], tools[t.item] = true, true end
        end
    end
    local base = opts.baseKnown
    if base == nil and not opts.top then base = opts.known end
    over.learned, over.tools, over.owned = learned, tools, owned
    over.known = setmetatable({}, { __index = function(_, spell)
        return learned[spell] or (base and base[spell]) or nil
    end })
    over.knownSig, over.ownedSig = SetSig(learned), SetSig(tools)
    return over
end

-- One recipe in two steps side by side, with no trainer visit between them, is one step. Re-planning
-- from the rank a make-first step opens at cuts a run in two ("56-60 Linen Belt", "60-75 Linen Belt"):
-- that is the planner's bookkeeping, not a change the player makes, and a stable route does not show it.
-- A step a make-first step feeds keeps being listed among its users under the merged step.
-- A make-first step and a run of the same recipe for skill right beside it are one step too: "1-26 Bolt
-- of Linen Cloth" for the belts, then "26-36 Bolt of Linen Cloth" again because bolts were still the
-- cheapest skill, read as the route repeating itself. Merged, the step makes the bolts the rest uses
-- (madeFor.need) and `madeFor.extra` more for skill, to sell (Plan.CraftsLeft, Plan.StepProfit).
local function MergeRuns(steps, breaks)
    local out, into = {}, {}
    for _, s in ipairs(steps) do
        local p = out[#out]
        if p and p.spell == s.spell and p.to == s.from and not (p.madeFor and s.madeFor)
           and not (breaks and breaks[s.from]) and (p.make == nil) == (s.make == nil) then
            local made = p.madeFor or s.madeFor
            -- what one craft of the make-first step's materials costs: its own figure, before the two
            -- are added up (the run for skill beside it is costed less what a vendor pays)
            local madeEach = made and ((p.madeFor and p.costEach) or (s.madeFor and s.costEach)) or nil
            p.to, p.crafts = s.to, p.crafts + s.crafts
            p.attempts = (p.attempts or 0) + (s.attempts or 0)
            p.variance = (p.variance or 0) + (s.variance or 0)
            p.events = (p.events or 0) + (s.events or 0)
            p.cost = p.cost and s.cost and p.cost + s.cost or nil
            if p.cost and p.crafts > 0 then p.costEach = p.cost / p.crafts end
            local at = {}
            for i, m in ipairs(p.mats or {}) do at[m.id] = i end
            for _, m in ipairs(s.mats or {}) do
                local i = at[m.id]
                if i then p.mats[i].count = (p.mats[i].count or 0) + (m.count or 0) else p.mats[#p.mats + 1] = m end
            end
            if made then
                -- one step now: the crafts the route uses, or those the whole stretch of skill takes
                -- when that is more (the rest are for skill) - counted afresh over the joined ranks,
                -- at what the make-first step's materials cost; what the ones made for skill sell for
                -- comes off when the route is charged (ChargeMadeFirst)
                p.madeFor = made
                p.costEach = madeEach
                CountMadeFirst(p, 0)
            end
            for _, t in ipairs(s.prereqs or {}) do p.prereqs[#p.prereqs + 1] = t end
            into[s] = p
        else
            out[#out + 1] = s
        end
    end
    if not next(into) then return steps end
    for _, s in ipairs(out) do
        local users = s.madeFor and s.madeFor.users
        if users then
            local seen, kept = {}, {}
            for _, u in ipairs(users) do
                u = into[u] or u
                if not seen[u] then seen[u], kept[#kept + 1] = true, u end
            end
            s.madeFor.users = kept
        end
    end
    return out
end

--- The route, with the intermediates made first (see MAKE THEM FIRST). Same arguments and result as
--- Solver.SolveOnce, the single solve it is built from. Recursive: the rest of the route after a
--- make-first step is planned the same way, so its own make-first steps are in place before this one
--- counts what the rest uses - the count is always against the route as it will be shown.
--- Runs of one recipe that the re-planning cut in two are joined again (MergeRuns), and the counts are
--- set for the whole shopping list (Solver.ListLuck).
local SolveMadeFirst

-- A route of its own to change: every step, its materials and what it needs first are copies, and a
-- make-first step's users point at the copies. (What planning never changes - the recipe's row, what it
-- makes on the way, its alternatives - is shared.)
local function CopyRoute(route)
    local out, steps, twin = {}, {}, {}
    for k, v in pairs(route) do out[k] = v end
    for i, s in ipairs(route.steps) do
        local c = {}
        for k, v in pairs(s) do c[k] = v end
        if s.mats then
            c.mats = {}
            for j, m in ipairs(s.mats) do
                local m2 = {}
                for k, v in pairs(m) do m2[k] = v end
                c.mats[j] = m2
            end
        end
        if s.prereqs then
            c.prereqs = {}
            for j, t in ipairs(s.prereqs) do c.prereqs[j] = t end
        end
        steps[i], twin[s] = c, c
    end
    for _, c in ipairs(steps) do
        local mf = c.madeFor
        if mf then
            local users = {}
            for j, u in ipairs(mf.users or {}) do users[j] = twin[u] or u end
            c.madeFor = { need = mf.need, have = mf.have, extra = mf.extra, users = users }
        end
    end
    out.steps = steps
    return out
end

-- one route, its runs joined: what the recursion below plans the pieces with - each piece once (see
-- ONE SOLVE, EACH PIECE ONCE): the memo keeps its own copy, since whoever asked goes on to change theirs
local function SolveRoute(prof, opts)
    local memo, key = opts.memo, nil
    if memo then
        key = ("%s|%s|%s|%s|%s|%s"):format(tostring(opts.from or 1), tostring(opts.to or 300), tostring(opts.mode),
            opts.madeSig or "", opts.knownSig or "", opts.ownedSig or "")
        local hit = memo[key]
        if hit then return CopyRoute(hit) end
    end
    local route = SolveMadeFirst(prof, opts)
    if route and route.steps then
        route.steps = MergeRuns(route.steps, opts.breaks)
        if memo then memo[key] = CopyRoute(route) end
    end
    return route
end

function Solver.Solve(prof, opts)
    -- the options of this one Solve: the caller's, with the memo on top (never written into theirs)
    local top = setmetatable({ memo = {}, baseKnown = opts.known }, { __index = opts })
    top.top, top.childMeta = top, { __index = top }
    local route = SolveRoute(prof, top)
    if route and route.steps then Solver.ListLuck(route, opts.yield) end
    return route
end

function SolveMadeFirst(prof, opts)
    local route = Solver.SolveOnce(prof, opts)
    if not (route and route.steps and route.makers) then return route end
    -- what you hold, counted in full: the bolts already made are not made again, whatever one is worth
    -- (haveMats leaves out anything over 1g a unit - right for what counts as paid for, wrong for this)
    local held = opts.held or opts.haveMats
    local to, have, steps, makers = opts.to or 300, held or {}, route.steps, route.makers
    local done = opts.madeFirst or {}
    local price = PricerFor(prof, opts)
    -- the first rank where an intermediate the rest uses can be learned and still gives skill - and
    -- making them all there pays (PaysToMakeFirst). That rank can fall inside a step: Bolt of Mageweave
    -- gives skill from 140 to 150 only, in the middle of "135-150 Small Silk Pack". Where it does not
    -- pay, it stays bought (or made on the way): without that test, 500 Rugged Leather were made from
    -- Thick, made from Heavy, from Medium, from Light - 408,000 Light Leather and 1,347 gold where the
    -- auction house had them for a fraction.
    -- what you hold decides for the whole route, once: tested step by step, 120 Linen Cloth were "not
    -- half" of the first step's bolts, so the route bought 111 bolts and only then made its own
    local keep = {}
    for item, info in pairs(makers) do
        local need = not done[item] and Demand(steps, 1, item) or 0
        if need > 0 and Holds(opts, info, item, need, have[item] or 0, held, price) then keep[item] = true end
    end
    local at, atRank, items = nil, nil, {}
    for k = 1, #steps do
        local s = steps[k]
        for item, info in pairs(makers) do
            local p = max(s.from, info.learn or 1)
            if not done[item] and p < s.to and (not atRank or p <= atRank)
               and Solver.Chance(info.yellow, info.grey, p) > 0 then
                local need = Demand(steps, k, item)
                local wanted = false
                if need <= 0 then
                    wanted = false
                elseif opts.locked and opts.previousMade then
                    wanted = opts.previousMade[item] == true     -- locked: what it made first, no more
                else
                    wanted = keep[item] or PaysToMakeFirst(opts, steps, info, item, need, have[item] or 0, p,
                                                           NextCap(opts, p, to), price)
                end
                if wanted then
                    if not atRank or p < atRank then atRank, items = p, {} end
                    items[#items + 1] = item
                end
            end
        end
        if atRank then at = k break end
    end
    if not at then return route end
    -- ONE AT A TIME: of several that open at the same rank, the one that goes grey first (then the
    -- lower item). The others are found again when the rest is planned from where this one's step
    -- ends, each with its own count against the route as it then stands - made in a row off one
    -- count, the second could open on a rank where it gave no skill at all and still claim a point.
    table.sort(items, function(a, b)
        if makers[a].grey ~= makers[b].grey then return makers[a].grey < makers[b].grey end
        return a < b
    end)
    local item = items[1]
    local info = makers[item]
    local out = {}
    for k = 1, at - 1 do out[#out + 1] = steps[k] end
    -- opening inside a step: that step runs to the rank, planned again
    local head
    if atRank > steps[at].from then
        head = SolveRoute(prof, Child(opts, After(opts, out, { from = steps[at].from, to = atRank })))
        if not head then return route end
        for _, s in ipairs(head.steps) do out[#out + 1] = s end
    end
    local madeFirst = {}
    for it in pairs(done) do madeFirst[it] = true end
    madeFirst[item] = true
    -- the options the rest is planned with, from rank a (to b, or the route's end)
    local after = After(opts, out, { madeFirst = madeFirst, madeSig = SetSig(madeFirst) })
    local function piece(a, b)
        local over = { from = a, to = b }
        for k, v in pairs(after) do over[k] = v end
        return Child(opts, over)
    end
    -- the rest from a rank, planned once per rank however many times the count is tried
    local cache = {}
    local function restFrom(r)
        if r >= to then return { steps = {}, makers = makers } end
        if cache[r] == nil then cache[r] = SolveRoute(prof, piece(r)) or false end
        return cache[r] or nil
    end
    -- WHERE THE STEP ENDS (see THE STEP ENDS WHERE ITS CRAFTS REACH). k points from here take reach[k]
    -- crafts on average and end at rank at[k]; uses(k) is how many crafts the rest, planned from
    -- there, takes of them. The end is right when making those does not carry the skill past it:
    -- Reached(reach, uses(k)) <= k. It is at the top (a trainer visit, or grey: no craft goes further)
    -- whatever the rest uses, and not below a rank whose own count would pass it, so the lowest such
    -- rank lies between the two and is found by halving - after the straight tries, which settle most
    -- routes at once: make what the rest uses, see where that reaches, plan the rest from there.
    local p, qty, mine = atRank, info.qty, have[item] or 0
    local reach, rankAt = ReachTable(info, p, NextCap(opts, p, to))
    local function uses(k)
        local rest = restFrom(rankAt[k])
        if not rest then return nil end
        local need = Demand(rest.steps, 1, item)
        return ceil(max(0, need - mine) / qty - 1e-6), need, rest
    end
    local lo, hi = -1, #reach
    local k = Reached(reach, ceil(max(0, Demand(steps, at, item) - mine) / qty - 1e-6))
    local settled = false
    for _ = 1, MAKE_FIRST_PASSES do
        local n = uses(k)
        if not n then return route end     -- could not plan the rest that way: keep the route as it was
        local k2 = Reached(reach, n)
        if k2 == k then settled = true break end
        if k2 > k then lo = max(lo, k) else hi = min(hi, k) end
        if k2 <= lo or k2 >= hi then break end
        k = k2
    end
    if not settled then
        while hi - lo > 1 do
            local mid = floor((lo + hi) / 2)
            local n = uses(mid)
            if not n then return route end
            if Reached(reach, n) <= mid then hi = mid else lo = mid end
        end
        k = hi
    end
    local crafts, need, rest = uses(k)
    -- a step needs a rank of its own to be on the route at all: one point, when there is one to make
    if crafts and crafts > 0 and k == 0 and reach[1] then
        k = 1
        crafts, need, rest = uses(k)
    end
    if not crafts then return route end
    local fills = {}
    if crafts > 0 and k > 0 then
        local step = MakeFirstStep(info, need, mine, p, rankAt[k], price)
        out[#out + 1] = step
        UseMade(rest.steps, item, step)
        ToolsFirst(step, rest.steps, after.owned, route.toolMakers, opts, price)
    elseif k > 0 then
        -- the rest needs none after all (it uses them only below this rank, or you hold them all):
        -- this skill is planned like any other, or those ranks would have no step at all
        local fill = SolveRoute(prof, piece(p, rankAt[k]))
        if not fill then return route end
        fills[#fills + 1] = fill
        for _, s in ipairs(fill.steps) do out[#out + 1] = s end
    end
    for _, s in ipairs(rest.steps) do out[#out + 1] = s end
    local total, cost, known = 0, 0, true
    for _, s in ipairs(out) do
        total = total + s.crafts
        if s.cost then cost = cost + s.cost else known = false end
        for _, t in ipairs(s.prereqs or {}) do cost = cost + (t.cost or 0) end
    end
    local unknown = route.pricesUnknown or rest.pricesUnknown or (head and head.pricesUnknown) or not known
    for _, fill in ipairs(fills) do unknown = unknown or fill.pricesUnknown end
    local gap = (head and head.gapAt and head) or (rest.gapAt and rest) or route
    return { steps = out, crafts = total, weight = route.weight, makers = makers,
             cost = not unknown and cost or nil, knownCost = cost, pricesUnknown = unknown,
             from = route.from, to = route.to, mode = route.mode,
             pricedTo = rest.pricedTo or route.pricedTo,
             gapAt = gap.gapAt, gapOptions = gap.gapOptions }
end

-- ---------------------------------------------------------------------------
-- THE WHOLE LIST. Luck used to be planned per step: each step got its expected crafts ("average"), and
-- each material on the list came to about what it is expected to take. Each, alone, ran short about a
-- third of the time - and a route needs ALL of its ten to seventeen materials. Followed craft by craft
-- with the real odds (2,000 runs a profession), the whole list ran short of something in 62-94% of full
-- routes (Tailoring 1-255: 94%, First Aid 89%, Blacksmithing 89%), which is what the user saw: four run
-- throughs, four times short. Not luck; the wrong question.
-- So the setting is about the list: "average" buys enough that the whole of it lasts the route in about
-- half of runs, "bad" in about nine in ten, "good" in about one in ten (LUCK_Q). One z for every step
-- of the route, the smallest that does it, and never under the old per-step z. The chance is the
-- product of each material's own (normal approximation of its usage, summed over the steps that use
-- it, through the intermediates made for them) - a lower bound, as running short of one material makes
-- running short of another sharing its steps more likely, never less - so the list lasts at least
-- that often. Which recipes the route picks does not change; only its counts.
-- HOW FAR z MAY GO (LuckCap). Until 1.5.4 it was searched up to eight standard deviations over the
-- setting, and when the list could not be made to last - a step short for a reason no count covers - it
-- ended there: every step of the route padded by eight or nine deviations (Engineering 597 crafts where
-- 401 are expected), the wanted odds still not reached, and nothing said so. Now z stops where no sound
-- route needs more: a count's unlucky end is at worst exponential (the crafts one point takes at a low
-- chance; sums of them are thinner), and such a count passes its mean by z deviations in at most
-- e^-(1+z) of runs. A list of M things that can run short - each material to buy, each make-first step
-- - lasts in q of runs when each lasts in 1 - (1-q)/M of them, which is z = ln(M / (1-q)) - 1: 2.4 for
-- "average" and fifteen materials, 4.0 for "bad". If the list does not last that often even there, z is
-- not the answer: the route says so (route.luckShort, with route.listOdds what it does reach) and pads
-- only as far as the setting asks for the runs a count can still save.
-- ---------------------------------------------------------------------------
local function LuckCap(steps, lo, want)
    local seen, n = {}, 0
    for _, s in ipairs(steps) do
        if s.madeFor then n = n + 1 end
        for _, m in ipairs(s.mats or {}) do
            if m.priceSource ~= "made" and not seen[m.id] then seen[m.id], n = true, n + 1 end
        end
    end
    return max(lo, math.log(max(1, n) / (1 - want)) - 1)
end

-- WHAT A MAKE-FIRST STEP COSTS. Its materials are bought once, by it; the steps that use what it makes
-- list those as made, at nothing. But a craft costs its materials less what a vendor pays for it, never
-- under nothing (ONE ROUTE) - and a shirt that sold for more than its thread set the rest against its
-- bolt while it made that bolt on the way, and could not once the bolts were another step's: the bolts
-- were charged in full there and the shirt's sale beyond its thread was thrown away. So making first
-- RAISED what the route said it cost (Tailoring 187.6g to 212.8g) while what was really spent fell
-- (187.6g to 182.1g). Now the step that makes them is charged its materials less what its users' sales
-- leave over their own materials - never more than the made units a user took are worth, and each
-- user's surplus only once - and less what a vendor pays for those made beyond the route's need, for
-- skill. The same sum as if each user made its own; still never a gain.
local function Surplus(u)
    if u.madeFor then return 0 end          -- (a make-first step's own are used, not sold)
    local facts = u.item and u.item > 0 and itemFacts(u.item)
    if not (facts and not facts[4]) then return 0 end
    local own = 0
    for _, m in ipairs(u.mats or {}) do
        if m.priceSource ~= "made" then
            if not m.unit then return 0 end
            own = own + (m.count or 0) * m.unit
        end
    end
    return max(0, u.crafts * (u.qty or 1) * facts[2] - own)
end

local function ChargeMadeFirst(steps)
    local spare                 -- user step -> what its sales leave over its own materials, not yet used
    for i, s in ipairs(steps) do
        local mf = s.madeFor
        if mf and s.costEach then
            spare = spare or {}
            local each = s.costEach / max(1, s.qty or 1)        -- what one of them costs to make
            local facts = s.item and s.item > 0 and itemFacts(s.item)
            local sell = facts and not facts[4] and facts[2] or 0
            local credit = (mf.extra or 0) * min(each, sell)
            for k = i + 1, #steps do
                local u = steps[k]
                for _, m in ipairs(u.mats or {}) do
                    if m.id == s.item and m.priceSource == "made" and (m.count or 0) > 0 then
                        local left = spare[u]
                        if left == nil then left = Surplus(u) end
                        local take = min(left, m.count * each)
                        spare[u] = left - take
                        credit = credit + take
                    end
                end
            end
            s.cost = max(0, s.costEach * s.crafts - credit)
        end
    end
end

-- A route's totals with the counts as they stand: its crafts; its casts - every craft, with the
-- intermediates made on the way or cheapest made, and the tools and stations made first; what the plan
-- reckons it costs (the steps and what they need first; a craft that pays for itself free, never a gain)
-- and whether every step could be priced; and what is really spent - the list at its prices, less what
-- a vendor pays for everything made and not used.
local function Totals(steps)
    local crafts, casts, cost, known, spent = 0, 0, 0, true, 0
    for _, s in ipairs(steps) do
        crafts, casts = crafts + s.crafts, casts + s.crafts
        for _, m in ipairs(s.make or {}) do casts = casts + ceil(s.crafts * m.per - 1e-6) end
        for _, m in ipairs(s.mats or {}) do
            if m.craftsEach then casts = casts + ceil((m.count or 0) * m.craftsEach - 1e-6) end
            if m.priceSource ~= "made" then spent = spent + (m.count or 0) * (m.unit or 0) end
        end
        if s.cost then cost = cost + s.cost else known = false end
        local facts = s.item and s.item > 0 and itemFacts(s.item)
        if facts and not facts[4] then
            local sold = s.madeFor and (s.madeFor.extra or 0) or s.crafts * (s.qty or 1)
            spent = spent - sold * facts[2]
        end
        for _, t in ipairs(s.prereqs or {}) do
            cost, spent = cost + (t.cost or 0), spent + (t.cost or 0)
            if t.spell and not t.buy then casts = casts + 1 end
        end
    end
    return crafts, casts, cost, known, spent
end

-- Every count of the route at `z`: the skill steps' crafts, what each make-first step makes for the
-- steps after it (less what you hold), and each step's materials and cost.
local function Recount(steps, z)
    for _, s in ipairs(steps) do
        if not s.madeFor and s.attempts then s.crafts = Solver.LuckCrafts(s.attempts, s.variance, s.events, z) end
        s.luckZ = z
        if not s.madeFor then
            for _, m in ipairs(s.mats or {}) do m.count = Solver.MatCount(s, m.id, m.per, s.crafts) end
        end
    end
    -- from the end: a make-first step makes for the steps after it - and never fewer than its own
    -- points take at this z (CountMadeFirst), so it can be raised like any step
    for i = #steps, 1, -1 do
        local s = steps[i]
        local mf = s.madeFor
        if mf then
            mf.need = Demand(steps, i + 1, s.item)
            CountMadeFirst(s, z)
        end
        if s.costEach then s.cost = s.costEach * s.crafts end
    end
    ChargeMadeFirst(steps)
end

-- What each material really takes over the route, in LIST_RUNS runs of it with the real odds. A step's
-- crafts are a sum of tosses, one for each of its points that is not sure (Solver.Chance). The normal
-- approximation of that sum was tried first and is too kind to the unlucky end: with it, "bad" ran
-- short in 25-36% of Tailoring, Blacksmithing and Leatherworking runs where it promises one in ten.
-- So how often a step takes 20 crafts, 21, 22 ... is worked out exactly (StepRuns), cut into LIST_RUNS
-- equal shares from luckiest to unluckiest, and each run takes one share of every step - in an order
-- of its own for each step, shuffled with a fixed seed, so a route always gets the same answer and only
-- what is planned varies with z. Until 1.5.4 every run tossed every point: 120,000 logarithms a route,
-- 20 ms of every plan, and a step's unlucky end was whatever 400 tosses happened to hit.
-- A MAKE-FIRST STEP IS MADE UNTIL ITS RANK, like any step: the guide stays on it while the skill is under
-- its `to` (Plan.StepIndex goes by skill, Plan.CraftsLeft never says none left), so a run makes what the
-- steps after it use in that run, or the crafts its own points take in that run, whichever is more - the
-- two counts CountMadeFirst plans it by, so z can raise it like any step. Until 1.5.4 a run tossed its
-- planned crafts once, and where they fell short of the rank the NEXT step started lower and crafted
-- more: a shortfall no count of the step itself could cover, since the runs were drawn before any count
-- was raised. Half the runs of "5-75 Rough Grinding Stone" ended short that way whatever z was, and one
-- route-wide z ran to 5 (Engineering) and 9 (Leatherworking on "bad") trying.
local LIST_RUNS = 400
local LIST_GUARD = 100000       -- crafts in one step: never reached (a point's chance is 1 in 100 at worst)

-- The crafts step `s` takes in each of the LIST_RUNS runs: n[1 .. LIST_RUNS]. rnd(k) draws 1 .. k.
local function StepRuns(s, rnd)
    local R = LIST_RUNS
    -- its points: those that take a set number of crafts (orange, or more than a point a craft with its
    -- intermediates), and those that are a toss each, won with chance q
    local fixed, q, J = 0, {}, 0
    local ups, rank = s.ups or 1, s.from
    while rank < s.to do
        local mean, var = Solver.PointCrafts(s.yellow, s.grey, ups, s.make, rank)
        if mean then                                -- (grey there: no crafts make it a point)
            if var <= 1e-9 or mean <= 1 then
                fixed = fixed + mean
            else
                J = J + 1
                q[J] = 1 / mean
            end
        end
        rank = rank + ups
    end
    local n, least = {}, s.events or 0
    if J == 0 then
        local v = max(least, fixed)
        for k = 1, R do n[k] = v end
        return n
    end
    -- craft by craft, the chance that all J are won by now (`sure`): a[i] is the chance of i wins so
    -- far. The k-th share, from the luckiest, is the count at which `sure` passes (k - 0.5) / R.
    local a = { [0] = 1 }
    for i = 1, J - 1 do a[i] = 0 end
    local top, t, sure, filled = 0, 0, 0, 0
    while filled < R do
        t = t + 1
        sure = sure + a[J - 1] * q[J]
        for i = (top < J - 1) and top + 1 or J - 1, 1, -1 do
            a[i] = a[i] * (1 - q[i + 1]) + a[i - 1] * q[i]
        end
        a[0] = a[0] * (1 - q[1])
        if top < J - 1 then top = top + 1 end
        while filled < R and ((filled + 0.5) / R <= sure or t >= LIST_GUARD) do
            filled = filled + 1
            n[filled] = t
        end
    end
    -- which run gets which share: shuffled, so one step's luck says nothing of another's
    for k = R, 2, -1 do
        local j = rnd(k)
        n[k], n[j] = n[j], n[k]
    end
    for k = 1, R do
        local v = fixed + n[k]
        n[k] = v > least and v or least
    end
    return n
end

-- What the runs take of each material to buy: a list of { id, runs = { units in run 1, 2, ... } }.
local function SampleRuns(steps, yield)
    local seed = 20261128
    local function rnd(k)               -- Park and Miller's generator: every product is exact in a double
        seed = (seed * 16807) % 2147483647
        return 1 + seed % k
    end
    local R = LIST_RUNS
    local use, made = {}, {}            -- item -> units per run: to buy, and taken ready made
    local function add(s, n)
        for _, m in ipairs(s.mats or {}) do
            local t = m.priceSource == "made" and made or use
            local u, per = t[m.id], m.per or 0
            if not u then
                u = {}
                for k = 1, R do u[k] = 0 end
                t[m.id] = u
            end
            for k = 1, R do u[k] = u[k] + per * n[k] end
        end
    end
    local own = {}
    for i, s in ipairs(steps) do
        if s.attempts then
            if yield then yield() end
            local n = StepRuns(s, rnd)
            -- a make-first step: the crafts its own points take; what the route uses comes below
            if s.madeFor then own[i] = n else add(s, n) end
        end
    end
    -- from the end, as Recount does: a make-first step makes for the steps after it
    for i = #steps, 1, -1 do
        local s = steps[i]
        local mf = s.madeFor
        if mf then
            local qty, have = max(1, s.qty or 1), mf.have or 0
            local mine, need, n = own[i], made[s.item], {}
            for k = 1, R do
                local forSkill = mine and mine[k] or 0
                local forRoute = need and ceil(max(0, need[k] - have) / qty - 1e-6) or 0
                n[k] = forSkill > forRoute and forSkill or forRoute
            end
            add(s, n)
        end
    end
    local rows = {}
    for id, u in pairs(use) do rows[#rows + 1] = { id = id, runs = u } end
    table.sort(rows, function(x, y) return x.id < y.id end)
    return rows
end

--- Sets the route's counts for the player's luck over the WHOLE shopping list (see THE WHOLE LIST):
--- every step's crafts and materials, the make-first counts, the costs. Returns the z it used and the
--- chance the list lasts; also kept on the route (luckZ, listOdds) and each step (luckZ).
--- WHAT THE ROUTE SAYS IT COSTS, all set here:
---   crafts, casts      the steps' crafts as planned for luck; and every craft (see Totals)
---   cost, knownCost    what the plan reckons the list as planned costs, with what the steps need first
---                      (recipes, tools, stations); cost is nil when a material has no price
---   expectedCrafts, expectedCasts, expectedCost    the same with no allowance for luck (z = 0)
---   gold               what is expected to be spent, net: the expected list at its prices, less what a
---                      vendor pays for everything made and not used, plus what the steps need first.
---                      Under expectedCost by what the crafts that pay for themselves earn (the plan
---                      counts those as free, never as a gain). nil when a material has no price.
---   luckZ, listOdds, luckCap, luckShort    see THE WHOLE LIST and HOW FAR z MAY GO
function Solver.ListLuck(route, yield)
    local steps = route.steps or {}
    local luck = Solver.Luck()
    local lo, want = LUCK_Z[luck], LUCK_Q[luck]
    local rows = SampleRuns(steps, yield)
    local R, M, U = LIST_RUNS, #rows, {}
    for j = 1, M do U[j] = rows[j].runs end
    -- The share of the runs the list lasts to the end, with every count set for z (Recount). A run that
    -- lasts at one z lasts at any higher - no count falls as z rises - and one that runs short does at
    -- any lower: each run is looked at again only between the two.
    local lastsAt, shortAt = {}, {}
    local function Odds(at)
        Recount(steps, at)
        local planned, holds = {}, {}
        for _, s in ipairs(steps) do
            for _, m in ipairs(s.mats or {}) do
                if m.priceSource ~= "made" then planned[m.id] = (planned[m.id] or 0) + (m.count or 0) end
            end
        end
        for j = 1, M do holds[j] = (planned[rows[j].id] or 0) + 1e-6 end
        local lasts = 0
        for k = 1, R do
            local p, f = lastsAt[k], shortAt[k]
            if p and at >= p then
                lasts = lasts + 1
            elseif not (f and at <= f) then
                local ok = true
                for j = 1, M do
                    if U[j][k] > holds[j] then ok = false break end
                end
                if ok then lastsAt[k], lasts = at, lasts + 1 else shortAt[k] = at end
            end
        end
        return lasts / R
    end
    -- what the route is expected to take, before any allowance for luck
    Recount(steps, 0)
    local expected, expectedCasts, expectedCost, priced, spent = Totals(steps)
    local z, odds = lo, Odds(lo)
    local cap, short = LuckCap(steps, lo, want), nil
    if odds < want then
        -- the smallest z that gets there: odds only grow with z. Not past the cap: if the list does not
        -- last as often as wanted even there, the runs short at the cap are short for a reason no count
        -- covers, and z is asked to do for the others what the setting asks of a whole list.
        local hi = cap
        local reach = Odds(hi)
        if reach < want then short, want = true, want * reach end
        if odds < want then             -- (else the setting's own z already does as well as any)
            for _ = 1, 13 do            -- to within a thousandth of a standard deviation: far below a craft
                if yield then yield() end
                local mid = (lo + hi) / 2
                if Odds(mid) >= want then hi = mid else lo = mid end
            end
            z = hi
        end
        odds = Odds(z)
    end
    local total, casts, cost, known = Totals(steps)
    route.crafts, route.casts, route.knownCost = total, casts, cost
    if route.cost then route.cost = known and cost or nil end
    route.expectedCrafts, route.expectedCasts = expected, expectedCasts
    route.expectedCost = route.cost and priced and expectedCost or nil
    route.gold = route.cost and priced and spent or nil
    route.luckZ, route.listOdds = z, odds
    -- luckCap: as far as z may go for this list; luckShort: true when the list lasts less often than the
    -- setting promises even there (listOdds says how often).
    route.luckCap, route.luckShort = cap, short
    return z, odds
end
