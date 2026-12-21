// Magnetic Download button. While it's on screen the button always leans toward the pointer:
// a few px when the pointer is on or near it, fading smoothly to nothing across the page, so it
// feels like a weak field rather than a trick that switches on. Motion is a critically damped
// follow (SmoothDamp): eased start, no overshoot, no wobble. Once settled it snaps to the
// device pixel grid so the label stays crisp. Uses the `translate` property, leaving the
// button's own :active scale alone. Fine pointers only, never with reduced motion.
(function () {
  "use strict";
  const ok = matchMedia("(hover: hover) and (pointer: fine)").matches && !matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (!ok) return;
  const MAX = 10;       // px of lean with the pointer at the button's edge
  const FALL = 210;     // px from the edge at which the lean has halved
  const Y = 0.6;        // a wide pill leans less up and down
  const FOLLOW = 0.2, HOME = 0.32; // s, smoothing while following / going home
  const items = [...document.querySelectorAll("[data-magnet]")].map((el) => ({ el, x: 0, y: 0, vx: 0, vy: 0, tx: 0, ty: 0, seen: true }));
  if (!items.length) return;
  let px = null, py = null, raf = 0, last = 0, pressing = false;
  const dpr = () => window.devicePixelRatio || 1;

  if ("IntersectionObserver" in window) {
    const io = new IntersectionObserver((es) => { for (const e of es) { const it = items.find((i) => i.el === e.target); if (it) it.seen = e.isIntersecting; } kick(); });
    items.forEach((it) => io.observe(it.el));
  }
  function aim(it) {
    if (pressing) return;
    if (px == null || !it.seen) { it.tx = it.ty = 0; return; }
    const r = it.el.getBoundingClientRect();
    const hw = r.width / 2, hh = r.height / 2;
    const cx = r.left - it.x + hw, cy = r.top - it.y + hh;
    const dx = px - cx, dy = py - cy;
    const ex = Math.max(Math.abs(dx) - hw, 0), ey = Math.max(Math.abs(dy) - hh, 0);
    const e = Math.hypot(ex, ey);
    let ux, uy;
    if (e === 0) {               // on the button: follow the pointer across it
      ux = dx / hw; uy = dy / hh;
    } else {                     // off it: toward the pointer, fading with distance
      const k = 1 / (1 + (e / FALL) * (e / FALL)), d = Math.hypot(dx, dy);
      // Blend from the on-button mapping at the edge to a pure direction further out, so
      // there's no kink as the pointer crosses the rim.
      const ox = Math.max(-1, Math.min(1, dx / hw)), oy = Math.max(-1, Math.min(1, dy / hh));
      const t = Math.min(e / 60, 1);
      ux = k * (ox * (1 - t) + (dx / d) * t); uy = k * (oy * (1 - t) + (dy / d) * t);
    }
    it.tx = ux * MAX; it.ty = uy * MAX * Y;
  }
  function damp(cur, target, vel, T, dt) {
    const w = 2 / T, x = w * dt, ex = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x);
    const ch = cur - target, tmp = (vel + w * ch) * dt;
    return [target + (ch + tmp) * ex, (vel - w * tmp) * ex];
  }
  function frame(now) {
    raf = 0;
    const dt = Math.min(last ? (now - last) / 1000 : 1 / 60, 1 / 20); last = now;
    let moving = false;
    for (const it of items) {
      aim(it);
      const T = it.tx || it.ty ? FOLLOW : HOME;
      [it.x, it.vx] = damp(it.x, it.tx, it.vx, T, dt);
      [it.y, it.vy] = damp(it.y, it.ty, it.vy, T, dt);
      const settled = Math.abs(it.x - it.tx) < 0.05 && Math.abs(it.y - it.ty) < 0.05 && Math.abs(it.vx) < 1 && Math.abs(it.vy) < 1;
      let x = it.x, y = it.y;
      if (settled) { const g = dpr(); x = Math.round(it.tx * g) / g; y = Math.round(it.ty * g) / g; it.x = x; it.y = y; it.vx = it.vy = 0; }
      else moving = true;
      it.el.style.translate = x || y ? `${x.toFixed(2)}px ${y.toFixed(2)}px` : "";
      // The label leans a little further than the pill, so the pull reads as held, not slid.
      if (it.lab === undefined) it.lab = it.el.querySelector(".mag-in");
      if (it.lab) {
        // Settled, it snaps to the pixel grid too, so the label stays crisp.
        const g = dpr(), lx = settled ? Math.round(x * 0.35 * g) / g : x * 0.35, ly = settled ? Math.round(y * 0.35 * g) / g : y * 0.35;
        it.lab.style.translate = lx || ly ? `${lx.toFixed(2)}px ${ly.toFixed(2)}px` : "";
      }
    }
    if (moving) raf = requestAnimationFrame(frame); else last = 0;
  }
  function kick() { if (!raf) raf = requestAnimationFrame(frame); }
  addEventListener("pointermove", (e) => { if (e.pointerType !== "mouse" && e.pointerType !== "pen") return; px = e.clientX; py = e.clientY; kick(); }, { passive: true });
  document.documentElement.addEventListener("pointerleave", () => { px = py = null; kick(); });
  addEventListener("blur", () => { px = py = null; kick(); });
  addEventListener("scroll", kick, { passive: true });
  addEventListener("resize", kick);
  // While pressed it holds still, so the click lands where it was aimed.
  // A link can start a native drag, which ends with no pointerup: let go on those too.
  const release = () => { if (pressing) { pressing = false; kick(); } };
  for (const it of items) {
    it.el.setAttribute("draggable", "false");
    it.el.addEventListener("pointerdown", () => { pressing = true; });
    it.el.addEventListener("dragstart", (e) => { e.preventDefault(); release(); });
  }
  addEventListener("pointerup", release);
  addEventListener("pointercancel", release);
})();
