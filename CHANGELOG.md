# Changelog

## Unreleased

- Choose an empty local folder, see inline checks and review the remote and local paths before saving a mount. New entries stay disconnected until you choose Connect.

## 1.0.0

- Initial portable MountManager source release with independent SSHFS mount controls and persistent recovery intent.
- Empty first launch and user-configured hosts and folders; existing OpenSSH routes are preserved.
- Local-only installer, recoverable uninstall, macOS build checks and contribution guidance.
- Explicit disconnected-device diagnostics when an SSH socket survives failed filesystem access.
