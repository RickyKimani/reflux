# M12 plan — advanced thermodynamics

M12 gives reflux the equations of state and mixing rules beyond the
cubics, and the phase diagrams that show what any of them predict:

- Lee–Kesler–Plöcker (C10);
- CPA and PC-SAFT, with Wertheim's association between them (C4);
- the EoS/Gᴱ mixing rules, Huron–Vidal, MHV1, MHV2, Wong–Sandler and PSRK
  (C3);
- phase envelopes, critical points, binary phase diagrams and their
  azeotropes (E5), traced by arc-length continuation (B7).

It's one milestone, not split (the owner's word, 2026-12-08). It's planned
as the others: research first, then exit criteria, decisions and steps. The
roadmap entry is in [roadmap.md](roadmap.md). M6's plan
([m6-plan.md](m6-plan.md)) is the nearest earlier one: new models behind
the same seam.

Status: **approved** by the owner on 2026-12-08, as drafted: exit
criteria 1–14, decisions D1–D19 and steps 0–18 in bundles A to E.
Bundle A (step 0) is done and committed (2026-12-09): the checks' two
tools and the spikes; D6 amended in it, approved on 2026-12-08, with D5 kept as
drafted. The papers, fetched by the owner on 2026-12-08, amend D10 (MHV2's
q₂ is −0.0047), and Esper et al.'s parameters D7, both approved on
2026-12-08. The first approval covered two points that needed the owner's eye:
- D5, Lee and Kesler's own (T, P) form for Lee–Kesler–Plöcker, as a
  `PhaseModel`. It corrects the roadmap: their model isn't an F(T, V, n).
  Step 0 measures how far it is from the Helmholtz form.
- D17, one local full check in the milestone, at bundle E's end, before
  the PR (and the release gate's).

## Goal

- **Lee–Kesler–Plöcker** as DWSIM, Aspen Plus and HYSYS have it: the
  property package for light hydrocarbons, gas processing and hydrocarbon
  enthalpies. Plöcker's mixing rules and binary parameters are included.
- **CPA and PC-SAFT** for associating and chain molecules: water, alcohols,
  glycols, polymers' oligomers, the cases where a cubic's liquid density
  and a γ–φ fluid's high-pressure behaviour both fail. Both go behind
  `thermo.Model`, so every flash, unit and study takes them unchanged. CPA
  is the roadmap's proof that the contract is general.
- **EoS/Gᴱ mixing rules:** a cubic whose a and b mix by an activity
  model's Gᴱ, so one model holds polar liquids and supercritical gases
  together. PSRK is the predictive one: Gᴱ from UNIFAC with gases as
  groups.
- **Phase envelopes and critical points:**
  - a mixture's P–T envelope at its composition, through its critical
    point, with its cricondenbar, its cricondentherm and lines of constant
    vapour fraction;
  - a pure fluid's saturation line to its model's own critical point;
  - a binary's P–x–y and T–x–y diagrams, with their azeotropes.
  These are the plots M14's UI wants (its entry names T–x–y and phase
  envelopes).
- **Everything from files, the command line and Python,** as M4 to M10b
  made it: file format 8, report format 8, `reflux envelope`, and new
  functions within ABI 2.
- **Fewer full checks** (the owner's word, 2026-12-08): a full tcc check
  takes 70 to 90 minutes and loads the laptop. Step 0 makes it cheaper,
  and the bundles are arranged so that only the last needs one.

## What the research found

**Where the full check's time goes.** The tree has two git worktrees inside
it, `.claude/worktrees/dazzling-lehmann-3ad069` (`claude/ci-timeout`) and
`sweet-bhabha-6bfc6e` (`m5a-water`). Both branches are merged into `main`,
and neither worktree has a change. `v test .` reaches into them, so a full
check compiles 459 test files, 287 of them the worktrees' stale copies, and
only 172 reflux's own. CI's checkout has no worktrees: it runs the 172.
- A check that skips `.claude/` should take roughly 172/459 of today's time,
  about 30 minutes. Step 0 measures it.
- Removing the two worktrees (`git worktree remove`) does the same today. A
  check that skips `.claude/` keeps doing it when the desktop app makes new
  ones.

**What M12's models must plug into.**
- `thermo.Model` is F(T, V, n) = Aʳ/RT with its first and second
  derivatives, a `volume_function` at fixed T and n, and `min_volume`. Every
  property, the volume roots, ln φ and the flash's derivatives come from it.
  `Branches` (M5a's D7) lets a model keep the volume solvers to its two
  branches. Its doc comment already names CPA and PC-SAFT as models it
  expects.
- `thermo.PhaseModel` (M6's D3) is the flash's seam: a phase at (T, P, n)
  with ln φ and its T, P and n derivatives. The γ–φ fluid and IF97 are
  behind it with no F(T, V); TV and UV refuse them.
- The volume solvers assume what a cubic gives: P → ∞ at the covolume, P(V)
  convex on the liquid branch, at most three roots. PC-SAFT's P is finite
  at close packing (η = π/(3√2)), as IAPWS-95's is at its smallest volume,
  which the liquid walk already handles.
- `activity` gives ln γ with exact T-derivatives (jets, M6) and composition
  derivatives n·∂ln γᵢ/∂nⱼ, and Gᴱ, Hᴱ and Cpᴱ. That's every derivative a
  Gᴱ mixing rule's F needs, up to F's second.
- UNIFAC's interaction form already has `a + b·T + c·T²`, so PSRK's table
  fits `activity.Table` as it is; only its name needs a new `Variant`.
- `flash` has `tvf`, `pvf`, bubble and dew points, and M6's
  `azeotrope_t` and `azeotrope_p` for a binary. Its PH and PS bracket T by
  PT flashes.
- `thermo.saturation_pressure` is successive substitution. It fails within
  about 1e-6 of Tc and below 10 K (M10a's carried item). A saturation line
  traced by continuation ends that.

**Lee–Kesler–Plöcker isn't an F(T, V, n).**
- Lee and Kesler (1975) give a simple fluid and a reference fluid (n-octane,
  ω_r = 0.3978) each by a modified BWR equation in reduced (Tr, Vr). They
  interpolate a fluid's Z, and its departure functions, at the **same
  reduced T and P**: Z = Z⁽⁰⁾ + (ω/ω_r)(Z⁽ʳ⁾ − Z⁽⁰⁾). Their tables of Z⁽⁰⁾
  and Z⁽¹⁾ are on (Tr, Pr). Each fluid has its own volume at that Pr, so the
  model is a Gʳ(T, P, n), a `PhaseModel`, not a `Model`. The roadmap's
  "roots and all" was wrong.
- Plöcker, Knapp and Prausnitz (1978) carry it to mixtures by pseudo-critical
  rules: Vc,m from Σxᵢxⱼ(Vc,i^⅓ + Vc,j^⅓)³/8, Tc,m with η = 0.25 and
  Tc,ij = kᵢⱼ√(Tc,i·Tc,j), ω_m = Σxᵢωᵢ, and Zc = 0.2905 − 0.085ω. Their kᵢⱼ
  table was fitted with that form.
- teqp (NIST) and TREND write it instead as a Helmholtz energy, αʳ
  interpolated at the same mixture τ and δ, with Plöcker's mixing rules
  ([teqp's LKP page][teqp-lkp]). That's a different model, consistent in
  (T, V). For a pure reference fluid both forms agree; in between they
  differ by how Z is curved in δ, most in dense liquids. teqp checks its
  form against one value from TREND, to 1e-13.
- DWSIM 9.0.5 has an LKP package (strings `LeeKeslerPlocker`, `Plocker` and
  an embedded `lkp_ip.dat` in `DWSIM.Thermodynamics.dll`), and ships a sample,
  `samples/1,2-Dichloroethane-N-Heptane-LKP.dwrsd`. Which form it uses is
  for step 0 to read from its code, as M6 read its activity packages.

**PC-SAFT can have five volume roots.** Privat, Gani and Jaubert (2010, Fluid
Phase Equilibria 295, 76–92) found up to five roots and a second critical
point in every one of nearly sixty ordinary pure compounds, mostly at low
reduced temperatures. They give a procedure to find every root. So
reflux's solvers, which look for the outermost two, need checking against a
brute-force scan, as M5a's step 0 did for IAPWS-95's spurious roots.

**References available.**
- **teqp** (NIST, MIT, Python wheels): PC-SAFT, CPA, cubics and LKP as
  Helmholtz energies with automatic derivatives, and binary critical curves
  traced by Deiters and Bell's arc-length method
  (`trace_critical_arclength_binary`) ([critical curves][teqp-crit]).
- **FeOS** (Rust with Python wheels): PC-SAFT with Gross and Sadowski's
  parameter files (`gross2001.json`, `gross2002.json`,
  `gross2002_binary.json`) ([FeOS parameters][feos-params]). Its licence
  and the files' are for step 0 to read.
- **thermo** 0.6.1 (MIT, already the reference for M1 to M6): a `PSRK`
  class in `eos_mix`, and PSRK's UNIFAC tables (`PSRKSG`, `PSRKMG`,
  `PSRKIP`, UNIFAC version 2) ([thermo.unifac][thermo-unifac]).
- **Clapeyron.jl** (MIT) has CPA, PC-SAFT, LKP, and HV, MHV1, MHV2, WS and
  PSRK rules ([Clapeyron's cubics][clapeyron-cubic]). Julia isn't installed
  here, so only its parameter CSVs could serve, as files.
- **ThermoC** (U. K. Deiters), shipped inside DWSIM 9.0.5
  (`%LOCALAPPDATA%\DWSIM\ThermoCS`): `crit1`, `crit2` (binary critical
  curves), `critN`, `phase2` and `phaseN`, over PR, PR78, PC-SAFT and
  PCP-SAFT libraries. It has PC-SAFT parameter files for 91 compounds. A
  third implementation for critical points, if it runs from a script.
- **DWSIM 9.0.5:** its LKP and PC-SAFT packages
  (`DWSIM.Thermodynamics.AdvancedEOS.PCSAFT2.dll`), and its phase envelope
  utility (`PhaseEnvelopePT` and the others, `CriticalPoints`), all by
  state, every difference explained, as before.
- **mpmath** for anything written from a paper's equations, as M5a to M9.
- **Measured data** from NIST's ThermoML archive, as M5b and M6: water,
  alcohols and alkanes for CPA, light hydrocarbons and natural gases for
  LKP, gases in solvents for PSRK, measured envelopes and critical points.

**Parameters reflux doesn't have.** ChemSep LITE (433 compounds in
`chemsep1.xml`, 640 in reflux's files) has no PC-SAFT, CPA or LKP
parameters, and no PSRK table. Each comes from its papers, checked against
a second copy:

| Model | Source | Second copy |
|---|---|---|
| PC-SAFT | Gross and Sadowski 2001 (non-associating), 2002 (associating); then Esper et al. 2023 for compounds without a dipole (D7 as amended) | FeOS's JSON, ThermoC's files; Esper's supporting information |
| CPA | Kontogeorgis et al., "Ten years with CPA", parts 1 and 2 (2006) | none: Clapeyron's CSVs aren't these papers' values (step 0, "The papers"), so each table is typed twice, from the text and from the page image |
| LKP kᵢⱼ | Plöcker, Knapp and Prausnitz 1978 | Clapeyron's `LKP_unlike.csv` (the paper's, all 142); DWSIM's `lkp_ip.dat` (GPL: a fixture's check only, never vendored) |
| PSRK groups | Holderbaum and Gmehling 1991 (the gases), Horstmann et al. 2005 (its revision) | thermo's `PSRKSG` and `PSRKIP`, Clapeyron's PSRK CSVs |
| Mathias–Copeman | already in reflux's component files (ChemSep's) | |

Each table is facts transcribed from a paper, as ChemSep's banks were. The
papers stay out of the repository, as before.

[teqp-lkp]: https://pages.nist.gov/teqp-docs/en/main/models/LKP.html
[teqp-crit]: https://teqp.readthedocs.io/en/latest/algorithms/critical_curves.html
[feos-params]: https://feos-org.github.io/feos/tutorials/eos/pcsaft/pcsaft_working_with_parameters.html
[thermo-unifac]: https://thermo.readthedocs.io/thermo.unifac.html
[clapeyron-cubic]: https://clapeyronthermo.github.io/Clapeyron.jl/dev/eos/cubic

## Exit criteria

All checked by tests in CI on both compilers and both OSes, but criterion
12's timings, as before.

1. **Lee–Kesler–Plöcker is Lee and Kesler's.**
   - Their tables of Z⁽⁰⁾ and Z⁽¹⁾ and the enthalpy, entropy and fugacity
     departures, each to its printed digits.
   - Each fluid's BWR equation within 1e-13 of mpmath from the paper's
     constants.
   - Plöcker's mixtures against an mpmath implementation of the paper,
     and against DWSIM's LKP package by state, every difference explained.
   - Published light-hydrocarbon VLE and enthalpies: the deviations
     recorded as numbers that can't grow.
2. **Association is exact.**
   - Wertheim's fractions X and Aᵃˢˢᵒᶜ for schemes 1A, 2B, 3B and 4C, and
     CR-1, ECR and solvation, within 1e-12 of mpmath.
   - F's first and second derivatives through the fractions exact: within
     1e-9 of their own central differences at mpmath precision, and within
     1e-12 of teqp's automatic derivatives.
3. **CPA reproduces published water–alcohol–hydrocarbon results:**
   - the papers' own deviations, for pure compounds' Psat and liquid
     density, recomputed on their data;
   - water–alkane mutual solubilities, methanol–alkane LLE, water–methanol
     VLE and one ternary against ThermoML, each deviation recorded as a
     number that can't grow, beside the papers' reported ones;
   - F within 1e-12 of teqp's CPA. **Amended in step 3,** approved on
     2026-12-09: pure fluids within 1e-12; mixtures within 1e-10, teqp's
     own fractions being solved only to 1.3e-11 (mpmath's mixtures within
     1e-12, criterion 2).
4. **PC-SAFT is Gross and Sadowski's** (the model; its parameters theirs,
   then Esper et al.'s, D7 as amended):
   - F and its derivatives within 1e-12 of teqp's and FeOS's for every
     compound with parameters, associating ones included;
     **amended in step 4,** approved on 2026-12-09: FeOS's on its own
     universal constants (Gross's code's, 13 or 14 digits), where mpmath's
     model is FeOS's to 1e-12; against reflux on Table 1's (D7), within
     1e-8 (measured 7.2e-9). teqp has no association: its within 1e-12;
   - pure compounds' Psat and liquid densities against ThermoML, each
     deviation recorded beside the paper's reported AAD;
   - every volume root it has, found by a brute-force scan of P(η) over a
     grid of states, with the solvers' answer the stable one wherever the
     scan finds more than two (Privat et al.'s loops);
   - DWSIM's PC-SAFT package by state, every difference explained.
5. **Mixing rules are exact and do what they claim:**
   - HV, MHV1, MHV2, Wong–Sandler and PSRK within 1e-12 of an mpmath
     implementation of each paper;
   - PSRK within 1e-10 of thermo's `PSRK`; **amended in step 7,** approved
     on 2026-12-09: on thermo's A₁, ln(1.1/2.1) = −0.6466271649… unrounded, where
     D11 takes the paper's printed −0.64663, which moves a·α by up to
     5.6e-7 of itself (recorded);
   - each limit holds: HV gives its Gᴱ at infinite pressure exactly, MHV1
     and MHV2 their zero-pressure approximations to the papers' stated
     error, and Wong–Sandler the quadratic second virial coefficient;
     **amended in step 6,** approved on 2026-12-09: HV's limit to its extrapolation
     in 1/P, within 1e-9 of gᴱ; MHV1's and MHV2's papers state their error
     as figures, not numbers, so the exact identity behind both,
     gᴱ_EOS(P → 0) + Σxᵢ ln(b/bᵢ) = q(α) − Σxᵢq(αᵢ), within 1e-9, and the
     approximation's error recorded as a number that can't grow, MHV2's
     worst below MHV1's;
   - PSRK's predictions of gases in solvents against ThermoML, recorded.
6. **Every new model is a model like any other.**
   - LKP, CPA, PC-SAFT and each mixing rule pass the generic battery:
     - Maxwell relations;
     - ln φ = Gʳ/RT summed;
     - Gibbs–Duhem on ln φ's composition derivatives;
     - Cp − Cv by its identity;
     - F's derivatives against differences.
   - Every flash reflux has (PT, PH, PS, TV and UV where the model has
     F(T, V), the vapour-fraction flashes, three phases) answers or
     refuses with its reason, and each answer is checked from scratch.
   - A flash sweep per model records its outcomes as numbers that can't
     grow, as M3's and M6's do.
7. **Critical points are critical.**
   - Each point a model gives satisfies Heidemann and Khalil's two
     conditions checked from scratch: the Helmholtz energy's composition
     Hessian is singular, and its cubic form along the null vector is zero.
   - Each is a limit of the envelope found independently.
   - Binary critical curves within 1e-8 of teqp's and ThermoC's, on PR and
     PC-SAFT.
   - Each pure model's own critical point to 1e-10 in T, P and V.
   - Published mixtures' critical points against measured ones, recorded.
   - **Amended in step 9,** approved on 2026-12-10: within 1e-8 of
     teqp's (measured 7.4e-13 in T, 2.2e-12 in V); ThermoC's, which prints
     four or five figures and whose parameters can't be read back exactly,
     recorded at step 16, not held to 1e-8. "Every critical point" is every
     one on the branches the scans reach (D13): a branch met only near the
     covolume (methane–H₂S at half, 210 K and 9,300 bar) isn't held.
8. **Envelopes trace through the critical point.**
   - A mixture's P–T envelope is traced from low pressure through its
     critical point and back. Its cricondenbar and cricondentherm are
     located to 1e-9.
   - Lines of constant vapour fraction meet at the critical point.
   - Each point is checked from scratch: the fugacities are equal, the
     incipient phase's amount is zero, and a stability test of the bulk
     phase finds no other phase. A point where it finds one is marked
     metastable, not dropped.
   - A pure fluid's saturation line reaches its critical point. Psat at
     Tc(1 − 1e-6) and below 10 K now answers or says why (M10a's carried
     item).
   - DWSIM's envelope, and measured envelopes of natural gases, are
     recorded.
   - **Amended in step 10,** approved on 2026-12-10: a `PhaseModel`'s
     critical point on its envelope is located to the envelope's own
     conditioning, within 1e-8 of Heidemann and Khalil's for a binary and
     5e-8 for seven components (D13 as amended); a saturation line is traced
     to a thousandth in ln(Vⱽ/Vᴸ) of its critical point, which then ends it
     exactly, the model's own; DWSIM's and measured envelopes are recorded
     in step 16 (bundle E, with the data).
9. **Binary diagrams find their azeotropes.**
   - P–x–y at T and T–x–y at P, traced by continuation.
   - Every azeotrope on them is found and finished by M6's `azeotrope_t` or
     `azeotrope_p`, checked against ThermoML's azeotropic data where it has
     some.
   - The diagrams end where the trace ends: a critical point, a pure
     component, or a liquid–liquid split, which the trace reports.
   - **Amended in step 11,** approved on 2026-12-10: ThermoML's
     azeotropic data are recorded in step 16 (bundle E, with the data);
     until then each azeotrope is checked from scratch and against
     `azeotrope_t` or `azeotrope_p` from an independent start.
10. **The carried-forward flash converges.** Water–1-butanol's PH flash
    inside its three-phase band at 1 atm (M6's flash, carried from M10b)
    converges at every state of a grid across the band, each answer
    checked from scratch.
11. **Files, reports, the command line and Python.**
    - File format 8 names the new models, and formats 1 to 7 read as
      before.
    - Report format 8 gives each model's parameters and their sources.
    - `reflux envelope` writes an envelope or a binary diagram as JSON.
    - The C API serves the new models and the envelopes within ABI 2, with
      no old function changed.
    - Python's `Database.fluid` takes the new models, and `Fluid.envelope`,
      `Fluid.critical_points` and `Fluid.binary_diagram` return arrays bit
      for bit with the V API.
    - The exit script plots a natural gas's envelope by PR, LKP and
      PC-SAFT, and water–methanol–hexane's LLE by CPA.
12. **Speed is measured**: each model's PT flash and an envelope against
    DWSIM's same package, FeOS and teqp from Python, in
    `docs/benchmarks.md`. Target: faster than DWSIM's own package, each
    flash.
13. **The checks.**
    - The full check runs the tree's own tests, never a worktree's, and
      its time is measured.
    - `tools/affected.vsh` runs the tests a change can reach.
    - M12 runs one local full check before its PR (D17).
14. CI is green, and the docs are updated:
    - README, the roadmap, design.md (every formula the code uses);
    - the data, flowsheet and report formats, `capi/reflux.h`,
      `docs/python.md`;
    - `testdata/README.md`, data-quality.md and the V notes.
    The release is made (D18).

## Decisions

| # | Decision | Choice | Why |
|---|---|---|---|
| D1 | Scope | One milestone (the owner's word): LKP, CPA, PC-SAFT with association, the HV, MHV1, MHV2, Wong–Sandler and PSRK rules, envelopes, critical points, binary diagrams with azeotropes, arc-length continuation, and M10b's carried flash. CPC and PRBS aren't needed: CPA and PC-SAFT cover associating fluids (the roadmap's "if needed"). | The roadmap's M12, with the flash item it carries. |
| D2 | Where the code lives | New modules, imported by nothing until step 12: `eos` (LKP, association, CPA, PC-SAFT), `mixing` (the EoS/Gᴱ rules, over `thermo` and `activity`), `envelope` (critical points, envelopes, binary diagrams, over `flash`, `thermo` and `numeric`), and `numeric.continuation`, a submodule as `water.if97` is. No existing file changes before bundle E. | A change to `thermo`, `activity` or `flash` reaches nearly every test file; a new module reaches only its own. This is what lets bundles B to D skip the full check (D17). |
| D3 | The contract | `thermo.Model` and `thermo.PhaseModel` unchanged. CPA, PC-SAFT and the mixing rules are `Model`s; LKP is a `PhaseModel` (D5). A model with a workspace (association's fractions between calls) uses `thermo.Scoped` as the γ–φ fluid does. If a model can't fit, the contract changes in bundle E, flagged to the owner. **Amended in step 12,** approved on 2026-12-15: Wong–Sandler's B depends on T, so `thermo` gains an optional interface, `CovolumeAt { min_volume_at(t, n) }`, which the volume solvers, the phase label and the TV flash ask first (`thermo.min_volume_at`); `Model` and `PhaseModel` themselves are unchanged, and a model without it, every other, keeps its paths. | CPA as "the proof that the contract is general" means proving it unchanged. |
| D4 | Association | Wertheim's first-order theory in Michelsen and Hendriks' Q-function form: the site fractions X solve ∂Q/∂X = 0 by successive substitution then Newton, so F needs no ∂X for its first derivatives, and the second come from one linear solve. Schemes 1A, 2B, 3B and 4C. Combining rules CR-1 and ECR, and solvation (a cross ε and β for a non-self-associating compound). One implementation, shared by CPA and PC-SAFT. | Michelsen and Hendriks (2001) make the derivatives exact and cheap. |
| D5 | LKP's form | Lee and Kesler's own: each fluid's volume root at the mixture's (Tr, Pr), Z, Hʳ, Sʳ and ln φ interpolated linearly in ω_m/ω_r, with Plöcker's pseudo-critical rules and kᵢⱼ. A `PhaseModel` like IF97: no TV or UV, which refuse it with why. Its liquid and vapour take each fluid's own root of that label. Critical points come from its envelope, not Heidemann–Khalil.<br><br>**Amended in step 5,** approved on 2026-12-09: a phase takes both fluids' roots on one branch: the branch asked for where both fluids have it, else the other where both have that, and each fluid's own root only where no branch holds both; a Z that isn't positive is refused. | It's the model DWSIM, Aspen Plus and HYSYS ship, and the one Plöcker's kᵢⱼ were fitted with. Lee and Kesler's tables check it. The alternative, teqp's and TREND's Helmholtz form, is a different model. Step 0 measures how far apart they are; if the owner prefers the Helmholtz form, this is amended before step 1.<br><br>The amendment: each fluid's own root mixed a vapour with a liquid where one fluid had no vapour root, and ω_m/ω_r above 1 extrapolated them to Z = −0.03 (methane–propane–n-decane at 400 K, 5 bar, 85% decane), which the stable phase chose: a negative volume (step 5's flash test). No fixture state moved. |
| D6 | Volume roots | Every model keeps the solvers' two branches. PC-SAFT and CPA give a `Branches` split if step 0's scan finds the solvers leaving a branch, as IAPWS-95's does. The scan's grid becomes a test: wherever P(η) has more than two roots, the solvers' answer is the stable one.<br><br>**Amended in step 0,** approved on 2026-12-08: no split. On Gross and Sadowski's 96 compounds, from 0.3 to 1.2 of each model's own Tc and 1 kPa to 100 MPa (27,456 states), P(η) never has more than three roots and thermo's solvers, ported line for line, return the stable one at every state. They miss it only below 0.15 to 0.25 of Tc, where P at the liquid walk's start (vmin) is below p and a fourth root lies past the liquid's. That's below every probed compound's melting point (0.39 to 0.70 of Tc), in the solid. So PC-SAFT and CPA give a `Branches` with `no_state` below a floor in T, which step 4 sets from its own scan (step 3 for CPA), and the scan's grid becomes the test: inside the floor the solvers' answer is the stable root; below it, no state. | Privat et al.'s five roots; M5a's lesson.<br><br>The amendment: the scan found nothing for a split to do in the fluid. A floor refuses the solid's states, where a fluid answer would be wrong anyway. |
| D7 | PC-SAFT | Gross and Sadowski's: hard chain and dispersion (2001), association (2002), Barker–Henderson diameters, their universal constants; kᵢⱼ on the dispersion energy. No polar terms. `min_volume` at η = π/(3√2).<br><br>**Amended in step 0,** approved on 2026-12-08: the parameters are Gross and Sadowski's where they have a compound, else Esper et al. 2023's (FeOS's `esper2023.json`, Apache-2.0, checked against the paper's supporting information), for compounds without a dipole: 339 of reflux's, against about 90. Esper's 160 dipolar records are refused with why (no polar term). Their acceptor-only sites are kept but used only where a pair gives its cross ε and β (D4's solvation). The 39 fits that stopped on a bound of the regression are listed in data-quality.md and noted in a report. | The published model and its parameter tables. Polar PC-SAFT needs dipole moments' fits that ChemSep doesn't carry.<br><br>The amendment: the owner's word, once the supporting information matched FeOS's file. |
| D8 | CPA | Kontogeorgis's: SRK with a = a₀(1 + c₁(1 − √Tr))², the simplified radial distribution g = 1/(1 − 1.9η), η = b/(4v), parameters a₀, b, c₁, ε and β per compound; kᵢⱼ on a, and ε and β by D4's rules. | "Ten years with CPA"'s form, the one its parameters were fitted for. |
| D9 | Binary parameters | Each kᵢⱼ (PC-SAFT, CPA, LKP, Wong–Sandler) and each cross ε or β is an expression in T, as format 4's activity pairs are, its T-derivatives exact by `Expr.jet`. A constant is the simplest expression. | CPA's water–alkane kᵢⱼ is linear in T in its papers; one form for every pair keeps the file one language. |
| D10 | Mixing rules | A `mixing.GeCubic`, a `Model` over a cubic's pure aᵢ(T) and bᵢ (`thermo.Cubic`'s fields and α) and an `activity.Model`'s Gᴱ: HV (Gᴱ at infinite pressure, the cubic's own constant), MHV1 (q₁ by equation: −0.593 SRK, −0.53 PR), MHV2 (q₁ −0.478, q₂ −0.0047 for SRK), Wong–Sandler (with its kᵢⱼ), and PSRK. `thermo.Cubic` is untouched, so vdW1's every answer keeps its bits.<br><br>**Amended in step 0,** approved on 2026-12-08: q₂ is −0.0047, as Dahl and Michelsen 1990 and Michelsen 1990 both print; the plan had dropped its sign. | Each rule is a function of Gᴱ and its derivatives, which `activity` gives exactly (M6). A cubic's own code path is what every golden rests on.<br><br>The amendment: the papers, read on 2026-12-08. |
| D11 | PSRK | Holderbaum and Gmehling's: SRK, Mathias–Copeman α (the component files' constants; a compound without them takes Soave's, noted), MHV1 with q₁ = −0.64663, and UNIFAC on PSRK's table (Horstmann et al. 2005), gases among its groups. `activity.Variant.psrk` names it (step 12); before that its table is a fixture. | The published model; Mathias–Copeman constants are in reflux already. |
| D12 | Continuation | `numeric.continuation`: pseudo-arclength on a system with one free variable and a specified one, Michelsen's (1980) choice of the specified variable as the one changing fastest, steps controlled by Newton's iterations and the predictor's error, extrapolated by cubic Hermite polynomials. | One tool for envelopes, saturation lines, binary diagrams and critical curves. M7's seven columns left for pseudo-arclength could use it later (Not in M12). |
| D13 | Critical points | For a `Model`: Heidemann and Khalil's criteria in Michelsen's tangent-plane form (Michelsen and Mollerup, chapter 12), in (T, V), solved by Newton from the envelope's estimate or the composition's pseudo-critical. For a `PhaseModel`: where the envelope's ln K pass through zero, by interpolation then Newton on the envelope's equations. A composition may have more than one; each is returned with its kind.<br><br>**Amended in steps 9 and 10,** approved on 2026-12-10: for a `Model`, the spinodal λ₁(B̃) = 0 is traced by continuation in (ln T, ln V) from every sign change of λ₁ on four isotherms, and C's zeros on it located, each marked stable or not; no Newton from a pseudo-critical start, which finds one point where a composition may have three. For a `PhaseModel`, the interpolation is the answer: the envelope's equations meet their trivial solution (every K one) at the critical point, so Newton there is singular. The line is corrected at ln K_ref = ±0.005 and the Hermite polynomial between gives T and P. | Exact and checkable for Helmholtz models; the envelope's own limit for the rest.<br><br>The amendments: a pseudo-critical start converges to whichever point is nearest and says nothing of the others (Heidemann and Khalil's methane–H₂S has two at half H₂S). Newton on the envelope's equations at K = 1 is a bifurcation; correcting nearer than ±0.005 lost more to conditioning than the polynomial gained (methane–ethane 1.5e-11 at 0.0059, 3.9e-8 at 0.00047). |
| D14 | Envelopes | Michelsen's (1980) method: Newton on ln Kᵢ, ln T and ln P at a given vapour fraction, the specified variable chosen by D12, from a bubble or dew point at low pressure (Wilson's start, then `flash`'s), through the critical point where ln K change sign, the incipient phase's labels swapped there. Three-phase envelopes aren't in M12. | The standard method, and what DWSIM and every simulator draw. |
| D15 | Binary diagrams | P–x–y at T and T–x–y at P, traced by D12 from one pure component's saturation point; an azeotrope found where x = y along the trace and finished by `flash.azeotrope_p` or `azeotrope_t`; the trace stops and says why at a critical point, the other pure component, or a liquid–liquid split found by stability. | M10a's exit script made T–x–y by a flash per point; a trace is exact and finds its azeotropes. |
| D16 | Formats and API | File format 8: `equation = "LKP"`, `"CPA"`, `"PC-SAFT"` and `"PSRK"`; a cubic's `mixing = "HV"`, `"MHV1"`, `"MHV2"` or `"WS"` with format 4's `liquid` and `[[model.pairs]]` for its Gᴱ; `[[model.eos_pairs]]` for D9's parameters. Report format 8: each model's parameters and sources. `reflux envelope FILE [--stream NAME] [--json]` and `reflux envelope FILE --binary A B --at "300 K"`. The C API: new equation codes and `reflux_envelope`, `reflux_critical_points`, `reflux_binary_diagram`, within ABI 2.<br><br>**Amended in step 14,** approved on 2026-12-15: one more function, `reflux_fluid_ge_cubic`, a cubic with an EoS/Gᴱ rule, since `reflux_fluid_new` has no place for a rule, a liquid model or its pairs (its arguments are `reflux_fluid_gamma_phi`'s, with the rule and Wong–Sandler's kᵢⱼ); and `reflux_psat` answers more than before, no answer it gave changed: an M12 model's compound alone (`thermo.pure_of`), and where thermo's successive substitution fails (near Tc, and n-butane at 10 K), the envelope's Newton from the model's critical point. | As every milestone since M4: the file's documentation is the API's (M10b's D3). Adding functions breaks no caller (M5b and M8 did so within ABI 1). |
| D17 | Checks | Step 0's two tools, then: inside a bundle and at its end, `tools/affected.vsh` (fmt and vet on what changed, the tests of every module a change can reach, the build and the smoke runs) and the planted mistakes. Bundles A to D change only new modules and tools (D2), so their affected tests are their own. **One local full tcc check, at the end of bundle E,** before the PR. CI runs the full matrix on GitHub's machines at every push the owner asks for. Locally, gcc runs only `tools/python.vsh test`, in bundle E. | The owner's word: full checks take 70 to 90 minutes and load the laptop. CI already runs what a local full check would, on both OSes and compilers; the local one catches it before a push. |
| D18 | Version | v0.10.0, a minor release for an addition, ABI 2 unchanged. | The CHANGELOG's rules. |
| D19 | Who writes what | As before, I write it all unless you claim a step. | |

## Steps

```mermaid
flowchart LR
  S0[0 Checks and spikes] --> S1[1 LKP]
  S0 --> S2[2 Association]
  S2 --> S3[3 CPA]
  S2 --> S4[4 PC-SAFT]
  S1 --> S5[5 Behind the flash]
  S3 --> S5
  S4 --> S5
  S0 --> S6[6 HV, MHV1, MHV2, WS]
  S6 --> S7[7 PSRK]
  S0 --> S8[8 Continuation]
  S8 --> S9[9 Critical points]
  S8 --> S10[10 Envelopes]
  S9 --> S10
  S10 --> S11[11 Binary diagrams]
  S5 --> S12[12 Data and components]
  S7 --> S12
  S11 --> S12
  S12 --> S13[13 Files, reports, command line]
  S13 --> S14[14 C API and Python]
  S12 --> S15[15 The carried flash]
  S14 --> S16[16 References]
  S15 --> S16
  S16 --> S17[17 Speed]
  S17 --> S18[18 Release, docs, review]
```

In five bundles, related steps together (D17 for the checks):
- **A, step 0:** the checks' tools and the spikes. No V module changes.
- **B, steps 1 to 5:** the equations of state, in the new `eos` module.
  Its own tests by `tools/affected.vsh`, no full check.
- **C, steps 6 and 7:** the mixing rules, in the new `mixing` module. Its
  own tests, no full check.
- **D, steps 8 to 11:** continuation, critical points, envelopes and
  binary diagrams, in `numeric.continuation` and the new `envelope`
  module. Their own tests, no full check.
- **E, steps 12 to 18:** everything existing that changes (`components`,
  `activity`'s variant, `flowsheet`, `capi`, Python, `flash` for the
  carried item), the references, speed, the release and the review. The
  one local full check, and `tools/python.vsh test`.

B, C and D need nothing from each other but step 0, so their order is the
owner's; as written, B first.

### 0. Checks and spikes — done: D6 amended, D5 kept, both approved; D7 and D10 amended, approved

**The checks** (bundle A's tools, used from bundle B on):
- `tools/check.vsh` formats, vets and tests the tree's own files, never
  `.claude/`. It's measured before and after.
- Removing the two merged worktrees is the owner's to say, separately: it
  doesn't change what the check runs once the check skips them.
- `tools/affected.vsh [BASE]` finds the files changed since BASE (`main`
  by default) and the modules they're in. It follows imports backwards to
  every module that can reach them, and runs those modules' test files,
  then fmt, vet, the build and the smoke runs. It prints which tests and
  why.
- Its own test: a change to `numeric` names nearly everything, a change to
  `eos` names `eos` alone.

**The spikes** (`spike/m12/`), before step 1:
- **LKP's two forms** (D5):
  - Lee and Kesler's (T, P) form and teqp's Helmholtz form, by mpmath, on
    pure fluids from ω = 0 to 0.6 and Plöcker's mixtures;
  - how far apart their Z, Hʳ and ln φ are, liquid and vapour;
  - which form DWSIM's package uses, read from its code.
- **PC-SAFT's roots** (D6): a brute-force scan of P(η) on isotherms from
  0.4 Tc to 1.2 Tc for Gross and Sadowski's compounds; whether the
  volume solvers find the stable root, and where they leave a branch.
- **Association's cost** (D4): X by successive substitution and Newton,
  per call and per flash; whether keeping X between calls in a workspace
  pays.
- **References:**
  - teqp and FeOS installed by a pinned uv script, their PC-SAFT and CPA
    against each other at a few states;
  - ThermoC's `crit2` run from a script;
  - DWSIM's LKP, PC-SAFT and envelope run from a script;
  - thermo's `PSRK` at a few states.
- **Data and licences:**
  - which of reflux's 640 compounds each parameter source covers, by CAS;
  - FeOS's and the parameter files' licences, thermo's PSRK tables,
    Clapeyron's CSVs and ThermoC's files;
  - which papers the owner has (below).

Any decision a spike contradicts is amended in the plan's table before step
1, and flagged.

**Done** (2026-12-08): D6 amended and D5 kept as drafted, with its
measured gap below; the owner approved both on 2026-12-08. No module of
reflux's own changed but the new `affected`.

**The checks.**
- **[tools/check.vsh](../tools/check.vsh)** now checks the tree's own
  top-level paths (`own_paths`): every directory and file whose name doesn't
  start with a dot, so never `.claude/`. It reads 23 test paths holding 172
  test files, against the 459 `v test .` compiled with the two worktrees
  inside. `--list` prints the paths and stops. fmt over the paths took 62 s
  and vet 3.7 s, both passing. The test run itself isn't timed yet: it's
  the full check this plan keeps for bundle E, so it's measured there.
- **[tools/affected.vsh](../tools/affected.vsh) and the
  [affected](../affected/affected.v) module:** a module of its own, as
  `release` is for the release gate, so its rules are tested without git.
  - It takes the files changed since BASE's merge base, committed or not,
    untracked too, `.claude/` left out.
  - From every V file's import lines it finds each module whose code can
    reach a changed one, with the chain that does it as the reason.
  - It runs the tests of those modules, any test that imports one, and any
    test that names a changed data file. A test names one by its base name
    whole (`dwsim.py` isn't named by `gen_m3_dwsim.py`), or its stem or
    directory quoted, on a line of code: a comment names a file for its
    reader. That's how tests build paths, with
    `os.join_path(..., 'flowsheets', 'golden')`.
  - `data/` is `components`' change. A spike's test never runs.
  - It runs fmt and vet on the changed files, and `v -check` on changed
    scripts and `tools/` programs. If `main` is reached, it builds reflux
    and runs check.vsh's smoke runs.
  - Its notes name what it can't run: `tools/python.vsh test` when `capi`
    or `python/` is reached, a full check when CI's setup or V's version
    changes. `--list` prints the plan with every reason.
- **Its test** ([affected_test.v](../affected/affected_test.v), 10 tests):
  - On the real tree, a change to `numeric/lu.v` reaches 163 of the 173
    test files, and the build. The 10 left are in `affected`, `chem`,
    `quantity`, `release` and `water.if97`, whose code imports nothing of
    reflux's but `quantity`.
  - A module `eos` added to the real tree reaches its own two tests alone,
    and no build.
  - On made-up trees: chains of importers, a changed test alone, a deleted
    file, data by name, a name whole and in code, programs and notes.
- **Run on this bundle's own change:** `affected_test.v`, fmt and vet on the
  four changed V files, `v -check` on both scripts; 10 s in all. Its first
  run on the finished bundle also ran 11 DWSIM and transport tests, 3.6
  minutes: they named `spike/m12/dwsim.py` inside `gen_m3_dwsim.py` and
  the like, or `docs/v-for-go.md` in a comment. Hence the whole name, in
  code; tests that open a doc (`'docs', 'report-format.md'`) still run.
- **Planted mistakes:** 17. 13 caught, 3 after tests were added (a spike's
  test run, a test type-checked as a program, `v.mod`'s note missing), 1
  whose code went (de-duplicating a module's imports, which nothing reads).
  The last three, on the whole name in code, were caught by the test added
  with it.

**The spikes,** in [spike/m12/](../spike/m12/). Python 3.13 by uv,
everything pinned: mpmath 1.3.0, NumPy 2.2.6, teqp 0.23.1 (PyPI), thermo
0.6.1, pythonnet 3.0.5 for DWSIM 9.0.5.

**LKP's two forms** ([lkp_forms.py](../spike/m12/lkp_forms.py), mpmath at
40 digits; D5):
- **The paper.** Table 1's constants are from the owner's copy of Lee and
  Kesler (1975), read by PyMuPDF and kept out of the repository. Table 5's
  Z⁽⁰⁾ to its printed digits wherever checked: 0.0145, 0.0579 and 0.1158 at
  Tr 0.30 and Pr 0.05, 0.2 and 0.4, 0.9904 at (0.70, 0.01), and 0.1959 and
  0.4648 at Pr 1.0 and Tr 0.99 and 1.01. At (1.00, 1.00) the table prints
  the simple fluid's critical Z, 0.2901; the equation's own value there is
  0.2918, its critical point not exactly at (1, 1).
- **Each fluid's Z and Hʳ** come from its αʳ = B/Vr + C/2Vr² + D/5Vr⁵ + E
  to 5.9e-39: the paper's departure functions are that αʳ's derivatives.
- **The two forms.** Lee and Kesler's: each fluid's own root at (Tr, Pr),
  then Z, Hʳ and ln φ interpolated in ω/ω_r. The Helmholtz form: αʳ
  interpolated at the same (Tr, Vr), one root of its pressure. They're the
  same model at ω = 0 and ω_r, as they must be.
- **Where they're compared.** A pure fluid is compared only where every
  equation's stable root (the least Gʳ) is of one kind: the liquid or the
  vapour of several roots, or the only root. Elsewhere the two fluids'
  stable phases differ (the plan's second risk), so the (T, P) form there
  mixes a liquid's Z with a vapour's. Over Tr 0.3 to 4 and Pr 0.01 to 10,
  the worst differences:

  | ω | phase | ΔZ/Z | ΔHʳ/RTc | Δln φ |
  |---|---|---|---|---|
  | 0.1 | vapour | 8.5e-5 | 3.7e-4 | 3.5e-5 |
  | 0.1 | liquid | 0.013 | 0.15 | 0.18 |
  | 0.1 | one root | 0.023 | 0.17 | 0.21 |
  | 0.2 | liquid | 0.019 | 0.24 | 0.29 |
  | 0.5 | liquid | 0.033 | 0.62 | 0.73 |
  | 0.5 | one root | 0.26 (at Tr = Pr = 1) | 0.78 | 0.79 |
  | 0.6 | liquid | 0.10 | 2.2 | 2.5 |
  | 0.6 | one root | 0.40 (at Tr = Pr = 1) | 2.3 | 2.7 |

  In a gas they agree to the second virial coefficient, which is linear in ω
  at fixed Tr either way. In a liquid they're different models, more so as
  ω leaves 0 to ω_r: above ω_r both extrapolate, differently.
- **A mixture.** Methane and n-decane on Plöcker's rules, kᵢⱼ = 1, ln φᵢ
  by mpmath's derivatives of n·gʳ at (T, P) and of n·αʳ at (T, V):
  - 400 K, 1 bar, half each, vapour: 7e-7 apart;
  - 400 K, 50 bar, 30% methane, liquid: 0.008 and 0.013;
  - 300 K, 200 bar, 20% methane, liquid: 0.83 and 0.20.
- **DWSIM's form** (LeeKeslerPlocker.vb, read): Lee and Kesler's own, each
  fluid's root at the mixture's (Tr, Pr), ln φᵢ by Plöcker's composition
  derivatives. Unlike Plöcker it has R = 8.314, each compound's own Vc
  (ChemSep's) in Vc,ij where Plöcker has Zc = 0.2905 − 0.085ω, and a kᵢⱼ
  of 0 read as 1. Step 16 explains its numbers by those.
- **teqp's LKP** is the Helmholtz form. On the paper's constants it's 2.2e-5
  off at dense states, and to 4.6e-15 with its own d₁. Its simple fluid's
  d₁ is 0.155428e-4, where Lee and Kesler's Table 1 (and DWSIM) has
  0.155488e-4. teqp took it from Plöcker's Table A-I, which reprints Lee
  and Kesler's 24 constants with this one misprinted (the other 23 are the
  same): a report to make to teqp, naming the original.
- **So D5 stands.** Lee and Kesler's form is the one their tables, DWSIM,
  Aspen Plus and HYSYS have, and the one Plöcker's kᵢⱼ were fitted on. The
  Helmholtz form is consistent in (T, V) but a different model in liquids:
  1–10% in Z and 0.2–2.5 in ln φ. Whether to keep D5 is the owner's.

**PC-SAFT's roots** ([pcsaft_roots.py](../spike/m12/pcsaft_roots.py); D6):
- **The model.** Gross and Sadowski's pure PC-SAFT is written in float64,
  with 2B association by its closed form, and checked against teqp's
  PC-SAFT. On 78 non-associating compounds at 5 random states each, αʳ
  agrees to 7.9e-13 relative.
  - X's closed form must be 2/(1 + √(1 + 4k)). The textbook
    (−1 + √(1 + 4k))/2k cancels at small k: mass action held only to
    1.4e-9, and to 2.2e-16 once rewritten. A note for step 2.
- **min_volume** is n·(π/6)N_A·Σxᵢmᵢσᵢ³/0.7405, with σ for the T-dependent
  d (d < σ), since `min_volume(n)` has no T. The model's own η stays below
  0.7405 there and P is finite, as IAPWS-95's is at its vmin; the liquid
  walk already handles that.
- **The scan.** All 96 of Gross and Sadowski's compounds (FeOS's files), 18
  of them associating:
  - isotherms at 0.3 to 1.2 of each model's own Tc, found here as the
    highest T with a loop;
  - 26 pressures from 1 kPa to 100 MPa;
  - every root of P(η) = p by a scan of 3,600 points in η, refined by
    bisection;
  - the stable root by Gʳ, against thermo/model.v's `stable_volume`,
    `liquid_volume` and `vapor_volume`, ported line for line.

  **At all 27,456 states the solvers returned the stable root, and no state
  had more than three roots.**
- **Below 0.3 Tc and up to 10 GPa** (8 compounds, `pcsaft_roots.py ...
  low`) the solvers miss the stable root at every pressure, from 0.25 Tc
  down for decane, benzene and CO₂, from 0.2 Tc for methane and eicosane,
  from 0.15 Tc for water. There's a fourth root past the liquid's, and P at
  the liquid walk's start (vmin) is below p, so the walk finds no liquid.
  - Every such T is below the compound's melting point: methane 0.47 Tc,
    decane 0.39, benzene 0.49, water 0.39, CO₂'s triple point 0.70.
  - Privat et al.'s extra roots are there, in the solid.
  - **D6 is amended** (the table): no split, and a floor in T below which
    PC-SAFT and CPA have no state.
- **Association's cost** (water, 350 K, η 0.30; Python, so only the ratios
  and iterations count):
  - αʳ per call: 14.5 µs without association, 16.4 with X by its closed
    form, 24.3 by damped substitution (15 iterations).
  - Newton on X(1 + kX) = 1, to 1e-14: 3 to 10 iterations from X = 1, the
    most in a dense liquid. From the X of a state 1% less dense, 3 to 4.
  - Substitution takes 14 to 39 iterations.
  - So a workspace carrying X between calls halves a liquid's Newton
    iterations (D3's `Scoped`, as the γ–φ fluid has it). D4 stands.

**References** (each run from a script):
- **teqp 0.23.1** (PyPI) installs by uv and runs: PC-SAFT (above), LKP
  (above), and CPA, which step 3 checks against.
  - FeOS's model isn't needed as a second PC-SAFT. teqp is one, and
    DWSIM's is a third. FeOS serves for its parameter files.
- **ThermoC's `crit2`** runs from a script, with two conditions:
  - its working directory must be DWSIM's folder, since it opens
    `./ThermoCS/parameters/MODEL/NAME;ID` relative to it;
  - its answers come on stdin: the number of components, the names, and
    each parameter set's id.
  - On PR with its one-fluid rule it printed CO₂ and n-decane's critical
    curve, from CO₂'s critical point (304.21 K, 7.3825 MPa) on.
  - A pair needs its own parameter file: PR's one-fluid rule has two, so
    step 16 writes its own.
  - Its PC-SAFT has 92 compounds' files. Its README states no licence, so
    it's a reference to run, nothing copied.
- **DWSIM 9.0.5** ([dwsim.py](../spike/m12/dwsim.py)):
  - Its LKP and its "PC-SAFT (with Association Support)" packages give
    fugacities from a script. Its PC-SAFT is Gross and Sadowski's, with 94
    compounds in its `pcsaft.dat`.
  - It has no PSRK, MHV or Wong–Sandler package. Its ThermoC package fails
    to load: no `ThermoCS` assembly.
  - Its envelope is `DW_ReturnPhaseEnvelope(PhaseEnvelopeOptions)`. On PR,
    half methane and half ethane, it gave 149 bubble and 285 dew points and
    a critical point at 265.93 K and 68.15 bar.
  - It steps T and P by flashes (TVF from 0.3 Tb, PVF from 1 atm), not by
    continuation.
- **thermo 0.6.1's `PSRK`** ([psrk.py](../spike/m12/psrk.py)) is incomplete
  by its own docstring: no fugacities. On its own example (CO₂ and
  n-hexane, 313 K, 1 MPa) it gives a·α (1.4982839752515456), b and both
  volume roots. So step 7 holds a·α and the roots to thermo's, and ln φ to
  mpmath's derivatives of the same F.

**Data and licences** ([coverage.py](../spike/m12/coverage.py)), against
reflux's 642 component files:

| Source | Licence | Covers |
|---|---|---|
| FeOS `gross2001.json` (Gross and Sadowski 2001) | Apache-2.0 | 73 of its 78 compounds, by CAS |
| FeOS `gross2002.json` (associating, 2002) | Apache-2.0 | 17 of 18 |
| FeOS `gross2002_binary.json` | Apache-2.0 | 9 pairs |
| FeOS `esper2023.json` (Esper et al. 2023, PCP-SAFT) | Apache-2.0 | 499 of reflux's: 221 plain, 118 associating with no dipole, 160 with a dipole |
| Clapeyron `PCSAFT_like.csv` | MIT | 552 species, 279 of reflux's by name |
| Clapeyron `CPA_like.csv`, `CPA_unlike.csv` | MIT | all 27 species; 21 of 22 pairs. Not used: only water's values are the papers' (step 0, "The papers") |
| Clapeyron `LKP_unlike.csv` (Plöcker's, as 1 − kᵢⱼ) | MIT | all 142 pairs in reflux |
| thermo's PSRK table (`PSRKSG`, `PSRKIP`) | MIT | 569 of the 584 compounds with UNIFAC groups, every subgroup and main-group pair; 15 lack a pair |
| Mathias–Copeman constants | ChemSep's, in reflux | 515 compounds |

- **Plöcker's kᵢⱼ, two copies.** Clapeyron's 142 pairs against DWSIM's
  `lkp_ip.dat` (140; GPL, compared, never copied): 128 agree.
  - Of the other 9, DWSIM lost three decimal points: CO₂–benzene 1018 for
    Clapeyron's 1.018, hydrogen–ethylene 1408 against 1.498, and
    hydrogen–propane 1828 against 1.826.
  - Three more hydrogen rows differ. Hydrogen–methane is 1.604, Clapeyron's
    hydrogen–ethane; hexane is 2.466 against 2.456, heptane 2.834 against
    2.634.
  - Three hydrocarbon pairs differ by 0.002 to 0.010.
  - 5 pairs are Clapeyron's alone.
  - Plöcker's paper settles them (below): Clapeyron's are the paper's.
    Step 12 takes them and lists each of DWSIM's differences.
- **The papers.** I found no open copy of any but Lee and Kesler's. The
  owner fetched 15 through his university on 2026-12-08, kept out of the
  repository. Each table was read twice, from the text and from the page
  image, and held against the copies above:
  - **Plöcker et al. 1978.**
    - Table I's 142 kᵢⱼ are Clapeyron's, all 142, to the printed digit.
    - DWSIM's `lkp_ip.dat` (140 rows) agrees on 127. It has three
      decimal points lost (CO₂–benzene 1018, H₂–ethylene 1408 for 1.498,
      H₂–propane 1828 for 1.826) and hydrogen–methane 1.604 (the paper's
      1.216; 1.604 is hydrogen–ethane). It also has hydrogen–n-hexane 2.466
      (2.456), hydrogen–n-heptane 2.834 (2.634), methane–n-pentane 1.2401
      (1.240), propane–n-pentane 1.008 (1.006), n-pentane–n-hexane 0.998
      (0.996) and n-octane–n-decane 0.991 (0.999). Three rows have garbled
      names (nitrogen–methane, hydrogen–n-butane, methane–CO), and it has
      no n-nonane–n-decane or ethane–hydrogen.
    - Table A-I misprints Lee and Kesler's d₁ (above). The paper says
      only "molar critical volume", but its eq. 14 gives back a pure
      fluid's Pc only with v_c = (0.2905 − 0.085ω)RTc/Pc, and its eq. A12
      differentiates z_c as −0.085 ω: D5's form, not DWSIM's ChemSep Vc.
  - **Gross and Sadowski 2001 and 2002.**
    - The 2001 universal constants (Table 1) are the spike's.
    - All 78 compounds of its Table 2 are FeOS's `gross2001.json` (M, m,
      σ, ε/k), and all 18 of 2002's Table 1 are FeOS's `gross2002.json`,
      every one 2B as the paper says.
    - Of 2002's Table 2 kᵢⱼ, 9 of 10 are FeOS's. Methanol–isobutanol
      (0.05) is missing there, as isobutanol has no parameters.
    - 2001's Table 4 has kᵢⱼ for simple pairs: step 4's fixture, if its
      test wants one.
  - **Kontogeorgis et al. 2006, parts 1 and 2.** These are CPA's source,
    and Clapeyron's CSVs aren't a copy of them.
    - Part 1's Table 4 (18 associating compounds: b, a₀, c₁, ε in bar·L/mol,
      β) and Tables A1 and A2 (Tc, Pc and m, from which b and a₀ follow:
      inert compounds from propane to n-eicosane) are the data.
    - Clapeyron's CPA rows match only water.
      - Its alkanes' b are A2's, but a₀ is 1.5–2.4% higher and c₁ about
        2% lower (propane a₀ 9.1187 against 8.9832).
      - Its alcohols are near the papers' but not the same (methanol's ε
        244.76 against 245.91).
      - Its dodecanol a₀ is ten times too large.
      - Its `CPA_assoc.csv` SMILES are wrong (1-hexanol's "C(=O)O").
      - Its kᵢⱼ aren't Part 1's Table 7 (methanol–pentane 0.0555 against
        0.051).
    - Part 2's Table 1 gives each system's combining rule (ECR or CR-1),
      and its Table 2 the water–alcohol kᵢⱼ by scheme (water–methanol
      0.035 with methanol 3B and ECR, −0.09 with 2B). Step 3 types these twice, with no second copy
      to hold them to.
  - **Holderbaum and Gmehling 1991.**
    - Its A₁ is −0.64663 (D11).
    - Table 3's gas groups (CO₂, CH₄, N₂, H₂S, H₂, CO) are thermo's R and
      Q; thermo has CH₄'s r as 1.1292 for the paper's 1.129.
    - Table 4's 20 pairs (40 directions, c printed ×100) match thermo's
      `PSRKIP` in 28.
      - In five, thermo has b rounded to four decimals (CO–N₂ both ways,
        H₂S–N₂, CO₂–CH₂, CH₂–CH₄).
      - Six are later revisions: H₂S–CH₄, N₂–CH₂ and H₂–CH₂, both ways.
      - CO–CH₄'s a is 71.623 in the paper and 1.6233 in thermo and in
        Clapeyron alike. It could be a revision or a copied slip; the
        revisions (Fischer and Gmehling 1996, Horstmann et al. 2000) aren't
        in hand.
  - **Horstmann et al. 2005.**
    - Its Table 1's eight new subgroups (F₂ to ClNO) are thermo's R and Q.
    - Its Table 2 lists only the new and revised pairs: 75 rows, 150
      directions. 144 are thermo's. Of the other six, three are float32
      noise in thermo (5–83's 4479.8), and in three thermo rounds to four
      decimals: 18–85's a 0.09021, 57–48's b 0.003833, 60–83's b −0.001177.
    - So step 7's table is thermo's with those three put back to the
      paper. The rest of the matrix is in no paper in hand, and stays
      thermo's.
  - **The mixing rules.**
    - Michelsen 1990 (MHV1): q₁ −0.593 for SRK, −0.53 for PR, −0.85 for
      van der Waals.
    - Dahl and Michelsen 1990 (MHV2): q₁ −0.478 and q₂ −0.0047 for SRK,
      as Michelsen 1990 also gives (−0.4783, −0.0047). D10 had q₂ as
      +0.0047: amended (the table). Michelsen's first MHV2, with a cut-off
      α and a parabola below it, isn't the one D10 takes.
    - Huron and Vidal 1979 and Wong and Sandler 1992: fitted pairs, the
      latter's on PRSV, which reflux lacks. No numbers for step 6 beyond
      the equations.
  - **Michelsen 1980 and Heidemann and Khalil 1980** have figures, not
    tables: a 7-component natural gas, an H₂S-rich mixture with two
    branches and no critical point, and critical lines with several
    critical points per composition (CH₄–H₂S, CO₂–n-hexadecane). They're
    cases for steps 9 and 10 to reproduce in kind. Neither prints the
    multicomponent compositions: Michelsen takes his from Heidemann and
    Khalil's 1979 AIChE meeting paper, not in hand. Heidemann and Khalil's
    binaries (CH₄–H₂S at 0.0525 and 0.933 H₂S) are given in full.
  - **Huang and Radosz 1990:** Table VII's closed forms of X for each
    bonding type check step 2's X beside mpmath. Its Table VIII gives
    alkanols 3B rigorously, assigned 2B, and water 4C, assigned 3B. CPA
    Part 1 takes water as 4C.
  - **Esper et al. 2023's supporting information** (the owner's, on
    2026-12-08): the parameters as JSON and as a tab-separated CSV, Table
    S5 (the same rounded, as a PDF), each fit's statistics, and the
    starting values and bounds of the regression (Tables S1 to S3).
    - All 1,842 records are FeOS's `esper2023.json`, value for value, with
      the same names and CAS numbers. FeOS nests the association sites, and
      gives 703 non-associating compounds their acceptor sites (`nb`) for
      induced association in mixtures. The paper's Table S5 lists no sites
      for them (acetone: none).
    - The CSV's `na` and `nb` are the JSON's swapped: 2-hydroxy-2-
      methylpropionitrile is nA 2, nB 1 in Table S5 and the CSV, na 1, nb 2
      in the JSON. In a pure fluid with A–B bonds only, that's the same
      fluid. In a mixture's cross-association it isn't, so step 12 takes
      the JSON's labels, as FeOS does, and holds the pure fluids to the
      CSV's values.
    - Pyrrole, 2,5-dimethylpyrrole, indole and 2-methylindole have a donor
      site in the CSV, but none in the JSON or FeOS. Nothing in a pure
      fluid depends on it.
    - The CSV gives each compound's fitted ranges in T (vapour pressure
      and liquid density) and its deviations. So step 12 can record a
      model's range per compound, and step 4's floor has a check.
    - 180 records reached a bound of Table S3 (Table S5 marks them ⋆).
      Acetic acid's association went to both lower bounds (κ 1e-4, ε/k
      200 K), so its association is off. Of reflux's 499 compounds in the
      set, 39 of the 339 without a dipole reached a bound (33 associating,
      6 non-polar).
    - Water is 2B here (m 2.3695), against Gross and Sadowski's 2B with m
      1.0656 and CPA's 4C.
    - The SI states no licence; FeOS ships the same values under
      Apache-2.0.

**For the owner:**
- D6 as amended (the table): approved on 2026-12-08.
- D5: keep Lee and Kesler's form, or take the Helmholtz form. Kept, on
  2026-12-08.
- The papers: 15 fetched by the owner on 2026-12-08 and checked ("The
  papers", above). D10 amended (MHV2's q₂ is −0.0047, not +0.0047):
  approved on 2026-12-08.
- Esper et al.'s 2023 parameters: taken, D7 amended, approved on
  2026-12-08. Gross and Sadowski's first, Esper's for the 339 of reflux's
  compounds without a dipole, the 160 dipolar refused. The supporting
  information matches FeOS's file record for record ("The papers",
  above); 39 of the 339 sit on a fitting bound.
- The two worktrees inside the tree: the check no longer reads them;
  removing them is still yours.
- Reports upstream: to teqp, its d₁ (Plöcker's misprint of Lee and
  Kesler's); to DWSIM, `lkp_ip.dat`'s 13 rows; to Clapeyron, its CPA
  dodecanol a₀ and SMILES; to thermo, `PSRKIP`'s three rounded values
  and CO–CH₄, once a revision settles it.

### 1. Lee–Kesler–Plöcker — done

`eos/lkp.v`:
- the simple and reference fluids' BWR equations, each with its exact
  derivatives, and its volume roots in Vr (its own solver: a BWR's
  P(Vr) at fixed Tr);
- Plöcker's pseudo-critical rules with their composition derivatives;
- D5's interpolation of Z, Hʳ, Sʳ and ln φ, with ln φ's T, P and n
  derivatives;
- `eos.Lkp` as a `thermo.PhaseModel`, with `NoState` outside the
  correlation's range.

Tests:
- Lee and Kesler's tables to their digits;
- mpmath's fixture from the paper (`tools/gen_m12_lkp.py`);
- ln φ's derivatives against central differences;
- Gibbs–Duhem.


**Done** (bundle B, 2026-12-09): `eos/bwr.v` (Lee and Kesler's two fluids:
αʳ and its derivatives in (Tr, Vr), each branch's root by its own walk, g =
Gʳ/RT with its derivatives through the root), `eos/lkp.v` (`eos.Lkp`, a
`thermo.PhaseModel`: Plöcker's rules and their composition derivatives,
D5's interpolation, ln φ and its T, P and n derivatives, the residual
properties, labels by Lee and Kesler's critical volume, no state below
Tr,m 0.30), `eos/param.v` (D9's T-dependent parameters), `eos/error.v`;
`tools/gen_m12_lkp.py`, `tools/gen_m12_lk_tables.py` and their fixtures.
- αʳ and its derivatives mpmath's to 1e-13; the roots to 6.9e-16 of Vr,
  g's first derivatives to 6.7e-13 and its second to 5.6e-12 (they divide
  by ∂Pr/∂Vr, small near a spinodal). The walks against a brute-force scan
  of Pr(Vr) from Tr 0.30 to 4.0: each branch's root the scan's, the loop
  beyond the vapour spinodal at low Tr (a spurious root) never taken.
- Plöcker's mixtures, a T-dependent kᵢⱼ among them: Z, ln φ, Hʳ, Sʳ, Cpʳ
  to 1.9e-15, ln φ's derivatives to 1.4e-14 of mpmath's.
- Lee and Kesler's printed Tables 5 to 14 (ten rows each, every Pr):
  Tables 5, 6, 7, 9 and 11 to rounding (0.57 of the last digit; one cell
  of 11 at 0.87). The deviation tables part at Tr 0.3 and 0.5 below Pr 5
  (up to 19 units, Table 10) where Z agrees: the printed reference fluid's
  g there joins others' correlations (their p. 510), as the generator's
  model shows too. The Cp tables part in the liquid and near Tc (up to 60
  units, Table 14), a difference quotient's scatter. Each table's worst
  and count past 0.6 units can't grow.
- ln φ's T and P derivatives against central differences, Gibbs–Duhem,
  Σn ln φ = Gʳ/RT, Hʳ and V from ln φ's derivatives, Cp − Cv.
- Found and fixed: the liquid walk leapt the spinodal near Tc; its step is
  now kept within half the way back to Vr's lower bound. Step 5 found
  another (there).
- Criterion 1's DWSIM and published comparisons are step 16's.
- Planted mistakes 47: 38 caught, 7 after tests were added (the walk's
  limits, the labels, Cvʳ, ∂V/∂P, the floor, a kᵢⱼ refused unless
  positive), 2 explained:
  each walk's spinodal guard (a walk past a spinodal ends without a root
  by its other limits all the same, so the scan's roots are unchanged; the
  guard ends it early).

### 2. Association — done

`eos/association.v`: D4's Wertheim term, sites and schemes, combining
rules, Michelsen and Hendriks' Q-function, X's solve, and Aᵃˢˢᵒᶜ with its
first and second derivatives in T, V and n. Its density dependence comes
from the model using it (CPA's g, PC-SAFT's hard-sphere contact value),
through an interface, never a closure.

Tests: mpmath's X and A (`tools/gen_m12_association.py`), each scheme and
rule; derivatives against differences; X's solve to its limits (vanishing
density, a fully associated liquid).


**Done** (bundle B, 2026-12-09): `eos/hd.v` (hyper-dual numbers, and
`residual_of`, `residual2_of`, `volume_derivs_of`, which sweep a model's
F on them for every derivative `thermo.Model` asks for) and
`eos/association.v` (D4: sites as donors, acceptors and self-bonding
sites, Huang and Radosz's schemes, CR-1, ECR and cross pairs in T; X by
five substitutions then Newton on Q in X scaled by itself; X's first
derivatives by one LU of Q_XX; Q on hyper-duals for F's second);
`tools/gen_m12_association.py` and its fixture.
- Against mpmath at 50 digits (2B, 3B, 4C, 1A; CR-1, ECR, solvation
  constant and in T; a component absent): X to 6.0e-16, F to 1.2e-14,
  every derivative to 2.6e-14 of its family's size (criterion 2's 1e-12).
  The hyper-duals take no step, so criterion 2's central differences are
  the battery's (step 5), not the bound's.
- A pure 2B or 1A component's closed form, X = 2/(1 + √(1 + 4ρΔ)), from
  ρΔ = 1e-12 to 1e11; 2B's X_A and X_B apart by up to 0.42 ε√(ρΔ) of X,
  equal and opposite (Q's curvature along their difference), which F,
  stationary, doesn't feel.
- The solve on a grid of schemes, mixtures and strengths to ρΔ 1e11 meets
  the mass action law to 1e-9 everywhere.
- Found and fixed: Q_Xθ left out a group whose component is absent, whose
  ln φ needs it; 3B's Newton stalled unscaled (1/X² 1e16 times the rest at
  ρΔ = 1e8), hence X scaled by itself; a strong 2B or 4C fluid's last
  steps never reached 1e-10 (rounding, ε√(ρΔ)), hence the stop once steps
  below 1e-6 stop contracting.
- Planted mistakes 39: 35 caught, 4 explained: `residual2_of`'s F_TV from
  h[k] for h[1] (the matrix is filled symmetric, the same number); the
  mass action check, the fifth-of-the-way step back and the cap at 1
  (guards Newton never needs from substitution's start, which Michelsen
  and Hendriks show converges, kept for a state none of the tests reach).

### 3. CPA — done

`eos/cpa.v`: SRK's physical term (its own copy of the attraction, D10's
reason), D8's association with D4, D9's binary parameters, `volume_function`
with the association strengths fixed at (T, n).

Tests:
- teqp's CPA within 1e-12 (`tools/gen_m12_cpa.py`);
- the papers' pure-compound deviations recomputed;
- the generic battery (step 5 runs it on every model).


**Done** (bundle B, 2026-12-09): `eos/cpa.v` (D8: SRK's term on
hyper-duals plus D4's association on g = 1/(1 − 1.9η), kᵢⱼ in T, CR-1,
ECR and cross pairs; `min_volume` B; no state below 0.15 of the
mole-fraction mean Tc); `tools/gen_m12_cpa.py` and its fixture.
- Against mpmath (water 4C and 3B, methanol, ethanol, acetic acid, MEG,
  hexane inert; mixtures with kᵢⱼ constant and in T, ECR, solvation, an
  absent component): F and every derivative to 8.1e-14.
- Against teqp 0.23.1's CPA (its Ar_nm from F at N = 1): pure fluids to
  1.0e-13 of max(1, |Ar|), mixtures to 5.5e-11. teqp solves a mixture's
  fractions to only 2e-12 to 1.3e-11 of mpmath's, and its F, not
  stationary in X, carries that to first order; mpmath's mixtures, held
  to 1e-12, are teqp's pure fluids exactly. Criterion 3's 1e-12 holds for
  pure fluids alone (for the owner, below).
- The root scan (each pure compound, 0.10 to 1.20 Tc, 1 kPa to 100 MPa, on
  the model without its floor): the solvers miss the stable root only at
  0.10 Tc (methanol, 51 K; it melts at 0.34 Tc), so D6's floor is 0.15
  Tc, and above it every state has a root and the stable one.
- Kontogeorgis et al.'s pure compounds against ChemSep's correlations from
  0.50 to 0.90 Tc, AAD %, Psat and ρ: water 0.84 and 0.81, methanol 0.94
  and 0.73, ethanol 2.41 and 0.73, acetic acid 0.74 and 0.21, MEG 1.12 and
  1.49, n-hexane (Table A2's conventional parameters) 2.87 and 0.50, each
  a number that can't grow. The papers say "typically <1%" and print no
  compound's; ethanol's and hexane's Psat are above it. ThermoML's
  mixtures are step 16's.
- Found and fixed: a state whose fractions can't be solved gave finite
  zeros for F's derivatives (`hd(nan)` carries NaN only in its real part);
  `hd_nan()` is NaN in every part. The scan then counted 1,116 states with
  more than one root, not 1,137: below the floor, methanol at 0.10 Tc
  (exp(ε/T) ≈ 1e25) can't solve its fractions at 180 of the 1,000
  volumes, whose finite P from the zero parts had made 21 false roots.
- Planted mistakes 20, all caught.

### 4. PC-SAFT — done

`eos/pcsaft.v`: D7's hard chain, dispersion and association terms, the
mixing of segments, D9's kᵢⱼ, `min_volume` at close packing, and D6's
`Branches` if step 0 asks for it.

Tests:
- teqp and FeOS within 1e-12 (`tools/gen_m12_pcsaft.py`), on Gross and
  Sadowski's records and a sample of Esper's (associating, at a bound,
  acceptor-only sites);
- the root scan's grid, Esper's 339 included, which sets D6's floor;
- Gross and Sadowski's deviations recomputed against ThermoML, and
  Esper's beside their reported MARD.


**Done** (bundle B, 2026-12-09): `eos/pcsaft.v` (D7: Barker–Henderson
diameters, hard chain, dispersion with Table 1's constants, kᵢⱼ in T on
ε, association on the hard-sphere gᵢⱼ with N_A·10⁻³⁰(σᵢσⱼ)^1.5 for size,
κ and εᴬᴮ/k by CR-1 or a pair's own; sums over mole numbers, never x;
`min_volume` at close packing; no state below 0.35 of the mole-fraction
mean Tc); `tools/gen_m12_pcsaft.py` and its fixture (15 cases, FeOS's
records copied in); `spike/m12/pcsaft_floor.v`.
- Against mpmath on Table 1's constants: F and every derivative to
  6.0e-14 of its family's size.
- Against teqp 0.23.1 (no association): its Ar_nm to 5.2e-15, 7 states.
- Against FeOS 0.11.0: FeOS carries Gross's code's universal constants,
  13 or 14 digits where Table 1 prints 10 (read from its library), and
  they move F by up to 7.2e-9 (∂F/∂V of a liquid). On FeOS's own
  constants mpmath's model is FeOS's to 1.0e-13 at all 23 states, so the
  model is FeOS's, and reflux keeps Table 1's (D7), as teqp does.
  Criterion 4's 1e-12 of FeOS's holds only on FeOS's constants (for the
  owner, below).
- The root scan (13 compounds, Gross and Sadowski's and Esper's, 6,279
  states, 2,181 with more than one root, none rootless): the solvers miss
  the stable root up to 0.25 Tc. The spike over every compound reflux will
  carry (Gross and Sadowski's 90, Esper et al.'s 266 more non-dipolar:
  276,612 states from 0.20 Tc by 0.01, 98,492 with more than one root)
  finds misses up to 0.33 Tc (nitric acid; 0.30–0.31 for six more), none
  rootless from 0.30. D6's floor is 0.35 Tc, a step above the worst.
  It refuses the liquid near the triple point of light compounds
  (propane's is at 0.23 Tc), where neither paper fitted.
- Psat and ρ against ChemSep's correlations from 0.50 to 0.90 Tc, beside
  the paper's AAD (%): methane 0.37 and 0.24 (paper 0.36, 0.67), decane
  8.1 and 0.68 (0.24, 1.18: ChemSep's decane correlation, 37% below
  CoolProp at 0.95 Tr, data-quality.md), CO₂ 2.7 and 2.0 (2.78, 2.73),
  cyclohexane 0.41 and 1.2, butane 0.12 and 0.50, 1-pentanol 0.41 and
  0.32, water 1.2 and 5.9 (1.88, 6.83), methanol 2.0 and 0.35, ethanol 1.7
  and 0.48, acetic acid 2.5 and 0.67, Esper's 2-ethoxyethanol 3.6 and 0.58
  (1.44, 0.22), 2-butoxyethanol 1.8 and 0.50, octanal 7.1 and 1.8 (6.78,
  0.41). ThermoML's are step 16's.
- Planted mistakes 34: 33 caught, 1 after a test was added (the floor on
  a mixture's mole-fraction mean Tc, tested only on pure fluids), 1
  explained: F's association part failing after its fractions were solved
  (Q_XX singular), which can't happen once the mass action law holds,
  Q_XX then negative definite (Michelsen and Hendriks); the guard stays.

### 5. Behind the flash — done: D5 amended, criteria 3 and 4 amended, all approved

Every model of steps 1 to 4 through every flash, each answer checked from
scratch (fugacities, balances, stability by a TPD from scratch), and the
generic battery (criterion 6).

A flash sweep for each model, in `eos`'s tests or a tool over it, with its
outcomes recorded. Bundle B's write-ups and its affected check.


**Done** (bundle B, 2026-12-09): `eos/flash_test.v`. Nine fluids: LKP
(methane–propane–n-decane, n-pentane), CPA (water–n-hexane,
water–methanol with kᵢⱼ −0.09, water), PC-SAFT (methane–n-decane,
methanol–cyclohexane and water–1-pentanol with Gross and Sadowski's kᵢⱼ,
n-decane), each over a grid of T and P. At each state a PT flash, then
PH and PS back to its T, TV and UV where the model has F(T, V), the
vapour-fraction flashes from a split, and a pure fluid's saturation. Every
answer is checked from scratch: each phase on a root whose G is the least
to 1e-10 RT, the fugacities to 1e-10, the balance to 1e-12, and a TPD
scan of compositions (no trial below −1e-9). Every phase of a PT answer
runs criterion 6's battery: dn symmetric, Gibbs–Duhem, Σn ln φ = Gʳ/RT,
Σn ∂ln φ/∂T = −Hʳ/RT², Σn ∂ln φ/∂P = Vʳ/RT, ∂ln φ against central
differences, Cp − Cv by its identity, F's second derivatives against
differences.
- Two modes. By default a sample: each grid's ends and middle, UV at the
  middle state alone, the TPD scan 1/100 (3,320 asserts, 4.3 minutes
  under tcc). `REFLUX_EOS_SWEEP=1` runs every state, UV everywhere and
  the scan 1/400: the sweep (criterion 6), 200 PT states, 10,814 asserts,
  6.3 minutes under `-cc gcc -cflags -O2`. Each mode's outcomes
  ([answered, refused, elsewhere] per fluid and flash) are numbers that
  can't grow, in the test. UV costs the time: on an associating mixture
  its search reaches two liquids, where each TV flash fails slowly
  (seconds a state under gcc), so the sample runs it once a fluid.
- The battery, worst over the sweep: ∂ln φ against differences 4.4e-8,
  Cp − Cv 1.1e-15, F's derivatives against differences 2.4e-8, each the
  differences' own error (h = 1e-5 relative).
- The sweep: 81 states of two phases, 3 of three, 116 of one. Every
  refusal is one of four, printed with its reason:
  - a trial phase below its own composition's floor: PH's and PS's
    searches reach a T where the feed has a state and a decane-rich trial
    phase hasn't (LKP's Tr 0.3 of T_c,m, 10 refusals; PC-SAFT's 0.35 of
    the mean Tc, 12), and the flash refuses rather than take that phase as
    absent: `flash`'s, for bundle E;
  - three liquids at 200 K and 5 MPa (LKP, 2), which D9 doesn't name;
  - UV's search reaching a T where the state is two liquids, whose TV
    flash stops off its V (50: CPA water–n-hexane 23, PC-SAFT
    methanol–cyclohexane 15 and water–1-pentanol 12): M4's UV, carried,
    for bundle E;
  - one TV flash inside UV 1.3e-10 off V against its 1e-10 (CPA
    water–methanol at 300 K): the fractions, solved to ε√(ρΔ), leave P
    that much noise.
  And n-pentane's saturation at 250 K under tcc only (Newton stops at
  |F| = 2e-12 with a line search that can't reduce it; gcc answers). One
  PVF answer is at the other T a vapour fraction has near the critical
  locus (PC-SAFT methane–n-decane).
- Found and fixed: LKP's vapour of methane–propane–n-decane at 400 K, 5
  bar, 85% decane (a stability trial) took the simple fluid's vapour root
  and the reference fluid's liquid root (it has no vapour there), which
  ω_m/ω_r = 1.23 extrapolated to Z = −0.03, and the stable phase chose the
  negative volume. Now both fluids take one branch (`fluid_roots`), and a
  Z that isn't positive is refused: D5 amended (the table). A scan of Tr
  0.30 to 3.3 and Pr 0.01 to 100 finds no state without a branch holding
  both, so where there's none LKP refuses, and a liquid and a vapour asked
  for fail together (the fallbacks between them deleted). No fixture value
  moved (`gen_m12_lkp.py` takes the same rule, its output unchanged).
- Found: the check of "a phase on its root of lower G" failed at a pure
  fluid's saturation, where the two roots' G are equal: the check now
  takes a root whose G is the least to 1e-10 RT.
- Found: `v -prod test` compiles every `assert` out ("0 asserts"), so the
  sweep's first gcc run passed having checked nothing; CLAUDE.md's
  longer-fuzz command had it too (now `-cflags -O2`; v-for-go).
- Planted mistakes 10, on `fluid_roots`, the Z refusal, the labels and the
  stable phase: 5 caught, 1 after a test was added (ω = 3's negative Z), 3
  whose code went (the fallbacks between a refused liquid and vapour), 1
  explained (the own-root path, which the scan shows no state reaches).
  The battery's checks are the test's own; the models under them are
  steps 1 to 4's, mutated there.
- `tools/affected.vsh` (since `main`): fmt, vet, the two scripts checked,
  and six test files, `affected` and `eos`'s five, run under tcc. It
  found two of the bundle's own: CPA's scan count (step 3, above) and
  `affected_test.v`'s new-module case, which read the real tree before
  `eos/` existed and now leaves `eos/` and the spikes out of it. Then all
  six passed.

**For the owner** (bundle B), all approved on 2026-12-09, with the
floor at 0.35 Tc:
- D5 as amended in step 5 (the table): both of LKP's fluids on one branch.
- Criterion 3 as amended in step 3: teqp's CPA mixtures within 1e-10, its
  pure fluids within 1e-12.
- Criterion 4 as amended in step 4: FeOS's within 1e-12 on its own
  universal constants, reflux's Table 1 within 1e-8 of FeOS.
- D6's PC-SAFT floor is 0.35 Tc (step 4): it refuses the liquid of light
  compounds near their triple points (propane's at 0.23 Tc).
- CPA's ethanol and n-hexane Psat against ChemSep, 2.4% and 2.9% AAD,
  above the papers' "typically <1%" (step 3).
- ChemSep's n-decane vapour pressure is low at high Tr (PC-SAFT's 8.1%
  against it, the paper's 0.24%): data-quality.md has it already.
- For bundle E, in `flash`: a trial phase with no state taken as absent,
  not a refusal; UV's search past two liquids (M4's carried UV).

### 6. HV, MHV1, MHV2 and Wong–Sandler — done: criterion 5 amended, approved

`mixing/ge_cubic.v`: D10's `GeCubic` and its rules, each with a and b's
composition derivatives to second order and T's to second, from
`activity.eval`'s ln γ, its jets and its composition derivatives.

Tests:
- mpmath implementations of each paper (`tools/gen_m12_mixing.py`);
- each rule's limit (criterion 5);
- the generic battery;
- every flash on NRTL- and UNIFAC-based rules, checked from scratch.

**Done** (bundle C, 2026-12-09): the new `mixing` module, `ge_cubic.v`
(`GeCubic`, `Rule`, `ge_cubic`, B and Q with their T and n derivatives to
second order), `residual.v` (F and its derivatives from them, the cubic's
g and f terms copied from `thermo/cubic.v`, which keeps them private: D2)
and `error.v` (`MixingError`). design.md's "EoS/Gᴱ mixing rules" has every
formula.
- mpmath (`tools/gen_m12_mixing.py`, `testdata/m12_mixing.json`): each
  paper's rule written as printed, Ωa and Ωb solved, Soave's or
  Mathias–Copeman α, NRTL and UNIFAC on PSRK's table; ten cases, 21
  states, an absent component in two, F and every derivative by mpmath's
  differentiation at 40 digits. reflux within 1e-12 of each family: HV
  4.2e-14, MHV1 4.2e-14, MHV2 4.2e-14, Wong–Sandler 3.1e-14, PSRK 3.7e-15.
  `residual` and `volume_function` give `residual2`'s first derivatives to
  1e-15.
- The limits (criterion 5, as amended):
  - HV: the equation of state's gᴱ by Gʳ (stationary in V at the root, so
    a root's error moves it only to second order: ln φ near B at 1e13 Pa
    moved by 1e-6), at 1e12, 2e12 and 4e12 Pa, two Richardson steps in
    1/P: within 1e-9 of gᴱ, measured 3.8e-10 over 18 states (P·Δ steady
    to 1.2e-3).
  - MHV1 and MHV2: the identity gᴱ_EOS(1e-6 Pa) + Σxᵢ ln(b/bᵢ) =
    q(α) − Σxᵢq(αᵢ) within 1e-9, measured 9.9e-15, q from P = 0's smaller
    root u. The approximation's error over acetone–water at 300 to 373 K
    (α 9 to 17), numbers that can't grow: MHV1 0.0542, MHV2 0.0224 of RT
    at worst. MHV2 is not better at every state: at 373 K and x 0.9 MHV1's
    errors cancel to 5.5e-4 against MHV2's 1.9e-3.
  - Wong–Sandler: B₂ = −V²F_V/n² as V → ∞ (Richardson at 100 and 200 m³)
    is ΣΣxᵢxⱼ(b − a/RT)ᵢⱼ by the combining rule, within 1e-12 of the pure
    terms, measured 3.3e-13 (the next virial term, b²/V²).
  - Each rule's pure limit: F and its derivatives at n = eᵢ the cubic's,
    measured 7.4e-15; F homogeneous of degree 1, at λ = 2 to the bit;
    Λ for SRK, PR and van der Waals, and each published q.
- Refused, each with its reason: an activity model of another size, a
  cubic's kᵢⱼ, PSRK on another cubic, MHV2 on another cubic without both
  q's, a q on a rule without one, q's of the wrong sign or not finite, a
  Wong–Sandler kᵢⱼ on the same component, a third or twice; at a state, a
  temperature that isn't positive and finite, a kᵢⱼ not finite at T, α
  with no root (NaN through F, and the solvers refuse), a B that isn't
  positive (Wong–Sandler with a strong Gᴱ, D < 0 < E).
- **Wong–Sandler waits for bundle E.** Its B depends on T, and
  `thermo.Model.min_volume(n)` has no T, so the volume solvers would walk
  from a covolume that isn't its own. Until bundle E gives the contract a
  covolume at T (D3: "if a model can't fit, the contract changes in bundle
  E, flagged to the owner"), Wong–Sandler says it has no state
  (`thermo.Branches`), the solvers refuse it, and it's tested at given
  volumes: against mpmath, its virial limit, homogeneity. Its flashes and
  battery come in bundle E.
- The flashes (`mixing/flash_test.v`, eos's step-5 harness on the rules):
  HV on PR ethanol–water and MHV1 on SRK acetone–water with ChemSep's NRTL
  bank; MHV2 on SRK acetone–n-hexane with UNIFAC; PSRK methanol–water and
  methane–CO₂–n-hexane (step 7). Each at 14 states (7 T by 2 P): a PT
  flash, PH and PS back to its T, TV and UV, the vapour-fraction flashes
  from a split; every answer checked from scratch (root of least G,
  fugacities to 1e-10, balance to 1e-12, a TPD scan), every PT phase
  through the battery. Sample (ends and middle, UV at the middle state):
  30 states, 1,688 asserts, 8 s under tcc; the sweep (every state, UV
  everywhere, the scan 1/400): 70 states, 4,257 asserts, 17 s under
  `-cc gcc -cflags -O2`. Battery worst: ∂ln φ against differences 8.6e-9,
  Cp − Cv 6.2e-16, F's derivatives 9.0e-9. The sweep: 52 states of one
  phase, 18 of two; no answer elsewhere. Every refusal (16, all UV's) is
  in the TV flash UV's search runs:
  - a compressed liquid at 300 K, where the TV flash one ulp below the
    state's T stops at the bubble pressure 1.5e-10 to 1.4e-9 off V (the
    TV flash at the state itself answers): M4's carried UV (cold liquids
    in its TV flash), 13;
  - the search reaching 200 K, two liquids for acetone–n-hexane (8% off,
    2) and past methanol–water's range (3.3e-8, 1): bundle B's "UV past
    two liquids".
  Both are `flash`'s, for bundle E.
  - CI's first run on it (48397552773) failed: the first kind's state in
    the sample answers or refuses by the compiler's rounding (Ubuntu's
    gcc and tcc refused HV's and MHV1's, Windows' gcc MHV1's and MHV2's,
    Windows' tcc none; here MHV2's alone). The sample now holds that
    state either way, and the sweep's HV and MHV1 take one refusal more
    than measured here.

### 7. PSRK — done: criterion 5 amended, approved

PSRK by D11, with PSRK's UNIFAC table as a fixture read by the test
(`testdata/m12_psrk_table.json`), a `Table` with `Variant.original`'s
combinatorial term.

Tests: thermo's `PSRK` within 1e-10; the table against Holderbaum and
Gmehling's Table 4 and Horstmann et al.'s Table 2, each difference one of
step 0's ("The papers"). The papers' examples are figures, not numbers. Bundle C's write-ups and its affected
check.

**Done** (bundle C, 2026-12-09): PSRK is `Rule.psrk`, MHV1 on SRK with
q₁ = A₁ = −0.64663 (`psrk_a1`), refused on another cubic; the test's
fluids take Mathias–Copeman α and UNIFAC on the fixture's table.
- `tools/gen_m12_psrk.py`, `testdata/m12_psrk_table.json`: thermo 0.6.1's
  PSRK table with the papers' digits put back (12 corrections: five of
  Holderbaum and Gmehling's b rounded to four decimals by thermo and
  CO₂–H₂'s a in float32; three of Horstmann et al.'s in float32 and three
  rounded), seven of thermo's kept where the 1991 paper prints others (six
  later revisions, H₂S–CH₄, N₂–CH₂ and H₂–CH₂ both ways, and CO–CH₄'s a,
  71.623 printed against thermo's and Clapeyron's 1.6233, unsettled); the
  papers' tables as typed; Holderbaum and Gmehling's Table 1
  Mathias–Copeman constants (SRK's); thermo's PSRK and UNIFAC at six
  states.
- The table against the papers (`ge_cubic_test.v`): Table 3's six gases'
  R and Q (CH₄'s r 1.1292 in the table, 1.129 printed), Table 4's 40
  directions (each difference one of the seven kept), Horstmann et al.'s
  eight subgroups and 75 pairs, every value.
- Against thermo's `PSRK`: ln γ and its T-derivatives 1.9e-14; a·α, its
  two T-derivatives and b 2.6e-15, the volume roots 4.4e-16, on thermo's
  A₁. Thermo's A₁ is ln(1.1/2.1) = −0.6466271649…, Holderbaum and
  Gmehling's u = 1.1 unrounded, where the paper prints −0.64663 (D11's,
  kept); on the printed one a·α differs from thermo's by up to 5.6e-7 of
  itself: criterion 5 amended, approved on 2026-12-09. The paper's own b is
  0.08664·RTc/Pc, its Ωb rounded; reflux and thermo take SRK's exact Ωa
  and Ωb.
- PSRK against mpmath (step 6's fixture, two cases): 3.7e-15. Its flashes:
  step 6's list.
- Found: `gen_m12_psrk.py` had numbered Table 3's gases by hand (the paper
  prints no numbers) and four were wrong (N₂ as 121, SO₂'s subgroup; H₂S,
  H₂, CO likewise), so the fixtures' nitrogen was SO₂. Now the table's
  (N₂ 115, H₂S 114, H₂ 113, CO 112), and the generator asserts each
  name; both fixtures regenerated.
- Both generators reproduce their output byte for byte.
- `tools/affected.vsh` (since `main`): fmt, vet, the two scripts checked,
  and eight test files (`affected`, `eos`'s five, `mixing`'s two) under
  tcc. It found `ge_cubic.v` unformatted (one `if` on a line); then all
  passed.

**Planted mistakes** (steps 6 and 7): 82, on `ge_cubic.v` (the
constants, the refusals, αᵢ's T-derivatives, h's root and its
derivatives, R's, φ's, α's, W's and Q's, Wong–Sandler's D, E, B and kᵢⱼ)
and `residual.v` (g's and f's terms, each row of F's derivatives, the
volume function): 77 caught by `ge_cubic_test.v`, 4 after tests were
added or tightened (q's of −∞; h's refusal before a NaN's, the test's
square-root argument now between −1 and 0; the temperature's refusal as
the rule's own, not the activity model's; van der Waals' f, through the
pure limit), 1 whose code went (the L term's guard at nᵢ = 0, where
0·ln(b/bᵢ) is 0 anyway). Before the run, the tests gained homogeneity at
λ = 2 (every fixture state had Σn = 1), Λ and the published q's, the
covolume, and the refusals at a state.

**For the owner** (bundle C):
- Criterion 5 as amended in steps 6 and 7, approved on 2026-12-09: HV's limit to its
  extrapolation (1e-9 of gᴱ); MHV1's and MHV2's by their exact identity,
  their approximation's error recorded (the papers give it as figures);
  PSRK against thermo on thermo's unrounded A₁, the printed one's 5.6e-7
  recorded.
- Wong–Sandler needs a covolume at T in `thermo.Model` (D3's provision):
  bundle E's change, proposed as an optional interface, a model's
  `min_volume_at(t, n)`, which the volume solvers ask for first; until
  then Wong–Sandler has no state for them.
- MHV2 is not better than MHV1 at every state (at 373 K, x 0.9 acetone in
  water MHV1's errors cancel): its worst is better.
- For bundle E, in `flash` (with bundle B's): UV's TV flash on a
  compressed liquid one ulp from the state's T (M4's carried UV).

### 8. Continuation — done

`numeric/continuation/`: D12's pseudo-arclength. Its system is an
interface (`numeric`'s rule: no closures).

Tests:
- curves with closed forms: a circle, a fold, a cusp;
- turning points passed;
- the step control's counts recorded as numbers that can't grow.

**Done** (bundle D, 2026-12-10): `numeric/continuation/continuation.v`, a
submodule (`numeric.continuation`), D12 as design.md's "Continuation"
writes it. A `Curve` gives F and its n × (n + 1) Jacobian and may stop a
trace (`accept`); `trace` follows it from a point either way, `correct`
puts a point on it with one variable held, `hermite` interpolates between
two points, `locate` finds an `Event`'s sign change (the Illinois method,
each trial corrected onto the curve). Every failure is a
`ContinuationError`; a trace that can't go on returns its points and why.
- Tests (`continuation_test.v`, 14): a circle all the way round (closed,
  every point on it to 1e-15), the Hermite polynomial on it, its top and
  bottom located to 1e-15 and a value on it, a fold and a cusp in a
  projection passed, a trace backwards, a domain's edge ending a trace
  unaccepted, the step control (no step turning 60° on a small circle
  with the predictor's bound loosened, a first step far from its
  prediction refused), Newton's count and its rounding, the refusals of
  every parameter.
- Counts held as numbers that can't grow: the circle 32 steps, 0 refused,
  63 Newton iterations; the fold 33, 2, 57; the cusp 23, 1, 37; the
  domain's edge 42 refusals; locating the circle's extrema and values 560
  evaluations.

### 9. Critical points — done: D13 and criterion 7 amended, approved

`envelope/critical.v`: D13's two routes; a pure model's own critical point;
every critical point of a composition.

Tests:
- each point's conditions checked from scratch;
- PR's and PC-SAFT's binaries against teqp and ThermoC
  (`tools/gen_m12_critical.py`);
- PR's pure critical point is the component's Tc and Pc, by its
  construction.

**Done** (bundle D, 2026-12-10): `envelope/critical.v` (`critical_points`,
`Critical`), `eigen.v` (Jacobi), `error.v` (`EnvelopeError`); D13 amended
(above). The `PhaseModel` route is the envelope's (step 10).
- `tools/gen_m12_critical.py`, `testdata/m12_critical.json`: teqp 0.23.1's
  pure critical points and binary critical curves on PR (methane, CO₂,
  n-decane; ω under 0.491, so teqp's `canonical_PR` takes PR76's κ, as
  reflux's does) and PC-SAFT (Gross and Sadowski's constants), every
  twentieth point. It reproduces its output byte for byte.
- Tests (`critical_test.v`, 5): each pure fluid's one point, PR's its Tc
  and Pc to 1e-10 (1.7e-13 in T, 1.1e-12 in P, 2.1e-12 in V);
  teqp's curves to 1e-8 (7.4e-13 in T, 1.8e-12 in P, 2.2e-12 in V), each
  point's conditions from scratch (the scaled Hessian's determinant, the
  second and third differences of A/RT along its null vector, against the
  ideal gas's); Heidemann and Khalil's methane–H₂S on SRK, one point at
  their two compositions and two at half; a ternary whose eigenvalues
  cross, where C jumps through zero with no critical point, each point
  returned critical from scratch; the refusals.
- Found: on ternaries C changes sign where λ₁'s and λ₂'s eigenvectors
  swap, so a point is kept only where |C| is within 1e-8 of its scale
  (methane–n-decane–CO₂ gave two false points in four compositions
  without it).
- ThermoC (step 0's `crit2`) prints four or five figures and its PC-SAFT
  parameters can't be read back exactly: recorded at step 16, not held to
  1e-8 (criterion 7 amended).

### 10. Envelopes — done: D13 and criterion 8 amended, approved

`envelope/envelope.v`: D14's method; quality lines; the cricondenbar and
cricondentherm; points marked metastable; a pure fluid's saturation line
to its model's critical point, which `thermo.saturation_pressure`'s
callers can then use near Tc (step 12 wires it).

Tests:
- every point checked from scratch;
- envelope and critical point agree;
- DWSIM's envelope by state (`tools/gen_m12_dwsim.py envelope`);
- Psat at Tc(1 − 1e-6) for M10a's n-butane.

**Done** (bundle D, 2026-12-10): `envelope/envelope.v` (`envelope`,
`Envelope`, `EnvelopePoint`, `Crossing`) and `saturation.v`
(`saturation_pressure`, `saturation_line`), design.md's "Envelopes" and
"Saturation lines"; D13 and criterion 8 amended (above).
- Tests (`envelope_test.v`, 9), each point from scratch (the fugacity gap,
  Σ = 1 to 1e-12, the feed as a phase or by the lever rule, a stability
  test of the feed: a metastable point's finds tm below −1e-8, a stable
  one's doesn't):
  - methane–ethane on PR: the cricondenbar and cricondentherm where the
    curve's slope, from scratch by central differences, is zero, its
    offset over the curvature 9.7e-11 and 1.9e-11 in ln T and ln P (held
    to 1e-9); the crossing 1.2e-9 from Heidemann and Khalil's (held to
    5e-9); 56 points;
  - quality lines β 0, 0.25, 0.5, 0.75 meeting at Heidemann and Khalil's
    point within 1e-8;
  - a seven-component natural gas, its crossing within 5e-8 (2.5e-8); 184
    points;
  - CO₂–n-hexadecane at 0.9: 19 points metastable, none with the
    stability test off;
  - LKP's envelope, its crossing 1.5% from PR's (held to 2%);
  - PC-SAFT's methane–CO₂ through its crossing, 2.1e-9 from Heidemann and
    Khalil's;
  - a saturation line to its critical point, each point's e₁ and e₂ to
    their floor; Psat against `thermo.saturation_pressure` to 1e-9 at 0.3
    to 0.99 Tc, answers at Tc(1 − 1e-6) and Tc(1 − 1e-8) where thermo's
    fails (M10a's carried item), 1.9e-158 Pa at 10 K, 2 K refused (below
    the smallest double), above Tc and a mixture refused;
  - the refusals.
- The worst fugacity gap on any point 1.1e-11, the corrector's tolerance.
- Found: the crossing's accuracy is the envelope's conditioning, not the
  polynomial's (D13 amended); the saturation line stepped past the
  critical point onto its mirror (now located by the gap); Psat's √-law
  start from 0.95 Tc missed, from 0.85 Tc converges to Tc(1 − 1e-8).
- DWSIM's envelope (`tools/gen_m12_dwsim.py envelope`) moves to step 16
  with the measured ones (criterion 8 amended).

### 11. Binary diagrams — done: criterion 9 amended, approved

`envelope/binary.v`: D15's traces and their azeotropes.

Tests:
- methanol–water, ethanol–water's azeotrope, acetone–chloroform's maximum
  boiling one, on NRTL and on PSRK;
- each azeotrope against M6's `azeotrope_t`;
- a trace that stops at a split (water–1-butanol) says so.

Bundle D's write-ups and its affected check.

**Done** (bundle D, 2026-12-10): `envelope/binary.v` (`pxy`, `txy`,
`BinaryDiagram`, `Branch`, `BinaryPoint`, `BinaryAzeotrope`), design.md's
"Binary diagrams"; criterion 9 amended (above). A point holds both
components' fractions, since 1 − x₁ loses digits near x₁ = 1.
- Tests (`binary_test.v`, 5): methanol–water (no azeotrope),
  ethanol–water (minimum boiling) and acetone–chloroform (maximum boiling)
  on NRTL and PSRK, T–x–y at 1 atm and P–x–y at 340 K; each point's gap
  (worst 1.2e-11); each azeotrope from scratch (x = y, the trace's
  extremum, y − x changing sign across it) and against `azeotrope_t` or
  `azeotrope_p` from x 0.5, 2e-14 in x; water–1-butanol's T–x–y in two
  branches ending at splits, x 0.5881 and 0.9821 at 366.19179828 K (the
  ends' T 2.1e-10 apart, the two liquids' fugacities 2.5e-8); PR's
  methane–ethane P–x–y at 250 K ending at a critical point, with
  Heidemann and Khalil's Tc either side of 250 K; the refusals.
- The azeotropes: NRTL ethanol–water x 0.86808 at 351.5307 K (P–x–y at
  340 K: 0.87253, 63,302 Pa), acetone–chloroform 0.34631 at 337.465 K;
  PSRK ethanol–water 0.91994 at 351.630 K, acetone–chloroform 0.33680 at
  337.752 K. PSRK's ethanol and chloroform have no Mathias–Copeman
  constants in Holderbaum and Gmehling's Table 1, so take Soave's α (D11).
- Found: a start an ulp past an end gave a negative x (clamped); a failed
  location at a critical point was skipped silently (now the trace ends
  there, `.critical`); a second branch from a component above its Tc at P
  was refused (now a note).
- ThermoML's azeotropes move to step 16 (criterion 9 amended).
- Bundle C's CI (run 48397552773) failed on `mixing/flash_test.v`'s UV
  sample state, a compressed liquid at 300 K whose TV flash one ulp below
  T meets 1e-10 or not by the compiler's rounding (bundle C's "For bundle
  E"): held refused-or-answered in the sample, and the sweep's HV and
  MHV1 limits one refusal more.
- `tools/affected.vsh` (since `main`): fmt, vet, both scripts checked,
  and 13 test files (`affected`, `continuation`, `envelope`'s four,
  `eos`'s five, `mixing`'s two) under tcc: 12 passed; `affected_test.v`'s
  new-module test, which reads the tree, found `envelope`'s tests reaching
  `eos` (rightly), so it now leaves `envelope/` out as it does `eos/`, and
  passes.

**Planted mistakes** (steps 8 to 11): 128, on `continuation.v` (the
orientation, the step's refusals and growth, the predictor, Newton's
count, stall and tolerance, the tangent's variable, the Illinois method,
the refusals), `critical.v` (the scans, the trace's bounds, the skip of
traced branches, C's terms, its difference and its filter, the stable
mark), `eigen.v`, `envelope.v` (the roots' swap, the crossing's δ and
polynomial, the extrema, the metastable mark, the ends, the refusals),
`saturation.v` (both equations and their Jacobian, the starts, the Gap
event, the refusals) and `binary.v` (the equations, the Jacobian, the
start, the azeotrope's location and finish, the split's bisection, the
ends): 98 caught by the tests as written (one, the Jacobian's x₁
column, once its pattern was put right), 14 after tests were added (a
step's halving, the 60° bend and the predictor's bound on loosened
circles, Newton's count and stall, the Illinois method's cost on a steep
event, every parameter's refusal; a ternary whose eigenvalues cross,
which also holds the scans' upper bound; Jacobi's angle, sweeps and sign
on matrices with known eigenvalues; the envelope's refusals by their
reasons), 1 whose code went (the step's upper clamp, which Newton's
factor of at most 2 already keeps), 15 explained:
- the scans overlap by design (`critical.v`): four isotherms, each traced
  both ways, so a start's T 10% higher, one direction, a downward stop at
  0.999 of its start, or a skip of starts 100 times as wide finds the same
  points in every test (5);
- the chord's bound (`continuation.v`) backs up the predictor's and the
  bend's, and no test curve has a step that only it refuses;
- the Illinois method on one side only costs 470 evaluations against 560
  on the test's events (plain regula falsi on the other side 611,
  bisection 838): kept for the stall it prevents, the cost held as a
  number that can't grow;
- the stable mark's tolerance: `flash.stability` calls a feed unstable
  only below tm = −1e-10, and no test's critical point has a trial
  between −1e-9 and −1e-10, the band where the critical phase found again
  keeps it stable;
- the cricondenbar search taking a minimum too: the largest is kept, so a
  minimum wins only on a line with no maximum above it, none in the tests;
- Psat's start from zero 10% off in ln Vⱽ: Newton converges from it; its
  volumes-apart guard, never reached (Psat answers to within 1e-14 of PR's
  own Tc, the volumes 1.4e-7 apart in ln); its P > 0 guard, unreachable
  below the e⁷⁰⁰ refusal (3);
- the binary trace's domain, its end within 1e-2 (the end is corrected to
  x₁ = 1 either way) and its clamp of x₁ within 1e-14 past an end
  (the start holds x₁ at 0 exactly): guards no test's trace reaches (3).

**For the owner** (bundle D):
- D13 amended in steps 9 and 10, and criteria 7, 8 and 9 amended in steps
  9, 10 and 11, approved on 2026-12-10 (each in its table or list, its step giving
  why): the spinodal traced from scans, not Newton from a pseudo-critical
  start; a `PhaseModel`'s critical point by interpolation, Newton there
  being singular; ThermoC's points, DWSIM's envelope and measured
  envelopes, and ThermoML's azeotropes recorded in step 16, with the data.
- LKP's critical point is its envelope's, 1.5% from PR's for
  methane–ethane: two models, not an error.
- On PR, water–hydrocarbon envelopes run to P above 1e9 Pa with no
  cricondenbar: the line turns up a liquid–liquid boundary, as a type III
  system's does, which M12 doesn't trace as three phases;
  methane–H₂S at half has a third critical point at 210 K and 9,300 bar
  that the scans may not reach.
- For bundle E: `thermo.saturation_pressure`'s callers can take
  `envelope.saturation_pressure` near Tc (step 12 wires it).

### 12. Data and components — done: D3 amended, approved on 2026-12-15

Bundle E begins:
- `data/parameters/`: PC-SAFT (Gross and Sadowski's, then Esper et
  al.'s, D7 as amended), CPA, LKP's kᵢⱼ and PSRK's table, each value's
  source in the file. Esper's records keep the CSV's fitted T ranges and
  deviations as provenance, and the JSON's site labels. Read by `components`, with a check that each
  file's numbers are the fixtures' of steps 1 to 7.
- `Database.lkp`, `.cpa`, `.pcsaft`, `.ge_cubic` and `.psrk`.
- `activity.Variant.psrk`.
- data-quality.md's sections: coverage, and each source against its
  second copy, every difference settled.

**Done** (bundle E, 2026-12-10): `tools/gen_m12_parameters.py` writes
`data/parameters/` (`pcsaft.toml`, `cpa.toml`, `lkp.toml`, `psrk.toml`,
`NOTICE.md` with the inputs' SHA-256s, and the licences of FeOS, thermo
and Clapeyron in `licenses/`), the same bytes from the same inputs (run
twice, `cmp`). `components/eos.v` reads them (`read_pcsaft`, `read_cpa`,
`read_lkp`, `read_psrk`, every value with its unit or its source, every
key known) and builds the fluids: `Database.lkp`, `.cpa`, `.pcsaft`
(`EosOptions`: the caller's pairs as `EosPair`, CPA's rule), `.ge_cubic`
(`GeCubicOptions`: the liquid, its pairs, `missing`, α, Wong–Sandler's
kᵢⱼ) and `.psrk`, each an `EosSetup` with each compound's parameters as
text and their source, each pair's, and the notes.
`activity.Variant.psrk` is UNIFAC's original equations on PSRK's table,
which `Database.unifac(.psrk, …)` reads from `psrk.toml`, mapping each
compound's ChemSep UNIFAC groups to PSRK's (or its molecule group: CO₂,
H₂, N₂ and the rest). `components/quality/parameters.v` adds data-quality.md's
coverage and second-copy sections.
- Coverage: PC-SAFT 356 compounds (90 Gross and Sadowski's, 266 Esper et
  al.'s; 36 of these on a fit's bound, noted), 143 refused with a dipole,
  9 pairs; CPA 35 (18 associating, 17 inert), 5 pairs; LKP 142 pairs;
  PSRK 580 compounds (29 by a molecule group; step 0 read 569, before the
  main groups' pairs were checked), 31 refused for a UNIFAC group PSRK
  lacks, 477 of the 580 with Mathias–Copeman constants (the component
  files' are SRK's, as PSRK's are, 514 in all). Against the second copies:
  PC-SAFT's 6 and PSRK's 40 differences with Clapeyron, each settled.
- D3 amended (above): Wong–Sandler's B depends on T, so `thermo` asks an
  optional `CovolumeAt` first (`thermo.min_volume_at`) in the volume
  solvers, the phase label, PIP and the TV flash; a covolume that isn't
  positive and finite is no state. `GeCubic` implements it, and
  Wong–Sandler, refused by the solvers in step 6, now has states:
  `mixing/flash_test.v` gains acetone–water on PR with WS and NRTL (kᵢⱼ
  0.25), every flash answered in the sample but the known UV state; in the
  sweep UV 9 answered and 5 refused, held as limits. Every other model's
  paths are as before (a cubic's covolume is `min_volume`'s).
- Tests (`components/eos_test.v`, 23): each file against steps 1 to 7's
  fixtures (CPA's values to 2.2e-16 relative, by their units; PC-SAFT's 26
  compounds; LKP's 36 constant kᵢⱼ; PSRK's table equal to the fixture's);
  the fluids against mpmath and teqp's fixtures (CPA's F to 1e-12 of its
  scale, PC-SAFT's 1.2e-14, LKP's pairs by name bitwise equal to step 1's,
  PSRK's ln γ to 1e-10 of thermo's); a natural gas on LKP through the PT
  flash; and each refusal on a file written for it. `ge_cubic_test.v`'s
  Wong–Sandler roots above B(T) with P back to 1e-10, and labels by B(T);
  `thermo/cubic_test.v`'s covolume that isn't finite.
- The files read in 5 ms (CPA) to 152 ms (PSRK) under tcc.
- Found: V's TOML reader refuses an inner array that starts on a new line
  if it holds a decimal (docs/v-for-go.md), so `psrk.toml`'s interactions
  are tables. Bundle D's "step 12 wires it" moves to step 14:
  `thermo.saturation_pressure`'s one caller that a user reaches near Tc is
  `capi`'s `reflux_psat`.
- The touched modules' tests (`thermo`, `flash`, `mixing`, `components`'
  eos and activity tests), 31 files under tcc: all passed.

**Planted mistakes** (step 12): 50, on `components/eos.v` (each reader's
units, defaults, refusals and keys; an inert compound's a₀, b, c₁ and
Tcm; ε over R; the sites; PSRK's groups, molecule groups, interactions and
α; the pairs' lookup, overrides and rules; each builder's choices),
`components/activity.v` (PSRK's table and the ChemSep loader's refusal),
`thermo/model.v` and `phase.v` (the covolume at T in the solvers and the
label), `mixing/ge_cubic.v` (Wong–Sandler's B) and `flash/tv.v`: 25
caught by the tests as written, 21 after tests were added (each reader's
refusals on a file written for it; a pair either way round; two UNIFAC
groups adding up; PC-SAFT's refusal message; a cross association of ε or
β alone; PSRK's Soave α and all three Mathias–Copeman constants; UNIFAC's
pairs refused; a Wong–Sandler label by B(T)), 4 explained:
- CPA's associating α on Tc times 1.0, the same number;
- a refusal of an empty PSRK table added to `Database.unifac`: no file
  has one, and the reader refuses a subgroup without its main group;
- the covolume's finiteness in `fix`: a covolume of +∞ finds no root on
  either branch anyway (the liquid's walk and the vapour's density start
  both come to NaN, refused), so `thermo/cubic_test.v`'s model passes with
  it gone; kept, so that the refusal is the covolume's, not NaN's;
- the TV split's start by the covolume at T: it chooses only whether the
  vapour's first volume is V less the liquid's, and the flash then
  converges and verifies the same answer from either.

### 13. Files, reports, the command line — done

D16's format 8 and report format 8, with every refusal at its line, as
before:
- new goldens: a natural gas on LKP, water–methanol–hexane on CPA, an
  NRTL–MHV2 flowsheet and a PSRK one;
- the old goldens' version alone moves;
- `reflux envelope`.

**Done** (bundle E, 2026-12-10 to 12-12):
- File format 8 (`flowsheet/eos_model.v`): `equation = "LKP"`, `"CPA"`,
  `"PC-SAFT"` or `"PSRK"`, with CPA's `rule` (`"CR-1"` or `"ECR"`) and
  `[[model.eos_pairs]]` (`a`, `b`, and `k`, or PC-SAFT's `epsilon` and
  `beta`) in place of the parameter files' pairs; a cubic's `mixing`
  (`"HV"`, `"MHV1"`, `"MHV2"`, `"WS"`) with format 4's `liquid`,
  `[[model.pairs]]` and `missing`, and Wong–Sandler's kᵢⱼ as
  `[[model.eos_pairs]]`. An M12 equation is routed before the γ–φ path
  (LKP with a `liquid` went down it first). Each refusal names its line
  and key: a key the model hasn't (`kij`, `alpha`, `liquid`, `poynting`,
  `rule` on LKP), a rule on what isn't a cubic, PSRK's pairs, a compound
  without parameters, a pair given twice or with a key its model lacks,
  and what the database refuses after (an unknown compound at the names).
  The format refusal lists the formats from `file_formats` (1 to 8).
  `write()` writes the new keys back (nested tables inline).
- Report format 8: `model.eos`, each compound's parameters and their
  source (`model.eos.components[]`), each pair's (`model.pairs[]`), the
  mixing rule and CPA's rule, and the notes; the text table says "SRK
  with MHV2: a mixed from NRTL's Gᴱ." A model without it leaves `eos` out
  (json2 drops a none field), so the old goldens moved only `"format": 7`
  to 8. `docs/report-format.md` documents `model.eos` and the envelope
  report.
- Four flowsheets and goldens: `lkp_gas` (a rich gas chilled, its
  condensate let down and flashed again, on LKP with Plöcker's kᵢⱼ), `cpa_decanter` (water, methanol and n-hexane split by
  a decanter on CPA, Kontogeorgis et al.'s kᵢⱼ with ECR), `mhv2_nrtl`
  (acetone, methanol and water on SRK with MHV2 and NRTL) and
  `psrk_absorber` (methane and CO₂ washed with cold methanol). `tools/golden.vsh` writes nineteen; the fifteen old
  ones moved their report format alone (v0.10.0's entry names them all,
  step 18).
- `reflux envelope FILE [--stream NAME] [--json OUT]` and `reflux
  envelope FILE --binary A B --at "1 atm"` (`envelope_command.v`): a
  stream's envelope on the file's model, traced on the compounds it has
  (`envelope.subset_of`, the others' fractions 0); the critical point by
  the line's crossing and by Heidemann and Khalil where the model has F;
  a binary's T–x–y or P–x–y with its azeotropes. Text and JSON (format 1),
  exit 2 for a usage error, 1 for a file that fails. The critical
  point's row was placed by K's sign, which never changed sign in the
  labelled K (the labels swap there): it's now placed by T and P between
  two rows.
- Found and fixed: LKP labelled the vapour of a split liquid one ulp of T
  from where it was vapour, its two roots 5e-14 apart compared with `!=`
  (the drum's PH flash in `lkp_gas` at 60 bar); roots within 1e-9 of each
  other are one (`eos/lkp.v`).
- Measured by hand: `lkp_gas`'s envelope, 158 points, its crossing at
  258.4639 K and 115.16 bar; `mhv2_nrtl`'s acetone–methanol azeotrope at
  x 0.8131, 329.08 K at 1 atm (measured about 0.80 and 328.4 K); its
  line's critical point 528.0835 K against Heidemann and Khalil's
  528.084 K.
- Tests: `flowsheet/format8_test.v` (10: each model the database's bit
  for bit, the report's model, the eos pairs over the files', the write
  back, every refusal at its line, CPA's rule by name, the database's
  refusals at their keys, a rule's missing pair), the golden tests (19),
  `main_test.v`'s four envelope tests, `envelope/subset_test.v`, and
  the old format tests at `report_format`. The touched tests, 37 files
  under tcc: all pass.

**Planted mistakes** (step 13): 54, on `flowsheet/eos_model.v` (38: each
key's refusal, routing, pairs, rules, the report's fields), `file.v`,
`report.v`, `table.v`, `envelope/subset.v` (7), `envelope_command.v` (4)
and `eos/lkp.v` (the label's tolerance): 43 caught by the tests as
written (3 of them by timing out under a loaded machine, each caught
alone), 9 after tests were added (CPA's `rule` by name and dropped; an
unknown compound's line; a builder's pair error at `model.eos_pairs` and
a liquid pair's at `model.pairs`; `missing = "ideal"` on a rule; the
format list's last entry; the table's mixing line, whose mutation first
missed its text).

### 14. C API and Python — done: D16 amended, approved on 2026-12-15

D16's functions, their V tests, the fuzz extended over them, and the
Python wrappers: `Database.fluid` with the new names, `Fluid.envelope`,
`Fluid.critical_points` and `Fluid.binary_diagram` as arrays.

The exit script, `python/examples/envelopes.py`; `docs/python.md`.

**Done** (bundle E, 2026-12-12), within ABI 2:
- `capi/eos.v`: `REFLUX_LKP` (6), `REFLUX_CPA` (7), `REFLUX_PCSAFT` (8)
  and `REFLUX_PSRK` (9) through `reflux_fluid_new`, each compound and pair
  from `data/parameters/` as a file's `equation` does, an override a
  pair's k (refused for PSRK, whose pairs are its groups'); and
  `reflux_fluid_ge_cubic` (D16 amended, above): a cubic with `REFLUX_HV`,
  `MHV1`, `MHV2` or `WS` on a liquid model, its pairs as texts in T,
  `ideal` for a pair the bank lacks, Wong–Sandler's kᵢⱼ. Every argument a
  caller can get wrong is refused before the database is asked, as M10a's
  are.
- `capi/envelope.v`: `reflux_envelope(fluid, z, beta, p_start)`,
  `reflux_critical_points(fluid, z)` and `reflux_binary_diagram(fluid, a,
  b, kind, at)` (`REFLUX_PXY`, `REFLUX_TXY`), each its JSON through M10a's
  text protocol (`needed`, `REFLUX_TOO_SMALL`), the structs `reflux
  envelope --json` writes (`envelope/json.v`). An envelope is traced on
  the compounds z has (`envelope.subset_of`) and spread back, the others'
  fractions 0; one compound is refused (its saturation line is
  `reflux_psat`'s); critical points need every compound and F(T, V, n).
- `reflux_psat` widened (D16 amended): `thermo.pure_of(m, j)` is any
  `Model`'s compound alone (F at n·eⱼ, the jth derivatives, its covolume
  at T and branch limits), so CPA's, PC-SAFT's and a mixing rule's
  compounds have a vapour pressure; where successive substitution fails
  (near Tc, n-butane at 10 K), `envelope.saturation_pressure` answers.
  Every answer it gave before keeps its bits (the cubic's compound is
  still a cubic of its own).
- Python: `Database.fluid("LKP" | "CPA" | "PC-SAFT" | "PSRK", names)`, and
  a cubic's `mixing=` and `liquid=`; `Fluid.mixing`, `.liquid`, `.rule`,
  `.kij` from an EoS fluid's pairs; `Fluid.envelope(z, beta=, p_start=)`,
  `.critical_points(z)` and `.binary_diagram(a, b, T= | P=)`, as
  `reflux.Envelope`, `CriticalPoint` and `BinaryDiagram` of read-only
  arrays (`python/reflux/envelopes.py`). `docs/python.md`'s chapter, its
  examples run by `test_docs.py`.
- The exit script, `python/examples/envelopes.py`: a natural gas's
  envelope on PR, LKP and PC-SAFT with each critical point; water,
  methanol and n-hexane's two liquids on CPA at 25 °C (45 of 54 feeds
  split, tie lines); acetone and methanol's T–x–y on SRK with MHV2 and
  NRTL, its azeotrope at x 0.8131, 329.083 K.
- Found and fixed:
  - PC-SAFT's natural gas had no critical crossing: a point 0.0009 past
    it in ln K left the correction no ±δ on its side, and Newton from that
    end ran off the line. `envelope`'s crossing now tries each δ again from
    the end moved along its tangent (design.md); every crossing found
    before keeps its bits. 7.1e-9 from Heidemann and Khalil's in T.
  - A PT flash on CPA (water, methanol, n-hexane at [0.1, 0.6, 0.3])
    failed with an empty error whose `msg()` panicked, and Python exited
    with no traceback: `flash`'s stability test turned its extrapolated
    trial's Result into an Option with `next = f() or { none }`, which V
    0.5.2 compiles into an Option holding an empty error (v-for-go). The
    extrapolation is now dropped where it has no state; the flash gives
    two liquids, checked from scratch. It was the tree's one such line.
  - The LLE test's assumption: methanol and n-hexane are partly miscible
    at 25 °C, so a split may be methanol-rich against hexane-rich.
  - A hand override of CPA's pair drops the file's rule with it (CR-1,
    not the pair's ECR), as `[[model.eos_pairs]]` does: documented.
- Tests: `capi/eos_test.v` (7: each equation and rule the V API's to the
  bit, mistakes, the three JSON functions, Psat on M12's models and near
  Tc), `capi/capi_test.v`'s header, `capi/props_test.v` (n-butane at 10 K
  answered), `capi/fuzz_test.v` over the new functions (CI's 2,000 calls;
  20,000 at seed 3 under gcc -O2: 342 envelope calls, 51 answered, the
  rest refused with reasons), `thermo/pure_test.v`,
  `envelope/envelope_test.v`'s crossing beside a point,
  `eos/flash_test.v`'s extrapolated trial; `tools/capi_reference.v`'s M12
  fluids, envelopes, critical points, diagrams and LLE grid, bit for bit
  from Python (`python/tests/test_envelopes.py`, `test_reference.py`).
  `tools/python.vsh test` (48 minutes): 246 passed and 11 failed on the
  first run, every failure the package's own: the flowsheet `FORMAT` still
  7 (the four new goldens, two tests each), the goldens' count, a
  database message and the header's codes. Fixed, those six files passed
  with the reference (115), the suite 257.

**Planted mistakes** (step 14): 79 in V (`capi/eos.v`, `capi/envelope.v`,
`capi/props.v`, `thermo/pure.v`, `envelope/envelope.v`, `flash/stability.v`):
61 caught, 15 after tests were added (the C API's refusals and NULLs, the
cricondentherm, an incomplete envelope, a compound alone's limits on a
model with `Branches`, a crossing with methane last), 1 whose code went (the
C API normalised z, and `envelope` and `critical_points` normalise it
again), 2 explained: the second pass's starts when neither end is near,
which equal the first pass's (cost only), and the extrapolation from the
a end's side, which no case found reaches (the PC-SAFT gas's dew and bubble
lines in both orders, PR's), the b end's mirror. 38 in Python
(`_native.py`, `envelopes.py`, `fluid.py`, `database.py`): 25 caught, 11
after tests were added (`test_what_an_envelope_reports`: CO₂–n-hexadecane's
19 metastable points, LKP's incomplete line, CO₂–n-decane's two unstable
critical points, acetone–chloroform's maximum-boiling azeotrope, the arrays
read-only, `p_start`, `z` and `T`/`P` refused; three refusals of
`Database.fluid`), 1 whose code went (a mixing rule's equation checked in
Python and again, in the same words, by the C API), 1 explained: a WS k
read as a number for a fluid with a mixing rule, which from Python is one
already. Found by them: the envelope's `metastable` array was writable.

### 15. The carried flash — done

Water–1-butanol's PH flash in its three-phase band at 1 atm: found, fixed,
and held by a grid across the band, each answer checked from scratch. It
changes `flash`, which is why it's in bundle E.

**Built.** Four of `flash`'s carried refusals, each change reached only
where the flash failed before, so every answer it gave keeps its bits
(docs/design.md has each):
- **Three phases at one T** ([flash/invariant.v](../flash/invariant.v), M10b
  step 6's carried flash). Two compounds in three phases at fixed P have no
  freedom: the heteroazeotrope is one T, 366.19179839 K on NRTL, where H
  jumps from the two liquids' to the vapour–liquid split's. Brent closed on
  it with the balance off and refused. The search now solves for T* and the
  three phases by Newton from its bracket's two PT flashes, and the
  fractions from the mass and energy balances, each positive.
- **A trial phase with no state** ([flash/stability.v](../flash/stability.v),
  bundle B's): absent, not a refusal of the whole test; a trial that leaves
  the model after proving instability keeps its proof. PC-SAFT's natural
  gas's bubble line had no start (a trial at 113.56 K, 1 bar).
- **PH's and PS's start below the floor** ([flash/ph.v](../flash/ph.v)):
  half the feed's mean Tc, 164.9 K for LKP's methane–propane–n-decane, below
  Tr 0.3 of its pseudo-critical T (181 K); it moves up a quarter at a time
  to a T with a state.
- **UV and its TV flash** ([flash/tv.v](../flash/tv.v), bundle C's and M4's
  carried UV): the doubles in Brent's last bracket where V(P) is steep
  (Wong–Sandler's and CPA water–methanol's states, 1.3e-10 off); UV's start
  at 330 to 732 K where 300 K's TV flash fails (two liquids that need a
  vapour below their own T, or a trace of vapour whose V(P) is 2e-9 noise
  across the doubles); and UV's bracket stepping back from any failure.

**Tests.**
- [components/three_phase_test.v](../components/three_phase_test.v): 41 H
  across 366 to 366.5 K at z 0.7 water, 33 in the jump (all 33 refused
  before), each checked from scratch (the fugacities, the balance and a
  TPD scan of the compositions, lowest 0), one T* to 1e-12, β_V linear in
  H (second differences 1e-12), PS from each one's S back to it.
- [flash/invariant_internal_test.v](../flash/invariant_internal_test.v):
  from a bracket 1e-9 of T* either side, an H inside the jump answers and
  one at either end's PT state is refused, a fraction not positive.
- [eos/flash_test.v](../eos/flash_test.v): `test_a_trial_with_no_state_is_absent`
  (the gas at 113.56 K, its bubble point's fugacities to 1e-10),
  `test_a_search_starting_below_the_floor` (LKP's PH and PS at 2 MPa back
  to 250 K), `test_uv_starts_where_a_tv_flash_answers` (CPA water–n-hexane
  at 400 K, 2 MPa, from 469 K: 79 s under tcc, the failed starts' cost), and
  the sample's limits: 8 tightened, refusals 3 (LKP's three liquids at
  5 MPa for PH and PS, D9's; n-pentane's tcc saturation), from 16.
- [mixing/flash_test.v](../mixing/flash_test.v): no refusal left (UV's 4
  in the sample, 13 in the sweep); `test_a_tv_flash_where_v_of_p_is_steep`.
- [envelope/envelope_test.v](../envelope/envelope_test.v): the PC-SAFT
  gas's bubble line, both orders, through the critical point 4.3e-7 and
  5.6e-7 from Heidemann and Khalil's in T, 9.5e-7 and 1.3e-6 in P, by its
  crossing's interpolation from the liquid side (the dew line's 5e-8).
- `flash/tv_test.v`'s tolerance contract caught a first try at taking the
  better of two doubles straddling V, which answered short of vtol 1e-16:
  taken out.

**Measured.** A failed TV flash costs 0.7 to 8.7 s under gcc on these
associating mixtures (CPA water–n-hexane 0.7–1.6, PC-SAFT 5.7–8.7), so a
UV start past 300 K costs one each; the eos sample took 30 minutes under
tcc beside the mutation run (553 s before step 15): the full check times
it. Water–n-hexane's UV bracket needed 2, 3, 4 and more halvings back, so
no cap on UV's step back holds (4 failed).

**Checks.** The touched tests under tcc: `flash/` (17 files), the three
phases, γ–φ and published tests in `components`, `envelope/`, `mixing/`,
`capi/eos_test.v` and `flowsheet/units_test.v`, 28 files, all passed (11
minutes on 3 jobs), and eos's new tests; fmt and vet. The eos sample, under
tcc, 30 minutes, its limits as measured; its sweep and the mixing sweep
run at the full check.

**Planted mistakes** (step 15): 34 (`invariant.v`, `ph.v`, `stability.v`,
`tv.v`): 19 caught, 4 after tests were added (a fraction not positive;
the doubles loop's three, which UV's new start masked: the direct TV
test), 1 whose code went (UV's step back excluding bad input, which
nothing needs), 10 explained: the Σx rows offset alike in every phase
(cancels in the fugacity rows; `composition` normalises); `same_phase` at
0.1 (these phases differ by far more); the from-scratch guards on T* in
the bracket, the fugacities, the energy and mass balances and each
phase's stability, which Newton and the balances' solve make true and the
tests check independently; two iteration counts; a trial leaving the model
after tm < 0, which no case found reaches.

### 16. References — done

Gathered into one step, since each needs its source run:
- ThermoML's measured data for criteria 1, 3, 4, 5, 7 and 8, by a
  generator as M5b's and M6's (`tools/gen_m12_published.py`), each
  deviation held as a number that can't grow;
- DWSIM's LKP, PC-SAFT and envelopes by state, every difference explained
  (`tools/gen_m12_dwsim.py`).

**Built.** Three generators and their fixtures, four test files, and one
fix to bundle D's critical points that ThermoC's curves found:
- **Measured data** ([tools/gen_m12_published.py](../tools/gen_m12_published.py),
  `testdata/m12_published.json`; no dependencies, ThermoML's archive cached
  by `$REFLUX_THERMOML_CACHE`). Where ThermoML had nothing, the owner
  fetched five papers through his university (kept out of the repository),
  each table typed from its text and checked against its page image:
  Tsonopoulos and Wilson (1983, AIChE J. 29, 990) for n-hexane–water,
  Kontogeorgis et al.'s Part 2 (2006, IECR 45, 4869) for CPA's kᵢⱼ,
  Hiaki et al. (1994, JCED 39, 714) for three azeotropes at 1 atm, and two
  sets of measured envelopes, Gonzalez and Lee's natural gases (1968, JCED
  13, 172; °F and psia as printed) and Avila et al.'s five synthetic gases
  (2002, IECR 41, 3714). Each number is a string as its source prints it,
  with its DOI.
- **Their tests**, [components/m12_published_test.v](../components/m12_published_test.v)
  (4.2 minutes under tcc) and [components/m12_envelopes_test.v](../components/m12_envelopes_test.v)
  (3.6 minutes): every deviation recorded, rounded up to two figures, a
  number that can't grow; a key not recorded fails. Measured:
  - criterion 1, LKP on May et al.'s methane binaries (2015) at their
    bubble points: |ΔP|/P at most 2.1–9.4% (PR beside, 2.9–10%), |Δy|
    0.028 at most;
  - criterion 3, CPA (Part 2's kᵢⱼ; water–hexane 0, as Part 2 takes it):
    methanol–hexane's binodal |Δx| 0.068 mean, 8 of its points with no
    split; n-hexane in water |Δln x| 0.67 (ThermoML), 0.92 (Tsonopoulos and
    Wilson), water in n-hexane 0.37; the ternary's methanol |Δx| 0.027 at
    most; methanol–water at 1 atm (M6's four consistent sets) |ΔT| 2.3 K,
    |Δy| 0.055 at most;
  - criterion 4, PC-SAFT's Psat of six alkanes 0.14–0.49% mean, 3.5% at
    most (heptane, its lowest T); liquid densities 0.47% and 0.53% mean;
  - criterion 5, PSRK's CO₂ and methane in methanol, |ΔP|/P 12% and 31% at
    most;
  - criterion 7, 100 measured binary critical points of 8 binaries, the
    model's nearest in (T, ln P): PR 3.5–16 K mean (27 K at methane–
    n-decane's one point), PC-SAFT 15–20 K (29 K there). PR on
    CO₂–n-decane with ChemSep's kᵢⱼ 0.114 is type III (ThermoC agrees,
    below), so the measured liquid–vapour points near x₁ 0.9 have only its
    liquid–liquid branch's for neighbours: 83 K, P 37 times;
  - criterion 8, 10 measured envelopes, 211 points, on PR, LKP and PC-SAFT,
    each traced once from below the lowest measured P and each point read
    off its side's line: the methane–ethane–pentane sets 1.6–10 K mean;
    Gonzalez and Lee's sample 5 2.8–3.4 K mean, 7.3 K at most; Avila et
    al.'s five gases 0.6–3.6 K mean on PC-SAFT (Avila et al.'s own EOS-CR
    0.8–3.7 K), 2.1–5.2 K on PR, 2.7–3.5 K on LKP where it starts; see
    Found;
  - criterion 9, 4 azeotropes at 1 atm on NRTL, UNIFAC (Dortmund) and
    PSRK: |ΔT| 0.83 K and |Δx| 0.036 at most.
- **DWSIM** ([tools/gen_m12_dwsim.py](../tools/gen_m12_dwsim.py),
  `testdata/m12_dwsim.json`; pythonnet, DWSIM 9.0.5) and
  [eos/dwsim_test.v](../eos/dwsim_test.v) (22 s): its LKP and PC-SAFT
  packages at five states each of methane–ethane, methane–n-decane and a
  five-component gas, and its PR envelopes. Each difference explained:
  - LKP: on DWSIM's own constants and kᵢⱼ (its Vc,ij from ChemSep's Vc,
    given to reflux as Pc' = (0.2905 − 0.085ω)RTc/Vc), ln φ within 1.8e-6
    on symmetric pairs, Σzᵢ Δln φᵢ within 1e-11, H − H_ig within 2.0e-7 of
    its own size. DWSIM solves Vr by Brent to |ΔVr| ≤ 1e-7 absolute: G is
    stationary in V at the root, so G is off only at second order (5e-13)
    but H at first and the partials through H's term. Its kᵢⱼ matrix can
    be one-sided (methane–n-decane 1.533 one way, 0 the other, read as 1),
    and its ln φ then uses Σₗ zₗwₗⱼ by columns, not the derivative of its
    own G: held at 1.32 (0.9 to 1.4) in ln φ where only that differs;
  - PC-SAFT: DWSIM's k_B is CODATA 2006's, 1.3806504e-23; at P scaled by
    the ratio, ln φ within 1.0e-12. Its pcsaft.dat association entries are
    all-zero matrices (none associates);
  - envelopes: on DWSIM's PR with its rounded Ωa 0.45724 and Ωb 0.0778
    (M3's), each of its points within 8.3e-7 (|ΔP|/P at its T or |ΔT|/T
    at its P, the lesser) away from the critical point, 2.1e-3 near it;
    its critical points 0.027 K and 0.35 K off. Its methane–ethane
    bubble points below 1e-3 Pa are unconverged; its natural gas's bubble
    line failed (T stuck at 22–26 K) and its dew line runs away past the
    cricondentherm and cricondenbar (6 points), each counted, not compared.
- **ThermoC** ([tools/gen_m12_thermoc.py](../tools/gen_m12_thermoc.py),
  `testdata/m12_thermoc.json`; DWSIM ships ThermoC's `crit2`, which states
  no licence: run, nothing copied) and [envelope/thermoc_test.v](../envelope/thermoc_test.v)
  (1.7 minutes): the script writes ThermoC's parameter files from reflux's
  own data (PR, and PC-SAFT on FeOS's records) into a scratch tree beside
  hard links to ThermoC's DLLs, and runs crit2 on methane–propane,
  methane–n-decane and CO₂–n-decane. Every point crit2 prints (every fourth
  and each curve's last, 242) is reflux's within crit2's printed rounding,
  |dT/dx₁|·5e-5 + 5e-5 K and likewise in P (the slope from crit2's
  neighbours, or the model's own at a curve's end), but two: crit2's curve
  of five points at T 292.8562 K exactly, where reflux's B̃ has λ₁ 0.88
  (no critical point on the same model; an artefact). crit2's PC-SAFT on
  CO₂–n-decane doesn't finish in two minutes (recorded so).
- **Critical points inside a step** ([envelope/critical.v](../envelope/critical.v),
  [numeric/continuation/continuation.v](../numeric/continuation/continuation.v)):
  ThermoC's methane–n-decane curves near x₁ 0.90 (PR) and 0.91 (PC-SAFT)
  had points `critical_points` missed, though each meets the conditions
  on reflux's model (λ₁ 3e-5, C 7e-5 of its scale at crit2's printed T
  and V). The curve folds there in x₁, and its two critical points come
  together: the spinodal's trace stepped over a zero of C and one of C's
  jumps at once, C of one sign at both ends. `continuation.between` is a
  point inside a step (the Hermite polynomial, corrected); `critical_points`
  now samples the two steps beside each least |C|/scale at their eighths,
  after the trace's own sign changes, so every answer it gave keeps its
  bits. It now also finds Heidemann and Khalil's methane–H₂S third point
  at 9,292 bar, which its test allows (it rests on the trace's steps).

**Found** (for the owner):
- ThermoC's PR "1F" is not reflux's PR mixture but a one-fluid
  corresponding-states theory: a_c and b by vdW1, ω mixed linearly, α at
  the mixture's pseudo-critical T (checkN's P at 200 cm³/mol, 250 K,
  x = 0.5 matched by hand to its seven digits, 2.262650 MPa); its "1FS" is
  vdW1 on each aᵢ(T), reflux's, 1.690483 MPa there. crit2 overflows its
  stack on a parameter set numbered 9, not 1.
- Gonzalez and Lee's samples 6 and 10 (2.30% and 0.27% n-hexane, as their
  Table II prints them, checked against its image) have dew points at low
  P 58–70 K below all three models, which agree with each other there:
  the data's or the analysis', not a model's.
- LKP's envelope doesn't start for Avila et al.'s gases 1 and 2: its dew
  point at 1 bar, a trace of n-octane at Tr about 0.4, stops at a local
  minimum of |F| (carried forward). Several traces on those
  eleven-component gases end short of their start's P again (Newton
  stopping at |F| 1e-8 against the trace's 1e-11, or a corrector failing);
  their later points are misses (carried forward).
- `flash.tvf` misses DWSIM's methane–ethane bubble point at 256.6 K on the
  rounded-Ω PR: its Newton stops at 1.03e-12 against its 1e-12, the
  rounding floor there (it converges on the exact PR); carried forward.
- To report: DWSIM's one-sided LKP kᵢⱼ and the ln φ that doesn't match its
  G, its k_B of 2006, its natural gas's failed bubble trace; teqp's d₁
  (step 0); ThermoC's curve at constant T.
- Not covered: LKP's enthalpies against measurements (none at hand);
  Gross and Sadowski's own AADs for n-hexane, n-heptane and n-octane (the
  paper's tables not at hand).

**Tests.** The four files above; `continuation_test.v`'s
`test_between_points_of_a_step` (each eighth of every step on the circle
within 1e-10, two crossings inside one step found, its refusals);
`critical_test.v`'s methane–H₂S allowing the covolume's third point. The
generators each reproduce their fixtures byte for byte. The touched tests
and `critical_points`' dependents (`envelope`'s six, `capi/eos_test.v`,
`capi/fuzz_test.v`, `eos/dwsim_test.v`, `main_test.v`) all pass; the
Python suite at step 18.

**Planted mistakes** (step 16): 20, 17 caught, 1 after a test was added
(`between` holding the wrong variable: the test now checks the variable
held), 2 explained. The two explained: `brackets` sampling around minima
whose neighbours change sign (the trace's own brackets already hold those
crossings, so the extra samples find the same points), and |C| unscaled in
choosing minima (on every tested curve the least |C| and the least |C|/scale
fall on the same points; the scale only guards curves whose C's size moves
along them). A mutation of the length check first didn't compile (V's
ambiguous `&&`/`||`); rewritten, it was caught by a test added for it.
teqp's d₁ in `eos/bwr.v` and CODATA 2006's N_A in `eos/pcsaft.v` are both
caught.

### 17. Speed — done

`tools/bench_m12.v`, `tools/gen_m12_bench.py`, `benchmarks/m12.v`:
criterion 12. Then `v run tools/benchmarks.vsh`.

**Built.** [tools/bench_m12.v](../tools/bench_m12.v) times reflux (gcc
`-prod`) and prints each gas model's parameters, from which
[tools/gen_m12_bench.py](../tools/gen_m12_bench.py) builds FeOS's and teqp's
fluids, so the three hold the same numbers; DWSIM's packages hold their own.
The cases: a five-component natural gas (DWSIM's, from
`gen_m12_dwsim.py`) by PR, LKP and PC-SAFT, three two-phase PT flashes and
its envelope, and F at one state against teqp's ln φ; CPA's water–methanol
and PSRK's CO₂–methanol PT flashes, reflux's alone (DWSIM 9 has neither
package, FeOS neither model, teqp no flash). `testdata/m12_bench.json`,
[benchmarks/m12.v](../benchmarks/m12.v), its section of
`docs/benchmarks.md`, and [benchmarks/m12_test.v](../benchmarks/m12_test.v).

**Measured** (2026-12-14, the laptop):
- PT flash, reflux against DWSIM's same package: PR 588 µs against 964 µs
  (1.6×), LKP 5.56 ms against 32.7 ms (5.9×), PC-SAFT 10.3 ms against
  1.43 s (140×). Criterion 12's target holds, and the test holds it.
- Envelope: PR 58.8 ms (DWSIM 6.55 s, FeOS 279 ms), LKP 339 ms (DWSIM
  166 s), PC-SAFT 655 ms (FeOS 194 ms; DWSIM's PC-SAFT has none). The work
  differs: FeOS's dew and bubble lines stop short of the critical point
  (its cricondenbar 1 MPa low); DWSIM's PR dew line runs past the
  cricondentherm (23 K high), its LKP lines end at points off the envelope.
- F with its first derivatives: PR 0.70 µs, PC-SAFT 8.1 µs; teqp's ln φ
  from Python 15.3 and 22.4 µs, mostly Python's.
- CPA's flash 17.4 ms, PSRK's 739 µs.
- Agreement: FeOS's PC-SAFT β is reflux's to 2.9e-10, its PR's to 2.7e-5
  (its own Ωa and Ωb); teqp's ln φ is reflux's ∂F/∂nᵢ − ln Z to 8.9e-16 on
  both; DWSIM's β to 3.5e-5 (PR), 3.4e-3 (LKP), 6.2e-3 (PC-SAFT), its own
  constants (step 16).

**Found** (for the owner): FeOS's PC-SAFT flash is 6.9 times faster than
reflux's, and its envelope 3.4 times. reflux's PC-SAFT flash costs 17 times
its PR flash on the same states, where F itself costs 12 times PR's, so
most of the gap is F's cost, not the flash's; not profiled further.
Carried forward: a faster PC-SAFT F.

**Tests.** `benchmarks/m12_test.v`: every reflux answer solved again under
tcc (β to 1e-9, the envelope's extrema to 1e-7, F to 1e-12) and the same
before and after; the others' agreement as measured; each flash faster
than DWSIM's; the committed report holds the section. 50 s under tcc.

**Planted mistakes** (step 17): 6, 4 caught, 2 whose code went (an
error's check where a failed case has no times or answers already).

### 18. Release, docs and the review — done

- v.mod and the package at 0.10.0, its CHANGELOG entry undated until the
  tag, every changed golden named;
- the docs (criterion 14);
- the exit review, criterion by criterion, with the planted mistakes'
  count;
- **the one full tcc check**, then `tools/python.vsh test`.

**What was done.** v.mod and `python/pyproject.toml` at 0.10.0;
`tools/golden.vsh` wrote the nineteen goldens again: the fifteen old ones
moved only `format` (7 to 8) and `reflux` (0.9.0 to 0.10.0), and the four new
ones carry 0.10.0. CHANGELOG's [0.10.0] entry, undated until the tag, names
the four new goldens and the fifteen changed. The README (M12's list, the
critical path, the layout), the roadmap (M12 done; C3, C4, C10, E5 and B7),
and the exit review below. `tools/release.vsh` refuses for the tree, the
branch and the undated entry alone.

**The full check.** The first run stopped at `v fmt -verify`: eight files
of steps 13 and 14 wrapped lines as fmt wouldn't (`capi/eos.v`,
`envelope_command.v`, `flowsheet/eos_model.v`, `format8_test.v`,
`report_test.v`, `table.v`, `main_test.v`, `thermo/pure_test.v`); `v fmt -w`
changed only line breaks. The second ran 196 test files in 76 minutes (4,552 s): 191
passed, and five failed and passed alone once fixed; fmt and vet passed,
and the build and smoke runs passed by hand. The five, each a test that
the bundle's own runs hadn't reached or that held an old premise:
- `affected/affected_test.v`: its new module was `eos`, which step 12's
  `components` now imports. It's `fresh` now, a name the tree lacks, and
  the test asserts so.
- `capi/database_test.v`: "no equation 6" (6 to 9 are the new models since
  step 14): now 10, with the new list.
- `capi/flowsheet_test.v`: fifteen goldens, now nineteen, each through the
  C API as the V API's (Python's test already counted nineteen).
- `columns/chemsep_examples_test.v`: Seader's 15-30, refused since M7, now
  solves on both settings, by step 15's flash changes (its start's trial
  with no state, then PH's start below phenol's floor; every stage is at
  382–400 K, inside the range). On K values alone ChemSep's answer to the
  default bounds (1e-6 K, 1e-8 in x and y); on its own settings 0.136 K,
  4.4e-3 and 9.7e-4, held as numbers that can't grow, like 11-6's 0.206 K.
- `components/m12_published_test.v`: a bound written from its printed four
  figures, 1.000e-01, where the value is 0.100002: rounded up to two
  figures, as the others are, 0.11. No other bound sits on its value (each
  printed value checked against its bound by script).

**The Python tests.** `tools/python.vsh test` (34 minutes, the library's
gcc build included): 257 of 258 passed. `test_its_flowsheet_is_reference_toml`
held a built flowsheet's format at 7, which step 13's builder writes as 8;
held at 8, it passed alone.

**CI on the push** (`20a4aee`, run 49430071485) failed three of four jobs,
on two tests of step 15's that held one platform's rounding:
- `envelope/envelope_test.v` on Ubuntu (tcc and gcc): the PC-SAFT gas's
  bubble line crosses its critical point 1.19e-6 from Heidemann and
  Khalil's in T (2.66e-6 in P) on glibc's libm, against a bound of 1e-6
  set from Windows' 4.3e-7 and 5.6e-7. A probe in WSL showed the same path
  on both (δ = 0.005, no extrapolation) and errors of either sign
  (Windows −5.6e-7, Linux +1.19e-6 for one order), so it is the noise of
  the liquid side's corrections, worse conditioned than the dew line's,
  which holds 5e-8 on both (criterion 8). Held at 3e-6 in T and 7e-6 in P.
- `mixing/flash_test.v` on Windows gcc: the TV flash at exp(ln 300) K,
  where no double of ln P between Brent's ends meets vtol under gcc (the
  nearest 2.9e-10 off), refuses for no convergence, as it must; under tcc
  one does. The test takes either, the refusal checked as no convergence.
Both pass on Windows (tcc, and gcc for the TV test) and in WSL.

## What the owner can give

The papers whose tables become fixtures. As with Xu and Froment's and
Poling's, they stay out of the repository:
- Lee and Kesler 1975 (AIChE J. 21, 510), or Smith, Van Ness and Abbott's
  appendix of their tables;
- Plöcker, Knapp and Prausnitz 1978 (Ind. Eng. Chem. Process Des. Dev. 17,
  324);
- Gross and Sadowski 2001 and 2002 (Ind. Eng. Chem. Res. 40, 1244; 41,
  5510);
- Kontogeorgis et al. 2006, "Ten years with CPA", parts 1 and 2 (Ind. Eng.
  Chem. Res. 45, 4855 and 4869);
- Holderbaum and Gmehling 1991 (PSRK) and Horstmann et al. 2005 (its
  table);
- Michelsen 1980 (envelopes) and Heidemann and Khalil 1980 (critical
  points), or Michelsen and Mollerup's book.

What's missing is checked against the second copies alone, and says so.

On 2026-12-08 the owner fetched all of these but Lee and Kesler (his
already) and the book. He also fetched Huron and Vidal 1979, Michelsen 1990
(MHV1), Dahl and Michelsen 1990 (MHV2), Wong and Sandler 1992, Huang and
Radosz 1990 and Kontogeorgis et al. 1996. Step 0's "The papers" has what
they settle. Still not in hand:
- Heidemann and Khalil's 1979 meeting paper, with the mixtures Michelsen
  1980 draws;
- PSRK's revisions between 1991 and 2005 (Fischer and Gmehling 1996,
  Horstmann et al. 2000).

## Risks

| Risk | Effect | Fallback |
|---|---|---|
| PC-SAFT's extra roots fool the volume solvers | a metastable or spurious phase answered | D6's split from step 0's scan; the scan's grid as a test |
| LKP's two fluids pick roots of different labels near saturation | a kink or jump in properties at the dome | each fluid's own root of the asked label, refused where one fluid has none; recorded as LKP's own limit |
| A parameter source's licence doesn't allow vendoring | a model without data | the papers' tables transcribed (facts), checked against the source as a fixture only |
| Association's solve too slow per flash | CPA and PC-SAFT flashes slower than DWSIM's | D3's workspace carrying X between calls (step 0 measures) |
| The envelope fails near a critical point or a cricondentherm | an envelope that stops short | D12's step control and switching; the trace stops with why, never a guessed curve |
| An affected run misses a test a full check would catch | a failure found by CI after a push | CI runs the full matrix at every push; the bundle E full check before the PR |

## Not in M12

- **Polar PC-SAFT, CPC, PRBS, group-contribution SAFT** (D1, D7).
- **Electrolytes** (C8): after M12.
- **GERG-2008:** through CoolProp first, natively later (C6).
- **LCVM and VTPR:** other EoS/Gᴱ rules, on request.
- **Three-phase envelopes, ternary diagrams, and a multicomponent
  azeotrope search** (D14, D15).
- **Fitting the new models' parameters** (PC-SAFT's kᵢⱼ, CPA's pure
  parameters) through M8's `fit`: later, once a user's data asks.
- **M7's seven columns by pseudo-arclength:** `numeric.continuation` makes
  it possible; it's M7's carried item, for later.
- **`flash.uv` on cold liquids at or below 100 K** (M4's carried item).

## Exit review

Each criterion against what was built and measured, with the steps that
hold it. Steps 0 to 17 are done; step 18 is this review, the docs, v0.10.0's
entry and the full check. Amended on the way, each approved by the owner:
D5, D6, D7 and D10 in step 0; D5 in step 5; D13 in steps 9 and 10; D3 in
step 12 and D16 in step 14 (approved on 2026-12-15); criteria 3,
4, 5, 7, 8 and 9 where their text says.

1. **Lee–Kesler–Plöcker is Lee and Kesler's: met, but for enthalpies
   against measurements** (steps 1, 5 and 16). Lee and Kesler's printed
   tables of Z⁽⁰⁾, Z⁽¹⁾ and the departures to their printed digits (the
   owner's PDF, `gen_m12_lk_tables.py`); each fluid's BWR equation and
   Plöcker's mixtures against mpmath (`gen_m12_lkp.py`); DWSIM's LKP by
   state, every difference explained (its one-sided kᵢⱼ, its ln φ that
   isn't its G's derivative, its Vc: step 16); May et al.'s four methane
   binaries' bubble points recorded (|ΔP|/P 2.1–9.4% at most, PR beside).
   No measured light-hydrocarbon enthalpies were at hand: not covered.
2. **Association is exact: met** (step 2). X and Aᵃˢˢᵒᶜ for 1A, 2B, 3B, 4C,
   CR-1, ECR and solvation to 2.6e-14 of mpmath; F's derivatives exact by
   hyper-duals, against mpmath's differences and teqp's.
3. **CPA reproduces published results: met** (steps 3 and 16). F within
   1.0e-13 of teqp's pure fluids and 5.5e-11 of its mixtures (as amended);
   Kontogeorgis et al.'s parameters and kᵢⱼ from the papers; methanol–
   n-hexane's binodal, n-hexane–water's mutual solubilities (ThermoML's and
   Tsonopoulos and Wilson's), the methanol–water–n-hexane tie lines and
   methanol–water's VLE at 1 atm recorded beside Part 2's reported
   deviations.
4. **PC-SAFT is Gross and Sadowski's: met, but for three of the paper's
   AADs** (steps 0, 4, 5 and 16). mpmath 6.0e-14, teqp 5.2e-15, FeOS 7.2e-9
   (its longer constants; on them 1.0e-13); the volume roots by scan, the
   stable one at every state above the floor; six alkanes' Psat and
   liquid densities against ThermoML recorded; DWSIM's package by state
   (its k_B of 2006). Gross and Sadowski's own AADs for n-hexane, n-heptane
   and n-octane weren't in the tables at hand, so those three stand alone.
5. **Mixing rules are exact and do what they claim: met** (steps 6, 7 and
   16). mpmath to 4.2e-14; thermo's PSRK to 2.6e-15 on its A₁; HV's limit
   3.8e-10 of gᴱ, MHV's identity 9.9e-15, MHV2's error below MHV1's, WS's
   B₂ 3.3e-13; CO₂ and methane in methanol by PSRK recorded.
6. **Every new model is a model like any other: met** (steps 5, 6 and 15).
   `eos/flash_test.v` and `mixing/flash_test.v`: the generic battery on
   every model, every flash answering or refusing with why, each answer
   checked from scratch, the sweeps' outcomes as limits (refusals 3 in the
   eos sample, none in the mixing sample after step 15).
7. **Critical points are critical: met** (steps 9 and 16). Heidemann and
   Khalil's conditions checked from scratch on each point; each a limit of
   its envelope; teqp's PR and PC-SAFT curves to 7.4e-13 in T; ThermoC's
   on PR and PC-SAFT, every point within crit2's printed rounding but a
   stretch of its own at constant T; each pure model's critical point; 100
   measured binary critical points recorded. ThermoC's curves found two
   points the scans missed near a fold, now found (step 16).
8. **Envelopes trace through the critical point: met** (steps 10, 14 and
   16). Michelsen's envelope through its critical point, extrema located
   to 1e-10, each point checked and the metastable marked; the β lines
   meet there; saturation lines to their critical points, Psat near Tc and
   at 10 K answered (M10a's carried item); DWSIM's envelopes and ten
   measured natural-gas envelopes recorded. LKP's envelope doesn't start for
   two of Avila et al.'s gases, and some traces on those eleven-component
   gases end short: recorded, carried forward.
9. **Binary diagrams find their azeotropes: met** (steps 11 and 16).
   P–x–y and T–x–y traced; each azeotrope finished by `azeotrope_t` or
   `azeotrope_p` and checked from scratch; four measured azeotropes at
   1 atm on NRTL, UNIFAC and PSRK within 0.83 K and 0.036 in x.
10. **The carried-forward flash converges: met** (step 15).
    Water–1-butanol's PH flash at 41 H across 366 to 366.5 K, 33 of them in
    the jump at the heteroazeotrope, all answered and checked from scratch.
11. **Files, reports, the command line and Python: met** (steps 13 and 14).
    Format 8, formats 1 to 7 as before; report format 8's `model.eos`;
    `reflux envelope` as text and JSON; the C API within ABI 2, no old
    function changed (`reflux_psat` answers more, D16 as amended); Python's
    fluids and arrays bit for bit with the V API; the exit script
    `python/examples/envelopes.py`.
12. **Speed is measured: met** (step 17). Each model's PT flash faster than
    DWSIM's same package (PR 1.6×, LKP 5.9×, PC-SAFT 140×) and each envelope
    110× to 490×; FeOS's PC-SAFT flash is 6.9× reflux's (carried forward).
13. **The checks: met.** `check.vsh` runs the tree's own paths (step 0);
    `tools/affected.vsh` ran inside every bundle; the one local full tcc
    check: 196 test files in 76 minutes (4,552 s), 191 passed, five stale
    tests fixed and passed alone (step 18's write-up); fmt and vet passed,
    build and smoke by hand.
14. **The docs: met; CI and the release at the PR.** README, the roadmap,
    design.md, the flowsheet, report and data formats, `capi/reflux.h`,
    `docs/python.md`, `testdata/README.md`, data-quality.md and the V notes
    are updated; v0.10.0's entry is written, undated until the tag (D18).

**Planted mistakes, steps 0 to 17:** 658. 512 caught by the tests as
written, 91 after tests were added, 11 whose code went, 42 explained in
their steps. Step 13's write-up accounts for 52 of its 54; the other two
weren't recorded.

**Carried forward:**
- a faster PC-SAFT F (FeOS's flash 6.9× reflux's, step 17);
- LKP's envelope start for heavy traces, and envelope traces on
  eleven-component gases that end short (step 16);
- `flash.tvf` at its rounding floor (DWSIM's methane–ethane bubble point on
  rounded PR, step 16);
- measured LKP enthalpies, and Gross and Sadowski's AADs for three alkanes;
- reports to DWSIM (LKP's kᵢⱼ and ln φ, k_B, its envelopes), teqp (LKP's
  d₁), ThermoC (its constant-T stretch and PC-SAFT hang) and V (`x = f() or
  { none }`);
- from "Not in M12": polar PC-SAFT, electrolytes, three-phase envelopes,
  fitting the new models' parameters, M7's columns by continuation, and
  `flash.uv` at or below 100 K.
