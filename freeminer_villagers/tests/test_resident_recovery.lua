local pos={x=0,y=0,z=0}
local moved, blocked, floor_y, now, raised, task_status = nil, false, -2, 0, false, "moving"
local pit_sides = 0
local two_high_trap = false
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
			if p.y==-1 then return {name="stone"} end
			if (p.y==0 or p.y==1) and
					math.abs(p.x)<=1 and math.abs(p.z)<=1 then
				return {name="stone"}
			end
			return {name="air"}
		end
		if pit_sides > 0 then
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
	get=function() return {setup_actor="v",stockpile={x=0,y=0,z=0}} end,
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
		cut_attempts==2 and worker.travel==nil,
	"recovered resident did not queue a cut from its safe landing: moved=" ..
		tostring(moved) .. " attempts=" .. tostring(cut_attempts) ..
		" travel=" .. tostring(worker.travel))

-- A geometrically safe landing can still be isolated by a flooded quarry cut.
-- Prefer a bounded set of route-checked landings over repeatedly rescuing the
-- worker onto the nearest disconnected cell.
moved=nil; pit_sides=4; now=260; pos={x=0,y=0.4,z=0}; task_status="moving"
core.native_mob_has_ground_path=function(from, destination)
	assert(destination and destination.x==4)
	return from.x > 0
end
worker={object=object,village="v",resident="a",travel={job={id=12,
	target={x=4,y=0,z=0}}},stranded_since=240,
	stranded_pos={x=0,y=0.4,z=0},recovery_targets={}}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and
	moved.x>0, "recovery selected a disconnected safe landing instead of a reachable one")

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

print("embedded resident recovery checks passed")
