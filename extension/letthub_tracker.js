(function (root, factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory();
  } else {
    root.LettHubTracker = factory();
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  var DEFAULT_SERVER_URL = "https://hub.lettcups.top";
  var APP_ID = "lettlist";
  var DOC_PATH = "/api/data/" + APP_ID + "/docs/library";
  var DEFAULT_EXCLUDED_SITES = ["youtube.com", "youtu.be", "youtube-nocookie.com"];
  var GENERIC_TRACKER_PATHS = new Set([
    "/watch",
    "/video",
    "/anime",
    "/catalog",
    "/series",
    "/movie",
    "/film",
    "/player",
    "/embed",
    "/index",
    "/index.html",
    "/main",
    "/home"
  ]);
  var EPOCH_TICKS = BigInt("621355968000000000");

  function randomHexId() {
    var bytes = new Uint8Array(16);
    if (typeof crypto !== "undefined" && crypto.getRandomValues) {
      crypto.getRandomValues(bytes);
    } else {
      for (var i = 0; i < 16; i++) {
        bytes[i] = Math.floor(Math.random() * 256);
      }
    }
    var hex = "";
    for (var j = 0; j < bytes.length; j++) {
      hex += bytes[j].toString(16).padStart(2, "0");
    }
    return hex;
  }

  function ticksStringFromMs(ms) {
    var safeMs = Math.max(0, Math.floor(Number.isFinite(ms) ? ms : Date.now()));
    return (EPOCH_TICKS + BigInt(safeMs) * 10000n).toString();
  }

  function normalizeServerUrl(raw) {
    var trimmed = typeof raw === "string" ? raw.trim().replace(/\/+$/, "") : "";
    if (!trimmed) return DEFAULT_SERVER_URL;
    try {
      var u = new URL(trimmed);
      if (u.protocol === "https:") return u.origin;
      if (
        u.protocol === "http:" &&
        (u.hostname === "localhost" || u.hostname === "127.0.0.1" || u.hostname.endsWith(".local"))
      ) {
        return u.origin;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  function detectExtensionDevice(deviceId, userAgent) {
    var ua = String(userAgent || (typeof navigator !== "undefined" ? navigator.userAgent : "") || "");
    var isAndroid = /Android/i.test(ua);
    var platform = isAndroid
      ? "android"
      : /Windows/i.test(ua)
        ? "windows"
        : /Mac OS X|Macintosh/i.test(ua)
          ? "macos"
          : /Linux/i.test(ua)
            ? "linux"
            : "firefox";
    var name = isAndroid
      ? "Firefox on Android"
      : platform === "windows"
        ? "Firefox on Windows"
        : platform === "macos"
          ? "Firefox on macOS"
          : platform === "linux"
            ? "Firefox on Linux"
            : "Firefox";
    return {
      id: deviceId || randomHexId(),
      name: name,
      platform: platform
    };
  }

  function parsePairInput(raw) {
    var trimmed = typeof raw === "string" ? raw.trim() : "";
    if (!trimmed) return null;
    var compact = trimmed.replace(/\s+/g, "");
    if (/^\d{6}$/.test(compact)) {
      return { code: compact, secret: null, serverUrl: null };
    }
    if (/^[A-Za-z0-9_-]{22}$/.test(compact)) {
      return { code: null, secret: compact, serverUrl: null };
    }
    if (!/^lettudio:\/\/pair\?/i.test(trimmed)) {
      return null;
    }
    try {
      var qIdx = trimmed.indexOf("?");
      var params = new URLSearchParams(trimmed.slice(qIdx + 1));
      var d = params.get("d");
      if (!d) return null;
      var padded = d.replace(/-/g, "+").replace(/_/g, "/");
      while (padded.length % 4 !== 0) padded += "=";
      var jsonStr;
      if (typeof atob === "function") {
        var bin = atob(padded);
        var arr = new Uint8Array(bin.length);
        for (var i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
        jsonStr = new TextDecoder().decode(arr);
      } else {
        jsonStr = Buffer.from(padded, "base64").toString("utf8");
      }
      var obj = JSON.parse(jsonStr);
      if (!obj || typeof obj !== "object") return null;
      var code = typeof obj.code === "string" && /^\d{6}$/.test(obj.code) ? obj.code : null;
      var secret =
        typeof obj.k === "string" && /^[A-Za-z0-9_-]{16,128}$/.test(obj.k) ? obj.k : null;
      var serverUrl = typeof obj.vps === "string" ? normalizeServerUrl(obj.vps) : null;
      if (!code && !secret) return null;
      return { code: code, secret: secret, serverUrl: serverUrl };
    } catch (_) {
      return null;
    }
  }

  function localizeApiError(status, code) {
    switch (code) {
      case "invalid_credentials":
        return "Неверное имя пользователя или пароль.";
      case "invalid_code":
        return "Код или QR недействителен, либо истёк.";
      case "rate_limited":
        return "Слишком много попыток. Подождите немного.";
      case "unauthorized":
      case "invalid_grant":
        return "Сессия истекла. Войдите снова.";
      case "forbidden":
        return "Недостаточно прав для этого действия.";
      case "conflict":
        return "Конфликт версий библиотеки.";
      default:
        return status ? "Ошибка сервера (" + status + ")." : "Нет связи с LettHub.";
    }
  }

  function ApiError(status, code) {
    var err = new Error(localizeApiError(status, code));
    err.status = status;
    err.code = code || "unknown";
    return err;
  }

  function parseJsonResponse(res) {
    return res
      .text()
      .then(function (txt) {
        if (!txt) return {};
        try {
          return JSON.parse(txt);
        } catch (_) {
          return {};
        }
      })
      .then(function (data) {
        if (!res.ok) {
          throw ApiError(res.status, data && data.error ? data.error : "http_" + res.status);
        }
        return data;
      });
  }

  function getFetch(fetchImpl) {
    return fetchImpl || (typeof fetch !== "undefined" ? fetch : null);
  }

  function loginWithPassword(serverUrl, opts, fetchImpl) {
    var f = getFetch(fetchImpl);
    var base = normalizeServerUrl(serverUrl) || DEFAULT_SERVER_URL;
    return f(base + "/api/auth/login", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        username: String(opts.username || "").trim(),
        password: String(opts.password || ""),
        app: APP_ID,
        device: opts.device
      })
    }).then(parseJsonResponse);
  }

  function redeemPairCode(serverUrl, opts, fetchImpl) {
    var f = getFetch(fetchImpl);
    var parsed = parsePairInput(opts.input);
    if (!parsed) {
      return Promise.reject(new Error("Введите 6-значный код или ссылку lettudio://pair."));
    }
    var base = normalizeServerUrl(parsed.serverUrl || serverUrl) || DEFAULT_SERVER_URL;
    var payload = {
      app: APP_ID,
      device: opts.device
    };
    if (parsed.secret) {
      payload.secret = parsed.secret;
    } else {
      payload.code = parsed.code;
    }
    return f(base + "/api/pair/redeem", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload)
    }).then(function (res) {
      return parseJsonResponse(res).then(function (session) {
        session._resolvedServerUrl = base;
        return session;
      });
    });
  }

  function refreshSession(serverUrl, session, fetchImpl) {
    var f = getFetch(fetchImpl);
    var base = normalizeServerUrl(serverUrl) || DEFAULT_SERVER_URL;
    if (!session || !session.refreshToken) {
      return Promise.reject(ApiError(401, "invalid_grant"));
    }
    return f(base + "/api/auth/token", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        grantType: "refresh_token",
        refreshToken: session.refreshToken
      })
    }).then(parseJsonResponse).then(function (tokens) {
      return Object.assign({}, session, {
        accessToken: tokens.accessToken,
        accessExpiresAt: tokens.accessExpiresAt,
        refreshToken: tokens.refreshToken,
        refreshExpiresAt: tokens.refreshExpiresAt
      });
    });
  }

  function logoutSession(serverUrl, session, fetchImpl) {
    var f = getFetch(fetchImpl);
    var base = normalizeServerUrl(serverUrl) || DEFAULT_SERVER_URL;
    if (!session || !session.accessToken) return Promise.resolve();
    return f(base + "/api/auth/logout", {
      method: "POST",
      headers: { Authorization: "Bearer " + session.accessToken }
    }).catch(function () {});
  }

  function normalizeTrackerUrl(raw) {
    if (!raw || typeof raw !== "string") return { host: null, path: null };
    var u;
    try {
      u = new URL(raw.trim());
    } catch (_) {
      return { host: null, path: null };
    }
    if (u.protocol !== "http:" && u.protocol !== "https:") {
      return { host: null, path: null };
    }
    var host = (u.hostname || "").toLowerCase();
    var prefixes = ["www.", "old.", "ru.", "site.", "m."];
    var stripped = true;
    while (stripped) {
      stripped = false;
      for (var i = 0; i < prefixes.length; i++) {
        var prefix = prefixes[i];
        if (host.startsWith(prefix) && host.length > prefix.length + 3) {
          host = host.slice(prefix.length);
          stripped = true;
          break;
        }
      }
    }
    var rawPath = u.pathname || "/";
    try {
      rawPath = decodeURIComponent(rawPath);
    } catch (_) {}
    var path = rawPath.replace(/\/+$/, "").toLowerCase();
    if (!path) path = "/";
    return { host: host, path: path };
  }

  function isSpecificTrackerPath(path) {
    return Boolean(path && path.length >= 4 && !GENERIC_TRACKER_PATHS.has(path));
  }

  function isExcludedTrackerSite(rawUrl, excludedSites) {
    if (!rawUrl || typeof rawUrl !== "string") return false;
    var list = excludedSites && excludedSites.length ? excludedSites : DEFAULT_EXCLUDED_SITES;
    var host;
    try {
      host = new URL(rawUrl.trim()).hostname.replace(/\.+$/, "").toLowerCase();
    } catch (_) {
      return false;
    }
    if (!host) return false;
    for (var i = 0; i < list.length; i++) {
      var site = String(list[i] || "").trim().toLowerCase();
      if (!site) continue;
      if (host === site || host.endsWith("." + site)) {
        return true;
      }
    }
    return false;
  }

  function titleCategory(title) {
    var kind = title && title.Kind;
    if (kind === "Манга" || kind === "Ранобэ") return "Чтение";
    if (kind === "Поиск") return "Поиски";
    if (kind === "Ссылка") return "Ссылки";
    return "Тайтлы";
  }

  function isWatchTitle(title) {
    return titleCategory(title) === "Тайтлы";
  }

  function episodeShort(ep) {
    if (!ep) return "";
    if (ep.PartName) return ep.PartName + " · Серия " + ep.Number;
    if (ep.Season === 0) return "Фильм";
    if (ep.Season >= 1900) return ep.Season + " · Серия " + ep.Number;
    return "Сезон " + ep.Season + " · Серия " + ep.Number;
  }

  function watchPartFor(title, season) {
    var parts = (title && title.WatchParts) || [];
    for (var i = 0; i < parts.length; i++) {
      if (parts[i] && parts[i].Season === season) return parts[i];
    }
    return null;
  }

  // Titles synced with a watch plan but never opened in the desktop app carry
  // WatchParts without an Episodes list. Derive the same episodes the desktop
  // plan would create (Episode.Manual keys), so tracking can still mark them.
  function titleEpisodes(title) {
    if (title && Array.isArray(title.Episodes) && title.Episodes.length > 0) return title.Episodes;
    var parts = (title && Array.isArray(title.WatchParts)) ? title.WatchParts : [];
    var eps = [];
    for (var i = 0; i < parts.length; i++) {
      var part = parts[i];
      if (!part || !Number.isInteger(part.Season)) continue;
      var released = Number(part.Released) || 0;
      for (var n = 1; n <= released; n++) {
        eps.push({
          Key: "manual:" + part.Season + ":" + n,
          Season: part.Season,
          Number: n,
          Minutes: Number(part.Minutes) || 0,
          PartName: part.Season < 0 ? part.Name || null : null
        });
      }
    }
    return eps;
  }

  function observedPart(title, season, number) {
    var parts = (title.WatchParts || []).filter(function (part) {
      return part && (season == null ? part.Season > 0 : part.Season === season);
    });
    if (!isWatchTitle(title) || parts.length !== 1 || !Number.isInteger(number) || number < 1 || number > 2000) return null;
    var part = parts[0];
    return number <= part.Released || (part.Total > 0
      ? number <= part.Total
      : part.Airing && number === (Number(part.Released) || 0) + 1) ? part : null;
  }

  function observedEpisode(part, number) {
    return {
      Key: "manual:" + part.Season + ":" + number,
      Season: part.Season,
      Number: number,
      Minutes: Number(part.Minutes) || 0,
      PartName: part.Season < 0 ? part.Name || null : null
    };
  }

  function publishObservedEpisode(title, part, number) {
    var episodes = Array.isArray(title.Episodes) ? title.Episodes : (title.Episodes = []);
    part.Released = Math.max(Number(part.Released) || 0, number);
    var positions = new Set(episodes.filter(function (ep) {
      return ep && ep.Season === part.Season;
    }).map(function (ep) { return ep.Number; }));
    for (var n = 1; n <= part.Released; n++) {
      if (!positions.has(n)) episodes.push(observedEpisode(part, n));
    }
    var order = title.WatchParts.map(function (entry) { return entry && entry.Season; });
    function rank(season) {
      var index = order.indexOf(season);
      return index < 0 ? order.length : index;
    }
    episodes.sort(function (a, b) { return rank(a.Season) - rank(b.Season) || a.Number - b.Number; });
  }

  function requiredEpisodesFor(title) {
    var eps = titleEpisodes(title);
    return eps.filter(function (ep) {
      if (!ep) return false;
      var part = watchPartFor(title, ep.Season);
      if (part && ep.Number > part.Released) return false;
      if (part && part.Required === false) return false;
      return true;
    });
  }

  function waitsForRelease(title) {
    var parts = (title && title.WatchParts) || [];
    return parts.some(function (p) {
      return p && p.Required !== false && (p.Total > p.Released || (p.Total === 0 && p.Airing));
    });
  }

  function nextUnwatchedEpisode(title, watchedSet) {
    var req = requiredEpisodesFor(title);
    for (var i = 0; i < req.length; i++) {
      if (!watchedSet.has(req[i].Key)) return req[i];
    }
    return null;
  }

  function extractLibraryModel(records) {
    var titles = [];
    var statusByTitle = {};
    var watchedByTitle = {};
    var recentTimeEvents = [];
    var src = records || {};

    var keys = Object.keys(src);
    for (var i = 0; i < keys.length; i++) {
      var k = keys[i];
      if (k.startsWith("title/")) {
        try {
          var t = JSON.parse(src[k]);
          if (t && t.Id && typeof t.Name === "string") {
            titles.push(t);
          }
        } catch (_) {}
      } else if (k.startsWith("status/")) {
        statusByTitle[k.slice(7)] = src[k];
      } else if (k.startsWith("mark/")) {
        var rest = k.slice(5);
        var slash = rest.indexOf("/");
        if (slash > 0) {
          var tid = rest.slice(0, slash);
          var epKey = rest.slice(slash + 1);
          if (!watchedByTitle[tid]) watchedByTitle[tid] = new Set();
          watchedByTitle[tid].add(epKey);
        }
      } else if (k.startsWith("event/")) {
        try {
          var ev = JSON.parse(src[k]);
          if (ev && ev.Action === "time" && ev.TitleId) {
            recentTimeEvents.push({ key: k, raw: src[k], event: ev });
          }
        } catch (_) {}
      }
    }

    return {
      titles: titles,
      statusByTitle: statusByTitle,
      watchedByTitle: watchedByTitle,
      recentTimeEvents: recentTimeEvents
    };
  }

  function matchTrackerTitle(ev, titles) {
    var evNorm = normalizeTrackerUrl(ev && ev.pageUrl);
    if (!evNorm.host) {
      evNorm = normalizeTrackerUrl(ev && ev.frameUrl);
    }
    var evHost = evNorm.host;
    var evPath = evNorm.path;

    if (evHost) {
      for (var i = 0; i < titles.length; i++) {
        var t1 = titles[i];
        var urls1 = [t1.SourceUrl, t1.Link];
        for (var u1 = 0; u1 < urls1.length; u1++) {
          var n1 = normalizeTrackerUrl(urls1[u1]);
          if (n1.host && n1.host === evHost && n1.path === evPath) {
            return t1;
          }
        }
      }

      var bestPrefix = null;
      var bestPrefixLen = 0;
      for (var j = 0; j < titles.length; j++) {
        var t2 = titles[j];
        var urls2 = [t2.SourceUrl, t2.Link];
        for (var u2 = 0; u2 < urls2.length; u2++) {
          var n2 = normalizeTrackerUrl(urls2[u2]);
          if (
            n2.host &&
            n2.host === evHost &&
            n2.path.length > 1 &&
            evPath.startsWith(n2.path + "/") &&
            n2.path.length > bestPrefixLen
          ) {
            bestPrefix = t2;
            bestPrefixLen = n2.path.length;
          }
        }
      }
      if (bestPrefix) return bestPrefix;

      if (isSpecificTrackerPath(evPath)) {
        var bestSlug = null;
        var bestSlugLen = 0;
        for (var s = 0; s < titles.length; s++) {
          var t3 = titles[s];
          var urls3 = [t3.SourceUrl, t3.Link];
          for (var u3 = 0; u3 < urls3.length; u3++) {
            var n3 = normalizeTrackerUrl(urls3[u3]);
            if (!isSpecificTrackerPath(n3.path)) continue;
            var exact = evPath === n3.path;
            var slashCount = (n3.path.match(/\//g) || []).length;
            var prefix = !exact && slashCount >= 2 && evPath.startsWith(n3.path + "/");
            if ((exact || prefix) && n3.path.length > bestSlugLen) {
              bestSlug = t3;
              bestSlugLen = n3.path.length;
            }
          }
        }
        if (bestSlug) return bestSlug;
      }
    }

    var pageTitle = ev && typeof ev.pageTitle === "string" ? ev.pageTitle.trim().toLowerCase() : "";
    if (pageTitle) {
      var bestName = null;
      var bestNameLen = 0;
      for (var k = 0; k < titles.length; k++) {
        var t4 = titles[k];
        var name = typeof t4.Name === "string" ? t4.Name.trim() : "";
        if (name.length < 4) continue;
        if (pageTitle.indexOf(name.toLowerCase()) >= 0 && name.length > bestNameLen) {
          bestName = t4;
          bestNameLen = name.length;
        }
      }
      if (bestName) return bestName;
    }

    return null;
  }

  function serializeWatchEvent(ev, ticksStr) {
    var clean = {
      Id: ev.Id,
      TitleId: ev.TitleId,
      TitleName: ev.TitleName,
      Action: ev.Action,
      EpisodeKey: ev.EpisodeKey === undefined ? null : ev.EpisodeKey,
      Description: ev.Description === undefined ? null : ev.Description,
      Minutes: ev.Minutes || 0
    };
    var baseJson = JSON.stringify(clean);
    return baseJson.slice(0, -1) + ',"At":' + ticksStr + "}";
  }

  function extractAtTicks(rawEventJson) {
    var m = typeof rawEventJson === "string" ? rawEventJson.match(/"At"\s*:\s*(\d+)/) : null;
    if (!m) return 0n;
    try {
      return BigInt(m[1]);
    } catch (_) {
      return 0n;
    }
  }

  function stringifyTitlePreservingTicks(rawJson, titleObj) {
    var json = JSON.stringify(titleObj);
    if (typeof rawJson !== "string" || !rawJson) return json;
    // Preserve precise .NET ticks from the remote title when serializing in JS.
    var ticks = /"(WatchPlanChecked|SequelDate|LastOpened|CatalogChecked|PosterChecked)"\s*:\s*(\d+)/g;
    var exact = {};
    var match;
    while ((match = ticks.exec(rawJson))) exact[match[1]] = match[2];
    return json.replace(ticks, function (full, prop) {
      return exact[prop] ? '"' + prop + '":' + exact[prop] : full;
    });
  }

  function applyTrackerEvent(trackerState, records, ev, nowMs, excludedSites) {
    if (!ev) return { ignored: false, matched: null, shouldFlush: false };
    if (isExcludedTrackerSite(ev.pageUrl, excludedSites) || isExcludedTrackerSite(ev.frameUrl, excludedSites)) {
      return { ignored: true, matched: null, shouldFlush: false };
    }

    var model = extractLibraryModel(records);
    var title = matchTrackerTitle(ev, model.titles);
    if (!title) {
      return { ignored: false, matched: null, shouldFlush: false };
    }

    var tsMs = Number.isFinite(nowMs) ? nowMs : Date.now();
    var nowTicksStr = ticksStringFromMs(tsMs);
    var nowTicks = BigInt(nowTicksStr);
    var patch = trackerState.pendingRecords || (trackerState.pendingRecords = {});
    var watchedSet = new Set(model.watchedByTitle[title.Id] || []);
    var patchKeys = Object.keys(patch);
    for (var p = 0; p < patchKeys.length; p++) {
      var pk = patchKeys[p];
      if (pk.startsWith("mark/" + title.Id + "/")) {
        watchedSet.add(pk.slice(("mark/" + title.Id + "/").length));
      }
    }

    var currentStatus = patch["status/" + title.Id] || model.statusByTitle[title.Id] || "planned";
    var rawDelta = Number(ev.deltaSeconds);
    var delta = Number.isFinite(rawDelta) ? Math.max(0, Math.min(60, rawDelta)) : 0;
    var shouldFlush = false;

    if (isWatchTitle(title) && currentStatus === "planned" && (delta > 0 || ev.ended)) {
      patch["status/" + title.Id] = "watching";
      currentStatus = "watching";
      shouldFlush = true;
    }

    var eps = titleEpisodes(title);
    var ep = null;
    var observation = null;
    var evEp = Number(ev.episode);
    var evSeason = ev.season != null ? Number(ev.season) : null;
    if (Number.isInteger(evEp) && evEp > 0) {
      var matches = eps.filter(function (e) {
        return e && (evSeason == null || e.Season === evSeason) && e.Number === evEp;
      });
      var part = observedPart(title, evSeason, evEp);
      ep = matches.length === 1 ? matches[0] : null;
      if (part && (!ep || ep.Season === part.Season)) {
        ep = ep || matches.find(function (item) { return item.Season === part.Season; });
        if (!ep || evEp > part.Released) observation = part;
        ep = ep || observedEpisode(part, evEp);
      } else if (ep) {
        var known = watchPartFor(title, ep.Season);
        if (known && evEp > known.Released) ep = null;
      }
    } else {
      ep = nextUnwatchedEpisode(title, watchedSet);
    }

    // Which episode this title's playback is on. Marking an episode makes the
    // next unwatched one the inferred episode while the same video is still
    // past 85%; without this every later heartbeat (and the final "ended")
    // marked one more episode. Likewise a hint that changes while the position
    // is already past 85% is not a fresh completion of the new episode.
    var positionRatio = (function () {
      var d = Number(ev.duration);
      var t = Number(ev.currentTime);
      return Number.isFinite(d) && d >= 120 && Number.isFinite(t) && t >= 0 ? t / d : null;
    })();
    var playing = trackerState.playingEpisodes || (trackerState.playingEpisodes = {});
    var current = playing[title.Id];
    if (current && tsMs - current.at > 30 * 60 * 1000) current = null;
    var explicitEpisode = Number.isInteger(evEp) && evEp > 0;
    if (!explicitEpisode && current && positionRatio !== null && positionRatio >= 0.85) {
      var stillPlaying = eps.find(function (e) { return e && e.Key === current.key; });
      if (stillPlaying) ep = stillPlaying;
    }
    var lateSwitch = false;
    if (ep) {
      if (current && current.key !== ep.Key) {
        lateSwitch = positionRatio !== null && positionRatio >= 0.85;
      } else if (current) {
        lateSwitch = current.late && !(positionRatio !== null && positionRatio < 0.85);
      }
      playing[title.Id] = { key: ep.Key, late: lateSwitch, at: tsMs };
    }

    var trackedSeconds = trackerState.trackedSeconds || (trackerState.trackedSeconds = {});
    var acc = (trackedSeconds[title.Id] || 0) + delta;
    var addedMin = 0;

    function addOrCoalesceTimeEvent(mins) {
      var cutoff30 = nowTicks - 30n * 60n * 10000000n;
      var activeTimeKey = null;
      var activeTimeObj = null;
      var epKey = ep ? ep.Key : null;

      var allTime = model.recentTimeEvents.slice();
      var pKeys = Object.keys(patch);
      for (var k = 0; k < pKeys.length; k++) {
        if (pKeys[k].startsWith("event/")) {
          try {
            var parsedEv = JSON.parse(patch[pKeys[k]]);
            if (parsedEv && parsedEv.Action === "time" && parsedEv.TitleId === title.Id) {
              allTime.push({ key: pKeys[k], raw: patch[pKeys[k]], event: parsedEv });
            }
          } catch (_) {}
        }
      }

      for (var r = allTime.length - 1; r >= 0; r--) {
        var cand = allTime[r];
        if (cand.event.TitleId === title.Id && (cand.event.EpisodeKey || null) === epKey) {
          var at = extractAtTicks(cand.raw);
          if (at >= cutoff30) {
            activeTimeKey = cand.key;
            activeTimeObj = cand.event;
            break;
          }
        }
      }

      if (activeTimeKey && activeTimeObj) {
        var nextTimeObj = Object.assign({}, activeTimeObj, {
          Minutes: (activeTimeObj.Minutes || 0) + mins
        });
        patch[activeTimeKey] = serializeWatchEvent(nextTimeObj, nowTicksStr);
        return;
      }

      var eid = randomHexId();
      patch["event/" + eid] = serializeWatchEvent(
        {
          Id: eid,
          TitleId: title.Id,
          TitleName: title.Name,
          Action: "time",
          EpisodeKey: epKey,
          Description: ep ? episodeShort(ep) : null,
          Minutes: mins
        },
        nowTicksStr
      );
    }

    function hasRecentTimeEntry(epKey) {
      var cutoff45 = nowTicks - 45n * 60n * 10000000n;
      var targetKey = epKey || null;
      var found = model.recentTimeEvents.some(function (item) {
        var candKey = item.event.EpisodeKey || null;
        return (
          item.event.TitleId === title.Id &&
          (candKey === targetKey || candKey === null) &&
          extractAtTicks(item.raw) >= cutoff45
        );
      });
      if (found) return true;
      return Object.keys(patch).some(function (pk) {
        if (!pk.startsWith("event/")) return false;
        try {
          var parsed = JSON.parse(patch[pk]);
          var candKey = (parsed && parsed.EpisodeKey) || null;
          return (
            parsed &&
            parsed.Action === "time" &&
            parsed.TitleId === title.Id &&
            (candKey === targetKey || candKey === null) &&
            extractAtTicks(patch[pk]) >= cutoff45
          );
        } catch (_) {
          return false;
        }
      });
    }

    if (acc >= 60) {
      var wholeMin = Math.floor(acc / 60);
      acc -= wholeMin * 60;
      addedMin = wholeMin;
      addOrCoalesceTimeEvent(wholeMin);
      shouldFlush = true;
    }
    trackedSeconds[title.Id] = acc;

    var duration = Number(ev.duration);
    var currentTime = Number(ev.currentTime);
    var validDuration = Number.isFinite(duration) && duration > 0;
    var validTime = Number.isFinite(currentTime) && currentTime >= 0;
    // Time actually played for this episode. Players that hide their real
    // position (iframes, HLS with ads, skipped seeks) never hit the 85% mark,
    // so also count the episode once 85% of its runtime has been watched.
    var episodeSeconds = trackerState.episodeSeconds || (trackerState.episodeSeconds = {});
    var epTimeKey = ep ? title.Id + "/" + ep.Key : null;
    var epPlayed = 0;
    if (epTimeKey) {
      var rate = Number(ev.playbackRate);
      var mediaDelta = Number.isFinite(rate) && rate > 0 ? delta * Math.max(0.25, Math.min(4, rate)) : delta;
      epPlayed = (episodeSeconds[epTimeKey] || 0) + mediaDelta;
      episodeSeconds[epTimeKey] = epPlayed;
    }
    var epRuntime = ep && ep.Minutes > 0 ? ep.Minutes * 60 : validDuration ? duration : 0;
    var reachedByTime = Boolean(ep) && epRuntime >= 120 && epPlayed >= epRuntime * 0.85;
    var reachedThreshold =
      (!lateSwitch &&
        (Boolean(ev.ended) ||
          (validDuration && validTime && duration >= 120 && currentTime / duration >= 0.85))) ||
      reachedByTime;

    var autoMarkedKeys = trackerState.autoMarkedKeys || (trackerState.autoMarkedKeys = new Set());
    var markKey = title.Id + ":" + (ep ? ep.Key : ev.pageUrl || "");
    var marked = false;

    if (reachedThreshold && ep && !watchedSet.has(ep.Key) && !autoMarkedKeys.has(markKey)) {
      autoMarkedKeys.add(markKey);
      var alreadyTime = hasRecentTimeEntry(ep.Key);
      var fallbackMin = ep.Minutes > 0 ? ep.Minutes : validDuration ? duration / 60 : 0;
      var mins = alreadyTime ? 0 : Math.max(1, Math.round(acc >= 30 ? acc / 60 : fallbackMin));
      trackedSeconds[title.Id] = 0;
      delete episodeSeconds[epTimeKey];

      if (observation) {
        publishObservedEpisode(title, observation, evEp);
        patch["tracker-observed/" + title.Id + "/" + observation.Season + "/" + evEp] = ep.Key;
      }
      watchedSet.add(ep.Key);
      patch["mark/" + title.Id + "/" + ep.Key] = "1";
      var reqEps = requiredEpisodesFor(title);
      var hasRemaining = reqEps.some(function (re) {
        return !watchedSet.has(re.Key);
      });
      var nextStatus =
        !hasRemaining && !waitsForRelease(title) && reqEps.length > 0 ? "done" : "watching";
      patch["status/" + title.Id] = nextStatus;
      if (nextStatus === "done" && !(typeof title.WatchedDate === "string" && title.WatchedDate.trim())) {
        var d = new Date(tsMs);
        var dd = String(d.getDate()).padStart(2, "0");
        var mm = String(d.getMonth() + 1).padStart(2, "0");
        patch["title/" + title.Id] = stringifyTitlePreservingTicks(
          records["title/" + title.Id],
          Object.assign({}, title, { WatchedDate: dd + "." + mm + "." + d.getFullYear() })
        );
      }

      var watchedId = randomHexId();
      patch["event/" + watchedId] = serializeWatchEvent(
        {
          Id: watchedId,
          TitleId: title.Id,
          TitleName: title.Name,
          Action: "watched",
          EpisodeKey: ep.Key,
          Description: episodeShort(ep),
          Minutes: mins
        },
        nowTicksStr
      );
      addedMin += mins;
      marked = true;
      shouldFlush = true;
    } else if (
      reachedThreshold &&
      eps.length === 0 &&
      !(title.WatchParts || []).length &&
      isWatchTitle(title) &&
      !autoMarkedKeys.has(markKey)
    ) {
      autoMarkedKeys.add(markKey);
      var alreadyMovieTime = hasRecentTimeEntry(null);
      var fallbackMovie = validDuration ? duration / 60 : 0;
      var movieMins = alreadyMovieTime
        ? 0
        : Math.max(1, Math.round(acc >= 30 ? acc / 60 : fallbackMovie));
      trackedSeconds[title.Id] = 0;

      var movieEventId = randomHexId();
      patch["event/" + movieEventId] = serializeWatchEvent(
        {
          Id: movieEventId,
          TitleId: title.Id,
          TitleName: title.Name,
          Action: "watched",
          EpisodeKey: null,
          Description: null,
          Minutes: movieMins
        },
        nowTicksStr
      );
      addedMin += movieMins;
      marked = true;
      shouldFlush = true;
    }

    return {
      ignored: false,
      matched: title.Name,
      season: ep ? ep.Season : ev.season || null,
      episode: ep ? ep.Number : ev.episode || null,
      episodeLabel: ep ? episodeShort(ep) : null,
      minutesAdded: addedMin,
      autoWatched: marked,
      shouldFlush: shouldFlush
    };
  }

  function recordsEqual(a, b) {
    var keysA = Object.keys(a);
    var keysB = Object.keys(b);
    if (keysA.length !== keysB.length) return false;
    for (var i = 0; i < keysA.length; i++) {
      var k = keysA[i];
      if (!Object.prototype.hasOwnProperty.call(b, k) || a[k] !== b[k]) return false;
    }
    return true;
  }

  function mergeTrackerPatch(records, pending) {
    var merged = Object.assign({}, records);
    Object.keys(pending).forEach(function (key) {
      if (!key.startsWith("tracker-observed/")) merged[key] = pending[key];
    });
    Object.keys(pending).forEach(function (key) {
      if (!key.startsWith("tracker-observed/")) return;
      var fields = key.split("/");
      var titleKey = "title/" + fields[1];
      var raw = merged[titleKey];
      if (!raw) return;
      var title = JSON.parse(raw);
      var season = Number(fields[2]);
      var number = Number(fields[3]);
      var part = observedPart(title, season, number);
      if (!part) return;
      publishObservedEpisode(title, part, number);
      var actual = title.Episodes.find(function (episode) {
        return episode.Season === season && episode.Number === number;
      });
      var previousKey = pending[key];
      if (actual.Key !== previousKey) {
        var prefix = "mark/" + title.Id + "/";
        if (pending[prefix + previousKey] === "1") {
          if (!Object.prototype.hasOwnProperty.call(records, prefix + previousKey)) {
            delete merged[prefix + previousKey];
          }
          merged[prefix + actual.Key] = "1";
        }
        Object.keys(pending).forEach(function (eventKey) {
          if (!eventKey.startsWith("event/")) return;
          var event = JSON.parse(merged[eventKey]);
          if (event.TitleId === title.Id && event.EpisodeKey === previousKey) {
            event.EpisodeKey = actual.Key;
            event.Description = episodeShort(actual);
            merged[eventKey] = serializeWatchEvent(event, extractAtTicks(pending[eventKey]).toString());
          }
        });
      }
      merged[titleKey] = stringifyTitlePreservingTicks(raw, title);
    });
    return merged;
  }

  function syncLibrary(opts) {
    var fetchImpl = getFetch(opts.fetchImpl);
    var serverUrl = normalizeServerUrl(opts.serverUrl) || DEFAULT_SERVER_URL;
    var session = opts.session;
    var onSessionUpdated = opts.onSessionUpdated;
    var pending = opts.pendingRecords || {};
    var hasPending = Object.keys(pending).length > 0;
    var cachedVersion = Number.isInteger(opts.cachedVersion) ? opts.cachedVersion : 0;
    var cachedRecords = opts.cachedRecords || null;

    if (!session || !session.accessToken) {
      return Promise.reject(ApiError(401, "unauthorized"));
    }

    var refreshed = false;

    function withAuth(fn) {
      return fn(session.accessToken).catch(function (err) {
        if (err && err.status === 401 && !refreshed) {
          refreshed = true;
          return refreshSession(serverUrl, session, fetchImpl).then(function (nextSession) {
            session = nextSession;
            if (typeof onSessionUpdated === "function") {
              onSessionUpdated(nextSession);
            }
            return fn(session.accessToken);
          });
        }
        throw err;
      });
    }

    function attemptSync(attempt) {
      return withAuth(function (token) {
        var headers = { Authorization: "Bearer " + token };
        if (attempt === 0 && !hasPending && cachedVersion > 0 && cachedRecords) {
          headers["If-None-Match"] = '"' + cachedVersion + '"';
        }
        return fetchImpl(serverUrl + DOC_PATH, { method: "GET", headers: headers }).then(function (res) {
          if (res.status === 304 && cachedRecords) {
            return { version: cachedVersion, records: cachedRecords, flushed: false };
          }
          if (res.status === 404) {
            return { version: 0, records: {}, flushed: false };
          }
          return parseJsonResponse(res).then(function (body) {
            var remoteRecords =
              body && body.doc && body.doc.records && typeof body.doc.records === "object"
                ? Object.assign({}, body.doc.records)
                : {};
            return {
              version: body && Number.isInteger(body.version) ? body.version : 0,
              records: remoteRecords,
              flushed: false
            };
          });
        });
      }).then(function (loaded) {
        if (!hasPending) {
          return loaded;
        }
        var merged = mergeTrackerPatch(loaded.records, pending);
        if (recordsEqual(merged, loaded.records)) {
          return { version: loaded.version, records: loaded.records, flushed: true };
        }
        return withAuth(function (token) {
          return fetchImpl(serverUrl + DOC_PATH, {
            method: "PUT",
            headers: {
              Authorization: "Bearer " + token,
              "Content-Type": "application/json",
              "If-Match": '"' + loaded.version + '"'
            },
            body: JSON.stringify({ doc: { records: merged } })
          }).then(function (putRes) {
            if (putRes.status === 409 && attempt < 3) {
              return attemptSync(attempt + 1);
            }
            return parseJsonResponse(putRes).then(function (putBody) {
              return {
                version:
                  putBody && Number.isInteger(putBody.version)
                    ? putBody.version
                    : loaded.version + 1,
                records: merged,
                flushed: true
              };
            });
          });
        });
      });
    }

    return attemptSync(0);
  }

  return {
    DEFAULT_SERVER_URL: DEFAULT_SERVER_URL,
    APP_ID: APP_ID,
    DOC_PATH: DOC_PATH,
    DEFAULT_EXCLUDED_SITES: DEFAULT_EXCLUDED_SITES,
    normalizeServerUrl: normalizeServerUrl,
    detectExtensionDevice: detectExtensionDevice,
    parsePairInput: parsePairInput,
    loginWithPassword: loginWithPassword,
    redeemPairCode: redeemPairCode,
    refreshSession: refreshSession,
    logoutSession: logoutSession,
    normalizeTrackerUrl: normalizeTrackerUrl,
    isSpecificTrackerPath: isSpecificTrackerPath,
    isExcludedTrackerSite: isExcludedTrackerSite,
    extractLibraryModel: extractLibraryModel,
    matchTrackerTitle: matchTrackerTitle,
    applyTrackerEvent: applyTrackerEvent,
    syncLibrary: syncLibrary,
    ticksStringFromMs: ticksStringFromMs
  };
});
