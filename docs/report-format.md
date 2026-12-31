# The report format

`reflux solve plant.toml --json results.json` writes a flowsheet's results as
JSON, and `--csv streams.csv` its streams as CSV. This is format 10 of the
JSON, and of the CSV, which is format 1's. It changes only with a new
`format` number, so that what reads a report can rely on it. Format 2 (M9)
adds a reactor's profile to its unit, a unit's warnings, an element balance
where something reacts, and the failure `"reaction_failed"`. Format 3 (M8)
adds the file's specs, each block's specs and their residuals, and the
failure `"spec_not_met"`. Format 4 (M6) adds `model`, how the fluid was
built, and a phase `"liquid2"`, so that a stream may have three phases.
Format 5 (M5b) adds each phase's viscosity, thermal conductivity and
surface tension, with why any is missing, and `model.transport`, how they
were had. Format 6 (M7) adds a column's stages, specs and solve, a shortcut
column's design and a heat exchanger's answer to its unit (`column`,
`shortcut`, `exchanger`); the file's
models of their own and each stream that crosses between two
(`models`, `crossings`); and the failure `"column_failed"`. Format 7
(M10b) adds the failure `"unit_failed"`, a unit written in Python
failing, and nothing else: a `python` unit reports as any unit does.
Format 8 (M12) adds `model.eos`, how one of M12's models was built, which
is left out for every other model. Format 9 (M13) adds what each block was
solved by, and Newton's steps (`solved_by`, `iterations`), and the method
`"newton"`. Format 10 (M16) adds the closed loops (`loops`), and which are in each
block; petroleum cuts, what each was made from (`components[].cut`) and the
distillation curves they were cut from (`assays`); an extractor's stages (`extractor`), a
pipe's way along (`pipe`) and what a yield reactor made (`yields`), by unit; and a column's tray efficiencies (`efficiency`, by
stage).

- **Every number is SI:** K, Pa, mol/s, kg/s, m³/s, J/mol, J/(mol·K), m³/mol
  and W.
- **A list by component,** such as `molar_flows`, is in the order of
  `components`, which is the order the flowsheet file lists them in.
- **Each number reads back as the same double:** it's the shortest decimal
  that does.

From Python, with pandas:

```python
import json
import pandas as pd

r = json.load(open("results.json"))
names = [c["name"] for c in r["components"]]
streams = pd.DataFrame(r["streams"]).set_index("name")
x = pd.DataFrame(streams["mole_fractions"].tolist(), index=streams.index, columns=names)

table = pd.read_csv("streams.csv", index_col="stream")
```

## The JSON

### The report

| Key | |
|---|---|
| `format` | 10. |
| `reflux` | The version of reflux that wrote it. |
| `file` | The flowsheet file, as the command line named it. |
| `status` | `"solved"` or `"failed"`. |
| `error` | Why it failed, or `null`. |
| `components` | The components. Empty if the file didn't load. |
| `model` | How the fluid was built, or `null` if the file didn't load (format 4). |
| `streams` | Every stream: the feeds, then each unit's outlets, unit by unit. Empty on a failure. |
| `units` | Every unit, in the file's order. Empty on a failure. |
| `solver` | What it was solved with, or `null` if the file didn't load. |
| `blocks` | The plan: the parts of the flowsheet in the order they were solved, and how each loop converged. |
| `notes` | Anything the plan has to say about its choices. |
| `balance` | How far the whole flowsheet is from closing its balances, or `null` on a failure. |
| `worst_unit` | The worst unit's, for each balance, or `null` on a failure. |
| `specs` | Each spec of the file as it was met, in the file's order. Empty without specs, and on a failure. |
| `loops` | Each closed loop, in the file's order (format 10). Empty without any, and on a failure. |
| `assays` | Each distillation curve among the components, in their order (format 10). Left out where there are none. |
| `models` | The file's `[model.NAME]`, each a unit's by its `model` (format 6, M7's D16). Empty for a file with `[model]` alone. |
| `crossings` | Each stream that enters a unit of another model than the one it was made in (format 6). Empty with one model, and on a failure. |

### `components[]`

| Key | |
|---|---|
| `name` | As the file names it. |
| `compound` | As the database does. |
| `molar_mass` | kg/mol. |
| `cut` | What a petroleum cut is (format 10). Left out for a compound. |

### `components[].cut`

| Key | |
|---|---|
| `assay` | The distillation curve it was cut from, or `""` for a `[cut.NAME]`. |
| `boiling_point` | K, at 1 atm. |
| `specific_gravity` | At 60 °F. |
| `watson_k` | Watson's K: about 12.7 for a paraffin, 10 for an aromatic. |
| `critical_temperature` | K. |
| `critical_pressure` | Pa. |
| `acentric_factor` | ω. |
| `estimated` | Which of its numbers are estimates, `molar_mass` among them, by their names here. The model's `notes` say whose. |

### `assays[]`

A distillation curve and what it was cut into (format 10).

| Key | |
|---|---|
| `name` | As the file names it. |
| `kind` | `"TBP"` or `"D86"`. |
| `specific_gravity` | The whole's, at 60 °F. |
| `watson_k` | The whole's, and each cut's. |
| `molar_mass` | The whole's, kg/mol. |
| `distilled` | How much had distilled at each point the file gives, as fractions of the volume. |
| `temperatures` | The temperature at each, K. |
| `true_distilled` | The same of the true boiling points it was cut up by, from nothing distilled to all of it. |
| `true_temperatures` | The temperature at each, K. |
| `cuts` | Its cuts, lightest first, each `{"name", "from", "to", "mass_fraction", "mole_fraction"}`: the volumes distilled it lies between, and its share of the whole. |
| `notes` | What was done to the curve: turned into true boiling points, or carried on past its ends. |

### `model`

How the file's fluid was built (M6's D13): an equation of state, or a γ–φ
fluid, with each pair's parameters and where they came from.

| Key | |
|---|---|
| `equation` | The equation of state, `"PR"` and so on, or `""` for a γ–φ fluid. |
| `liquid` | A γ–φ fluid's activity model, `"NRTL"` and so on, or `""`. |
| `vapour` | A γ–φ fluid's vapour, `"ideal gas"` or an equation, or `""`. |
| `poynting` | Whether a γ–φ liquid has the Poynting correction; `false` for an equation of state. |
| `solutes` | A γ–φ fluid's Henry's-law solutes, by the file's names. |
| `pairs` | Each pair of components the model has parameters for, in the file's order: an equation of state's kᵢⱼ, every pair; a binary activity model's, every pair of solvents. UNIFAC has none, its parameters being its groups'. |
| `notes` | Where other values came from: an α not the equation's own, a vapour pressure from its Antoine record, a gas's Henry's constant from IAPWS. |
| `warnings` | What the answers should be read with: a pair with no parameters, made ideal by `missing = "ideal"`. `reflux solve` prints them. |
| `transport` | How each phase's transport is had (format 5, M5b's D16). |
| `eos` | For LKP, CPA, PC-SAFT, PSRK and a cubic with an EoS/Gᴱ rule (format 8, M12's D16), how it was built; otherwise left out. A cubic with a rule has its liquid's pairs in `pairs`, as a γ–φ fluid's, and its `equation` is the cubic's, or the rule's with it, as `"SRK with MHV2"`. |

### `model.eos`

| Key | |
|---|---|
| `mixing` | A cubic's EoS/Gᴱ rule, `"HV"`, `"MHV1"`, `"MHV2"` or `"WS"`, or `""`. |
| `rule` | CPA's combining rule for cross association, `"CR-1"` or `"ECR"`, or `""`. |
| `components` | Each component, as `model.eos.components[]`. |
| `pairs` | Each pair with parameters, as `model.pairs[]`, its `parameters` `k`, `epsilon` and `beta` as expressions in T; its `source` the paper's table, or `"the file"`. A pair not listed takes the model's default (LKP's kᵢⱼ 1, the others' 0). |

### `model.eos.components[]`

| Key | |
|---|---|
| `name` | The component, by the file's name. |
| `parameters` | Its parameters as text with their units, such as `"m 1.5255, σ 3.23 Å, ε/k 188.9 K, 1 donor and 1 acceptor sites, εᴬᴮ/k 2899.5 K, κᴬᴮ 0.035176"`. |
| `source` | The paper or file they came from. |

### `model.pairs[]`

| Key | |
|---|---|
| `a` | The pair's first component, by the file's name: its parameters with `b` come first. |
| `b` | The second. |
| `parameters` | Each as `{ name, text }`: `kij`, a number; `tau_ab`, `tau_ba` and NRTL's `alpha`, or Wilson's `lambda_ab` and `lambda_ba`, each an expression in T as the file would write it. A bank's is in its own form: NRTL's `"792.8020 K / (1.98721*T)"` is A₁₂ in cal/mol over DECHEMA's R. |
| `source` | Where they came from: a bank's line and its comment, such as `"nrtl.ipd line 180: Methanol/Water p61 1/1a"`, the DECHEMA volume and page; `"the file"`; `"none listed: 0"` for a kᵢⱼ; or `"none listed: an ideal pair"`, `"none listed: no residual interaction"` for UNIQUAC. |

### `model.transport`

How each phase's viscosity, thermal conductivity and surface tension are
had: from each compound's correlations by mixing rules, or for water by
IAPWS-95 or IF97, IAPWS's own ([design.md](design.md), "Transport of
mixtures"). Nothing in a solve uses them: they're worked out for the report,
after it.

| Key | |
|---|---|
| `methods` | How each property is had, for which phases. |
| `pairs` | Each pair of components' Grunberg–Nissan G, which a liquid's viscosity takes, in the file's order, as `model.pairs[]` with one parameter, `G`, an expression in T as the file wrote it, or `"0"`. Its `source` is `"the file"` (`[[transport.pairs]]`, file format 5), or `"none listed: 0"`. Empty for one compound and for water's own. |

### `model.transport.methods[]`

| Key | |
|---|---|
| `property` | `"viscosity"`, `"thermal_conductivity"` or `"surface_tension"`. |
| `phase` | `"vapour"`, `"liquid"` (which is `"liquid2"`'s too) or `"any"`. |
| `method` | The method, in words, with its source: `"Wilke's rule on each compound's vapour viscosity, times Lucas's (1980) high-pressure factor …"`. |

### `streams[]`

| Key | |
|---|---|
| `name` | |
| `from` | The unit it leaves, or `null` for a feed. |
| `to` | The unit it enters, or `null` for a product. |
| `T` | K. |
| `P` | Pa. |
| `vapour_fraction` | The vapour's share of the moles, 0 with no vapour: a liquid, or two (M6's D9). |
| `molar_flow` | mol/s. |
| `mass_flow` | kg/s. |
| `volume_flow` | m³/s, at the stream's T and P. |
| `H` | Molar enthalpy, J/mol, from the elements at 298.15 K and 1 bar ([design.md](design.md)). |
| `S` | Molar entropy, J/(mol·K), on the same reference. |
| `V` | Molar volume, m³/mol. |
| `molar_flows` | mol/s of each component. |
| `mass_flows` | kg/s of each component. |
| `mole_fractions` | |
| `mass_fractions` | |
| `phases` | One or two, the less dense first. |

An empty stream, such as a drum's liquid when there's no liquid, keeps the
composition it was given. So it has fractions and a phase though its flows are
0.

### `streams[].phases[]`

| Key | |
|---|---|
| `phase` | `"vapour"`, `"liquid"` or `"liquid2"`, as the flash labels it (M6's D9): by the phase identification parameter for an equation of state, at most one vapour, and of two liquids the denser `"liquid2"`. A stream may have up to three phases. Report format 4 (M6 step 9) makes `"liquid2"` its own. |
| `fraction` | Its share of the stream's moles. |
| `mole_fractions` | |
| `H` | J/mol of the phase. |
| `S` | J/(mol·K). |
| `V` | m³/mol. |
| `viscosity` | Pa·s, or `null` (format 5). |
| `thermal_conductivity` | W/(m·K), or `null`. |
| `surface_tension` | N/m, a liquid's; `null` for a vapour. |
| `transport_notes` | Why each `null` but a vapour's surface tension, each reason once with the properties it's for, such as `"no viscosity, thermal conductivity or surface tension: Methane, above its Tc, is 0.287043 of the liquid's moles, more than 0.1 (D9)"`; then the compounds a liquid's rules left out, and the values taken beyond their correlations' fitted ranges. Numbers in a note are to 6 significant figures. |

Each value is at the stream's T and P and the phase's composition and
volume: a mixture's by the rules in `model.transport`, which take a phase
whose every compound is above its Tc as a gas whatever its label, and leave
a compound above its Tc out of a liquid when such compounds are at most 10%
of its moles (D9 in [m5b-plan.md](m5b-plan.md)), the rest renormalised; a
liquid with more has none. A stream as a whole has none: its phases' μ and
λ don't mix into one that means anything.

### `units[]`

| Key | |
|---|---|
| `name` | |
| `type` | As the file gives it: `"mixer"`, `"heater"`, and so on. |
| `inlets` | The streams on its inlets, in port order. |
| `outlets` | The same for its outlets. |
| `energy` | Its duty or work. |
| `balance` | How far it closes its balances, on the inlets it was calculated from. Where an inlet is a tear, those are a pass behind the stream in `streams`, by no more than `tol`. |
| `profile` | A PFR's state along it, or `null` for a unit without one. |
| `warnings` | What its results should be read with, though they stand, each a sentence: a conversion reactor's outlet past equilibrium, say, with its Q/K, or a flash drum's liquid outlet of two liquids. Empty for most units. The text report lists them under the unit table. |
| `column` | A column's answer (format 6, M7's D15), or `null` for a unit that isn't one. |
| `shortcut` | A shortcut column's design (format 6), or `null`. |
| `exchanger` | A heat exchanger's answer (format 6, M7's D17), or `null`. |
| `extractor` | An extractor's (format 10, M16's D14), or `null`. |
| `pipe` | A pipe's (format 10, M16's D13), or `null`. |
| `yields` | What a yield reactor made (format 10, M16's D15), or `null`. |

### `units[].energy[]`

| Key | |
|---|---|
| `name` | `"duty"` for heat, `"work"` for shaft work, `"lift"` for what a pipe's rise takes, and `"formation"` for what a yield reactor's `heat_of_reaction` puts right. A column's are its own names. |
| `rate` | W, into the unit's material: a cooler's duty is below 0, and a pump's work above. |

### `units[].profile[]`

The PFR's inlet, then each point its integrator stepped to.

| Key | |
|---|---|
| `volume` | m³ from the inlet. |
| `length` | m from the inlet, for a reactor whose length is given, or 0. |
| `T` | K. |
| `P` | Pa. |
| `molar_flows` | mol/s. |

### `units[].column`

A column's answer. Its products are in `streams`, each the state of its
stage's phase, and its duties in `energy`: `"condenser"`, `"reboiler"`, and
each heater's by its name.

| Key | |
|---|---|
| `stages` | Each stage, from the top: a condenser is stage 1, a reboiler the last. |
| `specs` | Each spec as met, in the file's order. |
| `method` | What finished it: `"inside-out, then Naphtali–Sandholm"`, `"Naphtali–Sandholm"` (from D8's start, or forced), `"Naphtali–Sandholm, from fewer stages (N)"` (continuation in the stages, from a column of N), any of these followed by `", from the linear-T start"` (D8's second start, where everything from the first failed), `"Naphtali–Sandholm, from boilup_ratio = 1"` or `"…, from reflux_ratio = 2"` (a column with a reboiler or a condenser alone, walked to its spec from that one), or `"Naphtali–Sandholm, from the last answer"` (a warm start, in a study or a recycle). |
| `iterations` | Naphtali–Sandholm's iterations. |
| `residuals` | Naphtali–Sandholm's worst row at each iteration, over the size of its terms, and at the end. |
| `outer` | Inside-out's outer iterations, 0 if it didn't run. |
| `inner` | Its inner iterations, in all. |
| `fallback` | Why inside-out didn't give the start, if Naphtali–Sandholm ran from D8's start after it, or that nothing reached the spec from its own start; else `""`. |

### `units[].column.stages[]`

| Key | |
|---|---|
| `T` | K. |
| `P` | Pa. |
| `V` | The vapour leaving it for the stage above, mol/s, draws apart; 0 for a total condenser, whose vapour is only incipient. |
| `L` | The liquid leaving it for the stage below, mol/s, draws apart. |
| `x` | Each component's mole fraction in its liquid. |
| `y` | In its vapour (a total condenser's incipient vapour). |
| `K` | y/x, 0 for a component in no feed. On a tray with an efficiency it's what y/x would be at equilibrium, by the two phases as they are. |
| `H_liquid` | The liquid's molar enthalpy as it leaves, J/mol: a total condenser's at its subcooled T. |
| `H_vapour` | The vapour's, J/mol. |
| `efficiency` | A tray's Murphree efficiency, where it has one below 1; an equilibrium stage has no such key. |

### `units[].column.specs[]`

| Key | |
|---|---|
| `spec` | As the file gives it, `"reflux_ratio = 2.5"`. |
| `lhs` | Its left side, SI. |
| `rhs` | Its right side, SI. |
| `residual` | lhs − rhs over its scale (a flow's the feeds', a power's the feeds' times 10⁴ J/mol, a temperature's 100 K, else 1) or |rhs|, the larger. |

### `units[].shortcut`

A shortcut column's design (M7's D4): Fenske, Underwood, Gilliland by
Molokanov's fit, and Kirkbride.

| Key | |
|---|---|
| `N_min` | The minimum number of equilibrium stages, at total reflux. |
| `R_min` | The minimum reflux ratio. |
| `R` | The reflux ratio it was designed at. |
| `N` | Its equilibrium stages, a partial reboiler's among them, a total condenser's not. |
| `N_rectifying` | Kirkbride's stages above the feed. |
| `N_stripping` | Below it. |
| `feed_stage` | The feed's stage, numbered from 1 at the top, a total condenser stage 1. |
| `alpha` | Each component's volatility relative to the heavy key, the geometric mean of the top's and the bottom's; 0 for one not in the feed. |
| `q` | The feed's liquid fraction, by its enthalpy. |
| `T_top` | The distillate's bubble point (its dew point from a partial condenser), K. |
| `T_bottom` | The bottoms' bubble point, K. |

### `units[].exchanger`

A heat exchanger's answer (M7's D17). Its outlets are in `streams`; it has
no energy streams, its duty going from one side to the other.

| Key | |
|---|---|
| `duty` | W, from the hot side to the cold. |
| `UA` | W/K: each zone's duty over its log-mean temperature difference, the zones between `curves`' points. |
| `min_approach` | K: the least of the hot side's T less the cold side's along the curves. |
| `approach_at` | Where, as a fraction of the duty from the hot inlet. |
| `curves` | Both sides' T at points along it, from the hot inlet: 24 equal steps of the duty, and each side's bubble and dew points where they fall inside. |

### `units[].exchanger.curves[]`

| Key | |
|---|---|
| `duty` | W exchanged from the hot inlet to here. |
| `T_hot` | K. |
| `T_cold` | K. |

### `units[].extractor`

An extractor's answer (M16's D14): its stages, and what its solvent takes.

| Key | |
|---|---|
| `stages` | Each stage, from the one its feed enters. |
| `taken` | Each component that comes mostly with the feed, and how much of it leaves in the extract. |
| `lost` | Each that comes mostly with the solvent, and how much of it leaves in the raffinate. |
| `iterations` | Newton's. |
| `residuals` | The worst row over the size of its terms, at each iteration and at the end. |
| `start` | What it was solved from, in words. |

### `units[].extractor.stages[]`

| Key | |
|---|---|
| `T` | K. |
| `P` | Pa. |
| `raffinate` | mol/s of it leaving the stage, for the next. |
| `extract` | mol/s of it leaving the stage, for the one before. |
| `x` | Each component's mole fraction in the raffinate, in the order of `components`. |
| `y` | In the extract. |
| `K` | y/x, 0 for a component in neither inlet. |
| `duty` | W, what holds the stage at its T: 0 where no heat is added. |

### `units[].extractor.taken[]`, `units[].extractor.lost[]`

| Key | |
|---|---|
| `component` | |
| `fraction` | Of all of it that's fed, by both inlets. |

### `units[].pipe`

A pipe's answer (M16's D13): where its pressure went. The three add up to what it lost.

| Key | |
|---|---|
| `friction` | Pa, its fittings' among it. |
| `rise` | Pa, below 0 where it goes down. |
| `acceleration` | Pa, lost to speeding up as it expands. |
| `points` | What flows at its inlet and at each point the integrator stopped at. |

### `units[].pipe.points[]`

| Key | |
|---|---|
| `length` | m from the inlet. |
| `T` | K, of what flows as it flows. A fast gas's is below its stream's, which is at rest. |
| `P` | Pa. |
| `vapour_fraction` | By moles. |
| `speed` | m/s, two phases' volumes together over the pipe's section. |
| `liquid_holdup` | The share of the pipe that's full of liquid. |
| `flow` | `"gas"`, `"liquid"`, or two phases' pattern: `"segregated"`, `"transition"`, `"intermittent"` or `"distributed"`. |
| `reynolds` | Its Reynolds number. |
| `friction_factor` | Darcy's, four times Fanning's. |

### `units[].yields`

What a yield reactor made (M16's D15).

| Key | |
|---|---|
| `mass` | kg/s of what its yields are of. |
| `made` | Each product. |
| `elements` | How each element comes out of it. Empty where something made or used has no formula. |
| `no_formula` | What that is, by name: a petroleum cut. |

### `units[].yields.made[]`

| Key | |
|---|---|
| `component` | |
| `rate` | kg/s made of it, by its yield. |

### `units[].yields.elements[]`

| Key | |
|---|---|
| `element` | Its symbol. |
| `in` | mol/s of its atoms in. |
| `out` | Out. |

### `models[]`

| Key | |
|---|---|
| `name` | As the file names it, `[model.NAME]`. |
| `model` | How it was built, as `model` is. |

### `crossings[]`

A stream's H is in the model of the unit that made it, and a feed's in that
of the unit that takes it. Where it enters a unit of another model, it's
flashed again there at its T and P, and its enthalpy jumps by the two
models' residual enthalpies' difference (both share the ideal gas).

| Key | |
|---|---|
| `stream` | Its name. |
| `from` | The model it was made in, by name: `""` for `[model]`. |
| `to` | The model of the unit it enters. |
| `jump` | W into the flowsheet: its flow times its molar enthalpy in `to` less that in `from`. The whole flowsheet's energy balance counts it. |

### `solver`

| Key | |
|---|---|
| `method` | `"direct"`, `"wegstein"`, `"broyden"` or `"newton"`: what the file asks for. |
| `tol` | How far a tear variable may move in a pass, converged, as a fraction of its scale. |
| `max_iterations` | The most passes a loop may take. |

### `blocks[]`

| Key | |
|---|---|
| `units` | Its units, in the order they were calculated. |
| `tears` | The streams torn, or none for a block of one unit. |
| `cycles` | Its elementary cycles. |
| `solved_by` | What finished it, which may not be the file's method (format 9). Of its tears: `"direct"`, `"wegstein"`, `"broyden"` or `"newton"`, whichever converged them. Of a block with specs: `"newton"` or `"broyden"` on everything together, `"brent"` for one spec alone, or `"nested"`, the specs met around tears converged at each try. `""` for a block calculated once, and for one that failed. |
| `iterations` | Newton's steps, whichever method finished it (format 9): 0 if it didn't run. |
| `residuals` | A row for each pass, holding each tear's largest change in that pass as a fraction of its scale: a component's flow against the stream's total flow, P against itself, and H against RT. It converged when the last row is within `tol`. Empty for a block with no tears, which is calculated once, and for one in which a failure came before a pass finished. |
| `specs` | The specs met with the block, by name: those whose links put the block together (D5 in [m8-plan.md](m8-plan.md)). |
| `spec_residuals` | A row for each evaluation of the block's specs, each one's residual as a fraction of its scale (`specs[].residual`). Empty for a block without specs. |
| `loops` | The closed loops in it, by name (format 10). It's solved by Newton's method then, whatever `solver.method` says. |

### `loops[]`

Each closed loop, `[loop.NAME]` in the file (format 10).

| Key | |
|---|---|
| `name` | As the file names it. |
| `stream` | The stream it's known by. |
| `units` | Its units, on the way round from that stream. |
| `molar_flow` | What goes round, mol/s. |
| `T` | The stream's, K, as the solve found it. |
| `P` | The stream's, Pa, as the solve found it. |
| `vapour_fraction` | The stream's. |
| `energy` | The heat and work into what goes round, each `{"unit", "name", "rate"}`, W: every energy stream of its units, and for a heat exchanger the heat its other side gives it, `"duty"`. A stream taken up in another model has its jump, `"model"`. |
| `sum` | What those add up to, W: nothing, to the tolerance the loop was closed to. |

### `specs[]`

| Key | |
|---|---|
| `name` | As the file names it, `[spec.NAME]`. |
| `vary` | The key it varied, such as `"unit.cooler.outlet_T"`. |
| `value` | The value the key took, in SI. |
| `unit` | That value's SI unit, such as `"K"`, or `""` for a pure number. |
| `until` | Its equation, as reflux writes it back. |
| `lhs` | The equation's left side in the solution, in SI. |
| `rhs` | Its right side. |
| `residual` | lhs − rhs as a fraction of the larger of the two, or of the block's own scale for that dimension where both are near zero (a flow's F, a duty's F·RT, a pure number's 1). It's within `tol`, checked from the solution itself. |

### `balance`, `worst_unit`, `units[].balance`

| Key | |
|---|---|
| `component` | The worst component's imbalance, as a fraction of the flow in. Where something reacts, the worst element's, in atoms: for a reactor, and for the whole flowsheet when it has one. |
| `energy` | The energy's imbalance, as a fraction of F·RT, with F the flow in. For a unit, T is its hottest inlet's, and for the whole flowsheet, the feeds' mean, weighted by flow. |

### `error`

| Key | |
|---|---|
| `kind` | `"bad_file"`, `"bad_flowsheet"`, `"bad_specification"`, `"flash_failed"`, `"no_convergence"`, `"unbalanced"`, `"reaction_failed"` (a reactor's equilibrium, integration or Newton), `"spec_not_met"` (a spec's target out of reach of its bounds, or not met), `"column_failed"` (a column's or an extractor's solve, saying how far it got) or `"unit_failed"` (a `python` unit's class raised, its traceback the reason, or gave an outlet it can't use), `"cancelled"` (stopped by `reflux serve`'s cancel, M14: only in the service's answer, never a report the command line writes, so the format stays 8), and `"other"` for anything else. |
| `message` | All of it, as one line. |
| `unit` | The unit at fault, or `""`. |
| `reason` | Why, in words. |
| `cause` | For `"flash_failed"`, the flash's own failure, such as `"more_phases"`, or else `null`. |
| `line` | The line of the file at fault, or 0. |
| `key` | The key at fault, such as `"unit.cooler.type"`, or `""`. |
| `suggestions` | What a misspelt name may have meant. |

## The CSV

A row for each stream, in the JSON's order, and a column for each of a
stream's values in the JSON but its phases, named by its key with its unit:

    stream, from, to, T [K], P [Pa], vapour_fraction, molar_flow [mol/s],
    mass_flow [kg/s], volume_flow [m3/s], H [J/mol], S [J/(mol K)], V [m3/mol]

then for each component `molar_flows.NAME [mol/s]`, then each
`mass_flows.NAME [kg/s]`, each `mole_fractions.NAME` and each
`mass_fractions.NAME`. A feed's `from` and a product's `to` are empty. A field
with a comma, a quote, a line break or a leading space is quoted, as RFC 4180
has it.

## What it prints

`reflux solve` prints how the flowsheet was solved, each spec's value, a
γ–φ fluid's model and its warnings, a stream table, and each unit's duty and
work, in K, bar, mol/s, kg/s, kJ/mol
and kW, to 5 significant figures. `--trace` adds every pass of every loop,
and each spec's residual at every evaluation, printed as each is made
(M14 step 5), before the table; a block whose tears and specs are solved
together is one table, a column each. These are for reading, and
their layout may change. The JSON is for programs.

## Failures

On a failure the JSON has `status` `"failed"`, the `error`, and the `blocks`
with the passes as far as they got. It has no streams or units, since nothing
that hasn't been shown right is reported (D8 in [m4-plan.md](m4-plan.md)). A
CSV from an earlier run is removed, so that it can't be taken for this one's.
The message goes to stderr, its file and line first, as a compiler's would:

```
reflux: plant.toml:26: unit.cooler.type: no unit type heatr (did you mean heater?)
```

## The study report

`reflux study plant.toml --json study.json --csv study.csv` writes a
study's results (M8's D17): a format of its own, format 2, which changes
only with a new number. Format 2 (M13) says whether each derivative is exact
(`source`, `note`), and gives no error's estimate for one that is. Every number
is SI. A point that fails, or an output with no value, is reported with its
reason, and the study's other points stand.

#### The study

| Key | |
|---|---|
| `format` | 2. |
| `reflux` | The version of reflux that wrote it. |
| `file` | The flowsheet file, as the command line named it. |
| `study` | The study's name. |
| `status` | `"ran"`, even with failed points, or `"failed"` if the file didn't load. |
| `error` | Why it failed, as the solve's `error`, or `null`. |
| `inputs` | What it varies: `key` and `unit`, the values' SI unit, `""` for a pure number. |
| `outputs` | What it reports: `name`, `expression` as reflux writes it back, and `unit`. |
| `specs` | The file's specs, whose values each point gives. |
| `chunk` | How many points ran from one cold start. |
| `sensitivities` | The derivatives each point gives, each input's every output, in order: empty for a study without. |
| `points` | Every point, in the grid's order: the first input's values outer. |

#### `sensitivities[]`

| Key | |
|---|---|
| `output` | The output's name. |
| `input` | The key it's with respect to. |
| `unit` | The derivative's SI unit, the output's over the input's, `""` for a pure number. |

#### `points[]`

| Key | |
|---|---|
| `index` | Its place in the grid's order, from 0. |
| `inputs` | Each input's value. |
| `status` | `"solved"`; `"no_value"`, solved, with an output that has no value; or `"failed"`. |
| `outputs` | Each output, `{ "value": x, "reason": "" }`, or `{ "value": null, "reason": "it divides by …" }`. |
| `error` | Why a failed point failed, or `""`. |
| `specs` | Each spec's value there. |
| `passes` | The passes of its blocks with tears. |
| `spec_evaluations` | Its specs' evaluations. |
| `steps` | Its integrators' accepted steps. |
| `warm` | Whether it started from its neighbour's solution, or cold. |
| `derivatives` | Each of `sensitivities` at this point, in its order. |

#### `points[].derivatives[]`

| Key | |
|---|---|
| `value` | The derivative, or `null`. |
| `source` | `"exact"`: the chain rule over every unit's own exact derivatives, from the point's own solution, so as close as that is. `"differences"`: part of it, or all, came from differences. `""` with no value. |
| `error` | For one from differences, its error's estimate: the gap between two steps' differences, and their own noise over the step from a fourth difference, carried to the output. `null` for an exact one, and with no value. |
| `note` | What was differenced: a unit alone, which has no exact derivatives there or for that input, or the whole flowsheet solved again, and why. And where it's the derivative of one side alone, a phase just appearing on the other. Otherwise `""`. |
| `reason` | Why it has no value, or `""`. |

The CSV has a row for each point: `point`, each input as `KEY [unit]`,
each output as `NAME [unit]`, NaN where it has no value, each derivative as
`d(NAME)/d(KEY) [unit]`, its error as `error of d(NAME)/d(KEY) [unit]`, NaN for
an exact one, and its source as `source of d(NAME)/d(KEY)`, and `status`.
`reflux study` prints the points to 5 significant figures, whether the
derivatives are exact and each one's notes, each output's
reasons once, and each failed point's. `--workers N` runs it on N threads,
as many as the processors by default; the report is the same bits whatever
N is.

## The optimisation report

`reflux optimize plant.toml best --json optimum.json --csv iterations.csv`
writes an optimisation's outcome (M8's D13, D17): a format of its own,
format 1, which changes only with a new number. Every number is SI. An
optimisation with no optimum still writes its report, with its reason and
its iterates.

#### The optimisation

| Key | |
|---|---|
| `format` | 1. |
| `reflux` | The version of reflux that wrote it. |
| `file` | The flowsheet file, as the command line named it. |
| `optimize` | The optimisation's name. |
| `status` | `"optimal"`, with an optimum whose first-order conditions hold; or `"failed"`, with `reason`, or `error` if the file didn't load. |
| `error` | Why the file didn't load, as the solve's `error`, or `null`. |
| `reason` | Why there's no optimum, or `""`. |
| `goal` | `"minimize"` or `"maximize"`. |
| `objective` | What's minimised or maximised: `expression` as reflux writes it back, `unit`, and `value` at the optimum, or `null`. |
| `inputs` | What it varies, each as below, in the file's order. |
| `constraints` | What it's subject to, each as below, in the file's order. |
| `specs` | The file's specs at the optimum: each `name` and `value`. |
| `iterations` | Every iterate, the last the optimum, or the last before it failed. |
| `evaluations` | The solves at points the optimiser chose. |
| `solves` | Every solve, the gradients' included. |

#### `inputs[]`

| Key | |
|---|---|
| `key` | The input's key, as `vary` gives it. |
| `unit` | Its values' SI unit, `""` for a pure number. |
| `lower` | Its least value. |
| `upper` | Its most. |
| `start` | Where the optimisation started it. |
| `value` | Its value at the optimum, or at the last iterate. |
| `bound` | `"lower"` or `"upper"` where it's on a bound, else `""`. |
| `multiplier` | The bound's multiplier: how fast the objective improves (falls when minimised, rises when maximised) as that bound is relaxed, per unit of the input; 0 off a bound. |

#### `constraints[]`

| Key | |
|---|---|
| `equation` | The constraint, as reflux writes it back. |
| `unit` | Its sides' SI unit, `""` for a pure number. |
| `lhs` | Its left side at the optimum, or `null`. |
| `rhs` | Its right side, or `null`. |
| `active` | Whether it holds with equality there: always, for an equality. |
| `multiplier` | How fast the objective improves as the constraint is relaxed, per unit of its sides, at least 0 for an inequality; for an equality, as its right side grows, of either sign. `null` with no optimum. |

#### `iterations[]`

| Key | |
|---|---|
| `inputs` | Each input's value. |
| `objective` | The objective's value. |
| `violation` | The worst constraint's violation, as a fraction of its sides' size at the start. |
| `stationarity` | The Lagrangian's gradient's largest entry, in the inputs scaled over their bounds and the objective over its largest derivative at the start: below 1e-6 at an optimum. |
| `step` | The fraction of the QP's step the line search took from it, 0 at the last. |

The CSV has a row for each iterate: `iteration` from 0, each input as
`KEY [unit]`, the objective as `minimize [unit]` or `maximize [unit]`, and
`violation`, `stationarity` and `step`.
`reflux optimize` prints the optimum, each input with its bounds and any
bound it's on, each constraint, and each iterate, to 5 significant figures.
`--workers N` differentiates by N inputs at once, as many as the processors
by default; the report is the same bits whatever N is.

## The reconciliation report

`reflux reconcile plant.toml monday --json monday.json --csv readings.csv`
writes a reconciliation's outcome (M13's D13): a format of its own, format 1,
which changes only with a new number. Every number is SI.

#### The reconciliation

| Key | |
|---|---|
| `format` | 1. |
| `reflux` | The version of reflux that wrote it. |
| `file` | The file, as the command line named it. |
| `reconcile` | The reconciliation's name. |
| `status` | `"agree"` or `"disagree"`: whether chance explains how far the readings are from the flowsheet, by both tests. `"unchecked"`, where there are only as many readings as it takes to find the inputs. Or `"failed"`, with `reason`, or `error` if the file didn't load. |
| `error` | Why the file didn't load, as the solve's `error`, or `null`. |
| `reason` | Why there's no answer, or `""`. |
| `message` | What the tests say, in words. |
| `readings` | Each reading, as below, in the file's order. |
| `inputs` | Each input that could move, as below, in the file's order. |
| `sum_of_squares` | Σ((reconciled − read)/error)² over the readings in use, or `null`. |
| `degrees_of_freedom` | The readings in use less the inputs no limit holds. |
| `limit` | What chance alone keeps `sum_of_squares` under 95 times in 100; `null` with no degrees of freedom. |
| `standard_errors_limit` | What chance alone keeps every reading's `standard_errors` within 95 times in 100, or `null` where nothing is checked. |
| `specs` | The file's specs: `name`, and `value`, what each varies at the answer. |
| `iterations` | Levenberg–Marquardt's iterations. |
| `evaluations` | The points it solved the flowsheet at. |
| `solves` | Every solve, with any its derivatives took. |

#### `readings[]`

| Key | |
|---|---|
| `of` | What the instrument measures. |
| `unit` | Its SI unit, `""` for a pure number. |
| `read` | What it read. |
| `error` | Its error, one standard deviation. |
| `used` | Whether it had a say in the answer. |
| `reconciled` | What it should have read, or `null` where that has no value, with why in `note`. |
| `standard_error` | How well `reconciled` is known. |
| `check` | How much the other readings check this one, from 0, not at all, to 1: the share of its error's variance left in the difference. 1 for one left out. |
| `standard_errors` | The difference, `reconciled` less `read`, over its own standard error; `null` where nothing else checks it. |
| `suspect` | Whether it's the furthest out and past `standard_errors_limit`. Several are, where the readings can't tell which of them is wrong. |
| `note` | Why a value is missing, or `""`. |

#### `inputs[]`

| Key | |
|---|---|
| `key` | The input, `"unit.cooler.outlet_T"`. |
| `unit` | Its SI unit, `""` for a pure number. |
| `start` | The file's value. |
| `least`, `most` | Its limits, or `null`. |
| `value` | Its value at the answer, or `null`. |
| `standard_error` | How well the readings settle it, or `null` where a limit holds it. |
| `lower`, `upper` | Its 95% interval, or `null` where a limit holds it. |
| `at` | `"least"` or `"most"` where that limit holds it and the readings would take it further, else `""`. |

The CSV has a row for each reading: `reading`, `unit`, `used`, `read`, `error`,
`reconciled`, `its standard error`, `check`, `standard errors off` and `suspect`.
`reflux reconcile` prints what the tests say, then each reading and each input, to
5 significant figures.

## The dynamic report

`reflux dynamic separator.toml step --json step.json --csv step.csv` writes a run
through time (M13's D22): a format of its own, format 1, which changes only with a new
number. Every number is SI, and every list of values has one for each of `times`.

#### The run

| Key | |
|---|---|
| `format` | 1. |
| `reflux` | The version of reflux that wrote it. |
| `file` | The file, as the command line named it. |
| `dynamic` | The run's name. |
| `status` | `"finished"`; `"stopped"`, where it couldn't go on or `reflux serve` was told to cancel it, with everything it had by then; or `"failed"`, with `reason`, or `error` if the file didn't load. |
| `error` | Why the file didn't load, as the solve's `error`, or `null`. |
| `reason` | Why it stopped or failed, or `""`. |
| `stopped_at` | When it stopped, s, or `null`. |
| `from` | `"steady"` or `"start"`. |
| `lasts`, `tolerance` | The file's, or its defaults. |
| `times` | s: every `every`, and the end. A time at which something is changed at once is there twice, just before and just after. |
| `records` | What the file asks to keep: `name`, `of` (the expression), `unit`, `values`, each `null` where it has none, and `note`, why not the last time. |
| `vessels` | Each vessel, as below. |
| `controllers` | Each controller: `name`, `reads`, `unit`, `moves`, `moves_unit`, and its `reading`, `set_point`, `output` and whether it's `limited`, at an end of what it may move. |
| `valves` | Each valve that sets a flow: `name`, `kv` (m³/s of water at 1 bar), whether that was `sized` from the steady answer, and its `opening`, `flow` (mol/s) and whether it's `choked`. |
| `streams` | Each stream: `name`, `T`, `P`, `flow` (mol/s), `vapour_fraction`, `null` where it has none, and `flows`, each component's (`component`, `values`). |
| `energies` | Each unit's heat or work, W, above 0 into what's in it: `unit`, `name`, `rate`. |
| `warnings` | What to know about the answer: a valve that's choked, a phase that ran out. |
| `settled` | The units taken as settled at each moment, holding nothing. |
| `closure` | The run's balance, as below, or `null`. |
| `steps`, `rejected`, `evaluations` | The integrator's. |

#### `vessels[]`

| Key | |
|---|---|
| `name`, `type`, `volume` | m³. |
| `T`, `P` | K, Pa. |
| `level` | Its liquid's height over its whole height. |
| `amount` | mol. |
| `vapour_volume` | m³. |
| `phases` | How many. |
| `holds` | mol of each component: `component`, `values`. |

#### `closure`

| Key | |
|---|---|
| `material` | How far the worst component, or element where something reacts, is from closing, over all that was held or passed. |
| `energy` | The same for the energy, over that times R·T. |
| `heat` | J, taken by the units. |
| `components` | mol of each: `before` and `after`, what was held; `in` and `out`, what came and went; and `made` by reactions. |

The CSV has a row for each time: the time, then what's recorded, each vessel's,
controller's, valve's and stream's values, and each unit's heat or work, each column with
its unit and `NaN` where there's no value. `reflux dynamic` prints a row for each time
with each vessel's T, P and level, what each controller moved and what's recorded, to 5
significant figures.

## The fit report

`reflux fit reactions.toml rates --json fit.json --csv residuals.csv`
writes a fit's outcome (M8's D14, D15, D17): a format of its own, format 1,
which changes only with a new number. Every number is SI, each parameter
in the file's own form: an Arrhenius constant fitted centred on the data's
mean T is reported back as A and Eₐ.

#### The fit

| Key | |
|---|---|
| `format` | 1. |
| `reflux` | The version of reflux that wrote it. |
| `file` | The file, as the command line named it. |
| `fit` | The fit's name. |
| `status` | `"fitted"`; or `"failed"`, with `reason`, or `error` if the file didn't load. |
| `error` | Why the file didn't load, as the solve's `error`, or `null`. |
| `reason` | Why there's no fit, or `""`. |
| `kind` | `"rates"`, rate constants to rates, or `"vle"`, kᵢⱼ or an activity model's pairs to bubble points. |
| `data` | The data's file, as the fit names it. |
| `parameters` | Each parameter, as below, in the fit's order. |
| `correlation` | The parameters' correlations, a row each, in the file's form. |
| `centred` | Each constant fitted centred: `constant` and `t_ref`, the data's mean T. |
| `measurements` | The residuals: each measured rate, or each bubble point's P and measured y. |
| `dof` | The measurements less the parameters. |
| `s` | The weighted residuals' standard deviation, √(Σr²/dof), about 1 where the weights are the measurements' errors; or `null`. |
| `t` | Student's t at 0.975 on `dof`, each interval's half-width over its standard error; or `null`. |
| `residuals` | Each measurement against the model at the answer, as below. |
| `section` | The fitted constants as the file writes them, in its units, to 10 significant figures. |
| `iterations` | Levenberg–Marquardt's iterations. |
| `evaluations` | Its evaluations of the residuals. |

#### `parameters[]`

| Key | |
|---|---|
| `name` | As the fit names it: `k1.A`, `K_E.dH`, `K_H` or `kij[ethane, propane]`. |
| `unit` | Its SI unit, `""` for a pure number. |
| `file_unit` | The unit the file writes it in, `""` for a pure number. |
| `start` | Where the fit started it. |
| `value` | Its fitted value, or `null`. |
| `standard_error` | Its standard error, by linearisation, s²·(JᵀJ)⁻¹, or `null`. |
| `lower` | Its 95% interval's lower end, value − t·standard error, or `null`. |
| `upper` | And its upper end, or `null`. |

#### `residuals[]`

| Key | |
|---|---|
| `row` | The measurement's row in the data, from 0. |
| `column` | Its column: `r[hydrogenation]`, `P` or `y[ethane]`. |
| `measured` | Its measured value. |
| `model` | The model's at the answer. |
| `weighted` | Their difference, model less measured, over the measurement's error. |

The CSV has a row for each residual: `row`, `column`, `measured`, `model`
and `weighted`. `reflux fit` prints each parameter in the file's unit with
its standard error and interval, their correlations, and the fitted
constants as the file writes them.

## The water report

`reflux water T=450degC P=40bar --json water.json` writes one state of water
(M5a's D13): a format of its own, format 1, which changes only with a new
number. Every number is SI, per kg on IAPWS's reference (u = s = 0 for the
liquid at the triple point), and per mole by IAPWS's molar mass,
18.015268 g/mol. A property a state hasn't (a mixture's cp, a viscosity
outside its correlation's range) is left out.

| Key | |
|---|---|
| `format` | 1. |
| `reflux` | The version of reflux that wrote it. |
| `formulation` | `"IAPWS-95"` or `"IAPWS-IF97"`. |
| `reference` | The reference of h, s and u, as a sentence. |
| `given` | The two SPECs, as typed: `name` (`T`, `P`, `h`, `s`, `x` or `rho`), `text` (the value as typed) and `value` (in SI, per kg). |
| `T`, `P` | K, Pa. |
| `phase` | `"liquid"`, `"vapour"`, `"supercritical"`, `"saturated liquid"`, `"saturated vapour"`, or `"liquid and vapour"` for a wet state. |
| `x` | The vapour's mass fraction, at a saturated or wet state; else left out. |
| `region` | IF97's region (4 for a saturated or wet state); left out by IAPWS-95. |
| `per_kg` | The state's properties per kg, as below; a wet state's are the mixture's. |
| `per_mole` | The same per mole: `rho` (mol/m³), `v` (m³/mol), `h`, `s`, `u`, `cv`, `cp`; no `w`, `mu` or `lambda`. |
| `liquid`, `vapour` | A wet state's saturated phases, each as `per_kg`; else left out. |
| `sigma` | The surface tension at T, N/m, at a saturated or wet state; else left out. |
| `notes` | What the state should be read with: a metastable state below the triple point, a transport property's range. |

#### `per_kg`, `liquid`, `vapour`

| Key | |
|---|---|
| `rho` | kg/m³. |
| `v` | m³/kg. |
| `h`, `u` | J/kg. |
| `s`, `cv`, `cp` | J/(kg·K). |
| `w` | The speed of sound, m/s. |
| `mu` | The viscosity, Pa·s (R12-08; on IF97 its industrial form). |
| `lambda` | The thermal conductivity, W/(m·K) (R15-11; on IF97 its industrial form). |

`reflux water` prints the same, rounded to seven figures: one phase per kg
and per mole, or a wet state's liquid, vapour and mixture per kg and the
mixture per mole, then σ and any notes.

## The kinetics report

`reflux kinetics check reactions.toml [T P NAME=y ...] --json check.json`
writes what the check found (M14 step 6, the twin of the service's
`reflux/kinetics`): a format of its own, format 1. A file that doesn't read
writes nothing, and exits 1 with why.

| Key | |
|---|---|
| `format` | 1. |
| `reflux` | The version of reflux that wrote it. |
| `file` | The file, as named. |
| `reactions`, `rates` | How many reactions and rate laws it has. |
| `findings` | Each finding, as printed: `severity` (`"note"` or `"warning"`), `reaction` (its index from 0, −1 for the set), `site` (its site's name, or empty), `message`. |

## The rates report

`reflux kinetics explain reactions.toml [T P NAME=y ...] --json rates.json`
writes each rate as reflux read it, and given a state its factor table there
(M14 step 8, the twin of the service's `reflux/rates`): a format of its own,
format 1. Every value is in SI, and `null` with no state. A file that
doesn't read, or a state that's wrong, writes nothing, and exits 1 with why.

| Key | |
|---|---|
| `format` | 1. |
| `reflux` | The version of reflux that wrote it. |
| `file` | The file, as named. |
| `state` | `null`, or the state: `T` (K), `P` (Pa), and `y`, each species' `{"species", "y"}` in the file's order. |
| `rates` | Each rate, in the order of its reactions: `reaction` (its index from 0), `name`, `equation`, `law` (its form, basis and what it's per, as printed), `plain` (the rate as text that reads back), `unicode`, `latex`, `unit` (the rate's SI unit), `rate` (its value), `parts` and `uses`. |
| `rates[].parts`, `rates[].uses` | A rate's parts (its constant, its site's term and each of its terms, K, Q, Q/K), and every definition it uses, in the order defined: `label`, `text` (in Unicode), `plain` (as text that reads back), `value`, `unit`. |

## The envelope report

`reflux envelope plant.toml [--stream NAME] --json env.json` writes a
stream's phase envelope on the file's `[model]` (M12's D16): a format of
its own, format 1. The stream is a feed, or a stream of the solved
flowsheet by name; a file with one feed needs no name. A compound the
stream lacks is left out of the trace (its fractions 0 in every point).
Every number is SI.

| Key | |
|---|---|
| `format` | 1. |
| `reflux` | The version of reflux that wrote it. |
| `file`, `stream`, `model` | The file, the stream's name, and the model's `equation` as `model.equation` gives it. |
| `components`, `z` | The file's compounds and the stream's mole fractions. |
| `points` | The line in the trace's order, each `{ t, p, liquid, vapour, metastable }`: K, Pa, each phase's mole fractions (the feed's side is z), and whether a stability test of the feed there finds a third phase. Dew points first, through the critical point, then bubble points. |
| `criticals` | Where the line's K pass through 1, `{ t, p }`, in the trace's order: its critical points. |
| `cricondenbar`, `cricondentherm` | The line's greatest P and greatest T, `{ t, p }`, or `null` where the trace ended before them. |
| `ended`, `complete` | Why the trace stopped, and whether it stopped where it was told (back below its start's P). |
| `critical_points` | The composition's critical points by Heidemann and Khalil, `{ t, p, v, stable }` (v in m³/mol; `stable` false for one inside the two-phase region); none for a model without F(T, V), LKP's, or a stream lacking a compound. |
| `critical_note` | Why `critical_points` is empty, or `""`. |

`reflux envelope plant.toml --binary A B --at "300 K" --json bin.json`
writes two of the file's compounds' P–x–y diagram at a temperature, or
T–x–y at a pressure (`--at "1 atm"`), on the file's model with its other
compounds absent: format 1 too.

| Key | |
|---|---|
| `format`, `reflux`, `file`, `model` | As above. |
| `components` | A and B. |
| `kind`, `at` | `"pxy"` at `at` K, or `"txy"` at `at` Pa. |
| `branches` | Each trace, `{ from, points, end, ended }`: the compound it starts from pure; its points `{ x, y, t, p }`, x and y A's mole fractions; why it stopped, `"pure"` (at the other compound), `"critical"`, `"split"` (the liquid splits in two) or `"no_answer"`, and `ended`, in words. |
| `azeotropes` | `{ x, t, p, minimum_boiling }`, each finished by flash's `azeotrope_t` or `azeotrope_p`. |
| `notes` | Why a second branch wasn't traced. |

`reflux envelope` prints the same, rounded to seven figures, and exits 0
with an envelope or a diagram, 1 when the file didn't load, its flowsheet
didn't solve for a stream that isn't a feed, or the model gave no answer,
and 2 for a wrong command.

## Exit status

| Status | |
|---|---|
| 0 | It solved, and every report was written. |
| 1 | The flowsheet didn't load or didn't solve, or a report couldn't be written. |
| 2 | The command is wrong: an unknown option, say, or no file. |

`reflux study` exits 0 when the study ran, failed points and all, which its
table lists; 1 when its file didn't load or has no studies, or a report
couldn't be written; and 2 for a wrong command, a study name that isn't
there included.

`reflux optimize` exits 0 with an optimum; 1 when its file didn't load or
has no optimisations, when it found no optimum, or when a report couldn't be
written; and 2 for a wrong command.

`reflux reconcile` exits 0 with an answer, whether or not the readings agree,
which its report's `status` says; 1 when its file didn't load or has no
reconciliations, when it found no answer, or when a report couldn't be written;
and 2 for a wrong command.

`reflux dynamic` exits 0 when the run reached its end; 1 when its file didn't load or
has no runs, when it couldn't start or stopped on the way, or when a report couldn't be
written; and 2 for a wrong command.

`reflux fit` exits 0 with a fit; 1 when its file didn't load or has no
fits, when the fit failed, or when a report couldn't be written; and 2 for a
wrong command, `--workers` included.

`reflux water` exits 0 with a state; 1 when water has no state there, or
the formulation none (outside its range, above the melting pressure of
ice, no saturation above the critical point), or a report couldn't be
written; and 2 for a wrong command, a pair of SPECs that doesn't fix one
state included.
