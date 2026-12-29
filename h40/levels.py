"""Extract each mission's real main path (polyline, segments, crossroads) from the game bundles into data/levels/*.json.

Only needed again after a game patch that adds or changes maps:  py -3.13 -E -m h40.levels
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

if __name__ == '__main__':
    extract(sys.argv[1:] or None)
