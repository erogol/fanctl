#!/usr/bin/env bash
# Renders every representative fixture state to PNG for visual QA.
#
# Fixture-only by construction: the renderer always uses the read-only
# FixtureTransport, so this never talks to fanctld and never writes fan hardware.
#
#   Scripts/capture_fixtures.sh [output-directory]
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

OUT="${1:-$HOME/.keche/files/fanctl-shots-$(date +%Y-%m-%d)}"
BIN="$REPO_ROOT/.build/debug/fanctl-ui"

echo "==> Building fanctl-ui"
swift build --product fanctl-ui || exit 1

mkdir -p "$OUT"
rm -f "$OUT"/*.png

failures=0
clipped=0

render() { # mode state appearance label [age-seconds]
    local mode="$1" state="$2" appearance="$3" label="$4" age="${5:-0}"
    local path="$OUT/$label.png"
    local output
    output="$("$BIN" --render-fixture --mode "$mode" --state "$state" \
        --appearance "$appearance" --age "$age" --output "$path" 2>&1)"
    local status=$?
    echo "$output"
    if [ $status -eq 2 ]; then
        clipped=$((clipped + 1))
    elif [ $status -ne 0 ]; then
        echo "FAILED($status): $label" >&2
        failures=$((failures + 1))
    fi
}

echo "==> Menu bar popover"
render menu normal          light 01_menu_normal_light
render menu normal          dark  02_menu_normal_dark
render menu manual          light 03_menu_manual_light
render menu manual          dark  04_menu_manual_dark
render menu profile         light 05_menu_profile_light
render menu hot             dark  06_menu_hot_dark
render menu critical        dark  07_menu_critical_dark
render menu disconnected    light 08_menu_disconnected_light
render menu disconnected    dark  09_menu_disconnected_dark
render menu no-sensors      light 10_menu_no_sensors_light
render menu sensor-failure  light 11_menu_sensor_failure_light
render menu no-fans         light 12_menu_no_fans_light
render menu malformed       light 13_menu_malformed_light
render menu malformed       dark  14_menu_malformed_dark
render menu loading         light 15_menu_loading_light
render menu stale           light 16_menu_stale_light 10
render menu disjoint-range  light 17_menu_disjoint_range_light

echo "==> Dashboard"
render dashboard normal         light 20_dash_normal_light
render dashboard normal         dark  21_dash_normal_dark
render dashboard manual         dark  22_dash_manual_dark
render dashboard profile        light 23_dash_profile_light
render dashboard critical       dark  24_dash_critical_dark
render dashboard malformed      light 25_dash_malformed_light
render dashboard no-sensors     dark  26_dash_no_sensors_dark
render dashboard sensor-failure light 27_dash_sensor_failure_light
render dashboard no-fans        light 28_dash_no_fans_light
render dashboard disconnected   light 29_dash_disconnected_light
render dashboard stale          light 30_dash_stale_light 10
render dashboard-min normal     light 31_dash_minimum_light
render dashboard-narrow normal  light 32_dash_narrow_light
render dashboard-narrow normal  dark  33_dash_narrow_dark

echo "==> Manual controls sheet"
render manual normal         light 40_manual_light
render manual normal         dark  41_manual_dark
render manual manual         light 42_manual_already_manual_light
render manual disjoint-range light 43_manual_no_shared_range_light
render manual no-sensors     light 44_manual_no_sensors_light

echo "==> Settings"
render settings normal light 50_settings_light
render settings normal dark  51_settings_dark

count=$(ls -1 "$OUT"/*.png 2>/dev/null | wc -l | tr -d ' ')
echo "==> Rendered $count PNG(s) into $OUT"
echo "==> Failures: $failures   Clipped: $clipped"
exit $((failures + clipped))