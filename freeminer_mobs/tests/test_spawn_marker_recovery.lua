local raw = 'test:mob@0:0:0\tpending\t100\t60\t0\t1,2,3'
local storage = {
 get_string = function(_, key)
  if key == 'spawn_markers_v1' then return raw end
  return ''
 end,
 set_string = function(_, key, value)
  if key == 'spawn_markers_v1' then raw = value end
 end,
}
local full_info_calls = 0
local globalsteps = {}
local engine = core
if type(engine) ~= "table" or
		type(engine.native_mob_spawn_storage_context) ~= "function" then
	return
end
local core = setmetatable({
 log = function() end,
	register_globalstep = function(fn) globalsteps[#globalsteps + 1] = fn end,
	register_native_periodic_step = function() return false end,
	register_on_shutdown = function() end,
	get_native_mob_identity = function() return nil end,
	get_native_mob_info = function() full_info_calls = full_info_calls + 1; return nil end,
	get_objects_inside_radius = function() return {} end,
}, {__index = engine})
local api = dofile('mods/freeminer/freeminer_mobs/fm_mob_spawn_storage.lua')(
 core, storage, 30000, 1875)
assert(api.ensure_markers_loaded(200))
assert(api.resolve_marker('test:mob', {x=0,y=0,z=0}, 200),
 'a recorded spawn must remain reserved when no active mob is visible')
assert(not api.begin_marker('test:mob', {x=0,y=0,z=0}, 60, 200),
 'an unresolved marker must not be overwritten by a new spawn')
assert(raw:find('1,2,3', 1, true), 'the persisted reservation was removed')
assert(full_info_calls == 0, 'spawn marker recovery should use the narrow identity query')

local saved = ''
local drop_write = true
local failed_storage = {
 get_string = function(_, key)
  if key == 'spawn_markers_v1' then return saved end
  return ''
 end,
 set_string = function(_, key, value)
  if key == 'spawn_markers_v1' and not drop_write then saved = value end
 end,
}
local failed_api = dofile('mods/freeminer/freeminer_mobs/fm_mob_spawn_storage.lua')(
 core, failed_storage, 30000, 1875)
assert(failed_api.ensure_markers_loaded(200))
assert(not failed_api.begin_marker('test:mob', {x=0,y=0,z=0}, 60, 200),
 'a silently dropped marker write must not admit a spawn')
assert(not failed_api.markers_loaded(), 'an unverified write must require a reload')
drop_write = false
for _ = 1, 5 do globalsteps[#globalsteps](5) end
assert(failed_api.ensure_markers_loaded(200))
assert(failed_api.begin_marker('test:mob', {x=0,y=0,z=0}, 60, 200))
assert(saved:find('test:mob@0:0:0', 1, true))

local ambiguous_raw = 'test:mob@00:0:0\tpending\t100\t60\t0\t1,2,3'
local ambiguous_storage = {
 get_string = function(_, key)
  if key == 'spawn_markers_v1' then return ambiguous_raw end
  return ''
 end,
 set_string = function() error('invalid marker must not be rewritten automatically') end,
}
local ambiguous_api = dofile('mods/freeminer/freeminer_mobs/fm_mob_spawn_storage.lua')(
 core, ambiguous_storage, 30000, 1875)
assert(not ambiguous_api.ensure_markers_loaded(200),
 'a noncanonical block key must not bypass marker lookup')
