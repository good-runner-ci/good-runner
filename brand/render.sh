#!/bin/sh
# Renders the PNGs from the SVG sources beside this script. Needs rsvg-convert (librsvg 2.58 or later) and ImageMagick.
set -eu
cd "$(dirname "$0")"
render() { rsvg-convert -w "$2" "$1.svg" -o "$1.png"; }
render avatar 1200
render logo-light 1200
render logo-dark 1200
render mark-light 860
render mark-dark 860
render social-preview 1280
render banner 1760
# The two photographs are one ink on one paper, so a small palette holds them. GitHub's social preview limit is 1 MB.
for f in social-preview banner; do magick "$f.png" -dither None -colors 32 "PNG8:$f.png"; done

# The app icon, and the menu bar's "gr": a square black template for the Mac, white on a forest tile in an .ico for Windows.
render app-icon 1024
rsvg-convert -w 36 -h 36 tray.svg -o tray-mac.png
rsvg-convert -w 64 tray-windows.svg | magick - -define icon:auto-resize=64,48,40,32,24,20,16 tray.ico

# What the site serves: the wordmark in its header, the pictures its links unfurl with, and the "gr" browsers show for it.
site=../coordinator/public
sed -e 's/ xmlns="[^"]*"//' -e 's/#1d6b38/currentColor/' wordmark-light.svg > ../coordinator/views/_wordmark.eiy
for side in donors maintainers; do
  rsvg-convert -w 1200 "share-$side.svg" | magick - -dither None -colors 32 "PNG8:$site/img/share-$side.png"
done
rsvg-convert -w 180 touch-icon.svg -o "$site/apple-touch-icon.png"
cp tray-windows.svg "$site/favicon.svg"
rsvg-convert -w 48 tray-windows.svg | magick - -define icon:auto-resize=48,32,16 "$site/favicon.ico"
