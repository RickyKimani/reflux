# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy==2.2.6"]
# ///
"""M16 step 0: closed loops by hand, on 0.13.0's exact derivatives (D5 to D7).

Each loop is cut at one stream, the one [loop.NAME] would name. Its flow and
composition are given; its P and molar enthalpy are the unknowns. Here a feed
at a first guess, then a heater whose duty moves its enthalpy, stand for it,
and Newton moves the feed's P and that duty till the loop brings the stream
back as it left. PYTHONPATH names a package with a built library.

    PYTHONPATH=<reflux>/python uv run spike/m16/loops/closed.py
"""
import sys
import time

import numpy as np
import reflux

sys.stdout.reconfigure(encoding="utf-8")
R = 8.31446261815324

HEAD = """format = 10
[components]
names = [{names}]
[model]
equation = "{model}"
"""


def cut(loop, stream, compound, flow, t, p):
    """What stands for the loop's stream: a feed, and the heat that moves it."""
    return f"""
[feed.{loop}_start]
T = "{t} K"
P = "{p} Pa"
flow = "{flow} mol/s"
mole_fractions = {{ {compound} = 1 }}
[unit.{loop}_move]
type = "heater"
in = "{loop}_start"
out = "{stream}"
duty = "0 W"
"""


def unit(name, kind, **keys):
    rows = [f'{"in" if k == "inlet" else k} = ' + (f'"{v}"' if isinstance(v, str) else str(v)) for k, v in keys.items()]
    return f'\n[unit.{name}]\ntype = "{kind}"\n' + "\n".join(rows) + "\n"


def close(label, text, loops, ask, steps=25, spec=None):
    """loops: {name: (the stream, what comes back)}. ask: expressions to print.
    spec: (expression, value, input): one more equation and unknown."""
    print(f"\n{label}")
    fs = reflux.read_text(text)
    xs = [k for n in loops for k in (f"feed.{n}_start.P", f"unit.{n}_move.duty")] + ([spec[2]] if spec else [])
    pairs = [(f"{b}.{v}", f"{a}.{v}") for a, b in loops.values() for v in ("P", "h")]
    outs = sorted({e for p in pairs for e in p} | set(ask) | ({spec[0]} if spec else set()))
    began = time.perf_counter()
    for it in range(steps):
        try:
            sol = fs.solve()
        except reflux.RefluxError as e:
            print("  stopped:", str(e)[:200])
            return None
        d = fs.derivatives(outs, xs)
        rep = sol.report
        val = {e: read(rep, e) for e in outs}
        f = np.array([val[b] - val[a] for b, a in pairs] + ([val[spec[0]] - spec[1]] if spec else []))
        J = np.array([[d[b, x] - d[a, x] for x in xs] for b, a in pairs] + ([[d[spec[0], x] for x in xs]] if spec else []))
        rows = np.array([val[a] if a.endswith(".P") else R * 300 for _, a in pairs] + ([abs(spec[1])] if spec else []))
        flow = {n: fs.get(f"feed.{n}_start.flow") for n in loops}
        cols = np.array([R * 300 * flow[x[5:-10]] if x.endswith("_move.duty") else fs.get(x) for x in xs])
        Js = J / rows[:, None] * cols
        worst = abs(f / rows).max()
        sv = np.linalg.svd(Js, compute_uv=False)
        print(f"  {it}: off by {worst:.1e}, least singular value {sv[-1]:.1e}")
        if worst < 1e-11:
            net = sum(x["rate"] for u in rep["units"] if not u["name"].endswith("_move") and u["type"] != "heat_exchanger" for x in u["energy"])
            print(f"  closed in {time.perf_counter() - began:.2f} s:", {e: float(f"{val[e]:.6g}") for e in ask}, f"heat and work in, all told: {net:.1e} W")
            return val
        if sv[-1] < 1e-9:
            v = np.linalg.svd(Js)[2][-1]
            print("  SINGULAR: free to move:", {x: round(float(a), 3) for x, a in zip(xs, v) if abs(a) > 1e-6})
            return None
        if sv[-1] < 1e-3:
            print("  nearly singular: an answer would hang on the rounding of", " and ".join(xs))
        dx = -np.linalg.solve(Js, f / rows)
        far = abs(dx[[x.endswith(".P") for x in xs]]).max()  # no pressure moves by more than half of itself
        dx *= 0.5 / far if far > 0.5 else 1.0
        fs.set({x: float(fs.get(x) + s * c) for x, s, c in zip(xs, dx, cols)})
    print("  not closed in", steps)
    return None


def read(rep, e):
    name, v = e.split(".")
    for s in rep["streams"]:
        if s["name"] == name:
            return s[{"P": "P", "T": "T", "h": "H", "F": "molar_flow", "vf": "vapour_fraction"}[v]]
    for u in rep["units"]:
        if u["name"] == name:
            return next(x["rate"] for x in u["energy"] if x["name"] == v)
    raise KeyError(e)


if __name__ == "__main__":
    import cases
    cases.run(close, cut, unit, HEAD)
