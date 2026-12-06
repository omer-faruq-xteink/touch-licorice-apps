# Last Seen — XTOS Licorice mini app

Floor-plan murder mysteries. The board is the plan of a house: rooms inside thick borders,
furniture on some cells. From the clues, place every suspect (A, B, ...) and the victim (V), one
person in each row and each column, and find the culprit: the one suspect alone in a room with
the victim. Every case has one answer, reached by reasoning: no guessing.

## Playing

- **The rules**: exactly one person in each row and each column; nobody stands on a table,
  bookshelf, piano, plant or wine rack, while chairs, sofas, beds, rugs and bare floor can hold a
  person (**Menu → Furniture** shows which drawing is which). North is up: *north of* someone
  means in a row above, at any distance (one person a row and column, so never in the same line);
  *next to* means beside, not diagonal, unless the clue says *diagonally*.
- **Placing**: choose a person (or the cross) in the row under the clues, then tap a cell. A
  person goes there (and leaves the cell they were on); a tap on the same cell takes them off. With
  the cross chosen, a tap puts a cross on a cell (or takes it away) for a place ruled out. Two
  people in one row or column, or someone on blocking furniture, are ringed and the line under the
  title says why (a help, not a hint).
- **The clues** are under the board, numbered. Tap a clue to cross it out once you have used it
  (tap again to bring it back). A hard case has more clues than fit: the last line turns the page
  (so do the side buttons).
- **Accuse** when everyone is placed: right, and the case is closed (*Case closed: Ada was alone
  with the victim in the Study*); wrong, and you hear how many people are in the wrong place, not
  which. **Undo** takes back a move. **Menu** shows the cast with their roles, picks a level, goes
  to the previous or next case, starts over, shows the rules or the furniture, and shows the answer
  (it asks first, and that case does not count as solved).
- Your place, the progress of the last 40 cases you played (people, crosses, crossed-out clues)
  and the cases you solved are kept between runs. A short Back press closes a box, or offers to
  exit on the board.

## Cases

| level | board | people | rooms | cases | clues | clue kinds |
|---|---|---|---|---|---|---|
| Easy | 5 x 5 | 4 suspects + victim | 3-4 | 200 | 4 to 8 | in / not in a room, on a seat, next to an object, top / bottom row, left / right column |
| Medium | 6 x 6 | 5 + victim | 4-5 | 200 | 5 to 11 | also in a row / column with an object, north / south / west / east of someone, in the same room as someone |
| Hard | 7 x 7 | 6 + victim | 5-6 | 200 | 6 to 13 | also nobody diagonally next to someone; every case needs reasoning about two or three people at once (below) |

Six houses (`src/themes.lua`): Ashby Manor, Gull Rock Light, Pinecrest Lodge, The Alder Theatre,
The Corvin Museum and the riverboat Marigold, each with eight rooms, a cast of twelve (two for each
letter A to F, with a role) and three victims, and some clue wordings of its own.

The cases are made by `make_bank.py` (our own code, houses and people; no third-party puzzles):
rooms are grown as random connected regions (each with two cells side by side for its name),
furniture is put in, a secret placement is drawn (one person a row and column, nobody on blocking
furniture, exactly one suspect in the victim's room), then true clues are added at random until a
solver doing the player's reasoning places everyone, and each clue is dropped that is not needed.
The reasoning:

- clues about one person keep the cells they allow; blocking furniture is never possible
- a person whose cells all lie in one row (or column) takes it: nobody else there; a row (or
  column) only one person can still be in is theirs
- clues about two people keep the cells that still have a partner: *north of* needs a row above
  one the other can still have; *same room* a cell of the other in that room (not in the same row
  or column); *nobody diagonally next to* rules out a cell when someone's every cell is diagonally
  next to it
- Medium and Hard: two people whose cells lie in the same two rows (or columns) take them; Hard
  also three in three

When that places everyone, the answer is the only one (`make_bank.py` checks it by brute force as
well). About three minutes for all three banks, most of it Hard.

  python -I apps/lastseen/make_bank.py [COUNT]    # default 200 a level

A case is one line of a bank (`data/easy.txt`, `medium.txt`, `hard.txt`), all lines of a bank the
same length so the app seeks straight to case N; `make_bank.py`'s docstring has the format.
`src/case.lua` reads a line and words its clues from the house's templates.

## Files

`src/main.lua` (on `tools/gamekit`), `src/case.lua`, `src/themes.lua`, `bundle.py` (builds
`index.lua`), `make_bank.py`, `data/` (the banks), `test_make_bank.py` (`python -I
apps/lastseen/test_make_bank.py`: every case sound and placed by reasoning, a sample unique by
brute force with no clue to spare, every clue worded) and `test_lastseen.py` (`python -I
apps/lastseen/test_lastseen.py`: the app played by taps, saving, Back, the draw-command limit and
no text past the screen with wider fonts).
