# Highlight Review (design)

A new app for the Xteink X4 Pro (480×800 e-ink, touch, XTOS Licorice). Agreed with the user
2026-11-29.

## Why
The reading apps (Instapaper, wallabag, Readwise, RSS, Hacker News, Wikipedia) append every
highlight and note to `Public/MyClippings.txt`. The user wants **not to forget what they read and
to remember the important ideas** (user). So the app brings highlights back on a spaced
schedule, asks the user to recall them, and shows them outside the app too: on the lock screen,
as the cover while reading, and in a Dynamic Desk widget.

## Goals
- A short daily review of highlights, scheduled so remembered ones come back less often and
  forgotten ones sooner.
- Active recall by default; plain rereading as a Settings choice (user: "A modu da dahil").
- Highlights outside the app: lock screen, cover, desk widget (user: all three).

## Non-goals
- Editing a highlight's text or note; sending anything to a service; statistics charts.
- Sources filters or tags in this first version.

## Anti-goals
- **Never write to, cut or rewrite MyClippings.txt** (it is the reading apps' archive).
- No network use at all (the app needs no Wi-Fi).
- A review that takes long every day: the default is a minute or two.

## Constraints
- API **2.33** (public folders 2.31 with the `folders` permission; lock screen; widgets 2.25;
  `ctx.input:edit` not needed). No `net` permission.
- Lua memory on the device is about 1 MB; callbacks have time budgets (on_draw 1500 ms; a lock-
  screen session 2000 ms in all, not extendable; heavy work in input callbacks with
  `ctx.budget:extend()`). MyClippings.txt grows without bound (it is append-only).
- The app's private storage holds at most 512 files.
- Built on `tools/gamekit` like the other apps; English UI text, like every app in the repo.

## Approaches considered
- **A new app (chosen by the user).** Its own index, review screen, both modes, lock screen,
  cover and widget, all shaped for highlights (cloze recall, the note as a prompt, grouping by
  source).
- Inside the Anki app: a "Highlights" deck from MyClippings.txt with Anki's scheduler. Rejected:
  front/back cards do not fit cloze recall or notes as prompts, the lock screen, cover and widget
  would have to grow into Anki, and the deck would need re-syncing as the file grows.
- A Review in each reading app: rejected, the highlights would stay scattered.

## Reading the clippings
- File: `Public/MyClippings.txt` as the six apps write it (English meta lines, LF line ends).
  A Kindle's own `My Clippings.txt` is **not** read in this version (my call: its places are page /
  location ranges, its meta lines are translated, and a long-time Kindle file holds thousands of
  entries; the user did not ask for it). Planned size: up to about 2000 highlights. Entries end
  with a line `==========`; each has a head line
  `Title (source)`, a meta line (`- Your Highlight at 42% | Added on ...`, `on a comment by X`,
  `on an AI answer`, or `- Your Note ...`), a blank line and the text.
- A note entry belongs to the highlight with the same head line and the same place (`at 42%`,
  the same comment author / "AI answer"), the nearest one before it; a later note for the same
  highlight replaces the earlier one (the apps append a new note entry when a note changes).
- **Incremental:** the app remembers how many bytes of each file it has read and reads only what
  was appended since; a file smaller than remembered (replaced or edited by hand) is read again
  from the start, keeping the schedule of highlights that are still there.
- A highlight's identity is its head line plus its text (a highlight removed and made again in an
  app appears twice in the archive and is one item here).

## The review
- **Home:** "Today: N highlights" (due ones, then new ones), **Start**, **All highlights**,
  **Settings**; with nothing to read yet, it explains where highlights come from (the six apps)
  and the file's path.
- **Daily set:** due items first (most overdue first), then new items, newest first, up to the
  daily count (Settings: 3, 5, 10, 20; default 5). A day is the local calendar day.
- **Recall first (default):**
  - A highlight with a note: like the others (words hidden), its note under the passage as a hint
    (user, 2026-11-29: the note as the only prompt did not help recall).
  - Without a note: the passage shows with **2–3 important words hidden** as blanks; a tap reveals
    them. (Which words: left to the builder; long words that are not common short words, spread
    over the passage, numbers welcome; a passage of fewer than 5 words is shown whole and asks
    "Do you remember where it comes from?")
  - After revealing: **Remembered** / **Forgot**.
- **Just reread (Settings):** the passage shows whole with title and note; buttons **Important**
  (comes back soon), **OK** (the normal next step), **Done** (never again).
- **Schedule:** a Leitner ladder of intervals 1, 3, 7, 21, 60, 180 days. Remembered / OK: one
  step up. Forgot: back to 1 day. Important: back to 1 day (it stays in front of the user).
  Done: retired, still listed in All highlights where it can be brought back.
- **All highlights:** grouped by source (the head line's title), newest first; a tap on one opens
  it with **Review now**, **Hide** (= Done) / **Bring back**.
- Header of each card: the title, the source and the "Added on" date; position "2 / 5".

```
┌────────────────────────────────┐
│ Back            2 / 5          │
│ Mustafa Kemal Atatürk          │
│ Wikipedia tr · 29 Nov 2026     │
│                                │
│ "Yabancılara tanınan ______    │
│  ayrıcalıklar kaldırıldı ve    │
│  onlara ait ______ araçları…"  │
│                                │
│   [ Tap to reveal ]            │
└────────────────────────────────┘
```

## Outside the app
- **Which highlights** (user, 2026-11-29: never an empty screen, so unreviewed ones may show):
  first highlights already reviewed at least once that are not in today's set, then new ones that
  are not in today's set, and only when nothing else is left those of today's set (so a passage
  is rarely seen whole just before its recall). Shown whole, with title and source; never an empty
  card while MyClippings.txt has any highlight.
- **Lock screen** (when the device locks while not reading): today's quote card: the passage
  (cut to fit), its title and source, and "N to review today". It changes every hour through a
  short list the main app prepares (by the rule above) and saves as a
  small file; the lock-screen script only reads that file and draws (2000 ms budget, no
  network). Settings: **Lock screen: on / off** (on calls `ctx.lockscreen:set_default()`, which
  shows the system confirmation; off `clear_default()`).
- **Cover** (drawn over the page when the device locks while reading): a quote card drawn into an
  offscreen layer and set with `ctx.lockscreen:set_wallpaper(layer)`; transparent areas show the
  page, so the card is an opaque box in the lower part of the screen. It can only change while the
  app runs: refreshed when the app opens and after a review. Settings: **Cover: on / off**
  (off: `clear_wallpaper()`).
- **Desk widget** "Highlight" (sizes 2×1 and 2×2): a timeline of the next 7 days, one quote a day
  (passage cut to fit the snapshot's 4096 bytes; up to 8 lines in 2×2), its title, and
  `expires_at` a day after the last entry ("open the app to update"). Tapping it opens the app on
  the review (`open = { page = "review" }`). Pushed when the app opens and after a review; skipped
  quietly where `ctx.widget` is nil.

## Settings
Mode (Recall first / Just reread), Daily count (3 / 5 / 10 / 20), Lock screen (on / off), Cover
(on / off).

## My calls (for the user to check)
- Daily count default 5; the ladder 1, 3, 7, 21, 60, 180 days; Important = back to 1 day.
- New highlights enter the daily set newest first, after the due ones.
- A Kindle `My Clippings.txt` is not read (see Reading the clippings).
- The daily set is fixed for the day once made (left to the builder how).

## Left to the builder
App id and file layout of the private index (within the 512-file and memory limits: e.g. the
schedule in one file and the texts in shards), the choice of cloze words, the hourly lock-screen
list's size, the card layouts, the widget layout files, the icon, tests, and the usual repo
chores (README, root README, store export, site catalog and screenshots, release notes).
