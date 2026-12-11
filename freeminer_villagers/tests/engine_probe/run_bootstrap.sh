#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../../../../.." && pwd)"
mode="${1:-basic}"
if [[ "$mode" != basic && "$mode" != full && "$mode" != clear && "$mode" != home && "$mode" != homes && "$mode" != food && "$mode" != scratch ]]; then
	printf 'Usage: %s [basic|full|clear|home|homes|food|scratch]\n' "$0" >&2
	exit 2
fi
world="$(mktemp -d /tmp/fm_village_bootstrap.XXXXXX)"
port="$(python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
mkdir -p "$world/worldmods"
ln -s "$root/mods/freeminer/freeminer_mobs" "$world/worldmods/freeminer_mobs"
ln -s "$root/mods/freeminer/freeminer_villagers" "$world/worldmods/freeminer_villagers"
ln -s "$root/mods/freeminer/freeminer_villagers/tests/engine_probe" "$world/worldmods/village_probe"
printf '%s\n' 'gameid = minetest_game' 'backend = sqlite3' 'mg_name = singlenode' \
	'load_mod_freeminer_mobs = true' 'load_mod_freeminer_villagers = true' \
	'load_mod_village_probe = true' 'load_mod_dungeon_loot = false' > "$world/world.mt"
printf '%s\n' 'server_announce = false' 'fm_village_auto_spawn = false' \
	'fm_village_bootstrap_probe = true' 'max_forceloaded_blocks = 16' \
	'fm_mob_far_decision_interval = 0.25' 'enable_weather = false' "port = $port" > "$world/probe.conf"
if [[ "$mode" == scratch ]]; then printf '%s\n' 'fm_village_bootstrap_scratch_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == full ]]; then printf '%s\n' 'fm_village_bootstrap_full = true' >> "$world/probe.conf"; fi
if [[ "$mode" == clear ]]; then printf '%s\n' 'fm_village_bootstrap_clear_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == home ]]; then printf '%s\n' 'fm_village_bootstrap_home_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == homes ]]; then printf '%s\n' 'fm_village_bootstrap_all_homes_probe = true' >> "$world/probe.conf"; fi
if [[ "$mode" == food ]]; then printf '%s\n' 'fm_village_bootstrap_food_probe = true' 'time_speed = 0' >> "$world/probe.conf"; fi
printf 'Running bootstrap probe (world: %s)\n' "$world"
timeout -k 10 450 "$root/build_-20/freeminer" --server --world "$world" --gameid minetest_game \
	--config "$world/probe.conf" --logfile "$world/server.log" > "$world/stdout.log" 2>&1 || {
		tail -n 50 "$world/server.log" "$world/stdout.log"; exit 1;
	}
if ! rg -q 'VILLAGE_BOOTSTRAP_PASSED' "$world/server.log"; then
	tail -n 50 "$world/server.log" "$world/stdout.log"
	exit 1
fi
printf 'Bootstrap probe passed. Logs and fixture: %s\n' "$world"
