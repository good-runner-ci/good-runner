# Installers

One download per system. A person who has never opened a terminal can install it, connect the machine and remove it.

## What the donor does

1. Press the download button for their system on the add-a-machine page.
2. Open the file. On Windows and Linux, follow the wizard. On a Mac, drag Good Runner onto Applications and open it. Two optional choices are off: **run jobs without a sandbox**, and on a Mac **macOS jobs**.
3. A page opens in their browser with the machine's code and fingerprint. They press **Connect**, sign in with GitHub and compare the fingerprint.
4. Done. Repos are chosen on the website. Hours are one schedule, changed there or in the status window, and the last change wins.

## Downloads

| System | File | Signed by |
|---|---|---|
| macOS 26+ on Apple silicon | `good-runner-macos.dmg` | Developer ID Application, notarized (the app and the image) |
| Windows 10/11 x64 | `good-runner-setup.exe` (Inno Setup) | Azure Artifact Signing |
| Ubuntu/Debian x64 and arm64 | `good-runner-linux-<arch>.deb` | release checksums |

Names carry no version so `releases/latest/download/<name>` always works.

## What each installer brings

| | macOS | Windows | Linux |
|---|---|---|---|
| Linux jobs | Apple `container`, downloaded and installed by the password step when it is missing | Virtual Machine Platform (Hyper-V on Server), guest disk and kernel | x64 and arm64: Firecracker and jailer, embedded; `curl iproute2 e2fsprogs` as package dependencies. KVM is required |
| Native jobs | Node 24 inside the app, copied beside the engine | Node 24 and Git for Windows (downloaded, checksum pinned) | Node 24 beside the engine |
| Extra | macOS VM setup if chosen | Except on Home: Hyper-V, and Docker Engine for Windows container jobs unless Docker is already there | |
| Remove | Remove Good Runner in the menu | Windows Settings, Apps | the software centre or `apt remove` |

Removing also deletes job data kept on [another drive](#job-data-on-another-drive).

Windows Home support is new and not yet tried on a Home PC; it would run Linux jobs only. The installer adds the account to Hyper-V Administrators, whose members can manage any virtual machine on the PC; on Windows that is close to administrator access, and the job itself runs inside the VM, not as that account.

On Windows, Good Runner is installed for the person signed in, not for the account that approves setup. Someone without administrator rights types an administrator's password at the prompt; the agent, its files and its startup task are still theirs, and they are the account added to Hyper-V Administrators. Windows lets a standard user's task run only while they are signed in, so their PC takes jobs only then, and setup asks for a restart after adding them to a group. An administrator's PC takes jobs whether or not anyone is signed in, unless Windows will not run a task for the account while it is signed out, as with an Entra ID (`AzureAD\name`) account; setup notices and runs theirs while they are signed in.

A Windows PC that cannot run Linux jobs says why and what to do about it, in Good Runner's window, in `good-runner status` and on the machine's page on goodrunner.dev: virtualization off in the BIOS, Virtual Machine Platform off, a restart or a sign-in still to do, an account outside Hyper-V Administrators, or a guest download that failed. It keeps checking and offers Linux once that is gone.

Where a Windows PC has a Docker service, Good Runner's own or not (`docker`, or Docker Desktop's `com.docker.service`), setup and the updater put the person it was installed for in `docker-users`, and let that group start the service when it has stopped. The grant does not let them stop or reconfigure it, and nothing else about somebody else's Docker is changed. PCs set up by an earlier release get this from the updater on its next run; a new group membership applies from the next sign-in.

Docker Engine and containerd drive Windows containers through the same Windows Host Compute Service, so switching to containerd would not make jobs faster. The overhead worth avoiding is Docker Desktop, which the installer never brings.

## The Mac app

The disk image holds Good Runner and an Applications shortcut. The app carries what it installs in `Contents/Resources/agent`: the agent, engine, VM files, manifests, Node, `install.sh` and the small app archive that updates later replace. `agent/firstrun.iyi` holds the steps, and the first-run window calls them:

1. Opened from the disk image, or from where macOS translocated a download, it offers to move itself to Applications (the donor's own `~/Applications` when the shared one is closed to them) and opens there.
2. If the donor has no agent, or an older one, `install.sh` runs as the donor. It writes the same two LaunchAgents the package did and publishes `app/<version>`.
3. The two choices are recorded. Choosing macOS jobs starts `good-runner macos setup` in the background.
4. The password step, or skip it. It installs the updater, and Apple's `container` when needed. Nothing before this asks for a password or leaves a file owned by root, and **Finish setup** stays in the menu.
5. Connect, in the window.

`good-runner-app install [--bare-metal] [--macos-jobs] [--no-admin]` does steps 2 to 4 without a window and records exactly the choices passed. It does not connect; `good-runner setup` does.

**Remove Good Runner** in the menu (`good-runner-app uninstall`) removes the agent, its files and the app. It asks for a password only when something belongs to an administrator. Apple's `container` stays.

Releases up to 0.0.27 shipped a `.pkg`. Those Macs need nothing: the agent and menu app update as before, the menu shows **Finish setup**, and that one password installs the updater and clears away what the package left as root. Their **Uninstall Good Runner** app keeps working.

## Job data on another drive

A donor picks a folder on another drive, in the status window or with `good-runner storage set FOLDER`. Good Runner keeps a `good-runner` folder there. Only what its own drivers write moves; what a container service shared with the donor stores stays.

| | Moves | Stays on the internal disk |
|---|---|---|
| macOS | The macOS VM image (`vz/base`), each macOS job's disk (`vz/run`) and the base-build download | The agent, engine, `gr-vz`, tools image and Node; sockets and locks; workspaces of jobs without a sandbox; Apple `container` data, so all Linux jobs |
| Windows | The Linux guest and its download (`hyperv/images`), each VM's disk (`hyperv/vms`), and the `work` and `tools` of jobs without a sandbox | The agent, Node and Git; sockets and process records; Docker data, so Windows container jobs |
| Linux | The `work` and `tools` of jobs without a sandbox, and each Firecracker job's disk after the administrator step | The guest image and its download (about 306 MB compressed), the helper and Firecracker, sockets and process records |

The drive must be APFS on a Mac, NTFS on a drive letter on Windows (not a compressed or encrypted folder), or ext4, xfs or btrfs on Linux, and local. It needs room for the data, 20 GB of growth and a 10 GB reserve. An unencrypted drive, or one that ignores file ownership, is allowed with a notice. While it is away, jobs that need it wait and the window names the drive; jobs of the same kind are not run without a sandbox instead. `good-runner storage builtin` moves the data back, and `good-runner storage abandon --yes` gives up a lost drive.

The folder you choose, and every folder above it, must be a real folder, not a link or a junction. Good Runner takes over an existing `good-runner` folder only if it is empty or this computer made it. On a Mac with job data on a drive, macOS jobs run without a sandbox only while the macOS VM can run them too. If a moved copy does not check out, the old copy is kept and moving back uses it as it is.

On Linux, Firecracker's disks are the root helper's, so only an administrator names the drive, or takes it back:

```sh
pkexec /usr/local/lib/good-runner/good-runner firecracker-storage set FOLDER
pkexec /usr/local/lib/good-runner/good-runner firecracker-storage builtin
```

The window asks for the password after the agent has recorded the move, so a move it refuses changes nothing for root. From the command line, run the step once `good-runner storage status` shows the new folder.

Root writes only to `good-runner-vm` at the drive's mount point, which it owns, and bind-mounts it over `/var/lib/good-runner/jail`.

**Removing Good Runner** deletes the known folders under the `good-runner` folder that carries this installation's marker, and leaves everything else. It runs `good-runner storage erase` as the donor. On Windows, setup and removal read, write and delete everything under the donor's profile through one-off tasks without administrator rights, so a junction there leads them nowhere the donor couldn't go; the setup log is `%ProgramFiles%\Good Runner\install.log`. On Linux it also empties `good-runner-vm` and lets the drive go before anything is removed. If the drive is away, the uninstaller says which folder is left (on Linux, `good-runner-vm` is not named: only the drive's identity is recorded).

## Agent contracts

- `good-runner setup` connects this machine: enrols if needed, writes `connect.html` beside the state file, opens it in the default browser and waits for approval. Already connected, it opens the machines page, unless the account has removed this computer, when it connects it again with a new key. `setup --relink` always does.
- `good-runner disconnect` asks the coordinator to revoke this computer, then forgets the enrolment whether or not it heard. The old key is kept beside the state file as `state.removed-*.json` and never used again. A running agent notices and waits to be connected again.
- An agent told its machine is revoked does the same and stays up, waiting.
- `good-runner run` on a machine that isn't connected yet waits for it instead of exiting.
- `good-runner bare-metal on|off` records the donor's consent beside the state file. `run` reads it. The website opt-in is still required as well.
- The engine looks for `node` in `GOOD_RUNNER_NODE`, then `node/` beside itself, then `PATH`.
- `run` fetches any guest image the signed manifest names and the machine can use but lacks, so work that needed a restart finishes by itself.
- On Windows, `run` stays as a parent that starts the agent again when it exits, because Task Scheduler does not restart a program that fails.
- A check-in sent more than 90 seconds after the last one says why, and the machine's page shows it to its owner: what the agent noted in `trace` beside the state file and, on Windows, the power events in the System log. Only event kinds, times, numeric reasons and Good Runner versions are sent. The first check-in on Windows reads back 72 hours. Nothing from before the computer was connected to its current account is read or sent.
- `good-runner app` starts the newest menu app: the donor's copy if there is one, otherwise the installed one.

## The status window

`good-runner-app window` draws today from the files the agent keeps beside its state file. It never calls the coordinator: signed requests share one counter with the agent, and a repeated number freezes the machine.

| File | The window |
|---|---|
| `status.json` | reads the state, limits, hours, trouble and waiting version |
| `jobs.json` | reads the last 48 hours of jobs; only today's are drawn |
| `connect.json` | reads the code and fingerprint while setup waits; Cancel deletes it |
| `hours.request.json` | writes new hours here, and the agent sends them with its next sync |
| `policy`, `bare-metal` | writes pause and the choice to run jobs without a sandbox |
| `keep-awake`, `awake` | writes whether to stay awake; reads whether the agent is holding sleep off now |
| `icon` | writes `off` to hide the icon; the program behind it stays, looks every second and shows it again on `on` |
| `quit` | writes and reads a quit; see below |

- Hours are drawn in the computer's own time and saved with the name of its zone. If the system names no zone, the window sends the donor to the website instead of guessing.
- Hours set in several pieces on the website are shown without handles. **All day** and **Nights only** replace them.
- Project and job names come from strangers. They are drawn as plain text, and a job links only to `https://github.com/<owner>/<name>/actions/runs/<id>`.
- **Restart Good Runner** runs `launchctl kickstart` on a Mac, `pkexec systemctl restart` on Linux and the `good-runner` task on Windows. If the system refuses, the window says to restart the computer.
- The typefaces are embedded. `good-runner-app licences` prints their licences.
- The window has no system title bar: the header moves it, and a double click there does what the system does with one. A Mac keeps AppKit's own three lights. Windows keeps its border, shadow, round corners and snapping, with our Minimise and Close. On Linux the window manager is asked for no decorations and does the moving and resizing; where none offers that (`_NET_WM_MOVERESIZE`), the window keeps the frame it is given.

## Quitting

**Quit Good Runner** ends the agent, its jobs' engines, the icon and any window, and nothing starts them again until the donor opens Good Runner, signs in or restarts. The app writes `after-jobs` or `now` to `quit` beside the state file. The agent looks every second, answers there, takes no more jobs, tells the coordinator, and writes `done` last; everything of the app ends when it reads that. The next start removes the file. A macOS download that was under way ends too and is taken up again by the next start.

| | How it stays down | How opening the app starts it | Password |
|---|---|---|---|
| macOS | the agent has launchd let go of its job; the plist stays for the next sign-in | the job is loaded again | none |
| Windows | the startup task ends, and Task Scheduler does not repeat it | the app runs the task, which setup lets the donor do | none; a PC set up with 0.0.29 or earlier may ask for approval when Good Runner is opened after a quit, until a newer installer is run |
| Linux | the agent exits with 86, which `good-runner.service` does not restart after; `good-runner-firecracker.service` stops with it | the app makes the file `open`, and `good-runner-open.path` starts the service | none; a computer set up with 0.0.29 or earlier asks for an administrator's password the first time it quits |

The administrator's updater on Windows and macOS is not part of this: it still runs for a moment every hour.

## Staying awake

A computer that sleeps drops out, and cannot come back for a job on its own. On mains power the agent holds system sleep off for as long as **Stay awake when plugged in** is on, whether or not it is connected, paused, inside the donor's hours or able to run anything. A laptop on its battery is left to sleep, and a desktop with no battery counts as plugged in. The screen may still turn off, sleep chosen by hand still works on macOS and Windows, and no power setting changes. The switch in the status window, or `good-runner keep-awake off`, lets the computer sleep between jobs; a running job still holds it. The hold carries over when the agent restarts itself, for an update for one. On Windows a second process covers that restart, and lets go once the new agent holds, the switch goes off or the computer is on battery.

| | What holds it | How it ends with the agent |
|---|---|---|
| macOS | `caffeinate -s -w <agent>` | caffeinate watches the agent's process |
| Windows | a power request for the system, listed by `powercfg /requests` | the handle closes with the process |
| Linux | `good-runner-awake.service`, root's `systemd-inhibit` for `sleep`, started while the agent's file `keep-awake.hold` is there | the unit watches the agent's process |

On Linux root holds it because logind ignores a sleep inhibitor of the account that asks to suspend, so one the agent held would not stop the donor's own desktop dozing off. While it is held, choosing Suspend by hand asks for an administrator. A computer set up before this needs **Allow once** in the status window, or a newer installer.

## Updates

A donor installs once. After that each machine moves to the release marked **latest** on its own.

### The feed

The coordinator reads [`releases.json`](https://github.com/good-runner-ci/good-runner/releases/latest/download/releases.json) from the latest release, one signed entry per platform, and offers the machine's entry in its sync reply. Each instance keeps it for 60 s, retries 30 s after a failed fetch, keeps the last good copy, and refuses one that is missing a platform. `GET https://goodrunner.dev/v1/release` returns what it is serving, or 503 before its first good fetch.

### On the machine

- The agent installs only a newer version whose signature, URL and checksum match. While one is waiting it takes no new jobs, and it swaps files once its current jobs end.
- The new agent must report its own version before it replaces the old one. The old files are kept in `previous-<version>/`.
- A failed update changes nothing. The menu app says why, and the agent retries after 1 minute, doubling to 1 hour.
- When the new agent starts, it brings forward what an installer put beside it: the menu app (a copy the donor owns, under `good-runner/app/`), Node, Git on Windows, and on Linux the root helper with Firecracker. A Mac that had built a macOS VM image builds the new one if its Xcode matches, and otherwise says which Xcode it needs.
- Docker Engine on Windows and Apple's `container` on a Mac are kept at the versions each release pins by the updater: the same signed binary, installed where only an administrator can change it, run as root or SYSTEM at boot and hourly. It replaces itself from the signed feed. The Windows setup program installs it; on a Mac the password step does.
- A disk image, package or setup program older than the installed agent leaves the newer one in place.

Machines installed from 0.0.23 or earlier: a Mac needs nothing. A Linux agent updates, and one run of a newer package brings the root helper and the app forward. Windows needs one run of a newer setup program.

### Rollback

A new version that reaches its fifth start without one successful sync is replaced by the previous one and not installed again. The machine takes the next higher version.

To stop a bad release that is already latest, mark the previous release latest, then ship a higher version. Agents never accept a downgrade, so machines that already moved stay until that version arrives.

### Frozen asset names

Installed agents build these URLs themselves, so renaming or removing one strands every machine that expects it. `<p>` is `linux-x64`, `linux-arm64`, `macos-arm64` or `windows-x64`; the Windows programs end in `.exe`.

| Asset | Notes |
|---|---|
| `good-runner-<p>`, `gr-engine-<p>`, and each with `.update.json` | Agent and engine |
| `gr-app-<p>.tar.gz` and `.update.json` | Menu app. macOS: `Good Runner.app/`; Linux: `good-runner-app`, `good-runner.png`; Windows: `good-runner-app.exe`, `good-runner.ico` |
| `images.manifest`, `images.manifest.sig` | Signed image references |
| `macos-recipe.json`, `gr-vz-macos-arm64`, `macos-tools.img` | macOS jobs |
| `linux-x64-hyperv.vhdx.gz`, `linux-x64-hyperv-kernel` | Linux guest on Windows; the manifest names both digests |
| `releases.json` | The feed |

## Release

`release.yml` runs on version tags, in this order:

1. Build and sign every platform, then attach the installers to a draft release.
2. Publish it as a **prerelease**. Its assets are public at their signed URLs, and no machine is offered it.
3. On hosted Ubuntu x64, Ubuntu arm64, macOS and Windows, install the current public release (on a Mac its disk image, or its package up to 0.0.27), serve the candidate from a loopback coordinator and touch nothing. Each must reach the candidate from its real URLs. A base release without the `gr-app-*` archives skips the Windows run, and on Linux the helper and running-app checks.
4. Promote: refuse a version older than latest, mark it latest, and wait until `/v1/release` offers it.

A release that fails step 3 stays a prerelease. Signing runs only in this workflow:

| Name | What it is |
|---|---|
| `MACOS_APPLICATION_P12`, `MACOS_P12_PASSWORD` | The Developer ID Application certificate |
| `NOTARY_KEY`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` | App Store Connect API key |
| `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `AZURE_SIGNING_ENDPOINT`, `AZURE_SIGNING_ACCOUNT`, `AZURE_SIGNING_PROFILE` (variables) | Azure Artifact Signing through OIDC |

The Mac values and the notary key are repository secrets. Pull requests build unsigned. A tag build without the Mac values fails; without the Azure variables the Windows setup ships unsigned.

## Proof

CI installs each installer silently on a clean hosted runner, checks the service is registered and waiting, then uninstalls and checks nothing is left running. Each also uninstalls with job data on a second volume and requires it gone, with a file beside it untouched. On the Mac, `packaging/test-dmg.sh` moves the app out of the mounted image, installs without the password step, and checks that nothing belongs to root and that removal asks for no password. `packaging/test-updater.sh` starts from the old package's layout and runs the password step and the updater as root. Hosted runners can't start Apple VMs, so the Mac's first job is proven on a real Mac.

`packaging/test-window.sh` draws the status window off screen on Ubuntu, macOS and Windows, from invented files and a fixed clock. It checks that closed hours are not green, a failed job is hollow and amber appears only with trouble, then drags a handle and reads back `hours.request.json`. It draws every step of the first run on a Mac too, from the disk image to connected, with each failure a donor can meet. The pictures are uploaded as `status-window-<os>`; compare them with the mock by eye.

For updates, `packaging/test-update.sh` and `test-update.ps1` run on Ubuntu x64, macOS and Windows in pull requests: two builds signed with a test key, the first installed with its real installer, the second offered. They also require a tampered release to be refused and a crashing one to roll back. A macOS VM image rebuild needs a real Mac.

## Order

1. Agent contracts.
2. Linux package.
3. macOS disk image and signing.
4. Windows setup.
5. Website and README.
6. Release and prove each download.
