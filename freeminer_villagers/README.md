# Freeminer villagers

Persistent native-NPC settlements through the separate `freeminer_villagers`
mod. It requires `freeminer_mobs`; `default`, `farming` and `beds` are optional
adapters.

## Implemented

- Stable village/resident IDs, bounded queues, native worksite movement, role
  preferences and process-local leases. Existing carried deliveries take
  priority over unrelated new work. Unloaded residents count toward capacity.
- A real 32-slot stockpile with reserved inventory and exact carried stacks.
  Pickup and delivery routes use reachable adjacent stock positions, including
  migrated older center-target jobs. Full storage preserves the carried delivery.
  Each harvest drop gets a pickup job tied to its GUID, item count and metadata.
  Ownerless harvested records may be collected by an eligible empty-cargo
  resident even with eight inventory entries: pickup uses the exact carried-item
  transfer, then normal stowing or carried delivery. Claim eligibility is not
  based on the raw inventory array length. Exact source and transfer ownership
  remain authoritative. Harvest stowing and quarry return flags are committed
  atomically: a failed save restores resident inventory, carried cargo, job
  collection state, and the previous durable return marker.
- Automatic villages can admit up to two additional irrigated fields after
  three reliable minute checks below one day of meals, followed by an
  1800-game-second expansion cooldown. Each survey is bounded to 16 offsets
  from the source field and requires approved natural soil, clear crop space,
  water, climate, protection and native-route checks, with no overlap against
  resources or projects. Added areas retain stable field IDs. Farming supplies
  subsequent hoeing, planting and growth; an in-memory worker fixture verifies
  real seed pickup and crop placement in an added wet-soil plot.
- Default Game food planning preserves unreserved seed. Exact replacement-free
  ordinary recipes can mill four wheat into flour. With a configured accessible
  furnace, workers carry and load flour and approved fuel, wait for the real
  furnace timer, collect bread, and deliver it. Supported replacement-free fuels
  are `default:coal_lump`, `default:tree`, `default:wood` and `default:stick`.
  The furnace keeps its own heat bank. Any exact unconsumed fuel is collected by
  a separate persistent return job rather than being deleted or re-created.
- Cooking and fuel-return journals include all source, fuel and four output
  stacks plus carried-item expectations. Changed or incomplete inventories pause
  recovery; a matching post-state can finish without duplicating the product.
- Bounded woodlot, exposed-stone and wet-wheat surveys in approved areas, with
  repeated protection, access, tool and inventory checks before ordinary node
  dig/place callbacks. Quarry work needs a suitable wielded tool.
- Default Game farmers can use the ordinary wooden-hoe callback to prepare
  natural soil inside their approved, irrigated starter field. Farming's normal
  moisture ABM converts it to wet soil before the wheat planner plants it.
  When weather is enabled, the planner checks wheat heat, humidity and light
  limits before preparing soil or planting.
- Managed contiguous trunks of at most three nodes. A tree has one claim and a
  reserved sapling; each cut produces ordinary drops, and the last job replants.
  Mature wheat has independent wheat/seed delivery and replants through normal
  farming callbacks rather than bypassing its growth rules.
- Versioned cell templates. The `starter_house` builds a roofed 4x4 one-bed
  home with a two-node entry, using planks matching the village woodlot;
  `starter_room` remains available as a small manual template. An eligible
  occupied starter house can instead grow an attached roofed 4x4 room through
  its east-wall socket. Workers first open a two-node doorway through ordinary
  harvest and drop-delivery jobs, then build the room from 16 matching planks,
  36 cobble and one bed. The original entrance and occupied bed stay in place,
  and repair jobs preserve the approved doorway.
  Workers physically collect materials from storage and
  take them to the site. Changed, protected or inaccessible cells pause work;
  projects continue as later steps or repairs. Beds require a complete usable
  shelter, including matching bed halves.
- Bounded cut-and-fill plot grading evaluates the intended doorway grade as
  well as observed terrain heights. Loaded support and all eight horizontal
  neighbors are checked for water, lava and protection before cuts and fills,
  and rechecked immediately before ordinary harvest or placement. A worker
  fixture completes a raised cut, stockpile delivery, lowered fill, reload and
  final floor while pausing for liquids introduced after admission.
- Reserve-gated plot selection, supply requirements and bounded recruitment.
  A new expansion needs spare population capacity, no available usable bed, no
  other active expansion, and healthy food checks. Bed ownership is saved before
  a resident is spawned.
- A trusted settlement controller can call
  `authorize_sector(village_id, sector_id, anchor, actor)` to authorize up to 31
  17-by-17 sectors. The actor must be the village setup actor, each sector must
  be within 256 nodes of the meeting point, and the village needs
  population capacity, an available worker, no existing house plot/project or
  usable vacant bed, a fresh healthy food reserve above
  three meals per prospective resident, unlocked seeds, the next house bill,
  and road-link material. The saved record includes the anchor, land bounds,
  source road, and initially surveyed corridor. A bounded terrain sample,
  current projects/resources/sectors, protection checks, an available ground
  route, and at most 16 other village records are checked; another village's
  configured boundary is authoritative.
- Automatic sector search is enabled by `fm_village_auto_sectors` (default
  `true`). Each admitted sector also gets a durable `sector:<id>` goal coordinating
  a shared road, four house slots and recruitment population. Project admission
  records sector/slot ownership atomically. Road and habitable-bed witnesses are
  rechecked live, so damaged access invalidates dependent goal results rather than
  creating duplicate work. `/village_goal <village> [sector-id] [page]` inspects
  phases, receipts and blockers; `/village_goal <village> - [page]` lists goals.
- Automatic sector search is enabled by `fm_village_auto_sectors` (default
  `true`). The village planner checks up to four deterministic neighboring
  candidates per pass around a loaded village with a setup actor, and persists
  its scan cursor. A successful candidate still goes through the same admission
  checks as the manual API; the existing housing planner then handles its road
  and house project. Disable the setting to leave sector admission manual.
- Sector anchors become additional offsets in the existing two-candidate house
  survey after the normal starter plots. Sector-tagged road links retain their
  ID and exact intended house
  origin in `pending_house_plot`; after the common road verifier succeeds, only
  that house project is admitted or recovered. Search is bounded to 31 sectors
  within 256 nodes of the meeting point, not an unbounded regional search. The regression fixture builds an
  outside-sector road and house, registers road maintenance, assigns a usable
  bed after reload, and rejects overlap with a different village. Larger region
  surveys, arbitrary corridor routing, and live multi-village acceptance remain open.
- A house plot without a ground route can reserve a journaled road link of up
  to 16 cells, with no more than one node of rise or drop per cell and eight
  nodes overall. The bounded survey tries straight and bent corridors, including
  three-turn switchbacks, over existing natural support. It uses
  `stairs:stair_cobble` for eligible straight slopes when stocked, otherwise
  gravel. The house resumes only after workers finish the link and its placed
  nodes and native ground path are rechecked. Completed journaled projects are
  checked by a rotating repair pass capped at four projects per village planner
  cycle. Repairs to arbitrary roads and broader road networks remain open.
- A server operator can declare individual nodes for road maintenance with
  `/village_road_surface <village> <road_area> <x> <y> <z>`. The exact current
  node and orientation become the expected surface; the issuing account must
  own the road area. The planner scans a bounded
  number of declarations and queues one normal stockpile-backed build project
  at a time when a declared node is missing or replaceable. It leaves solid
  replacement nodes, protected cells and obstructed approaches untouched;
  `/village_road_surface ... remove` withdraws a declaration. Village planning
  alternates active-worker settlements with other loaded saved villages, so
  declared maintenance does not require a resident to be currently active.
  A declaration cannot be changed or removed, and its road area cannot be
  shrunk or removed, while its repair project is active.
- Automatic villages connect up to two approved fields to the existing road
  network through the same bounded gravel/stair route links used for houses,
  including switchbacks.
  Each field-edge destination, project and expected surface is saved by field
  ID. Workers consume real stock; the field path becomes a normal maintained
  road only after its placed nodes and native endpoint route are verified.
  At most two unconnected fields are surveyed per pass, and duplicate or
  active links are not admitted.
- Registered `stone` resource areas can request one quarry service path through
  `start_quarry_road_link(village_id, quarry_id)`. The same ordinary planner
  pass alternates field and quarry candidates, so an unusable field does not
  permanently suppress a viable quarry. Quarry surveys consider the midpoints
  beside all four resource-face edges, starting with the closest safe candidate
  to the stockpile. Each uses a bounded standing probe of a free prospective
  road cell, with support and headroom, rather than digging a quarry channel.
  The first candidate serviceable by the shared bounded 16-cell route survey
  is admitted using real stockpile gravel or matching cobble stairs.
- Quarry paths retain `kind="stone"`, the quarry ID, project/template IDs,
  entrance, selected approach cell, source road and expected node surfaces.
  Before registration as `quarry_road_<project>`, every placed node and the
  selected endpoint must match, protection and native reachability must still
  hold, and the endpoint must support a safe walkable approach surface. Missing
  support, protection, or inventory prevents admission without placing terrain.
  After admission, changed surfaces, lost protection, or a missing native route
  keep the durable path pending until workers can finish and verify it.
  Two field paths remain permitted, one quarry path is permitted, and all
  service paths share a four-entry and the existing eight-resource-area bound.
  A completed field/village worker fixture now also builds a supported quarry
  link and preserves the entire stone volume. Complex quarry topology,
  waterfalls, channel excavation, and arbitrary road networks remain open.
- Normal harvest, pickup and delivery clear fresh snow and snowblocks from safe
  registered road surfaces without damaging their support. Snowblocks observed
  directly beneath fresh snow are saved as permanent supports (up to 256 per
  village); further accumulation can be cleared after a new snowfall. Standing
  cells reject liquids and damage, and protection is rechecked before digging.
- Mature-wheat admission now validates that the soil is a safe coordinate inside
  the named field before consulting seed stock or creating a harvest job. Invalid
  coordinates and mature crops outside that field's bounds are rejected without
  allocating work. Maturity, wet soil, protection, standing access and the
  durable harvest/drop/delivery pipeline remain unchanged.
- Bounded lighting surveys sample approved road cells and occupied bed areas
  using nighttime light (`timeofday = 0`) against `fm_village_night_light_target`
  (default 8, zero disables maintenance). A low-light section can queue one
  supported roadside torch at a time from real stockpile inventory. Broken
  registered fixtures use the ordinary repair pipeline and remain classified as
  lighting work while waiting, preventing duplicate maintenance placements.
- Flexible registered material policies can substitute ordinary, safe,
  placeable regular-cube blocks by exact item or item group. Starter houses and
  attached rooms support masonry/wood-group alternatives, including mixed
  palettes. Once admitted, each project saves its resolved per-cell materials;
  repairs and reloads never re-substitute them. Native bounded terrain proposals
  compare foundation levels and can fill up to three nodes with 16 total edits,
  while a wider deterministic site scan moves unsuitable houses. Every native
  proposal is revalidated by the existing Lua protection, support and approach
  gates. House roads can likewise mix regular-cube stone/gravel alternatives and
  verify their exact per-cell expected surfaces. See
  [Flexible village construction](../../../doc/fm_village_building.md).
- Civilian shelter, guard interception, ordinary punch attacks, line-of-sight
  and leash checks, cooldowns and job resumption after a quiet period. Idle
  guards rotate through at most six meeting, entrance or field-side patrol
  points within 32 nodes. Patrols use protected-safe standing positions and
  native ground paths, pause between legs, and cancel for alarms or queued work.
  Routes are process-local rather than persistent job reservations. Configure
  up to 16 native species or Lua hostility groups. Ordinary and snow wolves are
  the native examples and default threats. Players, owners and tamed/friendly
  mobs are not targets.
- Role/work conversations with returning-player greetings, bounded visit
  history, directions to live approved public waypoints, and configured
  delivery offers and shops with up to eight exact-stack offers. Guards can
  escort players to the stockpile, entrance or up to two approved fields, and
  visitors can report a nearby configured hostile to a guard. Threat reports
  are bounded to 64 candidates, revalidate the exact mob identity and persist
  the ordinary village alarm before defense responds.
  Destination buttons contain only server-recognized IDs; stale or forged IDs
  do not fall back to the stockpile. Escorts require a direct, unprotected route
  with native ground-path support. Completion rechecks the original waypoint
  and requires the guard within 3 nodes and player within 6 nodes before
  releasing native task ownership. Residents have stable saved display names
  in nametags and conversation forms; legacy records receive a name when their
  NPC activates.
  Work answers reflect the resident's role and current shared request;
  builders report materials needed by the next steps of active construction.
  When asked, guards check up to 256 administrator-registered road surfaces and
  report paving, support or clearance changes, withdrawn authorization, or
  sections that are currently unloaded; this does not certify unregistered
  routes.
  An `innkeeper` can book a currently vacant, usable bed for five minutes of
  in-game time. Booking rechecks the saved vacancy, complete shelter,
  protection, service schedule and schedule version. Resident assignment,
  recruitment and expansion leave booked beds untouched until expiry.
  A returning guest can reopen the inn conversation to see the remaining
  booking time and waypoint. Explicit renewal restores up to five minutes from
  the renewal time and stops at fifteen minutes from the original booking;
  each player can hold one guest booking per village. The Default Game bed
  callback checks the saved booking and prevents another player from sleeping
  in that reserved bed; its owner uses the ordinary right-click sleep flow.
  Guards warn visitors about a nearby hostile only after revalidating its
  identity and village threat policy. Session identity, range and timeout are
  checked.
  Escorts require a direct, unprotected route with native ground-path support.
  Offers use real inventories and exact reward metadata;
  stale, duplicate and depleted submissions do not spend items or duplicate
  rewards.

## Limits

This is **not the entire end-state** in `doc/fm_villagers_plan.md`.

Default Game cooking is deliberately narrow: one flour becomes one bread in a
real configured `default:furnace`, never remotely. The ordinary recipe processor
accepts only exact non-cooking recipes without replacements. Coal mining,
furnace crafting, and automatic authorization of a wild fuel source are not added;
a managed woodlot or player deposits must supply fuel. A configured village can
cycle wheat, flour, bread and fuel, but this is not blanket support for every
cooking recipe or an instruction to harvest outside approved resource areas.
Managed residents have native hunger but take no starvation damage. While a
resident is active, the meal routine consumes one unlocked stockpile item from
the villager's native diet at 70 hunger or lower and feeds it through the native
mob food API. The diet includes bread, apples, berries, mushrooms, generic
prepared food, and cooked meat. The food reserve counts unlocked stockpile items
carrying those prepared food groups as one meal per item; wheat and flour remain
production ingredients, not meals. Residents outside the active area pause meals
until they become active again.

`native_village_survival_decision` adds native per-worker arbitration between
hunger and immediate contact or thermal danger. Hunger can suspend ordinary work
for an unowned carried or inventory meal, the existing stockpile meal journal, or
bounded native foraging. A separate exact-stack journal and native one-shot food
receipt recover carried meals without consuming them twice; job-owned carried
items are not eaten. Meal actions remain active until 80 hunger to avoid repeated
interruption, with restocked meals preferred over foraging. Native foraging that
makes no hunger progress for ten seconds pauses for 60 seconds so ordinary food
jobs can resume. Villagers take 0.05 health per second from air temperature below
-20 or above 55 degrees; the arbiter selects a reachable bed whose sampled
destination temperature is safe, then tries bounded nearby relocation. Native autonomous temperature movement remains disabled so it cannot bypass
lease and cargo preservation. Alarms, transfers, pauses and gallery retreats keep
their existing priority, and the old worker behavior remains the fallback when
the native binding is unavailable.

`native_village_select_role` chooses a migrant's initial preference from bounded
queued role demand and active defense needs. It applies urgency, staffing and
stable-order tie breaks, then retains the farmer/lumberjack/guard population
quotas and gatherer fallback when no current demand exists. Older engines retain
the previous quota-only selection.

Registered starter and expansion houses can now select among four quarter-turns
at their existing surveyed origins. `native_village_compile_layout` provides
bounded local bounds, floor and entrance geometry for at most 64 steps, 24
origins and four rotations. Candidate grading is ordered by edit count, grade
displacement and stable rotation order; all alternatives remain available to
commit-side site and route checks. The selected house rotation is persisted in
grading intents, pending road plots and the final project. House entrances use
that rotation independently of the road's own project rotation. Older engines
keep rotation zero. Mirroring, arbitrary shrinking, multi-structure fallback, active-plan
layout redesign, rotated clearance, and live rotated-house execution remain open.

Registered stair and level houses form a bounded adaptive family. The native
variant compiler keeps both identifiers and their rotated geometry within 96
candidates per search. Lua resolves each variant's materials independently,
selects using its actual footprint and site checks, and uses the selected
variant's resolved bill for grading. Starter choices are deduplicated level
first; saved grading, road, sector and project records retain the exact selected
variant. Room-extension recovery uses the saved family/base rather than parsing
hashed IDs.

Concrete houses and roads use a 96-bit SHA-256-derived identity of their
canonical frozen definition, with family prefixes bounded so every ID respects
the 64-byte durable identifier limit. Map insertion order is normalized, while
step order and materials remain exact. Identical palettes reuse an ID; different palettes
cannot collide with a saved project merely because a restarted process resets
its local counter. Existing numbered template IDs and older-engine fallback
remain compatible. This is frozen-plan identity, not active-plan re-planning.
Preparing natural soil inside an approved irrigated field is supported. The
stockpile startup can build a small cistern and designate nearby soil.
Build and replant jobs can acquire a water-cleanup prerequisite when a nearby
connected, isolated source blocks their work or approach. A resident fetches
an empty bucket, collects the source with the Default Game bucket callback,
and returns the filled bucket to the stockpile. If three unlocked steel ingots
are available, a prerequisite can craft an empty bucket first. The search is
bounded, requires a reachable approach, and skips sources adjacent to other
sources, protected cells and cistern sources. Missing materials, inaccessible
sources and ambiguous interrupted bucket operations remain unresolved; this
does not drain arbitrary lakes or remove water using sponges.

Claim eligibility checks the native retry context even when a native structural
claim-state snapshot is available; that snapshot does not contain retry
deadlines. This keeps temporarily protected or blocked work queued through its
backoff instead of letting immediate retries exhaust the failure budget.

Jobs can contain prerequisite jobs. A parent is not claimable until successful
completion or explicit retirement of each child has been saved. Nested children
share their parent's inherited urgency, and an existing matching cleanup job
can satisfy several parents instead of being duplicated. A prerequisite that
exhausts its ordinary attempts remains linked and receives a delayed retry,
rather than leaving its parents blocked forever. Blocked routes can yield to
lower-priority work whose route is already known to be reachable. Automatic
dependencies connect supported construction material chains through recipes,
gathering, and required tools, alongside cleanup. Recipe and tool discovery is
still limited to the registered Default Game chains; arbitrary modded
production chains are not inferred.
Registered Farming crops beyond wheat can be planted when their harvest item is
below its stock target, with crop choice balanced against the observed field mix.
Wild-food gathering supports approved areas and known food nodes. Additional
field types, larger farm networks, balance across multiple growth cycles,
general tool crafting and broader agricultural adapters remain unfinished. General schematic
import, full houses/doors and broad path networks, separate sector authorization,
two-village acceptance, scheduled resident services and arbitrary or user-defined escort
destinations, catalogs beyond eight offers and seasonal shop schedules remain
unfinished.

Mapblocks, objects, inventories and mod storage save independently. Operation
journals preserve exact expected values for conflict inspection but are not a
crash-atomic guarantee. A matching node does not prove placement authorship.
`/village_transfer`, `/village_harvest` and `/village_plant` retain explicit
recovery for ambiguous operations.
Committed wheat-planting journals do not prevent other field work. A
stockpile-start village automatically acknowledges a committed journal when
the existing crop, resident carry and protection checks succeed. Ambiguous or
prepared records remain for inspection; other villages retain manual
acknowledgement through `/village_plant <village> <job_id> status` and `ack`.

## Setup

Automatic villages are enabled by default when this mod is enabled. Set
`fm_village_auto_spawn = false` to disable them. Every 30 seconds the server
checks a sparse, deterministic 512-node grid near connected players. Eligible
sites must have a small loaded, level area with clear air, no nearby objects,
and no protected nodes. A successful site places a stockpile and spawns an
unhoused builder, lumberjack, and farmer. It supplies food and the materials
for three starter homes. Residents use construction jobs to build those homes,
and completed beds are assigned to existing residents. Workers can clear
replaceable natural plants from a surveyed home footprint before building;
uneven terrain, obstacles or unavailable work sites can still prevent a home.
Only the stockpile is placed during setup; the residents build the houses,
furnace, cistern, approach and lights as ordinary projects. The stockpile is
seeded with starter food, tools and construction supplies so the residents can
work while gathering and farming start.
When a nearby small, unprotected tree
is loaded, that exact trunk becomes the village woodlot and its matching
saplings are stocked for replanting. The automatic setup checks a bounded native
ground path from the stockpile approach to a safe cutting position before
choosing its wood species; inaccessible timber does not set the house material. When exposed unprotected stone is loaded, a reachable exposed block anchors a small
5-by-5 quarry face with a three-node depth. The bounded discovery survey checks
adjacent integer heights, not only every second level, and continues past an
unreachable stone face. An ordinary ground path to a safe cutting position is
required; an inaccessible first face cannot block later usable faces.
stone and shortage-targeted Default Game ore faces exposed to air can be
harvested within that approved area, including faces reachable from a safe
adjacent standing cell. A wooden pick and wheat seeds are stocked. Workers can
build and configure a furnace, and the planner surveys for natural soil near
water to designate a field for the farmer. If no field is found, it plans a
small stone cistern using a water-source item included in the starter stock.
When a stone shortage has no suitable surface worksite, a miner can now start a
bounded straight gallery automatically from a surveyed supported face. It
requires a loaded miner who can reach the entrance, keeps the full route inside
the approved stone area, and uses the ordinary gather reservations. Automatic
starts default to one per village every six game hours; configure
`fm_village_auto_galleries`, `fm_village_auto_gallery_cooldown`, and
`fm_village_auto_gallery_length` to control it.
Gallery mining also requires actual light of at least 8 at the exposed face
and the miner's head position, both when scheduling a dig and immediately
before it. Admission checks head-space light along each already-open column
back to the entrance and each landing on a linked stairway. Set
`fm_village_miner_min_light` from 0 to 14 to adjust this threshold; missing
light data pauses gallery work safely. If light is lost during an unprepared
dig, its active worker returns to the verified gallery entrance or the
stairway's upper landing before taking another job. This retreat survives
resident unloads through the saved resident record; live restart recovery still
needs validation. Where support and authorization checks pass, the planner
also queues one stock-funded ceiling or floor torch through the ordinary
journaled build path and resumes mining only after rechecking light.

`native_village_plan_mine_shift` adds per-resident tool-wear and cargo budgeting
for straight galleries. It examines up to eight actual cuts using real item
stacks, tool dig parameters, unlocked entrance tools and partial-stack space.
At least one cut must be affordable; results are advisory budgets, not exclusive
supply reservations. An approved gather remains assigned to the evaluated
resident through the ordinary owner/recovery fields. Durability shortages use
normal mining-supply planning, full inventory queues an inventory delivery, and
an underground shortage persists a supply-return transition even when another
resident can continue mining. Stock or supply mutations, node callbacks and
per-cut safety remain in the ordinary Lua handlers. Full multi-cut reservations
and automatically generated support/fuel bills are not yet implemented.
Gallery cancellation saves the job removal first, then releases its stock
reservation and native lease through the ordinary release API. A failed save
leaves both job and lease untouched for reconciliation.

Natural terrain, worker access and irrigation can still prevent a usable field.
The engine fixture has verified wheat growth, harvesting, processing and
cooking, with no orphaned harvest drops; its travel and crop timers are
accelerated. A separate normal-walking fixture has verified the furnace,
cistern, field, approach, two lights, flora clearing and the start of house
construction. An accelerated-travel fixture built all three starter houses and
assigned one bed to each resident. `run_bootstrap.sh scratch` exercises the same
kernel with travel at normal speed and real gathering callbacks, but removes
free construction materials after startup: only basic tools, replacement
saplings, wheat seeds and a small food reserve remain. It places bounded timber,
stone, coal and water in the fixture, and requires real timber and stone digs
plus a completed house with an assigned resident. These
resource fixtures do not imply that every biome has usable wood, stone and
seeds; absent resources, an invalid supply recipe, protection, or unreachable
terrain can legitimately stop a settlement. Older
incomplete automatic villages retain their original setup and recovery path.
The manager restores village records and,
every 30 seconds, checks up to eight villages near connected players in
round-robin order. It queues one normal, journaled harvest job for fresh
`default:snow` or `default:snowblock`, or a registered node in the
`fm_snow_fresh` or `snow_layer` group, in a village's approved `road` area,
above a safe solid surface with a nearby walkable standing position. Workers
recheck and preserve the support and deliver the normal drop through the
existing pickup flow. A snowblock directly beneath fresh snow is saved as a
permanent support, so renewed snowfall can be cleared without removing the
road itself.
By default, only one in 32 grid cells can host an automatic village. Set
`fm_village_auto_spawn_chance` to a smaller number for more frequent villages or
a larger number for rarer ones; `1` makes every checked cell eligible. Values
are clamped to 1 through 4096.
Procedural placement is
disabled for Earth mapgen. The player must come within 96 nodes of an eligible
grid centre, so villages are deliberately rare and are not guaranteed nearby.

World nodes and village storage still save independently, so initial placement
is not crash-atomic. The server records the site first and resumes incomplete
setup when a player returns nearby. It places only into the stockpile cell and
skips the change when that node already matches the plan; a changed, protected or
unloaded or occupied cell stops recovery for administrator inspection. Stock
and resident records are reconciled without adding duplicate starter items or residents.
New automatic sites must be at least 384 nodes from existing recorded villages,
including manually created ones. If a resident's initial spawn is rejected,
the server retries while a player is nearby and the original spawn point is
loaded and safe. An uncertain spawn outcome is not retried automatically, to
avoid creating a duplicate resident.

A server-privileged player can force the automatic village setup without
waiting for the rarity roll:

```text
/village_spawn_auto <id>
/village_spawn_auto <id> <x> <y> <z>
```

Without coordinates, it searches a bounded ring around the player. With
coordinates, `y` is the intended resident floor level and the command checks
that exact X/Z site. The search accepts any loaded, solid, non-hazardous floor,
not only grass, but still requires a small level, clear footprint, no nearby
objects or protection, and the usual village spacing. The command bypasses
only the rarity setting; it does not place villages on Earth mapgen or force a
village into an unsafe or occupied site. If no site is found, move to a more
open area or supply coordinates on a suitable flat surface.

A server-privileged player can also register a manually prepared village using
an existing loaded bed and stockpile:

```text
/village_create <id> <stockpile_x> <stockpile_y> <stockpile_z>
/village_add_resident <id> <resident> <role> <bed_x> <bed_y> <bed_z>
/village_spawn_resident <id> <resident>
/village_area <id> <area> <kind> <x1> <y1> <z1> <x2> <y2> <z2>
/village_fence_segment <id> <perimeter_area> <x> <ground_y> <z> <east|south|west|north> <length>
/village_fence_loop <id> <perimeter_area> <southwest_x> <ground_y> <southwest_z> <width> <depth> [max_ground_deviation [gate_side gate_offset]|gate_side gate_offset] [detour=0..4]
/village_fence_loop_status <id> <loop_id>
/village_stock <id> [<item> <base> <per_resident>|<item> remove]
/village_request <id> <item> <quantity> [reward_item [reward_count]]|<id> <status|remove>
/village_furnace <id> [<x> <y> <z>|remove]
/village_info <id>
/village_field <id> <field> [cursor]
/village_fetch_tool <id> <resident> <tool>
/village_equip <id> <resident>
/village_transfer <id> <resident> <status|reconcile|ack|ack_missing> [transfer_id]
```

`/village_request` publishes or replaces the village's current player-delivery
request. Registered villagers show the remaining quantity in conversation and
accept one exact item at a time from the player's wield slot. An optional
registered reward is paid from unlocked stockpile contents only when the last
requested item is accepted. Player and stockpile inventory changes are journaled
for recovery; a prepared delivery must be reconciled before the request can be
replaced or removed. Use `/village_request <id> status` to inspect contributions
and the reward, or `/village_request <id> remove` to withdraw a request.

The initial resource kinds are `wood`, `stone` and `field`; the perimeter pilot
also accepts an explicitly registered `perimeter` area. The saved area actor
is an approval policy, not a fake player. Wrap callbacks requiring a real player
in the relevant game adapter. `configure_village(id, actor, boundary,
population_cap)` establishes growth policy.

For the first perimeter pilot, register a `perimeter` area and queue straight
segments of one to 16 `default:fence_wood` nodes with
`/village_fence_segment`; an optional final `gate_index` replaces that position
with the Default Game's closed wooden gate. For example,
`/village_fence_segment town perimeter 10 5 20 east 8 4` builds a segment with
a gate at its fourth node. The command requires the area owner, checks every
fence, gate and support cell for loaded terrain, village bounds and protection,
then uses the regular saved build project and stockpile flow. Join segments
manually, and open or close gates by right-clicking them. The perimeter area
should also include the above-fence torch positions and adjacent mounting cells
where lighting is wanted. The existing bounded lighting planner can place
torches from stockpile when a registered fence node samples below the configured
light target. For a rectangular boundary, `/village_fence_loop` accepts
side lengths from three to 32 nodes and limits the loop to 128 fence cells. A
straight loop is split into saved runs of at most 16 cells; detours also split
the route into straight runs. They are built one at a time, and progress resumes
after reload. `/village_fence_loop_status` inspects up to 128 saved fence cells
and reports missing or unsafe supports, missing fence nodes, unloaded cells, and
protection changes; the summary also shows how many cells the loop reuses. It
lists up to five issues per call. An
optional `gate_side` (`south`, `east`, `north`, or `west`) and one-based
`gate_offset` place a closed wooden gate. The loop requires a pre-cleared flat
site by default. An optional `max_ground_deviation` from 0 to 4 enables a
bounded terrain survey around `ground_y`; adjacent fence cells may rise or drop
by at most one node, and the final cell must meet the first within one node.
For example, `/village_fence_loop town perimeter 10 5 20 8 6 3 east 2`
allows ground from Y=2 through Y=8 and places a gate on the east side. Terrain
profiles are saved with their projects so construction can resume after reload.
Exact existing wooden-fence cells on the planned route are reused and saved as
such instead of being built twice. Reused runs are checked before the loop
advances; if one changes, it is split so intact cells stay in place and only
the missing run is queued for construction. Occupied nonmatching cells and
existing gates at a requested new gate position stop admission for review.
Adding `detour=2` searches up to two nodes to either side of each boundary when
the straight cell is blocked. The bounded search only uses loaded, supported,
unprotected cells inside the registered perimeter area and village; it preserves
the 128-cell loop limit and records the resulting straight runs for restart. For
example, `/village_fence_loop town perimeter 10 5 20 8 6 3 east 2 detour=2`
keeps that terrain profile and gate while routing around nearby obstacles. The
survey rejects unstable supports, protected cells and sites outside the
approved village/area. `detour=0` (the default) keeps a straight rectangular
route. The bounded planner cannot route around blocked corners or beyond the
approved area. Once the loop is complete, a resident with an active job
opens its registered gate when its route crosses it from within eight nodes.
The gate closes after the resident and nearby objects have cleared the opening.
Opening is rechecked against the perimeter owner and protection at that moment;
gates opened manually by players remain under player control. The status command
also flags open gates without controller markers and tracked gates that appear
stuck open after the passage clears. It reports a possible jump bypass when
nearby stable ground and a registered non-flying native mob's configured jump
height are enough to reach the fence collision top. This bounded height check
is not a full collision or movement simulation; it does not cover Lua mobs,
arbitrary terrain changes or prove that a mob can cross. General perimeter
route finding remains unimplemented. When night lighting is enabled, status
also samples light one node above each fence and reports values below
`fm_village_night_light_target`. Completed fence and torch
projects share the bounded rotating repair pass; missing template nodes are
requeued through normal stockpile construction, and an open/closed gate pair
counts as one intact gate. Gate automation indexes at most 64 loops per village;
the command rejects additional gate loops. On older saves with more than 64
gate loops, migration indexes already-open gates first, then the oldest loops,
and logs that remaining loops are not automated. Terrain erosion and live
animal pathing are not part of that inspection.

After one loop is complete, another loop can be queued around an approved
neighboring sector while the previous loop remains built, registered and
operable. Use the new outer loop as the village boundary only after its status
shows the fence and supports intact; the earlier fence remains as an internal
divider. Then run
`/village_fence_loop_retire <village> <old_loop_id> <replacement_loop_id>` as
the administrator who owns both loops. It saves the
replacement as active, retains any old whole segment that overlaps it or has a
gate, and removes only redundant wooden fence nodes through regular resident
gather and stockpile delivery jobs. The replacement and old loops must both be
closed and intact, and the stockpile must be reachable. `/village_fence_loop_status`
reports saved removal progress; an unloaded, protected, or changed cell pauses
the handoff for review. Nonoverlapping gate segments stay in place as internal
dividers. When nighttime lighting is enabled, start at night so the command can
verify the replacement light samples; it also checks reciprocal closed/open
node definitions for replacement gates. If either loop loses authorization or
the replacement is damaged after removal starts, the saved handoff reactivates
the old loop and restores its repair projects. Sector admission, new housing and
recruitment stay paused until that boundary is intact again. An uncertain
prepared harvest still requires `/village_recover_gather_harvest` inspection.

The furnace command and `set_default_furnace(id, pos, actor)` use that actor and
require a loaded, reachable furnace inside the village. Pending cooking or fuel
return jobs prevent its relocation or removal until their work can finish safely.

```lua
local v = freeminer_villagers
assert(v.add_build_project("village_1", "starter_room", origin, "admin_name", 0))
v.configure_defense("village_1", {
    ["freeminer:wolf"] = true,
    ["freeminer:snow_wolf"] = true,
}, {monster = true})
v.set_village_request("village_1", "admin_name", "default:stone", 5,
    "farming:bread 1")
v.set_village_shop_offer("village_1", "trader", "admin_name",
    "farming:bread 2", "default:gold_ingot 1")
v.set_village_shop_schedule("village_1", "trader", "admin_name", {
    open_days={1, 2, 3, 4, 5}, open_time=6000, close_time=18000,
})
v.set_village_service_schedule("village_1", "inn", "admin_name", {
    open_days={1, 2, 3, 4, 5, 6, 7}, open_time=6000, close_time=18000,
})
v.set_village_shop_offers("village_1", "trader", "admin_name", {
    {id="bread", stock="farming:bread 2", price="default:gold_ingot 1"},
    {id="flour", stock="farming:flour 2", price="default:gold_ingot 1",
        open_days={1, 2, 3, 4, 5}, open_time=6000, close_time=18000},
    {id="wheat", stock="farming:bread 1", price="default:gold_ingot 1",
        buy="farming:wheat 8", buy_price="default:gold_ingot 1"},
})
```

The shop resident must have role `shopkeeper`; an inn service schedule can be
assigned to a resident with role `innkeeper`. A shop can have up to eight
ordered offers. A purchase checks the exact configured payment stack in the
player's inventory and unlocked stockpile contents at commit time. The
optional `open_time` and `close_time` fields use in-game time ticks from 0 to
23999. The interval includes its start and excludes its end; it may cross
midnight, while equal endpoints mean the offer stays closed all day. Optional
`open_days` is a nonempty list of weekday numbers from 1 (Monday) to 7
(Sunday); the world day counter starts at Monday and advances at midnight.
When only days are set, the offer stays open all day on those days. An
overnight interval belongs to its opening day and continues past midnight.
Omitting all schedule fields keeps the offer open at all times. The schedule
is checked when the offer is displayed and again immediately before the
purchase intent is saved. A shopkeeper may also have an independent weekly
service schedule set with `set_village_shop_schedule` (or its
`set_village_service_schedule` alias); an offer is available only when both
schedules are open. The same saved schedule gates an innkeeper's vacant-bed
service. Passing `nil` clears the resident schedule. Changing it advances the
offer version, invalidating already-open purchase, sale or inn-service forms. Shift
and offer hours use one shared world-clock snapshot per check.
An offer may also set both `buy` and `buy_price` to enable a player sale: the
shop removes the exact configured payment from unlocked stockpile slots and
adds the exact configured goods there. The visitor must have the complete
configured goods amount and room for the payment. Sale and purchase use saved
before/after inventory journals, and prepared stockpile slots stay locked until
recovery completes.
The single-offer helper replaces the complete offer list; clear it
by passing `nil, nil` for the stock and price arguments. The list API clears
the shop when passed `nil` or an empty list.

`register_build_template` accepts up to 64 relative cell steps with positions,
adjacent support and exact item/node expectations. Keep template IDs and
versions stable. Before admitting a project, the planner checks its complete
bounded footprint for loaded and clear cells, safe support, protection, nearby
objects, reachable work positions, and overlap with other active projects.
`get(id)` returns a copy of the durable record.

## Tests

```sh
lua mods/freeminer/freeminer_villagers/tests/test_queue.lua
lua mods/freeminer/freeminer_villagers/tests/test_resident_inventory_delivery.lua
lua mods/freeminer/freeminer_villagers/tests/test_quarry_cargo_durability.lua
lua mods/freeminer/freeminer_villagers/tests/test_quarry_descent_exit_guard.lua
lua mods/freeminer/freeminer_villagers/tests/test_gallery_cancel_lease.lua
lua mods/freeminer/freeminer_villagers/tests/test_default_gather.lua
lua mods/freeminer/freeminer_villagers/tests/test_village_work.lua
lua mods/freeminer/freeminer_villagers/tests/test_job_dependencies.lua
lua mods/freeminer/freeminer_villagers/tests/test_mining_supplies.lua
lua mods/freeminer/freeminer_villagers/tests/test_route_failure.lua
lua mods/freeminer/freeminer_villagers/tests/test_worker_stuck_clearance_timeout.lua
lua mods/freeminer/freeminer_villagers/tests/test_stuck_path_floor.lua
lua mods/freeminer/freeminer_villagers/tests/test_bootstrap_paths.lua
lua mods/freeminer/freeminer_villagers/tests/test_field_expansion.lua
lua mods/freeminer/freeminer_villagers/tests/test_guard_patrol.lua
lua mods/freeminer/freeminer_villagers/tests/test_lighting.lua
lua mods/freeminer/freeminer_villagers/tests/test_grade_safety.lua
lua mods/freeminer/freeminer_villagers/tests/test_flexible_build.lua
lua mods/freeminer/freeminer_villagers/tests/test_flexible_identity.lua
lua mods/freeminer/freeminer_villagers/tests/test_flexible_sites.lua
lua mods/freeminer/freeminer_villagers/tests/test_adaptive_layout.lua
lua mods/freeminer/freeminer_villagers/tests/test_goal_house_target.lua
lua mods/freeminer/freeminer_villagers/tests/test_room_recovery.lua
lua mods/freeminer/freeminer_villagers/tests/test_sector_goals.lua
lua mods/freeminer/freeminer_villagers/tests/test_auto_village.lua
lua mods/freeminer/freeminer_villagers/tests/test_resident_roles.lua
lua mods/freeminer/freeminer_villagers/tests/test_survival_meals.lua
lua mods/freeminer/freeminer_villagers/tests/test_survival_worker.lua
lua mods/freeminer/freeminer_villagers/tests/test_gallery_mining_path_batch.lua
lua mods/freeminer/freeminer_villagers/tests/test_gallery_shift.lua
lua mods/freeminer/freeminer_villagers/tests/test_quarry_route_recovery_worker.lua
lua mods/freeminer/freeminer_villagers/tests/test_worker_completion.lua
lua mods/freeminer/freeminer_villagers/tests/test_gather_drop_repath.lua
lua mods/freeminer/freeminer_villagers/tests/test_stuck_path_floor.lua
lua mods/freeminer/freeminer_villagers/tests/test_harvested_drop_cargo.lua
```

They cover construction and protection failures, harvest/replanting, timber
recovery, attached-room completion with exact accounting and a mid-doorway
reload, a raised-cut/lowered-fill plot that resumes after reload and pauses
for newly introduced liquids, a seven-step field approach built without
changing crops, two snow-clearing cycles that preserve their permanent support,
night-light sampling and repairs, recipe accounting, population gating, dialogue
interrupted furnace output and conflicts, defense interruption and item
conservation. They use bounded in-memory worlds and mock native tasks, not
ordinary-client gameplay.

With the engine built in `build_-20`, a separate probe uses the bundled Default
Game, real native movement and furnace timers in a small forceloaded fixture:

```sh
bash mods/freeminer/freeminer_villagers/tests/engine_probe/run_cooking.sh once
bash mods/freeminer/freeminer_villagers/tests/engine_probe/run_cooking.sh restart
```

The restart mode saves a stove loaded with flour and fuel, shuts down, and uses
the same world for a resumed batch without resetting stock, jobs or the furnace.
Completion checks include wheat, flour, bread/consumed meals, seeds and measured
furnace fuel changes. The probe is programmatic and does not claim ordinary-client
acceptance, multi-village behavior, natural multi-cycle crop growth, or proof of
crash-atomicity across all operations. The other engine-probe entry point checks
real `ItemStack` and detached-inventory metadata behavior.
