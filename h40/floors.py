"""Real floors: reads the walkable areas of a mission (the game's NavData files) and unrolls them along the main path, the way the simulator sees a
level: x = metres along the path, y = metres to the side. Result: data/floors/<mission>.json, a grid of half metres with for every cell its height
against the path, the walking distance from the path, and for cells without floor whether that is a small thing to look over or a wall.

Only needed again after a game patch that changes the map:  py -3.13 -E -m h40.floors [mission ...]
"""
import base64, collections, json, math, os, re, struct, subprocess, sys, tempfile, zlib
from . import cool, levels, missions, paths
CELL, STEP, SIDE = 3.04, .5, 24.                             # metres: a cell of the game's floor, a cell of ours, how far to the side we look
JUMP = .9                                                    # a height difference between neighbours nobody walks over
def sector(b):
    """triangles of one NavData file: three corners each, in metres of the level"""
    I = lambda o: struct.unpack_from('<I', b, o)[0]; J = lambda o: struct.unpack_from('<i', b, o)[0]
    if I(0x4c) != 1: return                                  # the sparse files hold links, not floors
    base = 0xa4 + I(0xa4)
    for i in range(I(0xa0)):
        cool.breathe(); f = base + 8 * i + 4; c = f + I(f); cx, cy, n = J(c), J(c + 4), I(c + 0x10); a = c + 0x14 + I(c + 0x14)
        for k in range(n):
            r = a + 8 * k + 4; q = r + I(r); arr = lambda j: (I(q + 8 * j), q + 8 * j + 4 + I(q + 8 * j + 4))
            (nt, _), (nh, h), (nv, v), (nz, z) = arr(0), arr(2), arr(3), arr(4)
            if nh != 3 * nt or nz != nv: raise ValueError('unexpected floor data')
            V = [((cx + b[v + 2 * j] / 32) * CELL, (cy + b[v + 2 * j + 1] / 32) * CELL, struct.unpack_from('<f', b, z + 4 * j)[0]) for j in range(nv)]
            for t in range(nt): yield tuple(V[(I(h + 4 * (3 * t + e)) >> 14) & 0x3fff] for e in range(3))
def triangles(name):
    d = json.load(open(os.path.join(paths.DATA, 'levels', name + '.json'))); out = []
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run([paths.DTMT, 'bundle', 'extract', '-i', '*.23EE957DD4B1BB94', os.path.join(paths.GAME, 'bundle', '%016x' % levels.murmur64(d['level'])), tmp], capture_output=True, check=False)
        for f in sorted(os.listdir(tmp)): out += sector(open(os.path.join(tmp, f), 'rb').read())
    return out
def build(name):
    L = missions.level(name); P = L['points']; n = int(L['length'] / STEP) + 1; T = triangles(name); G = collections.defaultdict(list)
    for t in T:                                              # which triangles lie over each square metre
        cool.breathe(); xs, ys = [p[0] for p in t], [p[1] for p in t]
        for a in range(math.floor(min(xs)), math.floor(max(xs)) + 1):
            for b in range(math.floor(min(ys)), math.floor(max(ys)) + 1): G[a, b].append(t)
    def heights(x, y):
        out = []
        for (ax, ay, az), (bx, by, bz), (cx, cy, cz) in G.get((math.floor(x), math.floor(y)), ()):
            D = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
            if not D: continue
            u = ((by - cy) * (x - cx) + (cx - bx) * (y - cy)) / D; v = ((cy - ay) * (x - cx) + (ax - cx) * (y - cy)) / D
            if u > -.01 and v > -.01 and u + v < 1.01: out.append(u * az + v * bz + (1 - u - v) * cz)
        return out
    def at(x): i = min(len(P) - 1, int(x / 2)); j = min(len(P) - 1, i + 1); f = x / 2 - i; far = math.dist(P[i], P[j]) > 6; return P[i] if far else [P[i][k] + (P[j][k] - P[i][k]) * f for k in range(3)]
    C = [at(i * STEP) for i in range(n)]; N = []; w = int(6 / STEP)
    for i in range(n):                                       # sideways: square to the direction of the path over some 12 m
        a = b = i
        while a > 0 and i - a < w and math.dist(C[a], C[a - 1]) < 3: a -= 1
        while b < n - 1 and b - i < w and math.dist(C[b], C[b + 1]) < 3: b += 1
        dx, dy = C[b][0] - C[a][0], C[b][1] - C[a][1]; l = math.hypot(dx, dy)
        N.append((-dy / l, dx / l) if l > .5 else N[-1] if N else (0., 1.))
    near = collections.defaultdict(list)                     # path points by place, to tell to which stretch of the path a spot belongs
    for i in range(0, n, 2): near[int(C[i][0] // 12), int(C[i][1] // 12)].append(i)
    def belongs(p, i, y):
        best, bi = 1e9, i
        for a in range(int(p[0] // 12) - 2, int(p[0] // 12) + 3):
            for b in range(int(p[1] // 12) - 2, int(p[1] // 12) + 3):
                for k in near.get((a, b), ()):
                    q = C[k]; d = (q[0] - p[0]) ** 2 + (q[1] - p[1]) ** 2 + 4 * (q[2] - p[2]) ** 2
                    if d < best: best, bi = d, k
        return abs(bi - i) * STEP <= 4 + abs(y) * .75
    m = int(SIDE / STEP); W = 2 * m + 1; H = {}; D = {}; Q = collections.deque(); lost = 0
    for i in range(n):
        cool.breathe(); z = [h for h in heights(C[i][0], C[i][1]) if abs(h - C[i][2]) < 1.5]
        H[i, 0] = min(z, key=lambda h: abs(h - C[i][2])) - C[i][2] if z else 0.; lost += not z; D[i, 0] = 0.; Q.append((i, 0))
    while Q:                                                 # outwards from the path, over floor only
        cool.breathe(); i, j = Q.popleft(); h, d = H[i, j], D[i, j]
        for a, b in ((0, 1), (0, -1), (1, 0), (-1, 0)):
            u = i + a, j + b
            if u in H or not 0 <= u[0] < n or abs(u[1]) > m: continue
            y = u[1] * STEP; x0 = C[u[0]][0] + N[u[0]][0] * y; y0 = C[u[0]][1] + N[u[0]][1] * y
            z = [q - C[u[0]][2] for q in heights(x0, y0)]; z = [q for q in z if abs(q - h) <= JUMP]
            if z and belongs((x0, y0, z[0] + C[u[0]][2]), u[0], y): H[u] = min(z, key=lambda q: abs(q - h)); D[u] = d + STEP; Q.append(u)
    kind = {}                                                # holes in the floor: small ones are crates and pillars, the rest is wall
    for i in range(n):
        for j in range(-m, m + 1):
            if (i, j) in H or (i, j) in kind: continue
            cool.breathe()
            Q, part, edge = [(i, j)], {(i, j)}, False
            while Q:
                a, b = Q.pop()
                for c in ((a + 1, b), (a - 1, b), (a, b + 1), (a, b - 1)):
                    if not 0 <= c[0] < n or abs(c[1]) > m: edge = True; continue
                    if c not in H and c not in part: part.add(c); Q.append(c)
            for c in part: kind[c] = 1 if not edge and len(part) * STEP * STEP <= 12 else 2
    h = bytearray(); k = bytearray()                         # row by row along the path: height in decimetres + 128 (0 = no floor), kind or walking distance
    for i in range(n):
        for j in range(-m, m + 1):
            f = (i, j) in H; h.append(max(1, min(255, round(H[i, j] * 10) + 128)) if f else 0); k.append(min(250, round(D[i, j] * 4)) if f else kind[i, j])
    pack = lambda b: base64.b64encode(zlib.compress(bytes(b), 9)).decode()
    return dict(mission=name, step=STEP, rows=W, n=n, height=pack(h), info=pack(k)), dict(triangles=len(T), floor=len(H) * STEP * STEP, off_path=lost, width=sorted(sum((i, j) in H for j in range(-m, m + 1)) * STEP for i in range(n)), low=sum(v == 1 for v in kind.values()) * STEP * STEP)
def main(names):
    os.makedirs(os.path.join(paths.DATA, 'floors'), exist_ok=True)
    for name in names:
        d, s = build(name); f = os.path.join(paths.DATA, 'floors', name + '.json'); json.dump(d, open(f, 'w')); w = s['width']; q = lambda k: w[int(k * (len(w) - 1))]
        print('%-14s %6d triangles, %6.0f m2 of floor along the path, %.0f m2 of low things, %d of %d path cells without floor, width 10/50/90%%: %.1f / %.1f / %.1f m, %d kB' % (name, s['triangles'], s['floor'], s['low'], s['off_path'], d['n'], q(.1), q(.5), q(.9), os.path.getsize(f) // 1024), flush=True)
if __name__ == '__main__': main(sys.argv[1:] or missions.HAVOC_MAPS)
