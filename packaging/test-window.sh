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
server=
trap '[ -z "$server" ] || kill "$server" 2>/dev/null || true; rm -rf "$work"' EXIT
exe=
case $(uname -s) in
  Linux)
    if [ -z "${DISPLAY:-}" ]; then
      # One display for the whole script. -displayfd writes the number only once
      # the server takes connections; xvfb-run can start the program without it.
      mkfifo "$work/display"
      Xvfb -displayfd 3 -screen 0 1280x1024x24 -nolisten tcp 3>"$work/display" >"$work/xvfb.log" 2>&1 &
      server=$!
      read -r number <"$work/display" || { cat "$work/xvfb.log" >&2; exit 1; }
      export DISPLAY=":$number"
    fi
    ;;
  MINGW* | MSYS*)
    exe=.exe
    # The programs are not from this shell and need the paths Windows uses.
    out=$(cygpath -m "$out")
    work=$(cygpath -m "$work")
    ;;
esac
cd "$root"

iyi build cmd/window_check/main.iyi -o "$work/window-check$exe" --no-color
"$work/window-check$exe" "$out"
if [ "${GITHUB_ACTIONS:-}" = true ]; then "$work/window-check$exe" "$out" live; fi

iyi build --release cmd/good_runner_app/main.iyi -o "$work/good-runner-app$exe" --no-color
mkdir -p "$work/state"
GOOD_RUNNER_STATE_PATH="$work/state/state.json" "$work/good-runner-app$exe" snapshot "$out/shipped.bmp"
test -s "$out/shipped.bmp"
test "$("$work/good-runner-app$exe" licences | grep -c '^SIL OPEN FONT LICENSE Version 1.1')" = 2
echo "Pictures are in $out"
