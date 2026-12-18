import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const tracker = require("./letthub_tracker.js");

function makeSampleRecords() {
  const title = {
    Id: "t1",
    Name: "Магическая битва",
    Kind: "Сериал",
    SourceUrl: "https://anime.example/watch/jujutsu-kaisen",
    Link: null,
    Episodes: [
      { Key: "s1e1", Season: 1, Number: 1, Minutes: 24 },
      { Key: "s1e2", Season: 1, Number: 2, Minutes: 24 }
    ],
    WatchParts: [{ Season: 1, Released: 2, Total: 2, Required: true, Airing: false }]
  };
  return {
    "title/t1": JSON.stringify(title),
    "status/t1": "planned"
  };
}

test("tracked episode advances a stale plan and retains catalogue changes during sync", async () => {
  const title = JSON.parse(makeSampleRecords()["title/t1"]);
  title.WatchParts[0] = { Season: 1, Released: 9, Total: 12, Airing: true, Minutes: 23 };
  title.Episodes = [];
  const records = { "title/t1": JSON.stringify(title), "status/t1": "watching" };
  const runtime = {};
  const viewing = {
    pageUrl: title.SourceUrl, season: null, episode: 10,
    currentTime: 20, duration: 1380, deltaSeconds: 20
  };
  assert.equal(tracker.applyTrackerEvent(runtime, records, viewing).autoWatched, false);
  assert.equal(runtime.pendingRecords["mark/t1/manual:1:10"], undefined);
  const completed = tracker.applyTrackerEvent(runtime, records, { ...viewing, currentTime: 1250 });
  assert.equal(completed.autoWatched, true);
  assert.equal(runtime.pendingRecords["mark/t1/manual:1:10"], "1");
  assert.equal(runtime.pendingRecords["status/t1"], "watching");
  const fresh = { ...title, Notes: "Обновлено на телефоне", Episodes: [
    { Key: "catalog-10", Season: 1, Number: 10, Minutes: 24 }
  ] };
  let put = 0;
  let sent;
  const result = await tracker.syncLibrary({
    session: { accessToken: "test" },
    pendingRecords: runtime.pendingRecords,
    fetchImpl: async (_, request) => {
      if (request.method === "GET") {
        const available = put === 0 ? records : {
          ...records,
          "title/t1": JSON.stringify(fresh).replace(/}$/, ',"WatchPlanChecked":638999999999999999}')
        };
        return Response.json({ version: put + 1, doc: { records: available } });
      }
      put++;
      sent = JSON.parse(request.body).doc.records;
      if (put === 1) {
        assert.equal(JSON.parse(sent["title/t1"]).WatchParts[0].Released, 10);
        return new Response("{}", { status: 409 });
      }
      return Response.json({ version: 3 });
    }
  });
  assert.equal(result.flushed, true);
  assert.equal(sent["mark/t1/manual:1:10"], undefined);
  assert.equal(sent["mark/t1/catalog-10"], "1");
  assert.equal(sent["tracker-observed/t1/1/10"], undefined);
  assert.match(sent["title/t1"], /638999999999999999/);
  const updated = JSON.parse(sent["title/t1"]);
  assert.equal(updated.Notes, fresh.Notes);
  assert.equal(updated.WatchParts[0].Released, 10);
  assert.equal(updated.Episodes.length, 10);
  const history = Object.entries(sent).filter(([key]) => key.startsWith("event/"));
  assert.equal(JSON.parse(history[0][1]).EpisodeKey, "catalog-10");

  const ambiguous = { ...title, WatchParts: [...title.WatchParts, { ...title.WatchParts[0], Season: 2 }] };
  const unknown = tracker.applyTrackerEvent({}, { ...records, "title/t1": JSON.stringify(ambiguous) },
    { ...viewing, currentTime: 1250 });
  assert.equal(unknown.autoWatched, false);
});

test("parsePairInput handles 6-digit codes, secrets, lettudio://pair URIs, and invalid input", () => {
  assert.deepEqual(tracker.parsePairInput(" 482 917 "), {
    code: "482917",
    secret: null,
    serverUrl: null
  });
  assert.deepEqual(tracker.parsePairInput("AbCdEfGhIjKlMnOpQrStUv"), {
    code: null,
    secret: "AbCdEfGhIjKlMnOpQrStUv",
    serverUrl: null
  });
  const encoded = Buffer.from(
    JSON.stringify({
      v: 2,
      vps: "https://hub.lettcups.top",
      code: "123456",
      k: "AbCdEfGhIjKlMnOpQrStUv",
      app: "lettlist"
    }),
    "utf8"
  )
    .toString("base64url");
  assert.deepEqual(tracker.parsePairInput(`lettudio://pair?d=${encoded}`), {
    code: "123456",
    secret: "AbCdEfGhIjKlMnOpQrStUv",
    serverUrl: "https://hub.lettcups.top"
  });
  assert.equal(tracker.parsePairInput("not-a-code"), null);
});

test("URL exclusion, title matching, minute accumulation, and 85% completion work identically to desktop", () => {
  const records = makeSampleRecords();
  const runtime = { trackedSeconds: {}, autoMarkedKeys: new Set(), pendingRecords: {} };

  const yt = tracker.applyTrackerEvent(runtime, records, {
    pageUrl: "https://www.youtube.com/watch?v=123",
    pageTitle: "Магическая битва",
    deltaSeconds: 30,
    currentTime: 30,
    duration: 300
  });
  assert.equal(yt.ignored, true);
  assert.equal(yt.matched, null);

  const hb1 = tracker.applyTrackerEvent(
    runtime,
    records,
    {
      pageUrl: "https://m.anime.example/watch/jujutsu-kaisen/episode-1",
      pageTitle: "Смотреть онлайн",
      season: 1,
      episode: 1,
      deltaSeconds: 35,
      currentTime: 35,
      duration: 1440
    },
    1700000000000
  );
  assert.equal(hb1.matched, "Магическая битва");
  assert.equal(runtime.pendingRecords["status/t1"], "watching");
  assert.equal(hb1.minutesAdded, 0);

  const hb2 = tracker.applyTrackerEvent(
    runtime,
    records,
    {
      pageUrl: "https://m.anime.example/watch/jujutsu-kaisen/episode-1",
      pageTitle: "Смотреть онлайн",
      season: 1,
      episode: 1,
      deltaSeconds: 30,
      currentTime: 1300,
      duration: 1440
    },
    1700000030000
  );
  assert.equal(hb2.autoWatched, true);
  assert.equal(runtime.pendingRecords["mark/t1/s1e1"], "1");
  assert.equal(runtime.pendingRecords["status/t1"], "watching");

  const timeEvents = Object.keys(runtime.pendingRecords)
    .filter((k) => k.startsWith("event/"))
    .map((k) => runtime.pendingRecords[k]);
  assert.equal(timeEvents.length, 2);
  const ticksMatch = timeEvents[0].match(/"At":(\d+)/);
  assert.ok(ticksMatch);
  assert.equal(BigInt(ticksMatch[1]), BigInt("621355968000000000") + BigInt(1700000030000) * 10000n);

  const hbDone = tracker.applyTrackerEvent(
    runtime,
    { ...records, ...runtime.pendingRecords },
    {
      pageUrl: "https://other-mirror.example/other",
      pageTitle: "Магическая битва — 2 серия",
      season: 1,
      episode: 2,
      deltaSeconds: 10,
      currentTime: 0,
      duration: 0,
      ended: true
    },
    1700000090000
  );
  assert.equal(hbDone.matched, "Магическая битва");
  assert.equal(hbDone.autoWatched, true);
  assert.equal(runtime.pendingRecords["mark/t1/s1e2"], "1");
  assert.equal(runtime.pendingRecords["status/t1"], "done");
  assert.ok(runtime.pendingRecords["title/t1"]);
  const updatedTitle = JSON.parse(runtime.pendingRecords["title/t1"]);
  assert.match(updatedTitle.WatchedDate, /^\d{2}\.\d{2}\.\d{4}$/);
});

test("hasRecentTimeEntry prevents double counting when time was logged before episode detection", () => {
  const records = makeSampleRecords();
  const runtime = { trackedSeconds: {}, autoMarkedKeys: new Set(), pendingRecords: {} };

  const preTime = tracker.applyTrackerEvent(
    runtime,
    records,
    {
      pageUrl: "https://m.anime.example/watch/jujutsu-kaisen/episode-1",
      pageTitle: "Магическая битва",
      deltaSeconds: 60,
      currentTime: 60,
      duration: 1440
    },
    1700000000000
  );
  assert.equal(preTime.minutesAdded, 1);
  const patchKeys = Object.keys(runtime.pendingRecords).filter((k) => k.startsWith("event/"));
  assert.equal(patchKeys.length, 1);
  const preEv = JSON.parse(runtime.pendingRecords[patchKeys[0]]);
  assert.equal(preEv.EpisodeKey, "s1e1");

  // Simulate earlier frame event with EpisodeKey: null inside records.
  const withNullEpTime = {
    ...records,
    "event/prior1": JSON.stringify({
      Id: "prior1",
      TitleId: "t1",
      TitleName: "Магическая битва",
      Action: "time",
      EpisodeKey: null,
      Minutes: 22,
      At: Number(tracker.ticksStringFromMs(1700000000000))
    })
  };
  const runtime2 = { trackedSeconds: {}, autoMarkedKeys: new Set(), pendingRecords: {} };
  const completed = tracker.applyTrackerEvent(
    runtime2,
    withNullEpTime,
    {
      pageUrl: "https://m.anime.example/watch/jujutsu-kaisen/episode-1",
      pageTitle: "Магическая битва",
      season: 1,
      episode: 1,
      deltaSeconds: 10,
      currentTime: 1300,
      duration: 1440
    },
    1700000060000
  );
  assert.equal(completed.autoWatched, true);
  assert.equal(completed.minutesAdded, 0);
});

function heartbeat(runtime, records, ev, at) {
  return tracker.applyTrackerEvent(runtime, { ...records, ...runtime.pendingRecords }, ev, at);
}

test("episode is marked by played time when the player never reports the 85% position", () => {
  const records = makeSampleRecords();
  const runtime = { trackedSeconds: {}, autoMarkedKeys: new Set(), pendingRecords: {} };
  let at = 1700000000000;
  let last = null;
  // 24-min episode, iframe player reports no duration; 15 s heartbeats.
  for (let i = 0; i < 81; i++) {
    at += 15000;
    last = heartbeat(runtime, records, {
      pageUrl: "https://anime.example/watch/jujutsu-kaisen",
      pageTitle: "Магическая битва",
      deltaSeconds: 15,
      currentTime: 0,
      duration: 0
    }, at);
    assert.equal(last.autoWatched, false, `marked too early at heartbeat ${i}`);
  }
  // 82 * 15 s = 20.5 min >= 85% of 24 min (20.4 min).
  at += 15000;
  last = heartbeat(runtime, records, {
    pageUrl: "https://anime.example/watch/jujutsu-kaisen",
    pageTitle: "Магическая битва",
    deltaSeconds: 15,
    currentTime: 0,
    duration: 0
  }, at);
  assert.equal(last.autoWatched, true);
  assert.equal(runtime.pendingRecords["mark/t1/s1e1"], "1");
  assert.equal(runtime.pendingRecords["mark/t1/s1e2"], undefined);

  // Further playback goes to the next episode, not to the one already marked.
  at += 15000;
  const next = heartbeat(runtime, records, {
    pageUrl: "https://anime.example/watch/jujutsu-kaisen",
    pageTitle: "Магическая битва",
    deltaSeconds: 15,
    currentTime: 0,
    duration: 0
  }, at);
  assert.equal(next.episode, 2);
  assert.equal(next.autoWatched, false);
});

function makeSeriesRecords(count) {
  const title = {
    Id: "g1",
    Name: "Gosick",
    Kind: "Анимация",
    SourceUrl: "https://old.yummyani.me/catalog/item/gosik",
    Link: null,
    Episodes: Array.from({ length: count }, (_, i) => ({
      Key: `tvmaze:${459501 + i}`, Season: 1, Number: i + 1, Minutes: 25
    })),
    WatchParts: []
  };
  return { "title/g1": JSON.stringify(title), "status/g1": "watching" };
}

function marksOf(runtime, titleId) {
  return Object.keys(runtime.pendingRecords)
    .filter((k) => k.startsWith(`mark/${titleId}/`))
    .sort();
}

test("staying past 85% of one episode marks only that episode, not one more per heartbeat", () => {
  // Page without an episode hint: the tracker infers the next unwatched episode.
  const records = makeSeriesRecords(8);
  const runtime = {};
  let at = 1700000000000;
  const ev = (currentTime, extra = {}) => ({
    pageUrl: "https://old.yummyani.me/catalog/item/gosik",
    pageTitle: "Gosick",
    deltaSeconds: 15,
    currentTime,
    duration: 1462,
    ...extra
  });
  heartbeat(runtime, records, ev(600), (at += 15000));
  const crossed = heartbeat(runtime, records, ev(1250), (at += 15000));
  assert.equal(crossed.autoWatched, true);
  assert.equal(crossed.episode, 1);
  for (let t = 1265; t < 1460; t += 15) {
    const res = heartbeat(runtime, records, ev(t), (at += 15000));
    assert.equal(res.autoWatched, false, `extra episode marked at ${t}s`);
    assert.equal(res.episode, 1);
  }
  const ended = heartbeat(runtime, records, ev(1462, { ended: true }), (at += 15000));
  assert.equal(ended.autoWatched, false);
  assert.deepEqual(marksOf(runtime, "g1"), ["mark/g1/tvmaze:459501"]);

  // The next episode starts from the beginning and is counted normally.
  const start = heartbeat(runtime, records, ev(10), (at += 15000));
  assert.equal(start.episode, 2);
  const second = heartbeat(runtime, records, ev(1300), (at += 15000));
  assert.equal(second.autoWatched, true);
  assert.deepEqual(marksOf(runtime, "g1"), ["mark/g1/tvmaze:459501", "mark/g1/tvmaze:459502"]);
});

test("an episode hint that changes while the position is past 85% does not mark the new episode", () => {
  const records = makeSeriesRecords(8);
  const runtime = {};
  let at = 1700000000000;
  const ev = (episode, currentTime, extra = {}) => ({
    pageUrl: "https://old.yummyani.me/catalog/item/gosik",
    pageTitle: "Gosick",
    season: 1,
    episode,
    deltaSeconds: 15,
    currentTime,
    duration: 1462,
    ...extra
  });
  heartbeat(runtime, records, ev(1, 600), (at += 15000));
  assert.equal(heartbeat(runtime, records, ev(1, 1300), (at += 15000)).autoWatched, true);
  for (let n = 2; n <= 7; n++) {
    const res = heartbeat(runtime, records, ev(n, 1300 + n * 15), (at += 15000));
    assert.equal(res.autoWatched, false, `episode ${n} marked by a hint change`);
  }
  assert.equal(heartbeat(runtime, records, ev(7, 1462, { ended: true }), (at += 15000)).autoWatched, false);
  assert.deepEqual(marksOf(runtime, "g1"), ["mark/g1/tvmaze:459501"]);

  // Playing the hinted episode from its start counts it again.
  heartbeat(runtime, records, ev(7, 20), (at += 15000));
  assert.equal(heartbeat(runtime, records, ev(7, 1300), (at += 15000)).autoWatched, true);
  assert.equal(runtime.pendingRecords["mark/g1/tvmaze:459507"], "1");
});

test("titles with a watch plan but no Episodes list get episodes derived from WatchParts", () => {
  const title = {
    Id: "fable",
    Name: "Басня",
    Kind: "Аниме",
    SourceUrl: "https://old.yummyani.me/catalog/item/basnya",
    Link: null,
    Episodes: [],
    WatchParts: [
      { Season: 1, Name: "Басня", Released: 25, Total: 25, Required: true, Airing: false, Minutes: 22 },
      { Season: 2, Name: "Басня 2", Released: 0, Total: 0, Required: false, Airing: true, Minutes: 0 }
    ]
  };
  const records = { "title/fable": JSON.stringify(title), "status/fable": "watching" };
  const runtime = { trackedSeconds: {}, autoMarkedKeys: new Set(), pendingRecords: {} };
  let at = 1700000000000;
  let marked = null;
  // 28.5 minutes of playback, as in the bug report.
  for (let i = 0; i < 114; i++) {
    at += 15000;
    const res = heartbeat(runtime, records, {
      pageUrl: "https://old.yummyani.me/catalog/item/basnya",
      pageTitle: "Басня",
      deltaSeconds: 15,
      currentTime: 0,
      duration: 0
    }, at);
    if (res.autoWatched && !marked) marked = res;
  }
  assert.ok(marked, "episode 1 was never marked");
  assert.equal(marked.season, 1);
  assert.equal(marked.episode, 1);
  assert.equal(runtime.pendingRecords["mark/fable/manual:1:1"], "1");
  assert.equal(runtime.pendingRecords["mark/fable/manual:1:2"], undefined);
  assert.equal(runtime.pendingRecords["status/fable"], "watching");
  const watchedEvents = Object.keys(runtime.pendingRecords)
    .filter((k) => k.startsWith("event/"))
    .map((k) => JSON.parse(runtime.pendingRecords[k]))
    .filter((e) => e.Action === "watched");
  assert.equal(watchedEvents.length, 1);
  assert.equal(watchedEvents[0].EpisodeKey, "manual:1:1");
});

test("playbackRate: 2 scales episodeSeconds by 2x for 85% completion while time events count wall-clock deltaSeconds", () => {
  const records = makeSampleRecords();
  const baseTitle = JSON.parse(records["title/t1"]);
  records["title/t1"] = JSON.stringify(baseTitle).replace(
    /}$/,
    ',"WatchPlanChecked":638999999999999999}'
  );
  const runtime = { trackedSeconds: {}, episodeSeconds: {}, autoMarkedKeys: new Set(), pendingRecords: {} };
  let at = 1700000000000;
  let last = null;
  // 24-min episode (85% = 1224 media sec); iframe reports no duration.
  // At 2x playback, 15 s wall-clock = 30 s media time.
  // 40 heartbeats = 600 s wall-clock (10 min), 1200 s media time (< 1224 s).
  for (let i = 0; i < 40; i++) {
    at += 15000;
    last = heartbeat(
      runtime,
      records,
      {
        pageUrl: "https://anime.example/watch/jujutsu-kaisen",
        pageTitle: "Магическая битва",
        deltaSeconds: 15,
        playbackRate: 2,
        currentTime: 0,
        duration: 0
      },
      at
    );
    assert.equal(last.autoWatched, false, `marked too early at heartbeat ${i}`);
  }
  assert.equal(runtime.episodeSeconds["t1/s1e1"], 1200);
  assert.equal(runtime.trackedSeconds["t1"], 0);

  // 41st heartbeat: 615 s wall-clock, 1230 s media time (>= 1224 s) -> marks episode 1.
  at += 15000;
  last = heartbeat(
    runtime,
    records,
    {
      pageUrl: "https://anime.example/watch/jujutsu-kaisen",
      pageTitle: "Магическая битва",
      deltaSeconds: 15,
      playbackRate: 2,
      currentTime: 0,
      duration: 0
    },
    at
  );
  assert.equal(last.autoWatched, true);
  assert.equal(runtime.pendingRecords["mark/t1/s1e1"], "1");

  const events = Object.keys(runtime.pendingRecords)
    .filter((k) => k.startsWith("event/"))
    .map((k) => JSON.parse(runtime.pendingRecords[k]));
  const timeEvents = events.filter((e) => e.Action === "time");
  const watchedEvents = events.filter((e) => e.Action === "watched");
  assert.equal(timeEvents.length, 1);
  assert.equal(timeEvents[0].Minutes, 10);
  assert.equal(watchedEvents.length, 1);
  assert.equal(watchedEvents[0].Minutes, 0);

  // Completing the last episode fills WatchedDate while preserving .NET ticks.
  at += 15000;
  const done = heartbeat(
    runtime,
    records,
    {
      pageUrl: "https://anime.example/watch/jujutsu-kaisen",
      pageTitle: "Магическая битва",
      season: 1,
      episode: 2,
      deltaSeconds: 15,
      playbackRate: 2,
      currentTime: 0,
      duration: 0,
      ended: true
    },
    at
  );
  assert.equal(done.autoWatched, true);
  assert.equal(runtime.pendingRecords["status/t1"], "done");
  assert.match(runtime.pendingRecords["title/t1"], /"WatchPlanChecked":638999999999999999/);
  assert.match(JSON.parse(runtime.pendingRecords["title/t1"]).WatchedDate, /^\d{2}\.\d{2}\.\d{4}$/);
});

function pickFreePort() {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.listen(0, "127.0.0.1", () => {
      const addr = srv.address();
      srv.close((err) => (err ? reject(err) : resolve(addr.port)));
    });
  });
}

async function waitReady(url) {
  const deadline = Date.now() + 12000;
  while (Date.now() < deadline) {
    try {
      const res = await fetch(url);
      if (res.ok) return;
    } catch (_) {}
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error(`Timed out waiting for ${url}`);
}

const e2eBin = process.env.LETTHUB_E2E_BIN || "";

test(
  "E2E: Firefox extension pairs with LettHub, resolves 409 conflict, and syncs watched progress",
  { skip: !e2eBin },
  async () => {
    const apiPort = await pickFreePort();
    const metricsPort = await pickFreePort();
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "lettlist-ext-e2e-"));
    const baseUrl = `http://127.0.0.1:${apiPort}`;

    const proc = spawn(e2eBin, ["serve"], {
      env: {
        ...process.env,
        LETTHUB_ADDR: `127.0.0.1:${apiPort}`,
        LETTHUB_METRICS_ADDR: `127.0.0.1:${metricsPort}`,
        LETTHUB_DATA_DIR: path.join(tmpDir, "hub"),
        LETTHUB_PUBLIC_URL: baseUrl,
        LETTHUB_LOG_LEVEL: "warn",
        LETTHUB_HASH_CONCURRENCY: "2"
      },
      stdio: "ignore"
    });

    try {
      await waitReady(`${baseUrl}/ready`);

      const regRes = await fetch(`${baseUrl}/api/auth/register`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          username: "ext_tester",
          password: "StrongPassword123",
          displayName: "Трекер",
          app: "lettlist",
          device: { id: "win-1", name: "Win", platform: "windows" }
        })
      });
      assert.equal(regRes.status, 201);
      const desktopSession = await regRes.json();

      const seedRecords = makeSampleRecords();
      const putSeed = await fetch(`${baseUrl}${tracker.DOC_PATH}`, {
        method: "PUT",
        headers: {
          Authorization: `Bearer ${desktopSession.accessToken}`,
          "Content-Type": "application/json",
          "If-Match": '"0"'
        },
        body: JSON.stringify({ doc: { records: seedRecords } })
      });
      assert.equal(putSeed.status, 200);

      const pairRes = await fetch(`${baseUrl}/api/pair/code`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${desktopSession.accessToken}`,
          "Content-Type": "application/json"
        },
        body: "{}"
      });
      assert.ok(pairRes.ok);
      const pairOffer = await pairRes.json();

      const extDevice = tracker.detectExtensionDevice("ext-android-1", "Mozilla/5.0 (Android 15; Mobile; rv:130.0) Gecko/130.0 Firefox/130.0");
      assert.equal(extDevice.name, "Firefox on Android");
      assert.equal(extDevice.platform, "android");

      let extSession = await tracker.redeemPairCode(baseUrl, {
        input: pairOffer.code,
        device: extDevice
      });
      assert.ok(extSession.accessToken);

      const initialDoc = await tracker.syncLibrary({
        serverUrl: baseUrl,
        session: extSession,
        pendingRecords: {},
        cachedVersion: 0,
        cachedRecords: null
      });
      assert.equal(initialDoc.version, 1);

      const runtime = { trackedSeconds: {}, autoMarkedKeys: new Set(), pendingRecords: {} };
      const outcome = tracker.applyTrackerEvent(
        runtime,
        initialDoc.records,
        {
          pageUrl: "https://anime.example/watch/jujutsu-kaisen/episode-1",
          pageTitle: "Магическая битва",
          season: 1,
          episode: 1,
          deltaSeconds: 60,
          currentTime: 1300,
          duration: 1440
        },
        1700000000000
      );
      assert.equal(outcome.autoWatched, true);
      assert.equal(outcome.shouldFlush, true);

      // Simulate concurrent desktop edit producing version 2 so extension hits 409 and merges cleanly.
      const desktopTaskPut = await fetch(`${baseUrl}${tracker.DOC_PATH}`, {
        method: "PUT",
        headers: {
          Authorization: `Bearer ${desktopSession.accessToken}`,
          "Content-Type": "application/json",
          "If-Match": '"1"'
        },
        body: JSON.stringify({
          doc: {
            records: {
              ...seedRecords,
              "task/d1": JSON.stringify({ Id: "d1", Name: "Дело с ПК", Done: false, Due: 0, FocusMinutes: 25 })
            }
          }
        })
      });
      assert.equal(desktopTaskPut.status, 200);

      const flushed = await tracker.syncLibrary({
        serverUrl: baseUrl,
        session: extSession,
        pendingRecords: runtime.pendingRecords,
        cachedVersion: initialDoc.version,
        cachedRecords: initialDoc.records
      });
      assert.equal(flushed.flushed, true);
      assert.equal(flushed.version, 3);
      assert.equal(flushed.records["mark/t1/s1e1"], "1");
      assert.equal(flushed.records["status/t1"], "watching");
      assert.ok(flushed.records["task/d1"]);

      const getFinal = await fetch(`${baseUrl}${tracker.DOC_PATH}`, {
        headers: { Authorization: `Bearer ${desktopSession.accessToken}` }
      });
      assert.equal(getFinal.status, 200);
      const finalBody = await getFinal.json();
      assert.equal(finalBody.version, 3);
      assert.equal(finalBody.doc.records["mark/t1/s1e1"], "1");
    } finally {
      if (proc.exitCode === null) {
        const exited = new Promise((r) => proc.once("exit", r));
        proc.kill();
        await Promise.race([exited, new Promise((r) => setTimeout(r, 3000))]);
      }
      fs.rmSync(tmpDir, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 });
    }
  }
);
