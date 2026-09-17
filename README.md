# MountManager

A native macOS menu-bar app for connecting remote SSHFS folders and recovering unexpected connection drops. Add multiple mounts, manage each independently, and keep intentional disconnects paused across restarts.

## Features

- Add and edit a display name, SSH alias or `user@host`, remote folder, local mount folder, and read-only access.
- Connect, disconnect, reconnect, and open folders from a compact SwiftUI window.
- Remember each mount's desired connection state. New mounts start disconnected.
- Check every 15 seconds and after wake, with a 90-second reconnect grace and retries at 5, 15, 30, 60, 120, then 300 seconds, evaluated on the check cycle.
- Use existing OpenSSH configuration and keys, including configured proxy routes.
- Keep configuration and diagnostic logs on the Mac. No telemetry, bundled hosts, accounts, passwords, or remote paths.

## Requirements

macOS 13 or newer, Xcode Command Line Tools with Swift 5.9 or newer, and a compatible **macFUSE + SSHFS** installation. Python 3 is needed for the installer. The app locates SSHFS at `/opt/homebrew/bin/sshfs` or `/usr/local/bin/sshfs`.

Install filesystem dependencies using their maintained instructions: [macFUSE](https://macfuse.github.io/) and [SSHFS for macOS](https://github.com/macfuse/sshfs). MountManager does not install kernel extensions or alter system security settings. SMB, NFS and other filesystem protocols are not supported.

Configure SSH yourself and verify SFTP access before adding a mount. Connections use `BatchMode=yes`: the selected host must authenticate without an interactive password or MFA prompt. Confirm the server's host key through SSH first. Keychain/agent and proxy setup remain under your control. Long proxy setup exceeding the connection deadline can still fail and retry.

## Build and install

```sh
git clone https://github.com/feuerbutter/MountManager.git
cd MountManager
swift run CoreChecks
./scripts/build-app.sh
python3 scripts/install.py
```

The installer builds and checks the app, installs it under `~/Applications/MountManager.app`, and registers a per-user login LaunchAgent. Quit an existing MountManager before upgrading. Earlier installations are archived locally. Settings survive upgrades.

On first launch, click **Add Mount**. For example, use your own SSH alias, a remote folder such as `/srv/shared`, and an empty local folder under `~/Mounts/`. Save, then click **Connect**. Every mount needs a separate, non-nested local folder. The app never imports existing mounts or configuration automatically. Avoid configuring a folder already controlled by another mount manager or reconnect script; choose one recovery owner.

For a build-only preview, open `.build/MountManager.app`. No login agent is installed by the build script. Close that preview before installation.

## Everyday controls

**Disconnect** saves the paused choice before attempting a normal unmount. If a folder is busy, it remains mounted and paused; close files or terminals using it, then retry. **Reconnect** asks before a brief interruption and stops if normal unmount is unsafe. Disconnect before editing the host, folders, or access mode. Closing the window leaves recovery running; **Quit** stops the controller until reopened or the next login.

A process-lifetime lock prevents duplicate MountManager recovery loops. Existing remote workloads are not managed by this app.

## Health and recovery limits

Health combines mount registration, the matching SSHFS process, the mount-specific SFTP process and its proxy descendants, and a bounded directory read. A fresh SSH login is not required to keep an established mount. Directory enumeration checks representative access, not complete file integrity or throughput.

An SSH socket can survive after macFUSE starts returning `Device not configured`. MountManager reports that state as unavailable folder access and suggests closing file users and reconnecting. It does not automatically kill surviving transports or force-unmount a live filesystem. A connected socket with a failed read can also reflect permissions or a slow server.

For a proven orphan with **no matching SSHFS or SFTP process**, failed normal unmount may use forced release only when the directory probe returns ENXIO/ENOTCONN and a complete handle inspection finds no writable or unknown descriptors. A retained editor working directory alone is permitted in that narrow case. Old file descriptors may need reopening. If checks are incomplete, recovery stops and reports the error.

## Local files and privacy

- Settings: `~/Library/Application Support/MountManager/mounts.json`
- Logs: `~/Library/Logs/MountManager/`
- LaunchAgent: `~/Library/LaunchAgents/io.github.mountmanager.plist`

Settings and logs can contain hostnames, mount names, paths, and connection errors. They are local diagnostics and should be reviewed and redacted before sharing. Do not attach private keys, SSH config, mount settings, or raw logs to issues. This repository excludes local state, handovers, build products and installation backups. No previous machine-specific Git history is imported.

```sh
.build/release/MountManager --status
python3 scripts/uninstall.py
```

`--status` observes your saved mounts without changing them. Uninstall stops recovery and archives the app, settings and logs; it leaves mounted folders connected. Disconnect through the app first if you also want them unmounted.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md). Source is Swift/SwiftUI with no third-party Swift packages. The MIT license applies. Builds are locally ad-hoc signed; this repository does not provide a notarized release or signed installer.
