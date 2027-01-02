# RSS — XTOS Licorice mini app (API 2.33)

**Needs firmware with API 2.33**: older firmware refuses to install it and asks for an update
(the highlights write to the card's shared `Public` folder, which came with API 2.31).

Reads RSS and Atom feeds on the device, as text, in one of two ways (or both side by side):

- **Feeds on the reader**: the app fetches the feeds itself. No account, nothing to set up.
- **CommaFeed**: your [CommaFeed](https://www.commafeed.com) account through the
  [rss-opds](https://github.com/omer-faruq-xteink/rss-opds) Cloudflare Worker (free plan), with
  star, read and tags kept in CommaFeed. The Worker also publishes the account as an OPDS catalog
  for the stock reader; this app uses its JSON API, so articles open inside the app.

**Optional: questions to an AI** about the article you are reading (Claude, OpenAI, Gemini,
OpenRouter, Groq, Mistral, DeepSeek, Ollama or any OpenAI-compatible server, with your own key). It is **off by default**, and while it is off nothing of it
shows anywhere: the app works exactly as without it. See [AI questions (optional)](#ai-questions-optional).

**Comes back where you left off.** After the reader sleeps, the Home key or a power-off, it opens again where you were: the article on its page, Back to its list at the same place, then the feeds. Away more than an hour, it starts as before.

## Setup

Feeds on the reader: install `rss.xtapp`, open it, tap **Add feed** (see below).

CommaFeed, or full text for feeds on the reader:

1. Deploy rss-opds: the [Worker setup](https://omer-faruq-xteink.github.io/touch-licorice-apps/tools/worker/) page walks through it (about ten minutes) and works
   out what to type in step 2; or follow the Worker's README. Note the Worker host, e.g.
   `rss-opds.<you>.workers.dev`, and either the path token (`OPDS_TOKEN`) or the Basic-auth
   user and password (`OPDS_USER` / `OPDS_PASS`). For full text only, choose "feeds on the reader"
   there: no CommaFeed account is needed.
2. Open the app's **Settings**. Fill **Host**, then **Token** (the part
   after `/k/`) or **user:password**, and switch **Full text** on if the Worker has a sanitizer
   token. Each field opens the firmware's keyboard. **Text size** sets the type of articles and
   previews: one of the three system sizes (**Small**, **Default**, **Large**, the fastest), or
   any size from 16 to 40 px with **Smaller** / **Larger**, drawn in the reader's .ttf font (the
   one chosen in Ink App settings → Font, or else the reader's body font; with no .ttf on the card
   the page says so and the nearest system size is used). A sample shows the chosen size. **Images in articles** (off by default)
   shows article pictures where they are in the text: **on tap** (a tap on a picture's frame
   loads it) or **automatic**; in Offline always on tap, so no picture brings Wi-Fi up unasked. **Screen**: portrait
   or landscape; the app turns at once and opens that way next time. In landscape a list page
   holds 6 articles (the Worker is asked for 6 at a time), the menu and Settings take two columns,
   and an open article is laid out again at about the same place.
3. **Back**: CommaFeed appears in the menu, next to your collections.

The device must be on Wi-Fi; the app asks the host to keep it on while in use.

## Feeds on the reader

- **Add feed** → **Choose from a list**: feeds by topic (the list comes from the
  [Feed lists](https://omer-faruq-xteink.github.io/touch-licorice-apps/tools/feeds/) page, with a
  short built-in list when offline); tap a feed to add or remove it. → **Type an address**: a
  site (`example.com`: the app finds its feed), a feed address, or an OPML address (it becomes a
  collection of its own).
- The menu lists the sources: CommaFeed (with a Worker), **My feeds** (always there), the other
  collections, then Settings. My feeds is saved as `AppFiles/rss/My feeds.opml` on the SD card;
  every other `.opml` file in `AppFiles/rss/` is a collection too: copy in one from the Feed lists
  page or exported from another feed reader (USB mode).
- A collection opens on its feeds: **Add feed** first (into this collection; an OPML address
  becomes a new collection), then its folders as the OPML has them (tap to open, Back to go up)
  and its feeds with their unread counts. Long-press a feed to remove it. Collections of hundreds
  of feeds open at once: the counts come from one index file.
- Tap a feed for its articles: it is fetched then, if not in the last 30 minutes (**Reload**
  fetches now), with gzip and "not modified" answers to save time. Opening an article marks it
  read (on the reader); the long-press preview shows the summary with Prev / Open / Close / Next.
  The newest 40 articles of each feed are kept.
- The reader takes at most 128 KB per download. A larger feed is read in pieces where its server
  allows that, else as far as it fits; with a Worker set, it comes through the Worker whole.
- An article shows what its feed carries. Many feeds carry only a summary: with a Worker and
  **Full text** on, the app fetches the whole article through the Worker. **Full text** without a
  Worker shows a QR code to the setup page.

## Several CommaFeed accounts

If your Worker serves more than one CommaFeed account (`COMMAFEED_API_KEY_2` etc., see the
rss-opds README), the menu starts with one folder per account, named by the Worker's labels.
Each folder holds the usual Unread / Starred / All / Feeds; lists, articles, the offline cache and
mark-as-read stay in that account. **Accounts** (or Back) returns to the folders. With one account,
or with an older Worker, the app looks exactly as before. Nothing to set in the app.

## Using it

- Menu: **Unread**, **Starred**, **All**, **Feeds** (one subscription at a time), **Tags**,
  **Settings**. **Tags** asks CommaFeed for your tag names when you open it; tap one for its
  articles (read and unread). Back from a feed's or a tag's articles returns to the feeds or tags.
- Lists show twelve articles per screen: title, feed and date; `*` marks unread; the header shows
  which rows are on screen and how many are loaded (`13-24 / 24+`, `+` = more on the server).
  **Prev / Next**, the side buttons or a swipe scroll through what is loaded; Next past the last
  loaded article fetches the next twelve and appends them, so the list simply continues.
  **Reload** starts over at the newest. Up to 240 rows are kept.
- **Long-press** an article for a preview: the whole title, feed and date, and the feed's summary
  (up to 400 characters, from the Worker's list), in a box of one fixed size that takes the screen
  (the list's buttons are hidden meanwhile). **Prev / Next** in the box, the side buttons or
  a swipe move to the previous / next article's preview; Next on the last loaded article loads the
  next page and shows its first article. **Open** reads it, and Back from that article returns to
  the preview (an article opened straight from the list returns to the list); **Close**, a tap outside the box or
  the Back key returns to the list, on the screen of the article you were looking at (also when
  you close while the next page is still loading). Previews fetch nothing else and mark nothing
  read.
- The preview also shows the article's tags and whether it is starred, with three buttons:
  **Star** / **Unstar**, **Mark unread** / **Mark read**, and **Tags**, which opens the keyboard
  with the current tags (`to read, work`); the line you save replaces them. These change the
  article in CommaFeed at once. Editing tags needs the Worker to sign in to CommaFeed with
  `COMMAFEED_USER` + `COMMAFEED_PASSWORD`: CommaFeed takes the API key for reading only, so with a
  key the app says so; starring and the tag lists work either way. Needs the updated rss-opds
  Worker.
- Tap an article: it is fetched as text (and marked read in CommaFeed; an offline copy of an
  article that is unread again is marked read as well), laid out with the three
  system fonts — title large, feed and date small, headings large, quotes and list items indented —
  and paged. Tap the right / left third of the screen, use the side buttons or swipe to turn pages.
- The app does not bring Wi-Fi up at start, so reading only the Offline articles never needs it.
  The first tap on a menu row other than **Offline** and **Settings** (or Choose feeds / Download
  now in Offline) asks the account list, which brings Wi-Fi up for the first list; without a saved
  account list (the first start) it is asked at once. Lists and feed answers carry the account
  list too and keep it current.
- Each article ends with "Source:" and its link as a QR code to open on a phone (just the address
  if no QR can be made).
- Wi-Fi is kept up while the app is used (5 minutes from the last tap) and let go when you leave,
  so pages load in about a second and a half even with Wi-Fi off in the device settings.
  In **Offline** (its menu, the downloaded articles and an article or the AI questions opened from
  them) Wi-Fi is not kept up and nothing there brings it up: a read mark waits and goes once the
  network answers again (or at the next start). Downloading, Choose feeds, an AI question or a
  tapped picture, asked for by you, still use the network.
- Network requests run one at a time (the device does not carry two at once). One with no
  answer is cancelled after 30 s, 60 s for an article; Reload gives up a stuck one at once.
- A list that fails to load is tried once more; if it still fails, the screen says why (and
  Reload tries again) rather than showing an empty list.
- Everything fetched is cached in the app's storage (lists, feed list, article texts), so lists
  and already-opened articles work offline, marked "(offline)". The 100 most recently opened
  articles stay; older copies are removed. **Recently opened copies** in Settings shows how many
  there are; tap it twice to delete them all (lists, settings and offline articles stay). To read
  without Wi-Fi on purpose, see [Offline reading](#offline-reading).


## Offline reading

For reading where there is no Wi-Fi: download articles beforehand, from feeds at any level.

- **Offline (N)** among the sources (before Settings) opens the Offline menu:
  - **Articles (N)**: the downloaded articles, newest kept first, each with its feed and how far
    you read (`40%`); they open without a connection, at the page you left.
  - **Choose feeds (k chosen)**: a tree to tick. Each CommaFeed account holds **Unread (whole
    account)**, **Starred**, and its **Categories**, **Feeds** and **Tags** (asked from the
    Worker when opened); each collection holds **Whole collection**, its folders and its feeds.
    The box at the left of a row ticks it; the rest of a folder's row opens it. A ticked folder
    or collection means every feed in it, also ones added later. The choice is kept.
  - **Each: 5 / 10 / 20**: how many of the newest articles of each feed (a ticked folder or
    collection: of each feed in it). A ticked CommaFeed category takes them from each of its feeds
    too with an updated rss-opds Worker; with an older one, from the category as one list. Unread,
    Starred and a tag are one list each.
  - **Only unread: on / off**: on, only articles not read yet (Starred and tags always whole).
  - **Download now**: the articles not kept yet, one by one, with **Stop**. A dropped connection
    is tried once more, then that article is skipped; one the Worker cannot give is skipped; a
    rejected login, too many requests or a full list (200) stops it and says why.
- **Offline** in an article's long-press preview keeps that one (then **Remove offline**).
- What is saved: a CommaFeed article as the Worker gives it (full text when Full text is on); an
  article of a feed on the reader as it would open (the full text through the Worker when Full
  text is on, else the feed's own text, else its summary). With **Images in articles** on, a copy
  keeps where its pictures are and their addresses, not the pictures: offline each shows as a
  frame and loads only on a tap (with Wi-Fi). Copies saved with Images off, or before 1.7.1, are
  text only. Downloading marks nothing read; opening does: on the reader at once, in CommaFeed
  once the network answers again or at the next start.
- A long press on **Offline (N)** or **Articles (N)** offers **Delete read** (read to the last
  page) and **Delete all**, each after a second tap. Kept articles stay until then (or **Remove
  offline**); up to 200.

## Highlights

Mark passages while reading; they stay with an article and are collected on the card.

- **Long press** a word of the text: it is framed, the highlight has started. **Drag**: the words
  up to your finger are framed. **Lift** the finger: the highlight is saved ("Highlighted") and
  underlined from then on, also after the text size or the screen turns. A long press on a
  picture still opens it on the whole screen.
- **Over the page**: lift on the page's last word (or below the last line) and the page turns,
  with "The highlight goes on: tap or drag to where it ends" at the top; a tap or drag there ends
  it. A highlight can run over several pages; Back or a side key ends it on the page before.
- A **long press on highlighted text** opens its box: the passage, its note, **Remove highlight**
  (tap twice), **Add note** / **Edit note**, **Ask AI: passage only** (the passage with the title, site and link) and **Ask AI: with the article**
  (the article's text goes along too; both when AI is on, with the ready questions about that passage) and **Close**.
- **Notes**: Add note opens a page with the passage and the keyboard (up to 512 characters, several
  lines); Save keeps it, Back leaves it as it was, an empty note removes it. A highlight with a
  note has a small square after its last word.
- **`Public/MyClippings.txt`** on the SD card collects every highlight and note of all the
  reading apps (Instapaper, wallabag, Readwise, RSS, Hacker News) in a Kindle's layout, newest
  last; an archive: removing a highlight in the app leaves it there. Read and export it
  (Markdown, CSV, Excel, JSON) with the [Highlights and notes tool](https://omer-faruq-xteink.github.io/touch-licorice-apps/tools/clippings/).
- **In AI answers** too: the same long press, drag and lift in an answer marks a passage and
  writes it to MyClippings.txt ("Article title (AI answer)", "Your Highlight on an AI answer"),
  with a note if you add one. It stays underlined while the app runs; answers are not kept, so
  neither is the underline. It is never sent to a service.

## Links

A link in an article shows as a small **[URL]** right after its text: `...a new report [URL] is out`.

- A **tap on [URL]** opens a box with the link's text and its address: **Open**, **QR code**,
  **Close**. A tap anywhere else turns the page as always.
- **Open** reads the page through the Worker's full-text services (like Full text) and shows it in
  the article screen, with its own [URL] marks; **Back** returns to the article on the page you
  were on (up to 5 pages deep). Without a Worker it says to set one.
- **QR code** shows the address as a large QR code to open it on your phone; a tap returns.
- Marks come from the Worker with **links=1** (update the Worker for CommaFeed articles and full
  text) and from feeds read on the reader. An older Worker gives the text without marks, as before;
  articles kept or cached before this version have none. [URL] never goes into highlights,
  MyClippings.txt, a send or an AI question.

## AI questions (optional)

Nothing here is needed to read feeds. **AI is off by default**; while it is off (or has no key) the
app shows no AI button anywhere and sends nothing to any AI service.

To use it, open **Settings → AI**:

- **AI**: on / off.
- **Service**: tap it for the list: **Claude (Anthropic)**, **OpenAI**, **Gemini (Google)**,
  **OpenRouter**, **Groq**, **Mistral**, **DeepSeek**, **AI API (aiapi.network)**, **Ollama (on your network)**, and last
  **Other (OpenAI-compatible)** for any other server that speaks OpenAI's interface (LM Studio,
  a company proxy, ...). Each known service brings its own address and a model to start with;
  Ollama and Other ask for their address when chosen (e.g. `http://192.168.1.5:11434/v1`), and
  need no key unless the server wants one. Choosing another service resets Address, Model and
  Extra parameters to its own.
- **Address** (empty: the service's own), **Key** (your API key from the service; you pay the
  service for what you ask), **Model** (empty: the service's starting model, e.g.
  `claude-opus-5-5`, `gpt-5-mini`, `gemini-2.5-flash`, `deepseek-flash`), **Answer in** (a
  language, e.g. `Turkish`; empty: the language of the question).
- **Extra parameters (JSON)**: an object merged into every request as the service documents its
  fields; nested objects merge, `null` removes a field the app sends. A text that is not a JSON
  object is not saved. Examples:
  - OpenAI reasoning models, less thinking: `{"reasoning_effort":"minimal"}`
  - Gemini 2.5 Flash, no thinking: `{"generationConfig":{"thinkingConfig":{"thinkingBudget":0}}}`
  - Claude, more thorough (the app asks for low effort): `{"output_config":{"effort":"medium"}}`
  - any service, steadier or shorter answers: `{"temperature":0.3}`, `{"max_tokens":800}`
- **Connection: Tap to test** asks for a one-word answer and shows it (or the service's error).
- A long key is easier over USB: put `ai.txt` into `AppFiles/rss/` with lines such as
  `service=deepseek` (a name from the list, or `other` with `url=...`), `key=...`, `model=...`,
  `lang=...`, `extra={...}`. Opening Settings → AI (or the app) takes the settings in and
  **deletes the file**, so the key does not stay on the card. The key is kept in the app's private
  storage and shown only as `sk-ant…WXYZ`.

With AI on, an open article has one more button in its bar, **AI**. It opens the ready questions
(**Summarize**, **Key points**, **Explain simply**, **Background**, **What is missing?**, and
**Translate** when an answer language is set) and **Your question** (typed on a page of its own: a tap moves the cursor, several lines, up to 512 characters). The answer is laid
out like an article and paged the same way; **More** returns to the ready questions (with **Your question** for a follow-up; the whole
conversation goes along) (and **Start over**), Back returns to the article.
The conversation stays while that article is open.

What is sent: the article's title, feed, date, link and text as shown (the first 24 KB; with Full
text on, the whole article), plus your questions, to the service you chose, nowhere else. A reply
must come within 60 s; a failed one says why and the question can be asked again.

**Web search.** At the top of the ready questions, **Web search: off / on** (where the service has
a web search): while it is on, every question searches the web first, the ready ones (Background,
What is missing?, your own buttons) and your own, the first and the follow-ups; it is off again for
each new article. Claude, OpenAI, Gemini and OpenRouter search themselves; for DeepSeek the model first writes a short search
query from the whole article, the conversation and the question, the app runs DeepSeek's search
with it, and the results go with the question (one more request, which begins like the answer's,
so DeepSeek serves the article from its cache the second time). Groq, Mistral, AI API, Ollama and
Other have no web search here, so the switch does not show. Searches cost extra at the service.

**My buttons** (Settings → AI): up to six questions of your own, shown after the ready ones. Tap
one to change it (empty it to delete it), or **Add a button**, as `Label | question`. They are
kept in `AppFiles/rss/ai_buttons.txt`, one `Label | question` a line, which you can also edit
over USB.

## Images

With **Images in articles** on, pictures appear where they are in the text, as greyscale JPEGs at
most 456 px wide (the reader decodes JPEG but runs out of memory on PNG). The app fetches each
one from the free images.weserv.nl resizer itself; the Worker only reads the first bytes of each
original to know the size in advance, so the page layout never shifts. When the size cannot be
read, the picture is fitted into a 456×342 box. Only the pictures of the page on screen are
downloaded, one after the other, after the text; until then a frame marks their place. If the
resizer cannot deliver a picture, it shows as `[image]` and the article reads normally. Icons and
emoji are left out. Needs the updated rss-opds Worker.

A **long press on a picture** shows it on the whole screen, asked again from the resizer at the
screen's size so the lettering of a screenshot stays sharp; a wide one comes turned a quarter
(read it with the reader on its side). **Double tap** it (or **Zoom in**) for the part around that
place at 2x, then 4x, each part cut from the original so it stays sharp; drag to move it, the
arrow keys move half a screen. **Zoom out** goes back a step, **Back** to the whole picture and
then to the article.

## Build

```bash
python -I apps/rss/bundle.py         # src/*.lua -> index.lua (the tests run it too)
python xtpack.py apps/rss
python -I apps/rss/test_feeds.py     # the feed and OPML parser
python -I apps/rss/test_rss.py       # offline, Lua 5.4 via lupa, fake Worker
python -I apps/rss/test_rss_local.py # feeds on the reader: fake servers, gzip, 304, ranges
python -I apps/rss/test_ai.py        # the optional AI questions: requests, answers, screens
```

Edit `src/main.lua` (screens), `src/library.lua` (collections, fetching, storage),
`src/feeds.lua` (parsing); the optional AI questions are `tools/gamekit/ai.lua` (services, requests,
answers) and `aiui.lua` (their screens), shared with Instapaper, Readwise, wallabag and Hacker News
(ai.lua only) and built into each package (no app needs another); `index.lua` is generated.

Verified on an X4 Pro running Licorice 26102301 (2026-10-24) against a deployed Worker: HTTPS,
JSON decoding, list paging, article layout, Basic auth and path-token auth, offline cache.
