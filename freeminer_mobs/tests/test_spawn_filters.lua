local tick, mods_loaded, humidity, calls, spawns, last_spawn = nil, nil, nil, 0, 0, nil
local saved, configured_x, configured_width = {}, 0, 10
local biome, lookups, commands, probes = nil, 0, {}, 0
local upper_terrain = false
local protected_y = nil
local upper_surface_y, roof_at = 4, false
local path_available = false
local natural_setting = true
local brain_settings = {}
local game_time = 0
local spawn_axis = 0
table.copy = table.copy or function(value)
	local result = {}
	for key, item in pairs(value) do
		result[key] = type(item) == "table" and table.copy(item) or item
	end
	return result
end
local player = {get_pos = function() return {x=0,y=1,z=0} end}
core = {
 registered_nodes = {['default:stone']={walkable=true}, ['default:dirt_with_grass']={walkable=true}, ['default:dirt']={walkable=true}, air={walkable=false}},
 registered_items = {}, registered_entities = {
  ['test:animal'] = setmetatable({type='animal'}, {__index={_cmi_is_mob=true}}),
  ['test:helper'] = {_cmi_is_mob=true}, ['__builtin:item'] = {},
 }, registered_native_mobs = {},
 registered_native_mob_spawns = {}, native_mob_spawn_order = {},
 item_eat = function() return function() end end,
 register_craftitem = function() end,
 register_native_mob = function(name, def)
  if def.hunt_lua_groups and #def.hunt_lua_groups > 0 then
   assert(type(def.can_hunt_lua) == 'function', name .. ' needs a Lua group-prey callback')
  end
  def.spawn_min_temperature=def.spawn_min_temperature or -32768
  def.spawn_max_temperature=def.spawn_max_temperature or 32767
  def.spawn_min_humidity=def.spawn_min_humidity or 0
  def.spawn_max_humidity=def.spawn_max_humidity or 100
  core.registered_native_mobs[name]=def
 end,
 register_native_mob_spawn = function(name, rule)
  rule.time_min=rule.time_min or -1
  rule.time_max=rule.time_max or -1
  core.registered_native_mob_spawns[name]=rule
  table.insert(core.native_mob_spawn_order, name)
 end,
 get_mod_storage = function() return {get_int=function(_, k) return tonumber(saved[k]) or 0 end, set_int=function(_, k, v) saved[k]=tostring(v) end, get_string=function(_, k) return saved[k] or "" end, set_string=function(_, k, v) saved[k]=v end} end,
 get_gametime=function() return game_time end,
 get_timeofday=function() return 0.5 end,
 serialize=function(t) return t.x .. "," .. t.z end,
 deserialize=function(s) local x,z=s:match("^([%-0-9]+),([%-0-9]+)$"); if x then return {x=tonumber(x),z=tonumber(z)} end end,
 log=function() end,
 pos_to_string=function(pos) return pos.x..","..pos.y..","..pos.z end,
 register_on_mods_loaded=function(f) mods_loaded=f end,
 register_on_shutdown=function() end,
 validate_native_mob_definitions=function() end,
 register_globalstep=function(f) tick=f end,
 register_chatcommand=function(name, def) commands[name]=def end,
 get_player_by_name=function() return player end,
 get_native_mob_level_sample=function(pos) return {position=pos, field=0.25, level=2} end,
	get_native_mob_position_limit=function() return 30000 end,
 native_mob_has_ground_path=function() return path_available end,
 get_connected_players=function() return {player} end,
	settings={get_bool=function(_, key) if key=='fm_deep_crawler_hunt_players' then return false end return natural_setting end, get=function(_, key) if key:find('_brain_',1,true) then return brain_settings[key] end if key=='fm_mob_progression_center_x' then return tostring(configured_x) end if key=='fm_mob_progression_center_z' then return '0' end if key=='fm_mob_progression_band_width' then return tostring(configured_width) end return '1' end},
 get_node_or_nil=function(p)
  probes=probes+1
  local y=math.floor(p.y+0.5)
  if y==0 or (upper_terrain and y==upper_surface_y) then return {name='default:dirt_with_grass'} end
  if roof_at and y==8 then return {name='default:stone'} end
  return {name='air'}
 end,
 get_node_light=function() return 12 end,
 get_item_group=function(name, group) return name=='default:dirt_with_grass' and group=='soil' and 1 or 0 end,
 is_native_mob_spawn_block_active=function() return true end,
 is_protected=function(p) return p.y==protected_y end,
 get_objects_inside_radius=function() return {} end,
 get_biome_data=function() lookups=lookups+1; return biome and {biome=1} end,
 get_biome_name=function() return biome end,
 get_native_mob_heat=function() return 25 end,
 get_native_mob_humidity=function() calls=calls+1; return humidity end,
 get_node_boxes=function() return {{-.5,-.5,-.5,.5,.5,.5}} end,
 add_native_mob=function(_, name) assert(name=='freeminer:cow' or name=='freeminer:cave_rat' or name=='freeminer:sheep'); last_spawn=name; spawns=spawns+1; return {} end,
}
local trace_messages = {}
local allow_spawn_trace = false
core.get_modpath = function() return 'mods/freeminer/freeminer_mobs' end
local settings_get = core.settings.get
core.settings.get = function(self, key)
	if key == 'debug_log_level' then return 'trace' end
	return settings_get(self, key)
end
core.native_mob_trace_enabled = function(species, position, family)
	assert(family == 'spawn')
	return allow_spawn_trace
end
core.log = function(level, message)
	if message:find('event=spawn_rejected', 1, true) then
		trace_messages[#trace_messages + 1] = message
	end
end
vector={distance=function(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2) end}
math.random=function(a,b)
	if a then
		if a==0 and b==15 then
			spawn_axis=spawn_axis+1
			return spawn_axis%2==1 and 12 or 0
		end
		return a
	end
	return 0
end
dofile('mods/freeminer/freeminer_mobs/fm_mobs.lua')
local expected_mesh_yaw = {
	['fm_mob_rat.b3d'] = 270,
	['fm_mob_cow.b3d'] = 270,
	['fm_mob_bird.b3d'] = 270,
	['fm_mob_bat.b3d'] = 270,
	['fm_mob_gull.b3d'] = 270,
	['fm_mob_rabbit.b3d'] = 270,
	['fm_mob_sheep.b3d'] = 270,
	['fm_mob_fish.b3d'] = 270,
	['fm_mob_clownfish.b3d'] = 270,
	['fm_mob_shark.b3d'] = 270,
	['fm_mob_spider.b3d'] = 270,
	['fm_mob_bramble_prowler.b3d'] = 270,
	['fm_mob_npc.b3d'] = 0,
	['fm_mob_cat.b3d'] = 270,
	['fm_mob_bee.b3d'] = 270,
	['fm_mob_fox.b3d'] = 270,
	['fm_mob_cliff_raptor.b3d'] = 270,
	['fm_mob_cave_salamander.b3d'] = 270,
	['fm_mob_rock_hyrax.b3d'] = 270,
	['fm_mob_magma_elemental.b3d'] = 270,
	['fm_mob_stone_guardian.b3d'] = 270,
}
local checked_meshes = {}
for name, definition in pairs(core.registered_native_mobs) do
	local properties = definition.initial_properties
	if properties.visual == 'mesh' then
		local expected = expected_mesh_yaw[properties.mesh]
		assert(expected ~= nil, 'missing expected yaw for ' .. properties.mesh .. ' (' .. name .. ')')
		assert(properties.automatic_face_movement_dir == expected,
			'mesh yaw mismatch for ' .. properties.mesh .. ' (' .. name .. ')')
		checked_meshes[properties.mesh] = true
	end
end
for mesh in pairs(expected_mesh_yaw) do
	assert(checked_meshes[mesh], 'expected mesh was not registered: ' .. mesh)
end
local cat = assert(core.registered_native_mobs['freeminer:cat'])
assert(cat.hunt_species[1] == 'freeminer:rat' and
	cat.hunt_species[2] == 'freeminer:cave_rat' and cat.home_radius == 32)
for name in pairs(core.registered_native_mob_spawns) do
	local definition = assert(core.registered_native_mobs[name],
		'natural spawn has no mob definition: ' .. name)
	local min_temperature = definition.spawn_min_temperature
	local max_temperature = definition.spawn_max_temperature
	assert(type(min_temperature) == 'number' and type(max_temperature) == 'number' and
		min_temperature > -32768 and max_temperature < 32767 and
		min_temperature <= max_temperature,
		'natural mob needs explicit ordered temperature bounds: ' .. name)
end
local cliff_goat_rule = core.registered_native_mob_spawns['freeminer:cliff_goat']
assert(cliff_goat_rule and cliff_goat_rule.surface_slope_min == 1 and
	cliff_goat_rule.surface_slope_max == 3)
local function only_spawn_rule(name)
	for mob_name, rule in pairs(core.registered_native_mob_spawns) do
		rule.enabled=mob_name==name
		if mob_name==name then rule.group_min=1;rule.group_max=1 end
	end
end
only_spawn_rule('freeminer:cow')
local cow_definition = assert(core.registered_native_mobs['freeminer:cow'])
local cow_reproduction = assert(cow_definition.reproduction)
assert(cow_reproduction.enabled and cow_reproduction.allow_wild)
assert(cow_reproduction.radius == 8 and cow_reproduction.reach == 1.5)
assert(cow_reproduction.satiety == 85 and cow_reproduction.cost == 20)
assert(cow_reproduction.cooldown == 3600 and cow_reproduction.child_level == 1)
assert(cow_definition.growth_seconds == 1200 and cow_definition.growth_initial_scale == 0.5)
assert(cow_definition.parent_follow_distance == 4)
for _, trait in ipairs({'size', 'speed', 'metabolism'}) do
	local rule = assert(cow_definition.genome[trait])
	assert(rule.minimum < 0 and rule.maximum > 0)
	assert(rule.founder_minimum >= rule.minimum and rule.founder_maximum <= rule.maximum)
	assert(rule.mutation_chance > 0 and rule.mutation_step_minimum > 0 and
		rule.mutation_step_minimum <= rule.mutation_step_maximum)
end

local natural_command=commands.mob_natural_spawning.func
local function natural_status(expected)
 local ok, message=natural_command('tester', 'status')
 assert(ok and message:find(expected, 1, true))
end
natural_status('enabled')
natural_setting=false; natural_status('disabled')
assert(natural_command('tester', 'enable')); natural_status('enabled')
assert(natural_command('tester', 'default')); natural_status('disabled')
natural_setting=true
assert(natural_command('tester', 'disable')); natural_status('disabled')
assert(natural_command('tester', 'default')); natural_status('enabled')
saved.natural_spawning='0'; natural_status('disabled') -- legacy world choice
assert(natural_command('tester', 'default')); natural_status('enabled')
local cave_rat=core.registered_native_mobs['freeminer:cave_rat']
assert(core.registered_native_mobs['freeminer:rat'].brain_mode=='rules' and cave_rat.brain_mode=='rules')
local cave_rule=core.registered_native_mob_spawns['freeminer:cave_rat']
local sheep_rule=core.registered_native_mob_spawns['freeminer:sheep']
assert(sheep_rule and sheep_rule.nodes[1]=='default:dirt_with_grass' and
 sheep_rule.max_population==64 and sheep_rule.max_per_block==3)
assert(core.registered_native_mobs['freeminer:cow'].drop_height==2)
assert(core.registered_native_mobs['freeminer:sheep'].drop_height==2)
assert(core.registered_native_mobs['freeminer:gull'].drop_height==-1)
assert(cave_rat and cave_rule and cave_rat ~= core.registered_native_mobs['freeminer:rat'])
assert(cave_rat.flee_all_native_mobs and #cave_rat.flee_lua_entities==2 and
	 cave_rat.flee_lua_entities[1]=='test:animal' and
	 cave_rat.flee_lua_entities[2]=='test:helper')
core.registered_entities['test:late_mob'] = {_cmi_is_mob=true, type='monster'}
mods_loaded()
assert(#cave_rat.flee_lua_entities==3 and
	 cave_rat.flee_lua_entities[1]=='test:animal' and
	 cave_rat.flee_lua_entities[2]=='test:helper' and
	 cave_rat.flee_lua_entities[3]=='test:late_mob')
local forced_spawn_storage
local function force_candidate_block(x,y,z)
	for index=1,debug.getinfo(tick,"u").nups do
		local name,value=debug.getupvalue(tick,index)
		if name=="deps" and type(value)=="table" then
			forced_spawn_storage = value.spawn_storage
			value.next_spawn_block=function(pos)
				if pos and math.abs(pos.x)>core.get_native_mob_position_limit() then
					return {x=math.floor(pos.x/16),y=math.floor(pos.y/16),z=math.floor(pos.z/16)}
				end
				return {x=x,y=y,z=z}
			end
			return
		end
		if name=="next_spawn_block" then
			debug.setupvalue(tick,index,function(pos)
				if pos and math.abs(pos.x)>core.get_native_mob_position_limit() then
					return {x=math.floor(pos.x/16),y=math.floor(pos.y/16),z=math.floor(pos.z/16)}
				end
				return {x=x,y=y,z=z}
			end)
			return
		end
	end
	error("spawn candidate block selector unavailable in test fixture")
end
force_candidate_block(-3,0,0)
local spawn_deps
for index=1,debug.getinfo(tick,"u").nups do
	local name,value=debug.getupvalue(tick,index)
	if name=="deps" and type(value)=="table" then spawn_deps=value; break end
end
assert(spawn_deps and type(spawn_deps.try_spawn_near)=="function")
local geometry_rule=core.registered_native_mob_spawns['freeminer:cow']
local previous_geometry_max_distance=geometry_rule.max_player_distance
geometry_rule.requires_adjacent_water=true
geometry_rule.max_player_distance=100
local geometry_columns={}
core.native_mob_spawn_geometry=function(pos)
	geometry_columns[pos.x]=true
	return {adjacent_water=false,natural_stone=true,chamber_clear=true}
end
local random_column=0
local original_random=math.random
math.random=function(a,b)
	if a==0 and b==15 then
		random_column=random_column+1
		local columns={0,0,12,0,4,0}
		return columns[random_column] or 0
	end
	return a or 0
end
local spawn_succeeded=spawn_deps.try_spawn_near(player:get_pos(),
	{player:get_pos()},'freeminer:cow',geometry_rule,{x=-3,y=0,z=0},
	{}, {used=0,limit=8})
math.random=original_random
core.native_mob_spawn_geometry=nil
geometry_rule.requires_adjacent_water=nil
geometry_rule.max_player_distance=previous_geometry_max_distance
local geometry_column_count=0
for _ in pairs(geometry_columns) do geometry_column_count=geometry_column_count+1 end
assert(not spawn_succeeded and geometry_column_count==3,
	'spawn geometry result was reused across candidate columns')
assert(cave_rat.initial_properties ~= core.registered_native_mobs['freeminer:rat'].initial_properties)
assert(cave_rule.depth_min==1 and cave_rule.depth_max==24 and cave_rule.surface_search==128 and
 cave_rule.roof_max_distance==16 and cave_rule.entrance_max_distance==24)
assert(cave_rule.biomes[1]=='grassland_under' and cave_rule.biomes[2]=='deciduous_forest_under')
local crawler = core.registered_native_mobs['freeminer:deep_crawler']
local crawler_rule = core.registered_native_mob_spawns['freeminer:deep_crawler']
assert(crawler and crawler.spawn_min_level == 3 and crawler.spawn_max_level == 5)
assert(crawler_rule and crawler_rule.depth_min == 96 and crawler_rule.depth_max == 255 and
		crawler_rule.surface_search == 256 and crawler_rule.max_per_block == 1 and
		crawler_rule.category == 'cave_hostile')
assert(not crawler.hunt_players)
local function contains(list, value)
 for _, entry in ipairs(list) do if entry == value then return true end end
 return false
end
for _, name in ipairs({'freeminer:cow','freeminer:sheep','freeminer:rabbit'}) do
 local def=core.registered_native_mobs[name]
 assert(contains(def.food_nodes, 'group:flower') and contains(def.food_items, 'group:flower'))
end
assert(contains(core.registered_native_mobs['freeminer:fish'].food_items, 'group:flower'))
local function cycle(value)
	humidity=value
	-- This fixture forces one block repeatedly to isolate habitat filters.
	-- Clear completed reservations that the real block selector would avoid.
	if forced_spawn_storage then
		local active = {}
		for key, marker in pairs(forced_spawn_storage.get_markers()) do
			if marker.state == 'active' then active[#active + 1] = key end
		end
		for _, key in ipairs(active) do forced_spawn_storage.remove_marker(key) end
	end
	for i=1,10 do game_time=game_time+1; tick(1) end
end
local cow_box=core.registered_native_mobs['freeminer:cow'].initial_properties.collisionbox
core.registered_native_mobs['freeminer:cow'].initial_properties.collisionbox={-.6,-.01,-.4,.6,1.2,.4}
core.registered_nodes.fire={walkable=false,damage_per_second=1}
local old_node_lookup=core.get_node_or_nil
core.get_node_or_nil=function(p)
 if p.x==-36 and p.y==1 then return {name='fire'} end
 return old_node_lookup(p)
end
cycle(20); assert(spawns==0)
local info_ok, info=commands.mob_info.func('tester')
assert(info_ok and info:find('No matching native mobs within 64 nodes',1,true) and
	info:find('rejects=',1,true) and info:find('spawn_ms=',1,true) and
	info:find('eval_ms=',1,true))
core.get_node_or_nil=function(p)
 if p.x==-36 and p.y==0 then return {name='air'} end
 return old_node_lookup(p)
end
cycle(20); assert(spawns==0)
core.get_node_or_nil=old_node_lookup
local old_boxes=core.get_node_boxes
core.get_node_boxes=function() return {{-.1,-.5,-.1,.1,.5,.1}} end
cycle(20); assert(spawns==0)
core.get_node_boxes=old_boxes
core.registered_native_mobs['freeminer:cow'].initial_properties.collisionbox=cow_box
protected_y=0; cycle(20); assert(spawns==0)
protected_y=2; cycle(20); assert(spawns==0)
protected_y=nil
core.registered_nodes.upper_slab={walkable=true}
core.registered_native_mobs['freeminer:cow'].initial_properties.collisionbox={-.2,0,-.2,.2,.1,.2}
core.get_node_or_nil=function(p) if p.y==1 then return {name='upper_slab'} end return old_node_lookup(p) end
core.get_node_boxes=function(_,_,node)
 if node.name=='upper_slab' then return {{-.5,0,-.5,.5,.5,.5}} end
 return {{-.5,-.5,-.5,.5,.5,.5}}
end
local support_calls, native_support_passes = 0, false
core.native_mob_spawn_support=function()
	 support_calls=support_calls+1
	 local points={}
	 for i=1,4 do
		 points[i]={position={x=0,y=1,z=0},loaded=true,walkable=true,
			 hazard=false,supported=native_support_passes}
	 end
	 return points
end
cycle(20); assert(spawns==0 and support_calls>0)
native_support_passes=true
cycle(20); assert(spawns==1)
core.native_mob_spawn_support=nil
spawns=0
core.get_node_or_nil,core.get_node_boxes=old_node_lookup,old_boxes
core.registered_native_mobs['freeminer:cow'].initial_properties.collisionbox=cow_box
core.registered_nodes.air.damage_per_second=1
cycle(20); assert(spawns==0)
core.registered_nodes.air.damage_per_second=0
core.registered_nodes.air.liquidtype="source"
cycle(20); assert(spawns==0)
core.registered_nodes.air.liquidtype="none"
cycle(10); assert(spawns==0)
cycle(nil); assert(spawns==0)
cycle(20); assert(spawns==1)
cycle(85); assert(spawns==2)
cycle(86); assert(spawns==2)
core.registered_native_mobs['freeminer:cow'].spawn_min_humidity=0
core.registered_native_mobs['freeminer:cow'].spawn_max_humidity=100
local previous=calls
cycle(nil); assert(spawns==3 and calls==previous)
local rule=core.registered_native_mob_spawns['freeminer:cow']
rule.biomes={'grassland'}
biome='forest'; cycle(nil); assert(spawns==3)
biome=nil; cycle(nil); assert(spawns==3)
rule.allow_missing_biome=true; cycle(nil); assert(spawns==4)
biome='forest'; cycle(nil); assert(spawns==4)
biome='grassland'; cycle(nil); assert(spawns==5)
player.get_pos=function() return {x=40000,y=1,z=0} end
local previous_lookups=lookups
local previous_probes=probes
rule.allow_missing_biome=false; cycle(nil); assert(spawns==5 and lookups==previous_lookups)
rule.allow_missing_biome=true; cycle(nil); assert(spawns==5 and lookups==previous_lookups and probes==previous_probes)
player.get_pos=function() return {x=0,y=1,z=0} end
rule.biomes=nil
rule.progression_min_radius=37
rule.progression_max_radius=nil
cycle(nil); assert(spawns==5)
rule.progression_min_radius=nil
rule.progression_max_radius=35
cycle(nil); assert(spawns==5)
rule.progression_min_radius=36
rule.progression_max_radius=36
cycle(nil); assert(spawns==6)
rule.region_min_band=4
cycle(nil); assert(spawns==6)
rule.region_min_band=0; rule.region_max_band=2
cycle(nil); assert(spawns==6)
rule.region_min_band=3; rule.region_max_band=3
cycle(nil); assert(spawns==7)
rule.progression_min_radius=37; rule.progression_max_radius=nil
cycle(nil); assert(spawns==7)
rule.progression_min_radius=nil; rule.progression_max_radius=nil
rule.region_min_band=nil; rule.region_max_band=nil
upper_terrain=true
rule.depth_min=1; rule.depth_max=5; rule.surface_search=8
cycle(nil); assert(spawns==8)
rule.depth_min=5; rule.depth_max=5
cycle(nil); assert(spawns==8)
-- Reload with changed settings: the stored center and band width remain fixed.
configured_x=1000; configured_width=1000
brain_settings.fm_mob_rat_brain_mode='shadow'
brain_settings.fm_mob_rat_brain_model='rat-model.bin'
brain_settings.fm_mob_cave_rat_brain_mode='active'
core.registered_native_mobs={}; core.registered_native_mob_spawns={}; core.native_mob_spawn_order={}
dofile('mods/freeminer/freeminer_mobs/fm_mobs.lua')
only_spawn_rule('freeminer:cow')
force_candidate_block(-3,0,0)
assert(core.registered_native_mobs['freeminer:rat'].brain_mode=='shadow' and
 core.registered_native_mobs['freeminer:rat'].brain_model=='rat-model.bin')
assert(core.registered_native_mobs['freeminer:cave_rat'].brain_mode=='rules')
brain_settings={}
rule=core.registered_native_mob_spawns['freeminer:cow']
core.registered_native_mobs['freeminer:cow'].spawn_min_humidity=0
core.registered_native_mobs['freeminer:cow'].spawn_max_humidity=100
rule.progression_min_radius=36; rule.progression_max_radius=36
rule.region_min_band=3; rule.region_max_band=3
cycle(nil); assert(spawns==9)
saved.progression_band_width_v1="corrupt"
core.registered_native_mobs={}; core.registered_native_mob_spawns={}; core.native_mob_spawn_order={}
dofile('mods/freeminer/freeminer_mobs/fm_mobs.lua')
only_spawn_rule('freeminer:cow')
force_candidate_block(-3,0,0)
rule=core.registered_native_mob_spawns['freeminer:cow']
core.registered_native_mobs['freeminer:cow'].spawn_min_humidity=0
core.registered_native_mobs['freeminer:cow'].spawn_max_humidity=100
rule.region_min_band=0
cycle(nil); assert(spawns==9)
rule.region_min_band=nil; rule.progression_min_radius=36; rule.progression_max_radius=36
cycle(nil); assert(spawns==10)
saved.progression_center_v1="corrupt"
core.registered_native_mobs={}; core.registered_native_mob_spawns={}; core.native_mob_spawn_order={}
dofile('mods/freeminer/freeminer_mobs/fm_mobs.lua')
only_spawn_rule('freeminer:cow')
force_candidate_block(-3,0,0)
rule=core.registered_native_mob_spawns['freeminer:cow']
core.registered_native_mobs['freeminer:cow'].spawn_min_humidity=0
core.registered_native_mobs['freeminer:cow'].spawn_max_humidity=100
rule.progression_min_radius=1
cycle(nil); assert(spawns==10)
rule.progression_min_radius=nil
cycle(nil); assert(spawns==11)
biome='grassland_under'; humidity=42; upper_surface_y=20
core.get_node_light=function() return 4 end
cycle(42); assert(spawns==11)
roof_at=true
cycle(42); assert(spawns==11)
path_available=true
only_spawn_rule('freeminer:cave_rat')
cycle(42); assert(spawns==12 and last_spawn=='freeminer:cave_rat')
upper_surface_y=4; roof_at=false
biome='grassland'; humidity=42
local ok, inspection=commands.mob_level.func('tester', 'cow')
assert(ok and inspection:find('biome=grassland', 1, true) and
 inspection:find('heat=25.0', 1, true) and inspection:find('humidity=42.0', 1, true) and
 inspection:find('depth=4', 1, true) and
 inspection:find('band=unavailable', 1, true))
player.get_pos=function() return {x=40000,y=1,z=0} end
humidity=nil; previous_lookups=lookups
ok, inspection=commands.mob_level.func('tester', 'cow')
assert(ok and inspection:find('biome=unavailable', 1, true) and
 inspection:find('humidity=unavailable', 1, true) and
 inspection:find('depth=unavailable', 1, true) and lookups==previous_lookups)
player.get_look_dir=function() return {x=1,y=0,z=0} end
local previous_probes=probes
ok, inspection=commands.mob_spawn.func('tester','cow')
assert(not ok and inspection:find('position range',1,true) and probes==previous_probes)
player.get_pos=function() return {x=0,y=1,z=0} end
local previous_spawns=spawns
core.registered_nodes.air.damage_per_second=1
ok=commands.mob_spawn.func('tester','cow')
assert(not ok and spawns==previous_spawns)
core.registered_nodes.air.damage_per_second=0
ok=commands.mob_spawn.func('tester','cow')
assert(ok and spawns==previous_spawns+1)
local original_node=core.get_node_or_nil
local original_boxes=core.get_node_boxes
local original_box=core.registered_native_mobs['freeminer:cow'].initial_properties.collisionbox
core.registered_native_mobs['freeminer:cow'].initial_properties.collisionbox={-.2,0,-.2,.2,.1,.2}
core.registered_nodes.upper_slab={walkable=true}
core.get_node_or_nil=function(p) if p.y==1 then return {name='upper_slab'} end return original_node(p) end
core.get_node_boxes=function(_,_,node)
 if node.name=='upper_slab' then return {{-.5,0,-.5,.5,.5,.5}} end
 return {{-.5,-.5,-.5,.5,.5,.5}}
end
ok=commands.mob_spawn.func('tester','cow')
assert(ok and spawns==previous_spawns+2)
core.get_node_or_nil,core.get_node_boxes=original_node,original_boxes
core.registered_native_mobs['freeminer:cow'].initial_properties.collisionbox=original_box
core.get_node_light=function() return 12 end
math.random=function(a,b) if a then return a==0 and 0 or a end return 0.95 end
local before_sheep=spawns
only_spawn_rule('freeminer:sheep')
cycle(20)
assert(spawns==before_sheep+1 and last_spawn=='freeminer:sheep')
local unavailable_player={get_pos=function() return nil end}
core.get_connected_players=function() return {player,unavailable_player} end
cycle(20)
cycle(20)
core.get_connected_players=function() return {unavailable_player} end
cycle(20)
local status, diagnostics=commands.mob_info.func('tester')
assert(status and diagnostics:find('player_unavailable=',1,true))
core.get_objects_inside_radius=function() return {{get_guid=function() return 'test-guid' end}} end
core.get_native_mob_info=function() return {name='freeminer:rat',wild=false,hp=4,hp_max=4,
	 hunger=50,water_need=0,level=1,growth_scale=1,growth_age=0,growth_duration=0,
	 adult=true,distance_tier=0,goal='idle',target='',last_failure='',
	 gestation_remaining=0,breed_cooldown=0,walk_speed=1,run_speed=1,
	 birth_identity='1234567890123456789',birth_count=2,parent_guids={'parent-a','parent-b'},
	 heat=20,brain_mode='rules',brain_model_id=0,brain_inherited=false,
	 home={x=0,y=0,z=0},home_is_den=false,thermal_exposure=0,
	 node_contact_exposure=0,lava_contact_elapsed=0,breath_remaining=0,
	 seeking_air=false,water_immersion_available=true,water_immersion=0,
	 seeking_water=false,
	 scores={flee=0,food=0,return_home=0,wander=0}} end
status, diagnostics=commands.mob_info.func('tester')
assert(status and diagnostics:find('guid=test-guid',1,true) and
	diagnostics:find('birth=1234567890123456789 parents=parent-a,parent-b',1,true) and
	diagnostics:find('births=2',1,true))
local exported_logs = {}
local trace = dofile('mods/freeminer/freeminer_mobs/fm_spawn_trace.lua')({
	settings={get=function() return 'trace' end},
	native_mob_trace_enabled=function(species, position, family)
		assert(position.x == 12 and position.y == 1 and position.z == 16)
		assert(family == 'spawn')
		return species == 'freeminer:cow'
	end,
	log=function(level, message)
		assert(level == 'trace')
		exported_logs[#exported_logs + 1] = message
	end,
})
assert(trace.enabled())
assert(trace.emit({species='freeminer:cow', reason='light', gate='candidate_probe',
	position={x=12,y=1,z=16}, ground='default:stone', light=4, heat=25, humidity=55}))
assert(#exported_logs == 1)
assert(exported_logs[1]:find('event=spawn_rejected reason=light', 1, true))
assert(exported_logs[1]:find('species=freeminer:cow', 1, true))
assert(exported_logs[1]:find('pos_nodes=12.000,1.000,16.000', 1, true))
assert(exported_logs[1]:find('gate=candidate_probe', 1, true))
assert(not trace.emit({species='freeminer:rat', reason='light',
	position={x=12,y=1,z=16}}))
assert(#exported_logs == 1)
assert(trace.emit({species='freeminer:cow', reason='unsafe\n=light',
	position={x=12,y=1,z=16}}))
assert(exported_logs[2]:find('reason=unsafe__light', 1, true))
assert(not trace.emit({species='freeminer:cow', reason='light',
	position={x=math.huge,y=1,z=16}}))
assert(#exported_logs == 2)

allow_spawn_trace = true
trace_messages = {}
core.get_connected_players = function() return {player} end
core.get_objects_inside_radius = function() return {} end
assert(natural_command('tester', 'enable'))
only_spawn_rule('freeminer:cow')
local native_volume_calls=0
core.native_mob_spawn_volume=function()
	native_volume_calls=native_volume_calls+1
	return nil
end
cycle(20)
assert(native_volume_calls>0, 'natural spawning did not call native volume validation')
assert(#trace_messages > 0, 'ticking spawn path did not emit an opted-in rejection')
core.native_mob_spawn_volume=nil
local selected_trace = table.concat(trace_messages, '\n')
assert(selected_trace:find('event=spawn_rejected', 1, true))
assert(selected_trace:find('species=freeminer:cow', 1, true))
assert(selected_trace:find('pos_nodes=', 1, true))
print('spawn trace selection and candidate rejection diagnostics passed')
print('humidity, biome, terrain depth and progression spawn filters passed')

local spawn_filters = dofile('mods/freeminer/freeminer_mobs/fm_mob_spawn_filters.lua')(
	core, 30000, {})
local saved_node_query = core.get_node_or_nil
local saved_item_group = core.get_item_group
local saved_batch_path = core.native_mob_has_ground_paths
local saved_single_path = core.native_mob_has_ground_path
core.get_node_or_nil = function(p)
	if p.x == 0 and p.y == 0 and p.z == 0 then return {name = 'test:lava'} end
	if p.y == 0 then return {name = 'default:dirt_with_grass'} end
	return {name = 'air'}
end
core.get_item_group = function(name, group)
	if name == 'test:lava' and group == 'lava' then return 1 end
	return saved_item_group(name, group)
end
local batch_calls, single_calls = 0, 0
core.native_mob_has_ground_paths = function(origin, targets, jump, drop, stop_after_first)
	batch_calls = batch_calls + 1
	assert(origin.x == 0 and #targets == 4 and jump == 1 and drop == 1 and
		stop_after_first == true)
	assert(targets[1].x == -1 and targets[2].x == 1 and
		targets[3].z == -1 and targets[4].z == 1)
	return {false, true}
end
core.native_mob_has_ground_path = function()
	single_calls = single_calls + 1
	return false
end
assert(spawn_filters.matches_lava_edge({x = 0, y = 0, z = 0},
	{lava_edge_radius = 1}))
assert(batch_calls == 1 and single_calls == 0,
	'lava-edge reachability should use one ordered path batch')

core.native_mob_has_ground_paths = function()
	batch_calls = batch_calls + 1
	return {false}
end
core.native_mob_has_ground_path = function(_, target)
	single_calls = single_calls + 1
	return target.x == 1
end
assert(spawn_filters.matches_lava_edge({x = 0, y = 0, z = 0},
	{lava_edge_radius = 1}))
assert(batch_calls == 2 and single_calls == 2,
	'malformed partial batch should fall back in candidate order')

core.native_mob_has_ground_paths = function()
	batch_calls = batch_calls + 1
	return {false, false, false, false}
end
core.native_mob_has_ground_path = function()
	error('complete all-false batch should not repeat individual paths')
end
assert(not spawn_filters.matches_lava_edge({x = 0, y = 0, z = 0},
	{lava_edge_radius = 1}))
assert(batch_calls == 3 and single_calls == 2,
	'complete all-false batch should confirm the miss without fallback')

core.native_mob_has_ground_paths = nil
core.native_mob_has_ground_path = function(_, target)
	single_calls = single_calls + 1
	return target.x == 1
end
assert(spawn_filters.matches_lava_edge({x = 0, y = 0, z = 0},
	{lava_edge_radius = 1}))
assert(single_calls == 4, 'missing batch API should retain ordered single-route fallback')

core.get_node_or_nil = saved_node_query
core.get_item_group = saved_item_group
core.native_mob_has_ground_paths = saved_batch_path
core.native_mob_has_ground_path = saved_single_path
print('lava-edge route batching and ordered fallback passed')
