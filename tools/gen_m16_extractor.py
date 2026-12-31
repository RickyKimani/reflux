# /// script
# requires-python = ">=3.11"
# dependencies = ["mpmath==1.3.0"]
# ///
"""M16 step 14's references (criterion 7): counter-current extractors.

Seader, Henley and Roper's example 10.5 (3rd edition): benzene taken from n-heptane by
DMF and water at 20 C in five stages, on their NRTL constants. `printed` is what the book
gives, both cases' products and case A's stages. `cases` are the same equations solved at
40 digits by mpmath, by an NRTL and a Newton of this script's own: the book's two, one
stage, eight on a solvent that has been used before, one with some of everything in both
feeds, and one on a feed so rich that its liquids are nearer each other. Each has every stage's two liquids,
and the first how its products move with each flow of the feed's and the solvent's.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m16_extractor.py

writes testdata/m16_extractor.json, in under a minute.
"""
import json
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import mpmath as mp

mp.mp.dps = 40
OUT = Path(__file__).resolve().parents[1] / "testdata" / "m16_extractor.json"
NAMES = ["n-heptane", "benzene", "N,N-dimethylformamide", "water"]
C = len(NAMES)
H, B, D, W = range(C)
# Their NRTL constants as printed: the pair, tau_ij, tau_ji and alpha.
PAIRS = [(D, H, "2.036", "1.910", "0.25"), (W, H, "7.038", "4.806", "0.15"), (B, H, "1.196", "-0.355", "0.30"),
         (W, D, "2.506", "-2.128", "0.253"), (B, D, "-0.240", "0.676", "0.425"), (B, W, "3.639", "5.750", "0.203")]
TAU = [[mp.mpf(0)] * C for _ in range(C)]
G = [[mp.mpf(1)] * C for _ in range(C)]
for i, j, ij, ji, a in PAIRS:
    TAU[i][j], TAU[j][i] = mp.mpf(ij), mp.mpf(ji)
    G[i][j], G[j][i] = mp.exp(-mp.mpf(a) * TAU[i][j]), mp.exp(-mp.mpf(a) * TAU[j][i])

# Example 10.5, in the book's lbmol/h: the products, extract then raffinate, and case A's
# stages, each its extract's flow, the extract's mole fractions and the raffinate's.
PRINTED = {
    "A": {"extract": [29.3, 96.4, 737.5, 249.9], "raffinate": [270.7, 3.6, 12.5, 0.1],
          "stages": [[1113.1, .0263, .0866, .6626, .2245, .7586, .1628, .0777, .0009],
                     [1104.7, .0238, .0545, .6952, .2265, .8326, .1035, .0633, .0006],
                     [1065.6, .0213, .0309, .7131, .2347, .8858, .0606, .0532, .0004],
                     [1042.1, .0198, .0157, .7246, .2399, .9211, .0315, .0471, .0003],
                     [1028.2, .0190, .0062, .7316, .2432, .9438, .0125, .0434, .0003]]},
    "B": {"extract": [5.6, 43.0, 485.8, 499.7], "raffinate": [294.4, 57.0, 14.2, 0.3]},
}
# Each case's name, stages, feed and solvent.
CASES = [
    ("A", 5, [300, 100, 0, 0], [0, 0, 750, 250]),
    ("B", 5, [300, 100, 0, 0], [0, 0, 500, 500]),
    ("one stage", 1, [300, 100, 0, 0], [0, 0, 750, 250]),
    ("a used solvent", 8, [300, 100, 0, 0], [15, 2, 700, 100]),
    ("some of everything", 4, [250, 80, 20, 5], [10, 5, 400, 300]),
    ("a rich feed", 3, [240, 160, 0, 0], [0, 0, 380, 20]),
]


def activities(n):
    """ln(x*gamma) of each component of a liquid of these flows, by NRTL."""
    total = sum(n)
    x = [v / total for v in n]
    s = [sum(x[k] * G[k][i] for k in range(C)) for i in range(C)]
    q = [sum(x[k] * TAU[k][i] * G[k][i] for k in range(C)) for i in range(C)]
    return [mp.log(x[i]) + q[i] / s[i]
            + sum(x[j] * G[i][j] / s[j] * (TAU[i][j] - q[j] / s[j]) for j in range(C)) for i in range(C)]


def slopes_of(n):
    """d ln(x*gamma) by each flow, by a complex step: exact at these digits."""
    h = mp.mpf(10) ** -60
    out = []
    for k in range(C):
        z = [mp.mpc(v) for v in n]
        z[k] += mp.mpc(0, h)
        out.append([v.imag / h for v in activities(z)])
    return [[out[k][i] for k in range(C)] for i in range(C)]


def system(e, r, feed, solvent):
    """The rows: each stage's balances, then its liquids' activities apart; and their matrix."""
    n = len(e)
    size = 2 * n * C
    f, a = mp.matrix(size, 1), mp.matrix(size, size)
    for j in range(n):
        into = r[j - 1] if j else feed
        up = e[j + 1] if j + 1 < n else solvent
        ae, ar = activities(e[j]), activities(r[j])
        se, sr = slopes_of(e[j]), slopes_of(r[j])
        at = 2 * j * C
        for i in range(C):
            f[at + i] = e[j][i] + r[j][i] - into[i] - up[i]
            f[at + C + i] = ae[i] - ar[i]
            a[at + i, at + i] = a[at + i, at + C + i] = 1
            if j:
                a[at + i, at - C + i] = -1
            if j + 1 < n:
                a[at + i, at + 2 * C + i] = -1
            for k in range(C):
                a[at + C + i, at + k], a[at + C + i, at + C + k] = se[i][k], -sr[i][k]
    return f, a


def solve(n, feed, solvent):
    """From nearly all the benzene leaving with the solvent, each flow moving at most fivefold a step."""
    e = [[solvent[i] + (feed[B] * mp.mpf(n - j) / n if i == B else 0) + mp.mpf("0.01") for i in range(C)] for j in range(n)]
    r = [[feed[i] * (mp.mpf(n - 1 - j) / n if i == B else 1) + mp.mpf("0.01") for i in range(C)] for j in range(n)]
    for _ in range(80):
        f, a = system(e, r, feed, solvent)
        if max(abs(v) for v in f) < mp.mpf(10) ** -32:
            return e, r, a
        d = mp.lu_solve(a, -f)
        for j in range(n):
            for i in range(C):
                for x, at in ((e, 2 * j * C + i), (r, (2 * j + 1) * C + i)):
                    x[j][i] *= 1 + max(mp.mpf("-0.8"), min(mp.mpf(4), d[at] / x[j][i]))
    raise SystemExit(f"{n} stages: no answer")


def stationary(z):
    """The least of the tangent plane's distance from the liquid z found from nearly pure trials: below 0, it splits."""
    own = activities(z)
    least = mp.mpf(0)
    for k in range(C):
        w = [mp.mpf("0.97") if i == k else mp.mpf("0.01") for i in range(C)]
        for _ in range(400):
            total = sum(w)
            ln = activities(w)
            new = [mp.exp(own[i] - ln[i]) * w[i] / total for i in range(C)]
            if max(abs(new[i] / w[i] - 1) for i in range(C)) < mp.mpf(10) ** -12:
                break
            w = new
        least = min(least, 1 - sum(w))
    return least


def case_of(given):
    name, n, feed, solvent = given
    floats = lambda rows: [[float(v) for v in row] for row in rows]
    feed, solvent = [mp.mpf(v) for v in feed], [mp.mpf(v) for v in solvent]
    e, r, a = solve(n, feed, solvent)
    apart = min(max(abs(e[j][i] / sum(e[j]) - r[j][i] / sum(r[j])) for i in range(C)) for j in range(n))
    for j in range(n):
        if stationary(r[j]) < mp.mpf(10) ** -10 * -1 or sum(r[j]) <= 0:
            raise SystemExit(f"{name}: stage {j + 1}'s raffinate would split")
    case = {"name": name, "feed": [float(v) for v in feed], "solvent": [float(v) for v in solvent],
            "extract": floats(e), "raffinate": floats(r), "apart": float(apart)}
    if name == "A":
        # The rows hold as a flow fed moves: a*dx = +1 in the balance it enters.
        moves = []
        inverse = a ** -1
        for at in (0, 2 * (n - 1) * C):
            for i in range(C):
                moves.append({"extract": [float(inverse[k, at + i]) for k in range(C)],
                              "raffinate": [float(inverse[(2 * n - 1) * C + k, at + i]) for k in range(C)]})
        case["moves"] = {"feed": moves[:C], "solvent": moves[C:]}
    return case


def main():
    # The longest first, each in a process of its own.
    order = sorted(CASES, key=lambda c: -c[1])
    with ProcessPoolExecutor(4) as pool:
        got = {c["name"]: c for c in pool.map(case_of, order)}
    cases = [got[c[0]] for c in CASES]
    for c in cases:
        print(f"{c['name']}: extract {[round(v, 2) for v in c['extract'][0]]}, raffinate "
              f"{[round(v, 2) for v in c['raffinate'][-1]]}, its liquids at least {c['apart']:.3f} apart")
    OUT.write_bytes((json.dumps({
        "source": "tools/gen_m16_extractor.py: counter-current extractors. printed: Seader, Henley and Roper, "
                  "Separation Process Principles, 3rd edition, example 10.5, lbmol/h, each stage its extract's flow, "
                  "then the extract's and the raffinate's mole fractions. cases: the same NRTL at 40 digits (mpmath "
                  "1.3.0), each stage's flows from the one the feed enters; moves are the products' slopes with each "
                  "flow of the feed and the solvent",
        "components": NAMES,
        "pairs": [{"i": NAMES[i], "j": NAMES[j], "tau_ij": float(ij), "tau_ji": float(ji), "alpha": float(a)}
                  for i, j, ij, ji, a in PAIRS],
        "printed": PRINTED,
        "cases": cases,
    }, indent=1) + "\n").encode("utf-8"))
    print("wrote", OUT)


if __name__ == "__main__":
    main()
