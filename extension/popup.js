(function () {
  "use strict";

  var api = typeof browser !== "undefined" ? browser : chrome;

  var modeSubtitle = document.getElementById("modeSubtitle");
  var statusBadge = document.getElementById("statusBadge");
  var statusText = document.getElementById("statusText");
  var modeHubBtn = document.getElementById("modeHubBtn");
  var modeLocalBtn = document.getElementById("modeLocalBtn");

  var enabledToggle = document.getElementById("enabledToggle");
  var enabledDesc = document.getElementById("enabledDesc");
  var lastTitle = document.getElementById("lastTitle");
  var lastEpisode = document.getElementById("lastEpisode");
  var sessionMinutes = document.getElementById("sessionMinutes");

  var hubLoggedOutCard = document.getElementById("hubLoggedOutCard");
  var hubConnectedCard = document.getElementById("hubConnectedCard");
  var localCard = document.getElementById("localCard");

  var authPairTab = document.getElementById("authPairTab");
  var authPassTab = document.getElementById("authPassTab");
  var pairFields = document.getElementById("pairFields");
  var passFields = document.getElementById("passFields");
  var pairInput = document.getElementById("pairInput");
  var userInput = document.getElementById("userInput");
  var passInput = document.getElementById("passInput");
  var hubAuthBtn = document.getElementById("hubAuthBtn");
  var hubFeedbackText = document.getElementById("hubFeedbackText");

  var hubDisplayName = document.getElementById("hubDisplayName");
  var hubUsername = document.getElementById("hubUsername");
  var hubSyncBtn = document.getElementById("hubSyncBtn");
  var hubLogoutBtn = document.getElementById("hubLogoutBtn");
  var hubConnectedFeedback = document.getElementById("hubConnectedFeedback");

  var tokenInput = document.getElementById("tokenInput");
  var toggleVisibilityBtn = document.getElementById("toggleVisibilityBtn");
  var saveBtn = document.getElementById("saveBtn");
  var feedbackText = document.getElementById("feedbackText");

  var tokenDirty = false;
  var authMode = "pair";

  function formatMinutes(minutesVal) {
    var mins = Number(minutesVal);
    if (!Number.isFinite(mins) || mins <= 0) return "0 мин";
    return String(Math.round(mins * 10) / 10).replace(".", ",") + " мин";
  }

  function formatEpisodeBadge(season, episode) {
    if (season && episode) return "S" + season + " · E" + episode;
    if (episode) return "Серия " + episode;
    if (season) return "Сезон " + season;
    return "";
  }

  function setFeedback(el, message, kind) {
    el.textContent = message || "";
    el.classList.remove("is-ok", "is-error");
    if (kind === "ok") el.classList.add("is-ok");
    else if (kind === "error") el.classList.add("is-error");
  }

  function renderStatus(status) {
    statusBadge.classList.remove("is-connected", "is-unauthorized");
    if (status === "connected") {
      statusBadge.classList.add("is-connected");
      statusText.textContent = "Подключено";
    } else if (status === "unauthorized") {
      statusBadge.classList.add("is-unauthorized");
      statusText.textContent = "Нужен вход";
    } else {
      statusText.textContent = "Нет связи";
    }
  }

  function renderAuthTab() {
    var isPair = authMode === "pair";
    authPairTab.classList.toggle("is-active", isPair);
    authPassTab.classList.toggle("is-active", !isPair);
    pairFields.classList.toggle("is-hidden", !isPair);
    passFields.classList.toggle("is-hidden", isPair);
    hubAuthBtn.textContent = isPair ? "Подключить по коду" : "Войти через LettID";
  }

  function renderState(data, updateTokenField) {
    if (!data) return;
    var settings = data.settings || {};
    var state = data.state || {};
    var isHub = settings.mode === "letthub";

    modeHubBtn.classList.toggle("is-active", isHub);
    modeLocalBtn.classList.toggle("is-active", !isHub);
    modeSubtitle.textContent = isHub ? "hub.lettcups.top" : "127.0.0.1:4536";

    renderStatus(state.status);
    enabledToggle.checked = settings.enabled !== false;
    enabledDesc.textContent = enabledToggle.checked ? "Активно во всех вкладках" : "На паузе";

    if (updateTokenField && !tokenDirty) {
      tokenInput.value = settings.token || "";
    }

    if (state.lastMatchedTitle) {
      lastTitle.textContent = state.lastMatchedTitle;
      lastTitle.classList.remove("is-empty");
    } else {
      lastTitle.textContent = "Пока ничего не обнаружено";
      lastTitle.classList.add("is-empty");
    }

    var epLabel = formatEpisodeBadge(state.lastSeason, state.lastEpisode);
    if (epLabel) {
      lastEpisode.textContent = epLabel;
      lastEpisode.classList.remove("is-hidden");
    } else {
      lastEpisode.textContent = "";
      lastEpisode.classList.add("is-hidden");
    }
    sessionMinutes.textContent = formatMinutes(state.sessionMinutes);

    localCard.classList.toggle("is-hidden", isHub);
    if (isHub) {
      var connected = Boolean(settings.hubConnected && settings.hubUser);
      hubConnectedCard.classList.toggle("is-hidden", !connected);
      hubLoggedOutCard.classList.toggle("is-hidden", connected);
      if (connected && settings.hubUser) {
        hubDisplayName.textContent = settings.hubUser.displayName || settings.hubUser.username;
        hubUsername.textContent = "@" + (settings.hubUser.username || "");
      }
    } else {
      hubConnectedCard.classList.add("is-hidden");
      hubLoggedOutCard.classList.add("is-hidden");
    }
  }

  function sendRuntimeMessage(message) {
    try {
      return api.runtime.sendMessage(message);
    } catch (err) {
      return Promise.reject(err);
    }
  }

  function handleHubAuth() {
    hubAuthBtn.disabled = true;
    setFeedback(hubFeedbackText, "Подключаюсь…", "");
    var req =
      authMode === "pair"
        ? { type: "hub_pair", input: pairInput.value.trim() }
        : { type: "hub_login", username: userInput.value.trim(), password: passInput.value };
    sendRuntimeMessage(req)
      .then(function (res) {
        renderState(res, false);
        if (res && res.ok) {
          pairInput.value = "";
          passInput.value = "";
          setFeedback(hubFeedbackText, "", "");
          setFeedback(hubConnectedFeedback, "Синхронизация активна", "ok");
        } else {
          setFeedback(hubFeedbackText, (res && res.error) || "Не удалось подключиться", "error");
        }
      })
      .catch(function () {
        setFeedback(hubFeedbackText, "Ошибка подключения", "error");
      })
      .finally(function () {
        hubAuthBtn.disabled = false;
      });
  }

  function handleSaveAndVerify() {
    saveBtn.disabled = true;
    setFeedback(feedbackText, "Проверка соединения...", "");
    sendRuntimeMessage({
      type: "save_settings",
      verify: true,
      settings: { token: tokenInput.value.trim(), enabled: enabledToggle.checked }
    })
      .then(function (res) {
        tokenDirty = false;
        renderState(res, true);
        var status = res && res.state ? res.state.status : "disconnected";
        if (status === "connected") setFeedback(feedbackText, "Сохранено · соединение установлено", "ok");
        else if (status === "unauthorized") setFeedback(feedbackText, "Токен отклонён приложением", "error");
        else setFeedback(feedbackText, "Нет связи с http://127.0.0.1:4536", "error");
      })
      .catch(function () {
        setFeedback(feedbackText, "Не удалось выполнить проверку", "error");
      })
      .finally(function () {
        saveBtn.disabled = false;
      });
  }

  function init() {
    renderAuthTab();

    modeHubBtn.addEventListener("click", function () {
      sendRuntimeMessage({ type: "set_mode", mode: "letthub" }).then(function (res) {
        renderState(res, false);
      });
    });

    modeLocalBtn.addEventListener("click", function () {
      sendRuntimeMessage({ type: "set_mode", mode: "local" }).then(function (res) {
        renderState(res, true);
      });
    });

    authPairTab.addEventListener("click", function () {
      authMode = "pair";
      renderAuthTab();
      setFeedback(hubFeedbackText, "", "");
    });

    authPassTab.addEventListener("click", function () {
      authMode = "pass";
      renderAuthTab();
      setFeedback(hubFeedbackText, "", "");
    });

    hubAuthBtn.addEventListener("click", handleHubAuth);
    hubSyncBtn.addEventListener("click", function () {
      hubSyncBtn.disabled = true;
      setFeedback(hubConnectedFeedback, "Синхронизация…", "");
      sendRuntimeMessage({ type: "hub_sync" })
        .then(function (res) {
          renderState(res, false);
          setFeedback(
            hubConnectedFeedback,
            res && res.ok ? "Синхронизировано" : "Не удалось синхронизироваться",
            res && res.ok ? "ok" : "error"
          );
        })
        .finally(function () {
          hubSyncBtn.disabled = false;
        });
    });

    hubLogoutBtn.addEventListener("click", function () {
      sendRuntimeMessage({ type: "hub_logout" }).then(function (res) {
        renderState(res, false);
        setFeedback(hubConnectedFeedback, "", "");
      });
    });

    tokenInput.addEventListener("input", function () {
      tokenDirty = true;
    });
    enabledToggle.addEventListener("change", function () {
      sendRuntimeMessage({ type: "save_settings", verify: false, settings: { enabled: enabledToggle.checked } }).then(
        function (res) {
          renderState(res, false);
        }
      );
    });
    toggleVisibilityBtn.addEventListener("click", function () {
      var show = tokenInput.type === "password";
      tokenInput.type = show ? "text" : "password";
      toggleVisibilityBtn.textContent = show ? "Скрыть" : "Показать";
    });
    saveBtn.addEventListener("click", handleSaveAndVerify);

    sendRuntimeMessage({ type: "get_state" })
      .then(function (res) {
        renderState(res, true);
        return sendRuntimeMessage({ type: "ping" });
      })
      .then(function (pingRes) {
        if (pingRes) renderState(pingRes, false);
      })
      .catch(function () {
        renderStatus("disconnected");
      });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
