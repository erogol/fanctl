# Validation: macOS Fan Control CLI

## Problem
Users may want direct control over Mac fan behavior with either absolute RPM or simple aggressiveness presets. Existing open-source projects prove the problem is real but over-scoped for this need: `macos-smc-fan` exposes `list`, `set <fan> <rpm>`, and `auto <fan>` via AppleSMC, while ThermalForge adds a full menu bar app, daemon, profiles, logging, watchdogs, and adaptive behavior. For a personal tool, the missing piece is a minimal CLI that keeps the useful control surface without the app/daemon complexity.

## Impact
This affects one local Mac workflow: quickly cooling the machine under heavy load without installing commercial fan tools or managing a GUI. If we do not build it, the fallback is using ThermalForge/Macs Fan Control or manually compiling research tools, both more friction than needed.

## Overlap
Related open-source work exists:
- `agoodkind/macos-smc-fan`: Apple Silicon SMC research, CLI, Swift packages, XPC helper. It documents SMC keys `FNum`, `F%dAc`, `F%dTg`, `F%dMn`, `F%dMx`, `F%dMd/F%dmd`, and `Ftst`.
- `ProducerGuy/ThermalForge`: Apple Silicon Swift CLI/menu bar app with profiles, watchdog, logging, and safety behavior.
- `hholtmann/smcFanControl`: older Intel-focused app that only raises minimum speed and refuses values below Apple defaults.

## Verdict
Build — but scope to CLI-only first: status, set RPM, auto, max, and a few safe presets. Avoid privileged daemon/menu bar until the sudo-based prototype works.
