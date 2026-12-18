#!/usr/bin/env bash
# Evidence-only re-check of gap 4: does the ctl reply to
#   data get block <pos> Items
# expose the chest loot's minecraft:potion_contents components at this pin?
#
# Gate FIRST. If the parsed reply does not expose components, record
# blocked(no-ctl-component-readout) with the verbatim reply and stop: a stopped
# report is complete. No version bump, no repack, no [[versions]] record.
#
# Content-only port: runs on the shared unmodded game from shared-bin.sh env,
# with the pin-matched 26.3 root (the default prepared root moved block-tags.json
# and the shared binary cannot launch against it).
# Evidence: ports/_shared/evidence/betterwitchhuts/e2e-potions.log
set -euo pipefail

CLONE=${CLONE:-$PWD}
PORT=${PORT:-$CLONE}
EVIDENCE=${EVIDENCE:-$CLONE/ports/_shared/evidence/betterwitchhuts}
RES=${RES:-/home/adlf/.cache/horizon-e2e/root/data/horizon-launcher/versions/nightly-2026-11-20-0a875da/.local/horizon-client/26.3}
HMOD=$PORT/content/betterwitchhuts.hmod
GATE_ONLY=${GATE_ONLY:-0}

[ -x "${CTL:-}" ] || { echo "missing horizon-ctl (set CTL; use ports/tools/shared-bin.sh env)" >&2; exit 1; }
[ -x "${GAME:-}" ] || { echo "missing horizon-client (set GAME; use ports/tools/shared-bin.sh env)" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }
[ -f "$HMOD" ] || { echo "missing artifact: $HMOD" >&2; exit 1; }
mkdir -p "$EVIDENCE" "${E2E_TMP:-/tmp/opencode}"
SCRATCH=$(mktemp -d "${E2E_TMP:-/tmp/opencode}/bwpotions.XXXXXX")
export HORIZON_HOME=$SCRATCH/home HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data XDG_CONFIG_HOME=$SCRATCH/config HORIZON_NO_AUDIO=1
mkdir -p "$HORIZON_HOME"

SOCK=
VERDICT=
say() { echo "+ $*"; }
fail() { VERDICT="FAIL: $*"; echo "$VERDICT" >&2; return 1; }
blocked() { VERDICT="BLOCKED: $*"; echo "$VERDICT" >&2; return 1; }
ctl() { "$CTL" --socket "$SOCK" "$@"; }
run_cmd() { ctl command "$1" | jq -r '.chat[]?'; }
chat_has() { ctl messages 60 | jq -r '.chat[]?' | grep -qF "$1"; }

cleanup() {
    local code=$?
    if [ -n "$SOCK" ]; then ctl quit >/dev/null 2>&1 || true; fi
    sleep 1
    rm -rf "$SCRATCH" || true
    echo "EXIT:$code"
    exit "$code"
}
trap cleanup EXIT

launch() { # name world dev-mod...
    local name=$1 world=$2
    shift 2
    SOCK=${E2E_TMP:-/tmp/opencode}/bwpotions-$name.sock
    rm -f "$SOCK"
    HORIZON_HOME=$SCRATCH/$name/home
    mkdir -p "$HORIZON_HOME"
    export HORIZON_HOME
    say "launch $name (offscreen, creative, args: $*)"
    "$CTL" --socket "$SOCK" launch \
        --game "$GAME" --world "$world" --seed 20261105 --creative --offscreen --wait \
        --game-dir "$SCRATCH/$name" --resources "$RES" "$@" \
        >"$SCRATCH/launch-$name.log" 2>&1 \
        || { echo "--- launch-$name.log ---" >&2; cat "$SCRATCH/launch-$name.log" >&2; fail "leg $name: ctl launch failed"; }
    ctl wait-ready 240
    run_cmd "forceload add -16 -16 112 112" >/dev/null
    ctl time 1000 >/dev/null
    ctl command "tp @s 24.5 90 24.5 180 30" >/dev/null
    ctl wait 40
}

say "run: CTL=$CTL GAME=$GAME RES=$RES GATE_ONLY=$GATE_ONLY"
say "artifact $HMOD ($(sha256sum "$HMOD" | cut -d' ' -f1))"

if [ "${CONTROL_FAIL:-0}" = 1 ]; then
    # Differential: without the package's carried loot table, the very same
    # data-get assertion must fail. The template id is unknown without
    # --dev-mod, so put a plain vanilla chest at the same position, open it and
    # read its Items: there is no potion_contents to find.
    launch control WitchHutsPotionsControl
    said=$(ctl command "place template betterwitchhuts:witch_hut_lg 64 64 64" \
           | jq -r '.chat[]?' | grep -F -i 'no template' | tail -1)
    echo "place template betterwitchhuts:witch_hut_lg -> ${said:-<no refusal printed>}"
    run_cmd "setblock 72 67 72 minecraft:chest" >/dev/null
    ctl wait 20
    ctl command "tp @s 72.5 68 70.5 180 40" >/dev/null
    ctl wait 10
    ctl interact 72 67 72 >/dev/null 2>&1 || true
    ctl wait 10
    RAW=$(ctl command "data get block 72 67 72 Items")
    PARSED=$(printf '%s\n' "$RAW" | jq -r '.chat[]?' 2>/dev/null || true)
    echo "control: verbatim reply: $PARSED"
    if printf '%s\n' "$PARSED" | grep -q 'potion_contents'; then
        fail "control: a plain vanilla chest exposed potion_contents - the assertion is vacuous"
    fi
    fail "control: without --dev-mod the template id is unknown and a plain chest at 72,67,72 exposes no minecraft:potion_contents, so the default leg's components come from the carried loot table"
fi

launch potions WitchHutsPotions --dev-mod "$HMOD"
leg_log="$SCRATCH/leg-potions.log"
ctl logs --lines 20000 > "$leg_log"

say "P: the content loads by itself"
grep -q 'content from 1 mod(s)' "$leg_log" || { tail -20 "$leg_log" >&2; fail "leg P: no 'content from 1 mod(s)'"; }

# Same cleared site as the hut leg: air everywhere with one stone pillar at the
# chunk centre so the lg template places at a known height.
run_cmd "fill 8 54 8 39 79 39 minecraft:air" >/dev/null
run_cmd "fill 8 80 8 39 90 39 minecraft:air" >/dev/null
run_cmd "fill 23 54 23 25 64 25 minecraft:stone" >/dev/null
ctl wait 20

say "P: place template betterwitchhuts:witch_hut_lg 64 64 64"
ctl command "place template betterwitchhuts:witch_hut_lg 64 64 64" >/dev/null
ctl wait 40
chest=$(ctl block 72 67 72 | jq -r '.block')
echo "P: block at 72,67,72 is $chest"
[ "$chest" = "minecraft:chest" ] || fail "leg P: the lg template's chest is not at 72,67,72 (got $chest)"

# Only the north face of the embedded chest is visible; open it like a player
# so its loot roll is unpacked into the block entity before the data get.
say "P: ctl interact on the chest at 72,67,72"
ctl command "tp @s 72.5 68 70.5 180 40" >/dev/null
ctl wait 20
ctl interact 72 67 72
ctl wait 10

items=$(ctl container 72 67 72 | jq -r '[.slots[] | select(. != null) | .item] | join(", ")')
echo "P: container items after interact: $items"

# ---- GATE: does the parsed reply expose components at this pin? ----
say 'P: ctl command "data get block 72 67 72 Items"'
RAW=$(ctl command "data get block 72 67 72 Items")
printf '%s\n' "$RAW" > "$SCRATCH/data-get-raw.json"
echo "P: verbatim reply (raw JSON):"
echo "$RAW"
echo "P: verbatim reply (parsed chat lines):"
PARSED=$(printf '%s\n' "$RAW" | jq -r '.chat[]?' 2>/dev/null || true)
printf '%s\n' "$PARSED"

if [ -z "$PARSED" ]; then
    blocked "no-ctl-component-readout: the data get block reply carried no parsed chat lines (verbatim reply above)"
fi
if ! printf '%s\n' "$PARSED" | grep -q 'potion_contents'; then
    blocked "no-ctl-component-readout: the parsed data get block reply exposes no minecraft:potion_contents component (verbatim reply above)"
fi

# Gate passed: components are exposed. Now try the concrete split the slice asks
# for: a stack whose potion_contents is minecraft:water, and another stack whose
# id is minecraft:splash_potion. The loot rolls 2-4 of 7 weighted entries, so a
# single roll may not contain both; sample a few fresh placements if needed.
echo "P: component readout gate PASSED - potion_contents is present in the parsed reply"

check_split() {
    local text=$1
    local water splash
    water=$(printf '%s\n' "$text" | grep -c 'minecraft:water' || true)
    splash=$(printf '%s\n' "$text" | grep -c 'minecraft:splash_potion' || true)
    echo "P: water-hits=$water splash_potion-hits=$splash"
    [ "$water" -ge 1 ] && [ "$splash" -ge 1 ]
}

if check_split "$PARSED"; then
    echo "PASS: the parsed data get block reply exposes minecraft:potion_contents with potion water on one stack and a minecraft:splash_potion id on another"
    exit 0
fi

if [ "$GATE_ONLY" = 1 ]; then
    echo "P: GATE_ONLY=1 - component readout is exposed; the water/splash split needs more rolls (next slice)"
    exit 0
fi

# Sample more rolls: clear, re-place, reopen, read again.
for attempt in 1 2 3 4 5 6 7 8; do
    say "P: split sample $attempt"
    run_cmd "fill 68 65 68 77 70 77 minecraft:air" >/dev/null
    ctl wait 10
    ctl command "place template betterwitchhuts:witch_hut_lg 64 64 64" >/dev/null
    ctl wait 30
    ctl command "tp @s 72.5 68 70.5 180 40" >/dev/null
    ctl wait 10
    ctl interact 72 67 72 >/dev/null 2>&1 || true
    ctl wait 10
    RAW=$(ctl command "data get block 72 67 72 Items")
    PARSED=$(printf '%s\n' "$RAW" | jq -r '.chat[]?' 2>/dev/null || true)
    printf '%s\n' "$PARSED" > "$SCRATCH/data-get-sample-$attempt.txt"
    echo "P: sample $attempt verbatim reply: $PARSED"
    if check_split "$PARSED"; then
        echo "PASS: the parsed data get block reply exposes minecraft:potion_contents with potion water on one stack and a minecraft:splash_potion id on another (sample $attempt)"
        exit 0
    fi
done

fail "leg P: the reply exposes components, but no sampled roll carried both minecraft:water and a minecraft:splash_potion id (see the verbatim replies above)"
