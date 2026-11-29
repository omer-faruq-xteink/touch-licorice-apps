# Highlight Review Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A new app, Highlight Review (`apps/hlreview`), that brings the highlights of `Public/MyClippings.txt` back on a spaced schedule with active recall, and shows them on the lock screen, as the cover and in a desk widget.

**Architecture:** A pure Lua module `src/clip.lua` (parsing, ids, the index, scheduling, cloze, the outside-the-app pick) tested alone under lupa; `src/main.lua` on `tools/gamekit` for the screens; `src/lock/lock.lua` bundled into `lockscreen.lua` that only reads a small file the app writes. The packager learns the manifest's `widgets` and packs their layout files.

**Tech Stack:** Lua 5.4/5.5 (XTOS Licorice API 2.33), `tools/gamekit`, Python + lupa tests, `xtpack.py`.

**Spec:** `docs/superpowers/specs/2026-11-29-highlight-review-design.md`

## Global Constraints
- `app_id` `hlreview`, display name `Highlight Review`, version `1.0.0`, `api` `2.33`, permissions `["folders"]` (no `net`).
- Never write to `Public/MyClippings.txt`; read it only (folder `read`, `size`).
- Lua memory about 1 MB; lock-screen session 2000 ms in all; on_draw 1500 ms; heavy work in input callbacks with `pcall(function() ctx.budget:extend() end)`; at most 512 private files.
- Intervals 1, 3, 7, 21, 60, 180 days; daily count 3 / 5 / 10 / 20, default 5; modes `recall` (default) / `reread`.
- English UI text; e-ink: black on white only (the host cannot draw white text on black).
- Up to about 2000 highlights planned.

## Review Focus
1. No `Public` folder or no MyClippings.txt: the home screen explains where highlights come from, no error (Task 3 test `empty_state`).
2. The file's last entry is still being written (no closing `==========`): it is not taken and the read offset stops before it (Task 1 test `partial_tail`).
3. A very long passage: cut on cards, the lock file and the widget; the widget snapshot's JSON stays at or under 4096 bytes (Task 5 test `snapshot_size`).
4. The clock not valid (`valid = false`) or the day changing while the app is open: the day comes from `epoch_sec`, the daily set is made again on a new day (Task 2 test `day_change`).
5. Turkish / non-ASCII passages: cloze and cutting never split a UTF-8 character (Task 2 test `utf8_cloze`, Task 5 `snapshot_size` with a Turkish passage).

---

### Task 1: Parsing and the index (`src/clip.lua`)

**Files:**
- Create: `apps/hlreview/src/clip.lua`, `apps/hlreview/test_clip.py`

**Interfaces:**
- Produces (module table `C`):
  - `C.parse(text) -> entries, used` — entries `{ head, title, source, kind = 'Highlight'|'Note', place, added, text }`; `used` = bytes up to and including the last complete `==========\n`. `place` is the meta line's part before ` | Added on` without `- Your Highlight `/`- Your Note ` (e.g. `at 42%`, `on a comment by alice`, `on an AI answer`). `title`/`source`: head split at the last ` (` … `)`.
  - `C.id(head, text) -> string` — 8 hex chars, FNV-1a 32-bit of `head .. '\n' .. text`.
  - `C.merge(ix, entries, today) -> added` — adds new highlights (state `new`, `step` 0, `due` = today, `born` = today); a Note sets `note` on the nearest earlier highlight with the same head and place (a later note replaces it); an id already present is skipped; returns how many were added.
  - `C.encode(ix) -> files` and `C.decode(files) -> ix` — `files` = `{ ['sched.txt'] = s, ['t1.txt'] = s, ... }`: `sched.txt` one line per item `id \t step \t due \t state \t shard \t title \t source \t added`; text shards `tN.txt` of 100 items each, lines `id \t text \t note` (`\t`, `\n`, `\` escaped as in highlights.lua).
  - `C.text(ix, id, read) -> text, note` — loads the item's shard through `read(name)` on demand (only one shard kept in memory).

- [ ] **Step 1: Write the failing tests** in `test_clip.py` (lupa, loads `src/clip.lua`):
  - `parse_basic`: a sample with an article highlight, a Hacker News comment highlight, an AI-answer highlight and a Note → 4 entries; titles `Fox`, `Story`, `Story`; sources `ex.com`, `Hacker News comments`, `AI answer`; places `at 42%`, `on a comment by alice`, `on an AI answer`.
  - `note_pairing`: highlight A at 42%, highlight B at 50%, note at 42% → A.note set, B.note empty; a second note at 42% replaces the first.
  - `partial_tail`: text ending in an entry without `==========` → that entry not returned, `used` ends at the previous separator.
  - `merge_idempotent`: merging the same entries twice adds 0 the second time; the same text under another head is a separate item.
  - `roundtrip`: 250 items → `encode` gives `sched.txt` and `t1.txt`..`t3.txt`; `decode` + `C.text` give back each text and note, including tabs and newlines.

- [ ] **Step 2: Run** `python -I apps/hlreview/test_clip.py` — Expected: FAIL (module missing).
- [ ] **Step 3: Implement** `src/clip.lua` with the interfaces above.
- [ ] **Step 4: Run** the same command — Expected: `clip: parsing and the index OK`.

### Task 2: Scheduling, the daily set, cloze, the outside pick

**Files:**
- Modify: `apps/hlreview/src/clip.lua`, `apps/hlreview/test_clip.py`

**Interfaces:**
- Produces:
  - `C.day(epoch_sec, utc_offset_sec) -> integer` — local day number (`(epoch + offset) // 86400`).
  - `C.LADDER = { 1, 3, 7, 21, 60, 180 }`.
  - `C.daily(ix, today, n) -> ids` — due items (`state ~= 'done'`, `due <= today`, already seen) most overdue first, then `new` items newest `born` first (ties: later in the file first), at most `n`.
  - `C.grade(item, answer, today)` — `answer` one of `remembered`, `ok` (step + 1, due = today + LADDER[step]), `forgot`, `important` (step 1, due = today + 1), `done` (state `done`); a graded item's state becomes `seen` (unless done).
  - `C.cloze(text) -> masked, hidden` — hides 2 words (3 when the passage has 25 words or more): candidates are words of 5+ characters (letters or digits, UTF-8 counted as characters) not in a short stop list (English and Turkish), spread by taking the longest from each third; each hidden word becomes `______`; a passage of fewer than 5 words returns `text, {}`.
  - `C.outside(ix, today_ids, k) -> ids` — the spec's order: seen and not in `today_ids`, then new and not in `today_ids`, then `today_ids`; shuffled within each group by a seed of the day; at most `k`.

- [ ] **Step 1: Write the failing tests:**
  - `ladder`: remembered from step 0 → due today+1; again → +3; … step 6 stays at 180; forgot → +1 and step 1; done → never in `daily`.
  - `daily_order`: 3 due (overdue 5, 2, 0 days) and 4 new (born days 10, 11, 12, 12) with n = 5 → the 3 due in that order, then the two born on day 12.
  - `day_change`: `C.day` of 23:59 and 00:01 local differ by one; with `utc_offset` 10800 the boundary moves 3 hours.
  - `utf8_cloze`: Turkish passage `Yabancılara tanınan ekonomik ayrıcalıklar kaldırıldı ve üretim araçları millîleştirildi.` → 2 or 3 blanks, the masked text is valid UTF-8 (every byte sequence decodes), hidden words come back by replacing blanks in order.
  - `cloze_short`: `Hello there world` → unchanged, no hidden words.
  - `outside_rule`: with seen items not today, new items and today's set → seen ones first; with no seen items → new ones not in today; with only today's set → today's set; never empty when the index has any non-done item.
- [ ] **Step 2: Run** `python -I apps/hlreview/test_clip.py` — Expected: FAIL on `ladder`.
- [ ] **Step 3: Implement** the functions.
- [ ] **Step 4: Run** — Expected: `clip: scheduling OK` after the Task 1 line.

### Task 3: The app (`src/main.lua`, manifest, bundle)

**Files:**
- Create: `apps/hlreview/manifest.json`, `apps/hlreview/bundle.py` (gamekit + `src/clip.lua` as a module + `src/main.lua`, like `apps/wikipedia/bundle.py`), `apps/hlreview/src/main.lua`, `apps/hlreview/test_hlreview.py` (`tools/gamekit/harness.py` `Game`, a stub `ctx.files:folder('Public')` with `read(name, off, len)` and `size(name)`)

**Interfaces:**
- Consumes: everything of Task 1–2.
- Produces: screens `home`, `review`, `all`, `item`, `settings`; private files `sched.txt`, `tN.txt`, `read.txt` (bytes read), `today.txt` (`day \t id,id,...`), `cfg.txt` (`mode=`, `daily=`, `lock=`, `cover=`); a function `refresh_outside()` (empty in this task, filled by Tasks 4–5) called after `on_load`'s import and after each review.
- Home texts: `Highlight Review`, `Today: N highlights` (or `All done for today` when 0 left), buttons `Start`, `All highlights`, `Settings`; empty state lines naming the six apps and `Public/MyClippings.txt`.
- Review card: header title, source and the added date, `k / n`; recall mode: masked text (or the note with `Note:` and the passage hidden), `Tap to reveal`, then `Remembered` / `Forgot`; a passage of fewer than 5 words asks `Do you remember where it comes from?`; reread mode: whole text and note, `Important` / `OK` / `Done`. After the last card: `Done for today` and back to home.
- All highlights: grouped by title, newest first, paged; a row opens `item` with `Review now` (adds it to today's set front), `Hide` / `Bring back`.
- Settings: `Mode: Recall first|Just reread`, `Daily: 3|5|10|20`, `Lock screen: on|off`, `Cover: on|off` (the last two only store the choice in this task).
- Import on load: read MyClippings.txt from the stored offset (64 KB pieces, `ctx.budget:extend()` before each), parse, merge, save; a file smaller than the offset is read from 0 again (ids keep their schedules).

- [ ] **Step 1: Write the failing tests** in `test_hlreview.py`:
  - `empty_state`: no Public folder → home shows `Public/MyClippings.txt` and `Instapaper`; no error drawn.
  - `import_and_home`: a file with 7 highlights → `Today: 5 highlights`; restarting with 2 more appended reads only the new bytes (stub records offsets) and keeps the first 7's schedule.
  - `recall_flow`: Start → a card with `______` and `Tap to reveal`; tap → full text, `Remembered` → next card `2 / 5`; after 5 → `Done for today`, home `All done for today`; `sched.txt` shows step 1, due tomorrow for those.
  - `note_prompt`: an item with a note shows `Note: ...` and not the passage until the tap.
  - `reread_mode`: Settings Mode → `Just reread`; a new day's card shows the whole text with `Important` / `OK` / `Done`; Done → state done, not in later daily sets.
  - `all_list`: All highlights groups by title; Hide removes it from today; Bring back restores.
  - `day_change`: advance the stub clock past midnight → a new daily set (today.txt day changes).
  - `back_key`: Back on the outermost screen returns false (the host offers to exit); Back on the card returns home.
- [ ] **Step 2: Run** `python -I apps/hlreview/test_hlreview.py` — Expected: FAIL (no app).
- [ ] **Step 3: Implement** manifest, bundle, main.lua.
- [ ] **Step 4: Run** both test files and `python -I tools/lualint55.py apps/hlreview/index.lua` — Expected: all pass, `lualint55: no problems`.

### Task 4: Lock screen and cover

**Files:**
- Create: `apps/hlreview/src/lock/lock.lua`; Modify: `apps/hlreview/bundle.py` (a `bundle_lock()` like xkcd's, writing `lockscreen.lua` from gamekit + `src/lock/lock.lua`), `manifest.json` (`"lockscreen": { "enabled": true, "entry": "lockscreen.lua", "interval_sec": 3600 }`), `src/main.lua`, `test_hlreview.py`

**Interfaces:**
- Produces: private file `lock.txt`: first line `due \t day`, then up to 24 lines `title \t source \t text` (text cut to 600 bytes at a character boundary), chosen by `C.outside(ix, today_ids, 24)`; `lock.lua` draws line `(hour % n) + 1` (hour from `ctx.clock:now()`, 0 when not valid): a quote card (passage wrapped to the width, title and source under it, `N to review today` at the bottom, `Highlight Review` small at the top); nothing to show → `Open Highlight Review to import your highlights.`
- Cover: an offscreen layer 480×800 (fully transparent), an opaque card in the lower part (`y` from 470 to 790: white box with a 2 px border, passage up to 8 lines, title), `ctx.lockscreen:set_wallpaper(layer)`, then `layer:release()`; done in `refresh_outside()` when cover is on.
- Settings: Lock screen on → `ctx.lockscreen:set_default()`; off → `clear_default()`; shown state from `is_default()` on each draw of Settings. Cover on → set the wallpaper; off → `clear_wallpaper()`; shown from `is_wallpaper()`.

- [ ] **Step 1: Write the failing tests:** `lock_file` (after import, `lock.txt` has a due count and 1–24 quote lines, none from today's set while others exist); `lock_draw` (run `lockscreen.lua` in a fresh Lua state with that `lock.txt` and hour 5 → draws the 6th line's title, within 2000 ms of harness time and with no error); `lock_empty` (no `lock.txt` → the import hint); `cover` (Cover on → the stub records `set_wallpaper` with a 480×800 layer and releases it; off → `clear_wallpaper`); `lock_setting` (Lock screen on → `set_default` called).
- [ ] **Step 2: Run** — Expected: FAIL on `lock_file`.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** both test files and lint — Expected: pass.

### Task 5: Desk widget and the packager

**Files:**
- Create: `apps/hlreview/widgets/quote_2x1.json`, `apps/hlreview/widgets/quote_2x2.json`; Modify: `xtpack.py` (validate `widgets`: at most 8, `id` `[a-z0-9_]{1,23}`, `layouts` keys `1x1|2x1|2x2`, each file present, JSON object at most 8192 bytes, at most 48 nodes; pack each layout file into the DATA section under its path, e.g. `widgets/quote_2x2.json`), `manifest.json` (`"widgets": [ { "id": "quote", "name": "Highlight", "layouts": { "2x1": "widgets/quote_2x1.json", "2x2": "widgets/quote_2x2.json" } } ]`), `src/main.lua`, `test_hlreview.py`

**Interfaces:**
- Layouts: 2×2 — `title` (style `label`, 1 line) at the top, `text` (style `caption`, 8 lines) under it, `source` (caption, 1 line) at the bottom; 2×1 — `text` 4 lines and `title` 1 line.
- Snapshot pushed in `refresh_outside()` when `ctx.widget` exists: `text` and `title` and `source` each `{ text = first, timeline = { { at = local midnight of day d in UTC seconds, text = ... } x 7 } }` from `C.outside(ix, today_ids, 7)` (repeat when fewer); passages cut so the encoded JSON stays at or under 4096 bytes; `expires_at` = the last entry's `at` + 86400; `open = { page = 'review' }`. On `ctx.launch.open.page == 'review'` the app opens on the review.

- [ ] **Step 1: Write the failing tests:** `widget_publish` (stub `ctx.widget` records `publish('quote', snap)`: 7 timeline entries a day apart starting at the coming local midnight, `expires_at` set, `open.page == 'review'`); `snapshot_size` (seven 3000-byte Turkish passages → JSON at or under 4096 bytes and valid UTF-8); `no_widget` (ctx.widget nil → no error); `launch_review` (ctx.launch.open.page = 'review' → the first screen is the review); and in a new `tools/test_xtpack_widgets.py`: a temp app with a widget packs without error and its DATA section lists `widgets/quote_2x2.json`; a layout with 49 nodes is refused.
- [ ] **Step 2: Run** — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the tests, then `python -I xtpack.py apps/hlreview` — Expected: a package is written.
- [ ] **Step 5: Device checkpoint** (user): install, place the widget on the Dynamic Desk. If the installer refuses the package or the cell stays "Open the app to show content" after opening the app, record what happened; the widget layout packing is the unverified part (the API doc says layout files are "packed like data_files").

### Task 6: Icon, docs, store, release

**Files:**
- Modify: `tools/make_icons.py` (an icon for `hlreview`: a quotation mark over lines), `tools/store_export.py` (`STORE_API['hlreview'] = '2.33'`), `tools/site_catalog.py` (category `Tools`), `README.md` (intro table, a section, the test command), `RELEASE_NOTES.md` and `release/v0.28.0/RELEASE_v0.28.0.md` (a `**New: Highlight Review**` bullet, Files table, the summary's All apps row), `release/v0.28.0/hlreview.xtapp` + `SHA256SUMS.txt`
- Create: `apps/hlreview/README.md`

- [ ] **Step 1:** Generate the icon (`python -I tools/make_icons.py hlreview`) and write the README (what it does, the two modes, lock screen / cover / widget, files and tests).
- [ ] **Step 2: Run** `python -I site/test/test_whatsnew.py` — Expected: `all passed`.
- [ ] **Step 3:** Build the package into the release folder, refresh `SHA256SUMS.txt`, run every hlreview test once more.
