/**
 * ChoshiDesk website — interactive components.
 *
 * Lightweight, self-contained enhancements driven by data attributes so
 * the same markup works everywhere:
 *
 *   data-tabs / .tab / .tab-panel      -> tab groups
 *   .copy-button inside .code-block    -> clipboard copy
 *   [data-comparison]                  -> before/after image slider
 *   .reveal                            -> scroll-reveal
 *   [data-lightbox]                    -> fullscreen image preview
 *   dialog[data-dialog]                -> backdrop-click close
 */

import { $, $$ } from "./utils.js?v=1796410886";

/** Tabs: button groups switching matching panels. */
function initTabs(root = document) {
  $$("[data-tabs]", root).forEach((group) => {
    const buttons = $$(".tab", group);
    const panels = $$(".tab-panel", group.closest("[data-tabs-root]") ?? group);
    const select = (index) => {
      buttons.forEach((button, i) => {
        const selected = i === index;
        button.setAttribute("aria-selected", String(selected));
        button.tabIndex = selected ? 0 : -1;
        if (selected) button.focus?.();
      });
      panels.forEach((panel, i) => {
        if (panel.dataset.tab === buttons[index]?.dataset.tab) {
          panel.hidden = false;
        } else if (i === index && !panel.dataset.tab) {
          panel.hidden = false;
        } else {
          panel.hidden = true;
        }
      });
    };

    buttons.forEach((button, index) => {
      button.setAttribute("role", "tab");
      button.addEventListener("click", () => select(index));
      button.addEventListener("keydown", (event) => {
        if (event.key !== "ArrowRight" && event.key !== "ArrowLeft") return;
        const target =
          event.key === "ArrowRight"
            ? (index + 1) % buttons.length
            : (index - 1 + buttons.length) % buttons.length;
        select(target);
        event.preventDefault();
      });
    });

    select(buttons.findIndex((button) => button.getAttribute("aria-selected") === "true") >= 0
      ? buttons.findIndex((button) => button.getAttribute("aria-selected") === "true")
      : 0);
  });
}

/** Copy-to-clipboard buttons inside code blocks. */
function initCopyButtons(root = document) {
  $$(".copy-button", root).forEach((button) => {
    button.addEventListener("click", async () => {
      const block = button.closest(".code-block");
      const text = block?.querySelector("pre")?.textContent ?? "";
      try {
        await navigator.clipboard.writeText(text);
      } catch {
        /* clipboard unavailable (insecure context) — select instead */
        const range = document.createRange();
        const pre = block?.querySelector("pre");
        if (pre) {
          range.selectNodeContents(pre);
          const selection = window.getSelection();
          selection?.removeAllRanges();
          selection?.addRange(range);
        }
      }
      const original = button.innerHTML;
      button.classList.add("is-copied");
      button.innerHTML = '<svg class="icon" aria-hidden="true"><use href="#icon-check"/></svg> Copied';
      window.setTimeout(() => {
        button.classList.remove("is-copied");
        button.innerHTML = original;
      }, 1600);
    });
  });
}

/** Before/after comparison slider. */
function initComparison(root = document) {
  $$("[data-comparison]", root).forEach((wrap) => {
    const after = wrap.querySelector(".comparison-after");
    const handle = wrap.querySelector(".comparison-handle");
    if (!after || !handle) return;

    const setPosition = (percent) => {
      const clamped = Math.min(100, Math.max(0, percent));
      after.style.width = `${clamped}%`;
      handle.style.left = `${clamped}%`;
    };

    const fromEvent = (event) => {
      const rect = wrap.getBoundingClientRect();
      return ((event.clientX - rect.left) / rect.width) * 100;
    };

    let dragging = false;

    wrap.addEventListener("pointerdown", (event) => {
      dragging = true;
      wrap.setPointerCapture(event.pointerId);
      setPosition(fromEvent(event));
    });

    wrap.addEventListener("pointermove", (event) => {
      if (dragging) setPosition(fromEvent(event));
    });

    wrap.addEventListener("pointerup", () => {
      dragging = false;
    });

    handle.addEventListener("keydown", (event) => {
      const current = parseFloat(after.style.width || "50");
      if (event.key === "ArrowLeft") setPosition(current - 2);
      if (event.key === "ArrowRight") setPosition(current + 2);
    });

    handle.setAttribute("role", "slider");
    handle.setAttribute("tabindex", "0");
    handle.setAttribute("aria-valuemin", "0");
    handle.setAttribute("aria-valuemax", "100");
    handle.setAttribute("aria-valuenow", "50");
    handle.setAttribute("aria-label", "Comparison position");
  });
}

/**
 * Scroll reveal with variants + stagger groups.
 *   class="reveal" data-reveal="up|left|right|scale|blur|none" data-delay="1..7"
 *   data-stagger-group on a parent auto-staggers its revealed children.
 */
function initReveals(root = document) {
  const revealEls = $$(".reveal, [data-stagger-group]", root);
  if (!revealEls.length) return;
  if (typeof IntersectionObserver === "undefined") {
    revealEls.forEach((el) => el.classList.add("is-visible"));
    return;
  }
  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add("is-visible");
          observer.unobserve(entry.target);
        }
      });
    },
    { rootMargin: "0px 0px -8% 0px", threshold: 0.08 },
  );
  revealEls.forEach((el) => observer.observe(el));
}

/** Animated counters: <span data-count="17000" data-suffix="+">0</span> */
function initCounters(root = document) {
  const els = $$("[data-count]", root);
  if (!els.length) return;
  const animate = (el) => {
    const target = parseFloat(el.dataset.count || "0");
    const suffix = el.dataset.suffix || "";
    const prefix = el.dataset.prefix || "";
    const duration = 1200;
    const start = performance.now();
    const format = (v) => {
      const n = Math.round(v);
      return prefix + n.toLocaleString("en-US") + suffix;
    };
    const tick = (now) => {
      const t = Math.min(1, (now - start) / duration);
      const eased = 1 - Math.pow(1 - t, 4);
      el.textContent = format(target * eased);
      if (t < 1) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  };
  if (typeof IntersectionObserver === "undefined") {
    els.forEach(animate);
    return;
  }
  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          animate(entry.target);
          observer.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.4 },
  );
  els.forEach((el) => observer.observe(el));
}

/** 3D tilt on hover: [data-tilt] (max 7deg, springy reset).
    Pointer events can fire several times per frame — the var writes are
    coalesced through one rAF so a fast mouse costs a single recalc. */
function initTilt(root = document) {
  if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  $$("[data-tilt]", root).forEach((el) => {
    const strength = parseFloat(el.dataset.tilt || "7");
    let frame = 0;
    let pending = null;
    el.addEventListener("pointermove", (event) => {
      pending = event;
      if (frame) return;
      frame = requestAnimationFrame(() => {
        frame = 0;
        const e = pending;
        pending = null;
        if (!e) return;
        const rect = el.getBoundingClientRect();
        const px = (e.clientX - rect.left) / rect.width - 0.5;
        const py = (e.clientY - rect.top) / rect.height - 0.5;
        el.style.setProperty("--ry", `${(px * strength).toFixed(2)}deg`);
        el.style.setProperty("--rx", `${(-py * strength).toFixed(2)}deg`);
      });
    });
    el.addEventListener("pointerleave", () => {
      pending = null;
      el.style.setProperty("--rx", "0deg");
      el.style.setProperty("--ry", "0deg");
    });
  });
}

/** Subtle parallax: [data-parallax="0.12"] shifts with scroll.
    Geometry is cached (one layout read per element on init/resize) and
    per-frame work is pure arithmetic + transform writes — no
    getBoundingClientRect in the scroll loop. Offscreen elements are
    skipped so long pages don't pay for what isn't visible. */
function initParallax(root = document) {
  if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  const els = $$("[data-parallax]", root);
  if (!els.length) return;
  const cache = new WeakMap();
  const measure = () => {
    const scrollY = window.scrollY;
    els.forEach((el) => {
      const rect = el.getBoundingClientRect();
      cache.set(el, {
        pageCenter: rect.top + scrollY + rect.height / 2,
        speed: parseFloat(el.dataset.parallax || "0.1"),
      });
    });
  };
  let ticking = false;
  const update = () => {
    ticking = false;
    const vh = window.innerHeight;
    const scrollY = window.scrollY;
    els.forEach((el) => {
      const entry = cache.get(el);
      if (!entry) return;
      const center = entry.pageCenter - scrollY - vh / 2;
      if (center < -vh || center > vh) return;
      el.style.transform = `translateY(${(-center * entry.speed).toFixed(1)}px)`;
    });
  };
  const onScroll = () => {
    if (!ticking) {
      ticking = true;
      requestAnimationFrame(update);
    }
  };
  const onResize = () => {
    measure();
    onScroll();
  };
  window.addEventListener("scroll", onScroll, { passive: true });
  window.addEventListener("resize", onResize, { passive: true });
  measure();
  update();
}

/** Spotlight hover: a radial gradient that follows the cursor
    (--spot-x/--spot-y). CSS paints it; JS just tracks. Stamped onto every
    [data-spotlight] element AND — automatically — onto the site's standard
    interactive surfaces (buttons, cards, nav items, pagination), so the
    whole site lights up under the cursor without annotating markup.
    Opt out per element with data-no-spotlight. */
const SPOTLIGHT_AUTO_SELECTOR = [
  ".btn",
  ".btn-icon",
  ".segmented-btn",
  ".tab",
  ".feature-card",
  ".platform-card",
  ".link-card",
  ".docs-gallery-card",
  ".floatnav-link",
  ".floatnav-menu-item",
  ".pagination-link",
  ".version-entry",
  ".faq-ask",
  ".shot-card",
  /* Sidebar + tree navigation: the glow sweeps here too. */
  ".docs-branch-link",
  ".docs-link",
  ".docs-sidebar-home",
  /* Changelog: version rail stops + release cards. */
  ".cl-stop",
  ".cl-release",
].join(", ");

function initSpotlight(root = document) {
  if (window.matchMedia("(pointer: coarse)").matches) return;
  const targets = new Set($$("[data-spotlight]", root));
  $$(SPOTLIGHT_AUTO_SELECTOR, root).forEach((el) => {
    if (!el.closest("[data-no-spotlight]")) targets.add(el);
  });

  targets.forEach((el) => {
    el.classList.add("has-spotlight");
    /* Coalesce the var writes through rAF — pointermove fires faster
       than frames, and each write schedules a recalc. */
    let frame = 0;
    let pending = null;
    el.addEventListener("pointermove", (event) => {
      pending = event;
      if (frame) return;
      frame = requestAnimationFrame(() => {
        frame = 0;
        const e = pending;
        pending = null;
        if (!e) return;
        const rect = el.getBoundingClientRect();
        el.style.setProperty("--spot-x", `${e.clientX - rect.left}px`);
        el.style.setProperty("--spot-y", `${e.clientY - rect.top}px`);
      });
    });
    /* The water rim is fully CSS-driven now (see components.css):
       rest drift -> hover glides to the opposite side -> leave glides
       home. No pointer listeners, no angle math, cannot jitter. */
  });
}

/* Magnetic drift retired: the spotlight hover is the whole show.
   Kept as a near-no-op so [data-magnetic] attributes stay harmless. */
function initMagnetic(root = document) {
  $$("[data-magnetic], .btn", root).forEach((el) => {
    if (el.dataset.magneticBound) return;
    el.dataset.magneticBound = "1";
  });
}

/** Fullscreen album lightbox via dialog: transparent stage, arrow
    navigation across every [data-lightbox] on the page, position counter,
    keyboard (Esc / ← →) and action buttons (open full, copy link). */
function initLightbox(root = document) {
  const images = Array.from($$("[data-lightbox]", root));
  if (!images.length) return;

  const dialog = document.createElement("dialog");
  dialog.className = "lightbox";
  dialog.setAttribute("aria-label", "Image preview");
  dialog.innerHTML = `
    <div class="lightbox-chrome">
      <span class="lightbox-counter"></span>
      <div class="lightbox-actions">
        <a class="btn-icon lightbox-action" data-lightbox-full href="#" target="_blank" rel="noopener"
           aria-label="Open full size" data-tooltip="Open full size">
          <svg class="icon" aria-hidden="true"><use href="#icon-external"/></svg>
        </a>
        <button class="btn-icon lightbox-action" data-lightbox-copy aria-label="Copy image address" data-tooltip="Copy address">
          <svg class="icon" aria-hidden="true"><use href="#icon-copy"/></svg>
        </button>
        <button class="btn-icon lightbox-close" data-lightbox-close aria-label="Close preview" data-tooltip="Close">
          <svg class="icon" aria-hidden="true"><use href="#icon-close"/></svg>
        </button>
      </div>
    </div>
    <div class="lightbox-stage">
      <button class="lightbox-nav lightbox-prev" data-lightbox-prev aria-label="Previous image">
        <svg class="icon" aria-hidden="true"><use href="#icon-arrow-left"/></svg>
      </button>
      <div class="lightbox-frame"><img alt="" /></div>
      <button class="lightbox-nav lightbox-next" data-lightbox-next aria-label="Next image">
        <svg class="icon" aria-hidden="true"><use href="#icon-arrow-right"/></svg>
      </button>
    </div>
    <p class="lightbox-caption"></p>`;
  document.body.appendChild(dialog);

  const img = dialog.querySelector("img");
  const caption = dialog.querySelector(".lightbox-caption");
  const counter = dialog.querySelector(".lightbox-counter");
  const fullLink = dialog.querySelector("[data-lightbox-full]");
  let current = 0;

  function show(index) {
    current = (index + images.length) % images.length;
    const source = images[current];
    const full = source.dataset.full ?? source.getAttribute("href") ?? source.src;
    img.src = full;
    img.alt = source.getAttribute("alt") || source.getAttribute("aria-label") || "";
    caption.textContent = source.dataset.caption
      ?? source.querySelector(".shot-caption")?.textContent ?? "";
    counter.textContent = `${current + 1} / ${images.length}`;
    fullLink.href = full;
    const many = images.length > 1;
    dialog.querySelector("[data-lightbox-prev]").hidden = !many;
    dialog.querySelector("[data-lightbox-next]").hidden = !many;
    /* Crossfade between photos */
    img.animate?.(
      [{ opacity: 0, transform: "scale(0.985)" }, { opacity: 1, transform: "scale(1)" }],
      { duration: 220, easing: "cubic-bezier(0.22, 1, 0.36, 1)" }
    );
  }

  images.forEach((source, index) => {
    source.addEventListener("click", (event) => {
      event.preventDefault();
      show(index);
      if (!dialog.open) dialog.showModal();
    });
  });

  dialog.querySelector("[data-lightbox-close]").addEventListener("click", () => dialog.close());
  dialog.querySelector("[data-lightbox-prev]").addEventListener("click", () => show(current - 1));
  dialog.querySelector("[data-lightbox-next]").addEventListener("click", () => show(current + 1));
  dialog.addEventListener("click", (event) => {
    if (event.target === dialog || event.target.closest(".lightbox-frame") === event.target) {
      if (event.target === dialog) dialog.close();
    }
  });
  dialog.addEventListener("keydown", (event) => {
    if (event.key === "ArrowLeft") show(current - 1);
    if (event.key === "ArrowRight") show(current + 1);
  });
  dialog.querySelector("[data-lightbox-copy]").addEventListener("click", async (event) => {
    const btn = event.currentTarget;
    try {
      await navigator.clipboard.writeText(new URL(fullLink.href, window.location.origin).href);
      btn.dataset.tooltip = "Copied!";
      window.setTimeout(() => (btn.dataset.tooltip = "Copy address"), 1400);
    } catch { /* clipboard unavailable — ignore */ }
  });
}

/** Close dialogs on backdrop click — routed through the site-wide
    animated close (a custom event main.js listens for) so outside clicks
    play the same exit animation as Close/Done/Esc. */
function initDialogs(root = document) {
  $$("dialog[data-dialog]", root).forEach((dialog) => {
    dialog.addEventListener("click", (event) => {
      const rect = dialog.getBoundingClientRect();
      const outside =
        event.clientX < rect.left ||
        event.clientX > rect.right ||
        event.clientY < rect.top ||
        event.clientY > rect.bottom;
      if (outside) {
        /* Dispatch ON the dialog: main.js's handler reads
           event.target.closest("dialog") — dispatching on document made
           that null and every backdrop click skipped the animation. */
        if (!dialog.dispatchEvent(new CustomEvent("choshi:close-dialog", { bubbles: true, cancelable: true }))) {
          return; // main.js handled the animated close
        }
        dialog.close();
      }
    });
  });
}

/** Update the current year in footer elements. */
function initYears() {
  $$("[data-year]").forEach((element) => {
    element.textContent = String(new Date().getFullYear());
  });
}

/** Visitor platform auto-detect: highlights the visitor's OS chip in the
    hero deck, personalizes every [data-dl-label] button, and deep-links
    to the matching platform card on the download page. Pure UA sniffing —
    no network, no persistence. */
function detectPlatform() {
  const ua = navigator.userAgent;
  const isTouch = /Android|iPhone|iPad|iPod/i.test(ua) || (navigator.maxTouchPoints > 1 && /Mac/.test(ua) && navigator.maxTouchPoints > 1 && /iPhone|iPad/i.test(navigator.userAgent || " "));
  if (/Android/i.test(ua)) return "android";
  if (/iPhone|iPad|iPod/i.test(ua)) return "ios";
  if (/Mac/i.test(ua) && navigator.maxTouchPoints > 1) return "ios"; /* iPadOS 13+ reports as Mac */
  if (/Win/i.test(ua)) return "windows";
  if (/Mac/i.test(ua)) return "macos";
  if (/Linux|X11/i.test(ua)) return "linux";
  return null;
}

function initPlatformDetect() {
  const os = detectPlatform();
  if (!os) return;
  const names = { windows: "Windows", macos: "macOS", linux: "Linux", android: "Android", ios: "iOS" };
  /* Light the visitor's chip in any hero platform deck. */
  const chip = document.querySelector(`.hero-platform[data-os="${os}"]`);
  if (chip) {
    chip.classList.add("is-your-platform");
    chip.setAttribute("data-tooltip", `Your platform — ${chip.getAttribute("data-tooltip") || names[os]}`);
  }
  /* Personalize the download buttons. */
  document.querySelectorAll("[data-dl-label] span").forEach((el) => {
    el.textContent = `Download for ${names[os]}`;
  });
  /* And carry the platform to the download page through the URL —
     download.md reads ?os= and glows the matching card. */
  document.querySelectorAll('a[href*="download"]').forEach((a) => {
    try {
      const url = new URL(a.getAttribute("href"), location.href);
      if (url.pathname.endsWith("/download/") || url.pathname.endsWith("download.html")) {
        url.searchParams.set("os", os);
        a.setAttribute("href", url.pathname + url.search);
      }
    } catch (e) { /* relative href edge — ignore */ }
  });
}

export function initComponents() {
  initTabs();
  initCopyButtons();
  initComparison();
  initReveals();
  initCounters();
  initTilt();
  initParallax();
  initMagnetic();
  initSpotlight();
  initLightbox();
  initDialogs();
  initYears();
  initPlatformDetect();
}
