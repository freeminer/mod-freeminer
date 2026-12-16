#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../../../../.." && pwd)"
world="$(mktemp -d /tmp/fm_village_forage.XXXXXX)"
port="$(python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
mkdir -p "$world/worldmods"
ln -s "$root/mods/freeminer/freeminer_mobs" "$world/worldmods/freeminer_mobs"
ln -s "$root/mods/freeminer/freeminer_villagers" "$world/worldmods/freeminer_villagers"
ln -s "$root/mods/freeminer/freeminer_villagers/tests/engine_probe" "$world/worldmods/village_probe"
printf '%s\n' 'gameid = minetest_game' 'backend = sqlite3' 'mg_name = singlenode' \
	'load_mod_freeminer_mobs = true' 'load_mod_freeminer_villagers = true' \
	'load_mod_village_probe = true' 'load_mod_dungeon_loot = false' > "$world/world.mt"
printf '%s\n' 'server_announce = false' 'fm_village_auto_spawn = false' \
	'fm_village_forage_probe = true' 'max_forceloaded_blocks = 16' \
	'fm_mob_far_decision_interval = 0.25' 'enable_weather = false' "port = $port" > "$world/probe.conf"
if [[ -n "${FM_VILLAGE_FORAGE_MOB_WORKERS+x}" ]]; then
	printf 'fm_mob_workers = %s\n' "$FM_VILLAGE_FORAGE_MOB_WORKERS" >> "$world/probe.conf"
fi
if [[ "${FM_VILLAGE_FORAGE_LUA_SCHEDULER:-0}" == 1 ]]; then
	printf '%s\n' 'fm_village_forage_lua_scheduler = true' >> "$world/probe.conf"
fi
printf 'Running forage probe (world: %s)\n' "$world"
server="${FM_ENGINE_BIN:-$root/build_-20/freeminer}"
probe_timeout="${FM_VILLAGE_FORAGE_PROBE_TIMEOUT:-220}"
server_args=(--server)
if [[ "$(basename "$server")" == "freeminerserver" ]]; then server_args=(); fi
timeout -k 10 "$probe_timeout" "$server" "${server_args[@]}" --world "$world" --gameid minetest_game \
	--config "$world/probe.conf" --logfile "$world/server.log" > "$world/stdout.log" 2>&1 || {
		tail -n 40 "$world/server.log" "$world/stdout.log"; exit 1;
	}
if ! rg -q 'VILLAGE_FORAGE_PASSED' "$world/server.log"; then
	tail -n 40 "$world/server.log" "$world/stdout.log"
	exit 1
fi
printf 'Forage probe passed. Logs and fixture: %s\n' "$world"
