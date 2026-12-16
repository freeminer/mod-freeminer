-- Run from the repository root with lua.
local village = {id="v",stockpile_start=true,setup_actor="village",resource_areas={},jobs={},projects={},residents={}}
local origin = {x=10,y=1,z=10}
local bounds = {min_x=0,max_x=1,min_y=0,max_y=1,min_z=0,max_z=1}
local changed, protected, created, now = {}, false, 0, 100
local function key(p) return p.x..":"..p.y..":"..p.z end
local function copy(t)
	if type(t)~="table" then return t end
	local out={} for k,v in pairs(t) do out[k]=copy(v) end return out
end
core = {
	registered_nodes={air={walkable=false}, dirt={walkable=true},
		["default:grass_1"]={buildable_to=true,groups={flora=1}},
		["default:jungletree"]={walkable=true,groups={tree=1}},
		["default:jungleleaves"]={walkable=true,groups={leaves=1}},
		["default:stone"]={walkable=true,groups={cracky=1}},
		["default:water_flowing"]={walkable=false,liquidtype="flowing"},
		["test:chest"]={walkable=true}},
	get_node_or_nil=function(p) return changed[key(p)] or {name=p.y==0 and "dirt" or "air"} end,
	get_node_drops=function(name)
		return name == "default:stone" and {"default:cobble"} or {name}
	end,
	serialize=function() return "{}" end,
	get_us_time=function() return now*1000000 end,
	is_protected=function() return protected end,
}
freeminer_villagers = {
	_copy=copy, _load=function() return village end, _save=function() return true end,
	is_safe_node_position=function() return true end, inside_village=function() return true end,
	is_stable_build_support=function(node) return node.name=="dirt" end,
	set_resource_areas=function(_, areas) village.resource_areas=areas; return true end,
	area_for=function(_, id) for _,area in ipairs(village.resource_areas) do if area.id==id then return area end end end,
	find_standing=function(p) return {x=p.x+1,y=p.y,z=p.z} end,
	near=function(a,b) return a.x==b.x and a.y==b.y and a.z==b.z end,
	inspect_resource_site=function(_, _, work) return {name=core.get_node_or_nil(work).name,
		param2=0,actor="village"} end,
	append_job=function(record, job) job.id=1; record.jobs[#record.jobs+1]=job; return 1 end,
	append_job_saved=function(record, job) job.id=1; record.jobs[#record.jobs+1]=job; return true end,
	add_build_project=function(_, template, p, actor)
		assert(template=="house" and p.x==10)
		created=created+1
		local project={id="project_"..created,template=template,actor=actor,origin=copy(p)}
		village.projects[#village.projects+1]=project
		return project
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_bootstrap_clear.lua")
local api = freeminer_villagers
local flora = {x=10,y=1,z=10}
changed[key(flora)] = {name="default:grass_1"}
protected = true
assert(not api.start_bootstrap_clearance("v", origin, "house", bounds))
protected = false
changed[key(flora)] = {name="default:water_flowing"}
assert(api.start_bootstrap_clearance("v", origin, "house", bounds))
assert(village.bootstrap_clearance and #village.resource_areas==1)
village.resource_areas={}; village.bootstrap_clearance=nil
changed[key(flora)] = {name="default:grass_1"}
changed[key({x=11,y=1,z=11})] = {name="test:chest"}
assert(not api.start_bootstrap_clearance("v", origin, "house", bounds))
changed[key({x=11,y=1,z=11})] = nil
assert(api.start_bootstrap_clearance("v", origin, "house", bounds))
changed[key(flora)] = {name="default:stone"}
assert(api.advance_bootstrap_clearance("v"))
assert(village.jobs[1].drop_name=="default:cobble",
	"stone clearance jobs must expect the normal stone-to-cobble drop")
village.jobs[1].drop_name="default:stone"
assert(api.advance_bootstrap_clearance("v") and
	village.jobs[1].drop_name=="default:cobble",
	"saved legacy stone clearance jobs must be repaired in place")
village.jobs={}
changed[key(flora)] = {name="default:grass_1"}
assert(api.advance_bootstrap_clearance("v"))
assert(village.jobs[1].managed_adapter=="bootstrap_flora" and village.jobs[1].role=="builder")
local old_target=copy(village.jobs[1].target)
core.native_mob_has_ground_path=function() return true end
api.has_job_lease=function() return true end
api.line_to_node_clear=function() return true end
api.retarget_work=function() return true end
local old_find=api.find_reachable_standing
api.find_reachable_standing=function(origin,p,_,_,accept_feet,accept_candidate,jump,drop)
	assert(origin.x==old_target.x and jump==1 and drop==1)
	local alternative={x=p.x-1,y=p.y,z=p.z}
	assert(accept_feet(alternative,{name="air"}) and accept_candidate(alternative))
	assert(core.native_mob_has_ground_path(origin,alternative,jump,drop))
	return alternative
end
assert(api.refresh_bootstrap_standing({job=village.jobs[1],village="v",resident="a",token=1},
	{get_pos=function() return old_target end}))
assert(village.jobs[1].target.x==flora.x-1)
api.find_reachable_standing=old_find
assert(api.advance_bootstrap_clearance("v") and #village.resource_areas==1)
changed[key(flora)] = {name="air"}
village.jobs = {}
assert(api.advance_bootstrap_clearance("v"))
assert(not village.bootstrap_clearance and #village.resource_areas==0 and
	village.pending_house_plot and created==0,
	"cleared plot should persist a handoff for the normal house planner")
changed[key(flora)] = {name="default:jungletree"}
changed[key({x=11,y=2,z=11})] = {name="default:jungleleaves"}
village.pending_house_plot=nil
assert(api.start_bootstrap_clearance("v", origin, "house", bounds))
assert(api.advance_bootstrap_clearance("v") and village.jobs[1].expected.name=="default:jungletree")
village.jobs={}; village.resource_areas={}; village.bootstrap_clearance=nil
changed[key({x=11,y=2,z=11})]=nil
-- Recover both sides of an interrupted area/plan write without discarding jobs.
changed[key(flora)] = {name="default:grass_1"}
village.resource_areas={{id="bootstrap_clearance",kind="bootstrap_clearance",actor="village"}}
village.jobs={{id=2,area_id="bootstrap_clearance"}}
assert(not api.start_bootstrap_clearance("v", origin, "house", bounds))
village.jobs={}
assert(api.start_bootstrap_clearance("v", origin, "house", bounds))
village.resource_areas={}
assert(api.advance_bootstrap_clearance("v") and not village.bootstrap_clearance)
village.pending_house_plot=nil
changed[key(flora)] = {name="default:grass_1"}
assert(api.start_bootstrap_clearance("v", origin, "bootstrap_cistern", bounds))
assert(api.advance_bootstrap_clearance("v") and #village.jobs==1)
changed[key(flora)] = {name="air"}
village.jobs={}
assert(api.advance_bootstrap_clearance("v"))
assert(not village.bootstrap_clearance and not village.pending_house_plot and
	#village.resource_areas==0, "cistern clearance must not reserve a house plot")
changed[key(flora)] = {name="default:grass_1"}
assert(api.start_bootstrap_clearance("v", origin, "house", bounds))
changed[key(flora)] = {name="default:water_flowing"}
assert(api.advance_bootstrap_clearance("v") and village.bootstrap_clearance.water_blocked_since==100)
now=161
village.jobs={{id=3,kind="clear_water"}}
assert(api.advance_bootstrap_clearance("v") and village.bootstrap_clearance)
village.jobs={}
ItemStack=function(name) return {get_name=function() return name end} end
village.residents.a={carried="freeminer_villagers:absorbent_pad"}
assert(api.advance_bootstrap_clearance("v") and village.bootstrap_clearance)
village.residents.a=nil
assert(api.advance_bootstrap_clearance("v") and not village.bootstrap_clearance and
	#village.resource_areas==0 and village.initial_house_cursor==2)
changed[key(flora)] = {name="default:grass_1"}
assert(not api.start_bootstrap_clearance("v", origin, "house", bounds))
print("bootstrap flora clearance checks passed")
