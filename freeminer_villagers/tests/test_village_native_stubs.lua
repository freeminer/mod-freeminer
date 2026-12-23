-- Shared standalone-Lua doubles for the mandatory native villager APIs.
-- The mocks derive their behavior from the supplied core, jobs and resident
-- records; they deliberately keep no fixture-local eligibility state.
local function install(core, options)
	options = options or {}
	local install_retry = options.retry ~= false
	local install_claim = options.claim_state ~= false
	local install_handoffs = options.delivery_handoffs ~= false
	local claim_state_hook = options.claim_state_hook
	local handoffs_hook = options.delivery_handoffs_hook
	local function claim_truthy(value) return value ~= nil and value ~= false end

	if install_retry then
		-- Test double for fm_l_village_retry.cpp. All six APIs are required by the
		-- current engine; this is not a production fallback or optional-version gate.
		-- A context has one retry_after table shared by claimed-failure writes,
		-- scalar lookups, prefix clearing and batch snapshots, just like the binding.
		-- The newproxy/upvalueid branch only supplies a real opaque userdata token on
		-- standalone Lua 5.1 versus 5.2+ runners; production still requires userdata.
		local retry_contexts = setmetatable({}, {__mode="k"})
		local function finite_number(value)
			return type(value) == "number" and value == value and
				value ~= math.huge and value ~= -math.huge
		end
		local function checked_number(value, argument, name)
			local number = tonumber(value)
			if not number then
				error("bad argument #" .. argument .. " to '" .. name .. "' (number expected)", 3)
			end
			return number
		end
		local function scalar_string(value)
			if type(value) ~= "string" and type(value) ~= "number" then return nil end
			return tostring(value)
		end
		local function retry_position(job, field, label)
			local position = job[field]
			if position == nil or position == false then return "" end
			if type(position) ~= "table" then return nil end
			local values = {}
			for _, axis in ipairs({"x", "y", "z"}) do
				values[#values + 1] = scalar_string(position[axis])
				if not values[#values] then return nil end
			end
			return label .. table.concat(values, ":")
		end
		local function retry_make_key(village_id, job, resident_id)
			local village = scalar_string(village_id)
			if not village or type(job) ~= "table" then return nil end
			local id, kind = scalar_string(job.id), scalar_string(job.kind)
			if not id or not kind then return nil end
			local work = retry_position(job, "work_pos", ":work:")
			local target = retry_position(job, "target", ":target:")
			if not work or not target then return nil end
			local result = village .. ":" .. id .. ":" .. kind .. work .. target
			if resident_id ~= nil and resident_id ~= false then
				local resident = scalar_string(resident_id)
				if not resident then return nil end
				result = result .. ":" .. resident
			end
			return #result <= 4096 and result or nil
		end
		local function retry_active(retry_after, key, now)
			local deadline = retry_after[key]
			if deadline == nil then return false end
			if deadline <= now then
				retry_after[key] = nil
				return false
			end
			return true
		end
		core.native_village_retry_context = function()
			local retry_after = {}
			local context, keepalive
			if type(newproxy) == "function" then
				context = newproxy(true)
			elseif debug and type(debug.upvalueid) == "function" then
				local function anchor() return retry_after end
				keepalive = anchor
				context = debug.upvalueid(anchor, 1)
			else
				error("standalone retry mock needs an opaque userdata facility")
			end
			-- Light-userdata upvalue ids do not retain their closure by themselves.
			retry_contexts[context] = {retry_after=retry_after, keepalive=keepalive}
			return context
		end
		core.native_village_retry_get = function(context, key, now)
			local state = retry_contexts[context]
			now = checked_number(now, 3, "native_village_retry_get")
			key = scalar_string(key)
			if not state or not key or #key == 0 or #key > 4096 or
					not finite_number(now) then return nil end
			local retry_after = state.retry_after
			local deadline = retry_after[key]
			if deadline == nil or deadline <= now then
				retry_after[key] = nil
				return nil
			end
			return deadline
		end
		core.native_village_retry_set = function(context, key, deadline)
			local state = retry_contexts[context]
			deadline = checked_number(deadline, 3, "native_village_retry_set")
			key = scalar_string(key)
			if not state or not key or #key == 0 or #key > 4096 or
					not finite_number(deadline) or deadline < 0 then return false end
			state.retry_after[key] = deadline
			return true
		end
		core.native_village_retry_clear_prefix = function(context, prefix)
			local state = retry_contexts[context]
			prefix = scalar_string(prefix)
			if not state or not prefix or #prefix == 0 or #prefix > 4096 then return 0 end
			local removed = 0
			for key in pairs(state.retry_after) do
				if key:sub(1, #prefix) == prefix then
					state.retry_after[key] = nil
					removed = removed + 1
				end
			end
			return removed
		end
		core.native_village_retry_states = function(context, village_id, jobs, resident_id, now)
			local state = retry_contexts[context]
			if not state or type(village_id) ~= "string" or type(jobs) ~= "table" or
					type(resident_id) ~= "string" then return nil end
			now = tonumber(now)
			if not finite_number(now) or #jobs > 512 then return nil end
			local results = {}
			for index = 1, #jobs do
				local job = rawget(jobs, index)
				if type(job) ~= "table" then return nil end
				local shared_key = retry_make_key(village_id, job, resident_id)
				local resident_key = retry_make_key(village_id, job)
				if not shared_key or not resident_key then return nil end
				local shared_blocked = retry_active(state.retry_after, shared_key, now)
				local resident_blocked = retry_active(state.retry_after, resident_key, now)
				if type(job.id) ~= "number" and type(job.id) ~= "string" then return nil end
				results[job.id] = shared_blocked or resident_blocked
			end
			return results
		end
		core.native_village_retry_key = function(village_id, job, resident_id)
			if type(village_id) ~= "string" or type(job) ~= "table" then return nil end
			return retry_make_key(village_id, job, resident_id)
		end
	end

	if install_claim then
		-- Test double for fm_l_mob_job_cargo.cpp claim-state and candidate batches.
		-- These two APIs are mandatory: fm_job_claim.lua fails closed without them.
		local function claim_finite(value)
			return type(value) == "number" and value == value and
				value ~= math.huge and value ~= -math.huge
		end
		local function claim_parse_item(value)
			if type(value) ~= "string" then return "", 0 end
			local name, count = value:match("^(%S+)%s+(%d+)")
			if name then return name, tonumber(count) end
			return #value > 0 and value or "", #value > 0 and 1 or 0
		end
		local function claim_is_tool(name)
			local definition = core.registered_items and core.registered_items[name]
			if not definition or definition.type ~= "tool" then return false end
			return type(core.get_item_group) == "function" and
				core.get_item_group(name, "hoe") > 0
		end
		local function claim_read_position(job, field)
			local position = job[field]
			if position == nil then return true, nil end
			if type(position) ~= "table" then return false end
			local x, y, z = position.x, position.y, position.z
			if not claim_finite(x) or not claim_finite(y) or not claim_finite(z) then
				return false
			end
			return true, {x=x, y=y, z=z}
		end
		local function claim_position_key(position)
			local x, y, z = position.x, position.y, position.z
			if x == 0 then x = 0 end
			if y == 0 then y = 0 end
			if z == 0 then z = 0 end
			return x .. ":" .. y .. ":" .. z
		end
		local function claim_field_string(job, field)
			local value = job[field]
			if type(value) == "string" or type(value) == "number" then return tostring(value) end
			return ""
		end
		local function claim_stringify_field(job, field)
			local value = job[field]
			if value == nil or value == false then return nil end
			local ok, text = pcall(tostring, value)
			return ok and type(text) == "string" and text or "?"
		end
		local function claim_cargo_state(jobs, resident, resident_id)
			local carried = resident.carried
			if carried == nil or carried == false then carried = "" end
			if type(carried) ~= "string" then return nil end
			local carried_name, carried_count = claim_parse_item(carried)
			local has_carried = #carried > 0
			local transfer = resident.transfer
			local has_transfer = claim_truthy(transfer)
			if has_transfer and type(transfer) ~= "table" then return nil end
			local inventory = resident.inventory
			if claim_truthy(inventory) and type(inventory) ~= "table" then return nil end
			local inventory_count = type(inventory) == "table" and #inventory or 0
			local has_deliverable_inventory = false
			if type(inventory) == "table" then
				for index = 1, inventory_count do
					local value = inventory[index]
					if type(value) == "string" then
						local name = claim_parse_item(value)
						if name ~= "" and not claim_is_tool(name) then
							has_deliverable_inventory = true
							break
						end
					end
				end
			end
			local results = {}
			for index = 1, #jobs do
				local job = jobs[index]
				local available = true
				if has_transfer then
					local transfer_job_matches = not claim_truthy(transfer.job_id) or
						transfer.job_id == job.id
					if job.resident ~= resident_id or not transfer_job_matches then
						available = false
					end
				end
				if has_carried then
					if available then
						local kind = job.kind
						if kind == "deliver" then
							available = job.resident == resident_id
							if available then
								for _, pending in pairs(jobs) do
									if type(pending) == "table" and
											claim_truthy(pending.returning_seed) and
											pending.resident == resident_id and
											pending.return_item == carried then
										available = job.actor == pending.actor
										if available and claim_truthy(job.returning_seed_job) then
											available = job.returning_seed_job == pending.id
										end
										if available and claim_truthy(pending.return_delivery_id) then
											available = pending.return_delivery_id == job.id
										end
										break
									end
								end
							end
						elseif kind == "gather" then
							available = job.harvest_phase == "harvested" and
								(job.harvest_resident == resident_id or
									job.resident == resident_id)
						elseif kind == "build" then
							if claim_truthy(job.build_item) then
								available = job.resident == resident_id and
									job.build_item == carried
							else
								available = (not claim_truthy(job.resident) or
										job.resident == resident_id) and
									job.item == carried_name and carried_count == 1
							end
						elseif kind == "path_repair_fill" then
							available = job.resident == resident_id and
								job.fill_item == carried and carried_count == 1
						elseif kind == "cook" or kind == "return_fuel" then
							available = job.resident == resident_id
							if available then
								local pending = job.pending
								local pending_matches = type(pending) == "table" and
									(pending.carry_before == carried or
										pending.carry_after == carried)
								if pending_matches then
									available = true
								elseif kind == "return_fuel" then
									available = job.phase == "to_stock" and job.item == carried
								else
									available = ((job.phase == nil or job.phase == "to_input") and
											job.input_item == carried) or
										((job.phase == "fuel_pickup" or job.phase == "to_fuel") and
											job.fuel_item == carried) or
										(job.phase == "to_stock" and job.output == carried)
								end
							end
						elseif kind == "process" then
							available = job.resident == resident_id and job.processed == carried
						elseif kind == "prepare_soil" then
							available = job.resident == resident_id and carried_count == 1 and
								(claim_truthy(job.crop_seed) and type(job.crop_seed) == "string" and
									job.crop_seed == carried_name or
									(not claim_truthy(job.crop_seed) and
										"farming:seed_wheat" == carried_name))
						elseif kind == "clear_water" then
							local tool_name = claim_truthy(job.tool_item) and job.tool_item or
								"bucket:bucket_empty"
							available = job.resident == resident_id and
								(job.bucket_before == carried or job.bucket_after == carried or
									(not claim_truthy(job.bucket_before) and
										type(tool_name) == "string" and tool_name == carried_name))
						elseif kind == "replant" then
							available = not claim_truthy(job.returning_seed) and
								(not claim_truthy(job.resident) or job.resident == resident_id) and
								(job.seed_before == carried or (not claim_truthy(job.seed_before) and
									type(job.sapling) == "string" and job.sapling == carried_name and
									carried_count == 1))
						elseif kind == "plant_wheat" then
							available = not claim_truthy(job.returning_seed) and
								(not claim_truthy(job.resident) or job.resident == resident_id) and
								(job.plant_phase == "prepared" and job.resident == resident_id and
									job.seed_before == carried or
									not claim_truthy(job.plant_phase) and
										carried_name == "farming:seed_wheat" and carried_count == 1)
						elseif kind == "plant_crop" then
							available = not claim_truthy(job.returning_seed) and
								job.resident == resident_id and
								(job.plant_phase == "prepared" and job.seed_before == carried or
									not claim_truthy(job.plant_phase) and
										job.seed_name == carried_name and carried_count == 1)
						else
							available = false
						end
					end
				elseif available then
					local kind = job.kind
					available = kind ~= "gather" or job.resident == resident_id or not has_transfer
					if available and kind == "deliver" and claim_truthy(job.inventory_delivery) then
						available = job.resident == resident_id and has_deliverable_inventory
					end
					if available and kind == "build" and claim_truthy(job.build_item) then
						available = not has_transfer and resident.carried == job.build_item
					end
					if available and kind == "replant" then
						local seed_before_nil = job.seed_before == nil
						available = (job.plant_phase == "committed" and
								(not claim_truthy(job.resident) or
									job.resident == resident_id) and not has_transfer) or
							(not seed_before_nil and not has_transfer and
								resident.carried == job.seed_before) or
							(seed_before_nil and not has_transfer)
					end
					if available and kind == "plant_wheat" then
						available = not claim_truthy(job.returning_seed) and
							not claim_truthy(job.plant_phase) and not has_transfer and
							carried_name == "farming:seed_wheat" and carried_count == 1
					end
					if available and kind == "plant_crop" then
						available = not claim_truthy(job.returning_seed) and not has_transfer and
							((job.plant_phase == "committed" and #carried == 0) or
								(not claim_truthy(job.plant_phase) and
									job.seed_name == carried_name and carried_count == 1))
					end
				end
				results[index] = available
			end
			return results
		end
		core.native_mob_job_claim_state = function(jobs, active, resident_id, resident, now,
				world_now, resident_inventory_size, ignored_job_id, village, hoe_api_available)
			if type(jobs) ~= "table" or type(active) ~= "table" or
					type(resident_id) ~= "string" or type(resident) ~= "table" or
					not claim_finite(now) or
					type(resident_inventory_size) ~= "number" or
					type(village) ~= "table" or type(hoe_api_available) ~= "boolean" then
				return nil
			end
			local world_clock = claim_finite(world_now) and world_now >= 0
			local targets, work_positions = {}, {}
			for key, lease in pairs(active) do
				if ignored_job_id == nil or key ~= ignored_job_id then
					if type(lease) == "table" then
						local valid, target = claim_read_position(lease, "target")
						if not valid then return nil end
						local work_valid, work_pos = claim_read_position(lease, "work_pos")
						if not work_valid then return nil end
						if target then targets[claim_position_key(target)] = true end
						if work_pos then work_positions[claim_position_key(work_pos)] = true end
					end
				end
			end
			local needed_hoe = false
			for index = 1, #jobs do
				local job = jobs[index]
				if type(job) == "table" and job.kind == "prepare_soil" then
					needed_hoe = true
					break
				end
			end
			local inventory_has_hoe = false
			if needed_hoe and hoe_api_available and type(resident.inventory) == "table" then
				for index = 1, #resident.inventory do
					local value = resident.inventory[index]
					if type(value) == "string" then
						local name = claim_parse_item(value)
						if name ~= "" then
							local definition = core.registered_items and core.registered_items[name]
							local hoe_group = type(core.get_item_group) == "function" and
								core.get_item_group(name, "hoe") or 0
							if definition and definition.type == "tool" and hoe_group > 0 then
								inventory_has_hoe = true
								break
							end
						end
					end
				end
			end
			local bootstrap_pending = claim_truthy(village.bootstrap_stockpile_pending)
			local bootstrap_resident = village.bootstrap_stockpile_resident
			if not claim_truthy(bootstrap_resident) then bootstrap_resident = "resident_1" end
			local occupied, dependencies, cargo, resident_flags = {}, {}, {}, {}
			local bootstrap, tool = {}, {}
			for index = 1, #jobs do
				local job = jobs[index]
				if type(job) ~= "table" then return nil end
				local job_id = job.id
				local has_active_lease = false
				if job_id ~= nil and (type(job_id) ~= "number" or claim_finite(job_id)) then
					local lease = active[job_id]
					has_active_lease = lease ~= nil and lease ~= false
				end
				local ignored_current = ignored_job_id ~= nil and job_id == ignored_job_id
				local valid_target, target = claim_read_position(job, "target")
				if not valid_target then return nil end
				local valid_work, work_pos = claim_read_position(job, "work_pos")
				if not valid_work then return nil end
				local occupied_target = target ~= nil and
					targets[claim_position_key(target)] == true
				local occupied_work = work_pos ~= nil and
					work_positions[claim_position_key(work_pos)] == true
				occupied[index] = (has_active_lease and not ignored_current) or
					occupied_target or occupied_work
				local retry_ready = true
				local retry_at = job.dependency_retry_at
				if type(retry_at) == "number" then
					local retry_valid = claim_finite(retry_at)
					if job.dependency_retry_clock == "world" then
						retry_ready = world_clock and retry_valid and world_now >= retry_at
					elseif world_clock and retry_valid and retry_at > world_now + 300 then
						retry_ready = true
					else
						retry_ready = retry_valid and now >= retry_at
					end
				end
				local depends_on = job.depends_on
				local dependencies_ready = depends_on == nil
				if type(depends_on) == "table" then
					dependencies_ready = true
					for _ in pairs(depends_on) do
						dependencies_ready = false
						break
					end
				end
				dependencies[index] = {retry_ready=retry_ready,
					dependencies_ready=dependencies_ready}
				local resident_ready =
					(not claim_truthy(job.resident) or job.resident == resident_id) and
					(not claim_truthy(job.assigned_resident) or
						job.assigned_resident == resident_id)
				local needs_job_hoe = job.kind == "prepare_soil"
				local tool_ready = not needs_job_hoe or (hoe_api_available and inventory_has_hoe)
				local bootstrap_ready = not bootstrap_pending
				if bootstrap_pending then
					local stockpile_resident = bootstrap_resident == resident_id
					bootstrap_ready = job.kind == "build" and
						job.managed_adapter == "bootstrap_stockpile" and stockpile_resident
				end
				resident_flags[index] = resident_ready and true or false
				bootstrap[index] = bootstrap_ready and true or false
				tool[index] = tool_ready and true or false
			end
			cargo = claim_cargo_state(jobs, resident, resident_id)
			if not cargo then return nil end
			local state = {occupied=occupied, dependencies=dependencies, cargo=cargo,
				resident=resident_flags, bootstrap=bootstrap, tool=tool, needs_hoe=needed_hoe}
			if claim_state_hook then
				local ok, overridden = pcall(claim_state_hook, state, jobs, active, resident_id,
					resident, now, world_now, village)
				if not ok then return nil end
				if overridden ~= nil then
					if type(overridden) ~= "table" then return nil end
					state = overridden
				end
			end
			return state
		end
		core.native_mob_job_claim_candidates = function(jobs, state, eligibility, cargo_callback,
				gather_callback, resident_id, village_id, resident, village, worker_object,
				wielded_hoe)
			local function fail(message)
				return nil, message
			end
			if type(jobs) ~= "table" or type(state) ~= "table" then
				return fail("invalid native job-state")
			end
			if eligibility ~= nil and type(eligibility) ~= "function" then
				return fail("eligibility callback must be a function or nil")
			end
			if type(cargo_callback) ~= "function" then
				return fail("cargo callback must be a function")
			end
			if gather_callback ~= nil and type(gather_callback) ~= "function" then
				return fail("gather callback must be a function or nil")
			end
			if type(resident_id) ~= "string" or type(village_id) ~= "string" or
					type(resident) ~= "table" or type(village) ~= "table" or
					type(wielded_hoe) ~= "boolean" then
				return fail("invalid native claim arguments")
			end
			local count = #jobs
			if count > 512 then return fail("claim batch exceeds 512 jobs") end
			local function state_array(field)
				local values = state[field]
				if type(values) ~= "table" or #values ~= count then return nil end
				return values
			end
			local occupied = state_array("occupied")
			local dependencies = state_array("dependencies")
			local cargo = state_array("cargo")
			local resident_flags = state_array("resident")
			local bootstrap = state_array("bootstrap")
			local tool = state_array("tool")
			if not occupied or not dependencies or not cargo or not resident_flags or
					not bootstrap or not tool then
				return fail("invalid native job-state arrays")
			end
			local candidates, unavailable = {}, {}
			local unavailable_count = 0
			for index = 1, count do
				local job = jobs[index]
				if type(job) ~= "table" then return fail("invalid claim job") end
				if type(occupied[index]) ~= "boolean" or type(cargo[index]) ~= "boolean" or
						type(resident_flags[index]) ~= "boolean" or
						type(bootstrap[index]) ~= "boolean" or
						type(tool[index]) ~= "boolean" then
					return fail("malformed native job-state value")
				end
				local dependency = dependencies[index]
				if type(dependency) ~= "table" or
						type(dependency.retry_ready) ~= "boolean" or
						type(dependency.dependencies_ready) ~= "boolean" then
					return fail("malformed native dependency state")
				end
				local occupied_job = occupied[index]
				local retry_ready = dependency.retry_ready
				local dependencies_ready = dependency.dependencies_ready
				local cargo_ready = cargo[index]
				local resident_ready = resident_flags[index]
				local bootstrap_ready = bootstrap[index]
				local tool_ready = tool[index]
				local kind = type(job.kind) == "string" and job.kind or ""
				local inventory_delivery = kind == "deliver" and claim_truthy(job.inventory_delivery)
				if inventory_delivery then
					local ok, value = pcall(cargo_callback, job, resident, resident_id, village)
					if not ok then
						return fail("inventory-delivery eligibility callback failed")
					end
					cargo_ready = claim_truthy(value)
				end
				local eligible_job = true
				local eligibility_reason
				if eligibility ~= nil then
					local ok, value, reason = pcall(eligibility, job)
					if not ok then return fail("job eligibility callback failed") end
					eligible_job = claim_truthy(value)
					if claim_truthy(reason) then
						if type(reason) == "string" or type(reason) == "number" then
							eligibility_reason = tostring(reason)
						else
							eligibility_reason = "job requirements"
						end
					end
				end
				local tool_ok = tool_ready or (wielded_hoe and kind == "prepare_soil")
				local available = eligible_job and not occupied_job and retry_ready and
					dependencies_ready and cargo_ready and resident_ready and
					bootstrap_ready and tool_ok
				if not available and unavailable_count < 4 then
					local reason
					if not retry_ready then reason = "retry delay"
					elseif not dependencies_ready then reason = "prerequisite pending"
					elseif not cargo_ready then reason = "cargo mismatch"
					elseif not tool_ok then reason = "required farming hoe unavailable"
					elseif not resident_ready then reason = "assigned to another resident"
					elseif not bootstrap_ready then
						reason = "waiting for first resident to place stockpile"
					elseif not eligible_job then
						reason = eligibility_reason or "job requirements"
					elseif occupied_job then reason = "already claimed"
					else reason = "unavailable" end
					local detail = ""
					if not cargo_ready then
						local fields = {}
						for _, field in ipairs({"phase", "harvest_phase", "plant_phase"}) do
							if type(job[field]) == "string" then
								fields[#fields + 1] = field .. "=" .. job[field]
							end
						end
						for _, entry in ipairs({{"item", "item"}, {"input_item", "input"},
								{"output", "output"}}) do
							local value = claim_stringify_field(job, entry[1])
							if value then fields[#fields + 1] = entry[2] .. "=" .. value end
						end
						local owner = claim_stringify_field(job, "resident")
						if owner then fields[#fields + 1] = "owner=" .. owner end
						if claim_truthy(resident.transfer) then
							fields[#fields + 1] = "transfer=pending"
						end
						if #fields > 0 then detail = "(" .. table.concat(fields, ",") .. ")" end
					end
					unavailable_count = unavailable_count + 1
					unavailable[unavailable_count] = claim_field_string(job, "id") .. ":" ..
						claim_field_string(job, "kind") .. ":" .. reason .. detail
				end
				local gather_dig_time
				local final_available = available
				if available and kind == "gather" and worker_object ~= nil and gather_callback then
					local ok, value, dig_time = pcall(gather_callback, job, worker_object,
						village_id, resident_id, resident)
					if not ok then return fail("gather eligibility callback failed") end
					final_available = type(value) == "boolean" and value or false
					if claim_finite(dig_time) and dig_time >= 0 then
						gather_dig_time = dig_time
					end
				end
				candidates[index] = {job=job, available=final_available,
					gather_dig_time=gather_dig_time}
			end
			return candidates, unavailable
		end
	end

	if install_handoffs then
		core.native_mob_delivery_handoffs = function(jobs, resident_id, carried)
			if type(jobs) ~= "table" or type(resident_id) ~= "string" or
					type(carried) ~= "string" then return nil end
			local count = #jobs
			local function actor_key(job)
				local actor = job.actor
				if actor == nil then return "\0" end
				if type(actor) ~= "string" then return nil end
				return "\1" .. #actor .. ":" .. actor
			end
			local function output_matches(producer)
				if producer.kind == "process" then
					return producer.processed == carried
				end
				if producer.kind ~= "cook" then return false end
				return producer.phase == "to_stock" and producer.output == carried
			end
			local first_producer_by_actor = {}
			for index = 1, count do
				local producer = jobs[index]
				if type(producer) == "table" and output_matches(producer) and
						producer.resident == resident_id and
						not claim_truthy(producer.delivery_complete) then
					local key = actor_key(producer)
					if key and first_producer_by_actor[key] == nil then
						first_producer_by_actor[key] = index
					end
				end
			end
			local handoffs = {}
			for index = 1, count do
				local delivery = jobs[index]
				if type(delivery) == "table" and delivery.kind == "deliver" and
						delivery.resident == resident_id and
						not claim_truthy(delivery.source_job_id) then
					local key = actor_key(delivery)
					local producer_index = key and first_producer_by_actor[key]
					if producer_index then
						local producer = jobs[producer_index]
						handoffs[#handoffs + 1] = {actor=producer.actor,
							source_job_id=producer.id}
					elseif key == nil then
						for producer_index = 1, count do
							local producer = jobs[producer_index]
							if type(producer) == "table" and output_matches(producer) and
									producer.resident == resident_id and
									not claim_truthy(producer.delivery_complete) and
									producer.actor == delivery.actor then
								handoffs[#handoffs + 1] = {actor=producer.actor,
									source_job_id=producer.id}
								break
							end
						end
					end
				end
			end
			if handoffs_hook then
				local ok, overridden = pcall(handoffs_hook, handoffs, jobs, resident_id, carried)
				if not ok then return nil end
				if overridden ~= nil then
					if type(overridden) ~= "table" then return nil end
					handoffs = overridden
				end
			end
			return handoffs
		end
	end
end

return {install=install}
