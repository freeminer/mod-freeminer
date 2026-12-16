freeminer_villagers = freeminer_villagers or {}
core = core or {}
core.is_protected = function() return false end
core.register_node = function() end
local api = freeminer_villagers
local stockpile = {x=0,y=10,z=0}
local village = {stockpile=stockpile,jobs={},residents={worker={carried=""}}}
local old = {x=1,y=10,z=0}
local too_far = {x=4,y=10,z=0}
local alternative = {x=1,y=10,z=1}
local job = {id=1,kind="deliver",target=old,actor="worker"}
village.jobs[1] = job

local radius, retargeted
api._load = function() return village end
api.has_job_lease = function() return true end
api._copy = function(pos) return {x=pos.x,y=pos.y,z=pos.z} end
api._save = function() return true end
api.near = function(a,b,epsilon)
	return math.abs(a.x-b.x)<=epsilon and math.abs(a.y-b.y)<=epsilon and
		math.abs(a.z-b.z)<=epsilon
end
api.find_reachable_standing = function(_, work, _, _, _, accept, _, _, search_radius)
	assert(work == stockpile)
	radius = search_radius
	assert(not accept(too_far), "stockpile recovery accepted an out-of-reach stance")
	assert(accept(alternative))
	return alternative
end
api.line_to_node_clear = function() return true end
api.retarget_work = function(_, target)
	retargeted = target
	return true
end

dofile("mods/freeminer/freeminer_villagers/fm_stockpile.lua")
assert(api.stockpile_target_in_range(stockpile, {x=-1,y=10,z=2}),
	"the existing diagonal stockpile stance must stay within player-like interaction reach")
assert(not api.stockpile_target_in_range(stockpile, too_far))
local travel = {job=job,village="probe",resident="worker",token="lease",
	stockpile_close_approach=true}
assert(api.refresh_stock_standing(travel,{get_pos=function() return {x=2,y=10,z=0} end}))
assert(not travel.stockpile_close_approach, "a new stance should permit a close approach")
assert(radius == 8, "stockpile recovery should search beyond adjacent cells")
assert(retargeted == alternative)
assert(job.target.x == alternative.x)
job.kind, job.target = "build", old
village.residents.worker.carried = ""
assert(api.refresh_stock_standing(travel,{get_pos=function() return {x=2,y=10,z=0} end}),
	"empty handed builder should retarget its stockpile pickup trip")
assert(job.target.x == alternative.x)
village.residents.worker.carried = "default:stone"
local before_build = retargeted
assert(not api.refresh_stock_standing(travel,{get_pos=function() return {x=2,y=10,z=0} end}),
	"builder carrying material must keep its target at the construction site")
assert(retargeted == before_build)
village.residents.worker.carried = ""
job.kind, job.target = "path_repair_fill", old
assert(api.refresh_stock_standing(travel,{get_pos=function() return {x=2,y=10,z=0} end}),
	"empty handed path repair worker should retarget its stockpile trip")
village.residents.worker.carried = "default:dirt"
local before = retargeted
assert(not api.refresh_stock_standing(travel,{get_pos=function() return {x=2,y=10,z=0} end}),
	"loaded path repair worker must keep its target at the hole")
assert(retargeted == before)
return true
