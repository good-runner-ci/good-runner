# good-runner brand files

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="wordmark-dark.svg">
  <img src="wordmark-light.svg" alt="good-runner" width="320">
</picture>

The icon is the letters g and r, one stroke each. Where there is room for the name, the wordmark stands alone.

The SVGs are the sources. `render.sh` makes the PNGs from them.

| File | Use |
|---|---|
| `avatar` | GitHub organization and App picture: the letters on a full forest square |
| `app-icon` | The app on macOS and Linux: the letters in white on a rounded forest tile |
| `tray` | The letters g and r, one stroke each, as a black menu bar template for the Mac, drawn for 18px |
| `tray-windows` | The same letters in white on a forest tile, for the Windows taskbar. `render.sh` makes `tray.ico` from it |
| `wordmark-light`, `wordmark-dark` | The name alone, in forest for light grounds and white for dark ones. What goodrunner.dev shows, with no mark beside it |
| `touch-icon` | The letters g and r on a full forest square, for a phone's home screen |
| `social-preview` | Repository link preview, 1280 by 640 |
| `share-donors`, `share-maintainers` | What links to goodrunner.dev unfurl with, 1200 by 630. `render.sh` puts the PNGs in `coordinator/public/img` |
| `banner` | Wide picture for README pages |
| `bookshelf.webp` | The photograph in the previews and banner, copied from `docs/mocks/src/img/hero.webp` |
| `kitchen-table.webp` | The photograph in `share-maintainers`, copied from `docs/mocks/src/img/bench.webp` |

`render.sh` also makes what the site itself serves. The header's wordmark, `coordinator/views/_wordmark.eiy`, comes from `wordmark-light` and takes the colour of the text around it. `favicon.svg` and `favicon.ico` come from `tray-windows`, and `apple-touch-icon.png` from `touch-icon`.

The README badge is drawn by `coordinator/web/badge.iyi`: the g and r of `tray-windows`, and words set in Encode Sans at weight 660, 11px, converted to outlines with `hb-vector`.

Colours are forest `#1d6b38`, leaf `#a9d1b3`, pale `#dcecdf` and ink `#14241c`, from `docs/mocks/src/tokens.css`. 

The wordmark is drawn, not set. It carries on from the g and r in `tray`: every letter is an even stroke 2 wide with round ends, on an x-height of 7, leaning 10 degrees. Keep it to one colour: forest or white, or ink on pink. The previews place the same path, so a change to one is a change to all of them.

In a README:

```html
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/wordmark-dark.svg">
  <img src="brand/wordmark-light.svg" alt="good-runner" width="320">
</picture>
```
