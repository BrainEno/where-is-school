#!/usr/bin/env python3
"""Scene-connection contract: every door and its prompt agree with the room it leads to.

Issue set "Where Is School scene-connection continuity" (TRANS-001, NAMING-001,
NAMING-002). A location transition has four parts that must agree, and each one used to
be checked on its own, so a mismatch between them could ship unnoticed:

1. **ENTRY-FACING** - every valid exit's destination spawn sets an explicit heading. An
   identity-rotation marker with no ``metadata/entry_facing`` means "keep the previous
   scene's heading" (``PlayerController.teleport``), so the player arrives looking wherever
   they were last looking. Where a heading is authored, the player must face *away* from
   the exit they came through, not back into it.
2. **CONNECTION-SYMMETRY** - a door into another room has a door back, and the two spawns
   are each other's. One-way exits (a fall, a fence gap, the milestone end) are listed
   explicitly in ``ONE_WAY_EXITS`` and ``STORY_LINKS`` below, so an omission is a decision,
   not a silent gap.
3. **PLACE-LOCALE** - every registered location has a ``place.<id>`` name in each shipped
   language, with no duplicate keys, and every ``place.*`` key names a registered location.
   The journal and save captions look the name up by id; a missing key silently drops the
   room from the journal or shows a raw id in the save list.
4. **PROMPT-TARGET** - the prompt on a door names the room it actually leads to, checked
   against ``PROMPT_TARGETS``: each prompt key lists the destinations it may lead to, and
   every shipped language must have non-empty text for it.

Failures print where the problem is, so it can be fixed without a search: the source
scene and node, the exit, the destination (scene, spawn, id), what the destination spawn
currently declares, and which file to edit.

Scenes are read as text (the same way ``tools/check_*`` read them); the Godot run in
``tests/location_transition_test.gd`` checks the same connections against the live engine.
Run it with ``python3 tests/connection_contract_test.py`` (CI does). No network needed.
"""

from __future__ import annotations

import json
import math
import re
import sys
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCATIONS_DIR = ROOT / "scenes" / "locations"
CATALOG = ROOT / "data" / "story" / "locations.json"
LOCALE_DIR = ROOT / "data" / "locale"
LOCALES = ("en", "zh-CN")
BUILDER = ROOT / "tools" / "build_outdoor_locations.py"

# --- Explicit allowances ------------------------------------------------------------
# A link that has no way back, by design. Keyed by the exit's destination_id, value is
# the reason. Anything not listed here must have a return door.
# Keyed by (source location id, destination location id); value is the reason. Empty on
# purpose: every shipped link has a door back today. Listing a link here is a decision
# that the player should not be able to walk back through it - an omission is an error.
ONE_WAY_EXITS: dict[tuple[str, str], str] = {}
# Story links that connect two rooms without a door pair the player walks back through (a
# staged moment that ends by leaving). Also empty: none ship today.
STORY_LINKS: dict[tuple[str, str], str] = {}

# A spawn's authored heading is checked against the return exit's position, not against
# an absolute yaw, because the layout decides which way the room faces.
FACING_TOLERANCE_DOT = -0.2  # forward must point at least this far away from the exit

# The prompt text each door may carry, by destination. A key whose doors lead to more
# than one room lists every room it is allowed to lead to.
PROMPT_TARGETS: dict[str, set[str]] = {
    "prompt.back_to_street": {"street"},
    "prompt.back_to_courtyard": {"residential"},
    "prompt.back_to_school": {"front_yard"},
    "prompt.back_inside": {"classroom", "corridor"},
    "prompt.milestone": {"alley"},
    "prompt.return_to_corridor": {"corridor"},
    "prompt.stairs_up": {"residential"},
}


@dataclass
class Exit:
    scene: str  # res-relative location id of the source, e.g. "alley"
    scene_path: str  # repo-relative path of the source .tscn
    node: str
    interact_id: str
    destination_id: str
    destination_scene: str  # res:// path
    destination_spawn: str
    prompt_key: str
    position: tuple[float, float, float] | None
    is_milestone: bool = False


@dataclass
class Spawn:
    scene_path: str
    name: str
    position: tuple[float, float, float] | None
    rotation: tuple[float, float, float] | None
    entry_facing: bool
    raw: str = ""


@dataclass
class World:
    exits: list[Exit] = field(default_factory=list)
    spawns: dict[tuple[str, str], Spawn] = field(default_factory=dict)  # (scene_path, name)
    problems: list[str] = field(default_factory=list)


NODE_HEADER = re.compile(r'^\[node name="([^"]+)"(.*)\]\s*$')
EXT_RESOURCE = re.compile(r'^\[ext_resource.*?path="([^"]+)".*?id="([^"]+)"')
VECTOR3 = re.compile(r"Vector3\(\s*([-\d.eE]+)\s*,\s*([-\d.eE]+)\s*,\s*([-\d.eE]+)\s*\)")


def _vec3(text: str | None) -> tuple[float, float, float] | None:
    if not text:
        return None
    match = VECTOR3.search(text)
    if not match:
        return None
    return tuple(float(match.group(i)) for i in (1, 2, 3))  # type: ignore[return-value]


def _string(text: str | None) -> str:
    if not text:
        return ""
    match = re.search(r'"([^"]*)"', text) or re.search(r"&\"([^\"]*)\"", text)
    return match.group(1) if match else text.strip()


def parse_scene(path: Path) -> tuple[list[dict], dict[str, str]]:
    """Nodes of one .tscn as {name, attrs, props}, plus the ext_resource ids to paths."""
    ext: dict[str, str] = {}
    nodes: list[dict] = []
    current: dict | None = None
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("["):
            if line.startswith("[ext_resource"):
                match = EXT_RESOURCE.match(line)
                if match:
                    ext[match.group(2)] = match.group(1)
            node = NODE_HEADER.match(line)
            if node:
                current = {"name": node.group(1), "attrs": node.group(2), "props": {}}
                nodes.append(current)
            else:
                current = None
            continue
        if current is not None and "=" in line and not line.startswith(" "):
            key, value = line.split("=", 1)
            current["props"][key.strip()] = value.strip()
    return nodes, ext


def _instance_path(attrs: str, ext: dict[str, str]) -> str:
    match = re.search(r'instance=ExtResource\("([^"]+)"\)', attrs)
    return ext.get(match.group(1), "") if match else ""


def load_world() -> World:
    world = World()
    for scene in sorted(LOCATIONS_DIR.glob("*/*.tscn")):
        rel = scene.relative_to(ROOT).as_posix()
        location_id = scene.parent.name
        nodes, ext = parse_scene(scene)
        for node in nodes:
            props = node["props"]
            if 'groups=["spawn_point"]' in node["attrs"]:
                rotation = _vec3(props.get("rotation_degrees"))
                world.spawns[(rel, node["name"])] = Spawn(
                    scene_path=rel,
                    name=node["name"],
                    position=_vec3(props.get("position")),
                    rotation=rotation,
                    entry_facing=props.get("metadata/entry_facing", "").lower() == "true",
                    raw=" ".join(
                        f"{k}={v}" for k, v in props.items()
                        if k.startswith(("position", "rotation", "transform", "metadata/"))
                    ),
                )
            if "destination_id" in props:
                world.exits.append(Exit(
                    scene=location_id,
                    scene_path=rel,
                    node=node["name"],
                    interact_id=_string(props.get("interact_id")),
                    destination_id=_string(props.get("destination_id")),
                    destination_scene=_string(props.get("destination_scene")),
                    destination_spawn=_string(props.get("destination_spawn")),
                    prompt_key=_string(props.get("prompt_key")),
                    position=_vec3(props.get("position")),
                ))
            elif "destination_scene" in props:
                world.problems.append(
                    f"{rel}:{node['name']} names a destination_scene but no destination_id."
                )
    return world


def _spawn_for(world: World, exit_: Exit) -> Spawn | None:
    scene_path = exit_.destination_scene.removeprefix("res://")
    wanted = exit_.destination_spawn
    if wanted:
        return world.spawns.get((scene_path, wanted))
    # The empty id means the first spawn marker in the scene; mirror that rule here.
    for (path, _name), spawn in world.spawns.items():
        if path == scene_path:
            return spawn
    return None


def _dot_away_from(spawn: Spawn, back_exit: Exit) -> float | None:
    """Dot product of the authored heading with the direction to the back door (negative
    means the heading points away from it). None when there is no usable geometry."""
    if spawn.position is None or back_exit.position is None or spawn.rotation is None:
        return None
    yaw = math.radians(spawn.rotation[1])
    forward = (-math.sin(yaw), -math.cos(yaw))  # the marker's -Z after Y rotation
    to_back = (back_exit.position[0] - spawn.position[0], back_exit.position[2] - spawn.position[2])
    length = math.hypot(*to_back)
    if length < 1e-6:
        return None
    return (forward[0] * to_back[0] + forward[1] * to_back[1]) / length


def _back_exit(world: World, exit_: Exit, spawn: Spawn) -> Exit | None:
    """The door in the destination that leads back to the source, nearest the spawn."""
    candidates = [
        other for other in world.exits
        if other.scene_path == exit_.destination_scene.removeprefix("res://")
        and other.destination_id == exit_.scene
        and other.position is not None
    ]
    if not candidates or spawn.position is None:
        return None
    return min(candidates, key=lambda other: math.dist(other.position, spawn.position))


def _where(exit_: Exit) -> str:
    return f"{exit_.scene_path}:{exit_.node} (exit '{exit_.interact_id}')"


def _explain(exit_: Exit, spawn: Spawn | None) -> str:
    if spawn is None:
        current = "no such spawn marker"
        spawn_name = exit_.destination_spawn or "<default>"
    else:
        current = spawn.raw or "identity rotation, no entry_facing"
        spawn_name = spawn.name
    return (
        f"  source:      {_where(exit_)}\n"
        f"  destination: {exit_.destination_scene} id={exit_.destination_id}\n"
        f"  spawn:       {spawn_name}\n"
        f"  current:     {current}\n"
        f"  fix in:      {spawn.scene_path if spawn else exit_.destination_scene.removeprefix('res://')} "
        f"(the spawn marker's rotation_degrees plus metadata/entry_facing = true); "
        f"for a generated room also {BUILDER.relative_to(ROOT).as_posix()}"
    )


# --- 1. ENTRY-FACING ----------------------------------------------------------------


def check_entry_facing(world: World, errors: list[str]) -> None:
    for exit_ in world.exits:
        if exit_.is_milestone or not exit_.destination_scene:
            continue
        spawn = _spawn_for(world, exit_)
        if spawn is None:
            errors.append(
                f"ENTRY-FACING: a door's destination spawn does not exist.\n"
                + _explain(exit_, None)
            )
            continue
        if spawn.rotation is None and not spawn.entry_facing:
            errors.append(
                "ENTRY-FACING: the player would arrive facing whatever direction the previous "
                "scene left them in; the spawn sets no explicit heading.\n" + _explain(exit_, spawn)
            )
            continue
        back = _back_exit(world, exit_, spawn)
        if back is None:
            # One-way links have no return door, so there is nothing to face away from.
            continue
        if spawn.rotation is None:
            # entry_facing with an identity rotation means "face the marker's -Z", which is
            # the default; that is an explicit heading, but it cannot be checked for facing.
            continue
        dot = _dot_away_from(spawn, back)
        if dot is not None and dot > FACING_TOLERANCE_DOT:
            errors.append(
                "ENTRY-FACING: the spawn faces toward the door the player just came through, "
                f"so they arrive looking back at it (dot={dot:+.2f}, want < "
                f"{FACING_TOLERANCE_DOT}; back door '{back.interact_id}' at {back.scene_path}).\n"
                + _explain(exit_, spawn)
            )


# --- 2. CONNECTION-SYMMETRY ---------------------------------------------------------


def check_symmetry(world: World, errors: list[str]) -> None:
    by_destination: dict[tuple[str, str], list[Exit]] = defaultdict(list)
    for exit_ in world.exits:
        if exit_.is_milestone or not exit_.destination_id:
            continue
        by_destination[(exit_.scene, exit_.destination_id)].append(exit_)
    for (source, destination), exits in sorted(by_destination.items()):
        if (source, destination) in STORY_LINKS:
            continue
        has_return = any(
            other.destination_id == source
            for other in world.exits
            if other.scene == destination
        )
        if not has_return and (source, destination) not in ONE_WAY_EXITS:
            first = exits[0]
            errors.append(
                f"CONNECTION-SYMMETRY: {source} leads to {destination}, but {destination} has no "
                f"door back to {source}.\n"
                f"  source:      {_where(first)}\n"
                f"  destination: {first.destination_scene} id={destination}\n"
                f"  fix in:      add a return exit in {destination}, or list the link in "
                f"ONE_WAY_EXITS in {Path(__file__).name} with the reason."
            )
    # A listed allowance must still be a real link; a stale entry hides nothing and rots.
    real = set(by_destination)
    for key in list(ONE_WAY_EXITS) + list(STORY_LINKS):
        if key not in real:
            errors.append(
                f"CONNECTION-SYMMETRY: the allowance for {key[0]} -> {key[1]} matches no exit; "
                f"remove it from the list in {Path(__file__).name}."
            )


# --- 3. PLACE-LOCALE ----------------------------------------------------------------


def _load_locale(locale: str) -> list[str]:
    """Every key of a locale table in file order (duplicates kept, so they can be seen)."""
    keys: list[str] = []

    def hook(pairs: list[tuple[str, object]]) -> dict:
        keys.extend(key for key, _ in pairs)
        return dict(pairs)

    json.loads((LOCALE_DIR / f"{locale}.json").read_text(encoding="utf-8"), object_pairs_hook=hook)
    return keys


def _locale_strings(locale: str) -> dict[str, str]:
    body = json.loads((LOCALE_DIR / f"{locale}.json").read_text(encoding="utf-8"))
    strings = body.get("strings", {})
    return {k: v for k, v in strings.items() if isinstance(v, str)}


JOURNAL_CATALOG = ROOT / "scripts" / "narrative" / "journal_catalog.gd"
ELSEWHERE_KEY = "journal.place.elsewhere"


def _chapter_places() -> dict[str, str]:
    """The journal's chapter -> place map, read from its source so the two cannot drift.

    A chapter that names a place routes its entries to ``place.<place>``; an empty place
    means "elsewhere". If the literal cannot be read, that is reported, not assumed.
    """
    text = JOURNAL_CATALOG.read_text(encoding="utf-8")
    match = re.search(r"const CHAPTER_PLACES: Dictionary = \{(.*?)\}", text, re.S)
    if not match:
        raise SystemExit(
            f"PLACE-LOCALE: could not read CHAPTER_PLACES from {JOURNAL_CATALOG.name}; "
            "the journal's place routing is not being checked."
        )
    return dict(re.findall(r'"([^"]+)"\s*:\s*"([^"]*)"', match.group(1)))


def check_place_locale(errors: list[str]) -> None:
    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))["locations"]
    registered = set(catalog)
    # The journal routes a chapter to `place.<name>`; each target must be a real location,
    # or the entries silently fall into "elsewhere".
    for chapter, place in sorted(_chapter_places().items()):
        if place and place not in registered:
            errors.append(
                f"PLACE-LOCALE: the journal files chapter '{chapter}' under place '{place}', "
                f"which is not a registered location.\n"
                f"  fix in: {JOURNAL_CATALOG.relative_to(ROOT).as_posix()} (CHAPTER_PLACES)"
            )
    for locale in LOCALES:
        if not _locale_strings(locale).get(ELSEWHERE_KEY, "").strip():
            errors.append(
                f"PLACE-LOCALE: {ELSEWHERE_KEY} has no text in {locale}; entries from no place "
                f"would show an empty section heading.\n  fix in: data/locale/{locale}.json"
            )
    for locale in LOCALES:
        keys = _load_locale(locale)
        seen: set[str] = set()
        duplicates = sorted({k for k in keys if k in seen or seen.add(k)})  # type: ignore[func-returns-value]
        if duplicates:
            errors.append(
                f"PLACE-LOCALE: {locale} repeats keys (the later value silently wins): "
                f"{', '.join(duplicates)}. Fix in data/locale/{locale}.json."
            )
        strings = _locale_strings(locale)
        place_keys = {k[len("place."):] for k in strings if k.startswith("place.")}
        for location in sorted(registered):
            value = strings.get(f"place.{location}", "")
            if not value.strip():
                errors.append(
                    f"PLACE-LOCALE: location '{location}' has no place.{location} name in {locale}.\n"
                    f"  registered in: data/story/locations.json\n"
                    f"  fix in:        data/locale/{locale}.json (add \"place.{location}\")"
                )
        for name in sorted(place_keys - registered):
            errors.append(
                f"PLACE-LOCALE: place.{name} in {locale} names no registered location "
                f"(a typo, or a room that was renamed).\n"
                f"  fix in: data/locale/{locale}.json, or register '{name}' in "
                f"data/story/locations.json."
            )


# --- 4. PROMPT-TARGET ---------------------------------------------------------------


def check_prompt_targets(world: World, errors: list[str]) -> None:
    tables = {locale: _locale_strings(locale) for locale in LOCALES}
    for exit_ in world.exits:
        if exit_.is_milestone or not exit_.prompt_key:
            continue
        for locale, strings in tables.items():
            if not strings.get(exit_.prompt_key, "").strip():
                errors.append(
                    f"PROMPT-TARGET: {_where(exit_)} uses prompt '{exit_.prompt_key}', which "
                    f"has no text in {locale}.\n  fix in: data/locale/{locale}.json"
                )
        allowed = PROMPT_TARGETS.get(exit_.prompt_key)
        if allowed is not None and exit_.destination_id not in allowed:
            en_text = tables["en"].get(exit_.prompt_key, "")
            zh_text = tables["zh-CN"].get(exit_.prompt_key, "")
            errors.append(
                f"PROMPT-TARGET: the prompt says '{en_text}' / '{zh_text}', but the door leads to "
                f"'{exit_.destination_id}', not to a room the prompt may name "
                f"({', '.join(sorted(allowed))}).\n"
                f"  source:      {_where(exit_)}\n"
                f"  destination: {exit_.destination_scene} id={exit_.destination_id}\n"
                f"  fix in:      the exit's prompt_key in {exit_.scene_path} (and the "
                f"generator, {BUILDER.relative_to(ROOT).as_posix()}), or the prompt text in "
                f"data/locale/*.json if it is the words that are wrong.\n"
                f"  the allowed prompt keys for '{exit_.destination_id}' are listed in "
                f"PROMPT_TARGETS in {Path(__file__).name}."
            )


def main() -> int:
    world = load_world()
    errors: list[str] = []
    errors.extend(world.problems)
    if len(world.exits) < 12:
        errors.append(
            f"Only {len(world.exits)} exit(s) found under scenes/locations; the game ships more."
        )
    check_entry_facing(world, errors)
    check_symmetry(world, errors)
    check_place_locale(errors)
    check_prompt_targets(world, errors)
    if errors:
        print(f"connection contract: {len(errors)} problem(s)\n")
        for error in errors:
            print(error + "\n")
        return 1
    print(
        f"connection contract: {len(world.exits)} exits, {len(world.spawns)} spawn markers, "
        f"{len(LOCALES)} locales - all pass."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
