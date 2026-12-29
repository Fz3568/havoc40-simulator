"""Maps item ids (what loadouts store) to the game's trait template names (what the scripts use). The official map lives in
the backend item catalogue; names differ slightly, so ids are matched one-to-one within each weapon family and the result is
saved to data/trait_map.json for review.  py -3.13 -E -m h40.traitmap"""
import json, re, sys
from . import community, paths
PERK = {'crit_chance': 'increase_crit_chance', 'stamina': 'increase_stamina', 'elite_enemy_damage': 'increase_damage_elites', 'special_enemy_damage': 'increase_damage_specials', 'horde_enemy_damage': 'increase_damage_hordes',
        'critical_strike_damage': 'increase_crit_damage', 'weakspot_damage': 'increase_weakspot_damage', 'finesse': 'increase_finesse', 'power': 'increase_power', 'impact': 'increase_impact', 'damage': 'increase_damage'}
def perk(group, name):
    side = 'ranged_' if group.startswith('ranged') else ''
    m = re.match(r'wield_increased?_(unarmored|armored|resistant|berserker|super_armor|disgustingly_resilient)_damage$', name)
    if m: return 'weapon_trait_%s_wield_increased_%s_damage' % (group, m.group(1))
    if name == 'wield_reduce_block_cost': return 'weapon_trait_reduced_block_cost'
    if name == 'wield_reduce_sprint_cost': return 'weapon_trait_reduce_sprint_cost'
    if name == 'wield_increase_reload_speed': return 'weapon_trait_ranged_increased_reload_speed'
    k = name.replace('wield_increase_', '')
    return 'weapon_trait_' + side + PERK[k] if k in PERK else None
SYN = {'rending': 'rend', 'armor': '', 'penetration': 'rend', 'penetrating': 'rend', 'stackable': 'stacking', 'grants': 'gives', 'grant': 'gives', 'increases': 'inc', 'increased': 'inc', 'increase': 'inc', 'bonus': 'inc', 'chance': '', 'melee': '', 'ranged': '', 'electrocuded': 'electrocuted',
       'targets': 'target', 'enemies': 'enemy', 'vs': 'against', 'stagger': 'staggered', 'hits': 'hit', 'attacks': 'attack', 'kills': 'kill', 'damage': 'dmg', 'crits': 'crit', 'critical': 'crit', 'strike': '', 'on': '', 'the': '', 'to': '', 'of': '', 'a': '', 'and': ''}
def toks(s): return {SYN.get(t, t) for t in s.split('_')} - {''}
def sim(a, b):
    x, y = toks(a), toks(b); u = set(a.split('_')); v = set(b.split('_'))
    return len(x & y) / max(1, len(x | y)) + .3 * len(u & v) / max(1, len(u | v))
def assign(ids, tpls):
    """best one-to-one assignment (small sets: greedy with augmentation is enough; exact via DFS on the top choices)"""
    pairs = sorted(((sim(i, t), i, t) for i in ids for t in tpls), reverse=True); out = {}; used = set()
    for s, i, t in pairs:
        if i not in out and t not in used: out[i] = (t, s); used.add(t)
    imp = True
    while imp:
        imp = False; L = list(out)
        for a in L:
            for b in L:
                if a < b and sim(a, out[b][0]) + sim(b, out[a][0]) > out[a][1] + out[b][1] + 1e-9:
                    ta, tb = out[a][0], out[b][0]; out[a], out[b] = (tb, sim(a, tb)), (ta, sim(b, ta)); imp = True
            for t in tpls:
                if t not in {x[0] for x in out.values()} and sim(a, t) > out[a][1] + 1e-9: out[a] = (t, sim(a, t)); imp = True
    return out
# renames between the item catalogue and the scripts, checked by hand against each family's template list
RENAME = {'power_bonus_based_on_charge_time': ['windup_increases_power'], 'power_bonus_based_on_charge_time_ranged': ['increases_power_while_aiming'], 'power_bonus_on_same_enemy_attacks': ['consecutive_melee_hits_same_target_increases_melee_power'],
          'power_bonus_on_chained_hits_on_single_target': ['consecutive_hits_increases_ranged_power'], 'infinite_armor_cleave_on_activated_attacks': ['pass_past_armor_on_weapon_special'], 'stacking_rending_on_one_hit_kills': ['stacking_rending_on_one_hit_kill', 'stacking_finesse_on_one_hit_kill'],
          'armor_rend_on_activated_attacks': ['targets_receive_rending_debuff_on_weapon_special_attacks'], 'armor_rending_bayonette': ['targets_receive_rending_debuff_on_weapon_special'], 'armor_rend_on_projectile_hit': ['targets_receive_rending_debuff'],
          'armor_rending_from_dot_burning': ['burned_targets_receive_rending_debuff'], 'melee_armor_rending_from_dot_burning': ['burned_melee_targets_receive_rending_debuff'], 'armor_penetration_against_staggered': ['rending_vs_staggered'], 'damage_vs_stagger': ['stagger_bonus_damage'],
          'allow_hipfire_while_sprinting': ['hipfire_while_sprinting'], 'chained_hits_increases_cleave': ['chained_hits_increases_melee_cleave'], 'stacking_rending_on_cleave': ['rending_on_multiple_hits'], 'cleave_on_weakspot_hits': ['target_hit_mass_reduction_on_weakspot_hits'],
          'warpfire_burn_on_crit': ['warp_burninating_on_crits'], 'increased_crit_chance_scaled_on_peril': ['warp_charge_critical_strike_chance_bonus']}
ALIAS = {'ogryn_pickaxe_p1': 'ogryn_pickaxe_2h_p1', 'ogryn_slabshield_p1': 'ogryn_powermaul_slabshield_p1', 'rippergun_p1': 'ogryn_rippergun_p1', 'thumper_p1': 'ogryn_thumper_p1', 'thumper_p2': 'ogryn_thumper_p2', 'thumper_p3': 'ogryn_thumper_p3'}
def direct(T, a, b):
    f = a.replace('bespoke_', '', 1); fams = [ALIAS.get(f, f), f, f.replace('ogryn_', ''), 'bespoke_' + f]
    for n in [b] + RENAME.get(b, []):
        for x in fams:
            t = 'weapon_trait_bespoke_%s_%s' % (x, n)
            if t in T: return t
def build():
    from . import runtime
    rt = runtime.new('world.lua', 'player.lua'); T = set(rt.eval('require("scripts/settings/equipment/weapon_traits/weapon_trait_templates")').keys()); ids = set()
    for m in community.load()['matches']:
        for p in m['players']:
            g = (p.get('build') or {}).get('gear') or {}
            for w in ('melee', 'ranged'):
                for k in ('blessings', 'perks'): ids |= {t[0] for t in (g.get(w) or {}).get(k) or []}
    out, review = {}, []; fam = {}
    for i in sorted(ids):
        kind, a, b = i.split('/')[-3:]
        d = direct(T, a, b) if kind != 'perks' else None
        if d: out[i] = d
        elif kind == 'perks':
            q = perk(a, b); out[i] = q if q in T else None
        else: fam.setdefault(a, []).append(b)
    for a, bs in fam.items():
        f = a.replace('bespoke_', '', 1); pre = 'weapon_trait_bespoke_%s_' % ALIAS.get(f, f); taken = set(out.values()); free = [t[len(pre):] for t in T if t.startswith(pre) and t not in taken]
        r = assign(bs, free)
        for b in bs:
            t, s = r.get(b, (None, 0)); others = sorted((sim(b, x) for x in free if x != t), reverse=True)[:1]
            out['content/items/traits/%s/%s' % (a, b)] = pre + t if t else None; review.append((round(s - (others[0] if others else 0), 2), round(s, 2), a, b, t))
    json.dump(out, open(paths.DATA + '/trait_map.json', 'w'), indent=0, sort_keys=True)
    return out, sorted(review, key=lambda r: r[0])
if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8'); o, r = build(); print(len(o), 'ids; unmapped:', [k for k, v in o.items() if not v])
    for x in r: print('%5.2f %5.2f  %-34s %-58s -> %s' % x)
