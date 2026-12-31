#!/bin/sh
# Runs only on a disposable hosted Ubuntu runner: installs the package the way
# the Good Runner icon does, checks the agent stays up waiting, then removes it.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
chmod 755 "$work"
cd "$root"
mkdir -p "$work/release"
iyi build cmd/good_runner/main.iyi -o "$work/release/good-runner" --no-color
iyi build --release cmd/good_runner_app/main.iyi -o "$work/release/good-runner-app" --no-color
iyi build cmd/gr_engine/main.iyi -o "$work/release/gr-engine" --no-color
node packaging/test-manifest.js "$work/release"
packaging/linux/build-deb.sh amd64 0.0.0 "$work/release" "$work/good-runner.deb"
sudo apt-get install -y "$work/good-runner.deb"
# pkexec needs a desktop to ask for the password; this is the same call without it.
sudo PKEXEC_UID="$(id -u)" /usr/lib/good-runner/install.sh
# Again, over the running agent, as an upgrade does.
sudo apt-get install -y --reinstall "$work/good-runner.deb"

sleep 10
systemctl is-active good-runner.service
# The icon stays up on a session bus, as a desktop would run it.
/usr/lib/good-runner/good-runner-app status
started=0
dbus-run-session -- timeout 5 /usr/lib/good-runner/good-runner-app || started=$?
test "$started" = 124
test -f /etc/xdg/autostart/good-runner-app.desktop
journalctl -u good-runner.service --no-pager | grep -F 'Waiting for this computer to be connected'
test -x "$HOME/.local/share/good-runner/bin/node/node"
"$HOME/.local/share/good-runner/bin/node/node" --version
if [ -c /dev/kvm ]; then systemctl is-active good-runner-firecracker.service; fi

# Job data moves to a drive of the donor's, so that removal is proved to take it.
# Connected to a loopback coordinator: the agent acts on a move only then.
agent="$HOME/.local/share/good-runner/bin/good-runner"
drive="/mnt/GR Drive"
truncate -s 64G "$work/drive.img"
mkfs.ext4 -q "$work/drive.img"
sudo mkdir "$drive"
sudo mount -o loop "$work/drive.img" "$drive"
sudo install -d -o "$(id -u)" -g "$(id -g)" "$drive/jobs"
echo 'the donor keeps this' >"$drive/jobs/neighbour.txt"
node packaging/loopback-state.js "$HOME/.local/state/good-runner/state.json"
sudo systemctl restart good-runner.service

"$agent" storage set "$drive/jobs" | tee "$work/set"
moved() {
  "$agent" storage status >"$work/status"
  grep -qxF "Job data: $drive/jobs/good-runner" "$work/status" && grep -qxF 'state: ready' "$work/status"
}
deadline=$(($(date +%s) + 180))
until moved; do
  [ "$(date +%s)" -lt "$deadline" ] || { cat "$work/status" >&2; echo 'job data did not move' >&2; exit 1; }
  sleep 2
done
echo 'left by a job' >"$drive/jobs/good-runner/host/leftover"
if [ -c /dev/kvm ]; then
  grep -F "firecracker-storage set '$drive/jobs'" "$work/set"
  # Moving back and giving the drive up name the administrator's step too. The
  # agent is stopped, so the requests are only written, and then taken away.
  sudo systemctl stop good-runner.service
  "$agent" storage builtin | grep -F 'firecracker-storage builtin'
  "$agent" storage abandon --yes | grep -F 'firecracker-storage builtin'
  rm "$HOME/.local/state/good-runner/storage.request.json"
  # pkexec needs a desktop; this is the same command without it.
  sudo /usr/local/lib/good-runner/good-runner firecracker-storage set "$drive/jobs"
  sudo touch "$drive/good-runner-vm/leftover"
fi

# Quitting and opening again, connected and with job data on the drive.
sudo systemctl start good-runner.service
xvfb-run -a dbus-run-session -- packaging/test-quit.sh /usr/lib/good-runner/good-runner-app
# Set up before there was a way to quit: the app has root run this once. The same
# units come out, and it can be run again.
units=/etc/systemd/system
cat "$units/good-runner-open.path" "$units/good-runner.service.d/quit.conf" >"$work/units"
"$agent" quit-units | sudo sh -s "$HOME"
cat "$units/good-runner-open.path" "$units/good-runner.service.d/quit.conf" | cmp - "$work/units"
systemd-analyze verify good-runner.service good-runner-open.path
# The same for staying awake: the app has root run it on an older install.
systemctl is-active good-runner-awake.path
cat "$units/good-runner-awake.path" "$units/good-runner-awake.service" "$units/good-runner.service.d/awake.conf" >"$work/awake"
"$agent" awake-units | sudo sh -s "$HOME"
cat "$units/good-runner-awake.path" "$units/good-runner-awake.service" "$units/good-runner.service.d/awake.conf" | cmp - "$work/awake"
systemd-analyze verify good-runner-awake.path good-runner-awake.service

sudo apt-get purge -y good-runner | tee "$work/purge"
grep -F "Removed job data from $drive/jobs/good-runner" "$work/purge"
test ! -e "$drive/jobs/good-runner"
sudo test ! -e "$drive/good-runner-vm"
test "$(cat "$drive/jobs/neighbour.txt")" = 'the donor keeps this'
sudo umount "$drive"
sudo rmdir "$drive"
for unit in good-runner-awake.path good-runner-awake.service good-runner-open.path good-runner.service good-runner-firecracker.service; do
  if systemctl is-active "$unit" >/dev/null 2>&1; then echo "$unit is still running" >&2; exit 1; fi
done
test ! -e "$units/good-runner.service.d"
test ! -e "$units/good-runner-open.path"
test ! -e "$units/good-runner-awake.path"
test ! -e "$units/good-runner-awake.service"
test ! -e "$HOME/.local/share/good-runner"
test ! -e /usr/lib/good-runner

# Links a donor's job can plant in the middle of the paths removal takes, into
# folders only root can write. Removing and purging must leave all behind them.
victim=$(sudo mktemp -d /var/lib/gr-victim.XXXXXXXX)
sudo chmod 755 "$victim"
sudo mkdir -p "$victim/share/bin" "$victim/share/app" "$victim/state/good-runner"
sudo touch "$victim/share/bin/keep" "$victim/share/app/keep" "$victim/state/good-runner/keep"
survived() {
  for kept in share/bin share/app state/good-runner; do
    sudo test -e "$victim/$kept/keep" || { echo "$1 deleted $victim/$kept through the donor's link" >&2; exit 1; }
  done
}
sudo apt-get install -y "$work/good-runner.deb"
sudo install -d /etc/good-runner
id -un | sudo tee /etc/good-runner/donor >/dev/null
mkdir -p "$HOME/.local/share"
ln -s "$victim/share" "$HOME/.local/share/good-runner"
if [ -e "$HOME/.local/state" ]; then mv "$HOME/.local/state" "$work/state.aside"; fi
ln -s "$victim/state" "$HOME/.local/state"
sudo apt-get remove -y good-runner
survived remove
sudo apt-get purge -y good-runner
survived purge
# Purge takes a link that sits where its own folder was; the other one stays.
rm -f "$HOME/.local/share/good-runner" "$HOME/.local/state"
if [ -e "$work/state.aside" ]; then mv "$work/state.aside" "$HOME/.local/state"; fi
sudo rm -rf "$victim"
echo 'Debian package installs, waits to be connected and removes cleanly.'
