# Hacker News — XTOS Licorice mini app (API 2.33)

**Needs firmware with API 2.33**: older firmware refuses to install it and asks for an update
(the highlights write to the card's shared `Public` folder, which came with API 2.31).

[Hacker News](https://news.ycombinator.com) on the reader. Needs Wi-Fi; read-only (no login, no
voting).

**Optional: questions to an AI** about a story and its comments (Claude, OpenAI, Gemini,
OpenRouter, Groq, Mistral, DeepSeek, Ollama or any OpenAI-compatible server, with your own key).
It is **off by default**, and while it is off nothing of it shows anywhere. See
[AI questions (optional)](#ai-questions-optional).

- **For you**: the stories of the last two days (10 points or more) on the topics you choose,
  best matches first, in one search (Algolia's HN search). **Add a topic** on the tab when it is
  empty; on any story, **More like this** follows a word of its title and **Less like this** mutes
  a word or the story's site. With topics, the app opens on For you. Settings → **For you** lists
  every topic, muted word and muted site: tap one to **Edit** or **Remove** it. They are kept in
  `foryou.txt` in the app's folder (`XTApps/hackernews/files/`), one a line, to edit on a computer
  too: `rust` a topic, `machine learning` a phrase, `-crypto` a muted word, `-site:medium.com` a
  muted site (and its subdomains).
- **Sleep screen** (Settings → For you → Sleep screen): your For you stories when the reader is
  locked, fetched again every 30 minutes, hour, 3 or 6 hours (only when that much time has passed;
  the reader wakes at most hourly), with the time they were fetched. The store's build shows the
  stories the app fetched last.
- **Top, New, Best, Ask, Show** in HN's own order (the official Firebase API), 24 stories at a
  time: Next past the last one loads more. **Find** searches all stories (Algolia's HN search).
  The last list of each tab is kept, so the app opens with something to read.
- **A story** opens with its title, points, author and age, then its text (Ask HN), or the
  linked article as text through your [rss-opds](https://github.com/omer-faruq-xteink/rss-opds)
  Worker, the one the RSS app uses, with its pictures where they are in the text (Settings:
  Pictures in articles: **automatic** by default, **on tap** (a tap on a picture's frame loads it)
  or **off**). Every linked story ends with its address as a QR code,
  to open on a phone.
- A **long press on a picture** shows it on the whole screen, asked again from the resizer at the
  screen's size so the lettering of a screenshot stays sharp; a wide one comes turned a quarter
  (read it with the reader on its side). **Double tap** it (or **Zoom in**) for the part around that
  place at 2x, then 4x, each part cut from the original so it stays sharp; drag to move it, the
  arrow keys move half a screen. **Zoom out** goes back a step, **Back** to the whole picture and
  then to the article.
- **Comments** (the button on a story, or a long press on a story in the list) come level by
  level in HN's order: the replies to the story, each with its author and age; tap
  "n replies >" to read the replies to that comment, Back to come up, Top for the first level.
  They load one by one while you read (two pages ahead), so long threads start at once.
- A tap on a page turns it: the left third back, elsewhere on (in comments, tap "n replies >" to
  go down instead). Swipes and the side buttons turn pages too; Settings → **Text size**: the three system sizes, or any size from 16 to
  40 px in the reader's .ttf font, with a sample.

**Settings**, the same values as in the RSS app:

- **Worker host**: the Worker's address alone, e.g. `rss-opds.<you>.workers.dev` (`https://` and
  a trailing `/` may be typed too; they are left out).
- **Path token** (the part after `/k/`) or **user:password** for Basic auth, whichever your Worker
  uses (`OPDS_TOKEN`, or `OPDS_USER` / `OPDS_PASS`); the other stays empty.
- **Screen**: portrait or landscape. The app turns at once and opens that
  way next time; in landscape a list page shows 4 stories, Settings takes three columns, and an
  open story or comment page is laid out again at about the same place.

The [Worker setup](https://omer-faruq-xteink.github.io/touch-licorice-apps/tools/worker/) page walks through a Worker for Hacker News alone (no CommaFeed account
needed) and works out these two values. The article text needs the Worker's `/api/read` route (rss-opds after October 2026: `git pull`,
`npx wrangler deploy`) and one of its full-text services (Instaparser, Diffbot or Instapaper);
without it the app says why and shows the QR code.

**Comes back where you left off.** After the reader sleeps, the Home key or a power-off, it opens again where you were: the story or its comments on their page, Back to the list at the same place. Away more than an hour, it starts as before.

## Highlights

Mark passages while reading; they stay with a story or a comment and are collected on the card.

- **Long press** a word of the text: it is framed, the highlight has started. **Drag**: the words
  up to your finger are framed. **Lift** the finger: the highlight is saved ("Highlighted") and
  underlined from then on, also after the text size or the screen turns. A long press on a
  picture still opens it on the whole screen.
- **Over the page**: lift on the page's last word (or below the last line) and the page turns,
  with "The highlight goes on: tap or drag to where it ends" at the top; a tap or drag there ends
  it. A highlight can run over several pages; Back or a side key ends it on the page before.
- In the **comments** a highlight stays inside one comment.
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

A link in an article (through the Worker) or in a comment shows as a small **[URL]** right after
its text.

- A **tap on [URL]** opens a box with the link's text and address: **Open**, **QR code**, **Close**.
  A tap anywhere else turns the page as always.
- **Open** reads the page through the Worker and shows it like a story (title, site, text, its own
  [URL] marks; Back / Prev / Next, and AI when it is on: the page's text, no comments); **Back** returns to the story or the comments where you were
  (up to 5 pages deep). Without a Worker it says to set one.
- **QR code** shows the address as a large QR code to open it on your phone; a tap returns.
- Article marks need the Worker updated (links=1); with an older one the article shows as before.
  [URL] never goes into highlights, MyClippings.txt or an AI question.

## AI questions (optional)

Nothing here is needed to read Hacker News. **AI is off by default**; while it is off (or not set
up) the app shows no AI button anywhere and sends nothing to any AI service. The settings are the
RSS app's (each app keeps its own; neither needs the other installed):

- **Settings → AI**: **AI** on / off; **Service** from a list (Claude, OpenAI, Gemini, OpenRouter,
  Groq, Mistral, DeepSeek, AI API (aiapi.network), Ollama on your network, or **Other** for any OpenAI-compatible address);
  **Address** (empty: the service's own), **Key**, **Model** (empty: the service's starting model),
  **Answer in** (a language), **Extra parameters (JSON)** merged into every request (e.g.
  `{"reasoning_effort":"minimal"}`, or for Gemini 2.5 Flash without thinking
  `{"generationConfig":{"thinkingConfig":{"thinkingBudget":0}}}`), and **Connection: Tap to test**.
- A long key is easier over USB: put `ai.txt` into `AppFiles/hackernews/` with lines such as
  `service=deepseek`, `key=...`, `model=...`. Opening Settings → AI (or the app) takes it in and
  **deletes the file**.

With AI on, a story and its comments get an **AI** button. It opens the ready questions:

- **Send** (tap to change, remembered): what goes with the questions —
  **Article + comments**, **Article** (the story's text: the article through your Worker, or an
  Ask HN post), **Comments** (the discussion only), or **Link + comments** (the article's address
  instead of its text, cheaper; the model sees only the address).
- **Summarize**, **Key points**, **Explain simply**, **Background**, **What is missing?** (not with
  Comments alone), **The discussion** and **Disagreements** (when comments go), **Translate** (when
  an answer language is set), **Your question** (typed on a page of its own: a tap moves the cursor, several lines, up to 512 characters), and **Start over**.

The answer is laid out and paged like a story; **More** returns to the ready questions (with **Your question** for a follow-up; the whole
conversation goes along), Back returns to the story or comments. The
conversation stays while that story is open.

The comments are fetched all at once (Algolia's search, 200 a request, at most 600) the first time
they are to be sent, and written out as "author: text" with replies indented under the comment
they answer, the first level in HN's order; long discussions are cut (about 50 KB with the
article, as the reader sends at most 64 KB). A reply must come within 60 s; a failed one says why
and the question can be asked again.

Files: `src/hn.lua` (the APIs' addresses, HN's HTML as text, the comments as text for the AI, word
wrap), `src/main.lua` (on `tools/gamekit`), `tools/gamekit/ai.lua` (the AI part, shared with RSS),
`bundle.py`, `test_hackernews.py` and `test_ai.py` (`python -I apps/hackernews/test_hackernews.py`,
`python -I apps/hackernews/test_ai.py`).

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
kept in `AppFiles/hackernews/ai_buttons.txt`, one `Label | question` a line, which you can also edit
over USB.
