"""Creates a LuaJIT runtime with the engine layer (lua/env.lua) that loads the game's own scripts from source."""
import os, sys
from lupa import luajit21
from . import paths, cool

_cache = {}
def chunk(path):
    cool.breathe()
    b = _cache.get(path)
    if b is None:
        p = '%s/%s.lua' % (paths.SOURCE, path)
        if not os.path.exists(p): return None
        b = open(p, 'rb').read()
        if b.startswith(b'\xef\xbb\xbf'): b = b[3:]
        _cache[path] = b
    return b

def new(*files):
    rt = luajit21.LuaRuntime(unpack_returned_tuples=True, encoding='utf-8')
    rt.globals().py_chunk = chunk
    rt.globals().py_breathe = cool.breathe
    if 'world.lua' in files and 'floor.lua' not in files: files = ('floor.lua',) + files      # the world asks it what is floor
    for f in ('env.lua',) + files: load(rt, f)
    if 'player.lua' in files:
        import json
        rt.globals().TRAIT_MAP = rt.table_from(json.load(open(paths.DATA + '/trait_map.json')))
    return rt

def load(rt, name):
    p = paths.LUA + '/' + name
    f = rt.eval('function(code, name) local f, e = loadstring(code, name) if not f then error(e) end return f() end')
    return f(open(p, encoding='utf-8').read(), '@' + name)

ltype = luajit21.lua_type
def py(v, depth=0, maxdepth=12):
    """Lua value -> plain Python"""
    if ltype(v) == 'table':
        if depth > maxdepth: return '...'
        ks = list(v.keys())
        if ks and all(isinstance(k, int) for k in ks) and sorted(ks) == list(range(1, len(ks) + 1)): return [py(v[i], depth + 1, maxdepth) for i in range(1, len(ks) + 1)]
        return {k if isinstance(k, (int, str)) else str(k): py(v[k], depth + 1, maxdepth) for k in ks}
    return v if ltype(v) is None else str(v)

def lua(rt, v):
    """plain Python -> Lua table"""
    if isinstance(v, dict): return rt.table_from({k: lua(rt, x) for k, x in v.items()})
    if isinstance(v, (list, tuple)): return rt.table_from([lua(rt, x) for x in v])
    return v
