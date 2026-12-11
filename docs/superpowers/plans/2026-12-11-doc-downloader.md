# Doc. Downloader Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A general-purpose InkApp that lists Yandex Disk public links, searches them offline, shows covers, and downloads files into Downloads / Documents / Public.

**Architecture:** Small Lua modules in `apps/docdownloader/src/` (links file, Yandex service, stored list, downloader, covers, screens), bundled into `index.lua` by gamekit's `bundle.py` with Offline Map's `fold.lua`. Network work is one request at a time, sliced with `ctx:after`; everything big is streamed through app files in 64 KB reads.

**Tech Stack:** Lua 5.5 on the reader (32-bit integers), gamekit harness (lupa) for tests, `tools/lualint55.py`.

**Spec:** `docs/superpowers/specs/2026-12-11-doc-downloader-design.md`

## Global Constraints

- App id `docdownloader`, display name "Doc. Downloader", version `1.0.0`, `"api": "2.41"`, permissions `net`, `folders` (add `reader` only if Task 7 shows Open needs it), `"requires": ["pointer"]` like Contacts.
- Links file `links.txt` in the app folder; line form `service = Title | link`; also commas between entries and `@` for `|`; `#` comments; unknown lines kept.
- Services now: `yandex` only (hosts `disk.yandex.*`, `yadi.sk`); others shown "not supported yet".
- Listing: `https://cloud-api.yandex.net/v1/disk/public/resources`, `limit=200`, `fields` restricted to what is used; responses must stay under 131072 bytes.
- Save targets: `Downloads`, `Documents`, `Public` (via `ctx.files:folder`); subfolder per link title on by default.
- Direct saves ≤ 8388608 bytes (`save = { to = "files" }`); bigger files in 8 MB `Range` parts; `write`/`append` ≤ 262144 bytes per call; reads ≤ 65536.
- Redirects are not followed by the host: follow `res.headers.location` yourself (max 5 hops).
- Covers setting `covers` = `off` | `folders` (default) | `all`; at most 8 runtime images alive.
- No built-in links; nothing in UI, README or store text mentions book archives.
- The user's sample link never goes into the repo: live checks read it from `apps/docdownloader/test/local-link.txt` (gitignored); nothing is downloaded from it.
- Integers stay under 2^31; no literals above 2147483647.
- Commit only when the user asks (repo rule); the commit steps below are "stage for review" points.

## Review Focus

1. A link file edited on a computer with Windows line ends, a BOM, blank lines and stray spaces must still parse — Task 1 test `links_crlf_bom`.
2. A Yandex name with `/`, `:`, `?`, Turkish or Cyrillic letters, or 200+ bytes must save under a legal, unique path (≤ 255 bytes, ≤ 8 segments) — Task 4 test `names_sanitized`.
3. Wi-Fi drop or HTTP 429 in the middle of a 27-page listing must keep the old list and say so — Task 2 test `crawl_fail_keeps_old`.
4. A redirect loop or a 3xx without `location` must end in an error row, not a hang — Task 4 test `redirect_loop`.
5. Leaving the app mid-download of a 20 MB file, then tapping it again, must continue from the next 8 MB part and produce a byte-exact file — Task 4 test `resume_parts`.

---

### Task 1: Scaffold and links file

**Files:**
- Create: `apps/docdownloader/manifest.json`, `bundle.py` (copy of Contacts' with the same `extra`), `src/links.lua`, `src/main.lua` (stub screen), `test_docdownloader.py`, `test/.gitignore` (`local-link.txt`)

**Interfaces:**
- Produces: `L.parse(text) -> { entries = { {service, title, url, line} ... }, errors = { {line, text} ... }, lines = {raw...} }`; `L.service_of(url) -> 'yandex' | nil`; `L.add(parsed, service, title, url) -> text`; `L.remove(parsed, index) -> text` (both return the whole new file text, untouched lines kept).

- [ ] **Step 1: Tests** in `test_docdownloader.py` (harness `Game`, stubs like Contacts' `files_store`):
  `links_basic` (`yandex = A | https://disk.yandex.com.tr/d/x` → service `yandex`, title `A`), `links_legacy` (`A|u1,B@u2` → two entries, services by host), `links_unknown` (`dropbox = C | u` → entry with service `dropbox`), `links_crlf_bom` (BOM + `\r\n` + blank + spaces), `links_bad_line` (`nonsense` → errors[1].line == 1), `links_add_remove` (add then remove returns the original text exactly, comments kept).
- [ ] **Step 2:** Run `python -I apps/docdownloader/test_docdownloader.py` — expect FAIL (module missing).
- [ ] **Step 3:** Implement `src/links.lua`; stub `src/main.lua` draws the title; `python apps/docdownloader/bundle.py`.
- [ ] **Step 4:** Run the test — expect the links checks `ok`.
- [ ] **Step 5:** Stage.

### Task 2: Yandex listing and the stored list

**Files:**
- Create: `src/yandex.lua`, `src/store.lua`; fixtures in `test/fixtures/` (made-up listings: root with 2 dirs, a dir of 450 files paged 200/200/50, Cyrillic and Turkish names, a `/i/` single-file answer, an error answer `{"error":"DiskNotFoundError"}`)

**Interfaces:**
- Consumes: `L.parse` entries (`url`).
- Produces: `Y.list_url(link, path, offset) -> string`; `Y.download_url(link, path) -> string`; `Y.meta_url(link, path, preview_size) -> string`; `Y.crawl(ctx, link, key, on_progress(n_files), on_done(ok, err))` writing via `S`; `S.begin(ctx, key)`, `S.add(ctx, key, path, size, preview)`, `S.commit(ctx, key) -> n_files`, `S.abort(ctx, key)`, `S.count(ctx, key)`, `S.remove(ctx, key)`; stored list = `list-<key>.txt` lines `path\tsize\tpreview\n`, written in ≤ 200000-byte appends; `key` = first 8 hex of a hash of the link (`ctx.crypto` or a local FNV-1a kept under 2^31).
- [ ] **Step 1: Tests:** `urls_encoded` (link and Cyrillic path percent-encoded; `fields` present), `crawl_pages` (450-file dir needs 3 requests, n_files 452 incl. root files), `crawl_one_at_a_time` (fake `ctx.net` returns `busy` if a request is open), `crawl_single_file` (`/i/` link → 1 file), `crawl_fail_keeps_old` (commit A, then crawl B fails on page 2 with status 429 → `S.count` still A's, on_done(false, 'rate_limited')), `crawl_error_answer` (DiskNotFoundError → on_done(false, 'link_gone')).
- [ ] **Step 2:** Run — FAIL.
- [ ] **Step 3:** Implement; each response handled in its own callback, next request via `ctx:after(1, …)`; `ctx.budget:extend()` before writing a page.
- [ ] **Step 4:** Run — PASS. Then live check (not committed): `python -I apps/docdownloader/test/live_list.py` reads `test/local-link.txt`, pages the sample link with the same URLs and prints request count, largest response and file count. Expected: about 27 requests, largest < 131072 bytes, 4606 files.
- [ ] **Step 5:** Stage.

### Task 3: Browse and search the stored list

**Files:** Create `src/browse.lua`.

**Interfaces:**
- Consumes: `S` list files; `F.fold` from `fold.lua`.
- Produces: `B.folder(ctx, key, dir) -> { dirs = {{name, count}...}, files = {{path, name, size, preview}...} }` (sorted, dirs first, folded-name order); `B.search(ctx, key, query, max) -> results, truncated` (all folded words must appear in the folded name; results carry `path`, `name`, `dir`); both stream the list in 64 KB reads carrying partial lines.
- [ ] **Step 1: Tests:** `folder_root` (2 dirs with counts, root files), `folder_nested`, `search_fold` (`ISIK` finds `Işık.epub`, `ПУШКИН` finds `пушкин.epub`), `search_words_any_order`, `search_cap` (max 200 → truncated true), `chunk_boundary` (a line split across two 64 KB reads is matched once).
- [ ] **Step 2–4:** FAIL, implement, PASS.
- [ ] **Step 5:** Stage.

### Task 4: Downloader

**Files:** Create `src/download.lua`.

**Interfaces:**
- Consumes: `Y.download_url`; settings `{ folder = 'Downloads', subfolder = true }`.
- Produces: `D.enqueue(ctx, job)` with `job = { key, link, title, path, name, size }`; `D.state(path) -> { status = 'queued'|'running'|'done'|'error', pct, saved_path, err }`; `D.cancel_all(ctx)` (called from `on_leave`); `D.safe_name(name) -> string`; `D.target(settings, title, name, exists_fn) -> path` (adds ` (2)`…, ≤ 255 bytes, ≤ 8 segments).
- Flow: download_url → JSON `href` → GET href (follow `location` ≤ 5) with `save = { to = 'files', name = 'part.tmp' }` and, when `size > 8388608`, `headers = { range = 'bytes=a-b' }` per 8 MB part → copy `part.tmp` into the target with 64 KB reads / ≤ 256 KB appends sliced by `ctx:after` → remove `part.tmp`; progress file `parts-<hash>.txt` records finished parts for resume. A 200 answer to a Range request on a big file → error `no_range` ("too big for the reader").
- [ ] **Step 1: Tests:** `small_file` (byte-exact copy, temp removed, status done), `redirect_follow` (302 → 200), `redirect_loop` (6 hops → error), `big_file_parts` (20 MB fake → 3 Range requests, exact bytes), `resume_parts` (cancel after part 1, enqueue again → starts at part 2, exact bytes), `no_range` (server ignores Range), `names_sanitized` (`a/b:c?.epub`, a 300-byte Cyrillic name → legal unique path), `queue_order` (two jobs run one after another), `clash` (existing name → ` (2)`).
- [ ] **Step 2–4:** FAIL, implement, PASS.
- [ ] **Step 5:** Stage.

### Task 5: Covers

**Files:** Create `src/covers.lua`.

**Interfaces:**
- Consumes: `Y.meta_url`; stored `preview` field; setting `covers`.
- Produces: `C.want(ctx, key, item, where)` (`where` = `'folder'|'search'|'page'`; ignored per setting except `'page'`); `C.image(item) -> img|nil`; `C.on_change(fn)` (redraw); `C.release_all()`. Small covers: `preview_size=S`, cached as `cov-<key>-<hash>.jpg`; page cover: bigger size (`XL` or `M`, whichever stays < 131072 bytes — decide in Step 4 live), not cached. Keeps ≤ 8 images, releases oldest; a stale preview URL (403/404) → one `meta_url` request for a fresh one.
- [ ] **Step 1: Tests:** `covers_off` (no requests), `covers_folders_only` (search items not fetched), `covers_cache_hit` (second want → no request), `covers_limit` (10 wants → ≤ 8 alive), `covers_stale_url` (403 → meta request → retry).
- [ ] **Step 2–4:** FAIL, implement, PASS. Live (not committed): fetch one S and one large preview of the sample link to pick the page size; record sizes in the ledger.
- [ ] **Step 5:** Stage.

### Task 6: Screens

**Files:** Modify `src/main.lua`.

**Interfaces:** Consumes all modules above. Screens per spec: Links (service tabs + titles + Add link + Settings; long press Refresh / Remove), Add link (service, title, link via `ctx.input:text`; one listing request validates), Link (search box, folder rows with counts, file rows with cover/icon, size, ↓ arrow; header Refresh; back arrow goes up), File page (large cover, name, size, folder, type, Download), Settings (folder, subfolder, covers). Remembers last service and title in `ctx.state`. Back on the up event; outermost screen returns false.
- [ ] **Step 1: Tests (harness):** `ui_pick_service_title`, `ui_first_open_lists` (progress then folder view), `ui_search_shows_folder_line`, `ui_tap_file_opens_page` (cover requested with `'page'`), `ui_arrow_downloads`, `ui_settings_persist`, `ui_add_link_validates` (bad link → message, file unchanged), `ui_remove_link_deletes_list`, `ui_back_up_event`.
- [ ] **Step 2–4:** FAIL, implement, PASS; render screenshots with `tools/gamekit/render.py` and check layout (no cut labels).
- [ ] **Step 5:** Stage.

### Task 7: Package and reader checks

**Files:** Modify `tools/make_icons.py` (`docdownloader` painter), `tools/site_catalog.py` (tools category, after `contacts`), `README.md` (table row + section + test line); create `apps/docdownloader/README.md`, `icon.png`.
- [ ] **Step 1:** `python -I tools/lualint55.py apps/docdownloader/index.lua` — no findings; full test file — ALL OK.
- [ ] **Step 2:** Build the package (`xtpack.py`, output to `apps/docdownloader/`, then move) and copy to the reader when the user says it is plugged in.
- [ ] **Step 3: On the reader:** list the sample link (count, time), search Turkish/Cyrillic names, covers in a folder and on a file page, Cyrillic text drawn. With a link of the user's own files: a small download, a > 8 MB download (Range answered with 206?), Open after download (decide `reader` permission). Record results in the ledger.
- [ ] **Step 4:** Fix what the reader shows; rerun tests.
- [ ] **Step 5:** Stage; commit / release staging only when the user asks.
