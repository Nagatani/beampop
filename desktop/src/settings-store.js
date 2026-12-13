/**
 * Instructor-side settings: defaults, validation and localStorage persistence
 * for the reaction config, HUD placement and reaction display style.
 * Exposed as window.BeamPopStore (loaded before main.js).
 */
(() => {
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

  function persistDisplaySettings(settings) {
    try {
      localStorage.setItem(DISPLAY_STORAGE_KEY, JSON.stringify(settings));
    } catch (_err) {
      // Ignore quota errors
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

  function persistHudSettings(settings) {
    try {
      localStorage.setItem(HUD_STORAGE_KEY, JSON.stringify(settings));
    } catch (_err) {
      // Ignore quota errors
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

  window.BeamPopStore = {
    STORAGE_KEY,
    HUD_STORAGE_KEY,
    DISPLAY_STORAGE_KEY,
    MONITOR_STORAGE_KEY,
    DISPLAY_STYLES,
    DEFAULT_DISPLAY_SETTINGS,
    HUD_POS_LABELS,
    DEFAULT_HUD_SETTINGS,
    PRESET_EMOJIS,
    DEFAULT_CONFIG,
    cloneConfig,
    loadDisplaySettings,
    persistDisplaySettings,
    loadHudSettings,
    persistHudSettings,
    loadSavedConfig,
    persistConfig
  };
})();
