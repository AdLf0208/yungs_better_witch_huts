#!/usr/bin/env bash
# In-game proof of the SECOND carried family: betterwitchhuts:witch_circle.
#
# Slice 1 carried both of the mod's structures, but its e2e only proved the
# witch_hut. This leg closes that parity gap: it places the carried circle
# structure, asserts the circle's own palette (campfire, stone-brick family,
# stone-brick stairs) and asserts that every gray-stained-glass placeholder was
# consumed by the rewritten processor list (the gray-glass yung_pillar rule).
# The control leg (no --dev-mod) must refuse the id; SELFTEST=1 asserts the
# opposite of the placeholder fix and must fail.
#
# Content-only port: runs on the shared unmodded game from shared-bin.sh env.
# Evidence: ports/_shared/evidence/betterwitchhuts/e2e-circle-*.log
set -euo pipefail

CLONE=${CLONE:-$PWD}
PORT=${PORT:-$CLONE}
EVIDENCE=${EVIDENCE:-$CLONE/ports/_shared/evidence/betterwitchhuts}
RES=${RES:-${HORIZON_RES:-/home/adlf/Desktop/horizon/.local/horizon-client/26.3}}
HMOD=$PORT/content/betterwitchhuts.hmod
SELFTEST=${SELFTEST:-0}
CONTROL_FAIL=${CONTROL_FAIL:-0}

[ -x "${CTL:-}" ] || { echo "missing horizon-ctl (set CTL; use ports/tools/shared-bin.sh env)" >&2; exit 1; }
[ -x "${GAME:-}" ] || { echo "missing horizon-client (set GAME; use ports/tools/shared-bin.sh env)" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }
[ -f "$HMOD" ] || { echo "missing artifact: $HMOD" >&2; exit 1; }
mkdir -p "$EVIDENCE" "${E2E_TMP:-/tmp/opencode}"
SCRATCH=$(mktemp -d "${E2E_TMP:-/tmp/opencode}/bwcircle.XXXXXX")
export HORIZON_HOME=$SCRATCH/home HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data XDG_CONFIG_HOME=$SCRATCH/config HORIZON_NO_AUDIO=1
mkdir -p "$HORIZON_HOME"

SOCK=
say() { echo "+ $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }
ctl() { "$CTL" --socket "$SOCK" "$@"; }
game_dir() { echo "$SCRATCH/$1"; }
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
    SOCK=${E2E_TMP:-/tmp/opencode}/bwcircle-$name.sock
    rm -f "$SOCK"
    HORIZON_HOME=$(game_dir "$name")/home
    mkdir -p "$HORIZON_HOME"
    export HORIZON_HOME
    say "launch $name (offscreen, creative, args: $*)"
    "$CTL" --socket "$SOCK" launch \
        --game "$GAME" --world "$world" --seed 20261105 --creative --offscreen --wait \
        --game-dir "$(game_dir "$name")" --resources "$RES" "$@" \
        >"$SCRATCH/launch-$name.log" 2>&1 \
        || { echo "--- launch-$name.log ---" >&2; cat "$SCRATCH/launch-$name.log" >&2; fail "leg $name: ctl launch failed"; }
    ctl wait-ready 240
    run_cmd "forceload add -16 -16 112 112" >/dev/null
    ctl time 1000 >/dev/null
    ctl command "tp @s 24.5 90 24.5 180 30" >/dev/null
    ctl wait 40
}

counts() { ctl blocks "$1" "$2" "$3" "$4" "$5" "$6" | jq -r '.counts'; }
count_of() { counts "$1" "$2" "$3" "$4" "$5" "$6" | jq -r --arg b "$7" '.[$b] // 0'; }
# A stone-brick-family count that tolerates the processor's random variants.
brick_family() {
    ctl blocks "$1" "$2" "$3" "$4" "$5" "$6" \
        | jq '[.counts | to_entries[] | select(.key | test("minecraft:(stone_bricks|mossy_stone_bricks|cracked_stone_bricks)")) | .value] | add // 0'
}
slab_family() {
    ctl blocks "$1" "$2" "$3" "$4" "$5" "$6" \
        | jq '[.counts | to_entries[] | select(.key | test("minecraft:stone_brick_slab")) | .value] | add // 0'
}

# Same cleared site as the hut leg: air everywhere with one stone pillar left
# at the chunk centre so the WORLD_SURFACE_WG start height is well defined and
# the gray-glass pillar column has somewhere to run down into.
prepare_site() {
    run_cmd "fill 8 54 8 39 79 39 minecraft:air" >/dev/null
    run_cmd "fill 8 80 8 39 90 39 minecraft:air" >/dev/null
    run_cmd "fill 23 54 23 25 64 25 minecraft:stone" >/dev/null
}

dump_log() {
    local prefix=e2e-circle
    [ "$SELFTEST" = 1 ] && prefix=e2e-circle-selftest
    ctl logs --lines 20000 > "$EVIDENCE/$prefix-game.log" 2>/dev/null || true
}

leg_circle() {
    launch circle WitchHutsCircle --dev-mod "$HMOD"
    local log="$SCRATCH/leg-circle.log"
    ctl logs --lines 20000 > "$log"

    say "D: the content loads by itself"
    grep -q 'content from 1 mod(s)' "$log" || { tail -20 "$log" >&2; fail "leg D: no 'content from 1 mod(s)'"; }

    prepare_site
    ctl wait 20
    run_cmd "kill @e[type=minecraft:witch]" >/dev/null || true
    run_cmd "kill @e[type=minecraft:cat]" >/dev/null || true
    ctl wait 5

    say "D: place structure betterwitchhuts:witch_circle 16 70 16"
    ctl command "place structure betterwitchhuts:witch_circle 16 70 16" >/dev/null
    ctl wait 40
    chat_has 'Generated structure "betterwitchhuts:witch_circle"' \
        || { ctl messages 40 | jq -r '.chat[]?' >&2; fail "leg D: the circle structure did not place"; }
    echo "D: $(ctl messages 20 | jq -r '.chat[]?' | grep -F 'Generated structure' | tail -1)"

    local box="8 53 8 39 84 39"
    local gray campfire bricks slabs chiseled
    gray=$(count_of $box minecraft:gray_stained_glass)
    campfire=$(count_of $box minecraft:campfire)
    bricks=$(brick_family $box)
    slabs=$(slab_family $box)
    chiseled=$(count_of $box minecraft:chiseled_stone_bricks)
    echo "D: gray_stained_glass=$gray campfire=$campfire stone_brick_family=$bricks stone_brick_slab=$slabs chiseled_stone_bricks=$chiseled"
    # The template's own palette (decoded from witch_circle.nbt) is campfire,
    # chiseled_stone_bricks, gray_stained_glass, jigsaw, mossy_cobblestone,
    # stone_brick_slab, stone_bricks and water_cauldron - note the slab, NOT a
    # stair (FINDINGS.md's "stairs" was a loose description; the jar wins).
    [ "$campfire" -ge 1 ] || fail "leg D: no campfire (the circle template did not place)"
    [ "$bricks" -ge 1 ] || fail "leg D: no stone-brick-family block (the circle's floor/randomizer did not place)"
    [ "$slabs" -ge 1 ] || fail "leg D: no stone-brick slab (the circle's rim did not place)"
    [ "$chiseled" -ge 1 ] || fail "leg D: no chiseled stone bricks (the circle's centre did not place)"
    [ "$gray" -eq 0 ] || fail "leg D: $gray gray stained glass placeholders survived (the pillar processor did not run)"

    if [ "$SELFTEST" = 1 ]; then
        say "SELFTEST: assert the opposite of the gray-glass fix"
        [ "$gray" -ne 0 ] || fail "SELFTEST: expected $gray gray stained glass placeholders and found none - the real assertion (that it is 0) can fail"
        echo "SELFTEST: unexpected gray stained glass present"
    fi
    dump_log
}

say "run: CTL=$CTL GAME=$GAME SELFTEST=$SELFTEST"
say "artifact $HMOD ($(sha256sum "$HMOD" | cut -d' ' -f1))"

if [ "$CONTROL_FAIL" = 1 ]; then
    # The red in-game leg: no --dev-mod, so the package's own circle id must be
    # the reason the assertion fails.
    launch control WitchHutsCircleControl
    prepare_site
    ctl command "place structure betterwitchhuts:witch_circle 16 70 16" >/dev/null
    ctl wait 20
    said=$(ctl messages 40 | jq -r '.chat[]?' | grep -F 'There is no structure with type' | tail -1)
    echo "place structure betterwitchhuts:witch_circle -> ${said:-<no refusal>}"
    [ -n "$said" ] || fail "control: without --dev-mod the game did not refuse the circle id"
    fail "control: without --dev-mod betterwitchhuts:witch_circle is unknown ($said), so the default leg's circle is the package's"
fi

if [ "$SELFTEST" = 1 ]; then
    leg_circle
    fail "SELFTEST: the false assertion did not fire"
fi

leg_circle
echo
echo "PASS: the carried betterwitchhuts:witch_circle structure places in game from the content package; its own campfire, chiseled stone bricks, stone-brick family and stone-brick slabs are present, and every gray-stained-glass placeholder was consumed by the rewritten horizon:yung_pillar processor; without --dev-mod the same id is refused (control leg)."
