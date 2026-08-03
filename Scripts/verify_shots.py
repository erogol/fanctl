#!/usr/bin/env python3
"""Verify rendered fixture screenshots with macOS Vision OCR.

For each shot: OCR the PNG, assert the state-specific copy is actually visible,
and fail if any recognised text touches a panel edge (clipping signature).

    Scripts/verify_shots.py <screenshot-directory>
"""
import os
import re
import subprocess
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OCR = os.path.join(REPO_ROOT, "Scripts", "ocr_shot.swift")

# Distinctive copy that must be visible for each state.
EXPECT = {
    "01_menu_normal_light": ["fanctl", "automatic", "quiet", "balanced", "cool"],
    "02_menu_normal_dark": ["fanctl", "automatic"],
    "03_menu_manual_light": ["manual", "return to automatic control", "keeps this mode active"],
    "04_menu_manual_dark": ["manual", "return to automatic control"],
    "05_menu_profile_light": ["balanced"],
    "06_menu_hot_dark": ["hot"],
    "07_menu_critical_dark": ["95"],
    "08_menu_disconnected_light": ["cannot reach fanctld", "fanctld.sock", "retry"],
    "09_menu_disconnected_dark": ["cannot reach fanctld", "fanctld.sock"],
    "10_menu_no_sensors_light": ["profiles unavailable"],
    "11_menu_sensor_failure_light": ["temperature readings unavailable"],
    "12_menu_no_fans_light": ["no controllable fans"],
    "13_menu_malformed_light": ["could not read", "details", "retry"],
    "14_menu_malformed_dark": ["could not read", "details"],
    "15_menu_loading_light": ["connecting"],
    "16_menu_stale_light": ["showing data from"],
    "17_menu_disjoint_range_light": ["fanctl"],
    "20_dash_normal_light": ["overview", "fans", "control", "sensors", "daemon diagnostics"],
    "21_dash_normal_dark": ["overview", "fans", "control"],
    "22_dash_manual_dark": ["return to automatic control"],
    "23_dash_profile_light": ["profiles"],
    "24_dash_critical_dark": ["overview"],
    "25_dash_malformed_light": ["could not read", "details"],
    "26_dash_no_sensors_dark": ["profiles unavailable"],
    "27_dash_sensor_failure_light": ["overview", "control"],
    "28_dash_no_fans_light": ["no fans detected"],
    "29_dash_disconnected_light": ["cannot reach", "retry"],
    "30_dash_stale_light": ["showing data from"],
    "31_dash_minimum_light": ["overview", "control"],
    "32_dash_narrow_light": ["overview", "fans", "control", "sensors"],
    "33_dash_narrow_dark": ["overview", "fans", "control"],
    "40_manual_light": ["manual controls", "maximum"],
    "41_manual_dark": ["manual controls", "maximum"],
    "42_manual_already_manual_light": ["manual controls"],
    "43_manual_no_shared_range_light": ["no shared supported rpm"],
    "44_manual_no_sensors_light": ["manual controls"],
    "50_settings_light": ["menu bar", "refresh", "temperature"],
    "51_settings_dark": ["menu bar", "refresh", "temperature"],
}


def normalise(text):
    return re.sub(r"\s+", " ", text).lower()


def main():
    directory = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(
        "~/.keche/files/fanctl-shots-2026-08-03"
    )
    shots = sorted(f for f in os.listdir(directory) if f.endswith(".png"))
    if not shots:
        print(f"ERROR: no PNGs in {directory}", file=sys.stderr)
        return 1

    failures = []
    unchecked = []
    for shot in shots:
        label = shot[:-4]
        path = os.path.join(directory, shot)
        result = subprocess.run(
            ["swift", OCR, path], capture_output=True, text=True, timeout=180
        )
        if result.returncode != 0:
            failures.append(f"{label}: OCR failed: {result.stderr.strip()}")
            continue

        lines = result.stdout.splitlines()
        text = normalise(" ".join(line.split("| ", 1)[1] for line in lines if "| " in line))
        edges = [line for line in lines if "EDGE_RIGHT" in line or "EDGE_LEFT" in line]
        line_count = len([line for line in lines if "| " in line])

        problems = []
        if edges:
            problems.append(f"{len(edges)} text line(s) touching a panel edge")
        expected = EXPECT.get(label)
        if expected is None:
            unchecked.append(label)
        else:
            missing = [phrase for phrase in expected if phrase not in text]
            if missing:
                problems.append(f"missing copy {missing}")
        if line_count == 0:
            problems.append("no text recognised at all")

        status = "FAIL" if problems else "ok"
        print(f"{status:4} {label:34} lines={line_count:3} {'; '.join(problems)}")
        if problems:
            failures.append(f"{label}: {'; '.join(problems)}")

    print()
    if unchecked:
        print(f"No expectations defined for: {', '.join(unchecked)}")
    if failures:
        print(f"FAILURES ({len(failures)}):")
        for failure in failures:
            print(f"  - {failure}")
        return 1
    print(f"All {len(shots)} screenshots verified: expected copy visible, no edge clipping.")
    return 0


if __name__ == "__main__":
    sys.exit(main())