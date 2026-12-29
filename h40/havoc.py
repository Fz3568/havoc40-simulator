"""Havoc 40 orders: builds the game's own havoc_data string (map;rank;theme;faction;mutators;modifier levels;challenge;resistance)."""
import random
from . import missions
MODIFIERS_40 = '9.5:10.5:7.7:12.5:13.5:23.5:25.5:24.5:1.5:6.5:26.5:2.5:11.5:5.5:4.5:3.5:8.5:22.5'  # rank 40, as logged in game
# mutators seen in real rank-40 orders (scoreboard history), plus the ones in the local havoc_settings pool
MUTATORS = {'armored_infected': 'mutator_havoc_armored_infected', 'rotten_armor': 'mutator_havoc_rotten_armor', 'chaos_rituals': 'mutator_havoc_chaos_rituals',
            'poxwalker_spewers': 'mutator_havoc_poxwalker_spewers', 'tougher_skin': 'mutator_havoc_tougher_skin', 'parasite_headshot': 'mutator_havoc_enemies_parasite_headshot',
            'corrupted': 'mutator_havoc_enemies_corrupted', 'enraged': 'mutator_havoc_enraged', 'encroaching_garden': 'mutator_encroaching_garden'}
FACTIONS = ('mixed', 'renegade', 'cultist')
def order(mission, faction='mixed', mutators=(), theme='default', rank=40):
    names = [MUTATORS.get(m, m) for m in mutators] + ['mutator_highest_difficulty']
    return ';'.join([mission, str(rank), theme, faction, ':'.join(names), MODIFIERS_40, '5', '5'])
def parse(data):
    m = data.split(';')
    return dict(mission=m[0], rank=int(m[1]), theme=m[2], faction=m[3], mutators=[x for x in m[4].split(':') if 'difficulty' not in x], modifiers=m[5], challenge=int(m[6]), resistance=int(m[7]))
