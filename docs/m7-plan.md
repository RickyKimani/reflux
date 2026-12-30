# M7 plan — columns

M7 gives reflux the unit that a plant's separation section is built from:
- "Split benzene from toluene in 20 stages at a reflux ratio of 2, and give
  me every stage's T, flows and compositions."
- "How many stages, and what reflux, for 99.5% propylene? Fenske, Underwood
  and Gilliland first, then the rigorous column."
- "Absorb acetone from air into water, then strip it back out."
- "Distil Tutorial 2's methanol from its water on NRTL, with the reactor
  before it on Peng–Robinson."
- "Separate water and 1-butanol across their heteroazeotrope with two
  columns, a decanter and a recycle."

It's the roadmap's M7 (G4), built on M4's flowsheet and on M6's γ–φ
liquids, stability test and decanter. The roadmap's graph puts M13 after it.
Every flowsheet the owner's course builds ends in a column after its
reactor, and columns are where DWSIM fails most often, frequently without
saying so. As with M1 to M6, the plan comes first: research, then exit
criteria, decisions and steps. The roadmap entry is in
[roadmap.md](roadmap.md).

Status: **approved** on 2026-11-26, as drafted, every decision as written.
**M5 came first,** as the owner wanted: M5a merged in PR #10 and was
released as v0.6.0, and M5b merged in PRs #11 and #12 on 2026-11-28, its
0.7.0 not yet tagged. M7 begins on a branch from `main` (2026-11-28).
M5b took file format 5, report format 5 and 0.7.0, so D14, D15 and D22 are
amended after its merge: format 6, report format 6 and v0.8.0, nothing else
changing ("With M5"), approved on 2026-11-28. The research below ran for
the draft. That includes ChemSep's solver, run by script on four of its
examples. **Step 0 is done** on branch `m7-columns` (2026-11-28). It amends D7, D8, D13 and criteria 4 and 5, approved on 2026-11-28
(step 0's write-up has the evidence). **Bundle A (steps 1 to 3) is done:** its tests, `v fmt -verify` and `v vet`,
with no full check. **Bundle B (steps 4 to 7) is done,** and amends D6, D7, D8,
D10 and criterion 3, approved on 2026-11-29: each amendment is in the
table, and its step's write-up says why. Its full tcc check passed (155
test files of reflux's own, and 287 of the two worktrees inside the tree;
fmt, vet, the build and the smoke runs). Steps 0 to 7 are committed at
`ef65407` and pushed (2026-11-29).

**Settled by the approval,** each as the draft recommended:
- D1's scope is the full M7, not the shorter one. Models per unit (D16) and
  the heat exchanger (D17) come in.
- D18's splitter takes an outlet's flow, `flows = { recycle = "3 mol/s" }`.
- D6 stands: general sparse matrices move to M13, and step 17 amends the
  roadmap.
- Bundle A's skipped full check is allowed.

## Goal

- **A shortcut column** (G4): Fenske's minimum stages, Underwood's minimum
  reflux, Gilliland's stages at a reflux, Kirkbride's feed stage, and the
  non-keys' distribution. It's a design tool and a column's first guess.
- **A rigorous equilibrium-stage column** (G4):
  - any number of feeds, side draws and side heaters;
  - a total, partial or no condenser, and a partial or no reboiler;
  - a pressure profile;
  - any phase model the flowsheet has: a cubic, or γ–φ with Henry's law.
- **Solved by inside-out, finished by Naphtali–Sandholm.** The finish is
  Newton's method on the whole MESH system, with every derivative taken
  exactly through M6's phase seam. Its Jacobian is block tridiagonal, which
  is the first of B3's sparse algebra.
- **Specifications as equations** (A9): reflux or boilup ratio, a product's
  flow, purity or recovery, a duty, a stage's T. There are as many as the
  column has degrees of freedom. Each is typed with units, met, and checked
  from the solution.
- **Absorbers and strippers,** reboiled absorbers and refluxed strippers.
  These are the same column with different ends.
- **An answer only once it's shown to be right.**
  - Every stage's balances and equilibrium are checked from scratch.
  - Every stage's liquid is shown stable. A liquid that would split is
    refused, since three-phase columns come later.
  - A failure says how far the solver got.
- **In the flowsheet:**
  - format 6's `column` and `shortcut_column`;
  - warm starts in recycles and studies;
  - M8's studies, specs and optimisations over a column's inputs;
  - report format 6, with each column's stage profile.
- **Against independent references:**
  - mpmath, exactly, on idealised models;
  - ChemSep LITE by script: an independent column code on the same data;
  - textbook examples;
  - DWSIM 9.
- **Robustness reported** across a seeded set of columns and specs, in
  `docs/column-robustness.md`, as M3's flash sweep is.
- **Three pieces carried here,** each a decision for the owner:
  - **models per unit** (D16): M6 deferred it, "a decision to raise by M7";
  - **a two-stream heat exchanger** (D17, G2): M9's D14 left it with no
    milestone;
  - **CAT 1** (D18): the owner's word was "in the next milestone".

## What the research found

**What M7 builds on:**
- **Every derivative a stage needs is already exact.**
  - A `thermo.PhaseModel` gives a phase at (T, P, n) with ln φᵢ, and
    `LnPhiDerivs` gives its T, P and n·∂/∂nⱼ derivatives.
  - `Fluid` adds the ideal gas. A phase's H and Cp come from that, and so
    do the partial molar enthalpies:
    h̄ᵢ = hᵢⁱᵍ(T) − RT²(∂ln φᵢ/∂T)_P,n.
  - So each equilibrium row's derivatives in T and the flows follow from ln
    φ's. Each energy row's follow from Cp and h̄ᵢ.
  - An activity model's ∂ln φ can refuse, with its reason (M6). A column
    then refuses with that reason.
- **`flash.stability`** is Michelsen's test, from scratch. It checks each
  stage's liquid. **`flash.pvf`** gives bubble and dew points for a start,
  and PT and PH give the feeds and products.
- **`numeric`** has dense LU, `newton`, `broyden` and `minimize`, all
  taking interfaces, never closures. It has no block or sparse solver.
- **`flowsheet`:**
  - A `Unit` is `calculate(fluid, inlets) !Outcome`. An `Outcome` carries
    a `profile` (M9's reactors) and `warnings`.
  - A `Maker` per unit type lets `columns` add its units without
    `flowsheet` importing it (M4's D1).
  - `Warm` lets a unit start from its last answer (M8's D6).
  - Specs vary any input a maker reads (M8's D4).
  - There is one fluid per flowsheet (`Loaded.fluid`), and every unit
    calculates with it.
- **`expr` and the tape** give equations over named variables with exact
  derivatives. M8's specs and M9's rates already use them.

**ChemSep LITE 8.50** (installed at `%LOCALAPPDATA%\ChemSepL8v50`). It is
Kooijman and Taylor's column simulator. reflux's component data, kᵢⱼ and
activity banks already come from its files.
- **Its solver runs from a script.** `bin\gf-col2.exe CASE.sep` reads a
  case, solves it and writes the results into the same file, with no
  window. `run.bat`'s comments describe this call: it is the program the
  GUI itself runs.
  - With its paths pointed at this install, Seader and Henley's absorber
    (Example 10.39: 8 stages, 6 components, PR) solved in 3 Newton
    iterations. It reproduced the shipped results digit for digit.
  - At a tolerance of 1e-12 it converged three more:
    - the depropanizer (PR) in 8 iterations;
    - Wankat's ethanol–water (UNIFAC) in 9;
    - Seader and Henley's homogeneous azeotropic distillation (Example
      11.6, UNIFAC) in 11.

    Each solve took 2 to 8 ms, or 0.3 to 0.4 s with the program's start and
    its file I/O.
  - Its method is Newton's on the whole MESH system (its "Newton's method"
    option), as Naphtali and Sandholm's is.
  - **Its precision:** results carry 10 significant figures in compositions
    and 14 in products and duties. The profile table prints stage T to
    0.01 K, so step 0 finds where the full T is.
- **It ships 48 example cases.** 43 hold their solved profiles: stage T, P,
  flows, x, y, K-values, enthalpies and duties. 8 are rate-based. The
  equilibrium ones include:
  - absorbers and strippers:
    - Seader and Henley's absorber (Example 10.39) and reboiled stripper
      (Example 10.41);
    - Holland's reboiled absorber (Example 4.4);
    - an acetone absorber on NRTL with Henry's law;
  - simple distillations: a propylene–propane splitter (Seader and Henley,
    Example 1.12, PR), a depropanizer, and Wankat's binaries;
  - extractive and azeotropic distillation on UNIFAC (Seader and Henley,
    Examples 11.4 and 11.6);
  - complex columns with side streams;
  - total-reflux columns, from FRI's test runs 625 and 628.

  Each file names its book, example and page in a note.
- **Its models:**
  - K-values by an equation of state (PR, SRK and others), or by
    "DECHEMA": an activity model with an ideal-gas vapour and Antoine's
    vapour pressure;
  - enthalpies by "Ideal", "Excess" or the equation of state;
  - kᵢⱼ from its library, with a missing pair estimated by a correlation,
    which is an option.

  So a case can be set to reflux's own models: PR with `pr.ipd`'s kᵢⱼ, a
  missing pair zero, and the equation of state's enthalpies. reflux's
  component files carry ChemSep's Antoine constants too (eq. 10). Its
  "DECHEMA" model is then reflux's γ–φ with an ideal gas, no Poynting term,
  and Antoine's Pˢᵃᵗ, if a file can ask for Antoine's (D13).
- **Its limits:** 40 components, 300 stages, 10 feeds, 10 side streams and
  5 pumparounds (`bin\chemsep.lim`).

**DWSIM 9.0.5**, from the names in its library. Step 0 drove it: three of
the five solvers below can be chosen, and its write-up has the rest.
- A `RigorousColumn` with five solvers:
  - Wang–Henke bubble point, and a modified version;
  - Burningham–Otto sum rates;
  - Naphtali–Sandholm simultaneous correction (`NewtonRaphson.vb`);
  - Tomich's.

  It also has a hook for an external solver, and no inside-out. Its
  distillation and absorption columns are built on it.
- A `ShortcutColumn` (Fenske–Underwood–Gilliland).
- **Step 0 finds out:**
  - whether a script can build and solve each column, as M4 to M9 drove
    its other units with `Automation3`;
  - its specs, and its feed-stage convention;
  - its Gilliland correlation;
  - how it reports a failed column. M4 found its units fail silently.

**The methods** (Seader, Henley and Roper, chapters 9 and 10, present them
all):
- **Shortcut:**
  - Fenske (1932) gives the minimum stages, at total reflux;
  - Underwood (1948) gives the minimum reflux, from the roots θ of
    Σ αᵢzᵢ/(αᵢ − θ) = 1 − q, one root between each adjacent pair of the
    distributed components' α;
  - Gilliland (1940) gives the stages at a reflux, as fitted by Molokanov
    et al. (1972);
  - Kirkbride (1944) gives the feed stage;
  - the non-keys distribute by Fenske at total reflux.
- **MESH** (Wang and Henke, 1966): each stage's material balances,
  equilibrium, summations and heat balance.
  - **Tearing methods** solve them in parts: the bubble-point method for
    narrow-boiling mixtures, and sum rates (Burningham and Otto, 1967) for
    absorbers. Each solves a component's balances by Thomas's tridiagonal
    algorithm.
  - **Simultaneous correction** (Naphtali and Sandholm, 1971) is Newton's
    method on every equation at once.
    - The variables are grouped by stage, which makes the Jacobian block
      tridiagonal, with blocks of 2C + 1. Block Thomas solves it.
    - It converges quadratically near a solution, and needs a start.
  - **Inside-out** (Boston and Sullivan, 1974; Russell, 1983; Jelinek, 1988)
    has two loops.
    - The inner loop solves MESH on simple models: ln Kᵢ = ln αᵢ + ln K_b(T)
      on each stage, and enthalpy departures linear in T. Its variables are
      the stripping factors, ln(K_b V/L).
    - The outer loop fits those simple models again from the rigorous
      thermodynamics.
    - It is fast and robust on hydrocarbons, and the default in Aspen's
      RadFrac and in HYSYS. It is weaker where α depends strongly on the
      composition.
- **Robustness:**
  - homotopy continuation for hard columns (Wayburn and Seader, 1987);
  - multiple steady states, even in ideal columns with mass or volume
    specs (Jacobsen and Skogestad, 1991);
  - a cubic's missing root on a stage while iterating, and the
    pseudo-roots that cover it (Mathias, Boston and Watanabe, 1984).
- **Kremser** (1930): an absorber's closed form at constant absorption
  factors.

## Exit criteria

All checked by tests in CI, as before.

1. **The shortcut column is right.**
   - N_min, R_min, N at a reflux by Molokanov's fit of Gilliland, the feed
     stage by Kirkbride, and the non-keys' distribution match mpmath's at
     40 digits from the same α's, to 1e-13. R_min takes every Underwood
     root between the distributed components' α.
   - Textbook FUG examples, from the K-values each book prints, give its
     N_min, R_min and N to the printed digits.
   - Against DWSIM's shortcut column, by state, every difference explained.
2. **Every column answer is shown right,** checked from scratch and not
   through the solver's own residuals:
   - each stage's component and energy balances, and the whole column's,
     to 1e-10 of the flows through it;
   - each stage's equilibrium: its vapour's and liquid's ln fᵢ, from the
     phase model called afresh, equal to 1e-10;
   - each spec met, to 1e-10 of its scale;
   - each stage's liquid stable by M3's tangent-plane test. A liquid that
     would split is refused, naming the stage;
   - each product the state of its stage's phase.

   A failure is a typed error with how far the solver got (the method, the
   iteration, the worst residual and where it is), never a plausible answer.
3. **Exact references.** On idealised models, the column's profiles match
   mpmath's solution of the same MESH equations at 40 digits, to 1e-12:
   constant relative volatility with constant molar overflow, and constant
   K for absorbers. The Kremser equation and Fenske's N_min follow as
   checks.

   **Amended in step 4,** approved on 2026-11-29: to 1e-12, or 100ε times
   the largest flow over the feeds' where that's larger. Near total reflux
   (R = 1e5) the products are differences of flows R times theirs,
   D = V₁ − L₀, so every variable's rounding is that much more: 1.1e-9
   there, where the column and mpmath agree to 3.2e-10. The other six
   agree to 5.6e-15.
4. **Against ChemSep LITE 8.50, by script.**
   - **On reflux's own models:** PR and SRK with `pr.ipd`'s and
     `srk.ipd`'s kᵢⱼ and the equation of state's enthalpies, and γ–φ with
     an ideal gas and Antoine's Pˢᵃᵗ (D13). Both programs solve to 1e-12 and
     agree in every stage's T, flows and compositions, to a tolerance that
     step 0 measures and justifies from ChemSep's printed digits.
   - **Its examples on their own settings,** by state, every difference
     explained.

   **Amended in step 0,** approved on 2026-11-28:
   - **ChemSep's data is its binary library's,** whose correlations carry
     digits the XML lacks. So each case's compounds reach reflux with the
     library's own numbers, as component files in `components.open`'s extra
     directory, written by `tools/gen_m7_chemsep.py`.
   - **The K-values alone:** ChemSep's enthalpy "None" (constant molar
     overflow), against reflux's column given the same overflow in a test
     (how is step 13's). Every stage's T agrees to 1e-6 K and every x to
     1e-8. Step 0 measured 1.1e-7 K and 8.7e-10 on a PR depropanizer, the
     level of ChemSep's ln φ, which is PR's to 1e-8.
   - **With the equation of state's enthalpies,** by state, every
     difference explained. Step 0 measured 3.4e-5 K and 6.6e-7 in x, from
     ChemSep's enthalpy, which step 13 pins down.
   - **A γ–φ case compares its K-values alone,** since ChemSep's DECHEMA
     liquid enthalpy subtracts its ΔHvap correlation, where reflux's comes
     from Pˢᵃᵗ. Its Pˢᵃᵗ is the component's own correlation, which ChemSep's
     DECHEMA takes too, not Antoine's (D13, dropped).

   **Amended in step 13,** approved on 2026-12-01: its examples on their
   own settings are those that are equilibrium columns on models reflux
   has, each read into reflux from its file. Each is compared three ways.
   - **On its K values alone** (enthalpy None, the vapour pressure's T
     correlation) to the bounds above, or each excess held as a number that
     can't grow.
   - **On its own settings, with the library's vapour pressure and
     ideal-gas Cp,** where the file takes Antoine's or a polynomial, so
     that what's left is the enthalpy model: a cubic's to the bounds above,
     a γ–φ example's held as a number that can't grow, explained once for
     ChemSep's DECHEMA enthalpy model, not difference by difference.
   - Each example not modelled, or that reflux refuses, is listed with why.
5. **Textbook examples are reproduced.** Those ChemSep's files set up, each
   with the book's printed answers recorded against reflux's, deviations
   that can't grow:
   - Seader and Henley's absorber (10.39), reboiled stripper (10.41) and
     propylene–propane splitter (1.12);
   - their extractive (11.4) and homogeneous azeotropic (11.6)
     distillations;
   - Holland's reboiled absorber (4.4);
   - Wankat's ethanol–water (4.3).

   **Amended in step 0,** approved on 2026-11-28: the owner's copies are
   Seader, Henley and Roper's 3rd edition and Wankat's 3rd edition, with no
   Holland. ChemSep's Seader files cite two exercises (10.39 and 10.41) and
   a chapter 1 figure (1.12), none of which prints a solved column. So the
   reproduced examples are those that print their answers:
   - Seader's 10.2 (bubble point), 10.4 (sum rates, an absorber), 10.8
     (Newton, a reboiled absorber) and 10.9 (inside-out, SRK);
   - Seader's 11.4 and 11.6, as the book prints them;
   - Wankat's 4-3 (a stage count).

   ChemSep's exercise files, and Holland's 4.4 (from its shipped results),
   stay as criterion 4's examples on their own settings.

   **Amended in step 13,** approved on 2026-12-01: Seader's 10.4 and 10.8
   are out of M7. Both run on an "absorbent oil" that is a pseudo-component,
   a petroleum fraction given by its boiling point and gravity, which
   reflux hasn't; the roadmap puts pseudo-components after M7 (D6), and the
   two examples go with them.
6. **Against DWSIM 9 on a reference column:** a distillation column and an
   absorber, by state, every difference explained. M3 found DWSIM's PR
   differences, and M6 its activity packages' enthalpies. Its failures are
   recorded.
7. **Robustness is reported.**
   - The set: at least 1,000 seeded columns:
     - cubic hydrocarbons, γ–φ polar mixtures, and absorbers with Henry's-law
       gases;
     - 3 to 80 stages, the feed on any stage;
     - spec pairs (D, R), (B, boilup ratio), (R, purity) and (recovery,
       recovery).
   - Every answer is verified by criterion 2, and every failure classified,
     in `docs/column-robustness.md`.
   - No failure is unexplained on (D, R) and (B, boilup ratio), which are
     feasible by construction. On the other pairs, each refusal has its
     reason.
   - ChemSep's convergence on the same cases, where it can model them, is
     recorded beside reflux's.

   **Amended in step 12,** approved on 2026-12-01: the unexplained failures
   on (D, R) and (B, boilup ratio) are held as a number that can't grow,
   each listed in `docs/column-robustness.md` with how far the solver got,
   in place of none. 47 of the 1,200 are on those pairs (and one absorber),
   after step 12's solver work and D8's second start. The pairs are
   feasible by construction in their flows only: continuation from constant
   molar overflow (step 12) failed for 41 of the 48 at constant molar
   overflow itself, on their phase behaviour (stages with no bubble point,
   blocks singular near the trivial solution, a liquid that would split),
   and stopped part-way in the heat effects for the other 7. Two (360, 703)
   converge from ChemSep's answers, so reflux misses answers that exist.
   `columns/robustness/robustness_test.v` holds the committed report's count.
8. **Specs are equations.**
   - Any of these, as many as the column's degrees of freedom: reflux
     ratio, boilup ratio, a product's flow, a component's mole fraction,
     flow or recovery in a product, a duty, a stage's T.
   - Each is typed as an equation with units (A9). It is refused at its line
     when it doesn't bind, has the wrong dimension, or the count is wrong.
   - Each is met, and checked from the solution.
9. **Absorbers and strippers.** Absorbers, strippers, reboiled absorbers and
   refluxed strippers all solve, ChemSep's acetone absorber on NRTL with
   Henry's law among them.
10. **Files, reports and the flowsheet.**
    - Format 6 has the `column` and `shortcut_column`, and D16 to D18's
      pieces as approved (D14 as amended after M5b's merge).
    - Report format 6 gives each column's profile (D15 as amended).
    - A column warm-starts in a recycle and along a study.
    - M8's studies, specs and optimisations vary a column's inputs.
    - Reference flowsheets with golden reports:
      - a two-column train;
      - water and 1-butanol with a decanter and a recycle;
      - methanol and water after Tutorial 2's reactor;
      - CAT 1 (D18).
11. **Models per unit** (if D16 stands).
    - A flowsheet with a PR reactor and an NRTL column solves.
    - Each crossing's enthalpy jump is reported, and the whole flowsheet's
      energy balance closes with the jumps counted.
    - Every M4 to M9 golden report keeps its bits.
12. **The heat exchanger** (if D17 stands).
    - Every spec kind is met.
    - No answer has an internal temperature cross, checked along both sides'
      H–T curves.
    - Single-phase constant-Cp cases match ε–NTU's closed form by mpmath.
    - Against DWSIM's exchanger, by state.
13. **Speed is measured:**
    - column solves against ChemSep's and DWSIM's;
    - a 50-point study over a column's reflux ratio against DWSIM's
      sensitivity form.

    These are recorded, with no target.
14. CI is green. The docs are updated: README, roadmap, design notes, the
    file and report formats, `testdata/README.md` and the V notes. The
    release is made (D22).

## Decisions

| # | Decision | Choice | Why |
|---|---|---|---|
| D1 | Scope | One milestone: the roadmap's M7, with three pieces carried here, each the owner's call:<br>- **models per unit** (D16);<br>- **the heat exchanger** (D17);<br>- **CAT 1** (D18).<br><br>**A shorter M7,** if the owner wants one: D16 and D17 go to a later milestone, steps 9 and 10 with them, and the methanol flowsheet waits for D16.<br><br>**Not in it** (see "Not in M7"):<br>- three-phase stages, and rate-based columns;<br>- Murphree efficiencies;<br>- pumparounds, side strippers and interconnected columns;<br>- reactive distillation;<br>- tray sizing and hydraulics, which M5b's transport now makes possible: later;<br>- total-reflux operation;<br>- petroleum fractions (the roadmap's track D, item D6). | Columns are the milestone. The three pieces are what the owner's plants need beside a column: the methanol plant mixes models, preheat trains need exchangers, and CAT 1 was promised to the next plan. |
| D2 | Where it lives | <br>- **A new module, `columns`:** the shortcut column, the stage model and its MESH, inside-out, Naphtali–Sandholm, the check, and the makers. It sits over `thermo`, `flash`, `numeric`, `expr` and `flowsheet`.<br>- **`numeric`:** the block-tridiagonal LU (D6).<br>- **`components`:** nothing since step 0, which dropped D13 (a γ–φ fluid's choice of vapour pressure).<br>- **`flowsheet`:** format 6, report format 6 (D14 and D15 as amended), models per unit (D16), the heat exchanger (D17) and the splitter's flow (D18).<br>- **`reactors`:** the conversion reactor's warning (D18).<br>- **`main`:** gives `flowsheet.load` the column makers, as it gives the reactors'.<br><br>vlib has no module named `columns`. | A column is a unit family, as the reactors are, so it goes in a module of its own with its makers (M4's D1). `flowsheet` needn't import it. |
| D3 | The stage | <br>- **Equilibrium stages, numbered from the top.** The condenser is stage 1 and the reboiler stage N, when the column has them, as in ChemSep and Aspen.<br>- **Each stage** has a pressure, and its vapour and liquid are in equilibrium by the fluid's phase model: the vapour-like phase for the vapour, the liquid-like one for the liquid (a γ–φ liquid by its γ).<br>- **A feed enters its stage whole,** with its enthalpy, in any phase. A feed above its stage's pressure is let down at its enthalpy. One below it is taken the same way, with a warning, since it couldn't flow in.<br>- **A side draw** takes a stage's liquid or vapour, by rate or as a fraction.<br>- **A side heater or cooler** gives a stage a duty.<br>- **Pressure:** the top's, and a drop per stage or the bottom's, linear between them. The condenser's pressure is its own.<br><br>Two phases per stage: a liquid that would split is refused (D9). | It's the textbook MESH stage (Seader and Henley), and ChemSep's and Aspen's numbering, so their examples read across. A feed's enthalpy is what its energy balance needs, at any pressure. |
| D4 | The shortcut column | **Design:**<br>- **Inputs:** the light and heavy keys with their recoveries in the distillate; R/R_min (or R); the pressure; a total or partial condenser.<br>- **Outputs:** N_min by Fenske, R_min by Underwood (every root between distributed components' α), N by Molokanov et al.'s fit of Gilliland, the feed stage by Kirkbride, and the non-keys' distribution by Fenske.<br>- **The α's** are the geometric mean of their values at the distillate's dew point (or bubble point) and the bottoms' bubble point. They are iterated with the distribution until it stops moving.<br>- **The duties** come from the fluid's enthalpies at the products' states: the condenser condenses (R + 1)D of the top vapour, and the reboiler closes the balance.<br>- **Its outlets** are the distillate and the bottoms, at their bubble points (or dew point, for a partial condenser's vapour).<br><br>A key that doesn't distribute as given, or R below R_min, is refused, saying why. | The classic FUG, as DWSIM's shortcut column and every textbook have it. Molokanov's fit is smooth and has the right limits (Y → 1 as X → 0, Y → 0 as X → 1), which Eduljee's doesn't. |
| D5 | MESH and the variables | Naphtali and Sandholm's form:<br>- **Variables:** each stage's component flows lᵢⱼ and vᵢⱼ, and its Tⱼ: 2C + 1 per stage.<br>- **Equilibrium** in logarithms: ln(vᵢⱼ/Vⱼ) + ln φᵢⱼᵛ − ln(lᵢⱼ/Lⱼ) − ln φᵢⱼᴸ = 0, which holds a trace component as well as a major one.<br>- **Balances:** each component's, and each stage's energy, scaled by the enthalpy flowing through it.<br>- **Specs** take the place of the condenser's and reboiler's energy balances, their duties becoming results.<br>- **A component in no feed** is left out, as the flash leaves out z = 0, and reported with zero flows. | Component flows make every balance linear. The logarithmic equilibrium row is what ln φ already is. With every derivative exact, Newton is quadratic to rounding, which criterion 2's 1e-10 needs. |
| D6 | Linear algebra | **The Jacobian is block tridiagonal,** each block (2C + 1)². It is factored by block LU (block Thomas), with partial pivoting inside each diagonal block. A spec on a product sits in its stage's rows, and a side draw's equation is within the band. Each factorization's growth is reported, and a singular block names its stage.<br><br>**General sparse matrices** (B3's CSR/CSC, Jacobians by coloured differences, KLU) **move to M13,** whose whole flowsheet's Jacobian needs them. The roadmap is amended to say so. Pumparounds and interconnected columns, which leave the band, come after M7 with them.<br><br>**Amended in step 4,** approved on 2026-11-29:<br>- **The system is bordered.** The duties, a total or mixed condenser's s and each free draw's ratio are the border's unknowns; a total condenser's energy balance and the specs are its rows. The stages' rows in their variables stay block tridiagonal, every block 2C + 1, factored once by block LU, and a step is solved by the Schur complement: X = A⁻¹B, y = A⁻¹F, (D − CX)Δu = −G + Cy, Δx = −y − XΔu.<br>- **Why:** a spec in the condenser's or reboiler's block can't name another stage, and D10's specs may name any. With s and its energy balance in it, a total condenser's block was singular.<br>- **A's rows are scaled by their largest entries,** F's and B's with them, in place of D7's columns by their flows (its step-0 amendment, for the prototype's dense LU). With the columns scaled, a deep trace's M row was as small as its flow in every entry: a depropanizer's distillate with 1e-20 mol/s of n-decane had a pivot of 5.5e-22 against 1.2. With the rows equilibrated, the columns' scaling changed no test, and went. The border's columns are scaled by each unknown's size. | A column's Jacobian is block tridiagonal exactly, and block Thomas solves it in O(N·(2C + 1)³) with nothing to choose. A general sparse LU is the right tool only once the structure stops being banded, which is M13's flowsheet. |
| D7 | Solving | **Inside-out first,** in Russell's (1983) form:<br>- the inner loop on ln K_b = A − B(1/T − 1/T*), an α for each component and stage, and enthalpy departures linear in T on each stage;<br>- its variables the stripping factors ln S_b,j and the specs' variables, by Broyden's method, as Russell's;<br>- the outer loop fitting those models again from the rigorous phase model.<br><br>**Then Naphtali–Sandholm to finish.** If inside-out fails, Naphtali–Sandholm runs directly from the start.<br><br>**Each Newton step** is held within limits, at most 10 K in T and a fraction of each flow, as ChemSep's are, and then by a line search on the scaled residual.<br><br>The answer is always Naphtali–Sandholm's, converged and then checked (D9). `method = "newton"` or `"inside-out"` forces one, for comparisons. Homotopy continuation comes only if step 12's sweep shows it's needed, as an amendment.<br><br>**Amended in step 0,** approved on 2026-11-28:<br>- **The step is scaled for T alone** (at most 10 K), and **each flow is held on its own** to at least a tenth of its value. Scaling the whole step by the flows let a trace flow throttle every step: the prototype took 60 iterations without converging.<br>- **The linear solve scales each column by its flow,** D6's block LU too. Otherwise a trace component's 1/lᵢ entries make the pivot test call the Jacobian singular.<br><br>**Amended in step 5,** approved on 2026-11-29:<br>- **The inner loop is Newton's method on a Jacobian by differences** (`numeric.newton`), not Broyden's. An inner evaluation is c tridiagonal solves, so Broyden's saving in evaluations buys nothing.<br>- **Each component's ideal-gas enthalpy is linear in T about T*** in the simple models, by its Cp there. Exactly, it's a quadrature for ChemSep's equation 16 at every inner evaluation: step 6's test of every name took 19.6 s against 8.0 s.<br>- **Naphtali–Sandholm takes over** when the simple models agree with the phase model at the inner answer to 1e-2 (each ln K, each phase's molar enthalpy over RT): 7 or 8 iterations in all on PR columns, against 11 to 13 at 1e-6.<br>- **Converged means each row within 1e-12 of its terms' size,** the flows through its stage over the feeds' or a spec's larger side; the inner loop's energy balances are scaled likewise. Near total reflux the rows' rounding is 1.4e-11. Within 1e-6 of it, Newton's step is taken whole, the line search's residual being too near its rounding to judge it.<br>- **Inside-out refuses constant K,** whose T can't come from K, and the strategy falls back.<br><br>**Amended in step 12,** approved on 2026-12-01:<br>- **The step is solved first with each flow's column scaled by the flow** (step 0's column scaling, back), so a trace's step is relative to itself: unscaled, a trace of 5.7e-42 mol/s got a step of 1.4e-26 from the rows' rounding, and no step along it lowered the residual. Where the scaled step can't be solved or doesn't descend, it's solved again unscaled: from D8's start the two-column golden's deethanizer meets a block singular to the scaled step's precision.<br>- **A flow the step takes below a tenth of itself falls to x·max(0.01, 0.1·e^(r + 0.9))**, r = α·Δx/x, in place of a tenth: continuous with the step at a tenth, the log step below it, so two flows asked to vanish together keep their logs' difference (a trace's E row in a 72-stage pinch had stuck at 8.9e-8, both its flows falling a tenth an iteration); never below a hundredth an iteration (unbounded, the deethanizer lost its reboiler's methane in one step and couldn't bring it back).<br>- **The continuation the decision allowed:** where Naphtali–Sandholm from D8's start fails too, the column is solved with fewer stages (each run between fixed stages halved, recursively) and its answer stretched back through its pinches, Naphtali–Sandholm finishing. Long pinched columns, 60 to 80 stages, failed every other way.<br>- **An E row's scale includes its logs' rounding** where a flow is denormal, max(1, (4.94e-324/m)/ε), in the convergence test and D9's check alike.<br>- **A second start** (after the owner chose more solver work, 2026-12-01): where everything from D8's products' start fails, a column with a condenser and a reboiler runs the strategy again from D8's linear-T start, its shorter columns from that start alone. Neither start's chain solves every column the other's does (the sweep: 7 one way, 58 the other), and the products' start first keeps every answer it gave before.<br>- **From an easier specification** (added in M16's step 10): a column with a condenser or a reboiler alone, which nothing else solves, is solved with a reflux ratio of 2 or a boil-up ratio of 1, and its own specification walked in from there. | Inside-out gives a good profile cheaply where Newton from a crude start can wander. Newton gives the answer to rounding, with the exact Jacobian that M13's equation-oriented solve and exact sensitivities will reuse. This is the roadmap's order. |
| D8 | The start | **From the specs:**<br>- the products' flows from a D or B spec, or from Fenske's distribution at a recovery or purity spec;<br>- the interstage flows by constant molar overflow from the reflux or boilup;<br>- T linear between the distillate's dew point (its bubble point, for a total condenser) and the bottoms' bubble point;<br>- each stage's compositions from a flash of the combined feeds at its T and P.<br><br>An absorber's T starts from its feeds', with its flows from Kremser's estimate. A file's `estimates` (a T at the top or bottom, a product's flow) take precedence over these.<br><br>**Amended in step 0,** approved on 2026-11-28:<br>- **Each stage's liquid is linear between the products' estimated compositions,** the distillate's at the top and the bottoms' at the bottom, **at its bubble point,** and its vapour is the bubble point's.<br>- **The products' estimates keep a little of every component,** 1e-4 of its share of the feed, so no flow starts at 0.<br>- **Why:** a flash of the combined feeds at each stage's T gave the stages above a PR depropanizer's feed the feed's own composition, below its bubble point. Newton's first Jacobian was then singular. From the products' start it converged in 10 iterations. On NRTL methanol–water: 8 from the feed's start, 6 from the products'.<br>- An absorber, whose specs give no products' estimates, starts from its feeds as written.<br><br>**Amended in step 7,** approved on 2026-11-29:<br>- **A column with one end** (a reboiled absorber, a refluxed stripper) **takes the bubble-point method's passes** after its constant-K balances: each stage's T its liquid's bubble point, K again, five balances at most. A reboiled absorber's reboiler had started 120 K low, and Newton wandered. Not an absorber or stripper, whose wide-boiling stages make the passes run away.<br>- **A feed the flash can't take is a vapour** at the T of its enthalpy: air with no water, whose nitrogen has no solvent for its Henry's-law constant.<br><br>**Amended in step 12,** approved on 2026-12-01:<br>- **A stage whose start liquid has no bubble point** (one that would split) takes T linear between its nearest neighbours that have one, and its vapour by K there, where the start had failed.<br>- **A boil-up ratio gives R as (rb·B + the feeds' vapour)/D − 1**, the feeds' vapour having been left out: with a feed 87% vapour, R started at 0.2 where the column's is 0.67.<br>- **A second start, the linear-T start** (after the owner chose more solver work, 2026-12-01), which D7's strategy tries second: T linear from the top product's bubble point (its dew point at a partial condenser, midway at a mixed one) to the bottoms', as first approved here and as Seader, Henley and Roper start the bubble-point method (§10.3.2); each component's flows from its balances at constant K at those T, in place of the first flash of the feeds. A wide-boiling column's stages are mostly near one product, where the products' start puts most of them near the lighter's bubble point. | It's the textbook start (Seader and Henley, chapter 10). ChemSep's "automatic" start likewise builds flow profiles, then composition profiles (its log says so). A user who knows the column can give estimates. |
| D9 | The check | Criterion 2, from scratch, on every answer before it is returned:<br>- the balances to 1e-10 of the flows through each stage;<br>- ln f equal to 1e-10;<br>- each spec to 1e-10 of its scale;<br>- each stage's liquid stable by `flash.stability`, at M3's thresholds;<br>- each stage's vapour and liquid distinct phases.<br><br>A stage whose two phases coincide is refused: a trivial solution near a critical point. A refusal names the stage and why. | M3's rule for a flash: the claim is checked, not the code path. A column that hides an unstable liquid, or a trivial stage, is the plausible wrong answer reflux never returns. |
| D10 | Specs | **Equations over the column's own names,** parsed by `expr`:<br>- `reflux_ratio` and `boilup_ratio`;<br>- `distillate.F`, `distillate.x[benzene]`, `distillate.n[benzene]`, and the same for `bottoms`, `vapour` and each draw;<br>- `feeds.n[benzene]`, for a recovery: `distillate.n[benzene] = 0.99 * feeds.n[benzene]`;<br>- `condenser.duty` and `reboiler.duty`;<br>- `stage[5].T`.<br><br>**There must be exactly as many** as the column's degrees of freedom: two with a condenser and a reboiler, and one with either. Add one for a condenser with both a vapour and a liquid distillate, and one for each draw without a rate. Each spec's derivatives come from the tape, exactly, into Naphtali–Sandholm's rows. A wrong count, an unbound name or a wrong dimension is refused at its line.<br><br>M8's flowsheet specs still vary a column's inputs from outside it.<br><br>**Amended in step 6,** approved on 2026-11-29:<br>- **A stage's T is `stage5.T`,** not `stage[5].T`: `expr`'s brackets take a family's member, and a stage is a scope with its T.<br>- **Also named:** each product's `.T`, `feeds.F`, and the draws by their names. A component with a hyphen is quoted, `x['n-butane']`, as `expr` asks.<br>- **A draw takes a spec when it has neither a rate nor a fraction** (D10's "without a rate"): a fraction fixes it as a rate does.<br>- **A refusal names the spec's number and text** with `expr`'s reason and column; its line in a file is step 8's. | A9: a design specification is an equation, parsed, its names bound, its units checked and its derivatives exact. Specs inside the column converge with it, in one Newton, where an outer spec costs a column solve per evaluation. |
| D11 | Configurations | <br>- **Condenser:** total, partial (vapour distillate), partial with vapour and liquid distillates, or none. A total condenser can subcool its reflux, by a T or by a margin below its bubble point.<br>- **Reboiler:** partial (kettle) or none.<br>- **So:** distillation, absorber (neither), stripper (neither, the vapour feed below), reboiled absorber (a reboiler alone) and refluxed stripper (a condenser alone).<br><br>Pumparounds, side strippers and interconnected columns come later (D6). | These are what ChemSep LITE's examples and DWSIM's columns cover, bar pumparounds, and what a course's plants use. |
| D12 | Thermodynamics | Any phase model the flowsheet's fluid has: a cubic, or γ–φ with Henry's-law solutes. An activity model's refusal of ∂ln φ refuses the column, with its reason.<br><br>**A cubic's missing root:** while iterating, a stage's T, P and x can lack a liquid-like root. Step 0 measures how often, on the sweep's kinds of column. Pseudo-roots (Mathias, Boston and Watanabe, 1984) come in only if that's needed, and never into an answer (D9). | The seam (M6's D3) is what makes every model a column model with no special cases. Pseudo-roots are a known fix with a known cost: they shouldn't be added before they're shown to be needed. |
| D13 | Antoine's vapour pressure | A γ–φ fluid's `[model] vapour_pressure` is `"correlation"` (the default: the component's own, as in M6) or `"antoine"` (its file's eq. 10 record). Each is checked against M6's D4 list of forms with exact T-derivatives, which includes eq. 10.<br><br>**Amended in step 0,** approved on 2026-11-28: **dropped.** ChemSep's DECHEMA model takes the component's T correlation for Pˢᵃᵗ as well as Antoine's (`3 Vapour pressure T correlation`). So criterion 4's γ–φ cases are set to the correlation reflux already uses, and no new key is needed. | Then a γ–φ file can be ChemSep's "DECHEMA" K-value model exactly, and criterion 4 compares its columns to the two solvers' tolerances, not by explained differences. It's one key. |
| D14 | The file | **Format 5.** `[unit.NAME] type = "column"`:<br>- `stages`;<br>- `feeds = { in1 = 10 }`, each inlet port and its stage;<br>- `condenser` (`"total"`, `"partial"`, `"partial-mixed"` or `"none"`) and `reboiler` (`"partial"` or `"none"`);<br>- `pressure`, then `pressure_drop` or `bottom_pressure`, and `condenser_pressure`;<br>- `draws = [{ port, stage, phase, rate }]`, the rate an amount or a fraction;<br>- `heaters = [{ name, stage, duty }]`;<br>- `specs = ["reflux_ratio = 2", "distillate.x[benzene] = 0.99"]`;<br>- `estimates` and `method`.<br><br>**Its ports:** its feeds' inlets; `distillate`, `vapour` (for a partial condenser) and `bottoms`, and each draw's; energy `condenser`, `reboiler` and each heater's.<br><br>**`type = "shortcut_column"`:** `light_key`, `heavy_key`, `recoveries`, `reflux_factor` or `reflux_ratio`, `pressure` and `condenser`.<br><br>Formats 1 to 4 read as before.<br><br>**Amended after M5b's merge,** approved on 2026-11-28: M5b took file format 5 (`equation = "IF97"`, `[[transport.pairs]]`), so the column's is **format 6**, and formats 1 to 5 read as before. Only the number changes. | A new unit is a new format, by the CHANGELOG's rules. The keys follow the drum's and the reactors': ports by name, numbers with units, equations as text that `expr` parses. |
| D15 | Reports | **Report format 5:**<br>- a column's `profile`: each stage's T, P, V, L, x, y, K-values and molar H;<br>- its duties, and each spec with its value and residual;<br>- the methods it ran, with their iterations, and its convergence history;<br>- a shortcut column's N_min, R_min, N, feed stage, R and α's;<br>- warnings, such as a feed below its stage's pressure.<br><br>**Amended after M5b's merge,** approved on 2026-11-28: report format 5 is M5b's (each phase's viscosity, thermal conductivity and surface tension, `model.transport`), so the column's is **report format 6**, which keeps format 5's transport. Only the number changes. | The report says what the column did, as a PFR's profile does (report format 2). |
| D16 | Models per unit (**the owner's call**; recommended) | **`[model.NAME]` tables** sit beside `[model]`, which stays the default. A unit's `model = "NAME"` picks one. Every model has the same components.<br><br>**A stream's H** is always in the model of the unit that made it. One entering a unit of another model is flashed again at its T and P in that unit's model. The jump in its H is reported as that crossing's. Since both models share the ideal gas, the jump is their residual enthalpies' difference. The whole flowsheet's balance counts the jumps.<br><br>Every M4 to M9 golden report keeps its bits. | The methanol plant needs it: its reactor runs on PR at pressure and its column on NRTL. That's Aspen's property method by block. M6 deferred it to here. Crossing at T and P, with the jump reported, is honest about what changes. |
| D17 | The heat exchanger (**the owner's call**; recommended) | **`heat_exchanger`:** hot and cold inlets and outlets, counter- or co-current, a pressure drop on each side, and one spec:<br>- the hot or the cold outlet's T;<br>- the duty;<br>- the minimum approach;<br>- or UA, by zones along each side's H–T curve, from PH flashes at points along it.<br><br>Every answer is checked for its energy balance, and for no internal temperature cross along both curves. A cross is refused, saying where. Linking a column's condenser duty to an exchanger's utility side is later. | G2 has had no milestone since M9's D14, and a feed–effluent exchanger is the first thing a column's flowsheet adds. Checking along the curves catches the cross that a check of the two ends misses when a stream changes phase. |
| D18 | CAT 1 (**the owner's word**: in this plan; **amended in step 11**, approved on 2026-11-30: the warning's threshold is a millionth of the flow in extent, since complete combustion at 800 °C is 1e-7 past equilibrium) | <br>- **The flowsheet** in `testdata/flowsheets/`, with its golden report.<br>- **DWSIM by script**, by state, every difference explained, starting with its Gibbs reactor's lost carbon.<br>- **The false warning fixed:** a conversion reactor warns only when the equilibrium extent falls short of the outlet's by more than the flows' rounding. This compares extents, not Q/K. Complete combustion, with K beyond 1e100, no longer warns.<br>- **The splitter (the owner's call):** an outlet by its flow, `flows = { recycle = "3 mol/s" }`, the rest going to the other outlet, refused if above the inlet's (recommended); or fractions with an M8 spec.<br><br>The owner's `.dwxmz` and the paper stay out of the repository, reached by an environment variable as `REFLUX_TUTORIAL` is. | The owner's decision of 2026-11-25. A flow spec is what DWSIM's splitter has, what CAT 1 uses, and needs no iteration. |
| D19 | References and tests | <br>- **mpmath:** the idealised MESH at 40 digits, and FUG's closed forms;<br>- **ChemSep LITE 8.50 by script** (`tools/gen_m7_chemsep.py`): cases the script writes from reflux's data, and its own examples;<br>- **the textbooks' printed answers:** the owner's copies, kept out of the repository, as M9's papers were;<br>- **DWSIM 9.0.5 by script;**<br>- **brute force:** a tangent-plane scan of each stage's liquid;<br>- **planted mistakes,** as every step has had. | Three independent column codes, two of them established, and closed forms where they exist. ChemSep runs on reflux's own data, so its answers can be held tight. |
| D20 | Robustness | `tools/column_sweep.vsh` writes `docs/column-robustness.md` (criterion 7), as `flash_sweep.vsh` writes M3's. The set is seeded. Each answer is checked (D9), and each failure classified: refused with a proof (a spec infeasible as written, say a distillate larger than the feed; a stage's liquid splitting; a component outside its correlation), or unexplained. ChemSep runs the cases it can model, and its outcomes are recorded too. | The roadmap's exit asks for it, and M3's sweep is the model: every answer verified, every failure explained. ChemSep alongside shows what "robust" means for a column. |
| D21 | Speed | Column solves against ChemSep's and DWSIM's, and a 50-point study over a column against DWSIM's sensitivity form, in `docs/benchmarks.md`. Recorded, with no target. | ChemSep's 2 to 8 ms a solve is the bar. DWSIM's speed was a reason for reflux. |
| D22 | Versions | M7 ends with the next minor release on `main` after M5's: v0.7.0 if M5 takes 0.6.0, whose entry the gas constant's fix began. Format 5 and report format 5 are additions, so it's a minor release.<br><br>**Amended after M5b's merge,** approved on 2026-11-28: M5a took 0.6.0 and M5b 0.7.0, so M7's is **v0.8.0**, with format 6 and report format 6 as its additions (D14 and D15 as amended). The rule, the next minor release after M5's, is unchanged. | The CHANGELOG's rules, and M5a's D17. |
| D23 | Who writes what | As before, I write it all unless you claim a step. | |

## Steps

```mermaid
flowchart LR
  S0[0 Spikes] --> S1[1 Shortcut column]
  S0 --> S2[2 The stage, MESH, the check]
  S2 --> S3[3 Block-tridiagonal LU]
  S3 --> S4[4 Naphtali–Sandholm]
  S4 --> S5[5 Inside-out, the strategy]
  S4 --> S6[6 Specs as equations]
  S6 --> S7[7 Absorbers, strippers, draws]
  S1 --> S8[8 Format 6, reports, flowsheet]
  S5 --> S8
  S7 --> S8
  S8 --> S9[9 Models per unit]
  S8 --> S10[10 Heat exchanger]
  S9 --> S11[11 Reference flowsheets, CAT 1]
  S10 --> S11
  S5 --> S12[12 Robustness]
  S7 --> S12
  S7 --> S13[13 ChemSep, textbooks]
  S11 --> S14[14 DWSIM]
  S12 --> S15[15 Speed]
  S13 --> S15
  S14 --> S15
  S15 --> S16[16 Release]
  S16 --> S17[17 Docs, exit review]
```

**The steps go in five bundles.** Each bundle is built together, with a
write-up per step, and each ends where a decision may be the owner's.
Bundle A's skipped full check was allowed with the approval, as M5a's
bundle B's was:

| Bundle | Steps | What it touches | Ends with |
|---|---|---|---|
| A | 1 to 3: the shortcut column, the stage and its check, block LU | the new `columns`, and a new file in `numeric`, which nothing else imports yet | their own tests, `v fmt -verify` and `v vet`, with no full check: no other module can see the change, and CI runs everything on the push |
| B | 4 to 7: the solvers, the specs, the configurations | `columns` | one full tcc check |
| C | 8 to 11: the file, reports, the flowsheet, D16 to D18 | `flowsheet`, `reactors`, `main` and `columns` (`components` went with D13, dropped in step 0) | one full tcc check, and every golden report's bits shown unmoved by D16 |
| D | 12 to 15: robustness, ChemSep, DWSIM, speed | sweep and fixture scripts, their tests, the docs | one full tcc check |
| E | 16 and 17: the release and the exit review | the CHANGELOG, versions, docs | the release gate's full check |

As before, CI runs both compilers, the `-prod` build and the Python tests on
every push, and its run is read after the push. No gcc check runs locally,
except a test that tcc and gcc may differ on.

### 0. Spikes — done, with D7, D8, D13 and criteria 4 and 5 amended, approved on 2026-11-28
- **ChemSep by script** (`spike/chemsep/`):
  - its file's keys for every setting M7 compares: models, kᵢⱼ estimation
    off, the equation of state's enthalpies, Antoine, feed types ("split"
    and "stage below"), specs and tolerance;
  - a script that writes a case from reflux's component data and reads the
    answer back, and where the file holds each stage's full-precision T;
  - its 43 solved examples re-solved at 1e-12, against their shipped
    profiles.
- **DWSIM by script** (`spike/dwsim_column/`):
  - its rigorous distillation and absorption columns and its shortcut
    column, on a depropanizer and an absorber: built, solved and profiles
    read back;
  - which of its five solvers converge;
  - its specs, its feed-stage convention and its Gilliland correlation;
  - how it reports a column that failed.
- **A prototype** (`spike/column/`): Naphtali–Sandholm through the phase seam
  on a PR depropanizer and an NRTL methanol–water column.
  - Its exact Jacobian against differences.
  - Its iterations from D8's start.
  - How often a cubic stage's iterate lacks a liquid-like root (D12).
- **The textbooks:** which examples print what, from the owner's copies,
  for criteria 1 and 5.

**ChemSep by script** ([spike/chemsep](../spike/chemsep/sep.py)):
- **`sep.py` runs a case:** it points the case's paths at this install, sets
  its solve options, runs `gf-col2.exe` and reads the answer back. A case
  whose paths are wrong leaves the solver waiting on a message for ever, so
  every run has a timeout and kills the process tree.
- **Its keys,** from the shipped files and `wincs.exe`'s own lists (codes
  1-based):
  - `[Thermodynamics]`: `K model` 2 EOS, 3 Gamma-Phi, 4 DECHEMA;
    `Cubic EOS` 3 Soave-RK, 5 Peng-Robinson 76; `Activity coefficient` 5
    Wilson, 6 NRTL, 7 UNIQUAC, 8 UNIFAC; `Vapour pressure` 1 Antoine, 3 T
    correlation; `Henry's law` 0 or 1.
  - `[Enthalpy]`: 1 None, which is constant molar overflow (V and L
    constant in each section); 2 Ideal; 3 Excess; 4 Soave-RK; 6
    Peng-Robinson 76. `Vapour component Cp`: 1 T correlation, 2 RPP's
    polynomial.
  - kᵢⱼ: the case's own table (`[Peng-Robinson 76 Data]`, typed
    decimals). An empty table makes every pair 0, as the shipped
    depropanizer's is: the solver fills in nothing from its library.
  - Feeds: `{split}` sends a two-phase feed's vapour to the stage above,
    `{not-split}` sends it whole to its stage (D3's), and `{split-below}`
    is for a feed below a column with no reboiler.
  - Specs: in `[Condenser]` and `[Reboiler]`, a `Type` then a `Value`.
    The types: 1 reflux (boilup) ratio, 2 duty, 3 temperature, 4
    distillate (bottoms) flow, 5 reflux (boilup) flow, 6 component flow, 7
    mole fraction, 8 recovery, 9 fraction of the feeds, 10 a ratio of two
    components, 11 flexible.
  - `[Solve options]`: `Accuracy`, `Maximum iterations`, `Initialization`
    (1 automatic, 3 old results), `Method` (1 Newton's).
  - A component's line needs its library block, its index and `CID=`;
    `DT=` and `CHK=` aren't checked. Flows are kmol/s, the rest SI.
- **Its full precision:** the profile prints T to 0.01 K and flows to 7
  figures; x, y and K have 10, the products 14. Every stage's T to 17 digits
  is in the thermodynamics log, whose report phase calls the model at each
  stage's T in order (`write_case.py`'s `full_t`). The case is solved
  twice, the second time logging from its last iteration only: the report
  phase alone logs 2 MB.
- **The case writer** (`write_case.py`) builds a PR depropanizer from
  reflux's component files: ethane to n-pentane, 20 stages, the feed on 10,
  a total condenser, R = 2.5, B = 60 mol/s, 15 bar. Its kᵢⱼ come from the
  vendored `pr.ipd`, its enthalpies from the equation of state. It solves in
  4 iterations at 1e-12, 0.2 to 0.4 s with the program's start, and each
  stage's T is read to 17 digits, each rounding to the profile's.
- **Its library is binary, in single precision** (`pcd.py`). `gf-col2.exe`
  reads only `chemsep1.pcd`: the XML gets "File is not PCD file".
  - **Its constants are the XML's, rounded to float32:** 1,717 of 1,732 Tc,
    Pc, Tb and ω over the 433 compounds; 15 differ in the 7th digit.
  - **Its correlations carry about 7 digits where the XML has 6.** Not the
    XML's float32: 1,034 of 2,141 vapour-pressure coefficients, 169 of 2,165
    ideal-gas Cp's and 493 of 2,155 ΔHvap's, by up to 7.2e-6. Methane's
    vapour-pressure A is 39.98844147 there and 39.9884 in the XML.
  - So reflux on its own files isn't ChemSep on the same data.
    `pcd.overrides` writes the library's numbers into component files, which
    `components.open`'s extra directory puts in place of the root's.
- **Its PR is PR exactly** (`pr_check.py`). Each K-value call's ln φ, logged
  with T to 17 digits and x to 10, is PR at 40 digits on the library's
  constants with the exact Ωa and Ωb, to 1.1–1.5e-8 relative. Ωa = 0.45724
  and Ωb = 0.0778 give 1.6e-4. R cancels from a cubic's ln φ, so it shows
  only in the enthalpies.
- **Its enthalpies:** each enthalpy call evaluates ln φ at T and at T +
  float32(1e-3) K. The EOS option and "Excess" give the same answer to 14
  digits. It also evaluates each mixture's residual at 298.15 K and 101325
  Pa, its reference state.
- **Against the prototype** (below), on the same depropanizer:

  | Data, enthalpy | worst \|ΔT\|, K | worst \|Δx\| |
  |---|---|---|
  | the XML's, the EOS's | 6.1e-5 | 1.0e-6 |
  | the library's, the EOS's | 3.4e-5 | 6.6e-7 |
  | the library's, none (constant molar overflow) | 1.05e-7 | 8.7e-10 |

  With the energy balances out, the two agree to the level of ChemSep's ln
  φ, so the rest is its enthalpy. It isn't the forward difference: the
  prototype with the same difference gives 3.3e-5 K. Nor is it the gas
  constant alone: no R brings it below 1.5e-5 K (8.314 gives 8.4e-4 K,
  8.3144 8.5e-5). Step 13 finds it, and criterion 4 is amended for it.
- **DECHEMA takes the T correlation** for Pˢᵃᵗ as well as Antoine's:
  Wankat's 5D11 solves on both, its T moving 0.04 to 0.2 K. So D13's key
  isn't needed, and D13 is amended to drop it (with it go D2's piece in
  `components` and step 8's `vapour_pressure`). Its DECHEMA liquid
  enthalpy subtracts its ΔHvap correlation from the ideal gas (its help
  says so), where reflux's γ–φ takes it from Pˢᵃᵗ. So a γ–φ column's energy
  balances can't agree with ChemSep's.
- **Its examples** (`examples.py`, 48 files): 36 equilibrium columns, 8
  rate-based (LITE's solver refuses them: "Incorrect flowsheet") and 4
  flashes.
  - At 1e-12 from their own starts, 34 columns converge in 3 to 19
    iterations, 0.13 to 1.03 s each with the program's start.
  - Each is within its shipped answer's tolerance. T is within the 0.01 K
    printed, but for the reactive column (0.48 K, shipped at 1e-4) and the
    acetone absorber (9.5 mK, shipped at 1e-6). x is within 2.2e-5.
  - **Holland's reboiled absorber (4.4)** fails from ChemSep's automatic
    start, with NaN after warnings of temperatures too low. It ships solved
    from "old results", and converges from them in 2 iterations.
  - **The extractive distillation on PR-UMR** can't be read: a Fortran end
    of file in `polyin.for`.

**DWSIM by script** ([spike/dwsim_column](../spike/dwsim_column/run.py)):
- **It builds and solves each column** with `Automation3`, through the
  column's own `ConnectFeed`, `ConnectDistillate`, `SetCondenserSpec` and
  so on, and reads every stage's T, P and flows.
- **Three solvers, not five.** The column takes "Wang-Henke (Bubble
  Point)", "Modified Wang-Henke (Bubble Point)" and "Napthali-Sandholm
  (Simultaneous Correction)" (its spelling). Burningham–Otto's `Name`
  throws `NotImplementedException`, so the column can't find it, and
  "Tomich" is its tridiagonal routine, not a solver. So DWSIM 9.0.5 has no
  sum-rates method, and no inside-out.
- **Its conventions:**
  - `NumberOfStages` counts the condenser (stage 0, "Condenser") and the
    reboiler. `ConnectFeed`'s index is 0-based from the condenser, so
    ChemSep's (and D3's) stage k is DWSIM's k − 1.
  - `SetTopPressure` leaves every other stage at 0 Pa, and the column then
    fails its first flash ("P = 0.00 Pa"). Each stage's P must be set.
  - Specs go by `ColumnSpec.SpecType`'s names: `Stream_Ratio` for the
    reflux ratio, `Product_Molar_Flow_Rate`, and so on.
- **On the depropanizer** (ChemSep's case, on DWSIM's own PR):
  - At its default tolerances, the three solvers' answers differ by 1.2 mK
    at the top.
  - Tightened, Wang–Henke and its modified form fail at 1e-8 and 1e-10
    ("Failed to fulfill mass balance for Ethane").
  - Naphtali–Sandholm gives the same answer to 1e-9 K at 1e-6, 1e-8 and
    1e-10, balanced to 4e-16. It took 0.8 s at 1e-6, 523 s at 1e-8 and 26 s
    at 1e-10.
  - Its T is 4.4 mK below the prototype's at the top and 5.8 mK at the
    bottom, and its duties are 0.2 and 0.3 kW off (0.01%): its PR and data
    (M3), for step 14.
- **A failed column is silent to the flowsheet,** as M4 found for its other
  units. Bottoms above the feed fails every solver, yet
  `CalculateFlowsheet2` returns no error. The reason is only in the
  column's `ErrorMessage`, and Naphtali–Sandholm's is misleading ("PR EOS:
  Unable to calculate compressility factor").
- **Its absorber needs a fix by hand.** `ConnectTopProduct` registers the
  top product as a liquid distillate, and then every solver fails ("Failed
  to fulfill mass balance for Methane: Relative Error = 0.906"). Set as the
  overhead vapour, it solves in 0.06 s, with the same answer to 10 digits
  whichever solver is named: its `SolvingMethodName` seems unused.
- **Its shortcut column** works by its public fields: the light key's mole
  fraction in the bottoms, the heavy key's in the distillate, R and the
  pressures. On the depropanizer: N_min 9.089, R_min 1.108, N 13.52, a feed
  stage of 6.05. **Its Gilliland is Eduljee's fit,** Y = 0.75(1 −
  X^0.5668), to 1e-16, not Molokanov's (D4's). Its condenser and reboiler T
  fields stay 0.

**The prototype** ([spike/column](../spike/column/spike.v)):
- **What it is:** D5's MESH in [v, l, T] blocks; a total condenser, its
  vapour incipient with its scale set to L₀; a partial reboiler; the reflux
  ratio as the distillate's share, and the bottoms' flow in place of the
  reboiler's balance. Its Jacobian is exact through the seam: ln φ's
  derivatives, Cp, and h̄ᵢ = hᵢⁱᵍ − RT²∂ln φᵢ/∂T. A dense LU solves it.
- **The Jacobian is exact.** Against central differences, each entry the
  better of two steps (1e-4 and 1e-6 of its variable): on PR, worst 2.5e-7
  at the start and 4.2e-6 at the answer, both at a trace flow's
  equilibrium entry; on NRTL, 4e-9 and 1e-8. One step alone misleads: E's
  diagonal, 1/lᵢ − 1/L − ∂ln φᵢ/∂lᵢ, is a small difference of large terms.
- **Newton from D8's start as written fails on PR.** With every stage's
  compositions a flash of the feed, the stages above the feed sit below its
  bubble point and start with its composition. The condenser's E rows start
  2.8 off, and the first step's Jacobian is singular (a pivot of 4e-13). On
  NRTL it converges in 8 iterations.
- **From the products' compositions** it converges: PR in 10 iterations,
  NRTL in 6, each quadratic at the end (PR's |F|∞ 3.2e-3, 4.0e-6, 6.0e-12,
  1.5e-14). Each stage's liquid is linear between the distillate's and the
  bottoms' estimates, at its bubble point, its vapour the bubble point's.
  D8 is amended for it.
- **Step limits:** scaling the whole step so that no flow falls by more
  than 90% let a trace flow throttle every step: 60 iterations, no
  convergence. What converged: each flow held on its own to a tenth of its
  value, and the step scaled for T alone (10 K). Each column must also be
  scaled by its flow in the LU, or a trace component's 1/lᵢ makes the pivot
  test call the Jacobian singular. D7 is amended for both.
- **Missing roots (D12):** from the products' start, no iterate lacked the
  root asked for, in 840 phase calls on PR. From D8's, 4 liquid
  compositions had only a vapour-like root and 28 vapour compositions only
  a liquid-like one, in 1,240. Pseudo-roots wait for the sweep, as D12
  says.
- **The answers check from scratch,** on both columns: stage balances to
  2.1e-16, the column's to 1.0e-15, ln f equal to 4.9e-15, every liquid
  stable by `flash.stability`.
- **Speed,** under gcc `-prod`: PR 24 to 34 ms (840 phase calls and a
  dense 180-square LU), NRTL 10 to 14 ms. ChemSep's whole run takes 0.2 to
  0.4 s.
- **Planted mistakes, 6,** in a scratch copy, all caught. Five were in the
  Jacobian, caught by its check (gaps of 0.2 to 2.5e7, against 2.5e-7). The
  sixth left part of the feed out of its stage's balance, caught by the
  check from scratch (balances 5.9e-4, against 2e-16).

**The textbooks:** the owner's copies, kept out of the repository, are
Seader, Henley and Roper's 3rd edition (2011) and Wankat's 3rd edition
(2012). There's no Holland.
- **Criterion 1's FUG:**
  - Wankat's Examples 7-1 to 7-3 print constant α's (benzene, toluene and
    cumene: 2.25, 1 and 0.21), the recoveries, a saturated-vapour feed, and
    each answer: N_min, Underwood's root and (L/D)min, and N and the feed
    stage by Gilliland.
  - Seader's 9.2 to 9.7 work one debutanizer: α's read from a chart and
    printed in their tables, N_min 8.88, R_min as Class 1 and Class 2
    (Underwood), the non-keys' split, Gilliland's N and Kirkbride's feed
    stage.
- **Criterion 5:**
  - ChemSep's "Examples 10.39 and 10.41" are Seader's Exercises 10.39 and
    10.41 (Figure 10.38, page 438 of the 3rd edition), which print no
    answers.
  - Its "1.12" is chapter 1's propylene–propane flowsheet (Figure 1.16): a
    design's specs, not a solved column.
  - Its 11.4 and 11.6 are "inspired by" Examples 11.4 (acetone–chloroform
    with benzene) and 11.6 (benzene–cyclohexane with acetone), simulator
    designs.
  - Wankat's 4-3 is a McCabe–Thiele stage count (page 162 of the 3rd
    edition).
  - Seader's chapter 10 has worked rigorous columns with printed profiles:
    10.2 (bubble point), 10.4 (sum rates, an absorber), 10.8 (Newton, a
    reboiled absorber) and 10.9 (inside-out on SRK). Criterion 5 is amended
    to them.
- **Step 3:** Seader's Example 10.7 solves a block-tridiagonal system by
  the matrix Thomas algorithm, its answer printed, a test for
  `numeric/block_tridiagonal.v`.

**Found, for the owner:** ChemSep's binary library has more digits than
its XML, which reflux imports; DWSIM's absorber fails as its own automation
builds it; DWSIM 9.0.5 has three column solvers, not five; its shortcut's
Gilliland is Eduljee's. Reports to make: to DWSIM, the absorber's top
product, `SetTopPressure`, Burningham–Otto's `Name` and the silent failure.

### 1. The shortcut column — done
`columns/shortcut.v`:
- Fenske; Underwood's roots, bracketed between adjacent α's and solved by
  Brent;
- Molokanov's fit and Kirkbride;
- the non-keys' distribution, with the α's iterated against the products'
  bubble and dew points (D4).

**Tests:**
- against mpmath's closed forms from the same α's (`tools/gen_m7_fug.py`);
- the textbooks' FUG examples from their printed K-values;
- every refusal: a key that can't distribute, R below R_min, keys out of
  order.

**Built:** [columns/shortcut.v](../columns/shortcut.v), the new module's
first file.
- **The formulas on α's,** as pure functions:
  - `fenske_n_min` and `total_reflux_split`, d and b each computed
    directly;
  - `underwood_root`, bracketed by halving towards each pole, then Brent;
  - `underwood`: the distributing non-keys found outward from the keys
    (design.md has the rule);
  - `molokanov`, as −expm1; `gilliland_stages`; `kirkbride`.
- **`shortcut` on a fluid:** the α's start at the feed's bubble point and
  are iterated with Fenske's split, each the geometric mean of the
  distillate's bubble (or dew) point's and the bottoms' bubble point's, until
  the distillate moves by less than 1e-13 of the feed. q comes from the
  feed's enthalpy; the duties and the feed stage as D4 says (design.md,
  "The shortcut column").

**Tests** ([columns/shortcut_test.v](../columns/shortcut_test.v)):
- **Against mpmath** ([tools/gen_m7_fug.py](../tools/gen_m7_fug.py),
  `testdata/m7_fug.json`), eight cases:
  - Wankat's 7-1 to 7-3, and Seader's 9.5 debutanizer from its table;
  - a binary; a sandwich component; super- and subheated feeds;
  - two light non-keys and a heavy one distributing; traces of 1e-6.

  Every quantity is within 1e-13 relative: worst 1.3e-14 (a distributing
  non-key's d, from the linear solve), the rest under 3e-15. The fixture
  reproduces byte for byte.
- **Wankat's Examples 7-1 to 7-3** to their printed digits: N_min 3.77,
  benzene's recovery 0.998, φ 0.5454, (L/D)min 0.636, X 0.455, Kirkbride's
  ratio 1.1898 and N_f 3.46.
- **Seader's 9.2 and 9.5 to 9.7** to theirs: α_m 1.73 and N_min 8.88;
  roots 1.04504 and 0.78014, n-pentane distributing at 2.56, D 469.56,
  (L∞)min 219.8; Y 0.476 and N 17.85; Kirkbride's 0.445 and N_R 5.63.
- **A PR depropanizer** (step 0's feed), as a property: its numbers are
  the formulas on its own α's, which are its products' bubble points' to
  1e-10, and its products are its feed. It settles in 4 iterations: N_min
  9.917, R_min 1.280, N 21.31 at 1.3·R_min, feed stage 10. A partial
  condenser's top is hotter (a dew point), and a given R works as a factor
  does.
- **q:** 1 for a feed at its own bubble point, 0 at its dew point, 0.3 for
  a mix of the two, each to 1e-12.
- **Every refusal:** keys out of order, alike or absent, recoveries outside
  0 < hk < lk < 1, R/R_min ≤ 1, R ≤ R_min, two components of one α.

**Planted mistakes: 12,** all caught, one (q off by 0.01) only once the q
test above was added.

**Found:**
- **The books' N isn't Molokanov's.** Wankat's 5.53 is read from Liddle's
  chart, and his check, 5.65, is Liddle's fit (his Eq. 7-42b),
  Y = 0.545827 − 0.591422X + 0.002743/X. The test reproduces 5.65 by that
  fit, and holds Molokanov's 5.5989 beside it. Seader's 17.85 is
  Molokanov's (his Eq. 9-34). DWSIM's is Eduljee's (step 0).
- **Seader's 9.5 roots come from his table's rounded z's.** His figure's
  flows (12, 448, 36, …) give 1.04503, not the printed 1.04504.
- **Kirkbride's feed stage has two conventions:** Seader's N_R + N_S = N,
  Wankat's (N_f − 1)/(N − N_f). D4 takes Seader's, and the test reproduces
  Wankat's N_f by his own.
- **Underwood with a negative R_min** gives complex Y downstream (mpmath
  raised on such trial cases); `shortcut` refuses R_min ≤ 0, as D4's "a key
  that doesn't distribute as given".

### 2. The stage, MESH and the check — done
`columns/stage.v`, `mesh.v` and `check.v`:
- the stages and their pressures, feeds, draws and heaters (D3, D11);
- the MESH residuals in D5's variables, and their exact Jacobian through
  the phase seam;
- D9's check, from scratch.

**Tests:**
- the Jacobian against central differences, on PR and NRTL columns;
- test-only idealised phase models in `_test.v` files: constant relative
  volatility with zero sensible heat (constant molar overflow), and
  constant K;
- mpmath's solutions of the same equations (`tools/gen_m7_mesh.py`, 40
  digits), checked as answers by D9's check;
- the check refusing each kind of planted defect: an unbalanced stage, an
  unequal ln f, an unstable liquid, a trivial stage.

**Built:**
- [columns/stage.v](../columns/stage.v): `Config` (D3, D11) and `Column`,
  its validation and layout. Condensers: total, partial, mixed (both
  distillates), none. Reboilers: partial, none. Feeds whole on their stages
  with their enthalpies, side draws of either phase at a rate or as a
  fraction, heaters, the pressure profile with a condenser's own, a total
  condenser's subcooling (to a T or by a margin), and only the components
  fed as variables (D5).
- [columns/mesh.v](../columns/mesh.v): D5's residual and its exact
  block-tridiagonal Jacobian, for every configuration. A total condenser's
  vapour is incipient, scaled to its reflux; a total or mixed condenser's
  liquid-distillate ratio s is a variable.
- **The condenser's and reboiler's spec rows** are here, not in step 4:
  duty, reflux ratio, distillate, liquid or vapour distillate, bottoms,
  boilup ratio. The equations aren't square without them, and two duties
  can't stand in: on constant molar overflow they fix V but not D (Seader,
  Henley and Roper warn against specifying both), so the mpmath reference
  couldn't use them. Step 6 makes specs equations.
- [columns/check.v](../columns/check.v): D9's check from scratch (the model
  called afresh, the balances by their own code), each refusal a
  `CheckError` naming its stage; the products as the states of their
  stages' phases, and the duties as results.

**Tests** ([columns/mesh_test.v](../columns/mesh_test.v)):
- **Test-only phase models,** each consistent (its residual enthalpy is
  −RT²Σnᵢ∂ln φᵢ/∂T): `Alpha`, constant relative volatility with one latent
  heat RB and an ideal-gas Cp (0 for constant molar overflow), with an
  optional Margules term for an unstable liquid; `ConstK`, constant K and
  Cp alone; `Twin`, one phase whatever root is asked for.
- **mpmath's answers** ([tools/gen_m7_mesh.py](../tools/gen_m7_mesh.py),
  `testdata/m7_mesh.json`, Newton at 40 digits from a crude start, 8 to 20
  iterations, |F| < 1e-33), seven columns:
  - total, partial and mixed condensers, and a subcooled reflux;
  - draws at a rate and by fraction, a heater, a pressure drop and a bottom
    pressure, two feeds of either phase;
  - every spec kind;
  - an absorber, a trace solute, and R = 1e5.

  Rounded to doubles, each is an answer in reflux's equations: |F| ≤
  2.7e-15 of the rows' terms. D9's check passes on each: balances to
  7.9e-17, ln f to 2.7e-15, specs to 5.8e-16. The duties are mpmath's to
  1e-12. The fixture reproduces byte for byte.
- **Kremser follows** on the trace solute, to 6.2e-8 (its carrier a
  millionth soluble). **Fenske follows** at R = 1e5, to 8.8e-5 (of order
  N/R).
- **The Jacobian is exact:** against central differences, each entry the
  best of three steps, at every fixture's answer and 5% from it (up to
  1.8e-6, at the Kremser case's traces, else 8.2e-9). On PR, all eight
  condenser and reboiler pairs, with draws of both phases at a rate and by
  fraction, a heater and a subcooled reflux, and a reflux subcooled to a
  given T with a spec and with a duty (3.6e-9). On NRTL with a duty spec
  (7.2e-9).
- **The check refuses each planted defect,** naming the stage:
  - a liquid flow moved by 1e-8, just past the tolerance, as a component
    balance;
  - T moved by 1e-6 K, as ln f;
  - a bottoms spec 1e-7 off;
  - a Margules liquid past its spinodal (A = 3 at x = ½; it passes at
    A = 1);
  - one phase twice;
  - a negative flow, at its own stage past the condenser's larger block.
- **A draw by fraction** takes that fraction of its phase leaving the
  stage, liquid and vapour.
- **Every Config refusal,** a feed below its stage's pressure taken with a
  warning, and a component in no feed left out.

**Planted mistakes: 22.**
- 16 caught.
- 5 caught only once tests were added or tightened:
  - a liquid draw's fraction taken as its ratio, and a vapour draw at a
    rate's derivative (the draws above);
  - the subcooled-to-a-T reflux's ∂T_out/∂T, in the condenser's own energy
    row and in the stage below's (the duty case above);
  - the component balance's tolerance loosened 1000 times (the balance test
    once tripped the energy balance instead, and passed).
- 1 explained: E's ∂ln φ/∂n taken transposed, which is the same matrix, as
  n·∂ln φᵢ/∂nⱼ is symmetric for a consistent model.

**Found:**
- **Two duties don't make the equations square in practice**: specs belong
  in step 2 (above).
- **Differences mislead at a trace or a zero.** A trace's flow (1.6e-8 mol/s)
  moves its rows by less than their rounding at a step relative to itself,
  so the Jacobian test takes a third, absolute step. At the test state
  s = 0.4 and R = 2.5 the reflux row's ∂/∂l is exactly 0, and noise over a
  zero looked like a gap of 6e-5: the state's s is 0.3.
- **mpmath's Newton stops at |F| = 3e-36 at R = 1e5,** the reflux row's
  terms being 5e4 times the feed: its tolerance is 1e-33.
- **The check named the wrong stage** for a variable that wasn't positive,
  taking every block as the condenser's size; fixed, and tested.

### 3. Block-tridiagonal LU — done
`numeric/block_tridiagonal.v` (D6): block Thomas, with partial pivoting
inside each diagonal block, a growth report, and a singular block named by
its index.

**Tests:**
- against the dense LU, on random and on column-shaped systems;
- conditioning near singular;
- no allocation in a solve after the first, as `Cubic.work()` holds.

**Built:** [numeric/block_tridiagonal.v](../numeric/block_tridiagonal.v):
`BlockTridiagonal` (blocks of any sizes, `dense()` for tests) and
`BlockLU`. It factors by the matrix Thomas algorithm into storage made once,
with partial pivoting within each reduced diagonal block. A pivot no larger
than sⱼ·ε·max|Dⱼ| is a `BlockSingularError` naming the block; `growth` is
max|U| over the largest entry.

**Tests** ([numeric/block_tridiagonal_test.v](../numeric/block_tridiagonal_test.v)):
- **Seader, Henley and Roper's Example 10.7,** found in step 0: three 3×3
  blocks, every ΔX = 1 to 1e-14, and B₁⁻¹C₁ as printed. The book's text
  loses its minus signs, but the matrix as read checks itself: its row sums
  are the printed right-hand side, and B₁⁻¹ worked from it has the printed
  magnitudes.
- **Against the dense LU** on 200 random systems of 1 to 9 blocks of 1 to
  8: backward error 3.0e-16 (1.35ε) at worst, solutions 8.8e-16 apart.
- **Column-shaped systems** of 2 to 10 components and 15 to 80 stages, a
  condenser's block one larger: backward error ≤ 5.9e-17, growth 1.05 to
  2.4.
- **A singular block named,** singular as given (block 2) and singular
  only once reduced by the block above (block 1). A block 1e-9 from
  singular still solves backward stable (≤ 1e-14), as the dense LU does.
- **Growth:** 1.014 on a diagonally weighted system, 1e6 where a tiny B₀
  grows D₁.
- **A block singular to rounding,** [1 √2; √2 2], whose pivot comes out a
  few ε rather than 0, is refused by the tolerance.
- **No allocation** in 200 factors and solves after the first.

**Planted mistakes: 8,** all caught. One (refusing only a zero pivot)
first didn't build (it left the tolerance unused, an error under `-W`).
Rewritten, it survived the exactly singular blocks, and was caught once the
block singular to rounding was added.

### 4. Naphtali–Sandholm — done, with D6 and criterion 3 amended, approved on 2026-11-29
`columns/newton.v`:
- Newton on D5's MESH, with D7's step limits and line search;
- D8's start;
- the condenser's and reboiler's specs, until step 6 generalises them.

**Tests:**
- criterion 3's idealised columns to 1e-12;
- quadratic convergence measured;
- PR and NRTL columns checked by D9's check.

**Built:**
- **The bordered system** (D6 as amended here). Step 2's spec rows sat in
  the condenser's and reboiler's blocks, which a spec on another stage
  can't. So the duties, a total or mixed condenser's s, and each free
  draw's ratio (step 6) are the border's unknowns u, and its rows are a
  total condenser's energy balance and the specs. A, the stages' rows in
  their variables, keeps every other energy balance and stays block
  tridiagonal, every block 2C + 1. A total condenser's block holds its M
  and E rows and the scale row V₀ = L₀, and is regular: with s and its
  energy balance in it, its block was singular (a direction that scales l
  and v and moves s), and step 0's prototype had hidden that by solving
  densely. [columns/mesh.v](../columns/mesh.v): `rows`, `jacobian`
  (`ColumnJacobian`: A, B, C, D), the scale row, the border's columns of
  the M and H rows.
- [columns/newton.v](../columns/newton.v): `newton`, Naphtali–Sandholm.
  - Each step is solved by the Schur complement: X = A⁻¹B and y = A⁻¹F
    from A's one block factorisation, then (D − CX)Δu = −G + Cy, a system
    of the border's size, and Δx = −y − XΔu.
  - A's rows are each scaled by their largest entry, F's and B's with
    them, in place of D7's columns by their flows (its amendment in step
    0, for the prototype's dense LU): see the deep trace, below. B's and
    D's columns are scaled by each unknown's size: a duty by itself (href
    at least), a ratio by itself. Near total reflux a duty is 1.5e11 W and
    s 1e-5, and the Schur complement unscaled was singular to the LU's
    test.
  - D7's limits: the whole step scaled for 10 K in T, each flow and ratio
    held to a tenth of itself, then a backtracking line search on
    |(F, G)|₂; within 1e-6 of every row's terms the step is taken whole.
    Each step's largest T move is recorded (`t_moves`).
  - **Converged when every row is within 1e-12 of its terms' size**
    (`row_scales`): a stage's M and H rows over the flows through it over
    the feeds', a spec over its larger side. At R = 1e5 the flows are 5e4
    times the feeds', the rows' rounding 1.4e-11, and an absolute 1e-12
    was never met.
  - Then D9's check; a failure is a `SolveError` with the method, the
    iteration, and the worst row's size and place.
- [columns/start.v](../columns/start.v): D8's start, as amended in step 0.
  A spec that fixes a name outright (`bottoms.F = 55 mol/s`, either way
  round) gives the products' flows and the reflux; then the file's
  estimates; then a sharp split by K. Each stage's liquid is linear between
  the products' compositions at its bubble point, the flows by constant
  molar overflow, and the duties from the energy balances at the start.
  Columns with one end, or none, take step 7's start.
- [columns/idealised/](../columns/idealised/idealised.v): step 2's
  test-only phase models, `Alpha`, `ConstK` and `Twin`, moved out of the
  test files into a submodule of their own, since three test files share
  them and each builds alone.

**Tests** ([columns/solve_test.v](../columns/solve_test.v), and
[columns/mesh_test.v](../columns/mesh_test.v) moved to the border):
- **Criterion 3:** from D8's start, Naphtali–Sandholm reaches mpmath's
  answer on six of the seven idealised columns, each variable to 5.6e-15
  of itself and the border to 1.1e-15, in 2 to 9 iterations, recorded. At
  R = 1e5 they agree to 3.2e-10 (criterion 3 as amended here).
- **Quadratic convergence,** measured on three columns: the norms fall
  1e-4 → 6.3e-9 → 1.9e-15.
- **PR and NRTL** (step 0's columns): the prototype's answers, stage 1 at
  295.4091792138 K and the condenser at −1967.549846 kW on PR, stage 1 at
  337.9263029848 K on NRTL, in the prototype's 10 and 6 iterations; the PR
  column specified by its distillate's propane comes back to its bottoms
  flow to 1e-8.
- **A failure says how far it got:** a bottoms flow above the feed's ends
  as a `SolveError`, 13 iterations in, the spec the worst row at 0.43.
- **A deep trace:** n-octane and n-decane in the depropanizer's feed reach
  its distillate at about 1e-20 mol/s; the strategy and Naphtali–Sandholm
  alone agree (to 1.8e-14 mol/s in a flow below 1e-10, as its M rows
  allow).
- **D7's 10 K:** from estimates 30 to 40 K low on NRTL, no step moves a T
  more than 10 K, and one takes all 10.
- The fixture's total condensers carry s in the border, as the column does
  (`tools/gen_m7_mesh.py`, made again; it reproduces byte for byte). Its
  seven answers still solve reflux's equations to 2.7e-15 of their terms,
  and the Jacobian, the border's rows and columns too, is exact to 1.3e-6
  (the Kremser case's traces), 5.1e-7 (R = 1e5's), and 8.2e-9 elsewhere.

**Planted mistakes:** with step 7's, below (50 for the bundle).

**Found:**
- **`Expr.uses()` lists an expression's definitions, not its names,** so
  the start saw no spec and took the distillate from the K split (30 mol/s
  against the spec's 45): 18 iterations of short steps where 6 do. The
  start walks the tree for its names (`slots_in`).
- **The border's scaling was applied to Δu before Δx was formed from it,**
  and every column with a border failed. Δu is scaled back after Δx.
- **A total condenser's block was singular** with s in it (above).
- **The distillate's propane fraction has two answers** near D = 40 mol/s
  on the depropanizer, where ethane and propane are all of it (61.4 mol/s
  the other): a purity spec near its maximum isn't a test of anything.
- **Scaling the columns by their flows wasn't enough** (D7 as amended in
  step 0): with a 1e-20 mol/s trace, its M row was that small in every
  entry, and the condenser's block failed the pivot test (5.5e-22 against
  1.2) from both starts. Found while writing a test for a planted mistake
  that survived (below). A's rows are equilibrated now, and with them the
  columns' scaling changed no test, the deep trace's included (a second
  planted mistake survived), so it went: the block LU's pivot test is
  each block's own, where the prototype's dense LU had one for the whole.
- **The line search halved a step at 6.2e-11** at R = 1e5, its residual
  at its rounding: within 1e-6 the step is taken whole. Judging the search
  by the scaled residual instead cost the PR column 16 iterations against
  10, weighting the E rows over the balances.

### 5. Inside-out, and the strategy — done, with D7 amended, approved on 2026-11-29
`columns/inside_out.v`:
- Russell's inner and outer loops (D7);
- D7's strategy: inside-out, then Naphtali–Sandholm, falling back to Newton
  from the start.

**Tests:** the same columns as step 4; inside-out's answer as Newton's
start; iterations recorded, which can't grow.

**Built:** [columns/inside_out.v](../columns/inside_out.v).
- **The simple models,** fitted at each stage's T* from the phase model:
  ln Kᵢ = ln αᵢ + A − B/T, B the slope of Russell's weighted base
  (wᵢ ∝ yᵢ∂ln Kᵢ/∂(1/T), from the exact ∂ln φ/∂T). The base's value cancels
  between α and A, so it's 0 at T* (a planted mistake in it survived, and
  its code went). Each phase's enthalpy is linear in T about T*: each
  component's ideal-gas part by its Cp there, the departure by its Cp's
  departure (D7 as amended here).
- **The inner loop's unknowns** are ln S_b,j for every stage a vapour leaves,
  and the log of every ratio a stage's phase is drawn by: s, each free
  draw's, and each rate draw's, whose rate is then an equation. Given them,
  each component's flows are one tridiagonal system (an M-matrix, so every
  flow is positive), each stage's T its liquid's bubble point in the simple
  model, and the equations are the energy balances of the stages without a
  duty (each over its terms' size), the specs and the rates. Duties are
  their stages' energy balances. Newton (`numeric.newton`, a line search)
  on a Jacobian by forward differences (D7 as amended here).
- **The outer loop** fits the models again at the inner answer until they
  agree with the phase model there, each ln K and each phase's molar
  enthalpy over RT, to 1e-2; then Naphtali–Sandholm finishes. At 1e-2 the
  PR columns took 7 or 8 iterations in all (5 outer, 3 Newton); at 1e-6, 11
  to 13 (12 outer, 1 Newton), an outer iteration costing a Jacobian's calls
  to the phase model.
- **Refused** where K doesn't depend on T (constant K): T can't come from
  K_b. The strategy then runs Naphtali–Sandholm from the start.
- **`solve`** is the strategy (`Method`: `auto`, `newton`, `inside_out`),
  and a `Solution` says which ran, inside-out's iterations, and why it fell
  back, if it did.

**Tests** ([columns/solve_test.v](../columns/solve_test.v)):
- **Criterion 3's columns:** on constant α the simple models are the model,
  so one outer iteration (3 to 5 inner) gives the answer, and
  Naphtali–Sandholm needs 0 or 1 more; R = 1e5 too, once the inner rows
  were scaled by their terms. On constant K, inside-out refuses and the
  strategy falls back, saying why. Each answer is mpmath's as in step 4.
- **PR and NRTL:** the strategy's answers are Naphtali–Sandholm's from the
  start, to 8.9e-14, in 5 outer, 19 inner and 3 Newton iterations (PR), and
  4, 20 and 3 (NRTL), recorded.
- **Why the strategy:** a purity on a partial condenser's vapour, with a
  free draw and a draw at a rate, which Naphtali–Sandholm from the start
  doesn't solve (its blocks go singular after 45 iterations), and the
  strategy does, in 5, 35 and 3.
- **Forcing inside-out** on constant K is its own error, not a fallback.

**Found:**
- **The ideal-gas enthalpy is a quadrature** for ChemSep's equation 16, at
  every inner evaluation: step 6's test of every name took 19.6 s, 8.0 s
  with it linear in T about T*. The rest is speed for step 15.
- **The inner rows needed their terms' scaling,** as Newton's convergence
  test did: at R = 1e5 the inner loop stalled at 3e-7.
- **An end stage's T as a spec** (the bottoms' or the distillate's) isn't
  met by the first inner loop in 100 iterations (it stalls at 0.075);
  the strategy falls back, and Naphtali–Sandholm from the start solves it
  in 9. An interior stage's T goes through inside-out. For step 12's sweep.

### 6. Specs as equations — done, with D10 amended, approved on 2026-11-29
`columns/specs.v` (D10):
- the column's names bound in `expr`;
- the degrees of freedom counted;
- each spec's tape giving Newton's rows, and inside-out's spec variables.

**Tests:**
- every spec kind met, and checked from the solution;
- every refusal at its line;
- a spec's derivatives against differences.

**Built:** [columns/specs.v](../columns/specs.v).
- **The names** (D10 as amended here): `reflux_ratio` and
  `condenser.duty` with a condenser, `boilup_ratio` and `reboiler.duty`
  with a reboiler; each product's `.F`, `.T`, `.n[c]` and `.x[c]`
  (`distillate`, `vapour`, `bottoms`, each draw by its name); `feeds.F` and
  `feeds.n[c]`; and `stage5.T`. A component by its name, lower-cased, or a
  key the file gives; one with a hyphen quoted, `x['n-butane']`, as `expr`
  asks.
- **Specs** are `expr` equations, one tape for all, refused with their
  number, text and `expr`'s reason: a name the column hasn't, a component
  it hasn't, sides of different units, a bound rather than an equation,
  text that doesn't parse, or a count that isn't the degrees of freedom.
- **A spec's row** is lhs − rhs over its scale (a flow's the feeds', a
  power's href, a T's 100 K, else 1), its derivatives the tape's through
  each name's own (`Dep`), into C and D.
- **D10's free draws:** a draw with neither a rate nor a fraction has its
  ratio in the border and takes a spec (stage.v, mesh.v, check.v).
- **A product's composition is its stage's phase's,** so no ratio or rate
  enters it; its derivative in a free draw's ratio had been ε of terms that
  cancel, where it's exactly 0.
- `simple_specs` gives D8's start each name a spec fixes outright, and
  inside-out takes the specs as its rows.

**Tests** ([columns/specs_test.v](../columns/specs_test.v), and the
derivatives in [columns/mesh_test.v](../columns/mesh_test.v)):
- **Every kind of name, met and checked:** each set of specs written from
  one answer's values gives that answer again, to 1.4e-12 (held to 1e-10):
  the boil-up ratio, either duty, `0.4*feeds.F`, a bottoms fraction, a
  recovery against `feeds.n`, a stage's T, an end's T, a T in °C, a ratio
  of two fractions, and a sum of two flows; on a partial condenser with a
  free draw and a draw at a rate, the vapour's fraction, flow and T, the
  free draw's propane, and a sum of two draws' T; on a mixed condenser,
  its distillate, the bottoms' fraction and the condenser's duty.
- **Every refusal,** with the spec's number, its text and why.
- **Every name's derivatives** against central differences, on PR with
  every draw kind and both free kinds, total, partial and mixed
  condensers: 3.6e-9 at worst. The test now takes off each difference's
  own rounding (64ε of the row over 2h): x_a/x_b's derivative in a third
  component is exactly 0, and its difference 3.6e-11.

### 7. Absorbers, strippers and draws — done, with D8 amended, approved on 2026-11-29
D11's configurations:
- absorbers and strippers, reboiled absorbers and refluxed strippers;
- partial and mixed condensers, subcooled reflux;
- side draws and heaters.

**Tests:** Kremser on the constant-K model; each configuration on PR and
γ–φ; ChemSep's acetone absorber, NRTL with Henry's law.

**Built:**
- **The start for one end or none** (D8 as amended here): the tridiagonal
  balances at constant K, then, with a condenser or a reboiler, the
  bubble-point method's passes without its energy balances (each stage's T
  its liquid's bubble point, K again, five balances at most, until no T
  moves 0.1 K). A reboiled absorber's reboiler had started near its
  feeds' T, 120 K low, and Newton wandered. Not for an absorber or a
  stripper: its light gas makes its stages wide-boiling, where the
  passes run away, as the bubble-point method does (the sum-rates
  method's case); its T is its feeds'.
- **A feed the flash can't take is a vapour** at the T where a vapour has
  its enthalpy: the acetone absorber's air has no water, so its nitrogen
  has no solvent for its Henry's-law constant, and no liquid can be had.
- **`thermo.GammaPhi` says where it has no state** (`thermo.NoState`, M5b's
  interface): a T outside a correlation's range. A PH flash of pure liquid
  water at 330 K on NRTL stepped from Tsat to 249 K, below water's vapour
  pressure's fit, and failed; it now steps back
  ([components/gamma_phi_test.v](../components/gamma_phi_test.v)), and the
  γ–φ fluid's nine dependents' tests pass unchanged.

**Tests** ([columns/configs_test.v](../columns/configs_test.v)), each
column solved by the strategy and checked, every one by inside-out then
2 or 3 Newton iterations, each count recorded:
- **Kremser** on constant K, A from 0.5 to 3 (and 1, where it's N/(N + 1))
  and N from 1 to 12: to 5.0e-7, the trace's own share of L/V.
- **On PR:** a lean-oil absorber (8 stages, 30 bar) and a stripper with a
  stripping gas, no specs; a reboiled absorber with a recovery spec and a
  refluxed stripper with a reflux ratio; the depropanizer saturated,
  subcooled 5 K and to 280 K (more condenser duty each, the distillate at
  its T); draws at a rate, by a fraction and free, a side reboiler and an
  intercooler, with a pressure drop.
- **On NRTL methanol–water:** a live-steam stripper, a reboiled absorber
  (whose pure-water feed found the flash's failure above), a refluxed
  stripper, and partial and mixed condensers.
- **ChemSep's acetone absorber** (`AcetoneAbsorber_HenrysLaw.sep`): 10
  stages at 1 bar, water at 30 °C on top, air with 1% acetone at 80 °C
  below, NRTL with nitrogen by Henry's law (IAPWS's constant, M6's D6):
  solved and checked, most acetone absorbed. Its numbers against ChemSep's
  are step 13's.

**Planted mistakes (steps 4 to 7): 50,** in two rounds: 43, then 7 more
on the code the first round's survivors changed, with three of the
survivors run again.
- **44 caught** as first run.
- **2 caught once tests were added:** D7's 10 K limit lifted (the 10 K
  test, from estimates 30 to 40 K low, with each step's T move recorded),
  and a free vapour draw's flow off by 1e-8 in the check (a free vapour
  draw a large share of its stage, in the draws test).
- **4 survived, and their code went:**
  - inside-out's base value, an equivalent mistake: it cancels between α
    and A, so it's 0 at T*;
  - the Schur complement's rows equilibrated, and the inner loop's spec
    rows over their larger side: no column needed either;
  - the columns' scaling by their flows. Its first test, the deep trace,
    found that A's rows needed equilibrating (step 4, found); once they
    were, the columns' scaling survived again, and went.

### 8. Format 6, report format 6 and the flowsheet — done
The makers for `column` and `shortcut_column` (D14) and report format 6
(D15); D13's `vapour_pressure` was dropped in step 0. Then the column in
the flowsheet:
- `Warm`, starting from its last profile;
- `Energies`, for its duties;
- M8's studies, specs and optimisations over its inputs.

**Tests:**
- every key, and every refusal at its line;
- a recycle through a column;
- a study over a column's reflux ratio, warm against cold;
- the new golden reports.

**Built:** [columns/unit.v](../columns/unit.v) (`ColumnUnit`, `ShortcutUnit`:
feeds from inlets, products the states of their stages' phases, duties and
heaters as energy streams, `Warm`, `Energies`), [columns/makers.v](../columns/makers.v)
(D14's keys; the column laid out at load with stand-in feeds, by a new
`layout` split from `new_column`, so a bad stage, draw or spec is refused at
its table); `flowsheet/staged.v` (`ColumnResult`, `ShortcutResult`,
`phase_stream`); report format 6's `column` and `shortcut`; `Section.note`
and `vary.v`'s `written` for an equation, so `unit.col.specs[0]` is a key to
vary; the failure `column_failed`; `flowsheet.Resumes`, a column in a
recycle starting each pass from its last (M4's units and the reactors don't,
so their bits stand). Keys named here: `reflux_T`, `subcooling`,
`estimates`, `method`; a shortcut's `recoveries = [lk, hk]`.

**Tests** (`columns/flowsheet_test.v`, `columns/golden_test.v`): step 0's
column from a file to its answer; every key at once; every refusal at its
line; a recycle (resumed); a study over the reflux ratio, warm and cold
equal to 1e-9; a flowsheet spec on `unit.column.specs[0]`; every column
number varied; the report's keys against report-format.md. Every existing
golden written again in report format 6: number for number the same.

**Found:** V 0.5.2 calls an embedded interface's method through a smart
cast as a C function it never wrote (v-for-go); `expr`'s unknown-scope
message wants nouns, so a column's scopes are `end`, `product`, `stage`.

### 9. Models per unit (D16) — done
`[model.NAME]` tables, a unit's `model`, the crossing rule and its
reported jump.

**Tests:**
- a PR reactor feeding an NRTL column;
- the whole flowsheet's balance with the jumps;
- every existing golden report's bits unmoved.

**Built:** `[model.NAME]` read beside `[model]`; a unit's `model`;
`Placed.model` and `fluid`; each pass flashes a stream made in another
model again at its T and P (`Solver.crossed`), its jump in `Solution.crossings`
and counted in the whole balance; tears in their maker's model; report
format 6's `models` and `crossings`. **A feed is read in the model of the
unit that takes it** (D16 named only made streams), so it never jumps.

**Tests** (`flowsheet/models_test.v`, `columns/flowsheet_test.v`): a PR
cooler into NRTL units, the jump against the two models apart to 1e-9, the
balance closing only with it; a PR cooler feeding an NRTL column; the
refusals; every golden's numbers unmoved, compared as text.

**Found:** a γ–φ fluid refuses a Henry's-law solute with no solvent of its
constants present even at zero flow, so pure methanol can't cross into
NRTL with CO and H₂ as solutes (the methanol flowsheet mixes in its water
first).

### 10. The heat exchanger (D17) — done
`flowsheet/exchanger.v`: each spec kind, zones along the H–T curves, and
the cross check.

**Tests:**
- ε–NTU's closed form by mpmath on single-phase constant-Cp cases;
- a condensing hot side;
- a cross refused, saying where.

**Built:** [flowsheet/exchanger.v](../flowsheet/exchanger.v): the five
specs; curves at 24 steps of the duty plus each side's bubble and dew
points; UA by zones' LMTD; the approach and UA by Brent below Q_max (the
curves touching at the limit itself handled); the cross check; report
format 6's `exchanger`. `tools/gen_m7_exchanger.py`, `testdata/m7_exchanger.json`.

**Tests** (`flowsheet/exchanger_test.v`): 24 ε–NTU cases to 3.3e-13, each
by UA, approach and duty; every spec on PR liquids; condensing steam, its
plateau on the curve; an internal cross refused with where; the file.

### 11. Reference flowsheets and CAT 1 — done
Goldens:
- a two-column train;
- water and 1-butanol across their heteroazeotrope: two reboiled strippers,
  a condenser and a decanter, with a recycle (Luyben, 2008);
- methanol and water after Tutorial 2's reactor (D16);
- CAT 1 with D18's splitter and the reactor's warning fixed.

**Done,** with D18 amended, approved on 2026-11-30.
`two_columns`, `butanol`, `methanol_column` and `cat1` flowsheets and
goldens; the splitter by an outlet's flow (`flowsheet/split_test.v`); the
warning by extent (`reactors/flowsheet_test.v`). CAT 1's duties are DWSIM's
within 0.3 kW (preheaters 43.858 and 50.538 kW).

**D18 amended:** the threshold is a millionth of the flow, not its
rounding. CAT 1's afterburner, stoichiometric O₂ at 800 °C, is 1.4e-7 and
4.2e-7 past equilibrium for CO and H₂ (K ≈ 1.7e18, not D18's 1e100), so
the rounding rule still warned. Tutorial 2's warning is unchanged.

**Found:** ChemSep's NRTL for water–1-butanol has a binodal nearly flat in
T (organic 0.40–0.41), so the decanter's organic layer splits again on a
column's top stage; the flowsheet uses UNIFAC-LLE (0.457 → 0.436), with
boil-ups high enough that the top stages stay single-liquid.

**For 0.8.0's CHANGELOG entry (step 16):** formats 6, the new goldens, all
ten old goldens written again in report format 6 (numbers unmoved), the
warning's extent rule, the γ–φ PH fix.

**Planted mistakes (steps 8 to 11): 30,** all caught: eight in the
exchanger (its curves, LMTD, the boundaries, the cross, the duty's limit,
the pinch at the cap, the pressure drop), four in the crossings, one each
in the feeds' fluids, the resume and the equation's rewritten side, three
in the splitter by flow, three in the warning by extent, six in the column
unit (its stages' H, the resume, the condenser's duty, a feed's K, a
spec's residual, the shortcut's top), three in the column's maker.

**The full tcc check:** 160 of reflux's own test files (447 with the two
worktrees inside the tree); fmt and vet passed, and 159 passed.
`columns/mesh_test.v` failed: its side draws were named `liquid` and
`vapour`, and step 8's name check keeps `vapour` for the column's own
product, so a spec `vapour.F` can't mean two streams. Renamed `side liquid`
and `side vapour`, it passed alone; the build and the smoke runs (with the
depropanizer solved) then passed by hand.

### 12. Robustness — done, with D7, D8 and criterion 7 amended, approved on 2026-12-01
`tools/column_sweep.vsh` and `docs/column-robustness.md` (D20).
- Every unexplained failure becomes a test case, and is fixed or explained.
- ChemSep's outcomes on the same cases are recorded beside reflux's.

**Done,** with D7 and D8 amended, approved on 2026-12-01,
and criterion 7 amended, approved the same day (below). `columns/robustness`
(`robustness.v`, `report.v`, `robustness_test.v`), `tools/column_sweep.vsh`,
`docs/column-robustness.md`, `columns/continuation.v` and its test
(`columns/continuation_test.v`); the start, Naphtali–Sandholm, the strategy
and the check changed as below; ChemSep's outcomes in
`testdata/m7_sweep_chemsep.json` (step 13's script).

**The set:** 1,200 seeded columns (seed 20261130):
- hydrocarbons on PR (40%), 2 to 6 of 18, 1 to 30 bar;
- polar mixtures on γ–φ (40%), 2 to 4 of 12, 0.3 to 5 bar, NRTL where the
  bank has every pair and UNIFAC where it doesn't;
- absorbers (20%), water (half with acetone, methanol or ethanol) taking up
  1 to 3 of 6 gases by Henry's law, 1 to 20 bar, 3 to 30 stages;
- the distillations 3 to 80 stages, a total condenser or (one in five) a
  partial one, the feed on any stage between, at its bubble point or a
  vapour fraction drawn; four spec pairs, (D, R) and (B, boil-up) raised
  where by constant molar overflow less than 40% of the top's vapour would
  come from the reboiler or less than 40% go back as reflux, (R, purity)
  and (recovery, recovery) drawn freely.

Each answer is checked again from scratch (D9), each failure classified: a
split proved by the check's tangent-plane test, a refusal on the two pairs
not feasible by construction, or unexplained.

**Found and fixed:**
- **The start's reflux from a boil-up ratio left out the feeds' vapour**
  (case 6: R 0.2 where the column's is 0.67). D8 amended.
- **A trace's Newton step was rounding** (case 53, ethylene and n-heptane
  at 200 K): a trace of 5.7e-42 mol/s got a step of 1.4e-26, the solve's
  rounding relative to the largest flows, and no step along it lowered the
  residual. The step is now solved with each flow's column scaled by the
  flow, and unscaled where that can't be solved: the two-column golden's
  deethanizer, from D8's start, met a block singular to the scaled step's
  precision. D7 amended.
- **D7's tenth-a-step flow limit lost a trace's E row** (case 30, 72
  stages): in a long pinch a trace's two flows are both asked to vanish,
  both fall a tenth, and their ratio, the E row, stays 8.9e-8 out. A flow
  the step takes below a tenth now falls by the log step, at least a
  hundredth. D7 amended.
- **Long pinched columns** (60 to 80 stages, every stage past 30 or so
  alike) failed every method: continuation in the stages, the column
  solved with each run between its fixed stages halved and stretched back
  through its pinches (`continuation.v`). D7 allowed it as an amendment.
- **A stage whose start liquid would split had no bubble point,** and the
  start failed: its T is now its neighbours'. D8 amended.
- **An E row at denormal flows can't converge below its logs' rounding**:
  its scale includes it, in the test and the check alike; `log_rounding`'s
  own ε·m underflowed to 0 for a denormal, found by its test.
- Tried and taken out: B at least T* in inside-out's simple models (a
  negative B, near a light compound's critical point, gives no bubble
  point): no outcome moved.

**The outcomes:**

| | First run | After step 12 |
|---|---:|---:|
| Solved, and checked again | 661 | 814 |
| A split, proved | 4 | 7 |
| Refused, on (R, purity) or (recovery, recovery) | 382 | 305 |
| **Unexplained** | **153** | **74** |

After step 12, by family: hydrocarbons on (D, R) 29 unexplained of 125
and on (B, boil-up) 34 of 112; polar mixtures 7 of 106 and 3 of 132;
absorbers 1 of 262 (153 and 4 in the first run). 537 columns were solved by
inside-out then Naphtali–Sandholm (3 iterations at the median), 131 by
Naphtali–Sandholm from D8's start (13), 146 from fewer stages (6).

**The unexplained:**

- 63 are hydrocarbons on (D, R) and (B, boil-up), nearly all wide-boiling
  (ethylene or propylene with p-xylene, n-nonane or n-decane), many of them
  long; inside-out's inner loop fails on its first models and Newton from
  D8's start or a shorter column's answer doesn't converge. Case 81
  (ethylene, propylene and p-xylene at 20 bar, B and a boil-up of 1.21)
  solves at a boil-up of 6, and continuation in its boil-up from there
  solves down to 3.3, its iterations climbing (8, 9, 12, 35), and fails
  below 3.2: a turning point, as columns specified by molar flows and
  ratios with heat effects can have (Jacobsen and Skogestad).
- 10 are polar, several of them liquids near a split (case 14, water,
  methyl ethyl ketone, 1-butanol and chloroform: its shorter columns prove
  a split, the column itself unproved).
- 1 absorber (case 750): Newton from its shorter column's answer converges
  linearly (1.5% an iteration on a trace of acetone), and stops at 50.
- Two of the 74 (750 and 1101) were solved before the stretched start took
  its pinches (the planted mistakes found it copying each stage above) and
  `log_rounding`'s underflow was fixed.

**ChemSep LITE on the same cases** (from its automatic start, at 1e-8, 100
iterations or 15 s, four at a time): it converged on 278 of the 719 it can
model (the script writes no UNIFAC groups, and ChemSep's two specs are its
condenser's and reboiler's, so (R, purity) can't be put), failed on 267,
gave no answer in 15 s on 106, and on 68 "converged" to an empty column:
case 81's, in 2 iterations, has flows of 1e-7 to 1e-16 kmol/s between its
stages and T jumping 185, 422, 208 K, so a convergence with any interstage
flow below 1e-6 of the feed counts as a failure. On reflux's 74
unexplained: 22 converged, 3 failed, 23 no answer, 17 empty columns, 9 not
modelled. Of the 543 reflux solves that ChemSep can model, ChemSep
converges on 244 and fails on 299.

**ChemSep's 22 aren't all infeasible for reflux:** from ChemSep's answer,
Naphtali–Sandholm converges and passes the check on cases 408, 650 and
1006 (2, 13 and 2 iterations); case 128's can't be tried (its printed
fractions round a trace to 0). So some of the 74 have answers that
reflux's start, inside-out and the fallbacks miss, and ChemSep's simpler
start finds.

**For the owner, criterion 7:** "No failure is unexplained on (D, R) and
(B, boil-up ratio), which are feasible by construction" isn't met: 63 of
the 74 are on those pairs. Two kinds are mixed in them. Some have no
answer on the branch reflux follows (case 81's turning point; columns
specified by molar flows and ratios with heat effects can have them,
Jacobsen and Skogestad), and feasibility by constant molar overflow
doesn't promise one. Others have answers reflux's strategy doesn't reach
(408, 650 and 1006 converge from ChemSep's answer). Two ways on:
- more solver work in step 12 first, starting with D8's start for
  wide-boiling columns (ChemSep's automatic start finds those three), each
  remaining failure then proved infeasible or fixed (recommended);
- or amend criterion 7 to record the unexplained as a number that can't
  grow, each listed with its reason, the solver work left for later.

The owner chose more solver work (2026-12-01): its write-up follows the
planted mistakes below.

**Planted mistakes (steps 12 to 15): 20,** in a scratch copy (columns'
newton, continuation, start, check, robustness and idealised code): 18
caught, 4 of them after a test was added (the pinch's choice, the start's
boil-up, the feasibility rule's raise) or the mutant rewritten (one that
didn't build); 2 explained: the flow limit's floor at a hundredth (any
floor that keeps a flow positive passes: unbounded it underflowed to 0)
and the E rows' denormal scale in the convergence test (no test column
reaches denormal flows; `log_rounding` is tested alone, and the check's use
of it is caught). The tests added found two bugs: `log_rounding`'s ε·m
underflowing to 0 for a denormal (an infinite scale, any E residual
there accepted), and `stretched` copying each missing stage's neighbour
above where it meant its run's pinch.

**More solver work, at the owner's word (2026-12-01): D8's linear-T start,
tried second.** D7 and D8 amended again, approved on 2026-12-01.

- **Why the three missed:** in 408, 650 and 1006, which converge from
  ChemSep's answers, the real profile jumps within a stage or two of the
  condenser to a nearly pure heavy liquid, and the rest of the column sits
  near the bottoms' bubble point. D8's products' start puts each stage's
  liquid on a straight line between the products', so most of its stages
  are near the lighter product's bubble point: 408's top stage starts at
  294 K, ChemSep's answer has 440 K. At a partial condenser it also gives
  the top stage's liquid the vapour product's composition.
- **Tried first, the bubble-point method's passes** after the start, as a
  one-ended column takes them: 408 settles in 7 passes; 650 and 1006 never
  do, a composition front climbing to the top, collapsing and climbing
  again, still moving 40 to 80 K a pass after 30. Damping the T update
  (0.5, 0.3) doesn't settle them. The flows are held by constant molar
  overflow, and with heat effects that large (1006: L 288 and V 370 mol/s
  inside, against ChemSep's 356 and 439) those flows have no consistent
  profile.
- **The linear-T start:** T linear from the top product's bubble point
  (its dew point at a partial condenser, midway at a mixed one) to the
  bottoms' bubble point, as Seader, Henley and Roper start the bubble-point
  method (3rd ed., §10.3.2, p. 382, which is also D8 as first approved);
  each component's flows from its balances at constant K at those T, at the
  same flows, in place of D8's first flash of the feeds (step 0's singular
  Jacobian). It solves all three, 1006 by inside-out at once.
- **Neither start contains the other.** Alone over the 1,200 the linear-T
  start solves 865 against the products' 814. It loses 7 (147, 409, 440,
  469, 733, 967, 1158) and gains 26 of the 74 unexplained and 32 refusals.
  So it comes second: where every attempt from the products' start fails,
  the strategy runs again from the linear-T start (its shorter columns from
  that start alone), the method naming it and the first start's failure
  kept as the fallback. Every column solved before keeps its answer bit for
  bit, so no golden moves.
- **Tried and taken out:** normalising each stage's liquid and vapour to the
  constant-molar-overflow flows after the balances, as Seader et al. advise
  for the bubble-point method. The constant-K balances can trap a
  component whose K is below 1 in a cold middle and above 1 in a hot
  bottom: 703's start carries 10¹² mol/s of propane. Normalised, the start
  kept 23 of the 26 and 29 of the 32, and added 1 of the 48 below.
- **Measured in the same session:** a column that fails now runs both
  chains, so the sweep took 4,842 s against 2,620 (the linear-T start's own
  run of the 1,200 shared the machine for its first half). A column solved
  from the products' start costs what it did.

| | After step 12 | With the second start |
|---|---:|---:|
| Solved, and checked again | 814 | 872 |
| A split, proved | 7 | 7 |
| Refused, on (R, purity) or (recovery, recovery) | 305 | 273 |
| **Unexplained** | **74** | **48** |

By family: hydrocarbons on (D, R) 10 unexplained of 125 (29 before) and on
(B, boil-up) 27 of 112 (34); polar mixtures 7 and 3, as before; absorbers
1. 537 columns were solved by inside-out then Naphtali–Sandholm, 131 by
Naphtali–Sandholm from the products' start, 200 from fewer stages (146
before: a shorter column now may solve from the second start), and 4 from
the linear-T start itself. The 32 refusals solved show what a refusal on
(R, purity) or (recovery, recovery) was: a failure on a pair that needn't
have an answer, not a proof that it has none.

**ChemSep on the 48:** it converges on 6, fails on 33, and can't model 9.
From its answers Naphtali–Sandholm converges and passes the check on 360
and 703 (2 and 17 iterations), so those two have answers both starts miss.
665's answer has a top stage whose liquid would split, which a two-phase
stage can't hold. 448's, 862's and 1079's printed fractions round a flow
to 0, and their T profiles are flat (448 at 170.1 K on every stage, 1079
at 133.6 K), so they can't be tried.

**Tests:** `test_the_linear_t_start` (`columns/continuation_test.v`), at a
total, a partial and a mixed condenser: its ends, T linear between them, K
at each stage's own T at the products' start's phases, the flows by
constant molar overflow with a feed part vapour, every M row holding at the
start, and the column solving from it. `test_the_second_start`
(`columns/robustness/robustness_test.v`) holds case 808, three stages with
no shorter column, failing from the products' start alone and solving from
the linear-T start. The committed report's unexplained failures are held
at 48.

**Planted mistakes: 12.**
- 10 caught, 2 of them once the start's test checked K at each stage's own
  T and the flows (K at the bottom's T, a boil-up without the feeds'
  vapour). The mutation script had run them with another file's
  `-run-only`, which filters every file in the call (in v-for-go).
- 2 explained, which only cost time:
  - letting a one-ended column try the second start, which for it is the
    same start again;
  - letting the second chain's shorter columns try both starts.

**For the owner, criterion 7 still:** 47 of the 48 are on (D, R) and
(B, boil-up), 37 of them hydrocarbons. Two, 360 and 703, have answers
reflux doesn't reach; case 81 has a turning point. The next piece of
solver work would be continuation in the heat effects: solve the column
on constant molar overflow, where those two pairs are feasible by
construction (the sweep's own premise), then move its enthalpies to the
real ones, following the path through any turning point. Where the path
turns back before the real enthalpies, the failure is explained; where it
arrives, the column is solved. Or criterion 7 is amended to hold the 48 as
a number that can't grow.

**Continuation in the heat effects, tried at the owner's word
(2026-12-01), and taken out.** Each phase's enthalpy blended,
θ·H + (1 − θ)·H_cmo, H_cmo −λ a mole of liquid and 0 for a vapour, λ the
start's mean molar latent heat; each feed's enthalpy likewise by its liquid
fed; ln φ and its derivatives the model's throughout, so every column on the
way had its exact Jacobian, and D9's check, which takes each enthalpy from
the model afresh, the same blend. The column was solved at θ = 0 by D7's
whole strategy (inside-out's simple models fit the blend exactly there),
then θ stepped to 1 from 1/8, each step's Newton from the last answer, a
failed step halved, down to 1e-4. On idealised columns it reaches θ = 1;
on 3, 408 and 808 (among the solved) in 4 steps.

On the 48 it solved none:
- **7 stop part-way,** at θ = 0.28 (81, the turning point above), 0.55,
  0.59, 0.64, 0.74, 0.79 and 0.85, their steps shrunk to 1.2e-4; two of
  them (84, 141) on a block singular to working precision, as a fold's
  Jacobian is. Stepping in θ can't go round a fold, so this is the evidence
  of one, not its proof: pseudo-arclength continuation would follow the
  path round and show it turning back.
- **41 fail at θ = 0,** with constant molar overflow, from both starts and
  by inside-out, Newton and fewer stages. So the sweep's premise holds for
  the flows only: (D, R) and (B, boil-up), raised to a 40% margin, are
  feasible by constant molar overflow, but these columns fail on their
  phase behaviour. Their errors are stages with no bubble point, blocks
  singular near the trivial solution, and a liquid that would split; most
  carry methane, ethane or ethylene, at pressures where a stage can near
  the mixture's critical region.

Built into the strategy, it would have added some 20 s to each failing
column and solved nothing, so it was taken out (a copy of the code kept
outside the repository). Its premise, that (D, R) and (B, boil-up) are
feasible by construction, doesn't hold for 41 of the 48, so the owner
amended criterion 7 on 2026-12-01 to hold the 48 as a number that can't
grow, each listed with how far the solver got (the criterion's table).
Pseudo-arclength continuation, which would settle the 7 that stop
part-way, is left for later.

### 13. ChemSep and the textbooks — done, with criteria 4 and 5 amended, approved on 2026-12-01
`tools/gen_m7_chemsep.py` writes `testdata/m7_chemsep.json`:
- cases set to reflux's own models (criterion 4);
- ChemSep's examples on their own settings, with the books' printed
  answers (criterion 5).

Its tests compare by state, every difference explained.

**Done.** `tools/gen_m7_chemsep.py` (its `models` and
`sweep` parts, on step 0's `spike/chemsep/sep.py` and `pcd.py`),
`testdata/m7_chemsep.json` and `m7_chemsep/components/` (the library's
numbers as component files), `columns/chemsep_test.v`,
`columns/textbook_test.v`, and two test-only models in
`columns/idealised`: `Cmo`, a model's K values with constant molar
overflow (each phase's enthalpy a constant a mole, its ∂ln φ/∂T
Clausius–Clapeyron's), and `ScaledDeparture`, its enthalpy departures
scaled.

**Criterion 4, on reflux's own models:** a PR and an SRK depropanizer
(ethane to n-pentane, 20 stages, R = 2.5, B = 60 mol/s, 15 bar) and NRTL
methanol–water at 1 atm, each solved by ChemSep at 1e-12, every stage's T
read to 17 digits from its log.

| Case | Constant molar overflow: T, x, y | EOS enthalpies: T | at ChemSep's R |
|---|---|---|---|
| PR | 1.05e-7 K, 8.7e-10, 6.2e-10 | 3.44e-5 K | 9.8e-8 K, 1.7e-9 |
| SRK | 1.4e-11 K, 4.8e-11, 5.0e-11 | 3.40e-5 K | 1.2e-11 K, 4.9e-11 |
| NRTL | 8.1e-9 K, 1.9e-10, 2.0e-10 | (K values alone) | |

**Found: ChemSep's two gas constants.** Step 0's 3.4e-5 K, its enthalpy,
is its gas constant: its log of each enthalpy call gives the ideal-gas
part to its printed digits and every departure 1.956e-5 below reflux's, so
ChemSep's departures take R = 8.3143 J/(mol·K) (8314.3 J/(kmol·K); step 0
tried 8.314 and 8.3144). With the departures so scaled, the columns agree
as closely as with constant molar overflow. Its NRTL divides by R =
8.3144: its logged ln γ give both τ 1.2e-5 below reflux's on 8.3143, so the
case's J/mol table is the bank's cal/mol times 8.3144/1.98721 (to six
decimals; three left 6e-7 between the two τ). Its SRK is SRK to its last
digits (1.4e-11 K), where its PR is PR to 1.5e-8 (step 0).

**Criterion 4's other half, ChemSep's examples** (criterion 4 as amended,
approved on 2026-12-01, after the owner chose to narrow it):
`tools/gen_m7_chemsep.py examples`, `testdata/m7_chemsep_examples.json`,
`columns/chemsep_examples_test.v`, and the start's D from a balance (below).
- **What's compared:** 26 of ChemSep's 48 shipped files, every equilibrium
  column on a model reflux has (PR, SRK; UNIFAC, UNIQUAC, NRTL, an ideal
  solution as γ–φ). The other 22, each with why in the fixture: seven
  rate-based and one with no results, four not columns (flashes and
  property tables), two on models reflux hasn't (PR-UMR, UNIQUAC with q′),
  two with subcooled condensers, two with a feed at a negative vapour
  fraction, one each with a stage efficiency, reactions, Henry's law on
  ChemSep's own constants, and a reboiler-duty spec.
- **Read from each file:** its compounds by CAS on ChemSep's library
  numbers; its kᵢⱼ or pairs, τ = A/(8.3144·T) in J/mol as ChemSep's; its
  feeds, side streams, heaters (a "column duty" spread over its stages),
  pressures and end specs as reflux's equations. A reflux flow spec is
  reflux_ratio·D, a recovery bottoms.n[c] = r·feeds.n[c].
- **Found, ChemSep's conventions,** each shown by an example agreeing only
  once it was taken:
  - a "split" feed is flashed at its stage's pressure and its vapour goes
    onto the stage above (Wankat's 5D11 and 5D13, partly vapour: 0.25 and
    0.38 K off, then 2.3e-8 and 4.9e-10 K); at the top stage, out with its
    vapour, meeting no stage (Seader's 10-41: 7 K, then 2.6e-5 K);
  - with enthalpy None the flash is isothermal at the stage's pressure,
    not the feed's (Seader's 1-12, all vapour at its stage's 20.13 bar,
    all liquid at its own 20.27: 0.29 K, then 1.1e-7 K);
  - a liquid side stream from a partial condenser is a mixed condenser's
    liquid distillate, its reflux ratio over the vapour alone (HSFIG15:
    2.2e-5 K);
  - with a cubic, "Excess" enthalpy is the equation of state's, its
    departures at R = 8.3143 (six examples within 2.6e-6 K once scaled);
  - one file takes its ideal-gas Cp from a polynomial (the Depropanizer:
    0.099 K; with the T correlation, 1.1e-7 K).
- **Found in the generator:** in a pinch the stages print the same 0.01 K,
  and reading each stage's T from the log as the first that rounds to it
  gave seven of C7-MEK's stages one T (9.4e-3 K off); it now reads past
  every call at the last stage's T (1.7e-11 K).
- **Found in reflux: the start never took D from a balance,** which D8 as
  approved has. Wankat's 7D3 (distillate.x[methanol] = 0.99,
  bottoms.n[methanol] = 0.002·feeds.n[methanol]) failed every way; given
  D = (1 − 0.002)·25.463/0.99 it solves, to 2.3e-11 K. The start now takes
  D from a mole fraction with the same component's flow in either product
  (`top_by_balance`), where no spec fixes D or B outright. No golden or
  sweep column has such a pair, so no other answer moves.

| On its K values alone | Examples | Worst T, x, y |
|---|---|---|
| Within criterion 4's 1e-6 K and 1e-8 | 17 | 2.7e-7 K (Wankat 8E4), 2.1e-9, 1.5e-9 |
| Held: HSFIG15, 10-41, 15-28, mawe | 4 | 2.6e-5 K, 1.6e-7, 3.2e-7 |
| Refused | 5 | below |

| On its own settings, vapour pressure and Cp matched | Examples | Worst T |
|---|---|---|
| Cubics, all within 1e-6 K and 1e-8 but HSFIG15, 10-41, 15-28 (held) | 9 | 2.3e-5 K (10-41) |
| γ–φ with enthalpy None | 3 | 2.3e-8 K |
| γ–φ on ChemSep's DECHEMA enthalpy, held | 11 | 3.5e-3 to 0.21 K; x to 1.1e-2 |
| Refused | 3 | below |

- **The DECHEMA enthalpy, explained once:** ChemSep's γ–φ liquid
  enthalpy is the ideal gas less its ΔHvap correlation ("Ideal"), plus Hᴱ
  ("Excess"); reflux's comes from each Pˢᵃᵗ's slope and γ's T-derivative.
  Once the vapour pressure and Cp are matched, the enthalpy model is the
  only setting between ChemSep's run and its run with enthalpy None, which
  agrees with reflux to 2.3e-11 K. Between its own settings and enthalpy
  None, ChemSep's answers for these eleven move 0.16 to 1.96 K; reflux, on
  its own enthalpies, is 0.0035 to 0.21 K from ChemSep's matched run.
- **Antoine against the T correlation,** ChemSep's own setting in every
  γ–φ file: ChemSep's own answers move 0.12 to 0.71 K when it takes the
  library's T correlation instead (4.06 K for 11.6, an azeotropic column),
  ChemSep against ChemSep, so a comparison of reflux with the files as
  shipped would mostly measure Antoine's fit.
- **Unexplained below 3e-5 K:** the four held on their K values alone, the
  gaps spread over their stages and largest near a feed (15-28's 9.2e-6 K
  at its feed stage).
- **Refused, each with its reason:**
  - C6-Phenol and Seader's 15-30, both ways: their feeds are below 310.45
    K, where phenol's vapour pressure correlation starts, and reflux
    doesn't extrapolate it, where ChemSep does.
  - Seader's 15-9EX on its K values alone: a bubble point in the start on
    the test-only constant-overflow model, whose ∂ln φ/∂T is the overflow's
    λ/RT², stops at 2.3e-10. On its own settings it agrees to 2.8e-12 K.
  - Seader's 10-39 absorber on its K values alone: reflux doesn't solve
    it, and from ChemSep's answer Newton meets a singular block. Its own
    settings agree to 5.6e-8 K.
  - Wankat's 6D1, both ways: reflux's start doesn't reach ChemSep's
    answer, which Newton converges to from ChemSep's profile in 10
    iterations. Its one spec, the distillate's purity, is met at two reflux
    ratios: given D, reflux reaches the other answer, 8 K from ChemSep's
    (L₀ 0.0883 against 0.0848 mol/s, the same vapour up the column).
- **Planted mistakes: 10** in the start's balance and the specs it reads:
  9 caught, 3 of them after tests were added (a spec whose side isn't a
  name alone; a name on both sides; x and n of different components); 1
  whose code went (a purity guard the range check covers).

**Criterion 5, the books' printed answers** (`columns/textbook_test.v`),
each on reflux's own models, the deviations numbers that can't grow:

| Example | Printed by | Deviation |
|---|---|---|
| Seader 10.9, five stages on SRK | CHEMCAD's inside-out | T 0.23 K at the top, up to 3.01 K in the middle; L 1.3e-2 of the feed; bottoms 5.9e-4 |
| Seader 10.2, 13 stages at 400 psia | Wang–Henke on hydrocarbon correlations | products' T +3.14 and +1.14 K; distillate flows 1.5e-2 of the feed; duties 10.7% and 8.0% |
| Seader 11.4, column 1, 65 stages | CHEMCAD's UNIFAC | distillate flows 2.2e-2 mol/s, purity 0.98986 against 0.98966; duties 3.3% and 3.2% |
| Seader 11.6, Case 3, 38 stages | Aspen Plus | bottoms benzene 99.668% against 99.781% |
| Wankat 4-3, 12 stages and a reboiler | McCabe–Thiele on measured data | x_D 0.7954 against 0.80 |

**Found: Table 11.3's duties are cal/s.** It labels them kcal/h, but R = 10
on 12.12 mol/s of acetone condenses about 4 MW, and 950,000 kcal/h is
1.1 MW; read as cal/s (3.97 MW) they're reflux's to 3.3%.

**Not reproduced: Seader's 10.4 and 10.8,** an absorber and a reboiled
absorber on an "absorbent oil" that is a pseudo-component, a petroleum
fraction reflux hasn't (the roadmap's D6, "Not in M7"). Criterion 5 is
amended, approved on 2026-12-01: they go with the pseudo-components.

Planted mistakes: with step 12's (above).

### 14. DWSIM references — done
`tools/gen_m7_dwsim.py` writes `testdata/m7_dwsim.json`:
- the reference distillation column and absorber;
- the shortcut column;
- the heat exchanger;
- CAT 1.

Each is compared by state, every difference explained (criterion 6).

**Done.** `tools/gen_m7_dwsim.py`, `testdata/m7_dwsim.json`
and `m7_dwsim/components/` (DWSIM's constants for eight compounds),
`columns/dwsim_test.v`. reflux runs on DWSIM's constants and kᵢⱼ, by its
own PR and by a PR on DWSIM's rounded Ωa = 0.45724 and Ωb = 0.0778 (M3).

| | reflux's PR | on DWSIM's Ω |
|---|---|---|
| Depropanizer (Naphtali–Sandholm at 1e-10) | T 6.74 mK, x 3.7e-5, flows 2.5e-5, duties 1.2e-4 | T 0.12 mK, x 1.9e-6, flows 1.5e-5, duties 5.2e-5 |
| Absorber (8 stages, n-decane) | T 1.15 mK, x 6.1e-6, flows 3.5e-6 | T 0.45 mK, x 5.2e-7, flows 4.3e-7 |

What's left on DWSIM's Ω is the size of its ideal-gas enthalpy, integrated
approximately (M4: 1e-5 to 5e-5 of a duty).

**The shortcut column, explained to its digits.** DWSIM's
`ShortcutColumn.vb` (read from its source) takes α as K(i)/K(HK) from its K
values at the feed's own T and P, no average; N by Eduljee's fit (step 0);
the feed stage as Fenske's stripping stages times N/N_min, not Kirkbride's;
and for its subcooled feed the thermal q, (h_dew − h_F)/(h_dew − h_bub),
1.109 here. On DWSIM's recorded K, its products and that q, reflux's
Fenske gives its N_min exactly, Underwood its R_min to 1.84e-6 (its θ is a
minimum of its equation squared, found to 1e-7), N and the feed stage to
5.7e-7. reflux's own design differs by its α (the top's and bottom's
geometric mean, D4: 2.358 against 2.608), Molokanov's fit and Kirkbride's
rule: N_min 11.7%, R_min 20.5%, N 21% off, recorded. DWSIM's K for a
subcooled feed sum against z to 1, as an incipient vapour's normalised
would, to 1e-3.

**The exchanger** (criterion 12), n-octane against n-heptane: given the
hot outlet's T, the duty to 8.5e-6 and the cold outlet to 0.43 mK; given
UA, 0.14% more duty than DWSIM's, whose outlets satisfy Q = UA·LMTD over the
whole exchanger, where reflux's UA sums its zones along the curves. At
DWSIM's duty reflux's outlets are its own to 0.81 mK, and their whole LMTD
gives its UA to 1.05e-5.

**CAT 1** (D18): the owner's file, named by `REFLUX_CAT1`, against
`cat1.toml`. Preheaters 0.3 W and 0, reformer −0.081 kW, fuel cell
+0.294 kW, afterburner −0.050 kW. DWSIM's Gibbs reactor (IPOPT) loses
3.48e-4 mol/s of carbon, mostly as CO, and its H2 and water are 6e-4 and
4.7e-4 mol/s off reflux's equilibrium; its syngas priced in reflux's
enthalpies is 0.122 kW above reflux's, and the other −0.041 kW is its data,
water's ideal-gas Cp its eq. 16 where reflux's file has eq. 107 (M9). The
fuel cell's is its syngas's extra H2 (about 0.11 kW) and that water Cp on
2.5 mol/s formed (about 0.18 kW).

**Found:** DWSIM's column keeps its answer in its own arrays (`Tf`, `Vf`,
`Lf`, `xf`, `yf`); each stage's `l` and `v` are empty after a solve, and
its `Vout` and `Lout` 0. Its sensitivity form can't vary a column's spec
(step 15).

### 15. Speed — done
`tools/gen_m7_bench.py`, `tools/bench_m7.v` and `benchmarks/m7.v`: column
solves against ChemSep's and DWSIM's, and the 50-point study against DWSIM's
form (D21).

**Done.** `tools/bench_m7.v` (gcc `-prod`),
`tools/gen_m7_bench.py`, `testdata/m7_bench.json`, `benchmarks/m7.v` and its
section of `docs/benchmarks.md`. Step 0's depropanizer, recorded with no
target (criterion 13):

| | One solve | 50 reflux ratios, 1.5 to 4 |
|---|---|---|
| reflux, to 1e-12 | 33.5 ms | 0.95 s warm, 1.88 s cold, 0.71 s warm on 4 workers |
| ChemSep, to 1e-6 | 46 ms by its own clock, 231 ms its run | |
| DWSIM, its defaults | 908 ms (27 times) | hung at R = 2.878; its 27 points before in 21.9 s, 43 times reflux's rate |

**Found:** DWSIM's sensitivity form can't vary a column's spec (the
column's `PROP_DC_3` reads none after `SetCondenserSpec`), so its study is
50 solves in a loop; and warm from R = 2.827 its column's solve at 2.878
never returns (15 minutes, then 120 s in the benchmark, which records it
and ends). ChemSep's own times come from its "Log timing" option
(initialisation and simulation, in whole milliseconds). The laptop's clock
moved reflux's solve between 27 and 40 ms across runs.

### 16. Release
v.mod and the package at D22's version, the CHANGELOG entry undated until
the tag, every golden report written again, and the release gate.

**Done.** v.mod and `python/pyproject.toml` at 0.8.0; 0.8.0's CHANGELOG
entry, undated until the tag, above 0.7.0's (itself untagged: 0.7.0 is to
be tagged on `main` first). Every golden report written again
(`tools/golden.vsh`): the ten from M4 to M5b and `reactors/cat1.json` and
`columns/methanol_column.json` moved their version alone. The three other
column goldens, new in 0.8.0 and written in bundle C, moved at rounding,
bundle D's start and Newton's step having taken another path since: every
number above 1e-3 within 1.3e-13 of itself, those below by 7.5e-9 at most
(butanol's 2e-8 W of a zero duty), and two_columns' deethanizer in 21
iterations, not 22. The release gate refuses for the tree, the branch and
the entry's date alone; every golden changed since v0.6.0 is named.

### 17. Docs and exit review
- The README, the roadmap (M7 done; D6's amendment of B3 to M13; G2 if
  D17 stands), design.md (every formula), the file and report formats,
  `testdata/README.md` and the V notes.
- The criterion-by-criterion exit review, with the planted mistakes by
  step.

**Done.** The README (M7's list, the roadmap line, the layout), the roadmap
(M7 done; B3 to M13 by D6; G2 done in M7 by D17; D6, pseudo-components,
taking Seader's 10.4 and 10.8), design.md (each formula as its step added
it), the report format's column methods, `testdata/README.md` and the V
notes, each kept as the steps went; and the exit review, below.

## With M5

M5 is done: M5a merged in PR #10 and was released as v0.6.0, and M5b
merged in PRs #11 and #12, its 0.7.0 to be tagged. M7 starts from `main`
after both. What they change for M7:
- **The formats:** M5b took file format 5 (`equation = "IF97"`,
  `[[transport.pairs]]`) and report format 5 (each phase's transport), so
  M7's are format 6 and report format 6 (D14 and D15 as amended).
- **The version:** v0.8.0 (D22 as amended).
- **`[model]`:** M5a's `equation = "IAPWS-95"` and M5b's `"IF97"` are
  equations for water alone. D16's `[model.NAME]` is a separate key, so
  it adds to them. (D13's `vapour_pressure` was dropped in step 0.)
- **Transport:** every phase now has its viscosity, thermal conductivity
  and surface tension, or why it has none. Tray hydraulics and sizing
  become possible on them, but stay out of M7 ("Not in M7").

## Risks

| Risk | Effect | Fallback |
|---|---|---|
| Newton from D8's start wanders on hard columns (azeotropic, wide-boiling, high reflux) | failures in the sweep | inside-out first (D7); step limits and a line search; homotopy continuation (Wayburn and Seader) as an amendment if step 12 shows it's needed |
| A cubic has only one root at a stage's iterate | a trivial stage (K = 1), or a jump in Newton's residual | step 0 measures it (D12); pseudo-roots during iteration only; D9 refuses a trivial answer |
| Multiple steady states | one of several answers, which may differ from ChemSep's or DWSIM's | each is shown to be a solution (D9); the comparison cases start from the same estimates; a second steady state found is recorded, not "fixed" |
| Inside-out converges poorly with strong composition dependence (γ–φ near azeotropes) | slow or failed inside-out | Newton from the start (D7); the sweep records which method gave each answer |
| ChemSep's printed digits or tolerance limit criterion 4 | a looser comparison than reflux's own | step 0 finds where its full precision is, and the tolerance is justified from it |
| DWSIM's columns can't be driven by a script, or fail silently | no comparison there, or a wrong one | every DWSIM column's own balances checked first, as M4 did; recorded as not possible otherwise, as M8's regression was |
| Models per unit moves existing answers | golden reports change | D16 crosses only where models differ; every golden's bits held (criterion 11) |
| A spec infeasible as written can't always be proven so | an "unexplained" failure that isn't the solver's | criterion 7 demanded none only for (D, R) and (B, boilup ratio), feasible by construction; other pairs' refusals each have their reason. It happened: those pairs are feasible in their flows only, and 41 of step 12's 48 failed with constant molar overflow too, so criterion 7 holds them as a number that can't grow (amended in step 12) |

## Not in M7

- **Three-phase stages,** and a column with a decanter as its condenser.
  For now these are a column, a cooler and a decanter in the flowsheet,
  which M6's three-phase PT and PH flashes already solve. A stage whose
  liquid splits is refused (D9). So the heterogeneous bubble point M6 left
  to M7 isn't needed yet.
- **Rate-based columns** (G4's "later"), and tray and packing hydraulics and
  sizing, which M5b's transport properties now make possible.
- **Murphree efficiencies:** a small addition to D5's equilibrium rows,
  later.
- **Pumparounds, side strippers and interconnected columns:** they leave the
  block-tridiagonal band (D6), so they come with general sparse matrices,
  in M13.
- **Reactive distillation:** after M7, as M9 said, on its kinetics.
- **Total-reflux operation:** for FRI's test data, later.
- **Petroleum fractions** (the roadmap's track D, item D6): after M7.
- **Columns from Python:** with M10b, in ABI 2.

## Exit review

Each criterion against what was built and measured, with the steps that
hold it. Steps 0 to 17 are done. Amended, each approved: D7, D8, D13 and
criteria 4 and 5 in step 0 (2026-11-28); D6, D7, D8, D10 and criterion 3
in bundle B (2026-11-29); D18 in step 11 (2026-11-30); D7, D8 and
criterion 7 in step 12, criteria 4 and 5 in step 13 (2026-12-01); D14, D15
and D22 after M5b's merge (2026-11-28).

1. **The shortcut column is right: met** (steps 1 and 14). FUG against
   mpmath to 1.3e-14 on eight cases; Wankat's 7-1 to 7-3 and Seader's 9.2,
   9.5 to 9.7 to their printed digits from the K values each prints
   (Wankat's N is Liddle's fit, held beside Molokanov's). DWSIM's shortcut
   column, read from its source, is explained to its digits: on its K, its
   products and its thermal q, reflux's Fenske gives its N_min exactly,
   Underwood its R_min to 1.84e-6, N and the feed stage to 5.7e-7.
2. **Every column answer is shown right: met** (step 2, and every step
   since). D9's check from scratch: each stage's and the column's balances
   to 1e-10, ln f to 1e-10 of its rounding (with a denormal flow's), each
   spec, each liquid's stability by M3's tangent-plane test, the products
   their stages' phases. A failure is a `SolveError` with the method, the
   iteration, the worst residual and where; every answer the sweep, the
   comparisons and the goldens report has passed it.
3. **Exact references: met** (step 4, as amended). Six idealised columns
   against mpmath at 40 digits to 5.6e-15; R = 1e5's to 3.2e-10, within
   100ε of its flows; Kremser to 5.0e-7 (step 7) and Fenske's N_min as
   checks.
4. **Against ChemSep LITE 8.50, by script: met, as amended** (steps 0 and
   13). On reflux's models: PR, SRK and NRTL to 1.05e-7 K, 1.4e-11 and
   8.1e-9 with constant molar overflow, and with the equations of state's
   enthalpies once ChemSep's R (8.3143 for departures, 8.3144 for NRTL's τ)
   was found. Its own examples, 26 of 48 read from their files: on K
   values alone 17 within 1e-6 K and 1e-8, four held to 2.6e-5 K
   (unexplained below that), five refused with reasons; on their own
   settings with the library's vapour pressure and Cp the nine cubics
   within 2.6e-5 K, the γ–φ ones on ChemSep's DECHEMA enthalpy held at
   0.0035 to 0.21 K, explained by elimination. The other 22 each have why.
5. **Textbook examples are reproduced: met, as amended** (step 13).
   Seader's 10.2, 10.9, 11.4 and 11.6 and Wankat's 4-3, each printed answer
   recorded against reflux's as a deviation that can't grow; Table 11.3's
   duties found to be cal/s. Seader's 10.4 and 10.8 go with
   pseudo-components (the roadmap's D6).
6. **Against DWSIM 9: met** (step 14). Its depropanizer and absorber by
   state, within 6.74 mK and 1.15 mK on reflux's PR and 0.12 and 0.45 mK
   on DWSIM's rounded Ωa and Ωb, the rest its ideal-gas enthalpy's
   integration (M4); its shortcut column (criterion 1), exchanger
   (criterion 12) and CAT 1 (its Gibbs reactor loses 3.5e-4 mol/s of
   carbon). Recorded: its column's answer only in its own arrays, its
   sensitivity form unable to vary a column's spec, its loop of solves
   hanging at R = 2.878.
7. **Robustness is reported: met, as amended** (step 12).
   `docs/column-robustness.md`: 1,200 seeded columns, each answer checked
   again, each failure classified; 872 solved, 7 splits proved, 273
   refused with reasons, 48 unexplained (153 in the first run), held as a
   number that can't grow; ChemSep's outcomes beside, which converge on 6
   of the 48 (reflux converges from two of their answers). Continuation
   from constant molar overflow showed the two pairs feasible by
   construction in their flows only.
8. **Specs are equations: met** (step 6). Every kind in the criterion,
   typed with units, each refused at its line when it doesn't bind, has the
   wrong dimension or the count is wrong; each met and checked from the
   solution; every name re-specified from one answer gives it back to
   1.4e-12, its derivatives exact to 3.6e-9.
9. **Absorbers and strippers: met** (step 7). Every configuration on PR and
   NRTL, by inside-out then Naphtali–Sandholm; ChemSep's acetone absorber,
   NRTL with Henry's law.
10. **Files, reports and the flowsheet: met** (steps 8 and 11). Format 6
    and report format 6; a column warm in a recycle and along a study
    (`Naphtali–Sandholm, from the last answer`); M8's studies, specs and
    optimisations over a column's inputs; the four reference flowsheets
    with goldens (two columns, butanol with a decanter and a recycle,
    methanol after Tutorial 2's reactor, CAT 1 within 0.3 kW of DWSIM's
    duties).
11. **Models per unit: met** (step 9). A PR cooler feeding NRTL units and
    a PR reactor feeding an NRTL column; each crossing's jump against the
    two models apart to 1e-9, the balance closing only with it; every M4 to
    M9 golden's numbers unmoved.
12. **The heat exchanger: met** (steps 10 and 14). Every spec kind met; no
    internal cross, checked along both curves; 24 ε–NTU cases to 3.3e-13
    of mpmath's closed form; DWSIM's exchanger by state, its UA from one
    LMTD over the whole exchanger.
13. **Speed is measured: met** (step 15). One solve 33.5 ms, ChemSep 46 ms
    by its own clock, DWSIM 908 ms; 50 reflux ratios in 0.95 s warm, 1.88 s
    cold, 0.71 s on 4 workers; DWSIM's study a loop of solves, hung at its
    28th point.
14. **CI is green, the docs updated, the release made: met but the tag.**
    CI passed on `5dae67f` (steps 0 to 15), all four jobs (run
    46643362606); the docs as step 17 lists. 0.8.0's entry is written, the
    release gate refusing for the tree, the branch and the date alone; the
    tag waits for the merge into `main`, after 0.7.0's.

**Planted mistakes, by step,** each in a scratch copy, every survivor given
a test, its code deleted, or explained:

| Steps | Planted | Caught | After a test | Deleted | Explained |
|---|---:|---:|---:|---:|---:|
| 0 (the prototype) | 6 | 6 | | | |
| 1 to 3 | 42 | 41 | 7 | | 1 |
| 4 to 7 | 50 | 46 | 2 | 4 | |
| 8 to 11 | 30 | 30 | | | |
| 12 to 15 | 20 | 18 | 4 | | 2 |
| 12, the second start | 12 | 10 | 2 | | 2 |
| 13, ChemSep's examples and the balance | 10 | 9 | 3 | 1 | |
| **All** | **170** | **160** | **18** | **5** | **5** |

"Caught" counts those caught once their test was added; "After a test"
is how many of them that took.

**Carried forward:**
- **The sweep's 48 unexplained:** pseudo-arclength continuation in the heat
  effects for the 7 that stop part-way; a start that reaches 360's and
  703's answers, which ChemSep's does; Wankat's 6D1 (two answers to its one
  spec) and Seader's 10-39 absorber with constant molar overflow.
- **ChemSep's examples reflux can't yet model:** subcooled condensers
  given by a margin (FRI's), stage efficiencies, Henry's law on ChemSep's
  own constants, a reboiler-duty spec on ChemSep's enthalpies, a feed at a
  negative vapour fraction, phenol's vapour pressure below its fitted range.
- **Pseudo-components** (D6), with Seader's 10.4 and 10.8.
- **General sparse matrices** (B3) in M13, with pumparounds and
  interconnected columns.
- **Columns from Python,** with M10b, in ABI 2.
- **Reports upstream:** to DWSIM (its sensitivity form and a column's spec,
  its column hanging in a loop, its Gibbs reactor's carbon); to ChemSep
  (its two gas constants).
