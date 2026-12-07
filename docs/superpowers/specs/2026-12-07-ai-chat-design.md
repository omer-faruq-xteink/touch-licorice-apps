# AI Chat — design

2026-12-07. A new app: chat with an AI on the reader, and ask about what you read straight from a
book. The user's idea (from the API 2.39 reader actions review).

## Why
Ask questions on the reader without a phone, and ask about a word or a passage of a book without
leaving it. Our reading apps already ask AI about articles; this makes it an app of its own that
works with any book.

## Decided with the user
- **No Worker:** requests go straight to the AI service with the user's own key (as the readers do).
- **A list of chats:** each conversation saved on its own, reopened from the list.
- **A limit, stated in the help**, and **Clear all**.
- From the reader: a button opens the app on the selection; Back returns to the same page.

## The app (app_id `aichat`, name "AI Chat", 1.0.0, api 2.39, permission net)
- **Chats** (the start screen): newest first, each with its title and date; **New chat**,
  **Settings**, paging. A tap opens a chat; a long press offers Rename and Delete. **Clear all**
  (Settings, asks first) deletes every chat.
- **Limit (never stops, the oldest goes):** the newest 50 chats are kept; starting the 51st
  deletes the oldest chat. A chat keeps its last 100 messages; past that its oldest messages are
  dropped and the conversation goes on. The help and the README say so.
- **A chat:** the conversation paged like the readers' AI answers; **Ask** opens the docked
  keyboard (512 characters, as the readers); ready questions on an empty chat. A new chat is titled
  with the first question (shortened).
- **From the reader** (`reader_actions`, both `open: true`): **Ask AI** on the word panel and on
  excerpts. A new chat titled with the book, the passage (or the word with its definition and
  sentence) and the book's title and language in the system prompt; ready questions first
  (passage: Explain, Summarize, Translate, Who / what is this; word: Explain, Translate, Examples),
  then your own. Back from that chat returns to the book.
- **Settings:** the same AI page as the readers (service, address, key, model, answer language,
  extra JSON, test), `ai.txt` in the app's folder taken in and deleted; text size; Clear all; help.

## Memory and limits (heap about 1.7 MB on 26120701)
- One chat in memory at a time; only its laid-out visible pages kept.
- A request carries the system prompt and the newest messages up to about 24 KB (the request body
  is at most 64 KB); older ones stay in the chat file but are not sent.
- Chats are plain text files in the app's folder (`AppFiles/aichat/`), readable on a computer;
  an index file keeps titles and dates.

## Approaches
1. **Reuse `ai.lua` (requests, services, settings logic) and the readers' AI screens (`aiui.lua`)
   through an adapter** where the "article" is the book passage, or nothing for a free chat.
   Least new code, same look and behaviour as the readers. *Chosen.*
2. A new, lighter chat UI over `ai.lua` only: freer layout, but a second copy of the settings and
   chat screens to keep in step. Not chosen.

`ai.lua` gets a system prompt for a free chat and one for a book passage / word (the article one
stays as it is for the readers).

## Tests
Harness with fake `ctx.net`, `ctx.inbox`, `ctx.launch`, `ctx.files`: a free chat asked and answered,
saved and reopened; the 51st chat dropping the oldest; Clear all; Ask AI from a passage and a word
(system prompt has the book and the selection; Back quits to the book); the request size cap; the
draw-command count; Lua 5.5 compile.

## Left to the builder
Exact texts and ready questions, the layout, file names, the icon.
