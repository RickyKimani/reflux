# /// script
# requires-python = ">=3.11"
# dependencies = ["mpmath==1.3.0"]
# ///
"""M7 step 1's reference (criterion 1): the shortcut column's formulas on
given relative volatilities, at 40 digits.

For each case, from α's, the feed's flows, q, the keys and their distillate
flows:
- Fenske's N_min = ln[(d_LK/b_LK)(b_HK/d_HK)]/ln α_LK,HK, and each
  component's split at total reflux, d_i = f_i r/(1 + r), b_i = f_i/(1 + r),
  r = (d_HK/b_HK)(α_i/α_HK)^N_min;
- Underwood's minimum reflux: the roots θ of Σ α_i z_i/(α_i − θ) = 1 − q
  between adjacent α's of the components that distribute, and V_min and
  the distributing non-keys' d_i from Σ α_i d_i/(α_i − θ_k) = V_min; the
  keys and anything between them distribute, and the next non-key out on
  each side is kept while its d_i lies strictly between 0 and f_i (lighter
  side first, then heavier), as columns/shortcut.v does;
- R = factor·R_min (or R given), X = (R − R_min)/(R + 1), Molokanov et al.'s
  Y = 1 − exp[(1 + 54.4X)/(11 + 117.2X)(X − 1)/√X], N = (N_min + Y)/(1 − Y);
- Kirkbride's N_R/N_S = [(z_HK/z_LK)(x_LK,B/x_HK,D)²(B/D)]^0.206 on the
  total-reflux split, N_R = N·ratio/(1 + ratio).

Every input is read from its double exactly (mp.mpf(float)), so the V test
feeds the same numbers.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m7_fug.py

writes testdata/m7_fug.json.
"""
import json
from pathlib import Path

import mpmath as mp

mp.mp.dps = 40

CASES = [
    # Wankat, Separation Process Engineering, 3rd ed., Examples 7-1 to 7-3:
    # benzene, toluene (LK), cumene (HK), a saturated-vapour feed, L/D = 2.
    dict(name="wankat", alpha=[2.25, 1.0, 0.21], feed=[40.0, 30.0, 30.0], q=0.0, lk=1, hk=2,
         d_lk=28.5, d_hk=1.5, reflux_ratio=2.0),
    # Seader, Henley and Roper, 3rd ed., Examples 9.5 to 9.7's debutanizer:
    # its α's at 180 °F and feed mole fractions over 876.3 lbmol/h.
    dict(name="seader", alpha=[2.43, 1.93, 1.00, 0.765, 0.362, 0.164, 0.0720, 0.0362],
         feed=[0.0137 * 876.3, 0.5113 * 876.3, 0.0411 * 876.3, 0.0171 * 876.3, 0.0262 * 876.3,
               0.0446 * 876.3, 0.3106 * 876.3, 0.0354 * 876.3],
         q=0.8666, lk=1, hk=2, d_lk=442.0, d_hk=13.0, reflux_factor=1.3),
    dict(name="binary", alpha=[2.5, 1.0], feed=[50.0, 50.0], q=1.0, lk=0, hk=1, d_lk=49.0,
         d_hk=1.0, reflux_factor=1.25),
    # A sandwich component between non-adjacent keys.
    dict(name="sandwich", alpha=[4.0, 2.0, 1.5, 1.0], feed=[10.0, 30.0, 20.0, 40.0], q=0.5,
         lk=1, hk=3, d_lk=29.7, d_hk=0.4, reflux_factor=1.2),
    dict(name="superheated", alpha=[3.2, 2.1, 1.0, 0.55, 0.2], feed=[5.0, 25.0, 30.0, 25.0, 15.0],
         q=-0.3, lk=1, hk=2, d_lk=24.5, d_hk=0.6, reflux_factor=1.5),
    dict(name="subcooled", alpha=[3.2, 2.1, 1.0, 0.55, 0.2], feed=[5.0, 25.0, 30.0, 25.0, 15.0],
         q=1.2, lk=1, hk=2, d_lk=24.5, d_hk=0.6, reflux_factor=1.5),
    # Loosely split keys: two light non-keys and a heavy one distribute.
    dict(name="both_sides", alpha=[2.0, 1.6, 1.3, 1.0, 0.8, 0.5], feed=[10.0] * 6, q=0.5, lk=2,
         hk=3, d_lk=5.5, d_hk=3.0, reflux_factor=1.4),
    # Traces of a very light and a very heavy component.
    dict(name="trace", alpha=[8.0, 2.0, 1.0, 0.05], feed=[1e-6, 50.0, 50.0, 1e-6], q=1.0, lk=1,
         hk=2, d_lk=49.5, d_hk=0.5, reflux_factor=1.3),
]


def m(x):
    return mp.mpf(float(x))


def fenske(alpha, lk, hk, d_lk, b_lk, d_hk, b_hk):
    return mp.log((d_lk / b_lk) * (b_hk / d_hk)) / mp.log(alpha[lk] / alpha[hk])


def total_reflux(alpha, feed, hk, d_hk, b_hk, n_min):
    d, b = [], []
    for i, f in enumerate(feed):
        r = d_hk / b_hk * (alpha[i] / alpha[hk]) ** n_min
        d.append(f * r / (1 + r))
        b.append(f / (1 + r))
    return d, b


def g(alpha, z, q, theta):
    return sum(a * zi / (a - theta) for a, zi in zip(alpha, z)) - (1 - q)


def root(alpha, z, q, lo, hi):
    a = (lo + hi) / 2
    while g(alpha, z, q, a) >= 0:
        a = lo + (a - lo) / 2
    b = (lo + hi) / 2
    while g(alpha, z, q, b) <= 0:
        b = hi - (hi - b) / 2
    for _ in range(400):
        mid = (a + b) / 2
        if g(alpha, z, q, mid) < 0:
            a = mid
        else:
            b = mid
        if b - a < mp.mpf(10) ** -45 * abs(b):
            break
    return (a + b) / 2


def underwood_set(alpha, feed, z, q, order, first, last, lk, hk, d_lk, d_hk):
    d = [mp.mpf(0)] * len(feed)
    unknown = []
    for k, i in enumerate(order):
        if k < first:
            d[i] = feed[i]
        elif k > last:
            d[i] = mp.mpf(0)
        elif i == lk:
            d[i] = d_lk
        elif i == hk:
            d[i] = d_hk
        else:
            unknown.append(i)
    roots = [root(alpha, z, q, alpha[order[k + 1]], alpha[order[k]]) for k in range(first, last)]
    n = len(roots)
    a = mp.matrix(n, n)
    rhs = mp.matrix(n, 1)
    for r, th in enumerate(roots):
        a[r, 0] = -1
        for c, j in enumerate(unknown):
            a[r, 1 + c] = alpha[j] / (alpha[j] - th)
        rhs[r] = -sum(alpha[i] * d[i] / (alpha[i] - th) for i in order if i not in unknown)
    x = mp.lu_solve(a, rhs)
    for c, j in enumerate(unknown):
        d[j] = x[1 + c]
    v = x[0]
    dt = sum(d)
    return dict(roots=roots, distributing=order[first:last + 1], d=d, d_total=dt, v_min=v,
                r_min=v / dt - 1)


def underwood(alpha, feed, q, lk, hk, d_lk, d_hk):
    ftot = sum(feed)
    z = [f / ftot for f in feed]
    order = sorted([i for i in range(len(feed)) if feed[i] > 0], key=lambda i: -alpha[i])
    first, last = order.index(lk), order.index(hk)
    best = underwood_set(alpha, feed, z, q, order, first, last, lk, hk, d_lk, d_hk)
    while first > 0:
        t = underwood_set(alpha, feed, z, q, order, first - 1, last, lk, hk, d_lk, d_hk)
        i = order[first - 1]
        if 0 < t["d"][i] < feed[i]:
            best, first = t, first - 1
        else:
            break
    while last < len(order) - 1:
        t = underwood_set(alpha, feed, z, q, order, first, last + 1, lk, hk, d_lk, d_hk)
        i = order[last + 1]
        if 0 < t["d"][i] < feed[i]:
            best, last = t, last + 1
        else:
            break
    return best


def molokanov(x):
    return 1 - mp.exp((1 + mp.mpf("54.4") * x) / (11 + mp.mpf("117.2") * x) * (x - 1) / mp.sqrt(x))


def case(c):
    alpha = [m(a) for a in c["alpha"]]
    feed = [m(f) for f in c["feed"]]
    q = m(c["q"])
    lk, hk = c["lk"], c["hk"]
    d_lk, d_hk = m(c["d_lk"]), m(c["d_hk"])
    b_lk, b_hk = feed[lk] - d_lk, feed[hk] - d_hk
    n_min = fenske(alpha, lk, hk, d_lk, b_lk, d_hk, b_hk)
    d, b = total_reflux(alpha, feed, hk, d_hk, b_hk, n_min)
    uw = underwood(alpha, feed, q, lk, hk, d_lk, d_hk)
    # Each root solves the first equation, and each lies between its α's.
    ftot = sum(feed)
    z = [f / ftot for f in feed]
    for th in uw["roots"]:
        assert abs(g(alpha, z, q, th)) < mp.mpf(10) ** -30
    r = m(c["reflux_ratio"]) if "reflux_ratio" in c else m(c["reflux_factor"]) * uw["r_min"]
    x = (r - uw["r_min"]) / (r + 1)
    y = molokanov(x)
    n = (n_min + y) / (1 - y)
    dt, bt = sum(d), sum(b)
    ratio = (z[hk] / z[lk] * (b[lk] / bt / (d[hk] / dt)) ** 2 * (bt / dt)) ** mp.mpf("0.206")
    n_rect = n * ratio / (1 + ratio)
    f = lambda v: [float(t) for t in v]  # noqa: E731
    return dict(
        name=c["name"], alpha=c["alpha"], feed=c["feed"], q=c["q"], lk=lk, hk=hk, d_lk=c["d_lk"],
        d_hk=c["d_hk"], reflux_factor=c.get("reflux_factor", 0.0),
        reflux_ratio=c.get("reflux_ratio", 0.0),
        n_min=float(n_min), d_total_reflux=f(d), b_total_reflux=f(b),
        roots=f(uw["roots"]), distributing=uw["distributing"], d_min=f(uw["d"]),
        d_total_min=float(uw["d_total"]), v_min=float(uw["v_min"]), r_min=float(uw["r_min"]),
        r=float(r), x=float(x), y=float(y), n=float(n), kirkbride=float(ratio),
        n_rect=float(n_rect), n_strip=float(n - n_rect),
    )


def main():
    out = {
        "provenance": "tools/gen_m7_fug.py: mpmath 1.3.0 at 40 digits; Fenske, Underwood "
        "(the distributing non-keys found outward from the keys), Molokanov et al.'s fit of "
        "Gilliland and Kirkbride on given relative volatilities; the wankat and seader cases "
        "take the α's those books print (Wankat 3rd ed. Examples 7-1 to 7-3; Seader, Henley "
        "and Roper 3rd ed. Examples 9.5 to 9.7)",
        "cases": [case(c) for c in CASES],
    }
    path = Path(__file__).resolve().parent.parent / "testdata" / "m7_fug.json"
    path.write_bytes((json.dumps(out, indent=1) + "\n").encode())
    for c in out["cases"]:
        print(f"{c['name']:12s} N_min {c['n_min']:.6f} R_min {c['r_min']:.6f} roots {c['roots']} "
              f"distributing {c['distributing']} N {c['n']:.6f} N_R {c['n_rect']:.6f}")
    print(f"wrote {path}")


if __name__ == "__main__":
    main()
