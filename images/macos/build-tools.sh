#!/bin/bash
set -euo pipefail

if [ "$#" -ne 5 ]; then
  echo "usage: $0 GR_ENGINE GR_VSOCK_BRIDGE GR_PF_NATLOOK NODE_DISTRIBUTION OUTPUT.img" >&2
  exit 2
fi
engine=$1
bridge=$2
pf=$3
node=$4
output=$5
for binary in "$engine" "$bridge" "$pf" "$node/bin/node"; do
  if [ ! -f "$binary" ] || [ ! -x "$binary" ]; then
    echo "missing executable: $binary" >&2
    exit 1
  fi
done
if [ -e "$output" ]; then
  echo "output already exists: $output" >&2
  exit 1
fi
case "$("$node/bin/node" --version)" in
  v24.*) ;;
  *) echo "Node 24 is required" >&2; exit 1 ;;
esac

# UDRW is a raw, writable image during assembly; the VM attaches it read-only.
# Space for HFS metadata and future tool files is included in the image.
size_kb=$(du -sk "$node" "$engine" "$bridge" "$pf" | awk '{ n += $1 } END { print n }')
size_mb=$(( (size_kb + 1023) / 1024 + 128 ))
tmp=$(mktemp -d "${TMPDIR:-/tmp}/gr-tools.XXXXXX")
mountpoint="$tmp/mount"
image="$tmp/tools.dmg"
mkdir "$mountpoint"
mounted=0
device=
# Detach by device: a busy eject still unmounts, after which the path is gone.
detach_image() {
  local attempt
  for attempt in 1 2 3 4 5; do
    if diskutil eject "$device"; then return 0; fi
    sleep "$attempt"
  done
  diskutil unmountDisk force "$device" && diskutil eject "$device"
}
cleanup() {
  if [ "$mounted" = 1 ]; then
    if ! detach_image; then
      echo "could not detach $device; leaving $tmp intact" >&2
      return
    fi
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
attach_image() {
  device=$(diskutil image attach "$@" "$image" | awk 'NR == 1 { print $1 }')
  mounted=1
}
# diskutil makes no HFS+ image itself: make an empty one and partition that.
diskutil image create blank --fs None --size "$((size_mb * 1048576))" "$image"
attach_image --noMount
diskutil partitionDisk "$device" 1 GPT HFS+ GRTOOLS 100%
detach_image
mounted=0
attach_image --nobrowse --mountPoint "$mountpoint"
install -m 755 "$engine" "$mountpoint/gr-engine"
install -m 755 "$bridge" "$mountpoint/gr-vsock-bridge"
install -m 755 "$pf" "$mountpoint/gr-pf-natlook"
ditto "$node" "$mountpoint/node"
detach_image
mounted=0
mv "$image" "$output"
