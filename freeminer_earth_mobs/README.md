# Earth mob pilot

This mod is active only in the Earth game with Earth mapgen. It caches a
bounded set of generated anchor hints in mod storage and can spawn a small pilot
population of native pedestrians from validated street anchors. It also admits
wild rabbits, sheep, and cows at checked mapped meadow or grassland anchors,
with default local caps of four rabbits, three sheep, and three cows. Missing animals can
respawn after the configurable
`fm_earth_mob_wildlife_respawn_seconds` delay (1800 seconds by default), starting
when an empty site is observed nearby.
Placement rechecks grass,
protection, clearance, and the species temperature range, and respects the
global `fm_mob_natural_spawning` switch. The anchor schedulers disable the
generic rabbit, sheep, and cow spawn rules before starting their respective
populations; rat and bird rules are similarly handed off to mapped street and
park schedulers. Mapped populations use Earth caps. If a rule or the
policy API is unavailable, the affected anchor population is skipped and an
error is logged without aborting server startup. The cache keeps
up to 512 generated chunks, loads nearby chunks as players move, and restores the
most recent 128 chunks at startup. This preserves recently indexed terrain across
server restarts. When enabled, background recovery rebuilds missing hints near
connected players, including chunks that are not loaded. An administrator can
run `/earth_mob_rebuild_anchors` while standing in a generated Earth chunk
to rebuild that chunk's source hints on an emerge worker. The worker uses a
temporary voxel buffer and does not commit map nodes or run `on_generated`; the
mod validates and persists the resulting anchors through the normal cache path.
For a bounded batch, `/earth_mob_rebuild_district [horizontal_radius] [vertical_radius]`
scans mapgen chunks nearest-first around the administrator, with horizontal
radius 0–7 and vertical radius 0–1, subject to a hard limit of 256 chunks. It
processes one chunk at a time, reports progress, and validates and persists
every result through the same cache path. Its bounded queue and progress
counters are saved in mod storage; after restart, it retries the in-flight
chunk and continues without scheduling completed chunks again. The checkpoint
is tied to the anchor cache identity and is discarded if its mapgen or source
configuration changes. Anchor data is written before its index entry; a storage
failure keeps the rebuild on that chunk for retry. The per-batch cap bounds the
stored queue and total work, including when a vertical radius is requested.
`fm_earth_mob_anchor_background_rebuild` defaults to `true` and backfills old
mapgen chunks gradually near connected players. Set it to `false` to disable
automatic local recovery. It queues missing mapgen chunks within
`fm_earth_mob_anchor_background_radius` (default 3, maximum 10) in nearest-first
order, capped at 64 chunks per batch. Missing chunks are reconstructed by the
read-only worker without loading or changing their mapblocks. The scan center
rotates across connected players so one district cannot monopolize recovery.
The queue and progress persist across restart, and
each checkpoint is accepted only after an exact mod-storage read-back. The
in-flight chunk is retried if the server stops. It submits one worker at a
time through the existing rate limit, works independently of citizen and
wildlife spawning, and pauses new work while an administrator rebuild batch is
active. Empty anchor results are cached too, so completed chunks are not
rebuilt on every interval. Use the explicit district command for a larger
bounded administrator rebuild. A chunk that returns a worker or validation error is
retried up to three times, then stored for another pass after a one-hour
cooldown. At most 64 failed chunks are retained for later retry.
Use `/earth_mob_rebuild_status` with server privilege to see active work,
remaining chunks, deferred failures, and the next retry time. If the retry list
is full, the omitted chunk is reported in the server log.
This can take time while the worker reads or
downloads matching Arnis source tiles. The versioned cache identity includes
Earth mapgen settings, seed, Arnis projection and source settings, and
`fm_earth_mob_source_revision`. Bump that revision
after refreshing or replacing the OSM/map source to discard stale hints. Citizen
source IDs are recorded in mod storage. If a restart occurs after an NPC is
saved but before its marker, the next matching anchor activation uses the NPC's
saved home position to restore the marker instead of duplicating the citizen.
Each tracked citizen's GUID is mapped back to its source marker. The NPC death
callback marks only that matching source as missing, and the same configured
wildlife respawn delay applies before a replacement can spawn. Local scan absence
does not retire citizens because their routes can take them beyond the scan area.
The exporter assigns each street, pasture, and semantic source column to the
single vertical mapgen chunk containing its nominal standing node, independent
of vertical generation order. The cache also withholds conflicting source IDs
if duplicate hints are encountered, preventing ambiguous spawns while a stale
or overlapping batch remains cached; this safeguard does not rewrite or merge
the conflicting batches.
The exporter excludes pedestrian ways omitted by the selected road-detail
mode and does not export street hints in terrain-only or blueprint modes. On
flat GeoTerrain/GeoOnly generation it also exports a checked center anchor for
mapped meadows and grasslands (`kind=5`) and bounded approaches to public parks,
recreation grounds, and gardens (`kind=3`). Set `fm_earth_mob_wildlife = false`
to disable mapped wildlife or set a species cap to zero to disable that local
population. Sheep, cows, and rabbits use `fm_earth_mob_sheep`,
`fm_earth_mob_max_sheep`, `fm_earth_mob_cows`, `fm_earth_mob_max_cows`, and
`fm_earth_mob_max_rabbits` for pasture populations.
When mapped pasture anchors are absent, `fm_earth_mob_unmapped_rabbits` (default
`true`) allows sparse rabbit spawning on loaded natural forage terrain. It uses
stable 64-node terrain cells, skips cells near mapped pastures, and shares the
Earth rabbit cap, climate, collision, marker and respawn checks. Set it to
`false` to require mapped pasture anchors.
Regional snow hares, dune hares, and desert foxes use mapped pasture anchors
with source-latitude gates and independent caps. Configure them with
`fm_earth_mob_snow_hares`, `fm_earth_mob_max_snow_hares`,
`fm_earth_mob_snow_hare_min_abs_latitude`, `fm_earth_mob_dune_hares`,
`fm_earth_mob_max_dune_hares`, `fm_earth_mob_dune_hare_max_abs_latitude`,
`fm_earth_mob_desert_foxes`, `fm_earth_mob_max_desert_foxes`, and
`fm_earth_mob_desert_fox_max_abs_latitude`. Mapped highland pasture can also
support cliff goats when source coordinates exist, standing elevation is at
least `fm_earth_mob_cliff_goat_min_elevation` (47 by default), the native slope
is 1–3, and nearby unprotected natural rock is exposed to the checked pasture.
The probe includes all nine pasture candidates and requires their usual forage,
climate, support, clearance, protection, and physical-occupancy checks. Missing
slope or rock data defers admission. Configure this population with
`fm_earth_mob_cliff_goats` and `fm_earth_mob_max_cliff_goats` (two by default).
Version-5 exports add wetland kind 8 and coast kind 9 approaches from the same
OSM ways. At most 16 shore hints per chunk use checked generated land with
standing clearance. Reed birds then require soil and adjacent non-lava water
at freshwater shores; gulls require adjacent water and sand or gravel at coast
anchors. Both use native water geometry, climate, collision, occupancy, marker,
and respawn checks. Configure them with `fm_earth_mob_reed_birds`,
`fm_earth_mob_max_reed_birds`, `fm_earth_mob_gulls`, and
`fm_earth_mob_max_gulls`. Wetland and coast anchors also admit underwater fish
from nine nearby horizontal positions at each of three vertical levels. Reed
fish require depth 1–5 and clownfish depth 1–8 through the native depth probe.
Their full collision box must contain safe non-lava water, their swim profile
must be available, and unloaded terrain, damage, protection, and physical
occupancy reject the candidate. Configure fish with `fm_earth_mob_reed_fish`,
`fm_earth_mob_max_reed_fish`, `fm_earth_mob_clownfish`, and
`fm_earth_mob_max_clownfish`.
Cats and rats spawn sparsely from mapped street anchors; city birds
spawn from mapped park approaches. These schedulers use the global native-
spawning switch, separate source-keyed markers, and local caps. Configure them
with `fm_earth_mob_cats`, `fm_earth_mob_max_cats`, `fm_earth_mob_rats`,
`fm_earth_mob_max_rats`, `fm_earth_mob_birds`, and `fm_earth_mob_max_birds`.
Earth disables the generic bird spawn rule after the mapped park scheduler is
ready, preventing two population authorities from spawning the same species.
This handoff is limited to flat Earth with GeoTerrain or GeoOnly Arnis modes;
curved projections and other generation modes keep the generic cow, rabbit,
regional hare, desert fox, cliff goat, reed bird, gull, reed fish, clownfish,
sheep, rat, and bird rules enabled because their
mapped anchors are unavailable.
Earth anchor climate checks use each native species definition's temperature
range and, when narrowed from the defaults, humidity range. Missing required
climate data rejects that candidate just as it does in the generic scheduler.
The first regional hare and desert-fox pilots use the existing checked pasture
anchors and geographic latitude gates. Cliff goats extend those anchors with
live highland, shore, and underwater habitat checks; broader water-body
coverage and live restart validation remain unfinished. Bump
`fm_earth_mob_source_revision` and regenerate affected mapchunks when anchor
export rules change.
Use `/earth_mob_anchor_info` with server privilege to inspect a nearby source ID,
map revision, projected and geographic position, site check, bounded route
result, and known spawn gates with a current refusal reason where available.
Street anchors report cat and rat gates separately; park anchors report the
mapped bird gate. Pasture marker reasons match the spawner's active, missing,
and pending recovery behavior, including malformed or future-dated pending
timestamps. The pasture spawn gate and its diagnostic use the same nine-cell
candidate probe for clearance, pasture substrate, and species climate. Integer
population, respawn, schedule, commute, and venue settings
reject non-finite values and clamp to their documented bounds.
When no cached anchor is within 128 nodes, the command also reports the current
terrain-based rabbit fallback candidate and its spawn refusal reason, if one is
available at the player's position.
Citizens only spawn when two clear street anchors on the same mapped pedestrian
way or at the same generated elevation have a native ground path between them;
bridge and tunnel ways retain their own route identity, and ambiguous generated
surfaces are omitted. Food and workplace approaches inherit a nearby street way
identity. Shared OSM nodes keep separate bounded route lists for each
pedestrian layer. Distinct walkable decks get separate route anchors, so one
layer's ways cannot consume another layer's junction limit. Each deck exports
up to eight connected pedestrian ways. A cross-layer connector is considered at
a shared OSM node only when generated standing positions share X/Z and differ
by at most one Y node; the native ground-path check still decides whether an
actual leg can use it.
Citizens build a bounded route component from up to 2,048 available anchors
within 256 nodes by default, configurable from 512 to 4,096 with
`fm_earth_mob_route_graph_anchor_limit`, loading up to 128 persistent chunks
by default on a cache miss, sampled across the search radius (configurable from
16 to 256 with
`fm_earth_mob_route_graph_batch_limit`). The persistent graph and workplace
search horizon defaults to 1,024 nodes and can be raised to 4,096 with
`fm_earth_mob_route_graph_search_radius`; increase the commute radius separately
with `fm_earth_mob_commute_radius`. Longer searches only use already cached
anchor batches and still require mapped route connectivity and a live native
path check. The component retains up to half as many
route IDs, with a 512 minimum and 2,048 maximum. Casual roaming remains local;
workplace targets use the commute radius, and every waypoint rechecks native
path reachability. Cached street anchors are scanned from the first 16,384
candidates examined (local anchors first, then cached batches by distance band,
ordered by distance to their chunk bounds within each band). Selection reserves
up to one eighth of the anchor budget in each of eight distance bands spanning the configured
search radius, then fills unused capacity with the nearest remaining anchors.
Stable source-key tie-breaking
makes the selected set repeatable and gives farther connected districts room
in the graph.
Workplace trips and nighttime, dinner, urgent-meal, and lunch-fallback home returns advance through connected street anchors with native path checks on every leg. Home-return legs skip recently blocked positions for 30 seconds and are canceled when their schedule purpose ends. Indoor bed and shelter searches wait until the citizen is within 18 nodes of home. Venue discovery now uses a separately bounded
`fm_earth_mob_venue_radius` (128 nodes by default, 10–1,024) for market,
food, park, weekend, and lunch candidates. Cached connected districts can
supply candidates beyond the short roaming radius; it never exceeds the
persistent route-search cap. Disconnected anchors without a usable route
component retain the previous local fallback, and every selected target still
passes live site, opening-hours, seat, and native path checks. Validation of
parallel decks and ramps at shared coordinates remains unfinished and manual.
Citizens are limited to a density- and schedule-aware target, capped at 12 active pedestrians near the selected player by default. The estimator samples at most 128 nearby street hints, allows about one new resident per four approaches, and treats distinct mapped way IDs separately from repeated samples along one road. Low-route or small sampled areas target at most four residents. Nighttime new admissions use 50% of that target and weekend admissions 75%, without retiring existing residents. These are route-space estimates, not preapproval: every insertion still requires valid street destinations and a native path. During weekday daylight they walk between validated street anchors within 9 nodes of their saved home approach. Outdoor approaches to
`railway=station/halt/tram_stop`, `public_transport=station`, and
`amenity=bus_station` create typed transit commutes. Passengers wait at the
checked outdoor approach during the work window and return home afterward;
vehicle rides and unverified station interiors are not simulated. `landuse=farmland`
also supplies farm-work anchors after the source polygon centroid and generated
field floor pass safe soil or farmland checks. Farmers use a bounded pedestrian
approach weekdays from 06:00 to 18:00 and return home afterward; they do not
construct farms or change crops. Transit and farm approaches preserve their
mapped route identity. Between about 08:00 and
16:00, with start times staggered by a stable per-home delay of up to
`fm_earth_mob_commute_stagger_minutes` (20 by default), they route to a reachable
mapped office, shop, school, hospital, library, post office, station, farm field, or marketplace
approach within `fm_earth_mob_commute_radius` nodes of home (128 by default,
configurable up to `fm_earth_mob_route_graph_search_radius`). Longer trips
advance through connected street anchors;
each leg must pass live site and native ground-path checks before assignment.
If a workplace exports OSM
`opening_hours`, citizens use it to choose open destinations and leave a
workplace when it closes; missing or unsupported schedules remain permissive.
Each resident's preferred category is selected deterministically from typed
workplaces on compatible nearby routes and saved by home key; if none are
indexed, the stable home preference and legacy untyped anchors remain available.
During the lunch window they can
leave work for a mapped food venue and then return. Set
`fm_earth_mob_workplaces = false` to disable work trips. On configured weekend
days they use a shorter 6-node radius and later hours. At night they return to
a verified bed-side position when one is available, otherwise to their home
approach, and hold a stationary native task to prevent generic wandering. A threat can still interrupt
that rest task. When a nearby loaded bed is reachable inside a roofed room, a citizen holds a
short-lived reservation by home identity and rests at a clear position beside it; otherwise the
sidewalk approach remains the fallback. At a nighttime rest position, the citizen
is hidden when no player is within `fm_earth_mob_sleep_visibility_radius` (64
nodes by default); it becomes visible again when a player approaches or the rest
period ends. Set `fm_earth_mob_hide_sleeping_residents = false` to keep sleepers
visible. Rain shelter and interrupted rest do not hide citizens. The pilot does
visible. At settled nighttime rest, the citizen plays the existing model's
lying-down frames 162–166 when its native task has arrived and horizontal
movement is negligible. Movement, roosting and attacks take priority. Rain
shelter and interrupted rest do not use the pose. The schedule reapplies it
after reload; no additional persistent animation state is stored. When Freeminer's optional weather API is available, local
rain at or above `fm_earth_mob_rain_threshold` (0.6 by default) also sends them
home until it eases. During rain they prefer a reachable bed room, then a
bounded loaded search for a roofed room even when no bed is present; if neither
is available, they use the home approach. Set
`fm_earth_mob_rain_shelter = false` to disable this response; without the
weather API, citizens keep their calendar routine. The shelter scan uses the
native wide-position query, so Earth homes beyond signed-16-bit coordinates do
not lose this behavior.
Existing citizens are reattached by matching their saved GUID and GUID index to
the persisted source-anchor record; home coordinates alone are not treated as
unique. A missing GUID index is restored only from one exact, unique record, and
legacy markers recover only when one citizen anchor matches the saved home. The
matched anchor restores its route IDs, preserving deck constraints. Route
steering is process-local, so after restart it resumes when the matching cached
region is loaded near a player. Population scans release a route task when its
record later identifies another anchor or a missing citizen; failed storage
reads defer that check. Set `fm_earth_mob_citizens = false` to disable them or change
`fm_earth_mob_max_pedestrians` to adjust the local cap (zero disables
spawning). `fm_earth_mob_schedule = false` keeps the daytime walking behavior
throughout the day cycle. `fm_earth_mob_weekday_origin` offsets the world day
number and `fm_earth_mob_weekend_mask` selects weekend days with bits 0 through
6. With `fm_earth_mob_local_solar_time` enabled (default), a resident's OSM
home longitude shifts schedule, meals, market days, and opening-hours checks
relative to `fm_earth_mob_clock_longitude` (default 0°). This is local mean
solar time; it does not apply political timezones or daylight-saving changes.
Residents without a mapped longitude use the global world clock. Marketplace
workplaces receive their own stable resident preference;
`fm_earth_mob_market_day` selects their weekly shift day and, when selected by
`fm_earth_mob_weekend_mask`, their shopper day (Monday=0 through Sunday=6,
Sunday by default). Market workers use the mapped marketplace
opening hours, arrive from about 08:00 with the configured per-home stagger,
and finish the shift around 13:00. Weekend residents without an active work trip can
visit an open market in a stable 08:00–10:45 window. Right-clicking a mapped
Earth citizen gives their usual work or walking hours and a short hint to the
nearest reachable mapped park, food venue, shop, marketplace, station, or field, with distance
and X/Z offset. The destination must pass current site and native path checks;
this does not start an escort. A market seller opens the trade interface while
on shift. The
persisted per-market visitor cap is `fm_earth_mob_market_stalls`. On weekdays,
a stable home-keyed
cohort of residents whose mapped preferred workplace is retail or food can work
an evening shift from 16:00 to 22:00. They follow the venue's mapped opening
hours, return home after closing, take a dinner break at home, and may interrupt
the shift for an urgent meal. Rain shelter takes priority.
`fm_earth_mob_evening_workplaces` enables this behavior, and
`fm_earth_mob_evening_worker_percent` selects the cohort size (20 by default,
0–100). During an open marketplace shift, right-click the market worker to buy
one configured sale stack. Four offer, price, and purchase-count setting groups
(`fm_earth_mob_market_offer_N`, `fm_earth_mob_market_price_N`, and
`fm_earth_mob_market_stock_N`) configure the catalog. Stock is finite and saved
per mapped marketplace. Changing an offer or its stock limit resets that
market's catalog stock. Invalid item settings disable that offer. A server
administrator can stand within eight nodes of a mapped market and run
`/earth_market_restock` to restore its configured stock. Purchases record exact
player inventory changes and market stock before applying either side; an
interrupted purchase is reconciled when its buyer rejoins. Conflicting player
inventory edits leave the market paused for operator review. Ambient citizens have native hunger
with starvation damage disabled. When
satiety is at or below `fm_earth_mob_meal_hunger_limit` (70 by default), each
citizen can receive one simulated meal per day window. If satiety falls to
`fm_earth_mob_early_meal_hunger_limit` (30 by default), a missed meal can be
brought forward during a safe pause at home; the early threshold is capped by
the normal meal limit. Both settings accept 0–100. The separate
`fm_earth_mob_emergency_meal_hunger_limit` (10 by default, configurable from
0–30) lets a resident whose satiety reaches a critical level return home
outside meal hours. This applies when the resident has no active workplace,
weekend, or lunch trip to finish; a blocked route is retried after a delay.
Breakfast and dinner are served at the saved home approach. During the
lunch window, citizens use a mapped café, restaurant, food court, fast-food
venue, or bakery when it has a verified nearby street approach and clear native
ground path. `fm_earth_mob_cafe_seats` limits lunch and weekend outing
reservations per venue (2 by default); day-scoped reservations include
unloaded citizens and survive restart. Venue candidate filtering for kind,
radius, route-component membership, and park opening hours runs in native C++;
Lua only supplies the bounded cached entries and retains a safe fallback when
the binding is unavailable. A full or unreachable venue falls back
to the citizen's home. An administrator can connect a mapped food venue to a
stock chest with `/earth_mob_stock_register <venue_key> <x> <y> <z>`. Use
`/earth_mob_anchor_info` to identify a nearby venue (`kind=6`); its key is
`6:<source_type>:<source_id>`. The chest must be within 25 nodes of that mapped
venue, loaded, unprotected, and have a 1–64 slot inventory list. Only the chest
owner can register an owned chest. Lunch consumes one item the NPC can eat from
that inventory; an empty or unavailable registered chest does not grant an
ambient meal. `/earth_mob_stock_unlink <venue_key>` removes the association and
waits until pending meal withdrawals have been reconciled. The withdrawal
records the exact before/after stack and uses the citizen's native food receipt,
so retries after a restart do not feed the same meal twice. Unregistered venues
and home meals retain the ambient meal behavior. If a citizen dies with a
stock-backed meal pending, retirement settles that meal window before clearing
the receipt, avoiding a second meal for a replacement citizen. Chest inventory
and mod-storage checkpoints are separate engine records, so this is replay
protection rather than a cross-record atomic commit. Set
`fm_earth_mob_meals = false` to disable meals. When OSM supplies `opening_hours`,
the lunch pilot honors common weekday/time ranges, overnight ranges, closed
days, `open`, and `24/7`; missing or unsupported schedules leave the venue
available.

Mapped public parks, recreation grounds, and gardens also retain bounded OSM
`opening_hours`. Weekend outings consider a park only while it is open; missing
or unsupported schedules leave it available. A citizen leaves a mapped food
venue or park when its schedule closes during an outing and releases its seat.
Citizens who meet within four nodes at the same weekend venue form a mutual
friendship keyed by their stable home anchors. Friends share an outing window
on later weekends and prefer the friend's active venue when it remains open,
reachable, safe, and has a free seat. Each resident has at most one saved
friend; links are created only after both citizens are present at the shared
venue.

When a citizen or workplace needs a route, the mod sends at most 128 eligible
anchor positions to a read-only `core.handle_async` ranking job. The worker
orders them by three-dimensional distance and returns candidate indices; it
does not read the world or issue movement commands. The server accepts only a
valid ordering, then rechecks live site clearance and native ground reachability
before assigning a destination. Rankings are cached for ten seconds and at most
32 requests may be pending. A stale request is canceled after 30 seconds; if
async dispatch is unavailable, ranking runs inline with the same helper.

Administrators can use `/earth_mob_anchor_info` to inspect the nearest cached
hint within 128 nodes and see its source ID, position, current site check, and
typed workplace category (`office`, `retail`, `education`, `healthcare`, `food`,
`civic`, `market`, `transit`, or `farm`).
If only conflicting hints are nearby, it reports an ambiguous source instead.
A clear site is not proof of a valid pedestrian route or that the hint matches
the rendered path. The exporter checks the generated surface against the way's
expected palette, but terrain can share those same materials. The command checks
protection as an anonymous actor, as an
automatic spawner would.
