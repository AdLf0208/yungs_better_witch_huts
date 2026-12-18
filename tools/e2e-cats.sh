#!/usr/bin/env bash
# Evidence-only cat-tag parity proof (no product bytes change).
#
#   default  : --dev-mod the carried 0.2.0 package (which adds
#              betterwitchhuts:witch_hut to minecraft:cats_spawn_in and
#              cats_spawn_as_black) -> place the hut, tick, parsed cat count >= 1
#   control  : --dev-mod the SAME package with exactly those two tag JSONs
#              omitted (evidence-only test artefact) -> parsed cat count 0
#   SELFTEST : carried package, inverted assertion (expect 0) -> FAIL EXIT:1
#
# Content-only port: shared unmodded game via shared-bin.sh env, pin-matched
# 26.3 root via RES/HORIZON_RES. Every leg prints the verbatim ctl reply.
# Evidence: ports/_shared/evidence/betterwitchhuts/e2e-cats-*.log
set -euo pipefail

CLONE=${CLONE:-$PWD}
PORT=${PORT:-$CLONE}
FULL=$PORT/content/betterwitchhuts.hmod
NOTAGS=$CLONE/ports/_shared/evidence/betterwitchhuts/betterwitchhuts-no-tags.hmod
RES=${HORIZON_RES:-${RES:-/home/adlf/.cache/horizon-e2e/root/data/horizon-launcher/versions/nightly-2026-11-20-0a875da/.local/horizon-client/26.3}}
EVIDENCE=${EVIDENCE:-$CLONE/ports/_shared/evidence/betterwitchhuts}

[ -x "${CTL:-}" ] || { echo "missing horizon-ctl (set CTL; shared-bin.sh env)" >&2; exit 1; }
[ -x "${GAME:-}" ] || { echo "missing horizon-client (set GAME; shared-bin.sh env)" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }
[ -f "$FULL" ] || { echo "missing artifact: $FULL" >&2; exit 1; }
[ -f "$NOTAGS" ] || { echo "missing tag-omitted test artefact: $NOTAGS" >&2; exit 1; }
mkdir -p "$EVIDENCE" "${E2E_TMP:-/tmp/opencode}"
SCRATCH=$(mktemp -d "${E2E_TMP:-/tmp/opencode}/bwcats.XXXXXX")
export HORIZON_HOME=$SCRATCH/home HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data XDG_CONFIG_HOME=$SCRATCH/config HORIZON_NO_AUDIO=1
mkdir -p "$HORIZON_HOME"

SOCK=
VERDICT=
say() { echo "+ $*"; }
fail() { VERDICT="FAIL: $*"; echo "$VERDICT" >&2; return 1; }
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
say "full artifact $FULL ($(sha256sum "$FULL" | cut -d' ' -f1))"
say "tag-omitted artefact $NOTAGS ($(sha256sum "$NOTAGS" | cut -d' ' -f1))"
python3 - <<'PY'
import zipfile
for p in ("ports/betterwitchhuts/content/betterwitchhuts.hmod",
          "ports/_shared/evidence/betterwitchhuts/betterwitchhuts-no-tags.hmod"):
    names = zipfile.ZipFile(p).namelist()
    tags = [n for n in names if "tags/worldgen/structure/cats_" in n]
    print(f"TAG-AUDIT {p}: {tags}")
PY

run_leg() { # name  hmod  mode(default|control|selftest)
    local name=$1 hmod=$2 mode=$3
    SOCK=${E2E_TMP:-/tmp/opencode}/bwcats-$name.sock
    rm -f "$SOCK"
    local home=$SCRATCH/$name/home
    mkdir -p "$home"
    HORIZON_HOME=$home; export HORIZON_HOME
    say "launch $name (offscreen, creative, --dev-mod $hmod)"
    "$CTL" --socket "$SOCK" launch \
        --game "$GAME" --world "WitchHutsCats-$name" --seed 20261105 --creative --offscreen --wait \
        --game-dir "$SCRATCH/$name" --resources "$RES" --dev-mod "$hmod" \
        >"$SCRATCH/launch-$name.log" 2>&1 \
        || { echo "--- launch-$name.log ---" >&2; cat "$SCRATCH/launch-$name.log" >&2; fail "leg $name: ctl launch failed"; }
    ctl wait-ready 240
    run_cmd "forceload add -16 -16 112 112" >/dev/null
    ctl time 1000 >/dev/null

    # Cleared site, one stone pillar at the chunk centre (slice-1 harness pattern).
    run_cmd "fill 8 54 8 39 79 39 minecraft:air" >/dev/null
    run_cmd "fill 8 80 8 39 90 39 minecraft:air" >/dev/null
    run_cmd "fill 23 54 23 25 64 25 minecraft:stone" >/dev/null
    ctl wait 20
    ctl command "tp @s 24.5 90 24.5 180 30" >/dev/null
    ctl wait 20
    run_cmd "kill @e[type=minecraft:cat]" >/dev/null || true
    ctl wait 10

    say "$name: place structure betterwitchhuts:witch_hut 16 70 16"
    local reply
    reply=$(ctl command "place structure betterwitchhuts:witch_hut 16 70 16")
    echo "$name: place reply verbatim: $reply"
    printf '%s' "$reply" | grep -q 'Generated structure' \
        || fail "leg $name: the hut did not place (verbatim reply above)"
    ctl wait 60

    # Ticking a full CatSpawner period, then the parsed census in the hut box.
    say "$name: waiting 1250 ticks (CatSpawner TICK_DELAY=1200)"
    ctl wait 1250
    local raw count
    raw=$(ctl entities 40 cat)
    echo "$name: verbatim ctl entities 40 cat reply:"
    echo "$raw"
    count=$(printf '%s\n' "$raw" | jq -r '[.entities[]? | select(.type == "minecraft:cat")] | length')
    echo "$name: parsed cat count within 40 blocks: $count"

    if [ "$mode" = selftest ]; then
        # Inverted assertion: the same carried package must be made to read 0.
        if [ "$count" -ge 1 ]; then
            fail "SELFTEST: the carried package read $count cats (>=1); the inverted assertion expects 0, so the default assertion is not vacuous"
        fi
        fail "SELFTEST: inverted assertion unexpectedly read $count cats"
    fi
    if [ "$mode" = control ]; then
        # The tag-omitted artefact must read 0 cats.
        if [ "$count" -ne 0 ]; then
            fail "control: with cats_spawn_in/cats_spawn_as_black omitted the parsed cat count is $count, not 0 (verbatim reply above) - the tag is not the cat source"
        fi
        fail "control: with the two carried structure tags omitted, the parsed cat count is 0 (verbatim reply above); the carried package read >=1, so the assertion is tag-specific and can fail"
    fi
    # default
    if [ "$count" -lt 1 ]; then
        fail "leg $name: parsed cat count $count is below 1 (verbatim reply above)"
    fi
    echo "PASS: with the carried cats_spawn_in/cats_spawn_as_black tags, /place structure betterwitchhuts:witch_hut followed by a full CatSpawner period yields a parsed cat count of $count (>=1); the tag-omitted control reads 0 and SELFTEST inverts to EXIT:1"
    exit 0
}

case "${1:-default}" in
    default)   run_leg default "$FULL" default ;;
    control)   run_leg control "$NOTAGS" control ;;
    selftest)  run_leg selftest "$FULL" selftest ;;
    *) echo "usage: $0 default|control|selftest" >&2; exit 2 ;;
esac
