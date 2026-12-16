#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../../../../.." && pwd)"
mode="${1:-basic}"
if [[ "$mode" != basic && "$mode" != full && "$mode" != clear && "$mode" != home && "$mode" != homes && "$mode" != food && "$mode" != scratch && "$mode" != continue && "$mode" != rough && "$mode" != survivor ]]; then
	printf 'Usage: %s [basic|full|clear|home|homes|food|scratch|continue|rough|survivor]\n' "$0" >&2
	exit 2
fi
world="${FM_VILLAGE_PROBE_WORLD:-$(mktemp -d /tmp/fm_village_bootstrap.XXXXXX)}"
port="${FM_VILLAGE_PROBE_PORT:-$((30000 + RANDOM % 20000))}"
mkdir -p "$world/worldmods"
ln -sfn "$root/mods/freeminer/freeminer_mobs" "$world/worldmods/freeminer_mobs"
ln -sfn "$root/mods/freeminer/freeminer_villagers" "$world/worldmods/freeminer_villagers"
ln -sfn "$root/mods/freeminer/freeminer_villagers/tests/engine_probe" "$world/worldmods/village_probe"
printf '%s\n' 'gameid = minetest_game' 'backend = sqlite3' 'mg_name = singlenode' \
	'load_mod_freeminer_mobs = true' 'load_mod_freeminer_villagers = true' \
	'load_mod_village_probe = true' 'load_mod_dungeon_loot = false' > "$world/world.mt"
printf '%s\n' 'server_announce = false' 'fm_village_auto_spawn = false' \
	'fm_village_bootstrap_probe = true' 'max_forceloaded_blocks = 16' \
	'fm_mob_far_decision_interval = 0.25' 'fm_mob_convert_legacy = false' \
	'enable_weather = false' "port = $port" > "$world/probe.conf"
if [[ "$mode" == scratch || "$mode" == continue ]]; then printf '%s\n' 'fm_village_bootstrap_scratch_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == continue ]]; then printf '%s\n' 'fm_village_bootstrap_continue_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == full ]]; then printf '%s\n' 'fm_village_bootstrap_full = true' >> "$world/probe.conf"; fi
if [[ "$mode" == clear ]]; then printf '%s\n' 'fm_village_bootstrap_clear_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == home ]]; then printf '%s\n' 'fm_village_bootstrap_home_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == homes ]]; then printf '%s\n' 'fm_village_bootstrap_all_homes_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == food ]]; then printf '%s\n' 'fm_village_bootstrap_food_probe = true' 'time_speed = 0' >> "$world/probe.conf"; fi
if [[ "$mode" == rough ]]; then printf '%s\n' 'fm_village_bootstrap_rough_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == survivor ]]; then printf '%s\n' 'fm_village_survivor_probe = true' >> "$world/probe.conf"; fi
if [[ "${FM_VILLAGE_FAST_TREE:-0}" == 1 ]]; then
	printf '%s\n' 'fm_village_bootstrap_fast_tree_probe = true' >> "$world/probe.conf"
fi
if [[ -n "${FM_MOB_LOG_EVENTS:-}" ]]; then
	printf 'fm_mob_log_events = %s\n' "$FM_MOB_LOG_EVENTS" >> "$world/probe.conf"
fi
if [[ -n "${FM_MOB_LOG_REGION:-}" ]]; then
	printf 'fm_mob_log_region = %s\n' "$FM_MOB_LOG_REGION" >> "$world/probe.conf"
fi
if [[ -n "${FM_DEBUG_LOG_LEVEL:-}" ]]; then
	printf 'debug_log_level = %s\n' "$FM_DEBUG_LOG_LEVEL" >> "$world/probe.conf"
fi
printf 'Running bootstrap probe (world: %s)\n' "$world"
server="${FM_FREEMINER_BIN:-$root/build_-20/freeminer}"
probe_timeout="${FM_VILLAGE_PROBE_TIMEOUT:-450}"
server_args=(--server)
if [[ "$(basename "$server")" == "freeminerserver" ]]; then server_args=(); fi
logfile="${FM_VILLAGE_PROBE_LOG:-$world/server.log}"
timeout -k 10 "$probe_timeout" "$server" "${server_args[@]}" --world "$world" --gameid minetest_game \
	--config "$world/probe.conf" --logfile "$logfile" > "$world/stdout.log" 2>&1 || {
		tail -n 50 "$logfile" "$world/stdout.log"; exit 1;
	}
pass_marker='VILLAGE_BOOTSTRAP_PASSED'
if [[ "$mode" == survivor ]]; then pass_marker='VILLAGE_SURVIVOR_PASSED'; fi
if ! rg -q "$pass_marker" "$logfile"; then
	tail -n 50 "$logfile" "$world/stdout.log"
	exit 1
fi
printf 'Bootstrap probe passed. Logs and fixture: %s\n' "$world"
