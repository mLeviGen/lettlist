(function () {
  "use strict";

  try {
    if (window.__wqtContentLoaded) {
      return;
    }
    window.__wqtContentLoaded = true;
  } catch (_) {
    return;
  }

  var api = typeof browser !== "undefined" ? browser : (typeof chrome !== "undefined" ? chrome : null);
  if (!api || !api.runtime || !api.runtime.sendMessage) {
    return;
  }

  var isTopFrame = false;
  try {
    isTopFrame = window === window.top;
  } catch (_) {
    isTopFrame = false;
  }

  var HEARTBEAT_INTERVAL_SEC = 15;
  var COMPLETION_THRESHOLD = 0.85;
  var MIN_THRESHOLD_DURATION = 120;
  var MAX_TICK_DELTA_SEC = 5;

  var hookedVideos = new WeakMap();
  var activeVideos = new Set();

  var clickedHint = {
    season: null,
    episode: null,
    url: "",
    updatedAt: 0
  };

  function sendMessageSafe(payload) {
    try {
      var res = api.runtime.sendMessage(payload);
      if (res && typeof res.catch === "function") {
        res.catch(function () {});
      }
    } catch (_) {
      // Ignore messaging errors when extension reloads or context invalidates.
    }
  }

  function toPositiveInt(raw, maxVal) {
    if (raw === null || raw === undefined || raw === "") {
      return null;
    }
    var n = parseInt(String(raw), 10);
    if (!Number.isFinite(n) || n < 1 || n > maxVal) {
      return null;
    }
    return n;
  }

  function safeDecode(str) {
    try {
      return decodeURIComponent(str);
    } catch (_) {
      return str;
    }
  }

  function parseEpisodeFromUrl(urlStr) {
    var result = { season: null, episode: null };
    if (!urlStr || typeof urlStr !== "string") {
      return result;
    }

    var text = safeDecode(urlStr);

    // Pattern like #t:89-s:1-e:3
    var m = text.match(/(?:^|[#&;/?\-])s:(\d{1,2})[-_&/]+e:(\d{1,4})(?:$|[#&;/?\-])/i);
    if (m) {
      result.season = toPositiveInt(m[1], 99);
      result.episode = toPositiveInt(m[2], 9999);
    }

    // Pattern like s01e03, s1e3, s01-e03
    if (!result.season || !result.episode) {
      m = text.match(/(?:^|[^a-z0-9])s(\d{1,2})[._-]?e(\d{1,4})(?:$|[^a-z0-9])/i);
      if (m) {
        if (!result.season) result.season = toPositiveInt(m[1], 99);
        if (!result.episode) result.episode = toPositiveInt(m[2], 9999);
      }
    }

    // Standalone season in query, hash, or path
    if (!result.season) {
      m =
        text.match(/(?:[?&#;]|^)season[=:](\d{1,2})(?:[&#;\-/]|$)/i) ||
        text.match(/(?:[#&;\-])s:(\d{1,2})(?:[#&;\-/]|$)/i) ||
        text.match(/(?:\/|-)season[-_/](\d{1,2})(?:[/?#.-]|$)/i) ||
        text.match(/(?:\/|-)sezon[-_/](\d{1,2})(?:[/?#.-]|$)/i) ||
        text.match(/(?:\/|-)(\d{1,2})-sezon(?:[/?#.-]|$)/i);
      if (m) {
        result.season = toPositiveInt(m[1], 99);
      }
    }

    // Standalone episode in query, hash, or path
    if (!result.episode) {
      m =
        text.match(/(?:[?&#;]|^)(?:episode|ep|seria|seriya)[=:](\d{1,4})(?:[&#;\-/]|$)/i) ||
        text.match(/(?:[#&;\-])e:(\d{1,4})(?:[#&;\-/]|$)/i) ||
        text.match(/(?:\/|-)(?:episode|seriya|seria|ep)[-_/](\d{1,4})(?:[/?#.-]|$)/i) ||
        text.match(/(?:\/|-)(\d{1,4})-(?:seriya|seria|episode)(?:[/?#.-]|$)/i);
      if (m) {
        result.episode = toPositiveInt(m[1], 9999);
      }
    }

    return result;
  }

  function parseEpisodeFromText(rawText) {
    var result = { season: null, episode: null };
    if (!rawText || typeof rawText !== "string") {
      return result;
    }

    var text = rawText.replace(/\s+/g, " ").trim();
    if (!text) {
      return result;
    }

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
      if (m) {
        result.season = toPositiveInt(m[1], 99);
      }
    }

    if (!result.episode) {
      m =
        text.match(/(\d{1,4})\s*(?:сери[яию]?|сер\.?)/i) ||
        text.match(/(?:сери[яию]|сер\.?)\s*[#№:-]?\s*(\d{1,4})/i) ||
        text.match(/(?:episode|ep\.?)\s*[#№:-]?\s*(\d{1,4})/i) ||
        text.match(/(\d{1,4})\s*(?:episode|ep\.?)\b/i);
      if (m) {
        result.episode = toPositiveInt(m[1], 9999);
      }
    }

    return result;
  }

  function extractFromDataset(el) {
    var result = { season: null, episode: null };
    if (!el || !el.getAttribute) {
      return result;
    }

    var seasonAttrs = ["data-season", "data-season-id", "data-season_id", "data-sezon"];
    var episodeAttrs = ["data-episode", "data-episode-id", "data-episode_id", "data-ep", "data-seria", "data-seriya"];

    for (var i = 0; i < seasonAttrs.length; i++) {
      var sv = toPositiveInt(el.getAttribute(seasonAttrs[i]), 99);
      if (sv) {
        result.season = sv;
        break;
      }
    }

    for (var j = 0; j < episodeAttrs.length; j++) {
      var ev = toPositiveInt(el.getAttribute(episodeAttrs[j]), 9999);
      if (ev) {
        result.episode = ev;
        break;
      }
    }

    return result;
  }

  function detectFromSelects() {
    var result = { season: null, episode: null };
    try {
      var selects = document.querySelectorAll("select");
      var limit = Math.min(selects.length, 10);
      for (var i = 0; i < limit; i++) {
        var sel = selects[i];
        var opt = sel.options && sel.selectedIndex >= 0 ? sel.options[sel.selectedIndex] : null;
        if (!opt) continue;

        var optText = (opt.textContent || "").trim();
        var fromText = parseEpisodeFromText(optText);
        if (fromText.season && !result.season) result.season = fromText.season;
        if (fromText.episode && !result.episode) result.episode = fromText.episode;

        var fromData = extractFromDataset(opt);
        if (fromData.season && !result.season) result.season = fromData.season;
        if (fromData.episode && !result.episode) result.episode = fromData.episode;

        var descriptor = ((sel.name || "") + " " + (sel.id || "") + " " + (sel.className || "")).toLowerCase();
        if (!result.episode && /(?:episode|seria|seriya|ep\b)/.test(descriptor)) {
          var epNum = toPositiveInt(optText.match(/^\s*(\d{1,4})\s*$/) ? optText : opt.value, 9999);
          if (epNum) result.episode = epNum;
        }
        if (!result.season && /(?:season|sezon)/.test(descriptor)) {
          var sNum = toPositiveInt(optText.match(/^\s*(\d{1,2})\s*$/) ? optText : opt.value, 99);
          if (sNum) result.season = sNum;
        }
      }
    } catch (_) {
      // Ignore DOM access errors.
    }
    return result;
  }

  function detectEpisode() {
    var href = "";
    var title = "";
    try {
      href = window.location.href || "";
      title = document.title || "";
    } catch (_) {}

    var fromUrl = parseEpisodeFromUrl(href);
    var fromSelect = detectFromSelects();
    var fromTitle = parseEpisodeFromText(title);

    var useClickHint = clickedHint.updatedAt > 0 && clickedHint.url === href;

    var season =
      (useClickHint && clickedHint.season) ||
      fromUrl.season ||
      fromSelect.season ||
      fromTitle.season ||
      clickedHint.season ||
      null;

    var episode =
      (useClickHint && clickedHint.episode) ||
      fromUrl.episode ||
      fromSelect.episode ||
      fromTitle.episode ||
      clickedHint.episode ||
      null;

    return {
      season: season,
      episode: episode
    };
  }

  function emitEpisodeHint(season, episode, source) {
    if (!season && !episode) {
      return;
    }
    var href = "";
    var title = "";
    try {
      href = window.location.href || "";
      title = document.title || "";
    } catch (_) {}

    sendMessageSafe({
      type: "episode_hint",
      frameUrl: href,
      pageTitle: isTopFrame ? title : "",
      isTop: isTopFrame,
      season: season || null,
      episode: episode || null,
      source: source || "detect"
    });
  }

  function updateClickedHint(season, episode) {
    if (!season && !episode) {
      return;
    }
    var href = "";
    try {
      href = window.location.href || "";
    } catch (_) {}

    if (season) {
      if (clickedHint.season && clickedHint.season !== season && !episode) {
        clickedHint.episode = null;
      }
      clickedHint.season = season;
    }
    if (episode) {
      clickedHint.episode = episode;
    }
    clickedHint.url = href;
    clickedHint.updatedAt = Date.now();

    emitEpisodeHint(clickedHint.season, clickedHint.episode, "click");
  }

  function onDocumentClick(event) {
    try {
      var target = event && event.target;
      if (!target || target.nodeType !== 1) {
        return;
      }

      var season = null;
      var episode = null;
      var node = target;

      for (var depth = 0; depth < 4 && node && node.nodeType === 1; depth++) {
        var ds = extractFromDataset(node);
        if (ds.season && !season) season = ds.season;
        if (ds.episode && !episode) episode = ds.episode;

        var labelParts = [];
        var aria = node.getAttribute("aria-label");
        var titleAttr = node.getAttribute("title");
        if (aria) labelParts.push(aria);
        if (titleAttr) labelParts.push(titleAttr);

        var tag = (node.tagName || "").toUpperCase();
        var isControl =
          tag === "BUTTON" ||
          tag === "A" ||
          tag === "LI" ||
          tag === "OPTION" ||
          tag === "SPAN" ||
          tag === "DIV" ||
          node.getAttribute("role") === "button" ||
          node.getAttribute("role") === "option" ||
          node.getAttribute("role") === "tab";

        if (isControl) {
          var txt = (node.textContent || "").trim();
          if (txt && txt.length <= 80) {
            labelParts.push(txt);
          }
        }

        if (labelParts.length > 0) {
          var parsed = parseEpisodeFromText(labelParts.join(" "));
          if (parsed.season && !season) season = parsed.season;
          if (parsed.episode && !episode) episode = parsed.episode;
        }

        if (season || episode) {
          break;
        }
        node = node.parentElement;
      }

      if (season || episode) {
        updateClickedHint(season, episode);
      }
    } catch (_) {
      // Never interfere with page click handling.
    }
  }

  function onDocumentChange(event) {
    try {
      var sel = event && event.target;
      if (!sel || (sel.tagName || "").toUpperCase() !== "SELECT") {
        return;
      }
      var opt = sel.options && sel.selectedIndex >= 0 ? sel.options[sel.selectedIndex] : null;
      if (!opt) {
        return;
      }

      var optText = (opt.textContent || "").trim();
      var parsed = parseEpisodeFromText(optText);
      var ds = extractFromDataset(opt);

      var season = ds.season || parsed.season || null;
      var episode = ds.episode || parsed.episode || null;

      var descriptor = ((sel.name || "") + " " + (sel.id || "") + " " + (sel.className || "")).toLowerCase();
      if (!episode && /(?:episode|seria|seriya|ep\b)/.test(descriptor)) {
        episode = toPositiveInt(optText.match(/^\s*(\d{1,4})\s*$/) ? optText : opt.value, 9999);
      }
      if (!season && /(?:season|sezon)/.test(descriptor)) {
        season = toPositiveInt(optText.match(/^\s*(\d{1,2})\s*$/) ? optText : opt.value, 99);
      }

      if (season || episode) {
        updateClickedHint(season, episode);
      }
    } catch (_) {}
  }

  function flushHeartbeat(video, state, eventName) {
    try {
      var delta = Math.round(state.accumulated * 100) / 100;
      state.accumulated = 0;

      var currentTime = Number.isFinite(video.currentTime) ? Math.round(video.currentTime * 10) / 10 : 0;
      var duration = Number.isFinite(video.duration) ? Math.round(video.duration * 10) / 10 : 0;
      var rawRate = Number(video.playbackRate);
      var rate = Number.isFinite(rawRate) && rawRate > 0 ? Math.max(0.25, Math.min(4, rawRate)) : 1;
      var ep = detectEpisode();
      var frameUrl = "";
      try {
        frameUrl = window.location.href || "";
      } catch (_) {}

      sendMessageSafe({
        type: "video_heartbeat",
        frameUrl: frameUrl,
        currentTime: currentTime,
        duration: duration,
        deltaSeconds: delta,
        playbackRate: rate,
        ended: Boolean(video.ended || eventName === "ended"),
        event: eventName,
        season: ep.season,
        episode: ep.episode
      });
    } catch (_) {}
  }

  function hookVideo(video) {
    try {
      if (!video || video.nodeType !== 1 || hookedVideos.has(video)) {
        return;
      }

      var state = {
        lastTime: null,
        accumulated: 0,
        thresholdSent: false,
        lastSrc: video.currentSrc || video.src || ""
      };
      hookedVideos.set(video, state);
      activeVideos.forEach(function (v) {
        if (!v.isConnected) {
          activeVideos.delete(v);
        }
      });
      activeVideos.add(video);

      function resetForNewSource() {
        var currentSrc = video.currentSrc || video.src || "";
        if (currentSrc !== state.lastSrc) {
          state.lastSrc = currentSrc;
          state.thresholdSent = false;
          state.lastTime = null;
        }
      }

      video.addEventListener("loadedmetadata", function () {
        try {
          state.thresholdSent = false;
          state.lastSrc = video.currentSrc || video.src || "";
          state.lastTime = Number.isFinite(video.currentTime) ? video.currentTime : null;
        } catch (_) {}
      });

      video.addEventListener("emptied", function () {
        try {
          if (state.accumulated >= 1) {
            flushHeartbeat(video, state, "pause");
          }
          state.lastTime = null;
          state.thresholdSent = false;
          state.lastSrc = "";
        } catch (_) {}
      });

      video.addEventListener("seeking", function () {
        try {
          state.lastTime = null;
        } catch (_) {}
      });

      video.addEventListener("play", function () {
        try {
          resetForNewSource();
          state.lastTime = Number.isFinite(video.currentTime) ? video.currentTime : null;
          flushHeartbeat(video, state, "play");
        } catch (_) {}
      });

      video.addEventListener("pause", function () {
        try {
          if (!video.ended) {
            flushHeartbeat(video, state, "pause");
          }
          state.lastTime = null;
        } catch (_) {}
      });

      video.addEventListener("ended", function () {
        try {
          flushHeartbeat(video, state, "ended");
          state.lastTime = null;
        } catch (_) {}
      });

      video.addEventListener("timeupdate", function () {
        try {
          if (video.paused || video.ended || video.readyState < 2) {
            state.lastTime = null;
            return;
          }

          resetForNewSource();

          var now = video.currentTime;
          if (!Number.isFinite(now)) {
            return;
          }

          // Detect restart / new episode loaded into same video element via MSE.
          if (state.lastTime !== null && state.lastTime > 30 && now < 2) {
            state.thresholdSent = false;
            state.lastTime = now;
            return;
          }

          if (state.lastTime !== null) {
            var dt = now - state.lastTime;
            var rawRate = Number(video.playbackRate);
            var rate = Number.isFinite(rawRate) && rawRate > 0 ? Math.max(0.25, Math.min(4, rawRate)) : 1;
            var maxDelta = MAX_TICK_DELTA_SEC * Math.max(1, rate);
            if (dt > 0 && dt < maxDelta) {
              state.accumulated += dt / rate;
            }
          }
          state.lastTime = now;

          var duration = Number.isFinite(video.duration) ? video.duration : 0;
          if (
            !state.thresholdSent &&
            duration >= MIN_THRESHOLD_DURATION &&
            now / duration >= COMPLETION_THRESHOLD
          ) {
            state.thresholdSent = true;
            flushHeartbeat(video, state, "threshold");
            return;
          }

          if (state.accumulated >= HEARTBEAT_INTERVAL_SEC) {
            flushHeartbeat(video, state, "heartbeat");
          }
        } catch (_) {}
      });
    } catch (_) {}
  }

  function scanForVideos(root) {
    try {
      if (!root) return;
      if (root.nodeType === 1 && (root.tagName || "").toUpperCase() === "VIDEO") {
        hookVideo(root);
      }
      if (root.querySelectorAll) {
        var list = root.querySelectorAll("video");
        for (var i = 0; i < list.length; i++) {
          hookVideo(list[i]);
        }
      }
    } catch (_) {}
  }

  function emitInitialHint() {
    try {
      var ep = detectEpisode();
      if (ep.season || ep.episode) {
        emitEpisodeHint(ep.season, ep.episode, "initial");
      }
    } catch (_) {}
  }

  try {
    document.addEventListener("click", onDocumentClick, true);
    document.addEventListener("change", onDocumentChange, true);

    window.addEventListener("hashchange", function () {
      try {
        var ep = parseEpisodeFromUrl(window.location.href || "");
        if (ep.season || ep.episode) {
          emitEpisodeHint(ep.season, ep.episode, "url");
        }
      } catch (_) {}
    });

    window.addEventListener("popstate", function () {
      try {
        var ep = parseEpisodeFromUrl(window.location.href || "");
        if (ep.season || ep.episode) {
          emitEpisodeHint(ep.season, ep.episode, "url");
        }
      } catch (_) {}
    });

    window.addEventListener("pagehide", function () {
      try {
        activeVideos.forEach(function (video) {
          var state = hookedVideos.get(video);
          if (state && state.accumulated >= 1) {
            flushHeartbeat(video, state, "pause");
          }
        });
      } catch (_) {}
    });

    scanForVideos(document);
    emitInitialHint();

    var observerTarget = document.documentElement || document.body;
    if (observerTarget && typeof MutationObserver !== "undefined") {
      var observer = new MutationObserver(function (mutations) {
        try {
          for (var i = 0; i < mutations.length; i++) {
            var added = mutations[i].addedNodes;
            if (!added || added.length === 0) continue;
            for (var j = 0; j < added.length; j++) {
              var node = added[j];
              if (node && node.nodeType === 1) {
                scanForVideos(node);
              }
            }
          }
        } catch (_) {}
      });
      observer.observe(observerTarget, { childList: true, subtree: true });
    }
  } catch (_) {}
})();
