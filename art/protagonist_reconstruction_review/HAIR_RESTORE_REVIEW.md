# Protagonist hair restoration review

- O_hair_restore_five_view_comparison.png compares the byte-pinned, owner-approved 2026-11-20 V1 hair source with the candidate built from it. Columns are front, quarter, side, back and top; rows are V1 baseline and restored candidate. This is an offline mesh-viewer comparison, not an in-game render.
- P_hair_restore_godot_gameplay_capture.png is a 1600x900 local Godot 4.7.2 capture from tests/capture_character_art.gd after the candidate model was reimported. It verifies the hairstyle in the actual classroom scene and paint look; it is local review evidence, not a CI run or owner sign-off.

- Q_face_baseline_brow_alignment.png compares the archived V1 face against the updated runtime candidate from identical front and quarter views. This is the offline GLB review renderer; it verifies face geometry and brow alignment, not the Godot material/shader result.

The geometry regressions pin all authored vertices in the 96 locks (roots, shafts and tips), the continuous scalp-cap boundary, and every runtime face vertex against the subdivided V1 baseline. The only face edit is neutral-pose brow alignment. Do not treat this review as permission to redesign the hairstyle or face.
