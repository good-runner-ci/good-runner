#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 OUTPUT_VMLINUX" >&2
  exit 2
fi
output=$(realpath -m "$1")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
version=6.1.128
curl -fsSL "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-${version}.tar.xz" | tar -xJ -C "$work"
cd "$work/linux-${version}"
curl -fsSL 'https://raw.githubusercontent.com/firecracker-microvm/firecracker/v1.10.1/resources/guest_configs/microvm-kernel-ci-x86_64-6.1.config' -o .config
scripts/config --enable VIRTIO_MMIO_CMDLINE_DEVICES
make olddefconfig
grep -qx 'CONFIG_VIRTIO_MMIO_CMDLINE_DEVICES=y' .config
make -j"$(nproc)" vmlinux
cp vmlinux "$output"
