# Instapaper — XTOS Licorice mini app (API 2.33)

**Needs firmware with API 2.33**: older firmware refuses to install it and asks for an update
(the highlights write to the card's shared `Public` folder, which came with API 2.31).

Reads your [Instapaper](https://www.instapaper.com) articles on the device, as text. The app talks
to the Instapaper API v2 directly with a personal access token: no Worker, no other service. It
works like the RSS app (same list, preview and article screens) and adds what a read-later list
needs: reading progress, **Archive** and **Star**.


**Optional: questions to an AI** about the article you are reading (Claude, OpenAI, Gemini,
OpenRouter, Groq, Mistral, DeepSeek, Ollama or any OpenAI-compatible server, with your own key).
It is **off by default**, and while it is off nothing of it shows anywhere. See
[AI questions (optional)](#ai-questions-optional).

**Comes back where you left off.** After the reader sleeps, the Home key or a power-off, it opens again where you were: the article on its page, Back to its list at the same place. Away more than an hour, it starts as before.

## Setup

The app needs an **access token**, a long code from Instapaper that lets it read your list. You make
it once, in a computer's browser (a few minutes; the steps are under
[Getting an access token](#getting-an-access-token)). Then:

1. Install `instapaper.xtapp` and open it; it starts on **Settings**. Tap **Access token** and type
   the token with the firmware keyboard. Easier for a long token: open the app once, put the
   reader in USB mode and write a line `token=<your token>` into
   `XTApps/instapaper/files/config.txt` on the SD card.
2. **Back** → **Unread**.

The device must be on Wi-Fi; the app keeps it on while in use and lets it go when you leave.
The app does not bring Wi-Fi up at start, so reading only the offline articles never needs it:
the first tap on a menu row other than **Offline articles** and **Settings** does (and so does
Back from Settings after typing a connection setting there).
In **Offline articles** (and an article or the AI questions opened from them) the app does not
keep Wi-Fi up, and nothing done there brings it up: Archive, Star, marks, reading progress and
highlights to send wait and go once the network answers again (or at the next start). Only what
you ask for yourself, an AI question or a tapped picture, uses the network there.

### Getting an access token

Instapaper gives a personal token to an "application" of your own. Nobody else uses it, and it does
not need to be reviewed or published.

1. Sign in at [instapaper.com](https://www.instapaper.com) with your Instapaper account.
2. Open [instapaper.com/developers/applications/create](https://www.instapaper.com/developers/applications/create)
   (Developers → **New App**) and fill in **Register an application**: **Title** any name, such as
   `<your name> Xteink`; **Description** a line, such as `Reading my articles on an Xteink e-reader`;
   **Application URL** any page, such as this app's page
   (`https://omer-faruq-xteink.github.io/touch-licorice-apps/apps/instapaper/`); **Admin contact
   email** your email. Leave **Callback URIs** empty (they are only for apps other people sign in
   to), tick **I have read and accept the API Terms of Use** and press **Register application**.
3. Instapaper then shows the application's **Consumer Key** and **Consumer Secret** (its client ID
   and client secret). This app needs neither: they are for the older email and password sign-in.
   The secret is shown only once, so keep it somewhere if you may want it for something else.
4. Leave the application in **Owner Only** mode, as it starts, and do not press **Submit for
   Review**: it works with your own account only, which is all this app needs. Owner Only also
   means the article text is fetched for personal use, which needs no extra Instaparser key.
5. Open it from [instapaper.com/developers/applications](https://www.instapaper.com/developers/applications)
   (**Your Apps**) and select **Generate access token**. Copy the whole token: it is shown only once.
6. Put the token into the app (step 1 above).

The token lasts until you revoke it. **Regenerate** or **revoke** on the same page stops the old one
at once; then put the new token into the app. Anyone with the token can read and change your
Instapaper list, so keep it to yourself (it is also in `config.txt` on the card).

If the app says **token rejected (401)**, the token was not copied whole or was revoked: generate a
new one. **HTTP 402** or **HTTP 429** while opening an article means Instapaper's article parser is
out of free credits or busy for a while: try again later.

## Using it

- Menu: **Unread**, **Starred**, **Archive**, **Folders** (your Instapaper folders), **Settings**.
- Lists show twelve articles per screen: title, then site, the day it was saved, how far you read
  (`40%`) and `*` for starred. **Prev / Next**, the side buttons or a swipe page through them;
  Next past the last one loads the next twelve. **Reload** starts over.
- **Long-press** an article for a preview with the saved description, in a box of one fixed size
  that takes the screen (the list's buttons are hidden meanwhile): **Prev / Next** step through
  the list, **Open** reads it, **Archive** archives it and moves on to the next one. A tap outside
  the box or Back closes it.
- Articles are laid out with the system fonts (headings, quotes, lists) and open **where you left
  off**: the progress Instapaper keeps (also from KOReader or the website). Leaving an article
  sends the page you reached back to Instapaper: one request per article, not per page. If you
  leave the app from inside an article, or the request fails, the position is kept on the card and
  sent at the next start. Tap the left third to go back a page, elsewhere to go on; the side
  buttons and swipes work too.
- The last page shows the article's link as a **QR code** (to open it on a phone), then
  **Archive** (archives it and returns to the list) and **Star**.
- **Text size** in Settings, as in RSS: the three system sizes (small / default / large) or any
  size from 16 to 40 px in the reader's .ttf font, with a sample.
- **Screen** in Settings: portrait or landscape. The app turns at once and
  opens that way next time; in landscape a list page holds 6 rows (the server is asked for 6 at a
  time), the menu and Settings take two columns, and an open article is laid out again at about the
  same place.
- **Images in articles** in Settings (off by default): pictures appear where they are in the text,
  as greyscale JPEGs fitted to the screen width, from the free images.weserv.nl resizer, loaded
  for the page on screen only. Icons and tracking pixels are left out; a picture that cannot be
  loaded shows as `[image]`, the text never waits for it. Three values:
  **off**, **on tap** (a frame reading "Tap to load the image" marks each picture; a tap on it
  loads it, a tap beside it turns the page) or **automatic** (each page's pictures load as it
  shows). In **Offline articles** pictures load only on a tap even when automatic, so none brings
  Wi-Fi up unasked.
- A **long press on a picture** shows it on the whole screen, asked again from the resizer at the
  screen's size so the lettering of a screenshot stays sharp; a wide one comes turned a quarter
  (read it with the reader on its side). **Double tap** it (or **Zoom in**) for the part around that
  place at 2x, then 4x, each part cut from the original so it stays sharp; drag to move it, the
  arrow keys move half a screen. **Zoom out** goes back a step, **Back** to the whole picture and
  then to the article.
- **Offline articles**, for reading where there is no Wi-Fi: **Offline** in an article's
  long-press preview keeps it on the card (the button then reads **Remove offline**), and a
  **long press on Unread, Starred or a folder** offers **Download newest 5 / 10 / 20**: the
  newest articles there that are not kept yet are saved one by one, with **Stop**; one that fails
  for want of network is tried once more, then skipped, and one Instapaper cannot parse (HTTP 400)
  is skipped at once; when Instapaper's parser says 402 / 429
  (out of credits, busy) the download stops and says so.
  **Offline articles (N)** in the menu lists them, newest kept first, and opens them without a
  connection; their reading progress is kept and sent when the reader is online again. A
  **long press on Offline articles** offers **Delete read** (read to at least 95 %, here or
  elsewhere) and **Delete all**, each after a second tap. Up to 200 are kept, text only (with
  Images on, pictures show when online). They stay until removed, deleted or archived.
- **Archive** and **Star** without a connection are done on the reader at once and sent to
  Instapaper at the next start.
- Opened articles and lists are also saved on the card and open again without a connection. The
  100 most recently opened articles stay; older copies are removed, and an archived article's copy
  goes at once. **Recently opened copies** in Settings shows how many there are; tap it twice to
  delete them all (offline articles, lists, settings and reading progress stay).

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
  (tap twice), **Add note** / **Edit note**, **Send to Instapaper**, **Ask AI: passage only** (the passage with the title, site and link) and **Ask AI: with the article**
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

**Sending to Instapaper**: Settings → **Send highlights**: **manual** (the box's **Send to
Instapaper**; then it reads Sent to Instapaper) or **automatic** (each new highlight as it is
saved). The note goes with it; a sent highlight whose note changes can be sent again (it is
replaced there). Without a connection it waits for the next start. Instapaper allows 5 highlights a
month without Premium: the status line says so, and the highlight stays on the reader and in
MyClippings.txt. Removing a sent highlight removes it at Instapaper too.

## AI questions (optional)

Nothing here is needed to read your articles. **AI is off by default**; while it is off (or not set
up) the app shows no AI button anywhere and sends nothing to any AI service. It works as in the
RSS app; each app keeps its own settings, and none needs another installed.

- **Settings → AI**: **AI** on / off; **Service** from a list (Claude, OpenAI, Gemini, OpenRouter,
  Groq, Mistral, DeepSeek, AI API (aiapi.network), Ollama on your network, or **Other** for any OpenAI-compatible address);
  **Address** (empty: the service's own), **Key**, **Model** (empty: the service's starting model),
  **Answer in** (a language), **Extra parameters (JSON)** merged into every request (e.g.
  `{"reasoning_effort":"minimal"}`), and **Connection: Tap to test**.
- A long key is easier over USB: put `ai.txt` into `AppFiles/instapaper/` with lines such as
  `service=deepseek`, `key=...`, `model=...`. Opening Settings → AI (or the app) takes it in and
  **deletes the file**.
- With AI on, an open article has one more button in its bar, **AI**: the ready questions
  (**Summarize**, **Key points**, **Explain simply**, **Background**, **What is missing?**,
  **Translate** when an answer language is set) and **Your question** (typed on a page of its own: a tap moves the cursor, several lines, up to 512 characters). The answer is laid
  out and paged like the article; **More** returns to the ready questions (with **Your question** for
  a follow-up; the whole conversation goes along) (and **Start over**), Back returns to the article.
  The article's title, link and text as shown (the first 24 KB) go to the service you chose, nowhere else.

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
kept in `AppFiles/instapaper/ai_buttons.txt`, one `Label | question` a line, which you can also edit
over USB.

## Files

- `src/main.lua` — the app (Instapaper API v2 layer, HTML-to-text, screens); `bundle.py` joins it with
  `tools/gamekit/ai.lua` and `aiui.lua` (the optional AI questions), `offline.lua` (offline articles) and
  `highlights.lua` (highlights and notes) into `index.lua`.
- `test_instapaper.py` — offline test against a fake Instapaper API: `python -I apps/instapaper/test_instapaper.py`.
