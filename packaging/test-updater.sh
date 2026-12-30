#!/bin/sh
# Runs only on a disposable hosted Mac: installs a test build the way the old
# package did, then really runs the admin-level updater as root, which also
# takes the old package's files away. Every difference from a release
# is a build-time rewrite of the source (see update-feed.js): the test key, a
# loopback feed, a 30 s timer, the older Apple container pin in the first build,
# and ad-hoc signature requirements, because no signing identity exists here.
#
# `release` rewrites nothing: the public release before <tag>, as published and
# signed, is installed as a donor would and given the admin step, and its updater
# is told to move to <tag>. Without a tag the newest public release is the
# candidate. A signed build's pins cannot be broken, so only the test builds
# prove a rollback.
#   test-updater.sh                the test builds (refused outside GitHub Actions)
#   test-updater.sh build          only build the test releases and packages; no root
#   test-updater.sh release [tag]  public releases (refused outside GitHub Actions)
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
mode=${1:-run}
case "$mode" in run | build | release) ;; *) echo 'usage: test-updater.sh [build|release [tag]]' >&2; exit 2 ;; esac
if [ "$mode" != build ] && [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo 'This installs software as root; it runs only on a hosted runner.' >&2
  exit 2
fi
[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo 'an Apple silicon Mac is required' >&2; exit 2; }
. "$root/packaging/pins.env"
pinned=$APPLE_CONTAINER_VERSION older=$APPLE_CONTAINER_PREVIOUS_VERSION
broken=$(echo "$pinned" | awk -F. '{ printf "%d.%d.%d", $1, $2, $3 + 1 }')
feed=http://127.0.0.1:47831
downloads=$feed/releases/download
work=$(mktemp -d)
chmod 755 "$work"
releases=$work/releases
package=$work/package
log=$work/syncs.log
bin="$HOME/.local/share/good-runner/bin"
current="$HOME/.local/share/good-runner/app/current"
state_dir="$HOME/.local/state/good-runner"
agent_plist="$HOME/Library/LaunchAgents/dev.goodrunner.agent.plist"
support='/Library/Application Support/Good Runner'
folder="$support/updater"
status="$folder/status.json"
program=/Library/PrivilegedHelperTools/dev.goodrunner.updater
plist=/Library/LaunchDaemons/dev.goodrunner.updater.plist
marker=/private/tmp/good-runner-broken-ran
uid=$(id -u)
mkdir -p "$releases/latest" "$releases/broken" "$package"
cd "$root"

feed_pid=
diagnose() {
  echo '--- status.json'; cat "$status"; echo
  echo '--- selected'; cat "$folder/selected"
  echo '--- config.json'; sudo cat "$folder/config.json"; echo
  echo '--- updater.log'; sudo tail -60 "$folder/updater.log"
  echo '--- launchd'; launchctl print system/dev.goodrunner.updater
  echo '--- agent'; tail -40 "$state_dir/agent.out" "$state_dir/agent.err"
  echo '--- install.log'; sudo grep -iE 'installer|container|good.?runner' /var/log/install.log | tail -60
  echo '--- last syncs'; tail -5 "$log"
}
finish() {
  code=$?
  if [ "$code" -ne 0 ]; then diagnose >&2 || :; fi
  if [ "$mode" = release ]; then unblock_releases || :; fi
  kill ${feed_pid:+"$feed_pid"} 2>/dev/null || :
}

fail() { echo "$*" >&2; exit 1; }
same() { [ "$2" = "$3" ] || fail "$1: expected $2, got $3"; }
absent() { [ ! -e "$1" ] || fail "still there: $1"; }
await() { # seconds description command...
  deadline=$(($(date +%s) + $1)) what=$2
  shift 2
  until "$@"; do
    [ "$(date +%s)" -lt "$deadline" ] || fail "timed out: $what"
    sleep 2
  done
}
# The next run rewrites status.json, so every check of one state reads one copy.
snapshot=
look() { snapshot=$(cat "$status" 2>/dev/null) || snapshot=; }
field() { printf '%s' "$snapshot" | jq -r ".$1" 2>/dev/null || :; }
receipt() { pkgutil --pkg-info "$1" 2>/dev/null | awk '$1 == "version:" { print $2 }'; }
apple() { receipt com.apple.container-installer; }
cli_says() { /usr/local/bin/container --version | grep -qF "container CLI version $1"; }
# The installed version is in the sync log once the agent runs.
synced() { node packaging/update-feed.js wait "$log" "$1" "$2"; }
is_current() { [ "$(cat "$current" 2>/dev/null)" = "$1" ]; }
loaded() { launchctl print "$1" >/dev/null 2>&1; }
unloaded() { ! loaded "$1"; }
# The copy says <state> for container moving from <from> to <to>.
says() { # state from to
  [ "$(field state)" = "$1" ] && [ "$(field component)" = container ] && [ "$(field from)" = "$2" ] && [ "$(field to)" = "$3" ]
}
waits() { look; says waiting "$1" "$2"; }
settled() { # state
  look
  [ "$(field state)" != failed ] || [ "$1" = failed ] || fail "the updater reported: $(field error)"
  [ "$(field state)" = "$1" ]
}
# A Mac with no Apple container, and /usr/local as macOS ships it: the hosted
# image hands parts of it to the runner account, which the updater refuses.
bare_mac() {
  [ ! -e /usr/local/bin/container ] && [ ! -e /opt/homebrew/bin/container ] || fail 'this image already has Apple container'
  [ -z "$(apple)" ] || fail 'this image already has an Apple container receipt'
  for dir in /usr/local /usr/local/bin /usr/local/libexec; do
    [ -d "$dir" ] || continue
    ls -lde "$dir"
    sudo chown root:wheel "$dir"
    sudo chmod 755 "$dir"
  done
}
container_pkg() { # version sha256
  curl -fsSL --retry 3 -o "$work/container-$1.pkg" "https://github.com/apple/container/releases/download/$1/container-$1-installer-signed.pkg"
  echo "$2  $work/container-$1.pkg" | shasum -a 256 -c -
}
# The admin step says why it will not take a program.
refused() { # admin-step agent
  if said=$(sudo sh "$1" "$uid" "$2" --manage-container 2>&1); then fail "$1 accepted $2"; fi
  echo "$said"
  case "$said" in *'is not the Good Runner agent signed by its publisher'*) ;; *) fail "$1 did not say why it refused $2" ;; esac
}
# The updater has replaced itself with <version>, which holds the container
# update until the agent, stopped by the caller, is back and answers.
held_then_updated() { # version
  await 900 "container $older to $pinned to wait" waits "$older" "$pinned"
  same 'selected updater' "$1" "$(sed -n 1p "$folder/selected")"
  "$folder/good-runner-$1" version | grep -F "good-runner $1 ("
  # The donor can write what is in `ready` and nothing else, and only the right
  # id releases the update.
  echo 'ready 00000000' > "$folder/ready"
  if touch "$folder/donor-file" 2>/dev/null; then fail 'the donor can create files in the updater folder'; fi
  if mv "$folder/ready" "$folder/moved" 2>/dev/null; then fail 'the donor can rename ready'; fi
  sleep 90
  waits "$older" "$pinned" || fail "the update did not wait: $snapshot"
  same 'container while held' "$older" "$(apple)"
  "$program" updater status
  echo "Held: $older stayed while nobody answered."

  launchctl bootstrap "gui/$uid" "$agent_plist"
  await 1800 "the update to $pinned" settled 'done'
  says 'done' "$older" "$pinned" || fail "unexpected status: $snapshot"
  same 'problem after the update' '' "$(field error)"
  same 'receipt' "$pinned" "$(apple)"
  cli_says "$pinned" || fail 'the CLI does not report the pin'
  same 'the agent answer' "ok $(field id)" "$(cat "$folder/ready")"
  echo "Updated Apple container from $older to $pinned."
}
# No daemon, no job and no root-owned file of ours is left.
assert_uninstalled() {
  # launchd's bootout returns before the program has gone.
  await 60 'the updater to unload' unloaded system/dev.goodrunner.updater
  await 60 'the agent to unload' unloaded "gui/$uid/dev.goodrunner.agent"
  await 60 'the menu bar app to unload' unloaded "gui/$uid/dev.goodrunner.app"
  for path in "$program" "$plist" "$support" '/Applications/Good Runner.app' '/Applications/Set up Good Runner.app' '/Applications/Uninstall Good Runner.app' "$HOME/.local/share/good-runner"; do
    absent "$path"
  done
  same 'package receipts' '' "$(pkgutil --pkgs | grep -i goodrunner || :)"
  same 'leftovers' '' "$(sudo find /Library /Applications -iname '*goodrunner*' -o -iname '*good runner*' -o -iname '*good-runner*' 2>/dev/null || :)"
  same 'root-owned files of the donor' '' "$(find "$HOME/.local" "$HOME/Library/LaunchAgents" -user root 2>/dev/null || :)"
  if pgrep -f 'dev\.goodrunner\.updater|Good Runner/updater' >/dev/null; then fail 'an updater is still running'; fi
  # Apple's container is not ours to remove.
  same 'receipt after uninstall' "$pinned" "$(apple)"
}

# A base release left to itself would take the newest release on its first run,
# so GitHub is out of its reach until it is told which one to take.
block_releases() {
  echo '127.0.0.1 github.com # good-runner-proof' | sudo tee -a /etc/hosts >/dev/null
  sudo dscacheutil -flushcache
  if curl -sS --max-time 10 -o /dev/null https://github.com 2>/dev/null; then fail 'GitHub is still reachable'; fi
}
unblock_releases() {
  sudo sed -i '' '/# good-runner-proof$/d' /etc/hosts
  sudo dscacheutil -flushcache
}
updater_idle() { ! launchctl print system/dev.goodrunner.updater 2>/dev/null | grep -q 'state = running'; }
first_run() { # version
  await 300 'the first run' settled current
  await 60 'the first run to end' updater_idle
  "$program" version | grep -F "good-runner $1 ("
}

prove_release() { # tag, "" for the newest public release
  repo=${GITHUB_REPOSITORY:-good-runner-ci/good-runner}
  tag=$1
  [ -n "$tag" ] || tag=$(gh release list --repo "$repo" --exclude-drafts --exclude-pre-releases --json tagName,isLatest --jq '.[] | select(.isLatest).tagName')
  [ -n "$tag" ] || fail 'there is no public release'
  base=$(gh release list --repo "$repo" --exclude-drafts --exclude-pre-releases --json tagName --jq '.[].tagName' | grep -vxF "$tag" | head -n 1)
  [ -n "$base" ] || fail "there is no public release to move to $tag from"
  from=${base#v} to=${tag#v}
  echo "Moving the admin updater of $base to $tag."
  pin_at() { # tag name
    gh api -H 'Accept: application/vnd.github.raw' "repos/$repo/contents/packaging/pins.env?ref=$1" | sed -n "s/^$2=//p"
  }
  base_pin=$(pin_at "$base" APPLE_CONTAINER_VERSION)
  pinned=$(pin_at "$tag" APPLE_CONTAINER_VERSION)
  older=$(pin_at "$tag" APPLE_CONTAINER_PREVIOUS_VERSION)
  container_pkg "$base_pin" "$(pin_at "$base" APPLE_CONTAINER_SHA256)"
  container_pkg "$older" "$(pin_at "$tag" APPLE_CONTAINER_PREVIOUS_SHA256)"
  gh release download "$tag" --repo "$repo" -D "$work/candidate" -p good-runner-macos-arm64 -p gr-engine-macos-arm64
  chmod 755 "$work/candidate/good-runner-macos-arm64" "$work/candidate/gr-engine-macos-arm64"

  bare_mac
  node packaging/update-feed.js serve 47831 "$log" "$work/offer.json" &
  feed_pid=$!
  trap finish EXIT
  node packaging/loopback-state.js "$state_dir/state.json" "$feed"
  if gh release view "$base" --repo "$repo" --json assets --jq '.assets[].name' | grep -qx good-runner-macos.dmg; then
    gh release download "$base" --repo "$repo" -p good-runner-macos.dmg -O "$work/base.dmg"
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/image" "$work/base.dmg"
    ditto "$work/image/Good Runner.app" '/Applications/Good Runner.app'
    hdiutil detach -quiet "$work/image"
    '/Applications/Good Runner.app/Contents/MacOS/good-runner-app' install --no-admin
  else
    gh release download "$base" --repo "$repo" -p good-runner-macos.pkg -O "$work/base.pkg"
    sudo installer -pkg "$work/base.pkg" -target /
  fi
  synced "$from" 600
  await 600 "the donor app $from" is_current "$from"
  [ "$(apple)" = "$base_pin" ] || sudo installer -pkg "$work/container-$base_pin.pkg" -target /
  same 'container installed' "$base_pin" "$(apple)"

  # Real signatures: the admin step refuses the publisher's engine and takes
  # its agent.
  refused packaging/macos/admin-step.sh "$bin/gr-engine"
  absent "$program"
  absent "$plist"
  block_releases
  sudo sh packaging/macos/admin-step.sh "$uid" "$bin/good-runner" --manage-container
  loaded system/dev.goodrunner.updater || fail 'launchd did not take the updater'
  first_run "$from"
  absent "$folder/selected"

  # Nobody answers the updater, and the container it manages is put back to the
  # version before the candidate's pin.
  launchctl bootout "gui/$uid/dev.goodrunner.agent"
  await 60 'the agent to stop' unloaded "gui/$uid/dev.goodrunner.agent"
  /usr/local/bin/container system stop || :
  sudo /usr/local/bin/uninstall-container.sh -k
  sudo installer -pkg "$work/container-$older.pkg" -target /
  same 'container put back' "$older" "$(apple)"

  unblock_releases
  sudo "$program" updater run --release "$tag"
  same 'selected updater' "$to" "$(sed -n 1p "$folder/selected")"
  # The next hourly run, now.
  sudo launchctl kickstart system/dev.goodrunner.updater
  held_then_updated "$to"
  await 60 'the run to end' updater_idle

  # The candidate's own admin step, with its real signatures.
  refused packaging/macos/admin-step.sh "$work/candidate/gr-engine-macos-arm64"
  "$program" version | grep -F "good-runner $from ("
  sudo sh packaging/macos/admin-step.sh "$uid" "$work/candidate/good-runner-macos-arm64" --manage-container
  first_run "$to"

  GOOD_RUNNER_CONFIRMED=yes sh packaging/macos/uninstall
  assert_uninstalled
  echo "The admin updater of $base moved to $tag, waited for the agent, updated and uninstalled on this Mac."
}

if [ "$mode" = release ]; then
  prove_release "${2:-}"
  exit 0
fi

line() { node packaging/update-feed.js line "$@"; }
# A copy of this tree stamped <version>, in $work/src-<version>.
tree() { # version
  mkdir -p "$work/src-$1"
  tar -C "$root" --exclude=./.git -cf - . | tar -C "$work/src-$1" -xf -
  node packaging/update-feed.js stamp "$work/src-$1" "$1" "$downloads"
}
# Both places a release records Apple container's pin.
pin() { # source-tree name value
  line "$1/packaging/pins.env" "$2=" "$2=$3"
  line "$1/agent/pins.iyi" "pub $2 " "pub $2 = \"$3\""
}
build_agent() { # version
  mkdir -p "$releases/v$1"
  (cd "$work/src-$1" && iyi build cmd/good_runner/main.iyi -o "$releases/v$1/good-runner-macos-arm64" --no-color)
}
sign_release() { node packaging/update-feed.js sign "$releases/v$1" "$1" "$downloads"; }

# What the old package left on a Mac, which the admin step takes away: its
# payload, its two apps, its copy of Good Runner and its receipt.
old_app() { # name id
  app="$old/Applications/$1.app/Contents"
  mkdir -p "$app/MacOS"
  install -m 755 packaging/macos/uninstall "$app/MacOS/run"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleExecutable</key><string>run</string><key>CFBundleIdentifier</key><string>dev.goodrunner.%s</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>\n' "$2" > "$app/Info.plist"
}
old_package() { # out.pkg
  old="$work/old"
  payload="$old$support"
  mkdir -p "$payload" "$old/Applications"
  for file in good-runner gr-engine; do install -m 755 "$package/$file" "$payload/$file"; done
  for file in images.manifest images.manifest.sig; do install -m 644 "$package/$file" "$payload/$file"; done
  install -m 755 packaging/install.sh "$payload/install.sh"
  install -m 644 "$work/src-0.0.101/packaging/pins.env" "$payload/pins.env"
  tar -xzf "$package/gr-app-macos-arm64.tar.gz" -C "$old/Applications"
  old_app 'Set up Good Runner' setup
  old_app 'Uninstall Good Runner' uninstall
  # App bundles must stay where they are put, not follow a copy found elsewhere.
  pkgbuild --analyze --root "$old" "$work/components.plist" >/dev/null
  for index in 0 1 2; do plutil -replace "$index.BundleIsRelocatable" -bool NO "$work/components.plist"; done
  pkgbuild --root "$old" --component-plist "$work/components.plist" --identifier dev.goodrunner.agent --version 0.0.101 --install-location / "$1" >/dev/null
}

# 0.0.101 pins the older container, installed below. The updater it installs
# runs from launchd every 30 s and accepts an ad-hoc signed app.
tree 0.0.101
src=$work/src-0.0.101
pin "$src" APPLE_CONTAINER_VERSION "$older"
pin "$src" APPLE_CONTAINER_SHA256 "$APPLE_CONTAINER_PREVIOUS_SHA256"
line "$src/agent/updater.iyi" '<key>StartInterval</key>' '<key>StartInterval</key><integer>30</integer>'
line "$src/agent/updater_macos.iyi" 'private APP_REQUIREMENT ' 'private APP_REQUIREMENT = "identifier \"dev.goodrunner.app\""'
build_agent 0.0.101
codesign --force --sign - -i good-runner-macos-arm64 "$releases/v0.0.101/good-runner-macos-arm64"
(cd "$src" && iyi build --release cmd/good_runner_app/main.iyi -o "$work/app-program" --no-color)
(cd "$src" && iyi build cmd/gr_engine/main.iyi -o "$package/gr-engine" --no-color)
"$src/packaging/macos/build-app.sh" 0.0.101 "$work/app-program" "$releases/v0.0.101/gr-app-macos-arm64.tar.gz"
sign_release 0.0.101
install -m 755 "$releases/v0.0.101/good-runner-macos-arm64" "$package/good-runner"
install -m 755 "$work/app-program" "$package/good-runner-app"
cp "$releases/v0.0.101/images.manifest" "$releases/v0.0.101/images.manifest.sig" "$releases/v0.0.101/gr-app-macos-arm64.tar.gz" "$package/"
old_package "$work/base.pkg"

# 0.0.102 is this tree as it is: the current pin.
tree 0.0.102
build_agent 0.0.102
sign_release 0.0.102

# 0.0.103 pins a container package whose install always fails.
mkdir -p "$work/scripts"
printf '#!/bin/sh\necho ran >> %s\nexit 1\n' "$marker" > "$work/scripts/postinstall"
chmod 755 "$work/scripts/postinstall"
pkgbuild --nopayload --scripts "$work/scripts" --identifier com.apple.container-installer --version "$broken" "$releases/broken/container.pkg" >/dev/null
tree 0.0.103
src=$work/src-0.0.103
pin "$src" APPLE_CONTAINER_VERSION "$broken"
pin "$src" APPLE_CONTAINER_SHA256 "$(shasum -a 256 "$releases/broken/container.pkg" | awk '{ print $1 }')"
pin "$src" APPLE_CONTAINER_PREVIOUS_VERSION "$pinned"
pin "$src" APPLE_CONTAINER_PREVIOUS_SHA256 "$APPLE_CONTAINER_SHA256"
line "$src/agent/updater.iyi" 'apple_container_release(APPLE_CONTAINER_VERSION,' "Pin.new(\"$downloads/broken/container.pkg\", APPLE_CONTAINER_SHA256)"
build_agent 0.0.103
sign_release 0.0.103

# The admin step as the app runs it, with the one line that needs Apple's
# signing replaced.
cp packaging/macos/admin-step.sh "$work/admin-step-test.sh"
line "$work/admin-step-test.sh" 'codesign --verify ' "codesign --verify --strict -R='identifier \"good-runner-macos-arm64\"' \"\$work/good-runner\" || {"
sh -n "$work/admin-step-test.sh"
codesign --verify --strict -R='identifier "good-runner-macos-arm64"' "$package/good-runner"
if codesign --verify --strict -R='identifier "good-runner-macos-arm64" and anchor apple generic' "$package/good-runner" 2>/dev/null; then
  echo 'an ad-hoc signature passed an Apple requirement' >&2
  exit 1
fi
if [ "$mode" = build ]; then
  echo "Built test releases 0.0.101 to 0.0.103 and their packages in $work."
  exit 0
fi

node packaging/update-feed.js serve 47831 "$log" "$work/offer.json" "$releases" &
feed_pid=$!
trap finish EXIT

offer() {
  cp "$releases/v$1/releases.json" "$releases/latest/releases.json.tmp"
  mv "$releases/latest/releases.json.tmp" "$releases/latest/releases.json"
}

sudo rm -f "$marker"
bare_mac

offer 0.0.101
node packaging/loopback-state.js "$state_dir/state.json" "$feed"
container_pkg "$older" "$APPLE_CONTAINER_PREVIOUS_SHA256"
sudo installer -pkg "$work/container-$older.pkg" -target /
same 'container installed' "$older" "$(apple)"
sudo installer -pkg "$work/base.pkg" -target /
# The old package then ran this for the donor.
GOOD_RUNNER_PACKAGE=1 "$support/install.sh"
synced 0.0.101 600
await 600 'the donor app 0.0.101' is_current 0.0.101

# The real admin step refuses a program its publisher did not sign, and the
# rewritten one still refuses a program that is not the agent.
refused packaging/macos/admin-step.sh "$bin/good-runner"
refused "$work/admin-step-test.sh" "$bin/gr-engine"
absent "$program"
absent "$plist"

# The agent is stopped, so the update that comes has nobody to answer it.
launchctl bootout "gui/$uid/dev.goodrunner.agent"
await 60 'the agent to stop' unloaded "gui/$uid/dev.goodrunner.agent"
sudo sh "$work/admin-step-test.sh" "$uid" "$bin/good-runner" --manage-container
loaded system/dev.goodrunner.updater || fail 'launchd did not take the updater'
same 'owner of the updater' 0 "$(stat -f %u "$program")"
same 'owner of its job' 0 "$(stat -f %u "$plist")"
same 'recorded donor' "$uid" "$(sudo jq -r .donor "$folder/config.json")"
# The old package is migrated: no root payload, setup app or receipt; the app is
# the donor's.
same 'package receipt' '' "$(receipt dev.goodrunner.agent)"
absent "$support/good-runner"
absent "$support/install.sh"
absent '/Applications/Set up Good Runner.app'
same 'owner of the app' "$uid" "$(stat -f %u '/Applications/Good Runner.app')"
await 300 'the first run' settled current
same 'container after the first run' "$older" "$(apple)"

# A newer release: the updater replaces itself on its own timer, then holds the
# container update until the agent answers.
offer 0.0.102
held_then_updated 0.0.102

# A release whose package cannot install: the previous one comes back, and the
# broken one is not tried again.
offer 0.0.103
await 900 "the broken $broken to fail" settled failed
says failed "$pinned" "$broken" || fail "unexpected status: $snapshot"
case "$(field error)" in *'the previous version was restored'*) ;; *) fail "not restored: $(field error)" ;; esac
same 'receipt after a rollback' "$pinned" "$(apple)"
cli_says "$pinned" || fail 'the CLI does not report the pin after the rollback'
same 'broken installs' 1 "$(wc -l < "$marker" | tr -d ' ')"
first=$(field at)
sleep 100
look
says failed "$pinned" "$broken" || fail "unexpected status: $snapshot"
[ "$(field at)" -gt "$first" ] || fail 'the updater did not run again, so nothing proves the broken version is left alone'
same 'broken installs after more runs' 1 "$(wc -l < "$marker" | tr -d ' ')"
same 'selected updater after more runs' 0.0.103 "$(sed -n 1p "$folder/selected")"
echo "A broken $broken rolled back to $pinned and was not retried."

GOOD_RUNNER_CONFIRMED=yes '/Applications/Uninstall Good Runner.app/Contents/MacOS/run'
assert_uninstalled
echo 'The admin updater installs, updates, rolls back and uninstalls on this Mac.'
