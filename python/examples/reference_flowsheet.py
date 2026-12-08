"""M4's reference flowsheet, built in Python, solved and swept: M10b's exit
script (docs/m10b-plan.md, exit criterion 11).

A feed of five light hydrocarbons is cooled, flashed, and half its liquid
pumped back; the rest is let down to a second drum. The script builds it
from Python objects, as testdata/flowsheets/reference.toml has it, solves
it, sweeps the cooler's outlet temperature from 210 to 250 K, and plots what
the drums make and what the cooler takes. Its cells (# %%) run one at a
time in an editor that knows them, or all at once as a script:

    python python/examples/reference_flowsheet.py [figure.png]

It writes the figure, reference_flowsheet.png unless named, and needs
matplotlib. python/tests/test_command_line.py runs it in CI, and holds its
solution and its sweep to `reflux solve` and `reflux study` bit for bit.
"""

# %% The flowsheet, from Python objects
import sys
from pathlib import Path

import numpy as np

import reflux

COMPOUNDS = ["methane", "ethane", "propane", "n-butane", "n-pentane"]


def build():
    """The reference flowsheet: each table of reference.toml by the builder's
    method for it, each keyword the file's own key."""
    fs = reflux.Flowsheet(COMPOUNDS, model="PR", solver={"method": "wegstein"})
    fs.feed("feed", T="300 K", P="30 bar", flow="100 mol/s",
            mole_fractions={"methane": 0.7, "ethane": 0.1, "propane": 0.08, "n-butane": 0.07,
                            "n-pentane": 0.05})
    fs.add("mixer", "mixer", in_=["feed", "recycle"], out="mixed")
    fs.add("heater", "cooler", in_="mixed", out="cold", outlet_T="230 K")
    fs.add("flash_drum", "drum", in_="cold", vapour="gas", liquid="liquid", duty="0 W")
    fs.add("splitter", "split", in_="liquid", out=["back", "on"], fractions=[0.5, 0.5])
    fs.add("pump", "pump", in_="back", out="recycle", outlet_P="31 bar", efficiency=0.75)
    fs.add("valve", "valve", in_="on", out="let down", outlet_P="5 bar")
    fs.add("flash_drum", "second", in_="let down", vapour="flash gas", liquid="product",
           duty="0 W")
    return fs


fs = build()

# %% Solve it, and look at its streams
solution = fs.solve()
s = solution.streams
print(f"{solution.status}: {len(s)} streams, {len(solution.units)} units")
print(f"{'stream':<10} {'T (K)':>8} {'P (bar)':>8} {'F (mol/s)':>10} {'vapour':>7}")
for i, name in enumerate(s.names):
    print(f"{name:<10} {s.T[i]:8.2f} {s.P[i] / 1e5:8.2f} {s.F[i]:10.4f} {s.vapour_fraction[i]:7.4f}")
methane = s.components.index("methane")
print(f"the gas is {s['gas'].mole_fractions[methane]:.2%} methane")

# %% Sweep the cooler's outlet temperature
# Each point starts warm from the one before, inside the library, as
# `reflux study` runs a file's study. Every T is exact in binary, so the
# file's text gives the command line the same numbers.
SWEEP_T = 210.0 + 2.5 * np.arange(17)  # K
REPORT = {"gas": "gas.F", "flash gas": "'flash gas'.F", "product": "product.F",
          "recycle": "recycle.F", "duty": "cooler.duty"}
swept = fs.sweep({"unit.cooler.outlet_T": SWEEP_T}, REPORT)
print(f"swept: {swept.status.count('solved')} of {len(swept)} points solved")
coldest, warmest = swept["product"][0], swept["product"][-1]
print(f"product {coldest:.2f} mol/s at {SWEEP_T[0]:g} K, {warmest:.2f} at {SWEEP_T[-1]:g} K")


# %% Plot it
def plot(swept, path):
    """The drums' flows and the cooler's duty over the sweep, into path."""
    import matplotlib
    matplotlib.use("Agg")  # a file, never a window
    import matplotlib.pyplot as plt

    t = swept.inputs[:, 0]
    fig, (left, right) = plt.subplots(1, 2, figsize=(11, 4.2), layout="constrained")
    for name, colour in (("gas", "C0"), ("flash gas", "C1"), ("product", "C2"),
                         ("recycle", "C3")):
        left.plot(t, swept[name], color=colour, marker=".", label=name)
    left.set(xlabel="cooler outlet T (K)", ylabel="molar flow (mol/s)",
             title="what the drums make, and what goes back")
    left.legend(frameon=False)
    right.plot(t, -swept["duty"] / 1e3, color="C4", marker=".")
    right.set(xlabel="cooler outlet T (K)", ylabel="heat removed (kW)",
              title="the cooler's duty")
    fig.suptitle("M4's reference flowsheet, Peng–Robinson, swept from Python by reflux")
    fig.savefig(path, dpi=110)
    plt.close(fig)


FIGURE = sys.argv[1] if len(sys.argv) > 1 and Path(sys.argv[1]).suffix in (".png", ".svg",
                                                                             ".pdf") \
    else "reference_flowsheet.png"
plot(swept, FIGURE)
print(f"wrote {FIGURE}")
