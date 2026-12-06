# Last Seen — design

2026-12-06. A floor-plan murder-mystery logic puzzle for the X4 Pro, our own game in the genre the
user asked about (Murdoku by Manuel Garand). The user approved the mockup (rooms with thick
borders, furniture symbols, a person picker A–E plus ×, Undo / Accuse / Menu, clues under the
board that cross out on a tap) and asked for it in today's release (v0.30.0). Name, settings,
characters, floor plans and clues are ours; nothing from Murdoku's books or site is used. The name
"Last Seen" is my call (the user can rename).

## Rules shown to the player
- The board is the floor plan of one house on an N × N grid, split into rooms (thick borders),
  with furniture on some cells.
- Place every suspect and the victim: exactly one person in each row and each column.
- Nobody stands on a table, bookshelf, piano, wine rack, plant or other blocking furniture; chairs,
  sofas, beds, rugs and empty floor can hold a person.
- The clues say where people were. The culprit is the one suspect alone in a room with the victim.
- Accuse when everyone is placed: the app checks the board and names the culprit.

## Levels and cases (made offline, like Case Files)
- Easy 5 × 5 (4 suspects + victim, 3–4 rooms), Medium 6 × 6 (5 + victim, 4–5 rooms), Hard 7 × 7
  (6 + victim, 5–6 rooms). 200 cases a level (game-variation preference: endless feel; next case
  differs in house, cast and clues).
- `make_bank.py`: draws rooms (random connected regions), furniture, a secret placement (one per
  row and column, nobody on blocking furniture) in which exactly one suspect shares the victim's
  room, then adds true clues until a solver doing the player's reasoning places everyone, and
  drops clues that are not needed. A case is kept only when the answer is unique.
- Clue kinds (more and subtler kinds at higher levels): in room R / not in room R; on a chair (or
  sofa, bed, rug); next to (orthogonally) a plant / bookshelf …; in the same row or column as an
  object; in the top / bottom row, the left / right column; directly north / south / east / west of
  another person (any distance in the same column / row); in the same room as another person; not
  next to anyone. The victim gets clues too.
- Settings (houses with their room names and casts): six themes, e.g. Ashby Manor, a lighthouse,
  a ski lodge, a theatre, a museum after hours, a riverboat; first names and a short role each.

## Screen (portrait 480 × 800, as the mockup)
- Title, level and "find who was alone with the victim"; the board (cell 60–80 px depending on N)
  with room names, furniture drawn with lines (no glyphs beyond Latin-1), people as letters in
  circles, the victim as a filled circle with V; × marks for ruled-out cells.
- Clues under the board, numbered; a tap crosses one out (again to bring it back); more clues than
  fit: a line turns the page.
- Bottom row: the people A… and × (the chosen one bold), then Undo, Accuse, Menu.
- Tap a cell with a person chosen: place them there (moves them if placed elsewhere); tap again:
  remove. With × chosen: toggle a cross. Two people in one row/column or on blocking furniture are
  drawn ringed (a help, not a hint).
- Accuse: all placed → right: "Case closed: Ada was alone with the victim in the Study" and the
  case counts as solved; wrong: "Not yet: N people are in the wrong place" (no positions given).
- Menu: level, next / previous case, start over, rules, show the answer (asks first).
- Progress per case and the solved count are kept (ctx.state / a small file); Back on the board
  asks the host to leave (outermost screen returns false on Back up, as all our apps).

## Builder's calls
Exact sizes, the six themes' texts, furniture drawings, generator tuning, the solver's rule set
(must not need guessing), file names inside the app.

## Done means
make_bank.py with its solver and tests; the app with tests in the gamekit harness (placing,
crossing, undo, accuse right/wrong, paging clues, saving, Back, draw commands < 1024, Studio-wider
fonts measured); README (and root README entry, NOTICE if needed), icon via tools/make_icons.py,
manifest 1.0.0 (api as our other games), release notes bullet in v0.30.0, package staged.
