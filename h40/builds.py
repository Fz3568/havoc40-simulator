"""Builds as plain JSON: { "archetype": "cryptic", "talents": {name: points}, "melee": {...}, "ranged": {...}, "curios": [...] }.
Weapons: { "template": "powersword_p3_m1", "blessings": [[trait id, tier 1-4, 1]], "perks": [[perk id, tier, 1]], "stats": {stat: 0-0.8} (optional) }."""
import json, os
from . import paths
def from_community(p):
    b = p['build']; g = b.get('gear') or {}
    return dict(archetype=p['class'], talents=b.get('talents') or {}, melee=_weapon(p.get('melee'), g.get('melee')), ranged=_weapon(p.get('ranged'), g.get('ranged')),
                curios=[dict(perks=c['perks'], blessings=c['blessings']) for c in g.get('curios') or []], name='community')
def _weapon(template, g):
    g = g or {}; t = template or (g.get('id') or '').rsplit('/', 1)[-1]
    return dict(template=t, id=g.get('id'), blessings=g.get('blessings') or [], perks=g.get('perks') or [])
def usable(p): return bool(p.get('melee') and p.get('ranged') and (p.get('build') or {}).get('talents'))
def from_log(run=None):
    """your own loadout from an AnotherScoreboard run (the last one, or the run with this id); name-free"""
    from . import playdata
    R = [r for r in playdata.scoreboards() if any(p['me'] for p in r['players'])]; r = next((r for r in R if r['id'] == run), None) if run else R[-1]
    if r is None: raise SystemExit('no logged run ' + str(run) + '; known: ' + ', '.join(r['id'] for r in R))
    L = next(p for p in r['players'] if p['me'])['loadout']; w = {x['slot']: x for x in L['weapons']}; T = lambda xs: [[x['id'], x['rarity'], 1] for x in xs or []]
    def weapon(x): return dict(template=x['template_name'], id=x['master_item_name'], blessings=T(x.get('blessings')), perks=T(x.get('perks')), stats={s['id']: s['value'] for s in x.get('base_stats') or []})
    return dict(archetype=L['archetype'], talents={t['id']: t.get('tier') or 1 for t in L['talents']}, melee=weapon(w['slot_primary']), ranged=weapon(w['slot_secondary']),
                curios=[dict(perks=T(c.get('perks')), blessings=T([c['main']]) if c.get('main') else []) for c in L.get('curios') or []], name='mine')
