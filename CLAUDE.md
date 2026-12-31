# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What reflux is, and for whom

An open-source steady-state chemical process simulator in V. The aim is to
be faster and nicer to use than DWSIM. The README's "Why another simulator"
table lists the DWSIM problems that drive the design: the UI, stale docs,
DWSIM 10 not working, slow flowsheets and sensitivity runs, no NumPy in
scripting, and LHHW kinetics typed as text.

It's also how the owner learns V. He is a chemical-engineering student,
strong in thermodynamics, who knows Go. Explain V by contrast with Go, and
put lasting lessons in `docs/v-for-go.md`, checked by compiling a probe
before they're written. He works on Windows with nushell. His Go package
`C:\Users\Ricky\dev\zfactor` is a reference only: don't copy from it.

## Where things stand

Keep this section current: update it whenever a step is committed.

- **M0 to M4, M10a, M9, M8, M6, M5a, M5b, M7, M10b, M12, M14, M15 and M13 are done**
  and merged into `main` (PRs #1 to #8, #10, #11 with #12 for M5b, #14
  for M7, #15 for M10b, #16 for M12, #17 for M14, #20 and #22 for M15, #26 for M13), with one fix after M6
  (PR #9, below) and CI's 60-minute limit for every job (PR #13), raised to
  90 after M12 and back to 60 in M15's step 3 (below). M16 is being built
  (next), and M11 is left.
- **M16 (everyday gaps, known faults, a faster PC-SAFT) is being built,** on branch `m16`
  from `main` at `0c214e0`. Its plan,
  `docs/m16-plan.md`, was approved as drafted on 2026-12-29: criteria 1–13, decisions
  D1–D23, steps 0–19 in bundles A (0), B (1–6, faults and speed), C (7–8, closed
  loops), D (9–10, petroleum cuts), E (11–13, tray efficiencies, the pipe, the yield
  reactor), F (14, the extractor), G (15–19), ending in v0.14.0. Full tcc checks at B's
  end and G's.
  - **Step 0 is done and committed** (2026-12-29; `spike/m16/`, mockups in
    `reflux-extras/m16-forms`). It settles D9 and amends criterion 3, D6, D8, D10, D14, D22
    and step 2, all approved that day with the mockups. The installer, the updater and the
    uninstaller speak as other programs' do, the owner's word.
    - A fault in v0.13.0, for step 2: a feed warmed by its own product (a feed–effluent
      exchanger) isn't solved by any method, since a recycle starts empty and the exchanger
      refuses an empty side. One that passes both through until it can exchange solves it.
    - Closed loops close in 2 to 5 of Newton's iterations on M13's derivatives; the scaled
      matrix's least singular value says whether anything is left open.
    - Cuts: Kesler–Lee for Tc, Pc, ω and Cp, Riazi–Daubert 1987 for M. ChemSep's solver
      won't run an extractor. NSIS can draw the installer's window (`spike/m16/installer`).
  - **Bundle B (steps 1 to 6) is done and committed** (2026-12-29), its write-up in the plan ("Bundle B,
    written up"), D16 clarified. Its pull request, #28 from `m16`, stays open for the rest of M16 and
    merges once, at the milestone's end (D2 amended, the owner's word, 2026-12-30). CI passed on it. The full tcc
    check passed (247 test files, 53 minutes), as did Python 296, Vitest 1,750 and the browser tests 88.
    - Faults: `reflux kinetics` and fits read any format; a Gibbs feed that can't change is its own
      answer; a vessel's second start is two different phases; a feed warmed by its own product solves
      (`flowsheet/stand.v`: a unit on a recycle may name what stands in for it till the tears settle,
      and no answer has one); a column is held to its feeds before it's solved.
    - **Every amount in a message is written by `quantity.said(si, .dimension)`,** never `${x} Pa`: the
      service reads them back (`quantity.amounts`) to show them in the units chosen.
    - PC-SAFT and CPA: T and n's part once a volume function (`SaftMix`, `CpaMix`), the gradient by hand
      over a number or a `numeric.Jet`, swept for the second derivatives (`eos/gradient.v`). A PC-SAFT
      flash takes 1.05 times FeOS's time, 7.9 times faster than before, CPA's 11, an envelope 6.8. M12's
      hyper-duals stay as the tests' second opinion (`eos/hyper.v`).
    - Each build writes the installers' `THIRD-PARTY-LICENSES.txt` (`ui/tools/licences.ts`): a new library
      under a licence it hasn't agreed to stops the build, by name.
    - Planted mistakes: V 145 (121 caught, 6 after tests, 10 whose code went, 8 explained); Stryker 422
      (14 explained). 40 flowsheets against v0.13.0: the same bits but `cpa_decanter`'s, the one golden
      whose numbers moved (four more in their notes' words); the slowest 1.07 times its time.
  - **Bundle C (steps 7 and 8, closed loops) is done and committed** (2026-12-30), its write-up in the
    plan ("Bundle C, written up"), D5 and D6 clarified, approved the same day. File format 11
    (`[loop.NAME]`), report format 10 (`loops`).
    - `flowsheet/loops.v` finds the loops nothing feeds (`Flowsheet.nets`, an exchanger's sides apart by
      `Paths`) and each one's first guesses; `closed.v` closes them by Newton on P and h, what goes round
      held, and refuses one left open by its least singular value (`firmness`, below 1e-4). With a spec
      Newton can't meet, the value is looked for with the loop closed at each. `service/loops.v` keeps a
      `[loop]` with its streams as the diagram is edited.
    - `fridge`, `chiller`, `cascade` and `steam_cycle` are the four new goldens; each is held to itself
      drawn as a line in `flowsheet/closed_test.v`.
    - Python writes one by `loop()`; the rest from Python is step 15's, the application's forms step 16's.
    - **To plant mistakes, compile them all into one copy** of the tree, each switched on by an environment
      variable: a build takes a minute and a half, and a hundred of them hours. 134 planted: 73 caught, 49
      after tests, 10 whose code went, 2 explained.
    - Checked: 134 V test files by `affected.vsh`, Python 312, Vitest 1,750, the browser tests 88, the lessons 18.
    - **For step 19:** an optimised build is 5 to 15% slower on some flowsheets, since the program outgrew
      gcc's limit on inlining; with it raised, v0.13.0's time again (the plan's "Speed").
  - **Bundle D (steps 9 and 10, petroleum cuts) is done and committed** (2026-12-30), its write-up
    in the plan ("Bundle D, written up"), D8 to D11 clarified and M7's D7 added to, approved the same
    day. In file format 11 and report format 10 still.
    - `components/petroleum.v` makes a cut a compound's `Record` (ids.cas `cut:NAME`), `assay.v` cuts a
      curve up; `flowsheet/petroleum.v` reads `[cut.NAME]` and `[assay.NAME]`. Nothing after knows a cut
      from a compound, but `Record.is_cut()` for a refusal's words: say a compound by `Record.called()`.
    - A curve's name stands for its cuts (`Spread`) in every table by component, pair and expression. Read a
      table by component with `Section.by_component`, a component's name by `species`, and what a name stands
      for by `stands_for`; `Loaded.placed` has a key's cuts and their shares for the derivatives.
    - `Loaded.with` reads the whole file again for a cut's number (`read_again`), and `slopes` leaves its
      derivatives to whole solves differenced.
    - A column with one end that nothing solves is led to its spec from an easier one
      (`columns/continuation.v`, `from_an_easier_spec`); every earlier answer keeps its bits.
    - `tools/gen_m16_cuts.py` (DWSIM, mpmath, seconds) writes `testdata/m16_cuts.json`. Goldens
      `oil_absorber` (Seader's 10.4 and 10.8 on an oil of ours) and `naphtha_stabiliser`.
    - 147 planted: 118 caught, 21 after tests, 3 whose code went, 5 explained.
    - Checked: 167 V test files by `affected.vsh`, Python 320, Vitest 1,750, the browser tests 88, the lessons 18.
      By hand, `v test` wants `VTEST_TIMEOUT=5400` for `service/edit_test.v` and `capi/flowsheet_test.v` now too.
  - **Bundle E (steps 11 to 13: tray efficiencies, the pipe, the yield reactor) is done and committed**
    (2026-12-31), its write-up in the plan ("Bundle E, written up"), D11 amended (a cut's estimated
    viscosity and surface tension, approved on 2026-12-30), D13 and D15 clarified. In file format 11 and
    report format 10 still.
    - `columns`: `Config.efficiency` and `.efficiencies`, Murphree's on the vapour; a tray at 100% keeps its old
      equation to the bit. Solved with perfect trays first (`columns/continuation.v`, `from_perfect_trays`).
    - `flowsheet/pipe.v` over the new `hydraulics` module, integrated by `dopri5` or `rodas4`. The state along
      it is `flash.Following`'s (`flash/following.v`): only the phase nearest to appearing is looked for, each
      place kept is proved, and the outlet is confirmed by a PT flash of its own. `transport/oil.v` has a cut's
      estimates.
    - `reactors/yield.v` keeps mass alone, so a balance over it is mass's (`flowsheet/solve.v`,
      `dynamics/run.v`); with a cut made or used it needs a `heat_of_reaction`.
    - In a run through time, what isn't `Differentiable` before a valve is solved by its values
      (`dynamics/motion.v`, `by_values`), and differenced by two solves, not four (`Moving.once`). A run with a pipe
      is slow: half an hour with two changes in it takes 38 s, ten quiet minutes 2.
    - Found, and in v0.13.0 too: the stability test misses the vapour within half a kelvin above where two
      liquids start to boil (deferred.md).
    - Goldens `cracker` and `real_trays`. The application draws the two new types as a plain box, and their forms
      are step 16's (`waiting` in `ui/test/unitform.test.ts`).
    - A pipe with over 100 transfer units is `rodas4`'s from the start, a trickle is given 1e9 at most, and it
      gives up after 1,000 steps (`pipe_units`, `pipe_units_most`, `pipe_most`).
    - 227 planted: 158 caught, 48 after tests, 2 whose code went, 19 explained; Stryker 26, all caught.
    - Checked: 219 V test files by `affected.vsh`, Python 328, Vitest 1,751, the browser tests 88, the lessons 18.
  - **Bundle F (step 14, the extractor) is done and committed** (2026-12-31), its write-up in the plan ("Bundle F,
    written up"), D14 amended in step 14, approved the same day. In file format 11 and report format 10 still.
    - `columns/extractor.v`: a column's stages with `Config.up = .liquid` and `Config.held` for a T held; its own start
      (the two liquids everything makes together), steps (a factor of five a flow, no line search) and way in from
      more solvent (`led`). Two liquids together aren't enough: stage 1's may become one first (`Mixes`), and
      Newton finds the trivial answer, one liquid twice, very easily (`led_alike`).
    - A fault in v0.13.0, fixed: a column's derivatives by a component it isn't fed yet were lost in rounding in a
      liquid far from ideal (`scales_up` in `columns/tangents.v`).
    - Golden `extraction`; the application has its plot, and step 16 its form, symbol and place in the palette.
    - `flowsheet.check_text` refuses a second key on a line, which V's TOML reads in tables such as `[[model.pairs]]`
      (in v0.13.0 too). Left, in deferred.md: an array with a comma missing after a comment.
    - 138 planted: 107 caught, 22 after tests, 7 whose code went, 2 explained; Stryker 129, 4 explained.
    - Checked: 147 V test files by `affected.vsh`, Python 332, Vitest 1,756, the browser tests 89, the lessons 18.
- **M13 (Newton on whole flowsheets, data reconciliation, dynamics) is done,** merged in PR #26
  (`d353d09`), 0.13.0's entry dated 2026-12-29, its exit review at the end of its plan; built on
  branch `m13` from `main` at `9ad9435`. Its plan, `docs/m13-plan.md`, was approved on
  2026-12-27: one milestone by the owner's word, criteria 1–15, decisions D1–D23, steps
  0–19 in bundles A (0), B (1–4), C (5–8), D (9–10), E (11–15), F (16–19), ending in
  v0.13.0. No IPOPT, KLU or SUNDIALS (the plan's "Does it need IPOPT?").
  - **Step 0 is done** (2026-12-27; `spike/m13/`, mockups in `reflux-extras/m13-forms`),
    D13, D17, D20 and D21 amended, D23 settled, all approved that day.
  - **Bundle B (steps 1–4) is done and committed** (2026-12-28): every unit's exact
    derivatives, `flash/derivs.v` and a `tangents.v` in each module of units. An answer's
    `Tangent` is each flow, P and F·h, a column for each thing that moves. A unit with none
    is differenced alone (`flowsheet/differences.v`).
  - **Bundle C (steps 5–8) is done and committed** (2026-12-28). D9, D10, D11 and M4's D8
    amended and D12 settled (no infeasible path), approved the same day.
    - `flowsheet/newton.v` (`method = "newton"`, file format 10; the ammonia loop in 5
      passes, 52 by default), `carry.v` (the chain rule), `slopes.v` (`Loaded.slopes`, any
      expression's derivatives by any input). A slow Wegstein hands over to Newton. Studies'
      derivatives (their report format 2) and optimisations' gradients are exact.
    - A fault in v0.4.0 to v0.12.0, fixed in `flowsheet/raise.v`: a recycle that sets no
      pressure of its own kept a neighbour's lower one, and said nothing.
    - The full tcc check: 231 test files in 65 minutes. Python 272, the lessons right,
      no default solve over 10% slower. Planted mistakes: B 252, 229 caught, 19 after
      tests, 4 whose code went; C 113, 60 caught, 39 after tests, 9 whose code went, 5
      explained.
    - All nineteen goldens written again: report format 9's number, `solved_by` and
      `iterations` alone. What 0.13.0's CHANGELOG entry must say is in the plan.
  - **Bundle D (steps 9 and 10, reconciliation) is done and committed** (2026-12-29), D13 clarified:
    `numeric.least_squares` within bounds, `study/reconcile.v`, `[reconcile.NAME]`, `reflux
    reconcile`. `tools/gen_m13_reconcile.py` writes its references. The full tcc check passed
    (234 test files, 93 minutes).
  - **Bundle E (steps 11 to 15, dynamics) is done and committed** (2026-12-29), D18 and D20 to D22 clarified.
    - `flash/holding.v`, a vessel's state from its amounts and U or H; the `dynamics` module; a
      drum or CSTR with a `volume`, a `tank`, a valve's `Kv` and `opening`,
      `[controller.NAME]`, `[dynamic.NAME]`; `reflux dynamic`, report format 1.
    - The paper's four examples, closed forms and DWSIM's vessel of gas (`tools/gen_m13_dwsim.py`):
      DWSIM keeps a closed vessel's H where it keeps its U, 5 K in three minutes.
  - **Bundle F (steps 16 to 19: Python, the application, speed, 0.13.0) is done and committed**
    (2026-12-29), D15 clarified. The owner approved the six decisions and what the application has
    beyond the mockups the same day. There's no 0.12.1: its fixes are in 0.13.0.
    - Python: a unit's own `jacobian`, held to differences; `derivatives()`, `run_reconcile()`,
      `run_dynamic()` over four C functions more, ABI 2 still.
    - The application: forms for a reconciliation, a run and a controller, controllers on the
      diagram (`lib/loops.ts`, held to `test/fixtures/loops.txt`), a run's plots and any moment
      of it (`lib/moments.ts`), the Solver section. `ui/tools/moments.mjs` writes their fixture.
    - Found in released versions and fixed: the diagram stopped following the flowsheet once a
      study's page had covered it, a file closed unsaved opened as it had been, a unit put on a
      product with a place was refused, Lay out just after an undo did nothing, a unit's form
      jumped across its unit as a line in it came or went, and names ran into the state marks.
    - Speed (`tools/gen_m13_bench.py`): 40 flowsheets by their own method at 1.00 times v0.12.0's
      time, the slowest 1.07; the ammonia loop's study with derivatives 37.9 s to 4.0, 0.22 by
      Newton; DWSIM's three minutes of a vessel 106 s against 0.05. Time a quick solve for 0.3 s
      a round and swap the order each round, or noise passes for 11%.
    - 0.13.0 everywhere. The lessons' PDFs name the version, so each release
      makes them again (`make.mjs --pictures`, `shrink.py`, `make.mjs`), keeping only the
      pictures whose window changed; the shipped examples stay format 9.
    - What CI found ("What CI found" in the plan): `flash/holding_test.v` held Windows' tcc's own
      count of states found (now the least of the compilers', 163), and a real loss of typing in
      v0.11.0 and v0.12.0 too: a field given back what the file has while more is typed in it. A
      text field that shows the file's value takes `use:shows={…}` (`lib/shows.ts`), never `value={…}`.
      It hears only a value that differs from the last one read, so a form reads its own change at once:
      one undone before it was read stayed in its field.
    - Checked: the full tcc check on E and F (245 test files, 99 minutes), Python 296, Vitest
      1,717, the browser tests 85 with the parity table, the built application's 4, the lessons
      18. Planted mistakes: E 246; F, V 234 (155 caught, 70 after tests, 5 whose code went, 4
      explained), Python 35 (10 after tests), Stryker 2,646 (40 explained).
- **M15 is done,** merged in PRs #20 (`23e1d90`) and #22 (`cc7a5df`), 0.12.0's entry dated
  2026-12-27. Its plan, `docs/m15-plan.md`, was approved on 2026-12-24, on branch
  `m15` (from `main` at `8d6f71d`). V upgraded, CI's slow
  jobs, forms for specs, studies and optimisations, the start page of
  drawings, five themes, and Python wheels with the command line as a
  download. Criteria 1–11, decisions D1–D19, steps 0–14 in bundles A (0), B
  (1–3, CI and V, with a full check and a pull request of its own), C (4–7,
  the forms), D (8–10), E (11–14).
  - **Step 0 is done** (2026-12-25), criterion 1 amended and approved. The
    new V, `weekly.2026.50` (`c5e0272`), moves no golden report on Windows or
    Linux; its patch is `reflux-extras/v-trial/reflux-fixes.patch`, for step
    2. V, the library and the command line build in `manylinux_2_28` and need
    only glibc 2.17.
  - **Step 1, the cache fix, is built and committed** (2026-12-25):
    `check.vsh` and `affected.vsh` pass `-nocache` to every build but Windows'
    tcc's. CI's run on it passed (51767010117): Ubuntu's tcc job 36.5 minutes,
    its compiling 55 where a run without the fix took 209. Left for step 3:
    Ubuntu's gcc 49, Windows' tcc 48 and gcc 73, against criterion 2's 45.
  - **Step 2, the new V, is built, committed and pushed** (2026-12-25): `.v-version` is
    `c5e0272` (0.5.3), and no answer moved: the goldens and both sweeps to the
    byte, 218 test files, 260 Python tests, no timing more than 10% slower.
    `check_text` refuses a number with something after it (`1x`, `1e5x`) at its
    line; `\u` escapes are read, and every writer escapes control characters;
    four workarounds gone. `v test` now stops a program after 300 s
    (`VTEST_TIMEOUT`) and builds a folder's tests into one. Planted mistakes
    37: 30 caught, 5 after tests were added, 2 whose code went. CI's first run
    on it (51804571221): every job under 45 minutes (Ubuntu 27 and 33, Windows
    27 and 39), one failure, `service/run_test.v`'s unsteady heap test, now in
    `bug-fixes`' form. Its second (51813799820) failed on a browser test's
    race ("a feed from the palette"), fixed in the test. Its third (51822666445)
    passed every job, the longest 33 minutes: three runs in a row under 45. The
    owner's installed V is the same one since 2026-12-27.
  - **Step 3, CI under its limit, is done and committed** (2026-12-25). D6
    amended, approved the same day: `eos/flash_test.v` isn't split, since the
    new V builds a module's test files into one program. V's module cache still
    slows Linux's builds and doesn't exist on Windows, so every build passes
    `-nocache`. The jobs' limit is 60 minutes again, a test program's 40 on CI
    and 90 in `check.vsh` and `affected.vsh`. Bundle B's full tcc check passed
    on the new V: 218 test files, 56 minutes, `eos`'s program 47 of them. CI's
    run on it passed (51839092138), the longest job 36 minutes: criterion 2 is
    met.
  - **`main` at `2dc9865` is merged into `m15`** (2026-12-25; PRs #18 and #19,
    written on the old V): conflicts in `study_command.v`,
    `service/edit_ops.v` and the notes, and `main_test.v`'s processors test
    put right. The full tcc check passed on the two together (219 test files),
    as did the Python tests (260), Vitest (952) and the browser tests (52).
    Merged in PR #20 (`23e1d90`, 2026-12-26).
  - **Bundle C (steps 4 to 7, the forms) is done and committed** (2026-12-26), its
    write-ups in the plan: specifications, studies and optimisations added,
    changed, run, renamed and removed without the text.
    - V: `service/forms.v` (`reflux/inputs`, `/variables`, `/expression`);
      `reflux/edit`'s `input` and `rename` for the three tables and a study's
      outputs; `Loaded.takes`, `inputs_of`, `Input.text_at`; a spec's messages
      in the units its range was given in.
    - UI: `components/plan/`, `VaryThis`, `plans.svelte.ts`, `lib/planform.ts`,
      `naming.ts`, `marks.ts`, `typing.ts`, `goto.ts`. A half-made one waits in the
      application, never in the file.
    - Found: a rename missed an optimisation's constraints and a study's
      sensitivities; V's TOML refuses a table after its own sub-tables
      (v-for-go).
    - Planted mistakes: V 80, 47 caught, 24 after tests, 8 whose code went, 1
      explained; Stryker 1,683, all but 5 caught.
    - Three V builds at once are the most this laptop's memory holds beside
      everything else (`VJOBS=3`).
  - **Bundle D (steps 8 to 10: the examples, the start page, the themes) is done and
    committed** (2026-12-26), its write-ups in the plan. Criterion 7 and D12 amended in step 8
    (twenty-five examples, not eight), approved the same day.
    - `examples/`: the owner's eighteen lessons and the approved eight, by level, each
      with what it does, what to look at and what to try at its top.
      `service/examples_test.v` solves each and writes `ui/src/lib/examples.json`, which
      the start page draws from (`REFLUX_UI_UPDATE=1` after changing one).
    - The start page: `lib/sketch.ts` and `Sketch` (a flowsheet drawn small),
      `StartPage`, `ExamplesDoc` (Help › Examples). A recent file's last result is kept
      with its text's fingerprint, and shown only while that's its text.
    - Seven themes, the system's and six of our own: each an entry in `settings.ts`, the
      six with 32 colours in `tokens.css`; `contrast.test.ts` reads the list. Plots export
      in Light. Windows' own contrast themes: `app.css`'s `forced-colors` block, and
      drawings in high contrast.
    - Found: the start page drew its flowsheets before its window showed anything, 0.2 s
      of the start (now after the first paint, `whenDrawn`; 1.81 s against M14's 1.76 in
      turns, though `speed.test.ts`'s median of three isn't steady on a busy laptop: step 13);
      a page whose scroll bar came and went for ever; a file's result lost when "found"
      where it was; under forced colours nothing showed what was selected.
    - Vitest 1,566, browser tests 69 (eighty pictures), 37 V test files by `affected.vsh`,
      the shell test on the built application. Planted mistakes: V 15, all caught; Stryker
      544, 31 through first, 3 explained; against the browser tests 37, 25 caught, 12 after
      tests. A timeout isn't a catch: one got through when it was run again.
    - Then what CI found in C and D (runs 51938582210 and 51961857740; "What CI found" in the
      plan). The worst is in v0.11.0 too: after a new flowsheet's first save, or a Save as,
      the editor reported its changes under the old address, so nothing written after was
      heard, solved or saved (`editor/host.ts`, `App.moveRuns`, `TextDoc`). A refused edit's
      error now has `data: {"key"}`, by which the forms place it. The browser tests can slow the
      service down (`late`, `slowSolves`), as CI's machines do. The whole suite run so found
      two more: a setup's lines asking of their expressions thousands of times
      (`Plans.once`), and Enter in a new feed's form lost before the compounds were known.
  - **Bundle E (steps 11 to 14: the downloads, the wheels, the checks, 0.12.0) is done**
    (2026-12-26), its write-ups and the exit review in the plan.
    - The data: `$REFLUX_DATA`, then `data` beside the program, then the source tree's
      (`components.data_root`); a wheel's are in `reflux/data/`, the Python package's to find.
    - `tools/downloads/`: `build.vsh` (gcc `-prod`, never fused; ten minutes), `pack.py` (the
      zip or `.tar.gz`, and the wheel), `try.sh` and `try.ps1` (on a machine with nothing else).
      CI's `downloads` and `try-downloads` jobs run them. `docs/install.md` is for the reader.
    - `.github/workflows/pypi.yml` uploads a tagged commit's wheels, started by hand, with no
      token: the owner sets up Trusted Publishing on PyPI first. The package is
      `reflux-sim` there (the owner's choice, 2026-12-26: `reflux` is taken), and still
      `import reflux`.
    - Windows Sandbox now starts with Smart App Control on, which offline blocks every unsigned
      program, reflux and Python too. `tools/sandbox/allow.ps1` turns it off inside the Sandbox
      alone (the owner's word, 2026-12-26); then the installer, the command line and the wheel all pass
      there. This app keeps its own copy of `AppData\Roaming`, which the Sandbox can't see: give
      `downloads.ps1` Python's real folder, under `AppData\Local\Packages\Claude_…\LocalCache\Roaming`.
    - The first paint is all the start waits for: what the start page draws besides words waits for
      it (`whenDrawn`), and Tauri's modules are asked for at once. A cold start is told apart from
      a warm one only by a trace from the browser's own start (`--trace-startup`).
    - Checked: the full tcc check (222 test files, 92 minutes), Python 271, Vitest 1,568, the browser
      tests 74, the built application's 4. The window opens in 1.90 s on a rested laptop, 2.4
      straight after heavy work, against 2 (M14's build, in turns: the same). Planted mistakes 25: 20
      caught, 4 after tests were added, 1 whose code went.
    - Committed and pushed at `4edb5da` (2026-12-27). CI's run on it passed (52019803073), all twelve
      jobs, the longest 34 minutes: the `downloads` jobs' first, both downloads tried on
      machines that have nothing else.
  - **`main` at `10d686d` is merged into `m15`** (2026-12-27; PR #21, the edits lost after a first
    save in v0.11.0, which m15 had fixed its own way too, and two more faults of Save as): one conflict,
    `App.moveRuns`, m15's side kept. Only the UI changed, so its tests ran and not the tcc check:
    Vitest 1,568, browser tests 78, the built application's 4. Four browser tests raced the clock and
    two failed on a busy laptop: Auto-solve sets no timer for a file whose last solve took over a
    second (a test sets `lastSolve`'s `ms` first), and `holding()` keeps the service's answers back
    till a test lets them go, where `late(ms)` guessed.
    Merged with steps 4 to 14 in PR #22. The GitHub release of v0.12.0 and the first
    upload to PyPI (`reflux-sim`) were both made on 2026-12-27, from `f5d48ef`.
- **The examples' lessons are in the repository** (2026-12-27; plan and exit review
  `docs/lessons-plan.md`, approved the same day, no version of its own): eighteen of the
  twenty-five examples have a write-up in `examples/lessons/`, a PDF each and the Typst,
  steps and pictures it's made from. Committed on 2026-12-27; merged in PR #23 (`9ad9435`).
  - `tools/lessons/make.mjs` solves each lesson's runs, compiles it, and with `--steps` does
    its steps in the window; CI does all of it in `ubuntu / package`. No answer of reflux's
    is typed: numbers are read from reports, a claim in words is a `sure`, and what reflux
    must refuse is in `refused`. **After a change that moves an answer, a refusal's words or
    a control's name, run it,** and put the lesson's words right.
  - The application has a Lesson link under an example that has one (Tauri's `opener`,
    allowed reflux's lessons alone), to the PDF at the window's own version: it leads
    somewhere from the next release on.
  - Still to write, one at a time, each for the owner to accept (D12, `docs/deferred.md`): the
    other seven. The originals stay in `reflux-extras/examples`, out of date from now on.
- **Bugs from the worked examples** (2026-12-25, the owner's "fix/triage
  bugs"; branch `bug-fixes`, merged in PR #19, `2dc9865`): eleven of
  `docs/deferred.md`'s, found writing sixteen lessons in `reflux-extras`.
  - V: the whole's balance allowed row by row what the tears leave open (an
    element's row Σ|cᵢ|·gapᵢ: an ammonia loop's converged answers were
    refused); a Wegstein too slow for its passes hands them to Broyden
    halfway, if it has 40 or more (M4's D7 amended, approved on
    2026-12-25); a product joined to an inlet loses its `at`
    (`service/edit.v`, `free_ends`); the compound search's nearest name first;
    `quantity.ratio` refuses min_i64; `run_test.v`'s heap test reads the
    least of sixteen.
  - UI: F5, Ctrl+S and closing a form or file write what's typed first; a
    form's changes are read as they're made (`UnitEdit`: a closed form's
    deriveds are frozen), so none is lost however fast; a refused choice goes
    back; a line joins ring to ring; units and model families shown whole; a
    failed search asked again.
  - Found besides: a column's specification changed twice at once lost the
    second change (`columnform.ts`: a draft now remembers all it replaces);
    F5, or a study's Ctrl+F5, pressed during one of Auto-solve's solves was
    dropped with what was typed (`App.clear`: it waits, or takes that solve
    as its own), and Auto-solve solved a text F5 had just solved again; a
    splitter of three outlets can't have one fraction changed (deferred.md).
  - Planted mistakes: V 23, 16 caught, 5 after tests were added, 1 whose
    code went, 1 explained; UI 42, 34 caught, 7 after tests, 1 whose code
    went; Stryker 152, 147 caught, 1 after a test, 4 explained.
  - Then the owner's answers of 2026-12-25: Esc in a unit's field puts back
    what was there, as it did, and says so; a feed's form closed by its ×
    keeps what's typed, or stays open to be put right (`feedTyped` tells it
    from the form as it opened, not from what it would write: a file's
    `"50 %"` was a change nobody made). Planted 21 more, 15 caught, 3 after
    tests, 3 whose code went; Stryker 33, 27 caught, 1 after a test, 5
    explained.
  - The full tcc check passed (218 test files, 69 minutes), as did
    `tools/python.vsh test` (260), Vitest (952) and the browser tests (52);
    no golden moved. No CHANGELOG entry yet: its version is the owner's to
    choose.
  - PR #19. CI's first push run (51817341601) failed Ubuntu's package job on
    a browser test's race ("a feed from the palette"), as `main` and `m15`
    had: fixed in the test, word for word as `m15`'s `2265c0f`.
- **M14 (the UI) is done,** merged in PR #17 (`3444f36`, 2026-12-24, every
  job passing on its last commit, `a278aa4`), 0.11.0's entry dated the same
  day. Below, its record as it was built.
- **M14 (the UI) is planned and approved:** `docs/m14-plan.md`, drafted
  and approved as drafted on 2026-12-15, on branch `m14-ui` (from `main`
  at `ad86a9e`), committed with step 0 and steps 1–4 (2026-12-15). Criteria 1–14, decisions D1–D22,
  steps 0–18 in bundles A (0, spikes and the design system), B (1–6,
  `reflux serve` in a new `service` module; `flowsheet` and `study` gain
  progress and cancelling), C (7–10, the application's shell, editor,
  results and plots in `ui/`), D (11–14, the diagram), E (15–18,
  end-to-end tests, packaging, speed, v0.11.0). Full tcc checks at B's
  end and at E's if V changed after B (D20).
  - The approval settled D1 (one milestone, not M14a and M14b) and D6
    (the layout in the flowsheet file, a `[diagram]` table in grid cells,
    file format 9).
  - Tauri 2 now, vulpi later (D2): only `ui/src/shell.ts` touches Tauri.
    reflux is a sidecar, `reflux serve`, JSON-RPC over stdio with LSP's
    editor methods (D3, D4). The text is the model: diagram edits are
    text edits reflux computes, keeping every other byte (D5).
  - The design system (`docs/ui-design.md`, D8) was approved on
    2026-12-15, with plots as documents. The owner then asked for the
    layout to be measured against the best engineering software, reflux
    its own yet easy to find one's way in, and models, components,
    reactions and their sets as easy to change as in DWSIM. The review
    (`ui-design.md`'s "How it compares", the basis editors; screens in
    `spike/m14/design/`) amends D8, D17, criteria 3, 7 and 11 and steps
    3, 4, 7–10 ("Amended in step 0"), approved as amended on
    2026-12-15, so bundle C waits on nothing of the design.
  - Step 0's spikes are done but DWSIM's application timed by hand,
    Linux's end-to-end driver and NSIS in Windows Sandbox. The vulpi
    probe is put off (the owner, 2026-12-15: vulpi is still an early
    adopter's release; a few weeks, `docs/deferred.md`).
  - **Bundle B, steps 1–6, done and committed** (steps 0–4 on
    2026-12-15, steps 5 and 6 on 2026-12-16); each step's touched tests
    and planted mistakes passed, write-ups in the plan; its full tcc check
    passed (D20: 213 test files, fmt, vet, build, smoke). CI passed on
    step 6's push, all four jobs (run 49808991709).
    - Step 1: `reflux serve`, the `service` module (framing, JSON-RPC,
      documents, the session). Step 2: spans and diagnostics, each
      refusal at its bytes. Step 3: semantic tokens, hover, completion,
      navigation, the basis queries (`reflux/compounds`, `/model`,
      `/reaction`).
    - Step 4: `reflux/edit` (add, remove, set with prune, rename,
      connect, move, flip, bends, compounds with their uses, pairs) as
      text edits on the original, and file format 9's `[diagram]`
      (`flowsheet/diagram.v`). D5 amended (an edit refused when the file
      loads and wouldn't), approved on 2026-12-15. Every kind of edit on
      every golden flowsheet; 69 planted mistakes, 52 caught, 15 after
      tests were added, 1 whose code went, 1 explained. Found: an `or`
      block yielding an error built with `[]` makes C tcc refuses
      (v-for-go).
    - Step 5: runs on the service's worker thread (`service/run.v`,
      `tables.v`: solve, study, optimize, fit, envelope, binary, water,
      kinetics, each `{report, tables}` in the session's units),
      `reflux/progress`, `$/cancelRequest` (−32800 with what was done);
      D14's watchers (`flowsheet/watch.v`, `study/watch.v`,
      `envelope/stop.v`), the same bits watched or not; `--trace` as it
      happens (a joint block one table: 0.11.0's CHANGELOG). A cancel
      answered in 26–33 ms (a study), 5–12 ms (an envelope). Found: a
      stopped joint block fell into its nested retry; a point not made
      wasn't heard. 60 planted mistakes, 39 caught, 20 after tests were
      added, 1 explained. Fit, water and kinetics not cancellable once
      begun (deferred.md).
    - CI on steps 0–4's push (run 49628300702) failed both gcc jobs:
      `[diagram]` had no Python builder method. `Flowsheet.diagram()`,
      committed with step 5; `tools/python.vsh test` passed (259).
    - Step 6: `docs/service.md` (every method, error and operation);
      `ui/parity.json` (27 actions, each run's twin its command's
      `--json`, each edit's its edited text) and `parity_test.v` holding
      each pair byte for byte; `service.methods` gates dispatch; `reflux
      kinetics check --json` (for 0.11.0's CHANGELOG). Planted mistakes 29,
      28 caught, 1 after a test was added. `kinetics explain` at a state
      waits for step 8.
    - CI on step 5's push (run 49669168396) failed both Ubuntu jobs:
      `run_test.v` built `file:////home/…` from a Linux path. The
      service was right; five tests' URIs fixed in step 6, checked in WSL.
  - **Bundle C (steps 7–10, the application in `ui/`) is done and
    committed** (step 7 on 2026-12-16, step 8 on 2026-12-17, steps 9 and
    10 on 2026-12-22). Step 7 changed no V, so no tcc check (D20, the
    owner's word: bundle C has none unless it touches V); steps 8 to 10
    changed V (the service), so bundle E's full check covers them, their
    touched tests run here.
    - Step 7: `ui/`, Svelte 5, TypeScript, Vite, Tauri 2 (`src-tauri/`, the
      template and the sidecar `reflux serve`), pinned (Node 24.22.1, pnpm
      10.11.1, Rust 1.100.0); `src/shell.ts` (Tauri's half and a browser's
      over `tools/bridge.ts`), `src/lib/` (the service's life, the tree,
      problems, tabs, files, settings, numbers), 16 components, the layout
      tokens. The text is a textarea until step 8; Solve and the stream
      table plain until step 9.
    - Checks (run from `ui/`): `pnpm check` (svelte-check), `pnpm lint`,
      `pnpm test` (Vitest, 184, the tree's golden `test/fixtures/trees.txt`
      and the tokens test among them), `pnpm e2e` (12 browser tests in
      Edge against `reflux serve`, four screens held on Windows to
      `e2e/screens/`, `REFLUX_UI_UPDATE=1` writes them),
      `node --test e2e/shell.test.ts` (the built app over WebView2's port,
      after `pnpm tauri build --debug --no-bundle`, 11 minutes the first
      time), `pnpm mutate` (StrykerJS on `src/lib`, 9 minutes).
    - CI gained a `ui` job (check, lint, Vitest) on both OSes, from step
      16; the browser tests join it there.
    - Found: a unit set changed while the service started was lost; two
      restarts could run at once; a failed solve called upstream units
      "failed before it" and its streams solved. Planted mistakes 1,359,
      1,326 caught, 33 explained.
    - Step 8: `ui/src/editor/` (Monaco 0.58.0, the one place it's
      imported), the Monarch grammars (`lib/code.ts`), the service's
      tokens, markers, hover, completion, definitions; the basis editors
      (Components, Models, Reactions with Temml's typeset rate, Units of
      measure), each change a `reflux/edit` applied as one minimal
      replacement (`lib/edits.ts`); unit sets of one's own (D12);
      `reflux/values`, `reflux/rates`, compounds' constants in the
      session's set, `kinetics explain --json`. D8 amended (five code
      colours, Noto Sans Math at 16 px, scrollbars shown), approved on 2026-12-23.
      Vitest 253, browser tests 16 (eight screens), 21 V test files pass.
    - Found in step 8: the grammar never left a key's value (Monarch
      tries no rule at a line's end), hidden by the service's tokens;
      `code.test.ts` now runs Monaco's own lexer in Node over a corpus
      held to `test/fixtures/tokens.txt`. Constants showed SI in a set of
      one's own. Planted mistakes: V 59, 50 caught, 6 after tests were
      added, 2 whose code went, 1 explained; Stryker 3,094, 3,025 caught,
      69 explained (step 7's 33 and 36 equivalent).
    - Then the owner's three commits (`41f23fb` dark-mode fields,
      `adaa7f8` Prettier, `812bf5f` the results pane hidden by Ctrl+J)
      and his eight notes on steps 7 and 8 (2026-12-17), written into the
      plan and approved as drafted on 2026-12-21: D8 amended (the basis in
      a pinned Simulation tab, Ctrl+Shift+,; the start page; the typeset
      equation), reaction types and sets kept in the application, not the
      file. Notes 2, 3, 6 and 8 built and committed (2026-12-21): the
      Simulation tab, Reactions (the equation typeset and edited in a
      table, New Conversion/Equilibrium/Kinetic, conversion reactors'
      steps, k's unit following the basis), the start page's recent table
      with the panes hidden, New unit set… in the toolbar; CI's ui job
      runs Prettier (the owner's). Note 5 waits for step 12, 4 deferred.
      Vitest 299, browser tests 18 (nine screens); Stryker 1,002, 114
      survived first, 14 explained. Found: a conversion step built on
      values a step behind (Components and Models to check, deferred.md).
    - Step 9: each run answers its command's `--csv` too, a solve's
      phase tables, an optimisation's and a fit's tables (`service/`);
      `lib/runs.ts`, the stream table by groups with Copy and Export
      CSV…, Convergence by block, Auto-solve (120 ms after a clean edit,
      a solve under a second), progress and Stop in the status bar,
      studies', optimisations' and fits' documents (`RunDoc`), the
      steam table (`WaterDoc`). Vitest 336, browser tests 22 (twelve
      screens). Planted mistakes: V 32, all caught, 1 after a test was
      added; Stryker 410, 44 survived first, 3 explained. Found: a wide
      table widened the window. Models' "Fit…" not built (a fit needs its
      own file and data: the owner's to decide, deferred.md).
    - CI on step 9's push (run 50993003418) failed Windows' ui job alone,
      at Prettier: the UI's sources checked out CRLF. `.gitattributes`
      now keeps `ui/**` sources LF (committed with step 10).
    - Step 10: plots. The service's tables for them (a solve's `profile`,
      `column` and `exchanger` tables; an envelope's `dew points` and
      `bubble points` split at its critical points, `marks`, `metastable
      points`; a binary's `azeotropes`); `lib/chart.ts` (d3-scale and
      d3-shape, pinned: scales, ticks, crosshair, zoom, labels placed by
      what crosses them), `lib/plots.ts` (each plot from the tables
      alone), `lib/exports.ts` (SVG, PNG), `Chart.svelte`,
      `PlotDoc.svelte`; the tree's Plots rows, the Plots tab and its
      preview, the inspector's links; an exchanger's T–Q a sixth plot.
      Criterion 8: each plot's CSV its command's report to the bit.
      Vitest 418, browser tests 25 (fifteen screens). Planted mistakes:
      V 39, 12 survived first, all caught after tests and one change (a
      critical point not said stable no longer marked unstable); Stryker
      1,028 then 907 all caught, `exports.ts` left to the browser tests;
      `runs.ts` 74 all caught. Found: an axis's ticks mixed forms;
      labels over marks and curves; a binary run named `||1 atm`. K(T)'s
      plot not built and an exported plot's font (deferred.md).
    - The owner's note (2026-12-22), for later (deferred.md): a button
      beside fields looks like a field; the green balance line is
      crammed. Fix by `docs/ui-design.md`'s own system.
  - **Bundle D (steps 11–14, the diagram) is done and committed**
    (2026-12-22), the four steps built together, with the owner's three
    notes made while it was built (flips both ways, a flowsheet opening in
    its diagram, the palette's drag). It changed V (the service), so
    bundle E's full check covers it, its touched tests run here. D6, D9
    and criterion 6 amended in steps 12 to 14, approved on 2026-12-22.
    Bundle E (steps 15–18) followed (below).
    - Step 11: `lib/symbols.ts`, the 19 unit types after ISO 10628, ports
      on whole cells, grown by their ports, flipped either way; Tools ›
      Unit symbols (`SymbolsDoc`); goldens `symbols.svg` and
      `symbols.txt`.
    - Step 12: `DiagramDoc.svelte`, `diagram.svelte.ts`, `lib/diagram.ts`:
      pan, zoom, select, grid, snapping, guides, align, distribute, nudge,
      keys, units coloured by state; no same-size (D9 as amended).
    - Step 13: `lib/route.ts` (A* on the grid: a cell 1, a bend 6, along
      another stream 8, a crossing 2), `lib/layout.ts` (elkjs 0.12.2's
      layered layout, pinned, loaded lazily); names kept off every line,
      block and name; golden `drawings.txt`, the 24 testdata flowsheets
      laid out, routed and named.
    - Step 14: edits on the diagram as `reflux/edit` (move, flip, delete,
      rename, insert, connect, the inspector's values), one undo history
      with the text; `reflux/flowsheet` (`service/diagram.v`); `flip` a
      word (D6 as amended); a flowsheet opens in its diagram, Ctrl+E its
      text; the palette by pointer events (Tauri's window keeps HTML5 drag
      and drop for file drops on Windows), seven types insertable, twelve
      shown disabled with why (deferred.md).
    - Vitest 609, browser tests 28 (eighteen screens), Python 260. The
      router's lines against a plain Dijkstra on 150 seeded cases: 638,
      each the least cost. Found: the palette's drag, names over lines, a
      fit before the panes settled, a flip refused after an undo (an edit
      now waits for a drawing of the text as it is), the inspector showing
      TOML's quotes. Planted mistakes: V 29, 28 caught, 1 whose code went;
      Stryker three runs, 75%, 88%, then 98% of 2,074, each survivor
      tested, its code gone, or explained (28).
  - **Bundle E (steps 15–18) is done and committed** (2026-12-24): M14 is
    built, its exit review at the end of its plan. The full tcc check
    (D20) passed: 216 test files in 65 minutes, fmt, vet, build and smoke
    (five test files first needed `v fmt -w`, line breaks alone). It
    covers every V change since step 8 (the service, open ports in
    `flowsheet`).
    - Step 15: `e2e/shell.test.ts`, the built application end to end
      (`e2e/driver.ts`: WebView2's port on Windows, tauri-driver on
      Linux); twenty screens light and dark; contrast (156 pairs, lowest
      4.59:1); every control by keyboard; the parity table through the
      window (the bridge's tap). D8 amended (push buttons, the balance line
      as a verdict), approved on 2026-12-23.
    - Step 16: CI's `package` job (NSIS, AppImage, `.deb`, each
      installed and driven; the Linux two in a bare `ubuntu:26.04`
      container), `.github/actions/setup-v`; `tools/sandbox/` (the
      installer, 7.63 MiB, installed offline in Windows Sandbox, solving
      in 333 ms); the Linux build driven in WSL. The package job runs first
      at the push.
    - The owner's five notes of 2026-12-23, built: the theme in Settings,
      units of measure in the Simulation tab alone, the layout on
      Ctrl+Shift+L, Auto-solve in the toolbar, and open ports (a unit
      dropped off a stream drawn with `""` ports, the solve refusing
      them: D5 amended, approved on 2026-12-23). D8 amended by the notes
      (each control in one place), approved on 2026-12-23. `brand/`, the
      open column logo, and the application's icons from it (the owner's
      choice, 2026-12-23), committed on their own at `a4f8880`.
    - Step 17: on the release build, window 1.78 s (target 2), open 276 ms
      (300), keystroke at 1,050 units 135 ms (150), table 20 ms (100),
      frames 55.6–56.7 a second (60, held at 55); DWSIM's application
      4.07 s, 4.17 s, first solve 1.25 s against 146 ms
      (`testdata/m14_bench.json`, `m14_dwsim_app.json`,
      benchmarks.md). Found and fixed: a 140 kB didChange a keystroke (now
      ranges), the tree built a dozen times a keystroke, the data read at
      the first check (now at `initialized`), elkjs's first layout and
      Monaco's chunk delaying the first paint (both after it), the bridge
      giving an old service's exit to the new. Planted mistakes: V 17, all
      caught (3 after tests); Stryker 80, all caught or explained.
    - Step 18: 0.11.0 in v.mod, the package and the application
      (`ui/test/version.test.ts` holds them), the nineteen goldens (only
      the version moved, named in the entry), README, roadmap, service.md,
      design.md, the exit review. Vitest 779, browser tests 30, the shell
      test, svelte-check, lint and Prettier all pass.
    - After step 18, the owner's note of 2026-12-23: a new flowsheet
      took no unit (its text never loaded: `load` wanted `[feed]` and a
      unit). From format 9 both may be left out, the solve refusing (D5
      amended, approved on 2026-12-23); the drawing says a file's first error, a
      drop on it a note. Touched tests pass; planted V 9, all caught.
    - Then the owner's choice of the two put to him: a Feed in the
      palette (`lib/feed.ts`, `FeedForm.svelte`), its name, T, P, flow
      and fractions typed in a form where it's dropped; on an open inlet,
      joined. A feed no unit takes now loads from format 9 (`fed` refuses
      its solve, after `graph`), marked at its name (D5 amended again,
      approved on 2026-12-23). Touched V tests pass; Vitest 794, browser tests 32
      (a twenty-first screen, the form). Planted V 13, 1 after a test;
      Stryker 220, 1 explained. Found: the plan had been pasted into
      itself by a replacement's `` $` ``, now whole.
    - D8 as amended in step 8, step 15 and after step 17 approved on
      2026-12-23; Models' "Fit…" deferred by the owner the same day
      (deferred.md). Criterion 4's reading of "agree" (never refuse what
      V reads, the same places in all it reads) approved the same day, for
      now; V's update, with the owner's merged fixes, is for later.
    - The owner's review of the application (2026-12-23; the plan's section
      of that name): someone who never opens the text can finish a
      flowsheet on the diagram. Four decisions agreed: a unit with settings
      missing saved in the file, only a solve refused (D5); all 19 types
      dropped and set up on the diagram in 0.11.0 (D9); Ctrl+Plus and
      Ctrl+Minus zoom the whole interface (D8); heat and work shown now,
      energy streams later. The plain fixes are built: the
      web view's keys, menu and autofill, the zoom, the grid, the
      selection, the tree's streams, "Not finished" for what's still to do
      (the service's `unfinished` findings), a file of fits checked as
      one. The designs (a unit's form at every click, the palette by name,
      right-click menus, the right pane as results, plots on request),
      mockups in `spike/m14/design/first_*.html`, were approved the same
      day, the diagram's toolbar keeping its alignment buttons (the
      mockups left them out).
    - The designs are built (2026-12-24; "The designs,
      built" in the plan). V: `flowsheet/lacks.v` (a unit's missing
      settings noted by the readers, format 9, the solve refused at the
      first), the service's findings with `data`, a solve's `energy` and
      `design` tables. UI: `lib/unitform.ts`, `columnform.ts`,
      `UnitForm` over `components/form/` (every key of all 19 types, held
      to the makers' by `service/unit_keys_test.v`), `Palette`,
      `ContextMenu`, `Inspector` as the results pane, `NewPlot`. Found:
      Delete removing the wrong unit (the hidden editor's caret chose
      another row); an edit made before Monaco had loaded couldn't be
      undone (`Doc.before` keeps those steps, and begins its history).
      Touched V tests pass; Vitest 919, browser tests 40 and the parity
      table (twenty-six screens), the shell test on the built Windows
      application. Planted: V 44, 1 whose code went; Stryker 11 explained of
      some 3,200. The full tcc check (D20) passed on 2026-12-24: 218 test
      files in 82 minutes, fmt, vet, build and smoke; `tools/python.vsh test`
      passed (260).
    - CI on its push (`910d0a6`, run 51538737599), the package job's first:
      browser tests and installers passed on both OSes. Fixed after it:
      `Cargo.lock` checked out CRLF (`.gitattributes`); Ubuntu 26.04's
      `webkitgtk-webdriver`; WebView2 taking no `WEBVIEW2_…` variable in an
      elevated process, as GitHub's runner is (the job sets its HKLM policy
      for `reflux-app.exe`); the shell test hanging once failed. PR #17
      opened after it (`8323d99`), the package job passing on both OSes; a
      browser test read a file half saved, fixed. Then the owner's "Make
      saves safe": `ui/src/lib/save.ts` (a new file renamed over the old),
      and on his word D2 amended for Rust of our own (2026-12-24):
      `ui/src-tauri/disk`, `flush` and `liken` (Windows' permissions), its
      tests `cargo test -p reflux-disk`. Found: `ReplaceFileW` leaves
      moments with no file under the name. And a list that opened
      under a still mouse took its row for the choice (`lib/pointer.ts`).
- **The command line's framework is done** (2026-12-25, merged in PR #18,
  `2738f84`): `cmdline`, C0 to C7 of
  `cmdline/milestones.md`, which has each one's status.
  - Every command is in `commands.v`'s tree, parsed by `cmdline.parse`, and
    run by its function in `handlers`, which takes the `Invocation`; the
    hand-written parsers are gone. `run()` alone decides statuses:
    the command's own, 2 for a `ParseError` (`inv.refuse` makes one), 1 for
    any other error.
  - Found, in v0.11.0: `reflux kinetics check F --json F` and `envelope`
    wrote their report over their input; `envelope F --json --stream`
    wrote a file called `--stream`. Both refused now.
  - `tools/executable.vsh` holds each reflux that `check.vsh` and
    `affected.vsh` build to its exit statuses, streams and colours.
  - What the next minor release's CHANGELOG entry must say is at the end of
    `cmdline/milestones.md` (the entry waits for its version).
  - Planted mistakes 94: 75 caught, 18 after tests were added, 1 whose code
    went.
- **CI's Ubuntu tcc job is too slow** (2026-12-15): on PR #16's run it was
  cancelled at the 60-minute limit with no test failing (47 minutes on the
  push run). The owner merged without rerunning it and raised the limit to
  90 for now; M15's steps 1 to 3 put it right (22 minutes). From the logs: `eos/flash_test.v`
  runs 20 minutes or more under Ubuntu's tcc (15 Windows' tcc, 3 Ubuntu's
  gcc), its UV flashes on associating mixtures stepping back through TV
  flashes that fail slowly (step 15's start; 553 s before it here), and
  Ubuntu's tcc compiles take 3.6 times Windows' (131 against 37 minutes of
  compiling summed).
- **M12 (advanced thermodynamics) is done,** merged in PR #16 (`6f17ae2`,
  2026-12-15; the PR run's Ubuntu tcc job cancelled at the limit, the push
  run's every job passed, run 49451631138), 0.10.0's entry dated on
  2026-12-15. Its plan:
  `docs/m12-plan.md`, drafted and approved as drafted on 2026-12-08, on
  branch `m12-thermo` (from `main` at `42caf80`). One milestone, not split
  (the owner's word), with related items grouped and as few full checks as
  can be (the owner's word: 70–90 minutes each, and they load the laptop).
  Criteria 1–14, decisions D1–D19, steps 0–18 in bundles A (0), B (1–5,
  `eos`: LKP, association, CPA, PC-SAFT), C (6–7, `mixing`: HV, MHV1,
  MHV2, WS, PSRK), D (8–11, `numeric.continuation` and `envelope`), E
  (12–18, the wiring, references, v0.10.0). New modules until E (D2), so
  one local full check, at E's end (D17).
  - D5, approved, corrects the roadmap. Lee and Kesler interpolate Z at
    the same (Tr, Pr), so LKP is a `PhaseModel`, not an F(T, V, n);
    teqp's and TREND's Helmholtz form is a different model.
  - **Bundle A (step 0) is done and committed** (2026-12-08; committed
    with the plan on 2026-12-09). Its write-up is in the plan.
    - `check.vsh` checks the tree's own top-level paths, never `.claude/`:
      172 test files, not 459. `--list` prints them. Its time is measured
      at bundle E's full check.
    - `tools/affected.vsh` runs what a change since BASE can reach; the
      new `affected` module decides. A change to `numeric` reaches 163 of
      173 test files, a new module its own alone. Planted mistakes 17: 13
      caught, 3 after tests were added, 1 whose code went.
    - The spikes are in `spike/m12/`. LKP's two forms agree in a gas and
      differ in a liquid by 1–10% in Z and 0.2–2.5 in ln φ; D5 kept,
      approved on 2026-12-08. DWSIM's LKP is Lee and Kesler's form.
    - Found: teqp's LKP has d₁ 0.155428e-4, from Plöcker's Table A-I,
      which misprints Lee and Kesler's 0.155488e-4 (a report to make).
    - PC-SAFT: thermo's solvers find the stable root at all 27,456 fluid
      states of the 96 compounds. They miss only below 0.15–0.25 Tc, in
      the solid. D6 is amended to a floor in T, no split, approved on
      2026-12-08.
    - Association: a warm X halves a liquid's Newton iterations.
    - Data: FeOS's files (Apache-2.0), Clapeyron's CSVs (MIT) and thermo's
      PSRK table (MIT). thermo's PSRK has no fugacities.
    - ThermoC's `crit2` runs with DWSIM's folder as its working directory.
    - The papers: the owner fetched 15 through his university
      (2026-12-08; kept out of the repository), each table read from text
      and image ("The papers" in step 0's write-up). Plöcker's kᵢⱼ are
      Clapeyron's, all 142 (DWSIM's `lkp_ip.dat` differs in 13). Gross and
      Sadowski's are FeOS's. CPA's come from the papers alone: Clapeyron's
      CSVs match only water. PSRK is thermo's table but three values
      rounded and CO–CH₄ (71.623 in 1991, 1.6233 in thermo and Clapeyron),
      unsettled. D10 amended, approved on 2026-12-08: MHV2's q₂ is −0.0047.
      Esper et al. 2023's supporting information (the owner's) is FeOS's
      `esper2023.json` record for record. Its CSV swaps na and nb, and it
      has each fit's T ranges; 39 of the 339 non-polar sit on a bound.
      D7 amended, approved on 2026-12-08: Gross and Sadowski's first,
      then Esper's for the 339 without a dipole; the 160 dipolar
      refused.
  - **Bundle B (steps 1–5) is done and committed** (2026-12-09), with no
    full check (D17): the new `eos` module, its write-ups in the plan.
    D5 amended (LKP's two fluids on one branch), criteria 3 and 4
    amended, the PC-SAFT floor at 0.35 Tc: all approved on 2026-12-09.
    - Step 1: `eos/bwr.v`, `eos/lkp.v` (LKP as a `PhaseModel`), Lee and
      Kesler's printed tables (`gen_m12_lk_tables.py`, the owner's PDF)
      and mpmath's model (`gen_m12_lkp.py`).
    - Step 2: `eos/hd.v` (hyper-duals: every derivative exact) and
      `eos/association.v` (Michelsen and Hendriks' Q; X scaled Newton;
      one LU for X's derivatives); mpmath to 2.6e-14.
    - Step 3: `eos/cpa.v`; mpmath 8.1e-14, teqp's pure fluids 1.0e-13,
      its mixtures 5.5e-11 (its own X); floor 0.15 Tc.
    - Step 4: `eos/pcsaft.v`; mpmath 6.0e-14, teqp 5.2e-15, FeOS 7.2e-9
      (its longer universal constants; on them 1.0e-13); floor 0.35 Tc
      from `spike/m12/pcsaft_floor.v` over 356 compounds.
    - Step 5: `eos/flash_test.v`, every model through every flash, each
      answer checked from scratch, criterion 6's battery; a sample by
      default (4 min under tcc), `REFLUX_EOS_SWEEP=1` the sweep (6 min
      under `-cc gcc -cflags -O2`), outcomes as limits. Found: LKP's
      mixed-branch Z = −0.03 (fixed); `v -prod test` drops asserts.
    - For bundle E, in `flash`: a trial phase with no state taken as
      absent; UV's search past two liquids.
    - Planted mistakes 150: 130 caught, 9 after tests were added, 3
      whose code went, 8 explained.
  - **Bundle C (steps 6–7) is done and committed** (2026-12-09), with no
    full check (D17): the new `mixing` module, its write-ups in the plan.
    Criterion 5 amended in steps 6 and 7, approved on 2026-12-09.
    - Step 6: `mixing/ge_cubic.v` (`GeCubic`: HV, MHV1, MHV2,
      Wong–Sandler, PSRK; B and Q with exact T and n derivatives),
      `residual.v` (F from them); mpmath (`gen_m12_mixing.py`) to 4.2e-14;
      HV's limit 3.8e-10 of gᴱ, MHV's identity 9.9e-15 (its error a
      number that can't grow), WS's B₂ 3.3e-13; `mixing/flash_test.v`,
      every flash on HV, MHV1, MHV2, PSRK, 16 UV refusals (`flash`'s).
    - Step 7: PSRK, `gen_m12_psrk.py`'s table against the papers;
      thermo's PSRK to 2.6e-15 on thermo's A₁ (ln(1.1/2.1) unrounded;
      the printed −0.64663, D11's, moves a·α 5.6e-7).
    - Wong–Sandler's B depends on T, which `Model.min_volume(n)` can't
      say: no state for the solvers until bundle E's contract change (D3;
      proposed `min_volume_at(t, n)`).
    - Found: the PSRK generator's hand-numbered gases (nitrogen as SO₂);
      fixed, both fixtures regenerated.
    - For bundle E, in `flash`: UV's TV flash on a compressed liquid one
      ulp from the state's T (M4's carried UV).
    - Planted mistakes 82: 77 caught, 4 after tests were added, 1 whose
      code went.
  - **CI on bundle C's push failed** (run 48397552773): `mixing/flash_test.v`'s
    UV sample state, a compressed liquid at 300 K whose TV flash one ulp
    below T meets its 1e-10 or not by the compiler's rounding (Ubuntu's
    gcc and tcc, Windows' gcc). Held refused-or-answered in the sample,
    the sweep's HV and MHV1 one refusal more; committed (2026-12-10) on
    its own, before bundle D.
  - **Bundle D (steps 8–11) is done and committed** (2026-12-09 to
    12-10; committed and pushed with the CI fix), with no full check (D17): `numeric.continuation` and the new
    `envelope` module, write-ups in the plan. D13 and criteria 7, 8 and 9
    amended, approved on 2026-12-10: the spinodal traced from
    scans; a `PhaseModel`'s critical point by interpolation on its
    envelope (Newton there singular, the trivial solution meeting it);
    ThermoC, DWSIM's and measured envelopes and ThermoML's azeotropes to
    step 16.
    - Step 8: `numeric/continuation/` (D12: Michelsen's local
      parametrisation, a Hermite predictor, steps by Newton and the
      predictor's error, events by Illinois); counts held.
    - Step 9: `envelope/critical.v` (Heidemann and Khalil in Michelsen's
      form, the spinodal traced, C's jumps where eigenvalues cross
      filtered), `eigen.v`; `gen_m12_critical.py`,
      `testdata/m12_critical.json` (teqp's PR and PC-SAFT): pure 1.7e-13,
      curves 7.4e-13 in T; unstable points marked.
    - Step 10: `envelope.v` (Michelsen's envelope through the critical
      point, 1.2e-9 from Heidemann and Khalil's for methane–ethane, 2.5e-8
      for a natural gas; extrema offsets 1e-10; metastable points),
      `saturation.v` (Psat from F to within 1e-14 of the model's Tc, and
      to 1e-158 Pa; the line to its critical point).
    - Step 11: `binary.v` (P–x–y and T–x–y, azeotropes by `azeotrope_t`
      and `_p` to 2e-14 in x, splits, critical ends) on NRTL and PSRK.
    - Planted mistakes 128: 98 caught, 14 after tests were added, 1 whose
      code went, 15 explained.
  - **Bundle E (steps 12–18) is done, committed and pushed** (2026-12-10
    to 12-14; committed on 2026-12-15): M12 is finished, its exit review at the end of its plan. D3
    amended in step 12 and D16 in step 14, approved on 2026-12-15.
    - Step 12: `data/parameters/` (`gen_m12_parameters.py`: PC-SAFT 356
      compounds, CPA 35, LKP's 142 pairs, PSRK 580), `components/eos.v`
      (`Database.lkp`, `.cpa`, `.pcsaft`, `.ge_cubic`, `.psrk`),
      `activity.Variant.psrk`; `thermo.CovolumeAt` for Wong–Sandler's B(T).
    - Step 13: file format 8 (`flowsheet/eos_model.v`), report format 8
      (`model.eos`), four goldens (`lkp_gas`, `cpa_decanter`, `mhv2_nrtl`,
      `psrk_absorber`), `reflux envelope` (`envelope_command.v`).
    - Step 14: the C API within ABI 2 (`REFLUX_LKP` … `REFLUX_PSRK`,
      `reflux_fluid_ge_cubic`, `reflux_envelope`,
      `reflux_critical_points`, `reflux_binary_diagram`; `reflux_psat` on
      any model's compound, `thermo.pure_of`), Python's fluids and
      envelopes, `python/examples/envelopes.py`. Found: V's `x = f() or {
      none }` makes an Option holding an empty error (v-for-go).
    - Step 15: `flash`'s carried refusals (`flash/invariant.v`: three
      phases at one T, water–1-butanol's PH; a trial with no state; PH's
      start below a floor; UV and its TV flash).
    - Step 16: `gen_m12_published.py` (ThermoML and the owner's five
      papers), `gen_m12_dwsim.py`, `gen_m12_thermoc.py`; their tests
      (`components/m12_published_test.v`, `m12_envelopes_test.v`,
      `eos/dwsim_test.v`, `envelope/thermoc_test.v`), each deviation a
      number that can't grow. ThermoC found `critical_points` missing two
      points near a fold: `continuation.between` and `brackets` sample
      inside the steps, every earlier answer the same bits.
    - Step 17: `tools/bench_m12.v`, `gen_m12_bench.py`, `benchmarks/m12.v`:
      each PT flash faster than DWSIM's (PR 1.6×, LKP 5.9×, PC-SAFT 140×);
      FeOS's PC-SAFT flash 6.9× reflux's (carried forward).
    - Step 18: v.mod and the package at 0.10.0, its CHANGELOG entry
      undated, the fifteen goldens written again (format and version
      only), README and roadmap, the exit review. Planted mistakes, steps
      0 to 17: 658, 512 caught, 91 after tests were added, 11 whose code
      went, 42 explained (step 13's write-up accounts for 52 of its 54).
    - The full tcc check: 196 test files in 76 minutes; 191 passed, five
      stale tests fixed and passed alone (the affected test's new module,
      "no equation 6", fifteen goldens, Seader's 15-30 now solved by step
      15, one published bound at its printed figures); fmt, vet, build and
      smoke by hand. Eight files first needed `v fmt -w` (line breaks).
      `tools/python.vsh test`: 257 of 258 passed, and the reference
      flowsheet's test (a built file's format held at 7, now 8) passed
      alone once fixed.
    - PR #16 opened into `main` (2026-12-15). CI on `20a4aee` (run
      49430071485) failed on two of step 15's tests holding one
      platform's rounding: the bubble line's critical point on glibc
      (1.19e-6 against 1e-6; now 3e-6, the noise of either sign probed in
      WSL) and the steep TV flash on Windows gcc (now an answer or the
      refusal it must give). Both pass on Windows and in WSL.
- **M10b (flowsheets from Python) is done,** merged in PR #15 (`cdc96af`,
  CI passed on the PR, all eight checks), and released as v0.9.0, tagged
  on 2026-12-08 at `42caf80`. Its plan, `docs/m10b-plan.md`, on branch `m10b-python` (from `main` at
  `3ffa907`), was approved on 2026-12-01 as drafted: criteria 1–13,
  decisions D1–D13, steps 0–14 in bundles A (0), B (1–5), C (6–9),
  D (10–14), ending in v0.9.0 with ABI 2. It's committed with bundle A.
  Bundle B is committed (`9095ee5`, its CI fix `e230475`) and pushed;
  CI passed on it (run 47039846929). CI's V build was then fixed (`bdc1d88`,
  below), and passed building V from scratch (run 47514463122). Bundle C
  is committed at `1acc7be` (2026-12-07) and pushed; CI passed on it, all
  four jobs (run 47906733774). Bundle D (steps 10–14) and the fallback
  are committed together at `c4c888d` (2026-12-08), pushed, and merged in
  PR #15; below.
  - **Bundle A (step 0) is done and committed** (2026-12-02):
    `spike/python_units/` (the callback probe on capi's `gc_threads.h`, a
    prototype flowsheet handle and `python` unit as a library of its own,
    a V loop, `cost.py`, `bits.py`, DWSIM's Python Script block). Callbacks
    pass on Windows and on Linux (CI run 46881081087 on a throwaway
    branch, `m10b-probe`, deleted after; tcc's libraries don't load, as
    known). A call costs 3.8 µs; a Python loop of warm solves is 1.03× the
    built-in study (criterion 5's 1.2 stands); a Python unit 1.05× the
    heater. D8 amended, approved on 2026-12-02: a duty left NaN is the
    energy balance's, and an outlet with its inlet's flows is flashed on
    the inlet's composition (else 33 report numbers off the heater's by
    ≤3.3e-15; then none). An uncaught ctypes exception returns garbage,
    not a failure. DWSIM's block: a new IronPython engine a call (240 ms),
    no balance check, a raise silent to the solver.
  - **Bundle B (steps 1–5) is done, committed at `9095ee5`** (2026-12-02):
    `capi/flowsheet.v` (load, solve cold or warm with a study's predictor,
    report, text, inputs, set, study, optimize, fit; `REFLUX_FLOWSHEET_ERROR`
    −6, `REFLUX_BUSY` −7, a busy flag per handle under the registry's lock;
    ABI still 1), `Loaded.inputs()`, `Loaded.studies_from()`, `study.ratio`
    public, format 7 read as 6; `python/reflux/flowsheet.py` (read,
    read_text, the builder, solve, inputs/get/set, run_study, sweep,
    run_optimize, run_fit, fit) and `results.py` (Solution, Streams as
    arrays, StudyResult and the others, each with its report's text);
    `tools/capi_reference.v` writes the goldens', a study's, an
    optimisation's and a fit's reports for the bit-for-bit tests; pandas
    3.1.2 pinned for `to_dataframe`. D3 amended (a quantity is a string with
    its unit: the file refuses a bare number) and D7 amended (run_study,
    sweep, run_optimize, run_fit), both approved on 2026-12-02. Found and fixed:
    `Loaded.write()` left out every table since format 2 (reactions,
    specs, studies, …). Every golden through the C API and built in Python
    is the file's report byte for byte; warm solves are a study's points to
    the bit (direct substitution, uneven steps). Planted mistakes 43: 38
    caught, 3 after tests were added or tightened, 1 whose code went (fit
    in `write()`: a flowsheet can't hold fits), 1 explained. The full tcc
    check ran 456 files: 455 passed, and `capi/fuzz_test.v` (its own
    `pick` clashed with capi's, renamed `plan_index`) passed alone; fmt,
    vet, build and smoke by hand. `tools/python.vsh test` passed (149).
    CI (run 46972289964): Windows passed; both Ubuntu jobs failed, V's
    compiler overflowing its 8 MB Linux stack (Windows' V has 32 MB) on
    `capi_test.v`'s `(item as Thing).n`, an `as` cast from `Item` now that
    `Item` holds a flowsheet. Fixed by a smart cast (`thing_n`), checked
    with a copy of v.exe whose stack is 8 MiB; committed at `e230475`,
    and CI passed, all four jobs (run 47039846929).
  - **Bundle C (steps 6–9) is done, committed at `1acc7be`** (2026-12-03
    to 12-07; pushed):
    ABI 2 (`REFLUX_ABI_VERSION` 2, the package refuses 1):
    `reflux_fluid_gamma_phi`, `REFLUX_IF97`, the flash's three places
    (liquid, vapour, liquid2), `db.fluid("NRTL", …)`; M10a's 125 refused
    map points now answered. The `python` unit (`flowsheet/external.v`,
    `capi/units.v`, `reflux_unit_fn`), D11 decided: file and report
    format 7, `unit_failed`; `reflux.Unit` in `python/reflux/units.py`
    (NumPy inlets, SciPy inside a callback, tracebacks from `calculate`).
    Step 9: the fuzz over every flowsheet function and the callback, 8
    threads on their own flowsheets, the heap over 10,000 loads and
    solves. Found and fixed: a feed with infinite H passing the balance
    checks (every stream now has a finite H, S and V); `nan` as a bare
    parameter; V's TOML parser spinning for ever on a key like `1-b` with
    no `=` (`check_text` refuses it first); about 140 bytes leaked a plan by closures (the tear
    search's sort, a reactor maker's filter, the column start, the
    activity banks), now plain functions, the same bits. Found and carried
    forward: water–1-butanol's PH flash inside its three-phase band at
    1 atm doesn't converge (M6's flash). Write-ups in the plan. The full
    tcc check ran 458 files: 457 passed, and `reactors/flowsheet_test.v`
    (the report still at format 6, now `flowsheet.report_format`) passed
    alone once fixed; fmt, vet, build and smoke by hand.
    `tools/python.vsh test`'s pytest run passed (192), run `--offline`
    from uv's cache when PyPI didn't resolve.
  - **Bundle D (steps 10–14) is done and committed** (2026-12-07 to
    12-08): M10b is finished, its exit review at the end of its plan.
    `tools/python.vsh` builds the command line alike (`REFLUX_COMMAND`), and
    `python/tests/test_command_line.py` holds every golden, read and built
    in Python, the studies, optimisation, fit, two failures and the exit
    script to `reflux … --json` byte for byte; `capi_reference.v` writes no
    flowsheets now. The exit script `python/examples/reference_flowsheet.py`
    and `docs/python.md`'s Flowsheets chapter. Speed (`gen_m10b_bench.py`,
    `bench_m10b.v`, `benchmarks/m10b.v`; run again on 2026-12-08): a solve
    20.3 ms in V, 28.5 from Python, 131 by the command line; the loop 1.07×
    the study from Python. v0.9.0: v.mod, the package, the CHANGELOG entry
    undated, the fifteen goldens (only the version moved); the gate refuses
    for tree, branch and date alone. Found: a Python loop over the
    reformer's PFR was 1.75× its study (its 182 kB report made, copied and
    parsed every point); and V compiles `'''x'''` to `''` (v-for-go).
    Planted mistakes 20: 16 caught, 3 after tests were added, 1 explained.
  - **Then the fallback** (2026-12-08, the owner's "Build the fallback",
    step 12, committed with bundle D): `solve(report=False)`, the stream table
    without the report, from `reflux_flowsheet_layout` and
    `reflux_flowsheet_streams` (rows of doubles, `REFLUX_STREAM_VALUES`,
    `REFLUX_STREAM_PHASE_VALUES`; ABI still 2) over
    `Loaded.stream_reports` and `layout()`; the PFR's loop 1.04×. D5
    amended, approved on 2026-12-08. Planted mistakes 22: 21 caught, 1
    after a test was added (the layout kept across a reload). The full tcc
    check passed (459 files); `tools/python.vsh test` passed (232).
  `docs/roadmap.md` has every milestone (M0–M14) and its exit criteria.
  Each milestone's plan, `docs/mN-plan.md`, ends with its exit review, and
  each finished step there has its write-up: the record of what it did.
- **M5b (transport of mixtures, IF97 behind the flash) is done,** merged
  in PR #11 (`9b9d2e0`), its exit review at the end of its plan, built on
  branch `claude/dazzling-lehmann-3ad069` from `main` at v0.6.0
  (`a1d1b91`), in the worktree `.claude/worktrees/dazzling-lehmann-3ad069`.
  Its plan, `docs/m5b-plan.md`, was approved on 2026-11-27 as drafted:
  criteria 1–12, decisions D1–D22, steps 0–13 in four bundles, A (1–4,
  transport), B (5–6, IF97 behind the flash), C (7–8, file format 5,
  report format 5, Python), D (9–13, data, DWSIM, speed, release, review).
  The plan and step 0's spikes are committed at `5c49cfd`.
  - Step 0 (`spike/transport/`): DWSIM 9.0.5's mixture transport
    reproduced from its own code to 2e-16 (a mole-mean liquid viscosity,
    Jossi–Stiel–Thodos at every density, its second liquid given the
    first's μ and λ); the candidates against ThermoML's measured mixtures,
    which chose each method (Lucas's factor 2.3–2.8% on dense hydrocarbon
    gases against JST's 8–12%); ChemSep's water within 2% of IAPWS's; IF97's
    regions 1 and 2 up to 5.4e-5 RT apart on region 4's line, hence D13.
  - **Bundle A (steps 1–4) is done, not committed:** the `transport`
    module (each compound's values, Wilke's rule moved from `reactors` with
    its bits, Mason–Saxena, Lucas's factor, Stiel–Thodos, Grunberg–Nissan,
    Li with Missenard, Winterfeld–Scriven–Davis, a phase's transport by
    D9), `components/transport.v`, `water.Transport95`, data-quality.md's
    transport section, `tools/gen_m5b_transport.py` and
    `testdata/m5b_transport.json`. Every transport correlation `chemicals`'
    within 2.8e-16 of its terms; each method within 1.3e-15 of `chemicals`
    or mpmath; 272 seeded phases with values or reasons. Planted mistakes:
    41, 38 caught, 1 after a test was added, 2 explained. The full tcc
    check passed (142 test files).
  - **Bundle B (steps 5–6, IF97 behind the flash) is done, not
    committed:** `water.If97Phases` (a `thermo.PhaseModel`: the region map,
    each side's equation across the line, residuals against region 2's
    ideal gas as a `thermo.Polynomial` Cp, `TransportIf97`),
    `thermo.Saturates` and `thermo.NoState`, the flash's `own_line` for a
    pure model's own saturation line, its step back for a phase model,
    `Database.if97`. The phases are IF97's states (h 1.2e-10 J/mol); region
    4 to the bit; PH and PS within 3e-11·T of IF97's own but on region
    boundaries. D14 and criterion 7 amended, approved on 2026-11-28: no new Cp form;
    on B13 and at 1073.15 K one h has two T (up to 58.7 mK). Found and
    fixed in IF97 (M5a's): a closed bracket's endless halving, region 5
    reached above 50 MPa, a search's probe past the range's edge. M5a's
    trace, with IAPWS-95 water added, 86,408 lines the same bytes before
    and after; planted mistakes 31, all caught, 2 after a test was added.
    The full tcc check passed (143 test files).
  - **Bundle C (steps 7–8, the file, the reports, Python) is done, not
    committed:** file format 5 (`equation = "IF97"`, `[[transport.pairs]]`
    with Grunberg–Nissan G as expressions), report format 5 (each phase's
    μ, λ and σ or null with `transport_notes`, `model.transport`),
    `Loaded.transport`, `testdata/flowsheets/rankine_if97.toml` and its
    golden; `reflux_transport` (a status per value, `REFLUX_POINT_NO_VALUE`,
    ABI still 1), `Fluid.transport`. The nine goldens, transport taken out,
    are their format-4 selves value for value; the IF97 cycle is IF97's by
    hand (4.9e-7 J/kg at worst) and DWSIM's Steam Tables' by state. Found:
    json2 knows a type by its short name, and a smart-cast spread into an
    interface variable copies garbage (both in v-for-go). Planted mistakes
    39: 38 caught, 1 after a test was added, 1 explained.
    `tools/python.vsh test` passed (94). The full tcc check ran 145 test
    files: 144 passed, and `reactors/flowsheet_test.v` (the report still at
    format 4) passed alone once fixed; fmt, vet, build and smoke by hand.
  - **Bundle D (steps 9–13) is done, not committed:**
    `tools/gen_m5b_published.py`, `testdata/m5b_published.json` (27 ThermoML
    sets, 1,662 points, two new nonaqueous liquids; M5b's deviations in
    `transport/published_test.v`, 89 numbers that can't grow, each
    alternative's beside them); `tools/gen_m5b_dwsim.py`,
    `testdata/m5b_dwsim.json` (DWSIM's PR and NRTL packages at ten states,
    every number its formulas' to 4.7e-16, its data the files', every
    difference the methods', 35 held signed in `transport/dwsim_test.v`);
    `tools/bench_m5b.v`, `tools/gen_m5b_bench.py`, `testdata/m5b_bench.json`,
    `benchmarks/m5b.v` (a phase's transport 3.4–22× DWSIM's own functions);
    v.mod and the package at 0.7.0, its CHANGELOG entry undated, the ten
    goldens written again (only the version moved); docs and the exit
    review. Found: DWSIM's σ order-dependent with a compound above its Tc,
    that compound's μ taken with its Henry's constant in water, its
    CoolProp package's water CoolProp's (not ChemSep's, as step 0 read),
    and the mass-fraction basis beating D6's on four liquid sets (for the
    owner). Planted mistakes 10, all caught (one only once step 10's
    differences were held two-sided). The full tcc check passed (148
    test files).
  - Committed at `7b8f117` (all four bundles), PR #11, CI passed (all
    eight checks), merged into `main` as `9b9d2e0`; tagged v0.7.0 on
    2026-12-01 (below). After it, from the owner's copy of Poling et al. (5th ed.,
    kept out of the repository): criterion 3's worked examples and the
    mixing rules' (`transport/poling_test.v`, nine examples, each to its
    printed figures, every gap the book's rounding or slips, shown);
    `transport.lucas_mixture` out of `lucas_factor`, the same bits; the
    book's Eq. 9-6.7 has 6.990, so Cantera's 0.6990 is the slip; the 5th
    edition has neither Li's rule nor Winterfeld–Scriven–Davis. Planted
    mistakes 14, all caught. Committed at `b54cd75`, merged in PR #12
    (`8f777ee`).
  - Found, for the owner: 622 usable liquid viscosities (not 637); 49
    compounds with no dipole moment, so no gas viscosity with one.
- **M5a (water and steam) is done,** merged in PR #10 (`4bf65d5`) and
  released as v0.6.0, with its exit review at the end of its plan; built on
  branch `m5a-water`, from
  `main` at v0.4.0. `main` (M6, v0.5.0, and the gas constant's fix that
  begins 0.6.0) was merged into it before bundle C, at the owner's word on
  2026-11-26, to meet M6's seam and format 4 before steps 7 and 8. Its plan,
  `docs/m5-plan.md`, was approved on 2026-11-24 as drafted: exit criteria
  1–12, decisions D1–D18 and steps 0–12, ending in the release `main` has
  begun, 0.6.0 (D17). Its "With M6" section has the merge, what broke and
  how it was put right.
  - D1 splits the roadmap's M5: M5a is IAPWS-95 as a `thermo.Model`, IF97
    with its region-3 supplements as steam-table functions, water's
    transport by IAPWS, `equation = "IAPWS-95"` in the file, `reflux water`
    and IAPWS-95 in the C API; M5b is mixtures' transport and IF97 behind
    the flash on M6's seam. CoolProp isn't linked, only a fixture source.
  - **Step 0 is done** (`spike/water/`, Python, porting `thermo`'s solvers
    line for line):
    - IAPWS-95's isotherms inside the dome have spurious roots with Gibbs
      energies up to 1e19 RT too low (910 of 2,508 grid states), so the
      stable root is only ever chosen between the two physical branches'.
      The generic solvers mostly do that, but the vapour start p/RT landed
      in the loops (300 K, 42 MPa gave 322 kg/m³), the liquid walk returned
      an artificial vmin as a root, and near Tc each solver could return the
      other branch's root. D7: an optional interface (IAPWS-95's alone)
      splitting the branches at ρc below Tc (a vapour-start bound by SR1-86's
      ρ'' too, which step 2 found redundant and took out), a liquid walk that
      must reach p, and a bracketed start for
      `saturation_pressure` (which failed from 646 K, and now converges to
      0.1 mK below Tc). A convexity guard, tried first, refused real liquid
      roots at 251–260 K.
    - IAPWS-95's R (8.314371357587) is carried in F (D4), so its tables
      match exactly; water's ln φ is then about 1e-4, not 0, at low P.
    - Table 5's 0/0 at δ = 1 is removable; only (Tc, ρc) is singular
      (φʳ_ττ → −∞, D8). The `iapws` package is GPL-3.0: fixtures only (D10).
    - DWSIM 9.0.5's CoolProp package is IAPWS-95 to 1e-9 kJ/kg; its Steam
      Tables (IF97) returns h = s = −1 silently in region 3, has no region 5,
      and its region-3 PH flash lands 1080 K off.
  - The steps go in four bundles (the plan, below its step graph), allowed
    on 2026-11-25: A, steps 1–2; B, 3–5; C, 6–8; D, 9–12. A full tcc check
    ends A, C and D; B touches only `water`, which nothing imports yet, so
    it runs `water`'s tests, fmt and vet instead.
  - The version is set at the release, as the next on `main` then (D17):
    0.6.0, whose CHANGELOG entry the gas constant's fix began, and M5a adds
    to it.
  - **Bundle A (steps 1 and 2) is done,** committed at `181e456`, its full
    tcc check passed (108 test files), and amends D7 and D8, approved on
    2026-11-26:
    - Step 1: `thermo.PlanckEinstein`; the `water` module, IAPWS-95 as a
      `Model` (`water.iapws95()`, coefficients transcribed from the release),
      its ideal part, `water.fluid`, Table 3 (`props95`) and D6's constants
      (`reference_offsets`). Tables 6 and 7 to their printed digits, by Table
      3 and through `thermo`; φʳ within 18.3 ε·scale of mpmath at 291 points.
      D8 amended: `Fluid.props`' w is NaN at (Tc, ρc) (Cp/Cv is ∞/∞ in the
      cubics' formula, which stays).
    - Step 2: `thermo.Branches` (`split`, `no_state`), the
      liquid walk that must reach p, the bracketed Psat start, labels by the
      split, and `flash.at_or_closer`, a search's step back from a T where
      the model has no state (never for a cubic). Table 8 through `tvf`; Psat to 0.1 mK below Tc; every flash back
      from 925 states. D7 amended: `min_volume` at δ = 4; no state below
      251.165 K (the liquid's H falls with T there, and a vapour gave UV a
      phantom); Π labelled liquid water vapour near its density maximum.
    - Every cubic answer keeps its bits: an 83,563-line trace of the
      sweep's mixtures and pure compounds through every flash, gcc `-prod`,
      before and after (`spike/water/trace`).
    - Found: the `iapws` package's densities are wrong at 640–647 K below a
      few hundred Pa; a water flash costs about 0.06 s under tcc (step 10).
  - **Bundle B (steps 3 to 5, IF97) is done** and committed, and amends
    criterion 6, approved on 2026-11-27. `water`'s tests, fmt and vet ran,
    not the full check (its exception, above).
    - Step 3: `water.if97`, a submodule (D2 allowed it): the basic equations
      of regions 1, 2 (and the metastable vapour), 3 and 5, region 4, B23
      and B2bc, per kg on IAPWS's reference. Its 1,555 coefficients are
      read from the three releases' PDFs by `tools/extract_if97.py` (their
      plain text loses exponents and the supplements' digits); each equals
      the `iapws` package's (`tools/gen_m5_if97.py`) but B23's n₅, which the
      package has with an 8 dropped.
    - Step 4: the backward equations as published (R7-97's, SR3-03's,
      SR5-05's 26 subregions) and the steam-table functions from (p, T),
      (p, h), (p, s), (T, x), (p, x), each answer finished on its basic
      equation (T back to 3.6e-15, region 3's 4.4e-14); region 3's
      saturated phases to 1 µK below Tc, each bracketed on its side of ρc.
      Every verification table to its digits but SR5-05's Table 13's last
      row, printed 0.53 units off its own equation; Tables 43 and 44
      reproduced, maxima and RMS, but for a slip at 623.15 K in Table 44
      (0.0046%, printed 0.0041%) and four maxima of Table 43 (0.4% of them).
    - Step 5: IF97 against IAPWS-95 at 4,712 states, each difference within
      R7-97's Figs. 3 to 6 but on the pseudo-critical ridge above the
      critical triangle (30–40 MPa), where cp differs by up to 0.99% against
      the figure's 0.5%: criterion 6 amended to report it apart.
    - Found besides: the `iapws` package's region-3 mixtures are SR5-05's
      unfinished densities (1% off at 22 MPa), and a NaN passed the first
      tests' `> bound` checks (now `!(… <= bound)`).
  - **Bundle C (steps 6 to 8) is done and committed,** and amends
    criterion 9, approved on 2026-11-27. `tools/python.vsh test` passed
    (88). The full tcc
    check ran 136 test files: 135 passed, and `capi/capi_test.v`'s header
    test, which didn't know `REFLUX_IAPWS95`, passed alone once it did;
    fmt, vet, the build and the smoke runs then passed by hand. Planted
    mistakes: 36, all caught, 4 after tests were added for them.
    - Step 6: `water/transport.v`, R12-08's μ and R15-11's λ with their
      critical enhancements on IAPWS-95, their industrial forms on IF97
      (IF97's state gained (∂ρ/∂p)_T), R1-76's σ; every verification table
      to its digits; the `iapws` package's 791 and 775 states to 6e-14 and
      2.9e-11 (`tools/gen_m5_transport.py`). D11's ranges as read: from
      250 K, to 1273.15 K, above it a dilute gas (ρ ≤ 0.01ρc).
    - Step 7: format 4's `equation = "IAPWS-95"` (`Database.iapws95`), its
      refusals at their lines; `testdata/flowsheets/rankine.toml`, a new
      golden (`rankine.json`, named in 0.6.0's entry), within 1.8e-10 kJ/kg
      of its hand calculation (`tools/gen_m5_rankine.py`); `reflux water`
      (`water_command.v`), six pairs (criterion 9 amended: the other nine
      refused with why), ice by R14-08's melting curves, the water report.
    - Step 8: `REFLUX_IAPWS95` (4), `reflux_psat` on a pure fluid's own
      model, `Database.fluid("IAPWS-95", ["water"])` (kij None by default),
      the reference program's water, bit for bit.
    - Found: the `iapws` package's (P, s) in the dome lands off the
      saturation line (0.15 K, 0.94 kJ/kg at 10 kPa), and its (P, x) stops
      1.5e-8 K high, so the hand calculation takes wet states by the lever
      rule at its own Newton's Tsat.
    - CI failed on bundle C's commit on Windows' gcc alone: `main`'s
      `fn finite` clashed with MinGW's math.h. Renamed `json_number`
      (`3b8f290`); CI passed, all four jobs (run 45984142988).
  - **Bundle D (steps 9 to 12) is done,** committed at `499d032`, CI
    passed on it, all four jobs (run 46032587308): M5a is finished, its
    exit review at the end of its plan. The owner approved criteria 6 and 9
    as amended on 2026-11-27. CI passed on the PR's tip, `7a0f3bb`, and it
    merged into `main` as `4bf65d5`.
  - Carried forward (in its review): M5b from `main` (mixtures' transport,
    IF97 behind the flash); `reflux water`'s other pairs (two of h, s and
    ρ); reports to DWSIM, the `iapws` package and V.
    - Step 9: `tools/gen_m5_dwsim.py`, `testdata/m5_dwsim.json`: DWSIM's
      CoolProp package is IAPWS-95 to 7.5e-7 kJ/kg, its PH flash 0.24–4%
      off at four near-critical states; its Steam Tables package is IF97
      where it answers, h = −1 in region 3 at 650 K, region 5 wrong, its PH
      flash above 25 MPa returning 1729/2000/1525 K whatever h (Brent on its
      own broken h, from its source); the Rankine cycle per kg to 3.7e-7.
    - Step 10: `tools/bench_m5.v`, `tools/gen_m5_bench.py`,
      `benchmarks/m5.v`: reflux 470–1400× DWSIM, 1.4–3× CoolProp from
      Python. Found and fixed: a pure PH/PS flash asked pvf above Pc, 8 ms
      to fail for water at 30 MPa; skipped above 1.01 Pc, the same bits
      (1,680 pure flashes before and after), PH 2.8 ms to 251 µs.
    - Step 11: 0.6.0's CHANGELOG entry written, undated; the release gate
      refuses for the tree, the branch and the date alone.
    - Step 12: docs, the roadmap (M5a done), and the exit review, which
      added criterion 2's Maxwell relations and ln φ = Gʳ/RT on IAPWS-95.
    - Planted mistakes: 6, all caught, 1 after a test was added. The full
      tcc check passed (138 test files).
- **M6 (activity models and liquid–liquid equilibrium) is done,** merged
  in PR #8 (`28724c1`) and released as v0.5.0, with its exit review at the
  end of its plan. Its plan, `docs/m6-plan.md`, was approved on 2026-11-18: exit
  criteria 1–13, decisions D1–D20 and steps 0–15, ending in v0.5.0.
  - **Step 0 is done** (committed at ea977c2), and amends D7 and criterion
    8, both approved on 2026-11-18:
    - The seam (`spike/seam`): `flash`'s PT flash behind a phase-model
      interface gives the same bits at all 10,000 sweep points, and the same
      time to the laptop's noise (median ratio 1.01).
    - DWSIM (`docs/spike-dwsim-activity.md`): its NRTL is τ = A/(1.98721·T)
      on ChemSep's banks to 4e-10, so the banks keep DECHEMA's R (D7),
      confirmed for NRTL alone and inferred for UNIQUAC and Wilson. Its
      activity packages take enthalpies from Lee–Kesler by default. Its
      UNIQUAC for methanol–water is 0.28 off in ln γ (explained in step
      12), and its three-phase flash seemed to miss NRTL's water–butanol
      split (corrected in step 12: the feed was outside it).
    - ThermoML (`spike/thermoml`) has a public search API and covers 2003
      to 2019, with nothing for methanol–water alone. So criterion 8 takes
      papers' tables where it has nothing.
  - **Steps 1 to 3 are done,** built together at the owner's word
    (committed at a70e0a9), and step 1 amends D7, approved on 2026-11-20.
    - Step 1: twenty ChemSep files vendored (the NRTL, UNIQUAC, Wilson and
      Henry's-law banks; each UNIFAC table with its extension), read in
      `components/activity.v`. The UNIFAC files contradict themselves in
      eight places (furfural's LLE subgroup on DMFA's main group, AC-CN's and
      AC-Br's swapped, a row's 61 for 62, Dortmund's unnumbered 230 and its
      `78 cy-CH2`), repaired by their own evidence; and DDBST's published
      tables settle 26 typos (D7 as amended). Each table against thermo's
      copy is in data-quality.md, every difference settled.
    - Step 2: `numeric.Jet` (forward differentiation), `Expr.jet` (τ(T)'s
      second derivative), and the `activity` module: Wilson, NRTL, UNIQUAC,
      each formula written once over f64 and jets, so its T- and
      composition derivatives are exact. Against mpmath at 40 digits: ln γ
      1.9e-15, dn 4.9e-14 of its row; against thermo, its own rounding.
    - Step 3: UNIFAC in three variants, a pure component's γ exactly 1.
    - Found: `thermo.r_gas` is N_A·k_B rounded, 1.84e-11 short of exact
      (made exact after M6, below); thermo's UNIQUAC divides by xᵢ.
    - Corrected after them (the plan, below step 3): a refused T left its
      parameters in the `Work` under the last T, so the next answer there
      was wrong; the comparison's rounding rule passed 342.4 for 300 (no
      count moved). D7 is amended, approved on 2026-11-22:
      UNIQUAC's unlisted pair is "no residual interaction", not ideal, and
      the banks' R is inferred for UNIQUAC and Wilson until step 12.
    - Then `activity.eval` was made to answer finitely or refuse: Σx within
      1e-12 of 1, G, τ, Λ and ψ normal doubles, every output asked for
      finite. `numeric.Jet`'s log no longer loses ∂² below 1e-154. No
      answer moved; newly refused only at 10 K and below.
  - **Step 4, the seam, is done,** and amends D3, approved on 2026-11-23
    (committed at e5c8055): `flash` takes a `thermo.PhaseModel`, a phase at
    (T, P, n), which an equation of state gives by `thermo.by_roots` and
    the γ–φ fluid gives itself.
    - Every cubic answer keeps its bits (criterion 4): the plan has the
      trace, the timings and what was compared.
    - What needs F(T, V, n) asks `Fluid.helmholtz()`: TV and UV, the
      reactors (D11, refused with why), equilibrium, Psat, a kij fit.
    - Found: PH and PS took a NaN energy balance as met (fixed); V's `as`
      to a type that can't be in the interface compiles and returns a zero
      value (v-for-go); `numeric.newton` drops a model's reason at x0
      (step 6's to pass on).
  - **Steps 5 and 6 are done,** built together at the owner's word
    (committed at 2871df2), and amend D4, D6 and criterion 3, approved on
    2026-11-23.
    - Step 5: `thermo.GammaPhi`, a γ–φ fluid behind the seam (a solvent by
      γ, Pˢᵃᵗ, φˢᵃᵗ at the correlation's Pˢᵃᵗ and Poynting; a Henry's-law
      solute by ln H mixed over the solvents with constants, γ* = 1),
      calorics from its fugacities, a workspace per flash
      (`thermo.Scoped`, `for_one_thread`); `Database.gamma_phi`;
      `tdep.Correlation.jet`. Against `thermo`'s `GibbsExcessLiquid`, ln φ
      to 4.7e-13, Cp to 3.6e-12, 7.9e-9 with φˢᵃᵗ; Henry's law in water and
      in a mixed solvent.
    - Step 6: the flashes on it (each split checked from scratch, against
      `FlashVL` β to 6.7e-11), `flash.azeotrope_t` and `azeotrope_p`,
      `numeric.newton`'s reason at x0, PH's step back from a refused T, and
      PH and PS from Newton's own state where a PT flash at its T misses
      the balance.
    - Every cubic answer keeps its bits but 868 trace lines: 865 refusals
      now with their reason, 3 refusals (one state's PH and PS) now its
      verified answer.
    - Found: ChemSep's hydrogen row in `henrys_law.ipd` is 5.9 times
      Sander's compilation at 298 K, slope 920 K against 490; `thermo`
      takes φˢᵃᵗ at its EOS's own Pˢᵃᵗ, and its solute's γ is the symmetric
      one.
  - **After step 6, Henry's constants by IAPWS,** at the owner's word to
    choose what's best for hydrogen, and amends D6, approved on
    2026-11-24: a gas in water that IAPWS's guideline covers
    (G7-04, 14 gases) takes IAPWS's own form and constants, in place of the
    bank's row. Against it, ChemSep's hydrogen is 5.95 times off at 298 K
    (62 at 623 K), its neon 4.5e32, the other eleven within 12% at 298 K
    (data-quality.md). Committed at 2648ebb.
  - **Steps 7 and 8 are done,** built together at the owner's word
    (committed at afb5cab). D9 and D14 are settled, approved on 2026-11-24 (by Π, 2,289
    of M3's sweep's 3,344 PR splits are two liquids, now liquid and liquid2;
    the C API refuses two liquids until ABI 2). D8 is amended, approved on
    2026-11-24: Michelsen's multiphase Rachford–Rice (Q over β ≥ 0) in
    place of Okuno's, Newton on G scaled by √n with each component's
    dependent phase its largest holder, a new phase begun at 1% of the
    feed, three liquids refused.
    - Step 7: `flash/multi.v`, the stage-wise split to three phases,
      `numeric.multiphase_rr`, D9's labels (`labelled`); against `FlashVLN`
      on 17 NRTL and PR states to 1.9e-13, each checked from scratch.
    - Step 8: PH and PS search again on verified flashes where the first
      misses the balance; TV and UV refuse three phases; the drum sends both
      liquids out of its liquid port; the C API and the sweep follow.
    - The sweep: 303 three-phase answers, 856 fourth phases or three
      liquids, 5 not solved (proved more than two, no convergence), 0
      unexplained.
    - From Python, D14 refuses 125 of the exit script's 6,480 map points
      (near the natural gas's critical point), one of M3's 39 splits by
      `thermo`, and the PT state of one TVF answer at 80.6 bar; their
      tests hold each so.
  - **Steps 9 to 11 are done,** built together at the owner's word
    (committed at d8a1e0c). D12 is amended, approved on 2026-11-24:
    Wilson's pairs are `lambda_ab` and `lambda_ba`.
    - Step 9: format 4 (a γ–φ `[model]`: `liquid`, `vapour`, `poynting`,
      `henry`, `missing`, `[[model.pairs]]` as expressions), the
      `decanter` (vapour, light, heavy; one liquid by light), a drum's
      two-liquid warning, report format 4's `model` (each pair's
      parameters and source). Every golden report written again, no number
      moved; `decanter.json` new.
    - Step 10: the ThermoML archive has methanol–water inside other papers'
      files after all (step 0 looked at two-compound files only):
      `testdata/m6_published.json`, 11 VLE sets at 101.3 kPa, water–1-butanol
      LLE and its heteroazeotrope, and a ternary LLE with p-xylene;
      `fit.point_test` (Fredenslund et al.'s, two starts for Barker's
      fit's two minima), 9 of 11 consistent; 74 model deviations recorded.
    - Step 11: a fit's `A[a, b]` (J/mol) and `alpha[a, b]` on NRTL and
      UNIQUAC, written back as `[[model.pairs]]`; against SciPy with
      thermo's models to 1.5e-6 of the standard errors. The published
      methanol–water set determines NRTL's two energies but not α nor
      UNIQUAC's, so those fits are on drawn ethanol–water data.
  - **Steps 12 and 13 are done,** built together (committed at 74787ff). No
    decision amended.
    - Step 12: DWSIM 9's activity packages by state
      (`testdata/m6_dwsim.json`, `tools/gen_m6_dwsim.py`), every difference
      explained, its γ worked out again from its own code where it isn't
      reflux's: NRTL and both UNIFACs are reflux's to 1.7e-9; its Poynting
      term has |P − Psat|; its methanol–water UNIQUAC mixes two records;
      its Wilson takes R = 1.9872 and volumes from the density at 298.15 K;
      its UNIFAC-LL is its VLE UNIFAC with wrong group fractions; its
      default three-phase flash is right, InsideOut and GibbsMinimization
      aren't. Four reports to make to DWSIM.
    - Step 13: γ–φ flashes timed (`testdata/m6_bench.json`,
      `tools/gen_m6_bench.py`, `tools/bench_m6.v`, `benchmarks/m6.v`):
      NRTL's PT flash 75 µs in reflux, 1.3 ms in thermo, 10.5 ms in DWSIM;
      half reflux's PR flash's time.
    - CI failed on d8a1e0c's Ubuntu jobs (both): the test of NRTL's α fitted
      where the data don't determine it, which stops at its rounding there
      (a gradient test of 2.3e-10) and converges on Windows. The test now
      takes either outcome; CI passed on 74787ff, all four jobs (run
      45477152064).
  - **Steps 14 and 15 are done,** built together (committed at f3fd1ca): M6
    is finished, its exit review at the end of its plan, every criterion
    met. CI passed on f3fd1ca (run 45496466774) and on the merge,
    `28724c1` (run 45501449501).
    - Step 14: v.mod and the package at 0.5.0; the CHANGELOG entry, undated
      until the tag on `main` after the merge; all eight golden reports
      written again, only the version moved. The release gate refuses for
      the tree, the branch and the date alone.
    - Step 15: the README, the roadmap (M6 done; C5, E4, H4's fits),
      data-format.md (the activity banks), the V note (no tuples in an
      array), and the criterion-by-criterion review: 317 planted mistakes,
      294 caught, 6 deleted, 17 explained.
    - Carried forward (in its review): the merge with `m5a-water`;
      `thermo.r_gas` (done after M6, below); γ–φ and three phases from
      Python (M10b, ABI 2); reports to DWSIM, `thermo`, ChemSep and V.
  - The data is ChemSep LITE's own: `nrtl.ipd`, `uniquac.ipd`,
    `wilson.ipd`, `henrys_law.ipd` and the UNIFAC tables, from
    `%LOCALAPPDATA%\ChemSepL8v50\ipd`, under the same licence assumption as
    `pr.ipd`.
  - `thermo` 0.6.1 is the reference: its activity models,
    `GibbsExcessLiquid` and `FlashVLN`. Experimental data come from NIST's
    ThermoML archive.
  - The roadmap gained Lee–Kesler–Plöcker in M12 on 2026-11-18,
    committed at ea977c2 with the plan.
- **M8 (specifications, sensitivity studies and optimisation) is done,**
  merged in PR #7 (`44fb1c7`) and released as v0.4.0.
  Its plan, `docs/m8-plan.md`, was
  approved on 2026-11-16: exit criteria 1–13, decisions D1–D20 and steps
  0–16, ending in v0.4.0.
  - One milestone, not split (D1): the optimiser is `numeric.sqp`, written
    in V (D12), so no NLopt or IPOPT. The roadmap is amended (step 16):
    IPOPT and data reconciliation move to M13 (B6, H4), and exact
    sensitivities too (H1, D10).
  - Its benchmark is the owner's 50-point reforming study; steps 1 to 8
    meet the roadmap's exit before the optimiser begins.
  - Research for the plan: four of the reforming case's five species give
    Cp as ChemSep's eq. 16 (521 of 640 compounds), which has no closed-form
    integral, so K(T) is a quadrature at every evaluation; threads with
    `spawn` ran the 48-point study 2.1× faster on 4 workers, processes 2.6×.
  - **Step 0 is done,** and amended D6 and D18, approved on 2026-11-17:
    the spikes (`docs/spike-dwsim-study.md`,
    `spike/study/spike.v`) and the `test_memory.py` fix.
    - DWSIM's study, Adjust, optimiser and regression have no API, but a
      script runs each form unshown ("DWSIM 9.0.5" below).
    - Warm starts by hand: a tear started from its neighbour's answer
      costs passes with Wegstein (11.0 against 4.0 cold) and Broyden (11.8
      against 8.1) on the reference flowsheet. So step 5 first measures
      what a warm start must carry, Broyden's Jacobian above all (D6).
    - Threads sharing one `Loaded` give one thread's bits: 218,200 numbers.
      4 threads run the owner's study about 1.6 times faster.
    - A PFR's solve allocates 20.6 kB a step, nearly all of it
      `Source.state`: 1,025 bytes a call. Step 7 starts there.
    - `reflux_collect` reports the bytes live after its collection
      (`gc_memory_use()`), for 0.4.0's CHANGELOG entry. `test_memory.py`
      holds them within 256 KiB: they stayed within 68.
    - V 0.5.2 tests an interface value for another interface with `is`,
      which D6's `Warm` needs.
  - **Step 1 is done,** and amended D11, approved on 2026-11-17: a rate's
    workspace keeps K until T moves, and at a new T integrates each species
    once for all its reactions; a PFR keeps what Wilke's rule needs at a T
    (`WilkeAt`).
    - Every answer keeps its bits: four checksums of studies, isothermal
      and adiabatic, against the code before, and the golden reports.
    - The published reforming model solves in about 20 ms, from 400; the
      owner's case 1.2 to 1.4 times faster.
    - Equation 16 by a fixed 24-node Gauss–Legendre rule holds 1e-13 for all
      521 compounds to 1500 K and would cut a fill at a new T from 17 µs to
      about 2 (`spike/eq16`). Whether to use it is the owner's to decide;
      the recommendation is to leave it until an adiabatic reactor needs it.
  - **Steps 2 to 4 are done,** built together, and amend D3, D4 and D5,
    approved on 2026-11-17 (committed at a43d8ea).
    - Step 2: dotted names in `expr`, `product.T`, `product.n[CH4]`,
      `reactor.duty`, `'let down'.T` quoted; `Expr.value`, a value or why
      there's none (D9); equations with `=`, `<=`, `>=`;
      `flowsheet/variables.v` and the optional `Energies` interface.
    - Step 3: a `Section` notes every number its maker reads;
      `Loaded.input(key)` and `Loaded.with(inputs, values)` remake a feed or
      unit by its maker, to the bit. A remake costs 8 to 80 µs a unit.
    - Step 4: format 3's `[spec.NAME]`, specs' links in planning, Brent for
      one spec alone, Broyden on tears and specs together with a nested
      retry, each spec checked again from the solution; report format 3.
      The reference flowsheet's D18 spec: 219.7574877219 K in 27 passes;
      an isothermal PFR's volume to 1.1e-11 of its closed form.
    - Found: two specs varying each other's targets need the whole first
      Jacobian; `with_history` dropped an error's line; a V bug, an empty
      `[]` as an `or {}` block's value.
  - **Steps 5 and 6 are done,** built together, and amend D6, approved on
    2026-11-17 (committed at 95743f7).
    - Step 5: `Loaded.solve_from(Start)` starts a point from its
      neighbour's solution; the optional `Warm` interface lets a unit start
      from its last answer (CSTR Newton from its last outlet, 10× faster;
      an energy balance's T bracket, 2×; the PFR's first step, nothing).
      Specs start from their last values (8 → 4.5 evaluations), tears only
      with direct substitution or specs: with Wegstein and Broyden a
      neighbour's tears cost passes, and carrying their Jacobian or slopes
      cost more (measured by `spike/warm`, then taken out).
    - Step 6: format 3's `[study.NAME]`, the `study` module (chunks of 8,
      a serpentine over two inputs, each point solved, no_value or failed
      with its reason), its own report format 1, and `reflux study`.
      Tutorial 2's methanol conversion reports why it has no value.
  - **Step 7 is done** (committed at 28150ec): `study.run(..., workers: N)`,
    threads sharing the file and taking whole chunks from a queue, the same
    bits on 1 to 8 workers; `reflux study --workers N`, the processors by
    default (`cpus_*.c.v`, not vlib's `runtime`, which tcc can't build on
    Windows).
    - `thermo.Cubic.work()`, a `solve_tp` for many states that allocates
      nothing, `solve_tp`'s bits; the reactors' `Source` reads its phase
      through it. A PFR solve allocated 9.72 MB and now 0.57; the owner's
      50-point study takes 0.71 s on 4 workers (1.74 s on one before).
      Step 0's four study checksums are unchanged.
  - **Step 8 is done,** and amends D10, approved on 2026-11-17
    (committed at 5166fc9): a study's `sensitivities`, each point's derivatives by
    central differences of five solves at 1e-12 (v, ±h, ±h/2, h = 1e-4·v),
    Richardson's extrapolation, and an error's estimate of the two
    differences' gap plus a fourth difference's noise over h (the
    amendment: the gap alone underestimated a spec's noisy derivative).
    Held against a PFR's closed forms by mpmath
    (`tools/gen_m8_sensitivities.py`), a heater's F·Cp from `thermo`, and
    Tutorial 2's dX/dT = −0.0018 /K; each estimate 3.7 to 10⁷ times its
    true error, recorded.
    - Found: a warm-started solve's error is in proportion to the step, a
      bias the estimate can't see; only the 1e-12 tolerance bounds it
      (1e-8 of the derivative). A recycle's derivative against cold solves
      at 1e-13 holds it.
  - Steps 1 to 8 meet the roadmap's exit.
  - **Steps 9 and 10 are done,** built together, and amend D12 and D13,
    approved on 2026-11-17 (committed at 05dd726).
    - Step 9: `numeric.qp` (Goldfarb and Idnani's dual active-set method)
      and `numeric.sqp` (Han and Powell's SQP: damped BFGS, an ℓ1 merit
      function, a QP with no point relaxed by δ, the first-order conditions
      checked at the answer). 21 of Hock and Schittkowski's problems reach
      their optima from their published starts, 206 iterations in all,
      each answer checked from scratch against mpmath's
      (`tools/gen_m8_hock_schittkowski.py`).
    - Step 10: format 3's `[optimize.NAME]`, `study.optimize` (the problem
      scaled; every evaluation a solve at 1e-12, warm; gradients by D10's
      differences, one-sided at a bound), its report format 1 and
      `reflux optimize`. Series reactions in a PFR reach their closed-form
      optima inside the bounds, on a bound and on a constraint, each
      multiplier within 1e-5 (`tools/gen_m8_series.py`).
    - Found: a one-sided difference's estimate, R₁'s, had no margin (1.01
      times its error), so its value is R₂; a relaxed QP at a badly
      conditioned iterate can fail, and is then reported as infeasible.
  - **Steps 11 and 12 are done,** built together at the owner's word, and
    amend D14 and D15, approved on 2026-11-18 (committed at 579c12c).
    - `numeric.least_squares` (Levenberg–Marquardt on QR, Moré's scaling,
      Nielsen's damping, the gradient test at 1e-10) and
      `numeric.student_t_quantile`; format 3's `[fit.NAME]`
      (`flowsheet/fits.v`), the `fit` module (rate constants on the tape's
      exact derivatives, centred on the data's mean T; kᵢⱼ on bubble
      points), its report format 1 and `reflux fit`.
    - Criterion 9: seven LHHW and power-law constants and a kᵢⱼ match
      SciPy's fits of the same data (`tools/gen_m8_fits.py`), values to
      1e-4 of their standard errors; over 400 seeded data sets the 95%
      intervals hold the truth 381 and 382 times, against 380.
    - Found: Levenberg–Marquardt stalled near a minimum, its fall below
      Σr²'s rounding, so a step there is judged by the gradient test;
      SciPy's t.ppf is off by 1.2e-12 at ν = 1, so the quantiles' reference
      is mpmath's.
  - **Steps 13 and 14 are done,** built together at the owner's word, no
    decision amended (committed at 6c2cf76, with steps 15 and 16).
    - Step 13 (`tools/gen_m8_dwsim.py`, `study/dwsim_test.v`): the
      reference flowsheet's spec on DWSIM's constants 2.8 mK from its
      Adjust's, explained to 1e-6 K by the vapour's 1.6e-3 mol/s at DWSIM's
      answer over its slope; the compression's least work 1.5 Pa from its
      optimiser's, explained by reflux's slope at DWSIM's optimum; the
      series reactions in DWSIM's PFR, whose optimum is 1.5% off from noise
      in its outflow. The kij fit against DWSIM's regression stays not
      possible from a script (step 0).
    - Step 14 (`tools/gen_m8_bench.py`, `tools/bench_m8.v`,
      `benchmarks/m8.v`): the owner's study 904 s by DWSIM's own form,
      0.70 to 1.24 s by reflux; the spec 130 times faster, the optimisation
      4.8; the published model 13.4 ms a solve.
  - **Steps 15 and 16 are done,** built together (committed at 6c2cf76):
    M8 is finished, with its exit review at the end of its plan. CI passed
    on 6c2cf76, all four jobs (run 44337209227).
    - CI first: the branch's one run (`05dd726`, run 44154785483) failed
      both gcc jobs. Step 1's test counted the collector's bytes to show a
      fill's integrals, and gcc's build of the collector counts small
      allocations in batches, so CI's counted 0 (a probe: 939 of 1,000 small
      arrays moved the count by nothing under gcc, none under tcc). A
      `kinetics.Point` now counts its `integrals` itself.
    - Step 15: v.mod and the package at 0.4.0; the CHANGELOG entry, dated
      2026-11-18 on `main` after the merge; all seven golden reports
      written again in report format 3, with no number moved.
    - Step 16: the README, the roadmap (D1's amendments: B6's IPOPT, H1's
      exact sensitivities and H4's data reconciliation to M13, which lists
      them), design.md's exact sensitivities to come, the V note, and the
      criterion-by-criterion review: every criterion met but CI and the tag,
      and the kᵢⱼ fit against DWSIM's regression, not possible from a script.
  - Carried forward (in its review): equation 16 by a fixed rule, the
    owner's to decide; M13's exact sensitivities, infeasible path, IPOPT
    and data reconciliation; fits to an integral reactor's outlets; a kᵢⱼ
    fit against DWSIM's regression if the owner's app run gives one;
    workers bounded by the collector's lock; studies, optimisations and
    fits from Python (M10b); reports to V, DWSIM and SciPy.
- **M3, the flash,** carried forward (in its review): VLLE is M6; reports
  to make upstream to V, `thermo` and DWSIM. Its PH speed was M4 step 9's,
  which made it 2–4× faster.
- **M4, the first flowsheet,** carried forward (in its review):
  - `flash.uv` fails on cold liquids at or below 100 K, in its TV flash. No
    unit uses UV yet; fix it before one does.
  - PH for 10 components is still a little slower than DWSIM's (5.9 ms
    against 5.2).
  - Warm starts across solves (F5) came in M8 (step 5). A solver callback
    for `--trace` as it happens is still to do.
  - Reports to make upstream: to V, the TOML parser's panic on a `\u`
    escape and a smart-cast interface's field inside `${}`; to `thermo`, its
    flash at a vapour fraction; to DWSIM, its two-inlet drum and its silent
    unit failures.
- **Released:** v0.1.0 (M0 to M4), tagged on 2026-11-03 at `45d4ce6`,
  v0.2.0 (M10a), tagged on 2026-11-08, v0.3.0 (M9), tagged on 2026-11-15,
  v0.4.0 (M8), tagged on 2026-11-18 at `18eb317`, v0.5.0 (M6), tagged
  on 2026-11-25 at `862cd2c`, v0.6.0 (M5a), tagged on 2026-11-27, and
  v0.7.0 (M5b) and v0.8.0 (M7), both tagged on 2026-12-01, and v0.9.0
  (M10b), tagged on 2026-12-08 at `42caf80`, v0.10.0 (M12), tagged on
  2026-12-15 at `ad86a9e`, v0.11.0 (M14), dated 2026-12-24, v0.12.0 (M15),
  dated 2026-12-27, and v0.13.0 (M13), dated 2026-12-29, all on `main`:
  source releases, annotated tags, pushed. v0.7.0 came after M7 had moved
  `main` to 0.8.0, so its entry was dated on a commit on top of `main`'s
  last 0.7.0 commit (`90b169d`), tagged there (`b3a1ba3`, the owner's
  choice), and merged into `main`. The
  next release starts with a new CHANGELOG entry and its version in `v.mod`
  and the package, and a changed golden report goes in that entry by name.
- **`test_memory.py` was flaky on Ubuntu,** and M8's step 0 fixed it, now
  on `main`. It held the collector's `heap_size`, free blocks included,
  which Boehm grows in one large step when it chooses to and never gives
  back: on `main`'s merge of M10a it doubled once and failed. It now holds
  the bytes live after a full collection.
- **M9 (equations, kinetics and reactors) is done,** merged in PR #6 and
  released as v0.3.0, with its exit review at the end of its plan. Its plan,
  `docs/m9-plan.md`, was approved on 2026-11-08: exit criteria 1–11,
  decisions D1–D16 and steps 0–13, ending in v0.3.0.
  - The owner's principle drives it: no equation is ever taken as text, not
    only LHHW rates (roadmap A9). Users type their own, with species by
    name, numbers with units, named definitions, and built-in constants at
    the SI's exact values (`R`, not a typed 8.314).
  - Its benchmark is the owner's reforming PFR (see the memory), whose DWSIM
    file gives the three reactions three different denominators.
  - Heat exchangers (G2) moved out of M9 to a later milestone (D14).
  - **Step 0 is done:** the spikes on DWSIM's PFR
    (`docs/spike-dwsim-pfr.md`) and on the tape (`spike/tape/spike.v`).
    It amended D5 (the tape kept, with fused operations: 3 to 5 times
    hand-written V, under 2 µs for three rates and their gradients), D10
    (Ergun needs a gas viscosity, so ChemSep's correlations mixed by Wilke's
    rule come forward from M5, and the PFR takes a viscosity through an
    interface) and D13, and set criterion 8's targets. The owner approved
    the amendments on 2026-11-09.
  - **Step 1 is done:** `quantity`'s dimension algebra. `Dim` (exact
    rational exponents of kg, m, s, K, mol, A), `unit(text)` for compound
    units with SI prefixes, and `parse` reading any unit of a dimension.
    Every M4 unit reads to M4's bits, against a frozen copy of M4's table,
    and the new units match SP 811 (`testdata/m9_units.json`). D3 amended:
    current as a base, rational exponents, symbols rather than M4's whole
    names, and a * after a / refused as ambiguous.
  - **Step 2 is done:** the `expr` module, the expression language
    (`docs/design.md`, "Expressions"). Expressions parse to arena trees,
    names bind to the context, definitions and the SI-exact constants, every
    node's dimension is checked, and each writes back as plain text (which
    reads back to the same tree), Unicode and LaTeX. Held against SymPy by
    `testdata/m9_expressions.json` from `tools/gen_m9_fixtures.py`, which
    needs V on the PATH (it runs `tools/expr_render.v`) and decodes reflux's
    renderings itself: SymPy's LaTeX readers misread function calls. D2
    amended: units after a space or in brackets, "2 R" refused as
    ambiguous, offset units and `log` refused, `·` `×` `−` accepted.
  - **Step 3 is done:** `expr/tape.v`, expressions compiled onto one tape
    (folded, merged, fused, pruned), evaluated into the caller's `Buffer`
    with nothing allocated, and differentiated by one reverse sweep for
    every output. Every fusion keeps the tree's arithmetic, so the tape
    gives eval's bits; derivatives match SymPy's (now in
    `testdata/m9_expressions.json`) to 6.5e-16. Xu and Froment's three
    rates: 55 operations, 3.2 times hand-written V for the rates and 6.7
    with gradients, about 1 µs in all (`tools/tape_bench.v`).
  - **Step 4 is done:** a new `chem` module (elements, formulas, SMILES;
    D1 amended, approved on 2026-11-10) and `kinetics`' first part:
    species by name, CAS number or formula; equations balanced by elements
    and charge, with the balanced equation suggested; a set's dependence; ΔH°, ΔS°, ΔG° and K(T)
    from the ideal gas (D7). A compound's formula is the one two of its
    structure, SMILES and molar mass agree on (640 of 642; five files
    disagree with themselves). Held against RDKit, chemicals, thermo and
    mpmath (`tools/gen_m9_reactions.py`). Found: ChemSep's S° mixes 1 atm
    and 1 bar (reforming's K about 4% low); 142 compounds' ΔG°f disagree
    with their ΔH°f and S° by over 1 kJ/mol (data-quality.md); and the
    owner's DWSIM case types an overall-reaction K that isn't the product
    of the other two (86 times too small at 700 K).
  - **Step 5 is done,** and amended criterion 5 (approved on 2026-11-10):
    `kinetics/law.v` (the forms as data), `kinetics.v` (each form writes the
    expression a user would type, parsed by `expr`: D4's same tree) and
    `evaluate.v` (rates at a state, allocating nothing, and the jacobian by
    the chain rule). A rate's context has `Keq[...]`, each reaction's K at
    1 bar (not `K`, which clashes with kelvins). Xu and Froment's and Vanden
    Bussche and Froment's rates match mpmath (`tools/gen_m9_kinetics.py`)
    to 9.4e-15, every constant checked against the papers' tables (the
    owner's copies, kept out of the repository). Xu and Froment's Table 5
    and Table 6 disagree by up to 1.7% (k₃); their paper gives no
    equilibrium constants, so criterion 5 compares Gibbs K with the
    literature's correlations instead.
  - **Step 6 is done,** and amended D11 (sites and reactions as tables by
    name, `[site.NAME]` and `[reaction.NAME]`, approved on 2026-11-10):
    `flowsheet/reactions.v` reads a file's reactions (format 2, alone or in a
    flowsheet file), `kinetics/check.v` the checks (notes and warnings),
    `kinetics/explain.v` the factor table, and `reflux kinetics check` and
    `explain` (`kinetics_command.v`). Three files in `testdata/kinetics/`: the two
    papers' kinetics and the owner's DWSIM case's rates as typed, whose
    check finds its seven 8.314s, its two cut denominators and its overall
    K a factor of 0.20 off at 900 K.
  - **Step 7 is done,** and amended D1 and D10, approved on 2026-11-11:
    a new `equilibrium` module. Gibbs minimisation by the RAND method in
    CEA's form (Gordon and McBride), species in log space, ideal gas or a
    cubic with φ updated outside it; and the equilibrium over chosen
    reactions by the same minimisation over what they conserve, with
    stand-in potentials −νᵀ(ννᵀ)⁻¹ ln K (D10: not Newton on extents). Every
    answer is checked (balance; stationarity, or each ln Q its ln K; a
    stable phase, two refused as M6's) and matches mpmath's
    (`tools/gen_m9_equilibrium.py`, 21 cases) to 6.0e-13 in ln y.
  - Step 7's consistency check (`equilibrium/consistency.v`; D1:
    `equilibrium` imports `kinetics` and `flash`) follows each reversible
    rate along its reaction from the equilibrium a state reaches to where
    it's zero, and `reflux kinetics check` runs it given a state. Xu and
    Froment's stop within ΔG/RT 2.7e-15 of equilibrium; the DWSIM case's
    overall rate stops at Q/K = 0.20. Found: an equilibrium over reactions
    from a feed without an element was a singular matrix, fixed by looking
    at the element rows too.
  - **Step 8 is done,** and amended criterion 6, approved on 2026-11-12:
    `numeric`'s integrators, `dopri5` (Dormand and Prince's 5(4) pair,
    with Hairer's stiffness detection, which refuses a stiff problem) and
    `rodas4` (Hairer and Wanner's L-stable Rosenbrock method, on the
    problem's own Jacobian), both as Hairer's codes step and control them,
    taking the problem as an interface (`Ode`, `StiffOde`). Measured: each
    solution's order, RODAS4's |R(z)| ≤ 1, closed forms, and the Test Set for
    IVP Solvers' stiff problems (`tools/gen_m9_odes.py`) within 0.13
    tolerance units, the Oregonator's within 2.9, steps recorded.
  - Found in step 8: E5's y₂ and y₃ are beyond RODAS4 in double precision
    (51% off under tcc, 20 times under gcc; a Rosenbrock stage's rounding is
    relative to f's terms, which cancel there), so its test holds its decay
    and its invariant's drift instead; and
    an orbit's error grows to many tolerances, so criterion 6's "within the
    tolerance asked" is read as errors in tolerance units, recorded.
  - **Step 9 is done,** and amended D11, approved on 2026-11-12: a new
    `reactors` module (Gibbs, equilibrium, conversion, CSTR, PFR) with makers
    for format 2 files, each reactor's `reactions` naming what it runs. Every
    reactor is isothermal, adiabatic or at a duty; the PFR's energy equation
    carries the real gas, Ergun's drop takes Wilke's viscosity (`chemicals`
    to 2.2e-16), and its profile goes in report format 2. A unit that reacts
    reports its elements (`Outcome.conserved`), and the solver checks it, and
    the whole flowsheet, on them. A long PFR on fugacities reaches the Gibbs
    reactor's equilibrium to 2.8e-14.
  - Found and fixed in step 9, at the owner's word: M3's PT flash labelled a
    hot gas liquid (Π − 1 ≈ (B − T·dB/dT)/V > 0 above the Joule–Thomson
    inversion temperature). M3's D6 is amended, approved on 2026-11-12: a
    single phase more than four covolumes large is vapour. 17 supercritical fixture roots now
    differ from `thermo`'s labels.
  - **Step 10 is done,** and amended D13, approved on 2026-11-13. The
    owner's Tutorial 2 (methanol in a conversion reactor; its −∞ sweeps
    plotted a product's conversion) amended D2 and D10 before it, approved
    on 2026-11-12:
    - `expr` reads `(T in degC)`, a value's number on a unit's scale, and
      a unit after a group, `(…) [%]`;
    - a conversion may be an expression in T, taken at the outlet's T;
    - a conversion reactor warns of an outlet past equilibrium, in
      `Outcome.warnings` and report format 2's `units[].warnings`.
  - Step 10's comparisons (`tools/gen_m9_dwsim.py`, `testdata/m9_dwsim.json`,
    `reactors/dwsim_test.v`):
    - The owner's PFR is within 2.3e-10 of the exact answer of DWSIM's
      equations, and within criterion 8's targets of DWSIM at dV = 0.001.
    - Tutorial 2's duties are explained to 3.2e-13.
    - DWSIM's equilibrium reactor puts fugacities over 1 atm against a
      1-bar K.
    - Its Gibbs reactor is good to about 1e-3.
    - Its CSTR reacts nothing in the vapour, so reflux's CSTR is held to
      the exact answer of DWSIM's equations instead (D13).
  - Found in step 10: reflux's CSTR couldn't start Newton on the owner's
    case, so it now solves by continuation in its volume where Newton from
    the inlet fails. The reactor goldens are in
    `testdata/flowsheets/golden/reactors/`, and `tools/golden.vsh` takes
    names, so that M4's goldens wait for v0.3.0.
  - **Step 11 is done:** speed, against DWSIM in one session, taking turns
    (`tools/gen_m9_bench.py`, `tools/bench_reactor.v`,
    `testdata/m9_bench.json`, `docs/benchmarks.md`). The owner's case
    (`testdata/flowsheets/reformer_dwsim.toml`): reflux 28 ms a solve against
    DWSIM's 10.7 s, and 2.1 s for the 50-point study against 11.7 min. The
    published model (`reformer.toml`) takes 393 ms, 93% of it in K(T), which
    `Kinetics.fill` recomputes by quadrature at every evaluation: left for
    M8, at the owner's word, with the viscosity Ergun's drop recomputes (the
    roadmap's M8 entry). The tape is about 10% of a solve, so it stays (D5).
  - **Steps 12 and 13 are done:** v.mod and the package at 0.3.0, the
    CHANGELOG entry undated until the tag, the seven golden reports written
    again (report format 2, no number moved), and the docs and the exit
    review. No source changed, so no full checks ran; CI passed on step 11.
  - Carried forward (in its review): `test_memory.py` (M8 step 0); K(T)
    and the viscosity at an unmoved T (M8); one-phase reactors (M6); the
    yield reactor; reports to DWSIM, `thermo` (a hot gas's label), SymPy and V.
  - Next: M8, chosen on 2026-11-16 (above).
- **M10a (thermo and the flash from Python) is done,** merged in PR #5:
  steps 1–10 of `docs/m10a-plan.md`, whose exit review is at its end. CI
  passed on its tip on Windows and Linux (run 42080776945), after the run
  before found Ubuntu's gcc fusing multiply-adds.
  - Its probes found that V 0.5.2's collector has thread support on Windows
    too, so the spike's thread registration is needed on both OSes. 8 Python
    threads at once get the serial answers bit for bit, at about 2× the serial
    rate.
  - **Step 1 is done:** the library skeleton (`capi`, `capi/reflux.h`, the
    registry, thread registration, exports restricted to the header's,
    `tools/python.vsh`, the package's skeleton). It amended D3 (a version
    script on Linux) and D5 (V starts the library on its first call, which
    mustn't race, so the package makes it at import).
  - **Step 2 is done:** databases and fluids through the C API and the
    package, and the data root (D9). `REFLUX_DATA` now names the data root
    (`components/` and `vendor/chemsep/`), and `components.load` became
    `open(root, extra)`: both go in 0.2.0's CHANGELOG entry, listed at the
    end of step 2's write-up. The package installs (D10), editable or not.
  - **Step 3 is done:** a phase's properties and each compound's Psat at many
    points, each with a status (`REFLUX_POINT_*`, 0 to 8). A point whose
    answer isn't finite has none (`NOT_FINITE`): above about 1e10 K the
    ideal-gas Cp overflows.
  - Carried forward from step 3: thermo's `saturation_pressure` (successive
    substitution) fails at Tc(1−1e-6) for n-butane and at or below 10 K.
  - **Step 4 is done:** stability and the PT flash at many points, through
    one `reflux_flash(fluid, spec, …)` whose layout every flash will share.
    D6 is amended: each phase is in the place of its label.
  - **Step 5 is done:** PH, PS, TV, UV and the vapour-fraction flashes, with
    bubble and dew points, as specs of `reflux_flash`. Every failure kind is
    reached and tested through the public API.
  - **Step 6 is done:** seeded fuzzing of every exported function
    (`capi/fuzz_test.v`), 8 threads on every vectorised function, and a flat
    heap over 100,000 calls. Throughput with 8 threads is 1.3 to 2.3 times
    serial, the collector's lock being shared.
  - **Step 7 is done:** `tools/capi_reference.v` (D12) writes the V API's
    answers, and the Python tests match them bit for bit through the C API.
    `docs/benchmarks.md` has the cost from Python (criterion 10). The spike's
    code and CI step are gone, every scenario living in the package's tests.
  - Carried forward from step 7: V's code runs 1.3 to 1.8 times slower inside
    the library in a Python process than in a V program, and fewer
    collections don't remove it. For M8.
  - **Step 8 is done:** the exit script, `python/examples/phase_diagrams.py`
    (a T–x–y and a phase-fraction map, matched to the V API bit for bit), and
    `docs/python.md`, whose every example `python/tests/test_docs.py` runs.
    The script found a bug in M3's PT flash, which is fixed: the split's
    extrapolation is kept only if it lowers the residual. It goes in 0.2.0's
    CHANGELOG entry.
  - **Step 9 is done:** v.mod and the package are 0.2.0, with its CHANGELOG
    entry undated until the tag, which comes on `main` after step 10 and the
    merge, as v0.1.0's did. The golden reports carry 0.2.0, and their test
    now holds each to v.mod's version. No number in them moved.
  - **Step 10 is done:** the README, roadmap and V notes, and the exit
    review. The review added a test of the header's types against ctypes'
    (criterion 1), and Mathias–Copeman constants to the install test
    (criterion 9).
  - Carried forward (in the review): V's code slower inside the library and
    threads that don't scale (M8); thermo's `saturation_pressure` near Tc
    and below 10 K; the stability test's unjudged extrapolation, to watch;
    wheels (I2); the committed figure, drawn by hand; a report to V on a
    shared library's first call.
  - M10b (flowsheets from Python) follows; M5 to M8 build on M4.
- **The owner's own benchmark,** for M8 and M9: a one-PFR methane steam
  reforming flowsheet, 15 to 18 s a solve in DWSIM, in `docs/roadmap.md`.
- **One gas constant, after M6,** at the owner's word on 2026-11-25,
  merged in PR #9 (`e63ebc3`, from `2479a4f`), CI green on both (runs
  45692571591 and 45696876382): R is `quantity.molar_gas_constant`,
  N_A·k_B = 8.31446261815324, the SI's exact value, and `thermo.r_gas`,
  `activity.r_gas`, `kinetics.gas_constant`, an expression's `R` and the
  fits' are that one constant (`fit/gas_constant_test.v`). The first two
  were 8.314462618, 1.84e-11 short, and a Gibbs reactor or PFR mixed both.
  - It begins 0.6.0's CHANGELOG entry, with v.mod and the package at 0.6.0:
    the next milestone adds to it.
  - The eight golden reports moved by at most 3.2e-11 of each number (the
    reformer's PFR step positions by 7.9e-8, the same 472 steps); no label,
    warning, pass or step count changed.
  - The flash sweep moved at five cold heavy mixtures whose three-phase
    split is at the edge of converging: 4 not solved, from 5; 857 fourth
    phases or three liquids, from 856; none unexplained.
  - The full check then found an M6 bug: `numeric.multiphase_rr` left a
    leaving phase at β·ε each step, not 0, until its step underflowed (20
    steps, water–1-butanol by its heteroazeotrope, `published_test.v`).
    The phase bounding the step now goes to exactly 0, held by a test on
    the failing doubles; no golden or sweep outcome moved.
  - Fixtures whose generators typed reflux's old R were made again on the
    exact one: `m6_activity.json` (mpmath's Gᴱ, Hᴱ, Cpᴱ, by 1.84e-11),
    `m6_unifac_tables.json`, `m1_coolprop_butane.json` (Sʳ's R ln Z),
    `m1_thermo.json` and `m9_equilibrium.json` (no number moved). Two
    Python tests typed it too.
  - Tests that held old rounding: `gamma_phi_test.v` counted only nonzero
    worsts, so its now-exact ∂P keys went missing (four limits tighten to
    1e-13); a vdW Cvʳ difference held to an exact 0 (now its rounding,
    ε|Uʳ|/h); the heater's sensitivity margin, its true error rounding
    (floor 5, measured 10.6).
- **The owner's CAT 1, an SMR–SOFC flowsheet,** offered on 2026-11-25 as a
  reference flowsheet, goes into the next milestone's plan (the owner's
  word), as a step. It has a Gibbs reformer, conversion reactors for the
  fuel cell and afterburner, and a water recycle. A probe solved it to
  within 0.3 kW of DWSIM's duties.
  - Found: a conversion reactor warns that a complete combustion is past
    equilibrium (Q/K infinite), a false alarm to fix in that step.
  - The owner's DWSIM file and the paper stay out of the repository. Whether
    the splitter takes a flow spec, as DWSIM's does, is the owner's to
    decide.
  - It is M7's D18 and step 11 (below).
- **M7 (columns) is done,** steps 0 to 17, its exit review at the end of
  its plan, merged in PR #14 (`e954d2a`) and released as v0.8.0. Bundle E
  (steps 16–17, committed at `fcb4972`): v.mod and the package at 0.8.0,
  every golden written again (the old ones' version alone, three column
  goldens at rounding), the README, roadmap and exit review (170 planted
  mistakes: 160 caught, 5 deleted, 5 explained). CI passed on `5dae67f`
  (run 46643362606) and on the PR. The plan was approved on
  2026-11-26 as drafted, every decision as written: exit criteria 1–14,
  decisions D1–D23, steps 0–17 in bundles A to E. M5 came first, as the
  owner wanted: M5a (v0.6.0) and M5b (PRs #11 and #12, 0.7.0 untagged)
  have merged, so M7 starts from `main` (2026-11-28), on branch
  `m7-columns`. The plan and this note are carried over, not committed yet.
  - **Step 0 is done, not committed** (`spike/chemsep/`,
    `spike/dwsim_column/`, `spike/column/`). It amends D7 (each flow's
    step limit on its own, columns scaled by flows), D8 (stages started from
    the products' compositions at their bubble points), D13 (dropped) and
    criteria 4 and 5, approved on 2026-11-28.
    - ChemSep's solver reads a binary library in float32 whose correlations
      have digits the XML lacks (up to 7.2e-6). Its PR is PR to 1e-8. On
      its own numbers it agrees with a Naphtali–Sandholm prototype to 1e-7 K
      with constant molar overflow, and to 3.4e-5 K with its enthalpies
      (not its R alone, nor its forward difference): for step 13.
    - DWSIM 9.0.5 has three column solvers (Burningham–Otto's `Name`
      throws). Its absorber fails as `ConnectTopProduct` builds it. Its
      shortcut's Gilliland is Eduljee's fit.
    - The prototype: the Jacobian exact, PR in 10 iterations, NRTL in 6,
      each answer checked from scratch; D8's start as written fails on PR.
    - The owner's books are Seader, Henley and Roper's 3rd edition and
      Wankat's 3rd edition (no Holland). ChemSep's Seader files cite
      exercises, which print no answers.
  - **Bundle A (steps 1–3) is done,** committed with step 0 and bundle B: the new `columns`
    module (`shortcut.v`, `stage.v`, `mesh.v`, `check.v`) and
    `numeric/block_tridiagonal.v`; `tools/gen_m7_fug.py` and
    `tools/gen_m7_mesh.py` with their fixtures.
    - Step 1: FUG against mpmath to 1.3e-14 on eight cases, Wankat's 7-1
      to 7-3 and Seader's 9.2, 9.5–9.7 to their printed digits. Wankat's N
      is Liddle's fit, not Molokanov's (D4's), held beside it.
    - Step 2: MESH for every D11 configuration, its Jacobian exact (PR,
      NRTL, idealised models), D9's check refusing each planted defect;
      mpmath's seven answers on idealised models are answers in reflux's
      equations to 2.7e-15. The condenser's and reboiler's built-in spec
      rows came forward from step 4, since two duties aren't square on
      constant molar overflow.
    - Step 3: block Thomas against the dense LU (backward 1.35ε), Seader's
      Example 10.7, a singular block named, no allocation after the first.
    - Planted mistakes: 42, 41 caught (7 after tests were added or
      tightened), 1 explained (a transposed symmetric matrix).
    - Bundle A runs its own tests, `v fmt -verify` and `v vet`, with no
      full check (allowed with the plan's approval); `numeric`'s 17 test
      files all pass with its new names.
  - **Bundle B (steps 4–7) is done,** and amends D6, D7,
    D8, D10 and criterion 3, approved on 2026-11-29 (each in the plan's
    table, its step's write-up giving why). `columns/newton.v`,
    `start.v`, `inside_out.v`, `specs.v`, `columns/idealised/` (the
    test-only models, a submodule); `thermo.GammaPhi.no_state`.
    - Step 4: the system is bordered (duties, s, free draws' ratios; a
      total condenser's energy balance and the specs as rows), solved by
      the Schur complement on the block LU, A's rows equilibrated (in
      place of step 0's columns by flows); converged when each row is
      within 1e-12 of its terms' size. Criterion 3 from D8's start: six
      columns to 5.6e-15 in 2 to 9 iterations, R = 1e5's to 3.2e-10
      (criterion 3 amended: 100ε of its flows). PR and NRTL: the
      prototype's answers in its 10 and 6 iterations.
    - Step 5: Russell's inside-out (Newton on differences inside, the
      ideal-gas H linear about T*, handing over at 1e-2: D7 amended), and
      the strategy `solve`. PR 5 outer + 3 Newton; a vapour purity Newton
      alone can't solve; constant K refused, falling back.
    - Step 6: specs over the column's names (`stage5.T`, products' `.F`
      `.T` `.n[]` `.x[]`, draws by name, `feeds.F`, a free draw takes a
      spec: D10 amended); every kind re-specified from one answer gives it
      back to 1.4e-12; every name's derivatives exact to 3.6e-9.
    - Step 7: every configuration on PR and NRTL by inside-out, then 2 or
      3 Newton; Kremser to 5.0e-7; ChemSep's acetone absorber; the one-end
      start's bubble-point passes and an unflashable feed as vapour (D8
      amended).
    - Found: `Expr.uses()` lists definitions, not names (the start missed
      every spec); a total condenser's block singular with s in it; a pure
      PH flash on γ–φ failing below a correlation's range, fixed by
      `thermo.NoState` (its nine dependents' tests pass); an end stage's T
      spec beyond inside-out's first models (for step 12).
    - Planted mistakes: 50 (two rounds), 44 caught, 2 after tests were
      added (the 10 K limit, the check's free vapour draw), 4 whose code
      went (inside-out's base value, which cancels; two scalings no test
      needs; the flows' column scaling, once A's rows were equilibrated:
      its test, a 1e-20 mol/s trace, found the rows needed it).
    - The full tcc check passed: 155 test files of reflux's own (442 with
      the two worktrees inside the tree), fmt, vet, build and smoke runs.
  - **Steps 0–7 are committed** at `ef65407` on `m7-columns` and pushed
    (2026-11-29); CI run 46239308552 passed, all four jobs.
  - **Bundles C and D (steps 8–15) are committed** at `5dae67f` on
    `m7-columns` (2026-12-01), not pushed; the full tcc check passed (453
    test files with the worktrees). Their notes:
  - **Bundle C (steps 8–11)** (2026-11-30): the
    column and shortcut column in files (format 6, report format 6),
    models per unit, the heat exchanger, the splitter by flow, the warning
    by extent, four new flowsheets and goldens; every old golden's numbers
    unmoved. Write-ups in the plan. D18 amended (threshold 1e-6 of the
    flow), approved on 2026-11-30. Planted mistakes 30, all caught.
    The full tcc check ran 160 test files of reflux's own (447 with the
    worktrees): 159 passed, and `columns/mesh_test.v` (side draws named
    like the column's own `vapour`, which step 8 now refuses) passed alone
    once renamed; fmt, vet, build and smoke by hand.
  - **Bundle D (steps 12–15)** (2026-11-30 to
    12-01, "Start D"): write-ups in the plan. D7 and D8 amended in step 12,
    approved on 2026-12-01; criteria 4, 5 and 7 amended, approved the
    same day (4's ChemSep examples now done). Planted mistakes 20: 18
    caught, 2 explained (then 12 and 10 more, below).
    - Step 12: `columns/robustness`, `tools/column_sweep.vsh`,
      `docs/column-robustness.md`, 1,200 seeded columns. Found and fixed:
      the start's R from a boil-up ignored the feeds' vapour; a trace's
      Newton step (the step now solved with the flows' columns scaled,
      unscaled as the fallback); D7's tenth-a-step flow limit lost a
      trace's E row in long pinches (a log step, a hundredth at least);
      long pinched columns (continuation in the stages,
      `columns/continuation.v`); a stage without a bubble point in the
      start; E rows at denormal flows (`log_rounding`). Unexplained 153 →
      74, nearly all wide-boiling hydrocarbons on (D, R) and
      (B, boil-up); from ChemSep's answers reflux converges on 3 of 4
      tried, so its start is short there.
    - Then more solver work, at the owner's word (2026-12-01): D8's
      linear-T start (T linear between the products' ends, Seader's
      §10.3.2, flows from constant-K balances), tried second when
      everything from the products' start fails, so every earlier answer
      keeps its bits. Unexplained 74 → 48 (872 solved); D7 and D8 amended
      again, approved on 2026-12-01. From ChemSep's answers 360 and 703 still
      converge. Planted mistakes 12: 10 caught, 2 explained (cost only).
    - Then continuation in the heat effects (owner's word, 2026-12-01),
      tried and taken out: of the 48, 7 stop part-way in θ (two on a
      singular block, as at a fold), 41 fail with constant molar overflow
      itself, so the sweep's premise (feasible by construction) holds for
      the flows only. Criterion 7 amended, approved on 2026-12-01: the
      48 held as a number that can't grow, each listed with its failure;
      pseudo-arclength for the 7 left for later.
    - Step 13: criterion 4 on PR, SRK and NRTL to 1.05e-7 K, 1.4e-11 and
      8.1e-9 with constant molar overflow; ChemSep's departures take
      R = 8.3143 and its NRTL 8.3144 (step 0's 3.4e-5 K explained). The
      textbooks' columns recorded; Table 11.3's duties are cal/s. Not done:
      ChemSep's examples on their own settings; Seader's 10.4 and 10.8
      need a pseudo-component.
    - Then criterion 4's ChemSep examples (owner's word, 2026-12-01,
      criterion 4 amended to narrow it; criterion 5 amended: Seader 10.4
      and 10.8 go with pseudo-components): `gen_m7_chemsep.py examples`,
      `testdata/m7_chemsep_examples.json`, `columns/chemsep_examples_test.v`.
      26 of 48 compared three ways; 17 agree on K values alone within
      criterion 4's bounds, 4 held to 2.6e-5 K, 5 refused with reasons.
      Found ChemSep's split-feed and no-enthalpy feed conventions, and a
      start gap: D from a balance on two specs (D8 as approved), which
      solves Wankat's 7D3. Planted mistakes 10: 9 caught, 1 deleted.
    - Step 14: DWSIM's depropanizer, absorber, shortcut (explained to its
      digits from its source), exchanger and CAT 1, by state.
    - Step 15: `tools/bench_m7.v`, `tools/gen_m7_bench.py`,
      `benchmarks/m7.v`: one solve 33.5 ms (ChemSep 46, DWSIM 908); the
      50-point study 0.95 s warm. DWSIM's sensitivity form can't vary a
      column's spec, and its loop hangs at R = 2.878.
  - **Amended after M5b's merge,** approved on 2026-11-28: M5b took file
    format 5, report format 5 and 0.7.0, so M7's are format 6 (D14),
    report format 6 (D15) and v0.8.0 (D22). Nothing else changes.
  - The approval settled the full scope:
    - models per unit (D16) and the heat exchanger (D17) are in;
    - CAT 1's splitter takes an outlet's flow (D18);
    - B3's general sparse matrices move to M13 (D6);
    - bundle A skips its full check.
  - Found for it: ChemSep LITE's solver runs from a script.
    `bin\gf-col2.exe CASE.sep` solves a case with no window and writes the
    results into the file. Its 48 examples (43 solved, from Seader, Wankat
    and Holland) and cases on reflux's own models are criteria 4 and 5's
    references.

## How we work

- **Plan a milestone before coding it.** Research, then write
  `docs/mN-plan.md` with exit criteria, decisions (D1, D2, …) and steps. It
  needs the owner's approval before any code.
- **Steps in bundles.** Related steps are built together by default, each
  with its own write-up in the plan, and stop where a decision is the
  owner's. The owner says when to commit and what to start next.
  - Commit only when asked, and push only when asked.
  - Open the PR into `main` only after the milestone's docs and exit review,
    and only when asked.
  - Tag a release only when asked, on `main`, once `v run tools/release.vsh`
    passes ("Making a release" in `CHANGELOG.md`). A change to a golden
    report goes in the CHANGELOG's next entry, by name.
  - Commit subjects look like `M3 step 4: PT flash`, with a body below.
- **Finishing a step** means all of:
  - marking it "— done" in the plan, with what was built, the tests,
    measured numbers, bugs found and the planted-mistake results;
  - updating `docs/design.md` (every formula the code uses), `docs/layout.md`, `testdata/README.md` (one row per fixture) and
    `docs/v-for-go.md` (V lessons);
  - at the end of a bundle, before its commit and only if V source
    changed, one full tcc check. No local gcc check: CI runs both
    compilers, the `-prod` build and the Python tests on Ubuntu and Windows
    on every push, so its run is read after the push. Locally, gcc runs
    only what tcc can't show: `tools/python.vsh test` when the C API or
    what it calls changed, and a test that tcc and gcc may differ on.
    Inside a bundle, and for a fix between bundles, run the touched tests
    and their dependents, and the planted mistakes.
- **Deferred items and known bugs** go in `docs/deferred.md` when they're
  carried forward, with where they came from, and come out in the commit
  that does them.
- **Changing an approved decision** happens in the plan's table, marked
  "Amended in step N", and is flagged to the owner.

## Commands

```bash
v run tools/check.vsh            # what CI runs, with tcc: about 4 min
v run tools/check.vsh -cc gcc    # with gcc, plus a -prod build: about 8 min
v run tools/affected.vsh [BASE]  # what a change since BASE (main) can reach: its tests, fmt, vet, build, smoke
v run tools/affected.vsh --list   # which tests, and why, without running them
v -W test flash/pt_test.v        # one test file
v -W -stats test flash/pt_test.v # per-test results, and println output from passing tests
v run . solve testdata/flowsheets/reference.toml --json out.json   # the CLI (docs/report-format.md)
v run . study testdata/flowsheets/methanol_study.toml              # a study: its points, and why an output has no value
v run . optimize testdata/flowsheets/series.toml best              # an optimisation: its optimum, multipliers and iterates
v run . fit testdata/m8_fit/ethylene.toml                          # a fit: each constant with its interval, written back
v run . reconcile testdata/m13_reconcile/plant.toml monday          # plant readings reconciled: the inputs that explain them, and a bad one named
v run . dynamic testdata/m13_dynamic/separator.toml step           # a run through time: vessels, valves, controllers, scheduled changes
v run . water T=450degC P=40bar [--if97] [--json out.json]         # a steam table: water at a state, by IAPWS-95 or IF97
v run . envelope testdata/flowsheets/lkp_gas.toml [--stream NAME] [--json out.json]   # a stream's phase envelope on the file's model
v run . envelope FILE --binary A B --at "1 atm"                  # a binary's T–x–y (or P–x–y at "300 K") and its azeotropes
v run . demo                     # the demo; `v run . demo 300 2.5` sets T (K) and P (bar)
v run tools/release.vsh          # the release gate: why this commit can't be tagged, or the tag commands
REFLUX_EXE=reflux.exe node tools/lessons/make.mjs --check [--steps] [LESSON …]   # the examples' lessons against reflux (Typst 0.15.1, pdftotext); without --check it writes the PDFs
v run tools/python.vsh test      # the C API's library (gcc), then the Python tests (uv, pytest)
cd ui && pnpm sidecar && pnpm e2e   # the browser tests: they run the reflux that `pnpm sidecar` last built, however old
REFLUX_FUZZ_SEED=3 REFLUX_FUZZ_CALLS=20000 v -cc gcc -cflags -O2 test -timeout 3600 capi/fuzz_test.v   # a longer fuzz (never -prod: it drops asserts)
REFLUX_EOS_SWEEP=1 v -cc gcc -cflags -O2 -W -stats test -timeout 3600 eos/flash_test.v   # M12's models through every flash, every grid state
```

- **`check.vsh`** runs `v fmt -verify`, `v vet` and `v -cc <cc> -W test` on
  the tree's own top-level paths (never `.claude/`, whose worktrees are
  whole copies of reflux: M12's step 0), then builds reflux and runs
  `reflux demo`, solves the reference flowsheet with both reports, and
  checks that a missing file exits 1, and runs `tools/executable.vsh` on it.
  With gcc it does the same with a `-prod` build. `--list` prints the paths
  and stops.
- **`affected.vsh`** (M12's D17) runs only what a change can reach: the
  files changed since BASE's merge base (committed or not, untracked too),
  every module whose code imports one by a chain (the `affected` module
  decides, from the import lines), their tests and any test importing them
  or naming a changed data file, fmt and vet on the changed files, `v
  -check` on changed scripts, and the build and smoke runs if `main` is
  reached. It isn't a full check; CI runs one at every push.
- **`v test` stops a test program after 300 s** since V 0.5.3, and calls it
  failed. Six of reflux's tests take longer, so `check.vsh` and
  `affected.vsh` set `VTEST_TIMEOUT` to 5400, and CI 2400. By hand,
  `-timeout 3600`.
- **Test builds are the slow part.** `v test` compiles the tests of one
  folder into one program, and runs them file by file if it fails.
  `check.vsh` runs up to 4 at once, and builds with `-nocache`: V's module
  cache makes Linux's builds slower, and on Windows there is none. A full
  check takes about an hour on this laptop: run it in the background, and
  don't edit or regenerate anything it compiles or reads until it finishes.
- **WSL:** the owner's machine has Ubuntu 26.04.1 under WSL 2 (since
  2026-12-03), the release CI's `ubuntu-latest` runs, gcc 15.2 as CI's, and
  Linux's 8 MB stack: Linux-only failures reproduce there (it overflowed V's
  compiler on bundle B's `as` cast as CI did). Run from the Windows tree:
  `wsl -e bash -lc 'cd /mnt/c/Users/Ricky/dev/reflux && v -W test …'`.
  - The new V, `c5e0272`, is in `~/linux-trial/native-v`; put it first on
    PATH for a tree that pins it (M15's step 2).
  - V 0.5.2 `eab77e7` is in `~/vlang`, on PATH by `~/.local/bin/v`. V's
    `make` pulls the newest `vlang/vc` bootstrap C, which no longer builds
    the pinned V (its `v1` calls a `string__split_next` the old vlib lacks),
    so `vc` is checked out at `0781dbf8`, the snapshot made from `eab77e7`
    (its message names it), and built with `make local=1`. CI now builds V
    the same way (below).
  - uv 0.13.12 in a venv (`~/.local/share/uv-venv`, from PyPI), on PATH by
    `~/.local/bin/uv`; Python is the system's 3.14. `build-essential` and
    `python3-venv` came from apt (the owner's sudo).
  - Checked there on 2026-12-03: `capi/capi_test.v` and
    `capi/flowsheet_test.v` pass, and `tools/python.vsh test` passed (149,
    Python 3.14); its `reflux.so` sits in `python/reflux/_lib/` beside the
    `.dll`, both ignored. Reading the tree through `/mnt/c` is slow: the
    flowsheet test took 13 minutes there against 74 s on Windows, each load
    reading 640 component files over WSL's file bridge.
- **CI** (`.github/workflows/ci.yml`) runs `check.vsh` on Ubuntu and Windows
  with both tcc and gcc. The gcc jobs also run `tools/python.vsh test`. V is
  pinned to the commit in `.v-version` (0.5.3, c5e0272, `weekly.2026.50`,
  since M15's step 2).
  - V is cached by OS, commit and build recipe (`-vc`). On a miss CI builds
    it from `vlang/vc`'s snapshot of that commit, the one whose message
    names it, without pulling: `make fresh_tcc` then `make local=1` on
    Linux, `makev.bat latest_tcc` then `makev.bat -tcc --local` on Windows.
    V's own scripts pull the newest `vc`, which stopped building `eab77e7`
    on 2026-12-03 (found in WSL); only the cache had kept CI going. Both
    recipes were tried from clean checkouts before the change, committed at
    `bdc1d88`, and CI built V so in all four jobs (run 47514463122).
  - Locally, cmd here has `NoDefaultCurrentDirectoryInExePath` set, so a
    script in the current folder runs only as `.\name.cmd`, and Git Bash
    rewrites a `/d` in what it hands to cmd: run cmd from PowerShell.
- **The Python tests** need the library, which only gcc can build, so
  `check.vsh` doesn't run them: `v run tools/python.vsh test`. It also builds
  `tools/capi_reference.v` with the library's compiler and flags, for the
  bit-for-bit tests (`REFLUX_REFERENCE`); pytest alone skips those. Both
  are built with `-ffp-contract=off`: where gcc's target has FMA, as
  Ubuntu's CI gcc's does, it fuses a·b + c by its inlining, and the two builds
  inline differently (M10a's exit review). Here uv needs
  the interpreter named, as below: `--python <path>`. `test_install.py`
  installs the package into a fresh environment, so uv needs setuptools and
  NumPy from its cache or the network. matplotlib (pinned) is for the exit
  script, whose test runs it. An editable install leaves
  `python/reflux.egg-info/`, which git ignores.
- **Generated data:**
  - `v run tools/import_chemsep.vsh` regenerates `data/components/` from the
    vendored ChemSep XML. A test fails if it's stale.
  - `v run tools/data_quality.vsh` writes `docs/data-quality.md`.
  - `tools/gen_m3_bench.py` (by hand, with DWSIM) times reflux, thermo and
    DWSIM case by case and writes `testdata/m3_bench.json`; `v run
    tools/benchmarks.vsh` then writes `docs/benchmarks.md`.
    `tools/gen_m4_bench.py` does the same for the reference flowsheet,
    into `testdata/m4_bench.json`. Rerun them after a change that could
    make flashes faster or slower. `v -prod -cc gcc run
    tools/benchmarks.vsh --time` times reflux alone, against the fixtures,
    without DWSIM.
  - `v -prod -cc gcc run tools/flash_sweep.vsh` writes
    `docs/flash-robustness.md`, 10,000 PT flashes (about three minutes,
    the build included; about twenty under tcc). Regenerate it after
    changing the flash or the sweep's checks.
  - `v run tools/golden.vsh` writes the golden flowsheets' reports
    (`testdata/flowsheets/golden/`). Run it only when a change is meant to
    move the answers, and explain why in the commit.
- **Reference fixtures** come from uv scripts whose headers pin their
  dependencies: `thermo` 0.6.1, `chemicals` 1.5.2, `mpmath` 1.3.0,
  `CoolProp` 8.0.0, and for `tools/gen_m4_graphs.py`, `networkx` 3.4.2 and
  `scipy` 1.14.1.
  - On this machine uv's managed-Python link fails in the sandbox, so pass
    the interpreter explicitly, and set `PYTHONIOENCODING=utf-8` (the
    console is cp1252):

    ```bash
    PYTHONIOENCODING=utf-8 uv run --python "C:/Users/Ricky/AppData/Roaming/uv/python/cpython-3.13.17-windows-x86_64-none/python.exe" tools/gen_m3_fixtures.py
    ```

  - `tools/gen_m13_reconcile.py` (SciPy, mpmath, and V, whose solves SciPy fits) writes
    `testdata/m13_reconcile.json`. `tools/gen_m13_dwsim.py` (DWSIM, ten minutes) writes
    `testdata/m13_dwsim.json`, its vessel through time, a process a run: each step leaves windows
    behind. `tools/gen_m13_bench.py [--exe DIR]` (DWSIM and V, an hour) writes
    `testdata/m13_bench.json`, against v0.12.0 built from its tag; then `v run
    tools/benchmarks.vsh`.
  - `tools/gen_m16_cuts.py` (DWSIM and mpmath, a few seconds) writes `testdata/m16_cuts.json`, petroleum
    cuts and curves by a second source; `v run tools/data_quality.vsh` measures the estimates on it.
  - `tools/gen_m16_trays.py` (ChemSep, mpmath, a few minutes) writes `testdata/m16_trays.json`, columns
    with tray efficiencies; `tools/gen_m16_pipe.py` (`fluids`, `chemicals`, mpmath, seconds)
    `testdata/m16_pipe.json`, a pipe's formulas and a cut's viscosity; `tools/gen_m16_extractor.py` (mpmath,
    under a minute) `testdata/m16_extractor.json`, extractors on Seader's NRTL; `tools/gen_m16_dwsim.py` (DWSIM, two
    minutes) `testdata/m16_dwsim.json`, DWSIM's pipe step by step.
  - `tools/gen_m16_bench.py OLD_EXE NEW_EXE` (FeOS, DWSIM, four minutes) writes
    `testdata/m16_bench.json`, PC-SAFT and CPA by v0.13.0 and this tree in turns: each is
    `tools/bench_m12.v` built `-prod -cc gcc -nocache` in its own source. Then `v run
    tools/benchmarks.vsh`.
  - `tools/gen_m6_henry.py` (the `iapws` package) writes
    `testdata/m6_henry_iapws.json`, IAPWS's Henry's constants for gases in
    water; `tools/gen_m6_gamma_phi.py` (thermo, chemicals, mpmath, SciPy)
    `testdata/m6_gamma_phi.json`, the γ–φ liquid, Henry's law and the
    flashes against `thermo`.
  - `tools/gen_m12_published.py` (no dependencies) writes
    `testdata/m12_published.json`, M12's measured data: ThermoML's sets by
    DOI (cached in `$REFLUX_THERMOML_CACHE`) and the owner's five papers'
    tables, typed into the script (the PDFs stay out of the repository).
  - `tools/gen_m6_published.py` (SciPy) writes `testdata/m6_published.json`,
    data sets fetched from the ThermoML archive by DOI (cached in
    `$REFLUX_THERMOML_CACHE`), with each VLE set's point test;
    `tools/gen_m6_fits.py` (thermo, SciPy, mpmath) `testdata/m6_fits.json`
    and `testdata/m6_fit/*.csv`, SciPy's fits of NRTL's and UNIQUAC's pairs.
  - `tools/gen_m6_dwsim.py` (DWSIM, about two minutes) writes
    `testdata/m6_dwsim.json`, DWSIM's activity packages by state;
    `tools/gen_m6_bench.py` (DWSIM, thermo and V, a few minutes)
    `testdata/m6_bench.json`, the γ–φ timings, which can't reproduce byte
    for byte. Then `v run tools/benchmarks.vsh` writes `docs/benchmarks.md`.
  - `tools/gen_m6_activity.py` (thermo, mpmath) writes
    `testdata/m6_activity.json`, the activity models on ChemSep's banks and
    tables, and `testdata/m6_unifac_tables.json`, thermo's UNIFAC tables.
  - `tools/gen_m8_sensitivities.py` writes `testdata/m8_sensitivities.json`
    (mpmath only): a PFR's derivatives for M8's criterion 6.
  - `tools/gen_m8_hock_schittkowski.py` (SymPy and mpmath) writes
    `testdata/m8_hock_schittkowski.json`, and `tools/gen_m8_series.py`
    (mpmath) `testdata/m8_series.json`: criteria 7 and 8.
  - `tools/gen_m8_fits.py` (SciPy, NumPy, mpmath, thermo) writes
    `testdata/m8_fits.json` and the CSV files in `testdata/m8_fit/`:
    criterion 9's data, SciPy's fits of them, and t quantiles.
  - `tools/gen_m8_dwsim.py [spec compression series]` (DWSIM, about twenty
    minutes) writes `testdata/m8_dwsim.json`, DWSIM's answers for step 13;
    `tools/gen_m8_bench.py` (DWSIM and V, about twenty minutes)
    `testdata/m8_bench.json`, step 14's timings, which can't reproduce byte
    for byte. Then `v run tools/benchmarks.vsh` writes `docs/benchmarks.md`.
  - `tools/gen_m5_iapws95.py [coefficients derivatives states saturation]`
    (iapws, CoolProp, mpmath) writes `testdata/m5_iapws95.json`, and
    `tools/gen_m5_if97.py [coefficients states]` (iapws, with NumPy 2.2.6:
    under 2.5.5 its region-3 (p, h) raises) `testdata/m5_if97.json`.
  - `tools/gen_m5_transport.py` (iapws, NumPy 2.2.6) writes
    `testdata/m5_transport.json`, the package's IAPWS-95 and IF97
    transport at (T, P) states and σ; `tools/gen_m5_rankine.py` (iapws)
    `testdata/m5_rankine.json`, the Rankine cycle by hand.
  - `tools/gen_m5_dwsim.py` (DWSIM, about a minute) writes
    `testdata/m5_dwsim.json`, DWSIM's two water packages by state and the
    Rankine cycle on each; `tools/gen_m5_bench.py` (DWSIM, CoolProp 8.0.0,
    iapws and V) `testdata/m5_bench.json`, step 10's timings, which can't
    reproduce byte for byte. Then `v run tools/benchmarks.vsh` writes
    `docs/benchmarks.md`.
  - `tools/extract_if97.py R7-97.pdf SR3-03.pdf SR5-05.pdf` (PyMuPDF
    1.24.14) writes `water/if97/coefficients*.v` from IAPWS's release PDFs,
    which stay out of the repository; then `v fmt -w` them. Run it only to
    check or redo the transcription: the files are its output, as checked.
  - `gen_m3_fixtures.py` takes the names of the fixtures to write (`thermo`,
    `stability`, `pip`, `rachford_rice`); with none, it writes them all.
  - A generator must reproduce its committed output byte for byte on the
    same day. Check with `cmp` after regenerating.
- **DWSIM 9.0.5** is installed at `%LOCALAPPDATA%\DWSIM`. pythonnet 3.0.5
  stops at Python 3.13, so pass the same interpreter as above.
  - `tools/gen_m3_dwsim.py` writes `testdata/m3_dwsim.json`. It imports
    `gen_m3_fixtures.py` for its `thermo` helpers.
  - `tools/gen_m4_dwsim.py` writes `testdata/m4_dwsim.json`, DWSIM's
    constants as component files, and `reference_dwsim.toml`. It imports
    `gen_m3_dwsim.py`, and needs V on the PATH: it solves that file with
    reflux for the open loop. About five minutes.
  - `tools/gen_m12_dwsim.py` (about a minute) writes
    `testdata/m12_dwsim.json`: DWSIM's LKP and PC-SAFT packages by state and
    its PR envelopes. Its LKP kᵢⱼ can be one-sided, its PC-SAFT k_B is
    CODATA 2006's, and its natural gas's bubble trace fails
    (`eos/dwsim_test.v` explains each).
  - `tools/gen_m12_bench.py [--exe BENCH_M12_EXE]` (DWSIM, FeOS, teqp and
    V, about twenty minutes, half of it building `tools/bench_m12.v`)
    writes `testdata/m12_bench.json`, step 17's timings, which can't
    reproduce byte for byte. Then `v run tools/benchmarks.vsh`.
  - `tools/gen_m12_thermoc.py` (about five minutes) runs ThermoC's `crit2`
    from DWSIM's `ThermoCS` on parameter files it writes from reflux's data,
    in a scratch tree of hard links and junctions (nothing written into
    DWSIM's folder), and writes `testdata/m12_thermoc.json`. Its PR mixing
    theory is `1FS` (reflux's vdW1); `1F` is another model. Its sets are
    numbered 1: crit2 overflows its stack on 9. A run is stopped at two
    minutes (PC-SAFT's CO₂–n-decane never ends).
  - `tools/gen_m9_dwsim.py [part ...]` writes `testdata/m9_dwsim.json`: the
    parts conversion, equilibrium, gibbs, cstr, pfr and ideal_gas. A part
    not named keeps what the file has; a run that fails writes nothing. pfr
    takes about a quarter of an hour, at dV = 0.001. It imports step 0's
    spike, `spike/dwsim_pfr/run.py`. `REFLUX_TUTORIAL2` names the owner's
    Tutorial 2 file, to check the script's case against it.
  - thermo 0.6.1's flash at a vapour fraction strictly between 0 and 1
    fails on a mixture (`dew` unbound): bisect on its PT flash instead.
  - `spike/dwsim/run.py` is M3 step 0's spike, and
    `spike/dwsim_flowsheet/run.py` M4 step 0's: DWSIM's flowsheets and
    recycle (`docs/spike-dwsim-flowsheet.md`).
  - DWSIM's PR uses rounded constants, saturates pure components on
    ChemSep's vapour-pressure correlation, and has a wrong ideal mixing
    entropy. "What step 5 found" in `docs/spike-dwsim.md` has the details.
    Compare with it by state, and explain each difference.
  - In DWSIM's flowsheets, a failed unit is silent: check every unit's
    `Calculated` and `ErrorMessage`. Its recycle needs its tolerances scaled
    by 1e-8 to close the balances, its pump uses a liquid density that
    isn't PR's, and its flash drum is wrong with two inlets.
  - Its separator's `EnergyImb` is what goes in less what comes out, and its
    wrong mixing entropy moves a two-phase isentropic outlet: 0.42 K in
    step 8's expander. "What step 8 found" in
    `docs/spike-dwsim-flowsheet.md` has the rest.
  - `spike/dwsim_pfr/run.py` is M9 step 0's spike: DWSIM's PFR on the
    owner's reforming case (`docs/spike-dwsim-pfr.md`). `REFLUX_TUTORIAL`
    names the owner's file, to check the script's case against it; the file
    stays out of the repository.
  - DWSIM's PFR holds each section's volumetric flow, Z and pressure at the
    section's start, so its error is first order in dV, and its integrators
    run at 1e-3 relative, which nothing sets. A rate names a reaction's
    species R1, R2, P1, … by their order in its compound list.
  - Ergun's drop needs the gas viscosity. DWSIM's is the mole-fraction mean
    of ChemSep's eq. 102 with Jossi–Stiel–Thodos' correction, 30% below
    Wilke's in hydrogen-rich gas. A PFR's failure is silent too, and a
    reaction above its Tmax is skipped with no error.
  - DWSIM's conversion reactor:
    - It gives every compound a conversion, (in − out)/in, so a product's
      is −∞. A sensitivity study of it plots −∞ with no message.
    - Its conversion is a function of T alone, and isn't checked against
      equilibrium.
    - Its "PR78" package's departures aren't its PR package's with PR78's
      α: they differ from `thermo`'s by 3e-5.
    - Its adiabatic conversion reactor evaluates the expression at the
      inlet's T, not the outlet's.
  - `spike/dwsim_study/run.py` is M8 step 0's spike
    (`docs/spike-dwsim-study.md`): DWSIM's sensitivity analysis, Adjust,
    optimiser and regression. None has an API; each is a form of the
    classic app, run by its button's handler.
    - `DWSIM.Automation.Automation` (the first automation class) makes the
      app's main window unshown. A flowsheet is built with `Automation3`,
      saved, and loaded there as a `FormFlowsheet`; a bare one can't take
      objects. The forms read `My.Application.ActiveSimulation`.
    - A study's failed point records the last point's numbers, with no
      message. After a study, the restored flowsheet doesn't solve again
      here: use one loaded fresh.
    - The flowsheet solver doesn't run an Adjust unless it's marked
      simultaneous; its control panel does. The simultaneous solver at a
      tolerance it can't reach leaves the flowsheet at its derivative's
      last point, 1% off in the varied value.
    - Of the optimiser's 11 methods only `AL_BRENT_B`, bounded Brent's,
      finds an optimum. An objective expression over auxiliary variables
      throws in the nine that aren't Brent's (an index of −1 in its
      `FunctionValue`), unbounded Brent's sets the variable to 0, and
      the DotNumerics methods and IPOPT minimise when asked to maximise.
    - The regression ran and fitted no kᵢⱼ, by any of its four methods.
    - "Background parallel" solves serially.
    - The script's process can take a minute to exit after its last line.
    - Its PFR isn't smooth in its volume (M8 step 13): its outflow matches
      an exact answer to 5e-11 at most volumes and is off by up to 1e-4 at
      others, its integrator's unset 1e-3 tolerance, enough to move a flat
      optimum by 1.5%. A PFR solve of three species at dV 0.01 takes 16 s.
    - A compressor's work differs from reflux's by 1e-5 to 5e-5 on DWSIM's
      own constants, scattered with T: its ideal-gas H and S, integrated
      approximately (M3).
  - DWSIM's activity packages (M6 step 12, `docs/m6-plan.md`):
    - Each is at its defaults an ideal-gas vapour, Poynting on, ChemSep's
      liquid densities and Lee–Kesler enthalpies; its vapour pressures carry
      the full ChemSep's constants, 5e-5 above ChemSep LITE's.
    - Its Poynting term is exp(V·|P − Psat|/RT): below Psat it raises φ.
    - Its UNIQUAC takes each ordered pair's τ's from that pair's own record,
      and holds two inconsistent records for methanol–water.
    - Its Wilson is (Vⱼ/Vᵢ)·exp(−A/(1.9872·T)), V from the liquid's density
      at 298.15 K.
    - Its UNIFAC-LL is its VLE UNIFAC (VLE groups, VLE a for most pairs),
      each group fraction divided by the Q of the compound's Dortmund group
      numbers read in the VLE table.
    - Its three-phase flash: NestedLoops (the default) is right; InsideOut
      adds a vapour where there's none; GibbsMinimization misses splits.
      Its three-phase numbers move from run to run.
  - DWSIM's other reactors (M9 step 10):
    - The equilibrium reactor puts fugacities over 1 atm against K at
      1 bar. Its default tolerances, 0.01 and 1e-3, leave its answer up to
      3e-2 off: set both to 1e-10.
    - The Gibbs reactor needs `CreateElementMatrix()` after the feed is
      calculated. Its first solve from a feed lacking some products
      refuses with "invalid initial estimates", and a second runs. Its
      default IPOPT answer can leave the elements unbalanced by 7e-4, and
      its two solvers agree only to 1e-3.
    - The CSTR reacts nothing in the vapour, kinetic or catalytic, and
      reports success. Its `IsothermalTemperature` defaults to 0 K, and it
      needs a `Headspace`.
    - DWSIM's copy of ChemSep gives water's ideal-gas Cp as eq. 16 with its
      own constants, where reflux's file has eq. 107: 72 J/mol apart at
      1000 K.

## Architecture

The modules depend in one direction: `numeric` ← `tdep` ← `thermo` ←
`components`, and `flash` uses `thermo` and `numeric` but not
`components`. `quantity`, units of measure (M4) and M9's dimension algebra
(compound units, exact rational exponents of kg, m, s, K, mol, A), depends
on nothing, and so do `release`, the release gate's logic, `chem`
(M9), the elements, formulas and SMILES strings, and `affected` (M12),
what a change can reach by the imports, for `tools/affected.vsh`, and
`cmdline`, the command line's framework, which `main` alone uses. `quantity` also holds
reflux's one R, `quantity.molar_gas_constant`, which `thermo`, `activity`,
`kinetics`, `expr` and `fit` take as theirs. `expr` (M9), the
expression language, uses `quantity`, and has M8's dotted names for a
flowsheet's variables; `hydraulics` (M16), a pipe's friction and Beggs and Brill's two phases from
numbers alone, uses nothing, and `flowsheet`'s pipe uses it; `kinetics` (M9), reactions, uses
`chem`, `expr`, `quantity` and `thermo`, and its tests `components`.
`flowsheet` reads a file's reactions into `kinetics` (step 6).
`equilibrium` (M9), chemical equilibrium and the rates' consistency with
it, uses `kinetics`, `flash`, `thermo` and `numeric`, and its tests
`components` and `flowsheet`; `main` uses it for `reflux kinetics check`.
`reactors` (M9), the reactors as flowsheet units, uses `flowsheet`,
`equilibrium`, `kinetics`, `components` (for the viscosity) and the rest;
`main` gives `flowsheet.load` its makers.
`water` (M5a) is water and steam: IAPWS-95 as a `thermo.Model` and water's
transport, over `thermo`, `numeric` and its submodule `water.if97` (IF97 as
steam-table functions, which uses only `math` and `quantity`); its tests use `flash`, and
`flash`'s step-back test uses it, so `water` itself can't import `flash`.
`components` builds IAPWS-95's fluid through it (`Database.iapws95`), and
`main`'s `reflux water` uses it, `water.if97` and `flash`.
`activity` (M6), liquid activity models, uses `numeric` and `expr`; `components`
reads ChemSep's banks and UNIFAC tables into it and builds its models.
`transport` (M5b), a phase's viscosity, thermal conductivity and surface
tension, uses `tdep`, `thermo` and `quantity`, and knows nothing of
component files: `components` builds its compounds (`transport_pure`,
`mixture`, `Setup.transport`, `wilke`), `water` gives water's own through
its `Model` (`water.Transport95`, `water.TransportIf97`), `reactors`' PFR
takes its `Wilke` for Ergun's drop, `flowsheet` keeps a file's model for
its report (`Loaded.transport`, report format 5) and `capi` serves it as
`reflux_transport`. Its tests are external, so they import `components`.
`components` uses `chem` for a compound's formula. `study` (M8) runs a file's studies
and optimisations over `flowsheet`, the latter on `numeric.sqp`, and `main`
uses it for `reflux study` and `reflux optimize`. `study` (M13) also
reconciles readings, on `numeric.least_squares`. `dynamics` (M13) runs a file through time over
`flowsheet`, `flash` and `numeric.rodas4`; `main`, `service` and `capi` use it. `fit` (M8) fits a file's
constants to data over `flowsheet` (which reads `[fit.NAME]`), `kinetics`,
`flash`, `thermo` and `numeric.least_squares`; `main` uses it for
`reflux fit`. `capi` (M10a) is the C API
over the rest, built into a shared library for the Python package in
`python/`.
`sweep`, the flash robustness sweep, is the one module that uses both
`components` and `flash`. `flowsheet` (M4) uses `flash`, `thermo` and
`numeric`, and its tests use `components`.

- **`thermo` is built on one contract.** `Model` (thermo/model.v) supplies
  the reduced residual Helmholtz energy F(T, V, n) = Aʳ/RT and its
  derivatives, with V the total volume and n the mole numbers.
  - Everything else is derived generically from F: the volume roots, P,
    ln φ and its derivatives, H, S, Cp, PIP and Psat.
  - Cubics (`Cubic`, with per-component `Alpha` functions) and the Péneloux
    wrapper `Translated` implement it. CPA and SAFT will too (M12), with no
    change to the flash.
  - The volume solver's tier is `volume_function(t, n)`: F at fixed T and n
    as a function of V, so that the parts in T and n (a cubic's A and B) are
    computed once per root, not on every Newton step.
  - `Cubic.work()` (M8) is `solve_tp` for many states at no allocation: one
    volume function, boxed once, moved to each composition in place, with
    `solve_tp`'s bits. One per thread; the reactors' `Source` uses it.
  - `Fluid` adds the ideal-gas part, for total properties. Its `model` is
    a `PhaseModel` (M6's D3): never downcast it with `as`, which compiles
    and returns zeros. Ask `helmholtz()` for the `Model`, then test that.
  - A model may say what it knows of its isotherms' two branches through
    the optional `Branches` (M5a's D7): a split volume between them, and
    an isotherm with no state. The volume solvers keep to
    them, and `phase_label` labels by the split. IAPWS-95 needs it (its
    dome has spurious roots 1e19 RT below the real phase's); a cubic
    doesn't have it, and its paths are unchanged.
- **`water`** (M5a) holds IAPWS-95: `iapws95()`, the `Model`, F = n·ψ with
  ψ = (R₉₅/R)φʳ + (R₉₅/R − 1) ln δ (D4: its own gas constant, so its tables
  match); its ideal part as a `PlanckEinstein` Cp; `props95`, the release's
  Table 3 on IAPWS's reference, and `reference_offsets`, the constants
  between it and reflux's (D6). Below 251.165 K it has no state.
- **`water.if97`** (M5a) is IAPWS-IF97 with SR3-03 and SR5-05, per kg on
  IAPWS's reference: each basic and backward equation as published, and
  `state_pt`, `state_ph`, `state_ps`, `state_tx`, `state_px`, which choose
  the region, refuse what's outside the range (`If97Error`), and finish
  each backward answer by Newton on its basic equation (D9). Region 3's
  densities keep to their side of ρc below pc, as IAPWS-95's do.
- **`water.If97Phases`** (M5b) is IF97 as a `thermo.PhaseModel`: the
  region map's state, each side's equation across the line, residuals
  against region 2's ideal gas (a `thermo.Polynomial` Cp), so a stream's H
  and S are IF97's plus constants. Its saturation line is region 4's,
  through the optional `thermo.Saturates`, which the flash's paths for one
  compound take (`Path.own_line`); its range through `thermo.NoState`, for
  the searches' step back. It has no F(T, V): TV and UV refuse it.
- **`flash` works for any `thermo.PhaseModel`** (M6's D3): a phase at
  (T, P, n) with ln φ, their derivatives, a label and residual properties.
  `thermo.by_roots(model)` is any `Model` as one, and `tv` alone takes a
  `Model` itself.
  - `stability` is Michelsen's tangent-plane test. Its trials are Wilson's
    vapour- and liquid-like ones plus a nearly pure phase of each component.
    Substitution with DEM is followed by a second-order finish in α = 2√W.
  - `pt` tests stability, then splits: substitution with Rachford–Rice and
    DEM (an extrapolation kept only if it lowers the residual), then Newton
    on G through `numeric.minimize`, then each phase re-verified. Its feed's test stops at the first proof of instability
    once Wilson's two trials have run, and runs the rest only if no split
    from those stands.
  - `tvf` and `pvf` (`vf.v`) find P or T for a given β; bubble and dew
    points are β = 0 and 1. Newton runs on ln K and ln P (or ln T)
    from Wilson's start, with a PT-split start as fallback. Two answers
    are possible near critical points, and `estimate` picks between them.
  - `ph` and `ps` (`ph.v`) take a `thermo.Fluid` and find T from a molar H
    or S, by Michelsen's Q-function. T is bracketed by PT flashes on the
    sign of H(T) − H_spec, narrowed by Brent, and finished by Newton in
    (v, ln T). Only the answer's PT flash is verified. A pure component
    inside its jump at Tsat gets β from the energy balance.
  - `tv` and `uv` (`tv.v`) find P (and T) from a molar V (and U). The finish
    minimises A over the vapour's mole numbers and volume, in F(T, V, n)
    alone, with no volume roots (D5); UV adds ln T and the energy balance to
    that Newton.
  - In a split, the vapour is the phase of lower *mass* density (D6, as
    amended in step 6), not the larger molar volume.
  - Results are `FlashResult`; failures are `FlashError` with a
    `Failure` kind.
- **`numeric`** holds the solvers the flash rests on: LU, Cholesky, `newton`
  for systems (line search or dogleg), `broyden` for systems with no Jacobian,
  and `minimize` (a Levenberg–Marquardt-shifted Newton that knows f's rounding
  through `fscale`). Also `rachford_rice` (accurate for K from 1e-30 to 1e25),
  QAG integration and bisection, and M9's integrators, `dopri5` and `rodas4`
  (`Ode`, `StiffOde`), which return an answer only once every step has met
  the tolerance. M8's `qp` (Goldfarb and Idnani) and `sqp` (Han and Powell,
  `Constrained`, `OptimizeError`) return an optimum only once its first-order
  conditions hold, and `least_squares` (`Residuals`, `LeastSquaresError`) a
  minimum only once its gradient test does. They take what they solve as an interface
  (`Function`, `FallibleFunction`, `System`, `Equations`, `Objective`), never
  a closure: V never frees a closure, and one per flash leaked kilobytes.
- **`components`** runs the data pipeline: ChemSep XML, a strict importer,
  one TOML file per compound in `data/components/`, then the database API.
  The API yields `thermo.Component`, `IdealGas` and kᵢⱼ matrices from the
  vendored `pr.ipd`/`srk.ipd`, taking the first entry listed for a pair.
  - A `Database` opens on a data root, `components/` and `vendor/chemsep/`,
    with `components.open(root, extra)`. The default root is `$REFLUX_DATA`,
    or else the source tree's `data/` (`@VMODROOT`). A fluid's kᵢⱼ and
    Mathias–Copeman α come from its database's root (M10a's D9), never from
    the source tree behind its back.
- **`flowsheet`** is M4's: streams, units, the graph, the solver, the file
  and the reports, and M8's specs.
  - A `Stream` is its molar flows plus the flash that gave its state, so
    it's never half specified. Its H, S and V are its phases'.
  - A `Unit` is `calculate(fluid, inlets) !Outcome` and holds nothing about
    a solve. An energy rate above zero goes into the unit's material.
  - A `Flowsheet` is units with a stream named on each port, and `plan`
    checks it and returns blocks to solve in order. Tarjan gives the blocks
    and Johnson the cycles, and `tear.v` picks the fewest tears exactly, by
    branch and bound, then the fewest second breaks.
  - A file is read by `load` through a `Section` per table, and a `Maker` per
    unit type. Later unit families add makers, so `flowsheet` needn't import
    them (D1).
  - A closed loop (M16) has no feed: `[loop.NAME]` gives what goes round at one of
    its streams, a tear whose flows are held. Its block is always Newton's.
  - `solve` iterates each block's tears, whose variables are flows, P and
    molar H, by direct substitution, Wegstein, Broyden or Newton (M13). A
    `Solution` is only returned with every balance checked: each unit to 1e-10
    on the inlets it used, and the whole to the gap the tears left.
  - A unit's `tangents` (M13) carry its inlets' derivatives to its outlets
    (`Differentiable`); `Carry` takes them through a solved flowsheet, and
    `Loaded.slopes` closes the recycles and specs.
  - A `Section` notes every number its maker reads (`Readings`), so a key
    such as `unit.cooler.outlet_T` can be varied: `Loaded.with` remakes the
    feed or unit by its maker (M8's D4). `Variables` names each stream's and
    unit's variables for expressions, `gas.F`, `cooler.duty` (D3).
  - A spec (`[spec.NAME]`, format 3) is a link in planning from what it
    reads to what it varies, so both land in one block; it's met by Brent
    alone, or by Broyden with the tears, and checked again from the
    solution (D5). `Loaded.solve` solves on the plan made at load.
  - `Loaded.solve_from(Start)` starts from a neighbour's solution (M8's
    D6); a unit implementing `Warm` starts from its last answer.
  - `[study.NAME]` and `[optimize.NAME]` are read into `StudyPlan` and
    `OptimizePlan` (`studies.v`, `optimize.v`); the `study` module runs
    them.
  - A `Report` is a solution, or a failure, in SI: `Loaded.report`,
    `Loaded.failure` or `load_failure`. Its JSON and CSV come from that one
    struct, and its stream table rounds by `math.round`, never printf.
    `main.v` is the command line over it, tested in process by
    `main_test.v`.
- **`dynamics`** is M13's: what the vessels hold, by `rodas4`, with everything between them
  worked out afresh at each instant by the units' own `calculate` (`flowsheet/passing.v`).
  - A vessel's state is `flash.holding`'s, from its amounts and energy, by Newton from the
    state before. The Jacobian is exact, through the units' tangents.
  - `network.v` finds the one thing that sets each flow (a feed, a valve, a held pressure, a
    flow given), or refuses the run with the keys that would.
  - A run that can't go on keeps what it has, with why; one whose balances don't close is an
    error.
- **`cmdline`** is the command line's framework, and knows nothing of
  reflux: a `Command` tree as data, `parse` against it, help rendered from
  it, dispatch to a `Handler`, and `Diagnostic`s. It prints nothing and never
  exits.
  - `commands.v` has reflux's tree and each command's function. A new
    command is an entry in each; `main_test.v` holds the two to each other,
    and each usage line to its command's options.
  - A command line the tree can't refuse, two options that exclude each
    other for one, is the command's to refuse, by `inv.refuse(message)`.
  - Colour is `Style`'s, from what the stream can show (`terminal.v`): help
    and errors alone have any, never a table or a report.
- **`capi`** is M10a's, in progress: the functions `capi/reflux.h` declares,
  and nothing else is exported. Each returns 0 or a negative code with its
  reason in the caller's buffer, takes `i32`, `i64`, `f64` and pointers only,
  and registers its thread with the collector for the call. Handles are ids
  into a registry behind a lock, never reused. The library starts on its
  first call, which mustn't race, so the Python package makes it at import.
  - Text comes out into the caller's buffer, with the room it takes in
    `*needed`, or `REFLUX_TOO_SMALL`. Its formats are components' own: a
    compound is its component file, and a fluid's setup `Setup.to_toml`.
  - Everything a caller can get wrong is checked in `capi` first
    (`REFLUX_BAD_ARGUMENT`), so that what `components` refuses after is the
    data's doing (`REFLUX_DATA_ERROR`). A lookup is `REFLUX_NOT_FOUND`.
  - The header has no `const`: V writes `char *`, and gcc refuses a header
    that disagrees.
  - Many points per call: each input's count is 1 or n, outputs are
    property-major (`out[k*n + i]`), and each point has a status
    (`REFLUX_POINT_*`), NaN when it has no answer. A point with a value that
    isn't finite has no answer (`NOT_FINITE`). `err` holds the first failed
    point's reason, so one point's reason is the call for it alone.
  - Every flash is `reflux_flash(fluid, spec, …)` with one layout (D6): the
    whole's values, then each phase's in the place of its label, liquid (0)
    then vapour (1). A single phase takes its label's place, the other NaN.
- **`equilibrium`** is M9's (D9, D10): one phase, ideal gas or a cubic.
  - `gibbs` minimises G over the amounts the feed's elements allow, and
    `over_reactions` over those chosen reactions allow, both by RAND
    (`rand.v`) in log space, φ updated outside it for a cubic. A row with
    every coefficient of one sign and none of it in the feed drops its
    species first.
  - An answer is returned only once its balance, its stationarity (or each
    reaction's ln Q = ln K) and, for a cubic, its phase's stability hold.
  - `consistency` judges each reversible rate by where it stops along its
    reaction from the equilibrium a state reaches: ΔG/RT there, zero for a
    rate consistent with the Gibbs energies.
- **`reactors`** is M9's (D10): Gibbs, equilibrium over chosen reactions,
  conversion, CSTR and PFR, each a `flowsheet.Unit` with a maker (D1).
  - A maker reads its table through a `Section` whose `context` holds the
    file's format, species, component records and reactions (format 2).
  - A reactor's `Outcome` gives its elements as `conserved`, and the solver
    checks it on them; a PFR's gives its `profile`, and a conversion
    reactor's its `warnings` (an outlet past equilibrium).
  - Rates become each species' source through `Source`, with exact
    derivatives; the PFR and CSTR use them in `rodas4` and `newton`. The
    CSTR continues in its volume where Newton from the inlet fails.
  - What depends on T alone is kept until T moves (M8's D11), and is the
    same number kept or not: each reaction's K, in the rates' `Point`, and
    what Wilke's rule needs (`WilkeAt`), in the PFR.
  - A conversion may be an expression in T, bound in the kinetics' rate
    context with the file's definitions, evaluated at the outlet's T.
- **`activity`** is M6's (D2): a liquid's activity coefficients at T and
  mole fractions, knowing nothing of phases.
  - `Model` is immutable and shared; each thread's `Work` keeps what
    depends on T alone (τ, UNIFAC's ψ and pure-group terms) until T moves,
    and nothing once a T is refused.
  - `eval` returns what was asked for only if it's finite, and refuses a
    composition that doesn't sum to 1 and a parameter that isn't a normal
    double, so a caller normalises x first.
  - Each formula is written once, generic over f64 and `numeric.Jet`, and
    `eval` takes its T-derivatives from the parameters as jets and its
    composition derivatives one xⱼ at a time, n·∂ln γᵢ/∂nⱼ = ∂ᵢⱼ − Σₖ xₖ∂ᵢₖ.
  - A parameter is an expression in T (`Param`), its τ″ from `Expr.jet`.
    ChemSep's banks are written with DECHEMA's R, `A K / (1.98721*T)`,
    confirmed for NRTL's bank and inferred for the others (step 12).
  - `components` reads the banks and UNIFAC tables (`load_pair_bank`,
    `load_unifac`), repairing each self-contradiction and correcting the
    published typos, all reported; `Database.nrtl`, `uniquac`, `wilson` and
    `unifac` build the models.
- **Units are SI inside** (K, Pa, m³, mol, J), with conversion only at the
  edges.
- **No panics reach a caller.** Every failure is a typed error
  (`FlashError`, `NewtonError`, `InputError`, `LookupError`,
  `QuantityError`, `FlowsheetError`), because the Python API (M10a) can't
  catch panics.
- **A solver returns a result only when it has shown the result to be
  right**, meaning its tolerance is met and the split verified. Anything
  else is an error, never a plausible-looking answer.

## Testing practice

- **References and tolerances:**
  - References come from independent sources (`thermo`, `chemicals`,
    CoolProp, mpmath at high precision, brute-force scans). They are stored
    as JSON in `testdata/` with provenance. Tests never call Python.
  - Measure first, then assert a tolerance justified by conditioning or
    rounding, and say why in the test's comment.
  - Model-accuracy deviations and iteration budgets are recorded as
    numbers that can't grow.
- **Check the claim, not the code path.** For example, prove an "unstable"
  verdict with a TPD computed from scratch, and check every split's
  fugacities, mass balance and phase stability independently.
- **Planted-mistake checks for every step:**
  - Mutate one snippet at a time in a scratch copy of the modules (never in
    the repo while a check is running), run the relevant tests, restore,
    and confirm the files match with `cmp`.
  - Each survivor gets a new test, gets its code deleted, or is explained
    in the plan.
  - A mutation that doesn't compile isn't caught: no test saw it. Under `-W`
    an import left unused or a `mut` never changed is an error, so write the
    mutation to keep both used (`if !utf8.validate_str(s) && false`). The
    scripts report it as NO BUILD.
  - A timeout must kill the whole process tree: killing `v` leaves the test
    program it started holding the pipes, and the script waits forever.
- **A NaN passes `x > bound`:** write a bound as `assert x <= bound`, or
  `if !(x <= bound)`. `math.max` carries a NaN through.
- **Keep sensitive states exact.** Where a test state is sensitive to an
  ulp, store the exact double: build it from integers, for instance
  `(915 + k) * 1e4`.

## V notes that bite here

`docs/v-for-go.md` has the full set. The ones that most often break a build
or a test:

- `-W` turns warnings into errors, unused variables among them.
- **Shadowing is uneven:** a local named like a const is always an error
  ("duplicate of a const name"). One named like a function is only a
  notice, but the checks are kept free of notices, so rename it.
- **Results:** `return f()` forwards a result, but inside a `match` or `if`
  arm the call needs `!`. An Option can't be propagated with `?` from a
  function that returns `!T`.
- **Arrays:** a `mut` variable can't alias an immutable array, so use
  `.clone()`. Two `mut` variables share, as Go slices do. There's no `a + b`;
  `a << b` appends every element of b.
- **`-prod` drops a test's asserts:** `v -prod test` passes a failing
  `assert` ("0 asserts"). For an optimised test, `-cc gcc -cflags -O2`.
- **`v vet` doesn't type-check**, so compile what you change, `.vsh`
  scripts included.
- **V reports its own failed builds** to bugs.vlang.io when the C it wrote
  doesn't compile: its version, the OS and the C compiler's error. Set
  `V_C_ERROR_BUG_REPORT_DISABLED=1` when probing V's edges.
- **`-cc tcc` falls back to gcc** when tcc refuses the C, with only a
  warning, so look for it before saying tcc builds something.
- **`==` on arrays of floats compares numbers:** 0.0 equals −0.0, and a NaN
  nothing. For "the same bits", map both by `math.f64_bits`.
- **Structs:** a struct field of function type needs `@[required]` or a
  default. Writing `= false` on a `bool` field is an error, because fields
  are zeroed already.
- **Strings:** `'${x}'` and `"${x}"` both interpolate, so V source built as
  text needs raw strings, `r'...'`.
- **Writing files from the shell:** bash heredocs mangle backslashes, so
  write such files with the Write tool or a Python script. On Windows,
  Python's `write_text` writes CRLF: use `write_bytes`, or
  `newline='\n'`, and keep a script's own `\r` out of non-raw strings.
- **Formatting:** printf-style formats round ties differently under tcc
  and gcc, so round with `math.round` before formatting anything compared
  byte for byte.
- **Shared libraries** need gcc: tcc's Windows DLLs export nothing.
- **Closures are never freed**, so nothing that runs per flash may make one:
  pass a struct with a method, as `numeric`'s interfaces ask.
- **`gc_heap_usage().total_bytes` is batched under gcc:** small allocations
  are counted only when a free list refills, so one call's change can be 0.
  A test may hold an upper bound or "nothing allocated" (tcc's build
  catches it), never a count of work. Count the work itself.
- **A panic can't be caught.** There's no `recover`, so what a library might
  panic on must be kept from it. V's `toml` has got better at this, but still
  reads `1e5x` as 100000, and refuses some things with no line:
  `flowsheet.check_text` refuses those first, so call it before any parse.
- **Module `main`'s functions keep their C names,** unprefixed: one named
  like a C library function (`finite`, in MinGW's `math.h`) builds under
  tcc and fails under Windows' gcc. Build `main` with gcc when you add one.
- **Module names:** not like a vlib module's. `benchmark` broke external
  tests, because V's test runner imports vlib's.
- **Leftovers:** V can leave `.*.v3cc.*/` build folders next to a binary.
  They're git-ignored; delete them.
- **Smart App Control** can refuse V's programs, and V reports it as `failed
  CreateProcess ...: The operation completed successfully`. A refused run
  proves nothing, so a mutation loop must retry it, not count it as caught.
  It's the owner's security setting: don't work around it. See
  `docs/v-for-go.md`, §1.
- **`json2`** leaves a `none` field out unless it has `@[json_null]`, and
  writes a map's keys sorted, so anything ordered goes in an array. `Any.arr()`
  is deprecated, an error under `-W`: use `as_array()`.
  It knows a type by its short name: a struct named like another module's
  type that it decodes breaks the decode (M5b's `transport.MethodUsed`).
- **A `!` in a test function that doesn't return a Result** can turn a typed
  error into a `V panic` with no FAIL line, so a panic in a test's output
  isn't always a panic in the code.
- **Inside `or {}`, `err` is the error,** even where a parameter is called
  `err`: name a C buffer parameter `buf`.
- **`v fmt -w` rewrites a file that doesn't parse,** and can drop lines.
  Compile first; mind an apostrophe in a single-quoted string.
- **`@[has_globals]`** allows `__global` in the file it heads, not its whole
  module.
- **A V shared library starts on its first call,** from whichever thread,
  behind a flag that isn't thread-safe: one call must come first, from one
  thread. A Python thread must be registered with the collector on Windows
  as on Linux (`capi/gc_threads.h`). The collector keeps the first call's
  thread registered for good, and on Linux it aborts once that thread has
  ended, so the library unregisters it unless it's the process's first.
