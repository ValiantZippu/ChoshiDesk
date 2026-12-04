/**
 * Dot popup bar — the Notion-style section rail, on EVERY page.
 *
 * Rest state: a quiet column of dots on the right edge. Hover: it unfolds
 * into the full section list with labels (the same .slide-rail styles the
 * homepage uses — slides.css loads site-wide).
 *
 * Sections come from the page's own structure: h2/h3 headings with ids
 * (the docs TOC extension provides them), falling back to top-level
 * content sections. The landing page already renders its own rail
 * (slides.js), so this skips it.
 */

function collectSections() {
  const main = document.querySelector("main");
  if (!main) return [];

  /* Preferred: headings with stable ids (docs/wiki/guides TOCs). */
  let nodes = [...main.querySelectorAll("h2[id], h3[id]")];

  /* Fallback: major sections without ids — use their first heading or
     synthesize from data-label. */
  if (nodes.length < 2) {
    const blocks = [...main.querySelectorAll("section[data-label], section[id]")];
    nodes = blocks
      .map((block) => {
        const heading = block.querySelector("h1, h2, h3");
        return heading
          ? { id: block.id || heading.id || null, text: block.dataset.label || heading.textContent.trim() }
          : null;
      })
      .filter(Boolean);
  }

  return nodes
    .map((node) => {
      /* Headings come as elements; fallback sections as {id, text}. */
      const el = node.nodeType === 1 ? node : null;
      let id = el ? el.id || null : node.id || null;
      const text = (el ? el.textContent : node.text || "").trim().split("\n")[0];
      /* Sections without ids (plain content pages): stamp a stable one. */
      if (!id && text) {
        id = "dot-" + text.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 40);
        if (el && !document.getElementById(id)) el.id = id;
        else id = null;
      }
      return id && text ? { id, text } : null;
    })
    .filter(Boolean)
    .slice(0, 14);
}

function initDotRail() {
  /* Landing page owns its rail. Tiny pages don't need one. */
  if (document.querySelector("[data-slide-rail]")) return;
  if (window.matchMedia("(pointer: coarse)").matches) return;

  const sections = collectSections();
  if (sections.length < 3) return;

  const rail = document.createElement("nav");
  rail.className = "slide-rail";
  rail.setAttribute("data-dot-rail", "");
  rail.setAttribute("aria-label", "Page sections");
  /* Two columns only when the list is long — short pages stay a single
     quiet column no matter how wide the viewport is. */
  if (sections.length >= 10) rail.classList.add("is-many");

  const buttons = sections.map((section) => {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "slide-rail-item";
    button.dataset.label = section.text.length > 42 ? section.text.slice(0, 40) + "…" : section.text;
    button.setAttribute("aria-label", `Go to ${button.dataset.label}`);
    const label = document.createElement("span");
    label.className = "rail-label";
    label.textContent = button.dataset.label;
    button.appendChild(label);
    button.addEventListener("click", () => {
      document.getElementById(section.id)?.scrollIntoView({
        behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
        block: "start",
      });
    });
    rail.appendChild(button);
    return button;
  });

  document.body.appendChild(rail);

  /* Active-dot tracking. */
  const setActive = (index) => {
    buttons.forEach((button, i) => {
      const active = i === index;
      button.classList.toggle("is-active", active);
      button.setAttribute("aria-current", active ? "true" : "false");
    });
  };

  if (typeof IntersectionObserver !== "undefined") {
    const observer = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (!entry.isIntersecting) return;
          const index = sections.findIndex((s) => s.id === entry.target.id);
          if (index >= 0) setActive(index);
        });
      },
      { rootMargin: "-30% 0px -60% 0px", threshold: 0 },
    );
    sections.forEach((section) => {
      const target = document.getElementById(section.id);
      if (target) observer.observe(target);
    });
  }
  setActive(0);
}

/* ================= Scroll deck =================
   The bottom companion to the dot rail (Discord's "jump to present",
   beefed): live scroll %, one-tap Top / Middle / Bottom jumps, a search
   launcher and pin slots. Appears once the page is actually scrollable
   and the reader has left the top. */
const DECK_PIN_KEY = "deck-pins";

function loadPins() {
  try { return JSON.parse(localStorage.getItem(DECK_PIN_KEY) || "[]"); }
  catch { return []; }
}

function savePins(pins) {
  try { localStorage.setItem(DECK_PIN_KEY, JSON.stringify(pins.slice(0, 3))); } catch {}
}

function initScrollDeck() {
  if (window.matchMedia("(pointer: coarse)").matches) return;
  if (document.querySelector("[data-scroll-deck]")) return;

  const deck = document.createElement("div");
  deck.className = "scroll-deck";
  deck.setAttribute("data-scroll-deck", "");
  deck.setAttribute("role", "navigation");
  deck.setAttribute("aria-label", "Scroll position");
  deck.innerHTML = `
    <button class="deck-jump" type="button" data-jump="top" data-tooltip="Top of page" aria-label="Back to top">
      <svg class="icon" aria-hidden="true"><use href="#icon-arrow-up"/></svg>
    </button>
    <span class="deck-readout" aria-live="polite">0<small>%</small></span>
    <button class="deck-jump" type="button" data-jump="middle" data-tooltip="Middle of page" aria-label="Jump to middle">
      <svg class="icon" aria-hidden="true"><use href="#icon-align-center"/></svg>
    </button>
    <button class="deck-jump" type="button" data-jump="bottom" data-tooltip="Bottom of page" aria-label="Jump to bottom">
      <svg class="icon" aria-hidden="true"><use href="#icon-arrow-down"/></svg>
    </button>
    <span class="deck-sep" aria-hidden="true"></span>
    <button class="deck-jump" type="button" data-deck-search data-tooltip="Search (Ctrl K)" aria-label="Search">
      <svg class="icon" aria-hidden="true"><use href="#icon-search"/></svg>
    </button>
    <span class="deck-pins" aria-hidden="true"></span>
  `;
  document.body.appendChild(deck);

  const readout = deck.querySelector(".deck-readout");
  const jump = (where) => {
    const max = document.documentElement.scrollHeight - window.innerHeight;
    const target = where === "top" ? 0 : where === "bottom" ? max : Math.round(max / 2);
    window.scrollTo({
      top: target,
      behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
    });
  };
  deck.querySelectorAll("[data-jump]").forEach((b) =>
    b.addEventListener("click", () => jump(b.dataset.jump)));
  deck.querySelector("[data-deck-search]")?.addEventListener("click", () =>
    document.dispatchEvent(new CustomEvent("choshi:open-search")));

  /* Pinned shortcuts: up to three saved destinations (click a pin to go,
     it stores a CSS-selector-free anchor: the section id saved by the
     dot rail). Right now pins come from the dot rail's "pin this"
     button; empty slots render as quiet dashes. */
  const pinsWrap = deck.querySelector(".deck-pins");
  const renderPins = () => {
    const pins = loadPins();
    pinsWrap.innerHTML = "";
    pins.forEach((pin) => {
      const el = document.createElement("button");
      el.className = "deck-pin";
      el.type = "button";
      el.dataset.tooltip = pin.label;
      el.setAttribute("aria-label", `Go to ${pin.label}`);
      el.innerHTML = `<svg class="icon" aria-hidden="true"><use href="#icon-pin"/></svg>`;
      el.addEventListener("click", () => {
        const target = document.getElementById(pin.id);
        if (target) target.scrollIntoView({ behavior: "smooth", block: "start" });
      });
      pinsWrap.appendChild(el);
    });
  };
  renderPins();
  window.addEventListener("choshi:pins-changed", renderPins);

  /* Live readout + visibility. rAF-fanned like the topbar progress. */
  let queued = false;
  const update = () => {
    queued = false;
    const max = document.documentElement.scrollHeight - window.innerHeight;
    const ratio = max > 0 ? Math.min(1, Math.max(0, window.scrollY / max)) : 0;
    readout.innerHTML = `${Math.round(ratio * 100)}<small>%</small>`;
    const scrollable = max > 400;
    deck.classList.toggle("is-active", scrollable && window.scrollY > 320);
  };
  window.addEventListener("scroll", () => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(update);
  }, { passive: true });
  window.addEventListener("resize", update, { passive: true });
  update();
}

if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", () => {
    initDotRail();
    initScrollDeck();
  });
} else {
  initDotRail();
  initScrollDeck();
}
