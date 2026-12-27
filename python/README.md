# reflux

Chemical process simulation from Python: fluids, flashes and whole flowsheets,
with NumPy arrays in and out. The calculations are in a compiled library that
comes inside the package, with data for 642 compounds, so there is nothing else
to install.

```bash
pip install reflux-sim
```

The package is `reflux-sim`, and what you import is `reflux`.

It needs Python 3.11 or later, on 64-bit Windows 10 or 11, or on 64-bit Linux
with glibc 2.28 or later, such as Debian 12 or Ubuntu 22.04.

## A flash

How much of a mixture boils, at three pressures in one call. Units are SI: K, Pa,
mol, J.

```python
import reflux

db = reflux.Database()
fluid = db.fluid("PR", ["methane", "n-butane"])
r = fluid.flash_pt(300.0, [10e5, 20e5, 40e5], [0.5, 0.5])
print(r.beta.round(4))
```

```text
[0.6874 0.5491 0.4376]
```

## A flowsheet

A feed is cooled, and what condenses is taken out in a drum.

```python
fs = reflux.Flowsheet(["methane", "propane", "n-butane"], "PR")
fs.feed("gas", T="300 K", P="40 bar", flow="10 mol/s",
        mole_fractions={"methane": 0.7, "propane": 0.2, "n-butane": 0.1})
fs.add("heater", "cooler", {"in": "gas", "out": "cold", "outlet_T": "250 K"})
fs.add("flash_drum", "drum", {"in": "cold", "duty": "0 W", "vapour": "light", "liquid": "heavy"})
sol = fs.solve()
print(f"{sol.streams['heavy'].F:.3f} mol/s of liquid")
```

```text
3.721 mol/s of liquid
```

## More

- [The guide](https://github.com/RickyKimani/reflux/blob/main/docs/python.md):
  every flash, properties and transport, phase envelopes, recycles, studies,
  optimisations, fits, and units of your own written in Python.
- [The flowsheet file's format](https://github.com/RickyKimani/reflux/blob/main/docs/flowsheet-format.md),
  which `reflux.read` reads and the command line and the application share.
- [What changed](https://github.com/RickyKimani/reflux/blob/main/CHANGELOG.md).

## Licences

reflux is under the MIT licence. The compound data come from ChemSep LITE, under
the Artistic License 2.0, and some of the equations of state's parameters from
FeOS (Apache 2.0) and thermo (MIT). Each keeps its licence beside it, in the
package's `data` folder.
