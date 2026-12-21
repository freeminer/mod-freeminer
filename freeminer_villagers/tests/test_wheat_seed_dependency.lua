-- Run from the repository root with lua.
core = {
	get_modpath=function() return "mods/freeminer/freeminer_villagers" end,
	register_chatcommand=function() end,
}
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, item in pairs(value) do result[key] = copy(item) end
	return result
end

local village = {next_job=1,jobs={},stockpile={x=10,y=1,z=0},
	residents={farmer={role="farmer",carried=""}}}
local handlers = {}
local function append_job(record, job)
	if #record.jobs >= 512 then return nil, "job limit reached" end
	job.id=record.next_job
	record.next_job=record.next_job+1
	record.jobs[#record.jobs+1]=job
	return job.id
end
local api = {
	_copy=copy,
	_load=function() return village end,
	_save=function() return true end,
	_position=function(pos) return type(pos)=="table" and copy(pos) or nil end,
	valid_id=function(value) return type(value)=="string" end,
	find_standing=function(pos) return copy(pos) end,
	find_stockpile_standing=function(pos) return copy(pos) end,
	register_job_handler=function(kind, handler) handlers[kind]=handler end,
	append_job=append_job,
	append_job_saved=function(record, job)
		local id, err=append_job(record,job)
		if not id then return nil,err end
		return id
	end,
	inspect_default_wheat_plant_site=function()
		return {actor="village",soil_param2=3}
	end,
}
freeminer_villagers = api
local pos=function(value) return copy(value) end
local same_pos=function(a,b)
	return a.x==b.x and a.y==b.y and a.z==b.z
end

dofile("mods/freeminer/freeminer_villagers/fm_resident_transfers.lua")({
	api=api,copy=copy,expire=function() return {} end,
	load=api._load,save=api._save,position=pos,same_position=same_pos,MAX_JOBS=512,
})
dofile("mods/freeminer/freeminer_villagers/fm_wheat_planting.lua")(api,{
	load=api._load,save=api._save,copy=copy,expire=function() return {} end,
	position=pos,same_position=same_pos,MAX_JOBS=512,
})
dofile("mods/freeminer/freeminer_villagers/fm_job_dependencies.lua")

local plant_id=assert(api.queue_wheat_plant("village","field",
	{x=0,y=0,z=0},{x=1,y=1,z=0},true,"farmer"))
local fetch_id=assert(api.queue_wheat_seed_pickup("village","farmer",
	"village",plant_id))
local plant, fetch=village.jobs[1],village.jobs[2]
assert(plant.id==plant_id and plant.kind=="plant_wheat" and
	plant.resident=="farmer" and plant.depends_on[1]==fetch_id)
assert(fetch.id==fetch_id and fetch.kind=="fetch_wheat_seed" and
	fetch.resident=="farmer")
assert(not api.job_dependencies_satisfied(plant),
	"planting must wait for the linked seed pickup")

api.resolve_completed_prerequisite(village,fetch_id)
assert(api.job_dependencies_satisfied(plant),
	"verified seed pickup should make its planting continuation ready")
assert(api.queue_wheat_seed_pickup("village","farmer","village",plant_id)==nil,
	"a resident must not receive duplicate seed-fetch work")

print("wheat planting seed dependency checks passed")
