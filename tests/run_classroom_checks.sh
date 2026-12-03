#!/usr/bin/env bash
# Classroom acceptance using the repository's existing strict verdict helper.
# Import first: godot --headless --path . --import
# Usage: GODOT_BIN=godot bash tests/run_classroom_checks.sh [--with-render|--render-only]
# A real display is required for the optional pixel checks and viewport captures.
#
# Render options (environment):
#   CLASSROOM_RENDER_METHODS   space-separated subset of "forward_plus gl_compatibility"
#                              (default: both). CI runs one per job, so each renderer has
#                              its own verdict and its own evidence.
#   GODOT_GL_DRIVER            Compatibility driver (default opengl3).
#   CLASSROOM_PIXEL_TIMEOUT    seconds for the wall pixel test (default 240).
#   CLASSROOM_CAPTURE_TIMEOUT  seconds for the classroom capture (default 300).
#   CLASSROOM_CLOCK_TIMEOUT    seconds for the clock capture, which reads the time off
#                              its frames (#173; default: the capture's limit).
# Each render check is told which renderer and driver it must be running on
# (--expect-renderer / --expect-driver) and fails on any other, so Godot's own
# Vulkan-to-OpenGL fallback can never turn a Forward+ failure into a pass.
# tools/classroom_render_evidence.py then verifies the evidence this leaves behind.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${root}"
godot="${GODOT_BIN:-godot}"
export CI_LOG_DIR="${CLASSROOM_LOG_DIR:-build/classroom-evidence/checks}"
mkdir -p "${CI_LOG_DIR}"
source tools/ci_run_check.sh

render=0
headless=1
case "${1:-}" in
  --with-render) render=1 ;;
  --render-only) render=1; headless=0 ;;
  "") ;;
  *) echo "Usage: bash tests/run_classroom_checks.sh [--with-render|--render-only]" >&2; exit 2 ;;
esac

"${godot}" --version | tee "${CI_LOG_DIR}/ENGINE.txt"

# Delivery only: two views per renderer, up to four 3700-character chunks each.
# The two jobs relay different views but both artifacts carry all full PNGs.
relay_prop_previews () {
  local folder="$1"; shift
  local file sha index part
  local -a parts
  for file in "$@"; do
    file="${folder}/${file}"
    [ -f "${file}" ] || continue
    mapfile -t parts < <(base64 -w 3700 "${file}")
    [ "${#parts[@]}" -le 4 ] || continue
    sha=$(sha256sum "${file}" | cut -d' ' -f1)
    index=0
    for part in "${parts[@]}"; do
      index=$((index + 1))
      echo "::notice title=classroom prop preview::$(basename "${file}") ${index}/${#parts[@]} ${sha} ${part}"
    done
  done
}

if [ "${headless}" -eq 1 ]; then
  for test in \
    smoke camera_rig classroom_visual_slice navigation navigation_sync_stress \
    prop_placement imported_placement imported_assets \
    interaction_occlusion interaction_visibility_sweep interaction_outline_content \
    interaction_hover interaction_cue automatic_interaction pointer_target_switch \
    opening_flow opening_resume free_period subjective_isolation \
    location_transition companion_route companion_obstacle dialogue_content content_integrity \
    clock_reading
  do
    run_check "${test}" 540 "${godot}" --headless --path . \
      --script "res://tests/${test}_test.gd" || status=1
  done
fi

if [ "${render}" -eq 1 ]; then
  python3 art/classroom/build_set_square.py --check || status=1
  methods="${CLASSROOM_RENDER_METHODS:-forward_plus gl_compatibility}"
  pixel_limit="${CLASSROOM_PIXEL_TIMEOUT:-240}"
  capture_limit="${CLASSROOM_CAPTURE_TIMEOUT:-300}"
  # The clock capture (#173) renders five frames per view; it shares the capture's limit
  # unless told otherwise.
  clock_limit="${CLASSROOM_CLOCK_TIMEOUT:-${capture_limit}}"
  if [ -z "${methods// /}" ]; then
    echo "::error title=no renderer selected::CLASSROOM_RENDER_METHODS is empty"
    status=1
  fi
  for method in ${methods}; do
    case "${method}" in
      forward_plus) driver=vulkan ;;
      gl_compatibility) driver="${GODOT_GL_DRIVER:-opengl3}" ;;
      *)
        echo "::error title=unknown renderer::'${method}' is not forward_plus or gl_compatibility"
        status=1
        continue
        ;;
    esac
    run_check "classroom_pixels_${method}" "${pixel_limit}" "${godot}" --path . \
      --audio-driver Dummy --rendering-method "${method}" --rendering-driver "${driver}" \
      --script res://tests/classroom_wall_render_test.gd \
      -- "--output=${CI_LOG_DIR}/pixels-${method}" \
      "--expect-renderer=${method}" "--expect-driver=${driver}" || status=1
    # The occluder matrix and the two located routes (#471): same renderer rules,
    # same evidence layout, its own verdict per renderer.
    run_check "occluder_fade_${method}" "${pixel_limit}" "${godot}" --path . \
      --audio-driver Dummy --rendering-method "${method}" --rendering-driver "${driver}" \
      --script res://tests/occluder_fade_render_test.gd \
      -- "--output=${CI_LOG_DIR}/occluder-fade-${method}" \
      "--expect-renderer=${method}" "--expect-driver=${driver}" || status=1
    preview_args=()
    if [ "${GITHUB_ACTIONS:-}" = true ]; then preview_args+=(--prop-previews); fi
    run_check "classroom_capture_${method}" "${capture_limit}" "${godot}" --path . \
      --audio-driver Dummy --resolution 1600x900 \
      --rendering-method "${method}" --rendering-driver "${driver}" \
      --script res://tests/capture_classroom_art.gd \
      -- "--output=${CI_LOG_DIR}/capture-${method}" \
      "--expect-renderer=${method}" "--expect-driver=${driver}" "${preview_args[@]}" || status=1
    if [ "${GITHUB_ACTIONS:-}" = true ] && [ "${status}" -eq 0 ]; then
      if [ "${method}" = forward_plus ]; then
        relay_prop_previews "${CI_LOG_DIR}/capture-${method}" 08_paired_student_desks.jpg 19_desk_finish_detail.jpg
      else
        relay_prop_previews "${CI_LOG_DIR}/capture-${method}" 16_front_window_detail.jpg 17_curtain_closed.jpg
      fi
    fi
    run_check "classroom_clock_${method}" "${clock_limit}" "${godot}" --path . \
      --audio-driver Dummy --resolution 1600x900 \
      --rendering-method "${method}" --rendering-driver "${driver}" \
      --script res://tests/capture_classroom_clock.gd \
      -- "--output=${CI_LOG_DIR}/clock-${method}" \
      "--expect-renderer=${method}" "--expect-driver=${driver}" || status=1
  done
fi

# A PASS verdict does not hide engine warnings or errors. Retain the complete logs;
# some old negative fixtures intentionally produce them and require separate review.
{
  for log in "${CI_LOG_DIR}"/*.log; do
    errors=$(grep -c 'ERROR:' "${log}" || true)
    warnings=$(grep -c 'WARNING:' "${log}" || true)
    printf '%s: %s ERROR, %s WARNING\n' "$(basename "${log}")" "${errors}" "${warnings}"
  done
} | tee "${CI_LOG_DIR}/ENGINE_NOISE.txt"
run_check_summary
