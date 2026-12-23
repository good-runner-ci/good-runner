#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 IMAGE_WORKFLOW_RUN_ID" >&2
  exit 2
fi
repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
run_id=$1
run=$(gh run view "$run_id" --repo "$repo" --json status,conclusion,jobs)
if ! jq -e '.status == "completed" and .conclusion == "success"' <<< "$run" >/dev/null; then
  echo 'The artifact workflow must finish successfully before requesting JIT configuration.' >&2
  exit 1
fi
config_job=$(jq -er '.jobs[] | select(.name == "Check Firecracker canary configuration" and .conclusion == "success") | .databaseId' <<< "$run")
previous_attempt=$(gh api "repos/$repo/actions/runs/$run_id" --jq .run_attempt)
nonce="$(date +%s)-$$-$RANDOM"
label="good-runner/linux-x64/$nonce"
runner_name="gr-fc-$nonce"
runner_id=''
cleanup() {
  gh secret delete GR_FC_JIT --repo "$repo" >/dev/null 2>&1 || true
  gh secret delete GR_FC_LABEL --repo "$repo" >/dev/null 2>&1 || true
  if [ -n "$runner_id" ]; then
    gh api --method DELETE "repos/$repo/actions/runners/$runner_id" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

jit_json=$(gh api --method POST "repos/$repo/actions/runners/generate-jitconfig" \
  -f "name=$runner_name" -F runner_group_id=1 -f "labels[]=$label")
runner_id=$(jq -er '.runner.id' <<< "$jit_json")
jit=$(jq -er '.encoded_jit_config' <<< "$jit_json")
unset jit_json
printf '%s' "$jit" | gh secret set GR_FC_JIT --repo "$repo"
unset jit
printf '%s' "$label" | gh secret set GR_FC_LABEL --repo "$repo"
gh run rerun "$run_id" --repo "$repo" --job "$config_job"
gh run watch "$run_id" --repo "$repo" --exit-status
attempt=$(gh api "repos/$repo/actions/runs/$run_id" --jq .run_attempt)
if [ "$attempt" -le "$previous_attempt" ]; then
  echo 'The rerun did not start; no canary result was observed.' >&2
  exit 1
fi
job_id=$(gh run view "$run_id" --repo "$repo" --json jobs \
  --jq '.jobs[] | select(.name == "Firecracker Linux x64 canary" and .conclusion == "success") | .databaseId')
if [ -z "$job_id" ]; then
  echo 'The Firecracker canary did not succeed.' >&2
  exit 1
fi
gh run view --repo "$repo" --job "$job_id" --log | grep -F 'Canary passed:'
