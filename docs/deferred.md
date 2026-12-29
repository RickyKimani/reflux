# Deferred items and known bugs

Work that's been put off, and bugs that are known and not yet fixed, in
one place, so they can be picked up later. Each milestone's exit review
says what it carried forward; this file gathers them. Add an item when
something is carried forward, with where it came from; take it out in the
commit that does it.

Started on 2026-12-15 from the exit reviews of M3 to M12 and `CLAUDE.md`.
Items marked "the owner's" wait for his decision.

## Toolchain and CI

- **The application's screenshots on Linux** (M14 step 7): `ui/e2e` holds
  its screens to `e2e/screens/` on Windows alone, where they were made;
  Chrome on Linux draws the same fonts with other hinting. Goldens of
  Linux's own, or a looser comparison there, once CI runs the browser tests
  (step 16).
- **`affected.vsh` takes a lesson's picture for a test's data** (the lessons,
  2026-12-27): a test runs if it has a changed file's name in quotes, without its ending,
  and the pictures are called `product.png`, `unit.png`, `feed.png`. A change to the
  lessons runs 67 test files that read none of them. A `.png` or a `.pdf` could count by
  its whole name alone.
- **CI's compilers** (the owner set it aside): msvc passes 148 of 149 test
  files (`capi_test.v`'s `as` hits cl's C1026); CI's V is built
  unoptimised.

## Bugs and solver gaps

- **`reflux kinetics check` and `explain` refuse a flowsheet of format 4 or later**
  (the lessons, 2026-12-27; the user guide, 2026-12-28): "reactions need format 2
  or 3, not 9", so neither runs on `examples/hydrogen.toml`, `flame.toml` or
  anything the application writes. The application's Reactions says the same under
  "As reflux reads it", where the typeset rate should be; its balance, ΔH°, ΔG° and
  K don't go that way and are shown. `load_kinetics_text` (`flowsheet/reactions.v`)
  has the two formats typed in, where `load` reads reactions from any. A test on the
  newest format would have caught it.
- **A Gibbs reactor whose feed can't change is refused** (the user guide, 2026-12-28):
  methane and water with `inert = ["methane"]`, among CO, CO₂ and H₂, stops at "the
  constraints are singular where the species are: lu_factor…". The feed is the only
  mixture its elements allow, so it's the answer. With some hydrogen in the feed it
  solves, and gives the feed back. `active_rows` (`equilibrium/equilibrium.v`) drops a
  species that one element's row shows to be zero, and here the hydrogen's zero takes
  two rows together. The same with CO₂ in the feed.
- **An exchanger asked for the impossible can fail on a flash** (the user guide,
  2026-12-28): with the hot side in at 120 °C, a cold outlet at 130 °C is refused as a
  cross, the hot side at 164 K, but one at 200 °C as "the PH flash to H = …: no
  temperature from 10.0 K to 10000.0 K reaches it". An outlet asked to pass the other
  side's inlet could be refused as that, before anything's solved
  (`flowsheet/exchanger.v`).
- **A column asked for more product than its feeds** (the user guide, 2026-12-28): with
  `distillate.F` at 101 kmol/h of a feed of 100, 22 stages, it tries Newton on shorter
  and shorter columns, 17 s on a busy laptop, and refuses with some 2,500 characters
  that never say why. A product's flow above the feeds' total could be refused
  before the start (`columns/start.v`).
- **To watch: the window's page crashed three times** (the worked examples,
  2026-12-24 and 25): in headless Edge on the debug build, twice within 2.5 s
  of Lay out on the loop above, and once typing into a decanter's form, just
  opened again, with no Lay out. Not made again in eight more layouts of the
  loop, its heap at 35 MB, so the cause isn't known and may be the machine's.
- **`docs/column-robustness.md` is out of date** (M15 step 2, 2026-12-25). It was
  written in M7, and the sweep now writes four lines differently, on the old V
  and the new alike: three counts of which method solved a case, and one refusal's
  words. Every outcome is the same, 872 of 1,200 solved and 48 unexplained. Find
  which change since M7 did it, then write it again (two hours, one thread).
- **UV flashes on associating mixtures are slow** (M12's step 15): they step
  back through TV flashes that take long to fail. It's why `eos/flash_test.v`
  is the longest test, 47 minutes with its folder's others on the laptop. No
  unit uses UV yet.
- **`flash.uv` on cold liquids at or below 100 K** fails in its TV flash
  (M4; still carried after M12). No unit uses UV yet: fix it before one
  does.
- **`flash.pvf` in three phases on Peng–Robinson** (M13 step 0): a mixture that a
  PT flash splits in three at 331 K and 10 bar isn't found again from its P and
  vapour fraction ("no convergence in 50 steps"). `spike/m13/derivs three` shows it.
  Only NRTL's three phases have been tried by vapour fraction otherwise.
- **Recycles cooled by a fixed duty, with a purge under about 1%** (M13 step 5): of 100
  seeded loops whose gains are near 1, thirteen aren't found by any method from the start
  they're given, an empty recycle, all of this kind. Their recycle ends up hundreds of times
  the feed, and on the way there what a fixed duty condenses swings from nothing to
  everything. A start from the loop with a larger purge, moved to the one asked for, is
  the thing to try.
- **Broyden alone on a recycle that nearly vanishes** (M13 step 8): where all but a trace of a
  drum's feed boils, `method = "broyden"` can stop without an answer from an empty start, as
  it did in M8, and a spec whose bounds reach there fails with it. The other methods find it.
- **A recycle behind a pump, within another recycle, whose units refuse a low pressure** (M13
  step 8): its tear may begin at the feed's pressure, and a valve there set above it refuses
  the first pass, before `raise.v` can put it right. An `[estimate]` gets past it.
- **A change undone at once, in Reactions or the Solver section** (M13, from CI): they read the
  file 120 and 80 ms after a change, so one undone sooner is never read, and its field would keep
  what was typed. Nobody undoes so fast by hand. A unit's form reads its own change at once
  (`UnitEdit.run`), which would do here too.
- **A vessel started far from its state is refused more than it need be** (M13 step 11, from CI): of
  200 started hundreds of kelvins off, 33 are refused by every compiler and four more by some.
  Where one phase is too far, `halves()` in `flash/holding.v` starts from a vapour and a liquid
  of one composition. If the model has one root there, they're the same phase twice, the matrix
  is singular, and rounding decides what follows. To try: share each component by Wilson's K,
  scaled so that about half goes to each. A refusal, never a wrong answer, and a run's steps
  are far smaller.
- **A rate with the square root of a pressure that's 0** (M13 step 3), hydrogen's in a feed
  with none, has an infinite slope there, and the CSTR and the PFR can't start on it.
  LHHW rates usually carry a term in √P. A PFR could take its first step from a trace.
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
- **The committed figure** of M10a's exit script, drawn by hand.
- **Cascade control** (M13's D21): one controller moving another's set point. A
  controller moves only what the file gives a feed or a unit.
- **Columns through time** (M13's D19): their trays' liquid. A run refuses one.
- **From "Not in M13":** crude towers, pumparounds and side strippers, with their sparse
  matrices, which wait for the pseudo-components above; FMI's model exchange, which waits for
  M11's FMI; and optimising a start-up over time, which needs a large optimiser (D3).
- **From "Not in M14":** vulpi, macOS, code
  signing (the owner's), an updater.
- **The vulpi probe** (M14 step 0): the stub application's frontend under
  vulpi with its sidecar plugin, in a folder of its own with its own V
  (reflux's pinned 0.5.3, or newer), to measure what the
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
- **A splitter's third outlet can't be changed in its form** (found fixing
  the worked examples' bugs, 2026-12-25): with three outlets or more, one
  fraction changed leaves a sum that isn't 1, so the edit's refused (D5);
  another has to be cleared first. With two, the other takes what's left.
  The last one left blank could take the rest.
- **A feed's form left by a click elsewhere drops what's typed** (found
  making its × keep it, 2026-12-25): another block or the empty diagram
  clicked, or the text shown, closes it (`diagram.svelte.ts`) with nothing
  said, where a unit's form has written each field as it was left. It could
  apply what's valid, as its × does, but what isn't has nowhere left to be
  said.
- **A feed's fractions as percentages can't be edited in its form** (found
  with it): `methane = "50 %"` shows as 50 with no unit, which the form then
  refuses as not from 0 to 1, whatever was changed (`feedEntry` drops the
  unit); a vapour fraction as a percentage is refused as not a number. The
  text takes both.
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
  the bubble line bends near pure water. A gas's phase envelope shows them
  too, where its dew line turns back (2026-12-26). The numbers are right.
  Trace that part finer, or draw a curve through the points.
- **A refusal's numbers are in SI, whatever units are chosen** (the worked
  examples, 2026-12-26): with bar chosen, a drum at 110 bar on a feed at 100
  says "an outlet at 1.1e+07 Pa is above the lowest inlet, 1e+07 Pa". The
  units write their numbers into the message (`flowsheet/mixer.v` and the
  others), so neither the window nor the command line can change them: the
  error could carry them with their dimensions instead. They're written with every
  digit too (the user guide, 2026-12-28): a splitter's "333.33333333333337 mol/s, more
  than the 277.7777777777778 mol/s coming in", and "1e+06 Pa to 500000.0 Pa" from one
  compressor.
- **Models runs off its pane in a narrow window** (the user guide, 2026-12-28): at 1240 px
  wide, with the tree and the results shown, its form has 328 px. The choices of equation
  and α function keep their 240 and are cut off at the right, 60 px past the edge, with
  their arrows, and the pairs' last column is cut too. The `select`'s `min-width`
  (`ModelsDoc.svelte`) could give way, or the list of models narrow. At that width
  "4 components", beside the search in Components, wraps onto two lines.
- **A whole phase envelope sounds cut short** (the worked examples,
  2026-12-26): its plot says "ended: P back below the start's"
  (`ui/src/lib/runs.ts`, from `envelope/envelope.v`), which is how a complete
  one ends. The report has `complete`: give the reason only when it's false.
- **Lessons for the seven examples that have none** (`docs/lessons-plan.md`, D12),
  in this order, each for the owner to accept: `natural-gas`, `depropanizer` (with a
  specification), `co2-wash` (with a study), `water-butanol`, `methanol-plant` (with an
  optimisation), `steam-reformer`, `fuel-cell` (what it may cite is the owner's to
  say).
- **The router's jog at an inlet** (M14 step 13): a line sometimes steps
  aside a cell just before its inlet where a straight run was free; the
  bend's cost doesn't see it. Cosmetic.
- **The command line's optional features** (`cmdline/milestones.md`, C6 and
  C7): shell completion, Markdown or man pages made from the command tree,
  defaults from the environment, flags every command takes, and progress
  indicators. None is needed by what the commands do now.
- **The application's Linux packages on older distributions** (M15's plan): the `.deb`
  needs glibc 2.38 and the AppImage 2.43, where the command line and the wheel,
  built in `manylinux_2_28`, need 2.17. Its service could be built there too;
  the window's own part, over WebKitGTK, is untried.
- **The `.deb`'s `reflux` has no data of its own to find** (M15 step 11): it's in
  `/usr/bin` and its data in `/usr/lib/reflux`, so it runs in a terminal only
  with `REFLUX_DATA` set. Windows' installed copy needs nothing.
- **Smart App Control blocks what isn't signed** (M15 step 11): in Windows Sandbox, a
  fresh Windows with it on and no network, neither the command line nor Python itself
  would run, and both did once it was off. Whoever has it on may not be able to run reflux at all, which signing
  the releases would settle (the owner's, as above).
- **The installers carry the data's licences and no others** (M15 step 11): not
  reflux's own, nor those of what the window is built from (V and its
  collector, Tauri, Svelte, Monaco, elkjs and the rest). The command line's
  downloads and the wheels have theirs (`tools/downloads/NOTICES.txt`).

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
- **ChemSep's NRTL for water and ethyl acetate, in a decanter** (the user guide,
  2026-12-28): at 30 °C it puts 51 mol% water in the organic layer, where UNIFAC-LLE puts
  13. Its constants are DECHEMA's for boiling (volume 1/1a, p. 304), not for two liquids,
  and nothing says so. Neither is held against measurements yet. A decanter could warn
  where a pair's constants come from the bank.
- **PSRK's CO–CH₄ parameter:** 71.623 in 1991, 1.6233 in thermo and
  Clapeyron, unsettled (M12 step 0).

## Reports to make upstream

- **V:** its TOML reading `1e5x` as 100000 and `1e` as 0, and refusing
  `1x` and a whole number past 64 bits with no line (M15 step 2); its
  TOML refusing `[study.s]` after `[study.s.report]` ("already declared"),
  which TOML 1.0 allows, though it takes `[a]` after `[a.b]` (M15 step 4);
  `os.get_raw_line` reading a byte a call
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
  Option that holds an empty error; `'''x'''` compiled to `''`; a type test inside
  a `match` branch shared by two types of an interface, whose C casts through the
  first (M13 step 0).
- **DWSIM:** its two-inlet flash drum and silent unit failures (M4); four
  from its activity packages (M6 step 12); its water packages (M5a); its
  equilibrium reactor's 1-atm fugacities and its CSTR's unreacting vapour
  (M9); its LKP's one-sided kᵢⱼ and the ln φ that doesn't match its G, its
  PC-SAFT's 2006 k_B, its natural gas's failed bubble trace (M12); its dynamic
  vessel keeping H where a closed one keeps U, and its flash at a volume filling
  0.59 m³ of 0.5 with a liquid (M13 step 15). Its repository was archived on
  2026-08-11, so there may be nobody to take them.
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
