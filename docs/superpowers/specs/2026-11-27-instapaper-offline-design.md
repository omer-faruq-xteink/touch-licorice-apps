# Instapaper: offline articles (design)

Approved by the user 2026-11-27 (short design, small change).

## Why
Read Instapaper articles where there is no Wi-Fi: the user downloads chosen articles beforehand
and reads them from their own list. RSS gets the same later, once this works.

## What
- **Long-press preview** of an article: a new button **Offline** downloads it (text) and keeps it;
  for an article already kept the button reads **Remove offline**.
- **Main menu: Offline articles (N)**, the kept articles, newest kept first, opened without
  network, laid out like the other lists (title, site, date, %, star).
  - Long-press the menu row: **Delete read (n)** and **Delete all (n)**, each needing a second tap.
  - Its preview: Remove offline, plus Prev / Open / Archive / Next as usual.
- **Long-press Unread, Starred (menu) or a folder (Folders screen)**: **Download newest 5 / 10 / 20**.
  Already kept ones count and are skipped; progress "3 / 10" in a box with **Stop**; a 402 / 429 or
  any error stops it and says how many were saved and why.

## Rules (my calls, accepted)
- Kept articles never fall to the 100 recently-opened copies limit; they go only when removed,
  deleted from the menu, or archived.
- "Read" = progress at least 95 % (the article's last page reached here, in KOReader or on the
  website as the lists report it).
- Archive and Star that fail for want of network wait in a queue and go out at the next start,
  like reading progress already does. Archive removes the kept copy at once.
- At most 200 kept articles (the app has 512 private files). Text only; with Images on, pictures
  load when online and show `[image]` offline.
- The Settings row of the old cache is renamed "Recently opened copies".

## Approaches considered
- A per-list "download" button (chosen in a reduced form: per article plus "newest N").
- A KOReader-style separate Offline section with feed selection and a download dialog: more
  screens for the same result.
- EPUB files opened in the system reader: progress, archive and star would no longer sync.

## wallabag and Readwise (user, 2026-11-27, after Instapaper worked on the device)
- One shared module, `tools/gamekit/offline.lua`, for all three; each app hands over how it
  fetches an article, a list and an action. Instapaper moved onto it too (retest on the device).
- wallabag: downloads from Unread, Starred, a tag; progress is the reader's own (wallabag keeps
  none); Archive / Star / unstar wait for the network.
- Readwise: downloads from Inbox, Later, Shortlist, Feed, a tag; a 429 waits 60 s and goes on (up
  to 5 times); a document read in parts keeps its first part; Archive / Later / Inbox wait for
  the network, tags do not.

## Left to the builder
Storage format, file names, the box drawing, how the queue is retried.
