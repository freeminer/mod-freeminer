#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
BIN="${FM_ENGINE_BIN:-$ROOT/build_-20/freeminer}"
MODE="${1:-once}"
if [[ "$MODE" != "once" && "$MODE" != "restart" ]]; then
	echo "Usage: $0 [once|restart]" >&2
	exit 2
fi
[[ -x "$BIN" ]] || { echo "Missing engine: $BIN" >&2; exit 1; }
WORLD="$(mktemp -d /tmp/fm_village_cooking.XXXXXX)"
CONFIG="$WORLD/probe.conf"
mkdir -p "$WORLD/worldmods"
ln -s "$ROOT/mods/freeminer/freeminer_mobs" "$WORLD/worldmods/freeminer_mobs"
ln -s "$ROOT/mods/freeminer/freeminer_villagers" "$WORLD/worldmods/freeminer_villagers"
ln -s "$ROOT/mods/freeminer/freeminer_villagers/tests/engine_probe" "$WORLD/worldmods/village_probe"
printf '%s\n' 'gameid = minetest_game' 'backend = sqlite3' 'player_backend = files' \
	'auth_backend = files' 'load_mod_freeminer_mobs = true' \
	'load_mod_freeminer_villagers = true' 'load_mod_village_probe = true' > "$WORLD/world.mt"
printf '%s\n' 'server_announce = false' 'creative_mode = false' 'time_speed = 72' \
	'fm_village_auto_spawn = false' 'max_forceloaded_blocks = 4' \
	"fm_village_cooking_mode = $MODE" 'fm_village_cooking_resume = false' > "$CONFIG"
run_probe() {
	local phase="$1" marker="$2" log="$WORLD/$1.log"
	printf 'Running %s (world: %s)\n' "$phase" "$WORLD"
	(cd "$ROOT" && timeout 100 "$BIN" --server --world "$WORLD" --gameid minetest_game \
		--config "$CONFIG" --logfile "$log" </dev/null >"$WORLD/$phase.stdout" 2>&1) || {
		tail -60 "$WORLD/$phase.stdout" >&2
		return 1
	}
	if ! grep -q "$marker" "$log"; then
		echo "Missing $marker; inspect $log" >&2
		tail -60 "$log" >&2
		return 1
	fi
}
if [[ "$MODE" == "restart" ]]; then
	run_probe first VILLAGE_COOKING_SAVED_COOKING
	printf '%s\n' 'fm_village_cooking_resume = true' >> "$CONFIG"
	run_probe resumed VILLAGE_COOKING_RESUME_PASSED
else
	run_probe live VILLAGE_COOKING_PASSED
fi
printf 'Cooking probe passed. Logs and saved fixture: %s\n' "$WORLD"
