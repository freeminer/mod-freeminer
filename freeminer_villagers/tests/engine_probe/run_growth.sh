#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
BIN="${FM_ENGINE_BIN:-$ROOT/build_-20/freeminer}"
cd "$ROOT"
MODE="${1:-once}"
if [[ "$MODE" != "once" && "$MODE" != "restart" && "$MODE" != "client" &&
	"$MODE" != "sapling" && "$MODE" != "replay" ]]; then
	echo "Usage: $0 [once|restart|client|sapling|replay]" >&2
	exit 2
fi
if [[ "$MODE" == replay && ! -f "${FM_VILLAGE_FIXTURE:-}/world.mt" ]]; then
	echo "Set FM_VILLAGE_FIXTURE to a previously captured growth world" >&2
	exit 2
fi
CLIENT_MODE=false
if [[ "$MODE" == "client" || "$MODE" == "sapling" || "$MODE" == replay ]]; then
	CLIENT_MODE=true
fi
[[ -x "$BIN" ]] || { echo "Missing engine: $BIN" >&2; exit 1; }
WORLD="$(mktemp -d /tmp/fm_village_growth.XXXXXX)"
if [[ "$MODE" == replay ]]; then
	cp -a "$FM_VILLAGE_FIXTURE/." "$WORLD/"
fi
CONFIG="$WORLD/probe.conf"
PORT="$(python3 -c 'import socket
p=socket.socket(); p.bind(("127.0.0.1",0)); port=p.getsockname()[1]
u=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); u.bind(("127.0.0.1",port))
print(port); u.close(); p.close()')"
TIMEOUT="${FM_PROBE_TIMEOUT:-660}"
[[ "$TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { echo 'FM_PROBE_TIMEOUT must be a positive integer' >&2; exit 2; }
server_pid=""
client_pid=""
cleanup() {
	for pid in "$server_pid" "$client_pid"; do
		if [[ -n "$pid" ]]; then
			pkill -TERM -P "$pid" 2>/dev/null || true
			kill "$pid" 2>/dev/null || true
			wait "$pid" 2>/dev/null || true
		fi
	done
}
trap cleanup EXIT INT TERM
mkdir -p "$WORLD/worldmods"
ln -sfn "$ROOT/mods/freeminer/freeminer_mobs" "$WORLD/worldmods/freeminer_mobs"
ln -sfn "$ROOT/mods/freeminer/freeminer_villagers" "$WORLD/worldmods/freeminer_villagers"
ln -sfn "$ROOT/mods/freeminer/freeminer_villagers/tests/engine_probe" \
	"$WORLD/worldmods/village_probe"
printf '%s\n' 'gameid = minetest_game' 'backend = sqlite3' 'player_backend = files' \
	'auth_backend = files' 'mg_name = singlenode' \
	'load_mod_freeminer_mobs = true' 'load_mod_freeminer_villagers = true' \
	'load_mod_village_probe = true' 'load_mod_dungeon_loot = false' > "$WORLD/world.mt"
if [[ "$MODE" == replay ]]; then
	printf '%s\n' 'fm_mob_log_species = freeminer_villagers:villager' \
		'fm_mob_log_events = path' 'debug_log_level = trace' >> "$CONFIG"
fi
time_speed=0
if [[ "$MODE" == sapling ]]; then time_speed=72; fi
printf '%s\n' 'server_announce = false' 'creative_mode = false' "time_speed = $time_speed" \
	'static_spawnpoint = (0,1009.4,5)' \
	'fm_village_auto_spawn = false' 'max_forceloaded_blocks = 4' \
	'enable_weather = false' "port = $PORT" \
	"fm_village_growth_mode = $MODE" 'fm_village_growth_resume = false' \
	"fm_village_growth_client = $CLIENT_MODE" > "$CONFIG"

wait_for_server_ready() {
	for ((attempt=0; attempt<200; attempt++)); do
		if grep -Fq 'VILLAGE_GROWTH_WAITING_CLIENT' "$CURRENT_LOG"; then return 0; fi
		if ! kill -0 "$server_pid" 2>/dev/null; then break; fi
		sleep .1
	done
	echo 'Server did not finish preparing the fixture' >&2
	[[ -f "$CURRENT_LOG" ]] && tail -40 "$CURRENT_LOG" >&2 || true
	return 1
}

start_observer() {
	cat > "$WORLD/client.conf" <<EOF_CLIENT
video_driver = null
name = village_observer
password = village_probe_password
enable_sound = false
enable_minimap = false
enable_post_processing = false
viewing_range = 32
fps_max = 10
port = $PORT
EOF_CLIENT
	ALSOFT_DRIVERS=null timeout "$((TIMEOUT + 20))" "$BIN" --config "$WORLD/client.conf" \
		--address 127.0.0.1 --port "$PORT" --password village_probe_password --go \
		--logfile "$WORLD/client.log" </dev/null > "$WORLD/client.stdout" 2>&1 &
	client_pid=$!
	for ((attempt=0; attempt<160; attempt++)); do
		if grep -q 'VILLAGE_GROWTH_CLIENT_JOINED' "$CURRENT_LOG"; then return 0; fi
		if ! kill -0 "$client_pid" 2>/dev/null; then break; fi
		sleep .25
	done
	echo 'Observer did not join' >&2
	for file in "$WORLD/client.log" "$WORLD/client.stdout" "$CURRENT_LOG"; do
		[[ -f "$file" ]] && tail -40 "$file" >&2 || true
	done
	return 1
}

stop_observer() {
	if [[ -z "$client_pid" ]]; then return 0; fi
	for ((attempt=0; attempt<40; attempt++)); do
		if ! kill -0 "$client_pid" 2>/dev/null; then break; fi
		sleep .25
	done
	if kill -0 "$client_pid" 2>/dev/null; then kill "$client_pid" 2>/dev/null || true; fi
	wait "$client_pid" 2>/dev/null || true
	client_pid=""
}

run_probe() {
	local phase="$1" marker="$2"
	CURRENT_LOG="$WORLD/$phase.log"
	: > "$CURRENT_LOG"
	printf 'Running %s (world: %s)\n' "$phase" "$WORLD"
	timeout -k 10 "$TIMEOUT" "$BIN" --server --world "$WORLD" --gameid minetest_game \
		--config "$CONFIG" --port "$PORT" --logfile "$CURRENT_LOG" \
		</dev/null > "$WORLD/$phase.stdout" 2>&1 &
	server_pid=$!
	if [[ "$CLIENT_MODE" == true ]]; then
		wait_for_server_ready
		start_observer
	fi
	if ! wait "$server_pid"; then
		echo "Server failed during $phase" >&2
		for file in "$CURRENT_LOG" "$WORLD/$phase.stdout"; do
			[[ -f "$file" ]] && tail -60 "$file" >&2 || true
		done
		return 1
	fi
	server_pid=""
	if ! grep -q "$marker" "$CURRENT_LOG"; then
		echo "Missing $marker; inspect $CURRENT_LOG" >&2
		[[ -f "$CURRENT_LOG" ]] && tail -60 "$CURRENT_LOG" >&2 || true
		return 1
	fi
	stop_observer
}
if [[ "$MODE" == "once" ]]; then
	run_probe live VILLAGE_GROWTH_PASSED

elif [[ "$MODE" == "sapling" ]]; then
	run_probe live VILLAGE_GROWTH_SAPLING_CALLBACK_PASSED

elif [[ "$MODE" == replay ]]; then
	printf '%s\n' 'fm_village_growth_resume = true' 'fm_village_growth_client = true' >> "$CONFIG"
	run_probe replayed VILLAGE_GROWTH_CLIENT_PASSED

else
	run_probe first VILLAGE_GROWTH_SAVED_FIRST_HARVEST
	printf '%s\n' 'fm_village_growth_resume = true' >> "$CONFIG"
	if [[ "$MODE" == "client" ]]; then
		printf '%s\n' 'fm_village_growth_client = true' >> "$CONFIG"
	fi
	run_probe resumed "$([[ "$MODE" == client ]] && echo VILLAGE_GROWTH_CLIENT_PASSED || \
		echo VILLAGE_GROWTH_RESUME_PASSED)"
fi
printf 'Growth probe passed. Logs and saved fixture: %s\n' "$WORLD"
