# good-runner mock

Open `index.html`. It is one file and loads nothing from the network. Everything is reached through the product's own controls. "Sign in with GitHub" offers four sample accounts:

- `mara-quill` is new. Start here for the first-time donor path (pick a repo, accept the notice, add a machine, first job) and, under Maintainer, the first-time maintainer path.
- `hollis-tan` has six machines, one frozen, one paused after no-shows, one offline and one without VM support. The Maintainer side has a repo in each state: running, broken label, private, not set up, suspended.
- `petra-lund` has every machine offline.
- `t-varga` is suspended.

The bare-metal warning is on `hall-laptop`, and the Apple licence warning is on `shelf-mini`. The code to type on "Add a machine" is shown on that page.

To change it, edit the files in `src/` and rebuild with `node docs/mocks/src/build.mjs`.

- `src/data.js`: sample accounts, repos, machines, runs and donors. All invented except the `iyilang` and `jwaldrip` repos. The install commands are placeholders.
- `src/app.js`: the screens and what the buttons do, including the ranking rule from section 4.9.
- `src/tokens.css`: the colours and the rule for using them. Forest green is good or working, amber is a warning, red is a stop. The donor header is forest green and the maintainer header is pink. The product pages inherit this file.
- `src/style.css`: everything else about how the screens look. Work happens on white.
- `src/img/`: generated photographs, screened to one ink with `src/halftone.mjs`. They show places and causes, never a donor's own machine.
- `src/fonts/`: Encode Sans and Courier Prime, SIL Open Font License 1.1, licence texts alongside.

## Donate badge

Open `badge/index.html`. It starts at the badge in a README, light and dark. Click one to follow it through, or pick any screen from the bar at the top: every state of the donate page, the badge on the maintainer's page, and both help notices, the private repo's own among them.

To change it, edit `badge/src/` and rebuild with `node docs/mocks/badge/src/build.mjs`.

- `states/`: one file per screen, taken from the pages the coordinator renders. Repos and people are invented.
- `flow.js`: the list of screens and where each control leads.
- The colours, type and layout come straight from `coordinator/public/`.
