-- Estimate an ambient pedestrian target from mapped route space. The native
-- controller owns anchor aggregation, route-width and schedule scaling.
return function(deps)
	local bounded_count_setting = deps.bounded_count_setting
	local schedule_state = deps.schedule_state
	return function(center, anchors)
		local maximum = bounded_count_setting("fm_earth_mob_max_pedestrians", 12, 64)
		return core.native_earth_mob_population_target(anchors, maximum,
			schedule_state(center))
	end
end
