# One-pager: macOS Fan Control CLI

## Problem
Users may want fast Mac fan control from the terminal: set a fan to a specific RPM or choose a simple cooling aggressiveness preset. Existing tools either need a GUI, a signed privileged helper, or include logging/adaptive features we do not need for a first version.

## Solution
Build `fanctl`, a Swift CLI for local use. It reads fan status without privilege when possible, and uses `sudo` for writes. Commands: `status`, `set <rpm>`, `auto`, `max`, and `profile quiet|balanced|cool`. Profiles set conservative fixed RPM targets for all fans, bounded by detected min/max RPM.

## Done state
On a Mac, `fanctl status` shows fan count/current/min/max RPM. `sudo fanctl set 3500` sets all fans to 3500 RPM. `sudo fanctl auto` returns control to macOS. Invalid RPMs are rejected before writing.

## Non-goals
- No menu bar UI.
- No polished GUI or notarized helper install flow.
- No adaptive learning or long-running thermal logger.
- No commercial distribution/notarization.

## Success metric
One manual cycle works: read status → set safe RPM → verify RPM changes → reset to auto.
