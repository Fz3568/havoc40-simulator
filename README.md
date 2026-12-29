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
| build | a JSON file (format in `h40/builds.py`), `mine` (the last logged run), `mine:<run id>`, or `community:<match>:<slot>` |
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

**Whom the players go for:** whatever is closest comes first. Up close, ragers, maulers,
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

Real players: 300 rank-40 missions, 1,074 player runs over 5 minutes (community dump). Simulated: 120 missions of real community teams
with random skill and coordination, 2026-12-29 (`diag/fit.py`, `diag/validate.py`, `diag/weapfit.py`), drawn after the last change.

Fitted by hand on totals only: how often enemies get a blow in (`press`: trash, elites, bosses, guns, hazards, grabs), walking speeds,
the share of packs a group walks past (`bypass`), station places, the strength of the two dials (`diag/spread.py`), how long an ability
lies ready, the rhythm of melee (bursts and breathers), how far a swing reaches (`D.SWEEP_REACH`) and the
typical player's dodge and reaction values. **No number was fitted for a class, weapon or talent.** Where a weapon was off, the reason
was looked for and written as a habit that holds for everybody (staff users keep to their staff, scarce ammunition is saved for bosses
and elites, flamers are drawn for hordes, a build made for bosses goes for the boss, a power mode that is on is not pressed again).

| per player and minute | sim | real |
|---|---|---|
| damage, bosses included (thousand), 10/25/50/75/90% of players | 20 / 26 / 33 / 46 / 62 | 16 / 25 / 35 / 46 / 60 |
| melee damage, same | 2 / 7 / 13 / 19 / 26 | 0 / 2 / 12 / 20 / 28 |
| ranged damage, same | 0.8 / 2 / 4 / 11 / 22 | 0.1 / 1 / 4 / 13 / 25 |
| kills, same | 10 / 14 / 19 / 28 / 42 | 8 / 12 / 19 / 27 / 39 |
| health lost, same | 6 / 11 / 17 / 26 / 38 | 10 / 15 / 23 / 35 / 52 |
| caught by mutant / hound / trapper | 0.08 / 0.06 / 0.04 | 0.12 / 0.04 / 0.03 |
| downs from bullets / elite melee / horde / bosses / fire | 35 / 23 / 12 / 13 / 7% | 36 / 25 / 15 / 13 / 8% |

| whole missions | sim | real |
|---|---|---|
| enemies killed in a won run | 3,495 | 3,407 |
| of these trash / elites / specials | 2,578 / 550 / 364 | 2,520 / 555 / 356 |
| minutes a won run takes | 36 | 33 |
| minutes until a lost run ends (runs over 5 min) | 14.4 | 13.6 |
| **runs won (runs over 5 min)** | **32%** | **33%** |

How well differences between groups come out (r = correlation with the real medians, 1 = perfect):

| | 8 classes | 34 class + melee weapon | 29 class + ranged weapon |
|---|---|---|---|
| all damage | 0.93 | 0.71 | 0.62 |
| melee damage | 0.94 | 0.83 | 0.77 |
| ranged damage | 0.98 | 0.82 | 0.88 |
| kills | 0.95 | 0.72 | 0.70 |
| elite kills | 0.88 | 0.65 | 0.64 |
| special kills | 0.41 | 0.30 | 0.26 |
| health lost | 0.48 | 0.22 | 0.25 |

**Mind the definitions in the uploads:** `total_damage` leaves bosses out, `melee_damage` and `ranged_damage` include them. Always compare
with `all_damage` (added when the data is loaded).

## Limits

- **It cannot tell real winning teams from losing ones by their builds** (about 50%, a coin flip). Skill matters more, and the real
  players' skill is unknown. Use it to compare builds in the same seat, not to predict who wins.
- Classes miss real damage by 10% on average: Arbites +17%, Ogryn +12%, Skitarius +11%, Sister -6%, Veteran -8%, Psyker -9%, Zealot -12%,
  Hive Scum -16%. Comparisons inside one class are safer than across classes.
- Weapons furthest off (`diag/weapfit.py`): **lightning staff -38%** (cause not found: one cast reaches two enemies by the game's own rules,
  yet real owners clear hordes with it), Sister's sword and shield -47% (few runs), thunder hammer -23%; Ogryn's rumbler, gauntlet, power
  maul and slab shield +25 to +32%.
- **Survival by class and weapon is only roughly right**; do not rank builds by health lost alone.
- **The coordination dial is an assumption.** Nothing in the data says how good real groups at +2 are. Team roles alone made no
  measurable difference (45 missions: 81% against 83% of the map).
- All simulated teams kill at the same pace; real ones differ a lot.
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

With `--local` everything stays on this computer: one process, and `h40/cool.py` rests between slices and stops at 62 C.

## What is encrypted

`data.bin` holds the folder `data/`: the community runs (they belong to the site below), map paths and item names read from the game, and
average kills per enemy type. `h40/vault.py` packs and opens it (AES-256). What a run is asked to do and everything it prints or saves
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
`cloud` GitHub - `vault` encryption - `builds`, `community`, `playdata` loadouts and logs - `missions`, `havoc` maps and orders - `cool`, `quiet` temperature and priority of local runs

`diag/fit.py` and `diag/weapfit.py <folder>`: scorecards against real players, overall and by weapon. `diag/mine.py`: logged runs
against the same builds in the sim. `diag/pairs.py <folder>`: two configurations of one run, mission by mission, with 90% ranges. `diag/`: one-off questions, run with `h40.cloud start` and `{"diag":"<file>","jobs":[..],"maxt":600,"cfg":{}}`; `full.py` is the overview.

Community data: Havoc guide by tadeasf, https://havoc-guide.tadeasfort.dev/stats/ (names dropped on import).
