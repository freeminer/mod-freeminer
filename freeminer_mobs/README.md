# freeminer_mobs

Sample species and natural spawning for Freeminer's native mob API. This is a
separate mod in the Freeminer modpack. With the `freeminer` facade enabled, the
facade loads `fm_mobs.lua` after game content registration while preserving
Default Game's `last_mod` ordering. Without the facade, this mod loads the same
definitions from its own `init.lua`.

Game and content-pack adapters can add the `flower` group to known flower items
for native mob diets with `core.register_native_mob_flower(item_name)`. Call it
after content registration, typically from `register_on_mods_loaded`, and pass
an exact mod-qualified item or node name. For example:

```lua
core.register_on_mods_loaded(function()
	core.register_native_mob_flower("example:blue_flower")
end)
```

For nodes, the API updates both the item and node definitions, including the
native group index used by `group:flower` food selectors. It does not infer
flowers from drawtype or automatically scan other mods; each adapter must list
the exact items its content pack provides.

It registers the rat, cave rat, cave bat, rock hyrax, cow, bird, reed bird,
gull, cliff raptor, desert fox, rabbit, snow hare, dune hare, sheep, highland
sheep, cliff goat, fish, clownfish, shark, deep-water shark, wolf, snow wolf,
crack spider, cave salamander, bramble prowler, frost stalker, basalt salamander,
stone guardian, magma elemental, and named NPC, plus
`/mob_spawn`, `/mob_info`, `/mob_level`, `/mob_natural_spawning`,
`/mob_spawn_markers_recover`, and `/mob_spawn_cooldowns_recover`. Natural
spawning is enabled by
default; set `fm_mob_natural_spawning = false` to disable the default. The
command stores an explicit per-world override; `/mob_natural_spawning default`
clears it and returns to the setting. In Default Game, rats, cave rats,
rock hyraxes, cows, birds, reed birds, cave bats, rabbits, snow hares, dune
hares, sheep, highland sheep,
both wolf variants, cliff goats, cliff raptors, desert foxes, crack spiders,
deep cave spiders, cave salamanders, bramble prowlers, frost stalkers, sand scorpions, the
basalt salamander, fish, clownfish, sharks, and the deep-water shark have
natural spawn rules.
Rat neural decision models are opt-in per species through the
`fm_mob_rat_brain_mode` and `fm_mob_cave_rat_brain_mode` settings. Each species
can select FMB1, FMB2, or FMB3 with its matching `*_brain_schema` setting. Set the
world-level `fm_mob_brain_enabled = false` to force rule-based decisions and
disable inherited brains for both species; changing this setting requires a
server restart.
Other native tree profiles can share an FMB1, FMB2, or FMB3 model through their `fm_mob_<profile>_brain_mode`,
`fm_mob_<profile>_brain_schema`, and `fm_mob_<profile>_brain_model` settings. FMB1 selects the
six wildlife goals; FMB2 adds validated Hunt; FMB3 adds Follow as a separate
goal and uses an FMB3 asset. Follow is eligible only when the native mob
definition has a positive `follow_radius` and at least one follow selector
(`follow_players`, `follow_species`, `follow_factions`, `follow_groups`,
`follow_lua_entities`, or `follow_lua_groups`). FMB3 does not support inherited
brains. Profiles include `cow`, `bird`,
`predatory_bird`, `predator`, `aquatic`, `aquatic_predator`, `wander`, `npc`,
`amphibious`, `homebound`, and `generic`; each profile has its own action mask and tree
ordering. These profiles remain in rules mode unless a model is configured.
Create a zero-residual FMB2 asset with
`python3 util/fm_mob_brain_tool.py zero WORLD/mob_models/predator.fmb --schema fmb2`.
The tool can export, evaluate, and select FMB2 snapshots, replay/verify FMB2
runtime traces, extract schema-tagged datasets, and train seven-output FMB2
models with `util/fm_mob_brain_train.py --schema fmb2`.
Natural spawning makes at most 3 species/mapblock attempts, checks at most
192 mapblock offsets, and samples at most 64 candidate columns per
ten-second cycle by default. The mapblock-check budget scales with the attempt
setting from 128 to 1,024 checks. Configure
`fm_mob_spawn_attempts_per_cycle` (1–16) and
`fm_mob_spawn_probes_per_cycle` (8–512) to adjust those separate limits.
`/mob_info` reports mapblock checks and candidate columns used in the last
cycle, each limit, and how many cycles have stopped at either budget.
For nearby mobs it also reports the current safe wander destination when one
is selected, so movement traces can distinguish an active route from a pause
or a rejected destination.
`freeminer:asexual_test` is an administrator-spawn-only reproduction fixture
with no natural spawn rule. Spawn one with `/mob_spawn freeminer:asexual_test`
and feed it above the configured satiety threshold to exercise one-parent
offspring without changing ambient populations.
Desert foxes reuse the validated den search and carried-food cache with a
smaller search radius and four-item capacity. Their stone shelters may be lit,
so shaded daytime sites qualify; a fox below 70% health can rest there briefly
after a hunt. Rats and rock hyraxes retain the dark-den requirement.
Rock hyraxes use the Animalia opossum model with source stand, walk, and run
animations; their den search, threat response, and browsing behavior remain
native.
Highland sheep use the sheep model and behavior but spawn only in the
`tundra_highland` biome at or above y=47 and have a colder temperature range.
They seek a heat range of 0–14 within their home radius, with a longer response
delay and settle time than cows.
Birds browse reachable flower nodes and eat dropped flowers. Reed birds reuse
the bird model and flight behavior, eat dropped seeds and flowers, and spawn at
low density on shore soil in the humid `rainforest_swamp` and
`deciduous_forest_shore` biomes.
Snow wolves reuse wolf hunting and scavenging behavior, with a pale coat,
colder spawn range, and low-density nighttime spawning in the `taiga` and
`snowy_grassland` biomes. They seek local heat 0–22 and share the predator cap
and player-hunting setting with ordinary wolves.
Frost stalkers reuse the prowler mesh with a pale blue coat. They spawn rarely
in dark `icesheet`, `tundra`, and `tundra_highland` surfaces at night, within
heat -25–12, and hunt only targets in those icy surface biomes. Set
`fm_frost_stalker_hunt_players = false` to disable their player hunts; global
PvP and protection checks still apply.
Birds use short gravity-suspended flights to nearby supported landing spots.
When `roost_at_home` is enabled, they return to a safe perch near their saved
home from time 18000 through 6000, then resume daytime wandering within their
home radius. The time window and behavior are configurable per species.
Rabbits spawn on Default grass-covered dirt with a local population limit. Snow
hares reuse the rabbit behavior and mesh with a pale texture and naturally spawn
on snow-covered dirt or snow blocks in `icesheet`, `taiga`, and
`snowy_grassland`. They seek local heat -10–20 and flee both wolf variants.
Dune hares reuse rabbit movement, diet, growth, and fleeing with a sand-colored
texture; they spawn on sand in the `desert` and `sandstone_desert` biomes at
heat 20–100 and humidity 0–45, seek local heat 18–42, and share the regional
ground-herbivore population cap.
Cliff goats reuse the available sheep mesh and grazing profile. They jump up to
1.5 nodes, limit voluntary drops to one node, and spawn sparsely on stone in the
`tundra_highland` biome above y=47. They seek heat 0–18 and share the regional
ground-herbivore population cap; both wolf variants can hunt them.
Gulls
spawn on sand or gravel directly beside shallow shore water. Natural rats
require darkness, a roof within 16 nodes, and a loaded ground path to the surface
within 24 nodes, so open night fields are rejected. Rats return toward their
saved spawn/home point after moving more than 12 nodes away. Cave rats are
restricted to the Default Game
`grassland_under` and `deciduous_forest_under` biomes at 1–24 nodes below the
local surface, with a loaded roof no more than 16 nodes above and a reachable
surface path within 24 nodes. Rock hyraxes reuse rat den seeking but search only
within 16 nodes; a den needs a stone floor, roof, and adjacent wall. They spawn on stone in
grassland, deciduous forest, and tundra highlands, browse leaves and flowers,
and flee wolves, snow wolves, bramble prowlers, and players. Their spawn limits
are heat -5–35 and humidity 15–100; they share the
bounded small-ground population category with rats, and are capped at 20
individuals total, 2 per mapblock, and 8 per 96-node region.
The cave bat uses the available CC BY-SA bat mesh and texture from the P3
`mobs_sky` pack. Its stand, walk, and flight states use the source flap frames
30–59 at 24 fps. It reuses bounded bird flight and roosts upside down from a
checked ceiling near its saved home during the day. The ceiling and full body
clearance are revalidated while roosting; the model returns upright when it
leaves its perch. Its natural spawn rule is enabled only when `mobs_animal`
provides its configured bee prey; it uses dark `grassland_under` and
`deciduous_forest_under` caves 1–23 nodes below the surface, with overhead cover
and two clear nodes above its collision box. Without that optional mod, cave
bats can still be spawned explicitly and retain movement and roosting without
hunger or insect hunting. When `mobs_animal` is enabled, cave bats hunt its bee
entities during the night window and eat dropped honey when hungry.
The deep-water shark uses the shark model with a cold tint and seeks depths of
24–48 nodes. Its rare natural spawns require at least 24 nodes of loaded water
in `tundra_ocean`, `icesheet_ocean`, or `snowy_grassland_ocean`.
The basalt salamander is a rare warm-cave hunter of insect-group prey. It uses
the available prowler mesh with a basalt tint and spawns beside actual lava
only when the spawn probe also finds a reachable safe dry bank. Its 1.5-second
lava-contact grace is independent of ordinary hot-weather damage and survives
mob unload and reload. It seeks safe ground when contact heat exceeds its
35–90 comfort band and begins seeking immediately during the contact grace.
The salamander remains on dry ground and is not lava immune.
The magma elemental uses the available beetle mesh with a magma tint. It is a
lava-only swimmer with node-contact immunity, disabled breathing simulation,
and a 900 lava heat floor with hot damage only above 1000; water
swimmers remain restricted to water. Its natural rule selects rare deep-cave
lava pools. Live movement and habitat tuning still need gameplay validation.
When global PvP is enabled, it can hunt players in lava or near a lava pool.
For a dry player target, it routes through lava to a checked water
approach and safe dry bank before switching to ground navigation. If no safe
bank exists, it waits and retries; ordinary swimmers do not use this pursuit.
Natural spawn rules cap each species by total population, mapblock, and a
candidate-centered region; the regional limits include saved mobs as well as
active ones.
Cave rats currently share the ordinary rat's foraging, fleeing, and return-home
behavior. Rats incrementally search nearby loaded terrain for a dark, roofed,
reachable den and persist the validated location plus a fallback home. A loaded
den is rechecked for flooding, exposure, support, and roof cover; invalid dens
are abandoned and searched again. When comfortably fed, a rat can carry one
dropped food unit to the den and leave it available as an ordinary item. The
item persists with the rat across unloads and is eaten if hunger returns.
Rechecking dens after repeated route failures and crash-safe cross-mapblock item
transfers remain unfinished.
The wolf variants scavenge raw or cooked meat and can hunt native cows, sheep,
cliff goats, rabbits, snow hares, dune hares, untamed Mobs Redo animal entities
(including third-party livestock registered through its API), and
Creatura or Mobkit entities registered with `type = "animal"` or an `animal`
group. Tamed or owned prey is excluded. These framework mobs keep their Lua
entity static data and callbacks; this adapter only adds them to wolf prey
selection. The
ordinary wolf's natural spawn rule is nighttime-only, capped at
12 wolves total and one per mapblock. It stops hunting and retaliating at dawn
and returns toward its saved home when beyond its home radius. A wild wolf that
cannot reach home retires after 120 active seconds once it is over 96 nodes from
players. Player hunting is off by default. Set `fm_wolf_hunt_players = true` and
enable global `enable_pvp` to allow it; protection and the species callback are
still checked before pursuit and each bite. Wolves pause for 1.5 seconds after
acquiring prey; `hunt_warning_seconds` configures this pause per species (0–10
seconds). See the engine repository's
`doc/fm_mobs.md` for API and behavior details.

When `fm_mob_convert_legacy` is enabled (the default), supported saved mobs
whose entity definitions are absent are replaced with native species as their
blocks load. Each supported pack has its own `fm_mob_legacy_<pack>.lua` mapping
for Animalia (`animalia`, built on Creatura), Repixture (`rp_mobs_mobs`),
VoxeLibre and Mineclonia (`mobs_mc`), `mobs_animal`, `mobs`,
`mobs_monster`, `mobs_npc`, `mobs_bat`, `mobs_birds`,
`mobs_butterfly`, `mobs_fish`, `mobs_sharks`, `mobs_crocs`, `mobs_jellyfish`,
`mobs_turtles`, and `mob_horse`. Crocodile variants become the
native swamp ambush predator, and sand monsters become native sand scorpions.
Old `mobs:lava_flan` and Mobs Monster lava and obsidian flans become magma
elementals. Dirt, tree, mese, and dungeon monsters, plus land guards, become
stone guardians; Oerkki become frost stalkers; fire spirits become magma
elementals; pandas become savanna grazers. These broad substitutions lose
pack-specific appearance, habitat, attacks, drops, taming, and exact behavior.
Bees become cave beetles, and chickens and penguins become generic native birds.
Horses become native horses using the bundled legacy mesh and texture, but lose
mounting, taming, saddles, horseshoes, and legacy inventory/equipment state.
Butterflies and turtles retain bundled models; butterflies lose skin variants
and capture behavior, while turtles lose taming, hiding, and sea-turtle-specific
behavior. Jellyfish retain their model but become non-aggressive swimmers and
lose their sting. Animalia's frog, song bird, fox, rat, turkey, sheep, horse,
chicken, wolf, grizzly bear, reindeer, cow, tropical fish, opossum, owl, pig,
bat, and cat each map to the closest available native profile. The grizzly bear
maps to the native wolf, so its appearance, habitat, attacks, drops, taming, and
other pack-specific behavior are lost. Repixture's walker, boar, mine turtle,
sheep, and skunk also have native role replacements; the mine turtle loses its
explosion and inventory behavior. Repixture villagers become ambient citizens
and lose their work and village state. VoxeLibre and Mineclonia's `mobs_mc`
pack maps all 76 registered entities to native analogues. This includes bosses
and hostile mobs that become smaller, simpler native predators or elementals
and lose their original attacks, abilities, equipment, drops, trading, and
progression. Its villagers also become ambient citizens, losing their
profession, trades, equipment, and village state. Mobs NPC and Mobs NPC trader
variants become Freeminer ambient citizens, not village residents; their trades
and original inventory are lost.
These adapters do not restore dropped inventory or mod-specific state.
An active original definition takes precedence. The conversion
attempts to retain saved health and facing direction; ownership, inventory,
colors, age, and other custom state are not retained. Converted wildlife counts
as wild native population; mapped NPCs use their native managed categories. If
native creation fails, the original payload is retained and retried. The first
failed attempt for each placeholder is reported to the server log with the
native spawn failure reason; retries remain quiet to avoid log spam.
Retries share a queue capped at four conversions per 0.25 seconds, or 16 per
second. At most 1,024 placeholders can wait in memory; overflow placeholders
retry after ten active seconds, avoiding an unbounded queue when a large region
activates many legacy mobs at once.
Migration bypasses species and spatial spawn quotas because it replaces
already-active objects one-for-one. Trusted migration also bypasses the native
active-object cap; ordinary and natural native spawning remain capped.
Replacement is not an atomic disk transaction, and independent object saves
can still lose a mob if neither record survives. When both the placeholder and
native replacement survive a restart, the saved source GUID lets the converter
find it among active native mobs even after it has moved, then remove the
placeholder without inserting a second native mob. `/mob_info` shows
the source GUID while this migration marker is present. Set
`fm_mob_convert_legacy = false` to disable conversion.

When `mob_edges` loads before Mobs Redo, its spawn adapter suppresses natural
spawns for the rat, cow, white sheep, bunny, bat, gull, small and large birds,
clownfish, tropical fish, and shark sizes when the matching native definition
and spawn rule are registered. Eggs and explicit spawns remain available.
Other Mobs Redo species, Creatura entities, and Mobkit entities continue on
their ordinary Lua entity and static-data paths.

Wolves also opt into pack hunt assistance. Within 16 nodes, a wolf can join an
ally's active hunt when the prey matches its own configured selectors. The
normal home leash, hunting time window, target visibility, protection, and PvP
checks still apply.

The cave crack spider pauses briefly before a player hunt and plays its
licensed warning sound. Both it and the player must remain below a walkable
roof within 16 nodes and inside the allowed cave biomes. Its cue is emitted
only once when a warning starts.

The deep cave spider reuses the spider mesh with a darker tint. It spawns
rarely at depths 24–95 in dark grassland and deciduous-forest caves, and shares
the cave-hostile population cap with crack spiders. Player hunting is off by
default; `fm_deep_cave_spider_hunt_players = true` enables target selection
only when both spider and player are in those deep cave biomes, and the target
are at depths 24–95, below a walkable roof within 16 nodes, and the target is
in light below 8. Global PvP and protection checks still apply.

The deep crawler is the 96–255-node cave tier. It reuses the licensed spider
mesh with a darker, smaller texture profile, spawns only in very dark covered
grassland or deciduous-forest caves, and has a low per-region cap. Player
hunting is disabled by default; `fm_deep_crawler_hunt_players = true` enables
selection only when both hunter and player remain in the same cave biome and
depth band, below light 6 and under a walkable roof within 24 nodes. Global PvP
and protection checks still apply.

The stone guardian is a rare 256–511-node cave tier. It reuses the spider
profile, has a regional-band gate of 4 or higher, and only spawns where a
bounded 3×3 floor sample contains natural stone and a 5×5×3 chamber is clear.
Default Game stone and stone-bearing nodes are recognized; other mods can add
`mob_natural_stone = 1` to natural rock nodes. Its population is capped at one
per region. Player hunting is off by default;
`fm_stone_guardian_hunt_players = true` enables it only in the matching deep,
dark cave habitat, with global PvP and protection checks still in force.
It plays the existing cave-warning sound for a two-second windup, then retreats
for 2.5 seconds after each bite. Both prey and player hunts are constrained to
a 20-node radius around its saved spawn home, keeping the guardian in its
chamber territory. Natural spawning reserves one fixed 384-node cell per
guardian landmark. Its persistent marker stays reserved while the guardian is
unloaded and its identity cannot be checked. Confirmed removal starts the
configured six-hour cooldown, after which that cell can receive a replacement.
The guardian uses the stone monster's punch frames 40–63 at 40 fps for each
native bite.

The cave salamander is amphibious: it walks on dry cave ground, swims through
safe water when its full body fits, and breathes in both media. It hunts cave
beetles near water and flees cave predators into a safe pool that the pursuer
cannot fit through. Its natural rule requires a dark covered cave at depth
24–95 with adjacent water and uses the shared cave-hostile population cap.
It reuses the available cat mesh and has no dedicated salamander asset.

The shallowest cave hostile is `freeminer:crack_spider`. It uses the CC BY-SA spider
model and grey texture listed in `ASSET_LICENSE_SPIDER.txt`; its natural rule
targets dark Default Game caves 1–23 nodes below the local surface, in the
grassland and deciduous-forest underground biomes. It hunts throughout the day
and night but has a short pursuit leash, and only pursues while both spider and
player remain below the local surface in the supported underground biomes.
Player hunting is off by default; set
`fm_spider_hunt_players = true` and enable global `enable_pvp` to allow it.

The first surface hostile is `freeminer:bramble_prowler`. It uses the available
Oerkki mesh, texture and sound listed in `ASSET_LICENSE_OERKKI.txt`. It spawns
rarely on dark grassland or deciduous-forest surfaces at night and warns before
chasing eligible players. A target can break pursuit by reaching a lit area,
leaving the supported biomes, or going underground. Player hunting is enabled by default for
this species; set `fm_bramble_prowler_hunt_players = false` to disable target
selection. Global `enable_pvp` and protection checks still control player
damage. Surface pursuit ends when either the prowler or player leaves the
supported biomes and surface band.

The sand scorpion reuses the available spider mesh with a sand-brown tint. It
spawns rarely on dark desert sand at night in the `desert` and
`sandstone_desert` biomes. Player hunting is disabled by default; set
`fm_sand_scorpion_hunt_players = true` to enable target selection, subject to
global PvP and protection checks. It only pursues while both hunter and target
remain at the desert surface on loose sand.

Native cows drop `freeminer_mobs:raw_beef`, which belongs to the
`food_meat_raw` group and can be collected or scavenged.
Adult cows can breed after each reaches 85% satiety. A birth costs each parent
20% of its hunger maximum, waits five active minutes after the adults meet,
has a 3600-second cooldown, and creates a level-1 calf. Wild cows are eligible;
natural spawning and births share limits of 64
cows per population and 3 per mapblock. Cows inherit two-allele size, speed, and
metabolism traits with bounded mutation; these affect physical scale, walking
speed, and hunger drain. `/mob_info` reports the alleles and expressed values.

The rat, cow, and bird use assets copied from the P3 `mobs_animal` mod. The
renamed cow assets (`fm_mob_cow.*`) are by sirrobzerrone (CC0), and the bird
assets (`fm_mob_bird.*`, originally `mobs_chicken.*`) are by JK Murray and
sirrobzerrone (CC0). The rat model and texture (`fm_mob_rat.*`, originally
`mobs_rat.b3d` and `mobs_rat2.png`) are by Melkor; the source license lists
them as “CCPL” without specifying a version. The original attribution and
license notice is retained in `ASSET_LICENSE.txt`.

The rabbit uses ExeterDad's CC0 bunny model and texture. The sheep uses the
Krupnov Pavel/PilzAdam model and Summer Field textures; see `ASSET_LICENSE.txt`
for the source's stated terms. The NPC uses MirceaKitsune's CC BY-SA 3.0 model
and Astrobe's CC0 texture; see `ASSET_LICENSE_NPC.txt`. The gull, fish, and
shark assets are by Sapier and are CC BY-SA 3.0, with shark texture changes by
blert2112; their original notices are retained in the corresponding
`ASSET_LICENSE_*.txt` files.

The desert fox uses the Animalia fox model and texture by ElCeejo, licensed
under MIT; the license and source attribution are retained in
`ASSET_LICENSE_FOX.txt`. Its stand, walk and run animations use the frame
ranges and speeds defined by Animalia for that model.

Wolves use the Animalia wolf model and first wolf texture by ElCeejo, licensed
under MIT; source attribution and the license are retained in
`ASSET_LICENSE_WOLF.txt`. Their stand, walk and run animations use Animalia's
frame ranges and speeds. The snow wolf uses the same model with a pale tint.

The stone guardian uses the stone monster mesh and CC0 texture. The magma
elemental uses the lava flan mesh and texture under CC BY-SA 3.0; both models
use their source stand and walk animation ranges. The guardian also plays the
stone monster's source punch frames for its native attacks. See
`ASSET_LICENSE_STONE_GUARDIAN.txt`, `ASSET_LICENSE_MAGMA.txt`, and the retained
source attribution list in `ASSET_LICENSE_MONSTER.txt`.

The cave salamander uses the Animalia tree frog model and texture under MIT,
with a muted cave-green tint and the source stand, walk, and run frame ranges.
Its source notice is retained in `ASSET_LICENSE_SALAMANDER.txt`.

The rock hyrax uses the Animalia opossum model and texture under MIT, with a
rock-brown tint and the source stand, walk, and run frame ranges. Its source
notice is retained in `ASSET_LICENSE_HYRAX.txt`.

The cliff raptor uses the Animalia owl model and texture under MIT. It uses
the owl's source stand, flight, and fly-punch attack frame ranges; its
provenance and license are retained in `ASSET_LICENSE_RAPTOR.txt`.

The native city cat uses the Jordach/BFD kitten mesh and four textures under
WTFPL; the source notice is preserved in `ASSET_LICENSE_CAT.txt`. Cats hunt
native rats and cave rats. The Earth mod can spawn them sparsely from mapped
street anchors; `fm_earth_mob_cats` and `fm_earth_mob_max_cats` control that
population.

Fish spawn naturally in water columns 1–8 nodes deep. Clownfish use a separate
low-density rule in warm `rainforest_ocean` water of the same depth. Ordinary
sharks spawn rarely in `rainforest_ocean` and `savanna_ocean`, where the water
column is 8–24 nodes deep; the deep-water shark has its own low-density rule for
cold-ocean biomes with at least 24 nodes of water and seeks depths 24–48 nodes
below the surface. All use the same world spawn budget and aquatic population
limits. The complete collision box must remain in loaded, safe water, and the
usual protection, active-block, player-distance, climate, and collision checks
still apply. `/mob_spawn` also requires every
node covered by a swimmer's collision box to be loaded, safe water before
placing it. Fish and sharks use direct
steering in open water and a bounded, asynchronous 3D water route around
obstructions. Fish tolerate 10 seconds out of safe water, then take 1 HP per
second; sharks tolerate 5 seconds, then take 2 HP per second. Each species can
tune these values with `out_of_water_grace` and `out_of_water_damage`; reaching
safe water resets the exposure timer. Player hunting is opt-in with
`fm_shark_hunt_players = true`; the player must be in water with full-body
shark clearance, and global PvP and protection checks still gate bites.
