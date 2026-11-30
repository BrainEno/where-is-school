# Protagonist hair restoration review

- O_hair_restore_five_view_comparison.png compares the byte-pinned, owner-approved 2026-11-20 V1 hair source with the candidate built from it. Columns are front, quarter, side, back and top; rows are V1 baseline and restored candidate. This is an offline mesh-viewer comparison, not an in-game render.
- P_hair_restore_godot_gameplay_capture.png is a 1600x900 local Godot 4.7.2 capture from tests/capture_character_art.gd after the candidate model was reimported. It verifies the hairstyle in the actual classroom scene and paint look; it is local review evidence, not a CI run or owner sign-off.

The geometry regression pins all authored vertices in the 96 locks (roots, shafts and tips) and the continuous scalp-cap boundary. Do not treat this review as permission to redesign the hairstyle.
