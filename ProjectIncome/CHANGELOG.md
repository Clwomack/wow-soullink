# Project Income

## 1.6.0

The route planner was taken apart, measured against 24 hours of real auction prices and a simulated player,
and repaired. All eight professions from 1 to 300 on the same prices: 833g and 4,511 crafts as 1.5.3 planned
it, 714g and 4,408 crafts now - and the list it gives you lasts as often as it says. Seven professions take
fewer crafts for about the same gold (Blacksmithing 541 -> 485, Cooking 372 -> 313, Engineering 533 -> 466,
Leatherworking 405 -> 360); Tailoring costs 111g less and makes more bolts for it.

- **A balanced route.** A craft is now worth three silver of not having to make it, where it was one. With
  the planner repaired, gold only rises and crafts only fall as that number goes up, so it is a plain trade:
  from one silver to three, over all eight professions, about 250 fewer crafts for about 8 gold; past three,
  each craft saved costs more and more. Which hour's prices you look at moves the exact point, so three is a
  judgement, not a measurement. The price of switching recipe did not go up with it, so short cheap
  stretches (Elixir of Minor Force at Alchemy 1) are still taken.
- **A recipe's own price counts.** Of two recipes that do the same job the route took the one that costs
  less a craft, without looking at what the recipe itself costs: Tailoring 265-300 made Wizardweave Turbans,
  whose pattern was 160g at auction, rather than Runecloth Shoulders at about 1g. It weighs both now.
  Tailoring 1-300 on the same prices: 421g -> 310g.
- **Make first, for the number it says.** How many bolts or how much powder to make first could flip back
  and forth while the route was planned (Engineering: 43, 15, 39, 15) and end on a step that could not give
  the skill it claimed: "240-260 Dense Blasting Powder x15", twenty points from fifteen crafts. The step now
  ends where its crafts get you, and the rest is planned from there.
- **The shopping list no longer balloons.** That impossible step made the list's allowance for luck grow
  until every step was padded with it: Engineering planned 597 crafts where about 400 are expected, and on
  Bad luck a Leatherworking list could ask for 800 where 405 would do. The allowance has a ceiling now, and
  a list that cannot be made to last says so instead of padding. Played craft by craft with the real odds,
  2,000 runs a profession, the Average list runs short in 44-51% of runs (the promise is about half) and the
  Bad list in 7-11% (the promise is one in ten). On 1.5.3 the Engineering list ran short every time.
- **A make-first step stays until it is made.** "205-215 Bolt of Runecloth" used to leave the guide, the
  Route and the list as soon as your skill passed 215, with hundreds of bolts still to make and their cloth
  off the list. It stays, with what is left, until the count is done.
- **After a reload the list still names what you bought.** A list planned again could ask for the bolts
  themselves where it had told you to buy cloth, and count the cloth you held for nothing. It names the raw
  materials, less the bolts you already have.
- **Nothing changed, nothing moves.** Opening the profession window, looking at a recipe or a scan that
  finds the same prices no longer plans the route again, so the route no longer drifts by a few silver
  between two looks at it. Two recipes that tie exactly always come out the same way.
- **Lock route survives /pi target.** Planning to another target and back used to wreck what a locked
  route remembered (Tailoring: 200 skill points and 11 list lines changed). Now nothing changes.
- **New prices from Auctionator or TSM reach the route** when you close the auction house; before, a route
  planned earlier kept its old prices (a Tailoring list read 460g when it was 524g at the prices in use).
- **Cooldown recipes do not make their product cheap.** Knowing Mooncloth priced Mooncloth at under a gold
  (55g at auction) and the route could ask for 66 of them, one every four days.
- **Planned in a fifth of the time.** All eight professions 1-300: 1.1 s -> 0.2 s. The guide also stopped
  planning the route again and again at a step whose recipe you had not bought yet - about 80 times a minute
  for as long as the window was open.
- **Lighter on the game.** One craft redrew the window five times, now three, and no longer asks the game
  about every recipe of the profession (441 questions -> 1). The Trainers and Income tabs are left alone
  when your bags change. With everything closed the addon no longer counts your bags 30,000 times a minute
  while you loot.
- **A learned recipe is always noticed.** Learning one in the same moment as a bag change could go unseen,
  and the route was not planned again until something else changed.
- **Your other characters are yours.** Characters on another realm or the other faction no longer count as
  holding materials you can send. /pi stock forget <name> takes a character off the record. Your own bank
  counts from what was recorded last session, before you open it.
- The "spent" tile no longer books a repair bill as route materials when the next thing you buy is thread.
- The minimap tooltip says "working out the route..." until there is one, instead of "0 crafts and 0c to go".
- README: /pi cheap and /pi fast are gone from the command list; /pi luck, /pi lock, /pi from and /pi stock
  are in it.

Nothing in this version could be tried in the game: it was checked by loading the whole addon under a
stand-in client that fires every event, command, tab and button (tests/smoke.lua), 36 solver checks and 95
regression tests built from this changelog. Please run through a profession once before trusting it.

## 1.5.3

- **The route and the craft screen agree.** When the guide recommends a cheaper recipe for the stretch you are
  on (Elixir of Minor Force at Alchemy 1, where the route said Elixir of Minor Defense), the route now takes
  that recipe too and is planned again, so the Route tab shows what the craft screen marks.
- **Never "stable" at a loss.** Keeping the route steady no longer holds on to a recipe when another needs no
  more of any material and gives skill at least as surely - Elixir of Minor Force (Silverleaf, vial) over
  Elixir of Minor Defense (Silverleaf, Peacebloom, vial) at Alchemy 1-10.
- **Buying never changes the route.** Buying or picking up materials, and closing a vendor, no longer plan the
  route again. The counts on screen still follow your bags.
- **Lock route.** A checkbox on the Route tab (and /pi lock): the route and its shopping list stay exactly as
  they are, through new auction prices, scans, purchases and reloads, and move on only as your skill passes
  each step. Per character and profession; unlock to plan afresh.
- **What you hold is used.** Holding the cloth for your bolts (the cloth the list told you to buy, or at least
  half of what the route needs) keeps "make the bolts first" in the route, whatever a ready-made bolt costs
  this hour. A Tailor at 1 bought the Linen Cloth, bolts fell 3 copper, and the route dropped the bolts and
  listed 122 Bolts of Linen Cloth to buy. Materials bought for the route also no longer make a different
  recipe look cheap at the next price feed.
- **The shopping list lasts.** Luck now covers the whole list, not each material alone. Planning each material
  at its own average left the list short of something in 47-97% of full routes (Tailoring 97%), so four
  run-throughs came up short four times. Average now buys enough that the whole list lasts to the end in
  about half of runs (Bad: about 9 in 10, Good: about 1 in 10), checked by playing each route craft by craft
  with the real odds. It costs about 8% more materials on Average. The recipes the route picks don't change.
- **Skill-up chance.** Each recipe you know shows the chance your next craft gives a point ("72%") in the
  profession window, and the guide shows it for the step you are on; both change with every skill-up. It is
  the formula Skillet-Classic, Skillwright and LazyProf use: 100% while orange, then (grey - skill) /
  (grey - yellow). Settings: "Show each recipe's skill-up chance".

## 1.5.2

- **Where to get each material, as bullets.** Under each line of the shopping list: "Take from your bank
  x 18", "Send from Cdub-Bank x 12", "Send from Cdub-Bank's bank x 40" - one line for each place you already
  have some.
- **You can see it being recorded.** Logging in says what was noted for that character ("noted Cdub-Bank's
  materials: 5 kinds in bags, 0 in the bank - open the bank once so it counts too"), and opening the bank
  says what was noted there. /pi stock lists every character on record and whether its bank has been seen.
- **Recipes a vendor sells say which vendor.** Recipe: Great Rage Potion is 30s from the alchemy supplies
  vendor in Darnassus, 40s less than the auction house; the route plans it at that price and says where to
  buy it.
- **To Auctionator says what it left out**, by name: materials a vendor sells (buy those there) and any the
  game had no name for yet (press it again).

## 1.5.1

- **Materials on all your characters.** The shopping list now shows who else holds each material, bank
  included ("Runecloth ... Channiano 40 (12 bank)"), and counts it before buying: your bags, then your bank,
  then your other characters, and only the rest is "to buy" (also in the Auctionator list). Hover a line for
  each character's bags and bank. Every character writes down what it has when it logs in, as its bags
  change and when it opens its bank - so log into each one once (and open the bank) for it to show up.
- **Bolts in one step.** A route that made the bolts it needs and then kept making bolts for skill showed
  "Bolt of Linen Cloth" twice in a row (1-26, then 26-36). It is one step now, "1-36 Bolt of Linen Cloth
  x40", and its tooltip says how many the route uses and how many more are for skill (sell those).

## 1.5.0

- **Fixed: routes that made recipes you can't make yet.** A recipe you already know counted as needing skill
  1, so planning from below your own skill ("Start at skill", or for an alt) put it far too early: a
  231 Tailor planning from 1 got "50-75 Bolt of Runecloth" (it needs about 205). Knowing a recipe now only
  caps what it needs at your own skill. On this account's characters 1.4 put 9 steps below their recipe's
  skill when planning from 1; 1.5 puts none, and /pilib test now tests every route for it.
- **One route.** Cheapest / Fastest, Vendor / AH return and "Prefer materials from vendors" are gone.
  The route is the cheapest one, counting what a vendor pays for your crafts (a vendor always pays; an
  auction may not sell). Only the Luck switch is left, where Cheapest / Fastest was, and the window's
  header is two rows shorter. Without prices it still plans the fewest crafts, as Fastest did.
- **Big savings in crafts for next to nothing are taken.** Each craft is worth a silver of not having to
  do it, so a route that saves many crafts for a few copper each takes them. Over all eight professions
  that is about 240 fewer crafts than 1.4's route, and about 8 gold less (most of it from dropping
  "Prefer materials from vendors", which counted auction materials at 2.5 times their price).
- **Bolts and other things you make count as crafts.** A recipe that eats four bolts you make was
  planned as if it were one craft. "Make them first" weighs the crafts too: it no longer makes 244 Linen
  bolts to save a few copper on bolts the auction house sells.
- **A stable route.** The route remembers what it last showed you and only swaps a recipe when another is
  at least a fifth cheaper for that stretch of skill. With auction prices moving by up to 15%, the route
  now changes on 3% of its skill points (1.4: 8%; Tailoring: 0.9%), and holding to it costs nothing
  measurable against re-planning from scratch.
- **One unlisted material no longer wrecks the rest of the route.** Until now, the first rank where any
  recipe needed something nobody had for sale turned everything after it into "fewest crafts, whatever they
  cost", and dropped recipes you could buy: Tailoring 255-300 went through 41 Mooncloth Boots (about
  9,300g of Mooncloth), Engineering stopped at 290, and Blacksmithing could read 961g one hour and 241g the
  next. Such a recipe is now a last resort, and the route stays priced around it. Skill 1-300 on the same
  prices: Tailoring 9,463g -> 242g, Alchemy 46g -> 20g, Engineering reaches 300 for 30g.
- **The 25% chance floor is a penalty, not a wall.** A recipe below it costs more per point the lower its
  chance, but can still win when everything else is far dearer: Tailoring 292-300 makes Runecloth
  Shoulders instead of buying Mooncloth Circlets at 1,368g.
- **A craft that pays for itself counts as free, never as a gain**, so the route never prefers a recipe
  for being harder (more crafts, more vendor profit).
- **No split steps.** One recipe cut in two by the planner ("56-60 Linen Belt", "60-75 Linen Belt") is
  one step again.
- /pi cheap and /pi fast now just say there is one route.
- "Start at skill" 0 (or /pi from 0) plans from skill 1, the lowest there is, instead of clearing the box.
  An empty box still plans from your own skill.

## 1.4.4

- **SoulLink's hourly prices in Auctionator.** The auction prices WoW SoulLink brings from Blizzard every
  hour now go into Auctionator too, at login and on /reload, so Auctionator's tooltip line and price
  history show them instead of whatever you last scanned. It records them the way its own scan does: the
  lowest price per item and how many are up, as today's price. A scan of your own at the auction house still
  wins: a snapshot that may be older than it leaves those prices alone, and only a snapshot from today goes
  in at all. Project Income keeps planning from the snapshot's market price (the cheapest 5% of the supply),
  not from Auctionator's lowest. On by default; Settings > "Hourly prices in Auctionator" turns it off.

## 1.4.3

- **Bolts of Mageweave are back in Tailoring.** WoW: Forever moved Bolt of Mageweave down to 140-150,
  which falls in the middle of a step ("135-150 Small Silk Pack"), and the route only looked for
  something to make first where a step began - so it never saw the bolts and bought them for the
  Mageweave items later. It now looks at every rank: Tailoring from 135 makes "140-150 Bolt of
  Mageweave x63" for the masks and vests after it.
- **Made first when it pays, even when the auction house is a little cheaper.** A Bolt of Mageweave sells
  for about a silver less than the five Mageweave Cloth it takes, and that alone kept it off the route.
  Making them gives skill the route would otherwise pay for with other crafts, so the route now weighs
  the two: made first where that costs less than the crafts it replaces. With AH return, where those
  crafts can sell at a profit, a bolt step that would give that profit up is left out.
- **Fixed: routes with skill missing in the middle.** When a "make them first" step turned out not to
  be needed after all (Engineering's Whirring Bronze Gizmos at 125-150), it was dropped but the rest of
  the route still started where it would have ended, so no step covered those ranks. They are now
  planned like any other.

## 1.4.2

- **Leather is bought (or skinned), not made from scraps.** Light, Medium, Heavy, Thick and Rugged
  Leather drop from skinning; Leatherworking's conversions are a way to level, not where leather comes
  from. The route no longer starts with 454 Light Leather out of 1,362 scraps: leather is priced and
  bought as itself, and its recipes stay ordinary steps where they are cheap skill.

## 1.4.1

- **A cleaner Route.** The green notes after each step ("all 454 the route uses ...", "uses 42 Light
  Leather you made", "make the bolts yourself", "you have the mats") moved into the step's tooltip, so every
  step is one line again.
- **A crafts column** beside the skill on the Route: about how many crafts each step takes (what is left,
  on the step you are on), with each tier's total on its total line. The right-hand column is the cost.

## 1.4.0

- **Planned and actual profit / loss on the Route.** Two columns beside each craft. *Planned*: what the
  crafts still to make should sell for, less their materials. *Actual*: what the crafts you have made came
  to - counted as you craft, at the skill you made them at, and priced the same way, so the two differ by
  how many crafts it really took. A total line closes each tier: planned for what is left, actual for
  everything made in that tier (finished steps included).
- **Vendor return or AH return**, under Cheapest / Fastest (Vendor, the default, on the left): where you
  sell what you craft. Cheapest plans with it, and the profit / loss columns use it. AH return values a
  craft at the auction house after its 5% cut - or at the vendor price when a vendor pays more, it has no
  auction price, or it cannot be traded. Fastest reads no prices, so there it changes only profit / loss.
- **Luck under the returns**: Good / Average / Bad (Average, the default, in the middle), the same setting
  as in Settings, now on the window.
- **Bolts of cloth are back in the plans.** The skill a trainer recipe needs came from Classic's tables,
  and WoW: Forever lowered the colours of 126 of them - every bolt of cloth, the leathers and cured hides,
  the sharpening stones and weightstones - without those tables knowing. Bolt of Runecloth "learned at
  250" goes grey at 215, so no plan could ever use it. Where a recipe's own colours say it moved, the
  rank is now estimated from them (marked as an estimate until a trainer shows the real one): Tailoring
  makes Bolts of Runecloth at 205-213 and Bolts of Silk at 100-112, and Blacksmithing and Leatherworking
  use their stones, leathers and hides.
- **Bolts first, all of them.** Where something the route uses later - Bolt of Linen Cloth, Light
  Leather, a blasting powder - is cheapest made yourself, the route makes every one it will need, less
  what you have, as a step of its own while it still gives skill: Tailoring starts "1-50 Bolt of Linen
  Cloth x215" (and Silk at 100, Runecloth at 205), and the rest of the route is planned from there.
  Later steps list the bolts as made earlier, not bought; their cloth is on the bolt step, counted once,
  and the shopping list buys the cloth. The bolt step counts down as the bolts reach your bags. Made
  this way, Tailoring 1-230 needs about 18g less in materials. Bought cheaper than made (Rugged Leather),
  it stays bought.
- **Summary tiles**: Materials / plan (the whole material bill as it stands - had, bought, still to buy -
  against the plan's) and a new P/L tile with the route's planned and actual totals.
- **Make your own bolts (and other intermediates).** A recipe that needs something your profession makes -
  a bolt of cloth, cured leather, a bar - can have it made on the way, and while that recipe still gives
  skill each one is a point of its own. The route counts that, says "make the 10 Bolt of Linen Cloth
  yourself", and the shopping list buys the cloth instead of the bolts. Tailoring from 1 starts with
  Linen Cloaks and their bolts, at two points a cloak.
- **Fixed: make-your-own steps planned one craft per point.** A cloak and its bolt are two points, so
  Linen Cloak 1-20 is 10 cloaks, not 19. Intermediates that come two or three at a time (Cured Rugged
  Hide, Fire Oil, Gold Power Core) are made in whole crafts, and the route names the items, not the crafts.
- **Column headers**: the Route (crafts · cost, planned P/L, actual P/L), Your cooldowns (ready in,
  unlocks, per cast), Cooldown crafts (per day, no longer cut to "pe...") and the Shopping list
  (have / need, to buy).

## 1.3.0

- **A goblin-gold look.** Dark leather and gold trim throughout: the treasure-chest badge on the window's
  corner, the title in gold beside it, gold tabs and buttons, gold-topped cards for the Route's totals,
  and Alegreya Sans for text (Friz Quadrata stays for headings; Korean and Chinese clients keep the
  game's font for text).
- **What you own, as it is.** The Shopping list showed at most what a tier needed, so 8 in your bags
  read as "4/4". It now shows everything you have against the need ("8/4"), and its price column is what
  you still have to buy - "owned" when that is nothing - instead of what the whole need is worth.
- **Your bank, called out.** A material the route needs from your bank says "N from bank" in the Shopping
  list, and a step whose materials are partly in the bank says so in the Route, so you take them out
  instead of buying them again.
- **Fixed: running short swapped your recipe.** When bad luck used up a step's materials early, the route
  re-planned and switched the step to an "equivalent" recipe that used materials meant for later steps,
  so those ran short. Using materials up no longer re-plans (only gaining new ones does), and the guide
  says you ran short, what to buy, and that the route stays as it is.
- **Fixed: owned materials counted twice.** A material needed at Expert and again at Artisan counted
  everything you own towards both, so the list (and the Auctionator export) bought too little of it.
  What you own now covers the route in order, bags first, then bank.
- **Start at skill** (Route page, or `/pi from 150`): plan the route from another skill than yours, to
  see the guide for an alt. The header says "from 150" while it is set; clear the box to plan from your
  own skill again.
- **Cooldowns in days and hours** ("2d 01h", was "49h 12m" or worse), with a new column for when each
  unlocks in your local time ("Mon 1:33 PM", the full date in the tooltip; the game's 24-hour clock
  setting is followed).
- **Fixed: cooldowns showing ~50 days.** A cooldown started before the game client was can come back from
  the game with its start time wrapped about 49.7 days into the future; it is now unwrapped, and casts
  already saved that way are corrected.
- **Best cooldown today**: a card at the top of Income with the cooldown that earns most per day (yours
  or an alt's), whose it is, and when it is ready.
- **The Project Income coin** is the addon's icon in the addon list and on the minimap.
- **Shopping: This tier / Whole route.** Buy only the next skill tier's materials, so luck in one tier
  never becomes materials bought for the next; the footer and To Auctionator follow the choice. What you
  own is shared out once across the tiers either way, so nothing is counted twice.
- **Choose your luck** (Settings, right-click the Route's Crafts left tile, or `/pi luck good|average|bad`).
  Yellow and green recipes only sometimes give a point, so a step's crafts are luck. Average plans the
  expected number, as before. Bad plans enough for about 9 runs in 10, so you buy once; Good plans for a
  lucky run, so you buy less and top up if you run short. Wildvine Potion 225-243: 24 / 31 / 38 crafts.
  Orange recipes, and which recipes the route picks, are the same in all three.

## 1.2.0

- **The Route is the main page.** It is the first tab and where the window opens.
- **Click a recipe in the Route** to open your profession window on it with the amount filled in,
  the same as the Guide's Open button.
- **A Train line in the Route** when there is something to learn: standing at the trainer, one click
  learns every route recipe on offer; anywhere else it names them and opens the Trainers tab. The
  rank-training row now stays (and is highlighted) when you are at the cap, instead of vanishing.
- **Route text wraps** instead of being cut off, and each row grows to fit.
- **The window can be resized** from the grip in the bottom-right corner; the size is remembered.
- **Materials you already own are planned in properly.** The route counts how many of each you have:
  those units are treated as already paid for, and only the rest is priced at the auction house. Before,
  holding 10 of something made every unit the route needed look nearly free, so buying a stack could
  swing the whole route onto a recipe that needed far more than you had. Any amount now counts, and
  crafting doesn't re-plan the route under you.
- **"Plan around what I own"** at the top of the Route: on, everything in your bags and bank counts as
  free, so the route is built to use it up and only buys what's missing.
- **Real trainer requirements instead of guesses** for 360 Classic recipes the game data leaves blank
  (from MissingTradeSkillsList's Classic data, settled against Wowhead; 29 of 30 match what Forever's
  trainers report). A rank a trainer shows you still wins. Only Forever's own recipes are left to learn
  from their trainers.
- **The Route's totals moved to the top** as three tiles: crafts left, still to buy, spent against plan.
  The icons that replaced `*` / `*?` explain themselves on hover of the route's header.
- **Spent against plan**: the route's cost when you set your target, against what you actually pay at
  merchants and the auction house for its materials (repairs and deposits are not counted).
- **The Shopping list's totals are fixed at the bottom**, with what's still to buy in large type.
- **A simpler Guide**: the skill-up odds, the "then" list, the rank-cap warning (now in the Route), the
  Fastest-vs-Cheapest note and the extra money lines are gone.

## 1.1.0

- **Hourly auction prices from Blizzard.** With WoW SoulLink 3.6 connected to a Blizzard API key, your own
  auction house's prices arrive every hour (the ProjectIncomeMarket addon; `/reload` loads the newest).
  Auctionator still wins for anything it saw today. Project Income leaves a small price sample in its saved
  variables so SoulLink can tell which of Forever's auction houses is yours.
- **Cooldowns for every character**: the Income tab, the minimap tooltip and a login line show your
  alts' transmute and cooldown timers.
- Installed and kept up to date by WoW SoulLink.

## 1.0.0

First release. Forked from Skillwright 1.1.1 (see NOTICE.md), rebuilt around one question: *what do I do next?*

- **Guide** tab with a progress bar to your target skill and three checks per step: recipe, materials, craft.
- **Train-first banner** when your skill is capped: which rank, who teaches it, the level it needs, a map pin.
- **Open in one click**: the profession window jumps to the step's recipe with the amount filled in, and
  follows the route as you level (never while you're looking at another recipe). `< guide` marks it in the list.
- Skill-up odds and colour bands for the recipe in front of you; the next two steps underneath.
- **Target skill** with cost to that skill; recipes bought on the AH planned in, with their price.
- Five tabs instead of eight: Guide, Route, Shopping, Trainers (learn now + every trainer), Income.
- **Income**: your cooldowns with live timers, every cooldown craft ranked by gold per day, the road to
  Arcanite / Legionite, and a login reminder when a paying cooldown is ready.
- **Auctionator shopping list** from the route in one click, with the amounts still to buy.
- Special trainers (books, quest-gated like the Odd Child) called out with map pins; First Aid included.
- First-run walkthrough (`/pi help`), `/pi check` for the one-click flow, new icon.
- Settings from Skillwright carried over on first install.
