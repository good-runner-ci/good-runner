#!/bin/sh
# Runs only on a disposable hosted Mac: installs the package as a double-click
# would, checks the agent is running, then removes it with the uninstaller.
# The state file points at loopback, so CI never asks the live site for a code.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
cd "$root"
mkdir -p "$work/release"
iyi build cmd/good_runner/main.iyi -o "$work/release/good-runner" --no-color
iyi build --release cmd/good_runner_app/main.iyi -o "$work/release/good-runner-app" --no-color
iyi build cmd/gr_engine/main.iyi -o "$work/release/gr-engine" --no-color
node packaging/test-manifest.js "$work/release"
node packaging/loopback-state.js "$HOME/.local/state/good-runner/state.json"
packaging/macos/build-pkg.sh 0.0.0 "$work/release" "$work/good-runner.pkg"
sudo installer -pkg "$work/good-runner.pkg" -target / || {
  # The installer's own output doesn't say what a script printed; its log does.
  sudo grep -iE 'postinstall|good.?runner|install\.sh|error' /var/log/install.log | tail -60
  exit 1
}

# Again, over the running agent: an upgrade is how most people will meet it.
sudo installer -pkg "$work/good-runner.pkg" -target / || {
  sudo grep -iE 'postinstall|good.?runner|install\.sh|error' /var/log/install.log | tail -60
  exit 1
}

test -x /usr/local/bin/container
test -d '/Applications/Set up Good Runner.app'
test -x "$HOME/.local/share/good-runner/bin/node/node"
"$HOME/.local/share/good-runner/bin/node/node" --version
sleep 5
launchctl print "gui/$(id -u)/dev.goodrunner.agent" | grep -F 'state = running'
grep -F 'already connected' "$HOME/.local/state/good-runner/setup.log"
launchctl print "gui/$(id -u)/dev.goodrunner.app" | grep -F 'state = running'
'/Applications/Good Runner.app/Contents/MacOS/good-runner-app' status
codesign --verify --strict '/Applications/Good Runner.app'

GOOD_RUNNER_CONFIRMED=yes '/Applications/Uninstall Good Runner.app/Contents/MacOS/run'
if launchctl print "gui/$(id -u)/dev.goodrunner.agent" >/dev/null 2>&1; then echo 'The agent is still loaded' >&2; exit 1; fi
test ! -e "$HOME/.local/share/good-runner"
test ! -e '/Library/Application Support/Good Runner'
test ! -e '/Applications/Set up Good Runner.app'
test ! -e '/Applications/Good Runner.app'
if launchctl print "gui/$(id -u)/dev.goodrunner.app" >/dev/null 2>&1; then echo 'The menu bar app is still loaded' >&2; exit 1; fi
echo 'macOS package installs, runs and removes cleanly.'
