# Canary Paths

Two end-to-end paths verify `good-runner` against real GitHub Actions.

## Path A: Engine canary (`bash scripts/path.sh`)

Proves `gr-engine` executes a real GitHub Actions job end to end.

1. Builds `gr-engine` for `linux-arm64` when `cmd/gr_engine/main.iyi` is present.
2. Requests a JIT runner configuration for this repository through `gh` using a fresh `good-runner/linux-arm64/<run_id>/<nonce>` label.
3. Dispatches `.github/workflows/path.yml` with `workflow_dispatch`, containing one `actions/checkout@v4` step and one `run` step.
4. Builds a guest image and runs `gr-engine` in a temporary Apple container with no network card and no host mounts unless `PATH_MISS=1`.
5. Requires:
   - Workflow run conclusion is `success`.
   - Job `runner_name` matches the generated JIT runner name.
   - The GitHub job log contains the nonce, checked-out commit SHA, and engine revision.

Set `GOOD_RUNNER_OBSERVED_IP` to the donor's observed public IPv4 address to exercise router-hairpin protection. If unset, the canary uses `93.184.216.34` as a deny entry without sending traffic to it and reports that the live router-hairpin check was not exercised. The agent itself refuses leases if the coordinator does not supply an observed address.

The guest retains Apple's default read-only system paths. Docker jobs requiring the default bridge are not yet verified with that protection; Docker host-network mode avoids creating a guest bridge.

`PATH_MISS=1 bash scripts/path.sh` skips starting the engine and must exit non-zero because no runner picks up the job.

## macOS VM canary (`bash scripts/path.sh --macos`)

Uses a fresh `good-runner/macos-arm64/<run_id>/<nonce>` JIT label, a donor-built base and a read-only tools disk. The VM's virtual interface connects only to an unread socket pair, not to a host network. The canary verifies the job's nonce, runner identity, checked-out commit, engine revision, `sw_vers`, egress denials and VM cleanup. `PATH_MISS=1 bash scripts/path.sh --macos` skips starting the VM and must fail.

Set `GOOD_RUNNER_VZ_HELPER`, `GOOD_RUNNER_VZ_RECIPE`, `GOOD_RUNNER_VZ_TOOLS` and `GOOD_RUNNER_VZ_STATE` to the helper, recipe, tools disk and VM state directory. `GOOD_RUNNER_VZ_GROWTH_MB` changes the clone-growth budget. The helper stops the VM when monitoring detects less than 10 GiB free; that is an abort threshold, not a guaranteed floor. The signed recipe's helper and tools hashes are checked before starting the VM.

`bash scripts/path.sh --secret` dispatches `.github/workflows/path-secret.yml`, echoes the registered `GOOD_RUNNER_CANARY_SECRET` secret, and verifies `secret_check=***` appears in the GitHub job log.

## Path B: Hosted user path (`bash scripts/path.sh --hosted`)

Proves the full hosted pipeline from webhook to donor machine without a local `gh` JIT call.

1. Dispatches `.github/workflows/path.yml` without a custom `label` input so `runs-on` resolves to `good-runner/linux-arm64/${{ github.run_id }}`.
2. Waits for an agent enrolled through the live coordinator site to pick up and complete the job.
3. Requires run conclusion `success`, the nonce and commit SHA in the GitHub job log, and the run visible on the donor page.

## Prerequisites

- Authenticated `gh` CLI with `repo` and `workflow` scopes.
- `iyi` `0.22.0` and Apple `container` (when building and running `gr-engine` for Path A).
