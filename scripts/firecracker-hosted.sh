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
cleanup() {
  if [ -s "$run_dir/engine.log" ]; then cat "$run_dir/engine.log" >&2; fi
  if [ -n "$run_id" ]; then gh run cancel "$run_id" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1 || true; fi
  if ! sudo find "$jail_base" -mindepth 3 -maxdepth 3 -type d -name root -print -quit | grep -q .; then
    sudo rm -rf "$jail_base"
  fi
}
trap cleanup EXIT
gunzip -c "$RUNNER_TEMP/firecracker-rootfs/guest.ext4.gz" > "$run_dir/root.ext4"
install -m 0755 "$RUNNER_TEMP/firecracker-bin/firecracker" "$run_dir/firecracker"
install -m 0755 "$RUNNER_TEMP/firecracker-bin/jailer" "$run_dir/jailer"
sudo useradd --system --no-create-home --user-group grfirecracker
uid=$(id -u grfirecracker)
gid=$(id -g grfirecracker)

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

printf '%s' "${GR_FC_JIT:-}" | sudo env \
  GR_FC_DIAGNOSTIC="$diagnostic" \
  GR_FC_ROOTFS="$run_dir/root.ext4" GR_FC_KERNEL="$RUNNER_TEMP/firecracker-kernel/vmlinux" \
  GR_FC_BINARY="$run_dir/firecracker" GR_FC_JAILER="$run_dir/jailer" \
  GR_FC_JAIL_BASE="$jail_base" GR_FC_UID="$uid" GR_FC_GID="$gid" \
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
