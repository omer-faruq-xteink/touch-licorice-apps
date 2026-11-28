# Highlights Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Long-press-drag highlights in Instapaper first, then wallabag, Readwise, RSS and Hacker News (article and comments), kept per article and appended to `Public/MyClippings.txt`.

**Architecture:** A shared module `tools/gamekit/highlights.lua` (bundled like `offline.lua`) owns the index file, word hit-testing, the selection state (hold / move / up / continue), the clippings file and the long-press box. Each app's `wrap_para` records, per laid-out line, the byte offset of every word in the source text (`ln.wo`) and which document it belongs to (`ln.dk`); the app passes the lines on screen to the module and draws the module's marks.

**Tech Stack:** Lua (XTApp API 2.33), Python + lupa tests, `bundle_reader.py`, `lualint55.py`.

**Spec:** `docs/superpowers/specs/2026-11-28-highlights-design.md`

## Global Constraints
- Manifest `"api": "2.33"`, permissions add `"folders"`; no fallback for older firmware.
- `Public/MyClippings.txt` is append-only: never rewritten, never shortened.
- Clipping layout, exactly:
  `<title> (<site or feed>)\n- Your Highlight at <pct>% | Added on <Weekday>, <D> <Month> <YYYY> <HH:MM:SS>\n\n<text>\n==========\n`;
  for a Hacker News comment the first two lines are `<story title> (Hacker News comments)` and `- Your Highlight on a comment by <user> | Added on ...`.
- Hold = the host's `hold` (700 ms); a highlight ends where the finger lifts; lifting on the page's last word (or below the last line) continues it on the next page with the box "The highlight goes on: tap or drag to where it ends. Back ends it on the previous page."
- Long press on highlighted text opens the box Remove highlight (two taps) / Ask AI (only `UI.on()`) / Close; it does not start a new highlight. Taps keep turning pages.
- Pictures keep their long press (full screen).
- No sync to services, no notes.

## Review Focus
- An article re-fetched with changed text: a stored highlight whose bytes no longer match is found again by its text (`string.find`, plain), else not drawn (never drawn on wrong words).
- Text size or orientation changed after highlighting: the same words are underlined (offsets, not lines).
- Public folder write fails (no card, `ctx.files.folder` nil): the highlight is still kept in the app and the status line says the clipping could not be written.
- A drag that leaves the text area (into the bar or a picture line): the end clamps to the nearest word on the page, nothing crashes.
- A word that `wrap_para` split over two lines (longer than the width): both pieces are marked.

---

### Task 1: the module `highlights.lua`

**Files:** Create `tools/gamekit/highlights.lua`, `tools/gamekit/test_highlights.py`; Modify `tools/gamekit/bundle_reader.py` (`HIGHLIGHTS = ('highlights',)`), `tools/gamekit/README.md`.

**Interfaces (produced):** `local HL = require('highlights').new(E)` with
- E: `read(name)`, `write(name, s)` (private files), `public()` → folder object or nil, `now()` → `ctx.clock:now()` table, `measure(f, s)` → px of `s` in the line font `f`, `note(s)`, `refresh()`, `fit(s, font, w)`, `dims()` → W, H, `ask_ai(passage)` or nil.
- `HL.doc(dk, d)`: register a document: `d = { text, title, site, pct = function(offset) -> 0..100, by = nil|author, kind = 'article'|'comment' }`; stored highlights of `dk` are relocated against `d.text`.
- `HL.forget()`: drop registered documents (article left).
- Lines on screen are `{ { ln = line, x = left px, y = top px }, ... }`; a text line has `ln.s`, `ln.f`, `ln.h`, `ln.wo` (byte offset of each space-separated word of `ln.s` in its document's text), `ln.dk`.
- Selection: `HL.hold(x, y, rows)` → `'select'` | `'box'` | false (not on text); `HL.move(x, y, rows)`; `HL.up(x, y, rows)` → `'saved'` | `'continue'` | nil; `HL.going()` → true while continuing; `HL.next_page(rows)` (marking restarts at the first word); `HL.tap(x, y, rows)` → `'saved'` | `'continue'`; `HL.finish()` (Back / page turn while going: save up to the end of the previous page).
- Drawing: `HL.marks(row)` → list of `{ x1, x2, sel = bool }` for one row (underline spans, or selected spans to invert).
- Box: `HL.box()` → bool, `HL.box_draw(gg)`, `HL.box_tap(x, y)`, `HL.box_back()`.
- Storage: private `highlights.txt`, one line per highlight `dk \t a \t b \t epoch \t text` (text with `\n` as `\\n`); `a`, `b` byte offsets, `b` exclusive.

- [ ] **Step 1: failing tests** in `test_highlights.py` (lupa, a stub ctx with `files:folder('Public')`, a fixed clock Friday 28 November 2026 14:16:00):
  - `clip_format`: saving "quick brown" in doc `i1` (title "Fox", site "ex.com", pct 42) appends exactly `"Fox (ex.com)\n- Your Highlight at 42% | Added on Friday, 28 November 2026 14:16:00\n\nquick brown\n==========\n"`; a second highlight appends after it; removing one leaves the file byte-identical.
  - `comment_clip`: kind comment, by "pg", title "Story" → first lines `Story (Hacker News comments)` / `- Your Highlight on a comment by pg | Added on ...`.
  - `relocate`: stored (a=5, b=16, "quick brown") against a text where it moved 3 bytes right → marks on the new place; against a text without it → no marks.
  - `split_word`: a line pair from a long word (`wo` = one offset each) highlighted whole → both rows get marks.
  - `no_public`: `public()` returns nil → highlight kept, note contains "could not be written".
- [ ] **Step 2:** `python -I tools/gamekit/test_highlights.py` → FAIL (module missing).
- [ ] **Step 3:** implement; date words from `now()` (`weekday` 0 = Sunday, `month`, `day`, `year`, `hour`, `min`, `sec`), English names.
- [ ] **Step 4:** test → PASS; lint clean.

### Task 2: Instapaper

**Files:** Modify `apps/instapaper/src/main.lua`, `apps/instapaper/manifest.json` (api 2.33, `folders`), `apps/instapaper/bundle.py` (`shared=bundle_reader.OFFLINE + bundle_reader.HIGHLIGHTS`), `tools/gamekit/aiui.lua` (`M.open(passage)`: with a passage, every question in that conversation starts `About this passage from the article: "<passage>"` and the menu title says "About the passage"); Test `apps/instapaper/test_instapaper.py` (a highlights block).

**Interfaces:** consumes Task 1. `wrap_para(out, para, fname, width, indent, base)` gains `base` (byte offset of `para` in `data.text`, nil for title/meta) and sets `ln.wo`, `ln.dk = 'i' .. art.id`; `layout_article` passes the base of each paragraph (after a stripped `# ` / `> `: +2). `draw_article` draws `HL.marks` (sel: black box, the word redrawn white; else a 2 px underline under the word).

- [ ] **Step 1: failing tests** (in `test_instapaper.py`, an article of 3+ pages):
  - hold on a word, move two words right, up → `highlights.txt` has the three words, `MyClippings.txt` in the stub Public folder has the entry with the right percentage; the article draws an underline under those words.
  - change the text size, reopen → the same words underlined.
  - hold on the last word of page 1, up → page 2 shows, the box text above appears; tap a word on page 2 → one highlight spanning both pages; Back instead → ends at page 1's last word.
  - hold on highlighted text → box with `Remove highlight`, `Close` (AI off), and `Ask AI` when AI is on; Remove twice → no underline, `MyClippings.txt` unchanged.
  - hold on a picture line → full-screen picture as before.
  - manifest api is "2.33" and lists "folders".
- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3:** implement; all of Instapaper's existing tests stay green.
- [ ] **Step 4:** tests PASS, lint clean, bundle; **device test** (USB mode): make, cross-page, remove, Ask AI, check `Public/MyClippings.txt` on the card. No commit before the user confirms.

### Task 3: wallabag, Readwise, RSS
Same integration as Task 2 in each (`dk` = `'w' .. id`, `'r' .. id`, RSS `art.id`), each with the Task 2 test block adapted to its harness; RSS's local and CommaFeed articles both. Version bumps: wallabag 1.7.0, Readwise 1.6.0, RSS 1.7.0, Instapaper 1.6.0.

### Task 4: Hacker News (article and comments)
Article as Task 2 (`dk = 'h' .. story id`). Comments: each comment's lines carry `dk = 'c' .. comment id` and offsets into that comment's text, registered with `kind = 'comment', by = author, title = story title`; a selection may not leave its comment (the end clamps to the comment's last word); continuing over pages works inside one comment. Test: a highlight in a comment writes the comment clipping layout. Hacker News 1.6.0.

### Task 5: docs and release
READMEs (a **Highlights** section in each app, `MyClippings.txt` described in the root README), RELEASE_NOTES / `release/v0.28.0` (bullet, file rows, packages, SHA256SUMS), `site/test/test_whatsnew.py` green; commit and push only when the user asks; store updates after the device test.

## Rulings during the build
- Task 1: a selection is drawn as a frame around the selected words, not a black box with white
  text: the host draws text black even when asked for white (tools/gamekit/README.md), and large
  black areas ghost on e-ink. Saved highlights: a 2 px underline.
- Task 1: the "goes on" message is a banner at the top of the article (`HL.banner()`), not a box
  over the page, so the words to tap stay visible.
