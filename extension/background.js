(function () {
  "use strict";

  var api = typeof browser !== "undefined" ? browser : chrome;
  var tracker = typeof LettHubTracker !== "undefined" ? LettHubTracker : null;

  var DEFAULT_ENDPOINT = "http://127.0.0.1:4536";
  var REQUEST_TIMEOUT_MS = 8000;
  var LIBRARY_CACHE_TTL_MS = 60 * 1000;
  var defaultMode = "letthub";

  var DEFAULT_STORAGE = {
    mode: defaultMode,
    enabled: true,
    endpoint: DEFAULT_ENDPOINT,
    token: "",
    hubServerUrl: tracker ? tracker.DEFAULT_SERVER_URL : "https://hub.lettcups.top",
    hubSession: null,
    hubDeviceId: "",
    pendingRecords: {}
  };

  var settings = Object.assign({}, DEFAULT_STORAGE);
  var settingsReadyPromise = null;
  var tabHints = new Map();
  var hubDocCache = { version: 0, records: null, fetchedAt: 0 };
  var trackerRuntime = { trackedSeconds: {}, episodeSeconds: {}, autoMarkedKeys: new Set(), pendingRecords: {} };
  var syncChain = Promise.resolve();

  var lastState = {
    mode: defaultMode,
    status: "disconnected",
    connected: false,
    lastMatchedTitle: "",
    lastMatched: false,
    lastSeason: null,
    lastEpisode: null,
    sessionSeconds: 0,
    sessionMinutes: 0,
    lastError: null,
    lastHeartbeatAt: null
  };

  function normalizeEndpoint(raw) {
    if (!raw || typeof raw !== "string") return DEFAULT_ENDPOINT;
    var trimmed = raw.trim().replace(/\/+$/, "");
    return trimmed || DEFAULT_ENDPOINT;
  }

  function toPositiveInt(raw, maxVal) {
    if (raw === null || raw === undefined || raw === "") return null;
    var n = parseInt(String(raw), 10);
    if (!Number.isFinite(n) || n < 1 || n > maxVal) return null;
    return n;
  }

  function safeDecode(str) {
    try {
      return decodeURIComponent(str);
    } catch (_) {
      return str;
    }
  }

  function getBasePath(urlStr) {
    try {
      var u = new URL(urlStr);
      return u.origin + u.pathname;
    } catch (_) {
      return "";
    }
  }

  function parseEpisodeFromUrl(urlStr) {
    var result = { season: null, episode: null };
    if (!urlStr || typeof urlStr !== "string") return result;
    var text = safeDecode(urlStr);

    var m = text.match(/(?:^|[#&;/?\-])s:(\d{1,2})[-_&/]+e:(\d{1,4})(?:$|[#&;/?\-])/i);
    if (m) {
      result.season = toPositiveInt(m[1], 99);
      result.episode = toPositiveInt(m[2], 9999);
    }
    if (!result.season || !result.episode) {
      m = text.match(/(?:^|[^a-z0-9])s(\d{1,2})[._-]?e(\d{1,4})(?:$|[^a-z0-9])/i);
      if (m) {
        if (!result.season) result.season = toPositiveInt(m[1], 99);
        if (!result.episode) result.episode = toPositiveInt(m[2], 9999);
      }
    }
    if (!result.season) {
      m =
        text.match(/(?:[?&#;]|^)season[=:](\d{1,2})(?:[&#;\-/]|$)/i) ||
        text.match(/(?:[#&;\-])s:(\d{1,2})(?:[#&;\-/]|$)/i) ||
        text.match(/(?:\/|-)season[-_/](\d{1,2})(?:[/?#.-]|$)/i) ||
        text.match(/(?:\/|-)sezon[-_/](\d{1,2})(?:[/?#.-]|$)/i) ||
        text.match(/(?:\/|-)(\d{1,2})-sezon(?:[/?#.-]|$)/i);
      if (m) result.season = toPositiveInt(m[1], 99);
    }
    if (!result.episode) {
      m =
        text.match(/(?:[?&#;]|^)(?:episode|ep|seria|seriya)[=:](\d{1,4})(?:[&#;\-/]|$)/i) ||
        text.match(/(?:[#&;\-])e:(\d{1,4})(?:[#&;\-/]|$)/i) ||
        text.match(/(?:\/|-)(?:episode|seriya|seria|ep)[-_/](\d{1,4})(?:[/?#.-]|$)/i) ||
        text.match(/(?:\/|-)(\d{1,4})-(?:seriya|seria|episode)(?:[/?#.-]|$)/i);
      if (m) result.episode = toPositiveInt(m[1], 9999);
    }
    return result;
  }

  function parseEpisodeFromText(rawText) {
    var result = { season: null, episode: null };
    if (!rawText || typeof rawText !== "string") return result;
    var text = rawText.replace(/\s+/g, " ").trim();
    if (!text) return result;

    var m = text.match(/(?:^|[^a-z0-9])s(\d{1,2})\s*e(\d{1,4})(?:$|[^a-z0-9])/i);
    if (m) {
      result.season = toPositiveInt(m[1], 99);
      result.episode = toPositiveInt(m[2], 9999);
    }
    if (!result.season) {
      m =
        text.match(/(\d{1,2})\s*(?:сезон|сез\.?)/i) ||
        text.match(/(?:сезон|сез\.?)\s*[#№:-]?\s*(\d{1,2})/i) ||
        text.match(/season\s*[#№:-]?\s*(\d{1,2})/i) ||
        text.match(/(\d{1,2})\s*season\b/i);
      if (m) result.season = toPositiveInt(m[1], 99);
    }
    if (!result.episode) {
      m =
        text.match(/(\d{1,4})\s*(?:сери[яию]?|сер\.?)/i) ||
        text.match(/(?:сери[яию]|сер\.?)\s*[#№:-]?\s*(\d{1,4})/i) ||
        text.match(/(?:episode|ep\.?)\s*[#№:-]?\s*(\d{1,4})/i) ||
        text.match(/(\d{1,4})\s*(?:episode|ep\.?)\b/i);
      if (m) result.episode = toPositiveInt(m[1], 9999);
    }
    return result;
  }

  function persistSettings() {
    var pending = Object.assign({}, trackerRuntime.pendingRecords || {});
    settings.pendingRecords = pending;
    return api.storage.local
      .set({
        mode: settings.mode,
        enabled: settings.enabled,
        endpoint: settings.endpoint,
        token: settings.token,
        hubServerUrl: settings.hubServerUrl,
        hubSession: settings.hubSession,
        hubDeviceId: settings.hubDeviceId,
        pendingRecords: pending
      })
      .then(function () {
        return settings;
      });
  }

  function loadSettings() {
    if (settingsReadyPromise) return settingsReadyPromise;
    settingsReadyPromise = api.storage.local
      .get(DEFAULT_STORAGE)
      .then(function (stored) {
        if (stored && typeof stored === "object") {
          settings.mode = stored.mode === "letthub" || stored.mode === "local" ? stored.mode : defaultMode;
          settings.enabled = typeof stored.enabled === "boolean" ? stored.enabled : true;
          settings.endpoint = normalizeEndpoint(stored.endpoint);
          settings.token = typeof stored.token === "string" ? stored.token.trim() : "";
          settings.hubServerUrl =
            (tracker && tracker.normalizeServerUrl(stored.hubServerUrl)) ||
            (tracker ? tracker.DEFAULT_SERVER_URL : "https://hub.lettcups.top");
          settings.hubSession = stored.hubSession && stored.hubSession.accessToken ? stored.hubSession : null;
          settings.hubDeviceId = typeof stored.hubDeviceId === "string" ? stored.hubDeviceId : "";
          settings.pendingRecords =
            stored.pendingRecords && typeof stored.pendingRecords === "object"
              ? Object.assign({}, stored.pendingRecords)
              : {};
          trackerRuntime.pendingRecords = Object.assign({}, settings.pendingRecords);
        }
        if (!settings.hubDeviceId && tracker) {
          settings.hubDeviceId = tracker.detectExtensionDevice("").id;
          return persistSettings();
        }
        return settings;
      })
      .catch(function () {
        return settings;
      });
    return settingsReadyPromise;
  }

  function saveSettings(patch) {
    return loadSettings().then(function () {
      if (patch && typeof patch === "object") {
        if (patch.mode === "letthub" || patch.mode === "local") settings.mode = patch.mode;
        if (typeof patch.enabled === "boolean") settings.enabled = patch.enabled;
        if (typeof patch.endpoint === "string") settings.endpoint = normalizeEndpoint(patch.endpoint);
        if (typeof patch.token === "string") settings.token = patch.token.trim();
        if (typeof patch.hubServerUrl === "string" && tracker) {
          var norm = tracker.normalizeServerUrl(patch.hubServerUrl);
          if (norm) settings.hubServerUrl = norm;
        }
      }
      return persistSettings();
    });
  }

  function getPublicSettings() {
    var user = settings.hubSession && settings.hubSession.user ? settings.hubSession.user : null;
    return {
      mode: settings.mode,
      enabled: settings.enabled,
      endpoint: settings.endpoint,
      token: settings.token,
      hubServerUrl: settings.hubServerUrl,
      hubConnected: Boolean(settings.hubSession && settings.hubSession.accessToken),
      hubUser: user
        ? {
            id: user.id || "",
            username: user.username || "",
            displayName: user.displayName || user.username || ""
          }
        : null
    };
  }

  function getPublicState() {
    return {
      mode: settings.mode,
      status: lastState.status,
      connected: lastState.connected,
      lastMatchedTitle: lastState.lastMatchedTitle,
      lastMatched: lastState.lastMatched,
      lastSeason: lastState.lastSeason,
      lastEpisode: lastState.lastEpisode,
      sessionSeconds: Math.round(lastState.sessionSeconds * 10) / 10,
      sessionMinutes: Math.round((lastState.sessionSeconds / 60) * 10) / 10,
      lastError: lastState.lastError,
      lastHeartbeatAt: lastState.lastHeartbeatAt
    };
  }

  function fetchWithTimeout(url, options, timeoutMs) {
    var ms = timeoutMs || REQUEST_TIMEOUT_MS;
    if (typeof AbortController === "undefined") {
      return fetch(url, options);
    }
    var controller = new AbortController();
    var timer = setTimeout(function () {
      controller.abort();
    }, ms);
    var opts = Object.assign({}, options, { signal: controller.signal });
    return fetch(url, opts).finally(function () {
      clearTimeout(timer);
    });
  }

  function parseJsonSafe(response) {
    return response
      .text()
      .then(function (txt) {
        if (!txt) return null;
        try {
          return JSON.parse(txt);
        } catch (_) {
          return null;
        }
      })
      .catch(function () {
        return null;
      });
  }

  function queueSync(fn) {
    syncChain = syncChain.then(fn, fn);
    return syncChain;
  }

  function runHubSync(forceFetch) {
    return queueSync(function () {
      return loadSettings().then(function () {
        if (!tracker || !settings.hubSession || !settings.hubSession.accessToken) {
          lastState.status = "disconnected";
          lastState.connected = false;
          return { ok: false, status: "disconnected" };
        }
        var pendingCopy = Object.assign({}, trackerRuntime.pendingRecords || {});
        var hasPending = Object.keys(pendingCopy).length > 0;
        var cacheFresh =
          !forceFetch &&
          !hasPending &&
          hubDocCache.records &&
          Date.now() - hubDocCache.fetchedAt < LIBRARY_CACHE_TTL_MS;
        if (cacheFresh) {
          return { ok: true, status: "connected", records: hubDocCache.records };
        }
        return tracker
          .syncLibrary({
            serverUrl: settings.hubServerUrl,
            session: settings.hubSession,
            pendingRecords: pendingCopy,
            cachedVersion: hubDocCache.version,
            cachedRecords: hubDocCache.records,
            onSessionUpdated: function (nextSession) {
              settings.hubSession = nextSession;
              persistSettings();
            },
            fetchImpl: function (url, opts) {
              return fetchWithTimeout(url, opts, REQUEST_TIMEOUT_MS);
            }
          })
          .then(function (res) {
            hubDocCache.version = res.version;
            hubDocCache.records = res.records;
            hubDocCache.fetchedAt = Date.now();
            if (res.flushed) {
              var flushedKeys = Object.keys(pendingCopy);
              for (var i = 0; i < flushedKeys.length; i++) {
                var fk = flushedKeys[i];
                if (trackerRuntime.pendingRecords[fk] === pendingCopy[fk]) {
                  delete trackerRuntime.pendingRecords[fk];
                }
              }
              persistSettings();
            }
            lastState.status = "connected";
            lastState.connected = true;
            lastState.lastError = null;
            return { ok: true, status: "connected", records: res.records };
          })
          .catch(function (err) {
            if (err && err.status === 401) {
              settings.hubSession = null;
              hubDocCache = { version: 0, records: null, fetchedAt: 0 };
              persistSettings();
              lastState.status = "unauthorized";
              lastState.connected = false;
              lastState.lastError = err.message || "Сессия истекла. Войдите снова.";
              return { ok: false, status: "unauthorized" };
            }
            lastState.status = "disconnected";
            lastState.connected = false;
            lastState.lastError = (err && err.message) || "Нет связи с LettHub.";
            return { ok: false, status: "disconnected" };
          });
      });
    });
  }

  function handleHubHeartbeat(payload) {
    return runHubSync(false).then(function (syncRes) {
      var records =
        (syncRes && syncRes.records) ||
        hubDocCache.records ||
        null;
      if (!records || !tracker) {
        return { ok: false, status: lastState.status };
      }
      var outcome = tracker.applyTrackerEvent(
        trackerRuntime,
        records,
        payload,
        Date.now(),
        tracker.DEFAULT_EXCLUDED_SITES
      );
      lastState.lastHeartbeatAt = Date.now();
      if (outcome.ignored) {
        return { ok: true, status: "connected", data: { ignored: true } };
      }
      var delta = Number(payload.deltaSeconds);
      if (outcome.matched && Number.isFinite(delta) && delta > 0) {
        lastState.sessionSeconds += delta;
        lastState.sessionMinutes = Math.round((lastState.sessionSeconds / 60) * 10) / 10;
      }
      if (outcome.matched) {
        lastState.lastMatchedTitle = outcome.matched;
        lastState.lastMatched = true;
      } else if (payload.pageTitle) {
        lastState.lastMatchedTitle = String(payload.pageTitle);
        lastState.lastMatched = false;
      }
      var resolvedSeason = outcome.season || payload.season || null;
      var resolvedEpisode = outcome.episode || payload.episode || null;
      if (resolvedSeason !== null || resolvedEpisode !== null || outcome.matched || payload.pageTitle) {
        lastState.lastSeason = resolvedSeason;
        lastState.lastEpisode = resolvedEpisode;
      }

      if (outcome.shouldFlush) {
        return persistSettings().then(function () {
          return runHubSync(true);
        });
      }
      return { ok: true, status: "connected", data: outcome };
    });
  }

  function sendLocalHeartbeat(payload) {
    var url = normalizeEndpoint(settings.endpoint) + "/v1/tracker/heartbeat";
    return fetchWithTimeout(
      url,
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-LettList-Token": settings.token || ""
        },
        body: JSON.stringify(payload)
      },
      REQUEST_TIMEOUT_MS
    )
      .then(function (res) {
        if (res.status === 401 || res.status === 403) {
          lastState.status = "unauthorized";
          lastState.connected = false;
          lastState.lastError = "Неверный токен";
          return { ok: false, status: "unauthorized" };
        }
        if (!res.ok) {
          lastState.status = "error";
          lastState.connected = false;
          lastState.lastError = "Ошибка сервера (" + res.status + ")";
          return { ok: false, status: "error" };
        }
        return parseJsonSafe(res).then(function (data) {
          lastState.status = "connected";
          lastState.connected = true;
          lastState.lastError = null;
          lastState.lastHeartbeatAt = Date.now();
          if (data && data.ignored === true) {
            return { ok: true, status: "connected", data: data };
          }
          var delta = Number(payload.deltaSeconds);
          if (Number.isFinite(delta) && delta > 0) {
            lastState.sessionSeconds += delta;
            lastState.sessionMinutes = Math.round((lastState.sessionSeconds / 60) * 10) / 10;
          }
          var serverTitle =
            data && typeof data === "object"
              ? data.matchedTitle || data.title || data.itemTitle || data.name || ""
              : "";
          var serverSeason =
            data && typeof data === "object" ? toPositiveInt(data.season, 99) : null;
          var serverEpisode =
            data && typeof data === "object" ? toPositiveInt(data.episode, 9999) : null;
          if (serverTitle) {
            lastState.lastMatchedTitle = String(serverTitle);
            lastState.lastMatched = true;
          } else if (payload.pageTitle) {
            lastState.lastMatchedTitle = String(payload.pageTitle);
            lastState.lastMatched = Boolean(data && data.matched);
          }
          var resolvedSeason = serverSeason || payload.season || null;
          var resolvedEpisode = serverEpisode || payload.episode || null;
          if (resolvedSeason !== null || resolvedEpisode !== null || serverTitle || payload.pageTitle) {
            lastState.lastSeason = resolvedSeason;
            lastState.lastEpisode = resolvedEpisode;
          }
          return { ok: true, status: "connected", data: data };
        });
      })
      .catch(function () {
        lastState.status = "disconnected";
        lastState.connected = false;
        lastState.lastError = "Нет связи с приложением";
        return { ok: false, status: "disconnected" };
      });
  }

  function pingServer() {
    return loadSettings().then(function () {
      if (settings.mode === "letthub") {
        return runHubSync(true);
      }
      var baseUrl = normalizeEndpoint(settings.endpoint);
      return fetchWithTimeout(
        baseUrl + "/v1/tracker/ping",
        {
          method: "GET",
          headers: { "X-LettList-Token": settings.token || "" }
        },
        REQUEST_TIMEOUT_MS
      )
        .then(function (res) {
          if (res.status === 401 || res.status === 403) {
            lastState.status = "unauthorized";
            lastState.connected = false;
            lastState.lastError = "Неверный токен";
            return { ok: false, status: "unauthorized" };
          }
          if (res.ok) {
            lastState.status = "connected";
            lastState.connected = true;
            lastState.lastError = null;
            return { ok: true, status: "connected" };
          }
          lastState.status = "error";
          lastState.connected = false;
          lastState.lastError = "Ошибка сервера (" + res.status + ")";
          return { ok: false, status: "error" };
        })
        .catch(function () {
          lastState.status = "disconnected";
          lastState.connected = false;
          lastState.lastError = "Нет связи с приложением";
          return { ok: false, status: "disconnected" };
        });
    });
  }

  function updateTabHint(tabId, tabUrl, season, episode, source) {
    if (typeof tabId !== "number" || tabId < 0) return;
    var prev = tabHints.get(tabId) || {
      season: null,
      episode: null,
      basePath: "",
      source: "",
      updatedAt: 0
    };
    var basePath = getBasePath(tabUrl) || prev.basePath;
    if (prev.basePath && basePath && prev.basePath !== basePath) {
      prev = { season: null, episode: null, basePath: basePath, source: "", updatedAt: 0 };
    }
    var nextSeason = toPositiveInt(season, 99);
    var nextEpisode = toPositiveInt(episode, 9999);
    var resolvedEpisode = nextEpisode;
    if (!resolvedEpisode) {
      resolvedEpisode = nextSeason && prev.season && nextSeason !== prev.season ? null : prev.episode;
    }
    tabHints.set(tabId, {
      season: nextSeason || prev.season,
      episode: resolvedEpisode,
      basePath: basePath,
      source: source || prev.source,
      updatedAt: Date.now()
    });
  }

  function handleVideoHeartbeat(msg, sender) {
    return loadSettings().then(function () {
      var tab = sender && sender.tab ? sender.tab : null;
      var tabId = tab && typeof tab.id === "number" ? tab.id : -1;
      var pageUrl = (tab && tab.url) || msg.frameUrl || "";
      var pageTitle = (tab && tab.title) || "";
      var frameUrl = msg.frameUrl || pageUrl;

      var hint = tabId >= 0 ? tabHints.get(tabId) : null;
      var pageBasePath = getBasePath(pageUrl);
      if (hint && hint.basePath && pageBasePath && hint.basePath !== pageBasePath) {
        tabHints.delete(tabId);
        hint = null;
      }

      var fromTopUrl = parseEpisodeFromUrl(pageUrl);
      var fromTopTitle = parseEpisodeFromText(pageTitle);
      var frameSeason = toPositiveInt(msg.season, 99);
      var frameEpisode = toPositiveInt(msg.episode, 9999);

      var season = frameSeason || (hint && hint.season) || fromTopUrl.season || fromTopTitle.season || null;
      var episode = frameEpisode || (hint && hint.episode) || fromTopUrl.episode || fromTopTitle.episode || null;

      if (tabId >= 0 && (season || episode)) {
        updateTabHint(tabId, pageUrl, season, episode, "heartbeat");
      }
      if (!settings.enabled) {
        return { ok: false, skipped: true };
      }

      var deltaSeconds = Number(msg.deltaSeconds);
      var currentTime = Number(msg.currentTime);
      var duration = Number(msg.duration);
      var rawRate = Number(msg.playbackRate);

      var payload = {
        pageUrl: pageUrl,
        frameUrl: frameUrl,
        pageTitle: pageTitle,
        season: season,
        episode: episode,
        deltaSeconds: Number.isFinite(deltaSeconds) && deltaSeconds > 0 ? Math.round(deltaSeconds * 100) / 100 : 0,
        playbackRate: Number.isFinite(rawRate) && rawRate > 0 ? Math.max(0.25, Math.min(4, rawRate)) : 1,
        currentTime: Number.isFinite(currentTime) && currentTime >= 0 ? Math.round(currentTime * 10) / 10 : 0,
        duration: Number.isFinite(duration) && duration >= 0 ? Math.round(duration * 10) / 10 : 0,
        ended: Boolean(msg.ended),
        event: typeof msg.event === "string" && msg.event ? msg.event : "heartbeat"
      };

      if (settings.mode === "letthub") {
        return handleHubHeartbeat(payload);
      }
      return sendLocalHeartbeat(payload);
    });
  }

  if (api.tabs && api.tabs.onRemoved) {
    api.tabs.onRemoved.addListener(function (tabId) {
      tabHints.delete(tabId);
    });
  }

  if (api.tabs && api.tabs.onUpdated) {
    api.tabs.onUpdated.addListener(function (tabId, changeInfo, tab) {
      if (!changeInfo || !changeInfo.url) return;
      var existing = tabHints.get(tabId);
      var newBase = getBasePath(changeInfo.url);
      if (existing && existing.basePath && newBase && existing.basePath !== newBase) {
        tabHints.delete(tabId);
      }
      var parsed = parseEpisodeFromUrl(changeInfo.url);
      if (parsed.season || parsed.episode) {
        updateTabHint(tabId, changeInfo.url, parsed.season, parsed.episode, "url");
      } else if (tab && tab.title) {
        var fromTitle = parseEpisodeFromText(tab.title);
        if (fromTitle.season || fromTitle.episode) {
          updateTabHint(tabId, changeInfo.url, fromTitle.season, fromTitle.episode, "title");
        }
      }
    });
  }

  api.runtime.onMessage.addListener(function (msg, sender) {
    if (!msg || typeof msg !== "object" || !msg.type) return undefined;

    if (msg.type === "episode_hint") {
      var tab = sender && sender.tab ? sender.tab : null;
      if (tab && typeof tab.id === "number") {
        updateTabHint(tab.id, tab.url || msg.frameUrl || "", msg.season, msg.episode, msg.source || "click");
      }
      return Promise.resolve({ ok: true });
    }

    if (msg.type === "video_heartbeat") {
      return handleVideoHeartbeat(msg, sender);
    }

    if (msg.type === "get_state") {
      return loadSettings().then(function () {
        return { settings: getPublicSettings(), state: getPublicState() };
      });
    }

    if (msg.type === "ping" || msg.type === "hub_sync") {
      return pingServer().then(function (result) {
        return {
          ok: Boolean(result && result.ok),
          settings: getPublicSettings(),
          state: getPublicState()
        };
      });
    }

    if (msg.type === "set_mode") {
      return saveSettings({ mode: msg.mode === "letthub" ? "letthub" : "local" }).then(function () {
        return pingServer().then(function (result) {
          return {
            ok: Boolean(result && result.ok),
            settings: getPublicSettings(),
            state: getPublicState()
          };
        });
      });
    }

    if (msg.type === "hub_login" || msg.type === "hub_pair") {
      return loadSettings().then(function () {
        if (!tracker) {
          return { ok: false, error: "Модуль LettHub не загружен." };
        }
        var dev = tracker.detectExtensionDevice(settings.hubDeviceId);
        var authPromise =
          msg.type === "hub_pair"
            ? tracker.redeemPairCode(
                settings.hubServerUrl,
                { input: msg.input, device: dev },
                function (u, o) {
                  return fetchWithTimeout(u, o, REQUEST_TIMEOUT_MS);
                }
              )
            : tracker.loginWithPassword(
                settings.hubServerUrl,
                { username: msg.username, password: msg.password, device: dev },
                function (u, o) {
                  return fetchWithTimeout(u, o, REQUEST_TIMEOUT_MS);
                }
              );

        return authPromise
          .then(function (session) {
            settings.mode = "letthub";
            settings.hubServerUrl = session._resolvedServerUrl || settings.hubServerUrl;
            delete session._resolvedServerUrl;
            settings.hubSession = session;
            hubDocCache = { version: 0, records: null, fetchedAt: 0 };
            return persistSettings().then(function () {
              return runHubSync(true).then(function (syncRes) {
                return {
                  ok: Boolean(syncRes && syncRes.ok),
                  settings: getPublicSettings(),
                  state: getPublicState()
                };
              });
            });
          })
          .catch(function (err) {
            return {
              ok: false,
              error: (err && err.message) || "Не удалось войти в LettID.",
              settings: getPublicSettings(),
              state: getPublicState()
            };
          });
      });
    }

    if (msg.type === "hub_logout") {
      return loadSettings().then(function () {
        var prev = settings.hubSession;
        settings.hubSession = null;
        hubDocCache = { version: 0, records: null, fetchedAt: 0 };
        trackerRuntime = { trackedSeconds: {}, episodeSeconds: {}, autoMarkedKeys: new Set(), pendingRecords: {} };
        lastState.status = "disconnected";
        lastState.connected = false;
        lastState.lastError = null;
        return persistSettings().then(function () {
          if (tracker && prev) {
            tracker.logoutSession(settings.hubServerUrl, prev, function (u, o) {
              return fetchWithTimeout(u, o, REQUEST_TIMEOUT_MS);
            });
          }
          return { ok: true, settings: getPublicSettings(), state: getPublicState() };
        });
      });
    }

    if (msg.type === "save_settings") {
      return saveSettings(msg.settings || msg).then(function () {
        if (msg.verify) {
          return pingServer().then(function (result) {
            return {
              ok: Boolean(result && result.ok),
              settings: getPublicSettings(),
              state: getPublicState()
            };
          });
        }
        return { ok: true, settings: getPublicSettings(), state: getPublicState() };
      });
    }

    return undefined;
  });

  loadSettings();
})();
