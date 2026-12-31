# Working on this code

For whoever changes the simulator next, person or AI. `README.md` says what it does, how well it matches real runs and where its limits
are; read it first. This file is about how to work on it without breaking it or fooling yourself.

## Set up

- Python 3.13 with `lupa`, Git (its OpenSSL is used), and the GitHub CLI `gh`, signed in with write access to the repository.
- The key: environment `H40_KEY`, or a file, by default `<work folder>/key.txt` (`H40_KEY_FILE` moves it). GitHub holds the same key as the
  secret `H40_KEY` and never shows it again.
- The work folder holds everything written while running: `h40sim-work` two folders above the repository if it exists,
  else `work/`. `H40_WORK` moves it.
- `data/` in plain form, opened from `data.bin` with the key: `python -c "from h40 import vault; vault._untar(vault.unseal(open(vault.BLOB,'rb').read()), vault.paths.DATA)"`.
- Only for running missions on your own computer: the game's Lua scripts (`H40_SOURCE`, commit as in `.github/workflows/sim.yml`).

Commands below are run from the repository's root with `python` meaning `py -3.13 -E` on Windows. PowerShell drops the quotes inside a JSON
argument: put the spec into a file and pass `'@file.json'`.

## The loop

1. Change the code. Commit and push: a run uses what is on GitHub, not what is on your disk.
2. `python -m h40.cloud start tests 6`, then `python -m h40.cloud wait <run>`. Every line ends in `0 failed` or it is not done.
3. `python -m h40.cloud start '@specs/calibrate.json' 12`: 120 missions of real teams. **Give it a seed nobody used before** (`seed` in the
   file) when the result is meant to prove something; reuse a seed only to compare two versions. Used so far: 3, 7, 21, 33, 41, 57, 71, 83, 97.
4. `python -m h40.cloud fetch <run>` prints a folder. Score it:
   - `python diag/fit.py <folder>`: whole missions, rates per player, damage by class
   - `python diag/weapfit.py <folder> [<folder> ...]`: the weapons furthest off; several folders at once give steadier numbers
   - `python diag/validate.py <folder>`: how well differences between classes and weapons come out
   - `python diag/spread.py <folder>`: how much players differ inside a team, and teams from each other
5. Put the new numbers into the README, limits included.

A run of 120 missions takes 5 to 10 minutes on 12 machines. `"configs"` in the spec may hold several settings, each played on the same
missions, with `"cfg": {...}` overriding `CFG` in `h40/sim.py`, `"only": "cryptic"` for teams that have a certain class, and `"maps": ["hm_cartel", ...]` to play only certain maps, each equally often; `python diag/pairs.py <folder>` compares two of them mission by mission.

## Rules

- **No number for a class, weapon or talent.** If a weapon is off, find out why and write the reason as something that holds for everybody.
  Scaling one weapon until it fits makes the comparison with real players worthless.
- **Read the game's scripts before assuming or fitting anything about how the game behaves.** A number is fitted only where they give no answer.
- **Fit on totals only**, and few of them: `bypass`, `ammo_found`, speeds, `D.SWEEP_REACH`, the typical values in `A.SKILL`.
- **The game's own Lua is never edited.** Only what the engine would do is stood in for, in `h40/lua/`.
- **Every bug gets a test** in `tests/test_fight.py` that says in one line what went wrong.
- **An impossible number is a bug, not a matter of tuning**: 22 uses of a 50-second ability a minute, health lost below zero, a gun that is
  always empty.
- **Do not trust one batch.** Correlations move by about 0.1 between batches of 120 missions, a weapon with ten runs by 20% and more.
- State what got worse, and take back claims that a later batch does not bear out.

## Public repository

- Logs and files of a run can be read by anyone. What a run is asked and what it finds must stay encrypted: the play and report steps write
  into a file that the lock step seals. Never print rows, builds or results in the workflow, never start it with a plain spec.
- The workflow is started by hand only, and only its unlock and lock steps get the key. No `push` or `pull_request` trigger.
- `data/`, the key, logged runs and anything about a person stay out of commits. After changing `data/`: `python -m h40.vault pack`.
- Free machines are for testing this project: at most 12 a run, one big run at a time (enforced in `h40/cloud.py`), no schedules or loops.

## Finding out why something is off

First ask which of these it is, in this order:

1. **Do both sides mean the same thing?** In the uploads `total_damage` leaves bosses out, `melee_damage` and `ranged_damage` include them.
   Use `all_damage`, which `community.load()` adds. Many uploads lack some columns: skip them, do not count them as zero.
2. **Does it happen at all?** Abilities, blitzes and weapon specials can fail silently.
3. **Is there too much or too little of it?** Enemies, ammunition, time.
4. **Is it used the way people use it?** Time sheets show what the simulated players do all day.

Diagnostics are started like any other run, with a spec such as `{"diag": "cls.py", "jobs": [0,1,2,3], "maxt": 420, "cfg": {"cls": "psyker"}}`:

| question | script |
|---|---|
| what does one class or weapon spend its time on | `cls.py`, cfg `cls`, `ranged`, `melee` |
| what is a class's damage made of | `src.py`, then `src.py sum <report>` |
| how often is an ability reached for, and does it go off | `abil.py` (cfg `trace` shows single uses), then `abil.py sum <report>` |
| what do a weapon's attacks do to each kind of enemy | `bench.py`, cfg `ranged`: list of weapons, one per job; add `"by": "melee"` for blades |
| what is one load of a gun worth; how many packs lie about | `load.py`; `supply.py` |
| how many specials come, how long do they live | `dis.py`, then `dis.py sum <report>` |
| what does a mission hold, how long does each part take | `content.py`, then `content.py sum <report>` |
| how fast one player clears a mixed horde, and what it costs | `pack.py`, cfg `builds`, `packs`, `horde`, `elites`; then `pack.py sum <report>` |
| what each defensive talent gives back and prevents | `nodes.py`, cfg `build`, `mates`; then `nodes.py sum <report>` |
| missions that never end | `stuck.py` |

`<report>` is the text that `h40.cloud wait` prints, saved to a file. A probe only sees every tenth second unless the script sets
`M.probe_every=2`.

## Things that cost hours

- **Things that never happen make no noise.** The Skitarius' flame skull, thrown knives and flash grenades did nothing for days, and every
  build that carries them was judged without them. `t_every1` to `t_every4` now fail when a blitz is used and no charge is gone. Before
  judging a build, look at `src.py`: is every part of it in the list?
- A game template keeps the function it was given when it was loaded. Replacing the function in its module later changes nothing: replace it in
  the template too.
- What an ability is for (`USE` in `agent.lua`) is looked up by the name of the weapon template in the hand, not by the ability's name. A name
  that is not found counts as a crowd ability, silently.
- The game's managers often only set a flag and leave the rest to behaviour trees, which do not run here. Somebody has to act on the flag.
- A dead unit may leave its side only after all kill effects ran, or kills give no toughness and set off no talents.
- Whatever is skipped for enemies far away must still recover there, suppression for example.
- Undefined Lua globals answer with a stand-in that counts as true. Ask with `rawget(_G, "Name")`.
- A rescued player keeps their body here, while the game makes a new one. Anything hung on a fresh body must not be hung on again.
- Supply settings of an order are added to the usual ones, not put in their place.
- Input that a weapon does not accept blocks the hands for over a second. Do not press what is already on (`B.powered`).
- `python` runs with `-E`, so `PYTHONPATH` and the like do nothing; start from the root.

## After a game patch

1. Move `SOURCE_COMMIT` in `.github/workflows/sim.yml` to the new scripts, and update the local copy.
2. New or changed maps: `python -m h40.levels`, then place their objectives in `ARENAS` (`h40/missions.py`). New items: `python -m h40.traitmap`.
   Then `python -m h40.vault pack`.
3. Raise `BENCH` in `h40/policy.py`, so that no old weapon bench is reused.
4. Run the tests. `t_every1` to `t_every4` play every ability and blitz that real builds bring; new ones need an entry in `HAND` or `PRESS`
   in `h40/lua/agent.lua`.
5. Fetch a new community dump, since old runs were played under old rules, and calibrate again.

## Open questions

Medians of two batches (240 missions) against real runs, damage in thousands a minute:

| weapon | damage, sim / real | what stands out |
|---|---|---|
| thunder hammer (`thunderhammer_2h_p1_m1`) | 23 / 38 | 5.4 out of bosses against 12.9 |
| lightning staff (`forcestaff_p3_m1`) | 46 / 70 | 26 kills a minute against 45; one cast reaches two enemies by the game's own rules |
| flamer, flame pistol, needle pistol `m1` | 25-30 / 33-40 | bosses about right, the rest too low |
| Ogryn's launchers (`ogryn_gauntlet`, `ogryn_thumper` `m2`, `m3`) | 35-42 / 25-31 | about twice the boss damage of real owners, and more kills |
| Ogryn's slab shields | 30 / 20-24 | the same: twice the boss damage |

- **Simulated teams are too much alike** in how fast they kill: spread 0.21 against 0.30.
- **Nothing says how strong the coordination dial should be.** Real data on how well groups play together is missing.
- **Winning** cannot be told from builds alone. Real players' skill is unknown.
