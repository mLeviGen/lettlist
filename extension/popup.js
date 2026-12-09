(function () {
  "use strict";

  var api = typeof browser !== "undefined" ? browser : chrome;

  var statusBadge = document.getElementById("statusBadge");
  var statusText = document.getElementById("statusText");
  var enabledToggle = document.getElementById("enabledToggle");
  var enabledDesc = document.getElementById("enabledDesc");
  var lastTitle = document.getElementById("lastTitle");
  var lastEpisode = document.getElementById("lastEpisode");
  var sessionMinutes = document.getElementById("sessionMinutes");
  var tokenInput = document.getElementById("tokenInput");
  var toggleVisibilityBtn = document.getElementById("toggleVisibilityBtn");
  var saveBtn = document.getElementById("saveBtn");
  var feedbackText = document.getElementById("feedbackText");

  var tokenDirty = false;

  function formatMinutes(minutesVal) {
    var mins = Number(minutesVal);
    if (!Number.isFinite(mins) || mins <= 0) {
      return "0 мин";
    }
    var rounded = Math.round(mins * 10) / 10;
    return String(rounded).replace(".", ",") + " мин";
  }

  function formatEpisodeBadge(season, episode) {
    if (season && episode) {
      return "S" + season + " · E" + episode;
    }
    if (episode) {
      return "Серия " + episode;
    }
    if (season) {
      return "Сезон " + season;
    }
    return "";
  }

  function setFeedback(message, kind) {
    feedbackText.textContent = message || "";
    feedbackText.classList.remove("is-ok", "is-error");
    if (kind === "ok") {
      feedbackText.classList.add("is-ok");
    } else if (kind === "error") {
      feedbackText.classList.add("is-error");
    }
  }

  function renderStatus(status) {
    statusBadge.classList.remove("is-connected", "is-unauthorized");

    if (status === "connected") {
      statusBadge.classList.add("is-connected");
      statusText.textContent = "Подключено";
    } else if (status === "unauthorized") {
      statusBadge.classList.add("is-unauthorized");
      statusText.textContent = "Неверный токен";
    } else {
      statusText.textContent = "Нет связи";
    }
  }

  function renderEnabled(enabled) {
    enabledToggle.checked = Boolean(enabled);
    enabledDesc.textContent = enabled ? "Активно во всех вкладках" : "На паузе";
  }

  function renderState(data, updateTokenField) {
    if (!data) {
      return;
    }

    var settings = data.settings || {};
    var state = data.state || {};

    renderStatus(state.status);
    renderEnabled(settings.enabled !== false);

    if (updateTokenField && !tokenDirty) {
      tokenInput.value = settings.token || "";
    }

    if (state.lastMatchedTitle) {
      lastTitle.textContent = state.lastMatchedTitle;
      lastTitle.title = state.lastMatchedTitle;
      lastTitle.classList.remove("is-empty");
    } else {
      lastTitle.textContent = "Пока ничего не обнаружено";
      lastTitle.removeAttribute("title");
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
  }

  function sendRuntimeMessage(message) {
    try {
      return api.runtime.sendMessage(message);
    } catch (err) {
      return Promise.reject(err);
    }
  }

  function handleSaveAndVerify() {
    var token = tokenInput.value.trim();
    saveBtn.disabled = true;
    setFeedback("Проверка соединения...", "");

    sendRuntimeMessage({
      type: "save_settings",
      verify: true,
      settings: {
        token: token,
        enabled: enabledToggle.checked
      }
    })
      .then(function (res) {
        tokenDirty = false;
        renderState(res, true);

        var status = res && res.state ? res.state.status : "disconnected";
        if (status === "connected") {
          setFeedback("Сохранено · соединение установлено", "ok");
        } else if (status === "unauthorized") {
          setFeedback("Токен отклонён приложением", "error");
        } else {
          setFeedback("Нет связи с http://127.0.0.1:4536", "error");
        }
      })
      .catch(function () {
        setFeedback("Не удалось выполнить проверку", "error");
      })
      .finally(function () {
        saveBtn.disabled = false;
      });
  }

  function handleToggleChange() {
    var nextEnabled = enabledToggle.checked;
    renderEnabled(nextEnabled);

    sendRuntimeMessage({
      type: "save_settings",
      verify: false,
      settings: {
        enabled: nextEnabled
      }
    })
      .then(function (res) {
        renderState(res, false);
      })
      .catch(function () {});
  }

  function handleToggleVisibility() {
    if (tokenInput.type === "password") {
      tokenInput.type = "text";
      toggleVisibilityBtn.textContent = "Скрыть";
    } else {
      tokenInput.type = "password";
      toggleVisibilityBtn.textContent = "Показать";
    }
  }

  function init() {
    tokenInput.addEventListener("input", function () {
      tokenDirty = true;
    });

    tokenInput.addEventListener("keydown", function (event) {
      if (event.key === "Enter") {
        event.preventDefault();
        handleSaveAndVerify();
      }
    });

    enabledToggle.addEventListener("change", handleToggleChange);
    toggleVisibilityBtn.addEventListener("click", handleToggleVisibility);
    saveBtn.addEventListener("click", handleSaveAndVerify);

    sendRuntimeMessage({ type: "get_state" })
      .then(function (res) {
        renderState(res, true);
        return sendRuntimeMessage({ type: "ping" });
      })
      .then(function (pingRes) {
        if (pingRes) {
          renderState(pingRes, false);
        }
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
