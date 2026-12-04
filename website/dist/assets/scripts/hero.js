/**
 * ChoshiDesk website — interactive hero architecture.
 *
 * The ink pagoda stops being a poster: pointer parallax drifts the ink
 * plate and moon halo on separate depths (spring-smoothed), so the scene
 * reads as a physical diorama instead of a flat image.
 * Reusable: every .hero-arch on the page is wired, so the component can
 * be embedded anywhere (partials/hero-arch.html). data-arch-speed
 * scales the parallax intensity per embed.
 * Respects reduced motion; inert on touch/coarse pointers.
 */

export function initHero() {
  const heroes = document.querySelectorAll(".slide-hero, [data-arch-scene]");
  const archs = document.querySelectorAll(".hero-arch");
  if (!archs.length) return;

  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const coarse = window.matchMedia("(pointer: coarse)").matches;
  if (reduce || coarse) return;

  archs.forEach((arch) => {
    if (arch.dataset.heroBound) return;
    arch.dataset.heroBound = "1";

    const scene = arch.closest(".slide-hero, [data-arch-scene]") ?? arch.parentElement;
    const speed = parseFloat(arch.dataset.archSpeed || "1") || 1;
    arch.classList.add("has-parallax");

    const ink = arch.querySelector(".hero-arch-ink");
    let targetX = 0, targetY = 0, curX = 0, curY = 0, raf = 0;

    /* Critically-damped spring (no overshoot) + tiny idle breath so the
       scene keeps living between pointer moves. */
    const frame = (now) => {
      const k = 0.065;
      curX += (targetX - curX) * k;
      curY += (targetY - curY) * k;
      /* Settled at rest? Stop the loop entirely — the spring used to
         keep waking itself and repainted forever. */
      if (Math.abs(targetX - curX) < 0.0004 && Math.abs(targetY - curY) < 0.0004 && raf) {
        curX = targetX; curY = targetY;
      }
      const breathe = 0; /* idle breath retired: 60fps of repaint for nothing */
      if (ink) {
        ink.style.translate =
          `${(-curX * 20 * speed).toFixed(2)}px ${(-curY * 14 * speed + breathe * 10 * speed).toFixed(2)}px`;
      }
      // Moon halo drifts opposite the ink for depth separation
      arch.style.setProperty("--moon-x", `${(curX * 14 * speed).toFixed(2)}px`);
      arch.style.setProperty("--moon-y", `${(curY * 10 * speed).toFixed(2)}px`);
      if (Math.abs(targetX - curX) + Math.abs(targetY - curY) > 0.0015) {
        raf = requestAnimationFrame(frame);
      } else {
        raf = 0;
      }
    };
    const wake = () => { if (!raf) raf = requestAnimationFrame(frame); };

    scene.addEventListener("pointermove", (event) => {
      const rect = scene.getBoundingClientRect();
      targetX = (event.clientX - rect.left) / rect.width - 0.5;
      targetY = (event.clientY - rect.top) / rect.height - 0.5;
      wake();
    });

    scene.addEventListener("pointerleave", () => {
      targetX = 0;
      targetY = 0;
      wake();
    });

    /* Scroll keeps the diorama alive: the scene leans gently with page
       progress, so the hero reacts even without a pointer. */
    let scrollY = window.scrollY;
    window.addEventListener(
      "scroll",
      () => {
        const d = (window.scrollY - scrollY);
        scrollY = window.scrollY;
        targetY = Math.max(-0.5, Math.min(0.5, targetY + d / 1400));
        targetY *= 0.92; // relax back toward pointer-neutral
        wake();
      },
      { passive: true }
    );
  });

  // Keep the selector computed (used by tests / debug).
  void heroes;
}
