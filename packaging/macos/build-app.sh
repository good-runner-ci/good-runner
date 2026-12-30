#!/bin/sh
# build-app.sh <version> <good-runner-app binary> <out.tar.gz>
# Builds "Good Runner.app", signs the whole bundle and archives it: the asset the
# agent downloads, and the copy build-pkg.sh installs. GR_APP_IDENTITY names a
# Developer ID certificate; unset signs ad hoc.
set -eu
version=$1 program=$2 out=$3
packaging=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

app="$work/root/Good Runner.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$program" "$app/Contents/MacOS/good-runner-app"
iconset="$work/icon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size "$packaging/../brand/app-icon.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$packaging/../brand/app-icon.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/icon.icns"
install -m 644 "$packaging/../brand/tray-mac.png" "$app/Contents/Resources/tray.png"
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>good-runner-app</string>
<key>CFBundleIdentifier</key><string>dev.goodrunner.app</string>
<key>CFBundleName</key><string>Good Runner</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>LSUIElement</key><true/>
</dict></plist>
EOF
if [ -n "${GR_APP_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$GR_APP_IDENTITY" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
# No AppleDouble files: they would break the signature where they are unpacked.
COPYFILE_DISABLE=1 tar --no-xattrs -czf "$out" -C "$work/root" 'Good Runner.app'
