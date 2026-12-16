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
