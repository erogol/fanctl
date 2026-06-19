# Design: macOS Fan Control CLI

## Approach
Build `fanctl` as a SwiftPM CLI. Use AppleSMC through IOKit, adapting the minimal `SMCKit` + `SMCFanKit` paths from `agoodkind/macos-smc-fan`. First version has no daemon; write commands run with `sudo`. Reads should work unprivileged when macOS permits.

Manual control flow: detect fans via `FNum`, read `F%dAc/F%dTg/F%dMn/F%dMx`, validate RPM, enable manual mode using direct mode write or `Ftst` unlock fallback, write `F%dTg`, and use `auto` to restore macOS control.

## Changes
- `Package.swift`: Swift executable package for `fanctl`.
- `Sources/FanCtl/main.swift`: command parsing and dispatch.
- `Sources/FanCtl/SMCConnection.swift`: IOKit connection plus raw SMC read/write.
- `Sources/FanCtl/SMCDataFormat.swift`: encode/decode SMC numeric formats.
- `Sources/FanCtl/FanController.swift`: status, set, auto, max, and profile logic.
- `Sources/FanCtl/FanKeys.swift`: SMC key constants.
- `Tests/FanCtlTests`: parsing, RPM validation, profile mapping.

## Scope
Half-day to 1 day for a prototype if `sudo` SMC writes work on this Mac. Multi-day only if macOS requires a signed privileged helper for writes.

## Risks
- Apple Silicon may reject writes unless they come from a proper privileged helper.
- Fan mode key casing differs by hardware, so probe both `F%dMd` and `F%dmd`.
- `Ftst` timing is firmware-sensitive; retry logic must be conservative.

## Implementation steps
1. Create SwiftPM CLI scaffold and command parser.
2. Port minimal SMC connection/read code.
3. Implement `status` with fan count and RPM bounds.
4. Implement RPM validation and profile mapping.
5. Implement manual mode + set RPM using direct mode write, then `Ftst` fallback.
6. Implement `auto` reset.
7. Test read-only `status`.
8. Test one safe set/reset cycle.
