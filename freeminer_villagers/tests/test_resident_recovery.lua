local pos={x=0,y=0,z=0}
local moved, blocked, floor_y, now, raised, task_status = nil, false, -2, 0, false, "moving"
local pit_sides = 0
local two_high_trap = false
local broad_floor = false
local wall_height = 2
local object = {
	get_pos=function() return pos end,
	get_properties=function() return {collisionbox={-0.3,-0.9,-0.3,0.3,0.9,0.3}} end,
	set_pos=function(_, target) moved=target end,
}
local solid={walkable=true,liquidtype="none"}
local air={walkable=false,liquidtype="none"}
core = {
	registered_nodes={stone=solid,air=air},
	get_node_or_nil=function(p)
		if two_high_trap then
			if p.y==-1 and math.abs(p.x)<=1 and math.abs(p.z)<=1 then
				return {name="stone"}
			end
			if p.y>=0 and p.y<wall_height and
					math.abs(p.x)<=1 and math.abs(p.z)<=1 then
				return {name="stone"}
			end
			return {name="air"}
		end
		if pit_sides > 0 then
			if broad_floor and p.y==-1 then return {name="stone"} end
			if p.x==0 and p.y==-1 and p.z==0 then return {name="stone"} end
			local index = p.x==1 and p.y==0 and p.z==0 and 1 or
				p.x==-1 and p.y==0 and p.z==0 and 2 or
				p.x==0 and p.y==0 and p.z==1 and 3 or
				p.x==0 and p.y==0 and p.z==-1 and 4 or nil
			if index and index<=pit_sides then return {name="stone"} end
			return {name="air"}
		end
		if pos.x==0 and pos.y==0 and p.x==0 and p.y==0 and p.z==0 then return {name="stone"} end
		if raised then return {name=p.y==-1 and "stone" or "air"} end
		if p.y==floor_y then return {name="stone"} end
		return {name="air"}
	end,
	get_node_boxes=function(_, _, node)
		if node.name=="stone" then return {{-0.5,-0.5,-0.5,0.5,0.5,0.5}} end
		return {}
	end,
	is_protected=function() return blocked end,
	get_item_group=function() return 0 end,
	get_native_mob_info=function() return {last_failure="unsafe_ground"} end,
	get_native_mob_task_status=function() return task_status end,
	get_us_time=function() return now*1000000 end,
	pos_to_string=function(p) return tostring(p.x) .. "," .. tostring(p.y) .. "," .. tostring(p.z) end,
	log=function() end,
}
freeminer_villagers = {
	is_safe_node_position=function() return true end,
	get=function() return {setup_actor="v",stockpile={x=0,y=0,z=0},
		meeting={x=2,y=0,z=0}} end,
	inside_village=function() return true end,
	is_stable_build_support=function(node) return node and node.name=="stone" end,
	object_intersects_box=function() return false end,
}
dofile("mods/freeminer/freeminer_villagers/fm_resident_recovery.lua")
local worker={object=object,village="v",resident="a"}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and moved.y==-0.6)
moved=nil; blocked=true
assert(not freeminer_villagers.recover_embedded_resident(worker) and not moved)
blocked=false; moved=nil; raised=true; now=40
pos={x=0,y=1.4,z=0}; floor_y=0
-- A mined drop with no reachable pickup approach can strand a worker at an
-- arrived task inside a narrow stair trench. Rescue that worker and hand the
-- trench to path repair instead of waiting forever for movement evidence.
task_status="arrived"
worker={object=object,village="v",resident="a",travel={job={id=5}},
		unreachable_drop_job=5,unreachable_drop_since=20,
		stranded_since=20,stranded_pos={x=0,y=1.4,z=0},recovery_targets={}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
		worker.last_recovery_reason=="one_node_hole" and worker.last_recovery_hole)

-- Digging can leave a three-sided pit that does not satisfy the fully enclosed
-- test. A resident that remains in a movement task there still needs recovery
-- and a queued fill job so other residents do not fall into the same trap.
moved=nil; raised=false; pit_sides=3; now=80; pos={x=0,y=0.4,z=0}
floor_y=-1; task_status="moving"
worker={object=object,village="v",resident="a",travel={job={id=8}},
	stranded_since=60,stranded_pos={x=0,y=0.4,z=0},recovery_targets={}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
		worker.last_recovery_reason=="one_node_hole" and
		worker.last_recovery_hole.x==0 and worker.last_recovery_hole.y==0)

-- A miner can be left idle in a shallow cut after its saved stair route is
-- replaced. Repeated route failures are enough to rescue it even without an
-- active native movement task.
moved=nil; pit_sides=4; now=120; pos={x=0,y=0.4,z=0}; task_status="arrived"
worker={object=object,village="v",resident="a",quarry_route_blocked_at=90,
	quarry_route_blocked_pos={x=0,y=0.4,z=0},recovery_targets={}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
		worker.last_recovery_reason=="one_node_hole" and
		worker.last_recovery_hole.x==0 and worker.last_recovery_hole.y==0,
	"idle miner was left in a pit after its quarry route repeatedly failed")

-- A route can also be lost when a replanned shaft leaves a resident on safe
-- ground outside the new stair footprint. Release that resident without
-- treating ordinary ground as a hole that needs filling.
moved=nil; raised=true; pit_sides=0; now=160; pos={x=0,y=1.4,z=0}
worker={object=object,village="v",resident="a",quarry_route_blocked_at=130,
	quarry_route_blocked_pos={x=0,y=1.4,z=0},recovery_targets={}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
		worker.last_recovery_reason=="quarry_route_stalled" and
		not worker.last_recovery_hole,
	"resident on safe ground was not rescued from a stale quarry route")

-- Unsafe footing can make the first adjacent cut attempt impossible. Once
-- recovery places the worker on safe ground, retry clearance there and release
-- its blocked job so it can start the newly queued cut.
moved=nil; raised=false; pit_sides=4; now=200; pos={x=0,y=0.4,z=0}; floor_y=-1; task_status="moving"
local cut_attempts=0
clear_link_parent, clear_link_child = nil, nil
freeminer_villagers.link_stuck_path_clearance=function(current,child)
	clear_link_parent,clear_link_child=current.travel.job.id,child
	return true
end
freeminer_villagers.plan_stuck_path_cut=function(_,feet)
	cut_attempts=cut_attempts+1
	if cut_attempts==2 then
		assert(feet.y==1,"clearance retry must use the recovered standing node")
		return 77
	end
end
freeminer_villagers.end_travel=function() return true end
worker={object=object,village="v",resident="a",travel={job={id=11,
	target={x=4,y=0,z=0}}},stranded_since=180,
	stranded_pos={x=0,y=0.4,z=0},recovery_targets={}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
		cut_attempts==2 and worker.travel==nil and
		clear_link_parent==11 and clear_link_child==77,
	"recovered resident did not queue a cut from its safe landing: moved=" ..
		tostring(moved) .. " attempts=" .. tostring(cut_attempts) ..
		" travel=" .. tostring(worker.travel) .. " linked=" ..
		tostring(clear_link_parent) .. "->" .. tostring(clear_link_child))

-- A geometrically safe landing can still be isolated by a flooded quarry cut.
-- Prefer a bounded set of route-checked landings over repeatedly rescuing the
-- worker onto the nearest disconnected cell.
moved=nil; pit_sides=4; broad_floor=true; now=260; pos={x=0,y=0.4,z=0}; task_status="moving"
local route_checks=0
core.native_mob_has_ground_path=function(from, destination)
	assert(destination and (destination.x==4 or destination.x==0))
	if destination.x==4 then
		route_checks=route_checks+1
		return route_checks>=5
	end
	return false
end
worker={object=object,village="v",resident="a",travel={job={id=12,
	target={x=4,y=0,z=0}}},stranded_since=240,
	stranded_pos={x=0,y=0.4,z=0},recovery_targets={}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
	route_checks>=5, "recovery gave up before probing a reachable landing beyond the first four checks=" ..
		tostring(route_checks) .. " moved=" .. tostring(moved and moved.x))
broad_floor=false

-- The meeting point is an additional safe destination when both the job and
-- stockpile are cut off from the worker's local terrain.
moved=nil; pit_sides=4; broad_floor=true; now=300; pos={x=0,y=0.4,z=0}
local meeting_checks=0
core.native_mob_has_ground_path=function(_, destination)
	if destination.x==2 then
		meeting_checks=meeting_checks+1
		return true
	end
	return false
end
worker={object=object,village="v",resident="a",travel={job={id=14,
	target={x=4,y=0,z=0}}},stranded_since=280,
	stranded_pos={x=0,y=0.4,z=0},recovery_targets={}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
	meeting_checks>0, "recovery did not try the village meeting point after job and stockpile routes failed")
broad_floor=false

-- A villager's body can overlap both levels of a two-node wall. Its rescue
-- search must be able to stand on top of that wall instead of only scanning up
-- one node and declaring no safe landing.
two_high_trap=true; pit_sides=0; moved=nil; now=340; pos={x=0,y=0.4,z=0}
core.native_mob_has_ground_path=function() return true end
core.log=function(level,message) print(level,message) end
worker={object=object,village="v",resident="a",travel={job={id=13,
	target={x=4,y=0,z=0}}},stranded_since=320,
	stranded_pos={x=0,y=0.4,z=0},recovery_targets={}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
	moved.y>1, "recovery skipped a safe ledge above a two-node wall")
core.log=function() end

-- A solid cap above a three-node body trap requires a same-column +3 landing.
-- This is the live burial shape that was omitted from every older scan.
wall_height=3
floor_y=-math.huge -- Outside the solid cap there is no usable floor at all.
moved=nil
pos={x=0,y=0.4,z=0}
worker={object=object,village="v",resident="a",travel={job={id=21,
	target={x=4,y=0,z=0}}},stranded_since=360,stranded_pos={x=0,y=0.4,z=0}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and moved.y>2,
	"recovery must test a fully supported landing directly above the burial")

-- If that own-column landing was recently rejected, use a neighbor's +4 cap,
-- still with the same floor, body-clearance and connectivity checks.
wall_height=4
core.log=function(level,message) print(level,message) end
moved=nil
worker={object=object,village="v",resident="a",travel={job={id=22,
	target={x=4,y=0,z=0}}},stranded_since=390,stranded_pos={x=0,y=0.4,z=0},
	recovery_targets={{x=0,y=4.4,z=0,at=390}}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
	(moved.x~=0 or moved.z~=0) and moved.y>3,
	"neighbor's elevated landing must be tried after a recent own-column target")

print("embedded resident recovery checks passed")
