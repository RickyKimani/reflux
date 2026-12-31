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

- **The command line solves a file whose array has a comma missing after a comment, and the
  application refuses it,** as `[1 # one` with `2]` below it (M16 step 14; the fuzz found it in
  two files of 48,000). V's parser reads it, TOML doesn't, and the service's scanner marks it as
  wrong. `flowsheet.check_text` could refuse it at its line, as it now does two keys on one.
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
- **A closed loop known where only part of it goes can fail** (M16 step 7, 2026-12-30): a
  two-stage fridge on propane and butane, its `[loop]` at the flash drum's liquid, stops on a
  singular matrix, since that liquid's own flow and make-up are the drum's to decide. The
  message says to name a stream that all of it goes through, and there it closes. What goes
  round could be given there and the drum's liquid torn beside it, without asking.
- **A specification that a temperature or a pressure less something is nothing** is refused
  at its answer (found in M16 step 8, 2026-12-30; there since v0.4.0): `product.T - 210 K = 0 K`
  is "off by -1.0 of its scale" at the right value, where `product.T = 210 K` is met. Its scale
  is its larger side, which goes to nothing with it. Flows, heats and enthalpies have a least
  one from what enters the block (`spec_scale`, `flowsheet/spec.v`). For T and P the terms of
  the difference, 210 K here, would do, and leave every other specification's scale as it is.
- **A Gibbs reactor can refuse a feed with a trace in it** (M16 step 1, 2026-12-29):
  methane with a millionth as much CO, at 900 K and 1 bar, finds its answer, and the
  check refuses it: the oxygen is out by 4 parts in 10⁹, where 10⁻¹² is asked. Of 1,890
  feeds of six species, 2 do so, and 25 of 3,810 of seven. The second way that step 1 added,
  with the rows written by the species there's most of, is only taken where the first
  doesn't converge. It could be taken here too (`solve`, `equilibrium/equilibrium.v`).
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
- **A rate with the square root of a pressure that's 0** (M13 step 3), hydrogen's in a feed
  with none, has an infinite slope there, and the CSTR and the PFR can't start on it.
  LHHW rates usually carry a term in √P. A PFR could take its first step from a trace.
- **The stability test misses a vapour just above where two liquids start to boil together** (M16
  step 12, 2026-12-30). Its trials start from Wilson's two phases and each pure one, and between two
  liquids the vapour's stationary point is reached from none of them until it's well below the plane:
  water and hexane at 10 bar on PR boil together at 417.06 K, and the two liquids pass as stable at
  417.2 K (the vapour's distance −0.003 RT by a scan) and not at 418.0. A PT flash starts from the
  feed and finds the vapour. What starts from the two liquids doesn't, a vessel in a run through time
  (`flash/holding.v`), so one may boil half a kelvin late. A trial between the phases there are, their
  mean say, would reach it.
- **A PT flash of two liquids next to their plait point can fail** (M16 step 14, 2026-12-31): n-heptane
  0.379 and benzene 0.621 with 0.1329 of DMF and 0.01338 of water, in mol/s at 20 °C and 1 atm on the NRTL of
  `testdata/flowsheets/extraction.toml`, stops with "the split did not converge in 200 steps". The
  two are nearly alike there and substitution crawls. An extractor asks the flash what everything
  fed comes to before it starts, so there it says it can't be told.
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

- **A petroleum cut's thermal conductivity** (M16 step 9, 2026-12-30; its viscosity and surface
  tension came in step 12). A report leaves it out with why. It needs a source we can read, and
  measured oils to be held to. So would the liquid's viscosity, 13 % off on average on compounds:
  no oil's own measured viscosity has been held to it.
- **A pipe that finds its flow from two pressures** (M16's plan, "Not in M16"). A specification does
  it, in a few solves of the pipe.
- **A two-phase pipe whose liquid holds much gas** (M16 step 12, 2026-12-30). M5b's D9 gives a liquid
  no viscosity where over a tenth of its moles are above their critical temperature, a crude full of
  methane at 200 bar say, so its pipe is refused with that reason.
- **Other distillation curves** (M16's D10): ASTM D1160 and D2887, a cut by its own mass or
  boiling range in place of equal volumes, and a density measured for each cut.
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
  matrices; FMI's model exchange, which waits for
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
- **A feed's form left by a click elsewhere drops what's typed** (found
  making its × keep it, 2026-12-25): another block or the empty diagram
  clicked, or the text shown, closes it (`diagram.svelte.ts`) with nothing
  said, where a unit's form has written each field as it was left. It could
  apply what's valid, as its × does, but what isn't has nowhere left to be
  said.
- **A new flowsheet of water alone starts on Peng–Robinson** (the worked
  examples, 2026-12-24): the application could suggest IAPWS-95 there.
- **A boiling diagram's line shows its corners** (the worked examples,
  2026-12-25): the plot joins the traced points by straight lines
  (`chart.ts`), and ethanol–water's 45 at 1 bar are too few for how sharply
  the bubble line bends near pure water. A gas's phase envelope shows them
  too, where its dew line turns back (2026-12-26). The numbers are right.
  Trace that part finer, or draw a curve through the points.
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
  which TOML 1.0 allows, though it takes `[a]` after `[a.b]` (M15 step 4); its TOML
  taking two keys on a line, `a = 1 b = 2`, in a table such as `[[model.pairs]]`, whose header
  has a dot, and an array with a comma missing after a comment (M16 step 14);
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
  0.59 m³ of 0.5 with a liquid (M13 step 15); its pipe's friction factor, Chen's fit with a
  power in the wrong place, Beggs and Brill's liquid velocity number divided by g twice, each
  step's loss taken at the pressure where it begins, and nothing taken from the enthalpy by
  the rise (M16 step 12, `flowsheet/pipe_dwsim_test.v`'s head has each one's size). Its repository was archived on
  2026-08-11, so there may be nobody to take them.
- **thermo:** its flash at a vapour fraction (`dew` unbound), a hot gas
  labelled liquid (M9), its UNIQUAC dividing by xᵢ (M6).
- **chemicals:** `interface.API10A32` says it returns N/m, and returns mN/m (M16 step 12).
- **teqp:** LKP's d₁, 0.155428e-4 for Lee and Kesler's 0.155488e-4 (M12).
- **ThermoC:** its stretch at constant T and its PC-SAFT run that never
  ends (CO₂–n-decane, M12).
- **The `iapws` package:** its densities at 640–647 K below a few hundred
  Pa, its region-3 mixtures, its (P, s) in the dome (M5a).
- **ChemSep:** its hydrogen row in `henrys_law.ipd` (M6).
- **SciPy:** `t.ppf` off by 1.2e-12 at ν = 1 (M8). **SymPy:** its LaTeX
  readers misread function calls (M9).
