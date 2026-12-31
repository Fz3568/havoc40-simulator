-- Real floors: the level's walkable ground, unrolled along the main path (h40/floors.py) as a grid of half metres. x = metres along the path,
-- y = metres to the side, so everything else keeps its coordinates. With FL.on = false there is only an empty field, for tests, and all of this
-- steps aside. Walking slides along walls and goes round them, sight ends at walls, spawns land on floor.
FL = { on = false }
local FL = FL
local ffi = require("ffi")
local floor, abs, max, min, sqrt, cos, sin, random, ceil = math.floor, math.abs, math.max, math.min, math.sqrt, math.cos, math.sin, math.random, math.ceil
local H, K, N, R, M = nil, nil, 0, 0, 0                       -- height + 128 in decimetres (0 = no floor); distance to the path in quarter metres, or 1 = low thing, 2 = wall; columns, rows, middle row
local RISE = 9                                               -- decimetres between neighbours that nobody walks over
local fields, spots = {}, {}
function FL.off() FL.on = false end
function FL.load(n, rows, height, info)
	N, R, M = n, rows, (rows - 1) / 2
	H, K = ffi.new("uint8_t[?]", n * rows), ffi.new("uint8_t[?]", n * rows)
	ffi.copy(H, height, n * rows) ffi.copy(K, info, n * rows)
	fields, spots, FL.on = setmetatable({}, { __mode = "k" }), {}, true
end
local function cell(x, y)
	local i, j = floor(x * 2 + 0.5), floor(y * 2 + 0.5) + M
	if i < 0 or i >= N or j < 0 or j >= R then return nil end
	return i * R + j
end
local function place(c) local i = floor(c / R) return i * 0.5, (c - i * R - M) * 0.5 end
function FL.ok(x, y) local c = cell(x, y) return c and H[c] > 0 or false end
local function snap(x, y)                                    -- the nearest cell with floor
	x = max(0, min((N - 1) * 0.5, x))
	local c = cell(x, max(-M * 0.5, min(M * 0.5, y)))
	if H[c] > 0 then return c end
	local i, j = floor(c / R), c % R
	for r = 1, 12 do
		local best, bd
		for a = -r, r do
			for b = -r, r, abs(a) == r and 1 or 2 * r do
				local u, v = i + a, j + b
				if u >= 0 and u < N and v >= 0 and v < R and H[u * R + v] > 0 then local d = a * a + b * b if not bd or d < bd then best, bd = u * R + v, d end end
			end
		end
		if best then return best end
	end
	return i * R + M                                         -- the path itself is always walkable
end
function FL.near(x, y) if FL.ok(x, y) then return x, y end return place(snap(x, y)) end
-- can one walk straight from a to b? Answers how far it goes as well
function FL.clear(xa, ya, xb, yb)
	local c = cell(xa, ya)
	if not c or H[c] == 0 then c = snap(xa, ya) end
	local dx, dy = xb - xa, yb - ya
	local n = ceil(max(abs(dx), abs(dy)) / 0.35)
	local x, y = xa, ya
	for k = 1, n do
		local px, py = xa + dx * k / n, ya + dy * k / n
		local q = cell(px, py)
		if not q or H[q] == 0 or q ~= c and abs(H[q] - H[c]) > RISE + 3 then return false, x, y end
		c, x, y = q, px, py
	end
	return true, x, y
end
-- does one see from a to b? Crates and pillars are looked over; walls count from 0.8 m on, so that a corner is not a wall. From well above one looks
-- over the edge one stands behind.
function FL.sight(xa, ya, xb, yb)
	local dx, dy = xb - xa, yb - ya
	local n = ceil(max(abs(dx), abs(dy)) / 0.4)
	local a, b = cell(xa, ya), cell(xb, yb)
	local limit = a and b and H[a] > 0 and H[b] > 0 and abs(H[a] - H[b]) >= 15 and 7 or 2
	local run = 0
	for k = 1, n - 1 do
		local q = cell(xa + dx * k / n, ya + dy * k / n)
		if not q or H[q] == 0 and K[q] == 2 then run = run + 1 if run >= limit then return false end else run = 0 end
	end
	return true
end
-- the one place where anybody's position changes: straight on, along the wall, or not at all. Answers whether something was in the way
function FL.put(p, x, y, side)
	local long = W.level.length
	if long > 0 then x = max(0, min(long, x)) end             -- the bench has no level
	if not FL.on then p.x, p.y = x, max(-side, min(side, y)) return false end
	local c = cell(p.x, p.y)
	if not c or H[c] == 0 then c = snap(p.x, p.y) p.x, p.y = place(c) end
	local dx, dy = x - p.x, y - p.y
	local n = ceil(max(abs(dx), abs(dy)) / 0.4)
	local hit = false
	local function free(px, py) local q = cell(px, py) return q and (q == c or H[q] > 0 and abs(H[q] - H[c]) <= RISE + 3) and q or nil end
	for _ = 1, n do
		local sx, sy = dx / n, dy / n
		local q = free(p.x + sx, p.y + sy)
		if q then p.x, p.y, c = p.x + sx, p.y + sy, q
		else
			hit = true
			q = free(p.x + sx, p.y)
			if q and abs(sx) > 1e-4 then p.x, c = p.x + sx, q
			else
				q = free(p.x, p.y + sy)
				if q and abs(sy) > 1e-4 then p.y, c = p.y + sy, q else break end
			end
		end
	end
	return hit
end

---------------------------------------------------------------- ways round corners
-- For everybody somebody walks to there is a map of walking distances around him, filled outwards from where he stands (2 a step, 3 across) and
-- renewed when he has moved. Whoever has no straight way goes downhill on it.
local REACH, FAR = 90, 65535                                 -- columns to either side: 45 m
local function flood(f, c)
	local ci = floor(c / R)
	local i0, i1 = max(0, ci - REACH), min(N - 1, ci + REACH)
	local base = i0 * R
	f.d = f.d or ffi.new("uint16_t[?]", (2 * REACH + 1) * R)
	local d = f.d
	ffi.fill(d, (2 * REACH + 1) * R * 2, 0xff)
	f.i0, f.i1 = i0, i1
	local q, n = { [0] = { c }, {}, {}, {} }, { [0] = 1, 0, 0, 0 }
	d[c - base] = 0
	local left, dist = 1, 0
	while left > 0 do
		local b = dist % 4
		local list, k = q[b], 1
		while k <= n[b] do
			local u = list[k]
			k, left = k + 1, left - 1
			if d[u - base] == dist then
				local i, j, h = floor(u / R), u % R, H[u]
				for a = i > i0 and -1 or 0, i < i1 and 1 or 0 do
					for e = j > 0 and -1 or 0, j < R - 1 and 1 or 0 do
						if a ~= 0 or e ~= 0 then
							local v = u + a * R + e
							if H[v] > 0 and abs(H[v] - h) <= RISE and (a == 0 or e == 0 or H[u + a * R] > 0 and H[u + e] > 0) then      -- never across a corner
								local w = dist + ((a ~= 0 and e ~= 0) and 3 or 2)
								if w < d[v - base] then
									d[v - base] = w
									local m = w % 4
									n[m] = n[m] + 1
									q[m][n[m]] = v
									left = left + 1
								end
							end
						end
					end
				end
			end
		end
		n[b] = 0
		dist = dist + 1
	end
end
local function field(key, x, y)
	local f = fields[key]
	if not f then f = { t = -1 } fields[key] = f end
	if not f.x or (abs(f.x - x) + abs(f.y - y) > 0.8 and W.t >= f.t) or W.t < f.t - 1 then
		f.x, f.y, f.t = x, y, W.t + 0.4
		flood(f, snap(x, y))
		FL.floods = (FL.floods or 0) + 1
	end
	return f
end
local function downhill(c, value, x, y)                      -- the next cells on the way down, as far as they can be walked to in a straight line from x, y
	local tx, ty
	local mx, my = place(c)
	for _ = 1, 9 do
		local i, j = floor(c / R), c % R
		local best, bv = nil, value(c)
		for a = i > 0 and -1 or 0, i < N - 1 and 1 or 0 do
			for e = j > 0 and -1 or 0, j < R - 1 and 1 or 0 do
				local v = c + a * R + e
				if H[v] > 0 and abs(H[v] - H[c]) <= RISE and (a == 0 or e == 0 or H[c + a * R] > 0 and H[c + e] > 0) then local w = value(v) if w < bv then best, bv = v, w end end
			end
		end
		if not best then break end
		local px, py = place(best)
		if not FL.clear(x, y, px, py) then
			if not tx then if abs(x - mx) + abs(y - my) > 0.12 then return mx, my end return px, py end      -- at a corner: first to the middle of the cell
			break
		end
		c, tx, ty = best, px, py
	end
	return tx or x, ty or y
end
-- where to walk now to get to (tx, ty). key: whom the map of distances belongs to, somebody with a pos or a table of one's own; nil = just go
function FL.way(o, tx, ty, key)
	if not FL.on or not key then return tx, ty, false end
	local ways = o.fl_ways
	if not ways then ways = setmetatable({}, { __mode = "k" }) o.fl_ways = ways end
	local w, p, t = ways[key], o.pos, W.t
	if w and t < w.t and abs(w.tx - tx) + abs(w.ty - ty) < 0.8 then
		if not w.round then return tx, ty, false end
		if abs(w.x - p.x) + abs(w.y - p.y) > 0.25 then return w.x, w.y, true end
	end
	w = w or {}
	ways[key] = w
	w.t, w.tx, w.ty, w.round = t + 0.2 + 0.1 * random(), tx, ty, false
	if FL.clear(p.x, p.y, tx, ty) then return tx, ty, false end
	local gx, gy = tx, ty
	if key.pos then gx, gy = key.pos.x, key.pos.y end
	local f = field(key, gx, gy)
	local c = snap(p.x, p.y)
	local i = floor(c / R)
	if i >= f.i0 and i <= f.i1 and f.d[c - f.i0 * R] < FAR then
		local d, base, i0, i1 = f.d, f.i0 * R, f.i0, f.i1
		w.x, w.y = downhill(c, function (v) local k = floor(v / R) if k < i0 or k > i1 then return FAR end return d[v - base] end, p.x, p.y)
	elseif abs(p.y) > 0.6 then w.x, w.y = downhill(c, function (v) return K[v] end, p.x, p.y)      -- far away: first to the path, then along it
	else w.x, w.y = p.x + (tx > p.x and 2.5 or -2.5), 0 end
	if abs(w.x - p.x) + abs(w.y - p.y) < 0.05 then return tx, ty, false end
	w.round = true
	return w.x, w.y, true
end
-- a direction nobody planned: away from somebody, sideways. If there is a wall, the nearest direction that is free
local TURNS = { 0.7, -0.7, 1.4, -1.4, 2.1, -2.1 }
function FL.steer(p, dx, dy, flip)
	if not FL.on or FL.clear(p.x, p.y, p.x + dx * 1.6, p.y + dy * 1.6) then return dx, dy end
	for i = 1, #TURNS do
		local a = TURNS[i] * (flip and -1 or 1)
		local x, y = dx * cos(a) - dy * sin(a), dx * sin(a) + dy * cos(a)
		if FL.clear(p.x, p.y, p.x + x * 1.6, p.y + y * 1.6) then return x, y end
	end
	return dx, dy
end

-- a pool of so many square metres poured out at x, y: which cells it covers and in what order, by the way it runs, so round corners and never through walls
function FL.pool(x, y, area)
	local want, c = max(1, floor(area * 4 + 0.5)), snap(x, y)
	local rank, k, d = {}, 0, { [c] = 0 }
	local q, dist, left = { [0] = { c } }, 0, 1
	while left > 0 and k < want do
		local list = q[dist]
		for x = 1, list and #list or 0 do
			local u = list[x]
			left = left - 1
			if not rank[u] and d[u] == dist then
				k = k + 1
				rank[u] = k
				if k >= want then break end
				local i, j, h = floor(u / R), u % R, H[u]
				for a = i > 0 and -1 or 0, i < N - 1 and 1 or 0 do
					for e = j > 0 and -1 or 0, j < R - 1 and 1 or 0 do
						local v = u + a * R + e
						if v ~= u and H[v] > 0 and abs(H[v] - h) <= RISE and (a == 0 or e == 0 or H[u + a * R] > 0 and H[u + e] > 0) then
							local w = dist + ((a ~= 0 and e ~= 0) and 3 or 2)
							if not d[v] or w < d[v] then d[v] = w q[w] = q[w] or {} local l = q[w] l[#l + 1] = v left = left + 1 end
						end
					end
				end
			end
		end
		q[dist] = nil
		dist = dist + 1
	end
	return rank, k
end

---------------------------------------------------------------- where things can appear
-- the floor of ten metres of path, sorted by how far one walks from it: the game's three subgroups
-- (main_path_settings.lua: up to 25, 50 and 75 m of walking). What lies further to the side than the plan shows is not there: a ring without
-- floor on the plan gets no packs, they would stand in rooms nobody walks into
local NEAR, MID = 100, 200                                   -- quarter metres: 25 and 50 m
function FL.spots(g, sub, size)
	local s = spots[g]
	if not s then
		s = { {}, {}, {} }
		for i = max(0, floor((g - 1) * size * 2)), min(N - 1, floor(g * size * 2) - 1) do for j = 0, R - 1 do local c = i * R + j if H[c] > 0 then local l = s[K[c] < NEAR and 1 or K[c] < MID and 2 or 3] l[#l + 1] = c end end end
		spots[g] = s
	end
	return s[sub]
end
function FL.spot(g, sub, size) local l = FL.spots(g, sub, size) local c = l[1] and l[random(#l)] or snap((g - 0.5) * size, 0) return place(c) end
FL.place, FL.cell, FL.snap = place, cell, snap
function FL.sub(x, y) local c = snap(x, y) return K[c] < NEAR and 1 or K[c] < MID and 2 or 3 end
function FL.around(x, y, n, each)                            -- n places round a spot, close together, all to be walked to from it
	local out, k = {}, 0
	x, y = FL.near(x, y)
	for r = 0, 6 do
		for a = 0, r == 0 and 0 or 6 * r - 1 do
			local w = a / max(1, 6 * r) * 2 * math.pi
			local px, py = x + cos(w) * r * 1.4, y + sin(w) * r * 1.4
			if FL.clear(x, y, px, py) then k = k + 1 out[k] = { px, py } if k >= n then return out end end
		end
	end
	for i = k + 1, n do out[i] = out[random(max(1, k))] end
	return out
end
