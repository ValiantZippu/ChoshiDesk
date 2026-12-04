/**
 * Homepage marquee: the feature strip is draggable (grab and throw) and
 * hovering an item pauses the track and shows a small description popup.
 * A single shared popup element follows the hovered item.
 */

const TIPS = {
  "USB-C only": "One data-capable cable carries power, pixels, audio and the pen. No dongle, no wireless bridge.",
  "adb forward": "The stock Android Debug Bridge is the transport — two forwarded ports, no custom daemon on the tablet.",
  "Two lanes": "Video and audio share a bulk lane; input gets its own socket with Nagle disabled.",
  "4096-level pressure": "The stylus arrives as a real Windows pen, with the full pressure range, not a clamped mouse.",
  "Tilt": "X and Y tilt travel with every sample, so brush engines can shade the way the pen leans.",
  "Ten-point touch": "A separate touch device reports ten simultaneous contacts with per-contact pressure.",
  "MTP untouched": "Forwards are removed on exit, so file transfer and ADB keep working exactly as before.",
  "Windows Ink": "A synthetic PT_PEN device means the Ink workspace appears because a pen really is present.",
  "Offline": "The link runs over the cable. With every network interface off, the screen still works.",
  "AGPL-3.0": "A cleanroom AGPL-3.0 fork with the upstream notices and the licence intact.",
};

function initMarquee() {
  const marquee = document.querySelector(".marquee");
  if (!marquee) return;
  const track = marquee.querySelector(".marquee-track");
  const pop = marquee.querySelector("[data-marquee-pop]");
  if (!track) return;

  /* Hover-only: CSS pauses the track; JS just positions the tip. The items
     are not interactive — no grab cursor, no click targets. */
  marquee.style.pointerEvents = "auto";

  if (pop) {
    const show = (item) => {
      const text = TIPS[item.textContent.trim()];
      if (!text) return;
      pop.textContent = text;
      pop.hidden = false;
      const itemRect = item.getBoundingClientRect();
      const marqueeRect = marquee.getBoundingClientRect();
      let left = itemRect.left - marqueeRect.left + itemRect.width / 2;
      /* Clamp inside the strip so a hover near the fade edges can never
         push the popup off-screen. */
      const half = pop.offsetWidth / 2 + 8;
      left = Math.max(half, Math.min(left, marqueeRect.width - half));
      pop.style.left = `${left}px`;
    };
    const hide = () => { pop.hidden = true; };

    track.addEventListener("pointerover", (event) => {
      const item = event.target.closest("[data-marquee-tip]");
      if (item) show(item);
    });
    track.addEventListener("pointerout", hide);
    window.addEventListener("scroll", hide, { passive: true });
  }
}

if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", initMarquee);
} else {
  initMarquee();
}
