# reflux from Python

reflux's thermodynamics, flashes and flowsheets can be called from Python,
with NumPy arrays in and out. One call evaluates or flashes a whole array of
states, and every point gets its own status, so one point that fails doesn't
cost you the rest. The package is `ctypes` over reflux's C API,
`capi/reflux.h`, which any other language can load too.

It covers the component database and fluids built from it (equations of
state, activity models and water), a phase's properties, vapour pressures,
the stability test, and every flash reflux has: PT, PH, PS, TV, UV and the
vapour-fraction flashes, with bubble and dew points. And flowsheets (M10b):
read from a file or built in Python, solved, their inputs changed and solved
again warm, their studies, optimisations and fits, with units written in
Python solved inside them. Units are SI throughout: K, Pa, mol, J, m³.

Every example on this page runs in CI, in order, as one session
([python/tests/test_docs.py](../python/tests/test_docs.py)), and the block
under each one is exactly what it prints.

## Installing

```bash
pip install reflux-sim
```

The package is `reflux-sim`, since `reflux` on PyPI is another project, and what you
import is `reflux`. That's all: the library and the data for its compounds are inside the package. It
needs Python 3.11 or later, and 64-bit Windows 10 or 11, or 64-bit Linux with
glibc 2.28 or later. It's tried on Debian 12 and on Ubuntu 22.04, whose own Python
is 3.10, so install a newer one beside it there.

- **Without PyPI:** each [release](https://github.com/RickyKimani/reflux/releases)
  has the same wheels to download. Give `pip install` the file's path.
- **To use other data,** set `REFLUX_DATA` to a data root, or pass one to
  `reflux.Database` ([data-format.md](data-format.md#your-own-components)).
- **The last digits of an answer** can differ from one Linux distribution to
  another, since the library uses each system's own maths library. On Debian 12,
  Ubuntu 22.04 and Ubuntu 26.04 twenty-one reports were the same to the byte. On
  glibc 2.28 itself they moved by at most 2e-13 of each number, but for where a
  plug-flow reactor's integrator put its steps (5e-8).

### From the source tree

You need V at the commit in `.v-version`, gcc (on Windows, MSYS2's UCRT64),
and Python 3.11 or later with NumPy 2. Build the library into the package, then
install the package:

```bash
v run tools/python.vsh build
```

```bash
uv pip install -e python
```

Plain `pip install -e python` works too, and so does an install that isn't
editable: the library travels with the package as package data. Only gcc can
build it, since tcc's Windows DLLs export nothing. A package installed so finds
its data in the source tree its library was built from, wherever the package is.

## A first flash

```python
import numpy as np
import reflux

db = reflux.Database()
fluid = db.fluid("PR", ["methane", "n-butane"])
print(fluid)
r = fluid.flash_pt(300.0, 20e5, [0.5, 0.5])
print(r)
print(f"vapour fraction {r.beta:.4f}, {r.vapor.x.round(4)} in the vapour")
```

```text
Fluid('PR', ['Methane', 'N-butane'])
FlashResult(PT, (), 1 of 1 ok, 1 split)
vapour fraction 0.5491, [0.8335 0.1665] in the vapour
```

`db.fluid` takes an equation (`"PR"`, `"SRK"`, `"RK"` or `"vdW"`) and the
compounds, each by name, CAS number, alias or InChIKey. The PT flash takes T,
P and the feed's amounts, which needn't add up to 1. Its answer is a
`FlashResult`.

## Many points at once

Every input can be an array, and they broadcast together by NumPy's rules. A
composition's last axis is the compounds', so one composition serves every
point, or each point can have its own. Here T runs down and P across:

```python
T = np.array([250.0, 300.0, 350.0])
P = np.array([5e5, 20e5, 50e5])
r = fluid.flash_pt(T[:, None], P, [0.5, 0.5])
print(r.status.shape)
print(r.beta.round(4))
print(r.phases)
```

```text
(3, 3)
[[0.5291 0.4276 0.237 ]
 [1.     0.5491 0.3894]
 [1.     1.     0.619 ]]
[[2 2 2]
 [1 2 2]
 [1 1 2]]
```

And a composition for each point:

```python
z = np.array([[0.9, 0.1], [0.5, 0.5], [0.1, 0.9]])
r = fluid.flash_pt(300.0, 20e5, z)
print(r.beta.round(4), r.phases)
```

```text
[1.     0.5491 0.0084] [1 2 2]
```

Arrays that are already C-contiguous `float64` of the points' shape go to the
library as they are, without a copy. Results are arrays of the points' shape,
which the library writes into directly.

## What a flash gives

A `FlashResult` has, for every point:

| Field | What it is |
|---|---|
| `beta` | the vapour fraction: the fraction of the phase labelled vapour, 0 with none (one liquid, or two) |
| `t`, `p` | T (K) and P (Pa), given or found |
| `h`, `s`, `v` | the whole's enthalpy (J/mol), entropy (J/(mol·K)) and volume (m³/mol), per mole of feed |
| `phases` | how many phases: 1, 2 or 3, or 0 without an answer |
| `liquid`, `vapor`, `liquid2` | each phase, as a `PhaseView` |
| `fraction`, `x` | every phase at once, along an axis indexed by `reflux.Phase`: `LIQUID` (0), `VAPOR` (1), then `LIQUID2` (2) |
| `status`, `ok` | each point's `Status`, and where it's `OK` |

A `PhaseView` has `fraction`, its share of the feed's moles; `x`, its mole
fractions; `v`, `h` and `s` per mole of the phase; and `present`. A phase that
isn't there is NaN. Each phase sits in its label's place, so a vapour's
composition is always `r.vapor.x`, and a supercritical fluid is labelled by
its phase identification parameter. In a split the less dense phase by mass
is the vapour, unless the identification parameter calls both phases
liquid-like: then they're `liquid` and `liquid2`, the denser (M6's D9). Three
phases are a vapour and two liquids. Before ABI 2 (M10b), two liquids and
three phases were `MORE_PHASES`.

```python
r = fluid.flash_pt([300.0, 450.0], 20e5, [0.5, 0.5])
print(r.phases, r.vapor.present, r.liquid.present)
print(r.vapor.x.round(4))
print(r.liquid.x.round(4))
```

```text
[2 1] [ True  True] [ True False]
[[0.8335 0.1665]
 [0.5    0.5   ]]
[[0.0938 0.9062]
 [   nan    nan]]
```

## Properties

`props` gives a phase's properties at (T, P, z): `z`, the compressibility
factor; `v`, the molar volume; `h`, `s`, `g`, `u` and `a`; `cp` and `cv`; `w`,
the speed of sound (m/s); `mu_jt`, the Joule–Thomson coefficient (K/Pa); and
`ln_phi`, with a last axis of compounds. `root` picks the volume root: the
smallest (`"liquid"`), the largest (`"vapor"`) or the one of lower Gibbs
energy (`"stable"`, the default). Where there's one root, it's that one, and
`phase` says what it's labelled.

```python
pr = fluid.props(300.0, [1e5, 20e5, 50e5], [0.5, 0.5], root="vapor")
print(pr.z.round(4))
print(pr.phase)
print(pr.cp.round(2), pr.w.round(1))
```

```text
[0.9889 0.7376 0.1862]
[1 1 0]
[ 69.19  86.06 136.02] [274.2 218.5 405.5]
```

These are one phase's, at the feed's composition: a state that would split
still has its properties, which is what a flash needs to find its split. H, S,
G, U and A are on the ideal gas's formation basis when every compound has its
ΔH°f and S° (`fluid.absolute`); otherwise only differences at one composition
mean anything.

## Vapour pressure

```python
sat = fluid.psat([180.0, 250.0, 300.0])
for name, p in zip(fluid.names, (sat.p / 1e5).T):
    print(name, p.round(4), "bar")
print(sat.status)
print(sat.reason((1, 0)))
```

```text
Methane [33.0941     nan     nan] bar
N-butane [0.0037 0.3963 2.5773] bar
[[0 0]
 [7 0]
 [7 0]]
Methane: T = 250.0 K is at or above its Tc, 190.56 K, so it has no vapour pressure
```

It's each compound alone, with the fluid's equation and α, along a last axis
of compounds; `fluid.psat(T, "n-butane")` gives one. At or above a compound's
Tc there's none.

## Stability

```python
st = fluid.stability(300.0, [5e5, 50e5, 150e5], [0.5, 0.5])
print(st.stable, st.tm.round(4))
print(st.w[1].round(4))
```

```text
[ True False  True] [ 0.0734 -0.3561  0.    ]
[0.9471 0.0529]
```

`tm` is the lowest tangent-plane distance any trial reached away from the
feed, negative where the feed is unstable, and `w` that trial's composition:
where the feed is unstable, the phase that would appear. If every trial came
back to the feed, as at 150 bar here, `tm` is 0 and `w` the feed.

## Transport

`transport` gives a phase's viscosity (Pa·s), thermal conductivity
(W/(m·K)) and surface tension (N/m) at (T, P, z), the phase at the volume
root of `phase`: `"liquid"` (the default, the smallest volume) or `"vapor"`
(the largest). A cubic fluid's come from its compounds' correlations by
mixing rules, each pair's Grunberg–Nissan G 0
([design.md](design.md#transport-of-mixtures)); IAPWS-95 water's are IAPWS's
own. Nothing else uses them: they're for sizing what the flashes give.

```python
liquid = db.fluid("PR", ["n-butane", "n-pentane"])
tr = liquid.transport([280.0, 300.0, 320.0], 5e5, [0.4, 0.6])
print((tr.viscosity * 1e6).round(2), "µPa·s")
print(tr.thermal_conductivity.round(5), "W/(m·K)")
print((tr.surface_tension * 1e3).round(3), "mN/m")
```

```text
[225.9  187.17 155.94] µPa·s
[0.11781 0.10965 0.10202] W/(m·K)
[16.241 14.001 11.815] mN/m
```

Each value has its own status, along a last axis in the order of
`Transport.PROPERTIES`: `NO_VALUE` where that property has none, as a
vapour's surface tension never does.

```python
gas = fluid.transport(400.0, [1e5, 50e5], [0.5, 0.5], phase="vapor")
print((gas.viscosity * 1e6).round(3), gas.thermal_conductivity.round(5))
print(gas.status)
```

```text
[11.484 13.614] [0.03541 0.04032]
[[0 0 9]
 [0 0 9]]
```

A liquid whose compounds above their Tc are more than a tenth of it has no
value, and `reason(index)` says so; less, and they're left out of its mixing
rules:

```python
cold = fluid.transport([250.0], 20e5, [0.3, 0.7])
print(cold.status)
print(cold.reason(0))
```

```text
[[9 9 9]]
no viscosity, thermal conductivity or surface tension: Methane, above its Tc, is 0.3 of the liquid's moles, more than 0.1 (D9)
```

A value is given beyond its correlation's fitted range, as every property
is; a flowsheet's report notes where, and this doesn't.

## The other flashes

| Method | Given | It finds |
|---|---|---|
| `flash_pt(T, P, z)` | T, P | the split |
| `flash_ph(P, H, z)` | P, molar H | T |
| `flash_ps(P, S, z)` | P, molar S | T |
| `flash_tv(T, V, z)` | T, molar V | P |
| `flash_uv(U, V, z)` | molar U, molar V | T and P |
| `flash_tvf(T, beta, z)` | T, vapour fraction | P |
| `flash_pvf(P, beta, z)` | P, vapour fraction | T |
| `bubble_p(T, z)`, `dew_p(T, z)` | T | P, at β = 0 or 1 |
| `bubble_t(P, z)`, `dew_t(P, z)` | P | T, at β = 0 or 1 |

H, S, U and V are per mole of feed, as a flash gives them, so a flash's answer
can be handed to another:

```python
pt = fluid.flash_pt(300.0, 20e5, [0.5, 0.5])
ph = fluid.flash_ph(20e5, pt.h, [0.5, 0.5])
uv = fluid.flash_uv(pt.h - pt.p * pt.v, pt.v, [0.5, 0.5])
print(f"{ph.t:.6f} K, {uv.t:.6f} K and {uv.p / 1e5:.6f} bar")
```

```text
300.000000 K, 300.000000 K and 20.000000 bar
```

A vapour-fraction flash gives both phases even at β = 0 or 1, where one has no
moles: its composition is the incipient phase's. So a bubble point's vapour is
the first bubble.

```python
b = fluid.bubble_p(250.0, [0.5, 0.5])
print(f"{b.p / 1e5:.3f} bar, the first bubble {b.vapor.x.round(4)}")
```

```text
74.057 bar, the first bubble [0.972 0.028]
```

## Statuses

A point without an answer has NaN for every value and a status that says why,
one of `reflux.Status`:

| Status | Why |
|---|---|
| `OK` (0) | it has an answer |
| `BAD_INPUT` (1) | a value it can't use: not finite, T or P ≤ 0, an amount below 0, or none at all |
| `NO_CONVERGENCE` (2) | an iteration ran out of steps |
| `NO_VOLUME_ROOT` (3) | no volume root at a state it needed |
| `MORE_PHASES` (4) | a phase that is itself unstable: a fourth phase, or a third liquid |
| `PHASES_SWAPPED` (5) | a vapour-fraction flash's phases swapped |
| `OUTSIDE_ENVELOPE` (6) | there's no such point on the phase envelope |
| `SUPERCRITICAL` (7) | at or above Tc, where there's no vapour pressure |
| `NOT_FINITE` (8) | an answer that isn't finite: beyond the model |
| `NO_VALUE` (9) | `transport`: one property with no value at a phase that has others, or a vapour's surface tension |

`reason(index)` gives a point's reason in words, by running that point again
alone:

```python
r = fluid.flash_pt([300.0, -5.0, 300.0], [20e5, 20e5, np.nan], [0.5, 0.5])
print(r.ok, r.beta.round(4))
print([reflux.Status(s).name for s in r.status])
print(r.reason(1))
```

```text
[ True False False] [0.5491    nan    nan]
['OK', 'BAD_INPUT', 'BAD_INPUT']
T = -5.0 K: a temperature must be finite and above 0
```

A failure of the whole call is an exception instead: `reflux.NotFound` for a
compound that isn't there, `BadArgument` for an argument the call can't take,
`BadHandle` for a fluid or database that's closed, and `DataError` for data
the database can't use. All are `reflux.RefluxError`s, with the library's
reason.

```python
try:
    db.fluid("PR", ["methane", "butan"])
except reflux.NotFound as e:
    print(e)
```

```text
no compound `butan` in the database. Did you mean Butanal (123-72-8), N-butane (106-97-8), 1-Butanol (71-36-3), 2-Butanol (78-92-2), Isobutane (75-28-5)?
```

## Fluids

```python
mc = db.fluid("PR", ["methane", "n-butane"], alpha="mathias_copeman",
              overrides={("methane", "n-butane"): 0.02})
print(mc.kij)
print([c["alpha"] for c in mc.setup["components"]])
print(mc.setup["pairs"][0]["source"])
```

```text
[[0.   0.02]
 [0.02 0.  ]]
['Mathias–Copeman, mc-PR.lib line 41', 'Mathias–Copeman, mc-PR.lib line 99']
override
```

- `alpha` is `"equation"`, the equation's own α (Soave's for PR and SRK), or
  `"mathias_copeman"`, ChemSep's constants for PR. A compound without them
  keeps the equation's own, and `setup` says so.
- `kij=True` takes ChemSep's kᵢⱼ for PR and SRK, a pair's first listing;
  `kij=False` takes none. `overrides` sets pairs by hand.
- `setup` records how the fluid was built: each compound's constants and α,
  and where each kᵢⱼ came from, as a dict (its TOML is
  `reflux_fluid_setup`'s). `tc`, `pc`, `omega`, `molar_mass` and `kij` are
  read-only arrays in SI.

`db.compound(name)` gives a compound's component file as a dict, and
`db.compounds()` lists them all. `reflux.Database(root, extra=[directory])`
opens another data root, and reads compound files of your own after it: one
with a CAS number the root has replaces the root's.

```python
water = db.compound("water")
print(water["name"], water["ids"]["cas"], water["constants"]["tc"])
```

```text
Water 7732-18-5 647.14
```

Water alone can be IAPWS-95 (M5a), with neither α nor kᵢⱼ; every call
above takes it. Its saturated liquid and vapour at 500 K, in Pa and kg/m³
by IAPWS's molar mass:

```python
w = db.fluid("IAPWS-95", ["water"])
sat = w.flash_tvf(500.0, 0.0)
print(w.equation, round(sat.p.item()), round(0.018015268 / sat.liquid.v.item(), 3),
      round(0.018015268 / sat.vapor.v.item(), 4))
```

```text
IAPWS-95 2639196 831.313 13.1989
```

Or by IF97 (M5b), IAPWS's industrial formulation, whose phases have no
F(T, V, n): it takes every call but `flash_tv` and `flash_uv`, which it
refuses (`BadArgument`). Its vapour pressure is region 4's, from 273.15 K:

```python
w97 = db.fluid("IF97", ["water"])
print(w97.equation, w97.psat([373.15, 500.0], "water").p.round(1))
```

```text
IF97 [ 101418.  2638897.8]
```

### γ–φ fluids

A liquid's activity model with a vapour (M6), as a flowsheet file's
`[model]` builds one: `"NRTL"`, `"UNIQUAC"`, `"Wilson"`, `"UNIFAC"`,
`"UNIFAC-LLE"` or `"UNIFAC-Dortmund"` for the equation, on ChemSep's banks
and tables. Ethanol and water's bubble points at one atmosphere, and the
first bubble's ethanol, with the azeotrope near 351.3 K:

```python
eth = db.fluid("NRTL", ["ethanol", "water"])
b = eth.bubble_t(101325.0, [[0.1, 0.9], [0.5, 0.5], [0.9, 0.1]])
print(eth.vapour, b.t.round(2))
print(b.vapor.x[:, 0].round(4))
pair = eth.setup["liquid_pairs"][0]
print(pair["tau_ab"], "|", pair["source"], pair["line"])
```

```text
ideal gas [359.85 352.98 351.55]
[0.437  0.6556 0.8963]
-57.9601 K / (1.98721*T) | bank 191
```

- `vapour` is `None`, the ideal gas, or a cubic's name, `"PR"` say, whose
  kᵢⱼ come from its bank with `kij=True` (its default for a cubic vapour).
- `poynting=False` leaves out the Poynting factor.
- `henry` names compounds dissolved by Henry's law: a gas in water that
  IAPWS's guideline covers takes IAPWS's constants (M6).
- `missing="ideal"` takes a pair the bank lacks as ideal; by default it's
  refused (`DataError`, naming the pair).
- `pairs` gives a binary model's pairs in place of the bank's, each solvent
  pair's parameters as expressions in T, as `[[model.pairs]]` does:
  `pairs={("water", "ethanol"): {"tau_ab": "3.4578 - 586.081 K / T",
  "tau_ba": "-0.8009 + 246.18 K / T", "alpha": "0.3"}}`. NRTL's are
  `tau_ab`, `tau_ba` and `alpha`, UNIQUAC's `tau_ab` and `tau_ba`, Wilson's
  `lambda_ab` and `lambda_ba`; UNIFAC's are its groups'.
- `setup` has each compound's `solute`, the vapour's kᵢⱼ as `pairs`, and
  each solvent pair's parameters as `liquid_pairs`, with where they came
  from: `"bank"` (with its line), `"file"`, `"ideal"` or `"no_residual"`.

Its liquid is incompressible, so `props` gives it no `cv` nor `w` (NaN, the
point still `OK`), and it has no F(T, V, n), so no `flash_tv` or `flash_uv`;
nor a vapour pressure of the fluid's own, so `psat` refuses (`DataError`).
Two liquids are `liquid` and `liquid2`, the denser by mass, with β = 0:

```python
wb = db.fluid("NRTL", ["water", "1-butanol"], vapour="PR")
r = wb.flash_pt(300.0, 101325.0, [0.8, 0.2])
print(r.phases, r.beta, r.liquid.present, r.liquid2.present)
print(r.liquid.x.round(4), r.liquid2.x.round(4))
```

```text
2 0.0 True True
[0.5997 0.4003] [0.9943 0.0057]
```

### M12's equations of state

`"LKP"` (Lee–Kesler–Plöcker), `"CPA"`, `"PC-SAFT"` and `"PSRK"` build each
compound from `data/parameters/` and each pair from its file, as a
flowsheet file's `equation` does
([flowsheet-format.md](flowsheet-format.md)). `setup` has each compound's
`parameters` and `source`, and each pair's:

```python
for equation, names in (("LKP", ["methane", "ethane"]), ("PC-SAFT", ["methane", "ethane"]),
                        ("CPA", ["water", "methanol"]), ("PSRK", ["acetone", "water"])):
    with db.fluid(equation, names) as f:
        print(f"{f.equation:8}", f.setup["components"][0]["parameters"])
```

```text
LKP      Tc 190.56 K, Pc 4.599e+06 Pa, ω 0.011
PC-SAFT  m 1.0, σ 3.7039 Å, ε/k 150.03 K
CPA      4C: b 0.0145 L/mol, a0 1.2277 bar*L^2/mol^2, c1 0.6736, ε 166.55 bar*L/mol, β 69.2e-3
PSRK     Mathias–Copeman c₁ 0.97946, c₂ -0.27474, c₃ 0.27841
```

- `overrides` sets a pair's k by hand, as `[[model.eos_pairs]]` does; it
  replaces the file's pair, rule and all. PSRK's pairs are its groups'.
- CPA's `rule` is the combining rule for two associating compounds, the
  one its pairs were fitted with.
- LKP is Lee and Kesler's own interpolation, with no F(T, V, n): it takes
  every call but `flash_tv`, `flash_uv`, `psat` and `critical_points`,
  which it refuses. PC-SAFT and CPA have no state below a floor in T
  (0.35 and 0.15 of the mixture's Tc).

Water, methanol and n-hexane split into two liquids on CPA, the lighter,
hexane-rich, as `liquid` and the denser as `liquid2`:

```python
cpa = db.fluid("CPA", ["water", "methanol", "n-hexane"])
r = cpa.flash_pt(298.15, 101325.0, [0.45, 0.15, 0.40])
print(cpa.rule, r.phases, r.liquid.x.round(3), r.liquid2.x.round(3))
pair = cpa.setup["pairs"][0]
print(pair["k"], "|", pair["source"])
```

```text
ECR 2 [0.001 0.006 0.994] [0.753 0.247 0.   ]
-0.09 | Kontogeorgis et al. 2006, Part 2, Table 2: methanol 2B, ECR, 298.15 to 523.15 K (ΔP 0.8 to 4.8%)
```

A cubic's a mixed by a liquid model's Gᴱ, an EoS/Gᴱ rule: `mixing` is
`"HV"`, `"MHV1"`, `"MHV2"` (SRK alone) or `"WS"`, and `liquid` the model,
NRTL by default, with `pairs` and `missing` as a γ–φ fluid's. With
Wong–Sandler, `overrides` are its kᵢⱼ:

```python
mhv2 = db.fluid("SRK", ["acetone", "methanol", "water"], mixing="MHV2", liquid="NRTL")
b = mhv2.bubble_t(101325.0, [0.3, 0.3, 0.4])
print(mhv2.equation, "|", mhv2.liquid, round(b.t.item(), 3), b.vapor.x.round(4))
```

```text
SRK with MHV2 | NRTL 335.943 [0.5971 0.2852 0.1177]
```

## Envelopes and critical points

`fluid.envelope(z)` traces a composition's dew line from 1 bar
(`p_start`) up through its critical point and down its bubble line, or
the line of any vapour fraction (`beta`). It's an `Envelope` of arrays:
`T` and `P`, each point's `liquid` and `vapour` mole fractions (a row a
point), `metastable` (a third phase would split it), the `criticals`
where its K pass through 1, the `cricondenbar` and `cricondentherm`, why
it `ended`, and whether it's `complete`, back down below its start. A
compound `z` lacks is left out, its fractions 0. `fluid.critical_points(z)`
finds every critical point of `z` by Heidemann and Khalil's criteria on
the fluid's F(T, V, n), each a `CriticalPoint` with `T`, `P`, `V` and
`stable`:

```python
gas = ["methane", "ethane", "propane", "n-butane", "n-pentane"]
z = [0.8, 0.1, 0.05, 0.03, 0.02]
pr = db.fluid("PR", gas)
env = pr.envelope(z)
print(env.T.size, env.complete, "|", env.ended)
(tc, pc), = env.criticals
print(round(tc, 3), round(pc / 1e5, 3), "|", round(env.cricondenbar[1] / 1e5, 2),
      round(env.cricondentherm[0], 2))
c, = pr.critical_points(z)
print(round(c.T, 3), round(c.P / 1e5, 3), c.stable)
```

```text
155 True | P back below the start's
246.745 98.047 | 108.54 300.91
246.745 98.047 True
```

`fluid.binary_diagram(a, b, T=…)` is two of the fluid's compounds'
P–x–y at a temperature, the others absent, or `P=…` their T–x–y: a
`BinaryDiagram` of `branches`, each traced from a pure compound (`start`)
with `x`, `y`, `T` and `P` arrays (x and y the first compound's), and its
`azeotropes`:

```python
d = mhv2.binary_diagram("acetone", "methanol", P=101325.0)
print(d.components, d.kind, [br.start for br in d.branches])
a, = d.azeotropes
print(round(a.x, 4), round(a.T, 3), a.minimum_boiling)
```

```text
('Acetone', 'Methanol') txy ['Methanol']
0.8131 329.083 True
```

## Flowsheets

A flowsheet file ([flowsheet-format.md](flowsheet-format.md)) reads and
solves from Python as `reflux solve` does it, and gives the same report, bit
for bit, on the same build (M10b). The examples run from the source tree's
root:

```python
fs = reflux.read("testdata/flowsheets/reference.toml")
sol = fs.solve()
print(sol)
print(sol.streams)
print(round(sol.streams["gas"].F, 4), sol.streams["gas"].P)
```

```text
Solution(11 streams, 7 units)
Streams(feed, mixed, cold, gas, liquid, back, on, recycle, let down, flash gas, product)
65.1931 3000000.0
```

### Results

A `Solution`'s `streams` are arrays across the streams, in the report's order
(the feeds, then each unit's outlets), and each stream by name: `T`, `P`,
`F` (the molar flow), `vapour_fraction`, `H`, `S` and `V` per mole, and
`molar_flows`, `mass_flows`, `mole_fractions` and `mass_fractions` with a
column per compound. `phases["vapour"]`, `["liquid"]` and `["liquid2"]` are
each phase's values, NaN where a stream lacks it:

```python
s = sol.streams
print(s.components)
print(s.T.round(2))
print(s.molar_flows.shape, [round(f, 3) for f in s["gas"].molar_flows.tolist()])
print(s.phases["vapour"].fraction.round(4))
```

```text
['methane', 'ethane', 'propane', 'n-butane', 'n-pentane']
[300.   278.11 230.   230.   230.   230.   230.   230.07 208.44 208.44
 208.44]
(11, 5) [60.009, 3.953, 0.992, 0.203, 0.037]
[0.9071 0.6915 0.4836 1.     0.     0.     0.        nan 0.2847 1.
 0.    ]
```

The drums' liquids, and the splits of the first, are at their bubble points
and keep their incipient vapour, a fraction of 0; the recycle, pumped above
its bubble pressure, is liquid alone, with no vapour phase, so NaN. `units` has
each unit's results as the report has them, by name; `report` is the whole
report as a dict and `json` as `reflux solve --json` writes it
([report-format.md](report-format.md)). `to_dataframe()` gives the stream
table as a `pandas.DataFrame`, each column's SI unit in its name. Only it
needs pandas:

```python
print(round(sol.units["cooler"]["energy"][0]["rate"] / 1e3, 3), "kW")
df = sol.to_dataframe()
print(df[["T [K]", "molar_flow [mol/s]"]].round(2).head(4))
```

```text
-696.335 kW
         T [K]  molar_flow [mol/s]
stream                            
feed    300.00              100.00
mixed   278.11              134.81
cold    230.00              134.81
gas     230.00               65.19
```

### Building one in Python

`reflux.Flowsheet` builds a flowsheet from Python objects. Each table of the
file has a method (`feed`, `add` for a unit, `spec`, `study`, `optimize`,
`fit`, `model`, `solver`, `reaction`, …), and each keyword is the file's own
key, so [flowsheet-format.md](flowsheet-format.md) is this API's reference
too. A quantity is a string with its unit, as the file takes it; a key
that's Python's own word takes a trailing `_` (`in_`, `from_`). `to_toml()`
is the file's text, which the file's own reader checks when the flowsheet is
first solved. It's written in format 10 unless `format=` says an earlier one.
The application's layout, `[diagram]`, is `diagram("unit", name, at=[x, y],
flip="horizontal")` and `diagram("stream", name, bends=[[x, y], …])`, written last:

```python
plant = reflux.Flowsheet(["methane", "ethane", "propane"], model="PR")
plant.feed("feed", T="300 K", P="30 bar", flow="100 mol/s",
           mole_fractions={"methane": 0.8, "ethane": 0.15, "propane": 0.05})
plant.add("heater", "cooler", in_="feed", out="cold", outlet_T="200 K")
plant.add("flash_drum", "drum", in_="cold", vapour="gas", liquid="liquid", duty="0 W")
print(plant.to_toml().split("\n\n")[3])
print(round(plant.solve().streams["liquid"].F, 4))
```

```text
[feed.feed]
T = "300 K"
P = "30 bar"
flow = "100 mol/s"
mole_fractions = { methane = 0.8, ethane = 0.15, propane = 0.05 }
37.5221
```

### Failures

What the file's reader refuses raises `reflux.LoadError`, and a solve that
fails `reflux.SolveError`, each with the failure's report (`report`) and its
error's `kind`, `unit`, `key`, `line` and `reason`, as the command line gives
them. Adding a unit by a name it has replaces it:

```python
plant.add("heater", "cooler", in_="feed", out="cold", outlet_T="200 bar")
try:
    plant.solve()
except reflux.LoadError as e:
    print(e.kind, e.key, e.line)
    print(e.reason)
plant.add("heater", "cooler", in_="feed", out="cold", outlet_T="200 K")

text = open("testdata/flowsheets/reference.toml", encoding="utf-8").read()
short = text.replace('method = "wegstein"', 'method = "wegstein"\nmax_iterations = 2')
try:
    reflux.read_text(short).solve()
except reflux.SolveError as e:
    print(e.kind, e.report["status"], len(e.report["blocks"][0]["residuals"]))
```

```text
bad_file unit.cooler.outlet_T 19
bar is a unit of pressure, not temperature
no_convergence failed 2
```

### Changing inputs

`inputs()` lists every number the flowsheet's feeds and units read, by the
key a study names it by, each with its value in SI and its unit. `set()`
changes any of them, each feed or unit it touches made again by its reader,
which checks the value as it checks the file's. The next solve starts warm
from the solutions before it, as a study's next point does;
`solve(warm=False)` solves cold, which is loading the changed file afresh,
bit for bit:

```python
inputs = fs.inputs()
print(len(inputs), inputs["unit.cooler.outlet_T"])
fs.set({"unit.cooler.outlet_T": 220.0})
print(round(fs.solve().streams["gas"].F, 4))
fs.set({"unit.cooler.outlet_T": 230.0})
print(fs.solve(warm=False).json == sol.json)
```

```text
16 Input('unit.cooler.outlet_T', 230.0 K)
60.1391
True
```

A change to its structure, a unit added say, is a new flowsheet: build it
again, or `add` to one built in Python, which loads it again, cold.

### Studies

`run_study()` runs a file's study, the one named or its only one, inside the
library on worker threads, each point warm from its neighbour as `reflux
study` runs it, and gives a `StudyResult`: the points' inputs and outputs as
arrays, a row each, with each point's status (`"solved"`, `"no_value"` or
`"failed"`) and, where an output has no value, why. The points are the same
bits on any number of workers. Tutorial 2's methanol conversion has none,
since the feed has no methanol to divide by:

```python
meth = reflux.read("testdata/flowsheets/methanol_study.toml")
r = meth.run_study(workers=2)
print(r, r.input_keys, r.output_names)
print(r.status)
print(r.reasons[0][1])
```

```text
StudyResult('temperature', 4 points) ['feed.syngas.T'] ['CO_conversion', 'methanol_conversion', 'T_out']
['no_value', 'no_value', 'no_value', 'no_value']
it divides by syngas.n[CH4O], which is zero here
```

`sweep()` runs one defined in the script, without adding it to the file:
`vary` maps an input's key to its values (one input, or two for a grid),
each a number in SI or a string with its unit, and `report` maps a name to
an expression over the flowsheet's variables:

```python
swept = fs.sweep({"unit.cooler.outlet_T": [210.0, 220.0, "230 K"]},
                 {"gas": "gas.F", "duty": "cooler.duty"})
print(swept, swept.status)
print(swept.inputs[:, 0], swept["gas"].round(4), (swept["duty"] / 1e3).round(1))
```

```text
StudyResult('sweep', 3 points) ['solved', 'solved', 'solved']
[210. 220. 230.] [53.2997 60.1391 65.1931] [-898.  -793.3 -696.3]
```

A loop of `set()` and `solve()` in Python does the same, about as fast on
one worker; the built-in study runs its points on several. Each `solve()`
makes its report, though, and a reactor's carries its profile: a loop over
the reformer's PFR takes 1.75 times its study so. `solve(report=False)`
gives the streams alone, the report's own numbers taken from the solution
as they are, and such a loop takes 1.04 times. Its other parts
aren't made, and it says so:

```python
bare = fs.solve(report=False)
print(bare, bare.has_report, round(bare.streams["gas"].F, 4))
try:
    bare.units
except AttributeError as e:
    print(e)
```

```text
Solution(11 streams, without its report) False 65.1931
this solution has its streams alone (solve(report=False)), so no units: solve(report=True) for its report
```

A stream's `data` is its report entry but for each phase's
`transport_notes`, which only the report has. A solve that fails raises
`SolveError` with its report either way.

### Derivatives

`derivatives()` says how anything an expression reads moves with any input, at
the last solution, with the recycles closed and the specifications met as it
moves (M13): a row for each output and a column for each input, SI, in a NumPy
array. They're exact, the chain rule over every unit's own derivatives, and
nothing is solved again:

```python
fs.solve()
d = fs.derivatives(["gas.F", "cooler.duty"], ["feed.feed.flow", "unit.cooler.outlet_T"])
print(d.values.round(4))
print(d.output_units, d.input_units, d.exact.all())
print(round(d["gas.F", "unit.cooler.outlet_T"], 4), "mol/s of gas for each K")
```

```text
[[ 6.5190000e-01  4.5300000e-01]
 [-6.9633483e+03  9.5113115e+03]]
['mol/s', 'W'] ['mol/s', 'K'] True
0.453 mol/s of gas for each K
```

What a unit can't say of itself is found by differences of that unit alone:
`exact` is false there, `errors` has an estimate of how far off it may be, and
`notes` what was differenced. One that has no value at all is NaN, with why in
`reasons`. A study reports the same derivatives with its `sensitivities`, and
Newton's method, an optimisation and a reconciliation run on them.

### Optimisations and fits

`run_optimize()` runs a file's optimisation, and `reflux.fit(path)` a fit
file's; `run_fit()` a fit among a flowsheet's tables. Each gives the
command line's report, its optimum with its multipliers or each constant
with its 95% interval, or why there's none:

```python
best = reflux.read("testdata/flowsheets/series.toml").run_optimize("best")
print(best.ok, round(best.objective, 6), {k: round(v, 4) for k, v in best.inputs.items()})
fitted = reflux.fit("testdata/m8_fit/ethylene.toml")
ea = fitted.parameters["k1.Ea"]
print(fitted, round(ea["value"]), round(ea["lower"]), round(ea["upper"]), ea["unit"])
```

```text
True 0.541413 {'unit.tube.volume': 0.3194, 'feed.f.T': 420.0}
FitResult('rates', 7 parameters) 56374 50716 62031 J/mol
```

### Reconciliations and runs through time

`run_reconcile()` runs a file's reconciliation (format 10): the plant's
readings made to agree with a flowsheet's balances, each moved as little as its
instrument's error allows. A `ReconcileResult` has them as arrays, in the
file's order, and names those too far off for chance. Here the third flow meter
reads 5 mol/s high, ten times its error:

```python
r = reflux.read("testdata/m13_reconcile/bypass.toml").run_reconcile("wrong")
print(r)
print(r.reads.round(2))
print(r.reconciled.round(2))
print(r.off.round(1), r.suspects)
print({k: round(v, 3) for k, v in r.inputs.items()})
```

```text
ReconcileResult('wrong', disagree, 6 readings)
[ 99.69  63.01  43.85  62.5   38.54 102.59]
[103.55  61.88  41.66  61.88  41.66 103.55]
[ 2.8 -1.9 -6.8 -0.7  5.3  0.9] ['f3.F']
{'feed.f1.flow': 103.545, 'unit.split.flows.f2': 61.882}
```

`off` is how far each reading was moved, in that move's own standard errors, and
NaN for one that nothing else checks.

`run_dynamic()` runs a file's run through time: its vessels fill, drain, heat
and cool, its valves pass what the pressures drive and its controllers move
them. A `DynamicResult` has the times, each thing the run records, and its
vessels, streams, controllers and valves by name, each with arrays over the
times. The time of a change made at once is there twice, just before it and
just after, so here the 32 times are 0 to 30 minutes with 5 minutes twice:

```python
run = reflux.read("testdata/m13_dynamic/separator.toml").run_dynamic("step")
print(run)
drum = run.vessels["drum"]
for i in (0, 7, 11, 31):
    print(f"{run.times[i] / 60:4.0f} min  {drum.P[i] / 1e5:6.3f} bar  level {drum.level[i]:.4f}"
          f"  gas {run['gas'][i]:.3f} mol/s")
```

```text
DynamicResult('step', finished, 32 times)
   0 min  10.000 bar  level 0.5000  gas 5.784 mol/s
   6 min  11.926 bar  level 0.4994  gas 5.567 mol/s
  10 min  12.003 bar  level 0.4925  gas 5.640 mol/s
  30 min  12.000 bar  level 0.5009  gas 6.782 mol/s
```

`run.closure` is the run's own balance, how far what came, went and stayed is
from closing. A run that can't go on, a tank that overflows, stops there: its
`status` is `"stopped"`, `stopped_at` and `reason` say when and why, and the
arrays hold everything up to then. Both take what `set()` changed, and a
flowsheet built in Python has `reconcile()`, `controller()` and `dynamic()` for
their tables.

### Units written in Python

A unit can be a Python class (M10b's D8), DWSIM's Python Script block made a
unit like any other: subclass `reflux.Unit` and write `calculate`, which is
given the unit's inlets, each an `Inlet` with its flows, T, P, H and phases
as NumPy arrays and numbers, and its file's `parameters` as keywords in SI,
and returns an `Outlet` for each port: its molar flows, and T and P, or P
and H. reflux flashes each outlet and checks the unit's balances as any
unit's. A file names the class with `type = "python"` (format 7), and the
flowsheet is given the class with `units=`. Here a cooler, which is the
heater's work, so the flowsheet's answer is the heater's, bit for bit:

```python
class Cooler(reflux.Unit):
    def calculate(self, inlets, T):
        feed = inlets[0]
        return reflux.Outlet(feed.molar_flows, T=T, P=feed.P)

py_text = text.replace("format = 1", "format = 7").replace(
    'type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"',
    'type = "python"\nclass = "Cooler"\nin = "mixed"\nout = "cold"\nparameters = { T = "230 K" }')
with reflux.read_text(py_text, units=[Cooler]) as py:
    p = py.solve()
    print(p.units["cooler"]["type"], round(p.units["cooler"]["energy"][0]["rate"] / 1e3, 3))
    print(np.array_equal(p.streams.molar_flows, sol.streams.molar_flows))
```

```text
python -696.335
True
```

Left out, its duty is the one its energy balance closes on; given (return
`reflux.Outcome(outlets, duty=...)`), it's checked against it. NumPy and
SciPy work inside it, and a study over it runs on workers, one call at a
time, as Python runs. It's called many times in a solve, so it should give
the same outlets for the same inlets and keep nothing between calls.

An outlet that breaks a balance, or isn't finite, is the unit's failure
(`unit_failed`), saying why; an exception in `calculate` is too, with its
traceback in the reason, never a crash:

```python
class Raises(reflux.Unit):
    def calculate(self, inlets, T):
        raise ValueError("no such T")

with reflux.read_text(py_text.replace('"Cooler"', '"Raises"'), units=[Raises]) as py:
    try:
        py.solve()
    except reflux.SolveError as e:
        print(e.kind, e.unit, e.reason.splitlines()[-1])
```

```text
unit_failed cooler ValueError: no such T
```

Newton's method, a study's derivatives, an optimisation and a reconciliation
ask how the unit's outlets move with its inlets. reflux finds out by calling
`calculate` at steps either side of each one, which is slow for a unit that
takes a while, and good to six or seven digits. A class can say it itself, in
a second method, `jacobian`, given what `calculate` is: a 2-D array, a row for
each number `calculate` gives (each outlet's molar flows, then T and P, or P
and H, and last a duty if it gives one) and a column for each it's given (each
inlet's molar flows, T, P and H, as if each moved alone, then each parameter).
The cooler's:

```python
class SlopedCooler(Cooler):
    def jacobian(self, inlets, T):
        nc = len(inlets[0].molar_flows)
        j = np.zeros((nc + 2, nc + 4))
        j[:nc, :nc] = np.eye(nc)  # the outlet's flows are the inlet's
        j[nc, nc + 3] = 1.0       # its T is the parameter
        j[nc + 1, nc + 1] = 1.0   # its P is the inlet's
        return j

for cls in (Cooler, SlopedCooler):
    with reflux.read_text(py_text, units={"Cooler": cls}) as py:
        py.solve()
        g = py.derivatives("gas.F", "unit.cooler.parameters.T")
        print(g.exact[0, 0], f"{g.values[0, 0]:.10f}", g.notes[0][0])
```

```text
False 0.4530271043 differenced alone: cooler (the unit, parameters.T)
True 0.4530271041 
```

Nobody needs to work one out by hand. An inlet's `vector` is its molar flows,
T, P and H in the columns' order, so with
[JAX](https://docs.jax.dev) it's the same arithmetic, differentiated:

```py
import jax
import jax.numpy as jnp
jax.config.update("jax_enable_x64", True)

def outlet(x, T):                      # x is the inlet's vector
    return jnp.concatenate([x[:-3], jnp.array([T, x[-2]])])

class JaxCooler(reflux.Unit):
    def calculate(self, inlets, T):
        y = np.asarray(outlet(inlets[0].vector, T))
        return reflux.Outlet(y[:-2], T=y[-2], P=y[-1])

    def jacobian(self, inlets, T):
        by_x, by_T = jax.jacobian(outlet, argnums=(0, 1))(inlets[0].vector, T)
        return np.column_stack([by_x, by_T])
```

A wrong one would show only as a slow solve or a derivative that's quietly off,
so the first time each unit's is used it's checked against differences of
`calculate`, and one that isn't its derivative fails the unit, saying which
number of it moves wrongly with what. A parameter may be left out, its column
NaN or missing: reflux differences it.

The command line refuses a file with a Python unit, saying it needs the
package.

## Closing

A fluid, database or flowsheet holds a handle into the library. It's freed
when the object is garbage, or at once by `close()` or a `with` block:

```python
with db.fluid("SRK", ["nitrogen"]) as n2:
    print(f"{n2.psat(77.0, 'nitrogen').p / 1e5:.4f} bar")
print(n2)
```

```text
0.9603 bar
Fluid('SRK', ['Nitrogen'], closed)
```

A result keeps its fluid open while it lives, for `reason`. A closed fluid's
handle is never given out again, so using it is a `BadHandle` error, never a
crash.

The library has a garbage collector of its own, which Python's doesn't see.
`reflux.collect()` runs a full collection there and returns the bytes still
live after it, for watching what the library holds over many calls:

```python
before = reflux.collect()
for _ in range(1000):
    fluid.flash_pt(300.0, 20e5, [0.5, 0.5])
print(reflux.collect() - before < 1 << 20)
```

```text
True
```

Before 0.4.0 it returned the collector's heap size, free blocks included,
which grows in large steps and is never given back, so it said little about
a leak.

## Threads

Calls from many Python threads at once are safe, and give the same answers as
one thread, bit for bit. The package makes the library's first call when it's
imported, which is the one that mustn't race.

```python
from concurrent.futures import ThreadPoolExecutor

T = np.linspace(200.0, 400.0, 2000)
serial = fluid.flash_pt(T, 20e5, [0.5, 0.5])
with ThreadPoolExecutor(4) as pool:
    parts = pool.map(lambda t: fluid.flash_pt(t, 20e5, [0.5, 0.5]), np.array_split(T, 4))
    threaded = np.concatenate([p.beta for p in parts])
print(np.array_equal(threaded, serial.beta))
```

```text
True
```

They don't run much faster, though: with 8 threads, 1.3 to 2.3 times one
thread's rate. Every point allocates, and the collector's lock is shared.

A flowsheet is used by one thread at a time: a call on one another thread is
using raises `reflux.Busy`, never a race. Flowsheets on different threads,
each its own, solve at once and get the serial answers bit for bit, a Python
unit among them. A study's workers are the library's own threads, which call
a Python unit one at a time, as Python runs.

## Speed

A call costs about 0.1 to 0.2 ms more than V's own loop over the same points,
the package's NumPy setup and its result objects, so pass arrays, not one
point at a time. Per point, the C API adds a few µs to properties and nothing
measurable to a flash. But V's code runs 1.3 to 1.8 times slower inside the
library, in a Python process, than in a V program of its own, for a reason
not yet known, so a PT flash takes that much longer from Python.
[benchmarks.md](benchmarks.md), "From Python", has the numbers.

## From other languages

`capi/reflux.h` is the whole API: plain functions that take `int32_t`,
`int64_t`, `double` and pointers, and return 0 or a negative code with the
reason in a buffer you pass. Handles are `int64_t` ids, never reused.
Many-point functions take each input with a count of 1 or n, and write
property-major outputs, `out[k*n + i]`, with a status for each point. Make one
call from one thread before any other, since that's where V's runtime starts.
The header documents every function and every number.

## The exit scripts

[python/examples/phase_diagrams.py](../python/examples/phase_diagrams.py)
draws two phase diagrams with matplotlib: a T–x–y of methane and n-butane at
20 bar, from 101 bubble and 101 dew points, and a vapour-fraction map of a
natural gas from 6,480 PT flashes. With matplotlib installed:

```bash
python python/examples/phase_diagrams.py docs/images/phase-diagrams.png
```

![T–x–y of methane and n-butane, and a natural gas's vapour fraction over T and P](images/phase-diagrams.png)

Outside the envelope the gas is one phase, with β = 1 where it's labelled
vapour and 0 where it's labelled liquid. Above the cricondenbar, about 108
bar, that label is the phase identification parameter's, so the colour changes
where the fluid is neither, at about 275 to 305 K.

Its tests check that its numbers are the V API's bit for bit, that the T–x–y's
ends are each compound's saturation and its tie lines close, and that the map
splits exactly where the feed is unstable. 125 of the map's points, near the
critical point at 225 to 228 K and 73 to 77 bar, are two liquids: there the
dense vapour is liquid-like by its phase identification parameter (M6's D9),
so β is 0. From M6 until ABI 2 (M10b) they were `MORE_PHASES`. The figure was
drawn before M6.

[python/examples/reference_flowsheet.py](../python/examples/reference_flowsheet.py),
M10b's, is notebook-style: its cells (`# %%`) run one at a time in an editor
that knows them, or all at once as a script. It builds M4's reference
flowsheet from Python objects (a feed of five light hydrocarbons cooled,
flashed, half its liquid pumped back, the rest let down to a second drum),
solves it and prints its streams, sweeps the cooler's outlet temperature
from 210 to 250 K, and plots what the drums make and what the cooler takes:

```bash
python python/examples/reference_flowsheet.py docs/images/reference-flowsheet.png
```

![The reference flowsheet's drum flows and cooler duty over the cooler's outlet temperature](images/reference-flowsheet.png)

Its tests hold its solution and its sweep to `reflux solve` and `reflux
study` on the same flowsheet, byte for byte, the command line built with
the library's compiler and flags (`tools/python.vsh test`); and they check
from the claims alone that every point closes its balance and that its 230 K
point is the solve's. Its units have no warm start, and with Wegstein's
method a point's tears start cold, so each point is its own cold solve, in
four passes.

[python/examples/envelopes.py](../python/examples/envelopes.py), M12's,
draws three of its models' answers: a natural gas's envelope on PR, LKP and
PC-SAFT, each with the point where its K pass through 1 and, for PR and
PC-SAFT, Heidemann and Khalil's critical point; water, methanol and
n-hexane's two liquids on CPA at 25 °C and 1 atm, from 54 PT flashes, each
split a tie line; and acetone and methanol's T–x–y at 1 atm on SRK with
MHV2 and NRTL, with its azeotrope:

```bash
python python/examples/envelopes.py docs/images/envelopes.png
```

![A natural gas's envelope on PR, LKP and PC-SAFT; water, methanol and n-hexane's tie lines on CPA; acetone and methanol's T–x–y on SRK with MHV2](images/envelopes.png)

It prints what it found: PR's crossing and Heidemann and Khalil's agree to
the 0.01 K and 0.01 bar it prints (7e-9 in T), as PC-SAFT's do; LKP has no
F(T, V, n), so only its crossing; 45 of the 54 feeds split; and the
azeotrope at x 0.8131, 329.083 K (measured near 0.80 and 328.4 K). Its
tests check each envelope through its one critical point, every split's
liquids by their fugacities and balances, the azeotrope, and the numbers
against the V API's bit for bit (`tools/python.vsh test`).
