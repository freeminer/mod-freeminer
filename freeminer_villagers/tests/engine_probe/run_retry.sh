#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../../../../.." && pwd)"
world="$(mktemp -d /tmp/fm_village_retry.XXXXXX)"
port="$(python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
mkdir -p "$world/worldmods"
ln -s "$root/mods/freeminer/freeminer_mobs" "$world/worldmods/freeminer_mobs"
ln -s "$root/mods/freeminer/freeminer_villagers" "$world/worldmods/freeminer_villagers"
ln -s "$root/mods/freeminer/freeminer_villagers/tests/engine_probe" "$world/worldmods/village_probe"
printf '%s\n' 'gameid = minetest_game' 'backend = sqlite3' 'mg_name = singlenode' \
	'load_mod_freeminer_mobs = true' 'load_mod_freeminer_villagers = true' \
	'load_mod_village_probe = true' > "$world/world.mt"
printf '%s\n' 'server_announce = false' 'fm_village_auto_spawn = false' \
	'fm_village_retry_probe = true' "port = $port" > "$world/probe.conf"
timeout 30 "$root/build_-20/freeminer" --server --world "$world" --gameid minetest_game \
	--config "$world/probe.conf" --logfile "$world/server.log" > "$world/stdout.log" 2>&1 || {
		tail -n 40 "$world/server.log" "$world/stdout.log"; exit 1;
	}
if ! rg -q 'VILLAGE_RETRY_FIXTURE_PASSED' "$world/server.log"; then
	tail -n 40 "$world/server.log" "$world/stdout.log"
	exit 1
fi
printf 'Village retry probe passed: %s\n' "$world"
