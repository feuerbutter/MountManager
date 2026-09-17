# Contributing

Open an issue describing the expected behavior and a small reproduction. Replace hostnames, usernames, paths and addresses with synthetic examples. Never upload keys, SSH config, local settings or raw logs.

Use Swift 5.9+ on macOS 13+. Run `swift run CoreChecks`, `./scripts/build-app.sh`, and `git diff --check` before submitting a pull request. GitHub Actions repeats the core checks and release build on macOS. Core checks need no SSH server and do not mount or unmount filesystems.

Keep changes focused. Tests should cover connection intent, configuration persistence, proxy process scoping, retry decisions and demonstrated failures. For changes to actual mounting, test with a disposable remote folder and document the OS, macFUSE/SSHFS versions and observed result after redacting personal details. Automated core checks do not establish live filesystem behavior.

Update README usage and limitations when behavior changes. Never make a destructive recovery policy broader merely to make a flaky mount appear healthy.
