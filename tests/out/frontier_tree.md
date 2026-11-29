# Gold against crafts: the CRAFT_TIME frontier

Written by `tests/frontier.lua`; every number is in `frontier_tree.csv`. Do not edit: run it again.

- Addon measured: `ProjectIncome` (Core/Solver.lua 1adb7c1a, 111314 bytes; Data/Recipes.lua e3a6c262; Data/Items.lua 79868552)
- Prices: `tests/prices/latest.lua` (c62d4405). Fresh character, skill 1 to 300, luck "average", no trainer breaks (as `tests/run_routes.lua`).
- Each route played 500 times by `tests/sim.lua`, seed 1. CRAFT_TIME as shipped: **100** (marked `*`).
- Run on Lua 5.1. The game runs Lua 5.1; where the solver breaks a tie by table order, LuaJIT plans another route.

## How to read it

CRAFT_TIME is what the solver takes one craft's time to be worth, in copper. More of it should buy fewer
crafts for more gold and nothing else: the points of an exact optimiser fall on one falling line. A setting
is **DOMINATED** when another setting of the same solver gives a route that is cheaper *and* takes fewer
crafts. Every such point is a defect: of the search, or of what the plan counts.

Three pairs of numbers, each marked on its own:

- **played**: means over the simulated runs of a player following the route as written. `crafts` is every
  craft made (the steps' own, the intermediates made for them, the tools); `net` is materials, recipes and
  tools less what a vendor pays for the products; `gross` is before those sales. `±` is one standard error.
  On played numbers a point is DOMINATED only when both margins are over 2 standard errors of the
  difference; a smaller margin says "within noise".
- **planned**: the route's own totals, luck padding (`z`) included: `route.cost`, and its crafts with the
  intermediates its steps make on the way (in brackets `route.crafts`, which leaves those out).
- **average**: the planner's own expectation before the padding: the sum of `step.attempts` with those
  intermediates, and each step's cost a craft times its attempts.

`route`: settings with the same number planned the same steps and counts. `per craft saved`: along the
played frontier (the points nothing beats), what one craft fewer costs against the frontier point before it,
in silver. An optimiser that counted exactly these two numbers would pay between the two settings'
CRAFT_TIME for it (100 copper = 1s); the solver counts gold its own way (a craft that sells at a profit is
free, never a gain), so where its routes sell well the played price of a craft saved runs above that.
`list short`: the share of runs that needed more of some line than the route's shopping list has.

## All 8 professions together

| CRAFT_TIME | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 11733 (8532) | 802.85g | 6969.4 | 685.20g | 7321.0 ± 13.8 | 1397.26g | 572.22g ± 1.15 | start |  | 1000 | 1000 |
| 25 | 5068 (4865) | 777.95g | 4467.0 | 681.72g | 4735.7 ± 2.3 | 1311.33g | 592.98g ± 1.09 | 0.80s |  | 1000 |  |
| 50 | 4935 (4729) | 780.52g | 4376.1 | 682.04g | 4637.1 ± 2.1 | 1308.85g | 597.22g ± 1.13 | 4.31s |  | 1000 |  |
| 100* | 4637 (4610) | 782.77g | 4029.8 | 685.54g | 4337.0 ± 2.0 | 1306.82g | 600.81g ± 1.19 | 1.20s |  | 1000 | 1000 |
| 200 | 4388 (4355) | 788.86g | 3897.3 | 691.80g | 4136.0 ± 1.7 | 1319.27g | 605.77g ± 1.18 | 2.47s |  | 1000 | 1000 |
| 300 | 4115 (4087) | 772.45g | 3696.3 | 685.44g | 3908.3 ± 1.5 | 1326.97g | 615.78g ± 1.22 | 4.39s |  | 1000 | 1000 |
| 500 | 4009 (3981) | 788.70g | 3623.6 | 698.51g | 3816.7 ± 1.5 | 1344.01g | 632.82g ± 1.20 | 18.62s |  | 1000 | 1000 |
| 1000 | 3623 (3596) | 750.83g | 3385.7 | 682.76g | 3501.1 ± 1.2 | 1334.67g | 667.36g ± 1.40 | 10.94s |  |  |  |
| 2000 | 3549 (3436) | 758.75g | 3349.8 | 700.18g | 3403.4 ± 1.5 | 1331.00g | 688.34g ± 1.37 | 21.47s |  |  |  |
| 5000 | 3398 (3305) | 832.35g | 3209.3 | 766.22g | 3268.1 ± 1.3 | 1388.65g | 758.52g ± 1.32 | 51.89s |  |  |  |
| 100000 | 3163 (3107) | 1420.31g | 3025.9 | 1362.06g | 3066.2 ± 1.0 | 1858.77g | 1358.12g ± 1.03 | 297.01s |  |  |  |

### Moving CRAFT_TIME from 100 (these totals, played)

| to | crafts | net gold | gross gold | one craft fewer costs / one craft more saves |
|---:|---:|---:|---:|---:|
| 0 | +2984 | -28.59g | +90.44g | 0.96s |
| 25 | +399 | -7.84g | +4.51g | 1.96s |
| 50 | +300 | -3.59g | +2.02g | 1.20s |
| 200 | -201 | +4.96g | +12.44g | 2.47s |
| 300 | -429 | +14.96g | +20.15g | 3.49s |
| 500 | -520 | +32.01g | +37.19g | 6.15s |
| 1000 | -836 | +66.55g | +27.85g | 7.96s |
| 2000 | -934 | +87.53g | +24.18g | 9.38s |
| 5000 | -1069 | +157.71g | +81.83g | 14.76s |
| 100000 | -1271 | +757.31g | +551.95g | 59.60s |

## Summary

Of 88 points (profession and setting), **6 are DOMINATED on played numbers** (6 more within noise), 41 on
planned numbers and 19 on the planner's own average.

- *beats shipped on both*: a setting whose route is cheaper and takes fewer crafts than the shipped one, played.
- *lowest net + time*: the setting with the lowest played net gold + 100 copper a played craft - the shipped price
  of a craft, applied to what the routes really took. The planner counts a craft that sells at a profit as free,
  never as a gain (ONE ROUTE in Solver.lua); played net counts the profit, so a setting that makes many crafts
  that sell well can come out lowest here without the planner having meant it.
- *the ends*: the cheapest and the fewest-crafts points that nothing beats, and what the crafts between them cost.

| profession | shipped (CRAFT_TIME 100): crafts / net | beats shipped on both | lowest net + time | against shipped | cheapest end | fewest-crafts end | between the ends | DOMINATED on played | on planned | on average |
|:---|:---|:---|:---|:---|:---|:---|:---|:---|:---|:---|
| First Aid | 346 / 0.62g | nothing found | 200: 341 / 0.66g | -5 crafts, +0.04g | 0: 708 / 0.59g | 5000: 308 / 3.30g | 400 fewer crafts for 2.71g more: 0.68s a craft | 2000, 100000 | 50, 200, 2000, 100000 | 2000, 100000 |
| Blacksmithing | 506 / 198.74g | nothing found | 100*: 506 / 198.74g | the shipped route | 0: 604 / 198.01g | 100000: 303 / 363.05g | 301 fewer crafts for 165.03g more: 54.82s a craft | none | 0, 25, 50, 100*, 200, 500 | 1000 |
| Leatherworking | 349 / 61.73g | nothing found | 0: 588 / 57.49g | +239 crafts, -4.24g | 0: 588 / 57.49g | 100000: 301 / 126.93g | 287 fewer crafts for 69.44g more: 24.20s a craft | none | 0, 25, 50, 100*, 200 | 0, 25, 50, 200 |
| Alchemy | 360 / 16.14g | nothing found | 0: 384 / 15.81g | +24 crafts, -0.33g | 0: 384 / 15.81g | 100000: 302 / 63.24g | 83 fewer crafts for 47.43g more: 57.48s a craft | 2000 | 0, 25, 50, 100*, 200, 2000 | 2000 |
| Cooking | 352 / 2.80g | nothing found | 50: 354 / 2.78g | +2 crafts, -0.02g | 0: 573 / 2.48g | 2000: 302 / 5.27g | 270 fewer crafts for 2.80g more: 1.03s a craft | none | 300, 500 | none |
| Tailoring | 1533 / 256.12g | nothing found | 100*: 1533 / 256.12g | the shipped route | 25: 1742 / 255.08g | 100000: 927 / 491.10g | 815 fewer crafts for 236.02g more: 28.95s a craft | none | 0, 25, 50, 100*, 200, 300, 500, 1000 | 0, 25, 50, 100*, 200, 300, 500 |
| Engineering | 511 / 25.60g | 50: 508 / 23.00g (-3 crafts, -2.60g) | 25: 526 / 22.68g | +15 crafts, -2.92g | 0: 1709 / 16.05g | 100000: 321 / 176.98g | 1388 fewer crafts for 160.93g more: 11.59s a craft | 100*, 2000, 5000 | 0, 100*, 2000, 5000, 100000 | 0, 2000, 5000, 100000 |
| Enchanting | 379 / 39.06g | nothing found | 0: 636 / 23.92g | +257 crafts, -15.14g | 0: 636 / 23.92g | 100000: 302 / 101.98g | 334 fewer crafts for 78.05g more: 23.37s a craft | none | 25, 50, 100*, 200, 300 | none |

## The shipped setting: planned against played

What the route says of itself at CRAFT_TIME 100 against what following it took. Here `crafts` are the steps'
own crafts, as `route.crafts` counts them, so that shown and played compare. `profit`: what the steps that
sell for more than they cost bring in a run - the plan counts such a craft as free, never as a gain, so its
gold is over the played net by that much before anything else.

| profession | z | crafts: shown | average | played | shown is | gold: planned | average | played net | planned is | average is | profit | shopping list | played gross | list is | list short |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| First Aid | 0.62 | 361 | 346.6 | 346.4 | +4.2% | 0.63g | 0.62g | 0.62g | +1.3% | -0.0% | 0.00g | 11.99g | 11.52g | +4.0% | 43.0% |
| Blacksmithing | 1.69 | 551 | 473.3 | 501.3 | +9.9% | 214.46g | 197.65g | 198.74g | +7.9% | -0.5% | 0.16g | 509.02g | 445.06g | +14.4% | 55.0% |
| Leatherworking | 0.76 | 372 | 348.1 | 349.2 | +6.5% | 74.39g | 67.75g | 61.73g | +20.5% | +9.8% | 5.99g | 251.08g | 230.07g | +9.1% | 48.0% |
| Alchemy | 0.85 | 379 | 356.3 | 359.5 | +5.4% | 17.54g | 16.13g | 16.14g | +8.6% | -0.0% | 0.01g | 22.64g | 20.92g | +8.2% | 44.4% |
| Cooking | 0.69 | 369 | 351.8 | 351.5 | +5.0% | 2.92g | 2.83g | 2.80g | +4.1% | +0.8% | 0.02g | 9.47g | 9.01g | +5.1% | 44.8% |
| Tailoring | 1.17 | 1565 | 1354.9 | 1522.5 | +2.8% | 378.77g | 320.97g | 256.12g | +47.9% | +25.3% | 70.37g | 516.38g | 474.15g | +8.9% | 58.4% |
| Engineering | 5.27 | 597 | 396.9 | 503.3 | +18.6% | 33.68g | 27.16g | 25.60g | +31.6% | +6.1% | 3.21g | 55.99g | 49.22g | +13.7% | 100.0% |
| Enchanting | 1.10 | 416 | 377.8 | 374.6 | +11.1% | 60.39g | 52.43g | 39.06g | +54.6% | +34.2% | 13.37g | 77.11g | 66.88g | +15.3% | 39.8% |
| **all** | | 4610 | 4005.6 | 4308.4 | +7.0% | 782.77g | 685.54g | 600.81g | +30.3% | +14.1% | 93.12g | 1453.67g | 1306.82g | +11.2% | |

## Every point

### First Aid

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 0.82 | 817 (817) | 0.60g | 706.1 | 0.59g | 707.8 ± 4.1 | 19.21g | 0.59g ± 0.00 | start | 43% |  |  |  |
| 25 | 2 | 0.62 | 362 (362) | 0.62g | 347.4 | 0.61g | 347.3 ± 0.4 | 11.16g | 0.61g ± 0.00 | 0.01s | 42% |  |  |  |
| 50 | 3 | 0.70 | 363 (363) | 0.63g | 346.8 | 0.62g | 346.6 ± 0.4 | 11.33g | 0.62g ± 0.00 | 0.44s | 35% |  | 25 |  |
| 100* | 4 | 0.62 | 361 (361) | 0.63g | 346.6 | 0.62g | 346.4 ± 0.4 | 11.52g | 0.62g ± 0.00 | 2.19s | 43% |  |  |  |
| 200 | 5 | 0.69 | 355 (355) | 0.67g | 341.1 | 0.66g | 341.2 ± 0.4 | 11.63g | 0.66g ± 0.00 | 0.77s | 39% |  | 300 |  |
| 300 | 6 | 0.57 | 353 (353) | 0.67g | 341.1 | 0.66g | 341.2 ± 0.4 | 11.63g | 0.66g ± 0.00 |  | 45% | by 200 (within noise) |  |  |
| 500 | 7 | 0.43 | 349 (349) | 0.71g | 339.5 | 0.71g | 339.6 ± 0.4 | 11.64g | 0.71g ± 0.00 | 2.74s | 45% |  |  |  |
| 1000 | 8 | 0.46 | 325 (325) | 2.38g | 315.9 | 2.33g | 315.8 ± 0.2 | 12.34g | 2.33g ± 0.00 | 6.82s | 49% |  |  |  |
| 2000 | 9 | 0.83 | 333 (333) | 2.91g | 319.8 | 2.82g | 319.6 ± 0.2 | 12.66g | 2.82g ± 0.00 |  | 45% | **DOMINATED** by 1000 | 1000 | 1000 |
| 5000 | 10 | 0.69 | 316 (316) | 3.33g | 308.1 | 3.30g | 308.0 ± 0.1 | 13.02g | 3.30g ± 0.00 | 12.42s | 37% |  |  |  |
| 100000 | 11 | 0.69 | 320 (320) | 30.05g | 309.6 | 29.60g | 309.5 ± 0.2 | 37.30g | 29.58g ± 0.01 |  | 43% | **DOMINATED** by 5000 | 5000 | 5000 |

### Blacksmithing

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 1.74 | 715 (710) | 214.06g | 574.1 | 196.83g | 603.7 ± 1.8 | 450.61g | 198.01g ± 0.18 | start | 45% |  | 300 |  |
| 25 | 2 | 2.10 | 638 (633) | 215.24g | 521.1 | 197.10g | 557.4 ± 1.0 | 445.73g | 198.86g ± 0.20 |  | 49% | by 100 (within noise) | 300 |  |
| 50 | 3 | 1.75 | 603 (598) | 214.41g | 510.7 | 197.19g | 541.5 ± 1.0 | 444.35g | 198.50g ± 0.19 | 0.78s | 53% |  | 300 |  |
| 100* | 4 | 1.69 | 556 (551) | 214.46g | 478.3 | 197.65g | 506.4 ± 0.7 | 445.06g | 198.74g ± 0.19 | 0.68s | 55% |  | 300 |  |
| 200 | 5 | 1.69 | 546 (541) | 214.42g | 470.8 | 197.66g | 498.2 ± 0.7 | 445.82g | 198.83g ± 0.19 | 1.15s | 53% |  | 300 |  |
| 300 | 6 | 0.76 | 430 (430) | 210.15g | 401.4 | 200.67g | 409.2 ± 0.5 | 453.57g | 200.88g ± 0.18 | 2.31s | 59% |  |  |  |
| 500 | 7 | 1.69 | 421 (421) | 226.86g | 372.2 | 209.35g | 386.4 ± 0.4 | 459.87g | 210.11g ± 0.20 | 40.48s | 20% |  | 1000 |  |
| 1000 | 8 | 0.76 | 394 (394) | 219.28g | 372.3 | 209.98g | 378.3 ± 0.4 | 464.58g | 210.29g ± 0.20 | 2.11s | 45% |  |  | 500 |
| 2000 | 9 | 0.76 | 390 (368) | 226.19g | 368.6 | 217.11g | 373.0 ± 0.4 | 465.24g | 216.92g ± 0.18 | 124.73s | 39% |  |  |  |
| 5000 | 10 | 0.65 | 376 (358) | 231.16g | 358.9 | 222.22g | 363.1 ± 0.3 | 464.22g | 222.28g ± 0.20 | 54.15s | 50% |  |  |  |
| 100000 | 11 | 0.00 | 307 (307) | 366.57g | 302.7 | 363.15g | 302.6 ± 0.1 | 495.80g | 363.05g ± 0.19 | 233.01s | 38% |  |  |  |

### Leatherworking

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 1.88 | 694 (694) | 84.30g | 530.0 | 69.94g | 588.0 ± 1.7 | 242.97g | 57.49g ± 0.19 | start | 51% |  | 300 | 100 |
| 25 | 2 | 0.91 | 447 (447) | 75.04g | 406.3 | 68.00g | 418.1 ± 0.9 | 233.89g | 59.59g ± 0.19 | 1.24s | 58% |  | 300 | 100 |
| 50 | 3 | 0.98 | 415 (415) | 74.83g | 382.9 | 67.86g | 386.5 ± 0.6 | 230.57g | 60.58g ± 0.18 | 3.13s | 57% |  | 300 | 100 |
| 100* | 4 | 0.76 | 372 (372) | 74.39g | 348.1 | 67.75g | 349.5 ± 0.4 | 230.07g | 61.73g ± 0.18 | 3.11s | 48% |  | 300 |  |
| 200 | 5 | 0.60 | 368 (368) | 72.30g | 348.6 | 67.99g | 349.6 ± 0.4 | 230.73g | 62.20g ± 0.19 |  | 44% | by 100 (within noise) | 300 | 100 |
| 300 | 6 | 0.49 | 345 (345) | 72.22g | 331.3 | 68.12g | 331.6 ± 0.4 | 231.33g | 65.23g ± 0.17 | 19.56s | 45% |  |  |  |
| 500 | 7 | 0.49 | 341 (341) | 72.48g | 327.7 | 68.38g | 327.6 ± 0.3 | 230.66g | 65.79g ± 0.17 | 14.14s | 43% |  |  |  |
| 1000 | 8 | 0.52 | 336 (336) | 73.57g | 323.2 | 69.28g | 323.3 ± 0.3 | 232.24g | 66.97g ± 0.17 | 27.51s | 44% |  |  |  |
| 2000 | 9 | 0.33 | 330 (330) | 74.05g | 320.6 | 70.10g | 320.9 ± 0.3 | 231.50g | 68.26g ± 0.18 | 53.64s | 45% |  |  |  |
| 5000 | 10 | 0.27 | 316 (316) | 80.77g | 309.5 | 76.71g | 309.6 ± 0.2 | 230.18g | 75.07g ± 0.17 | 60.17s | 49% |  |  |  |
| 100000 | 11 | 0.00 | 304 (304) | 129.20g | 301.2 | 126.97g | 301.1 ± 0.1 | 268.52g | 126.93g ± 0.11 | 609.22s | 33% |  |  |  |

### Alchemy

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 1.23 | 423 (423) | 17.62g | 380.1 | 15.82g | 384.2 ± 0.5 | 20.58g | 15.81g ± 0.03 | start | 39% |  | 300 |  |
| 25 | 2 | 1.11 | 406 (406) | 17.54g | 373.3 | 15.99g | 377.0 ± 0.4 | 20.77g | 16.01g ± 0.03 | 2.74s | 44% |  | 300 |  |
| 50 | 3 | 1.08 | 396 (396) | 17.51g | 366.7 | 16.03g | 370.5 ± 0.4 | 20.81g | 16.05g ± 0.03 | 0.55s | 41% |  | 300 |  |
| 100* | 4 | 0.85 | 379 (379) | 17.54g | 356.3 | 16.13g | 359.8 ± 0.4 | 20.92g | 16.14g ± 0.03 | 0.89s | 44% |  | 300 |  |
| 200 | 5 | 0.85 | 370 (370) | 17.62g | 350.7 | 16.26g | 354.2 ± 0.3 | 21.05g | 16.25g ± 0.03 | 1.88s | 45% |  | 300 |  |
| 300 | 6 | 0.71 | 364 (364) | 17.37g | 348.4 | 16.41g | 351.5 ± 0.3 | 21.27g | 16.48g ± 0.04 | 8.52s | 46% |  |  |  |
| 500 | 7 | 0.81 | 362 (362) | 18.20g | 346.8 | 17.03g | 349.9 ± 0.3 | 21.53g | 17.11g ± 0.03 | 40.37s | 43% |  |  |  |
| 1000 | 8 | 0.53 | 348 (348) | 20.08g | 336.6 | 19.09g | 339.4 ± 0.2 | 23.58g | 19.13g ± 0.03 | 19.24s | 43% |  |  |  |
| 2000 | 9 | 0.82 | 357 (357) | 21.62g | 339.6 | 20.15g | 343.8 ± 0.3 | 24.65g | 20.26g ± 0.03 |  | 45% | **DOMINATED** by 1000 | 1000 | 1000 |
| 5000 | 10 | 0.69 | 327 (327) | 36.08g | 313.0 | 34.17g | 313.0 ± 0.2 | 38.87g | 34.09g ± 0.05 | 56.55s | 44% |  |  |  |
| 100000 | 11 | 0.00 | 306 (306) | 64.42g | 301.7 | 63.22g | 301.7 ± 0.1 | 68.59g | 63.24g ± 0.03 | 258.76s | 30% |  |  |  |

### Cooking

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 1.09 | 680 (680) | 2.75g | 572.5 | 2.60g | 572.5 ± 2.8 | 8.08g | 2.48g ± 0.01 | start | 41% |  |  |  |
| 25 | 2 | 1.03 | 401 (401) | 2.84g | 371.9 | 2.70g | 372.2 ± 0.7 | 8.82g | 2.67g ± 0.01 | 0.09s | 44% |  |  |  |
| 50 | 3 | 0.70 | 373 (373) | 2.91g | 353.7 | 2.80g | 353.6 ± 0.6 | 8.93g | 2.78g ± 0.01 | 0.60s | 44% |  |  |  |
| 100* | 4 | 0.69 | 369 (369) | 2.92g | 351.8 | 2.83g | 351.5 ± 0.6 | 9.01g | 2.80g ± 0.01 | 1.16s | 45% |  |  |  |
| 200 | 5 | 0.24 | 354 (354) | 3.05g | 345.8 | 3.00g | 346.0 ± 0.6 | 9.30g | 3.00g ± 0.01 | 3.62s | 48% |  |  |  |
| 300 | 6 | 0.52 | 311 (311) | 4.26g | 303.6 | 4.19g | 303.6 ± 0.1 | 7.76g | 4.19g ± 0.00 | 2.81s | 24% |  | 1000 |  |
| 500 | 6 | 0.52 | 311 (311) | 4.26g | 303.6 | 4.19g | 303.6 ± 0.1 | 7.76g | 4.19g ± 0.00 |  | 24% |  | 1000 |  |
| 1000 | 7 | 0.00 | 307 (307) | 4.22g | 303.6 | 4.20g | 303.6 ± 0.1 | 7.77g | 4.20g ± 0.00 | 5.52s | 48% |  |  |  |
| 2000 | 8 | 0.00 | 305 (305) | 5.30g | 302.2 | 5.28g | 302.2 ± 0.1 | 9.24g | 5.27g ± 0.00 | 78.57s | 35% |  |  |  |
| 5000 | 8 | 0.00 | 305 (305) | 5.30g | 302.2 | 5.28g | 302.2 ± 0.1 | 9.24g | 5.27g ± 0.00 |  | 35% |  |  |  |
| 100000 | 8 | 0.00 | 305 (305) | 5.30g | 302.2 | 5.28g | 302.2 ± 0.1 | 9.24g | 5.27g ± 0.00 |  | 35% |  |  |  |

### Tailoring

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 1.31 | 2339 (1677) | 388.70g | 1929.0 | 322.94g | 2120.4 ± 5.1 | 488.11g | 257.86g ± 1.06 |  | 39% | by 100 (within noise) | 2000 | 1000 |
| 25 | 2 | 1.22 | 1788 (1779) | 380.85g | 1532.2 | 321.01g | 1742.1 ± 0.8 | 475.13g | 255.08g ± 1.03 | start | 45% |  | 2000 | 1000 |
| 50 | 3 | 1.31 | 1798 (1789) | 384.30g | 1530.7 | 320.98g | 1748.8 ± 0.8 | 478.16g | 256.82g ± 1.07 |  | 37% | by 100 (within noise) | 2000 | 1000 |
| 100* | 4 | 1.17 | 1574 (1565) | 378.77g | 1362.4 | 320.97g | 1533.4 ± 1.3 | 474.15g | 256.12g ± 1.14 | 0.50s | 58% |  | 2000 | 1000 |
| 200 | 5 | 1.25 | 1558 (1544) | 389.53g | 1320.2 | 326.14g | 1507.0 ± 1.1 | 485.07g | 259.04g ± 1.12 |  | 47% | by 300 (within noise) | 2000 | 1000 |
| 300 | 6 | 1.33 | 1502 (1488) | 377.17g | 1269.1 | 314.83g | 1450.3 ± 1.1 | 486.45g | 258.96g ± 1.17 | 3.41s | 42% |  | 2000 | 1000 |
| 500 | 7 | 1.25 | 1487 (1473) | 373.74g | 1267.8 | 315.00g | 1439.0 ± 1.1 | 484.51g | 259.04g ± 1.15 | 0.73s | 45% |  | 2000 | 1000 |
| 1000 | 8 | 1.06 | 1219 (1198) | 336.07g | 1073.2 | 289.35g | 1184.4 ± 0.9 | 455.95g | 276.46g ± 1.36 | 6.84s | 42% |  | 2000 |  |
| 2000 | 9 | 0.87 | 1101 (1056) | 330.50g | 998.7 | 293.33g | 1069.1 ± 1.3 | 449.95g | 283.86g ± 1.33 | 6.42s | 45% |  |  |  |
| 5000 | 10 | 0.95 | 1042 (1013) | 368.32g | 929.5 | 324.14g | 1010.1 ± 1.1 | 489.94g | 318.84g ± 1.28 | 59.33s | 45% |  |  |  |
| 100000 | 11 | 0.98 | 958 (938) | 524.90g | 860.6 | 494.23g | 926.7 ± 1.0 | 652.13g | 491.10g ± 0.75 | 206.45s | 38% |  |  |  |

### Engineering

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 8.00 | 5284 (2754) | 35.91g | 1636.5 | 24.68g | 1708.6 ± 11.1 | 93.99g | 16.05g ± 0.10 | start | 68% |  | 50 | 50 |
| 25 | 2 | 0.94 | 578 (393) | 25.48g | 515.4 | 24.08g | 525.9 ± 1.3 | 48.06g | 22.68g ± 0.03 | 0.56s | 41% |  |  |  |
| 50 | 3 | 1.05 | 562 (374) | 25.61g | 499.4 | 24.19g | 508.0 ± 1.2 | 47.59g | 23.00g ± 0.03 | 1.75s | 36% |  |  |  |
| 100* | 4 | 5.27 | 606 (597) | 33.68g | 404.6 | 27.16g | 511.3 ± 0.7 | 49.22g | 25.60g ± 0.03 |  | 100% | **DOMINATED** by 50 | 50 |  |
| 200 | 5 | 2.61 | 431 (421) | 30.68g | 348.7 | 27.48g | 371.9 ± 0.4 | 49.75g | 25.77g ± 0.02 | 2.03s | 7% |  |  |  |
| 300 | 5 | 2.61 | 431 (421) | 30.68g | 348.7 | 27.48g | 371.9 ± 0.4 | 49.75g | 25.77g ± 0.02 |  | 7% |  |  |  |
| 500 | 6 | 2.61 | 374 (364) | 32.89g | 322.5 | 29.93g | 331.0 ± 0.3 | 62.79g | 30.06g ± 0.03 | 10.52s | 7% |  |  |  |
| 1000 | 7 | 0.89 | 337 (335) | 34.12g | 322.5 | 33.09g | 321.5 ± 0.3 | 73.71g | 32.75g ± 0.03 | 28.10s | 49% |  |  |  |
| 2000 | 8 | 0.85 | 379 (337) | 35.62g | 363.9 | 34.54g | 342.0 ± 0.3 | 73.81g | 34.26g ± 0.03 |  | 52% | **DOMINATED** by 500 | 500 | 200 |
| 5000 | 9 | 0.85 | 366 (324) | 36.67g | 353.5 | 35.63g | 331.9 ± 0.2 | 70.55g | 35.38g ± 0.03 |  | 47% | **DOMINATED** by 500 | 1000 | 200 |
| 100000 | 10 | 0.71 | 353 (321) | 195.20g | 342.2 | 177.16g | 320.5 ± 0.2 | 225.21g | 176.98g ± 0.67 | 15848.82s | 41% |  | 1000 | 500 |

### Enchanting

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 1.03 | 781 (777) | 58.90g | 641.0 | 51.80g | 635.8 ± 3.2 | 73.72g | 23.92g ± 0.36 | start | 45% |  |  |  |
| 25 | 2 | 1.14 | 448 (444) | 60.33g | 399.4 | 52.23g | 395.7 ± 0.7 | 67.78g | 37.48g ± 0.24 | 5.64s | 39% |  | 500 |  |
| 50 | 3 | 1.10 | 425 (421) | 60.34g | 385.0 | 52.37g | 381.7 ± 0.6 | 67.11g | 38.89g ± 0.23 | 10.11s | 42% |  | 500 |  |
| 100* | 4 | 1.10 | 420 (416) | 60.39g | 381.8 | 52.43g | 378.6 ± 0.7 | 66.88g | 39.06g ± 0.23 | 5.46s | 40% |  | 500 |  |
| 200 | 5 | 1.10 | 406 (402) | 60.58g | 371.1 | 52.61g | 367.9 ± 0.6 | 65.93g | 40.02g ± 0.22 | 8.99s | 41% |  | 500 |  |
| 300 | 6 | 0.98 | 379 (375) | 59.94g | 352.6 | 53.09g | 349.0 ± 0.4 | 65.20g | 43.61g ± 0.22 | 19.01s | 42% |  | 500 |  |
| 500 | 7 | 0.86 | 364 (360) | 59.56g | 343.4 | 53.92g | 339.6 ± 0.4 | 65.25g | 45.80g ± 0.20 | 23.23s | 45% |  |  |  |
| 1000 | 8 | 0.82 | 357 (353) | 61.11g | 338.5 | 55.44g | 334.8 ± 0.4 | 64.50g | 55.24g ± 0.21 | 199.33s | 39% |  |  |  |
| 2000 | 9 | 0.72 | 354 (350) | 62.56g | 336.4 | 56.85g | 332.7 ± 0.4 | 63.94g | 56.68g ± 0.21 | 68.72s | 39% |  |  |  |
| 5000 | 10 | 0.72 | 350 (346) | 70.73g | 334.4 | 64.79g | 330.2 ± 0.4 | 72.63g | 64.30g ± 0.21 | 304.15s | 37% |  |  |  |
| 100000 | 11 | 0.00 | 310 (306) | 104.67g | 305.7 | 102.46g | 301.8 ± 0.1 | 101.98g | 101.98g ± 0.06 | 132.70s | 26% |  |  |  |

## Against `tests/out/frontier.csv`

That run measured Core/Solver.lua 70f7cc91; this one 1adb7c1a. Per profession, each run's own shipped setting
(played crafts / played net), and how many settings are DOMINATED on played numbers in each.

| profession | then | now | change | DOMINATED then | now |
|:---|:---|:---|:---|---:|---:|
| First Aid | 346 / 0.62g | 346 / 0.62g | +0 crafts, +0.00g | 2 | 2 |
| Blacksmithing | 506 / 198.74g | 506 / 198.74g | +0 crafts, +0.00g | 0 | 0 |
| Leatherworking | 360 / 62.45g | 349 / 61.73g | -10 crafts, -0.72g | 0 | 0 |
| Alchemy | 360 / 16.14g | 360 / 16.14g | +0 crafts, +0.00g | 1 | 1 |
| Cooking | 358 / 3.42g | 352 / 2.80g | -6 crafts, -0.61g | 0 | 0 |
| Tailoring | 1281 / 349.18g | 1533 / 256.12g | +253 crafts, -93.06g | 0 | 0 |
| Engineering | 511 / 25.60g | 511 / 25.60g | +0 crafts, +0.00g | 3 | 3 |
| Enchanting | 379 / 39.06g | 379 / 39.06g | +0 crafts, +0.00g | 0 | 0 |
| **all** | 4101 / 695.20g | 4337 / 600.81g | +236 crafts, -94.39g | | |

