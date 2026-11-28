# RSS: offline reading (design)

Approved by the user 2026-11-28; a ticked CommaFeed category takes N per feed when the Worker sends feed_ids (user, same day).

## Why
Read RSS where there is no Wi-Fi, after one bulk download beforehand. Unlike Instapaper, wallabag
and Readwise, RSS has sources at several levels (CommaFeed accounts, their categories, feeds and
tags; collections on the reader, their folders and feeds), so the user picks what to download in a
separate Offline menu, as in KOReader's RSS reader, instead of long-pressing lists one by one.

## What
- **Sources screen:** a new row **Offline (N)** before Settings. A long press offers
  **Delete read** and **Delete all**, each after a second tap (as in the other apps).
- **Offline menu** (tapping that row):
  - **Articles (N)**: the downloaded articles, newest first, each row with its feed's name;
    opened without a connection, with the usual preview, paging and reading progress.
  - **Choose feeds (k chosen)**: a tree to tick: each CommaFeed account (whole account,
    Starred, categories, feeds, tags) and each collection (whole collection, folders, feeds).
    A row with children opens on tap; its tick box selects it. A ticked folder or category means
    everything in it, including feeds added later. The choice is saved.
  - **Per feed: 5 / 10 / 20** (default 10) and **Only unread: on / off** (default on).
  - **Download now**: for every chosen feed (folders expanded to their feeds), the newest N
    articles not kept yet, one by one, with progress and **Stop**, the same failure handling as
    the other apps (network error: one retry then skip; article error: skip; token / 401–403 /
    429 / storage full: stop and say why). The summary says how many were saved per run.
- **Preview of an article** (any list): **Offline / Remove offline**, as in the other apps.
- **Read marks** made offline: CommaFeed articles are marked read when opened and the mark is
  sent when online (queued like Archive in the other apps); feeds on the reader keep their marks
  on the reader as now. Star waits in the same queue.

## Text that is saved
- CommaFeed: the article as `/api/article/<id>` returns it, **without** marking it read on the
  server (marking happens when it is opened).
- Feeds on the reader: the feed is fetched first; then the full text through the Worker when
  Full text is on, else the feed's own text, else the summary (said so in the article).
- Text only, as in the other apps.

## Rules (my calls)
- At most 200 kept articles; the download stops when that or the storage is full and says so.
- Kept articles stay until removed or deleted; they never fall to the recently-opened-copies
  limit. The Settings row "Offline copies" is renamed "Recently opened copies".
- "Read" for Delete read = progress at least 95 % or marked read.
- No "delete before downloading" option (Delete read does that by hand).

## Approaches considered
- Long-press on each list (as in the other three apps): one level at a time, no way to download a
  whole collection or several feeds at once.
- **A separate Offline menu with a feed tree (chosen, user 2026-11-28).**
- EPUB export to the system reader: read marks and star would no longer sync.

## Left to the builder
- Reuse `tools/gamekit/offline.lua` (storage, boxes, queue); extend it for a download over
  several lists, keeping the other three apps unchanged.
- Ids across sources (CommaFeed id vs. local feed+item hash), the selection file, tree drawing,
  how folders are expanded, the private-file budget (local feeds use 2 files each).
