# M10b plan — flowsheets from Python

M10b makes reflux's flowsheets callable from Python: built, changed, solved
and swept from a script or a notebook, their results NumPy arrays ready for
pandas, and units written in Python solved inside them. M10a did this for the
thermodynamics and the flash; M10b does it for everything since: the
flowsheet (M4), its specs, studies, optimisations and fits (M8), reactors
(M9), γ–φ fluids and three phases (M6), water (M5) and columns (M7). It
answers the README's complaint about DWSIM's scripting directly, and it's what
M11 (CAPE-OPEN, FMI) and M14 (the UI) stand on. It's planned like M10a:
research first, then exit criteria, decisions and steps. The roadmap entry is
in [roadmap.md](roadmap.md), M10a's plan in [m10a-plan.md](m10a-plan.md).

Status: **approved** by the owner on 2026-12-01, as drafted: exit criteria
1–13, decisions D1–D13 and steps 0–14 in bundles A to D. Bundle A (step 0)
is done and committed: callbacks into Python pass on Windows and Linux,
and it amends D8, approved on 2026-12-02. Bundle B (steps 1 to 5) is done
and committed, and amends D3 and D7, approved on 2026-12-02. Bundle C
(steps 6 to 9) is done and committed, D11 decided. Bundle D (steps 10 to
14) is done, not committed: M10b is finished, its exit review at the end.
Then the risk table's fallback, at the owner's word, in step 12: a PFR's
loop within criterion 5 by `solve(report=False)`, D5 amended, approved
on 2026-12-08.

## Goal

- **Flowsheets from Python:** read a flowsheet file, or build one from
  Python objects, then solve it, change its inputs and solve again, warm from
  the last answer. Stream tables come back as NumPy arrays, ready for
  `pandas.DataFrame`; every unit's results, a column's profile, a PFR's
  steps, as plain Python data.
- **Studies, optimisations and fits from Python,** a file's own or defined in
  the script, run inside the library with M8's warm starts and workers, each
  point with its status and its reason (M8's D9).
- **Units written in Python** (roadmap G7), the counterpart of DWSIM's Python
  Script block: a class with a `calculate` method, inlet streams in and
  outlet streams out, with NumPy and SciPy, solved by the flowsheet like any
  unit and its balances checked like any unit's.
- **ABI 2,** the C API's first break, which M6 left to M10b: γ–φ fluids
  and IAPWS's water from Python, and a flash's results with a second liquid,
  three phases in all.
- **The same numbers as the command line,** bit for bit, on the same build.

## What the research found

**What reflux has to offer the C API.** M4's and M8's V API is already the
shape a binding wants:
- `flowsheet.load_text(text, makers)` reads a flowsheet from text, checking
  everything, so a file that loads can only fail in solving; the command
  line's makers (`reactors.makers()`, `columns.makers()`) add the unit types
  beyond the built-in ones.
- `Loaded.input(key)` and `Loaded.with(inputs, values)` change any number a
  maker read, by its key (`unit.cooler.outlet_T`), remaking that unit to the
  bit (M8's D4).
- `Loaded.solve()` solves cold and `Loaded.solve_from(Start)` warm, from a
  neighbour's solution (M8's D6).
- `Loaded.report(solution)` is the report the command line writes, one struct
  with its JSON (`reflux solve --json`, report format 6).
- `study.run`, `study.optimize` and `fit` run a plan inside the library, with
  workers, each point's outcome its own.

So the C API needn't know a unit, a stream or a spec: a flowsheet crosses as
the file's text, and its results as the report's JSON. Every unit type, every
key and every check the file has, Python has, and stays in step as the file
format grows.

**Callbacks into Python work** (a probe for this plan, on Windows: V 0.5.2,
gcc 16.2, Python 3.13, NumPy 2.5; to be committed as step 0's spike). A V
shared library called a `ctypes` callback, a Python function, with:
- every answer right, on the calling thread and on 1, 4 and 8 threads V
  spawned, the collector allocating around each call;
- the callback calling back into the library and using NumPy;
- a failing callback's code reported per point;
- 4 Python threads calling at once, each call spread over 4 V threads: no
  error in 80 calls of 100 points.

This works because `ctypes` releases the GIL while a foreign function runs
and takes it again in a callback, whatever the thread; and because M10a's
thread registration (`capi/gc_threads.h`) leaves a thread the collector
already knows alone, so a callback that calls back into the library doesn't
unregister its own thread on the way out. The C API's registry locks only
around a lookup, never during a solve, so re-entry can't deadlock on it.
Linux was still to be shown, where the collector signals threads to stop
them and a thread V spawned is known to it from the start: step 0 showed it
in CI, every check passing.

**What a unit written in Python needs to be told and to say.** The
sequential-modular solver (M4) needs no Jacobian from a unit: its tears are
converged by direct substitution, Wegstein or Broyden. A unit is
`calculate(fluid, inlets) !Outcome`: its inlets are full streams, and its
outlets are streams it makes, each by a flash at two values. So a Python unit
gets each inlet's molar flows, T, P, H and phases, and returns each outlet's
molar flows and two values of its state (T and P, or H and P), which reflux
flashes into streams, then checks the unit's balances as it checks any
unit's. A unit that reacts says so, and is checked on its elements instead
(M9's `conserved`).

**DWSIM's Python Script block** (its Custom Unit Operation) runs IronPython
or Python.NET over DWSIM's own objects: a script reads the inlet streams'
properties and writes the outlets', and DWSIM flashes them. reflux's unit is
the same idea, but the script returns plain arrays, so nothing of reflux's
internals is reachable from it, and an exception becomes the unit's failure
with its traceback, never a crash.

**What doesn't cross well:**
- **Bit for bit is one build** (M10a): the command line and the library must
  be built by the same compiler with the same flags (`-ffp-contract=off` on
  both, M10a's exit review) for "the same numbers" to mean bits.
- **A warm solve isn't a cold one's bits** (M8): it's within the solve's
  tolerance of it. So "the same numbers as the command line" is for cold
  solves, and a warm Python loop is compared with a warm study.
- **Report JSON costs something,** more with a column's or a PFR's profile
  in it. A study's thousands of points must come back as arrays, not as a
  report per point. Step 0 measures what a report costs to make and parse.
- **The second liquid has no place in ABI 1's flash layout** (M6's D14):
  liquid in place 0, vapour in place 1. A third place is a new layout, so a
  new ABI version; ABI 1's callers get an error, never misread arrays.

## Exit criteria

All checked by tests in CI: V tests of the C API under both compilers, and
Python tests against the library in the gcc jobs, on Windows and Linux.

1. **ABI 2 is what its header says.** `capi/reflux.h` declares every
   function, the library exports exactly those (the symbol table, both OSes),
   `reflux_abi_version()` is 2, and the package refuses a library of another
   version with a message saying which.
2. **A flowsheet from Python is the file's.** `reflux.read(path)` and a
   flowsheet built from Python objects both load through the file's own
   reader. Every golden flowsheet, built in Python, writes text that reads
   back to the same flowsheet, and its cold solve gives the command line's
   report bit for bit (`reflux solve --json`, the same build).
3. **Results are data.** A solution's streams come back as NumPy arrays (T,
   P, flows, molar flows by compound, H, S, V, each phase's fraction and
   composition), its units' results and a column's profile as Python data,
   and a failure as an exception carrying the failure report: the kind, the
   unit and the reason. `to_dataframe()` gives a `pandas.DataFrame` where
   pandas is installed, and nothing needs it otherwise.
4. **Inputs change by key.** `inputs()` lists every number a file read, with
   its unit; `set()` changes any of them, refusing a key that isn't one with
   the file's reason; a solve after it is warm from the last answer unless
   asked to be cold, and a cold one equals loading the changed file afresh,
   bit for bit.
5. **Sweeps keep their warm starts.** A study run from Python, a file's or
   one defined in the script, gives `reflux study`'s results bit for bit,
   each point's status and reason with it, on 1 to N workers. A Python loop
   of warm solves over the same points takes at most 1.2 times the built-in
   study's time on one worker (step 0 measures; amended if the measurement
   says otherwise).
6. **Optimisations and fits from Python** give `reflux optimize`'s and
   `reflux fit`'s results bit for bit: the optimum with its multipliers, each
   constant with its interval.
7. **A unit written in Python converges inside a flowsheet.** A class with a
   `calculate` method, using NumPy and SciPy, is a unit like any other:
   - one that does what a built-in unit does, inside a recycle, gives that
     unit's flowsheet bit for bit;
   - its balances are checked as any unit's, and one that breaks them is
     refused, saying which;
   - an exception in it is the unit's failure, with its traceback, never a
     crash; a study over it runs on workers, one at a time in Python;
   - the command line refuses a file with one, saying why.
8. **γ–φ fluids, water and three phases from Python** (ABI 2): an NRTL,
   UNIQUAC, Wilson or UNIFAC fluid, IAPWS-95 and IF97 water, and every flash
   with a second liquid in its place, bit for bit with the V API. Each of the
   125 points M6 refused from Python (D14) has its answer or its own reason.
9. **Nothing panics, and memory is flat.** Every new function, called with
   bad input (bad text, unknown keys, NaN, a freed or stale handle, a
   callback that returns garbage), returns an error; seeded fuzzing covers
   them; the heap levels off over 10,000 loads and solves.
10. **Threads are safe.** 8 Python threads solving their own flowsheets at
    once get the serial answers bit for bit, a Python unit among them.
11. **The exit script.** A notebook-style script builds M4's reference
    flowsheet in Python, sweeps one input, plots it, and gets the command
    line's numbers. It runs in CI, and so does every example in
    `docs/python.md`.
12. **Speed is measured:** a solve from Python against the command line and
    V, a study's per-point overhead, and a Python unit's cost per call, in
    `docs/benchmarks.md`, with no target but criterion 5's.
13. CI is green, and the docs are updated: README, roadmap, design notes, the
    flowsheet and report formats, `capi/reflux.h`, `docs/python.md`,
    `testdata/README.md` and the V notes. The release is made (D12).

## Decisions

| # | Decision | Choice | Why |
|---|---|---|---|
| D1 | Scope | One milestone: flowsheets, their studies, optimisations and fits, Python units, and ABI 2 (γ–φ fluids, water, three phases). Kinetics' `check` and `explain` stay on the command line (they print text, with no JSON to cross); a flowsheet's reactions work from Python as from a file. | What M6, M7, M8 and M9 left to M10b, and one ABI break, not two. |
| D2 | What crosses | A flowsheet crosses as file text, format 7 (D11), loaded by `flowsheet.load_text` with the command line's makers. Results cross as the report's JSON for a solve, and as arrays for a study's points. No unit, stream or spec has a C type. | Every unit type, key and check the file has, Python has, with nothing to keep in step but the format, which is versioned. |
| D3 | The Python API | `reflux.read(path)` or `reflux.Flowsheet(components=..., model=...)`, built with `.feed(name, **keys)`, `.add(kind, name, **keys)` and the file's other tables (`.spec`, `.study`, `.optimize`, `.fit`, `.model`, `.reactions`), each keyword the file's own key, each value a number in SI or a string with its unit (`"320 K"`), as the file takes. `.to_toml()` gives the text; `.solve()` loads it the first time. The file's documentation is the API's.<br><br>**Amended in step 3,** approved on 2026-12-02. Each value is as the file takes it: a quantity a string with its unit (`"320 K"`), a pure number a number. The file refuses a bare number for a quantity ("it needs a unit, as a string"), so a number in SI isn't one; `set()` and `sweep()` take numbers in SI (`sweep` writes each with its input's SI unit). A key that's Python's own word takes a trailing `_` (`in_`, `from_`), and a dict before the keywords gives any key; `table(kind, name, ...)` adds any table, and each kind has its method, `components` the constructor's. Reactions are `.site`, `.reaction` and `.definitions`, the file's tables. A flowsheet read from a file has its file's tables: its structure isn't built on. | One vocabulary for the file and the script, so `docs/flowsheet-format.md` serves both, and units of measure stay reflux's own (M4, M9).<br><br>The amendment: an SI number would need the builder to know each key's dimension, which only the file's reader knows; and a unit in the text is what the file's own rule asks for. |
| D4 | A loaded flowsheet | A handle (M10a's D4) to a `Loaded` and its last solution. `solve(warm=True)` starts from the last solution where there is one (M8's D6); `warm=False`, or a changed structure, starts cold. A handle is used by one thread at a time, behind its own lock; flowsheets on different threads don't share. | Warm solves are what make a Python loop as fast as a study (criterion 5); a lock per handle makes misuse an error, not a race. |
| D5 | Results | A `Solution` with `streams` (a dict of NumPy arrays by stream: T, P, F, H, S, V, molar flows by compound, each phase's fraction and composition, in the report's order), `units` (each unit's results as the report has them), `report` (the whole report as a dict) and `to_dataframe()`. A failure raises `reflux.SolveError` carrying the failure report. SI throughout.<br><br>**Amended in step 12,** at the owner's word to build the risk table's fallback, approved on 2026-12-08: `solve(report=False)` gives a `Solution` with its `streams` alone (`has_report` False), read from `reflux_flowsheet_layout` (the compounds, and each stream's name and ends, as JSON) and `reflux_flowsheet_streams` (the last solution's stream table, a row of doubles a stream), without the report made; its `units`, `report`, `json`, `balance`, `worst_unit` and `specs` refuse with why, and a stream's `data` is its report entry but for each phase's `transport_notes`. `solve()` is unchanged. Both are new within ABI 2, which no release has had. | The report is the one struct every result comes from (M4), so Python gets what the command line writes, arranged for NumPy.<br><br>The amendment: a PFR's report carries its profile, and a loop that makes, copies and parses it every point missed criterion 5 (1.71). The rows are `Loaded.stream_reports`, the report's own entries, so the numbers are still the report's. |
| D6 | Changing inputs | `inputs()` lists `Loaded.input`'s keys, values and units; `set({key: value})` is `Loaded.with`, one remake for all the keys; `get(key)`. A structural change (a unit added) means building the flowsheet again. | M8's D4 already remakes a unit to the bit; nothing new in V. |
| D7 | Studies, optimisations, fits | `run_study(name)`, `optimize(name)` and `fit(name)` run a file's own; `study(inputs={key: values}, outputs=[expressions], workers=N)` runs one defined in the script, by `study.run`. A study's points come back as arrays with a status per point (M8's D9), not as a report each.<br><br>**Amended in step 5,** approved on 2026-12-02: the names. D3's `.study`, `.optimize` and `.fit` add a file's tables, so running is `run_study(name)`, `run_optimize(name)` and `run_fit(name)`, a file's own (its only one for no name), and `sweep(vary={key: values}, report={name: expression}, workers=N)` runs one defined in the script; `reflux.fit(path)` runs a fit file's. A script's study crosses as the text of a `[study.NAME]` table, read against the loaded flowsheet by the file's own study reader (D2). Each result keeps its report, `reflux study --json`'s and the others', as text and parsed. | Inside the library, M8's warm starts and workers serve Python as they serve the command line.<br><br>The amendment: one name can't both add a table and run one. |
| D8 | Python units | A file's `type = "python"` unit (format 7) names the Python class registered with the flowsheet; the C API's maker for it calls a callback (a C function pointer from `ctypes`) with each inlet's molar flows, T, P, H and phases, and takes each outlet's molar flows and two values of its state (T and P, or H and P), plus a duty and any warnings. reflux flashes the outlets and checks the unit's balances, on its elements if it says it reacts. A Python exception becomes the unit's failure with its traceback; nothing a callback returns can reach a panic. The command line refuses the file, saying a Python unit needs the package. The V side holds the callback in a struct with a method, never a closure (V never frees closures).<br><br>**Amended in step 0,** approved on 2026-12-02. A duty the callback leaves out (NaN) is the one the unit's energy balance closes on, ΣF·H out less ΣF·H in; a duty it gives is checked against that balance, as any unit's. An outlet whose molar flows are an inlet's, bit for bit, is flashed on that inlet's composition, as the built-in units flash theirs; any other on its flows normalised. | The probe: callbacks work on V's threads and re-enter safely. A black box with streams in and out is the roadmap's G7; a unit with its own Jacobian comes with M13's equation-oriented solve.<br><br>The amendment: a unit that sets its outlet by T and P can't know its duty without a flash of its own, which the prototype unit didn't have. Flashed on its flows, a unit doing the cooler's work is 33 numbers of the report off the heater's (3.3e-15 at most); on its inlet's composition, none (step 0). |
| D9 | ABI 2 | Version 2, and the package refuses 1. New: flowsheet handles, studies, optimisations, fits, the Python unit's callback, and γ–φ and water fluids (`reflux_fluid_gamma_phi`, the equations `REFLUX_IAPWS95` and `REFLUX_IF97`). Changed: a flash's phases in three places, liquid (0), vapour (1) and liquid2 (2), and `n_phases` up to 3; `REFLUX_POINT_MORE_PHASES` only for a fourth phase. Every other function keeps its arguments and its numbers. | The one break M6's D14 promised, with everything since that needs one. |
| D10 | References and tests | V tests of the new C functions in process under tcc and gcc, a V function standing in for a Python callback. Python tests in the gcc jobs on both OSes. The command line's answers, built by `tools/python.vsh` with the library's compiler and flags as M10a's V reference is (D12 there), for the bit-for-bit criteria; never committed. | M10a's: bits differ between compilers and OSes' maths libraries. |
| D11 | Formats | File format 7: format 6 and the `python` unit type. Report format 7 if a Python unit's report needs a key the others don't; otherwise report format 6 is unchanged (step 7 decides). Formats 1 to 6 read as before.<br><br>**Decided in step 7:** report format 7. A `python` unit's results need no key of their own, but its failures are a new kind, `unit_failed`, a value a format-6 reader doesn't know; format 6 added `column_failed` so. | A new unit type has been a new format each time (format 2's reactors, 6's columns).<br><br>The decision: a class's failure isn't a flash's, a balance's or a reaction's, and a caller tells them apart by the kind. |
| D12 | Version | M10b ends with v0.9.0, a minor release before 1.0 for an addition (the CHANGELOG's rules), its ABI 2 in the entry. | |
| D13 | Who writes what | As before, I write it all unless you claim a step. | |

## Steps

```mermaid
flowchart LR
  S0[0 Spikes] --> S1[1 Flowsheet handles]
  S1 --> S2[2 Results in Python]
  S2 --> S3[3 Building in Python]
  S2 --> S4[4 Inputs, warm solves]
  S4 --> S5[5 Studies, optimisations, fits]
  S0 --> S6[6 ABI 2: fluids, three phases]
  S1 --> S7[7 Python units: V side]
  S7 --> S8[8 Python units: Python side]
  S3 --> S9[9 Threads, memory, fuzzing]
  S5 --> S9
  S6 --> S9
  S8 --> S9
  S9 --> S10[10 The command line's bits]
  S10 --> S11[11 Exit script, docs/python.md]
  S11 --> S12[12 Speed]
  S12 --> S13[13 Release v0.9.0]
  S13 --> S14[14 Docs and exit review]
```

Each step from 1 on adds its C functions with their V tests, their Python
wrappers and their Python tests together. In four bundles, each ending with
its write-ups and, where V source changed, a full tcc check:
- **A:** step 0.
- **B:** steps 1 to 5, flowsheets from Python.
- **C:** steps 6 to 9, ABI 2's fluids and phases, Python units, and the
  safety checks.
- **D:** steps 10 to 14, the bits, the exit script, speed, the release, the
  review.

### 0. Spikes — done: go, with D8 amended
- **Callbacks on Linux,** in CI: this plan's probe (a V library calling a
  `ctypes` callback on its own threads, re-entering, failing, under Python
  threads) as a temporary CI step on Ubuntu, both compilers' libraries; then
  committed as `spike/python_units/` with its write-up.
- **A solve's cost from Python:** the reference flowsheet loaded once and
  solved 1,000 times cold and warm through a prototype handle, against the
  command line and a V loop; the report's JSON made and parsed; a 50-point
  study's points as arrays against reports. Sets criterion 5's ratio.
- **A Python unit's cost:** a prototype `python` unit doing a heater's work
  in the reference flowsheet's recycle, against the built-in heater.
- **DWSIM's Python Script block,** from its source and a script run: what a
  user writes there, for the docs' comparison.

**What was built,** all in [spike/python_units/](../spike/python_units/), no
source of reflux's own changed:
- **[probe/probe.v](../spike/python_units/probe/probe.v) and
  [probe.py](../spike/python_units/probe.py):** the plan's probe, now
  registering threads with capi's own
  [gc_threads.h](../capi/gc_threads.h), built with `-DCAPI_LIBRARY` as the
  library is, and collecting in full every sixteenth callback, so that
  collections run while other threads are inside Python. It exits 1 on any
  failed check, for CI.
- **[proto/proto.v](../spike/python_units/proto/proto.v):** a prototype
  handle, a shared library of its own: a flowsheet loaded from text with the
  command line's makers, solved cold or warm (from the last two solutions,
  with a study's predictor), its report as JSON or its streams as one array,
  an input set by key, a file's study run, and a `python` unit, one inlet and
  one outlet, calling a C callback with the inlet's flows, T, P and H and
  taking the outlet's flows, T and P (D8's shape). `proto_heater_cb` is such
  a callback written in V.
- **[vloop.v](../spike/python_units/vloop.v):** the same work in V, in its
  own process.
- **[cost.py](../spike/python_units/cost.py):** the timings, each comparison
  taken by turns (M9 step 11's way: each kind once a round, the order
  rotated), and **[bits.py](../spike/python_units/bits.py):** the `python`
  unit's report against the heater's, number by number.
- **[dwsim.py](../spike/python_units/dwsim.py):** DWSIM's Python Script
  block, run headless on M4 step 0's reference flowsheet.

All timed on the laptop (AMD Ryzen 5 PRO 3500U, Windows 11), everything
built alike, gcc 16.2 `-prod -ffp-contract=off`, from Python 3.13.17 with
NumPy 2.5.4. The laptop's speed moved by 2× between rounds (a study's
slowest round over its fastest: 2.02), so only ratios within a round are
compared; a time alone is a median and says little.

**Callbacks, on Windows** (gcc's library; five runs, all passed):
- every answer right on the calling thread and on 1, 4 and 8 V threads, 54
  collections during them, each callback re-entering the library and using
  NumPy;
- a failing callback's code per point, on 4 V threads;
- 4 Python threads at once, each call spread over 4 V threads: 80 calls of
  100 points, 560 collections, no wrong answer;
- after a Python thread ended, 400 more callbacks on 8 V threads.
- **An uncaught exception is not a failure code.** ctypes prints it and
  returns, and the caller gets whatever was in the return register:
  435378750, then 40 and 40, and its outputs unwritten. So step 8's wrapper
  catches everything (BaseException) and returns a code, and step 7's maker
  fills the outputs with NaN first and checks every one, never the code
  alone. (A V note.)
- **And on Linux, in CI** (run 46881081087, at the owner's word on
  2026-12-02): a throwaway branch, `m10b-probe` (`8945eb3`, deleted after),
  whose workflow ran only the probe, five times a job, on Ubuntu 26.04
  (glibc 2.43, gcc 15.2) and Windows Server 2025 (gcc 16.2), each library
  built with its job's compiler and `-DCAPI_LIBRARY`, NumPy 2.5.4:
  - **Ubuntu's gcc library: every check passed in all five runs,** the same
    as Windows': 54 collections during the single calls, 560 while 4 Python
    threads' calls ran on V's threads, each thread stopped by the
    collector's signal wherever it was, in Python's code or waiting for the
    GIL. So the risk table's fallback, a thread-confined unit, isn't
    needed.
  - Windows' gcc library: all five passed, as on the laptop.
  - An uncaught exception returned garbage there too, a different code each
    run, negative on Linux (−1623347752).
  - tcc's libraries didn't load, as M1's spike found: on Linux "cannot
    enable executable stack as shared object requires", on Windows no
    `probe_map` exported.

**A solve's cost from Python** (the reference flowsheet; 1,000 each):

| | |
|---|---|
| a call into the library that does nothing (a stale handle): ctypes, the thread's registration, the lookup | 3.8 µs |
| a cold solve, from Python | 62.6 ms |
| a warm solve from its own answer | 63.8 ms: no faster with Wegstein, M8's D6 (tears start cold) |
| the report, made and copied out (36,434 bytes), then `json.loads` | 1.6 ms, then 1.05 ms: 4% of a solve |
| the streams as one array | 29 µs |
| the command line, a process a run: start, load, solve, report | 181 ms |

- **The command line's report is the library's, byte for byte,** but for
  its `file`, the path it was given, where text from Python has none. So
  criterion 2's "bit for bit" compares a report with its `file` aside, or
  `reflux.read(path)` gives the path (steps 2 and 10).
- **Solving other handles first changes nothing:** the reference flowsheet
  after ten solves of another gave the same bytes as in a fresh process.
- The V loop's own times aren't by turns with Python's, being another
  process; the call's 3.8 µs is the difference that matters.

**Criterion 5's ratio** (the 50-point study of the cooler's outlet T, 210 to
259 K, chunks of 8, 200 passes; 20 rounds by turns, medians of each round's
ratio to the built-in study on one worker):

| | time | against the study |
|---|---|---|
| `study.run`, built in | 2.43 s | 1 |
| a Python loop of set, warm solve and the streams' array, in the study's chunks | 2.39 s | 1.029 |
| the same, every point warm | 2.30 s | 0.972 |
| in chunks, each point's report made and parsed | 2.37 s | 1.023 |

So **criterion 5 stands as written,** 1.2, with room: what a Python loop
adds is the calls and copies, a few hundredths of a solve, and parsing every
report costs no more than that here. The risk table's fallback (arrays
straight from the solution) isn't needed for this flowsheet; a column's or
a PFR's profile makes a larger report, which step 12 measures.

**A Python unit's cost** (the cooler a `python` unit, its callback setting
the inlet's flows at 230 K and its P; 500 cold solves each by turns):
- **1.054× the heater's solve** with the callback in Python, 1.027× with it
  in V: 4 calls a solve, 111 µs inside each Python call, most of it two
  `np.ctypeslib.as_array` views.
- **A 40-point study over the feed's T,** the same unit: 1.46 s on one
  worker against the heater's 1.36 s, and 1.05 s on 4 workers, its callback
  then called from V's worker threads; every output the same bits on 1 and
  4 workers, and as the heater's.
- **Its outlet flashed on its flows** (as `flowsheet.feed_tp` does): 33
  numbers of the solve's report off the heater's, 3.3e-15 at most, with
  either callback, so it's the V side. The flash normalises what it's given,
  and the heater gives it its inlet's composition, normalised when that
  stream was made. Normalised afresh, 25 numbers still differ (7.5e-15); on
  the inlet's own composition, where the flows are its flows bit for bit,
  **none**. D8 is amended to that, and its duty (below).

**DWSIM's Python Script block** (`PythonScriptUO.vb` in DanWBR/dwsim, and a
run of DWSIM 9.0.5):
- **What a user writes:** a script that runs whole on each calculation, with
  the inlet and outlet streams as DWSIM's own objects, `ims1` to `ims6` and
  `oms1` to `oms6` (the help page says three of each), an energy stream each
  way, and `Flowsheet` and `Me`. DWSIM's hydrocyclone sample sets each
  outlet's T, P, mole fractions and flow through CAPE-OPEN's `SetProp`, and
  DWSIM flashes it: D8's shape, two state values and the flows, with
  DWSIM's internals in reach.
- **Its engines:** IronPython 3.4.1 by default (Python 3.4's language on
  .NET, no NumPy), or Python.NET behind one global lock, its output variables read back by
  parsing each local's text as a number.
- **A new IronPython engine on every calculation:** as the reference
  flowsheet's cooler, the block's `Calculate` took 240 ms a call (DWSIM's own
  solve of the whole flowsheet: 227 ms).
- **A script that raises** leaves the flowsheet solver reporting no error;
  only the block's `ErrorMessage` holds the traceback, and `Calculated` is
  false (M4's silent failures).
- **No balance is checked:** a script doubling its outlet's flow, 100 mol/s
  in and 200 out, solved with no error or warning.

**For the steps after:**
- step 1: the report's `file` for text from Python (above);
- step 7: D8 as amended: a duty left NaN is the balance's, and an outlet
  with its inlet's flows is flashed on its inlet's composition; outputs
  filled with NaN first and each checked;
- step 8: the wrapper catches BaseException; NumPy views of the callback's
  arrays are most of its cost, which a unit doing real work won't notice.

**Planted mistakes:** none: the spikes are measurements, not code the tests
hold. Each finding above was checked against its opposite, the probe's
failing callback, the bits by both callbacks and all three flashes, the
report with and without other solves first.

### 1. Flowsheet handles — done
`reflux_flowsheet_load` (text, with the directory its data paths are
relative to, or a path), `reflux_flowsheet_solve` (cold or warm),
`reflux_flowsheet_report` (the last solution's JSON, or the failure's) and
`reflux_flowsheet_text`. The registry's flowsheets, a lock each (D4).
**Tests:** every golden flowsheet loaded and solved in process, its report
the golden's; every failure kind a report; the handles' misuse refused.

Steps 1 to 5 were built together, as bundle B, at the owner's word ("Start
bundle B", 2026-12-02); every C function is in
[capi/flowsheet.v](../capi/flowsheet.v), declared in
[capi/reflux.h](../capi/reflux.h)'s "Flowsheets (M10b)", and every Python
one in [python/reflux/flowsheet.py](../python/reflux/flowsheet.py) and
[results.py](../python/reflux/results.py). The ABI stays 1: these are new
functions, and step 6's three phases are the break (D9).

**What was built:**
- `reflux_flowsheet_load(db, text, dir, file, …)`: the text read by
  `flowsheet.load_text` with the command line's unit types (the reactors'
  and the columns', as main.v's), its data relative to `dir`, its compounds
  `db`'s or the data root's for 0, and `file` the name its reports give it.
  A text the reader refuses is the new `REFLUX_FLOWSHEET_ERROR` (−6), its
  reason in `err` and its failure report, `reflux solve --json`'s, in the
  text buffer, `REFLUX_TOO_SMALL` if it doesn't fit, as any text out.
  The plan's "or a path" became Python's: the package reads the file's
  bytes and passes them, which is what the command line's reader reads.
- `reflux_flowsheet_solve(fs, warm)`: cold, or from the last two
  solutions as a study's next point starts (M8's D6), the predictor's
  ratio from the inputs set between them (`study.ratio`, made public, now
  refusing points of different inputs). A cold solve starts afresh as a
  chunk does; a failure leaves nothing to start from, as in a study.
- `reflux_flowsheet_report` and `reflux_flowsheet_text`
  (`Loaded.write()`, the file as it stands, inputs set since included).
- **A handle is used by one thread at a time (D4):** a busy flag, set and
  cleared under the registry's lock (`claim` and `release` in
  [capi/registry.v](../capi/registry.v)), and a call while another runs is
  the new `REFLUX_BUSY` (−7), never a wait or a race. Not a mutex per
  handle: V 0.5.2's `Mutex.try_lock` always fails on Windows unless built
  with `-d windows_7` (a V note).

**Found and fixed:** `Loaded.write()` wrote M4's tables alone, so a file's
reactions, sites, definitions, specs, studies and optimisations were left
out of what it wrote, since format 2 (CAT 1's written text didn't
load: "a reactor of this type needs the file's reactions"). It now writes
every table the reader takes, and
[flowsheet/write_test.v](../flowsheet/write_test.v) holds every file in
`testdata/flowsheets/` to writing what loads to the same tables, specs,
studies and optimisations, and the same text again, and methanol.toml's
conversion as a definition to the same report. (A flowsheet can't hold
`[fit.NAME]`: its reader refuses one, "no key fit here", where the fit
reader leaves a flowsheet's tables alone. So fits are a fit file's.)

**Tests** ([capi/flowsheet_test.v](../capi/flowsheet_test.v), in process,
11; tcc runs them in 74 s):
- every golden flowsheet (15) loaded and solved through the C API: its
  report the V API's, byte for byte, and the text it writes loads to the
  same report;
- load failures (a TOML error, a format, a misspelt type, a stream that
  joins nothing, a wrong unit) each the V API's reason and report; a
  report too big for the buffer, and one that loads writing nothing;
- solve failures, each kind a file reaches (`no_convergence`,
  `bad_specification`, `flash_failed`, `spec_not_met`), each the V API's
  report; `unbalanced` and the reactors' and columns' kinds come from the
  same `Loaded.failure`, which these hold;
- misuse: NULLs, a database's handle that isn't one, `warm` 2, a key
  twice, NaN, workers 0, a study it hasn't, a handle of another kind and
  one freed, and a busy one.

### 2. Results in Python — done
`reflux.read`, `Flowsheet.solve`, `Solution` (D5), `SolveError`, and
`to_dataframe`. **Tests:** each golden's streams and units read into arrays
equal to its report's numbers; pandas optional.

**What was built:** `reflux.read(path)` and `read_text(text, dir=, file=)`,
which load at once; `Flowsheet.solve(warm=True)`; `Solution` (D5) with
`streams`, a `Streams` mapping by name (`streams["gas"].T`) that is also
arrays across the streams in the report's order (`streams.T`,
`streams.molar_flows[:, j]`, `streams.F`), each phase label's values
(`streams.phases["liquid"].fraction`, NaN where a stream lacks it), `units`
by name, `specs`, `report` (parsed) and `json` (the text, `reflux solve
--json`'s); `to_dataframe()`, which alone needs pandas. `LoadError` and
`SolveError` (both `FlowsheetError`) carry the failure report, its `kind`,
`unit`, `line`, `key`, `reason`, `cause` and `suggestions` as attributes;
`Busy` is another call's flowsheet.

**Tests** ([python/tests/test_flowsheet.py](../python/tests/test_flowsheet.py)):
- every golden: each array the report's numbers exactly, each unit its
  entry, each phase's values or NaN, and the report the golden's to its
  V test's 1e-9;
- a load failure's line, key and suggestion, a solve failure's passes and
  a flash failure's unit and cause;
- the stream table as a DataFrame (pandas 3.1.2, pinned in
  `tools/python.vsh`), and in a process where pandas can't import,
  everything but `to_dataframe`, which says to install it.

### 3. Building in Python — done: D3 amended, approved
`reflux.Flowsheet` and its tables (D3), writing format 7's text. **Tests:**
every golden flowsheet built from Python objects writes text that loads to
the same flowsheet, and its report is the file's; each table and key the
format documents reachable; a bad value refused with the file's reason,
naming the table and key.

**What was built:** the builder (D3 as amended): `Flowsheet(components,
model, …)`, `table(kind, name, …)` and each kind's method (`feed`, `add`,
`model`, `solver`, `transport`, `definitions`, `estimate`, `site`,
`reaction`, `spec`, `study`, `optimize`, `fit`), and `to_toml()`, format 7:
dicts as inline tables, keys quoted where TOML needs it, strings with
TOML's own escapes (a control character without one is refused, since
reflux's reader refuses `\u`). A change after loading closes the handle,
and the next call loads it again, cold. Format 7 is read as format 6
(`flowsheet/file.v`, docs/flowsheet-format.md).

**D3 amended:** a quantity is a string with its unit, as the file takes it;
the file refuses a bare number for one, which the first builder test found.

**Tests** ([python/tests/test_build.py](../python/tests/test_build.py)):
every golden built from its file's tables by the builder's methods writes
format 7 that reads back to the same text, and solves to the file's report
byte for byte (neither names a file); each table the format documents has
its method; a wrong unit is a `LoadError` naming `unit.cooler.outlet_T`, a
bare number one naming `feed.hot feed.flow`; names with spaces, a
backslash and a quote survive the trip; a change reloads it cold.

### 4. Inputs and warm solves — done
`reflux_flowsheet_inputs`, `reflux_flowsheet_set`; `inputs()`, `set()`,
`get()`, `solve(warm=...)`. **Tests:** every input key of the reference
flowsheet changed and solved cold equals the changed file loaded afresh;
warm solves within the tolerance of cold; an unknown key refused.

**What was built:** `Loaded.inputs()` in
[flowsheet/vary.v](../flowsheet/vary.v), every number the feeds and units
read, as `input` gives each; `reflux_flowsheet_inputs` (all as JSON, or
one by key with the file's refusal) and `reflux_flowsheet_set` (keys and
SI values, by `Loaded.with`, refused whole or done whole);
`inputs()`, `get()` and `set()` in Python.

**Measured:** with Wegstein, the reference flowsheet's method, a warm solve
is the cold one to the bit: its tears start cold (M8's D6), and nothing
else in it starts warm. With direct substitution along the cooler's sweep,
warm within 6.8e-10 of the feed's flow, 3.7e-10 of T and 2.2e-8 RT in H of
cold, in fewer passes at every point; with a spec, its value from the last
point, 1 pass against 27.

**Tests:** in V, through the C API, warm solves are a study's points to the
bit, by direct substitution over uneven steps (so the predictor's ratio
isn't 1), each in fewer passes than cold; a warm solve after a failure is a
cold one to the bit; every input of the reference flowsheet moved 1% is
either refused as `Loaded.with` refuses it (the seven fractions, whose sum
breaks), changing nothing, or solved cold to the changed file's report,
byte for byte; `Loaded.inputs()`'s keys and order
([flowsheet/inputs_test.v](../flowsheet/inputs_test.v)). In Python, the
same for every input, warm against cold within bounds of 15, 27 and 4.6
times what was measured, a spec warm in fewer evaluations, and unknown keys,
NaN and refused values.

### 5. Studies, optimisations and fits — done: D7 amended, approved
`reflux_study`, `reflux_optimize`, `reflux_fit` (a file's by name, or a
study defined by its inputs, values and outputs), the points as arrays with
statuses and reasons. **Tests:** M8's studies, optimisations and fits from
Python equal the command line's reports bit for bit; 1 to 8 workers the same
bits; a point that fails, and one with no value, each with its reason.

**What was built:** `Loaded.studies_from(text)` in
[flowsheet/studies.v](../flowsheet/studies.v), `[study.NAME]` tables read
against a loaded flowsheet by the file's own reader, and refused if the text
holds anything else; `reflux_flowsheet_study` (the file's study, or the
caller's as text), `reflux_flowsheet_optimize` and `reflux_fit` (a fit
file's text, no handle), each writing the command line's report.
`run_study`, `sweep`, `run_optimize`, `run_fit` and `reflux.fit` (D7 as
amended), and `StudyResult` (inputs and outputs as arrays, a status, the
reasons and the errors per point), `OptimizeResult` and `FitResult`.
[tools/capi_reference.v](../tools/capi_reference.v) now writes the V API's
reports of every golden, methanol_study's study, series.toml's `best` and
ethylene's fit, for the Python tests to hold the library to, bit for bit
(D10).

**D7 amended:** the names, since `.study` and the others add tables (D3).
A builder's `.fit` tables make a fit file, not a flowsheet (the flowsheet
reader refuses them): `run_fit` reads its text as one, which needs format 3
(or 4 or 5 for an activity model), so it's built with `format=3`; a test
builds ethane_propane.toml's fit so and gets the file's report.

**Tests:** in V, a file's study on 1 and 3 workers, and the same study given
as text, the V API's report byte for byte; an optimisation and a fit the
same; a text with no study, one with a flowsheet's table and one naming no
input each refused. In Python
(`test_flowsheet_reference.py`, step 10's
[test_command_line.py](../python/tests/test_command_line.py) since),
every golden's report, the study on 1, 2 and 4 workers, the optimisation on
1 and 3 and the fit, each the V reference's bit for bit; a sweep of 4
chunks on 1, 2 and 8 workers, the same report to the byte (methanol's study
is one chunk, so its workers have nothing to share); a sweep the file's own
study, its SI numbers given their units; a failed point and outputs
with no value, each with its reason; optimisations named, one with no
optimum, and a fit.

**Bundle B's planted mistakes:** 43, each alone in a copy of the tree, its
V tests under tcc or its Python tests against the built library:
- 38 caught as planted, one of them after it was written again, since it
  left a variable unused and didn't build;
- 3 caught once a test was added or tightened: a study's `workers` check
  (the test's call was refused for having no study, not for its workers),
  `[definitions]` dropped from what `write()` writes (no file in
  `testdata/flowsheets/` has one: methanol.toml's conversion made one), and
  `close()` keeping its inputs-set flag (the test loaded it again first);
- 1 whose code went: `[fit.NAME]` in `write()`, which no flowsheet can
  hold;
- 1 explained: Python's workers defaulting to one rather than every
  processor gives the same bits, as criterion 5 says it must.

Before them, reading the warm-start test found it blind: on Wegstein a warm
solve is the cold one, so mistakes in the predictor couldn't show. It runs
by direct substitution over uneven steps now, and the mistakes there were
caught.

**Bundle B's checks:** the full tcc check ran 456 test files (with the two
worktrees inside the tree): 455 passed, and `capi/fuzz_test.v` didn't build,
its own generic `pick` clashing with the C API's new one (a V note); renamed
`plan_index`, it and the C API's other tests passed alone, with no notices,
and fmt, vet, the build and the smoke runs by hand.

**CI on bundle B's commit** (`9095ee5`, run 46972289964): both Windows jobs
passed, the Python tests with them; both Ubuntu jobs failed on one file,
`capi/capi_test.v`, which V's compiler couldn't build: "V panic: stack
overflow". V on Windows has a 32 MB stack and on Linux 8 MB. A copy of V with
its stack set to 8 MiB overflowed here too, and bisecting the test under it
found `(item as Thing).n`, an `as` cast from the registry's `Item`, deep
since `Item` holds a flowsheet's handle (a V note). Its three casts are a
smart cast now (`thing_n`), and every C API test builds under that copy.

### 6. ABI 2: γ–φ fluids, water and three phases — done
`reflux_fluid_gamma_phi` (the liquid model, the vapour, Poynting, Henry's-law
solutes, a file's pairs), IAPWS-95 and IF97 by equation, and the flash's
three places (D9); `reflux_transport` for the second liquid. The package's
`db.fluid('NRTL', ...)`. **Tests:** M6's γ–φ and three-phase states, M5's
water states, bit for bit with the V reference; M6's 125 refused points.

Steps 6 to 9 were built together, as bundle C, at the owner's word ("Start
bundle C", 2026-12-03). `REFLUX_ABI_VERSION` is 2 from here, and the package
refuses a library of 1.

**What was built:**
- `reflux_fluid_gamma_phi(db, liquid, names, nc, vapour, kij, poynting,
  henry, n_henry, missing, pair_a, pair_b, pair_values, n_pairs, …)` in
  [capi/database.v](../capi/database.v): `Database.gamma_phi` with a file's
  `[model]` choices. The liquid is `REFLUX_NRTL` (0) to
  `REFLUX_UNIFAC_DORTMUND` (5), the vapour `REFLUX_IDEAL_GAS` (−1) or a
  cubic, `missing` 1 to take a pair the bank lacks as ideal, and each pair
  its parameters as expressions in T, as `[[model.pairs]]` writes them
  (three for NRTL, two for UNIQUAC and Wilson, none for UNIFAC). Every
  mistake is refused before the data are read (`REFLUX_BAD_ARGUMENT`), so
  that what `components` refuses after is the data's (a pair the bank lacks
  is `REFLUX_DATA_ERROR`, naming it).
- `REFLUX_IF97` (5), water by IF97's phases (M5b), as `REFLUX_IAPWS95` (4)
  has been since M5a.
- The flash's three places (D9): each point's phases are `phase[(k·n + i)·3
  + j]` and `x[(i·3 + j)·nc + c]`, liquid (0), vapour (1), liquid2 (2);
  `n_phases` up to 3; `REFLUX_POINT_MORE_PHASES` only for a fourth phase or
  a third liquid. β is the vapour's fraction, 0 for two liquids.
  `reflux_transport` takes `REFLUX_LIQUID2` (2).
- **What a γ–φ fluid or IF97 can't give** is said, not guessed. A γ–φ
  liquid is incompressible ((∂P/∂V)_T = −∞, M6's seam), so it has no Cv
  and no speed of sound: `reflux_props` gives those two NaN at a point it
  otherwise answers (the rest are finite as ever). Neither has F(T, V, n),
  so TV and UV are refused (`REFLUX_BAD_ARGUMENT`, "a TV flash needs F(T,
  V, n)", before any point). A γ–φ fluid has no vapour pressure of its own
  (its solvents' are their correlations'), so `reflux_psat` is
  `REFLUX_DATA_ERROR` there; IF97's is region 4's, from 273.15 K.
- The package: `db.fluid("NRTL", names, vapour=None, kij=None,
  poynting=True, henry=(), missing="refuse", pairs=None)` for each liquid
  model, `db.fluid("IF97", ["water"])`, `Fluid.vapour` and
  `Fluid.solutes`, `FlashResult.liquid2` and `Phase.LIQUID2`, the flash's
  arrays with an axis of three places; `_native`'s `LIQUIDS`, `IDEAL_GAS`
  and `PHASES`. [docs/python.md](python.md) has both kinds of fluid, with
  the ethanol–water azeotrope and water–1-butanol's two liquids.
- [tools/capi_reference.v](../tools/capi_reference.v) writes five more
  fluids for the bit-for-bit tests: PR water, n-decane and methane at two
  three-phase states; IF97 water; NRTL ethanol–water with a pair given,
  ideal-gas vapour and Poynting; NRTL water–1-butanol with a PR vapour, at
  a state with two liquids; and UNIQUAC methane–water with methane by
  Henry's law. Each fluid's every function but those it refuses.

**Criterion 8's 125 points:** the exit script's map (M10a) at points where
M6's D14 had the C API refuse two liquids. Every one of the 6,480 is
answered now, the 125 with two liquids and β = 0, held by
[test_examples.py](../python/tests/test_examples.py); M3's 39 splits by
`thermo` are 39 again, one of them two liquids.

**Tests:** in V,
[capi/database_test.v](../capi/database_test.v) (each γ–φ fluid the V
API's setup, by model, vapour, Poynting, Henry's law, a pair and `missing`;
IF97; 17 mistakes each with its reason), [flash_test.v](../capi/flash_test.v)
(PT, PH, PS, TVF and PVF on NRTL ethanol–water and IF97 the V API's, TV and
UV refused with nothing written), [props_test.v](../capi/props_test.v) (a
γ–φ fluid's two roots, Cv and w NaN; IF97's vapour pressure, refused below
273.15 K and at Tc), [transport_test.v](../capi/transport_test.v) (water–
1-butanol's liquid, liquid2 and vapour, and IF97's, the V API's), and the
header's new names ([capi_test.v](../capi/capi_test.v)). In Python, every
new fluid of the reference bit for bit through each function
([test_reference.py](../python/tests/test_reference.py)), the fluids and
their mistakes ([test_database.py](../python/tests/test_database.py)), the
flash's three places and its liquid2 view
([test_flash.py](../python/tests/test_flash.py),
[test_flashes.py](../python/tests/test_flashes.py)), and the docs' examples.

**Found:** inside water–1-butanol's three-phase band at one atmosphere the
V API's PH flash doesn't converge (`no_convergence`). Two components and
three phases at a fixed P leave no freedom: the band is one T, where H
jumps, as a pure component's is at its Tsat, and M3's PH flash gives a pure
component inside its jump its β from the energy balance but has nothing of
the kind for a binary's three phases. The reference skips PH there, and it
is carried forward, for M6's flash, not M10b's.

**Planted mistakes** (run with step 9's): 16, in `capi/database.v`'s
checks and what it passes on, the flash's liquid2 place and its TV/UV
refusal, `reflux_props`' NaN Cv and w and IF97's saturation line, and the
package's γ–φ arguments. 15 caught; 1 after a test was added: `missing`
(`ideal`) of 2, refused as −1 was.

### 7. Python units: the V side — done: D11 decided, report format 7
The `python` unit type and its maker over a callback (D8), format 7, the
command line's refusal; the V struct holding the callback. **Tests,** with a
V function as the callback: a heater's work gives the heater's flowsheet bit
for bit in a recycle; a reacting unit checked on its elements; a broken
balance, a NaN, a wrong length and a failure code each refused with its
reason; a study over it on workers.

**What was built:**
- [flowsheet/external.v](../flowsheet/external.v): `ExternalUnit`, a unit
  whose work is a class's, run through the `Classes` interface (`names()`,
  `run(class, ExternalCall) !ExternalAnswer`), which `load_text` takes as
  `LoadParams.classes`. The command line passes none, so its refusal is
  the maker's, at the unit's `type` line: "a python unit's class is
  Python's: reflux's Python package loads such a file, with the class
  registered, and the command line can't" (`reflux solve`, `study` and
  `optimize` alike).
- Its maker reads `class` (refused if it isn't registered, naming those
  that are and the closest), `in` and `out` (one each at least), `reacts`,
  and `parameters`, each a number or a quantity of any dimension as a
  string (`Section.any_quantity`: `"230 K"`, `"1226.85 degC"` as 1500 K,
  `"2 L"` as 0.002), given to the class in SI and an input like any
  other, so `set()` and a study vary `unit.cooler.parameters.T`.
- Its `calculate` runs the class, checks what it gave (each outlet's
  count, its flows finite and not negative, T and P positive and finite,
  H finite, the duty finite or NaN), and flashes each outlet as the
  heater does: PT, or PH from the inlet's T, on the inlet's composition
  where its flows are that inlet's (D8 as amended). Its duty is the one
  given, or, left NaN, the energy balance's: for one inlet and one outlet
  with the same flows the heater's own F·(h_out − h_in), so a cooler's
  duty is the heater's to the bit, else ΣF·H out less ΣF·H in.
- The solver checks its balances as any unit's: a duty given that the
  balance doesn't close on, or flows that don't balance, are `unbalanced`
  with the closure. A unit with `reacts = true` is checked on its
  elements: `kinetics.element_rows`, moved out of `reactors` so that
  `flowsheet` can use it (the five reactors' makers now call it).
- `FlowsheetError`'s kind `unit_failed`: the class failed (its reason, a
  traceback from Python) or gave what reflux can't use (saying what).
  **D11 decided:** the report moves to format 7 for this one failure kind,
  a value a format-6 reader doesn't know; a `python` unit's results are
  any unit's, with no key of its own. Format 6 added `column_failed` the
  same way. Every golden report was written again, only `format` moved.
- [capi/units.v](../capi/units.v): `PyClasses`, the `Classes` over one
  callback, `reflux_unit_fn` (a C function pointer) with a context for each
  class. The library calls it with each inlet's row of `nc + 6 + 3·(4 +
  nc)` numbers (its molar flows, the six of `REFLUX_FLASH_VALUES`, then
  each place's fraction, V, H, S and composition, NaN for a phase it
  hasn't: `reflux_flash`'s own layout), the unit's parameters by name, and
  room for its outlets (`nc + 2` each), their specs (`REFLUX_FLASH_PT` or
  `REFLUX_FLASH_PH`), its duty (NaN unless given) and 16 KiB of text: its
  warnings, a line each, or why it failed. A code other than 0 is the
  unit's failure, with its text as the reason, or the code where it left
  none; text that isn't UTF-8, and a spec of neither kind, are refused
  saying so. It's a struct with a method, never a closure (D8).
- `reflux_flowsheet_load` takes the callback, the classes' names and their
  contexts (`NULL`, `NULL`, `NULL`, 0 for none); each is checked first
  (`REFLUX_BAD_ARGUMENT`): a callback for the classes, no name empty,
  twice or not UTF-8. [reflux.h](../capi/reflux.h) documents the contract
  on `reflux_unit_fn`.
- File format 7 and the `python` unit in
  [flowsheet-format.md](flowsheet-format.md); report format 7 and
  `unit_failed` in [report-format.md](report-format.md).

**Tests:** [flowsheet/external_test.v](../flowsheet/external_test.v), with V
classes standing in for Python's: the reference flowsheet with its cooler
a python unit doing the heater's work by T is the heater's report bit for
bit, but for the unit's type, and its parameter varied by `with` is the
heater's `outlet_T` varied; a methane burner that says it reacts balances
on its elements (to 1e-15, its duty between −230 and −210 kW), and is
refused `unbalanced` said not to react, or making CO₂ from nothing; nine
mistakes each refused with its reason (a raise, two outlets for one, four
flows for five, a NaN and a negative flow, 0 K, no P, an infinite H and
duty), a wrong duty refused by the balance, warnings in the report;
the file's refusals at their lines (the command line's, format 6, an
unregistered class with the closest, `reacts = 1`, a parameter with no
unit or a bool, an empty `out`), and parameters on an offset scale.
[capi/units_test.v](../capi/units_test.v), through the C API with a V
function as the callback: by T and by duty, the heater's report bit for
bit in the reference recycle; each inlet's row the inlet's `reflux_flash`
exactly, by place; a traceback, a failure code with no text, specs −1 and
9, and text that isn't UTF-8, each `unit_failed` with its reason; a study
over the unit on 1 and 4 workers `reflux study`'s over the heater bit for
bit but for the key; the load's seven mistakes in its classes, and a class
not registered. [main_test.v](../main_test.v): the command line's refusal.

### 8. Python units: the Python side — done
`reflux.Unit` (subclass it, write `calculate(inlets) -> outlets`), its
registration with a flowsheet, inlets and outlets as NumPy arrays, the
traceback of an exception. **Tests:** criterion 7 from Python, with NumPy and
SciPy (a unit solving its own equation by `scipy.optimize.brentq`); a Python
unit under 8 Python threads and under a study's workers.

**What was built:** [python/reflux/units.py](../python/reflux/units.py):
- `reflux.Unit`, subclassed with a `calculate(self, inlets, **parameters)`
  that returns an `Outlet` for each outlet port (one alone for one), or an
  `Outcome` with them, its duty (W, `None` for the balance's) and its
  warnings. An instance is made for each unit of the class, by name, the
  first time it's calculated, and kept for the flowsheet's life.
- `Inlet`: `molar_flows` (a NumPy array), T, P, `vapour_fraction`, H, S
  and V per mole, `mole_fractions`, F, and `phases`, an `InletPhase` by
  label ("liquid", "vapour", "liquid2"), each with its fraction, V, H, S
  and composition. `Inlet.F` sums the flows in order, as reflux's
  `numeric.sum` does, so `H + Q/F` is the heater's outlet H to the bit
  (NumPy's pairwise sum isn't).
- `Outlet(molar_flows, P=..., T=...)` or `(..., P=..., H=...)`, checked as
  it's made (one of T and H, one value per compound).
- Registration: `reflux.read(path, units=[Cooler])`, `read_text` and
  `Flowsheet(..., units=...)` take the classes, a list by their names or a
  dict by the file's; `Flowsheet.register` adds more, and the builder's
  `.add("python", name, class_=Cooler, ...)` registers its class and writes
  its name. Each load registers its classes under fresh contexts, released
  with the flowsheet.
- The callback, `_dispatch`, one ctypes function for every flowsheet: it
  finds the class by its context, gives `calculate` its inlets and
  parameters, checks what it returns and writes the outlets. Nothing it
  raises crosses into the library: an exception in `calculate`, a
  `KeyboardInterrupt` too, is the unit's failure with its traceback from
  `calculate`'s frame down (the package's own frames aren't the user's);
  a mistake in what it returns is one line, saying what.
- `tools/python.vsh` pins SciPy 1.18.1 for the tests, as pandas.

**Tests** ([test_units.py](../python/tests/test_units.py), 19): a unit by
T and by duty is the heater's flowsheet bit for bit inside the recycle;
one cooling to a duty by finding its T with `scipy.optimize.brentq` on
the package's own PT flash (NumPy, SciPy and the C API from inside the
callback) converges there, its duty −1.5 MW to 1e-6 of it and its T the
heater's to 1e-7 K; the burner on its elements, refused said not to react
or making CO₂; a study over a unit on 1 and 4 workers is the heater's
bit for bit; 8 Python threads, each loading and solving its own flowsheet
cold and warm three times, get the serial answers bit for bit; an inlet
is its own flash, every phase; twelve mistakes, each the unit's failure
saying what (a ZeroDivisionError's traceback, two outlets for one, four
flows for five, `None` or a str returned, a NaN T, a negative flow, an
outlet with both T and H, a duty off the balance, the flowsheet's own
solve inside calculate (`Busy`), a `KeyboardInterrupt`), with one that
does its work right; registration's mistakes (none registered, the wrong
one, a class that isn't a `reflux.Unit`), a dict naming a class, the
builder's class. [test_library.py](../python/tests/test_library.py) holds
`UNIT_FN` to the header's typedef.

**Found:**
- The heater by duty is H + Q/F, and NumPy's `sum` of the flows adds
  pairwise: an F one ulp off moved the outlet's H, and the recycle's
  answer, by its last bits. `Inlet.F` adds in order.
- An exception's traceback through ctypes shows the package's frames above
  the user's; the reason now starts at `calculate`.

### 9. Threads, memory and fuzzing — done
M10a's step 6 for every new function: seeded fuzzing (bad text, keys,
values, handles, callbacks), 8 threads with their own flowsheets, and the
heap over 10,000 loads and solves.

**What was built:**
- [capi/fuzz_test.v](../capi/fuzz_test.v): M10a's fuzz gains ABI 2's fluids
  (NRTL ethanol–water on an ideal gas, UNIFAC water–1-butanol on PR,
  UNIQUAC methane–water with methane by Henry's law, IAPWS-95 and IF97
  water) through every point function, γ–φ's cv and w allowed NaN, and a
  second test for every flowsheet function: load, free, solve cold and
  warm, set, report, text, inputs, study, optimize and fit, with handles
  live, freed, never made or of the wrong kind, keys and values garbage or
  nearly right, buffers too small, and files mutated byte by byte from six
  seeds (the reference, the reference with a Python cooler honest and
  with one returning garbage, the decanter, a two-in two-out box both
  ways, a reacting burner). Each call's code must be one its function
  may return, its reason valid UTF-8 inside the buffer, a report or text
  that comes back JSON or TOML that parses, every number in a solution
  finite. The callback draws its garbage from a hash of its own inputs,
  so a study's workers get the same bits, and checks everything the
  library promises it (the rows' layout, NaN in an absent phase, its
  text's room). Seed 20261207, 400 flowsheets by default
  (`REFLUX_FUZZ_SHEETS`), about 20 s. Seeds 1 to 4 at 2,500 each passed
  too, once the two fixes below were in: about 230 loads, 200 solves, 20
  studies and 50 fits answered a seed, every other call refused with a
  code its function may return and its reason.
- [capi/units_test.v](../capi/units_test.v): 8 threads, three rounds
  each, every thread loading and solving its own flowsheet cold and warm,
  Python units and heaters mixed, each answer the serial one bit for bit;
  a callback that fills its whole text buffer.
- [python/tests/test_memory.py](../python/tests/test_memory.py): 10,000
  flowsheets read with a Python unit, each solved, one input set and
  solved warm (its T checked), every hundredth left to Python's collector,
  not closed; the library's live bytes after a full collection in the
  second half held within 256 KiB of the first half's most, and no
  context left registered.

**Found and fixed:**
- *A feed with no finite H.* Seed 1, set to 10¹² K, made a feed whose
  ideal-gas Cp overflows: its H was +∞, the balance checks' `>` let the
  NaN through, and the solution held infinities. A stream read from a
  file, and every unit's outlet, must now have a finite H, S and V
  (`Stream.unfinite`), refused at its line or as the unit's
  `flash_failed`; the balance checks are written `!(x <= bound)`.
- *A load that never returned.* Seed 2 cut a file after
  `mole_fractions = { water = 0.75, 1-butanol`, and V 0.5.2's TOML parser
  spun on it for ever: its `Parser.key()` reads a key of digits and a dash
  until an `=`, `.` or `]` and never checks for the text's end. As with the
  `\u` escape's panic, `check_text` now refuses such a key unless an `=` or
  `]` follows on its line ([file_test.v](../flowsheet/file_test.v): eleven
  texts that hung, seven that read). `REFLUX_FUZZ_TRACE=1` prints each call,
  and each load's text, to stderr first, which found it.
- *A parameter of `nan` or `-inf`.* A bare number in a quantity's place
  took either (TOML has both); refused now, as an expression giving one
  (`1/0 K`) already was.
- *Memory growing with every solve:* about 140 bytes a plan, and
  `Loaded.solve` plans on every call without specs, so 5,000 re-solves of
  one flowsheet grew the live bytes from 870 KiB to 1,472, and the
  10,000-load test failed (8.55 MB against 4.87 MB). V never frees a
  capturing closure: the tear search's sort (`sort_with_compare` by a
  closure over the cycles' lengths), a reactor maker's filter, the column
  start's helper and the activity banks' text builder each made one. Each
  is now a plain function or inlined, the same bits (every golden, the
  touched tests); the re-solves hold at 870 KiB. In v-for-go, with where
  else closures hide.

**Planted mistakes** (steps 7 to 9; step 6's are in its write-up): 54, in
`flowsheet/external.v`, the stream and balance checks, `capi/units.v`,
`capi/flowsheet.v`, `python/reflux/units.py` and the TOML guard. 41 caught
(three of the guard's four as the hang itself, at a 240 s limit); 12
caught after tests were added or tightened:
- an outlet's P of zero, and an empty outlet's composition;
- a measure's value finite (the exchanger's UA, `(1/0) [kW/K]`);
- `unfinite` on an infinite H, S and V, each;
- a callback filling its whole text buffer;
- `Inlet.F` in order, on flows where NumPy's and Python's sums differ;
- one instance kept for a unit's calls and solves;
- `calculate`'s traceback for a `KeyboardInterrupt`, not one line;
- a closed flowsheet's contexts released;
- an outlet that isn't an `Outlet`;
- one class given alone;
- an inlet at its bubble point keeping its incipient vapour.

1 explained: the balance checks written `b > tol` again. Every stream now
has a finite H, S and V before its balance is taken, so the balance can't
be NaN there, and `!(x <= tol)` is defence in depth that no test can reach.

**The bundle's checks.** The full tcc check ran 458 test files (with the
worktrees inside the tree): 457 passed, and `reactors/flowsheet_test.v`,
which still held the report at format 6, passed alone once it held
`flowsheet.report_format` (M5b's same miss, so no longer a literal); fmt,
vet, build and smoke by hand. `tools/python.vsh test` built the library
and the reference, then stopped where uv couldn't reach PyPI; its pytest
run, `--offline` from uv's cache, passed (192, the heap's 10,000 loads and
the install among them).

### 10. The command line's bits — done
`tools/python.vsh` builds the command line with the library's compiler and
flags; the Python tests compare every golden's report, M8's studies,
optimisations and fits, and the exit script's numbers bit for bit.

**Built.** `tools/python.vsh test` builds `reflux` itself, gcc
`-nocache -W -ffp-contract=off` and `-prod` as the library is, into its
temporary folder, and points `REFLUX_COMMAND` at it (3 min 17 s here).
`python/tests/test_command_line.py` (it was `test_flowsheet_reference.py`)
runs it as a process from the source root, `reflux … --json OUT`, and
compares what it wrote, byte for byte:
- every golden flowsheet (15), read from its file through the library and
  built from Python objects (`support.built`, named as the command line
  names the file), each cold solve's report;
- `methanol_study.toml`'s study, from Python on 1, 2 and 4 workers, against
  `reflux study --workers 1`;
- `series.toml`'s optimisation `best` on 1 and 3 workers;
- `ethylene.toml`'s fit, through its text and by `reflux.fit` (which names
  the path it's given, the rest the same);
- two failures, carried by the exception against `reflux solve`'s exit 1
  and its JSON: a file refused (`outlet_T = "230 bar"`, `LoadError`) and a
  solve that stops at two passes (`SolveError`, `no_convergence`), each
  written outside the tree and named by its whole path;
- the exit script's solve and sweep (step 11).

`tools/capi_reference.v` no longer writes flowsheets' reports: its copy of
what `main.v` does (`flowsheets_json`, its own `unit_makers`) is gone, so
the command line's own path, its options and makers included, is what's
held. `goldens()` and `built()` moved from `test_build.py` to
`support.py`, `built` taking the file's name.

**Measured.** All 24 of the file's tests pass; none needed a tolerance.

### 11. The exit script and the docs — done
`python/examples/reference_flowsheet.py`, notebook-style (`# %%` cells): M4's
reference flowsheet built in Python, solved, one input swept, a plot, and the
command line's numbers; `docs/python.md`'s flowsheet chapters, each example
run in CI.

**Built.** `python/examples/reference_flowsheet.py`, four cells: the
flowsheet from Python objects (`build()`, each table of `reference.toml` by
its method), its solve and stream table, a sweep of the cooler's outlet T
from 210 to 250 K in 17 points (each T exact in binary), and a plot of the
drums' flows and the cooler's duty (`docs/images/reference-flowsheet.png`).
It runs as a script, its figure named on the command line (a name ending
`.png`, `.svg` or `.pdf`, so an editor's own arguments aren't taken for
one). `docs/python.md` gains a chapter, Flowsheets, with Results, Building
one in Python, Failures, Changing inputs, Studies, Optimisations and fits,
and Units written in Python, each example run by `test_docs.py` (which now
runs the page from the source root, its examples reading files by paths
from there); its opening, Closing (a flowsheet's handle), Threads (one
thread at a time on a flowsheet, `Busy`; flowsheets on threads of their
own) and the exit scripts.

**Tests.** `python/tests/test_reference_flowsheet.py`: the script runs and
prints its stream table, its 17 points solved, and a PNG of 1210 × 462; its
flowsheet's inputs are `reference.toml`'s, value and unit, and its text reads
back to itself; at every point what leaves is the feed's 100 mol/s, to the
tears' tolerance (8.4e-13 measured); colder, the cooler takes more heat,
less leaves as gas and more goes back. `test_command_line.py`: its solve is
`reflux solve reference.toml`'s and its sweep `reflux study`'s on the same
flowsheet with a `[study.sweep]` table, byte for byte with the file's name
left out.

**Found.** The sweep's 230 K point is the cold solve's to the bit, and every
point takes four passes: M4's units have no warm start (only the reactors
and the column do), and with Wegstein's method a point's tears start cold
(M8's D6), so each point is its cold solve. The test holds it so. NumPy
prints the gas's flows in scientific notation (they span more than 10³), so
the page prints them as a list; every number
on the page is rounded, so it reads the same on both OSes.

### 12. Speed — done
`tools/gen_m10b_bench.py`, `testdata/m10b_bench.json`, `benchmarks/m10b.v`
and its part of `docs/benchmarks.md` (criterion 12).

**Built.** [tools/bench_m10b.v](../tools/bench_m10b.v), V's side: the text
timed (`--text`, reference.toml at format 3 with a 50-point study of the
cooler's outlet T, 210 to 259 K), its build, and n cold solves with their
reports or n runs of the study, each after one untimed.
[tools/gen_m10b_bench.py](../tools/gen_m10b_bench.py) builds the library,
the bench and the command line alike (gcc `-prod`, `-ffp-contract=off`),
then times in 8 rounds, each kind in turn: a cold solve in V, from Python
and by `reflux solve --json`; the study in V, from Python (`run_study`) and
as a Python loop of `set()` and a warm `solve()`, with each solve's
report and without; the reformer's PFR over 20 points of its feed's T, a
sweep from Python and the loop both ways; and a cold solve from Python with
the cooler the heater and a `reflux.Unit` doing its work, counting its
calls and the time inside them. [benchmarks/m10b.v](../benchmarks/m10b.v)
reads the fixture and writes "Flowsheets from Python" in
[benchmarks.md](benchmarks.md); `tools/benchmarks.vsh` adds it.

**Measured** (the laptop, 2026-12-08, run again with the fallback; the
first run, on 2026-12-07, had every time about 1.6 times these, the
laptop's power state, and the same ratios to 0.01):

| | |
|---|---|
| a cold solve and its report, in V | 20.3 ms |
| the same from Python, parsed into a `Solution` | 28.5 ms |
| `reflux solve --json`, a process | 131 ms |
| the study, 50 points on one worker, in V | 1.02 s |
| the same from Python | 1.32 s |
| a Python loop of `set()` and a warm `solve()` | 1.42 s: 1.07 times the study from Python |
| the same, `solve(report=False)` | 1.34 s: 1.01 times |
| the reformer's PFR, 20 points, a sweep from Python | 246 ms |
| its Python loop | 431 ms: 1.75 times |
| the same, `solve(report=False)` | 255 ms: 1.04 times |
| a Python unit doing the heater's work | the heater's bits, 4 calls a solve, 10.2 µs inside each |

What Python adds to a solve is mostly V's code running slower inside the
library in a Python process (M10a's finding, carried forward from its step
7): the study, whose points never cross, is 1.30 times V's from Python, a
solve 1.41 times. A call's cost through a Python unit is below what a whole
solve resolves: the two medians differ by 0.59 ms a solve, inside the
heater's own spread (a middle half of 3.4 ms); step 0 timed the crossing
alone, 3.8 µs.

**Tests** ([benchmarks/m10b_test.v](../benchmarks/m10b_test.v), 5):
everything timed, the Python unit with the heater's bits and calls
counted; the loops within criterion 5's 1.2, the median of each round's
ratio (the reference's with reports and without, the PFR's without); the
text timed being reference.toml with its one study; the V
timings leaving out their first run; the committed report holding the
section the fixture writes.

**Found: a PFR's report makes a loop slow.** Step 0 left a larger report to
this step. On one worker, over 20 points of its feed's T:

| flowsheet | its report | the study, a point | a Python loop, a point | loop/study |
|---|---|---|---|---|
| `reference.toml` | 36 kB | | | 1.07 (above) |
| `depropanizer.toml`, a column | 33 kB | 18.1 ms | 16.8 ms | 0.93 |
| `reformer.toml`, a PFR | 182 kB | 12.8 ms | 21.9 ms | 1.71 |

A point of the reformer's loop is its solve (12.2 ms), the report made and
copied out (4.3 ms) and parsed into a `Solution` (3.4 ms): its PFR's
472-step profile, in every report. Criterion 5's 1.2 held on M4's
reference flowsheet, the exit script's, and on a column, and not on a
PFR's.

**The fallback** (after bundle D, at the owner's word, 2026-12-08: "Build
the fallback"), the risk table's: the stream table straight from the
solution, the report only when asked. D5 is amended for it, approved on
2026-12-08.
- `flowsheet/report.v`: `Loaded.stream_reports(sol)`, the report's stream
  entries, which `report()` now takes its own from, and `Loaded.layout()`,
  the compounds and each stream's name and ends, which no solve changes.
- `capi/flowsheet.v`, `capi/reflux.h`: `reflux_flowsheet_layout` (the
  layout as JSON, before any solve) and `reflux_flowsheet_streams` (the
  last solution's table, a row of doubles a stream:
  `REFLUX_STREAM_VALUES` 9, four values a compound, then each place's
  `REFLUX_STREAM_PHASE_VALUES` 7 and composition, liquid, vapour, liquid2,
  NaN for no phase or a null; the room it needs in `*needed`,
  `REFLUX_TOO_SMALL` with nothing written, refused before a solve and
  after a failed one). New within ABI 2, which no release has had.
- `python/reflux/flowsheet.py`, `results.py`: `solve(report=False)`, a
  `Solution` with its streams alone (`has_report` False), the same
  `Streams`, its arrays read-only slices of one array, each `Stream` made
  when asked for, its `data` the report's entry but for `transport_notes`;
  `units`, `report`, `json`, `balance`, `worst_unit` and `specs` refuse,
  saying to solve with the report. A failed solve raises `SolveError` with
  its report either way. `solve()` is as it was.

Over 20 points of each flowsheet's feed T on one worker, loop over study,
with each solve's report and with `report=False` (the scratch loop; the
bench's own runs above): the reformer 1.69 and 1.06, `depropanizer.toml`
0.96 and 0.87, `methanol_column.toml` 1.02 and 0.91, the reference 1.09
and 1.03. A PFR's loop is now within criterion 5's 1.2.

**Tests.** `capi/flowsheet_test.v`: every golden's layout its report's
compounds and stream ends, and every number of its table the report's, NaN
for null and no phase (4,652 asserts); before a solve, one room short,
after a failed solve and a bad handle each refused as it should be.
`capi/fuzz_test.v`: the layout among the texts, the table with room at
the edge or anywhere, never written past, `*needed` exact.
`capi_test.v` and `test_library.py`: the two constants, the header's.
`python/tests/test_flowsheet.py`: every golden's `solve(report=False)`
streams the report's arrays bit for bit (NaN where it has none), read-only,
each stream its report entry but for `transport_notes`, and the same
DataFrame; the refusals' message and a failure's `SolveError`; a warm
loop's flows and H the same bits either way, and the layout again after
`close()`; a flowsheet built on, a unit added, solved without its report
in its new layout. `benchmarks/m10b_test.v` holds the PFR's loop within 1.2
without reports.

**Planted mistakes (the fallback):** 22, in `capi/flowsheet.v` (a row's
width, a place's index, a block written twice, a null as 0, a failed
solve's rows served, the room and `*needed` off by one, a row's offset,
absent places as 0), `flowsheet/report.v` (a stream's ends swapped, the
compounds reversed), `results.py`, `flowsheet.py` and `_native.py`, each
alone in a copy of the tree, the library built again for a V mistake:
- 21 caught as planted;
- 1 caught once a test was added: the layout kept whatever the handle,
  which no test reloaded between two solves without the report; a
  flowsheet built on, a unit added, now is.

The full tcc check passed (459 test files, fmt, vet, build and smoke), and
`tools/python.vsh test` passed (232).

**Planted mistakes:** with steps 10 and 11's, in step 14's write-up.

### 13. Release v0.9.0 — done
v.mod and the package at 0.9.0, the CHANGELOG entry undated until the tag,
every golden written again, and the release gate.

**Built.** v.mod and `python/pyproject.toml` at 0.9.0 (the package's
`__version__` is the library's, v.mod's).
[CHANGELOG.md](../CHANGELOG.md)'s 0.9.0 entry, undated: Added (flowsheets
from Python, units written in Python, file format 7, report format 7, the
C API's flowsheets, γ–φ fluids and IF97 water from C and Python, the
goldens held against the command line, the exit script, speed), Changed (ABI 2, the fifteen goldens by name, finite
H, S and V, finite parameters) and Fixed (`Loaded.write()`'s tables, the
infinite H, the TOML hang, the closures' leak). `tools/golden.vsh` wrote
all fifteen goldens again: only `"reflux"` moved, 0.8.0 to 0.9.0 (they
were at report format 7 since step 7).

**The release gate** refuses for the working tree, the branch
(`m10b-python`, not `main`) and the entry's date alone.

### 14. Docs and exit review — done
The README, roadmap (M10b done; I2's flowsheet objects; G7), design.md, the
formats, `capi/reflux.h`, `docs/python.md`, `testdata/README.md`, the V notes,
and the criterion-by-criterion review with the planted mistakes by step.

**Written.** The README (its status, M10b's list, the plans and the guide,
the layout), the roadmap (M10b done, what it went further than, the loop's
ratios; G7 done; I2's flowsheet objects done, wheels later), design.md
(the goldens held to the command line), `testdata/README.md`
(`m10b_bench.json`), `docs/benchmarks.md` (step 12's section), and a V note
(`'''x'''` is `''`, probed). The file and report formats, `capi/reflux.h`
and `docs/python.md` were written with steps 1 to 11; the review below read
each against what was built.

**Bundle D's planted mistakes:** 20, in the command line's makers and
report (`main.v`), the library's (`capi/flowsheet.v`), `results.py`, the
sweep's numbers in `flowsheet.py`, the exit script, `support.built` and
`benchmarks/m10b.v`, each alone in a copy of the tree, a mistake in the
command line or the library built into its own `reflux` or library:
- 16 caught as planted, one of them (the command line without the
  columns' makers) once its text was written again, since it reached past
  `main.v`'s end and planted nothing;
- 3 caught once a test was added:
  - `sweep` writing its numbers to 12 digits, not their repr: every test's
    values were short decimals, so a test now sweeps 230 + 1/3 and
    230.1 + 0.2, each read back to the bit;
  - the exit script without its `[solver]` table: Wegstein is the default,
    so the flowsheet was the same and only its text differed; its test now
    holds every table to `reference.toml`'s, all but the format;
  - its sweep's points moved to 212.5–252.5 K: the tests compared the
    script with itself, and now hold the 17 points the page promises,
    210 to 250 K;
- 1 explained: the bench's guard on the study's points weakened to failed
  points only. Its outputs (two flows and a duty) always have a value, so
  only a failure could reach it, which the guard still catches.

**The bundle's checks.** The full tcc check passed: 459 test files (with the
worktrees inside the tree), fmt, vet, the build and the smoke runs.
`tools/python.vsh test` built the library, the reference and the command
line, and its pytest run passed (214).

## Risks

| Risk | Effect | Fallback |
|---|---|---|
| Callbacks into Python fail on Linux, where the collector stops threads by signals | no Python units there | step 0 shows it in CI first; a thread-confined unit (callbacks only from the calling Python thread, studies over a Python unit on one worker) if V's threads can't call Python there |
| Report JSON too slow for a warm loop | criterion 5 missed | the stream table as arrays straight from the solution, the JSON only when asked |
| A Python unit breaks the solver's assumptions (non-deterministic, discontinuous) | tears that don't converge | its failure reported like any unit's; the docs say what a unit must be |
| Bits differ between the command line and the library | criterion 2 can't hold | one build, as M10a's reference: same compiler, flags and machine |
| ABI 2 breaks callers of ABI 1 | old scripts fail | the package and the library ship together; a mismatch is refused with a message, never misread |

## Not in M10b

- **Kinetics' `check` and `explain` from Python** (D1): text on the command
  line; a JSON form, and its Python, later (M14's service mode wants it too).
- **A unit with its own residuals and Jacobian** (from JAX, say): M13, with
  the equation-oriented solve.
- **Wheels with the library inside, and PyPI** (I2): the package still
  installs from the source tree.
- **Units of measure as Python objects:** strings with units, as the file
  takes, and SI numbers out.
- **A flowsheet's structure changed in place** (a unit added to a loaded
  one): build it again from Python objects; only inputs change in place.

## Exit review

Each criterion against what was built and measured, with the steps that
hold it. Steps 0 to 14 are done. D3 and D7 were amended in bundle B and D8
in step 0, all approved on 2026-12-02; D11 was decided in step 7 (report
format 7). No criterion moved.

1. **ABI 2 is what its header says: met** (steps 6 and 7). `reflux.h`
   declares every function; `test_the_library_exports_exactly_the_header`
   holds the library's symbol table to it on both OSes, and the header's
   types to ctypes' (`UNIT_FN` among them); `reflux_abi_version()` is 2 in
   V and Python, and the package refuses a library of another version,
   saying which it has and which it needs.
2. **A flowsheet from Python is the file's: met** (steps 1, 3 and 10).
   Every golden flowsheet (15), read from its file or built from Python
   objects, loads through the file's own reader; built, it writes format 7
   that reads back to the same text, and its cold solve is `reflux solve
   --json`'s report byte for byte, the command line built by
   `tools/python.vsh` with the library's compiler and flags.
3. **Results are data: met** (step 2). A solution's streams are arrays
   equal to the report's numbers (T, P, F, H, S, V, flows by compound,
   each phase's fraction and composition, NaN where a stream lacks the
   phase); units, specs and a column's profile as the report has them;
   `LoadError` and `SolveError` carry the failure report and its kind,
   unit, line, key, reason, cause and suggestions; `to_dataframe()` needs
   pandas and nothing else does, tested in a process where pandas can't
   import.
4. **Inputs change by key: met** (step 4). `inputs()` lists every number
   the feeds and units read, with its unit; every input of the reference
   flowsheet moved 1% is refused as the file would refuse it (the seven
   fractions, changing nothing) or solved cold to the changed file's
   report, byte for byte; an unknown key is refused with the file's
   reason; a warm solve is a study's next point, to the bit.
5. **Sweeps keep their warm starts: met,** a PFR's loop by
   `solve(report=False)` (steps 5 and 12, D5 as amended). A file's
   study and a sweep defined in the script are `reflux study`'s report byte
   for byte on 1, 2, 4 and 8 workers, each point's status and reason with
   it. A Python loop of `set()` and a warm `solve()` over the reference
   flowsheet's 50 points takes 1.07 times the study run from Python on one
   worker (1.01 with `report=False`), and over a column's 20, 0.96. Over
   the reformer's PFR it took 1.75: its 182 kB report (the profile) made,
   copied and parsed at every point. With `solve(report=False)`, the
   stream table alone, the report's own doubles, it's 1.04. The study from
   Python is itself 1.30 times V's own, V's code being slower inside a
   library in Python (M10a's finding).
6. **Optimisations and fits from Python: met** (steps 5 and 10).
   `series.toml`'s optimum on 1 and 3 workers and `ethylene.toml`'s fit,
   through its text and by `reflux.fit`, are `reflux optimize`'s and
   `reflux fit`'s reports byte for byte.
7. **A unit written in Python converges inside a flowsheet: met** (steps 0,
   7 and 8). A `reflux.Unit` doing the heater's work, by T or by duty,
   inside the reference recycle is the heater's flowsheet bit for bit; one
   finding its T by `scipy.optimize.brentq` on the package's own flash
   converges there; a burner that says it reacts balances on its elements,
   and is refused `unbalanced` otherwise; twelve mistakes and an exception
   are each the unit's failure with its reason or traceback, never a
   crash; a study over one runs on 1 and 4 workers, the heater's bits; the
   command line refuses the file at its `type` line, saying why.
8. **γ–φ fluids, water and three phases from Python: met** (step 6). NRTL,
   UNIQUAC and UNIFAC fluids, IAPWS-95 and IF97 water, and a flash's
   second liquid in its own place, each function the V API's bit for bit
   through the library; M10a's 125 refused points of the natural gas's
   map answered, two liquids at β = 0. Held point by point: NRTL (two
   fluids) and UNIQUAC with a Henry's-law solute; Wilson's and the three
   UNIFACs' fluids are held to the V API's setup, and UNIFAC's is fuzzed
   through every point function.
9. **Nothing panics, and memory is flat: met** (step 9). Seeded fuzzing
   of every flowsheet function and the callback (handles live, freed,
   never made or of the wrong kind; garbage keys, values and buffers; files
   mutated byte by byte; a callback returning garbage), each code one its
   function may return; the library's live bytes level off over 10,000
   loads and solves with a Python unit. It found the TOML parser's hang
   and the infinite H, both fixed.
10. **Threads are safe: met** (steps 8 and 9). 8 threads, in V through the
    C API and in Python, each loading and solving its own flowsheet cold
    and warm three times, Python units and heaters mixed, get the serial
    answers bit for bit; a flowsheet's second caller is `REFLUX_BUSY`.
11. **The exit script: met** (steps 10 and 11).
    `python/examples/reference_flowsheet.py` builds M4's reference
    flowsheet from Python objects, sweeps the cooler's outlet T over 17
    points and plots it; its solve and sweep are `reflux solve`'s and
    `reflux study`'s byte for byte; it runs in CI, and so does every example
    in `docs/python.md`.
12. **Speed is measured: met** (step 12). A cold solve of the reference
    flowsheet 20.3 ms in V, 28.5 ms from Python, 131 ms by the command
    line; the study 1.02 s in V and 1.32 s from Python; the reformer's PFR
    looped from Python with reports and without; a Python unit doing the
    heater's work the heater's bits, 10.2 µs a call inside its
    `calculate`, its cost below what a whole solve resolves; all in
    `docs/benchmarks.md` (run again on 2026-12-08 with the fallback).
13. **CI and the docs: the docs met; CI and the release wait for the
    push, the merge and the tag.** CI passed on bundles B and C (runs
    47039846929 and 47906733774), and on step 0's probe on both OSes
    (46881081087). README, roadmap, design notes, the file and report
    formats, `capi/reflux.h`, `docs/python.md`, `testdata/README.md`, the V
    notes, `benchmarks.md` and 0.9.0's entry are written; the release gate
    refuses for the tree, the branch and the date alone.

**Planted mistakes:** step 0 none (measurements); bundle B 43 (38 caught,
3 after a test was added or tightened, 1 whose code went, 1 explained);
bundle C 70 (56 caught, 13 after a test was added or tightened, 1
explained); bundle D 20 (16 caught, 3 after a test was added, 1
explained); the fallback 22 (21 caught, 1 after a test was added).

**For the owner:**
- **D5 amended in step 12, approved on 2026-12-08:** the fallback the
  owner asked for, `solve(report=False)` and two C functions within ABI 2
  (`reflux_flowsheet_layout`, `reflux_flowsheet_streams`), which brought
  the PFR's loop from 1.75 times its study to 1.04. `solve()` itself is
  unchanged.
- **Warm starts on M4's flowsheets do nothing:** M4's units have no warm
  start, and with Wegstein's method the tears start cold (M8's D6), so on
  the reference flowsheet a warm solve is the cold one to the bit and the
  Python loop's speed is the study's for that reason too. Warm starts
  pay where a spec, direct substitution, a reactor or a column is in the
  flowsheet (step 4: a spec's 27 passes to 1).

**Carried forward:**
- Water–1-butanol's PH flash inside its three-phase band at 1 atm doesn't
  converge (step 6): for M6's flash, a binary's three phases at fixed P
  given β by the energy balance as a pure component's jump is.
- Kinetics' `check` and `explain` from Python, a unit with its own
  Jacobian (M13), wheels and PyPI (I2), units as Python objects, and a
  structure changed in place: "Not in M10b".
- Reports to V: `'''x'''` compiling to `''`, `Mutex.try_lock` on Windows,
  the compiler's stack on a deep `as` cast, and the TOML parser's hang on a
  key with no `=`.
- The release: CI on the push, the PR into `main` when the owner asks,
  then 0.9.0's date and its tag.
