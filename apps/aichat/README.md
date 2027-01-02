# AI Chat — XTOS Licorice mini app (API 2.39)

Chat with an AI on the reader, with your own key. Questions go straight to the service you choose
(no Worker in between): Claude, OpenAI, Gemini, OpenRouter, Groq, Mistral, DeepSeek, AI API (aiapi.network), Ollama on
your network, or any OpenAI-compatible server. Wi-Fi is needed.

## Setting it up

Settings > **AI service**: the service, your key, a model (each service has one to start with) and
the language for the answers; **Connection** tests it. A long key need not be typed: put `ai.txt`
in `AppFiles/aichat/` on the card with lines such as

```
service=claude
key=sk-ant-...
model=claude-opus-5-5
```

The app takes it in when it opens and deletes the file. My buttons adds questions of your own.

## Chats

- **New chat** opens the keyboard for your question (up to 512 characters). The answer comes in
  pages (Prev / Next, or swipe); **More** gives Ask more, your buttons and Start over. Web search:
  on / off for the services that have one.
- Each chat is saved when an answer comes, named by its first question, newest first in the list.
  **Edit** on a chat renames or deletes it.
- **Limits** (it never stops; the oldest goes): the newest **50 chats** are kept, a new one deletes
  the oldest; a chat keeps its last **100 messages**, its oldest dropped as it goes on. Each
  question sends the conversation so far, its oldest exchanges left out when it would not fit in one
  request. Settings > **Clear all chats** deletes them all (it asks first).
- Chats are plain text files, `AppFiles/aichat/chat-<n>.txt`, readable on a computer.

## From a book (firmware with API 2.39)

In the reader (EPUB or TXT), long-press a word or select a passage, or open one from the excerpts
list, and tap **Ask AI**. AI Chat opens a new chat about it: the book's title and language and the
passage (or the word with the dictionary's definition and its sentence) go along, and the AI is
asked not to give away later events. Ready questions: Explain, Summarize, Translate, Who or what?,
Background for a passage; Explain, Translate, Examples, Origin for a word; then your own. Back
returns to the same page of the book. To hide the button, turn AI Chat's actions off in the
reader's settings (the app cannot do it).

## Files

`src/main.lua` (the list, Settings, Help, the reader's Ask AI, on `tools/gamekit`), `src/chats.lua`
(the chat files, the index, the limits); the AI requests and screens are the reading apps'
(`tools/gamekit/ai.lua`, `aiui.lua`). `bundle.py`; tests `python -I apps/aichat/test_aichat.py`.
