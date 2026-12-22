// Realistic sample data for the mock. Nothing here is fetched.
const ME = "hollis-tan";
const TODAY = "21 Dec 2026";

const OS_NAMES = {
  "linux-arm64": "Linux arm64",
  "linux-x64": "Linux x64",
  "macos-arm64": "macOS arm64",
  "windows-x64": "Windows x64",
};

// queue: jobs waiting now, by label. help: "public" (public help on), "approved" (named donors only).
const REPOS = {
  "iyilang/iyi": { about: "Compiler and standard library for the iyi language", private: false, help: "public", queue: { "linux-arm64": 3, "linux-x64": 4 }, donors: 31 },
  "brightwater/flood-gauge": { about: "River level alerts for towns downstream of the Brightwater dam", private: false, help: "public", queue: { "linux-x64": 2 }, donors: 12 },
  "jwaldrip/good-runner": { about: "This project: the runner, the agent and these pages", private: false, help: "public", queue: { "linux-arm64": 1, "linux-x64": 1 }, donors: 9 },
  "kerbline/routes": { about: "Wheelchair routing from surveyed kerb heights and ramps", private: false, help: "public", queue: { "linux-x64": 5, "macos-arm64": 2 }, donors: 4 },
  "old-quarry/members": { about: "Member records for the Old Quarry housing co-op", private: true, help: "approved", queue: { "linux-arm64": 1 }, donors: 2, invitedBy: "wren-holloway" },
  "eastgate/intake": { about: "Appointment intake for a volunteer eye clinic", private: true, help: "approved", queue: { "linux-x64": 2 }, donors: 1, invitedBy: "dr-okonjo" },
  "seedbank/catalogue": { about: "Shared catalogue software for regional seed libraries", private: false, help: "public", queue: { "linux-arm64": 6, "linux-x64": 2 }, donors: 3 },
  "iyilang/pg": { about: "Postgres driver for iyi", private: false, help: "public", queue: {}, donors: 14 },
  "fieldnotes/offline-forms": { about: "Survey forms that work without a signal, for field nurses", private: false, help: "approved", queue: { "linux-x64": 3 }, donors: 5 },
  "lowtide/birdlog": { about: "Shorebird counts from volunteer surveys, 1974 to today", private: false, help: "public", queue: { "linux-arm64": 1, "windows-x64": 2 }, donors: 2 },
  "oldchapel/timetable": { about: "Printable bus timetables from open transit data", private: false, help: "public", queue: { "linux-x64": 1 }, donors: 7 },
  "tidewatch/station": { about: "Firmware and server for home tide stations", private: false, help: "approved", queue: { "linux-arm64": 2 }, donors: 2 },
};

const MACHINES = {
  "shelf-mini": {
    photo: "mini", hw: "Mac mini, M2", os: "macOS 26.1", platform: "macos-arm64", cpus: 8, mem: 16, disk: 180,
    offers: ["linux-arm64"], isolation: "vm", driver: "Apple container", state: "active", seen: "now",
    slots: 2, useCpus: 4, useMem: 8, useDisk: 40, where: "Bookshelf",
    fp: "4f1c 9a02 e7b3 58d1 0c6e 72fa 9b14 d3e8 a5c0 1f97 6be2 480d c39a 05f6 7e21 b84c",
    running: [{ repo: "iyilang/iyi", job: "ci / test (linux-arm64)", run: "18274650193", since: "14:21", mins: 11 }],
    hours: "all", macos: false, approved: ["iyilang/iyi", "jwaldrip/good-runner"],
  },
  "garage-tower": {
    photo: "tower", hw: "Ryzen 9 tower", os: "Ubuntu 24.04", platform: "linux-x64", cpus: 16, mem: 64, disk: 900,
    offers: ["linux-x64"], isolation: "vm", driver: "Firecracker", state: "active", seen: "now",
    slots: 3, useCpus: 12, useMem: 48, useDisk: 200, where: "Garage",
    fp: "b80e 31d7 44ca 9f60 e215 8a7b 03fc d96e 5b12 c0a4 7f38 e6d9 1a55 90cb 2e07 f4a3",
    running: [
      { repo: "iyilang/iyi", job: "ci / std (linux-x64)", run: "18274650193", since: "14:09", mins: 23 },
      { repo: "brightwater/flood-gauge", job: "build / integration", run: "18274588702", since: "14:27", mins: 5 },
    ],
    hours: "all", approved: ["iyilang/iyi", "brightwater/flood-gauge", "kerbline/routes"],
  },
  "coat-closet": {
    photo: "rack", hw: "Dell R630, three nodes", os: "Debian 13", platform: "linux-x64", cpus: 40, mem: 128, disk: 1800,
    offers: ["linux-x64"], isolation: "vm", driver: "Firecracker", state: "frozen", seen: "12:46",
    slots: 6, useCpus: 32, useMem: 96, useDisk: 600, where: "Coat closet",
    fp: "77a1 e40b 2d9c 6638 f50e ba12 84d7 093c c6ef 51b0 9a24 7d83 e01f 6c95 38ba d742",
    running: [], hours: "all", approved: ["iyilang/iyi", "kerbline/routes"],
  },
  "desk-pc": {
    photo: "desk", hw: "Gaming PC", os: "Windows 11 Pro", platform: "windows-x64", cpus: 12, mem: 32, disk: 400,
    offers: ["linux-x64"], isolation: "vm", driver: "Hyper-V", state: "active", seen: "19 Dec, 23:14", offline: true,
    slots: 1, useCpus: 6, useMem: 16, useDisk: 80, where: "Bedroom",
    fp: "0d3f c8b6 71e2 a994 5e0c 27d8 bb41 f603 98ac 4e75 d210 3bf9 86c7 ea50 194d 62fe",
    running: [], hours: "nights",
  },
  "hall-laptop": {
    photo: "laptop", hw: "ThinkPad, 2012", os: "Debian 13", platform: "linux-x64", cpus: 4, mem: 8, disk: 90,
    offers: [], isolation: "none", driver: "", state: "active", seen: "now",
    slots: 1, useCpus: 3, useMem: 6, useDisk: 40, where: "Hall cupboard",
    fp: "e95a 06cd b7f1 432e 1d80 fc69 a03b 58e7 24d6 9bc3 f812 70ae 4c0d d5b9 6317 8ef4",
    running: [], hours: "all",
  },
};

// The machine waiting to be added on the "Add a machine" screen.
const ENROL = {
  code: "KWDR7Q4M", name: "attic-nuc", hw: "Intel NUC", os: "Ubuntu 24.04", platform: "linux-x64", cpus: 8, mem: 32, disk: 220, agent: "0.1.0",
  fp: "2c97 f06b 8e14 d3a5 610f 9c7e 4bd2 e738 05aa b1f6 c94d 372e 8f50 1be9 a6c3 7d08",
};

// Hours are decimals on a 24 hour strip ending now (14:32).
const RUNS = [
  { id: 1, end: "14:18", at: 23.1, dur: 0.66, repo: "brightwater/flood-gauge", job: "build / unit", run: "18274561140", machine: "garage-tower", reason: "completed", result: "success" },
  { id: 2, end: "14:06", at: 22.7, dur: 0.86, repo: "iyilang/iyi", job: "ci / format", run: "18274470028", machine: "shelf-mini", reason: "completed", result: "failure" },
  { id: 3, end: "13:31", at: 22.0, dur: 0.95, repo: "iyilang/iyi", job: "ci / std (linux-x64)", run: "18274107745", machine: "garage-tower", reason: "completed", result: "success" },
  { id: 4, end: "12:46", at: 21.4, dur: 0.83, repo: "iyilang/iyi", job: "ci / compiler", run: "18273902216", machine: "coat-closet", reason: "stopped", result: "cancelled" },
  { id: 5, end: "11:20", at: 19.6, dur: 1.2, repo: "kerbline/routes", job: "nightly / graph-build", run: "18272855301", machine: "coat-closet", reason: "completed", result: "success" },
  { id: 6, end: "09:52", at: 19.28, dur: 0.05, repo: "kerbline/routes", job: "ci / lint", run: "18271990874", machine: "garage-tower", reason: "no_job", result: "" },
  { id: 7, end: "06:40", at: 14.9, dur: 1.2, repo: "jwaldrip/good-runner", job: "path / engine", run: "18270136692", machine: "shelf-mini", reason: "completed", result: "success" },
  { id: 8, end: "04:12", at: 11.3, dur: 2.4, repo: "kerbline/routes", job: "nightly / elevation", run: "18269004417", machine: "garage-tower", reason: "completed", result: "success" },
  { id: 9, end: "02:55", at: 10.6, dur: 1.8, repo: "iyilang/iyi", job: "nightly / fuzz", run: "18268431950", machine: "coat-closet", reason: "completed", result: "success" },
  { id: 10, end: "00:37", at: 8.4, dur: 1.7, repo: "iyilang/iyi", job: "ci / test (linux-arm64)", run: "18267220583", machine: "shelf-mini", reason: "completed", result: "success" },
  { id: 11, end: "21:05", at: 4.8, dur: 1.75, repo: "brightwater/flood-gauge", job: "build / integration", run: "18265418826", machine: "garage-tower", reason: "completed", result: "failure" },
  { id: 12, end: "19:48", at: 3.2, dur: 2.1, repo: "iyilang/iyi", job: "ci / std (linux-x64)", run: "18264577093", machine: "coat-closet", reason: "completed", result: "success" },
];

// Maintainer side.
const MINE = {
  "tidewatch/station": { private: false, installed: true, publicHelp: null, maxJobs: 20, labels: "ok" },
  "northpier/ledger-sync": { private: true, installed: true, publicHelp: null, maxJobs: 20, labels: "ok" },
  "hollis-tan/paper-maps": { private: false, installed: false, publicHelp: null, maxJobs: 20, labels: "none" },
  "hollis-tan/scrape-kit": { private: false, installed: true, suspended: true, publicHelp: { by: "hollis-tan", at: "2 Dec 2026", version: 1 }, maxJobs: 20, labels: "ok" },
};

const DONORS = {
  "tidewatch/station": {
    pending: [
      { who: "joost-verhage", machine: "attic-server", platform: "linux-x64", isolation: "vm", hw: "8 CPUs, 32 GB", fp: "91be 7c04 f3d8 2a6f", asked: "today, 11:02" },
      { who: "r-delacroix", machine: "studio-old", platform: "linux-x64", isolation: "host", hw: "4 CPUs, 16 GB", fp: "5de0 48a7 b61c 0f93", asked: "yesterday" },
    ],
    approved: [
      { who: "amina-kett", machine: "bench-mini", platform: "linux-arm64", isolation: "vm", fp: "c70a 19fe 64bd e852", since: "3 Dec 2026", by: "hollis-tan" },
      { who: "p-osei", machine: "cellar-box", platform: "linux-x64", isolation: "vm", fp: "f41d 8c36 a90e 7b25", since: "28 Nov 2026", by: "hollis-tan", frozen: true },
    ],
    invited: [],
  },
  "northpier/ledger-sync": {
    pending: [
      { who: "amina-kett", machine: "bench-mini", platform: "linux-arm64", isolation: "vm", hw: "10 CPUs, 24 GB", fp: "c70a 19fe 64bd e852", asked: "today, 09:40" },
    ],
    approved: [],
    invited: ["wren-holloway"],
  },
  "hollis-tan/paper-maps": { pending: [], approved: [], invited: [] },
  "hollis-tan/scrape-kit": { pending: [], approved: [], invited: [] },
};
