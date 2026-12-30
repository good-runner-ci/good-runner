# good-runner brand files

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="logo-dark.svg">
  <img src="logo-light.svg" alt="good-runner" width="420">
</picture>

The mark is a power cable that draws a passing check: lend your power and the build passes. It ends in a plug.

The SVGs are the sources. `render.sh` makes the PNGs from them.

| File | Use |
|---|---|
| `avatar` | GitHub organization and App picture, on pale |
| `app-icon` | The app on macOS and Linux: the mark on a rounded tile |
| `tray` | The letters g and r, one stroke each, as a black menu bar template for the Mac, drawn for 18px |
| `tray-windows` | The same letters in white on a forest tile, for the Windows taskbar. `render.sh` makes `tray.ico` from it |
| `logo-light`, `logo-dark` | Mark and name, for light and dark pages |
| `mark-light`, `mark-dark` | Mark alone, 24px and up |
| `mark-small-light`, `mark-small-dark` | Mark below 24px |
| `social-preview` | Repository link preview, 1280 by 640 |
| `share-donors`, `share-maintainers` | What links to goodrunner.dev unfurl with, 1200 by 630. `render.sh` puts the PNGs in `coordinator/public/img` |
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
