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
and it amends D8, approved on 2026-12-02.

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
| D3 | The Python API | `reflux.read(path)` or `reflux.Flowsheet(components=..., model=...)`, built with `.feed(name, **keys)`, `.add(kind, name, **keys)` and the file's other tables (`.spec`, `.study`, `.optimize`, `.fit`, `.model`, `.reactions`), each keyword the file's own key, each value a number in SI or a string with its unit (`"320 K"`), as the file takes. `.to_toml()` gives the text; `.solve()` loads it the first time. The file's documentation is the API's. | One vocabulary for the file and the script, so `docs/flowsheet-format.md` serves both, and units of measure stay reflux's own (M4, M9). |
| D4 | A loaded flowsheet | A handle (M10a's D4) to a `Loaded` and its last solution. `solve(warm=True)` starts from the last solution where there is one (M8's D6); `warm=False`, or a changed structure, starts cold. A handle is used by one thread at a time, behind its own lock; flowsheets on different threads don't share. | Warm solves are what make a Python loop as fast as a study (criterion 5); a lock per handle makes misuse an error, not a race. |
| D5 | Results | A `Solution` with `streams` (a dict of NumPy arrays by stream: T, P, F, H, S, V, molar flows by compound, each phase's fraction and composition, in the report's order), `units` (each unit's results as the report has them), `report` (the whole report as a dict) and `to_dataframe()`. A failure raises `reflux.SolveError` carrying the failure report. SI throughout. | The report is the one struct every result comes from (M4), so Python gets what the command line writes, arranged for NumPy. |
| D6 | Changing inputs | `inputs()` lists `Loaded.input`'s keys, values and units; `set({key: value})` is `Loaded.with`, one remake for all the keys; `get(key)`. A structural change (a unit added) means building the flowsheet again. | M8's D4 already remakes a unit to the bit; nothing new in V. |
| D7 | Studies, optimisations, fits | `run_study(name)`, `optimize(name)` and `fit(name)` run a file's own; `study(inputs={key: values}, outputs=[expressions], workers=N)` runs one defined in the script, by `study.run`. A study's points come back as arrays with a status per point (M8's D9), not as a report each. | Inside the library, M8's warm starts and workers serve Python as they serve the command line. |
| D8 | Python units | A file's `type = "python"` unit (format 7) names the Python class registered with the flowsheet; the C API's maker for it calls a callback (a C function pointer from `ctypes`) with each inlet's molar flows, T, P, H and phases, and takes each outlet's molar flows and two values of its state (T and P, or H and P), plus a duty and any warnings. reflux flashes the outlets and checks the unit's balances, on its elements if it says it reacts. A Python exception becomes the unit's failure with its traceback; nothing a callback returns can reach a panic. The command line refuses the file, saying a Python unit needs the package. The V side holds the callback in a struct with a method, never a closure (V never frees closures).<br><br>**Amended in step 0,** approved on 2026-12-02. A duty the callback leaves out (NaN) is the one the unit's energy balance closes on, ΣF·H out less ΣF·H in; a duty it gives is checked against that balance, as any unit's. An outlet whose molar flows are an inlet's, bit for bit, is flashed on that inlet's composition, as the built-in units flash theirs; any other on its flows normalised. | The probe: callbacks work on V's threads and re-enter safely. A black box with streams in and out is the roadmap's G7; a unit with its own Jacobian comes with M13's equation-oriented solve.<br><br>The amendment: a unit that sets its outlet by T and P can't know its duty without a flash of its own, which the prototype unit didn't have. Flashed on its flows, a unit doing the cooler's work is 33 numbers of the report off the heater's (3.3e-15 at most); on its inlet's composition, none (step 0). |
| D9 | ABI 2 | Version 2, and the package refuses 1. New: flowsheet handles, studies, optimisations, fits, the Python unit's callback, and γ–φ and water fluids (`reflux_fluid_gamma_phi`, the equations `REFLUX_IAPWS95` and `REFLUX_IF97`). Changed: a flash's phases in three places, liquid (0), vapour (1) and liquid2 (2), and `n_phases` up to 3; `REFLUX_POINT_MORE_PHASES` only for a fourth phase. Every other function keeps its arguments and its numbers. | The one break M6's D14 promised, with everything since that needs one. |
| D10 | References and tests | V tests of the new C functions in process under tcc and gcc, a V function standing in for a Python callback. Python tests in the gcc jobs on both OSes. The command line's answers, built by `tools/python.vsh` with the library's compiler and flags as M10a's V reference is (D12 there), for the bit-for-bit criteria; never committed. | M10a's: bits differ between compilers and OSes' maths libraries. |
| D11 | Formats | File format 7: format 6 and the `python` unit type. Report format 7 if a Python unit's report needs a key the others don't; otherwise report format 6 is unchanged (step 7 decides). Formats 1 to 6 read as before. | A new unit type has been a new format each time (format 2's reactors, 6's columns). |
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

### 1. Flowsheet handles
`reflux_flowsheet_load` (text, with the directory its data paths are
relative to, or a path), `reflux_flowsheet_solve` (cold or warm),
`reflux_flowsheet_report` (the last solution's JSON, or the failure's) and
`reflux_flowsheet_text`. The registry's flowsheets, a lock each (D4).
**Tests:** every golden flowsheet loaded and solved in process, its report
the golden's; every failure kind a report; the handles' misuse refused.

### 2. Results in Python
`reflux.read`, `Flowsheet.solve`, `Solution` (D5), `SolveError`, and
`to_dataframe`. **Tests:** each golden's streams and units read into arrays
equal to its report's numbers; pandas optional.

### 3. Building in Python
`reflux.Flowsheet` and its tables (D3), writing format 7's text. **Tests:**
every golden flowsheet built from Python objects writes text that loads to
the same flowsheet, and its report is the file's; each table and key the
format documents reachable; a bad value refused with the file's reason,
naming the table and key.

### 4. Inputs and warm solves
`reflux_flowsheet_inputs`, `reflux_flowsheet_set`; `inputs()`, `set()`,
`get()`, `solve(warm=...)`. **Tests:** every input key of the reference
flowsheet changed and solved cold equals the changed file loaded afresh;
warm solves within the tolerance of cold; an unknown key refused.

### 5. Studies, optimisations and fits
`reflux_study`, `reflux_optimize`, `reflux_fit` (a file's by name, or a
study defined by its inputs, values and outputs), the points as arrays with
statuses and reasons. **Tests:** M8's studies, optimisations and fits from
Python equal the command line's reports bit for bit; 1 to 8 workers the same
bits; a point that fails, and one with no value, each with its reason.

### 6. ABI 2: γ–φ fluids, water and three phases
`reflux_fluid_gamma_phi` (the liquid model, the vapour, Poynting, Henry's-law
solutes, a file's pairs), IAPWS-95 and IF97 by equation, and the flash's
three places (D9); `reflux_transport` for the second liquid. The package's
`db.fluid('NRTL', ...)`. **Tests:** M6's γ–φ and three-phase states, M5's
water states, bit for bit with the V reference; M6's 125 refused points.

### 7. Python units: the V side
The `python` unit type and its maker over a callback (D8), format 7, the
command line's refusal; the V struct holding the callback. **Tests,** with a
V function as the callback: a heater's work gives the heater's flowsheet bit
for bit in a recycle; a reacting unit checked on its elements; a broken
balance, a NaN, a wrong length and a failure code each refused with its
reason; a study over it on workers.

### 8. Python units: the Python side
`reflux.Unit` (subclass it, write `calculate(inlets) -> outlets`), its
registration with a flowsheet, inlets and outlets as NumPy arrays, the
traceback of an exception. **Tests:** criterion 7 from Python, with NumPy and
SciPy (a unit solving its own equation by `scipy.optimize.brentq`); a Python
unit under 8 Python threads and under a study's workers.

### 9. Threads, memory and fuzzing
M10a's step 6 for every new function: seeded fuzzing (bad text, keys,
values, handles, callbacks), 8 threads with their own flowsheets, and the
heap over 10,000 loads and solves.

### 10. The command line's bits
`tools/python.vsh` builds the command line with the library's compiler and
flags; the Python tests compare every golden's report, M8's studies,
optimisations and fits, and the exit script's numbers bit for bit.

### 11. The exit script and the docs
`python/examples/reference_flowsheet.py`, notebook-style (`# %%` cells): M4's
reference flowsheet built in Python, solved, one input swept, a plot, and the
command line's numbers; `docs/python.md`'s flowsheet chapters, each example
run in CI.

### 12. Speed
`tools/gen_m10b_bench.py`, `testdata/m10b_bench.json`, `benchmarks/m10b.v`
and its part of `docs/benchmarks.md` (criterion 12).

### 13. Release v0.9.0
v.mod and the package at 0.9.0, the CHANGELOG entry undated until the tag,
every golden written again, and the release gate.

### 14. Docs and exit review
The README, roadmap (M10b done; I2's flowsheet objects; G7), design.md, the
formats, `capi/reflux.h`, `docs/python.md`, `testdata/README.md`, the V notes,
and the criterion-by-criterion review with the planted mistakes by step.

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
