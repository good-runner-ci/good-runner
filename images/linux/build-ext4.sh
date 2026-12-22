#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "usage: $0 OCI_IMAGE OUTPUT_EXT4 SIZE_MB" >&2
  exit 2
fi
image=$1
output=$2
size_mb=$3
case "$size_mb" in *[!0-9]*|'') echo 'invalid size' >&2; exit 2 ;; esac
work=$(mktemp -d)
container_id=''
cleanup() {
  if [ -n "$container_id" ]; then docker rm -f "$container_id" >/dev/null 2>&1 || true; fi
  sudo rm -rf "$work"
}
trap cleanup EXIT
container_id=$(docker create "$image")
mkdir "$work/root"
docker export "$container_id" | sudo tar -xf - -C "$work/root"
sudo install -m 0755 images/linux/init "$work/root/sbin/gr-init"
truncate -s "${size_mb}M" "$output"
sudo mkfs.ext4 -q -F -d "$work/root" "$output"
