(() => {
  const DEFAULT_API_BASE = "http://127.0.0.1:4000";
  const MAX_ACTIVE_REACTIONS = 120;
  const STORAGE_KEY = "beampop.config.v1";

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

  // Settings elements
  const settingsBackdropEl = document.getElementById("settings-backdrop");
  const settingsCloseBtn = document.getElementById("settings-close-btn");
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
  let activeEmojiInput = null;
  let toastTimer = null;

  let draftConfig = cloneConfig(loadSavedConfig() || DEFAULT_CONFIG);

  function cloneConfig(cfg) {
    return JSON.parse(JSON.stringify(cfg));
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
    const invoke = window.__TAURI__?.core?.invoke;
    if (typeof invoke === "function") {
      try {
        await invoke("set_click_through", { ignore });
      } catch (_err) {
        // Ignore outside Tauri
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
    hudEl.classList.toggle("hidden");
  }

  async function setSettingsOpen(open) {
    settingsOpen = open;
    settingsBackdropEl.classList.toggle("hidden", !open);
    if (open) {
      renderSettingsEditor();
      await setClickThrough(false);
    } else {
      await setClickThrough(true);
    }
  }

  function toggleSettings() {
    setSettingsOpen(!settingsOpen);
  }

  // --- Floating overlay renderer ---

  function appendFloatingElement(el, opts = {}) {
    while (stageEl.childElementCount >= MAX_ACTIVE_REACTIONS) {
      stageEl.firstElementChild?.remove();
    }

    const minX = opts.minX ?? 6;
    const maxX = opts.maxX ?? 88;
    const x = minX + Math.random() * Math.max(1, maxX - minX);
    const duration = (opts.baseDuration ?? 2.8) + Math.random() * 1.4;
    const swayDuration = (1.0 + Math.random() * 0.9).toFixed(2);
    const drift = Math.round((opts.maxDrift ?? 24) * (0.4 + Math.random() * 0.6));

    el.style.left = `${x.toFixed(2)}vw`;
    el.style.setProperty("--duration", `${duration.toFixed(2)}s`);
    el.style.setProperty("--sway-duration", `${swayDuration}s`);
    el.style.setProperty("--drift", `${drift}px`);

    let removed = false;
    const cleanup = () => {
      if (removed) return;
      removed = true;
      el.remove();
    };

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
    const value = msg.value || msg.emoji || "";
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
      appendFloatingElement(el, { minX: 8, maxX: 74, baseDuration: 3.3, maxDrift: 16 });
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
    appendFloatingElement(el, { minX: 10, maxX: 60, baseDuration: 4.2, maxDrift: 12 });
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
    const res = await fetch(`${DEFAULT_API_BASE}/api/config`, {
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

  function setupSettingsControls() {
    renderPresetChips();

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
      draftConfig.max_text_length = Number.isFinite(val) ? Math.min(100, Math.max(5, val)) : 40;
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
      renderSettingsEditor();
      showToast("デフォルト設定を読み込みました（「保存して反映」で適用）");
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
        max_text_length: Math.min(100, Math.max(5, parseInt(maxTextLengthInput.value, 10) || 40))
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
      const res = await fetch(`${DEFAULT_API_BASE}/api/info`, { cache: "no-store" });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const info = await res.json();
      if (info.url) renderQr(info.url);
      if (info.ws_host_url) wsUrl = info.ws_host_url;
      if (typeof info.student_count === "number") {
        updateStudentCount(info.student_count);
      }
      return true;
    } catch (_err) {
      return false;
    }
  }

  function connectWebSocket() {
    clearTimeout(reconnectTimer);
    clearInterval(pingTimer);
    setWsState("");

    try {
      ws = new WebSocket(wsUrl);
    } catch (_err) {
      scheduleReconnect();
      return;
    }

    ws.addEventListener("open", () => {
      reconnectDelay = 1000;
      setWsState("connected");
      pingTimer = setInterval(() => {
        if (ws && ws.readyState === WebSocket.OPEN) {
          ws.send(JSON.stringify({ type: "ping" }));
        }
      }, 25000);
    });

    ws.addEventListener("message", (event) => {
      try {
        const msg = JSON.parse(event.data);
        if (msg.type === "reaction") {
          spawnReaction(msg);
        } else if (msg.type === "text" && typeof msg.text === "string") {
          spawnComment(msg.text);
        } else if (msg.type === "stats" && typeof msg.student_count === "number") {
          updateStudentCount(msg.student_count);
        }
      } catch (_err) {
        // Ignore malformed payloads
      }
    });

    ws.addEventListener("close", () => {
      clearInterval(pingTimer);
      setWsState("disconnected");
      scheduleReconnect();
    });

    ws.addEventListener("error", () => {
      if (ws) ws.close();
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

  function setupShortcuts() {
    const tauriEvent = window.__TAURI__?.event;
    if (tauriEvent && typeof tauriEvent.listen === "function") {
      tauriEvent.listen("toggle-hud", () => toggleHud());
      tauriEvent.listen("toggle-settings", () => toggleSettings());
    }

    window.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && settingsOpen) {
        event.preventDefault();
        setSettingsOpen(false);
        return;
      }
      const isModifier = event.metaKey || event.ctrlKey;
      if (isModifier && event.shiftKey && event.key.toLowerCase() === "h") {
        event.preventDefault();
        toggleHud();
      } else if (isModifier && event.shiftKey && event.key.toLowerCase() === "s") {
        event.preventDefault();
        toggleSettings();
      }
    });
  }

  async function bootstrap() {
    setupShortcuts();
    setupSettingsControls();

    let ready = false;
    while (!ready) {
      ready = await fetchServerInfo();
      if (!ready) {
        await new Promise((resolve) => setTimeout(resolve, 600));
      }
    }

    // Push persisted instructor customization to the local server on startup
    const saved = loadSavedConfig();
    if (saved) {
      try {
        const synced = await syncConfigToServer(saved);
        draftConfig = cloneConfig(synced);
      } catch (_err) {
        // Keep defaults if sync fails
      }
    }

    connectWebSocket();

    setInterval(() => {
      fetchServerInfo();
    }, 30000);
  }

  bootstrap();
})();
