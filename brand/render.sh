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

# The menu bar app's icons: a square black template for the Mac, an .ico for Windows.
sed 's/fill="#1d6b38"/fill="#000"/' mark-small-light.svg | rsvg-convert -w 36 -h 36 -a |
  magick - -background none -gravity center -extent 36x36 tray-mac.png
magick avatar.png -define icon:auto-resize=64,48,40,32,24,20,16 tray.ico

# What the site serves: the pictures its links unfurl with, and its icons.
site=../coordinator/public
for side in donors maintainers; do
  rsvg-convert -w 1200 "share-$side.svg" | magick - -dither None -colors 32 "PNG8:$site/img/share-$side.png"
done
rsvg-convert -w 180 avatar.svg -o "$site/apple-touch-icon.png"
rsvg-convert -w 48 "$site/favicon.svg" | magick - -define icon:auto-resize=48,32,16 "$site/favicon.ico"
