(() => {
  // Tauri bridge (absent when index.html is previewed in a normal browser).
  const tauriCore = window.__TAURI__?.core;
  const isTauri = typeof tauriCore?.invoke === "function";

  function invoke(cmd, args) {
    if (!isTauri) return Promise.reject(new Error("Tauri is not available"));
    return tauriCore.invoke(cmd, args);
  }

  let activePort = 4000;
  let apiBase = "http://127.0.0.1:4000";
  const MAX_ACTIVE_REACTIONS = 120;
  const STORAGE_KEY = "beampop.config.v1";
  const HUD_STORAGE_KEY = "beampop.hud.v1";
  const DISPLAY_STORAGE_KEY = "beampop.display.v1";
  const MONITOR_STORAGE_KEY = "beampop.monitor.v1";

  const DISPLAY_STYLES = ["float", "fall-pile", "corners", "horizontal", "fountain", "random-pop"];

  const DEFAULT_DISPLAY_SETTINGS = {
    style: "float",
    floatHeightVh: 95,
    pileStaySec: 6,
    popDurationSec: 3,
    horizontalBand: "all",
    speed: "normal"
  };

  const SPEED_MULTIPLIERS = {
    slow: 1.45,
    normal: 1.0,
    fast: 0.65
  };

  const HUD_POS_LABELS = {
    "top-left": "左上",
    "top-right": "右上",
    "bottom-left": "左下",
    "bottom-right": "右下"
  };

  const DEFAULT_HUD_SETTINGS = {
    mode: "qr",
    lastVisibleMode: "qr",
    position: "top-right",
    customPos: null
  };

  const PRESET_EMOJIS = [
    "🎉", "✨", "💖", "🚀", "🌟", "🙌", "😮", "😂",
    "🙋‍♂️", "👀", "💯", "🥳", "🫶", "⚡", "🤔", "👏",
    "💡", "❓", "🔥", "👍"
  ];

  const DEFAULT_CONFIG = {
    reactions: [
      { id: "clap", label: "拍手", kind: "emoji", value: "👏" },
      { id: "idea", label: "なるほど", kind: "emoji", value: "💡" },
      { id: "question", label: "質問・むずかしい", kind: "emoji", value: "❓" },
      { id: "fire", label: "熱い", kind: "emoji", value: "🔥" },
      { id: "good", label: "いいね", kind: "emoji", value: "👍" }
    ],
    allow_text: true,
    max_text_length: 40
  };

  // Overlay & HUD elements
  const stageEl = document.getElementById("reaction-stage");
  const hudEl = document.getElementById("hud");
  const qrContainerEl = document.getElementById("qr-container");
  const lanUrlEl = document.getElementById("lan-url");
  const studentCountEl = document.getElementById("student-count");
  const wsDotEl = document.getElementById("ws-dot");
  const hudStatusEl = document.getElementById("hud-status");
  const hudHintEl = document.getElementById("hud-hint");

  const IS_MAC = /mac/i.test(navigator.userAgentData?.platform || navigator.platform || "");
  // Must match SHORTCUT_MODIFIERS in src-tauri/src/lib.rs.
  const SHORTCUT_MOD = IS_MAC ? "⌃⌥⌘" : "Ctrl+Alt+Shift+";
  // Consecutive /api/info failures before the HUD tells the instructor the
  // server is unreachable (bootstrap polls every 600ms, so ~3s at startup).
  const SERVER_OFFLINE_NOTICE_AFTER = 5;

  // Settings & Logs elements
  const settingsBackdropEl = document.getElementById("settings-backdrop");
  const settingsCloseBtn = document.getElementById("settings-close-btn");
  const monitorSelectEl = document.getElementById("monitor-select");
  const refreshMonitorsBtn = document.getElementById("refresh-monitors-btn");
  const applyMonitorBtn = document.getElementById("apply-monitor-btn");
  const modalTabGroupEl = document.getElementById("modal-tab-group");
  const logCountBadgeEl = document.getElementById("log-count-badge");
  const systemErrBadgeEl = document.getElementById("system-err-badge");
  const settingsTabBodyEl = document.getElementById("settings-tab-body");
  const logsTabBodyEl = document.getElementById("logs-tab-body");
  const systemTabBodyEl = document.getElementById("system-tab-body");
  const settingsFooterEl = document.getElementById("settings-footer");
  const systemServerStatusEl = document.getElementById("system-server-status");
  const systemRefreshBtn = document.getElementById("system-refresh-btn");
  const systemCopyBtn = document.getElementById("system-copy-btn");
  const systemRestartBtn = document.getElementById("system-restart-btn");
  const systemOpenDirBtn = document.getElementById("system-open-dir-btn");
  const systemClearBtn = document.getElementById("system-clear-btn");
  const systemMetaBarEl = document.getElementById("system-meta-bar");
  const systemLogListEl = document.getElementById("system-log-list");
  const updateSectionEl = document.getElementById("update-section");
  const appVersionLabelEl = document.getElementById("app-version-label");
  const updateStatusTextEl = document.getElementById("update-status-text");
  const checkUpdateBtn = document.getElementById("check-update-btn");
  const installUpdateBtn = document.getElementById("install-update-btn");
  const updateProgressWrapEl = document.getElementById("update-progress-wrap");
  const updateProgressBarEl = document.getElementById("update-progress-bar");
  const updateProgressLabelEl = document.getElementById("update-progress-label");
  const updateNotesEl = document.getElementById("update-notes");
  const settingsDownloadCsvBtn = document.getElementById("settings-download-csv-btn");
  const settingsOpenLogDirBtn = document.getElementById("settings-open-log-dir-btn");
  const settingsViewLogsBtn = document.getElementById("settings-view-logs-btn");
  const settingsLogFilePathEl = document.getElementById("settings-log-file-path");
  const logFilterGroupEl = document.getElementById("log-filter-group");
  const logSearchInput = document.getElementById("log-search-input");
  const logsDownloadCsvBtn = document.getElementById("logs-download-csv-btn");
  const logsOpenDirBtn = document.getElementById("logs-open-dir-btn");
  const logsClearBtn = document.getElementById("logs-clear-btn");
  const logsMetaBarEl = document.getElementById("logs-meta-bar");
  const logListEl = document.getElementById("log-list");
  const hudModeGroupEl = document.getElementById("hud-mode-group");
  const hudPositionGroupEl = document.getElementById("hud-position-group");
  const hudDragModeBtn = document.getElementById("hud-drag-mode-btn");
  const hudPositionStatusEl = document.getElementById("hud-position-status");
  const positionModeBarEl = document.getElementById("position-mode-bar");
  const positionCancelBtn = document.getElementById("position-cancel-btn");
  const positionDoneBtn = document.getElementById("position-done-btn");
  const displayStyleGroupEl = document.getElementById("display-style-group");
  const testDisplayStyleBtn = document.getElementById("test-display-style-btn");
  const displayFloatHeightInput = document.getElementById("display-float-height");
  const displayFloatHeightValEl = document.getElementById("display-float-height-val");
  const displayPileStayInput = document.getElementById("display-pile-stay");
  const displayPileStayValEl = document.getElementById("display-pile-stay-val");
  const displayPopDurationInput = document.getElementById("display-pop-duration");
  const displayPopDurationValEl = document.getElementById("display-pop-duration-val");
  const displayHorizontalBandEl = document.getElementById("display-horizontal-band");
  const displaySpeedGroupEl = document.getElementById("display-speed-group");
  const reactionListEl = document.getElementById("reaction-list");
  const addReactionBtn = document.getElementById("add-reaction-btn");
  const presetChipsEl = document.getElementById("preset-chips");
  const allowTextCheckbox = document.getElementById("allow-text-checkbox");
  const maxTextLengthInput = document.getElementById("max-text-length");
  const testTextInput = document.getElementById("test-text-input");
  const testTextBtn = document.getElementById("test-text-btn");
  const resetDefaultsBtn = document.getElementById("reset-defaults-btn");
  const saveSettingsBtn = document.getElementById("save-settings-btn");
  const settingsToastEl = document.getElementById("settings-toast");

  let ws = null;
  let wsUrl = "ws://127.0.0.1:4000/ws/host";
  let reconnectDelay = 1000;
  let reconnectTimer = null;
  let pingTimer = null;
  let renderedUrl = null;
  let settingsOpen = false;
  let activeModalTab = "settings";
  let sessionLogs = [];
  let sessionLogFile = null;
  let systemLogLines = [];
  let systemLogFile = "";
  let serverOnline = false;
  let serverFailStreak = 0;
  let logFilter = "all";
  let logSearchQuery = "";
  let positionMode = false;
  let positionSnapshot = null;
  let pendingCustomPos = null;
  let isDraggingHud = false;
  let dragPointerId = null;
  let dragOffsetX = 0;
  let dragOffsetY = 0;
  let dragHudWidth = 0;
  let dragHudHeight = 0;
  let activeEmojiInput = null;
  let toastTimer = null;

  let draftConfig = cloneConfig(loadSavedConfig() || DEFAULT_CONFIG);
  let hudSettings = loadHudSettings();
  let displaySettings = loadDisplaySettings();

  function cloneConfig(cfg) {
    return JSON.parse(JSON.stringify(cfg));
  }

  function loadDisplaySettings() {
    try {
      const raw = localStorage.getItem(DISPLAY_STORAGE_KEY);
      if (!raw) return { ...DEFAULT_DISPLAY_SETTINGS };
      const parsed = JSON.parse(raw);
      const style = DISPLAY_STYLES.includes(parsed?.style) ? parsed.style : "float";
      const floatHeightVh = Number.isFinite(parsed?.floatHeightVh)
        ? Math.min(95, Math.max(15, Math.round(parsed.floatHeightVh)))
        : 95;
      const pileStaySec = Number.isFinite(parsed?.pileStaySec)
        ? Math.min(30, Math.max(1, Math.round(parsed.pileStaySec)))
        : 6;
      const popDurationSec = Number.isFinite(parsed?.popDurationSec)
        ? Math.min(10, Math.max(1.5, Math.round(parsed.popDurationSec * 2) / 2))
        : 3;
      const horizontalBand = ["all", "top", "bottom"].includes(parsed?.horizontalBand)
        ? parsed.horizontalBand
        : "all";
      const speed = ["slow", "normal", "fast"].includes(parsed?.speed)
        ? parsed.speed
        : "normal";
      return { style, floatHeightVh, pileStaySec, popDurationSec, horizontalBand, speed };
    } catch (_err) {
      return { ...DEFAULT_DISPLAY_SETTINGS };
    }
  }

  function persistDisplaySettings() {
    try {
      localStorage.setItem(DISPLAY_STORAGE_KEY, JSON.stringify(displaySettings));
    } catch (_err) {
      // Ignore quota errors
    }
  }

  function renderDisplaySettingsControls() {
    if (displayStyleGroupEl) {
      displayStyleGroupEl.querySelectorAll("[data-display-style]").forEach((btn) => {
        btn.setAttribute("aria-checked", String(btn.dataset.displayStyle === displaySettings.style));
      });
    }

    document.querySelectorAll(".display-param-row[data-for-styles]").forEach((row) => {
      const styles = (row.dataset.forStyles || "").split(/\s+/);
      row.classList.toggle("hidden", !styles.includes(displaySettings.style));
    });

    if (displayFloatHeightInput && displayFloatHeightValEl) {
      displayFloatHeightInput.value = String(displaySettings.floatHeightVh);
      displayFloatHeightValEl.textContent = `${displaySettings.floatHeightVh}%`;
    }

    if (displayPileStayInput && displayPileStayValEl) {
      displayPileStayInput.value = String(displaySettings.pileStaySec);
      displayPileStayValEl.textContent = `${displaySettings.pileStaySec}秒`;
    }

    if (displayPopDurationInput && displayPopDurationValEl) {
      displayPopDurationInput.value = String(displaySettings.popDurationSec);
      displayPopDurationValEl.textContent = `${displaySettings.popDurationSec.toFixed(1)}秒`;
    }

    if (displayHorizontalBandEl) {
      displayHorizontalBandEl.querySelectorAll("[data-h-band]").forEach((btn) => {
        btn.setAttribute("aria-checked", String(btn.dataset.hBand === displaySettings.horizontalBand));
      });
    }

    if (displaySpeedGroupEl) {
      displaySpeedGroupEl.querySelectorAll("[data-speed]").forEach((btn) => {
        btn.setAttribute("aria-checked", String(btn.dataset.speed === displaySettings.speed));
      });
    }
  }

  function loadHudSettings() {
    try {
      const raw = localStorage.getItem(HUD_STORAGE_KEY);
      if (!raw) return { ...DEFAULT_HUD_SETTINGS };
      const parsed = JSON.parse(raw);
      const mode = ["qr", "url", "hidden"].includes(parsed?.mode) ? parsed.mode : "qr";
      const lastVisibleMode = ["qr", "url"].includes(parsed?.lastVisibleMode)
        ? parsed.lastVisibleMode
        : (mode === "url" ? "url" : "qr");
      const position = ["top-left", "top-right", "bottom-left", "bottom-right", "custom"].includes(parsed?.position)
        ? parsed.position
        : "top-right";
      const customPos =
        parsed?.customPos &&
        Number.isFinite(parsed.customPos.x) &&
        Number.isFinite(parsed.customPos.y)
          ? { x: Math.round(parsed.customPos.x), y: Math.round(parsed.customPos.y) }
          : null;
      return {
        mode,
        lastVisibleMode,
        position: position === "custom" && !customPos ? "top-right" : position,
        customPos
      };
    } catch (_err) {
      return { ...DEFAULT_HUD_SETTINGS };
    }
  }

  function persistHudSettings() {
    try {
      localStorage.setItem(HUD_STORAGE_KEY, JSON.stringify(hudSettings));
    } catch (_err) {
      // Ignore quota errors
    }
  }

  function clampHudPosition(x, y, width, height) {
    const margin = 8;
    const maxX = Math.max(margin, window.innerWidth - width - margin);
    const maxY = Math.max(margin, window.innerHeight - height - margin);
    return {
      x: Math.round(Math.min(maxX, Math.max(margin, x))),
      y: Math.round(Math.min(maxY, Math.max(margin, y)))
    };
  }

  function applyHudSettings() {
    const effectiveMode =
      positionMode && hudSettings.mode === "hidden"
        ? hudSettings.lastVisibleMode || "qr"
        : hudSettings.mode;

    hudEl.classList.toggle("hidden", !positionMode && hudSettings.mode === "hidden");
    hudEl.classList.toggle("mode-url", effectiveMode === "url");
    hudEl.classList.toggle("is-positioning", positionMode);
    hudEl.classList.toggle("preview-hidden", positionMode && hudSettings.mode === "hidden");

    hudEl.classList.remove("pos-top-left", "pos-top-right", "pos-bottom-left", "pos-bottom-right");

    const activeCustom = positionMode && pendingCustomPos ? pendingCustomPos : hudSettings.customPos;
    const useCustom = (positionMode && pendingCustomPos) || (hudSettings.position === "custom" && activeCustom);

    if (useCustom && activeCustom) {
      const rect = hudEl.getBoundingClientRect();
      const width = rect.width || hudEl.offsetWidth || 192;
      const height = rect.height || hudEl.offsetHeight || 120;
      const clamped = clampHudPosition(activeCustom.x, activeCustom.y, width, height);
      hudEl.style.left = `${clamped.x}px`;
      hudEl.style.top = `${clamped.y}px`;
      hudEl.style.right = "auto";
      hudEl.style.bottom = "auto";
    } else {
      hudEl.style.left = "";
      hudEl.style.top = "";
      hudEl.style.right = "";
      hudEl.style.bottom = "";
      const preset = HUD_POS_LABELS[hudSettings.position] ? hudSettings.position : "top-right";
      hudEl.classList.add(`pos-${preset}`);
    }
  }

  function renderHudSettingsControls() {
    if (hudModeGroupEl) {
      hudModeGroupEl.querySelectorAll("[data-hud-mode]").forEach((btn) => {
        btn.setAttribute("aria-checked", String(btn.dataset.hudMode === hudSettings.mode));
      });
    }

    if (hudPositionGroupEl) {
      hudPositionGroupEl.querySelectorAll("[data-hud-pos]").forEach((btn) => {
        btn.setAttribute("aria-checked", String(btn.dataset.hudPos === hudSettings.position));
      });
    }

    if (hudPositionStatusEl) {
      if (hudSettings.position === "custom" && hudSettings.customPos) {
        hudPositionStatusEl.textContent = `現在の位置: カスタム (X: ${hudSettings.customPos.x}px, Y: ${hudSettings.customPos.y}px)`;
      } else {
        const label = HUD_POS_LABELS[hudSettings.position] || "右上";
        hudPositionStatusEl.textContent = `現在の位置: ${label}（プリセット）`;
      }
    }
  }

  function setHudMode(mode) {
    if (!["qr", "url", "hidden"].includes(mode)) return;
    hudSettings.mode = mode;
    if (mode !== "hidden") {
      hudSettings.lastVisibleMode = mode;
    }
    persistHudSettings();
    applyHudSettings();
    renderHudSettingsControls();
  }

  function setHudPresetPosition(pos) {
    if (!HUD_POS_LABELS[pos]) return;
    hudSettings.position = pos;
    hudSettings.customPos = null;
    persistHudSettings();
    applyHudSettings();
    renderHudSettingsControls();
  }

  async function enterPositionMode() {
    positionSnapshot = {
      position: hudSettings.position,
      customPos: hudSettings.customPos ? { ...hudSettings.customPos } : null
    };
    pendingCustomPos = null;
    positionMode = true;
    settingsBackdropEl.classList.add("hidden");
    positionModeBarEl.classList.remove("hidden");
    applyHudSettings();
    await setClickThrough(false);
  }

  async function exitPositionMode(commit, reopenSettings = true) {
    if (!positionMode) return;
    if (commit) {
      if (pendingCustomPos) {
        hudSettings.position = "custom";
        hudSettings.customPos = { ...pendingCustomPos };
        persistHudSettings();
      }
    } else if (positionSnapshot) {
      hudSettings.position = positionSnapshot.position;
      hudSettings.customPos = positionSnapshot.customPos;
    }

    positionMode = false;
    isDraggingHud = false;
    dragPointerId = null;
    pendingCustomPos = null;
    positionSnapshot = null;
    hudEl.classList.remove("is-dragging");
    positionModeBarEl.classList.add("hidden");
    applyHudSettings();
    renderHudSettingsControls();

    if (reopenSettings) {
      settingsOpen = true;
      settingsBackdropEl.classList.remove("hidden");
      await setClickThrough(false);
      if (commit) {
        showToast("HUDの表示位置を更新しました");
      }
    } else {
      settingsOpen = false;
      settingsBackdropEl.classList.add("hidden");
      await setClickThrough(true);
    }
  }

  function loadSavedConfig() {
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      if (!raw) return null;
      const parsed = JSON.parse(raw);
      if (parsed && Array.isArray(parsed.reactions) && parsed.reactions.length > 0) {
        return parsed;
      }
    } catch (_err) {
      // Ignore invalid storage
    }
    return null;
  }

  function persistConfig(cfg) {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(cfg));
    } catch (_err) {
      // Ignore quota errors
    }
  }

  function showToast(message, isError = false) {
    clearTimeout(toastTimer);
    settingsToastEl.textContent = message;
    settingsToastEl.style.color = isError ? "#f87171" : "#4ade80";
    toastTimer = setTimeout(() => {
      settingsToastEl.textContent = "";
    }, 2600);
  }

  async function setClickThrough(ignore) {
    if (isTauri) {
      try {
        await invoke("set_click_through", { ignore });
      } catch (_err) {
        // Ignore outside Tauri
      }
    }
  }

  async function refreshMonitorList() {
    if (!monitorSelectEl) return;
    monitorSelectEl.innerHTML = "";

    if (!isTauri) {
      const opt = document.createElement("option");
      opt.value = "primary";
      opt.textContent = "プライマリディスプレイ（ブラウザプレビュー）";
      monitorSelectEl.appendChild(opt);
      return;
    }

    try {
      const monitors = await invoke("list_monitors");
      const savedId = localStorage.getItem(MONITOR_STORAGE_KEY);
      monitors.forEach((m) => {
        const opt = document.createElement("option");
        opt.value = m.id;
        const tags = [];
        if (m.is_primary) tags.push("メイン");
        if (m.is_current) tags.push("現在表示中");
        const suffix = tags.length > 0 ? ` [${tags.join(" / ")}]` : "";
        opt.textContent = `${m.name} (${m.width}×${m.height})${suffix}`;
        if (m.is_current || (!monitors.some((x) => x.is_current) && m.id === savedId)) {
          opt.selected = true;
        }
        monitorSelectEl.appendChild(opt);
      });
    } catch (err) {
      const opt = document.createElement("option");
      opt.value = "primary";
      opt.textContent = `ディスプレイ取得エラー: ${err}`;
      monitorSelectEl.appendChild(opt);
    }
  }

  async function applySelectedMonitor(targetId, silent = false) {
    if (!isTauri || !targetId) return;
    try {
      const moved = await invoke("set_monitor", { targetId });
      localStorage.setItem(MONITOR_STORAGE_KEY, moved.id);
      if (!silent) {
        await refreshMonitorList();
        showToast(`「${moved.name}」へオーバーレイを移動しました`);
      }
    } catch (err) {
      if (!silent) {
        showToast(`ディスプレイ移動失敗: ${err}`, true);
      }
    }
  }

  function setWsState(state) {
    wsDotEl.className = `hud-dot ${state}`;
  }

  function updateStudentCount(count) {
    const safeCount = Number.isFinite(count) ? count : 0;
    studentCountEl.textContent = `${safeCount}人`;
  }

  function renderQr(url) {
    if (!url || renderedUrl === url) return;
    renderedUrl = url;
    lanUrlEl.textContent = url.replace(/^https?:\/\//, "");
    if (window.BeamPopQR && typeof window.BeamPopQR.toSvg === "function") {
      qrContainerEl.innerHTML = window.BeamPopQR.toSvg(url, { margin: 1 });
    } else {
      qrContainerEl.textContent = url;
    }
  }

  function toggleHud() {
    if (positionMode) return;
    if (hudSettings.mode === "hidden") {
      setHudMode(hudSettings.lastVisibleMode || "qr");
    } else {
      setHudMode("hidden");
    }
  }

  function switchModalTab(tab) {
    activeModalTab = ["settings", "logs", "system"].includes(tab) ? tab : "settings";
    const isSettings = activeModalTab === "settings";
    const isLogs = activeModalTab === "logs";
    const isSystem = activeModalTab === "system";

    if (modalTabGroupEl) {
      modalTabGroupEl.querySelectorAll("[data-modal-tab]").forEach((btn) => {
        btn.setAttribute("aria-selected", String(btn.dataset.modalTab === activeModalTab));
      });
    }

    if (settingsTabBodyEl) settingsTabBodyEl.classList.toggle("hidden", !isSettings);
    if (logsTabBodyEl) logsTabBodyEl.classList.toggle("hidden", !isLogs);
    if (systemTabBodyEl) systemTabBodyEl.classList.toggle("hidden", !isSystem);
    if (settingsFooterEl) settingsFooterEl.classList.toggle("hidden", !isSettings);

    if (isLogs) {
      fetchLogs();
    } else if (isSystem) {
      fetchAppLogs();
    }
  }

  async function setSettingsOpen(open, tab = null) {
    if (!open && positionMode) {
      await exitPositionMode(false, false);
      return;
    }
    settingsOpen = open;
    settingsBackdropEl.classList.toggle("hidden", !open);
    if (open) {
      if (tab) {
        switchModalTab(tab);
      } else {
        switchModalTab(activeModalTab);
      }
      renderHudSettingsControls();
      renderDisplaySettingsControls();
      renderSettingsEditor();
      refreshMonitorList();
      fetchLogs();
      fetchAppLogs();
      await setClickThrough(false);
    } else {
      await setClickThrough(true);
    }
  }

  function toggleSettings() {
    if (positionMode) {
      exitPositionMode(false, false);
      return;
    }
    if (settingsOpen && activeModalTab === "settings") {
      setSettingsOpen(false);
    } else {
      setSettingsOpen(true, "settings");
    }
  }

  function toggleLogs() {
    if (positionMode) {
      exitPositionMode(false, false);
      return;
    }
    if (settingsOpen && activeModalTab === "logs") {
      setSettingsOpen(false);
    } else {
      setSettingsOpen(true, "logs");
    }
  }

  // --- Floating overlay renderer ---

  function appendFloatingElement(el, opts = {}) {
    while (stageEl.childElementCount >= MAX_ACTIVE_REACTIONS) {
      stageEl.firstElementChild?.remove();
    }

    const style = displaySettings.style || "float";
    const speedMult = SPEED_MULTIPLIERS[displaySettings.speed] || 1.0;
    const minX = opts.minX ?? 6;
    const maxX = opts.maxX ?? 88;
    const isWide = Boolean(opts.isWide);

    let removed = false;
    const cleanup = () => {
      if (removed) return;
      removed = true;
      el.remove();
    };

    if (style === "fall-pile") {
      el.classList.add("style-fall-pile");
      const x = minX + Math.random() * Math.max(1, maxX - minX);
      const fallDuration = (2.6 + Math.random() * 1.6) * speedMult;
      const landingBottom = 14 + Math.random() * 54;
      const estHeight = isWide ? 48 : 68;
      const pileY = Math.max(40, Math.round(window.innerHeight - landingBottom - estHeight));
      const swayDir = Math.random() < 0.5 ? -1 : 1;
      const swayAmp = isWide ? 18 : 34;
      const swayX = Math.round(swayDir * (swayAmp * (0.55 + Math.random() * 0.7)));
      const pileX = Math.round(swayX * (0.15 + Math.random() * 0.35));
      const maxSwayRot = isWide ? 3 : 14;
      const swayRot = (swayDir * (maxSwayRot * (0.5 + Math.random() * 0.5))).toFixed(1);
      const maxRot = isWide ? 2.5 : 10;
      const rot = (-maxRot + Math.random() * (maxRot * 2)).toFixed(1);

      el.style.left = `${x.toFixed(2)}vw`;
      el.style.setProperty("--fall-duration", `${fallDuration.toFixed(2)}s`);
      el.style.setProperty("--sway-x", `${swayX}px`);
      el.style.setProperty("--pile-x", `${pileX}px`);
      el.style.setProperty("--pile-y", `${pileY}px`);
      el.style.setProperty("--sway-rot", `${swayRot}deg`);
      el.style.setProperty("--rot", `${rot}deg`);

      const stayMs = Math.round((displaySettings.pileStaySec || 6) * 1000);
      const fadeStartMs = Math.round(fallDuration * 1000) + stayMs;
      setTimeout(() => {
        if (removed) return;
        el.classList.add("is-fading");
      }, fadeStartMs);

      el.addEventListener("animationend", (event) => {
        if (event.animationName === "beamPileFadeOut") {
          cleanup();
        }
      });

      setTimeout(cleanup, fadeStartMs + 1100);
      stageEl.appendChild(el);
      return;
    }

    if (style === "corners") {
      el.classList.add("style-corners");
      const corner = Math.floor(Math.random() * 4); // 0: TL, 1: TR, 2: BL, 3: BR
      const isLeft = corner === 0 || corner === 2;
      const isTop = corner === 0 || corner === 1;

      const x = isLeft
        ? 4 + Math.random() * 14
        : isWide
          ? 52 + Math.random() * 16
          : 74 + Math.random() * 14;
      const y = isTop
        ? 5 + Math.random() * 16
        : 72 + Math.random() * 14;

      const duration = (displaySettings.popDurationSec || 3) + Math.random() * 0.5;
      const maxRot = isWide ? 3 : 12;

      el.style.left = `${x.toFixed(2)}vw`;
      el.style.top = `${y.toFixed(2)}vh`;
      el.style.setProperty("--duration", `${duration.toFixed(2)}s`);
      el.style.setProperty("--rot-start", `${(-maxRot + Math.random() * (maxRot * 2)).toFixed(1)}deg`);
      el.style.setProperty("--rot-mid", `${(-maxRot * 0.5 + Math.random() * maxRot).toFixed(1)}deg`);
      el.style.setProperty("--rot-end", `${(-maxRot * 0.3 + Math.random() * (maxRot * 0.6)).toFixed(1)}deg`);

      el.addEventListener("animationend", (event) => {
        if (event.animationName === "beamPopLife") cleanup();
      });
      setTimeout(cleanup, Math.ceil(duration * 1000) + 400);
      stageEl.appendChild(el);
      return;
    }

    if (style === "horizontal") {
      el.classList.add("style-horizontal");
      const band = displaySettings.horizontalBand || "all";
      const minY = band === "bottom" ? 66 : 7;
      const maxY = band === "top" ? 28 : 84;
      const y = minY + Math.random() * Math.max(1, maxY - minY);
      const baseDur = isWide ? 6.8 : 5.2;
      const duration = (baseDur + Math.random() * 2.2) * speedMult;

      el.style.top = `${y.toFixed(2)}vh`;
      el.style.setProperty("--duration", `${duration.toFixed(2)}s`);

      el.addEventListener("animationend", (event) => {
        if (event.animationName === "beamSlideLeft") cleanup();
      });
      setTimeout(cleanup, Math.ceil(duration * 1000) + 500);
      stageEl.appendChild(el);
      return;
    }

    if (style === "fountain") {
      el.classList.add("style-fountain");
      const originX = isWide ? 24 + Math.random() * 34 : 28 + Math.random() * 44;
      const burstX = Math.round((Math.random() - 0.5) * (isWide ? 260 : 480));
      const burstPeak = 38 + Math.random() * 38;
      const duration = (2.1 + Math.random() * 0.9) * speedMult;
      const maxRot = isWide ? 5 : 26;
      const rot = (-maxRot + Math.random() * (maxRot * 2)).toFixed(1);

      el.style.left = `${originX.toFixed(2)}vw`;
      el.style.setProperty("--burst-x", `${burstX}px`);
      el.style.setProperty("--burst-peak", `${burstPeak.toFixed(1)}vh`);
      el.style.setProperty("--rot", `${rot}deg`);
      el.style.setProperty("--duration", `${duration.toFixed(2)}s`);

      el.addEventListener("animationend", (event) => {
        if (event.animationName === "beamFountain") cleanup();
      });
      setTimeout(cleanup, Math.ceil(duration * 1000) + 400);
      stageEl.appendChild(el);
      return;
    }

    if (style === "random-pop") {
      el.classList.add("style-random-pop");
      const x = minX + Math.random() * Math.max(1, maxX - minX);
      const y = 10 + Math.random() * 72;
      const duration = (displaySettings.popDurationSec || 3) + Math.random() * 0.6;
      const maxRot = isWide ? 3 : 12;

      el.style.left = `${x.toFixed(2)}vw`;
      el.style.top = `${y.toFixed(2)}vh`;
      el.style.setProperty("--duration", `${duration.toFixed(2)}s`);
      el.style.setProperty("--rot-start", `${(-maxRot + Math.random() * (maxRot * 2)).toFixed(1)}deg`);
      el.style.setProperty("--rot-mid", `${(-maxRot * 0.5 + Math.random() * maxRot).toFixed(1)}deg`);
      el.style.setProperty("--rot-end", `${(-maxRot * 0.3 + Math.random() * (maxRot * 0.6)).toFixed(1)}deg`);

      el.addEventListener("animationend", (event) => {
        if (event.animationName === "beamPopLife") cleanup();
      });
      setTimeout(cleanup, Math.ceil(duration * 1000) + 400);
      stageEl.appendChild(el);
      return;
    }

    // Default: "float" (springy pop-up from bottom with configurable max height)
    el.classList.add("style-float");
    const heightVh = displaySettings.floatHeightVh || 95;
    const heightScale = 0.55 + 0.45 * (heightVh / 95);
    const x = minX + Math.random() * Math.max(1, maxX - minX);
    const duration = ((opts.baseDuration ?? 2.7) + Math.random() * 1.1) * heightScale * speedMult;
    const maxDrift = isWide ? 14 : (opts.maxDrift ?? 34);
    const driftDir = Math.random() < 0.5 ? -1 : 1;
    const driftX = Math.round(driftDir * maxDrift * (0.45 + Math.random() * 0.55));
    const maxTilt = isWide ? 3 : 14;
    const popTilt = (-maxTilt + Math.random() * (maxTilt * 2)).toFixed(1);

    el.style.left = `${x.toFixed(2)}vw`;
    el.style.setProperty("--float-height", `${heightVh}vh`);
    el.style.setProperty("--duration", `${duration.toFixed(2)}s`);
    el.style.setProperty("--drift-x", `${driftX}px`);
    el.style.setProperty("--pop-tilt", `${popTilt}deg`);

    el.addEventListener("animationend", (event) => {
      if (event.animationName === "beamFloat") {
        cleanup();
      }
    });

    setTimeout(cleanup, Math.ceil(duration * 1000) + 500);
    stageEl.appendChild(el);
  }

  function spawnReaction(msg) {
    const kind = msg.kind || "emoji";
    const value = msg.value || "";
    if (!value) return;

    const el = document.createElement("div");
    el.className = "reaction-item";

    if (kind === "image" && value.startsWith("data:image/")) {
      el.classList.add("is-image");
      const img = document.createElement("img");
      img.src = value;
      img.alt = msg.label || "";
      const imgSize = 58 + Math.round(Math.random() * 28);
      el.style.setProperty("--img-size", `${imgSize}px`);
      el.appendChild(img);
      appendFloatingElement(el, { minX: 6, maxX: 86 });
    } else if (kind === "text") {
      el.classList.add("is-text-stamp");
      el.textContent = value;
      const stampSize = 20 + Math.round(Math.random() * 8);
      el.style.setProperty("--stamp-size", `${stampSize}px`);
      appendFloatingElement(el, { minX: 8, maxX: 74, baseDuration: 3.3, maxDrift: 16, isWide: true });
    } else {
      el.textContent = value;
      const size = 44 + Math.round(Math.random() * 24);
      el.style.setProperty("--size", `${size}px`);
      appendFloatingElement(el, { minX: 6, maxX: 88 });
    }
  }

  function spawnComment(text) {
    if (!text) return;
    const el = document.createElement("div");
    el.className = "reaction-item is-comment";
    el.textContent = text;
    appendFloatingElement(el, { minX: 10, maxX: 60, baseDuration: 4.2, maxDrift: 12, isWide: true });
  }

  // --- Image resize helper (keeps data URLs lightweight) ---

  function resizeImageToDataUrl(file, maxDim = 128) {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onerror = () => reject(new Error("画像の読み込みに失敗しました"));
      reader.onload = () => {
        const img = new Image();
        img.onerror = () => reject(new Error("非対応の画像形式です"));
        img.onload = () => {
          const scale = Math.min(1, maxDim / Math.max(img.width || 1, img.height || 1));
          const w = Math.max(1, Math.round(img.width * scale));
          const h = Math.max(1, Math.round(img.height * scale));
          const canvas = document.createElement("canvas");
          canvas.width = w;
          canvas.height = h;
          const ctx = canvas.getContext("2d");
          ctx.drawImage(img, 0, 0, w, h);
          resolve(canvas.toDataURL("image/png"));
        };
        img.src = reader.result;
      };
      reader.readAsDataURL(file);
    });
  }

  // --- Settings Editor ---

  function renderPresetChips() {
    presetChipsEl.innerHTML = "";
    PRESET_EMOJIS.forEach((emoji) => {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "preset-chip";
      btn.textContent = emoji;
      btn.addEventListener("click", () => {
        if (activeEmojiInput && document.body.contains(activeEmojiInput)) {
          activeEmojiInput.value = emoji;
          activeEmojiInput.dispatchEvent(new Event("input"));
          activeEmojiInput.focus();
        } else {
          const firstEmojiInput = reactionListEl.querySelector('input[data-kind="emoji"]');
          if (firstEmojiInput) {
            firstEmojiInput.value = emoji;
            firstEmojiInput.dispatchEvent(new Event("input"));
            firstEmojiInput.focus();
          }
        }
      });
      presetChipsEl.appendChild(btn);
    });
  }

  function updatePreview(previewBox, item) {
    previewBox.innerHTML = "";
    if (item.kind === "image" && item.value && item.value.startsWith("data:image/")) {
      const img = document.createElement("img");
      img.src = item.value;
      img.alt = "";
      previewBox.appendChild(img);
    } else if (item.kind === "text") {
      const span = document.createElement("span");
      span.className = "preview-text";
      span.textContent = item.value || "TEXT";
      previewBox.appendChild(span);
    } else {
      previewBox.textContent = item.value || "✨";
    }
  }

  function renderSettingsEditor() {
    reactionListEl.innerHTML = "";
    activeEmojiInput = null;

    draftConfig.reactions.forEach((item, index) => {
      const row = document.createElement("div");
      row.className = "reaction-row";

      const previewBox = document.createElement("div");
      previewBox.className = "preview-box";
      updatePreview(previewBox, item);
      row.appendChild(previewBox);

      // Kind select
      const kindSelect = document.createElement("select");
      [
        ["emoji", "絵文字"],
        ["image", "画像"],
        ["text", "テキスト"]
      ].forEach(([val, label]) => {
        const opt = document.createElement("option");
        opt.value = val;
        opt.textContent = label;
        opt.selected = item.kind === val;
        kindSelect.appendChild(opt);
      });
      kindSelect.addEventListener("change", () => {
        item.kind = kindSelect.value;
        if (item.kind === "emoji" && (!item.value || item.value.startsWith("data:"))) {
          item.value = "✨";
        } else if (item.kind === "text" && (!item.value || item.value.startsWith("data:"))) {
          item.value = item.label || "すごい！";
        } else if (item.kind === "image" && !item.value.startsWith("data:image/")) {
          item.value = "";
        }
        renderSettingsEditor();
      });
      row.appendChild(kindSelect);

      // Value editor (varies by kind)
      if (item.kind === "image") {
        const wrap = document.createElement("div");
        wrap.className = "image-upload-wrap";
        const fileLabel = document.createElement("label");
        fileLabel.className = "file-btn";
        fileLabel.textContent = item.value ? "画像を変更..." : "画像を選択...";
        const fileInput = document.createElement("input");
        fileInput.type = "file";
        fileInput.accept = "image/png,image/jpeg,image/webp,image/gif,image/svg+xml";
        fileInput.addEventListener("change", async () => {
          const file = fileInput.files?.[0];
          if (!file) return;
          try {
            const dataUrl = await resizeImageToDataUrl(file, 128);
            item.value = dataUrl;
            updatePreview(previewBox, item);
            fileLabel.childNodes[0].textContent = "画像を変更...";
          } catch (err) {
            showToast(err.message, true);
          }
        });
        fileLabel.appendChild(fileInput);
        wrap.appendChild(fileLabel);
        row.appendChild(wrap);
      } else {
        const valInput = document.createElement("input");
        valInput.type = "text";
        valInput.dataset.kind = item.kind;
        valInput.value = item.value || "";
        valInput.placeholder = item.kind === "emoji" ? "例: 🎉" : "例: 8888 / わかりみ";
        valInput.maxLength = item.kind === "emoji" ? 12 : 20;
        if (item.kind === "emoji") {
          valInput.addEventListener("focus", () => {
            activeEmojiInput = valInput;
          });
        }
        valInput.addEventListener("input", () => {
          item.value = valInput.value;
          updatePreview(previewBox, item);
        });
        row.appendChild(valInput);
      }

      // Label input
      const labelInput = document.createElement("input");
      labelInput.type = "text";
      labelInput.value = item.label || "";
      labelInput.placeholder = "ボタン名（例: 拍手）";
      labelInput.maxLength = 24;
      labelInput.addEventListener("input", () => {
        item.label = labelInput.value;
      });
      row.appendChild(labelInput);

      // Test button
      const testBtn = document.createElement("button");
      testBtn.type = "button";
      testBtn.className = "btn btn-secondary";
      testBtn.title = "テスト表示";
      testBtn.textContent = "▶";
      testBtn.addEventListener("click", () => {
        spawnReaction(item);
      });
      row.appendChild(testBtn);

      // Delete button
      const delBtn = document.createElement("button");
      delBtn.type = "button";
      delBtn.className = "btn btn-danger";
      delBtn.title = "削除";
      delBtn.textContent = "✕";
      delBtn.disabled = draftConfig.reactions.length <= 1;
      delBtn.addEventListener("click", () => {
        if (draftConfig.reactions.length <= 1) return;
        draftConfig.reactions.splice(index, 1);
        renderSettingsEditor();
      });
      row.appendChild(delBtn);

      reactionListEl.appendChild(row);
    });

    addReactionBtn.disabled = draftConfig.reactions.length >= 12;
    allowTextCheckbox.checked = draftConfig.allow_text !== false;
    maxTextLengthInput.value = draftConfig.max_text_length || 40;
  }

  async function syncConfigToServer(cfg) {
    const res = await fetch(`${apiBase}/api/config`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(cfg)
    });
    if (!res.ok) {
      const errData = await res.json().catch(() => ({}));
      throw new Error(errData.error || `HTTP ${res.status}`);
    }
    return res.json();
  }

  function setupHudControls() {
    if (hudModeGroupEl) {
      hudModeGroupEl.addEventListener("click", (event) => {
        const btn = event.target.closest("[data-hud-mode]");
        if (!btn) return;
        setHudMode(btn.dataset.hudMode);
      });
    }

    if (hudPositionGroupEl) {
      hudPositionGroupEl.addEventListener("click", (event) => {
        const btn = event.target.closest("[data-hud-pos]");
        if (!btn) return;
        setHudPresetPosition(btn.dataset.hudPos);
      });
    }

    if (hudDragModeBtn) {
      hudDragModeBtn.addEventListener("click", () => {
        enterPositionMode();
      });
    }

    if (positionDoneBtn) {
      positionDoneBtn.addEventListener("click", () => {
        exitPositionMode(true, true);
      });
    }

    if (positionCancelBtn) {
      positionCancelBtn.addEventListener("click", () => {
        exitPositionMode(false, true);
      });
    }

    hudEl.addEventListener("pointerdown", (event) => {
      if (!positionMode || event.button !== 0) return;
      event.preventDefault();
      const rect = hudEl.getBoundingClientRect();
      isDraggingHud = true;
      dragPointerId = event.pointerId;
      dragOffsetX = event.clientX - rect.left;
      dragOffsetY = event.clientY - rect.top;
      dragHudWidth = rect.width;
      dragHudHeight = rect.height;
      hudEl.classList.add("is-dragging");
      hudEl.setPointerCapture(event.pointerId);
    });

    hudEl.addEventListener("pointermove", (event) => {
      if (!positionMode || !isDraggingHud || event.pointerId !== dragPointerId) return;
      const clamped = clampHudPosition(
        event.clientX - dragOffsetX,
        event.clientY - dragOffsetY,
        dragHudWidth,
        dragHudHeight
      );
      pendingCustomPos = clamped;
      hudEl.classList.remove("pos-top-left", "pos-top-right", "pos-bottom-left", "pos-bottom-right");
      hudEl.style.left = `${clamped.x}px`;
      hudEl.style.top = `${clamped.y}px`;
      hudEl.style.right = "auto";
      hudEl.style.bottom = "auto";
    });

    const stopHudDrag = (event) => {
      if (!isDraggingHud || event.pointerId !== dragPointerId) return;
      isDraggingHud = false;
      hudEl.classList.remove("is-dragging");
      if (hudEl.hasPointerCapture(event.pointerId)) {
        hudEl.releasePointerCapture(event.pointerId);
      }
      dragPointerId = null;
    };

    hudEl.addEventListener("pointerup", stopHudDrag);
    hudEl.addEventListener("pointercancel", stopHudDrag);

    window.addEventListener("resize", () => {
      applyHudSettings();
    });
  }

  function setupDisplayControls() {
    if (displayStyleGroupEl) {
      displayStyleGroupEl.addEventListener("click", (event) => {
        const btn = event.target.closest("[data-display-style]");
        if (!btn) return;
        const nextStyle = btn.dataset.displayStyle;
        if (!DISPLAY_STYLES.includes(nextStyle)) return;
        displaySettings.style = nextStyle;
        persistDisplaySettings();
        renderDisplaySettingsControls();
      });
    }

    if (displayFloatHeightInput) {
      displayFloatHeightInput.addEventListener("input", () => {
        displaySettings.floatHeightVh = parseInt(displayFloatHeightInput.value, 10) || 95;
        persistDisplaySettings();
        renderDisplaySettingsControls();
      });
    }

    if (displayPileStayInput) {
      displayPileStayInput.addEventListener("input", () => {
        displaySettings.pileStaySec = parseInt(displayPileStayInput.value, 10) || 6;
        persistDisplaySettings();
        renderDisplaySettingsControls();
      });
    }

    if (displayPopDurationInput) {
      displayPopDurationInput.addEventListener("input", () => {
        displaySettings.popDurationSec = parseFloat(displayPopDurationInput.value) || 3;
        persistDisplaySettings();
        renderDisplaySettingsControls();
      });
    }

    if (displayHorizontalBandEl) {
      displayHorizontalBandEl.addEventListener("click", (event) => {
        const btn = event.target.closest("[data-h-band]");
        if (!btn) return;
        displaySettings.horizontalBand = btn.dataset.hBand;
        persistDisplaySettings();
        renderDisplaySettingsControls();
      });
    }

    if (displaySpeedGroupEl) {
      displaySpeedGroupEl.addEventListener("click", (event) => {
        const btn = event.target.closest("[data-speed]");
        if (!btn) return;
        displaySettings.speed = btn.dataset.speed;
        persistDisplaySettings();
        renderDisplaySettingsControls();
      });
    }

    if (testDisplayStyleBtn) {
      testDisplayStyleBtn.addEventListener("click", () => {
        const pool = draftConfig.reactions.length > 0 ? draftConfig.reactions : DEFAULT_CONFIG.reactions;
        for (let i = 0; i < 5; i++) {
          setTimeout(() => {
            const pick = pool[Math.floor(Math.random() * pool.length)];
            spawnReaction(pick);
          }, i * 140);
        }
      });
    }
  }

  // --- Session Logs Viewer & CSV Export ---

  function updateLogMetaUi() {
    if (logCountBadgeEl) {
      logCountBadgeEl.textContent = String(sessionLogs.length);
    }
    const metaText = sessionLogFile
      ? `自動保存先: ${sessionLogFile}`
      : "自動保存先: （取得中）";
    if (settingsLogFilePathEl) settingsLogFilePathEl.textContent = metaText;
    if (logsMetaBarEl) logsMetaBarEl.textContent = metaText;
  }

  function formatLogTime(entry) {
    if (typeof entry.timestamp_iso === "string" && entry.timestamp_iso.length >= 19) {
      return entry.timestamp_iso.slice(11, 19);
    }
    if (typeof entry.timestamp === "number") {
      const d = new Date(entry.timestamp);
      return d.toTimeString().slice(0, 8);
    }
    return "--:--:--";
  }

  function renderLogList() {
    updateLogMetaUi();
    if (!logListEl) return;

    const query = logSearchQuery.trim().toLowerCase();
    const filtered = sessionLogs
      .slice()
      .reverse()
      .filter((entry) => {
        if (logFilter === "text" && entry.type !== "text") return false;
        if (logFilter === "reaction" && entry.type !== "reaction") return false;
        if (!query) return true;
        const haystack = `${entry.content || ""} ${entry.label || ""} ${entry.ip || ""}`.toLowerCase();
        return haystack.includes(query);
      });

    logListEl.innerHTML = "";

    if (filtered.length === 0) {
      const empty = document.createElement("div");
      empty.className = "log-empty";
      empty.textContent =
        sessionLogs.length === 0
          ? "まだログがありません（生徒からのリアクション・コメントがここに記録されます）"
          : "条件に一致するログがありません";
      logListEl.appendChild(empty);
      return;
    }

    filtered.forEach((entry) => {
      const row = document.createElement("div");
      row.className = `log-entry ${entry.type === "text" ? "is-comment-entry" : ""}`;

      const timeEl = document.createElement("span");
      timeEl.className = "log-time";
      timeEl.textContent = formatLogTime(entry);
      row.appendChild(timeEl);

      const badge = document.createElement("span");
      badge.className = `log-type-badge ${entry.type === "text" ? "type-text" : "type-reaction"}`;
      if (entry.type === "text") {
        badge.textContent = "コメント";
      } else if (entry.kind === "image") {
        badge.textContent = "画像";
      } else if (entry.kind === "text") {
        badge.textContent = "スタンプ";
      } else {
        badge.textContent = "絵文字";
      }
      row.appendChild(badge);

      const contentEl = document.createElement("div");
      contentEl.className = "log-content";
      if (entry.type === "reaction" && entry.label && entry.kind === "emoji") {
        contentEl.textContent = `${entry.content}  (${entry.label})`;
      } else {
        contentEl.textContent = entry.content || "";
      }
      row.appendChild(contentEl);

      const ipBtn = document.createElement("button");
      ipBtn.type = "button";
      ipBtn.className = "log-ip-btn";
      ipBtn.title = "このIPアドレスで絞り込む";
      ipBtn.textContent = entry.ip || "unknown";
      ipBtn.addEventListener("click", () => {
        if (!logSearchInput) return;
        const ip = entry.ip || "";
        logSearchQuery = logSearchQuery === ip ? "" : ip;
        logSearchInput.value = logSearchQuery;
        renderLogList();
      });
      row.appendChild(ipBtn);

      logListEl.appendChild(row);
    });
  }

  function pushLiveLog(entry) {
    if (entry.id != null && sessionLogs.some((item) => item.id === entry.id)) {
      return;
    }
    sessionLogs.push(entry);
    if (sessionLogs.length > 2000) {
      sessionLogs.shift();
    }
    if (settingsOpen && activeModalTab === "logs") {
      renderLogList();
    } else {
      updateLogMetaUi();
    }
  }

  async function fetchLogs() {
    try {
      const res = await fetch(`${apiBase}/api/logs`, { cache: "no-store" });
      if (!res.ok) return;
      const data = await res.json();
      if (Array.isArray(data.logs)) {
        sessionLogs = data.logs;
      }
      if (typeof data.log_file === "string") {
        sessionLogFile = data.log_file;
      }
      renderLogList();
    } catch (_err) {
      // Ignore transient errors
    }
  }

  async function downloadLogsCsv() {
    try {
      const res = await fetch(`${apiBase}/api/logs/csv`, { cache: "no-store" });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const csvText = await res.text();
      const disp = res.headers.get("content-disposition") || "";
      const match = disp.match(/filename="([^"]+)"/);
      const filename = match ? match[1] : `beampop-logs-${Date.now()}.csv`;

      if (isTauri) {
        const savedPath = await invoke("export_logs_csv", { filename, content: csvText });
        showToast(`CSVを保存しました: ${savedPath}`);
        if (logsMetaBarEl) {
          logsMetaBarEl.textContent = `CSVを保存しました: ${savedPath}`;
          setTimeout(updateLogMetaUi, 4500);
        }
        return;
      }

      const blob = new Blob([csvText], { type: "text/csv;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = filename;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
      showToast(`CSVをダウンロードしました (${filename})`);
    } catch (err) {
      showToast(`CSV保存失敗: ${err.message}`, true);
    }
  }

  async function openLogDir() {
    if (!isTauri) {
      showToast("フォルダを開く機能はデスクトップアプリ内で利用できます", true);
      return;
    }
    try {
      await invoke("open_log_dir");
    } catch (err) {
      showToast(`フォルダを開けませんでした: ${err}`, true);
    }
  }

  async function clearSessionLogs() {
    try {
      const res = await fetch(`${apiBase}/api/logs`, { method: "DELETE" });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      sessionLogs = [];
      renderLogList();
      showToast("画面上のログをクリアしました（自動保存ファイルは保持されます）");
    } catch (err) {
      showToast(`クリア失敗: ${err.message}`, true);
    }
  }

  function setupLogControls() {
    if (modalTabGroupEl) {
      modalTabGroupEl.addEventListener("click", (event) => {
        const btn = event.target.closest("[data-modal-tab]");
        if (!btn) return;
        switchModalTab(btn.dataset.modalTab);
      });
    }

    if (settingsViewLogsBtn) {
      settingsViewLogsBtn.addEventListener("click", () => switchModalTab("logs"));
    }

    if (settingsDownloadCsvBtn) {
      settingsDownloadCsvBtn.addEventListener("click", () => downloadLogsCsv());
    }

    if (settingsOpenLogDirBtn) {
      settingsOpenLogDirBtn.addEventListener("click", () => openLogDir());
    }

    if (logsDownloadCsvBtn) {
      logsDownloadCsvBtn.addEventListener("click", () => downloadLogsCsv());
    }

    if (logsOpenDirBtn) {
      logsOpenDirBtn.addEventListener("click", () => openLogDir());
    }

    if (logsClearBtn) {
      logsClearBtn.addEventListener("click", () => clearSessionLogs());
    }

    if (logFilterGroupEl) {
      logFilterGroupEl.addEventListener("click", (event) => {
        const btn = event.target.closest("[data-log-filter]");
        if (!btn) return;
        logFilter = btn.dataset.logFilter || "all";
        logFilterGroupEl.querySelectorAll("[data-log-filter]").forEach((el) => {
          el.setAttribute("aria-checked", String(el.dataset.logFilter === logFilter));
        });
        renderLogList();
      });
    }

    if (logSearchInput) {
      logSearchInput.addEventListener("input", () => {
        logSearchQuery = logSearchInput.value;
        renderLogList();
      });
    }
  }

  function applyServerPort(port) {
    if (!Number.isInteger(port) || port <= 0 || port > 65535) return;
    activePort = port;
    apiBase = `http://127.0.0.1:${port}`;
    wsUrl = `ws://127.0.0.1:${port}/ws/host`;
    updateSystemStatusBadge();
  }

  async function syncServerPort() {
    if (!isTauri) return;
    try {
      const port = await invoke("get_server_port");
      applyServerPort(port);
    } catch (_err) {
      // Fallback to default port
    }
  }

  function updateSystemStatusBadge() {
    if (systemServerStatusEl) {
      if (serverOnline) {
        systemServerStatusEl.textContent = `サーバー状態: 稼働中 (127.0.0.1:${activePort})`;
        systemServerStatusEl.className = "system-status-pill ok";
      } else {
        systemServerStatusEl.textContent = `サーバー状態: 未接続 (127.0.0.1:${activePort})`;
        systemServerStatusEl.className = "system-status-pill err";
      }
    }

    if (systemErrBadgeEl) {
      const errCount = systemLogLines.filter((l) => l.includes("[ERROR]")).length;
      systemErrBadgeEl.textContent = String(errCount);
      systemErrBadgeEl.classList.toggle("hidden", errCount === 0);
    }
  }

  function renderSystemLogs() {
    updateSystemStatusBadge();
    if (systemMetaBarEl) {
      systemMetaBarEl.textContent = systemLogFile
        ? `実行ログファイル: ${systemLogFile}`
        : "実行ログファイル: 取得中...";
    }
    if (!systemLogListEl) return;

    systemLogListEl.innerHTML = "";
    if (systemLogLines.length === 0) {
      const empty = document.createElement("div");
      empty.className = "log-empty";
      empty.textContent = "まだ実行ログがありません";
      systemLogListEl.appendChild(empty);
      return;
    }

    const frag = document.createDocumentFragment();
    systemLogLines.forEach((line) => {
      const row = document.createElement("div");
      row.className = "sys-log-line";
      if (line.includes("[ERROR]")) {
        row.classList.add("is-error");
      } else if (line.includes("[WARN]")) {
        row.classList.add("is-warn");
      } else if (line.includes("[SERVER]")) {
        row.classList.add("is-server");
      }
      row.textContent = line;
      frag.appendChild(row);
    });
    systemLogListEl.appendChild(frag);
    systemLogListEl.scrollTop = systemLogListEl.scrollHeight;
  }

  async function fetchAppLogs() {
    if (!isTauri) return;
    try {
      const payload = await invoke("get_app_logs");
      if (payload && Array.isArray(payload.lines)) {
        systemLogLines = payload.lines;
      }
      if (payload && typeof payload.log_file === "string") {
        systemLogFile = payload.log_file;
      }
      renderSystemLogs();
    } catch (_err) {
      // Ignore outside Tauri
    }
  }

  async function copySystemLogs() {
    const text = systemLogLines.join("\n");
    if (!text) return;
    try {
      await navigator.clipboard.writeText(text);
      if (systemMetaBarEl) {
        const orig = systemMetaBarEl.textContent;
        systemMetaBarEl.textContent = "実行ログをクリップボードにコピーしました";
        setTimeout(() => {
          systemMetaBarEl.textContent = orig;
        }, 2500);
      }
    } catch (_err) {
      // Ignore clipboard failures
    }
  }

  async function restartBackendServer() {
    if (!isTauri) return;
    serverOnline = false;
    updateSystemStatusBadge();
    try {
      await invoke("restart_server");
    } catch (_err) {
      // Errors are written to runtime logs
    }
    await fetchAppLogs();
    setTimeout(async () => {
      await syncServerPort();
      const ok = await fetchServerInfo();
      if (ok && (!ws || ws.readyState > WebSocket.OPEN)) {
        connectWebSocket();
      }
      await fetchAppLogs();
    }, 1500);
  }

  function setupSystemLogControls() {
    if (systemRefreshBtn) {
      systemRefreshBtn.addEventListener("click", () => fetchAppLogs());
    }
    if (systemCopyBtn) {
      systemCopyBtn.addEventListener("click", () => copySystemLogs());
    }
    if (systemRestartBtn) {
      systemRestartBtn.addEventListener("click", () => restartBackendServer());
    }
    if (systemOpenDirBtn) {
      systemOpenDirBtn.addEventListener("click", () => openLogDir());
    }
    if (systemClearBtn) {
      systemClearBtn.addEventListener("click", async () => {
        if (isTauri) {
          await invoke("clear_app_logs").catch(() => {});
        }
        systemLogLines = [];
        renderSystemLogs();
      });
    }
  }

  async function loadAppVersion() {
    if (!isTauri || !appVersionLabelEl) return;
    try {
      const ver = await invoke("get_app_version");
      if (ver) appVersionLabelEl.textContent = `v${ver}`;
    } catch (_err) {
      // Keep default label
    }
  }

  function setUpdateStatus(text, tone = "") {
    if (!updateStatusTextEl) return;
    updateStatusTextEl.textContent = text;
    updateStatusTextEl.className = tone ? `update-status-text ${tone}` : "update-status-text";
  }

  async function runUpdateCheck(silent = false) {
    if (!isTauri) {
      if (!silent) setUpdateStatus("アップデート機能はデスクトップアプリ内で利用できます");
      return;
    }

    if (checkUpdateBtn) checkUpdateBtn.disabled = true;
    if (!silent) setUpdateStatus("GitHub Releases を確認中...");
    if (installUpdateBtn) installUpdateBtn.classList.add("hidden");
    if (updateNotesEl) updateNotesEl.classList.add("hidden");

    try {
      const res = await invoke("check_for_updates");
      if (res?.current_version && appVersionLabelEl) {
        appVersionLabelEl.textContent = `v${res.current_version}`;
      }

      if (!res?.configured) {
        if (!silent) {
          setUpdateStatus("自動アップデートの署名公開鍵が未設定です（README の手順を参照）");
        }
        return;
      }

      if (res.available && res.version) {
        setUpdateStatus(`新しいバージョン v${res.version} が利用可能です！`, "available");
        if (installUpdateBtn) installUpdateBtn.classList.remove("hidden");
        if (res.body && updateNotesEl) {
          updateNotesEl.textContent = res.body;
          updateNotesEl.classList.remove("hidden");
        }
      } else if (!silent) {
        setUpdateStatus(`最新バージョン (v${res.current_version}) をお使いです`);
      }
    } catch (err) {
      if (!silent) {
        setUpdateStatus(`確認に失敗しました: ${err}`, "error");
      }
    } finally {
      if (checkUpdateBtn) checkUpdateBtn.disabled = false;
    }
  }

  async function runInstallUpdate() {
    if (!isTauri) return;

    if (checkUpdateBtn) checkUpdateBtn.disabled = true;
    if (installUpdateBtn) installUpdateBtn.disabled = true;
    if (updateProgressWrapEl) updateProgressWrapEl.classList.remove("hidden");
    if (updateProgressBarEl) updateProgressBarEl.style.width = "0%";
    if (updateProgressLabelEl) updateProgressLabelEl.textContent = "0%";
    setUpdateStatus("アップデートをダウンロード中...");

    try {
      await invoke("install_update");
    } catch (err) {
      setUpdateStatus(`アップデート適用に失敗しました: ${err}`, "error");
      if (checkUpdateBtn) checkUpdateBtn.disabled = false;
      if (installUpdateBtn) installUpdateBtn.disabled = false;
    }
  }

  function setupUpdateControls() {
    if (checkUpdateBtn) {
      checkUpdateBtn.addEventListener("click", () => runUpdateCheck(false));
    }
    if (installUpdateBtn) {
      installUpdateBtn.addEventListener("click", () => runInstallUpdate());
    }
  }

  function setupSettingsControls() {
    setupHudControls();
    setupDisplayControls();
    setupLogControls();
    setupSystemLogControls();
    setupUpdateControls();
    renderPresetChips();

    if (refreshMonitorsBtn) {
      refreshMonitorsBtn.addEventListener("click", async () => {
        await refreshMonitorList();
        showToast("ディスプレイ一覧を更新しました");
      });
    }

    if (applyMonitorBtn) {
      applyMonitorBtn.addEventListener("click", () => {
        applySelectedMonitor(monitorSelectEl?.value);
      });
    }

    settingsCloseBtn.addEventListener("click", () => setSettingsOpen(false));

    settingsBackdropEl.addEventListener("click", (event) => {
      if (event.target === settingsBackdropEl) {
        setSettingsOpen(false);
      }
    });

    addReactionBtn.addEventListener("click", () => {
      if (draftConfig.reactions.length >= 12) return;
      draftConfig.reactions.push({
        id: `custom_${Date.now().toString(36)}`,
        label: "リアクション",
        kind: "emoji",
        value: "✨"
      });
      renderSettingsEditor();
    });

    allowTextCheckbox.addEventListener("change", () => {
      draftConfig.allow_text = allowTextCheckbox.checked;
    });

    maxTextLengthInput.addEventListener("change", () => {
      const val = parseInt(maxTextLengthInput.value, 10);
      draftConfig.max_text_length = Number.isFinite(val) ? Math.min(300, Math.max(5, val)) : 40;
      maxTextLengthInput.value = draftConfig.max_text_length;
    });

    testTextBtn.addEventListener("click", () => {
      const text = testTextInput.value.trim() || "テストコメントです！";
      spawnComment(text);
    });

    testTextInput.addEventListener("keydown", (event) => {
      if (event.key === "Enter") {
        event.preventDefault();
        testTextBtn.click();
      }
    });

    resetDefaultsBtn.addEventListener("click", () => {
      draftConfig = cloneConfig(DEFAULT_CONFIG);
      hudSettings = { ...DEFAULT_HUD_SETTINGS };
      displaySettings = { ...DEFAULT_DISPLAY_SETTINGS };
      persistHudSettings();
      persistDisplaySettings();
      applyHudSettings();
      renderHudSettingsControls();
      renderDisplaySettingsControls();
      renderSettingsEditor();
      showToast("デフォルト設定を読み込みました（リアクションは「保存して反映」で適用）");
    });

    saveSettingsBtn.addEventListener("click", async () => {
      const validReactions = draftConfig.reactions.filter((r) => {
        if (r.kind === "image") return typeof r.value === "string" && r.value.startsWith("data:image/");
        return typeof r.value === "string" && r.value.trim().length > 0;
      });

      if (validReactions.length === 0) {
        showToast("有効なリアクションを1つ以上設定してください", true);
        return;
      }

      const payload = {
        reactions: validReactions,
        allow_text: allowTextCheckbox.checked,
        max_text_length: Math.min(300, Math.max(5, parseInt(maxTextLengthInput.value, 10) || 40))
      };

      try {
        const updated = await syncConfigToServer(payload);
        draftConfig = cloneConfig(updated);
        persistConfig(updated);
        renderSettingsEditor();
        showToast("保存しました！学生の画面にも即時反映されます");
      } catch (err) {
        showToast(`保存失敗: ${err.message}`, true);
      }
    });
  }

  // --- Network & WebSocket ---

  async function fetchServerInfo() {
    try {
      const res = await fetch(`${apiBase}/api/info`, { cache: "no-store" });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const info = await res.json();
      if (info.url) renderQr(info.url);
      if (info.ws_host_url) wsUrl = info.ws_host_url;
      if (typeof info.student_count === "number") {
        updateStudentCount(info.student_count);
      }
      setServerReachable(true);
      return true;
    } catch (_err) {
      setServerReachable(false);
      return false;
    }
  }

  function setServerReachable(ok) {
    serverOnline = ok;
    serverFailStreak = ok ? 0 : serverFailStreak + 1;
    updateSystemStatusBadge();

    if (!hudStatusEl) return;
    const showNotice = !ok && serverFailStreak >= SERVER_OFFLINE_NOTICE_AFTER;
    hudStatusEl.classList.toggle("hidden", !showNotice);
    hudStatusEl.textContent = showNotice
      ? `サーバー未接続（${SHORTCUT_MOD}S →「システム」で確認）`
      : "";
  }

  function renderShortcutHint() {
    if (!hudHintEl) return;
    hudHintEl.textContent = ["H: HUD", "S: 設定", "L: ログ"]
      .map((item) => `${SHORTCUT_MOD}${item}`)
      .join(" / ");
  }

  function connectWebSocket() {
    clearTimeout(reconnectTimer);
    clearInterval(pingTimer);
    setWsState("");

    // Retire any previous socket so its late "close" event can't schedule a
    // second, parallel connection (e.g. after a server port change).
    const previous = ws;
    ws = null;
    if (previous && previous.readyState <= WebSocket.OPEN) {
      try { previous.close(); } catch (_err) {}
    }

    let socket;
    try {
      socket = new WebSocket(wsUrl);
    } catch (_err) {
      scheduleReconnect();
      return;
    }
    ws = socket;

    socket.addEventListener("open", () => {
      if (ws !== socket) return;
      reconnectDelay = 1000;
      setWsState("connected");
      // The server keeps its config in memory only, so it falls back to the
      // defaults whenever it restarts. Re-push the instructor's saved config on
      // every (re)connection, then refresh the log view from the server.
      pushSavedConfig();
      fetchLogs();
      pingTimer = setInterval(() => {
        if (ws && ws.readyState === WebSocket.OPEN) {
          ws.send(JSON.stringify({ type: "ping" }));
        }
      }, 25000);
    });

    socket.addEventListener("message", (event) => {
      if (ws !== socket) return;
      try {
        const msg = JSON.parse(event.data);
        if (msg.type === "reaction") {
          spawnReaction(msg);
          const content =
            msg.kind === "image"
              ? (msg.label ? `[画像] ${msg.label}` : "[画像]")
              : (msg.value || "");
          pushLiveLog({
            id: msg.id,
            timestamp: msg.timestamp || Date.now(),
            timestamp_iso: msg.timestamp_iso,
            type: "reaction",
            kind: msg.kind || "emoji",
            label: msg.label || "",
            content,
            ip: msg.ip || "unknown"
          });
        } else if (msg.type === "text" && typeof msg.text === "string") {
          spawnComment(msg.text);
          pushLiveLog({
            id: msg.id,
            timestamp: msg.timestamp || Date.now(),
            timestamp_iso: msg.timestamp_iso,
            type: "text",
            kind: "comment",
            label: "コメント",
            content: msg.text,
            ip: msg.ip || "unknown"
          });
        } else if (msg.type === "stats" && typeof msg.student_count === "number") {
          updateStudentCount(msg.student_count);
        }
      } catch (_err) {
        // Ignore malformed payloads
      }
    });

    socket.addEventListener("close", () => {
      if (ws !== socket) return;
      clearInterval(pingTimer);
      setWsState("disconnected");
      scheduleReconnect();
    });

    socket.addEventListener("error", () => {
      socket.close();
    });
  }

  function scheduleReconnect() {
    clearTimeout(reconnectTimer);
    reconnectTimer = setTimeout(async () => {
      reconnectDelay = Math.min(reconnectDelay * 1.5, 5000);
      await fetchServerInfo();
      connectWebSocket();
    }, reconnectDelay);
  }

  async function pushSavedConfig() {
    const saved = loadSavedConfig();
    if (!saved) return;
    try {
      const synced = await syncConfigToServer(saved);
      // Don't clobber unsaved edits in an open settings editor.
      if (!settingsOpen) {
        draftConfig = cloneConfig(synced);
      }
    } catch (_err) {
      // Server keeps its defaults if sync fails; the next reconnect retries.
    }
  }

  function setupShortcuts() {
    const tauriEvent = window.__TAURI__?.event;
    if (tauriEvent && typeof tauriEvent.listen === "function") {
      tauriEvent.listen("toggle-hud", () => toggleHud());
      tauriEvent.listen("toggle-settings", () => toggleSettings());
      tauriEvent.listen("toggle-logs", () => toggleLogs());
      tauriEvent.listen("open-settings", () => setSettingsOpen(true, "settings"));
      tauriEvent.listen("open-logs", () => setSettingsOpen(true, "logs"));
      tauriEvent.listen("open-system-logs", () => setSettingsOpen(true, "system"));
      tauriEvent.listen("check-update-requested", async () => {
        await setSettingsOpen(true, "settings");
        updateSectionEl?.scrollIntoView({ behavior: "smooth", block: "center" });
        runUpdateCheck(false);
      });
      tauriEvent.listen("update-progress", (event) => {
        const p = event?.payload;
        if (!p) return;
        if (updateProgressWrapEl) updateProgressWrapEl.classList.remove("hidden");
        if (p.total && p.total > 0) {
          const pct = Math.min(100, Math.round((p.downloaded / p.total) * 100));
          if (updateProgressBarEl) updateProgressBarEl.style.width = `${pct}%`;
          if (updateProgressLabelEl) updateProgressLabelEl.textContent = `${pct}%`;
        } else if (updateProgressLabelEl) {
          const mb = (p.downloaded / (1024 * 1024)).toFixed(1);
          updateProgressLabelEl.textContent = `${mb}MB`;
        }
      });
      tauriEvent.listen("update-installing", () => {
        if (updateProgressBarEl) updateProgressBarEl.style.width = "100%";
        if (updateProgressLabelEl) updateProgressLabelEl.textContent = "100%";
        setUpdateStatus("インストール中... まもなく再起動します", "available");
      });
      tauriEvent.listen("server-port-changed", (event) => {
        const port = event?.payload;
        if (Number.isInteger(port) && port !== activePort) {
          applyServerPort(port);
          if (ws) {
            try { ws.close(); } catch (_err) {}
          }
          fetchServerInfo().then((ok) => {
            if (ok) connectWebSocket();
          });
        }
      });
      tauriEvent.listen("app-log", (event) => {
        const line = event?.payload;
        if (typeof line === "string") {
          systemLogLines.push(line);
          if (systemLogLines.length > 600) systemLogLines.shift();
          if (settingsOpen && activeModalTab === "system") {
            renderSystemLogs();
          } else {
            updateSystemStatusBadge();
          }
        }
      });
      tauriEvent.listen("monitors-refreshed", () => {
        if (settingsOpen) refreshMonitorList();
      });
      tauriEvent.listen("monitor-changed", (event) => {
        const moved = event?.payload;
        if (moved && moved.id) {
          localStorage.setItem(MONITOR_STORAGE_KEY, moved.id);
        }
        applyHudSettings();
        if (settingsOpen) {
          refreshMonitorList();
          if (moved && moved.name) {
            showToast(`「${moved.name}」へオーバーレイを移動しました`);
          }
        }
      });
    }

    window.addEventListener("keydown", (event) => {
      if (positionMode) {
        if (event.key === "Escape") {
          event.preventDefault();
          exitPositionMode(false, true);
          return;
        }
        if (event.key === "Enter") {
          event.preventDefault();
          exitPositionMode(true, true);
          return;
        }
      }
      if (event.key === "Escape" && settingsOpen) {
        event.preventDefault();
        setSettingsOpen(false);
        return;
      }
      // Same combos as the global shortcuts (useful in a browser preview). Match on
      // event.code: with Option held, macOS reports e.g. "˙" instead of "h" in event.key.
      const isShortcut = IS_MAC
        ? event.ctrlKey && event.altKey && event.metaKey
        : event.ctrlKey && event.altKey && event.shiftKey;
      if (!isShortcut) return;
      if (event.code === "KeyH") {
        event.preventDefault();
        toggleHud();
      } else if (event.code === "KeyS") {
        event.preventDefault();
        toggleSettings();
      } else if (event.code === "KeyL") {
        event.preventDefault();
        toggleLogs();
      }
    });
  }

  async function bootstrap() {
    renderShortcutHint();
    applyHudSettings();
    renderHudSettingsControls();
    renderDisplaySettingsControls();
    setupShortcuts();
    setupSettingsControls();
    await loadAppVersion();
    await syncServerPort();

    const savedMonitorId = localStorage.getItem(MONITOR_STORAGE_KEY);
    if (savedMonitorId) {
      await applySelectedMonitor(savedMonitorId, true);
    }

    let ready = false;
    while (!ready) {
      ready = await fetchServerInfo();
      if (!ready) {
        await new Promise((resolve) => setTimeout(resolve, 600));
      }
    }

    connectWebSocket();

    setInterval(() => {
      fetchServerInfo();
    }, 30000);
  }

  bootstrap();
})();
