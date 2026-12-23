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
