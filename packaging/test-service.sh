#!/bin/sh
# Runs only on a disposable hosted runner. All coordinator traffic is loopback.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
port=47832
coordinator=
cleanup() {
  case "$(uname -s)" in
    Linux)
      sudo systemctl disable --now good-runner-awake.path good-runner-open.path good-runner.service >/dev/null 2>&1 || :
      sudo systemctl stop good-runner-awake.service >/dev/null 2>&1 || :
      sudo rm -rf /etc/systemd/system/good-runner.service /etc/systemd/system/good-runner.service.d /etc/systemd/system/good-runner-open.path \
        /etc/systemd/system/good-runner-awake.path /etc/systemd/system/good-runner-awake.service
      sudo rm -f /etc/polkit-1/rules.d/10-good-runner-test.rules /etc/systemd/sleep.conf.d/zz-good-runner-test.conf
      sudo systemctl daemon-reload
      ;;
    Darwin) launchctl bootout "gui/$(id -u)/dev.goodrunner.agent" >/dev/null 2>&1 || : ;;
  esac
  [ -z "$coordinator" ] || kill "$coordinator" 2>/dev/null || :
  rm -rf "$work"
}
trap cleanup EXIT HUP INT TERM
state="$work/home/.local/state/good-runner"
mkdir -p "$work/package" "$state"
cd "$root"
iyi build cmd/good_runner/main.iyi -o "$work/package/good-runner" --no-color
iyi build cmd/gr_engine/main.iyi -o "$work/package/gr-engine" --no-color
cp packaging/install.sh packaging/pins.env "$work/package/"
node packaging/test-manifest.js "$work/package"
# A coordinator that answers, and jobs without a sandbox allowed: a machine a job
# could reach, which is when it is kept awake.
node packaging/update-feed.js serve "$port" "$work/syncs.log" "$work/offer.json" &
coordinator=$!
node packaging/loopback-state.js "$state/state.json" "http://127.0.0.1:$port"
"$work/package/good-runner" bare-metal on --state "$state/state.json"
HOME="$work/home" "$work/package/install.sh"
agent="$work/home/.local/share/good-runner/bin/good-runner"

show_logs() {
  "$agent" status --state "$state/state.json" >&2 || :
  case "$(uname -s)" in
    Linux)
      journalctl -u good-runner.service -u good-runner-awake.path -u good-runner-awake.service --no-pager | tail -60 >&2
      systemd-inhibit --list --no-pager >&2 || :
      ;;
    Darwin)
      for log in "$state/agent.out" "$state/agent.err"; do
        if [ -f "$log" ]; then tail -40 "$log" >&2; fi
      done
      pmset -g ps >&2 || :
      pmset -g assertions >&2 || :
      ;;
  esac
}

# The agent's process, and what the system lists while it holds sleep off.
case "$(uname -s)" in
  Linux)
    systemctl is-enabled good-runner.service
    systemctl is-active good-runner.service
    systemctl is-enabled good-runner-awake.path
    agent_pid() { systemctl show -p MainPID --value good-runner.service; }
    # The process that holds the inhibitor, under the unit of its own.
    holder() { systemctl show -p MainPID --value good-runner-awake.service; }
    # Held by root (uid 0), so that the donor's own desktop cannot ignore it.
    listed() {
      busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager ListInhibitors |
        grep -F '"sleep" "Good Runner" "Good Runner is ready for GitHub Actions jobs" "block" 0 '
    }
    # What logind answers the donor's own account asking to suspend, once this
    # test lets it suspend as a person at the desktop may. The hosted image turns
    # suspending off; it is only ever asked about here, never done.
    printf 'polkit.addRule(function(a, s) { if ((a.id == "org.freedesktop.login1.suspend" || a.id == "org.freedesktop.login1.suspend-multiple-sessions") && s.user == "%s") return polkit.Result.YES; });\n' "$(id -un)" |
      sudo tee /etc/polkit-1/rules.d/10-good-runner-test.rules >/dev/null
    sudo mkdir -p /etc/systemd/sleep.conf.d
    printf '[Sleep]\nAllowSuspend=yes\n' | sudo tee /etc/systemd/sleep.conf.d/zz-good-runner-test.conf >/dev/null
    donor_suspend() { busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanSuspend; }
    ;;
  Darwin)
    agent_pid() { launchctl print "gui/$(id -u)/dev.goodrunner.agent" | awk '$1 == "pid" { print $3 }'; }
    holder() { pgrep -f "caffeinate -s -w $(agent_pid)\$" || echo 0; }
    listed() {
      pid=$(agent_pid)
      [ -n "$pid" ] && pmset -g assertions | grep -F -B 1 -A 1 "caffeinate asserting on behalf of Process ID $pid"
    }
    donor_suspend() { :; }
    ;;
esac

# Waits until the system lists the hold (yes) or does not (no).
expect_listed() {
  tries=0
  while :; do
    if listed >"$work/listed"; then now=yes; else now=no; fi
    [ "$now" = "$1" ] && break
    tries=$((tries + 1))
    if [ "$tries" -ge 90 ]; then
      echo "The hold is listed: $now. Wanted: $1 ($2)." >&2
      show_logs
      exit 1
    fi
    sleep 1
  done
  echo "Listed by the system: $now ($2)"
  cat "$work/listed"
}

expect_listed yes 'installed, connected and able to take a job'
"$agent" status --state "$state/state.json" | tee "$work/status"
grep -F 'keep_awake: on' "$work/status"
grep -F 'staying_awake: yes' "$work/status"
held_answer=$(donor_suspend)
"$agent" keep-awake off --state "$state/state.json"
expect_listed no 'the donor turned it off'
free_answer=$(donor_suspend)
# Where this machine can suspend at all, the hold has to stand in the way of the
# donor's own account, not only be listed.
if [ "$(uname -s)" = Linux ]; then
  echo "CanSuspend for $(id -un): held $held_answer, released $free_answer"
  if [ "$free_answer" = 's "yes"' ]; then test "$held_answer" != 's "yes"'; fi
fi
"$agent" keep-awake on --state "$state/state.json"
expect_listed yes 'the donor turned it on again'
"$agent" policy pause --state "$state/state.json"
expect_listed no 'paused'
"$agent" policy run --state "$state/state.json"
expect_listed yes 'resumed'

# Killed outright, the agent cannot let go itself: whatever held for it must.
old=$(holder)
test "$old" != 0
case "$(uname -s)" in
  Linux) sudo kill -9 "$(agent_pid)" ;;
  Darwin) kill -9 "$(agent_pid)" ;;
esac
tries=0
while ps -p "$old" >/dev/null 2>&1; do
  tries=$((tries + 1))
  if [ "$tries" -ge 30 ]; then
    echo "The hold of a killed agent is still there (process $old)." >&2
    show_logs
    exit 1
  fi
  sleep 1
done
echo "Released when the agent was killed (process $old is gone)"
expect_listed yes 'the system started the agent again'

# Stopped for good, nothing stays held.
case "$(uname -s)" in
  Linux) sudo systemctl stop good-runner.service ;;
  Darwin) launchctl bootout "gui/$(id -u)/dev.goodrunner.agent" ;;
esac
case "$(uname -s)" in
  Linux) expect_listed no 'the agent is stopped' ;;
  Darwin)
    sleep 3
    if pgrep -fl 'caffeinate -s -w'; then
      echo 'A hold outlived the stopped agent.' >&2
      exit 1
    fi
    echo 'Listed by the system: no (the agent is stopped)'
    ;;
esac
