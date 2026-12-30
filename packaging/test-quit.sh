#!/bin/sh
# Hosted runners only, on an installed Good Runner that is up: test-deb.sh and
# test-dmg.sh run it. Quits it as the menu does, looks that nothing of it is left
# and that the system leaves it alone, and opens it again as a person does. The
# icon is hidden and brought back on the way.
#   test-quit.sh PROGRAM
# PROGRAM is the installed good-runner-app. Linux needs a session bus and a
# display.
set -eu
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'This quits the Good Runner of this account; it runs only on a hosted runner.' >&2; exit 2; }
program=$1
system=$(uname -s)
state="$HOME/.local/state/good-runner"
uid=$(id -u)

ours() { ps -A -o comm= | sed 's|.*/||' | grep -x -e good-runner -e good-runner-app -e gr-engine || :; }
fail() {
  echo "$*" >&2
  ps -A -o pid=,ppid=,args= | grep -i 'good-runner' | grep -v 'grep\|test-' >&2 || :
  cat "$state/quit" 2>/dev/null >&2 || :
  if [ "$system" = Linux ]; then journalctl -u good-runner.service -u good-runner-open.path -u good-runner-firecracker.service --no-pager | tail -40 >&2; else tail -20 "$state/agent.out" "$state/agent.err" >&2 || :; fi
  exit 1
}
await() { # seconds description command...
  deadline=$(($(date +%s) + $1)) what=$2
  shift 2
  until "$@"; do
    [ "$(date +%s)" -lt "$deadline" ] || fail "timed out: $what"
    sleep 1
  done
}
agent_up() {
  case "$system" in
    Linux) systemctl is-active -q good-runner.service ;;
    Darwin) launchctl print "gui/$uid/dev.goodrunner.agent" 2>/dev/null | grep -q 'state = running' ;;
  esac
}
none() { [ -z "$(ours)" ]; }
icon_up() { pgrep -f 'good-runner-app tray$' >/dev/null; }
icon_gone() { ! icon_up; }
# The program behind the icon, which stays while the icon is hidden.
start_icon() {
  if [ "$system" = Linux ]; then
    setsid -f "$program" >/dev/null 2>&1
  else
    launchctl kickstart "gui/$uid/dev.goodrunner.app"
  fi
}
# As a double click on the app or its shortcut.
open_it() {
  if [ "$system" = Linux ]; then
    setsid -f "$program" window >/dev/null 2>&1
  else
    open '/Applications/Good Runner.app'
  fi
}
window_up() {
  if [ "$system" = Linux ]; then pgrep -f 'good-runner-app window$' >/dev/null; else pgrep -f "^$program\$" >/dev/null; fi
}
stays_down() {
  # Longer than either system waits before it starts a service again.
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    none || fail "Good Runner came back by itself after $1: $(ours | tr '\n' ' ')"
    sleep 1
  done
}

await 60 'the agent' agent_up
[ "$system" = Darwin ] || start_icon
await 30 'the icon' icon_up

echo 'Hiding the icon and bringing it back.'
echo off >"$state/icon"
await 15 'the icon to go' icon_gone
agent_up || fail 'hiding the icon stopped the agent'
echo on >"$state/icon"
await 15 'the icon to come back' icon_up

echo 'Quitting with nothing running.'
"$program" quit || fail 'quit failed'
await 40 'everything of Good Runner to end' none
stays_down 'quitting'
if [ "$system" = Linux ]; then
  for unit in good-runner.service good-runner-firecracker.service; do
    if systemctl is-active -q "$unit"; then fail "$unit is still active"; fi
    if systemctl is-failed -q "$unit"; then fail "$unit counts as failed"; fi
  done
  systemctl is-enabled -q good-runner.service || fail 'it would not start with the computer'
else
  if launchctl print "gui/$uid/dev.goodrunner.agent" >/dev/null 2>&1; then fail 'launchd still has the agent'; fi
  [ -f "$HOME/Library/LaunchAgents/dev.goodrunner.agent.plist" ] || fail 'it would not start at sign-in'
fi

echo 'Opening it with the icon turned off.'
echo off >"$state/icon"
open_it
await 60 'the agent after opening' agent_up
await 20 'the window' window_up
[ ! -e "$state/quit" ] || await 10 'the quit to be over' test ! -e "$state/quit"
sleep 3
icon_gone || fail 'the icon shows although it is turned off'
window_up || fail 'the window did not stay open'
if [ "$system" = Linux ] && [ -c /dev/kvm ]; then await 20 'the helper after opening' systemctl is-active -q good-runner-firecracker.service; fi
echo on >"$state/icon"
await 20 'the icon after turning it on' icon_up

echo 'Quitting with the window open.'
"$program" quit --now || fail 'quit --now failed'
await 40 'everything to end, the window too' none
stays_down 'quitting with the window open'

echo 'Starting as the system does at sign-in or after a restart.'
if [ "$system" = Linux ]; then
  sudo systemctl start good-runner.service
else
  launchctl bootstrap "gui/$uid" "$HOME/Library/LaunchAgents/dev.goodrunner.agent.plist"
fi
await 30 'the agent' agent_up
sleep 5
agent_up || fail 'the agent did not stay up: the old quit still counted'
[ ! -e "$state/quit" ] || fail 'the old quit is still there'
start_icon
await 30 'the icon' icon_up
echo 'Good Runner quits, stays down and comes back when it is opened.'
