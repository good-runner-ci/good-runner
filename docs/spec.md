# good-runner: specification

Build slice S1 first: one real GitHub job finishing green on a runner written in iyi. Only the scaffold (S0) and the clickable mock run before or beside it. Everything else waits for S1.

Items marked **measured** were run on an Apple silicon Mac with the released iyi 0.22.0 and temporary Apple containers. Section 11 records the settled product decisions.

---

## 1. Goal

A donor signs in, picks and ranks repos, and enrols a machine. A maintainer's workflow says `runs-on: good-runner/linux-arm64/${{ github.run_id }}`. That job runs on the donor's idle machine, inside a throwaway VM, on a runner written in iyi. GitHub shows it green with full logs. The donor's page shows which job ran, and the VM is gone.

## 2. Corrections to the brief

1. **We can't choose the job; GitHub does.**
   - A just-in-time (JIT) runner takes any queued job in the repo whose label matches.
   - "Highest-ranked repo with queued work" is only enforceable per repo, unless the label is tied to a run. `github` is available in `runs-on` (GitHub contexts reference), so every label carries `${{ github.run_id }}`.
2. **Public repos have the same secret exposure as private ones.**
   - A donor's machine can read the job's `GITHUB_TOKEN` and secrets. It can also poison caches that later release jobs restore.
   - A maintainer who opens a repo to any donor accepts that risk, stated plainly before they can turn it on. A private repo has its own, plainer notice. There are no guarantees (section 5).
3. **Administration: write is far more than runner registration.**
   - The same permission deletes repos, edits branch protection and manages collaborators (GitHub permissions reference).
   - The App key is therefore the most dangerous secret in the system. It goes in Cloud KMS and never into the process.
4. **Per-host firewalls (nftables, `pf`, Hyper-V ACLs) are unnecessary. Give the guest no connection to a host network.**
   - The guest redirects TCP and DNS into a socket that the host agent dials, and one piece of iyi policy code decides what goes out.
   - **Measured** in Apple `container` with `--network none`: HTTPS returned 200, `git ls-remote` worked, and a 28 MB download ran at 14.0 MB/s against 17.5 MB/s direct on the host. `192.168.1.1` and `169.254.169.254` were refused.
   - The default kernel needs `iptables-legacy`; the nft form failed.
5. **Only Node 24 is needed.** The official runner now runs every JavaScript action on it (`HandlerFactory.cs:58-59`, `NodeUtil.cs:7`).
6. **The database blocker is gone.** `iyilang/pg`, `db`, `miyrate` and `sdogruyol/iyi-web` exist, and `iyilang/packs` already uses all four.
7. **iyi can reach GitHub.** **Measured:** iyi's own TLS got HTTP responses from broker, run-service, results, launch, codeload, Azure blob and nodejs.org.
8. **Linux arm64 has no iyi compiler release, but the target works.** **Measured:** an object cross-compiled on the Mac, linked `-static` in a Linux container, ran and reached GitHub.
9. **Some donors are out of scope:**
   - Intel Macs: `std/process` refuses that target.
   - Linux without `/dev/kvm`: bare-metal opt-in only.

---

## 3. Components

| Component | Where it runs | Job |
|---|---|---|
| `coordinator` | Cloud Run | Web pages, GitHub App, webhooks, scheduler, machine API |
| `good-runner` (agent) | Donor machine | Enrols, syncs, starts and destroys sandboxes, enforces egress. Never parses workflow content |
| `gr-engine` | Inside the sandbox | Speaks GitHub's runner protocol and runs steps. In a VM it also runs the guest network shim |

The engine talks to GitHub itself. The coordinator never sees job content, logs or secrets.

**One job:**
1. A `workflow_job.queued` webhook creates a job row.
2. An idle agent syncs. The scheduler picks a job and creates a lease.
3. The coordinator mints an installation token limited to that one repo and `administration: write`. It calls `generate-jitconfig`, returns the result in the sync response and forgets it.
4. The agent starts a sandbox, dials it, and passes the JIT config over the socket. It never goes in argv, env or on disk.
5. The engine runs the job. The `workflow_job` webhooks are the record of what ran.
6. The agent destroys the sandbox and reports the lease ended.

---

## 4. Shared contracts (settled; workers do not renegotiate)

### 4.1 Repo layout
One module: `github.com/good-runner-ci/good-runner`.

```
PATH.md  iyi.mod  iyi.sum
wire/           lease.iyi sync.iyi enrol.iyi guest.iyi sign.iyi label.iyi
engine/         jit oauth broker runservice results launch message template expr
                steps shell files commands mask node  (one .iyi each)
guest/          shim.iyi (redirect, DNS stub, socket pool)
sandbox/        driver.iyi egress.iyi host.iyi applecontainer.iyi firecracker.iyi hyperv.iyi vz.iyi
agent/          loop.iyi enrol.iyi state.iyi image.iyi policy.iyi update.iyi
coordinator/    github.iyi kms.iyi webhook.iyi schedule.iyi admission.iyi api.iyi
                store.iyi web/ views/ public/
cmd/            gr_engine/main.iyi  good_runner/main.iyi  coordinator/main.iyi
db/migrations/  images/linux/  images/macos/  vz/  infra/  scripts/path.sh  docs/mocks/  site/
```

Import rules:
- `wire` imports only std.
- `engine` never imports `agent` or `coordinator`.
- `agent` never imports `engine`.
- Only `cmd/*` wires concrete drivers together.

### 4.2 Label
`good-runner/<os>-<arch>/<run_id>[/<slug>]`

- `os`: `linux | macos | windows`. `arch`: `x64 | arm64`.
- `run_id` is mandatory; any other form is ignored and shown to the maintainer as a setup error.
- S1 must confirm GitHub accepts `/` in a JIT label. If not, `=` replaces it in `wire/label.iyi` only.

### 4.3 Machine requests
- Each machine holds an Ed25519 key. There is no bearer token to steal.
- Header: `Authorization: GoodRunner m=<machine_id>,ts=<unix>,seq=<n>,sig=<base64>`
- Signed bytes: `method \n path \n ts \n seq \n hex(sha256(body))`
- The server requires `|now - ts| <= 300` and `seq` greater than the last one seen. The agent saves `seq` before sending and has one request in flight at a time.
- An older `seq` means the key was copied. The machine freezes, and the donor and every approving maintainer are told.

### 4.4 HTTP API (JSON, unknown keys ignored)

| Call | Request | Response |
|---|---|---|
| `POST /v1/enrolments` | `{public_key, name, os, arch, cpus, memory_mb, agent_version}` | `{user_code, verify_url, poll_secret, expires_at}` |
| `POST /v1/enrolments/poll` | `{poll_secret}` | `{state: pending\|approved\|denied, machine_id?}` |
| `POST /v1/machine/sync` (signed) | `{proto:1, agent_version, offers:[{os,arch,isolation,driver}], slots_free, draining, leases:[{id,state,detail}], hours?:{mask,zone}, describe?:[lease_id]}` | `{retry_ms, observed_ip, start:[Lease], stop:[lease_id], update?:{version,url,sha256,signature}, slots?, machine?:{cpus,memory_mb,hold,host_accepted,hours:{mask,zone,offset_minutes}}, jobs?:[{id,name,run_id,conclusion?}]}` |
| `POST /v1/machine/standing` (signed) | `{}` | `{state}`: the caller's own machine; no `seq` is spent |
| `POST /v1/machine/disconnect` (signed) | `{}` | `{state}`: revokes the caller's own machine; a frozen one stays `frozen` |
| `GET /v1/release` | none | the `releases.json` being served, or 503 `release_unavailable` |
| `POST /webhooks/github` | HMAC-verified, deduplicated by delivery GUID | 202 |
| `POST /internal/tick` | OIDC from Cloud Scheduler | 204 |

- The server may hold a sync up to 20 s when `slots_free > 0`.
- If a sync omits a lease still in `offered`, its JIT config was lost. The server deletes that runner and requeues the job.
- A machine's hours are one schedule, set on its page or by a sync; the last change wins. `mask` bit h means hour h in `zone`. A sync's `hours` are saved after its signature check and before jobs are assigned, and audited as `machine.hours` with mask and zone. A zone Postgres doesn't know is ignored. Hours are checked when a job is claimed and again before the offer is sent.
- `machine` is read after the long poll. `cpus` and `memory_mb` are per job. `hold` is `""`, `paused`, `no_shows` or `draining`. `offset_minutes` is the zone's offset now.
- `describe` asks for at most 20 leases and is answered from the caller's own only, while it may still sync. A lease is named once GitHub says which job it took, even if the lease has ended by then. Names lose control and text-direction characters and are cut to 200. `conclusion` is sent when the lease ended `completed`. A failed read leaves `machine` or `jobs` out of the reply; `start` and `stop` are still sent.

```crystal
pub struct Limits   # cpus, memory_mb, disk_mb, wall_seconds : Int32
pub struct Lease    # id, repo, os, arch, isolation ("vm"|"host"), image (name@sha256),
                    # jit_config, runner_version : String; ready_by : Int64; limits : Limits
```

- Lease states: `offered -> started -> running -> ended(reason)`.
- Reasons: `completed | no_job | expired | stopped | machine_lost | driver_error | refused_version`.
- `runner_version` comes from the coordinator, so a change to GitHub's version floor needs no agent release.
- The runner's name on GitHub is `gr-<lease id>`, never donor information.

### 4.5 Sandbox driver
Type-checked and run on iyi 0.22.0 (**measured**).

```crystal
pub trait Sandbox
  abstract def dial : IyiSocket | Cancelled | SocketError   # host always dials the guest
  abstract def running? : Bool
  abstract def destroy : Nil | SandboxError                 # idempotent; removes disk
end
pub trait Driver
  abstract def name : String
  abstract def probe : Array(String) | SandboxError         # e.g. ["linux-arm64"]
  abstract def start(spec : Spec) : Sandbox | SandboxError
  abstract def reap(live : Array(String)) : Int32 | SandboxError  # orphans after a crash
end
```

A job sandbox never mounts host paths or attaches to a host network, NAT, bridge, or vmnet interface. The macOS VM has one virtual network device connected only to an unread, unforwarded datagram socket pair. This gives macOS network-path APIs a link without connecting it to the host network; guest TCP still travels through the host egress relay. Building the macOS base temporarily uses NAT for unattended provisioning; no job runs during that build. The macOS driver clones a donor-built base for each VM and attaches a read-only tools disk. The base includes the donor's own Xcode and is not redistributed.

The macOS VM's disk limit is its visible disk size, not a host reservation. Admission accounts for existing VM growth budgets and requires the new budget plus 10 GiB free; the default budget is 20 GiB and `GOOD_RUNNER_VZ_GROWTH_MB` changes it. While running, the helper stops the VM if private clone growth exceeds the budget or free space drops below 10 GiB. This monitoring is reactive, not a filesystem quota or a guaranteed free-space floor. At most two macOS VM leases run per machine. A macOS VM offer requires macOS 27 or later, a logged-in console session, a complete base, and the current Apple notice acceptance.

The opt-in `host` driver runs directly on the donor's machine and is not sandboxed: jobs can access the donor's files and local network. It is offered only after the donor accepts bare-metal execution.

### 4.6 Host to guest protocol, `gr-guest/1`
The host keeps 8 idle connections open to the guest. The guest claims one by writing a JSON line of at most 4 KiB:

- `{"op":"hello","proto":1}`: once. The host replies with `{lease_id, jit_config, runner_version}`. The guest then streams `{"ev":"listening"|"job_started"|"job_finished"|"refused","detail":...}`.
- `{"op":"tcp","ip":"...","port":443}`: the host replies `{"ok":true}` or `{"ok":false,"reason":...}`, then raw bytes.
- `{"op":"dns"}`: length-prefixed DNS messages. The host resolves; AAAA returns no data.

**Egress policy (`sandbox/egress.iyi`)**
- Allow: globally routable IPv4 on TCP 80 and 443.
- Deny: any subnet attached to a host interface, the donor's own `observed_ip` (router hairpin), and everything else.
- Cap: 256 connections.
- Not supported: UDP other than DNS.

### 4.7 Engine command line
- `gr-engine run --work DIR --tools DIR`, with the JIT config on stdin.
- `gr-engine guest --listen unix:PATH|vsock:PORT`.
- Exit codes: 0 a job finished (any conclusion), 2 no job arrived, 3 protocol error, 4 runner version refused.

### 4.8 Data model (Postgres)

| Table | Key fields |
|---|---|
| `accounts` | github_id unique, login, status |
| `web_sessions` | token_hash, account_id, expires_at |
| `installations`, `repos` | GitHub ids as keys; private, state, public_help_accepted_at, public_help_accepted_by, accepted_as_private, notice_version, max_public_jobs. A check keeps an acceptance only while `accepted_as_private = private` |
| `machines` | account_id, public_key unique, last_seq, state (`active\|draining\|frozen\|revoked`), offers, bare_metal_accepted_at, apple_notice_version, last_seen_at |
| `enrolments` | user_code, poll_secret_hash, public_key, facts, expires_at |
| `commitments` | account_id, repo_id, rank; unique on (account, repo) and (account, rank) |
| `approvals` | repo_id, **machine_id**, state, decided_by, decided_at |
| `jobs` | GitHub job id, run_id, event, os, arch, status, runner_name, conclusion |
| `leases` | machine_id, repo_id, hinted job, actual job, github_runner_id, state, ready_by, end_reason; one live lease per job |
| `webhook_deliveries`, `audit` | GUID unique; actor, action, subject |

- JIT configs, GitHub user tokens and job logs are never stored.
- Maintainer role is checked live through the installation token on every change.

### 4.9 Scheduler
In one transaction, for machine M with a free slot:

```
job.status = queued AND no live lease AND (os, arch, isolation) in M.offers
AND repo in M.owner's commitments AND repo active
AND ( help accepted for the repo's present visibility  OR  approval(repo, M) = approved )
AND unapproved live leases for repo < max_public_jobs (default 20)
ORDER BY commitment.rank, job.queued_at  LIMIT 1  FOR UPDATE SKIP LOCKED
```

- The GitHub call happens after commit. If it fails, the lease ends and that repo backs off.
- A lease not acknowledged in 60 s, or with no job started 180 s after `started`, expires and its runner is deleted.
- If GitHub gives the runner a different job from the same run, the webhook rebinds the lease.
- Three no-shows in a row pause a machine.
- Strict ranking can starve low-ranked repos. That is the donor's choice, and the page shows "waiting behind".
- `/internal/tick` re-reads queued runs, so a missed webhook heals.

### 4.10 Updates

`docs/installers.md` describes what a donor sees. These are the contracts.

**Feed.** The `update` in a sync reply is the machine's entry in `releases.json` from the release marked latest, cached 60 s per instance. Marking a release latest publishes it; there is no variable or deploy step.

**Release gate.** A tag is published as a prerelease, the current public release must update to it unattended on linux-x64, linux-arm64, macos-arm64 and windows-x64, and only then is it promoted to latest. A version older than latest is never promoted. A base release without the `gr-app-*` archives skips the windows-x64 run, and on Linux the helper and running-app checks.

**Signatures.** Ed25519 by the release key over `good-runner-update-v1\n<version>\n<url>\n<sha256>`. The URL must be under `…/releases/download/v<version>/`, and the version newer than the running one.

**Asset names are frozen**, because installed agents build the URLs: `good-runner-<p>[.exe]`, `gr-engine-<p>[.exe]` and `gr-app-<p>.tar.gz`, each with `<name>.update.json`; `images.manifest`, `images.manifest.sig`, `macos-recipe.json`, `gr-vz-macos-arm64`, `macos-tools.img`, `releases.json`.

**Who runs the update.** The version being replaced installs the agent, engine and guest files. Anything added later is fetched by the new agent when it starts, never by widening the old updater.

**Root helper** (Linux). It takes files the donor staged and trusts none of them: it copies each into a root-only directory and checks the copy. `version` answers `ok <agent version> <Firecracker archive sha or none>`. `update <dir>` installs a strictly newer agent with a valid signature for its own platform. `tools <dir>` installs only the Firecracker archive the helper's own build pins. Both writes answer `err busy` while a VM exists.

**Rollback.** `update.pending` counts starts until the first successful sync. The fifth start restores `previous-<version>/` and records the failed version, which is refused until a higher one appears. There is no downgrade: a bad release is stopped by marking the previous one latest, and fixed by a higher version. State files and the helper protocol stay readable by the previous version.

---

## 5. Trust boundaries and abuse cases

**Who is trusted with what**
- The donor owns the machine and can read anything in it.
- The job is hostile to the donor.
- The coordinator can't run code on a donor's host. It can only start jobs inside signed images, and updates are signed by a separate release key.
- On a Mac, the dragged-in app and everything it installs belong to the donor, and installing needs no password. Root runs only a copy of the agent that passed a signature check (the one password step) and the updater that step installs.

**Public help (work an unapproved donor may receive).** Only after a maintainer turns it on. A private repo has its own version, below. There is no per-job gate: every job in the repo that asks for a good-runner label may go to any donor who chose the repo. Before turning it on the maintainer accepts a versioned notice:
- The machine's owner can read the code, the job's `GITHUB_TOKEN` and its secrets, and can fake results or poison caches.
- good-runner sandboxes jobs as well as it can. There are no guarantees, for the project or for the donor.

Without that acceptance, only donors the maintainer approves by name get the repo's jobs. Donors see the matching notice for their side before their first commitment.

**Private repos.** Approved donors only, unless the maintainer opens the repo to any donor. The setup and approval screens say that the donor can read code and secrets, that iyi's TLS has not been independently audited, and that signing keys do not belong on donated hardware.

**Open help (a private repo any donor may join).** Off by default and turned on per repo. The maintainer accepts a notice of its own, numbered apart from the public one:
- Strangers can read the repo's private code and every secret its jobs see.
- They can keep copies after it is turned off.
- Anyone who knows or guesses the repo's name can see that it exists, and join.
- The public notice's risks, the unaudited TLS and the signing-key warning apply too.

**Withdrawal.** Turning help off, or a change of visibility, ends every offer to an unapproved machine whose runner GitHub has given no job, and deletes its runner at once. The machine is told to stop it at its next sync. What remains: a configuration already on a machine can take a job until GitHub has processed the delete, and longer if GitHub refuses it or is away, when the tick retries. A job already taken is not recalled.

**Visibility.** A webhook or sign-in snapshot can make a repo private but never public. Only a lookup on GitHub publishes one: the tick's, at up to 30 repos a minute, the least recently checked first. The donate page, the badge and the named link preview also ask GitHub before naming a repo stored as public, keep a yes for 60 s, and name nothing without an answer.

**Consent is current.** Enabling help is refused if it was withdrawn, or the repo, its installation or its visibility changed, after the request began. A private repo sends a donor nothing until that donor accepted its private notice for that repo, whatever they chose while it was public. A donor no longer told a private repo's name sees "a private repo" in their history and can still take it off their list. A block is checked when a commitment is written, when a lease is claimed and before it is sent.

Accepting one notice never counts for the other, and a change of visibility in either direction clears the acceptance. An unapproved lease asks GitHub for the repo's visibility before the offer and again before it is sent, and is refused unless it is what the maintainer accepted. The repo stays out of every list, search, count and link preview. The per-repo cap on unapproved jobs and the 60 min limit apply. The donor reads the private donor notice, with the TLS warning, before every private repo.

**Donating from a badge.** `GET /badge/<owner>/<repo>.svg` is the picture for a README and `GET /donate/<owner>/<repo>` the page it links to.
- Neither GET changes anything. The change is a POST carrying a token bound to the session or, signed out, to a cookie only this site can set. Signed out, the wish travels in the sign-in's own state cookie and is finished once, on return.
- The button states which repo, by GitHub id, and which donor notice it accepts, and the server refuses any other. It does only what the page offered: if the repo has changed, or another took over its name, nothing is added and the page shows what is there now.
- The badge counts machines of a public repo that chose it, may run its jobs, offer a way to run them and were in touch within 7 days, one per donor. At zero there is no number. The coordinator keeps a count for 60 s and tells caches the same, so a badge can be about two minutes behind, including after a repo goes private.
- A closed private repo and an unknown one get the same page and status. Every private repo, open or closed, gets the bytes and headers of an unknown one's badge.

| Threat | Control | What remains |
|---|---|---|
| Donor steals code or secrets | Maintainer's explicit public-help acceptance, or per-machine approval, each with a plain warning | A donor can read everything the job sees. The UI says so |
| Donor fakes a green result | UI and docs say donated results are not release evidence | Not detectable. Rerun on a trusted runner |
| Job attacks the donor's host or LAN | VM per job, no host-network attachment, egress policy, destroyed after | Hypervisor escape. A host route change between the route lookup and the TCP connect can send a connection over a non-default route |
| Job abuses the donor's IP | Ports 80/443 only, connection cap, wall limit (60 min unapproved, 360 approved) | Web abuse is possible. The donor sees each run link and can block a repo |
| Job exhausts donor storage | Apple container applies CPU and memory limits, and the agent applies the wall limit | Apple container exposes no per-container writable-disk quota or host stdout/stderr log cap. Both can consume donor storage |
| Maintainer mines coins | Donors choose repos; per-repo cap; report and suspend | Needs a human to handle reports |
| Donor hoards leases | 60 s and 180 s deadlines, pause after three | A stalled running job ends at GitHub's timeout |
| Stolen machine key | Sequence check freezes both copies; approval is per key; one-click revoke | Jobs taken before the real machine next syncs |
| Forged or bad update | Release-key signature, exact URL, newer versions only; an unattended update is proven before promotion; a version that keeps dying rolls back | Whoever can sign with the release key can ship code to every donor. A fault that survives one sync is not rolled back |
| Coordinator breach | App key in KMS; tokens cover one repo and are discarded | An attacker inside can call KMS until revoked. KMS use is alerted |
| Private repo names leak | Never listed or searchable, and no badge or page tells a closed one from an unknown one. Joined by an invite naming a GitHub login, or by name once its maintainer opens it | Opening a private repo lets anyone who guesses its name confirm it exists. The notice says so |
| Another site makes a visitor donate | A GET changes nothing; the POST needs a token bound to a `SameSite=Lax`, `__Host-` cookie | None known |
| A program the donor can write runs as root (the Mac password step) | The step's script is compiled into the app and handed to the shell inline. It copies the agent into a root-only folder without following links and runs that copy only if it carries the publisher's identifier and team | Whoever holds the publisher's certificate |
| The updater, running as root or SYSTEM, is made to do something else | Nothing instructs it. It takes a signed feed and pinned checksums, runs nothing the donor can write, and only compares the one file the donor writes (`ready`) | Whoever can sign with the release key; the vendors' packages at the pinned checksums |
| The Mac app is changed after it was dragged in | It is notarized and checked when first opened. It installs as the donor, and root runs nothing from it | A process already running as the donor can alter the app and ask for a password under its name, as with any dragged-in app |
| The drive holding job data is unplugged, and jobs run without a sandbox or fill the internal disk | A folder without this installation's marker counts as absent; its VM offers and the unsandboxed offers for the same system are withdrawn, leases on it end, and drivers never create its parents | None known |
| A job without a sandbox reads the donor's removable drives, which macOS allows Good Runner to use | On a Mac the bare-metal engine disclaims that permission before it accepts work, and refuses to run if it cannot; its workspaces stay on the internal disk | On Windows and Linux, a job without a sandbox can do anything the donor can |
| Job data on a removable drive is read or changed by someone else | The drive is checked before use; Windows gives the folder to SYSTEM, Administrators and the donor only; unencrypted or ownership-ignoring drives are named to the donor | Whoever holds an unencrypted drive, or another account on a Mac where ownership is off, can read or alter job data |
| A path the donor chose makes root write or delete where it should not (Linux, Windows uninstall) | Only an administrator names the Linux helper's drive, through its root-owned binary; it writes only to a root-owned folder, checked after the bind; uninstallers delete the data as the donor | An administrator who names a drive trusts it |

Jobs also see the donor's public IP address. The donor UI states this.

---

## 6. Sandbox drivers, in shipping order

| # | Driver | Host | Jobs | Where it is proven |
|---|---|---|---|---|
| 1 | `applecontainer` | Apple silicon, macOS 26+ | Linux arm64 | Temporary Apple container on this Mac |
| 2 | `firecracker` (jailer, vsock) | Linux with KVM | Linux x64 or arm64 | GitHub-hosted Ubuntu x64, and an arm64 nested-virtualization container. Physical arm64 Linux remains untested |
| 3 | `host` (bare metal, opt-in) | macOS, Windows, Linux | Native | GitHub-hosted macOS, Windows and Linux runners |
| 4 | `hyperv` (HCS, hvsock) | Windows, Home included | Linux x64 | Hosted `windows-2022` runner with the Hyper-V Management Service stopped. A real Home PC is not yet tried |
| 5 | `vz` macOS guest | Apple silicon | macOS | Needs a rented or donated Mac. Hosted arm64 Macs have no hypervisor |
| 6 | `wincontainer` (Hyper-V-isolated Windows container) | Windows Pro, Enterprise, Education | Windows x64 | Hosted `windows-2022` runner: a real job in a Hyper-V container (`scripts/path-windows.sh`) |

No gVisor or QEMU fallback in this plan.

**Requirement.** Every supported machine runs jobs for its native OS and containerized Linux:

| Host | Native OS jobs | Linux jobs |
|---|---|---|
| Linux | Linux, `firecracker` | the same |
| macOS | macOS VM, `vz` | Linux container, `applecontainer` |
| Windows | Windows container, `wincontainer` (not Home) | Linux VM, `hyperv` |

`hyperv` asks the Host Compute Service (`computecore.dll`, loaded at run time) for each VM, so it needs Virtual Machine Platform and not the Hyper-V Management Service. The kernel boots directly (`LinuxKernelDirect`) and ships as its own release file named in the signed image manifest; the disk is a differencing VHDX over the released one. The VM has no network adapter and no shared folder, and its hvsock table allows one service to one account. A bridge process per job holds the only handle, so the VM ends when the bridge does.

`wincontainer` has no network card, so its transport differs from the VM drivers. The host runs one bridge per job that pipes each `dial` through `docker exec -i` into `gr-engine relay`, and the guest serves `gr-guest/1` on loopback. There is no packet redirect: the guest runs an HTTP CONNECT proxy, set in `HTTP_PROXY`/`HTTPS_PROXY`, that resolves names through the host, so the host's egress policy decides every dial and tools that ignore the proxy get no network. Windows cannot check certificate revocation without a network card, so the image uses OpenSSL for git and `ssl-no-revoke` for the system curl, matching what the Linux guest does.

`wincontainer` replaces Windows Sandbox, which runs only one instance. Microsoft's container base image terms allow these containers on a client edition of Windows "for test or development purposes only", so donated client machines run builds and tests, not production deploys or releases. A container has no desktop or GUI, and the build tools are part of the image. Windows Home cannot run it.

The Apple container driver applies CPU and memory limits and the agent applies the wall limit. The installed `container run` interface exposes no per-container writable-disk quota or host stdout/stderr log cap. The lease's `disk_mb` is therefore not enforced by this driver, and guest output can consume donor storage. Those limits remain open until the driver has a supported enforcement mechanism.

**Linux image**
- One Ubuntu 24.04 OCI image in GHCR for amd64 and arm64: git, build tools, Docker Engine, Node 24, `iptables-legacy`, `gr-engine`.
- Firecracker uses the same content as ext4 plus a kernel built in CI.
- Agents accept only digests listed in a manifest signed by the release key.
- Open until S10: the agent does not yet verify image digests against a release-signed manifest. Digest pinning alone does not establish release approval.

---

## 7. Engine: order of work

**E1, first real job (`actions/checkout` plus `run`)**
- JIT parsing, PS256/RS256 token exchange, broker session and poll, acknowledge, acquire, 60 s renewal.
- The full expression grammar. `checkout`'s defaults use `${{ github.token }}`, so there is no shortcut.
- `success/failure/always/cancelled`; template tokens; `GITHUB_*` and `RUNNER_*` environment.
- `bash` and `sh`; env, path, output, state and summary files.
- Workflow commands, including `add-mask`, plus masking on every output path.
- Action download with `Authorization` dropped on cross-host redirects.
- Node actions with pre/main/post; step updates, step and job logs, cancellation, `completejob`.

**Then:**
- **E2:** remaining functions, `hashFiles`, composite and local actions, annotations, live console, timeouts.
- **E3:** cache, artifacts, OIDC, job outputs.
- **E4:** job containers, services and Docker actions (Linux).
- **E5:** macOS and Windows shells, zip, paths, process-tree kill.
- **E6:** problem matchers, hooks, background steps.

Port test vectors from the official runner's `src/Test/L0` (MIT). Unsupported features must fail the step by name, never pass silently.

---

## 8. Hosting

- Follow `iyilang/infra`: Cloud Run, Cloud SQL Postgres 16 `db-f1-micro`, Artifact Registry, Secret Manager, Cloud Scheduler, Terraform, GitHub Actions with Workload Identity.
- Two KMS keys: the imported GitHub App RSA key and an Ed25519 release key.
- Cloud Run: 1 vCPU, 512 MiB, max 2 instances, scales to zero.
- Cost from the prices in that repo: about $8 a month for the database plus storage, and up to about $65 a month per instance while any agent is connected.

---

## 9. Proof

**Existing proof inventory (main at `cd4e8bf`):** none. The repo has a README and a licence, with no verify command, scripts or CI.

`PATH.md` names two paths.

**Path A, the engine:** `bash scripts/path.sh`
1. Builds `gr-engine` for linux-arm64.
2. Gets a JIT config for this repo through `gh` with a fresh nonce label.
3. Dispatches `path.yml`, which has one checkout step and one `run` step.
4. Runs the engine in a temporary Apple container.
5. Requires all of: run conclusion `success`; job `runner_name` equal to ours; the nonce, checked-out commit and engine revision in the GitHub log.

`PATH_MISS=1` skips starting the engine and must exit non-zero.

**Path B, the user's path:** `bash scripts/path.sh --hosted`. Same canary, but no `gh` JIT call. The job must be picked up by an agent enrolled through the live site, and the donor page must show the run.

---

## 10. Slices

CI in every slice: one project and one role per job, run through `jwaldrip/stoop@v0` with `stoop sh`. Fetch iyi dependencies before `iyi test`; a cold cache races (iyilang/iyi#246).

### Phase 1: serial, prove the wire

**S0 Scaffold.**
- Owns: `iyi.mod`, `wire/`, `sandbox/driver.iyi`, `PATH.md`, `scripts/path.sh`, `.github/workflows/`.
- Non-goals: engine logic.
- Accept: `path.yml` is on main, and `path.sh` runs and fails because no runner picks up the job.

**S1 Engine E1. Depends on S0. Build and prove this first.**
- Owns: `engine/`, `cmd/gr_engine/`.
- Non-goals: guest mode, agent, E2 onward.
- Accept: `path.sh` exits 0 with the run URL shown; `PATH_MISS=1` exits non-zero; a second canary that prints a registered secret shows `***` in the GitHub log.

**S2 Mock. Parallel with S1; no UI code until Jason has seen it.**
- Owns: `docs/mocks/`.
- Accept: self-contained, clickable, and inspected at phone and desktop widths. Screens:
  1. Landing and sign-in.
  2. Find repos: public search, private invitations.
  3. My ranked repos: drag order, "waiting behind".
  4. Add a machine: code and key fingerprint.
  5. Machine detail: isolation, limits, pause, drain, revoke, frozen state.
  6. Bare-metal opt-in warning.
  7. Apple licence warning.
  8. Activity with run links.
  9. Maintainer setup: install the App, copy the label, turn on public help, or open a private repo, after accepting that repo's risk notice.
  10. Donor approvals, with "this person can read your code and secrets" and the unaudited-TLS warning for private repos.
  11. Empty, offline and suspended states.

### Phase 2: parallel after S1 is green

**S3 Sandbox and guest.**
- Owns: `guest/`, `sandbox/egress.iyi`, `sandbox/applecontainer.iyi`, `images/linux/`.
- Accept: Path A passes with the engine in a no-network-card guest. From inside a job, the LAN, metadata, host and port 25 are refused. No container remains afterwards.

**S4 Coordinator core.**
- Owns: `coordinator/` except `web/`, `views/` and `admission.iyi`; `db/migrations/`; `cmd/coordinator/`.
- Accept: a real webhook from this repo becomes a lease through a signed sync, and that JIT config passes Path A. An unapproved machine gets nothing from a private repo its maintainer hasn't opened. A replayed `seq` freezes the machine. Limited to allowlisted pilot accounts.

**S5 Agent.**
- Owns: `agent/`, `cmd/good_runner/`.
- Tests against a fake driver and a local coordinator stub built from `wire/`.
- Accept: enrol, run a lease, stop a lease. After `kill -9` mid-job, the restart reaps the sandbox.

**S6 Web pages. Depends on S2 and the S4 schema.**
- Owns: `coordinator/web/`, `views/`, `public/`.
- Accept: every mock screen works against a real database, loaded in a headless browser.

**S7 Infrastructure. Depends on decisions 3 and 4.**
- Owns: `infra/`, deploy workflow.
- Accept: the live revision equals the merged commit, and a real webhook delivery is stored.

**S8 Join. Depends on S3 to S7.**
- Owns: `path.sh --hosted`.
- Accept: **Path B green on the live site.** Nothing in phase 3 starts before this.

### Phase 3: parallel after Path B

| Slice | Owns | Accept |
|---|---|---|
| S9 Public help and abuse controls | `coordinator/admission.iyi` | Without acceptance an unapproved machine gets nothing; after it, a real job runs there; turning it off stops new leases; a reported repo can be suspended. Removes the pilot allowlist |
| S10 Install and update | `agent/update.iyi`, `agent/policy.iyi`, `packaging/` | Clean install starts at boot on macOS and Linux; a tampered update is refused; schedule, pause and drain work |
| S11 Engine E2, E3 | `engine/` | One canary workflow per feature, green on GitHub |
| S12 Firecracker | `sandbox/firecracker.iyi`, `images/linux/` ext4 and kernel | A linux-x64 canary runs in a microVM on a hosted Ubuntu runner, with the same egress denials as S3 |
| S13 Private repos | approval flow, live | Pilot private repo: refused before approval, runs after, refused after revoke |
| S14 README, logo, Pages site | `README.md`, `site/` | Live site; a new reader can install from it |

### Phase 4, in order
1. Engine E5 with the `host` driver.
2. Engine E4.
3. `hyperv`.
4. `vz` macOS guests.
5. `wincontainer`.
6. Engine E6.

### Review
One independent review round each for:

| Slice | Must be shown |
|---|---|
| S3 | No path from guest to LAN or host files |
| S4 | KMS use, token scope, signature and replay handling, private-repo refusal |
| S9 | No path to an unapproved lease without a current acceptance |
| S10 | Unsigned and downgraded updates refused |

Feature gaps found in review are separate work.

---

## 11. Settled decisions

- The runner is written in iyi. GitHub's official runner is not wrapped.
- Sandbox per job by default; bare metal only when the donor opts a machine in.
- Public help is the maintainer's explicit, informed risk acceptance. No per-job gate and no guarantees.
- Private repos are open to any maintainer, limited to donors approved by name unless the maintainer accepts the risk of opening the repo to any donor, with a warning that iyi's TLS is unaudited.
- One hosted service, in a new dedicated Google Cloud project with a $100 monthly budget alert.
- Domain `goodrunner.dev`, bought once the price is confirmed. GitHub App `goodrunner-app`. Abuse reports go to the maintainer of good-runner.
- Donated Macs may run macOS jobs for chosen repos after the donor accepts an Apple licence warning.
- Approved dependencies: iyi-web, iyilang `db`, `pg`, `miyrate` (needs a licence file before shipping); Ubuntu 24.04, Node 24 and Docker Engine in the job image; Firecracker and a Linux kernel build; Cloud Run, Cloud SQL, KMS, Secret Manager, Scheduler, Terraform, GHCR; image generation for the logo and art.

Purchases that need a real price are approved when reached: a rented Mac to test macOS guests, and code-signing certificates for public installers.

---

## 12. Biggest risks

| Risk | Retired by |
|---|---|
| Flaw in iyi's unaudited TLS exposes tokens or private code | Warned in the UI; seek an independent review of `std/tls` |
| GitHub refuses or changes the protocol for a non-official runner | S1, against real GitHub. Then a daily canary, and `runner_version` served centrally. GitHub requires runners to update within 63 days of a new release |
| Engine differences make jobs pass or fail wrongly | Ported official test vectors; unsupported features fail by name; one canary per feature |
| Secret leaks into logs | S1's masking canary |
| Sandbox can reach the donor's LAN | Design already measured; S3 repeats the denials from inside a real job |
| App key compromise | KMS from the first deploy; never a file in the service |
| iyi defects under long-running load | S5 and S8 keep an agent enrolled continuously; fix upstream in iyi |
| GitHub starts charging for self-hosted minutes on private repos | Announced, then postponed with no date. No design impact |

**Come back to me if:**
- GitHub rejects the iyi runner for reasons beyond a version string.
- GitHub refuses run-scoped labels in any form.
- Docker inside the guest can't use the redirect. I measured only processes running directly in the guest.
- Firecracker's vsock can't support the host-dials-guest pool.