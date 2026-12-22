# good-runner mock

Open `index.html`. It is one file and loads nothing from the network. The **Mock guide** button lists every screen and state from slice S2 of `docs/spec.md`, each with fresh sample data.

To change it, edit the files in `src/` and rebuild with `node docs/mocks/src/build.mjs`.

- `src/data.js`: sample repos, machines, runs and donors. All invented except the `iyilang` and `jwaldrip` repos.
- `src/app.js`: the screens and what the buttons do, including the ranking rule from section 4.9.
- `src/style.css`: donor pages print on canary, maintainer pages on pink. White marks a place to decide or type. Red marks a stop.
- `src/img/`: generated photographs, screened to one ink with `src/halftone.mjs`.
- `src/fonts/`: Encode Sans and Courier Prime, SIL Open Font License 1.1, licence texts alongside.
