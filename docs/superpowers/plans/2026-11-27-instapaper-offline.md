# Instapaper offline articles Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (inline, this session). Steps use checkbox (`- [ ]`) syntax.

**Goal:** Keep chosen Instapaper articles on the card and read them from an "Offline articles" list without Wi-Fi.

**Architecture:** All in `apps/instapaper/src/main.lua`. A small offline store (index file + one IPA2 file per article) separate from the recently-opened cache; a queue file for Archive/Star that failed for want of network; a generic choice box over the menu / folders for long-press options and download progress. The Offline list reuses the `list` screen with `list.kind = 'offline'`.

**Tech Stack:** Lua 5.4/5.5 app, lupa harness (`test_instapaper.py`).

**Spec:** `docs/superpowers/specs/2026-11-27-instapaper-offline-design.md`

## Global Constraints
- Menu label `Offline articles (N)`; options `Download newest 5` / `10` / `20`, `Delete read (n)`, `Delete all (n)`; preview buttons `Offline` / `Remove offline`.
- At most 200 kept articles (`OFF_MAX = 200`); read = progress >= 0.95.
- Kept files never touched by `cache_touch` / `cache_clear`; archived article loses its kept copy.
- Settings row renamed `Recently opened copies (the latest 100 stay)`.
- Files per account prefix `cpre()`: `offline.txt` (JSON array, newest first), `o<id>.txt` (art_encode), `actions.txt` (`archive <id>` / `star <id>` lines).

## Review Focus
- Offline (network error) Archive from the Offline list: copy removed, queued, sent at next start; an HTTP error (401) is not queued.
- Download newest N while some are kept already: only the missing ones are fetched; stops at 402 with a message.
- Stop during a download: no further `/parse` requests after the current one.
- Opening a kept article with Wi-Fi off uses the kept file, no request; progress updates the index.
- Reaching 200: Offline button and downloads refuse with a note.

---

### Task 1: Offline store, queue and Offline list
**Files:** Modify `apps/instapaper/src/main.lua`; Test `apps/instapaper/test_instapaper.py` (new block before the AI tests).

**Produces:** `off_items() -> {item}`, `off_has(id) -> bool`, `off_save(item, a)`, `off_remove(id)`, `off_delete(read_only) -> n`, `off_progress(id, p)`, `queue_action(act, id)`, `send_actions()`, `open_offline()`.

- [ ] Test: preview of Story 1 shows `Offline`; tap → `/parse` request, `o1001.txt` and `offline.txt` written, button becomes `Remove offline`, menu shows `Offline articles (1)`.
- [ ] Test: Offline list opens with no request; tap row opens the article from `o1001.txt` with no request; going to the last page and Back sets progress 1 in `offline.txt`.
- [ ] Test: Archive from the Offline preview with the network failing (fake returns error) → `o1001.txt` gone, `actions.txt` has `archive 1001`; restart → POST `/bookmarks/1001/move`, `actions.txt` empty. With 401 → not queued.
- [ ] Run, watch fail; implement; run, pass.

### Task 2: Long-press options and Download newest N
**Files:** same.

- [ ] Test: long-press Unread → box with `Download newest 5`; tap → list asked with `limit=5`, `/parse` for the missing ones only, box shows `5 / 5`-style progress and `Close` at the end; `Offline articles (5)`.
- [ ] Test: a `/parse` answering 402 stops the download with the count and the error.
- [ ] Test: Stop after the first article → no more `/parse`.
- [ ] Test: long-press `Offline articles` → `Delete read (1)` / `Delete all (n)`; first tap asks again, second deletes.
- [ ] Test: long-press a folder row in Folders → download box for that folder (`folder_id=77`).
- [ ] Run, fail, implement, pass.

### Task 3: Settings rename, README, version
- [ ] Rename the Settings row; update existing tests that tap `MENU(4)` for Settings (now `MENU(5)`).
- [ ] README "Using it" offline paragraph; manifest 1.5.0; RELEASE_NOTES / release folder per routine.
- [ ] `python -I apps/instapaper/test_instapaper.py` → `instapaper29 tests passed`.
