#!/usr/bin/env bash
set -e

LABEL="com.mrgrieves8.dualsense-remote"
PLIST_NAME="${LABEL}.plist"
BUNDLE_DIR="${HOME}/Applications/DualSenseRemote.app"
BUNDLE_BIN="${BUNDLE_DIR}/Contents/MacOS/dualsense-remote"
LAUNCH_AGENTS_DIR="${HOME}/Library/LaunchAgents"
LOGS_DIR="${HOME}/Library/Logs"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

echo "==> Building dualsense-remote (release)..."
cd "${PROJECT_DIR}"
swift build -c release

echo "==> Installing into app bundle..."
# Bundle gives TCC a stable CFBundleIdentifier to key grants against,
# solving the ad-hoc signature invalidation problem with plain CLT binaries.
mkdir -p "${BUNDLE_DIR}/Contents/MacOS"
cp -f "${PROJECT_DIR}/.build/release/dualsense-remote" "${BUNDLE_BIN}"
cp -f "${SCRIPT_DIR}/../bundle/DualSenseRemote.app/Contents/Info.plist" \
      "${BUNDLE_DIR}/Contents/Info.plist"

echo "==> Signing app bundle..."
codesign --force --deep --sign - "${BUNDLE_DIR}"

echo "==> Also installing to /usr/local/bin for --probe / manual use..."
sudo cp -f "${PROJECT_DIR}/.build/release/dualsense-remote" /usr/local/bin/dualsense-remote
sudo codesign --force --sign - --identifier "${LABEL}" /usr/local/bin/dualsense-remote

echo "==> Installing LaunchAgent plist..."
mkdir -p "${LAUNCH_AGENTS_DIR}"
cat > "${LAUNCH_AGENTS_DIR}/${PLIST_NAME}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${LABEL}</string>
  <key>ProgramArguments</key>
  <array><string>${BUNDLE_BIN}</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key>
  <dict><key>SuccessfulExit</key><false/><key>Crashed</key><true/></dict>
  <key>ThrottleInterval</key><integer>5</integer>
  <key>StandardOutPath</key><string>${LOGS_DIR}/dualsense-remote.log</string>
  <key>StandardErrorPath</key><string>${LOGS_DIR}/dualsense-remote.log</string>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
PLIST

echo "==> Creating log directory..."
mkdir -p "${LOGS_DIR}"

GUI_UID="gui/$(id -u)"

echo "==> Unloading existing LaunchAgent (if loaded)..."
launchctl bootout "${GUI_UID}/${LABEL}" 2>/dev/null || true

echo "==> Loading LaunchAgent..."
launchctl bootstrap "${GUI_UID}" "${LAUNCH_AGENTS_DIR}/${PLIST_NAME}"

echo "==> Enabling and starting LaunchAgent..."
launchctl enable "${GUI_UID}/${LABEL}"
launchctl kickstart -k "${GUI_UID}/${LABEL}"

echo ""
echo "======================================================"
echo " DualSense Remote installed at:"
echo " ${BUNDLE_DIR}"
echo "======================================================"
echo ""
echo "Grant permissions in System Settings > Privacy & Security:"
echo "  1. Accessibility     → add 'DualSense Remote'"
echo "  2. Input Monitoring  → add 'DualSense Remote'"
echo ""
echo "The app will appear as 'DualSense Remote' in those lists."
echo "After granting, restart: launchctl kickstart -k ${GUI_UID}/${LABEL}"
echo ""
echo "Logs: ${LOGS_DIR}/dualsense-remote.log"
