// The desk: two apps on black, one card. Safari and Messages at true size (1 px = 1 pt) on
// the site's grid: the words start on the nav's brand, Safari ends on the nav's Download pill.
// The opening plays once (about 7 s): a pointer selects 土 in Messages, clicks the eye, the
// card opens and stays about 2.5 s; the pointer goes straight to 打卡 in Safari and presses
// (Safari comes forward, the Messages card goes, as the app's does when its app loses focus),
// selects 打卡, clicks the eye, and the card rests there with its picked meaning marked.
// ?still, reduced motion and automated browsers (unless ?play) open on that rest state.
// Then it's a Mac: click, drag, double-click any Chinese in
// either window, the eye comes up, the eye (or ⌃⌥L) opens the card; a click brings a window
// forward; title bars move windows. Under 1000 px: the words, then Safari alone, and only the
// 打卡 beat, without a pointer.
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
  const host = mac.querySelector(".d-host");
  const live = mac.querySelector(".d-sr");
  const copy = mac.querySelector(".d-copy");
  const cursor = mac.querySelector(".d-cursor");
  const safari = mac.querySelector(".d-safari");
  const msgs = mac.querySelector(".d-msgs");
  const page = safari.querySelector(".d-page");
  const wins = [safari, msgs];
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const still = /[?&]still/.test(location.search) || (navigator.webdriver && !/[?&]play/.test(location.search));
  const EASE = "cubic-bezier(.16,1,.3,1)", FADE = "cubic-bezier(.44,0,.56,1)";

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
      const roof = Math.ceil(winKeepOut()[0].bottom);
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
  // A moved window stays on the desk: whole on the first screen, and clear of the site's
  // words and buttons (16 pt). Dragged into them it slides along their edge, as far as it
  // can go, never jumping.
  function keepOut() {
    const out = [], g = document.createRange(), pad = 16;
    for (const el of copy.querySelectorAll("h1, .d-lead, .d-fine")) { g.selectNodeContents(el); for (const r of g.getClientRects()) if (r.width) out.push(toPt(r)); }
    for (const el of copy.querySelectorAll(".d-actions > *")) out.push(toPt(el.getBoundingClientRect()));
    return out.map((r) => ({ left: r.left - pad, right: r.right + pad, top: r.top - pad, bottom: r.bottom + pad }));
  }
  // For a window, the copy is one block: the box round the headline, the words, the buttons and
  // the Free line, 16 pt out. One straight edge to slide along, no stairs to drop off.
  function winKeepOut() {
    const ko = keepOut();
    return [{ left: Math.min(...ko.map((r) => r.left)), right: Math.max(...ko.map((r) => r.right)), top: Math.min(...ko.map((r) => r.top)), bottom: Math.max(...ko.map((r) => r.bottom)) }];
  }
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
  let cardOpen = false;     // false | "word" | "phrase"
  const cardLayers = (el) => el.querySelectorAll(".lc-card > .lc-glass, .lc-card > .lc-scroll, .lc-card > .lc-actions");
  const isOpen = () => cardOpen === "word" || (cardOpen === "phrase" && !!(Card() && Card().open));
  // `force`: Esc, a close button, a reset. Otherwise a pinned card stays.
  function closeCard(quick, force) {
    if (!force && held()) return;
    dropPick(quick);
    unwait();
    if (Card() && Card().open) Card().close(!!quick, true, true);
    chip.classList.remove("pressed");
    const el = host.firstElementChild;
    const word = cardOpen === "word";
    cardOpen = false;
    if (el && word && !quick && !reduce) {
      el.animate([{ transform: "none" }, { transform: "scale(.98)" }], { duration: 160, easing: FADE, fill: "forwards" }).onfinish = () => { if (!cardOpen && host.firstElementChild === el) host.replaceChildren(); };
      for (const c of cardLayers(el)) c.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 160, easing: FADE, fill: "forwards" });
    } else if (!cardOpen) host.replaceChildren();
  }
  // The tip ends inside the grid; on a narrow desktop, whose margin is small, by the screen's edge.
  // The tip ends inside the grid; a window moved past it takes the tip with it.
  const tipR = () => {
    let r = LW < 1100 ? LW - 8 : Math.min(GR, LW - 8);
    for (const w of placed) r = Math.max(r, Math.min(LW - 8, winBox(w).right - 12));
    return r;
  };
  const SLIDE = 180;
  function slide(x, w, room) {
    const xr = tipR() - room - w;
    if (xr >= x) return x;
    if (x - xr <= SLIDE || x - room < 8) return Math.max(12, xr);
    return x;
  }
  // Where a card of w x h goes: under the selection inside its window; else above it inside
  // the window; else beside it; else under or above it on the black. Never past the grid's
  // right edge.
  // `room`: the width the "Picked from context" tip needs on the card's right; the card moves
  // left (out over its window's edge if need be) so the tip ends inside the grid, but not far
  // from its word: past SLIDE the card stays put and the tip goes on its left, mirrored.
  // In Safari the card's edges don't cut into a line of text: it ends before a headline of the
  // rail, and starts before an article line.
  // A Safari card never rises past the page's top (6 pt under the toolbar), wherever Safari is.
  const safRoof = () => Math.ceil(toPt(page.getBoundingClientRect()).top + GAP);
  function spotFor(box, w, h, win, room = 0) {
    const wb = winBox(win), bar = 44, sr = win === safari ? safRoof() : 0;
    const under = box.bottom + 8 + (chipBelow ? 22 : 0), above = box.top - (chipBelow ? 8 : 24);
    const maxR = Math.min(wb.right - 12, GR - 12, LW - 12);
    let x = Math.max(wb.left + 12, Math.min(box.firstLeft - 16, maxR - w));
    if (room) x = slide(x, w, room);
    const clearRail = (top) => {
      if (win !== safari) return x;
      let nx = x;
      for (const li of page.querySelectorAll(".d-rail li, .d-rh")) {
        const r = toPt(li.getBoundingClientRect());
        if (r.bottom <= top || r.top >= top + h || r.right <= r.left) continue;
        if (nx + w > r.left - 12 && nx + w < r.right && nx < r.left) nx = Math.min(nx, r.left - 12 - w);
      }
      if (nx < Math.max(12, x - SLIDE)) nx = x;
      // Nor does its left edge leave a character or two of an article line showing: it
      // starts 12 pt before the line instead (clear of a rounded corner too).
      for (const el of page.querySelectorAll(".d-by, .d-t, .d-sum")) {
        const r = toPt(el.getBoundingClientRect());
        if (r.bottom <= top || r.top >= top + h) continue;
        if (nx > r.left - 16 && nx < r.left + 40) nx = Math.max(wb.left + 12, Math.min(nx, r.left - 12));
      }
      return nx;
    };
    // A selection in the quote box: the card starts under the box, not over its bottom edge.
    const hb = win === safari && box.host && box.host.classList.contains("d-sum") ? toPt(box.host.getBoundingClientRect()) : null;
    const under2 = hb && hb.bottom > box.bottom && hb.bottom - under > -12 ? Math.ceil(hb.bottom + 8) : under;
    // Inside the window, and on the screen (a window moved down runs past its edge).
    if (under2 + h <= Math.min(wb.bottom - 10, viewH() - 12)) return { x: clearRail(under2), top: under2 };
    if (above - h >= Math.max(wb.top + bar + 6, 56, sr)) return { x: clearRail(above - h), top: above - h };
    // Beside it, unless that leaves part of a Safari line showing beside the card.
    // Off its window, on the black, it stays clear of the site's words and buttons.
    const ko = keepOut(), free = (x, top, hh) => !ko.some((r) => r.left < x + w && r.right > x && r.top < top + hh && r.bottom > top);
    const rx = box.right + 28, sideTop = Math.max(60, sr, Math.min(box.top - 40, LH - h - 16));
    if (rx + w + room <= Math.min(tipR(), LW - 12) && free(rx, sideTop, h) && !cutsText({ left: rx, right: rx + w, top: sideTop, bottom: sideTop + h }, textRects()) && (win === safari || !cutsRow({ left: rx, right: rx + w, top: sideTop, bottom: sideTop + h }, textRects()))) return { x: rx, top: sideTop };
    // Nor does it cut the other window's lines there.
    // (In Safari, where it lands once it covers the column: colSnap.)
    const T = textRects().filter((r) => { const cx = (r.left + r.right) / 2, cy = (r.top + r.bottom) / 2; return r.line <= -100 || cx < wb.left || cx > wb.right || cy < wb.top || cy > wb.bottom; });
    const xc = win === safari ? Math.round(toPt(page.querySelector(".d-article").getBoundingClientRect()).left - 12) : x;
    const whole = (top, hh) => [x, xc].every((x) => { const c = { left: x, right: x + w, top, bottom: top + hh }; return free(x, top, hh) && !cutsText(c, T) && !cutsRow(c, T) && !nearAny(c, T); });
    if (under + h <= viewH() - 12 && whole(under, h)) return { x, top: under };
    if (above - h >= Math.max(60, sr) && whole(above - h, h)) return { x, top: above - h };
    const inLow = Math.min(wb.bottom - 10, viewH() - 12);
    if (inLow - under2 >= 160) return { x: clearRail(under2), top: under2, cap: Math.round(inLow - under2) };
    // No room for all of it: under the selection, kept to the screen, scrolling; else above
    // it, under the site's words; never over the selection.
    const low = Math.min(LH, viewH()) - 12;
    if (low - under >= 160) return { x, top: under, cap: Math.round(low - under) };
    const roof = Math.max(60, sr, ...ko.filter((r) => r.left < x + w && r.right > x && r.bottom <= box.top).map((r) => Math.ceil(r.bottom)));
    if (above - roof >= 160) return { x, top: roof, cap: Math.round(above - roof) };
    if (low - under >= 100) return { x, top: under, cap: Math.round(low - under) };
    return { x, top: Math.max(60, sr, Math.min(under, LH - h - 12)) };
  }
  // What a card from Messages keeps clear of: the site's words and buttons, the words Safari
  // shows, and the bubble it explains.
  // `loose`: Safari's body lines may go under the card (whole), when nothing else gives it room.
  function keepClear(line, loose) {
    const out = [], pad = (r, n) => ({ left: r.left - n, right: r.right + n, top: r.top - n, bottom: r.bottom + n });
    const g = document.createRange();
    for (const el of copy.querySelectorAll("h1, .d-lead, .d-fine")) { g.selectNodeContents(el); for (const r of g.getClientRects()) if (r.width) out.push(pad(toPt(r), 16)); }
    for (const el of copy.querySelectorAll(".d-actions > *")) out.push(pad(toPt(el.getBoundingClientRect()), 16));
    const sb = winBox(safari), pg = toPt(page.getBoundingClientRect());
    out.push(pad({ left: sb.left, right: sb.right, top: sb.top, bottom: sb.top + 44 }, 10));
    // (`loose` 3: Safari kept as strict; only the conversation's other messages may go under.)
    for (const el of page.querySelectorAll(loose && loose !== 3 ? ".d-mast, .d-headline, .d-sum, .d-by, .d-rh, .d-rail li" : ".d-mast, .d-headline, .d-sum, .d-by, .d-t, .d-rh, .d-rail li")) {
      const r = toPt(el.getBoundingClientRect());
      if (r.right <= r.left || r.bottom < pg.top || r.top > pg.bottom) continue;
      out.push(pad({ left: Math.max(r.left, sb.left), right: Math.min(r.right, sb.right), top: Math.max(r.top, pg.top), bottom: Math.min(r.bottom, pg.bottom) }, loose === 3 ? GAP : 10));
    }
    // The whole conversation: every bubble and name, where it shows.
    const feed = toPt(msgs.querySelector(".d-feed").getBoundingClientRect());
    // (`loose` 2: the conversation's other messages may go under the card too, whole.)
    const own = line.hostEl.closest(".d-inc, .d-out");
    for (const el of msgs.querySelectorAll(".d-feed .d-bub, .d-feed .d-nk")) {
      if ((loose === 2 || loose === 3) && own && !own.contains(el)) continue;
      const r = toPt(el.getBoundingClientRect());
      if (r.bottom > feed.top && r.top < feed.bottom) out.push(pad({ ...r, top: Math.max(r.top, feed.top) }, loose === 3 ? GAP : 8));
    }
    out.push(pad(toPt(line.hostEl.getBoundingClientRect()), loose === 3 ? GAP : 8));
    if (!chip.classList.contains("off")) out.push(pad(toPt(chip.getBoundingClientRect()), 4));
    return out;
  }
  // The open stretches of a column x..x+w between lo and hi.
  function freeSpans(x, w, lo, hi, obs) {
    const spans = [];
    let y = lo;
    for (const o of obs.filter((o) => o.left < x + w && o.right > x && o.bottom > lo && o.top < hi).sort((p, q) => p.top - q.top)) {
      if (o.top > y) spans.push([y, o.top]);
      y = Math.max(y, o.bottom);
    }
    if (y < hi) spans.push([y, hi]);
    return spans;
  }
  // Messages is short, so its card rarely fits inside it. It opens over the bubble, else under
  // it, its left edge by the selection's; else beside the bubble's end. Wherever it goes the
  // line stays in view, and the site's words, its buttons and Safari's words stay clear. If no
  // spot holds all of it, the card takes the tallest and scrolls ({ cap }).
  // "Beside" starts past the conversation's rightmost bubble, so no line of it is cut; near
  // Safari's left edge, 16 pt inside it, so the two edges don't nearly meet.
  // `min`: the least height that still shows the head and the picked row, the rest folded
  // away; a spot shorter than that is no spot.

  // `need`: the height that shows the word and its picked row; short of it, Safari's body lines
  // may go under the card.
  function msgSpot(box, w, h, line, room = 0, need = 0, min = 0, phrase = false) {
    const best = msgTry(box, w, h, line, room, false, min);
    // Near its word (beside its bubble, over it or under it), covering other messages whole if
    // need be, before past the whole conversation (far from its word when a reply runs wider
    // than its bubble). A phrase card there is whole, with room over it to grow (showOpened);
    // a word card shows its pick at least.
    const nr = noNear ? null : msgNear(box, w, h, line, room, phrase ? h : room && need ? Math.min(h, need) : h, phrase ? PH_GROW : 0);
    if (nr) {
      const bd = best ? gapTo({ left: best.x, right: best.x + w, top: best.top, bottom: best.top + best.shown }, box) + (best.shown < h ? 40 : 0) : Infinity;
      if (nr.d < bd - 24 && nr.d <= 200) return { x: nr.x, top: nr.top, cap: nr.shown < h ? nr.shown : 0, side: "near" };
    }
    if (!best || best.shown < Math.min(h, need)) {
      const b2 = msgTry(box, w, h, line, room, true, min);
      if (b2 && (!best || b2.shown > best.shown)) return spotOf(b2, h);
    }
    if (best) return spotOf(best, h);
    // Over the conversation above it, covering those messages whole.
    const b3 = msgTry(box, w, h, line, room, 2, min);
    if (b3) return spotOf(b3, h);
    // Short of that, a spot that still shows its head (the meaning here) whole, scrolling.
    const any = msgAny(box, w, h, line, min) || msgAny(box, w, h, line, Math.min(min, 150));
    return any ? spotOf(any, h) : spotFor(box, w, h, line.win, room);
  }
  // Whether a card's edges keep 12 pt off every window's edge (an edge of the window behind,
  // where the front one hides it, doesn't count).
  function edgeClear(c) {
    const front = keyWin === msgs ? msgs : safari, fb = winBox(front);
    const wbs = wins.filter((x) => x.offsetWidth).map((x) => ({ ...winBox(x), back: x !== front }));
    const hidX = (b, e, y0, y1) => b.back && e > fb.left + 2 && e < fb.right - 2 && y0 >= fb.top - 2 && y1 <= fb.bottom + 2;
    const hidY = (b, e, x0, x1) => b.back && e > fb.top + 2 && e < fb.bottom - 2 && x0 >= fb.left - 2 && x1 <= fb.right + 2;
    return wbs.every((b) => {
      const vy = b.bottom > c.top && b.top < c.bottom, hx = b.right > c.left && b.left < c.right;
      const ys = [Math.max(b.top, c.top - 12), Math.min(b.bottom, c.bottom + 12)], xs = [Math.max(b.left, c.left - 12), Math.min(b.right, c.right + 12)];
      if (vy && [b.left, b.right].some((e) => (Math.abs(c.left - e) < 12 || Math.abs(c.right - e) < 12) && !hidX(b, e, ...ys))) return false;
      if (hx && [b.top, b.bottom].some((e) => (Math.abs(c.top - e) < 12 || Math.abs(c.bottom - e) < 12) && !hidY(b, e, ...xs))) return false;
      return true;
    });
  }
  // A card whose edge lands a few points off a visible window edge moves up or down (40 pt
  // at most) to where it keeps 12 pt clear, cuts nothing more than it did and, given `tipAt`
  // (its picked row's middle, pt), still has a clean place for its tip. Returns the move.
  function edgeShift(r, tipAt) {
    if (edgeClear(r)) return 0;
    const K = moveCheck(), bad0 = K.bad(r), T = tipAt != null ? tipObstacles() : null, TT = textRects();
    for (let k = 1; k <= 40; k++) for (const dy of [-k, k]) {
      const q = { ...r, top: r.top + dy, bottom: r.bottom + dy };
      if (K.hard(q) || K.bad(q) > bad0 || nearAny(q, TT)) continue;
      if (T && !tipClean(q, tipAt + dy, T)) continue;
      return dy;
    }
    return 0;
  }
  // How far a card is from a selection: the gap across plus the gap down (0 where they line up).
  const gapTo = (c, b) => Math.max(0, c.left - b.right, b.left - c.right) + Math.max(0, c.top - b.bottom, b.top - c.bottom);
  let noNear = false;       // a near spot that ended cutting the reply: placed again without one
  const PH_GROW = 120;      // the room a Messages phrase card near its word keeps over it, to grow
  // The spot nearest its selection (beside its bubble, over it or under it) where the card
  // shows at least `minH` (whole where it can): off the site's words, Safari's lines, the eye
  // and its own bubble, 6 pt clear of each. The visitor's reply it may cover whole; other
  // messages and names it keeps 6 pt from. Its edges keep 12 pt off any window's edge and cut nothing of a window's bar.
  // `grow`: free room kept over it.
  function msgNear(box, w, h, line, room, minH, grow) {
    const chrome = chromeRects();
    const feedR = toPt(msgs.querySelector(".d-feed").getBoundingClientRect());
    const own = line.hostEl.closest(".d-inc, .d-out");
    const others = [...msgs.querySelectorAll(".d-feed .d-bub, .d-feed .d-nk")].filter((el) => visible(el) && !(own && own.contains(el)))
      .map((el) => ({ ...toPt(el.getBoundingClientRect()), reply: !!el.closest(".d-out") })).filter((r) => r.bottom > feedR.top && r.top < feedR.bottom);
    const lo = 60, hi = viewH() - 16, xEnd = Math.min(GR, LW - 12);
    const edgeOK = edgeClear;
    const inside = (r, c) => r.left >= c.left + GAP && r.right <= c.right - GAP && r.top >= c.top + GAP && r.bottom <= c.bottom - GAP;
    const bubOK = (c) => others.every((r) => (r.reply && inside(r, c)) || r.right <= c.left - GAP || r.left >= c.right + GAP || r.bottom <= c.top - GAP || r.top >= c.bottom + GAP);
    // Each message it covers counts against a spot: the conversation in view is better.
    const covers = (c) => others.filter((r) => inside(r, c)).length * 40;
    const obs = keepClear(line, 3);
    let best = null;
    for (let x = 12; x + w <= xEnd; x += 2) {
      if (room && x + w + room > tipR() && x - room < 8) continue;
      const dx = Math.max(0, x - box.right, box.left - (x + w));
      if (best && dx >= best.d) continue;
      for (const [t, b] of freeSpans(x, w, lo, hi, obs)) {
        if (b - t - grow < minH) continue;
        const t0 = Math.ceil(t + grow), H = Math.min(h, Math.floor(b - t0)), tops = [];
        if (H < minH) continue;
        for (let y = t0; y + H <= b; y += 2) tops.push(y);
        const dy = (y) => Math.max(0, y - box.bottom, box.top - (y + H));
        tops.sort((p, q) => dy(p) - dy(q));
        for (const top of tops) {
          const d = dx + dy(top) + (H < h ? 40 : 0);
          if (best && d >= best.d) break;
          const c = { left: x, right: x + w, top, bottom: top + H };
          // Capped, it may end shorter (after a whole row): the reply stays whole or clear then too.
          if (H < h && !bubOK({ ...c, bottom: top + minH })) continue;
          if (!edgeOK(c) || !bubOK(c) || cutsText(c, chrome) || cutsRow(c, chrome) || nearAny(c, chrome)) continue;
          const dc = d + covers(c);
          if (best && dc >= best.d) continue;
          best = { x, top, shown: H, d: dc };
          break;
        }
      }
    }
    return best;
  }
  // Nowhere by its line (Messages moved where the copy, Safari's words or the screen's edge
  // close every side): wherever on the desk shows the most of it, nearest its line, over no
  // words and cutting no row, and inside the grid. Its tip goes on whichever side has room.
  function msgAny(box, w, h, line, min) {
    const obs = keepClear(line, true), text = textRects(), lo = 60, hi = viewH() - 16;
    const bx = (box.left + box.right) / 2, by = (box.top + box.bottom) / 2;
    let best = null;
    for (let x = 12; x + w <= Math.min(GR, LW - 12); x += 4) {
      if (Math.abs(x - safari.offsetLeft) < 12) continue;
      for (const [t, b] of freeSpans(x, w, lo, hi, obs)) {
        const shown = Math.min(h, b - t);
        if (shown < Math.min(h, min)) continue;
        // Nearest its line first; else anywhere in the stretch where its edges cut no row.
        const pref = Math.max(t, Math.min(b - shown, by - shown / 2)), tops = [pref];
        for (let y = t; y <= b - shown; y += 4) tops.push(y);
        if (b - shown > t) tops.push(b - shown);
        for (const top of tops) {
          const c = { left: x, right: x + w, top, bottom: top + shown };
          if (cutsText(c, text) || cutsRow(c, text) || nearAny(c, text)) continue;
          const score = shown * 2 - Math.hypot(x + w / 2 - bx, top + shown / 2 - by);
          if (!best || score > best.score) best = { x, top, shown, side: "any", score };
          break;
        }
      }
    }
    return best;
  }

  const spotOf = (best, h) => ({ x: best.x, top: Math.round(best.top), cap: best.shown < h ? Math.round(best.shown) : 0, side: best.side });
  function msgTry(box, w, h, line, room, loose, min = 0) {
    const obs = keepClear(line, loose), bub = toPt(line.hostEl.getBoundingClientRect());
    const lo = 60, hi = viewH() - 16, maxR = tipR() - room;
    const tries = [];
    const xs = Math.max(12, Math.min(box.firstLeft - 16, Math.min(GR, LW - 12) - w));
    const xa = room ? slide(xs, w, room) : xs;
    const text = loose ? textRects() : null, chrome = loose ? null : chromeRects();
    // Messages it may cover (loose 2) it covers whole, bubble and all, or keeps GAP from.
    const feedR = toPt(msgs.querySelector(".d-feed").getBoundingClientRect());
    const bubs = loose === 2 ? [...msgs.querySelectorAll(".d-feed .d-bub, .d-feed .d-nk")].filter(visible).map((el) => toPt(el.getBoundingClientRect())).filter((r) => r.bottom > feedR.top && r.top < feedR.bottom) : [];
    const bubOK = (c) => bubs.every((r) => (r.left >= c.left && r.right <= c.right && r.top >= c.top && r.bottom <= c.bottom) || r.right <= c.left - GAP || r.left >= c.right + GAP || r.bottom <= c.top - GAP || r.top >= c.bottom + GAP);
    const clean = (p) => {
      const c = { left: p.x, right: p.x + w, top: p.top, bottom: p.top + p.shown }, T = text || chrome;
      return !cutsText(c, T) && !cutsRow(c, T) && !nearAny(c, T) && bubOK(c);
    };

    const at = (x) => {
      const out = [];
      for (const [t, b] of freeSpans(x, w, lo, hi, obs)) {
        const len = b - t, shown = Math.min(h, len);
        if (b > bub.top - 8 - 36 && b < bub.top - 6) out.push({ x, top: b - shown, shown, side: "above" });
        if (Math.abs(t - (bub.bottom + 8)) < 2) out.push({ x, top: t, shown, side: "below" });
      }
      return out;
    };
    // Over Safari's lines, the card moves sideways, as little as it can, to a place where it
    // covers each row it touches whole.
    const sa = safari.offsetLeft;
    for (let k = 0; k <= (text ? 320 : 0); k++) {
      const found = [];
      for (const x of k ? [xa + k, xa - k] : [xa]) {
        if (k && (x < 12 || x + w > maxR || Math.abs(x - sa) < 12)) continue;
        found.push(...at(x).filter(clean));
      }
      if (!text) { tries.push(...at(xa)); break; }
      if (found.length) { tries.push(...found); break; }
    }

    let xb = Math.round(Math.max(bub.right, ...[...msgs.querySelectorAll(".d-feed .d-bub")].map((b) => b.getBoundingClientRect().width ? toPt(b.getBoundingClientRect()).right : 0)) + 16);
    const sl = safari.offsetLeft;
    // Near Safari's left edge, 16 pt clear of it, not on it or a few points off.
    if (Math.abs(xb - sl) < 16) xb = sl + 16;
    // Over Safari's lines (`loose`), it moves right, as little as it can, until it covers the
    // lines it's on whole.
    const mid = (box.top + box.bottom) / 2;
    // Past where its tip fits on the right only if nothing nearer does: the tip then goes left.
    const xEnd = Math.max(maxR, Math.min(GR, LW - 12));
    let firstOk = null;
    for (let x = xb; x + w <= xEnd; x += 1) {
      if (Math.abs(x - sl) < 12) continue;
      const here = [];
      for (const [t, b] of freeSpans(x, w, lo, hi, obs)) {
        if (b < mid - 120 || t > mid + 120) continue;
        const shown = Math.min(h, b - t);
        here.push({ x, top: Math.max(t, Math.min(box.top - 40, b - shown)), shown, side: "beside" });
      }
      const ok = here.filter(clean), big = ok.filter((p) => p.shown >= Math.min(h, min));
      if (big.length) { tries.push(...big); firstOk = null; break; }
      if (ok.length && !firstOk) firstOk = ok;
    }
    if (firstOk) tries.push(...firstOk);
    // Whole is best, the conversation in view; else the most of the card.
    const order = ["beside", "above", "below"];
    const good = tries.filter(clean);
    const full = order.map((k) => good.find((p) => p.side === k && p.shown >= h)).find(Boolean);
    return full || good.filter((p) => p.shown >= Math.min(h, min)).sort((p, q) => q.shown - p.shown || order.indexOf(p.side) - order.indexOf(q.side))[0] || null;
  }
  // A card's top edge goes between two lines, not through one: past a line it would cut, it
  // moves down to clear it.
  const GAP = 6;             // the least room between a card's edge and a line it doesn't cover
  function clearTop(top, x, w, h) {
    const text = textRects();
    for (let k = 0; k < 4; k++) {
      // A line across the edge, or just over it (closer than GAP).
      const cut = text.filter((r) => r.right > x && r.left < x + w && r.top < top - 0.5 && r.bottom > top - GAP);
      if (!cut.length) break;
      top = Math.ceil(Math.max(...cut.map((r) => r.bottom)) + GAP + 0.5);
    }
    return top;
  }
  // The same for its bottom edge, for a card above its line: past a line it would cut, it moves
  // up to end above it.
  function clearBottom(top, x, w, h) {
    const text = textRects();
    for (let k = 0; k < 4; k++) {
      const b = top + h;
      const cut = text.filter((r) => r.right > x && r.left < x + w && r.bottom > b + 0.5 && r.top < b + GAP);
      if (!cut.length) break;
      top = Math.floor(Math.min(...cut.map((r) => r.top)) - GAP - 0.5 - h);
    }
    return top;
  }
  // A Safari card that lies over the article's column covers the column whole, 12 pt past it
  // each side, so no line shows a character or two beside it: wherever it was placed, under
  // the line or above it, on the page or hanging past Safari onto the black. Not a card beside
  // its selection (it would cover it), and only where its tip still fits. In a narrow Safari
  // (no rail, the column wider than the card) it starts there too, where that covers every
  // line it's over whole.
  function colSnap(p, w, h, room, box) {
    const art = toPt(page.querySelector(".d-article").getBoundingClientRect()), x0 = Math.round(art.left - 12);
    const H = p.cap || h;
    if (p.x === x0 || p.x >= art.right || p.x + w <= art.left || x0 < 8) return p;
    if (!(p.top >= box.bottom - 0.5 || p.top + H <= box.top + 0.5)) return p;
    if (room && x0 + w + room > tipR() && x0 - room < 8) return p;
    // Safari's own lines come first: off the column the card leaves part of a row showing
    // beside it, so it snaps. A bubble of Messages it then cuts is settled by moving the card
    // along its side of the line or ending it sooner (settle), not by leaving the column.
    return { ...p, x: x0 };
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
  // The windows' own words and marks: the address, the title, "iMessage", the buttons. A card
  // covers them whole or not at all, and keeps GAP from them like any line.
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
  // Whether a card there would leave part of a row of text showing beside it: some of its
  // characters covered, some not. Over Safari's lines it covers each row it touches whole.
  function cutsRow(c, rects) {
    const rows = new Map();
    for (const r of rects) {
      if (r.bottom <= c.top || r.top >= c.bottom) continue;
      const k = r.line + "|" + Math.round(r.top), on = r.left >= c.left - 0.5 && r.right <= c.right + 0.5;
      const v = rows.get(k) || [0, 0];
      v[on ? 0 : 1]++;
      rows.set(k, v);
    }
    for (const [a, b] of rows.values()) if (a && b) return true;
    return false;
  }
  // Whether a line lies just over or under a card there (closer than GAP), not covered.
  const nearAny = (c, rects) => rects.some((r) => r.right > c.left + 1 && r.left < c.right - 1 && ((r.top < c.top - 0.5 && r.bottom > c.top - GAP - 0.5 && r.bottom <= c.top + 0.5) || (r.bottom > c.bottom + 0.5 && r.top < c.bottom + GAP + 0.5 && r.top >= c.bottom - 0.5)));
  // Whether a card there (its corners rounded, 20 pt) would cut a character: cover part of it,
  // or leave part of it showing in a corner. Whole characters, covered or not, are fine.
  function cutsText(c, rects, count) {
    const R = 20;
    let cut = 0;
    const inside = (x, y) => {
      if (x <= c.left || x >= c.right || y <= c.top || y >= c.bottom) return false;
      const cx = Math.max(c.left + R, Math.min(c.right - R, x)), cy = Math.max(c.top + R, Math.min(c.bottom - R, y));
      return (x - cx) ** 2 + (y - cy) ** 2 <= R * R;
    };
    for (const r of rects) {
      if (r.right <= c.left || r.left >= c.right || r.bottom <= c.top || r.top >= c.bottom) continue;
      let n = 0;
      for (const fx of [0.08, 0.5, 0.92]) for (const fy of [0.15, 0.5, 0.85]) if (inside(r.left + (r.right - r.left) * fx, r.top + (r.bottom - r.top) * fy)) n++;
      if (n > 0 && n < 9) { if (!count) return true; cut++; }
    }
    return count ? cut : false;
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
  let openInfo = null;      // the word card on screen: { d, info, senses }
  // A word's readings as a proper noun (土 as Tǔ, the Tu people) or a brand (老板 as Robam) are
  // noise for a learner here: the hero's cards leave them out, at every size, unless one is the
  // pick or the word has nothing else. The pick and the grammar list are renumbered to match,
  // so Show All counts only what it shows.
  const properNoun = (s) => /^[A-ZĀÁǍÀĒÉĚÈĪÍǏÌŌÓǑÒŪÚǓÙ]/.test(s.pinyin || s.marked || "") || /\(brand\)/i.test(s.listed || s.short || "");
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
  function lookUp(animate) {
    const s = curSel();
    if (!s || !Card() || !s.line.d) return 0;
    const { line, a, b, word } = s, d = line.d, key = `${a}-${b}`;
    // A pinned card is replaced where it stands.
    const spot = phone || !held() ? null : cardOpen === "word" ? { x: parseFloat(host.style.left) || 0, top: parseFloat(host.style.top) || 0 }
      : (() => { const r = toPt(Card().open.el.getBoundingClientRect()); return { x: r.left, top: r.top }; })();
    if (spot) wordPinned = true;
    opened = s;
    if (Card().open) Card().close(true, true, true);
    dropPick(true);
    host.getAnimations().forEach((an) => an.cancel());
    host.replaceChildren(); cardOpen = false; openInfo = null;
    hideTip();
    if (!(word ? d.cards[key] : d.phrases && d.phrases[key])) {
      if (!d.partial) return 0;
      // Its card is in desk-data.js, still on its way: the eye is pressed now and the card opens
      // when the file lands, unless the visitor has moved on.
      // While it waits the eye breathes; if the file fails or takes past 8 s it lets go.
      if (dataFailed) { say("Couldn’t load this word."); return 0; }
      chip.classList.add("pressed", "waiting");
      chip.setAttribute("aria-busy", "true");
      live.textContent = `Loading ${line.text.slice(a, b)}…`;
      if (!pending) onData.push(() => { const p = pending; unwait(); if (p && curSel() === p && chip.classList.contains("pressed") && !cardOpen) sizePhone(lookUp(true)); });
      pending = s;
      clearTimeout(waitT);
      waitT = setTimeout(() => { if (pending) { unwait(); chip.classList.remove("pressed"); say("Still loading. Try again in a moment."); } }, 8000);
      return 0;
    }
    unwait();
    const box = boxOf(s);
    if (!word) return openPhrase(d, key, box, spot);
    const { info, senses } = heroSenses(d.cards[key], d.words[d.cards[key].word] || []);
    const inner = document.createElement("div");
    host.replaceChildren(inner);
    host.classList.remove("d-capped", "d-all", "d-grown");
    const o = Card().openWord({ senses, card: info, onPart: (p) => { select(line, p.range[0], p.range[1], true); lookUp(true); } }, {}, inner);
    if (!o) return 0;
    capBody(o);   // the part under the head that scrolls when the card is short of room
    cardOpen = "word";
    openInfo = { d, info, senses };
    chip.classList.add("pressed");
    // card.js zooms a card for the viewport; here it is the app's own size (1.0).
    const z = parseFloat(o.el.style.getPropertyValue("--z")) || 1;
    inner.style.zoom = 1 / z;
    const wb = winBox(line.win);
    // Under 1000 px the card starts 6 pt left of the article's text column (12 pt inside
    // Safari's edge), so no line shows a sliver of a character beside it; on a phone it
    // covers the column whole, 6 pt past it on the right too.
    // On a computer, a Safari card covers the article's column, 12 pt past it each side (the
    // quote box, 352 pt, with the same margin both sides), so its edges are clearly not the
    // box's, and its corners clear the characters under them (colSnap).
    const inSaf = line.win === safari;
    const art = phone || inSaf ? toPt(page.querySelector(".d-article").getBoundingClientRect()) : null;
    const w = phone ? (LW < 600 ? Math.round(art.right - art.left + 12) : 360) : inSaf && !safari.classList.contains("slim") ? Math.round(art.right - art.left + 24) : 360;
    o.el.style.width = w * z + "px";
    const h = Math.max(o.el.offsetHeight, o.content ? o.content.offsetHeight : 0) / z;
    let p;
    const room = info.chosen > 0 && senses.length > 1 && !info.grammar ? TIP_ROOM : 0;
    const m = room ? capMeasure(o, info, z) : null;
    // Without a pick, the least that's worth showing: the head and the first meaning.
    const m0 = m || capMeasure(o, info, z, true);
    if (phone) {
      p = { x: Math.round(art.left - 6), top: box.bottom + 8 + (chipBelow ? 22 : 0) };
      // Under the quote box, not over its bottom edge.
      if (box.host.classList.contains("d-sum")) p.top = Math.max(p.top, Math.ceil(toPt(box.host.getBoundingClientRect()).bottom + 8));
      // A phone's tip hangs under the card. Where the card's own bottom would put it under the
      // screen's edge, the card ends on its picked row, the tip just under it.
      p.top = clearTop(p.top, p.x, w, h);
      // The tip hangs right under its row: meanings under the pick go under it, with the note,
      // and scroll. Where even that puts the tip under the screen's edge, the meanings above
      // the pick fold too.
      if (m && LW < 600) {
        const fold = innerHeight - mac.getBoundingClientRect().top - 4 - TIP_UNDER;
        if (p.top + h > fold || m.after > 4) p.cap = Math.min(h, Math.max(m.min, Math.min(m.need, fold - p.top)));
      } else if (m) {
        // Wider (a tablet, a narrow browser window), the tip is beside its row: where the row
        // would start under the first screen's edge, the note goes under the meanings so the
        // row comes up into it.
        const fold = innerHeight - mac.getBoundingClientRect().top - 8;
        const rowB = p.top + h - m.pad - m.after;
        if (rowB > fold && m.min <= fold - p.top) p.cap = Math.min(h, Math.max(m.min, Math.min(m.need, Math.floor(fold - p.top))));
      }
    } else {
      p = line.win === msgs ? msgSpot(box, w, h, line, room, m ? m.need : 0, m0 ? m0.min : 0) : spotFor(box, w, h, line.win, room);
      // Even folded, the card wouldn't show its pick (or its first meaning) there: it opens
      // whole, above the line if that has room, else above it scrolling, else where it was.
      // Its top stays under the site's words and buttons.
      if (m0 && p.cap && p.cap < m0.min) {
        const above = box.top - (chipBelow ? 8 : 24);
        const xl = inSaf ? Math.min(p.x, Math.round(art.left - 12)) : p.x, xr = (inSaf ? Math.max(p.x, Math.round(art.left - 12)) : p.x) + w;
        // A Safari card stays under the toolbar (its address isn't cut).
        const roof = Math.max(56, inSaf ? Math.ceil(toPt(page.getBoundingClientRect()).top + GAP) : 0, ...keepOut().filter((r) => r.left < xr && r.right > xl && r.bottom <= box.top).map((r) => Math.ceil(r.bottom)));
        p = above - h >= roof ? { x: p.x, top: above - h } : above - roof >= m0.min ? { x: p.x, top: roof, cap: above - roof } : p;
      }
      if (inSaf) {
        p = colSnap(p, w, h, room, box);
        if (p.top > box.bottom) p.top = clearTop(p.top, p.x, w, p.cap || h);
        else if (p.top + (p.cap || h) <= box.top) p.top = clearBottom(p.top, p.x, w, p.cap || h);
        // Never over the toolbar: above its line it starts on the page's top and ends sooner
        // (capped), if that still shows its pick; else it opens under the line, capped.
        const sr = safRoof();
        if (p.top < sr) {
          const Ha = p.top + (p.cap || h) - sr, need = m0 ? m0.min : 120;
          const under = box.bottom + 8 + (chipBelow ? 22 : 0), sb0 = winBox(safari).bottom;
          const low = under < sb0 - 40 ? Math.min(viewH() - 12, sb0 - 10) : viewH() - 12;
          const u = clearTop(under, p.x, w, h);
          if (Ha >= need || Ha >= low - u) p = { ...p, top: sr, cap: Math.floor(Math.min(h, Ha)) < h ? Math.floor(Ha) : 0 };
          else p = { ...p, top: u, cap: low - u < h ? Math.floor(low - u) : 0 };
        }
        // Above its line, a top edge that would cut a line, or come closer than GAP to one,
        // moves down past it and the card ends where it did (capped), if that still shows its
        // pick.
        const H1 = p.cap || h;
        if (p.top + H1 <= box.top + 0.5) {
          const t2 = clearTop(p.top, p.x, w, H1);
          if (t2 > p.top && p.top + H1 - t2 >= (m0 ? m0.min : 120)) p = { ...p, top: t2, cap: Math.floor(p.top + H1 - t2) };
        }
        // Moved down past the screen's edge: it ends there and scrolls, if that still shows
        // its pick.
        // Inside Safari, it ends 10 pt inside its bottom edge, not on it or past it.
        const sb = winBox(safari).bottom, lim = p.top < sb - 40 && sb - 10 < viewH() - 12 + 16 ? Math.min(viewH() - 12, sb - 10) : viewH() - 12;
        if (p.top + (p.cap || h) > lim && lim - p.top >= (m ? m.min : 120)) p.cap = Math.floor(lim - p.top);
      }
    }
    if (spot) {
      // Where the pinned one stood: its top kept, unless that leaves less than its head and
      // first meaning on the screen; past the screen's bottom it scrolls.
      const top = Math.max(8, Math.min(spot.top, viewH() - 12 - Math.min(h, m0 ? m0.min : 120)));
      p = { x: Math.max(8, Math.min(spot.x, LW - 8 - w)), top };
      if (top + h > viewH() - 12) p.cap = Math.floor(viewH() - 12 - top);
    }
    let H = h;
    // A card short of room scrolls under its head, with or without a pick.
    const mc = p.cap ? m0 : null;
    if (p.cap && mc) H = applyCap(o, info, z, p.cap, mc, p.top);
    else host.classList.remove("d-capped");
    host.style.left = p.x + "px";
    host.style.top = p.top + "px";
    if (spot) tipSide = "any";
    else if (!phone) ({ H, top: p.top, x: p.x } = settle(o, info, z, p, w, H, h, m || m0, box, room && m ? info.chosen - 1 : -1));
    // Near its word over the reply, as it finally stands (capped, moved for its tip), it covers
    // the reply whole or not at all; else it opens again where it would without that spot.
    if (!phone && !spot && !noNear && p.side === "near" && line.win === msgs && moveCheck().bub({ left: p.x, right: p.x + w, top: p.top, bottom: p.top + H })) {
      noNear = true;
      try { return lookUp(animate); } finally { noNear = false; }
    }
    // Its edges keep 12 pt off a window's edge (not in the opening, whose beats are fixed).
    if (!phone && !spot && !playing) {
      const ix = room && m ? info.chosen - 1 : -1, row = ix >= 0 && tipSide !== "none" ? o.el.querySelector(`.lc-row[data-i="${ix}"]`) : null;
      const rr = row && visible(row) ? toPt(row.getBoundingClientRect()) : null;
      const dy = edgeShift({ left: p.x, right: p.x + w, top: p.top, bottom: p.top + H }, rr ? (rr.top + rr.bottom) / 2 : null);
      if (dy) { p.top += dy; host.style.top = p.top + "px"; }
    }
    const ox = Math.max(16, Math.min(w - 16, (box.left + box.right) / 2 - p.x));
    const oy = Math.max(16, Math.min(H - 16, (box.top + box.bottom) / 2 - p.top));
    host.style.transformOrigin = p.x > box.right ? `0 ${oy}px` : p.top < box.top ? `${ox}px 100%` : `${ox}px 0`;
    pinWord(o, inner);
    if (animate && !reduce) {
      // The glass comes in quickly (slow, over white, it reads as a grey slab); the words follow.
      // In a pinned one's place it only fades in.
      if (!spot) host.animate([{ transform: "scale(.95)" }, { transform: "none" }], { duration: 350, easing: EASE });
      for (const c of cardLayers(o.el)) {
        const glass = c.classList.contains("lc-glass");
        c.animate([{ opacity: 0 }, { opacity: 1 }], { duration: glass ? 200 : 330, delay: glass ? 0 : 40, easing: EASE, fill: "backwards" });
      }
    }
    if (info.chosen > 0 && senses.length > 1 && !info.grammar) pick(o, info.chosen - 1, animate && !reduce ? 300 : 0);
    live.textContent = `${info.word}: ${info.meaning}`;
    return H;
  }
  // MARK: A capped card. Short of room, the card keeps its head (the word, its pinyin, the
  // meaning in this sentence) and only what's under it scrolls: the meanings, then the note.
  // It ends after a whole row, never through one. What gives way, in order: the note (it goes
  // under the meanings), then the meanings above the pick; past that the card opens elsewhere
  // (lookUp). A card without a pick keeps at least its first meaning.
  const TIP_UNDER = 37;     // the phone's tip under the card: its gap, arrow and height
  function capBody(o) {
    const v = o.el.querySelector(".lc-content > .lc-v.m");
    if (!v) return null;
    let body = v.querySelector(":scope > .d-body");
    if (body) return body;
    body = document.createElement("div");
    body.className = "lc-v m d-body";
    while (v.children[1]) body.append(v.children[1]);
    v.append(body);
    body.addEventListener("scroll", () => maskBody(body), { passive: true });
    return body;
  }
  // Show All (or Show Fewer): the folded meanings come back with the rest, and the picked row
  // stays where it was, its tip with it, as the rows open around it; the fades follow. A card
  // that would grow past the screen's edge stops there and scrolls under its head. Read in the
  // capture phase, before card.js adds the rows.
  host.addEventListener("click", (e) => {
    const more = e.target.closest(".lc-more"), el = host.querySelector(".lc-card");
    if (!more || !el || cardOpen !== "word") return;
    host.classList.toggle("d-all");
    const row = openInfo && el.querySelector(`.lc-row[data-i="${openInfo.info.chosen - 1}"]`);
    const y0 = row ? row.getBoundingClientRect().top : 0, t0 = performance.now(), body = capBody({ el });
    const pad = body ? el.getBoundingClientRect().bottom - body.getBoundingClientRect().bottom : 0;
    const follow = () => {
      if (host.querySelector(".lc-card") !== el || !body) return;
      if (!phone && !host.classList.contains("d-capped") && !host.classList.contains("d-grown")) {
        const c = toPt(el.getBoundingClientRect()), limit = viewH() - 12;
        if (c.bottom > limit) {
          host.classList.add("d-grown");
          body.style.maxHeight = Math.max(80, Math.floor(limit - toPt(body.getBoundingClientRect()).top - pad)) + "px";
        }
      }
      if (host.classList.contains("d-capped") || host.classList.contains("d-grown")) {
        if (row && row.isConnected) {
          body.scrollTop += row.getBoundingClientRect().top - y0;
          // Kept whole in view, if staying put would leave it under the bottom edge.
          const over = row.getBoundingClientRect().bottom - (body.getBoundingClientRect().bottom - 2);
          if (over > 0) body.scrollTop += over;
        }
        maskBody(body);
      }
      if (performance.now() - t0 < 700) requestAnimationFrame(follow);
      else if (phone) sizePhone(el.offsetHeight);
    };
    requestAnimationFrame(follow);
  }, true);
  // The bottom edge fades over a row's padding while there's more below; the top, once
  // scrolled.
  function maskBody(body) {
    const below = body.scrollHeight - body.clientHeight - body.scrollTop > 1, above = body.scrollTop > 1;
    const m = !below && !above ? "" : `linear-gradient(to bottom, ${above ? "transparent" : "#000"}, #000 ${above ? 12 : 0}px, #000 calc(100% - ${below ? 6 : 0}px), ${below ? "transparent" : "#000"})`;
    body.style.webkitMaskImage = m; body.style.maskImage = m;
  }
  const visible = (el) => el.getClientRects().length > 0;
  // The heights (pt) of the card down to and with its picked row: as it is with the note
  // moved under (`need`), and with every meaning above the pick folded too (`min`).
  // `any`: a card without a pick measures to its first meaning instead.
  const anchorRow = (o, info, any) => o.el.querySelector(`.lc-row[data-i="${info.chosen - 1}"]`) || (any ? [...o.el.querySelectorAll(".lc-list > .lc-row[data-i]")].find(visible) : null);
  function capMeasure(o, info, z, any) {
    const body = capBody(o);
    const picked = anchorRow(o, info, any);
    if (!body || !picked) return null;
    const was = host.classList.contains("d-capped");
    host.classList.remove("d-capped");
    // What the card shows under its picked row as it is (more meanings, Show All).
    const after = o.el.getBoundingClientRect().bottom - picked.getBoundingClientRect().bottom - (o.el.getBoundingClientRect().bottom - body.getBoundingClientRect().bottom);
    host.classList.add("d-capped");
    const c = o.el.getBoundingClientRect(), pb = picked.getBoundingClientRect().bottom, br = body.getBoundingClientRect();
    const pad = c.bottom - br.bottom;
    const need = pb - c.top + pad;
    let fold = 0;
    for (const r of o.el.querySelectorAll(".lc-list > .lc-row[data-i]")) {
      if (r === picked) break;
      if (visible(r)) fold += r.getBoundingClientRect().height;
    }
    if (!was) host.classList.remove("d-capped");
    return { need: Math.ceil(need), min: Math.ceil(need - fold), pad, bodyTop: br.top - c.top, after, picked };
  }
  function applyCap(o, info, z, cap, m, top) {
    host.classList.add("d-capped");
    const body = capBody(o);
    const picked = m.picked;
    o.el.querySelectorAll(".d-fold").forEach((r) => r.classList.remove("d-fold"));
    body.style.maxHeight = "none";
    const avail = cap - m.bodyTop - m.pad;
    const rel = (el) => el.getBoundingClientRect().bottom - body.getBoundingClientRect().top;
    // The meanings above the pick fold, the farthest first, until the pick fits.
    for (const r of o.el.querySelectorAll(".lc-list > .lc-row[data-i]")) {
      if (r === picked || rel(picked) <= avail + 0.5) break;
      if (visible(r)) r.classList.add("d-fold");
    }
    // A reading left with no meaning under it folds too.
    o.el.querySelectorAll(".lc-list > .lc-reading").forEach((r) => {
      let n = r.nextElementSibling;
      while (n && !visible(n)) n = n.nextElementSibling;
      if (!n || !n.matches(".lc-row[data-i]")) r.classList.add("d-fold");
    });
    const pb = rel(picked);
    const ends = [...body.querySelectorAll(".lc-row, .lc-note-wrap")].filter(visible).map(rel).filter((b) => b <= avail + 0.5 && b >= pb - 0.5);
    let end = ends.length ? Math.max(...ends) : pb;
    // Past the last row, the empty gap before what follows (up to 8 pt) shows too: the fade
    // goes over that, not over the row.
    const next = [...body.querySelectorAll(".lc-row, .lc-note, .lc-reading, .lc-divider, .lc-label")].filter(visible)
      .map((el) => el.getBoundingClientRect().top - body.getBoundingClientRect().top).filter((t) => t > end - 0.5);
    const room = Math.max(0, Math.min(8, (next.length ? Math.min(...next) : end + 8) - end));
    // Its bottom edge doesn't land a few points off a window's edge: it lines up with that
    // edge (inside the empty gap), or ends a row sooner.
    const edges = phone ? [] : wins.flatMap((w2) => { const b2 = winBox(w2); return [b2.top, b2.bottom]; });
    const near = (e) => edges.find((y) => Math.abs(top + m.bodyTop + e + m.pad - y) < 12 && Math.abs(top + m.bodyTop + e + m.pad - y) > 0.5);
    let pick = null;
    for (const base of [end, ...ends.filter((b) => b < end - 0.5).sort((a, b) => b - a)]) {
      const e0 = Math.min(avail, base + (base === end ? room : 0));
      const y = near(e0);
      if (y == null) { pick = e0; break; }
      const e1 = y - top - m.bodyTop - m.pad;
      if (e1 >= base - 0.5 && e1 <= base + room + 0.5 && e1 <= avail + 0.5) { pick = e1; break; }
    }
    end = pick == null ? Math.min(avail, end + room) : pick;

    body.style.maxHeight = end * z + "px";

    body.scrollTop = 0;
    maskBody(body);
    return Math.round(m.bodyTop + end + m.pad);
  }

  // Last touches on a computer. The card's edges go between lines, so no character shows cut;
  // the tip is on the screen and doesn't straddle a window's top or bottom edge. The card
  // may move a few points along its side of the line, or end sooner (capped: the note goes
  // under the meanings and meanings above the pick fold, so the pick moves up). Failing all,
  // it stays where it was.
  function settle(o, info, z, p, w, H0, h, m, box, idx) {
    const text = textRects();
    const under = p.top >= box.bottom - 0.5, above = p.top + H0 <= box.top + 0.5;
    const inSaf = box.host && box.host.closest(".d-win") === safari;
    const lo = inSaf ? Math.min(p.top, Math.max(56, safRoof())) : Math.min(p.top, 56), hi = Math.max(p.top + H0, viewH() - 12);
    const rowMid = () => {
      const r = idx >= 0 && o.el.querySelector(`.lc-row[data-i="${idx}"]`);
      if (!r || !visible(r)) return null;
      const a = r.getBoundingClientRect(), c = o.el.getBoundingClientRect();
      return (a.top + a.bottom) / 2 - c.top;
    };
    // The side the tip goes on there: its right, else its left (mirrored), where it is on the
    // screen and lies across no window's edge, top, bottom or side. An edge under the other
    // window doesn't show. Neither: no side (it doesn't show).
    const sideOK = (y, x0) => {
      const x1 = x0 + TIP_ROOM, y0 = y - 12.5, y1 = y + 12.5;
      for (const win of wins) {
        const b = winBox(win), ob = winBox(win === safari ? msgs : safari), over = keyWin !== win;
        const hid = (x, yy) => over && x > ob.left + 3 && x < ob.right - 3 && yy > ob.top + 3 && yy < ob.bottom - 3;
        if (b.right > x0 && b.left < x1) for (const e of [b.top, b.bottom]) {
          if (e <= y0 || e >= y1) continue;
          if (hid(Math.max(x0, b.left), e) && hid(Math.min(x1, b.right), e)) continue;
          return false;
        }
        if (b.bottom > y0 && b.top < y1) for (const e of [b.left, b.right]) {
          if (e <= x0 + 1 || e >= x1 - 1) continue;
          if (hid(e, Math.max(y0, b.top)) && hid(e, Math.min(y1, b.bottom))) continue;
          return false;
        }
      }
      return true;
    };
    // `strict`: on the right too, only where its pill keeps clear of text (tipFit). On the
    // left it goes only on a clear spot, always.
    const TO = tipObstacles(), PW = TIP_ROOM - TIP.gap - TIP.arrow;
    const tipOK = (top, mid, x, left, strict) => {
      if (mid == null) return "any";
      if (left === "hide") return "none";
      const y = top + mid;
      if (y - 16 < 4 || y + 16 > viewH() - 4) return null;
      if (x + w + TIP_ROOM <= tipR() + 0.5 && sideOK(y, x + w) && (!strict || tipFit(y, x + w + TIP.gap + TIP.arrow, x + w + TIP_ROOM, false, TO) != null)) return "right";
      if (left && x - TIP_ROOM >= 8 && sideOK(y, x - TIP_ROOM) && tipFit(y, x - TIP_ROOM, x, true, TO) != null) return "left";
      return null;
    };
    // A line just over or under the card's edge (closer than GAP) counts against a spot too.
    const near = (top, H, x) => text.filter((r) => r.right > x + 1 && r.left < x + w - 1 && ((r.top < top - 0.5 && r.bottom > top - GAP - 0.5) || (r.bottom > top + H + 0.5 && r.top < top + H + GAP + 0.5))).length;
    const cuts = (top, H, x = p.x) => cutsText({ left: x, right: x + w, top, bottom: top + H }, text, true) + (near(top, H, x) ? 0.5 : 0);
    const shifts = [0];
    for (let k = 1; k <= 36; k++) shifts.push(k, -k);
    const caps = [null];
    if (m) for (let c = Math.min(H0, m.need); c >= m.min - 0.5; c -= 6) caps.push(c);
    const restore = () => {
      if (p.cap && m) applyCap(o, info, z, p.cap, m, p.top);
      else { host.classList.remove("d-capped"); o.el.querySelectorAll(".d-fold").forEach((r) => r.classList.remove("d-fold")); }
    };
    // Every spot in turn, each height: the first that cuts nothing and has its tip a place
    // wins; else the one with its tip placed that cuts the fewest characters.
    let best = null;
    // A Messages card that opened clear of the windows' edges stays so as it moves.
    const edge0 = !inSaf && edgeClear({ left: p.x, right: p.x + w, top: p.top, bottom: p.top + H0 });
    // Nor, from Messages, does it come to cut a message (the reply it covers whole or not).
    const MK = inSaf ? null : moveCheck(), bub0 = MK ? MK.bub({ left: p.x, right: p.x + w, top: p.top, bottom: p.top + H0 }) : 0;
    const tryAll = (xs, left, strict) => {
      for (const c of caps) {
        if (c == null) restore();
        const H = c == null ? H0 : applyCap(o, info, z, c, m, p.top);
        const mid = rowMid();
        // Above its line, a shorter card keeps its bottom edge where it was.
        const base = above ? p.top + H0 - H : p.top;
        for (const dx of xs) for (const sh of shifts) {
          const top = base + sh, x = p.x + dx;
          if (sh && (under ? top < box.bottom + 4 : above ? top + H > box.top - 4 : true)) continue;
          if (top < lo || top + H > hi) continue;
          if (dx && !sideways(x, top, H)) continue;
          if (!inSaf && edge0 && !edgeClear({ left: x, right: x + w, top, bottom: top + H })) continue;
          if (MK && MK.bub({ left: x, right: x + w, top, bottom: top + H }) > bub0) continue;
          const side = tipOK(top, mid, x, left, strict);
          if (!side) continue;
          const n = cuts(top, H, x);
          if (!n) return { H, top, x, side, c };
          if (!best || n < best.n) best = { H, top, x, side, c, n };
        }
      }
      return null;
    };
    function farTip() {
      const win = box.host && box.host.closest(".d-win"), wb = win ? winBox(win) : null;
      const sb = inSaf ? winBox(safari).bottom : 0;
      const lim = inSaf && sb - 10 < viewH() - 12 + 16 ? Math.min(viewH() - 12, sb - 10) : viewH() - 12;
      const roof = inSaf ? Math.max(56, safRoof()) : 56;
      const ko2 = keepOut(), hb = box.host ? toPt(box.host.getBoundingClientRect()) : box;
      const uTop = box.bottom + 8 + (chipBelow ? 22 : 0), aBot = box.top - (chipBelow ? 8 : 24);
      let res = null;
      for (const c of caps) {
        if (c == null) restore();
        const H = c == null ? H0 : applyCap(o, info, z, c, m, p.top);
        const mid = rowMid();
        if (mid == null) continue;
        for (let top = Math.ceil(roof); top + H <= Math.max(lim, viewH() - 12) + 0.5; top += 2) {
          const isUnder = top >= uTop - 0.5, isAbove = top + H <= aBot + 0.5;
          if (!isUnder && !isAbove) continue;
          // Under its line it may hang past Safari's bottom edge onto the black, as a phrase
          // card may (scored a little lower), its edges 12 pt clear of that edge.
          const past = inSaf && isUnder && top + H > lim + 0.5;
          if ((top + H > lim + 0.5 && !past) || top + H > viewH() - 12 + 0.5) continue;
          if (past && (Math.abs(top + H - sb) < 12 || Math.abs(top - sb) < 12)) continue;
          // A Messages card stays in or off its window as it was, not across its title bar.
          if (!inSaf && wb && top < wb.top + 44 && top + H > wb.top) continue;
          const d = Math.abs(top - p.top) + (c == null ? 0 : 30) + (isUnder !== under ? 24 : 0) + (past ? 60 : 0);
          if (res && d >= res.d) continue;
          const r = { left: p.x, right: p.x + w, top, bottom: top + H };
          if (r.left < hb.right + 4 && r.right > hb.left - 4 && r.top < hb.bottom + 4 && r.bottom > hb.top - 4) continue;
          if (ko2.some((k) => k.left < r.right && k.right > r.left && k.top < r.bottom && k.bottom > r.top)) continue;
          const side = tipOK(top, mid, p.x, true, true);
          if (!side || side === "any") continue;
          if (cuts(top, H, p.x)) continue;
          if (MK && MK.bub(r) > bub0) continue;
          res = { H, top, x: p.x, side, c, d };
        }
      }
      return res;
    }
    // A Messages card may also move sideways along its line, where it cuts no row of either
    // window and stays clear of the site's words and its selection, to give its tip a place.
    const ko = keepOut();
    const sideways = (x, top, H) => {
      if (x < 12 || x + w > LW - 12) return false;
      const c = { left: x, right: x + w, top, bottom: top + H };
      const hit = (r) => r.left < c.right && r.right > c.left && r.top < c.bottom && r.bottom > c.top;
      return !ko.some(hit) && !hit(box) && !cutsRow(c, text);
    };
    // First where the tip's pill lies on no text; on the right, then on a clear spot on the
    // left, then (a Messages card) moved sideways. Else the card goes where its edges are
    // clean and shows no tip: the blue row and its check still mark the pick.
    let found = tryAll([0], false, true) || tryAll([0], true, true);
    const xs = [];
    if (!found && box.host && box.host.closest(".d-win") === msgs) {
      for (let k = 4; k <= 200; k += 4) xs.push(k, -k);
      found = tryAll(xs, false, true) || tryAll(xs, true, true);
    }
    // Still no clean spot for the tip near where it was: anywhere along its column, under the
    // line or above it, at each height, where it cuts nothing, keeps to the window and the
    // screen and off the site's words, and its picked row lands where the tip lies on nothing
    // (beside the page under the rail, say). The nearest such spot wins; only with none does
    // the card go where its tip can't show.
    if (!found && idx >= 0) {
      const far = farTip();
      if (far) { found = far; if (far.c == null) restore(); else applyCap(o, info, z, far.c, m, far.top); }
    }
    if (!found) found = tryAll([0], "hide");
    if (!found && best) { found = best; if (found.c == null) restore(); else applyCap(o, info, z, found.c, m, p.top); }
    if (found) { host.style.top = found.top + "px"; host.style.left = found.x + "px"; tipSide = found.side; return found; }
    restore();
    tipSide = idx >= 0 ? "none" : "any";
    return { H: H0, top: p.top, x: p.x };
  }

  // A phrase card's word rows: where each ends, from the card's top (pt), unscrolled.
  const PEND = 4;           // what shows past a capped phrase card's last whole row
  function phraseRows(o) {
    if (o.scroll) o.scroll.scrollTop = 0;
    // (It may be mid pop-in, scaled: the offsets are read unscaled.)
    const c = (o.content || o.el), t = c.getBoundingClientRect().top, k = c.getBoundingClientRect().height / (c.offsetHeight || 1) || 1;
    return [...o.el.querySelectorAll(".lc-rows .lc-row")].filter(visible).map((r) => (r.getBoundingClientRect().bottom - t) / k);
  }
  // Last look at a phrase card on a computer: capped, it ends after a whole row and shows one
  // at least, its head whole; in Safari it starts under the page's top. Where it is now can't
  // do that, it goes under its line or above it, whichever shows more (whole first), its edges
  // between lines.
  function phraseFix(o, p, box, w, line, rows) {
    const full = o.content ? o.content.offsetHeight : 0;
    if (!rows || !rows.length || !full) return p;
    const inSaf = line.win === safari, roof = inSaf ? safRoof() : 56, floor = viewH() - 12;
    const need = Math.min(full, Math.ceil(rows[0] + PEND));
    const fit = (avail) => { if (avail >= full - 0.5) return full; let e = 0; for (const b of rows) if (b + PEND <= avail + 0.5) e = b + PEND; return Math.ceil(e); };
    const T = textRects();
    const clean = (t, H, x) => !cutsText({ left: x, right: x + w, top: t, bottom: t + H }, T) && !T.some((r) => r.right > x + 1 && r.left < x + w - 1 && ((r.top < t - 0.5 && r.bottom > t - GAP - 1) || (r.bottom > t + H + 0.5 && r.top < t + H + GAP + 1)));
    const H0 = Math.min(full, p.cap || o.maxH || full);
    const wasAbove = p.top + H0 <= box.top + 0.5;
    const H1 = fit(H0);
    const cur = { top: wasAbove ? p.top + H0 - H1 : p.top, H: H1 };
    // Messages: only ended after a whole row (where it has room for one), its edges clean.
    if (!inSaf) {
      for (const H of [full, ...rows.map((r) => Math.ceil(r + PEND)).filter((v) => v >= need && v < full).reverse()]) {
        if (H > H0 + 0.5) continue;
        const t = wasAbove ? p.top + H0 - H : p.top;
        if (clean(t, H, p.x)) return { ...p, top: t, cap: H < full ? H : 0 };
      }
      return p;
    }
    if (H1 >= need && cur.top >= roof - 0.5 && cur.top + H1 <= floor + 0.5 && clean(cur.top, H1, p.x)) return { ...p, top: cur.top, cap: H1 < full ? H1 : 0 };
    const under = box.bottom + 8 + (chipBelow ? 22 : 0), above = box.top - (chipBelow ? 8 : 24);
    const sb = winBox(line.win).bottom;
    const lowU = inSaf && under < sb - 40 ? Math.min(sb - 10, floor) : floor;
    const x = p.x, cands = [];
    // Each height it can end at (whole, or after a row), tallest first; under its line, its
    // top edge moves down past a line it would cut; above, its bottom edge moves up.
    const Hs = [full, ...rows.map((r) => Math.ceil(r + PEND)).filter((v) => v >= need && v < full).reverse()];
    const scan = (lo, hi, down, side) => {
      for (const H of Hs) {
        if (down) { for (let t = lo; t + H <= hi; t++) if (clean(t, H, x)) return { top: t, H, side }; }
        else for (let t = hi - H; t > lo - 1; t--) { const u = Math.max(lo, t); if (clean(u, H, x)) return { top: u, H, side }; }
      }
      return null;
    };
    for (const c of [scan(under, lowU, true, 0), scan(roof, above, false, 1)]) if (c) cands.push(c);
    // Or under it, past Safari's bottom edge onto the black, where that shows clearly more
    // (a row more than the best inside).
    if (lowU < floor) { const c = scan(under, floor, true, 2); if (c) cands.push(c); }
    if (!cands.length) {
      // Nothing clean: under the roof and on the screen, the spot that cuts the fewest
      // characters, then shows the most.
      const bad = (t, H) => cutsText({ left: x, right: x + w, top: t, bottom: t + H }, T, true) + (clean(t, H, x) ? 0 : 0.5);
      let fb = null;
      for (const H of Hs) {
        for (let t = roof; t + H <= above; t++) { const n = bad(t, H); if (!fb || n < fb.n || (n === fb.n && H > fb.H)) fb = { top: t, H, n, side: 1 }; }
        for (let t = under; t + H <= floor; t++) { const n = bad(t, H); if (!fb || n < fb.n || (n === fb.n && H > fb.H)) fb = { top: t, H, n, side: 2 }; }
      }
      if (fb) cands.push(fb);
    }
    const score = (c) => (c.H >= full ? 1e4 : 0) + c.H - (c.side === 2 ? 60 : 0);
    const best = cands.sort((a, b) => score(b) - score(a) || a.side - b.side)[0];
    if (!best) return { ...p, top: Math.max(roof, cur.top), cap: H1 < full ? H1 : 0 };
    return { ...p, top: best.top, cap: best.H < full ? best.H : 0 };
  }
  // "Picked from context" shows beside a word's picked meaning once its row opens. Where most
  // of a phrase card's rows would have the tip beside them lie on something (Safari's rail, a
  // window's edge), the card goes where they wouldn't, if such a spot is as clean as the rest
  // ask: under its line or above it, ending after a whole row, its edges between lines, off
  // the site's words and its selection. Taller wins where the tip fits as well.
  function phraseTip(o, p, box, w, line, rows) {
    const full = o.content ? o.content.offsetHeight : 0;
    if (!rows || !rows.length || !full) return p;
    const T = tipObstacles(), TT = textRects(), ko = keepOut();
    const inSaf = line.win === safari, roof = inSaf ? safRoof() : 56, floor = viewH() - 12;
    const need = Math.min(full, Math.ceil(rows[0] + PEND));
    const H0 = Math.min(full, p.cap || o.maxH || full);
    const from = Math.max(0, rows[0] - 44);
    const cov = (top, H) => {
      const c = { left: p.x, right: p.x + w, top, bottom: top + H };
      let n = 0, k = 0;
      for (let y = top + from; y <= top + H - 14; y += 6) { k++; if (tipClean(c, y, T)) n++; }
      return k ? n / k : 0;
    };
    const c0 = cov(p.top, H0);
    if (c0 >= 0.95) return p;
    const hb = box.host ? toPt(box.host.getBoundingClientRect()) : box;
    const edges = wins.flatMap((w2) => { const b2 = winBox(w2); return b2.right > p.x && b2.left < p.x + w ? [b2.top, b2.bottom] : []; });
    const clean = (t, H) => {
      const x = p.x, c = { left: x, right: x + w, top: t, bottom: t + H };
      if (c.left < hb.right + 4 && c.right > hb.left - 4 && c.top < hb.bottom + 4 && c.bottom > hb.top - 4) return false;
      if (ko.some((k) => k.left < c.right && k.right > c.left && k.top < c.bottom && k.bottom > c.top)) return false;
      // Its top and bottom edges don't land a few points off a window's top or bottom edge.
      if (edges.some((e) => Math.abs(c.top - e) < 12 || Math.abs(c.bottom - e) < 12)) return false;
      if (!inSaf) { const wb = winBox(msgs); if (t < wb.top + 44 && t + H > wb.top) return false; if (cutsRow(c, TT)) return false; }
      return !cutsText(c, TT) && !TT.some((r) => r.right > x + 1 && r.left < x + w - 1 && ((r.top < t - 0.5 && r.bottom > t - GAP - 1) || (r.bottom > t + H + 0.5 && r.top < t + H + GAP + 1)));
    };
    const Hs = [full, ...rows.map((r) => Math.ceil(r + PEND)).filter((v) => v >= need && v < full).reverse()].filter((v) => v <= innerHeight * 0.8);
    const under = box.bottom + 8 + (chipBelow ? 22 : 0), above = box.top - (chipBelow ? 8 : 24);
    const sb = winBox(line.win).bottom;
    const lowU = inSaf && under < sb - 40 ? Math.min(sb - 10, floor) : floor;
    const score = (cv, H) => cv * 1000 + Math.min(H, 400) * 0.5;
    let best = { top: p.top, H: H0, s: score(c0, H0), cv: c0 };
    // Past Safari's bottom edge onto the black too, as phraseFix may put it, scored a little lower.
    const ranges = [[under, lowU, 0], [roof, above, 0]];
    if (lowU < floor) ranges.push([under, floor, 60]);
    for (const H of Hs) for (const [lo, hi, pen] of ranges) {
      for (let t = Math.ceil(lo); t + H <= hi + 0.5; t += 2) {
        if (score(1, H) - pen - 1.5 * (lo === roof ? Math.max(0, hi - (t + H)) : t - lo) <= best.s && lo !== roof) break;
        const cv = cov(t, H);
        if (cv < c0 + 0.15) continue;
        // Close to its line: under it, the nearer the better; above, its bottom near the line.
        const sc = score(cv, H) - pen - 1.5 * (lo === roof ? hi - (t + H) : t - lo);
        if (sc <= best.s || !clean(t, H)) continue;
        best = { top: t, H, s: sc, cv };
      }
    }
    if (best.top === p.top && best.H === H0) return p;
    return { ...p, top: best.top, cap: best.H < full ? best.H : 0 };
  }
  // A Messages phrase card: where it shows at least its first row whole, if such a spot cuts
  // nothing; else where it went before (phraseFix then ends it after a whole row, if it can).
  function msgPhrase(box, w, h, line, need) {
    const p = msgSpot(box, w, h, line, 0, 0, Math.min(h, 160), true);
    if (!p.cap || p.cap >= need) return p;
    const q = msgSpot(box, w, h, line, 0, 0, need, true), H = q.cap || h;
    const c = { left: q.x, right: q.x + w, top: q.top, bottom: q.top + H }, T = textRects();
    return H >= need && !cutsText(c, T) && !cutsRow(c, T) && !nearAny(c, T) ? q : p;
  }
  // A phrase card is card.js's floating one, placed where a word card would go.
  function openPhrase(d, key, box, spot) {
    const ph = d.phrases && d.phrases[key];
    if (!ph) return 0;
    const s = mac.getBoundingClientRect();
    const o = Card().openPhrase({ phrase: ph, words: d.words }, { left: s.left + box.left, right: s.left + box.right, top: s.top + box.top, bottom: s.top + box.bottom });
    if (!o) return 0;
    cardOpen = "phrase";
    chip.classList.add("pressed");
    o.keepFor = ".d-chip";
    o.el.classList.add("d-card");
    const line = curSel().line;
    // In Safari it covers the article's column, as a word card does; in a narrow Safari too
    // (the column wider than a card there), so its sides never cut a line.
    // On a phone it lines up with the column as a word card does, so its edges cut no line.
    const art = toPt(page.querySelector(".d-article").getBoundingClientRect());
    const w = phone ? (LW < 600 ? Math.round(art.right - art.left + 12) : 360) : line.win === safari ? Math.round(art.right - art.left + 24) : 390;
    o.maxH = innerHeight * 0.8;
    o.zoom = 1; o.el.style.setProperty("--z", 1);
    o.width = w; o.el.style.width = w + "px";
    const h = Math.max(o.content ? o.content.offsetHeight : 0, 200);
    // Its rows, top to bottom: capped, it ends after a whole one, and shows the first at least.
    const pr = phone ? null : phraseRows(o), need1 = pr && pr.length ? Math.min(h, Math.ceil(pr[0] + PEND)) : Math.min(h, 160);
    let p = phone ? { x: Math.round(art.left - 6), top: box.host.classList.contains("d-sum") ? Math.max(box.bottom + 8, Math.ceil(toPt(box.host.getBoundingClientRect()).bottom + 8)) : box.bottom + 8 }
      : line.win === msgs ? msgPhrase(box, w, Math.min(h, o.maxH), line, need1) : spotFor(box, w, Math.min(h, o.maxH), line.win);
    if (phone) { p.top += chipBelow ? 22 : 0; p.top = clearTop(p.top, p.x, w, Math.min(h, o.maxH)); }
    // Its edges go between lines, not through one.
    if (!phone && line.win === safari) {
      const H = Math.min(h, p.cap || o.maxH);
      p = colSnap(p, w, H, 0, box);
      if (p.top > box.bottom) p.top = clearTop(p.top, p.x, w, H);
      else if (p.top + H <= box.top) p.top = clearBottom(p.top, p.x, w, H);
      // Moved down past the screen's edge: it ends there and scrolls.
      if (p.top + H > viewH() - 12) p.cap = Math.max(160, Math.floor(viewH() - 12 - p.top));
    }
    // As a word card: it moves a few points, or ends sooner, so no character shows cut.
    if (!phone) {
      const T = textRects(), H0 = Math.min(h, p.cap || o.maxH), under = p.top >= box.bottom - 0.5;
      // Beside its selection it may move up or down freely, off the selection.
      const side = p.x >= box.right - 0.5 || p.x + w <= box.left + 0.5;
      const cut = (t, H) => cutsText({ left: p.x, right: p.x + w, top: t, bottom: t + H }, T) ||
        T.some((r) => r.right > p.x + 1 && r.left < p.x + w - 1 && ((r.top < t - 0.5 && r.bottom > t - GAP - 1) || (r.bottom > t + H + 0.5 && r.top < t + H + GAP + 1)));
      if (cut(p.top, H0)) {
        let best = null;
        for (let H = H0; H >= Math.min(H0, Math.max(160, need1)) && !best; H -= 8)
          for (let k = 0; k <= 36 && !best; k++) for (const sg of k ? [1, -1] : [1]) {
            const t = p.top + sg * k;
            if (!side && (under ? t < box.bottom + 4 : t + H > box.top - 4)) continue;
            if (t < (line.win === safari ? safRoof() : 56) || t + H > Math.max(viewH() - 12, p.top + H0)) continue;
            if (!cut(t, H)) { best = { t, H }; break; }
          }
        if (best) { p.top = best.t; if (best.H < H0 || p.cap) p.cap = best.H; }
      }
    }
    if (!phone) p = phraseFix(o, p, box, w, line, pr);
    if (!phone && !spot) p = phraseTip(o, p, box, w, line, pr);
    // card.js sized it at its own zoom; at 1.0 it is shorter, so its height follows now.
    if (p.cap) o.maxH = p.cap;
    o.el.classList.toggle("d-pcap", !phone && !!p.cap);
    if (o.scroll) o.scroll.addEventListener("scroll", () => o.el.classList.toggle("d-pscr", o.scroll.scrollTop > 1), { passive: true });
    if (o.height) o.height.set(Math.min(o.content.offsetHeight, o.maxH), false);
    if (spot) {
      const H = Math.min(o.content.offsetHeight, o.maxH);
      p = { x: Math.max(8, Math.min(spot.x, LW - 8 - w)), top: Math.max(8, Math.min(spot.top, viewH() - 12 - Math.min(H, need1))) };
      if (p.top + H > viewH() - 12) { o.maxH = Math.floor(viewH() - 12 - p.top); o.el.classList.add("d-pcap"); if (o.height) o.height.set(o.maxH, false); }
      o.movedTo = { x: s.left + p.x, y: s.top + p.top }; o.wasMoved = true;
    }
    // A word's meanings opened in it make it taller: it grows to the screen's bottom edge, not
    // past it, and scrolls from there.
    // Its edges keep 12 pt off a window's edge, as a word card's do.
    if (!phone && !spot) p.top += edgeShift({ left: p.x, right: p.x + w, top: p.top, bottom: p.top + Math.min(o.content.offsetHeight, o.maxH) });
    if (!phone) o.maxH = Math.min(o.maxH, Math.floor(viewH() - 12 - p.top));
    o.el.style.left = s.left + p.x + "px";
    o.el.style.bottom = ""; o.el.style.top = s.top + p.top + "px";
    // One pin for the hero's cards: a phrase card's is the word card's.
    // The hero has its own pin, unpinned on load whatever the demo further down left in
    // sessionStorage (card.js reads it): a phrase card follows it, and pinning one pins the
    // hero's word cards too. A phone's card has no Pin, as its word card has none.
    const pinB = o.el.querySelector(".lc-pin"), xB = o.el.querySelector(".lc-close"), bar = o.el.querySelector(".lc-actions");
    if (pinB) {
      if (Card().pinned !== wordPinned) pinB.click();
      pinB.addEventListener("click", () => { wordPinned = Card().pinned; pinTouched = true; if (xB) xB.hidden = !wordPinned; });
      if (phone) { pinB.remove(); slotFor(o.el); }
    }
    // The keyboard meets the header's buttons before the words, as they read; the close
    // button only while it shows (pinned). Closed with it, focus goes back to the eye.
    if (o.scroll && bar) { if (xB) o.el.insertBefore(xB, o.scroll); o.el.insertBefore(bar, o.scroll); }
    if (xB) { xB.hidden = !Card().pinned || phone; xB.addEventListener("click", () => { cardOpen = false; chip.classList.remove("pressed"); refocus(); }); }
    // A word's meanings opening low in a capped card: it scrolls them into view (S2).
    if (o.scroll) o.el.addEventListener("click", (e) => { const b = e.target.closest(".lc-wordrow"); if (b) showOpened(o, b); });
    if (ph.translation) live.textContent = ph.translation;
    // A word's meanings opened in it show which one the sentence picked, as a word card does.
    pick(o, -1, 0, () => { const t = o.pickTarget && o.pickTarget(); return t ? t.scope.querySelector(`.lc-row[data-i="${t.chosen}"]`) : null; });
    return h;
  }
  // A word's meanings just opened in a phrase card that scrolls: once they have opened, the
  // card scrolls (smoothly) just enough to show them, the picked meaning at least, its word
  // row kept in view if it can be, as Finder shows an opened folder. The tip comes after.
  function showOpened(o, btn) {
    const sc = o.scroll, wrap = btn.closest(".lc-prow");
    if (!sc || !wrap) return;
    o.heroScroll = true;
    const t0 = performance.now();
    let last = "", calm = 0, fixed = false;
    const done = () => { o.heroScroll = false; };
    const wait = () => {
      if (!o.el.isConnected) return;
      const det = wrap.querySelector(".lc-detail:not([data-leaving])");
      const k = [sc.scrollHeight, sc.clientHeight, det ? det.offsetHeight : -1].join("|");
      calm = k === last ? calm + 1 : 0; last = k;
      if (calm < 3 && performance.now() - t0 < 1200) { requestAnimationFrame(wait); return; }
      if (!det) { if (!phone && !held()) unnudge(o); done(); return; }
      // (Once: moved or ended sooner, it measures again when that has settled.)
      if (!fixed && !phone && !held()) { fixed = true; if (edgeFix(o)) { calm = 0; setTimeout(() => requestAnimationFrame(wait), 420); return; } }
      const sr = sc.getBoundingClientRect();
      const at = (el) => { const r = el.getBoundingClientRect(); return { top: r.top - sr.top + sc.scrollTop, bottom: r.bottom - sr.top + sc.scrollTop }; };
      const t = o.pickTarget && o.pickTarget();
      const pr = (t && t.scope === det && t.scope.querySelector(`.lc-row[data-i="${t.chosen}"]`)) || det.querySelector(".lc-row");
      const W = at(btn), D = at(det), P = pr ? at(pr) : D;
      const z = o.zoom || 1, head = (o.slotBottom || 0) + 14 * z;
      let max = sc.scrollHeight - sc.clientHeight, ch = sc.clientHeight;
      const fade = (v) => (v < max - 2 ? 36 * z : 0);
      const shown = (v) => P.top >= v + (v > 1 ? head : 0) - 2 && P.bottom <= v + ch - fade(v) + 2 && D.bottom <= v + ch - fade(v) + 2;
      const st = sc.scrollTop;
      let v = st;
      if (!shown(st)) {
        v = Math.min(D.bottom - ch + 36 * z, W.top - head);
        if (P.bottom > v + ch - 36 * z) v = P.bottom - ch + 36 * z;
        v = Math.max(0, Math.min(max, Math.ceil(v)));
      }
      // Before it scrolls, the card grows up into free room over it (its bottom edge stays),
      // so the phrase at its head stays in view: as far as the scroll would have gone, where
      // that cuts no line and stays off the site's words, the selection and the eye.
      let up = 0, rise = 0;
      if (!phone && v > st + 1 && !held()) {
        const gr = growUp(o, Math.ceil(v - Math.max(st, 0)));
        if (gr) { up = gr.dy; rise = gr.dy - gr.g; v = Math.max(0, v - gr.g); max = Math.max(0, max - gr.g); ch += gr.g; }
      }
      // Where the tip beside the picked row would lie on something (the rail, a heading, a
      // window's edge), the nearest scroll that still shows the row whole and puts it at a
      // clean height, if there is one.
      if (pr && max > 2 && !phone) {
        const T = tipObstacles(), c = toPt(o.el.getBoundingClientRect()), s0 = toPt(sr);
        c.top -= up; c.bottom -= rise; s0.top -= up;
        const ok = (u) => {
          if (P.top < u + (u > 1 ? head : 0) - 1 || P.bottom > u + ch - fade(u) + 1) return false;
          return tipClean(c, s0.top + (P.top + P.bottom) / 2 - u, T);
        };
        if (!ok(v)) {
          let best = null;
          for (let u = 0; u <= max; u += 2) if (ok(u) && (best == null || Math.abs(u - v) < Math.abs(best - v))) best = u;
          if (best != null) v = best;
        }
      }
      // Still nowhere clean for it (an uncapped card, its row a few points off a window's
      // edge, say): the card moves up or down a little (48 pt at most), where it still cuts
      // nothing and stays clear of the selection and the site's words.
      if (pr && !phone) nudgeFor(o, (P.top + P.bottom) / 2 - v + toPt(sr).top - up, up, rise);
      if (Math.abs(v - st) <= 1) { done(); return; }
      sc.scrollTo({ top: v, behavior: reduce ? "auto" : "smooth" });
      let prev = -1, still = 0;
      const t1 = performance.now();
      const settle = () => {
        if (!o.el.isConnected) return;
        still = Math.abs(sc.scrollTop - prev) < 0.5 ? still + 1 : 0; prev = sc.scrollTop;
        if (still < 3 && performance.now() - t1 < 1200) { requestAnimationFrame(settle); return; }
        done();
      };
      requestAnimationFrame(settle);
    };
    requestAnimationFrame(wait);
  }
  // What a phrase card moving on its own (growing, nudged for its tip) is checked against,
  // whatever window its selection is in. `hard`: never, wherever it is now: over the toolbar,
  // past the screen, on the selection, the eye or the site's words, its edges near a window's.
  // `bad`: counted, so it never ends worse than it was: characters cut, a row (a rail row
  // with its number, the quote box) partly covered, a line closer than GAP, a message of the
  // conversation cut (the reply it may cover whole, 6 pt inside it).
  function moveCheck() {
    const TT = textRects(), ko = keepOut(), sel = curSel(), hb = sel ? boxOf(sel) : null;
    const inSaf = !!(sel && sel.line.win === safari), roof = inSaf ? safRoof() : 56, floor = viewH() - 12;
    const eye = chip.classList.contains("off") ? null : toPt(chip.getBoundingClientRect());
    const units = [], g = document.createRange(), pg = toPt(page.getBoundingClientRect());
    const front = keyWin === msgs ? msgs : safari, fb = winBox(front);
    const under = (r, win) => win !== front && r.left >= fb.left && r.right <= fb.right && r.top >= fb.top && r.bottom <= fb.bottom;
    for (const el of page.querySelectorAll(".d-rail li, .d-sum, .d-rh, .d-by")) {
      if (!visible(el)) continue;
      let r;
      if (el.matches(".d-sum")) r = toPt(el.getBoundingClientRect());
      else { g.selectNodeContents(el); r = toPt(g.getBoundingClientRect()); }
      if (r.right - r.left < 1 || r.bottom < pg.top || r.top > pg.bottom || under(r, safari)) continue;
      units.push(r);
    }
    const feedR = toPt(msgs.querySelector(".d-feed").getBoundingClientRect());
    const bubs = [...msgs.querySelectorAll(".d-feed .d-bub, .d-feed .d-nk")].filter(visible)
      .map((el) => ({ ...toPt(el.getBoundingClientRect()), reply: !!el.closest(".d-out") }))
      .filter((r) => r.bottom > feedR.top && r.top < feedR.bottom && !under(r, msgs));
    const meets = (a, r) => a.left < r.right && a.right > r.left && a.top < r.bottom && a.bottom > r.top;
    const within = (a, r, m) => a.left >= r.left + m && a.right <= r.right - m && a.top >= r.top + m && a.bottom <= r.bottom - m;
    const bub = (r) => bubs.filter((b) => { const gr = { left: r.left - GAP, right: r.right + GAP, top: r.top - GAP, bottom: r.bottom + GAP }; return meets(b, gr) && !(b.reply && within(b, r, GAP)); }).length;
    const hard = (r) => {
      if (r.top < roof - 0.5 || r.bottom > floor + 0.5) return true;
      const hit = (k, pad = 0) => k && k.left < r.right + pad && k.right > r.left - pad && k.top < r.bottom + pad && k.bottom > r.top - pad;
      return hit(hb, 4) || hit(eye, 4) || ko.some((k) => hit(k)) || !edgeClear(r);
    };
    const bad = (r) => cutsText(r, TT, true) + (cutsRow(r, TT) ? 1 : 0)
      + units.filter((u) => meets(u, r) && !within(u, r, 0)).length
      + bub(r)
      + (TT.some((q) => q.right > r.left + 1 && q.left < r.right - 1 && q.top < r.top - 0.5 && q.bottom > r.top - GAP - 1) ? 1 : 0)
      + (TT.some((q) => q.right > r.left + 1 && q.left < r.right - 1 && q.bottom > r.bottom + 0.5 && q.top < r.bottom + GAP + 1) ? 1 : 0)
      + units.filter((u) => u.right > r.left + 1 && u.left < r.right - 1 && ((u.top < r.top - 0.5 && u.bottom > r.top - GAP) || (u.bottom > r.bottom + 0.5 && u.top < r.bottom + GAP))).length;
    return { hard, bad, bub };
  }
  // A phrase card grows up by `want` pt (or less, the most that's clean), its bottom edge
  // kept; returns how much. The top follows the height's spring frame by frame. Its every
  // stop is checked as a placed card is (moveCheck): where growing would cut something it
  // grows only as far as it stays clean, and scrolls for the rest.
  function growUp(o, want) {
    const c = toPt(o.el.getBoundingClientRect()), natural = o.content ? o.content.offsetHeight : 0;
    want = Math.min(want, Math.floor(natural - (c.bottom - c.top)));
    if (want < 2 || !o.height) return 0;
    const K = moveCheck(), bad0 = K.bad(c);
    const ok = (dy) => {
      // Past `want` the card is no taller (its content's height): its bottom edge rises too.
      const r = { left: c.left, right: c.right, top: c.top - dy, bottom: c.bottom - Math.max(0, dy - want) };
      return !K.hard(r) && K.bad(r) <= bad0;
    };
    // All it needs, else a little higher (a line it would cut, covered whole), else the most
    // it can.
    let dy = 0;
    for (let k = want; k <= want + 48 && !dy; k++) if (ok(k)) dy = k;
    for (let k = want - 1; k >= 8 && !dy; k--) if (ok(k)) dy = k;
    if (!dy) return 0;
    const g = Math.min(dy, want), top0 = parseFloat(o.el.style.top), H0 = o.el.offsetHeight;
    o.maxH = (o.maxH || natural) + g;
    o.height.set(Math.min(natural, o.maxH), !reduce);
    const t0 = performance.now();
    const follow = () => {
      if (!o.el.isConnected) return;
      const k = Math.max(0, Math.min(1, (o.el.offsetHeight - H0) / g));
      o.el.style.top = top0 - dy * k + "px";
      if (performance.now() - t0 < 900) requestAnimationFrame(follow);
      else o.el.style.top = top0 - dy + "px";
    };
    follow();
    return { g, dy };
  }
  // A phrase card moved by `dy` pt (eased), remembered so it can go back (unnudge).
  function shiftCard(o, dy) {
    const top0 = parseFloat(o.el.style.top) || 0;
    if (!reduce) o.el.animate([{ transform: `translateY(${-dy}px)` }, { transform: "none" }], { duration: 220, easing: EASE });
    o.el.style.top = top0 + dy + "px";
  }
  // Its rows grown down (card.js) to end a few points off a window's edge: it moves up or
  // down a little, clean, else ends 12 pt short of the edge and scrolls.
  function edgeFix(o) {
    const c = toPt(o.el.getBoundingClientRect());
    if (edgeClear(c)) return false;
    const K = moveCheck(), bad0 = K.bad(c);
    for (let k = 1; k <= 24; k++) for (const dy of [-k, k]) {
      const r = { ...c, top: c.top + dy, bottom: c.bottom + dy };
      if (K.hard(r) || K.bad(r) > bad0) continue;
      shiftCard(o, dy); o.nudge = (o.nudge || 0) + dy; return true;
    }
    const e = wins.map(winBox).flatMap((b) => [b.top, b.bottom]).filter((y) => Math.abs(c.bottom - y) < 12).sort((a, b) => a - b)[0];
    if (e == null || !o.height) return false;
    const H = Math.floor(e - 12 - c.top);
    if (H < 120) return false;
    o.maxH = H; o.el.classList.add("d-pcap");
    o.height.set(H, !reduce);
    return true;
  }
  function nudgeFor(o, mid, up = 0, rise = up) {
    const T = tipObstacles(), c = toPt(o.el.getBoundingClientRect());
    c.top -= up; c.bottom -= rise;
    if (tipClean(c, mid, T)) return;
    const K = moveCheck(), bad0 = K.bad(c);
    const ok = (dy) => {
      const r = { left: c.left, right: c.right, top: c.top + dy, bottom: c.bottom + dy };
      // No worse than where it is: no more characters cut, no more lines too close.
      if (K.hard(r) || K.bad(r) > bad0) return false;
      return tipClean(r, mid + dy, T);
    };
    for (let k = 1; k <= 48; k++) for (const dy of [k, -k]) {
      if (!ok(dy)) continue;
      shiftCard(o, dy);
      o.nudge = (o.nudge || 0) + dy;
      return;
    }
  }
  // The row that moved it closed: it eases back where it opened, if that is still clean.
  function unnudge(o) {
    const dy = -(o.nudge || 0);
    if (!dy) return;
    const c = toPt(o.el.getBoundingClientRect()), r = { ...c, top: c.top + dy, bottom: c.bottom + dy };
    const K = moveCheck();
    if (K.hard(r) || K.bad(r) > K.bad(c)) return;
    o.nudge = 0;
    shiftCard(o, dy);
  }
  // Whether "Picked from context" has a clean spot beside a card (c, in pt) for a row whose
  // middle is at y: on its right, else its left, as pick() places it.
  const TIP_W = 140;
  function tipClean(c, y, T = tipObstacles()) {
    const reach = TIP.gap + TIP.arrow;
    if (y - TIP_H / 2 < 4 || y + TIP_H / 2 > viewH() - 4) return false;
    if (c.right + reach + TIP_W <= tipR() + 0.5 && tipFit(y, c.right + reach, c.right + reach + TIP_W, false, T) != null) return true;
    return c.left - reach - TIP_W >= 8 && tipFit(y, c.left - reach - TIP_W, c.left, true, T) != null;
  }
  // Back to where the keyboard was: the eye, if it shows; else the selection's window.
  function refocus() {
    if (chip.tabIndex === 0 && !chip.classList.contains("off")) { chip.focus({ preventScroll: true }); return; }
    const s = curSel(), w = (s && s.line.win) || keyWin;
    if (w) { if (!w.hasAttribute("tabindex")) w.setAttribute("tabindex", "-1"); w.style.outline = "none"; w.focus({ preventScroll: true }); }
  }
  // A first visit's voices come after its first card: that card gets its Listen button then,
  // as the next ones have it (card.js offers it only when a Chinese voice is there). card.js
  // makes the button with its card, so a spare card is built off screen for it.
  function addListen() {
    if (cardOpen !== "word" || !openInfo || host.querySelector(".lc-listen")) return;
    const bar = host.querySelector(".lc-actions");
    if (!bar) return;
    const tmp = document.createElement("div");
    const o = Card().openWord({ senses: openInfo.senses, card: openInfo.info }, {}, tmp);
    // Only its button is kept: the spare card's observer goes with the rest of it.
    if (o && o.ro) o.ro.disconnect();
    const btn = o && o.el.querySelector(".lc-listen");
    if (!btn) return;
    bar.prepend(btn);
    slotFor(host.querySelector(".lc-card"));
    if (!reduce) btn.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 200, easing: FADE });
  }
  if (window.speechSynthesis && speechSynthesis.addEventListener) speechSynthesis.addEventListener("voiceschanged", addListen);

  // MARK: Pin, move and resize a word card, as the app's
  // card.js builds the hero's word card into the desk (inline), without the Pin button, the
  // moving and the resizing its floating cards have: they're added here, with card.js's own
  // buttons, grip and bands, so they look and act the same. Pinned, a card stays where it is:
  // a click elsewhere leaves it, the next lookup takes its place, its close button (on hover)
  // or Esc put it away. Moved, it stays where it was put till a click elsewhere. One pin for
  // the hero's cards: a phrase card's is the same. A phone's card stays fixed, as it was.
  const SYM_PIN = '<svg class="lc-sym " viewBox="0 0 16 16" aria-hidden="true"><path d="M5.4 2.2h5.2M6.2 2.2v4.1L4.2 9h7.6L9.8 6.3V2.2M8 9v4.8"/></svg>';
  const SYM_PINNED = '<svg class="lc-sym " viewBox="0 0 16 16" aria-hidden="true"><path class="lc-fill" d="M5.4 1.6h5.2c.3 0 .6.3.6.6s-.3.6-.6.6h-.2v3.3l1.9 2.5c.3.4 0 1-.5 1H8.6v4.2c0 .3-.3.6-.6.6s-.6-.3-.6-.6V9.6H4.6c-.5 0-.8-.6-.5-1l1.9-2.5V2.8h-.6c-.3 0-.6-.3-.6-.6s.3-.6.6-.6z"/></svg>';
  const SYM_X = '<svg class="lc-sym " viewBox="0 0 16 16" aria-hidden="true"><path d="M4.6 4.6l6.8 6.8M11.4 4.6l-6.8 6.8"/></svg>';
  let wordPinned = false, pinTouched = false, wordMoved = false, opened = null;
  function held() { return (cardOpen === "word" && wordPinned) || (cardOpen === "phrase" && !!(Card() && Card().open && Card().pinned)); }
  // The first line keeps room for the buttons over it, as card.js reckons it.
  function slotFor(el) {
    const bar = el && el.querySelector(".lc-actions");
    if (!bar) return;
    const n = bar.children.length;
    el.style.setProperty("--slot", n * 26 + (n - 1) * 2 - 6 + "px");
  }
  function pinWord(o) {
    wordMoved = false;
    const bar = o.el.querySelector(".lc-actions");
    if (phone || !bar) return;
    const b = document.createElement("button");
    b.type = "button"; b.className = "lc-action lc-pin";
    const draw = () => {
      const t = wordPinned ? "Unpin: close when you click elsewhere" : "Pin: keep the card here for every lookup";
      b.title = t; b.setAttribute("aria-label", t); b.setAttribute("aria-pressed", wordPinned);
      b.innerHTML = `<span class="lc-swap">${wordPinned ? SYM_PINNED : SYM_PIN}</span>`;
      b.classList.toggle("on", wordPinned); o.el.classList.toggle("pinned", wordPinned);
      // The close button shows only on a pinned card: only then can the keyboard reach it.
      x.hidden = !wordPinned;
    };
    b.addEventListener("click", () => { wordPinned = !wordPinned; pinTouched = true; if (wordPinned) tipSide = "any"; draw(); });
    bar.append(b);
    const x = document.createElement("button");
    x.type = "button"; x.className = "lc-close"; x.title = "Close Card"; x.setAttribute("aria-label", "Close Card"); x.innerHTML = SYM_X;
    x.addEventListener("click", () => { closeCard(false, true); refocus(); });
    // Before the meanings, as they read: the close button, then Listen, Copy and Pin.
    const sc = o.el.querySelector(":scope > .lc-scroll");
    o.el.insertBefore(x, sc || bar);
    if (sc) o.el.insertBefore(bar, sc);
    const grip = document.createElement("div"), grab = document.createElement("div");
    grip.className = "lc-grip"; grip.innerHTML = "<i></i><i></i><i></i>"; grab.className = "lc-grab";
    o.el.append(grip, grab);
    for (const e of ["l", "r", "tl", "tr", "bl", "br"]) { const d = document.createElement("div"); d.className = `lc-band lc-band-${e}`; d.dataset.edge = e; o.el.append(d); }
    o.el.dataset.w0 = o.el.style.width;
    draw();
    slotFor(o.el);
  }
  // Kept whole on the screen.
  function putWord(x, y, w, h) {
    host.style.left = Math.round(Math.max(8, Math.min(LW - 8 - w, x))) + "px";
    host.style.top = Math.round(Math.max(8, Math.min(viewH() - 8 - h, y))) + "px";
    wordMoved = true; tipSide = "any";
  }
  // Side edges set the width, the other edge staying put; corners scale it, text and all,
  // the opposite corner staying put (card.js's resize).
  function sizeWord(g, dx, dy) {
    const e = g.edge;
    if (e.length === 2) {
      const outX = e.includes("r") ? dx : -dx, outY = e.includes("b") ? dy : -dy;
      const k = Math.min(1.6, Math.max(0.8, g.k * (1 + (outX * g.w + outY * g.h) / (g.w * g.w + g.h * g.h))));
      g.inner.style.zoom = k / g.z;
      const r = g.el.getBoundingClientRect();
      putWord(e.includes("l") ? g.left + g.w - r.width : g.left, e.includes("t") ? g.top + g.h - r.height : g.top, r.width, r.height);
    } else {
      const W = e === "r" ? Math.min(Math.max(g.w + dx, 240), 560, LW - 8 - g.left) : Math.min(Math.max(g.w - dx, 240), 560, g.left + g.w - 8);
      g.el.style.width = W / g.k * g.z + "px";
      const r = g.el.getBoundingClientRect();
      putWord(e === "l" ? g.left + g.w - r.width : g.left, g.top, r.width, r.height);
    }
  }
  let grab = null, lastEdge = null;
  host.addEventListener("pointerdown", (e) => {
    if (phone || cardOpen !== "word" || e.button !== 0 || e.target.closest(".lc-close")) return;
    const el = host.querySelector(".lc-card"), inner = host.firstElementChild;
    if (!el || !inner) return;
    stopIntro();
    const band = e.target.closest(".lc-band"), r = el.getBoundingClientRect();
    const z = parseFloat(el.style.getPropertyValue("--z")) || 1, k = (parseFloat(inner.style.zoom) || 1) * z;
    grab = { x: e.clientX, y: e.clientY, id: e.pointerId, edge: band && band.dataset.edge, left: parseFloat(host.style.left) || 0, top: parseFloat(host.style.top) || 0, w: r.width, h: r.height, z, k, el, inner, moving: false };
    // (Captured, the double-click that may follow is the host's, not the band's.)
    lastEdge = band ? band.dataset.edge : null;
    if (band) { e.preventDefault(); host.setPointerCapture(e.pointerId); el.classList.add("resizing"); }
  });
  host.addEventListener("pointermove", (e) => {
    const g = grab;
    if (!g || e.pointerId !== g.id) return;
    const dx = e.clientX - g.x, dy = e.clientY - g.y;
    if (g.edge) { sizeWord(g, dx, dy); return; }
    // Past 4 pt, a press anywhere on the card moves it instead of clicking.
    if (!g.moving && Math.hypot(dx, dy) >= 4 && e.pointerType !== "touch") { g.moving = true; host.setPointerCapture(e.pointerId); g.el.classList.add("moving"); }
    if (g.moving) putWord(g.left + dx, g.top + dy, g.w, g.h);
  });
  const letCard = (e) => {
    const g = grab;
    if (!g || e.pointerId !== g.id) return;
    grab = null;
    if (g.moving) {
      // The click that would follow isn't the row's it started on.
      const stop = (ev) => { ev.stopPropagation(); ev.preventDefault(); };
      host.addEventListener("click", stop, { capture: true, once: true });
      setTimeout(() => host.removeEventListener("click", stop, { capture: true }), 0);
    }
    g.el.classList.remove("moving", "resizing");
  };
  host.addEventListener("pointerup", letCard);
  host.addEventListener("pointercancel", letCard);
  // Double-click a side edge: the width it opened at; a corner: the app's own size.
  host.addEventListener("dblclick", (e) => {
    const el = host.querySelector(".lc-card"), inner = host.firstElementChild;
    if (!lastEdge || !el || phone) return;
    const z = parseFloat(el.style.getPropertyValue("--z")) || 1;
    if (lastEdge.length === 2) inner.style.zoom = 1 / z;
    else el.style.width = el.dataset.w0;
    const r = el.getBoundingClientRect();
    putWord(parseFloat(host.style.left) || 0, parseFloat(host.style.top) || 0, r.width, r.height);
  });

  // MARK: "Picked from context": the app's tip, outside the card on its right, level with the
  // picked row, its arrow on the row's middle (on the left of the card, mirrored, where the
  // right has no room). Cards are placed so it fits inside the grid's right edge. On the
  // phone there's no side room: it hangs under the card, below the picked row's check. The
  // row turns blue with it; it stays while the card shows that pick, and never sits on
  // another meaning's words.
  const TIP = { arrow: 6, base: 7, r: 8, gap: 6 };
  const TIP_ROOM = 156;     // the tip's width and its reach (gap + arrow), beside a card
  // The tip and its arrow as one outline, the arrow on top, at x = ax (the phone's).
  function tipPath(w, h, ax) {
    const { arrow: A, base: b, r } = TIP, f = (v) => Math.round(v * 100) / 100;
    return `M${r},${A} H${f(ax - b)} C${f(ax - b * 0.45)},${A} ${f(ax - 1.7)},1.6 ${f(ax - 0.55)},.6 Q${f(ax)},0 ${f(ax + 0.55)},.6 C${f(ax + 1.7)},1.6 ${f(ax + b * 0.45)},${A} ${f(ax + b)},${A}` +
      ` H${f(w - r)} A${r},${r} 0 0 1 ${w},${A + r} V${f(A + h - r)} A${r},${r} 0 0 1 ${f(w - r)},${f(A + h)} H${r} A${r},${r} 0 0 1 0,${f(A + h - r)} V${A + r} A${r},${r} 0 0 1 ${r},${A} Z`;
  }
  // The same, the arrow on the left, at y = ay (as try.js draws it beside the card).
  // An arrow off the pill's middle (nudged clear of a line) rounds the corner beside it less.
  function sidePath(w, h, ay) {
    const { arrow: A, base: b, r } = TIP, f = (v) => Math.round(v * 100) / 100;
    const rt = f(Math.max(1, Math.min(r, ay - b))), rb = f(Math.max(1, Math.min(r, h - ay - b)));
    return `M${f(A + rt)},0 H${f(A + w - r)} A${r},${r} 0 0 1 ${f(A + w)},${r} V${f(h - r)} A${r},${r} 0 0 1 ${f(A + w - r)},${f(h)}` +
      ` H${f(A + rb)} A${rb},${rb} 0 0 1 ${A},${f(h - rb)} V${f(ay + b)} C${A},${f(ay + b * 0.45)} 1.6,${f(ay + 1.7)} .6,${f(ay + 0.55)}` +
      ` Q0,${f(ay)} .6,${f(ay - 0.55)} C1.6,${f(ay - 1.7)} ${A},${f(ay - b * 0.45)} ${A},${f(ay - b)} V${rt} A${rt},${rt} 0 0 1 ${f(A + rt)},0 Z`;
  }
  // Where the tip's pill can go, level with a row whose middle is at y, between x0 and x1
  // (the pill itself). Nothing may be under it: no line, whole or cut, no rail row, heading,
  // search field, bubble, name or field, and no window's edge. On the card's right the pill
  // may move up to NUDGE pt off the row's middle (the arrow stays on it) to keep 4 pt clear;
  // on the left (`clear`) it stays on the middle. Returns the pill's offset from the row's
  // middle, or null: then the tip doesn't show (the blue row and its check mark the pick).
  const TIP_H = 28, NUDGE = 5;
  function tipObstacles() {
    const T = textRects().map((r) => { const ih = (r.bottom - r.top) * 0.15; return { left: r.left, right: r.right, top: r.top + ih, bottom: r.bottom - ih, glyph: true }; });
    for (const el of mac.querySelectorAll(".d-feed .d-bub, .d-feed .d-nk, .d-field, .d-plus, .d-find, .d-rail li, .d-rh")) if (visible(el)) {
      const r = toPt(el.getBoundingClientRect()), win = el.closest(".d-win");
      const top = keyWin === msgs ? msgs : safari;
      if (win !== top) { const tb = winBox(top); if (r.left >= tb.left && r.right <= tb.right && r.top >= tb.top && r.bottom <= tb.bottom) continue; }
      const fr = win === msgs ? toPt(msgs.querySelector(".d-feed").getBoundingClientRect()) : null;
      if (fr && el.closest(".d-feed") && (r.bottom < fr.top || r.top > fr.bottom)) continue;
      T.push({ ...r, glyph: false });
    }
    for (const r of keepOut()) T.push({ ...r, glyph: false });
    // The surfaces it may lie on, the key window's first: a window's page or its bar, or the
    // black. The tip lies wholly on one; across a window's edge it doesn't show.
    const top = keyWin === msgs ? msgs : safari, low = top === msgs ? safari : msgs;
    T.surf = [top, low].filter((w) => w.offsetWidth && getComputedStyle(w).display !== "none").map((w) => ({ w, b: winBox(w), pg: w === safari ? toPt(page.getBoundingClientRect()) : null }));
    return T;
  }
  function surfaceAt(S, x, y) {
    const inn = (b) => x > b.left && x < b.right && y > b.top && y < b.bottom;
    for (const s of S) if (inn(s.b)) return s.pg ? (inn(s.pg) ? s.w.dataset.app + ":page" : s.w.dataset.app + ":bar") : s.w.dataset.app;
    return "black";
  }
  // Whether a box (the pill with its arrow) lies on one surface only.
  function oneSurface(S, l, r, t, b) {
    if (!S) return true;
    let id = null;
    for (const fx of [0, 0.25, 0.5, 0.75, 1]) for (const fy of [0, 0.5, 1]) {
      const v = surfaceAt(S, l + 1 + (r - l - 2) * fx, t + 1 + (b - t - 2) * fy);
      if (id == null) id = v; else if (v !== id) return false;
    }
    return true;
  }
  // Nothing under it at all: every line keeps 4 pt clear of the pill, whole or not.
  function tipFit(y, x0, x1, clear, T = tipObstacles()) {
    const near = T.filter((r) => r.right > x0 - 2 && r.left < x1 + 2 && r.bottom > y - TIP_H - 12 && r.top < y + TIP_H + 12);
    // The arrow too: on the right it reaches back to the card, on the left x1 is the card's edge.
    const sl = clear ? x0 : x0 - TIP.arrow, sr = clear ? x1 - TIP.gap : x1;
    const ok = (t) => near.every((r) => r.bottom <= t - 4 || r.top >= t + TIP_H + 4) && oneSurface(T.surf, sl, sr, t, t + TIP_H);
    for (let k = 0; k <= (clear ? 0 : NUDGE * 2); k++) {
      const d = k % 2 ? (k + 1) / 2 : -k / 2;
      if (ok(y - TIP_H / 2 + d)) return d;
    }
    return null;
  }
  let note = null;
  let tipSide = "any";      // where settle() found the tip a place: right, left, any, or none
  // `rowOf` (a phrase card's): the picked row of the word whose meanings are open, or null.
  function pick(o, idx, delay, rowOf) {
    dropPick(true);
    const el = document.createElement("div");
    el.className = "pick-note d-pick";
    el.setAttribute("aria-hidden", "true");
    el.innerHTML = `<div class="pick-tip"><div class="pick-glass"></div><svg class="pick-shape"><defs><linearGradient id="d-pick-edge" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".28"/><stop offset=".5" stop-color="#fff" stop-opacity=".12"/><stop offset="1" stop-color="#fff" stop-opacity=".08"/></linearGradient></defs><path stroke="url(#d-pick-edge)"/></svg><p class="pick-title">Picked from context</p></div>`;
    mac.append(el);
    const n = { el, o, idx, raf: 0, t: 0, key: "", sig: "", at: null };
    note = n;
    const tipEl = el.firstElementChild, glass = tipEl.children[0], shape = tipEl.children[1], path = shape.querySelector("path"), title = tipEl.children[2];
    const track = () => {
      if (note !== n) return;
      n.raf = requestAnimationFrame(track);
      if (!o.el.isConnected) { dropPick(true); return; }
      const row = rowOf ? rowOf() : o.el.querySelector(`.lc-row[data-i="${idx}"]`);
      // A word's meanings just opened: the tip comes once they have.
      if (rowOf && row !== n.row) { n.row = row; n.t = performance.now() + 180; n.sig = ""; el.classList.remove("on"); }
      const check = row && row.querySelector(".lc-check.on");
      if (!check) { el.classList.remove("on"); o.el.querySelectorAll(".lc-row.here").forEach((r) => r.classList.remove("here")); return; }
      row.classList.add("here");
      const cr = toPt(check.getBoundingClientRect()), card = toPt(o.el.getBoundingClientRect()), rr = toPt(row.getBoundingClientRect());
      const body = (host.classList.contains("d-capped") || host.classList.contains("d-grown")) && o.el.querySelector(".d-body");
      const view = body ? toPt(body.getBoundingClientRect()) : o.scroll ? toPt(o.scroll.getBoundingClientRect()) : card;
      // A phrase card's scrolling part shows clearly only between its fades: scrolled, the top
      // under the header's buttons and 14 pt under them; while there's more below, its bottom
      // 36 pt (4 pt unscrolled, capped). The row is whole in that band or the tip goes.
      let band = null;
      if (rowOf && o.scroll) {
        const sc = o.scroll, z = o.zoom || 1, above = sc.scrollTop > 1, below = sc.scrollHeight - sc.clientHeight - sc.scrollTop > 2;
        const fadeB = !below ? 0 : o.el.classList.contains("d-pcap") && !o.el.classList.contains("d-pscr") ? 4 : 36 * z;
        band = { top: view.top + (above ? (o.slotBottom || 0) + 14 * z : 0), bottom: view.bottom - fadeB };
      }

      if (n.w0 == null) n.w0 = title.offsetWidth;
      const h = title.offsetHeight, A = TIP.arrow;
      let w = n.w0;
      const wb = [safari, msgs].map((x) => winBox(x)).flatMap((b) => [b.left, b.top, b.right, b.bottom]);
      const sig = [cr.left, cr.top, rr.top, rr.bottom, card.left, card.top, card.right, card.bottom, w, h, LH, ...wb, band ? band.top : 0, band ? band.bottom : 0].map(Math.round).join("|") + (keyWin === msgs ? "m" : "s") + (o.heroScroll ? "x" : "");
      if (sig !== n.sig) {
        n.sig = sig;
        const mid = (rr.top + rr.bottom) / 2;
        // Not while the row is out of the card's view, or under its fades: the arrow would
        // point at nothing. Nor while the card scrolls itself to the row (S2): it comes after.
        const inView = band ? rr.top >= band.top - 2 && rr.bottom <= band.bottom + 2 && !o.heroScroll : mid > view.top + 8 && mid < view.bottom - 8;
        const reach = TIP.gap + A, right = phone ? winBox(safari).right - 12 : tipR();
        const fitR = card.right + reach + w <= right + 0.5, fitL = !phone && card.left - reach - w >= 8;
        // The side: where settle() found it a place; else the side it shows on now, as long as
        // it fits there (a card being moved doesn't flip it back and forth); else right, left.
        const pref = !phone && !rowOf && (tipSide === "right" || tipSide === "left") ? tipSide : n.side || "right";
        const order = phone ? (fitR ? ["right"] : []) : tipSide === "none" && !rowOf ? ["none"] : [pref, pref === "right" ? "left" : "right"];
        let side = null, d = null, px = 0;
        // Level with its row, always: where that is off the first screen (a computer's hero
        // doesn't scroll) it doesn't show. On the phone the page scrolls, so it goes with it.
        // On a computer nothing may lie under it (tipFit): on the right it may move a few
        // points off the row's middle, the arrow still on it; with no clean spot on either
        // side it doesn't show. While the card is being moved it keeps its side or goes.
        const moving = !!(grab && (grab.moving || grab.edge)) && !rowOf;
        for (const sd of order) {
          if (sd === "none") { side = "none"; break; }
          if (sd === "right" ? !fitR : !fitL) { if (moving && n.side && sd === n.side) break; continue; }
          const x = Math.round(sd === "right" ? card.right + reach : card.left - reach - w);
          const dd = phone ? 0 : tipFit(mid, x, sd === "right" ? x + w : x + w + reach, sd === "left");
          if (dd != null) { side = sd; d = dd; px = x; break; }
          if (moving && n.side && sd === n.side) break;
        }
        // No room beside it at all (the phone): it hangs under the card.
        const roomless = phone ? !fitR : !fitR && !fitL;
        if (side === "none" || (!side && !roomless)) n.at = null;
        else if (side) {
          const y = Math.round(mid - h / 2 + (d || 0));
          const ay = Math.round(Math.max(TIP.base + 2, Math.min(mid - y, h - TIP.base - 2)) * 2) / 2;
          n.at = phone || (y >= 4 && y + h <= viewH() - 4) ? { side, x: px, y, ay } : null;
          if (n.at && !phone) n.side = side;
          // A row it lies over shows no lone character or two past its far end: it reaches
          // over them too, if that stays on the screen.
          if (n.at && !phone) {
            const x0 = n.at.x, x1 = x0 + w, rows = new Map();
            for (const r of textRects()) {
              const cy = (r.top + r.bottom) / 2;
              if (cy < y || cy > y + h || r.right <= card.left - 1 || (r.left >= card.left && r.right <= card.right)) continue;
              const k = r.line + "|" + Math.round(r.top), v = rows.get(k) || { on: 0, out: [] };
              if (r.left >= x0 - 1 && r.right <= x1 + 1) v.on++;
              else if (side === "right" ? r.left >= x1 - 1 : r.right <= x0 + 1) v.out.push(r);
              rows.set(k, v);
            }
            let ext = 0;
            for (const v of rows.values()) if (v.on && v.out.length && v.out.length <= 2) ext = Math.max(ext, ...v.out.map((r) => (side === "right" ? r.right - x1 : x0 - r.left) + 4));
            ext = Math.ceil(ext);
            if (ext > 0 && (side === "right" ? x1 + ext <= LW - 8 : x0 - ext >= 8)) { w += ext; if (side === "left") n.at.x -= ext; }
          }
          n.w = w;
        } else {
          // No side room (the phone): under the card's bottom edge, off the card, its arrow up
          // under the picked row's check.
          const cx = (cr.left + cr.right) / 2;
          const x = Math.max(card.left + 8, Math.round(Math.min(cx - (w - 16), Math.min(card.right + 6, LW - 8) - w)));
          const y = Math.round(card.bottom + 3 + A);
          n.at = y + h <= (phone ? LH : viewH()) - 4 && (phone ? oneSurface(tipObstacles().surf, x, x + w, y - A, y + h) : tipFit(y + h / 2, x, x + w + TIP.gap, true) != null) ? { side: "under", x, y, ax: Math.max(TIP.r + TIP.base, Math.min(w - TIP.r - TIP.base, cx - x)) } : null;
        }
        n.hidden = !n.at || !inView;
      }
      if (n.hidden) { el.classList.remove("on"); return; }
      const at = n.at;
      if (n.w != null) w = n.w;
      title.style.width = w > n.w0 ? w + "px" : "";
      const key = `${w}|${h}|${at.side}|${at.ay}|${at.ax}`;
      if (key !== n.key) {
        n.key = key;
        title.style.top = "0";
        if (at.side === "under") {
          const d = tipPath(w, h, at.ax);
          path.setAttribute("d", d);
          shape.setAttribute("viewBox", `-.5 -.5 ${w + 1} ${h + A + 1}`);
          Object.assign(shape.style, { left: "-.5px", top: -A - 0.5 + "px", width: w + 1 + "px", height: h + A + 1 + "px", transform: "none" });
          Object.assign(glass.style, { left: "0", top: -A + "px", width: w + "px", height: h + A + "px", transform: "none", clipPath: `path("${d}")` });
          tipEl.style.transformOrigin = `${at.ax}px ${-A}px`;
        } else {
          // Drawn arrow-left; on the card's left it's mirrored, arrow-right.
          const d = sidePath(w, h, at.ay), W = w + A, left = at.side === "right" ? -A : 0, flip = at.side === "right" ? "none" : "scaleX(-1)";
          path.setAttribute("d", d);
          shape.setAttribute("viewBox", `-.5 -.5 ${W + 1} ${h + 1}`);
          Object.assign(shape.style, { left: left - 0.5 + "px", top: "-.5px", width: W + 1 + "px", height: h + 1 + "px", transform: flip });
          Object.assign(glass.style, { left: left + "px", top: "0", width: W + "px", height: h + "px", transform: flip, clipPath: `path("${d}")` });
          tipEl.style.transformOrigin = `${at.side === "right" ? -A : w + A}px ${at.ay}px`;
        }
      }
      el.style.transform = `translate(${at.x}px, ${at.y}px)`;
      if (performance.now() >= n.t) el.classList.add("on");
    };
    n.t = performance.now() + delay;
    n.raf = requestAnimationFrame(track);
  }
  // Quick (a new card takes the place): gone at once. Else it fades with its card, on the
  // same 0.16 s curve, and is gone when that ends.
  function dropPick(quick) {
    if (!note) return;
    const n = note; note = null;
    cancelAnimationFrame(n.raf);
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
    if (e.target.closest(".d-chip, .d-host, .d-copy a, .d-pick")) return;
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
    if (phone || touch) sizePhone(lookUp(true));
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
  chip.addEventListener("click", () => { hideTip(); if (isOpen() && !(held() && curSel() !== opened)) closeCard(false, true); else sizePhone(lookUp(true)); });

  addEventListener("keydown", (e) => {
    if (e.ctrlKey && e.altKey && (e.code === "KeyL" || e.key === "l" || e.key === "L") && hero.getBoundingClientRect().bottom > 0) { e.preventDefault(); stopIntro(); sizePhone(lookUp(true)); }
    // Esc is the hero's when focus is in it, or on nothing or the nav bar while the hero shows;
    // not when it is in a card or a field further down the page.
    if (e.key === "Escape") {
      const f = document.activeElement, inHero = f && hero.contains(f), none = !f || f === document.body || f === root || !!f.closest(".bar");
      const r = hero.getBoundingClientRect();
      if (!(inHero || (none && r.bottom > 0 && r.top < innerHeight))) return;
      const inCard = f && (host.contains(f) || !!(Card() && Card().open && Card().open.el.contains(f)));
      if (cardOpen) closeCard(false, true);
      chip.classList.remove("pressed");
      if (inCard) refocus();
    }
  });

  // The page scrolls under its selection: the eye and the card make way, the eye comes back.
  let st = 0;
  page.addEventListener("scroll", () => {
    if (isOpen() && !(cardOpen === "word" && wordMoved)) closeCard(true);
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

  addEventListener("scroll", () => {
    // card.js closes a phrase card when the page scrolls; the eye lets go with it.
    if (cardOpen === "phrase" && !isOpen()) { cardOpen = false; chip.classList.remove("pressed"); }
  }, { passive: true });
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

  // MARK: Phone: Safari grows to hold the card under 打卡 (or a taller one later).
  const start = lines.find((l) => l.el.id === "d-mianzi");
  const moyu = lines.find((l) => l.text === "去新开的咖啡店吧，装修有点土，哈哈。");
  let phoneReserve = 0, phoneH = 0;
  function sizePhone(h) {
    if (!phone || !h || !start) return;
    phoneReserve = Math.max(phoneReserve, h);
    const s = curSel();
    // Under the card: on a phone its tip and 14 pt; on a tablet (the tip beside it) 24 pt.
    // The card may sit lower than right under its line (under the quote box, past a line).
    const top = Math.max(boxOf(s && s.line.win === safari ? s : { line: start, a: 3, b: 5 }).bottom + 8 + (chipBelow ? 22 : 0), cardOpen === "word" ? parseFloat(host.style.top) || 0 : 0);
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
    if (!moyu || !start) { playing = false; rest(); return; }
    // Beat 1, Messages: in from below right, across 土, the eye, the card. Only where 土's
    // line is on the first screen; else the opening starts at Safari's title bar.
    const m0 = toPt(moyu.chars[13].getBoundingClientRect());
    const y0 = (m0.top + m0.bottom) / 2;
    const sb = winBox(safari);
    if (m0.bottom + 24 <= viewH() - 8) {
      put(m0.left + 60, y0 + 70, false);
      await wait(150);
      if (!playing) return;
      cursor.classList.remove("gone"); cursor.classList.add("on");
      await glide(400, ease.out, m0.left, y0, false);
      await wait(50);
      if (!playing || !await dragOver(moyu, 13, 14, true)) return;
      if (!await clickEye(true)) return;
      lookUp(true);
      // A pause on the card, so it's read before the pointer moves on (it shows about 2.5 s).
      await wait(1700);
      if (!playing) return;
    } else {
      put(sb.left + Math.min(260, (sb.right - sb.left) * 0.4), sb.top + 90, true);
      await wait(150);
      if (!playing) return;
      cursor.classList.remove("gone"); cursor.classList.add("on");
    }
    // Beat 2: straight to 打卡, an arrow until it's over Safari's page, an I-beam there. The
    // press brings Safari forward and the Messages card goes; then the drag.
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
    if (!playing || !await dragOver(start, 3, 5, true)) return;
    if (!await clickEye(true)) return;
    lookUp(true);
    await wait(600);
    cursor.classList.add("gone"); cursor.classList.remove("on");
    playing = false;
  }
  // The phone: only the 打卡 beat, no pointer. The window is already sized for its card.
  async function playPhone() {
    playing = true;
    await wait(250);
    if (!playing || !await dragOver(start, 3, 5, false)) return;
    if (!await clickEye(false)) return;
    lookUp(true);
    playing = false;
  }
  function rest() {
    if (moyu && moyu.d && !phone) sels.set(msgs, { line: moyu, a: 13, b: 14, word: true });
    setKey(safari);
    if (!start || !start.d) return;
    select(start, 3, 5, true);
    sizePhone(lookUp(false));
  }
  function opening() {
    fit();
    if (phone) {
      // Sized for the card first, so nothing moves when it opens.
      setKey(safari);
      if (start && start.d) {
        // A short phone's card ends on its picked row (lookUp), so the pick and its tip are
        // on the first screen.
        select(start, 3, 5, true);
        sizePhone(lookUp(false));
      }
      if (still || reduce) return;
      closeCard(true, true); clearSel(safari);
      playPhone();
      return;
    }
    if (still || reduce) { rest(); return; }
    setKey(msgs);
    paint();
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(() => setTimeout(play, 0)); else play();
  }
  let rt = 0;
  function onResize() {
    clearTimeout(rt);
    rt = setTimeout(() => {
      const wasOpen = isOpen();
      stopIntro();
      phoneH = 0;
      fit();
      if (phone) sizePhone(Math.max(phoneReserve, 320));
      paint();
      placeChip();
      if (wasOpen) { const h = lookUp(false); sizePhone(h); placeChip(); if (cardOpen) chip.classList.add("pressed"); }
    }, 120);
  }
  // Only a real change of size counts: a phone fires resize as it settles, and its toolbar
  // changes the height as the page scrolls; neither should stop the opening or move a thing.
  let lastSize = `${root.clientWidth}x${innerHeight}`;
  addEventListener("resize", () => {
    const size = `${root.clientWidth}x${innerHeight}`;
    if (size === lastSize || (phone && root.clientWidth === +lastSize.split("x")[0])) { lastSize = size; return; }
    lastSize = size;
    onResize();
  });
  let lastW = root.clientWidth;
  if (window.ResizeObserver) new ResizeObserver(() => { if (root.clientWidth !== lastW) { lastW = root.clientWidth; onResize(); } }).observe(root);
  opening();

  // For tests.
  window.LongyanDesk = {
    lines, snap, wordAt, stop: stopIntro, get playing() { return playing; },
    selectAt(line, a, b, word) { setKey(line.win); select(line, a, b, word); const h = lookUp(false); sizePhone(h); return h; },
    get key() { return keyWin && keyWin.dataset.app; }, get open() { return cardOpen; },
    get sel() { const s = curSel(); return s && { text: s.line.text, a: s.a, b: s.b, word: s.word }; },
    _clear: keepClear, _spans: freeSpans, _try: msgTry, _cuts: cutsText, _text: textRects, _box: boxOf,
    reset() { stopIntro(); closeCard(true, true); sels.clear(); raw = null; paint(); chipOff(); },
  };
})();
