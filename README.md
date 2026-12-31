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
| `--skill`, `--team-skill` | handling and awareness of the seat under test / of the team-mates: 0 = typical rank-40 player, +1 = better than about 84%, -1 = worse than about 84% |
| `--coordination` | how well all four listen, same scale |
| `--drilled` | instead of these three: four players with ordinary hands who know what to do and listen to each other (`calib.DRILLED`) |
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
| Walking and line of sight | the map's real walkable floor with its walls, side rooms and heights, unrolled along the main path (see "Real floors"); not fitted yet. Only maps whose floor has been read are played |
| Where stations, rescue points, objectives and the spawners of their waves are | the game's level files (`h40/levels.py`) |
| Where bosses may appear and which doors hordes and specials come out of | the same files. A map has three sections and each gets one boss or patrol at most |
| The path, reach and width of every melee swing | the game's own animation files (`D.blade` in `h40/lua/driver.lua`); enemies are upright cylinders |
| How large fire, gas and slime get, and where they run | the game's cells and pressure, poured over the real floor (`FL.pool`) |
| The player at the keyboard | **a model** (`h40/lua/agent.lua`): `SKILL` and `COORD` tables |
| Where melee enemies stand and when they strike | the game's slot system and behaviour trees (`h40/lua/slots.lua`) |
| When guns, snipers, bosses, grenadiers, flamers and grabbers act | the conditions of the game's behaviour trees (`h40/lua/enemies.lua`), no chances. `press` only switches kinds of attack off in tests |

**Three dials per player** (`A.SKILL`, `A.AWARE`, `A.COORD` in `agent.lua`), each a standard score: `handling` (aim, dodging, blocking, reactions),
`awareness` (when to use what, whom to go for, where to stand, what to save) and `listening` (how well one keeps to the plan). Whoever listens
is lifted towards the most aware of the four: by 15% of the way for the typical player, half the way at +1.5. How well the group plays together
follows from how well its members listen. A build may bring its own three numbers.

**Enemies in melee** take one of the game's slots round a player: 9 for ordinary ones, 8 medium, 5 large, and big ones keep neighbours free. Whoever
finds none waits 4.5 m away or more. From a standstill they strike only within about 3 m of somebody who is not backing away, on the move only with
a slot, and they do not walk through each other.

**Whom the players go for:** whatever is closest comes first. Up close, ragers, maulers,
crushers, trappers, mutants and poxbursters come before the horde around them and before far away specials and elites; with somebody at
one's throat, anything beyond 14 m waits (for builds with a strong gun or staff: with two or more). Those builds also look further, because
real Psykers and Veterans kill the most specials. Better players look a little further and pick the pressing target more often.

**Team roles** come in with the listening dial: hardly there at 0 (10%), 0.3 at +1, 0.6 at +2, 0.9 at +3. Rare in ordinary groups,
common in well drilled ones.

| role | who | what changes |
|---|---|---|
| sniper | Veteran | trappers, snipers, grenadiers and flamers before anything else, then gunners, reapers and hounds; mutants and bursters less; a burster only when its blast (6 m) hits no team-mate. The others leave the first four to him unless they are within 9 m. In a drilled group he goes on shooting those four with up to three enemies at him and reloads as soon as there is a little room; in an ordinary one he draws the blade |
| horde | Psyker | thins the crowd: groaners and light gunmen before elites |
| guard | Ogryn | stands a few metres in front of the others, on the side most enemies come from (`A.AHEAD`, in every group); staggers and pushes more, taunts for the others too, stands by whoever is pressed hardest |
| boss | the fourth | monsters and captains first, helps the guard, quicker to help the others up |

**Getting up again.** What a well drilled group does better is less avoiding blows than getting people back on their feet: it reacts sooner,
nearly always sends somebody and kneels down in the thick of it (`help_delay`, `help`, `cover_me` in `A.COORD`). A Veteran's shout with
"Only In Death Does Duty End" gets up everybody down within 9 m, 1.5 s after it; he runs only as far as his voice has to carry. A Sister's
syringe does the same for one friend who is down or netted.

**The front line gets hit more.** Ogryn, Sister, Arbites, Skitarius, Zealot and Hive Scum avoid fewer blows than a Veteran or Psyker of the
same skill (`A.FRONT` in `agent.lua`): with equal chances for all they lost only half to two thirds of the health real ones lose.

**Always on the move.** Nobody stands still in a fight (`A.KITE` in `agent.lua`): players walk at about 3 m/s and dodge every few seconds while
something is within 5 m. Ogryn, Zealot and Sister walk into a crowd, the others go at the Ogryn's pace. Without toughness most step back for a
moment. An Ogryn with the taunt never gives ground, since all he has on him would come along; only fire and vomit move him. Blows come in
bursts: some three seconds of swinging, whatever the weapon, then about two of dodging and looking round.

**Places** (`A.PLACE`). In a group that listens they are measured from the Ogryn in front: Veteran 10 to 12 m behind him while there are specials to
look for, 5 to 10 m with a boss or without specials; Psyker 10 to 12 m; the others about 5 m, going back as far as the Psyker when something turns up
behind. An ordinary group just stays together, some 4 m from its middle.

**Hanging back.** With one health segment left the next knockdown is death. A Veteran, a Psyker and a Hive Scum who lives off his gun then stay
10 m or more behind the Ogryn until a segment is given back, and do not run into a crowd to help while somebody else can (`careful`).
Everybody else fights on as before, and so does the last one standing.

**Moving on and falling back** (`M.safe_to_leave`, `M.under_fire` in `mission.lua`). The group clears up before it goes on and leaves only an
ordinary trickle horde behind: up to 10 of the horde and 2 melee elites, at most 2 gunners and 2 plasma gunners, no boss, no special in sight, no
burster to be heard, no shotgunner or reaper. It falls back only when gunmen are firing and neither smoke nor a shield is up or can be had.

**Abilities and blitzes** each have a rule of their own (`h40/lua/uses.lua`, one line apiece): shout and taunt whenever they are ready and there is
something to fight, the Psyker's shield over the group in any real fight, smoke under the Ogryn or one's own feet, big grenades only for a mass of
elites with Crushers among them. Once the moment has come it takes a player about four seconds to think of it, half that in serious trouble
(`ability_think`). Trouble of others counts next to one's own (`save` in `A.COORD`). The shield stops bullets, nets, flames and vomit from
outside and breaks after 20 hits. As in the game, enemies do not see through the thick of a smoke cloud (4.5 m).

**Healing.** A station has 1.75 charges on average, handed out as in the game. The next one goes to whoever is on the last segment, then to those who
can take the least (Psyker, Veteran, Skitarius, Hive Scum), then to the sturdy ones if badly hurt; with all in decent health it is left for later
and the group comes back up to 60 m for it (`M.next_patient`). A med crate is for two players below half and a huge horde or a boss with many others.

**The dead** wait at the map's first rescue point more than 25 m ahead of the foremost, from 40 m on with the game's three guards. Rescue points
and stations stand where each map has them (`h40.levels places` reads them from the level files). At objectives one of the four has no hands free about half the time.

All of this is new since the numbers below were taken.

**Ammunition is the Veteran's first.** Others take a pack only when it would not fit into the Veteran's reserve any more, also when both are
low (`M.claims` in `mission.lua`). A group that plays together always keeps to that, an ordinary one seven times out of ten; otherwise
whoever walks past takes it. Next to a Veteran everybody else saves: they act as if they had 25 points less left (`A.THRIFT`), except
against bosses, disablers and other dangerous targets. An ammo crate has the game's four charges and stays
where it is: 15 m further on the rest is lost. At rank 40 a charge gives 40% of the full load, and grenades only if somebody brings Field
Improvisation. All of it is in `mission.lua` (`M.crate_wanted`, `M.crate_next`, `M.HUGE`):

- Put down when the Veteran is below 10% and expects a huge fight (a guess that can be wrong, `foresee`), when everybody is at 20% or less
  and out of grenades, or when the whole group sees that a huge fight is on.
- Huge: 12 elites awake within 40 m; or 8 with a boss; or 8 with two bombers throwing and one more special. Shotgunners never count, gunners
  and reapers only while they fire, spewers never count as a special.
- While it lasts only the Veteran (twice at most) and an Ogryn whose big frag is gone take from it. Otherwise the order is that Ogryn, the
  Veteran, the Skitarius, whoever is lowest.
- The Ogryn comes back once he has thrown his frag, as long as 8 elites or more keep coming or the Veteran has half his ammunition: twice at
  most, three times if he had no frag to begin with.

New since the numbers below were taken.

A second player of a class, or a missing class, is filled by who suits best (`A.duties` in `agent.lua`). To switch roles alone:
`"cfg":{"coord_values":{"roles":0}}`, 0 to 1.

## Real floors

`h40/floors.py` reads the walkable ground of a map from the game's NavData files (Gameware Navigation: cells of 3.04 m, triangles, a height for every
corner) and unrolls it along the main path as a grid of half metres. The simulator keeps its coordinates (metres along the path, metres to the side)
and gets walls, narrow places, side rooms and different heights for them. `h40/lua/floor.lua` does the rest: whoever walks slides along walls and
goes round them, sight ends at walls (crates and pillars are looked over), enemies and spawners stand on floor, and the game's slot system
finds out by itself which places round a player are free. On Vigil Station Oblivium there is about 310 m2 of floor within 15 m of the path.

Left out: jumping down ledges, climbing, doors that are shut, and anything one can hide behind that is not a hole in the floor (`clutter_floor`, a guess).
Where the path doubles back, ground belongs to the nearer stretch only. A map without a file in `data/floors` is not played.

    py -3.13 -E -m h40.floors [mission ...]                # after a patch that changes maps; then h40.vault pack

## How it was fitted, and how well it matches

Real players: 300 rank-40 missions, 1,074 player runs over 5 minutes (community dump). Simulated: 120 missions of real community teams
with random skill and coordination, 2026-12-29 (`diag/fit.py`, `diag/validate.py`, `diag/weapfit.py`), drawn after the last change.

Fitted by hand on totals only: walking speeds,
the share of packs a group walks past (`bypass`), the strength of the dials (`diag/spread.py`), how long an ability
lies ready, the rhythm of melee (bursts and breathers), the share of
ammunition packs found (`ammo_found`, 28 a won run) and the
typical player's dodge and reaction values. **No number was fitted for a class, weapon or talent.** Where a weapon was off, the reason
was looked for and written as a habit that holds for everybody (staff users keep to their staff, scarce ammunition is saved for bosses
and elites, flamers are drawn for hordes, a build made for bosses goes for the boss, area grenades wait for a real
crowd, a power mode that is on is not pressed again).

| per player and minute | sim | real |
|---|---|---|
| damage, bosses included (thousand), 10/25/50/75/90% of players | 19 / 26 / 34 / 48 / 62 | 16 / 25 / 35 / 46 / 60 |
| melee damage, same | 1 / 7 / 12 / 18 / 24 | 0 / 2 / 12 / 20 / 28 |
| ranged damage, same | 0.7 / 2 / 5 / 13 / 23 | 0.1 / 1 / 4 / 13 / 25 |
| kills, same | 11 / 15 / 20 / 30 / 40 | 8 / 12 / 19 / 27 / 39 |
| health lost, same | 8 / 13 / 19 / 29 / 45 | 10 / 15 / 23 / 35 / 52 |
| caught by mutant / hound / trapper | 0.10 / 0.06 / 0.04 | 0.12 / 0.04 / 0.03 |
| downs from bullets / elite melee / horde / bosses / fire | 38 / 24 / 12 / 10 / 7% | 36 / 25 / 15 / 13 / 8% |

| whole missions | sim | real |
|---|---|---|
| enemies killed in a won run | 3,379 | 3,407 |
| of these trash / elites / specials | 2,536 / 547 / 324 | 2,520 / 555 / 356 |
| minutes a won run takes | 37 | 33 |
| minutes until a lost run ends (runs over 5 min) | 12.1 | 13.6 |
| **runs won (runs over 5 min)** | **31%** | **33%** |

How well differences between groups come out (r = correlation with the real medians, 1 = perfect):

| | 8 classes | 37 class + melee weapon | 29 class + ranged weapon |
|---|---|---|---|
| all damage | 0.85 | 0.77 | 0.59 |
| melee damage | 0.93 | 0.80 | 0.81 |
| ranged damage | 0.97 | 0.83 | 0.85 |
| kills | 0.90 | 0.81 | 0.68 |
| elite kills | 0.87 | 0.80 | 0.67 |
| special kills | 0.64 | 0.32 | 0.49 |
| health lost | 0.70 | 0.48 | 0.38 |

These move by about 0.1 from one batch of 120 missions to the next.

**Mind the definitions in the uploads:** `total_damage` leaves bosses out, `melee_damage` and `ranged_damage` include them. Always compare
with `all_damage` (added when the data is loaded).

## Limits

- **It cannot tell real winning teams from losing ones by their builds** (48 to 61% over five batches, 50% is a coin flip). Skill matters more, and the real
  players' skill is unknown. Use it to compare builds in the same seat, not to predict who wins.
- **The numbers below were taken before three repairs** (the Skitarius' flame and Medicae skulls, the Chordclaw, thrown knives and flash
  grenades did little or nothing) and have to be measured again. Skitarius since then, player by player over 33 real ones: with the
  Chordclaw damage x0.97 (90% range 0.86-1.08) and boss damage x0.97, with the Voltaic Emitter damage x1.22 (1.05-1.42) and boss damage
  x1.52, health lost x0.81 and x0.70. Mark comparisons between the two down accordingly.
- Corruption resistance looks better than it is: with that talent a simulated Skitarius dies 0.2 times per knockdown, real ones 0.6 (9 runs).
- Classes miss real damage by 10 to 20% on average, depending on the batch. In the last one: Ogryn +17%, Veteran +12%, Skitarius +11%,
  Arbites +6%, Psyker -5%, Sister -15%, Hive Scum -18%, Zealot -23%. Comparisons inside one class are safer than across classes.
- Weapons furthest off (`diag/weapfit.py`): **thunder hammer -23 to -47%** (its owners hunt bosses far better than the simulated ones),
  lightning staff -27 to -42%, flamers and needle pistol about -20%; Ogryn's grenade launchers +30 to +75% and shields about +40%.
- **Survival by class and weapon is only roughly right**; do not rank builds by health lost alone.
- **The awareness and listening dials are assumptions.** Nothing in the data says how good real groups at +2 are. Team roles alone made no
  measurable difference (45 missions: 81% against 83% of the map).
- Simulated teams differ less in how fast they kill than real ones do (spread 0.21 against 0.30).
- Weapon stats nobody gave are taken as 76%, the average of a finished weapon. What is dealt by an overload's own blast is left out.
- Everything below "How it was fitted" was measured before the real floors, on a plain corridor, with one reach for every melee weapon and more bosses than a map allows. How often enemies got
  a blow in was fitted there too and is gone since, so all of it has to be fitted again. Builds that live off specific terrain or positions cannot be judged.
- Not simulated: barrels and other hazards, stims other than corruption, the Sister's buff-drone pulses, friendly blocking of shots, dashes
  (Chordclaw, syringe and charges strike without the leap).
- How long objectives take and when their waves come is assumed (`missions.py`, `ARENAS`); where they are is known for most (`h40.levels places`).
- Runs with the same seed are not identical, only statistically the same. Very rarely a mission never ends; it is given up and reported.

## Where it runs

`h40/cloud.py` starts the workflow `.github/workflows/sim.yml`. It downloads the game scripts from the public mirror, plays the missions
on several machines at once and sends back one encrypted report, which is opened on your computer. Standard machines cost nothing for
public repositories; keep runs to a sensible size all the same. Push changes first: the run uses the code that is on GitHub.

    py -3.13 -E -m h40.cloud start tests 6                 # prints the number of the run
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

    py -3.13 -E -m h40.cloud start tests 6                            # tests/test_fight.py on GitHub, split over 6 machines
    py -3.13 -E tests/test_core.py [orders|spawner|builds|damage]     # local, 10-60 s each

`tests/test_fight.py` guards the mistakes found while building this: enemies freezing 5-7 m away, suppressed shooters staying awake for
good, kills giving no toughness and no kill talents, slides not counting as dodges, unpaired comparisons, abilities that never go off, a
rescue taking 35% of the maximum health away every time, packs that could not be passed by, and players who never pause.

## Files

`AGENTS.md`: how to work on the code. `specs/`: ready-made runs, started with `h40.cloud start '@specs/<file>'`.

`h40/lua/`: `env` engine layer - `world` level, managers, deaths - `player`, `players` a player and what can happen to one - `combat` hits -
`driver` swings, shots, flames - `things` projectiles, liquids - `enemies` enemy behaviour - `policy` what a weapon can do (bench) - `agent`
the person playing - `areas` companions, fields, smoke - `mission` a whole run - `fast` quicker buff sums, same results

`h40/`: `sim` one mission - `batch` many - `calib` against real players - `targets` what real players go through - `compare` builds -
`cloud` GitHub - `vault` encryption - `builds`, `community`, `playdata` loadouts and logs - `missions`, `havoc` maps and orders - `cool`, `quiet` temperature and priority of local runs

`diag/fit.py` and `diag/weapfit.py <folder>`: scorecards against real players, overall and by weapon. `diag/mine.py`: logged runs
against the same builds in the sim. `diag/pairs.py <folder>`: two configurations of one run, mission by mission, with 90% ranges. `diag/`: one-off questions, run with `h40.cloud start` and `{"diag":"<file>","jobs":[..],"maxt":600,"cfg":{}}`; `full.py` is the overview.

Community data: Havoc guide by tadeasf, https://havoc-guide.tadeasfort.dev/stats/ (names dropped on import).
