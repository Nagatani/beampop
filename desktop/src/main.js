(() => {
  const DEFAULT_API_BASE = "http://127.0.0.1:4000";
  const MAX_ACTIVE_REACTIONS = 120;

  const stageEl = document.getElementById("reaction-stage");
  const hudEl = document.getElementById("hud");
  const qrContainerEl = document.getElementById("qr-container");
  const lanUrlEl = document.getElementById("lan-url");
  const studentCountEl = document.getElementById("student-count");
  const wsDotEl = document.getElementById("ws-dot");

  let ws = null;
  let wsUrl = "ws://127.0.0.1:4000/ws/host";
  let reconnectDelay = 1000;
  let reconnectTimer = null;
  let pingTimer = null;
  let renderedUrl = null;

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

  function spawnReaction(emoji) {
    if (!emoji) return;

    // Cap active DOM nodes under heavy bursts
    while (stageEl.childElementCount >= MAX_ACTIVE_REACTIONS) {
      stageEl.firstElementChild?.remove();
    }

    const el = document.createElement("span");
    el.className = "reaction-item";
    el.textContent = emoji;

    // Random horizontal position (6% .. 90% to keep inside screen)
    const x = 6 + Math.random() * 84;
    const size = 44 + Math.round(Math.random() * 24);
    const duration = (2.6 + Math.random() * 1.4).toFixed(2);
    const swayDuration = (1.0 + Math.random() * 0.9).toFixed(2);
    const drift = Math.round(14 + Math.random() * 28);

    el.style.left = `${x.toFixed(2)}vw`;
    el.style.setProperty("--size", `${size}px`);
    el.style.setProperty("--duration", `${duration}s`);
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

    // Safety fallback timer in case animationend doesn't fire
    setTimeout(cleanup, Math.ceil(parseFloat(duration) * 1000) + 400);

    stageEl.appendChild(el);
  }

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
        if (msg.type === "reaction" && typeof msg.emoji === "string") {
          spawnReaction(msg.emoji);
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
    // 1. Tauri global shortcut event emitted from Rust (works even in click-through mode)
    const tauriEvent = window.__TAURI__?.event;
    if (tauriEvent && typeof tauriEvent.listen === "function") {
      tauriEvent.listen("toggle-hud", () => {
        toggleHud();
      });
    }

    // 2. Fallback browser keyboard shortcut when window has focus
    window.addEventListener("keydown", (event) => {
      const isModifier = event.metaKey || event.ctrlKey;
      if (isModifier && event.shiftKey && event.key.toLowerCase() === "h") {
        event.preventDefault();
        toggleHud();
      }
    });
  }

  async function bootstrap() {
    setupShortcuts();

    // Poll until the local Elixir server is ready
    let ready = false;
    while (!ready) {
      ready = await fetchServerInfo();
      if (!ready) {
        await new Promise((resolve) => setTimeout(resolve, 600));
      }
    }

    connectWebSocket();

    // Periodically refresh LAN IP in case Wi-Fi network changes
    setInterval(() => {
      fetchServerInfo();
    }, 30000);
  }

  bootstrap();
})();
