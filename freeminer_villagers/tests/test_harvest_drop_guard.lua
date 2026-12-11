-- Run from the repository root with lua.
local village = {jobs={{id=1,kind="gather",harvest_phase="harvested",source_guid="saved"}}}
local merges = 0
local item = {try_merge_with=function() merges=merges+1; return true end}
core = {
	get_mod_storage=function() return {to_table=function() return {fields={["village:v"]="record"}} end} end,
	registered_entities={["__builtin:item"]=item},
	register_on_mods_loaded=function(fn) fn() end,
}
freeminer_villagers = {_load=function(id) return id=="v" and village end}
dofile("mods/freeminer/freeminer_villagers/fm_harvest_drop_guard.lua")
local api = freeminer_villagers
local function object(guid) return {get_guid=function() return guid end} end
local function merge(a,b) return item.try_merge_with({object=object(a)}, {}, object(b), {}) end
assert(not merge("saved","ordinary") and not merge("ordinary","saved") and merges==0)
assert(merge("ordinary","another") and merges==1)
village.jobs[2]={id=2,kind="gather",harvest_phase="harvested",source_guid="new"}
api._track_harvest_drop("v",2,"new")
assert(not merge("new","ordinary"))
table.remove(village.jobs,2)
assert(merge("new","ordinary") and merges==2)
api._untrack_harvest_drop("saved")
assert(merge("saved","ordinary") and merges==3)
print("harvest drop merge guard checks passed")
