#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: $0 OUTPUT [firecracker|hyperv]" >&2
  exit 2
fi
output=$(realpath -m "$1")
variant=${2:-firecracker}
case "$variant" in firecracker|hyperv) ;; *) echo "unknown kernel variant $variant" >&2; exit 2 ;; esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
version=6.1.128
curl -fsSL "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-${version}.tar.xz" | tar -xJ -C "$work"
cd "$work/linux-${version}"
arch=$(uname -m)
case "$arch" in x86_64|aarch64) ;; *) echo "unsupported architecture: $arch" >&2; exit 2 ;; esac
curl -fsSL "https://raw.githubusercontent.com/firecracker-microvm/firecracker/v1.10.1/resources/guest_configs/microvm-kernel-ci-$arch-6.1.config" -o .config
if [ "$variant" = hyperv ]; then
  # An EFI-stub kernel a Gen 2 VM boots directly, with the command line built in.
  # VIRTIO_VSOCKETS is off so vsock belongs to the Hyper-V transport.
  scripts/config --enable PCI --enable ACPI --enable EFI --enable EFI_STUB --enable EFI_PARTITION \
    --enable HYPERVISOR_GUEST --enable HYPERV --enable HYPERV_UTILS --enable SCSI --enable BLK_DEV_SD \
    --enable HYPERV_STORAGE --enable VSOCKETS --enable HYPERV_VSOCKETS --enable SERIAL_8250 --enable SERIAL_8250_CONSOLE \
    --enable CMDLINE_BOOL --set-str CMDLINE "root=/dev/sda2 rw console=ttyS0 init=/sbin/gr-init panic=10" \
    --disable MODULE_SIG --disable VIRTIO_VSOCKETS
  make olddefconfig
  for option in EFI_STUB HYPERV HYPERV_STORAGE HYPERV_VSOCKETS BLK_DEV_SD CMDLINE_BOOL; do
    grep -qx "CONFIG_$option=y" .config
  done
  make -j"$(nproc)" bzImage
  cp arch/x86/boot/bzImage "$output"
  exit 0
fi
if [ "$arch" = aarch64 ]; then
  make olddefconfig
  make -j"$(nproc)" Image
  cp arch/arm64/boot/Image "$output"
else
  scripts/config --enable PCI --disable VIRTIO_MMIO_CMDLINE_DEVICES
  make olddefconfig
  grep -qx 'CONFIG_PCI=y' .config
  grep -qx 'CONFIG_ACPI=y' .config
  grep -qx 'CONFIG_KVM_GUEST=y' .config
  grep -qx '# CONFIG_VIRTIO_MMIO_CMDLINE_DEVICES is not set' .config
  make -j"$(nproc)" vmlinux
  cp vmlinux "$output"
fi
