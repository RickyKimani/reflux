# reflux

An open-source chemical process simulator, at steady state and through
time, written in [V](https://vlang.io). The long-term goal is to be faster and nicer to use
than DWSIM. The short-term goal is to learn V by building it.

```bash
v run . solve testdata/flowsheets/reference.toml --json results.json   # a flowsheet with a recycle: its stream table, and its results as JSON
```

```bash
v run . solve testdata/flowsheets/decanter.toml   # water, 1-butanol and methanol by NRTL: a vapour over two liquids, and a decanter
```

```bash
v run . solve testdata/flowsheets/rankine.toml   # a Rankine cycle on IAPWS-95 water: pump, boiler, turbine, condenser
```

```bash
v run . solve testdata/flowsheets/rankine_if97.toml --json out.json   # the same on IF97, each phase's viscosity, conductivity and σ in the report
```

```bash
v run . solve testdata/flowsheets/cpa_decanter.toml   # water, methanol and n-hexane on CPA: a decanter, the model's every parameter with its source
```

```bash
v run . envelope testdata/flowsheets/lkp_gas.toml   # a natural gas's phase envelope on LKP, through its critical point
```

```bash
v run . envelope testdata/flowsheets/mhv2_nrtl.toml --binary acetone methanol --at "1 atm"   # T–x–y on SRK with MHV2 over NRTL, and its azeotrope
```

```bash
v run . water T=450degC P=40bar   # a steam table: water's properties at a state, by IAPWS-95 (or --if97)
```

```bash
v run . kinetics check testdata/kinetics/xu_froment.toml   # a file's reactions: every check (docs/flowsheet-format.md)
```

```bash
v run . study testdata/flowsheets/methanol_study.toml   # a study: every point, and why an output has no value
```

```bash
v run . optimize testdata/flowsheets/series.toml best   # an optimum, its multipliers and its iterates
```

```bash
v run . reconcile testdata/m13_reconcile/plant.toml tuesday   # a plant's readings against its flowsheet, and which instrument is wrong
```

```bash
v run . dynamic testdata/m13_dynamic/separator.toml step   # a flash drum through time, two controllers on its valves
```

```bash
v run . fit testdata/m8_fit/ethylene.toml   # rate constants fitted to data, each with its interval, written back
```

```bash
v run . fit testdata/m6_fit/methanol_water.toml   # NRTL's pair fitted to published bubble points, written back as [[model.pairs]]
```

```bash
v run . demo          # n-butane at 350 K and 9.4573 bar, Mathias–Copeman water, a mixture, H, S, Cp, w, μ_JT, a flash
```

```bash
v run . demo 300 2.5  # T in K, P in bar
```

```bash
v -W test -timeout 3600 .   # all tests, warnings treated as errors; V stops one after 300 s otherwise
```

```bash
v run tools/python.vsh build   # the C API's library, for reflux from Python: docs/python.md
```

- [docs/install.md](docs/install.md) is how to get reflux without building it:
  the application, the command line and the Python package.
- [docs/roadmap.md](docs/roadmap.md) is what gets built, in what order, and
  how each piece is tested. [docs/m1-plan.md](docs/m1-plan.md) is M1's
  plan, step by step, with its exit review at the end. The same goes for
  [docs/m2-plan.md](docs/m2-plan.md), component data,
  [docs/m3-plan.md](docs/m3-plan.md), the flash, and
  [docs/m4-plan.md](docs/m4-plan.md), the first flowsheet, and
  [docs/m10a-plan.md](docs/m10a-plan.md), thermo and the flash from Python,
  [docs/m9-plan.md](docs/m9-plan.md), equations, kinetics and reactors,
  [docs/m8-plan.md](docs/m8-plan.md), specifications, studies, optimisation
  and fitting, and [docs/m6-plan.md](docs/m6-plan.md), activity models and
  liquid–liquid equilibrium. [docs/m5-plan.md](docs/m5-plan.md) is M5a's,
  water and steam, [docs/m5b-plan.md](docs/m5b-plan.md) M5b's, transport of
  mixtures, [docs/m7-plan.md](docs/m7-plan.md) M7's, columns, and
  [docs/m10b-plan.md](docs/m10b-plan.md) M10b's, flowsheets from Python.
- [docs/python.md](docs/python.md) is reflux from Python: NumPy arrays in
  and out, many states in a call, and flowsheets read, built, solved, swept
  and given units written in Python. Every example on it runs in CI.
- [docs/flash-robustness.md](docs/flash-robustness.md) is the flash on
  10,000 random mixtures from the database, every answer checked, and
  [docs/benchmarks.md](docs/benchmarks.md) is reflux timed against
  `thermo` and DWSIM 9 on the same flashes, and against DWSIM on the
  reference flowsheet, on the owner's reforming PFR and its 50-point study,
  on a spec and an optimisation, and on γ–φ flashes.
- [CHANGELOG.md](CHANGELOG.md) is every release, and what a version
  promises.
- [docs/design.md](docs/design.md) explains how the thermodynamics is built,
  and why, with every formula the code uses.
- [docs/kinetics.md](docs/kinetics.md) is the design for reaction kinetics,
  as M9 built it: LHHW and friends as checkable data, not text.
- [docs/spike-python-ffi.md](docs/spike-python-ffi.md) is what we learned
  calling reflux from Python and NumPy, and the rules M10a follows.
- [examples/](examples/README.md) is twenty-five worked flowsheets, the easiest
  first, eighteen of them with a lesson: how to build it, why it works, and a
  sum by hand.
- [docs/ui.md](docs/ui.md) is the application: installing it, its window,
  the diagram, the text, the basis, solving, runs, plots and every key,
  with the browser tests' screenshots.
- [docs/service.md](docs/service.md) is `reflux serve`, the application's
  engine and any editor's: every method, its parameters and answer, and its
  twin on the command line, which `ui/parity.json` lists.
- [docs/flowsheet-format.md](docs/flowsheet-format.md) is the flowsheet file
  format, and [docs/report-format.md](docs/report-format.md) the results
  `reflux solve`, `study`, `optimize`, `reconcile`, `dynamic` and `fit` write:
  JSON and CSV.
- [docs/spike-dwsim.md](docs/spike-dwsim.md) is what we learned driving
  DWSIM 9 from Python, and how M3 compares reflux with it.
  [docs/spike-dwsim-flowsheet.md](docs/spike-dwsim-flowsheet.md) does the
  same for its flowsheets, for M4, and
  [docs/spike-dwsim-pfr.md](docs/spike-dwsim-pfr.md) for its plug-flow
  reactor, for M9, and
  [docs/spike-dwsim-study.md](docs/spike-dwsim-study.md) for its
  sensitivity analysis, Adjust, optimiser and regression, for M8, and
  [docs/spike-dwsim-activity.md](docs/spike-dwsim-activity.md) for its
  activity-coefficient packages, for M6.
- [docs/v-for-go.md](docs/v-for-go.md) is V for Go programmers. It points
  back into this code for every feature.

## Why another simulator

These goals come from what went wrong with DWSIM:

| DWSIM problem | What reflux does instead |
|---|---|
| The UI gets in the way | CLI and plain-text flowsheet files come first. They can be diffed, reviewed and scripted. A GUI comes later, as a separate layer over a stable core. |
| Docs are years behind the code (8.x docs for 9.x/10.x) | Docs are generated from the code (`v doc`). Every example in the docs is compiled and run by the test suite, so it can't drift from the release. |
| 10.x didn't work, so we had to go back to 9.x | A regression suite of reference cases runs on every commit. Flowsheet files carry a format version and are migrated, never silently reinterpreted. |
| Flowsheets, especially sensitivity analyses, solve slowly | Analytic derivatives throughout, Newton/Broyden recycle convergence, warm-started and parallel sensitivity cases, and exact sensitivities from the units' own derivatives. |
| Every equation is a text box: LHHW rates, equilibrium constants, specifications. Nothing checks it, a rate names its species by their place in the reaction, and every adsorption term is typed in again for each reaction | Equations are data reflux understands: parsed, never evaluated as text, every name bound to the model, units checked, rendered back as a formula and differentiated exactly. Kinetics is the first user ([docs/kinetics.md](docs/kinetics.md)): adsorption terms are defined once per catalyst site and shared by every reaction on it, and `reflux kinetics check` renders each rate back and checks element balance, units and consistency with equilibrium. |
| Scripting is awkward, and you can't bring NumPy, pandas or Jupyter to your own analysis | A Python package over reflux's C API, available from the first flash onwards. NumPy arrays go in and come out without copying, calls are vectorised over many states, and flowsheets are Python objects. The CLI also writes JSON and CSV that pandas reads directly. |

## Layout

```
v.mod               module manifest (Go's go.mod), with reflux's version
CHANGELOG.md        every release, what a version promises, how to make one
main.v              the command line: reflux solve, study, optimize,
                    reconcile, dynamic, fit, kinetics, water, envelope, serve,
                    demo, version, help
commands.v          the command tree, which is parsed against and rendered as
                    help, and each command's function
kinetics_command.v  reflux kinetics check and explain
water_command.v     reflux water (M5a): a state from two of T, P, h, s, x and
                    rho, by IAPWS-95 or IF97, and the ice that bounds it
envelope_command.v  reflux envelope (M12): a stream's phase envelope, or a
                    binary's P–x–y or T–x–y, on the file's model
study_command.v     reflux study and reflux optimize (M8), and reflux
                    reconcile and reflux dynamic (M13)
fit_command.v       reflux fit (M8)
serve_command.v     reflux serve (M14): the service on stdin and stdout, and
                    the runs it takes from main (envelopes, steam, kinetics)
cpus_*.c.v          the processors, for a study's workers by default (M8)
demo.v              reflux demo, on database components
main_test.v         the command line, run in the test's own process
parity_test.v       every action in ui/parity.json through the service and
                    its twin on the command line, byte for byte (M14's D19)
numeric/
  functions.v       what the solvers take: interfaces, not closures (V never
                    frees a closure)
  cubic.v           real roots of a cubic
  roots.v           bracketed root finding: bisection, Brent's method
  lu.v              dense LU with partial pivoting
  cholesky.v        Cholesky factorisation, the positive-definiteness test
  vec.v             small vector helpers
  integrate.v       adaptive Gauss–Kronrod quadrature
  newton.v          Newton for nonlinear systems: line search or dogleg, and
                    why a system can't be evaluated at its start
  broyden.v         Broyden's quasi-Newton method, with no Jacobian
  minimize.v        Newton minimisation with a Levenberg–Marquardt shift
  qp.v              convex quadratic programmes: Goldfarb and Idnani's dual
                    active-set method (M8)
  sqp.v             constrained optimisation: Han and Powell's SQP, damped
                    BFGS, an ℓ1 merit function, the first-order conditions
                    checked at the answer (M8)
  least_squares.v   nonlinear least squares: Levenberg–Marquardt on QR, with
                    (JᵀJ)⁻¹ for the intervals (M8), within bounds, and each
                    residual's leverage (M13)
  student_t.v       Student's t, for the intervals (M8)
  chi_squared.v     χ², for a reconciliation's tests (M13)
  jet.v             a value with its first two derivatives, whose arithmetic
                    differentiates as it goes: forward mode (M6)
  rachford_rice.v   two-phase Rachford–Rice, negative flash, extreme K
  multiphase.v      Michelsen's multiphase Rachford–Rice: Q minimised over the
                    phases' fractions, β ≥ 0 (M6)
  block_tridiagonal.v  block LU by Thomas's algorithm, pivoting within each
                    block, its growth, a singular block named (M7)
  ode.v             initial-value problems (M9): the interfaces, Hairer's
                    error norm and first step
  dopri5.v          Dormand and Prince's 5(4) pair, with stiffness detection
  rodas4.v          RODAS4, Hairer and Wanner's L-stable Rosenbrock method,
                    on the problem's own Jacobian
  continuation/     a submodule (M12's D12): curves by Michelsen's local
                    parametrisation, a Hermite predictor, steps by Newton's
                    iterations and the predictor's error, events located
tdep/
  tdep.v            temperature-dependent correlations (ChemSep and DIPPR
                    forms): value, derivative and both integrals; a vapour
                    pressure's or density's two exact T-derivatives as a jet
                    (M6)
components/
  record.v          a compound as a component file holds it (docs/data-format.md)
  file.v, index.v   the TOML component files and index: deterministic writer,
                    strict reader
  database.v        load and look up compounds, with suggestions for misses
  build.v           records → thermo.Component, thermo.IdealGas, and
                    correlations in SI per mol
  params.v, kij.v   ChemSep's kᵢⱼ (PR, SRK) and Mathias–Copeman (PR) files,
                    and kᵢⱼ matrices with a report of where each value came from
  activity.v        ChemSep's NRTL, UNIQUAC, Wilson and Henry's-law banks and
                    UNIFAC tables, each self-contradiction and published
                    correction repaired and reported; the models built (M6)
  gamma_phi.v       a γ–φ fluid from the database: the activity model, each
                    solvent's Pˢᵃᵗ and density, which compounds are Henry's-law
                    solutes and their constants (IAPWS's for gases in water),
                    the vapour (M6)
  eos.v             M12's models from the database: data/parameters/' four
                    files read and checked, and LKP, CPA, PC-SAFT, a cubic
                    with an EoS/Gᴱ rule and PSRK built, each value's source
                    reported (M12)
  formula.v         a compound's formula, where two of its structure, SMILES
                    and molar mass agree (M9)
  formation.v       ΔG°f against ΔH°f and S°, with the elements' entropies
  quality/          the sweep behind docs/data-quality.md, and each UNIFAC
                    table against thermo's copy of the published one (M6)
  chemsep/          the ChemSep XML importer: strict, with every repair reported
thermo/
  model.v           the Model contract F(T, V, n), with F at fixed T and n for
                    the volume solver; P, Z, ln φ
  properties.v      P derivatives, ln φ derivatives, residual H, S, G, U, A, Cv, Cp
  cubic.v           cubic EOS (vdW, RK, SRK, PR), exact Ωa and Ωb, vdW mixing with kᵢⱼ
  work.v            a cubic's solve_tp for many states, allocating nothing (M8)
  alpha.v           per-component α (Soave, PRSV, Twu, Mathias–Copeman)
  translated.v      Péneloux volume shift, as a wrapper around any Model
  ideal.v           ideal-gas Cp forms (polynomial, Aly–Lee, Planck–Einstein)
                    and formation data
  phases.v          the flash's seam (M6): a phase at (T, P, n), and any Model
                    behind it by its volume roots; a workspace for one flash
  gamma_phi.v       the γ–φ fluid (M6): a liquid by its activity coefficients,
                    vapour pressures, Poynting's term and φˢᵃᵗ, Henry's-law
                    solutes, calorics from its fugacities
  fluid.v           phase model + ideal gas → total H, S, G, Cp, Cv, speed of
                    sound, μ_JT
  saturation.v      pure-component Psat, for any Model
  pure.v            one compound of a Model alone, the others absent (M12)
  phase.v           phase identification parameter and liquid/vapour labels
water/              water and steam (M5a)
  iapws95.v         IAPWS-95 as a thermo.Model, its branches (D7), its ideal
                    part as a Planck–Einstein Cp, and its fluid
  coefficients.v    IAPWS-95's Tables 1 and 2, from its release
  properties.v      IAPWS-95's Table 3 on IAPWS's reference, and the constants
                    between it and reflux's (D6)
  transport.v       water's viscosity (R12-08), thermal conductivity (R15-11)
                    and surface tension (R1-76), and their industrial forms
  phase_transport.v a stream of IAPWS-95 water's transport, as a
                    transport.Model (M5b's D10)
  if97_phases.v     IF97 as a thermo.PhaseModel (M5b's D12–D14): the region
                    map, each side across the line, residuals against region
                    2's ideal gas, region 4 as its own saturation line, and
                    IF97 water's transport
eos/                equations of state beyond the cubics (M12), built by
                    components from data/parameters/
  bwr.v             Lee and Kesler's two fluids, modified BWR equations in
                    (Tr, Vr): each branch's root by its own walk, g = Gʳ/RT
                    and its derivatives
  lkp.v             Lee–Kesler–Plöcker as a thermo.PhaseModel (D5): Plöcker's
                    pseudo-critical rules, both fluids on one branch at the
                    mixture's (Tr, Pr), ln φ and its derivatives
  num.v, gradient.v  F's gradient written once for numbers and jets, and its
                    sweeps, which are the second derivatives (M16's D3)
  association.v     Wertheim's association in Michelsen and Hendriks' form
                    (D4): sites, schemes, combining rules and cross pairs,
                    X by Newton from the last volume's, X's derivatives by
                    one solve
  cpa.v             CPA (D8): SRK's term plus association, a thermo.Model
  pcsaft.v          PC-SAFT (D7): hard chain, dispersion and association, a
                    thermo.Model
  hd.v, hyper.v     both models' F on hyper-dual numbers, the tests' second
                    opinion on every derivative
  param.v           a binary parameter as an expression in T (D9)
  error.v           the models' refusals (ModelError)
  flash_test.v      every model behind the flash, checked from scratch, and
                    criterion 6's battery (step 5)
envelope/           phase diagrams (M12's D13 to D15), for reflux envelope
  critical.v        a composition's critical points on a thermo.Model:
                    Heidemann and Khalil's criteria, the spinodal traced
  eigen.v           a symmetric matrix's smallest eigenvalue, by Jacobi
  envelope.v        lines of constant vapour fraction on a PhaseModel:
                    Michelsen's method through the critical point, the
                    cricondenbar and cricondentherm, metastable points
  saturation.v      a pure fluid's saturation pressure and line from F, to
                    its own critical point
  binary.v          P–x–y and T–x–y traces, their azeotropes, critical
                    points and liquid–liquid splits
  subset.v          a model over some of its components, the rest absent:
                    a binary of a mixture's fluid, a stream lacking one
  stop.v            a trace stopped at its next point, as cancelled (M14)
  error.v           the refusals (EnvelopeError)
mixing/             EoS/Gᴱ mixing rules (M12's D10, D11), built by components
  ge_cubic.v        GeCubic, a thermo.Model: a cubic's pure a and b mixed by
                    an activity model's Gᴱ, HV, MHV1, MHV2, Wong–Sandler and
                    PSRK, B and Q with their T and n derivatives
  residual.v        F and its derivatives from B and Q
  error.v           the rules' refusals (MixingError)
  ge_cubic_test.v   each rule against mpmath, its limit, PSRK against its
                    papers and thermo (steps 6 and 7)
  flash_test.v      every rule behind the flash, checked from scratch, and
                    criterion 6's battery
transport/          a phase's viscosity, thermal conductivity and surface
                    tension (M5b): each compound's correlations by mixing
                    rules, with pressure corrections
  pure.v            each compound's values, or why it has none (D3)
  wilke.v           a gas at low pressure: Wilke's rule (M9's, moved) and
                    Mason and Saxena's conductivity on its factors (D4)
  gas.v             a gas at pressure: Lucas's factor, Yorizane's
                    pseudo-critical rules, Stiel and Thodos' residual (D5)
  liquid.v          a liquid: Grunberg–Nissan, Li, Winterfeld–Scriven–Davis,
                    Lucas's and Missenard's compressed-liquid factors (D6–D8)
  phase.v           a phase's transport by its label, dissolved gases and
                    supercritical phases (D9), the Model interface
                    on IF97
  if97/             IAPWS-IF97 with its region-3 supplements, per kg (water.if97)
    basic.v         the basic equations of regions 1, 2 (and the metastable
                    vapour), 3 and 5
    if97.v          constants, the state, region 4 and the B23 and B2bc
                    boundaries
    backward.v      T(p, h) and T(p, s) of regions 1 and 2, and SR3-03's T and v
                    of (p, h) and (p, s) in region 3
    region3_v.v     SR5-05's v(p, T) in region 3's 26 subregions
    functions.v     the steam-table functions from (p, T), (p, h), (p, s), (T, x)
                    and (p, x), each finished on its basic equation
    phases.v        each side's equation across the saturation line, the
                    saturated phases, region 2's ideal gas: what the phase
                    model asks (M5b's D12)
    coefficients.v, coefficients_sr3.v, coefficients_sr5.v
                    the releases' tables, by tools/extract_if97.py
flash/
  stability.v       Michelsen's tangent-plane stability test, for any phase
                    model
  pt.v              the PT flash: stability, then the two-phase split
  multi.v           three phases, stage-wise (M6): a split's unstable phase
                    grows it, substitution and Newton on G; D9's labels
  vf.v              vapour-fraction flashes: bubble and dew points, T or P given
  ph.v              PH and PS flashes, pure components included
  invariant.v       a binary's three phases at one T, where H and S jump
                    (M12): PH's and PS's answer inside a heteroazeotrope
  azeotrope.v       an azeotrope at a given T or P, by Newton on x and T or P
                    (M6)
  tv.v              TV and UV flashes, in the model's own variables (T, V, n)
  derivs.v          every flash's exact derivatives, by one linear system at its
                    answer, and whether a phase is at its edge there (M13)
  holding.v         a vessel's state from what it holds, its amounts and energy in a
                    volume or at a pressure, started from the state before (M13)
  wilson.v          Wilson's K-values
  error.v           FlashError: every failure, typed, never a panic
chem/               the elements (M9): symbols and standard atomic weights,
                    formulas (CH3(CH2)2CH3) and SMILES strings read to
                    element counts, Hill's order
quantity/           numbers with units ("30 bar", "100 kmol/h") read into SI,
                    by NIST SP 811's definitions, and the dimension algebra
                    (M9): compound units such as kmol/(kg*h) and bar^0.5,
                    each with its dimension in exact rational exponents
expr/               the expression language (M9): every equation a user gives
                    parsed into a tree, its names bound, its units checked,
                    written back as plain text, Unicode and LaTeX
  parse.v           the grammar, numbers with units, names and members,
                    a flowsheet's dotted names, product.T (M8), readings on
                    a unit's scale, (T in degC), and a group's unit, (…) [%]
  check.v           every node's dimension, and fixed powers as fractions
  render.v          plain text that reads back, Unicode and LaTeX
  expr.v            nodes, contexts, built-in constants, definitions
  eval.v, lint.v    the tree's value; numbers that look like a constant
  jet.v             the tree's value with two derivatives along one input, for
                    a parameter's τ(T) (M6)
  value.v           a value, or why there's none, never ±∞ (M8)
  equation.v        equations, =, <= and >=, for specs and constraints (M8)
  tape.v            expressions compiled to a tape: folded, merged, fused;
                    evaluation into the caller's buffer, and the gradient by
                    one reverse sweep
  tokens.v          the editor's tokens, as the parser reads them: in after a
                    value a reading, [in] after a number inches (M14)
activity/           liquid activity models (M6): Wilson, NRTL, UNIQUAC and
                    UNIFAC (original, LLE, Dortmund), each formula written
                    once over f64 and jets, so that its T- and composition
                    derivatives are exact
  model.v           the interface, Work (kept until T moves), eval (a
                    finite answer or a refusal), the excess properties,
                    parameters as expressions in T
  nrtl.v, uniquac.v, wilson.v, pairs.v  the binary models
  unifac.v          UNIFAC's tables and model
kinetics/           reactions (M9)
  species.v         a compound as reactions know it, found by name, CAS
                    number or formula
  equation.v        equations read and balanced by elements and charge, with
                    the balanced equation suggested
  dependence.v      which reactions of a set combine others
  standard.v        ΔH°, ΔS°, ΔG° and K(T) from the ideal gas
  law.v             rate laws and sites: Arrhenius, van 't Hoff, monomials,
                    power law, LHHW, Eley–Rideal, expressions, as data
  kinetics.v        rate laws to definitions and expressions, bound, checked
                    and compiled onto one tape
  evaluate.v        rates at a state, and their derivatives by the chain rule
                    each K kept until T moves
  check.v           reflux kinetics check: notes and warnings on what's legal
  explain.v         the factor table: each rate's parts at a state
  constants.v       each rate's named constants, and the rates built again
                    with some replaced, as a fit varies them (M8)
  exact.v           exact arithmetic: null spaces, whole coefficients
equilibrium/        chemical equilibrium (M9), one phase, ideal gas or a cubic
  rand.v            the RAND method in CEA's form: Newton on the
                    constraints' potentials, every species in log space
  equilibrium.v     Gibbs minimisation over the elements, and the
                    equilibrium over chosen reactions, each shown right
  consistency.v     each reversible rate held to the equilibrium from a
                    state: where it stops along its reaction
  tangents.v        how an equilibrium moves with its feed, T and P (M13)
columns/            columns (M7)
  shortcut.v        the shortcut column: Fenske, Underwood's distributing
                    non-keys, Molokanov's Gilliland, Kirkbride; α's iterated
                    with the products' bubble points
  stage.v           a column as a file describes it: stages, condenser and
                    reboiler, feeds, draws (free ones too), heaters,
                    pressures, specs; its variables' and border's layout
  mesh.v            the MESH equations in Naphtali and Sandholm's variables,
                    bordered by the duties and ratios, and their exact
                    Jacobian: block tridiagonal, and the border's
  specs.v           specs as equations over the column's names, on one tape;
                    their rows and exact derivatives; what they fix held to
                    the feeds before anything's solved (M16)
  newton.v          Naphtali–Sandholm: Newton by the Schur complement on the
                    block LU, the step solved with the flows' columns scaled,
                    D7's limits and line search, then the check
  start.v           D8's starts: the products' split at their bubble points,
                    or T linear between their ends with the balances at
                    constant K (the second start); D from a spec or a
                    balance on two; one end's balances with bubble-point
                    passes
  inside_out.v      Russell's inside-out method, and the strategy (solve):
                    inside-out, then Naphtali–Sandholm, or it from the start,
                    or from fewer stages; all again from the second start
  continuation.v    continuation in the stages: a shorter column solved, its
                    answer stretched back through its pinches
  check.v           D9's check of an answer, from scratch; its products and
                    duties
  unit.v            a column and a shortcut column as flowsheet units: feeds
                    from inlets, products as their stages' phases, warm
  makers.v          the columns' tables in a flowsheet file (format 6)
  tangents.v, shortcut_tangents.v  a column's exact derivatives, by the
                    Jacobian it's solved with, and the shortcut's (M13)
  idealised/        test-only phase models for the column tests: constant α,
                    constant K, one phase twice, a model's K with constant
                    molar overflow, its departures scaled (columns.idealised)
  robustness/       the column sweep (D20): 1,200 seeded columns solved,
                    checked and classified, and docs/column-robustness.md
reactors/           the reactors (M9): flowsheet units with makers for the file
  reactor.v         what every reactor shares: its elements, its errors, and
                    the temperature an energy balance sets
  gibbs.v           the Gibbs reactor
  equilibrium_reactor.v  equilibrium over chosen reactions
  conversion.v      the conversion reactor: its reactions in order, each
                    conversion a number or an expression in T, and a warning
                    where the outlet is past equilibrium
  source.v          a reactor's rates as a source of each species, with
                    their derivatives
  cstr.v            the CSTR, by Newton, with continuation in the volume
                    where Newton from the inlet fails
  pfr.v             the PFR and packed bed: isothermal, adiabatic or with a
                    duty, Ergun's drop, its profile
  viscosity.v       the gas viscosity Ergun takes, as an interface: Wilke's
                    rule, from transport (M5b)
  makers.v          the reactors' tables in a flowsheet file (format 2)
  tangents.v, pfr_tangents.v  the reactors' exact derivatives; a PFR's
                    followed along its steps by Radau IIA (M13)
  holding.v         a CSTR through time: what its reactions make of what it holds
                    (M13)
dynamics/           a flowsheet through time (M13), for reflux dynamic
  level.v           a cylinder's level, upright or lying
  valve.v           a valve's flow by the pressures either side: IEC 60534-2-1's gas
                    and liquid, choked or not, with how it moves
  network.v         what sets each flow, one thing on each path from a vessel or a
                    feed, and the order everything is calculated in
  vessel.v          a drum, tank or CSTR with something in it: its start, its state
                    from what it holds, what leaves it
  controller.v      PID in the ISA standard's form, without windup
  motion.v          the flowsheet at an instant, with its exact Jacobian: rodas4's
                    problem
  run.v             a run from its start to its end: its changes, its times, its
                    balances
  report.v          the dynamic report: JSON, CSV and the table
flowsheet/
  stream.v          material streams, each with the flash that gave its state
  unit.v            the Unit interface, and energy streams
  variables.v       a flowsheet's names for expressions, and their values
                    in a solution (M8)
  vary.v            a number the file gives, by its key, and the file with
                    it replaced, remade by its maker (M8)
  spec.v            design specs: read, linked in planning, and met by Brent
                    or Broyden with the tears, each checked again (M8)
  tangents.v, exchanger_tangents.v  each unit's exact derivatives, by its
                    inlets and its own numbers: Tangent, Differentiable (M13)
  differences.v     a unit differenced alone, with its error's estimate (M13)
  chain.v           a file's feeds' and units' derivatives, each input exact
                    or by differences of that unit (M13)
  external_tangents.v  a python unit's own jacobian, checked against differences the
                    first time each unit's is used (M13)
  tangentcheck/     the tests' own: a unit's derivatives held to its
                    differences and to what it conserves (M13)
  warm.v            a solve started from a neighbouring point's: Start, and
                    the Warm interface for units (M8); Resumes, a unit
                    starting each pass from its last (M7)
  studies.v         a file's [study.NAME], read (M8)
  optimize.v        a file's [optimize.NAME], read (M8)
  reconcile.v       a file's [reconcile.NAME], read (M13)
  dynamic.v         a file's [controller.NAME] and [dynamic.NAME], read (M13)
  holdup.v          what a unit holds in a run, a vessel's shape, level and start,
                    and a valve's size, read (M13)
  passing.v         the units taken one at a time, as a run takes them (M13)
  fits.v            a file's [fit.NAME], with its reactions and its model
                    (M8)
  eos_model.v       format 8's [model]: LKP, CPA, PC-SAFT, PSRK, a cubic
                    with an EoS/Gᴱ rule, [[model.eos_pairs]], and report
                    format 8's model.eos (M12)
  mixer.v           mixer: flows and enthalpy add, then a PH flash
  splitter.v        splitter: fractions of the flow, or an outlet's flow
                    (M7), the inlet's state
  pressure.v        outlet P or ΔP, for whatever changes pressure
  valve.v           valve: isenthalpic, by a PH flash
  heater.v          heater and cooler: outlet T, ΔT, β or duty
  external.v        a python unit (M10b): a class's work through the
                    Classes interface, its outlets flashed and checked
  pump.v            pump: v·ΔP/η, liquid only
  compressor.v      compressor and expander: isentropic by PS, then η
  drum.v            flash drum: mixed inlets, saturated vapour and liquid out
  tank.v            a liquid open to the air: a heater, until it's run through time
                    (M13)
  decanter.v        decanter: a flash drum with vapour, light and heavy outlets (M6)
  separator.v       component separator: a fraction of each component
  exchanger.v       heat exchanger: outlet T, duty, approach or UA by zones
                    along both H–T curves, every answer checked for a
                    cross (M7)
  staged.v          what a column gives the flowsheet: its stages, specs and
                    solve, a shortcut design, a stream of one phase (M7)
  sheet.v           Flowsheet: units joined by named streams, and its plan
  loops.v           closed loops: what goes round, found and named, and where
                    each may start (M16)
  closed.v          closed loops solved: Newton on the pressure and enthalpy
                    each comes back with, and whether anything's left open
                    (M16)
  lacks.v           what a unit still lacks (M14): a file saved unfinished
  graph.v           strongly connected components, elementary cycles, order
  tear.v            tear selection: fewest streams, fewest second breaks
  solve.v           Solution: tears converged, every balance checked
  newton.v          Newton on a block's tears and specs together (M13)
  carry.v           derivatives carried through a solved flowsheet, a unit at
                    a time, to any expression over it (M13)
  slopes.v          a solution's exact derivatives by the file's inputs,
                    recycles closed and specs met (M13)
  stand.v           what stands in for a unit on the way to a recycle's answer,
                    which has none (M16)
  raise.v           a recycle that would hold its own pressure, raised to its
                    feed's (M13)
  watch.v           a solve watched pass by pass, and stopped; --trace as
                    it happens (M14)
  file.v, section.v the TOML file format: load, with every field checked
  flashes.v         feeds' flashes kept between loads of a file being
                    edited (M14)
  reads.v           what each key was read as, for the editor (M14)
  keys.v            the keys a unit type reads, by probing its maker (M14)
  diagram.v         format 9's [diagram]: blocks' cells and flips, streams'
                    bends (M14)
  makers.v          a unit type's table in a file, to the unit
  reactions.v       a file's [definitions], [site.NAME] and [reaction.NAME],
                    to kinetics (format 2)
  write.v           a file back, in a fixed order
  report.v          a solve's report, or its failure's, as JSON and CSV
                    (docs/report-format.md), each phase's transport (M5b)
  table.v           the stream table and the trace, for reading
  error.v           FlowsheetError: every failure, typed, never a panic
study/              studies (M8): one or two inputs over their values, in
                    chunks, each point from its neighbour, every output at
                    every point or why it has none
  study.v           the order, the chunks and each point's outcome
  sensitivity.v     each point's derivatives, exact (M13), or where they
                    can't be, Richardson's from five solves, about the point
                    or to one side of it
  report.v          the study's report: JSON, CSV and the table
  watch.v           a study's points heard as they're done, and stopped
                    (M14)
  optimize.v        an optimisation (M8): the SQP on the flowsheet, scaled,
                    every evaluation a converged solve
  optimize_report.v the optimisation's report: JSON, CSV and the table
  reconcile.v       a reconciliation (M13): the inputs that bring the
                    flowsheet nearest a plant's readings, and the tests of
                    whether chance explains what's left
  reconcile_report.v the reconciliation's report: JSON, CSV and the table
  slopes_report.v   any outputs' derivatives by any inputs at a solution, for Python
                    (M13)
fit/                fits (M8): rate constants to rates, and kᵢⱼ or an
                    activity model's pairs (M6) to bubble points, each with
                    its 95% interval
  data.v            a fit's CSV, every column with its unit
  rates.v           rate constants, on the tape's exact derivatives, centred
  vle.v             kᵢⱼ, or NRTL's and UNIQUAC's pairs, on bubble points
  consistency.v     the point test of VLE data for Gibbs–Duhem consistency (M6)
  fit.v             the statistics, in the file's own form
  report.v          the fit's report: JSON, CSV, the table and the fitted
                    constants as file text
sweep/              the flash robustness sweep: seeded database mixtures,
                    every answer checked, every failure classified
benchmarks/         the benchmark harness: reflux, thermo and DWSIM timed on
                    the same flashes, and reflux and DWSIM on the reference
                    flowsheet, on the owner's reforming PFR, on M8's study,
                    optimisation and spec, on M6's γ–φ flashes, M5a's
                    water against DWSIM, CoolProp and the iapws package,
                    M7's column against ChemSep and DWSIM, M10b's
                    flowsheets from Python against V and the command line,
                    and M12's models against DWSIM, FeOS and teqp
                    (docs/benchmarks.md)
release/            what must hold before a version is tagged, for
                    tools/release.vsh
cmdline/            the command-line framework (cmdline/milestones.md): the
                    command tree, its parser and dispatch, and help and
                    diagnostics in reflux's colours, plain in a pipe or a file
affected/           what a change can reach by its imports, for
                    tools/affected.vsh (M12 step 0)
service/            reflux serve (M14): the application's engine, JSON-RPC 2.0
                    over stdio with LSP's editor methods (docs/m14-plan.md)
  frame.v           messages one a line, or by Content-Length (--lsp)
  protocol.v        JSON-RPC: requests, responses, errors, their params
  text.v            documents: versions, edits, UTF-16 and UTF-8 positions
  server.v          the session: initialize, documents, each one's last
                    check and reads, diagnostics published, shutdown, exit
  spans.v           every header, key, value and comment's bytes, as V's
                    TOML parser reads them
  diagnostics.v     a document checked as reflux solve loads it, each
                    refusal at its bytes
  language.v        semantic tokens, by what each key was read as
  hover.v           hover: quantities in SI and the session's units, units,
                    readings, constants, streams, compounds
  complete.v        completion: a unit type's keys, choices, streams,
                    components, units by dimension, after in by the name's
  navigate.v        definitions, references, the outline as the model tree
  requests.v        the language methods' requests and answers
  forms.v           reflux/inputs, reflux/variables and reflux/expression:
                    what the forms for specs, studies and optimisations ask,
                    at each document's last solve (M15)
  basis.v           reflux/compounds (the catalogue, or a document's own with
                    their constants and files), reflux/model, reflux/reaction
  values.v          reflux/values: a document's TOML as JSON, the last good
                    values while it doesn't parse
  edit.v            reflux/edit: operations as text edits on the original,
                    folded, checked as a keystroke is
  edit_ops.v        add, remove, set, input, rename, connect, move, flip,
                    bends
  loops.v           a closed loop's table kept with it as its streams are
                    renamed and taken out (M16)
  edit_basis.v      compounds added, moved, removed with their uses; pairs
  toml_text.v       JSON values, keys and names as the file writes them
  units.v           the session's unit sets (D12): reflux's three and the
                    user's own, each quantity's choices
  run.v             the runs on the worker thread: solve, study, optimize,
                    fit, envelope, binary, water, kinetics, rates; progress,
                    cancel
  tables.v          a run's numbers as tables in the session's unit set
  diagram.v         reflux/flowsheet: units with their ports and streams,
                    feeds, products and [diagram]'s layout, for the diagram
  stdio_*.c.v       stdin and stdout in binary mode on Windows
capi/               the C API (M10a): reflux.h, and the functions it declares,
  capi.v            each registering its thread with the collector
  registry.v        handles: ids into a registry behind a lock
  database.v        component data and fluids, their text as TOML
  eos.v             M12's fluids: LKP, CPA, PC-SAFT and PSRK by their codes,
                    and a cubic with an EoS/Gᴱ rule
  envelope.v        phase envelopes, critical points and binary diagrams as
                    JSON (M12)
  props.v           a phase's properties and vapour pressure, many points
                    at once, each with its status
  flash.v           stability, and the flashes in one layout: each phase in
                    the place of its label
  transport.v       a phase's viscosity, conductivity and surface tension,
                    many points at once, each value with its status (M5b)
  flowsheet.v       flowsheets (M10b): a file's text loaded into a handle,
                    solved cold or warm, its inputs set by key, its studies,
                    optimisations, reconciliations, runs and fits run, each result
                    the command line's report, and derivatives at a solution (M13)
  units.v           python units' callback (M10b): inlets in reflux_flash's
                    layout, outlets and text read back and checked; and their
                    jacobians' (M13)
  gc_threads.h      registering a thread the collector doesn't know
examples/           the flowsheets that ship (M15), from one flash drum to a
                    fuel cell with its reformer: index.json, each one's title,
                    level and what it shows, and a README by level. The
                    application opens copies of them (service/examples_test.v
                    solves each, and writes the drawings it shows). lessons/
                    has the write-ups, a PDF each and what it's made from:
                    how to build the flowsheet, why it works, and its numbers
                    by hand (tools/lessons/make.mjs)
python/             the Python package over the C API (M10a): reflux/
                    (Database, Fluid, and points.py's results on NumPy arrays,
                    over _native's ctypes; flowsheet.py's Flowsheet, read or
                    built, and results.py's Solution, streams as arrays, and
                    study, optimisation and fit results, and M13's derivatives,
                    reconciliations and runs through time, and units.py's
                    reflux.Unit, a unit written in Python, M10b; envelopes.py's
                    Envelope, CriticalPoint and BinaryDiagram, M12), with the
                    library built into reflux/_lib/; tests/; and examples/:
                    phase_diagrams.py, M10a's exit script,
                    reference_flowsheet.py, M10b's, notebook-style, and
                    envelopes.py, M12's
                    (docs/python.md is its guide)
ui/                 the application (M14), Svelte 5 and TypeScript in Tauri 2:
                    src/ (shell.ts, the one module that touches Tauri; app.svelte.ts,
                    the window's state and commands; lib/, the logic: the service's
                    life, the model tree, problems, tabs, files, settings, numbers,
                    unit sets, the grammar and code colours (code.ts), text edits
                    (edits.ts), the basis editors' edits and tables (basis.ts),
                    a reaction's equation, table, type and uses (reaction.ts),
                    the start page's recent flowsheets (recent.ts), a flowsheet
                    drawn small (sketch.ts), the examples (examples.ts, over
                    examples.json), the themes (settings.ts), runs and
                    their results: convergence, progress, Auto-solve's rule,
                    the stream table, the clipboard's CSV cells (runs.ts);
                    the chart: scales, ticks, gaps, the nearest point, zoom,
                    labels' places, a plot's CSV (chart.ts); each plot from
                    the service's tables (plots.ts); a chart as SVG and PNG
                    (exports.ts); the diagram: the 20 unit types' symbols,
                    ports and flips (symbols.ts), the drawing, names' places
                    and the edits it makes (diagram.ts), the layered layout
                    on elkjs (layout.ts), the orthogonal router (route.ts);
                    a unit's form, each type's rows and what a field writes
                    (unitform.ts, a column's columnform.ts), the feed's
                    (feed.ts), where a form or menu opens (place.ts), the
                    menus' items (menu.ts), the right pane's results
                    (unitresults.ts), the details of a basis row
                    (inspected.ts); the forms for specs, studies and
                    optimisations (M15): each a draft, what it still needs and
                    the edit it makes (planform.ts), a variable named as it's
                    typed (naming.ts), what a spec marks on the diagram
                    (marks.ts), Esc in a field (typing.ts), the field a refusal
                    is taken to (goto.ts); M13's: what sets each flow of a
                    run (flows.ts), a run plotted and at a moment (moments.ts,
                    time.ts), what a reconciliation found (reconciled.ts),
                    controllers and their signals on the diagram (loops.ts),
                    how recycles are solved (solver.ts); diagram.svelte.ts, a document's
                    diagram: its view, selection and edits; unitedit.svelte.ts,
                    a unit's settings read and edited; plans.svelte.ts, a
                    document's specs, studies, optimisations, reconciliations,
                    runs and controllers, those not in the file yet among them;
                    editor/, Monaco and its features over the service;
                    components/, the documents among them: the text, the
                    Simulation tab (Components, Models, Reactions, Solver,
                    Units of measure), the start page and the examples
                    (StartPage, ExamplesDoc, over Sketch), a study's,
                    optimisation's, fit's, reconciliation's or dynamic run
                    (RunDoc, with ReconcileFound, and DynamicFound over RunPlots), the steam table (WaterDoc), a plot
                    (PlotDoc, over Chart), the diagram (DiagramDoc, its
                    toolbar, Palette, UnitForm over form/, FeedForm and
                    ContextMenu, over Symbol), plan/ (SpecForm and
                    ControllerForm on the diagram, each other kind's setup in
                    RunDoc, and the pickers they share), the symbols' sheet
                    (SymbolsDoc), New plot, and the results panes (Results,
                    Inspector);
                    tokens.css, the design
                    system's tokens, and each theme's colours);
                    src-tauri/ (Tauri's template, the sidecar reflux serve,
                    the data root bundled as resources; NSIS, AppImage and
                    .deb);
                    tools/ (bridge.ts, the shell for a browser, its tap the
                    record of what the application sends; sidecar.mjs;
                    licences.ts, the licences of all that the installers hold,
                    and bundled.ts, what the window's build is made of;
                    outline.mjs, sheets.mjs and moments.mjs, the fixtures from
                    the service);
                    test/ (Vitest, contrast.test.ts every theme's text on its
                    grounds and its phases apart, version.test.ts the version v.mod's; fixtures/, the goldens: the tree's rows, the
                    grammar's corpus and Monaco's tokens of it, the basis
                    editors' choices, every testdata flowsheet as the diagram
                    gets it (sheets.json), each laid out, routed and named
                    (drawings.txt), the symbols' sheet (symbols.svg) and every
                    symbol as data (symbols.txt), and every key each unit
                    type reads, with a choice's words (unit_keys.json, by
                    service/unit_keys_test.v, which the forms must all have),
                    and the forms row by row (forms.txt), and by
                    service/forms_test.v every key the readers know of a spec,
                    study or optimisation (plan_keys.json), every flowsheet's
                    inputs (inputs.json) and equations taken apart
                    (equations.json));
                    e2e/ (the application in Edge or Chrome against reflux serve;
                    the built application by driver.ts, over WebView2's port
                    or tauri-driver: shell.test.ts end to end, speed.test.ts
                    criterion 13's timings; screens/, the golden screenshots,
                    each light and dark, two in every theme);
                    stryker.config.mjs (planted mistakes in src/lib);
                    parity.json, every action it takes through
                    reflux serve and its twin on the command line (D19)
docs/               roadmap, milestone plans, design notes, data format,
                    data-quality report, spike write-ups, V notes, the
                    Python guide (python.md, its figures in images/)
tools/              check.vsh (the CI checks), affected.vsh (the checks a
                    change can reach), gen_m*_fixtures.py (references),
                    gen_m3_dwsim.py, gen_m4_dwsim.py, gen_m3_bench.py and
                    gen_m4_bench.py (DWSIM 9's answers and timings, by hand on
                    Windows), golden.vsh (the golden flowsheets' results),
                    lessons/ (make.mjs, the examples' lessons: solved,
                    checked, and done in the application's window),
                    release.vsh (the release gate), python.vsh (the C API's
                    library, and the Python tests, the command line built
                    alike for them), capi_reference.v (the V API's answers,
                    for those tests to match bit for bit),
                    gen_m10a_bench.py (the cost of a call from Python),
                    gen_m12_lkp.py, gen_m12_lk_tables.py,
                    gen_m12_association.py, gen_m12_cpa.py and
                    gen_m12_pcsaft.py (M12's models by mpmath, Lee and
                    Kesler's printed tables, teqp's and FeOS's answers),
                    gen_m12_critical.py (teqp's critical points and curves),
                    gen_m12_parameters.py (data/parameters/ from the papers,
                    FeOS's, thermo's and Clapeyron's files),
                    gen_m12_published.py (measured data from ThermoML and
                    the owner's papers), gen_m12_dwsim.py (DWSIM 9's LKP,
                    PC-SAFT and envelopes), gen_m12_thermoc.py (ThermoC's
                    critical curves, run from a scratch tree),
                    gen_m12_bench.py and bench_m12.v (M12's flashes and
                    envelopes against DWSIM, FeOS and teqp),
                    gen_m13_bench.py, bench_m13.v and bench_m13_new.v (every
                    flowsheet against the release before, and Newton's method,
                    exact derivatives, runs and a reconciliation against
                    DWSIM),
                    gen_m16_bench.py (PC-SAFT and CPA against the release
                    before, FeOS and DWSIM),
                    gen_m14_dwsim.py and watch_dwsim.ps1 (the reference
                    flowsheet saved as DWSIM builds it, and DWSIM's
                    application timed by its windows' titles),
                    downloads/ (M15: the command line's archives and the
                    Python wheels: build.vsh compiles what they hold, pack.py
                    packs it with the data and the licences and refuses what
                    a plain machine couldn't run, try.sh, try.ps1 and try.py
                    install and use each where there's nothing else),
                    sandbox/ (on a clean, offline Windows Sandbox: check.ps1
                    starts the installer's trial, run.ps1 installs, solves and
                    drives the application inside, downloads.ps1 runs
                    downloads/try.ps1, and allow.ps1 lets unsigned programs
                    run in there),
                    gen_m10b_bench.py and bench_m10b.v (a flowsheet's solve
                    and study from Python, and a Python unit's cost),
                    gen_m9_fixtures.py and expr_render.v (expressions against
                    SymPy, and the constants against NIST's), tape_bench.v
                    (the tape against rates written in V), gen_m9_reactions.py
                    (formulas against RDKit and chemicals, and K(T) against
                    mpmath and thermo), gen_m9_kinetics.py (two papers'
                    kinetics by mpmath), gen_m9_equilibrium.py (equilibria
                    by mpmath, ideal gas and Peng–Robinson), gen_m9_odes.py
                    (stiff test problems from the Test Set for IVP Solvers,
                    checked by SciPy), gen_m9_viscosity.py (gas viscosities
                    by chemicals), gen_m9_dwsim.py (DWSIM 9's reactors, and
                    the exact answers of its equations),
                    import_chemsep.vsh, data_quality.vsh, flash_sweep.vsh and
                    benchmarks.vsh (generated data and reports), bench_case.v
                    and bench_reactor.v (reflux's side of the benchmarks),
                    gen_m9_bench.py (the owner's PFR, DWSIM and reflux in
                    turns), remake_bench.v (what remaking each unit type
                    costs), study_bench.v (a study on 1 to 8 workers),
                    gen_m8_sensitivities.py (a PFR's derivatives by mpmath),
                    gen_m8_hock_schittkowski.py (Hock and Schittkowski's
                    problems, their optima again by mpmath), gen_m8_series.py
                    (series reactions' optima by mpmath), gen_m8_fits.py
                    (data to fit, and SciPy's fits of them), gen_m8_dwsim.py
                    (DWSIM 9's spec, optimiser and PFR on M8's problems),
                    gen_m8_bench.py and bench_m8.v (M8's speed against DWSIM),
                    gen_m6_activity.py (the activity models by thermo and
                    mpmath on ChemSep's banks, and thermo's UNIFAC tables),
                    gen_m6_published.py (ThermoML's data sets), gen_m6_fits.py
                    (SciPy's NRTL and UNIQUAC fits), gen_m6_dwsim.py (DWSIM 9's
                    activity packages by state), gen_m6_bench.py and
                    bench_m6.v (M6's speed against DWSIM and thermo),
                    gen_m5_iapws95.py (IAPWS-95's φʳ by mpmath, and water's
                    states and saturation by the iapws package and CoolProp),
                    extract_if97.py (IF97's coefficients from its releases'
                    PDFs), gen_m5_if97.py (the iapws package's IF97
                    coefficients and states), gen_m5_transport.py (its
                    transport properties), gen_m5_rankine.py (the Rankine
                    cycle by hand from its states), gen_m5_dwsim.py (DWSIM
                    9's two water packages by state and its Rankine cycle),
                    gen_m5_bench.py and bench_m5.v (M5a's speed against
                    DWSIM, CoolProp and the iapws package), gen_m7_fug.py
                    (the shortcut column's formulas by mpmath), gen_m7_exchanger.py
                    (ε–NTU's closed form by mpmath), gen_m7_mesh.py
                    (columns' equations on idealised models, solved by mpmath),
                    gen_m7_chemsep.py (ChemSep LITE by script: columns on
                    reflux's models, the sweep's cases), gen_m7_dwsim.py
                    (DWSIM 9's columns, shortcut, exchanger and CAT 1),
                    gen_m7_bench.py and bench_m7.v (M7's speed against
                    ChemSep and DWSIM), column_sweep.vsh (the column sweep)
testdata/           reference fixtures from thermo, CoolProp, chemicals, mpmath,
                    RDKit and DWSIM 9, with provenance, and flowsheets/ (TOML files,
                    and the golden flowsheets' results, those with reactors in
                    golden/reactors/), and kinetics/ (reaction files: two
                    papers' and a DWSIM case's)
data/vendor/        the ChemSep 8.50 database, verbatim, with its licence
data/components/    the same, converted: one TOML file per compound
                    (generated by tools/import_chemsep.vsh)
data/parameters/    PC-SAFT, CPA, LKP and PSRK parameters, each value with its
                    source (tools/gen_m12_parameters.py; NOTICE.md, licences)
spike/data_format/  the TOML component-file trial (M2 step 1)
spike/dwsim/        driving DWSIM 9 from Python, headless (M3 step 0)
spike/dwsim_flowsheet/  DWSIM 9's flowsheets and recycle, headless (M4 step 0)
spike/dwsim_pfr/    DWSIM 9's plug-flow reactor on the owner's case (M9 step 0)
spike/tape/         a tape of rates against the same written in V (M9 step 0)
spike/dwsim_study/  DWSIM 9's study, Adjust, optimiser and regression, by its
                    own forms, unshown (M8 step 0)
spike/study/        warm starts by hand, threads' bits and a solve's
                    allocations (M8 step 0)
spike/eq16/         what K(T) costs, and equation 16 by a fixed rule (M8 step 1)
spike/warm/         what a warm start must carry (M8 step 5)
spike/dwsim_activity/ DWSIM 9's activity-coefficient packages, and each
                    model's own liquid split by thermo (M6 step 0)
spike/seam/         the PT flash behind a phase-model interface: its bits
                    and its time against flash's (M6 step 0)
spike/thermoml/     what the ThermoML archive holds for M6's binaries
                    (M6 step 0)
spike/water/        IAPWS-95 under thermo's volume solvers and Psat, its
                    critical point, and DWSIM 9's water packages (M5a step 0);
                    trace/, every cubic answer's bits, before and after D7
                    (M5a step 2)
spike/transport/    DWSIM 9's transport of mixtures from its own code, what
                    ThermoML holds, the candidate methods against it,
                    ChemSep's water against IAPWS's, and IF97's two
                    equations on region 4's line (M5b step 0)
spike/chemsep/      ChemSep LITE 8.50's column solver by script: its cases
                    written from reflux's data, its examples re-solved, its
                    binary library read, its PR checked (M7 step 0)
spike/dwsim_column/ DWSIM 9's rigorous, absorption and shortcut columns,
                    headless (M7 step 0)
spike/column/       a Naphtali–Sandholm prototype through the phase seam,
                    against ChemSep's answer (M7 step 0)
spike/python_units/ ctypes callbacks on V's threads (the probe), a prototype
                    flowsheet handle and `python` unit timed from Python and
                    in V, and DWSIM 9's Python Script block (M10b step 0)
spike/m12/          Lee–Kesler–Plöcker's two forms by mpmath, PC-SAFT's volume
                    roots under thermo's solvers, which compounds each
                    parameter source covers, DWSIM 9's LKP, PC-SAFT and
                    envelope, thermo's PSRK (M12 step 0), and
                    pcsaft_floor.v, PC-SAFT's floor in T over every
                    compound of FeOS's files reflux carries (step 4)
spike/m16/          why FeOS's PC-SAFT is faster, petroleum correlations on
                    reflux's hydrocarbons, an extractor's and a closed loop's
                    prototypes, and an installer's window by NSIS (M16 step 0)
.v-version          the V commit CI builds
```

Units: **SI everywhere inside** (K, Pa, m³, mol, J). Conversion happens only
at the edges, i.e. input files and printed output.

## Status

**M0 (foundations), M1 (thermo core), M2 (component data), M3 (flash), M4
(the first flowsheet), M10a (thermo and the flash from Python), M9
(equations, kinetics and reactors), M8 (specifications, studies,
optimisation and fitting), M6 (activity models and liquid–liquid
equilibrium), M5a (water and steam), M5b (transport of mixtures, and
IF97 behind the flash), M7 (columns), M10b (flowsheets from Python), M12
(advanced thermodynamics), M14 (the application) and M15 (forms, examples and
downloads) are done.** The exit
reviews are at the ends of
[docs/m1-plan.md](docs/m1-plan.md), [docs/m2-plan.md](docs/m2-plan.md),
[docs/m3-plan.md](docs/m3-plan.md), [docs/m4-plan.md](docs/m4-plan.md),
[docs/m10a-plan.md](docs/m10a-plan.md), [docs/m9-plan.md](docs/m9-plan.md),
[docs/m8-plan.md](docs/m8-plan.md), [docs/m6-plan.md](docs/m6-plan.md),
[docs/m5-plan.md](docs/m5-plan.md), [docs/m5b-plan.md](docs/m5b-plan.md),
[docs/m7-plan.md](docs/m7-plan.md), [docs/m10b-plan.md](docs/m10b-plan.md),
[docs/m12-plan.md](docs/m12-plan.md), [docs/m14-plan.md](docs/m14-plan.md) and
[docs/m15-plan.md](docs/m15-plan.md).
What exists now:

- [x] Model contract built on the residual Helmholtz energy F(T, V, n), with
      first and second derivatives
- [x] Generic volume solver that works for non-cubic models; checked against
      cubic polynomial roots
- [x] Cubic EOS for mixtures (vdW, RK, SRK, PR) with exact critical
      constants and van der Waals mixing with kᵢⱼ
- [x] Per-component α functions: Soave, PRSV, Twu, Mathias–Copeman
- [x] Péneloux volume shift for any model
- [x] Fugacity coefficients and their T, P and composition derivatives;
      pure-component Psat
- [x] Residual and total H, S, G, U, A, Cp, Cv, speed of sound and
      Joule–Thomson coefficient, on a formation-enthalpy reference state
- [x] Ideal-gas Cp: polynomial and Aly–Lee (DIPPR 107)
- [x] Dense LU solver for the Newton flash to come
- [x] Agrees with Caleb Bell's `thermo` to 1e-9. PR's deviations from
      CoolProp's reference equation for n-butane are recorded and can't
      grow.
- [x] Proven callable from Python and NumPy on Windows and Linux (a spike;
      the real API is M10a)

And from M2:

- [x] The official ChemSep 8.50 database, vendored verbatim with its
      licence, checksums verified in CI
- [x] A strict importer to reflux's own TOML format: 642 compounds, with
      every defect repaired or reported
      ([data/components/CHANGES.md](data/components/CHANGES.md)), never
      fixed silently
- [x] 24 correlation forms (ChemSep's and DIPPR's), each with its value,
      derivative and both integrals, checked against mpmath and `chemicals`.
      Two rare forms aren't evaluated yet: ChemSep's eq. 200 for 5 vapour
      pressures, which fall back to Antoine, and DIPPR 124 for one liquid Cp.
- [x] Lookup by name, CAS number, InChIKey or alias, with suggestions for a
      miss. A directory of your own adds to or overrides the built-in data.
- [x] `db.fluid(.pr, ['methane', 'n-butane'])`: a working fluid, with kᵢⱼ
      from ChemSep's DECHEMA tables (and a report of where each came from)
      and optional Mathias–Copeman α. It reproduces M1's n-butane results
      with ChemSep's constants.
- [x] ChemSep checked against CoolProp for the 85 fluids both have. The
      typical deviations are 0.03% in Tc, 0.3% in ideal-gas Cp and 0.8% in
      vapour pressure, and none may grow.
- [x] Every correlation swept for sanity. What fails is listed, not hidden,
      in [docs/data-quality.md](docs/data-quality.md).

And from M3, for any `thermo.Model` (since M6 step 4, for any phase model,
with or without an F):

- [x] Michelsen's stability test, with Wilson's trials and a nearly pure
      phase of each component. It agrees with `thermo` and with brute-force
      scans on 513 states, near critical points included.
- [x] The PT flash. β and both compositions match `thermo`'s to 1e-8, and
      every split is verified: a phase that's itself unstable is reported
      as a third phase (`more_phases`), not returned.
- [x] Bubble and dew points with T or P given, and PH, PS, TV and UV
      flashes, pure components and narrow-boiling mixtures included.
      Each specification round-trips to its PT state to 1e-8.
- [x] Agrees with DWSIM 9 on 25 cases, with every difference traced to
      something in DWSIM itself: its rounded constants, its saturation of a
      pure component on a vapour-pressure correlation, its ideal mixing
      entropy.
- [x] 10,000 random mixtures of 2 to 10 database compounds, with zero
      unexplained failures; every answer checked from scratch
      ([docs/flash-robustness.md](docs/flash-robustness.md)).
- [x] Timed against `thermo` and DWSIM 9
      ([docs/benchmarks.md](docs/benchmarks.md)): faster than DWSIM on PT
      flashes (1.4–5.6×) and bubble points (3.9–10×), as fast on a binary's
      PH, and 2–4× slower on PH for 5 and 10 components. M4 step 9 made PH
      2–4 times faster: twice as fast as DWSIM's for the binary, a little
      faster for 5 components and a little slower for 10.
- [x] Every failure a typed error, never a panic and never an unproven
      answer.

And from M4, the first flowsheet:

- [x] `reflux solve plant.toml --json results.json --csv streams.csv`: a
      flowsheet from a TOML file with a unit on every number, every field
      checked, and a wrong one refused with its line and a suggestion
      ([docs/flowsheet-format.md](docs/flowsheet-format.md)). A stream table
      on the screen, and every stream, unit, balance and pass as JSON and CSV
      ([docs/report-format.md](docs/report-format.md)).
- [x] Units of measure read into SI by SP 811's exact definitions: 75 units,
      with Celsius, Fahrenheit and gauge pressure only ever explicit.
- [x] The mixer, splitter, valve, heater and cooler, pump, compressor,
      expander, flash drum and component separator, each closing its
      balances to 1e-10 and checked against physics that doesn't go through
      the flash: μ_JT, Cp, Clapeyron, ∫v dP.
- [x] A sequential-modular solver: Tarjan's blocks, Johnson's cycles, and the
      fewest tears found exactly (Gundersen and Hertzberg's nine graphs), then
      direct substitution, Wegstein or Broyden. No answer is returned until
      every unit and the whole flowsheet balance.
- [x] The reference flowsheet, a recycle with two drums, matches DWSIM 9 on
      DWSIM's constants, and every difference over the targets is reproduced
      from something in DWSIM: its pump's liquid density, its mixing entropy,
      its rounded constants.
- [x] It solves in 26 ms, against DWSIM's 0.56 s
      ([docs/benchmarks.md](docs/benchmarks.md)), and five golden flowsheets
      are solved again in every check.
- [x] A first release, v0.1.0, with a release gate
      ([CHANGELOG.md](CHANGELOG.md)).

And from M10a, thermo and the flash from Python
([docs/python.md](docs/python.md)):

- [x] A C API, [capi/reflux.h](capi/reflux.h): component data and fluids,
      properties, vapour pressures, stability and every flash, many points
      in a call, each with its own status. The library exports exactly the
      header's functions, on Windows and Linux.
- [x] A Python package over it, with `ctypes`: NumPy arrays in and out,
      broadcast by NumPy's rules, an input that's already contiguous
      `float64` never copied, and NaN with a status and its reason where a
      point has no answer.
- [x] The same numbers as the V API, bit for bit, checked in CI against a V
      program built with the library's compiler and flags.
- [x] Safe from many Python threads at once, with the serial answers bit for
      bit, memory flat over 100,000 calls, and seeded fuzzing of every
      function with no crash.
- [x] An exit script that draws a T–x–y diagram and a phase-fraction map
      with matplotlib. It found a PT-flash bug, now fixed.
- [x] A second release, v0.2.0, tagged on `main` after M10a's merge
      ([CHANGELOG.md](CHANGELOG.md)).

And from M9, equations, kinetics and reactors
([docs/kinetics.md](docs/kinetics.md)):

- [x] Every equation a user gives, a rate, a rate constant, an adsorption
      term or a conversion, read as an expression reflux understands, never
      as text: its names bound, every node's dimension checked, built-in
      constants at the 2019 SI's exact values (`R`, not a typed 8.314), and
      a correlation written as its source prints it, `(T in degC)`. Each
      writes itself back as text, Unicode and LaTeX, held against SymPy.
- [x] Compound units with SI prefixes and exact rational exponents,
      `kmol*bar^0.5/(kg*h)`, every M4 unit reading to M4's bits.
- [x] Expressions compiled onto a tape that allocates nothing and gives
      every derivative exactly, by one reverse sweep: Xu and Froment's three
      rates and their gradients in about 1 µs.
- [x] Reactions balanced by element and charge, with the balanced equation
      suggested; rate laws as data (power law, LHHW, Eley–Rideal, your own
      expression) with shared catalyst sites; K(T) from the Gibbs energies.
      Two papers' kinetics match mpmath to 9.4e-15.
- [x] `reflux kinetics check` finds what's wrong with a file's rates, and
      `explain` prints each rate's factors at a state. On the owner's DWSIM
      case it finds seven typed 8.314s, two denominators cut short and an
      overall K a factor of 0.20 off.
- [x] Gibbs minimisation by the RAND method, and the equilibrium over chosen
      reactions, on the ideal gas or a cubic, matching mpmath to 6e-13.
- [x] Two integrators, Dormand–Prince 5(4) and RODAS4, on the Test Set for
      IVP Solvers' stiff problems.
- [x] Five reactors as flowsheet units: Gibbs, equilibrium, conversion, CSTR
      and PFR or packed bed, isothermal, adiabatic or at a duty, each closing
      its elements and energy to 1e-10. The PFR carries the real gas and
      Ergun's drop on Wilke's viscosity.
- [x] Compared with DWSIM 9 reactor by reactor, every difference taken
      apart: the owner's reforming PFR is within 2.3e-10 of the exact answer
      of DWSIM's equations.
- [x] The owner's case in 28 ms against DWSIM's 10.7 s, and its 50-point
      study in 2.1 s against 11.7 minutes
      ([docs/benchmarks.md](docs/benchmarks.md)).
- [x] A third release, v0.3.0, tagged on `main` after M9's merge
      ([CHANGELOG.md](CHANGELOG.md)).

And from M8, specifications, studies, optimisation and fitting:

- [x] Every stream's and unit's variables in expressions, `product.T`,
      `product.n[CH4]`, `reactor.duty`, each with its dimension, and any
      number a feed or unit is given variable by its key,
      `unit.cooler.outlet_T`, the unit remade by its own maker.
- [x] Specs, `[spec.NAME]`: vary a number within bounds until an equation
      holds, met with the recycle's tears by Broyden, or by Brent alone,
      and checked again from the solution.
- [x] `reflux study`: one or two inputs over their values, each point
      solved, failed with its reason, or with an output that has no value
      saying why, never −∞; each point started from its neighbour's
      answer, and the same bits on any number of workers.
- [x] Each point's derivatives, held against closed forms: by differences of
      tight solves, each with an estimate of its error, and since M13 exact.
- [x] `reflux optimize`: an SQP written in V, on Goldfarb and Idnani's QP,
      with bounds, equations and inequalities over flowsheet variables.
      Every optimum's first-order conditions are checked, and 21 of Hock
      and Schittkowski's problems reach their published optima.
- [x] `reflux fit`: rate constants fitted to rate data on the tape's exact
      derivatives, and kᵢⱼ to bubble points, each constant with its 95%
      interval in the file's own form, and the fitted section written back.
      They match SciPy's fits, and the intervals cover the truth as often
      as they claim.
- [x] Compared with DWSIM 9's own forms, every difference explained: its
      Adjust, its optimiser, and the series reactions in its PFR.
- [x] The owner's 50-point study in 0.70 s on 2 workers against DWSIM's
      904 s, and the published reforming model in 13.4 ms a solve, from
      393, every answer keeping its bits
      ([docs/benchmarks.md](docs/benchmarks.md)).
- [x] A fourth release, v0.4.0, tagged on `main` after M8's merge
      ([CHANGELOG.md](CHANGELOG.md)).

And from M6, activity models and liquid–liquid equilibrium:

- [x] Wilson, NRTL, UNIQUAC and three UNIFACs on ChemSep's banks and
      tables, each with exact derivatives in T and composition; the UNIFAC
      tables' contradictions repaired and their typos corrected, every one
      reported ([docs/data-quality.md](docs/data-quality.md)).
- [x] A γ–φ fluid: the liquid by its activity coefficients, vapour
      pressures and Poynting term, its enthalpy from the same fugacities;
      the vapour the ideal gas or a cubic; Henry's law for gases above their
      critical point, by IAPWS's constants in water.
- [x] Every flash on it, behind one seam with the cubics, whose every
      answer kept its bits; azeotropes found.
- [x] Three phases, two liquids and a vapour, for any model, each phase
      shown stable, labelled vapour, liquid or liquid2.
- [x] Flowsheet format 4, an activity model's pairs as expressions with
      units, and the decanter; report format 4's model, each pair with its
      source.
- [x] Published data from NIST's ThermoML archive, each VLE set given the
      point test for Gibbs–Duhem consistency, and each model's deviations
      recorded.
- [x] NRTL's and UNIQUAC's pairs fitted to bubble points, matching SciPy's.
- [x] Compared with DWSIM 9's activity packages by state, every difference
      explained, four of them bugs of its own.
- [x] An NRTL flash in 75 µs, against 1.3 ms in thermo and 10.5 ms in DWSIM
      ([docs/benchmarks.md](docs/benchmarks.md)).
- [x] A fifth release, v0.5.0, to be tagged on `main` after M6's merge
      ([CHANGELOG.md](CHANGELOG.md)).

And from M5b, transport of mixtures and IF97 behind the flash:

- [x] Every phase's viscosity and thermal conductivity, and a liquid's
      surface tension, in the report (format 5), each from ChemSep's
      correlations by mixing rules with pressure corrections for dense
      gases and compressed liquids, or none with why: a value is always a
      correlation's, never an estimate standing in for one.
- [x] Methods chosen against 27 measured data sets from NIST's ThermoML
      archive, each method's deviations recorded with its alternatives':
      Lucas's dense-gas viscosity 2% to 6% on hydrocarbon gases to 32 MPa,
      where DWSIM's is 6% to 13%.
- [x] A liquid pair's Grunberg–Nissan G in the flowsheet file (format 5),
      as an expression in T, for the aqueous liquids no ideal rule fits.
- [x] Water's own transport (IAPWS's) for a stream of IAPWS-95 or IF97
      water.
- [x] IAPWS-IF97 behind every flash but TV and UV, region 4 its own
      saturation, in a flowsheet file and its Rankine cycle, a golden
      flowsheet within 4.9e-7 J/kg of IF97's own functions.
- [x] A phase's transport from C and Python, bit for bit the V API's.
- [x] DWSIM 9's transport reproduced from its own formulas state by state,
      every difference put down to its methods.
- [x] A phase's transport in 3 to 9 µs, 3 to 22 times DWSIM's own functions
      ([docs/benchmarks.md](docs/benchmarks.md)).
- [x] A seventh release, v0.7.0, to be tagged on `main` after M5b's merge
      ([CHANGELOG.md](CHANGELOG.md)).

And from M7, columns:

- [x] Distillation columns, absorbers and strippers, solved stage by stage
      on any phase model by inside-out and then Naphtali–Sandholm's Newton
      on the exact Jacobian, every answer checked from scratch; total,
      partial and mixed condensers, side draws and heaters.
- [x] A column's specs as equations with units over its names
      (`distillate.x[propane] = 0.95`, `reboiler.duty = 2 MW`), refused at
      their line when they don't bind.
- [x] A shortcut column: Fenske, Underwood, Gilliland and Kirkbride.
- [x] Columns in a flowsheet file (format 6) and its report (report format
      6), each unit on a model of its own if it likes, and a heat exchanger.
- [x] 1,200 seeded columns solved and classified, ChemSep LITE's outcomes
      on the same cases beside reflux's
      ([docs/column-robustness.md](docs/column-robustness.md)).
- [x] Compared with ChemSep LITE on reflux's models and 26 of its own
      examples, with the textbooks' printed columns, and with DWSIM 9's
      column, absorber, shortcut column, exchanger and the owner's CAT 1,
      by state, every difference explained or held.
- [x] A 20-stage column in 33.5 ms, against ChemSep's 46 ms and DWSIM's
      908 ms ([docs/benchmarks.md](docs/benchmarks.md)).
- [x] An eighth release, v0.8.0, to be tagged on `main` after M7's merge
      ([CHANGELOG.md](CHANGELOG.md)).

And from M10b, flowsheets from Python:

- [x] A flowsheet read from its file or built from Python objects
      (`fs.feed(...)`, `fs.add("heater", ...)`, each keyword the file's own
      key), solved cold or warm, its streams NumPy arrays and a pandas
      table, its failures exceptions carrying the command line's report.
- [x] Inputs changed by key, studies, optimisations and fits from Python,
      a file's own or a sweep defined in the script, on the command line's
      workers.
- [x] Units written in Python (`reflux.Unit`), NumPy and SciPy inside, their
      balances checked as any unit's, their exceptions the unit's failure
      with its traceback.
- [x] ABI 2: γ–φ fluids, IAPWS-95 and IF97 water, and a flash's second
      liquid from C and Python.
- [x] Every golden flowsheet's report from Python the command line's, byte
      for byte; the exit script builds M4's reference flowsheet in Python,
      sweeps its cooler and plots it
      ([python/examples/reference_flowsheet.py](python/examples/reference_flowsheet.py)).
- [x] A Python loop of warm solves over M4's reference flowsheet 1.07
      times the built-in study ([docs/benchmarks.md](docs/benchmarks.md)).
      Over a PFR, whose report carries its profile, 1.04 with
      `solve(report=False)`, the stream table without the report (1.75
      with it).
- [x] A ninth release, v0.9.0, to be tagged on `main` after M10b's merge
      ([CHANGELOG.md](CHANGELOG.md)).

And from M12, advanced thermodynamics:

- [x] Lee–Kesler–Plöcker as Lee and Kesler's own (T, P) form, their printed
      tables reproduced, with Plöcker's kᵢⱼ.
- [x] CPA and PC-SAFT with Wertheim's association, every derivative exact;
      PC-SAFT on Gross and Sadowski's and Esper et al.'s parameters, 356
      compounds; CPA on Kontogeorgis et al.'s.
- [x] The EoS/Gᴱ mixing rules: Huron–Vidal, MHV1, MHV2 and Wong–Sandler over
      any activity model, and PSRK on its own UNIFAC table.
- [x] Phase envelopes through the critical point, critical points by
      Heidemann and Khalil (every one a composition has), saturation lines,
      and P–x–y and T–x–y diagrams with their azeotropes, traced by
      arc-length continuation; `reflux envelope`.
- [x] Each model in a flowsheet file (format 8) and its report, from C and
      Python; four new golden flowsheets.
- [x] Against measured data (ThermoML's and five papers'), DWSIM 9's LKP,
      PC-SAFT and envelopes, and ThermoC's critical curves, every
      difference explained or held.
- [x] Each model's PT flash faster than DWSIM's same package
      ([docs/benchmarks.md](docs/benchmarks.md)).
- [x] A tenth release, v0.10.0, tagged on `main` after M12's merge
      ([CHANGELOG.md](CHANGELOG.md)).

And from M14, the application ([docs/ui.md](docs/ui.md)):

- [x] `reflux serve`: JSON-RPC 2.0 over stdio with the Language Server
      Protocol's editor methods, every method in
      [docs/service.md](docs/service.md); diagnostics at their bytes,
      semantic tokens, hover, completion and definitions; every run the
      command line has, with progress and cancelling; edits as text edits
      that keep every other byte of the file.
- [x] A window for Windows and Linux (Tauri 2, Svelte 5, Monaco): the
      model tree, the diagram (ISO 10628's symbols, routed lines, an
      automatic layout, the layout kept in the file as format 9's
      `[diagram]`), the text, the basis editors (components, models,
      reactions, units of measure), the stream table, convergence, messages,
      studies' and fits' results, and plots exported as SVG, PNG and CSV.
- [x] Everything from a script: each action the window takes is a text edit
      or a run whose answer is its command's `--json`, byte for byte
      (`ui/parity.json`).
- [x] Installers built in CI: NSIS for Windows, an AppImage and a `.deb`
      for Linux, each with reflux and its data.
- [x] Timed on the release build, and beside DWSIM's application on the
      same laptop ([docs/benchmarks.md](docs/benchmarks.md)).
- [x] An eleventh release, v0.11.0 ([CHANGELOG.md](CHANGELOG.md)).

And from M15:

- [x] Forms for specifications, studies and optimisations: what to vary
      chosen from the file's own numbers, what to meet or report picked or
      typed, with its value at the last solve.
- [x] A start page with the recent flowsheets drawn, twenty-five worked
      examples ([examples/](examples/README.md)), and six themes, two of them
      high contrast.
- [x] The command line as a download that runs from its own folder, and wheels
      for Python with the data inside, each built and tried in CI on machines
      without reflux, V or a C compiler ([docs/install.md](docs/install.md)).
- [x] V at 0.5.3, no answer moved by it, and every CI job under 45 minutes.
- [x] A twelfth release, v0.12.0 ([CHANGELOG.md](CHANGELOG.md)).

And from M13, whole flowsheets by Newton's method, reconciliation and runs
through time:

- [x] Every unit's exact derivatives, carried through a whole flowsheet: a
      recycle and its specifications solved by Newton's method
      (`method = "newton"`), an ammonia loop in 5 passes where the default takes
      52; a study's sensitivities and an optimisation's gradients exact.
- [x] `reflux reconcile`: a plant's readings, each with its error, against the
      flowsheet they come from. The nearest flowsheet to them all, an interval
      for each number, whether they agree, and which instrument is out.
- [x] `reflux dynamic`: flash drums, tanks and stirred reactors that fill, empty,
      heat and react, with valves by IEC 60534 and PID controllers, held against
      closed forms, a published paper's vessels and DWSIM's.
- [x] All of it in the application, with controllers on the diagram and any moment
      of a run shown in it, and from Python, where a unit of your own may give
      its derivatives.
- [x] A thirteenth release, v0.13.0 ([CHANGELOG.md](CHANGELOG.md)).

M11 (CAPE-OPEN and FMI) comes next.

## Roadmap

The full roadmap is in [docs/roadmap.md](docs/roadmap.md). It covers
milestones with exit criteria, headless testing, C numeric backends and
how they get replaced, and CAPE-OPEN / FMI interop. The critical path:

**M0** foundations ✓ → **M1** thermo core ✓ → **M2** component data
(ChemSep) ✓ → **M3** flash ✓ → **M4** first flowsheet, compared with DWSIM 9
✓ → **M10a** thermo and flash from Python ✓. **M9** equations, kinetics and
reactors ✓, **M8** specifications, studies and optimisation ✓, **M6**
activity models and liquid–liquid equilibrium ✓, **M5a** water and steam ✓,
**M5b** transport of mixtures ✓, **M7** columns ✓ and **M10b** flowsheets
from Python ✓ build on M4, **M12** advanced thermodynamics ✓ on M3,
**M14** the application ✓ on M10b, and **M15** forms, examples and downloads ✓
on M14. **M13** Newton on whole flowsheets, reconciliation and runs through
time ✓ builds on them all, and **M11** CAPE-OPEN and FMI follows.

## Development

```bash
v run tools/check.vsh            # what CI runs, with tcc (fast)
```

```bash
v run tools/check.vsh -cc gcc    # also builds and runs an optimised -prod binary
```

```bash
v run tools/affected.vsh         # only what a change since main can reach: its tests, fmt, vet, the build
```

CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs the same
script on Windows and Linux, with tcc and with gcc. It uses the V commit
pinned in [.v-version](.v-version), built by
[.github/actions/setup-v](.github/actions/setup-v/action.yml). After `v up`,
put the new commit there so CI and your machine stay on the same V. Its
`ui` job checks the application's frontend, and its `package` job runs
the browser tests, builds the installers (NSIS on Windows, an AppImage and
a `.deb` on Linux), and installs each where reflux never was, solving the
reference flowsheet with what it installed. Its `downloads` jobs do the same for
the command line's archives and the Python wheels, Linux's built in PyPA's
manylinux image.

Releases are tags on `main`, `vX.Y.Z`, with their downloads on GitHub
([docs/install.md](docs/install.md)); from the source, build one with
`v -prod -cc gcc -o reflux .`. [CHANGELOG.md](CHANGELOG.md) has each release,
what the version numbers promise, and how a release is made:
`v run tools/release.vsh` refuses until everything holds, then prints the tag
commands.

## Property data

The plan is ChemSep's pure-component database as the main source. It's what
DWSIM uses, so results can be compared number for number. The `chemicals` /
`thermo` Python libraries and CoolProp serve as references to check against
in tests, and NIST data is for spot checks. Commercial databanks (DIPPR,
DDB) can't be redistributed.

## Exercises

These are left for you to do while learning V. Each is small. (Earlier
exercises, the Twu α and residual H and S, are now part of M1.)

1. **Boston–Mathias α.** Boston & Mathias (1980) replace the Soave form
   above Tc with an exponential that stays positive. Add it as a new `Alpha`
   variant. The compiler will list every `match` that needs a branch, and
   [thermo/alpha_test.v](thermo/alpha_test.v) shows what to check: α(1) = 1,
   α′ and α″ against finite differences, and continuity with Soave at
   Tr = 1.
2. **Second virial coefficient.** Write
   `fn second_virial(m Model, t f64) f64` for a pure component, using
   B = lim_(V→∞) V·F/n² (evaluate at a very large V). Then check something
   step 4 found: at zero pressure the Joule–Thomson coefficient tends to
   (T·dB/dT − B)/Cp⁰, not to zero.
3. **Benchmark.** Time one million `solve_tp` calls under tcc, then under
   `v -prod -cc gcc`. Compare the same loop written in Go.
