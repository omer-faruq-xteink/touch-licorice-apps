# Reader actions for Highlight Review, Anki and Notebook — design

2026-12-07. API 2.39 lets an app put buttons into the system reader (EPUB/TXT): on the word
lookup panel (`word`) and on excerpts (`text`: a new selection, or one opened from the reader's
excerpts list). A tap stores a record in the app's inbox (`ctx.inbox`), and with `open: true` also
opens the app; Back then returns to the same page. Docs: `docs/xtapp-api/en/36-Reader-Actions-and-Inbox-2-39.md`.
The user's reader runs firmware 26120701 = API 2.41.

## Why
Use what you read without leaving the book: keep highlights where our reading apps already keep
theirs, turn new words into cards, and write about a passage. Dictionary is left out: the reader's
own lookup already does what it would.

## Buttons
| App | Button | On | open | Does |
|---|---|---|---|---|
| Highlight Review | Export highlight | text | no | appends the excerpt to `Public/MyClippings.txt` (book title as source), so it joins the review and can be copied off the card |
| Anki | Add to Anki | word | no | a card in **My cards**: front the headword (or the word), back the definition and the sentence from the book, with the book title |
| Notebook | Save to notebook | text | no | adds the excerpt to the book's note |
| Notebook | Note on this | text | yes | adds the excerpt, opens the book's note with the keyboard on a new block under it; Back returns to the book |

## Rules
- Records are handled the next time the app runs: `list`, store, then `ack` (records not acked
  come back). Highlight Review's lock screen also exports (its session can read but not `ack`): it
  keeps the last exported `seq` in its storage and the app acks up to it, so nothing is written twice.
- Repeats are skipped: Highlight Review by book + text already exported; Anki when My cards already
  has the word; Notebook by book + text already in that note.
- MyClippings entry in our usual Kindle layout: `<book title>`, `- Your Highlight in the book | Added on <date>`,
  blank line, text, `==========`. Highlight Review's parser must accept it (`in the book` as the place).
  The file stays append-only.
- Notebook: one note per book, titled with the book title, in the folder **From books**. An excerpt
  is a block starting with `> ` and ending with the date; longer than a block (512) it is split at
  spaces like "writing on".
- Anki: when the dictionary found nothing, the back is the sentence only; truncated text is kept as is.
- A short confirmation the next time the app opens ("2 highlights exported", "3 cards added").
- **Showing or hiding the buttons:** the apps cannot do this. The reader's settings have an on/off
  per app (the API offers no switch and no way to open that page). Each app's Settings / help gets
  a line saying where to turn them off.

## Changes
- Manifests: `"api": "2.39"` plus `reader_actions` (Highlight Review already 2.33 with folders;
  Anki and Notebook from 2.0). No back-compat for older firmware (agreed). Versions: Highlight
  Review 1.1.0, Anki 1.2.0, Notebook 1.1.0; `tools/store_export.py` STORE_API, READMEs, release notes.
- Tests in each app's lupa harness with a fake `ctx.inbox` / `ctx.launch`: handled once, acked,
  repeats skipped, lock export without ack, parser reads the new entry, long excerpt split.

## Left to the builder
Exact texts, the date format (as the clippings writer uses), how the confirmation shows, where in
Notebook the cursor lands.
