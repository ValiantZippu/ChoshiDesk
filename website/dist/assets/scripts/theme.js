/**
 * ChoshiDesk website — theme engine.
 *
 * Mirrors the application theme engine
 * (core/.../presentation/common/theme/Theme.kt):
 *   - Base modes: oled (AMOLED black, default), dark (gray), light, sepia
 *   - Accent: monochrome only (no colour wheel)
 *   - Glass overlay (transparency + blur)
 *
 * Theme state is applied to <html data-base-mode data-accent data-glass>
 * and driven entirely by CSS variables (styles/themes.css).
 */

import { getPreference, setPreference } from "./persistence.js?v=1796410886";
import { normalize } from "./utils.js?v=1796410886";

const THEME_KEY = "theme";
const BASE_MODES = ["oled", "dark", "light", "sepia"];
/* Monochrome only — there is no accent set and no colour wheel. The single
   entry keeps the data-accent attribute meaningful for app parity. */
const ACCENTS = ["monochrome"];
const DEFAULT_ACCENT = "monochrome";

function systemBaseMode() {
  return window.matchMedia("(prefers-color-scheme: light)").matches
    ? "light"
    : "oled";
}

const TOPBAR_POSITIONS = ["top", "left", "right", "bottom"];

function  loadInitialState() {
  const saved = getPreference(THEME_KEY, null);
  if (saved && saved.baseMode) {
    return {
      baseMode: BASE_MODES.includes(saved.baseMode) ? saved.baseMode : "oled",
      accent: ACCENTS.includes(saved.accent) ? saved.accent : DEFAULT_ACCENT,
      glass: Boolean(saved.glass),
      topbarPos: TOPBAR_POSITIONS.includes(saved.topbarPos) ? saved.topbarPos : "top",
    };
  }
  return {
    baseMode: systemBaseMode(),
    accent: DEFAULT_ACCENT,
    glass: false,
    topbarPos: "top",
  };
}

class ThemeEngine {
  constructor() {
    this.state = loadInitialState();
    this.motion = getPreference("motion", "default");
  }

  /** Write the current state to the DOM. */
  apply() {
    const root = document.documentElement;
    root.dataset.baseMode = this.state.baseMode;
    root.dataset.accent = this.state.accent;
    root.dataset.glass = this.state.glass ? "true" : "false";
    /* Tell the UA which world we're in: without this, scrollbars, form
       controls and <dialog> backdrops render in light-mode chrome on the
       dark themes (the "white scrollbar" in boards, light widgets). */
    root.style.colorScheme =
      this.state.baseMode === "light" || this.state.baseMode === "sepia"
        ? "light"
        : "dark";
    root.dataset.topbarPos = this.state.topbarPos || "top";
    document.body.classList.toggle("reduce-motion", this.motion === "reduced");
    document.dispatchEvent(new CustomEvent("choshi:themechange", { detail: { ...this.state } }));
  }

  persist() {
    setPreference(THEME_KEY, this.state);
  }

  setBaseMode(id) {
    if (!BASE_MODES.includes(id)) return;
    document.body.classList.add("theme-switching");
    window.setTimeout(() => document.body.classList.remove("theme-switching"), 200);
    this.state.baseMode = id;
    this.apply();
    this.persist();
  }

  setAccent(id) {
    if (!ACCENTS.includes(id)) return;
    this.state.accent = id;
    this.apply();
    this.persist();
  }

  setTopbarPos(id) {
    if (!TOPBAR_POSITIONS.includes(id)) return;
    this.state.topbarPos = id;
    this.apply();
    this.persist();
  }

  setGlass(enabled) {
    this.state.glass = Boolean(enabled);
    this.apply();
    this.persist();
  }

  setMotion(preference) {
    this.motion = normalize(preference) === "reduced" ? "reduced" : "default";
    this.apply();
    setPreference("motion", this.motion);
  }

  reset() {
    this.state = { baseMode: "oled", accent: DEFAULT_ACCENT, glass: false };
    this.motion = "default";
    this.apply();
    this.persist();
    setPreference("motion", "default");
  }

  getState() {
    return { ...this.state, motion: this.motion };
  }
}

export const theme = new ThemeEngine();
