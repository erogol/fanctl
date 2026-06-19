# Daemon Architecture Critique

This critique covers the proposed fanctld daemon/client design before any code is committed.
Existing single-binary risks (SMC struct layout, flt decode, non-atomic writes) carry forward unchanged.

---

## Auth and socket permissions

The daemon socket is world-writable (0666). Any local process—including a browser renderer,
a malicious npm postinstall script, or a background app—can command the daemon to pin fans
at minimum RPM and leave them there. There is no authentication, no entitlement check, no
authorization service (Security.framework `AuthorizationCreate`), no signed-helper requirement.
On a shared machine or after any local code-execution exploit this is a direct thermal-control
hijack with no audit trail.

Mitigation that was *not* implemented: create a dedicated group (e.g. `_fanctl`), `chown root:_fanctl`
the socket, `chmod 0660`, and require membership. Or use a Mach service with entitlement gating.
Neither is trivial, so the socket stays 0666. Accept the risk consciously.

---

## Stale socket and unlink/bind race

If the daemon crashes, is SIGKILL'd, or the machine panics, the socket file remains at
`/var/run/fanctld.sock`. A subsequent `bind()` call fails with `EADDRINUSE`. The daemon
`unlink()`s the path before `bind()` to work around this, but that creates a new race:

1. Daemon A is running. Admin runs `launchctl kickstart -k`.
2. launchd kills A; A's socket file is still present.
3. launchd immediately starts B; B calls `unlink()` then `bind()`.
4. A client that was mid-connect between A's death and B's bind gets `ECONNREFUSED`.
   The error message says "daemon not running"—misleading, it is running, just rebinding.

There is no way to distinguish "daemon never started" from "daemon crashed 50ms ago" from the
client side. Both get the same error text.

---

## Blocking accept with no read timeout

The daemon's event loop calls `accept()` and then `read()` on the accepted fd with no timeout.
A client that connects and sends nothing (e.g. a port-scanner, a netcat, a half-written test)
blocks the entire daemon. Subsequent clients queue behind it and wait indefinitely. A single
misbehaving client is a trivial denial-of-service against the daemon.

Mitigation: `setsockopt(SO_RCVTIMEO)` or `select()`/`poll()` before `read()`. Not implemented
for simplicity; the accept loop handles one client at a time.

---

## Partial fan writes on daemon death

`FanController.setAll` is multi-step: for each fan it writes `Ftst=1`, waits 0.5 s, writes
mode key, writes target RPM. If the daemon receives SIGKILL between fan 0's target write and
fan 1's mode write, the machine is left with:
- Fan 0: manual mode at new RPM
- Fan 1: auto mode at previous RPM (or partially into manual)

SMC writes are not transactional. There is no rollback. The existing `fanctl auto` escape hatch
still works, but only if the user knows to run it.

---

## Status reads locally, writes go to daemon — TOCTOU gap

`fanctl status` reads SMC directly (no daemon). `fanctl set 3500` sends the command to the
daemon, which calls `controller.status()` internally to re-read bounds for validation. The
bounds the daemon sees may differ from the bounds the user saw in `fanctl status` if a thermal
event changed fan parameters between the two calls. The validation may pass or fail for reasons
the user cannot observe.

---

## LaunchDaemon install hazards

**Label/filename mismatch.** The plist key `Label` must exactly match the filename (without
`.plist`). A typo causes launchd to refuse loading with a confusing error.

**Respawn loop on startup failure.** If `AppleSMCBackend` init fails (VM, non-Apple hardware,
missing IOKit permission), the daemon exits with code 1. With `KeepAlive: true`, launchd
immediately respawns it. It exits again. launchd applies throttle (30 s) and marks the service
crashed. The user sees nothing because there is no `StandardErrorPath` in the plist—stderr
goes to `/dev/null`. Debugging requires `log stream --predicate 'subsystem == "com.apple.launchd"'`.

**Gatekeeper quarantine.** Binaries downloaded or built outside Xcode may acquire the
`com.apple.quarantine` extended attribute. Even running as root, Gatekeeper can block execution
on macOS 13+. The install script must `xattr -d com.apple.quarantine` the binary or the daemon
silently fails to exec.

**`swift build` in install script PATH.** The install script calls `swift build`. If run via
`sudo`, PATH is usually sanitized and `/usr/bin/swift` may or may not exist depending on Xcode
installation state. If Swift is not found, `swift build` fails but the script may continue and
`cp` a stale or missing binary without an error exit. The script should use `set -e`.

**`launchctl bootstrap` vs `load`.** `launchctl bootstrap system <plist>` is the correct form
on macOS 10.11+. `launchctl load` is deprecated but still works. The kickstart command
`launchctl kickstart -k system/io.github.fanctl.fanctld` requires the label to already be known to
the system domain. If bootstrap hasn't completed, kickstart fails. Sequencing matters and is
not atomic.

**Root/wheel ownership required.** `/Library/LaunchDaemons/` plists must be owned `root:wheel`
mode `644`. A `chmod 755` or wrong ownership causes launchd to refuse loading as a security
measure. The install script explicitly sets this, but if `chown` fails (e.g. running as
non-root by mistake), the daemon never loads with no clear error.

---

## No protocol versioning

The wire protocol has no handshake, no version field, no capability negotiation. Adding
per-fan control (`set-fan 0 3500`) would require a new command verb. Old clients get
`ERR unknown daemon command: set-fan`. New clients talking to an old daemon also get ERR.
There is no way to tell whether the remote end is the same version without adding a `version`
command. Not a problem today with one developer; a problem the moment a user has a stale
daemon after an update.

---

## Swift struct layout risk (carried forward)

`SMCParamStruct` must match the kernel's AppleSMC ABI exactly. It is defined as a Swift struct
with explicit fields. No `@frozen`, no `withMemoryLayout` assertion verifies size at compile
time. A future Swift compiler change that alters struct padding would silently corrupt all SMC
reads and writes. The correct mitigation is a static assertion `assert(MemoryLayout<SMCParamStruct>.size == N)`;
the expected size can be read from the IOKit header.

---

## Fixes applied from this critique

- Socket `unlink()` before `bind()` to handle stale socket files.
- Socket permissions set to `0666` after bind with an explicit comment noting the auth gap.
- `read()` on daemon-side is single-shot per connection; a timeout is not added (documented risk).
- `set -e` and `xattr -d com.apple.quarantine` in install script.
- `StandardErrorPath` in plist pointing to `/var/log/fanctld.log`.
- `ThrottleInterval 10` in plist to limit respawn loops.
- `launchctl bootstrap` then `kickstart` with explicit sequencing in install script.
- Client error message on `ECONNREFUSED` explicitly names the install script.
- Status-local/write-daemon split kept; TOCTOU risk documented above, not mitigated.

## Write verification critique / fix

The daemon previously returned success if `IOConnectCallStructMethod` returned success for the command path, but it did not prove the fan target actually changed. That is dangerous: the CLI can print success while `F%dTg` remains zero and the fan never ramps. Every manual write must read back the target key after writing and fail loudly if the value does not stick.

The most likely concrete bug was encoding `flt ` writes as two-byte integers. AppleSMC fan RPM keys on this Mac report `flt ` and reads showed little-endian IEEE754 bytes. Writing `[hi, lo]` into a four-byte float field effectively wrote garbage/zero. The fix is to encode `flt ` as little-endian `Float(value)` bytes and verify readback after `F%dTg` writes.

## Temperature-driven profiles critique

The dangerous failure mode is pretending `profile balanced` is adaptive while the daemon only applied one fixed target. The implementation must put profile ownership in `fanctld`, not in the short-lived CLI. `profile` now starts a daemon-side manager, while `auto`, `set`, and `max` stop the manager first.

Sensor selection is another sharp edge. SMC temperature keys vary across Macs, so the first version uses a curated candidate list and filters impossible readings. If no sane sensor is available, profile start must fail instead of silently falling back to fixed RPM.

The daemon loop is intentionally conservative: 2s interval, target-change hysteresis, ramp limiting, and emergency max at 95°C. The current prototype still has a permissive local socket and no per-user authorization; acceptable for this personal tool, wrong for distribution.
