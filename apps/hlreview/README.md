# Highlight Review — XTOS Licorice mini app (API 2.33)

Remember what you read. The highlights and notes you make in Instapaper, wallabag, Readwise, RSS,
Hacker News and Wikipedia are collected in `Public/MyClippings.txt` on the card; Highlight Review
brings them back a few a day, on a spaced schedule: the ones you remember come back less and less
often, the ones you forget sooner. No network, no account.

- **Today**: the highlights due today first, then new ones (newest first), up to the daily count
  (Settings: 3, 5, 10 or 20; 5 at first). The day's set stays as it is once made; highlights made
  later that day top it up.
- **Recall first** (the default): a few important words of the passage are hidden; think of them,
  then **Tap to reveal** and say **Remembered** or **Forgot**. A highlight
  with a note shows its note under the passage, as a hint. A passage of a few words asks where it comes from.
- **Just reread** (Settings): the passage shows whole, with **Important** (it comes back soon),
  **OK** and **Done** (it does not come back).
- **The schedule**: Remembered or OK moves a highlight on to 1, 3, 7, 21, 60, then 180 days;
  Forgot or Important brings it back the next day.
- **All highlights**: grouped by article, newest first; open one to **Review now** or **Hide** it
  (Bring back undoes it).
- **Outside the app** it shows highlights you have already reviewed first (so today's recall is not
  given away), then new ones:
  - **Lock screen** (Settings): when the reader locks while you are not reading, a quote, its
    article, and how many are due today; it changes every hour.
  - **Cover** (Settings): when the reader locks while you are reading, a quote card over the lower
    part of the page; it changes each time the app is opened or a review is done.
  - **Desk widget** "Highlight" (2×1 or 2×2, on the Dynamic Desk): one quote a day for the coming
    week; a tap on it opens the review. Open the app now and then so it has the next week.
- MyClippings.txt is only read, never changed; each start reads only what was added since. A
  Kindle's own `My Clippings.txt` is not read.

Files: `src/clip.lua` (reading the file, the index, the schedule, the hidden words), `src/main.lua`
(on `tools/gamekit`), `src/lock/lock.lua` (the lock screen), `quote_2x1.json` and `quote_2x2.json`
(the widget's layouts), `bundle.py`; tests `python -I apps/hlreview/test_clip.py` and
`python -I apps/hlreview/test_hlreview.py`.
