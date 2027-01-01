<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo/svg/reflux-horizontal-on-dark.svg" />
    <img src="brand/logo/svg/reflux-horizontal-on-light.svg" alt="reflux" height="120" />
  </picture>
</p>

<p align="center">An open-source simulator for chemical processes.</p>

<p align="center">
  <a href="https://rickykimani.github.io/reflux/">Website</a> ·
  <a href="#install">Install</a> ·
  <a href="#a-first-flowsheet">A first flowsheet</a> ·
  <a href="#documentation">Documentation</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

reflux solves flowsheets: columns, reactors, flash drums, exchangers,
compressors and the recycles that tie them together. You can work on one in the
application, as a diagram or as text, write the file in any editor, or build it
in Python. It's the same file and the same solver each way, so you can start in
one and carry on in another.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="ui/e2e/screens/diagram_dark.png" />
  <img src="ui/e2e/screens/diagram.png" alt="The reflux application: a flowsheet's diagram with the form of its flash drum open, the units listed on the left, the drum's results on the right and the stream table below" />
</picture>

## What's in it

| Area | Included |
|---|---|
| **Thermodynamics** | Peng–Robinson, SRK, Lee–Kesler–Plöcker, CPA, PC-SAFT and PSRK; Wilson, NRTL, UNIQUAC and UNIFAC, with Henry's law; Huron–Vidal, MHV1, MHV2 and Wong–Sandler mixing rules; IAPWS-95 and IF97 for water and steam |
| **Compounds** | Over 640, from ChemSep's database, with binary parameters and where each one came from |
| **Phases** | Flashes with up to two liquids and a vapour, phase envelopes, critical points, binary diagrams and azeotropes |
| **Units** | Rigorous and shortcut columns, absorbers and strippers; Gibbs, equilibrium, conversion, stirred-tank and plug-flow reactors; exchangers, drums, decanters, pumps, compressors, expanders and valves; and units you write in Python |
| **Kinetics** | Power-law and LHHW rates, or your own expression, with its units checked and its equation balanced |
| **Analysis** | Specifications, sensitivity studies, constrained optimisation, fitting of rate constants and binary parameters to data, and reconciling a plant's readings |
| **Through time** | Vessels that fill and empty, valves, and controllers that hold a level or a pressure |

## Install

**The application** is on the
[releases page](https://github.com/RickyKimani/reflux/releases):

| System | File |
|---|---|
| Windows 10 and 11 | the `.exe` installer |
| Ubuntu 24.04 or later, Debian 13 | the `.deb` |
| Ubuntu 26.04, or another system as new | the AppImage |

The files aren't signed, so Windows will ask before it runs the installer, and
may block it. [docs/ui.md](docs/ui.md) is the guide to the application.

**The command line** is on the same page, as a `.zip` for Windows and a `.tar.gz`
for Linux. Unpack it, keep the folder together, and run `reflux` in it.

**The Python package** needs Python 3.11 or later, and you import it as `reflux`:

```bash
pip install reflux-sim
```

**From source,** you need gcc (on Windows, MSYS2's UCRT64 one) and
[V](https://vlang.io) at the commit in [.v-version](.v-version):

```bash
git clone https://github.com/RickyKimani/reflux
cd reflux
v -prod -cc gcc -o reflux .
```

It reads its compound data from that folder, so keep the folder where you
built it.

<details>
<summary>How to get V at that commit</summary>

V's downloads don't include that commit, and V's usual build doesn't work for
it any more, because it fetches C sources made for a newer V. These steps fetch
the matching ones, as reflux's CI does. Run them from the `reflux` folder, in
Git Bash on Windows:

```bash
commit=$(tr -d '[:space:]' < .v-version)
git clone --filter=blob:none https://github.com/vlang/v ../v
git -C ../v checkout --detach "$commit"
git clone --filter=blob:none https://github.com/vlang/vc ../v/vc
git -C ../v/vc checkout --detach "$(git -C ../v/vc log --format=%H -n 1 --fixed-strings --grep="[v:master] $commit")"
```

Then build it in the new `v` folder. On Linux:

```bash
make fresh_tcc
make local=1
```

On Windows, in PowerShell:

```powershell
.\makev.bat latest_tcc
.\makev.bat -tcc --local
```

Add that folder to your `PATH`. `v version` should then end with the first
seven characters in `.v-version`.

</details>

**The Python package, from source,** is built from the same folder:

```bash
v run tools/python.vsh build
pip install -e python
```

## A first flowsheet

This is a depropanizer: 20 stages, a feed of light hydrocarbons on stage 10,
and a study of its reflux ratio. Save it as `depropanizer.toml`.

```toml
format = 6

[components]
names = ["ethane", "propane", "n-butane", "n-pentane"]

[model]
equation = "PR"

[feed.feed]
T = "320 K"
P = "15 bar"
flow = "100 mol/s"
mole_fractions = { ethane = 0.1, propane = 0.3, n-butane = 0.5, n-pentane = 0.1 }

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

[study.reflux]
vary = [{ key = "unit.column.specs[0]", from = 1.5, to = 4, points = 6 }]
report = { propane = "top.y[propane]", reboiler = "(column.reboiler in kW)" }
```

Solve it:

```bash
./reflux solve depropanizer.toml
```

```text
depropanizer.toml: solved, with no loops, so each unit once.
  The whole closes its balances to 4.0e-16 of the flow and 6.3e-14 of F·RT,
  and the worst unit to 4.0e-16 and 6.3e-14.

Stream                 feed         top      bottom
From                      -      column      column
To                   column           -           -
T (K)                320.00      295.41      376.87
P (bar)              15.000      15.000      15.000
Vapour fraction           0           0           0
Flow (mol/s)         100.00      40.000      60.000
Flow (kg/s)          5.2512      1.6304      3.6208
H (kJ/mol)          -133.59     -114.76     -138.17
S (J/mol/K)          237.12      195.25      278.84
Mole fractions
  ethane            0.10000     0.25000  7.6219e-07
  propane           0.30000     0.73786   0.0080958
  n-butane          0.50000    0.012141     0.82524
  n-pentane         0.10000  3.7305e-06     0.16666

Unit    Type    Condenser (kW)  Reboiler (kW)
column  column         -1967.5         2445.7
```

Then run the study. Its table shows what more propane in the distillate costs
in reboiler duty (kW):

```bash
./reflux study depropanizer.toml
```

```text
unit.column.specs[0]     propane    reboiler
              1.5000     0.70037      1901.9
              2.0000     0.72775      2171.9
              2.5000     0.73786      2445.7
              3.0000     0.74214      2721.8
              3.5000     0.74432      2998.9
              4.0000     0.74558      3276.4
```

`./reflux help` lists every command, and `./reflux help study` explains one,
with its options and examples.

The same file opens in the application, and in Python:

```python
import reflux

column = reflux.read("depropanizer.toml")
swept = column.sweep({"unit.column.specs[0]": [1.5, 2.0, 2.5, 3.0]},
                     {"propane": "top.y[propane]", "reboiler": "column.reboiler"})
print(swept["propane"].round(4))
print((swept["reboiler"] / 1e3).round(1))
```

```text
[0.7004 0.7277 0.7379 0.7421]
[1901.9 2171.9 2445.7 2721.8]
```

There are more flowsheets to try in
[testdata/flowsheets](testdata/flowsheets), among them a steam cycle, a
methane reformer, a methanol column and a decanter.

## How the numbers are checked

- **reflux checks an answer before giving it to you.** Each unit has to close
  its balances, and each split has to have equal fugacities and stable phases.
  If a flowsheet doesn't pass, reflux gives you the reason and no stream table.
- **The models are tested against other sources:** published tables, measured
  data from NIST's ThermoML archive, and established programs such as ChemSep,
  CoolProp, DWSIM, FeOS and `thermo`. Where reflux differs from one of them,
  the tests record by how much.
- **What it can't solve is written down.** There are reports on
  [10,000 random flashes](docs/flash-robustness.md) and
  [1,200 random columns](docs/column-robustness.md), failures included.

## What it doesn't do yet

- Electrolytes, and pseudo-components for petroleum fractions.
- CAPE-OPEN and FMI.
- An application for macOS.

reflux is also still before 1.0, so its command line and APIs may change
between minor versions. Flowsheet files carry a format number, and newer
versions keep reading the older formats. The [roadmap](docs/roadmap.md) has
what's planned.

## Documentation

| To | Read |
|---|---|
| learn the application, unit by unit | [the user guide](docs/user-guide/reflux-user-guide.pdf) |
| use the application | [docs/ui.md](docs/ui.md) |
| write a flowsheet file | [docs/flowsheet-format.md](docs/flowsheet-format.md) |
| read the results it writes | [docs/report-format.md](docs/report-format.md) |
| use reflux from Python | [docs/python.md](docs/python.md) |
| connect an editor or another program | [docs/service.md](docs/service.md) |
| see the equations behind it | [docs/design.md](docs/design.md) |
| see how long things take | [docs/benchmarks.md](docs/benchmarks.md) |
| find your way round the source | [docs/layout.md](docs/layout.md) |
| learn V, coming from Go | [docs/v-for-go.md](docs/v-for-go.md) |

## Contributing

Bug reports are welcome, and so are cases where reflux disagrees with data or
a program you trust. Please attach the flowsheet file to the
[issue](https://github.com/RickyKimani/reflux/issues).

**Where to start.** [docs/deferred.md](docs/deferred.md) lists the known bugs
and the work that's been put off, and [docs/roadmap.md](docs/roadmap.md) has
the bigger plans. [docs/layout.md](docs/layout.md) says what each folder and
file is for.

**Changing the solver.** It's written in V, so set that up as in
[Install](#install). While you work, run the tests your change can reach:

```bash
v run tools/affected.vsh
```

`v run tools/check.vsh` runs everything: the formatting, all the tests and a
build. It can take over an hour.

**Changing the application.** It's in `ui/`, written in TypeScript and Svelte,
and also needs Node 24, pnpm 10 and Rust. [docs/ui.md](docs/ui.md) has how to
build it. From `ui/`, these check it:

```bash
pnpm install
pnpm check
pnpm lint
pnpm format:check
pnpm test
```

**Sending a change.** Open a pull request into `main`. CI runs the checks on
Windows and Linux.

## Licence

reflux is under the [MIT licence](LICENSE). The data it comes with keeps its
own:

- The compounds are from ChemSep, copyright Harry Kooijman and Ross Taylor,
  under the Artistic License 2.0
  ([notice](data/vendor/chemsep/NOTICE.md)).
- The parameters for PC-SAFT, CPA, LKP and PSRK come from published papers, and
  in part from FeOS, `thermo` and Clapeyron.jl
  ([notice](data/parameters/NOTICE.md)).

Thank you to the authors of those projects, and to everyone behind the
programs and data that reflux is tested against.
