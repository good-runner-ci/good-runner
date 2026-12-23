#!/usr/bin/env bash
set -euo pipefail

mode="engine"
workflow_file="path.yml"
if [ "${1:-}" = "--macos" ]; then
  mode="macos"
elif [ "${1:-}" = "--hosted" ]; then
  mode="hosted"
elif [ "${1:-}" = "--secret" ]; then
  mode="secret"
  workflow_file="path-secret.yml"
elif [ "${1:-}" = "--local-action" ]; then
  mode="local-action"
elif [ "${1:-}" = "--live-console" ]; then
  mode="live-console"
elif [ "${1:-}" = "--timeout" ]; then
  mode="timeout"
elif [ "${1:-}" = "--annotations" ]; then
  mode="annotations"
elif [ "${1:-}" = "--expressions" ]; then
  mode="expressions"
elif [ "${1:-}" = "--composite" ]; then
  mode="composite"
elif [ "${1:-}" = "--hashfiles" ]; then
  mode="hashfiles"
elif [ "${1:-}" = "--e3" ]; then
  mode="e3"
elif [ "$#" -gt 0 ]; then
  echo "usage: bash scripts/path.sh [--macos|--hosted|--secret|--local-action|--live-console|--timeout|--annotations|--expressions|--composite|--hashfiles|--e3]" >&2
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
runner_name2="${runner_name}-second"
label="good-runner/linux-arm64/${run_id_num}/${nonce}"
if [ "$mode" = "macos" ]; then
  label="good-runner/macos-arm64/${run_id_num}/${nonce}"
fi

runner_id=""
runner_id2=""
run_id=""
engine_pid=""
engine_pid2=""
tmp_dir="$(mktemp -d)"
guest_image="good-runner-path-${run_id_num}:local"
guest_lease="path-${nonce}"
guest_lease2="path-${nonce}-second"

cleanup() {
  if [ -n "$engine_pid" ] && kill -0 "$engine_pid" 2>/dev/null; then
    kill "$engine_pid" 2>/dev/null || true
    wait "$engine_pid" 2>/dev/null || true
  fi
  if [ -n "$engine_pid2" ] && kill -0 "$engine_pid2" 2>/dev/null; then
    kill "$engine_pid2" 2>/dev/null || true
    wait "$engine_pid2" 2>/dev/null || true
  fi
  if [ "$mode" = "macos" ] && [ -n "${GOOD_RUNNER_VZ_STATE:-}" ] && [ -n "${GOOD_RUNNER_VZ_HELPER:-}" ]; then
    for dir in "$GOOD_RUNNER_VZ_STATE"/run/gr-*; do
      [ -f "$dir/lease.json" ] || continue
      if jq -e --arg lease "$guest_lease" '.lease_id == $lease' "$dir/lease.json" >/dev/null; then
        "$GOOD_RUNNER_VZ_HELPER" cleanup --run "$dir" --sock "/tmp/gr-vz-$(basename "$dir")" || true
      fi
    done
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
  if [ -n "$runner_id2" ]; then
    gh api -X DELETE "repos/${repo}/actions/runners/${runner_id2}" >/dev/null 2>&1 || true
  fi
  if [ "$mode" != "hosted" ] && [ "$mode" != "macos" ] && [ "$path_miss" != "1" ]; then
    container ls --all --format json 2>/dev/null | jq -r --arg lease "$guest_lease" --arg lease2 "$guest_lease2" '.[] | select(.configuration.labels["good-runner.lease"] == $lease or .configuration.labels["good-runner.lease"] == $lease2) | .id' | while IFS= read -r id; do
      container delete --force "$id" >/dev/null 2>&1 || true
    done
    container image delete "$guest_image" >/dev/null 2>&1 || true
  fi
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

find_iyi() {
  if command -v iyi >/dev/null 2>&1; then
    command -v iyi
    return 0
  fi
  if [ -x /tmp/iyi022/bin/iyi ]; then
    echo /tmp/iyi022/bin/iyi
    return 0
  fi
  return 1
}

ensure_node_bundle() {
  local cache_dir="${TMPDIR:-/tmp}/good-runner-node24-arm64"
  local node_ver="v24.14.1"
  local tgz="${cache_dir}/node-${node_ver}-linux-arm64.tar.xz"
  local bin_dir="${cache_dir}/node-${node_ver}-linux-arm64"
  if [ -x "${bin_dir}/bin/node" ]; then
    echo "$bin_dir"
    return 0
  fi
  mkdir -p "$cache_dir"
  if [ ! -f "$tgz" ]; then
    echo "Downloading Node ${node_ver} linux-arm64 for container action runtime..." >&2
    curl -fsSL "https://nodejs.org/dist/${node_ver}/node-${node_ver}-linux-arm64.tar.xz" -o "$tgz"
  fi
  tar -xJf "$tgz" -C "$cache_dir"
  echo "$bin_dir"
}

has_engine=0
if [ -f "cmd/gr_engine/main.iyi" ]; then
  has_engine=1
fi

jit_config=""
node_dir=""
if [ "$mode" != "hosted" ]; then
  if [ "$has_engine" = "1" ]; then
    if [ "$path_miss" != "1" ]; then
      iyi_bin="$(find_iyi || true)"
      if [ -z "$iyi_bin" ]; then
        echo "iyi compiler not found in PATH" >&2
        exit 1
      fi
      "$iyi_bin" build cmd/gr_engine/path_guest.iyi -o "${tmp_dir}/path-guest" --no-color
      if [ "$mode" = "macos" ]; then
        : "${GOOD_RUNNER_VZ_HELPER:?set GOOD_RUNNER_VZ_HELPER}"
        : "${GOOD_RUNNER_VZ_RECIPE:?set GOOD_RUNNER_VZ_RECIPE}"
        : "${GOOD_RUNNER_VZ_TOOLS:?set GOOD_RUNNER_VZ_TOOLS}"
        : "${GOOD_RUNNER_VZ_STATE:?set GOOD_RUNNER_VZ_STATE}"
        recipe_digest="$(shasum -a 256 "$GOOD_RUNNER_VZ_RECIPE" | awk '{print $1}')"
        guest_image="goodrunner.dev/macos-arm64@sha256:${recipe_digest}"
      else
        echo "Building the isolated Linux guest..."
        "$iyi_bin" build --cross-compile --target aarch64-linux-gnu -o "${tmp_dir}/gr-engine" cmd/gr_engine/main.iyi
        mkdir -p "${tmp_dir}/image/.build"
        container run --rm -v "${tmp_dir}:/opt/gr" ubuntu:24.04 sh -c '
          export DEBIAN_FRONTEND=noninteractive
          apt-get update -qq && apt-get install -y -qq gcc libc6-dev >/dev/null 2>&1
          cc -static /opt/gr/gr-engine.o -o /opt/gr/image/.build/gr-engine -lm -lpthread -ldl
        '
        cp images/linux/Dockerfile "${tmp_dir}/image/Dockerfile"
        container build --arch arm64 --build-arg TARGETARCH=arm64 -t "$guest_image" "${tmp_dir}/image"
      fi
    fi
  else
    echo "cmd/gr_engine/main.iyi not present yet; skipping engine build and container start."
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
  if [ "$mode" = "e3" ]; then
    jit_json2="$(gh api -X POST "repos/${repo}/actions/runners/generate-jitconfig" \
      -f "name=${runner_name2}" -F "runner_group_id=1" -f "labels[]=${label}")"
    runner_id2="$(printf '%s' "$jit_json2" | jq -r '.runner.id')"
    jit_config2="$(printf '%s' "$jit_json2" | jq -r '.encoded_jit_config')"
    if [ -z "$jit_config2" ] || [ "$jit_config2" = "null" ]; then
      echo "failed to obtain second encoded_jit_config" >&2
      exit 1
    fi
  fi
fi

before_id="$(gh api "repos/${repo}/actions/workflows/${workflow_file}/runs?per_page=1" --jq '.workflow_runs[0].id // 0')"
echo "Dispatching ${workflow_file} on ${repo} (${ref})..."
if { [ "$mode" = "engine" ] || [ "$mode" = "macos" ]; } && [ "$path_miss" != "1" ]; then
  default_route="$(route -n get default)"
  host_if="$(printf '%s\n' "$default_route" | awk '/interface:/{print $2; exit}')"
  lan_ip="$(printf '%s\n' "$default_route" | awk '/gateway:/{print $2; exit}')"
  host_ip="$(ipconfig getifaddr "$host_if")"
  if [ -z "$host_ip" ] || [ -z "$lan_ip" ]; then
    echo "cannot determine donor interface and gateway for sandbox checks" >&2
    exit 1
  fi
  gh workflow run "$workflow_file" --repo "$repo" --ref "$ref" -f "label=${label}" -f "nonce=${nonce}" -f sandbox_checks=true -f "test_host=${host_ip}" -f "test_lan=${lan_ip}"
elif [ "$mode" = "local-action" ] || [ "$mode" = "live-console" ] || [ "$mode" = "timeout" ] || [ "$mode" = "annotations" ] || [ "$mode" = "expressions" ] || [ "$mode" = "composite" ] || [ "$mode" = "hashfiles" ] || [ "$mode" = "e3" ]; then
  gh workflow run "$workflow_file" --repo "$repo" --ref "$ref" -f "label=${label}" -f "nonce=${nonce}" -f "feature=${mode}"
elif [ "$mode" != "hosted" ]; then
  gh workflow run "$workflow_file" --repo "$repo" --ref "$ref" -f "label=${label}" -f "nonce=${nonce}"
else
  gh workflow run "$workflow_file" --repo "$repo" --ref "$ref" -f "nonce=${nonce}"
fi

for _ in $(seq 1 30); do
  run_id="$(gh api "repos/${repo}/actions/workflows/${workflow_file}/runs?event=workflow_dispatch&per_page=10" \
    --jq ".workflow_runs | map(select(.id > ${before_id} and .display_title == \"Canary ${nonce}\")) | .[0].id // empty")"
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

if [ "$mode" != "hosted" ] && [ "$has_engine" = "1" ] && [ "$path_miss" != "1" ]; then
  echo "Starting gr-engine in an isolated guest..."
  observed_ip="${GOOD_RUNNER_OBSERVED_IP:-}"
  if [ -z "$observed_ip" ]; then
    observed_ip="93.184.216.34"
    echo "No observed public IP supplied; this run does not exercise router-hairpin refusal."
  fi
  GOOD_RUNNER_PATH_MACOS="$([ "$mode" = macos ] && printf 1 || printf 0)" GOOD_RUNNER_GUEST_IMAGE="$guest_image" GOOD_RUNNER_PATH_LEASE="$guest_lease" GOOD_RUNNER_OBSERVED_IP="$observed_ip" GOOD_RUNNER_TEST_HOST="${host_ip:-}" GOOD_RUNNER_TEST_LAN="${lan_ip:-}" \
    "${tmp_dir}/path-guest" <<<"$jit_config" >"${tmp_dir}/engine.log" 2>&1 &
  engine_pid="$!"
  if [ "$mode" = "e3" ]; then
    GOOD_RUNNER_GUEST_IMAGE="$guest_image" GOOD_RUNNER_PATH_LEASE="$guest_lease2" GOOD_RUNNER_OBSERVED_IP="$observed_ip" \
      "${tmp_dir}/path-guest" <<<"$jit_config2" >"${tmp_dir}/engine2.log" 2>&1 &
    engine_pid2="$!"
  fi
fi

default_wait=300
if [ "$mode" != "hosted" ] && { [ "$has_engine" = "0" ] || [ "$path_miss" = "1" ]; }; then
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
  if [ -n "$engine_pid" ] && ! kill -0 "$engine_pid" 2>/dev/null; then
    engine_status=0
    wait "$engine_pid" || engine_status=$?
    if [ "$engine_status" != "0" ]; then
      echo "gr-engine exited early (status ${engine_status}); container output:" >&2
      cat "${tmp_dir}/engine.log" >&2 || true
      exit 1
    fi
    engine_pid=""
  fi
  if [ -n "$engine_pid2" ] && ! kill -0 "$engine_pid2" 2>/dev/null; then
    engine_status=0
    wait "$engine_pid2" || engine_status=$?
    if [ "$engine_status" != "0" ]; then
      echo "second gr-engine exited early (status ${engine_status}); container output:" >&2
      cat "${tmp_dir}/engine2.log" >&2 || true
      exit 1
    fi
    engine_pid2=""
  fi
  sleep 2
done

if [ "$status" != "completed" ]; then
  echo "no runner picked up the job (run_id=${run_id}, status=${status}, url=${run_url})" >&2
  if [ -f "${tmp_dir}/engine.log" ]; then
    cat "${tmp_dir}/engine.log" >&2
  fi
  exit 1
fi

if [ "$conclusion" != "success" ]; then
  echo "canary run failed (run_id=${run_id}, conclusion=${conclusion}, url=${run_url})" >&2
  gh run view "$run_id" --repo "$repo" --log >&2 || true
  if [ -f "${tmp_dir}/engine.log" ]; then
    echo "isolated guest output:" >&2
    cat "${tmp_dir}/engine.log" >&2
  fi
  exit 1
fi

jobs_json="$(gh api "repos/${repo}/actions/runs/${run_id}/jobs")"
actual_runner="$(printf '%s' "$jobs_json" | jq -r '[.jobs[] | select(.runner_name != null and .runner_name != "")][0].runner_name // ""')"
if [ "$mode" = "e3" ]; then
  if ! printf '%s' "$jobs_json" | jq -e --arg first "$runner_name" --arg second "$runner_name2" \
    '[.jobs[] | select(.runner_name == $first or .runner_name == $second) | .runner_name] | unique | length == 2' >/dev/null; then
    echo "both canary jobs did not run on the two JIT engines" >&2
    exit 1
  fi
elif [ "$mode" != "hosted" ] && [ "$actual_runner" != "$runner_name" ]; then
  echo "runner_name mismatch: expected ${runner_name}, got ${actual_runner}" >&2
  exit 1
fi

log_text="$(gh run view "$run_id" --repo "$repo" --log)"
if [ "$mode" = "secret" ]; then
  if ! printf '%s' "$log_text" | grep -Fq "good-runner-secret-canary nonce=${nonce}"; then
    echo "secret canary nonce missing from GitHub log" >&2
    exit 1
  fi
  if ! printf '%s' "$log_text" | grep -Fq "secret_check=***"; then
    echo "masked secret (secret_check=***) missing from GitHub log" >&2
    exit 1
  fi
elif [ "$mode" = "expressions" ] || [ "$mode" = "composite" ] || [ "$mode" = "hashfiles" ] || [ "$mode" = "e3" ]; then
  if ! printf '%s' "$log_text" | grep -Fq "${mode}-canary nonce=${nonce}"; then
    echo "${mode} canary nonce missing from GitHub log" >&2
    exit 1
  fi
elif [ "$mode" = "annotations" ]; then
  if ! printf '%s' "$log_text" | grep -Fq "annotation-canary nonce=${nonce}"; then
    echo "annotation canary nonce missing from GitHub log" >&2
    exit 1
  fi
  job_id="$(printf '%s' "$jobs_json" | jq -r '[.jobs[] | select(.runner_name != null and .runner_name != "")][0].id')"
  annotations="$(gh api "repos/${repo}/check-runs/${job_id}/annotations")"
  if ! printf '%s' "$annotations" | jq -e --arg message "annotation-${nonce}" \
    'any(.[]; .annotation_level == "warning" and .message == $message and .path == "README.md" and .start_line == 1)' >/dev/null; then
    echo "expected warning annotation missing from GitHub check run" >&2
    exit 1
  fi
elif [ "$mode" = "timeout" ]; then
  if ! printf '%s' "$log_text" | grep -Fq "timeout-canary nonce=${nonce}" ||
     printf '%s' "$log_text" | grep -Fq "timeout-did-not-stop-step"; then
    echo "timeout canary failed its log checks" >&2
    exit 1
  fi
elif [ "$mode" = "live-console" ]; then
  if ! printf '%s' "$log_text" | grep -Fq "live-console-canary nonce=${nonce}" ||
     ! printf '%s' "$log_text" | grep -Fq "live-console-end=${nonce}"; then
    echo "live console canary output missing from GitHub log" >&2
    exit 1
  fi
elif [ "$mode" = "local-action" ]; then
  if ! printf '%s' "$log_text" | grep -Fq "local-action-canary nonce=${nonce}"; then
    echo "local action canary nonce missing from GitHub log" >&2
    exit 1
  fi
  if ! printf '%s' "$log_text" | grep -Fq "local-action-output=local-action-ok"; then
    echo "local action output missing from GitHub log" >&2
    exit 1
  fi
else
  if ! printf '%s' "$log_text" | grep -Fq "good-runner-canary nonce=${nonce}"; then
    echo "canary nonce missing from GitHub log" >&2
    exit 1
  fi
  if ! printf '%s' "$log_text" | grep -Fq "commit="; then
    echo "checked-out commit missing from GitHub log" >&2
    exit 1
  fi
  if { [ "$mode" = "engine" ] || [ "$mode" = "macos" ]; } && ! printf '%s' "$log_text" | grep -Fq "sandbox network checks passed"; then
    echo "sandbox network check result missing from GitHub log" >&2
    exit 1
  fi
fi

if ! printf '%s' "$log_text" | grep -Eq "engine_rev=[^[:space:]]+" || printf '%s' "$log_text" | grep -Fq "engine_rev=unknown"; then
  echo "engine revision missing from GitHub log" >&2
  exit 1
fi

if [ -n "$engine_pid" ]; then
  if ! wait "$engine_pid"; then
    echo "isolated guest did not finish cleanly:" >&2
    cat "${tmp_dir}/engine.log" >&2
    exit 1
  fi
  engine_pid=""
fi
if [ -n "$engine_pid2" ]; then
  if ! wait "$engine_pid2"; then
    echo "second isolated guest did not finish cleanly:" >&2
    cat "${tmp_dir}/engine2.log" >&2
    exit 1
  fi
  engine_pid2=""
fi
if [ "$mode" = "engine" ] || [ "$mode" = "macos" ]; then
  for denial in host lan metadata port25; do
    if ! grep -Fq "egress denied ${denial}: " "${tmp_dir}/engine.log"; then
      echo "host relay did not record the ${denial} denial" >&2
      exit 1
    fi
  done
fi
if [ "$mode" = "macos" ]; then
  if ! grep -Fq "macOS VM stopped; clone and sockets removed" "${tmp_dir}/engine.log"; then
    echo "macOS VM cleanup was not confirmed" >&2
    exit 1
  fi
  if ! printf '%s' "$log_text" | grep -Fq 'ProductVersion:'; then
    echo "macOS guest version missing from GitHub log" >&2
    exit 1
  fi
elif [ "$mode" != "hosted" ]; then
  remaining="$(container ls --all --format json | jq --arg lease "$guest_lease" --arg lease2 "$guest_lease2" '[.[] | select(.configuration.labels["good-runner.lease"] == $lease or .configuration.labels["good-runner.lease"] == $lease2)] | length')"
  if [ "$remaining" != "0" ]; then
    echo "canary sandbox remains after completion" >&2
    exit 1
  fi
fi

echo "Canary passed: ${run_url} (runner=${actual_runner})"
