# M15 plan — a newer V, quicker CI, forms, the start page, themes and easy installs

M15 is six things, chosen by the owner on 2026-12-24:

1. V upgraded, with every answer the same to the bit.
2. Ubuntu's slow tcc job in CI put right.
3. Forms for specs, studies and optimisations, which can only be written as
   text today.
4. The start page of drawings, approved as a design on 2026-12-23, with
   examples to open.
5. Five more themes: the system's, high contrast light and dark, Catppuccin
   Mocha and Gruvbox Dark.
6. Python wheels, and the command line as a download of its own.

It starts once v0.11.0 is released, and ends in v0.12.0.

Status: **approved** by the owner on 2026-12-24, as drafted, with the themes
added (step 10, criterion 6, D13). Step 0's mockups of the forms were approved
the same day, with D7 amended and D19 added. Its V trial is done, with
criterion 1 amended, approved the same day, and its Linux trial on 2026-12-25, so
**step 0 is finished.** It's built on branch `m15`, from `main` at `8d6f71d`.
The trials' and mockups' files stay in `reflux-extras`, the owner's folder
beside the repository.

## What the research found

Checked on 2026-12-24.

### V

- **The pinned V already uses the new compiler.** `.v-version` is `eab77e7`,
  V's `master` on 2026-10-25, not the 0.5.2 release. It tries V3 first and
  falls back to the old compiler if that fails, and its `int` is already 64
  bits. The path-to-1.0 draft said 0.5.3 replaced the compiler. For reflux,
  what 0.5.3 does is **take the fallback away**.
- **So what would break can be found before upgrading:** `v -new-compiler`
  builds without the fallback. The main program and all 218 test files build
  that way under tcc on Windows (step 0).
- **0.5.3 isn't enough.** Both TOML fixes reflux wants came after it (5
  December): `343b1feba`, the `\u` escape (7 December), and `1d070e411`, the
  digits-and-dash key (9 December). `weekly.2026.50` (10 December) has both.
- **The distance:** 3,073 commits to 0.5.3, 8,658 to `master` on 2026-12-24.
- **What in 0.5.3's changelog could touch reflux:** float parsing and
  printing (`strconv`), json2's decoder, the collector on Windows, the module
  cache, `os.execute` and `os.system` deprecated.

### CI

From run 51547361677 (218 test files, four at a time), in seconds:

| Job | Compiling, summed | Running, summed | Elapsed |
|---|---|---|---|
| Ubuntu tcc | 12,877 | 4,236 | 4,287 |
| Ubuntu gcc | 3,589 | 1,334 | 1,234 |
| Windows tcc | 3,106 | 3,995 | 1,997 |
| Windows gcc | 8,233 | 2,127 | 2,596 |

- **The cause is V's module cache.** `check.vsh` passes `-nocache` for gcc
  alone, since the cache made gcc's builds three times slower. On Linux it
  does the same to tcc's. In WSL, `quantity_test.v` took 16.2 s and 16.5 s
  with the cache and 6.4 s without. Four of `numeric`'s tests built at once
  took 19.2 s with it and 6.3 s without.
- **What that should save:** if tcc's compiling falls to about gcc's, the
  tests take about 33 minutes instead of 71. That's arithmetic, not yet a run.
- **Then one test file is the floor.** `eos/flash_test.v` runs for at least 28
  minutes under Ubuntu's tcc, 19 under Windows' and 7 under Ubuntu's gcc.
- **Windows' gcc job is next,** 62 to 72 minutes over the last three runs.

### Specs, studies and optimisations

- **The service can write most of it.** `reflux/edit`'s `add`, `set` and
  `remove` know `spec`, `study` and `optimize` tables, though its tests edit
  only specs. A renamed stream is renamed in expressions too. `rename` takes a
  unit, stream, definition or reaction, so **renaming a spec, study or
  optimisation has to be built** (step 4).
- **The application already lists and runs them,** from the tree.
- **What's missing** is the forms, and two answers for them to offer: which
  numbers can be varied (`Loaded.inputs()`, served to Python by the C API but
  not by the service) and which variables an expression can name.
- **A pattern to follow:** a column's specifications (`SpecsPart.svelte`)
  wait in the form until they're whole, so the file never holds half of one.

### The start page

- The mockup is in `start-page/`, and `MERGING.md` lists what it needs.
- The application ships no examples. The mockup's eight are test files in
  `testdata/flowsheets`.

### Themes

- **The colours are chosen.** They're in the start page mockup
  (`start-page/themes.css`, 32 a theme), and `tools/check-themes.mjs` measures
  them. The owner kept all five after seeing them.
- **The editor knows one dark theme by name** (`ui/src/editor/host.ts`), so
  another dark one would get the light base.
- **The contrast test names Light and Dark itself,** so it wouldn't check a new
  theme.
- **The window's title bar follows Windows,** not reflux.
- **An exported plot takes the theme's colours,** so Dark gives a dark figure.
- **Dark's two liquids are hard to tell apart** with deuteranopia: 5.9 apart,
  where Light's are 13.7. `--liquid` #4cc4c8 and `--liquid2` #b598f7 make it 8.

### Installs

- **The Linux library built here needs glibc 2.43,** Ubuntu 26.04's, for one
  function, `remainder`. A wheel made from it would be refused nearly
  everywhere else.
- **PyPA's `manylinux_2_28` image** (AlmaLinux 8, GCC 14) is made for this: its
  wheels run on glibc 2.28 and later.
- **One wheel an OS is enough.** The package uses `ctypes`, so a wheel isn't
  tied to a Python version.
- **The data root is compiled in** (`default_root`, the source tree's `data/`),
  so a downloaded `reflux` finds no data unless `REFLUX_DATA` is set.
- **The application's Linux service** built in WSL needs glibc 2.38, so 0.11's
  Linux packages shouldn't run on Ubuntu 22.04 or Debian 12. Not tried there.

## Exit criteria

1. **V is upgraded and no answer moved.**
   - Every golden report has the same bytes from the old V and the new, on both
     OSes, under tcc and under gcc. **Amended in step 0,** approved on
     2026-12-24. It read as if tcc's reports and gcc's were the same as each
     other. They never were: 18 of the 19 differ in their last digits on either
     V, within the 1e-9 their tests allow.
   - The Python tests that compare bit for bit pass, and the flash and column
     sweeps write the same documents.
   - Each workaround for a V bug that's now fixed is gone, or its comment says
     why it stays.
   - No timing in `docs/benchmarks.md` is more than 10% slower, or it's
     explained.
2. **CI is quicker with nothing dropped.** Every job finishes within 45
   minutes on three runs in a row, the limit is back at 60, and the same tests
   run with the same tolerances.
3. **Specs, studies and optimisations need no text.**
   - Each can be added, changed, run, renamed and removed in the application.
   - Every key the file format gives them is in a form, held to what the
     readers read, as the unit forms are.
   - Each change is one `reflux/edit` and one undo, keeps every other byte, and
     has its row in `ui/parity.json`.
4. **A form explains itself.** A refusal is shown beside the field it's about,
   in reflux's own words, and the file never holds a half-made table.
5. **The start page is the approved one:** recent files drawn with their
   phases and last result, a file that has gone, the examples, and the first
   run with no recent files. The window still opens within M14's two seconds.
6. **Seven themes to choose from,** the five new ones with Light and Dark.
   - Text is at least 4.5:1 on everything it's drawn on, and 7:1 in high
     contrast. The test reads the list of themes, so none can go unchecked.
   - The phases measure at least 8 apart in every theme, with each common kind
     of colour blindness.
   - The main window and the diagram have a reference screen in each.
   - The system's theme follows the system as it changes.
7. **The examples ship.** A test loads, solves and draws each. Opening one
   makes an unsaved copy, and nothing can write to the original. **Amended in
   step 8** (it said eight; there are twenty-five), approved on 2026-12-26.
8. **`pip install` works with no compiler.** The wheel installs and solves the
   reference flowsheet in Windows Sandbox and in Ubuntu 22.04 and Debian 12
   containers, none of which has V, gcc or the repository.
9. **The command line works from its folder.** Unpacked on those same
   machines, `reflux solve` runs with no variable set.
10. **It looks and works like the rest:** the mockups approved first, screens
   held in light and dark, contrast, and every control by keyboard.
11. **Released as v0.12.0,** with its docs and the exit review.

## Decisions

| # | Decision | Choice | Why |
|---|---|---|---|
| D1 | Scope | The six above, and nothing else from the path-to-1.0 draft's M15. | The owner's choice. What's left out is listed below. |
| D2 | Which V | `weekly.2026.50`, or a later commit if step 0 finds a reason. Pinned by commit, as now. | 0.5.3 lacks the two TOML fixes. CI also needs a `vlang/vc` snapshot naming the exact commit, and this one has it (`c5e0272`). **Step 0 found no reason to move:** its one V fault that reaches reflux is a single line in a test (below). |
| D3 | Order | The cache fix first, on its own, then V. | It's a few lines, and it makes every push after it quicker, the upgrade's most of all. |
| D4 | Pull requests | Two: steps 1 to 3 (CI and V), then everything else. | If an answer moves later, we know it wasn't V. |
| D5 | If V moves a number | Stop, find the cause, and bring it to the owner. Goldens are never regenerated to make the upgrade pass. | A silent change is what the goldens are there to catch. |
| D6 | The long test | `eos/flash_test.v` stays one file. **Amended before step 3**, approved on 2026-12-25 (it said a file for each model, sharing one helper, with the same states and tolerances). | The split was for running four short files side by side. The new V builds a module's test files into one program and runs them in turn, and every job is under 45 minutes without it. |
| D7 | Where the forms are | A spec's form opens on the diagram, like a unit's. A study's or an optimisation's is at the top of its own document, above its results. **Amended in step 0** (it said the right pane), approved on 2026-12-24. | A spec belongs to the flowsheet; a study is something you run and read. The right pane has been results only since the owner's review of 2026-12-23. |
| D8 | Choosing what to vary | A list of the numbers the file gives, grouped by feed and unit, with their present values. Also "Vary this…" on a unit's own field. | Nobody should have to know that a key is spelled `unit.cooler.outlet_T`. |
| D9 | Writing an expression | Pick a stream or unit, then a property, then a component, and the name is put in for you. Typing still works, with completion. | Most targets are one variable and a number. The language stays there for the rest. |
| D10 | Half-made forms | They wait in the form, as a column's specifications do. | The file format stays at 9. |
| D11 | New service methods | `reflux/inputs` and `reflux/variables`, from the code the solver itself uses. The first's twin is Python's `inputs()`. **Amended in step 0:** a third, `reflux/expression`, for D19's present values. | The application never works out for itself what can be varied, or what an expression is worth. |
| D12 | Examples | A folder of their own, `examples/`, begun from the test files, with an index of titles, levels and descriptions. **Amended in step 8:** begun from the owner's lessons too, so twenty-five and not eight; approved on 2026-12-26. | Test files change for the tests' reasons, and their comments talk to us, not to a newcomer. |
| D13 | Themes | The five, and no more before 1.0. A theme changes colours alone, and each keeps its meaning. Exported plots are in Light unless you ask for the theme's. | Later milestones add colours (solids, power), and each has to be chosen again for every theme. A figure usually goes on white paper. |
| D14 | Finding the data | `$REFLUX_DATA`, then `data/` beside the program, then the source tree. The Python package passes its own copy. | An unpacked folder just works, and nothing changes for developers. |
| D15 | Linux builds | The wheel and the command line are built in `manylinux_2_28`. If V won't build there, `manylinux_2_34`. **Step 0:** it does, so the fallback isn't needed. | One build that runs on most distributions in use. |
| D16 | Where downloads go | On the GitHub release, beside the installers. PyPI too, once the owner has an account and the name is settled. **Settled in step 12** (the owner, 2026-12-26): `reflux-sim`, still `import reflux`, since `reflux` there is another project's. | Publishing under a name is the owner's to do. |
| D17 | Checks | `tools/affected.vsh` inside a bundle; a full tcc check at the end of B and of E. | V touches everything, so B has to have one. |
| D18 | Version | v0.12.0. File format 9, report format 8 and ABI 2 stay. | Nothing here changes what a file or a caller means. |
| D19 | What the mockups added | Five things: "Use these values" on an optimum, a study's Plot button, the diagram marking what an open spec varies and reads, the present value beside each expression, and one unit for both ends of a range. **Added in step 0,** approved on 2026-12-24. | Each came from drawing the forms on a real flowsheet. |

## Steps

| Bundle | Steps | Ends with |
|---|---|---|
| A | 0 | Spikes, and mockups for the owner |
| B | 1 to 3 | CI and V; a full check; the first pull request |
| C | 4 to 7 | The forms |
| D | 8 to 10 | Examples, the start page and the themes |
| E | 11 to 14 | Installs, the release and the review; a full check; the second pull request |

C waited for A's mockups, which are approved. B, D and E didn't need them.

### 0. Spikes and mockups
- **V — done** on Windows (2026-12-24): every test file built with
  `-new-compiler` on the pinned V, then the new V in a folder of its own. It
  builds reflux and moves no answer. "What the V trial found", below.
- **Linux — done** (2026-12-25): V, the library and the command line build in the
  `manylinux_2_28` image, and run on Ubuntu 22.04 and Debian 12. "What the Linux
  trial found", below.
- **Mockups — done,** approved by the owner on 2026-12-24: a spec's form, a
  study's, an optimisation's, the list of what can be varied and the expression
  picker. They're in `reflux-extras/forms/`, with real results behind them, and
  the application follows them. What drawing them found is in steps 4 to 7.

#### What the V trial found

`weekly.2026.50` (`c5e0272`) against the pinned `eab77e7`, on v0.11.0
(`2bb6648`), on Windows. It's all in `reflux-extras/v-trial/`, and the reflux
folder wasn't touched.

**No answer moved.**
- **Goldens:** all 19 are the same to the byte as the committed ones under tcc,
  and the same from both Vs under gcc.
- **Commands:** 13 runs (solves, a study, an optimisation, a fit, envelopes,
  steam tables and kinetics) print the same but for their own run times.
- **Maths:** 43,000 results from 17 functions, the same bits.
- **Tests:** all 218 pass with the changes below. As the code stood, 211 passed,
  3 didn't build and 4 failed.
- **Python:** all 260 tests pass on a library built by the new V, the bit-for-bit
  ones among them, with two of the changes below. As the code stood, 259 did.
- **fmt, vet, the build under `-W` and the smoke runs** pass. `vet` gains 270
  notices suggesting fixed arrays.

**It isn't slower.** An envelope took 2.73 s against 2.81, an optimisation 5.39
against 5.38, and `eos/flash_test.v` 3,097 s of processor time against 3,141.
Those are tcc builds. The `-prod` benchmarks are step 2's.

**Eleven files need a change,** saved as `v-trial/reflux-fixes.patch`:

| File | Change | Why |
|---|---|---|
| `fit/rates.v`, `components/quality/activity.v`, `components/activity_test.v` | A `match` given the cases it missed | The new V insists on every case. None of the missing ones can be reached, so no released answer was wrong. |
| `tools/python.vsh` | `--exclude-all-symbols` for the Windows library | The new V has gcc export every function from a DLL, about 4,860 of them, whatever the `.def` file lists. |
| `python/tests/test_library.py` | One name allowed besides the header's, on Windows | The new V exports a table of its own, `_v_interface_exports`, from every library, and has no way to leave it out. It's data that nothing in reflux or Python reads. |
| `tools/remake_bench.v` | `:>11` written `:11` | `>` is refused in a format now. |
| `capi/flash_test.v` | Three arrays compared by their bits | They hold NaN, and arrays of floats are now compared as numbers. |
| `components/file_test.v` | `inf` and `nan` refused as "not finite" | V's TOML reads them as numbers now. reflux still refuses them. |
| `service/spans_test.v`, `service/server_test.v` | The new wording, and a lone surrogate let through | V's TOML and json2 changed. |
| `service/language_test.v` | The two halves of an `&&` swapped | A V fault: `name && 'two words'` is misread. Fixed in `c6ab515bf` (16 December), after this V. It's the only such line. |

**A small fault in 0.11.0,** V's own. A stray letter straight after a whole
number is ignored, so `efficiency = 1x` solves as 1. The new V refuses it, but
reflux then shows V's words with no line number (step 2).

**Not tried:** the two sweeps and the `-prod` benchmarks. They're step 2's,
under criterion 1.

#### What the Linux trial found

The same V and the patched v0.11.0, in PyPA's `manylinux_2_28` image (AlmaLinux 8,
glibc 2.28, gcc 14.2, `sha256:bebc4d84…`). WSL has no Docker, so the scripts in
`reflux-extras/linux-trial/` unpack the image and run it with `bwrap`.

**It builds there with no workaround.** V takes its usual `make`, and picks an
older tcc by itself, since its newest needs glibc 2.38. The library and the
command line build as `tools/python.vsh` builds them.

| Built on | The library needs | The command line needs |
|---|---|---|
| Ubuntu 26.04 | glibc 2.43 | glibc 2.38 |
| The image | glibc 2.17 | glibc 2.17 |

**They run on plain Ubuntu 22.04 and Debian 12,** with no compiler:
- all 19 golden flowsheets, a study and a steam table, with the network off;
- all 260 Python tests on a portable Python 3.14: 259 on each, and the one that
  needs `nm` in the image. It lists exactly the header's 31 functions.

**The answers are the same.**
- **Old V against new,** on WSL's Ubuntu: the 19 goldens are the same to the byte,
  under gcc and under tcc. With Windows' result, that's criterion 1's first point
  met in the trial.
- **One program on three systems:** 21 reports, the same bytes on Ubuntu 22.04,
  Debian 12 and Ubuntu 26.04.
- **The image's own glibc 2.28 moves last digits,** by at most 2e-13 but for where
  the reformer's integrator puts its steps (5e-8). Nothing between 2.28 and
  2.35 was tried.

**The V tests, all 218 with gcc in the image:** 217 pass. The other,
`fit/fit_test.v`, gets its kᵢⱼ right but in 5 iterations where it allows 4. The
same program takes 4 on Ubuntu 22.04 and Debian 12, so it's glibc 2.28's maths
again. CI doesn't run the V tests in this image, so the limit stays.

**It isn't slower:** three flowsheets take the same time from either build, 45 to
60 ms each at best.

**For steps 11 and 12:**
- Downloads are built with gcc. A tcc build needs `libatomic`, which a plain
  Ubuntu doesn't have.
- CI needs a V built in the image, about 8 minutes here, with a cache of its own.
  The V that Ubuntu's jobs build needs a newer glibc.
- The application's service is the same command line, so it could be built there
  too. Its window would still be built on Ubuntu 22.04 or later, for WebKitGTK 4.1.
  Neither has been tried.

### 1. The cache fix
`-nocache` for tcc on Linux in `check.vsh`, measured on CI before and after.
Windows' tcc keeps the cache unless a run shows it's slower.

**Built on 2026-12-25; CI's run is still to come.** `check.vsh` and
`affected.vsh` now pass `-nocache` to every build but Windows' tcc's.

Measured in WSL with Linux's tcc, one build at a time, on a cache another test
file had filled, as CI's is:

| Test file | Cache | Processor time | Peak memory |
|---|---|---|---|
| `flowsheet/units_test.v` | with | 144 s | 3.7 GB |
| | without | 50 s, 51 s | 0.5 GB |
| `flash/pt_test.v` | with | 62 s | 1.4 GB |
| | without | 24 s, 44 s | 0.3 GB |

- **The memory matters as much as the time.** `check.vsh` builds four test files
  at once. Four at once with the cache ran WSL's 6.9 GB out, and Linux killed two
  of eight builds, both times it was tried. Without it all eight built, both
  times, in 130 s and 61 s.
- **The laptop was busy** with other work, so these are processor times. The two
  without the cache were taken before and after the one with it.
- **Small files are mixed.** The second build of `numeric/newton_test.v` in a row
  took 3 s with the cache and 8 s without. CI builds each file once, so it never
  gets that.
- **The scripts run:** `affected.vsh` on Windows and in WSL, its three test files
  passing on both, with `-nocache` in its commands in WSL and not on Windows.
  `check.vsh` ran with `--list` alone; CI runs the rest of it.
- **CI before the change:** the Ubuntu tcc job took 46, 49 and 57 minutes over
  the last three runs on `main`.
- **CI after it** (run 51767010117, every job passing): 36.5 minutes. GitHub's
  machines vary, so the fair comparison is a run of branch `cli` the same day,
  without the fix, whose tests took as long to run (67.5 minutes, summed, against
  67.7). Its compiling took 209 minutes to 55 here, and its test phase 69 to 35.5.
  Over nine runs without the fix, compiling took 2.5 to 3.1 times as long as
  running; with it, 0.8. The same 218 test files ran.
- **Left for step 3,** in that run: Ubuntu's gcc job 49 minutes, Windows' tcc 48 and
  Windows' gcc 73, against criterion 2's 45. `eos/flash_test.v` ran 24 minutes under
  Ubuntu's tcc and 30 under Windows', the last 5 to 10 of each with nothing beside
  it. Windows' gcc spends 153 minutes compiling to 47 running, so splitting that
  test won't bring it under.

### 2. The new V — done
The pin, whatever it breaks, and the workarounds it makes unnecessary, each
taken out with its test still passing. Then the goldens, the sweeps, the Python
tests and the benchmarks (criterion 1). `docs/v-for-go.md` corrected where V
has changed.

**Built on 2026-12-25.** `.v-version` is `c5e0272` (`weekly.2026.50`, which calls
itself 0.5.3). CI builds V from `vlang/vc`'s snapshot of that commit, `7a010ae5`,
with nothing else to change.

**No answer moved.**
- **Goldens:** all 19 written again with the new V are the same bytes as the old
  V's, on Windows and on Linux (WSL), under tcc and under gcc.
- **Sweeps:** the old V and the new write the same two documents to the byte. The
  flash sweep's, 10,000 flashes, is the committed one. The column sweep's, 1,200
  columns, differs from the committed one in four lines on either V: that document
  dates from M7, and something since has changed which method solves a few columns.
  Every outcome is the same. It's left as it was, and is in `docs/deferred.md`.
- **Python:** all 260 tests pass on the library the new V builds, the ones that compare
  the C API with the V API bit for bit among them.
- **Tests:** all 218 test files pass on Windows under tcc: the 210 that the
  changes reach, by `tools/affected.vsh`, in 69 minutes with other work running,
  and the other eight by themselves. Formatting, vet, the build and the smoke runs
  pass. The 15 files whose code or tests changed most pass on Linux too. The full check comes at the bundle's end (D17).
- **Speed:** no published timing is more than 10% slower, and over 56 of them the new V
  is 2.3% faster. Old and new took turns, ten rounds, both built `-prod` with gcc, and
  every answer the programs check was the same. Four looked over 10% slower at first:
  - a gas condensate's flash and M10b's study were noise, level over twenty rounds;
  - M10b's solve is level over 1,200 solves (23.4 ms against 23.3 at the middle);
  - a bubble point on NRTL is 17% slower in a run of 24 calls and 2% in one of 150.
    The new V's first dozen calls, before the first garbage collection, take about
    12% longer. `docs/benchmarks.md` has it from 200 rounds.

  `docs/benchmarks.md` keeps its figures: writing it again needs DWSIM's runs too.

**A number with something after it is refused, at its line.** V's TOML reads
`1e5x` as 100000 and `1e` as 0, on both versions, and 0.5.2 took `1x` for 1. The
new V refuses `1x`, but with no line. `check_text` (`flowsheet/file.v`), which
runs before V's parser, now refuses all of them as "`1x` is not a number". A whole
number past 64 bits, which 0.5.2 could read as 0 and the new V refuses in words
about lossless representation, is refused with the way to write it: with `.0`.

**`\u` escapes are read.** reflux refused every one, because V's checker could
panic on it. Now a file may have them, and what followed from the refusal went
too:
- the service finds a unit whose name is written with one (`unquote` in
  `service/spans.v`);
- `flowsheet.write` escapes every control character, where it wrote most of them
  raw. The service's edits use that writer, and Python's builder escapes them the
  same way, where both refused them.

**Workarounds.** Gone, their faults fixed:

| Where | What it was |
|---|---|
| `flowsheet/file.v` | the refusal of `\u`; a mixture's transport copied field by field |
| `quantity/quantity.v` | a unit's error copied field by field |
| `cpus_windows.c.v`, `cpus_nix.c.v` | a count of the processors, now `runtime.nr_cpus()` |

Kept, each comment saying why:
- **Two refusals in `check_text`,** a key of digits and a dash with no `=`, and
  nesting past 32. V now refuses both by itself, but with no line.
- **The rest,** whose faults are still there: closures never freed, an Option set
  from `f() or { none }`, `$for` over a field that's an Option of a struct, an
  embedded interface's methods, `try_lock` on Windows, and TOML's rows of decimals
  on lines of their own.

**Tests that say "to the bit" compare bits,** in the five files step 0 named.

**Found:**
- **`v test` stops a test program after 300 seconds,** and calls it failed. Step 0
  missed it, having built and run each test by itself. Six of reflux's tests take
  longer alone, `eos/flash_test.v` 51 minutes on a busy laptop and 20 on CI's
  Ubuntu. `check.vsh` and `affected.vsh` now allow an hour (`VTEST_TIMEOUT`).
- **`v test` builds a folder's tests into one program,** and runs them file by file
  if it fails. It's V's default, and it's kept: a failure planted at the end of
  each file of one group was caught in all five, each blamed on its own file.
  What it saves CI is step 3's to measure.
- **`-cc tcc` falls back to gcc** when tcc refuses the C, with only a warning.
- **`service/run_test.v`'s heap test failed twice,** once in the touched tests and once
  in CI's first run on the new V (Windows' tcc, 274 kB against 262), as it had in CI
  on the old V. It isn't a leak: read every 25 runs over 12,000, the live heap ends
  within 40 kB of where it began, on both Vs. The test took one reading at each end,
  and one can be high. It now has branch `bug-fixes`' form, word for word: the least of
  sixteen at each end, and 128 kB allowed. That passed three times with four copies
  running at once, and caught a planted leak of 48 bytes a run.

**CI's first run on the new V** (51804571221) passed but for that test. With step
1's run before it, on the old V, in minutes:

| Job | Whole job | Compiling, summed | Running, summed |
|---|---|---|---|
| Ubuntu tcc | 36.5 → 27.0 | 55 → 16 | 68 → 57 |
| Ubuntu gcc | 49.0 → 33.4 | 87 → 25 | 36 → 26 |
| Windows tcc | 47.7 → 27.0 | 71 → 17 | 93 → 60 |
| Windows gcc | 72.8 → 38.8 | 153 → 39 | 47 → 27 |

Building a folder's tests into one program is what cuts the compiling. The new times
include building V, 2 minutes. Every job is under criterion 2's 45 minutes, on one run
of the three it asks for. GitHub's machines vary by up to 1.6 times.

**The second** (51813799820) passed all four test jobs, in 22, 28, 24 and 43.5 minutes,
and failed a browser test on Windows, "a feed from the palette", as `main` had once
that morning (run 51744974360). The application was right and the test hurried: a
flowsheet's first solve opens the results beside the drawing and narrows it, and the
test measured the canvas just before that and clicked just after, on the results. The
solve delayed by 130 ms made it happen here, one run in sixteen. The test now waits for
the solve and its results, and passed nine runs at delays from 110 to 400 ms.

**The third** (51822666445) passed every job: the tests in 22, 33, 24 and 33 minutes,
the application's jobs in 11 or less. So every job has finished within 45 minutes on
three runs in a row, criterion 2's time, with the same 218 test files and 260 Python
tests. The longest of the three was Windows' gcc, 43.5 minutes in the second.

**Planted mistakes:** 37 in the new code (`check_text`'s numbers, the
writer's escapes, `unquote`'s, a unit's error): 30 caught, 5 after tests were
added (a bad number after a comma on the same line, a key that begins with a
dash, `1.5e-3x`, whose dash is where a date's is, the delete character, an
escape one digit short), 2 whose code went (the scan's care for a `:`, which
changed nothing).

**For 0.12.0's CHANGELOG:** `\u` escapes read; `1x`, `1e5x` and `1e` refused, where
0.11.0 read 1, 100000 and 0; a whole number past 64 bits refused, where 0.11.0's V
read 18446744073709551616 as 0; control characters written as escapes.

**For the owner:** the V installed on this machine is still 0.5.2, and `bug-fixes`
still pins it. Once `m15` merges, it needs updating to `c5e0272`; `check.vsh` says
so when the two differ.

### 3. CI under its limit — done
The cache measured again on the new V, for all four jobs. If Windows' gcc job is still over 45 minutes, its tests are shared
between two jobs. The limit back to 60.

**Found before it began** (2026-12-25), so D6 was amended and `eos/flash_test.v` isn't
split: on the new V the split alone gains nothing.
`v test` builds up to 32 of a module's internal test files into one program and runs
them one after another, so four files in `eos` would be one program again
(`VTEST_LIST_UNITS=FILE v test eos` lists what it would build: `flash_test.v` is already
with `association_test.v`, `lkp_test.v` and `pcsaft_test.v`). That program runs 18
minutes under Ubuntu's tcc, the last 6 or more with nothing beside it. Kept apart, the
four could save the tcc jobs, at 22 to 27 minutes, 5 to 7 at the most (all the work
shared evenly by four), and the gcc jobs, the longest, less than one. No job is over 45
minutes, so Windows' gcc needs no sharing.

**The cache on the new V** (2026-12-25). `v test` with V's module cache and with
`-nocache`, side by side, one build at a time each. First `flowsheet/units_test.v` on
an empty cache, as a CI job begins, then 13 other test files on the cache it left:

| Build | Empty cache, processor time | Filled cache, processor time | Largest process |
|---|---|---|---|
| Linux gcc, with | 106 s | 161 s | 731 MB |
| Linux gcc, without | 57 s | 138 s | 355 MB |
| Linux tcc, with | 55 s | 119 s | 730 MB |
| Linux tcc, without | 28 s | 101 s | 356 MB |
| Windows gcc, with | 76 s | 235 s | 799 MB |
| Windows gcc, without | 84 s | 235 s | 799 MB |
| Windows tcc, with | 126 s | | 903 MB |
| Windows tcc, without | 124 s | | 903 MB |

- **On Linux the cache still costs time,** about twice as much on an empty cache and a
  sixth more on a filled one, though far less memory than the old V's 3.7 GB.
- **On Windows there's no cache.** V keeps one for its own tcc on macOS and Linux alone,
  and for a gcc in `/usr/bin` or `/bin` alone, which on Windows it never is
  (`V3_CACHE_TRACE=1` prints the reason). Both runs left nothing in it. The 76 and 84 s
  are one build after the other, so they're the laptop's own spread. Windows' tcc was
  timed once, on `quantity`, `expr`, `kinetics/law_test.v` and `flowsheet/units_test.v`.
- **So `check.vsh` and `affected.vsh` pass `-nocache` to every build,** and the exception
  for Windows' tcc is gone. No job's builds change by it.

**The limit** is back to 60 minutes for the four test jobs, whose longest run on the
new V was 43.5. CI also stops a test program after 40 minutes, so that one that hangs is
named before its job is cancelled; its longest takes 19.

**Bundle B's full tcc check** (D17) passed on 2026-12-25 on the new V: 218 test files,
fmt, vet, the build and the smoke runs, in 56 minutes.
- **The `eos` program ran 47 of them,** near the hour that `check.vsh` and
  `affected.vsh` allowed. V kills a group that passes its limit and runs its files one by
  one, which would add an hour or more, so both now allow 90 minutes. That was changed
  after the check, and both scripts compile and list their tests with it.
- **Splitting that program would save this check** 13 minutes at the most, by the same
  even sharing (43 against 56). D6 was amended on CI's numbers alone.

No planted mistakes: the step changed flags and limits, no code that a test reads. CI's
run on the commit (51839092138) shows the limits right: every job passed, the tests in
24, 36, 31 and 31 minutes. That's four runs in a row under 45, now with the limit at 60,
so criterion 2 is met.

**`main` merged into `m15`** (2026-12-25, at `2dc9865`): the command line's framework
(PR #18) and the bugs from the worked examples (PR #19), which were written on the old V.
- **Two conflicts in code,** each `main`'s logic with the new V's call in it:
  `study_command.v` counts the processors by `runtime.nr_cpus()`, and
  `service/edit_ops.v` writes a stream's name by `flowsheet.basic_string`.
  `main_test.v` merged without one but didn't compile: its test of the processors now
  asks `workers`. The notes' two conflicts kept both sides.
- **Tested together on Windows:** the full tcc check (219 test files, 52 minutes, with
  `tools/executable.vsh`), 260 Python tests, Vitest's 952, svelte-check, ESLint,
  Prettier and the 52 browser tests. Linux is CI's to show.

### 4. What the forms ask — done
`reflux/inputs`, `reflux/variables` and `reflux/expression` (D11), documented,
fuzzed and in the parity table. `rename` for specs, studies and optimisations,
and the edits tested on every key of all three.

- **`reflux/inputs` says which numbers can't vary alone.** Varying one mole
  fraction or one split fraction fails at every other value, since they must sum
  to 1. The list shows them with that reason.
- **`reflux/expression`** takes an expression that needn't be in the file yet,
  and gives its value at the last solve, its unit, its words and its typeset
  form, or why it doesn't read.

**Built** (2026-12-26): `service/forms.v`, the three requests, each answered from the
text's last load, and with a value from the document's last solve.

- **`reflux/inputs`** is `Loaded.inputs`, so it's Python's `inputs()` key for key and to
  the bit. What can't vary alone is found by asking: each feed or unit is read again with
  the value a thousandth either side (`Loaded.takes`), and only what's refused both ways is
  said to be fixed. Checked on every golden flowsheet: each input said to be free is taken
  at another value by a study's own `Loaded.with`, and each said to be fixed is refused.
- **`reflux/expression`** gives an equation's two sides, its limit's number and unit, and
  whether it holds at the last solve. `(product.T in degC) = 25` is taken apart as
  `product.T`, 25 and °C, since an equation takes no other unit with an offset.
- **The edits:** `rename` for the three tables and for a study's output, wherever the file
  uses it; and `input`, a number put back in the unit the file has it in, to ten figures,
  which "Use these values" is made of. A flowsheet in an older format moves to 9 by itself
  when its first spec, study or optimisation needs it.
- **Held to the readers:** `flowsheet`'s readers list every key they know, and
  `ui/test/fixtures/plan_keys.json` holds the forms to that list, so a new key fails a test
  until a form has it. Two more fixtures hold the application's reading of an input and of
  an equation to the service's.
- **The parity table** has fourteen new actions: each of the three added, changed, renamed
  and removed, a study's output renamed, and an optimum put in the flowsheet. Each leaves
  the text its operations say, solved the same by the command line. The three requests are
  listed as reading only. All of it is in `docs/service.md` and the fuzz test.

**Bugs found:** a renamed stream wasn't renamed inside an optimisation's constraints, nor a
unit in a study's sensitivities, since both lists were marked as plain text after they were
marked as names. V's TOML refuses `[study.s]` after `[study.s.report]`, which TOML allows
(`docs/v-for-go.md`), so an edit puts a table before its own sub-tables.

### 5. Specs — done
The form, "Vary this…" (D8), the expression picker (D9), and the tree's "New
specification…". After a solve it shows the value found.

- While the form is open, the diagram marks what the spec varies and what it
  reads, with a dashed line between them (D19).
- A target out of reach is refused in Pa today, whatever the file or the session
  uses ("from 100000 Pa to 2000000 Pa"). It should use the units the range was
  given in.

**Built** (2026-12-26): `SpecForm`, on the diagram where a unit's form is.

- **What to vary** (`InputPick`) is a list by feed and by unit, each number with its
  present value, searched by typing. One that can't vary alone is there with its reason.
- **What to meet** (`ExpressionField`) is picked a step at a time or typed, with completion,
  and under it is how it reads and what it's worth at the last solve. An offset unit is
  offered for a stream's own temperature or pressure alone, as the language has it.
- **"Vary this…"** is a ↔ beside each number of a unit's form: a specification, a study or an
  optimisation begun with that input. A feed's form has none, as it's sent whole (D8 says a
  unit's own field), and a number that a specification varies names it instead.
- **On the diagram,** what the open form varies and reads is boxed, with a dashed line
  between them. A product that's read has its tag boxed.
- **Out of reach** is said in the range's own units, "from 1 bar to 20 bar", and the target
  in its own.
- A form still missing something waits in the application (D10): its row in the tree has a
  hollow ring, and the file is as it was. Once whole, each field is one `reflux/edit` as it's
  left, and one undo.

**Apart from the mockup:** changing the expression to one of another dimension empties its
limit, since "0.02" of a mole fraction means nothing for a flow.

### 6. Studies — done
One input or two, each a range or a list; what to report; sensitivities. Run
from the form, and a Plot button (D19).

- A range has one unit for both ends. A file that gives the ends in different
  units shows both, and keeps them.
- Run is never greyed out for something missing: it goes to the first field
  still needed. Greyed, it was a dead button to anyone who typed the last value
  and went straight to it. An optimisation's is the same.

**Built** (2026-12-26): `StudySetup`, at the top of the study's document, folding to one line
once there are results.

- **Each input** is evenly spaced or a list. Evenly spaced says its step ("every 5 K"). Both
  ends have one unit, and a file that gives them in two shows both and keeps them.
- **Each output** has a name and an expression, with its value at the last solve. Renaming
  one renames it in the sensitivities too.
- **Sensitivities and "Solving"** (`chunk`) are folded, each saying what it holds.
- **Run** goes to the first field still needed, and Plot is in the document's own bar.
- **The tables** now show a difference of temperatures as a difference, where a study of
  one in °C had 273.15 taken off it, and they give the sensitivities' columns.

### 7. Optimisations — done
Inputs with their bounds and starts, what to minimise or maximise, and the
constraints. Run from the form. "Use these values" (D19) puts the optimum in the
flowsheet as one `reflux/edit` and one undo.

**Built** (2026-12-26): `BestSetup`, in the optimisation's document. Each constraint says at the
last solve whether it's met. "Use these values" writes every input at its optimum in the
unit the file has it in, as one `reflux/edit` and one undo.

**Bundle C's checks:**

- **Planted mistakes, V:** 80, one at a time in scratch copies: 47 caught, 24 after tests
  were added, 8 whose code went, 1 explained (a check, moved here, that a maker reads back
  the number it was given, which every maker does).
- **Planted mistakes, the application's logic** (Stryker): the first run planted 1,884, of which
  196 got through. After tests and simpler code, 1,683, all caught but 5: a guard only
  the types ask for, three on two drafts being of one kind, which they always are, and one
  of M14's.
- **Tests:** `tools/affected.vsh`, 100 V test files with tcc, its build and smoke runs, in
  about 40 minutes; Vitest 1,084 (952 before); the browser tests 59 (52), seven of them the
  forms', each kind of edit taken from its control and held to the parity table; seven new
  screens, light and dark, so thirty-three; `tools/python.vsh test`, 260. The built
  Windows application's own test wasn't run here: CI's package job does, at the push.
- **Found by the checks:** a column's temperature specification was offered °C, which an
  equation can't take (now only units whose zero is zero); and a saved screen held a stale
  solve, taken while the laptop was so busy that Auto-solve had stopped by itself, so that
  test now solves before its picture.
- **On the laptop** three V builds at once are the most that fit beside everything else:
  seven filled its memory and some of the builds failed.

### 8. Examples — done
The eight files with comments for a newcomer, their index, their layouts, and
the test that solves them all. Packed with the application and the command line.

**Built** (2026-12-26): `examples/`, twenty-five flowsheets, `index.json` and a README by
level.

- **Twenty-five, not eight** (criterion 7 and D12, amended). The owner already had eighteen
  lessons, written for beginners and checked, so all of them are here, with the approved
  eight, whose steam cycle is the lesson's. Twelve are for beginners, ten intermediate, two
  advanced and one expert.
- **Each file explains itself.** Its first line is its title. Under it are what it does, what
  to look at and what to try, and each part of the file has a line on what it's for.
- **`service/examples_test.v`** solves every one, with no warning allowed, and holds the
  index, the folder and the README to each other. It also writes `ui/src/lib/examples.json`:
  each example's drawing and its streams' phases. The start page draws from that, so it
  needs no service and no solve before it can show.
- **In the application** the files are part of the window itself, each one read only when
  it's opened, so there's no original on the disk to write over. Packing them with the
  command line is step 11's, which makes that download.

### 9. The start page — done
As in the mockup. Each stream's phase and the last result are kept with the
recent files. `docs/ui-design.md`'s "no illustrations" rule amended to say that
a drawing of your own flowsheet isn't one.

**Built** (2026-12-26): `StartPage`, over `Sketch`, a flowsheet drawn small.

- **The drawing is the diagram's own:** the same symbols, routes and places for names, from
  `reflux/flowsheet`. Its lines keep their width however small it is, and names are left out
  where they couldn't be read. A file with no layout is laid out as the diagram would.
- **A result is never shown for a text it isn't from.** What's kept with a recent file is its
  phases, how the solve went and a fingerprint of the text. A file changed since then is
  drawn in plain ink and marked as not solved.
- **A file that has gone** has Find it…, which moves its entry with all it remembers, and
  Remove from list.
- **An example opens as a copy** with no file, and is solved at once. Save asks where.

**Apart from the mockup:** "All examples…" is a page of its own, also at Help › Examples, with
the twenty-five by level. The mockup had the button and not the page. The page uses the
start page's own cells.

**Bugs found:**

- At some window sizes the page never settled. Four drawings across fit without a scroll bar,
  one line wrapped in the narrower cells and called for the bar, the bar left room for three,
  and three needed no bar. The bar's room is now always kept, and a browser test with its
  scroll bars shown (the others hide theirs) looks at those sizes.
- A recent file "found again" at the path it already had lost its last result.
- Components said "No components yet" while it was still reading a flowsheet that has some.
- The window opened about 0.2 s later than M14's, because the small flowsheets were drawn before
  it showed anything. They're now drawn just after its first paint, with a browser test on the
  order.

**Opening time** (criterion 5: M14's two seconds), on the release build. M14's own application
was timed beside it, the two taking turns, as the laptop was in use:

| The start page with | M14 | This one | Starts of each |
| --- | --- | --- | --- |
| one recent file, opened, solved and closed at once, as `speed.test.ts` does | 1.76 s | 1.81 s | 12 |
| one recent file | 1.84 s | 1.89 s | 12 |
| no recent files | 1.55 s | 1.71 s | 8 |

Each is a median. Single starts of either ran from 1.3 to 2.9 s, so `speed.test.ts`, which takes
the median of three, isn't settled here: of its last five runs two passed (1.91 and 1.83 s) and
three didn't (2.56, 2.80 and 2.09 s). Its other targets were met in the last two full runs. Step 13
times it again on a quiet laptop. What's left of the difference is more to load, 816 kB of script
against 675 kB, bundle C's forms among it, and a fuller page to lay out.

### 10. Themes — done
Room for them first: each theme says whether it's light or dark, the contrast
test reads the list, the title bar follows the theme, and plots export in Light
(D13). Then the five, with Dark's two liquids changed as above. How reflux looks
under Windows' own contrast themes is looked at too.

**Built** (2026-12-26): seven to choose from, the system's and six with the same 32 colours by
name.

- **A theme is an entry in `settings.ts`** with its ground, light or dark, and a block in
  `tokens.css`. The title bar, the logo and the editor go by the ground.
- **The contrast test reads the list:** every text on every ground it's drawn on, 4.5:1 or
  7:1; the phases 8 apart, to the usual eye and with three colour blindnesses; and a theme
  listed with no colours, or the other way round, fails.
- **Same as the system** follows the system as it changes, with the window open.
- **Plots export in Light,** and Settings can have them in the theme shown.
- **Under Windows' contrast themes** what was selected, pressed or in front couldn't be told
  from the rest, since the browser drops our grounds. Those are now filled with the system's
  own selection colour, and the drawings take the high contrast theme of the same ground.

**Bundle D's checks:**

- **Planted mistakes, V:** 15, in the examples, their index, README and drawings, all caught.
- **Planted mistakes, the application's logic** (Stryker, on `sketch`, `examples`, `recent` and
  `settings`): 544, of which 31 got through the first time. After tests and simpler code, what
  had changed was run again: 147, all caught but 4, and one of those was code since removed. Two
  are the words above the examples, which the browser tests' screens hold, and one is an
  example's path, which only the browser tests can follow.
- **Planted mistakes, what only a window shows** (its state, styles and components, against the
  browser tests): 37, of which 25 were caught and 12 after tests were added or put right. One
  "caught" by a timeout got through when it was run again, so every timeout was run
  twice, and the three that didn't say what they waited for once more by themselves.
- **Tests:** `tools/affected.vsh`, 37 V test files with tcc in 17 minutes (no V source changed but
  a test); Vitest 1,566 (1,084 before); the browser tests 69 (59); fourteen new pictures, so
  eighty: thirty-six screens light and dark, and the main window and the diagram in each of the
  four themes with new colours. The built Windows application's own test passes, with a new one
  for its title bar.
- **Not settled:** `speed.test.ts`'s start, in step 9's Opening time.

**What CI found in bundles C and D** (2026-12-26, runs 51938582210 and 51961857740). Its
machines are slower than the laptop, and answer in another order:

- **Work lost after a first save, in v0.11.0 too.** The text's editor went on reporting its
  changes under the address the document had before it was saved under another name, so
  nothing written after a new flowsheet's first save, or a Save as, was heard, solved or
  saved. Saving also took its results away ("Not solved"), made the editor anew (the caret
  and the keys lost), counted its versions from 1 again, so that a study's setup stopped
  following the text, and could leave the application thinking it was busy for good. A
  document now keeps its editor and version, and takes its results and runs with it
  (`App.moveRuns`).
- **A refusal said twice, and not at its field** (step 5). The service's words leave out the
  setting where it can point at the text, so the forms never knew it. A refused edit's error
  now carries `data: {"key"}` (`docs/service.md`), and `refusedAt` goes by that.
- **Enter lost in the variables' list** when pressed before the service had given it: now
  done once it has.
- **Auto-solve stopped another flowsheet's solve,** which then never ran: it waits for it.
- **Two more, found by running the whole browser suite with every answer 150 ms late:**
  - A setup's lines each asked about their expression again as any other's answer came,
    those still on their way included: 8,532 questions in 25 seconds, where 75 do, enough to
    stop the page. Each is now asked once for each state of the file (`Plans.once`).
  - Enter in a new feed's form did nothing until the file's compounds were known: Add feed
    was off till then. It now waits for them.
- **In the tests:** a fraction compared to the bit with the report's, which each compiler
  rounds its own way (now within 1e-15 of it); a file's result read before it was kept; a
  start page's cell marked "Solved" taken for the Solve button.
- **Tests:** five new browser tests, and the examples' now writes on after its first save;
  four slow the service down (`late`, `slowSolves`), as CI's machines do.
- **Planted mistakes:** V 6, 5 caught, 1 after a test was added; Stryker on the refusals' code
  160, 158 caught, 2 after tests; the application's fixes undone one at a time against the
  browser tests, 13, 9 caught, 4 after the tests were sharpened.
- **Run:** `tools/affected.vsh` with tcc; `service/forms_test.v` with gcc too, on Windows and
  in WSL; Vitest 1,568; the browser tests 74, every picture the same, and all 74 again with
  every answer 150 ms late; the built Windows application's own test.

### 11. The command line's download — done
The data beside the program (D14), a zip for Windows and a `.tar.gz` for
Linux, built and tried in CI.

**Built** (2026-12-26): one folder that works where it's unpacked.

- **The data** (`components/database.v`): `$REFLUX_DATA`, then the `data` folder beside the
  program, then the source tree's. The folder has to be a data root, so one of your own called
  `data` isn't taken for reflux's. A link to the program finds the program's data. A program
  taken out of its folder says what it's missing, and not a path on the machine it was built on.
- **The Windows installer's copy gains by it:** its `reflux.exe` has the data beside it, so it
  runs from a terminal with nothing set. The `.deb`'s doesn't (`docs/deferred.md`).
- **`tools/downloads/`:** `build.vsh` compiles the command line and the library, the two at once;
  `pack.py` packs them with the data, the 25 examples, a `README.txt`, the licence and
  `NOTICES.txt`, whose text covers what is built in (V, its collector, MinGW-w64's runtime).
  It refuses a program that loads anything but Windows' own DLLs, or glibc's libraries at 2.28
  or older. The same files make the same bytes.
- **CI:** a `downloads` job for each OS, Linux's inside `manylinux_2_28` with a V built there,
  and a `try-downloads` job on machines that have none of it (`try.sh`, `try.ps1`): the reference
  flowsheet, every example, a run from another folder, and the refusal without the data.
- **`docs/install.md`** says which download is for whom.

**Tried** (2026-12-26), by the scripts CI runs:

- **Linux:** in unpacked images of Debian 12 and Ubuntu 22.04 with no V, compiler or source tree, the
  reference flowsheet and all 25 examples solve in under four seconds, and it runs by a link from another
  folder. All 26 solve on glibc 2.28 too, with no network.
- **Windows:** `try.ps1` passes on the laptop, under Windows' own PowerShell 5.1, but for the
  refusal without its data, which the source tree there hides.
- **Windows Sandbox** (2026-12-27, `tools/sandbox/downloads.ps1`): on a Windows with no network and nothing
  of reflux's, the command line solves the reference flowsheet and all 25 examples, and refuses
  without its data. The Sandbox's Windows starts with Smart App Control on, which with no network blocks
  every unsigned program, Python too. So the check turns it off first, inside the Sandbox alone, as
  the owner allowed (`allow.ps1`, which refuses to run anywhere else). `docs/install.md` tells the reader
  what the setting does.
- **The sizes:** 3.9 MiB for Windows and 3.3 for Linux. Neither asks for a newer processor than x86-64's
  first.
- **Planted mistakes, V:** 3 in where the data are looked for, all caught.

### 12. Wheels — done
Windows and Linux, the data and its licences inside, tried in CI on machines
with nothing else (criterion 8). `docs/python.md` begins with `pip install`.

**Built** (2026-12-26): one wheel for each OS and any Python from 3.11.

- **The data are the package's to find** (`reflux/data/`), since the library can't know where it
  was loaded from. A flowsheet given no database takes the package's too, unless `REFLUX_DATA`
  is set. A source tree's package has no such folder, and uses the tree's as before.
- **`setup.py`** gives the wheel its name, `py3-none-win_amd64` or
  `py3-none-manylinux_2_28_x86_64`: the library is one system's, and `ctypes` loads it from any
  Python.
- **`python/README.md`** is the package's page on PyPI. Its examples run with `docs/python.md`'s.
- **`.github/workflows/pypi.yml`** uploads the wheels of a CI run that passed on a tagged commit.
  It's started by hand and holds no token: PyPI trusts it by name, once the owner has said so there.
- **The package is `reflux-sim`** (the owner's choice, 2026-12-26), since `reflux` on PyPI is another
  project's. It's still `import reflux`. A test holds the wheel's name and what the docs tell people to type.

**Tried** (2026-12-26), beside step 11's: in the same two Linux images, with NumPy as the only other
package, the wheel solves the reference flowsheet on its own data, its report byte for byte the command
line's; and on the laptop, and in Windows Sandbox, the same. Each wheel is about 4 MiB.

**Found:** a planted mistake made the new test write its altered coefficient into this source tree's
`pr.ipd`, because the test asked the package where its data were. It was put back at once, and what had been
packed didn't have it. The test now writes only the installed copy, checked to be inside its own
environment, and as a new file, since uv may link an installed file to its cache.

**Planted mistakes, Python:** 22, in the package's choice of data, its name, its settings and the packer: 17
caught, 4 after tests were added, 1 whose code went. Two of the four showed a gap older than this milestone: no
test had a flowsheet use a `database` it was given.

### 13. End to end — done
Screens, contrast, keyboard and parity for everything new, and the application's
speed against M14's targets.

**Looked over** (2026-12-26), each new part against what holds it. Steps 5 to 10 had
already given each its own tests, so this step was to find what they'd missed:

| Part | Screens, light and dark | By keyboard alone |
|---|---|---|
| A specification's form | the form, "Vary this…", choosing, out of reach | made from nothing |
| A study's and an optimisation's setup | both, choosing an input and a variable | every control, each ringed |
| The start page and the examples | first run, recent files, one gone, all examples | every control, each ringed |
| The themes | the main window and the diagram in each new one | from Settings, as every field there |

- **Contrast** is measured from the list of themes, for all of them (step 10).
- **Parity:** the browser tests end by checking that every action in `ui/parity.json` was
  taken from the window's own controls and sent as the table says.
- **Missing: the built application.** Only its title bar was tested of what M15 added. Its own
  test now opens the start page, sees all twenty-five examples drawn, opens one and has it
  solved, and runs a study from its document, all under the application's security policy,
  which the browser tests don't have.
- **The service is built as the command line's download is** (`ui/tools/sidecar.mjs`): without
  multiply-adds fused, so that the two agree to the last digit whichever gcc builds them.

**Run** (2026-12-26), on the 0.12.0 service and the release build:

- **Browser tests:** 74, all passing, the parity table and every picture among them. Two of
  them failed at first, one because the service was still 0.11.0's, and one timing out while gcc
  built beside it; both pass on the right service, run alone.
- **The built application's test:** 4 of 4.
- **Vitest:** 1,568; svelte-check, ESLint and Prettier clean.

**The start had slowed, and why.** `speed.test.ts` missed its two seconds, at 2.06 and 2.35 s, where the
two builds taking turns gave this one 1.92 s and M14's 1.81 (medians of 12). Traces of cold
starts showed the page's own work to be the same. What differed:

- **The graphics process,** 70 ms more in the first frame against 18: likely the blank cells' grids, SVG
  patterns. They now wait for the first paint, as the drawings on them already did.
- **Eight of Tauri's modules, asked for one after another,** about 40 ms before anything is drawn. They're
  now asked for together (`shell.ts`).

**Timed again** (2026-12-27), on the laptop with nothing else running:

- **In turns with M14's build,** medians: 2.53 s before the two changes, 2.14 after them and 1.99 for M14's
  (8 starts each), then 1.94 and M14's 1.93 (12 each). The first paint comes 562 ms into the page,
  M14's 536.
- **By `speed.test.ts`,** four runs, each after a minute's rest: 2.03, 1.83, 1.85 and 1.90 s, and 1.90 over
  the twelve starts. Three more, straight after dozens of starts, gave 2.34, 2.44 and 2.38. So the two
  seconds hold on a rested laptop, and narrowly. M14's record is 1.78.

**The other targets are met,** on the final build's two full runs:

| | Target | Measured | M14's record |
|---|---|---|---|
| Open a flowsheet, to its diagram | 300 ms | 163 and 204 ms | 276 ms |
| First solve | | 139 and 131 ms | 146 ms |
| The stream table after a solve | 100 ms | 52 ms at most | 38 ms at most |
| A keystroke at 1,050 units | 150 ms | 121 and 105 ms | 135 ms |
| Frames a second: pan, zoom, move | 60, held at 55 | 60 | 56 |

### 14. Release, docs and the review — done
0.12.0, the CHANGELOG, README, roadmap and exit review.

- **0.12.0** in `v.mod`, the Python package and the application, and the CHANGELOG's entry, which
  covers all that has changed since 0.11.0, the pull requests between among it. It's dated at the release.
- **The nineteen golden reports** were written again: only the version moved in each.
- **`.github/workflows/pypi.yml`,** and "Making a release" in the CHANGELOG with the two steps
  after the tag.
- **README, roadmap, `docs/install.md`, `docs/python.md`** and what's left over in `docs/deferred.md`.

**The full check** (2026-12-27, D17) passed with tcc: 222 test files, format, vet, the build, the smoke
runs and the command line's contract, in 92 minutes with other work beside it. The Python tests passed too:
271 in full, and those that install the package again under its new name. `tools/release.vsh` refuses for
three reasons only: the tree isn't committed, the branch isn't `main`, and the CHANGELOG's entry has no date.

## Not in M15

- **From the path-to-1.0 draft's M15:** the `v verify` trial, the 48
  unexplained columns, envelopes that end short, `flash.uv` below 100 K,
  Models' "Fit…", and the reports to other projects. They stay in the draft and
  in `docs/deferred.md`.
- **Themes you write yourself.**
- **Forms for `[estimate]`, `[solver]` and fits.**
- **The vulpi probe.** It needs V 0.5.3 or later, so step 2 makes it possible.
- **The application's Linux packages on older distributions:** in `docs/deferred.md`.
- **The Typst documents** that go with the examples.

## What the owner can give

- **A word with ChemSep's authors.** `NOTICE.md` says the parameter files name
  no licence, and that reflux assumes they share the compound data's. 0.11's
  installers already carry them, and wheels would spread them further.
- PyPI's word to trust `pypi.yml`, for `reflux-sim` (the account is made and the name
  chosen, 2026-12-26).
- What the first users of 0.11 get stuck on.

## Risks

- **The new V moves a last digit,** in float parsing or printing, say. D5 says
  what happens then, and the upgrade is its own pull request, so it can wait
  without holding up the rest.
- ~~V doesn't build in the older Linux image.~~ It does (step 0).
- **Last digits can differ between Linux distributions,** since a wheel uses
  each machine's own maths library. In step 0 three recent ones agreed to the
  byte, and only glibc 2.28 didn't. `docs/python.md` should say so.
- **The forms grow.** They cover what the file format has today and add nothing
  to it.

## Exit review

Each criterion against what was built and measured. Amended on the way, each
approved: criterion 1 (step 0), D6 (step 3), D7 (step 0), and criterion 7 with D12 (step 8).

1. **V is upgraded and no answer moved: met** (step 2). All nineteen golden reports are the
   same bytes from both Vs, on both OSes and with both compilers. So are the two sweeps' documents.
   The 260 Python tests of the time passed, and no timing is more than 10% slower. Four
   workarounds went, and each one kept says why.
2. **CI is quicker with nothing dropped: met** (steps 1 to 3). Every job finished within 45
   minutes on four runs in a row, the longest 43.5, and the limit is back at 60. The Ubuntu tcc job took 46 to 57
   minutes before, and takes 22 to 27.
3. **Specs, studies and optimisations need no text: met** (steps 4 to 7). Each is added, changed, run,
   renamed and removed in the window, each change one `reflux/edit` and one undo, with its row in the
   parity table. Every key the readers know is in a form (`plan_keys.json`).
4. **A form explains itself: met** (steps 5 to 7, and CI's finds after them). A refusal is
   at its field in reflux's words, by the key a refused edit now carries, and a form still
   missing something isn't in the file.
5. **The start page is the approved one: met, its two seconds narrowly** (steps 9 and 13). Every part of it
   is as the mockup was, with a test for each. The window opens in 1.90 s, the median of twelve starts on a
   rested laptop; straight after heavy work it took 2.4.
6. **Seven themes to choose from: met** (step 10). The contrast test reads the list, the phases
   are 8 apart in each, and the main window and the diagram have a screen in each.
7. **The examples ship: met** (step 8), twenty-five of them. Each is loaded, solved with no
   warning and drawn by a test, and opens as a copy.
8. **`pip install` works with no compiler: met** (step 12). The wheel solves the reference flowsheet in
   Windows Sandbox, in Debian 12 and Ubuntu 22.04 images and on CI's machines, with none of the tools. The command
   `pip install reflux-sim` waits for the upload to PyPI; the file installs by its path.
9. **The command line works from its folder: met** (step 11), in the same places. In the Sandbox, both needed
   Smart App Control off, which someone who has it on can't do so lightly: `docs/deferred.md` has signing.
10. **It looks and works like the rest: met** (steps 5 to 10 and 13). Mockups approved first,
    screens in light and dark, contrast measured, and every new control reached by keyboard.
11. **Released as v0.12.0:** dated 2026-12-27 and tagged on `main`, at the owner's word. The GitHub
    release and PyPI's upload come after, from what CI builds of that commit.
