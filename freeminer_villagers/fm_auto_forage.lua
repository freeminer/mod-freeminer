-- Discover a small, accessible wild-food area when the village needs meals.
local api = freeminer_villagers
local function forage_view(id)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, {
			"alarm", "boundary", "forage_scan_cursor", "jobs", "meeting",
			"resource_areas", "setup_actor", "stockpile", "stock_targets"})
		if view then return view end
	end
	return api._load(id)
end
local next_scan = {}
local last_diagnostic = {}
function api.note_auto_forage_failure(village_id, job_id, failures)
	if type(village_id) ~= "string" or type(job_id) ~= "number" or
			type(failures) ~= "number" then return false end
	local job=core.native_village_store_job_fields(village_id, job_id,
		{"area_id", "kind", "harvest_phase", "resident", "route_failures"})
	if not job or job.area_id~="auto_forage" or job.kind~="gather" or
			job.harvest_phase then return true end
	local lease = job.resident and api.get_resident_job and
		api.get_resident_job(village_id, job.resident)
	if lease and lease.id == job_id then return false end
	return core.native_village_store_set_job_fields(village_id, job_id,
		{route_failures=math.max(job.route_failures or 0,math.min(3,failures))})
end

local function mark_auto_forage_job(village_id, job_id)
	local job=core.native_village_store_job_fields(village_id, job_id,
		{"area_id", "route_failures"})
	if not job or job.area_id~="auto_forage" then return false end
	return core.native_village_store_set_job_fields(village_id, job_id,
		{route_failures=0})
end
-- Search the plots nearest the meeting point first, then work outward.
local scan_offsets = {-12,12,-36,36}
local fallback_foods = {
	["default:apple"] = "default:apple",
	["default:blueberry_bush_leaves_with_berries"] = "default:blueberries",
	["flowers:mushroom_brown"] = "flowers:mushroom_brown",
}

local function forage_reachable(village, pos)
	if api.inside_village(village, pos) then return true end
	-- Extend work authority only around a nearby, reachable food source. This
	-- lets a small starter footprint use wild food just beyond its initial plot
	-- while the registered forage area keeps the extension explicit and bounded.
	for _, anchor in ipairs({village.meeting, village.stockpile}) do
		if anchor then
			local dx, dy, dz = pos.x-anchor.x, pos.y-anchor.y, pos.z-anchor.z
			if dx*dx+dz*dz <= 48*48 and math.abs(dy) <= 12 then return true end
		end
	end
	return false
end

function api.plan_auto_forage(id)
	local village = forage_view(id)
	if not village or village.alarm or
			type(core.find_nodes_in_area) ~= "function" then return end
	local actor = village.setup_actor or ""
	local function diagnostic(reason, detail)
		if type(core.log) ~= "function" then return end
		local now = core.get_us_time() / 1000000
		if now < (last_diagnostic[id] or 0) then return end
		last_diagnostic[id] = now + 30
		core.log("action", "[fm_villagers] event=food_forage_survey village=" ..
			tostring(id) .. " result=" .. tostring(reason) ..
			(detail and " detail=" .. tostring(detail) or ""))
	end
	local reserve = api.get_food_reserve(id, actor, api._meal_values, 3)
	local recruit_reserve = (math.max(1,reserve and reserve.residents or 0)+1)*3
	-- Treat an unreadable reserve as a reason to find food, not as evidence that
	-- no forage is needed. The durable area/job checks below keep the fallback
	-- bounded while allowing recovery from stale meal-transfer state.
	local food_needed = not reserve or not reserve.reliable or
		reserve.meals <= recruit_reserve
	local resource_demand, resource_nodes, resource_fallback = {}, {}, {}
	if api.get_wild_resource_nodes then
		for _, entry in ipairs(api.get_wild_resource_nodes()) do
			resource_nodes[entry.node] = entry.drop
			resource_fallback[entry.node] = entry.fallback == true
		end
		for _, shortage in ipairs(api.get_stock_shortages(id,actor) or {}) do
			if (shortage.pending_transfers or 0) == 0 then
				for _, drop in pairs(resource_nodes) do
					if shortage.name == drop then
						local unmet = api.unmet_stock_count(shortage)
						if unmet > 0 then resource_demand[drop] = unmet end
					end
				end
			end
		end
	end
	if not food_needed and next(resource_demand) == nil then return end
	local foods, names = {}, {}
	local function add_node(node, drop)
		if core.registered_nodes[node] and core.registered_items[drop] and not foods[node] then
			foods[node] = drop
			names[#names + 1] = node
		end
	end
	if food_needed then
		if api.get_wild_food_nodes then
			for _, entry in ipairs(api.get_wild_food_nodes()) do
				add_node(entry.node,entry.drop)
			end
		end
		for node, drop in pairs(fallback_foods) do
			add_node(node,drop)
		end
	end
	for node,drop in pairs(resource_nodes) do
		if resource_demand[drop] then add_node(node,drop) end
	end
	table.sort(names)
	if #names == 0 then
		diagnostic("no_registered_food_nodes", "food_needed=" .. tostring(food_needed))
		return
	end
	local previous
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "wild_food" and area.id ~= "idle_gather" then
			if area.id ~= "auto_forage" then
				diagnostic("other_food_area_registered", area.id)
				return
			end
			previous = area
		end
	end
	if previous then
		for _,job in ipairs(village.jobs or {}) do
			if job.area_id==previous.id then
				local failures=job.route_failures or 0
				local lease = job.resident and api.get_resident_job and
					api.get_resident_job(id, job.resident)
				local actively_leased = lease and lease.id == job.id
				if failures<3 or actively_leased or job.harvest_phase or job.depends_on then
					diagnostic("existing_forage_job", "area=" .. previous.id ..
						" job=" .. tostring(job.id) .. " failures=" .. tostring(failures))
					return
				end
				if job.kind=="gather" then
					if core.native_village_store_remove_job(id, job.id) then
						local areas={}
						for _,area in ipairs(village.resource_areas or {}) do
							if area.id~=previous.id then areas[#areas+1]=area end
						end
						if api.set_resource_areas(id,areas) then
							diagnostic("stale_forage_retired", "job=" .. tostring(job.id))
							return api.plan_auto_forage(id)
						end
					end
					return
				end
				return
			end
		end
	elseif #(village.resource_areas or {}) >= (api.MAX_RESOURCE_AREAS or 32) then
		diagnostic("resource_area_limit", tostring(#village.resource_areas))
		return
	end
	local now = core.get_us_time()/1000000
	if now < (next_scan[id] or 0) then return end
	next_scan[id] = now + 15
	local p = village.meeting
	local origin = api.find_standing(village.stockpile,actor)
	if not origin then
		diagnostic("no_stockpile_standing_position")
		return
	end
	local cursor=village.forage_scan_cursor
	if type(cursor)~="number" or cursor%1~=0 or cursor<1 or
			cursor>#scan_offsets*#scan_offsets then cursor=1 end
	local x_index=(cursor-1)%#scan_offsets+1
	local z_index=math.floor((cursor-1)/#scan_offsets)+1
	local center_x,center_z=p.x+scan_offsets[x_index],p.z+scan_offsets[z_index]
	local next_cursor=cursor%(#scan_offsets*#scan_offsets)+1
	if not core.native_village_store_set_village_fields(id,
				{forage_scan_cursor=next_cursor}) then return end
	local matches = core.find_nodes_in_area({x=center_x-12,y=p.y-8,z=center_z-12},
			{x=center_x+12,y=p.y+8,z=center_z+12},names) or {}
	table.sort(matches,function(a,b)
		local fallback_a = resource_fallback[a.name] == true
		local fallback_b = resource_fallback[b.name] == true
		if fallback_a ~= fallback_b then return not fallback_a end
		local da=(a.x-p.x)^2+(a.y-p.y)^2+(a.z-p.z)^2
		local db=(b.x-p.x)^2+(b.y-p.y)^2+(b.z-p.z)^2
		if da~=db then return da<db end
		if a.x~=b.x then return a.x<b.x end
		if a.y~=b.y then return a.y<b.y end
		return a.z<b.z
	end)
	local can_batch_paths = type(core.native_mob_has_ground_paths) == "function"
	local can_single_path = type(core.native_mob_has_ground_path) == "function"
	local can_check_path = can_batch_paths or can_single_path
	local path_candidates = {}
	local nearest_blocked_candidate
	local checked_routes, reachable_routes = 0, 0
	local function candidate_still_valid(candidate)
		local pos, stand = candidate.pos, candidate.stand
		local node = core.get_node_or_nil(pos)
		local drop = node and foods[node.name]
		local def = node and core.registered_nodes[node.name]
		if drop ~= candidate.drop or not def or type(def.on_dig) ~= "function" or
				not forage_reachable(village,pos) or core.is_protected(pos,actor) or
				core.is_protected(pos,"") then return false end
		local a=core.get_node_or_nil(stand)
		local b=core.get_node_or_nil({x=stand.x,y=stand.y-1,z=stand.z})
		local c=core.get_node_or_nil({x=stand.x,y=stand.y+1,z=stand.z})
		local bd=b and core.registered_nodes[b.name]
		return a and a.name=="air" and c and c.name=="air" and bd and bd.walkable and
			api.is_stable_build_support(b,bd,{x=stand.x,y=stand.y-1,z=stand.z}) and
			forage_reachable(village,stand) and not core.is_protected(stand,actor) and
			not core.is_protected(stand,"") and
			math.abs(pos.x-stand.x)+math.abs(pos.z-stand.z)==1 and
			(pos.y-stand.y)^2+(pos.x-stand.x)^2+(pos.z-stand.z)^2<=4
	end
	local function commit_candidate(candidate)
		if not candidate_still_valid(candidate) then return false end
		local pos, drop = candidate.pos, candidate.drop
		local targets=api._copy(village.stock_targets or {})
		local resource_only = resource_demand[drop] ~= nil
		if not resource_only then
			local residents=math.max(1,reserve and reserve.residents or 0)
			local meal_value=math.max(1,api._meal_values[drop] or 1)
			local target_count=math.floor((residents+1)*3/meal_value)+1
			local current=targets[drop]
			if type(current)~="table" then current={base=0,per_resident=0} end
			local base=tonumber(current.base) or 0
			local per_resident=tonumber(current.per_resident) or 0
			if base+per_resident*residents<target_count then
				current.base=math.max(base,math.ceil(target_count-per_resident*residents))
				current.per_resident=per_resident
				targets[drop]=current
				if not api.set_stock_targets(id,targets) then return true,false end
			end
		end
		if previous and pos.x>=previous.min.x and pos.x<=previous.max.x and
				pos.y>=previous.min.y and pos.y<=previous.max.y and
				pos.z>=previous.min.z and pos.z<=previous.max.z and
				(resource_only or targets[drop]) then
			return true, false
		end
		local areas={}
		for _,area in ipairs(village.resource_areas or {}) do
			if area.id~="auto_forage" then areas[#areas+1]=api._copy(area) end
		end
		areas[#areas+1]={id="auto_forage",kind="wild_food",actor=actor,
			min={x=pos.x-2,y=pos.y-1,z=pos.z-2},max={x=pos.x+2,y=pos.y+2,z=pos.z+2}}
		if not resource_only and not targets[drop] then
			targets[drop]={base=target_count,per_resident=0}
			if not api.set_stock_targets(id,targets) then return true,false end
		end
		if api.set_resource_areas(id,areas) then
			local jobs=core.native_village_store_jobs(id,{"area_id"})
			for _,job in ipairs(jobs or {}) do
				if job.area_id=="auto_forage" then
					mark_auto_forage_job(id,job.id)
				end
			end
			return true, true
		end
		return true, false
	end
	local function resolve_path_candidates()
		if #path_candidates == 0 then return false end
		local routes, routes_valid
		if can_batch_paths then
			local targets = {}
			for i, candidate in ipairs(path_candidates) do
				targets[i] = candidate.stand
			end
			local ok
			ok, routes = pcall(core.native_mob_has_ground_paths,
				origin, targets, 1, 1, true)
			routes_valid = ok and type(routes) == "table" and
				#routes > 0 and #routes <= #path_candidates and
				(#routes == #path_candidates or routes[#routes] == true)
			if routes_valid then
				for i = 1, #routes do
					if type(routes[i]) ~= "boolean" then
						routes_valid = false
						break
					end
				end
			end
		end
		if not routes_valid then
			routes = {}
			for i, candidate in ipairs(path_candidates) do
				routes[i] = can_single_path and
					core.native_mob_has_ground_path(origin, candidate.stand, 1, 1) == true or
					false
			end
		end
		for i, reachable in ipairs(routes) do
			checked_routes = checked_routes + 1
			if reachable then
				reachable_routes = reachable_routes + 1
				local stop, result = commit_candidate(path_candidates[i])
				if stop then
					path_candidates = {}
					return stop, result
				end
			elseif not nearest_blocked_candidate then
				nearest_blocked_candidate = path_candidates[i]
			end
		end
		path_candidates = {}
		return false
	end
	for index=1,math.min(#matches,64) do
		local pos=matches[index]
		local node=core.get_node_or_nil(pos)
		local drop=node and foods[node.name]
		local def=node and core.registered_nodes[node.name]
		if drop and def and type(def.on_dig)=="function" and forage_reachable(village,pos) and
				not core.is_protected(pos,actor) and not core.is_protected(pos,"") then
			for _,dy in ipairs({0,-1}) do
				for _,d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
					local stand={x=pos.x+d[1],y=pos.y+dy,z=pos.z+d[2]}
					local a=core.get_node_or_nil(stand)
					local b=core.get_node_or_nil({x=stand.x,y=stand.y-1,z=stand.z})
					local c=core.get_node_or_nil({x=stand.x,y=stand.y+1,z=stand.z})
					local bd=b and core.registered_nodes[b.name]
					if a and a.name=="air" and c and c.name=="air" and bd and bd.walkable and
							api.is_stable_build_support(b,bd,{x=stand.x,y=stand.y-1,z=stand.z}) and
							forage_reachable(village,stand) and not core.is_protected(stand,actor) and
							not core.is_protected(stand,"") then
						local candidate = {pos=pos, drop=drop, stand=stand}
						if not can_check_path then
							local _, result = commit_candidate(candidate)
							diagnostic(result and "site_registered" or "candidate_rejected",
								"node=" .. tostring(pos.x) .. "," .. tostring(pos.y) .. "," ..
								tostring(pos.z) .. " drop=" .. drop)
							return result
						end
						path_candidates[#path_candidates + 1] = candidate
						if not can_batch_paths or #path_candidates >= 16 then
							local stop, result = resolve_path_candidates()
							if stop then
								diagnostic(result and "site_registered" or "candidate_rejected",
									"matches=" .. tostring(#matches))
								return result
							end
						end
					end
				end
			end
		end
	end
	local stop, result = resolve_path_candidates()
	if stop then
		diagnostic(result and "site_registered" or "candidate_rejected",
			"matches=" .. tostring(#matches))
		return result
	end
	if nearest_blocked_candidate then
		local stop, result = commit_candidate(nearest_blocked_candidate)
		if stop then
			diagnostic(result and "route_repair_site_registered" or
				"route_repair_site_retained", "matches=" .. tostring(#matches) ..
				" checked_routes=" .. tostring(checked_routes) ..
				" reachable_routes=" .. tostring(reachable_routes))
			return true
		end
	end
	diagnostic("no_reachable_food", "matches=" .. tostring(#matches) ..
		" checked_routes=" .. tostring(checked_routes) ..
		" reachable_routes=" .. tostring(reachable_routes) ..
		" food_nodes=" .. tostring(#names) .. " names=" .. table.concat(names, ","))
end
