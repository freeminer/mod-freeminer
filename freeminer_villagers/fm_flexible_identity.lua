-- Canonical, restart-stable serialization of concrete construction templates.
-- Ordered arrays retain their semantics while arbitrary map keys are sorted.
local api = freeminer_villagers

local function encoded(value, active, depth)
	local kind = type(value)
	if kind == "nil" then return "nil" end
	if kind == "boolean" then return value and "b1" or "b0" end
	if kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return nil, "non-finite template value"
		end
		return "n" .. string.format("%.17g",value):gsub(",",".")
	end
	if kind == "string" then return "s" .. #value .. ":" .. value end
	if kind ~= "table" then return nil, "unsupported template value type " .. kind end
	if depth > 16 or active[value] then return nil, "cyclic or excessively nested template" end
	local keys = {}
	for key in pairs(value) do
		if type(key) ~= "string" and type(key) ~= "number" then
			return nil, "unsupported template key"
		end
		keys[#keys+1] = key
	end
	table.sort(keys,function(first,second)
		if type(first) == type(second) then
			if type(first) == "number" then return first < second end
			return first < second
		end
		return type(first) == "number"
	end)
	active[value] = true
	local child_depth = depth+1
	local chunks = {"t",#keys,"{"}
	for _, key in ipairs(keys) do
		local encoded_key, key_error = encoded(key,active,child_depth)
		if not encoded_key then active[value]=nil;return nil,key_error end
		local encoded_value, value_error = encoded(value[key],active,child_depth)
		if not encoded_value then active[value]=nil;return nil,value_error end
		chunks[#chunks+1] = #encoded_key .. ":" .. encoded_key
		chunks[#chunks+1] = #encoded_value .. ":" .. encoded_value
	end
	chunks[#chunks+1] = "}"
	active[value] = nil
	return table.concat(chunks)
end

function api.concrete_template_identity(base_id, definition)
	if type(core.native_village_template_identity) ~= "function" or
			type(definition) ~= "table" then return nil end
	local canonical, err = encoded(definition,{},0)
	if not canonical then return nil,err or "template serialization unavailable" end
	local digest, digest_error = core.native_village_template_identity(base_id,canonical)
	if type(digest) ~= "string" or #digest ~= 24 or
			not digest:match("^[0-9a-f]+$") then
		return nil,digest_error or "native template digest is invalid"
	end
	-- The durable ID validator allows at most 64 identifier bytes. Hash the
	-- complete base ID, but retain a bounded family prefix in the emitted ID.
	local id = base_id:sub(1,math.min(#base_id,39)) .. "_" .. digest
	return id
end
