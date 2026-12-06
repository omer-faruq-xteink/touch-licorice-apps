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
`python -I apps/calculator/test_calculator.py`. `test_manual.py` drives every example of the Manual
below, key by key, and checks the results it gives.

## Manual

How to use each part of the calculator, with worked examples. "Mode → Solve" means: tap the Mode
button at the top right (it reads Basic or Sci), then **Solve**. Keys are named as they appear on
the screen. In a mode, **Calc** at the top left goes back to the calculator and Back goes back one
screen. When a mode asks for a number or a function, the calculator's keys appear with the question
at the top left and **Cancel** and **Done** at the top right (**=** also finishes); a value that is
already there stays in the display, so tap **C** first to type a new one. A result marked "~" was
worked out in floating point: the manual gives its first digits, and the reader may show more.

### Basic

Mode → Basic. The keys:

- **C** clears the expression, **Del** deletes the last key.
- **÷**, **×**, **-** and **+** are the operators; **%** divides the number before it by 100.
- **±** changes the sign of the number being typed, **.** is the decimal point, **=** works it out.
- The last two results are shown above the display: tap one to put its value in the expression, hold one to open History.

Arithmetic is exact in decimal (22 digits, shown to 16). After **=**, a digit starts a new
expression and an operator goes on from the result (Ans).

**Example 1**

1. Tap **0**, **.**, **1**, **+**, **0**, **.**, **2**, **-**, **0**, **.**, **3** and **=**.
2. The display shows **= 0**.

**Example 2**

1. Tap **C**, **2**, **0**, **0**, **×**, **1**, **5**, **%** and **=**: 15 % of 200 is **= 30**.
2. Tap **+**, **1**, **0** and **=**: the expression is "Ans + 10" and the display shows **= 40**.

**Example 3**

1. Tap **C**, **7**, **±**, **×**, **2** and **=**.
2. The display shows **= -14**.

### Sci

Mode → Sci. Above the basic keys are 20 more, on three pages; **2nd** moves to the next page (it is
drawn bold on pages 2 and 3) and from page 3 back to page 1.

- Page 1: **sin**, **cos**, **tan**, **asin**, **acos**, **atan**, **pi**, **e**, **ln**, **log**, **sqrt**, **x²**, **x^y**, **(**, **)**, **n!**, **1/x**, **2nd**, **Deg** and **Ans** (the last result).
- **Deg** shows the angle unit: tap it to switch to **Rad** and back. Under the Mode button the screen says "degrees" or "radians".
- Page 2: **10^x**, **e^x**, **x³**, **³sqrt**, **root** (root(x, n) is the n-th root), **abs**, **int** (rounds down), **round** (round(x, places)), **mod**, **,** (separates a function's values), **nPr**, **nCr**, **gcd**, **lcm**, **rand**, **EE** (×10 to a power), **Sto**, **Var** and **Frac** (see Variables and fractions).
- Page 3: calculus (see Calculus).

A function key opens a bracket, as in "sin(". Brackets left open close at the end, and "2 pi" or
"3(4)" multiply. Powers come first, then × ÷ mod nPr nCr, then + and -.

**Example 1**

1. With the key reading **Deg**, tap **C**, **sin**, **3**, **0** and **=**.
2. The display shows **~ 0.5** (sin goes through floating point, hence the "~").

**Example 2**

1. Tap **C**, **sqrt**, **2** and **=**: **= 1.414213562373095** (roots are refined in decimal: no "~").
2. Tap **Deg** (it now reads **Rad**), then **C**, **sin**, **pi**, **÷**, **2** and **=**: **~ 1**. Tap **Rad** to go back to degrees.

**Example 3**

1. Tap **2nd**, then **C**, **5**, **nCr**, **2** and **=**: **= 10**.
2. Tap **C**, **round**, **2**, **.**, **3**, **4**, **5**, **,**, **2** and **=**: **= 2.35**.

### Calculus

Mode → Sci, then **2nd** until the keys show **sum(** (twice from page 1). Page 3 holds **sum(**,
**prod(**, **integ(**, **d/dx(**, **X** and the keys an inner expression needs most: **(**, **)**,
**,**, **x²**, **x^y**, **sqrt**, **pi**, **e**, **sin**, **cos**, **ln**, **abs**, **Deg** and **Ans**.

- The expression comes first and **X** is its variable: sum(f, a, b), prod(f, a, b), integ(f, a, b) and d/dx(f, at). Close with **)**.
- sum and prod run X over the whole numbers from a to b (the bounds rounded inward, at most 100000 terms) and are exact in decimal: prod(X, 1, 5) = 120.
- integ and d/dx are worked out in floating point and marked "~". Deg or Rad applies to sin, cos and tan inside them.
- They nest, and an inner bound may use the outer X: sum(sum(X, 1, X), 1, 4) = 20.

**Example 1**

1. Tap **C**, **sum(**, **X**, **x²**, **,**, **1**, **,**, **1**, **0**, **)** and **=**.
2. The display shows **= 385** (1² + 2² + ... + 10²).

**Example 2**

1. With **Deg** on, tap **C**, **integ(**, **sin**, **X**, **)**, **,**, **0**, **,**, **1**, **8**, **0**, **)** and **=**.
2. The display shows a result that begins **~ 114.59** (360/π, since X is in degrees). In Rad, integ(sin(X), 0, pi) gives ~ 2.

**Example 3**

1. Tap **C**, **d/dx(**, **X**, **x^y**, **3**, **,**, **2**, **)** and **=**.
2. The display shows **~ 12** (the slope of X³ at 2).

Tip: more than 100000 terms gives "Error: too many terms" (as sum(X, 1, 200000) does), and X
outside these functions gives "Error: X only inside sum, prod, integ, d/dx". A long sum whose first
terms show that it would take more than about 20 seconds in decimal is worked out in floating point
instead and marked "~"; anything that cannot end within about 24 seconds stops with "takes too
long".

### Variables and fractions

Mode → Sci, then **2nd** once (page 2).

- **Sto** stores the result (the expression is worked out first) in one of the variables A to F.
- **Var** opens a box with the six values; tap a letter to put it in the expression.
- **Frac** shows the result as a fraction (denominators below 10^9); tap it again for the decimal. A number with no simple fraction says so.
- The variables are kept between visits.

**Example 1**

1. Tap **C**, **0**, **.**, **7**, **5**, **=** and **Frac**: the display shows **= 3/4**.
2. Tap **Frac** again: **= 0.75**.

**Example 2**

1. Tap **C**, **4**, **2** and **Sto**. A box asks "Store 42 in": tap **B**.
2. Tap **C**, **Var**, **B**, **×**, **2** and **=**: **= 84**.

**Example 3**

1. Tap **C**, **1**, **÷**, **3** and **Frac** (no **=** needed): **= 1/3**.

### History

Mode → History, or hold either of the two result lines above the display. The last 100
calculations are listed newest first, each with its expression and result; **Prev** and **Next**
turn the pages and **Clear** empties the list (it asks once more). Tap a row for **Use result**
(its value goes into the expression), **Edit expression** (the expression comes back to be changed;
only for calculations made with version 1.2 or later) or **Cancel**. Back returns to the calculator
as you left it.

**Example 1**

1. Mode → Basic. Tap **C**, **1**, **2**, **×**, **3** and **=**: **= 36**. Tap **C**.
2. Mode → History. Tap the row "12 × 3", then **Use result**: the display holds 36.

**Example 2**

1. Mode → History. Tap the row "12 × 3", then **Edit expression**: the display shows "12 × 3".
2. Tap **Del**, **4** and **=**: **= 48**.

### Display on paper

The last line of the Mode list switches the display: **Display: one line** (the default) shows the
expression as typed; tap it and it reads **Display: on paper**. Then, after **=**, the expression
above the result is drawn as on paper: a ÷ b as a fraction, powers raised, roots under a bar, abs
between bars, sum, prod, integ and d/dx with their signs and small limits. An expression too wide
or too tall stays on one line, nothing changes while you type, and History's rows use the layout
too.

**Example 1**

1. Mode → **Display: one line** (it now reads **Display: on paper**).
2. Tap **C**, **1**, **÷**, **2**, **+**, **1**, **÷**, **3** and **=**: the expression is drawn as two stacked fractions and the result is **= 0.8333333333333333**.
3. Mode → **Display: on paper** to go back to one line.

### Graph: functions

Mode → Graph. Under the plot a line shows the trace point (for example "Y1 X = 0 Y = -4"); below
it are the buttons:

- **Y=** lists the four functions Y1 to Y4. Tap a line to type a function (**X** takes Ans's place on the keys) and **Done**. Beside each: **Edit** (the same), **On** / **Off**, **line** / **thick** / **dashes** (how it is drawn) and **Clear**. The Type row (**Function**, **Polar**, **Parametric**, **Implicit**, **3D**) chooses what Graph draws. **Graph** at the top right goes back to the plot.
- **Window**: Xmin, Xmax, Xscl, Ymin, Ymax and Yscl (Xscl and Yscl space the tick marks); tap a value to change it.
- **Zoom**: **Standard** (-10 to 10 both ways), **Trig** (X from -360 to 360 in degrees or -2π to 2π in radians, Y from -4 to 4), **In** and **Out** (half or twice the size, around the trace point), **Square** (the same scale both ways) and **Fit** (Y to the curves); **Stat** after a plot from Stats.
- **Calc**: **Value** (asks for X), **Zero**, **Minimum** and **Maximum** (the one nearest the trace point), **Intersect** (the traced function and the next one that is on), **dy/dx** (at the trace point) and **Integral** (asks from and to, and shades the area).
- **<** and **>** move the trace point one pixel (as do the reader's left and right keys), **<<** and **>>** fifteen; a tap on the plot moves it there, to the function drawn nearest. **Next Y** traces the next function.
- **Table** opens the table of values; **Clear** removes a Calc result, the shading and the points from Stats.

**Example 1**

1. Mode → Graph. Tap **Y=**, tap the Y1 line, then **X**, **x²**, **-**, **4** and **Done**.
2. Tap **Graph**, then **Calc**, **Value**, **5** and **Done**: the line under the plot shows "Y1(5) = 21".

**Example 2**

1. Tap the plot where the curve crosses the X axis on the right.
2. Tap **Calc** and **Zero**: "Zero of Y1: X = 2".
3. Tap **Calc** and **Minimum**: "Minimum of Y1" and "X = 0 Y = -4".
4. Tap **Calc** and **Integral**, then **0**, **Done**, **2** and **Done**: "Integral of Y1 from 0 to 2" and a value that begins "~ -5.33333" (-16/3); the area is shaded. Tap **Clear**.

**Example 3**

1. Tap **Y=**, tap the Y2 line, then **X** and **Done**. Tap **Graph**.
2. Tap the plot near the right-hand crossing of the curve and the line, then **Calc** and **Intersect**.
3. The line shows where they meet: "X = 2.56155 Y = 2.56155" ((1 + √17)/2, with more digits).

Tip: a picture, Calc or Table page that would take longer than 8 seconds (a sum of thousands of
terms at every point) stops with "Too slow: stopped after 8 seconds"; fewer terms or a narrower
window help. The window is shared by Function, Polar, Parametric and Implicit.

### Polar

Mode → Graph, **Y=**, **Polar**. The slots are r1 to r4, functions of the angle T (**T** takes
Ans's place on the keys; T is in degrees or radians as set by Deg / Rad). Window adds Tmin, Tmax and
Tstep: 0 to 360 by 1.5 in degrees, 0 to 2π by 2π/240 in radians, until changed. **<** and **>** move
the trace point one Tstep, **<<** and **>>** fifteen, **Next** goes to the next curve, and a tap on
the plot jumps to the nearest point. **Calc** offers **Value** (asks for T) and **dy/dx**.

**Example 1**

1. Tap **Y=**, **Polar**, the r1 line, **2** and **Done**. Tap **Graph**, then **Zoom** and **Square**: a round circle of radius 2.
2. Tap **Calc**, **Value**, **4**, **5** and **Done**: "r1 T = 45 r = 2" and "X = 1.41421 Y = 1.41421".

**Example 2**

1. Tap **Y=**, the r1 line, then **C**, **cos**, **2**, **T** and **Done**; tap **Graph**: a rose of four petals.
2. Tap **>**: the trace point moves on by one Tstep (T = 46.5).

Tip: without Zoom Square a circle looks like an ellipse, because the plot is not square.

### Parametric

Mode → Graph, **Y=**, **Parametric**. Each slot has two lines, X1 = and Y1 =, both functions of T
(**T** takes Ans's place on the keys). Tap a line to type it; **Edit** asks for X, then Y. Window,
the trace keys and Calc (**Value** at T, **dy/dx**) work as for Polar.

**Example 1**

1. Tap **Y=**, **Parametric**, the X1 line, **cos**, **T** and **Done**; then the Y1 line, **sin**, **T** and **Done**.
2. Tap **Graph**, **Zoom** and **Square**: a circle of radius 1.
3. Tap **Calc**, **Value**, **6**, **0** and **Done**: "P1 T = 60" and "X = 0.5 Y = 0.866025".
4. Tap **Calc** and **dy/dx**: a slope that begins "~ -0.57735".

**Example 2**

1. Tap **Y=** and slot 2's **Edit**. Tap **3**, **cos**, **T** and **Done** (X2), then **2**, **sin**, **T** and **Done** (Y2).
2. Tap **Graph**, **Zoom** and **Fit**: the window fits the ellipse and the circle.

### Implicit curves

Mode → Graph, **Y=**, **Implicit**. Each slot C1 to C4 is an equation Left = Right in X and Y: tap
the upper line for Left and the lower one for Right (empty means 0). **X** takes Ans's place on the
keys and **Y** takes n!'s. A tap on a curve shows the coordinates of the nearest point; **<** and
**>** move along it and **Next** goes to the next curve. Implicit curves have no Calc and no Table,
and Zoom has no Fit.

**Example 1**

1. Tap **Y=**, **Implicit** and C1's upper line, then **X**, **x²**, **+**, **Y**, **x²** and **Done**. Tap the lower line, then **2**, **5** and **Done**.
2. Tap **Graph**, then **Zoom**, **Standard**, **Zoom** and **Square**: a circle of radius 5.
3. Tap the curve where it crosses the X axis on the right: the lines under the plot show the nearest point of the curve, X close to 5 and Y close to 0.

Tip: the window is shared with the other types, so after a zoom elsewhere, Zoom Standard brings
the curve back into view.

### 3D surfaces

Mode → Graph, **Y=**, **3D**. Each slot is a surface z = f(X, Y) (**X** in Ans's place on the keys,
**Y** in n!'s). The button beside **On** switches it between **z(X,Y)** and **xyz(U,V)**: x, y and z
as functions of U and V (**U** in Ans's place, **V** in n!'s), asked for in turn by **Edit**. The
surfaces are drawn see-through, as a grid of lines inside a dashed box. On the Graph screen:

- A drag on the plot turns it; **<** and **>** turn it 15°, **Up** and **Down** tilt it 15°.
- **-** and **+** zoom out and in, **Box** hides or shows the box, **Reset** goes back to turn 35°, tilt 25°.
- The lines under the plot show the turn and tilt, and the Z range ("(Auto)" when it comes from the values).
- **Window**: Xmin, Xmax, Ymin and Ymax (for z = f(X, Y)), Zmin and Zmax (leave one empty for Auto), Umin, Umax, Vmin and Vmax (0 to 360 or 0 to 2π until changed) and Grid (points a way, 8 to 40; 24 at first).
- 3D has no Trace, Calc or Table. The view is kept when you leave Graph.

**Example 1**

1. Tap **Y=**, **3D** and the z1 line, then **X**, **x²**, **+**, **Y**, **x²** and **Done**. Tap **Graph**: a bowl, "Turn 35, tilt 25".
2. Tap **>** ("Turn 50") and **Up** ("tilt 40"), then **Reset**: "Turn 35, tilt 25" again.

**Example 2**

1. Tap **Window**, **Grid**, **2**, **5** and **Done**, then **Graph**.
2. With 25 points a way, X = 0 and Y = 0 are on the grid: "Z from 0 to 18 (Auto)".

**Example 3**

1. Tap **Y=**, then slot 2's **z(X,Y)** (it now reads **xyz(U,V)**) and slot 2's **Edit**.
2. For x2 tap **cos**, **U**, **)**, **×**, **sin**, **V** and **Done**; for y2 **sin**, **U**, **)**, **×**, **sin**, **V** and **Done**; for z2 **cos**, **V** and **Done**.
3. Tap slot 1's **On** (it now reads **Off**), then **Graph**: a sphere, round because the box has the same scale on every side.

### Table

Mode → Table, or **Table** on the Graph screen. The first column is X, followed by every function
that is on (for Polar, T with each r; for Parametric, T with X and Y of the first two curves).
**Start** and **Step** set the first value and the step (the line below shows both), **Up** and
**Down** turn the pages, and **Graph** at the top right goes to the plot. Implicit curves and 3D
surfaces have no table, so choose the type under Graph, Y= first.

**Example 1**

1. With Y1 = X² - 4 and Y2 = X from Graph (Type: Function), Mode → Table. The first row is X 0, Y1 -4, Y2 0, and at X 3 Y1 is 5 and Y2 is 3.
2. Tap **Start**, **-**, **2** and **Done**, then **Step**, **0**, **.**, **5** and **Done**: "Start -2, Step 0.5", and the first rows are -2, 0, -2 and -1.5, -1.75, -1.5.

### Stats

Mode → Stats. Two lists, L1 and L2, of up to 200 values each; their headings show how many values
they hold.

- Tap a cell to change it, or the **+** below a list to add a value. **Done** with nothing typed deletes the value.
- **Up** and **Down** turn the pages; **Clear L1** and **Clear L2** empty a list (tap **Delete** to confirm).
- **1-Var L1** and **1-Var L2**: n, mean, sum, sum of squares, SD (sample), SD (population), min, Q1, median, Q3 and max.
- **2-Var** fits L2 against L1: **LinReg** (y = ax + b, with r and r²), **QuadReg** (y = ax² + bx + c, with R²) and **ExpReg** (y = a·b^x); **Plot** shows the points and the fit in Graph.
- Tap a result to keep it as Ans. **Lists** at the top right goes back; **Distr** opens Distributions.

**Example 1**

1. If L1 holds values, tap **Clear L1** and **Delete**.
2. Tap the **+** under L1, then **2** and **Done**. Tap the **+** below it, then **4** and **Done**. Go on in the same way with 4, 4, 5, 5, 7 and 9: the heading reads "L1 (8)".
3. Tap **1-Var L1**: n 8, mean 5, SD (sample) 2.138089935299395, SD (population) 2, min 2, Q1 4, median 4.5, Q3 6, max 9.
4. Tap the "mean" line: "Ans = mean", and Ans is 5.

**Example 2**

1. Tap **Lists**, then **Clear L1**, **Delete**, **Clear L2** and **Delete**.
2. Type 1, 2, 3 and 4 into L1 and 3, 5, 7 and 9 into L2, as above.
3. Tap **2-Var**: LinReg gives a 2, b 1, r 1 and r² 1 (y = 2x + 1).
4. Tap **Plot**: Graph shows the four points on the line.

### Distributions

Mode → Distributions, or **Distr** in Stats. Twelve buttons: **normalpdf**, **normalcdf**,
**invNorm**, **tcdf**, **invT**, **chi²cdf**, **binompdf**, **binomcdf**, **poissonpdf**,
**poissoncdf**, **geometpdf** and **geometcdf**. Each opens a form with its values already filled
in (a normal distribution has mean 0 and sd 1); tap a value to change it and **Work it out** for
the result. Tap the result to keep it as Ans. To type infinity, use **EE** with 99 or more
(1 EE 99). Back returns to the list. Tails are computed as tails, so normalcdf(5, infinity) is
2.87e-7.

**Example 1**

1. Tap **normalcdf**. Tap lower, then **-**, **1** and **Done**; tap upper, then **1** and **Done**.
2. Tap **Work it out**: a result that begins **~ 0.68268** (the share of a normal distribution within one sd of the mean).

**Example 2**

1. Back, then **invNorm**. Tap area, then **0**, **.**, **9**, **7**, **5** and **Done**.
2. Tap **Work it out**: **~ 1.95996**.

**Example 3**

1. Back, then **binompdf**: it starts with n 10, p 0.5 and k 5.
2. Tap **Work it out**: a result that begins **~ 0.24609** (5 heads in 10 tosses: 252/1024).

### Solve

Mode → Solve. **Left** and **Right** hold the equation in X (Right is 0 until changed); **From** and
**To** (-10 and 10 at first) are the range searched. **Solve** lists every solution in the range (up
to 10), as "X = ...". A pole is not a solution; a curve that only touches zero is. Tap a solution to
keep it as Ans. Like Graph, it stops after 8 seconds with "Too slow".

**Example 1**

1. Tap **Left**, then **X**, **x²**, **-**, **4** and **Done**.
2. Tap **Solve**: "X = -2" and "X = 2".

**Example 2**

1. Tap **Left**, then **C**, **X**, **x²** and **Done**; tap **Right**, then **C**, **2** and **Done**.
2. Tap **Solve**: "X = -1.41421" and "X = 1.41421", with more digits.
3. Tap the second solution: "Ans = 1.41421".

Tip: "No solution between -10 and 10" may only mean that the solutions lie outside: change From
and To.

### Matrix

Mode → Matrix. Three matrices A, B and C of up to 4 × 4.

- **A**, **B** and **C** choose the matrix shown (the bold one); the size button (**2 x 2** at first) asks for the rows, then the columns.
- Tap a cell to type its value (it starts with the current one: tap **C** first).
- **det**, **inverse**, **transpose** and **rref** work on the matrix shown; **+**, **-** and **×** ask for the other matrix, **k ×** for a number.
- Below the result, **Store** puts a matrix in A, B or C (a number becomes Ans) and **Clear** removes it.

Results are exact in decimal; rref solves a linear system written as an augmented matrix.

**Example 1**

1. In A (2 x 2), tap each cell and type: top left **C**, **2**, **Done**; top right **C**, **1**, **Done**; bottom left **C**, **1**, **Done**; bottom right **C**, **3**, **Done**.
2. Tap **det**: "det(A)" is 5.
3. Tap **inverse**: "A inverse" is 0.6, -0.2 in the first row and -0.2, 0.4 in the second.

**Example 2**

1. To solve 2x + y = 5 and x + 3y = 10, tap **2 x 2**, then **2** (rows) and **3** (columns).
2. Tap the cells of the new third column: top **C**, **5**, **Done**; bottom **C**, **1**, **0**, **Done**.
3. Tap **rref**: the rows are 1, 0, 1 and 0, 1, 3, so x = 1 and y = 3.

### Units

Mode → Units. **Kind** chooses the quantity (Length, Mass, Temperature, Area, Volume, Speed, Time,
Data, Energy, Pressure, Angle), **Unit** the unit you type in, and **Value** the number. The value is
shown in every unit of its kind at once; tap a line to type in that unit instead. The factors are
exact (1 in = 0.0254 m).

**Example 1**

1. Tap **Kind** and **Length**, then **Unit** and **in**.
2. Tap **Value**, **1** and **Done**: "1 in is", with cm 2.54 and mm 25.4.

**Example 2**

1. Tap **Kind** and **Temperature**, then **Value**, **1**, **0**, **0** and **Done**: "100 °C is", with °F 212 and K 373.15.
2. Tap the °F line: "212 °F is", and further values are typed in °F.

### Base

Mode → Base. One 32-bit whole number, shown in hex, decimal, octal and binary at once.

- Tap a line (**HEX**, **DEC**, **OCT**, **BIN**) to type in that base; keys the base does not use are drawn thin and do nothing.
- **A** to **F** and the digits; **+**, **-**, **×**, **÷** (drops the fraction) and **mod**; **AND**, **OR**, **XOR**, **NOT**, **<<** and **>>** (shifts). **=** works it out, left to right as on a desk calculator; results wrap to 32 bits.
- **±** changes the sign, **Del** deletes the last digit, **Clr** clears.
- **Ans** brings the calculator's Ans (if it is a 32-bit whole number); **Keep** puts the value into Ans.

**Example 1**

1. Tap **DEC**, then **Clr**, **2**, **5**, **5** and **=**.
2. The HEX line shows FF, OCT 377, and BIN, on two lines, 0000 0000 0000 0000 and 0000 0000 1111 1111.

**Example 2**

1. Tap **HEX**, then **Clr**, **F**, **F**, **AND**, **0**, **F** and **=**: HEX F, DEC 15.
2. Tap **Keep**: "Ans = 15".

### Finance

Mode → Finance. Three screens: TVM, Schedule and Percent.

- TVM, the time value of money: **N** (the number of payments), **I% (a year)**, **PV** (the value now), **PMT** (each payment), **FV** (the value at the end) and **P/Y** (payments a year). Tap a value to type it; fill four and tap **Solve** beside the fifth.
- Money you receive is positive and money you pay is negative: a loan has a positive PV and a negative PMT.
- **End** / **Begin**: whether each payment is made at the end or the beginning of its period.
- **Schedule**: each payment's interest, principal and balance, 14 rows a page (**Up**, **Down**), and the total interest. **TVM** at the top right goes back.
- **Percent**: the change from Old to New, and a percentage of a value, added and taken off.

**Example 1**

1. A loan of 10000 at 6 % a year, paid back in 12 monthly payments: tap **N**, **C**, **1**, **2**, **Done**; **I% (a year)**, **C**, **6**, **Done**; **PV**, **C**, **1**, **0**, **0**, **0**, **0**, **Done**; **FV**, **C**, **0**, **Done**; **P/Y**, **C**, **1**, **2**, **Done**.
2. Tap the **Solve** beside PMT: PMT begins -860.66, a payment of 860.66 a month.

**Example 2**

1. Tap **Schedule**: the 12 payments, and "Total interest: 327.97...". Tap **TVM**.

**Example 3**

1. Tap **Percent**. Tap Old, **5**, **0**, **Done**; New, **6**, **5**, **Done**: "Change: +30 %".
2. Tap Value, **8**, **0**, **Done**; Percent, **2**, **0**, **Done**: "20 % of the value: 16", "Value + 20 %: 96" and "Value - 20 %: 64".

### Dates

Mode → Dates. Two dates, each typed as YYYYMMDD (tap the date; it starts with the current one, so
tap **C** first) or set with **Today**. Under each date: its weekday, day of the year and ISO week.
Below: the days from the first to the second, the same in weeks, and in years, months and days,
and the count with both days included. At the bottom, **Days to add** gives the first date plus and
minus that many days.

**Example 1**

1. Tap the first date, then **C**, **2**, **0**, **2**, **6**, **0**, **1**, **0**, **1** and **Done**: "Thu 1 Jan 2026" and "Thursday, day 1 of the year, ISO week 1".
2. Tap the second date, then **C**, **2**, **0**, **2**, **6**, **1**, **2**, **2**, **5** and **Done**: "Fri 25 Dec 2026" (day 359, ISO week 52).
3. The screen shows "358 days = 51 weeks 1 day", "11 months, 24 days" and "Counting both days: 359 days".

**Example 2**

1. Tap "Days to add", then **1**, **0**, **0** and **Done**.
2. "First + 100: Sat 11 Apr 2026" and "First - 100: Tue 23 Sep 2025".
