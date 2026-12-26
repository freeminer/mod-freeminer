-- Paged diagnostics for saved goal receipts and blockers.
local api = freeminer_villagers
assert(api._sector_goal_data, "sector goal data must load first")

local function number(value,fallback)
	local parsed = tonumber(value)
	if not parsed or parsed % 1 ~= 0 or parsed < 1 then return fallback end
	return math.floor(parsed)
end

local function goal_list(village)
	local keys = {}
	for key in pairs(village.goals or {}) do keys[#keys+1] = key end
	table.sort(keys)
	return keys
end

local function list_page(village,page)
	local keys = goal_list(village)
	if #keys == 0 then return {"No saved goal trees."} end
	local first = (page-1)*8+1
	local result = {"Goals: page "..page..", "..#keys.." saved"}
	for index = first,math.min(#keys,first+7) do
		local key = keys[index]
		local goal = village.goals[key]
		result[#result+1] = key.." ["..tostring(goal.phase).."] "..
			tostring(goal.blocker or "no current blocker")
	end
	if first+8 <= #keys then
		result[#result+1] = "Use /village_goal <village> - "..(page+1)
	end
	return result
end

local function blocker(step)
	if step.status ~= "complete" and step.blocker then return step.blocker end
	local receipt = step.receipt
	if not receipt then return step.status end
	local detail = receipt.project and " project="..receipt.project or
		receipt.count and " count="..receipt.count or ""
	return step.status.." ("..receipt.kind..detail..")"
end

local function detail_page(village,key,stored_key,page)
	local goal = api.explain_goal(village.id,stored_key)
	if not goal then return {"Unknown goal "..key} end
	local result = {key.." ["..tostring(goal.phase).."] "..
		tostring(goal.blocker or "no current blocker"),"Steps: page "..page}
	local first=(page-1)*12+1
	for index=first,math.min(#goal.steps,first+11) do
		local step=goal.steps[index]
		local dependencies = next(step.depends_on or {}) and
			" depends="..table.concat(step.depends_on,",") or ""
		result[#result+1] = step.key..": "..blocker(step)..dependencies
	end
	if first+12 <= #goal.steps then
		result[#result+1] = "Use /village_goal <village> "..key.." "..(page+1)
	end
	return result
end

core.register_chatcommand("village_goal",{
	params="<village> [sector-id|goal-key|-|<page>] [page]",
	description="Inspect a paged village goal tree, verified receipts and current blockers",
	privs={server=true},
	func=function(actor,param)
		local args={} for part in param:gmatch("%S+") do args[#args+1]=part end
		if #args < 1 or #args > 3 then return false,"Usage: /village_goal <village> [sector-id|goal-key|-|<page>] [page]" end
		local function goal_view(id)
			return core.native_village_store_fields(id, {"goals", "id"})
		end
		local village = goal_view(args[1])
		if not village then return false,"Unknown village" end
		if api._sector_goal_data then api._sector_goal_data.ensure_all(village.id) end
		village = goal_view(village.id)
		if not village then return false,"Village storage unavailable" end
		local key,page = args[2],1
		if not key then
			return true,table.concat(list_page(village,1),"\n")
		end
		local candidate = tonumber(key)
		if key == "-" or candidate then
			page = candidate and number(candidate,1) or number(args[3],1)
			return true,table.concat(list_page(village,page),"\n")
		end
		page = number(args[3],1)
		local stored_key = key
		if not village.goals or not village.goals[stored_key] then
			stored_key = api._sector_goal_data.key(key)
		end
		return true,table.concat(detail_page(village,key,stored_key,page),"\n")
	end,
})
