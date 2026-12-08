# Web Browser — XTOS Licorice mini app (API 2.33)

A text web browser for the reader. Search the web with the engine you choose, open any page as
clean text with its links and pictures, follow its links, and keep what matters: bookmarks,
history, the results of your last searches, pages saved to read without Wi-Fi, and highlights.

- **Search**: type a query in the box on Home (or an address such as `en.wikipedia.org/wiki/Tea`,
  which opens straight away). Results show the title, the site and a snippet; **Next** past the
  last result asks the engine for more.
- **A long press on a result** shows its whole title, the site, the date and the longest text the
  engine gives (LangSearch gives part of the page, Tavily its summary, Exa its highlights, Brave
  extra snippets), with **Open**, **Links** (only the links on that page, to go on to one of
  them), **Bookmark**, **QR code** and **Close**.
- **Past searches** are kept with their results (the last 10; Settings: 5, 10, 20 or 30): Home
  lists them, and a tap shows the results again without asking the engine (no search used up, no
  Wi-Fi needed). **Again** asks the engine anew.
- **Pages** open as text through your [rss-opds](https://github.com/omer-faruq-xteink/rss-opds)
  Worker (`/api/read`, the same one RSS and Hacker News use; it needs the version with `links=1`).
  Each link shows a small `[URL]` after its text: tap it for a box with **Open** (the page here;
  Back returns, 5 deep), **Links** (only that page's links), and its **QR code**. A home page or a list page (little or no text) also shows
  **Links on this page** under its text: a tap on one opens the same box (the Worker needs `linklist=1`, added in
  December 2026; with an older Worker such pages show only what text there is). Pictures: off, on tap or automatic; a long press shows one on
  the whole screen. Without a Worker, or when the Worker cannot read a page, the page shows its
  address as a QR code to open on your phone.
- **Menu** on a page: **Bookmark**, **Save offline** (kept to read without the network, where you
  left it, up to 50), **QR code**, **Links on this page** (on a home or list page it jumps to the list; on any other
  page it opens the page's links as a new page, Back returns; for a saved page the network is used
  only then), and **Ask AI** when AI is on.
- **Bookmarks**, **History** (the last 100 pages, and **Searches**: the last 30) and **Saved** are
  on Home's bar; a long press on a row deletes it (History also bookmarks).
- Text size (the three system sizes or any size in the reader's .ttf font), portrait or landscape.

**Comes back where you left off.** After the reader sleeps, the Home key or a power-off, it opens again where you were: the page on the same page number, Back through the pages before it and the results. Away more than an hour, it starts as before.

## Search engines

Settings → **Search engine**: tap an engine to use it, then its own key and options. Each keeps its
own settings; switch whenever you like.

| engine | key | options |
|---|---|---|
| **LangSearch** (the default) | free, no card: [langsearch.com](https://langsearch.com) | how recent, only / not these sites |
| **Marginalia** | works without one (a shared key, often busy); your own free non-commercial key by email to contact@marginalia-search.com | results per site, safe filter |
| **Brave** | [api-dashboard.search.brave.com](https://api-dashboard.search.brave.com) ($5 of searches a month, card needed) | country, language, safe search |
| **Tavily** | [app.tavily.com](https://app.tavily.com) (1,000 searches a month free) | depth, topic, time range, only / not these sites |
| **Exa** | [dashboard.exa.ai](https://dashboard.exa.ai) | search type, category |
| **Keenable** | works without one (limits per IP address); your own key from [keenable.ai](https://keenable.ai) (100,000 searches a month free) puts the limits on your account. Keenable logs the queries, with or without a key ([data privacy](https://docs.keenable.ai/data-privacy)) | mode (pro, realtime) |

A long key is easier over USB: write it into `search.txt` in the app's storage folder
(`XTApps/web/files/`; a copy installed from the Xteink store has its own id there, which the
engine page shows), one `engine.option=value` per line:

```
engine=langsearch
keep=10
langsearch.key=sk-...
brave.key=BSA...
tavily.topic=news
```

Marginalia's results are under CC-BY-NC-SA 4.0; the results list says where they come from.

## Highlights

A long press on a word starts a highlight, dragging extends it, lifting the finger saves it (it can
run over several pages). A long press on a highlight adds a note or removes it. Every highlight and
note also goes into `Public/MyClippings.txt` in the Kindle layout, with the page's title and site,
so the [Highlights and notes tool](https://omer-faruq-xteink.github.io/touch-licorice-apps/tools/clippings/)
and Highlight Review see them.

## AI questions (optional)

Nothing here is needed to browse. **AI is off by default**; while it is off (or not set up) the app
shows no AI anywhere and sends nothing to any AI service. **Settings → AI**: on / off, the service
(Claude, OpenAI, Gemini, OpenRouter, Groq, Mistral, DeepSeek, Ollama, or any OpenAI-compatible
address), address, key, model, answer language, extra parameters, and a test. A long key: put
`ai.txt` (lines `service=deepseek`, `key=...`, `model=...`) into the app's folder
(`AppFiles/web/`); the app takes it in and deletes the file. With AI on, a page's **Menu** has
**Ask AI**: the ready questions about the page (Summarize, Key points, ...), **Your question**, and
an answer paged like a page. A highlight's box can ask about the passage.

Files: `src/engines.lua` (the engines' shared helpers), `src/brave.lua`, `src/tavily.lua`,
`src/exa.lua`, `src/langsearch.lua`, `src/marginalia.lua`, `src/keenable.lua` (one per engine), `src/store.lua` (the
app's files), `src/main.lua` (on `tools/gamekit`), `bundle.py`; tests
`python -I apps/web/test_engines.py`, `test_store.py`, `test_web.py`, `test_web_page.py`,
`test_web_lists.py`, `test_web_fixes.py`, `test_web_linklist.py`.
