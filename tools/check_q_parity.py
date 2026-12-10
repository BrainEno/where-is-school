#!/usr/bin/env python3
"""Check an upgraded candidate Q GLB against the production Q structural contract.

The production model (`assets/models/q/new-Q.glb`) is the reference: its skeleton
(60 joints, names, hierarchy, rest pose), its 9 meshes with 16 prim-material slots,
its 13 ordered shape keys on `Q_Head`, and its 6 authored clips are the contract
that `tests/q_model_test.gd` enforces in-engine. This tool verifies the same facts
at the glTF level so the Blender-side iteration loop does not need a Godot run.

Usage:
    python3 tools/check_q_parity.py candidate.glb \
        [--reference assets/models/q/new-Q.glb] [--skip-animations]

Exit codes: 0 = all checks pass, 1 = at least one FAIL.
"""
from __future__ import annotations

import argparse
import json
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from merge_q_clips import load_glb, morph_count  # noqa: E402

MAX_BYTES = 12 * 1024 * 1024
WARN_BYTES = 10 * 1024 * 1024
EXPECTED_CLIPS = {
    "Q_Casual_Hand_Gesture",
    "Q_Face_Test",
    "Q_Head_Movement",
    "Q_Idle_Breathing",
    "Q_Pose_Preview",
    "Q_Slight_Body_Lean",
}
TRS_KEYS = (("translation", (0.0, 0.0, 0.0)), ("rotation", (0.0, 0.0, 0.0, 1.0)),
            ("scale", (1.0, 1.0, 1.0)))


class Checker:
    def __init__(self) -> None:
        self.failures: list[str] = []
        self.passes: list[str] = []

    def check(self, ok: bool, label: str, detail: str = "") -> bool:
        if ok:
            self.passes.append(label)
            print(f"PASS {label}" + (f" ({detail})" if detail else ""))
        else:
            self.failures.append(f"{label}: {detail}")
            print(f"FAIL {label}: {detail}")
        return ok


def _parent_map(gltf: dict) -> dict[int, int]:
    parents: dict[int, int] = {}
    for index, node in enumerate(gltf.get("nodes", [])):
        for child in node.get("children", []):
            parents[child] = index
    return parents


def _joint_facts(gltf: dict) -> dict[str, tuple[str | None, tuple]]:
    """joint name -> (parent node name, rest TRS tuple)."""
    nodes = gltf.get("nodes", [])
    parents = _parent_map(gltf)
    skins = gltf.get("skins", [])
    if not skins:
        return {}
    joints = skins[0].get("joints", [])
    facts: dict[str, tuple[str | None, tuple]] = {}
    for joint in joints:
        node = nodes[joint]
        name = node.get("name", f"<{joint}>")
        parent = nodes[parents[joint]].get("name") if joint in parents else None
        rest = []
        for key, default in TRS_KEYS:
            rest.append(tuple(round(float(v), 4) for v in node.get(key, default)))
        facts[name] = (parent, tuple(rest))
    return facts


def _mesh_facts(gltf: dict) -> dict[str, list[str]]:
    """mesh name -> prim material names in order."""
    materials = [m.get("name", "") for m in gltf.get("materials", [])]
    facts: dict[str, list[str]] = {}
    for mesh in gltf.get("meshes", []):
        name = mesh.get("name", "")
        slots = []
        for prim in mesh.get("primitives", []):
            material = prim.get("material")
            slots.append(materials[material] if material is not None and material < len(materials)
                         else "<none>")
        facts[name] = slots
    return facts


def _morph_names(gltf: dict, mesh_name: str) -> list[str]:
    for mesh in gltf.get("meshes", []):
        if mesh.get("name") == mesh_name:
            names = mesh.get("extras", {}).get("targetNames")
            # Blender exports a flat list of strings in mesh.extras.targetNames.
            if isinstance(names, list) and names and all(isinstance(n, str) for n in names):
                return list(names)
            target_count = len(mesh.get("targets", [])) or (
                len(mesh["primitives"][0].get("targets", [])) if mesh.get("primitives") else 0)
            if target_count:
                return [f"<unnamed morph {i}>" for i in range(target_count)]
            return []
    return []


def _node_name_index(gltf: dict) -> dict[str, int]:
    names: dict[str, int] = {}
    for index, node in enumerate(gltf.get("nodes", [])):
        if node.get("name"):
            names.setdefault(node["name"], index)
    return names


def _accessor_floats(gltf: dict, index: int) -> int:
    accessor = gltf["accessors"][index]
    if accessor.get("type") != "SCALAR":
        return -1
    return int(accessor["count"])


def run(reference: Path, candidate: Path, skip_animations: bool) -> int:
    ref_js, _ref_bin = load_glb(reference)
    cand_js, cand_bin = load_glb(candidate)
    checker = Checker()

    # --- skeleton -----------------------------------------------------------
    ref_joints = _joint_facts(ref_js)
    cand_joints = _joint_facts(cand_js)
    checker.check(len(cand_joints) == 60, "skeleton.count",
                  f"candidate {len(cand_joints)} joints, contract 60")
    missing = sorted(set(ref_joints) - set(cand_joints))
    extra = sorted(set(cand_joints) - set(ref_joints))
    checker.check(not missing and not extra, "skeleton.joint_names",
                  f"missing={missing or 'none'} extra={extra or 'none'}")
    bad_parent = [n for n in ref_joints if n in cand_joints
                  and cand_joints[n][0] != ref_joints[n][0]]
    checker.check(not bad_parent, "skeleton.hierarchy", f"wrong parent: {bad_parent or 'none'}")
    bad_rest = [n for n in ref_joints if n in cand_joints
                and cand_joints[n][1] != ref_joints[n][1]]
    checker.check(not bad_rest, "skeleton.rest", f"rest differs: {bad_rest or 'none'}")
    checker.check("Q_Armature" in _node_name_index(cand_js), "skeleton.armature_node",
                  "node Q_Armature present")

    # --- meshes & materials -------------------------------------------------
    ref_meshes = _mesh_facts(ref_js)
    cand_meshes = _mesh_facts(cand_js)
    expected_meshes = set(ref_meshes)
    got_meshes = set(cand_meshes)
    checker.check(got_meshes == expected_meshes, "mesh.names",
                  f"missing={sorted(expected_meshes - got_meshes) or 'none'} "
                  f"extra={sorted(got_meshes - expected_meshes) or 'none'}")
    slot_problems = []
    for name in sorted(expected_meshes & got_meshes):
        if cand_meshes[name] != ref_meshes[name]:
            slot_problems.append(f"{name}: {cand_meshes[name]} != {ref_meshes[name]}")
    total_slots = sum(len(v) for v in cand_meshes.values())
    checker.check(not slot_problems, "mesh.prim_material_slots",
                  f"16 slots, mismatches: {slot_problems or 'none'}" if not slot_problems
                  else "; ".join(slot_problems))
    checker.check(total_slots == 16, "mesh.surface_count", f"candidate {total_slots}, contract 16")
    ref_mats = sorted({m for slots in ref_meshes.values() for m in slots})
    cand_mats = sorted({m for slots in cand_meshes.values() for m in slots})
    checker.check(ref_mats == cand_mats, "material.names",
                  f"candidate {cand_mats}, contract {ref_mats}")

    # --- morphs -------------------------------------------------------------
    ref_heads = _morph_names(ref_js, "Q_Head")
    cand_heads = _morph_names(cand_js, "Q_Head")
    checker.check(len(cand_heads) == 13, "morph.count",
                  f"candidate {len(cand_heads)}, contract 13")
    checker.check(not any(name.startswith("<unnamed") for name in cand_heads),
                  "morph.names_present",
                  f"targetNames missing on Q_Head: {cand_heads}" if cand_heads else
                  "Q_Head mesh not found or has no morph targets")
    checker.check(cand_heads == ref_heads, "morph.names_order",
                  f"candidate {cand_heads}")

    # --- animations ---------------------------------------------------------
    if not skip_animations:
        cand_anims = {a.get("name"): a for a in cand_js.get("animations", [])}
        missing_clips = sorted(EXPECTED_CLIPS - set(cand_anims))
        checker.check(not missing_clips, "animation.clips",
                      f"missing {missing_clips}" if missing_clips else "6/6 present")
        cand_names = _node_name_index(cand_js)
        clip_problems: list[str] = []
        for name in sorted(EXPECTED_CLIPS & set(cand_anims)):
            animation = cand_anims[name]
            samplers = animation.get("samplers", [])
            channels = animation.get("channels", [])
            if not channels:
                clip_problems.append(f"{name}: no channels")
                continue
            for channel in channels:
                target = channel.get("target", {})
                node_name = (cand_js["nodes"][target.get("node", -1)].get("name")
                             if isinstance(target.get("node"), int) and 0 <= target.get("node", -1) < len(cand_js["nodes"])
                             else None)
                if node_name not in cand_names:
                    clip_problems.append(f"{name}: target node {node_name!r} missing")
                    continue
                if target.get("path") == "weights":
                    mesh_index = cand_js["nodes"][cand_names[node_name]].get("mesh")
                    morph_total = morph_count(cand_js, mesh_index) if mesh_index is not None else 0
                    sampler = samplers[channel["sampler"]]
                    keys = _accessor_floats(cand_js, sampler["input"])
                    values = _accessor_floats(cand_js, sampler["output"])
                    per_key = values // max(keys, 1) if keys > 0 else -1
                    if sampler.get("interpolation", "LINEAR") == "CUBICSPLINE" and keys > 0:
                        per_key = values // (keys * 3) if values % (keys * 3) == 0 else -1
                    if keys <= 0 or per_key != morph_total:
                        clip_problems.append(
                            f"{name}: weights on {node_name} write {per_key}/key, "
                            f"mesh has {morph_total}")
            if not clip_problems or not any(p.startswith(f"{name}:") for p in clip_problems):
                print(f"PASS animation.{name}: {len(channels)} channel(s)")
                checker.passes.append(f"animation.{name}")
        checker.check(not clip_problems, "animation.channels",
                      "; ".join(clip_problems) if clip_problems else "all channels valid")

    # --- size ---------------------------------------------------------------
    size = len(cand_bin) + len(json.dumps(cand_js).encode())
    if size > MAX_BYTES:
        checker.check(False, "size", f"{size} bytes > 12 MiB budget")
    elif size > WARN_BYTES:
        print(f"WARN size: {size} bytes exceeds the 10 MiB self-imposed target "
              f"(hard limit 12 MiB)")
        checker.passes.append("size(with warning)")
    else:
        checker.check(True, "size", f"{size} bytes")

    print(f"summary: {len(checker.passes)} passed, {len(checker.failures)} failed")
    for failure in checker.failures:
        print(f"  FAIL -> {failure}")
    return 0 if not checker.failures else 1


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("candidate", type=Path, help="candidate GLB to verify")
    parser.add_argument("--reference", type=Path,
                        default=Path("assets/models/q/new-Q.glb"),
                        help="production Q GLB acting as the contract")
    parser.add_argument("--skip-animations", action="store_true",
                        help="verify structure only (before merge_q_clips ran)")
    args = parser.parse_args(argv)
    if not args.reference.is_file():
        raise SystemExit(f"reference not found: {args.reference}")
    if not args.candidate.is_file():
        raise SystemExit(f"candidate not found: {args.candidate}")
    return run(args.reference, args.candidate, args.skip_animations)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
