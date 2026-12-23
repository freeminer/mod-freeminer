-- Bounded in-memory acceptance fixture for production, construction and defense.
io.stdout:setvbuf("line")
DIR_DELIM = "/"
local records, serialized, ticks, loaded_hooks, sequence = {}, {}, {}, {}, 0
local objects, species, commands, forms, field_receiver = {}, {}, {}, {}, nil
native_mob_deactivate=nil
native_mob_rightclick=nil
local clock, protected, blocked_paths = 0, {}, {}
local pos={x=10,y=1,z=0}
local function copy(t)
	if type(t)~="table" then return t end
	local r={} for k,v in pairs(t) do r[k]=copy(v) end return r
end
local function key(p)
	if not p or p.z==nil then error(debug.traceback("invalid position")) end
	return p.x..":"..p.y..":"..p.z
end
local world={}
local furnace_timers={}
local function node(p,n) if n then world[key(p)]={name=n,param2=0} end return world[key(p)] or {name="air",param2=0} end
node({x=5,y=1,z=0},"freeminer_villagers:stockpile")
node({x=20,y=0,z=0},"default:dirt")
node({x=21,y=0,z=0},"default:dirt")
for x=-2,40 do node({x=x,y=0,z=-1},"default:dirt");node({x=x,y=0,z=1},"default:dirt") end
local definitions={}
for _,name in ipairs({"air","default:dirt","default:tree","default:stone","default:wood","default:cobble","default:sapling","farming:seed_wheat"}) do
	definitions[name]={walkable=name~="air" and name~="default:sapling" and name~="farming:seed_wheat"}
end
definitions.air.buildable_to=true
definitions["farming:wheat_1"]={walkable=false,minlight=10};definitions["farming:wheat_8"]={walkable=false}
definitions["farming:soil_wet"]={walkable=true};definitions["farming:soil"]={walkable=true}
definitions["beds:bed_bottom"]={walkable=true}
definitions["beds:bed_top"]={walkable=false}
definitions["default:furnace"]={walkable=true};definitions["default:furnace_active"]={walkable=true}
definitions["default:gravel"]={walkable=true}
local metas={}
local inventory_mt={}
inventory_mt.__index=inventory_mt
local function list_slots(self, list)
	if list == "main" then return self.slots end
	self.lists = self.lists or {}
	self.lists[list] = self.lists[list] or {}
	return self.lists[list]
end
function inventory_mt:get_stack(list,index) return ItemStack(list_slots(self,list)[index] or "") end
function inventory_mt:set_stack(list,index,stack) list_slots(self,list)[index]=stack:to_string() end
function inventory_mt:get_size(list) return ({src=1,fuel=1,dst=4})[list] or (self.size or 32) end
function inventory_mt:set_size(list,size) if list=="main" then self.size=size end end
function inventory_mt:is_empty(list)
	for _,value in pairs(list_slots(self,list)) do
		if not ItemStack(value):is_empty() then return false end
	end
	return true
end
local function meta(p)
	local k=key(p)
	if not metas[k] then
		local inv={slots={}}
		metas[k]={slots=inv.slots,get_inventory=function() return setmetatable(inv,inventory_mt) end,
			get_string=function(_,n) return inv[n] or "" end,
			set_string=function(_,n,v) inv[n]=v end}
	end
	return metas[k]
end

ItemStack=function(value)
	local s=type(value)=="string" and value:match("^(%S+)%s+(%d+)(.*)$")
	local name, count, suffix = "", 0, ""
	if s then name,count,suffix=value:match("^(%S+)%s+(%d+)(.*)$");count=tonumber(count)
	elseif type(value)=="string" and #value>0 then name=value;count=1
	elseif type(value)=="table" and value.get_name and value.get_count and value.to_string then
		name,count=value:get_name(),value:get_count();suffix=value:to_string():match("^%S+%s+%d+(.*)$")
	end
	local stack
	stack={is_empty=function() return count==0 end,get_name=function() return name end,get_count=function() return count end,
		set_count=function(_,number) count=number end,to_string=function()
			assert(type(count)=="number","invalid stack count in "..tostring(value).."; count="..tostring(count))
			return count>0 and name.." "..count..suffix or ""
		end,
		get_stack_max=function() return 99 end,
		take_item=function(_,amount) local n=math.min(count,amount or 1);count=count-n;return ItemStack(n>0 and name.." "..n..suffix or "") end,
		add_item=function(_,other)
			if count==0 then name,suffix=other:get_name(),other:to_string():match("^%S+%s+%d+(.*)$") end
			local total=count+other:get_count();count=math.min(total,99)
			return total>count and ItemStack(name.." "..(total-count)..suffix) or ItemStack("")
		end,
		item_fits=function(_,other) return count==0 or (name==other:get_name() and
			suffix==other:to_string():match("^%S+%s+%d+(.*)$") and count+other:get_count()<=99) end,
		get_meta=function() return {equals=function() return true end} end,equals=function(_,other) return name==other:get_name() and count==other:get_count() and suffix==other:to_string():match("^%S+%s+%d+(.*)$") end,
		get_wear=function() return 0 end,to_string_full=function() return stack:to_string() end,
		get_tool_capabilities=function() return {dig=true} end}
	return stack
end

local function native_info(object)
	if object.mob_name=="freeminer:wolf" then return {name="freeminer:wolf",wild=true} end
	if object.mob_name=="freeminer_villagers:villager" then return {name=object.mob_name,hp=object.hp or 20,hp_max=20} end
end
core={
	settings={get=function() return nil end, get_bool=function(_, default) return default end},
	get_mod_storage=function() return {get_string=function(_,k) return records[k] or "" end,
		set_string=function(_,k,v) records[k]=v end,
		to_table=function() return {fields=records} end} end,
	serialize=function(t) sequence=sequence+1;serialized[tostring(sequence)]=copy(t);return tostring(sequence) end,
	deserialize=function(s) return copy(serialized[s]) end,get_modpath=function() return "mods/freeminer/freeminer_villagers" end,
	register_native_mob=function(name,def) species[name]=def end,
	register_on_native_mob_rightclick=function(fn) native_mob_rightclick=fn end,
	register_on_native_mob_punch=function() end,
	register_on_native_mob_death=function() end,
	register_on_native_mob_deactivate=function(fn) native_mob_deactivate=fn end,
	register_node=function(name,def) definitions[name]=def end,
	register_globalstep=function(fn) ticks[#ticks+1]=fn end,register_on_mods_loaded=function(fn) loaded_hooks[#loaded_hooks+1]=fn end,
	register_on_player_receive_fields=function(fn) field_receiver=fn end,register_on_leaveplayer=function() end,
	register_chatcommand=function(n,c) commands[n]=c end,registered_nodes=definitions,
	registered_items={['default:gravel']={type='node'},
		['default:cobble']={type='node'}},
	get_us_time=function() return clock*1000000 end,get_gametime=function() return math.floor(clock) end,
	pos_to_string=function(p) return p.x .. "," .. p.y .. "," .. p.z end,
	log=function(level,message) if level=="error" then print(level,message) end end,
	get_node_or_nil=function(p)
		if not p or p.x==nil or p.y==nil or p.z==nil then error(debug.traceback("invalid node coordinate")) end
		return copy(world[key(p)] or {name="air",param2=0})
	end,
	get_meta=meta,get_node_timer=function(p)
		return {start=function() furnace_timers[key(p)]={pos=copy(p),at=clock} end}
	end,is_protected=function(p,actor) return protected[key(p)]==true end,set_node=node,swap_node=node,
	get_node_boxes=function() return {{-.5,-.5,-.5,.5,0,.5}} end,get_node_light=function() return 15 end,
	get_item_group=function(name,group)
		if group=="soil" then
			if name=="default:dirt" or name=="default:dirt_with_grass" then return 1 end
			if name=="farming:soil" or name=="farming:soil_wet" then return 2 end
		end
		if group=="water" and (name=="default:water_source" or name=="default:river_water_source") then return 1 end
		if group=="lava" and name=="default:lava_source" then return 1 end
		if group=="hoe" and name=="farming:hoe_wood" then return 1 end
		if group~="bed" then return 0 end
		return name=="beds:bed_bottom" and 1 or name=="beds:bed_top" and 2 or 0
	end,facedir_to_dir=function(dir)
		return ({ {x=1,y=0,z=0},{x=0,y=0,z=1},{x=-1,y=0,z=0},{x=0,y=0,z=-1} })[dir+1]
	end,
	get_connected_players=function() return players or {} end,
	add_item=function(p,value)
		local entity={name="__builtin:item",itemstring=ItemStack(value):to_string()}
		function entity:set_item(item) self.itemstring=ItemStack(item):to_string() end
		sequence=sequence+1
		local object={guid="drop_"..sequence,pos=copy(p),luaentity=entity}
		function object:get_guid() return self.guid end
		function object:get_pos() return self.pos end
		function object:get_luaentity() return self.luaentity end
		function object:is_player() return false end
		function object:remove() self.removed=true end
		objects[#objects+1]=object
		return object
	end,
	get_objects_inside_radius=function(center,radius)
		local result={}
		if type(center)~="table" or type(radius)~="number" then return result end
		for _,o in ipairs(objects) do
			local p=o.get_pos and o:get_pos()
			if not o.removed and p then
				local dx,dy,dz=p.x-center.x,p.y-center.y,p.z-center.z
				if dx*dx+dy*dy+dz*dz<=radius*radius then result[#result+1]=o end
			end
		end
		return result
	end,line_of_sight=function() return true end,set_native_mob_task_target=function(obj,target,reach)
		if not target then obj.status="idle";obj.goal=nil;return true end
		if obj.status=="moving" or obj.status=="arrived" then return false end
		obj.status="moving";obj.goal=copy(target);return true end,
	get_native_mob_task_status=function(obj) return obj.status or "idle" end,get_native_mob_info=native_info,
	native_mob_schedule_workers=function(workers,cursor,callback)
		for _,worker in ipairs(workers) do callback(worker) end
		return cursor
	end,
	native_mob_has_ground_path=function(_,target)
		local reachable = not blocked_paths[key(target)]
		return reachable, reachable and 2 or 0
	end,
	get_dig_params=function() return {diggable=true,time=.1} end,get_player_by_name=function(name) return players[name] end,
	get_craft_recipe=function() return nil end,
	get_all_craft_recipes=function(name)
		name=name:match("^(%S+)") or name
		if name=="farming:flour" then return {{items={"farming:wheat","farming:wheat","farming:wheat","farming:wheat"},width=2}} end
		if name=="farming:bread" then return {{items={"farming:flour"},method="cooking"}} end
		if name=="default:wood" then return {{items={"default:tree"},width=1}} end
		return {}
	end,
	get_craft_result=function(input)
		local item=input.items[1]
		if item:get_name()=="farming:wheat" and #input.items==4 and item:get_count()==1 then return {item=ItemStack("farming:flour 1")},{items={}} end
		if item:get_name()=="farming:flour" and input.method=="cooking" then return {item=ItemStack("farming:bread 1"),time=3,replacements={}},{items={}} end
		if input.method=="fuel" and ({["default:tree"]=true,["default:wood"]=true,["default:stick"]=true})[item:get_name()] then
			return {item=ItemStack(""),time=7,replacements={}},{items={ItemStack("")}}
		end
		if item:get_name()=="default:tree" then return {item=ItemStack("default:wood 4")},{items={}} end
		return {item=ItemStack("")},{items={}}
	end,
	item_place_node=function(stack,user,pt,param2)
		assert(not core.is_protected(pt.above,""));local iname=stack:get_name()
		world[key(pt.above)]={name=iname,param2=param2 or 0}
		if iname=="beds:bed_bottom" then
			local direction=core.facedir_to_dir(param2 or 0)
			local top={x=pt.above.x+direction.x,y=pt.above.y+direction.y,z=pt.above.z+direction.z}
			node({x=top.x,y=top.y,z=top.z},"beds:bed_top")
		end
		stack:take_item(1);return stack
	end,
	show_formspec=function(name,formname,form) forms[name]={name=formname,form=form} end,
	close_formspec=function(name) forms[name]=nil end,chat_send_player=function() end,
	after=function() end,formspec_escape=function(text) return text end,
}

do
	-- Test double for fm_l_village_retry.cpp. All six APIs are required by the
	-- current engine; this is not a production fallback or optional-version gate.
	-- A context has one retry_after table shared by claimed-failure writes,
	-- scalar lookups, prefix clearing and batch snapshots, just like the binding.
	-- The newproxy/upvalueid branch only supplies a real opaque userdata token on
	-- standalone Lua 5.1 versus 5.2+ runners; production still requires userdata.
	local retry_contexts=setmetatable({}, {__mode="k"})
	local function finite_number(value)
		return type(value)=="number" and value==value and
			value~=math.huge and value~=-math.huge
	end
	local function checked_number(value, argument, name)
		local number=tonumber(value)
		if not number then
			error("bad argument #"..argument.." to '"..name.."' (number expected)",3)
		end
		return number
	end
	local function scalar_string(value)
		if type(value)~="string" and type(value)~="number" then return nil end
		return tostring(value)
	end
	local function retry_position(job,field,label)
		local position=job[field]
		if position==nil or position==false then return "" end
		if type(position)~="table" then return nil end
		local values={}
		for _,axis in ipairs({"x","y","z"}) do
			values[#values+1]=scalar_string(position[axis])
			if not values[#values] then return nil end
		end
		return label..table.concat(values,":")
	end
	local function retry_make_key(village_id,job,resident_id)
		local village=scalar_string(village_id)
		if not village or type(job)~="table" then return nil end
		local id,kind=scalar_string(job.id),scalar_string(job.kind)
		if not id or not kind then return nil end
		local work=retry_position(job,"work_pos",":work:")
		local target=retry_position(job,"target",":target:")
		if not work or not target then return nil end
		local result=village..":"..id..":"..kind..work..target
		if resident_id~=nil and resident_id~=false then
			local resident=scalar_string(resident_id)
			if not resident then return nil end
			result=result..":"..resident
		end
		return #result<=4096 and result or nil
	end
	local function retry_active(retry_after,key,now)
		local deadline=retry_after[key]
		if deadline==nil then return false end
		if deadline<=now then
			retry_after[key]=nil
			return false
		end
		return true
	end
	core.native_village_retry_context=function()
		local retry_after={}
		local context,keepalive
		if type(newproxy)=="function" then
			context=newproxy(true)
		elseif debug and type(debug.upvalueid)=="function" then
			local function anchor() return retry_after end
			keepalive=anchor
			context=debug.upvalueid(anchor,1)
		else
			error("standalone retry mock needs an opaque userdata facility")
		end
		-- Light-userdata upvalue ids do not retain their closure by themselves.
		retry_contexts[context]={retry_after=retry_after,keepalive=keepalive}
		return context
	end
	core.native_village_retry_get=function(context,key,now)
		local state=retry_contexts[context]
		now=checked_number(now,3,"native_village_retry_get")
		key=scalar_string(key)
		if not state or not key or #key==0 or #key>4096 or
				not finite_number(now) then return nil end
		local retry_after=state.retry_after
		local deadline=retry_after[key]
		if deadline==nil or deadline<=now then
			retry_after[key]=nil
			return nil
		end
		return deadline
	end
	core.native_village_retry_set=function(context,key,deadline)
		local state=retry_contexts[context]
		deadline=checked_number(deadline,3,"native_village_retry_set")
		key=scalar_string(key)
		if not state or not key or #key==0 or #key>4096 or
				not finite_number(deadline) or deadline<0 then return false end
		state.retry_after[key]=deadline
		return true
	end
	core.native_village_retry_clear_prefix=function(context,prefix)
		local state=retry_contexts[context]
		prefix=scalar_string(prefix)
		if not state or not prefix or #prefix==0 or #prefix>4096 then return 0 end
		local removed=0
		for key in pairs(state.retry_after) do
			if key:sub(1,#prefix)==prefix then
				state.retry_after[key]=nil
				removed=removed+1
			end
		end
		return removed
	end
	core.native_village_retry_states=function(context,village_id,jobs,resident_id,now)
		local state=retry_contexts[context]
		if not state or type(village_id)~="string" or type(jobs)~="table" or
				type(resident_id)~="string" then return nil end
		now=tonumber(now)
		if not finite_number(now) or #jobs>512 then return nil end
		local results={}
		for index=1,#jobs do
			local job=rawget(jobs,index)
			if type(job)~="table" then return nil end
			local shared_key=retry_make_key(village_id,job,resident_id)
			local resident_key=retry_make_key(village_id,job)
			if not shared_key or not resident_key then return nil end
			local shared_blocked=retry_active(state.retry_after,shared_key,now)
			local resident_blocked=retry_active(state.retry_after,resident_key,now)
			if type(job.id)~="number" and type(job.id)~="string" then return nil end
			results[job.id]=shared_blocked or resident_blocked
		end
		return results
	end
	core.native_village_retry_key=function(village_id,job,resident_id)
		if type(village_id)~="string" or type(job)~="table" then return nil end
		return retry_make_key(village_id,job,resident_id)
	end
end

do
	-- Test double for fm_l_mob_job_cargo.cpp claim-state and candidate batches.
	-- These two APIs are mandatory: fm_job_claim.lua fails closed without them.
	local function claim_truthy(value) return value~=nil and value~=false end
	local function claim_finite(value)
		return type(value)=="number" and value==value and
			value~=math.huge and value~=-math.huge
	end
	local function claim_parse_item(value)
		if type(value)~="string" then return "",0 end
		local name,count=value:match("^(%S+)%s+(%d+)")
		if name then return name,tonumber(count) end
		return #value>0 and value or "",#value>0 and 1 or 0
	end
	local function claim_is_tool(name)
		local definition=core.registered_items and core.registered_items[name]
		if not definition or definition.type~="tool" then return false end
		return type(core.get_item_group)=="function" and
			core.get_item_group(name,"hoe")>0
	end
	local function claim_read_position(job,field)
		local position=job[field]
		if position==nil then return true,nil end
		if type(position)~="table" then return false end
		local x,y,z=position.x,position.y,position.z
		if not claim_finite(x) or not claim_finite(y) or not claim_finite(z) then
			return false
		end
		return true,{x=x,y=y,z=z}
	end
	local function claim_position_key(position)
		local x,y,z=position.x,position.y,position.z
		if x==0 then x=0 end
		if y==0 then y=0 end
		if z==0 then z=0 end
		return x..":"..y..":"..z
	end
	local function claim_field_string(job,field)
		local value=job[field]
		if type(value)=="string" or type(value)=="number" then return tostring(value) end
		return ""
	end
	local function claim_stringify_field(job,field)
		local value=job[field]
		if value==nil or value==false then return nil end
		local ok,text=pcall(tostring,value)
		return ok and type(text)=="string" and text or "?"
	end
	local function claim_cargo_state(jobs,resident,resident_id)
		local carried=resident.carried
		if carried==nil or carried==false then carried="" end
		if type(carried)~="string" then return nil end
		local carried_name,carried_count=claim_parse_item(carried)
		local has_carried=#carried>0
		local transfer=resident.transfer
		local has_transfer=claim_truthy(transfer)
		if has_transfer and type(transfer)~="table" then return nil end
		local inventory=resident.inventory
		if claim_truthy(inventory) and type(inventory)~="table" then return nil end
		local inventory_count=type(inventory)=="table" and #inventory or 0
		local has_deliverable_inventory=false
		if type(inventory)=="table" then
			for index=1,inventory_count do
				local value=inventory[index]
				if type(value)=="string" then
					local name=claim_parse_item(value)
					if name~="" and not claim_is_tool(name) then
						has_deliverable_inventory=true
						break
					end
				end
			end
		end
		local results={}
		for index=1,#jobs do
			local job=jobs[index]
			local available=true
			if has_transfer then
				local transfer_job_matches=not claim_truthy(transfer.job_id) or
					transfer.job_id==job.id
				if job.resident~=resident_id or not transfer_job_matches then
					available=false
				end
			end
			if has_carried then
				if available then
					local kind=job.kind
					if kind=="deliver" then
						available=job.resident==resident_id
						if available then
							for _,pending in pairs(jobs) do
								if type(pending)=="table" and
										claim_truthy(pending.returning_seed) and
										pending.resident==resident_id and
										pending.return_item==carried then
									available=job.actor==pending.actor
									if available and claim_truthy(job.returning_seed_job) then
										available=job.returning_seed_job==pending.id
									end
									if available and claim_truthy(pending.return_delivery_id) then
										available=pending.return_delivery_id==job.id
									end
									break
								end
							end
						end
					elseif kind=="gather" then
						available=job.harvest_phase=="harvested" and
							(job.harvest_resident==resident_id or
								job.resident==resident_id)
					elseif kind=="build" then
						if claim_truthy(job.build_item) then
							available=job.resident==resident_id and
								job.build_item==carried
						else
							available=(not claim_truthy(job.resident) or
									job.resident==resident_id) and
								job.item==carried_name and carried_count==1
						end
					elseif kind=="path_repair_fill" then
						available=job.resident==resident_id and
							job.fill_item==carried and carried_count==1
					elseif kind=="cook" or kind=="return_fuel" then
						available=job.resident==resident_id
						if available then
							local pending=job.pending
							local pending_matches=type(pending)=="table" and
								(pending.carry_before==carried or
									pending.carry_after==carried)
							if pending_matches then
								available=true
							elseif kind=="return_fuel" then
								available=job.phase=="to_stock" and job.item==carried
							else
								available=((job.phase==nil or job.phase=="to_input") and
										job.input_item==carried) or
									((job.phase=="fuel_pickup" or job.phase=="to_fuel") and
										job.fuel_item==carried) or
									(job.phase=="to_stock" and job.output==carried)
							end
						end
					elseif kind=="process" then
						available=job.resident==resident_id and job.processed==carried
					elseif kind=="prepare_soil" then
						available=job.resident==resident_id and carried_count==1 and
							(claim_truthy(job.crop_seed) and type(job.crop_seed)=="string" and
								job.crop_seed==carried_name or
								(not claim_truthy(job.crop_seed) and
									"farming:seed_wheat"==carried_name))
					elseif kind=="clear_water" then
						local tool_name=claim_truthy(job.tool_item) and job.tool_item or
							"bucket:bucket_empty"
						available=job.resident==resident_id and
							(job.bucket_before==carried or job.bucket_after==carried or
								(not claim_truthy(job.bucket_before) and
									type(tool_name)=="string" and tool_name==carried_name))
					elseif kind=="replant" then
						available=not claim_truthy(job.returning_seed) and
							(not claim_truthy(job.resident) or job.resident==resident_id) and
							(job.seed_before==carried or (not claim_truthy(job.seed_before) and
								type(job.sapling)=="string" and job.sapling==carried_name and
								carried_count==1))
					elseif kind=="plant_wheat" then
						available=not claim_truthy(job.returning_seed) and
							(not claim_truthy(job.resident) or job.resident==resident_id) and
							(job.plant_phase=="prepared" and job.resident==resident_id and
								job.seed_before==carried or
								not claim_truthy(job.plant_phase) and
									carried_name=="farming:seed_wheat" and carried_count==1)
					elseif kind=="plant_crop" then
						available=not claim_truthy(job.returning_seed) and
							job.resident==resident_id and
							(job.plant_phase=="prepared" and job.seed_before==carried or
								not claim_truthy(job.plant_phase) and
									job.seed_name==carried_name and carried_count==1)
					else
						available=false
					end
				end
			elseif available then
				local kind=job.kind
				available=kind~="gather" or job.resident==resident_id or not has_transfer
				if available and kind=="deliver" and claim_truthy(job.inventory_delivery) then
					available=job.resident==resident_id and has_deliverable_inventory
				end
				if available and kind=="build" and claim_truthy(job.build_item) then
					available=not has_transfer and resident.carried==job.build_item
				end
				if available and kind=="replant" then
					local seed_before_nil=job.seed_before==nil
					available=(job.plant_phase=="committed" and
							(not claim_truthy(job.resident) or
								job.resident==resident_id) and not has_transfer) or
						(not seed_before_nil and not has_transfer and
							resident.carried==job.seed_before) or
						(seed_before_nil and not has_transfer)
				end
				if available and kind=="plant_wheat" then
					available=not claim_truthy(job.returning_seed) and
						not claim_truthy(job.plant_phase) and not has_transfer and
						carried_name=="farming:seed_wheat" and carried_count==1
				end
				if available and kind=="plant_crop" then
					available=not claim_truthy(job.returning_seed) and not has_transfer and
						((job.plant_phase=="committed" and #carried==0) or
							(not claim_truthy(job.plant_phase) and
								job.seed_name==carried_name and carried_count==1))
				end
			end
			results[index]=available
		end
		return results
	end
	core.native_mob_job_claim_state=function(jobs,active,resident_id,resident,now,
			world_now,resident_inventory_size,ignored_job_id,village,hoe_api_available)
		if type(jobs)~="table" or type(active)~="table" or
				type(resident_id)~="string" or type(resident)~="table" or
				not claim_finite(now) or
				type(resident_inventory_size)~="number" or
				type(village)~="table" or type(hoe_api_available)~="boolean" then
			return nil
		end
		local world_clock=claim_finite(world_now) and world_now>=0
		local targets,work_positions={},{}
		for key,lease in pairs(active) do
			if ignored_job_id==nil or key~=ignored_job_id then
				if type(lease)=="table" then
					local valid,target=claim_read_position(lease,"target")
					if not valid then return nil end
					local work_valid,work_pos=claim_read_position(lease,"work_pos")
					if not work_valid then return nil end
					if target then targets[claim_position_key(target)]=true end
					if work_pos then work_positions[claim_position_key(work_pos)]=true end
				end
			end
		end
		local needed_hoe=false
		for index=1,#jobs do
			local job=jobs[index]
			if type(job)=="table" and job.kind=="prepare_soil" then
				needed_hoe=true
				break
			end
		end
		local inventory_has_hoe=false
		if needed_hoe and hoe_api_available and type(resident.inventory)=="table" then
			for index=1,#resident.inventory do
				local value=resident.inventory[index]
				if type(value)=="string" then
					local name=claim_parse_item(value)
					if name~="" then
						local definition=core.registered_items and core.registered_items[name]
						local hoe_group=type(core.get_item_group)=="function" and
							core.get_item_group(name,"hoe") or 0
						if definition and definition.type=="tool" and hoe_group>0 then
							inventory_has_hoe=true
							break
						end
					end
				end
			end
		end
		local bootstrap_pending=claim_truthy(village.bootstrap_stockpile_pending)
		local bootstrap_resident=village.bootstrap_stockpile_resident
		if not claim_truthy(bootstrap_resident) then bootstrap_resident="resident_1" end
		local occupied,dependencies,cargo,resident_flags={},{},{},{}
		local bootstrap,tool={},{}
		for index=1,#jobs do
			local job=jobs[index]
			if type(job)~="table" then return nil end
			local job_id=job.id
			local has_active_lease=false
			if job_id~=nil and (type(job_id)~="number" or claim_finite(job_id)) then
				local lease=active[job_id]
				has_active_lease=lease~=nil and lease~=false
			end
			local ignored_current=ignored_job_id~=nil and job_id==ignored_job_id
			local valid_target,target=claim_read_position(job,"target")
			if not valid_target then return nil end
			local valid_work,work_pos=claim_read_position(job,"work_pos")
			if not valid_work then return nil end
			local occupied_target=target~=nil and
				targets[claim_position_key(target)]==true
			local occupied_work=work_pos~=nil and
				work_positions[claim_position_key(work_pos)]==true
			occupied[index]=(has_active_lease and not ignored_current) or
				occupied_target or occupied_work
			local retry_ready=true
			local retry_at=job.dependency_retry_at
			if type(retry_at)=="number" then
				local retry_valid=claim_finite(retry_at)
				if job.dependency_retry_clock=="world" then
					retry_ready=world_clock and retry_valid and world_now>=retry_at
				elseif world_clock and retry_valid and retry_at>world_now+300 then
					retry_ready=true
				else
					retry_ready=retry_valid and now>=retry_at
				end
			end
			local depends_on=job.depends_on
			local dependencies_ready=depends_on==nil
			if type(depends_on)=="table" then
				dependencies_ready=true
				for _ in pairs(depends_on) do
					dependencies_ready=false
					break
				end
			end
			dependencies[index]={retry_ready=retry_ready,
				dependencies_ready=dependencies_ready}
			local resident_ready=
				(not claim_truthy(job.resident) or job.resident==resident_id) and
				(not claim_truthy(job.assigned_resident) or
					job.assigned_resident==resident_id)
			local needs_job_hoe=job.kind=="prepare_soil"
			local tool_ready=not needs_job_hoe or (hoe_api_available and inventory_has_hoe)
			local bootstrap_ready=not bootstrap_pending
			if bootstrap_pending then
				local stockpile_resident=bootstrap_resident==resident_id
				bootstrap_ready=job.kind=="build" and
					job.managed_adapter=="bootstrap_stockpile" and stockpile_resident
			end
			resident_flags[index]=resident_ready and true or false
			bootstrap[index]=bootstrap_ready and true or false
			tool[index]=tool_ready and true or false
		end
		cargo=claim_cargo_state(jobs,resident,resident_id)
		if not cargo then return nil end
		return {occupied=occupied,dependencies=dependencies,cargo=cargo,
			resident=resident_flags,bootstrap=bootstrap,tool=tool,needs_hoe=needed_hoe}
	end
	core.native_mob_job_claim_candidates=function(jobs,state,eligibility,cargo_callback,
			gather_callback,resident_id,village_id,resident,village,worker_object,
			wielded_hoe)
		local function fail(message)
			return nil,message
		end
		if type(jobs)~="table" or type(state)~="table" then
			return fail("invalid native job-state")
		end
		if eligibility~=nil and type(eligibility)~="function" then
			return fail("eligibility callback must be a function or nil")
		end
		if type(cargo_callback)~="function" then
			return fail("cargo callback must be a function")
		end
		if gather_callback~=nil and type(gather_callback)~="function" then
			return fail("gather callback must be a function or nil")
		end
		if type(resident_id)~="string" or type(village_id)~="string" or
				type(resident)~="table" or type(village)~="table" or
				type(wielded_hoe)~="boolean" then
			return fail("invalid native claim arguments")
		end
		local count=#jobs
		if count>512 then return fail("claim batch exceeds 512 jobs") end
		local function state_array(field)
			local values=state[field]
			if type(values)~="table" or #values~=count then return nil end
			return values
		end
		local occupied=state_array("occupied")
		local dependencies=state_array("dependencies")
		local cargo=state_array("cargo")
		local resident_flags=state_array("resident")
		local bootstrap=state_array("bootstrap")
		local tool=state_array("tool")
		if not occupied or not dependencies or not cargo or not resident_flags or
				not bootstrap or not tool then
			return fail("invalid native job-state arrays")
		end
		local candidates,unavailable={},{}
		local unavailable_count=0
		for index=1,count do
			local job=jobs[index]
			if type(job)~="table" then return fail("invalid claim job") end
			if type(occupied[index])~="boolean" or type(cargo[index])~="boolean" or
					type(resident_flags[index])~="boolean" or
					type(bootstrap[index])~="boolean" or
					type(tool[index])~="boolean" then
				return fail("malformed native job-state value")
			end
			local dependency=dependencies[index]
			if type(dependency)~="table" or
					type(dependency.retry_ready)~="boolean" or
					type(dependency.dependencies_ready)~="boolean" then
				return fail("malformed native dependency state")
			end
			local occupied_job=occupied[index]
			local retry_ready=dependency.retry_ready
			local dependencies_ready=dependency.dependencies_ready
			local cargo_ready=cargo[index]
			local resident_ready=resident_flags[index]
			local bootstrap_ready=bootstrap[index]
			local tool_ready=tool[index]
			local kind=type(job.kind)=="string" and job.kind or ""
			local inventory_delivery=kind=="deliver" and claim_truthy(job.inventory_delivery)
			if inventory_delivery then
				local ok,value=pcall(cargo_callback,job,resident,resident_id,village)
				if not ok then
					return fail("inventory-delivery eligibility callback failed")
				end
				cargo_ready=claim_truthy(value)
			end
			local eligible_job=true
			local eligibility_reason
			if eligibility~=nil then
				local ok,value,reason=pcall(eligibility,job)
				if not ok then return fail("job eligibility callback failed") end
				eligible_job=claim_truthy(value)
				if claim_truthy(reason) then
					if type(reason)=="string" or type(reason)=="number" then
						eligibility_reason=tostring(reason)
					else
						eligibility_reason="job requirements"
					end
				end
			end
			local tool_ok=tool_ready or (wielded_hoe and kind=="prepare_soil")
			local available=eligible_job and not occupied_job and retry_ready and
				dependencies_ready and cargo_ready and resident_ready and
				bootstrap_ready and tool_ok
			if not available and unavailable_count<4 then
				local reason
				if not retry_ready then reason="retry delay"
				elseif not dependencies_ready then reason="prerequisite pending"
				elseif not cargo_ready then reason="cargo mismatch"
				elseif not tool_ok then reason="required farming hoe unavailable"
				elseif not resident_ready then reason="assigned to another resident"
				elseif not bootstrap_ready then
					reason="waiting for first resident to place stockpile"
				elseif not eligible_job then
					reason=eligibility_reason or "job requirements"
				elseif occupied_job then reason="already claimed"
				else reason="unavailable" end
				local detail=""
				if not cargo_ready then
					local fields={}
					for _,field in ipairs({"phase","harvest_phase","plant_phase"}) do
						if type(job[field])=="string" then
							fields[#fields+1]=field.."="..job[field]
						end
					end
					for _,entry in ipairs({{"item","item"},{"input_item","input"},
							{"output","output"}}) do
						local value=claim_stringify_field(job,entry[1])
						if value then fields[#fields+1]=entry[2].."="..value end
					end
					local owner=claim_stringify_field(job,"resident")
					if owner then fields[#fields+1]="owner="..owner end
					if claim_truthy(resident.transfer) then
						fields[#fields+1]="transfer=pending"
					end
					if #fields>0 then detail="("..table.concat(fields,",")..")" end
				end
				unavailable_count=unavailable_count+1
				unavailable[unavailable_count]=claim_field_string(job,"id")..":"..
					claim_field_string(job,"kind")..":"..reason..detail
			end
			local gather_dig_time
			local final_available=available
			if available and kind=="gather" and worker_object~=nil and gather_callback then
				local ok,value,dig_time=pcall(gather_callback,job,worker_object,
					village_id,resident_id,resident)
				if not ok then return fail("gather eligibility callback failed") end
				final_available=type(value)=="boolean" and value or false
				if claim_finite(dig_time) and dig_time>=0 then
					gather_dig_time=dig_time
				end
			end
			candidates[index]={job=job,available=final_available,
				gather_dig_time=gather_dig_time}
		end
		return candidates,unavailable
	end
	core.native_mob_delivery_handoffs=function(jobs,resident_id,carried)
		if type(jobs)~="table" or type(resident_id)~="string" or
				type(carried)~="string" then return nil end
		local count=#jobs
		local function actor_key(job)
			local actor=job.actor
			if actor==nil then return "\0" end
			if type(actor)~="string" then return nil end
			return "\1"..#actor..":"..actor
		end
		local function output_matches(producer)
			if producer.kind=="process" then
				return producer.processed==carried
			end
			if producer.kind~="cook" then return false end
			return producer.phase=="to_stock" and producer.output==carried
		end
		local first_producer_by_actor={}
		for index=1,count do
			local producer=jobs[index]
			if type(producer)=="table" and output_matches(producer) and
					producer.resident==resident_id and
					not claim_truthy(producer.delivery_complete) then
				local key=actor_key(producer)
				if key and first_producer_by_actor[key]==nil then
					first_producer_by_actor[key]=index
				end
			end
		end
		local handoffs={}
		for index=1,count do
			local delivery=jobs[index]
			if type(delivery)=="table" and delivery.kind=="deliver" and
					delivery.resident==resident_id and
					not claim_truthy(delivery.source_job_id) then
				local key=actor_key(delivery)
				local producer_index=key and first_producer_by_actor[key]
				if producer_index then
					local producer=jobs[producer_index]
					handoffs[#handoffs+1]={actor=producer.actor,
						source_job_id=producer.id}
				elseif key==nil then
					for producer_index=1,count do
						local producer=jobs[producer_index]
						if type(producer)=="table" and output_matches(producer) and
								producer.resident==resident_id and
								not claim_truthy(producer.delivery_complete) and
								producer.actor==delivery.actor then
							handoffs[#handoffs+1]={actor=producer.actor,
								source_job_id=producer.id}
							break
						end
					end
				end
			end
		end
		return handoffs
	end
end

farming={registered_plants={wheat={steps=8}},place_seed=function(stack,user,pt,name)
	assert(name=="farming:wheat_1","seed placement should start at the first crop node")
	default.log_player_action(nil,"places node",name)
	-- Simulate one farming growth step in this bounded mock world.
	world[key(pt.above)]={name="farming:wheat_1",param2=0};stack:take_item(1);return stack
end}
local drops_at,dug={},0
core.get_node_drops=function(n,_,_,__,p)
	local name=type(n)=="table" and n.name or n
	return (p and drops_at[key(p)]) or
		(name=="default:stone" and {"default:cobble 1"} or {name.." 1"})
end
	core.node_dig=function(p,n,digger)
	if core.is_protected(p,"") then return false end
	local drops=core.get_node_drops(n,nil,nil,digger,p);world[key(p)]={name="air",param2=0};dug=dug+1
	for _,drop in ipairs(drops) do core.add_item(p,drop) end
	return true
end
local logged_players={}
default={log_player_action=function(actor) logged_players[#logged_players+1]=actor end}
players={}
local function make_player(name)
	local player={name=name,pos={x=5,y=1,z=0},wield="",slots={}}
	local inv={get_size=function() return 32 end,
		get_stack=function(_,_,index)
			return ItemStack(index==1 and player.wield~="" and player.wield or player.slots[index] or "")
		end,
		set_stack=function(_,_,index,stack)
			player.slots[index]=stack:to_string()
			if index==1 then player.wield=stack:to_string() end
		end,
		room_for_item=function(_,_,stack) return ItemStack(player.slots[1] or ""):item_fits(stack) end,
		add_item=function(_,_,stack)
			local dest=ItemStack(player.slots[1] or "");local left=dest:add_item(stack);player.slots[1]=dest:to_string();return left
		end}
	function player:is_player() return true end;function player:get_player_name() return self.name end
	function player:get_pos() return self.pos end;function player:get_wielded_item() return ItemStack(self.wield) end
	function player:set_wielded_item(stack) self.wield=stack:to_string();self.slots[1]=self.wield end
	function player:get_wield_index() return 1 end
	function player:get_inventory() return inv end
	players[name]=player;return player
end
core.registered_items[""]={tool_capabilities={}}
for _,name in ipairs({"default:wood","default:stone","default:cobble","default:gravel","default:tree","default:sapling","beds:bed_bottom","farming:seed_wheat"}) do
	core.registered_items[name]={type="node"}
end
core.get_meta(pos):get_inventory():set_size("main",32)
core.add_native_mob=function(p,name,options)
	sequence=sequence+1
	local object={pos=copy(p),guid="mob_"..sequence,mob_name=name,wield="",status="idle",hp=20,
		mob_data=copy(options or {})}
	function object:set_properties() end;function object:get_pos() return copy(self.pos) end
	function object:get_properties() return {collisionbox={-0.3,-0.9,-0.3,0.3,0.9,0.3}} end
	function object:get_guid() return self.guid end;function object:get_luaentity() return nil end
	function object:is_player() return false end;function object:get_wielded_item() return ItemStack(self.wield) end
	function object:set_wielded_item(stack) self.wield=stack:to_string();return true end
	local self={object=object}
	if options and options.village_id and options.resident_id then
		self.village_id, self.resident_id = options.village_id, options.resident_id
	end
	species[name].on_activate(self,options.staticdata or "")
	object.mob_data={village_id=self.village_id,resident_id=self.resident_id}
	object.instance=self;return object
end
invoke_rightclick=function(instance,clicker)
	local object=instance.object
	return native_mob_rightclick(object,clicker,object.mob_name,object.mob_data)
end
invoke_deactivate=function(object)
	return native_mob_deactivate(object,object.mob_name,object.guid,false,object.mob_data)
end
package.path="./mods/freeminer/freeminer_villagers/?.lua;"..package.path
dofile("mods/freeminer/freeminer_villagers/tests/native_claim_stub.lua")
dofile("mods/freeminer/freeminer_villagers/init.lua")
assert(species["freeminer_villagers:villager"].initial_properties.automatic_face_movement_dir == 0,
	"NPC mesh should face the movement direction without a yaw offset")
for _,hook in ipairs(loaded_hooks) do hook() end
local v=freeminer_villagers
local function pos(x,y,z) return {x=x,y=y or 1,z=z or 0} end
local function rotate_local(p, rotation)
	if rotation==90 then return {x=-p.z,y=p.y,z=p.x} end
	if rotation==180 then return {x=-p.x,y=p.y,z=-p.z} end
	if rotation==270 then return {x=p.z,y=p.y,z=-p.x} end
	return p
end
for _,rotation in ipairs({0,90,180,270}) do
	local house=v.get_template_cells("starter_house",rotation)
	local room=v.get_template_cells("starter_room_extension",rotation)
	assert(house and room,"rotated house and room templates should be available")
	local door1=rotate_local({x=3,y=1,z=1},rotation)
	local door2=rotate_local({x=3,y=2,z=1},rotation)
	local room_floor=rotate_local({x=4,y=0,z=1},rotation)
	local outer_wall=rotate_local({x=7,y=1,z=1},rotation)
	local roof=rotate_local({x=5,y=3,z=1},rotation)
	assert(house[door1.x..":"..door1.y..":"..door1.z] and
		house[door2.x..":"..door2.y..":"..door2.z],
		"rotated room socket must align with both house doorway cells")
	assert(room[room_floor.x..":"..room_floor.y..":"..room_floor.z] and
		room[outer_wall.x..":"..outer_wall.y..":"..outer_wall.z] and
		room[roof.x..":"..roof.y..":"..roof.z],
		"rotated extension floor, outer wall, and roof must retain alignment")
end
local function step_furnaces()
	for timer_id,timer in pairs(furnace_timers) do
		if clock-timer.at>=3 then
			local inventory=core.get_meta(timer.pos):get_inventory()
			local source=inventory:get_stack("src",1)
			local fuel=inventory:get_stack("fuel",1)
			if source:get_name()=="farming:flour" and source:get_count()==1 and
					({["default:tree"]=true,["default:wood"]=true,["default:stick"]=true})[fuel:get_name()]
					and fuel:get_count()==1 then
				assert(inventory:is_empty("dst"))
				node(timer.pos,"default:furnace_active")
				inventory:set_stack("src",1,ItemStack(""))
				inventory:set_stack("fuel",1,ItemStack(""))
				inventory:set_stack("dst",1,ItemStack("farming:bread 1"))
				node(timer.pos,"default:furnace")
				furnace_timers[timer_id]=nil
			end
		end
	end
end
local function tick()
	clock=clock+.5
	for _,worker in ipairs(v._active_workers) do
		if worker.travel and worker.object.status=="moving" then
			worker.object.pos=copy(worker.travel.job.target);worker.object.status="arrived"
		end
	end
	for _,fn in ipairs(ticks) do fn(.5) end
	step_furnaces()
end
local function until_done(predicate,limit)
	for _=1,limit or 250 do if predicate() then return true end;tick() end
	return predicate()
end
local function item_count(name, village_id)
	local total=0
	for _,value in ipairs(assert(v.get_stockpile(village_id or "town","alice"))) do
		local stack=ItemStack(value)
		if stack:get_name()==name then total=total+stack:get_count() end
	end
	return total
end
function resident_inventory_count(name, resident_id, village_id)
	local resident=v.get(village_id or "town").residents[resident_id]
	local total=ItemStack(resident.carried or ""):get_name()==name and
		ItemStack(resident.carried or ""):get_count() or 0
	for _,value in ipairs(resident.inventory or {}) do
		local stack=ItemStack(value)
		if stack:get_name()==name then total=total+stack:get_count() end
	end
	return total
end
local function food_account(village_id)
	local food=v.get(village_id).food or {}
	return item_count("farming:bread",village_id)+(food.meals or 0)
end
assert(v.create("town",pos(10),pos(5)))
assert(v.configure_village("town","alice",nil,4))
assert(v.add_resident("town","builder",pos(3),"builder"))
assert(v.bind_stockpile("town","alice"))
local slots=meta(pos(5)).slots
slots[1],slots[2],slots[3]="default:wood 2","default:stone 16","beds:bed_bottom 1"
local builder=assert(v.spawn_resident("town","builder",pos(5)))
local project_job=assert(v.add_build_project("town","starter_room",pos(20),"alice",0))
local function built(i)
	local job
	for _,candidate in ipairs(v.get("town").jobs) do if candidate.project then job=candidate end end
	return not job or job.step>=i
end
built = until_done(function()
	local village=v.get("town")
	return village.projects["1"] and village.projects["1"].next_step==3
end)


assert(built)
assert(node(pos(20)) and node(pos(20)).name=="default:wood")
assert(node(pos(21)).name=="default:wood" and item_count("default:wood")==0)
protected[key(pos(20,2,0))]=true
clock=clock+70
local before=node(pos(20,2,0)).name
for i=1,15 do tick() end
assert(node(pos(20,2,0)).name==before and
	item_count("default:stone")+resident_inventory_count("default:stone","builder")==16,
	"blocked construction must preserve prefetched materials in stockpile or worker inventory")
protected[key(pos(20,2,0))]=nil
assert(until_done(function() return v.get("town").projects["1"].complete end,800))
assert(v.inspect_bed(v.get("town"),{bed={x=21,y=2,z=0}},"alice"))
assert(v.get("town").projects["1"].complete)
local completed_lookup = core.get_node_or_nil
core.get_node_or_nil = function(p)
	if p.x==20 and p.y==1 and p.z==0 then return nil end
	return completed_lookup(p)
end
assert(not v.repair_build("town", "1") and v.get("town").projects["1"].complete)
core.get_node_or_nil = completed_lookup
local repaired = v._load("town")
repaired.projects["1"].complete, repaired.projects["1"].next_step, repaired.projects["1"].repair = nil, 1, true
v._save(repaired)
v.plan_build("town")
assert(v.get("town").projects["1"].complete)
local shelter_wall=pos(20,2,0)
local shelter_wall_name=node(shelter_wall).name
node(shelter_wall,"air")
local alarmed_village=v._load("town")
alarmed_village.alarm={since=clock,last_seen=clock}
v._save(alarmed_village)
v.plan_build("town")
for _,job in ipairs(v.get("town").jobs) do
	assert(not (job.kind=="build" and job.project=="1"))
end
alarmed_village=v._load("town")
alarmed_village.alarm=nil
v._save(alarmed_village)
v.plan_build("town")
local repair_job
for _,job in ipairs(v.get("town").jobs) do
	if job.kind=="build" and job.project=="1" then repair_job=job;break end
end
assert(repair_job and repair_job.priority==95)
interrupted_repair=v._load("town")
interrupted_repair.projects["1"].complete=nil
interrupted_repair.projects["1"].next_step=nil
interrupted_repair.projects["1"].repair_scan=nil
interrupted_repair.projects["1"].repair=nil
v._save(interrupted_repair)
v.plan_build("town")
recovered_repair=v.get("town").projects["1"]
assert(recovered_repair.next_step==repair_job.step and recovered_repair.repair,
	"construction planner should restore a missing cursor from its queued build job")
slots[4]=repair_job.item.." 1"
assert(until_done(function()
	local repaired_project=v.get("town").projects["1"]
	return repaired_project.complete and node(shelter_wall).name==shelter_wall_name
end,800),"queued shelter repair did not restore the damaged node")
do
	local surviving=v._load("town")
	local residence=surviving.projects["1"]
	local assigned_bed={x=residence.origin.x+1,y=residence.origin.y+1,z=residence.origin.z}
	surviving.residents.builder.bed=copy(assigned_bed)
	for _,bed in pairs(surviving.beds or {}) do
		if v.near(bed.pos,assigned_bed,0.01) then bed.resident="builder" end
	end
	v._save(surviving)
	surviving=v.get("town")
	assert(node(assigned_bed).name=="beds:bed_bottom" and
		v.inspect_bed(surviving,surviving.residents.builder,"alice"),
		"fixture must give the sole survivor a real assigned bed before destruction")
	local residence=surviving.projects["1"]
	local residence_cells=v.get_template_cells(residence.template,residence.rotation,
		residence.template_definition)
	for _,cell in pairs(residence_cells) do
		node({x=residence.origin.x+cell.pos.x,y=residence.origin.y+cell.pos.y,
			z=residence.origin.z+cell.pos.z},"air")
	end
	for item,amount in pairs(v.get_template_materials(residence.template,
			residence.template_definition)) do
		local have=item_count(item)
		if have<amount then
			local placed=false
			for index=1,32 do
				local held=ItemStack(slots[index] or "")
				if held:get_name()==item then
					slots[index]=item.." "..(held:get_count()+amount-have)
					placed=true
					break
				end
			end
			if not placed then
				for index=1,32 do
					if not slots[index] or ItemStack(slots[index]):is_empty() then
						slots[index]=item.." "..(amount-have)
						placed=true
						break
					end
				end
			end
			assert(placed,"no stockpile slot for survivor house repair material "..item)
		end
	end
	v.plan_build("town")
	assert(until_done(function()
		v.plan_build("town")
		local rebuilt=v.get("town")
		return rebuilt.projects["1"].complete and
			v.inspect_bed(rebuilt,rebuilt.residents.builder,"alice")
	end,4000),"sole survivor could not rebuild the destroyed house and restore its bed")
	assert(v.get("town").residents.builder.bed.x==assigned_bed.x and
		v.get("town").residents.builder.bed.y==assigned_bed.y and
		v.get("town").residents.builder.bed.z==assigned_bed.z,
		"survivor house repair changed the resident's assigned bed")
end
-- Restart clears the lease and retains the finished project, not a stale path.
dofile("mods/freeminer/freeminer_villagers/init.lua")
v=freeminer_villagers
for _,hook in ipairs(loaded_hooks) do hook() end
assert(v.get("town").projects["1"].complete)
print("construction and restart checks passed")

-- Agriculture: independent wheat and seed drops must survive the whole cycle.
local farm_stock=pos(-5)
node(farm_stock,"freeminer_villagers:stockpile")
node({x=-5,y=0,z=1},"default:dirt")
assert(v.create("farm",pos(30),farm_stock))
assert(v.configure_village("farm","alice",nil,4))
assert(v.bind_stockpile("farm","alice"))
local soil=pos(30)
node(soil,"farming:soil_wet")
node({x=30,y=1,z=1},"default:dirt")
node({x=30,y=2,z=0},"farming:wheat_8")
local crop=pos(30,2)
assert(v.set_resource_areas("farm",{{id="field",kind="field",actor="alice",min=soil,max=soil}}))
meta(farm_stock).slots[1]="farming:seed_wheat 2"
node(pos(28,1,6),"beds:bed_bottom")
node(pos(29,1,6),"beds:bed_top")
assert(v.add_resident("farm","farmer",pos(28,1,6),"farmer"))
local farmer=assert(v.spawn_resident("farm","farmer",{x=30,y=2,z=1}))
protected[key(crop)]=true
assert(not v.queue_wheat_harvest("farm","field",soil))
protected[key(crop)]=nil
local planned_harvest, planned_harvest_id=assert(v.queue_wheat_harvest("farm","field",soil,true))
assert(planned_harvest.planned)
assert(not v.record_planned_gather_failure("farm",planned_harvest_id))
assert(not v.record_planned_gather_failure("farm",planned_harvest_id))
assert(v.record_planned_gather_failure("farm",planned_harvest_id))
assert(not v.queue_wheat_harvest("farm","field",soil,true))
-- Explicit work remains available while the planner avoids the site.
local harvest=assert(v.queue_wheat_harvest("farm","field",soil))
drops_at[key(crop)]={"farming:wheat",ItemStack("farming:seed_wheat 1 0 canonical_seed")}
local initial_digs=dug
local harvest_drop_calls=0
local original_drop_evaluation=core.get_node_drops
core.get_node_drops=function(...)
	harvest_drop_calls=harvest_drop_calls+1
	assert(harvest_drop_calls==1,"harvest preview rolled drops separately from the actual dig")
	return original_drop_evaluation(...)
end
local saved_field_areas=v.get("farm").resource_areas
local cycle_done=until_done(function()
	if node(crop).name=="farming:wheat_1" then
		return item_count("farming:wheat","farm")==1 and item_count("farming:seed_wheat","farm")==2
	end
	return false
end,400)
core.get_node_drops=original_drop_evaluation
assert(v.set_resource_areas("farm",saved_field_areas))
if not cycle_done then
	local record=v.get("farm")
	print("crop stuck",node(crop).name,item_count("farming:wheat","farm"),item_count("farming:seed_wheat","farm"),record.residents.farmer.carried)
	for _,j in ipairs(record.jobs) do print("remaining",j.id,j.kind,j.harvest_phase,j.plant_phase,j.source_guid,j.target.x,j.target.y,j.target.z,j.transfer and j.transfer.phase,"res",j.resident,"asg",j.assigned_resident,"wp",j.work_pos and j.work_pos.x,j.work_pos and j.work_pos.y,j.work_pos and j.work_pos.z,"dep",j.depends_on and table.concat(j.depends_on,","),"retry",j.dependency_retry_at,j.dependency_retry_clock) end
	print("busy",v.is_resident_busy("farm","farmer"))
	local active_job=v.get_resident_job and v.get_resident_job("farm","farmer")
	print("activejob",active_job and active_job.id,active_job and active_job.kind,active_job and active_job.target and active_job.target.x)
	local snap=v._load("farm").residents.farmer
	print("resident",snap.carried,snap.transfer and snap.transfer.phase,#(snap.inventory or {}))
	local probe_job,probe_token=v.claim("farm","farmer",30)
	print("claimprobe",probe_job and probe_job.id,probe_job and probe_job.kind,tostring(probe_token))
	if probe_job then v.release("farm","farmer",probe_job.id,probe_token) end
	local state_ok,state_probe=pcall(core.native_mob_job_claim_state,record.jobs,{},
		"farmer",snap,clock,math.floor(clock),8,nil,record,true)
	print("stateprobe",state_ok,state_ok and type(state_probe) or tostring(state_probe))
	if state_ok and type(state_probe)=="table" then
		for index,job in ipairs(record.jobs) do
			print("probejob",job.id,job.kind,"occ",state_probe.occupied[index],
				"retry",state_probe.dependencies[index].retry_ready,
				"deps",state_probe.dependencies[index].dependencies_ready,
				"cargo",state_probe.cargo[index],"res",state_probe.resident[index],
				"boot",state_probe.bootstrap[index],"tool",state_probe.tool[index])
		end
	end
	local t=farmer.instance.transfer; if t then print("resident transfer",t.kind,t.phase,t.after) end
	for _,w in ipairs(v._active_workers) do print("farmer task",w.travel and w.travel.job.id,w.travel and w.travel.job.kind,w.object.status,w.object.pos.x,w.object.pos.y,w.object.pos.z) end
end
assert(cycle_done,"wheat/seed harvest and replant did not finish")
assert(node(crop).name=="farming:wheat_1" and dug==initial_digs+1)
assert(item_count("farming:wheat","farm")==1 and item_count("farming:seed_wheat","farm")==2)
local canonical_seed_found=false
for _,value in pairs(meta(farm_stock).slots) do
	if ItemStack(value):to_string()=="farming:seed_wheat 1 0 canonical_seed" then
		canonical_seed_found=true
	end
end
assert(canonical_seed_found)

local bundle_pos=pos(55,2)
node(bundle_pos,"air")
local bundle={version=1,id="bundle_drops",residents={farmer={carried=""}},next_job=8,
	jobs={{id=7,kind="gather",harvest_phase="prepared",harvest_resident="farmer",actor="alice",
		expected={name="farming:wheat_8",param2=3},work_pos=bundle_pos,target=pos(56,2),
		area_id="field",priority=50,role="farmer"}}}
local function bundle_drop(guid,itemstring)
	local entity={name="__builtin:item",itemstring=itemstring}
	return {get_guid=function() return guid end,get_luaentity=function() return entity end}
end
local bundle_sources={bundle_drop("bundle_grain","farming:wheat 2"),
	bundle_drop("bundle_seed","farming:seed_wheat 1 0 canonical_seed")}
local saved_load,saved_lease,saved_objects=v._load,v.has_job_lease,core.get_objects_inside_radius
v._load=function(id) assert(id=="bundle_drops") return bundle end
v.has_job_lease=function(id,resident,job_id,token)
	return id=="bundle_drops" and resident=="farmer" and job_id==7 and token==42
end
core.get_objects_inside_radius=function() return bundle_sources end
local dispersed,reason=v.disperse_harvest("bundle_drops","farmer",{job_id=7,token=42},{},
	{"farming:wheat",ItemStack("farming:wheat 1"),ItemStack("farming:seed_wheat 1 0 canonical_seed")},{})
v._load,v.has_job_lease,core.get_objects_inside_radius=saved_load,saved_lease,saved_objects
assert(dispersed,reason)
assert(#bundle.jobs==2)
assert(bundle.jobs[1].source_guid=="bundle_grain" and bundle.jobs[1].drop_name=="farming:wheat")
assert(bundle.jobs[2].source_guid=="bundle_seed" and bundle.jobs[2].drop_name=="farming:seed_wheat")
assert(bundle_sources[2]:get_luaentity().itemstring=="farming:seed_wheat 1 0 canonical_seed")
records["village:bundle_drops"]=nil

-- Managed harvests can journal real game drops straight into the worker's
-- eight cargo slots, avoiding transient item entities during worker updates.
do
local direct_pos=pos(57,2)
node(direct_pos,"air")
local direct={version=1,id="direct_harvest",residents={farmer={carried="",inventory={}}},
	next_job=8,jobs={{id=7,kind="gather",harvest_phase="prepared",
		harvest_resident="farmer",resident="farmer",actor="alice",
		expected={name="farming:wheat_8",param2=3},work_pos=direct_pos,
		target=pos(58,2),area_id="field",priority=50,role="farmer"}}}
local direct_load,direct_lease,direct_save,direct_delivery=v._load,
	v.has_job_lease,v._save,v.queue_delivery
v._load=function(id) assert(id=="direct_harvest");return direct end
v.has_job_lease=function(id,resident,job_id,token)
	return id=="direct_harvest" and resident=="farmer" and job_id==7 and token==42
end
v._save=function() return true end
v.queue_delivery=nil
local direct_ok,direct_reason=v.disperse_harvest("direct_harvest","farmer",
	{job_id=7,token=42},{},{"farming:wheat 2",
	"farming:seed_wheat 1 0 canonical_seed"},{},false,true)
v._load,v.has_job_lease,v._save,v.queue_delivery=
	direct_load,direct_lease,direct_save,direct_delivery
assert(direct_ok,direct_reason)
assert(#direct.jobs==0 and #direct.residents.farmer.inventory==2 and
		direct.residents.farmer.inventory[1]=="farming:wheat 2" and
		direct.residents.farmer.inventory[2]=="farming:seed_wheat 1 0 canonical_seed")
end

-- A tree belongs to one reservation even when it has multiple cut cells.
meta(farm_stock).slots[2]="default:sapling 2"
node({x=40,y=1,z=0},"default:dirt")
node(pos(40,2),"default:tree")
node({x=41,y=1,z=0},"default:dirt")
node(pos(44,2),"default:tree")
node({x=44,y=1,z=0},"default:dirt")
assert(v.set_resource_areas("farm",{{id="woodlot",kind="wood",actor="alice",
	min=pos(39,2),max=pos(47,3)}}))
for _,base_x in ipairs({40,44,47}) do
	for _,z in ipairs({-1,1}) do node({x=base_x,y=1,z=z},"default:dirt") end
	node({x=base_x+1,y=1,z=0},"default:dirt")
end
local tree1=assert(v.queue_tree("farm","woodlot",pos(40,2)))
assert(not v.queue_tree("farm","woodlot",pos(40,2)))
local tree_records=v.get("farm").jobs
local tree_reservation
for _,entry in ipairs(tree_records) do
	if entry.id==tree1 then tree_reservation=entry.sapling_reservation end
end
assert(tree_reservation and tree_reservation.index==2 and tree_reservation.count==1)
local stockpile_definition=core.registered_nodes["freeminer_villagers:stockpile"]
local lumber_player={is_player=function() return true end,
	get_player_name=function() return "alice" end}
assert(stockpile_definition.allow_metadata_inventory_take(farm_stock,"main",2,
	ItemStack("default:sapling 2"),lumber_player)==0)
invoke_deactivate(farmer)
ticks,loaded_hooks={},{}
dofile("mods/freeminer/freeminer_villagers/init.lua")
v=freeminer_villagers
for _,hook in ipairs(loaded_hooks) do hook() end
farmer=core.add_native_mob({x=30,y=2,z=1},"freeminer_villagers:villager",
	{staticdata=core.serialize({version=1,village="farm",resident="farmer"})})
stockpile_definition=core.registered_nodes["freeminer_villagers:stockpile"]
assert(v.get_stockpile_slot_locks("farm","alice")[2])
assert(stockpile_definition.allow_metadata_inventory_take(farm_stock,"main",2,
	ItemStack("default:sapling 2"),lumber_player)==0)
local tree2=assert(v.queue_tree("farm","woodlot",pos(44,2)))
assert(not v.find_unreserved_stockpile_slot("farm","alice","default:sapling"))
assert(stockpile_definition.allow_metadata_inventory_take(farm_stock,"main",2,
	ItemStack("default:sapling 2"),lumber_player)==0)
local job,token=v.claim("farm","farmer",30,function(entry) return entry.id==tree1 end)
assert(job and token)
assert(v.release("farm","farmer",tree1,token))
local other,other_token=v.claim("farm","farmer",30,function(entry) return entry.id==tree2 end)
assert(other and other_token and not v.has_job_lease("farm","farmer",tree1,token))
assert(v.release("farm","farmer",tree2,other_token))
local tree_cleanup=v._load("farm")
for index=#tree_cleanup.jobs,1,-1 do
	local entry=tree_cleanup.jobs[index]
	if entry.id==tree1 or entry.id==tree2 then table.remove(tree_cleanup.jobs,index) end
end
v._save(tree_cleanup)
node(pos(47,2),"default:tree")
node({x=47,y=1,z=0},"default:dirt")
protected[key(pos(47,2))]=true
assert(not v.queue_tree("farm","woodlot",pos(47,2)))
protected[key(pos(44,2))]=nil
print("agriculture and resource reservation checks passed")

-- A normal registered recipe commits source changes and portable output once.
meta(farm_stock).slots[4]="farming:wheat 4"
local flour_recipe=assert(v.find_processing_recipe("farming:wheat","farming:flour",4))
assert(flour_recipe.output=="farming:flour 1")
local planks_recipe=assert(v.find_processing_recipe("default:tree","default:wood",1))
assert(planks_recipe.output=="default:wood 4")
local craft_probe=core.get_craft_result
core.get_craft_result=function() return {item=ItemStack("default:wood 4")},{items={ItemStack("default:tree")}} end
assert(not v.find_processing_recipe("default:tree","default:wood",1))
core.get_craft_result=craft_probe
assert(not v.queue_processing("farm","alice",{input="farming:flour",count="one",output="farming:bread 1"}))
assert(not v.find_processing_recipe("farming:flour","farming:bread",1))
assert(v.queue_processing("farm","alice",flour_recipe))
local processing_done=until_done(function()
	for _,job in ipairs(v.get("farm").jobs) do if job.kind=="process" or job.kind=="deliver" then return false end end
	return item_count("farming:flour","farm")==1
end,200)
if not processing_done then
	local record=v.get("farm")
	print("processing inventory",item_count("farming:flour","farm"),item_count("farming:wheat","farm"),record.residents.farmer.carried)
	for _,j in ipairs(record.jobs) do print("processing state",j.id,j.kind,j.processing_phase,j.processed,j.input_count,j.slots and "has slots",j.target and j.target.x) end
end
assert(processing_done)
assert(item_count("farming:wheat","farm")==0 and item_count("farming:seed_wheat","farm")==2)
for _,job in ipairs(v.get("farm").jobs) do assert(job.kind~="process") end
local saved_slots=copy(meta(farm_stock).slots)
for i=1,32 do meta(farm_stock).slots[i]=nil end
meta(farm_stock).slots[1]="default:tree 1"
local recovery_id=assert(v.queue_processing("farm","alice",planks_recipe))
local recovery=serialized[records["village:farm"]]
for _,job in ipairs(recovery.jobs) do
	if job.id==recovery_id then
		job.processing_phase="committed"
		job.slots={[1]={before="default:tree 1",after=""}}
		job.output_slot={index=2,before="",after="default:wood 4"}
	end
end
meta(farm_stock).slots[1]=""
meta(farm_stock).slots[2]="default:wood 4"
protected[key(farm_stock)]=true
for _=1,15 do tick() end
assert(meta(farm_stock).slots[2]=="default:wood 4")
assert(v.get("farm").residents.farmer.carried=="")
protected[key(farm_stock)]=nil
assert(until_done(function()
	for _,job in ipairs(v.get("farm").jobs) do if job.id==recovery_id or job.kind=="deliver" then return false end end
	return item_count("default:wood","farm")==4
end,200))
for i=1,32 do meta(farm_stock).slots[i]="default:stone 99" end
meta(farm_stock).slots[1]="default:tree 1"
assert(v.queue_processing("farm","alice",planks_recipe))
assert(until_done(function()
	for _,job in ipairs(v.get("farm").jobs) do if job.kind=="process" or job.kind=="deliver" then return false end end
	return item_count("default:wood","farm")==4
end,200))
for i=1,32 do meta(farm_stock).slots[i]=saved_slots[i] end
-- Cooking uses an empty real stove, one available fuel item and the native timer.
local initial_food_account=food_account("farm")
for i=1,32 do meta(farm_stock).slots[i]=nil end
meta(farm_stock).slots[1]="farming:flour 1"
meta(farm_stock).slots[2]="default:stick 2"
meta(farm_stock).slots[3]="farming:wheat 4"
meta(farm_stock).slots[4]="farming:seed_wheat 2"
local furnace=pos(-4)
for x=-4,-3 do for z=-1,1 do node({x=x,y=0,z=z},"default:dirt") end end
node(furnace,"default:furnace")
assert(v.set_default_furnace("farm",furnace,"alice"))
local visit=assert(v.enqueue("farm","visit",pos(3),10,"farmer"))
local visit_job,visit_token=v.claim("farm","farmer",30,function(entry) return entry.id==visit end)
assert(visit_job and visit_token)
assert(v.reserve_stockpile("farm","farmer",visit,visit_token,"alice",{["default:stick"]=1}))
assert(not v.find_default_cooking_inputs("farm"))
assert(v.complete("farm","farmer",visit,visit_token))
local food_plan=assert(v.find_default_cooking_inputs("farm"))
assert(food_plan.fuel_name=="default:stick" and food_plan.output=="farming:bread 1")
assert(v.plan_default_food("farm"))
local cooking_id
for _,entry in ipairs(v.get("farm").jobs) do if entry.kind=="cook" then cooking_id=entry.id end end
assert(cooking_id and not v.queue_default_cooking("farm"))
assert(not v.set_default_furnace("farm",nil,"alice"))
protected[key(furnace)]=true
for _=1,4 do tick() end
assert(item_count("farming:flour","farm")==1 and item_count("default:stick","farm")==2)
protected[key(furnace)]=nil
local cooked=until_done(function()
	for _,entry in ipairs(v.get("farm").jobs) do
		if entry.kind=="cook" or entry.kind=="deliver" or entry.kind=="process" then return false end
	end
	return food_account("farm")==initial_food_account+2 and item_count("farming:flour","farm")==0 and
		item_count("farming:wheat","farm")==0 and item_count("default:stick","farm")==0
end,200)
if not cooked then
	for _,entry in ipairs(v.get("farm").jobs) do
		print("cooking state",entry.id,entry.kind,entry.phase,entry.processing_phase,
			entry.pending and entry.pending.list)
	end
	print("flour, fuel, bread",item_count("farming:flour","farm"),
		item_count("default:stick","farm"),item_count("farming:bread","farm"))
end
assert(cooked)
assert(item_count("farming:wheat","farm")==0 and item_count("farming:flour","farm")==0)
assert(item_count("default:stick","farm")==0 and item_count("farming:seed_wheat","farm")==2)
local stove_inventory=meta(furnace):get_inventory()
assert(stove_inventory:is_empty("src") and stove_inventory:is_empty("fuel") and
	stove_inventory:is_empty("dst"))
print("furnace and fuel conservation checks passed")

-- A saved output collection survives only from an exact complete furnace state.
for _,item in ipairs({"farming:flour 1","default:stick 1"}) do
	local free_slot
	for index=1,32 do
		if ItemStack(meta(farm_stock).slots[index] or ""):is_empty() then free_slot=index;break end
	end
	assert(free_slot);meta(farm_stock).slots[free_slot]=item
end
local recovery_food_account=food_account("farm")
assert(recovery_food_account==initial_food_account+2)
local recovery_cook=assert(v.queue_default_cooking("farm"))
for _,name in ipairs({"farming:flour","default:stick"}) do
	local removed=false
	for index,value in pairs(meta(farm_stock).slots) do
		local stack=ItemStack(value)
		if stack:get_name()==name and stack:get_count()>0 then
			stack:take_item(1);meta(farm_stock).slots[index]=stack:to_string();removed=true;break
		end
	end
	assert(removed)
end
local snapshot=v._load("farm")
for _,entry in ipairs(snapshot.jobs) do
	if entry.id==recovery_cook then
		entry.resident="farmer";entry.phase="cooking";entry.input_item="farming:flour 1"
		entry.fuel_item="default:stick 1"
		entry.pending={list="dst",before="farming:bread 1",after="",carry_before="",
			carry_after="farming:bread 1",expected={src={""},fuel={""},
				dst={"farming:bread 1","","",""}}}
	end
end
v._save(snapshot)
stove_inventory:set_stack("dst",1,ItemStack("farming:bread 1"))
protected[key(furnace)]=true
for _=1,4 do tick() end
assert(stove_inventory:get_stack("dst",1):to_string()=="farming:bread 1")
assert((v.get("farm").residents.farmer.carried or "")=="")
protected[key(furnace)]=nil
stove_inventory:set_stack("dst",2,ItemStack("farming:bread 1"))
for _=1,4 do tick() end
assert(stove_inventory:get_stack("dst",1):to_string()=="farming:bread 1")
assert((v.get("farm").residents.farmer.carried or "")=="")
stove_inventory:set_stack("dst",2,ItemStack(""))
local recovered=until_done(function()
	for _,entry in ipairs(v.get("farm").jobs) do
		if entry.kind=="cook" or entry.kind=="deliver" then return false end
	end
	return food_account("farm")==recovery_food_account+1
end,100)
if not recovered then
	for _,entry in ipairs(v.get("farm").jobs) do
		if entry.kind=="cook" or entry.kind=="deliver" then
			print("recovery job",entry.id,entry.kind,entry.phase,entry.resident,
				entry.pending and entry.pending.list,entry.pending and entry.pending.carry_after,
				entry.pending and entry.pending.expected and entry.pending.expected.src[1],
				entry.pending and entry.pending.expected and entry.pending.expected.fuel[1])
		end
	end
	local carried=v.get("farm").residents.farmer
	print("recovery carry",carried.carried,carried.transfer and carried.transfer.phase)
	for index=1,4 do
		print("recovery output",index,stove_inventory:get_stack("dst",index):to_string())
	end
	print("recovery bread in stock",item_count("farming:bread","farm"))
	print("recovery household meals",v.get("farm").food and v.get("farm").food.meals or 0)
end
assert(recovered)
assert(item_count("farming:flour","farm")==0 and item_count("default:stick","farm")==0)
assert(stove_inventory:is_empty("src") and stove_inventory:is_empty("fuel") and
	stove_inventory:is_empty("dst"))
assert(food_account("farm")==recovery_food_account+1)
print("interrupted furnace output and conflict checks passed")
-- Unspent fuel from the furnace heat bank is a separate physical return job.
meta(farm_stock).slots[29]="default:stick 1"
meta(farm_stock).slots[29]=""
stove_inventory:set_stack("fuel",1,ItemStack("default:stick 1"))
local completed_fuel_job={kind="cook",work_pos=copy(furnace),actor="alice",cook_time=3,
	return_fuel="default:stick 1",return_fuel_state={src={""},fuel={"default:stick 1"},
		dst={"","","",""}}}
assert(v._on_village_job_completed(v.get("farm"),completed_fuel_job,"farmer"))
assert(not v.set_default_furnace("farm",nil,"alice"))
protected[key(furnace)]=true
for _=1,4 do tick() end
assert(stove_inventory:get_stack("fuel",1):to_string()=="default:stick 1")
protected[key(furnace)]=nil
local fuel_returned=until_done(function()
	for _,entry in ipairs(v.get("farm").jobs) do
		if entry.kind=="return_fuel" or entry.kind=="deliver" then return false end
	end
	return item_count("default:stick","farm")==1
end,100)
if not fuel_returned then
	for _,entry in ipairs(v.get("farm").jobs) do
		if entry.kind=="return_fuel" or entry.kind=="deliver" then
			print("fuel return state",entry.id,entry.kind,entry.phase,entry.resident,
				entry.pending and entry.pending.list,entry.pending and entry.pending.carry_before)
			print("fuel return expectation",entry.item,entry.expected and entry.expected.fuel[1],
				entry.expected and entry.expected.src[1],entry.expected and entry.expected.dst[1],
			entry.target and entry.target.x,entry.target and entry.target.y,entry.target and entry.target.z)
		end
	end
	local state=v.get("farm").residents.farmer
	print("fuel return eligibility",v.has_job_handler("return_fuel"),v.is_resident_busy("farm","farmer"))
	for _,worker in ipairs(v._active_workers) do
		print("fuel return worker",worker.object.pos.x,worker.object.pos.y,worker.object.pos.z,
			worker.object.status,worker.travel and worker.travel.job.kind)
	end
	local return_site,return_error=v.get_default_furnace("farm")
	print("fuel return site",return_error,return_site and return_site.standing.x,
		return_site and return_site.standing.y,return_site and return_site.standing.z)
	print("fuel carry",state.carried,state.transfer and state.transfer.phase,
		"fuel stock",item_count("default:stick","farm"),"in stove",
		stove_inventory:get_stack("fuel",1):to_string())
end
assert(fuel_returned)
assert(item_count("default:stick","farm")==1 and stove_inventory:get_stack("fuel",1):is_empty())
assert(v.set_default_furnace("farm",nil,"alice"))
assert(v.set_default_furnace("farm",furnace,"alice"))
print("fuel return job checks passed")

-- Healthy reserves and a usable vacant bed admit one resident, not two.
meta(farm_stock).slots[6]="farming:bread 20"
local growth=v.get("farm")
growth.beds={spare={pos={x=21,y=2,z=0},usable=true},spare2={pos={x=26,y=2,z=0},usable=true}}
growth.food={healthy_checks=3};growth.food_checked_at=clock
v._save(growth)
node({x=26,y=2,z=0},"beds:bed_bottom")
local arrival=assert(v.recruit_resident("farm","spare"))
local assert_bed_owner=false
for _,bed in pairs(v.get("farm").beds) do if bed.resident==arrival.instance.resident_id then assert_bed_owner=true end end
assert(assert_bed_owner)
assert(v.configure_village("farm","alice",nil,2))
assert(not v.recruit_resident("farm","spare2"))
assert(not v.recruit_resident("farm","spare"))
print("processing and recruitment checks passed")

-- Conversations and a single inventory-backed offer are bound to the active NPC.
core.registered_items["example:stone"]={type="node"}
core.registered_items["farming:bread"]={type="craftitem"}
core.registered_items["farming:hoe_wood"]={type="tool",on_use=function() end}
local dialog_stock=pos(-5,1,-5)
node(dialog_stock,"freeminer_villagers:stockpile")
assert(v.create("dialog",dialog_stock,dialog_stock))
assert(v.configure_village("dialog","alice",nil,4))
assert(v.add_resident("dialog","guard",pos(3),"guard"))
assert(v.add_resident("dialog","farmer",pos(5),"farmer"))
assert(v.bind_stockpile("dialog","alice"))
local guard=assert(v.spawn_resident("dialog","guard",dialog_stock))
function guard:get_inventory() return nil end
local alice=make_player("alice")
local bob=make_player("bob")
alice.pos=copy(dialog_stock);bob.pos=copy(dialog_stock)
local definition=species["freeminer_villagers:villager"]
local dialog_job=assert(v.enqueue("dialog","visit",pos(2),40,"farmer"))
;(function(record)
		for _,entry in ipairs(record.jobs) do
			if entry.id==dialog_job then entry.assigned_resident="guard" end
		end
		assert(v._save(record))
	end)(v.get("dialog"))
assert(v.claim("dialog","farmer",30)==nil,
	"resident-bound work must not move to another resident after lease recovery")
local held, held_token=v.claim("dialog","guard",30)
assert(held and held.id==dialog_job)
assert(invoke_rightclick(guard.instance,alice))
assert(forms.alice.form:find("Hello alice",1,true))
assert(forms.alice.form:find("visit",1,true))
assert(v.complete("dialog","guard",dialog_job,held_token))
assert(invoke_rightclick(guard.instance,alice))
assert(forms.alice.form:find("ready to help",1,true))
assert(#v.get("dialog").residents.guard.visits==1)
assert(invoke_rightclick(guard.instance,alice))
assert(v.set_village_request("dialog","alice","example:stone",1,"farming:bread 1"))
assert(invoke_rightclick(guard.instance,alice))
local stale_form=forms.alice.name
assert(invoke_rightclick(guard.instance,bob))
local bob_form=forms.bob.name
assert(forms.bob.form:find("Deliver 1",1,true))
alice.wield="example:stone 2";bob.wield="example:stone 2"
local bob_before=bob.wield
assert(field_receiver(alice,stale_form,{deliver=true}))
assert(alice.wield=="example:stone 2" and v.get("dialog").request.contributed==0)
meta(dialog_stock).slots[1]=nil
meta(dialog_stock).slots[2]=nil
assert(field_receiver(bob,bob_form,{directions=true}))
assert(field_receiver(bob,bob_form,{deliver=true}))
assert(bob.wield==bob_before and v.get("dialog").request.contributed==0)
meta(dialog_stock).slots[3]="farming:bread 1"
assert(invoke_rightclick(guard.instance,bob))
bob_form=forms.bob.name
assert(field_receiver(bob,bob_form,{deliver=true}))
assert(bob.wield=="example:stone 1" and bob.slots[2]=="farming:bread 1")
assert(ItemStack(assert(v.get_stockpile("dialog","alice"))[1]):get_name()=="example:stone")
assert(v.get("dialog").request.contributed==1)
assert(not field_receiver(bob,bob_form,{deliver=true}))
-- Walking away invalidates subsequent field submissions before mutation.
assert(invoke_rightclick(guard.instance,alice))
local far_form=forms.alice.name
alice.pos={x=90,y=1,z=0}
tick()
tick()
assert(not forms.alice)
assert(not field_receiver(alice,far_form,{deliver=true}))
print("conversation and offer checks passed")

local function worker_for(village_id,resident_id)
	for _,worker in ipairs(v._active_workers) do
		if worker.village==village_id and worker.resident==resident_id then return worker end
	end
end
local wolf={guid="wolf-1",mob_name="freeminer:wolf",pos={x=dialog_stock.x+1,y=dialog_stock.y,z=dialog_stock.z},punches=0}
function wolf:get_guid() return self.guid end;function wolf:get_pos() return self.pos end
function wolf:get_luaentity() return nil end;function wolf:is_player() return false end
function wolf:punch(puncher,_,tools,direction)
	assert(puncher==guard and tools.damage_groups.fleshy==4 and direction.x>0)
	self.punches=self.punches+1
end
objects[#objects+1]=wolf
local tame={get_guid=function() return "pet" end,get_pos=function() return wolf.pos end,
	get_luaentity=function() return {groups={monster=1},owner="alice"} end,is_player=function() return false end}
assert(not v.is_defense_threat(v.get("dialog"),tame))
local guard_worker=assert(worker_for("dialog","guard"))
assert(v.raise_village_alarm("dialog",wolf))
assert(not invoke_rightclick(guard.instance,bob))
bob.pos=copy(dialog_stock)
assert(v.step_defense(guard_worker))
assert(wolf.punches==1)
assert(v.step_defense(guard_worker) and wolf.punches==1)
clock=clock+2
assert(v.step_defense(guard_worker) and wolf.punches==2)
guard.hp=4
assert(v.step_defense(guard_worker) and wolf.punches==2)
assert(guard.goal.x==dialog_stock.x and guard.goal.y==dialog_stock.y)
guard.hp=20
assert(v.add_resident("dialog","civilian",pos(4),"farmer"))
local civilian=assert(v.spawn_resident("dialog","civilian",dialog_stock))
local near_shelter=pos(-5,1,-4)
local far_shelter=pos(-3,1,-5)
node(near_shelter,"beds:bed_bottom")
node({x=-4,y=1,z=-4},"beds:bed_top")
node(far_shelter,"beds:bed_bottom")
node({x=-2,y=1,z=-5},"beds:bed_top")
local dialog_village=v.get("dialog")
dialog_village.beds={near={pos=near_shelter,usable=true,resident="guard"},
	far={pos=far_shelter,usable=true,resident="other"}}
v._save(dialog_village)
blocked_paths[key({x=-5,y=1.9,z=-4})]=true
assert(v.enqueue("dialog","visit",pos(-4,1,-5),50,"farmer"))
assert(v.start_resident_travel("dialog","civilian",30,1))
local civilian_worker=assert(worker_for("dialog","civilian"))
assert(v.step_defense(civilian_worker))
assert(civilian.goal.x==far_shelter.x and civilian.goal.z==far_shelter.z)
assert(not civilian_worker.travel)
assert(#v.get("dialog").jobs==1)
blocked_paths[key({x=-5,y=1.9,z=-4})]=nil
blocked_paths[key({x=-3,y=1.9,z=-5})]=true
clock=clock+1.1
assert(v.step_defense(civilian_worker))
assert(civilian.goal.x==near_shelter.x and civilian.goal.z==near_shelter.z)
wolf.pos={x=120,y=1,z=0}
clock=clock+20
assert(not v.step_defense(guard_worker))
assert(not v.step_defense(civilian_worker))
assert(civilian_worker.defense_shelter==nil)
v._step_worker(civilian_worker)
assert(civilian.status=="moving" and #v.get("dialog").jobs==1)
blocked_paths={}
wolf.pos={x=dialog_stock.x+1,y=dialog_stock.y,z=dialog_stock.z}
assert(v.raise_village_alarm("dialog",wolf))
assert(v.step_defense(civilian_worker))
assert(civilian.goal.x==near_shelter.x and civilian.goal.z==near_shelter.z)
wolf.pos={x=120,y=1,z=0}
clock=clock+20
assert(not v.step_defense(guard_worker))
assert(not v.step_defense(civilian_worker))
print("alarm, guard and interruption checks passed")

-- A compact, managed tree is cut, delivered, and actually replanted.
local tree_base=pos(50,2)
for _,z in ipairs({-1,0,1}) do node({x=50,y=1,z=z},"default:dirt") end
node({x=51,y=1,z=0},"default:dirt")
node(tree_base,"default:tree")
assert(v.set_resource_areas("farm",{{id="woodlot",kind="wood",actor="alice",
	min=pos(49,2),max=pos(51,3)}}))
meta(farm_stock).slots[2]="default:sapling 2"
local wood_before=item_count("default:wood","farm")
do
	local first_tree_job=assert(v.queue_tree("farm","woodlot",tree_base))
	local first_tree_cut
	for _,job in ipairs(v.get("farm").jobs) do
		if job.id==first_tree_job then first_tree_cut=job;break end
	end
	assert(first_tree_cut and first_tree_cut.work_pos.x==tree_base.x and
		first_tree_cut.work_pos.y==tree_base.y and first_tree_cut.work_pos.z==tree_base.z,
		"managed lumber should start at the accessible lowest trunk cell")
end
assert(until_done(function()
	return node(tree_base).name == "default:sapling" and
		item_count("default:wood","farm") >= wood_before + 4
end,300))
assert(item_count("default:sapling","farm")==1)
local tall_base=pos(55,2)
for _,offset in ipairs({{-1,0},{1,0},{0,-1},{0,1},{0,0}}) do
	node({x=55+offset[1],y=1,z=offset[2]},"default:dirt")
end
for y=2,5 do node(pos(55,y),"default:tree") end
assert(v.set_resource_areas("farm",{{id="woodlot",kind="wood",actor="alice",
	min=pos(54,2,-1),max=pos(56,5,1)}}))
meta(farm_stock).slots[2]="default:sapling 2"
assert(v.queue_tree("farm","woodlot",tall_base))
wood_before=item_count("default:wood","farm")
do
local timber_before=item_count("default:tree","farm")
assert(until_done(function()
	return node(tall_base).name=="default:sapling" and
			 node(pos(55,3)).name=="air" and node(pos(55,4)).name=="air" and
			 node(pos(55,5)).name=="air" and
			 item_count("default:wood","farm") +
			 4 * (item_count("default:tree","farm") - timber_before) >= wood_before + 16
end,900))
end
print("complete timber cycle checks passed")

-- A blocked replant with its reserved sapling in hand survives a full mod reload.
local recovery_base=pos(60,2)
node({x=60,y=1,z=0},"default:dirt")
node({x=59,y=1,z=0},"default:dirt")
node(recovery_base,"default:tree")
assert(v.set_resource_areas("farm",{{id="woodlot",kind="wood",actor="alice",
	min=pos(59,2),max=pos(61,3)}}))
meta(farm_stock).slots[2]="default:sapling 2"
local original_disperse=v.disperse_harvest
local replant_queued=false
v.disperse_harvest=function(...)
	local result,reason=original_disperse(...)
	if result then
		for _,successor in ipairs(select(6,...)) do
			if successor.kind=="replant" then replant_queued=true end
		end
	end
	return result,reason
end
local recovery_job,recovery_error=v.queue_tree("farm","woodlot",recovery_base)
assert(recovery_job,recovery_error)
assert(until_done(function()
	if not replant_queued or node(recovery_base).name~="air" then return false end
	for _,job in ipairs(v.get("farm").jobs) do
		if job.kind=="replant" and job.work_pos.x==recovery_base.x then return true end
	end
	return false
end,600))
v.disperse_harvest=original_disperse
local original_placement=v.place_village_node
v.place_village_node=function(stack,user,pointed,param2,actor)
	if pointed and pointed.above and pointed.above.x==recovery_base.x and
			pointed.above.y==recovery_base.y and pointed.above.z==recovery_base.z then
		-- The site becomes protected at the placement boundary. This preserves
		-- the in-hand seed so restart recovery can be tested deterministically.
		protected[key(recovery_base)]=true
		return stack
	end
	return original_placement(stack,user,pointed,param2,actor)
end
tree_done=until_done(function()
	if not protected[key(recovery_base)] then return false end
	local village=v.get("farm")
	for _,job in ipairs(village.jobs) do
		if job.kind=="replant" and job.work_pos.x==recovery_base.x and job.resident then
			local resident=village.residents[job.resident]
			if resident and ItemStack(resident.carried or ""):get_name()=="default:sapling" then
				return true
			end
		end
	end
	return false
	end,1200)
assert(tree_done,"lumberjack did not reserve the replacement sapling")
v.place_village_node=original_placement
tick()
local blocked_replant
for _,job in ipairs(v.get("farm").jobs) do
	if job.kind=="replant" and job.work_pos.x==recovery_base.x then blocked_replant=job end
end
assert(blocked_replant and blocked_replant.seed_before and
	ItemStack(v.get("farm").residents[blocked_replant.resident].carried):get_name()=="default:sapling")
local saved_replant=core.deserialize(records["village:farm"])
local saved_replant_found=false
for _,job in ipairs(saved_replant.jobs) do
	if job.kind=="replant" and job.work_pos.x==recovery_base.x and job.seed_before then
		saved_replant_found=true
	end
end
assert(saved_replant_found,"blocked replant and reserved sapling were not persisted")

for _,worker in ipairs(v._active_workers) do
	if worker.village=="farm" and worker.resident==blocked_replant.resident then
		invoke_deactivate(worker.object)
	end
end
ticks,loaded_hooks={},{}
dofile("mods/freeminer/freeminer_villagers/init.lua")
v=freeminer_villagers
for _,hook in ipairs(loaded_hooks) do hook() end
farmer=core.add_native_mob({x=30,y=2,z=1},"freeminer_villagers:villager",
	{staticdata=core.serialize({version=1,village="farm",
		resident=blocked_replant.resident})})
protected[key(recovery_base)]=nil
assert(until_done(function()
	if node(recovery_base).name~="default:sapling" then return false end
	for _,job in ipairs(v.get("farm").jobs) do
		if job.kind=="replant" and job.work_pos.x==recovery_base.x then return false end
	end
	return true
end,600),"persisted replant did not resume after reload")
print("blocked timber replant restart checks passed")

-- Plot admission is bounded and requires both real food and all materials.
assert(not v.plan_plot("dialog","starter_room"))
for x=-12,2 do for z=-12,-2 do node({x=x,y=0,z=z},"default:dirt") end end
for x=-5,-2 do node({x=x,y=1,z=-9},"default:gravel") end
node({x=2,y=1,z=-4},"default:gravel")
assert(v.set_resource_areas("dialog",{{id="road",kind="road",actor="alice",
	min={x=-5,y=2,z=-9},max={x=-2,y=2,z=-9}},
	{id="road_side",kind="road",actor="alice",
	min={x=2,y=2,z=-4},max={x=2,y=2,z=-4}}}))
meta(dialog_stock).slots[4]="default:wood 2"
meta(dialog_stock).slots[5]="default:stone 4"
meta(dialog_stock).slots[6]="beds:bed_bottom 1"
meta(dialog_stock).slots[7]="farming:bread 12"
local plan=v.get("dialog")
plan.food={healthy_checks=3};plan.food_checked_at=clock
v._save(plan)
for _,object in ipairs(objects) do
	if object.mob_name=="freeminer_villagers:villager" then
		object._plot_probe_original_pos=copy(object.pos)
		object.pos={x=10000,y=2,z=10000}
		object.goal=nil
		object.status="idle"
	end
end
local plot_job,plot_origin=v.plan_plot("dialog","starter_room")
assert(plot_job and plot_origin, tostring(plot_origin))
assert(v.get("dialog").plot_cursor==2)
for _,object in ipairs(objects) do
	if object._plot_probe_original_pos then
		object.pos=object._plot_probe_original_pos
		object._plot_probe_original_pos=nil
	end
end
print("bounded plot admission checks passed")

-- An unreachable flat plot can reserve a straight, supported road link before
-- the house project starts.
for x=0,4 do node({x=x,y=0,z=0},"default:dirt") end
node({x=0,y=1,z=0},"default:gravel")
assert(v.set_resource_areas("dialog",{{id="starter_road",kind="road",actor="alice",
	min={x=0,y=2,z=0},max={x=0,y=2,z=0}}}))
meta(dialog_stock).slots[8]=""
do
	local missing_link,missing_link_reason=v.start_house_road_link("dialog","starter_room",
		{x=4,y=1,z=-1},"alice")
	assert(not missing_link and missing_link_reason==
		"insufficient gravel or matching stairs for road link")
	assert((v.get("dialog").stock_targets["default:gravel"].base or 0)>=3,
		"road link shortage should request gravel through the village stock target")
end
meta(dialog_stock).slots[8]="default:gravel 4"
local link_job=assert(v.start_house_road_link("dialog","starter_room",
	{x=4,y=1,z=-1},"alice"))
local link_plan=v.get("dialog").pending_house_plot
assert(link_plan and link_plan.project_id=="2" and #link_plan.cells==3)
assert(link_plan.cells[1].x==1 and link_plan.cells[3].x==3 and
	link_plan.cells[1].y==1 and link_plan.area.kind=="road")
assert(link_plan.area.min.y==1 and link_plan.area.max.y==2,
	"completed road area must include surface and safe standing height")
assert(v.get("dialog").projects[link_plan.project_id].template=="house_road_link_3_0")
print("flat house road-link reservation checks passed")

-- Finishing site clearance must replace its projectless reservation with an
-- access-road project before releasing the grading area.
do
	local village_id="grade_handoff"
	local stock=pos(105,1,100)
	local origin=pos(114,1,99)
	node(stock,"freeminer_villagers:stockpile")
	for x=110,114 do node(pos(x,0,100),"default:dirt") end
	node(pos(110,1,100),"default:gravel")
	assert(v.create(village_id,pos(100,1,100),stock))
	assert(v.configure_village(village_id,"alice",nil,2))
	assert(v.bind_stockpile(village_id,"alice"))
	meta(stock).slots[1]="default:cobble 4"
	local road_area={id="handoff_road",kind="road",actor="alice",
		min=pos(110,2,100),max=pos(110,2,100)}
	local grade_area={id="handoff_grade",kind="grade",actor="alice",
		min=pos(113,1,100),max=pos(113,1,100)}
	local areas={road_area,grade_area}
	assert(v.set_resource_areas(village_id,areas))
	local record=v._load(village_id)
	record.pending_house_plot={template="starter_room",origin=origin,
		actor="alice",clearance_ready=true}
	record.grade_plan={id="handoff_grade",template="starter_room",
		origin=origin,actor="alice",cuts={},fills={},phase="finish",
		area=grade_area,fill_template="grade_fill"}
	assert(v._save(record))
	local road_job=assert(v.advance_grade_plan(village_id))
	local resumed=v.get(village_id)
	assert(not resumed.grade_plan,"grade plan should clear only after road admission")
	assert(resumed.pending_house_plot and
		resumed.pending_house_plot.project_id==tostring(road_job),
		"clearance reservation should become a committed road project")
	assert(resumed.pending_house_plot.road_item=="default:cobble")
	local road_project=resumed.projects[tostring(road_job)]
	local road_definition=assert(v.get_build_template_definition(road_project.template,
		road_project.template_definition))
	for _,step in ipairs(road_definition.steps) do
		assert(step.node.name=="default:cobble")
	end
	for _,area in ipairs(resumed.resource_areas) do
		assert(area.id~="handoff_grade","grade area should release after road admission")
	end
end
print("clearance-to-road grading handoff checks passed")

-- Survey cursors belong to an area, not to the most recently scanned field.
local cursor_village={jobs={},setup_actor="alice",resource_areas={
	{id="first",kind="field",actor="alice",min=pos(0),max=pos(10)},
	{id="second",kind="field",actor="alice",min=pos(20),max=pos(30)}}}
local old_load, old_reserve, old_survey, old_seed_slot = v._load,
	v.reserve_before_harvest, v.survey_default_wheat_field, v.find_unreserved_stockpile_slot
local seen_cursors={}
v._load=function() return cursor_village end
v.reserve_before_harvest=function() return true end
v.find_unreserved_stockpile_slot=function() return 1 end
v.survey_default_wheat_field=function(_,area,cursor)
	seen_cursors[#seen_cursors+1]=area..":"..cursor
	return {mature={},next_cursor=cursor+32}
end
cursor_village.residents={farmer={carried="farming:seed_wheat 1"}}
v.plan_default_wheat_harvest("cursor_fields")
assert(#seen_cursors==0)
cursor_village.residents.farmer.carried=""
cursor_village.jobs={{kind="fetch_wheat_seed"}}
v.plan_default_wheat_harvest("cursor_fields")
assert(#seen_cursors==0)
cursor_village.jobs={}
v.plan_default_wheat_harvest("cursor_fields")
v.plan_default_wheat_harvest("cursor_fields")
assert(table.concat(seen_cursors,",")=="first:0,second:0,first:32,second:32")
cursor_village.resource_areas[1].max=pos(11)
v.plan_default_wheat_harvest("cursor_fields")
assert(seen_cursors[5]=="first:0" and seen_cursors[6]=="second:64")
v._load, v.reserve_before_harvest, v.survey_default_wheat_field,
	v.find_unreserved_stockpile_slot=old_load,old_reserve,old_survey,old_seed_slot

local saved_load,saved_stock,saved_locks,saved_food,saved_find,saved_queue=
	v._load,v.get_stockpile,v.get_stockpile_slot_locks,v.get_food_reserve,v.find_processing_recipe,v.queue_processing
local food_locks={}
v._load=function() return {jobs={},residents={one={}},setup_actor="alice"} end
v.get_stockpile=function() return {"farming:wheat 4","farming:seed_wheat 2"} end
v.get_stockpile_slot_locks=function() return food_locks end
v.get_food_reserve=function() return {reliable=true,meals=0,daily_budget=1,residents=1} end
v.find_processing_recipe=function(input) if input=="farming:wheat" then return {input=input} end end
v.queue_processing=function(_,_,recipe) return recipe.input end
assert(v.plan_default_food("food_test")=="farming:wheat")
food_locks[1]=true
assert(not v.plan_default_food("food_test"))
food_locks[1]=nil;food_locks[2]=true
assert(not v.plan_default_food("food_test"))
v._load,v.get_stockpile,v.get_stockpile_slot_locks,v.get_food_reserve,v.find_processing_recipe,v.queue_processing=
	saved_load,saved_stock,saved_locks,saved_food,saved_find,saved_queue

local furnace_pos=pos(6)
assert(v._build_cell_matches({node={name="default:furnace",param2=0}},
	{name="default:furnace_active",param2=0}))
assert(not v._build_cell_matches({node={name="default:furnace",param2=0}},
	{name="default:furnace_active",param2=1}))
local callback_worker={get_pos=function() return pos(3,4,5) end}
v._active_workers[#v._active_workers+1]={village="adapter",resident="farmer",object=callback_worker}
local callback_count=0
for index,name in ipairs({"farming:seed_wheat","default:sapling","default:junglesapling",
		"default:pine_sapling","default:acacia_sapling","default:aspen_sapling"}) do
	local previous=core.registered_items[name]
	core.registered_items[name]={type="node",on_place=function(stack,placer,pointed)
		assert(placer==callback_worker)
		assert(placer:get_pos().x==3 and placer:get_pos().y==4 and placer:get_pos().z==5)
		assert(pointed.type=="node" and pointed.above.y==1)
		assert(not core.is_protected(pointed.above,""))
		default.log_player_action(nil,"places node",name)
		callback_count=callback_count+1
		local before=stack:get_count()
		stack:take_item(1)
		assert(before==1 and stack:is_empty(),name.." callback_input="..before)
		return stack
	end}
	local returned=v.place_village_node(ItemStack(name),callback_worker,
		{type="node",under=pos(3,0,0),above=pos(3,1,0)})
	assert(callback_count==index,name.." callback_count="..callback_count)
	assert(returned:to_string()=="",name.." returned="..returned:to_string())
	core.registered_items[name]=previous
end
assert(callback_count==6 and #logged_players==0)
local furnace_item = core.registered_items["default:furnace"]
core.registered_items["default:furnace"] = {type="node",on_place=function(stack, placer, pointed, param2)
	assert(placer == callback_worker and param2 == 0)
	return stack
end}
v.place_village_node(ItemStack("default:furnace"), callback_worker,
	{type="node",under=pos(3,0,0),above=pos(3,1,0)}, 0, "village_actor")
core.registered_items["default:furnace"] = furnace_item
local original_logger=default.log_player_action
local native_logs=0
local saved_log=core.log
core.log=function(level,message)
	if type(message)=="string" and message:find("native node placement village=adapter",1,true) then
		native_logs=native_logs+1
	end
	return saved_log(level,message)
end
local farming_point={type="node",under=pos(2,0,0),above=pos(2,1,0)}
local farming_result={pcall(v.place_default_wheat_seed,ItemStack("farming:seed_wheat"),
	callback_worker,farming_point)}
core.log=saved_log
assert(farming_result[1],farming_result[2])
assert(farming_result[2]:to_string()=="" and native_logs==1)
assert(node(farming_point.above).name=="farming:wheat_1" and #logged_players==0)
assert(not pcall(v.place_default_wheat_seed,ItemStack("farming:seed_wheat"),callback_worker,nil))
assert(default.log_player_action==original_logger)
core.registered_items["default:sapling"].on_place=function()
	error("callback failure",0)
end
local ok,message=pcall(v.place_village_node,ItemStack("default:sapling"),callback_worker,
	{type="node",under=pos(3,0,0),above=pos(3,1,0)})
assert(not ok and message=="callback failure")
assert(default.log_player_action==original_logger)
core.registered_items["default:sapling"].on_place=nil
table.remove(v._active_workers)
local callback_player=make_player("place_author")
core.registered_items["farming:seed_wheat"].on_place=function(stack,placer)
	assert(placer==callback_player)
	default.log_player_action(placer,"places node")
	return stack
end
local player_stack=ItemStack("farming:seed_wheat")
assert(v.place_village_node(player_stack,callback_player,
	{type="node",under=pos(3,0,0),above=pos(3,1,0)})==player_stack)
assert(#logged_players==1 and logged_players[1]==callback_player)
core.registered_items["farming:seed_wheat"].on_place=nil

local furnace_pos=pos(6)
node(furnace_pos,"default:furnace")
local furnace_meta=core.get_meta
core.get_meta=function(p)
	if key(p)==key(furnace_pos) then return {get_inventory=function() return {
		get_size=function(_,list) return list=="dst" and 4 or 1 end,
		is_empty=function() return true end} end} end
	return furnace_meta(p)
end
local furnace_standing=v.find_standing
v.find_standing=function() return pos(7) end
local furnace_vision=core.line_of_sight
core.line_of_sight=function(_,to) return false,to end
assert(v.inspect_default_furnace("town",furnace_pos,"alice"))
core.line_of_sight=function() return false,{x=99,y=99,z=99} end
assert(not v.inspect_default_furnace("town",furnace_pos,"alice"))
core.line_of_sight=furnace_vision
assert(v.inspect_default_furnace("town",furnace_pos,"alice"))
assert(not v.inspect_default_furnace("town",furnace_pos,"bob"))
assert(commands.village_furnace.func("alice","town 6 1 0"))
assert(v.get("town").furnace.x==6 and v.get_default_furnace("town"))
local old_stock,old_locks,old_craft=v.get_stockpile,v.get_stockpile_slot_locks,core.get_craft_result
local furnace_locks={}
v.get_stockpile=function() return {"farming:flour 1","default:tree 2"} end
v.get_stockpile_slot_locks=function() return furnace_locks end
core.get_craft_result=function(input)
	if input.method=="cooking" then return {item=ItemStack("farming:bread 1"),time=15,replacements={}},{items={ItemStack("")}} end
	if input.method=="fuel" then return {time=30,replacements={}},{items={ItemStack("")}} end
end
local inputs=assert(v.find_default_cooking_inputs("town"))
assert(inputs.input_index==1 and inputs.fuel_index==2 and inputs.cook_time==15)
v.get_stockpile=function() return {"farming:flour 1","farming:seed_wheat 2"} end
assert(not v.find_default_cooking_inputs("town"))
v.get_stockpile=function() return {"farming:flour 1","default:tree 2"} end
furnace_locks[2]=true
assert(not v.find_default_cooking_inputs("town"))
v.get_stockpile,v.get_stockpile_slot_locks,core.get_craft_result=old_stock,old_locks,old_craft
assert(not commands.village_furnace.func("bob","town remove"))
protected[key(furnace_pos)]=true
assert(not v.inspect_default_furnace("town",furnace_pos,"alice"))
assert(not v.get_default_furnace("town"))
protected[key(furnace_pos)]=nil
assert(commands.village_furnace.func("alice","town remove"))
assert(not v.get("town").furnace)
core.get_meta=furnace_meta
v.find_standing=furnace_standing

-- Attached expansion leaves the occupied house entrance and bed usable while
-- its shared-wall doorway and new room complete through ordinary worker jobs.
wolf.pos={x=1000,y=1,z=0}
local extension_stock=pos(100,1,10)
node(extension_stock,"freeminer_villagers:stockpile")
for x=98,114 do for z=8,16 do node({x=x,y=0,z=z},"default:dirt") end end
assert(v.create("extension",pos(100,1,10),extension_stock))
assert(v.configure_village("extension","alice",nil,2))
assert(v.bind_stockpile("extension","alice"))
local extension_slots=meta(extension_stock).slots
extension_slots[1],extension_slots[2],extension_slots[3],extension_slots[4]=
	"default:wood 32","default:cobble 74","beds:bed_bottom 2","farming:bread 12"
assert(v.add_homeless_resident("extension","builder","builder"))
local extension_builder=assert(v.spawn_resident("extension","builder",pos(100,1,9)))
local extension_origin=pos(104,1,10)
assert(v.add_build_project("extension","starter_house",extension_origin,"alice",0))
local starter_done=until_done(function()
	local project=v.get("extension").projects["1"]
	return project and project.complete
end,2400)
if not starter_done then
	local record=v.get("extension")
	for id,project in pairs(record.projects or {}) do
		print("extension project",id,project.template,project.next_step,project.complete,project.repair_scan)
	end
	for _,job in ipairs(record.jobs) do
		print("extension job",job.id,job.kind,job.project,job.step,job.build_phase,job.item,job.build_item,
			job.target and job.target.x,job.target and job.target.y,job.target and job.target.z)
	end
	for _,worker in ipairs(v._active_workers) do
		if worker.village=="extension" then
			print("extension worker",worker.resident,worker.object.status,worker.object.pos.x,
				worker.object.pos.y,worker.object.pos.z,worker.travel and worker.travel.job.id,
				worker.object.goal and worker.object.goal.x,worker.object.goal and worker.object.goal.y,
				worker.object.goal and worker.object.goal.z)
		end
	end
	print("extension inventory",item_count("default:wood","extension"),
		item_count("default:cobble","extension"),item_count("beds:bed_bottom","extension"))
end
assert(starter_done,"starter house for attached room did not complete")
assert(v.assign_homeless_beds("extension")==1)
local extension_record=v._load("extension")
extension_record.food={healthy_checks=3,meals=0}
extension_record.food_checked_at=clock
extension_record.last_recruit=clock+100000
v._save(extension_record)
assert(item_count("default:cobble","extension")==36)
local lower_door={x=107,y=2,z=11}
local upper_door={x=107,y=3,z=11}
protected[key(lower_door)]=true
assert(not v.plan_room_extension("extension"))
assert(not v.get("extension").room_extension and node(lower_door).name=="default:cobble")
protected[key(lower_door)]=nil
assert(v.plan_room_extension("extension"))
local saved_extension=v.get("extension").room_extension
assert(saved_extension and #saved_extension.cuts==2)
assert(v.get("extension").projects["1"].repair_suspended)
local template_bill=assert(v.get_template_materials("starter_room_extension"))
assert(template_bill["default:wood"]==16 and template_bill["default:cobble"]==36 and
	template_bill["beds:bed_bottom"]==1)
local first_door_done=until_done(function()
	local plan=v.get("extension").room_extension
	local count=0
	for _ in pairs(plan and plan.completed_cuts or {}) do count=count+1 end
	return count==1 and node(lower_door).name=="air"
end,300)
if not first_door_done then
	local record=v.get("extension")
	print("door nodes",node(lower_door).name,node(upper_door).name,
		"alarm",record.alarm and record.alarm.last_seen,
		"plan",record.room_extension and record.room_extension.cut_index)
	for _,job in ipairs(record.jobs) do
		print("door job",job.id,job.kind,job.managed_adapter,job.harvest_phase,
			job.room_extension_id,job.target and job.target.x,job.target and job.target.z,
			job.source_guid,job.harvest_resident)
	end
	for _,worker in ipairs(v._active_workers) do
		if worker.village=="extension" then
			print("door worker",worker.object.status,worker.object.pos.x,worker.object.pos.y,
				worker.object.pos.z,worker.travel and worker.travel.job.id)
		end
	end
end
assert(first_door_done,"first attached-room doorway cut was not delivered")
-- Reload after one completed doorway cut. The durable plan retains both the
-- completed-cell evidence and the source house's repair suspension.
invoke_deactivate(extension_builder)
ticks,loaded_hooks={},{}
dofile("mods/freeminer/freeminer_villagers/init.lua")
v=freeminer_villagers
for _,hook in ipairs(loaded_hooks) do hook() end
extension_builder=core.add_native_mob(pos(100,1,9),"freeminer_villagers:villager",
	{staticdata=core.serialize({version=1,village="extension",resident="builder"})})
assert(v.get("extension").room_extension and v.get("extension").projects["1"].repair_suspended)
protected[key(upper_door)]=true
for _=1,10 do tick() end
assert(node(upper_door).name=="default:cobble")
protected[key(upper_door)]=nil
assert(v.plan_room_extension("extension"))
assert(until_done(function()
	local project=v.get("extension").projects["2"]
	return project and project.complete
end,1600),"attached room did not complete after doorway recovery")
extension_record=v.get("extension")
assert(not extension_record.room_extension)
assert(extension_record.projects["1"].room_extended)
assert(extension_record.projects["1"].openings[key(lower_door)] and
	extension_record.projects["1"].openings[key(upper_door)])
for _,area in ipairs(extension_record.resource_areas or {}) do
	assert(area.id~=saved_extension.area.id)
end
assert(node(lower_door).name=="air" and node(upper_door).name=="air")
assert(node({x=103,y=2,z=11}).name=="air")
assert(node({x=105,y=2,z=11}).name=="beds:bed_bottom")
assert(node({x=106,y=2,z=11}).name=="beds:bed_top")
assert(node({x=109,y=2,z=11}).name=="beds:bed_bottom")
assert(node({x=110,y=2,z=11}).name=="beds:bed_top")
assert(item_count("default:wood","extension")==0 and item_count("default:cobble","extension")==2)
local used_beds=0
for _,bed in pairs(extension_record.beds) do
	assert(bed.usable and v.inspect_bed(extension_record,bed,"alice"))
	used_beds=used_beds+1
end
assert(used_beds==2)
v.plan_build("extension")
assert(node(lower_door).name=="air" and node(upper_door).name=="air")
for _,job in ipairs(v.get("extension").jobs) do
	assert(job.project~="1","repair planner tried to rebuild an approved doorway")
end
print("attached room extension, protection and restart checks passed")

-- A broken maintenance light is still a lighting job while its ordinary
-- journaled build repair waits, preventing duplicate maintenance placements.
core.registered_nodes["default:torch"]={walkable=false}
core.registered_items["default:torch"]={type="node"}
assert(v.register_build_template("road_light", {version=1,title="Road torch",steps={
	{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:torch",
		node={name="default:torch",param2=1}},
}}))
local lamp_origin=pos(150,1,10)
for x=149,151 do for z=9,11 do node({x=x,y=0,z=z},"default:dirt") end end
node(lamp_origin,"default:torch")
assert(v.create("lighting_repair",pos(150,1,12),pos(150,1,12)))
assert(v.configure_village("lighting_repair","alice",nil,2))
local lighting_record=v._load("lighting_repair")
lighting_record.projects={lamp={id="lamp",template="road_light",origin=lamp_origin,
	actor="alice",rotation=0,complete=true}}
v._save(lighting_record)
node(lamp_origin,"air")
v.plan_build("lighting_repair")
local lamp_repair
for _,job in ipairs(v.get("lighting_repair").jobs) do
	if job.kind=="build" and job.project=="lamp" then lamp_repair=job end
end
assert(lamp_repair and lamp_repair.managed_adapter=="lighting" and
	v.get("lighting_repair").projects.lamp.repair)
local original_mod_storage=core.get_mod_storage
core.get_mod_storage=function()
	local store=original_mod_storage()
	store.to_table=function() return {fields=records} end
	return store
end
core.settings={get=function() return 8 end,get_bool=function() return false end}
dofile("mods/freeminer/freeminer_villagers/fm_lighting.lua")
assert(not v.plan_default_village_lighting("lighting_repair"))
assert(#v.get("lighting_repair").jobs==1)
print("managed lighting repair checks passed")

-- Fresh snow is harvested normally and delivered above a permanent snowblock
-- road. The support cannot become a later clearing target, and a second storm
-- can queue work again after the first delivery has finished.
;(function()
core.registered_nodes["default:snow"]={walkable=false,buildable_to=true}
core.registered_nodes["default:snowblock"]={walkable=true}
core.get_connected_players=function() return {} end
local loaded_before_snow=#loaded_hooks
dofile("mods/freeminer/freeminer_villagers/fm_snow.lua")
for index=loaded_before_snow+1,#loaded_hooks do loaded_hooks[index]() end
local snow_stock=pos(200,1,10)
node(snow_stock,"freeminer_villagers:stockpile")
for x=198,207 do for z=8,13 do node({x=x,y=0,z=z},"default:dirt") end end
assert(v.create("snow_village",pos(200,1,9),snow_stock))
assert(v.configure_village("snow_village","alice",nil,2))
assert(v.bind_stockpile("snow_village","alice"))
assert(v.add_resident("snow_village","worker",pos(3),"farmer"))
local snow_worker=assert(v.spawn_resident("snow_village","worker",pos(200,1,9)))
local snow_debug_last
local snow_debug_claim=v.claim
v.claim=function(id,resident,duration,eligible,...)
	local job,token=snow_debug_claim(id,resident,duration,eligible,...)
	if id=="snow_village" then
		local reason=job and ("job "..tostring(job.id).." "..tostring(job.kind)) or tostring(token)
		if reason~=snow_debug_last then
			snow_debug_last=reason
			local record=v.get("snow_village")
			print("snowclaim",clock,resident,reason,"jobs",#record.jobs,
				"carried",record.residents.worker.carried,
				"transfer",record.residents.worker.transfer and record.residents.worker.transfer.phase,
				"snownode",node(pos(204,2,10)).name)
			for _,entry in ipairs(record.jobs) do
				print("snowjob",entry.id,entry.kind,entry.resident,entry.assigned_resident,
					entry.harvest_phase,entry.work_pos and entry.work_pos.x,
					entry.work_pos and entry.work_pos.y,entry.work_pos and entry.work_pos.z)
			end
		end
	end
	return job,token
end
local snow_road=pos(204,1,10)
local snow_work=pos(204,2,10)
for x=203,205 do for z=9,11 do node({x=x,y=1,z=z},"default:gravel") end end
node(snow_road,"default:snowblock")
node(snow_work,"default:snow")
assert(v.set_resource_areas("snow_village",{{id="winter_road",kind="road",actor="alice",
	min=pos(203,1,9),max=pos(205,2,11)}}))
local snow_job=assert(v.plan_default_snow_clear("snow_village"))
local snow_record=v.get("snow_village")
for _,job in ipairs(snow_record.jobs) do
	if job.id==snow_job then
		assert(job.managed_adapter=="snow" and job.role=="farmer" and
			v.near(job.snow_road_pos,snow_road,.01))
	end
end
assert(snow_record.snow_permanent_supports[key(snow_road)])
local function snow_delivered(expected)
	local record=v.get("snow_village")
	if node(snow_work).name~="air" or item_count("default:snow","snow_village")~=expected or
			#record.jobs~=0 or record.residents.worker.transfer then return false end
	return true
end
assert(until_done(function() return snow_delivered(1) end,300),
	"fresh snow harvest and delivery did not complete")
assert(node(snow_road).name=="default:snowblock")
assert(not v.plan_default_snow_clear("snow_village"))
assert(#v.get("snow_village").jobs==0 and node(snow_road).name=="default:snowblock")
node(snow_work,"default:snow")
local second_snow_job=assert(v.plan_default_snow_clear("snow_village"))
assert(second_snow_job~=snow_job)
protected[key(snow_work)]=true
for _=1,8 do tick() end
assert(node(snow_work).name=="default:snow" and node(snow_road).name=="default:snowblock")
protected[key(snow_work)]=nil
assert(until_done(function() return snow_delivered(2) end,300),
	"second snow removal did not resume after protection")
assert(node(snow_road).name=="default:snowblock")
print("snow clearing, permanent support and repeat-storm checks passed")
end)()

-- One cut and one fill form a level two-cell pad before the actual floor is
-- built. Nearby liquids and a mid-grade reload must not lose or bypass a step.
;(function()
local village_id="grade_cycle"
local function register_grade_target()
	assert(v.register_build_template("grade_cycle_target",{version=1,title="Graded floor",steps={
		{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:wood",
			node={name="default:wood",param2=0}},
		{pos={x=1,y=0,z=0},support={x=1,y=-1,z=0},item="default:wood",
			node={name="default:wood",param2=0}},
	}}))
end
register_grade_target()
local stock=pos(249,1,0)
node(stock,"freeminer_villagers:stockpile")
for x=252,258 do for z=-7,-3 do node({x=x,y=0,z=z},"default:dirt") end end
node({x=255,y=0,z=-5},"air")
node({x=255,y=-1,z=-5},"default:dirt")
local cut=pos(254,1,-5)
local fill=pos(255,0,-5)
node(cut,"default:stone")
node(pos(253,1,-4),"default:gravel")
node(pos(249,0,1),"default:dirt")
assert(v.create(village_id,pos(250,1,0),stock))
assert(v.configure_village(village_id,"alice",nil,2))
assert(v.bind_stockpile(village_id,"alice"))
local slots=meta(stock).slots
slots[1],slots[2],slots[3]="default:wood 2","default:cobble 1","farming:bread 12"
assert(v.add_resident(village_id,"builder",pos(3),"builder"))
local builder=assert(v.spawn_resident(village_id,"builder",pos(249,1,1)))
assert(v.set_resource_areas(village_id,{{id="approach",kind="road",actor="alice",
	min=pos(253,2,-4),max=pos(253,2,-4)}}))
local record=v._load(village_id)
record.food={healthy_checks=3,meals=0}
record.food_checked_at=clock
v._save(record)
local function drive(predicate,limit)
	for _=1,limit or 800 do
		if predicate() then return true end
		local current=v.get(village_id)
		if current.grade_plan and #current.jobs==0 then v.advance_grade_plan(village_id) end
		if predicate() then return true end
		tick()
	end
	return predicate()
end
assert(v.plan_plot(village_id,"grade_cycle_target"))
local cut_water=pos(255,1,-5)
node(cut_water,"default:water_source")
for _=1,3 do tick() end
assert(node(cut).name=="default:stone")
node(cut_water,"air")
assert(drive(function()
	local current=v.get(village_id)
	return current.grade_plan and current.grade_plan.phase=="cuts" and #current.jobs==0 and
		node(cut).name=="air"
end),"sloped cut and its delivery did not complete")
assert(item_count("default:cobble",village_id)==2)
-- Keep the second phase durable but not yet built while the mod is reloaded.
invoke_deactivate(builder)
ticks,loaded_hooks={},{}
dofile("mods/freeminer/freeminer_villagers/init.lua")
v=freeminer_villagers
for _,hook in ipairs(loaded_hooks) do hook() end
register_grade_target()
builder=core.add_native_mob(pos(249,1,1),"freeminer_villagers:villager",
	{staticdata=core.serialize({version=1,village=village_id,resident="builder"})})
assert(v.get(village_id).grade_plan.phase=="cuts")
local fill_water=pos(256,0,-5)
node(fill_water,"default:water_source")
while v.get(village_id).grade_plan.phase=="cuts" do
	v.advance_grade_plan(village_id)
end
assert(v.get(village_id).grade_plan.phase=="fills")
assert(not v.advance_grade_plan(village_id))
assert(node(fill).name=="air")
node(fill_water,"air")
assert(v.advance_grade_plan(village_id))
node(fill_water,"default:water_source")
for _=1,3 do tick() end
assert(node(fill).name=="air")
node(fill_water,"air")
assert(drive(function()
	return v.get(village_id).projects["2"] and v.get(village_id).projects["2"].complete
end,1200),"cut/fill pad and final floor did not finish")
assert(node(cut).name=="default:wood" and node(fill).name=="default:cobble")
assert(node(pos(254,1,-5)).name=="default:wood" and node(pos(255,1,-5)).name=="default:wood")
assert(not v.get(village_id).grade_plan)
assert(item_count("default:wood",village_id)==0 and item_count("default:cobble",village_id)==1)
assert(item_count("default:stone",village_id)==0)
for _,area in ipairs(v.get(village_id).resource_areas) do
	assert(area.kind~="grade","grading area was not released after the pad resumed")
end
print("sloped grading, drainage reload and cut/fill checks passed")
end)()

-- A bounded public field approach becomes an ordinary maintained road only
-- after its placed surface and endpoint route have both been verified.
;(function()
local village_id="field_service"
local stock=pos(299,1,1)
node(stock,"freeminer_villagers:stockpile")
for x=295,307 do for z=-2,2 do node({x=x,y=0,z=z},"default:dirt") end end
local source_road=pos(296,1,0)
local crop=pos(304,2,0)
node(source_road,"default:gravel")
node(pos(304,1,0),"farming:soil_wet")
node(crop,"farming:wheat_8")
node(pos(298,0,3),"default:dirt")
assert(v.create(village_id,pos(300,1,1),stock))
assert(v.configure_village(village_id,"alice",nil,2))
assert(v.bind_stockpile(village_id,"alice"))
meta(stock).slots[1]="default:gravel 7"
assert(v.add_resident(village_id,"builder",pos(3),"builder"))
v.spawn_resident(village_id,"builder",pos(298,1,3))
assert(v.set_resource_areas(village_id,{
	{id="source_road",kind="road",actor="alice",min=pos(296,2,0),max=pos(296,2,0)},
	{id="wheat",kind="field",actor="alice",min=pos(304,1,0),max=pos(304,1,2)},
}))
local job,project_id=v.start_field_road_link(village_id,"wheat")
assert(job, tostring(project_id))
local pending=v.get(village_id).service_paths.wheat
assert(pending and #pending.cells==7 and pending.road_item=="default:gravel")
assert(not v.start_field_road_link(village_id,"wheat"))
local field_path_done=until_done(function()
	local project=v.get(village_id).projects["1"]
	return project and project.complete
end,150)
local recovery_build_job, recovery_build_error
if not field_path_done then
	recovery_build_job, recovery_build_error = v.queue_build(
		village_id, tostring(project_id), "alice")
	if recovery_build_job then
		field_path_done=until_done(function()
			local project=v.get(village_id).projects[tostring(project_id)]
			return project and project.complete
		end,150)
	end
end
if not field_path_done then
	local stalled=v.get(village_id)
	local pending_jobs={}
	local pending_projects={}
	for id,project in pairs(stalled.projects or {}) do
		pending_projects[#pending_projects+1]=table.concat({id,
			tostring(project.template),tostring(project.managed_adapter),
			tostring(project.next_step)}, ":")
	end
	for _,entry in ipairs(stalled.jobs or {}) do
		pending_jobs[#pending_jobs+1]=table.concat({entry.id,entry.kind,
			tostring(entry.build_phase),tostring(entry.build_item),
			tostring(entry.item),tostring(entry.managed_adapter),
			tostring(entry.project),tostring(entry.step),tostring(entry.resident),
			entry.target and key(entry.target) or "no-target",
			entry.work_pos and key(entry.work_pos) .. "=" ..
				tostring(node(entry.work_pos).name) or "no-work-pos",
			entry.stock_target and key(entry.stock_target) or "no-stock-target",
		table.concat(entry.depends_on or {}, "+"),
		tostring(v.build_material_available(entry,village_id,"builder")),
		tostring(v.find_unreserved_stockpile_slot(village_id,entry.actor,entry.item))}, ":")
	end
	local worker
	for _,entry in ipairs(v._active_workers or {}) do
		if entry.village==village_id then worker=entry;break end
	end
	error("field approach did not finish construction: project=" ..
		tostring(stalled.projects["1"] and stalled.projects["1"].next_step) ..
		" jobs=" .. table.concat(pending_jobs, ",") .. " worker=" ..
		" projects=" .. table.concat(pending_projects, ",") ..
		tostring(worker and worker.object.status) .. " queue_retry=" ..
		tostring(recovery_build_job) .. ":" .. tostring(recovery_build_error) ..
		" carried=" ..
		tostring(stalled.residents.builder and stalled.residents.builder.carried) ..
		" inventory=" .. table.concat(stalled.residents.builder.inventory or {}, ",") ..
		" stock=" .. table.concat(meta(stock).slots, ","))
end
assert(v.advance_service_paths(village_id))
local delivered=v.get(village_id)
assert(delivered.service_paths.wheat.ready)
assert(item_count("default:gravel",village_id)==0)
assert(node(crop).name=="farming:wheat_8" and node(pos(304,1,0)).name=="farming:soil_wet")
for x=297,303 do assert(node(pos(x,1,0)).name=="default:gravel") end
local maintained=false
for _,area in ipairs(delivered.resource_areas) do
	if area.id=="field_road_1" then
		maintained=true
		assert(area.kind=="road" and area.min.x==297 and area.max.x==303)
	end
end
assert(maintained)
assert(core.native_mob_has_ground_path(pending.source_road,pending.entrance,1,2))
print("field service path, crop preservation and maintenance checks passed")
end)()

-- Public destination IDs are revalidated at commit and arrival. Legacy
-- stockpile escorts remain compatible, but require the player to arrive too.
;(function()
local village_id="guided"
local stock=pos(350,1,0)
node(stock,"freeminer_villagers:stockpile")
for x=345,358 do for z=-3,3 do node({x=x,y=0,z=z},"default:dirt") end end
assert(v.create(village_id,pos(350,1,-1),stock))
assert(v.configure_village(village_id,"alice",nil,2))
assert(v.bind_stockpile(village_id,"alice"))
assert(v.add_resident(village_id,"guard",pos(3),"guard"))
local guard=assert(v.spawn_resident(village_id,"guard",pos(350,1,-1)))
assert(v.set_resource_areas(village_id,{{id="wheat",kind="field",actor="alice",
	min=pos(354,1,0),max=pos(354,1,0)}}))
assert(v.set_village_entrance(village_id,pos(350,1,-3),"alice"))
local visitor=make_player("visitor")
visitor.pos=pos(350,1,-1)
local messages={}
core.chat_send_player=function(_,message) messages[#messages+1]=message end
local definition=species["freeminer_villagers:villager"]
assert(invoke_rightclick(guard.instance,visitor))
assert(forms.visitor.form:find("directions_field_wheat",1,true) and
	forms.visitor.form:find("escort_field_wheat",1,true))
local function open_form()
	assert(invoke_rightclick(guard.instance,visitor))
	return forms.visitor.name
end
local field_form=forms.visitor.name
assert(field_receiver(visitor,field_form,{escort_missing=true}))
assert(messages[#messages]=="That public destination is no longer available")
assert(guard.goal==nil)
field_form=open_form()
assert(field_receiver(visitor,field_form,{escort_field_wheat=true}),tostring(messages[#messages]))
assert(guard.goal and guard.status=="moving",guard.status)
local field_destination=v.get_village_destination(v.get(village_id),"field_wheat")
assert(field_destination and guard.goal.x==field_destination.waypoint.x and
	guard.goal.y==field_destination.waypoint.y and guard.goal.z==field_destination.waypoint.z)
guard.pos=copy(guard.goal)
guard.status="arrived"
tick()
assert(guard.status=="idle" and guard.goal==nil,"escort arrival must release native task ownership")
assert(messages[#messages]=="You have reached field wheat.")
visitor.pos=copy(guard:get_pos())
local directions_form=open_form()
assert(field_receiver(visitor,directions_form,{directions_entrance=true}))
assert(messages[#messages]:find("village entrance waypoint",1,true))
visitor.pos=copy(guard:get_pos())
local legacy_form=open_form()
assert(field_receiver(visitor,legacy_form,{escort=true}))
assert(guard.status=="moving" and guard.goal)
guard.pos=copy(guard.goal)
guard.status="arrived"
visitor.pos={x=500,y=1,z=0}
tick()
tick()
assert(guard.status=="idle" and guard.goal==nil)
assert(messages[#messages]=="The escort ended before you reached the destination.")
print("public destinations, escort completion and legacy compatibility checks passed")
end)()

-- Persistent food shortages admit nearby irrigated natural soil, after which
-- the ordinary seed pickup and Farming callback plant the expanded plot.
;(function()
core.get_node_light=function() return 14 end
farming.registered_plants={wheat={steps=8}}
local village_id="field_food"
local stock=pos(399,1,0)
node(stock,"freeminer_villagers:stockpile")
for x=398,413 do for z=-3,3 do node({x=x,y=0,z=z},"default:dirt") end end
assert(v.create(village_id,pos(400,1,-1),stock))
assert(v.configure_village(village_id,"alice",nil,2))
assert(v.bind_stockpile(village_id,"alice"))
local slots=meta(stock).slots
	slots[1],slots[2],slots[3]="farming:seed_wheat 6","farming:bread 0","farming:hoe_wood 1"
assert(v.add_resident(village_id,"worker",pos(3),"farmer"))
local worker=assert(v.spawn_resident(village_id,"worker",pos(400,1,1)))
for x=404,407 do
	node(pos(x,1,0),"farming:soil_wet")
	node(pos(x,2,0),"farming:wheat_1")
end
for x=404,407 do node(pos(x,1,1),"farming:soil_wet") end
node(pos(406,1,2),"default:water_source")
for x=404,405 do node(pos(x,1,2),"farming:soil_wet") end
assert(v.set_resource_areas(village_id,{{id="original",kind="field",actor="alice",
	min=pos(404,1,0),max=pos(407,1,0)}}))
local record=v._load(village_id)
record.stockpile_start=true
v._save(record)
local shortage={reliable=true,residents=1,daily_budget=3,meals=0}
assert(not v.observe_food_reserve(village_id,shortage,clock+60))
clock=clock+60
assert(not v.observe_food_reserve(village_id,shortage,clock+60))
clock=clock+60
local field_id=assert(v.observe_food_reserve(village_id,shortage,clock+60))
clock=clock+60
assert(field_id=="field_ext_1")
local expanded=assert(v.area_for(v.get(village_id),field_id))
assert(expanded.min.y==1 and expanded.max.y==1 and expanded.max.x-expanded.min.x==1)
-- Disable unrelated bootstrap competition in this already configured fixture;
-- ordinary Default Game field jobs remain the existing production adapter.
record=v._load(village_id)
record.stockpile_start=nil
v._save(record)
	local field_plant_done=until_done(function()
		v.plan_default_wheat(village_id)
		for x=expanded.min.x,expanded.max.x do
			for z=expanded.min.z,expanded.max.z do
				local crop=node(pos(x,expanded.min.y+1,z)).name
				if crop=="farming:seed_wheat" or crop:match("^farming:wheat_[1-8]$") then
					return true
				end
			end
		end
		return false
	end,1200)
assert(field_plant_done,"the expanded field was not planted through ordinary wheat jobs")
assert(node(pos(404,2,1)).name=="farming:wheat_1")
assert(item_count("farming:seed_wheat",village_id)==5)
print("low-reserve field expansion and ordinary planting checks passed")
end)()

-- A healthy village can authorize a neighboring sector, build its approach,
-- then finish the exact house plot under the ordinary durable build pipeline.
;(function()
local village_id="sector_town"
local stock=pos(440,1,0)
node(stock,"freeminer_villagers:stockpile")
for x=424,560 do for z=-16,16 do node({x=x,y=0,z=z},"default:dirt") end end
assert(v.create(village_id,pos(440,1,0),stock))
assert(v.configure_village(village_id,"alice",nil,2))
assert(v.bind_stockpile(village_id,"alice"))
local slots=meta(stock).slots
slots[1],slots[2],slots[3]="default:wood 16","default:cobble 38","default:gravel 32"
slots[4],slots[5],slots[6]="beds:bed_bottom 1","farming:seed_wheat 2","farming:bread 24"
assert(v.add_homeless_resident(village_id,"builder","builder"))
local builder=assert(v.spawn_resident(village_id,"builder",pos(440,1,1)))
local source=pos(488,1,0)
node(source,"default:gravel")
assert(v.set_resource_areas(village_id,{{id="public_road",kind="road",actor="alice",
	min=pos(488,2,0),max=pos(488,2,0)}}))
local food=v._load(village_id)
food.food={healthy_checks=3,meals=0}
food.food_checked_at=clock
food.plot_cursor=9
v._save(food)
local anchor=pos(497,1,-1)
local admitted,sector=assert(v.authorize_sector(village_id,"outer",anchor,"alice"))
assert(admitted and sector.anchor.x==497 and sector.path.source_road.x==488)
assert(v.inside_village(v.get(village_id),anchor))
assert(not v.inside_village(v.get(village_id),pos(530,1,0)))
assert(not v.authorize_sector(village_id,"outer",anchor,"alice"))
-- A real obstacle remains until workers finish the surveyed straight link.
local unwrapped_path=core.native_mob_has_ground_path
core.native_mob_has_ground_path=function(from,target,jump,drop)
	if target.x>488 then
		local project=v.get(village_id).projects["1"]
		if not project or not project.complete then return false end
	end
	return unwrapped_path(from,target,jump,drop)
end
local road_job=assert(v.plan_plot(village_id,"starter_house"))
assert(v.get(village_id).pending_house_plot.sector_id=="outer")
local road_finished=until_done(function()
	local project=v.get(village_id).projects["1"]
	return project and project.complete
end,1200)
if not road_finished then
	error("sector approach did not finish")
end

-- A reserved sector plot can be obstructed after its approach completes.
-- Release it instead of leaving housing retries pinned to a blocked cell.
local reserved_house=v._load(village_id).pending_house_plot
assert(reserved_house and reserved_house.sector_id=="outer")
local reserved_origin=reserved_house.origin
local blocked_house_cell=pos(reserved_origin.x+1,reserved_origin.y+1,
	reserved_origin.z+3)
node(blocked_house_cell,"default:stone")
local blocked_site_ok=v.check_build_site(v._load(village_id),"starter_house",
	reserved_origin,"alice",0)
assert(not blocked_site_ok,"sector obstruction must overlap a planned wall cell")
local blocked_job,blocked_reason=v.plan_plot(village_id,"starter_house",true)
assert(not blocked_job and blocked_reason and blocked_reason:match("obstructed") and
		not v._load(village_id).pending_house_plot,
	"blocked sector house reservation must be released: " .. tostring(blocked_reason))
node(blocked_house_cell,"air")
local retry=v._load(village_id)
retry.pending_house_plot={template="starter_house",origin=reserved_origin,
	sector_id="outer",road_ready=true}
assert(v._save(retry))

assert(v.plan_plot(village_id,"starter_house"))
assert(not v.get(village_id).pending_house_plot)
local house_finished=until_done(function()
	v.plan_build(village_id)
	local project=v.get(village_id).projects["2"]
	return project and project.complete and
		v.sector_for_origin(v.get(village_id),project.origin,"outer")=="outer"
end,6000)
if not house_finished then
	local project=v.get(village_id).projects["2"]
	print("sector house progress",project and project.complete,project and project.next_step,
		project and project.repair_scan,project and item_count("default:cobble",village_id))
	local job=v.get_resident_job(village_id,"builder")
	if job then print("sector house job",job.id,job.kind,job.phase,job.status,job.error) end
	error("sector house did not complete")
end
assert(v.assign_homeless_beds(village_id)==1)
local completed=v.get(village_id)
assert(completed.residents.builder.bed and
	v.sector_for_origin(completed,completed.residents.builder.bed,"outer")=="outer")
local road_maintained=false
for _,area in ipairs(completed.resource_areas) do
	if area.id=="house_road_1" then road_maintained=true end
end
assert(road_maintained)
-- Rebind workers from saved records and verify that the outside bed remains a
-- real protected-safe shelter rather than a sector-only metadata marker.
invoke_deactivate(builder)
ticks,loaded_hooks={},{}
dofile("mods/freeminer/freeminer_villagers/init.lua")
v=freeminer_villagers
for _,hook in ipairs(loaded_hooks) do hook() end
core.add_native_mob(pos(440,1,1),"freeminer_villagers:villager",
	{staticdata=core.serialize({version=1,village=village_id,resident="builder"})})
assert(v.assign_homeless_beds(village_id)==0)
local saved=v.get(village_id)
assert(saved.residents.builder.bed and v.inspect_bed(saved,saved.residents.builder,"alice"))
local other_stock=pos(610,1,20)
node(other_stock,"freeminer_villagers:stockpile")
assert(v.create("sector_neighbor",pos(530,1,0),other_stock))
assert(v.configure_village("sector_neighbor","alice",{
	min={x=500,y=-2,z=-4},max={x=540,y=6,z=4}},4))
slots[1],slots[2],slots[3],slots[4]="default:wood 16","default:cobble 38",
	"default:gravel 15","beds:bed_bottom 1"
slots[5],slots[6]="farming:seed_wheat 8","farming:bread 48"
for index=1,4 do
	assert(v.add_homeless_resident(village_id,"capacity_"..index,"builder"))
end
local conflict, conflict_reason=v.authorize_sector(village_id,"occupied",pos(514,1,0),"alice")
assert(not conflict and conflict_reason=="sector overlaps another village",tostring(conflict_reason))
assert(not v.get(village_id).sectors.occupied)
print("neighboring sector authorization, road and house checks passed")
end)()

-- A quarry approach selects the rim at the face's actual surface, not the
-- bottom of its excavation. The road enters the approved lower public standing
-- position without harvesting stone or cutting a channel into the quarry.
;(function()
local village_id="quarry_service"
local stock=pos(-130,1,0)
node(stock,"freeminer_villagers:stockpile")
for x=-136,-114 do for z=-8,8 do
	node(pos(x,-1,z),"default:dirt")
	node(pos(x,0,z),"default:dirt")
end end
for x=-122,-118 do for y=-2,1 do for z=-2,2 do
	node(pos(x,y,z),"default:stone")
end end end
-- The lower rim has firm ground beneath the future road, not at its surface.
node(pos(-124,-1,0),"default:dirt")
assert(v.create(village_id,pos(-130,1,0),stock))
assert(v.configure_village(village_id,"alice",nil,2))
assert(v.bind_stockpile(village_id,"alice"))
meta(stock).slots[1]="default:gravel 32"
assert(v.add_homeless_resident(village_id,"builder","builder"))
local builder=assert(v.spawn_resident(village_id,"builder",pos(-130,1,2)))
node(pos(-133,1,1),"default:gravel")
local area={id="quarry_face",kind="stone",actor="alice",
	min=pos(-122,-2,-2),max=pos(-118,1,2)}
assert(v.set_resource_areas(village_id,{
	{id="source_road",kind="road",actor="alice",min=pos(-133,2,1),max=pos(-133,2,1)},
	area,
}))
local job,project_id=v.start_quarry_road_link(village_id,"quarry_face")
assert(job, tostring(project_id))
local path=v.get(village_id).service_paths.quarry_face
assert(path and path.kind=="stone" and path.quarry_id=="quarry_face")
assert(path.entrance.y==2 and
	(path.entrance.x<area.min.x or path.entrance.x>area.max.x or
		path.entrance.z<area.min.z or path.entrance.z>area.max.z))
assert(path.rim_standing and path.rim_standing.x==path.entrance.x and
	path.rim_standing.y==1 and path.rim_standing.z==path.entrance.z)
assert(#path.cells>0 and path.road_item=="default:gravel")
meta(stock).slots[1]="default:gravel "..#path.cells
for _,cell in ipairs(path.cells) do
	assert(not core.is_protected(cell,"alice") and not core.is_protected(cell,""))
	assert(cell.y==1)
	local below=pos(cell.x,cell.y-1,cell.z)
	assert(node(below).name=="default:dirt")
end
local quarry_complete=false
for attempt=1,1400 do
	local project=v.get(village_id).projects["1"]
	if project and project.complete then
		quarry_complete=true
		break
	end
	tick()
	if attempt%200==0 then
		local current=v.get(village_id)
		local active=v.get_resident_job(village_id,"builder")
		print("quarry road progress",attempt,project and project.next_step,
			project and project.repair_scan,active and active.id,active and active.kind,
			active and active.phase,item_count("default:gravel",village_id))
	end
end
assert(quarry_complete,"quarry approach did not finish construction")
local verified,project=v.advance_service_paths(village_id)
assert(verified,tostring(project))
path=v.get(village_id).service_paths.quarry_face
assert(path.ready and path.area.id=="quarry_road_1")
assert(item_count("default:gravel",village_id)==0)
local maintained=false
for _,registered in ipairs(v.get(village_id).resource_areas) do
	if registered.id=="quarry_road_1" then
		maintained=registered.kind=="road"
	end
end
assert(maintained)
for _,cell in ipairs(path.cells) do assert(node(cell).name=="default:gravel") end
for x=-122,-118 do for y=-2,1 do for z=-2,2 do
	assert(node(pos(x,y,z)).name=="default:stone")
end end end
assert(core.native_mob_has_ground_path(path.source_road,path.entrance,1,2))
print("quarry rim, real road inventory and maintenance checks passed")
end)()

