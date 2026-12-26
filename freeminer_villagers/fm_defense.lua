-- Bounded village defense using ordinary object callbacks and native movement.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local sighted, attacks = {}, setmetatable({}, {__mode="k"})
local alarm_save_warnings = {}
local MAX_DEFENSE_CANDIDATES = 64
local MAX_GUARD_TARGET_CANDIDATES = 8
local GUARD_PURSUIT_CACHE_TIME = 0.75
local function now() return core.get_us_time()/1000000 end

local function reachable(from, target)
	return type(core.native_mob_has_ground_path) == "function" and
		core.native_mob_has_ground_path(from, target, 1, 2)
end

local function first_reachable(from, targets)
	local first_pending = 1
	if type(core.native_mob_has_ground_paths) == "function" then
		while first_pending <= #targets do
			local last = math.min(#targets, first_pending + 15)
			local batch = {}
			for index = first_pending, last do
				batch[#batch + 1] = targets[index]
			end
			local ok, routes = pcall(core.native_mob_has_ground_paths,
				from, batch, 1, 2, true)
			local valid = ok and type(routes) == "table" and #routes > 0 and
				#routes <= #batch
			if valid then
				for index, route in ipairs(routes) do
					if type(route) ~= "boolean" or (route and index ~= #routes) then
						valid = false
						break
					end
				end
				if #routes < #batch and routes[#routes] ~= true then
					valid = false
				end
			end
			if not valid then break end
			if routes[#routes] then return first_pending + #routes - 1 end
			first_pending = last + 1
		end
	end
	for index = first_pending, #targets do
		if reachable(from, targets[index]) then return index end
	end
end

local function guard_weapon(worker,resident)
	local wielded=worker.object:get_wielded_item()
	local best,best_damage,best_interval
	if api.sword_rank then
		best_damage,best_interval=api.sword_rank(wielded)
		if best_damage then best=wielded end
	end
	for _,value in ipairs(resident.inventory or {}) do
		local stack=ItemStack(value)
		local damage,interval
		if api.sword_rank then damage,interval=api.sword_rank(stack) end
		if damage and (not best_damage or damage>best_damage or
				(damage==best_damage and interval<best_interval)) then
			best,best_damage,best_interval=stack,damage,interval
		end
	end
	return best,best and best:get_name()==wielded:get_name()
end

local function nearest_shelter(village, worker, resident, stand_filter)
	local from = worker.object:get_pos()
	if not from then return nil end
	local actor = village.setup_actor or ""
	local beds = {}
	for _, bed in pairs(village.beds or {}) do
		if type(bed) == "table" and bed.usable == true and type(bed.pos) == "table" and
				api.is_safe_node_position(bed.pos) then
			local stand = api.get_bed_standing(bed.pos, actor, village)
			if stand and (not stand_filter or stand_filter(stand)) then
				local dx, dy, dz = stand.x-from.x, stand.y-from.y, stand.z-from.z
				beds[#beds+1] = {pos=api._copy(bed.pos), stand=stand,
					distance=dx*dx+dy*dy+dz*dz}
			end
		end
	end
	table.sort(beds, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		if a.pos.x ~= b.pos.x then return a.pos.x < b.pos.x end
		if a.pos.y ~= b.pos.y then return a.pos.y < b.pos.y end
		return a.pos.z < b.pos.z
	end)
	local bed_targets = {}
	for _, bed in ipairs(beds) do
		bed_targets[#bed_targets + 1] = bed.stand
	end
	local reachable_bed = first_reachable(from, bed_targets)
	if reachable_bed then
		local bed = beds[reachable_bed]
		return {bed=bed.pos, stand=bed.stand}
	end
	local home = api.inspect_bed(village, resident, actor)
	local home_pos = resident.bed or resident.pos
	local fallback_targets, fallback_kinds = {}, {}
	if home and (not stand_filter or stand_filter(home)) then
		fallback_targets[#fallback_targets + 1] = home
		fallback_kinds[#fallback_kinds + 1] = "home"
	end
	local meeting = api._copy(village.meeting)
	if meeting and (not stand_filter or stand_filter(meeting)) then
		fallback_targets[#fallback_targets + 1] = meeting
		fallback_kinds[#fallback_kinds + 1] = "meeting"
	end
	local fallback_index = first_reachable(from, fallback_targets)
	if fallback_index and fallback_kinds[fallback_index] == "home" then
		return {bed=home_pos and api._copy(home_pos), stand=home}
	end
	if fallback_index and fallback_kinds[fallback_index] == "meeting" then
		return {stand=meeting}
	end
	if stand_filter then return nil end
	return home and {stand=home} or (meeting and {stand=meeting})
end

api.find_village_shelter = nearest_shelter

local function active_shelter(worker, village, resident)
	local shelter=worker.defense_shelter
	local changed=false
	if shelter and shelter.bed then
		local stand=api.get_bed_standing(shelter.bed,
			village.setup_actor or "",village)
		if not stand then
			shelter=nil
			changed=true
		elseif not api.near(stand,shelter.stand,0.01) then
			shelter.stand=stand
			changed=true
		end
	end
	if shelter and (shelter.checked_at or 0)<=now() then
		local current_pos=worker.object:get_pos()
		if not current_pos or not reachable(current_pos,shelter.stand) then
			shelter=nil
			changed=true
		end
	end
	if not shelter then shelter=nearest_shelter(village,worker,resident) end
	if changed then core.set_native_mob_task_target(worker.object,nil) end
	if shelter then shelter.checked_at=now()+1 end
	worker.defense_shelter=shelter
	return shelter
end

local function guard_intercept_target(village, guard_pos, threat_pos)
	if type(api.find_standing_candidates) ~= "function" or
			type(api.find_reachable_candidate) ~= "function" then return nil end
	local work = {x=math.floor(threat_pos.x+0.5),
		y=math.floor(threat_pos.y+0.5),z=math.floor(threat_pos.z+0.5)}
	local candidates = api.find_standing_candidates(work,
		village.setup_actor or "", 2, nil, 2)
	if type(candidates) ~= "table" then return nil end
	local meeting = village.meeting
	local safe = {}
	for _, candidate in ipairs(candidates) do
		if api.near(candidate, threat_pos, 3) and
				api.near(candidate, meeting, 24) and
				api.inside_village(village, candidate) and
				not core.is_protected(candidate, village.setup_actor or "") and
				not core.is_protected(candidate, "") then
			safe[#safe+1] = candidate
		end
	end
	return api.find_reachable_candidate(guard_pos, safe, 1, 2)
end

function api.configure_defense(id, species, lua_groups)
	if not core.native_village_store_field(id, "id") or
			type(species)~="table" or type(lua_groups)~="table" then return false end
	local accepted={species={},lua_groups={}}
	for kind,table_ in pairs({species=species,lua_groups=lua_groups}) do
		local count=0
		for name,enabled in pairs(table_) do
			count=count+1
			if count>16 or type(name)~="string" or #name==0 or #name>128 or
					name:find("[%c%s]") or type(enabled)~="boolean" then return false end
			if enabled then accepted[kind][name]=true end
		end
	end
	village.defense=accepted
	if not api._save(village) then return false end
	return true
end

function api.is_defense_threat(village,object)
	if object==nil or type(object.is_player)~="function" or
			type(object.get_guid)~="function" or type(object.get_pos)~="function" or
			object:is_player() then return false end
	local guid=object:get_guid()
	if type(guid)~="string" or guid=="" then return false end
	local info=(core.get_native_mob_identity or core.get_native_mob_info)(object)
	if info and info.name=="freeminer_villagers:villager" then return false end
	local entity=object:get_luaentity()
	if entity then
		local groups=type(entity.groups)=="table" and entity.groups or {}
		if (entity.owner~=nil and entity.owner~="") or entity.tamed or groups.tamed==true or
				groups.friendly==true or (type(groups.tamed)=="number" and groups.tamed>0) or
				(type(groups.friendly)=="number" and groups.friendly>0) then return false end
	end
	local policy=village.defense or {species={
		["freeminer:wolf"]=true,
		["freeminer:snow_wolf"]=true,
	},lua_groups={monster=true,hostile=true}}
	if info and policy.species and policy.species[info.name] then return true end
	if entity and policy.lua_groups then
		local groups=type(entity.groups)=="table" and entity.groups or {}
		for name,enabled in pairs(policy.lua_groups) do
			local value=groups[name]
			if enabled and (value==true or (type(value)=="number" and value>0) or entity[name]) then return true end
		end
	end
	return false
end

function api.raise_village_alarm(id,object,position)
	local village=village_view(id, {"alarm", "defense", "meeting"})
	if not village or not api.is_defense_threat(village,object) then return false end
	local guid=object:get_guid()
	local current_pos=object:get_pos()
	local p=position or current_pos
	if not current_pos or not api.near(current_pos,village.meeting,64) then return false end
	if not p or not api.near(p,village.meeting,64) then return false end
	local entries=sighted[id] or {};sighted[id]=entries
	entries[guid or "report"]={object=object,last_seen=now(),last_pos=api._copy(p)}
	village.alarm=village.alarm or {since=now(),reports=0}
	village.alarm.last_seen=now();village.alarm.last_pos=api._copy(p)
	village.alarm.reports=(village.alarm.reports or 0)+1
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(id,
				{alarm=village.alarm}) then
		if not alarm_save_warnings[id] then
			core.log("error","[freeminer_villagers] could not persist village alarm for " .. id)
			alarm_save_warnings[id]=true
		end
		return false
	end
	alarm_save_warnings[id]=nil
	return true
end

local function scan(worker)
	local village=village_view(worker.village, {"alarm", "defense", "meeting"})
	if not village then return end
	local p=worker.object:get_pos()
	if not p then return end
	local entries=sighted[worker.village] or {};sighted[worker.village]=entries
	for guid,entry in pairs(entries) do
		if guid~="scan_at" then
			local object=entry.object
			local object_pos=object and type(object.get_pos)=="function" and object:get_pos()
			if not object or type(object.get_guid)~="function" or object:get_guid()~=guid or
					now()-entry.last_seen>10 or
					not api.is_defense_threat(village,object) or
					not api.near(object_pos,village.meeting,28) then
				entries[guid]=nil
			end
		end
	end
	if (entries.scan_at or 0)<now() then
		entries.scan_at=now()+1
		local nearby=core.get_objects_inside_radius(p,24)
		local candidates={}
		for _,object in ipairs(nearby) do
			local object_pos=object:get_pos()
			local guid=object:get_guid()
			if object_pos and type(guid)=="string" and guid~="" and
					api.is_defense_threat(village,object) then
				local dx,dy,dz=object_pos.x-p.x,object_pos.y-p.y,object_pos.z-p.z
				local candidate={object=object,pos=object_pos,guid=guid,
					distance=dx*dx+dy*dy+dz*dz}
				local insert_at=#candidates+1
				for i,other in ipairs(candidates) do
					if candidate.distance<other.distance or
							(candidate.distance==other.distance and candidate.guid<other.guid) then
						insert_at=i
						break
					end
				end
				table.insert(candidates,insert_at,candidate)
				if #candidates>MAX_DEFENSE_CANDIDATES then
					table.remove(candidates)
				end
			end
		end
		for _,candidate in ipairs(candidates) do
			if core.line_of_sight(p,candidate.pos) and
					api.raise_village_alarm(worker.village,candidate.object) then
				local entry=entries[candidate.guid]
				if entry then entry.last_seen=now() end
		end
		end
	end
	village=village_view(worker.village, {"alarm", "defense", "meeting"})
	local latest=0
	for guid,entry in pairs(entries) do if guid~="scan_at" then latest=math.max(latest,entry.last_seen) end end
	if village.alarm and latest==0 and now()-village.alarm.last_seen>10 then
		local alarm=village.alarm
		village.alarm=nil
		if type(core.native_village_store_clear_fields) ~= "function" or
				not core.native_village_store_clear_fields(worker.village,
					{"alarm"}) then
			village.alarm=alarm
			if not alarm_save_warnings[worker.village] then
				core.log("error","[freeminer_villagers] could not clear village alarm for " ..
					worker.village)
				alarm_save_warnings[worker.village]=true
			end
		else
			alarm_save_warnings[worker.village]=nil
			sighted[worker.village]=nil
		end
	end
end

function api.interrupt_worker(worker)
	if worker.travel then api.end_travel(worker.travel,false);worker.travel=nil end
	core.set_native_mob_task_target(worker.object,nil)
	worker.defense_target=nil
end

function api.step_defense(worker)
	if type(worker.object.get_pos) ~= "function" or type(worker.object.get_guid) ~= "function" then return false end
	local village=village_view(worker.village, {
		"alarm", "beds", "boundary", "defense", "id", "jobs", "meeting",
		"projects", "residents", "resource_areas", "sector_approach_bounds",
		"sectors", "setup_actor", "stockpile"})
	if not village then
		worker.defense_target=nil;worker.defense_shelter=nil
		return true
	end
	scan(worker)
	village=village_view(worker.village, {
		"alarm", "beds", "boundary", "defense", "id", "jobs", "meeting",
		"projects", "residents", "resource_areas", "sector_approach_bounds",
		"sectors", "setup_actor", "stockpile"})
	if not village or not village.alarm then
		worker.defense_target=nil;worker.defense_shelter=nil
		return false
	end
	local resident=village.residents[worker.resident]
	if not resident then return true end
	local guard_pos=worker.object:get_pos()
	if not guard_pos then return true end
	if not worker.defense_target then api.interrupt_worker(worker);worker.defense_target=true end
	if resident.role~="guard" then
		local shelter=active_shelter(worker,village,resident)
		local target=shelter and shelter.stand
		if target then core.set_native_mob_task_target(worker.object,target,.5) end
		return true
	end
	local info_query=core.get_native_mob_summary or core.get_native_mob_info
	local info=info_query(worker.object,{"hp","hp_max"})
	if info and info.hp_max>0 and info.hp<info.hp_max*.3 then
		local shelter=active_shelter(worker,village,resident)
		core.set_native_mob_task_target(worker.object,
			shelter and shelter.stand or village.meeting,1)
		return true
	end
	local candidates={}
	for guid,entry in pairs(sighted[worker.village] or {}) do
		local object=type(entry)=="table" and entry.object or nil
		local p=object and type(object.get_pos)=="function" and object:get_pos()
		if guid~="scan_at" and object and type(object.get_guid)=="function" and
				object:get_guid()==guid and p and api.is_defense_threat(village,object) then
			local dx,dy,dz=p.x-village.meeting.x,p.y-village.meeting.y,p.z-village.meeting.z
			local d=dx*dx+dy*dy+dz*dz
			if d<=24*24 then
				local candidate={object=object,guid=guid,position=p,distance=d}
				local at=#candidates+1
				for index,other in ipairs(candidates) do
					if d<other.distance or (d==other.distance and guid<other.guid) then
						at=index
						break
					end
				end
				table.insert(candidates,at,candidate)
				if #candidates>MAX_GUARD_TARGET_CANDIDATES then
					table.remove(candidates)
				end
			end
		end
	end
	local best,position,intercept
	local pursuit=worker.defense_pursuit
	if pursuit and pursuit.expires>now() then
		for _,candidate in ipairs(candidates) do
			if candidate.guid==pursuit.guid and
					api.near(candidate.position,pursuit.position,2) then
				local stand=pursuit.stand
				if (not stand and api.near(guard_pos,candidate.position,2.4)) or
						(stand and api.near(stand,candidate.position,3) and
							api.is_safe_node_position(stand) and
							api.inside_village(village,stand) and
							not core.is_protected(stand,village.setup_actor or "") and
							not core.is_protected(stand,"")) then
					best,position,intercept=candidate.object,candidate.position,stand
				end
				break
			end
		end
	end
	if not best then
		worker.defense_pursuit=nil
		for _,candidate in ipairs(candidates) do
			local stand
			if not api.near(guard_pos,candidate.position,2.4) then
				stand=guard_intercept_target(village,guard_pos,candidate.position)
			end
			if api.near(guard_pos,candidate.position,2.4) or stand then
				best,position,intercept=candidate.object,candidate.position,stand
				worker.defense_pursuit={guid=candidate.guid,position=api._copy(candidate.position),
					stand=stand and api._copy(stand) or nil,
					expires=now()+GUARD_PURSUIT_CACHE_TIME}
				break
			end
		end
	end
	if not best then
		worker.defense_pursuit=nil
		core.set_native_mob_task_target(worker.object,village.meeting,1)
		return true
	end
	if api.near(guard_pos,position,2.4) then
		core.set_native_mob_task_target(worker.object,nil)
		if core.line_of_sight(guard_pos,position) and not core.is_protected(position,village.setup_actor or "") and
				(attacks[worker.object] or 0)<=now() then
			attacks[worker.object]=now()+1.25
			local weapon,wielded=guard_weapon(worker,resident)
			local capabilities=weapon and weapon:get_tool_capabilities()
			local interval=capabilities and capabilities.full_punch_interval or 1.25
			if not capabilities or not capabilities.damage_groups or
					not next(capabilities.damage_groups) then
				capabilities={full_punch_interval=1.25,
					damage_groups={fleshy=4},punch_attack_uses=0}
				interval=1.25
			end
			local wear=best:punch(worker.object,interval,capabilities,
				{x=position.x-guard_pos.x,y=position.y-guard_pos.y,z=position.z-guard_pos.z})
			if wielded and type(wear)=="number" and wear>0 then
				weapon:add_wear(wear)
				worker.object:set_wielded_item(weapon)
			end
		end
	else
		core.set_native_mob_task_target(worker.object, intercept or village.meeting, 1.6)
	end
	return true
end

function api.on_villager_punch(self,puncher)
	local exists=self.village_id and
		core.native_village_store_field(self.village_id, "id")
	local defense=exists and
		core.native_village_store_field(self.village_id, "defense")
	if exists and puncher and api.is_defense_threat({defense=defense},puncher) then
		return api.raise_village_alarm(self.village_id,puncher)
	end
	return false
end
