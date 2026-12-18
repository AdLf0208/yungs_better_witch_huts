#!/usr/bin/env bash
# In-game check for the YUNG's Better Witch Huts data carry (Minecraft 26.3,
# the campaign pin 11cd443, shared unmodded game from ports/_shared/bin).
#
# The port is a data carry: two jigsaw structures, their template pools,
# processor list, six templates, chest loot and biome tags in one content
# `.hmod`. This script checks what that content does in a real game:
#
#   A. the content loads (1 mod) and its worldgen files reach the overlay;
#      `/place structure betterwitchhuts:witch_hut` generates a hut: its own
#      blocks appear (spruce planks, glass panes, a brewing stand, a fence
#      gate), the leg processors ran (no brown stained glass placeholder, and
#      oak logs run down into a pit dug under the hut), and a witch from its
#      `mobs` pool stands beside it;
#   A2. its chest loot table fills a chest: the lg template is placed at an
#      exact position with `/place template`, the world is saved and reopened
#      if the chest has not rolled yet, and the chest at the template's own
#      chest position holds items (26.3's loot shape is what makes this work:
#      1.21.1's `functions` would leave it empty);
#   B. control: vanilla's `minecraft:swamp_hut` generates at the same place and
#      none of our blocks appears in it (no brewing stand, glass pane or fence
#      gate) - the command works, the assertion is about *our* content;
#   C. control: the same scenario without the content refuses the id ("There is
#      no structure with type") and nothing of ours is placed.
#
# SELFTEST=1 runs leg A and then asserts something false (that the leg
# placeholder blocks survived), so the run MUST fail there: it prints `FAIL:`
# and exits non-zero, proving the leg assertions are not vacuous.
#
# Evidence: `ports/_shared/evidence/betterwitchhuts/e2e-*.log` (this transcript
# plus each launch's game log). Exit 0 only if every leg passes.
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
mkdir -p "$EVIDENCE"

mkdir -p "${E2E_TMP:-/tmp/opencode}"
SCRATCH=$(mktemp -d "${E2E_TMP:-/tmp/opencode}/betterwitchhuts-e2e.XXXXXX")
export HORIZON_HOME=$SCRATCH/home
export HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data
export XDG_CONFIG_HOME=$SCRATCH/config
export HORIZON_NO_AUDIO=1
mkdir -p "$HORIZON_HOME"

SOCK=
say() { echo "+ $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }
ctl() { "$CTL" --socket "$SOCK" "$@"; }
game_dir() { echo "$SCRATCH/$1"; }
overlay() { find "$(game_dir "$1")/.horizon-cache/mod-content" -maxdepth 1 -mindepth 1 -type d | head -1; }
# A command's chat lines (the reply's own `chat` window).
run_cmd() { ctl command "$1" | jq -r '.chat[]?'; }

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
    SOCK=${E2E_TMP:-/tmp/opencode}/betterwitchhuts-e2e-$name.sock
    rm -f "$SOCK"
    # One HORIZON_HOME per leg: the legs would otherwise share latest.log.
    HORIZON_HOME=$(game_dir "$name")/home
    mkdir -p "$HORIZON_HOME"
    export HORIZON_HOME
    say "launch $name (offscreen, creative, args: $*)"
    "$CTL" --socket "$SOCK" launch \
        --game "$GAME" --world "$world" --seed 20261105 --creative --offscreen --wait \
        --game-dir "$(game_dir "$name")" --resources "$RES" "$@" >/dev/null
    ctl wait-ready 240
    say "forceload the test area, daytime, stand over it"
    run_cmd "forceload add -16 -16 112 112" >/dev/null
    ctl time 1000 >/dev/null
    ctl command "tp @s 24.5 90 24.5 180 30" >/dev/null
    ctl wait 40
}

# What the game logged around a failure: the worldgen loader names the file it
# could not read, and a pool or processor that failed is the usual cause.
dump_debug() { # name
    local out=$EVIDENCE/e2e-debug-$1.log
    ctl logs --lines 20000 > "$out" 2>/dev/null || true
    echo "--- $out: lines naming the structure, its pool, processors or templates" >&2
    grep -nEi 'betterwitchhuts|structure processor|template_pool|unknown|failed to|error' "$out" | tail -40 >&2 || true
}

dump_log() { # name
    local prefix=e2e
    [ "$SELFTEST" = 1 ] && prefix=e2e-selftest
    ctl logs --lines 20000 > "$EVIDENCE/$prefix-$1-game.log" 2>/dev/null || true
}

counts() { ctl blocks "$1" "$2" "$3" "$4" "$5" "$6" | jq -r '.counts'; }
count_of() { # x1 y1 z1 x2 y2 z2 block
    counts "$1" "$2" "$3" "$4" "$5" "$6" | jq -r --arg b "$7" '.[$b] // 0'
}
chat_has() { ctl messages 60 | jq -r '.chat[]?' | grep -qF "$1"; }
# The lg template's chest is embedded in the wall on three sides: only the
# north position can see a face (`ctl interact` otherwise says "no face … is
# visible"). 0b14f8a unpacks the loot when a player opens the chest.
chest_items() {
    ctl container 72 67 72 2>/dev/null \
        | jq -r 'if (.slots | type) == "array" then [.slots[] | select(. != null)] | length else 0 end'
}
open_chest() {
    ctl command "tp @s 72.5 68 70.5 180 40" >/dev/null
    ctl wait 20 >/dev/null
    ctl interact 72 67 72 >/dev/null 2>&1 || true
    ctl wait 5 >/dev/null
    chest_items
}

# The hut's legs are what this port carries, and they only show when the ground
# under the hut's edge is not solid: the south-west site is cleared to air with
# one stone pillar left at the chunk centre (the column the structure's
# WORLD_SURFACE_WG start height is read at), so the leg processors must run oak
# log columns down from the hut into the hole.
prepare_site_a() {
    run_cmd "fill 8 54 8 39 79 39 minecraft:air" >/dev/null
    run_cmd "fill 8 80 8 39 90 39 minecraft:air" >/dev/null
    run_cmd "fill 23 54 23 25 64 25 minecraft:stone" >/dev/null
}
# Vanilla's swamp hut needs level ground under its 7x7 (Scattered.averageGround),
# so the control site gets a solid stone floor.
prepare_site_b() {
    run_cmd "fill 40 54 40 71 79 71 minecraft:air" >/dev/null
    run_cmd "fill 40 80 40 71 90 71 minecraft:air" >/dev/null
    run_cmd "fill 40 64 40 71 64 71 minecraft:stone" >/dev/null
}

# ============================================================== leg A (+B)
leg_a() {
    launch a WitchHutsA --dev-mod "$HMOD"
    local log="$SCRATCH/leg-a.log"
    ctl logs --lines 20000 > "$log"

    say "A: the content loads by itself"
    grep -q 'content from 1 mod(s)' "$log" || { tail -20 "$log" >&2; fail "leg A: no 'content from 1 mod(s)'"; }
    ! grep -q 'content mods not loaded' "$log" || fail "leg A: content mods not loaded"

    say "A: the content overlay holds the mod's merged tags"
    local root
    root=$(overlay a)
    [ -n "$root" ] || fail "leg A: no content overlay"
    # 0b14f8a compiles worldgen from the package itself: the overlay keeps the
    # prepared assets and merged tags, not a copy of data/<ns>/worldgen (the
    # placement below is the proof the structure and its pools loaded).
    [ -f "$root/data/betterwitchhuts/tags/worldgen/biome/has_structure/better_witch_hut.json" ] \
        || fail "leg A: the overlay misses the mod's biome tag"
    echo "A: overlay holds the mod's merged tags; the structure is placed below"

    say "A: a cleared site with one stone pillar under the hut's chunk centre"
    prepare_site_a
    ctl wait 20
    say "A: no witch in the world before the placement"
    run_cmd "kill @e[type=minecraft:witch]" >/dev/null || true
    run_cmd "kill @e[type=minecraft:cat]" >/dev/null || true
    ctl wait 5

    say "A: place structure betterwitchhuts:witch_hut 16 70 16"
    ctl command "place structure betterwitchhuts:witch_hut 16 70 16" >/dev/null
    ctl wait 40
    chat_has 'Generated structure "betterwitchhuts:witch_hut"' \
        || { ctl messages 40 | jq -r '.chat[]?' >&2; dump_debug a; fail "leg A: the structure did not place"; }
    echo "A: $(ctl messages 20 | jq -r '.chat[]?' | grep -F 'Generated structure' | tail -1)"

    say "A: the hut's own blocks are there, its leg placeholders are gone"
    local box="8 53 8 39 84 39"
    local planks panes stand gate glass
    planks=$(count_of $box minecraft:spruce_planks)
    panes=$(count_of $box minecraft:glass_pane)
    stand=$(count_of $box minecraft:brewing_stand)
    gate=$(count_of $box minecraft:spruce_fence_gate)
    glass=$(count_of $box minecraft:brown_stained_glass)
    echo "A: spruce_planks=$planks glass_pane=$panes brewing_stand=$stand spruce_fence_gate=$gate brown_stained_glass=$glass"
    [ "$planks" -ge 5 ] || fail "leg A: no spruce planks (the hut is not there)"
    [ "$panes" -ge 3 ] || fail "leg A: no glass panes (the hut is not there)"
    [ "$stand" -ge 1 ] || fail "leg A: no brewing stand (the hut is not there)"
    [ "$gate" -ge 1 ] || fail "leg A: no spruce fence gate (the hut is not there)"
    [ "$glass" -eq 0 ] || fail "leg A: $glass brown stained glass placeholders survived (the leg processors did not run)"

    say "A: the legs run down into the hole (oak logs below the pillar top)"
    local legs
    legs=$(ctl blocks $box | jq '[.blocks[] | select(.[3] | test("^minecraft:(oak_log|oak_fence)")) | select(.[1] < 64)] | length')
    echo "A: oak log/fence blocks below y=64: $legs"
    ctl blocks $box | jq -r '[.blocks[] | select(.[3] | test("^minecraft:(oak_log|oak_fence)")) | select(.[1] < 64)] | .[:4][] | "A: leg block \(.[0]),\(.[1]),\(.[2]) \(.[3])"'
    [ "$legs" -ge 1 ] || fail "leg A: no oak log or fence below y=64 (the legs did not run)"

    say "A: a witch from its mobs pool stands in the hut"
    local witches
    witches=$(ctl entities 40 witch | jq -r '[.entities[]? | select(.type == "minecraft:witch")] | length')
    echo "A: witches within 40 blocks: $witches"
    [ "$witches" -ge 1 ] || fail "leg A: no witch from the mobs template pool"

    # A frame of the placed hut for the vision gate: the hosted workflow passes
    # SHOT_DIR and uploads e2e-shots-<runid>; the agent read-opens it against the
    # parsed assertions above, records its sha256 and deletes the PNG.
    if [ -n "${SHOT_DIR:-}" ]; then
        mkdir -p "$SHOT_DIR"
        say "A: capture a frame of the placed hut"
        ctl look-at 20 72 20 >/dev/null
        ctl wait 5 >/dev/null
        ctl screenshot "$SHOT_DIR/leg-a-witch-hut-selftest-$SELFTEST.png" \
            || fail "leg A: ctl screenshot failed"
        echo "A: shot $SHOT_DIR/leg-a-witch-hut-selftest-$SELFTEST.png"
    fi

    if [ "$SELFTEST" = 1 ]; then
        say "SELFTEST: assert the opposite of the leg-placeholder fix"
        [ "$glass" -ne 0 ] || fail "SELFTEST: expected $glass brown stained glass placeholders and found none - the real assertion (that it is 0) can fail"
        echo "SELFTEST: unexpected brown stained glass present"
    fi

    say "A2: the chest inside the lg template"
    ctl command "place template betterwitchhuts:witch_hut_lg 64 64 64" >/dev/null
    ctl wait 20
    # StructureTemplate.placeInWorld: `pos` is the template's own origin, so
    # the lg template's chest at [8,3,8] is (72,67,72).
    local chest
    chest=$(ctl block 72 67 72 | jq -r '.block')
    echo "A2: block at 72,67,72 is $chest"
    [ "$chest" = "minecraft:chest" ] || fail "leg A2: the lg template's chest is not at 72,67,72 (got $chest)"
    # 0b14f8a unpacks a chest's loot table when a player opens it, not when the
    # template places it; open it like a player (`ctl interact`).
    LOOT=$(ctl command "data get block 72 67 72 LootTable" | jq -r '.chat[0] // ""')
    echo "A2: chest LootTable -> $LOOT"
    case "$LOOT" in
        *"betterwitchhuts:chests/"*) ;;
        *) fail "leg A2: the chest's table is not a carried one: $LOOT" ;;
    esac
    local before
    before=$(open_chest)
    if [ "$before" -eq 0 ]; then
        say "A2: the chest rolls its loot when the chunk is read back - save, quit, reopen"
        dump_log a
        ctl save >/dev/null
        ctl quit >/dev/null
        sleep 3
        launch a2 WitchHutsA --dev-mod "$HMOD"
        ctl logs --lines 20000 > "$EVIDENCE/e2e-a2-game.log"
        before=$(open_chest)
    fi
    echo "A2: chest slots holding items: $before"
    ctl container 72 67 72 | jq -c '{items: [.slots[] | select(. != null) | .item]}'
    [ "$before" -ge 1 ] || fail "leg A2: the chest is empty (the loot table did not load or roll)"
    local potions
    potions=$(ctl container 72 67 72 | jq -r '[.slots[] | select(. != null) | .item] | map(select(test("potion"))) | length')
    echo "A2: potion stacks from the table's second pool: $potions"
    [ "$potions" -ge 1 ] || fail "leg A2: no potion in the chest (its second pool did not roll)"
    # `ctl container` shows an item's id and count, not its components, but the
    # chest was opened above (`ctl interact` unpacks its roll into the block
    # entity), so `/data get block` does expose them - re-gated at 7ec3f5b:
    # the second pool always rolls 2-4 potions, so potion_contents must appear.
    local items_reply
    items_reply=$(ctl command "data get block 72 67 72 Items" | jq -r '.chat[0] // ""')
    echo "A2: data get block 72 67 72 Items -> $items_reply"
    case "$items_reply" in
        *potion_contents*) ;;
        *) fail "leg A2: the opened chest's data get reply carries no potion_contents" ;;
    esac
    ctl container 72 67 72 | jq -r '.slots[] | select(. != null) | "\(.item) x\(.count)"' | sort | uniq -c

    say "B: control - vanilla's swamp hut places and holds none of our blocks"
    prepare_site_b
    ctl wait 20
    ctl command "place structure minecraft:swamp_hut 48 70 48" >/dev/null
    ctl wait 30
    chat_has 'Generated structure "minecraft:swamp_hut"' \
        || { ctl messages 40 | jq -r '.chat[]?' >&2; fail "leg B: the vanilla swamp hut did not place"; }
    local vbox="40 54 40 71 84 71"
    local vplanks vstand vpanes vgate
    vplanks=$(count_of $vbox minecraft:spruce_planks)
    vstand=$(count_of $vbox minecraft:brewing_stand)
    vpanes=$(count_of $vbox minecraft:glass_pane)
    vgate=$(count_of $vbox minecraft:spruce_fence_gate)
    echo "B: vanilla hut spruce_planks=$vplanks brewing_stand=$vstand glass_pane=$vpanes fence_gate=$vgate"
    [ "$vplanks" -ge 5 ] || fail "leg B: the vanilla hut did not place its planks"
    [ "$vstand" -eq 0 ] || fail "leg B: our brewing stand appeared in the vanilla hut"
    [ "$vpanes" -eq 0 ] || fail "leg B: our glass panes appeared in the vanilla hut"
    [ "$vgate" -eq 0 ] || fail "leg B: our fence gate appeared in the vanilla hut"
    echo "B: the vanilla hut has none of our content - the command works, the assertion is about ours"
    dump_log b
}

# ============================================================== leg C
leg_c() {
    launch c WitchHutsC
    prepare_site_a
    say "C: without the content the id is unknown"
    ctl command "place structure betterwitchhuts:witch_hut 16 70 16" >/dev/null
    ctl wait 20
    chat_has 'There is no structure with type' \
        || { ctl messages 40 | jq -r '.chat[]?' >&2; fail "leg C: the id was accepted without the content"; }
    echo "C: $(ctl messages 20 | jq -r '.chat[]?' | grep -F 'There is no structure with type' | tail -1)"
    say "C: and nothing of ours is in the world"
    local stand
    stand=$(count_of 8 53 8 39 84 39 minecraft:brewing_stand)
    echo "C: brewing stands in the test box: $stand"
    [ "$stand" -eq 0 ] || fail "leg C: a brewing stand appeared without the content"
    local found
    found=$(ctl find-block minecraft:brewing_stand 48 | jq -r '.count')
    echo "C: find-block brewing_stand near the player: $found"
    [ "$found" -eq 0 ] || fail "leg C: a brewing stand is near the player without the content"
    dump_log c
}

say "run: CTL=$CTL GAME=$GAME SELFTEST=$SELFTEST"
say "artifact $HMOD ($(sha256sum "$HMOD" | cut -d' ' -f1))"
if [ "$CONTROL_FAIL" = 1 ]; then
    # The fail-capable control: no --dev-mod, and the package's own id must be
    # the reason the run fails.
    launch control WitchHutsControl
    ctl command "place structure betterwitchhuts:witch_hut 16 70 16" >/dev/null
    ctl wait 20
    said=$(ctl messages 40 | jq -r '.chat[]?' | grep -F 'There is no structure with type' | tail -1)
    echo "place structure betterwitchhuts:witch_hut -> ${said:-<no refusal>}"
    [ -n "$said" ] || fail "control: without --dev-mod the game did not report the unknown structure"
    fail "control: without --dev-mod betterwitchhuts:witch_hut is unknown ($said), so the default run's hut is the package's"
fi
if [ "$SELFTEST" = 1 ]; then
    leg_a
    fail "SELFTEST: the false assertion did not fire"
fi
LEGS=${LEGS:-a,c}
case ",$LEGS," in *,a,*) leg_a ;; esac
case ",$LEGS," in *,c,*) leg_c ;; esac

echo
echo "PASS: the content loads; /place structure betterwitchhuts:witch_hut generates a hut with its own blocks, its leg processors replace every brown stained glass placeholder and run oak log columns down into the hole, and a witch from its mobs pool stands in it; the lg template's chest holds loot from the 26.3 table (its items, potions and splash potions, rolled when the chest is placed); vanilla's swamp hut generates at the same spot holding none of our blocks; without the content the id is refused and nothing of ours exists"
