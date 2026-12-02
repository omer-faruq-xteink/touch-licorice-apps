# Web (text web browser) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A new Ink App "Web" that searches the web from the reader (Brave, Tavily, Exa, LangSearch, Marginalia with the user's own keys) and reads pages as text through the rss-opds Worker, with saved results of the last N searches, bookmarks, history, offline copies, highlights and AI.

**Architecture:** A reading app built like RSS: `apps/web/src/*.lua` bundled by `tools/gamekit/bundle_reader.py` with the shared `offline`, `highlights`, `links`, `ai`, `aiui`, `imgview` modules. Search engines are one module each with the same interface; storage formats live in one pure module; the page viewer is RSS's article viewer (copied from `apps/rss/src/main.lua` and trimmed), opening any address through the Worker's `/api/read?links=1`.

**Tech Stack:** Lua 5.5 (device), lupa (Lua 5.4) tests in Python, `xtpack.py`, `tools/lualint55.py`.

**Spec:** `docs/superpowers/specs/2026-12-03-web-browser-design.md`

## Global Constraints

- manifest: `"app_id": "web"`, `"display_name": "Web"`, `"version": "1.0.0"`, `"api": "2.33"`, `"permissions": ["net", "folders"]`; no fallbacks for older firmware.
- Device Lua is 5.5 with 32-bit integers and single floats; no integer literal above 2^31-1; a main chunk may not have more than 200 locals (group state in tables, as RSS's `LX`, `OFR`, `FULL`).
- `on_draw` must stay well under 1500 ms; long work goes in `on_input` with `ctx.budget:extend()` as in RSS.
- Back is handled on the key's up event; the outermost screen (Home) returns false so the reader offers to exit.
- Folder names shown to the user come from `kit`-style `ctx.files.path` (see `tools/gamekit/test_folders.py`); `tools/gamekit/test_folders.py` must keep passing.
- No DuckDuckGo, Google, Jina or Kiwix. The rss-opds Worker is not changed.
- One file per engine: `apps/web/src/brave.lua`, `tavily.lua`, `exa.lua`, `langsearch.lua`, `marginalia.lua` (bundled as modules, reached with `require`).

## Review Focus

- An engine answers 401 (bad key) or 429 (quota): the results screen says "Brave: key refused" / "Brave: quota used up", not "bad json" (T1 parse_error test, T3 test).
- The chosen engine has no key: Search opens that engine's Settings with a note, and sends nothing (T3 test).
- A query with Turkish or other non-ASCII letters and `&`, `"`: URL-encoded for Brave, JSON-escaped for Tavily and Exa (T1 test).
- A saved result list opened with no Worker host set, or the Worker failing on a page (4xx, paywall): the page screen shows the error and a QR code of the address to open on a phone (T4 test).
- Lowering N in Settings below the number of saved lists drops the oldest lists and their files (T2 test).

---

### Task 1: Search engines

**Files:**
- Create: `apps/web/src/engines.lua`, `apps/web/src/brave.lua`, `apps/web/src/tavily.lua`, `apps/web/src/exa.lua`, `apps/web/src/langsearch.lua`, `apps/web/src/marginalia.lua`
- Test: `apps/web/test_engines.py` (loads the six files with lupa, a fake `ctx.json` from Python's json)

**Interfaces:**
- Produces, each engine module returns:
  - `id` (`'brave'|'tavily'|'exa'|'langsearch'|'marginalia'`), `label` (`'Brave'|'Tavily'|'Exa'|'LangSearch'|'Marginalia'`)
  - `credit`: nil, or a line the results list shows under the results (Marginalia: `'Results: Marginalia Search (CC-BY-NC-SA 4.0)'`)
  - `options`: ordered `{ {key, label, choices = {...}} | {key, label, text = true} }`, the first always `{'key', 'API key', text = true}`; defaults in `defaults` (table)
  - `request(c, query, page) -> opts` for `ctx.net:request` (`url`, `method`, `headers`, `body`); `c` is that engine's settings table, `page` starts at 1, 10 results a page
  - `parse(data, page) -> items, has_more`; items `{title, url, site, snippet}` for that page only
  - `parse_error(status, body) -> string` ("<Label>: key refused" for 401/403, "<Label>: quota used up" for 429, else "<Label>: HTTP <n>")
- Produces `engines.lua`: `Eng.ids = {'langsearch', 'marginalia', 'brave', 'tavily', 'exa'}` (the free ones first), `Eng.get(id)` (the module via `require`).
- Engine values:
  - Brave: GET `https://api.search.brave.com/res/v1/web/search?q=<enc>&count=10&offset=<page-1>` plus `country`, `search_lang`, `safesearch` when set; headers `Accept: application/json`, `X-Subscription-Token`. Options: country (text), search_lang (text), safesearch {moderate, strict, off}. Items from `data.web.results` (`description` with tags removed, `meta_url.hostname` or the address's host); `has_more = data.query.more_results_available == true`.
  - Tavily: POST `https://api.tavily.com/search`, `Authorization: Bearer <key>`, JSON `{query, search_depth, topic, max_results = 10 * page, time_range?, include_domains?, exclude_domains?}`. Options: search_depth {basic, advanced}, topic {general, news}, time_range {any, day, week, month, year} (any = left out), include_domains / exclude_domains (text, comma-separated). Items `results[(page-1)*10+1 ..]` from `title, url, content`; `has_more = page == 1 and #results >= 10` (Tavily gives at most 20).
  - Exa: POST `https://api.exa.ai/search`, `x-api-key`, JSON `{query, type, numResults = 10 * page, category?, contents = {highlights = {numSentences = 2}}}`. Options: type {auto, neural, fast, keyword}, category {any, news, research paper, company, pdf, github, personal site} (any = left out). Snippet = first highlight, else `text`; `has_more = #results >= 10 * page and 10 * page < 100`.
  - LangSearch: POST `https://api.langsearch.com/v1/web-search`, `Authorization: Bearer <key>`, JSON `{query, count = 10 * page (max 50), freshness?, includeDomains?, excludeDomains?}` (no paging parameter: ask for more and keep the new ones). Options: freshness {any, oneDay, oneWeek, oneMonth, oneYear} (any = left out, labels Day / Week / Month / Year), include / exclude domains (text, comma-separated, sent as arrays). Items from `data.webPages.value[]`: `name`, `url`, `snippet`, site from `displayUrl` or the address; `has_more = #value >= 10 * page and 10 * page < 50`.
  - Marginalia: GET `https://api2.marginalia-search.com/search?query=<enc>&count=10&page=<page>` plus `dc` and `nsfw` when set; header `API-Key` (the key, or `public` when empty). Options: dc (results per site) {any, 1, 2, 3, 5}, nsfw {0 = off, 1 = on}. Items from `results[]`: `title`, `url`, `description`; `has_more = #results >= 10`. A 503 with the `public` key gives "Marginalia: the shared key is busy; ask for your own free key".

- [ ] **Step 1: Write the failing tests** in `apps/web/test_engines.py`: for each engine, `request` with query `'çay & "kahve"'` and page 2 (Brave URL contains `q=%C3%A7ay%20%26%20%22kahve%22` and `offset=1`; Tavily/Exa body decodes to the exact query and `max_results`/`numResults` 20); options with defaults left out of the request when "any"/empty; `parse` of a recorded sample response (put three small JSON samples in the test) gives the expected titles, sites, snippets and `has_more`; `parse_error(401, '')` == `'Brave: key refused'`, `parse_error(429, '')` == `'Tavily: quota used up'`; LangSearch page 2 asks `count = 20` and returns only items 11..20; Marginalia with an empty key sends `API-Key: public` and `page=2`, and its `credit` is set.
- [ ] **Step 2: Run** `python -I apps/web/test_engines.py` — Expected: FAIL (files missing).
- [ ] **Step 3: Implement** the four files with the interface above (URL encoding of UTF-8 bytes, `%20` for space).
- [ ] **Step 4: Run** `python -I apps/web/test_engines.py` — Expected: all pass.
- [ ] **Step 5: Commit** (only when the user asks): `apps/web/src/{engines,brave,tavily,exa}.lua apps/web/test_engines.py`.

### Task 2: Storage formats

**Files:**
- Create: `apps/web/src/store.lua`
- Test: `apps/web/test_store.py`

**Interfaces:**
- Produces (pure functions; text in, text out):
  - `S.parse_search(text) -> t` / `S.search_text(t) -> text`: `t.engine` (default `'langsearch'`), `t.keep` (N, default 10, 1..30), `t[id]` per engine; lines `engine=brave`, `keep=10`, `brave.key=...`, `tavily.topic=news`.
  - `S.parse_list(text) -> items` / `S.list_text(items) -> text`: tab-separated `url, title, day` lines (bookmarks.txt, history.txt).
  - `S.push(items, item, max, same) -> items`: item first, an earlier equal one (by `same(a, b)`, default same url) removed, at most `max`.
  - Saved results: `S.result_text(r)` / `S.parse_result(text)`, `r = {query, engine, day, page, has_more, items}`; index `searches.txt` lines `file, query, engine, day`; `S.keep_result(index, r, n) -> index, file, dropped_files` (reuses the file of the same query+engine, else the lowest free `r<k>.txt`, k in 1..n; drops the oldest entries past `n`).
  - `S.is_address(s) -> url|nil`: `https?://...` as is; a word with a dot and no spaces (`en.wikipedia.org/wiki/Tea`) gets `https://`; anything else nil.
  - History caps: `S.PAGES = 100`, `S.SEARCHES = 30`.

- [ ] **Step 1: Write the failing tests**: round trips of all formats (tabs/newlines in titles become spaces); `push` dedupes and caps; `keep_result` with n = 3 keeps the newest 3 and returns the dropped file names; keeping the same query again reuses its file; calling with n lowered from 5 to 2 drops three (Review Focus 5); `is_address('en.wikipedia.org/wiki/Tea') == 'https://en.wikipedia.org/wiki/Tea'`, `is_address('green tea') == nil`, `is_address('http://x.org') == 'http://x.org'`.
- [ ] **Step 2: Run** `python -I apps/web/test_store.py` — Expected: FAIL.
- [ ] **Step 3: Implement** `apps/web/src/store.lua`.
- [ ] **Step 4: Run** it — Expected: all pass.
- [ ] **Step 5: Commit** (when asked).

### Task 3: App, Home, Settings, search and results

**Files:**
- Create: `apps/web/manifest.json` (Global Constraints), `apps/web/bundle.py` (as `apps/rss/bundle.py`, `shared=bundle_reader.OFFLINE + bundle_reader.HIGHLIGHTS + bundle_reader.LINKS`), `apps/web/src/main.lua`
- Test: `apps/web/test_web.py` (harness as `apps/rss/test_rss.py`: fake `ctx`, recorded net responses keyed by URL, `tap`, `key`, `texts()`)

**Interfaces:**
- Consumes: T1 `Eng`, engine modules; T2 `S`.
- Produces in main.lua: `cfg` (Worker `host`, `token`, `auth`, `size`, `images`, `screen`, AI fields, from `config.txt` as RSS's `load_cfg`/`save_cfg`), `sc` (`S.parse_search` of `search.txt`), screens `'home' | 'results' | 'page' | 'bookmarks' | 'history' | 'saved' | 'settings'`, `RS = {query, engine, page, has_more, items, file}` (the open result list), `search(query)`, `open_saved(entry)`, `more_results()`, `search_again()`. RSS's net queue (`net_submit`, `net_pump`, `busy`) copied as is.
- Home: the search box (docked keyboard `ctx.input:edit`, on enter: `S.is_address` → open the page (T4), else `search`), buttons Bookmarks, History, Saved, Settings; the last searches (from `searches.txt`) as rows that open their saved lists.
- Settings: Worker host / token / auth, Engine (cycles `Eng.ids`), the chosen engine's options (choices cycle on tap, text fields use the keyboard), Keep N searches, Text size, Images, Screen, AI; at the bottom "Or put these lines in search.txt in <storage dir>" with the real folder.

- [ ] **Step 1: Write the failing tests** in `apps/web/test_web.py`: start shows Home with LangSearch as the engine; Marginalia searches with no key (the `public` key) and the list shows its credit line; with no key for Brave, searching opens Settings with "Brave needs an API key" and sends no request (Review Focus 2); with a key, searching `tea` sends the Brave request and shows the three result titles; a recorded 401 shows `Brave: key refused` (Review Focus 1); "More results" sends offset=1 and appends; after restart (`g.restart()`), the Home row `tea` opens the saved list with no request (count requests); "Search again" sends a new request and replaces the list; switching the engine to Tavily in Settings and searching sends the Tavily POST; Back on Home returns false.
- [ ] **Step 2: Run** `python -I apps/web/bundle.py && python -I apps/web/test_web.py` — Expected: FAIL.
- [ ] **Step 3: Implement** main.lua's Home, Settings, search and results (rows: title, site, two lines of snippet; tap opens the page (T4), long press: Bookmark, QR code).
- [ ] **Step 4: Run** the same command and `python -I tools/lualint55.py apps/web/index.lua` — Expected: tests pass, "no problems".
- [ ] **Step 5: Commit** (when asked).

### Task 4: The page viewer

**Files:**
- Modify: `apps/web/src/main.lua`
- Test: `apps/web/test_web_page.py`

**Interfaces:**
- Consumes: T3 `cfg`, screens, net queue.
- Copy from `apps/rss/src/main.lua` and trim to one source: `SIZES`, `PX`, `size_px`, `font_of`, `measure_fk`, `wrap_address`, `wrap_para`, `layout_article`, `page_lines`, `decode` and `FULL` (pictures off / on tap / automatic), `LX` (links box, Open in place, Back stack of 5) with `links.lua`, `HLX` (highlights to `Public/MyClippings.txt` with the page title and host as source), `TSZ` (text size box), `draw_article`, `page_article`.
- Produces: `open_page(url, title)`: `GET <worker>/api/read?url=<enc>&max=<chars as RSS>&images=<0|1>&links=1` (60 s timeout as RSS); history push (`S.PAGES`); the page bar Back / Prev / Next / Menu; Menu: Bookmark, Save offline (T5), QR code of the address, AI (T5).

- [ ] **Step 1: Write the failing tests**: tapping a result sends the `/api/read` request with `links=1` and shows the page text; a `[URL]` mark opens the link box and Open loads that address, Back returns to the first page; with no Worker host the page shows "Set your Worker in Settings" plus a QR of the address, and a recorded 403 from the Worker shows the error plus the QR (Review Focus 4); a highlight made by long press and drag appends an entry to `Public/MyClippings.txt` with the page title; the page is in `history.txt` after opening.
- [ ] **Step 2: Run** `python -I apps/web/bundle.py && python -I apps/web/test_web_page.py` — Expected: FAIL.
- [ ] **Step 3: Implement** by copying and trimming the RSS pieces named above.
- [ ] **Step 4: Run** both test files and the lint — Expected: pass, "no problems".
- [ ] **Step 5: Commit** (when asked).

### Task 5: Bookmarks, History, Saved (offline), AI

**Files:**
- Modify: `apps/web/src/main.lua`
- Test: `apps/web/test_web_lists.py`

**Interfaces:**
- Consumes: T2 list functions, T4 `open_page`.
- Bookmarks / History screens: rows (title, host · day); tap opens; long press: Delete (Bookmarks), Bookmark / Delete (History). History has two parts: Pages and Searches (searches open their saved lists, or search again when no list is kept).
- Saved: `offline.lua` (`O.new(E)` with `fetch` = the Worker read, `list` = nil, `send` = nil); "Save offline" in the page Menu keeps the page; the Saved screen lists them and opens them with no network; progress kept.
- AI: `aiui.lua` on the page as in RSS (off unless set in Settings).

- [ ] **Step 1: Write the failing tests**: bookmark from the page Menu appears in Bookmarks and survives a restart; deleting it removes it; History lists the opened pages newest first, capped at 100; Save offline then a restart with net requests failing opens the saved page from Saved; the AI button shows only when AI is on.
- [ ] **Step 2: Run** `python -I apps/web/bundle.py && python -I apps/web/test_web_lists.py` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** all four test files and the lint — Expected: pass.
- [ ] **Step 5: Commit** (when asked).

### Task 6: Package, docs, release

**Files:**
- Create: `apps/web/README.md`, `apps/web/icon.png` (via `tools/make_icons.py`, add a `web` icon there)
- Modify: `README.md` (intro list, app table row "**Web**", section, tests list), `tools/site_catalog.py` (`'web'` in the `read` category; `EXTRAS['web'] = [('Worker setup', '../../tools/worker/', 'For reading pages.'), CLIPPINGS]`; `SECTIONS['web'] = [AI]`), `RELEASE_NOTES.md` and `release/v0.29.0/RELEASE_v0.29.0.md` ("**New: Web 1.0.0**" bullet, Files table row, "All apps" row), `NOTICE.md` if anything is credited.
- Test: `site/test/test_whatsnew.py`, `tools/gamekit/test_folders.py`

- [ ] **Step 1: Run** `python -I tools/gamekit/test_folders.py && python -I site/test/test_whatsnew.py` after the docs — Expected: pass.
- [ ] **Step 2: Build** `python -I xtpack.py apps/web`, move `apps/web/web.xtapp` to `dist/`, copy it into `release/v0.29.0/`, recompute `SHA256SUMS.txt` (`<sha> *<file>` lines), copy `RELEASE_NOTES.md` into the folder.
- [ ] **Step 3: Build the site** `python -I tools/build_site.py "$TEMP/sitecheck" release/v0.29.0` — Expected: `apps/web/index.html` exists.
- [ ] **Step 4: Commit and push** only when the user asks; copy to the card when the user says USB is on.
