// The desk: two apps on black, one card. Safari and Messages at true size (1 px = 1 pt) on
// the site's grid: the words start on the nav's brand, Safari ends on the nav's Download pill.
// The opening plays once (about 3 s): a pointer comes in over Safari, selects 成龙, clicks the
// eye, and the card rests there with its picked meaning marked, for the visitor to go on.
// ?still, reduced motion and automated browsers (unless ?play) open on that rest state.
// Then it's a Mac: click, drag, double-click any Chinese in
// either window, the eye comes up, the eye (or ⌃⌥L) opens the card; a click brings a window
// forward; title bars move windows. Under 1000 px: the words, then Safari alone, and only the
// 成龙 beat, without a pointer.
//
// Data: desk-open.js holds every line's selection table and the opening's two cards (cut from
// desk-data.js); desk-data.js (the full file, made by scripts/desk-data.py) loads async at the
// end of the page.
(function () {
  "use strict";
  // The page's render-blocking <link rel=expect> holds the first paint until this script runs;
  // it goes now, and the screen is built before this script returns, so nothing paints first.
  document.querySelectorAll('link[rel="expect"]').forEach((l) => l.remove());
  // The phone's button label, worded as try.js words it, but set before the first paint so it
  // never changes in front of the visitor.
  {
    const l = document.querySelector(".d-hero .d-dl .for-phone"), share = { title: "Longyan Reader", url: "https://longyan.app/#install" };
    if (l) l.textContent = `${navigator.share && (!navigator.canShare || navigator.canShare(share)) ? "Send to" : "Copy link for"} your computer`;
  }
  const Card = () => window.LongyanCard;
  const OPEN = window.LONGYAN_DESK_OPEN || {};
  // desk-open.js has every line's selection table and the opening's two cards; the rest comes
  // with desk-data.js. A lookup made before that lands opens when it does (onData).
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
  const root = document.documentElement;
  const hero = document.querySelector(".d-hero");
  const mac = hero.querySelector(".d-mac");
  const chip = mac.querySelector(".d-chip");
  const tip = mac.querySelector(".d-tip");
  const live = mac.querySelector(".d-sr");
  const copy = mac.querySelector(".d-copy");
  const cursor = mac.querySelector(".d-cursor");
  const safari = mac.querySelector(".d-safari");
  const msgs = mac.querySelector(".d-msgs");
  const page = safari.querySelector(".d-page");
  const wins = [safari, msgs];
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const still = /[?&]still/.test(location.search) || (navigator.webdriver && !/[?&]play/.test(location.search));
  const FADE = "cubic-bezier(.44,0,.56,1)";

  // MARK: Grid and layout
  let phone = null, LW = 0, LH = 0, GL = 188, GR = 1252;
  const placed = new Set();       // windows the visitor has moved keep their place
  function grid() {
    const hr = mac.getBoundingClientRect();
    const b = document.querySelector(".bar .brand"), d = document.querySelector(".bar .bar-download");
    GL = b ? Math.round(b.getBoundingClientRect().left - hr.left) : 28;
    GR = d ? Math.round(d.getBoundingClientRect().right - hr.left) : LW - 28;
  }
  function fit() {
    const vw = root.clientWidth;
    const was = phone;
    phone = vw < 1000;
    mac.classList.toggle("d-phone", phone);
    hero.classList.toggle("d-phone-hero", phone);
    if (phone !== was) {
      for (const w of wins) for (const k of ["left", "top", "width", "height", "zIndex"]) w.style[k] = "";
      copy.style.left = ""; copy.style.top = "";
      placed.clear();
    }
    // A short phone, judged by the height when the page loads or the width changes, never as
    // the toolbar hides on scroll (a media query on the height would flip mid-scroll).
    if (phone && (phone !== was || vw !== LW)) mac.classList.toggle("d-short", innerHeight <= 700);
    LW = vw;
    grid();
    if (phone) {
      mac.style.setProperty("--gl", GL + "px");
      mac.style.setProperty("--gr", Math.max(16, LW - GR) + "px");
      LH = mac.offsetHeight;
      return;
    }
    LH = hero.offsetHeight;
    layout();
  }
  // Drawn for 1440 x 900; on a taller screen the whole group moves down by half the extra. On
  // a shorter one (a laptop's browser window) it closes up, so Messages and its last line stay
  // on the first screen: by 660 pt the copy and Safari sit 32 and 24 pt higher, Messages ends
  // 24 pt from the bottom and may be as short as 210 pt (its oldest message goes under the bar).
  function layout() {
    const dy = Math.round(Math.max(0, Math.min(90, (LH - 900) / 2)));
    const k = Math.max(0, Math.min(1, (860 - LH) / 200));
    copy.style.left = GL + "px";
    copy.style.top = Math.round(128 - 32 * k) + dy + "px";
    const C = GR - GL;
    // At least 552: the rest card and its tip then fit inside Safari (at 1024 the tip used to
    // hang over Safari's right edge).
    const sw = Math.round(Math.min(592, Math.max(552, C - 472)));
    safari.classList.toggle("slim", sw < 560);
    if (!placed.has(safari)) {
      safari.style.width = sw + "px";
      // Under 640 pt (the hero's least height is taller than the screen) it ends 12 pt above
      // the screen's edge, not on it.
      const st = Math.round(96 - 24 * k) + dy;
      safari.style.height = Math.min(540, Math.max(420, innerHeight - st - 12)) + "px";
      safari.style.left = GR - sw + "px";
      safari.style.top = st + "px";
    }
    if (!placed.has(msgs)) {
      // On the copy's edge, under the words; its top right corner tucked 48 pt under Safari.
      const left = GL, w = Math.min(520, GR - sw - GL + 48);
      const bottom = Math.round(Math.min(792 + dy, LH - 40 + 16 * k, Math.max(innerHeight, 560) - 24));
      const copyBottom = copy.offsetTop + copy.offsetHeight;
      const h = Math.round(Math.max(250 - 40 * k, Math.min(320, bottom - (copyBottom + 44 - 12 * k))));
      msgs.style.left = left + "px"; msgs.style.width = w + "px";
      msgs.style.height = h + "px"; msgs.style.top = bottom - h + "px";
      // No message shows cut in half under the title bar: Messages grows to show it whole if
      // the copy leaves room, else it shrinks to leave it out.
      const feed = msgs.querySelector(".d-feed"), ft = feed.getBoundingClientRect().top;
      for (const it of feed.children) it.classList.remove("d-gone");
      for (const it of feed.children) {
        const r = it.getBoundingClientRect();
        if (!(r.top < ft - 1 && r.bottom > ft + 1)) continue;
        const grow = Math.ceil(ft - r.top + 6);
        const h2 = bottom - h - grow >= copyBottom + 20 ? h + grow : h - Math.ceil(r.bottom - ft);
        msgs.style.height = h2 + "px"; msgs.style.top = bottom - h2 + "px";
        break;
      }
      // Without 阿杰's question, "Yes! What's the plan?" answers nothing: the two go together,
      // and the window closes up over 大林's line.
      const [ask, reply, last] = feed.children;
      if (ask && reply && last && ask.getBoundingClientRect().top < feed.getBoundingClientRect().top - 1) {
        ask.classList.add("d-gone"); reply.classList.add("d-gone");
        const h3 = Math.round(msgs.offsetHeight - (last.getBoundingClientRect().top - feed.getBoundingClientRect().top) + 20);
        msgs.style.height = h3 + "px"; msgs.style.top = bottom - h3 + "px";
      }
      // On a short screen (600 pt and under) it starts 16 pt under the copy, as a moved window
      // does, and may end 12 pt over the screen's edge; short of room for its last message,
      // the compose row goes.
      msgs.classList.remove("d-nocompose");
      const roof = Math.ceil(copyBlock().bottom);
      if (msgs.offsetTop < roof) {
        const low = Math.max(msgs.offsetTop + msgs.offsetHeight, viewH() - 12), last = feed.lastElementChild;
        msgs.style.top = roof + "px"; msgs.style.height = low - roof + "px";
        if (last && last.getBoundingClientRect().top < feed.getBoundingClientRect().top - 0.5) msgs.classList.add("d-nocompose");
      }
      // The outgoing bubbles end clear of the corner Safari covers.
      msgs.style.setProperty("--feed-r", Math.max(18, left + w - (GR - sw) + 18) + "px");
    }
    for (const w of placed) { const p = clampWin(w, w.offsetLeft, w.offsetTop); w.style.left = p.x + "px"; w.style.top = p.y + "px"; }
  }
  // The first screen's height: the hero may be taller than the window (its min-height).
  const viewH = () => Math.min(LH, innerHeight);
  // The site's words and buttons, 16 pt out.
  function keepOut() {
    const out = [], g = document.createRange(), pad = 16;
    for (const el of copy.querySelectorAll("h1, .d-lead, .d-fine")) { g.selectNodeContents(el); for (const r of g.getClientRects()) if (r.width) out.push(toPt(r)); }
    for (const el of copy.querySelectorAll(".d-actions > *")) out.push(toPt(el.getBoundingClientRect()));
    return out.map((r) => ({ left: r.left - pad, right: r.right + pad, top: r.top - pad, bottom: r.bottom + pad }));
  }
  // The copy as one block: the box round the headline, the words, the buttons and the Free
  // line, 16 pt out. Messages starts under it on a short screen.
  function copyBlock() {
    const ko = keepOut();
    return { left: Math.min(...ko.map((r) => r.left)), right: Math.max(...ko.map((r) => r.right)), top: Math.min(...ko.map((r) => r.top)), bottom: Math.max(...ko.map((r) => r.bottom)) };
  }
  // A dragged window may go over the copy (it sits under the windows); only the screen's
  // edges hold it.
  function winKeepOut() { return []; }
  function winBounds(w) {
    const ww = w.offsetWidth, wh = w.offsetHeight;
    return { x0: 12, x1: Math.max(12, LW - 12 - ww), y0: 56, y1: Math.max(56, viewH() - 12 - wh) };
  }
  function winFree(w, x, y, ko) {
    const ww = w.offsetWidth, wh = w.offsetHeight;
    return !ko.some((r) => x < r.right - 1 && x + ww > r.left + 1 && y < r.bottom - 1 && y + wh > r.top + 1);
  }
  // From where it is (`from`, a free spot) toward (x, y).
  function clampWin(w, x, y, from) {
    const B = winBounds(w), ko = winKeepOut();
    const cl = (x, y) => ({ x: Math.round(Math.max(B.x0, Math.min(B.x1, x))), y: Math.round(Math.max(B.y0, Math.min(B.y1, y))) });
    const t = cl(x, y);
    if (winFree(w, t.x, t.y, ko)) return t;
    if (from && winFree(w, from.x, from.y, ko)) {
      // As far along each axis as it goes free, in either order; the nearest to (x, y) wins.
      const reach = (a, b, fx) => {
        let lo = 0, hi = 1;
        const at = (k) => (fx ? { x: a.x + (b.x - a.x) * k, y: a.y } : { x: a.x, y: a.y + (b.y - a.y) * k });
        if (winFree(w, at(1).x, at(1).y, ko)) return at(1);
        for (let i = 0; i < 12; i++) { const m = (lo + hi) / 2, q = at(m); if (winFree(w, q.x, q.y, ko)) lo = m; else hi = m; }
        const q = at(lo);
        return { x: a.x + Math.trunc(q.x - a.x), y: a.y + Math.trunc(q.y - a.y) };
      };
      const f = cl(from.x, from.y);
      const a = reach(f, { x: t.x, y: f.y }, true), a2 = reach(a, { x: a.x, y: t.y }, false);
      const b = reach(f, { x: f.x, y: t.y }, false), b2 = reach(b, { x: t.x, y: b.y }, true);
      const d = (q) => Math.hypot(q.x - t.x, q.y - t.y);
      return d(a2) <= d(b2) ? a2 : b2;
    }
    // Nowhere to come from (the screen changed size): the nearest free spot right of the
    // words or under them, else where it was.
    const cands = [t];
    for (const r of ko) cands.push(cl(r.right, t.y), cl(t.x, r.bottom), cl(r.right, r.bottom));
    for (const r of ko) for (const r2 of ko) cands.push(cl(r.right, r2.bottom), cl(Math.max(r.right, r2.right), t.y));
    const ok = cands.filter((q) => winFree(w, q.x, q.y, ko)).sort((p, q) => Math.hypot(p.x - t.x, p.y - t.y) - Math.hypot(q.x - t.x, q.y - t.y));
    return ok[0] || t;
  }

  // MARK: Lines of characters
  const lines = [];
  mac.querySelectorAll(".d-s").forEach((el) => {
    const text = el.textContent;
    el.replaceChildren(...[...text].map((ch) => { const c = document.createElement("span"); c.className = "d-c"; c.textContent = ch; return c; }));
    const hostEl = el.closest("p, h2, li, nav, .d-find, .d-nk, .d-room-title") || el.parentElement;
    hostEl.classList.add("d-hlhost");
    const line = { el, text, hostEl, hl: [], chars: [...el.children], win: el.closest(".d-win"), get d() { return dataFor(text); } };
    el._line = line;
    lines.push(line);
  });

  const toPt = (r) => { const s = mac.getBoundingClientRect(); return { left: r.left - s.left, right: r.right - s.left, top: r.top - s.top, bottom: r.bottom - s.top }; };
  const ptOf = (e) => { const s = mac.getBoundingClientRect(); return { x: e.clientX - s.left, y: e.clientY - s.top }; };
  const winBox = (w) => ({ left: w.offsetLeft, top: w.offsetTop, right: w.offsetLeft + w.offsetWidth, bottom: w.offsetTop + w.offsetHeight });

  // MARK: Selection. Each window keeps its own; the key window's is live, the other's grey.
  const sels = new Map();  // win -> { line, a, b, word }
  let keyWin = safari;
  let raw = null;          // a drag in progress: { line, a, b }
  const curSel = () => (keyWin ? sels.get(keyWin) || null : null);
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
  // One flat box per row, about the glyphs' height, centred on the line.
  function drawHl(line, a, b) {
    const rows = b > a ? rowsOf(line, a, b) : [];
    while (line.hl.length > rows.length) line.hl.pop().remove();
    while (line.hl.length < rows.length) { const h = document.createElement("i"); h.className = "d-hl"; h.setAttribute("aria-hidden", "true"); line.hostEl.prepend(h); line.hl.push(h); }
    if (!rows.length) return line.hl;
    const hr = line.hostEl.getBoundingClientRect(), bl = line.hostEl.clientLeft, bt = line.hostEl.clientTop;
    const fs = parseFloat(getComputedStyle(line.el).fontSize), gh = Math.round(fs * 1.2);
    rows.forEach((r, i) => {
      const h = line.hl[i];
      h.style.left = r.left - hr.left - bl - fs * 0.02 + "px";
      h.style.top = Math.round(r.top - hr.top - bt + (r.bottom - r.top - gh) / 2) + "px";
      h.style.height = gh + "px";
      h.style.width = r.right - r.left + fs * 0.04 + "px";
    });
    return line.hl;
  }
  function paint() {
    for (const l of lines) {
      const s = raw && raw.line.win === l.win ? raw : sels.get(l.win);
      if (s && s.line === l) drawHl(l, s.a, s.b);
      else if (l.hl.length) drawHl(l, 0, 0);
    }
  }
  function charRects(line, a, b) { return line.chars.slice(a, b).map((c) => toPt(c.getBoundingClientRect())); }
  function boxOf(s) {
    const rs = charRects(s.line, s.a, s.b), last = rs[rs.length - 1];
    const row = (r) => Math.abs(r.top - last.top) < 4;
    return {
      left: Math.min(...rs.map((r) => r.left)), right: Math.max(...rs.map((r) => r.right)),
      top: Math.min(...rs.map((r) => r.top)), bottom: Math.max(...rs.map((r) => r.bottom)), last,
      rows: rs.some((r) => !row(r)) ? 2 : 1, lastRowLeft: Math.min(...rs.filter(row).map((r) => r.left)),
      firstLeft: rs[0].left, host: s.line.hostEl,
    };
  }
  const hits = (a, b) => a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom;
  // The eye: above and after the end of the selection; where that spot has text or the
  // window's chrome, or the selection runs over two rows, just under the end instead.
  let chipBelow = false;
  function chipSpot(s) {
    const box = boxOf(s), r = box.last;
    const at = (cx, cy) => ({ left: cx - 12, right: cx + 12, top: cy - 12, bottom: cy + 12 });
    const win = s.line.win;
    const content = toPt((win === safari ? page : win.querySelector(".d-feed")).getBoundingClientRect());
    const rects = [];
    for (const l of lines) if (l.win === win) l.chars.forEach((c, i) => { if (!(l === s.line && i >= s.a && i < s.b)) rects.push(toPt(c.getBoundingClientRect())); });
    // Text that isn't selectable (the byline's date and time) counts too.
    // A name over a bubble too, with room round it: the eye doesn't touch it.
    win.querySelectorAll(".d-by, .d-nk").forEach((t) => {
      const g = document.createRange(), n = t.classList.contains("d-nk") ? 9 : 0;
      g.selectNodeContents(t);
      for (const r0 of g.getClientRects()) { const r = toPt(r0); rects.push({ left: r.left - n, right: r.right + n, top: r.top - n, bottom: r.bottom + n }); }
    });
    // A line on a box of its own colour (a bubble, the summary): the eye doesn't sit across
    // the box's edge.
    const hb = getComputedStyle(s.line.hostEl).backgroundColor;
    const boxed = hb && hb !== "transparent" && !/rgba\(.*,\s*0\)$/.test(hb) ? toPt(s.line.hostEl.getBoundingClientRect()) : null;
    const cost = (sp) => {
      if (sp.top < content.top + 4 || sp.right > content.right - 2 || sp.bottom > content.bottom - 2) return 1e6;
      if (boxed && sp.left < boxed.right && sp.right > boxed.left && ((sp.top < boxed.top && sp.bottom > boxed.top) || (sp.top < boxed.bottom && sp.bottom > boxed.bottom))) return 5e5;
      const k = { left: sp.left + 3, right: sp.right - 3, top: sp.top + 3, bottom: sp.bottom - 3 };
      let n = 0;
      for (const c of rects) if (hits(k, c)) n += (Math.min(k.right, c.right) - Math.max(k.left, c.left)) * (Math.min(k.bottom, c.bottom) - Math.max(k.top, c.top));
      return n;
    };
    const tries = [];
    if (box.rows === 1) tries.push([at(r.right + 10, r.top - 6), false], [at(r.right + 10, r.top - 2), false]);
    // Over a boxed line, halfway between the box and the ink of the line above (a glyph's ink
    // ends about a fifth of its box over the box's bottom), if that leaves room each side.
    // A little further along if that clears a name over the bubble.
    if (boxed && box.rows === 1) for (const ex of [r.right + 10, r.right + 20, r.right + 30]) {
      const up = rects.filter((c) => c.right > ex - 12 && c.left < ex + 12 && c.bottom <= boxed.top + 1 && c.bottom > boxed.top - 60);
      const ink = up.length ? Math.max(...up.map((c) => c.bottom - 0.2 * (c.bottom - c.top))) : -Infinity;
      if (boxed.top - ink >= 32) tries.push([at(ex, Math.round((ink + boxed.top) / 2 * 2) / 2), false]);
      tries.push([at(ex, boxed.top - 13), false]);
    }
    tries.push([at(r.right + 10, r.bottom + 6), true], [at(r.right + 10, r.bottom + 16), true]);
    let best = null, bc = Infinity;
    for (const [sp, below] of tries) { const c = cost(sp); if (c < bc - 1) { best = [sp, below]; bc = c; } if (c === 0) break; }
    return { x: (best[0].left + best[0].right) / 2, y: (best[0].top + best[0].bottom) / 2, below: best[1] };
  }
  function placeChip() {
    const s = curSel();
    if (!s) { chipOff(); return; }
    const p = chipSpot(s);
    chipBelow = p.below;
    chip.style.left = p.x + "px";
    chip.style.top = p.y + "px";
    // A window over the selection hides the eye with it.
    const c = s.line.chars[s.b - 1].getBoundingClientRect();
    const hit = document.elementFromPoint((c.left + c.right) / 2, (c.top + c.bottom) / 2);
    if (hit && !s.line.el.contains(hit) && !hit.closest(".d-hl, .d-hlhost")) { chipOff(); return; }
    chip.classList.remove("off");
    chip.tabIndex = 0;
    chip.removeAttribute("aria-hidden");
    chip.setAttribute("aria-label", `Look up ${s.line.text.slice(s.a, s.b)} (Control-Option-L)`);
  }
  function chipOff() {
    chip.classList.add("off");
    chip.classList.remove("down");
    chip.tabIndex = -1;
    chip.setAttribute("aria-hidden", "true");
    if (document.activeElement === chip) chip.blur();
    hideTip();
  }
  function select(line, a, b, word) {
    sels.set(line.win, { line, a, b, word });
    raw = null;
    paint();
    unwait();
    chip.classList.remove("pressed");
    placeChip();
  }
  function clearSel(win) { sels.delete(win); raw = null; paint(); chipOff(); }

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

  // MARK: The card
  // The hero's cards are card.js's own floating card, opened as the demo further down opens
  // it: the hero only gives it the selection's rect. Its size, Show All, scrolling, pin,
  // moving, resizing and closing (a click elsewhere, Esc) are card.js's, as in the app.
  let ours = null;          // the card the hero opened, while it shows
  let cardAtResize = false; // it was open when the window last changed size
  let opened = null;        // the selection it shows
  const isOpen = () => !!(ours && Card() && Card().open === ours);
  const held = () => isOpen() && Card().pinned;
  // `force`: Esc, a reset. Otherwise a pinned card stays.
  function closeCard(quick, force) {
    if (!force && held()) return;
    unwait();
    if (isOpen()) Card().close(!!quick, true, true);
    chip.classList.remove("pressed");
  }
  // Every character either window shows, where it shows (pt): the lines and the byline. One
  // under the other window, or scrolled out of its own, isn't there.
  function textRects() {
    const out = [], g = document.createRange();
    const top = keyWin === msgs ? msgs : safari, low = top === msgs ? safari : msgs, tb = winBox(top);
    const clip = { [safari.dataset.app]: toPt(page.getBoundingClientRect()), [msgs.dataset.app]: toPt(msgs.querySelector(".d-feed").getBoundingClientRect()) };
    const add = (r, win) => {
      const c = clip[win.dataset.app], x = (r.left + r.right) / 2, y = (r.top + r.bottom) / 2;
      if (r.right - r.left < 0.5 || y < c.top || y > c.bottom) return;
      // Under the other window only if all of it is: one across its edge still shows.
      if (win === low && r.left >= tb.left - 0.5 && r.right <= tb.right + 0.5 && y > tb.top && y < tb.bottom) return;
      out.push(r);
    };
    lines.forEach((l, k) => { for (const c of l.chars) { const r = toPt(c.getBoundingClientRect()); r.line = k; add(r, l.win); } });
    // Text that isn't selectable counts too: the byline, the logo, the rail's numbers, the
    // names, the English reply.
    mac.querySelectorAll(".d-by, .d-logo, .d-rail li > i, .d-nk, .d-out .d-bub").forEach((el, k) => {
      const win = el.closest(".d-win");
      const wk = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
      for (let n = wk.nextNode(); n; n = wk.nextNode()) for (let i = 0; i < n.length; i++) if (n.data[i].trim()) { g.setStart(n, i); g.setEnd(n, i + 1); const r = toPt(g.getBoundingClientRect()); r.line = -1 - k; add(r, win); }
    });
    out.push(...chromeRects());
    return out;
  }
  // The windows' own words and marks: the address, the title, "iMessage", the buttons.
  function chromeRects() {
    const out = [], g = document.createRange();
    const top = keyWin === msgs ? msgs : safari, low = top === msgs ? safari : msgs, tb = winBox(top);
    mac.querySelectorAll(".d-cap-addr, .d-room-title, .d-field > span, .d-nav-btns > svg, .d-tl, .d-plus, .d-mic").forEach((el, k) => {
      const win = el.closest(".d-win"), wb = winBox(win);
      const put = (r) => {
        const x = (r.left + r.right) / 2, y = (r.top + r.bottom) / 2;
        if (r.right - r.left < 0.5 || y < wb.top || y > wb.bottom) return;
        if (win === low && x > tb.left && x < tb.right && y > tb.top && y < tb.bottom) return;
        r.line = -100 - k;
        out.push(r);
      };
      if (el.matches("svg, .d-tl, .d-plus, .d-fav")) { put(toPt(el.getBoundingClientRect())); return; }
      const wk = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
      for (let n = wk.nextNode(); n; n = wk.nextNode()) for (let i = 0; i < n.length; i++) if (n.data[i].trim()) {
        g.setStart(n, i); g.setEnd(n, i + 1);
        // The favicon's letter is a tile: the tile counts.
        put(toPt((n.parentElement.classList.contains("d-fav") ? n.parentElement : g).getBoundingClientRect()));
      }
    });
    return out;
  }

  let pending = null;       // a lookup waiting for desk-data.js
  let waitT = 0, dataFailed = false;
  function unwait() {
    pending = null;
    clearTimeout(waitT);
    chip.classList.remove("waiting");
    chip.removeAttribute("aria-busy");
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
    if (pending) { unwait(); chip.classList.remove("pressed"); say("Couldn’t load this word."); }
  });
  // A word that can't open says so, in the system tooltip by the eye, and it fades. It never
  // covers the selection: over the eye when the eye is over the line, under it when under.
  const TIP_HTML = tip.innerHTML;
  let sayT = 0;
  function say(text) {
    live.textContent = text;
    clearTimeout(tipT); clearTimeout(sayT);
    if (chip.classList.contains("off")) return;
    tip.textContent = text;
    tip.classList.add("d-say");
    // Beside the eye, on its own row (the gap between the lines), if that's clear of every
    // character; else the clear spot nearest the eye: over or under it, left of it, over or
    // under the line, then out on the window's margin or the black. Never on the selection or
    // the eye. Only where nothing near is clear, the one that covers the least.
    const cx = parseFloat(chip.style.left), cy = parseFloat(chip.style.top), tw = tip.offsetWidth, th = tip.offsetHeight;
    const sel = curSel(), mine = sel ? sel.line.chars.slice(sel.a, sel.b).map((c) => toPt(c.getBoundingClientRect())) : [];
    const T = textRects();
    const g = document.createRange();
    for (const el of copy.querySelectorAll("h1, .d-lead, .d-fine")) { g.selectNodeContents(el); for (const r of g.getClientRects()) if (r.width) T.push(toPt(r)); }
    for (const el of copy.querySelectorAll(".d-actions > *")) if (el.getClientRects().length) T.push(toPt(el.getBoundingClientRect()));
    const bar = document.querySelector(".bar"), y0 = Math.max(4, bar ? toPt(bar.getBoundingClientRect()).bottom + 4 : 4);
    const y1 = (phone ? innerHeight - mac.getBoundingClientRect().top : viewH()) - 6 - th;
    const ov = (b, r) => Math.max(0, Math.min(b.right, r.right) - Math.max(b.left, r.left)) * Math.max(0, Math.min(b.bottom, r.bottom) - Math.max(b.top, r.top));
    const eye = { left: cx - 14, right: cx + 14, top: cy - 14, bottom: cy + 14 };
    const cost = (q) => {
      if (q.x < 8 || q.x + tw > LW - 8 || q.y < y0 || q.y > y1) return Infinity;
      const b = { left: q.x, right: q.x + tw, top: q.y, bottom: q.y + th };
      if (ov(b, eye) > 0 || mine.some((r) => ov(b, r) > 0)) return Infinity;
      return T.reduce((n, r) => n + ov({ left: b.left - 2, right: b.right + 2, top: b.top - 2, bottom: b.bottom + 2 }, r), 0);
    };
    const box = sel ? boxOf(sel) : null;
    const tries = [{ x: cx + 18, y: cy - th / 2 }, { x: cx - 18 - tw, y: cy - th / 2 }];
    for (const x of [cx - 12, cx - tw / 2, cx + 12 - tw]) tries.push({ x, y: cy - 18 - th }, { x, y: cy + 18 });
    if (box) for (const x of [box.last.right - tw, box.firstLeft, cx - tw / 2]) tries.push({ x, y: box.top - 6 - th }, { x, y: box.bottom + 6 });
    if (box) tries.push({ x: box.firstLeft - 10 - tw, y: (box.last.top + box.last.bottom) / 2 - th / 2 });
    const first = tries.map((q) => ({ x: Math.round(q.x), y: Math.round(q.y) })).find((q) => cost(q) === 0);
    let at = first;
    if (!at) {
      // Nearby, nearest first.
      let best = null, bd = Infinity;
      for (let dy = -160; dy <= 160; dy += 4) for (let dx = -220 - tw; dx <= 220; dx += 4) {
        const q = { x: Math.round(cx + dx), y: Math.round(cy + dy) };
        const d = Math.hypot(q.x + tw / 2 - cx, q.y + th / 2 - cy);
        if (d >= bd || cost(q) !== 0) continue;
        best = q; bd = d;
      }
      at = best;
    }
    if (!at) {
      const all = tries.map((q) => ({ x: Math.round(Math.max(8, Math.min(q.x, LW - 8 - tw))), y: Math.round(q.y) }));
      at = all.reduce((a, q) => (cost(q) < cost(a) - 1 ? q : a));
    }
    tip.style.left = at.x + "px";
    tip.style.top = at.y + "px";
    tip.classList.add("on");
    sayT = setTimeout(() => tip.classList.remove("on"), 2600);
  }
  // A word's readings as a proper noun (土 as Tǔ, the Tu people) or a brand (老板 as Robam) are
  // noise for a learner here: the hero's cards leave them out, at every size, unless one is the
  // pick or the word has nothing else. The pick and the grammar list are renumbered to match,
  // so Show All counts only what it shows. A sense marked keep (成龙's Jackie Chan, the wrong
  // meaning the opening card shows on purpose) stays.
  const properNoun = (s) => !s.keep && /^[A-ZĀÁǍÀĒÉĚÈĪÍǏÌŌÓǑÒŪÚǓÙ]/.test(s.pinyin || s.marked || "") || !s.keep && /\(brand\)/i.test(s.listed || s.short || "");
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
  // The selection's rect on the screen, as card.js takes it (the demo's way): the card opens
  // under it, or over it short of room. An eye under the selection counts as part of it, so
  // the card doesn't cover it. On the desk the card keeps above the hero's bottom edge.
  function anchorOf(s) {
    const m = mac.getBoundingClientRect(), b = boxOf(s);
    let bottom = b.bottom;
    if (chipBelow && !chip.classList.contains("off")) bottom = Math.max(bottom, parseFloat(chip.style.top) + 12);
    return { left: m.left + b.left, right: m.left + b.right, top: m.top + b.top, bottom: m.top + bottom, preferBelow: true,
      maxBottom: Math.min(innerHeight, hero.getBoundingClientRect().bottom) - 8 };
  }
  // Opens the selection's card. `inPlace`: a word card's "Part of" row, whose card replaces
  // this one where it stands. Returns the card's height (the phone sizes Safari for it).
  function lookUp(inPlace) {
    const s = curSel();
    if (!s || !Card() || !s.line.d) return 0;
    const { line, a, b, word } = s, d = line.d, key = `${a}-${b}`;
    hideTip();
    if (!(word ? d.cards[key] : d.phrases && d.phrases[key])) {
      closeCard(true);
      if (!d.partial) return 0;
      // Its card is in desk-data.js, still on its way: the eye is pressed now and the card opens
      // when the file lands, unless the visitor has moved on.
      // While it waits the eye breathes; if the file fails or takes past 8 s it lets go.
      if (dataFailed) { say("Couldn’t load this word."); return 0; }
      chip.classList.add("pressed", "waiting");
      chip.setAttribute("aria-busy", "true");
      live.textContent = `Loading ${line.text.slice(a, b)}…`;
      if (!pending) onData.push(() => { const p = pending; unwait(); if (p && curSel() === p && chip.classList.contains("pressed") && !isOpen()) sizePhone(lookUp()); });
      pending = s;
      clearTimeout(waitT);
      waitT = setTimeout(() => { if (pending) { unwait(); chip.classList.remove("pressed"); say("Still loading. Try again in a moment."); } }, 8000);
      return 0;
    }
    unwait();
    dropPick(true);
    const r = anchorOf(s);
    let o = null;
    if (word) {
      const { info, senses } = heroSenses(d.cards[key], d.words[d.cards[key].word] || []);
      o = Card().openWord({ senses, card: info, inPlace, onPart: (p) => { select(line, p.range[0], p.range[1], true); lookUp(true); } }, r);
      if (!o) return 0;
      if (info.chosen > 0 && senses.length > 1 && !info.grammar) pick(o, () => ({ scope: o.el, chosen: info.chosen - 1, id: "word" }));
      live.textContent = `${info.word}: ${info.meaning}`;
    } else {
      const ph = d.phrases[key];
      o = Card().openPhrase({ phrase: ph, words: d.words }, r);
      if (!o) return 0;
      // A word's meanings opened in it show which one the sentence picked, as a word card does.
      if (o.pickTarget) pick(o, o.pickTarget);
      if (ph.translation) live.textContent = ph.translation;
    }
    ours = o; opened = s;
    // The eye is the card's own button: pressed again it puts the card away.
    o.keepFor = ".d-chip";
    o.el.classList.add("d-card");
    chip.classList.add("pressed");
    const prev = o.onClose;
    o.onClose = () => {
      if (prev) prev();
      if (ours !== o) return;
      ours = null; chip.classList.remove("pressed");
      // Closed by card.js for a resize: the desk opens it again once it has the new size.
      if (window.event && window.event.type === "resize") cardAtResize = true;
    };
    return o.content ? o.content.offsetHeight : o.el.offsetHeight;
  }

  // MARK: "Picked from context": the demo's tip, beside the card's picked row on its right,
  // its arrow on the row's middle. On a phone, with no room beside the card, it hangs under
  // the card, its arrow up under the row's check, while that row is the card's last. It only
  // follows the card: it hides while the row is out of the card's view, or where it would
  // cover text or leave the screen. The row turns blue with it.
  const TIP = { arrow: 6, base: 7, r: 8, gap: 6 };
  // The tip and its arrow as one outline, the arrow on top, at x = ax (under the card).
  function tipPath(w, h, ax) {
    const { arrow: A, base: b, r } = TIP, f = (v) => Math.round(v * 100) / 100;
    return `M${r},${A} H${f(ax - b)} C${f(ax - b * 0.45)},${A} ${f(ax - 1.7)},1.6 ${f(ax - 0.55)},.6 Q${f(ax)},0 ${f(ax + 0.55)},.6 C${f(ax + 1.7)},1.6 ${f(ax + b * 0.45)},${A} ${f(ax + b)},${A}` +
      ` H${f(w - r)} A${r},${r} 0 0 1 ${w},${A + r} V${f(A + h - r)} A${r},${r} 0 0 1 ${f(w - r)},${f(A + h)} H${r} A${r},${r} 0 0 1 0,${f(A + h - r)} V${A + r} A${r},${r} 0 0 1 ${r},${A} Z`;
  }
  // The same, the arrow on the left, at y = ay (beside the card).
  function sidePath(w, h, ay) {
    const { arrow: A, base: b, r } = TIP, f = (v) => Math.round(v * 100) / 100;
    return `M${A + r},0 H${f(A + w - r)} A${r},${r} 0 0 1 ${f(A + w)},${r} V${f(h - r)} A${r},${r} 0 0 1 ${f(A + w - r)},${f(h)}` +
      ` H${A + r} A${r},${r} 0 0 1 ${A},${f(h - r)} V${f(ay + b)} C${A},${f(ay + b * 0.45)} 1.6,${f(ay + 1.7)} .6,${f(ay + 0.55)}` +
      ` Q0,${f(ay)} .6,${f(ay - 0.55)} C1.6,${f(ay - 1.7)} ${A},${f(ay - b * 0.45)} ${A},${f(ay - b)} V${r} A${r},${r} 0 0 1 ${A + r},0 Z`;
  }
  // Whether a box on the screen would lie on any of the hero's text: the windows' lines and
  // marks, and the site's words and buttons.
  function onText(q) {
    const m = mac.getBoundingClientRect(), b = { left: q.left - m.left - 2, right: q.right - m.left + 2, top: q.top - m.top - 2, bottom: q.bottom - m.top + 2 };
    const g = document.createRange(), T = textRects();
    for (const el of copy.querySelectorAll("h1, .d-lead, .d-fine")) { g.selectNodeContents(el); for (const r of g.getClientRects()) if (r.width) T.push(toPt(r)); }
    for (const el of copy.querySelectorAll(".d-actions > *")) if (el.getClientRects().length) T.push(toPt(el.getBoundingClientRect()));
    return T.some((r) => hits(b, r));
  }
  let note = null;
  // `target()`: where the pick is now, { scope, chosen, id }, or null while there's none.
  function pick(o, target) {
    dropPick(true);
    const el = document.createElement("div");
    el.className = "pick-note d-pick";
    el.setAttribute("aria-hidden", "true");
    el.innerHTML = `<div class="pick-tip"><div class="pick-glass"></div><svg class="pick-shape"><defs><linearGradient id="d-pick-edge" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".28"/><stop offset=".5" stop-color="#fff" stop-opacity=".12"/><stop offset="1" stop-color="#fff" stop-opacity=".08"/></linearGradient></defs><path stroke="url(#d-pick-edge)"/></svg><p class="pick-title">Picked from context</p></div>`;
    document.body.append(el);
    const n = { el, o, raf: 0, id: undefined, from: 0, key: "", sig: "", at: null };
    note = n;
    const tipEl = el.firstElementChild, glass = tipEl.children[0], shape = tipEl.children[1], path = shape.querySelector("path"), title = tipEl.children[2];
    const unmark = (keep) => o.el.querySelectorAll(".lc-row.here").forEach((r) => { if (r !== keep) r.classList.remove("here"); });
    n.unmark = () => unmark(null);
    const track = () => {
      if (note !== n) return;
      if (!o.el.isConnected || o.closing || Card().open !== o) { dropPick(); return; }
      n.raf = requestAnimationFrame(track);
      const now = performance.now(), t = target();
      // A card, or a word's list in a phrase card, just opening: the tip waits till it's in.
      if ((t && t.id) !== n.id) { n.id = t && t.id; n.from = now + (reduce ? 0 : 300); }
      const row = t && t.scope.querySelector(`.lc-row[data-i="${t.chosen}"]`);
      const check = row && row.querySelector(".lc-check.on");
      // Picked something else, it's the visitor's pick now, not the app's: it doesn't show.
      const show = !!check && now >= n.from;
      unmark(show ? row : null);
      if (!show) { el.classList.remove("on"); return; }
      row.classList.add("here");
      const cr = o.el.getBoundingClientRect(), rr = row.getBoundingClientRect(), sv = o.scroll.getBoundingClientRect(), ck = check.getBoundingClientRect();
      const w = title.offsetWidth, h = title.offsetHeight, A = TIP.arrow, sc = o.scroll, z = o.zoom || 1;
      const sig = [cr.left, cr.top, cr.right, cr.bottom, rr.top, rr.bottom, sv.top, sv.bottom, ck.left, w, h, sc.scrollTop, safari.offsetLeft, safari.offsetTop, msgs.offsetLeft, msgs.offsetTop, innerWidth, innerHeight].map(Math.round).join("|");
      if (sig !== n.sig) {
        n.sig = sig;
        // Whole between the card's fades: under the buttons once scrolled, over the bottom fade
        // while there's more below.
        const top = sv.top + (sc.scrollTop > 1 ? (o.slotBottom || 0) + 14 * z : 0);
        const bottom = sv.bottom - (sc.scrollHeight - sc.clientHeight - sc.scrollTop > 2 ? 36 * z : 0);
        const inView = rr.top >= top - 2 && rr.bottom <= bottom + 2;
        const mid = (rr.top + rr.bottom) / 2, reach = TIP.gap + A;
        let at = null;
        if (cr.right + reach + w <= innerWidth - 8) {
          const y = Math.round(mid - h / 2);
          at = { side: "right", x: Math.round(cr.right + reach), y, ay: Math.round(mid - y) };
        } else if (phone && cr.bottom - rr.bottom <= 24) {
          const cx = (ck.left + ck.right) / 2, x = Math.round(Math.max(cr.left + 8, Math.min(cx - (w - 16), cr.right - w)));
          at = { side: "under", x, y: Math.round(cr.bottom + 3 + A), ax: Math.max(TIP.r + TIP.base, Math.min(w - TIP.r - TIP.base, cx - x)) };
        }
        const box = at && (at.side === "right" ? { left: at.x - A, right: at.x + w, top: at.y, bottom: at.y + h } : { left: at.x, right: at.x + w, top: at.y - A, bottom: at.y + h });
        n.at = at && inView && box.top >= 4 && box.bottom <= innerHeight - 4 && box.left >= 4 && box.right <= innerWidth - 4 && !onText(box) ? at : null;
      }
      const at = n.at;
      if (!at) { el.classList.remove("on"); return; }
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
    };
    n.raf = requestAnimationFrame(track);
  }
  // It goes with its card, on the card's own fade; quick (a new card takes the place), at once.
  function dropPick(quick) {
    if (!note) return;
    const n = note; note = null;
    cancelAnimationFrame(n.raf); n.unmark();
    if (quick || reduce || !n.el.classList.contains("on")) { n.el.remove(); return; }
    n.el.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 160, easing: FADE, fill: "forwards" }).onfinish = () => n.el.remove();
  }
  // MARK: Key window
  function setKey(win) {
    keyWin = win;
    for (const w of wins) {
      w.classList.toggle("is-key", w === win);
      w.style.zIndex = w === win ? 12 : 11;
    }
  }
  function focusWin(w) { closeCard(); setKey(w); paint(); placeChip(); }

  // MARK: Pointer: select, look up, move windows
  let drag = null, move = null;
  // Touch: nothing changes until the finger lifts without having moved, so a scroll that
  // starts on the article leaves it as it was. A tap then acts as a click.
  let touchPend = null;
  mac.addEventListener("pointerdown", (e) => {
    if (e.button !== 0) return;
    stopIntro();
    if (e.target.closest(".d-chip, .d-copy a")) return;
    if (e.pointerType !== "mouse") { touchPend = { id: e.pointerId, x: e.clientX, y: e.clientY, target: e.target }; return; }
    down(e);
  });
  function down(e) {
    hideTip();
    const win = e.target.closest(".d-win");
    if (!win && e.target.closest(".d-copy")) return;
    const wasKey = win === keyWin;
    if (win !== keyWin || !e.target.closest(".d-s .d-c")) closeCard();
    else closeCard(true);
    setKey(win);
    const c = e.target.closest(".d-s .d-c");
    if (win && !c && e.target.closest(".d-drag") && !phone) {
      const p = ptOf(e);
      // A window still springing back is taken from where it may be.
      const old = winBack && winBack.m.win === win ? winBack.m : winGlide && winGlide.m.win === win ? winGlide.m : null;
      winGlide = null; winBack = null;
      const L = old ? { ...old.legal } : { x: win.offsetLeft, y: win.offsetTop };
      win.style.left = L.x + "px"; win.style.top = L.y + "px";
      move = { win, dx: p.x - L.x, dy: p.y - L.y, p, legal: L };
      chipOff();
      paint();
      e.preventDefault();
      return;
    }
    if (!c || !c.parentElement._line.d) {
      // A click in the key window's content drops its selection; a first click in another
      // window only brings it forward, its selection kept.
      if (win && wasKey) clearSel(win);
      else { paint(); placeChip(); }
      return;
    }
    e.preventDefault();
    const line = c.parentElement._line, i = line.chars.indexOf(c);
    drag = { line, i0: i, i1: i, x: e.clientX, y: e.clientY, moved: false, touch: e.pointerType !== "mouse" };
    chipOff();
    if (!drag.touch) { raw = { line, a: i, b: i + 1 }; paint(); }
  }
  // A window held back by the copy goes on with the pointer as far as it's free. Once past the
  // copy's corner it eases back under the pointer: on top of the pointer's own motion, the gap
  // left closes on a critically damped spring (about 0.2 s, the same at 60 Hz or 120 Hz), along
  // the free path round the corner, never into the copy.
  // Pushed into the copy or the screen's edge it gives a little, as a Mac's lists do past their
  // end: (1 - 1 / (d c / D + 1)) D past where it may go, D = BAND, less than the copy's 16 pt
  // margin and the screen's 12, so it never reaches either. Let go, it springs back (about
  // 0.28 s, no overshoot). `m.legal` is where it may be; what shows is that plus the give.
  const SPRING = 32, BACK = 21, BAND = 11, BAND_C = 0.55;
  let winGlide = null, winBack = null;
  const rubber = (d) => (1 - 1 / (d * BAND_C / BAND + 1)) * BAND;
  function showWin(m) {
    const w = m.win, L = m.legal;
    let bx = 0, by = 0;
    if (!reduce) {
      if (move === m) {
        const dx = m.t.x - L.x, dy = m.t.y - L.y, d = Math.hypot(dx, dy);
        if (d > 0.01) { const k = rubber(d) / d; bx = dx * k; by = dy * k; }
        m.band = { x: bx, y: by };
      } else if (m.band) { bx = m.band.x; by = m.band.y; }
    }
    w.style.left = Math.round((L.x + bx) * 10) / 10 + "px"; w.style.top = Math.round((L.y + by) * 10) / 10 + "px";
  }
  const spring = (o, v, dt, k0) => {
    const e = Math.exp(-k0 * dt), k = v + k0 * o;
    return [(o + k * dt) * e, (v - k0 * k * dt) * e];
  };
  function moveWin(m, pd, prev) {
    const w = m.win, cur = m.legal;
    if (!(winGlide && winGlide.m === m)) {
      const q = clampWin(w, m.t.x, m.t.y, cur);
      if (Math.hypot(q.x - cur.x, q.y - cur.y) <= pd + 1) { m.legal = q; showWin(m); return; }
      // Reduced motion: a short gap (40 pt or less) closes at once, as a hard stop would have
      // it; a longer one still glides (about 0.2 s), as a window jumping that far would be
      // lost track of, and a brief glide moves less than a jump the eye has to find again.
      if (reduce && Math.hypot(q.x - cur.x, q.y - cur.y) <= 40) { m.legal = q; showWin(m); return; }
      // Further than the pointer moved: a gap opened while it was held back.
      springBack(m, prev);
    }
    // On the spring: the pointer's own move goes through now, the gap closes frame by frame.
    m.legal = clampWin(w, cur.x + m.t.x - prev.x, cur.y + m.t.y - prev.y, cur);
    showWin(m);
  }
  // `prev`: the pointer's target before this move. The window was off it by as much as it is
  // now: the gap the spring closes; the pointer's own move it goes on with at once.
  function springBack(m, prev) {
    const w = m.win, B0 = winBounds(w);
    const g = { m, ox: m.legal.x - Math.max(B0.x0, Math.min(B0.x1, prev.x)), oy: m.legal.y - Math.max(B0.y0, Math.min(B0.y1, prev.y)), vx: 0, vy: 0, last: performance.now(), still: 0 };
    winGlide = g;
    const f = (now) => {
      if (winGlide !== g) return;
      const dt = Math.min(0.05, Math.max(0.001, (now - g.last) / 1000));
      g.last = now;
      // The target, kept to the screen (the copy aside), and how far the window is off it.
      const B = winBounds(w), t = g.m.t;
      const tx = Math.max(B.x0, Math.min(B.x1, t.x)), ty = Math.max(B.y0, Math.min(B.y1, t.y));
      const cur = g.m.legal;
      let [ox, vx] = spring(g.ox, g.vx, dt, SPRING), [oy, vy] = spring(g.oy, g.vy, dt, SPRING);
      const q = clampWin(w, tx + ox, ty + oy, cur);
      // Held back on an axis: it rests there, ready to go on from where it is.
      if (Math.abs(q.x - (tx + ox)) > 1) { ox = q.x - tx; vx = 0; }
      if (Math.abs(q.y - (ty + oy)) > 1) { oy = q.y - ty; vy = 0; }
      g.ox = ox; g.oy = oy; g.vx = vx; g.vy = vy;
      g.m.legal = q; showWin(g.m);
      g.still = q.x === cur.x && q.y === cur.y ? g.still + 1 : 0;
      const done = Math.hypot(ox, oy) < 0.5 && Math.hypot(vx, vy) < 20;
      // Let go and stuck against the copy: it stays where it is.
      if (!done && !(move !== g.m && g.still > 2)) { g.raf = requestAnimationFrame(f); return; }
      if (done) { g.m.legal = clampWin(w, t.x, t.y, q); showWin(g.m); }
      winGlide = null;
      if (!move && !winBack) { paint(); placeChip(); }
    };
    g.raf = requestAnimationFrame(f);
  }
  // Let go: the give springs back to where the window may be.
  function letGo(m) {
    const b = m.band;
    if (!b || Math.hypot(b.x, b.y) < 0.3) { m.band = null; showWin(m); return; }
    const g = { m, vx: 0, vy: 0, last: performance.now() };
    winBack = g;
    const f = (now) => {
      if (winBack !== g) return;
      const dt = Math.min(0.05, Math.max(0.001, (now - g.last) / 1000));
      g.last = now;
      let [x, vx] = spring(m.band.x, g.vx, dt, BACK), [y, vy] = spring(m.band.y, g.vy, dt, BACK);
      g.vx = vx; g.vy = vy;
      const done = Math.hypot(x, y) < 0.2 && Math.hypot(vx, vy) < 10;
      m.band = done ? null : { x, y };
      showWin(m);
      if (!done) { g.raf = requestAnimationFrame(f); return; }
      winBack = null;
      if (!move && !winGlide) { paint(); placeChip(); }
    };
    g.raf = requestAnimationFrame(f);
  }
  function indexAt(line, e) {
    const el = document.elementFromPoint(e.clientX, e.clientY);
    const c = el && el.closest && el.closest(".d-c");
    if (c && c.parentElement === line.el) return line.chars.indexOf(c);
    const first = line.chars[0].getBoundingClientRect(), last = line.chars[line.chars.length - 1].getBoundingClientRect();
    if (e.clientY < first.top || (e.clientY < first.bottom && e.clientX < first.left)) return 0;
    if (e.clientY > last.bottom || (e.clientY > last.top && e.clientX > last.right)) return line.chars.length - 1;
    return null;
  }
  addEventListener("pointermove", (e) => {
    if (move) {
      const p = ptOf(e), prev = move.t || { ...move.legal };
      move.t = { x: p.x - move.dx, y: p.y - move.dy };
      const pd = move.p ? Math.hypot(p.x - move.p.x, p.y - move.p.y) : 0;
      move.p = p;
      placed.add(move.win);
      moveWin(move, pd, prev);
      return;
    }
    if (!drag || drag.touch) return;
    if (!drag.moved && Math.hypot(e.clientX - drag.x, e.clientY - drag.y) < 4) return;
    drag.moved = true;
    const i = indexAt(drag.line, e);
    if (i == null) return;
    drag.i1 = i;
    raw = { line: drag.line, a: Math.min(drag.i0, i), b: Math.max(drag.i0, i) + 1 };
    paint();
  });
  addEventListener("pointerup", (e) => {
    if (touchPend && e.pointerId === touchPend.id) {
      const t = touchPend; touchPend = null;
      if (Math.hypot(e.clientX - t.x, e.clientY - t.y) > 8) return;
      down({ target: t.target, clientX: t.x, clientY: t.y, pointerType: "touch", preventDefault() {} });
    }
    if (move) { const m = move; move = null; letGo(m); if (!winGlide && !winBack) { paint(); placeChip(); } return; }
    if (!drag) return;
    const { line, i0, i1, x, y, touch } = drag;
    const moved = drag.moved || (touch && Math.hypot(e.clientX - x, e.clientY - y) > 8);
    drag = null;
    if (touch && moved) { raw = null; paint(); return; }    // a swipe scrolls; it doesn't select
    const s = moved ? snap(line, Math.min(i0, i1), Math.max(i0, i1) + 1) : wordAt(line, i0);
    if (!s) { clearSel(line.win); return; }
    select(line, s.a, s.b, s.word);
    if (phone || touch) sizePhone(lookUp());
  });
  addEventListener("pointercancel", () => { touchPend = null; drag = null; if (move) { const m = move; move = null; letGo(m); } raw = null; paint(); });
  // A triple click selects the whole line, as on a Mac; its eye opens the line's card.
  mac.addEventListener("click", (e) => {
    if (e.detail < 3 || phone) return;
    const c = e.target.closest(".d-s .d-c");
    if (!c || !c.parentElement._line.d) return;
    const line = c.parentElement._line, s = snap(line, 0, line.chars.length);
    if (s) select(line, s.a, s.b, s.word);
  });

  chip.addEventListener("pointerdown", (e) => { e.preventDefault(); e.stopPropagation(); stopIntro(); });
  // Pressed again, it puts its card away; a pinned card showing another selection, it takes
  // that card's place.
  chip.addEventListener("click", () => { hideTip(); if (isOpen() && !(held() && curSel() !== opened)) closeCard(false, true); else sizePhone(lookUp()); });

  addEventListener("keydown", (e) => {
    if (e.ctrlKey && e.altKey && (e.code === "KeyL" || e.key === "l" || e.key === "L") && hero.getBoundingClientRect().bottom > 0) { e.preventDefault(); stopIntro(); sizePhone(lookUp()); }
    // Esc closes the card (card.js, focus going back where it was), and lets go of the eye.
    if (e.key === "Escape") { if (isOpen()) closeCard(false, true); chip.classList.remove("pressed"); }
  });

  // The page scrolls under its selection: the eye and the card make way, the eye comes back.
  let st = 0;
  page.addEventListener("scroll", () => {
    if (isOpen() && !ours.wasMoved) closeCard(true);
    chipOff();
    clearTimeout(st);
    st = setTimeout(() => { if (keyWin === safari) placeChip(); }, 140);
  }, { passive: true });

  // The system tooltip on the eye, after the hover delay.
  let tipT = 0;
  function hideTip() { clearTimeout(tipT); clearTimeout(sayT); tip.classList.remove("on"); }
  chip.addEventListener("pointerenter", (e) => {
    if (e.pointerType !== "mouse" || isOpen() || tip.classList.contains("on")) return;
    tip.innerHTML = TIP_HTML; tip.classList.remove("d-say");
    const p = ptOf(e);
    tip.style.left = p.x - 2 + "px"; tip.style.top = p.y + 22 + "px";
    clearTimeout(tipT); tipT = setTimeout(() => tip.classList.add("on"), 700);
  });
  chip.addEventListener("pointerleave", () => { if (!tip.classList.contains("d-say")) hideTip(); });

  hero.addEventListener("click", (e) => {
    const a = e.target.closest("[data-pick]");
    if (a && window.LongyanInstall) window.LongyanInstall.pick(a.dataset.pick);
  });
  // A download button glides the page to the install steps (try.js); once it settles there,
  // the keyboard's focus follows, to the steps' heading, so the next Tab is there and a
  // screen reader reads on from it. No ring: the heading isn't a control.
  hero.querySelectorAll(".d-actions [data-download]").forEach((a) => a.addEventListener("click", () => {
    if (matchMedia("(hover: none) and (pointer: coarse)").matches) return;
    const head = document.querySelector("#install h2");
    if (!head) return;
    const t0 = performance.now();
    let last = NaN, calm = 0;
    (function settle() {
      calm = Math.abs(scrollY - last) < 0.5 ? calm + 1 : 0;
      last = scrollY;
      const r = head.getBoundingClientRect();
      if (performance.now() - t0 > 600 && calm >= 4) {
        if (r.bottom > 0 && r.top < innerHeight) {
          head.setAttribute("tabindex", "-1");
          head.style.outline = "none";
          head.focus({ preventScroll: true });
        }
        return;
      }
      if (performance.now() - t0 < 5000) requestAnimationFrame(settle);
    })();
  }));

  const by = mac.querySelector(".d-date");
  if (by) { const t = new Date(); by.textContent = `${t.getFullYear()}-${String(t.getMonth() + 1).padStart(2, "0")}-${String(t.getDate()).padStart(2, "0")}`; }

  // MARK: Phone: Safari grows to hold the card under 成龙 (or a taller one later).
  const start = lines.find((l) => l.el.id === "d-mianzi");
  let phoneReserve = 0, phoneH = 0;
  function sizePhone(h) {
    if (!phone || !h || !start) return;
    phoneReserve = Math.max(phoneReserve, h);
    const s = curSel();
    // Under the card, room for its tip and a margin.
    const top = boxOf(s && s.line.win === safari ? s : { line: start, a: 3, b: 5 }).bottom + 8 + (chipBelow ? 22 : 0);
    const bottom = top + phoneReserve + (LW < 600 ? 14 + 38 : 24);
    // It only grows: a word higher up never pulls the page up under the finger.
    phoneH = Math.round(Math.max(300, phoneH, bottom - safari.offsetTop));
    safari.style.height = phoneH + "px";
    LH = mac.offsetHeight;
  }

  // MARK: The opening
  let playing = false, timers = [], raf = 0;
  function stopIntro() {
    if (!playing) return;
    playing = false; timers.forEach(clearTimeout); timers = []; cancelAnimationFrame(raf);
    cursor.classList.remove("on"); cursor.classList.add("gone"); chip.classList.remove("down");
    if (raw) { raw = null; paint(); }
  }
  const wait = (ms) => new Promise((done) => timers.push(setTimeout(done, ms)));
  const ease = { linear: (p) => p, out: (p) => 1 - Math.pow(1 - p, 3), inout: (p) => (p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2) };
  function tween(ms, f, fn) {
    return new Promise((done) => {
      const t0 = performance.now();
      const step = (now) => {
        if (!playing) return;
        const p = Math.min(1, (now - t0) / ms);
        fn(f(p));
        if (p < 1) raf = requestAnimationFrame(step); else done();
      };
      raf = requestAnimationFrame(step);
    });
  }
  // The I-beam's hot spot is its middle; the arrow's, its tip.
  let cur = { x: 0, y: 0 };
  function put(x, y, arrow) {
    cur = { x, y };
    cursor.classList.toggle("arrow", !!arrow);
    cursor.style.transform = `translate(${x - (arrow ? 5 : 12)}px, ${y - (arrow ? 2.5 : 12)}px)`;
  }
  const glide = (ms, f, x, y, arrow) => { const a = { ...cur }; return tween(ms, f, (p) => put(a.x + (x - a.x) * p, a.y + (y - a.y) * p, arrow)); };
  // A drag across [a, b) of a line: the flat selection grows under the I-beam, evenly.
  async function dragOver(line, a, b, withCursor) {
    const c0 = toPt(line.chars[a].getBoundingClientRect()), c1 = toPt(line.chars[b - 1].getBoundingClientRect());
    const y = (c0.top + c0.bottom) / 2;
    raw = { line, a, b }; paint();
    const hl = line.hl[0], full = parseFloat(hl.style.width), hl0 = parseFloat(hl.style.left);
    const lx = toPt(line.hostEl.getBoundingClientRect()).left + line.hostEl.clientLeft + hl0;
    hl.style.width = "0px";
    await tween(withCursor ? 350 : 300, ease.linear, (p) => {
      const x = c0.left + (c1.right - c0.left) * p;
      if (withCursor) put(x, y, false);
      hl.style.width = Math.max(0, Math.min(full, x - lx)) + "px";
    });
    if (!playing) return false;
    raw = null;
    sels.set(line.win, { line, a, b, word: true });
    paint();
    return true;
  }
  async function clickEye(withCursor) {
    await wait(150);
    if (!playing) return false;
    placeChip();
    await wait(140);
    if (!playing) return false;
    if (withCursor) {
      const cx = parseFloat(chip.style.left), cy = parseFloat(chip.style.top);
      await glide(380, ease.out, cx + 2, cy + 2, true);
      await wait(90);
      if (!playing) return false;
    }
    chip.classList.add("down");
    await wait(120);
    if (!playing) return false;
    chip.classList.remove("down");
    return true;
  }
  async function play() {
    playing = true;
    if (!start) { playing = false; rest(); return; }
    // One beat: the pointer comes in over Safari, selects 成龙, clicks the eye, and the card
    // rests there for the visitor to try the rest.
    const sb = winBox(safari);
    put(sb.left + Math.min(260, (sb.right - sb.left) * 0.4), sb.top + 90, true);
    await wait(150);
    if (!playing) return;
    cursor.classList.remove("gone"); cursor.classList.add("on");
    // Straight to 成龙, an arrow until it's over Safari's page, an I-beam there; then the drag.
    const f0 = toPt(start.chars[3].getBoundingClientRect());
    const y1 = (f0.top + f0.bottom) / 2;
    const pg = toPt(page.getBoundingClientRect()), a0 = { ...cur };
    const dist = Math.hypot(f0.left - a0.x, y1 - a0.y);
    await tween(Math.round(Math.max(600, Math.min(900, 420 + dist * 0.6))), ease.inout, (q) => {
      const x = a0.x + (f0.left - a0.x) * q, y = a0.y + (y1 - a0.y) * q;
      put(x, y, !(x > pg.left + 4 && x < pg.right - 4 && y > pg.top + 4 && y < pg.bottom - 4));
    });
    await wait(60);
    if (!playing) return;
    focusWin(safari);
    await wait(220);
    if (!playing || !await dragOver(start, 7, 9, true)) return;
    if (!await clickEye(true)) return;
    lookUp(); listenLater();
    await wait(600);
    cursor.classList.add("gone"); cursor.classList.remove("on");
    playing = false;
  }
  // The phone: only the 成龙 beat, no pointer. The window is already sized for its card.
  async function playPhone() {
    playing = true;
    await wait(250);
    if (!playing || !await dragOver(start, 7, 9, false)) return;
    if (!await clickEye(false)) return;
    lookUp(); listenLater();
    playing = false;
  }
  function rest() {
    setKey(safari);
    if (!start || !start.d) return;
    select(start, 7, 9, true);
    sizePhone(lookUp());
    listenLater();
  }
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
      lookUp(true);
    };
    ss.addEventListener("voiceschanged", again);
  }
  function opening() {
    fit();
    if (phone) {
      // Sized for the card first, so nothing moves when it opens.
      setKey(safari);
      if (start && start.d) {
        select(start, 7, 9, true);
        sizePhone(lookUp()); listenLater();
      }
      if (still || reduce) return;
      closeCard(true, true); clearSel(safari);
      playPhone();
      return;
    }
    if (still || reduce) { rest(); return; }
    setKey(safari);
    paint();
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(() => setTimeout(play, 0)); else play();
  }
  let rt = 0;
  function onResize() {
    clearTimeout(rt);
    rt = setTimeout(() => {
      const wasOpen = cardAtResize || isOpen();
      cardAtResize = false;
      stopIntro();
      phoneH = 0;
      fit();
      if (phone) sizePhone(Math.max(phoneReserve, 320));
      paint();
      placeChip();
      if (wasOpen) { sizePhone(lookUp()); placeChip(); }
    }, 120);
  }
  // Only a real change of size counts: a phone fires resize as it settles, and its toolbar
  // changes the height as the page scrolls; neither should stop the opening or move a thing.
  let lastSize = `${root.clientWidth}x${innerHeight}`;
  // card.js puts its card away on any resize (cardAtResize, set as it goes); a real one opens
  // it again here, for the new size.
  addEventListener("resize", () => {
    const size = `${root.clientWidth}x${innerHeight}`;
    if (size === lastSize || (phone && root.clientWidth === +lastSize.split("x")[0])) {
      // Nothing the desk minds (a phone fires one as the page loads): its card comes back.
      if (cardAtResize && !isOpen()) sizePhone(lookUp());
      lastSize = size; cardAtResize = false; return;
    }
    lastSize = size;
    onResize();
  });
  let lastW = root.clientWidth;
  if (window.ResizeObserver) new ResizeObserver(() => { if (root.clientWidth !== lastW) { lastW = root.clientWidth; onResize(); } }).observe(root);
  opening();

  // For tests.
  window.LongyanDesk = {
    lines, snap, wordAt, stop: stopIntro, get playing() { return playing; },
    selectAt(line, a, b, word) { setKey(line.win); select(line, a, b, word); const h = lookUp(); sizePhone(h); return h; },
    get key() { return keyWin && keyWin.dataset.app; }, get open() { return isOpen() ? (ours.kind === "phrase" ? "phrase" : "word") : false; },
    get sel() { const s = curSel(); return s && { text: s.line.text, a: s.a, b: s.b, word: s.word }; },
    _text: textRects, _box: boxOf,
    reset() { stopIntro(); closeCard(true, true); sels.clear(); raw = null; paint(); chipOff(); },
  };
})();
