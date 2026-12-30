#!/bin/sh
# Runs only on a disposable hosted Mac: builds the disk image, moves the app to
# Applications as its first screen does, installs without a window and without
# the password step, checks the agent is running and nothing is root's, then
# removes it from the app. The state file points at loopback, so CI never asks
# the live site for a code.
set -eu
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'This installs into this account; it runs only on a hosted runner.' >&2; exit 2; }
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
cd "$root"
mkdir -p "$work/release"
iyi build cmd/good_runner/main.iyi -o "$work/release/good-runner" --no-color
iyi build --release cmd/good_runner_app/main.iyi -o "$work/release/good-runner-app" --no-color
iyi build cmd/gr_engine/main.iyi -o "$work/release/gr-engine" --no-color
node packaging/test-manifest.js "$work/release"
version=$("$work/release/good-runner" version | awk '{ print $2 }')
node packaging/loopback-state.js "$HOME/.local/state/good-runner/state.json"
dmg="$work/good-runner.dmg"
packaging/macos/build-dmg.sh "$version" "$work/release" "$dmg"

app='/Applications/Good Runner.app'
program="$app/Contents/MacOS/good-runner-app"
# Where a double-click mounts it.
image='/Volumes/Good Runner'
uid=$(id -u)
fail() { echo "$*" >&2; exit 1; }
same() { [ "$2" = "$3" ] || fail "$1: expected $2, got $3"; }
absent() { [ ! -e "$1" ] || fail "still there: $1"; }
running() { launchctl print "gui/$uid/$1" 2>/dev/null | grep -q 'state = running'; }
await() { # seconds description command...
  deadline=$(($(date +%s) + $1)) what=$2
  shift 2
  until "$@"; do
    [ "$(date +%s)" -lt "$deadline" ] || fail "timed out: $what"
    sleep 2
  done
}

absent "$image"
hdiutil attach -quiet -nobrowse -readonly "$dmg"
# A drive of the donor's, for job data the removal must take with it.
drive='/Volumes/GR Uninstall'
trap 'hdiutil detach -quiet "$image" 2>/dev/null || :; hdiutil detach -quiet "$drive" 2>/dev/null || :' EXIT
[ -L "$image/Applications" ] || fail 'the image has no Applications shortcut'
mounted="$image/Good Runner.app/Contents/MacOS/good-runner-app"
same 'where the image copy says it is' disk-image "$("$mounted" place)"
absent "$app"
"$mounted" move
test -x "$program" || fail 'the app was not moved to Applications'
codesign --verify --strict "$app"
# The moved copy opens by itself, on the first-run screen.
await 60 'the moved app to open' pgrep -f "^$program" >/dev/null
pkill -f "^$program"
same 'where the moved copy says it is' installed "$("$program" place)"
hdiutil detach -quiet "$image"

"$program" install --no-admin
same 'agent version' "$version" "$("$HOME/.local/share/good-runner/bin/good-runner" version | awk '{ print $2 }')"
await 60 'the agent' running dev.goodrunner.agent
await 60 'the menu bar icon' running dev.goodrunner.app
same 'published app' "$version" "$(cat "$HOME/.local/share/good-runner/app/current")"
test -x "$HOME/.local/share/good-runner/app/$version/Good Runner.app/Contents/MacOS/good-runner-app"
"$HOME/.local/share/good-runner/bin/node/node" --version
"$program" status

consent="$HOME/.local/state/good-runner/bare-metal"
# Again over the running agent, as an upgrade does, turning a choice on then off.
"$program" install --no-admin --bare-metal
same 'consent after choosing it' on "$(cat "$consent")"
"$program" install --no-admin
same 'consent after leaving it off' off "$(cat "$consent")"
await 60 'the agent after installing again' running dev.goodrunner.agent

packaging/test-quit.sh "$program"

# Skipping the password step leaves nothing that belongs to root.
same 'files of root in the account' '' "$(find "$HOME/.local/share/good-runner" "$HOME/.local/state/good-runner" "$HOME/Library/LaunchAgents/dev.goodrunner.agent.plist" "$HOME/Library/LaunchAgents/dev.goodrunner.app.plist" "$app" -user root)"
absent /Library/PrivilegedHelperTools/dev.goodrunner.updater
absent /Library/LaunchDaemons/dev.goodrunner.updater.plist
absent '/Library/Application Support/Good Runner'
same 'package receipts' '' "$(pkgutil --pkgs | grep -i goodrunner || :)"

# Job data on a drive, as the agent leaves it once moved there, and a drive that
# was being moved from and is now away. The move itself is test-storage-macos.sh's.
absent "$drive"
hdiutil create -quiet -size 200m -type SPARSE -fs APFS -volname 'GR Uninstall' "$work/drive"
hdiutil attach -quiet -nobrowse "$work/drive.sparseimage"
kept="$drive/jobs/good-runner"
id=0123456789abcdef0123456789abcdef
mkdir -p "$kept/vz/base/k1"
echo 'a macOS image' >"$kept/vz/base/k1/disk.img"
printf '{"id":"%s"}' "$id" >"$kept/storage-id.json"
echo 'the donor keeps this' >"$drive/jobs/neighbour.txt"
away='/Volumes/GR Gone/good-runner'
printf '{"version":1,"path":"%s","id":"%s","previous":{"path":"%s","id":"%s"},"rebuild_macos":false,"macos_base":true}' \
  "$kept" "$id" "$away" "$id" >"$HOME/.local/state/good-runner/storage.json"

# Removing it must not ask for a password either.
mkdir -p "$work/no-sudo"
printf '#!/bin/sh\necho "sudo was asked for" >&2\nexit 1\n' > "$work/no-sudo/sudo"
chmod 755 "$work/no-sudo/sudo"
PATH="$work/no-sudo:$PATH" GOOD_RUNNER_CONFIRMED=yes "$program" uninstall >"$work/removed" 2>&1 ||
  { cat "$work/removed" >&2; fail 'uninstall failed'; }
cat "$work/removed"
grep -qxF "Removed job data from $kept" "$work/removed" || fail 'the job data was not reported as removed'
grep -qxF "The drive is away, so job data is left in $away" "$work/removed" || fail 'the folder left behind was not named'
absent "$kept"
same 'the donor file on the drive' 'the donor keeps this' "$(cat "$drive/jobs/neighbour.txt")"
# Nothing of ours still holds the drive: a plain eject, never forced. macOS's own
# indexer may look at a new volume for a moment, so it is asked again.
ejected() { hdiutil detach "$drive" >/dev/null 2>&1; }
tries=0
until ejected; do
  tries=$((tries + 1))
  [ "$tries" -lt 30 ] || { lsof +f -- "$drive" >&2 || :; fail "the drive would not eject"; }
  sleep 1
done
for label in dev.goodrunner.agent dev.goodrunner.app; do
  if launchctl print "gui/$uid/$label" >/dev/null 2>&1; then fail "$label is still loaded"; fi
done
absent "$app"
absent "$HOME/.local/share/good-runner"
absent "$HOME/Library/LaunchAgents/dev.goodrunner.agent.plist"
absent "$HOME/Library/LaunchAgents/dev.goodrunner.app.plist"
echo 'The disk image installs, runs and removes without an administrator.'
