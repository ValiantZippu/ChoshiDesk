/**
 * ChoshiDesk website — immersive slide pages.
 *
 * Loaded only when <body data-shell="immersive"> (see layouts/landing.html).
 * Adds what CSS cannot do on its own:
 *
 *   1. A section rail generated from the slides themselves, so navigation is
 *      non-linear — you can jump straight to any screen instead of scrolling
 *      through the ones before it.
 *   2. Active-slide tracking via IntersectionObserver (also drives the rail).
 *   3. Keyboard section navigation (↑ ↓ PageUp PageDown Home End).
 *
 * The floating bar itself (More menu, progress, scrolled state) is wired in
 * main.js, because it is on every page, not just slide pages.
 *
 * Deliberately no wheel hijacking: scroll-snap in slides.css gives the
 * one-screen-at-a-time feel, and the browser keeps native scrolling.
 */

const SLIDE_SELECTOR = "[data-slide]";
const reduceMotion = () =>
  document.body.classList.contains("reduce-motion") ||
  window.matchMedia("(prefers-reduced-motion: reduce)").matches;

function slideLabel(slide, index) {
  return (
    slide.dataset.label ||
    slide.querySelector(".slide-kicker, .hero-title, .slide-title")?.textContent?.trim() ||
    `Section ${index + 1}`
  );
}

function initRail(slides, scrollTo) {
  const rail = document.querySelector("[data-slide-rail]");
  if (!rail || slides.length === 0) return { setActive: () => {} };

  /* Reparent to <body>: block-level transform/transition ancestors (page
     transitions, reveals) silently turn position:fixed into "fixed to the
     ancestor", which made the rail scroll away with the page. */
  if (rail.parentElement !== document.body) document.body.appendChild(rail);

  const items = slides.map((slide, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "slide-rail-item";
    button.dataset.label = slideLabel(slide, index);
    button.setAttribute("aria-label", `Go to ${button.dataset.label}`);
    const label = document.createElement("span");
    label.className = "rail-label";
    label.textContent = button.dataset.label;
    button.appendChild(label);
    button.addEventListener("click", () => scrollTo(index));
    rail.appendChild(button);
    return button;
  });

  return {
    setActive(index) {
      items.forEach((item, i) => {
        const active = i === index;
        item.classList.toggle("is-active", active);
        item.setAttribute("aria-current", active ? "true" : "false");
      });
    },
  };
}

function init() {
  const slides = Array.from(document.querySelectorAll(SLIDE_SELECTOR));
  if (slides.length === 0) return;

  const scrollTo = (index) => {
    const slide = slides[index];
    if (!slide) return;
    slide.scrollIntoView({
      behavior: reduceMotion() ? "auto" : "smooth",
      block: "start",
    });
  };

  const rail = initRail(slides, scrollTo);

  /* Active slide tracking. */
  if (typeof IntersectionObserver !== "undefined") {
    const observer = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (!entry.isIntersecting) return;
          rail.setActive(slides.indexOf(entry.target));
        });
      },
      { rootMargin: "-45% 0px -45% 0px", threshold: 0 },
    );
    slides.forEach((slide) => observer.observe(slide));
  }
  rail.setActive(0);

  /* Middle-button autoscroll (Windows/Linux) fights scroll-snap: the
     browser's autoscroll keeps re-snapping to the current slide, so the
     page feels stuck on the first screen. Drop snap + smooth behavior
     while the middle button is held; restore shortly after release.
     Plain middle-clicks (new tab) only lose snap for a blink. */
  let snapTimer = 0;
  const restoreScroll = () => {
    window.clearTimeout(snapTimer);
    snapTimer = window.setTimeout(() => {
      document.documentElement.style.removeProperty("scroll-snap-type");
      document.documentElement.style.removeProperty("scroll-behavior");
    }, 150);
  };
  document.addEventListener("mousedown", (event) => {
    if (event.button !== 1) return;
    window.clearTimeout(snapTimer);
    document.documentElement.style.scrollSnapType = "none";
    document.documentElement.style.scrollBehavior = "auto";
  });
  document.addEventListener("mouseup", (event) => {
    if (event.button === 1) restoreScroll();
  });
  document.addEventListener("scrollend", restoreScroll);

  /* Scroll cue buttons advance one slide. */
  document.querySelectorAll("[data-slide-next]").forEach((button) => {
    button.addEventListener("click", () => {
      const current = slides.findIndex((slide) => {
        const box = slide.getBoundingClientRect();
        return box.top >= -1 && box.top < window.innerHeight * 0.5;
      });
      scrollTo(Math.min(slides.length - 1, (current < 0 ? 0 : current) + 1));
    });
  });

  /* Keyboard section navigation — never while typing or in a dialog. */
  document.addEventListener("keydown", (event) => {
    if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey) return;
    const target = event.target;
    if (
      target instanceof HTMLElement &&
      target.closest("input, textarea, select, [contenteditable='true']")
    ) {
      return;
    }
    if (document.querySelector("dialog[open]")) return;

    const current = slides.reduce((best, slide, index) => {
      const distance = Math.abs(slide.getBoundingClientRect().top);
      return distance < best.distance ? { index, distance } : best;
    }, { index: 0, distance: Infinity }).index;

    let next = null;
    if (event.key === "ArrowDown" || event.key === "PageDown") next = current + 1;
    else if (event.key === "ArrowUp" || event.key === "PageUp") next = current - 1;
    else if (event.key === "Home") next = 0;
    else if (event.key === "End") next = slides.length - 1;
    else return;

    if (next < 0 || next >= slides.length || next === current) return;
    event.preventDefault();
    scrollTo(next);
  });
}

if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", init);
} else {
  init();
}
