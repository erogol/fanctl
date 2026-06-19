# Contributing

This is an early AppleSMC prototype. Be conservative.

Before changing fan-write behavior:

1. Add or update `fanctl-selftest` coverage.
2. Keep all hardware access behind `SMCBackend`.
3. Never let tests touch real SMC writes.
4. Verify with:

```bash
swift build
.build/debug/fanctl-selftest
```

For live testing, start with read-only commands:

```bash
fanctl status
fanctl sensors
```

Then test one write/reset cycle and watch `/var/log/fanctld.log`.
