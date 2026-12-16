-- A committed planting is already reconciled; repeated claims must not
-- rewrite/log the same planted intent on every worker pass.
local saved = 0
core = {
	get_node_or_nil = function() return {name="farming:seed_wheat",param2=0} end,
	is_protected = function() return false end,
}
freeminer_villagers = {
	_copy = function(value)
		if type(value) ~= "table" then return value end
		local result = {}
		for key, child in pairs(value) do result[key] = freeminer_villagers._copy(child) end
		return result
	end,
	_position = function(value) return value end,
	_save = function() saved = saved + 1; return true end,
	is_safe_node_position = function() return true end,
}
dofile("mods/freeminer/freeminer_villagers/fm_job_recovery.lua")
local job = {id=1,kind="plant_wheat",resident="farmer",
	plant_phase="committed",seed_before="farming:seed_wheat",
	work_pos={x=0,y=0,z=0}}
local village = {id="v",jobs={job},residents={farmer={carried=""}}}
local ok, changed = freeminer_villagers.recover_unleased_job_assignments(village,{})
assert(ok and changed == false and saved == 0,
	"a committed planting must not be re-recovered or rewritten")
print("committed planting recovery checks passed")
