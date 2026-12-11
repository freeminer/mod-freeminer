-- Short-lived client particles for snow tracks and rat den entrances.
return function(core, mob_texture)
	-- Snow tracks are short-lived client particles; they never change map nodes.
	local track_samples = {}
	local track_elapsed = 0
	local max_track_samples = 512
	local track_sample_count = 0
	local trail_age_marks = {}
	local max_trail_age_marks = 512
	local track_age_particle_budget = 96
	local den_signs = {}
	local den_sign_count = 0
	local function emit_track_age_glyph(mark, stage)
		local age_colors = {"#777777:160", "#5c5c5c:190", "#3f3f3f:220"}
		local texture = mob_texture("default_snow.png") .. "^[colorize:" ..
				age_colors[stage]
		for dot = 1, stage do
			local offset = (dot - (stage + 1) * 0.5) * 0.11
			core.add_particle({
				pos = {x = mark.pos.x + mark.side_x * offset,
					y = mark.pos.y + 0.035, z = mark.pos.z + mark.side_z * offset},
				velocity = {x = 0, y = 0, z = 0},
				acceleration = {x = 0, y = 0, z = 0},
				expirationtime = 3.2,
				size = 0.075,
				collisiondetection = false,
				vertical = false,
				texture = texture,
			})
		end
	end
	local function emit_snow_tracks()
		if type(core.get_native_mobs_for_tracks) ~= "function" or
				type(core.add_particle) ~= "function" then
			return
		end
		local now = core.get_gametime()
		local seen = {}
		local centers = {}
		for _, player in ipairs(core.get_connected_players()) do
			local player_pos = player:get_pos()
			if player_pos then centers[#centers + 1] = player_pos end
		end
		local nearby = core.get_native_mobs_for_tracks(centers) or {}
		local emitted = 0
		for _, mob in ipairs(nearby) do
			if emitted >= 128 then break end
			if mob.guid and (mob.name == "freeminer:cow" or
					mob.name == "freeminer:sheep") then
				local pos = mob.position
				local previous = track_samples[mob.guid]
				seen[mob.guid] = true
				if previous or track_sample_count < max_track_samples then
					track_samples[mob.guid] = {pos = pos, time = now}
					if not previous then track_sample_count = track_sample_count + 1 end
				end
				if pos and previous and previous.pos and
						vector.distance(pos, previous.pos) >= 0.6 then
					local dx, dz = pos.x - previous.pos.x, pos.z - previous.pos.z
					local length = math.sqrt(dx * dx + dz * dz)
					if length > 0.05 then
						local mid = {x = (pos.x + previous.pos.x) * 0.5,
							y = math.min(pos.y, previous.pos.y),
							z = (pos.z + previous.pos.z) * 0.5}
						local ground = {x = math.floor(mid.x + 0.5),
							y = math.floor(mid.y - 0.1), z = math.floor(mid.z + 0.5)}
						local node = core.get_node_or_nil(ground)
						local def = node and core.registered_nodes[node.name]
						if def and ((def.groups and def.groups.snow and def.groups.snow > 0) or
								node.name == "default:snow" or
								node.name == "default:snowblock" or
								node.name == "default:dirt_with_snow") then
							local side_x, side_z = -dz / length * 0.12, dx / length * 0.12
							for _, side in ipairs({-1, 1}) do
								core.add_particle({
									pos = {x = mid.x + side_x * side,
										y = mid.y + 0.02,
										z = mid.z + side_z * side},
								velocity = {x = 0, y = 0, z = 0},
								acceleration = {x = 0, y = 0, z = 0},
								expirationtime = 12, size = 0.18,
								collisiondetection = false, vertical = false,
								texture = mob_texture("default_snow.png") ..
									"^[colorize:#777777:100",
								})
							end
							-- A third print ahead of the paired hoof marks points in
							-- the direction of travel without editing the snow node.
							core.add_particle({
								pos = {x = mid.x + dx / length * 0.28,
									y = mid.y + 0.02,
									z = mid.z + dz / length * 0.28},
								velocity = {x = 0, y = 0, z = 0},
								acceleration = {x = 0, y = 0, z = 0},
							expirationtime = 12, size = 0.11,
								collisiondetection = false, vertical = false,
								texture = mob_texture("default_snow.png") ..
									"^[colorize:#777777:100",
							})
							if #trail_age_marks >= max_trail_age_marks then
								table.remove(trail_age_marks, 1)
							end
							trail_age_marks[#trail_age_marks + 1] = {
								pos = mid,
								side_x = side_x,
								side_z = side_z,
								time = now,
								stage = 0,
							}
						end
					end
				end
				emitted = emitted + 1
			elseif mob.guid and (mob.name == "freeminer:rat" or
					mob.name == "freeminer:cave_rat") then
				if mob.home_is_den and mob.home and
						(mob.goal == "return_home" or mob.goal == "drop_carried_food") then
					local last_sign = den_signs[mob.guid]
					if (not last_sign or now - last_sign >= 20) and
							(last_sign or den_sign_count < 256) then
						local den_node = core.get_node_or_nil(mob.home)
						if den_node then
							local pos = {x = mob.home.x + 0.5,
								y = mob.home.y + 0.05, z = mob.home.z + 0.5}
							for i = 1, 2 do
								core.add_particle({
									pos = {x = pos.x + (i == 1 and -0.12 or 0.12),
										y = pos.y, z = pos.z},
									velocity = {x = 0, y = 0, z = 0},
									acceleration = {x = 0, y = 0, z = 0},
									expirationtime = 20, size = 0.12,
									collisiondetection = false, vertical = false,
									texture = mob_texture("default_dry_grass_1.png") ..
										"^[colorize:#775533:140",
								})
							end
							if not last_sign then den_sign_count = den_sign_count + 1 end
							den_signs[mob.guid] = now
						end
					end
					emitted = emitted + 1
				end
		end
		end
		for guid, sample in pairs(track_samples) do
			if not seen[guid] and now - sample.time > 30 then
				track_samples[guid] = nil
				track_sample_count = track_sample_count - 1
			end
		end
		for guid, last_sign in pairs(den_signs) do
			if now - last_sign > 120 then
				den_signs[guid] = nil
				den_sign_count = den_sign_count - 1
			end
		end
		local age_particles = 0
		local index = 1
		while index <= #trail_age_marks do
			local mark = trail_age_marks[index]
			local age = now - mark.time
			if age >= 12 then
				table.remove(trail_age_marks, index)
			else
				local stage = math.min(3, math.floor(age / 3))
				if stage > mark.stage and
						age_particles + stage <= track_age_particle_budget then
					mark.stage = stage
					emit_track_age_glyph(mark, stage)
					age_particles = age_particles + stage
				end
				index = index + 1
			end
		end
	end
	core.register_globalstep(function(dtime)
		track_elapsed = track_elapsed + math.min(dtime, 1)
		if track_elapsed < 1 then return end
		track_elapsed = track_elapsed % 1
		emit_snow_tracks()
	end)

end
