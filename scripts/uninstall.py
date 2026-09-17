#!/usr/bin/env python3
"""Stop the controller and archive its installation; leave mounts connected."""
import datetime
import os
from pathlib import Path
import shutil
import subprocess
home = Path.home()
subprocess.run(['/bin/launchctl', 'bootout', f'gui/{os.getuid()}/io.github.mountmanager'], capture_output=True)
archive = home / 'Library/Application Support/MountManager-discarded' / ('uninstalled-' + datetime.datetime.now().strftime('%Y%m%dT%H%M%S') + '-' + str(os.getpid()))
archive.mkdir(parents=True)
for relative, name in [('Applications/MountManager.app', 'MountManager.app.retained'), ('Library/LaunchAgents/io.github.mountmanager.plist', 'launch-agent.plist'), ('Library/Application Support/MountManager', 'settings'), ('Library/Logs/MountManager', 'logs')]:
    item = home / relative
    if item.exists():
        shutil.move(str(item), str(archive / name))
print(f'Installation archived at {archive}. Existing filesystem mounts remain connected.')
