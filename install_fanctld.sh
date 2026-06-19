#!/bin/bash
# Install fanctld as a root LaunchDaemon.
# Run as: sudo ./install_fanctld.sh

set -euo pipefail

INSTALL_BIN_DIR="/usr/local/libexec"
INSTALL_CLI_DIR="/usr/local/bin"
PLIST="/Library/LaunchDaemons/io.github.fanctl.fanctld.plist"
LABEL="io.github.fanctl.fanctld"
SOCKET_DIR="/var/run"
LOG="/var/log/fanctld.log"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ "$(id -u)" -ne 0 ]; then
    echo "error: must run as root (use sudo)" >&2
    exit 1
fi

echo "==> Building release binaries..."
# Use the Swift toolchain the current user installed; sudo preserves PATH with -E.
# If swift is not in PATH, fail loudly.
if ! command -v swift &>/dev/null; then
    echo "error: 'swift' not found in PATH. Install Xcode or Swift toolchain first." >&2
    exit 1
fi
cd "$PROJECT_DIR"
swift build -c release 2>&1

echo "==> Installing binaries..."
mkdir -p "$INSTALL_BIN_DIR" "$INSTALL_CLI_DIR"
cp .build/release/fanctld "$INSTALL_BIN_DIR/fanctld"
cp .build/release/fanctl  "$INSTALL_CLI_DIR/fanctl"
chmod 755 "$INSTALL_BIN_DIR/fanctld" "$INSTALL_CLI_DIR/fanctl"
# Remove quarantine flag so Gatekeeper does not block unsigned binaries.
xattr -d com.apple.quarantine "$INSTALL_BIN_DIR/fanctld" 2>/dev/null || true
xattr -d com.apple.quarantine "$INSTALL_CLI_DIR/fanctl"  2>/dev/null || true

echo "==> Creating socket directory and log file..."
mkdir -p "$SOCKET_DIR"
touch "$LOG"
chmod 644 "$LOG"

echo "==> Writing LaunchDaemon plist..."
cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
    "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>io.github.fanctl.fanctld</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/local/libexec/fanctld</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>10</integer>
    <key>StandardErrorPath</key>
    <string>/var/log/fanctld.log</string>
    <key>StandardOutPath</key>
    <string>/var/log/fanctld.log</string>
</dict>
</plist>
PLISTEOF

# LaunchDaemon plists must be root:wheel 644 or launchd will refuse them.
chown root:wheel "$PLIST"
chmod 644 "$PLIST"

echo "==> Loading daemon..."
# Bootout any previous instance (ignore errors if it wasn't loaded).
launchctl bootout "system/$LABEL" 2>/dev/null || true

# Bootstrap registers the plist with the system launchd domain.
launchctl bootstrap system "$PLIST"

# Kickstart starts the service immediately without waiting for RunAtLoad.
launchctl kickstart -k "system/$LABEL"

echo ""
echo "fanctld installed and running."
echo "  socket:  /var/run/fanctld.sock"
echo "  log:     /var/log/fanctld.log"
echo "  plist:   $PLIST"
echo ""
echo "Test with: fanctl status"
