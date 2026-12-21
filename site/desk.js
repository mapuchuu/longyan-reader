// The desk: apps you can read in, sitting on the page under the opening's words, and one card.
// Any number of .d-win windows (desk.css places them; this only adds the visitor's drags). It's
// a Mac: click a Chinese word, drag across a few, triple-click a line, or use the arrow keys in
// a window's content; the eye comes up just after the selection, and the eye (or ⌃⌥L, or
// Enter) opens its card. A press brings a window forward; title bars move windows.
//
// On load, after a beat, 成龙 is selected and its card opens. "Play it again" plays that again.
//
// Data: desk-open.js holds every line's selection table and the opening's cards (cut from
// desk-data.js); desk-data.js (the full file, made by scripts/desk-data.py) loads async at the
// end of the page. A lookup made before it lands waits for it.
(function () {
  "use strict";
  const root = document.documentElement;
  // Focus rings show only while the keyboard is in use: a click never draws one.
  addEventListener("keydown", (e) => { if (!e.metaKey && !e.ctrlKey && !e.altKey && !["Shift", "Meta", "Control", "Alt"].includes(e.key)) root.classList.add("kb"); }, true);
  addEventListener("pointerdown", () => root.classList.remove("kb"), true);
  // The page's render-blocking <link rel=expect> holds the first paint until the screen is
  // built. It goes at the end of this script.
  const unblock = () => document.querySelectorAll('link[rel="expect"]').forEach((l) => l.remove());
  // The phone's button label, worded as links.js words it, but set before the first paint so it
  // never changes in front of the visitor.
  {
    const share = { title: "Longyan Reader", url: "https://longyan.app/#install" };
    const label = `${navigator.share && (!navigator.canShare || navigator.canShare(share)) ? "Send to" : "Copy link for"} your computer`;
    document.querySelectorAll(".hero [data-download] .for-phone").forEach((l) => { l.textContent = label; });
  }

  const Card = () => window.LongyanCard;
  const OPEN = window.LONGYAN_DESK_OPEN || {};
  // desk-open.js has every line's selection table and the opening's cards; the rest comes with
  // desk-data.js. A lookup made before that lands opens when it does (onData).
  let DESK = window.LONGYAN_DESK || null;
  const onData = [];
  if (!DESK) {
    try {
      Object.defineProperty(window, "LONGYAN_DESK", { configurable: true, enumerable: true, get: () => DESK, set: (v) => { DESK = v; onData.splice(0).forEach((f) => f()); } });
    } catch (e) { /* already defined: read as it is */ }
  }
  const dataFor = (t) => ((DESK || window.LONGYAN_DESK) && (DESK || window.LONGYAN_DESK)[t]) || OPEN[t] || null;
  const isCard = (d, k) => !!(d.cards[k] || (d.kw && d.kw.includes(k)));
  const isPhrase = (d, k) => !!((d.phrases && d.phrases[k]) || (d.kp && d.kp.includes(k)));

  const stage = document.getElementById("stage");
  const desk = stage && stage.querySelector(".d-desk");
  if (!desk) { unblock(); return; }
  const scene = stage.closest(".opening") || stage;
  const wrap = stage.closest(".stage-wrap") || stage;
  const chip = desk.querySelector(".d-chip");
  const tip = desk.querySelector(".d-tip");
  const live = document.querySelector(".desk-sr") || document.createElement("p");
  const tryEl = stage.querySelector(".try-here");
  const bar = document.querySelector(".bar");
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  // ?still, reduced motion and automated browsers (unless ?play) open at once, without the beat.
  const still = /[?&]still/.test(location.search) || reduce || (navigator.webdriver && !/[?&]play/.test(location.search));
  const wideMQ = matchMedia("(min-width: 1000px)");
  const wide = () => wideMQ.matches;
  const coarse = matchMedia("(hover: none) and (pointer: coarse)");
  const FADE = "cubic-bezier(.44,0,.56,1)";
  const CONTENT = ".d-page, .d-feed, .d-content";
  const clamp = (x, a, b) => Math.max(a, Math.min(b, x));
  const shown = (el) => !!el && el.getClientRects().length > 0;
  const hits = (a, b) => a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom;

  // MARK: Lines: every piece of Chinese on the desk, a span per character.
  const lines = [];
  desk.querySelectorAll(".d-s").forEach((el) => {
    const text = el.textContent;
    el.replaceChildren(...[...text].map((ch) => { const c = document.createElement("span"); c.className = "d-c"; c.textContent = ch; return c; }));
    const line = { el, text, chars: [...el.children], win: el.closest(".d-win"), get d() { return dataFor(text); } };
    el._line = line;
    lines.push(line);
  });
  const lead = lines.find((l) => l.el.id === "lead-line") || null;
  const OPENR = (() => { const m = /^(\d+)-(\d+)$/.exec((lead && lead.el.dataset.open) || ""); return m ? { a: +m[1], b: +m[2] } : null; })();
  const contentOf = (el) => el.closest(CONTENT) || el.closest(".d-win");

  // MARK: Windows: stacked back to front in the page's order, the key one behind them at home. Pressing in
  // one brings it forward; another app coming forward takes the selection (and its card) with it.
  const wins = [...desk.querySelectorAll(".d-win")];
  const homeKey = wins.find((w) => w.classList.contains("is-key")) || (lead && lead.win) || wins[wins.length - 1];
  let order = [], keyWin = null;
  function stack(w) {
    order = order.filter((o) => o !== w);
    order.push(w);
    keyWin = w;
    order.forEach((o, k) => { o.classList.toggle("is-key", o === w); o.style.zIndex = 10 + k; });
  }
  // `top`: over every other window too (its title bar was pressed). At home the key window is
  // the big one at the back, the small ones in front of it; working in it leaves them there.
  function front(w, top) {
    if (!w) return;
    if (sel && sel.line.win !== w) { closeCard(); sel = null; raw = null; paint(); chipOff(); }
    if (keyWin !== w || (top && order[order.length - 1] !== w)) stack(w);
  }

  // Where a window is: where desk.css put it plus the visitor's drag (the translate property).
  // `off` is where it may be; what shows may include the rubber band's give.
  const off = new Map();
  function showOff(w, x, y) { w._shown = { x, y }; w.style.translate = x || y ? `${Math.round(x * 10) / 10}px ${Math.round(y * 10) / 10}px` : ""; }
  function setOff(w, x, y) { off.set(w, { x, y }); showOff(w, x, y); }
  // Where it may go, in the viewport: its title bar under the nav, 12 px from the sides, its
  // foot no lower than a little past the stage. `keep`: a spot it's already at stays allowed.
  function bounds(w, keep) {
    const r = w.getBoundingClientRect(), s = w._shown || { x: 0, y: 0 };
    const base = { left: r.left - s.x, right: r.right - s.x, top: r.top - s.y, bottom: r.bottom - s.y };
    const vw = root.clientWidth, top = (bar ? bar.offsetHeight : 0) + 8, sb = stage.getBoundingClientRect().bottom;
    let x0 = 12 - base.left, x1 = vw - 12 - base.right, y0 = top - base.top, y1 = sb + 60 - base.bottom;
    if (keep) { x0 = Math.min(x0, keep.x); x1 = Math.max(x1, keep.x); y0 = Math.min(y0, keep.y); y1 = Math.max(y1, keep.y); }
    return { x0, x1: Math.max(x0, x1), y0, y1: Math.max(y0, y1) };
  }
  const clampOff = (w, x, y, keep) => { const B = bounds(w, keep); return { x: clamp(x, B.x0, B.x1), y: clamp(y, B.y0, B.y1) }; };
  // The desk as it was: every window home, the first key window in front.
  // `glide`: moved windows slide home (Play it again).
  // Returns whether any window had been moved.
  let homeT = 0;
  function home(glide) {
    const moved = wins.filter((w) => w._shown && (w._shown.x || w._shown.y));
    const slide = glide && !reduce && moved.length > 0;
    clearTimeout(homeT);
    if (slide) { if (winMove) winMove = null; for (const w of moved) { if (w._spring) cancelAnimationFrame(w._spring); w._spring = 0; w.classList.add("d-homing"); } void wrap.offsetHeight; }
    for (const w of wins) { off.delete(w); showOff(w, 0, 0); w.classList.remove("moving"); }
    stack(homeKey);
    order = [homeKey, ...wins.filter((w) => w !== homeKey)];
    order.forEach((o, k) => { o.style.zIndex = 10 + k; });
    // A card on a word in a window that moves would be left behind: it goes.
    if (glide && sel && isOpen() && moved.some((w) => w.contains(sel.line.el))) closeCard(true);
    if (slide) { chipOff(); homeT = setTimeout(() => { for (const w of moved) w.classList.remove("d-homing"); placeChip(); }, 640); }
    return moved.length > 0;
  }
  home();

  // Moving a window by its title bar (mouse, pen or touch, with pointer capture). Pushed past
  // where it may go it gives a little, as a Mac's lists do past their end, and springs back
  // when let go: (1 - 1 / (d c / D + 1)) D, D = 11 px.
  const BAND = 11, BAND_C = 0.55;
  const rubber = (d) => (1 - 1 / ((d * BAND_C) / BAND + 1)) * BAND;
  let winMove = null;
  for (const w of wins) {
    const handle = w.querySelector(".d-drag");
    if (!handle) continue;
    handle.addEventListener("pointerdown", (e) => {
      if (!wide() || e.button !== 0) return;
      e.preventDefault();
      front(w, true);
      closeCard();
      chipOff();
      const p = off.get(w) || { x: 0, y: 0 };
      if (w._spring) { cancelAnimationFrame(w._spring); w._spring = 0; }
      winMove = { w, id: e.pointerId, sx: e.clientX, sy: e.clientY, start: { ...p }, legal: { ...p }, band: null };
      try { handle.setPointerCapture(e.pointerId); } catch (_) {}
      w.classList.add("moving");
    });
    handle.addEventListener("pointermove", (e) => {
      const m = winMove;
      if (!m || m.w !== w || e.pointerId !== m.id) return;
      const tx = m.start.x + e.clientX - m.sx, ty = m.start.y + e.clientY - m.sy;
      const L = clampOff(w, tx, ty, m.start);
      let bx = 0, by = 0;
      const ox = tx - L.x, oy = ty - L.y, d = Math.hypot(ox, oy);
      if (d > 0.01 && !reduce) { const k = rubber(d) / d; bx = ox * k; by = oy * k; }
      m.legal = L; m.band = { x: bx, y: by };
      off.set(w, L);
      showOff(w, L.x + bx, L.y + by);
    });
    const end = (e) => {
      const m = winMove;
      if (!m || m.w !== w || e.pointerId !== m.id) return;
      winMove = null;
      w.classList.remove("moving");
      const settle = () => { w._spring = 0; setOff(w, m.legal.x, m.legal.y); placeChip(); };
      const b = m.band;
      if (!b || reduce || Math.hypot(b.x, b.y) < 0.3) { settle(); return; }
      // Spring back: critically damped, about a quarter second.
      let bx = b.x, by = b.y, vx = 0, vy = 0, last = performance.now();
      const K = 21;
      const f = (now) => {
        const dt = Math.min(0.05, (now - last) / 1000); last = now;
        vx += (-K * K * bx - 2 * K * vx) * dt; vy += (-K * K * by - 2 * K * vy) * dt; bx += vx * dt; by += vy * dt;
        if (Math.hypot(bx, by) < 0.2 && Math.hypot(vx, vy) < 10) { settle(); return; }
        showOff(w, m.legal.x + bx, m.legal.y + by);
        w._spring = requestAnimationFrame(f);
      };
      w._spring = requestAnimationFrame(f);
    };
    handle.addEventListener("pointerup", end);
    handle.addEventListener("pointercancel", end);
  }
  // On a real change of size: a moved window is kept on the screen; under 1000 px they're home.
  function reclamp() {
    for (const w of wins) {
      const p = off.get(w);
      if (!p) continue;
      if (!wide() || !shown(w)) { off.delete(w); showOff(w, 0, 0); continue; }
      const q = clampOff(w, p.x, p.y);
      setOff(w, q.x, q.y);
    }
  }

  // MARK: Selection: one, in the key window, painted under the characters as the app does.
  let sel = null;            // { line, a, b, word }
  let raw = null;            // a drag in progress: { line, a, b }
  let painted = [];
  function paint() {
    for (const c of painted) c.classList.remove("on");
    painted = [];
    const s = raw || sel;
    if (!s) return;
    painted = s.line.chars.slice(s.a, s.b);
    for (const c of painted) c.classList.add("on");
  }
  // Snaps a raw range to what the app would select (the data's own table), else to the words.
  function snap(line, a, b) {
    const d = line.d;
    if (!d) return null;
    const m = d.selections && d.selections[`${a}-${b}`];
    if (m) return { a: m[0], b: m[1], word: !!m[2] };
    const toks = d.tokens.filter((t) => t.range[1] > a && t.range[0] < b);
    if (!toks.length) return null;
    const s = toks[0].range[0], e = toks[toks.length - 1].range[1];
    if (isCard(d, `${s}-${e}`)) return { a: s, b: e, word: true };
    if (isPhrase(d, `${s}-${e}`)) return { a: s, b: e, word: false };
    return null;
  }
  function wordAt(line, i) {
    const d = line.d;
    if (!d) return null;
    const t = d.tokens.find((t) => i >= t.range[0] && i < t.range[1]);
    if (!t) return null;
    const k = `${t.range[0]}-${t.range[1]}`;
    if (isCard(d, k)) return { a: t.range[0], b: t.range[1], word: true };
    if (isPhrase(d, k)) return { a: t.range[0], b: t.range[1], word: false };
    return null;
  }
  function select(line, s) {
    closeCard(true);
    sel = line && s ? { line, a: s.a, b: s.b, word: !!s.word } : null;
    raw = null;
    if (sel && sel.line.win !== keyWin) stack(sel.line.win);
    paint();
    unwait();
    chip.classList.remove("pressed");
    placeChip();
  }
  function clearSel() { closeCard(true); sel = null; raw = null; paint(); chipOff(); }
  const selText = (s) => s.line.text.slice(s.a, s.b);
  // The selection's rows on the screen, one box per row.
  function rowsOf(line, a, b) {
    const rows = [];
    for (let i = a; i < b; i++) {
      const r = line.chars[i].getBoundingClientRect();
      const row = rows.find((w) => Math.abs(w.top - r.top) < 4);
      if (row) { row.left = Math.min(row.left, r.left); row.right = Math.max(row.right, r.right); row.bottom = Math.max(row.bottom, r.bottom); }
      else rows.push({ left: r.left, right: r.right, top: r.top, bottom: r.bottom });
    }
    return rows;
  }
  function boxOf(s) {
    const rows = rowsOf(s.line, s.a, s.b);
    return { left: Math.min(...rows.map((r) => r.left)), right: Math.max(...rows.map((r) => r.right)), top: rows[0].top, bottom: Math.max(...rows.map((r) => r.bottom)), last: rows[rows.length - 1], rows };
  }

  // MARK: The eye: as in the app (Chip.swift), it floats over the page, its 30 pt target 4 pt
  // after the selection's last character, centred on that row. Nothing in the text moves for
  // it; it sits over whatever comes next. A window over the selection, or the selection
  // scrolled out of its window, hides the eye.
  const EYE = 22, PAD = 4;
  let chipBelow = false;
  function chipSpot(s) {
    const cr = contentOf(s.line.el).getBoundingClientRect(), dr = desk.getBoundingClientRect();
    const last = s.line.chars[s.b - 1].getBoundingClientRect(), cy = (last.top + last.bottom) / 2;
    if (cy < cr.top + 2 || cy > cr.bottom - 2) return null;
    return { x: last.right + PAD + 3 + EYE / 2 - dr.left, y: cy - dr.top, below: false };
  }
  function placeChip() {
    const s = sel;
    if (!s || !shown(s.line.el) || raw || winMove) { chipOff(); return; }
    const p = chipSpot(s);
    if (!p) { chipOff(); return; }
    // A window over the selection hides the eye with it.
    const c = s.line.chars[s.b - 1].getBoundingClientRect();
    const hit = document.elementsFromPoint((c.left + c.right) / 2, (c.top + c.bottom) / 2).find((e) => e !== chip && !chip.contains(e));
    if (hit && !s.line.el.contains(hit) && !hit.closest(".lc-card, .pick-note")) { chipOff(); return; }
    chipBelow = p.below;
    // In the page's order the eye comes right after its selection's window, so Tab goes from
    // the window to its eye, then on to the next window.
    const w = s.line.win;
    if (w && w.nextElementSibling !== chip && document.activeElement !== chip) w.after(chip);
    chip.style.left = Math.round(p.x * 2) / 2 + "px";
    chip.style.top = Math.round(p.y * 2) / 2 + "px";
    chip.classList.remove("off");
    chip.tabIndex = 0;
    chip.removeAttribute("aria-hidden");
    chip.setAttribute("aria-label", `Look up ${selText(s)} (Control-Option-L)`);
  }
  function chipOff() {
    chip.classList.add("off");
    chip.tabIndex = -1;
    chip.setAttribute("aria-hidden", "true");
    if (document.activeElement === chip) chip.blur();
    hideTip();
  }
  function setPressed(on) {
    chip.classList.toggle("pressed", on);
    chip.setAttribute("aria-expanded", on ? "true" : "false");
  }

  // MARK: The card: card.js's own floating card; the desk gives it the selection's rect. Its
  // size, Show All, scrolling, pin, moving, resizing and closing (a click elsewhere, Esc, a
  // scroll that moves its selection) are card.js's, as in the app.
  let ours = null;            // the card the desk opened, while it shows
  let opened = null;          // the selection it shows
  let cardAtResize = null;    // { at }: it was open when the window last changed size (at: a pinned card's spot)
  const isOpen = () => !!(ours && Card() && Card().open === ours);
  const held = () => isOpen() && Card().pinned;
  // `force`: Esc, a reset. Otherwise a pinned card stays.
  function closeCard(quick, force) {
    if (!force && held()) return;
    unwait();
    if (isOpen()) Card().close(!!quick, true, true);
    setPressed(false);
  }
  // The selection's rect on the screen, as card.js takes it: on a wide screen the card opens
  // beside it, right of the eye, where it fits there; else under it (or over it, short of
  // room), clear of the eye. On a narrow screen the sentence wraps: the card
  // hangs under all of it, not across its next row.
  const LIFT = 16;   // a card beside its selection starts this far above the selection's window
  function anchorOf(s) {
    const b = boxOf(s), st = stage.getBoundingClientRect();
    const eye = chip.classList.contains("off") ? null : chip.getBoundingClientRect();
    let bottom = wide() ? b.bottom : Math.max(b.bottom, s.line.el.getBoundingClientRect().bottom);
    // The eye whole, wherever it sits: the card opens clear of it.
    if (eye) bottom = Math.max(bottom, eye.bottom);
    const right = eye ? Math.max(b.right, eye.right) : b.right;
    // Beside it only where "Picked from context" still has its place right of the card.
    const side = wide() && right + 12 + 414 + 184 <= innerWidth;
    return { left: eye ? Math.min(b.left, eye.left) : b.left, right, top: eye ? Math.min(b.top, eye.top) : b.top, bottom: bottom + 2, preferBelow: true, side, sideTop: s.line.win.getBoundingClientRect().top - LIFT,
      maxBottom: innerHeight - 10, maxRight: Math.min(innerWidth, st.right) - 10, keepOnHeightResize: true, minTop: navFloor() };
  }
  // The card never goes up under the fixed nav: its top stays 8 px under the nav's bottom.
  function navFloor() {
    const r = bar && bar.getBoundingClientRect();
    return Math.max(8, r && r.bottom > 0 ? r.bottom + 8 : 8);
  }
  // A word's readings as a proper noun (土 as Tǔ, the Tu people) or a brand (老板 as Robam) are
  // noise for a learner here: the desk's cards leave them out unless one is the pick or the
  // word has nothing else. The pick and the grammar list are renumbered to match. A sense
  // marked keep (成龙's Jackie Chan, the wrong meaning the opening card shows on purpose) stays.
  const properNoun = (s) => !s.keep && (/^[A-ZĀÁǍÀĒÉĚÈĪÍǏÌŌÓǑÒŪÚǓÙ]/.test(s.pinyin || s.marked || "") || /\(brand\)/i.test(s.listed || s.short || ""));
  function heroSenses(info, all) {
    const ci = info.chosen > 0 ? info.chosen - 1 : -1;
    if (all.every(properNoun)) return { info, senses: all };
    const keep = all.map((sn, i) => i === ci || !properNoun(sn));
    if (keep.every(Boolean)) return { info, senses: all };
    const map = [], senses = [];
    all.forEach((sn, i) => { if (keep[i]) { map[i] = senses.length; senses.push(sn); } });
    const out = { ...info };
    if (ci >= 0) out.chosen = map[ci] + 1;
    if (info.grammar && info.grammar.listed) out.grammar = { ...info.grammar, listed: info.grammar.listed.filter((i) => keep[i]).map((i) => map[i]) };
    return { info: out, senses };
  }
  // Opens the selection's card. `opts.inPlace`: a word card's "Part of" row, whose card replaces
  // this one where it stands. `opts.at`: a pinned card's spot before a resize (it opens there).
  let pending = null;         // a lookup waiting for desk-data.js: { s, opts }
  let waitT = 0, dataFailed = false;
  function unwait() {
    pending = null;
    clearTimeout(waitT);
    chip.classList.remove("waiting");
    chip.removeAttribute("aria-busy");
  }
  function lookUp(opts = {}) {
    const s = sel;
    if (!s || !Card() || !s.line.d) return null;
    const { line, a, b, word } = s, d = line.d, key = `${a}-${b}`;
    hideTip();
    if (!(word ? d.cards[key] : d.phrases && d.phrases[key])) {
      closeCard(true);
      if (!d.partial) return null;
      // Its card is in desk-data.js, still on its way: the eye is pressed now and the card opens
      // when the file lands, unless the visitor has moved on. While it waits the eye breathes;
      // if the file fails or takes past 8 s it lets go.
      if (dataFailed) { say("Couldn’t load this word."); return null; }
      setPressed(true);
      chip.classList.add("waiting");
      chip.setAttribute("aria-busy", "true");
      live.textContent = `Loading ${selText(s)}…`;
      if (!pending) onData.push(() => { const p = pending; unwait(); if (p && sel === p.s && chip.classList.contains("pressed") && !isOpen()) lookUp(p.opts); });
      pending = { s, opts };
      clearTimeout(waitT);
      waitT = setTimeout(() => { if (pending) { unwait(); setPressed(false); say("Still loading. Try again in a moment."); } }, 8000);
      return null;
    }
    unwait();
    dropPick(true);
    const anchor = anchorOf(s);
    if (opts.at) anchor.at = opts.at;
    let o = null, chosen = -1;
    if (word) {
      const { info, senses } = heroSenses(d.cards[key], d.words[d.cards[key].word] || []);
      o = Card().openWord({ senses, card: info, inPlace: opts.inPlace, onPart: (p) => { select(line, { a: p.range[0], b: p.range[1], word: true }); lookUp({ inPlace: true }); } }, anchor);
      if (!o) return null;
      if (info.chosen > 0 && senses.length > 1 && !info.grammar) chosen = info.chosen - 1;
      o.text = info.word;
      live.textContent = `${info.word}: ${info.meaning}`;
    } else {
      const ph = d.phrases[key];
      o = Card().openPhrase({ phrase: ph, words: d.words }, anchor);
      if (!o) return null;
      o.text = selText(s);
      if (ph.translation) live.textContent = ph.translation;
    }
    ours = o; opened = s;
    // The card sits at the end of the page, but it isn't a stop in the page's own Tab order
    // (its controls are taken out of it, as they come): it's reached from its eye, or opened
    // from the keys, which gives it the focus. The desk moves the focus round it (below).
    // Its scroller too: Chrome makes a scroller a Tab stop once nothing in it is, and the card
    // fits without scrolling (fitZoom); its controls are reached by Tab from the eye.
    const untab = () => o.el.querySelectorAll(FOCUSABLE + ", .lc-scroll").forEach((x) => { if (x !== o.el && x.tabIndex !== -1) x.tabIndex = -1; });
    untab();
    if (window.MutationObserver) {
      new MutationObserver(untab).observe(o.el, { childList: true, subtree: true });
      // A closing card is gone for the keys: Chrome would still stop on its scroller.
      new MutationObserver(() => { if (o.el.classList.contains("lc-closing")) o.el.inert = true; }).observe(o.el, { attributes: true, attributeFilter: ["class"] });
    }
    // Esc gives the focus back: card.js keeps where a keyboard opening came from; failing
    // that (⌃⌥L with the focus nowhere), the eye or the selection's window.
    requestAnimationFrame(() => { if (ours === o && !o.returnFocus) o.returnFocus = backTo(); });
    o.top0 = s.line.chars[s.a].getBoundingClientRect().top;
    // The card stays while its selection doesn't move on the screen; once the page carries it
    // away, card.js puts it away.
    o.anchorStill = () => sel === s && Math.abs(s.line.chars[s.a].getBoundingClientRect().top - o.top0) < 2;
    // The eye is the card's own button: pressed again it puts the card away.
    o.keepFor = ".d-chip";
    o.el.classList.add("d-card");
    setPressed(true);
    const prev = o.onClose;
    o.onClose = () => {
      if (prev) prev();
      if (ours !== o) return;
      ours = null; setPressed(false);
      // Closed by card.js for a resize: the desk opens it again once it has the new size.
      if (window.event && window.event.type === "resize") cardAtResize = { at: Card().pinned ? spotOf(o, o.lastRect) : null };
    };
    if (chosen >= 0) pick(o, () => ({ scope: o.el, chosen, id: "word" }));
    else if (o.pickTarget) pick(o, o.pickTarget);
    return o;
  }

  // desk-data.js didn't load (its onerror): one more try, then a waiting eye lets go.
  addEventListener("longyan-desk-failed", (e) => {
    const src = e.detail || "";
    if (src && !/[?&]retry/.test(src)) {
      const s = document.createElement("script");
      s.src = src + (src.includes("?") ? "&" : "?") + "retry=1";
      s.async = true;
      s.onerror = () => dispatchEvent(new CustomEvent("longyan-desk-failed"));
      document.body.append(s);
      return;
    }
    dataFailed = true;
    if (pending) { unwait(); setPressed(false); say("Couldn’t load this word."); }
  });

  // MARK: The system tooltip by the eye: "Look Up Selection ⌃⌥L" on hover, or a word that can't
  // open saying so, fading. It never covers the selection or the eye, and stays on the screen.
  const TIP_HTML = tip.innerHTML;
  let tipT = 0, sayT = 0;
  function hideTip() { clearTimeout(tipT); clearTimeout(sayT); tip.classList.remove("on"); }
  function say(text) {
    live.textContent = text;
    clearTimeout(tipT); clearTimeout(sayT);
    if (chip.classList.contains("off")) return;
    tip.textContent = text;
    tip.classList.add("d-say");
    const dr = desk.getBoundingClientRect(), cr = chip.getBoundingClientRect(), tw = tip.offsetWidth, th = tip.offsetHeight;
    const mine = sel ? sel.line.chars.slice(sel.a, sel.b).map((c) => c.getBoundingClientRect()) : [];
    const vw = root.clientWidth, y0 = (bar ? bar.offsetHeight : 0) + 4, cx = (cr.left + cr.right) / 2, cy = (cr.top + cr.bottom) / 2;
    const tries = [{ x: cr.right + 6, y: cy - th / 2 }, { x: cx - tw / 2, y: cr.top - 6 - th }, { x: cx - tw / 2, y: cr.bottom + 6 }, { x: cr.left - 6 - tw, y: cy - th / 2 }, { x: cr.right - tw, y: cr.bottom + 6 }]
      .map((q) => ({ x: Math.round(clamp(q.x, 8, vw - 8 - tw)), y: Math.round(clamp(q.y, y0, innerHeight - 6 - th)) }));
    const clear = (q) => { const b = { left: q.x - 2, right: q.x + tw + 2, top: q.y - 2, bottom: q.y + th + 2 }; return !hits(b, cr) && !mine.some((r) => hits(b, r)); };
    const at = tries.find(clear) || tries[2];
    tip.style.left = at.x - dr.left + "px";
    tip.style.top = at.y - dr.top + "px";
    tip.classList.add("on");
    sayT = setTimeout(() => tip.classList.remove("on"), 2600);
  }
  chip.addEventListener("pointerenter", (e) => {
    if (e.pointerType !== "mouse" || isOpen() || tip.classList.contains("on")) return;
    tip.innerHTML = TIP_HTML; tip.classList.remove("d-say");
    const dr = desk.getBoundingClientRect();
    const x = clamp(e.clientX - 2, 8, root.clientWidth - 8 - tip.offsetWidth);
    tip.style.left = x - dr.left + "px"; tip.style.top = e.clientY + 22 - dr.top + "px";
    clearTimeout(tipT); tipT = setTimeout(() => tip.classList.add("on"), 700);
  });
  chip.addEventListener("pointerleave", () => { if (!tip.classList.contains("d-say")) hideTip(); });

  // MARK: "Picked from context": beside the card's picked row on its right, its arrow on the
  // row's middle. Narrow, with no room beside the card, it hangs under the card, its arrow up
  // under the row's check, while that row is the card's last. It only follows the card: it
  // hides while the row is out of the card's view, or where it would cover text or leave the
  // screen. The row turns blue with it. It follows frame by frame only while something moves.
  const TIP = { arrow: 6, base: 7, r: 8, gap: 6 };
  function tipPath(w, h, ax) {
    const { arrow: A, base: b, r } = TIP, f = (v) => Math.round(v * 100) / 100;
    return `M${r},${A} H${f(ax - b)} C${f(ax - b * 0.45)},${A} ${f(ax - 1.7)},1.6 ${f(ax - 0.55)},.6 Q${f(ax)},0 ${f(ax + 0.55)},.6 C${f(ax + 1.7)},1.6 ${f(ax + b * 0.45)},${A} ${f(ax + b)},${A}` +
      ` H${f(w - r)} A${r},${r} 0 0 1 ${w},${A + r} V${f(A + h - r)} A${r},${r} 0 0 1 ${f(w - r)},${f(A + h)} H${r} A${r},${r} 0 0 1 0,${f(A + h - r)} V${A + r} A${r},${r} 0 0 1 ${r},${A} Z`;
  }
  function sidePath(w, h, ay) {
    const { arrow: A, base: b, r } = TIP, f = (v) => Math.round(v * 100) / 100;
    return `M${A + r},0 H${f(A + w - r)} A${r},${r} 0 0 1 ${f(A + w)},${r} V${f(h - r)} A${r},${r} 0 0 1 ${f(A + w - r)},${f(h)}` +
      ` H${A + r} A${r},${r} 0 0 1 ${A},${f(h - r)} V${f(ay + b)} C${A},${f(ay + b * 0.45)} 1.6,${f(ay + 1.7)} .6,${f(ay + 0.55)}` +
      ` Q0,${f(ay)} .6,${f(ay - 0.55)} C1.6,${f(ay - 1.7)} ${A},${f(ay - b * 0.45)} ${A},${f(ay - b)} V${r} A${r},${r} 0 0 1 ${A + r},0 Z`;
  }
  // The text a box would lie on: the windows' words (where they show), the page's own words and
  // the quotes.
  function onText(q) {
    const b = { left: q.left - 2, right: q.right + 2, top: q.top - 2, bottom: q.bottom + 2 }, g = document.createRange();
    const rects = (el) => { const out = []; const wk = document.createTreeWalker(el, NodeFilter.SHOW_TEXT); for (let n = wk.nextNode(); n; n = wk.nextNode()) if (n.data.trim()) { g.selectNodeContents(n); out.push(...g.getClientRects()); } return out; };
    for (const w of wins) if (shown(w) && hits(b, w.getBoundingClientRect()) && rects(w).some((r) => r.width && hits(b, r))) return true;
    for (const el of document.querySelectorAll("[data-wall-text], .voices")) if (rects(el).some((r) => r.width && hits(b, r))) return true;
    return false;
  }
  let note = null;
  // Wakes the tip's frames for a while (`ms`) or until things settle.
  function kickPick(ms = 0) {
    if (!note) return;
    note.calm = 0;
    if (ms) note.busy = Math.max(note.busy, performance.now() + ms);
    if (!note.raf) note.raf = requestAnimationFrame(note.track);
  }
  // `target()`: where the pick is now, { scope, chosen, id }, or null while there's none.
  function pick(o, target) {
    dropPick(true);
    const el = document.createElement("div");
    el.className = "pick-note d-pick";
    el.setAttribute("aria-hidden", "true");
    el.innerHTML = `<div class="pick-tip"><div class="pick-glass"></div><svg class="pick-shape"><defs><linearGradient id="d-pick-edge" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".28"/><stop offset=".5" stop-color="#fff" stop-opacity=".12"/><stop offset="1" stop-color="#fff" stop-opacity=".08"/></linearGradient></defs><path stroke="url(#d-pick-edge)"/></svg><p class="pick-title">Picked from context</p></div>`;
    document.body.append(el);
    const n = { el, o, raf: 0, id: undefined, from: 0, key: "", sig: "", at: null, calm: 0, busy: performance.now() + 1000, ro: null };
    note = n;
    const tipEl = el.firstElementChild, glass = tipEl.children[0], shape = tipEl.children[1], path = shape.querySelector("path"), title = tipEl.children[2];
    const unmark = (keep) => o.el.querySelectorAll(".lc-row.here").forEach((r) => { if (r !== keep) r.classList.remove("here"); });
    n.unmark = () => unmark(null);
    if (window.ResizeObserver) { n.ro = new ResizeObserver(() => kickPick()); n.ro.observe(o.el); }
    const wake = () => kickPick();
    o.scroll && o.scroll.addEventListener("scroll", wake, { passive: true });
    const track = () => {
      n.raf = 0;
      if (note !== n) return;
      if (!o.el.isConnected || o.closing || Card().open !== o) { dropPick(); return; }
      const now = performance.now(), t = target();
      // A card, or a word's list in a phrase card, just opening: the tip waits till it's in.
      if ((t && t.id) !== n.id) { n.id = t && t.id; n.from = now + (reduce ? 0 : 300); n.calm = 0; }
      const row = t && t.scope.querySelector(`.lc-row[data-i="${t.chosen}"]`);
      const check = row && row.querySelector(".lc-check.on");
      // Picked something else, it's the visitor's pick now, not the app's: it doesn't show.
      const show = !!check && now >= n.from;
      unmark(show ? row : null);
      let sig = "";
      if (show) {
        row.classList.add("here");
        const cr = o.el.getBoundingClientRect(), rr = row.getBoundingClientRect(), sv = o.scroll.getBoundingClientRect(), ck = check.getBoundingClientRect();
        const w = title.offsetWidth, h = title.offsetHeight, A = TIP.arrow, sc = o.scroll, z = o.zoom || 1;
        sig = [cr.left, cr.top, cr.right, cr.bottom, rr.top, rr.bottom, sv.top, sv.bottom, ck.left, w, h, sc.scrollTop, innerWidth, innerHeight, ...wins.map((x) => x.style.translate + x.style.zIndex)].map((v) => (typeof v === "number" ? Math.round(v) : v)).join("|");
        if (sig !== n.sig) {
          n.sig = sig;
          // Whole between the card's fades: under the buttons once scrolled, over the bottom
          // fade while there's more below.
          const top = sv.top + (sc.scrollTop > 1 ? (o.slotBottom || 0) + 14 * z : 0);
          const bottom = sv.bottom - (sc.scrollHeight - sc.clientHeight - sc.scrollTop > 2 ? 36 * z : 0);
          const inView = rr.top >= top - 2 && rr.bottom <= bottom + 2;
          const mid = (rr.top + rr.bottom) / 2, reach = TIP.gap + A;
          let at = null;
          if (cr.right + reach + w <= innerWidth - 8) {
            const y = Math.round(mid - h / 2);
            at = { side: "right", x: Math.round(cr.right + reach), y, ay: Math.round(mid - y) };
          } else if (!wide() && cr.bottom - rr.bottom <= 24) {
            const cx = (ck.left + ck.right) / 2, x = Math.round(Math.max(cr.left + 8, Math.min(cx - (w - 16), cr.right - w)));
            at = { side: "under", x, y: Math.round(cr.bottom + 3 + A), ax: Math.max(TIP.r + TIP.base, Math.min(w - TIP.r - TIP.base, cx - x)) };
          }
          const box = at && (at.side === "right" ? { left: at.x - A, right: at.x + w, top: at.y, bottom: at.y + h } : { left: at.x, right: at.x + w, top: at.y - A, bottom: at.y + h });
          n.at = at && inView && box.top >= 4 && box.bottom <= innerHeight - 4 && box.left >= 4 && box.right <= innerWidth - 4 && !onText(box) ? at : null;
        }
        const at = n.at;
        if (at) {
          const key = `${w}|${h}|${at.side}|${at.ay}|${at.ax}`;
          if (key !== n.key) {
            n.key = key;
            if (at.side === "under") {
              const d = tipPath(w, h, at.ax);
              path.setAttribute("d", d);
              shape.setAttribute("viewBox", `-.5 -.5 ${w + 1} ${h + A + 1}`);
              Object.assign(shape.style, { left: "-.5px", top: -A - 0.5 + "px", width: w + 1 + "px", height: h + A + 1 + "px" });
              Object.assign(glass.style, { left: "0", top: -A + "px", width: w + "px", height: h + A + "px", clipPath: `path("${d}")` });
              tipEl.style.transformOrigin = `${at.ax}px ${-A}px`;
            } else {
              const d = sidePath(w, h, at.ay), W = w + A;
              path.setAttribute("d", d);
              shape.setAttribute("viewBox", `-.5 -.5 ${W + 1} ${h + 1}`);
              Object.assign(shape.style, { left: -A - 0.5 + "px", top: "-.5px", width: W + 1 + "px", height: h + 1 + "px" });
              Object.assign(glass.style, { left: -A + "px", top: "0", width: W + "px", height: h + "px", clipPath: `path("${d}")` });
              tipEl.style.transformOrigin = `${-A}px ${at.ay}px`;
            }
          }
          el.style.transform = `translate(${at.x}px, ${at.y}px)`;
          el.classList.add("on");
        } else el.classList.remove("on");
      } else el.classList.remove("on");
      // Still for a moment (and not waiting to show): the frames stop until something moves.
      const waiting = !!check && now < n.from;
      n.calm = sig === n.lastSig && !waiting ? n.calm + 1 : 0;
      n.lastSig = sig;
      if (n.calm < 20 || now < n.busy) n.raf = requestAnimationFrame(track);
    };
    n.track = track;
    n.drop = () => { if (n.ro) n.ro.disconnect(); o.scroll && o.scroll.removeEventListener("scroll", wake); };
    n.raf = requestAnimationFrame(track);
  }
  // It goes with its card, on the card's own fade; quick (a new card takes the place), at once.
  function dropPick(quick) {
    if (!note) return;
    const n = note; note = null;
    cancelAnimationFrame(n.raf); n.raf = 0; n.unmark(); n.drop();
    if (quick || reduce || !n.el.classList.contains("on")) { n.el.remove(); return; }
    n.el.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 160, easing: FADE, fill: "forwards" }).onfinish = () => n.el.remove();
  }
  // Anything that can move the card or its row wakes the tip.
  for (const ev of ["scroll", "resize", "pointermove", "pointerdown", "pointerup", "keydown", "wheel"]) addEventListener(ev, () => { if (note) kickPick(); }, { passive: true, capture: true });

  // MARK: Pointer. Mouse: press a character and drag across a few, or click one for its word;
  // triple-click for the line. Touch: nothing changes until the finger shows what it's doing:
  // mostly up or down is the page's scroll; across a line selects; a tap selects the word. A
  // touch selection opens its card at once (there's no hover, and the eye is small).
  let drag = null;
  desk.addEventListener("pointerdown", (e) => {
    if (e.button !== 0 || e.target.closest(".d-chip, .d-drag")) return;
    const win = e.target.closest(".d-win");
    if (!win) return;
    const c = e.target.closest(".d-s .d-c"), line = c && c.parentElement._line;
    const touch = e.pointerType !== "mouse";
    if (touch) {
      drag = { touch, id: e.pointerId, win, line: line && line.d ? line : null, i0: line ? line.chars.indexOf(c) : -1, i1: -1, x: e.clientX, y: e.clientY, dir: null, moved: false };
      return;
    }
    hideTip();
    front(win);
    // The press takes the focus to the window's content (without scrolling), so Tab goes on
    // from here, in the screen's order, and the keys work in the window clicked.
    const area = e.target.closest(CONTENT);
    if (area && area.tabIndex >= 0 && document.activeElement !== area) area.focus({ preventScroll: true });
    if (!line || !line.d) { clearSel(); return; }
    e.preventDefault();
    closeCard(true);
    // The room after the last selection stays open through the press and the drag, so the
    // characters stay where they were shown; it closes when the new selection is made.
    const i = line.chars.indexOf(c);
    drag = { touch, id: e.pointerId, win, line, i0: i, i1: i, x: e.clientX, y: e.clientY, moved: false };
  });
  function indexAt(line, x, y) {
    const el = document.elementFromPoint(x, y);
    const c = el && el.closest && el.closest(".d-c");
    if (c && c.parentElement === line.el) return line.chars.indexOf(c);
    // Past either end of the line: run to that end; elsewhere, the nearest character.
    let best = null, bd = Infinity;
    line.chars.forEach((q, i) => { const r = q.getBoundingClientRect(); const d = Math.hypot(Math.max(r.left - x, 0, x - r.right), Math.max(r.top - y, 0, y - r.bottom)); if (d < bd) { bd = d; best = i; } });
    return best;
  }
  addEventListener("pointermove", (e) => {
    const d = drag;
    if (!d || e.pointerId !== d.id) return;
    const dx = e.clientX - d.x, dy = e.clientY - d.y;
    if (d.touch) {
      if (!d.dir && Math.hypot(dx, dy) > 8) d.dir = Math.abs(dx) > Math.abs(dy) ? "x" : "y";
      // Up or down is the page's scroll, and a swipe across nothing selectable is too.
      if (d.dir === "y" || (d.dir === "x" && !d.line)) { drag = null; return; }
      if (d.dir !== "x") return;
      if (!d.moved) { front(d.win); closeCard(true); }
    } else if (!d.moved && Math.hypot(dx, dy) < 4) return;
    d.moved = true;
    const i = indexAt(d.line, e.clientX, e.clientY);
    if (i == null) return;
    d.i1 = i;
    raw = { line: d.line, a: Math.min(d.i0, i), b: Math.max(d.i0, i) + 1 };
    paint();
    chipOff();
  });
  addEventListener("pointerup", (e) => {
    const d = drag;
    if (!d || e.pointerId !== d.id) return;
    drag = null;
    if (d.touch && !d.moved) {
      // A tap: a click, for a touch.
      if (Math.hypot(e.clientX - d.x, e.clientY - d.y) > 8) return;
      front(d.win);
      if (!d.line) { clearSel(); return; }
    }
    const s = d.moved ? snap(d.line, Math.min(d.i0, d.i1), Math.max(d.i0, d.i1) + 1) : wordAt(d.line, d.i0);
    raw = null;
    if (!s) { clearSel(); return; }
    select(d.line, s);
    if (d.touch) lookUp();
  });
  addEventListener("pointercancel", (e) => { if (drag && e.pointerId === drag.id) { drag = null; if (raw) { raw = null; paint(); placeChip(); } } });
  desk.addEventListener("dblclick", (e) => { if (e.target.closest(".d-s")) e.preventDefault(); });
  // A triple click selects the whole line, as on a Mac; its eye opens the line's card.
  // The room for the eye opens after the first click, so the text under a double or triple
  // click can move, and the later clicks may land on the eye. A click series belongs to the
  // line its first press was on (pointerdown's own detail is 0, so the series is by time and place).
  let series = null;
  addEventListener("pointerdown", (e) => {
    if (e.pointerType !== "mouse" || e.button !== 0) return;
    const near = series && e.timeStamp - series.t < 700 && Math.hypot(e.clientX - series.x, e.clientY - series.y) <= 6;
    if (near) { series.t = e.timeStamp; return; }
    const c = e.target.closest && e.target.closest(".d-s .d-c");
    series = { line: c ? c.parentElement._line : null, x: e.clientX, y: e.clientY, t: e.timeStamp };
  }, true);
  const inSeries = (e) => e.detail > 1 && series && series.line && Math.hypot(e.clientX - series.x, e.clientY - series.y) <= 6;
  function tripleClick(e) {
    const c = e.target.closest(".d-s .d-c");
    const line = inSeries(e) ? series.line : c && c.parentElement._line;
    if (!line || !line.d) return;
    const s = snap(line, 0, line.chars.length);
    if (s) select(line, s);
  }
  desk.addEventListener("click", (e) => { if (e.detail >= 3 && !e.target.closest(".d-chip")) tripleClick(e); });

  chip.addEventListener("pointerdown", (e) => { e.preventDefault(); e.stopPropagation(); });
  // Tab with the card: from its eye into its first control; through its controls in order;
  // off the last one, on to whatever follows the eye in the page (the next window, then on
  // down the page), the card left open; Shift-Tab off the first one back to the eye. Nothing
  // loops: the card's controls aren't in the page's own order (untab, above).
  const FOCUSABLE = 'button, [href], input, select, textarea, [tabindex]';
  const controlsOf = (o) => [...o.el.querySelectorAll(FOCUSABLE)].filter((x) => x !== o.el && !x.disabled && x.getClientRects().length && getComputedStyle(x).visibility !== "hidden");
  function pageAfter(ref) {
    const all = [...document.querySelectorAll(FOCUSABLE)].filter((x) => x.tabIndex >= 0 && !x.disabled && !x.closest(".lc-card.d-card") && x.getClientRects().length && getComputedStyle(x).visibility !== "hidden");
    return all.find((x) => ref.compareDocumentPosition(x) & Node.DOCUMENT_POSITION_FOLLOWING && !ref.contains(x)) || null;
  }
  addEventListener("keydown", (e) => {
    if (e.key !== "Tab" || !isOpen()) return;
    const at = document.activeElement, o = ours;
    if (at === chip && !e.shiftKey) {
      const first = controlsOf(o)[0];
      e.preventDefault(); e.stopPropagation();
      o.returnFocus = chip;
      (first || o.el).focus({ preventScroll: true });
      return;
    }
    if (!o.el.contains(at)) return;
    e.preventDefault(); e.stopPropagation();
    const items = controlsOf(o), i = items.indexOf(at);
    if (e.shiftKey) {
      if (i > 0) { items[i - 1].focus({ preventScroll: true }); return; }
      const back = !chip.classList.contains("off") ? chip : backTo();
      if (back) back.focus({ preventScroll: true });
      return;
    }
    if (i < items.length - 1) { items[i + 1].focus({ preventScroll: true }); return; }
    // Off the end: what follows the eye (or the selection's window) in the page.
    const ref = !chip.classList.contains("off") ? chip : (sel && sel.line.win) || desk;
    const next = pageAfter(ref);
    if (next) next.focus(); else at.blur();
  }, true);
  // Where the focus goes back to from a card: the eye if it shows, else the selection's window.
  function backTo() {
    if (!chip.classList.contains("off")) return chip;
    const a = sel && sel.line.el.closest(CONTENT);
    return a && a.tabIndex >= 0 ? a : null;
  }
  // Pressed again, it puts its card away; a pinned card showing another selection, it takes
  // that card's place.
  chip.addEventListener("click", (e) => {
    if (inSeries(e)) { if (e.detail >= 3) tripleClick(e); return; }
    hideTip();
    if (e.detail && document.activeElement !== chip) chip.focus({ preventScroll: true });
    if ((isOpen() || pending) && !(held() && sel !== opened)) { closeCard(false, true); setPressed(false); }
    else lookUp();
  });

  // MARK: Keyboard. Each window's content takes the focus: the arrow keys move the selection a
  // word at a time (down and up, a line), Shift with them grows or shrinks it, Enter looks it
  // up. ⌃⌥L looks up from anywhere while the desk is on screen. Esc closes the card, even a
  // pinned one; with no card, it lets go of the selection.
  for (const w of wins) for (const area of w.querySelectorAll(CONTENT)) {
    if (!area.querySelector(".d-s")) continue;
    area.tabIndex = 0;
    area.setAttribute("role", "group");
    area.setAttribute("aria-label", `${(w.getAttribute("aria-label") || "Window").split(":")[0]}. Arrow keys select a word, Enter looks it up.`);
    area.addEventListener("keydown", (e) => onKey(e, w, area));
  }
  function tokensOf(w) {
    const out = [];
    for (const line of lines) {
      if (line.win !== w || !line.d || !shown(line.el)) continue;
      for (const t of line.d.tokens) { const s = wordAt(line, t.range[0]); if (s && !out.some((q) => q.line === line && q.a === s.a)) out.push({ line, ...s }); }
    }
    return out;
  }
  function onKey(e, w, area) {
    if (e.ctrlKey || e.metaKey || e.altKey) return;
    const k = e.key;
    if (k === "Enter") {
      if (!sel || sel.line.win !== w) return;
      e.preventDefault();
      if (isOpen()) closeCard(false, true); else keyLookUp();
      return;
    }
    if (!["ArrowRight", "ArrowLeft", "ArrowDown", "ArrowUp"].includes(k)) return;
    const toks = tokensOf(w);
    if (!toks.length) return;
    e.preventDefault();
    front(w);
    const cur = sel && sel.line.win === w ? sel : null;
    let next = null;
    const lineIdx = (l) => lines.indexOf(l);
    if (e.shiftKey && cur && (k === "ArrowRight" || k === "ArrowLeft")) {
      // Grow at the end (Right) or give back the last word (Left; with one word, grow at the start).
      const same = toks.filter((t) => t.line === cur.line);
      if (k === "ArrowRight") { const t = same.find((q) => q.a >= cur.b); if (t) next = snap(cur.line, cur.a, t.b); }
      else {
        const inner = same.filter((q) => q.a >= cur.a && q.b <= cur.b);
        if (inner.length > 1) next = snap(cur.line, cur.a, inner[inner.length - 2].b);
        else { const t = [...same].reverse().find((q) => q.b <= cur.a); if (t) next = snap(cur.line, t.a, cur.b); }
      }
      if (next) next = { line: cur.line, ...next };
    } else if (!cur) next = k === "ArrowRight" || k === "ArrowDown" ? toks[0] : toks[toks.length - 1];
    else if (k === "ArrowRight") next = toks.find((t) => lineIdx(t.line) > lineIdx(cur.line) || (t.line === cur.line && t.a >= cur.b));
    else if (k === "ArrowLeft") next = [...toks].reverse().find((t) => lineIdx(t.line) < lineIdx(cur.line) || (t.line === cur.line && t.b <= cur.a));
    else if (k === "ArrowDown") next = toks.find((t) => lineIdx(t.line) > lineIdx(cur.line));
    else if (k === "ArrowUp") { const prev = [...toks].reverse().find((t) => lineIdx(t.line) < lineIdx(cur.line)); next = prev && toks.find((t) => t.line === prev.line); }
    if (!next) return;
    select(next.line, next);
    // Into view inside its window.
    const r = next.line.chars[next.a].getBoundingClientRect(), ar = area.getBoundingClientRect();
    if (r.top < ar.top + 4) area.scrollTop -= ar.top + 4 - r.top + 24;
    else if (r.bottom > ar.bottom - 4) area.scrollTop += r.bottom - ar.bottom + 4 + 24;
    placeChip();
    live.textContent = `${selText(sel)} selected`;
  }
  addEventListener("keydown", (e) => {
    if (e.ctrlKey && e.altKey && (e.code === "KeyL" || e.key === "l" || e.key === "L") && sel && scene.getBoundingClientRect().bottom > 0) {
      e.preventDefault(); keyLookUp();
    }
  });
  // From the keyboard the selection may be off the screen (the page scrolled on, the window
  // left where it was): it comes into view first, so the card and the focus never open off it.
  function keyLookUp() {
    if (!sel) return null;
    const r = boxOf(sel), top = (bar ? bar.offsetHeight : 0) + 12;
    if (r.top < top || r.bottom > innerHeight - 12) {
      scrollTo(0, Math.max(0, Math.round(scrollY + r.top - Math.max(top, innerHeight * 0.3))));
      placeChip();
    }
    return lookUp();
  }
  // Ahead of card.js's own Esc (capture), so a pinned card goes too and the focus goes back.
  addEventListener("keydown", (e) => {
    if (e.key !== "Escape") return;
    if (ours && isOpen()) {
      const inCard = ours.el.contains(document.activeElement);
      let back = inCard ? ours.returnFocus : null;
      if (back && (!back.isConnected || back.closest(".lc-card"))) back = null;
      closeCard(false, true);
      if (inCard && !back) back = backTo();
      if (back && back.isConnected) back.focus({ preventScroll: true });
      e.stopPropagation();
    } else if (sel && (desk.contains(document.activeElement) || document.activeElement === document.body)) clearSel();
    else if (pending) { unwait(); setPressed(false); }
  }, true);

  // The page in a window scrolls under its selection: the eye and the card make way, the eye
  // comes back.
  for (const w of wins) for (const area of w.querySelectorAll(CONTENT)) {
    let t = 0;
    area.addEventListener("scroll", () => {
      if (isOpen() && !ours.wasMoved && opened && opened.line.win === w) closeCard(true);
      if (sel && sel.line.win === w) chipOff();
      clearTimeout(t);
      t = setTimeout(placeChip, 140);
    }, { passive: true });
  }

  // The article's date is today's.
  for (const by of desk.querySelectorAll(".d-date")) { const t = new Date(); by.textContent = `${t.getFullYear()}-${String(t.getMonth() + 1).padStart(2, "0")}-${String(t.getDate()).padStart(2, "0")}`; }

  // The browser's voices can come after the first card: that card is opened again in place
  // once they do, so it has Listen as every later card has.
  function listenLater() {
    const ss = window.speechSynthesis;
    if (!ss || !ours || ours.el.querySelector(".lc-listen")) return;
    const card = ours;
    const again = () => {
      ss.removeEventListener("voiceschanged", again);
      if (ours !== card || !card.el.isConnected || Card().pinned || card.wasMoved || card.el.contains(document.activeElement)) return;
      if (!ss.getVoices().some((v) => /^zh[-_](CN|Hans)/i.test(v.lang) || v.lang === "zh")) return;
      lookUp({ inPlace: true });
    };
    ss.addEventListener("voiceschanged", again);
  }

  // MARK: Layout: the windows' places are CSS; "Try it here." sits by its measured height.
  function measure() {
    if (tryEl) scene.style.setProperty("--try-h", tryEl.offsetHeight + "px");
    // The chat's height (it's sized to its messages), for the stage's height.
    const chat = stage.querySelector(".d-msgs");
    if (chat && chat.offsetHeight) scene.style.setProperty("--m-hh", chat.offsetHeight + "px");
  }
  function layout() {
    measure();
    reclamp();
    placeChip();
    kickPick();
  }

  // MARK: The opening: after a beat (none when still), 成龙 is selected, its eye shows, and its
  // card opens, whole. If the page opened scrolled away (a link to #install, a reload lower
  // down), or a glide is running, it waits until 成龙 is in view and the page is at rest.
  let introState = "waiting", introT = 0;
  const leadInView = () => { if (!lead || !shown(lead.el)) return false; const r = lead.el.getBoundingClientRect(); return r.top > 60 && r.bottom < innerHeight * 0.88; };
  // A link to a section lower down (#install, #features): the page lands there a moment after
  // load. The opening waits for that, or it would open and be put away by the jump.
  let landed = !location.hash || location.hash === "#top";
  if (!landed && scrollY > 0) landed = true;
  if (!landed) {
    addEventListener("scroll", () => { landed = true; }, { once: true, passive: true });
    setTimeout(() => { landed = true; if (fontsIn) intro(); }, 1500);
  }
  function intro() {
    if (introState !== "waiting" || !lead || !OPENR || !landed) return;
    // A window still sliding home (Play it again): the card would open where 成龙 was passing.
    if (root.classList.contains("gliding") || desk.querySelector(".d-homing") || !leadInView() || sel) return;
    introState = "running";
    select(lead, { ...OPENR, word: true });
    introT = setTimeout(() => { introState = "room"; roomy(); }, still ? 0 : 420);
  }
  // The card opens only with room under 成龙 for it (as card.js measures): one opened upward
  // would cover the headline. Short of room (a phone's first screen) the eye shows and the card
  // waits, while 成龙 stays selected, until a scroll gives it the room.
  function roomy() {
    if (introState !== "room") return;
    const want = sel && sel.line === lead && sel.a === OPENR.a && sel.b === OPENR.b;
    if (!want || ours) { introState = "done"; return; }
    if (root.classList.contains("gliding") || !leadInView()) return;
    const a = anchorOf(sel), room = Math.min(innerHeight, a.maxBottom + 8) - a.bottom - 16;
    if (room < 260 && !Card().fitsBeside(a)) return;
    introState = "done";
    if (lookUp()) listenLater();
  }
  let idleT = 0;
  addEventListener("scroll", () => {
    clearTimeout(idleT);
    idleT = setTimeout(() => { if (introState === "waiting" && fontsIn) intro(); else roomy(); }, 160);
  }, { passive: true });
  // Play it again: the desk as it was, the windows home, and the opening again.
  function replay() {
    clearTimeout(introT);
    closeCard(true, true);
    clearSel();
    home(true);
    introState = "waiting";
    intro();
    // A window far from home is still gliding back, 成龙 maybe out of view: once more after.
    for (const t of [520, 900]) setTimeout(() => { if (introState === "waiting") intro(); else roomy(); }, t);
  }
  const replayBtn = document.querySelector(".replay");
  if (replayBtn) replayBtn.addEventListener("click", () => replay());

  // A pinned card's spot for opening again after a resize: where it stands, or the spot it was
  // pinned at if it was only kept on a smaller screen since (not moved).
  function spotOf(o, r) {
    if (!r) return null;
    if (o.spot0 && o.placedAt && Math.abs(r.left - o.placedAt.left) < 1 && Math.abs(r.top - o.placedAt.top) < 1) return o.spot0;
    return r;
  }
  // MARK: Resize. Only a real change of size counts: a phone's toolbar changes the height as the
  // page scrolls, and that moves nothing (its card stays: keepOnHeightResize). card.js puts the
  // card away on a real one; it opens again here, for the new size.
  let lastW = root.clientWidth, lastH = innerHeight, rt = 0;
  addEventListener("resize", () => {
    const w = root.clientWidth, h = innerHeight;
    const real = w !== lastW || (h !== lastH && !coarse.matches);
    lastW = w; lastH = h;
    if (!real) return;
    // A pinned card goes back to the spot it was pinned at (kept on the screen by card.js),
    // unless it was moved since it opened again.
    if (isOpen()) {
      cardAtResize = { at: held() ? spotOf(ours, ours.el.getBoundingClientRect()) : null };
      closeCard(true, true);
    }
    clearTimeout(rt);
    rt = setTimeout(() => {
      layout();
      const again = cardAtResize;
      cardAtResize = null;
      // A pinned card opens again where it stood (kept on the screen).
      if (again && sel && !isOpen()) {
        lookUp({ at: again.at });
        placeChip();
        const o = ours;
        if (o && again.at) { o.spot0 = { left: again.at.left, top: again.at.top, height: again.at.height, width: again.at.width }; requestAnimationFrame(() => { if (ours === o) o.placedAt = o.el.getBoundingClientRect(); }); }
      }
    }, 120);
  });

  // MARK: Start
  let fontsIn = false;
  measure();
  unblock();
  (document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve()).then(() => {
    fontsIn = true;
    layout();
    // A beat with the page alone, then the eye arrives.
    setTimeout(intro, still ? 0 : 900);
  });

  // For wall.js and tests.
  const api = {
    lines, snap, wordAt, still,
    get lead() { return lead; },
    get open() { return isOpen() ? (ours.kind === "phrase" ? "phrase" : "word") : false; },
    get card() { return isOpen() ? ours : null; },
    get sel() { return sel && { text: sel.line.text, a: sel.a, b: sel.b, word: sel.word, app: sel.line.win && sel.line.win.dataset.app }; },
    get key() { return keyWin && keyWin.dataset.app; },
    get introState() { return introState; },
    select(text, a, b) { const l = lines.find((x) => x.text === text); const s = l && snap(l, a, b); select(s ? l : null, s); return !!s; },
    selectLead() { if (lead && OPENR) select(lead, { ...OPENR, word: true }); return !!sel; },
    selectAt(line, a, b, word) { select(line, { a, b, word }); return lookUp(); },
    clear: clearSel,
    lookUp: (opts) => lookUp(opts),
    closeCard(force) { closeCard(false, force !== false); },
    layout,
    home,
    replay,
    wall: null,
    _box: (s) => boxOf(s),
  };
  window.LongyanDesk = api;
})();
