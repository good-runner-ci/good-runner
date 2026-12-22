# Canary Paths

Two end-to-end paths verify `good-runner` against real GitHub Actions.

## Path A: Engine canary (`bash scripts/path.sh`)

Proves `gr-engine` executes a real GitHub Actions job end to end.

1. Builds `gr-engine` for `linux-arm64` when `cmd/gr_engine/main.iyi` is present.
2. Requests a JIT runner configuration for this repository through `gh` using a fresh `good-runner/linux-arm64/<run_id>/<nonce>` label.
3. Dispatches `.github/workflows/path.yml` with `workflow_dispatch`, containing one `actions/checkout@v4` step and one `run` step.
4. Starts `gr-engine` inside a temporary Apple `container` (`--rm`) unless `PATH_MISS=1` or the engine source does not yet exist.
5. Requires:
   - Workflow run conclusion is `success`.
   - Job `runner_name` matches the generated JIT runner name.
   - The GitHub job log contains the nonce, checked-out commit SHA, and engine revision.

`PATH_MISS=1 bash scripts/path.sh` skips starting the engine and must exit non-zero because no runner picks up the job.

`bash scripts/path.sh --secret` dispatches `.github/workflows/path-secret.yml`, echoes the registered `GOOD_RUNNER_CANARY_SECRET` secret, and verifies `secret_check=***` appears in the GitHub job log.

## Path B: Hosted user path (`bash scripts/path.sh --hosted`)

Proves the full hosted pipeline from webhook to donor machine without a local `gh` JIT call.

1. Dispatches `.github/workflows/path.yml` without a custom `label` input so `runs-on` resolves to `good-runner/linux-arm64/${{ github.run_id }}`.
2. Waits for an agent enrolled through the live coordinator site to pick up and complete the job.
3. Requires run conclusion `success`, the nonce and commit SHA in the GitHub job log, and the run visible on the donor page.

## Prerequisites

- Authenticated `gh` CLI with `repo` and `workflow` scopes.
- `iyi` `0.22.0` and Apple `container` (when building and running `gr-engine` for Path A).
