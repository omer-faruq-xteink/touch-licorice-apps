# Calculator 1.2.0 — design

2026-12-06. The user asked for these after looking at PaperGraphCalc (github.com/anderain/PaperGraphCalc,
MIT) and then said "build all of it as you see fit": the calls below are mine unless marked as the
user's. Our own code; nothing is copied from that repository.

## Why

The Calculator (apps/calculator, 1.1.0) already covers a TI-84's Graph, Table, Stats, Solve and
Matrix. Four gaps are worth closing for students and anyone checking a formula: calculus inside an
expression, graphs that are not y = f(x), curves given by an equation in x and y, and seeing more
than the last two results. A fifth, optional display "as on paper", helps check long expressions.

## Goals

1. **Calculus in expressions** (Sci): sum, product, integral and derivative.
2. **Graph types**: Function (as now), Polar, Parametric, Implicit.
3. **History screen**: the last 100 calculations, to reuse a result or edit an expression again.
4. **Display setting**: "one line" (as now, the default) or "on paper after =".

## Anti-goals (from the user's standing rules)

- Basic and Sci must stay exactly as they are and just as fast when nothing new is used: no new work
  in on_load beyond reading calc.txt, new code in lazily loaded modules, one frame per tap.
- No second way of typing (the "typing as on paper" option was left out on purpose: two editors to
  maintain for a feature few would switch on).

## Approaches considered

- Graph types: **A. one Type switch in Graph** (Function / Polar / Parametric / Implicit, one type on
  screen at a time, own slots and ranges, as on the TI-84) or B. each slot picks its own kind (mixed
  plots). **A chosen**: simpler screens; Trace and Calc only make sense per kind.
- Calculus syntax: PaperGraphCalc's `int(x, a, b, expr)` names the bound variable first. **Chosen:
  expression first, X always the bound variable** — `integ(f, a, b)`, `sum(f, a, b)`, `prod(f, a, b)`,
  `deriv(f, at)` — as the TI-84's fnInt / nDeriv read ("the integral of f from a to b"), one key fewer
  to type, and no variable to choose.
- Paper display: AST layout from the existing parser (fractions from ÷, powers raised, roots with a
  bar, Σ Π ∫ drawn with lines) rather than a separate template editor. Falls back to one line when it
  does not fit.

## Details

### Calculus (main.lua, fexpr.lua)
- Function tokens `sum`, `prod`, `integ`, `deriv`; key labels `sum(`, `prod(`, `integ(`, `d/dx(` (the
  reader's font is Latin-1: no Σ ∫ glyphs in labels).
- Inside the first argument, X is the bound variable; the other arguments are ordinary expressions
  (in a graph they may use the outer X: `integ(sin(X), 0, X)` draws the area function).
- `sum` / `prod`: bounds rounded to whole numbers (inward), at most 100000 terms, else "too many
  terms"; evaluated **exactly in decimal** when the inner expression is exact (sum(X, 1, 100) = 5050,
  prod(X, 1, 20) = 2432902008176640000). Decimal costs thousands of VM instructions a term (sum(1, 1,
  100000) takes about 28 s on the reader, 1/X about 13000 instructions a term): from the 16th term on, when the time
  so far projects past 20 s from the start of the calculation, the whole sum goes over to floats
  (fexpr, a few dozen instructions a term) and is marked "~". The clock is read every term.
- `integ`: adaptive Simpson in floats (fexpr) on 16 panels of uneven width (a first split whose five
  points happen to agree, as for abs(sin(X)) over 0..4π, is not taken as settled), depth-limited; a
  piece still unsettled at the depth whose values grow as fast as it narrows is a pole: "does not
  converge"; result marked "~". `deriv`: central differences from a wide step narrowing by 1.6 until
  they settle, then Ridders' table of Richardson extrapolations (the step is not scaled to |at|:
  d/dx(sin(X), 100) needs a narrow one, X² at 10^5 a wide one; the table picks).
- Time (added after review): every value in fexpr is a float (the reader's integers are 32-bit and
  would wrap past 2^31 − 1); fexpr has a deadline (F.deadline) checked every 32 steps of work, past
  which every value is nan and F.too_slow() is true. The calculator extends the host's budget before
  integ, d/dx and long sums and stops a calculation with "takes too long" by 24 s.
- X outside these functions in the main calculator: error "X only inside sum, prod, integ, d/dx".
- Keys: Sci's 2nd now cycles three pages; page 3 holds sum( prod( integ( d/dx( X and the keys an
  inner expression needs most ( ( ) , x² x^y sqrt pi e sin cos ln ), with 2nd at the same place.

### Graph types (graph.lua, new modes/implicit.lua for the contour)
- A Type row in Graph: Function / Polar / Parametric / Implicit. Each type keeps its own four slots
  (graph.txt grows; an old file still loads as Function).
- Variables: Function X; Polar r = f(T) (T is the angle; Deg/Rad as set); Parametric X(T), Y(T);
  Implicit Left = Right in X and Y (two fields, like Solve). The editor's variable key: X, T, or X and
  Y (Y takes n!'s place in that editor only).
- Window: the shared X/Y ranges, plus Tmin/Tmax/Tstep for Polar and Parametric (defaults 0..360 or
  0..2π by the angle unit, step 360/240; Parametric 0..2π style by unit).
- Drawing: Polar and Parametric sample T, break lines at gaps and jumps as Function does. Implicit:
  F = Left − Right on a grid of 4-px cells, marching squares with linear interpolation, a cell skipped
  when |F| at its centre is far larger than at its corners (a pole, not a curve).
- Trace: Function as now; Polar / Parametric step T (shows T, x, y, and r); Implicit: a tap shows the
  coordinates of the nearest curve point. Calc: Function as now; Polar / Parametric offer value at T
  and dy/dx; Implicit has no Calc. Table: Function as now, Polar / Parametric list T with r or x, y.
- Zoom Square matters for circles: keep it in all types.
- Time (added after review): a picture is worked out within 8 s of extended budget (fexpr's
  deadline), else "Too slow: stopped after 8 seconds"; the trace point, the shading and the Table's
  values are worked out in the input callback (M.prepare, called by main.lua after each input), so
  on_draw only draws. At start (on_load: 2000 ms, no extension) a picture gets 0.9 s, else it waits
  for a tap on the plot. graphrun.txt holds "1" while a picture has taken over 0.3 s and is cleared
  when it ends: found at start, the picture is not drawn again until the plot is tapped. Solve uses
  the same 8 s deadline.

### 3D surfaces (added 2026-12-06 after the user showed PaperGraphCalc's 3D screen on the X4)
- A fifth Graph type, 3D, drawn in its own module (modes/surface.lua, loaded only for 3D) with two
  forms per slot: z = f(X, Y) (editor keys X and Y, as Implicit) and a parametric surface
  x(U, V), y(U, V), z(U, V) (editor keys U and V: opts.x = 'uv'; fexpr reads const 'u' as the first
  value and 'v' as the second). Up to four slots, each on or off; a few surfaces on at once are
  allowed but slow down the picture.
- Wireframe, see-through (no hidden-line removal), as the pictures the user showed: a grid of
  N × N points (default 24, set in Window from 8 to 40) drawn as 2N polylines; undefined points
  break the lines. The dashed bounding box with x, y, z labels can be turned off (Box).
- View: orthographic projection with a turn about the vertical axis and a tilt; a drag on the plot
  turns it (one frame per drag, the reader's refresh), − / + zoom, Box toggles the box, Reset goes
  back to the starting view (turn 35°, tilt 25° or similar). The points are computed once per change
  of the formula or window; a turn only projects them again (cheap).
- Window for 3D: X, Y ranges for z = f(X, Y) (Z range Auto from the values by default, or set),
  U, V ranges for parametric surfaces, and the grid size.
- Every picture under 1024 draw commands; a 40 × 40 grid of four surfaces must be capped. The cap
  (560 polylines) is shared fairly from the actual pieces (poles and a set Z range break lines):
  a surface over its share is thinned (every second, third ... line), none is left out.
- The view is written to graph.txt when Graph is left (and when the app leaves), not on every turn.
- No Trace, Calc or Table for 3D.

### History (new modes/history.lua, opened from Modes and by a long press on the two lines)
- Keep 100 entries (was 20) with their tokens (a third tab-separated field; old lines without it
  still load, and their row can only give its result). Changed after review: the 100 are in
  history.txt, read when History opens (or the app leaves) and written then; calc.txt, written on
  every =, keeps only the last two (for the two lines above the display) and "hist=file", so an =
  writes about 110 bytes, less than 1.1.0. A calc.txt from 1.1 keeps its whole list until
  history.txt is first written.
- Newest first, a page of rows; Prev / Next; Back returns to the calculator as left.
- Tap a row: Use result (as tapping one of the two lines now) or Edit expression (its tokens back in
  the display, not evaluated). Clear history at the bottom, asked once more before it clears.

### Display "on paper after =" (new modes/paper.lua, loaded only when the setting is on)
- Setting in the Modes list ("Display: one line" / "Display: on paper"), kept in calc.txt.
- After =, the expression above the result is laid out as on paper: a ÷ b as a stacked fraction,
  powers and ² ³ raised, sqrt / ³sqrt / root(x, n) with a bar, abs as |x|, sum / prod / integ / d/dx
  drawn with lines and small limits. Too wide or too tall for its area: one line, as now.
- History rows use it too when on, in the small font, falling back to one line.
- While typing nothing changes.

## Builder's calls

Exact pixel layout of the new screens, the page-3 key order beyond what is listed, the Simpson depth
and the derivative's step, and how graph.lua is split.

## Done means

Every new part has tests that failed first (test_calculator.py, test_modes.py, new test files as
needed); all existing tests pass; lint clean; Studio preview check of the new screens; README,
release notes (v0.30.0 summary + RELEASE_NOTES.md), manifest 1.2.0; package staged.
