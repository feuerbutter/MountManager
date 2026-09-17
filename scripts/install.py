#!/usr/bin/env python3
"""Install for the current user without importing mounts or SSH settings."""
import datetime
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
root = Path(__file__).resolve().parents[1]
home = Path.home()
app = home / 'Applications/MountManager.app'
state = home / 'Library/Application Support/MountManager'
logs = home / 'Library/Logs/MountManager'
agent = home / 'Library/LaunchAgents/io.github.mountmanager.plist'
label = f'gui/{os.getuid()}/io.github.mountmanager'
def run(*args):
    subprocess.run(args, check=True)
active = subprocess.run(['/usr/bin/pgrep', '-f', str(app / 'Contents/MacOS/MountManager')], capture_output=True)
if active.returncode == 0:
    raise SystemExit('Quit MountManager before reinstalling. Existing mounts and settings stay in place.')
run('/bin/zsh', str(root / 'scripts/build-app.sh'))
run(str(root / '.build/release/CoreChecks'))
for directory in (app.parent, state, logs, agent.parent):
    directory.mkdir(parents=True, exist_ok=True)
# Existing configuration is retained. First launch has no mounts.
if app.exists() or agent.exists():
    archive = state / 'discarded' / ('install-' + datetime.datetime.now().strftime('%Y%m%dT%H%M%S') + '-' + str(os.getpid()))
    archive.mkdir(parents=True)
    subprocess.run(['/bin/launchctl', 'bootout', label], capture_output=True)
    if app.exists():
        shutil.move(str(app), str(archive / 'MountManager.app.retained'))
    if agent.exists():
        shutil.move(str(agent), str(archive / agent.name))
    print(f'Previous installation retained at {archive}')
shutil.copytree(root / '.build/MountManager.app', app)
plist = dict(Label='io.github.mountmanager', ProgramArguments=[str(app / 'Contents/MacOS/MountManager'), '--agent'], RunAtLoad=True, KeepAlive={'SuccessfulExit': False}, LimitLoadToSessionType='Aqua', ProcessType='Interactive', ThrottleInterval=10, AbandonProcessGroup=True, EnvironmentVariables={'PATH': '/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin'}, StandardOutPath=str(logs / 'agent.log'), StandardErrorPath=str(logs / 'agent-error.log'))
agent.write_bytes(plistlib.dumps(plist))
run('/usr/bin/plutil', '-lint', str(agent))
run('/bin/launchctl', 'enable', label)
run('/bin/launchctl', 'bootstrap', f'gui/{os.getuid()}', str(agent))
run('/usr/bin/open', str(app))
print(f'Installed {app}. Use Add Mount to configure your own SSH host and folders.')
