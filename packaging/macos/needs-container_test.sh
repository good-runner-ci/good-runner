#!/bin/sh
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -e "s|/opt/homebrew/bin/container|$tmp/homebrew|g" -e "s|/usr/local/bin/container|$tmp/local|g" "$here/needs-container" > "$tmp/check"
needs_install() { sh "$tmp/check"; }
fake_cli() { printf '#!/bin/sh\necho "container CLI version %s (build: release)"\n' "$2" > "$1"; chmod +x "$1"; }
needs_install
fake_cli "$tmp/local" 0.4.1
needs_install
fake_cli "$tmp/homebrew" 1.2.2
if needs_install; then echo 'compatible Homebrew CLI was ignored' >&2; exit 1; fi
rm "$tmp/homebrew"
fake_cli "$tmp/local" 1.8.0
if needs_install; then echo 'compatible local CLI was ignored' >&2; exit 1; fi
