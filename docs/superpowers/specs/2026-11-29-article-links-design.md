# Links in articles (design)

Talked through with the user 2026-11-29.

## Why
The reading apps turn articles into plain text and drop the links, so a link cannot be followed
or kept. The user wants to see **where** a link is in the text and act on it there, not in a list at
the end ("en sonda topluca görünürse ne işe yaradığı belli olmaz").

## Goals
- In **RSS** and **Hacker News**, each link in an article shows as a small `[URL]` mark right after
  its text: `...yeni rapor[URL] yayımlandı` (user's form).
- A tap on the mark opens a box: the link's text and its full address, **Open**, **QR code**,
  **Close**.
- People on an older rss-opds Worker keep using RSS and Hacker News as they do now (user).

## Non-goals (this version)
- Instapaper, wallabag, Readwise, Wikipedia (user: RSS and Hacker News only).
- A separate browser app, web search, `Public/SharedLinks.txt`, a Links list at the end of the
  article (all dropped in this conversation; may come later).
- Opening a page without the Worker.

## Anti-goals
- Taps meant to turn the page opening the box: only the mark itself (with a small margin) opens it.
- A newer Worker showing raw markers in an older app, or an older Worker breaking a newer app.
- `[URL]` marks ending up in highlights saved to MyClippings.txt or sent to Readwise.

## Constraints
- API 2.33 (unchanged for both apps). The device's Lua: 32-bit integers, single floats, ~2 MB heap,
  callback budgets (on_draw 1500 ms), private files at most 256 KB.
- QR codes: the system's `ctx.qr:encode(url)`, as RSS's source QR at the end of an article and
  Notes already use; no encoder of our own.
- The Worker (`commafeed-opds/src/api.js`): the user allowed deploying it once it is ready and
  tested (2026-11-29).

## Approaches considered
- **An inline `[URL]` mark after the link text, tap → box (chosen by the user).**
- Underlining the link's words: shows the link best, but a large tap area that collides with page
  turns, and long links underline across lines.
- A numbered footnote `[3]`: short, but does not say it is a link (user).
- A Links list at the end of the article: the user's objection above.

## How the text carries links
- The same way images already do (`[[img:N]]` with `images=1`): a request flag **`links=1`**, and
  the text gets an inline marker **`[[url:N]]`** right after the link's text, with
  `"links": [{ "t": text, "u": url }, ...]` (N is 1-based into it).
  - **Worker:** `/api/article/<id>`, `/api/read`, `/api/feed` add the markers and `links` only when
    `links=1` is asked (an older app never asks, so it never sees markers). An older Worker ignores
    the flag and returns plain text, which the apps show as now, without marks.
  - **On the reader:** RSS's `F.html_to_text` (feeds read without the Worker) and Hacker News's
    comment / Ask HN text collect them the same way.
  - Kept: `http(s)` links only; not `javascript:`, `mailto:` or in-page `#` anchors; relative links
    made absolute against the article's address; a link whose text is empty or is an image only is
    dropped; at most 100 per article.
- Offline copies and cached articles keep the markers. A copy made before this change has none
  and shows as now.
- Hacker News's link at the top of a story (the story's own address) already has its QR on the
  story page; nothing changes there.

## In the article
- The layout turns `[[url:N]]` into a word `[URL]`, drawn one or two sizes smaller than the text
  and attached to the word before it.
- A tap on the mark (its box plus a small margin) opens the link box; any other tap turns the page
  as now; a long press still starts a highlight. A long press that starts on a mark does nothing
  special (my call).
- **The box:** the link's text (cut to a few lines), its address (wrapped), and the buttons:
  - **Open:** the page through the Worker's `/api/read?url=...&links=1`, shown in the same article
    screen (with its own `[URL]` marks to follow). **Back** returns to the article and the page it
    was on (a small stack, up to 5 deep; my call). Without a Worker the button says what to set.
  - **QR code:** the address as a large QR (`ctx.qr:encode`), with the address under it; a tap or
    Back closes it. A too-long address that cannot be encoded says so.
  - **Close.**
- Highlights: the `[URL]` words are left out of the text a highlight saves and sends (and the
  cloze in Highlight Review never sees them).

## My calls (for the user to check)
- The marker form `[[url:N]]` and the flag `links=1`, mirroring images.
- At most 100 links per article; Open's Back stack 5 deep.
- Open is a request the user asks for, like pictures and AI, so in offline mode it may wake Wi-Fi
  (the rule from the offline work).

## Left to the builder
The Worker's link collection in its HTML conversion; where each app's layout splits the marker
and hit-tests it; the box layout; tests (Worker unit tests, both apps' harness tests including an
older-Worker reply without `links`); the usual chores (READMEs, release notes, manifests' version
bumps, store export).
