#!/bin/sh
# build-deb.sh <amd64|arm64> <version> <release dir> <out.deb>
# The release dir holds good-runner, good-runner-app, gr-engine, images.manifest
# and its signature.
set -eu
arch=$1 version=$2 release=$3 out=$4
packaging=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
. "$packaging/pins.env"
case "$arch" in
  amd64) node_arch=x64; node_sha=$NODE_SHA256_linux_x64; fc_arch=x86_64; fc_sha=$FIRECRACKER_SHA256
    isolation=" By default, each job runs in its own Firecracker micro virtual machine, using
 Linux's built-in KVM. None of your files are shared with it, and it is deleted
 when the job ends. Running jobs without a sandbox is off unless you allow it." ;;
  arm64) node_arch=arm64; node_sha=$NODE_SHA256_linux_arm64; fc_arch=aarch64; fc_sha=$FIRECRACKER_SHA256_ARM64
    isolation=" With KVM available, each job runs in its own Firecracker micro virtual
 machine. Running jobs without a sandbox is off unless you allow it." ;;
  *) echo "unknown architecture: $arch" >&2; exit 2 ;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root="$work/root"
lib="$root/usr/lib/good-runner"
mkdir -p "$lib/node" "$root/DEBIAN" "$root/usr/share/applications" "$root/usr/share/pixmaps" "$root/usr/share/doc/good-runner" "$root/etc/xdg/autostart"

for file in good-runner good-runner-app gr-engine; do install -m 755 "$release/$file" "$lib/$file"; done
for file in images.manifest images.manifest.sig; do install -m 644 "$release/$file" "$lib/$file"; done
install -m 644 "$packaging/pins.env" "$lib/pins.env"
install -m 755 "$packaging/install.sh" "$packaging/linux/open-setup" "$packaging/linux/allow-no-sandbox" "$lib/"

fetch() { # url sha256 file
  curl -fsSL -o "$3" "$1"
  echo "$2  $3" | sha256sum -c - >/dev/null
}
node="node-v$NODE_VERSION-linux-$node_arch"
fetch "https://nodejs.org/dist/v$NODE_VERSION/$node.tar.gz" "$node_sha" "$work/node.tar.gz"
tar -xzf "$work/node.tar.gz" -C "$work" "$node/bin/node" "$node/LICENSE"
install -m 755 "$work/$node/bin/node" "$lib/node/node"
install -m 644 "$work/$node/LICENSE" "$root/usr/share/doc/good-runner/LICENSE.node"

fc="release-$FIRECRACKER_VERSION-$fc_arch"
fetch "https://github.com/firecracker-microvm/firecracker/releases/download/$FIRECRACKER_VERSION/firecracker-$FIRECRACKER_VERSION-$fc_arch.tgz" "$fc_sha" "$work/fc.tgz"
tar -xzf "$work/fc.tgz" -C "$work"
install -m 755 "$work/$fc/firecracker-$FIRECRACKER_VERSION-$fc_arch" "$lib/firecracker"
install -m 755 "$work/$fc/jailer-$FIRECRACKER_VERSION-$fc_arch" "$lib/jailer"

install -m 644 "$packaging/linux/good-runner.desktop" "$root/usr/share/applications/good-runner.desktop"
# The status icon at login, and a menu entry that opens its window.
install -m 644 "$packaging/linux/good-runner-app.desktop" "$root/etc/xdg/autostart/good-runner-app.desktop"
install -m 644 "$packaging/linux/good-runner-status.desktop" "$root/usr/share/applications/good-runner-status.desktop"
install -m 644 "$packaging/../brand/app-icon.png" "$root/usr/share/pixmaps/good-runner.png"
install -m 644 "$packaging/../LICENSE" "$root/usr/share/doc/good-runner/copyright"
cat > "$root/DEBIAN/control" <<EOF
Package: good-runner
Version: $version
Architecture: $arch
Maintainer: Jason Waldrip <jason@waldrip.net>
Homepage: https://goodrunner.dev
Depends: curl, iproute2, e2fsprogs, pkexec | policykit-1, xdg-utils, libdbus-1-3, libx11-6, libcairo2, libfreetype6, libharfbuzz0b
Section: utils
Priority: optional
Description: Lend this computer to run GitHub Actions jobs
 good-runner runs jobs for the repositories you choose.
$isolation
 Open "Good Runner" after installing to connect.
EOF
install -m 755 "$packaging/linux/postinst" "$packaging/linux/prerm" "$packaging/linux/postrm" "$root/DEBIAN/"
dpkg-deb --root-owner-group --build "$root" "$out"
