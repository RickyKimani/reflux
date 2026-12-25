# Deferred items and known bugs

Work that's been put off, and bugs that are known and not yet fixed, in
one place, so they can be picked up later. Each milestone's exit review
says what it carried forward; this file gathers them. Add an item when
something is carried forward, with where it came from; take it out in the
commit that does it.

Started on 2026-12-15 from the exit reviews of M3 to M12 and `CLAUDE.md`.
Items marked "the owner's" wait for his decision.

## Toolchain and CI

- **Update V: the owner's suggested changes have landed upstream** (the
  owner, 2026-12-23; the update itself later, his word the same day). V is pinned to 0.5.2 (`eab77e7`, `.v-version`). The
  update rebuilds CI's cached V from `vlang/vc`'s matching snapshot, as
  `bdc1d88` does now, and vulpi (M14's later shell) wants V 0.5.3 or newer.
  V's TOML parser has moved since the pin, so M14's criterion 4 test (the
  spans against V's parser on every file and the fuzz) runs again: it now
  reads `0e2`, and refuses an exponent with no digits or letters before
  one, an offset on a local time, and nesting past 1,024 (with an error,
  not a crash). Its `\u` escape near a string's end (`343b1feba`) and a
  key of digits and a dash (`1d070e411`) are fixed, so `check_text`'s two
  guards for them can go once the pin has both. One comma before an
  array's first element is still read, and `token.Pos.pos` is unchanged
  (V's `master`, 2026-12-23).
- **CI's Ubuntu tcc job is too slow** (2026-12-15, after M12): cancelled at
  60 minutes on PR #16's run, limit raised to 90 for now. `eos/flash_test.v`
  takes 20 minutes or more there, its UV flashes on associating mixtures
  stepping back through slow-failing TV flashes; Ubuntu's tcc compiles take
  3.6 times Windows', V's module cache slowing them (M15's step 1 turns it
  off). The rest is M15's step 3.
- **The application's screenshots on Linux** (M14 step 7): `ui/e2e` holds
  its screens to `e2e/screens/` on Windows alone, where they were made;
  Chrome on Linux draws the same fonts with other hinting. Goldens of
  Linux's own, or a looser comparison there, once CI runs the browser tests
  (step 16).
- **CI's compilers** (the owner set it aside): msvc passes 148 of 149 test
  files (`capi_test.v`'s `as` hits cl's C1026); CI's V is built
  unoptimised.

## Bugs and solver gaps

- **A converged recycle with a reaction is sometimes refused** (the worked
  examples, 2026-12-24): "the flowsheet closes to 2.10e-08 mol/s …, with
  1.47e-08 mol/s … left open by its tears". The last check of the whole
  (`flowsheet/solve.v`) allows `most_atoms` times `gap_flow`, and `add_gap`
  counts only the worst component's gap at each tear; an element's row adds
  several components' gaps (hydrogen's, H₂'s and NH₃'s), so it can pass
  that. On an ammonia loop (100 kmol/h of N₂ + 3 H₂ at 200 bar, a quarter
  converted at 450 °C, a drum at 0 °C, part of its gas let out and the rest
  sent back) Wegstein's answers at 27, 29, 30 and 31% let out are refused,
  by 1.4 to 1.5 times the allowance, and Broyden's at 5 and 10%. Allow each
  row Σ|cᵢ|·|gapᵢ| over the components instead. The test: that loop at 30%
  solves, and a planted leak larger than the gaps is still refused.
- **A recycle that lets little out runs past Wegstein's 100 passes** (the
  worked examples, 2026-12-24): the same loop at 3% let out stops at pass
  100, a tear still moving by 6.5e-9 against 1e-9; Wegstein needs 115 and
  Broyden 18. The refusal could say so ("try Broyden"), or a slow Wegstein
  could hand over to Broyden.
- **Joining a named outlet to an inlet is refused in the application** (the
  worked examples, 2026-12-24): name `heater1`'s outlet `mid`, then choose
  `mid` as `heater2`'s inlet, and the edit is refused with "At places a
  feed's start or a product's end, and mid runs between two units", the
  list still showing `mid`. The product's `[diagram.stream.mid]` `at` is
  left behind: the edit that joins it should take it out. And a refused
  choice should go back to what the file has.
- **A line dragged from an open outlet to an open inlet makes a product**
  (the worked examples, 2026-12-24), not a join: `portAt`
  (`ui/src/components/DiagramDoc.svelte`) asks `elementFromPoint`, and the
  drag's own `line.guide` lies over the ring. `pointer-events: none` on
  `.guide`, and a browser test that drags ring to ring.
- **F5 with the cursor still in a field solves the old number** (the worked
  examples, 2026-12-24): what's typed goes to the file only when the field
  is left, so the answer is marked solved and is the last number's. F5 and
  Ctrl+S should first write the field they're pressed in.
- **Closing a unit's form loses a change still waiting** (the worked
  examples, 2026-12-25): each change waits until the form has read back the
  one before (`UnitEdit.run` in `ui/src/unitedit.svelte.ts`), about 0.14 s,
  and what reads it back is `UnitForm.svelte`'s effect, which ends with the
  form. So a change made within that time of another, and then ×, waits ten
  seconds and is dropped with nothing said: three outlets named and a
  temperature typed at once kept the names and lost the temperature. With
  0.3 s between them none was lost. The changes still waiting should be
  written before the form goes.
- **`quantity.ratio(1, min_i64)` gives −1/−9223372036854775808** (the V
  trial, 2026-12-24): −min_i64 overflows back to itself, and passes the
  range check. Refuse min_i64 before the sign is changed.
- **To watch: the window's page crashed three times** (the worked examples,
  2026-12-24 and 25): in headless Edge on the debug build, twice within 2.5 s
  of Lay out on the loop above, and once typing into a decanter's form, just
  opened again, with no Lay out. Not made again in eight more layouts of the
  loop, its heap at 35 MB, so the cause isn't known and may be the machine's.
- **To watch: `service/run_test.v`'s heap test failed once in CI**
  (2026-12-24, Windows' tcc on `2bb6648`, run 51600006395): the live heap
  grew 319,488 bytes over its 4,000 runs, against 262,144 allowed. The next
  run passed with only `docs/deferred.md` changed. The cause isn't known.
- **To watch: a browser test failed once in CI** (2026-12-25, Windows'
  package job on `8d6f71d`, run 51744974360): "a feed from the palette"
  (`ui/e2e/app.test.ts`) timed out waiting for nothing to be chosen on the
  diagram. The run before passed with only `docs/deferred.md` changed. The
  cause isn't known.
- **`flash.uv` on cold liquids at or below 100 K** fails in its TV flash
  (M4; still carried after M12). No unit uses UV yet: fix it before one
  does.
- **`flash.tvf` at its rounding floor:** DWSIM's methane–ethane bubble
  point at 256.6 K on rounded-Ω PR stops at 1.03e-12 against 1e-12 (M12
  step 16).
- **Envelopes that end short:** LKP's envelope doesn't start for two of
  Avila et al.'s gases (a trace of n-octane at Tr about 0.4 stops at a
  local minimum of |F|), and some traces on eleven-component gases end
  short of their start's P (M12 step 16).
- **M7's 48 unexplained columns** in the robustness sweep (wide-boiling
  hydrocarbons on (D, R) and (B, boil-up)); seven of them stop part-way and
  could go by pseudo-arclength, which `numeric.continuation` now allows.
- **The stability test's extrapolation** is kept unjudged: to watch (M10a).
- **`flowsheet.write` writes control characters raw** but \n, \r, \t, \f
  and \b, and DEL: TOML refuses them in a string (`basic_string`, M10b's
  `write()`). No file read today can hold one (the loader refuses `\u`
  escapes, V's parser panicking on them), so nothing reaches it; the edits'
  `toml_string` (M14 step 4) writes `\u00XX`. Share one writer when the
  loader takes `\u`.
- **A file's access list on Linux** (M14, PR #17, 2026-12-24): a save puts a
  new file in the old one's place where their modes and owners agree
  (`ui/src/lib/save.ts`), so a list given by `setfacl`, or extended
  attributes, are lost. On Windows `ui/src-tauri/disk` keeps them or writes
  in place; `liken` would do the same there.

## Speed

- **A faster PC-SAFT F:** FeOS's PC-SAFT flash is 6.9 times reflux's (M12
  step 17).
- **PH for 10 components** was a little slower than DWSIM's, 5.9 ms
  against 5.2 (M4); not measured again since.
- **V's code inside the shared library** runs 1.3 to 1.8 times slower in a
  Python process than in a V program, and threads don't scale past the
  collector's lock (M10a, M8).
- **ChemSep's equation 16 by a fixed 24-node rule** (1e-13 to 1500 K, a
  fill at a new T from 17 µs to about 2): the owner's to decide; the
  recommendation was to wait until an adiabatic reactor needs it (M8
  step 1).

## Features put off

- **The yield reactor** (M9).
- **Pseudo-components for petroleum fractions** (D6 in the roadmap):
  Seader's absorber examples 10.4 and 10.8 wait for them (M7).
- **`reflux water`'s other pairs,** two of h, s and ρ (M5a).
- **Fits to an integral reactor's outlets** (M8).
- **A kᵢⱼ fit against DWSIM's regression,** if a run of DWSIM's
  application gives one: its regression fits nothing from a script (M8).
- **From "Not in M12":** polar PC-SAFT, electrolytes, three-phase
  envelopes, fitting the new models' parameters through `fit`.
- **Wheels** for the Python package (I2, M10a).
- **The committed figure** of M10a's exit script, drawn by hand.
- **From "Not in M14":** vulpi (with the V update above), macOS, code
  signing (the owner's), an updater.
- **The vulpi probe** (M14 step 0): the stub application's frontend under
  vulpi with its sidecar plugin, in a folder of its own with its own V
  (0.5.3 or newer, apart from reflux's pinned 0.5.2), to measure what the
  move would cost. Put off by the owner on 2026-12-15: vulpi is still an
  early adopter's release (v0.16.9 when read on 2026-12-14). Look again
  in a few weeks, early January 2027. Nothing in M14 waits on it: only
  `ui/src/shell.ts`, `ui/src-tauri/disk` and the packaging would move (D2).
- **Cancelling a fit, a steam table or reactions' check** (M14 step 5):
  `reflux/fit`, `water` and `kinetics` run to their end on the service's
  worker once begun (a cancel before they begin is heard). Each takes
  milliseconds on the files measured; a fit of many bubble points would
  want `fit`'s Levenberg–Marquardt to ask between iterations, as the
  solver asks between passes. An envelope's critical points, found after
  its trace, aren't stopped either.
- **Models' "Fit…"** (M14's D17, promised to step 9 by step 8): not
  built. A fit lives in a fit file of its own (M8: a flowsheet can't hold
  `[fit.NAME]`) and needs measured points (a CSV of bubble points for a
  kᵢⱼ). How the application makes one is the owner's to decide: a fit
  file written beside the flowsheet from its compounds, model and the
  pairs chosen, the data file asked for, run as step 9's fits are and its
  values set back as `[[model.pairs]]`; or a flowsheet allowed to hold
  its fits. Step 9 runs and shows any fit file's fits. Deferred by the
  owner (2026-12-23), the choice with it.
- **The steam table's Copy has no command twin** (M14 step 9): `reflux
  water` has no `--csv`, so it copies the state's values as shown (the
  session's units, every digit), not a command's text as the stream
  table's and a run's Copy do. A `--csv` for `reflux water` would give
  it one.
- **A plot of K(T)** (M14: step 8 promised it to step 10): each
  reaction's equilibrium constant against T, from Reactions. Not built in
  step 10: the service gives K at one state (`kinetics explain --json`),
  and a curve would want a run over a range of T (`reflux/kinetics` with
  a T range, its table K a row a T), its twin a `reflux kinetics`
  command. For the owner to decide with the Reactions section's next
  change.
- **An exported plot's text is in the system's font** (M14 step 10): the
  SVG names the application's font, which a viewer without it replaces,
  and the PNG is drawn from that SVG as an image, which can't load the
  page's web fonts, so its text is the system's sans-serif. The numbers
  and curves are the screen's. Embedding the font (`@font-face` from a
  data URL, the glyphs used) would make the file the screen to the pixel.
- **A hover on a unit's `type` says only "a choice"** (M14 step 8): the
  service's hover gives a key's choices from its `Read`'s words, and a
  unit's type has none, since the makers are `main`'s and the service only
  knows them by the map it's given. The hover could list the makers' names
  (completion already offers them) with each one's line from the docs.
- **What only the text has of a flowsheet** (the owner's review of
  2026-12-23): `[estimate.NAME]`, a tear's first guess, `[solver]`,
  `[spec.NAME]`, `[study.NAME]`, `[optimize.NAME]` and `[fit.NAME]`. Every
  unit, feed and connection can be made on the diagram; a flowsheet's
  specifications and studies can be run from the tree but not written from
  a form yet.
- **Energy streams** (the owner's review of 2026-12-23): each unit's heat
  and work are shown, not joined, so a turbine can't drive a compressor or
  a condenser heat a reboiler by a stream. A later milestone's.
- **An inserted unit doesn't make room** (M14 step 14): it goes where it's
  let go, its neighbours unmoved, so between two close blocks it's
  crammed. Better: the blocks downstream on its row moved on by its width,
  in the same edit.
- **A stream's bends dragged on the diagram** (M14 step 13, D9): bends set
  in the file's `[diagram.stream.NAME]` are kept by the router and the
  `bends` edit writes them, but a line's run can't be dragged yet.
- **Lay out turns the wrong stream back in a recycle** (the worked examples,
  2026-12-24): in the ammonia loop above, elkjs's greedy cycle breaking
  (`ui/src/lib/layout.ts`) sends the reactor's outlet backwards, so the drum
  and splitter are drawn left of the mixer, where an engineer draws the
  recycle going back. Greedy was chosen for fewer crossings over the 24
  testdata flowsheets (M14 step 13); the feed's place could decide first, a
  path from a feed always running left to right. Add this loop to
  `drawings.txt`.
- **Esc in a field drops what was typed there** (M14, as designed: it puts
  back what the file has, and a second Esc closes the form). Someone who
  types a number and presses Esc to close loses it and isn't told. Whether
  Esc should keep it is the owner's (the worked examples, 2026-12-24, which
  say to close a form by its ×).
- **A feed's × drops what's typed and a unit's keeps it** (the worked
  examples, 2026-12-25): a unit's form writes each field as it's left, and a
  feed's (`FeedForm.svelte`) only on Apply, because its fractions must sum
  to 1. Its × is Cancel, with nothing said, so someone used to units' forms
  loses the change. It could ask, or apply what's valid.
- **The Models page's families are cut off in a narrow window** (the worked
  examples, 2026-12-25): at 1200 px with the results pane open, "Equation of
  state" and the others wrap to two lines in a button one line high
  (`.segmented` in `ModelsDoc.svelte`), and "Water" runs under the pane.
- **The compound search while the database loads** (the worked examples,
  2026-12-24) says "No compound in the database matches", for about two
  seconds on the debug build, and once still after eight, for "ethanol"
  (2026-12-25): it should say it's loading. A search that fails is dropped
  the same way (`ComponentsDoc.svelte`'s empty `catch`), and isn't asked
  again until the words change. And "butane" lists 1,2-epoxybutane before
  n-butane.
- **A column's flow specification cuts off its unit** (the worked examples,
  2026-12-24): "kmol/h" shows as "kmol/l" in `SpecsPart.svelte`'s row, its
  list too narrow beside the ×. Cosmetic, but it reads as another unit.
- **A shortcut column's design is easy to misread** (the worked examples,
  2026-12-24): its `Stages` leaves out a total condenser, which the column's
  form counts, while its `Feed stage` counts it, and nothing on the screen
  says so; the feed's stage shows as "13.000"; the relative volatilities
  behind it (`shortcut.alpha` in the report) aren't in the window; its form
  has two fields called "Of it, to the distillate"; and its refusal speaks of
  R/R_min where the form says "Reflux over the least".
- **A new flowsheet of water alone starts on Peng–Robinson** (the worked
  examples, 2026-12-24): the application could suggest IAPWS-95 there.
- **A boiling diagram's line shows its corners** (the worked examples,
  2026-12-25): the plot joins the traced points by straight lines
  (`chart.ts`), and ethanol–water's 45 at 1 bar are too few for how sharply
  the bubble line bends near pure water. The numbers are right. Trace that
  part finer, or draw a curve through the points.
- **The router's jog at an inlet** (M14 step 13): a line sometimes steps
  aside a cell just before its inlet where a straight run was free; the
  bend's cost doesn't see it. Cosmetic.

## Data

- **Measured LKP enthalpies, and Gross and Sadowski's AADs for three
  alkanes** (M12).
- **The mass-fraction basis beats D6's on four liquid sets** (M5b's
  transport): for the owner.
- **ChemSep's NRTL keeps ethanol–water's azeotrope under vacuum** (the
  worked examples, 2026-12-25): at 0.05 bar reflux has one at 89.3 mol%
  ethanol, where it's reported gone below 70 torr, 0.093 bar (a patent, US
  8101808, not yet held against measurements). At 1 atm it's 86.8 mol%
  against 89.1 measured. Nothing says that a pair's numbers may not hold
  far from the pressure they were fitted at.
- **PSRK's CO–CH₄ parameter:** 71.623 in 1991, 1.6233 in thermo and
  Clapeyron, unsettled (M12 step 0).

## Reports to make upstream

- **V:** the TOML parser's panic on a `\u` escape, and its endless loop on
  a key like `1-b` with no `=` (both fixed on V's `master`, above); `os.get_raw_line` reading a byte a call
  on Windows, `io.BufferedReader.read_line` holding a line back until the
  next, TOML's `token.Pos.pos` one past its value (M14 step 0); the TOML parser's
  digit-and-dash key swallowing what follows up to an `=`, its errors with no
  line, its leading commas, an Option field assigned `f() or { ...; none }`
  compiled to C that doesn't build (M14 step 2), an `or` block whose
  value is an error built with `[]` (tcc refuses its C, M14 step 4), and
  a smart-cast sum-type parameter interpolated inside an `or` block (its
  `str()` given the value for a pointer, tcc refuses its C, M14 step 8),
  and the compiler's own panic (`array.slice` in `transform_infix_expr`) on
  `service/basis_test.v` with an `assert` comparing two `or` blocks inside a
  `match` arm, not made again in a probe of that block alone (M14 step 8:
  to probe further before reporting); a smart-cast interface's field inside
  `${}`; a shared library's first call; `x = f() or { none }` making an
  Option that holds an empty error; `'''x'''` compiled to `''`.
- **DWSIM:** its two-inlet flash drum and silent unit failures (M4); four
  from its activity packages (M6 step 12); its water packages (M5a); its
  equilibrium reactor's 1-atm fugacities and its CSTR's unreacting vapour
  (M9); its LKP's one-sided kᵢⱼ and the ln φ that doesn't match its G, its
  PC-SAFT's 2006 k_B, its natural gas's failed bubble trace (M12).
- **thermo:** its flash at a vapour fraction (`dew` unbound), a hot gas
  labelled liquid (M9), its UNIQUAC dividing by xᵢ (M6).
- **teqp:** LKP's d₁, 0.155428e-4 for Lee and Kesler's 0.155488e-4 (M12).
- **ThermoC:** its stretch at constant T and its PC-SAFT run that never
  ends (CO₂–n-decane, M12).
- **The `iapws` package:** its densities at 640–647 K below a few hundred
  Pa, its region-3 mixtures, its (P, s) in the dome (M5a).
- **ChemSep:** its hydrogen row in `henrys_law.ipd` (M6).
- **SciPy:** `t.ppf` off by 1.2e-12 at ν = 1 (M8). **SymPy:** its LaTeX
  readers misread function calls (M9).
