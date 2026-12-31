# The flowsheet file format

A flowsheet is a [TOML](https://toml.io) file, format 1 to 11:
format 2 (M9) adds reactions and reactors, format 3 (M8) adds specs,
studies, optimisations and fits, format 4 (M6) adds γ–φ fluids, whose liquid
is an activity model, and the decanter, and (M5a) water by IAPWS-95,
format 5 (M5b) adds water by IF97 and `[transport]`, a liquid pair's
viscosity parameter, and format 6 (M7) adds columns, the heat exchanger,
models per unit and the splitter by an outlet's flow, format 7 (M10b) the
`python` unit, format 8 (M12) the equations of state, format 9 (M14)
`[diagram]`, the layout, and open ports, format 10 (M13) Newton's method
for the recycles and reconciliations, and format 11 (M16) closed loops,
petroleum cuts, the pipe, the yield reactor and trays' efficiencies. A file
of reactions alone may be format
2 or later. Each reads every earlier format's sections as that format does.
[testdata/flowsheets/reference.toml](../testdata/flowsheets/reference.toml) is
a complete example:

```toml
format = 1

[components]
names = ["methane", "ethane", "propane", "n-butane", "n-pentane"]

[model]
equation = "PR"

[solver]
method = "wegstein"

[feed.feed]
T = "300 K"
P = "30 bar"
flow = "100 mol/s"
mole_fractions = { methane = 0.7, ethane = 0.1, propane = 0.08, n-butane = 0.07, n-pentane = 0.05 }

[unit.mixer]
type = "mixer"
in = ["feed", "recycle"]
out = "mixed"

[unit.cooler]
type = "heater"
in = "mixed"
out = "cold"
outlet_T = "230 K"
```

`flowsheet.load(path)` reads a file and checks all of it. Anything wrong is
refused with its line, its key, a reason, and suggestions for a misspelt name:

```
flowsheet: line 29: unit.cooler.type: no unit type heatr (did you mean heater?)
```

A key the format doesn't have is an error, not ignored, so a misspelling can't
silently leave a default in place.

`reflux solve plant.toml` solves a file and prints its stream table, and
`--json` and `--csv` write its results: [report-format.md](report-format.md)
describes them.

## Numbers and units

Every physical number is a string with its unit, such as `"230 K"` or
`"100 kmol/h"`. A bare number there is refused, because that's how a pressure in
bar gets read as pascals.

| Kind | Units |
|---|---|
| temperature | `K`, `degC`, `°C`, `degF`, `°F`, `R` |
| temperature difference | the same, with no offset: `"9 degF"` is 5 K |
| pressure | `Pa`, `kPa`, `MPa`, `bar`, `mbar`, `atm`, `psi`, `psia`, `mmHg`, `torr`, and the gauge `barg` and `psig`, above 1 atm |
| pressure difference | as pressure, without the gauge units |
| molar flow | `mol/s`, `mol/min`, `mol/h`, `kmol/s`, `kmol/min`, `kmol/h`, `lbmol/h` |
| mass flow | `kg/s`, `kg/min`, `kg/h`, `g/s`, `t/h`, `lb/s`, `lb/h` |
| power and duty | `W`, `kW`, `MW`, `kJ/s`, `kJ/h`, `MJ/h`, `GJ/h`, `kcal/h`, `Btu/h`, `hp` |
| molar enthalpy | `J/mol`, `kJ/mol`, `kJ/kmol`, `MJ/kmol`, `Btu/lbmol` |

A fraction, such as an efficiency, can be a plain number or a percentage: `0.75`
or `"75 %"`.

These are each kind's common units. Any unit of the right dimension reads too,
prefixed or compound, such as `"10 lbmol/min"`, `"3 kJ/s"` or `"5 m^3/h"`, with
no space inside the unit. A unit of another dimension is refused with what it's
a unit of. [design.md](design.md#units-of-measure) lists the symbols and
prefixes, and how a compound unit is written.

## `format`

Required: 1, 2 for a file with reactions or reactors, 3 for a file with
specs, 4 for a file with an activity model, a decanter or IAPWS-95, 5
for a file with IF97 or `[transport]`, 6 for a file with a column, 7
for a file with a `python` unit, a unit written in Python (M10b's D11), as
the Python package writes every file, or 8 for a file with one of M12's
models: LKP, CPA, PC-SAFT, PSRK, or a cubic with an EoS/Gᴱ `mixing` rule, 9 for a
file with a `[diagram]`, 10 for a file solved by Newton's method, with a
`[reconcile]`, or with what runs through time: a tank, a vessel's volume, a valve's
opening, a `[controller]` or a `[dynamic]`, or 11 for a file with a closed loop, a
`[loop]`, or with petroleum cuts, a `[cut]` or an `[assay]`. The application moves a file to the first format that reads what an edit puts
in it. A later format will come with a way to migrate.

## `[components]`

| Key | |
|---|---|
| `names` | Required. A list of compounds, by name, alias or CAS number, and of the file's own petroleum cuts and distillation curves, by theirs (below). |
| `data` | A list of directories of your own component files, which are read after the data root's compounds and override them. A relative path is from the flowsheet file. The data root is `$REFLUX_DATA`, or the `data` folder reflux came with ([data-format.md](data-format.md#your-own-components)). |

[data-format.md](data-format.md) describes a component file.

## `[cut.NAME]` (format 11)

A petroleum cut: a part of an oil, known by where it boils and how dense it is, in place of
a list of compounds (M16's D8). Listed in `[components]` by its name, it's a component like
any other.

```toml
[components]
names = ["methane", "n-butane", "gas oil"]

[cut."gas oil"]
boiling_point = "287 degC"
specific_gravity = 0.862
```

| Key | |
|---|---|
| `boiling_point` | Required. At 1 atm. |
| `specific_gravity`, `api_gravity` | Required, one of them: its density at 60 °F over water's, or the API's measure of the same. |
| `molar_mass` | If it's been measured. |
| `critical_temperature`, `critical_pressure`, `acentric_factor` | If they're known. |

What isn't given is estimated: Tc, Pc, ω and the gas's heat capacity by Kesler and Lee's
correlations, and the molar mass by Riazi and Daubert's of 1987
([design.md](design.md#petroleum-cuts), and [data-quality.md](data-quality.md) for how far off
they are). A value given is used as it is, and in the estimates that rest on it. The report
says which are which. One that boils outside 20 to 560 °C, or whose specific gravity is
outside 0.630 to 0.973, solves with a warning, since the correlations weren't made for it.

**A cut works with** `PR`, `SRK`, `RK`, `vdW` and `LKP`, with no interaction parameter with any
other component unless the file gives the pair one. Any other model is refused, having no
parameters for it: a cut has no UNIFAC groups, and no activity model's pairs.

**It can't react.** It has no formula and no heat of formation, and inventing either would
pass for a measurement (D11). A Gibbs reactor wants it named in `inert`, and passes it
through. A `yield_reactor` can make one or use one, given a `heat_of_reaction`.

**Its viscosity and surface tension** are estimated as well, from the same two numbers, so a
`pipe` can carry an oil, and the report has both with the method that gave them. A liquid's
viscosity is the least certain of all these estimates: 13 % off on average, and up to 89 %. It has
no thermal conductivity, which the report leaves out with why.

## `[assay.NAME]` (format 11)

A distillation curve, cut into parts of the same volume (M16's D10). It's listed in
`[components]` by its name, which stands for all of its cuts.

```toml
[components]
names = ["propane", "n-butane", "naphtha"]

[assay.naphtha]
kind = "D86"
distilled = ["0 %", "10 %", "30 %", "50 %", "70 %", "90 %", "95 %"]
temperatures = ["55 degC", "78 degC", "95 degC", "110 degC", "127 degC", "149 degC", "157 degC"]
specific_gravity = 0.735
cuts = 6

[feed.raw]
T = "110 degC"
P = "9 bar"
molar_flows = { propane = "4 mol/s", n-butane = "11 mol/s", naphtha = "85 mol/s" }
```

| Key | |
|---|---|
| `kind` | Required. What its temperatures are: `"TBP"`, true boiling points, or `"D86"`, ASTM D86's, which are turned into true ones by the method of the API's Technical Data Book of 1987. |
| `distilled` | Required. How much had distilled at each point, by volume, as percentages or fractions, each more than the last. |
| `temperatures` | Required. The temperature at each, at 1 atm, none below the last. |
| `specific_gravity`, `api_gravity` | Required, one of them: the whole's. |
| `cuts` | Required. How many, 1 to 50. Each is a compound in every flash, so more of them take longer. |

- **Its cuts are `naphtha_1`, `naphtha_2`** and so on, lightest first, in the report and wherever
  one of them is wanted alone. Each boils at the mean of its part of the curve. Its density
  comes from Watson's K, one for the whole curve, chosen so that the cuts' densities add up to
  the whole's.
- **The curve's name stands for all of them** in a table by component. In a composition its
  flow or fraction is shared out as the curve says: by moles in `molar_flows` and
  `mole_fractions`, by mass in `mass_flows` and `mass_fractions`. In a
  `component_separator`'s fractions each cut takes the whole value. In a pair of
  `kij_overrides` or `[[model.eos_pairs]]` it's each cut against the other compound. In an
  expression, `gas.n[naphtha]` is all of them together, in a column's specifications too.
- **Where the curve stops short,** it carries on in a straight line to 0 and to 100 %, and
  the report says so. The API's method has no temperature past 95 %, so what a D86 curve has
  there is left out.
- **A D86 curve can be too flat for the method,** which would then give true boiling points that
  fall. It's refused, saying where.
- A name is one thing alone: a cut or a curve can't be called what a compound in the data
  is, or what another curve's cut is.

**What a cut or a curve is made from can be varied,** by a study, an optimisation or a
reconciliation: `cut.gas oil.boiling_point`, `assay.naphtha.temperatures[3]`. The number of cuts
can't. Every property in the flowsheet moves with it, so the file is read again at each value,
and the derivatives by it are differences. A specification, a controller and a run through
time can't vary one.

[testdata/flowsheets/naphtha_stabiliser.toml](../testdata/flowsheets/naphtha_stabiliser.toml) has
a curve, and [oil_absorber.toml](../testdata/flowsheets/oil_absorber.toml) a cut.

## `[model]`

An equation of state:

| Key | |
|---|---|
| `equation` | Required: `"PR"`, `"SRK"`, `"RK"` or `"vdW"`. |
| `kij` | `true` by default: binary interaction parameters from ChemSep's bank. |
| `alpha` | `"equation"` by default, or `"mathias_copeman"`, for PR only. |
| `kij_overrides` | A list of pairs set by hand: `[{ a = "methane", b = "ethane", k = 0.01 }]`. |

Or in format 4 water alone by IAPWS-95 (M5a's D12), `equation =
"IAPWS-95"`, with `[components] names` water by any of its names or its CAS
number, and no other key: it has neither α nor kᵢⱼ, so `alpha`, `kij` and
`kij_overrides` are refused, and so are water with another compound (which
needs a mixture model reflux hasn't yet) and any other compound. Its H and S
are on reflux's reference, as every fluid's are, so its units balance with
the rest; `reflux water` gives its states on IAPWS's
([design.md](design.md#reflux-water)).
[testdata/flowsheets/rankine.toml](../testdata/flowsheets/rankine.toml) is a
Rankine cycle on it.

Or in format 5 water alone by IAPWS-IF97 (M5b's D15), `equation = "IF97"`,
refused as IAPWS-95 is: IF97's regions and region 4's saturation line behind
the flash, its range 273.15 K to 1073.15 K up to 100 MPa and to 2273.15 K up
to 50 MPa, its H and S IF97's plus reflux's reference
([design.md](design.md#if97-as-a-phase-model)). TV and UV flashes refuse
it. [testdata/flowsheets/rankine_if97.toml](../testdata/flowsheets/rankine_if97.toml)
is the same Rankine cycle on it.

Or in format 4 a γ–φ fluid (M6's D12), whose liquid's fugacity is
xᵢγᵢPᵢˢᵃᵗφᵢˢᵃᵗ times the Poynting correction, and whose vapour is the ideal
gas or an equation of state ([design.md](design.md#the-γφ-liquid)):

```toml
[model]
liquid = "NRTL"
vapour = "PR"
henry = ["carbon dioxide"]

[[model.pairs]]
a = "water"
b = "methanol"
tau_ab = "3317.08 J/mol / (R*T)"
tau_ba = "-790.97 J/mol / (R*T)"
alpha = "0.3"
```

| Key | |
|---|---|
| `liquid` | Required: `"Wilson"`, `"NRTL"`, `"UNIQUAC"`, `"UNIFAC"`, `"UNIFAC-LLE"` or `"UNIFAC-Dortmund"`. The binary models take ChemSep's banks, each pair's first listing; UNIFAC each compound's groups from its component file. |
| `vapour` | `"ideal gas"` by default, or an equation, `"PR"` and so on. |
| `kij` | For a cubic vapour: `true` by default, ChemSep's bank for its equation. |
| `poynting` | `true` by default: the Poynting correction, each solvent's liquid volume from its density correlation. |
| `henry` | Henry's-law solutes, by name, beyond those taken as solutes anyway: a gas with Henry's constants in a solvent present whose Tc is below every solvent's vapour-pressure range, such as hydrogen in water. In water, a gas IAPWS covers takes IAPWS's constant (G7-04), and the rest ChemSep's `henrys_law.ipd`. |
| `missing` | `"refuse"` by default: a pair of solvents the bank doesn't list is refused, by name. `"ideal"` gives it no energy of interaction, an ideal pair for NRTL and Wilson and no residual interaction for UNIQUAC, and the report warns of it. |
| `pairs` | `[[model.pairs]]`: a binary model's pairs, each in place of the bank's (below). |

Each `[[model.pairs]]` is a pair of solvents, `a` and `b`, and the model's
parameters for it, each an expression in T that comes out a pure number,
with units, the SI's constants (`R`) and `T` ([Reactions](#reactions-format-2)
has the language):

| Model | Keys |
|---|---|
| NRTL | `tau_ab`, `tau_ba`, `alpha`, all required |
| UNIQUAC | `tau_ab`, `tau_ba` |
| Wilson | `lambda_ab`, `lambda_ba` |

`tau_ab` is a's with b: NRTL's τ_ab in G_ab = exp(−α τ_ab), UNIQUAC's τ_ab,
Wilson's Λ_ab. UNIFAC takes none, its parameters being its groups'. A bank's
pair is written in the same language in the report: NRTL's methanol–water
is `tau_ab = "792.8020 K / (1.98721*T)"` for water with methanol, A₁₂ in
cal/mol over DECHEMA's R, which the bank was fitted with.

Or in format 8 one of M12's models (D16), each from its parameter file in
the data root's `parameters/` ([data/parameters/NOTICE.md](../data/parameters/NOTICE.md)),
each value with its source in the report:

| `equation` | |
|---|---|
| `"LKP"` | Lee–Kesler–Plöcker, each compound's Tc, Pc and ω from its file, Plöcker's kᵢⱼ (1 for a pair his Table I lacks). A `PhaseModel`, with no F(T, V): TV and UV flashes refuse it. |
| `"CPA"` | Cubic-plus-association (SRK with Wertheim's term), Kontogeorgis et al.'s parameters. A compound they don't give is refused. `rule`, `"CR-1"` or `"ECR"`, is the combining rule for two self-associating compounds: by default the one the file's pairs were fitted with, refused where they differ. |
| `"PC-SAFT"` | Gross and Sadowski's parameters, else Esper et al.'s; a compound Esper fitted with a dipole is refused, as reflux's PC-SAFT has no polar term. |
| `"PSRK"` | SRK with each compound's Mathias–Copeman constants (Soave's α where its file lacks them, noted), MHV1 and UNIFAC on PSRK's table. It takes no other key. |

`[[model.eos_pairs]]` set a pair's parameters in place of the file's: `a`
and `b`, and `k` (a kᵢⱼ; LKP's is on Tc), and for CPA and PC-SAFT a cross
association, `epsilon` (εᵢⱼ, a temperature, ε/R) and `beta` (βᵢⱼ, or
PC-SAFT's κᵢⱼ), each an expression in T:

```toml
[model]
equation = "CPA"
rule = "ECR"

[[model.eos_pairs]]
a = "water"
b = "methanol"
k = "-0.0315 + 1.83e-4*(T in K)"
```

Or a cubic with an EoS/Gᴱ rule (format 8, M12's D10): `equation`, a
cubic's; `mixing`, `"HV"`, `"MHV1"`, `"MHV2"` or `"WS"` (Wong–Sandler);
`liquid`, the activity model whose Gᴱ it takes, with `missing` and
`[[model.pairs]]` as a γ–φ fluid's; `alpha` as above. The rule mixes a in
place of kᵢⱼ, so `kij` and `kij_overrides` are refused; Wong–Sandler's own
kᵢⱼ are `[[model.eos_pairs]]`' `k`, 0 for a pair not given.

```toml
[model]
equation = "SRK"
mixing = "MHV2"
liquid = "NRTL"
```

### `[model.NAME]` (format 6)

A model of its own (M7's D16), as `[model]` is written, which a unit takes
by `model = "NAME"`; every other unit is on `[model]`. Every model has the
file's components. A methanol plant's reactor on PR and its column on
NRTL:

```toml
[model]
equation = "PR"

[model.nrtl]
liquid = "NRTL"

[unit.column]
type = "column"
model = "nrtl"
```

**A stream's H is in the model of the unit that made it,** and a feed's in
that of the unit that takes it. Where a stream enters a unit of another
model, it's flashed again at its T and P in that unit's model: its
enthalpy jumps by the two models' residual enthalpies' difference, since
they share the ideal gas. The report gives each such crossing and its jump
([report-format.md](report-format.md)), and the whole flowsheet's energy
balance counts it. `[transport]`'s pairs are `[model]`'s; a model of its
own has its compounds' own.

## `[transport]`

Optional, in format 5 (M5b's D15): what a phase's transport in the report
takes beyond the compounds' correlations ([report-format.md](report-format.md),
`model.transport`). Nothing in a solve uses it.

```toml
[[transport.pairs]]
a = "water"
b = "ethylene glycol"
G = "2.1 - 300 K / T"
```

| Key | |
|---|---|
| `pairs` | `[[transport.pairs]]`: a liquid pair's Grunberg–Nissan G, ln μ = Σxᵢ ln μᵢ + ½ΣΣxᵢxⱼGᵢⱼ ([design.md](design.md#transport-of-mixtures)). Every pair not listed has G = 0, the logarithmic rule, which leaves an aqueous mixture's viscosity 40% to 70% low ([m5b-plan.md](m5b-plan.md), D6). |

Each `[[transport.pairs]]` has `a` and `b`, two of the components, and `G`,
an expression in T that comes out a pure number, in the language of
`[[model.pairs]]`. A pair is listed once, either way round. Water by
IAPWS-95 or IF97 takes IAPWS's own transport, with no pairs.

## `[solver]`

Optional, as is each key.

| Key | |
|---|---|
| `method` | `"wegstein"` by default, `"direct"`, `"broyden"`, or from format 10 `"newton"`. A loop too slow for Wegstein goes on by Newton, halfway through its passes, if it's allowed 40 or more, and by Broyden if Newton fails. |
| `tol` | `1e-9` by default: how far a tear variable may move in a pass, as a fraction of its scale. |
| `max_iterations` | 100 by default. |
| `tears` | A list of streams to tear, whatever the search would choose. Others are added if the loops need them. |

`"newton"` finds a block's tears and its specs' values together, from every
unit's exact derivatives, in 1 to 6 steps where Wegstein may take dozens of
passes. A step is halved while a unit refuses it or it leaves the tears more than
twice as far apart. If it fails, the block is solved from the start as it is
by default, and the report's `solved_by` says so.

## `[feed.NAME]`

A stream entering the flowsheet. It takes two state keys and a composition.

**State,** one of:

| Keys | |
|---|---|
| `T`, `P` | |
| `P`, `H` | `H` is the molar enthalpy, on the fluid's reference state. |
| `T`, `vapour_fraction` | |
| `P`, `vapour_fraction` | |

**Composition,** one of:

| Keys | |
|---|---|
| `flow`, `mole_fractions` | `flow` is a molar or a mass flow. |
| `flow`, `mass_fractions` | The same. |
| `molar_flows` | Each component's flow. |
| `mass_flows` | Each component's flow. |

Each is a table by component, and a component left out is 0: `mole_fractions = {
methane = 0.75, n-pentane = 0.25 }`. Fractions must sum to 1 within 1e-6. Mass
bases are converted to moles with the components' molar masses.

## `[loop.NAME]` (format 11)

A closed loop, such as a fridge's refrigerant or a steam cycle's water: units whose
streams go round and round, with nothing fed to them, so nothing else says what goes
round (M16's D5). NAME is yours.

```toml
[loop.refrigerant]
stream = "liquid"
flow = "1 mol/s"
mole_fractions = { propane = 1 }
```

| Key | |
|---|---|
| `stream` | One of the loop's streams: the place its flow and composition are known at. |
| the composition | What goes round, as a feed gives it (above). |
| `T`, `P` | A first guess at that stream's, either or both. Seldom needed: they're worked out from what the units leave at, and no answer depends on them. |

The solve finds the stream's pressure and enthalpy, by Newton's method whatever
`[solver]` asks for, and takes them only if the stream comes back as it left and the heat
and work round the loop add up to nothing.

- **Something in the loop has to set its pressure and its temperature.** If every unit
  only changes the pressure by so much (`delta_P`), it could be anything, and the solve is
  refused: give one its `outlet_P`. If every heat in it is given (`duty`), its temperature
  is open the same way: give one heater the T or the vapour fraction it leaves at.
- **What goes round comes back as it was.** It may part and meet again, or react and
  react back, but one that makes or takes anything is refused.
- **A heat exchanger's two sides are apart:** what goes in at `hot_in` leaves at
  `hot_out`. So a refrigerant is a closed loop though the gas it cools passes through the
  same exchanger, and two fridges in cascade are two loops, each with its own `[loop]`.
  Where both sides are in one loop, as when a fridge's liquid warms its own suction, one
  `[loop]` does for it.
- **One without a `[loop]`** still loads from format 9, to be finished on the diagram,
  and only its solve is refused.
- **Something fed to it** makes it a recycle like any other, which takes no `[loop]`.
- A run through time takes no closed loop.

What goes round can be varied, by a spec, a study or an optimisation:
`loop.refrigerant.flow`. [testdata/flowsheets](../testdata/flowsheets) has a fridge, a
chiller, two fridges in cascade and a steam cycle.

## `[estimate.NAME]`

A first value for a stream, with the same keys as a feed. The stream is then
torn, so it has to be in a loop. A tear needs one when its first pass would
otherwise fail, as when a gas guess would reach a pump, or when a column on the loop is
asked for more than its fresh feed alone brings. A heat exchanger or an extractor on it
needs none: until the loop has filled, the one passes on what it can't exchange, and the
other its feed and its solvent as they come.

## `[unit.NAME]`

Every unit has a `type` and its streams, and exactly one of each kind of
specification. In format 6 any unit may take `model`, one of the file's
`[model.NAME]` (above), by its name. A stream is named at both ends, on the outlet that makes it and
the inlet that takes it, and a stream that no inlet takes is a product.

`in` and `out` are a stream or a list, in port order. Two-outlet drums name their
outlets instead.

In format 9 a port may be open, `""`, named to no stream yet: a unit put on
the application's diagram away from every stream has each of its ports so,
until a drag joins them. The file loads, and every check but the solve's
is made (a stream from nowhere is still refused); a solve is refused at the
unit, `port in2 is open: join it to a stream to solve`, and the
application marks each `""` so. A mixer's two inlets `["feed", ""]` are
two ports, the second open. A port, or a whole `in` or `out`, may be left
out, and is open; `in = ""` for a unit with several inlets is all of them
open. Before format 9 an open port is refused where it's written.

In format 9 a unit may be unfinished: any setting its type needs may be
left out, or given as `""`, in its table, in a list or a table within it
(`fractions = [0.4, ""]`), or a whole one (a reactor with no reaction, a
column short of a specification). The file loads, with everything that is
given checked as it always is, and a solve is refused at the unit with the
first thing it lacks, `efficiency is missing` or `a specification is
missing: give one of outlet_P, delta_P`. A value that's there and wrong is
refused at load, as in any format, and so is a missing one before format 9.

In format 9 a flowsheet may also have no `[feed]` and no `[unit]` yet, as
a new one has: its components and model are read and checked, and a solve
is refused, `a flowsheet needs a unit`. It still needs a component, which
the model is built from. Before format 9 each is refused (`feed is
missing`, `unit is missing`).

In format 9 a feed may go to no inlet yet, as one the application's palette
puts on the diagram before it's joined: the file loads, and a solve is
refused, `feed spare goes to no inlet: join it to a unit to solve`. Before
format 9 it's refused at load (`feed spare goes to no inlet`).

```toml
format = 9

[unit.heater1]
type = "heater"
in = ""
out = ""
duty = "0 W"
```

### `mixer`

Any number of inlets, at least 2.

| Key | |
|---|---|
| `in`, `out` | A list of inlets, and one outlet. |
| `P` | The outlet's pressure, at most the lowest inlet's. By default, the lowest inlet's. |

### `splitter`

| Key | |
|---|---|
| `in`, `out` | One inlet, and a list of outlets. |
| `fractions`, `flows` | Exactly one. `fractions`: one for each outlet, summing to 1. `flows` (format 6, M7's D18): one of two outlets, by its stream's name, and its flow, `flows = { recycle = "3 mol/s" }`, the other outlet taking the rest; refused when it's more than the inlet's. Either can be varied: `unit.split.fractions[0]`, `unit.split.flows.recycle`. |

### `valve`

One of `outlet_P` or `delta_P`, the drop. Isenthalpic. In format 10 it may also be a
real valve, whose flow in a run is what its opening and the pressures either side let
through ([Runs](#runs-through-time-format-10)). A steady solve reads past these keys.

| Key | |
|---|---|
| `opening` | From 0, shut, to 1, wide open. With it, the valve sets the flow. |
| `Kv` | Its size: the water it passes wide open at a 1 bar drop, `"12 m3/h"`. Without it, whatever passes the steady answer's flow at `opening`. |
| `characteristic` | `"linear"` by default, or `"equal percentage"`, 50 to 1, which shuts at 0. |
| `xT`, `FL` | Its maker's pressure drop ratio for choked gas, 0.7 by default, and its liquid pressure recovery, 0.9. |

### `heater`

For cooling too: a duty or `delta_T` below 0. One of:

| Key | |
|---|---|
| `outlet_T` | |
| `delta_T` | |
| `duty` | Heat added. |
| `outlet_vapour_fraction` | |

and optionally `pressure_drop`.

### `pump`, `compressor`, `expander`

One of `outlet_P` or `delta_P`, and `efficiency`, which is required.

A pump takes liquid only. Its work is v·ΔP/η, with v the inlet's. A compressor or
expander finds its isentropic outlet, then applies the efficiency.

### `flash_drum`

| Key | |
|---|---|
| `in` | One inlet, or a list. |
| `vapour`, `liquid` | The two outlets. With one phase, the other is empty. Two liquids both leave by `liquid`, as from a vessel without a boot, and the unit's report warns of it. |
| `T` or `duty` | One of these. A duty of `"0 W"` is adiabatic. |
| `P` | The drum's pressure, at most the lowest inlet's. By default, the lowest inlet's. |

In format 10 a drum may have a vessel, which a run needs to know how much it holds. A
steady solve reads past it.

| Key | |
|---|---|
| `volume` | The vessel's. With it, the drum holds what's in it. |
| `level` | Its liquid's height, over the vessel's, in the steady answer: 0.5 by default, or 0 where that has no liquid. |
| `shape`, `height_to_diameter` | A cylinder, `"upright"` by default or `"lying"`, three times as tall (or long) as it's wide unless this says. |
| `pressure` | `"free"` by default: it moves with what the vessel holds. `"held"`: whatever vapour that takes leaves, so nothing else may set the vapour's flow. |
| `vapour_flow`, `liquid_flow` | An outlet's flow in a run, given outright rather than by a valve. |
| `start` | What it holds when a run starts from each vessel's own start: `{ T, mole_fractions, amount }`, or `P` in place of `amount`, with the vessel filled at that pressure. |

### `tank` (format 10)

A vessel open above its liquid, at its own pressure whatever its level. Steady, it
mixes its inlets, as a drum that keeps its phases together. In a run its level moves,
and it stops if it overflows or its liquid boils.

| Key | |
|---|---|
| `in`, `out` | One inlet, a list, or none, `[]`, and one outlet. |
| `T` or `duty`, `P` | As a flash drum's. |
| `volume` | Required. |
| `level`, `shape`, `height_to_diameter`, `start` | As a flash drum's. |
| `outlet_flow` | Its outlet's flow in a run. |

### `decanter`

A three-phase separator (format 4, M6's D11): a flash drum with an outlet
for each phase.

| Key | |
|---|---|
| `in` | One inlet, or a list. |
| `vapour`, `light`, `heavy` | The three outlets: the vapour, the lighter liquid and the denser, by mass density. Any of them may be empty. A single liquid leaves by `light`. |
| `T` or `duty` | One of these. A duty of `"0 W"` is adiabatic. |
| `P` | Its pressure, at most the lowest inlet's. By default, the lowest inlet's. |

### `pipe` (format 11)

A length of pipe of one diameter and one slope: what flows along it loses pressure to
friction and to the rise, and gains or loses heat.

```toml
[unit."export line"]
type = "pipe"
in = "gas"
out = "delivered"
length = "12 km"
diameter = "0.3 m"
rise = "40 m"
U = "2 W/(m^2*K)"
outside_T = "8 degC"
```

| Key | |
|---|---|
| `length`, `diameter` | Required: its length, and its diameter inside. |
| `roughness` | Its wall's, 0.045 mm by default, new steel's. At most a twentieth of the diameter. |
| `rise` | How much higher its outlet is than its inlet, below 0 going down, and no more than its length. Given one, the pipe has an energy stream `lift`, what the rise takes. |
| `fittings` | The K's of its bends, valves and the rest added up, spread along it. |
| `duty` | Heat into what flows, spread evenly along it. |
| `U`, `outside_T` | In place of a duty: a heat transfer coefficient over the inside of its wall, and the temperature outside it. With neither, it neither gains nor loses heat. |

**One phase** loses pressure by Darcy's equation, with Colebrook's friction factor, or 64/Re where
the flow is laminar. A gas speeds up as it expands, which counts. **A gas and a liquid** lose it by
Beggs and Brill's method, at any slope ([design.md](design.md#the-pipe)). Its viscosity is the
model's own, by `[transport]`.

A pipe doesn't find its flow from the pressures at its ends. A specification does:
`vary = "feed.gas.flow"` to meet `delivered.P = 40 bar`.

**It's refused** where what flows reaches the speed of sound, runs out of pressure, or comes to
two liquids, with how far along that is. So is a gas that starts to condense just short of the speed
of sound, which can't be followed there. It warns where Beggs and Brill's fit gives the liquid less
than none of the pipe, or more than all of it. Its derivatives are differences, since the flow's
pattern changes at edges.

### `component_separator`

| Key | |
|---|---|
| `in` | One inlet. |
| `out` | Two outlets. |
| `fractions` | A table by component: how much of each goes to the first outlet. A component left out all goes to the second. |
| `T`, `P` | Both outlets' state. |

### `heat_exchanger` (format 6)

Two streams exchange heat (M7's D17): `hot_in` and `cold_in`, `hot_out` and
`cold_out`. Its spec gives the duty; every answer is checked along both
sides' H–T curves, from PH flashes at 24 equal steps of the duty and at
each side's bubble and dew points, for a temperature cross, which a check
of the two ends misses where a stream changes phase. A cross is refused,
saying where.

| Key | |
|---|---|
| `hot_outlet_T`, `cold_outlet_T`, `duty`, `min_approach`, `UA` | Exactly one: either outlet's T; the duty from the hot side to the cold; the least of the hot side's T less the cold's along the curves; or UA, `"3 kW/K"`, by zones between the curves' points, each its duty over its log-mean temperature difference. |
| `flow` | `"counter"` (by default) or `"co"`. |
| `hot_pressure_drop`, `cold_pressure_drop` | Each side's, 0 by default, taken linearly along it. |

### Reactors (format 2)

Five unit types run a file's reactions (M9, D10), each with one inlet `in`
and one outlet `out`, its outlet a flash at its state, and its balance
checked on its elements, which is what a reaction conserves. A reactor
works in one phase, by an equation of state: on a γ–φ fluid it's refused,
saying so, and an outlet that would split is refused too (M6's D11).
[testdata/flowsheets/reformer.toml](../testdata/flowsheets/reformer.toml)
is a whole file: a steam reformer as a packed bed, on Xu and Froment's
kinetics.

```toml
[unit.reformer]
type = "pfr"
in = "feed"
out = "product"
volume = "1 m^3"
length = "1 m"
catalyst = { loading = "0.386 kg/m^3", void_fraction = 0.4, particle_diameter = "2 mm" }
pressure_drop = "ergun"
```

Every reactor takes these, each optional:

| Key | |
|---|---|
| `T`, `duty`, `adiabatic` | At most one. `T` keeps the outlet (a PFR, all of it) at that temperature; `duty` adds that heat; `adiabatic = true` adds none. With none of them the reactor is isothermal at its inlet's T. An isothermal reactor reports its duty. |
| `pressure_drop` | The outlet's P below the inlet's. A PFR's may be `"ergun"` instead (below). |
| `reactions` | The file's reactions it runs, by name. By default every one it can: every one with a rate law for a PFR or a CSTR, every one for an equilibrium reactor. Not for a Gibbs reactor or a conversion reactor. |

A reactor's outlet is one phase: one that would split is refused, a second
phase being M6's.

#### `gibbs_reactor`

Its outlet is the equilibrium over every component the feed's elements
allow (D9), whatever reactions the file has, at its T or where its energy
balance puts it.

| Key | |
|---|---|
| `inert` | Components that pass through, by name. A component without a formula does anyway, but for a petroleum cut or a curve, which has to be named. |

#### `equilibrium_reactor`

Its reactions reach equilibrium, each one's Q its K from the Gibbs energies
(D7), and nothing else reacts. The reactions must be independent.

#### `conversion_reactor`

| Key | |
|---|---|
| `conversions` | Its steps, in order: each a table with a `reaction`, a `key` reactant by name, and its `conversion` of the key as it enters that step. A later step sees what earlier ones left. A step that needs more of a reactant than there is is refused. |

A `conversion` is a number from 0 to 1, a fraction with a unit such as
`"27.4 %"`, or an expression in `T`, the reactor's temperature, with the
file's definitions: a correlation typed as its source prints it, the
temperature read on the scale it gives.

```toml
conversions = [{ reaction = "synthesis", key = "carbon monoxide", conversion = "0.85 - 0.0018*(T in degC)" }]
# or, as a percentage
conversions = [{ reaction = "synthesis", key = "carbon monoxide", conversion = "(85 - 0.18*(T in degC)) [%]" }]
```

The expression is taken at the outlet's T: the given or the inlet's for an
isothermal reactor, and the one the energy balance finds for an adiabatic
one or one at a duty. It must give 0 to 1 there, or the reactor fails,
naming the T. It may use T alone. Typed without a reading, `0.85 -
0.0018*T` is refused, since T is a temperature, with the reading suggested.

A conversion reactor warns, in its report, of each reaction it takes past
equilibrium, Q at its outlet above K at 1 bar from the Gibbs energies,
with Q/K: no reactor could convert that much at that T and P. Only past it
by more than a millionth of the outlet's flow in extent (M7's D18):
complete combustion leaves a reactant at 0, so Q is infinite, but
equilibrium is within a fraction of a ppm of it.

#### `yield_reactor` (format 11)

A reactor whose products have been weighed and whose reactions nobody knows, as a cracker's or a
coker's are.

```toml
[unit.furnace]
type = "yield_reactor"
in = "to the furnace"
out = "cracked gas"
reactant = "ethane"
conversion = "65 %"
yields = { hydrogen = "6.1 %", methane = "5.2 %", ethylene = "81.4 %", propylene = "2.1 %", "1,3-butadiene" = "2.9 %" }
rest = "n-pentane"
T = "850 degC"
```

| Key | |
|---|---|
| `yields` | Each product's, as mass per mass of all that's fed, or of the `reactant`. They must add up to 1. |
| `reactant` | One component, or a distillation curve's cuts together, that the yields are of. The rest of the feed passes through. |
| `conversion` | How much of the reactant is used, by mass. The yields are then of that, and what's left of it leaves as it came. Without one all of it's used, and what's left has a yield like any product. |
| `rest` | One component that takes what the other yields leave of 1, so that one of them can be varied. |
| `heat_of_reaction` | Per mass of what the yields are of, at 298.15 K as ideal gases, below 0 where it gives heat out. Needed where something made or used has no heat of formation, as a petroleum cut hasn't, and the reactor then has a second energy stream, `formation`. |
| `T`, `duty` or `adiabatic`, `pressure_drop` | As the other reactors'. |

It keeps mass, which is all that measured yields can promise. Where an element comes out more or
less than it went in, the unit warns of it with how much. It needs no `reactions`.

#### `cstr`

Its outlet is its contents: each component's flow in less its flow out,
plus V times what its reactions make, is zero, solved by Newton.

| Key | |
|---|---|
| `volume` | The reactor's volume, `"0.2 m^3"`. |
| `catalyst_loading` | kg of catalyst per m³ of reactor, for rates per mass of catalyst. |
| `pressure`, `outlet_flow`, `start` | Format 10, for a run, in which what's in it changes with time. `pressure` is `"held"` by default, whatever that takes leaving by its outlet; `"free"` where a valve or `outlet_flow` sets that. `start` is a flash drum's, with its `P`. |

#### `pfr`

A plug-flow reactor or packed bed: the flows integrated along its volume
(D8), isothermal, adiabatic or with its duty spread evenly over its volume.

| Key | |
|---|---|
| `volume` | The reactor's volume. |
| `length` | Its length, which Ergun's drop needs, and which the profile then gives. |
| `catalyst` | `loading`, kg of catalyst per m³ of reactor, for rates per mass of catalyst; for Ergun's drop, `void_fraction` and `particle_diameter`. The void fraction enters Ergun alone, as in DWSIM. |
| `pressure_drop` | A drop, spread evenly over the volume, or `"ergun"`: Ergun's equation, on the gas's viscosity at low pressure, each component's from its file's correlation mixed by Wilke's rule. |
| `integrator` | `"rodas4"` (the default), stiff, or `"dopri5"`, which refuses a problem it finds stiff. |
| `rtol` | The integrator's relative tolerance, 1e-8 by default. |

The report gives a PFR's profile: its state at its inlet and at every point
the integrator stepped to (report format 2).

### Columns (format 6)

Two unit types separate by stages (M7): `column`, the equilibrium-stage
column, solved rigorously (D3, D5 to D12), and `shortcut_column`, Fenske,
Underwood and Gilliland's design (D4).
[testdata/flowsheets/depropanizer.toml](../testdata/flowsheets/depropanizer.toml)
has both.

#### `column`

```toml
[unit.column]
type = "column"
stages = 20
feeds = { feed = 10 }
feed = "feed"
distillate = "top"
bottoms = "bottom"
condenser = "total"
reboiler = "partial"
pressure = "15 bar"
specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]
```

Stages are numbered from the top: a condenser is stage 1, a reboiler the
last, as in ChemSep and Aspen. Each stage's vapour and liquid are in
equilibrium by the file's model, a cubic or a γ–φ fluid, unless they have an
`efficiency`, and every answer
is checked from scratch before it's given: each stage's balances, its
equilibrium, each spec, and each liquid's stability ([design.md](design.md#columns)).

| Key | |
|---|---|
| `stages` | Required. How many, a condenser and a reboiler among them. |
| `feeds` | Required. Each inlet port and its stage, `{ feed = 10 }`. Each port takes a stream, by a key named like it (`feed = "feed"`) or by `in`, in this table's order. A feed enters its stage whole, at its enthalpy, in any phase; one below its stage's pressure is taken all the same, with a warning. |
| `condenser` | Required. `"total"` (its liquid the distillate and the reflux), `"partial"` (a vapour distillate), `"partial-mixed"` (both) or `"none"`. |
| `reboiler` | Required. `"partial"` or `"none"`. With neither, the column is an absorber or a stripper; with one, a reboiled absorber or a refluxed stripper. |
| `pressure` | Required. The top stage's, the first below a condenser. |
| `pressure_drop`, `bottom_pressure` | At most one: a drop per stage, or the bottom stage's, linear between. By default, no drop. |
| `condenser_pressure` | The condenser's own, if not the top's. |
| `reflux_T`, `subcooling` | At most one, for a total condenser: its reflux and distillate leave at this T, or this far below their bubble point. |
| `efficiency` | Format 11. Every tray's Murphree efficiency, on the vapour, above 0 and at most 1: `"70 %"`. By default 1, an equilibrium stage. The condenser and the reboiler are always that. |
| `efficiencies` | Format 11. That of a run of stages, in place of the column's: `[{ from = 13, to = 23, efficiency = "64 %" }]`. |
| `draws` | Side draws, `[{ port, stage, phase, rate }]`: the outlet port, its stage, `"liquid"` or `"vapour"`, and its rate, a flow (`"3 mol/s"`) or a fraction of the phase leaving the stage (`0.05`). Without a rate, a spec fixes it: one more degree of freedom. Not from a condenser or a reboiler, nor the top stage's vapour or the bottom's liquid. |
| `heaters` | Side heaters and coolers, `[{ name, stage, duty }]`, each a duty into its stage. |
| `specs` | As many equations over the column's names (below) as it has degrees of freedom: one for a condenser, one for a reboiler, one more for a partial-mixed condenser, one for each draw with no rate. An absorber or stripper has none. |
| `estimates` | `{ T_top, T_bottom, distillate, bottoms, reflux_ratio }`, each optional, for the start. |
| `method` | `"auto"` (inside-out, then Naphtali–Sandholm, falling back to Naphtali–Sandholm from the start), `"newton"` or `"inside-out"`, to force one. By default `"auto"`. |

**Its outlet ports** are its products: `distillate` (a total or
partial-mixed condenser's liquid), `vapour` (the top's vapour, from a
partial or partial-mixed condenser or with none), each draw's port, and
`bottoms`. Each is the state of its stage's phase. **Its energy streams**
are `condenser` and `reboiler`, each a duty, and each heater's by its
name: `column.condenser` in an expression.

**A spec** is an equation over the column's own names, with units:

| Name | |
|---|---|
| `reflux_ratio`, `boilup_ratio` | L₀/D, D everything leaving the top; V/B at the reboiler. |
| `condenser.duty`, `reboiler.duty` | W. |
| `distillate.F`, `vapour.F`, `bottoms.F`, `side.F` | A product's flow, a draw's by its port. |
| `distillate.T` | Its T. |
| `distillate.n[propane]`, `distillate.x[propane]` | A component's flow and mole fraction in a product. |
| `feeds.F`, `feeds.n[propane]` | The feeds', together: a recovery is `distillate.n[propane] = 0.99*feeds.n[propane]`. |
| `stage5.T` | A stage's T. |

A component goes by the file's name, its own, or a key; one with a hyphen
is quoted, `bottoms.x['n-butane']`. A distillation curve's name is its cuts together,
`distillate.x[naphtha]`. A spec whose right side is a number
with its unit can be varied by a study or a flowsheet's spec as
`unit.column.specs[0]`.

#### `shortcut_column`

One inlet, `feed`; two outlets, `distillate` (at its bubble point, or its
dew point from a partial condenser) and `bottoms` (at its bubble point),
split as Fenske's distribution has them at the design's stages; and the
condenser's and reboiler's duties.

| Key | |
|---|---|
| `light_key`, `heavy_key` | Required. Components, by name. |
| `recoveries` | Required. The light key's and the heavy key's fractions in the distillate, `[0.98, 0.02]`. |
| `reflux_factor`, `reflux_ratio` | Exactly one: R over R_min, or R. |
| `pressure` | Required. Throughout. |
| `condenser` | Required. `"total"` or `"partial"`. |

### `extractor` (format 11)

Stages in a row, each of two liquids in balance (M16, D14). The feed enters stage 1 and
the solvent the last, and they go past each other: what's left of the feed, the raffinate,
leaves the last stage, and the solvent with what it has taken, the extract, leaves stage 1.

```toml
[unit.washer]
type = "extractor"
feed = "hydrocarbons"
solvent = "wet DMF"
raffinate = "washed"
extract = "rich DMF"
stages = 5
T = "20 degC"
```

| Key | |
|---|---|
| `feed`, `solvent` | Its two inlets. |
| `raffinate`, `extract` | Its two outlets. |
| `stages` | Required. How many. |
| `T`, `adiabatic` | Exactly one. `T` holds every stage at that temperature, by whatever heat it takes, which is its energy stream `duty`; `adiabatic = true` adds none. |
| `P` | Its pressure, at most the lower inlet's. By default, the lower inlet's. |

The model has to make two liquids of them: a γ–φ fluid's NRTL, UNIQUAC or UNIFAC does,
and so do CPA and a cubic with an EoS/Gᴱ rule. Which is the extract isn't the denser's to
say, but the solvent's: it's the liquid that has more of the solvent in it.

**It's refused** where a stage's two liquids would mix into one, by that stage's number, with
whether more solvent would part them or less; and where a stage would boil or come to three
liquids. That can happen though the feed and the solvent make two liquids together, for the first
stage gathers what's taken out. Then it says how much solvent keeps them apart. Every answer is checked from scratch before
it's given, each stage's balances, its equilibrium and its liquids' stability
([design.md](design.md#the-extractor)). A run through time doesn't take one, since its stages
hold liquid.

### `python` (format 7)

A unit whose work is a Python class's (M10b's D8): a subclass of
`reflux.Unit`, registered with the flowsheet by the Python package that
loads the file (`docs/python.md`). Its `calculate` is given each inlet and
the unit's parameters, and gives back each outlet's molar flows and two
values of its state, T and P or P and H, with a duty and any warnings if it
has them. reflux flashes each outlet, on an inlet's composition where the
outlet's flows are that inlet's bit for bit, else on its flows normalised;
a duty it leaves out is the one the energy balance closes on; and the
solver checks the unit's balances as any unit's, on its elements if it
reacts. The command line refuses the file: it has no Python to run.

| Key | |
|---|---|
| `class` | Required. The registered class's name. |
| `in`, `out` | Required. An inlet or a list, and an outlet or a list: ports `in` and `out` for one, `in1`, `in2`, … for more. |
| `reacts` | `true` if it changes the components, so that it's checked on their elements (as a reactor is, M9). By default `false`, each component's balance closing. |
| `parameters` | A table of numbers given to `calculate`, each a number or a quantity with its unit, of any dimension, in SI there: `parameters = { k = "0.2 s^-1", order = 1 }`. Each can be varied: `unit.NAME.parameters.k`. |

A failure of its class, an exception's traceback or an outlet it can't
use (a flow below 0 or not finite, a state not finite), is the unit's,
`unit_failed`, with the reason it gave.

## Reactions (format 2)

A file with reactions is format 2: `[definitions]`, `[site.NAME]` and
`[reaction.NAME]`, beside `[components]`. `reflux kinetics check` and
`reflux kinetics explain` read them (M9 step 6), and so does `reflux solve`,
for its reactors. A file of reactions alone has `format`,
`[components]` and its reactions, and a whole flowsheet's other sections
are left to `reflux solve`.
[testdata/kinetics/](../testdata/kinetics/xu_froment.toml) has three whole
files: Xu and Froment's reforming kinetics, Vanden Bussche and Froment's
methanol kinetics, and a DWSIM case's rates as DWSIM has them typed.

```toml
format = 2

[components]
names = ["methane", "water", "hydrogen", "carbon monoxide", "carbon dioxide"]

[site.Ni]
symbol = "DEN"
terms = [
  { name = "K_CO", K = { A = "8.23e-5 bar^-1", dH = "-70.65 kJ/mol" }, a = { CO = 1 } },
  { name = "K_H2O", K = { A = "1.77e5", dH = "88.68 kJ/mol" }, a = { H2O = 1, H2 = -1 } },
]

[reaction.reforming]
equation = "CH4 + H2O = CO + 3 H2"
law = "lhhw"
k = { A = "4.225e15 kmol*bar^0.5/(kg*h)", Ea = "240.1 kJ/mol" }
orders = { CH4 = 1, H2O = 1, H2 = -2.5 }
K = "gibbs"
driving = "difference"
site = "Ni"
site_power = 2
```

Every number has its unit, and every expression is reflux's expression
language ([design.md](design.md#expressions)): parsed, its names bound and
its units checked, never evaluated as text.

### Constants

A constant is an expression, as a string, or a table:

| Table | Constant |
|---|---|
| `{ A, Ea }` | a rate constant, A·exp(−Eₐ/RT) |
| `{ k_ref, Ea, T_ref }` | the same, centred: k_ref·exp(−Eₐ/R·(1/T − 1/T_ref)) |
| `{ A, dH }` | an adsorption constant, A·exp(−ΔH/RT) |
| `{ K_ref, dH, T_ref }` | the same, centred |

### `[definitions]`

Named expressions, `name = "text"`, which rates and constants may use. They
may use one another, in any order, but not themselves.

### `[site.NAME]`

A catalyst's site: its adsorption term, θ = 1 + Σ K·Π aᵢ^eᵢ, which every
reaction on it shares.

| Key | |
|---|---|
| `terms` | Required. A list of terms, each `{ name, K, a }`: `K` a constant, `a` a table of species and their exponents, and `name` what the constant is called (K_ and the first species' name if not given). |
| `symbol` | What θ is called in a rate: `theta_` and the site's name if not given. |

### `[reaction.NAME]`

| Key | |
|---|---|
| `equation` | Required. `CH4 + H2O = CO + 3 H2`: species by name, formula or CAS number, a coefficient whole, decimal or a fraction, written with `=` (an arrow is refused: whether a reaction runs both ways is its rate law's to say). It must balance every element, and the charge; one that doesn't is refused with each imbalance, and the balanced equation where its species allow just one. |
| `law` | `"power_law"`, `"lhhw"`, `"eley_rideal"` or `"expression"`. A reaction without one has no rate, and none of the keys below. |
| `k` | The rate constant: a constant, as above. |
| `k_name` | What it's called: k and the reaction's number if not given. |
| `orders` | Each species' order, a table: `{ CH4 = 1, H2 = -2.5 }`. Not for `eley_rideal`. |
| `K` | Required with a law but `expression`: `"gibbs"`, K at 1 bar from the Gibbs energies of the component data (each species' ideal-gas H and S along Cp); `"none"`, an irreversible rate; or the paper's correlation, in the rate's activities (bar² for steam reforming on partial pressures in bar). |
| `K_name` | What a correlation is called: K and the reaction's number if not given. |
| `basis` | `"partial_pressure"` by default, `"fugacity"`, `"concentration"` or `"mole_fraction"`. |
| `per` | `"catalyst_mass"` by default, or `"volume"`: the rate must be in mol/(kg·s) or mol/(m³·s), in whatever units it's written. |
| `driving` | `"approach"` by default, k·Π aᵢ^αᵢ·(1 − Q/K), or `"difference"`, k·(Π aᵢ^αᵢ − Π aᵢ^(αᵢ+νᵢ)/K): the same function, each written as its paper prints it. |
| `site`, `site_power` | `lhhw` and `eley_rideal`: the site, and its term's power, 1 by default. |
| `terms`, `symbol` | `lhhw`: the reaction's own adsorption term in place of its site's, as the site's `terms`, and what it's called. A site's term belongs to every reaction on it, so `check` notes one. |
| `adsorbed`, `gas` | `eley_rideal`: the adsorbed species, which has a term of its own on the site, K·a¹, and the one that comes from the gas. |
| `rate` | `expression`: the rate, in T, P, each species' `p[...]`, `f[...]`, `c[...]` and `y[...]`, each reaction's `Keq[...]` (K at 1 bar from the Gibbs energies), the definitions and the built-in constants. |

### `reflux kinetics check` and `explain`

```
reflux kinetics check FILE [T P NAME=y ...] [--json OUT]
reflux kinetics explain FILE [T P NAME=y ...] [--json OUT]
```

`check` reads the file, which refuses what's wrong (an equation that
doesn't balance, a rate in the wrong units, a name that isn't there), and
prints what else it finds, each a note or a warning: reactions that combine
others, a reaction whose ΔG°f disagree with its ΔH°f and S°, a fitted K's
distance from the Gibbs energies', a negative activation energy, an
adsorption enthalpy above zero, a constant at or below zero, a reaction's
own adsorption term, and a number typed where a built-in constant was
meant, 8.314 J/(mol·K) for R. Given a state, a fitted K is judged at its T,
each typed constant says how far it moves the rates there, and each
reversible rate is held to the equilibrium the reactions reach from it, in
the ideal gas: where along its reaction it's zero, which is at equilibrium
for a rate consistent with the Gibbs energies, and whether it runs towards
equilibrium at the state. `explain`
prints each rate as reflux read it, and its factor table at the state:
every constant, each term of its site's, Q, K and Q/K, with their values,
and the rate. A state is a temperature and a pressure with their units,
then each species' mole fraction, summing to 1:

```
reflux kinetics explain plant.toml "900 K" "15 bar" CH4=0.2 H2O=0.45 H2=0.2 CO=0.1 CO2=0.05
```

## Specs (format 3)

A spec varies a number the file gives until an equation over the
flowsheet holds (M8's D5): DWSIM's Adjust, met with the flowsheet's loops
rather than around them.

```toml
format = 3

[spec.vapour]
vary = "unit.cooler.outlet_T"
between = ["200 K", "260 K"]
until = "gas.F = 60 mol/s"
```

| Key | |
|---|---|
| `vary` | Required. A key the file gives a feed, a unit or a closed loop, as below. A cut's or a curve's is for studies, optimisations and reconciliations. |
| `between` | Required. The least and the most it may take, each in a unit of its own (or a plain number for a fraction). The file's value must be between them: the spec starts from it. |
| `until` | Required. An equation, two expressions with `=` between them, of one dimension, over the flowsheet's variables, below. |

`reflux solve` meets every spec, and the report gives each one's value, its
equation's two sides, and how far apart they are
([report-format.md](report-format.md)). A target its bounds can't reach is
refused with what they do reach, in the units the file gives them in:

```
reflux: plant.toml:65: spec.vapour: its target is out of reach: with unit.cooler.outlet_T from 200 K to 260 K, gas.F goes from 41.9919 mol/s to 76.6534 mol/s, never 200 mol/s (at 10 values)
```

**A key to vary** names a feed's, unit's or closed loop's table and a number in it, as the
file writes them: `feed.syngas.T`, `unit.reactor.volume`,
`feed.syngas.molar_flows.methane`, `unit.split.fractions[0]`,
`unit.tube.catalyst.loading`. It must be a number the file gives and its
maker reads as one: `unit.cooler.duty` is refused where the cooler gives
`outlet_T`, and so are `type`, `in`, and a conversion that's an expression
in T. Each new value is checked as the file's own would be: a split whose
fractions don't sum to 1 is refused, so two fractions are varied together.

**The flowsheet's variables,** in a spec's equation and later a study's
outputs, a name with one dot:

| Name | |
|---|---|
| `gas.T`, `gas.P` | a stream's temperature and pressure |
| `gas.F` | its molar flow |
| `gas.n[methane]` | a component's molar flow, or a distillation curve's, all its cuts' |
| `gas.y[CH4]` | a component's mole fraction, or a curve's, of the whole stream |
| `gas.h` | its molar enthalpy |
| `gas.vf` | its vapour fraction |
| `cooler.duty`, `pump.work` | a unit's duty or work: an adiabatic reactor has none |

A stream whose name isn't one word is quoted: `'let down'.T`. A component
goes by the file's name, its formula, its CAS number or its aliases, quoted
where it isn't a word, `gas.n['n-butane']`. Every number has its unit, as in
any expression ([design.md](design.md#expressions)), so `gas.T = 300` is
refused, and `gas.T = 300 K` reads.

## Studies (format 3)

A study solves the flowsheet at each value of one input, or each pair of
two, and reports expressions over the flowsheet at each point (M8's D16).
`reflux study plant.toml [NAME]` runs it ([report-format.md](report-format.md)).

```toml
[study.temperature]
vary = [{ key = "feed.syngas.T", from = "200 degC", to = "320 degC", points = 13 }]
report = { CO_conversion = "(syngas.n[CO] - product.n[CO]) / syngas.n[CO]", T_out = "(product.T in degC)" }
```

| Key | |
|---|---|
| `vary` | Required. A list of one input or two, each `{ key, from, to, points }`, evenly spaced from `from` to `to`, or `{ key, values }`, a list. A key is as a spec's (above), and a key a spec varies can't be. Each value is read as the key's maker reads it, in a unit of its own. |
| `report` | Required. Named expressions over the flowsheet's variables, as a spec's `until`'s sides. |
| `chunk` | How many points run from one cold start, 8 by default: each chunk's first point is solved cold, and the rest from their neighbours. |
| `sensitivities` | `{ outputs = [...], inputs = [...] }`: at each point, the derivative of each of these outputs, by name, with respect to each of these keys. It's exact, with nothing solved again, wherever every unit it passes has exact derivatives; a unit that hasn't, one written in Python say, is differenced alone, and the report says so with an error's estimate ([design.md](design.md#sensitivities)). A key a spec varies can't be one. |

Two inputs make a grid: the first's values outer, the second's inner. An
expression that has no value at a point, such as a product's conversion
when the feed has none, is reported with its reason, and so is a point
that fails; the study goes on. [testdata/flowsheets/methanol_study.toml](../testdata/flowsheets/methanol_study.toml)
is Tutorial 2's.

## Optimisations (format 3)

An optimisation finds the inputs, within their bounds, that minimise or
maximise an expression over the flowsheet, subject to equations and
inequalities over it (M8's D13). Every evaluation is a converged solve,
specs and all; the optimum is returned only once its first-order
conditions hold ([design.md](design.md#optimising-a-flowsheet)).
`reflux optimize plant.toml [NAME]` runs it
([report-format.md](report-format.md)).

```toml
[optimize.best]
vary = [
    { key = "unit.tube.volume", between = ["0.1 m^3", "2 m^3"] },
    { key = "feed.f.T", between = ["380 K", "420 K"], start = "400 K" },
]
maximize = "product.n[isopentane]"
subject_to = ["product.n[neopentane] <= 0.2 mol/s"]
```

| Key | |
|---|---|
| `vary` | Required. A list of inputs, each `{ key, between }`, its least and most values, and optionally `start`, else the file's value, which must be within them. A key is as a spec's (above), and a key a spec varies can't be. |
| `minimize` or `maximize` | Required, one of the two. An expression over the flowsheet's variables, as a spec's `until`'s sides. |
| `subject_to` | A list of equations and inequalities over the flowsheet's variables, each with `=`, `<=` or `>=` (`≤` and `≥` too) between two sides of one dimension. |

An optimisation that finds no optimum, because no point meets its
constraints or its iterations run out, says why, and its report gives each
iterate. [testdata/flowsheets/series.toml](../testdata/flowsheets/series.toml)
has series reactions in a PFR, whose optimum sits on a bound and a
constraint at once.

## Reconciliations (format 10)

A plant's instruments never agree exactly with each other or with a flowsheet's
balances. A reconciliation (M13's D13) moves chosen inputs so that the flowsheet
comes nearest what they read, each weighed by its own error, and then says what
each should have read, how well the inputs are known, and whether any instrument
is further out than chance explains
([design.md](design.md#reconciling-a-flowsheet)). `reflux reconcile plant.toml
[NAME]` runs it ([report-format.md](report-format.md#the-reconciliation-report)).

```toml
[reconcile.monday]
readings = [
    { of = "feed.F", value = "102 mol/s", error = "1.5 mol/s" },
    { of = "gas.F", value = "67.7 mol/s", error = "2 %" },
    { of = "cold.T", value = "-41.6 degC", error = "0.5 degC" },
    { of = "recycle.F", value = "40.1 mol/s", error = "0.6 mol/s", use = false },
]
vary = [
    { key = "feed.feed.flow" },
    { key = "unit.cooler.outlet_T", least = "200 K", most = "260 K" },
]
```

| Key | |
|---|---|
| `readings` | Required. A list, one for each instrument, as below. There must be at least as many in use as inputs that vary, and more for anything to check them. |
| `vary` | Required. The inputs that may move, each `{ key }` as a spec's (above), and optionally `least` and `most`, limits it stays within. Each starts from the file's value, which must be within them. A key a spec varies can't be here: the spec is met at every point. |

| A reading's key | |
|---|---|
| `of` | What the instrument measures: an expression over the flowsheet's variables, `"gas.F"` or `"product.y[CH4]"`. Two instruments may read the same thing. |
| `value` | What it read, with its unit; a plain number for a pure number, such as a mole fraction. |
| `error` | How far off the instrument usually is, one standard deviation: with a unit, as a difference (`"0.5 degC"` is half a kelvin), or as a percentage of the reading, `"2 %"`. A pure number's error is a plain number, since 2 % of a fraction could be of it or of the whole. |
| `use` | `false` leaves the reading out: it has no say in the answer, and the report still says what it should have read. `true` by default. |

An input that no reading depends on, or two that the readings can't tell apart,
is refused when it runs, by name, with what to do about it.

## Runs through time (format 10)

A run takes the flowsheet through time: what its vessels hold changes, its controllers
move what they may, and what the run changes, changes when it says (M13's D17 to D22,
[design.md](design.md#runs-through-time)). `reflux dynamic plant.toml [NAME]` runs it
([report-format.md](report-format.md#the-dynamic-report)).

What holds something is a flash drum with a `volume`, a tank, and a `cstr` from format
10, whose contents fill its volume. Every other unit is settled at each moment, as in a
steady solve. That goes for a `pipe` too, so what it holds isn't counted, and a run with one takes
longer, since the pipe is worked out from end to end each time. A column can't be in a run: its
trays hold minutes of liquid.

**What sets each flow.** A steady solve finds the flows out of a vessel from its
balance. In a run something has to set each one, once: a feed's own flow, a valve with an
`opening`, a flow the vessel is given (`vapour_flow`, `liquid_flow`, `outlet_flow`), or
the vessel itself, where it's held at its pressure. A run refuses a flow that nothing
sets, or that two things would, and says which. A flow never reverses.

```toml
[controller.pressure]
reads = "drum.P"
set_point = "10 bar"
moves = "unit.gas_valve.opening"
action = "direct"
range = ["0 bar", "20 bar"]
gain = 4
integral_time = "60 s"

[dynamic.step]
lasts = "30 min"
every = "1 min"
changes = [
    { at = "5 min", set = "controller.pressure.set_point", to = "12 bar" },
    { at = "15 min", set = "feed.feed.flow", to = "12 mol/s", over = "2 min" },
]
record = { gas = "gas.F" }
```

### `[controller.NAME]`

A PID controller in the ISA standard's form. It starts from the file's value of what it
moves, whatever the error is then, so a run that begins steady begins without a jump.

| Key | |
|---|---|
| `reads` | Required. What it measures: an expression, `"drum.P"`, `"drum.level"`, `"product.y[CH4]"`. |
| `set_point` | Required. Where it should be, with its unit. |
| `moves` | Required. The input it moves, a key as a spec's `vary`. |
| `action` | Required. `"direct"`: what it moves rises as the reading does. `"reverse"`: it falls. |
| `between` | The least and the most of what it moves, `["0 kW", "50 kW"]`. 0 to 1 by default for a pure number, and required for anything else. |
| `range` | The least and the most its instrument reads, in the same way. A gain is of the reading over its range. |
| `gain` | Required, above 0: how far what it moves goes, over `between`, for an error, over `range`. |
| `integral_time`, `derivative_time` | None by default. The integral stops at an end of `between` rather than winding up, and the derivative is the reading's, not the set point's. |
| `lag` | How slowly it hears a reading that isn't of what a vessel holds: 1 s by default. |

### `[dynamic.NAME]`

| Key | |
|---|---|
| `lasts` | Required. How long, `"30 min"`. |
| `every` | How often it keeps its answer: a hundredth of `lasts` by default. It has no say in the steps the integrator takes. |
| `from` | `"steady"` by default, the flowsheet's own answer, its specs met. Or `"start"`, each vessel's own `start`. |
| `changes` | What changes when, as below. |
| `record` | Expressions to keep, by name, as a study's `report`. |
| `tol` | The error each step may make, relative: 1e-6 by default, from 1e-10 to 1e-2. |

| A change's key | |
|---|---|
| `at` | When it starts, from the run's start. |
| `set` | An input, `"feed.feed.flow"`, or a controller's set point, `"controller.pressure.set_point"`. Not what a controller or a spec moves, nor what a vessel is: its volume, its shape or its start. A feed's composition is changed by its `molar_flows`, since fractions that change one at a time don't sum to 1. |
| `to` | Its new value. |
| `over` | How long it takes, in a straight line. At once by default, which a T or P a vessel is held at can't do. |

An expression in a controller or a record may name what a vessel is, `drum.T`,
`drum.P`, `drum.level` and `drum.amount` (mol), beside the variables a spec's may
([Specs](#specs-format-3)).

## Fits (format 3)

A fit finds a file's constants that best match measured data, with each
constant's standard error and 95% interval (M8's D14, D15). It's in a file
of format 3 or later with the reactions whose constants it fits, the `[model]`
whose kᵢⱼ it fits, or both, or, from format 4, with the activity model
whose pairs it fits (M6's D16); a flowsheet file's fits read too.
`reflux fit file.toml [NAME]` runs it ([report-format.md](report-format.md)).

```toml
[fit.rates]
data = "ethylene.csv"
parameters = ["k1.A", "k1.Ea", "K_E.A", "K_E.dH", "K_H"]
weights = { "r[hydrogenation]" = "5 %" }

[fit.kij]
data = "ethane_propane.csv"
parameters = ["kij[ethane, propane]"]
weights = { P = "0.5 %", "y[ethane]" = "0.003" }
```

| Key | |
|---|---|
| `data` | Required. A CSV file, beside this one unless its path is absolute (below). |
| `parameters` | Required. What the fit varies, all of one kind. A reaction's named constant (`k1`, the rate constant of the first reaction, or the law's own `k_name`; a site term's constant by its `name`; a fitted K, `K1` or its own name) by its part: `NAME.A` and `NAME.Ea` of an Arrhenius constant, `NAME.A` and `NAME.dH` of a van 't Hoff one, `NAME` of a number with its unit. Or a pair's kᵢⱼ, `kij[a, b]`, which needs a `[model]` with an equation. Or an activity model's pair: `A[a, b]`, a's energy with b in J/mol, NRTL's τ_ab = A/RT or UNIQUAC's τ_ab = exp(−A/RT), and `alpha[a, b]`, NRTL's α, which need a `[model]` with `liquid = "NRTL"` or `"UNIQUAC"`. |
| `start` | Where to start a parameter, by name, a number with its unit; the file's value if not given. A pair's energy starts at the model's τ at 298.15 K, as A = τRT (NRTL) or −RT ln τ (UNIQUAC): a bank's A₁₂ in cal/mol over DECHEMA's R is that at any T. |
| `weights` | Each measured column's error: `"5 %"` of each measurement, or a number with the column's unit. A rate fit's columns are unweighted (an error of 1 in SI) where none is given; a kᵢⱼ fit needs P's and each y's, since they're of different kinds. |

**Rate data** have a row for each state: `T [K]` and `P [bar]` (any unit of
each), `y[species]`, each species' mole fraction (0 if its column is left
out), and `r[reaction] [mol/(kg*s)]`, each measured rate in its rate's
dimension, empty where it wasn't measured. Each row's rates are on the ideal
gas, p = yP, as from a differential reactor. An Arrhenius or van 't Hoff
constant whose A and energy are both fitted is fitted centred on the data's
mean T, and reported back in the file's own form.

**VLE data** have a row for each bubble point: `T`, `P`, `x[component]`
for every component of the liquid but one, which makes up the rest, and
`y[component]` for each measured vapour fraction. A fit of an activity
model's pairs is written back as the pairs' `[[model.pairs]]` tables, each
fitted energy as `"A J/mol / (R*T)"` (UNIQUAC's in an `exp`), the pair's
other parameters as they were. Data are worth giving the point test for
Gibbs–Duhem consistency first (`fit.point_test`, M6 step 10).

A fit that can't be made says why: data it can't read, a parameter the data
don't determine (an Arrhenius constant's A and Eₐ from data at one T), or a
solver that couldn't meet its test. [testdata/m8_fit/](../testdata/m8_fit/)
has one of each kind.

## `[diagram]` (format 9)

The layout of the application's diagram (M14's D6), at the file's end, which
the solver reads past. Places are cells of the diagram's grid, whole numbers
within 100,000 of 0, so they have no unit. A file without it is laid out by
the application, and the table is written only when the user moves
something.

```toml
[diagram.unit.cooler]
at = [24, 10]
flip = "horizontal"

[diagram.stream.cold]
bends = [[30, 10], [30, 14]]

[diagram.stream.feed]
at = [2, 10]
```

| Key | |
|---|---|
| `[diagram.unit.NAME]` `at` | Required: the block's top left cell, `[x, y]`. |
| `[diagram.unit.NAME]` `flip` | How the block is mirrored: `"horizontal"`, left to right, its inlets on the right; `"vertical"`, top to bottom; `"both"`, turned half round. Its name is never mirrored. None by default. |
| `[diagram.stream.NAME]` `bends` | The line's bends, in order from where it leaves to where it arrives: `[[x, y], …]`. With none, the application routes it. |
| `[diagram.stream.NAME]` `at` | A feed's start, or a product's end: the one end that isn't a unit's port. |

A name that isn't a unit or stream of the flowsheet is refused with what
it may have meant, and so is `at` on a stream that runs between two units.

## What it refuses that TOML allows

- **Nesting past 32 levels.** No flowsheet comes near it.
- **An escaped quote in a quoted table name,** such as `[unit."a\"b"]`: V's reader
  refuses that.

## Writing

`Loaded.write()` gives the file back in a fixed order, with its numbers and units
as they were written, and loading that gives the same flowsheet. Comments are
lost, because the reader doesn't tie them to anything.
