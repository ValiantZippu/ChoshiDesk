/**
 * ChoshiDesk website — bootstrap.
 *
 * Initializes the theme engine, interactive components, and the command
 * palette, then wires the floating site bar (partials/floatnav.html) and the
 * appearance dialog. The site has exactly one navigation system now: the
 * floating bar, which stays fixed while the page scrolls.
 */

import { theme } from "./theme.js?v=1796410886";
import { initComponents } from "./components.js?v=1796410886";
import { initSearch } from "./search.js?v=1796410886";
import { initTransitions } from "./transitions.js?v=1796410886";
import { initHero } from "./hero.js?v=1796410886";

const BASE_PATH = document.documentElement.dataset.basePath ?? "/";

function initChrome() {
  document.querySelectorAll("[data-open-search]").forEach((button) => {
    button.addEventListener("click", () =>
      document.dispatchEvent(new CustomEvent("choshi:open-search")),
    );
  });

  /* Every dialog close button (Close, Done, X) — one delegated listener.
     Plays the closing animation before the native close. */
  document.addEventListener("click", (event) => {
    const closer = event.target.closest?.("[data-close-dialog]");
    if (!closer) return;
    closeDialogAnimated(closer.closest("dialog"));
  });
  /* Esc closes with the same animation. */
  document.querySelectorAll("dialog[data-dialog]").forEach((dialog) => {
    dialog.addEventListener("cancel", (event) => {
      event.preventDefault();
      closeDialogAnimated(dialog);
    });
  });

  /* Backdrop (outside) clicks also get the animated close. components.js
     dispatches choshi:close-dialog; if we handle it, prevent default. */
  document.addEventListener("choshi:close-dialog", (event) => {
    const dialog = event.target instanceof Element ? event.target.closest("dialog") : null;
    if (!dialog || !dialog.open) return;
    event.preventDefault();
    closeDialogAnimated(dialog);
  });

  document.querySelectorAll("[data-open-theme]").forEach((button) => {
    button.addEventListener("click", () => {
      const dialog = document.getElementById("themeDialog");
      if (dialog) {
        dialog.showModal();
      }
    });
  });

  /* Appearance dialog controls. */
  const themeDialog = document.getElementById("themeDialog");
  if (!themeDialog) return;

  const baseButtons = themeDialog.querySelectorAll("[data-theme-base]");
  const resetButton = themeDialog.querySelector("[data-theme-reset]");

  const modeLabel = themeDialog.querySelector("[data-theme-mode-label]");
  const posLabel = themeDialog.querySelector("[data-topbar-pos-label]");
  const posButtons = themeDialog.querySelectorAll("[data-topbar-pos]");
  const MODE_NAMES = { oled: "OLED", dark: "Dark", light: "Light", sepia: "Sepia" };
  const POS_NAMES = { top: "Top", left: "Left", right: "Right", bottom: "Bottom" };

  const sync = () => {
    const state = theme.getState();
    baseButtons.forEach((button) => {
      button.setAttribute(
        "aria-pressed",
        String(button.dataset.themeBase === state.baseMode),
      );
    });
    if (modeLabel) modeLabel.textContent = MODE_NAMES[state.baseMode] ?? state.baseMode;
    posButtons.forEach((button) => {
      button.setAttribute(
        "aria-pressed",
        String(button.dataset.topbarPos === state.topbarPos),
      );
    });
    if (posLabel) posLabel.textContent = POS_NAMES[state.topbarPos] ?? state.topbarPos;
  };

  posButtons.forEach((button) => {
    button.addEventListener("click", () => {
      theme.setTopbarPos(button.dataset.topbarPos);
      sync();
    });
  });

  baseButtons.forEach((button) => {
    button.addEventListener("click", () => {
      theme.setBaseMode(button.dataset.themeBase);
      sync();
    });
  });

  resetButton?.addEventListener("click", () => {
    theme.reset();
    sync();
  });

  themeDialog.addEventListener("close", sync);
  sync();
}

/** Close a <dialog> with the exit animation, then actually close it.
 * Canonical implementation lives in utils.js (shared with the search
 * palette); main.js keeps its own thin wrapper for internal callers. */
function closeDialogAnimated(dialog) {
  if (!dialog || !dialog.open) return;
  const reduced = document.body.classList.contains("reduce-motion") ||
    window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (reduced) {
    dialog.close();
    return;
  }
  dialog.setAttribute("data-closing", "");
  setTimeout(() => {
    dialog.removeAttribute("data-closing");
    dialog.close();
  }, 160);
}

/**
 * Scoped page filters: inputs with [data-filter-input] hide/show items in
 * [data-filter-scope]. Each item carries [data-filter-item]; sections hide
 * entirely when all their items are filtered out.
 */
function initScopedFilters() {
  document.querySelectorAll("[data-filter-input]").forEach((input) => {
    const scope = document.getElementById(input.dataset.filterTarget);
    if (!scope) return;
    const items = Array.from(scope.querySelectorAll("[data-filter-item]"));
    const sections = Array.from(scope.querySelectorAll("section"));
    if (!items.length) return;

    let filterCount = null;
    const status = document.createElement("p");
    status.className = "filter-status text-muted";
    status.setAttribute("role", "status");
    status.setAttribute("aria-live", "polite");
    status.hidden = true;
    input.insertAdjacentElement("afterend", status);

    const apply = () => {
      const query = input.value.trim().toLowerCase();
      let visible = 0;
      items.forEach((item) => {
        const show = !query || item.textContent.toLowerCase().includes(query);
        item.hidden = !show;
        if (show) visible += 1;
      });
      sections.forEach((section) => {
        if (section.querySelector("[data-filter-item]")) {
          const anyVisible = section.querySelector('[data-filter-item]:not([hidden])');
          section.hidden = !anyVisible;
        }
      });
      if (filterCount === null) filterCount = items.length;
      status.hidden = !query;
      if (query) {
        status.textContent = `${visible} of ${filterCount} shown`;
      }
      /* Keep the status chip inside the row it was injected into — a bare
         paragraph used to wrap under the input and collide with content. */
      status.style.margin = "0";
      status.style.padding = "4px 12px";
      status.style.borderRadius = "var(--radius-sm)";
      status.style.whiteSpace = "nowrap";
    };

    input.addEventListener("input", apply);
  });
}

/**
 * Unified Documents sidebar: the category NAME is a link to that library's
 * home page; the chevron button pins the branch open/closed. Hovering a
 * closed branch still peeks its contents (pure CSS).
 */
function initDocsTree() {
  document.querySelectorAll("[data-docs-branch]").forEach((branch) => {
    const toggle = branch.querySelector("[data-docs-branch-toggle]");
    if (!toggle) return;
    toggle.addEventListener("click", (event) => {
      event.preventDefault();
      event.stopPropagation();
      branch.open = !branch.open;
      toggle.setAttribute("aria-expanded", String(branch.open));
    });
  });

  /* Sidebar search: opens the topbar palette scoped to documents. */
  document
    .querySelectorAll("[data-docs-search]")
    .forEach((btn) =>
      btn.addEventListener("click", () =>
        document.dispatchEvent(new CustomEvent("choshi:open-doc-search"))
      )
    );

  /* Keep the active link visible: scroll its branch into view once. */
  const active = document.querySelector(".docs-link.is-active");
  active?.scrollIntoView({ block: "nearest" });
}

/**
 * Wire the floating site bar: the More menu, the reading-progress hairline,
 * and the condensed state while the page is scrolled. Lives here (not in
 * slides.js) because the bar is on every page.
 */
function initFloatNav() {
  const nav = document.querySelector("[data-floatnav]");
  if (!nav) return;

  /* More menu: opens ONLY on click (hover never summons it), closes on
     outside click / Esc / clicking the toggle again. */
  const toggle = nav.querySelector("[data-floatnav-more]");
  const wrapper = toggle?.closest(".floatnav-more");
  if (toggle && wrapper) {
    const open = () => {
      wrapper.classList.add("is-open");
      toggle.setAttribute("aria-expanded", "true");
    };
    const close = () => {
      wrapper.classList.remove("is-open");
      toggle.setAttribute("aria-expanded", "false");
    };
    toggle.addEventListener("click", (event) => {
      event.stopPropagation();
      wrapper.classList.contains("is-open") ? close() : open();
    });
    document.addEventListener("click", (event) => {
      if (!wrapper.contains(event.target)) close();
    });
    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape") close();
    });
  }

  /* Progress + condensed state. The rim lights via --p (a plain
     percentage consumed by a masked gradient — zero layout work);
     scroll/resize fan-in through one rAF so fast flings cost a single
     style write per frame. */
  const progress = nav.querySelector("[data-floatnav-progress]");
  const update = () => {
    const scrollable = document.documentElement.scrollHeight - window.innerHeight;
    const ratio = scrollable > 0 ? window.scrollY / scrollable : 0;
    progress?.style.setProperty("--p", `${(Math.min(1, Math.max(0, ratio)) * 100).toFixed(2)}%`);
    progress?.classList.toggle("has-progress", ratio > 0.01);
    nav.classList.toggle("is-scrolled", window.scrollY > 24);
  };
  let progressQueued = false;
  const scheduleUpdate = () => {
    if (progressQueued) return;
    progressQueued = true;
    requestAnimationFrame(() => {
      progressQueued = false;
      update();
    });
  };
  window.addEventListener("scroll", scheduleUpdate, { passive: true });
  window.addEventListener("resize", scheduleUpdate, { passive: true });
  update();
}

/** Highlight the bar's current page and the More menu's ancestors. */
function markActiveNavigation() {
  const path = window.location.pathname;
  document.querySelectorAll(".floatnav-link[href], .floatnav-menu-item[href]").forEach((item) => {
    const href = item.getAttribute("href");
    if (!href || href === BASE_PATH) return;
    const match =
      path === href ||
      (path !== BASE_PATH && path.startsWith(href)) ||
      (path.startsWith(href + "/"));
    if (match) item.classList.add("is-active");
  });
}

/* Kanji hover cards on the product page: hovering a chapter's ghost
   kanji floats a small info card — meaning, readings, real words —
   positioned on the ghost's free side (flipped chapters face right). */
const KANJI_INFO = {
  "学": { meaning: "study", on: "ガク", kun: "まな・ぶ", words: [["学ぶ", "まなぶ — to study"], ["学校", "がっこう — school"], ["学生", "がくせい — student"]] },
  "書": { meaning: "write", on: "ショ", kun: "か・く", words: [["書く", "かく — to write"], ["辞書", "じしょ — dictionary"], ["図書館", "としょかん — library"]] },
  "蔵": { meaning: "store", on: "ゾウ", kun: "くら", words: [["蔵", "くら — storehouse"], ["収蔵", "しゅうぞう — collection"], ["蔵書", "ぞうしょ — book collection"]] },
  "映": { meaning: "reflect", on: "エイ", kun: "うつ・る", words: [["映る", "うつる — to reflect"], ["映画", "えいが — film"], ["放映", "ほうえい — broadcast"]] },
  "数": { meaning: "count", on: "スウ", kun: "かず", words: [["数える", "かぞえる — to count"], ["回数", "かいすう — count, reps"], ["数字", "すうじ — digit"]] },
  "和": { meaning: "harmony", on: "ワ", kun: "やわ・らぐ", words: [["和らぐ", "やわらぐ — to soften"], ["平和", "へいわ — peace"], ["和風", "わふう — Japanese style"]] },
};
function initKanjiInfo() {
  const ghosts = document.querySelectorAll(".chapter-ghost[data-kanji]");
  if (!ghosts.length) return;
  let card = null;
  const getCard = () => {
    if (!card) {
      card = document.createElement("div");
      card.className = "kanji-info";
      card.setAttribute("role", "tooltip");
      document.body.appendChild(card);
    }
    return card;
  };
  ghosts.forEach((ghost) => {
    const data = KANJI_INFO[ghost.dataset.kanji];
    if (!data) return;
    let hideTimer = null;
    let raf = 0;
    const show = () => {
      clearTimeout(hideTimer);
      const el = getCard();
      /* The hand-off: the ghost drains as its info slides out. */
      ghost.classList.add("is-drained");
      const words = data.words.map(([w, r]) => `<span><span class="lang-ja">${w}</span> ${r}</span>`).join("");
      el.innerHTML = `
        <div class="kanji-info-head">
          <span class="kanji-info-glyph lang-ja">${ghost.dataset.kanji}</span>
          <span class="kanji-info-meaning">${data.meaning}</span>
        </div>
        <span class="kanji-info-reading"><span class="lang-ja">${data.on}</span> · ${data.kun}</span>
        <div class="kanji-info-words">${words}</div>`;
      const rect = ghost.getBoundingClientRect();
      const flip = !!ghost.closest(".chapter-flip");
      const scrollY = window.scrollY;
      /* Spatial push: the card ejects from the ghost's free flank,
         vertically centered on the glyph. Measure the card (it's in the
         DOM, opacity 0) so the slide-out never clips on either side. */
      el.classList.toggle("is-flipped", flip);
      const w = el.offsetWidth || 272;
      const gap = 16;
      let left = flip ? rect.right + gap : rect.left - w - gap;
      if (left < 12) left = rect.right + gap;
      if (left + w > window.innerWidth - 12) left = rect.left - w - gap;
      el.style.left = `${Math.round(left)}px`;
      el.style.top = `${Math.round(rect.top + scrollY + rect.height / 2 - el.offsetHeight / 2)}px`;
      /* Next frame: transition from the pushed-out start state. */
      cancelAnimationFrame(raf);
      el.classList.remove("is-visible");
      raf = requestAnimationFrame(() => requestAnimationFrame(() => el.classList.add("is-visible")));
    };
    const hide = () => {
      hideTimer = setTimeout(() => {
        card && card.classList.remove("is-visible");
        ghost.classList.remove("is-drained");
      }, 120);
    };
    ghost.addEventListener("pointerenter", show);
    ghost.addEventListener("pointerleave", hide);
  });
}

/** Nav hover previews: hovering a primary link opens a small glass
 * panel under the bar with live page intelligence — the changelog gets
 * a mini version timeline (from the search index's version entries),
 * Documents shows its libraries, Download/About a compact pitch. One
 * panel element, re-filled per link, follows the hovered link. */
const NAV_PREVIEW_META = {
  docs: { icon: "book", title: "Documents", lines: ["Documentation · Q&A · Project", "The link, the display, the pen, the build"] },
  download: { icon: "download", title: "Download", lines: ["Windows · Android", "Free — offline by construction, no account"] },
  roadmap: { icon: "milestone", title: "Roadmap", lines: ["What is shipped, what is next", "Six phases, published in the open"] },
  about: { icon: "info", title: "About", lines: ["Why the cable is the product", "AGPL-3.0, one developer"] },
};
function initNavPreviews() {
  if (window.matchMedia("(pointer: coarse)").matches) return;
  const links = document.querySelectorAll(".floatnav-link[data-nav-preview]");
  if (!links.length) return;
  let panel = null;
  let hideTimer = null;
  const getPanel = () => {
    if (!panel) {
      panel = document.createElement("div");
      panel.className = "nav-preview";
      panel.setAttribute("aria-hidden", "true");
      document.body.appendChild(panel);
    }
    return panel;
  };
  const changelogVersions = async () => {
    try {
      const basePath = document.documentElement.dataset.basePath ?? "/";
      const res = await fetch(`${basePath}assets/search/index.json`);
      const index = await res.json();
      return index.filter((e) => e.url && e.url.includes("changelog/#v"))
        .slice(0, 4)
        .map((e) => ({ title: e.title.replace(/^Version /, "v"), url: e.url }));
    } catch { return []; }
  };
  const fill = (key) => {
    const el = getPanel();
    if (key === "changelog") {
      el.innerHTML = `<div class="nav-preview-title"><svg class="icon" aria-hidden="true"><use href="#icon-history"/></svg>Releases at a glance</div><div class="nav-preview-timeline" data-np-timeline><p class="hand-empty">Loading versions…</p></div>`;
      changelogVersions().then((versions) => {
        const box = el.querySelector("[data-np-timeline]");
        if (!box || !versions.length) return;
        box.innerHTML = versions.map((v, i) =>
          `<a class="nav-preview-stop${i === 0 ? " is-latest" : ""}" href="${v.url}">` +
          `<span class="np-dot" aria-hidden="true"></span><span>${v.title}</span></a>`).join("");
      });
    } else {
      const meta = NAV_PREVIEW_META[key];
      if (!meta) return false;
      el.innerHTML = `<div class="nav-preview-title"><svg class="icon" aria-hidden="true"><use href="#icon-${meta.icon}"/></svg>${meta.title}</div>` +
        meta.lines.map((l) => `<p class="nav-preview-line">${l}</p>`).join("");
    }
    return true;
  };
  links.forEach((link) => {
    const key = (link.dataset.navPreview || "").split("/")[0];
    link.addEventListener("pointerenter", (event) => {
      clearTimeout(hideTimer);
      if (!fill(key)) return;
      const el = getPanel();
      const rect = link.getBoundingClientRect();
      el.style.left = `${Math.round(rect.left + rect.width / 2)}px`;
      el.classList.add("is-open");
    });
    link.addEventListener("pointerleave", () => {
      hideTimer = setTimeout(() => panel && panel.classList.remove("is-open"), 160);
    });
  });
}

function init() {
  document.documentElement.dataset.basePath = BASE_PATH;

  /* Apply persisted preferences before first paint. */
  theme.apply();

  initComponents();
  initChrome();
  initScopedFilters();
  initKanjiInfo();
  initDocsTree();
  initFloatNav();
  initSearch(BASE_PATH);
  initNavPreviews();
  markActiveNavigation();
  initTransitions();
  initHero();

  /* Respect system reduced-motion changes at runtime. */
  const motionQuery = window.matchMedia("(prefers-reduced-motion: reduce)");
  motionQuery.addEventListener?.("change", () => {
    const state = theme.getState();
    if (state.motion === "default" && motionQuery.matches) {
      document.body.classList.add("reduce-motion");
    }
  });

  /* Respect system theme changes only when nothing is persisted. */
  if (!window.localStorage.getItem("choshi:theme")) {
    const colorQuery = window.matchMedia("(prefers-color-scheme: light)");
    colorQuery.addEventListener?.("change", () => {
      if (!window.localStorage.getItem("choshi:theme")) {
        theme.setBaseMode(colorQuery.matches ? "light" : "oled");
      }
    });
  }
}

if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", init);
} else {
  init();
}
