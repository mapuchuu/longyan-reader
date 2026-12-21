// The page's links and buttons: the slow glide to a section, the download buttons (each picks
// its system in the install steps, glides there and says the download has started; on a phone
// it sends or copies the page's link instead), and the Windows links' real addresses. Without
// script every one of them is a plain link. Was the end of try.js, the old opening's demo.
(function () {
  "use strict";
  const root = document.documentElement;
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;

  // MARK: The glide

  // A slow glide to a place on the page (the browser's own smooth scroll is over in half a
  // second). Any wheel, touch, key or press of the visitor's own stops it where it is.
  // A CSS cubic-bezier timing function: x(t) solved for t by Newton's method, then y(t).
  function bezier(x1, y1, x2, y2) {
    const f = (a, b, t) => 3 * a * t * (1 - t) ** 2 + 3 * b * t * t * (1 - t) + t ** 3;
    const df = (a, b, t) => 3 * a * (1 - t) ** 2 + 6 * (b - a) * t * (1 - t) + 3 * (1 - b) * t * t;
    return (u) => {
      let t = u;
      for (let i = 0; i < 8; i++) { const d = df(x1, x2, t); if (Math.abs(d) < 1e-6) break; t -= (f(x1, x2, t) - u) / d; t = Math.min(1, Math.max(0, t)); }
      return f(y1, y2, t);
    };
  }

  // html.gliding is on while a glide runs, and goes when it ends or is stopped, so other
  // scripts can hold still meanwhile. A new glide takes over from one still running.
  // `how.done` runs once it has arrived (not when stopped).
  // A long trip (a hero button down to the install steps, about 5000 px) takes longer, about
  // 1.7 s, and eases in a little as well as out: at 1.4 s it peaked near 10,000 px/s and read
  // as a jump. Up to 2400 px nothing changes; past it the time and the curve change smoothly
  // with the distance, so a trip of 2799 px and one of 2801 px feel the same.
  const STOPS = ["wheel", "touchstart", "keydown", "pointerdown"];
  let running = null;
  function glideTo(y, how = {}) {
    if (running) running.end();
    const from = window.scrollY, dist = y - from;
    if (reduce || Math.abs(dist) < 2) { window.scrollTo(0, y); if (how.done) how.done(); return; }
    const d = Math.abs(dist), k = Math.min(1, Math.max(0, (d - 2400) / 800)), mix = k * k * (3 - 2 * k);
    const lerp = (a, b) => a + (b - a) * mix;
    const dur = d <= 2400 ? 700 + d * 0.25 : 1300 + 750 * (1 - Math.exp(-(d - 2400) / 3000));
    const ease = bezier(lerp(0.25, 0.28), lerp(0.4, 0.1), lerp(0.1, 0.3), 1);
    const t0 = performance.now();
    const g = {
      raf: 0,
      end() {
        if (running !== g) return;
        running = null;
        cancelAnimationFrame(g.raf);
        STOPS.forEach((ev) => window.removeEventListener(ev, g.end));
        root.classList.remove("gliding");
      },
    };
    running = g;
    root.classList.add("gliding");
    STOPS.forEach((ev) => window.addEventListener(ev, g.end, { passive: true }));
    (function step(now) {
      if (running !== g) return;
      const u = Math.min(1, (now - t0) / dur);
      window.scrollTo(0, from + dist * ease(u));
      if (u < 1) g.raf = requestAnimationFrame(step);
      else { g.end(); if (how.done) how.done(); }
    })(t0);
  }

  // Once arrived, the keyboard's focus follows to the section's heading, so the next Tab
  // starts there and a screen reader reads on from it. No ring: the heading isn't a control.
  // Never twice: if it already has the focus, nothing moves.
  function focusHead(head) {
    if (!head || document.activeElement === head) return;
    head.setAttribute("tabindex", "-1");
    head.style.outline = "none";
    head.focus({ preventScroll: true });
  }

  // MARK: In-page links

  // Down to where they point, on the same glide. To the section's heading, a little below the
  // bar, not its top: the sections open with a lot of night above their headings.
  document.querySelectorAll("[data-glide]").forEach((a) => a.addEventListener("click", (e) => {
    const t = document.querySelector(a.getAttribute("href"));
    if (!t) return;
    e.preventDefault();
    const head = t.querySelector("h2");
    const y = head ? head.getBoundingClientRect().top - 120 : t.getBoundingClientRect().top;
    glideTo(Math.max(0, y + window.scrollY), { done: () => focusHead(head) });
  }));

  // MARK: Windows links

  // STORE is the Microsoft Store page; INSTALLER the GitHub one. Empty, a button picks Windows
  // in the steps below and goes nowhere else.
  const WIN = {
    store: "https://apps.microsoft.com/detail/9MSR9JKZKR50",
    installer: "https://github.com/mapuchuu/longyan-reader/releases/tag/windows-v1.1.0",
  };
  document.querySelectorAll("[data-store]").forEach((a) => { if (WIN.store) a.href = WIN.store; });
  document.querySelectorAll("[data-installer]").forEach((a) => { if (WIN.installer) a.href = WIN.installer; });

  // MARK: Download buttons

  // Every download button is for one system. On a computer it picks that system in the
  // steps, the link does the rest (downloads the zip or the installer, or opens the Store),
  // and the page glides to the steps, where a note says it has started, with a way to try
  // again. A phone can't run the app: there the buttons open the share sheet (AirDrop,
  // Messages, Mail) to send this page to a computer, or copy its link where there's no
  // share sheet.
  const phone = matchMedia("(hover: none) and (pointer: coarse)");
  const install = document.getElementById("install");
  const started = document.getElementById("started");
  const PAGE = "https://longyan.app/#install";
  const SHARE = { title: "Longyan Reader", url: PAGE };
  const canShare = !!(navigator.share && (!navigator.canShare || navigator.canShare(SHARE)));
  // Either system's button sends the same page, so a phone never has to know which computer.
  const phoneLabel = () => `${canShare ? "Send to" : "Copy link for"} your computer`;
  document.querySelectorAll("[data-download] .for-phone").forEach((l) => { l.textContent = phoneLabel(); });

  function copy(text) {
    if (navigator.clipboard && window.isSecureContext) return navigator.clipboard.writeText(text).then(() => true, () => copyOld(text));
    return Promise.resolve(copyOld(text));
  }
  function copyOld(text) {
    const t = document.createElement("textarea");
    t.value = text; t.setAttribute("readonly", ""); t.style.cssText = "position:fixed;opacity:0;top:0;left:0";
    document.body.append(t); t.select();
    let ok = false;
    try { ok = document.execCommand("copy"); } catch (_) {}
    t.remove();
    return ok;
  }
  function copyWithNote(a) {
    const label = a.querySelector(".for-phone");
    copy(PAGE).then((ok) => {
      if (!label) return;
      clearTimeout(a._copied);
      label.textContent = ok ? "Link copied" : "Couldn’t copy. Open longyan.app on your computer";
      a._copied = setTimeout(() => { label.textContent = phoneLabel(); }, ok ? 2200 : 4000);
    });
  }

  // Down to the steps, and the focus to their heading once there.
  const toInstall = () => glideTo(install.getBoundingClientRect().top + window.scrollY, { done: () => focusHead(install.querySelector("h2")) });

  document.querySelectorAll("[data-download]").forEach((a) => a.addEventListener("click", (e) => {
    if (phone.matches) {
      e.preventDefault();
      // Closing the sheet is an AbortError: nothing to do. Any other failure copies instead.
      if (canShare) navigator.share(SHARE).catch((err) => { if (!err || err.name !== "AbortError") copyWithNote(a); });
      else copyWithNote(a);
      return;
    }
    if (window.LongyanInstall && a.dataset.get) window.LongyanInstall.pick(a.dataset.get);
    const live = !a.getAttribute("href").startsWith("#");
    if (live && install && started) {
      const store = a.hasAttribute("data-store"), github = a.hasAttribute("data-installer");
      started.querySelector(".started-done").textContent = store ? "The Microsoft Store is opening." : github ? "The installers are on GitHub, in a new tab." : "Your download has started.";
      started.querySelector(".started-again").textContent = store || github ? "Didn’t open?" : "Didn’t start?";
      started.querySelector("a").href = a.href;
      install.classList.add("downloading");
    } else if (!live) e.preventDefault();
    if (install && !install.contains(a)) setTimeout(toInstall, live ? 50 : 0);
  }));

  // For tests.
  window.LongyanLinks = { glideTo };
})();
