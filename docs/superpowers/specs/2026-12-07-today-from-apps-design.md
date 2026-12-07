# Today from your apps (Reading Home) — design

2026-12-07. Reading Home shows what our other apps have for today: Anki cards due, today's tasks,
the next calendar event, highlights to review. Each line opens its app. The user asked for it to
be quick ("if it runs fast, let's do it") and asked whether it stays right without opening the
apps.

## How it stays right without opening the apps
An app's script runs only while it is open (or its lock screen runs), so each app writes a small
**schedule** ahead of time, not a single number, and Reading Home works out today from the date:
Anki the cards due on each of the next 30 days, Tasks the dated items, Calendar the events of the
next 14 days, Highlight Review the highlights due each day. Counts and dates move on by themselves;
only new things (a card added, a task synced from Todoist, an event changed) need the app opened
once, or for Calendar and Tasks their lock screen's sync.

## Files
`Public/Reading Home/<app>.txt` on the card (permission `folders`, api ≥ 2.31), plain text:
```
app	Anki
updated	2026-12-07
due	2026-12-07	12        (cards due by that day; overdue ones count on the first day)
new	15                   (Anki: new cards a day)
task	2026-12-08	Call the bank      (Tasks: dated items; "task	-	text" undated, counted only)
event	2026-12-08 14:00	Team meeting  (Calendar: "all-day" for the time)
```
At most about 60 lines (a few KB).

## When each app writes (never in on_leave: 1 s there, not extendable)
- **Highlight Review:** after the day's set is made and after each review (it has the schedule in memory).
- **Tasks:** whenever the lists are saved (it already writes lists.txt and the lock file then), and after a service sync.
- **Calendar:** after a sync and after an event is added or changed (it has the events parsed then).
- **Anki:** when the deck list is shown (it reads the progress files there already, with extended time) and after a study session.

## Reading Home
A section **Today from your apps** under Today: one line an app with something today ("Anki: 12
cards due", "Tasks: 3 for today, 1 late — Call the bank", "Calendar: 14:00 Team meeting", "Highlight
Review: 5 to review"); a tap opens that app. Read in the timer after the first frame (with the
pictures), so the first frame costs nothing; an app with nothing today or no file is left out.
On / off in Options.

## Approaches
1. **Each app writes a schedule file to Public; Reading Home reads them** (chosen).
2. Reading Home reads the apps' own files: not possible, an app cannot read another app's files.
3. Home-screen widgets (section 33): drawn by the system on Dynamic Desk only, not in an app.

## Order
1. Reading Home's section + Highlight Review + Tasks (their data is at hand).
2. Calendar + Anki.
Each app's version goes up; Tasks and Calendar go to api 2.39 with `folders` (no back-compat).

## Tests
Each app: the file written at the right moments with the right lines (and not in on_leave).
Reading Home: the lines worked out for today from the schedules (a past "due" day counts, a future
one does not; a dated task late / today), taps open the apps, nothing read before the first frame.
