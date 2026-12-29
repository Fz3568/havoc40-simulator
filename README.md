# Havoc 40 simulator

Plays whole rank-40 Havoc missions outside the game, on Darktide's own Lua scripts (1.14.3), with four players built from real
loadouts. Use it to compare builds: every build plays the same missions, with the same team-mates and the same luck.

The work runs on GitHub's machines (see "Where it runs"). This repository is public, so the data, the builds under test and the results
are encrypted (see "What is encrypted"). A hobby project, not connected to Fatshark or Games Workshop.

## Comparing builds

    py -3.13 -E -m h40.compare mine community:12:3 -n 60
    py -3.13 -E -m h40.compare A.json B.json --skill 1 --team-skill 0 --coordination -1 --faction renegade --mutators rotten_armor,poxwalker_spewers

| option | meaning |
|---|---|
| build | a JSON file (format in `h40/builds.py`), `mine` (your last logged run), `mine:<run id>`, or `community:<match>:<slot>` |
| `-n` | missions per build. 60 separates clear differences; use 150+ for close ones |
| `--skill`, `--team-skill` | how well you / your team-mates play: 0 = typical rank-40 player, +1 = better than about 84%, -1 = worse than about 84% |
| `--coordination` | how well the four work together, same scale |
| `--team` | JSON list of three team-mates; otherwise real community teams are drawn |
| `--faction`, `--mutators` | fix the order; otherwise real rank-40 combinations are drawn |

The report gives each build's average and, for the difference, the range that holds the true value with 90% confidence. "too close to
call" means exactly that: play more missions, or accept that the builds are about equal. It also lists parts of a build that are used
but not simulated.

## What runs on the game's own code, and what does not

| Part | Source |
|---|---|
| Orders, spawner, hordes, specials, monsters, mutators, pacing | game scripts |
| Talents, blessings, perks, curios, buffs, health, toughness, wounds, corruption | game scripts |
| Weapon actions, damage, armour, crits, cleave, stagger, projectiles, flames, chain lightning, abilities | game scripts |
| Enemy attacks, their timing, reach, targeting, attack limits, suppression, dodge rules, kill effects | game scripts and data |
| Walking, line of sight, where enemies stand | **simplified**: a corridor with the real path's length and bends, no doors, ledges or furniture |
| The player at the keyboard | **a model** (`h40/lua/agent.lua`): `SKILL` and `COORD` tables |
| How often an enemy that could strike really does (`press` in `h40/sim.py`) | **fitted**, see below |

**Whom the players go for** (rules from an experienced Havoc 40 player): whatever is closest comes first. Up close, ragers, maulers,
crushers, trappers, mutants and poxbursters come before the horde around them and before far away specials and elites; with somebody at
one's throat, anything beyond 14 m waits (for builds with a strong gun or staff: with two or more). Those builds also look further, because
real Psykers and Veterans kill the most specials. Better players look a little further and pick the pressing target more often.

**Team roles** come in with the coordination dial: hardly there at 0 (10%), 0.3 at +1, 0.6 at +2, 0.9 at +3. Rare in ordinary groups,
common in well drilled ones.

| role | who | what changes |
|---|---|---|
| sniper | Veteran | gunners, reapers, snipers, trappers, bombers and flamers first; mutants and bursters less; a burster only when its blast (6 m) hits no team-mate |
| horde | Psyker | thins the crowd: groaners and light gunmen before elites |
| guard | Ogryn | staggers and pushes more, taunts for the others too, stands by whoever is pressed hardest |
| boss | the fourth | monsters and captains first, helps the guard, quicker to help the others up |

A second player of a class, or a missing class, is filled by who suits best (`A.duties` in `agent.lua`). To switch roles alone:
`"cfg":{"coord_values":{"roles":0}}`, 0 to 1.

## How it was fitted, and how well it matches

Real players: 300 rank-40 missions, 1,074 player runs over 5 minutes (community dump). Simulated: 240 missions of real community teams
with random skill and coordination, 2026-12-29, two batches of 120 (`diag/fit.py`, `diag/validate.py`). Between them only the choice of
attacks for weapons that run hot and the powering-up of weapons changed; the second batch was drawn fresh.

Fitted by hand on totals only: how often enemies get a blow in (`press`: trash, elites, bosses, guns, hazards, grabs), walking speeds,
the share of packs a group walks past (`bypass`), station places, the strength of the two dials (`diag/spread.py`), how long an ability
lies ready, the rhythm of melee (bursts and breathers, after one player's combat logs) and the typical player's dodge and reaction
values. **Nothing was fitted per class, weapon or talent.**

| per player and minute | sim | real |
|---|---|---|
| damage, bosses included (thousand), 10/25/50/75/90% of players | 19 / 25 / 34 / 45 / 57 | 16 / 25 / 35 / 46 / 60 |
| melee damage, same | 2 / 7 / 13 / 20 / 26 | 0 / 2 / 12 / 20 / 28 |
| ranged damage, same | 0.5 / 1 / 3 / 12 / 22 | 0.1 / 1 / 4 / 13 / 25 |
| kills, same | 11 / 15 / 20 / 28 / 37 | 8 / 12 / 19 / 27 / 39 |
| health lost, same | 6 / 10 / 17 / 27 / 40 | 10 / 15 / 23 / 35 / 52 |
| caught by mutant / hound / trapper | 0.09 / 0.06 / 0.04 | 0.12 / 0.04 / 0.03 |
| downs from bullets / elite melee / horde / bosses / fire | 32 / 25 / 10 / 16 / 8% | 36 / 25 / 15 / 13 / 8% |

| whole missions | sim | real |
|---|---|---|
| enemies killed in a won run | 3,516 | 3,407 |
| of these trash / elites / specials | 2,557 / 568 / 377 | 2,520 / 555 / 356 |
| minutes a won run takes | 39 | 33 |
| minutes until a lost run ends (runs over 5 min) | 11.6 | 13.6 |
| **runs won (runs over 5 min)** | **39%** | **33%** |

How well differences between groups come out (r = correlation with the real medians, 1 = perfect):

| | 8 classes | 38 class + melee weapon | 30 class + ranged weapon |
|---|---|---|---|
| all damage | 0.73 | 0.68 | 0.43 |
| melee damage | 0.92 | 0.80 | 0.82 |
| ranged damage | 0.99 | 0.86 | 0.79 |
| elite kills | 0.88 | 0.80 | 0.63 |
| special kills | 0.48 | 0.41 | 0.18 |
| health lost | 0.76 | 0.36 | 0.33 |

The comparison itself was checked on 2026-12-29 (60 missions per build, skill +1): of three Skitarius builds, the one without blessings,
perks and curios came out clearly worst (15 points less of the mission than the best, a third less damage, more downs), while two real
builds of the same player were too close to call on progress, survival and wins.

**Mind the definitions in the uploads:** `total_damage` leaves bosses out, `melee_damage` and `ranged_damage` include them. Always compare
with `all_damage` (added when the data is loaded).

## Limits

- **It cannot tell real winning teams from losing ones by their builds** (48%, a coin flip, over 240 missions). Skill matters more, and the
  real players' skill is unknown. Use it to compare builds in the same seat, not to predict who wins.
- **Classes differ by about 19% from real damage**: Ogryn +25%, Arbites +24%, Veteran +16%, Skitarius +6%, Sister -12%, Psyker -15%, Hive
  Scum -23%, Zealot -29%. Comparisons inside one class are safer than across classes.
- Weapons furthest off (`diag/weapfit.py`): shields of Ogryn and Arbites about +50% (real owners block and taunt more), lightning staff and
  thunder hammer about -40%, Zealot's flamer -30%.
- **The coordination dial is an assumption.** Nothing in the data says how good real groups at +2 are. Team roles alone made no
  measurable difference (45 missions: 81% against 83% of the map).
- All simulated teams kill at the same pace; real ones differ a lot. Won runs take 6 minutes longer than real ones.
- `press` is low (0.2: an enemy with a chance to strike takes one in five). It stands for everything the corridor leaves out: doors, ledges,
  detours, crowding, target changes. Builds that live off specific terrain or positions cannot be judged.
- Not simulated: barrels and other hazards, stims other than corruption, the Sister's buff-drone pulses, friendly blocking of shots, dashes
  (Chordclaw, syringe and charges strike without the leap).
- Objective timing is assumed (`missions.py`, `ARENAS`).
- Runs with the same seed are not identical, only statistically the same. Very rarely a mission never ends; it is given up and reported.

## Where it runs

`h40/cloud.py` starts the workflow `.github/workflows/sim.yml`. It downloads the game scripts from the public mirror, plays the missions
on several machines at once and sends back one encrypted report, which is opened on your computer. Standard machines cost nothing for
public repositories; keep runs to a sensible size all the same. Push changes first: the run uses the code that is on GitHub.

    py -3.13 -E -m h40.cloud start '{"tests":true}' 5      # prints the number of the run
    py -3.13 -E -m h40.cloud wait <run>                    # prints its report
    py -3.13 -E -m h40.cloud fetch <run>                   # every part, for diag/

With `--local` everything stays on this computer: one process, and `h40/cool.py` rests between slices and stops at 62 C. That still
warmed a laptop with a weak fan above 70 C at times.

## What is encrypted

`data.bin` holds the folder `data/`: the community runs (they belong to the site below), map paths and item names read from the game, and
average kills from logged runs. `h40/vault.py` packs and opens it (AES-256). What a run is asked to do and everything it prints or saves
are encrypted the same way; the public logs only say "finished" or "failed". The key is the repository secret `H40_KEY` and a file
outside the repository. The workflow starts by hand only, and only its unlock and lock steps get the key.

- After changing anything in `data/`: `py -3.13 -E -m h40.vault pack`, then commit `data.bin`. `data/` itself is ignored by git.
- Without the key: get the run dump from the site ("Download all runs") for `h40.community`, build the rest from your own game with
  `h40.levels` and `h40.traitmap`, write `data/real_kills.json`, set a key of your own and pack.

## Tests

    py -3.13 -E -m h40.cloud start '{"tests":true}' 5                 # tests/test_fight.py on GitHub, split over 5 machines
    py -3.13 -E tests/test_core.py [orders|spawner|builds|damage]     # local, 10-60 s each

`tests/test_fight.py` guards the mistakes found while building this: enemies freezing 5-7 m away, suppressed shooters staying awake for
good, kills giving no toughness and no kill talents, slides not counting as dodges, unpaired comparisons, abilities that never go off, a
rescue taking 35% of the maximum health away every time, packs that could not be passed by, and players who never pause.

## Files

`h40/lua/`: `env` engine layer - `world` level, managers, deaths - `player`, `players` a player and what can happen to one - `combat` hits -
`driver` swings, shots, flames - `things` projectiles, liquids - `enemies` enemy behaviour - `policy` what a weapon can do (bench) - `agent`
the person playing - `areas` companions, fields, smoke - `mission` a whole run - `fast` quicker buff sums, same results

`h40/`: `sim` one mission - `batch` many - `calib` against real players - `targets` what real players go through - `compare` builds -
`cloud` GitHub - `vault` encryption - `builds`, `community`, `playdata` loadouts and logs - `missions`, `havoc` maps and orders - `cool`, `quiet` care for a warm laptop

`diag/pairs.py <folder>`: two configurations of one run, mission by mission, with 90% ranges. `diag/`: one-off questions, run with `h40.cloud start` and `{"diag":"<file>","jobs":[..],"maxt":600,"cfg":{}}`; `full.py` is the overview.

Community data: Havoc guide by tadeasf, https://havoc-guide.tadeasfort.dev/stats/ (names dropped on import).
