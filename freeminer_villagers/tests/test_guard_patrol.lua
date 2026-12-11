-- Run from the repository root with lua.
local clock = 0
local assignments = {}
local blocked = {}
local path_batches, single_path_calls = {}, 0
local village
local object

local function pos(value)
	return {x=value.x,y=value.y,z=value.z}
end
local function key(value) return value.x..":"..value.y..":"..value.z end
local function near(a,b,radius)
	local dx,dy,dz=a.x-b.x,a.y-b.y,a.z-b.z
	return dx*dx+dy*dy+dz*dz <= radius*radius
end

core = {
	get_us_time=function() return clock*1000000 end,
	native_mob_has_ground_path=function(_, target)
		single_path_calls=single_path_calls+1
		return not blocked[key(target)]
	end,
	native_mob_has_ground_paths=function(_, targets, max_jump, max_drop)
		assert(max_jump==1 and max_drop==2)
		local copy_targets, routes={},{}
		for i,target in ipairs(targets) do
			copy_targets[i]=pos(target)
			routes[i]=not blocked[key(target)]
		end
		path_batches[#path_batches+1]=copy_targets
		return routes
	end,
	set_native_mob_task_target=function(_, target)
		assignments[#assignments+1]=target and pos(target) or nil
		if target then object.goal=pos(target);object.status="moving"
		else object.goal=nil;object.status="idle" end
		return true
	end,
	get_native_mob_task_status=function() return object.status end,
}

freeminer_villagers = {
	_load=function() return village end,
	_position=function(p) return p and pos(p) or nil end,
	near=near,
	inside_village=function() return true end,
	find_standing=function(p)
		return {x=p.x+1,y=p.y,z=p.z}
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_guard_patrol.lua")
local patrol=freeminer_villagers.step_guard_patrol

local function reset()
	village={meeting={x=0,y=1,z=0},entrance={x=4,y=1,z=0},setup_actor="village",
		residents={guard={role="guard"}},jobs={},resource_areas={{id="wheat",kind="field",
			actor="village",min={x=5,y=1,z=-1},max={x=6,y=1,z=1}}}}
	object={pos={x=0,y=1,z=0},status="idle"}
	function object:get_pos() return pos(self.pos) end
	assignments={}
	blocked={}
	path_batches={}
	single_path_calls=0
end
local worker
local function arrive()
	object.pos=pos(object.goal)
	object.status="arrived"
	assert(patrol(worker)==false)
	assert(object.status=="idle")
	assert(patrol(worker)==false,"patrol pause should precede a new route")
	clock=clock+12
end

reset()
worker={village="v",resident="guard",object=object}
assert(patrol(worker))
assert(object.goal and object.goal.x==5 and object.goal.y==1,"guard should patrol the entrance")
assert(#path_batches==1 and #path_batches[1]>=1 and single_path_calls==0,
	"guard patrol should batch route candidates from the current origin")
local count=#assignments
assert(patrol(worker))
assert(#assignments==count,"active route must retain native task ownership")
arrive()
assert(patrol(worker))
assert(object.goal and object.goal.x==1 and object.goal.y==1,"second patrol should approach the meeting point")
arrive()
assert(patrol(worker))
assert(object.goal and object.goal.y==2,"rotation should include a field-side standing point")
arrive()

-- A queued village job gets task ownership immediately, cancelling a patrol.
assert(patrol(worker))
assert(object.status=="moving" and object.goal)
village.jobs={{id=1,kind="build",role="builder"}}
assert(patrol(worker)==false and object.status=="idle")

clock=clock+13
object.pos={x=0,y=1,z=0}
village.jobs={}
blocked[key({x=5,y=1,z=0})]=true
assert(patrol(worker))
assert(object.goal and not blocked[key(object.goal)],
	"an unreachable entrance must not prevent a safer route")
clock=clock+91
assert(patrol(worker)==false and object.status=="idle","a timed-out patrol must release its target")

village.meeting={x=0,y=1,z=0}
village.entrance={x=0,y=1,z=0}
village.resource_areas={}
object.pos={x=1,y=1,z=0}
object.status="idle"
worker.pause_until=clock+100
assert(patrol(worker)==false and object.status=="idle","conversation pause takes precedence")
worker.pause_until=nil
assert(patrol(worker)==false,"nearby duplicate/non-field points must not produce busy patrol loops")
village.alarm={last_seen=clock}
assert(patrol(worker)==false and object.status=="idle")
print("guard patrol routing, rotation, pause and interruption checks passed")
