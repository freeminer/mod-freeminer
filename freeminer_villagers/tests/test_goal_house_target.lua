-- Sector tagging is committed atomically with project creation, not queued work.
local saved = true
local function copy(value)
	if type(value)~="table" then return value end
	local result={} for k,v in pairs(value) do result[k]=copy(v) end return result
end
local origin={x=20,y=10,z=20}
local village={id="v",goal_house_target={sector_id="east",slot=2,origin=origin,template="goal_house"},
	next_project=1,projects={},jobs={}}
core = {
	registered_items={["default:wood"]={type="node"}},
	registered_nodes={["default:wood"]={walkable=true}},
	get_item_group=function() return 0 end,
	get_modpath=function(mod) assert(mod=="freeminer_villagers"); return "mods/freeminer/freeminer_villagers" end,
}
freeminer_villagers = {
	_copy=copy,
	_valid_id=function(id) return type(id)=="string" and id:match("^[%w_]+$")~=nil end,
	_position=function(pos)
		return type(pos)=="table" and type(pos.x)=="number" and type(pos.y)=="number" and
			type(pos.z)=="number" and copy(pos) or nil
	end,
	_load=function(id) assert(id=="v"); return village end,
	_save=function(current) assert(current==village); return saved end,
	register_job_handler=function() end,
}
dofile("mods/freeminer/freeminer_villagers/fm_build.lua")
local api=freeminer_villagers
assert(api.register_build_template("goal_house",{version=1,steps={
	{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:wood",node={name="default:wood"}},
}}))
api.check_build_site=function() return true end
api.queue_build=function(id) return 17 end
local initial=copy(village.goal_house_target)
local job,err=api.add_build_project("v","goal_house",origin,"alice",0,
	function() return false end)
assert(not job and not village.projects[1])
assert(village.goal_house_target.sector_id==initial.sector_id and
	village.goal_house_target.slot==initial.slot)
assert(village.next_project==1)
saved=false
job,err=api.add_build_project("v","goal_house",origin,"alice",0)
assert(not job and not village.projects[1] and village.next_project==1)
assert(village.goal_house_target.sector_id=="east")
saved=true
job=assert(api.add_build_project("v","goal_house",origin,"alice",0))
assert(job==17)
assert(village.goal_house_target==nil)
assert(village.projects["1"].sector_id=="east" and village.projects["1"].sector_slot==2)
assert(village.projects["1"].base_template=="goal_house")
village.goal_house_target={sector_id="east",slot=2,origin={x=20,y=7,z=20},template="goal_house",
	sector_grade_retry=true}
job=assert(api.add_build_project("v","goal_house",{x=20,y=7,z=20},"alice",0))
assert(village.projects["2"].sector_id=="east" and village.projects["2"].sector_slot==2)
assert(village.projects["2"].sector_grade_retry==true)
print("sector goal target commit and rollback passed")
