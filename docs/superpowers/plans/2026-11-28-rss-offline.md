# RSS Offline Menu Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** RSS gets an Offline menu: tick feeds at any level, download their newest articles, read them without Wi-Fi.

**Architecture:** RSS uses the shared `tools/gamekit/offline.lua` (storage, boxes, action queue) like Instapaper, wallabag and Readwise. The module gains one function, a download over several lists; RSS adds the Offline menu, the feed tree and its hooks, grouped in one table (`OFR`) because `main.lua` is near the 200-locals limit.

**Tech Stack:** Lua (XTApp API 2.18), Python + lupa tests, `tools/gamekit/bundle_reader.py`, `lualint55.py`.

**Spec:** `docs/superpowers/specs/2026-11-28-rss-offline-design.md`

## Global Constraints
- At most 200 kept articles (`O.MAX`); text only.
- "Read" = progress ≥ 95 % or marked read.
- Failure handling as in the other apps (one network retry then skip; article error skips; token / 401–403 / 429 / full stops).
- CommaFeed articles are downloaded without `mark=1`; read and star made offline wait in `actions.txt`.
- Settings row "Offline copies" → "Recently opened copies".
- Instapaper, wallabag and Readwise behave exactly as before (their tests stay green).
- No commit until the user has tested on the device and asks.

## Rulings (from the Worker's API)
- The Worker's `/api/categories` gains `feed_ids` (every feed in the category and its subcategories; Task 4, user 2026-11-28). With it a ticked CommaFeed category downloads N **per feed**; from an older Worker without it, N **of the category list**. Unread, Starred and tags are one list each. A ticked local collection or folder downloads N per feed. The setting reads **Each: 5 / 10 / 20**.
- Only unread off adds `&read=all` for CommaFeed category / feed lists; local feeds use all items.
- Offline ids: CommaFeed `c<acct or 1>_<id>`, local `l<F.hash(feed_url|id)>` (the id `open_local_article` already uses). `pre()` is `''`: one offline list for all sources.

## Review Focus
- A ticked folder whose feeds were since removed, or a selection naming a collection that is gone: skipped, no crash.
- Download with no Worker set and only CommaFeed items ticked: stops with "set the Worker host", not a hang.
- Opening an offline CommaFeed article of account 2 while account 1 is chosen: the queued read goes with `acct=2`.
- A local feed whose fetch fails during Download now: its kept HTML is still used; counted as failed only when nothing is found.
- Offline list full mid-download (200): stops and says "offline list is full (200)".

---

### Task 1: `download_many` in offline.lua

**Files:** Modify `tools/gamekit/offline.lua` (M.download), `tools/gamekit/README.md`.

**Interfaces:**
- Produces: `M.download_many(title, jobs, n)`; `jobs` = `{ {kind=, id=}, ... }`; for each job in turn `E.list(kind, id, n, done)` (same wait / retry rules as now); the first n items of each answer are appended (duplicates by id dropped), then the existing one-by-one loop runs. An `E.list` error on one job is counted (`dl.lists_failed`) and the next job goes on, unless `M.repeats(err)` (then stop). Summary adds "N lists could not be loaded." when > 0. `M.download(kind, id, title, n)` = `M.download_many(title, {{kind=kind, id=id}}, n)`.

- [ ] Write the change; run `python -I apps/instapaper/test_instapaper.py`, `apps/wallabag/test_wallabag.py`, `apps/readwise/test_readwise.py` → all PASS (behaviour for one list unchanged).

### Task 2: offline articles in RSS (keep, list, open, delete, queue)

**Files:** Modify `apps/rss/src/main.lua`, `apps/rss/bundle.py` (`shared=bundle_reader.OFFLINE`); Test `apps/rss/test_rss.py`, `apps/rss/test_rss_local.py`.

**Interfaces:**
- Consumes: offline.lua (`require('offline').new(E)`).
- Produces: `OF` (module instance); `OFR.open_list()` (the Articles list, `list.kind = 'offline'`, rows from `OF.rows()`); `OFR.open(item)` (an offline article: `layout_article(OF.article(id))`, marks read: local → `Lib.mark`, CommaFeed → `OF.queue('read', id)`); extra = `src|acct|feed_url|item_id` via `extra_out` / `extra_in`.
- E hooks: `fetch` = CommaFeed `/api/article/<id>?max=TEXT_MAX` (no mark, `acct` from the item), local = the text `open_local_article` would show (full text via Worker when on, else the feed's HTML, else the summary with its note), returned as the JSON table `layout_article` takes; `copy` = the recently opened copy (`a<id>.txt` / `b<hash>.txt`); `send('read'|'star'|'unstar', id)` → `/api/mark` / `/api/star` with the item's `acct`.

- [ ] Tests first (each fails before the code):
  - `test_rss.py`: long-press an article → **Offline** → `o c1_103.txt` written, request has no `mark=1`; network down → menu **Offline (1)** → **Articles (1)** → open → text shown, `actions.txt` holds `read c1_103`; network back + restart → `/api/mark/103?read=1` sent, queue empty.
  - `test_rss_local.py`: keep a local article from its preview, network down, open from Articles → its text; long-press **Offline (1)** → Delete all (two taps) → `Offline (0)`.
  - Settings shows `Recently opened copies`.
- [ ] Implement; preview gets an **Offline / Remove offline** row; sources screen gets **Offline (N)** before Settings, long-press → `OF.delete_choice()`; `on_load` calls `OF.send_queued()`.
- [ ] All RSS tests PASS.

### Task 3: Offline menu, feed tree, Download now

**Files:** Modify `apps/rss/src/main.lua`; Test both RSS test files.

**Interfaces:**
- Produces: screen `'offline'` with rows **Articles (N)**, **Choose feeds (k chosen)**, **Each: 5 / 10 / 20** (tap cycles, default 10), **Only unread: on / off** (default on), **Download now**; saved in `offsel.txt` as JSON `{ each=10, unread=true, sel={ {src='cf', acct=, kind='unread'|'starred'|'category'|'feed'|'tag', id=, title=}, {src='local', file=, path={...}|nil, url=nil|<feed url>, title=} } }`.
- Screen `'offtree'`: CommaFeed account → rows Unread (whole account), Starred, Categories (from `/api/categories`, indented by depth), Feeds (`/api/feeds`), Tags (`/api/tags`); collection → whole collection, then folders (tap opens) and feeds. Left tick box toggles, the rest opens. Back goes up.
- `OFR.jobs()` → jobs for `OF.download_many`: CommaFeed one job per selection, except a category whose saved selection has `feed_ids` (from `/api/categories`, kept in `offsel.txt` when ticked; refreshed when the tree is opened again): one `feed` job per id; local one job per feed under the collection / folder now (expanded at download time; missing ones skipped). `E.list` for local jobs refreshes that feed (`Lib.refresh`) then returns its newest items (unread only when set); for CommaFeed `/api/list?kind=..&id=..&n=..[&read=all]&acct=..`.

- [ ] Tests first:
  - `test_rss_local.py`: tick a folder with two feeds, Each 5 → Download now → both feeds fetched, up to 5 each saved, summary "Saved 7 new…"; a selection whose folder is gone is skipped.
  - `test_rss.py`: tick category 7 → request `/api/list?kind=category&id=7&n=10`; Only unread off → `&read=all`; 429 on one article stops with the reason; `offsel.txt` survives a restart.
- [ ] Implement; All RSS tests PASS.

### Task 4: Worker: `feed_ids` in `/api/categories`

**Files:** `commafeed-opds/src/api.js` (the `/api/categories` walk), `commafeed-opds/test/api.mjs`, its README (API line).

- [ ] Test first: `check('category feed ids', JSON.stringify(r.items[0].feed_ids) === '["…","…"]')` with the mock's Tech feeds (and a subcategory's feeds included in its parent's list); run `npm test` → FAIL.
- [ ] Add `feed_ids: [String(id), ...]` (own feeds, then the subcategories', depth first); `npm test` → PASS. Commit only when asked; deploying is the user's.
- [ ] RSS test: a category answer with `feed_ids` ['10','11'] → Download now asks `/api/list?kind=feed&id=10…` and `…id=11…`.

### Task 5: bundle, docs, release files

**Files:** `apps/rss/manifest.json` (1.6.0), `apps/rss/README.md` (an **Offline reading** section), root `README.md` row, `RELEASE_NOTES.md` + `release/v0.27.0/RELEASE_v0.27.0.md` (RSS row), `release/v0.27.0/rss.xtapp` + `SHA256SUMS`.

- [ ] `python apps/rss/bundle.py`; `python -I ../lualint55.py apps/rss/index.lua` clean; every test of the four apps PASS.
- [ ] Ask the user for a device test (USB mode); no commit until they confirm.
