# Reading Home — XTOS Licorice mini app (API 2.34, a home screen and a sleep screen)

A home screen about reading. Set it as the reader's home page and it opens at start, after the
lock screen and on the way back from the reader, the bookshelf and other apps.

## The home screen

- **The top:** the time, the date and the battery; **Options**. Until it is the home screen, a
  **Set as home screen** button under it (the reader asks you to confirm).
- **Continue reading:** the book you are reading in a card: cover, title, author, progress, page,
  the time left at your pace so far ("about 3 h 31 min left"; marked rough under 5%) and when you
  would finish at this week's pace ("done by Thursday"). A tap opens it. Under it, after reading,
  **Since last time:** "+24 min, 31 pages" (kept for the rest of the day).
- **Today:** minutes read against your daily goal, with a ring for the goal; your streak and books
  finished; the year: books finished against a yearly goal and whether you are on pace.
- **From your apps:** what our other apps have for today, one line each, a tap opens the app:
  "Anki: 12 cards due", "Tasks: 2 for today, 1 late", "Calendar: 14:00 Team meeting",
  "Highlight Review: 5 to review". Those apps write a small schedule to
  `Public/Reading Home/<app>.txt` when their data changes, so the counts move on with the days
  without opening them; new things (a card added, a task synced) need the app opened once.
- **This week:** a bar a day (solid when the goal was met, dotted under it) with the daily goal as
  a dotted line. A tap opens **Reading stats**: Week (each day with the books read), Month (a bar a
  day) or Year (a bar a month), with the total, days read, the average, the best day and the most
  read books, and all-time totals; < and > (or swipes, or the page keys) step through the periods.
- **Recent books:** the next three, a tap opens one.
- **Highlight and cards:** a passage from `Public/MyClippings.txt` (the reading apps' and Highlight
  Review's file), from another article than the last one, on one wake; on the next a card: a record
  ("8 days to beat your best streak of 12"), what you read a year ago today, a book nearly done, one
  to pick up again (read 10 minutes or more, not opened for two weeks), one not started yet. The
  cards are worked out once a day. A new one also comes after an hour. A tap opens Highlight Review
  on the highlight, or the card's book (the record: the stats).
- **Pinned apps:** up to four, with their icons. **Recent apps** (off at first): the apps used
  lately, without the pinned ones.
- **The bar:** Shelf, Files, Apps, Settings (the system's pages) and More (the function list).

## The sleep screen

Options > Sleep screen: Sleep screen on (the reader asks to confirm; only one app can be the sleep
screen), your text (e.g. "If found, please call ...", always in a frame at the bottom), and what it
shows: the date, the book's cover (large, small, off, or full: the cover fills the screen and the rest sits on it in white cards, low on the screen, the date at the top), its title, progress and time left, today's
reading against the goal, the day's highlight, and From your apps (off at first; worked out on the
sleep screen itself). Drawn when the reader sleeps and once an hour after.

## Options

Set / Clear home screen (always first), the daily goal (15-90 min), the yearly goal (6-100 books),
pinned apps (up to four), **Sections** (each section on or off, Up and Down to change the order,
Reset to default; one that does not fit is left out, the lowest first, and the highlight takes the
room left), Sleep screen (on / off, your text, what it shows). Back on the home screen opens the system's function
list; a long press of Back always goes to the bookshelf.

## How it stays quick

A home screen opens very often, so the first frame needs only small reads: the reader's book list
and totals, the settings, the day's highlight and the year's count (both worked out once a day),
and the last "From your apps" lines. The covers (about 0.7 s each on the reader) and the apps'
files come after the first frame, the current book's cover first; our apps' icons come from this
package (`data/icons.txt`, about 10 ms each instead of about 230 ms from the system). A frame or
load over 400 ms leaves its parts' times in `perf.txt` in the app's folder; `launch.txt` keeps how
the last openings came (the reader gives no reason after a wake, which counts as one).

## Files

`src/main.lua` (the home screen, Options, Sections, the app list, on `tools/gamekit`),
`src/stats.lua` (the stats page), `src/fromapps.lua` (From your apps, also on the sleep screen),
`src/lock/lock.lua` (the sleep screen), `bundle.py` (also writes
`data/icons.txt` from every app's `icon.png`, and `lockscreen.lua`); tests
`python -I apps/inkhome/test_inkhome.py`. The apps' side of "From your apps" is
`tools/gamekit/today.lua`.
