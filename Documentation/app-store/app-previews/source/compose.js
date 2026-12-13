#!/usr/bin/env node
// Turns raw simulator recordings into finished App Store previews.
//
//   node Documentation/app-store/app-previews/source/compose.js --raw <dir> [--out <dir>] [video...]
//
// <dir> holds <recording>.mov and <recording>.events.json from
// Scripts/ios/record-app-previews.sh. storyboard.json lists the videos, each cut from
// one or more recordings; name some (or part of a name, such as "iphone") to make only those.
// The cuts, crossfades, captions, tap hotspots, callouts and end card come from
// storyboard.json; overlay.html draws the graphics, one transparent PNG per frame.
// Output: <out>/<video>.mp4 (H.264 High, 30 fps, about 11 Mbps,
// inaudible stereo AAC 256 kbps), checked by Scripts/ios/verify-app-preview-media.sh.
//
// Needs Node with Playwright (Chromium), ffmpeg and ffprobe.
const { execFileSync, spawnSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { pathToFileURL } = require("node:url");

const here = __dirname;
const repo = path.resolve(here, "../../../..");
const FPS = 30;
// simctl stops writing frames once the screen is still, so the recording can end before the
// last event. The CFR copy repeats its final frame this long.
const HOLD = 4;

function args() {
  const a = process.argv.slice(2);
  const opts = { raw: null, out: null, videos: [], keep: false, sheet: false };
  for (let i = 0; i < a.length; i++) {
    if (a[i] === "--raw") opts.raw = a[++i];
    else if (a[i] === "--out") opts.out = a[++i];
    else if (a[i] === "--keep") opts.keep = true;
    else if (a[i] === "--sheet") opts.sheet = true;
    else opts.videos.push(a[i]);
  }
  if (!opts.raw) throw new Error("Pass --raw <dir> with the recordings from record-app-previews.sh.");
  opts.out = opts.out || path.join(opts.raw, "..", "previews");
  return opts;
}

function probe(file) {
  const out = execFileSync("ffprobe", ["-v", "error", "-select_streams", "v:0",
    "-show_entries", "stream=width,height:stream_side_data=rotation:format=duration", "-of", "json", file]);
  const j = JSON.parse(out);
  const s = j.streams[0];
  const rotation = (s.side_data_list || []).map(d => d.rotation).find(r => r != null) || 0;
  // ffmpeg applies the rotation flag when decoding, so report the size it will deliver.
  const turned = Math.abs(rotation) % 180 === 90;
  return { width: turned ? s.height : s.width, height: turned ? s.width : s.height,
           duration: Number(j.format.duration), rotation };
}

// Resolves ["marker", offset] or ["tap:name", offset] to seconds in the raw recording.
function resolver(events) {
  return ([ref, offset]) => {
    const [type, name] = ref.startsWith("tap:") ? ["tap", ref.slice(4)] : ["marker", ref];
    const e = events.find(x => x.type === type && x.name === name);
    if (!e) throw new Error(`The recording has no ${type} named ${name}.`);
    return e.t + (offset || 0);
  };
}

// Expands a video's shots: a story name, or a list of shots and {"ref": "story/id"} entries
// with overrides. Every shot names the recording it is cut from.
function shotsFor(story, video) {
  const list = typeof video.shots === "string" ? story.stories[video.shots] : video.shots;
  if (!list) throw new Error(`Video ${video.name} has no shots.`);
  return list.map(s => {
    let base = {};
    if (s.ref) {
      const [storyName, id] = s.ref.split("/");
      base = (story.stories[storyName] || []).find(x => x.id === id);
      if (!base) throw new Error(`Video ${video.name} refers to a missing shot ${s.ref}.`);
    }
    const { ref, ...rest } = s;
    return { source: video.source, ...base, ...rest };
  });
}

function plan(story, video, sources) {
  const X = story.crossfade;
  const shots = shotsFor(story, video).map((s, i) => {
    const src = sources[s.source];
    const at = resolver(src.recording.events);
    // The CFR copy holds the last frame for HOLD seconds, so a shot may end on the final still.
    const a = Math.max(0, at(s.from)), b = Math.min(src.video.duration + HOLD, at(s.to));
    if (b - a < 2 * X) throw new Error(`Shot ${s.id} in ${video.name} is too short (${a.toFixed(2)}–${b.toFixed(2)} s).`);
    return { ...s, a, b, speed: s.speed || 1, fadeIn: i > 0 && !s.join };
  });
  const end = story.endCard.duration;
  const length = () => shots.reduce((n, s) => n + (s.b - s.a) / s.speed - (s.fadeIn ? X : 0), 0) + end;
  // Too long for Apple's limit: speed every shot up by the same small factor.
  const natural = length();
  if (natural > story.maxDuration) {
    const fixed = shots.reduce((n, s) => n - (s.fadeIn ? X : 0), end);
    const factor = (natural - fixed) / (story.maxDuration - fixed);
    if (factor > story.maxSpeed) throw new Error(`${video.name} runs ${natural.toFixed(2)} s; shorten its shots.`);
    for (const s of shots) s.speed *= factor;
  }
  // Snap absolute cut points to the frame grid. Rounding each duration
  // separately compounds the error and can overrun the storyboard target.
  const snap = time => Math.round(time * FPS) / FPS;
  let time = 0;
  for (const s of shots) {
    if (s.fadeIn) time -= X;
    s.outStart = snap(time);
    time += (s.b - s.a) / s.speed;
    s.outEnd = snap(time);
  }
  const contentEnd = snap(time);
  const total = contentEnd + end;
  if (total < 15 || total > 30) throw new Error(`${video.name} runs ${total.toFixed(2)} s; previews must run 15 to 30 s.`);
  return { shots, contentEnd, total, crossfade: X };
}

// Maps a raw recording time into each output shot from that recording that contains it.
function toOutput(shots, source, rawT) {
  return shots.filter(s => s.source === source && rawT >= s.a && rawT <= s.b)
    .map(s => ({ t: s.outStart + (rawT - s.a) / s.speed, until: s.outEnd }));
}

function layoutFor(display, recording, video) {
  const L = display;
  const [winW, winH] = recording.window;
  // simctl records the panel in its native orientation; turn it to match the UI.
  const rotate = (video.width > video.height) !== (winW > winH);
  const rawW = rotate ? video.height : video.width;
  const rawH = rotate ? video.width : video.height;
  let footage;
  if (L.mode === "cover") {
    const scale = Math.max(L.width / rawW, L.height / rawH);
    const w = rawW * scale, h = rawH * scale;
    footage = [(L.width - w) / 2, (L.height - h) / 2, w, h];
  } else if (L.footageHeight) {
    const h = L.footageHeight, w = Math.round(rawW * h / rawH / 2) * 2;
    footage = [L.width - L.footageRight - w, Math.round((L.height - h) / 2), w, h];
  } else {
    let w = L.footageWidth, h = Math.round(rawH * w / rawW / 2) * 2;
    // Portrait footage in a landscape preview (the turned iPad) fits the height instead.
    if (L.footageMaxHeight && h > L.footageMaxHeight) {
      h = L.footageMaxHeight;
      w = Math.round(rawW * h / rawH / 2) * 2;
    }
    footage = [Math.round((L.width - w) / 2), L.height - L.footageBottom - h, w, h];
  }
  const ptScale = footage[2] / winW;
  return { rotate, rawW, rawH, footage, ptScale };
}

// The English demo row also contains a received count and time of day.
// Only the explicit saved count can appear in the callout.
function savedCount(recording, name) {
  const frames = recording.events.filter(e => e.type === "frame" && e.name === name);
  if (frames.length !== 1) throw new Error(`Expected one ${name} count frame.`);
  const [frame] = frames;
  const format = name === "firstRow" ? /^([\d,]+) records? saved(?:,|$)/ : /^Saved to Apple Health, ([\d,]+)$/;
  const text = format.exec(frame.label || "")?.[1];
  const count = Number(text?.replaceAll(",", ""));
  if (!Number.isSafeInteger(count) || (text !== String(count) && text !== count.toLocaleString("en-US"))) {
    throw new Error(`Could not verify the saved count in ${name}.`);
  }
  return count;
}

function overlayConfig(story, display, sources, timeline) {
  const L = display;
  const X = timeline.crossfade;
  const pt = (source, x, y) => {
    const { footage: [fx, fy], ptScale: s } = sources[source].layout;
    return { x: fx + x * s, y: fy + y * s };
  };
  const captions = [];
  const callouts = [];
  const taps = [];
  // Each recording shows through its own window; a window fades with the footage at a crossfade.
  const windows = [];
  timeline.shots.forEach((shot, i) => {
    const src = sources[shot.source];
    const next = timeline.shots[i + 1];
    const last = windows[windows.length - 1];
    if (last && last.source === shot.source) last.end = shot.outEnd;
    else windows.push({ source: shot.source, footage: src.layout.footage, start: shot.outStart, end: shot.outEnd,
      fadeIn: shot.fadeIn ? X : 0 });
    // Only a change of recording fades the window; same-recording shots share it, so a crossfade
    // between them must not leave a fade-out that would land at the end of the merged window.
    if (next && next.fadeIn && next.source !== shot.source) windows[windows.length - 1].fadeOut = X;

    if (shot.caption) {
      const prev = captions[captions.length - 1];
      const start = shot.outStart + (shot.fadeIn ? X * 0.5 : 0.12);
      const end = shot.outEnd - (next && next.fadeIn ? X * 0.5 : 0.04);
      // Consecutive shots with the same caption keep it on screen across the cut.
      if (prev && prev.title === shot.caption.title && prev.end >= shot.outStart - 0.05) prev.end = end;
      // Portrait canvases centre the caption in the band above this shot's footage.
      else captions.push({ ...shot.caption, start, end,
        middle: L.caption.centered ? src.layout.footage[1] / 2 : null });
    }
    const at = resolver(src.recording.events);
    const outAt = rawT => shot.outStart + (Math.min(shot.b, Math.max(shot.a, rawT)) - shot.a) / shot.speed;
    for (const c of shot.callouts || []) {
      const rawEnd = at(c.to);
      const f = [...src.recording.events].reverse().find(e => e.type === "frame" && e.name === c.frame && e.t <= rawEnd)
        || src.recording.events.find(e => e.type === "frame" && e.name === c.frame);
      const [width, height] = src.recording.window;
      if (!f || ![f.x, f.y, f.w, f.h, width, height].every(Number.isFinite) ||
          f.w <= 0 || f.h <= 0 || f.x < 0 || f.y < 0 || f.x + f.w > width || f.y + f.h > height) {
        throw new Error(`Missing or clipped ${c.frame} in ${shot.source}.`);
      }
      let label = null;
      if (c.countFrom) {
        const n = savedCount(src.recording, c.countFrom);
        if (c.verifyCountFrom && n !== savedCount(src.recording, c.verifyCountFrom)) {
          throw new Error(`Saved counts differ between ${c.countFrom} and ${c.verifyCountFrom} in ${shot.source}.`);
        }
        label = `${n.toLocaleString("en-US")} ${n === 1 ? c.noun[0] : c.noun[1]}`;
      }
      const p = pt(shot.source, f.x, f.y);
      const s = src.layout.ptScale;
      callouts.push({ x: p.x, y: p.y, w: f.w * s, h: f.h * s, label,
        start: outAt(at(c.from)), end: Math.min(shot.outEnd, outAt(rawEnd)) });
    }
  });
  for (const [name, src] of Object.entries(sources)) {
    for (const e of src.recording.events.filter(e => e.type === "tap")) {
      for (const o of toOutput(timeline.shots, name, e.t)) taps.push({ ...pt(name, e.x, e.y), ...o });
    }
  }
  const tapScale = Math.min(...timeline.shots.map(s => sources[s.source].layout.ptScale));
  return {
    width: L.width, height: L.height, unit: L.unit,
    iconPath: pathToFileURL(path.join(repo, "PumpSync/Resources/AppIcon.icon/Assets")).href,
    layout: { mode: L.mode, radius: L.radius || 0, caption: { ...L.caption }, windows },
    tapRadius: 24 * tapScale,
    captions, callouts, taps,
    endCard: { ...story.endCard, ...L.endCard, start: timeline.contentEnd },
  };
}

function ffmpeg(argv) {
  const r = spawnSync("ffmpeg", ["-hide_banner", "-loglevel", "error", "-y", ...argv], { stdio: "inherit" });
  if (r.status !== 0) throw new Error("ffmpeg failed");
}

// Keep the last verified MP4 through both encoding and verification.
// The final rename stays on the destination filesystem.
function encodePreview(out, args) {
  const staging = fs.mkdtempSync(path.join(path.dirname(out), ".encode-"));
  const movie = path.join(staging, "preview.mp4");
  try {
    ffmpeg([...args, movie]);
    execFileSync("bash", [path.join(repo, "Scripts/ios/verify-app-preview-media.sh"), movie], { stdio: "inherit" });
    fs.renameSync(movie, out);
  } finally {
    fs.rmSync(staging, { recursive: true, force: true });
  }
}

async function renderOverlay(browser, config, frames, dir) {
  const page = await browser.newPage({ viewport: { width: config.width, height: config.height }, deviceScaleFactor: 1 });
  await page.goto(pathToFileURL(path.join(here, "overlay.html")).href);
  await page.waitForFunction(() => window.__ready === true);
  await page.evaluate(c => window.setup(c), config);
  await page.evaluate(() => document.fonts.ready);
  await page.waitForFunction(() => [...document.images].every(i => i.complete && i.naturalWidth > 0));
  for (let i = 0; i < frames; i++) {
    await page.evaluate(t => window.render(t), i / FPS);
    await page.screenshot({ path: path.join(dir, String(i).padStart(5, "0") + ".png"), omitBackground: true });
  }
  await page.close();
}

async function main() {
  const opts = args();
  const story = JSON.parse(fs.readFileSync(path.join(here, "storyboard.json"), "utf8"));
  const videos = story.videos.filter(v => !opts.videos.length || opts.videos.some(n => v.name.includes(n)));
  if (!videos.length) throw new Error(`No video matches ${opts.videos.join(", ")}.`);
  fs.mkdirSync(opts.out, { recursive: true });
  const { chromium } = require("playwright");
  const browser = await chromium.launch();
  const work = fs.mkdtempSync(path.join(os.tmpdir(), "pumpsync-preview-"));
  // Each recording is placed on a display's canvas once and reused by every video that cuts from it.
  const placed = {};
  try {
    for (const video of videos) {
      const display = story.displays[video.display];
      if (!display) throw new Error(`Unknown display ${video.display}.`);
      const sources = {};
      for (const name of new Set(shotsFor(story, video).map(s => s.source))) {
        const movie = ["mov", "mp4"].map(x => path.join(opts.raw, `${name}.${x}`)).find(f => fs.existsSync(f));
        if (!movie) throw new Error(`No recording ${name} in ${opts.raw} for ${video.name}.`);
        const recording = JSON.parse(fs.readFileSync(path.join(opts.raw, name + ".events.json"), "utf8"));
        const raw = probe(movie);
        sources[name] = { movie, recording, video: raw, layout: layoutFor(display, recording, raw) };
      }
      const timeline = plan(story, video, sources);
      const config = overlayConfig(story, display, sources, timeline);
      const frames = Math.round(timeline.total * FPS);
      console.log(`${video.name}: ${timeline.shots.map(s => `${s.id} ${s.a.toFixed(1)}–${s.b.toFixed(1)}s ×${s.speed.toFixed(2)}`).join(", ")}; ${timeline.total.toFixed(2)} s`);

      // 1. Place the footage at a constant 30 fps first. simctl records a variable
      //    frame rate with multi-second gaps while the screen is still; cutting that
      //    directly would drop the gap before a shot's first frame and pull later
      //    screens early. Then cut, retime and join the shots from the CFR copy.
      //    Use presentation timestamps so reordered frames stay aligned with the event log.
      for (const [name, src] of Object.entries(sources)) {
        const key = `${video.display}:${name}`;
        if (placed[key]) { src.cfr = placed[key]; continue; }
        const [fx, fy, fw, fh] = src.layout.footage.map(Math.round);
        // A screen mounted rotated against the device (the open Duo) turns the other way.
        const counterclockwise = (src.recording.orientation === "landscape") !== Boolean(src.recording.rotatedScreen);
        const turn = src.layout.rotate ? (counterclockwise ? "transpose=2," : "transpose=1,") : "";
        const place = display.mode === "cover"
          ? `${turn}scale=${fw}:${fh}:flags=lanczos,crop=${display.width}:${display.height}:${-fx}:${-fy}`
          : `${turn}scale=${fw}:${fh}:flags=lanczos,pad=${display.width}:${display.height}:${fx}:${fy}:color=0x005fa8`;
        src.cfr = placed[key] = path.join(work, `${video.display}-${name}.mp4`);
        ffmpeg(["-fflags", "+igndts", "-i", src.movie, "-vf", `fps=${FPS}:start_time=0,${place},setsar=1,tpad=stop_mode=clone:stop_duration=${HOLD},format=yuv420p`,
          "-c:v", "libx264", "-preset", "veryfast", "-crf", "8", "-g", "1", src.cfr]);
      }
      const shots = timeline.shots;
      const inputs = shots.flatMap(s => ["-ss", s.a.toFixed(3), "-t", (s.b - s.a + 0.2).toFixed(3), "-i", sources[s.source].cfr]);
      const cuts = shots.map((s, i) =>
        `[${i}:v]setpts=(PTS-STARTPTS)/${s.speed.toFixed(4)},fps=${FPS},` +
        `trim=duration=${(s.outEnd - s.outStart).toFixed(4)},setpts=PTS-STARTPTS,settb=1/${FPS},format=yuv420p[s${i}]`);
      // Join each shot to the cut so far: a crossfade, or a plain join for contiguous footage.
      const joins = [];
      let acc = "s0";
      for (let i = 1; i < shots.length; i++) {
        const out = `j${i}`;
        joins.push(shots[i].fadeIn
          ? `[${acc}][s${i}]xfade=transition=fade:duration=${timeline.crossfade}:offset=${shots[i].outStart.toFixed(4)}[${out}]`
          : `[${acc}][s${i}]concat=n=2:v=1:a=0,settb=1/${FPS}[${out}]`);
        acc = out;
      }
      const base = path.join(work, "base.mp4");
      ffmpeg([...inputs, "-filter_complex",
        [...cuts, ...joins, `[${acc}]tpad=stop_mode=clone:stop_duration=${story.endCard.duration + 1},` +
          `trim=duration=${(frames / FPS).toFixed(4)},format=yuv420p[v]`].join(";"),
        "-map", "[v]", "-c:v", "libx264", "-preset", "medium", "-crf", "10", "-r", String(FPS), base]);

      // 2. Graphics, one transparent frame at a time.
      const overlayDir = path.join(work, "overlay");
      fs.rmSync(overlayDir, { recursive: true, force: true });
      fs.mkdirSync(overlayDir);
      await renderOverlay(browser, config, frames, overlayDir);

      // 3. Composite and encode to Apple's preview spec.
      const out = path.join(opts.out, `${video.name}.mp4`);
      encodePreview(out, ["-i", base, "-framerate", String(FPS), "-i", path.join(overlayDir, "%05d.png"),
        // A -90 dBFS noise floor, inaudible, keeps AAC at the 256 kbps Apple asks for;
        // digital silence encodes to a few kbps.
        "-f", "lavfi", "-i", "anoisesrc=color=white:amplitude=0.00003:sample_rate=48000,aformat=channel_layouts=stereo",
        "-filter_complex", "[0:v][1:v]overlay=format=auto,format=yuv420p[v]",
        "-map", "[v]", "-map", "2:a", "-t", (frames / FPS).toFixed(4),
        "-c:v", "libx264", "-profile:v", "high", "-level:v", "4.0", "-preset", "slow", "-pix_fmt", "yuv420p",
        "-r", String(FPS), "-b:v", "11M", "-minrate", "11M", "-maxrate", "11M", "-bufsize", "22M",
        "-x264-params", "nal-hrd=cbr:force-cfr=1",
        "-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2",
        "-movflags", "+faststart"]);
      if (opts.sheet) {
        ffmpeg(["-i", out, "-vf", `fps=1,scale=${display.width > display.height ? 480 : 222}:-2,tile=${display.width > display.height ? "5x6" : "10x3"}`,
          "-frames:v", "1", path.join(opts.out, `sheet-${video.name}.png`)]);
      }
      console.log(`Wrote ${out}`);
    }
  } finally {
    await browser.close();
    if (!opts.keep) fs.rmSync(work, { recursive: true, force: true });
  }
}

if (require.main === module) {
  main().catch(e => { console.error(e.message || e); process.exitCode = 1; });
}

module.exports = { layoutFor, overlayConfig, plan, resolver, shotsFor };
