#!/usr/bin/env bash
set -e
cd "$(dirname "$0")/.."

CERT_NAME="DualSense Remote Dev"
BUNDLE="${HOME}/Applications/DualSenseRemote.app"

# Use local cert if it exists, fall back to ad-hoc
if security find-certificate -c "$CERT_NAME" 2>/dev/null; then
    SIGN_ID="$CERT_NAME"
else
    echo "⚠ No cert found — using ad-hoc (-). TCC will need re-adding after each build."
    echo "  Run scripts/create-signing-cert.sh once to fix this permanently."
    SIGN_ID="-"
fi

swift build -c release
mkdir -p "${BUNDLE}/Contents/MacOS"
cp -f .build/release/dualsense-remote "${BUNDLE}/Contents/MacOS/dualsense-remote"
cp -f bundle/DualSenseRemote.app/Contents/Info.plist "${BUNDLE}/Contents/Info.plist"
codesign --force --deep --sign "$SIGN_ID" "${BUNDLE}"
sudo cp -f .build/release/dualsense-remote /usr/local/bin/dualsense-remote
sudo codesign --force --sign "$SIGN_ID" --identifier "com.amitellenbogen.dualsense-remote" /usr/local/bin/dualsense-remote
launchctl kickstart -k gui/$(id -u)/com.amitellenbogen.dualsense-remote
echo "Done. Checking log in 3s..."
sleep 3
tail -5 /Users/amitellenbogen/Library/Logs/dualsense-remote.log
