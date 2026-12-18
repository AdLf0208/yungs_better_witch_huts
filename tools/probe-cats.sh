#!/usr/bin/env bash
# GATE probe: can a natural cat spawn be observed in a placed Better Witch Hut
# at this pin?  Evidence-only slice — no product bytes are changed.
#
# Two observations, each printed verbatim:
#   (a) cats within 40 blocks right after /place structure (mobs pool / overrides)
#   (b) cats within 40 blocks after killing all cats and waiting one full
#       1200-tick CatSpawner cycle (the tag-reading oracle in cat_spawner.rs)
#
# If neither observation yields a cat, the gate has failed: this script prints
# BLOCKED: no-cat-spawn-oracle with the verbatim ctl replies and exits 1.
set -euo pipefail

CLONE=/home/adlf/Desktop/all_the_mods_10_rust_rewrite
PORT=$CLONE/ports/betterwitchhuts
RES=${RES:-/home/adlf/.cache/horizon-e2e/root/data/horizon-launcher/versions/nightly-2026-11-20-0a875da/.local/horizon-client/26.3}
HMOD=$PORT/content/betterwitchhuts.hmod

[ -x "${CTL:-}" ] || { echo "missing horizon-ctl (set CTL; use shared-bin.sh env)" >&2; exit 1; }
[ -x "${GAME:-}" ] || { echo "missing horizon-client (set GAME; use shared-bin.sh env)" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }
[ -f "$HMOD" ] || { echo "missing artifact: $HMOD" >&2; exit 1; }

SCRATCH=$(mktemp -d "${E2E_TMP:-/tmp/opencode}/bwcatsgate.XXXXXX")
export HORIZON_HOME=$SCRATCH/home HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data XDG_CONFIG_HOME=$SCRATCH/config HORIZON_NO_AUDIO=1
mkdir -p "$HORIZON_HOME"
SOCK=
VERDICT=
say() { echo "+ $*"; }
blocked() { VERDICT="BLOCKED: $*"; echo "$VERDICT" >&2; return 1; }
ctl() { "$CTL" --socket "$SOCK" "$@"; }
run_cmd() { ctl command "$1" | jq -r '.chat[]?'; }
cat_count() { ctl entities 40 cat | jq -r '[.entities[]? | select(.type == "minecraft:cat")] | length'; }

cleanup() {
    local code=$?
    if [ -n "$SOCK" ]; then ctl quit >/dev/null 2>&1 || true; fi
    sleep 1
    rm -rf "$SCRATCH" || true
    echo "EXIT:$code"
    exit "$code"
}
trap cleanup EXIT

say "run: CTL=$CTL GAME=$GAME RES=$RES"
say "artifact $HMOD ($(sha256sum "$HMOD" | cut -d' ' -f1))"

SOCK=${E2E_TMP:-/tmp/opencode}/bwcatsgate.sock
rm -f "$SOCK"
HORIZON_HOME=$SCRATCH/home; export HORIZON_HOME
"$CTL" --socket "$SOCK" launch \
    --game "$GAME" --world WitchHutsCatsGate --seed 20261105 --creative --offscreen --wait \
    --game-dir "$SCRATCH" --resources "$RES" --dev-mod "$HMOD" \
    >"$SCRATCH/launch.log" 2>&1 || { cat "$SCRATCH/launch.log" >&2; blocked "no-cat-spawn-oracle: ctl launch failed"; }
ctl wait-ready 240
run_cmd "forceload add -16 -16 112 112" >/dev/null
ctl time 1000 >/dev/null

# Cleared site with one stone pillar at the chunk centre (the harness pattern
# from slice 1 that makes the jigsaw start height deterministic).
run_cmd "fill 8 54 8 39 79 39 minecraft:air" >/dev/null
run_cmd "fill 8 80 8 39 90 39 minecraft:air" >/dev/null
run_cmd "fill 23 54 23 25 64 25 minecraft:stone" >/dev/null
ctl wait 20
ctl command "tp @s 24.5 90 24.5 180 30" >/dev/null
ctl wait 20

# Ensure a clean baseline: no cats before the placement.
run_cmd "kill @e[type=minecraft:cat]" >/dev/null || true
ctl wait 10
BASE=$(cat_count)
echo "GATE: cats before placement within 40 blocks: $BASE"

say "GATE: /place structure betterwitchhuts:witch_hut 16 70 16"
REPLY=$(ctl command "place structure betterwitchhuts:witch_hut 16 70 16")
echo "GATE: place reply verbatim: $REPLY"
ctl wait 60

# Observation (a): cats present right after placement.
RAW_A=$(ctl entities 40 cat)
echo "GATE: observation (a) verbatim ctl entities 40 cat reply:"
echo "$RAW_A"
COUNT_A=$(printf '%s\n' "$RAW_A" | jq -r '[.entities[]? | select(.type == "minecraft:cat")] | length')
echo "GATE: observation (a) parsed cat count: $COUNT_A"

# Observation (b): kill every cat, then wait one full CatSpawner period so any
# cat seen afterwards must have come from the tag-reading spawner.
run_cmd "kill @e[type=minecraft:cat]" >/dev/null || true
ctl wait 10
ZERO=$(cat_count)
echo "GATE: cats after kill within 40 blocks: $ZERO"
say "GATE: waiting 1250 ticks for one CatSpawner cycle (TICK_DELAY=1200)"
ctl wait 1250
RAW_B=$(ctl entities 40 cat)
echo "GATE: observation (b) verbatim ctl entities 40 cat reply:"
echo "$RAW_B"
COUNT_B=$(printf '%s\n' "$RAW_B" | jq -r '[.entities[]? | select(.type == "minecraft:cat")] | length')
echo "GATE: observation (b) parsed cat count: $COUNT_B"

if [ "$COUNT_A" -ge 1 ] || [ "$COUNT_B" -ge 1 ]; then
    echo "GATE: PASS - a natural cat spawn is observable (a=$COUNT_A, b=$COUNT_B)"
    exit 0
fi

blocked "no-cat-spawn-oracle: after placing betterwitchhuts:witch_hut and ticking a full 1200-tick CatSpawner cycle, ctl entities 40 cat reported 0 cats both immediately (a=$COUNT_A) and after the cycle (b=$COUNT_B); verbatim replies are printed above"
