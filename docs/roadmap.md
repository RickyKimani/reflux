# reflux roadmap

This is a dependency map, not a schedule: it says what has to exist before
what, and how we'll know each piece is done. There are no dates.

It has three parts:

1. **[Milestones](#milestones):** the critical path, each with exit criteria.
2. **[Tracks](#tracks):** the full scope, grouped by area. Each item is
   tagged with the milestone that first needs it.
3. **Cross-cutting policies:** [headless testing](#testing-headless),
   [C numeric libraries and replacing them](#c-numeric-libraries),
   and [interoperability](#interoperability) (CAPE-OPEN, FMI and the rest).

## Principles

- **Headless core first.** Everything is reachable from the V API, the CLI
  and plain-text files before any UI exists. The UI comes last and only
  calls the public API.
- **Every milestone ends in tests that run in CI.** "Done" means a test
  proves it, not that a demo looked right.
- **Pure V by default, C by choice.** The default build has no C
  dependencies and builds with tcc. C libraries plug in behind compile-time
  flags and are replaced only when a pure-V version passes the same tests
  at acceptable speed.
- **Standards are adapters.** CAPE-OPEN, FMI and Python bindings sit on top
  of the core in their own modules. The core never imports them.
- **Your analysis tools, not ours.** Being able to work on results in
  Python with NumPy, pandas and Jupyter is a first-class requirement, not an
  afterthought. Thermo becomes scriptable right after the first flash
  (M10a), long before any UI.

---

## Where to start

1. **M0 foundations.** Put the repo under git, add CI, and install a real C
   compiler. Everything after this point needs regressions caught
   automatically, and every C library needs gcc or MSVC.
2. **M1 thermo core.** Add second derivatives of F, residual and ideal-gas
   caloric properties, and a small dense LU. Every flash and unit operation
   needs H and S, and Newton flash needs ∂²F/∂nᵢ∂nⱼ.
3. Then follow the critical path **M2 → M3 → M4** to the first flowsheet
   that solves end to end and can be compared with DWSIM 9.
4. As soon as M3 lands, do **M10a** (thermo and flash from Python), in
   parallel with M4. A small spike calling a V shared library from Python
   with a NumPy array is worth doing earlier still, during M1, to flush out
   surprises in V's shared-library support.

---

## Milestones

```mermaid
flowchart LR
  M0[M0 Foundations] --> M1[M1 Thermo core]
  M1 --> M2[M2 Component data]
  M1 --> M3[M3 Flash]
  M2 --> M3
  M3 --> M4[M4 First flowsheet]
  M3 --> M5a[M5a Water and steam]
  M5a --> M5b[M5b Transport of mixtures]
  M6 --> M5b
  M3 --> M6[M6 Activity models, VLLE]
  M4 --> M7[M7 Columns]
  M6 --> M7
  M4 --> M8[M8 Specs, sensitivity, optimisation]
  M2 --> M9[M9 Equations, kinetics, reactors]
  M4 --> M9
  M3 --> M10a[M10a Thermo from Python]
  M4 --> M10b[M10b Flowsheets from Python]
  M10a --> M10b
  M10b --> M11[M11 CAPE-OPEN, FMI]
  M3 --> M12[M12 CPA, PC-SAFT, advanced mixing]
  M7 --> M13[M13 Equation-oriented, dynamics]
  M8 --> M13
  M10b --> M14[M14 UI]
  M14 --> M15[M15 Easier to start with]
```

### M0 — Foundations
**Done.** CI is green on both OSes with both compilers, and a deliberately
failing test turned all four jobs red.

- git repository, GitHub, licence decision (MIT in `v.mod` for now).
- CI on Windows and Linux. Jobs: `v fmt -verify .`, `v vet .`,
  `v -W test .`, each with tcc and with gcc.
- A real C compiler on your machine: MSYS2 UCRT64 gcc (or the MSVC Build
  Tools). This is needed for `-prod` builds and every C library below.
- `testdata/` for fixtures (borrowed from Go's convention) and `tools/` for
  the scripts that generate them.

**Exit:** CI is green on both OSes with both compilers; a deliberately
broken test turns it red.

### M1 — Thermo core
**Done.** The detailed plan and the criterion-by-criterion exit review are
in [m1-plan.md](m1-plan.md). The plan refined the exit criteria below. In
particular, n-butane was checked against CoolProp's reference equation
rather than NIST WebBook spot values: it's the same reference equation
(Bücker & Wagner) without the copying by hand.

- Second derivatives in the `Model` contract: F_TT, F_TV, F_Vnᵢ, F_Tnᵢ,
  F_nᵢnⱼ (Track C1).
- Residual Hʳ, Sʳ, Gʳ, Cpʳ, Cvʳ; speed of sound; Joule–Thomson coefficient.
- Ideal-gas Cp (DIPPR 107 / Aly–Lee and polynomials), so that total H, S
  and Cp are available.
- Pure-V dense LU with partial pivoting (Track B1).
- Cubic family: Twu and Mathias–Copeman α, Péneloux volume translation.

**Exit:** all derivatives pass finite-difference and Maxwell-relation tests;
H and S of n-butane match NIST WebBook spot values within the model's
expected error; ∂ln φᵢ/∂T at constant P equals −H̄ʳᵢ/RT².

### M2 — Component data
**Done.** The detailed plan, including what the ChemSep files contain and
their licence, and the criterion-by-criterion exit review are in
[m2-plan.md](m2-plan.md). The plan went further than the exit below:
- ChemSep's data is cross-checked against CoolProp for 85 fluids;
- every correlation is swept for sanity, into
  [data-quality.md](data-quality.md);
- `db.fluid` builds working fluids from the database, kᵢⱼ and α
  included.

- Component record with identifiers (name, CAS, formula, InChIKey) and
  **provenance on every value** (Track D1).
- ChemSep XML importer that writes reflux's own text data format (D2).
- Temperature-dependent correlations: DIPPR equations, Antoine, Wagner (D3).
  Done except Wagner. ChemSep's eq. 200 looks like a Wagner equation, but
  its form isn't documented in what ChemSep ships, so its 5 records fall
  back to Antoine until it can be confirmed.
- kᵢⱼ banks for PR and SRK, with provenance (D4).

**Exit:** every ChemSep compound loads; PR Psat for a fixed set of 20
compounds is checked against the database's own vapour-pressure
correlations.

### M3 — Flash
**Done.** The detailed plan, with the algorithms, references, decisions and
the criterion-by-criterion exit review, is in [m3-plan.md](m3-plan.md). The
plan went further than the exit below:
- UV flashes too, and pure components and a narrow-boiling mixture in
  every specification;
- a third phase is detected and refused (`more_phases`) rather than
  returned as a two-phase answer. VLLE itself is M6;
- the sweep checks every answer from scratch and proves every refusal,
  into [flash-robustness.md](flash-robustness.md);
- reflux is timed against `thermo` and DWSIM 9, in
  [benchmarks.md](benchmarks.md). That led to a faster volume-solver tier
  on `Model`, and to solvers that take interfaces, since V never frees a
  closure.

- Michelsen tangent-plane stability analysis (E1).
- Two-phase PT flash: Rachford–Rice, successive substitution with
  acceleration, then second-order Newton (E2).
- PH, PS, TV and vapour-fraction flashes; bubble and dew points (E3).
- Pure-V Newton with line search or trust region (B2).

**Exit:** a robustness sweep of 10,000 random (T, P, z) points for PR with
2 to 10 components has zero unexplained failures. Results agree with
`thermo` and DWSIM 9 on a reference set. Fugacities are equal at every
converged split.

### M4 — First flowsheet (vertical slice)
**Done.** The detailed plan, with its decisions and the criterion-by-criterion
exit review, is in [m4-plan.md](m4-plan.md). The plan went further than the
exit below:
- every G1 unit, the compressor, expander and component separator among them,
  each checked against physics that doesn't go through the flash, and each
  against DWSIM 9 alone, from the same inlet;
- the fewest tears found exactly, on the field's classical graphs, and every
  balance checked before a solution is returned, by each unit and the whole;
- units of measure on every number in the file (A2), and the CLI's JSON and
  CSV reports and stream table, with the convergence history (A4, F6);
- five golden flowsheets solved again in every check, and the first release,
  v0.1.0, with a release gate (A8);
- the reference flowsheet timed against DWSIM's, which led to PH flashes 2–4
  times faster.

- Streams, ports, the unit-operation interface and the flowsheet graph (F1).
- TOML flowsheet files with a format version (F2).
- Sequential-modular solver: strongly connected components, tear streams,
  direct substitution, Wegstein and Broyden, with convergence reports at
  each iteration (F3).
- Units: mixer, splitter, valve, heater/cooler, pump, flash drum (G1).
- CLI: `reflux solve plant.toml --json results.json`.

**Exit:** a reference flowsheet with one recycle solves headless in CI and
matches DWSIM 9. Overall mass and energy balances close to solver
tolerance.

### M5 — Water, steam and transport properties
**Split in two** by M5a's plan ([m5-plan.md](m5-plan.md), D1, approved on
2026-11-24), so that water can come now, from `main`, while M6 continues on
its branch.

**M5a is done,** on its branch `m5a-water`, for the release 0.6.0 once it
merges (its D17). Its plan, with its decisions and the criterion-by-
criterion exit review, is in [m5-plan.md](m5-plan.md). Two of its criteria
are amended, approved on 2026-11-27: IF97's cp on the pseudo-critical
ridge above the critical triangle, reported apart (criterion 6), and
`reflux water`'s six pairs (criterion 9). It found DWSIM 9's Steam Tables
package failing silently in IF97's regions 3 and 5 and in its PH flash
above 25 MPa, and the `iapws` package's (P, s) landing off the saturation
line inside the dome.

**M5a — water and steam:**
- IAPWS-95 as a `Model`: it's a Helmholtz equation, so it fits the contract
  directly, with its ideal part as a new ideal-gas Cp form (C6).
- IAPWS-IF97 natively, as steam-table functions, with IAPWS's supplements
  for region 3 (C6). It's a Gibbs energy in (T, P) in three regions, so it
  goes behind the flash only through M6's phase seam: M5b.
- Water's viscosity, thermal conductivity and surface tension, IAPWS's
  correlations (C7, for water).
- IAPWS-95 in a flowsheet file, and `reflux water` on the command line.
- CoolProp is a source of fixtures, generated by the `tools/` scripts, not
  an oracle behind a flag: tests never call Python or a C library for their
  references.

**Exit:** IAPWS-95 and IF97 pass every verification table published with
them; IF97 agrees with IAPWS-95 within its stated uncertainty; water's
transport properties pass their releases' tables; a Rankine cycle on
IAPWS-95 solves and matches DWSIM 9.

**M5b — transport of mixtures** (after M5a; IF97 behind the flash after M6):
- Viscosity, thermal conductivity and surface tension of mixtures, from
  ChemSep's correlations with mixing rules and pressure corrections, in the
  stream reports (C7). M9 brings a gas's viscosity at low pressure, for
  Ergun's pressure drop.
- IF97 as a phase model behind the flash, on M6's seam.

**Exit:** the transport properties pass reference checks.

**M5b is done,** on its branch `claude/dazzling-lehmann-3ad069`, for the
release 0.7.0 once it merges (its D21). Its plan, with its decisions and
the criterion-by-criterion exit review, is in [m5b-plan.md](m5b-plan.md).
Each method was chosen by measurement against mixtures from NIST's
ThermoML archive (27 sets, each method's deviations recorded with its
alternatives'): Wilke and Mason–Saxena for a gas, Lucas's factor and
Stiel–Thodos' residual at pressure, Grunberg–Nissan's rule with Lucas's
factor, Li's with Missenard's, and Winterfeld–Scriven–Davis' for a liquid.
A stream of IAPWS-95 or IF97 water reports IAPWS's own transport, and IF97
goes behind the flash with region 4 as its saturation, through an optional
interface. Criterion 7 and D14 are amended, approved on 2026-11-28: one h
has two T where IF97's regions meet, and IF97's ideal gas is a
polynomial, no new Cp form. It found DWSIM 9's transport order-dependent
in a liquid's surface tension, a supercritical compound's viscosity taken
with its Henry's constant in water, and a second liquid given the first's
viscosity and conductivity.
Its exit criteria are checked against `chemicals`, `thermo`, mpmath, the
archive's data and DWSIM 9 by state, every difference explained.

### M6 — Activity models and liquid–liquid equilibrium
**Done.** The detailed plan, with its decisions and the criterion-by-criterion
exit review, is in [m6-plan.md](m6-plan.md), and its step 0's spike of
DWSIM's activity packages in [spike-dwsim-activity.md](spike-dwsim-activity.md).
It stayed one milestone (its D1), with four additions to the list below,
each what makes the rest usable in a flowsheet: Henry's law, a γ–φ liquid's
calorics from its own fugacities, a decanter, and NRTL and UNIQUAC
parameters fitted to data, H4's other half.

- Wilson, NRTL, UNIQUAC, UNIFAC (original, and the published Dortmund
  parameters); γ–φ with Poynting correction (C5).
- Three-phase VLLE flash with stability (E4).

**Exit:** Gibbs–Duhem consistency tests pass; the binaries reproduce
published VLE and LLE data sets.

The plan went further than the exit:
- the flash behind one seam, a phase at (T, P, n), which a cubic gives by
  its volume roots and a γ–φ fluid by its liquid and vapour, every cubic
  answer keeping its bits;
- UNIFAC's LLE table as well as the original and Dortmund's, ChemSep's
  tables repaired and corrected against DDBST's, every change reported;
- three phases for any model, Peng–Robinson's water and hydrocarbon too,
  and phases labelled by the phase identification parameter;
- an activity model's pairs typed in the file as expressions with units;
- the published data from NIST's ThermoML archive, each VLE set given the
  point test first;
- DWSIM's activity packages compared by state, every difference explained
  from its own code.

### M7 — Columns
- Shortcut column (Fenske–Underwood–Gilliland).
- Rigorous equilibrium-stage column, inside-out first, then
  Naphtali–Sandholm Newton; absorbers and strippers (G4).
- Sparse linear algebra once columns get large (B3).

**Exit:** textbook column examples are reproduced, and results match DWSIM 9
on a reference column. Robustness is reported across a set of specs.

**M7 is done,** on its branch `m7-columns`, for the release 0.8.0 once it
merges (its D22). Its plan, with its decisions and the criterion-by-criterion
exit review, is in [m7-plan.md](m7-plan.md). The column is solved stage by
stage on any phase model by Russell's inside-out method, then Naphtali and
Sandholm's Newton on the exact Jacobian, block tridiagonal and bordered by
the duties and ratios; its specs are equations over its names; where both
fail from D8's start it continues in the stages, then tries a second start.
Every answer is checked from scratch. It went further than the list above:
- a heat exchanger (G2, its D17) and models per unit (its D16), for
  flowsheets such as a PR reactor feeding an NRTL column;
- 1,200 seeded columns against ChemSep LITE's outcomes on the same cases,
  and ChemSep on reflux's models and 26 of its own examples, state by
  state;
- sparse linear algebra (B3) moved to M13 (its D6): a column's Jacobian is
  block tridiagonal, which block Thomas solves exactly.
Criteria 4, 5 and 7 are amended, approved on 2026-12-01: ChemSep's
examples compared on K values alone and with matched data; Seader's 10.4
and 10.8 wait for pseudo-components (D6); and the sweep's 48 unexplained
failures held as a number that can't grow, since its two spec pairs are
feasible by construction in their flows only. It found ChemSep's two gas
constants, its split feeds, and DWSIM 9's sensitivity form unable to vary a
column's spec and its column hanging in a loop of solves.

### M8 — Specifications, sensitivity analysis and optimisation
**Done.** The detailed plan, with its decisions and the criterion-by-criterion
exit review, is in [m8-plan.md](m8-plan.md), and its step 0's spike of
DWSIM's study, Adjust, optimiser and regression in
[spike-dwsim-study.md](spike-dwsim-study.md). It stayed one milestone (its
D1), with three amendments to the list below:
- the optimiser is reflux's own, an SQP written in V for the small, dense
  problems a flowsheet gives, so there's no NLopt; IPOPT, for large sparse
  ones, moves to M13 (B6);
- sensitivities are by differences of tight solves, each with an estimate of
  its error; exact ones, from the converged Jacobian, need every unit's
  Jacobian and move to M13 (H1);
- data reconciliation moves to M13, since it needs measured data against the
  whole flowsheet's equations (H4).

The plan went further than the exit below:
- specs, studies, optimisations and fits in the file, every name a stream's
  or unit's variable with its dimension, and any number a feed or unit is
  given variable by its key;
- each point of a study solved, failed with its reason, or with an output
  that has no value saying why, never −∞ (Tutorial 2), and the same bits on
  any number of workers;
- the optimiser held to Hock and Schittkowski's problems and to closed-form
  optima, and every optimum's first-order conditions checked;
- rate constants and kᵢⱼ fitted to data with intervals, matching SciPy's
  fits and covering the truth as often as they claim;
- the spec, an optimisation and the series reactions against DWSIM's own
  forms, every difference explained;
- the published reforming model 29 times faster (13.4 ms a solve) with
  every answer's bits kept, and the fourth release, v0.4.0.

The owner's 50-point study takes 0.70 s on 2 workers, where DWSIM's own
sensitivity analysis takes 904 s on the same machine
([benchmarks.md](benchmarks.md)).

- Design specs ("vary reflux ratio until purity is 99.5%"), converged
  together with the tear streams (F4).
- Warm starts and state caching (F5).
- What a reactor recomputes though its T hasn't moved, found in M9 step 11
  (`docs/m9-plan.md`): each reaction's K(T) from the Gibbs energies, by
  quadrature at every rate evaluation, 93% of the published reforming
  model's solve; and each compound's gas viscosity in Ergun's drop, about a
  quarter of a solve. Kept at the last T, the published model would run at
  about the 28 ms of the case on typed K.
- Sensitivity sweeps with warm starts along the sweep, parallel cases via
  `spawn`, and local sensitivities, by differences with an error estimate
  (H1; exact ones from the converged Jacobian moved to M13).
- Optimisation: an SQP in V for small problems (B6, H3; IPOPT for large ones
  moved to M13).

**Exit:** the same sensitivity analysis runs faster than DWSIM 9 on the same
machine, measured with `-prod` builds.

**A reference case,** once M9's PFR exists: the owner's methane steam
reforming exercise, one isothermal packed-bed PFR with three LHHW reactions
and five components, on Peng–Robinson, with no recycle. DWSIM 9's sensitivity
study of 50 feed temperatures took 30 minutes in the app, about 36 s a point.
One solve takes 15 to 18 s headless (measured 2026-11-02). With no recycle, all
of that is in one reactor. M9 step 11 timed both in one session, taking
turns: DWSIM 10.7 s a solve and 11.7 minutes for the study, reflux 28 ms and
2.1 s at rtol 1e-8 ([benchmarks.md](benchmarks.md)). The study is 50 cold
solves there; M8's warm starts and parallel cases come on top.

**A second case, for correctness rather than speed:** the owner's methanol
conversion reactor, Tutorial 2, recorded in M9's step 10. DWSIM's temperature
and pressure sweeps both plotted −∞ at every point, with no message, because
the quantity swept was methanol's conversion: (in − out)/in for a product the
feed doesn't have. A sweep should refuse a quantity with no value at a point,
and say why, rather than plot it.

### M9 — Equations, kinetics and reactors
**Done.** The detailed plan, with its decisions and the criterion-by-criterion
exit review, is in [m9-plan.md](m9-plan.md), and its step 0's spike of
DWSIM's PFR in [spike-dwsim-pfr.md](spike-dwsim-pfr.md). Heat exchangers,
here at first, moved to a milestone after M9 (its D14): nothing in M9's exit
needs them, and a cooled PFR wants a coolant stream, which belongs with them.
A gas's viscosity at low pressure came the other way, from M5, since Ergun's
pressure drop needs it (D10, as step 0 amended it). The plan went further
than the exit below:
- every equation a user gives is an expression in one language, with named
  definitions, built-in constants at the SI's exact values, compound units
  and readings on a unit's scale, `(T in degC)`, held against SymPy, and
  compiled onto a tape that gives every derivative exactly;
- Xu and Froment's reforming kinetics as well as Vanden Bussche and
  Froment's, both against mpmath from the papers' own formulas, and the
  owner's DWSIM case checked: its typed 8.314s, its cut denominators and its
  overall K, a factor of 0.20 off;
- the equilibrium over chosen reactions as well as Gibbs minimisation, and a
  check of where each reversible rate stops against it;
- each reactor against DWSIM 9 alone, every difference taken apart, and the
  owner's PFR within 2.3e-10 of the exact answer of DWSIM's equations;
- a correctness case, the owner's Tutorial 2, whose conversion reactor now
  takes its correlation as printed and warns past equilibrium;
- the owner's case timed against DWSIM's: 28 ms a solve against 10.7 s;
- a hot gas labelled liquid by M3's flash, found and fixed, and the third
  release, v0.3.0.

- **Equations as data** (A9). DWSIM takes every equation as a string it
  evaluates: a rate, an equilibrium constant, a specification. reflux parses
  each into a structure, binds its names to the model, checks its units,
  renders it back and differentiates it exactly. Kinetics is its first user.
- **Kinetics as structured data** (Track L, design in
  [kinetics.md](kinetics.md)). This responds to DWSIM's text-box LHHW input.
  Rate laws are power law, LHHW, Eley–Rideal or a parsed expression.
  Adsorption terms are defined once per catalyst site and shared by every
  reaction on it. Reversibility comes from ΔG°f by default.
- `reflux kinetics check` and `explain`: render each rate back as a
  formula; check element balance, units and consistency with equilibrium;
  print a factor table at any state. The kinetics core needs only M2, so it
  can be built before the reactors.
- Conversion and yield reactors; Gibbs-minimisation equilibrium reactor (E6);
  CSTR; PFR and packed bed (which need an ODE integrator, B5).

**Exit:** the Vanden Bussche–Froment methanol kinetics loads from TOML,
renders back as the published equations, passes every check, and
reproduces published rate values. A packed-bed PFR with that kinetics
closes its element balances and approaches equilibrium. Textbook reactor
cases are reproduced.

### M10 — Python and the C ABI

This responds directly to DWSIM's scripting: you should be able to use
NumPy, pandas and Jupyter on reflux results the way you use them on
anything else.

**M10a — thermo and flash from Python (after M3)**

**Done.** The detailed plan, with its decisions and the criterion-by-criterion
exit review, is in [m10a-plan.md](m10a-plan.md), and the guide is
[python.md](python.md). The plan went further than the exit below:
- properties, vapour pressures and the stability test as well as every
  flash, each point with its own status and its reason in words;
- exactly the header's functions exported, its types held by a test on both
  OSes, seeded fuzzing of every function, 8 threads giving the serial answers
  bit for bit, and memory flat over 100,000 calls;
- a data root (D9), so that a build away from its source tree still finds its
  kᵢⱼ, which fixed the CLI too;
- the cost of a call from Python measured, and a guide whose every example
  runs in CI;
- a PT-flash bug the exit script found, fixed, and the second release,
  v0.2.0.

- A C API built with `v -shared`. Its functions are exported with V's
  `@[export: 'reflux_…']` attribute and take plain pointer-and-length `f64`
  arrays, so NumPy arrays pass in and out **without copying** (I1).
- **Vectorised calls:** one call flashes a whole array of (T, P, z) states,
  so a 10,000-point study doesn't cost 10,000 Python→C round trips. Each
  point gets its own status code, so a failure at one point doesn't throw
  away the other 9,999.
- A `reflux` Python package over the C API using `ctypes`, so there's no
  compile step for users. Wheels that bundle the shared library come later
  (I2).
- **Retired in M1 by a spike** ([spike-python-ffi.md](spike-python-ffi.md)):
  V's runtime starts and collects correctly inside Python. The spike also
  set the design rules:
  - explicit integer widths at the boundary (V's `int` is 64-bit);
  - gcc or clang only (tcc can't build loadable shared libraries on Windows
    or Linux), with `-static-libgcc` on Windows;
  - handles pinned in a V-side registry (the GC frees anything only Python
    holds);
  - the calling thread registered with the GC at every entry point (Python
    threads abort a Linux collection otherwise);
  - no panics reachable from the API.
- Concurrent calls from several Python threads, since `ctypes` releases the
  GIL: tested in M10a, safe and bit for bit, though they don't scale far.

**Exit:** a script computes a T–x–y diagram and a phase-fraction map into
NumPy arrays and plots them with matplotlib, and that script runs in CI.
Results match the V API bit for bit.

**M10b — flowsheets from Python (after M4)**
- Build, modify and solve flowsheets as Python objects. Stream tables come
  back as dicts of NumPy arrays, ready for `pandas.DataFrame`.
- Sensitivity sweeps driven from Python keep warm starts on the reflux
  side, so a Python loop isn't slower than a built-in case study.
- Unit operations written in Python (G7), the counterpart of DWSIM's
  Python Script block. They run on CPython, so NumPy and SciPy work.

**Exit:** a notebook-style script builds the M4 reference flowsheet in
Python, sweeps one parameter, and gets the same numbers as the CLI. A unit
written in Python converges inside a flowsheet.

**M10b is done,** on its branch `m10b-python`, for the release 0.9.0 once
it merges (its D12). Its plan, with its decisions and the
criterion-by-criterion exit review, is in [m10b-plan.md](m10b-plan.md), and
the guide is [python.md](python.md)'s chapter on flowsheets. A flowsheet
crosses the C API as its file's text (its D2), read by the file's own
reader with the command line's unit types, and comes back as the command
line's report, so every unit, key and check the file has, Python has. It
went further than the list above:
- studies, optimisations and fits from Python, a file's own or a sweep
  defined in the script, on the command line's workers;
- ABI 2: γ–φ fluids, IAPWS-95 and IF97 water, and a flash's second liquid
  in its own place, so M10a's 125 refused points of its natural gas's map
  are answered;
- every golden flowsheet, read from its file or built in Python, held
  against the command line's report byte for byte, and its failures too;
- seeded fuzzing of every flowsheet function and the callback, 8 threads on
  their own flowsheets, and the heap flat over 10,000 loads and solves,
  which found a closure leak in the tear search, a TOML key that hung V's
  parser, and a feed with an infinite H passing the balances.
A Python loop of warm solves over M4's reference flowsheet takes 1.07 times
the built-in study, against criterion 5's 1.2 ([benchmarks.md](benchmarks.md));
over a PFR, whose report carries its profile, 1.04 with `solve(report=False)`,
the stream table without the report, and 1.75 with it.

### M11 — CAPE-OPEN and FMI
- reflux as a CAPE-OPEN 1.1 property package, tested inside COCO and
  DWSIM (I3).
- FMI 3.0 co-simulation export of a flowsheet or unit operation (I4).

**Exit:** COCO and DWSIM each run a flowsheet that uses reflux's thermo; an
exported FMU passes an FMU validator (for example FMPy's) and runs in a
third-party FMI host.

### M12 — Advanced thermodynamics
- CPA (the proof that the `Model` contract is general), PC-SAFT, and CPC or
  PRBS if needed (C4).
- Huron–Vidal, MHV2, PSRK and Wong–Sandler mixing rules (C3).
- Lee–Kesler–Plöcker (C10), added on 2026-11-18. Aspen Plus, HYSYS and
  DWSIM 9 all offer it, for light hydrocarbons, gas processing and
  hydrocarbon enthalpies. It's a BWR-type equation in reduced variables,
  between a simple fluid and n-octane as its reference fluid. Its residual
  Helmholtz energy has a closed form, so it fits the `Model` contract,
  roots and all, through M1's volume solver for models that aren't cubic.
  Plöcker's mixing rules take a binary parameter for each pair's Tc.
- Phase envelopes and critical points (E5).

**Exit:** CPA reproduces published water–alcohol–hydrocarbon results;
Lee–Kesler–Plöcker reproduces Lee and Kesler's published tables of Z and
the departure functions; phase envelopes trace through the critical point.

**M12 is done,** merged in PR #16 and released as 0.10.0 (its D18). Its
plan, with its decisions and the criterion-by-criterion exit review, is in [m12-plan.md](m12-plan.md). Two
of the entry above changed in planning: Lee–Kesler–Plöcker is Lee and
Kesler's (T, P) form, a phase model rather than an F(T, V, n) (its D5: the
Helmholtz form teqp and TREND use is another model); and CPC and PRBS
weren't needed, CPA and PC-SAFT covering associating fluids (its D1). Its
envelopes, critical points and binary diagrams (E5) are traced by
arc-length continuation (B7), and M10b's carried flash, water–1-butanol's
PH flash at 1 atm, converges.

### M13 — Equation-oriented solving and dynamics
- Every unit operation exposes residuals and Jacobian contributions (J1).
  This is why G1 units should be designed with residuals in mind from the
  start.
- Equation-oriented Newton with a sparse LU (KLU), initialised from a
  sequential-modular solution (J2).
- Dynamics: holdups, DAEs, IDA, PID controllers (J3); FMI model-exchange
  export (J4).
- From M8 (its D1): exact sensitivities from the converged Jacobian (H1),
  the infeasible path for an optimisation, IPOPT for large sparse problems
  (B6), and data reconciliation (H4).

**Exit:** equation-oriented and sequential-modular solutions agree on every
golden flowsheet; a dynamic flash drum step test matches a reference.

**M13 is done,** released as 0.13.0. Its plan, with its decisions and the criterion-by-criterion
exit review, is in [m13-plan.md](m13-plan.md). Some of the entry above changed
in planning. "All at once" is Newton's method on a block's tears and
specifications, with every unit's exact derivatives carried through in the order
they're calculated (its D2). A unit so gives its derivatives, not residuals, and
the systems are small and dense, so neither KLU nor IPOPT is needed (its D3 and
D4). An infeasible path was tried, and gained too little to build (its D12).
Runs through time are integrated by reflux's own RODAS4, each vessel's amounts
and energy the unknowns and its equilibrium solved at every instant (its D17),
so no DAE and no IDA. FMI model exchange waits for M11's FMI, and columns
through time weren't in it (its D19).

### M14 — UI
- A headless service (JSON over stdio or HTTP via `veb`) as the only thing
  the UI talks to (I6).
- Flowsheet editor, stream tables, plots (T–x–y, phase envelopes).

**Exit:** everything the UI can do can also be done from a script.

**M14 is done,** merged in PR #17 and released as 0.11.0 (its D21). Its
plan, with its decisions and the criterion-by-criterion exit review, is in [m14-plan.md](m14-plan.md). Some
of the entry above changed in planning: the service is `reflux serve`,
JSON-RPC over stdio with the Language Server Protocol's editor methods,
not HTTP (its D3 and D4); the window is Tauri 2's, with vulpi to follow
once it's mature and V is upgraded (its D2); the text is the model, every
change in the window an edit of the file's text that keeps every other
byte (its D5), and the diagram's layout is in the file, format 9's
`[diagram]` (its D6). Beside the editor, stream tables and plots it has
the basis editors (components, models, reactions, units of measure; its
D17) and installers for Windows and Linux (its D16). Its exit, everything
from a script, is its criterion 2: `ui/parity.json`, each action's twin
on the command line held byte for byte.

### M15 — Easier to start with, and to get
- V moved to a newer release, and CI's jobs under 45 minutes.
- Forms for specifications, studies and optimisations.
- A start page: recent flowsheets drawn, and worked examples.
- Themes.
- The command line and the Python package as downloads.

**Exit:** someone who has never seen a flowsheet file can set up and run a
study, and `pip install` and the command line's download work on a machine
with no compiler.

**M15 is done,** released as 0.12.0. Its plan, with its decisions and the
exit review, is in [m15-plan.md](m15-plan.md).

---

## Tracks

### A — Foundations and tooling (cross-cutting)
| Item | Needed by |
|---|---|
| A1 Repo, CI matrix (Windows/Linux × tcc/gcc), fmt and vet gates | M0 |
| A2 Units at the boundary: parse `25 degC`, `1 atm`, `kmol/h`; SI inside | M4 |
| A3 Structured diagnostics: every solver returns *why* it stopped | M3 |
| A4 Iteration tracing (opt-in) for convergence debugging | M4 (moved from M3, which didn't need it: its flashes report every failure with a reason and the iterations taken) |
| A5 Benchmark harness (`benchmarks` module) with tracked results | M3 |
| A6 Flowsheet and data file formats, versioned, with migrations | M4 |
| A7 Docs: `v doc`; every example compiled and run in CI | M0 |
| A8 Releases: semver, changelog, golden suite gates every release | M4 |
| A9 Equations as data: wherever reflux needs an equation (a rate law, an equilibrium constant, an adsorption term, a pressure drop, a design specification, an objective), it's parsed, never evaluated as text, its names bound to the model, its units checked, rendered back as a formula and differentiated exactly | M9, for kinetics first (done, with a reactor's conversion); then M8's specifications, objectives and constraints (done, with a study's outputs), and every later equation |

### B — Numerics
| Item | Pure V | C backend | Needed by |
|---|---|---|---|
| B1 Dense linear solve | LU with partial pivoting | LAPACK (OpenBLAS), or `vsl` with `-d vsl_lapack_lapacke` | M1 |
| B2 Nonlinear systems | Newton + line search / dogleg trust region; Brent in 1-D | KINSOL (SUNDIALS) for large systems | M3 |
| B3 Sparse matrices | CSR/CSC, finite-difference Jacobians with column colouring | KLU (+ AMD/COLAMD, BTF) | with pumparounds and side strippers (moved from M7 by its D6, and from M13 by its D4: no matrix so far is sparse and large) |
| B4 Graphs | Tarjan SCC, tear selection, block-triangular ordering | none needed | M4 |
| B5 ODE | Dormand and Prince's 5(4), and RODAS4 for stiff problems: PFRs and runs through time | none needed so far | M9, M13 (done) |
| B6 Optimisation | SQP (Han and Powell) on a dual active-set QP (Goldfarb and Idnani) for small dense problems; Levenberg–Marquardt for least squares | IPOPT (large NLP) | M8 (done, in V); IPOPT if a problem has hundreds of free variables (M13's D3) |
| B7 Continuation / homotopy | arc-length continuation | none needed | M12 (done) |

### C — Thermodynamics and properties
- C1 `Model` contract: second derivatives; caloric properties; ideal-gas
  part. **M1**
- C2 Cubic family: Twu, Mathias–Copeman, Boston–Mathias extrapolation above
  Tc, Péneloux, PR78. **M1**
- C3 Mixing rules: vdW1 (done) → Huron–Vidal, MHV1/2, PSRK, Wong–Sandler. **M12** (done)
- C4 Association and SAFT: CPA, PC-SAFT, CPC, PRBS. **M12** (done: CPA and
  PC-SAFT; CPC and PRBS not needed)
- C5 Activity models: Wilson, NRTL, UNIQUAC, UNIFAC; γ–φ. **M6** (done,
  with Henry's law and UNIFAC's LLE table)
- C6 Reference equations: IAPWS-95 as a `Model` and IAPWS-IF97 natively
  **M5a** (done), IF97 behind the flash **M5b** (done); GERG-2008 through
  CoolProp first, natively later.
- C7 Transport: viscosity, thermal conductivity, diffusivity, surface tension.
  Water's by IAPWS **M5a** (done), mixtures' **M5b** (done), a gas's
  viscosity at low pressure, which Ergun's pressure drop needs, **M9**
  (done). Diffusivity waits for a rate-based column or a mass-transfer unit
  (M5b's D1).
- C8 Electrolytes (eNRTL, e-CPA). **after M12**
- C9 Property packages: phase models + transport + data, chosen per
  flowsheet. This is what CAPE-OPEN exposes. **M4** for the phase model and
  data (a flowsheet file names its model, compounds and kᵢⱼ), M5b for
  transport, and M11 for a package CAPE-OPEN can see.
- C10 Corresponding states: Lee–Kesler–Plöcker, as a `PhaseModel` (Lee
  and Kesler's (T, P) form, M12's D5). **M12** (done)

### D — Component data
- D1 Component records with identifiers and per-value provenance. **M2**
- D2 ChemSep XML importer (`encoding.xml`) → reflux text format. **M2**
- D3 DIPPR, Antoine and Wagner correlations. **M2**
- D4 Interaction-parameter banks (kᵢⱼ, NRTL, UNIQUAC) with provenance. **M2, M6** (done: ChemSep's
  NRTL, UNIQUAC, Wilson and Henry's-law banks, each pair's source reported)
- D5 UNIFAC group tables; Joback / Constantinou–Gani estimation. **M6** (the tables done;
  group-contribution estimation of pure properties later)
- D6 Pseudo-components for petroleum fractions. **M16** (done: cuts from a boiling point and a
  density, or from a distillation curve, with Seader's absorber examples 10.4 and 10.8 on one)
- D7 Cross-check fixtures from `thermo`, CoolProp and NIST, generated by
  `tools/` and stored in `testdata/`. **M1 onwards**

### E — Phase equilibrium
- E1 Stability analysis (tangent-plane distance). **M3**
- E2 PT flash: Rachford–Rice, accelerated successive substitution, Newton. **M3**
- E3 PH, PS, TV, UV and vapour-fraction flashes; bubble and dew points. **M3**
- E4 Three-phase and multiphase flash; free-water handling. **M6** (done:
  up to three phases for any model; free water as a phase like any other)
- E5 Phase envelopes, critical points, azeotrope search. **M12** (done)
- E6 Chemical equilibrium by Gibbs minimisation. **M9** (done)

### F — Flowsheet core
- F1 Streams, ports, unit-operation interface, flowsheet graph. **M4**
- F2 TOML flowsheet format, versioned; CLI. **M4**
- F3 Sequential-modular solver: SCC, tears, Wegstein/Broyden, diagnostics. **M4**
- F4 Design specs converged together with the tears. **M8** (done)
- F5 Warm starts and state caching. **M8** (done: a unit's last answer and
  the specs' values; a tear's only where it takes fewer passes)
- F6 Reports: JSON, CSV, stream tables, convergence history. **M4**

### G — Unit operations
- G1 Mixer, splitter, valve, heater/cooler, pump, compressor/expander,
  flash drum, component separator. **M4**
- G2 Heat exchangers: two-stream, by duty, outlet T, UA or approach. **M7**
  (moved out of M9 by its D14; done in M7, its D17)
- G3 Reactors: conversion, yield, Gibbs, CSTR, PFR, packed bed (using Track L
  kinetics). **M9** (done, with the equilibrium over chosen reactions, and
  the yield reactor since M16)
- G4 Columns: shortcut, inside-out, Naphtali–Sandholm; absorbers and
  strippers; three-phase and rate-based later. **M7** (done)
- G5 Extractors and other separators. **M16** (done: a counter-current liquid–liquid
  extractor of equilibrium stages; a rate-based one later)
- G6 User unit operations through the V interface, CAPE-OPEN or FMI. **M11**
- G7 Python unit operations: a unit written in Python, with NumPy, SciPy
  and your own packages, that the solver calls back through the C API.
  - The callback goes through `ctypes`, under the M10a spike's rules
    (threads registered with the GC, no panics across the boundary).
  - It starts as a black box, inlet streams in and outlet streams out,
    with reflux taking finite-difference Jacobians. A unit may give its
    own derivatives, from JAX for example, since M13 (its D15).
  - It's meant for a few custom units, since each evaluation is a Python
    call. **M10b** (done: a `reflux.Unit` subclass, a file's `type = "python"`
    unit, its balances checked as any unit's)

### H — Analysis
- H1 Sensitivity analysis: warm starts, parallel cases, derivatives by
  differences with an error estimate. **M8** (done). Exact sensitivities
  from the converged Jacobian, which needs each unit's (J1). **M13** (done)
- H2 Case studies and scenario files. **M8** (done, as studies)
- H3 Optimisation over flowsheet variables. **M8** (done)
- H4 Parameter estimation (fit kᵢⱼ or NRTL to VLE data; fit LHHW constants
  to lab rate data, with confidence intervals). **M8** (done, on M9's
  kinetics), and NRTL and UNIQUAC to VLE data **M6** (done). Data
  reconciliation, against the whole flowsheet's equations. **M13** (done)
- H5 Monte Carlo uncertainty propagation. **after M8**

### I — Interoperability
- I1 C ABI shared library: zero-copy arrays, vectorised calls. **M10a** (done)
- I2 Python package (`ctypes` first, wheels later); flowsheet objects. **M10a** (the
  `ctypes` package, done), **M10b** (flowsheet objects, done), **M15** (wheels, done)
- I3 CAPE-OPEN 1.1 property package; then unit operations; then reflux
  as a host for other vendors' CAPE-OPEN components. **M11**
- I4 FMI 3.0 export (co-simulation first, model exchange after M13). **M11**
- I5 Data exchange: ThermoML import; AMPL `.nl` export of
  equation-oriented models; CSV stream tables. **M8 onwards**
- I6 Service mode (JSON over stdio or HTTP). **M14** (done: JSON-RPC over
  stdio, `reflux serve`)
- I7 OPC UA for plant connectivity and digital twins. **later**

### J — Equation-oriented solving and dynamics
- J1 Exact derivatives of every unit operation, in place of a residual form
  (M13's D2; "The units' derivatives" in [design.md](design.md)). **M13** (done)
- J2 Newton on a whole flowsheet's recycles and specifications. **M13** (done)
- J3 Dynamics: vessels, valves and controllers through time. **M13** (done), and
  columns **later**
- J4 FMI model-exchange export. **after M11**

### K — UI
- K1 Service API (I6), K2 flowsheet editor, K3 plots. **M14** (done)

### L — Reaction kinetics
- L1 Rate-law building blocks: Arrhenius (centred on T_ref) and van 't Hoff
  temperature functions, monomials, catalyst sites with shared adsorption
  terms. **M9** (done)
- L2 Rate laws: power law, LHHW, Eley–Rideal; activity basis per reaction
  (partial pressure, fugacity, concentration). **M9** (done)
- L3 TOML input with equation parsing and element-balance checks. **M9** (done)
- L4 `reflux kinetics check` / `explain`: rendering (Unicode, LaTeX), units,
  physical-sanity warnings, factor tables. **M9** (done)
- L5 Thermodynamic reversibility from ΔG°f; equilibrium consistency check. **M9** (done)
- L6 Analytic ∂r/∂aⱼ and ∂r/∂T, checked against finite differences. **M9** (done)
- L7 Free-form expression rate laws (parsed, unit-checked, differentiated): A9's
  expressions, so **M9** (done)

---

## Testing headless

Every layer is tested from the command line, and none of it needs a GUI.
Running `v run tools/check.vsh` locally runs exactly what CI runs.

| Layer | What it proves | How |
|---|---|---|
| Unit tests | each function does what it says | `v -W test .`, per module |
| Identities | the thermodynamics is self-consistent | finite-difference derivatives, Euler homogeneity, Maxwell relations, Gibbs–Duhem, Σnᵢ ln φᵢ = Gʳ/RT |
| Flash invariants | a converged flash is really an equilibrium | equal fugacities, TPD ≥ 0 for the stable phase set, mass balance, Σx = Σy = 1 |
| Reference values | numbers match the outside world | textbook examples, NIST, published data, `thermo` and CoolProp fixtures in `testdata/` with their provenance |
| Robustness sweeps | solvers converge across the whole space, not only at test points | thousands of random states per model; failure rate and iteration counts tracked over time |
| Backend differential tests | C and pure-V backends agree | the same test suite run with and without each `-d reflux_<lib>` flag |
| Golden flowsheets | whole-plant results don't drift between versions | TOML flowsheets with expected JSON results and tolerances; compared with DWSIM 9 where DWSIM is right |
| Balance closure | no unit leaks mass or energy | every flowsheet test checks overall component, element and energy balances |
| Benchmarks | speed claims are real | `-prod` builds with gcc or clang only; results kept so regressions show |
| Docs examples | the docs aren't stale | every example in `docs/` is a file that CI compiles and runs |
| Python API | the bindings give the same answers as V | from M10a: a CI job builds the shared library and runs the Python scripts with NumPy against the same fixtures |
| Fuzzing | parsers don't crash on bad input | random and mutated TOML and XML inputs |

The fixture workflow keeps the V tests pure V. Python appears only in
fixture generation and, from M10a, in the separate Python API job:

```
tools/gen_fixtures.py   (run by hand, uses thermo / CoolProp)
      ↓ writes
testdata/*.json         (checked in, with source and version of every value)
      ↓ read by
*_test.v                (pure V, runs everywhere)
```

CI runs two kinds of jobs. The **pure** job uses tcc with no C libraries and
must always pass. The **backends** job uses gcc with MSYS2 or apt packages
and runs the same tests with each backend flag.

---

## C numeric libraries

### How a backend plugs in

Each numerical service is a small V interface in `numeric/`, with a pure-V
implementation that is always present. A C implementation is compiled in
only when its flag is given:

```v
pub interface LinearSolver {
	solve(a []f64, b []f64, n int) ![]f64
}

$if reflux_lapack ? {
	#flag -lopenblas
	// C.dgesv_ declaration and a LapackLu struct implementing LinearSolver
}

pub fn default_linear_solver() LinearSolver {
	$if reflux_lapack ? {
		return LapackLu{}
	} $else {
		return PureLu{}
	}
}
```

This is the same pattern `vsl` uses (`-d vsl_lapack_lapacke`). Build with
`v -d reflux_lapack .` to switch. Callers never change.

### The libraries

| Library | Purpose | Licence | Windows | First needed | Replace with pure V? |
|---|---|---|---|---|---|
| OpenBLAS + LAPACK | dense linear algebra | BSD-3 | MSYS2 | M1 (optional) | **Yes, for small n.** Thermo-sized systems (nc ≤ ~50) are pure V from day one; C only when profiles show large dense systems. |
| SUNDIALS KINSOL | large nonlinear systems | BSD-3 | MSYS2 | not used | **Done.** Columns and whole flowsheets are solved by reflux's own Newton (M7, M13). |
| SuiteSparse KLU (+AMD, COLAMD, BTF) | sparse LU for flowsheet and column Jacobians | KLU/BTF LGPL-2.1+, AMD/COLAMD BSD-3 | MSYS2 | not used so far (M13's D4) | **Later, maybe.** A left-looking (Gilbert–Peierls) sparse LU in V is feasible once the Jacobians are well understood. |
| SUNDIALS CVODE / IDA | stiff ODEs (PFR), DAEs (dynamics) | BSD-3 | MSYS2 | not used | **Done.** PFRs and runs through time are integrated by RODAS4 in V (M9, M13). |
| IPOPT | large nonlinear optimisation | EPL-2.0 | official MSVC binaries (3.14.20); has a C interface | not used so far (M13's D3) | **No.** Decades of work: loaded at run time, if it's ever needed. |
| NLopt | small and derivative-free optimisation | mostly MIT, some algorithms LGPL | MSYS2 | not needed | **Done:** M8's SQP, in V, takes its place for small problems. |
| CoolProp | reference fluids, test oracle | MIT | build from source or use its DLL | GERG-2008, later | **Not for water** (M5a's D1): IAPWS-95 and IF97 go native in M5a, and CoolProp stays a source of test fixtures, by its pinned Python package in the `tools/` scripts. |

Licence policy: the core stays MIT. LGPL libraries (KLU) are fine when
linked dynamically. GPL libraries (UMFPACK, GSL) stay out of the default
build.

### Replacement policy

A C backend is replaced only when the pure-V version

1. passes the same test suite, including the robustness sweeps, and
2. is within about 1.5× on the benchmark problems reflux actually solves.

The C version then stays available behind its flag for one release so the
two can be compared.

### Toolchain

- tcc builds the pure job but can't link these libraries reliably. Use
  MSYS2 UCRT64 gcc on Windows (`pacman` has OpenBLAS, LAPACK, SuiteSparse,
  SUNDIALS, NLopt, SuperLU and MUMPS), or WSL2 with apt.
- IPOPT's Windows binaries are built with MSVC. Because IPOPT exposes a C
  interface, its DLL can still be called from a gcc build; or use
  `v -cc msvc`.
- C++-only libraries (Eigen, CppAD, CasADi's C++ API) can't be called from V
  directly. Each would need a small C shim, so C APIs are preferred.

---

## Interoperability

### CAPE-OPEN

CAPE-OPEN is still *the* standard that commercial and open simulators use
to share thermodynamics and unit operations. Aspen, PRO/II, DWSIM and COCO
all speak it. Two parts matter for reflux:

1. **reflux as a property package.** reflux's thermo becomes usable inside
   COCO, DWSIM and Aspen. It's the fastest route to real users, and to
   validation against other people's flowsheets. Start here (M11).
2. **reflux as a host for others' components.** Other vendors' CAPE-OPEN
   thermo or unit operations run inside reflux flowsheets. Later.

The transport is **COM**, so this is Windows-only. COM objects are C-level
virtual tables, so the plan is a thin C or C++ COM shim over reflux's C ABI
(M10), registered as a COM server. The CAPE-OPEN types for arrays and
variants (SAFEARRAY, VARIANT) are handled in the shim, never in reflux
itself. COCO (free) is the test host.

**COBIA** is CO-LaN's successor middleware for CAPE-OPEN (latest release
1.2.1.0). Its SDK is C++ and Windows-only; cross-platform support is the
goal of its third phase, which hasn't shipped as far as I can find. COM is
the target for reach today, with COBIA tracked for when it goes
cross-platform.

### Modern alternatives, and where each fits

There is no modern replacement for CAPE-OPEN's thermo interface. COBIA is
the official successor. Other standards cover other needs:

| Standard | Use in reflux |
|---|---|
| **FMI 3.0** (Modelica Association; 3.0.2 is current) | Export flowsheets and unit operations as FMUs for Modelica, Simulink and digital-twin tools. It's a C API, cross-platform, so it suits V well. Co-simulation first (M11), model exchange after it, on M13's runs through time. |
| **C ABI + Python** | The de-facto scripting interface: NumPy, pandas, Jupyter, automation, side-by-side comparison with `thermo`, and IDAES/Pyomo users (M10a, M10b). |
| **AMPL `.nl` files** | Hand equation-oriented models to external optimisers (IPOPT, Knitro), if a problem ever needs one (M13's D3). |
| **ThermoML** (IUPAC/NIST XML) | Import experimental data for parameter fitting and validation (after M8, whose fits read CSV). |
| **JSON over stdio/HTTP** | The service API for the UI and for other programs (M14). |
| **OPC UA** | Live plant data for digital twins (later). |

---

## Not planned

- A GUI before M14.
- GPL dependencies in the default build.
- Copying zfactor or DWSIM designs. Both are references for checking
  results, not templates.
