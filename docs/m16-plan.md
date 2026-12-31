# M16 plan — everyday gaps, known faults, and a faster PC-SAFT

Status: **approved as drafted on 2026-12-29.** Built on branch `m16`, from `main` at
`0c214e0` (0.13.0), and ending in v0.14.0. Its open choices were left to the plan by
the owner the same day, and are settled below. Step 0 is done (2026-12-29). It settles D9,
amends criterion 3, D6, D8, D10, D14, D22 and step 2, and has its mockups, all approved on
2026-12-29.

## Goal

1. Faults we know of, fixed first.
2. PC-SAFT's flash as fast as FeOS's, and CPA's faster the same way.
3. Closed loops: a fridge or a steam cycle drawn as a loop, with no feed.
4. Petroleum cuts, from a boiling point and a density or from a distillation curve.
5. Tray efficiencies in columns.
6. Three new units: a pipe, a liquid–liquid extractor and a yield reactor.
7. A Windows installer that's reflux's own, in place of the stock wizard.
8. Beside them: the seven lessons still to write, and a look at vulpi.

## Why FeOS is faster

It was PC-SAFT, not CPA: FeOS has no CPA in our benchmark. M12 measured its flash
at 6.9 times reflux's speed and left the reason open. It's settled now, with a
prototype (`spike/m16/pcsaft/`).

**FeOS has no better method. reflux does the same sums about twenty times over.**

One flash of a five-component gas (200 K, 30 bar) asks PC-SAFT for:

| Call | How many | Each |
|---|---|---|
| F and its two slopes in V, for the volume solver | 3,415 | 3.6 µs |
| F's gradient, at each volume found | 162 | 15 µs |
| F's second derivatives | 1 | 90 µs |

- **The volume solver takes about 20 steps a root,** and each step costs a whole
  PC-SAFT. Only the volume changes between steps. The segment diameters, the
  sums over pairs and the 14 polynomial coefficients depend on T and the
  composition alone, and are worked out again every time.
- **`thermo.Model` already asks for the split:** "whatever depends only on T and n
  belongs here, computed once". The cubics do it. `PcSaftVolume` and `CpaVolume`
  keep nothing.
- **The sums run on hyper-dual numbers,** four doubles each, in arrays allocated
  on the heap at every call.

The prototype computes the fixed part once and takes the gradient by hand. All
three were timed in turns on the laptop:

| PT flash, µs | Turn 1 | Turn 2 |
|---|---|---|
| reflux 0.13.0 | 17,848 | 14,678 |
| **The prototype** | **1,925** | **1,413** |
| FeOS 0.11.0, from Python | 1,537 | 1,513 |

Its F and first derivatives agree with today's to 1.6e-13, and the vapour
fractions to 1e-14.

**What it doesn't cover:** association, the second derivatives (which the
envelope leans on: 655 ms against FeOS's 194 in M12), and CPA. CPA has the same
fault. One of its flashes makes 1,604 volume evaluations at 17 µs each, solving
the association from scratch every time.

**What's left after it:** the 20 steps a root are now over half of the flash. See
D4.

## What else the research found

### Closed loops

- **Two closed loops, refused two ways.** The fridge says "nothing feeds the loop of
  valve1, heater1, compressor1, heater2", which is right. A chiller, the same
  loop with its cold side in a heat exchanger that also cools a gas, says "chiller:
  an inlet has no flow, so there is nothing to exchange". The gas feeds the
  exchanger, so reflux takes the loop as fed.
- **So the check has to follow the material, not the units.** An exchanger's two sides
  never mix.
- **What's missing is small.** In a closed loop the flow and the composition can't be
  found, so they have to be given. P and enthalpy can be, by M13's Newton.

### Petroleum cuts

- **Seader's absorbers can't be the check** that the path-to-1.0 draft made them
  (examples 10.4 and 10.8). The book says only "a high-molecular-weight oil" (example
  5.3), with no boiling point or density. They can be solved with an oil we choose,
  and compared, not matched.
- **DWSIM is a second source, already installed.** Its library has Lee–Kesler's,
  Riazi–Daubert's and Farah's correlations as functions a script can call.
- **NeqSim needs Java,** which isn't on this machine.
- **reflux's own compounds can test the correlations.** 637 of them have a boiling point,
  a specific gravity, Tc, Pc and ω, some 210 of them hydrocarbons.

### The units

- **The extractor has a fine reference:** Seader's example 10.5, benzene from
  *n*-heptane with DMF and water. It prints its NRTL constants, five stages'
  flows and compositions to four figures, and a second case.
- **`fluids` 1.3.1 has Beggs and Brill's two-phase pressure drop** and the friction
  factors. It already comes with `chemicals`, which our fixtures use. DWSIM has Beggs
  and Brill and Lockhart–Martinelli.
- **M7 skipped one of ChemSep's examples for its stage efficiency.** It can be
  compared now.
- **ChemSep's help says it does liquid–liquid extraction.** None of its shipped examples
  is one, so whether its solver runs from a script on such a case isn't known.

### The Windows installer

- **`tauri.conf.json` says nothing about it,** so it's NSIS's wizard as it comes: a
  welcome, a folder, a Start menu page, a progress list and a finish, with Next between them.
- **Pictures alone won't make it ours.** Tauri takes a header, a side picture and icons, but
  the pages, their order and most of their words stay. NSIS also scales pictures crudely, so
  they blur on a sharp screen. Its hooks run before and after the files are copied, and can't
  change a page.
- **Tauri takes a whole script of our own** (`nsis.template`). NSIS still does the work
  underneath, so the silent install, the uninstaller and the WebView2 download stay.
- **Updating is the worst of it.** With another version there, it says "Already Installed" and
  asks you to choose an operation. With reflux open, it says "Click OK to kill it", and Windows
  is then told to force it shut, whatever hasn't been saved.
- **It doesn't carry reflux's own licence,** nor those of what the window is built from (on the
  deferred list since M15).

## Exit criteria

1. **The faults in steps 1 to 4 are fixed,** each with a test that fails on v0.13.0.
2. **PC-SAFT is as fast as FeOS.**
   - Its PT flash takes no more than 1.25 times FeOS's time, in turns on one machine.
   - Its envelope takes no more than half of v0.13.0's time.
   - Its values stay within M12's bounds of mpmath's. The hyper-dual form stays, as the
     test's second opinion.
   - CPA's flash takes no more than half of v0.13.0's time.
3. **Closed loops solve.**
   - The fridge and the steam cycle, drawn as loops, give their answers as lines, each
     flow, P and enthalpy within 1e-9.
   - So does a chiller through an exchanger, and two fridges in cascade.
   - A specification can size one: the flow that takes 10 kW from the cold side.
   - A loop with nothing to set its pressure, or its energy, is refused with what would
     settle it. **Amended in step 0:** the loop's own equations say whether something is
     left open, not the kinds of its units. It used to say "only duties to set its
     energy", but a fridge with both duties given does close.
4. **Cuts are right.**
   - Each correlation gives its source's worked figures, and DWSIM's to rounding.
   - Against reflux's own hydrocarbons, each property's deviation is recorded as a
     number that can't grow.
   - A distillation curve cut up and put together again is the curve, and the cuts'
     mass and volume add up to the whole's.
   - Seader's 10.4 and 10.8 solve with a stated oil, their products recorded beside the
     book's.
5. **Tray efficiencies are right.** At 100% every column golden is unmoved. ChemSep's
   example agrees within M7's bounds. The final check is made from scratch, as now.
6. **The pipe is right.** Each formula is `fluids`' to 1e-12. A gas at constant T follows
   its closed form, and a pipe standing full of liquid gives ρgh. DWSIM's pipe is
   compared by state, each difference explained.
7. **The extractor is right.**
   - Seader's 10.5, both cases, to the figures printed.
   - One stage is the decanter's answer. Five stages are five decanters joined in
     reflux, to 1e-9.
   - Every stage's two liquids are in balance, and each is stable, checked from
     scratch.
8. **The yield reactor conserves mass** to 1e-12, and says by how much each element is out.
9. **Everything new is in every place:** the file, the report, the diagram and its
   forms, the command line, Python, a study's inputs and exact or estimated derivatives.
   A run through time takes each or refuses it with why.
10. **Nobody needs the text** to make a closed loop, a cut, a curve or any new unit.
    The mockups come first, for your approval.
11. **No answer moves** but `cpa_decanter`'s, and that only in rounding. No solve is
    more than 10% slower.
12. **The installer is reflux's own.**
    - Installing takes one press, with the folder and the shortcut under Options. Updating
      takes one press, and says from which version to which.
    - It never closes reflux over unsaved work.
    - It's sharp at 100, 150 and 200%, right in Windows' light, dark and contrast themes, and
      can be used from the keyboard alone.
    - The uninstaller matches it, and says what it leaves behind.
    - `/S` installs just what it did, and CI's install test and the Sandbox's still pass.
13. **Released as v0.14.0,** with its docs and the exit review.

The lessons and vulpi aren't criteria, so neither can hold up the release.

## Decisions

| # | Decision | Choice | Why |
|---|---|---|---|
| D1 | Scope | The eight above. Not a crude tower: its pumparounds and side strippers need sparse matrices, and it goes after 1.0. | M13 turned out not to need them, so nothing has built them. |
| D2 | Order | Faults and speed first, in a pull request of their own.<br>**Amended after bundle B,** at the owner's word (2026-12-30): that pull request, #28, stays open and takes the rest of M16. It merges once, at the milestone's end. | People have the faults now. If one can't wait, that part can be released alone as 0.13.1. |
| D3 | PC-SAFT and CPA | What depends on T and n is computed once, in `volume_function`. The gradient is written once, for plain numbers and for duals, so the second derivatives are nc + 2 sweeps of it: 7 for five compounds, where today's are 28 evaluations of F. CPA's association starts from the last volume's answer. | The prototype, for the first half. The second is `activity`'s way of doing it, not yet measured here: step 5 does. |
| D4 | The volume solver's 20 steps | **Left alone.** A better start would help every model, PR's flash too, but it would move every golden in its last digits. | It gets a change of its own after M16, so that nothing else can hide in it. Until then it's on the deferred list. |
| D5 | A closed loop in the file | `[loop.NAME]`, with the `stream` it's told at, its `flow` and its `mole_fractions`. A first guess at T and P is optional.<br>**Clarified in step 7:** what goes round is given in any way a feed's flow is, by mass or by each compound's own flow too. | It's what a feed gives, less the two things the loop decides. |
| D6 | Solving one | Newton on P and enthalpy at that stream, its flows held. The answer stands only if the stream comes back as it left, and heat and work around the loop add to zero. **Amended in step 0:** the scaled matrix's smallest singular value says whether anything is left open. Zero is refused by naming what's free to move, and nearly zero is refused too, since rounding would choose the answer. A specification on the loop's flow falls back on M8's nested solve.<br>**Clarified in step 7:** nearly zero is below 1e-4 of the loop's own scale. A fridge is 0.3 to 1, and the hot water 2.5e-5. | M13's solver, with fewer unknowns. |
| D7 | What counts as closed | Paths of material: an optional interface by which a unit says which outlets each inlet reaches. The exchanger is the one that needs it. | The chiller, above. |
| D8 | Cuts in the file | `[cut.NAME]`: `boiling_point`, `specific_gravity`, and `molar_mass` if known. It's then a component like any other. `[assay.NAME]`: a curve's points, its kind, the whole's density and how many cuts. A feed takes the assay by name. **Amended in step 0:** the density is a specific gravity or an API gravity (`api_gravity`), each typed as it was measured. An assay `kerosene`'s cuts are `kerosene_1`, `kerosene_2` and so on, and its name stands in a feed's fractions beside other compounds.<br>**Clarified in step 10:** the name stands for its cuts in every table by component and every expression. An amount by moles is shared as the curve's moles are, one by mass as its mass, and anything else is each cut's alike. What a cut or a curve is made from can be varied by a study, an optimisation or a reconciliation, with derivatives by differences. A specification, a controller and a run can't vary it, and nothing can vary the number of cuts. | Nothing downstream has to know what a cut is. |
| D9 | Which correlations | **Settled in step 0:** Kesler and Lee's for Tc, Pc, ω and the gas's Cp, and Riazi and Daubert's of 1987 for the molar mass. One default, and any value can be typed over it. Every estimated value says so, and by what. DWSIM is the second source, not NeqSim.<br>**Clarified in step 9:** ω comes from Lee and Kesler's vapour pressure up to a reduced boiling point of 0.8, and from Kesler and Lee's own fit above it. The range warned of is Riazi and Daubert's, 20 to 560 °C and a specific gravity of 0.630 to 0.973, the only one we've found stated. | Measured, as M5b chose its transport. DWSIM is already here, and NeqSim would need Java installed. |
| D10 | Which curves | True boiling point (TBP) and ASTM D86, turned into TBP by the API's method. **Amended in step 0:** the method stops at 95%, so the last 5% carry on in a straight line, and the application says so. Every cut takes one Watson K, chosen so that their densities add up to the whole's.<br>**Clarified in step 10:** a curve that starts late carries on in a straight line at its beginning too. What a D86 curve has past 95% is left out, and one so flat that the method makes it fall is refused. A curve is cut into 1 to 50 parts of equal volume. | The two an assay usually gives. |
| D11 | What a cut can't do | No formula, so no reaction by elements, and no heat of formation: a reactor that needs either refuses it by name. No UNIFAC groups.<br>**Clarified in step 9:** it works with the cubics and LKP, and every other model refuses it. A Gibbs reactor takes it only if it's named in `inert`. It has no viscosity, conductivity or surface tension either, so a report leaves them out and Ergun's drop is refused.<br>**Amended in step 12:** its viscosity and its surface tension are estimated from where it boils and how dense it is, by published methods, so that a pipe can carry an oil. A report has both, by a method that names itself an estimate, and Ergun's drop takes the gas's. It still has no conductivity. On 141 of reflux's hydrocarbons taken for cuts the liquid's viscosity is within 13% on average and 89% at worst, the gas's 3.6% and 16%, and the surface tension 3.5% and 21%. | An invented value would look like a measured one, so an estimate says it is one. |
| D12 | Tray efficiency | Murphree's, on the vapour: one for the column, or one for a range of stages. Never on the condenser or reboiler. K at the stage's own compositions, as Naphtali and Sandholm take it. | The textbook's, and ChemSep's. |
| D13 | The pipe | One phase: Darcy, with Colebrook's friction factor and laminar flow. Two phases: Beggs and Brill, at any slope. Length, diameter, roughness, rise and fittings. Heat by a U and the surroundings' T, by a duty, or none. P and enthalpy integrated along it. Two liquids refused, and so is a flow at the speed of sound.<br>**Clarified in step 12:** a gas's or a liquid's speed counts in its energy and its pressure inside the pipe, and is left out at its ends, as everywhere in reflux. Two phases' is in the pressure alone, as Beggs and Brill have it. What the rise takes is an energy stream of its own, `lift`, beside the heat's `duty`. Where Beggs and Brill's fit gives the liquid less than none of the pipe, or more than all of it, it's held there with a warning. | One method that covers every slope, with an independent reference. |
| D14 | The extractor | Counter-current stages in a new unit, `extractor`, in the `columns` module. Each stage is two liquids in balance, at a given T or adiabatic. Solved by Newton on M7's block solver. A stage where the two would mix fully is refused by number. **Amended in step 0:** it starts from the two liquids that all the feed and solvent together make, then from a perfect separation if that fails. Stage 1 is where the feed enters.<br>**Amended in step 14:** where that start fails, it's led from the answer with more solvent, 2 to 16 times as much, and not from a perfect separation, which no case has needed since. The refusal by number covers two things: the feed and all its solvent making one liquid, and one stage's liquids becoming one while the whole still makes two. For the second it says how much solvent would keep them apart. | An extractor's stage is a column's with a second liquid for its vapour, but its start and its failures are its own. |
| D15 | The yield reactor | Each product's yield as mass per mass of feed, or of one named reactant. They must add up in mass, or it's refused. Elements that don't balance are a warning, with how much.<br>**Clarified in step 13:** a yield is of all the feed, of a named `reactant` fed (one component, or a curve's cuts together), or of what's used of it, with its `conversion`. One product may be the `rest`, which takes what the others leave, so that a study can vary one yield. Where a product or what's used has no heat of formation, as a cut hasn't, the reactor needs a `heat_of_reaction`. Its outlet may be any phases there are. | Measured yields never balance to the atom, and cuts have no atoms. |
| D16 | Refusals' numbers | An error carries its numbers with their dimensions. The command line writes them in SI, the application in your units, both rounded to six figures.<br>**Clarified in step 3:** a message carries them in its own text, each written one way, `quantity.said`: six figures and SI's unit, a difference's in words ("20 kelvins"). What it writes, `quantity.amounts` reads back, however many units have quoted the message since. The report stays the command's own, and the service sends the same messages beside it in your units, to five figures: six of one unit's aren't quite six of another's. | The deferred list: "above the lowest inlet, 1e+07 Pa" with bar chosen. |
| D17 | Derivatives | Exact for the yield reactor, the efficiencies and the extractor, from the matrix it solves with. The pipe is differenced alone. | Beggs and Brill's flow patterns have edges, where an exact slope would be one side's. |
| D18 | Runs through time | A pipe and a yield reactor settle at once. An extractor is refused, as columns are. A closed loop is refused too. | Its trays hold liquid. A closed loop's flow would need its own dynamics. |
| D19 | Formats | File format 11, report format 10. ABI 2 stays. | New tables, and new tables in the report. |
| D20 | Lessons | One at a time, for you to accept, in `docs/lessons-plan.md`'s order, between steps. `fuel-cell`'s cites published books and papers only, never your coursework or its files. | They wait on you, so they shouldn't wait on a bundle. A reader can look up a published source. |
| D21 | Vulpi | A look in January, timed: does the stub start with its sidecar, and what would moving cost? A written answer and no move. | You put it off to then. |
| D22 | The installer | Our own NSIS script through Tauri's `template`, with our own pages: one window with the logo, **Install**, Options, the progress in words, then **Open reflux**. Ordinary Windows controls. Pictures made from `brand/` at each scale. A running reflux is asked to close, so that it can ask about saving, and is never forced. It carries every licence. A test holds our copy to the pinned Tauri's script, so an upgrade can't drift unseen. **Amended in step 0,** at the owner's word: the installer, the updater and the uninstaller speak as other programs' do ("Create a desktop shortcut", "Installation complete"). | Not a program of our own: that would mean writing the uninstaller, the updating and the WebView2 download again, all of which NSIS has right. |
| D23 | Checks | `affected.vsh` in a bundle. A full tcc check at the end of B, and at the end of G. | It takes over an hour and a half now. |

## Steps

| Bundle | Steps | Ends with |
|---|---|---|
| A | 0 | Spikes, and mockups for you |
| B | 1 to 6 | Faults and speed; a full check; pull request #28 opened |
| C | 7 to 8 | Closed loops |
| D | 9 to 10 | Petroleum cuts |
| E | 11 to 13 | Efficiencies, the pipe, the yield reactor |
| F | 14 | The extractor |
| G | 15 to 19 | Python, the application, the installer, the examples, the release; a full check; #28 merged |

B doesn't wait for A. C, D, E and F don't need each other, so their order can change.

0. **Spikes and mockups — done** (2026-12-29; "Step 0, written up", below). The FeOS
   question was done before it, above. The rest:
   - Lee–Kesler's and Riazi–Daubert's correlations on reflux's own hydrocarbons (D9);
   - whether ChemSep's solver runs an extractor from a script;
   - a closed loop by hand, on M13's Newton, the chiller among them;
   - Seader's 10.5 by a prototype, and what start it needs;
   - **mockups:** a loop's form and how the diagram shows one, a cut's and a curve's in
     Components, the three units' forms and symbols, and the installer's window: installing,
     updating, done and uninstalling.
1. **Reactions, reactors and vessels — done** (2026-12-29; "Bundle B, written up", below). `reflux kinetics check`
   and `explain` read any format (they refuse 4 and later, so nothing the application writes). A Gibbs reactor whose
   feed can't change gives it back. A vessel's second start no longer begins from two
   identical phases, where rounding decides what comes of it (found by M13's CI).
2. **Asked for the impossible — done.** A column asked for more product than its feeds, which now
   takes 17 s and never says why, and an exchanger's outlet past the other side's inlet:
   both refused before anything's solved. **Added in step 0:** a feed warmed by its own
   product, which v0.13.0 refuses though it has an answer ("Step 0, written up").
3. **Refusals in your units — done** (D16).
4. **The application's small ones — done.** A whole phase envelope no longer sounds cut short, a
   splitter's third outlet can be changed, a feed's percentages can be edited, Models fits
   a narrow window, and a shortcut column's design says which stages it counts.
5. **PC-SAFT — done** (D3), its second derivatives and its association among them.
6. **CPA — done,** the same way, then the timings against FeOS and DWSIM.
7. **Closed loops solved — done** (2026-12-30; "Bundle C, written up", below) (D5 to D7), their
   refusals, and the report.
8. **Closed loops varied — done:** specs and studies on a loop's flow, and their derivatives.
9. **Cuts — done** (2026-12-30; "Bundle D, written up", below) (D8, D9, D11).
10. **Curves — done** (D10), their cuts, and Seader's two absorbers with a stated oil.
11. **Tray efficiencies — done** (2026-12-31; "Bundle E, written up", below) (D12).
12. **The pipe — done** (D13), its profile and its plot, and a cut's viscosity (D11).
13. **The yield reactor — done** (D15).
14. **The extractor — done** (2026-12-31; "Bundle F, written up", below) (D14), its stages in the report and
    a plot.
15. **Python and the command line** for all of it.
16. **The application:** symbols, forms, the palette, the loop on the diagram, cuts and
    curves in Components.
17. **The Windows installer** (D22). It needs nothing from the other steps, so it can move.
18. **Four new examples:** a chiller with a closed loop, acetic acid taken from water, a
    pipeline, and an oil cut up.
19. **Speed, the release and the exit review.** **Added in step 8:** settle how much gcc may inline
    in the programs we give out ("Bundle C, written up", Speed).

**Beside the steps:**

- **The installers' licences, made by CI — done** (2026-12-29, the owner's addition).
  - `ui/tools/licences.ts` writes `THIRD-PARTY-LICENSES.txt` at every build of the
    application. The list of what's in the window comes from that very build
    (`ui/tools/bundled.ts`), and the Rust crates from Cargo, for Windows and Linux together.
  - It's in every installer, which carried the data's licences alone before, and CI
    keeps it as `licences` for the release. CI holds the installed copies to it.
  - A package under a licence nobody has agreed to stops the build, by name. So does one
    whose licence has no text anywhere in the file.
  - Its 20 npm packages and 307 crates, with their licences and addresses, are those of the
    file made by hand for 0.13.0.
- **Lessons:** `natural-gas`, `depropanizer`, `co2-wash`, `water-butanol`, `methanol-plant`,
  `steam-reformer`, `fuel-cell`.
- **Vulpi,** in January (D21).

## Step 0, written up

The code is in `spike/m16/`, and the mockups in `reflux-extras/m16-forms`.

### A fault it found: a feed warmed by its own product

**v0.13.0 can't solve the commonest way to save heat.** A feed passes through an
exchanger, then a furnace, and the furnace's product goes back through the exchanger to
warm it (`loops/feed_effluent.toml`). Every method stops at the first pass with
"economiser: an inlet has no flow, so there is nothing to exchange".

- **Why:** a recycle starts empty, and the exchanger refuses an empty side.
- **The cure, tried in the worktree and taken out again:** an exchanger that can't exchange
  yet passes both streams through unchanged. All five methods then solved it in two passes,
  with balances to 4.6e-11.
- **What the real fix needs besides:** a refusal if an exchanger is still idle in the
  answer, and its derivatives for Newton.
- It goes in step 2.

### Closed loops

M13's exact derivatives close them. The unknowns are P and enthalpy at one stream.

| Loop | Iterations | What came of it |
|---|---|---|
| A propane fridge | 2 | 12.020 kW taken in, 4.318 kW of work |
| The same, begun 60 K and 9 bar off | 5 | the same answer |
| Sized to take 10 kW | 4 | 0.83193 mol/s |
| Both its duties given | 2 | closes: the work makes up the difference |
| A chiller, its cold side a gas's exchanger | 2 | |
| Two fridges in cascade | 2 | |
| A steam cycle, on IF97 and on IAPWS-95 | 2 | |
| Pressures given only as differences | refused | singular value 0: P is free |
| Hot water, with a pump and two duties | refused | singular value 2.5e-5: rounding would choose |

- Heat and work around each loop add up to between 1e-7 and 1e-11 W.
- **The hot water needs a message of its own.** Left to run, it fails with "no temperature
  from 10 K to 10000 K", which tells nobody what's wrong.
- **Sizing can start where nothing moves.** With the suction wet, its T doesn't change with
  the flow. Newton stops there, so M8's nested solve has to follow.
- **A fridge whose liquid warms its own suction** meets the fault above. Cut at a second
  stream, it closes in 2. Step 7 has to show it closing with one.

### Petroleum cuts

Four sets of correlations, tried on the 140 of reflux's hydrocarbons that boil at 300 K or
above and have data worth trusting. Mean errors, %:

| | Kesler–Lee | Riazi–Daubert 1980 | Riazi–Daubert 1987 | Twu |
|---|---|---|---|---|
| Tc | 0.72 | 0.74 | 0.68 | 0.66 |
| Pc | 4.19 | 3.33 | 3.41 | 3.88 |
| Molar mass | 4.71 | 3.17 | 3.97 | |
| PR's vapour pressure, 50 K below Tb | **2.80** | 4.92 | 4.12 | 3.28 |
| PR's vapour pressure, 100 K below Tb | **7.0** | 13.7 | 11.7 | 8.8 |

- **Kesler and Lee's win where it counts.** A cut is used for its vapour pressure, and
  there their errors in Tc, Pc and ω cancel best.
- **Their molar mass drifts with boiling point,** to 8.6% high at 500 to 600 K. Riazi and
  Daubert's of 1987 is 2.7% there. Their 1980 one does better over the whole set, but was
  made for lighter cuts.
- The gas's Cp is within 3.2% at 300 K and 5.4% at 900 K, on average.
- Each formula gives DWSIM's own numbers to 3e-16.

**For step 9 to record:**

- **DWSIM's second copy of these** gives one Pc 9.87 times too high, and its molar mass by
  Lee and Kesler comes out negative for *n*-heptane.
- **ChemSep's data has faults:** the density of biphenyl and of the 2-methyl-1-alkenes, and
  squalane's vapour pressure (0.17 atm at its boiling point), among others. They go in
  `data-quality.md`.
- **The D86 conversion's constants** in the mockup are from memory. Step 10 needs a source.

### The extractor

- **The prototype gives Seader's example 10.5,** both cases, to one in the last figure
  printed at every stage. Balances close to 1.7e-13, and each stage's own two-liquid flash
  agrees to 2e-9.
- **The start matters.** Over 108 cases, the two liquids of everything together solved 92,
  in 5 or 6 iterations on the book's. A perfect separation solved 82, in 17 and 19.
- **13 cases were solved by neither.** Nearly all are dry DMF with a feed of 60% benzene,
  where everything together is one liquid. With one stage that means no answer. With more
  it isn't proved.
- **ChemSep's solver can't be a second reference.** It takes the case from a script, then
  stops on a number that isn't one. No criterion needed it.

### The installer

**NSIS can draw a window of our own.** `installer/window.nsi`, built with the NSIS that
Tauri downloads, is one window at our size with Windows 11's own buttons, the logo, and a
light and a dark theme. It installs nothing. What it showed:

- Windows gives the default button a blue edge, not a blue fill. The mockup follows it.
- A colour held in a variable is read as black, so each theme's colours are written out.
- NSIS brings its Back button back on every page after the first, so it's moved out of sight.
- The laptop's screen is at 100%. The other scales and the contrast themes wait for step 17.
- reflux's settings are in the web view's store, `AppData\Local\dev.reflux.app`, so that
  folder is what an uninstall leaves.

### The mockups

`reflux-extras/m16-forms/index.html`, with a picture of each page in `img/`. Approved on
2026-12-29, but for the installer's wording, which the owner wanted professional, as other
programs' is. Its ten pages were reworded the same day, and step 17 takes its words from
them. The README lists the choices approved. The lines and symbols are drawn by the application's own code,
and the numbers are reflux 0.13.0's and these spikes'.

No code of reflux's changed in step 0, so no tests ran. The V probes pass `v fmt -verify`
and `v vet`.

## Bundle B, written up

Steps 1 to 6, built together (2026-12-29). Nothing in it amends a decision. D16 is clarified:
how a message carries its numbers, and that the application shows them to five figures.

### Step 1: reactions, reactors and vessels

- **`reflux kinetics check` and `explain` read any format,** so they run on what the
  application writes. So do fits. They refused 4 and later because the formats were typed into
  the readers. Now one table says which sections a file may have since which format
  (`other_sections`, `flowsheet/reactions.v`), and a test reads a flowsheet of the newest
  format, whatever that is.
- **A Gibbs reactor whose feed can't change gives it back.** Two things were wrong:
  - Water alone can't make hydrogen, since nothing there can take its oxygen, but it takes
    two elements' rows together to show it. `reach` (`equilibrium/equilibrium.v`) now finds
    what a feed can make, by a small quadratic programme.
  - Water at 900 K does come apart, by a few parts in 10⁸. The elements' rows are then all
    but proportional, and what tells them apart was lost to rounding. If the usual way fails,
    it begins again with the rows rewritten by the species there's most of.
- Held to: all 63 feeds that six species allow (methane, water, hydrogen, CO, CO₂, oxygen).
  Which species each can make is counted by brute force over the reactions, and every answer,
  at 900 K and at 300, is within 1.5e-13 of each reaction's own ln K.
- **Left for later** (`deferred.md`): a feed with a millionth of something in it is still
  refused now and then by the balance check, 2 of 1,890 tried.
- **A vessel's second start is two different phases.** Each component is shared by Wilson's K,
  so that the vapour gets half the moles, at the pressure where the two would balance. Of 200
  vessels started hundreds of kelvins off, 195 or 196 are now solved, where 163 to 167 were.
  One state still hangs on the compiler's rounding, where four did.

### Step 2: asked for the impossible

- **A feed warmed by its own product solves,** by all five methods, in at most 4 passes. The
  exchanger still refuses an empty side. While a recycle's tears are moving, though, a refused
  unit may name another to be calculated in its place (`flowsheet/stand.v`). An exchanger's
  lets its streams past each other, or exchanges nearly all they have.
  - **No answer has a stand-in in it.** Tears that close with one still there are refused, in
    the exchanger's own words. If the passes run out first, the message adds what still
    couldn't be done. A unit written in Python that fails there keeps its own words, its
    traceback's last line last.
  - It's more than step 0 tried. Letting the streams past isn't enough where a reactor gives
    heat, not a temperature: the feed never gets hot enough to start. Exchanging what there is
    gets it there.
- **A column is held to its feeds before anything's solved** (`within_feeds`,
  `columns/specs.v`): its products' flows, any one component's, and a mole fraction. 101 from
  a feed of 100 took 17 s to fail. It's now refused at once, "distillate is asked for at
  101 mol/s, and its feeds bring 100 mol/s".
  - On a recycle that begins empty, the refusal says so, and that an `[estimate]` may reach an
    answer. A test follows that advice, and it does.
- **An exchanger's outlet past the other side's inlet** is refused as that, with both
  temperatures.

### Step 3: refusals in your units

- **Every amount in a message is written one way,** `quantity.said`: six figures and SI's
  unit. About 260 messages were changed. "333.33333333333337 mol/s" and "1e+06 Pa to
  500000.0 Pa" are gone.
- **The application shows them in the units chosen.** What `said` writes, `quantity.amounts`
  reads back, even from inside a longer message. The service sends each message in your units
  beside the report, and the report stays the command's own, byte for byte.
- With bar chosen, a valve asked for 110 bar from 30 says "can't raise 30 bar to 110 bar". In
  field units it says "435.11 psi to 1595.4 psi".
- A difference is written in words, "375 kelvins apart", so that it isn't converted as a
  temperature.

### Step 4: the application's small ones

- **A whole phase envelope** no longer says "ended". One cut short says "ended early", and why,
  on the command line too.
- **A splitter's shares:** change one and the last of the others takes what's left, however many
  outlets there are.
- **A feed's percentages** are kept as typed: `"50 %"` stays that in the file. So does a vapour
  fraction.
- **A shortcut column's design** has its equilibrium stages, the stages a column's form would
  want, the feed stage counted the same way, and the relative volatilities. The two fields that
  shared a name are "Light key distilled" and "Heavy key distilled".
- **Models in a narrow window** keeps everything inside its pane, and the count in Components
  stays on one line.
- The `column-design` lesson's words and pictures follow the new names. The `heat-exchanger`
  lesson's words follow step 2's new refusal, and step 3's units.

### Steps 5 and 6: PC-SAFT and CPA

`tools/gen_m16_bench.py`, v0.13.0, this version and FeOS in five turns on one machine:

| | v0.13.0 | Now | FeOS | Criterion 2 |
|---|---|---|---|---|
| PC-SAFT, PT flash of a natural gas | 9.34 ms | 1.19 ms | 1.13 ms | at most 1.25 times FeOS's: **1.05** |
| PC-SAFT, its envelope | 844 ms | 125 ms | 230 ms | at most half: **0.15** |
| PC-SAFT, F and its first derivatives | 12.5 µs | 1.08 µs | | |
| CPA, PT flash of water and methanol | 24.6 ms | 2.25 ms | | at most half: **0.09** |

DWSIM's PC-SAFT flash takes 1.96 s.

- **What was done** is D3: T and n's part once a flash's volume search (`SaftMix`, `CpaMix`),
  the gradient by hand and generic over a number and a `numeric.Jet`, and a sweep of it for
  each second derivative (`eos/gradient.v`). `design.md`'s "One gradient, swept" has it.
- **The association is solved another way too.** It's Newton in ln X with Michelsen's diagonal,
  which every row's diagonal outweighs, so it needs no pivoting and nothing is allocated.
  Starting from the last volume's fractions saves a quarter of its steps. It never had to begin
  again, at 288,000 random volumes over ten orders of magnitude, so nothing in it tries to.
- **The values:** within 1.2e-13 of mpmath's, on both models, as M12's were. Against M12's own
  hyper-dual form, which stays as the tests' second opinion (`eos/hyper.v`), every derivative
  agrees to 2.6e-12 at 1,008 states.
- **Nothing else moved or slowed.** 40 flowsheets by their own method, v0.13.0 and this version
  in turns: every product's flows are the same bits but `cpa_decanter`'s, which solves in a
  tenth of the time. The median is 0.99 times v0.13.0's, the slowest 1.07.
- **Found:** a compound with only acceptor sites, by itself, has nothing to bond with, and my
  first version crashed on it. The search for a volume found that, and each model has a test of
  it now.
- **Found:** every state in M12's fixtures has one mole in all, so none of them would notice a
  missing N. The second opinion is now asked at 2.6, 1 and 0.01 moles.

### Planted mistakes

| | Planted | Caught | After a test | Code went | Explained |
|---|---|---|---|---|---|
| V, steps 1 to 4 | 75 | 59 | 4 | 9 | 3 |
| V, steps 5 and 6 | 70 | 62 | 2 | 1 | 5 |
| Stryker, the application's changed lines | 302 | 289 | 2 | 5 | 6 |
| Stryker, the licences' tool | 120 | 92 | 16 | 4 | 8 |

- **Code that went** for want of anything to notice it: a special case for one species, which
  the general search covers; the pressures a stand-in took off streams that no answer keeps;
  two more of its cases; a retry of the association that never ran; and a step of six-figure
  rounding that a logarithm is never wrong enough to need.
- **The explained in V.** Five guard against what was never seen, or cost steps and not
  answers. One keeps a loop that needs no stand-in on the steps it took before. One is a held
  pressure that Newton's first step puts right anyway. One is a tie at the sixth figure that
  another C library may round the other way.
- **The licences' tool:** another 149 are in what reads the packages' folders and asks Cargo.
  Each build of the installers runs that, and no unit test does.

### Checked

- **The full tcc check:** 247 test files in 53 minutes. 244 passed, and the other three once put
  right: two quoted a message's old wording, and one asked a column for more than its feed to see
  Newton fail, which is now refused before it. Format, vet, the build and the smoke runs pass.
- **From Python:** 296 tests. 293 passed in the last whole run, and the other three once put right:
  they quoted a message's old wording.
- **The application:** 1,750 unit tests, the 88 browser tests with the parity table, and all
  eighteen lessons, their steps done in the window. One browser test raced Auto-solve's answer,
  which opens the results and so narrows the form it had just scrolled. It waits for it now.

### For 0.14.0's CHANGELOG entry

- **Fixed:** the faults of steps 1, 2 and 4, each by what a user saw. A feed warmed by its own
  product comes first.
- **Changed:** every message writes its amounts to six figures with SI's unit, so a script that
  matches a message's words may need a look. The application shows them in the units chosen.
- **Changed:** `reflux envelope` says "ended early", and only of an envelope cut short. The
  report's `ended` and `complete` are as they were.
- **Changed:** a run's answer from `reflux serve` may have `said` beside its report
  (`docs/service.md`), and a shortcut column's `design` table has other columns.
- **Faster:** PC-SAFT and CPA, with the table's numbers.
- **The installers** hold the licences of everything in them, and the release has the same file.
- **Golden reports:** `cpa_decanter.json`'s numbers moved by rounding, 3e-14 of each at most.
  In `two_columns.json`, `psrk_absorber.json`, `cat1.json` and `reformer.json` only the notes on
  transport are written another way, "600 K" for "600.0 K". The other fourteen are the same
  bytes.

## Bundle C, written up

Steps 7 and 8, built together (2026-12-30). Nothing in them amends a decision. D5 and D6 are
clarified in their table, approved the same day: what a `[loop]` may give, and where a loop counts
as open.

### Step 7: closed loops solved

- **A fridge can be drawn as the loop it is.** A `[loop.NAME]` names one of its streams and says
  what goes round, as a feed does: a flow and fractions, or each compound's own flow (D5). Newton
  finds the pressure and the enthalpy that stream comes back with. File format 11, report
  format 10.
- **Criterion 3 is met.** Each loop is held to the same units drawn as a line, cut at its stream,
  every flow, P and enthalpy within 1e-9: the fridge, the steam cycle on IF97, the chiller through
  an exchanger and the cascade. So are a two-stage fridge on a mixture, hot gas let back to the
  suction, a loop beside ordinary recycles, and one across two models.
  - **A fridge whose liquid warms its own suction** closes with one `[loop]`, at any of its six
    streams. Step 0 left that to be shown.
- **It starts from what its units say:** the pressure and the temperature that the last units before
  the stream set. The four flowsheets of criterion 3 are right at that first guess. From 60 K
  and 9 bar off, the fridge takes at most 6 steps.
- **A loop with something left open is refused with what would settle it,** by its own equations:
  "nothing sets the pressure in the closed loop of valve, evaporator, compressor, condenser: each
  unit there says only by how much it changes it. Give one the pressure it leaves at, its
  outlet_P". The hot water of step 0 has a message of its own at last. The line is drawn at a
  least singular value of 1e-4 (D6).
- **It's checked besides:** what comes back is what left, each compound of it, so a reactor in a
  loop has to be undone by another; and its heat and work add up to nothing.
- **An unfinished one is saved.** A loop drawn before anyone says what goes round it loads from
  format 9, and only its solve is refused. The application lists it as not finished.
- **On the diagram,** a `[loop]` keeps up with its streams. Renamed, it follows. If the unit that
  makes its stream is deleted, it moves to the next stream, or the nearest before, with a note.
  A compound taken out of the flowsheet goes from it too, the rest scaled to 1.
- **The report** has each loop's units on the way round, its state, and the heat and work each
  unit gives it. The table says so in a line.
- A run through time refuses one (D18).

### Step 8: closed loops varied

- **What goes round can be varied,** by a specification, a study or an optimisation, as
  `loop.refrigerant.flow`. The fridge takes 10 kW from its cold side at 0.83193 mol/s, step 0's
  answer.
- **Where Newton has nothing to go by,** the value is looked for with the loop closed at each. A
  chiller given 2 mol/s leaves its suction wet, whose temperature doesn't move with the flow. The
  search walks from the file's value towards each bound. Where a loop stops closing, too little
  propane for the gas, it halves the gap.
- **Its derivatives are exact:** 1,067 of them, over six flowsheets, within 2.5e-8 of differences.
- **A first guess can't be varied,** since no answer depends on it, and asking says so.

### What it found

- **In released versions,** and left for later (`deferred.md`): a specification written as a
  temperature or a pressure less something, `product.T - 210 K = 0 K`, is refused at its right
  answer, and has been since v0.4.0. `product.T = 210 K` is met.
- **In its own first version,** each put right with a test:
  - The same fault for heat and flow, on a loop alone: the scale a specification is judged by was
    taken before the loop had a temperature. A planted mistake that no test noticed led to it.
  - With its condenser deleted, a loop's valve couldn't be deleted after it, since the `[loop]`
    had nowhere to go.
  - What was reported could be what a wild guess came to, a pump refusing steam that nobody sent
    it. It's now always what came of the likeliest.
- **A fault in V:** `f(g()?)`, where `g` gives a `?&T`, hands `f` a pointer to something else
  (`v-for-go.md`).
- **Left for later:** a loop known where only part of it goes, the liquid of a flash drum say, may
  not close. The message says where to name it instead.

### Planted mistakes

| | Planted | Caught | After a test | Code went | Explained |
|---|---|---|---|---|---|
| V, steps 7 and 8 | 134 | 73 | 49 | 10 | 2 |

- **All of them are compiled into one copy,** each asleep until an environment variable names it.
  Building one at a time took three minutes each.
- **What got through first** was mostly the first guess, since Newton puts a wrong one right. So
  each guess is now held for itself, and so is the number of passes a loop takes.
- **The two explained** are in the check that heat and work add up to nothing. Every unit's own
  balance is checked before it, to less than that check allows, so nothing we can plant reaches
  it. It stays, since it's what D6 promises of an answer.

### Speed

- **No solve does more work.** Every flowsheet without a closed loop takes the passes it took, and
  finding out that it has none takes 2 to 5 µs of solves of 20 ms and more.
- **Yet an optimised build is slower by 5 to 15%** on the four flowsheets looked at closely, against
  v0.13.0 and against bundle B alike. gcc stops inlining once a program has grown by so much, and
  this bundle took ours past that: functions nobody touched, in `thermo`, `flash` and `numeric`,
  came out differently.
- **With that limit raised** the same source takes v0.13.0's time again: 1.00, 0.99, 1.00 and 1.04 of
  it, against 1.14, 1.15, 1.06 and 1.11. The program is then 6.3 MB for 4.6.

  | Flowsheet | Bundle B | Now | Now, the limit raised |
  |---|---|---|---|
  | `no_recycle` | 0.98 | 1.14 | 1.00 |
  | `reference` | 0.97 | 1.15 | 0.99 |
  | `natural-gas` | 0.98 | 1.06 | 1.00 |
  | `interlocking` | 0.99 | 1.11 | 1.04 |

- **It's step 19's to settle,** since the next bundles grow the program again: the limit, for every
  program we give out (`--param inline-unit-growth=200 --param large-unit-insns=200000` here), or
  marking the few functions that matter. Criterion 11 can't be met without one of them.
- The laptop was busy, and v0.13.0 timed against itself came out between 0.92 and 1.09. So each
  figure is sixty rounds in turns, and its quickest quarter.

### Checked

- **Everything the change can reach:** 134 V test files in 50 minutes, by `affected.vsh`. 128 passed,
  and the other six once put right: five held a count, a list or a drawing that the four new
  flowsheets and `loops` add to, and in one a name of ours clashed with a test's. Format, vet, the
  build and the smoke runs pass. No full tcc check, by D23.
- **From Python:** 312 tests. 308 passed in the whole run, and the other four once put right: they held
  the old format's number, or how many goldens there are.
- **The application:** Vitest 1,750, svelte-check, lint and Prettier, and the browser tests 88. Only the
  examples' drawings changed, each with an empty `loops`.
  - The browser tests start whatever `pnpm sidecar` last built. Mine first ran against yesterday's.
- **The goldens:** 19 written again, and nothing in them moved but the format's number and `loops`.

### For 0.14.0's CHANGELOG entry, besides

- **Added:** closed loops. A fridge, a steam cycle or anything else that nothing is fed to can be
  drawn as the loop it is, with a `[loop.NAME]` that says what goes round. A specification, a
  study or an optimisation can vary how much. From Python, `loop()` writes one.
- **File format 11,** for `[loop.NAME]`. A file without one needn't move to it.
- **Report format 10:** `loops`, and each block's own. A script that reads a report's `format`
  may need a look.
- **Golden reports:** every one is written again for the format's number and its empty `loops`, and
  no other number moved. Four are new: `fridge.json`, `chiller.json`, `cascade.json` and
  `steam_cycle.json`.
## Bundle D, written up

Steps 9 and 10, built together (2026-12-30). Nothing in them amends a decision. D8 to D11 are
clarified in their table, approved the same day: what a curve's name stands for, what can be
varied, where each estimate holds, and what a cut can't do. M7's D7 gains a last way into a column
with one end, approved with them.

### Step 9: cuts

- **An oil's cut is a component like any other.** `[cut."gas oil"]` gives where it boils and how
  dense it is, by specific gravity or API gravity, and the rest is estimated (D9). Whatever has
  been measured is typed beside them, and used in the estimates that rest on it.
- **Criterion 4's correlations are met.** Each is within 1.3e-15 of mpmath's at 30 digits, and
  4.4e-16 of DWSIM's own functions. The critical points of eight published petroleum fractions
  come out as their source prints them, to 0.1 °F and 0.1 psi, and nine measured molar masses
  within 5.9% on average.
- **On 141 of reflux's own hydrocarbons,** each taken for a cut, the mean errors are:

  | Molar mass | Tc | Pc | ω | Cp at 300 K | PR's vapour pressure at Tb | 50 K below |
  |---|---|---|---|---|---|---|
  | 4.0% | 0.71% | 4.3% | 0.030 | 5.8% | 0.73% | 2.8% |

  They're held as numbers that can't grow, and `data-quality.md` has them with each one's worst.
  So are the 14 hydrocarbons whose data in ChemSep disagree with themselves, step 0's to record.
- **What it can't do, it says by name** (D11). It has no formula, heat of formation, groups or
  viscosity. The cubics and LKP take one, and every other model refuses. A Gibbs reactor wants it
  in `inert`. A report leaves its transport properties out, and Ergun's drop is refused.
- **Beyond what the correlations were made for,** it solves with a warning.
- **DWSIM differs in three places,** none of them in what's compared: its ω above a reduced
  boiling point of 0.8, its Cp for a Watson K from 10 to 12.8, and a second copy of its
  correlations with a Pc 9.87 times too high and a negative molar mass for *n*-heptane.

### Step 10: curves

- **`[assay.naphtha]` is a distillation curve,** true boiling points or ASTM D86, cut into up to 50
  parts of equal volume. The D86 method's constants have a source now: Wauquier's book, whose
  worked example comes out to the figures printed, but at 10%, where it prints 33.4 °C and the
  method gives 33.47.
- **A curve cut up and put together again is the curve** (criterion 4). The cuts' mean boiling
  point is the curve's, their densities add up to the whole's, and in fifty cuts each is on the
  curve but where it bends.
- **Its name stands for its cuts everywhere:** in a feed, by moles or by mass, a separator, a
  pair's kᵢⱼ, an expression, and a column's specifications. `distillate.x[naphtha] = 0.01` solves
  as the same thing written out cut by cut.
- **What an oil is made from can be varied,** by a study, an optimisation or a reconciliation:
  `assay.naphtha.temperatures[3]`. All the flowsheet's properties move with it, so the file is
  read again at each value, to the same bits as the file typed so, and the derivatives by it are
  differences that say they are. The rest stay exact.
- **Seader's two absorbers solve** (criterion 4), on an oil of ours, since the book says nothing of
  its own but the name: 200 °C and a specific gravity of 0.80, 159 g/mol.

  | Lean gas of Example 10.4, lbmol/h | Methane | Ethane | Propane | *n*-Butane | *n*-Pentane | Oil |
  |---|---|---|---|---|---|---|
  | reflux | 148.1 | 278.3 | 107.4 | 1.73 | 0.265 | 0.366 |
  | the book | 147.64 | 276.03 | 105.42 | 1.18 | 0.21 | 0.05 |

  Its gas leaves at 149.97 °F against 150, and its oil at 143.74 against 143.7. Example 10.8's
  reboiler takes 11.45 MBtu/h, where the book has 11.35, 10.98 and 15.64 by three ways, and its
  bottoms leave at 344.6 °F against 346.4, 338.5 and 380.8. The differences are numbers that can't
  grow.
- **A new golden besides,** `naphtha_stabiliser`: propane, butane and a naphtha by its D86 curve, in
  a column of 14 stages, with a study of the butane left in it.

### A way into a column with one end

Example 10.8 didn't solve at first, with the cut or with *n*-undecane in its place. Asked for
its bottoms' flow, Newton wandered. Asked for a boil-up ratio, a duty or a purity, it came home
in a few steps.

- So a column with a reboiler or a condenser alone, which nothing else solves, is solved with a
  boil-up ratio of 1, or a reflux ratio of 2. Its own specification is then walked in from there.
- It solves any flow of bottoms from 600 to 1000 lbmol/h. At 550 and below, and at 1200, there's
  nothing to find, or it isn't found, and the refusal says how far it got. That takes up to half a
  minute on tcc.
- **Every column solved before has the same answer to the bit,** since it runs last.

### In the editor's service

The application's forms are step 16's. What they'll ask is here: cuts and curves put in, renamed
with all that names them, and taken out with their table; what each one is, on hover; completion;
the Components list with each number's source; and what a study may vary.

### What it found

- **In released versions:** `kij_overrides` with an unknown second compound pointed at the
  first. It's said at its own key now. And the compounds a pair names are coloured, hovered and
  completed as compounds, which they weren't.
- **In its own first version,** each put right with a test:
  - A curve renamed took quotes it didn't need into a study's expressions.
  - Columns that fail took up to 100 seconds, since each shorter column tried its own walk.
  - A report quoted a solver's residuals, which differ from compiler to compiler.

### Planted mistakes

| | Planted | Caught | After a test | Code went | Explained |
|---|---|---|---|---|---|
| V, steps 9 and 10 | 147 | 118 | 21 | 3 | 5 |

- **What got through first** was mostly what a refusal, a note or a warning says, and a D86 curve
  measured over part of the way.
- **The three whose code went** were checks nothing could reach.
- **The five explained:** a check that a number written into the file reads back the same, which it
  always has; a curve's shares in a unit's own derivatives, which are all 1 until step 13's reactor; and
  three that change only how long something takes.

### Checked

- **Everything the change can reach:** 167 V test files in 76 minutes, by `affected.vsh`. 159 passed,
  and the other eight once put right. None had found a wrong answer:
  - Six held a count, a list or a message's words that the two new flowsheets, or `cut` and `assay`,
    add to.
  - Two took one thing for another: a curve's cut for a name the file lists, and a suggestion at a
    message's end for another message.
  - One of them, the report's, now holds the keys of `components[].cut` and `assays` to
    `report-format.md` as well, which had packed several into a row.
  - The derivatives' test took in what the lessons' script leaves on this machine, 198 flowsheets
    where CI has 55. It takes the same 55 everywhere now.
- **Format, vet, the build and the smoke runs** pass. No full tcc check, by D23.
- **From Python:** 320 tests.
- **The application:** Vitest 1,750, the browser tests 88 on a fresh build, and all eighteen lessons.
- **The goldens:** no old one moved. `tools/gen_m16_cuts.py` writes its fixture again byte for byte.

### For 0.14.0's CHANGELOG entry, from this

- **Added:** petroleum cuts. An oil can be given by where it boils and how dense it is, a `[cut]`, or
  by its distillation curve, an `[assay]`, true boiling points or ASTM D86. A curve's name stands for
  all its cuts wherever a component is named. A study, an optimisation or a reconciliation can vary
  what one is made from. From Python, `cut()` and `assay()` write them.
- **File format 11** has them too, and **report format 10** gives each cut's numbers, with which are
  estimates (`components[].cut`), and each curve (`assays`).
- **Added:** a column with only a reboiler, or only a condenser, that couldn't reach its specification
  from its own start is now led to it from an easier one. Its report's `method` ends "from
  boilup_ratio = 1" or "from reflux_ratio = 2".
- **Fixed:** a `kij_overrides` pair whose second compound isn't known is refused at that name, where it
  was at the first.
- **Changed:** the compounds a pair names are coloured, explained and completed in the editor, as
  they are elsewhere.
- **Golden reports:** two are new, `oil_absorber.json` and `naphtha_stabiliser.json`. No other moved.

## Bundle E, written up

Steps 11 to 13, built together (2026-12-30 and 31). D11 is amended: a petroleum cut has an estimated
viscosity and surface tension, so a pipe can carry an oil, approved on 2026-12-30. D13 and D15 are
clarified in their table.

### Step 11: tray efficiencies

- **A column's trays can be real ones.** `efficiency = "72 %"` is every tray's, and a row in
  `efficiencies` gives a run of stages its own. The condenser and the reboiler are never touched.
- **At 100% nothing moved** (criterion 5): a tray with no efficiency has the equation it always had, so
  every column golden is the same to the bit.
- **ChemSep agrees** (criterion 5) on four columns: its own example with an efficiency, Seader's exercise
  8-27, and three of M7's given one. On its K values alone the depropanizer with 70% trays is
  within 1.0e-7 K, and an absorber whose gas enters partly liquid within 2.7e-6 K. Four idealised columns are
  mpmath's to 40 digits.
- **A feed's liquid below the bottom stage never meets a stage in ChemSep.** It leaves with the bottoms.
  reflux's enters the stage. The comparison follows ChemSep's there.
- **It's solved with perfect trays first,** then brought to the real ones, in one go or in steps. Trays of 5%
  take 21 iterations, 70% ones 3 to 6. What only real trays could meet, a poorer distillate than
  perfect ones can make say, is solved from the column's own start.
- The final check works each tray's efficiency out again from its two vapours.
- A vapour that leaves such a tray isn't at its own dew point, so its stream, which is always in balance
  with itself, is a little warmer with a little liquid in it.

### Step 12: the pipe

- **One phase or two, at any slope,** with fittings, a rise and heat by a U or a duty. It gives its profile:
  T, P, vapour fraction, speed, how full of liquid it is, the flow's pattern and the friction factor
  at each place. The application plots any of them already.
- **Criterion 6 is met.** The friction factor is mpmath's to 2.2e-16 and Beggs and Brill `fluids`' to 2.5e-15. A
  gas at constant T follows its closed form to 2.9e-11 where heat passes the wall freely, and a
  pipe full of liquid that doesn't flow gives ρgh.
- **DWSIM's pipe differs in seven ways,** each found in its source and listed at the head of
  `flowsheet/pipe_dwsim_test.v`. By its own formulas its steps come out to 4.8e-6. With the seven allowed
  for, its friction is within 0.15% of reflux's in a gas or a liquid, and 0.07% in two phases.
  - Four are to report: Chen's friction factor with a power in the wrong place, g counted twice in the
    liquid's velocity number, each step's loss taken at its start, and nothing taken from the
    enthalpy by the rise.
- **A gas's speed counts inside the pipe only.** A stream has no speed in reflux, so its ends are at rest.
- **What can't be is refused, with how far along:** the speed of sound, no pressure left, or two liquids.
- **A cut's viscosity** (D11) is Twu's of 1985, its gas's Lucas's, its surface tension the API's. On 141
  hydrocarbons the liquid's viscosity is 13% off on average and 89% at worst, the gas's 3.6% and 16%, and
  the surface tension 3.5% and 21%. They're numbers that can't grow, in `data-quality.md`.
  The two oil goldens gained a viscosity and a surface tension by it, and nothing else in them moved.

**Making it quick enough.** Proving a state stable costs twice what finding it does, and a pipe asks for
hundreds.

- `flash.Following` goes from each place to the next, looking only for the phase nearest to
  appearing. What it keeps in the profile is proved by the whole test. A pipe that
  followed one phase past the place another came out is integrated again with every place proved.
- The outlet is a stream's, so a PT flash that knows nothing of the way has to find the same phases.
- In a run through time, what a valve with a pipe before it lets through is found by secants, and the
  pipe is differenced, two solves for each thing that moves, only where the integrator wants its
  Jacobian.
- **Next to nothing flows while a valve beyond a pipe shuts,** and the wall then brings it to the
  outside temperature at once, which is stiff. A pipe with over 100 transfer units is known for that before
  it begins, where finding out took a thousand steps each time. A trickle is given a billion at
  most, which it can't be told from, so its answer is good down to 1e-20 mol/s.
- **A pipe gives up after 1,000 steps,** where a hundred is a lot, and says so. One that could go nowhere took
  the integrator's own 100,000, over half an hour. A gas that starts to condense as it nears the speed of
  sound does that.
- **What it comes to:** a pipe is about 50 ms, half what proving every place takes. A run of ten quiet minutes
  through one takes 2 s, from 36, and half an hour with two changes in it 38 s, from over 90.

**Found on the way,** and in v0.13.0 too: the stability test misses the vapour up to half a kelvin
above where two liquids start to boil together. A stream's flash finds it, but a vessel in a run through
time may boil that late (`docs/deferred.md`).

### Step 13: the yield reactor

- **Products by their measured mass,** of all that's fed, of one reactant, or of what's used of it.
- **Criterion 8 is met.** It keeps mass to 1e-13, and warns of each element that's out, by how much. The new
  golden's furnace makes 0.014% more hydrogen than it's fed, say.
- **One product may be the `rest`,** so that a study can vary one yield alone.
- **With a cut in it, it needs a heat of reaction,** since a cut has no heat of formation. What the
  streams' enthalpies lack for it is an energy stream of its own, `formation`.
- Its derivatives are exact. In a run through time it settles at once, as the pipe does.

### Everywhere else

- **Two new goldens:** `cracker`, an ethane furnace between two pipes, and `real_trays`, benzene and toluene.
- **The editor's service** gives their tables, and the C API, Python's builder and the command line take them
  with no change. Their forms, symbols and places in the palette are step 16's. Till then the
  application draws one as a plain box, as it does a Python unit.

### Planted mistakes

| | Planted | Caught | After a test | Code went | Explained |
|---|---|---|---|---|---|
| V, steps 11 to 13 | 227 | 158 | 48 | 2 | 19 |
| Stryker, the application's changed lines | 26 | 26 | 0 | 0 | 0 |

- **What got through first** was mostly the state followed along a pipe, where a wrong turn costs a flash
  and not an answer, and what the yield reactor refuses. A run through time forgave wrong derivatives and
  only took longer, so they're held to differences now, 1.2e-7 apart.
- **The code that went** said a pressure lost is a difference, though no set shows a gauge pressure, and
  looked for an empty stream where the heat is already none.
- **Fourteen of the explained cost time alone:** where the followed state starts from, and the ways a run
  through time saves solves. Two sit before a check that refuses the same thing. The other three set to nothing
  what is nothing already, or what nobody reads again.
- **A mistake that only made something slow was run again with a longer limit,** and then held by a test of
  its own. That's how the pipe that never gave up was found.

### Checked

- **Everything the change can reach:** 219 V test files in 65 minutes, by `affected.vsh`. 215 passed, and the
  other four once put right: two held a list that a new module or the new keys add to, one said that
  only a cut is ever differenced, and one called a function that had gained an argument. The pipe's
  last changes came after, so the twelve files with a pipe in them were run again. Format, vet, the
  build and the smoke runs pass. No full tcc check, by D23.
- **From Python:** 328 tests.
- **The application:** Vitest 1,751, svelte-check, lint and Prettier, and the browser tests 88. One picture
  changed, light and dark: New plot offers a pipe's profile.
- **The lessons:** all 18 right, with nothing to change.
- **Speed:** 44 flowsheets against bundle C's build, gcc's inlining limit raised in both. Every answer is
  the same to the bit, at 0.98 of the time at the median, and none is over 1.10 once the noisy ones were
  timed again. That program has no columns in it, so step 19 times those.

### For 0.14.0's CHANGELOG entry, from this

- **Added:** tray efficiencies. A column's `efficiency`, or `efficiencies` for runs of stages, is
  Murphree's, on the vapour.
- **Added:** the `pipe`, for one phase or a gas and a liquid, at any slope, with its profile.
- **Added:** the `yield_reactor`, whose products are given by their mass.
- **Added:** a petroleum cut's viscosity and surface tension, as estimates.
- **File format 11** has all three, and **report format 10** `units[].pipe`, `units[].yields` and
  a stage's `efficiency`.
- **Golden reports:** two are new, `cracker.json` and `real_trays.json`. Every other has the two new keys,
  `null`, and no number moved.

## Bundle F, written up

Step 14 (2026-12-31). D14 is amended, approved the same day: how an extractor gets to a hard answer, and what
a refusal says.

### Step 14: the extractor

- **Its stages are a column's,** with a second liquid where the vapour was. The equations, their Jacobian, the
  check from scratch and the derivatives are the columns' own. Only its start, its steps and its refusals
  are new (`columns/extractor.v`).
- **Criterion 7 is met:**
  - Seader's 10.5, both cases: every flow to the figures printed, and all but three of the 40 mole fractions
    too, those by one or two in the last.
  - A second source, mpmath at 40 digits, solves six cases of its own: every flow of every stage agrees to
    3.5e-15 of what's fed.
  - One stage is the decanter's answer to 1e-11, and five are five decanters joined in reflux to 1e-9.
  - Every stage is checked from scratch on six systems and four kinds of model: NRTL, UNIFAC-LLE, CPA and PSRK.
    Each stage's flash, which knows nothing of the rest, finds the same two liquids.
- **The extract is the liquid with more of the solvent in it,** never the lighter or the heavier.
- **Its report** has every stage's T, P, flows, fractions, K and duty, what share of each component the
  solvent took, and what share of the solvent was lost.
- **Its derivatives are exact,** and it starts a recycle's next pass from its last.

**When there's no answer, it says which stage and why:**

- The feed and all its solvent make one liquid: the last stage would have no raffinate, or the first no extract. It
  says whether less solvent would help, or more.
- **One stage's two liquids become one while the whole still makes two.** The first stage gathers what's
  taken out, so with too little solvent its liquids grow alike. I'd taken it that two liquids together
  were enough, and a sweep near the edge showed they aren't. It says how much solvent it needs: "stage 1's two
  liquids would mix: they become one at about 1.32 times its solvent".
- **Of 175 seeded cases near the edge,** 154 are solved and 21 refused so. Each of the 21 has an answer with 1%
  more solvent than it names, and none with 1% less.

**Getting there:**

- Newton starts every stage from the two liquids that everything makes together. Each flow moves by a factor
  of five at most a step, with no line search: one case took 48 steps with it and 12 without.
- Where that fails it's led from the answer with 2 to 16 times the solvent, in up to 23 steps.
- A strong solvent leaves the last stage a part in 1e47 of the acetone it took out, so the steps allowed grow
  with the stages.

### Found on the way

**A fault in v0.13.0: a column's derivatives by a component it isn't fed yet were wrong** where its liquid is
far from ideal. Asked how a column of methanol and water answers to its first propanol, it said 7e43 where the
answer is −1.18. It reached a sensitivity by a flow of zero, and Newton on a recycle as a component begins to
come round. M13's tests had only hydrocarbons for it. It's put right for both units, and held by a test on UNIFAC.
The flash's own derivatives were right: a drum and a decanter were asked the same.

**A PT flash next to a plait point** can give up on two liquids that are nearly alike (`docs/deferred.md`).

**A file with two keys on one line was read** in a table such as `[[model.pairs]]`, `a = "x"b = "y"`, though
TOML forbids it. That's V's parser, in v0.13.0 too. The command line solved such a file and the application called it
wrong. Both refuse it now, at its line. The new golden has six such tables, and the service's fuzz test found it there.

### Everywhere else

- **A new golden,** `extraction`: benzene taken from heptane by DMF and water, then the raffinate washed with
  the water that the solvent needs, on a recycle.
- **The application draws its plot already:** any component through the stages, in both liquids, or the flows. The
  one the solvent takes best comes first. Its form, symbol and place in the palette are step 16's.
- **A run through time refuses one,** by D18.
- The C API, Python's builder and the command line take it with no change.

### Planted mistakes

| | Planted | Caught | After a test | Code went | Explained |
|---|---|---|---|---|---|
| V, step 14 | 138 | 107 | 22 | 7 | 2 |
| Stryker, the application's changed lines | 129 | 123 | 1 | 1 | 4 |

- **What got through first** was mostly how a hard answer is reached, which no test asked for: three tests
  near the edge hold it now, with the steps each may take. The report's K, duty and shares were compared
  with nothing.
- **The code that went** made the way there longer. Growing its steps and holding its guesses back took a quarter
  more of Newton's iterations on the 38 hard cases, and leading from less solvent was never needed.
- **The two explained in V:** a limit on Newton's iterations three times as long, which costs time alone, and
  scaling a trace whose feed doesn't move, which gives the same derivatives by other bits. The four in the
  application stand in for a column of a table that's always there.

### Checked

- **Everything the change can reach:** 147 V test files in 88 minutes, by `affected.vsh`. 142 passed, and the
  other five once put right: four counted the flowsheets or the unit types, and the fifth found the two keys on
  a line. The loader changed after that, so those five and 80 more that read a file's text were run again, and
  passed. So do format, vet, the build and the smoke runs. No full tcc check, by D23.
- **From Python:** 332 tests.
- **The application:** Vitest 1,756, svelte-check, lint and Prettier, and the browser tests 89, one of them new.
  New plot's picture changed, light and dark, for the extractor's profile, and that profile has its own. A plot's
  preview now gives an axis its short name, and dots on a plot's edge are drawn whole.
- **The lessons:** all 18 right, with nothing to change.
- **The answers and their speed,** against bundle E's build. 73 solves, studies and optimisations give the same
  answers to the bit, each earlier flowsheet of `testdata` and the examples among them. 45 flowsheets take 1.01 times the time at the
  median, and none over 1.05 once the noisy ones were timed again. The eleven with columns take 0.93 to 1.04 of it.

### For 0.14.0's CHANGELOG entry, from this

- **Added:** the `extractor`, liquid–liquid extraction in counter-current stages, held at a temperature or with
  no heat added, on any model that makes two liquids.
- **Fixed:** how a column answers to a component that isn't in its feeds yet, in a sensitivity or in Newton on
  a recycle, was wrong by any amount where its liquid is far from ideal (0.13.0).
- **Changed:** a file with two keys on one line, or a key after a table's header, is refused at its line in
  every table. V's parser read it in those such as `[[model.pairs]]`.
- **File format 11** has it, and **report format 10** `units[].extractor`.
- **Golden reports:** one is new, `extraction.json`. Every other has the new key, `null`, and no number moved.

## What you can give

- **Papers,** if your university has them:
  - Kesler and Lee, *Hydrocarbon Processing*, March 1976;
  - Riazi and Daubert, *Ind. Eng. Chem. Res.* 26, 755 (1987);
  - Beggs and Brill, *J. Petroleum Technology*, May 1973.
- **A real crude's assay,** or any measured distillation curve with its density.
- **An extraction you've done in a lab,** with its measurements.

## Risks

| Risk | Effect | Fallback |
|---|---|---|
| The second derivatives gain less than the first did | The envelope misses criterion 2 | They're written by hand, as the prototype's gradient is |
| A closed loop has several answers, or none near the start | Newton stops, or finds the wrong one | The optional guess at T and P, and every balance checked |
| An extractor's stage falls to one liquid during Newton | It finds the trivial answer, both phases alike | The start from a two-liquid flash, and the check from scratch, which refuses it |
| Correlations for heavy oils are poor | Wrong cuts that look right | Each one's range stated, and a warning outside it |
| Beggs and Brill jumps between flow patterns | The integrator crawls at an edge | It stops at the edge and starts afresh, as runs through time do |
| Windows still says "Windows protected your PC" before the installer opens | The first thing a new user sees isn't ours | Only signing the release changes that. It costs money, and it's yours to decide |
| It's many small things | It drags | Each of C to F leaves `main` whole, and any one can move to a later release |

## Not in M16

- **The user guide.** Your friend is writing it.
- **Signing the installer,** and an updater inside the application.
- **Crude towers, pumparounds and side strippers** (D1).
- **Heat and power streams between units:** M18, with the electrolyzer.
- **Rate-based extraction and column sizing.**
- **A pipe that finds its flow from two pressures.** A specification does it.
- **From the deferred list, still there:** the volume solver's steps (D4), the 48
  unexplained columns, envelopes that end short, `flash.uv` below 100 K, Models' "Fit…",
  and the reports to other projects.
