-- The game's scripts are far larger than LuaJIT's default code cache; without this it recompiles endlessly.
jit.opt.start(3, "maxtrace=65535", "maxmcode=262144", "sizemcode=256", "maxrecord=16000", "maxside=300", "maxsnap=1500", "maxirconst=2000")
-- Engine layer: stands in for the Stingray/Darktide native API so the game's own Lua scripts can run headless.
-- Everything the game implements in Lua is loaded from source and runs unmodified. Only native calls live here.
-- Any native global that is not implemented below comes back as a logged stand-in: STUBS counts every use, and the
-- test suite fails if a stand-in is touched by code that affects results.
local ffi = require("ffi")
local floor, sqrt, huge = math.floor, math.sqrt, math.huge
if jit then jit.on() end
STUBS = {}
FAILS = {}

---------------------------------------------------------------- stand-ins
local function proxy(name)
	local mt = { __is_proxy = true, __name = name }
	local p = setmetatable({}, mt)
	mt.__index = function (t, k)
		if type(k) == "number" then return nil end
		local c = proxy(name .. "." .. tostring(k))
		rawset(t, k, c)
		return c
	end
	mt.__call = function () STUBS[name] = (STUBS[name] or 0) + 1 if STUB_TRACE and STUBS[name] == 1 then STUB_TRACE[name] = debug.traceback() end return nil end
	mt.__tostring = function () return "<" .. name .. ">" end
	mt.__concat = function (a, b) return tostring(a) .. tostring(b) end
	for _, op in ipairs({ "__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm" }) do mt[op] = function () STUBS[name .. op] = (STUBS[name .. op] or 0) + 1 return 0 end end
	mt.__lt = function () return false end
	mt.__le = function () return false end
	mt.__len = function () return 0 end
	return p
end
PROXY = proxy
function is_proxy(v) local mt = type(v) == "table" and getmetatable(v) return mt and mt.__is_proxy or false end

---------------------------------------------------------------- random numbers: two independent, reproducible streams
-- "spawn" drives the game's pacing scripts, "combat" drives everything the fight model rolls. Keeping them apart lets two
-- builds meet the same spawner rolls (paired comparisons).
local bit = require("bit")
local bxor, lshift, rshift, tobit = bit.bxor, bit.lshift, bit.rshift, bit.tobit
local streams = {}
local cur
local function new_stream(seed)
	seed = tobit(seed * 2654435 + 1013904223)
	local s = { x = bxor(seed, 0x5bd1e995), y = bxor(lshift(seed, 7), 362436069), z = bxor(rshift(seed, 3), 521288629), w = tobit(seed + 88675123) }
	if s.x == 0 then s.x = 123456789 end
	cur = s
	for _ = 1, 24 do RND() end
	return s
end
function RND()                                          -- xorshift128, uniform in [0, 1)
	local s = cur
	local t = bxor(s.x, lshift(s.x, 11))
	s.x, s.y, s.z = s.y, s.z, s.w
	local w = bxor(bxor(s.w, rshift(s.w, 19)), bxor(t, rshift(t, 8)))
	s.w = w
	return (w % 4294967296) / 4294967296
end
function SEED_STREAMS(seed)
	streams.spawn = new_stream(seed)
	streams.combat = new_stream(seed * 7 + 3)
	streams.player = new_stream(seed * 13 + 5)
	cur = streams.spawn
end
function STREAM(name) local old = cur cur = streams[name] return old end
function STREAM_SET(s) cur = s end
math.random = function (a, b)
	local r = RND()
	if not a then return r end
	if not b then a, b = 1, a end
	a, b = math.floor(a), math.floor(b)
	return a + floor(r * (b - a + 1))
end
math.randomseed = function () end
math.next_random = function (seed, a, b)                -- seeded generator used by level/roamer setup
	seed = tonumber(seed) % 2147483647
	if seed == 0 then seed = 1 end
	seed = (seed * 48271) % 2147483647
	local r = (seed - 1) / 2147483646
	if not a then return seed, r end
	if not b then a, b = 1, a end
	return seed, a + floor(r * (b - a + 1) * 0.9999999999)
end
SEED_STREAMS(1)

---------------------------------------------------------------- vectors
ffi.cdef [[ typedef struct { double x, y, z; } h40_vec3; typedef struct { double x, y, z, w; } h40_quat; ]]
local V, Q
local v_mt = {
	__add = function (a, b) return V(a.x + b.x, a.y + b.y, a.z + b.z) end,
	__sub = function (a, b) return V(a.x - b.x, a.y - b.y, a.z - b.z) end,
	__mul = function (a, b)
		if type(a) == "number" then return V(a * b.x, a * b.y, a * b.z) end
		if type(b) == "number" then return V(a.x * b, a.y * b, a.z * b) end
		return V(a.x * b.x, a.y * b.y, a.z * b.z)
	end,
	__div = function (a, b) return V(a.x / b, a.y / b, a.z / b) end,
	__unm = function (a) return V(-a.x, -a.y, -a.z) end,
	__eq = function (a, b) return ffi.istype("h40_vec3", a) and ffi.istype("h40_vec3", b) and a.x == b.x and a.y == b.y and a.z == b.z end,
	__index = function (v, k) if k == 1 then return v.x elseif k == 2 then return v.y elseif k == 3 then return v.z end end,
	__tostring = function (v) return string.format("Vector3(%.2f, %.2f, %.2f)", v.x, v.y, v.z) end,
}
V = ffi.metatype("h40_vec3", v_mt)
Q = ffi.metatype("h40_quat", { __index = function () end })
Vector3 = setmetatable({}, { __call = function (_, x, y, z) return V(x or 0, y or 0, z or 0) end })
local function len(v) return sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
Vector3.to_elements = function (v) return v.x, v.y, v.z end
Vector3.length = len
Vector3.x, Vector3.y, Vector3.z = function (v) return v.x end, function (v) return v.y end, function (v) return v.z end
Vector3.length_squared = function (v) return v.x * v.x + v.y * v.y + v.z * v.z end
Vector3.distance = function (a, b) local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z return sqrt(x * x + y * y + z * z) end
Vector3.distance_squared = function (a, b) local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z return x * x + y * y + z * z end
Vector3.dot = function (a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
Vector3.cross = function (a, b) return V(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) end
Vector3.normalize = function (v) local l = len(v) if l < 1e-9 then return V(0, 0, 0) end return V(v.x / l, v.y / l, v.z / l) end
Vector3.direction_length = function (v) local l = len(v) if l < 1e-9 then return V(0, 0, 0), 0 end return V(v.x / l, v.y / l, v.z / l), l end
Vector3.lerp = function (a, b, t) return V(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t) end
Vector3.add = function (a, b) return a + b end
Vector3.subtract = function (a, b) return a - b end
Vector3.multiply = function (a, b) return a * b end
Vector3.divide = function (a, b) return a / b end
Vector3.zero = function () return V(0, 0, 0) end
Vector3.up = function () return V(0, 0, 1) end
Vector3.down = function () return V(0, 0, -1) end
Vector3.forward = function () return V(0, 1, 0) end
Vector3.backward = function () return V(0, -1, 0) end
Vector3.right = function () return V(1, 0, 0) end
Vector3.left = function () return V(-1, 0, 0) end
Vector3.min = function (a, b) return V(math.min(a.x, b.x), math.min(a.y, b.y), math.min(a.z, b.z)) end
Vector3.max = function (a, b) return V(math.max(a.x, b.x), math.max(a.y, b.y), math.max(a.z, b.z)) end
Vector3.is_valid = function () return true end
Vector3.equal = function (a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
Vector3.angle = function (a, b) local d = Vector3.dot(a, b) / math.max(1e-9, len(a) * len(b)) return math.acos(math.max(-1, math.min(1, d))) end
Vector3.set_xyz = function (v, x, y, z) v.x, v.y, v.z = x, y, z end
Vector3.set_x = function (v, x) v.x = x end
Vector3.set_y = function (v, y) v.y = y end
Vector3.set_z = function (v, z) v.z = z end
Vector3.make_axes = function (v) local d = Vector3.normalize(v) local r = Vector3.normalize(Vector3.cross(d, V(0, 0, 1))) return r, Vector3.cross(r, d) end
Vector3.perpendicular = function (v) return Vector3.normalize(Vector3.cross(v, V(0, 0, 1))) end
Vector2 = function (x, y) return V(x, y, 0) end
Vector4 = proxy("Vector4")
Quaternion = setmetatable({}, { __call = function (_, axis, angle) return Quaternion.axis_angle(axis, angle) end })
Quaternion.identity = function () return Q(0, 0, 0, 1) end
Quaternion.from_elements = function (x, y, z, w) return Q(x, y, z, w) end
Quaternion.to_elements = function (q) return q.x, q.y, q.z, q.w end
Quaternion.axis_angle = function (axis, a) local s = math.sin(a / 2) return Q(axis.x * s, axis.y * s, axis.z * s, math.cos(a / 2)) end
Quaternion.look = function (d) local yaw = math.atan2(d.y, d.x) - math.pi / 2 return Q(0, 0, math.sin(yaw / 2), math.cos(yaw / 2)) end
Quaternion.rotate = function (q, v) local u = V(q.x, q.y, q.z) local t = Vector3.cross(u, v) * 2 return v + t * q.w + Vector3.cross(u, t) end
Quaternion.forward = function (q) return Quaternion.rotate(q, V(0, 1, 0)) end
Quaternion.right = function (q) return Quaternion.rotate(q, V(1, 0, 0)) end
Quaternion.up = function (q) return Quaternion.rotate(q, V(0, 0, 1)) end
Quaternion.multiply = function (a, b) return Q(a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y, a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x, a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w, a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z) end
Quaternion.inverse = function (q) return Q(-q.x, -q.y, -q.z, q.w) end
Quaternion.yaw = function (q) return math.atan2(2 * (q.w * q.z + q.x * q.y), 1 - 2 * (q.y * q.y + q.z * q.z)) end
Quaternion.pitch = function () return 0 end
Quaternion.to_yaw_pitch_roll = function (q) return Quaternion.yaw(q), 0, 0 end
Quaternion.yaw_pitch_roll = function (q) return Quaternion.yaw(q), 0, 0 end
Quaternion.lerp = function (a, b) return b end
Matrix4x4 = setmetatable({ identity = function () return {} end, set_up = NOP or function () end }, { __index = proxy("Matrix4x4") })
Quaternion.from_matrix4x4 = function () return Q(0, 0, 0, 1) end
-- boxes are engine objects, not tables: table.clone keeps them by reference, so they must not be Lua tables here either
ffi.cdef [[ typedef struct { double x, y, z; } h40_vbox; typedef struct { double x, y, z, w; } h40_qbox; ]]
local VB = ffi.metatype("h40_vbox", { __index = { unbox = function (b) return V(b.x, b.y, b.z) end, store = function (b, x, y, z) if type(x) == "number" then b.x, b.y, b.z = x, y, z else b.x, b.y, b.z = x.x, x.y, x.z end end } })
local QB = ffi.metatype("h40_qbox", { __index = { unbox = function (b) return Q(b.x, b.y, b.z, b.w) end, store = function (b, x, y, z, w) if type(x) == "number" then b.x, b.y, b.z, b.w = x, y, z, w else b.x, b.y, b.z, b.w = x.x, x.y, x.z, x.w end end } })
Vector3Box = setmetatable({ unbox = function (b) return b:unbox() end, store = function (b, ...) return b:store(...) end }, { __call = function (_, x, y, z) if type(x) == "number" then return VB(x, y, z) elseif x == nil then return VB(0, 0, 0) end return VB(x.x, x.y, x.z) end })
QuaternionBox = setmetatable({ unbox = function (b) return b:unbox() end, store = function (b, ...) return b:store(...) end }, { __call = function (_, x, y, z, w) if type(x) == "number" then return QB(x, y, z, w) elseif x == nil then return QB(0, 0, 0, 1) end return QB(x.x, x.y, x.z, x.w) end })
Matrix4x4Box = PROXY("Matrix4x4Box")

---------------------------------------------------------------- natives on the lua standard tables
local ok, tnew = pcall(require, "table.new")
local ok2, tclear = pcall(require, "table.clear")
table.clear = ok2 and tclear or function (t) for k in pairs(t) do t[k] = nil end end
table.clear_array = function (t, n) for i = 1, n or #t do t[i] = nil end end
Script = { new_array = function () return {} end, new_table = function () return {} end, new_map = function () return {} end, temp_byte_count = function () return 0 end, set_temp_byte_count = function () end, set_index_offset = function () end }
setmetatable(Script, { __index = proxy("Script") })
NOP = function () end
SILENT = true
LOGLINES = nil

---------------------------------------------------------------- module loading: always the game's own source text
local cache = {}
OVERRIDE = {}
function SETMOD(path, v) cache[path] = v end
function require(path)
	if type(path) ~= "string" then error("require of a non-string: " .. tostring(path)) end
	if path == "ffi" then return ffi end
	if path == "bit" then return bit end
	local c = cache[path]
	if c ~= nil then return c end
	if not path:find("/") then error("module '" .. path .. "' not found") end
	if OVERRIDE[path] then c = OVERRIDE[path]() cache[path] = c return c end
	local code = py_chunk(path)
	if not code then
		FAILS[#FAILS + 1] = "missing: " .. path
		cache[path] = proxy(path)
		return cache[path]
	end
	local f, e = loadstring(code, "@" .. path)
	if not f then error(e) end
	cache[path] = true
	local r = f()
	if r == nil then r = true end
	cache[path] = r
	return r
end
dofile = function (p) return require(p) end

---------------------------------------------------------------- engine globals
Unit = { alive = function (u) return u ~= nil and not u.deleted end, has_node = function () return true end, node = function () return 1 end, world_position = function (u) return u.pos end, local_position = function (u) return u.pos end,
	world_rotation = function (u) return u.rot or Quaternion.identity() end, local_rotation = function (u) return u.rot or Quaternion.identity() end, get_data = function (u, k) return u.data and u.data[k] end, set_data = function (u, k, v) u.data = u.data or {} u.data[k] = v end,
	level = function () return nil end, is_valid = function () return true end, flow_event = NOP, set_flow_variable = NOP, id_string = function (u) return tostring(u) end, find_actor = function (u, n) return rawget(_G, "ACTOR_OF") and ACTOR_OF(u, n) or nil end, actor = function (u, n) return rawget(_G, "ACTOR_OF") and ACTOR_OF(u, n) or nil end, world = function () return "world" end }
setmetatable(Unit, { __index = proxy("Unit") })
Application = setmetatable({ settings = function () return {} end, build = function () return "release" end, platform = function () return "win32" end, user_setting = function () return nil end, can_get_resource = function () return true end, is_dedicated_server = function () return true end, time_since_launch = function () return 0 end }, { __index = proxy("Application") })
BUILD, PLATFORM, IS_XBS, IS_PLAYSTATION, IS_WINDOWS, IS_GDK, EDITOR, LEVEL_EDITOR_TEST, DEDICATED_SERVER, HAS_STEAM, IS_MODDED = "release", "win32", false, false, true, false, false, false, false, false, false
LOCAL_CONTENT_REVISION, APPLICATION_SETTINGS, BUILD_IDENTIFIER, AUTH_PLATFORM = "", {}, "", "steam"
GameParameters = setmetatable({}, { __index = function () return nil end })
DevParameters = setmetatable({}, { __index = function () return nil end })
Profiler = { start = NOP, stop = NOP }
World = setmetatable({ physics_world = function () return "physics" end }, { __index = proxy("World") })
GameSession = setmetatable({ game_object_field = function (_, id, k) return id and type(id) == "table" and id[k] end, set_game_object_field = function (_, id, k, v) if type(id) == "table" then id[k] = v end end, game_object_exists = function () return true end }, { __index = proxy("GameSession") })
RPC = setmetatable({}, { __index = function () return NOP end })
callback = function (a, b, ...)
	local n = select("#", ...)
	local args = { ... }
	if type(a) == "table" then return function (...) local all = {} for i = 1, n do all[i] = args[i] end local m = select("#", ...) for i = 1, m do all[n + i] = select(i, ...) end return a[b](a, unpack(all, 1, n + m)) end end
	return a
end
Managers = setmetatable({ state = setmetatable({}, { __index = proxy("Managers.state") }) }, { __index = proxy("Managers") })

-- fall back to logged stand-ins for every other native global
setmetatable(_G, { __index = function (t, k)
	if type(k) ~= "string" then return nil end
	local p = proxy(k)
	rawset(t, k, p)
	return p
end })
rawset(_G, "G_Entities", {})
ALIVE, HEALTH_ALIVE, BLACKBOARDS, POSITION_LOOKUP = {}, {}, {}, {}
EMPTY_TABLE = {}

-- the game's own foundation layer
rawset(_G, "CLASSES", {})
for _, m in ipairs({ "error", "class", "settings", "table", "vector3", "quaternion", "math", "string", "callback", "script_unit" }) do
	if m == "error" then
		ferror = function (...) error(string.format(...), 2) end
		SETMOD("scripts/foundation/utilities/error", true)
	else require("scripts/foundation/utilities/" .. m) end
end
Log = { info = function (tag, fmt, ...) if LOGLINES then LOGLINES[#LOGLINES + 1] = "[" .. tostring(tag) .. "] " .. (select("#", ...) > 0 and pcall(string.format, fmt, ...) and string.format(fmt, ...) or tostring(fmt)) end end, debug = NOP, warning = NOP, error = NOP, exception = NOP }
Log.warning = function (...) return Log.info(...) end
Log.error = function (tag, fmt, ...) FAILS[#FAILS + 1] = "Log.error " .. tostring(tag) .. ": " .. tostring(fmt) return Log.info(tag, fmt, ...) end
Log.exception = Log.error
SETMOD("scripts/foundation/utilities/log", Log)
Odin = { get_mutator_templates = function () return {} end }
rawset(Unit, "material_id", function (n) return n end)
Color = setmetatable({}, { __index = function () return function () return { 255, 255, 255, 255 } end end, __call = function (_, a, r, g, b) return { a or 255, r or 255, g or 255, b or 255 } end })
NetworkLookup = nil
rawset(_G, "NetworkLookup", nil)
local lookup_loaded
setmetatable(_G, { __index = function (t, k)
	if k == "NetworkLookup" and not lookup_loaded then lookup_loaded = true local l = require("scripts/network_lookup/network_lookup") rawset(t, "NetworkLookup", l) return l end
	if type(k) ~= "string" then return nil end
	local p = PROXY(k)
	rawset(t, k, p)
	return p
end })
