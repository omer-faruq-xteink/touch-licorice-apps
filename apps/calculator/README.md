# Calculator — XTOS Licorice mini app (API 2.9)

A calculator with thumb-sized keys and the tools of a graphing calculator. The **Mode** button
(top right, named after the mode you are in) lists Basic, Sci, History, the other modes and the
display setting.

## Basic and Sci

- **Basic**: digits, + − × ÷, %, ±, Del, C. **Sci** adds sin cos
  tan and their inverses (in degrees or radians: Deg / Rad), ln and log, sqrt, x², x^y, n!, 1/x,
  pi, e, brackets and Ans.
- **2nd** swaps Sci's keys for a second page: 10^x, e^x, x³, ³sqrt, root(x, n), abs, int (rounds
  down), round(x, places), mod, nPr, nCr, gcd(a, b), lcm(a, b), rand, EE (×10^n), **Sto** (puts
  the result in a variable A–F), **Var** (puts a variable in the expression) and **Frac** (shows
  the result as a fraction: 0.75 = 3/4; tap again for the decimal). The comma separates a
  function's values.
- **2nd** again gives a third page, for calculus: **sum(**, **prod(**, **integ(**, **d/dx(** and
  **X**, with the keys an inner expression needs most (brackets, comma, x², x^y, sqrt, pi, e, sin,
  cos, ln, abs, Deg, Ans); 2nd once more goes back to the first page. The expression comes first
  and X is the variable inside it: sum(X², 1, 10) = 385, prod(X, 1, 20) = 20!, integ(sin(X), 0,
  pi) = 2, d/dx(X³, 2) = 12. Sums and products run over whole X (the bounds rounded inward, at
  most 100000 terms) and are exact in decimal, so sum(1/X, 1, 3) is 11/6 to 22 digits; a sum
  whose first terms show that the rest would take longer than about 20 seconds in decimal (on the
  reader even sum(1, 1, 100000) would take half a minute, and 1/X twenty times as long) is worked out
  in floats instead, in a second or two, and marked "~". integ (adaptive Simpson on 16 panels of uneven width, so a periodic function such as
  abs(sin(X)) is not misjudged) and d/dx (central differences with Ridders' extrapolation) work in
  floats and are marked "~". A calculation that cannot end within about 24 seconds stops with
  "takes too long". They nest, and the bounds of an inner one may use the outer X:
  sum(sum(X, 1, X), 1, 4) = 20. X anywhere else on the calculator is an error.
- Type the expression as on paper: the usual precedence (powers, then × ÷ mod nPr nCr, then + −),
  brackets left open close at the end, "2 pi" and "3(4)" multiply. After = an operator goes on
  from the result.
- **Exact decimal arithmetic** (22 digits, shown to 16): 0.1 + 0.2 − 0.3 is 0 and 1 ÷ 3 × 3 is 1, as
  on a desk calculator. Square, cube and n-th roots are refined in decimal as well. Functions like
  sin or ln go through the reader's floating-point numbers; their result is shown to the digits
  those carry (measured at start) and marked "~".
- The last two results stay above the display (tap one to use its value; hold one to open
  History); the mode, Deg / Rad, Ans, the variables, the display setting and the last 100
  calculations are kept between visits.
- Back on the calculator asks whether to leave; in a mode it goes back a screen.

## History

**History** (in Modes, or hold one of the two result lines) lists the last 100 calculations,
newest first, a page at a time (Prev / Next). Tap one: **Use result** puts its value in the
expression, **Edit expression** puts the expression itself back in the display to change it (for
calculations made with 1.2 or later: older ones kept only their text). **Clear** empties the list
after asking once more. Back returns to the calculator as you left it.

## Display

The last line of Modes switches between **Display: one line** (the default: the expression as
typed) and **Display: on paper**: after =, the expression above the result is laid out as on paper:
a ÷ b as a fraction, powers raised, roots under a bar, abs between bars, sum, prod, integ and d/dx
with their signs and small limits. An expression too wide or too tall for the space stays on one
line. While you type nothing changes, and History's rows use it too.

## Modes

Each mode asks for numbers and functions on the calculator's own keys (with **Done** and
**Cancel** at the top), so every key works there; while you type a function of X, **X** takes
Ans's place.

- **Graph**: five types, chosen under Y= (one on screen at a time, each with four slots of its
  own): **Function** Y1–Y4 of X; **Polar** r1–r4 of the angle T (Deg / Rad as set); **Parametric**
  X(T) and Y(T); **Implicit** Left = Right in X and Y (Y takes n!'s place on the keys), drawn
  where Left − Right changes sign on a grid of 4-pixel cells, without lines across poles and
  jumps. Each slot is on or off, drawn as a line, a thick line or dashes. **Window** (Xmin, Xmax,
  Xscl, Ymin, Ymax, Yscl; for Polar and Parametric also Tmin, Tmax, Tstep: 0 to 360 by 1.5 in
  degrees, 0 to 2π by 2π/240 in radians, until changed), **Zoom** (Standard, Trig, In, Out,
  Square, Fit), **Trace** (< > one pixel or one Tstep, << >> fifteen, Next, or tap the plot; on an
  implicit curve a tap gives the coordinates of the nearest point), **Calc**: for a function, value
  at X, zero, minimum, maximum, intersection of two functions, dy/dx, and the integral between two
  values (shaded); for Polar and Parametric, the point at T and dy/dx; Implicit has none. Calc
  works from the formula (bisection, golden section, Simpson's rule), not from the pixels.
  A picture (or a Calc, a Table page) that would take longer than 8 seconds, as a sum of
  thousands of terms at every point can, stops with "Too slow: stopped after 8 seconds"; fewer
  terms or a narrower window help. Reopened when the calculator starts, a picture gets under a
  second and otherwise waits for a tap on the plot, and one that ran out of time last time is not
  drawn again until the plot is tapped.
  **3D**, the fifth type: each slot is z = f(X, Y) or, with the button beside On, a parametric
  surface x, y, z of U and V (U takes Ans's place on the keys, V n!'s). The surfaces are drawn
  see-through as a wireframe of N × N points (24, or 8 to 40 in Window) inside a dashed box with
  x, y, z labels; undefined points and poles leave gaps. A drag on the plot turns it (< > turn
  15°, Up / Down tilt), − / + zoom, **Box** shows or hides the box, **Reset** goes back to the
  starting view (turn 35°, tilt 25°); the view is kept when you leave Graph. Window: X, Y (for
  z = f(X, Y)), Z (Auto from the values unless set), U and V (0 to 360 or 0 to 2π until changed)
  and the grid. Surfaces broken into many pieces (poles, a set Z range) share the picture fairly,
  each drawn with fewer lines rather than left out. 3D has no Trace, Calc or Table.
- **Table**: X from Start by Step, with every function that is on; for Polar, T with r; for
  Parametric, T with X and Y (the first two curves that are on). Implicit curves and 3D surfaces
  have no table.
- **Stats**: lists L1 and L2 (200 values each). 1-Var: n, mean, sums, sample and population
  standard deviation, min, Q1, median, Q3, max (quartiles as on the TI-84). 2-Var: LinReg
  (a, b, r, r²), QuadReg (R²), ExpReg; **Plot** shows the points and the fit in Graph. Exact in
  decimal except ExpReg. Tap a result to keep it as Ans.
- **Distributions**: normalpdf, normalcdf, invNorm, tcdf, invT, chi²cdf, binompdf, binomcdf,
  poissonpdf, poissoncdf, geometpdf, geometcdf. Tails are computed as tails, so normalcdf(5, ∞)
  is 2.87e-7, not 1 − 0.9999997.
- **Solve**: Left = Right in X, every solution between From and To (a pole is not a solution; a
  curve that only touches zero is); like Graph, it stops after 8 seconds with "Too slow".
- **Matrix**: A, B, C up to 4 × 4; det, inverse, transpose, rref (solves a linear system written
  as an augmented matrix), +, −, × and k × A; exact in decimal; a result can be stored in A, B
  or C.
- **Units**: length, mass, temperature, area, volume, speed, time, data, energy, pressure and
  angle; a value is shown in every unit of its kind at once (exact factors: 1 in = 0.0254 m).
- **Base**: 32-bit whole numbers in hex, decimal, octal and binary at once; + − × ÷ mod, AND OR
  XOR NOT, << >>.
- **Finance**: TVM (N, I%, PV, PMT, FV, P/Y, End or Begin: fill four, Solve the fifth), the loan
  schedule with the total interest, and Percent (change from Old to New; a percentage added or
  taken off).
- **Dates**: two dates with weekday, day of the year and ISO week; the days between them (also
  in weeks, and in years, months and days); a date plus or minus N days.

## Speed

Basic and Sci run the same code whether the modes exist or not: each mode is a file of its own
(`modes/*.lua`, packed next to `index.lua`) that is loaded with `require` the first time it is
opened, and its saved data (`graph.txt`, `stats.txt`, ...) is read only then. A tap draws one
frame (the finger going down draws nothing), so a key answers in one e-ink refresh.

The same holds for the new parts: `modes/fexpr.lua` is loaded the first time integ or d/dx is
worked out (or a sum too long for decimal), `modes/history.lua` when History opens, and
`modes/paper.lua` only when the display is set to "on paper". `calc.txt` keeps the settings and
the last two calculations, so an = writes as little as before; the 100 of History are in
`history.txt`, read when History opens and written then and when the calculator is left.

Files: `src/decimal.lua` (the decimal numbers) and `src/main.lua` (on `tools/gamekit`), bundled
into `index.lua` by `bundle.py`; `modes/ui.lua` (shared screen pieces), `modes/fexpr.lua`
(functions of X, Y, T, U, V compiled to floats for Graph, Table, Solve, integ and d/dx),
`modes/history.lua` (History), `modes/paper.lua` (the paper layout), one file a mode (`graph`,
`stats`, `solve`, `matrix`, `units`, `base`, `finance`, `dates`) and two files Graph loads only
when needed: `modes/implicit.lua` (the contour of an implicit curve) and `modes/surface.lua` (3D
surfaces: sampling, projection, the box); `test_calculator.py` (Basic, Sci and calculus, against
Python's Decimal and fractions), `test_fexpr.py` (the float compiler), `test_history.py`,
`test_paper.py`, `test_modes.py` (every mode, against Python's math, statistics, fractions and
datetime), `test_graph_types.py` (Polar, Parametric and Implicit graphs), `test_graph_3d.py`
(3D) and `test_graph_budget.py` (Graph and Solve against the reader's time limits, on a clock
that counts Lua instructions; test_calculator.py does the same for sum, integ and d/dx):
`python -I apps/calculator/test_calculator.py`.
