# More CI providers: Forgejo, GitLab, Buildkite

Status: design. Nothing here is built yet.

## Decision

Do not rewrite another provider's runner protocol. For GitHub the engine is ours. For everyone else the guest runs the provider's own runner, registered for one job, and is destroyed afterwards. The sandbox, scheduler, donor policy and installers stay as they are.

## What each provider gives us

| | Forgejo (incl. Codeberg) | GitLab (.com and self-managed) | Buildkite |
|---|---|---|---|
| Guest binary | `forgejo-runner one-job` | `gitlab-runner run-single --max-builds 1 --wait-timeout <s>` | `buildkite-agent start` with `BUILDKITE_AGENT_ACQUIRE_JOB` |
| Single-use credential | Ephemeral runner (v15+), enforced by the server | Runner authentication token (`glrt-`) from `POST /user/runners`; we delete the runner after the job | Job acquisition token from the Stacks API |
| Finding queued jobs | Poll `actions/runners/jobs`; no job webhook yet | Job events webhook | Stacks API: list and reserve scheduled jobs |
| Pin to one job | `--handle` | Not possible; a unique tag per runner | Yes, the token names the job |
| Maintainer gives us | An access token that can create runners | An access token with `create_runner` | A cluster agent token |

Sources: [Forgejo registration and ephemeral mode](https://forgejo.org/docs/latest/admin/actions/registration/), [Forgejo job queue](https://www.aahlenst.dev/blog/autoscaling-forgejo-runner/), [GitLab commands](https://docs.gitlab.com/runner/commands/), [GitLab runners API](https://docs.gitlab.com/api/runners), [Buildkite job acquisition tokens](https://buildkite.com/docs/agent/self-hosted/job-acquisition-tokens).

The token scopes above must be confirmed against each API before the connector asks for them.

## Shared contract

A provider is one coordinator module with four operations:

```
queued(connection)            -> jobs waiting: provider job id, repo, labels, public or private
mint(connection, job)         -> boot payload: runner kind, arguments, environment, expiry
release(connection, job)      -> remove the runner record, idempotent
verify(connection)            -> can we reach it and is the token still good
```

- `wire/lease.iyi`: a lease gains `runner` (`github-engine`, `forgejo`, `gitlab`, `buildkite`) and the boot payload. Old agents must refuse a kind they do not know, so agents advertise the kinds they can run.
- `coordinator/store.iyi`: a `connection` row (provider, base URL, encrypted token, repo, owner) and a `provider` column on jobs and repos. Tokens are encrypted with the key already used in `coordinator/kms.iyi`, never logged and never sent to a donor machine. Only the single-use credential reaches the guest.
- `sandbox/`: no driver changes. The guest image carries the three runner binaries, checksum pinned in `packaging/pins.env`.
- Labels: Forgejo and GitLab jobs ask for `good-runner-<os>-<arch>`; Buildkite uses the queue `good-runner` with the same platform tag.
- Trust: the existing rule holds. Private repos use only invited donors, unless the maintainer has opened the repo to any donor. A self-managed instance is untrusted input: HTTPS only, no private or link-local addresses, response size and time limits.
- Egress: the guest may reach the connection's own host in addition to the public internet, never the donor's network.

## Slices

1. **Forgejo, one public repo, Linux.** Connection stored by an operator command, polling, lease kind, guest binary, one real job. Proven in CI against a throwaway Forgejo server container, so it needs no account.
2. **Forgejo setup page.** Mock first, then the maintainer flow: paste instance URL and token, pick repos, copy the label.
3. **GitLab.** Webhook intake, runner create and delete, job tags. Proven against a test project on gitlab.com.
4. **Buildkite.** Stacks registration, reservation and tokens. Proven against a free Buildkite organization.
5. **macOS and Windows guests** for each, as the runners allow.

Each slice ends with a job from that provider running on a donated machine and its runner record gone afterwards.

## Needed from the owner

- A gitlab.com test project and a token for it (slice 3).
- A Buildkite organization (slice 4).
- A Codeberg repo for a live check after slice 1. Codeberg's terms on outside runners need reading first.

## Not planned

Azure DevOps (public projects are being retired) and Bitbucket (self-hosted runners are licensed per concurrent slot).
