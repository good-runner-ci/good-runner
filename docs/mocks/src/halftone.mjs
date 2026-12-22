// Turns a photograph into one-ink halftone art: node halftone.mjs in.webp out.webp width pitch black white fadeTop [ink]
// ink: "forest" (default, donor pages, printed on pale green) or "ink" (maintainer pages, printed on pink). Values match tokens.css.
// Dots are ink coloured with an alpha channel, so the same file prints on any sheet colour.
import { execFileSync } from "node:child_process";
import { writeFileSync, unlinkSync } from "node:fs";
const [src, out, w, pitch, black, white, fade] = process.argv.slice(2).map((v, i) => (i > 1 ? Number(v) : v));
const INK = process.argv[9] === "ink" ? [20, 36, 28] : [29, 107, 56];
const probe = execFileSync("ffprobe", ["-v", "error", "-show_entries", "stream=width,height", "-of", "csv=p=0", src]).toString().trim().split(",").map(Number);
const h = Math.round((w * probe[1]) / probe[0]);
const g = execFileSync("ffmpeg", ["-v", "error", "-i", src, "-vf", `scale=${w}:${h}:flags=area`, "-pix_fmt", "gray", "-f", "rawvideo", "-"], { maxBuffer: 1 << 28 });
const px = Buffer.alloc(w * h * 4);
const c = Math.SQRT1_2;
for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
  const i = y * w + x;
  let ink = Math.min(1, Math.max(0, (white - g[i]) / (white - black)));
  if (fade && g[i] > 95) ink *= Math.min(1, Math.max(0, (y / h - fade * 0.45) / (fade * 0.55)));
  const u = ((x + y) * c * 2 * Math.PI) / pitch, v = ((x - y) * c * 2 * Math.PI) / pitch;
  const screen = 0.5 - (Math.cos(u) + Math.cos(v)) / 4; // 0 at a dot centre, 1 between dots
  const a = ink <= 0.02 ? 0 : ink >= 0.97 ? 1 : Math.min(1, Math.max(0, (ink - screen) * pitch * 0.55 + 0.5));
  const q = Math.round(a * 4) * 63.75;
  px[i * 4] = INK[0]; px[i * 4 + 1] = INK[1]; px[i * 4 + 2] = INK[2]; px[i * 4 + 3] = q;
}
writeFileSync(out + ".raw", px);
execFileSync("ffmpeg", ["-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", `${w}x${h}`, "-i", out + ".raw", out + ".png"]);
execFileSync("cwebp", ["-quiet", "-lossless", "-m", "6", out + ".png", "-o", out]);
unlinkSync(out + ".raw"); unlinkSync(out + ".png");
