local api = freeminer_villagers
core.register_on_mods_loaded(function()
	core.after(0, function()
		core.emerge_area({x=-16,y=1000,z=-16}, {x=16,y=1016,z=16}, function(_, _, remaining)
			if remaining ~= 0 then return end
			for _, x in ipairs({-8,8}) do for _, z in ipairs({-8,8}) do
				core.forceload_block({x=x,y=1009,z=z}, true)
			end end
			core.after(2, function()
			local village = api.get("bootstrap_probe")
			for _, area in ipairs(village and village.resource_areas or {}) do
				if area.kind == "wood" and area.min and area.max then
					for x = area.min.x-2, area.max.x+2 do
						for z = area.min.z-2, area.max.z+2 do
							for y = area.min.y-1, area.max.y+4 do
								local p = {x=x,y=y,z=z}
								local node = core.get_node_or_nil(p)
								if node and node.name ~= "air" then
									core.log("action", "VILLAGE_BOOTSTRAP_INSPECT_WOOD " ..
										area.id .. " " .. core.pos_to_string(p) .. "=" .. node.name)
									if node.name:find("sapling", 1, true) then
										local timer = core.get_node_timer(p)
										core.log("action", "VILLAGE_BOOTSTRAP_INSPECT_SAPLING " ..
											core.pos_to_string(p) .. " started=" .. tostring(timer:is_started()) ..
											" timeout=" .. tostring(timer:get_timeout()) ..
											" elapsed=" .. tostring(timer:get_elapsed()))
									end
								end
							end
						end
					end
				end
			end
			for _, job in ipairs(village and village.jobs or {}) do
				if job.kind == "gather" and job.harvest_phase == "harvested" then
					local found = {}
					for _, object in ipairs(core.get_objects_inside_radius(job.work_pos, 3)) do
						local entity = object:get_luaentity()
						if entity and entity.name == "__builtin:item" then
							found[#found+1] = tostring(object:get_guid()) .. ":" ..
								tostring(entity.itemstring) .. ":" .. core.pos_to_string(object:get_pos())
						end
					end
					core.log("action", "VILLAGE_BOOTSTRAP_INSPECT_DROP id=" .. tostring(job.id) ..
							" role=" .. tostring(job.role) .. " resident=" .. tostring(job.resident) ..
							" work=" .. core.pos_to_string(job.work_pos) ..
							" target=" .. core.pos_to_string(job.target) ..
							" expected=" .. tostring(job.source_guid) .. " item=" ..
							tostring(job.drop_name) .. " found=" .. table.concat(found,";"))
					for x=job.work_pos.x-1,job.work_pos.x+1 do
						for y=job.work_pos.y-1,job.work_pos.y do
							local p={x=x,y=y,z=job.work_pos.z}
							local node=core.get_node_or_nil(p)
							core.log("action", "VILLAGE_BOOTSTRAP_INSPECT_CELL " ..
									core.pos_to_string(p) .. "=" .. tostring(node and node.name))
						end
					end
				end
			end
			for _, worker in ipairs(api._active_workers or {}) do
				local p=worker.object:get_pos()
				local resident=village and village.residents[worker.resident]
				core.log("action", "VILLAGE_BOOTSTRAP_INSPECT_WORKER " ..
						tostring(worker.resident) .. " role=" .. tostring(resident and resident.role) ..
						" pos=" .. core.pos_to_string(p) .. " travel=" ..
						tostring(worker.travel and worker.travel.job.id) .. ":" ..
						tostring(worker.travel and worker.travel.job.kind))
			end
			for _, project in pairs(village and village.projects or {}) do
				local cells = api.get_template_cells(project.template, project.rotation or 0) or {}
				for _, cell in pairs(cells) do
					local p = vector.add(project.origin, cell.pos)
					local node = core.get_node_or_nil(p)
					core.log("action", "VILLAGE_BOOTSTRAP_INSPECT " .. project.template .. " " ..
							core.pos_to_string(p) .. " expected=" .. cell.node.name .. ":" ..
							tostring(cell.node.param2) .. " actual=" ..
							tostring(node and node.name) .. ":" .. tostring(node and node.param2))
				end
			end
			core.request_shutdown("bootstrap inspection complete", false, 0)
			end)
		end)
	end)
end)
