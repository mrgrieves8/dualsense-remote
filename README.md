# dualsense-remote

Use a PS5 DualSense controller as a productivity remote on macOS. The right stick moves the mouse cursor, shoulder buttons navigate browser tabs, face buttons switch apps or send Escape, and the cross/mic buttons act as push-to-talk (spacebar) when a terminal is the frontmost app. Everything runs as a background LaunchAgent and starts automatically at login.

## Requirements

- macOS 13 Ventura or later
- Swift command-line tools (`xcode-select --install`)
- PS5 DualSense controller (connected via USB or Bluetooth)

## Button Map

| Button | Action |
|---|---|
| Right stick | Mouse cursor |
| R2 | Left click |
| L2 | Right click |
| R1 | Next tab (Chrome) |
| L1 | Previous tab (Chrome) |
| Triangle | Next app (Cmd+Tab) |
| Square | Previous app (Cmd+Shift+Tab) |
| Cross / X | Push-to-talk (spacebar, terminal only) |
| Mic button | Push-to-talk (secondary) |
| Circle | Escape |
| Dpad ↑ / ↓ | Scroll up / down |
| Left stick | Arrow keys |

## Build & Install

```sh
# One-time setup: build, install, and load the LaunchAgent
bash scripts/install-launchagent.sh
```

The script will:
1. Build the release binary (`swift build -c release`)
2. Install it to `/usr/local/bin/dualsense-remote` (requires `sudo`)
3. Ad-hoc sign the binary (preserves TCC grants — see below)
4. Copy the plist to `~/Library/LaunchAgents/`
5. Load and start the LaunchAgent

Re-run the script any time you rebuild to update the running binary.

## Permissions

The binary needs two TCC grants. Open **System Settings > Privacy & Security** and add `/usr/local/bin/dualsense-remote` to both:

1. **Accessibility** — required to post synthetic key/mouse events
2. **Input Monitoring** — required to read HID input from the controller

After granting permissions, the LaunchAgent restarts automatically (KeepAlive is enabled). If it does not, restart it manually:

```sh
launchctl kickstart -k gui/$(id -u)/com.amitellenbogen.dualsense-remote
```

## TCC Gotcha: Rebuilding Invalidates Permission Grants

macOS ties TCC grants to the file's code signature and inode. A plain `cp` or `swift build` into the same path changes the inode, which silently revokes the grants and leaves the daemon unable to post events or read HID input.

The install script works around this by running `codesign --force --sign -` after every install. Ad-hoc signing re-establishes a stable identity so existing grants remain valid. **Always use `scripts/install-launchagent.sh` instead of copying the binary manually.**

If you do end up with revoked grants, reset them and re-grant in System Settings:

```sh
tccutil reset Accessibility com.amitellenbogen.dualsense-remote
tccutil reset ListenEvent com.amitellenbogen.dualsense-remote
```

## Customizing Push-to-Talk Terminals

Push-to-talk (Cross / Mic button → spacebar) only fires when the frontmost app is in the PTT allowlist. The default list includes Terminal, iTerm2, Alacritty, and Kitty.

To add an app, put its bundle identifier on its own line in:

```
~/.config/dualsense-remote/ptt-allowlist.txt
```

Example:

```
com.github.wez.wezterm
com.googlecode.iterm2
```

The file is read on startup; restart the agent after editing.

## Logs

```sh
tail -f ~/Library/Logs/dualsense-remote.log
```

## Smoke Test

To verify the controller is detected without loading the full agent:

```sh
swift run dualsense-remote --probe
```

## Stopping / Unloading

```sh
launchctl bootout gui/$(id -u)/com.amitellenbogen.dualsense-remote
```

To prevent it from starting at login, also remove the plist:

```sh
rm ~/Library/LaunchAgents/com.amitellenbogen.dualsense-remote.plist
```
