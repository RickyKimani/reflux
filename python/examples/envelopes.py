"""Phase envelopes and a liquid–liquid split from reflux, on NumPy arrays:
M12's exit script (docs/m12-plan.md, exit criterion 11).

- A natural gas's phase envelope by three equations of state, Peng–Robinson
  with ChemSep's kᵢⱼ, Lee–Kesler–Plöcker and PC-SAFT (Gross and Sadowski's
  parameters): each traced from its dew points at 1 bar through its
  critical point to its bubble points, with the critical points Heidemann
  and Khalil's criteria give PR and PC-SAFT.
- Water, methanol and n-hexane at 25 °C and 1 atm by CPA (Kontogeorgis et
  al.'s parameters): a PT flash of every feed on a ternary grid, the two
  liquids' compositions joined by tie lines.
- Acetone and methanol's T–x–y at 1 atm on SRK with MHV2 and NRTL, its
  minimum-boiling azeotrope marked.

With the library built (`v run tools/python.vsh build`) and the package
importable:

    python python/examples/envelopes.py [figure.png]

It writes the figure, envelopes.png unless named, and needs matplotlib.
python/tests/test_envelopes.py runs it in CI, and checks its numbers
against the V API's bit for bit.
"""

import sys

import numpy as np

import reflux

# The gas, phase_diagrams.py's: 80% methane up to n-pentane.
GAS_NAMES = ["methane", "ethane", "propane", "n-butane", "n-pentane"]
GAS_Z = np.array([0.8, 0.1, 0.05, 0.03, 0.02])
GAS_MODELS = ["PR", "LKP", "PC-SAFT"]

# The ternary: feeds of i mol water, j mol methanol and 10 − i − j mol
# n-hexane, every one exact, as the V reference builds them.
LLE_NAMES = ["water", "methanol", "n-hexane"]
LLE_T, LLE_P = 298.15, 101325.0
LLE_FEEDS = np.array([[i, j, 10 - i - j] for i in range(1, 10) for j in range(11 - i)],
                     dtype=np.float64)

TXY_NAMES = ["acetone", "methanol", "water"]
TXY_P = 101325.0


def envelopes(db):
    """Each model's dew-and-bubble line of the gas, and the critical points
    of those with F(T, V, n): {model: (Envelope, [CriticalPoint] or None)}."""
    out = {}
    for model in GAS_MODELS:
        with db.fluid(model, GAS_NAMES) as fl:
            env = fl.envelope(GAS_Z)
            crit = fl.critical_points(GAS_Z) if model != "LKP" else None
            out[model] = (env, crit)
    return out


def lle(db):
    """The ternary's PT flash at every feed: one FlashResult."""
    with db.fluid("CPA", LLE_NAMES) as fl:
        return fl.flash_pt(LLE_T, LLE_P, LLE_FEEDS)


def txy(db):
    """Acetone and methanol's T–x–y at 1 atm, water absent: a BinaryDiagram."""
    with db.fluid("SRK", TXY_NAMES, mixing="MHV2", liquid="NRTL") as fl:
        return fl.binary_diagram("acetone", "methanol", P=TXY_P)


def plot(lines, split, diagram, path):
    """Draw the three into path."""
    import matplotlib
    matplotlib.use("Agg")  # a file, never a window
    import matplotlib.pyplot as plt

    fig, (left, middle, right) = plt.subplots(1, 3, figsize=(16, 5), layout="constrained")

    for k, (model, (env, crit)) in enumerate(lines.items()):
        left.plot(env.T, env.P / 1e5, color=f"C{k}", label=model)
        for t, p in env.criticals:
            left.plot(t, p / 1e5, "o", color=f"C{k}", mfc="white")
        for c in crit or []:
            left.plot(c.T, c.P / 1e5, "x", color=f"C{k}", ms=8)
    left.plot([], [], "o", color="0.4", mfc="white", label="where K pass through 1")
    left.plot([], [], "x", color="0.4", label="Heidemann and Khalil")
    left.set(xlabel="T (K)", ylabel="P (bar)", title="a natural gas's envelope")
    left.legend(frameon=False)

    # Ternary coordinates: water at the bottom left, n-hexane at the bottom
    # right, methanol at the top.
    def xy(x):
        x = np.asarray(x)
        return x[..., 2] + 0.5 * x[..., 1], np.sqrt(3) / 2 * x[..., 1]

    middle.plot([0, 1, 0.5, 0], [0, 0, np.sqrt(3) / 2, 0], color="0.3", lw=0.8)
    two = split.phases == 2
    for i in np.flatnonzero(two):
        a, b = xy(split.liquid.x[i]), xy(split.liquid2.x[i])
        middle.plot([a[0], b[0]], [a[1], b[1]], color="0.6", lw=0.8)
    for view, colour in ((split.liquid, "C0"), (split.liquid2, "C3")):
        px, py = xy(view.x[two])
        middle.plot(px, py, ".", color=colour)
    fx, fy = xy(LLE_FEEDS / 10)
    middle.plot(fx[~two], fy[~two], ".", color="0.75", ms=3, label="one liquid")
    middle.text(-0.02, -0.05, "water", ha="left", va="top")
    middle.text(1.02, -0.05, "n-hexane", ha="right", va="top")
    middle.text(0.5, np.sqrt(3) / 2 + 0.03, "methanol", ha="center")
    middle.set(aspect="equal", title="CPA at 25 °C: two liquids, tie lines")
    middle.axis("off")
    middle.legend(frameon=False, loc="upper right")

    for k, b in enumerate(diagram.branches):
        right.plot(b.x, b.T, color="C0", label="bubble point, T(x)" if k == 0 else None)
        right.plot(b.y, b.T, color="C1", label="dew point, T(y)" if k == 0 else None)
    for a in diagram.azeotropes:
        right.plot(a.x, a.T, "o", color="k", label=f"azeotrope, x = {a.x:.3f}")
    right.set(xlabel=f"{diagram.components[0].lower()} mole fraction", ylabel="T (K)",
              xlim=(0, 1), title="acetone and methanol at 1 atm, SRK with MHV2 on NRTL")
    right.legend(frameon=False)

    fig.suptitle("M12's models, by reflux")
    fig.savefig(path, dpi=110)
    plt.close(fig)


def main(argv):
    path = argv[1] if len(argv) > 1 else "envelopes.png"
    with reflux.Database() as db:
        lines = envelopes(db)
        split = lle(db)
        diagram = txy(db)
    for model, (env, crit) in lines.items():
        where = ", ".join(f"{t:.2f} K, {p / 1e5:.2f} bar" for t, p in env.criticals)
        print(f"{model}: {env.T.size} points, critical at {where or 'none'}"
              + (f"; Heidemann and Khalil: {crit[0].T:.2f} K, {crit[0].P / 1e5:.2f} bar"
                 if crit else ""))
    print(f"CPA: {(split.phases == 2).sum()} of {split.phases.size} feeds split")
    for a in diagram.azeotropes:
        print(f"azeotrope: x acetone {a.x:.4f} at {a.T:.3f} K")
    plot(lines, split, diagram, path)
    print(f"wrote {path}")


if __name__ == "__main__":
    main(sys.argv)
