#!/bin/sh
# Draws the status window in every state, off screen, and checks the pixels and
# the hours it saves. On a hosted runner it then opens one and uses it with the
# mouse. Then draws it once with the program that ships. Pictures go
# into the folder given, or a new one, for a person to compare with the mock.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
out=${1:-$(mktemp -d)}
mkdir -p "$out"
out=$(CDPATH='' cd -- "$out" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
exe=
on_screen=
case $(uname -s) in
  Linux) [ -n "${DISPLAY:-}" ] || on_screen='xvfb-run -a' ;;
  MINGW* | MSYS*)
    exe=.exe
    # The programs are not from this shell and need the paths Windows uses.
    out=$(cygpath -m "$out")
    work=$(cygpath -m "$work")
    ;;
esac
cd "$root"

iyi build cmd/window_check/main.iyi -o "$work/window-check$exe" --no-color
$on_screen "$work/window-check$exe" "$out"
if [ "${GITHUB_ACTIONS:-}" = true ]; then $on_screen "$work/window-check$exe" "$out" live; fi

iyi build --release cmd/good_runner_app/main.iyi -o "$work/good-runner-app$exe" --no-color
mkdir -p "$work/state"
GOOD_RUNNER_STATE_PATH="$work/state/state.json" $on_screen "$work/good-runner-app$exe" snapshot "$out/shipped.bmp"
test -s "$out/shipped.bmp"
test "$("$work/good-runner-app$exe" licences | grep -c '^SIL OPEN FONT LICENSE Version 1.1')" = 2
echo "Pictures are in $out"
