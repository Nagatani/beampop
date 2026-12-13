/**
 * Floating reaction renderer for the transparent overlay stage. Each display
 * style positions an element, animates it via CSS (see styles.css) and removes
 * it when its animation ends. Exposed as window.BeamPopOverlay.
 */
(() => {
  const MAX_ACTIVE_REACTIONS = 120;

  const SPEED_MULTIPLIERS = {
    slow: 1.45,
    normal: 1.0,
    fast: 0.65
  };

  /**
   * @param {HTMLElement} stageEl container the reactions are appended to
   * @param {() => object} getDisplaySettings returns the current display settings
   */
  function createOverlay(stageEl, getDisplaySettings) {
    function appendFloatingElement(el, opts = {}) {
      const displaySettings = getDisplaySettings();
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

    return { spawnReaction, spawnComment };
  }

  window.BeamPopOverlay = { createOverlay };
})();
