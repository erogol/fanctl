#!/usr/bin/env bash
# Builds fanctl-ui + fanctld in release configuration and assembles a
# menu-bar-only .app bundle with the embedded daemon.
# Run from anywhere: Scripts/make_app_bundle.sh [output-bundle-path]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

EXEC_NAME="fanctl-ui"
DAEMON_NAME="fanctld"
BUNDLE="${1:-$REPO_ROOT/$EXEC_NAME.app}"

echo "==> Building $EXEC_NAME and $DAEMON_NAME (release)"
swift build --product "$EXEC_NAME" -c release
swift build --product "$DAEMON_NAME" -c release

BIN_DIR="$(swift build --product "$EXEC_NAME" -c release --show-bin-path)"
DAEMON_BIN_DIR="$(swift build --product "$DAEMON_NAME" -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/$EXEC_NAME"
DAEMON_PATH="$DAEMON_BIN_DIR/$DAEMON_NAME"
if [ ! -x "$BIN_PATH" ]; then
    echo "error: built binary not found at $BIN_PATH" >&2
    exit 1
fi
if [ ! -x "$DAEMON_PATH" ]; then
    echo "error: built daemon not found at $DAEMON_PATH" >&2
    exit 1
fi

echo "==> Assembling $BUNDLE"
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS"
mkdir -p "$BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$BUNDLE/Contents/MacOS/$EXEC_NAME"
# Embed the daemon binary so the app can auto-launch it
cp "$DAEMON_PATH" "$BUNDLE/Contents/Resources/$DAEMON_NAME"
chmod 755 "$BUNDLE/Contents/Resources/$DAEMON_NAME"

cat > "$BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>fanctl-ui</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.fanctl.ui</string>
    <key>CFBundleName</key>
    <string>fanctl</string>
    <key>CFBundleDisplayName</key>
    <string>fanctl</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "==> Validating bundle"
plutil -lint "$BUNDLE/Contents/Info.plist"

DECLARED_EXEC="$(plutil -extract CFBundleExecutable raw "$BUNDLE/Contents/Info.plist")"
if [ "$DECLARED_EXEC" != "$EXEC_NAME" ]; then
    echo "error: CFBundleExecutable ($DECLARED_EXEC) does not match the bundled binary ($EXEC_NAME)" >&2
    exit 1
fi
if [ ! -x "$BUNDLE/Contents/MacOS/$DECLARED_EXEC" ]; then
    echo "error: $BUNDLE/Contents/MacOS/$DECLARED_EXEC is missing or not executable" >&2
    exit 1
fi
if [ ! -x "$BUNDLE/Contents/Resources/$DAEMON_NAME" ]; then
    echo "error: embedded daemon $BUNDLE/Contents/Resources/$DAEMON_NAME is missing or not executable" >&2
    exit 1
fi

if codesign --force --sign - "$BUNDLE" >/dev/null 2>&1; then
    echo "==> Ad-hoc signed (not notarized; Gatekeeper will still prompt on other Macs)"
else
    echo "==> Warning: ad-hoc signing failed; bundle is unsigned" >&2
fi

echo "==> Done: $BUNDLE"
echo "    Launch:            open '$BUNDLE'"
echo "    The app will prompt for admin password to start the embedded daemon."
echo "    Fixture QA launch: '$BUNDLE/Contents/MacOS/$EXEC_NAME' --fixture normal --fixture-window"