/**
 * ChoshiDesk website — global search + command palette.
 *
 * The search index is generated at build time
 * (assets/search/index.json) so the runtime stays tiny:
 * no framework, no external search library.
 *
 * Open with Ctrl+K / Cmd+K, or "/" outside an input.
 * Navigate with arrows, open with Enter, close with Esc.
 */

import { escapeHtml, normalize, closeDialogAnimated } from "./utils.js?v=1796410886";

const TYPE_LABELS = {
  page: "Page",
  doc: "Documentation",
  wiki: "Wiki",
  guide: "Guide",
  faq: "FAQ",
  shortcut: "Shortcut",
  roadmap: "Roadmap",
  changelog: "Changelog",
  feature: "Feature",
};

/**
 * Damerau-Levenshtein (optimal string alignment) — edit distance that also
 * counts transpositions (“kanji” ↔ “kajni”, “review” ↔ “reivew”). This is
 * what makes heavy mistypes still land on the right result.
 */
function editDistance(a, b) {
  const m = a.length;
  const n = b.length;
  if (m === 0) return n;
  if (n === 0) return m;

  const d = Array.from({ length: m + 1 }, (_, i) => new Array(n + 1).fill(0));
  for (let i = 0; i <= m; i++) d[i][0] = i;
  for (let j = 0; j <= n; j++) d[0][j] = j;

  for (let i = 1; i <= m; i++) {
    for (let j = 1; j <= n; j++) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      d[i][j] = Math.min(
        d[i - 1][j] + 1,       // deletion
        d[i][j - 1] + 1,       // insertion
        d[i - 1][j - 1] + cost // substitution
      );
      if (
        i > 1 && j > 1 &&
        a[i - 1] === b[j - 2] &&
        a[i - 2] === b[j - 1]
      ) {
        d[i][j] = Math.min(d[i][j], d[i - 2][j - 2] + 1); // transposition
      }
    }
  }
  return d[m][n];
}

/** Tolerance scales with word length: “ab” must be exact, longer words get
    proportionally looser matching (≈ 1 typo per 3–4 characters). */
function toleranceFor(needle) {
  if (needle.length <= 2) return 1;
  if (needle.length <= 3) return 1;
  if (needle.length <= 5) return 2;
  if (needle.length <= 8) return 3;
  return 4;
}

/** Returns true if `needle` fuzzy-matches any word in `haystack`. */
function fuzzyMatch(needle, haystack) {
  if (!needle || !haystack) return false;
  if (haystack.includes(needle)) return true; // exact substring first
  const maxDistance = toleranceFor(needle);
  if (maxDistance === 0) return false;

  const words = haystack.split(/\s+/);
  for (const word of words) {
    if (Math.abs(word.length - needle.length) > maxDistance) continue;
    if (editDistance(needle, word) <= maxDistance) return true;
  }

  /* Substring typo: the mistyped query appears inside a longer word,
     e.g. “strok” → “stroke”, “anki” → “ankidroid”. */
  for (const word of words) {
    if (word.length >= needle.length + 2) {
      for (let start = 0; start + needle.length <= word.length; start++) {
        if (editDistance(needle, word.slice(start, start + needle.length)) <= Math.max(1, maxDistance - 1)) {
          return true;
        }
      }
    }
  }
  return false;
}

class CommandPalette {
  constructor(basePath) {
    this.basePath = basePath;
    this.dialog = document.getElementById("commandPalette");
    this.input = this.dialog?.querySelector("input");
    this.results = this.dialog?.querySelector(".palette-results");
    this.empty = this.dialog?.querySelector(".palette-empty");
    this.body = this.dialog?.querySelector(".palette-body");
    this.bodyInner = this.dialog?.querySelector(".palette-body-inner");
    this.index = [];
    this.selected = -1;
    this._resizeCleanup = null;
    /* Scope: when set (an object with { types, label }), results are
       filtered to the given entry types — the Documents sidebar opens
       the SAME topbar palette pre-scoped to documentation. */
    this.scope = null;
  }

  /** Open the palette restricted to certain entry types. */
  openScoped(types, label) {
    this.scope = { types: new Set(types), label: label || "Scoped" };
    this.open();
  }

  clearScope() {
    this.scope = null;
    if (this.dialog) this.dialog.removeAttribute("data-scope-label");
  }

  async loadIndex() {
    try {
      const response = await fetch(`${this.basePath}assets/search/index.json`, {
        cache: "force-cache",
      });
      if (!response.ok) throw new Error(`Search index unavailable (${response.status})`);
      this.index = await response.json();
    } catch {
      this.index = [];
    }
  }

  open() {
    if (!this.dialog) return;
    this.selected = -1;
    this.input.value = "";
    this.renderSuggestions();
    this.renderHands();
    if (this.scope) {
      this.dialog.setAttribute("data-scope-label", this.scope.label);
      const chip = this.dialog.querySelector(".palette-scope-chip");
      if (chip) {
        chip.hidden = false;
        chip.querySelector("span").textContent = this.scope.label;
        chip.title = `Searching ${this.scope.label} only — click to search everything`;
      }
    }
    this.syncQuickline();
    this.dialog.showModal();
    /* Single quiet rise: the generic dialog-in is suppressed for .palette;
       only this animation plays, so there is no double bounce. */
    this.dialog.classList.add("is-opening");
    window.setTimeout(() => this.dialog.classList.remove("is-opening"), 240);
    window.setTimeout(() => this.input.focus(), 0);
  }

  close() {
    this.clearScope();
    this.typeFilter = null;
    this.syncQuickline();
    /* Animated close (data-closing fade) — not a raw close(). */
    if (this.dialog?.open) closeDialogAnimated(this.dialog);
  }

  isOpen() {
    return this.dialog?.open ?? false;
  }

  /** Score an entry against the query with fuzzy matching for typos. */
  score(entry, tokens) {
    const title = normalize(entry.title);
    const excerpt = normalize(entry.excerpt ?? "");
    const section = normalize(entry.section ?? "");
    const haystack = normalize([title, section, excerpt, entry.url].join(" "));
    let score = 0;

    for (const token of tokens) {
      if (!token) continue;

      // Exact prefix match on title — highest priority
      if (title.startsWith(token)) score += 50;
      // Exact substring in title
      else if (title.includes(token)) score += 30;
      // Fuzzy match on title (handles typos)
      else if (fuzzyMatch(token, title)) score += 18;
      // Exact substring in section
      else if (section.includes(token)) score += 12;
      // Fuzzy match on section
      else if (fuzzyMatch(token, section)) score += 8;
      // Exact substring in excerpt
      else if (excerpt.includes(token)) score += 6;
      // Fuzzy match on excerpt
      else if (fuzzyMatch(token, excerpt)) score += 4;
      // Exact substring in full haystack
      else if (haystack.includes(token)) score += 2;
      // Fuzzy match on full haystack (last resort)
      else if (fuzzyMatch(token, haystack)) score += 1;
      else return 0;
    }

    /* Exact title matches float to the top. */
    if (title === tokens.join(" ")) score += 80;
    // Multi-token bonus for matching multiple words
    if (tokens.length > 1) score += tokens.length * 3;
    score += entry.type === "page" ? 4 : 0;
    return score;
  }

  /**
   * Pre-search landing: the site's categories as clickable chips plus the
   * most useful jumping-off pages, so the palette is useful before typing.
   */
  /* ---------- the two hands: history (left) + saved (right) ----------
     Side rails flanking the main window, each connected by a node
     line. The left hand remembers; the right hand carries. */
  renderHands() {
    const left = this.dialog.querySelector("[data-hand-left]");
    const right = this.dialog.querySelector("[data-hand-right]");
    if (!left || !right) return;
    const queries = this.loadQueries().slice(0, 6);
    const history = this.loadHistory().slice(0, 5);
    const pins = this.loadPins();
    const qRow = (q) =>
      `<button type="button" class="hand-item" data-hand-query="${escapeHtml(q)}">` +
      `<svg class="icon" aria-hidden="true"><use href="#icon-history"/></svg><span>${escapeHtml(q)}</span></button>`;
    const eRow = (e, icon) =>
      `<button type="button" class="hand-item" data-hand-url="${escapeHtml(e.url)}">` +
      `<svg class="icon" aria-hidden="true"><use href="#icon-${e.icon || icon}"/></svg><span>${escapeHtml(e.title)}</span></button>`;
    left.innerHTML = `
      <div class="hand-title">History</div>
      ${queries.map(qRow).join("") || "<p class=\"hand-empty\">Searches you make gather here.</p>"}
      ${history.length ? `<div class="hand-title" style="margin-top:10px">Visited</div>${history.map((e) => eRow(e, "history")).join("")}` : ""}`;
    right.innerHTML = `
      <div class="hand-title">Saved</div>
      ${pins.map((e) => eRow(e, "bookmark")).join("") || "<p class=\"hand-empty\">Pin anything with the + on a result.</p>"}`;
    left.querySelectorAll("[data-hand-query]").forEach((b) =>
      b.addEventListener("click", () => {
        this.input.value = b.dataset.handQuery;
        this.onInput();
        this.input.focus();
      }));
    this.dialog.querySelectorAll("[data-hand-url]").forEach((b) =>
      b.addEventListener("click", () => {
        const entry = { url: b.dataset.handUrl, title: b.querySelector("span").textContent, type: "page" };
        this.navigate(entry);
      }));
  }

  loadHistory() {
    try { return JSON.parse(localStorage.getItem("choshi:search-history") || "[]"); }
    catch { return []; }
  }
  loadPins() {
    try { return JSON.parse(localStorage.getItem("choshi:search-pins") || "[]"); }
    catch { return []; }
  }
  pushHistory(entry) {
    const list = this.loadHistory().filter((e) => e.url !== entry.url);
    list.unshift({ title: entry.title, url: entry.url, type: entry.type || "page", icon: entry.icon || "file" });
    try { localStorage.setItem("choshi:search-history", JSON.stringify(list.slice(0, 8))); } catch {}
  }
  loadQueries() {
    try { return JSON.parse(localStorage.getItem("choshi:search-queries") || "[]"); }
    catch { return []; }
  }
  pushQuery(query) {
    const list = this.loadQueries().filter((q) => q !== query);
    list.unshift(query);
    try { localStorage.setItem("choshi:search-queries", JSON.stringify(list.slice(0, 8))); } catch {}
  }
  /* Heuristic: would this saved query produce scoped results? Cheap
     check — run the scorer against the scoped pool. */
  queryAllowed(query) {
    if (!this.scope) return true;
    const tokens = normalize(query).split(" ").filter(Boolean);
    return this.index
      .filter((e) => this.scope.types.has(e.type || "page"))
      .some((e) => this.score(e, tokens) > 0);
  }
  togglePin(entry) {
    let pins = this.loadPins();
    const has = pins.some((e) => e.url === entry.url);
    pins = has ? pins.filter((e) => e.url !== entry.url)
      : [{ title: entry.title, url: entry.url, type: entry.type || "page", icon: entry.icon || "file" }, ...pins].slice(0, 6);
    try { localStorage.setItem("choshi:search-pins", JSON.stringify(pins)); } catch {}
    return !has;
  }

  renderSuggestions() {
    if (!this.results || !this.empty) return;
    this.animateSwap(() => {
      this.results.innerHTML = "";
      this.empty.hidden = true;
      this.renderSuggestionItems();
    });
    this.setBodyState();
    this.breathe();
  }

  /* A labeled result group with optional pin buttons. */
  renderResultGroup(labelText, entries, { pinnable = false } = {}) {
    if (!entries.length) return;
    const label = document.createElement("div");
    label.className = "palette-group-label";
    label.textContent = labelText;
    this.results.appendChild(label);
    for (const entry of entries) {
      const btn = this.appendResult(entry, entry.type || "page");
      if (pinnable && btn) {
        const pinned = this.loadPins().some((e) => e.url === entry.url);
        const pin = document.createElement("button");
        pin.type = "button";
        pin.className = "palette-pin" + (pinned ? " is-pinned" : "");
        pin.title = pinned ? "Unpin" : "Pin";
        pin.setAttribute("aria-label", (pinned ? "Unpin " : "Pin ") + entry.title);
        pin.innerHTML = `<svg class="icon" aria-hidden="true"><use href="#${pinned ? "icon-check" : "icon-plus"}"/></svg>`;
        pin.addEventListener("click", (event) => {
          event.stopPropagation();
          const now = this.togglePin(entry);
          pin.classList.toggle("is-pinned", now);
          this.renderSuggestions();
        });
        btn.appendChild(pin);
      }
    }
  }

  renderSuggestionItems() {
    /* One filter system (scope chip / hub scoping) — no category chip
       wall. The empty state is memory: pins, pages, past queries. */
    const pins = this.loadPins();
    this.renderResultGroup("Pinned", pins, { pinnable: true });
    const history = this.loadHistory()
      .filter((e) => !pins.some((p) => p.url === e.url));
    this.renderResultGroup("Recent", history.slice(0, 4), { pinnable: true });

    /* Past queries — click to re-run. */
    const queries = this.loadQueries().filter(
      (q) => q && !(this.scope && !this.queryAllowed(q))
    );
    if (queries.length) {
      const label = document.createElement("div");
      label.className = "palette-group-label";
      label.textContent = "Recent searches";
      this.results.appendChild(label);
      for (const q of queries.slice(0, 4)) {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "palette-result";
        btn.setAttribute("role", "option");
        btn.innerHTML = `
          <svg class="icon" aria-hidden="true"><use href="#icon-search"/></svg>
          <span class="palette-result-text"><span class="palette-result-title">${escapeHtml(q)}</span></span>
          <span class="palette-result-type">Search</span>`;
        btn.addEventListener("click", () => {
          this.input.value = q;
          this.onInput();
          this.input.focus();
        });
        this.results.appendChild(btn);
      }
    }

    const quick = (this.scope
      ? this.index.filter((e) => this.scope.types.has(e.type || "page"))
      : this.index.filter((e) => e.type === "page")
    ).slice(0, 5);
    this.renderResultGroup("Jump to", quick);
  }

  appendResult(entry, type) {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "palette-result";
    button.setAttribute("role", "option");
    button.innerHTML = `
      <svg class="icon" aria-hidden="true"><use href="#icon-${escapeHtml(entry.icon || "file")}"/></svg>
      <span class="palette-result-text">
        <span class="palette-result-title">${this.highlight(entry.title)}</span>
        ${entry.excerpt ? `<span class="palette-result-excerpt">${escapeHtml(entry.excerpt)}</span>` : ""}
      </span>
      <span class="palette-result-type">${TYPE_LABELS[type] ?? type}</span>`;
    button.addEventListener("click", () => this.navigate(entry));
    button.addEventListener("pointermove", () => {
      this.selected = Array.from(this.results.querySelectorAll(".palette-result")).indexOf(button);
      this.refreshSelection();
    });
    this.results.appendChild(button);
    return button;
  }

  /* Wrap query-token hits in <mark> for scanning. Falls back to plain
     escaped text when there is no active query. */
  highlight(text) {
    const safe = escapeHtml(text);
    const raw = (this.input?.value ?? "").trim();
    if (!raw) return safe;
    const tokens = normalize(raw).split(" ").filter((t) => t.length > 1);
    if (!tokens.length) return safe;
    let out = safe;
    for (const token of tokens) {
      const pattern = token.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      out = out.replace(new RegExp(`(${pattern})`, "ig"), "<mark>$1</mark>");
    }
    return out;
  }

  render(entries) {
    if (!this.results || !this.empty) return;
    this.animateSwap(() => {
      this.results.innerHTML = "";

      if (!entries.length) {
        if (!this.input.value.trim()) {
          this.renderSuggestionItems();
          return;
        }
        this.empty.hidden = false;
        this.empty.innerHTML =
          '<span class="palette-empty-title">Nothing for “' +
          this.input.value.replace(/[<>&]/g, "") +
          '”</span><span class="palette-empty-hint">Try fewer words — the search forgives typos.</span>';
        return;
      }

      this.empty.hidden = true;

      /* Group by type, preserving order. */
      const grouped = new Map();
      for (const entry of entries) {
        const type = entry.type || "page";
        if (!grouped.has(type)) grouped.set(type, []);
        grouped.get(type).push(entry);
      }

      grouped.forEach((items, type) => {
        const label = document.createElement("div");
        label.className = "palette-group-label";
        label.textContent = TYPE_LABELS[type] ?? type;
        this.results.appendChild(label);

        items.forEach((entry) => this.appendResult(entry, type));
      });
    });

    /* Soft re-entrance on each keystroke (skipped for reduced motion). */
    const reduced = document.body.classList.contains("reduce-motion") ||
      window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!reduced) {
      this.results.classList.remove("is-updating");
      void this.results.offsetWidth; // restart the animation
      this.results.classList.add("is-updating");
    }

    this.selected = -1;
    this.setBodyState();
    this.breathe();
  }

  /* Body stretch: empty → collapsed breath, results → full height,
     animated by the grid-rows transition in components.css.
     Truth is derived from the live DOM — rendered result children or a
     visible empty message — and only AFTER they are in place. Never from
     call-site flags or mid-render counts: render() clears the list
     before appending, so any count taken early is always zero and the
     body would collapse over freshly rendered results. */
  setBodyState() {
    const showingResults = (this.results?.children.length ?? 0) > 0;
    const showingEmpty = !!this.empty && !this.empty.hidden;
    this.dialog?.classList.toggle("is-empty", !(showingResults || showingEmpty));
  }

  /* Swap glide: measure → swap → glide. Pins explicit heights around a
     content swap so growth and shrinkage animate identically; then hands
     the height back to auto. A pending glide is cancelled first so fast
     typing never stacks animations. Skipped for reduced motion (and when
     nothing is visible yet, e.g. pre-open). */
  animateSwap(swap) {
    const el = this.bodyInner;
    if (!el) {
      swap();
      return;
    }
    this._resizeCleanup?.();
    this._resizeCleanup = null;
    const reduced = document.body.classList.contains("reduce-motion") ||
      window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    const from = el.offsetHeight;
    swap();
    if (reduced || !from) return;
    const to = el.offsetHeight;
    if (from === to) return;
    el.classList.add("is-resizing");
    el.style.height = `${from}px`;
    void el.offsetWidth;
    el.style.height = `${to}px`;
    let done = false;
    const finish = () => {
      if (done) return;
      done = true;
      el.classList.remove("is-resizing");
      el.style.height = "";
      el.removeEventListener("transitionend", finish);
      if (this._resizeCleanup === finish) this._resizeCleanup = null;
    };
    this._resizeCleanup = finish;
    el.addEventListener("transitionend", finish);
    window.setTimeout(finish, 350);
  }

  /* Settle motion: replayed on every content swap so the body visibly
     breathes per keystroke without ever hiding content. Skipped for
     reduced motion. */
  breathe() {
    if (!this.body) return;
    const reduced = document.body.classList.contains("reduce-motion") ||
      window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduced) return;
    this.body.classList.remove("is-breathing");
    void this.body.offsetWidth;
    this.body.classList.add("is-breathing");
  }

  refreshSelection() {
    const items = Array.from(this.results?.querySelectorAll(".palette-result") ?? []);
    items.forEach((item, i) => {
      const selected = i === this.selected;
      item.setAttribute("aria-selected", String(selected));
      if (selected) item.scrollIntoView({ block: "nearest" });
    });
  }

  navigate(entry) {
    this.pushHistory(entry);
    window.location.assign(new URL(entry.url, window.location.origin).href);
    this.close();
  }

  onInput() {
    const query = this.input.value.trim();
    if (!query) {
      this.renderSuggestions();
      return;
    }
    /* Remember substantial queries (typo-forgiving search means even
       rough queries are worth resurfacing). */
    if (query.length >= 3) {
      clearTimeout(this._queryTimer);
      this._queryTimer = window.setTimeout(() => this.pushQuery(query), 600);
    }
    const tokens = normalize(query).split(" ").filter(Boolean);

    const pool = this.index.filter((entry) => {
      const type = entry.type || "page";
      if (this.scope && !this.scope.types.has(type)) return false;
      if (this.typeFilter && !this.typeFilter.has(type)) return false;
      return true;
    });
    const scored = pool
      .map((entry) => ({ entry, score: this.score(entry, tokens) }))
      .filter((result) => result.score > 0)
      .sort((a, b) => b.score - a.score)
      .slice(0, 24);

    this.render(scored.map((result) => result.entry));
  }

  /* Reflect typeFilter on the quick chips (All is pressed when null). */
  syncQuickline() {
    if (!this.dialog) return;
    this.dialog.querySelectorAll(".palette-quickchip").forEach((chip) => {
      const t = chip.getAttribute("data-quick-filter");
      const active = this.typeFilter ? this.typeFilter.has(t) : t === "*";
      chip.setAttribute("aria-pressed", active ? "true" : "false");
    });
  }

  init() {
    if (!this.dialog || !this.input) return;
    this.loadIndex();

    /* Quick filters: the chip row under the input. Same role as the old
       scope chip, but always visible and two-way: click a type to scope,
       All to release. typeFilter is a Set (null = all). */
    this.typeFilter = null;
    /* Quickline retired: one filter system — the scope chip that appears
       when a section (e.g. Documents hub) opens the palette pre-scoped. */
    this.quickline = this.dialog.querySelector(".palette-quickline");
    this.quickline?.remove();

    /* Scope chip: click = drop the scope, search everything again. */
    const scopeChip = this.dialog.querySelector(".palette-scope-chip");
    scopeChip?.addEventListener("click", () => {
      this.clearScope();
      scopeChip.hidden = true;
      this.input.focus();
      this.input.value ? this.onInput() : this.renderSuggestions();
    });

    this.input.addEventListener("input", () => {
      this.selected = -1;
      this.onInput();
    });

    this.dialog.addEventListener("keydown", (event) => {
      const items = () => this.results.querySelectorAll(".palette-result");
      switch (event.key) {
        case "ArrowDown":
          event.preventDefault();
          this.selected = Math.min(this.selected + 1, items().length - 1);
          this.refreshSelection();
          break;
        case "ArrowUp":
          event.preventDefault();
          this.selected = Math.max(this.selected - 1, -1);
          this.refreshSelection();
          break;
        case "Enter": {
          const item = items()[this.selected];
          if (item) item.click();
          break;
        }
        case "Escape":
          this.close();
          break;
      }
    });
  }
}

export function initSearch(basePath) {
  const palette = new CommandPalette(basePath);
  palette.init();

  document.addEventListener("keydown", (event) => {
    const target = event.target;
    const typing = target instanceof HTMLInputElement ||
      target instanceof HTMLTextAreaElement ||
      target?.isContentEditable;

    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {
      event.preventDefault();
      palette.isOpen() ? palette.close() : palette.open();
      return;
    }

    if (event.key === "/" && !typing && !palette.isOpen()) {
      event.preventDefault();
      palette.open();
    }
  });

  /* Expose for the topbar search button. */
  document.addEventListener("choshi:open-search", () => palette.open());
  document.addEventListener("choshi:close-search", () => palette.close());
  /* Documents sidebar search: the same topbar palette, pre-scoped to the
     documentation libraries (doc/wiki/guide/faq entries). The chip shows
     a SHORT label — the long explanation lived in a 46%-wide chip and
     clipped. Details live in the chip's tooltip. */
  document.addEventListener("choshi:open-doc-search", () => {
    palette.openScoped(
      ["doc", "wiki", "guide", "faq"],
      "Documents"
    );
  });

  return palette;
}
