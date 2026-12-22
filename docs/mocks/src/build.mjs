// Assembles the mock into one file that loads nothing: node docs/mocks/src/build.mjs
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
const at = (f) => new URL(f, import.meta.url);
const text = (f) => readFileSync(at(f), "utf8");
const b64 = (f, type) => `data:${type};base64,${readFileSync(at(f)).toString("base64")}`;
const font = (family, file, extra) => `@font-face{font-family:"${family}";src:url(${b64("fonts/" + file, "font/woff2")}) format("woff2");font-display:block;${extra}}`;

const fonts = [
  font("Encode Sans", "encode.woff2", "font-weight:100 900;font-stretch:75% 125%"),
  font("Courier Prime", "courier-400.woff2", "font-weight:400"),
  font("Courier Prime", "courier-700.woff2", "font-weight:700"),
].join("\n");
const img = Object.fromEntries(readdirSync(at("img/")).filter((f) => f.endsWith(".webp")).sort().map((f) => [f.slice(0, -5), b64("img/" + f, "image/webp")]));

const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>good-runner mock</title>
<!--
Embedded typefaces: Encode Sans and Courier Prime, both under the SIL Open Font License 1.1.

${text("fonts/OFL-EncodeSans.txt").replaceAll("--", "- -")}

${text("fonts/OFL-CourierPrime.txt").replaceAll("--", "- -")}
-->
<style>
${fonts}
${text("style.css")}</style>
</head>
<body class="donor">
<div id="app"></div>
<button type="button" class="guide-open" data-act="guide">Mock guide</button>
<dialog id="ask"></dialog>
<dialog id="guide"></dialog>
<script>
const IMG = ${JSON.stringify(img)};
${text("data.js")}
${text("app.js")}</script>
</body>
</html>
`;
writeFileSync(at("../index.html"), html);
console.log(`docs/mocks/index.html ${(html.length / 1024).toFixed(0)} KB`);
