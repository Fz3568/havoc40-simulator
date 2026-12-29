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

Real players: 300 rank-40 missions, 1,074 player runs over 5 minutes (community dump). Simulated: 122 missions of real community teams
with random skill and coordination, 2026-12-29 (`diag/validate.py`), final settings, two batches; the second was played only after the
settings were fixed.

Fitted by hand on totals only: `press`, walking speeds, `bypass`, station places, the strength of the two dials (from how much players
differ inside a team and teams from each other, `diag/spread.py`), how long an ability lies ready, and the typical player's dodge and
reaction values. **Nothing was fitted per class, weapon or talent.**

| per player and minute | sim | real |
|---|---|---|
| kills, 10/25/50/75/90% of players | 12 / 17 / 22 / 29 / 38 | 8 / 12 / 19 / 27 / 39 |
| health lost, same | 8 / 11 / 19 / 34 / 52 | 10 / 15 / 23 / 35 / 52 |
| damage (thousand), same | 22 / 29 / 38 / 48 / 60 | 13 / 20 / 29 / 40 / 54 |
| elites / specials killed | 3.9 / 2.3 | 3.2 / 2.1 |
| abilities used | 1.3 | 1.1 |
| deaths, median / 90% | 0.06 / 0.22 | 0.05 / 0.16 |
| caught by mutant / hound / trapper | 0.09 / 0.07 / 0.05 | 0.12 / 0.04 / 0.03 |
| downs from bullets / elite melee / horde / bosses / fire | 31 / 19 / 10 / 19 / 9% | 36 / 25 / 15 / 13 / 8% |
| minutes until a lost run ends (runs over 5 min) | 13.7 | 13.6 |
| minutes a won run takes | 39 | 33 |
| **runs won (runs over 5 min)** | **36%** | **33%** |

How well differences between groups come out (r = correlation with the real medians, 1 = perfect):

| | 8 classes | 35 class + melee weapon | 28 class + ranged weapon |
|---|---|---|---|
| all damage | 0.76 | 0.67 | 0.67 |
| melee damage | 0.93 | 0.74 | 0.87 |
| ranged damage | 0.99 | 0.77 | 0.76 |
| elite kills | 0.71 | 0.64 | 0.65 |
| special kills | 0.27 | 0.30 | 0.30 |
| health lost | 0.52 | 0.30 | 0.41 |

Real winning teams get further in the sim than real losing teams (64% against 50% of the map; the right one of a pair is ahead 61% of the
time, 50% would be chance).

The comparison itself was checked on 2026-12-29 (59 missions per build, skill +1): against the better of two real Skitarius builds, a copy
of the other one without blessings, perks and curios came out clearly worse in every respect that matters.

## Limits

- **Everybody deals about 30% too much damage**, some classes more: Arbites +63%, Ogryn +47%, Hive Scum +40%, Skitarius +39%, Veteran +38%;
  Sister +17%, Zealot +12%, Psyker -7%. Comparisons inside one class are safer than across classes.
- **The coordination dial is an assumption.** At +2 typical players won 60-70% of their runs, before the dials were made gentler; nothing
  in the data says how good real groups at +2 are. Team roles alone made no measurable difference (45 missions: 81% against 83% of the map).
- All simulated teams kill at the same pace; real ones differ a lot (`diag/spread.py`). Won runs take 6 minutes longer than real ones.
- Health lost per class and weapon is only roughly right.
- `press` is low (0.17: an enemy with a chance to strike takes one in six). It stands for everything the corridor leaves out: doors, ledges,
  detours, crowding, target changes. Builds that live off specific terrain or positions cannot be judged.
- Not simulated: barrels and other hazards, stims other than corruption, the Sister's buff-drone pulses, friendly blocking of shots, dashes
  (Chordclaw, syringe and charges strike without the leap).
- Objective timing is assumed (`missions.py`, `ARENAS`). Trappers, mutants and hounds arrive a little too rarely in long runs.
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
good, kills giving no toughness and no kill talents, slides not counting as dodges, unpaired comparisons, abilities that never go off, and
a rescue taking 35% of the maximum health away every time.

## Files

`h40/lua/`: `env` engine layer - `world` level, managers, deaths - `player`, `players` a player and what can happen to one - `combat` hits -
`driver` swings, shots, flames - `things` projectiles, liquids - `enemies` enemy behaviour - `policy` what a weapon can do (bench) - `agent`
the person playing - `areas` companions, fields, smoke - `mission` a whole run - `fast` quicker buff sums, same results

`h40/`: `sim` one mission - `batch` many - `calib` against real players - `targets` what real players go through - `compare` builds -
`cloud` GitHub - `vault` encryption - `builds`, `community`, `playdata` loadouts and logs - `missions`, `havoc` maps and orders - `cool`, `quiet` care for a warm laptop

`diag/pairs.py <folder>`: two configurations of one run, mission by mission, with 90% ranges. `diag/`: one-off questions, run with `h40.cloud start` and `{"diag":"<file>","jobs":[..],"maxt":600,"cfg":{}}`; `full.py` is the overview.

Community data: Havoc guide by tadeasf, https://havoc-guide.tadeasfort.dev/stats/ (names dropped on import).
