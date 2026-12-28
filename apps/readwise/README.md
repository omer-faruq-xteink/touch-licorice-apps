# Readwise — XTOS Licorice mini app (API 2.33)

**Needs firmware with API 2.33**: older firmware refuses to install it and asks for an update
(the highlights write to the card's shared `Public` folder, which came with API 2.31).

Reads your [Readwise Reader](https://readwise.io/read) library on the device, as text. The app
reads Reader directly with a personal access token. It works like the Instapaper app (same list,
preview and article screens) and adds Reader's locations, tags and feed.

Changes (**Archive**, **Later** / **Inbox**, **tags**, marking a document seen) are `PATCH`es to
Reader's update endpoint, sent with the same token.

**Needs firmware with API 2.18** (XT Licorice 26110201 or later): the manifest asks for 2.18, so
older firmware refuses to install it and asks for an update. (Up to 0.2.0 the app also ran on older
firmware, where changes went through the rss-opds Worker's `/readwise` relay; no Worker is used
now.)


**Optional: questions to an AI** about the article you are reading (Claude, OpenAI, Gemini,
OpenRouter, Groq, Mistral, DeepSeek, Ollama or any OpenAI-compatible server, with your own key).
It is **off by default**, and while it is off nothing of it shows anywhere. See
[AI questions (optional)](#ai-questions-optional).

**Comes back where you left off.** After the reader sleeps, the Home key or a power-off, it opens again where you were: the document on its page (and part), Back to its list at the same place. Away more than an hour, it starts as before.

## Setup

1. Get your access token at <https://readwise.io/access_token>.
2. Install `readwise.xtapp` and open it; it starts on **Settings**. Tap **Access token** and type
   the token with the firmware keyboard. Easier for a long token: open the app once, put the
   reader in USB mode and write a line `token=<your token>` into
   `XTApps/readwise/files/config.txt` on the SD card. No typing at all: pair by QR code,
   below.
3. **Back** → **Inbox**.

### Pair by QR code (no typing)

1. On your laptop, run the pairing bridge: `python3 tools/readwise-pairing/bridge.py`
   (only the Python standard library; see
   [tools/readwise-pairing/README.md](../../tools/readwise-pairing/README.md)). It prints
   the `bridge=http://<laptop-ip>:8742` line to use.
2. Over USB, add that line to `XTApps/readwise/files/config.txt` on the SD card.
3. On the reader: **Settings → Pair by QR code**. A QR code and a 6-letter code appear.
4. Scan the QR code with your phone, paste your token from
   <https://readwise.io/access_token> into the page, and submit.
5. The reader checks the token with Readwise, saves it, and shows **Paired — token
   saved**. Back, then open Inbox.

The token is held by the bridge in memory only, used once, and deleted the moment the
reader fetches it; a code not used in 10 minutes expires (tap **New code** for a fresh
one). Run the bridge only on a network you trust — plain HTTP on the LAN, do not expose
the port to the internet.

The device must be on Wi-Fi; the app keeps it on while in use and lets it go when you leave.
The app does not bring Wi-Fi up at start, so reading only the offline articles never needs it:
the first tap on a menu row other than **Offline articles** and **Settings** does (and so does
Back from Settings after typing a connection setting there).
In **Offline articles** (and an article or the AI questions opened from them) the app does not
keep Wi-Fi up, and nothing done there brings it up: Archive, Star, marks, reading progress and
highlights to send wait and go once the network answers again (or at the next start). Only what
you ask for yourself, an AI question or a tapped picture, uses the network there. The
menu's second line says `changes go straight to Readwise`, or `no access token: open Settings`.

## Using it

- Menu: **Inbox**, **Later**, **Shortlist**, **Archive**, **Feed** (your RSS and newsletter feed
  in Reader), **Tags** (your Reader tags; tap one for its documents), **Settings**.
- Lists show twelve documents per screen: title, then site, the day it was saved, how far you
  read (`40%`) and `· unseen` for documents never opened. **Prev / Next**, the side buttons or a
  swipe page through them; Next past the last one loads the next twelve. **Reload** starts over.
- **Long-press** a document for a preview with its tags and Reader's summary: **Prev / Next** step
  through the list, **Open** reads it, **Archive** archives it and moves on to the next one, and a
  second row has **Later** and **Tags**. In Later the buttons are Archive and **Inbox**; in the
  Archive, Inbox and Later. A tap outside the box or Back closes it.
- **Tags** opens the keyboard with the document's tags, comma-separated; what you type replaces
  them (an empty box removes them all).
- Documents open on the page you reached last time on the reader, or else where Reader's own
  progress points (from the app or the website). Reader's API cannot set reading progress, so the
  position stays on the card. Opening an unseen document marks it seen in Reader.
- The last page shows the source's link as a **QR code**, then the two moves and **Tags**.
- **Text size** and **Images in articles** in Settings, as in Instapaper: **off**, **on tap** or
  **automatic** (in Offline articles always on tap).
- A **long press on a picture** shows it on the whole screen, asked again from the resizer at the
  screen's size so the lettering of a screenshot stays sharp; a wide one comes turned a quarter
  (read it with the reader on its side). **Double tap** it (or **Zoom in**) for the part around that
  place at 2x, then 4x, each part cut from the original so it stays sharp; drag to move it, the
  arrow keys move half a screen. **Zoom out** goes back a step, **Back** to the whole picture and
  then to the article.
- **Screen**: portrait or landscape. The app turns at once and opens that
  way next time; in landscape a list page holds 6 rows (Reader is asked for 6 at a time), the menu
  and Settings take two columns, and an open article is laid out again at about the same place.
- **Books, PDFs and long articles** are read in parts of a few dozen pages (`part 2` in the line
  under the title). **Next** on the last page of a part, or the **Next part** button there, opens
  the next one; **Prev** on the first page goes back to the end of the one before; the app opens
  again at the part and page you left. Reader sends an EPUB or a PDF as one piece of HTML, often
  megabytes, which the reader cannot hold at once: the app has it saved to
  `AppFiles/readwise/doc_<id>.json` and reads it a part at a time. The files of the 5 documents
  opened last stay (archiving one, or deleting the offline copies in Settings, removes it); an
  older one is fetched again when needed. A PDF that Reader has no text for shows its summary.
- **Offline articles**, for reading where there is no Wi-Fi: **Offline** in a document's
  long-press preview keeps it on the card (the button then reads **Remove offline**), and a
  **long press on Inbox, Later, Shortlist, Feed or a tag** (Tags) offers **Download newest 5 / 10 /
  20**: the newest ones not kept yet are saved one by one, with **Stop** (one that fails for want
  of network is tried once more, then skipped). When Reader says too
  many requests (it allows 20 a minute), the download waits a minute and goes on. **Offline
  articles (N)** in the menu lists them and opens them without a connection, at the page you left;
  of a book or another document read in parts, the first part is kept (the rest needs Wi-Fi). A
  **long press on Offline articles** offers **Delete read** (read to at least 95 % on this reader)
  and **Delete all**, each after a second tap. Up to 200 are kept, text only. They stay until
  removed, deleted or archived.
- **Archive** and **Later / Inbox** without a connection are done on the reader at once and sent
  to Reader at the next start (tags need a connection).
- Opened documents and lists are also saved on the card and open again without a connection. The
  100 most recently opened documents stay; an archived document's copy goes at once. **Recently
  opened copies** in Settings shows how many there are; tap it twice to delete them all (offline
  articles stay).
- Reader allows 20 list requests a minute; paging very fast can answer `Readwise: too many
  requests, wait a minute`.

Highlights made in Reader are not shown, and Shortlist cannot be set (Reader's API does not take it).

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

**Sending to Readwise**: Settings → **Send highlights**: **manual** (the box's **Send to
Readwise**; then it reads Sent to Readwise) or **automatic** (each new highlight as it is saved).
It goes to the document in Reader, with its note; a changed note is sent again and replaces the
old one there. Without a connection it waits for the next start. When Reader cannot find the
passage in its copy of the document, the status line says so and the box offers Send again.
Removing a sent highlight removes it in Reader too.

## AI questions (optional)

Nothing here is needed to read your articles. **AI is off by default**; while it is off (or not set
up) the app shows no AI button anywhere and sends nothing to any AI service. It works as in the
RSS app; each app keeps its own settings, and none needs another installed.

- **Settings → AI**: **AI** on / off; **Service** from a list (Claude, OpenAI, Gemini, OpenRouter,
  Groq, Mistral, DeepSeek, Ollama on your network, or **Other** for any OpenAI-compatible address);
  **Address** (empty: the service's own), **Key**, **Model** (empty: the service's starting model),
  **Answer in** (a language), **Extra parameters (JSON)** merged into every request (e.g.
  `{"reasoning_effort":"minimal"}`), and **Connection: Tap to test**.
- A long key is easier over USB: put `ai.txt` into `AppFiles/readwise/` with lines such as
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
so DeepSeek serves the article from its cache the second time). Groq, Mistral, Ollama and
Other have no web search here, so the switch does not show. Searches cost extra at the service.

**My buttons** (Settings → AI): up to six questions of your own, shown after the ready ones. Tap
one to change it (empty it to delete it), or **Add a button**, as `Label | question`. They are
kept in `AppFiles/readwise/ai_buttons.txt`, one `Label | question` a line, which you can also edit
over USB.

## Files

- `src/main.lua` — the app (Reader API layer, changes as PATCH, HTML-to-text, screens); `bundle.py`
  joins it with `tools/gamekit/ai.lua` and `aiui.lua` (the optional AI questions), `offline.lua` (offline articles) and
  `highlights.lua` (highlights and notes) into `index.lua`.
- `test_readwise.py` — offline test against a fake Reader API: `python -I apps/readwise/test_readwise.py`.
