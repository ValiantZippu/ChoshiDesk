/**
 * ChoshiDesk website — cinematic page transitions.
 *
 * Strategy (2026):
 *   1. Native cross-document View Transitions (@view-transition in
 *      animations.css): Chromium freezes the old page, navigates instantly,
 *      and cross-fades into the new one — zero artificial delay. The
 *      ::view-transition animations (ink cross-fade + rise) are our signature.
 *   2. Fallback (no View Transition support): a fast 200ms ink dip plays
 *      before navigating, and the new page staggers in on load.
 *
 * Navigation is never delayed when View Transitions are active — the browser
 * handles continuity, so clicks feel instant.
 *
 * Respects reduced motion (CSS `navigation: none` + JS checks).
 * Skips: external links, new tabs, downloads, same-page anchors,
 * dialog-open state, and modified clicks (ctrl/cmd/shift/middle).
 */

const FALLBACK_LEAVE_MS = 200;
const root = document.documentElement;

function reducedMotion() {
  return (
    document.body.classList.contains("reduce-motion") ||
    window.matchMedia("(prefers-reduced-motion: reduce)").matches
  );
}

function isInternalLink(anchor) {
  if (!anchor || anchor.tagName !== "A") return false;
  const href = anchor.getAttribute("href");
  if (!href || href.startsWith("#") || href.startsWith("mailto:") || href.startsWith("tel:")) return false;
  if (anchor.target === "_blank" || anchor.hasAttribute("download")) return false;
  if (anchor.origin !== window.location.origin) return false;
  // Same-page anchor — let the browser smooth-scroll instead.
  try {
    const target = new URL(anchor.href);
    if (target.pathname === window.location.pathname && target.hash) return false;
  } catch {
    return false;
  }
  return true;
}

function playEntrance() {
  const main = document.getElementById("mainContent");
  if (!main) return;
  if (reducedMotion()) {
    root.removeAttribute("data-transition");
    return;
  }

  // Mark entering only while the stagger plays — no lingering attribute,
  // no wipe overlay involvement (the wipe is fallback-only now).
  main.classList.add("page-enter");

  // Stagger any [data-enter] children for extra choreography.
  main.querySelectorAll("[data-enter]").forEach((el, i) => {
    el.style.animationDelay = `${Math.min(i * 50, 300)}ms`;
    el.classList.add("animate-in");
  });

  window.setTimeout(() => main.classList.remove("page-enter"), 700);
}

function navigateWithFallback(url) {
  if (reducedMotion()) {
    window.location.href = url;
    return;
  }

  if (document.startViewTransition) {
    // The browser handles continuity natively — navigate immediately.
    window.location.href = url;
    return;
  }

  // Fallback: fast ink dip so the eye has something to follow.
  root.setAttribute("data-transition", "leaving");
  window.setTimeout(() => {
    window.location.href = url;
  }, FALLBACK_LEAVE_MS);
}

function initTransitions() {
  playEntrance();

  document.addEventListener(
    "click",
    (event) => {
      if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      if (event.button !== 0) return;
      if (document.querySelector("dialog[open]")) return;

      const anchor = event.target.closest?.("a");
      if (!isInternalLink(anchor)) return;

      event.preventDefault();
      const url = anchor.href;
      // Close any open menus first so they don't freeze mid-transition.
      document.querySelectorAll(".floatnav-more.is-open").forEach((el) => el.classList.remove("is-open"));
      navigateWithFallback(url);
    },
    { capture: true },
  );

  // Re-play entrance when restoring from the back/forward cache.
  window.addEventListener("pageshow", (event) => {
    if (event.persisted) playEntrance();
  });
}

export { initTransitions };
