-- Full candidate-gate tracing is deliberately opt-in with trace log level.
return function(api)
	local requested = api.settings and api.settings.get and
		api.settings:get("debug_log_level") == "trace"
	local available = type(api.native_mob_trace_enabled) == "function" and
		type(api.log) == "function"

	local function normalize(value)
		if value == nil then return "unknown" end
		return tostring(value):sub(1, 160):gsub("[^%w_:%-%.]", "_")
	end

	local function finite(value)
		return type(value) == "number" and value == value and
			value ~= math.huge and value ~= -math.huge
	end

	local function enabled()
		return requested and available
	end

	local function emit(context)
		if not enabled() then return false end
		local position = context.position
		if type(context.species) ~= "string" or #context.species == 0 or
				#context.species > 256 or type(position) ~= "table" or
				not finite(position.x) or not finite(position.y) or
				not finite(position.z) then
			return false
		end
		local query_ok, selected = pcall(api.native_mob_trace_enabled,
			context.species, position, "spawn")
		if not query_ok or selected ~= true then return false end
		local message = {"[fm_mob] event=spawn_rejected",
			" reason=", normalize(context.reason), " species=",
			normalize(context.species), " pos_nodes=",
			normalize(string.format("%.3f", position.x)), ",",
			normalize(string.format("%.3f", position.y)), ",",
			normalize(string.format("%.3f", position.z))}
		for _, name in ipairs({"gate", "ground", "light", "heat",
				"water_heat_adjustment", "spawn_temperature", "humidity",
				"min_light", "max_light", "player_distance", "min_player_distance",
				"max_player_distance", "detail"}) do
			if context[name] ~= nil then
				message[#message + 1] = " " .. name .. "=" .. normalize(context[name])
			end
		end
		api.log("trace", table.concat(message))
		return true
	end

	return {enabled = enabled, emit = emit}
end
