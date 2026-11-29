# Gold against crafts: the CRAFT_TIME frontier

Written by `tests/frontier.lua`; every number is in `frontier.csv`. Do not edit: run it again.

- Addon measured: `/home/user/wow-soullink/.lab/extract/addon/ProjectIncome` (Core/Solver.lua 70f7cc91, 107279 bytes; Data/Recipes.lua e3a6c262; Data/Items.lua 79868552)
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
| 0 | 10219 (7197) | 825.37g | 6645.1 | 741.18g | 6829.1 ± 12.8 | 1429.72g | 660.15g ± 0.79 | start |  | 300 | 300 |
| 25 | 4826 (4610) | 803.72g | 4308.9 | 737.08g | 4503.5 ± 2.4 | 1354.44g | 685.87g ± 0.78 | 1.11s |  | 300 |  |
| 50 | 4672 (4455) | 802.75g | 4205.3 | 737.26g | 4386.2 ± 2.2 | 1348.49g | 688.37g ± 0.76 | 2.13s |  | 300 |  |
| 100* | 4408 (4381) | 816.39g | 3841.9 | 741.29g | 4101.1 ± 1.7 | 1362.06g | 695.20g ± 0.76 | 2.39s |  | 300 | 300 |
| 200 | 4085 (4052) | 816.60g | 3666.7 | 748.10g | 3832.5 ± 1.5 | 1369.65g | 699.77g ± 0.78 | 1.70s |  | 300 | 300 |
| 300 | 3845 (3817) | 796.81g | 3506.3 | 740.59g | 3642.1 ± 1.3 | 1379.33g | 709.28g ± 0.79 | 4.99s |  |  |  |
| 500 | 3735 (3707) | 815.67g | 3424.5 | 753.86g | 3549.0 ± 1.3 | 1397.70g | 726.76g ± 0.80 | 18.79s |  | 1000 |  |
| 1000 | 3576 (3549) | 812.13g | 3356.6 | 763.43g | 3454.2 ± 1.3 | 1410.08g | 745.01g ± 0.84 | 19.24s |  |  |  |
| 2000 | 3528 (3415) | 823.69g | 3336.3 | 779.27g | 3380.5 ± 1.4 | 1406.15g | 763.44g ± 0.80 | 25.02s |  |  |  |
| 5000 | 3398 (3305) | 897.46g | 3203.5 | 843.84g | 3257.9 ± 1.1 | 1462.00g | 830.79g ± 0.78 | 54.94s |  |  |  |
| 100000 | 3169 (3113) | 1435.31g | 3029.1 | 1369.56g | 3069.6 ± 1.1 | 1881.86g | 1365.91g ± 1.04 | 284.16s |  |  |  |

### Moving CRAFT_TIME from 100 (these totals, played)

| to | crafts | net gold | gross gold | one craft fewer costs / one craft more saves |
|---:|---:|---:|---:|---:|
| 0 | +2728 | -35.05g | +67.66g | 1.28s |
| 25 | +402 | -9.32g | -7.62g | 2.32s |
| 50 | +285 | -6.82g | -13.57g | 2.39s |
| 200 | -269 | +4.57g | +7.59g | 1.70s |
| 300 | -459 | +14.08g | +17.27g | 3.07s |
| 500 | -552 | +31.56g | +35.64g | 5.72s |
| 1000 | -647 | +49.81g | +48.02g | 7.70s |
| 2000 | -721 | +68.24g | +44.09g | 9.47s |
| 5000 | -843 | +135.60g | +99.94g | 16.08s |
| 100000 | -1031 | +670.71g | +519.80g | 65.02s |

## Summary

Of 88 points (profession and setting), **6 are DOMINATED on played numbers** (4 more within noise), 40 on
planned numbers and 17 on the planner's own average.

- *beats shipped on both*: a setting whose route is cheaper and takes fewer crafts than the shipped one, played.
- *lowest net + time*: the setting with the lowest played net gold + 100 copper a played craft - the shipped price
  of a craft, applied to what the routes really took. The planner counts a craft that sells at a profit as free,
  never as a gain (ONE ROUTE in Solver.lua); played net counts the profit, so a setting that makes many crafts
  that sell well can come out lowest here without the planner having meant it.
- *the ends*: the cheapest and the fewest-crafts points that nothing beats, and what the crafts between them cost.

| profession | shipped (CRAFT_TIME 100): crafts / net | beats shipped on both | lowest net + time | against shipped | cheapest end | fewest-crafts end | between the ends | DOMINATED on played | on planned | on average |
|:---|:---|:---|:---|:---|:---|:---|:---|:---|:---|:---|
| First Aid | 346 / 0.62g | nothing found | 200: 341 / 0.66g | -5 crafts, +0.04g | 0: 708 / 0.59g | 5000: 308 / 3.30g | 400 fewer crafts for 2.71g more: 0.68s a craft | 2000, 100000 | 50, 200, 2000, 100000 | 2000, 100000 |
| Blacksmithing | 506 / 198.74g | nothing found | 100*: 506 / 198.74g | the shipped route | 0: 604 / 198.01g | 100000: 306 / 352.04g | 298 fewer crafts for 154.02g more: 51.76s a craft | none | 0, 25, 50, 100*, 200, 500 | 1000 |
| Leatherworking | 360 / 62.45g | nothing found | 0: 582 / 56.89g | +223 crafts, -5.56g | 0: 582 / 56.89g | 100000: 301 / 140.11g | 281 fewer crafts for 83.22g more: 29.58s a craft | none | 0, 25, 50, 100*, 200 | 0, 25 |
| Alchemy | 360 / 16.14g | nothing found | 0: 384 / 15.81g | +24 crafts, -0.33g | 0: 384 / 15.81g | 100000: 302 / 63.24g | 83 fewer crafts for 47.43g more: 57.48s a craft | 2000 | 0, 25, 50, 100*, 200, 2000 | 2000 |
| Cooking | 358 / 3.42g | nothing found | 100*: 358 / 3.42g | the shipped route | 0: 572 / 3.14g | 5000: 302 / 6.88g | 270 fewer crafts for 3.74g more: 1.39s a craft | none | none | none |
| Tailoring | 1281 / 349.18g | nothing found | 100*: 1281 / 349.18g | the shipped route | 50: 1463 / 347.54g | 100000: 927 / 491.10g | 536 fewer crafts for 143.56g more: 26.78s a craft | none | 0, 25, 50, 100*, 200, 300, 500, 1000 | 0, 25, 50, 100*, 200, 300, 500 |
| Engineering | 511 / 25.60g | 50: 508 / 23.00g (-3 crafts, -2.60g) | 0: 1489 / 13.02g | +978 crafts, -12.57g | 0: 1489 / 13.02g | 100000: 321 / 176.98g | 1168 fewer crafts for 163.95g more: 14.03s a craft | 100*, 2000, 5000 | 0, 100*, 2000, 5000, 100000 | 0, 2000, 5000, 100000 |
| Enchanting | 379 / 39.06g | nothing found | 0: 636 / 23.92g | +257 crafts, -15.14g | 0: 636 / 23.92g | 100000: 302 / 105.99g | 334 fewer crafts for 82.06g more: 24.57s a craft | none | 25, 50, 100*, 200, 300, 5000 | none |

## The shipped setting: planned against played

What the route says of itself at CRAFT_TIME 100 against what following it took. Here `crafts` are the steps'
own crafts, as `route.crafts` counts them, so that shown and played compare. `profit`: what the steps that
sell for more than they cost bring in a run - the plan counts such a craft as free, never as a gain, so its
gold is over the played net by that much before anything else.

| profession | z | crafts: shown | average | played | shown is | gold: planned | average | played net | planned is | average is | profit | shopping list | played gross | list is | list short |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| First Aid | 0.62 | 361 | 346.6 | 346.4 | +4.2% | 0.63g | 0.62g | 0.62g | +1.3% | -0.0% | 0.00g | 11.99g | 11.52g | +4.0% | 43.0% |
| Blacksmithing | 1.69 | 551 | 473.3 | 501.3 | +9.9% | 214.46g | 197.65g | 198.74g | +7.9% | -0.5% | 0.16g | 509.02g | 445.06g | +14.4% | 55.0% |
| Leatherworking | 0.74 | 385 | 358.5 | 359.6 | +7.1% | 75.13g | 68.51g | 62.45g | +20.3% | +9.7% | 5.98g | 257.95g | 236.05g | +9.3% | 52.6% |
| Alchemy | 0.85 | 379 | 356.3 | 359.5 | +5.4% | 17.54g | 16.13g | 16.14g | +8.6% | -0.0% | 0.01g | 22.64g | 20.92g | +8.2% | 44.4% |
| Cooking | 0.82 | 379 | 357.6 | 358.0 | +5.9% | 3.48g | 3.44g | 3.42g | +2.0% | +0.8% | 0.03g | 5.11g | 5.03g | +1.6% | 48.4% |
| Tailoring | 1.28 | 1313 | 1150.8 | 1271.4 | +3.3% | 411.08g | 375.35g | 349.18g | +17.7% | +7.5% | 30.22g | 558.27g | 527.38g | +5.9% | 54.4% |
| Engineering | 5.27 | 597 | 396.9 | 503.3 | +18.6% | 33.68g | 27.16g | 25.60g | +31.6% | +6.1% | 3.21g | 55.99g | 49.22g | +13.7% | 100.0% |
| Enchanting | 1.10 | 416 | 377.8 | 374.6 | +11.1% | 60.39g | 52.43g | 39.06g | +54.6% | +34.2% | 13.37g | 77.11g | 66.88g | +15.3% | 39.8% |
| **all** | | 4381 | 3817.7 | 4074.1 | +7.5% | 816.39g | 741.29g | 695.20g | +17.4% | +6.6% | 52.97g | 1498.08g | 1362.06g | +10.0% | |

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
| 100000 | 11 | 0.49 | 313 (313) | 362.85g | 306.0 | 351.89g | 306.1 ± 0.1 | 520.80g | 352.04g ± 0.21 | 227.93s | 41% |  |  |  |

### Leatherworking

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 1.38 | 658 (648) | 80.83g | 538.7 | 69.88g | 582.4 ± 1.8 | 240.31g | 56.89g ± 0.18 | start | 52% |  | 300 | 100 |
| 25 | 2 | 0.72 | 476 (463) | 75.20g | 438.2 | 68.36g | 449.1 ± 0.9 | 232.34g | 59.06g ± 0.19 | 1.63s | 55% |  | 300 | 50 |
| 50 | 3 | 0.88 | 439 (428) | 74.90g | 406.5 | 68.10g | 411.9 ± 0.6 | 229.05g | 60.41g ± 0.18 | 3.61s | 61% |  | 300 |  |
| 100* | 4 | 0.74 | 385 (385) | 75.13g | 358.5 | 68.51g | 359.8 ± 0.5 | 236.05g | 62.45g ± 0.18 | 3.92s | 53% |  | 300 |  |
| 200 | 5 | 0.71 | 381 (381) | 75.20g | 357.0 | 68.77g | 357.7 ± 0.4 | 235.77g | 62.80g ± 0.17 | 16.10s | 48% |  | 300 |  |
| 300 | 6 | 0.70 | 358 (358) | 73.17g | 339.6 | 68.90g | 339.1 ± 0.4 | 236.15g | 65.78g ± 0.18 | 16.09s | 44% |  |  |  |
| 500 | 7 | 0.70 | 354 (354) | 73.43g | 336.1 | 69.17g | 336.6 ± 0.4 | 236.74g | 66.57g ± 0.18 | 30.92s | 46% |  |  |  |
| 1000 | 8 | 0.61 | 342 (342) | 74.24g | 326.7 | 69.98g | 326.6 ± 0.3 | 233.83g | 67.60g ± 0.17 | 10.32s | 47% |  |  |  |
| 2000 | 9 | 0.33 | 332 (332) | 74.91g | 321.9 | 70.97g | 322.2 ± 0.3 | 232.78g | 69.04g ± 0.18 | 33.38s | 50% |  |  |  |
| 5000 | 10 | 0.27 | 317 (317) | 81.77g | 309.9 | 77.71g | 309.9 ± 0.2 | 231.14g | 76.01g ± 0.17 | 56.49s | 45% |  |  |  |
| 100000 | 11 | 0.00 | 304 (304) | 142.26g | 301.0 | 140.06g | 301.0 ± 0.1 | 263.27g | 140.11g ± 0.10 | 718.59s | 32% |  |  |  |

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
| 0 | 1 | 0.99 | 669 (669) | 3.31g | 571.9 | 3.26g | 572.1 ± 2.8 | 5.33g | 3.14g ± 0.00 | start | 44% |  |  |  |
| 25 | 2 | 0.93 | 417 (417) | 3.36g | 386.0 | 3.31g | 385.9 ± 0.7 | 4.64g | 3.26g ± 0.00 | 0.06s | 44% |  |  |  |
| 50 | 3 | 0.69 | 383 (383) | 3.45g | 363.4 | 3.41g | 363.3 ± 0.7 | 4.84g | 3.38g ± 0.00 | 0.52s | 52% |  |  |  |
| 100* | 4 | 0.82 | 379 (379) | 3.48g | 357.6 | 3.44g | 358.0 ± 0.6 | 5.03g | 3.42g ± 0.00 | 0.67s | 48% |  |  |  |
| 200 | 5 | 0.69 | 322 (322) | 4.19g | 311.0 | 4.14g | 311.0 ± 0.2 | 6.86g | 4.11g ± 0.00 | 1.48s | 37% |  |  |  |
| 300 | 6 | 0.52 | 318 (318) | 4.23g | 309.3 | 4.18g | 309.3 ± 0.2 | 6.88g | 4.15g ± 0.00 | 2.52s | 46% |  |  |  |
| 500 | 7 | 0.23 | 309 (309) | 4.38g | 303.9 | 4.36g | 303.9 ± 0.1 | 6.87g | 4.31g ± 0.00 | 2.87s | 42% |  |  |  |
| 1000 | 8 | 0.00 | 307 (307) | 4.84g | 303.6 | 4.81g | 303.6 ± 0.1 | 7.24g | 4.77g ± 0.00 | 159.05s | 48% |  |  |  |
| 2000 | 8 | 0.00 | 307 (307) | 4.84g | 303.6 | 4.81g | 303.6 ± 0.1 | 7.24g | 4.77g ± 0.00 |  | 48% |  |  |  |
| 5000 | 9 | 0.00 | 305 (305) | 6.95g | 302.2 | 6.93g | 302.2 ± 0.1 | 8.57g | 6.88g ± 0.00 | 154.20s | 35% |  |  |  |
| 100000 | 9 | 0.00 | 305 (305) | 6.95g | 302.2 | 6.93g | 302.2 ± 0.1 | 8.57g | 6.88g ± 0.00 |  | 35% |  |  |  |

### Tailoring

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 1.22 | 2059 (1403) | 414.14g | 1732.9 | 378.32g | 1854.2 ± 5.0 | 536.73g | 348.74g ± 0.64 |  | 38% | by 50 (within noise) | 2000 | 1000 |
| 25 | 2 | 1.08 | 1501 (1492) | 405.96g | 1328.1 | 375.39g | 1465.2 ± 1.0 | 523.97g | 347.91g ± 0.69 |  | 46% | by 50 (within noise) | 2000 | 1000 |
| 50 | 3 | 1.08 | 1501 (1492) | 405.92g | 1326.6 | 375.36g | 1462.7 ± 0.9 | 523.41g | 347.54g ± 0.67 | start | 45% |  | 2000 | 1000 |
| 100* | 4 | 1.28 | 1322 (1313) | 411.08g | 1158.3 | 375.35g | 1280.7 ± 0.8 | 527.38g | 349.18g ± 0.67 | 0.90s | 54% |  | 2000 | 1000 |
| 200 | 5 | 1.18 | 1274 (1260) | 413.23g | 1116.1 | 380.51g | 1230.5 ± 0.9 | 532.86g | 351.33g ± 0.70 | 4.30s | 45% |  | 2000 | 1000 |
| 300 | 6 | 1.17 | 1212 (1198) | 400.59g | 1065.0 | 369.21g | 1170.9 ± 0.9 | 534.86g | 351.94g ± 0.71 | 1.02s | 44% |  | 2000 | 1000 |
| 500 | 7 | 1.22 | 1202 (1188) | 399.63g | 1060.0 | 369.39g | 1162.1 ± 0.9 | 533.00g | 352.09g ± 0.72 | 1.63s | 43% |  | 2000 | 1000 |
| 1000 | 8 | 1.06 | 1166 (1145) | 396.09g | 1040.6 | 368.72g | 1134.2 ± 1.0 | 530.30g | 352.91g ± 0.77 | 2.94s | 42% |  | 2000 |  |
| 2000 | 9 | 0.84 | 1076 (1031) | 395.05g | 982.6 | 372.01g | 1043.6 ± 1.1 | 525.82g | 358.68g ± 0.73 | 6.37s | 49% |  |  |  |
| 5000 | 10 | 1.07 | 1036 (1007) | 429.91g | 922.1 | 399.53g | 998.1 ± 0.9 | 563.39g | 388.97g ± 0.70 | 66.63s | 42% |  |  |  |
| 100000 | 11 | 0.98 | 958 (938) | 524.90g | 860.6 | 494.23g | 926.7 ± 1.0 | 652.13g | 491.10g ± 0.75 | 143.02s | 38% |  |  |  |

### Engineering

| CRAFT_TIME | route | z | planned crafts | planned gold | average crafts | average gold | played crafts | played gross | played net | per craft saved | list short | beaten on played | on planned | on average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|:---|:---|
| 0 | 1 | 8.00 | 4097 (1750) | 35.91g | 1500.3 | 24.68g | 1488.9 ± 9.9 | 83.24g | 13.02g ± 0.12 | start | 68% |  | 50 | 50 |
| 25 | 2 | 0.94 | 578 (393) | 25.48g | 515.4 | 24.08g | 525.9 ± 1.3 | 48.06g | 22.68g ± 0.03 | 1.00s | 41% |  |  |  |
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
| 5000 | 10 | 0.91 | 355 (351) | 71.59g | 335.8 | 64.34g | 331.8 ± 0.4 | 72.24g | 63.88g ± 0.22 | 756.30s | 29% |  | 2000 |  |
| 100000 | 11 | 0.00 | 310 (306) | 108.68g | 305.7 | 106.47g | 301.8 ± 0.1 | 105.99g | 105.99g ± 0.06 | 140.60s | 26% |  |  |  |

