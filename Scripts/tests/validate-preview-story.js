// Check the actual storyboard and overlay math without launching a browser or encoding a movie.
const assert = require("node:assert/strict");
const test = require("node:test");
const { layoutFor, overlayConfig, plan, shotsFor } = require("../../Documentation/app-store/app-previews/source/compose.js");
const story = require("../../Documentation/app-store/app-previews/source/storyboard.json");

function highlight({ row = "797 records saved, 797 received, 7:25 AM", detail = "Saved to Apple Health, 797", x = 16 } = {}) {
  const video = story.videos.find(v => v.name === "pumpsync-iphone-1-setup");
  const sync = shotsFor(story, video).find(s => s.id === "sync");
  const shot = { ...sync, a: 1, b: 10, speed: 1, outStart: 0, outEnd: 9 };
  const display = story.displays[video.display];
  const events = [{ type: "marker", name: "syncDone", t: 8 }];
  if (row) events.push({ type: "frame", name: "firstRow", label: row, x, y: 240, w: 370, h: 60, t: 8.2 });
  if (detail) events.push({ type: "frame", name: "savedCount", label: detail, t: 12 });
  const recording = { window: [402, 874], events };
  const layout = layoutFor(display, recording, { width: 1206, height: 2622 });
  const sources = { [shot.source]: { recording, layout } };
  return overlayConfig(story, display, sources, { shots: [shot], contentEnd: 9 }).callouts[0];
}

test("the callout reports the saved count even when more records were received", () => {
  assert.equal(highlight().label, "797 records");
  assert.equal(highlight({ row: "1 record saved, 7 received", detail: "Saved to Apple Health, 1" }).label, "1 record");
  assert.equal(highlight({ row: "1,234 records saved", detail: "Saved to Apple Health, 1,234" }).label, "1,234 records");
});

test("a missing highlighted row fails before encoding", () => {
  assert.throws(() => highlight({ row: null }), /firstRow/);
});

test("a time or number received cannot stand in for a saved count", () => {
  assert.throws(() => highlight({ row: "No new records, 797 received, 7:25 AM" }), /firstRow/);
});

test("the row count must match Sync details", () => {
  assert.throws(() => highlight({ detail: "Saved to Apple Health, 793" }), /savedCount/);
  assert.throws(() => highlight({ detail: null }), /savedCount/);
});

test("the whole highlighted row must fit inside the recorded window", () => {
  assert.throws(() => highlight({ x: 100 }), /firstRow/);
});

test("rounding should never push the cut past the storyboard limit by one frame", () => {
  const video = {
    name: "four equal shots", source: "iphone",
    shots: [0, 1, 2, 3].map(id => ({ id, from: ["start", id * 7], to: ["start", (id + 1) * 7] }))
  };
  const recording = { events: [{ type: "marker", name: "start", t: 0 }] };
  const result = plan(story, video, { iphone: { recording, video: { duration: 28 } } });
  assert.equal(result.total, story.maxDuration);
  for (const [i, shot] of result.shots.entries()) {
    assert.ok(Math.abs(shot.outEnd * 30 - Math.round(shot.outEnd * 30)) < 1e-8);
    if (i) assert.ok(Math.abs(result.shots[i - 1].outEnd - shot.outStart - story.crossfade) < 1e-8);
  }
});
