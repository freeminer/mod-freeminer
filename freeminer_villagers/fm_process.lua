-- Exact normal-craft stockpile recipes use complete ingredient and output
-- accounting. Group ingredients must match the concrete stockpile items.
local api = freeminer_villagers
local copy = api._copy

local function parse_recipe(recipe)
	if type(recipe.items)~="table" then return nil end
	local last=0
	for index in pairs(recipe.items) do
		if type(index)~="number" or index%1~=0 or index<1 or index>20 then return nil end
		last=math.max(last,index)
	end
	local items={}
	for i=1,last do items[i]=recipe.items[i] or "" end
	return items
end

local function normalize_inputs(inputs, count)
	if type(inputs)=="string" then
		if not inputs:match("^[%w_-]+:[%w_-]+$") or type(count)~="number" or
				count%1~=0 or count<1 or count>20 then return nil end
		return {[inputs]=count}
	end
	if type(inputs)~="table" then return nil end
	local normalized, total = {}, 0
	for name, amount in pairs(inputs) do
		if type(name)~="string" or not name:match("^[%w_-]+:[%w_-]+$") or
				type(amount)~="number" or amount%1~=0 or amount<1 or amount>20 then
			return nil
		end
		total=total+amount
		if total>20 then return nil end
		normalized[name]=amount
	end
	if total==0 then return nil end
	return normalized
end

function api.find_processing_recipe(inputs, output, count)
	local expected_inputs=normalize_inputs(inputs,count)
	if not expected_inputs or type(output)~="string" then return nil end
	local expected_output=ItemStack(output)
	local output_name=expected_output:get_name()
	if output_name=="" then return nil end
	local recipes=core.get_all_craft_recipes(output_name) or {}
	if #recipes>256 then return nil,"too many recipes" end
	for _,recipe in ipairs(recipes) do
		local method=recipe.method or "normal"
		local items=parse_recipe(recipe)
		local found_inputs,ingredients={},{}
		local valid=method=="normal" and items~=nil and not next(recipe.replacements or {})
		local input_names={}
		for name in pairs(expected_inputs) do input_names[#input_names+1]=name end
		table.sort(input_names)
		for index,requirement in ipairs(items or {}) do
			if requirement=="" then
				ingredients[index]=ItemStack("")
			else
				local matched
				for _,name in ipairs(input_names) do
					local group=requirement:match("^group:(.+)$")
					local fits=requirement==name or
						(group and core.get_item_group(name,group)>0)
					if fits and (found_inputs[name] or 0)<expected_inputs[name] then
						matched=name
						break
					end
				end
				if matched then
					found_inputs[matched]=(found_inputs[matched] or 0)+1
					ingredients[index]=ItemStack(matched)
				else
					valid=false
					ingredients[index]=ItemStack(requirement)
				end
			end
		end
		for name,amount in pairs(expected_inputs) do
			if found_inputs[name]~=amount then valid=false end
		end
		for name in pairs(found_inputs) do
			if not expected_inputs[name] then valid=false end
		end
		if valid then
			local result,decremented=core.get_craft_result({method=method,width=recipe.width or 0,items=ingredients})
			local empty=decremented and type(decremented.items)=="table"
			for _,stack in pairs(empty and decremented.items or {}) do
				if not ItemStack(stack):is_empty() then empty=false; break end
			end
			if empty and result and result.item and result.item:get_name()==output_name and
					result.item:get_count() >= expected_output:get_count() and #(result.replacements or {})==0 then
				local expected=ItemStack(output)
				expected:set_count(result.item:get_count())
				if expected:equals(result.item) then
					local normalized={}
					for name,amount in pairs(expected_inputs) do normalized[name]=amount end
					local result_recipe={inputs=normalized,output=result.item:to_string()}
					local only_input,only_count
					for name,amount in pairs(normalized) do
						if only_input then only_input=nil;break end
						only_input,only_count=name,amount
					end
					if only_input then result_recipe.input,result_recipe.count=only_input,only_count end
					return result_recipe
				end
			end
		end
	end
end

function api.queue_processing(id,actor,recipe)
	if type(actor)~="string" or #actor>64 or type(recipe)~="table" or
			type(recipe.output)~="string" then return nil,"invalid processing job" end
	local stockpile=core.native_village_store_field(id,"stockpile")
	local jobs=core.native_village_store_jobs(id,{"kind","output","id"})
	if not stockpile then return nil,"unknown village" end
	local inputs=normalize_inputs(recipe.inputs or recipe.input,recipe.count)
	if not inputs then return nil,"invalid processing job" end
	local allowed=api.find_processing_recipe(inputs,recipe.output)
	if not allowed or not ItemStack(allowed.output):equals(ItemStack(recipe.output)) then return nil,"unavailable recipe" end
	recipe.output=allowed.output
	for _,job in ipairs(jobs or {}) do
		if job.kind=="process" and job.output==recipe.output then return nil end
	end
	local standing=api.find_standing(stockpile,actor)
	if not standing then return nil,"stockpile inaccessible" end
	local legacy_input,legacy_count
	for name,amount in pairs(inputs) do
		if legacy_input then legacy_input=nil;break end
		legacy_input,legacy_count=name,amount
	end
	return core.native_village_store_append_job(id,
		{kind="process",target=standing,actor=actor,
		inputs=inputs,input=legacy_input,input_count=legacy_count,output=recipe.output,
		role="farmer",priority=65,reach=1})
end

local function processing_job(village,id)
	for _,job in ipairs(village.jobs) do if job.id==id and job.kind=="process" then return job end end
end

local processing_fields = {"actor", "delivery_complete", "delivery_job_id", "input",
	"input_count", "inputs", "output", "output_slot", "processed",
	"processing_phase", "resident", "slots"}

api.register_job_handler("process",function(snapshot,object,village_id,resident_id,lease)
	local job=core.native_village_store_job_fields(village_id,lease.job_id,
		processing_fields)
	local resident=core.native_village_store_resident(village_id,resident_id)
	if not job or not resident or not api.has_job_lease(village_id,resident_id,lease.job_id,lease.token) then return "retry" end
	if api.resolve_transfer(village_id,resident_id,job.actor) then
		job=core.native_village_store_job_fields(village_id,lease.job_id,
			processing_fields)
		resident=core.native_village_store_resident(village_id,resident_id)
	end
	local stockpile=core.native_village_store_field(village_id,"stockpile")
	if resident.transfer then return "wait" end
	-- Recovery must not inspect or alter a replaced, unloaded, or newly
	-- protected stockpile. Keep the journal and its locks until it is usable.
	if job.processing_phase and not job.processed and not api.get_stockpile(village_id,job.actor) then
		return "wait"
	end
	if job.processing_phase=="committed" and not job.processed then
		local inventory=core.get_meta(stockpile):get_inventory()
		local matched=true
		for index,op in pairs(job.slots or {}) do
			local expected=job.output_slot.index==index and job.output_slot.after or op.after
			if inventory:get_stack("main",index):to_string()~=expected then matched=false end
		end
		if inventory:get_stack("main",job.output_slot.index):to_string()~=job.output_slot.after then matched=false end
		if matched and resident.carried=="" then
			local result=inventory:get_stack("main",job.output_slot.index)
			local output=ItemStack(job.output)
			if result:get_name()~=output:get_name() or result:get_count()<output:get_count() then
				return "wait"
			end
			result:take_item(output:get_count())
			inventory:set_stack("main",job.output_slot.index,result)
			resident.carried=job.output
			job.processed=job.output
			job.resident=resident_id
			if not core.native_village_store_set_job_fields(village_id, job.id,
						{processed=job.output, resident=resident_id}) or
					not core.native_village_store_set_resident_fields(village_id,
						resident_id, {carried=job.output}) then
				inventory:set_stack("main",job.output_slot.index,
					ItemStack(job.output_slot.after))
				return "wait"
			end
		else return "wait" end
	end
	if job.processed then
		if job.delivery_complete and resident.carried=="" and not resident.transfer then
			return "done"
		end
		-- Keep processing as a durable parent until delivery has deposited the
		-- output. This also repairs older saves where delivery was queued but
		-- the process record survived a failed completion save.
		local delivery=api.queue_delivery(village_id,resident_id,job.actor,job.id)
		if delivery then return "retry" end
		if resident.carried~=job.processed then return "retry" end
		local jobs=core.native_village_store_jobs(village_id,
			{"id", "kind", "resident", "source_job_id"})
		for _,queued in ipairs(jobs or {}) do
			if queued.kind=="deliver" and queued.resident==resident_id and
					queued.source_job_id==job.id then return "retry" end
		end
		return "retry"
	end
	if job.processing_phase=="prepared" then
		local inventory=core.get_meta(stockpile):get_inventory()
		local unchanged=true
		for index,op in pairs(job.slots or {}) do
			if inventory:get_stack("main",index):to_string()~=op.before then unchanged=false end
		end
		local output_input=job.slots and job.slots[job.output_slot.index]
		local output_before=output_input and output_input.before or job.output_slot.before
		if inventory:get_stack("main",job.output_slot.index):to_string()~=output_before then unchanged=false end
		if unchanged and resident.carried=="" then
			local previous_slots,previous_output,previous_phase=
				job.slots,job.output_slot,job.processing_phase
			job.slots,job.output_slot,job.processing_phase=nil,nil,nil
			if not core.native_village_store_clear_job_fields(village_id, job.id,
						{"slots", "output_slot", "processing_phase"}) then
				job.slots,job.output_slot,job.processing_phase=
					previous_slots,previous_output,previous_phase
				return "wait"
			end
		else
			-- A possible completed mutation is resolved below against the exact
			-- post-transaction snapshot; an ambiguous edit remains journaled.
			local after=true
			for index,op in pairs(job.slots or {}) do
				local expected=job.output_slot.index==index and job.output_slot.after or op.after
				if inventory:get_stack("main",index):to_string()~=expected then after=false end
			end
			if inventory:get_stack("main",job.output_slot.index):to_string()~=job.output_slot.after then after=false end
			if not after or resident.carried~="" then return "wait" end
			job.processing_phase="committed"
			if not core.native_village_store_set_job_fields(village_id, job.id,
						{processing_phase="committed"}) then
				job.processing_phase="prepared"
				return "wait"
			end
			return "wait"
		end
	end
	if resident.carried~="" then return "retry" end
	local slots=api.get_stockpile(village_id,job.actor)
	local locks=api.get_stockpile_slot_locks(village_id,job.actor)
	if not slots or not locks then return "retry" end
	local remaining=normalize_inputs(job.inputs or job.input,job.input_count)
	if not remaining then return "retry" end
	local operations={}
	for index,value in ipairs(slots) do
		local stack=ItemStack(value)
		local name=stack:get_name()
		if not locks[index] and remaining[name] and remaining[name]>0 then
			local taken=math.min(remaining[name],stack:get_count())
			stack:take_item(taken)
			remaining[name]=remaining[name]-taken
			operations[index]={before=value,after=stack:to_string()}
		end
	end
	for _,amount in pairs(remaining) do if amount>0 then return "retry" end end
	local projected={}
	for index,value in ipairs(slots) do projected[index]=operations[index] and operations[index].after or value end
	local destination
	local output=ItemStack(job.output)
	for index,value in ipairs(projected) do
		if not locks[index] and ItemStack(value):item_fits(output) then destination=index;break end
	end
	if not destination then return "retry" end
	local result=ItemStack(projected[destination])
	result:add_item(output)
	job.slots,job.processing_phase=operations,"prepared"
	job.output_slot={index=destination,before=projected[destination],after=result:to_string()}
	if not core.native_village_store_set_job_fields(village_id, job.id,
				{slots=operations, output_slot=job.output_slot,
					processing_phase="prepared"}) then
		job.slots,job.output_slot,job.processing_phase=nil,nil,nil
		return "retry"
	end
	local inventory=core.get_meta(stockpile):get_inventory()
	for index,op in pairs(job.slots) do
		if inventory:get_stack("main",index):to_string()~=op.before then return "wait" end
	end
	local destination_before=operations[destination] and operations[destination].before or projected[destination]
	if inventory:get_stack("main",destination):to_string()~=destination_before then return "wait" end
	for index,op in pairs(job.slots) do inventory:set_stack("main",index,ItemStack(op.after)) end
	inventory:set_stack("main",destination,result)
	local portable=inventory:get_stack("main",destination)
	if portable:to_string()~=result:to_string() then return "wait" end
	portable:take_item(output:get_count())
	inventory:set_stack("main",destination,portable)
	job.output_slot.after=portable:to_string()
	job.processing_phase="committed"
	job.processed=job.output
	job.resident=resident_id
	resident.carried=job.output
	if not core.native_village_store_set_job_fields(village_id, job.id,
				{output_slot=job.output_slot, processing_phase="committed",
					processed=job.output, resident=resident_id}) or
			not core.native_village_store_set_resident_fields(village_id,
				resident_id, {carried=job.output}) then
		-- The durable prepare record expects the output in the stockpile. Restore
		-- that exact post-input state so the next pass can promote it safely.
		inventory:set_stack("main",destination,result)
		job.output_slot.after=result:to_string()
		job.processing_phase="prepared"
		job.processed,job.resident=nil,nil
		resident.carried=""
		return "wait"
	end
	return "wait"
end)
