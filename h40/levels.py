"""Extract each mission's real main path (polyline, segments, crossroads) from the game bundles into data/levels/*.json.

Only needed again after a game patch that adds or changes maps:  py -3.13 -E -m h40.levels, then py -3.13 -E -m h40.levels places
"""
import glob, json, os, re, subprocess, sys, tempfile
from . import paths

M = 0xC6A4A7935BD1E995; MASK = (1 << 64) - 1
def murmur64(s, seed=0):
    d = s.encode() if isinstance(s, str) else s
    h = (seed ^ (len(d) * M)) & MASK
    for i in range(len(d) // 8):
        k = int.from_bytes(d[i * 8:i * 8 + 8], 'little') * M & MASK
        k ^= k >> 47; h = ((h ^ (k * M & MASK)) * M) & MASK
    rem = d[len(d) // 8 * 8:]
    if rem: h = ((h ^ int.from_bytes(rem, 'little')) * M) & MASK
    h ^= h >> 47; h = h * M & MASK
    return h ^ (h >> 47)

def missions():
    """mission name -> level resource name, read from the mission templates"""
    out = {}
    for f in glob.glob(paths.SOURCE + '/scripts/settings/mission/templates/*.lua'):
        t = open(f, encoding='utf-8-sig').read()
        for m in re.finditer(r'\n\t(?:\["?)?(\w+)"?\]? = \{(.*?)\n\t\}', t, re.S):
            lv = re.search(r'\n\t\tlevel = "([^"]+)"', m.group(2))
            if lv: out[m.group(1)] = lv.group(1)
    return out

LUA = r'''
function(bytecode)
  local f, e = load(bytecode, "main_path", "b")
  if not f then return nil, e end
  setfenv(f, {})
  return f()
end'''

def extract(names=None):
    from lupa import luajit21
    rt = luajit21.LuaRuntime(unpack_returned_tuples=True, encoding='latin-1')
    run = rt.eval(LUA)
    def py(v):
        if luajit21.lua_type(v) != 'table': return v
        ks = list(v.keys())
        if ks and all(isinstance(k, int) for k in ks) and sorted(ks) == list(range(1, len(ks) + 1)): return [py(v[i]) for i in range(1, len(ks) + 1)]
        return {str(k): py(v[k]) for k in ks}
    done = {}
    for name, level in sorted(missions().items()):
        if names and name not in names: continue
        bundle = os.path.join(paths.GAME, 'bundle', '%016x' % murmur64(level))
        if not os.path.exists(bundle): print('  no bundle:', name); continue
        want = '%016X' % murmur64(level + '_main_path')
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run([paths.DTMT, 'bundle', 'extract', '-i', '*.lua', bundle, tmp], capture_output=True, check=False)
            hit = [f for f in os.listdir(tmp) if f.upper().startswith(want)]
            if not hit: print('  no main path:', name); continue
            b = open(os.path.join(tmp, hit[0]), 'rb').read()
        i = b.find(b'\x1bFS')
        d = py(run((b'\x1bLJ\x02\x08' + b[i + 5:]).decode('latin-1')))
        d['mission'] = name; d['level'] = level
        json.dump(d, open(os.path.join(paths.DATA, 'levels', name + '.json'), 'w'))
        done[name] = sum(s.get('path_length', 0) for s in d['main_path_segments'])
        print('  %-24s %d segments  %6.0f m  crossroads: %d' % (name, len(d['main_path_segments']), done[name], len(d.get('crossroads') or {})))
    return done

STATION, BEACON = 0x6892876CE2C242EA, 0x085A71A96B4E3B1A          # unit names (hashed): health station, respawn beacon
def named(b, also=()):
    """units of a .level file whose own settings hold the name of a spawner group, spawner_... or one of also: (name, position)"""
    import struct
    if b'spawner_' not in b and not any(a in b for a in also): return
    I = lambda o: struct.unpack_from('<I', b, o)[0]; count, table = I(8), I(0x10)
    for i in range(count):                                   # one offset a unit; there: how many settings, each a path of names, a kind and a value
        o = I(table + 4 * i)
        if not o: continue
        n = I(o); o += 4
        for _ in range(n):
            o += 4 + 4 * I(o); kind = I(o); o += 4
            if kind == 3:
                l = I(o); v = b[o + 4:o + 4 + l].split(b'\0')[0]; o += 4 + (l + 3) // 4 * 4
                if v.startswith(b'spawner_') or v in also: yield v.decode(), struct.unpack_from('<3f', b, 0xc0 + 96 * i + 32)
            elif kind: o += 4
KEY = lambda s: murmur64(s) >> 32                            # how a setting's name is written in a .level file
BOSS, DAEMONHOST = 0x58484F8486ADB9AF, 0xDF67A4C80E455786   # unit names (hashed): places for bosses (and captains), places for Daemonhosts
def settings(b, i):
    """a unit's own settings in a .level file: {name (hashed): value}, for those that differ from the unit's usual ones"""
    import struct
    I = lambda o: struct.unpack_from('<I', b, o)[0]; o = I(I(0x10) + 4 * i); out = {}
    if not o: return out
    n = I(o); o += 4
    for _ in range(n):
        k = I(o); path = [I(o + 4 + 4 * j) for j in range(k)]; o += 4 + 4 * k; kind = I(o); o += 4; v = None
        if kind == 3: l = I(o); v = b[o + 4:o + 4 + l].split(b'\0')[0].decode('latin1'); o += 4 + (l + 3) // 4 * 4
        elif kind == 2: v = struct.unpack_from('<f', b, o)[0]; o += 4
        elif kind: v = I(o); o += 4
        for x in path: out.setdefault(x, v)
    return out
def events(name):
    """scripted event -> the spawner groups it uses; a random event -> those of all it may pick"""
    f = paths.SOURCE + '/scripts/settings/terror_event/terror_event_templates/terror_events_%s.lua' % name
    if not os.path.exists(f): return {}
    t = open(f, encoding='utf-8-sig').read(); E = {m.group(1): set(re.findall(r'spawner_group = "(\w+)"', m.group(2))) for m in re.finditer(r'\n\t\t([a-z0-9_]+) = \{(.*?)\n\t\t\}', t, re.S)}
    for m in re.finditer(r'\n\t\t([a-z0-9_]+) = \{(.*?)\n\t\t\}', t, re.S):
        for x in re.findall(r'"([a-z0-9_]+)"', m.group(2)):
            if x in E and x != m.group(1): E[m.group(1)] |= E[x]
    return E
def places(names=None):
    """What stands where on each map, as metres along its main path, added to data/levels/*.json: Medicae stations, rescue points, the named spawners
    of the scripted events (with the metres to the side) and, from those, where the objectives are; the places for bosses and Daemonhosts with the
    section they belong to (one boss a section at most), and every hidden door enemies may come out of"""
    import math, statistics, struct
    from . import cool, missions
    for name in sorted(names or missions.HAVOC_MAPS):
        f = os.path.join(paths.DATA, 'levels', name + '.json'); d = json.load(open(f)); found = {STATION: [], BEACON: []}; big = {BOSS: [], DAEMONHOST: []}; doors, kinds = [], set(); groups = {}; E = events(name); used = {g.encode() for G in E.values() for g in G}
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run([paths.DTMT, 'bundle', 'extract', '-i', '*.level', os.path.join(paths.GAME, 'bundle', '%016x' % murmur64(d['level'])), tmp], capture_output=True, check=False)
            B = [open(os.path.join(tmp, g), 'rb').read() for g in os.listdir(tmp)]
            for b in B:                                      # which units are doors: those that carry a spawner group somewhere
                if b'spawner_' in b: kinds |= {struct.unpack_from('<Q', b, 0xc0 + 96 * i + 16)[0] for i in range(struct.unpack_from('<I', b, 8)[0]) if KEY('spawner_groups') in settings(b, i)}
            for b in B:
                cool.breathe()
                for i in range(struct.unpack_from('<I', b, 8)[0]):      # 96 bytes a unit: id, name, position, rotation, scale
                    at = 0xc0 + 96 * i
                    if at + 96 > len(b): break
                    h = struct.unpack_from('<Q', b, at + 16)[0]
                    if h in found: found[h].append(struct.unpack_from('<3f', b, at + 32))
                    elif h in big: big[h].append((int(settings(b, i).get(KEY('section'), 1)), struct.unpack_from('<3f', b, at + 32)))
                    elif h in kinds: doors.append((bool(settings(b, i).get(KEY('exclude_from_pacing'))), struct.unpack_from('<3f', b, at + 32)))
                for v, p in named(b, used): groups.setdefault(v, []).append(p)
        P = missions.level(name)['points']; L = missions.level(name)['length']
        def along(p):
            cool.breathe(); i = min(range(len(P)), key=lambda i: math.dist(P[i], p)); a, b = P[max(0, i - 2)], P[min(len(P) - 1, i + 2)]
            side = (b[0] - a[0]) * (p[1] - P[i][1]) - (b[1] - a[1]) * (p[0] - P[i][0]); return i * 2, math.dist(P[i][:2], p[:2]) * (1 if side >= 0 else -1), math.dist(P[i], p)
        d['stations'], d['beacons'] = (sorted(x for x, _, off in map(along, found[h]) if off < 60) for h in (STATION, BEACON))
        for key, h in (('bosses', BOSS), ('daemonhosts', DAEMONHOST)): d[key] = sorted([s, x, round(y, 1)] for s, (x, y, off) in ((s, along(p)) for s, p in big[h]) if off < 60)
        d['doors'] = sorted([x, round(y, 1)] for shut, (x, y, off) in ((shut, along(p)) for shut, p in doors) if off < 45 and not shut)
        A = {v: sorted(map(along, G)) for v, G in sorted(groups.items())}; d['spawners'] = {v: [[x, round(y, 1)] for x, y, off in a if off < 70] for v, a in A.items()}
        d['arenas'] = []                                     # spawners far off the path often match the wrong stretch of it: left out here
        for at, _, names_ in missions.ARENAS[name]:
            X = [x for e in names_ for g in E.get(e, ()) for x, _, off in A.get(g, ()) if off < 35]; d['arenas'].append(statistics.median(X) if X else None)
        json.dump(d, open(f, 'w')); print('  %-14s %5.0f m  stations %s  rescue points %s  objectives %s (guessed %s)  %d spawner groups  boss places per section %s  %d doors' % (name, L, d['stations'], d['beacons'], d['arenas'], [round(a[0] * L) for a in missions.ARENAS[name]], len(groups), [sum(s == k for s, _, _ in d['bosses']) for k in sorted({s for s, _, _ in d['bosses']})], len(d['doors'])), flush=True)

if __name__ == '__main__':
    places(sys.argv[2:]) if sys.argv[1:2] == ['places'] else extract(sys.argv[1:] or None)
