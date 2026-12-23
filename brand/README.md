# good-runner brand files

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="logo-dark.svg">
  <img src="logo-light.svg" alt="good-runner" width="420">
</picture>

The mark is the computer on the bookshelf in `banner.png`, with its lead running out of the side and back underneath. Together they make a lowercase g. One end of the machine is lit, and the light breaks up into the same halftone dots the photographs are printed in.

The SVGs are the sources. `render.sh` makes the PNGs from them.

| File | Use |
|---|---|
| `avatar` | GitHub organization and App picture, on forest |
| `logo-light`, `logo-dark` | Mark and name, for light and dark pages |
| `mark-light`, `mark-dark` | Mark alone, 24px and up |
| `mark-small-light`, `mark-small-dark` | Mark below 24px, with fewer dots |
| `social-preview` | Repository link preview, 1280 by 640. It says "Pre-release"; take that line out at release |
| `share-donors`, `share-maintainers` | What links to goodrunner.dev unfurl with, 1200 by 630. `render.sh` puts the PNGs in `coordinator/public/img`. They say "Pre-release" too |
| `banner` | Wide picture for README pages |
| `bookshelf.webp` | The photograph in the previews and banner, copied from `docs/mocks/src/img/hero.webp` |
| `kitchen-table.webp` | The photograph in `share-maintainers`, copied from `docs/mocks/src/img/bench.webp` |

`render.sh` also makes the site's `favicon.ico` and `apple-touch-icon.png`.

Colours are forest `#1d6b38`, leaf `#a9d1b3`, pale `#dcecdf` and ink `#14241c`, from `docs/mocks/src/tokens.css`. The name is set in Encode Sans at weight 850 and width 122, converted to outlines, so no font is needed.

In a README:

```html
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
  <img src="brand/logo-light.svg" alt="good-runner" width="420">
</picture>
```
