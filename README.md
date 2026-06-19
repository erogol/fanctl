# fanctl

[![Made with KeCHe](https://img.shields.io/badge/made_with-KeCHe-8A2BE2)](https://erogol.com)

`fanctl` is a small macOS fan-control CLI for Apple Silicon Macs.

It provides:

- read-only fan status
- fixed RPM control
- max fan mode
- return-to-Apple automatic mode
- temperature sensor discovery
- daemon-managed temperature-driven profiles

The project is intentionally boring: SwiftPM, no GUI, no menu bar, no cloud, no telemetry.

> Status: personal prototype. It works on the author's Mac, but AppleSMC keys and write behavior can vary by model and macOS version. Read the safety notes before using write commands.

## Why

Most fan tools are GUI-first. `fanctl` is for people who want terminal control:

```bash
fanctl status
fanctl sensors
fanctl profile balanced
fanctl max
fanctl auto
```

Writes are handled by a root LaunchDaemon (`fanctld`) so you approve installation once, then use `fanctl` without typing `sudo` for every command.

## Features

### Fan status

```bash
fanctl status
```

Shows fan RPM, target RPM, hardware min/max, and current mode.

### Temperature sensors

```bash
fanctl sensors
```

Reads a curated list of AppleSMC temperature keys and prints sane values.

### Automatic Apple control

```bash
fanctl auto
```

Stops any active `fanctl` profile and returns fans to macOS automatic control.

### Fixed RPM

```bash
fanctl set 3500
```

Sets all fans to a validated absolute RPM. RPMs below detected min or above detected max are rejected.

### Max

```bash
fanctl max
```

Sets all fans to their detected maximum RPM.

### Temperature-driven profiles

```bash
fanctl profile quiet
fanctl profile balanced
fanctl profile cool
```

Profiles are daemon-managed curves, not one-shot fixed values. `fanctld` reads temperature every ~2 seconds, maps temperature to target RPM, and applies hysteresis/ramp limits.

Initial behavior:

| Profile | Start ramp | Midpoint | Max by | Idle floor |
| --- | ---: | ---: | ---: | ---: |
| quiet | 62°C | 78°C | 95°C | fan min |
| balanced | 55°C | 72°C | 88°C | min + 15% |
| cool | 48°C | 65°C | 82°C | min + 25% |

Emergency rule: if the control temperature reaches 95°C, fans go to max.

## Install

Requirements:

- macOS 13+
- Apple Silicon Mac
- Xcode or Command Line Tools with Swift

Clone/build:

```bash
git clone <repo-url> fanctl
cd fanctl
swift build
.build/debug/fanctl-selftest
```

Install daemon and CLI:

```bash
sudo ./install_fanctld.sh
```

This installs:

- `/usr/local/bin/fanctl`
- `/usr/local/libexec/fanctld`
- `/Library/LaunchDaemons/io.github.fanctl.fanctld.plist`
- socket: `/var/run/fanctld.sock`
- log: `/var/log/fanctld.log`

Uninstall:

```bash
sudo ./uninstall_fanctld.sh
```

## Usage

```bash
fanctl status
fanctl sensors
fanctl profile balanced
fanctl status
fanctl auto
fanctl set 3500
fanctl max
```

Logs:

```bash
tail -f /var/log/fanctld.log
```

## Safety notes

This tool writes private AppleSMC fan keys. That is inherently unofficial.

Guardrails included:

- validates requested RPM against detected fan min/max
- verifies target RPM writes stick
- `auto` stops profile loop and returns control to macOS
- temp profiles fail if no valid temperature sensors are found
- emergency max at 95°C
- hysteresis and ramp limiting to avoid noisy oscillation

Things still not production-grade:

- socket is local world-writable in the prototype
- no notarized helper / SMAppService install flow
- sensor key list is curated, not exhaustive
- third-party fan apps can fight this daemon

Quit other fan-control tools before testing.

## Development

Build:

```bash
swift build
```

Selftest:

```bash
.build/debug/fanctl-selftest
```

XCTest exists under `Tests/`, but `fanctl-selftest` is the authoritative test path because XCTest was unreliable on the original development machine.

Debug daemon without installing:

```bash
rm -f /tmp/fanctld.sock
FANCTLD_SOCKET=/tmp/fanctld.sock .build/debug/fanctld
```

In another terminal:

```bash
FANCTLD_SOCKET=/tmp/fanctld.sock .build/debug/fanctl sensors
```

## Architecture

```text
fanctl CLI
  -> Unix socket /var/run/fanctld.sock
    -> fanctld root LaunchDaemon
      -> AppleSMC via IOKit
```

Main modules:

- `FanCtlCore`: command parsing, daemon protocol, SMC formats, fan control, temp curves
- `FanCtlCLI`: user CLI
- `FanCtlDaemon`: root daemon and socket server
- `FanCtlSelfTest`: no-hardware fake-backend test executable

## Credits

This project was informed by existing open-source AppleSMC/fan-control work, especially:

- [`agoodkind/macos-smc-fan`](https://github.com/agoodkind/macos-smc-fan)
- [`ProducerGuy/ThermalForge`](https://github.com/ProducerGuy/ThermalForge)
- [`hholtmann/smcFanControl`](https://github.com/hholtmann/smcFanControl)

## License

MIT. See `LICENSE`.
