# M13 plan — Newton on whole flowsheets, data reconciliation, and dynamics

One milestone, ending in v0.13.0. The owner's word (2026-12-27): not split, and
only what rests on deferred items left out ("Not in M13").

Status: **approved as drafted on 2026-12-27.** Built on branch `m13`, from `main`
at `9ad9435`. Step 0 is done (2026-12-27). It amended D13, D17, D20 and D21 and
settled D23, and has two mockups, all approved on 2026-12-27. Bundles B (steps 1 to
4) and C (steps 5 to 8) are built (2026-12-28). C amends D9, D10 and D11 and M4's D8,
and settles D12, all approved on 2026-12-28. Bundle D (steps 9 and 10) is built
(2026-12-28), and E (steps 11 to 15) and F (steps 16 to 19) by 2026-12-29. D13, D15,
D18 and D20 to D22 as built were approved on 2026-12-29. The exit review is at the end.

## Goal

1. Recycles and specifications converge by Newton's method, in a few iterations
   where they take tens of passes today.
2. Sensitivities are exact and nearly free, where each takes five more solves
   per input today.
3. Optimisations use those derivatives.
4. Plant measurements can be reconciled with a flowsheet.
5. Vessels fill, empty and change temperature over time, with valves, controllers
   and scheduled changes acting on them.

The first four and the fifth share their hardest part, each unit's exact
derivatives: Newton solves a flowsheet with them, and the integrator steps a
vessel through time with them.

## Does it need IPOPT?

The roadmap puts IPOPT here, for "large sparse problems". **On what the research
found, no** (D3). reflux has no such problem, and the way this plan solves a
flowsheet doesn't make one:

- **The systems are tiny.** Of the 49 flowsheets in `testdata/flowsheets` and
  `examples/`, ten have a recycle, and none tears more than one stream. Newton's
  unknowns are that tear's, 3 to 8 numbers.
- **The free variables are few.** The largest flowsheet has 31 numbers that can
  be varied. IPOPT is for thousands. M8's own optimiser, `numeric.sqp`, is made
  for problems of this size.
- **It would cost the installers.** IPOPT's Windows download is 45 MB; reflux's
  whole installer is 7.6 MiB. MSYS2 has no package of it, so on Windows it would
  come from another compiler's binaries.

What would change the answer is in D3.

## What the research found

Checked on 2026-12-27, by two probes, throwaway code in
`reflux-extras/m13-probe/`. The first, on flowsheets, takes its derivatives by
differences, so it counts iterations and says nothing about time.

### Two ways to solve everything at once

`design.md` (M4) sketched the first: every stream an unknown, each unit giving
residuals, one large sparse system. The probe tried it against the second:
**only the tears are unknowns,** the units calculated in order as they are now,
and their derivatives multiplied through (the chain rule).

| Flowsheet | Passes today | Newton on the tears | Newton on every stream |
|---|---:|---:|---|
| Ammonia loop | 67 | 2 iterations | 3 iterations |
| `every_unit` | 14 | 2 | refused |
| Water–butanol, two columns | 11 | 2 | not tried |
| `interlocking` | 5 | 2 | refused |
| `reference` | 4 | 2 | refused |
| `saturated_loop` | 4 | 1 | 2 |
| `cat1` | 1 | 0 | refused |

Both start after one pass. An iteration is counted without its derivatives'
cost, which step 0 measures. The other three recycles are near copies of these.
None of the 49 has a specification, so Newton on those is untried.

- **The answers are the solver's.** Flows agree to 2e-10 of the feed or better,
  but for the ammonia loop's 5e-8. That loop closes slowly, so stopping when a
  pass moves it by 1e-9 leaves more than that to go. Which of the two is nearer
  is for step 5 to show.
- **Why the second way refused four.** A drum's liquid is exactly at its bubble
  point. As an unknown it's nudged off it, comes back 0.003% vapour, and the pump
  after it refuses. In `cat1` a nudged stream gave the Gibbs reactor a singular
  matrix. Exact derivatives would avoid the nudges, but the iterates would still
  land beside the line. Passing each stream from unit to unit, as now, doesn't.

### What's here already

- **The flash's derivatives can be exact.** Every phase model gives ln φ's
  derivatives in T, P and n, and Cp. The rest is the implicit function theorem.
- **A column has its exact Jacobian** (M7), and the CSTR, the Gibbs reactor and
  the equilibrium reactor each solve with one.
- **A PFR doesn't.** Its outlet's derivatives need its equations' own
  sensitivities integrated beside them, or differences (step 0 decides).
- **Any number in a file can be varied by remaking one unit** (M8), so a
  derivative by an input can always be had from that unit alone.
- **`numeric.least_squares` has no bounds,** which reconciling flows needs.

### Dynamics

A second probe stepped a drum through time: its state is its moles and internal
energy, and its T and P are found from those and its volume. That leaves ordinary
differential equations, which M9's `numeric.rodas4` already solves.

**The reference** is Gonçalves, Castier and Araújo, "Dynamic simulation of flash
drums using rigorous physical property calculations", *Braz. J. Chem. Eng.* 24(2),
2007, open access. It has four drums on Peng–Robinson, with phases appearing and
vanishing. The probe ran two of them on reflux's own constants:

| | Paper | Probe |
|---|---:|---:|
| Example 2: the liquid is gone at | about 439 min | about 435 min |
| Example 2: starting pressure, MPa | 0.4633 (its figure) | 0.4638 |
| Example 4: lowest pressure, MPa | 0.4633 | 0.4638 |
| Example 4: highest pressure, MPa | 0.5155 | 0.5158 |

- **The paper misprints Example 4's heat load.** It prints sin(0.01t) kJ/min, on
  which the drum never loses its liquid. Its results are those of 10·sin(0.01t).
- **A phase vanishing didn't trouble the integrator:** 121 steps and none
  rejected in Example 4 up to 330 min, 45 and two rejected in Example 2 up to
  540 min, both at a tolerance of 1e-6.
- **It doesn't need `flash.uv`,** whose two gaps are deferred items (cold liquids,
  associating mixtures). Each instant starts from the one before, so Newton on
  T and P with PT flashes finds the state: 17 ms each against `flash.uv`'s 48 on
  the same drum. On a CPA mixture it answered where `flash.uv` hadn't after 20 s.
  Two liquids at 90 K gave neither any trouble, so the cold gap itself wasn't met.
- **So it isn't tied to equations of state either.** `flash.uv` refuses NRTL, and
  this found an NRTL liquid's state in 4 iterations.
- **It's slow as it stands.** Example 4's 330 min took 10 s, nearly all of it in
  3,445 PT flashes, four for each state. Exact derivatives would make that two.
  Newton on the phases' own amounts, with one checked flash a step, should take
  away most of the rest; step 0 measures it.
- **It has weak spots.** From 1 K off, an NRTL mixture that boils over a narrow
  range threw it out of range. A pure compound's T and P aren't independent while
  it boils. A CPA split took 7 s, on an unoptimised build. Step 0 takes these up.

**DWSIM has dynamics too,** and ships six samples. One is a separator with its
pressure and level controlled. Its samples step at a fixed 1 or 5 s, whatever the
error. reflux's integrator chooses its step to meet a tolerance.

## Exit criteria

1. **The same answers.** Newton and today's solver agree on every golden
   flowsheet and every example, each solved to 1e-12: flows, P and H within 1e-9
   of their scales, or the difference is explained. Every balance is checked as it
   is now. This is half of the roadmap's exit.
2. **Fewer iterations.** Each recycle's count is recorded as a number that can't
   grow. The ammonia loop takes 5 at most. The last steps' errors fall
   quadratically.
3. **Every unit's derivatives are right,** for all 19 types, in one phase, two,
   three, and a pure compound boiling. Each is held two ways: against differences
   at a tight tolerance, and against conservation, since the outlets' derivatives
   must add up to the inlets' for every component (or element) and for energy.
4. **Sensitivities are exact.** M8's closed-form cases are met more closely than
   by differences, with no extra solves. A derivative that still comes from
   differences says so and keeps its error estimate.
5. **Specifications converge with the recycle** by the same Newton, to M8's
   answers.
6. **Optimisations reach M8's optima** and multipliers, with fewer solves, each
   count recorded.
7. **Reconciliation is right.**
   - Linear cases match their closed form; nonlinear ones match SciPy.
   - The reconciled flowsheet closes every balance.
   - On seeded data the error test raises false alarms as often as it says it
     will, and it finds a planted bad instrument.
8. **Nothing is hidden at an edge.** Where a phase is just appearing, a
   derivative differs on each side. reflux says so and never gives an average.
9. **A vessel through time matches the references.** This is the other half of the
   roadmap's exit.
   - The paper's four examples: each time and pressure its text gives, within what
     its constants explain, and its figures as closely as they can be read.
   - Closed forms: a tank draining through a valve, a tank filled with an ideal
     gas, a stirred reactor starting up, a controller on a first-order tank.
   - Its error falls as the tolerance does.
10. **A dynamic run keeps its balances.** What went in, less what came out, is what
    the vessels hold, for each component (or element) and for energy, to the
    integrator's tolerance. A run that can't show that is an error.
11. **Steady stays steady.** A run started from a solved flowsheet with nothing
    changed doesn't move. After a change that settles, it ends at the steady
    solver's own answer.
12. **From Python:** the method, the derivatives as a NumPy array, a Python unit's
    own derivatives, reconciliation and dynamic runs, with the command line's bits.
13. **In the application:** a reconciliation and a dynamic run are each made, run
    and read without the text, each action in `ui/parity.json`.
14. **Speed is measured** against today's solver and DWSIM, its dynamic separator
    included, in `docs/benchmarks.md`. No solve that uses today's default is slower
    by more than 10%.
15. **Released** as v0.13.0, every CI job within 45 minutes, each step's planted
    mistakes caught, tested for, or explained.

## Decisions

| # | Question | Choice | Why |
|---|---|---|---|
| D1 | Scope | **One milestone,** the owner's word. Left out is only what rests on something reflux has put off or not built yet ("Not in M13"). | Newton and dynamics share the units' derivatives, steps 1 to 4. |
| D2 | What "all at once" means | **Newton on the tears and the specs,** units calculated in order, derivatives carried through by the chain rule. `design.md`'s sketch is replaced. | The probe, above. Phases stay the flash's business, every unit keeps its `calculate`, and each block's system is small and dense. |
| D3 | IPOPT | **Not used.** The roadmap's B6 is amended. Look again if a problem has hundreds of free variables, as optimising a start-up over time would. It would then be loaded at run time if the user has it, never shipped. | "Does it need IPOPT?", above. |
| D4 | KLU and general sparse matrices | **Not used.** B3 moves to whichever milestone brings pumparounds and side strippers. | The tear systems have 3 to 8 unknowns, and columns have their block solver. |
| D5 | A unit's derivatives | An optional interface beside `calculate`, as `Warm` is: each outlet's flows, P and total enthalpy, and each energy stream, by each inlet's. A unit without it is differenced alone, with an error estimate. | Python units and later families work from their first day. |
| D6 | The variables | Flows, P and **total** enthalpy F·h in the derivatives. The solver's tears stay flows, P and molar h. | F·h makes mixing and splitting linear, and is defined for an empty stream. |
| D7 | A phase at its edge | Derivatives follow the phases a stream has: a drum's liquid stays saturated as it moves. Where a unit's own flash is at an edge, the result is marked one-sided. | It's true for a stream leaving a drum, and honest elsewhere (criterion 8). |
| D8 | Derivatives by an input | Exact for the common keys (T, P, ΔP, duty, flows, fractions, efficiency, reflux), by differences of the one unit for the rest. | A list held by a test, so a new key can't be missed silently. |
| D9 | The default method | **Stays Wegstein.** `method = "newton"` is new. A Wegstein too slow for its passes hands over to Newton, not Broyden. **Amended in step 5, approved on 2026-12-28:** and if Newton fails there, Broyden goes on, as before. | No golden moves. Changing the default can follow once Newton has a record. |
| D10 | When Newton fails | Its step is halved while a unit refuses or the residual grows. If it still fails, today's methods run from the start, and the report says which one solved it. **Amended in step 5, approved on 2026-12-28:** a step may leave the residual up to twice as large, since one round a phase's edge raises it once before the next lowers it, and six steps that don't halve the least so far end it. | An answer that was found before must still be found. |
| D11 | Sensitivities | Studies use the exact ones. The report gives each derivative's source, exact or differences, and an error estimate for differences only. **Amended in step 7, approved on 2026-12-28:** where an input moves one of two inlets at a mixer's lowest pressure and not the other, or an empty stream's state is asked for, there's no exact one, and M8's differences of the whole flowsheet stand in, one-sided at a corner. | Criterion 4. |
| D12 | Optimisation | `numeric.sqp`, with exact gradients. The path stays feasible, each evaluation a solved flowsheet. The infeasible path, tears as the optimiser's own unknowns, is built only if step 8 measures it at half the time or less. **Settled in step 8, approved on 2026-12-28:** it takes 0.57 to 1.15 of the time on four cases, so it isn't built. | With Newton, a warm solve is one or two iterations, so there may be little left to save. |
| D13 | Reconciliation | `[reconcile.NAME]`: measured values, each with its standard deviation, and the inputs free to move. It minimises Σ((model − measured)/σ)² by `numeric.least_squares`, which gains bounds. It reports each measurement's adjustment, each input's interval, a test on the whole and one on each instrument. **Amended in step 0:** a measurement can be left out by `use = false`, staying in the file, and the report still says what it should have read. The test on each instrument shares its 5% among them all (Mah and Tamhane's), and names the worst alone. **Amended in step 10:** an input's limits are `least` and `most`, each optional, and one a limit holds has no interval; several instruments are named where the readings can't tell them apart; readings that check nothing are "unchecked"; an error in % is refused for a pure number. | It's a fit whose data is one plant state, so it reuses M8's. |
| D14 | Formats | File format 10 (`method = "newton"`, `[reconcile.NAME]`, and dynamics' tables, D18 to D22). Study report format 2, and a dynamic report of its own, format 1. Report format 9 if step 5 adds the method that solved a block. ABI 2 stays, with new functions. | Each changes what a reader must know. |
| D15 | Python units | `reflux.Unit` may define `jacobian`, from JAX for example. It's checked against differences the first time it's used. **Amended in step 16:** a duty's row and a parameter's column may be left out, and are then differenced; a wrong one fails Newton with the entry named, while a study goes on by differences and its note says why. | Promised by M10b. A wrong one would otherwise only look like slow convergence. |
| D16 | Before 1.0 or after | **Before.** The owner's draft "path to 1.0" put M13 after it, and changes if this is approved. | It's being done now, and 1.0's promise about the file format is better made once dynamics' tables are in it. |
| D17 | How a vessel is solved | **Ordinary differential equations** in its moles and energy, by `numeric.rodas4` with exact derivatives. T and P come from Newton started at the last instant's answer. **Amended in step 0:** Newton's unknowns are each phase's own amounts, T and ln P, not T and P alone. A phase that runs out is dropped, and one that's due is found by testing each phase's stability, not by a PT flash. If that fails, the integrator takes a shorter step. No SUNDIALS: the roadmap's B5 and J3 are amended. | The probe. `rodas4` halves a step when an evaluation fails, so a near enough start can always be had. |
| D18 | What holds material | A flash drum given a volume, a new `tank`, and a CSTR, which has one already. **Closed:** the volume is fixed and P is found. **Open:** P is fixed and the level moves. Level comes from a cylinder, upright or lying, with flat ends. **Amended in steps 11 to 14:** a drum may also be held at its P by its vapour (`pressure = "held"`), and a CSTR's volume by what leaves it; a tank is the open one. A drum's level left out is half, or 0 where the steady answer has no liquid. An outlet closes smoothly over the last ten-thousandth of the volume its phase has. | A drum without a volume is what it is today, so no flowsheet changes. |
| D19 | Everything else in a run | Calculated afresh at each instant, as if it settled at once. The report names these units. **A column is refused:** its trays hold minutes of liquid, so settling at once would be wrong and look right. | Heaters, valves and pumps settle in seconds. Trays with holdup are a milestone's work of their own. |
| D20 | What sets a flow | On each path between two vessels, or a vessel and the outside, one thing: a valve by its opening and the pressures (IEC 60534's equations, liquid and gas, choked or not), or a flow given. Two, or none, is refused with the path named. A valve given no size gets the one that passes the steady flow at its opening. **Amended in step 0:** a liquid leaving a drum is at its bubble point, so its valve chokes at a small pressure drop. The report says when a valve is choked. **Amended in step 12:** a feed's flow gives way to a valve on its path; nothing flows backwards; an equal-percentage valve shuts at 0. | It keeps the problem to ordinary differential equations, and a solved flowsheet can be run in time without looking up a valve's Kv. |
| D21 | Controllers | `[controller.NAME]`: PID in the ISA standard form, reading any variable an expression can name (`drum.level`) and moving any number the file gives (`unit.outlet.opening`). Limits with anti-windup; the derivative acts on the measurement. **Amended in step 0:** its gain has no unit, as in the standard, so a controller needs its instrument's `range`, 0 to 50 bar for one. **Amended in step 13:** it starts from the file's value whatever its error is, with no jump, and hears what depends on the flows through a lag, 1 s unless given. | M8's names and keys, already checked and documented. |
| D22 | A run | `[dynamic.NAME]`: how long, what to record, and what changes when, by step or ramp. It starts from the steady solution, or from a vessel's given T, P and level. The integrator stops at each scheduled change and starts afresh. **Amended in steps 12 and 15:** a T or P a vessel is held at can't jump, only ramp. A run that can't go on keeps what it has, says when and why, and exits 1. | Stepping over a sudden change is the one way an adaptive integrator misses it. |
| D23 | Three phases in a vessel | **Kept** (settled in step 0). D17's unknowns follow three phases of two compounds, through one vanishing and coming back. | Two compounds in three phases have one P for each T, so T and P can't be the unknowns there; the phases' own amounts can. |

## Steps

| Bundle | Steps | Ends with |
|---|---|---|
| A | 0 | Spikes and two mockups, for the owner |
| B | 1 to 4 | Every unit's derivatives |
| C | 5 to 8 | Newton, specs, sensitivities, optimisation; a full tcc check |
| D | 9 to 10 | Reconciliation |
| E | 11 to 15 | Dynamics; a full tcc check with step 16's |
| F | 16 to 19 | Python, the application, speed, the release; a full tcc check if V changed |

B changes no answer, since nothing uses the derivatives until C.

0. **Spikes — done** (2026-12-27; "Step 0, written up", below). Six questions, each
   with a number:
   - what exact derivatives cost beside the flash they come from;
   - the reference flowsheet by the chain rule, against the probe's counts;
   - a PFR's derivatives, integrated or differenced;
   - what an edge does to Newton: a drum made to lose its vapour on the way;
   - the best unknowns for a vessel's state, on what the probe found hard: a
     narrow-boiling NRTL mixture, a pure compound boiling, a vessel nearly full of
     liquid, a CPA split, and three phases (D23);
   - what DWSIM's dynamic separator does, run from a script.

   And two mockups: the reconciliation's form, and a dynamic run (a vessel's and a
   controller's forms, controllers on the diagram, the plots against time). Any
   decision these change goes back to the owner before bundle B.
1. **The flash's derivatives — done:** PT, PH, PS and the vapour-fraction flashes, for one,
   two and three phases and a pure compound at saturation.
2. **M4's units — done,** the decanter, the heat exchanger and the shortcut column.
3. **Columns and reactors — done,** from the Jacobians they solve with. A PFR's are
   integrated along its steps, with φ and Z's own derivatives added to the rates'
   (step 0).
4. **Derivatives by inputs — done** (D8), and units differenced alone (D5).
5. **Newton on the tears — done** (D9, D10), and the handover from Wegstein. Every
   golden and example, and seeded recycles with gains near 1.
6. **Specifications — done,** in the same system.
7. **Sensitivities — done,** for studies.
8. **Optimisation — done,** with exact gradients, and D12's measurement.
9. **Reconciliation — done:** bounds in `least_squares`, the tests on the residuals,
   the closed-form and SciPy references.
10. **Its table, report and command — done,** `reflux reconcile`.
11. **A vessel's state — done** (D17, D18): T and P from what it holds, closed and open,
    with exact derivatives, and its level.
12. **The run — done:** a new `dynamics` module, valves by pressure (D20), scheduled
    changes, output at even times, and the balance over the whole run.
13. **Controllers — done** (D21).
14. **The CSTR as a vessel — done,** its reactions going on as its contents change.
15. **Its tables, report and command — done,** `reflux dynamic`, and the references:
    the paper, the closed forms, DWSIM's separator with each difference explained.
16. **The C API and Python — done** (D15), reconciliation and dynamic runs included.
17. **The application — done:** both forms, controllers on the diagram, the plots against
    time, the solver's method, the derivatives' source in a study.
18. **Speed — done,** against DWSIM by its own forms (criterion 14).
19. **The release, the docs and the exit review — done,** but for the entry's date and the tag,
    which wait for the owner's word.

## Step 0, written up

Done on 2026-12-27, in `spike/m13/`: a shared module, `phasediff`, and a program for
each question. Nothing of reflux's own changed. Times are optimised builds' (gcc
`-O2`) on a laptop doing other work, so read them as sizes.

**Every idea the plan rests on holds.** Newton keeps the probe's counts when it's
done by the chain rule. Four decisions are amended and one is settled, each marked in
the table above.

### What a flash's derivatives cost

One square linear system gives them for every flash. Its unknowns are each phase's
amounts, T and ln P. Its rows are the equal fugacities, the component balances, and the
two things the flash was given (T, P, H, S, V, U or the vapour fraction). The flash's
answer is the solution, so one factorisation gives every derivative.

| Flash | Derivatives' cost, of the flash's own |
|---|---:|
| Peng–Robinson, 5 components, one phase, PT | 12% (52 µs of 425) |
| The same in two phases, PT | 8–10% |
| PH and PS, one phase or two | 3–5% |
| Three phases | 0.4–5% |
| NRTL liquid, PT | 57% (its flash is only 205 µs) |
| NRTL split, PT; PH and PS | 26%; about 10% |
| CPA | 0.4–1% |

They agree with differences of the flash itself to between 1e-10 and 2e-7. By PH it's
5e-6 to 6e-5, which is the flash's own rounding, not theirs.

### The recycles by the chain rule

`spike/m13/chain`, on every flowsheet with a recycle that isn't a near copy of
another:

| Flowsheet | Passes today | Newton's iterations | Today, ms | Newton, ms |
|---|---:|---:|---:|---:|
| Ammonia loop | 67 | 2 | 579 | 97 |
| `every_unit` | 14 | 2 | 510 | 279 |
| Water–butanol, two columns | 11 | 2 | 389 | 1,614 |
| `interlocking` | 5 | 2 | 136 | 144 |
| `reference` | 4 | 1 | 228 | 117 |
| `saturated_loop` | 4 | 1 | 11 | 3 |
| `cat1` | 1 | 0 | 23 | 42 |

- Each answer is today's: flows within 1e-10, the ammonia loop's within 5e-8, as in
  the probe. On the small loops the time is about level; the gain is on the slow ones.
- **Where a unit's derivatives are exact they cost about 1 ms in all.** The butanol
  plant is slower because its decanter and columns were differenced here, 1.1 s of
  its 1.6. Steps 2 and 3 give theirs exactly.
- **A mixer needs a rule.** It takes its lowest inlet's pressure. With two inlets at
  that pressure, one of them the recycle, the ammonia loop would close at any pressure
  and its matrix was singular. The mixer now follows the inlet that moves least.

### An edge on the way

With a drum at a given temperature, a sweep never needed more than one iteration. So
the reference flowsheet's cooler was given a duty instead (`spike/m13/edge.toml`), and
the recycle then carries the drum over its phase edges. From −2,200 to +200 kW:

- Newton took 2 to 5 iterations everywhere, with at most one halved step, where
  today's method takes 6 to 17 passes.
- Crossing an edge cost it 4 or 5 instead of 2 or 3. Right beside one, in 2 kW steps,
  it was no worse.
- Below −2,300 kW both methods fail, with the same reason: three liquids at 39.5 K.

### A PFR's derivatives

**Integrate them.** The derivatives' own equations are followed along the steps the
solver already took, by Radau IIA with three stages.

| On the owner's reformer, isothermal | Error |
|---|---:|
| Integrated, 3 stages | 3e-9 |
| Integrated, 2 stages | 6e-7 |
| The best of three difference steps | 2e-7 |
| The other two | 2e-6, 6e-6 |

- **It costs a third to a seventh of what differences do.** Counted in solves of the
  reactor, 3 to 8 against 17 to 50: the laptop's speed moved fourfold between runs, so
  only the ratio is steady. An adiabatic reactor's costs less than one solve, against
  5 or more, since each of its own steps costs more.
- **Adiabatic it's as good:** 1e-8 off, against 1e-5 for differences.
- **The rates' Jacobian leaves something out today.** `reactors.Source.derivs` holds φ
  and Z still as the state moves. That's right for steering an integrator's steps, but
  it leaves these derivatives up to 9e-5 off at 1 atm. Step 3 adds the missing terms.
  Taking that Jacobian by differences instead isn't enough: it's half wrong where a
  flow is zero.

### A vessel's state

**Newton on each phase's amounts, T and ln P** settled every hard case, from 0.1, 1 and
10 K away, in 2 to 6 iterations and mostly without a flash. Newton on T and P, the
probe's way, failed on three of the six and was slower on all:

| Case | Amounts, T and ln P | T and P |
|---|---|---|
| NRTL, narrow boiling | 3–6 iterations, 0.4 ms | 6 to 7 ms; fails from 10 K |
| Pure propane boiling | 2–4, 0.1 ms | fails from any distance |
| Nearly full of liquid | 3–6, 0.3 ms | 4 to 6 ms; fails from 10 K |
| Full of liquid | 2–4, 0.2 ms | 1 to 2 ms |
| CPA split | 3–5, 4 ms | 0.4 to 1.1 s |
| Three phases, three compounds | 3–6, 0.3 to 1.7 ms | 10 to 16 ms |

Then through time:

- **The paper's Example 4** to 330 min takes 21 steps, 27 flashes and 0.6 s, on the
  plain build the probe used. The probe took 121 steps, 3,445 flashes and 10 s.
  Optimised it's 67 ms, and all 1,257 min take 131. Its highest pressure is
  0.5157 MPa against the paper's 0.5155.
- **Example 2** loses its liquid at about 435 min (the paper: about 439).
- **A closed vessel that fills with liquid,** a risk below, isn't one. Heated until its
  vapour was gone, its pressure went from 7 to 192 bar in 24 steps, none rejected.
  Cooled again, the vapour came back.
- **Two compounds in three phases (D23)** work: water and 1-butanol, heated until the
  organic liquid had gone and cooled until it returned, retraced the same states to
  1e-6 K. A phase that's due is found by testing each phase's stability. A PT flash
  can't find it, since there T and P don't say how much of each phase there is.

A drum with gas and liquid valves and two controllers (`vessel separator`) tried D20 to
D22 together. Started steady, it stayed steady until its set point moved. Thirty minutes
with two changes took 54 steps and 214 ms, and a tolerance a hundred times tighter ended
at the same state to 2e-5 bar. It amended two decisions:

- **D20:** the liquid leaving a drum is at its bubble point, so its valve is choked
  almost always. That's IEC's equation and not a fault, and the report should say so.
- **D21:** the standard's gain has no unit, so a controller must know its instrument's
  range.

### DWSIM's separator

Its separator sample runs from a script, so step 15 has its reference
(`spike/m13/dwsim_dynamics.py`). It's a 1 m³ vessel with a gas and a liquid valve sized
by Kv, a pressure and a level controller, and two changes of the pressure's set point.

- **It starts from a saved state,** not a steady one: 394 K on a feed at 273 K. In six
  minutes it cools to 367 K. Its pressure falls from 2.79 to 2.11 bar until the set point
  goes to 5 bar at 3 min, then climbs by 0.12 bar a step with the gas valve shut.
- **It steps by 5 s whatever the error,** and a step took 4.7 s here on average, so it
  runs at about the speed of the process: 342 s for 360. Its window's drawing isn't in
  that.
- **A run can't be long.** Each step leaves windows behind, and a run of 16 minutes ran
  out of Windows' handles before its end. Step 15 compares the first ten minutes or
  less, from the same saved state.

### The mockups

In `reflux-extras/m13-forms`, outside the repository as M15's were, with a README of
choices to check. Approved on 2026-12-27. What they add to the plan:

- a reading can be left out of a reconciliation and stay in the file (D13);
- a run's setup lists what sets each flow, and offers a valve or a given flow where
  nothing does (D20);
- one time cursor moves a run's plots, its results and the stream table together;
- the tree gains Controllers, Reconciliations and Dynamic runs, and the palette a
  controller.

The reconciliation's numbers are real, reflux with SciPy's least squares. A reading
made 6.5σ wrong was found, 7.8 standard errors out. It pulled a good one past the limit
with it (4.0 against 2.73), so instruments are left out one at a time.

### Found besides

- `flash.pvf` doesn't converge on a Peng–Robinson mixture in three phases
  (`docs/deferred.md`).
- V writes C that doesn't build for a type test inside a `match` branch shared by two
  types (`docs/v-for-go.md`).
- Under gcc a spike takes 3 to 6 minutes to build, under tcc 25 s.

## Steps 1 to 4, written up: every unit's derivatives

Built together, 2026-12-27 to 2026-12-28. Nothing uses them yet, so no answer moves.
The formulas are in `design.md`, "The units' derivatives (M13)".

### Step 1: the flash's — done

`flash/derivs.v`: `FlashResult.tangents`, for any two of T, P, H, S, V, U and the
vapour fraction held, in one phase, two or three, and a pure compound boiling; and
`FlashResult.edge`, why they're one side's alone.

- **One system for every flash,** as step 0 found, solved for a mole of feed.
- **A component that isn't there** gets a row of its own, how a first trace is shared.
  Its entropy's slope is infinite, so a held entropy refuses it.
- **Two models needed to say more.** IF97's saturation line isn't where its two phases'
  Gibbs energies meet, so it gives its own slope (`saturation_slope`). A γ–φ liquid
  without Poynting's term has a volume its fugacities don't feel (`OwnVolumes`), so
  H and S don't move with P.
- **Checked** against differences of the flash itself on every family of model, and on
  what moves being conserved: `flash/derivs_test.v`.

### Step 2: the simple units, the exchanger, the shortcut column — done

`flowsheet/tangents.v`, `exchanger_tangents.v`, `columns/shortcut_tangents.v`. A stream's
`Tangent` is each flow, P and F·h, a column for each thing that moves.

- **A machine's isentropic enthalpy** needs no flash's derivatives: dH = T·dS + V·dP +
  Σ μ·dn holds whatever the phases.
- **The exchanger** differentiates the equation its duty was found from, over the same
  points of the same curves. A bubble or dew point moves along the duty.
- **An empty inlet** has derivatives: what the unit makes of a stream of what begins to
  flow.
- **Checked** by `flowsheet/tangentcheck`, the tests' own module: each unit against
  differences of it alone, by every inlet's flows, P and enthalpy and by every number
  its table holds; and its outlets' derivatives adding up to its inlets'.

### Step 3: columns and reactors — done

`columns/tangents.v`, `reactors/tangents.v`, `reactors/pfr_tangents.v`,
`equilibrium/tangents.v`, and `Wilke.slopes` for Ergun's drop.

- **A column's** come from the Jacobian it's solved with, by one more solve for each
  column of what moves. `newton.v`'s step was split into factorising and solving for
  it, the same arithmetic.
- **A component no feed has** is given a trace of 1e-60, which moves no other bit.
- **The CSTR and the PFR** are solved in how far each reaction has gone, so the elements
  are conserved to rounding.
- **The PFR's** are followed along its own steps by Radau IIA, as step 0 chose, with φ
  and Z's own derivatives in the rates.

### Step 4: by inputs, and units differenced alone — done

`flowsheet/chain.v`, `differences.v`: `Loaded.unit_tangents` and `feed_tangent`.

- **Every number a built-in unit's table holds is exact,** more than D8 asked. Only a
  Python unit's parameters are differenced. `flowsheet/tangentcheck/inputs_test.v` holds
  the list against what each type's maker reads, so a new key fails until it's one or
  the other.
- **A unit with none of its own** is differenced alone, says so, and keeps each
  derivative's error estimate. So is a unit at an answer where it has none
  (`NotExact`): a shortcut column as a component begins to be in its feed, a Gibbs
  reactor as an element does.
- **Near an edge** a difference keeps to the side with the phases there are, and says
  which.

### How well they agree

The largest gap between an exact derivative and the unit's differences, each over the
size of what moves and what it moves. The gap is the differences' own error: every one
is within its estimate.

| Units | Gap | Conserved to |
|---|---:|---:|
| The simple units and their inputs | ≤ 2.7e-7 | 4.1e-16 |
| — after a PH flash, whose own noise it is | 1.5e-4 | 4.1e-16 |
| The heat exchanger | 6.9e-8 | exact |
| A γ–φ liquid with no Poynting term | 3.7e-6 | 4.1e-16 |
| Feeds, by state, flow and fractions | 4.6e-8 | — |
| The shortcut column | 1.5e-8 | exact |
| The column: a depropanizer, an absorber, NRTL | 2.4e-7, 4.8e-7, 6.9e-8 | 7.0e-14 |
| Conversion, Gibbs, equilibrium | 1.4e-8, 8.2e-7, 4.1e-8 | 6.6e-15 |
| CSTR, and in a dense gas | 9.3e-9, 9.3e-6 | 6.6e-15 |
| PFR: isothermal, adiabatic, with Ergun's drop; in a dense gas | 3.6e-8, 9.9e-8, 1.8e-8; 5.3e-6 | 6.6e-15 |
| The flash alone: P and T, P and H, any other pair | 2.1e-7, 2.5e-8, 2.5e-9 | — |

### What was found

- A held entropy with a component not there yet has no derivative: its slope is −ln of
  nothing. Every other pair has one.
- A rate with the square root of a pressure that's 0 at the inlet, hydrogen in a feed
  without any, can't be started by the CSTR or the PFR at all, derivatives or not
  (`docs/deferred.md`).
- What a unit does with a feed's fractions doesn't depend on what they sum to, and
  neither do their derivatives: one term was found to be nothing, and went.
- In V, `it` inside an array's `init:` is the array's index, an `any`'s or a `map`'s own
  `it` too, and the C doesn't build (`docs/v-for-go.md`).

### Planted mistakes

252, in scratch copies: 229 caught at once, 19 after tests were added, and 4 whose code
went. Those were two checks for infinite derivatives in the reactors, now one for every
unit; a term of Wilke's rule that is always 0; and the sum of a feed's fractions, above.
The tests added were for what only happens at an edge or in an unusual setting: two
inlets at one pressure, an empty inlet that would set it, a drum's flash in three phases
together, an approach met at two places at once, a difference that can only go one way,
and a column's specification that names a draw whose rate is given.

## Steps 5 to 8, written up: Newton, and what its matrix gives

Built together, 2026-12-28. The formulas are in `design.md`, "Solving everything at once
(M13)". The default method's answers don't move: the nineteen golden reports changed in
their format's number and two new fields alone.

### Step 5: Newton on the tears — done

`flowsheet/newton.v` and `carry.v`: `method = "newton"`, file format 10. Each step's matrix
is the units' derivatives, carried through them in the order they're calculated.

- **Passes at a tolerance of 1e-12,** each calculating every unit in the loop once:

| Flowsheet | Newton | By default |
|---|---:|---:|
| The ammonia loop | 5 | 52 |
| A column in a recycle (butanol) | 4 | 13 |
| Reference, on DWSIM's constants, interlocking, every unit | 4 | 5 |
| Saturated loop | 3 | 4 |
| CAT 1 and the fuel cell, whose recycle's flow is given | 1 | 1 |

- **Its last steps fall quadratically:** the ammonia loop's residuals are 1.42, 0.296,
  2.6e-3, 9.9e-10 and 6.0e-15.
- **A hundred seeded recycles** with purges from 10% to 0.1%: 87 are solved by either
  method, in 12 passes on average by Newton and 54 by default, where 77 of the 87 are now
  finished by Newton at the handover. Before M13 the default solved 49. The thirteen that
  aren't are all cooled by a fixed duty with a purge under 1% (`docs/deferred.md`).
- **The report says who finished** (report format 9): `solved_by` and `iterations`.
- **The whole's balance** (M4's D8, as amended) allows for the energy each unit was found to be off by. A loop
  purging a thousandth carries a thousand times its feed, and was refused for its units'
  own rounding. The moles have no such allowance: with one, a planted leak got through.

### Step 6: specifications — done

A spec's value is one more unknown, and its row its equation's gradient. Evaluations of the
block, to M8's answers:

| Specification | Newton | M8's |
|---|---:|---:|
| A heater's duty | 6 | 8 |
| A feed's flow | 3 | 10 |
| A PFR's volume for a conversion | 6 | 11 |
| A column's reflux ratio for a purity | 6 | 10 |
| — with the column in a recycle | 5 | 22 |
| Two at once in a block | 7 | 10 |
| One in a recycle, two in a recycle | 7, 7 | 30, 13 |
| A target of zero | 7 | 3 |

### Step 7: sensitivities — done

`flowsheet/slopes.v`: `Loaded.slopes`, any expression's derivatives by any of the file's
inputs, from a solution as it stands. Studies use it (study report format 2), and the CSV
has each derivative's source.

- **Against M8's closed forms,** the error of the exact one and of the differences: a PFR
  1.1e-12 and 1.7e-10; a heater 2.6e-16 and 8.3e-12; with a spec met 1.4e-16 and 1.2e-8.
  Nothing is solved for them, where the differences took five solves an input.
- **Every flowsheet of the test data and the examples,** 49 of them, by every number that
  can be varied: 7,893 derivatives within 3.4e-8 of the differences', all exact. 706 more
  were left to the differences: 76 of the state of a stream with no flow, 630 behind two
  equal pressures of which one is moved (D11 as amended).
- **A unit differenced alone** inside a recycle has its error carried through the loop: the
  estimate always covers the true error, and is never over 0.4% of the value.
- **At an edge** the note names the unit and what's appearing, on every derivative that
  comes after it. The differences now look for one too, and keep to one side.

### Step 8: optimisation — done

`numeric.sqp` unchanged, on exact gradients. The optima and multipliers are M8's.

| Optimisation | Solves | M8's |
|---|---:|---:|
| Series reactions: inside the bounds, on a bound, a constraint, an equality | 10, 12, 12, 7 | 45, 112, 52, 37 |
| A pump's efficiency at its bound | 3 | 13 |
| Three inputs of the reference flowsheet | 14 | 194 |
| Two inputs of the ammonia loop | 10 | 90 |

The last two took 9.8 s and 21.3 s, and now take 0.84 s and 2.6 s; the ammonia loop with
`method = "newton"` 0.16 s.

**The infeasible path** (D12), written as a probe with the tears as the optimiser's
unknowns, against the feasible one, both on Newton:

| Case | Feasible | Infeasible | Ratio |
|---|---:|---:|---:|
| The ammonia loop, three inputs | 118 ms | 135 ms | 1.15 |
| The ammonia loop, two inputs | 162 ms | 117 ms | 0.72 |
| Reference, three inputs | 506 ms | 288 ms | 0.57 |
| Reference, one input | 321 ms | 223 ms | 0.69 |

None is at half, and its answers are a hundred times looser. It isn't built.

### A fault found, in every release since v0.4.0

A mixer's outlet is at the lowest of its inlets' pressures, so a recycle that sets no
pressure of its own closes at any pressure below its feed's. A solve that begins with a
stream in the recycle could stay at the wrong one, and say nothing:

- a study by `method = "direct"` that raises a feed's pressure kept the first point's: the
  ammonia loop at 200 and 250 bar gave its answer at 150;
- a spec that varies such a feed's pressure was refused as out of reach, or with
  `"broyden"` met at the wrong value, 7.5 bar for 6.2;
- a recycle behind a pump, inside another recycle, was solved at the feed's 10 bar and not
  the pump's 20, by every method, from the start.

`flowsheet/raise.v` puts it right: a recycle that comes back lowest is probed, and raised
if nothing in it sets its pressure. No golden and no example had it. Newton on a study's
or an optimiser's next point, which found a singular matrix there and fell back, is 2.3
times faster on the ammonia loop's optimisation.

A second, smaller one, in Newton alone and never released: a recycle that dries up kept
its old enthalpy, so Newton never saw it close, and the default method finished it. It now
takes the state it last came back in.

### Speed

Every flowsheet of the test data and the examples that solves, 49 of them, by its own
method on `main` and on this branch, in turns. Of the eleven furthest apart, timed again
fourteen times, ten are within 5% by their medians. `every_unit` takes 8% more: it starts
from an estimate, and one pass now looks for a recycle that holds its own pressure.
Criterion 14's 10% holds so far.

### Planted mistakes

113, in scratch copies: 99 caught, 39 of them only after tests were added, 9 whose code
went, and 5 explained.

- **What went** did nothing the rest didn't: Newton's own count of evaluations at a spec's
  bound, a second limit on its passes, a check for a pressure below 0 and one for a pure
  compound boiling; the tears' states kept apart at a solution; and three small ones.
- **What's explained** changes the cost or a fallback's start, and never an answer: how near
  two pressures are called the same, and that a recycle whose pressure is still moving isn't
  probed; that Broyden starts from where Wegstein stopped, and a spec from its file's
  value, after Newton has failed; and that Newton isn't tried twice in one block.
- **The tests added** are for a recycle's pressure in its odder forms (two tears, one beside
  an empty stream, past a mixer held lower, a unit that refuses the probe), a drum on another
  model inside a recycle, where an edge's note goes, and differences taken about the point's
  own value and inside a bound. One of them found the dried-up recycle above.

### Checks

The full tcc check, on a clean copy (2026-12-28): 231 test files in 65 minutes. 229 passed,
and two that held a report's old format number passed alone once corrected, as did the
build and the smoke runs by hand. Newton's start of a step was simplified during it, and
every test that uses Newton passed again after. The eighteen lessons are right on this
branch, and the 272 Python tests pass against the library built from it.

## Steps 9 and 10, written up: reconciliation

Built together, 2026-12-28. The formulas are in `design.md`, "Reconciling a flowsheet" and
"Least squares"; the table in `flowsheet-format.md`, the report in `report-format.md`.

### Step 9: the least squares and the tests — done

- **`numeric.least_squares` takes bounds,** each step the best within them (Stark and
  Parker's method inside Kanzow, Yamashita and Fukushima's), and a second way to be done,
  for residuals that can all reach zero. A problem with neither keeps its bits.
  - Its step within a box against every combination of stops, 400 seeded problems.
  - Bard's, Kowalik and Osborne's and Rosenbrock's functions within bounds that hold none,
    one or two of their parameters, ten cases, against SciPy and mpmath.
- **It names what the data can't settle:** the parameter, and those it can't be told from.
- **`numeric.leverages` and `chi_squared_quantile`,** the latter to 1e-14 of mpmath's or its
  conditioning.
- **`study/reconcile.v`:** every evaluation a solve at 1e-12 from the last, its derivatives
  exact.

| Case | Against | Furthest off, in standard errors | Solves |
|---|---|---:|---:|
| A bypass, seven sets of readings | Lagrange's equations at 50 digits | 1.2e-8 | 4 to 5 |
| A PFR, two sets | its closed form, by SciPy and mpmath | 5.4e-8 | 5 to 6 |
| The reference flowsheet, three sets | SciPy on reflux's solves | 1.2e-7 | 5 to 6, SciPy's 25 to 31 |

- **False alarms,** over 100,000 sets of honest readings of the bypass: the sum of squares
  5.05%, a single instrument 4.49%, either 6.27%, where each claims 5%. **A bad one,** eight
  of its errors out, is the one named in 98.9%, and another in 1.0%. Forty sets go through
  the flowsheet too, and give what the hundred thousand's formulas do.
- **The reconciled flowsheet closes every balance:** each component's, worked out in the
  test, and the file solved afresh at the answer reads the same.

### Step 10: the table, the report and the command — done

`[reconcile.NAME]` (`flowsheet/reconcile.v`), report format 1 (`study/reconcile_report.v`) and
`reflux reconcile FILE [NAME] [--json OUT] [--csv OUT]`. What D13 left open:

- **Limits are `least` and `most`,** each optional, where a spec and an optimisation have
  `between`: most inputs need none. An input a limit holds has no interval, and says so.
- **An error may be a percentage of the reading,** but not a pure number's: 2 % of a mole
  fraction could be of it or of the whole.
- **"Unchecked" is an answer of its own:** with only as many readings as inputs nothing checks
  them, and one reading that nothing else checks says so beside it.
- **Several instruments are named where the readings can't tell them apart.** Three meters
  round one balance are always equally far out. D13 has the worst alone named.
- **It exits 0 when the readings disagree,** since that's an answer. The report's `status`
  says which.
- **What can't be settled is refused with what to do,** as `the readings can't tell
  feed.f1.flow and unit.split.flows.f2 apart`.

A rename in the application reaches a reconciliation's readings and inputs; its form is
step 17's.

### What was found

- A stop asked for part-way went on trying shorter steps, a dozen of them, before it was
  heard. `numeric.Halt` ends the least squares at once.
- Where no step's flowsheet could be solved, the reason given was that the readings were
  noisy. It now gives the flowsheet's own.
- The bounded step had a guard against freeing a bound that stops at once. It was wrong in 1
  problem in 2,500: an input came back held at a limit it should have left. The mistakes below
  found it, a probe of 1,500,000 random problems showed the step needs no guard, and it's gone.

### Planted mistakes and checks

142 planted: 88 caught, 43 more after tests were added or tightened, 6 whose code went (that
guard, the threshold beside it, a choice of value at a bound, and the χ² quantile's lower
bracket), and 5 explained. The five change the way to the answer and never the answer:

- how far a stopped step moves the other inputs;
- which of several bounds is freed first (two of them);
- the bounds in the test that judges a step too small for Σr² to show its fall, since the
  answer's own test comes after it;
- how fast the χ² quantile's bracket grows.

The full tcc check passed on 2026-12-28: 234 test files in 93 minutes, fmt, vet, the build and
the smoke runs, on a clean copy of the tree as it was before step 11. The Python tests passed
there too (272), and `tools/gen_m13_reconcile.py` writes its file again byte for byte.

## Steps 11 to 15, written up: a flowsheet through time

Built together, 2026-12-28. The equations are in `design.md`, "Runs through time"; the tables
in `flowsheet-format.md`, the report in `report-format.md`.

### Step 11: a vessel's state — done

- **`flash/holding.v`:** a state from amounts and two of T, H or U with P or V, by Newton from
  the state before, on the same matrix a flash's derivatives solve with. A phase that runs
  out goes; one that's due is found by the stability test and given a hundredth of what
  there is.
- **300 random mixtures,** each from another up to 15 K and 25% of P away, held at U and V and
  at H and P: 600 of 600 found, 178 of them split, in at most 10 steps, each checked from
  scratch. From hundreds of kelvins away, 166 of 200 are found and the rest refused, none
  answered wrongly.
- **Phases that go and come back,** three of two compounds among them (D23), end where they
  began.
- **Levels** (`dynamics/level.v`), a lying cylinder's against its circle's integral.

### Step 12: the run — done

- **The `dynamics` module:** each vessel's amounts and energy by `rodas4`, everything between
  them calculated afresh at each instant by the units' own `calculate` (`flowsheet/passing.v`),
  with an exact Jacobian carried through them.
- **Valves by IEC 60534-2-1** (`dynamics/valve.v`), a tank's under its liquid's weight.
- **One thing sets each flow** (`dynamics/network.v`), or the run is refused with the path
  named and the keys that would set it.

The Jacobian against central differences, over each row's largest, on twenty flowsheets:

| Flowsheet | Furthest off |
|---|---:|
| a drum with two valves; kept at its T; held at its P; both | 3.4e-9; 4.5e-9; 8.8e-8; 1.4e-8 |
| two in a row with a heater between; one held at its P fed by the other | 6.6e-8; 1.2e-8 |
| two controllers | 7.7e-10 |
| a tank kept at its T; heated; each as its P changes | 2.8e-8; 1.5e-10; 1.5e-9; 7.2e-9 |
| a drum as its T, P, flows and feed change | 4.6e-8 |
| fed through a valve; choked on a liquid that isn't boiling | 1.4e-8; 1.3e-7 |
| within the last of its liquid; of its vapour; by flows given | 2.3e-7; 5.2e-8; 2.3e-7 |
| a stirred reactor: at its P; at its T; let out by a valve | 1.2e-9; 1.6e-9; 5.4e-10 |

Its closed forms (criterion 9):

| Case | Furthest off |
|---|---:|
| a tank draining by its own weight; one lying down | 5.5e-7; 1.7e-8 |
| a vessel filled with an ideal gas | 8.3e-8 |
| a stirred reactor starting up | 7.0e-7 |
| a PID on a level, by the matrix exponential | 3.1e-9 |

The error falls with the tolerance: 4.9e-4, 7.2e-6 and 3.3e-7 at 1e-3, 1e-5 and 1e-7. Steady
stays steady to 1e-9, and a step ends at the steady solver's answer to 1e-6 (criterion 11).

### Step 13: controllers — done

`[controller.NAME]`, the ISA standard's PID. It doesn't wind up: held shut for twenty minutes,
it opens at once when its set point falls below its reading.

### Step 14: the CSTR as a vessel — done

What it holds reacts at its own T, P and composition (`reactors/holding.v`), its volume full.
Fogler's isomerisation, started cold, comes to the steady answer, and a controller on its cooling
holds it at 365 K.

### Step 15: the tables, the report, the command, the references — done

`reflux dynamic FILE [NAME] [--json OUT] [--csv OUT]`, report format 1 (`dynamics/report.v`).

**The paper's four examples** (Gonçalves, Castier and Araújo 2007), its numbers in brackets:

| Example | What | reflux | The paper |
|---|---|---:|---:|
| 2 | P at the start, MPa | 0.46384 | 0.46327 |
| 3 | lowest P, MPa, and when | 0.4498 at 22 min | 0.4478 at 24 min |
| 3 | P and T at the end | 0.4603, 292.50 K | 0.4557, 292.2 K |
| 3 | what it holds, kmol | 0.486, 0.762, 0.819, 1.141, 1.254, 1.539 | 0.48, 0.77, 0.82, 1.14, 1.25, 1.53 |
| 4 | P's range, MPa | 0.4638 to 0.5158 | 0.4633 to 0.5155 |

Its constants are of 1987 and reflux's are ChemSep's, which moves P by about as much. The first
example needed the paper's own heat capacity of methane, 22% low at 127 K.

**DWSIM's separator,** with gas alone and its valve closed by a quarter. Stepping as DWSIM does,
its rows come out to 2.0e-4 K, 2.6e-5 in P and 2.8e-5 in flow. Its choices, put right one at a time,
at 175 s:

| | T, K | P, bar |
|---|---:|---:|
| DWSIM, 5 s steps | 346.403 | 12.8296 |
| no step | 346.415 | 12.8044 |
| and U kept, not H | 351.302 | 12.8983 |
| and IEC's valve: reflux | 351.2683 | 12.88958 |

DWSIM keeps the enthalpy where a closed vessel keeps its internal energy, 5 K in three minutes.
With a liquid its flash at a volume puts 0.59 m³ in the vessel's 0.5, so the comparison is on gas.

### What was found

- An unknown word, and an opening of 1.1, had been taken by the readers. Refused now.
- A level nobody gave refused a vessel of gas alone. It's 0 there now.
- A feed of no flow is refused when the file's read, so the code for one at a valve went.
- A change made at once was kept only as it was after, so a plot drew a valve's shutting as a
  slope from the time before. It's kept on both sides now.
- Newton's own limit on how far T moves a step (`flash/holding.v`) did nothing any test or
  sweep could find: a step that leaves the model's range is halved anyway. It went.

### Planted mistakes

246, one at a time in a scratch copy: 158 caught by the step's own tests, 76 once a test was
added or the whole of its module's were run, 6 whose code went (among them the limit on T
above), 6 explained:

- three cost time and change no answer, or only the order things are listed in;
- a vessel of more than three phases, and two phases both vapour beside a critical point: none
  was met in the 300 mixtures;
- one needs a run that doesn't close, and RODAS4 keeps a linear balance.

## Step 16, written up: Python

Built 2026-12-28. The check of a unit's own derivatives is in `design.md`, "A Python unit's own
derivatives"; how to use all of it in `python.md`.

- **A Python unit's `jacobian`** (D15; `flowsheet/external_tangents.v`, `capi/units.v`,
  `python/reflux/units.py`). It moves each thing `calculate` was given alone; reflux carries
  that along with how those move together. A duty's row and the parameters' columns may be left out.
- **It's held to differences** the first time each unit's is asked for, each number to its own.
  Newton refuses a wrong one, naming the entry; a study differences the unit and says so.
- **Four functions more in the C API,** ABI 2 still: `reflux_flowsheet_jacobians`,
  `_derivatives`, `_reconcile` and `_dynamic`. In Python `derivatives()`, `run_reconcile()` and
  `run_dynamic()`, with `Derivatives`, `ReconcileResult` and `DynamicResult`. What each
  gives is its command's `--json`, byte for byte.
- **The builder writes format 10.**

| Checked | Furthest off |
|---|---:|
| a heater written as a Python unit against reflux's own heater | 0 |
| one given at P and H, with a duty and two parameters, against differences | 8.4e-9 |
| the same through the C API: by T, by its duty | 0, 8.4e-10 |
| a study's 3,179 derivatives on 192 flowsheets, against differences | 1.5e-8 |

### What was found

- A wrong number passed where any compound was absent from the feed, since the difference by
  that compound's flow is one-sided and its error large. Each number is held to its own
  difference's error now, not the worst of them.
- A mistake in a flow was reported as one in an enthalpy. The flows are looked at first.
- A parameter at 0 has no size to step by. It isn't checked.

### Planted mistakes

100 in V: 53 caught at first, 44 after tests were added or tightened, 3 explained (a duty
left to the balance is said twice, by the outlets and by itself; two cost time alone).
35 in the Python package: 25 caught at first, 10 after tests were added.

## Step 17, written up: the application

Built 2026-12-28, after the mockups approved in step 0. How it looks is in `ui-design.md`,
"Reconciling and running through time"; how it works in `design.md`, "The application".

- **The service** (`service/`): `reflux/reconcile`, `reflux/dynamic` and `reflux/flows`, what
  sets each flow of a run. `reflux/edit` knows the new tables, and writes a long list of them a
  table to a row. The forms' fixtures hold every key the readers know.
- **Forms** for a reconciliation, a run and a controller, a vessel's settings in its unit's
  form, and the Tank and the Controller in the palette.
- **Controllers on the diagram,** each a circle with its letters and two signals, placed where
  they're free.
- **What was found:** a reconciliation's verdict and its readings; a run's plots on one time
  axis, and any moment of it in the results pane and the stream table.
- **A run says what keeps it from starting** before it's asked for: each flow nothing sets,
  each vessel with no start, each with a button to where it's put right.
- **The solver** has a section of its own in the Simulation tab, and a study says where its
  derivatives come from.
- **`ui/parity.json`** has nine more actions, each the command's bytes (criterion 13).

Not in the mockups, so to be looked at: the Solver section and *How it's solved…*; the list of
what a run from its vessels' own starts lacks; the palette's group renamed "Separation and
storage", and its "Control" group.

### What was found

In released versions too:

- **The diagram stopped following the flowsheet** once a study's page had covered it (v0.11.0,
  v0.12.0): what's worked out for the drawing belonged to the first component that asked, and
  went with it. It belongs to the application now, until its file is closed.
- **A file closed without its changes and opened again** was drawn as it had been when closed
  (v0.12.0).
- **A unit put on a product** whose tag had a place in the file was refused (v0.11.0, v0.12.0).
- **Lay out, asked for just after an undo,** worked from the drawing before it, so it did
  nothing and said nothing (v0.11.0, v0.12.0). It waits for the drawing now, as every other
  action did.
- **A unit's form jumped across its unit** when a line in it came or went, since its side was
  chosen again at each change of its height (v0.11.0, v0.12.0). Once pressed or typed in, it
  keeps the side it's on while there's room there. A browser test that failed once in five
  runs, on a busy machine, led to it.
- **Names on the diagram ran into the marks** that say what's solved, as the lessons had found
  on the ammonia loop. They're kept off them, a unit's with one more place to go: above it,
  ending where its mark begins.

In what was being built:

- **Values:** a controller that reads a difference of temperatures took "5 degC" as 278.15 K. A
  starting fraction typed while the last was being written was lost. A vessel's level typed
  before its volume was refused, as was a tank with nothing to feed it.
- **Edits:** changing which of several keys is given could take the table out with the old one.
  A new reading landed on the line of the one before. A list written in one line was written
  again in rows.
- **Plots:** a step was drawn as a slope, till a run kept both sides of it. Lines that lie on
  one another are one now, with both names.
- **The diagram:** in a crowded drawing a controller's signal could run through its own circle,
  so circles keep two cells from every stream. Two controllers reading one drum left it at one
  place, as if they shared a tapping. Each signal has a place of its own now.
- **Words:** a run's status read only what was typed and not yet in the file. A sum of 0.9 was
  said as 0.8999999999999999.
- **Forms:** closing one threw, and the cursor didn't reach a setting in a folded part.

### Planted mistakes

- **In the service, 134:** 102 caught at first, 26 after tests were added or tightened, 5 whose
  code went, 1 explained (it saves a check that would say the same).
- **In the interface,** Stryker's: 2,646 on every new or changed line of `src/lib`. 2,368 were
  caught at first, 238 after tests were added or their code went, and 40 are explained: a
  default for what can't be missing, which only TypeScript asks for, or a shortcut that
  changes no answer. Then 349 on the controllers' code as rewritten, 343 caught, the other 6
  among those explained. Ten of the caught make a loop that never ends.

## Step 18, written up: speed

Measured 2026-12-29 (`tools/gen_m13_bench.py`, `testdata/m13_bench.json`), and the whole of it is in
[benchmarks.md](benchmarks.md). v0.12.0 was built from its tag the same way and took turns with this version.

| | v0.12.0 | Now | By Newton | DWSIM |
|---|---:|---:|---:|---:|
| 40 flowsheets by their own method, the median's ratio | 1 | 1.00 | | |
| The slowest of them against before, `saturated_loop` | 1 | 1.07 | | |
| The ammonia loop | 192 ms | 195 ms | 12.7 ms | |
| Its study, 21 points with four derivatives each | 37.9 s | 4.0 s | 0.22 s | |
| Three inputs optimised with a recycle | 7.7 s | 0.59 s | 0.43 s | |
| The compression's least work | 323 ms | 87 ms | | 2.0 s |
| The reference flowsheet's spec | 199 ms | 198 ms | 60 ms | 15.1 s |
| A vessel of gas through three minutes | | 50 ms | | 106 s |
| A plant's eight readings reconciled | | 296 ms | | |

- **A Newton pass costs more than another method's,** since it carries every unit's derivatives round
  the loop. Where a loop took four passes it saves little, and on `reference.toml` it takes 15%
  longer. The default stays Wegstein.
- **The first measurement said 11% slower** on two flowsheets and 21% faster on another. Each quick
  solve was timed for 10 ms a round, v0.12.0 always first. Now each is timed for 0.3 s and every other
  round goes the other way about. What a solve allocates, which no clock moves, is the same to 0.04% but
  for `every_unit`, 7.5% more for the pass that looks for a recycle's own pressure (step 5).

## Step 19, written up: the release

- **0.13.0** is in `v.mod`, the package, the application and the nineteen goldens, where only the version,
  `solved_by`, `iterations` and the format moved. The entry is written and has no date. The release gate
  refuses for the working tree, the branch and the date alone.
- **The lessons** were done again in the window, all eighteen, and their PDFs made with 0.13.0. No sentence
  changed. Ten pictures of 94 did: the forms' new folds, the Solver's row, and names kept off marks. What a
  lesson's steps build is compared with the shipped file without its format, since a new flowsheet
  says 10 and the shipped ones 9, which 0.12 can read. The fridge's forms are a little smaller, to keep it
  to three pages.
- **The built application** passes its whole test on Windows with the 0.13.0 service.

### Checks

- The full tcc check, in a copy of the tree as it would be committed: 245 test files in 99 minutes. 244
  passed, and `benchmarks/m13_test.v`, which reads step 18's timings, passed once they were written.
  fmt and vet, and the build and the smoke runs by hand.
- Python 296, on the library built with gcc.
- The application: Vitest 1,717, the browser tests 85 with the parity table, against 0.13.0's pictures,
  svelte-check, lint and Prettier.

## What 0.13.0's CHANGELOG entry must say

- `method = "newton"` (file format 10). A Wegstein too slow for its passes goes on by
  Newton, so more recycles are solved by default.
- The fault above, and what it did.
- Report format 9, `solved_by` and `iterations`: all nineteen golden reports. Study report
  format 2, and the CSV's new `source of` columns.
- A study's derivatives and an optimisation's gradients are exact, and what isn't says so.
- A solution's energy balance allows for what its units were off by.
- `[reconcile.NAME]` (file format 10), `reflux reconcile`, and its report format 1.
- Runs through time (file format 10): a flash drum's `volume` and what goes with it, the new
  `tank`, a CSTR's `pressure` and `start`, a valve's `opening` and `Kv`, `[controller.NAME]`,
  `[dynamic.NAME]`, `reflux dynamic` and its report format 1.
- Four new functions in the C API, still ABI 2: `reflux_flowsheet_reconcile`, `_dynamic`,
  `_derivatives` and `_jacobians`. In Python, `run_reconcile`, `run_dynamic`, `derivatives` and a
  unit's `jacobian`.
- A flowsheet built in Python is format 10, from 8, so a unit left without a setting is a
  `SolveError` when it's solved, not a `LoadError`.
- The application: forms for reconciliations, runs through time and controllers, plots over
  time, the moment shown everywhere, and the Solver section.
- Faults fixed in the application, in v0.11.0 and v0.12.0 both but the second, looked for in
  v0.12.0 alone. Once a study's page had covered the diagram, the diagram stopped following
  the flowsheet: a unit put in never appeared. A file closed without its changes and opened
  again was drawn as it had been when closed. A unit put on a product whose tag had a place in
  the file was refused.
- Fractions that don't sum to 1 are said to twelve figures ("they sum to 0.9, not 1").

## What the owner can give

- **Measured plant data** for reconciliation, from a lab or a course, with
  instrument errors. Without it the references are the closed form, SciPy and a
  published case.
- **Reid, Prausnitz and Poling's 4th edition** (1987), its property tables for
  methane and the six LPG compounds. The paper took its constants from there, and
  with them the comparison would be the method's alone.
- **A flowsheet that converges badly,** in DWSIM or here. The recycles we have
  are all easy for Newton.

## Risks

| Risk | Effect | Fallback |
|---|---|---|
| Every recycle tried has one tear and starts close, and none has a specification | Newton may be worse on harder ones than the probe suggests | Step 5's seeded loops, M8's spec cases in step 6, and D10's return to today's methods |
| Derivatives cost more than the passes they save | Newton is slower on easy flowsheets | It isn't the default (D9), and sensitivities pay for it anyway |
| A PFR's derivatives are noisy by differences | Slow last iterations | Gone in step 0: they're integrated |
| A phase appears or vanishes between iterations | Newton cycles across the edge | The halved step, then D10 |
| A vessel full of liquid: P leaps with the smallest change in volume | Tiny steps, or none | Step 0 found its state in 2 to 4 iterations. Filling up in the middle of a run is still untried: step 11 |
| PC-SAFT and CPA are slow (a deferred item) | A long run takes minutes | They run, with no speed promised, until that item is done |
| It's the largest milestone yet | It's long in review and in the branch | Bundles C, D and E each leave `main` whole, so each can have its own pull request, as M15's bundle B did |

## Not in M13

What rests on something put off, or not built yet:

| Left out | Rests on |
|---|---|
| Crude towers, pumparounds and side strippers, with their sparse matrices (D4) | Petroleum pseudo-components, deferred |
| A turbine driving a compressor, a condenser heating a reboiler, in a run or at steady state | Energy streams, deferred |
| FMI model exchange (J4) | FMI's container, which M11 builds |
| Optimising a start-up over time | A large optimiser (D3) |

And three that rest on nothing deferred, left out by this plan's own choice, which
the owner confirmed with the approval:

- **Columns through time** (D19). The roadmap doesn't name them in M13.
- **AMPL `.nl` files,** which the roadmap does. They need every equation as a
  formula, and an equation of state behind a flash isn't one.
- **Closed loops** with no feed, a fridge for example. The roadmap doesn't name
  them either.

## Exit review

Each criterion against what was built and measured. Amended on the way and approved: D13, D17,
D20 and D21 (step 0), D9, D10, D11 and M4's D8 (bundle C). What was approved on
2026-12-29, what CI found and the release are at the end.

1. **The same answers: met** (step 5). Newton and the default method agree on every golden and
   every example that iterates, each solved to 1e-12 (`flowsheet/newton_test.v`), and every balance is
   checked as before. By the default method no golden's number has moved.
2. **Fewer iterations: met** (step 5). The ammonia loop takes 5 passes, from 52, its residuals falling
   from 2.6e-3 to 9.9e-10 to 6.0e-15. Each recycle's count is held.
3. **Every unit's derivatives are right: met** (steps 1 to 4, and the tank's in step 12). All twenty
   types, against differences within those differences' own error and against conservation to 7e-14 at worst.
4. **Sensitivities are exact: met** (step 7). M8's closed forms to 1.1e-12, where differences had
   1.7e-10, with nothing solved for them. One that still comes from differences says so, with its error.
5. **Specifications converge with the recycle: met** (step 6), to M8's answers, in 3 to 7
   evaluations where they took up to 30.
6. **Optimisations reach M8's optima: met** (step 8), in 3 to 14 solves where they took 13 to 194.
7. **Reconciliation is right: met** (steps 9 and 10). Within 1.2e-7 of a standard error of Lagrange's
   equations, a closed form and SciPy. False alarms 5.05% where it claims 5%, and a bad instrument is
   the one named 98.9% of the time.
8. **Nothing is hidden at an edge: met** (steps 4 and 7). A derivative there keeps to one side,
   and its note names the unit and what's appearing.
9. **A vessel through time matches the references: met** (steps 11 to 15). The paper's four examples are as
   close as its constants of 1987 allow, five closed forms are met to 7e-7 or better, and the error
   falls as the tolerance does.
10. **A dynamic run keeps its balances: met** (step 12). A run that doesn't close is an error, and each
    report says how well it did.
11. **Steady stays steady: met** (step 12), to 1e-9 with nothing changed; after a step it ends at the
    steady solver's answer, to 1e-6.
12. **From Python: met** (step 16). The method, the derivatives as arrays, a unit's own, reconciliation and
    runs, each its command's bytes.
13. **In the application: met** (step 17). A reconciliation and a run are made, run and read without the
    text; the nine actions they add to `ui/parity.json` each give their command's bytes.
14. **Speed is measured: met** (step 18). By its own method no flowsheet takes more than 1.07 times
    v0.12.0's time, and half take no more than it did. DWSIM takes 106 s over three minutes of its
    vessel, reflux 0.05 s.
15. **Released as v0.13.0:** dated 2026-12-29, at the owner's word. The GitHub release and PyPI's
    upload come after, from what CI builds of that commit. The planted mistakes of each
    step are caught, tested for or explained (their counts are in each write-up). Every CI job
    passes, but not each time within 45 minutes: on `6f0b9ac` Ubuntu's gcc took 48 in one run
    and 32 in the other, and the rest at most 40.

### Approved at the end

By the owner, on 2026-12-29:

- **Six decisions as built,** each marked "Amended in step N" in the table: D13 (reconciliation), D15
  (a Python unit's own derivatives), D18 (what holds material), D20 (what sets a flow), D21 (controllers)
  and D22 (a run).
- **Four things in the application that the mockups don't have:** a "Separation and storage" group in the
  palette with the Tank in it, and a "Control" group with the Controller; the Solver section of the
  Simulation tab, with "How it's solved…" in Convergence; a run's list of what its vessels' own starts lack,
  each with a button to it; and "Run the analysis shown" in the Run menu.
- **The README's first sentence,** which now says reflux runs flowsheets through time.

### What CI found

The branch was pushed on 2026-12-29 and opened as PR #26. CI's first runs on `48e10f5` failed for two reasons:

- **One V test, in every job but Windows' tcc.** `flash/holding_test.v` starts 200 random vessels from far
  off and holds how many are found. It held 167, which is Windows' tcc's own count: Linux finds 164 by
  either compiler, and Windows' gcc 163. The states that differ are 36, 43, 74 and 185, where Newton
  meets a matrix singular to rounding (pivots about 1e-15), so the compiler decides. Each miss is a
  refusal, never a wrong answer. The test now holds 163. The other 244 files passed everywhere.
- **One browser test, in one of the two Ubuntu runs, and the application was at fault.** `345` typed in a
  heater's temperature and solved with F5, then `.5` typed after it: the form read the 345 back while
  the `.5` was being typed, and put `345` back in the field. The field's code is v0.12.0's. Now a field shows
  what the file has only once it isn't being typed in (`ui/src/lib/shows.ts`): every text field of a unit's
  form, and the Solver section's numbers. The other forms can't lose it: Reactions' fields are disabled until
  the file is read back, and a study's keeps its draft till then. A browser test that answers `reflux/values`
  0.7 s late fails without the change and passes with it. Stryker's 27 mistakes in `shows.ts` were all caught.
  Checked: Vitest 1,723, the browser tests 86.

On `c9b6776` one test was left, in Ubuntu's gcc job, whose Python tests ran on M13 for the first time: 295 of 296
passed. An example in `docs/python.md` printed a derivative found by differences to ten decimals, and the last
is 2 on Linux and 3 on Windows. The page says such a number is good to six or seven digits, so it now
prints seven. Reproduced in WSL, and both pages' examples then ran there and on Windows.

After the merge, the new browser test failed in one job on `d353d09` and in one on `9190f04`, at its last step: a
change undone was still in its field. The form waits 60 ms after a change before it reads the file. A change undone
within that was never read, so the file's value seemed not to have moved, and the field kept what was typed. It
was so in v0.12.0 too. The form now reads its own change at once (`UnitEdit.run`). The test undoes one as soon as
it's in the file, which failed every time without the fix.

### The release

PR #26 merged into `main` on 2026-12-29 (`d353d09`), all 24 of its checks passing, and the owner asked for
0.13.0 the same day. There's no 0.12.1: the faults found in released versions are fixed in 0.13.0. They are
the recycle solved at the wrong pressure (v0.4.0 to v0.12.0), and the application's seven (v0.11.0 and v0.12.0).
