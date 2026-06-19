# Plan: Temperature-driven fanctl profiles

## Goal
Make `fanctl profile quiet|balanced|cool` start a daemon-managed temperature curve instead of setting one fixed RPM.

## Current state
- `FanController.setProfile(_:)` maps each profile to a fixed RPM fraction: quiet 35%, balanced 55%, cool 75% of each fan's min..max range.
- `fanctld` is already the right owner for long-running behavior: root LaunchDaemon, Unix socket, command routing through `DaemonRequest` and `CommandRunner`.
- Current SMC backend reads fan keys only: `FNum`, `F%dAc`, `F%dTg`, `F%dMn`, `F%dMx`, `F%dMd/F%dmd`. There is no temperature sensor catalog or watcher loop yet.
- Writes are still being stabilized. Temp-driven profiles should not be shipped until fixed RPM write verification is reliable.

## UX
Keep the simple command names:

```bash
fanctl profile quiet       # start quiet temp curve
fanctl profile balanced    # start balanced temp curve
fanctl profile cool        # start cool temp curve
fanctl max                 # fixed max, exits profile loop
fanctl set 3500            # fixed RPM, exits profile loop
fanctl auto                # stop profile loop and return macOS control
fanctl status              # show fans + active profile/last temp if daemon reachable
```

Optional explicit aliases after the core works:

```bash
fanctl watch balanced
fanctl curve status
fanctl curve stop
```

## Profile curves
Use a single control temperature: max of valid CPU/GPU/SoC proximity sensors. Ignore invalid readings <= 0 or > 130°C.

Initial curves:

| Profile | Start ramp | Midpoint | Max by | Idle floor |
| --- | ---: | ---: | ---: | ---: |
| quiet | 62°C | 78°C | 95°C | fan min |
| balanced | 55°C | 72°C | 88°C | min + 15% |
| cool | 48°C | 65°C | 82°C | min + 25% |

Target RPM is piecewise-linear between idle floor and max. Emergency rule: if control temp >= 95°C, set all fans to max regardless of profile.

## Daemon behavior
Add a `ProfileManager` owned by `fanctld`:

- Stores current mode: `.auto`, `.fixedRPM(Int)`, `.fixedMax`, `.curve(FanProfile)`.
- Runs one background loop while mode is `.curve`.
- Loop interval: 2s.
- Hysteresis: only write a new fan target if target changes by >= 150 RPM or emergency state changes.
- Ramp-rate limit: max +700 RPM per interval upward, -500 RPM per interval downward, except emergency max.
- On `auto`, stop loop, reset fan modes, write `Ftst=0`.
- On `set` or `max`, stop loop, apply fixed target.
- On daemon shutdown/SIGTERM, best-effort `autoAll()` before exit if daemon is in manual/curve mode.

## Temperature sensors
Add SMC temperature read support without trying to enumerate every SMC key first.

Start with a curated Apple Silicon candidate list:

- `Tp09`, `Tp0T`, `Tp01`, `Tp05` CPU/performance cluster candidates
- `Tg05`, `Tg0D`, `Tg0P` GPU candidates
- `Ts0S`, `Tm0P`, `Tp0P` SoC/proximity candidates

Implementation should read all candidates, keep successful sane values, and log available sensors on daemon start. If no valid sensor exists, profile commands must fail with `ERR no valid temperature sensors`; do not fall back to blind fixed RPM while claiming temp-driven behavior.

If candidate coverage is poor on this Mac, add a debug command later:

```bash
fanctl sensors
```

that reads a broader catalog and reports valid keys.

## Protocol changes
Extend daemon wire commands:

```text
profile <quiet|balanced|cool>   # starts curve loop
curve-status                    # optional, returns active profile/temp/target
status                          # include active mode when served by daemon
```

`DaemonRequest.profile` can stay the same; behavior changes from fixed RPM to curve mode in daemon context. Core `FanController.setProfile(_:)` can remain as fixed-profile helper for tests/manual fallback but should be renamed later to `setFixedProfile(_:)` to avoid confusion.

## Files to change
- `Sources/FanCtlCore/FanKeys.swift`
  - Add `TemperatureReading`, `ThermalProfileCurve`, `FanMode` structs/enums.
- `Sources/FanCtlCore/TemperatureSensors.swift`
  - New curated sensor list and `TemperatureReader` using `SMCBackend.readInt` or `readFloat` if needed.
- `Sources/FanCtlCore/SMCDataFormat.swift`
  - Confirm `flt ` decoding works for temperature keys as well as fan RPM keys.
- `Sources/FanCtlCore/FanController.swift`
  - Keep fan writes/auto/reset. Add verified write helper if not already stable.
- `Sources/FanCtlDaemon/ProfileManager.swift`
  - New daemon-owned loop, mode state, curve calculation, hysteresis, ramp limiting, emergency max.
- `Sources/FanCtlDaemon/main.swift`
  - Route `profile` to `ProfileManager.start(profile)`, `auto/set/max` to stop loop first.
  - Log commands and active mode.
- `Sources/FanCtlCLI/main.swift` and/or `Command.swift`
  - Surface daemon mode/status text.
- `Sources/FanCtlSelfTest/main.swift`
  - Add fake temperature backend tests for curve calculation, hysteresis, emergency max, command-mode transitions.
- `Tests/FanCtlTests/*`
  - Mirror pure tests where XCTest is usable.

## Test plan
Authoritative runnable test remains:

```bash
swift build
.build/debug/fanctl-selftest
```

Selftest cases:
1. `balanced` at low temp chooses idle floor.
2. `balanced` at midpoint chooses ~halfway RPM.
3. `cool` produces higher RPM than `balanced` for the same temp.
4. `quiet` produces lower RPM than `balanced` for the same temp.
5. temp >= 95°C forces max.
6. target changes under 150 RPM do not rewrite.
7. ramp-rate limits normal changes.
8. `auto`, `set`, and `max` stop the curve loop before applying their command.
9. no valid sensors returns an error.
10. daemon protocol returns clear `ERR` when profile cannot start.

Manual live test after fixed RPM writes work:

```bash
sudo ./install_fanctld.sh
fanctl auto
fanctl profile balanced
fanctl status
# create CPU load for 30-60s
fanctl status
fanctl auto
```

## Scope
1-2 days if SMC writes are fixed and at least one temperature key reads correctly. Multi-day if sensor discovery is needed or AppleSMC write permissions still require a different blessed-helper approach.

## Risks
- Temperature keys vary by Mac model; curated list may miss the right sensors.
- A curve loop can fight macOS or third-party fan apps; install should warn if Macs Fan Control is running.
- Bad write verification can leave fans in manual mode with target zero. Do not enable curve mode until verified writes are reliable.
- A world-writable daemon socket means any local user can alter fans. Acceptable for a personal Mac prototype, not for distribution.
