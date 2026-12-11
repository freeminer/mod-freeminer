-- Highland raptor species derived from the shared bird flight profile.
return function(core, wolf_food_items)
-- A small highland predator uses the existing bird flight profile and only
-- hunts wildlife, keeping player combat outside this first raptor pilot.
local cliff_raptor = table.copy(core.registered_native_mobs["freeminer:bird"])
cliff_raptor.initial_properties = table.copy(cliff_raptor.initial_properties)
cliff_raptor.initial_properties.mesh = "fm_mob_cliff_raptor.b3d"
cliff_raptor.initial_properties.collisionbox = {-0.4, -0.75, -0.4, 0.4, 0.2, 0.4}
cliff_raptor.initial_properties.selectionbox = {-0.45, -0.8, -0.45, 0.45, 0.25, 0.45}
cliff_raptor.initial_properties.visual_size = {x = 10, y = 10}
cliff_raptor.initial_properties.textures = {"fm_mob_cliff_raptor.png"}
cliff_raptor.animation_idle_start = 1
cliff_raptor.animation_idle_end = 60
cliff_raptor.animation_idle_fps = 20
cliff_raptor.animation_walk_start = 1
cliff_raptor.animation_walk_end = 60
cliff_raptor.animation_walk_fps = 20
cliff_raptor.animation_flight_start = 71
cliff_raptor.animation_flight_end = 89
cliff_raptor.animation_flight_fps = 30
cliff_raptor.animation_attack_start = 131
cliff_raptor.animation_attack_end = 149
cliff_raptor.animation_attack_fps = 20
cliff_raptor.animation_attack_duration = 0.9
cliff_raptor.home_radius = 48
cliff_raptor.flight_distance = 16
cliff_raptor.flight_duration = 5.5
cliff_raptor.flight_cooldown = 12
cliff_raptor.food_items = wolf_food_items
cliff_raptor.food_nodes = {}
cliff_raptor.food_hunger = 30
cliff_raptor.hunger_initial = 70
cliff_raptor.hunger_drain = 0.08
cliff_raptor.starvation_damage = 0.2
cliff_raptor.hunt_species = {
	"freeminer:cave_rat", "freeminer:rat", "freeminer:rabbit", "freeminer:snow_hare"
}
cliff_raptor.hunt_radius = 12
cliff_raptor.hunt_reach = 1.25
cliff_raptor.hunt_damage = 2
cliff_raptor.hunt_interval = 2.5
cliff_raptor.hunt_duration = 10
cliff_raptor.hunt_warning_seconds = 0.8
cliff_raptor.hunt_leash = 14
cliff_raptor.hunt_when_satiated = false
cliff_raptor.spawn_min_level = 2
cliff_raptor.spawn_max_level = 4
cliff_raptor.spawn_min_temperature = -10
cliff_raptor.spawn_max_temperature = 24
cliff_raptor.spawn_max_population = 8
cliff_raptor.spawn_max_per_block = 1
core.register_native_mob("freeminer:cliff_raptor", cliff_raptor)

end
