#!/bin/sh
# build-dmg.sh <version> <release dir> <out.dmg>
# The disk image a donor drags Good Runner from: the app and an Applications
# shortcut. The app is build-app.sh's bundle plus, in Contents/Resources/agent,
# what it installs on first run (agent/firstrun): the release dir's good-runner,
# gr-engine, images.manifest and its signature, gr-vz, macos-recipe.json and
# macos-tools.img for macOS jobs, Node, install.sh and the app archive itself.
# That archive is gr-app-macos-arm64.tar.gz from build-app.sh, or is built here
# from good-runner-app.
# GR_APP_IDENTITY names a Developer ID certificate; unset signs ad hoc.
# Binaries are packaged byte for byte: the release signs them before recording
# their checksums, and re-signing would change them.
set -eu
version=$1 release=$2 out=$3
packaging=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
. "$packaging/pins.env"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

archive="$release/gr-app-macos-arm64.tar.gz"
if [ ! -f "$archive" ]; then
  archive="$work/gr-app-macos-arm64.tar.gz"
  "$packaging/macos/build-app.sh" "$version" "$release/good-runner-app" "$archive"
fi
image="$work/image"
mkdir -p "$image"
tar -xzf "$archive" -C "$image"
app="$image/Good Runner.app"
seed="$app/Contents/Resources/agent"
mkdir -p "$seed/node"
for file in good-runner gr-engine; do install -m 755 "$release/$file" "$seed/$file"; done
for file in images.manifest images.manifest.sig; do install -m 644 "$release/$file" "$seed/$file"; done
if [ -f "$release/gr-vz" ]; then
  install -m 755 "$release/gr-vz" "$seed/gr-vz"
  for file in macos-recipe.json macos-tools.img; do install -m 644 "$release/$file" "$seed/$file"; done
fi
install -m 755 "$packaging/install.sh" "$seed/install.sh"
install -m 644 "$packaging/pins.env" "$seed/pins.env"
install -m 644 "$archive" "$seed/gr-app-macos-arm64.tar.gz"
install -m 644 "$packaging/../LICENSE" "$app/Contents/Resources/license.txt"
node="node-v$NODE_VERSION-darwin-arm64"
curl -fsSL -o "$work/node.tar.gz" "https://nodejs.org/dist/v$NODE_VERSION/$node.tar.gz"
echo "$NODE_SHA256_darwin_arm64  $work/node.tar.gz" | shasum -a 256 -c - >/dev/null
tar -xzf "$work/node.tar.gz" -C "$work" "$node/bin/node" "$node/LICENSE"
# Node arrives signed by its own project with the entitlements its JIT needs.
install -m 755 "$work/$node/bin/node" "$seed/node/node"
install -m 644 "$work/$node/LICENSE" "$seed/node/LICENSE"

# The bundle is signed again, over the seed.
if [ -n "${GR_APP_IDENTITY:-}" ]; then
  # Notarization refuses anything without a Developer ID signature, so say which.
  for file in good-runner gr-engine gr-vz; do
    [ -f "$seed/$file" ] || continue
    codesign -dvv "$seed/$file" 2>&1 | grep -q '^Authority=Developer ID Application' ||
      { echo "$file is not signed with a Developer ID" >&2; exit 1; }
  done
  codesign --force --options runtime --timestamp --sign "$GR_APP_IDENTITY" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
ln -s /Applications "$image/Applications"
hdiutil create -quiet -ov -volname 'Good Runner' -srcfolder "$image" -fs HFS+ -format UDZO "$out"
if [ -n "${GR_APP_IDENTITY:-}" ]; then
  codesign --force --timestamp --sign "$GR_APP_IDENTITY" "$out"
fi
