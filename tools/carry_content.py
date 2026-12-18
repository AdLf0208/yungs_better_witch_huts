#!/usr/bin/env python3
"""Carry YUNG's Better Witch Huts' data into this port's content root.

The jar is the artefact: every file under `data/` and `assets/` is copied from
it, byte for byte, except the two files whose 1.21.1 shape 26.3 does not read
(recorded in `notes.md` and `FINDINGS.md`):

  * `data/betterwitchhuts/worldgen/processor_list/main.json` — the mod's five
    processors are Java classes with no JSON fields. Two are YUNG's pillar
    processors (the game runs them as `horizon:yung_pillar`), one is three
    randomizers plus a pillar, one is a randomizer, and the brewing stand one
    has no data equivalent (a gap).
  * `data/betterwitchhuts/loot_table/chests/hut_0.json` — 1.21.1 writes
    `functions`/`function`, 26.3 reads `modifier`/`type`, and 26.3 component
    ids are fully qualified.

`data/morevillagers/tags/worldgen/structure/on_swamp_hut_explorer_maps.json`
names a namespace this mod does not own; it only lets More Villagers' explorer
maps find the hut, so it is left out (recorded as a gap).

    python3 tools/carry_content.py            # write content/
    python3 tools/carry_content.py --check    # fail if content/ drifted
    python3 tools/carry_content.py --report   # print the inventory as JSON
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import zipfile
from pathlib import Path

PORT = Path(__file__).resolve().parents[1]
CONTENT = PORT / "content"
DEFAULT_JAR = (
    PORT.parent
    / "_shared/licence-cache/YungsBetterWitchHuts-1.21.1-NeoForge-4.1.1.jar"
)

# Copied as they ship: the worldgen registries, the templates, the tags, the
# lang. `icon.png` is the mod's own 16x16 icon (the jar's `logo.png` and
# `catalogue_*.png` are CurseForge page art, not mod content).
PREFIXES = (
    "data/betterwitchhuts/worldgen/",
    "data/betterwitchhuts/structure/",
    "data/betterwitchhuts/loot_table/",
    "data/betterwitchhuts/tags/",
    "data/minecraft/tags/worldgen/structure/",
    "assets/betterwitchhuts/lang/",
)
EXTRA = {"icon.png": "icon.png", "LICENSE_YungsBetterWitchHuts": "LICENSE"}
# The jar's licence file is named after the mod; the package's copy is LICENSE.
RENAME = {"LICENSE_YungsBetterWitchHuts": "LICENSE"}

SKIPPED = {
    "data/morevillagers/tags/worldgen/structure/on_swamp_hut_explorer_maps.json":
        "More Villagers' namespace, which this mod does not own; the tag only "
        "lets that mod's explorer maps point at the hut",
}

STATE = lambda name, props=None: (  # noqa: E731 - a terse literal helper
    {"id": name, "properties": props} if props else {"id": name}
)


def randomizer(
    default: str, entries: list[tuple[str, float]], props: dict[str, str] | None = None
) -> dict:
    """YUNG's `BlockStateRandomizer`: `defaultBlockState` plus weighted entries.

    YUNGsAPI's `get` walks the entries as cumulative probability and falls back
    to the default for the leftover range, which is what `horizon:pick`'s
    `below` thresholds and `horizon:yung_pillar`'s entries do.
    """
    return {
        "defaultBlockState": STATE(default, props),
        "entries": [
            {"blockState": STATE(block), "probability": p} for block, p in entries
        ],
    }


def pick(
    block: str,
    picks: list[tuple[float, str]],
    keep_properties=False,
    default: str | None = None,
) -> dict:
    out = {
        "processor_type": "horizon:pick",
        "block": block,
        "picks": [{"below": below, "state": STATE(state)} for below, state in picks],
    }
    if default is not None:
        out["default"] = {"state": STATE(default)}
    if keep_properties:
        out["keep_properties"] = True
    return out


def processor_list() -> dict:
    """`main.json` as 26.3 runs it: the mod's five Java processors, carried.

    LegProcessor: a brown stained glass block becomes an oak log, and a column
    of oak logs runs down from it through air and fluids.
    FenceLegProcessor: the same with a crimson fence, the new fence keeping the
    placeholder's `withPropertiesOf` (north/south/east/west/waterlogged).
    WitchCircleProcessor: stone bricks, mossy cobblestone and stairs are
    randomized, and a gray stained glass block becomes a brick draw with a
    brick column under it.
    PottedMushroomProcessor: a potted red mushroom becomes one of seven plants.
    BrewingStandProcessor has no data equivalent (it writes item stacks into
    the block entity): dropped, recorded as a gap.
    """
    bricks = randomizer(
        "minecraft:stone_bricks",
        [("minecraft:mossy_stone_bricks", 0.6), ("minecraft:cracked_stone_bricks", 0.1)],
    )
    cobble = randomizer(
        "minecraft:mossy_cobblestone",
        [("minecraft:mossy_cobblestone", 0.6), ("minecraft:coarse_dirt", 0.1)],
    )
    return {
        "processors": [
            {
                "processor_type": "horizon:yung_pillar",
                "target_block": STATE("minecraft:brown_stained_glass"),
                "target_block_output": randomizer(
                    "minecraft:oak_log", [], {"axis": "y"}
                ),
                "pillar_states": randomizer("minecraft:oak_log", [], {"axis": "y"}),
            },
            {
                "processor_type": "horizon:yung_pillar",
                "target_block": STATE("minecraft:crimson_fence"),
                "target_block_output": randomizer("minecraft:oak_fence", []),
                "pillar_states": randomizer("minecraft:oak_fence", []),
                "keep_properties": True,
            },
            # WitchCircleProcessor's three randomizers (each block is disjoint,
            # so their order among these entries does not matter).
            pick(
                "minecraft:stone_bricks",
                [(0.6, "minecraft:mossy_stone_bricks"), (0.7, "minecraft:cracked_stone_bricks")],
            ),
            pick(
                "minecraft:mossy_cobblestone",
                [(0.6, "minecraft:mossy_cobblestone"), (0.7, "minecraft:coarse_dirt")],
                default="minecraft:cobblestone",
            ),
            pick(
                "minecraft:stone_brick_stairs",
                [(0.6, "minecraft:mossy_stone_brick_stairs")],
                keep_properties=True,
            ),
            {
                "processor_type": "horizon:yung_pillar",
                "target_block": STATE("minecraft:gray_stained_glass"),
                "target_block_output": bricks,
                "pillar_states": bricks,
            },
            pick(
                "minecraft:potted_red_mushroom",
                [
                    (0.2, "minecraft:potted_brown_mushroom"),
                    (0.3, "minecraft:potted_cornflower"),
                    (0.4, "minecraft:potted_cactus"),
                    (0.5, "minecraft:potted_dead_bush"),
                    (0.6, "minecraft:potted_fern"),
                    # 1.21.1's `Blocks.POTTED_AZALEA` is 26.3's
                    # `minecraft:potted_azalea_bush`; 26.3 has no
                    # `potted_azalea` block at all.
                    (0.7, "minecraft:potted_azalea_bush"),
                ],
            ),
        ],
    }


def loot_table(doc: dict) -> dict:
    """The chest table in 26.3's shape (functions are `modifier`, `type`).

    `set_components` values keep 26.3's component shape: the id fully
    qualified and `potion_contents` a `{ "potion": ... }` record.
    """
    out = json.loads(json.dumps(doc))
    for pool in out.get("pools", []):
        for entry in pool.get("entries", []):
            functions = entry.pop("functions", None)
            if functions is None:
                continue
            for function in functions:
                function["type"] = function.pop("function")
                components = function.get("components")
                if not components:
                    continue
                renamed = {}
                for key, value in components.items():
                    key = key if ":" in key else f"minecraft:{key}"
                    if key == "minecraft:potion_contents" and isinstance(value, str):
                        value = {"potion": value}
                    renamed[key] = value
                function["components"] = renamed
            entry["modifier"] = functions
    return out


# The package holds `assets/` and `data/` only (docs/mods.md), so the licence
# travels inside it under the mod's own namespace, as MineColonies' does; the
# port keeps a copy at `content/` too, where a reader of the repository finds it.
# (`check_path` allows lower-case characters only inside a package.)
LICENCE = "assets/betterwitchhuts/license.txt"
NOTICE = "assets/betterwitchhuts/license-notice.md"
NOTICE_SOURCE = PORT / "content/LICENSE-NOTICE.md"


def build(jar: Path) -> dict[str, bytes]:
    """Every file the package holds, by its path inside `content/`."""
    out: dict[str, bytes] = {}
    out[LICENCE] = (zipfile.ZipFile(jar).read("LICENSE_YungsBetterWitchHuts"))
    out[NOTICE] = NOTICE_SOURCE.read_bytes()
    with zipfile.ZipFile(jar) as z:
        names = z.namelist()
        for name in names:
            if name in SKIPPED or name.endswith("/"):
                continue
            if not name.startswith(PREFIXES) and name not in EXTRA:
                continue
            data = z.read(name)
            target = RENAME.get(name, EXTRA.get(name, name))
            if name.endswith("worldgen/processor_list/main.json"):
                data = to_json(processor_list())
            elif name.endswith("loot_table/chests/hut_0.json"):
                data = to_json(loot_table(json.loads(data)))
            out[target] = data
    return out


# The target's block registry, when the prepared resources are at hand: every
# block id this tool writes must be one 26.3 has. `potted_azalea` (1.21.1's
# Java field name) was caught this way.
RES = Path(os.environ.get("HORIZON_RES", "/home/adlf/Desktop/horizon/.local/horizon-client/26.3"))


def known_blocks() -> set[str] | None:
    facts = RES / "facts.json"
    if not facts.is_file():
        return None
    return set(json.loads(facts.read_text())["defaults"])


def check_blocks(files: dict[str, bytes]) -> list[str]:
    known = known_blocks()
    if known is None:
        return []
    unknown = []
    for path, data in files.items():
        if not path.endswith(".json"):
            continue
        doc = json.loads(data)
        for value in walk_states(doc):
            if value["id"] not in known:
                unknown.append(f"{path}: {value['id']}")
    return unknown


def walk_states(value):
    """Every `{"id": block}` object in a document (a 26.3 block state)."""
    if isinstance(value, dict):
        if isinstance(value.get("id"), str) and set(value) <= {"id", "properties"}:
            yield value
        for child in value.values():
            yield from walk_states(child)
    elif isinstance(value, list):
        for child in value:
            yield from walk_states(child)


def to_json(doc) -> bytes:
    return (json.dumps(doc, indent=2) + "\n").encode()


def extras(files: dict[str, bytes]) -> list[str]:
    """Files under `content/assets` or `content/data` the carry does not produce."""
    out = []
    for top in ("assets", "data"):
        root = CONTENT / top
        if not root.is_dir():
            continue
        for path in sorted(root.rglob("*")):
            if path.is_file():
                name = path.relative_to(CONTENT).as_posix()
                if name not in files:
                    out.append(name)
    return out


def write(jar: Path, check: bool, blocks: bool) -> int:
    files = build(jar)
    if blocks:
        unknown = check_blocks(files)
        if unknown:
            print("block ids 26.3 does not have:", *unknown, sep="\n  ")
            return 1
    stale = []
    for path, data in sorted(files.items()):
        target = CONTENT / path
        if check:
            if not target.exists() or target.read_bytes() != data:
                stale.append(path)
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    if check:
        stale += extras(files)
        if stale:
            print("content differs from the jar:", *stale, sep="\n  ")
            return 1
        print(f"content matches the jar: {len(files)} files")
        return 0
    removed = 0
    for name in extras(files):
        (CONTENT / name).unlink()
        removed += 1
    for top in ("assets", "data"):
        for path in sorted((CONTENT / top).rglob("*"), reverse=True):
            if path.is_dir() and not any(path.iterdir()):
                path.rmdir()
    print(f"carried {len(files)} files into {CONTENT}"
          + (f", removed {removed} stale" if removed else ""))
    return 0


def report(jar: Path) -> int:
    files = build(jar)
    rows = []
    for path, data in sorted(files.items()):
        rows.append(
            {
                "path": path,
                "bytes": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
            }
        )
    print(
        json.dumps(
            {
                "jar": jar.name,
                "jar_sha256": hashlib.sha256(jar.read_bytes()).hexdigest(),
                "files": rows,
                "skipped": SKIPPED,
            },
            indent=2,
        )
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jar", type=Path, default=DEFAULT_JAR)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--report", action="store_true")
    parser.add_argument(
        "--no-block-check",
        action="store_true",
        help="skip the 26.3 registry check (it needs the prepared resources)",
    )
    args = parser.parse_args()
    if not args.jar.is_file():
        print(f"missing jar: {args.jar}", file=sys.stderr)
        return 1
    if args.report:
        return report(args.jar)
    return write(args.jar, args.check, not args.no_block_check)


if __name__ == "__main__":
    raise SystemExit(main())
