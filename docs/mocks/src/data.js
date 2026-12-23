// Realistic sample data for the mock. Nothing here is fetched.
const TODAY = "21 Dec 2026";
const HOUR = 14; // the mock's clock reads 14:32

const OS_NAMES = {
  "linux-arm64": "Linux arm64",
  "linux-x64": "Linux x64",
  "macos-arm64": "macOS arm64",
  "windows-x64": "Windows x64",
};

// The accounts GitHub offers at sign-in. Each one shows a different part of the product.
const PEOPLE = {
  "mara-quill": "New to good-runner. No repos picked, no machines added.",
  "hollis-tan": "Helps five repos with six machines, and maintains five repos.",
  "petra-lund": "Both of her machines went offline this morning.",
  "t-varga": "This account has been suspended.",
};

// queue: jobs waiting now, by system. help: "public" (public help on) or "approved" (named donors only).
// oldest: how long the oldest job has waited. mins: a typical job. job: the job each system would run next.
const REPOS = {
  "iyilang/iyi": { about: "Compiler and standard library for the iyi language", help: "public", queue: { "linux-arm64": 3, "linux-x64": 4 }, donors: 31, oldest: "18 minutes", mins: 26, job: { "linux-arm64": "ci / test (linux-arm64)", "linux-x64": "ci / std (linux-x64)" } },
  "brightwater/flood-gauge": { about: "River level alerts for towns downstream of the Brightwater dam", help: "public", queue: { "linux-x64": 2 }, donors: 12, oldest: "9 minutes", mins: 31, job: { "linux-x64": "build / integration" } },
  "good-runner-ci/good-runner": { about: "This project: the runner, the agent and these pages", help: "public", queue: { "linux-arm64": 1, "linux-x64": 1 }, donors: 9, oldest: "4 minutes", mins: 12, job: { "linux-arm64": "path / engine", "linux-x64": "path / agent" } },
  "kerbline/routes": { about: "Wheelchair routing from surveyed kerb heights and ramps", help: "public", queue: { "linux-x64": 5, "macos-arm64": 2 }, donors: 4, oldest: "3 hours", mins: 48, job: { "linux-x64": "nightly / graph-build", "macos-arm64": "app / build" } },
  "old-quarry/members": { about: "Member records for the Old Quarry housing co-op", private: true, help: "approved", queue: { "linux-arm64": 1 }, donors: 2, oldest: "1 hour", mins: 8, invitedBy: "wren-holloway", job: { "linux-arm64": "ci / test" } },
  "eastgate/intake": { about: "Appointment intake for a volunteer eye clinic", private: true, help: "approved", queue: { "linux-x64": 2 }, donors: 1, oldest: "2 hours", mins: 11, invitedBy: "dr-okonjo", job: { "linux-x64": "ci / test" } },
  "seedbank/catalogue": { about: "Shared catalogue software for regional seed libraries", help: "public", queue: { "linux-arm64": 6, "linux-x64": 2 }, donors: 3, oldest: "5 hours", mins: 16, job: { "linux-arm64": "ci / import", "linux-x64": "ci / test" } },
  "iyilang/pg": { about: "Postgres driver for iyi", help: "public", queue: {}, donors: 14, mins: 6, job: { "linux-x64": "ci / test" } },
  "fieldnotes/offline-forms": { about: "Survey forms that work without a signal, for field nurses", help: "approved", queue: { "linux-x64": 3 }, donors: 5, oldest: "40 minutes", mins: 19, job: { "linux-x64": "ci / test" } },
  "lowtide/birdlog": { about: "Shorebird counts from volunteer surveys, 1974 to today", help: "public", queue: { "linux-arm64": 1, "windows-x64": 2 }, donors: 2, oldest: "2 hours", mins: 9, job: { "linux-arm64": "ci / test", "windows-x64": "app / build" } },
  "oldchapel/timetable": { about: "Printable bus timetables from open transit data", help: "public", queue: { "linux-x64": 1 }, donors: 7, oldest: "12 minutes", mins: 14, job: { "linux-x64": "render / all" } },
  "tidewatch/station": { about: "Firmware and server for home tide stations", help: "approved", queue: { "linux-arm64": 2 }, donors: 2, oldest: "25 minutes", mins: 22, job: { "linux-arm64": "server / test" } },
};

// Only facts the agent reports when it enrols: name, system, CPUs, memory and disk.
const MACHINES = {
  "shelf-mini": {
    os: "macOS 26.1", platform: "macos-arm64", cpus: 8, mem: 16, disk: 180,
    offers: ["linux-arm64"], isolation: "vm", driver: "Apple container", state: "active", seen: "now",
    slots: 1, useCpus: 4, useMem: 8, useDisk: 40,
    fp: "4f1c 9a02 e7b3 58d1 0c6e 72fa 9b14 d3e8 a5c0 1f97 6be2 480d c39a 05f6 7e21 b84c",
    running: [{ repo: "iyilang/iyi", job: "ci / test (linux-arm64)", run: "18274650193", mins: 11 }],
    hours: "all", macos: false, approved: ["iyilang/iyi", "good-runner-ci/good-runner"],
  },
  "garage-tower": {
    os: "Ubuntu 24.04", platform: "linux-x64", cpus: 16, mem: 64, disk: 900,
    offers: ["linux-x64"], isolation: "vm", driver: "Firecracker", state: "active", seen: "now",
    slots: 2, useCpus: 12, useMem: 48, useDisk: 200,
    fp: "b80e 31d7 44ca 9f60 e215 8a7b 03fc d96e 5b12 c0a4 7f38 e6d9 1a55 90cb 2e07 f4a3",
    running: [
      { repo: "iyilang/iyi", job: "ci / std (linux-x64)", run: "18274650193", mins: 23 },
      { repo: "brightwater/flood-gauge", job: "build / integration", run: "18274588702", mins: 5 },
    ],
    hours: "all", approved: ["iyilang/iyi", "brightwater/flood-gauge", "kerbline/routes"],
  },
  "coat-closet": {
    os: "Debian 13", platform: "linux-x64", cpus: 40, mem: 128, disk: 1800,
    offers: ["linux-x64"], isolation: "vm", driver: "Firecracker", state: "frozen", seen: "12:46",
    slots: 6, useCpus: 32, useMem: 96, useDisk: 600,
    fp: "77a1 e40b 2d9c 6638 f50e ba12 84d7 093c c6ef 51b0 9a24 7d83 e01f 6c95 38ba d742",
    running: [], hours: "all", approved: ["iyilang/iyi", "kerbline/routes"],
  },
  "loft-nuc": {
    os: "Fedora 43", platform: "linux-x64", cpus: 8, mem: 32, disk: 220,
    offers: ["linux-x64"], isolation: "vm", driver: "Firecracker", state: "active", seen: "now", paused: true, noshow: true,
    slots: 1, useCpus: 6, useMem: 16, useDisk: 80,
    fp: "61fd 2b98 c70e 14a3 8d55 e9f2 306b 7ac4 d218 4e0f b3a6 95c1 0f7d 62be a849 13d0",
    running: [], hours: "all",
  },
  "desk-pc": {
    os: "Windows 11 Pro", platform: "windows-x64", cpus: 12, mem: 32, disk: 400,
    offers: ["linux-x64"], isolation: "vm", driver: "Hyper-V", state: "active", seen: "19 Dec, 23:14", offline: true,
    slots: 1, useCpus: 6, useMem: 16, useDisk: 80,
    fp: "0d3f c8b6 71e2 a994 5e0c 27d8 bb41 f603 98ac 4e75 d210 3bf9 86c7 ea50 194d 62fe",
    running: [], hours: "nights",
  },
  "hall-laptop": {
    os: "Debian 13", platform: "linux-x64", cpus: 4, mem: 8, disk: 90,
    offers: [], isolation: "none", driver: "", state: "active", seen: "now",
    slots: 1, useCpus: 3, useMem: 6, useDisk: 40,
    fp: "e95a 06cd b7f1 432e 1d80 fc69 a03b 58e7 24d6 9bc3 f812 70ae 4c0d d5b9 6317 8ef4",
    running: [], hours: "all",
  },
};

// The systems on "Add a machine", and the machine that is waiting with a code for each one.
const SYSTEMS = {
  linux: {
    name: "Linux", needs: "Any 64-bit Intel or AMD PC. To give each job its own VM it needs KVM, which most recent PCs have. Check with <code>ls /dev/kvm</code>.",
    install: "curl -fsSL https://goodrunner.dev/install.sh | sh",
    m: { code: "KWDR7Q4M", name: "attic-nuc", os: "Ubuntu 24.04", platform: "linux-x64", cpus: 8, mem: 32, disk: 220, offers: ["linux-x64"], driver: "Firecracker", fp: "2c97 f06b 8e14 d3a5 610f 9c7e 4bd2 e738 05aa b1f6 c94d 372e 8f50 1be9 a6c3 7d08" },
  },
  mac: {
    name: "Mac", needs: "A Mac with Apple silicon, on macOS 26 or later. Intel Macs can't take part. It runs Linux jobs, each in its own VM.",
    install: "curl -fsSL https://goodrunner.dev/install.sh | sh",
    m: { code: "HTPC3N8V", name: "spare-mini", os: "macOS 26.1", platform: "macos-arm64", cpus: 8, mem: 16, disk: 180, offers: ["linux-arm64"], driver: "Apple container", fp: "a30d 71ce 5f82 0b94 e6c1 38fa d247 9e05 1cb8 64f3 802a d75e 49b0 c61f 0e93 b52d" },
  },
  windows: {
    name: "Windows", needs: "Windows 11 Pro, Enterprise or Education with Hyper-V turned on. Windows Home has no Hyper-V, so it can't take part.",
    install: "irm https://goodrunner.dev/install.ps1 | iex",
    m: { code: "RGXB5J2K", name: "study-pc", os: "Windows 11 Pro", platform: "windows-x64", cpus: 12, mem: 32, disk: 400, offers: ["linux-x64"], driver: "Hyper-V", fp: "9b46 e80f 17ad c253 f971 6e0c 3da8 b514 720b 8fe6 c139 5ad4 0e67 d2f8 41bc a905" },
  },
};

// Hours are decimals on a 24 hour strip ending now (14:32).
const RUNS = [
  { id: 1, end: "14:18", at: 23.1, dur: 0.66, repo: "brightwater/flood-gauge", job: "build / unit", run: "18274561140", machine: "garage-tower", reason: "completed", result: "success" },
  { id: 2, end: "14:06", at: 22.7, dur: 0.86, repo: "iyilang/iyi", job: "ci / format", run: "18274470028", machine: "shelf-mini", reason: "completed", result: "failure" },
  { id: 3, end: "13:31", at: 22.0, dur: 0.95, repo: "iyilang/iyi", job: "ci / std (linux-x64)", run: "18274107745", machine: "garage-tower", reason: "completed", result: "success" },
  { id: 4, end: "12:46", at: 21.4, dur: 0.83, repo: "iyilang/iyi", job: "ci / compiler", run: "18273902216", machine: "coat-closet", reason: "stopped", result: "cancelled" },
  { id: 5, end: "11:20", at: 19.6, dur: 1.2, repo: "kerbline/routes", job: "nightly / graph-build", run: "18272855301", machine: "coat-closet", reason: "completed", result: "success" },
  { id: 6, end: "09:52", at: 19.28, dur: 0.05, repo: "kerbline/routes", job: "ci / lint", run: "18271990874", machine: "loft-nuc", reason: "no_job", result: "" },
  { id: 7, end: "06:40", at: 14.9, dur: 1.2, repo: "good-runner-ci/good-runner", job: "path / engine", run: "18270136692", machine: "shelf-mini", reason: "completed", result: "success" },
  { id: 8, end: "04:12", at: 11.3, dur: 2.4, repo: "kerbline/routes", job: "nightly / elevation", run: "18269004417", machine: "garage-tower", reason: "completed", result: "success" },
  { id: 9, end: "02:55", at: 10.6, dur: 1.8, repo: "iyilang/iyi", job: "nightly / fuzz", run: "18268431950", machine: "coat-closet", reason: "completed", result: "success" },
  { id: 10, end: "00:37", at: 8.4, dur: 1.7, repo: "iyilang/iyi", job: "ci / test (linux-arm64)", run: "18267220583", machine: "shelf-mini", reason: "completed", result: "success" },
  { id: 11, end: "21:05", at: 4.8, dur: 1.75, repo: "brightwater/flood-gauge", job: "build / integration", run: "18265418826", machine: "garage-tower", reason: "completed", result: "failure" },
  { id: 12, end: "19:48", at: 3.2, dur: 2.1, repo: "iyilang/iyi", job: "ci / std (linux-x64)", run: "18264577093", machine: "coat-closet", reason: "completed", result: "success" },
];

// Maintainer side. bad: a workflow line good-runner ignores. jobs: what donated machines ran.
const MINE = {
  "tidewatch/station": {
    installed: true, publicHelp: null, maxJobs: 20,
    bad: { file: "firmware.yml", line: 14, has: "good-runner/linux-x64" },
    jobs: [
      { job: "server / test", who: "amina-kett", machine: "bench-mini", run: "18273118804", when: "Today, 11:48", result: "success" },
      { job: "server / test", who: "amina-kett", machine: "bench-mini", run: "18270023377", when: "Today, 06:12", result: "failure" },
    ],
  },
  "hollis-tan/tide-tables": {
    installed: true, publicHelp: { by: "hollis-tan", at: "2 Dec 2026", version: 1 }, maxJobs: 20,
    jobs: [
      { job: "render / harbours", who: "n-abara", machine: "spare-room", run: "18274633090", when: "Now, 6 minutes so far", live: true },
      { job: "ci / test", who: "joost-verhage", machine: "attic-server", run: "18274011265", when: "Today, 13:20", result: "success" },
      { job: "ci / test", who: "n-abara", machine: "spare-room", run: "18271502918", when: "Today, 08:57", result: "success" },
    ],
  },
  "northpier/ledger-sync": { private: true, installed: true, publicHelp: null, maxJobs: 20, jobs: [] },
  "hollis-tan/paper-maps": { installed: false, publicHelp: null, maxJobs: 20, jobs: [] },
  "hollis-tan/scrape-kit": { installed: true, suspended: true, publicHelp: { by: "hollis-tan", at: "2 Dec 2026", version: 1 }, maxJobs: 20, jobs: [] },
};

// since: the year on the person's public GitHub profile. here: their record on good-runner.
const DONORS = {
  "tidewatch/station": {
    pending: [
      { who: "joost-verhage", since: 2013, here: "214 jobs finished for 6 repos since March", machine: "attic-server", platform: "linux-x64", isolation: "vm", hw: "8 CPUs, 32 GB", fp: "91be 7c04 f3d8 2a6f", asked: "Today, 11:02" },
      { who: "r-delacroix", since: 2026, here: "No jobs finished yet", machine: "studio-old", platform: "linux-x64", isolation: "host", hw: "4 CPUs, 16 GB", fp: "5de0 48a7 b61c 0f93", asked: "Yesterday" },
    ],
    approved: [
      { who: "amina-kett", machine: "bench-mini", platform: "linux-arm64", isolation: "vm", fp: "c70a 19fe 64bd e852", since: "3 Dec 2026", by: "hollis-tan" },
      { who: "p-osei", machine: "cellar-box", platform: "linux-x64", isolation: "vm", fp: "f41d 8c36 a90e 7b25", since: "28 Nov 2026", by: "hollis-tan", frozen: true },
    ],
    invited: [],
  },
  "northpier/ledger-sync": {
    pending: [
      { who: "amina-kett", since: 2016, here: "88 jobs finished for 3 repos since August", machine: "bench-mini", platform: "linux-arm64", isolation: "vm", hw: "10 CPUs, 24 GB", fp: "c70a 19fe 64bd e852", asked: "Today, 09:40" },
    ],
    approved: [],
    invited: ["wren-holloway"],
  },
};
