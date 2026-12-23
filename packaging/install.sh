#!/bin/sh
# Run as the donating user from an unpacked release, not as root.
set -eu

if [ "$(id -u)" -eq 0 ]; then echo 'Run as the donating user, not root.' >&2; exit 1; fi
if [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" != arm64 ]; then
  echo 'Intel Macs are not supported yet. An Apple silicon Mac is required.' >&2
  exit 1
fi
: "${HOME:?HOME is required}"
user=$(id -un)
case "$user" in *[!a-zA-Z0-9_.-]*|'') echo 'Unsupported account name.' >&2; exit 1;; esac
case "$HOME" in *'"'*|*'\'*|*'%'*|*'$'*|*'&'*|*'<'*|*'>'*|*'
'*) echo 'Unsupported home directory characters.' >&2; exit 1;; esac
case "${PATH:-}" in *'"'*|*'\'*|*'%'*|*'$'*|*'&'*|*'<'*|*'>'*|*'
'*) echo 'Unsupported PATH characters.' >&2; exit 1;; esac
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
bin="$HOME/.local/share/good-runner/bin"
state="$HOME/.local/state/good-runner/state.json"
for file in good-runner gr-engine images.manifest images.manifest.sig; do
  [ -f "$here/$file" ] || { echo "Missing release file: $file" >&2; exit 1; }
done
macos_vm=0
if [ "$(uname -s)" = Darwin ] && { [ -f "$here/gr-vz" ] || [ -f "$here/macos-recipe.json" ] || [ -f "$here/macos-tools.img" ]; }; then
  for file in gr-vz macos-recipe.json macos-tools.img; do
    [ -f "$here/$file" ] || { echo "Missing release file: $file" >&2; exit 1; }
  done
  "$here/good-runner" macos verify
  macos_vm=1
fi
mkdir -p "$bin" "$(dirname "$state")"
install -m 755 "$here/good-runner" "$bin/good-runner"
install -m 755 "$here/gr-engine" "$bin/gr-engine"
install -m 644 "$here/images.manifest" "$bin/images.manifest"
install -m 644 "$here/images.manifest.sig" "$bin/images.manifest.sig"
if [ "$macos_vm" = 1 ]; then
  install -m 755 "$here/gr-vz" "$bin/gr-vz"
  install -m 644 "$here/macos-recipe.json" "$bin/macos-recipe.json"
  install -m 644 "$here/macos-tools.img" "$bin/macos-tools.img"
fi
# Linux jobs on Linux run in a Firecracker VM. Starting one needs root, so a small
# root service does it for this account; the agent itself stays unprivileged.
FIRECRACKER_VERSION=v1.10.1
FIRECRACKER_SHA256=36112969952b0e34fadcfca769d48a55dc22cbba99af17e02bd0e24fc35adc77
linux_vm=0
setup_firecracker() {
  lib=/usr/local/lib/good-runner
  for tool in curl ip resize2fs; do
    if ! command -v "$tool" >/dev/null 2>&1 && [ ! -x "/usr/sbin/$tool" ] && [ ! -x "/sbin/$tool" ]; then
      if ! command -v apt-get >/dev/null 2>&1; then
        echo "Install curl, iproute2 and e2fsprogs, then run this again to enable Linux VM jobs." >&2
        return 1
      fi
      sudo apt-get install -y curl iproute2 e2fsprogs || return 1
      break
    fi
  done
  # set -e does not apply inside a function used as a condition: check each step.
  download=$(mktemp -d) || return 1
  curl -fsSL -o "$download/firecracker.tgz" "https://github.com/firecracker-microvm/firecracker/releases/download/$FIRECRACKER_VERSION/firecracker-$FIRECRACKER_VERSION-x86_64.tgz" || return 1
  echo "$FIRECRACKER_SHA256  $download/firecracker.tgz" | sha256sum -c - >/dev/null || return 1
  tar -xzf "$download/firecracker.tgz" -C "$download" || return 1
  release="$download/release-$FIRECRACKER_VERSION-x86_64"
  sudo install -d -m 755 "$lib" || return 1
  sudo install -m 755 "$release/firecracker-$FIRECRACKER_VERSION-x86_64" "$lib/firecracker" || return 1
  sudo install -m 755 "$release/jailer-$FIRECRACKER_VERSION-x86_64" "$lib/jailer" || return 1
  sudo install -m 755 "$bin/good-runner" "$lib/good-runner" || return 1
  rm -rf "$download"
  id good-runner-vm >/dev/null 2>&1 || sudo useradd --system --no-create-home --user-group --shell /usr/sbin/nologin good-runner-vm || return 1
  helper_unit=$(mktemp) || return 1
  cat > "$helper_unit" <<EOF
[Unit]
Description=good-runner Firecracker helper
[Service]
ExecStart=$lib/good-runner firecracker-helper --owner $(id -u) --vm-uid $(id -u good-runner-vm) --vm-gid $(id -g good-runner-vm)
RuntimeDirectory=good-runner
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
  sudo install -m 644 "$helper_unit" /etc/systemd/system/good-runner-firecracker.service || return 1
  rm -f "$helper_unit"
  sudo systemctl daemon-reload || return 1
  sudo systemctl enable good-runner-firecracker.service || return 1
  sudo systemctl restart good-runner-firecracker.service || return 1
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ -S /run/good-runner/firecracker.sock ] && return 0
    sleep 1
  done
  echo 'The Firecracker helper did not start; see journalctl -u good-runner-firecracker.' >&2
  return 1
}
if [ "$(uname -s)" = Linux ] && [ "$(uname -m)" = x86_64 ]; then
  if [ ! -c /dev/kvm ]; then
    echo 'No /dev/kvm: this machine cannot run Linux jobs in a VM.' >&2
  elif setup_firecracker; then
    linux_vm=1
  fi
fi
if [ "$linux_vm" = 1 ]; then
  "$bin/good-runner" linux-image pull || echo 'The Linux guest was not downloaded; the agent will try again when it starts.' >&2
fi
if [ ! -f "$state" ]; then
  "$bin/good-runner" enrol --state "$state"
fi
"$bin/good-runner" status --state "$state"
unit=$(mktemp)
trap 'rm -f "$unit"' EXIT HUP INT TERM
case "$(uname -s)" in
  Linux)
    cat > "$unit" <<EOF
[Unit]
Description=good-runner agent
After=network-online.target good-runner-firecracker.service
Wants=network-online.target
[Service]
Type=simple
User=$user
Environment="HOME=$HOME"
Environment="PATH=$PATH"
ExecStart="$bin/good-runner" run --state "$state"
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
    sudo install -m 644 "$unit" /etc/systemd/system/good-runner.service
    sudo systemctl daemon-reload
    sudo systemctl enable --now good-runner.service
    ;;
  Darwin)
    # A LaunchAgent in the user's own session, not a system daemon: Apple's container
    # API server runs in that session, and a system daemon cannot reach it. It starts
    # at login and needs no administrator password.
    agents="$HOME/Library/LaunchAgents"
    plist="$agents/dev.goodrunner.agent.plist"
    mkdir -p "$agents"
    cat > "$unit" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>dev.goodrunner.agent</string>
<key>EnvironmentVariables</key><dict><key>HOME</key><string>$HOME</string><key>PATH</key><string>$PATH</string></dict>
<key>ProgramArguments</key><array><string>$bin/good-runner</string><string>run</string><string>--state</string><string>$state</string></array>
<key>StandardOutPath</key><string>$HOME/.local/state/good-runner/agent.out</string>
<key>StandardErrorPath</key><string>$HOME/.local/state/good-runner/agent.err</string>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
</dict></plist>
EOF
    install -m 644 "$unit" "$plist"
    domain="gui/$(id -u)"
    launchctl bootout "$domain/dev.goodrunner.agent" 2>/dev/null || true
    launchctl bootstrap "$domain" "$plist"
    launchctl enable "$domain/dev.goodrunner.agent"
    launchctl kickstart -k "$domain/dev.goodrunner.agent"
    ;;
  *) echo 'This installer supports Linux and macOS.' >&2; exit 1;;
esac
