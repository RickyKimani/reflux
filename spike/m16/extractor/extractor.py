# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy==2.2.6"]
# ///
"""M16 step 0: a counter-current extractor by Newton, and what start it needs (D14).

Seader, Henley and Roper's example 10.5: benzene from n-heptane by DMF and
water at 20 C, five stages, their NRTL constants. The feed enters stage 1
and the solvent the last; the extract leaves stage 1. The unknowns are each
stage's flows in both liquids, e and r; the equations each component's
balance and its equal activities. Derivatives by complex step, so exact.

    uv run spike/m16/extractor/extractor.py
"""
import sys
import time

import numpy as np

sys.stdout.reconfigure(encoding="utf-8")
H, B, D, W = range(4)
NAMES = ["n-heptane", "benzene", "DMF", "water"]
TAU, ALPHA = np.zeros((4, 4)), np.zeros((4, 4))
for i, j, tij, tji, a in [(D, H, 2.036, 1.910, 0.25), (W, H, 7.038, 4.806, 0.15), (B, H, 1.196, -0.355, 0.30),
                          (W, D, 2.506, -2.128, 0.253), (B, D, -0.240, 0.676, 0.425), (B, W, 3.639, 5.750, 0.203)]:
    TAU[i, j], TAU[j, i], ALPHA[i, j], ALPHA[j, i] = tij, tji, a, a
G = np.exp(-ALPHA * TAU)


def ln_gamma(x):
    s, c = x @ G, x @ (TAU * G)
    return c / s + (G * TAU) @ (x / s) - G @ (x * c / s**2)


def activities(n):
    x = n / n.sum()
    return np.log(x) + ln_gamma(x)


def jac(f, n):
    """d f / d n by complex step."""
    out = np.empty((len(n), len(n)))
    for k in range(len(n)):
        z = n.astype(complex)
        z[k] += 1e-30j * n[k]
        out[:, k] = f(z).imag / (1e-30 * n[k])
    return out


def flash(z, e=None):
    """Two liquids of z at T, or None where it's stable as one. From nearly
    pure ends by substitution, then Newton."""
    zt = z / z.sum()
    best = None
    for a, b in ((D, H), (W, H), (W, B)):
        ka, kb = np.full(4, 0.02), np.full(4, 0.02)
        ka[a], kb[b] = 0.94, 0.94
        k = np.exp(ln_gamma(kb) - ln_gamma(ka))
        for _ in range(500):
            if (zt * k).sum() <= 1 or (zt / k).sum() <= 1:
                break
            lo, hi, m = 0.0, 1.0, 0.5
            for _ in range(50):
                u = (k - 1) / (1 + m * (k - 1))
                f = (zt * u).sum()
                lo, hi = (m, hi) if f > 0 else (lo, m)
                new = m + f / (zt * u * u).sum()
                new = new if lo < new < hi else (lo + hi) / 2
                if abs(new - m) < 1e-15:
                    break
                m = new
            lo = m
            xb = zt / (1 + lo * (k - 1))
            xa = k * xb
            new = np.exp(ln_gamma(xb / xb.sum()) - ln_gamma(xa / xa.sum()))
            done = abs(np.log(new / k)).max() < 1e-9
            k = new
            if done:
                break
        else:
            continue
        if (zt * k).sum() > 1 and (zt / k).sum() > 1 and abs(np.log(k)).max() > 1e-3:
            g = (lo * xa * (np.log(xa) + ln_gamma(xa / xa.sum()))).sum() + ((1 - lo) * xb * (np.log(xb) + ln_gamma(xb / xb.sum()))).sum()
            if best is None or g < best[0] - 1e-12:
                best = (g, z.sum() * lo * xa, z.sum() * (1 - lo) * xb)
    if best is None:
        return None
    _, p, q = best
    return (p, q) if p[D] / p.sum() > q[D] / q.sum() else (q, p)  # the extract first: more solvent


def residual(e, r, feed, solvent):
    n = len(e)
    up = np.vstack([e[1:], solvent])     # what rises into each stage
    down = np.vstack([feed, r[:-1]])     # what falls into it
    m = e + r - up - down
    q = np.array([activities(e[j]) - activities(r[j]) for j in range(n)])
    return m, q


def newton(e, r, feed, solvent, limit=60, show=False):
    n, c = e.shape
    e, r = np.maximum(e, 1e-12), np.maximum(r, 1e-12)
    scale = feed.sum() + solvent.sum()
    for it in range(limit):
        m, q = residual(e, r, feed, solvent)
        size = max(abs(m).max() / scale, abs(q).max())
        if show:
            print(f"    {it:2d}  {abs(m).max():.2e}  {abs(q).max():.2e}")
        if size < 1e-12:
            return e, r, it
        a = np.zeros((2 * n * c, 2 * n * c))
        for j in range(n):
            je, jr, mb, eq = 2 * j * c, (2 * j + 1) * c, 2 * j * c, (2 * j + 1) * c
            a[mb:mb + c, je:je + c] = a[mb:mb + c, jr:jr + c] = np.eye(c)
            if j + 1 < n:
                a[mb:mb + c, je + 2 * c:je + 3 * c] = -np.eye(c)
            if j:
                a[mb:mb + c, jr - 2 * c:jr - c] = -np.eye(c)
            a[eq:eq + c, je:je + c], a[eq:eq + c, jr:jr + c] = jac(activities, e[j]), -jac(activities, r[j])
        b = -np.hstack([np.hstack([m[j], q[j]]) for j in range(n)])
        try:
            d = np.linalg.solve(a, b).reshape(n, 2, c)
        except np.linalg.LinAlgError:
            return "singular"
        # each flow moves by no more than a factor of 5, as M7's columns do it
        for x, dx in ((e, d[:, 0]), (r, d[:, 1])):
            step = np.clip(dx / x, -0.8, 4.0)
            x *= 1 + step
        if not np.isfinite(e).all() or not np.isfinite(r).all():
            return "overflow"
    return "no convergence"


def judge(got):
    if isinstance(got, str):
        return got
    e, r, it = got
    gap = min(abs(np.log((e[j] / e[j].sum()) / (r[j] / r[j].sum()))).max() for j in range(len(e)))
    return f"{it} iterations" if gap > 1e-3 else "trivial: a stage with two liquids alike"


# --- starts ---------------------------------------------------------------


def book(n, feed, solvent):
    """Seader's: a perfect separation, linear between the ends."""
    e, r = np.zeros((n, 4)), np.zeros((n, 4))
    for j in range(n):
        e[j] = solvent
        e[j, B] = feed[B] * (n - j) / n
        r[j] = feed
        r[j, B] = feed[B] * (n - 1 - j) / n
    return e + 1e-6, r + 1e-6


def total_flash(n, feed, solvent):
    """Every stage the two liquids of the feed and the solvent together."""
    got = flash(feed + solvent)
    return None if got is None else (np.tile(got[0], (n, 1)), np.tile(got[1], (n, 1)))


STARTS = {"the book's": book, "total flash": total_flash}
FEED = np.array([300.0, 100.0, 0.0, 0.0]) + 1e-9
CASES = {"A": np.array([0, 0, 750.0, 250.0]) + 1e-9, "B": np.array([0, 0, 500.0, 500.0]) + 1e-9}
PRINTED = {"A": ([29.3, 96.4, 737.5, 249.9], [270.7, 3.6, 12.5, 0.1]), "B": ([5.6, 43.0, 485.8, 499.7], [294.4, 57.0, 14.2, 0.3])}
TABLE_A = [(1113.1, .0263, .0866, .6626, .2245, .7586, .1628, .0777, .0009), (1104.7, .0238, .0545, .6952, .2265, .8326, .1035, .0633, .0006),
           (1065.6, .0213, .0309, .7131, .2347, .8858, .0606, .0532, .0004), (1042.1, .0198, .0157, .7246, .2399, .9211, .0315, .0471, .0003),
           (1028.2, .0190, .0062, .7316, .2432, .9438, .0125, .0434, .0003)]


def main():
    for case, solvent in CASES.items():
        print(f"Case {case}: extract and raffinate, against the book's")
        for name, start in STARTS.items():
            print(f"  from {name}: {judge(newton(*start(5, FEED, solvent), FEED, solvent))}")
        e, r, _ = newton(*book(5, FEED, solvent), FEED, solvent)
        print("   ", np.round(e[0], 2), np.round(r[-1], 2))
        print("   ", PRINTED[case][0], PRINTED[case][1])
        m, q = residual(e, r, FEED, solvent)
        print(f"    balances {abs(m).max():.1e} lbmol/h, ln activities {abs(q).max():.1e}")
        for j in range(5):
            again = flash(e[j] + r[j])
            off = max(abs(again[0] / e[j] - 1).max(), abs(again[1] / r[j] - 1).max())
            row = np.hstack([e[j].sum(), e[j] / e[j].sum(), r[j] / r[j].sum()])
            tail = f"  book off by {abs(row[1:] - TABLE_A[j][1:]).max():.4f} in x, {row[0]-TABLE_A[j][0]:+.1f} in V" if case == "A" else ""
            print(f"    stage {j+1}: {row[0]:7.1f}", *[f"{v:.4f}" for v in row[1:]], f" its own flash agrees to {off:.0e}{tail}")
    print("\nHow each start does, over solvents and stages (benzene 5 to 60% of the feed)")
    grid = [(n, s, w, b) for n in (1, 5, 20) for s in (300.0, 1000.0, 4000.0) for w in (0.0, 0.05, 0.25, 0.5) for b in (0.05, 0.25, 0.6)]
    tally = {k: {} for k in STARTS}
    single = []
    began = time.perf_counter()
    for n, s, w, b in grid:
        feed, solvent = np.array([400 * (1 - b), 400 * b, 0, 0]) + 1e-9, np.array([0, 0, s * (1 - w), s * w]) + 1e-9
        answers = {}
        for k, start in STARTS.items():
            st = start(n, feed, solvent)
            got = newton(*st, feed, solvent, limit=40) if st else "no start: the total is one liquid"
            key = "solved" if "iterations" in judge(got) else judge(got)
            if key == "solved":
                answers[k] = got[0][0]
            tally[k][key] = tally[k].get(key, 0) + 1
        if len(answers) > 1 and max(abs(np.log(a / next(iter(answers.values())))).max() for a in answers.values()) > 1e-6:
            print("  two answers:", n, s, w, b)
        if not answers:
            single.append((n, s, w, b))
    for k, t in tally.items():
        print(f"  {k:18s}", t)
    print("  solved by none (stages, solvent, its water, the feed's benzene):", single, f"{time.perf_counter() - began:.0f} s")


main()
