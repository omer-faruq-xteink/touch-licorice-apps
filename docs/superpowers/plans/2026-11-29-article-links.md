# Links in articles Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Inline `[URL]` marks after link text in RSS and Hacker News. A tap on a mark opens a box with Open, QR code and Close.

**Architecture:** Links travel the way images already do. A request flag `links=1` makes the Worker return a `[[url:N]]` marker inside the text plus a `links` array; the on-device HTML converters produce the same. A shared gamekit module `links.lua` covers these steps:
- it turns markers into ` [URL]` words and keeps a byte-offset → link table;
- it hit-tests and draws the marks;
- it runs the box and QR view.

Each app's word wrapper tags `[URL]` words with their link.

**Tech Stack:** Lua 5.5 (device, lupa tests), Cloudflare Worker JS (`node` tests), gamekit bundler.

**Spec:** `docs/superpowers/specs/2026-11-29-article-links-design.md`

## Global Constraints
- API 2.33; Lua with 32-bit integers and single floats (no literals past 2^31-1); on_draw 1500 ms; `ctx.budget:extend()` before heavy work.
- `links=1` only: an older app never sees markers; an older Worker's plain text shows as now.
- Only `http(s)` links; no `javascript:`, `mailto:`, in-page `#`; relative links made absolute; empty or image-only link text dropped; at most 100 per article.
- QR through `ctx.qr:encode(url)` only.
- `[URL]` never reaches MyClippings.txt or Readwise.
- Worker: deploy once its tests pass (user allowed, 2026-11-29). No commits until the user asks.

## Review Focus
- The text cut at `max` in the middle of a marker (`...[[url:1`): no raw marker shows (Task 1, Task 4 tests).
- A literal "[URL]" written in an article, not a link: not tappable, and kept in highlights (Task 2 test).
- A link inside a heading, quote or list item: the mark sits right and the highlight offsets still match (Task 4 test).
- Back after two Opens returns through both pages to the article's own page (Task 4, Task 5 tests).
- A cached or offline copy made before this change (no `links`): shows as now, no error (Task 4 test).

---

### Task 1: Worker `links=1`

**Files:**
- Modify: `../commafeed-opds/src/api.js` (`textAndImages` → also links; the three handlers pass `links=1`; header comment)
- Test: `../commafeed-opds/test/api.mjs`

**Interfaces:**
- Produces: with `links=1`, replies of `/api/article/<id>`, `/api/read` and `/api/feed?id=` carry `text` with `[[url:N]]` right after each kept link's text, plus `links: [{ t, u }]` (N is 1-based). Without the flag: unchanged bytes.

- [ ] **Step 1:** tests in `test/api.mjs`, using the existing `readCall`:
  - `?url=…&links=1` on a page with `<a href="/x">report</a>` gives text containing `report[[url:1]]` and `links[0].u === 'https://news.example/x'`;
  - `mailto:`, `#top`, `javascript:` and `<a href="/y"><img …></a>` are not kept;
  - 120 links give 100;
  - without `links=1` there is no `links` key and no `[[url:`;
  - `max` cutting a marker leaves no `[[url` fragment;
  - `images=1&links=1` together keep both markers.
- [ ] **Step 2:** `npm test` → the new asserts FAIL.
- [ ] **Step 3:** In `api.js`, rename `textAndImages(html, pageUrl, max, withImages, ctx)` to `textImagesLinks(html, pageUrl, max, { images, links }, ctx)`.
  - Before `htmlToText`, rewrite each kept `<a href>…</a>` to `…[[url:N]]`, resolving `href` with `new URL(href, pageUrl)`.
  - Strip a trailing partial marker as the code does for `img`.
  - Drop entries whose marker did not survive the cut.
  - Return `links` only when asked.
  - Update the header comment lines.
- [ ] **Step 4:** `npm test` → PASS.

### Task 2: Shared `tools/gamekit/links.lua`

**Files:**
- Create: `tools/gamekit/links.lua`, `tools/gamekit/test_links.py`
- Modify: `tools/gamekit/bundle_reader.py` (`LINKS = ('links',)`), `tools/gamekit/bundle.py` if shared names are listed there

**Interfaces** (module returned by `require`-style shared loading, like `highlights`):
- `L.accept(href, base) -> url|nil`: the Global Constraints filter, made absolute against `base`.
- `L.prepare(text, links) -> shown, hl, at`:
  - `shown` has each `[[url:N]]` replaced by ` [URL]`;
  - `hl` is the same as `shown`, but each such ` [URL]` is 6 spaces (same byte offsets), for `HL.doc`;
  - `at[offset of "[URL]" in shown] = { t, u }`;
  - a marker whose N has no entry becomes nothing.
- `L.word(at, off) -> link|nil`: what a wrapper calls per word; lines get `ln.lk = { [word index in line] = link }`.
- `L.draw_line(gg, ln, x, y, font, small, measure)`: draws `ln.s`, with each `lk` word drawn in `small` font, bottom-aligned, inside the slot the body font gives "[URL]". Other words stay where `measure` puts them, so highlight marks still line up.
- `L.hit(rows, x, y, measure) -> link|nil`: `rows` as `HLX.rows()` gives (`{ ln, x, y }`); the slot ± 8 px horizontally, the line ± 4 px vertically.
- Box:
  - `L.open(link)`, `L.close()`, `L.is_open()`, `L.qr_open()`.
  - `L.draw(gg, W, H, F)`: the link text cut to 3 lines, the address wrapped, buttons Open / QR code / Close.
  - `L.tap(x, y) -> 'open'|'close'|nil`: QR code switches to the QR view inside the module; a tap on the QR view returns to the box.
  - `L.key(k) -> 'close'|nil` (Back).
  - The QR image comes from `ctx.qr:encode` and is released on close; "Address too long for a QR code" when encode fails.

- [ ] **Step 1:** `test_links.py` (lupa, the style of `test_highlights.py`):
  - prepare offsets: `at` points at the "[URL]" bytes in `shown`;
  - `hl` has the same length as `shown`;
  - an unknown N and a literal "[URL]" in the text are not in `at`;
  - `accept`: relative → absolute; `mailto:`, `#`, `javascript:` → nil;
  - `hit` inside and outside the slot;
  - box taps → 'open' / QR view / 'close', and the QR is released on close;
  - a 32-bit literal scan of `links.lua`.
- [ ] **Step 2:** `python -I tools/gamekit/test_links.py` → FAIL (no module).
- [ ] **Step 3:** Implement `links.lua` and the bundler names.
- [ ] **Step 4:** Test → PASS; `python tools/lualint55.py tools/gamekit/links.lua` clean.

### Task 3: Highlights drop the spaces left by marks

**Files:** Modify `tools/gamekit/highlights.lua` (the text written by `clip()` and sent by `M.push`); Test `tools/gamekit/test_highlights.py`

- [ ] **Step 1:** Test: a doc text `"new report       is out"` (6 spaces where a mark was) → MyClippings and the Readwise payload get `"new report is out"`. The stored item keeps its raw text, so relocation still matches.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** One helper `clean(t)` = `t:gsub('  +', ' ')`, applied where the clip text and the send text are built.
- [ ] **Step 4:** `python -I tools/gamekit/test_highlights.py` → PASS.

### Task 4: RSS

**Files:**
- Modify:
  - `apps/rss/src/main.lua`;
  - `apps/rss/src/feeds.lua` (`F.html_to_text` gets an optional `links` list: `<a href>` remembered on open, `[[url:N]]` emitted at `</a>` when kept by `L.accept`);
  - `apps/rss/bundle.py` (`+ bundle_reader.LINKS`);
  - `apps/rss/manifest.json` (1.8.0).
- Test: create `apps/rss/test_rss_links.py` (built on `test_rss.py`'s fake request and QR mock).

**Interfaces:** consumes Task 1's reply and Task 2's `L.*`.

- [ ] **Step 1:** `test_rss_links.py`:
  - every Worker path the app asks (`/api/article/`, `/api/read`, `/api/feed?id=`, offline copies) includes `links=1`;
  - a reply with `links` shows a `[URL]` word, and a tap on it opens the box with the address;
  - **QR code** → `qr_made` is the URL;
  - **Open** asks `/api/read?…url=<link>…links=1` and shows that page; Back → the article on the same page; two Opens then Back twice → the article;
  - a reply without `links` (an old Worker), and a cached copy from before, show no `[URL]` and no error;
  - a link in a `# ` heading and in a `> ` quote is tappable;
  - a highlight across a mark saves text without "[URL]";
  - a feed read on the reader (`F.html_to_text`) gets marks;
  - a tap away from a mark still turns the page.
- [ ] **Step 2:** `python -I apps/rss/test_rss_links.py` → FAIL.
- [ ] **Step 3:** Implement:
  - `layout_article`: `L.prepare` on `data.text` / `data.links`; lay out `shown`; `HL.doc` gets `hl`.
  - `wrap_para`: sets `ln.lk` via `L.word`.
  - `draw_article`: draws `lk` lines with `L.draw_line`.
  - `tap` (article): `L.hit` before `FULL.tap` / page turn.
  - `on_draw` / `on_input` / Back: the box first when it is open.
  - Open: push `{ data, page, id }` (at most 5) and lay out the page with `art.id = 'lu' .. F.hash(url)`. Open is a user request: it may wake Wi-Fi, through `net_submit` like pictures. Without a Worker it says "Set a Worker in Settings to open links".
  - `article_back`: pops first.
  - Cache names: hash the path, which now includes `links=1`.
- [ ] **Step 4:** All RSS tests: `python -I apps/rss/test_rss_links.py`, `test_rss.py`, `test_rss_local.py`, `test_rss_offline.py`, `test_feeds.py`, `test_ai.py` → PASS; `python apps/rss/bundle.py`; lint.

### Task 5: Hacker News

**Files:**
- Modify:
  - `apps/hackernews/src/hn.lua` (`N.text(html, links)`: `<a href="u">t</a>` → `t[[url:N]]` when kept);
  - `apps/hackernews/src/main.lua`;
  - `apps/hackernews/bundle.py` (`shared += 'links'`);
  - `manifest.json` (1.7.0).
- Test: create `apps/hackernews/test_hn_links.py` (built on `test_hackernews.py`).

- [ ] **Step 1:** Tests:
  - the story's `/api/read` asks `links=1`;
  - article marks, the box, QR, and Open → a page (title = link text, no comments); Back → the story on the same page;
  - a comment with `<a href>` shows a mark that opens the box; Back after Open → the same thread level and page;
  - an old Worker's reply without `links` shows as now;
  - a highlight across a mark has no "[URL]".
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement:
  - `add_text` and `HLX.wrap` take the `at` table from `L.prepare` and set `lk`;
  - `HLX.doc` gets `hl`;
  - line drawing goes through `L.draw_line`;
  - `tap` uses `L.hit`, with the box first;
  - Open pushes `{ S, screen, levels page }` (at most 5) and opens a page document with `row = { title = link.t, url = link.u }` through the same `/api/read` path;
  - `back()` pops first.
- [ ] **Step 4:** All HN tests (`test_hn_links.py`, `test_hackernews.py`, `test_ai.py`, `test_foryou.py`, `test_lock.py`) → PASS; bundle; lint.

### Task 6: Release chores and Worker deploy

- [ ] `apps/rss/README.md` and `apps/hackernews/README.md`: a short "Links" paragraph. Root `README.md`, `RELEASE_NOTES.md` and `release/v0.28.0/` notes (or v0.29.0 if 0.28.0 is published by then). Also `tools/store_export.py` versions.
- [ ] Build packages; `SHA256SUMS.txt`.
- [ ] Worker:
  - `npm test` → PASS, then `npx wrangler deploy`;
  - check `/api/read?url=…&links=1` live, and the same without `links=1` (unchanged).
- [ ] Run every touched test file once more; then the final review on the most capable model.
