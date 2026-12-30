// Assembles the donate badge mock into one file that loads nothing: node docs/mocks/badge/src/build.mjs
// The colours, type and layout are the site's own stylesheets, so the mock can't drift from them.
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const at = (path) => fileURLToPath(new URL(path, import.meta.url));
const text = (path) => readFileSync(at(path), "utf8");
const data = (path, type) => `data:${type};base64,${readFileSync(at(path)).toString("base64")}`;
const site = "../../../../coordinator/public/";

const badge = { plain: data("badge.svg", "image/svg+xml"), counted: data("badge-counted.svg", "image/svg+xml") };
const inline = (html) => html
  .replace(/src="img:([a-z]+)"/g, (_, name) => `src="${data(`${site}img/${name}.webp`, "image/webp")}"`)
  .replace(/src="badge:([a-z]+)"/g, (_, kind) => `src="${badge[kind]}"`)
  .replace(/src="\/badge\/([^"]+)\.svg"/g, (_, repo) => `src="${badge[repo === "brightwater/flood-gauge" ? "counted" : "plain"]}"`);
const pages = Object.fromEntries(readdirSync(at("states/")).sort().map((file) => [file.slice(0, -5), inline(text("states/" + file))]));
const style = text(site + "style.css").replace(/url\("\/fonts\/([^"]+)"\)/g, (_, file) => `url("${data(`${site}fonts/${file}`, "font/woff2")}")`);
const licence = (file) => text(site + "fonts/" + file).replaceAll("--", "- -");

const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Donate badge mock</title>
<!--
Embedded typefaces: Encode Sans and Courier Prime, both under the SIL Open Font License 1.1.
${licence("OFL-EncodeSans.txt")}
${licence("OFL-CourierPrime.txt")}
-->
<style>
${text(site + "tokens.css").replaceAll("body.donor", ".donor").replaceAll("body.maint", ".maint")}
${style}
${text("mock.css")}</style>
</head>
<body>
<div id="bar"><button type="button" data-step="-1" aria-label="Screen before">&lt;</button><label><span>Screen</span><select id="pick"></select></label><button type="button" data-step="1" aria-label="Next screen">&gt;</button></div>
<div id="stage"></div>
<div id="said" role="status"></div>
<script>
const PAGES = ${JSON.stringify(pages).replaceAll("</", "<\\/")};
${text("flow.js")}
${text("mock.js")}</script>
</body>
</html>
`;
writeFileSync(at("../index.html"), html);
console.log(`docs/mocks/badge/index.html ${(html.length / 1024).toFixed(0)} KB`);
