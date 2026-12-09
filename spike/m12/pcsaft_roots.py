# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["numpy==2.2.6", "teqp==0.23.1"]
# ///
"""M12 step 0 spike (D6, D4): PC-SAFT's volume roots, and association's cost.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> spike/m12/pcsaft_roots.py FEOS_DIR [N | low]

FEOS_DIR holds FeOS's gross2001.json and gross2002.json, saved as
feos_gross2001.json and feos_gross2002.json (Gross and Sadowski's parameters,
from the feos-org/feos repository's parameters/pcsaft/; Apache-2.0).

1. Pure PC-SAFT (Gross and Sadowski 2001; 2B association, 2002) written here
   in float64, checked against teqp's PC-SAFT (non-associating) at random
   states, and its association against Wertheim's mass action.
2. For every compound, isotherms from 0.3 to 1.2 of its model's own Tc (found
   here), pressures from 1 kPa to 100 MPa: every root of P(eta) = p by a
   brute-force scan in eta, the stable one by its residual Gibbs energy, and
   what thermo's solvers (thermo/model.v's liquid_volume, vapor_volume and
   stable_volume, ported line for line) return. Where they differ is where
   D6's Branches split is needed.
3. Association's cost: X by successive substitution against the closed form.

min_volume(n) has no T, so it's taken at eta = pi/(3 sqrt 2) with sigma in
place of the temperature's d (d < sigma): the model's own eta stays below
0.7405 there, and P is finite, as IAPWS-95's is at its vmin.
"""
import cmath
import json
import math
import os
import sys
import time

import numpy as np

NA = 6.02214076e23
KB = 1.380649e-23
R = NA * KB
EPS = 2.220446049250313e-16

# Gross and Sadowski 2001, Table 1: the universal constants.
A = [[0.9105631445, -0.3084016918, -0.0906148351],
     [0.6361281449, 0.1860531159, 0.4527842806],
     [2.6861347891, -2.5030047259, 0.5962700728],
     [-26.547362491, 21.419793629, -1.7241829131],
     [97.759208784, -65.255885330, -4.1302112531],
     [-159.59154087, 83.318680481, 13.776631870],
     [91.297774084, -33.746922930, -8.6728470368]]
B = [[0.7240946941, -0.5755498075, 0.0976883116],
     [2.2382791861, 0.6995095521, -0.2557574982],
     [-4.0025849485, 3.8925673390, -9.1558561530],
     [-21.003576815, -17.215471648, 20.642075974],
     [26.855641363, 192.67226447, -38.804430052],
     [206.55133841, -161.82646165, 93.626774077],
     [-355.60235612, -165.20769346, -29.666905585]]


class Pure:
    """A pure compound's PC-SAFT: alpha^r(T, rho), rho in mol/m3."""

    def __init__(self, rec):
        self.name = rec["identifier"]["name"]
        self.cas = rec["identifier"]["cas"]
        self.m, self.sigma, self.eps = rec["m"], rec["sigma"], rec["epsilon_k"]
        sites = rec.get("association_sites") or []
        self.assoc = None
        if sites:
            s = sites[0]
            self.assoc = (s.get("kappa_ab", 0.0), s.get("epsilon_k_ab", 0.0), s.get("na", 1.0), s.get("nb", 1.0))
        m = self.m
        self.a = [A[i][0] + (m - 1) / m * A[i][1] + (m - 1) * (m - 2) / m**2 * A[i][2] for i in range(7)]
        self.b = [B[i][0] + (m - 1) / m * B[i][1] + (m - 1) * (m - 2) / m**2 * B[i][2] for i in range(7)]
        # rho at eta = pi/(3 sqrt 2) with sigma: the vmin of D7
        self.rho_max = (math.pi / (3 * math.sqrt(2))) / (math.pi / 6 * m * self.sigma**3 * 1e-30 * NA)

    def d(self, t):
        return self.sigma * (1 - 0.12 * math.exp(-3 * self.eps / t))

    def alphar(self, t, rho, with_assoc=True, x_ss=None):
        """alpha^r; rho may be complex (complex-step derivatives)."""
        m, d = self.m, self.d(t)
        rn = rho * NA * 1e-30  # number density, 1/A^3
        z0 = math.pi / 6 * rn * m
        z1, z2, z3 = z0 * d, z0 * d * d, z0 * d**3
        eta = z3
        ahs = (3 * z1 * z2 / (1 - z3) + z2**3 / (z3 * (1 - z3) ** 2)
               + (z2**3 / z3**2 - z0) * cmath.log(1 - z3)) / z0
        ghs = 1 / (1 - z3) + d / 2 * 3 * z2 / (1 - z3) ** 2 + (d / 2) ** 2 * 2 * z2 * z2 / (1 - z3) ** 3
        ahc = m * ahs - (m - 1) * cmath.log(ghs)
        i1 = sum(self.a[i] * eta**i for i in range(7))
        i2 = sum(self.b[i] * eta**i for i in range(7))
        c1 = 1 / (1 + m * (8 * eta - 2 * eta**2) / (1 - eta) ** 4
                  + (1 - m) * (20 * eta - 27 * eta**2 + 12 * eta**3 - 2 * eta**4) / ((1 - eta) * (2 - eta)) ** 2)
        e = self.eps / t
        m2es3 = m * m * e * self.sigma**3
        m2e2s3 = m * m * e * e * self.sigma**3
        adisp = -2 * math.pi * rn * i1 * m2es3 - math.pi * rn * m * c1 * i2 * m2e2s3
        out = ahc + adisp
        if with_assoc and self.assoc:
            kab, eab, na, nb = self.assoc
            delta = ghs * (math.exp(eab / t) - 1) * self.sigma**3 * kab
            if na == nb:  # 2B, or 4C with na = nb = 2: X_A = X_B by symmetry
                k = rn * delta * nb
                x = 2 / (1 + cmath.sqrt(1 + 4 * k)) if x_ss is None else x_ss(k)  # not (-1 + sqrt)/(2k): it cancels
                out += 2 * na * (cmath.log(x) - x / 2 + 0.5)
            else:
                raise ValueError("unequal site counts: not in this spike")
        return out

    def p(self, t, rho):
        """P in Pa, by a complex step for d(alpha^r)/d(rho): exact to rounding."""
        h = 1e-20 * rho
        da = self.alphar(t, complex(rho, h)).imag / h
        return rho * R * t * (1 + rho * da)

    def dp_drho(self, t, rho):
        h = 1e-6 * rho
        return (self.p(t, rho + h) - self.p(t, rho - h)) / (2 * h)

    def gres(self, t, rho):
        """G^r/RT at a root, = ln phi for a pure compound."""
        z = self.p(t, rho) / (rho * R * t)
        return self.alphar(t, rho).real + z - 1 - math.log(z)


def against_teqp(compounds):
    import teqp
    rng = np.random.default_rng(12)
    worst = 0.0
    for c in compounds:
        if c.assoc:
            continue
        model = teqp.make_model({"kind": "PCSAFT", "model": {"coeffs": [{
            "name": c.name, "m": c.m, "sigma_Angstrom": c.sigma, "epsilon_over_k": c.eps,
            "BibTeXKey": "Gross-IECR-2001"}]}})
        for _ in range(5):
            t = float(rng.uniform(0.5, 3.0) * c.eps)
            rho = float(rng.uniform(0.001, 0.9) * c.rho_max)
            mine = c.alphar(t, rho).real
            theirs = model.get_Ar00(t, rho, np.array([1.0]))
            worst = max(worst, abs(mine - theirs) / max(abs(theirs), 1e-300))
    print(f"alpha^r against teqp's PC-SAFT, {sum(1 for c in compounds if not c.assoc)} compounds x 5 states: "
          f"worst relative {worst:.2e}")


def mass_action(compounds):
    """Pure 2B: X = 1/(1 + rho_N Delta X), checked on the closed form."""
    worst = 0.0
    for c in compounds:
        if not c.assoc:
            continue
        kab, eab, na, nb = c.assoc
        for t in (250.0, 400.0, 600.0):
            for frac in (1e-6, 0.1, 0.5, 0.9):
                rn = frac * c.rho_max * NA * 1e-30
                d = c.d(t)
                z0 = math.pi / 6 * rn * c.m
                z2, z3 = z0 * d * d, z0 * d**3
                ghs = 1 / (1 - z3) + d / 2 * 3 * z2 / (1 - z3) ** 2 + (d / 2) ** 2 * 2 * z2 * z2 / (1 - z3) ** 3
                k = rn * ghs * (math.exp(eab / t) - 1) * c.sigma**3 * kab * nb
                x = 2 / (1 + math.sqrt(1 + 4 * k))
                worst = max(worst, abs(x * (1 + k * x) - 1))
    print(f"association's closed form X against mass action: worst |X(1 + k X) - 1| {worst:.2e}")


# thermo/model.v's solvers, line for line, on rho (n = 1, V = 1/rho).
def p_dpdv(c, t, v):
    rho = 1 / v
    p = c.p(t, rho)
    dpdv = -c.dp_drho(t, rho) * rho * rho
    h = 1e-20 * rho
    fv_abs = abs(rho * rho * c.alphar(t, complex(rho, h)).imag / h)  # |F_V| = rho^2 |d alpha^r / d rho|
    return p, dpdv, 16 * EPS * R * t * (rho + fv_abs)


def liquid_volume(c, t, p):
    vmin = 1 / c.rho_max
    v = 1.05 * vmin
    reached = False
    for _ in range(60):
        if p_dpdv(c, t, v)[0] > p:
            reached = True
            break
        v = vmin + 0.5 * (v - vmin)
    if not reached:
        return None
    for _ in range(100):
        sp, sd, noise = p_dpdv(c, t, v)
        if sd >= 0:
            return None
        dv = -(sp - p) / sd
        if abs(sp - p) <= noise and abs(dv) > 1e-12 * v:
            return v
        dv = min(max(dv, -0.5 * (v - vmin)), 0.5 * (v - vmin))
        v += dv
        if abs(dv) <= 1e-12 * v:
            return v
    return None


def vapor_volume(c, t, p):
    rho_max = c.rho_max
    rho = min(p / (R * t), 0.5 * rho_max)
    for _ in range(100):
        v = 1 / rho
        sp, sd, noise = p_dpdv(c, t, v)
        dp_drho = -sd * v * v
        if dp_drho <= 0:
            return None
        drho = -(sp - p) / dp_drho
        if abs(sp - p) <= noise and abs(drho) > 1e-12 * rho:
            return v
        drho = min(max(drho, -0.5 * rho), min(0.5 * rho, 0.5 * (rho_max - rho)))
        rho += drho
        if abs(drho) <= 1e-12 * rho:
            if rho_max - rho <= 1e-9 * rho_max:
                return None
            return 1 / rho
    return None


def stable_volume(c, t, p):
    vl = liquid_volume(c, t, p)
    if vl is None:
        return vapor_volume(c, t, p)
    vv = vapor_volume(c, t, p)
    if vv is None:
        return vl
    return vl if c.gres(t, 1 / vl) < c.gres(t, 1 / vv) else vv


def scan_roots(c, t, p, grid, pgrid):
    out = []
    f = pgrid - p
    for k in np.nonzero(np.sign(f[:-1]) != np.sign(f[1:]))[0]:
        lo, hi = grid[k], grid[k + 1]
        flo = f[k]
        for _ in range(200):
            mid = 0.5 * (lo + hi)
            fm = c.p(t, mid) - p
            if (fm < 0) == (flo < 0):
                lo, flo = mid, fm
            else:
                hi = mid
            if hi - lo <= 4 * EPS * hi:
                break
        out.append(0.5 * (lo + hi))
    return out


def model_tc(c):
    """The model's own critical T: the highest T with a van der Waals loop."""
    grid = c.rho_max * np.linspace(1e-4, 0.999, 4000)
    def loop(t):
        ps = np.array([c.p(t, r) for r in grid])
        return np.any(np.diff(ps) < 0)
    lo, hi = 0.5 * c.eps, 10 * c.eps
    while not loop(lo):
        lo *= 0.8
    for _ in range(40):
        mid = 0.5 * (lo + hi)
        lo, hi = (mid, hi) if loop(mid) else (lo, mid)
    return lo


def roots_survey(compounds, limit):
    print("\nroots: isotherms 0.3-1.2 Tc(model), P 1 kPa-100 MPa")
    totals = dict(states=0, more_than_3=0, solver_not_stable=0, solver_none=0)
    examples = []
    for c in compounds[:limit]:
        tc = model_tc(c)
        # eta from 1e-9 to its limit, log-spaced in the gas and linear in the liquid
        grid = np.unique(np.concatenate([np.geomspace(1e-9, 0.05, 600), np.linspace(0.05, 0.9999, 3000)])) * c.rho_max
        n_states = 0
        worst_count = 0
        for tf in (0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.95, 1.0, 1.05, 1.2):
            t = tf * tc
            pgrid = np.array([c.p(t, r) for r in grid])
            for p in np.geomspace(1e3, 1e8, 26):
                rs = scan_roots(c, t, p, grid, pgrid)
                n_states += 1
                worst_count = max(worst_count, len(rs))
                if not rs:
                    continue
                if len(rs) > 3:
                    totals["more_than_3"] += 1
                stable = min(rs, key=lambda r: c.gres(t, r))
                v = stable_volume(c, t, p)
                if v is None:
                    totals["solver_none"] += 1
                    examples.append((c.name, tf, p, len(rs), "none"))
                    continue
                if abs(1 / v - stable) > 1e-6 * stable:
                    gap = c.gres(t, 1 / v) - c.gres(t, stable)
                    totals["solver_not_stable"] += 1
                    examples.append((c.name, tf, p, len(rs), f"rho {1 / v:.6g} not {stable:.6g}, dG/RT {gap:.2e}"))
        totals["states"] += n_states
        print(f"  {c.name:28s} m {c.m:6.3f} Tc(model) {tc:7.2f} K  most roots {worst_count}"
              + ("  (associating)" if c.assoc else ""))
    print(totals)
    for e in examples[:40]:
        print("   ", e)


def association_cost(compounds):
    c = next(c for c in compounds if c.name == "water") if any(c.name == "water" for c in compounds) else \
        next(c for c in compounds if c.assoc)
    t, rho = 350.0, 0.8 * c.rho_max * 0.5

    def ss(k):  # successive substitution from X = 1, to 1e-14
        x, it = 1.0, 0
        while True:
            it += 1
            xn = 1 / (1 + k * x)
            xn = 0.5 * (x + xn)  # damped, as the mixture's would be
            if abs(xn - x) < 1e-14:
                ss.iters = it
                return xn
            x = xn

    n = 20000
    t0 = time.perf_counter()
    for _ in range(n):
        c.alphar(t, rho, with_assoc=False)
    base = (time.perf_counter() - t0) / n
    t0 = time.perf_counter()
    for _ in range(n):
        c.alphar(t, rho)
    closed = (time.perf_counter() - t0) / n
    t0 = time.perf_counter()
    for _ in range(n):
        c.alphar(t, rho, x_ss=ss)
    sub = (time.perf_counter() - t0) / n
    print(f"\nassociation's cost ({c.name}, {t} K, eta {0.5 * 0.7405 * 0.8:.3f}), Python per call: "
          f"no association {base * 1e6:.1f} us, closed form {closed * 1e6:.1f} us, "
          f"damped substitution {sub * 1e6:.1f} us ({ss.iters} iterations)")

    # Iterations, which don't depend on the language: Newton on X(1 + kX) = 1
    # from X = 1 (cold) and from the X of a state 1% less dense (warm, as a
    # volume solver's next step or a flash's next call would have it).
    def k_of(rho):
        rn = rho * NA * 1e-30
        d = c.d(t)
        z0 = math.pi / 6 * rn * c.m
        z2, z3 = z0 * d * d, z0 * d**3
        g = 1 / (1 - z3) + d / 2 * 3 * z2 / (1 - z3) ** 2 + (d / 2) ** 2 * 2 * z2 * z2 / (1 - z3) ** 3
        kab, eab, na, nb = c.assoc
        return rn * g * (math.exp(eab / t) - 1) * c.sigma**3 * kab * nb

    def newton(k, x):
        for it in range(1, 100):
            dx = (x + k * x * x - 1) / (1 + 2 * k * x)
            x -= dx
            if abs(dx) <= 1e-14 * x:
                return x, it
        return x, 100

    rows = []
    for frac in (1e-4, 0.01, 0.3, 0.6, 0.9):
        rho = frac * c.rho_max
        _, cold = newton(k_of(rho), 1.0)
        x_near, _ = newton(k_of(0.99 * rho), 1.0)
        _, warm = newton(k_of(rho), x_near)
        ss(k_of(rho))
        rows.append(f"{frac:g} rho_max: Newton {cold} cold, {warm} warm; damped substitution {ss.iters}")
    print("  iterations to 1e-14: " + "; ".join(rows))


def low_survey(compounds):
    """Below 0.4 Tc and up to 10 GPa, on a few compounds: where the solvers
    first miss the stable root, each temperature's count, the most roots and
    the pressures. (`pcsaft_roots.py FEOS_DIR low`.)"""
    names = ("methane", "decane", "eicosane", "benzene", "carbon dioxide", "methanol", "1-octanol", "water")
    for c in [c for c in compounds if c.name in names]:
        tc = model_tc(c)
        grid = np.unique(np.concatenate([np.geomspace(1e-12, 0.05, 800), np.linspace(0.05, 0.99999, 6000)])) * c.rho_max
        by = {}
        for tf in (0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.35, 0.4):
            t = tf * tc
            pg = np.array([c.p(t, r) for r in grid])
            for p in np.geomspace(1e-2, 1e10, 49):
                rs = scan_roots(c, t, p, grid, pg)
                if not rs:
                    continue
                best = min(rs, key=lambda r: c.gres(t, r))
                v = stable_volume(c, t, p)
                ok = v is not None and abs(1 / v - best) <= 1e-6 * best
                if len(rs) > 3 or not ok:
                    b = by.setdefault(tf, [0, 0, 0, []])
                    b[0] += 1
                    b[1] = max(b[1], len(rs))
                    b[2] += not ok
                    b[3].append(p)
        print(f"{c.name:15s} Tc {tc:.1f} K: " + ("; ".join(
            f"{tf} Tc: {b[0]} states, most roots {b[1]}, {b[2]} missed, P {min(b[3]):.3g}-{max(b[3]):.3g}"
            for tf, b in sorted(by.items())) or "none"), flush=True)


def main():
    root = sys.argv[1]
    recs = json.load(open(os.path.join(root, "feos_gross2001.json"), encoding="utf-8"))
    recs += json.load(open(os.path.join(root, "feos_gross2002.json"), encoding="utf-8"))
    compounds = [Pure(r) for r in recs]
    if sys.argv[2:] == ["low"]:
        low_survey(compounds)
        return
    print(f"{len(compounds)} compounds, {sum(1 for c in compounds if c.assoc)} associating")
    against_teqp(compounds)
    mass_action(compounds)
    association_cost(compounds)
    roots_survey(compounds, int(sys.argv[2]) if len(sys.argv) > 2 else len(compounds))


if __name__ == "__main__":
    main()
