-- A journaled pickup refers to one exact builtin item entity. Prevent that
-- entity from merging away before its worker can collect it.
local api = freeminer_villagers
local tracked = {}
local storage = core.get_mod_storage()

function api._track_harvest_drop(village_id, job_id, guid)
	if type(guid)=="string" and guid~="" then tracked[guid]={village=village_id,job=job_id} end
end

function api._untrack_harvest_drop(guid)
	if type(guid)=="string" then tracked[guid]=nil end
end

local function owned(guid)
	local entry = guid and tracked[guid]
	if not entry then return false end
	local village = api._load(entry.village)
	local jobs = village and village.jobs or {}
	assert(type(core.native_village_harvest_drop_owned) == "function",
		"native harvest-drop ownership API is unavailable")
	if core.native_village_harvest_drop_owned(jobs, guid, entry.job) then
		return true
	end
	tracked[guid]=nil
	return false
end

if storage.to_table then
	local data = storage:to_table()
	assert(type(core.native_village_collect_harvest_drops) == "function",
		"native harvest-drop scan API is unavailable")
	for _, entry in ipairs(core.native_village_collect_harvest_drops(
			data and data.fields or {}, api._load) or {}) do
		api._track_harvest_drop(entry.village, entry.job, entry.guid)
	end
end

if core.register_on_mods_loaded then core.register_on_mods_loaded(function()
	local item = core.registered_entities and core.registered_entities["__builtin:item"]
	local merge = item and item.try_merge_with
	if type(merge)~="function" then return end
	item.try_merge_with = function(self, stack, object, entity)
		local own_guid = self.object and self.object.get_guid and self.object:get_guid()
		local other_guid = object and object.get_guid and object:get_guid()
		if owned(own_guid) or owned(other_guid) then return false end
		return merge(self, stack, object, entity)
	end
end) end
