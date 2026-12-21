local path = "mods/freeminer/freeminer_villagers/"
local village = {stockpile_start=false, setup_actor="v", meeting={x=0,y=0,z=0},
	resource_areas={{id="quarry",kind="stone"}}, residents={a={}}, jobs={}}
local stock, stock_locks, equipped, busy, result, processed = {}, {}, false, false, nil, nil
local live_position, capture_queue_job
local dig_choice = {available=false}
ItemStack = function(value)
	local name, count = value:match("^(%S+)%s*(%d*)")
	return {get_name=function() return name or "" end,
		get_count=function() return tonumber(count) or (name and 1 or 0) end,
		is_empty=function() return not name end,
		get_wear=function() return 0 end,
		get_tool_capabilities=function()
			return {speed=name == "default:pick_wood" and 1 or 10}
		end}
end
local object = {get_pos=function() return live_position end,get_wielded_item=function()
	return {is_empty=function() return not equipped end,to_string=function()
		return equipped and "default:pick_wood" or ""
	end}
end}
core = {get_us_time=function() return 100000000 end,
	log=function() end,
	registered_items={ ["default:pick_wood"]={type="tool"} },
	registered_nodes={ ["default:stone"]={groups={stone=1}} },
	get_item_group=function(name, group)
		return name == "default:pick_wood" and group == "pickaxe" and 1 or 0
	end,
	get_dig_params=function(_, capabilities)
		return {diggable=true,time=capabilities.speed}
	end}
freeminer_villagers = {
	get=function() return village end,
	link_existing_job_prerequisite=function(_, parent_id, child_id)
		for _, job in ipairs(village.jobs) do
			if job.id == parent_id then
				job.depends_on = job.depends_on or {}
				for _, existing in ipairs(job.depends_on) do
					if existing == child_id then return true end
				end
				job.depends_on[#job.depends_on+1] = child_id
				return true
			end
		end
		return false
	end,
	unlink_existing_job_prerequisite=function(_, parent_id, child_id)
		for _, job in ipairs(village.jobs) do
			if job.id == parent_id then
				for index = #(job.depends_on or {}), 1, -1 do
					if job.depends_on[index] == child_id then
						table.remove(job.depends_on, index)
					end
				end
				return true
			end
		end
		return false
	end,
	_copy=function(value) return value end,
	find_unreserved_stockpile_slot=function() return nil end,
	set_stock_targets=function(_, targets) village.stock_targets=targets; return true end,
	get_stock_shortages=function() return {{name="default:cobble",unmet=5}} end,
	unmet_stock_count=function(s) return s.unmet end,
	get_active_resident=function() return object end,
	_load=function() return village end,
	_save=function() return true end,
	worker_dig_tool=function() return dig_choice end,
	can_worker_gather=function() return equipped end,
	is_resident_busy=function() return busy end,
	get_stockpile=function() return stock end,
	get_stockpile_slot_locks=function() return stock_locks end,
	queue_tool_pickup=function(_, resident, _, name) result={resident,name}; return 1 end,
	find_processing_recipe=function(inputs, output, count)
		return {inputs=inputs,output=output,count=count}
	end,
	queue_processing=function(_, _, recipe) processed=recipe; return 2 end,
}
dofile(path .. "fm_miner.lua")
local plan = freeminer_villagers.plan_mining_supplies
stock={"default:pick_wood"}
assert(plan("v") == 1 and result[1] == "a" and result[2] == "default:pick_wood")
assert(freeminer_villagers.has_usable_pickaxe("v"))
stock_locks={[1]=true}
assert(not freeminer_villagers.has_usable_pickaxe("v"))
village.residents.a.inventory={"default:pick_wood"}
assert(freeminer_villagers.has_usable_pickaxe("v"))
village.residents.a.inventory={}
stock_locks={}
equipped=true; assert(plan("v") == nil); equipped=false
village.jobs={{id=1,kind="fetch_tool",tool="default:pick_wood"}}
assert(plan("v") == 1); village.jobs={}
stock={"default:wood 4", "default:stick 2"}
assert(plan("v") == 2 and result[2] == "default:pick_wood" and
	processed.output == "default:pick_wood" and
	processed.inputs["default:wood"] == 3 and processed.inputs["default:stick"] == 2)
stock={"default:junglewood 4"}
assert(plan("v") == 2 and processed.output == "default:stick")
busy=true; assert(plan("v") == nil)
-- An owned pickaxe makes a queued replacement pick unnecessary. Remove that
-- stale dependency so stone gathering can use the tool already in inventory.
busy=false
village.jobs={
	{id=80,kind="gather",area_id="quarry",expected={name="default:stone"},
		drop_name="default:cobble",depends_on={81}},
	{id=81,kind="fetch_tool",tool="default:pick_wood"},
}
village.residents.a.inventory={"default:pick_wood"}
dig_choice={available=true,time=1,source="inventory",index=1,item="default:pick_wood"}
assert(plan("v") == nil)
assert(#village.jobs[1].depends_on == 0)
dig_choice={available=false}
village.residents.a.inventory={}
-- A queued descent must not hide the soil-stripping job that exposes its
-- stone target. Otherwise the planner repeatedly reports enclosed stone.
village.resource_areas[1].min={x=0,y=0,z=0}
village.resource_areas[1].max={x=0,y=2,z=0}
village.resource_areas[1].actor="v"
village.meeting={x=0,y=1,z=0}
core.get_node_or_nil=function(pos)
	if pos.y==0 then return {name="default:stone"} end
	if pos.y==1 then return {name="default:dirt"} end
	return {name="air"}
end
core.is_protected=function() return false end
core.pos_to_string=function(pos) return (pos.x..","..pos.y..","..pos.z) end
freeminer_villagers.plan_quarry_descent=function() return "descent-job" end
freeminer_villagers.find_standing=function(pos)
	if pos==village.meeting then return {x=1,y=2,z=0} end
	return {x=pos.x+1,y=pos.y+1,z=pos.z}
end
freeminer_villagers.find_reachable_standing=function(_,work,actor,down,feet,accept)
	local candidate=freeminer_villagers.find_standing(work,actor)
	return candidate and (not accept or accept(candidate)) and candidate or nil
end
local overburden_calls=0
freeminer_villagers.queue_gather=function(_,_,work,_,node,_,_,managed)
	overburden_calls=overburden_calls+1
	assert(node=="default:dirt" and (work.y==1 or work.y==2))
	if capture_queue_job then
		village.jobs={{id=77,kind="gather",managed_adapter=managed.adapter}}
	end
	return 77
end
assert(plan("v")==77)
freeminer_villagers.is_gather_site_avoided=function(_, work) return work.y==1 end
overburden_calls=0
assert(plan("v")~=77 and overburden_calls==0,
	"a failed overburden site must not be immediately queued again")
freeminer_villagers.is_gather_site_avoided=nil
-- An exposed cap outside the meeting's reachable surface must not be dug
-- into an isolated pit when there is no checked staircase to it.
freeminer_villagers.find_standing=function(pos)
	if pos==village.meeting then return {x=1,y=2,z=0} end
	return {x=pos.x+3,y=pos.y+1,z=pos.z}
end
freeminer_villagers.find_reachable_standing=function() return nil end
overburden_calls=0
assert(plan("v")~=(77) and overburden_calls==0)
-- A meeting position can reach a cap while the live resident cannot. Do not
-- queue that false-positive route from the unrelated village origin.
live_position={x=0,y=5,z=0}
freeminer_villagers.find_reachable_standing=function(start,work,actor,down,feet,accept)
	if start.y==5 then return nil end
	local candidate=freeminer_villagers.find_standing(work,actor)
	return candidate and (not accept or accept(candidate)) and candidate or nil
end
overburden_calls=0
assert(plan("v")~=(77) and overburden_calls==0,
	"an active resident's blocked route must reject a cap reachable only from the meeting point")
-- Bind an admitted cap to the resident whose current position passed the route
-- query, so another resident cannot inherit an unverified approach.
live_position={x=0,y=1,z=0}
freeminer_villagers.find_reachable_standing=function(start,work,actor,down,feet,accept)
	if start.y~=1 then return nil end
	local candidate=freeminer_villagers.find_standing(work,actor)
	return candidate and (not accept or accept(candidate)) and candidate or nil
end
capture_queue_job=true
village.jobs={}
overburden_calls=0
assert(plan("v")==77 and village.jobs[1].resident=="a",
	"a quarry cap should be assigned to the active resident whose route was verified")
capture_queue_job=nil
village.jobs={}
live_position=nil
freeminer_villagers.find_standing=function(pos)
	if pos==village.meeting then return {x=1,y=2,z=0} end
	return {x=pos.x+1,y=pos.y+1,z=pos.z}
end
freeminer_villagers.find_reachable_standing=function(_,work,actor,down,feet,accept)
	local candidate=freeminer_villagers.find_standing(work,actor)
	return candidate and (not accept or accept(candidate)) and candidate or nil
end
-- Strip a deeper dirt cap one layer at a time; each queued cut still has to
-- have a reachable standing cell and opens the next layer without a shaft.
freeminer_villagers.plan_quarry_descent=function() return nil end
freeminer_villagers.get=function() return village end
core.get_node_or_nil=function(pos)
	if pos.y==0 then return {name="default:stone"} end
	if pos.y==1 or pos.y==2 then return {name="default:dirt"} end
	return {name="air"}
end
overburden_calls=0
assert(plan("v")==77 and overburden_calls==1)
print("mining supply planning checks passed")
