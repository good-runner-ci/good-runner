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
run_id=''
helper_pid=''
cleanup() {
  if [ -s "$run_dir/engine.log" ]; then cat "$run_dir/engine.log" >&2; fi
  if [ -s "$run_dir/helper.log" ]; then cat "$run_dir/helper.log" >&2; fi
  if [ -n "$helper_pid" ]; then sudo pkill -TERM -P "$helper_pid" 2>/dev/null || true; fi
  if [ -n "$run_id" ]; then gh run cancel "$run_id" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1 || true; fi
  if ! sudo find "$jail_base" -mindepth 3 -maxdepth 3 -type d -name root -print -quit | grep -q .; then
    sudo rm -rf "$jail_base"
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
  --socket "$socket" --guest "$guest_dir" --jail "$jail_base" --lib "$lib_dir" > "$run_dir/helper.log" 2>&1 &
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
printf '%s' "${GR_FC_JIT:-}" | env \
  GR_FC_DIAGNOSTIC="$diagnostic" \
  GR_FC_SOCKET="$socket" GR_FC_GUEST='canary canary' \
  GR_FC_OBSERVED_IP="${GR_FC_OBSERVED_IP:-93.184.216.34}" \
  GR_FC_TEST_HOST="$host_ip" GR_FC_TEST_LAN="$lan_ip" GR_FC_LEASE="${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}" \
  GR_FC_REPO="$GITHUB_REPOSITORY" "$run_dir/canary" 2> "$run_dir/engine.log"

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
if sudo find "$jail_base" -mindepth 3 -maxdepth 3 -type d -name root -print -quit | grep -q .; then
  echo 'a Firecracker jail remains' >&2
  exit 1
fi
if pgrep -u "$uid" -x firecracker >/dev/null; then
  echo 'a Firecracker process remains' >&2
  exit 1
fi
if sudo ip netns list | grep -q '^gr-'; then
  echo 'a Firecracker network namespace remains' >&2
  exit 1
fi
if [ "$diagnostic" = 1 ]; then
  echo 'Firecracker guest pool diagnostic passed.'
else
  echo "Canary passed: https://github.com/${GITHUB_REPOSITORY}/actions/runs/${run_id}"
  run_id=''
fi
