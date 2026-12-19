# Hero A: overnight polish log (not committed)

Dev server: http://127.0.0.1:8799/  (?still = rest state, ?play = force the opening)
Prototype source: site/proto/r7/a/ → copied into the real page by the scratchpad sync script.

## Done before the night
- New window content: weekend site zhoumokan.cn (90s cafe, 打卡), "Language exchange" chat (土).
- Real card data for all 19 sentences, hand-checked phrase translations.
- "Picked from context" back outside the card, on the right.
- Magnetic Download for Mac: always on, ~6px at the button, fades to 0 by ~800px, smooth.
- Download for Mac: starts the zip, glides to the install steps. Windows ›: Microsoft Store.

## Night passes
### Pass 1 review (fresh reviewer)
Previous fixes held: magnet works as specified (6px at button → 0 by 800px, no overshoot, crisp at rest, press works), download + Store flow, layout shift 0, data glosses, console clean, first load 4.8 KB gzip.
Found: on shorter laptop screens (1366x768, 1440x789 real Chrome) the opening's 土 card is cut before the picked meaning, so beat 1 shows "earth, dust, clay" with no pick; at 1366x657 the beat plays below the fold. On the phone the tag could land on the card. Names (大林) gave confident wrong picks. Smaller: card cuts the blue bubble, late-data eye stuck, phone label flash, 生煎 card headline.
### Pass 1 fixes (builder)
- Opening always shows 土's picked meaning + tag on every laptop size (card scrolls/reorders when capped; hero min height 780 → 620, tighter layout under 860 tall).
- Phone: tag hangs under the card, never on it. Names (阿杰, 大林, 林晓) are plain text now.
- The 土 card never covers the blue reply. Waiting pulse on the eye while data loads; lets go after 8 s or on failure.
- 生煎 = "pan-fried pork bun"; 小时候 reads as childhood; Chinese words no longer split in card notes; phone label no longer changes after paint; phone Safari height stable.
- Stills: scratchpad fix2/pass3/ (rest-*, beat1-* at 12 sizes), motion fix2/motion-*.mp4
### Pass 2 review (fresh reviewer): no blockers
Rest state balanced at 1440x900 and a real 1440x789 Chrome window; opening shows the pick at every laptop height; CLS ~0; first paint 56 ms; magnet and both download flows fine.
Should fix: text slivers beside the rest card at 430 and 768 wide; a capped card could scroll its own headword away after a window drag; magnet froze after dragging the button (fixed by me: pointercancel/dragstart release, draggable=false); phone tag off screen on short phones; capped 土 card ending on a half-cut "Show All 9".
Taste calls left for you (see bottom).
### Pass 2 fixes (builder)
- No character slivers beside any card at 13 sizes; capped cards keep their word and headline fixed; capped cards end on whole rows.
- Phone: tag on screen at 390x664, 390x844, 430x932.
- Cursor goes straight from 土 to 打卡 (土 card readable 2.5 s; opening ends at 6.8 s instead of 7.7 s).
- Download glide calmer: ~1.8 s instead of 1.4 s for the long trip (try.js glideTo, long glides only). Focus moves to the install heading after it.
- Quiet tooltip under the eye if a card can't load. Triple-click selects the line. Gloss fixes: 年代, 九十, 了, 来 in 找来, 土 note.
- Stills: scratchpad fix3/stills/, motion fix3/motion-*.mp4
### Pass 3 review (fresh reviewer): no blockers, round-3 items all fixed
Found regressions off the opening path: some body-line cards sit 48pt right of the article column (slivers), cards with no picked meaning ignore the height cap, tip shown when its row is off screen (landscape phone), phrase card cuts the next line, proper-noun rows (Tǔ, "Robam (brand)") show in uncapped cards, scripts/desk-data.py + DEVELOPMENT.md still describe the old hero (rerunning would break the opening). Polish: glide has ~0.4 s dead time before moving, a few POS labels.
### Pass 3 fixes (builder)
- Cards snap to the article column; every card respects the height cap; tip hides when its row is off screen.
- Phrase cards never cut a line; proper-noun and brand rows (Tǔ, Robam) hidden at every size, Show All counts honest.
- Show All keeps the picked row in place. Waiting tooltip no longer covers the selection.
- scripts/desk-data.py is now the real pipeline (proved to reproduce desk-open.js exactly); translations in scripts/desk-translations.tsv; DEVELOPMENT.md updated.
- Glide: moves within ~70 ms, ~1.75 s for the long trip, no dead time; nav Download pill also moves focus to Installation.
- Phone: eye clears the headline; no lone 队。 at 360; short-phone layout no longer flips as the toolbar collapses. POS fixes: 有点, 黑板, 最, 旧.
- Checker opened every selectable word + a phrase per line at 16 sizes: 997 lookups, 0 issues.
- Left: a few slivers only after dragging windows to extremes. Stills: scratchpad fix4/stills/, motion fix4/motion-1440x900.mp4
### Pass 4 review (fresh reviewer): no blockers, 8 of 10 fixes hold everywhere
Generator reproduces both data files byte for byte; glide 1.76 s, starts in 66 ms; opening 1.96 / 5.92 / 6.77 s; CLS 0.00001; console clean.
Should fix: column snap gives way after ordinary window drags (sliver of 大, a cut bubble letter); part-line phrase cards at 1024x768 cut four lines; tip can lie across a window's side edge after drags.
Polish: 999x700 pick starts at the fold; failure tooltip covers the next line; 是 row wording; eye 2 pt under the desktop headline; card tops 1-3 pt under a line; Esc anywhere closes the hero card.
### Pass 4 fixes (builder)
- Windows stay on the stage: a drag can't cover the headline, subtitle, buttons or go off screen; it slides along the edge, no jumps.
- Cards always snap to the column after drags; a cut bubble is fixed by moving or capping the card. Phrase cards use the column width at every desktop size.
- Tip checks all four window edges, tries the mirrored side, hides if neither fits.
- 999x700 shows "Picked from context" on the first screen. Failure note sits beside the eye. 是 reads "v. to be". Eye clears the headline by ~4 pt. Cards keep 6 pt from lines. Esc only acts when the hero is in view or focused.
- Checks: every word and phrase at 10 sizes clean; 135 of 135 drag runs clean; opening timing unchanged (1.96 / 5.91 / 6.74 s).
- Stills: scratchpad fix5/stills/, motion fix5/motion/play-1440.mp4
### Pass 5 review (fresh reviewer): no blockers
~14,000 lookups over 38 drag runs and 11 sizes: 0 cut characters in article or chat lines; 0 tip problems on any edge. Opening, magnet, glide, Store link, phones, CLS, reduced motion all hold.
Should fix: window drag climbs past the copy in stair-step jumps; cards can cut window chrome text (address bar, "Language exchange", "iMessage") at 1280x689 / 1024x768; failure tooltip still lands on text for ~5 words.
Polish: 0.2 pt gaps after drags, a capped card showing only row "2", eye 1 pt above the quote box, Esc from a nav link, eye over 大林, lone 吗 beside the tip, heights under 640 touch the bottom.
### Pass 5 fixes (builder)
- Window drag slides along one straight edge around the copy; past the corner it glides back to the pointer (max 7 pt/frame extra), no jumps. 210 per-frame drags clean.
- Cards keep clear of window chrome text (address bar, "Language exchange", "iMessage", buttons). Failure note finds a spot covering no text, every word, 11 sizes.
- Eye centred between headline and quote box, keeps off names; tip widens to swallow a lone 吗; Esc works from the nav; under 640 pt tall the windows keep a bottom margin.
- 17,773 lookups in 59 runs clean (only flags: owner taste call, phrase cards beside long lines). Opening 1.92 / 5.89 / 6.72 s.
- Left: at 1024 after a Messages drag the 吧 tip sits left over the "Yes!" bubble; catch-up glide after the copy corner can take ~1 s.
### Pass 6 review (fresh reviewer): no blockers, not yet ready
~16,000 lookups and 96 frame-logged drags: no jumps, no cut lines or chrome text, failure note never on text, eye centred, Esc from nav, opening/magnet/glide/Store/phones unchanged.
Should fix: some Safari cards (他想让大家) rise above the page top onto the toolbar and black; two long phrase cards capped with no whole row; the tip lands on text (他 over rail row 3; left-flipped tips over Messages bubbles, incl. 吧 over "What's the plan?"); window catch-up after the copy corner trails the pointer ~1 s and is frame-rate dependent.
Polish: 5 pt toolbar overlap, tip touching rail rows, under 600 tall Messages inside the copy margin, a lone "to" on a phrase translation's second line.
### Pass 6 fixes + owner requests (builder, V 1219f)
- Safari cards stay below the page top; capped cards always show a whole row; tip treats text under it as a cost, left side only on a clear spot.
- Window drag: soft rubber-band edge (~10 pt give, copy never covered), springs back in ~0.28 s; corner catch-up ~0.2 s, frame-rate independent.
- Word cards: Pin, drag, resize like the app (phone: fixed). Pinned phrase cards no longer close on an outside click.
- Phrase cards: opening a word's list shows its pick with the blue row, check and "Picked from context". Phrase cards no longer grow past the screen bottom.
- Nav GitHub icon: "View the code" hover/focus label (style.css, index/terms/privacy).
- Screens: scratchpad fix7/qa/pin/, fix7/qa/phtip/, fix7/motion/drag-band-*.mp4
### Pass 7 review (fresh reviewer): 1 blocker, not ready
Holds: card roof (23,748 lookups), capped cards, rubber band (~10 pt give, 5 pt from copy, 0.25-0.3 s back), catch-up 0.2 s at 30/60/120 Hz, Pin/drag/resize mostly, opening/magnet/glide/Store/phones/CLS, GitHub tooltip.
Blocker: tip covers rail rows (说/他/大家 at 1440 rest hide rail row 3; phrase-card tips left on rail/热门/搜索 after scrolling). Should fix: phrase tip outlives its scrolled-away row; dropdowns low in a capped phrase card open out of view; pin carried from the lower demo half-applied; moved card's tip flips sides/straddles Safari's edge; keyboard order and a hidden Close tab stop.
### Pass 7 fixes (builder, V 1219g)
- Tip-on-text 0 across 23,748 lookups and ~5,000 phrase-dropdown opens (review 7 had 156 / 21-23 per size). Tip never straddles a window edge; hides under the card's fades; never flips mid-drag.
- Dropdowns low in a phrase card scroll into view. Hero always starts unpinned; word and phrase pins shared. Keyboard: Listen/Copy/Pin before the rows, no hidden Close stop, focus returns to the eye.
- Side effect: the strict rule hides the tip more (说/他/大家 at rest). Sent back: prefer card spots where the tip can show (e.g. open under the line), hide only as a last resort.

### Pass 8 fixes (builder, V 1219h)
- Tip visibility is now a strong factor in where word and phrase cards open. Hidden tips: words 199 -> 66 (review 8 had 43, but 156 of its tips sat on text); phrases at 1440 47 -> 16. Tip-on-text still 0 over 23,748 lookups.
- 他 and 大家 open under the line with the tip at 1440 and 1366. Rest state and `?play` timing unchanged.
- Still hidden: 说 at every desktop size (no legal spot; would need word cards allowed to hang off Safari's bottom like phrase cards, an owner call), Messages words after Messages is dragged right, a few phrase rows that open within a few pt of Safari's bottom.
- Known side effect: opening a hero phrase card resets a pin made in the lower demo (card.js shares the pin state).

### Pass 9 fixes (builder, V 1219i)
- Phrase cards grow up into free room before they scroll. 周六有空吗 with 吗 open keeps its phrase and translation in view at 1440, 1366 and 1024 (scroll 38 / 88 / 204 pt -> 0).
- Messages word cards open beside their own bubble when a whole card fits there. 周六 at 1440 is now 109 pt from the word (was 425). At 1366 nothing near fits whole, so it stays where it was. Phrase cards and words in the lower bubble still open past the reply bubble for the same reason.
- 最好吃的生煎 with 好吃 open shows its tip at 1440: the card may now move up to 48 pt (was 24).
- Word cards may hang off Safari's bottom edge under their line, like phrase cards. 说 now shows its tip at 1440 and 1366 (the only word that hid it; 47 of 47 tip words show it now).
- Rest state, `?play` beats and the phone are unchanged. Sweeps: 0 flags. Stills: scratchpad fix9/qa/.
- V 1219j (owner call): Messages word cards may cover the reply bubble whole and open near their word. 周六 at 1366 [639,502,999,666] -> [298,465,658,629]; 咖啡店 and 吗 at 1440 open 29 and 63 pt from their word, over the reply. 装修 and phrase cards stay put: no whole spot near them clears the eye, the window title and the bubbles. Stills: fix9/qa/j-*.
- V 1219k (review 10 fixes): a phrase card that grows or moves now gets the same cut checks as placement (rail rows with their numbers, quote box, Safari lines, bubbles) and keeps its edges 12 pt off windows; it stops at the last clean spot and scrolls for the rest. A word card that would cut the reply opens where it did before. A card nudged for its tip moves back when that row closes. Stills: fix9/qa/k-*.
- V 1219l (review 11): word cards and phrase cards on open keep their edges 12 pt off any visible window edge (moved up to 40 pt to a clean spot, tip kept; not during the opening). Stills: fix9/qa/l-*.
