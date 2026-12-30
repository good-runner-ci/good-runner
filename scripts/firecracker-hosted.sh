#!/usr/bin/env bash
set -euo pipefail

diagnostic=${GR_FC_DIAGNOSTIC:-0}
: "${GITHUB_REPOSITORY:?missing repository}"
if [ "$diagnostic" != 1 ]; then
  : "${GR_FC_JIT:?missing JIT configuration}"
  : "${GR_FC_LABEL:?missing canary label}"
  : "${GITHUB_HEAD_REF:?missing pull request branch}"
  : "${GH_TOKEN:?missing GitHub token}"
fi

if [ ! -c /dev/kvm ]; then
  echo '/dev/kvm is unavailable on this runner' >&2
  exit 1
fi
route=$(ip -4 route show default | head -n 1)
host_if=$(printf '%s\n' "$route" | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')
lan_ip=$(printf '%s\n' "$route" | awk '{for(i=1;i<=NF;i++) if($i=="via") {print $(i+1); exit}}')
host_ip=$(ip -4 -o addr show dev "$host_if" | awk '{split($4,a,"/"); print a[1]; exit}')
test -n "$host_ip" && test -n "$lan_ip"

run_dir="$RUNNER_TEMP/gr-firecracker"
mkdir -p "$run_dir"
jail_base=$(mktemp -d /tmp/grfc.XXXXXXXX)
# The diagnostic uses the installed jail folder, which is where a chosen drive
# is mounted, and stands in for that drive with a loopback disk.
jail="$jail_base"
drive="$jail_base/GR Store"
if [ "$diagnostic" = 1 ]; then jail=/var/lib/good-runner/jail; fi
run_id=''
helper_pid=''
cleanup() {
  for log in "$run_dir"/*.log; do
    if [ -s "$log" ]; then echo "== ${log##*/}" >&2; cat "$log" >&2; fi
  done
  if [ -n "$helper_pid" ]; then sudo pkill -TERM -P "$helper_pid" 2>/dev/null || true; fi
  if [ -n "$run_id" ]; then gh run cancel "$run_id" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1 || true; fi
  if [ "$diagnostic" = 1 ]; then
    sudo umount "$jail" 2>/dev/null || true
    sudo umount "$drive" 2>/dev/null || true
    sudo rm -f /etc/good-runner/storage
  fi
  if ! sudo find "$jail" -mindepth 3 -maxdepth 3 -type d -name root -print -quit | grep -q .; then
    sudo rm -rf --one-file-system "$jail_base"
  fi
}
trap cleanup EXIT
# The helper's root-owned layout. A release installs the guest only from a signed
# manifest; this canary writes the same files and marker directly.
guest_dir="$jail_base/guest"
lib_dir="$jail_base/lib"
socket="$jail_base/helper.sock"
sudo install -d -m 0755 "$guest_dir" "$lib_dir"
chmod 755 "$jail_base"
gunzip -c "$RUNNER_TEMP/firecracker-rootfs/guest.ext4.gz" | sudo dd of="$guest_dir/rootfs.ext4" bs=1M iflag=fullblock conv=sparse status=none
sudo install -m 0644 "$RUNNER_TEMP/firecracker-kernel/vmlinux" "$guest_dir/vmlinux"
echo 'canary canary' | sudo tee "$guest_dir/installed" >/dev/null
sudo install -m 0755 "$RUNNER_TEMP/firecracker-bin/firecracker" "$RUNNER_TEMP/firecracker-bin/jailer" "$lib_dir/"
sudo install -m 0755 "$RUNNER_TEMP/firecracker-canary/good-runner" "$lib_dir/good-runner"
sudo useradd --system --no-create-home --user-group grfirecracker
uid=$(id -u grfirecracker)
gid=$(id -g grfirecracker)
sudo "$lib_dir/good-runner" firecracker-helper --owner "$(id -u)" --vm-uid "$uid" --vm-gid "$gid" \
  --socket "$socket" --guest "$guest_dir" --jail "$jail" --lib "$lib_dir" > "$run_dir/helper.log" 2>&1 &
helper_pid=$!
for _ in $(seq 100); do
  if [ -S "$socket" ] && [ -O "$socket" ]; then break; fi
  sleep 0.1
done
test -S "$socket" && test -O "$socket"

if [ -z "${GR_FC_OBSERVED_IP:-}" ]; then
  echo 'No observed public IP supplied; router-hairpin refusal is not exercised.'
fi
if [ "$diagnostic" != 1 ]; then
run_url=$(gh workflow run path.yml --repo "$GITHUB_REPOSITORY" --ref "$GITHUB_HEAD_REF" \
  -f "label=$GR_FC_LABEL" -f "nonce=$GR_FC_LABEL" -f sandbox_checks=true \
  -f "test_host=$host_ip" -f "test_lan=$lan_ip")
case "$run_url" in
  "https://github.com/${GITHUB_REPOSITORY}/actions/runs/"*) run_id=${run_url##*/} ;;
  *) echo 'Workflow dispatch did not return a run URL.' >&2; exit 1 ;;
esac
case "$run_id" in *[!0-9]*|'') echo 'Invalid workflow run ID.' >&2; exit 1 ;; esac
echo "$run_url"
fi

# Unprivileged, like the agent on a donor machine.
canary() {
  printf '%s' "${GR_FC_JIT:-}" | env \
    GR_FC_DIAGNOSTIC="$diagnostic" \
    GR_FC_SOCKET="$socket" GR_FC_GUEST='canary canary' \
    GR_FC_OBSERVED_IP="${GR_FC_OBSERVED_IP:-93.184.216.34}" \
    GR_FC_TEST_HOST="$host_ip" GR_FC_TEST_LAN="$lan_ip" GR_FC_LEASE="${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}" \
    GR_FC_REPO="$GITHUB_REPOSITORY" "$run_dir/canary"
}
canary 2> "$run_dir/engine.log"

if [ "$diagnostic" != 1 ]; then
for denial in host lan metadata port25; do
  if ! grep -Fq "egress denied $denial: " "$run_dir/engine.log"; then
    echo "host relay did not record $denial denial" >&2
    exit 1
  fi
done
gh run watch "$run_id" --repo "$GITHUB_REPOSITORY" --exit-status
log=$(gh run view "$run_id" --repo "$GITHUB_REPOSITORY" --log)
grep -Fq "good-runner-canary nonce=$GR_FC_LABEL" <<< "$log"
grep -Fq 'sandbox network checks passed' <<< "$log"
fi
fail() {
  echo "$1" >&2
  exit 1
}
no_leftovers() {
  if sudo find "$jail" -mindepth 3 -maxdepth 3 -type d -name root -print -quit | grep -q .; then
    fail 'a Firecracker jail remains'
  fi
  if pgrep -u "$uid" -x firecracker >/dev/null; then fail 'a Firecracker process remains'; fi
  if sudo ip netns list | grep -q '^gr-'; then fail 'a Firecracker network namespace remains'; fi
}
no_leftovers
if [ "$diagnostic" != 1 ]; then
  echo "Canary passed: https://github.com/${GITHUB_REPOSITORY}/actions/runs/${run_id}"
  run_id=''
  exit 0
fi
echo 'Firecracker guest pool diagnostic passed.'

# Job disks on a drive the administrator chose.
storage() { sudo "$lib_dir/good-runner" firecracker-storage "$@"; }
# Mounted as a desktop mounts a removable drive: nodev and nosuid.
attach() { sudo mount -o loop,nodev,nosuid "$image" "$drive"; }
jail_mounted() { sudo mountpoint -q "$jail"; }
# Every name, type, owner, size and change time below a folder.
snapshot() { sudo find "$1" -printf '%P %y %u %m %s %T@\n' | sort; }
# A start must be refused for the reason given, with nothing left mounted and
# nothing written where the disks would go without a drive.
refused() {
  if canary 2> "$run_dir/refused.log"; then fail "a VM started although $1"; fi
  grep -F "sandbox start failed: storage: " "$run_dir/refused.log" | grep -F "$2" \
    || fail "the refusal when $1 did not say '$2'"
  rm "$run_dir/refused.log"
  if jail_mounted; then fail "the jail stayed mounted when $1"; fi
  test -z "$(sudo ls -A "$jail")" || fail "the internal jail folder was written when $1"
}

image="$RUNNER_TEMP/gr-drive.img"
truncate -s 16G "$image"
# The donor owns the drive's root, so may rename anything in it.
mkfs.ext4 -q -F -E root_owner="$(id -u):$(id -g)" "$image"
mkdir "$drive"
attach
folder="$drive/good-runner-vm"
config=/etc/good-runner/storage
mkdir "$drive/jobs here"
storage set "$drive/jobs here"
test "$(sudo stat -c '%u %a' "$config")" = '0 600' || fail 'the storage record is not root only'
test "$(sudo stat -c '%u %a' "$folder")" = '0 700' || fail 'the folder on the drive is not root only'
if jail_mounted; then fail 'choosing a drive left the jail mounted'; fi

canary 2> "$run_dir/drive.log" &
canary_pid=$!
disk_device=''
while kill -0 "$canary_pid" 2>/dev/null; do
  disk=$(sudo find "$jail" -mindepth 4 -maxdepth 4 -name rootfs.ext4 -print -quit 2>/dev/null || true)
  if [ -n "$disk" ]; then
    disk_device=$(sudo stat -c %d "$disk")
    disk_on_drive=$(sudo find "$folder" -name rootfs.ext4 -print -quit)
    jail_options=$(findmnt -no OPTIONS --mountpoint "$jail")
    break
  fi
  sleep 0.1
done
wait "$canary_pid" || fail 'the guest pool failed with job disks on the drive'
test -n "$disk_device" || fail 'the job disk was never seen'
test "$disk_device" = "$(stat -c %d "$drive")" || fail 'the job disk was not on the drive'
test -n "$disk_on_drive" || fail 'the job disk was not under the folder on the drive'
case ",$jail_options," in
  *,nodev,* | *,noexec,*) fail "the jail refuses devices or programs: $jail_options" ;;
esac
no_leftovers
echo "Guest pool passed with the job disk on the drive (jail: $jail_options)."

if jail_mounted; then fail 'the jail stayed mounted with no VM running'; fi
sudo umount "$drive"
for _ in $(seq 50); do
  [ -z "$(sudo losetup -j "$image")" ] && break
  sleep 0.1
done
test -z "$(sudo losetup -j "$image")" || fail 'something still holds the drive'
test -z "$(sudo ls -A "$jail")" || fail 'the internal jail folder is not empty'
echo 'The idle drive unmounted cleanly.'

refused 'the drive was gone' 'is not connected'
echo 'Refused with the drive gone; the internal jail folder stayed empty.'

attach
sudo touch "$folder/untouched"
marker=$(sudo cat "$folder/storage-id")
recorded=$(sudo cat "$config")
# What a donor can do: swap the folder for a link to one that would otherwise
# pass, on the same drive or elsewhere.
mv "$folder" "$drive/kept"
ln -s kept "$folder"
before=$(snapshot "$drive/kept")
refused 'a link was planted on the drive' 'is not a folder on that drive'
if storage set "$drive"; then fail 'set accepted a planted link'; fi
test "$(snapshot "$drive/kept")" = "$before" || fail 'something was written through the planted link'

sudo install -d -m 0700 "$jail_base/decoy"
sudo touch "$jail_base/decoy/untouched"
before=$(snapshot "$jail_base/decoy")
rm "$folder"
ln -s "$jail_base/decoy" "$folder"
refused 'a link led off the drive' 'is not a folder on that drive'
if storage set "$drive"; then fail 'set accepted a link off the drive'; fi
test "$(snapshot "$jail_base/decoy")" = "$before" || fail 'something was written through the link off the drive'

rm "$folder"
mkdir -m 700 "$folder"
touch "$folder/untouched"
before=$(snapshot "$folder")
refused 'the folder was the donor'\''s' 'is not owned by root'
if storage set "$drive"; then fail 'set accepted a folder the donor owns'; fi
test "$(snapshot "$folder")" = "$before" || fail 'something was written in the donor'\''s folder'

rm -r "$folder"
mv "$drive/kept" "$folder"
printf '%032d\n' 0 | sudo tee "$folder/storage-id" >/dev/null
before=$(snapshot "$folder")
refused 'the marker was wrong' 'does not carry this drive'\''s marker'
if storage set "$drive"; then fail 'set accepted a wrong marker'; fi
test "$(snapshot "$folder")" = "$before" || fail 'something was written beside a wrong marker'
test "$(sudo cat "$config")" = "$recorded" || fail 'a refused set changed the storage record'
echo 'Planted links, a donor folder and a wrong marker were each refused with nothing written.'

echo "$marker" | sudo tee "$folder/storage-id" >/dev/null
canary 2> "$run_dir/restored.log" || fail 'the guest pool failed once the folder was put right'
if sudo test -e "$folder/untouched"; then fail 'leftovers were not wiped after the bind'; fi

storage builtin
if sudo test -e "$config"; then fail 'builtin kept the storage record'; fi
if sudo test -e "$folder"; then fail 'builtin left the folder on the drive'; fi

storage set "$drive"
sudo umount "$drive"
storage builtin
if sudo test -e "$config"; then fail 'builtin kept the record of a drive that was away'; fi
canary 2> "$run_dir/builtin.log" || fail 'the guest pool failed back on the internal disk'
no_leftovers
echo 'Back on the internal disk, with the drive present and with it away.'

# Stand-ins that act at one exact moment, around the real program.
shims="$run_dir/shims"
flags="$run_dir/flags"
mkdir "$shims" "$flags"
shim() { # PROGRAM BEFORE AFTER
  local real
  real=$(sudo sh -c "command -v $1")
  printf '#!/bin/sh\n%s\n%s "$@"\nstatus=$?\n%s\nexit "$status"\n' "$2" "$real" "$3" > "$shims/$1"
  chmod 755 "$shims/$1"
}
# The mount path changes after `set` has read it, before root writes anything.
shim blkid '' "if [ -f '$flags/swap' ]; then sh '$flags/swap' >&2; rm -f '$flags/swap'; fi"
swapped_set() {
  if sudo env "PATH=$shims:$PATH" "$lib_dir/good-runner" firecracker-storage set "$drive"; then
    fail "set accepted a drive that $1"
  fi
  test ! -e "$flags/swap" || fail 'the mount path was never changed'
  if sudo test -e "$config"; then fail "set recorded a drive that $1"; fi
}
attach
printf 'umount -l "%s"\n' "$drive" > "$flags/swap"
swapped_set 'went away'
test -z "$(sudo ls -A "$drive")" || fail 'root wrote where the drive had been'
attach
elsewhere="$jail_base/elsewhere"
mkdir "$elsewhere"
printf 'umount -l "%s" && rmdir "%s" && ln -s "%s" "%s"\n' "$drive" "$drive" "$elsewhere" "$drive" > "$flags/swap"
swapped_set 'a link replaced'
test -z "$(sudo ls -A "$elsewhere")" || fail 'root wrote through a link put in place of the mount'
rm "$drive"
mkdir "$drive"
echo 'A mount path changed under `set` was refused with nothing written.'

# A stop that fails on a lost drive while another VM is starting.
attach
storage set "$drive"
shim resize2fs "if [ -f '$flags/hold' ]; then : > '$flags/held'; while [ -f '$flags/hold' ]; do sleep 0.1; done; fi" ''
shim ip "if [ -f '$flags/keep-netns' ] && [ \"\$1 \$2\" = 'netns delete' ]; then exit 1; fi" ''
rm "$shims/blkid"
sudo pkill -TERM -P "$helper_pid" || true
wait "$helper_pid" 2>/dev/null || true
socket="$jail_base/held.sock"
sudo env "PATH=$shims:$PATH" "$lib_dir/good-runner" firecracker-helper --owner "$(id -u)" --vm-uid "$uid" --vm-gid "$gid" \
  --socket "$socket" --guest "$guest_dir" --jail "$jail" --lib "$lib_dir" > "$run_dir/held-helper.log" 2>&1 &
helper_pid=$!
for _ in $(seq 100); do
  if [ -S "$socket" ] && [ -O "$socket" ]; then break; fi
  sleep 0.1
done
ask() {
  node -e 'const s = require("net").connect(process.argv[1]); let said = ""; s.setTimeout(120000, () => process.exit(1)); s.on("data", (d) => { said += d }); s.on("end", () => process.stdout.write(said)); s.write(process.argv[2] + "\n")' "$socket" "$1"
}
reply=$(ask 'start held-a 1 512 8192')
test "$reply" = ok || fail "the first VM did not start: $reply"
touch "$flags/hold"
ask 'start held-b 1 512 8192' > "$run_dir/held-b.reply" &
second=$!
for _ in $(seq 600); do
  [ -f "$flags/held" ] && break
  sleep 0.1
done
test -f "$flags/held" || fail 'the second start was never held'
sudo umount -l "$drive"
touch "$flags/keep-netns"
reply=$(ask 'stop held-a')
case $reply in
  err*) ;;
  *) fail "the stop was meant to fail, and said $reply" ;;
esac
jail_mounted || fail 'a failed stop let the drive go under a starting VM'
storage builtin
jail_mounted || fail 'builtin let the drive go under a starting VM'
rm "$flags/keep-netns" "$flags/hold"
wait "$second" || fail 'the held start never answered'
test "$(cat "$run_dir/held-b.reply")" = ok || fail "the held start failed: $(cat "$run_dir/held-b.reply")"
for lease in held-a held-b; do
  reply=$(ask "stop $lease")
  test "$reply" = ok || fail "$lease did not stop: $reply"
done
if jail_mounted; then fail 'the lost drive was not let go once nothing ran'; fi
test -z "$(sudo ls -A "$jail")" || fail 'the internal jail folder was written'
no_leftovers
echo 'A failed stop on a lost drive left the mount under the start in flight.'
