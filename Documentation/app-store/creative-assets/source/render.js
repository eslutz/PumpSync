#!/usr/bin/env node
// Renders the App Store Connect creative assets (product page header and
// search results images) from template.html.
//
//   node Documentation/app-store/creative-assets/source/render.js
//
// Needs Node with Playwright (Chromium) and ImageMagick (`magick` or `convert`).
// Output: opaque 8-bit sRGB PNGs with no alpha channel, in the parent folder.
const { chromium } = require("playwright");
const { execFileSync } = require("child_process");
const path = require("path");
const fs = require("fs");

const here = __dirname;
const out = path.resolve(here, "..");
const template = "file://" + path.join(here, "template.html");

const ASSETS = [
  { file: "pumpsync-universal-5244x2950.png", layout: "universal", w: 5244, h: 2950 },
  { file: "pumpsync-header-3840x1646.png", layout: "header", w: 3840, h: 1646 },
  { file: "pumpsync-search-3840x2560.png", layout: "search", w: 3840, h: 2560 },
  { file: "pumpsync-search-1920x1280.png", layout: "search", w: 3840, h: 2560, resize: "1920x1280" },
];

function imagemagick() {
  for (const bin of ["magick", "convert"]) {
    try { execFileSync(bin, ["-version"], { stdio: "ignore" }); return bin; } catch {}
  }
  throw new Error("ImageMagick (magick or convert) is required.");
}

(async () => {
  const im = imagemagick();
  const browser = await chromium.launch();
  for (const a of ASSETS) {
    const page = await browser.newPage({ viewport: { width: a.w, height: a.h }, deviceScaleFactor: 1 });
    await page.goto(`${template}?layout=${a.layout}`);
    await page.waitForFunction(() => window.__layoutDone === true);
    await page.evaluate(() => document.fonts.ready);
    await page.waitForFunction(() => [...document.images].every(i => i.complete && i.naturalWidth > 0));
    const raw = path.join(out, `.${a.file}.raw.png`);
    await page.screenshot({ path: raw, omitBackground: false });
    await page.close();
    const args = [raw, "-colorspace", "sRGB", "-background", "#005fa8", "-alpha", "remove", "-alpha", "off"];
    if (a.resize) args.push("-filter", "Lanczos", "-resize", `${a.resize}!`);
    args.push("-depth", "8", "-strip", "-define", "png:color-type=2", path.join(out, a.file));
    execFileSync(im, args);
    fs.unlinkSync(raw);
    console.log("wrote", a.file);
  }
  await browser.close();
})();
