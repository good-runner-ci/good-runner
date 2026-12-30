// Every screen, in the order the picker lists them, and where its controls lead.
// A key is a link's or form's path on the site; "send" is the page's one button.
const SCREENS = {
  "In a README": {
    readme: ["The badge in a README, light and dark", {}],
  },
  "Visitor, signed out": {
    "out-open": ["Public repo, public help on", { send: "github" }],
    "out-approve": ["Public repo, each machine approved", { send: "new-asked" }],
    "out-private": ["Private repo opened to any donor", { send: "github" }],
    "out-none": ["Unknown repo, or a closed private one", { "/auth/github": "in-none" }],
    "out-off": ["Repo not taking help", {}],
    github: ["GitHub's sign-in, on the way", {}],
    stale: ["A click that didn't come from our page", { "/donate/brightwater/flood-gauge": "out-open" }],
  },
  "Donor with no machine yet": {
    "new-added": ["Just donated, back from GitHub", {}],
    "new-asked": ["Asked to help", {}],
    installer: ["The installers", {}],
  },
  "Donor with a machine": {
    "in-open": ["One button, notice already accepted", { send: "in-second" }],
    "in-second": ["Donating, at the end of the list", { "/donate/brightwater/flood-gauge/top": "in-first" }],
    "in-first": ["Donating, at the top", {}],
    "in-approve": ["Repo that approves each machine", { send: "in-asked" }],
    "in-asked": ["Asked to help", {}],
    "in-private": ["Private repo opened to any donor", { send: "in-second" }],
    "in-invited": ["Invited to a private repo", { send: "in-accepted" }],
    "in-accepted": ["Invitation accepted, waiting for approval", {}],
    "in-none": ["Unknown repo, or a closed private one", {}],
    "in-blocked": ["A repo you blocked", { "/repos/northpier/tide-tables/unblock": "in-private" }],
    "in-suspended": ["Suspended account", {}],
  },
  Maintainer: {
    "m-open": ["Public repo, public help on", { "/setup/brightwater/flood-gauge/public-help-off": "m-approve" }],
    "m-approve": ["Public repo, public help off", {}],
    "m-public-notice": ["The public help notice", { "/setup/kerbline/routes/public-help": "m-open", "/setup/kerbline/routes": "m-approve" }],
    "m-private": ["Private repo, closed", {}],
    "m-private-notice": ["The open help notice, private repos only", { "/setup/northpier/ledger-sync/public-help": "m-private-open", "/setup/northpier/ledger-sync": "m-private" }],
    "m-private-open": ["Private repo, opened to any donor", { "/setup/northpier/tide-tables/public-help-off": "m-private" }],
  },
};
// Paths that lead to the same screen from anywhere.
const ANYWHERE = {
  "/machines/add": "installer",
  "/donate/brightwater/flood-gauge": "out-open",
  "/donate/kerbline/routes": "out-approve",
  "/donate/northpier/tide-tables": "out-private",
  "/donate/northpier/ledger-sync": "out-none",
  "/setup/kerbline/routes/public-help": "m-public-notice",
  "/setup/northpier/ledger-sync/public-help": "m-private-notice",
};
