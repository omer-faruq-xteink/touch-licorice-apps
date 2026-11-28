# Highlights in the reading apps (design)

Approved by the user 2026-11-28 (with Hacker News and its comments, highlights across pages, the
clippings file as an archive, Remove / Ask AI on a long press).

## Why
Mark passages while reading an article, see them again when the article is opened, and collect
them in one Kindle-style file, `Public/MyClippings.txt`, that every app adds to and the user can
copy off the card. The file is an archive: written to, never cut.

## Scope
Instapaper, wallabag, Readwise, RSS and Hacker News, there both the article text and the comment
pages (user: the comments are as valuable as the story). A highlight in the comments belongs to
one comment (kept by the comment's id and the position in its text, since the comment pages load
level by level); within a comment it can still run over pages. Its clipping reads
`- Your Highlight on a comment by <user> | Added on ...` under the line `Story title (Hacker News
comments)`, as a comment has no place in percent. One shared module, `tools/gamekit/highlights.lua`, bundled into each app like
`offline.lua`. **First app: Instapaper** (my call), then the others.

## Firmware
The apps move to **API 2.33** (the newest; public folders need 2.31, underline text 2.28) and
declare the `folders` permission. Older firmware refuses the update; the user updates the reader
(user, 2026-11-28).

## Making a highlight
- **Long press on the article's text** (0.7 s, the host's `hold`): the word under the finger is
  marked (inverted box): the highlight has started.
- **Drag**: everything from the start word to the word under the finger is marked as the finger
  moves (`move` events, at most every 50 ms; the e-ink picture follows in steps).
- **Lift the finger**: the highlight ends at that word and is saved at once; the status line says
  "Highlighted". Lifting where it started makes a one-word highlight.
- A long press on a picture still opens it full screen.

## Across pages
- When the finger is lifted on the **last word of the page** (or below the last line), the
  highlight does not end: the page turns, and a box says briefly **"The highlight goes on: tap
  or drag to where it ends. Back ends it on the previous page."**
- On the new page the marking starts at its first word; a **tap** ends the highlight at the
  tapped word, or a **drag** marks up to where the finger is lifted. Lifting on that page's last
  word turns again, so a highlight can run over several pages.
- **Back** ends it where it was (the end of the previous page); a page turn with the side keys
  or a swipe does the same.
- Why not turn the page while the finger is still down: the finger would then be at the bottom of
  the new page and mark all of it at once.

## Seeing and deleting
- Highlighted words are drawn underlined (thick) wherever the article is opened: online, from the
  recently opened copy or offline; also after the text size or the screen turns (kept as
  positions in the article's text, not in lines).
- **Long press on highlighted text** (user) → a box with its text, **Remove highlight** (second tap
  confirms), **Ask AI: passage only** and **Ask AI: with the article** (only while AI is on;
  user 2026-11-28: the first sends the passage with the title, source, date and link, the second
  the article's text too; the AI screen opens with the ready questions about the passage) and **Close**; **Add note** joins it once notes are built. A long press there opens
  this box instead of starting a new highlight, and a tap still turns the page as everywhere.
  Removing takes it out of the article only.

## MyClippings.txt (an archive)
Appended when a highlight is saved, Kindle's layout:

```
Article title (site or feed)
- Your Highlight at 42% | Added on Friday, 28 November 2026 14:16:00

The highlighted text
==========
```

- The percentage is where the highlight starts in the article (its page of all pages).
- Local date and time from the reader's clock, in English like Kindle's.
- One file for all apps. **Nothing is ever removed from it** (user): deleting a highlight in an
  app, removing an offline article or uninstalling leaves the file as it is.

## Sending to the service (user, 2026-11-28; Instapaper first, then wallabag and Readwise)
- Settings: **Highlights to Instapaper: manual / automatic** (default manual).
- Manual: the long-press box has **Send to Instapaper**; once sent it reads **Sent to
  Instapaper** and does nothing. Automatic: each new highlight is sent when saved; one that could
  not be sent shows **Send to Instapaper** in its box again.
- Without a connection a send waits and goes at the next start (like Archive and Star).
- Instapaper's 403 "Non-subscribers are limited to 5 highlights per month" is said in the status
  line ("Instapaper: 5 highlights a month without Premium"); the highlight stays on the reader and
  in MyClippings.txt.
- Removing a sent highlight also deletes it at Instapaper (queued without a connection);
  MyClippings.txt is never touched.

## Notes (user, 2026-11-28)
- The long-press box shows **Note:** and the first four lines of a highlight's note under the
  passage (cut with "…"); its button reads **Edit note** when there is one, else **Add note**.
- A noted highlight has a small filled square after its last word in the article.
- Writing: a note screen with the passage at the top and the system keyboard's multi-line text
  area (up to 512 characters); Save keeps it, Back leaves it as it was; saving an empty note
  removes it.
- MyClippings.txt, Kindle's way, a separate entry after its highlight:
  `- Your Note at 42% | Added on ...` (comments: `- Your Note on a comment by <user> | ...`).
  Only the note entry is appended, never the highlight again (user, 2026-11-28: tools pair a note
  with its highlight by title and place, and a highlight written twice would be imported twice).
  A changed note appends a new note entry; removing a note writes nothing.
- Instapaper: the note goes with the highlight. A sent highlight whose note changes shows
  **Send to Instapaper** again (automatic: sent at once); sending deletes the old one there and
  creates it again with the note (it counts toward the monthly 5 without Premium).

## In AI answers (user, 2026-11-28)
- The same long press, drag and lift works in an AI answer (the RSS-style apps' shared AI screen and
  Hacker News's own). The clipping reads `Article title (AI answer)` / `- Your Highlight on an AI
  answer | Added on ...`; notes as elsewhere.
- Not kept: answers are not saved, so their highlights live only while the app runs (not in
  highlights.txt) and are never sent to a service; the box has no Send and no Ask AI.

## Sending to Readwise (user, 2026-11-28)
- Settings → **Send highlights** (manual / automatic) as in Instapaper.
- Reader's save endpoint with `parent_id` (the document) and `content` (the passage), `notes` the
  note; sending again updates the note there, so a changed note is re-sent, not deleted first.
  Removing deletes it (`/api/v3/delete/<id>/`). A 400 (passage not found) is said in the status line.

## Rules (my calls)
- Highlights are kept per article in the app's private storage (one index file, not a file per
  article: the 512-file limit).
- No sync to the services in this step; no notes yet (user: highlights first, notes later).

## Approaches considered
- **Long press, drag, release; lift on the last word to go on (chosen).**
- Turning the page while the finger is down: marks the whole new page (see above).
- Long press the first word, tap the last: two steps, less direct.
- Clippings per app without the new API: dropped once the user chose API 2.33.

## Left to the builder
The module's interface, how each app's layout records word positions, the index format, the
redraw throttling while dragging, the exact zone counted as "the last word".
