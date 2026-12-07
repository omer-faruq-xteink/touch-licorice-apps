# Reading Home — a home screen app — design

2026-12-07. API 2.34 lets an app declare `"home": true` and be set as the system home page: it
opens at boot, after the lock screen, on the way back from every system page, the reader and other
apps. The user wants a home screen built around reading, with everything proposed except weather.
Docs: section 25 "Serving as the home screen (2.34)", section 22 (ctx.reader), section 34 (ctx.apps).

## Why
The page seen most often on the reader becomes useful: back to the book in one tap, how reading is
going today, a quote you saved, and the apps you use, without the bookshelf's lists.

## The screen (portrait 480 × 800), top to bottom
1. **Header:** date and time, battery.
2. **Continue reading:** the current book (`ctx.reader:current()`): cover (`cover(id)`, the
   shelf's cached one, else the EPUB's at 160 px), title, author, a progress bar with the percent,
   page n / total when known. A tap opens it (`ctx.system:open("book", { id })`). No book yet: "Open
   a book from the shelf" with a Shelf button.
3. **Today:** minutes read today against a daily goal (dots or a bar), the streak, books finished
   (`summary()`).
4. **Recent books:** up to 4 small covers of `books()` after the current one; a tap opens one.
5. **Highlight of the day:** one passage from `Public/MyClippings.txt` (permission `folders`),
   the same all day, with its title; nothing shown when the file is missing or empty.
6. **Pinned apps:** up to 4 apps with their icons (`ctx.apps:icon`) and names; a tap opens one
   (`ctx.system:open("app", { id })`, permission `apps`).
7. **Bottom bar:** Shelf, Files, Apps, Settings (the system pages), ☰ (the function list, `menu`).
8. **This app's own button** (fixed, top right, required by the host): "Set as home screen" when
   it is not, else the app's settings gear, whose page has "Clear home screen" first.

## Settings (its own page)
Set / Clear home screen (first, always there), Daily goal (15 / 30 / 45 / 60 / 90 min), Pinned apps
(pick up to 4 from `ctx.apps:list()`), sections on / off (Today, Recent books, Highlight, Apps).

## Rules from the host
- The session ends whenever it leaves, so it opens very often: `on_load` reads only small files;
  the last frame's data (book, stats, the day's highlight, pinned apps) is kept in a small file and
  drawn at once, then refreshed. Images: at most 8 and 512 KB a session (covers and icons); a
  missing cover or icon is drawn as a frame with the title's / name's first letter.
- Two crashes before the first frame make the host switch the home page back: every section is
  guarded, one failing section is left out, never the frame.
- Back on the home screen returns false (the host opens the function list); long Back always goes
  to the bookshelf.

## Approaches
1. **One new app (`inkhome`, "Reading Home", api 2.34, permissions reader, apps, folders, `home`).**
   Chosen.
2. A home mode inside an existing app (TBR Planner or Highlight Review): mixes two jobs, and its
   size slows every return to the home page. Not chosen.

## Tests
Harness with fake ctx.reader (current, books, summary, cover), ctx.apps (list, icon), ctx.system
(is_home, set_home, clear_home, open, can_open), Public folder: each section drawn, taps open the
right targets, set / clear, no book / no clippings / no apps, a failing section left out, the saved
frame used at start, image count ≤ 8, draw commands, the Lua 5.5 compile.

## Left to the builder
Exact layout and sizes, texts, the highlight's pick (by day), the icon.
