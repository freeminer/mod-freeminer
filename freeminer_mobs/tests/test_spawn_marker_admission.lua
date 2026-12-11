local tick
local removed = 0
local storage = {
 valid_gametime=function() return true end,
 ensure_cooldowns_loaded=function() return true end,
 ensure_markers_loaded=function() return true end,
 markers_loaded=function() return true end,
 prune_markers=function() end, prune_cooldowns=function() end,
 begin_marker=function() return false end,
 cooldown_key=function() return 'existing' end,
 remove_marker=function() removed=removed+1 end,
}
local core = {
 register_globalstep=function(f) tick=f end,
 get_gametime=function() return 1 end,
 get_connected_players=function() return {{get_pos=function() return {x=0,y=0,z=0} end}} end,
 settings={get=function() return '1' end},
}
local state={elapsed=9,cycle=0,cursor=0,attempts=0,successes=0,mob_count=0,
	cycle_time_max_ms=0,evaluation_time_max_ms=0,probe_budget_exhaustions=0,
	block_budget_exhaustions=0,rejections={},recent_rejections={}}
local deps={state=state,recent_state={blocks={},count=0},spawn_rules={1},
 natural_spawning_enabled=function() return true end,spawn_storage=storage,
 choose_rule=function() return 'test:mob', {} end,
 failure_holdoff_cycles=3,success_holdoff_cycles=1,
 remember_recent_spawn_block=function() end,
 next_spawn_block=function() return {x=0,y=0,z=0} end,
 spawn_rejection_trace={enabled=function() return false end}}
dofile('mods/freeminer/freeminer_mobs/fm_mob_spawn_scheduler.lua')(core,deps)
tick(1)
assert(removed==0, 'failed marker admission removed an existing marker')
assert(state.rejections.spawn_marker_storage==1)

local checks, selections = 0, 0
local marker_loaded = true
storage.markers_loaded = function() return marker_loaded end
storage.prune_markers = function() marker_loaded = false end
core.settings.get = function() return '3' end
deps.choose_rule = function() selections = selections + 1; return 'test:mob', {} end
state.elapsed = 9
tick(1)
assert(selections == 0, 'a failed marker cleanup must stop the current spawn cycle')

marker_loaded = true
storage.prune_markers = function() end
deps.next_spawn_block = function()
 checks = checks + 1
 marker_loaded = false
 return nil
end
state.elapsed = 9
tick(1)
assert(checks == 1 and selections == 1,
 'an uncertain marker during selection must stop further attempts')

-- A world-wide population cap and exhausted shared probe budget end the cycle,
-- while a species-specific cap must still allow another species to be chosen.
marker_loaded = true
checks, selections = 0, 0
storage.begin_marker = function() return true end
storage.remove_marker = function() end
deps.next_spawn_block = function()
 checks = checks + 1
 return {x=checks,y=0,z=0}
end
local failure, detail = 'population_limit', 'world_active=10/10'
deps.try_spawn_near = function() return false, failure, detail end
state.elapsed = 9
tick(1)
assert(checks == 1 and selections == 1, 'world population cap must stop the cycle')
assert(state.recent_rejections[#state.recent_rejections]:find('world_active=10/10', 1, true))

checks, selections = 0, 0
failure, detail = 'cycle_probe_budget', nil
state.elapsed = 9
tick(1)
assert(checks == 1 and selections == 1, 'exhausted probe budget must stop the cycle')

checks, selections = 0, 0
failure, detail = 'population_limit', 'species=10/10'
state.elapsed = 9
tick(1)
assert(checks == 3 and selections == 3, 'a species cap must not block other species')

local identity_calls, full_info_calls, saved_guid = 0, 0, nil
core.get_native_mob_identity = function()
	identity_calls = identity_calls + 1
	return {guid='spawned-guid'}
end
core.get_native_mob_info = function()
	full_info_calls = full_info_calls + 1
	error('spawn marker persistence should use the narrow identity API')
end
storage.record_marker_position = function() return true end
storage.record_marker_guid = function(_, _, _, guid)
	saved_guid = guid
	return true
end
storage.store_cooldown = function() end
storage.finish_marker = function() return true end
storage.cooldown_key = function() return 'spawned' end
deps.try_spawn_near = function(_, _, _, _, _, _, _, record_position, on_spawn)
	local position = {x=1,y=2,z=3}
	assert(record_position(position))
	on_spawn(position, true, {})
	return true
end
core.settings.get = function() return '1' end
state.elapsed = 9
tick(1)
assert(identity_calls == 1 and full_info_calls == 0 and saved_guid == 'spawned-guid',
	'successful spawn marker identity mismatch: narrow=' .. identity_calls ..
	', full=' .. full_info_calls .. ', guid=' .. tostring(saved_guid))
