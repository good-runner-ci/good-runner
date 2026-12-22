#!/usr/bin/env bash
set -euo pipefail

mode="engine"
if [ "${1:-}" = "--hosted" ]; then
  mode="hosted"
elif [ "$#" -gt 0 ]; then
  echo "usage: bash scripts/path.sh [--hosted]" >&2
  exit 2
fi

repo="${GOOD_RUNNER_REPO:-}"
if [ -z "$repo" ]; then
  repo="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
fi

ref="${PATH_REF:-main}"
path_miss="${PATH_MISS:-0}"
run_id_num="$(date +%s)$$"
nonce="gr-${run_id_num}-${RANDOM}"
runner_name="gr-${nonce}"
label="good-runner/linux-arm64/${run_id_num}/${nonce}"

runner_id=""
run_id=""
engine_pid=""
tmp_dir="$(mktemp -d)"

cleanup() {
  if [ -n "$engine_pid" ] && kill -0 "$engine_pid" 2>/dev/null; then
    kill "$engine_pid" 2>/dev/null || true
    wait "$engine_pid" 2>/dev/null || true
  fi
  if [ -n "$run_id" ]; then
    status_now="$(gh api "repos/${repo}/actions/runs/${run_id}" --jq .status 2>/dev/null || echo "")"
    if [ "$status_now" = "queued" ] || [ "$status_now" = "in_progress" ] || [ "$status_now" = "waiting" ]; then
      gh run cancel "$run_id" --repo "$repo" >/dev/null 2>&1 || true
    fi
  fi
  if [ -n "$runner_id" ]; then
    gh api -X DELETE "repos/${repo}/actions/runners/${runner_id}" >/dev/null 2>&1 || true
  fi
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

has_engine=0
if [ -f "cmd/gr_engine/main.iyi" ]; then
  has_engine=1
fi

jit_config=""
engine_bin=""
if [ "$mode" = "engine" ]; then
  if [ "$has_engine" = "1" ]; then
    if ! command -v iyi >/dev/null 2>&1; then
      echo "iyi compiler not found in PATH" >&2
      exit 1
    fi
    engine_bin="${tmp_dir}/gr-engine"
    echo "Building gr-engine for linux-arm64..."
    mkdir -p "${tmp_dir}/obj"
    iyi build --cross-compile --target aarch64-linux-gnu --emit=obj -o "${tmp_dir}/obj/gr-engine" cmd/gr_engine/main.iyi
    container run --rm -i \
      -v "${tmp_dir}:/work" \
      ubuntu:24.04 \
      sh -c 'cc -static /work/obj/*.o -o /work/gr-engine'
  else
    echo "cmd/gr_engine/main.iyi not present yet (S0 scaffold); skipping engine build and container start."
  fi

  echo "Requesting JIT runner config for ${repo} with label ${label}..."
  jit_json="$(gh api -X POST "repos/${repo}/actions/runners/generate-jitconfig" \
    -f "name=${runner_name}" \
    -F "runner_group_id=1" \
    -f "labels[]=${label}")"
  runner_id="$(printf '%s' "$jit_json" | jq -r '.runner.id')"
  jit_config="$(printf '%s' "$jit_json" | jq -r '.encoded_jit_config')"
  if [ -z "$jit_config" ] || [ "$jit_config" = "null" ]; then
    echo "failed to obtain encoded_jit_config" >&2
    exit 1
  fi
fi

before_id="$(gh api "repos/${repo}/actions/workflows/path.yml/runs?per_page=1" --jq '.workflow_runs[0].id // 0')"
echo "Dispatching path.yml on ${repo} (${ref})..."
if [ "$mode" = "engine" ]; then
  gh workflow run path.yml --repo "$repo" --ref "$ref" -f "label=${label}" -f "nonce=${nonce}"
else
  gh workflow run path.yml --repo "$repo" --ref "$ref" -f "nonce=${nonce}"
fi

for _ in $(seq 1 30); do
  run_id="$(gh api "repos/${repo}/actions/workflows/path.yml/runs?event=workflow_dispatch&per_page=10" \
    --jq ".workflow_runs | map(select(.id > ${before_id})) | .[0].id // empty")"
  if [ -n "$run_id" ]; then
    break
  fi
  sleep 1
done

if [ -z "$run_id" ]; then
  echo "dispatched workflow run did not appear within 30s" >&2
  exit 1
fi

run_url="$(gh api "repos/${repo}/actions/runs/${run_id}" --jq .html_url)"
echo "Dispatched run ${run_id}: ${run_url}"

if [ "$mode" = "engine" ] && [ "$has_engine" = "1" ] && [ "$path_miss" != "1" ]; then
  echo "Starting gr-engine in temporary Apple container..."
  printf '%s' "$jit_config" | container run --rm -i \
    -v "${tmp_dir}:/opt/gr:ro" \
    ubuntu:24.04 \
    /opt/gr/gr-engine run --work /tmp/work --tools /tmp/tools \
    >"${tmp_dir}/engine.log" 2>&1 &
  engine_pid="$!"
fi

default_wait=180
if [ "$mode" = "engine" ] && { [ "$has_engine" = "0" ] || [ "$path_miss" = "1" ]; }; then
  default_wait=30
fi
wait_seconds="${PATH_WAIT_SECONDS:-$default_wait}"

deadline=$(( $(date +%s) + wait_seconds ))
status=""
conclusion=""
while [ "$(date +%s)" -lt "$deadline" ]; do
  run_meta="$(gh api "repos/${repo}/actions/runs/${run_id}")"
  status="$(printf '%s' "$run_meta" | jq -r .status)"
  conclusion="$(printf '%s' "$run_meta" | jq -r '.conclusion // ""')"
  if [ "$status" = "completed" ]; then
    break
  fi
  sleep 2
done

if [ "$status" != "completed" ]; then
  echo "no runner picked up the job (run_id=${run_id}, status=${status}, url=${run_url})" >&2
  exit 1
fi

if [ "$conclusion" != "success" ]; then
  echo "canary run failed (run_id=${run_id}, conclusion=${conclusion}, url=${run_url})" >&2
  exit 1
fi

jobs_json="$(gh api "repos/${repo}/actions/runs/${run_id}/jobs")"
actual_runner="$(printf '%s' "$jobs_json" | jq -r '.jobs[0].runner_name // ""')"
if [ "$mode" = "engine" ] && [ "$actual_runner" != "$runner_name" ]; then
  echo "runner_name mismatch: expected ${runner_name}, got ${actual_runner}" >&2
  exit 1
fi

log_text="$(gh run view "$run_id" --repo "$repo" --log)"
if ! printf '%s' "$log_text" | grep -Fq "good-runner-canary nonce=${nonce}"; then
  echo "canary nonce missing from GitHub log" >&2
  exit 1
fi
if ! printf '%s' "$log_text" | grep -Fq "commit="; then
  echo "checked-out commit missing from GitHub log" >&2
  exit 1
fi
if ! printf '%s' "$log_text" | grep -Eq "engine_rev=[^[:space:]]+" || printf '%s' "$log_text" | grep -Fq "engine_rev=unknown"; then
  echo "engine revision missing from GitHub log" >&2
  exit 1
fi

echo "Canary passed: ${run_url} (runner=${actual_runner})"
