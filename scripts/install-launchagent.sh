#!/usr/bin/env bash
set -e

LABEL="com.amitellenbogen.dualsense-remote"
PLIST_NAME="${LABEL}.plist"
INSTALL_PATH="/usr/local/bin/dualsense-remote"
LAUNCH_AGENTS_DIR="${HOME}/Library/LaunchAgents"
LOGS_DIR="${HOME}/Library/Logs"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

echo "==> Building dualsense-remote (release)..."
cd "${PROJECT_DIR}"
swift build -c release

echo "==> Installing binary to ${INSTALL_PATH}..."
sudo install -m 755 \
  "${PROJECT_DIR}/.build/release/dualsense-remote" \
  "${INSTALL_PATH}"

echo "==> Ad-hoc signing binary..."
# Critical: codesign after every install.
# A plain copy/overwrite changes the inode, which invalidates TCC grants.
# Ad-hoc signing re-anchors the identity so existing grants remain valid.
codesign --force --sign - "${INSTALL_PATH}"

echo "==> Installing LaunchAgent plist..."
mkdir -p "${LAUNCH_AGENTS_DIR}"
cp "${SCRIPT_DIR}/${PLIST_NAME}" "${LAUNCH_AGENTS_DIR}/${PLIST_NAME}"

echo "==> Creating log directory..."
mkdir -p "${LOGS_DIR}"

GUI_UID="gui/$(id -u)"

echo "==> Unloading existing LaunchAgent (if loaded)..."
launchctl bootout "${GUI_UID}/${LABEL}" 2>/dev/null || true

echo "==> Loading LaunchAgent..."
launchctl bootstrap "${GUI_UID}" "${LAUNCH_AGENTS_DIR}/${PLIST_NAME}"

echo "==> Enabling LaunchAgent..."
launchctl enable "${GUI_UID}/${LABEL}"

echo "==> Starting LaunchAgent..."
launchctl kickstart -k "${GUI_UID}/${LABEL}"

echo ""
echo "======================================================"
echo " dualsense-remote is now running as a LaunchAgent."
echo "======================================================"
echo ""
echo "IMPORTANT: Grant the following permissions in"
echo "System Settings > Privacy & Security:"
echo ""
echo "  1. Accessibility"
echo "     Add: /usr/local/bin/dualsense-remote"
echo ""
echo "  2. Input Monitoring"
echo "     Add: /usr/local/bin/dualsense-remote"
echo ""
echo "After granting permissions, the agent will restart"
echo "automatically (KeepAlive is on). Or restart manually:"
echo ""
echo "  launchctl kickstart -k ${GUI_UID}/${LABEL}"
echo ""
echo "Logs: ${LOGS_DIR}/dualsense-remote.log"
echo ""
