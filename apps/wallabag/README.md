# wallabag — XTOS Licorice mini app (API 2.33)

**Needs firmware with API 2.33**: older firmware refuses to install it and asks for an update
(the highlights write to the card's shared `Public` folder, which came with API 2.31).

Reads your [wallabag](https://wallabag.org) articles on the device, as text. wallabag is an open
read-later service: your own server, or a hosted one (wallabag.it, or a free public instance).
The app talks to the server's API directly: no Worker, no other service. It is built from the
Instapaper app (same list, preview and article screens) with **Archive**, **Star** and **Tags**.


**Optional: questions to an AI** about the article you are reading (Claude, OpenAI, Gemini,
OpenRouter, Groq, Mistral, DeepSeek, Ollama or any OpenAI-compatible server, with your own key).
It is **off by default**, and while it is off nothing of it shows anywhere. See
[AI questions (optional)](#ai-questions-optional).

**Comes back where you left off.** After the reader sleeps, the Home key or a power-off, it opens again where you were: the article on its page, Back to its list at the same place. Away more than an hour, it starts as before.

## Setup

1. In wallabag on the web, open **API clients management** (in the menu, or
   `https://<your server>/developer`) and **Create a new client** (any name). Note its
   **Client ID** and **Client secret**.
2. Install `wallabag.xtapp` and open it; it starts on **Settings**. Fill in **Server** (e.g.
   `app.wallabag.it`, or `https://wallabag.example.org`; `http://` works for a server on your own
   network), **Client ID**, **Client secret**, **Username** and **Password** with the firmware
   keyboard. Easier: open the app once, put the reader in USB mode and write the lines
   `host=...`, `client_id=...`, `client_secret=...`, `username=...`, `password=...` into
   `XTApps/wallabag/files/config.txt` on the SD card.
3. **Back**: the app signs in. Then **Unread**.

The app signs in with OAuth: the password gets an access token (an hour) and a refresh token
(about two weeks), kept in `token.txt`; later the refresh token gets a new one. The password is
kept in `config.txt` to sign in again once the refresh token has run out; leave it empty and
the app asks for it then. Changing any sign-in setting signs in afresh.

The device must be on Wi-Fi; the app keeps it on while in use and lets it go when you leave.
The app does not bring Wi-Fi up at start, so reading only the offline articles never needs it:
the first tap on a menu row other than **Offline articles** and **Settings** does (and so does
Back from Settings after typing a connection setting there).
In **Offline articles** (and an article or the AI questions opened from them) the app does not
keep Wi-Fi up, and nothing done there brings it up: Archive, Star, marks, reading progress and
highlights to send wait and go once the network answers again (or at the next start). Only what
you ask for yourself, an AI question or a tapped picture, uses the network there.

## Using it

- Menu: **Unread**, **Starred**, **Archive**, **Tags**, **Settings**.
- Lists show twelve articles per screen: title, then site, the day it was saved, the reading
  time, how far you read (`40%`) and `*` for starred. **Prev / Next**, the side buttons or a
  swipe page through them; Next past the last one loads the next twelve. **Reload** starts over.
- **Long-press** an article for a preview (site, date, reading time, tags): **Prev / Next** step
  through the list, **Open** reads it, **Archive** archives it and moves on to the next one.
- Articles are laid out with the system fonts (headings, quotes, lists) from the text wallabag
  saved. wallabag keeps no reading position, so the page you reached is kept on the reader and
  the article opens there again (the last 200 articles).
- The reader takes at most 128 KB per answer: a longer article comes as wallabag's plain-text
  export instead (no headings or pictures; the status line says "text only"). A server older
  than 2.4 sends every article's text with the list too; the app then asks 3 at a time.
- The last page shows the article's link as a **QR code**, then **Archive** and **Star** (tap
  **Starred** to remove the star).
- **Text size** and **Images in articles** in Settings, as in Instapaper: pictures come as
  greyscale JPEGs from the free images.weserv.nl resizer, for the page on screen only; **off**,
  **on tap** or **automatic** (in Offline articles always on tap).
- A **long press on a picture** shows it on the whole screen, asked again from the resizer at the
  screen's size so the lettering of a screenshot stays sharp; a wide one comes turned a quarter
  (read it with the reader on its side). **Double tap** it (or **Zoom in**) for the part around that
  place at 2x, then 4x, each part cut from the original so it stays sharp; drag to move it, the
  arrow keys move half a screen. **Zoom out** goes back a step, **Back** to the whole picture and
  then to the article.
- **Screen** in Settings: portrait or landscape. The app turns at once and
  opens that way next time; in landscape a list page holds 6 rows (the server is asked for 6 at a
  time), the menu and Settings take two columns, and an open article is laid out again at about the
  same place.
- **Offline articles**, for reading where there is no Wi-Fi: **Offline** in an article's
  long-press preview keeps it on the card (the button then reads **Remove offline**), and a
  **long press on Unread, Starred or a tag** (Tags) offers **Download newest 5 / 10 / 20**: the
  newest ones not kept yet are saved one by one, with **Stop** (one that fails for want of network
  is tried once more, then skipped). **Offline articles (N)** in the
  menu lists them, newest kept first, and opens them without a connection, at the page you left.
  A **long press on Offline articles** offers **Delete read** (read to at least 95 % on this
  reader: wallabag keeps no position) and **Delete all**, each after a second tap. Up to 200 are
  kept, text only. They stay until removed, deleted or archived.
- **Archive** and **Star** without a connection are done on the reader at once and sent to the
  server at the next start.
- Opened articles and lists are also saved on the card and open without a connection. The 100 most
  recently opened articles stay; an archived article's copy goes at once. **Recently opened
  copies** in Settings: tap twice to delete them all (offline articles stay).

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

## AI questions (optional)

Nothing here is needed to read your articles. **AI is off by default**; while it is off (or not set
up) the app shows no AI button anywhere and sends nothing to any AI service. It works as in the
RSS app; each app keeps its own settings, and none needs another installed.

- **Settings → AI**: **AI** on / off; **Service** from a list (Claude, OpenAI, Gemini, OpenRouter,
  Groq, Mistral, DeepSeek, AI API (aiapi.network), Ollama on your network, or **Other** for any OpenAI-compatible address);
  **Address** (empty: the service's own), **Key**, **Model** (empty: the service's starting model),
  **Answer in** (a language), **Extra parameters (JSON)** merged into every request (e.g.
  `{"reasoning_effort":"minimal"}`), and **Connection: Tap to test**.
- A long key is easier over USB: put `ai.txt` into `AppFiles/wallabag/` with lines such as
  `service=deepseek`, `key=...`, `model=...`. Opening Settings → AI (or the app) takes it in and
  **deletes the file**.
- With AI on, an open article has one more button in its bar, **AI**: the ready questions
  (**Summarize**, **Key points**, **Explain simply**, **Background**, **What is missing?**,
  **Translate** when an answer language is set) and **Your question** (typed on a page of its own: a tap moves the cursor, several lines, up to 512 characters). The answer is laid
  out and paged like the article; **More** returns to the ready questions (with **Your question** for a follow-up; the whole
conversation goes along) (and **Start over**), Back returns to the article. The article's title, link and text
  as shown (the first 24 KB) go to the service you chose, nowhere else.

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
kept in `AppFiles/wallabag/ai_buttons.txt`, one `Label | question` a line, which you can also edit
over USB.

## Files

- `icon.png`, from `logo-square.svg`: the [wallabag logo](https://github.com/wallabag/logo) by Maylis
  Agniel, Free Art License 1.3 (see NOTICE.md).
- `src/main.lua` — the app (OAuth and the wallabag API v2, HTML-to-text, screens); `bundle.py` joins
  it with `tools/gamekit/ai.lua` and `aiui.lua` (the optional AI questions), `offline.lua` (offline articles) and
  `highlights.lua` (highlights and notes) into `index.lua`.
- `test_wallabag.py` — offline test against a fake wallabag server: `python -I apps/wallabag/test_wallabag.py`.
