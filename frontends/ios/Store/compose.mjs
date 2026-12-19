// Turns the raw simulator/window screenshots into App Store listing images: each screenshot in a device frame under a
// headline and description, on the brand's color, plus a first "splash" image with the app's icon and name.
//
//   node compose.mjs --brand <brand> --raw <dir with iphone/ ipad/ mac/> --out <dir>
//
// Needs Playwright (`npm install --no-save playwright && npx playwright install chromium`) and, to flatten the PNGs
// (App Store Connect rejects transparency), ImageMagick's `convert`/`magick` if present.
//
// Per brand, the words and the color come from Store/store.default.json with Brands/<brand>/store.json laid over it
// (see README.md); the app's name and icon from Brands/<brand>/brand.xcconfig and LaunchImage.png / AppIcon.png.
// Writes <out>/<size>/NN-<id>.png for every size in TARGETS whose raw screenshots exist.
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { chromium } from "playwright";

const here = path.dirname(fileURLToPath(import.meta.url));

// The sizes App Store Connect asks for, one folder per device section of a listing (the folder names say which, and the
// pixels). Each is one of the sizes the section accepts. `raw` is the capture the size is made from, `kind` the layout.
//   - iPhone with Dynamic Island, large display (6.9"/6.7"/6.5"): 1320 x 2868. The one App Store Connect requires.
//   - iPhone with Dynamic Island, medium display (6.3"/6.1"): 1206 x 2622.
//   - iPhone Duo: from the Duo simulator's own capture (`raw/duo`), at whichever of the section's four sizes (2034 x 1398,
//     1398 x 2034, 2853 x 2007, 2007 x 2853) is the capture's own pixel size, else the nearest in proportion. No Duo
//     capture, no Duo folder (a warning says so): it is never made from another device's. The capture alternates the closed
//     screen (1398 x 2034) and the open, inner one (2007 x 2853) from one screen to the next, so each size is a folder of its own.
//   - iPad 13": 2064 x 2752.
//   - Mac: 2880 x 1800 (16:10), the largest Mac size; one is enough for the listing.
// Older iPhones (Face ID large/medium, Home Button) scale from these, so they are not made.
export const TARGETS = [
  { dir: "iphone-dynamic-island-large-1320x2868", w: 1320, h: 2868, raw: "iphone", kind: "phone" },
  { dir: "iphone-dynamic-island-medium-1206x2622", w: 1206, h: 2622, raw: "iphone", kind: "phone" },
  { dir: "iphone-duo", raw: "duo", kind: "tablet", accepts: [[2034, 1398], [1398, 2034], [2853, 2007], [2007, 2853]] },
  { dir: "ipad-13-2064x2752", w: 2064, h: 2752, raw: "ipad", kind: "tablet" },
  { dir: "mac-2880x1800", w: 2880, h: 1800, raw: "mac", kind: "mac" },
];

// The listing's two static, per-app images (they are not per device size, so they live in their own folder): the *header*
// (5244 x 2950 or 3840 x 1646) and the *search result* (5244 x 2950, 3840 x 2560 or 1920 x 1280), each a size App Store Connect
// accepts, so every accepted size is made and any one can be uploaded. Both are made from the iPhone capture.
export const ASSET_DIR = "header-and-search-result";
export const ASSETS = [
  { file: "header-5244x2950.png", kind: "header", w: 5244, h: 2950 },
  { file: "header-3840x1646.png", kind: "header", w: 3840, h: 1646 },
  { file: "search-result-5244x2950.png", kind: "search", w: 5244, h: 2950 },
  { file: "search-result-3840x2560.png", kind: "search", w: 3840, h: 2560 },
  { file: "search-result-1920x1280.png", kind: "search", w: 1920, h: 1280 },
];

function args() {
  const out = {};
  const argv = process.argv.slice(2);
  for (let i = 0; i < argv.length; i += 2) out[argv[i].replace(/^--/, "")] = argv[i + 1];
  for (const key of ["brand", "raw", "out"]) {
    if (!out[key]) {
      console.error("usage: node compose.mjs --brand <brand> --raw <dir> --out <dir>");
      process.exit(2);
    }
  }
  if (!/^[a-z0-9][a-z0-9_-]*$/.test(out.brand)) {
    console.error(`bad brand name: ${out.brand}`);
    process.exit(2);
  }
  return out;
}

export function loadConfig(brand) {
  const base = JSON.parse(fs.readFileSync(path.join(here, "store.default.json"), "utf8"));
  const file = path.join(here, "..", "Brands", brand, "store.json");
  const over = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : {};
  return { ...base, ...over };
}

/** `BRAND_APP_NAME = ...` from the brand's xcconfig. */
export function appName(brand) {
  const text = fs.readFileSync(path.join(here, "..", "Brands", brand, "brand.xcconfig"), "utf8");
  const match = text.match(/^\s*BRAND_APP_NAME\s*=\s*(.+?)\s*(\/\/.*)?$/m);
  if (!match) throw new Error(`Brands/${brand}/brand.xcconfig has no BRAND_APP_NAME`);
  return match[1];
}

const hex = (color) => {
  const m = /^#?([0-9a-f]{6})$/i.exec(color ?? "");
  if (!m) throw new Error(`not a #rrggbb color: ${color}`);
  const n = parseInt(m[1], 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
};
const css = ([r, g, b]) => `rgb(${Math.round(r)} ${Math.round(g)} ${Math.round(b)})`;
const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
// WCAG relative luminance: decides between white and near-black text.
const luminance = ([r, g, b]) => {
  const f = (v) => ((v /= 255) <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
  return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
};

const esc = (text) =>
  String(text ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** The captured files of one platform: id -> path (`NN-id.png`), skipping a screenshot byte-identical to an earlier one (a tab
 *  the server doesn't have leaves the app on Home, which would otherwise be listed twice). */
function rawScreens(dir) {
  const found = new Map();
  if (!fs.existsSync(dir)) return found;
  const seen = new Map();
  for (const file of fs.readdirSync(dir).sort()) {
    const m = /^\d+-(.+)\.png$/.exec(file);
    if (!m) continue;
    const full = path.join(dir, file);
    const digest = createHash("sha256").update(fs.readFileSync(full)).digest("hex");
    if (seen.has(digest)) {
      console.warn(`::warning title=Duplicate screenshot::${path.basename(dir)}/${file} is identical to ${seen.get(digest)} (a tab the server doesn't have?); left out.`);
      continue;
    }
    seen.set(digest, file);
    found.set(m[1], full);
  }
  return found;
}

/** The size a target is made at: its own, or -- for a target that `accepts` several -- the accepted one matching the
 *  capture's pixel size, else the one nearest the capture's proportions. The folder says which (`iphone-duo-1398x2034`). */
export function resolveTarget(target, shotSize) {
  if (!target.accepts) return target;
  const exact = target.accepts.find(([w, h]) => w === shotSize.w && h === shotSize.h);
  const ratio = shotSize.w / shotSize.h;
  const [w, h] = exact ?? [...target.accepts].sort((a, b) => Math.abs(a[0] / a[1] - ratio) - Math.abs(b[0] / b[1] - ratio))[0];
  return { ...target, w, h, dir: `${target.dir}-${w}x${h}` };
}

/** Whether a screenshot is one flat color (a display the simulator had switched off is saved as a black image of the right size). It is
 *  drawn small into a canvas of a page we load it into as a data URL (a `file:` image would taint the canvas), and is blank when its
 *  lightest and darkest pixels are barely apart. */
export async function isBlank(page, file) {
  const src = `data:image/png;base64,${fs.readFileSync(file).toString("base64")}`;
  return page.evaluate(async (url) => {
    const img = new Image();
    img.src = url;
    await img.decode();
    const canvas = document.createElement("canvas");
    canvas.width = 64;
    canvas.height = 64;
    const ctx = canvas.getContext("2d");
    ctx.drawImage(img, 0, 0, 64, 64);
    const d = ctx.getImageData(0, 0, 64, 64).data;
    let lo = 255;
    let hi = 0;
    for (let i = 0; i < d.length; i += 4) {
      const l = (d[i] + d[i + 1] + d[i + 2]) / 3;
      if (l < lo) lo = l;
      if (l > hi) hi = l;
    }
    return hi - lo < 8;
  }, src);
}

function pngSize(file) {
  const b = fs.readFileSync(file);
  return { w: b.readUInt32BE(16), h: b.readUInt32BE(20) };
}

export function pageHtml({ target, screen, shot, shotSize, primary, tagline, icon }) {
  const base = hex(primary);
  const dark = luminance(base) < 0.4;
  const ink = dark ? "#ffffff" : "#14171a";
  const top = css(mix(base, [255, 255, 255], 0.08));
  const bottom = css(mix(base, [0, 0, 0], 0.38));
  const u = target.w / 100; // one percent of the width, in px
  const k = target.kind;
  // A landscape canvas (an iPhone Duo's landscape sizes) shows the device whole, like a Mac window, under smaller text.
  const wide = k === "mac" || target.w > target.h;
  const headline = (wide && k !== "mac" ? 3.6 : { phone: 7.0, tablet: 5.4, mac: 3.7 }[k]) * u;
  const body = (wide && k !== "mac" ? 1.9 : { phone: 3.7, tablet: 2.8, mac: 2.0 }[k]) * u;
  const aspect = shotSize.h / shotSize.w;
  // The frame: a phone/tablet in a black bezel, running off the bottom of the image; a Mac window whole, with a shadow.
  const frameWidth = { phone: 80, tablet: 78, mac: 0 }[k] * u;
  const bezel = { phone: 1.5, tablet: 1.4, mac: 0 }[k] * u;
  const radius = { phone: 9.5, tablet: 5, mac: 0.9 }[k] * u;
  const frame =
    k === "mac"
      ? `.frame { height: 100%; filter: drop-shadow(0 ${1.2 * u}px ${2.4 * u}px rgb(0 0 0 / 0.45)); }
         .frame img { height: 100%; width: auto; display: block; border-radius: ${radius}px; }`
      : wide
      ? `.frame { height: 100%; background: #0b0b0d; padding: ${bezel}px; border-radius: ${radius + bezel}px;
           box-shadow: 0 0 0 ${0.25 * u}px #3a3a3e, 0 ${1.5 * u}px ${4 * u}px rgb(0 0 0 / 0.4); }
         .frame img { height: 100%; width: auto; display: block; border-radius: ${radius}px; }`
      : `.frame { width: ${frameWidth}px; background: #0b0b0d; padding: ${bezel}px; border-radius: ${radius + bezel}px;
           box-shadow: 0 0 0 ${0.25 * u}px #3a3a3e, 0 ${1.5 * u}px ${4 * u}px rgb(0 0 0 / 0.4); }
         .frame img { width: 100%; display: block; border-radius: ${radius}px; }`;
  const iconSize = (wide ? 6.5 : { phone: 15, tablet: 11 }[k]) * u;
  return `<!doctype html><html><head><meta charset="utf-8"><style>
    * { box-sizing: border-box; margin: 0; }
    html, body { width: ${target.w}px; height: ${target.h}px; overflow: hidden; }
    body { display: flex; flex-direction: column; align-items: center; color: ${ink};
      font-family: Inter, -apple-system, "SF Pro Display", "Helvetica Neue", "Noto Sans", Arial, sans-serif;
      background: linear-gradient(170deg, ${top}, ${bottom}); }
    .caption { text-align: center; padding: ${(wide ? 3.2 : 6.5) * u}px ${8 * u}px ${(wide ? 2 : 4) * u}px; max-width: ${100 * u}px; }
    .icon { width: ${iconSize}px; height: ${iconSize}px; border-radius: ${iconSize * 0.2237}px; margin: 0 auto ${2 * u}px; display: block;
      box-shadow: 0 ${0.6 * u}px ${2 * u}px rgb(0 0 0 / 0.35); }
    h1 { font-size: ${headline}px; line-height: 1.08; font-weight: 800; letter-spacing: -0.02em; text-wrap: balance; }
    p { font-size: ${body}px; line-height: 1.3; margin-top: ${1.6 * u}px; opacity: 0.9; font-weight: 500; text-wrap: balance; }
    .stage { flex: 1; min-height: 0; width: 100%; display: flex; justify-content: center; align-items: flex-start; overflow: hidden;
      ${wide ? `padding-bottom: ${3.2 * u}px;` : ""} }
    ${frame}
  </style></head><body>
    <div class="caption">
      ${icon ? `<img class="icon" src="${esc(pathToFileURL(icon).href)}" alt="">` : ""}
      <h1>${esc(screen.headline)}</h1>
      <p>${esc(screen.description ?? "")}</p>
    </div>
    <div class="stage"><div class="frame"><img src="${esc(pathToFileURL(shot).href)}" alt=""></div></div>
  </body></html>`;
}

/** A header or search-result image: the app's icon, name and tagline on the brand's color beside iPhone screenshots that run off
 *  the bottom edge -- two for the header (the first in front), one for the search result. `shots` are the raw PNG paths. */
export function assetHtml({ asset, shots, primary, name, tagline, icon }) {
  const base = hex(primary);
  const dark = luminance(base) < 0.4;
  const ink = dark ? "#ffffff" : "#14171a";
  const top = css(mix(base, [255, 255, 255], 0.08));
  const bottom = css(mix(base, [0, 0, 0], 0.38));
  const { w, h } = asset;
  const header = asset.kind === "header";
  const used = shots.slice(0, header ? 2 : 1);
  const aspect = 2868 / 1320; // an iPhone capture's height over its width
  // A phone is as wide as the height allows (it runs off the bottom edge) but never so wide that the phones crowd the words.
  const phoneWidth = Math.min(h * (header ? 0.62 : 0.66), w * (header ? 0.27 : 0.34));
  const bezel = phoneWidth * 0.019;
  const radius = phoneWidth * 0.12;
  const step = phoneWidth * 0.58; // how far the second phone sits to the right of the first
  const phonesWidth = phoneWidth + (used.length - 1) * step;
  const iconSize = h * (header ? 0.2 : 0.2);
  const nameSize = h * (header ? 0.105 : 0.085);
  const taglineSize = h * (header ? 0.048 : 0.04);
  const phone = (shot, i) => {
    // The first is the front one and sits lower; the second stands higher behind it.
    const lift = used.length > 1 ? (i === 0 ? 0.12 : 0.04) : 0.1;
    return `<div class="phone" style="left:${i * step}px; top:${h * lift}px; z-index:${used.length - i}">
      <img src="${esc(pathToFileURL(shot).href)}" alt=""></div>`;
  };
  return `<!doctype html><html><head><meta charset="utf-8"><style>
    * { box-sizing: border-box; margin: 0; }
    html, body { width: ${w}px; height: ${h}px; overflow: hidden; }
    body { position: relative; color: ${ink};
      font-family: Inter, -apple-system, "SF Pro Display", "Helvetica Neue", "Noto Sans", Arial, sans-serif;
      background: linear-gradient(120deg, ${top}, ${bottom}); }
    .words { position: absolute; left: ${w * 0.06}px; top: 0; bottom: 0; width: ${w - w * 0.06 - phonesWidth - w * 0.1}px;
      display: flex; flex-direction: column; justify-content: center; }
    .icon { width: ${iconSize}px; height: ${iconSize}px; border-radius: ${iconSize * 0.2237}px; margin-bottom: ${h * 0.045}px;
      box-shadow: 0 ${h * 0.01}px ${h * 0.035}px rgb(0 0 0 / 0.35); }
    h1 { font-size: ${nameSize}px; line-height: 1.05; font-weight: 800; letter-spacing: -0.02em; text-wrap: balance; }
    p { font-size: ${taglineSize}px; line-height: 1.25; margin-top: ${h * 0.03}px; font-weight: 500; opacity: 0.92; text-wrap: balance; }
    .phones { position: absolute; right: ${w * 0.05}px; top: 0; width: ${phonesWidth}px; height: ${h}px; }
    .phone { position: absolute; width: ${phoneWidth}px; background: #0b0b0d; padding: ${bezel}px; border-radius: ${radius + bezel}px;
      box-shadow: 0 0 0 ${bezel * 0.18}px #3a3a3e, 0 ${h * 0.02}px ${h * 0.06}px rgb(0 0 0 / 0.4); }
    .phone img { width: 100%; display: block; border-radius: ${radius}px; aspect-ratio: 1 / ${aspect}; object-fit: cover; object-position: top; }
  </style></head><body>
    <div class="words">
      ${icon ? `<img class="icon" src="${esc(pathToFileURL(icon).href)}" alt="">` : ""}
      <h1>${esc(name)}</h1>
      <p>${esc(tagline ?? "")}</p>
    </div>
    <div class="phones">${used.map(phone).join("")}</div>
  </body></html>`;
}

/** Removes the alpha channel (the App Store refuses transparency). Without ImageMagick the PNG is kept as it is. */
function flatten(file) {
  for (const cmd of [["magick", [file, "-background", "white", "-alpha", "remove", "-alpha", "off", file]],
                     ["convert", [file, "-background", "white", "-alpha", "remove", "-alpha", "off", file]]]) {
    try {
      execFileSync(cmd[0], cmd[1], { stdio: "ignore" });
      return;
    } catch {
      /* try the next one */
    }
  }
  console.warn(`::warning title=Not flattened::ImageMagick is not available, so ${path.basename(file)} keeps its alpha channel; App Store Connect may refuse it.`);
}

async function main() {
  const { brand, raw, out } = args();
  const config = loadConfig(brand);
  const name = appName(brand);
  const brandDir = path.join(here, "..", "Brands", brand);
  const iconFile = ["LaunchImage.png", "AppIcon.png"].map((f) => path.join(brandDir, f)).find((f) => fs.existsSync(f));

  const browser = await chromium.launch();
  let written = 0;
  const captured = new Map(); // raw platform -> its screenshots, read once
  const screensOf = (platform) => {
    if (!captured.has(platform)) captured.set(platform, rawScreens(path.join(raw, platform)));
    return captured.get(platform);
  };
  try {
    for (const listed of TARGETS) {
      const shots = new Map();
      const checker = await browser.newPage();
      for (const [id, file] of screensOf(listed.raw)) {
        if (await isBlank(checker, file)) {
          console.warn(`::warning title=Blank screenshot (${brand})::${listed.raw}/${path.basename(file)} is one flat color (a display that was switched off?); left out.`);
        } else {
          shots.set(id, file);
        }
      }
      await checker.close();
      if (shots.size === 0) {
        console.warn(`::warning title=No ${listed.raw} screenshots (${brand})::${listed.dir} was not made.`);
        continue;
      }
      // A capture can hold screenshots of more than one size (the iPhone Duo alternates its closed and open screens), and each
      // size is a folder of its own: group the shots by the size they resolve to, each group with its own splash first.
      const groups = new Map(); // folder -> { target, shots: Map(id -> path) }
      for (const [id, file] of shots) {
        const target = resolveTarget(listed, pngSize(file));
        if (!groups.has(target.dir)) groups.set(target.dir, { target, shots: new Map() });
        groups.get(target.dir).shots.set(id, file);
      }
      for (const { target, shots: inGroup } of groups.values()) {
        // The splash image comes first: the app's icon and name over the group's first screen.
        const first = config.screens.find((s) => inGroup.has(s.id));
        const slides = [];
        if (first) {
          slides.push({ id: "splash", screen: { headline: name, description: config.tagline }, shot: inGroup.get(first.id), icon: iconFile });
        }
        for (const screen of config.screens) {
          if (inGroup.has(screen.id)) slides.push({ id: screen.id, screen, shot: inGroup.get(screen.id), icon: null });
          else if (groups.size === 1) console.warn(`::warning title=Missing screenshot (${brand})::${listed.raw}/${screen.id} was not captured.`);
        }
        const dir = path.join(out, target.dir);
        fs.mkdirSync(dir, { recursive: true });
        const tmp = fs.mkdtempSync(path.join(fs.realpathSync(process.env.RUNNER_TEMP ?? process.env.TMPDIR ?? "/tmp"), "store-"));
        const page = await browser.newPage({ viewport: { width: target.w, height: target.h }, deviceScaleFactor: 1 });
        for (const [i, slide] of slides.entries()) {
          const html = pageHtml({
            target, screen: slide.screen, shot: slide.shot, shotSize: pngSize(slide.shot), primary: config.primary, tagline: config.tagline, icon: slide.icon,
          });
          const htmlFile = path.join(tmp, "slide.html");
          fs.writeFileSync(htmlFile, html);
          await page.goto(pathToFileURL(htmlFile).href);
          await page.evaluate(() => document.fonts.ready);
          await page.evaluate(() => Promise.all([...document.images].map((img) => img.decode().catch(() => {}))));
          const file = path.join(dir, `${String(i + 1).padStart(2, "0")}-${slide.id}.png`);
          await page.screenshot({ path: file, type: "png" });
          flatten(file);
          written += 1;
        }
        await page.close();
        fs.rmSync(tmp, { recursive: true, force: true });
        console.log(`${target.dir}: ${slides.length} images (${target.w}x${target.h})`);
      }
    }
    // The header and search-result images, from the first screens the iPhone capture has (the configured screens' order).
    const phoneShots = screensOf("iphone");
    const ordered = config.screens.filter((screen) => phoneShots.has(screen.id)).map((screen) => phoneShots.get(screen.id));
    if (ordered.length === 0) {
      console.warn(`::warning title=No iphone screenshots (${brand})::${ASSET_DIR} was not made.`);
    } else {
      const dir = path.join(out, ASSET_DIR);
      fs.mkdirSync(dir, { recursive: true });
      const tmp = fs.mkdtempSync(path.join(fs.realpathSync(process.env.RUNNER_TEMP ?? process.env.TMPDIR ?? "/tmp"), "store-"));
      for (const asset of ASSETS) {
        const page = await browser.newPage({ viewport: { width: asset.w, height: asset.h }, deviceScaleFactor: 1 });
        const htmlFile = path.join(tmp, "asset.html");
        fs.writeFileSync(htmlFile, assetHtml({ asset, shots: ordered, primary: config.primary, name, tagline: config.tagline, icon: iconFile }));
        await page.goto(pathToFileURL(htmlFile).href);
        await page.evaluate(() => document.fonts.ready);
        await page.evaluate(() => Promise.all([...document.images].map((img) => img.decode().catch(() => {}))));
        const file = path.join(dir, asset.file);
        await page.screenshot({ path: file, type: "png" });
        await page.close();
        flatten(file);
        written += 1;
      }
      fs.rmSync(tmp, { recursive: true, force: true });
      console.log(`${ASSET_DIR}: ${ASSETS.length} images (${ASSETS.map((a) => `${a.w}x${a.h}`).join(", ")})`);
    }
  } finally {
    await browser.close();
  }
  if (written === 0) {
    console.error("error: no images were made (no raw screenshots?)");
    process.exit(1);
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await main();
