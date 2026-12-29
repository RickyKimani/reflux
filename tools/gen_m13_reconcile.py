# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["numpy==2.1.3", "scipy==1.14.1", "mpmath==1.3.0"]
# ///
"""M13 steps 9 and 10's references (criterion 7): plants' readings, and what
reconciling them should give.

1. chi-squared quantiles, by mpmath at 40 digits.

2. Least squares within bounds. Bard's function and Kowalik and Osborne's (problems
   8 and 15 of More, Garbow and Hillstrom, ACM TOMS 7, 1981) and Rosenbrock's,
   each with bounds that hold none, one or two of its parameters. SciPy finds
   each minimum (trf, tolerances 1e-15), and mpmath polishes it: Newton on the
   gradient of the parameters no bound holds, at 40 digits. Bard's and Kowalik
   and Osborne's free minima are checked against the paper's, 8.21487e-3 and
   3.07505e-4, which checks their data.

3. bypass.toml: n-pentane past a heat exchanger and round it, whose flows are
   straight in its inputs, so every number has a closed form. It's found here
   the way the textbooks have it, from the balances alone and not from the inputs:
   the flows x that make sum((x - y)/sigma)^2 least with A x = b, by Lagrange's
   equations at 50 digits. x is then linear in the readings, x = M y + c, and
   each standard error is the readings' own errors carried through M.

4. pfr.toml: M8's series reactions, whose outlet has a closed form
   (gen_m8_series.py), with the feed's flow and T and the reactor's volume
   free. SciPy's least squares on that closed form, polished by mpmath as above, and the
   covariance (J^T J)^-1 with J by mpmath's derivatives.

5. plant.toml: the reference flowsheet. The readings are drawn about a plant that
   differs from the file. SciPy's least squares, every model evaluation a solve by
   reflux from Python, its derivatives by SciPy's three-point differences. This
   checks the least squares and the statistics, not the flowsheet.

Each reading is drawn with a seed and written to the file to 6 figures, and the
references are of the readings as written.

    v run tools/python.vsh build
    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m13_reconcile.py

writes testdata/m13_reconcile/{bypass,pfr,plant}.toml and testdata/m13_reconcile.json.
"""
import json
import sys
from pathlib import Path

import mpmath as mp
import numpy as np
from scipy import optimize

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "testdata" / "m13_reconcile.json"
FILES = ROOT / "testdata" / "m13_reconcile"
sys.path.insert(0, str(ROOT / "python"))
import reflux  # noqa: E402

mp.mp.dps = 50
R = mp.mpf("1.380649e-23") * mp.mpf("6.02214076e23")


def written(x):
    """A reading to 6 figures, as its file has it."""
    return f"{x:.6g}"


# --- quantiles ---


def chi_squared(p, nu):
    f = lambda x: mp.gammainc(mp.mpf(nu) / 2, 0, x / 2, regularized=True) - p
    lo, hi = mp.mpf(0), mp.mpf(1)
    while f(hi) < 0:
        lo, hi = hi, 2 * hi
    for _ in range(170):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if f(mid) < 0 else (lo, mid)
    return (lo + hi) / 2


def quantiles():
    # Each p is a double, so that the test asks for the same one.
    ps = [1e-6, 0.05, 0.5, 0.95, 0.999] + [0.95 ** (1 / n) for n in (2, 8, 50, 1000)]
    return [{"p": p, "nu": nu, "x": float(chi_squared(mp.mpf(p), nu))} for nu in (1, 2, 3, 5, 10, 31, 200) for p in ps]


# --- least squares within bounds ---

BARD = [0.14, 0.18, 0.22, 0.25, 0.29, 0.32, 0.35, 0.39, 0.37, 0.58, 0.73, 0.96, 1.34, 2.10, 4.39]
KOWALIK_Y = [0.1957, 0.1947, 0.1735, 0.1600, 0.0844, 0.0627, 0.0456, 0.0342, 0.0323, 0.0235, 0.0246]
KOWALIK_U = [4.0, 2.0, 1.0, 0.5, 0.25, 0.167, 0.125, 0.1, 0.0833, 0.0714, 0.0625]


def bard(x):
    return [y - (x[0] + i / ((16 - i) * x[1] + min(i, 16 - i) * x[2])) for i, y in enumerate(BARD, 1)]


def kowalik(x):
    return [y - x[0] * (u * u + u * x[1]) / (u * u + u * x[2] + x[3]) for y, u in zip(KOWALIK_Y, KOWALIK_U)]


def rosenbrock(x):
    return [10 * (x[1] - x[0] * x[0]), 1 - x[0]]


INF = float("inf")
BOUNDED = [
    ("rosenbrock", rosenbrock, [-1.2, 1.0], [-INF, -INF], [0.5, INF]),
    ("rosenbrock", rosenbrock, [-1.2, 1.0], [-2.0, 0.5], [0.6, 2.0]),
    ("rosenbrock", rosenbrock, [-1.2, 1.0], [-1.5, -INF], [2.0, 3.0]),
    ("bard", bard, [1.0, 1.0, 1.0], [-INF] * 3, [INF] * 3),
    ("bard", bard, [1.0, 1.0, 1.0], [0.1, 0.0, 0.0], [2.0, 3.0, 3.0]),
    ("bard", bard, [1.0, 1.0, 1.0], [0.0, 0.0, 0.0], [2.0, 1.05, 2.0]),
    ("bard", bard, [1.0, 1.0, 1.0], [0.09, 0.0, 0.0], [2.0, 3.0, 2.0]),
    ("kowalik", kowalik, [0.25, 0.39, 0.415, 0.39], [0.0] * 4, [1.0] * 4),
    ("kowalik", kowalik, [0.25, 0.39, 0.415, 0.39], [0.0, 0.2, 0.0, 0.0], [1.0] * 4),
    ("kowalik", kowalik, [0.15, 0.39, 0.415, 0.39], [0.0, 0.25, 0.2, 0.0], [0.19, 1.0, 1.0, 1.0]),
]


def polished(residuals, x0, held):
    """Newton at 40 digits on the gradient of 1/2 |r|^2 by the free parameters."""
    free = [k for k in range(len(x0)) if k not in held]
    x0 = [mp.mpf(v) for v in x0]
    if not free:
        return x0

    def cost(*z):
        x = list(x0)
        for k, v in zip(free, z):
            x[k] = v
        return sum(r * r for r in residuals(x)) / 2

    unit = lambda c: tuple(int(c == d) for d in range(len(free)))
    gradient = [lambda *z, c=c: mp.diff(cost, z, unit(c)) for c in range(len(free))]
    z = mp.findroot(gradient if len(free) > 1 else gradient[0], [x0[k] for k in free] if len(free) > 1 else x0[free[0]],
                    tol=mp.mpf(10) ** -50, maxsteps=30)
    z = list(z) if len(free) > 1 else [z]
    x = list(x0)
    for k, v in zip(free, z):
        x[k] = v
    return x


def bounded():
    out = []
    for name, f, start, lower, upper in BOUNDED:
        fit = optimize.least_squares(
            lambda x: np.array([float(r) for r in f(list(x))]), start, bounds=(lower, upper),
            jac="3-point", xtol=1e-15, ftol=1e-15, gtol=1e-15, x_scale="jac", max_nfev=5000,
        )
        # What a bound holds: on it, to 1e-6, with the residuals falling beyond.
        held = {}
        for k, v in enumerate(fit.x):
            for bound, side in ((lower[k], -1), (upper[k], 1)):
                if np.isfinite(bound) and abs(v - bound) < 1e-6 * max(1, abs(bound)) and side * fit.grad[k] < 0:
                    held[k] = side
        at = [lower[k] if held.get(k) == -1 else upper[k] if held.get(k) == 1 else v for k, v in enumerate(fit.x)]
        x = polished(f, at, held)
        # It's a minimum of the bounded problem: inside its bounds, and each held one's
        # gradient outward.
        for k, v in enumerate(x):
            assert lower[k] <= v <= upper[k], (name, k)
            g = mp.diff(lambda t: sum(r * r for r in f(x[:k] + [t] + x[k + 1:])) / 2, x[k])
            assert (held[k] * g < 0) if k in held else abs(g) < mp.mpf(10) ** -30, (name, k, g)
        ssr = sum(r * r for r in f(x))
        assert abs(ssr - 2 * fit.cost) < 1e-9, (name, ssr, 2 * fit.cost)
        out.append({
            "problem": name, "start": start,
            "lower": [None if v == -INF else v for v in lower], "upper": [None if v == INF else v for v in upper],
            "x": [float(v) for v in x], "at": [held.get(k, 0) for k in range(len(x))], "ssr": float(ssr),
        })
    assert abs(out[3]["ssr"] - 8.21487e-3) < 1e-8 and abs(out[7]["ssr"] - 3.07505e-4) < 1e-9
    return out


# --- a file's readings ---


def table(name, readings, vary):
    """[reconcile.NAME], its readings (of, value, unit, error, use)."""
    lines = [f"\n[reconcile.{name}]", "readings = ["]
    for of, value, unit, error, use in readings:
        text = (lambda x: f'"{x} {unit}"') if unit else str
        lines.append(f'    {{ of = "{of}", value = {text(value)}, error = {text(error)}{"" if use else ", use = false"} }},')
    lines += ["]", "vary = ["]
    for v in vary:
        limits = "".join(f', {k} = "{t}"' for k, t in v[1:])
        lines.append(f'    {{ key = "{v[0]}"{limits} }},')
    return "\n".join(lines + ["]", ""])


def write(name, text):
    FILES.mkdir(exist_ok=True)
    (FILES / name).write_bytes(text.encode())


# --- the bypass, straight in its inputs ---

BYPASS = """# n-pentane past a heat exchanger and round it, and what its flow meters read: every
# flow is straight in the two inputs, so every number has a closed form
# (tools/gen_m13_reconcile.py, which writes this file).
format = 10

[components]
names = ["n-pentane"]

[model]
equation = "PR"

[feed.f1]
T = "300 K"
P = "5 bar"
flow = "100 mol/s"
mole_fractions = { n-pentane = 1 }

[unit.split]
type = "splitter"
in = "f1"
out = ["f2", "f3"]
flows = { f2 = "60 mol/s" }

[unit.exchanger]
type = "heater"
in = "f2"
out = "f4"
outlet_T = "320 K"

[unit.bypass]
type = "valve"
in = "f3"
out = "f5"
outlet_P = "4.8 bar"

[unit.mix]
type = "mixer"
in = ["f4", "f5"]
out = "f6"
"""
# The balances, over f1 to f6 and f4's T.
BALANCES = [[1, -1, -1, 0, 0, 0, 0], [0, 1, 0, -1, 0, 0, 0], [0, 0, 1, 0, -1, 0, 0], [0, 0, 0, 1, 1, -1, 0]]
NAMES = ["f1.F", "f2.F", "f3.F", "f4.F", "f5.F", "f6.F", "f4.T"]


def lagrange(readings, rows, rhs):
    """x least in sum(((x - y)/s)^2) over the readings used, with rows x = rhs; the
    sum; and each reading's standard errors: its reconciled value's, and its
    difference's, by carrying the readings' errors through x = M y + c."""
    n, c = len(NAMES), len(rows)
    k = mp.zeros(n + c)
    for of, _, _, error, use in readings:
        if use:
            i = NAMES.index(of)
            k[i, i] += 1 / mp.mpf(error) ** 2
    for q, row in enumerate(rows):
        for i, v in enumerate(row):
            k[n + q, i] = k[i, n + q] = v
    inverse = k ** -1
    used = [r for r in readings if r[4]]
    m = mp.zeros(n, len(used))  # M, a column for each reading used
    for col, (of, _, _, error, _) in enumerate(used):
        for i in range(n):
            m[i, col] = inverse[i, NAMES.index(of)] / mp.mpf(error) ** 2
    x = [sum(m[i, col] * mp.mpf(r[1]) for col, r in enumerate(used))
         + sum(inverse[i, n + q] * rhs[q] for q in range(c)) for i in range(n)]
    rows_out, total = [], mp.mpf(0)
    for r in readings:
        i, sigma, y = NAMES.index(r[0]), mp.mpf(r[3]), mp.mpf(r[1])
        value_var = sum((m[i, col] * mp.mpf(u[3])) ** 2 for col, u in enumerate(used))
        own = used.index(r) if r[4] else -1
        off_var = sum(((m[i, col] - (col == own)) * mp.mpf(u[3])) ** 2 for col, u in enumerate(used))
        if own < 0:
            off_var += sigma ** 2
        if r[4]:
            total += ((x[i] - y) / sigma) ** 2
        checked = off_var > mp.mpf(10) ** -20
        rows_out.append({
            "reconciled": float(x[i]), "standard_error": float(mp.sqrt(value_var)),
            "check": float(off_var / sigma ** 2) if r[4] else 1.0,
            "off": float((x[i] - y) / mp.sqrt(off_var)) if checked else None,
        })
    return x, total, rows_out


def bypass():
    rng = np.random.default_rng(20261228)
    truth = [102.0, 63.0, 39.0, 63.0, 39.0, 102.0, 321.0]
    sigma = [1.5, 0.8, 0.5, 1.0, 0.7, 1.2, 0.5]
    units = ["mol/s"] * 6 + ["K"]
    y = [float(written(t + s * z)) for t, s, z in zip(truth, sigma, rng.normal(size=7))]

    def readings(names, wrong=None, out=None):
        return [(n, float(written(y[NAMES.index(n)] + (wrong[1] if wrong and wrong[0] == n else 0))),
                 units[NAMES.index(n)], sigma[NAMES.index(n)], n != out) for n in names]

    six = NAMES[:6]
    feed, side = ("feed.f1.flow",), ("unit.split.flows.f2",)
    high = ("f3.F", 5.0)  # ten of its errors
    cases = {
        # name: readings, vary, the rows a limit or an input not free adds
        "all": (readings(six), [feed, side], [], []),
        "wrong": (readings(six, high), [feed, side], [], []),
        "left_out": (readings(six, high, "f3.F"), [feed, side], [], []),
        "at_a_limit": (readings(six), [(*feed, ("most", "100.5 mol/s")), (*side, ("least", "10 mol/s"))],
                       [[1, 0, 0, 0, 0, 0, 0]], [mp.mpf("100.5")]),
        # One balance checks three readings, so the test can't tell which is wrong.
        "one_balance": (readings(NAMES[:3], high), [feed, side], [], []),
        # Only f4's thermometer says what the exchanger's T is.
        "unchecked_reading": (readings(NAMES), [feed, side, ("unit.exchanger.outlet_T",)], [], []),
        "just_enough": (readings(NAMES[:2]), [feed, side], [], []),
    }
    text, out = BYPASS, []
    for name, (rs, vary, rows, rhs) in cases.items():
        text += table(name, rs, vary)
        if len(vary) == 2 and any(r[0] == "f4.T" for r in rs):
            raise ValueError(name)
        # An input not free fixes nothing the readings see but in f4's T.
        fixed = [] if len(vary) == 3 else [[0, 0, 0, 0, 0, 0, 1]]
        x, total, found = lagrange(rs, BALANCES + rows + fixed, [mp.mpf(0)] * 4 + rhs + [mp.mpf(320)] * len(fixed))
        used = sum(r[4] for r in rs)
        dof = used - (len(vary) - len(rows))
        tested = sum(1 for r, f in zip(rs, found) if r[4] and f["off"] is not None)
        out.append({
            "name": name, "sum": float(total), "dof": dof,
            "limit": float(chi_squared(mp.mpf("0.95"), dof)) if dof else None,
            "each": float(mp.sqrt(chi_squared(mp.mpf("0.95") ** (mp.mpf(1) / tested), 1))) if tested else None,
            "inputs": [float(v) for v in ([x[0], x[1]] + ([x[6]] if len(vary) == 3 else []))],
            "readings": found,
        })
    # What reflux must refuse, and why: main_test.v and study/reconcile_test.v.
    text += table("no_say", readings(NAMES[:3]), [feed, side, ("unit.exchanger.outlet_T",)])
    text += table("alike", [readings(["f3.F"])[0], readings(["f5.F"])[0]], [feed, side])
    text += table("too_few", readings(NAMES[:3], None, "f3.F")[1:], [feed, side])
    write("bypass.toml", text)
    return out


# --- the reactor, by its closed form ---

PFR = """# M8's series reactions in a PFR (testdata/flowsheets/series.toml), and what its
# instruments read. The outlet has a closed form (tools/gen_m13_reconcile.py, which
# writes this file).
format = 10

[components]
names = ["n-pentane", "isopentane", "neopentane"]

[model]
equation = "PR"

[feed.f]
T = "400 K"
P = "1 bar"
flow = "1 mol/s"
mole_fractions = { n-pentane = 1, isopentane = 0, neopentane = 0 }

[reaction.first]
equation = "n-pentane = isopentane"
law = "power_law"
k = { A = "70 mol/(m^3*s*Pa)", Ea = "50 kJ/mol" }
orders = { n-pentane = 1 }
K = "none"
per = "volume"

[reaction.second]
equation = "isopentane = neopentane"
law = "power_law"
k = { A = "0.09 mol/(m^3*s*Pa)", Ea = "30 kJ/mol" }
orders = { isopentane = 1 }
K = "none"
per = "volume"

[unit.tube]
type = "pfr"
in = "f"
out = "product"
volume = "1 m^3"
rtol = 1e-12
"""


def reactor(x):
    """The readings' values at (feed flow, feed T, volume): gen_m8_series.py's."""
    flow, t, v = (mp.mpf(q) for q in x)
    k1 = 70 * mp.exp(-50000 / (R * t)) * 100000 / flow
    k2 = mp.mpf("0.09") * mp.exp(-30000 / (R * t)) * 100000 / flow
    a = flow * mp.exp(-k1 * v)
    b = flow * k1 / (k2 - k1) * (mp.exp(-k1 * v) - mp.exp(-k2 * v))
    return [flow, t, a, b, flow - a - b]


def judged(model, x, readings, free):
    """The statistics of a minimum x, by mpmath's derivatives of model."""
    n = len(x)
    sigma = [mp.mpf(r[3]) for r in readings]
    at = model(x)
    j = mp.zeros(len(readings), n)
    for k in range(n):
        for i in range(len(readings)):
            j[i, k] = mp.diff(lambda t: model(x[:k] + [t] + x[k + 1:])[i], x[k]) / sigma[i]
    used = [i for i, r in enumerate(readings) if r[4]]
    normal = mp.zeros(n)
    for a in range(n):
        for b in range(n):
            normal[a, b] = sum(j[i, a] * j[i, b] for i in used)
    cov = normal ** -1
    rows = []
    for i, r in enumerate(readings):
        h = sum(j[i, a] * cov[a, b] * j[i, b] for a in range(n) for b in range(n))
        left = 1 - h if r[4] else 1 + h
        rows.append({
            "reconciled": float(at[i]), "standard_error": float(sigma[i] * mp.sqrt(h)),
            "check": float(left) if r[4] else 1.0,
            "off": float((at[i] - mp.mpf(r[1])) / sigma[i] / mp.sqrt(left)),
        })
    return {
        "sum": float(sum(((at[i] - mp.mpf(readings[i][1])) / sigma[i]) ** 2 for i in used)),
        "dof": len(used) - n, "inputs": [float(v) for v in x],
        "standard_errors": [float(mp.sqrt(cov[k, k])) for k in range(n)], "readings": rows,
    }


def pfr():
    rng = np.random.default_rng(13)
    of = ["f.F", "f.T", "product.n['n-pentane']", "product.n[isopentane]", "product.n[neopentane]"]
    units, sigma = ["mol/s", "K", "mol/s", "mol/s", "mol/s"], [0.02, 1.0, 0.01, 0.01, 0.005]
    truth = [float(v) for v in reactor([1.04, 404.0, 0.9])]
    y = [float(written(t + s * z)) for t, s, z in zip(truth, sigma, rng.normal(size=5))]
    readings = [(o, v, u, s, True) for o, v, u, s in zip(of, y, units, sigma)]
    # Leaving one out leaves four for three inputs.
    out, text = [], PFR
    vary = [("feed.f.flow",), ("feed.f.T",), ("unit.tube.volume",)]
    for name, left in (("all", None), ("without_neopentane", 4)):
        rs = [r[:4] + (i != left,) for i, r in enumerate(readings)]
        text += table(name, rs, vary)
        residuals = lambda x: [(v - mp.mpf(r[1])) / mp.mpf(r[3]) for v, r in zip(reactor(x), rs) if r[4]]
        fit = optimize.least_squares(lambda x: np.array([float(q) for q in residuals(x)]), [1.0, 400.0, 1.0],
                                     x_scale="jac", jac="3-point", xtol=1e-15, ftol=1e-15, gtol=1e-15)
        x = polished(residuals, fit.x, {})
        assert all(abs(a - b) < 1e-7 * abs(a) for a, b in zip(x, fit.x)), (x, fit.x)
        out.append({"name": name, **judged(reactor, x, rs, None)})
    write("pfr.toml", text)
    return out


# --- the reference flowsheet, by reflux from Python ---

PLANT = """# The reference flowsheet, and what a plant's instruments read, drawn at random about
# one whose feed is 103 mol/s, its cooler at 231.5 K and its valve at 5.2 bar
# (tools/gen_m13_reconcile.py, which writes this file). On monday they agree. On
# tuesday the recycle's meter reads 6.5 of its errors high, and on wednesday it's left
# out.
format = 10

"""
MEASURED = [
    ("feed.F", "mol/s", 1.5, lambda s: s["feed"].F),
    ("gas.F", "mol/s", 1.0, lambda s: s["gas"].F),
    ("recycle.F", "mol/s", 0.6, lambda s: s["recycle"].F),
    ("'flash gas'.F", "mol/s", 0.15, lambda s: s["flash gas"].F),
    ("product.F", "mol/s", 0.4, lambda s: s["product"].F),
    ("cold.T", "K", 0.5, lambda s: s["cold"].T),
    ("product.T", "K", 0.5, lambda s: s["product"].T),
    ("gas.y[CH4]", "", 0.004, lambda s: s["gas"].molar_flows[0] / s["gas"].F),
]
FREE = ["feed.feed.flow", "unit.cooler.outlet_T", "unit.valve.outlet_P"]


def plant():
    source = ROOT / "testdata/flowsheets/reference.toml"
    text = source.read_text(encoding="utf-8")
    text = text[text.index("[components]"):]
    # Solved to 1e-12, as a reconciliation is, so that SciPy's differences are good.
    fs = reflux.read_text("format = 1\n" + text.replace('method = "wegstein"', 'method = "wegstein"\ntol = 1e-12'))

    def model(x):
        fs.set({k: float(v) for k, v in zip(FREE, x)})
        s = fs.solve(report=False).streams
        return np.array([m[3](s) for m in MEASURED])

    rng = np.random.default_rng(4)
    sigma = np.array([m[2] for m in MEASURED])
    y = model([103.0, 231.5, 5.2e5]) + rng.normal(size=len(sigma)) * sigma
    high = y + 6.5 * sigma * (np.arange(len(sigma)) == 2)
    text = PLANT + text
    out = []
    start = np.array([100.0, 230.0, 5e5])
    for name, values, left in (("monday", y, None), ("tuesday", high, None), ("wednesday", high, 2)):
        rs = [(m[0], float(written(v)), m[1], m[2], i != left) for i, (m, v) in enumerate(zip(MEASURED, values))]
        text += table(name, rs, [(k,) for k in FREE])
        yy, use = np.array([r[1] for r in rs]), np.array([r[4] for r in rs])
        fit = optimize.least_squares(lambda x: ((model(x) - yy) / sigma)[use], start, x_scale=start,
                                     jac="3-point", diff_step=1e-4, xtol=1e-13, ftol=1e-15, gtol=1e-15)
        at = model(fit.x)
        j = np.array([(model(fit.x + d) - model(fit.x - d)) / (2 * d.sum()) for d in np.diag(1e-4 * start)]).T / sigma[:, None]
        cov = np.linalg.inv(j[use].T @ j[use])
        h = np.einsum("ij,jk,ik->i", j, cov, j)
        off = (at - yy) / sigma / np.sqrt(np.where(use, 1 - h, 1 + h))
        out.append({
            "name": name, "sum": float(2 * fit.cost), "dof": int(use.sum()) - 3,
            "inputs": [float(v) for v in fit.x], "standard_errors": [float(v) for v in np.sqrt(np.diag(cov))],
            "readings": [{"reconciled": float(a), "standard_error": float(s * np.sqrt(q)),
                          "check": float(1 - q) if u else 1.0, "off": float(o)}
                         for a, s, q, u, o in zip(at, sigma, h, use, off)],
            "solves": int(fit.nfev),
        })
    write("plant.toml", text)
    return out


def main():
    out = {
        "source": "tools/gen_m13_reconcile.py: mpmath 1.3.0, SciPy 1.14.1, NumPy 2.1.3, and reflux from Python for plant",
        "quantiles": quantiles(), "bounded": bounded(), "bypass": bypass(), "pfr": pfr(), "plant": plant(),
    }
    OUT.write_bytes((json.dumps(out, indent=1) + "\n").encode())
    for key in ("bypass", "pfr", "plant"):
        for case in out[key]:
            print(key, case["name"], f"sum {case['sum']:.4f} on {case['dof']}", [round(r["off"], 2) if r["off"] is not None else None for r in case["readings"]])


if __name__ == "__main__":
    main()
