<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/wordmark-dark.svg">
  <img src="brand/wordmark-light.svg" alt="good-runner" width="320">
</picture>
</p>

**Run GitHub Actions jobs on your own machines, or on machines other people donate.**

![A small desktop computer sitting idle on a bookshelf between old books, a jar of screws and a lamp](brand/banner.png)

A good computer can spend most of its day doing nothing, while an open-source project waits in a queue for a runner. good-runner connects the two. A donor picks the repos their machine helps. A maintainer changes one line in a workflow. The job runs on the donor's machine, by default in a VM that is thrown away afterwards, and GitHub shows it like any other run.

> [!IMPORTANT]
> [goodrunner.dev](https://goodrunner.dev) is live and open to anyone with a GitHub account. A [hosted Linux job](https://github.com/good-runner-ci/good-runner/actions/runs/51402810469) has run on an enrolled donor machine.

## Install on your computer

You don't need to be a developer. You need a GitHub account and one of the computers below.

| Your computer | Download | Then |
|---|---|---|
| Mac with Apple silicon, macOS 26 or later | `good-runner-macos.dmg` from the [latest release](https://github.com/good-runner-ci/good-runner/releases/latest) (0.0.27 and earlier: `good-runner-macos.pkg`) | Drag Good Runner onto Applications, open it and follow the steps |
| Windows 10 or 11 | [good-runner-setup.exe](https://github.com/good-runner-ci/good-runner/releases/latest/download/good-runner-setup.exe) | Run it. If Windows says it protected your PC, choose **More info**, then **Run anyway** |
| Ubuntu or Debian, Intel or AMD | [good-runner-linux-x64.deb](https://github.com/good-runner-ci/good-runner/releases/latest/download/good-runner-linux-x64.deb) | Open it to install, then open **Good Runner** from your applications |
| Ubuntu or Debian, ARM | [good-runner-linux-arm64.deb](https://github.com/good-runner-ci/good-runner/releases/latest/download/good-runner-linux-arm64.deb) | Open it to install, then open **Good Runner** from your applications. Firecracker jobs require KVM |

A page opens with a code. Press **Connect**, sign in with GitHub and check that the fingerprint matches. That's it: Good Runner starts with your computer, and you choose its repos on [goodrunner.dev](https://goodrunner.dev).

A small Good Runner icon sits in your menu bar (the notification area on Windows, the top bar on Ubuntu). It shows what your computer is doing, and its menu pauses new jobs, opens a status window or takes you to the website. The window shows today: the hours your computer takes jobs, which you can drag, and each job it ran with its project, name and result. On a Linux desktop that shows no status icons, open **Good Runner status** from your applications instead.

While your computer can take jobs and is plugged in, Good Runner stops it from going to sleep, so it doesn't drop out. The screen can still turn off, and a laptop on battery sleeps as usual. **Stay awake when plugged in**, beside the hours in the status window, turns this off between jobs. [Details](docs/installers.md#staying-awake).

**Quit Good Runner**, in the menu and the window, stops it completely until you open it again, sign in or restart. If a job is running it asks whether to finish that first. To keep Good Runner running without its icon, turn off **Show in the menu bar** (**Show in the taskbar** on Windows and Linux) at the bottom of the window; open Good Runner to turn it back on.

**It keeps itself up to date.** Once a release is promoted, your computer finishes the jobs it has and moves to it: the agent, the icon and the tools the installer brought. Updates must be signed with the project's release key, and a new version that keeps failing to start is rolled back. Docker Engine on Windows and Apple's `container` on a Mac are kept current by a small updater with administrator rights; a Mac asks for your password for it once, at **Finish setup**. If you installed 0.0.23 or earlier on Windows or Linux, run a newer installer once. [How updates work](docs/installers.md#updates).

**By default, jobs run sandboxed with your system's own technology, and none of your files are shared with them:** Apple's `container` on a Mac, Linux virtual machines and Windows containers on Windows, and Firecracker virtual machines on Linux hosts with KVM. Running a job directly on your computer is off unless you turn it on.

Setting up brings what jobs need: Apple's `container` on a Mac (at **Finish setup**, unless you already have it), Virtual Machine Platform and, except on Home, Docker Engine on Windows, Firecracker on Linux, plus Node, and Git on Windows. Windows needs one restart. Windows Home support is new and not yet tried on a Home PC; it would run Linux jobs only, as Windows container jobs need Pro or better.

To remove it, use **Remove Good Runner** in the menu bar icon on a Mac (**Uninstall Good Runner** in Applications if you installed from the package), **Apps** in Windows Settings, or your software centre on Linux.

**Short on space? Keep job data on another drive.** In the status window, the **Job data** row says where it is and lets you choose another drive, or bring it back. Only what Good Runner's own virtual machines and jobs write moves; what a container service shares with you stays:

| Your computer | Moves to the drive | Stays on the internal disk | Drive needed |
|---|---|---|---|
| Mac | The macOS VM image, each macOS job's disk, and the download that builds the image | Linux jobs (they live in Apple's `container`), jobs without a sandbox, the programs | APFS, local |
| Windows | The Linux VM's guest and each job's disk, and the files of jobs without a sandbox | Windows container jobs (Docker's data), Node, Git, the programs | NTFS with a drive letter, not compressed or encrypted |
| Linux | The files of jobs without a sandbox, and each microVM job's disk once an administrator agrees | The guest image and its download (about 306 MB compressed), Firecracker, the programs | ext4, xfs or btrfs, local |

While the drive is unplugged, the jobs that need it wait and nothing is written to the internal disk in its place. Removing Good Runner removes its folder from the drive and nothing else; if the drive is away then, it tells you which folder is left. [Details](docs/installers.md#job-data-on-another-drive).

## How a job travels

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/job-path-dark.svg">
  <img src="docs/images/job-path-light.svg" alt="GitHub tells the coordinator a job is queued. The coordinator picks a machine and gives it one job. On the donated machine, the engine runs the steps in a throwaway VM and sends the steps, logs and result straight to GitHub." width="880">
</picture>
</p>

1. GitHub tells the **coordinator**, a small hosted service, that a job is waiting.
2. The coordinator finds an idle machine whose owner chose that repo, and gives it that one job. The **agent** on the machine starts a fresh VM.
3. The **engine** inside the VM talks to GitHub directly: it fetches the job, runs the steps, and streams the logs back. The coordinator never sees your code, logs or secrets.

When the job ends, the VM is destroyed. The engine is written from scratch in [iyi](https://iyi.dev). It isn't a wrapper around GitHub's own runner.

## Asking for a machine

A workflow asks for a donated machine through its `runs-on` label:

```yaml
jobs:
  test:
    runs-on: good-runner/linux-arm64/${{ github.run_id }}
    steps:
      - uses: actions/checkout@v4
      - run: make test
```

The label always has the same shape:

```text
good-runner/<os>-<arch>/<run_id>[/<name>]
```

| Part | What to write |
|---|---|
| `<os>` | `linux`, `macos` or `windows` |
| `<arch>` | `x64` or `arm64` |
| `<run_id>` | `${{ github.run_id }}`, always. GitHub gives a runner any waiting job with a matching label, so this is what ties a machine to your run. A label without it is ignored |
| `<name>` | Optional. Use it to tell jobs in the same run apart |

## Whose machine, whose repo

**If you donate a machine,** you choose the repos it works for and put them in order. It takes a job from the first repo that has one waiting, then moves down the list. You can pause it, or set the hours it works, on the website or in the app. There is one schedule, and the last change wins.

**If you maintain a public repo,** nobody's machine gets your jobs until you say so. You can approve machines one at a time, or turn on public help, which lets any donor who picks your repo run its jobs. Turning it on means accepting the risks below first.

**If you maintain a private repo,** it is closed to begin with: only machines you have approved get its jobs. You can open it to any donor as well, after accepting a separate and plainer notice. Strangers can then read its code and every secret its jobs see, they can keep copies after you turn it off, and anyone who knows or guesses the repo's name can join. A private repo is never listed or searchable, open or not. If its visibility changes on GitHub, it closes again.

### A donate button for your README

[![Donate idle time with good-runner](https://goodrunner.dev/badge/good-runner-ci/good-runner.svg)](https://goodrunner.dev/donate/good-runner-ci/good-runner)

One click on the badge opens a page with one button. Pressing it signs the visitor in with GitHub if it has to, accepts the donor notice shown there, and puts your repo at the end of their list. Copy it from your repo's page on [goodrunner.dev](https://goodrunner.dev/setup), or write it yourself:

```markdown
[![Donate idle time with good-runner](https://goodrunner.dev/badge/OWNER/REPO.svg)](https://goodrunner.dev/donate/OWNER/REPO)
```

| Your repo | What a click does |
|---|---|
| Public, with public help on | The donor starts right away |
| Public, with public help off | You get a request, and approve each machine |
| Private, opened to any donor | The donor starts right away |
| Private, closed | People you have invited can accept. Everyone else gets the page an unknown repo gets |

On a public repo the badge says how many machines are helping, once there is one: machines whose owner chose the repo, that may run its jobs, and that have been in touch within the last 7 days. It can be a few minutes behind, because GitHub caches images. A private repo's badge never has a number. It is the same file an unknown repo gets.

## Platforms

The aim is for every kind of machine to run jobs for its own system, and Linux jobs as well. This is what the code on `main` does today:

| Label | State | Donor's machine | Where the job runs |
|---|---|---|---|
| `linux-arm64` | **Built.** It has run [a real GitHub job](https://github.com/good-runner-ci/good-runner/actions/runs/51092408166) | Mac with Apple silicon, macOS 26 or later | Linux VM, through Apple's `container` |
| `linux-arm64` | [A GitHub job](https://github.com/good-runner-ci/good-runner/actions/runs/52278506612) ran under nested virtualization on Apple silicon, with a synthetic CPU cache topology supplied to the jailer. A physical ARM Linux host has not been tested | ARM Linux with KVM | Linux VM, through Firecracker |
| `macos-arm64` | **Built.** The engine has run [a real GitHub job](https://github.com/good-runner-ci/good-runner/actions/runs/51159680772) | Mac with Apple silicon | Directly on the Mac, with no sandbox |
| `windows-x64` | **Built.** The engine has run [a real GitHub job](https://github.com/good-runner-ci/good-runner/actions/runs/51159898705) | Windows PC | Directly on Windows, with no sandbox |
| `linux-x64` | **Built.** It has run [a real GitHub job](https://github.com/good-runner-ci/good-runner/actions/runs/51465002390) through the donor's helper service | Linux PC with KVM | Linux VM, through Firecracker |
| `linux-x64` | **Built.** It has run [a real GitHub job](https://github.com/good-runner-ci/good-runner/actions/runs/51511141410) on a hosted Windows runner | Windows 10 or 11, Home or Pro. Not yet run on a Home PC | Linux VM, through the Host Compute Service, with no network card |
| `macos-arm64` | **Built.** One [hosted VM job](https://github.com/good-runner-ci/good-runner/actions/runs/51401199473) has passed | Mac with Apple silicon, macOS 27 or later | Donor-built macOS VM, after accepting the Apple license warning and choosing repos |
| `windows-x64` | **Built.** It has run [a real GitHub job](https://github.com/good-runner-ci/good-runner/actions/runs/51442091404) on a hosted runner | Windows 10 or 11 Pro, Enterprise or Education, with Docker in Windows containers mode | Windows Server Core container, isolated by Hyper-V, with no network card |

A Windows container job reaches the network only through an HTTP proxy inside the container, set in `HTTP_PROXY` and `HTTPS_PROXY`. git, curl, Node and PowerShell use it. A tool that ignores those variables gets no network. Certificate revocation isn't checked there, as it isn't in the Linux sandboxes. Microsoft licenses these containers on desktop Windows for test and development only, so they are for builds and tests, not releases.

On a Linux PC, starting a Firecracker VM needs root. The installer adds a small root service, `good-runner-firecracker`, that only starts and stops jailed VMs for your account and updates itself and Firecracker from signed releases; the agent itself runs unprivileged. The kernel and root filesystem come from the release and are checked against its signed manifest before use.

Intel Macs are not supported yet. The Mac release requires Apple silicon.

A Mac offers macOS jobs only while it has about 30 GiB of disk free, so a job never starts without room for its VM.

A machine only runs jobs without a sandbox if its owner turns that on.

### What the engine can run

| Works | Not yet |
|---|---|
| JavaScript actions, such as `actions/checkout`, with their pre and post steps; composite and local actions | Job containers, service containers and Docker actions |
| `run` steps in `bash`, `sh`, `pwsh`, `powershell`, `cmd`, `python` and custom `shell:` commands holding `{0}`; caches, artifacts and OIDC tokens | |
| Expressions, `hashFiles()`, step outputs, environment files, secret masking | |

When a job needs something the engine doesn't support, the step fails and says what is missing. It is never skipped quietly.

## Who can see what

Running someone else's code, or running your code on someone else's machine, takes trust. good-runner makes some of that trust unnecessary. It can't remove the rest.

**If you donate a machine,** treat every job as hostile. In a sandbox, good-runner does.

- The VM has no network card. Its traffic goes through the agent, which allows only ports 80 and 443 on public internet addresses. It refuses your home network and the machine itself.
- A job is stopped after 1 hour, or 6 hours where the maintainer has approved your machine.
- Jobs still use your internet connection, so they can see your public IP address.
- On a Mac, a job's disk use isn't capped yet, so a bad job could fill your disk.
- Without a sandbox, a job can do anything your user account can.

**If you maintain a repo,** remember that the machine belongs to someone else.

> [!WARNING]
> The machine's owner can read everything a job is given: your code, its `GITHUB_TOKEN` and its secrets. They can fake a passing result or poison a cache, and good-runner can't detect it. Don't build releases, deploy, or use signing keys on a donated machine.

Two more things to know. The GitHub App needs permission to administer a repo, because GitHub requires that to add a runner, and that permission allows far more than adding runners. And iyi's encryption code has not had an independent review.

The [threat table in the specification](docs/spec.md#5-trust-boundaries-and-abuse-cases) lists each risk, what controls it, and what remains.

## Build and test

You need [iyi 0.22.0](https://github.com/iyilang/iyi/releases/tag/v0.22.0), which has builds for macOS on Apple silicon, Linux x64 and Windows x64.

```sh
git clone https://github.com/good-runner-ci/good-runner.git
cd good-runner
iyi mod tidy --check
iyi test
```

The first `iyi` command also fetches the dependencies. Tests that need Postgres are skipped unless `DATABASE_URL` is set.

There are three programs:

```sh
iyi build cmd/good_runner/main.iyi -o /tmp/good-runner   # the agent on a donor's machine
iyi build cmd/gr_engine/main.iyi -o /tmp/gr-engine       # the engine that runs a job
iyi build cmd/coordinator/main.iyi -o /tmp/coordinator   # the hosted service
```

`/tmp/good-runner --help` lists the agent's commands. To run jobs in a VM, the agent also needs the signed `images.manifest` and `images.manifest.sig` from a release beside its executable. The manifest contains the immutable guest image digests configured by the repository's `LINUX_ARM64_IMAGE` and `LINUX_X64_IMAGE` variables. Changing either variable requires a new release and updated agent manifests before machines can accept the new image.

Before sending a change, check its formatting:

```sh
iyi fmt --check wire sandbox engine agent cmd coordinator
```

[PATH.md](PATH.md) explains how maintainers run a real GitHub job through the engine.

## Find your way around

| Folder | What's in it |
|---|---|
| [`engine/`](engine) | Speaks GitHub's runner protocol and runs the steps |
| [`agent/`](agent) | Enrols a machine, takes jobs, and starts and destroys sandboxes |
| [`sandbox/`](sandbox), [`guest/`](guest) | The sandboxes, and the rules for what a job can reach |
| [`coordinator/`](coordinator) | The web pages, GitHub App and scheduler |
| [`wire/`](wire) | The label and the messages the parts send each other |
| [`docs/`](docs) | The [specification](docs/spec.md) and a [clickable mock of the site](docs/mocks) |

## Licence

[Apache License 2.0](LICENSE)
