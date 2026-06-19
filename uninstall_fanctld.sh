#!/bin/bash
# Uninstall fanctld LaunchDaemon and remove installed files.
# Run as: sudo ./uninstall_fanctld.sh

set -euo pipefail

INSTALL_BIN_DIR="/usr/local/libexec"
INSTALL_CLI_DIR="/usr/local/bin"
PLIST="/Library/LaunchDaemons/io.github.fanctl.fanctld.plist"
LABEL="io.github.fanctl.fanctld"

if [ "$(id -u)" -ne 0 ]; then
    echo "error: must run as root (use sudo)" >&2
    exit 1
fi

echo "==> Stopping and unloading daemon..."
# bootout removes the service from the system domain and stops it.
launchctl bootout "system/$LABEL" 2>/dev/null || echo "  (daemon was not loaded)"

echo "==> Removing socket..."
rm -f /var/run/fanctld.sock

echo "==> Removing plist..."
rm -f "$PLIST"

echo "==> Removing binaries..."
rm -f "$INSTALL_BIN_DIR/fanctld"
rm -f "$INSTALL_CLI_DIR/fanctl"

echo ""
echo "fanctld uninstalled."
echo "Log file /var/log/fanctld.log was left in place; remove manually if desired."
