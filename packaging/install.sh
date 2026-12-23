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
After=network-online.target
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
