#!/bin/sh
# Runs only on a disposable hosted runner: installs one release as a donor
# would, offers the next one over a loopback coordinator, touches nothing, and
# checks the machine moved to it.
#   test-update.sh pr              two builds of this tree with the test key
#   test-update.sh release <tag>   the latest public release, then <tag>
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
mode=${1:?usage: test-update.sh pr|release <tag>}
case "$mode" in
  pr) ;;
  release) tag=${2:?a release tag is required} ;;
  *) echo "unknown mode $mode" >&2; exit 2 ;;
esac
os=$(uname -s)
case "$os-$(uname -m)" in
  Linux-x86_64) platform=linux-x64 deb=amd64 ;;
  Linux-aarch64) platform=linux-arm64 deb=arm64 ;;
  Darwin-arm64) platform=macos-arm64 ;;
  *) echo "no update proof for $os $(uname -m)" >&2; exit 2 ;;
esac
repo=${GITHUB_REPOSITORY:-good-runner-ci/good-runner}
feed=http://127.0.0.1:47831
downloads=$feed/releases/download
bin="$HOME/.local/share/good-runner/bin"
current="$HOME/.local/share/good-runner/app/current"
state_dir="$HOME/.local/state/good-runner"
helper=/usr/local/lib/good-runner/good-runner
work=$(mktemp -d)
chmod 755 "$work"
releases="$work/releases"
offer="$work/offer.json"
log="$work/syncs.log"
mkdir -p "$releases"
cd "$root"

node packaging/update-feed.js serve 47831 "$log" "$offer" "$releases" &
feed_pid=$!
app_pid=
diagnose() {
  echo '--- status.json'; cat "$state_dir/status.json"; echo
  echo '--- last syncs'; tail -5 "$log"
  if [ "$os" = Linux ]; then
    journalctl -u good-runner.service -u good-runner-firecracker.service --no-pager | tail -60
  else
    tail -60 "$state_dir/agent.out" "$state_dir/agent.err"
  fi
}
finish() {
  code=$?
  if [ "$code" -ne 0 ]; then diagnose >&2 || :; fi
  kill "$feed_pid" ${app_pid:+"$app_pid"} 2>/dev/null || :
}
trap finish EXIT

hash_of() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{print $1}'; }
said() { "$bin/good-runner" version | awk '{print $2}'; }
synced() { node packaging/update-feed.js wait "$log" "$1" "$2"; }
same() { [ "$2" = "$3" ] || { echo "$1: expected $2, got $3" >&2; exit 1; }; }
await() { # seconds description command...
  deadline=$(($(date +%s) + $1)) what=$2
  shift 2
  until "$@"; do
    [ "$(date +%s)" -lt "$deadline" ] || { echo "timed out: $what" >&2; exit 1; }
    sleep 2
  done
}
is_current() { [ "$(cat "$current" 2>/dev/null)" = "$1" ]; }
runs_app() { pgrep -f "good-runner/app/$1/.*good-runner-app" >/dev/null; }
helper_is() { [ "$(hash_of "$helper")" = "$1" ]; }
status_says() { grep -qF "$1" "$state_dir/status.json"; }
offer_release() { # release directory
  node packaging/update-feed.js offer "$1/releases.json" "$platform" > "$offer.tmp"
  mv "$offer.tmp" "$offer"
}

# One release as published: a build of this tree stamped <version>.
make_release() { # version [--crash]
  out="$releases/v$1" src="$work/src-$1"
  mkdir -p "$out" "$src"
  tar -C "$root" --exclude=./.git -cf - . | tar -C "$src" -xf -
  node packaging/update-feed.js stamp "$src" "$1" "$downloads" ${2:+"$2"}
  (cd "$src" && iyi build cmd/good_runner/main.iyi -o "$out/good-runner-$platform" --no-color)
  cp "$work/gr-engine" "$out/gr-engine-$platform"
  # Never run here; told apart by hash, so an update that skipped it shows.
  printf '%s' "$1" >> "$out/gr-engine-$platform"
  if [ "${2:-}" != --crash ]; then
    (cd "$src" && iyi build --release cmd/good_runner_app/main.iyi -o "$out/app-program" --no-color)
    if [ "$os" = Darwin ]; then
      packaging/macos/build-app.sh "$1" "$out/app-program" "$out/gr-app-$platform.tar.gz"
    else
      mkdir -p "$work/app-$1"
      install -m 755 "$out/app-program" "$work/app-$1/good-runner-app"
      install -m 644 brand/app-icon.png "$work/app-$1/good-runner.png"
      tar -C "$work/app-$1" -czf "$out/gr-app-$platform.tar.gz" good-runner-app good-runner.png
    fi
  fi
  if [ "$os" = Darwin ]; then
    printf '#!/bin/sh\nexit 1\n' > "$out/gr-vz-macos-arm64"
    printf 'tools %s\n' "$1" > "$out/macos-tools.img"
  fi
  node packaging/update-feed.js sign "$out" "$1" "$downloads"
}

# The base package, and the release it must move to.
if [ "$mode" = pr ]; then
  from=0.0.101 to=0.0.102 complete=1
  iyi build cmd/gr_engine/main.iyi -o "$work/gr-engine" --no-color
  make_release "$from"
  make_release "$to"
  package="$work/package" built="$releases/v$from"
  mkdir -p "$package"
  install -m 755 "$built/good-runner-$platform" "$package/good-runner"
  install -m 755 "$built/app-program" "$package/good-runner-app"
  install -m 755 "$built/gr-engine-$platform" "$package/gr-engine"
  cp "$built/images.manifest" "$built/images.manifest.sig" "$package/"
  if [ "$os" = Darwin ]; then
    cp "$built/gr-app-$platform.tar.gz" "$package/"
    packaging/macos/build-dmg.sh "$from" "$package" "$work/base.dmg"
  else
    packaging/linux/build-deb.sh "$deb" "$from" "$package" "$work/base.deb"
  fi
else
  base=$(gh release list --repo "$repo" --exclude-drafts --exclude-pre-releases --json tagName,isLatest --jq '.[] | select(.isLatest).tagName')
  [ -n "$base" ] && [ "$base" != "$tag" ] || { echo "no earlier public release to update from: '$base'" >&2; exit 1; }
  from=${base#v} to=${tag#v}
  if [ "$os" = Darwin ]; then
    # Releases up to the disk image shipped a package, and their donors have to
    # keep updating.
    if gh release view "$base" --repo "$repo" --json assets --jq '.assets[].name' | grep -qx good-runner-macos.dmg; then
      gh release download "$base" --repo "$repo" -p good-runner-macos.dmg -O "$work/base.dmg"
    else
      gh release download "$base" --repo "$repo" -p good-runner-macos.pkg -O "$work/base.pkg"
    fi
  else
    gh release download "$base" --repo "$repo" -p "good-runner-$platform.deb" -O "$work/base.deb"
  fi
  gh release download "$tag" --repo "$repo" -D "$releases/v$to" \
    -p releases.json -p "good-runner-$platform" -p "gr-engine-$platform" -p images.manifest
  # A base from before the app was a release asset cannot bring its own app or
  # root helper forward.
  complete=0
  if gh release view "$base" --repo "$repo" --json assets --jq '.assets[].name' | grep -qx "gr-app-$platform.tar.gz"; then
    complete=1
  else
    echo "::warning::$base predates unattended app and helper updates; those checks are skipped on $platform"
  fi
fi
candidate="$releases/v$to"

node packaging/loopback-state.js "$state_dir/state.json" "$feed"
if [ -f "$work/base.dmg" ]; then
  # As a donor would: drag the app to Applications, which sets itself up.
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/image" "$work/base.dmg"
  ditto "$work/image/Good Runner.app" '/Applications/Good Runner.app'
  hdiutil detach -quiet "$work/image"
  '/Applications/Good Runner.app/Contents/MacOS/good-runner-app' install --no-admin
elif [ "$os" = Darwin ]; then
  sudo installer -pkg "$work/base.pkg" -target / || {
    sudo grep -iE 'postinstall|good.?runner|install\.sh|error' /var/log/install.log | tail -60
    exit 1
  }
else
  sudo apt-get install -y "$work/base.deb"
  sudo PKEXEC_UID="$(id -u)" /usr/lib/good-runner/install.sh
fi
synced "$from" 600
same 'installed version' "$from" "$(said)"
if [ "$mode" = pr ]; then await 600 "app $from" is_current "$from"; fi
# A desktop session starts the Linux icon; installing on a Mac already started its own.
if [ "$os" = Linux ]; then
  dbus-run-session -- /usr/lib/good-runner/good-runner-app > "$work/app.log" 2>&1 &
  app_pid=$!
fi

# Nothing below this touches the machine.
offer_release "$candidate"
synced "$to" 1800
await 600 "app/current $to" is_current "$to"
if [ "$os" = Darwin ] || [ "$complete" = 1 ]; then await 120 "the running app at $to" runs_app "$to"; fi
if [ "$os" = Linux ]; then
  if [ ! -x "$helper" ]; then
    [ "$platform" != linux-x64 ] || { echo 'the root helper is not installed' >&2; exit 1; }
    echo '::warning::no /dev/kvm: the root helper is not proven on this runner'
  elif [ "$complete" = 1 ]; then
    await 600 "the root helper at $to" helper_is "$(hash_of "$candidate/good-runner-$platform")"
    await 60 'the root helper service' systemctl is-active good-runner-firecracker.service
  fi
fi
sleep 60
node packaging/update-feed.js steady "$log" "$from" "$to"
same 'agent hash' "$(hash_of "$candidate/good-runner-$platform")" "$(hash_of "$bin/good-runner")"
same 'engine hash' "$(hash_of "$candidate/gr-engine-$platform")" "$(hash_of "$bin/gr-engine")"
same 'manifest hash' "$(hash_of "$candidate/images.manifest")" "$(hash_of "$bin/images.manifest")"
same 'running agents' 1 "$(pgrep -f 'good-runner run --state' | wc -l | tr -d ' ')"
echo "Unattended update from $from to $to passed."
[ "$mode" = pr ] || exit 0

# A release whose engine is not the one signed is refused and changes nothing.
bad="$releases/v0.0.103"
cp -R "$candidate" "$bad"
node packaging/update-feed.js sign "$bad" 0.0.103 "$downloads"
printf x >> "$bad/gr-engine-$platform"
offer_release "$bad"
await 300 'the tampered release to be refused' status_says 'update to 0.0.103 failed: update digest does not match'
same 'version after a tampered release' "$to" "$(said)"
same 'engine after a tampered release' "$(hash_of "$candidate/gr-engine-$platform")" "$(hash_of "$bin/gr-engine")"
echo 'A tampered release was refused.'

# A release that keeps dying is rolled back by itself and not taken again.
make_release 0.0.104 --crash
offer_release "$releases/v0.0.104"
await 900 'the crashing release to roll back' status_says 'version 0.0.104 kept failing to start and was rolled back'
same 'version after a rollback' "$to" "$(said)"
same 'agent after a rollback' "$(hash_of "$candidate/good-runner-$platform")" "$(hash_of "$bin/good-runner")"
node packaging/update-feed.js steady "$log" "$from" "$to"
echo 'A crashing release was rolled back.'
