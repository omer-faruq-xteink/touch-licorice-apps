# Reading Home — XTOS Licorice mini app (API 2.34, a home screen)

A home screen about reading. Set it as the reader's home page and it opens at start, after the
lock screen and on the way back from the reader, the bookshelf and other apps.

## The screen

- **The top:** the time, the date and the battery; **Options**. Until it is the home screen, a
  **Set as home screen** button under it (the reader asks you to confirm).
- **Continue reading:** the book you are reading: cover, title, author, progress, page, and the
  time left at your pace so far ("about 3 h 31 min left"; marked rough under 5%). A tap opens it.
- **Today:** minutes read against your daily goal, your streak, books finished, and the year:
  books finished against a yearly goal and whether you are on pace.
- **This week:** a bar a day with the daily goal as a dotted line. A tap opens **Reading stats**:
  Week (each day with the books read), Month (a bar a day) or Year (a bar a month), with the total,
  days read, the average, the best day and the most read books, and all-time totals; < and > (or
  swipes, or the page keys) step through the periods.
- **Recent books:** the next three, a tap opens one.
- **Highlight of the day:** a passage from `Public/MyClippings.txt` (the reading apps' and Highlight
  Review's file), the same all day; a tap opens Highlight Review.
- **Pinned apps:** up to four, with their icons.
- **The bar:** Shelf, Files, Apps, Settings (the system's pages) and More (the function list).

## Options

Set / Clear home screen (always first), the daily goal (15-90 min), the yearly goal (6-100 books),
pinned apps (up to four), and each section on or off. Back on the home screen opens the system's
function list; a long press of Back always goes to the bookshelf.

## How it stays quick

A home screen opens very often, so the first frame needs only small reads: the reader's book list
and totals, the settings, the day's highlight and the year's count (both worked out once a day).
The covers (about 0.7 s each on the reader) come after the first frame, the current book's first;
our apps' icons come from this package (`data/icons.txt`, about 10 ms each instead of about 230 ms
from the system). A frame or load over 400 ms leaves its parts' times in `perf.txt` in the app's
folder.

## Files

`src/main.lua` (the home screen, Options, the app list, on `tools/gamekit`), `src/stats.lua` (the
stats page), `bundle.py` (also writes `data/icons.txt` from every app's `icon.png`); tests
`python -I apps/inkhome/test_inkhome.py`.
