# Web: a text web browser for the X4 Pro (design)

Status: draft, 2026-12-03.

## Why

A KOReader-style text browser (like the user's `webbrowser.koplugin`) on the reader: search the web,
read any page as clean text, follow its links, keep what matters. Pages come through the rss-opds
Worker, which already turns pages into text (`/api/read`, its full-text chain) and marks links
(`links=1`). Jina is left out: it fails too often. DuckDuckGo and Google are left out: the first
probably blocks the reader, the second is ending whole-web search.

## Goals

- Search with a typed query; results list (title, site, snippet); "More results".
- An address typed in the search box opens that page directly.
- A page as text with pictures (off / on tap / automatic) and `[URL]` link marks: tap a mark for
  Open (in the app, Back returns) / QR code / Close.
- Bookmarks and history (visited pages and past searches).
- The results of the last N searches are kept (N = 10, changeable in Settings): a past search in
  History opens its saved results list at once, without asking the engine again (no quota, no
  Wi-Fi), so its links can be used a second and third time. "Search again" on that list asks the
  engine for fresh results and replaces the saved ones. The oldest list goes when an N+1th is kept.
- Save a page to read offline; highlights and notes to `Public/MyClippings.txt`.
- Text size, portrait/landscape, AI questions (optional), as in the other reading apps.

## Non-goals

- Logins, forms, JavaScript-only pages, the page's own layout.
- Jina, DuckDuckGo, Google, Kiwix.
- Site adapters (Reddit, X, Facebook): maybe later.

## Approaches

1. **Search from the reader** (chosen by the user, 2026-12-03): the app calls Brave, Tavily, Exa,
   LangSearch or Marginalia itself (HTTPS JSON), so the user picks the engine and changes its
   settings freely on the reader. LangSearch (free plan, no card) and Marginalia (free
   non-commercial key by email; the shared key `public` works until then, rate-limited) were added
   on 2026-12-03 as the free choices.
   Each engine has its own key and options in the app's Settings (typed on the keyboard, or in
   `search.txt` in the app's storage folder over USB; the screen names the real folder):
   - Brave (`X-Subscription-Token`): country, language, safe search.
   - Tavily (`Authorization: Bearer`): search depth (basic / advanced), topic (general / news),
     time range, include / exclude domains.
   - Exa (`x-api-key`): search type (auto / neural / fast / ...), category, number of results.
   - LangSearch (`Authorization: Bearer`): freshness (any / day / week / month / year), include /
     exclude domains.
   - Marginalia (`API-Key`, empty = `public`): results per site, safe filter. Its results are
     CC-BY-NC-SA, so the results list says "Results: Marginalia Search".
   A Lua module per engine turns the response into `{title, url, site, snippet}`; "More results"
   where the engine pages (Brave offset; the others ask for more results). The Worker is not
   changed.
2. Search in the Worker, keys as Worker secrets: rejected by the user (engine and options should be
   the reader's choice).
3. Pages through Jina, Worker optional: rejected (unreliable).

## How it is built

- New app `apps/web/` ("Web"), API 2.33 like the reading apps, permissions `net`, `folders`.
- Reuses `tools/gamekit/`: `links.lua` (marks, box, stack), `highlights.lua`, `offline.lua`,
  `imgview.lua`, `ai.lua` / `aiui.lua`; the article layout and paging of RSS (`wrap_para`,
  `layout_article`, link stack `LX`).
- Screens: Home (search box, Bookmarks, History, Saved, Settings) -> Results -> Page.
  Page bar: Back / Prev / Next, plus a menu (Bookmark, Save offline, QR of the page, AI).
- Storage: `config.txt` (Worker host and token, text size, images, screen), `search.txt` (engine,
  each engine's key and options), `bookmarks.txt`, `history.txt` (last 100 pages, last 30
  searches), the last N result lists (`results/<n>.txt`: query, engine, date, items with "More
  results" pages included), offline copies as in RSS.
- Engines in their own package files (`brave.lua`, `tavily.lua`, `exa.lua`, `langsearch.lua`,
  `marginalia.lua`, loaded with `require`
  when used), so adding one later is one file.
- Worker: unchanged (pages through `/api/read?links=1`, which needs the rss-opds Worker).

## Left to the builder

- Exact screen layout and wording; how many results per page (10 is the engines' default).
- Whether Tavily's / Exa's extra fields (published date, score) show in the list.
- Error texts (no key on the Worker, quota, page could not be read).
