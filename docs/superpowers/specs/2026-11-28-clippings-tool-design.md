# Highlights and notes: a web tool (design)

Approved by the user 2026-11-28 (short design, from the sketch in the conversation).

## Why
Read the highlights and notes the reading apps append to `Public/MyClippings.txt` on a computer,
and take them elsewhere (Excel, Markdown notes, a CSV for another tool).

## What
- A tools page `site/tools/clippings/` ("Highlights and notes"), all in the browser, nothing
  uploaded. Open the file by drop / choose, or **Open from the card** (Chrome / Edge, the reader in
  USB mode: reads `Public/MyClippings.txt` from the card's root). A Kindle's `My Clippings.txt`
  opens too (same layout).
- The list: by article or book (title, site / author), newest first; under each highlight its
  note (paired by title and place, Kindle's way); place and date; search; a title filter; a note
  edited several times shows its latest text (a switch shows every version); the same highlight
  twice is shown once.
- Selecting: a box per highlight and per article; Select all / none.
- Export the selected (or all shown): **Markdown**, **CSV** (UTF-8 with BOM, opens in Excel),
  **Excel .xlsx** (written by the page, no library), **JSON**, **Text** (the Kindle layout again);
  and **Copy** for the text formats.

## Left to the builder
The parser's tolerance (Kindle variants, CRLF, BOM), the page layout, the xlsx details.
