#!/usr/bin/env bash
set -euo pipefail

platform="${1:-}"
mode="${2:-engine}"
case "$mode" in engine|host) ;; *) echo "mode must be engine or host" >&2; exit 2 ;; esac
case "$platform" in
  macos-15|windows-2025) ;;
  *) echo "usage: bash scripts/path-native.sh macos-15|windows-2025" >&2; exit 2 ;;
esac
repo="${GOOD_RUNNER_REPO:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
ref="${PATH_REF:-main}"
nonce="gr-native-$(date +%s)-$$-${RANDOM}"
label="good-runner/native/${nonce}"
runner_name="gr-${nonce}"
secret="GR_JIT_$(date +%s)_$$_${RANDOM}"
runner_id=""
cleanup() {
  gh secret delete "$secret" --repo "$repo" >/dev/null 2>&1 || true
  if [ -n "$runner_id" ]; then
    gh api -X DELETE "repos/${repo}/actions/runners/${runner_id}" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT
jit_json="$(gh api -X POST "repos/${repo}/actions/runners/generate-jitconfig" \
  -f "name=${runner_name}" -F runner_group_id=1 -f "labels[]=${label}")"
runner_id="$(printf '%s' "$jit_json" | jq -r '.runner.id')"
printf '%s' "$jit_json" | jq -er '.encoded_jit_config' | gh secret set "$secret" --repo "$repo"
unset jit_json
gh workflow run path.yml --repo "$repo" --ref "$ref" -f "label=${label}" -f "nonce=${nonce}" -f "native_platform=${platform}" -f "native_mode=${mode}" -f "jit_secret=${secret}"
run_id=""
for _ in $(seq 1 30); do
  run_id="$(gh run list --repo "$repo" --workflow path.yml --event workflow_dispatch --limit 30 --json databaseId,displayTitle --jq ".[] | select(.displayTitle == \"Canary ${nonce}\") | .databaseId" | head -n 1)"
  [ -z "$run_id" ] || break
  sleep 1
done
if [ -z "$run_id" ]; then
  echo "Canary run did not appear" >&2
  exit 1
fi
echo "https://github.com/${repo}/actions/runs/${run_id}"
gh run watch "$run_id" --repo "$repo" --exit-status
actual="$(gh api "repos/${repo}/actions/runs/${run_id}/jobs" --jq '.jobs[] | select(.name == "canary") | .runner_name')"
if [ "$actual" != "$runner_name" ]; then
  echo "Unexpected canary runner: ${actual}" >&2
  exit 1
fi
