# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["mpmath==1.3.0"]
# ///
"""M12 step 1's reference (criterion 1): Lee-Kesler-Ploecker by mpmath, from
the papers' equations and constants, written again from them here and
sharing nothing with eos/ but the numbers.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_lkp.py

writes testdata/m12_lkp.json: the model's parts. Lee and Kesler's printed
tables are tools/gen_m12_lk_tables.py's (testdata/m12_lk_tables.json).

- alpha: each fluid's alpha^r(Tr, Vr) and its derivatives, by mpmath's own
  differentiation of alpha^r, at 40 digits.
- fluids: each fluid at reduced (Tr, Pr): every volume root, by a scan of
  ln Vr refined by findroot; on the smallest and largest, Z and
  g = G^r/RT = alpha^r + Z - 1 - ln Z, and g's derivatives in Tr and Pr at
  fixed Pr and Tr, by mpmath's differentiation through the root. Its
  liquid and vapour are its branches' roots, each reached from its end of
  Vr with Pr monotonic (see Fluid.roots), or the other's where it has none:
  thermo.solve_tp's answer.
- mixtures: Ploecker et al.'s pseudo-critical rules, D5's interpolation
  (both fluids' roots of the phase asked for at the mixture's Tr and Pr,
  else both of the other phase, never one of each where a branch holds
  both), and
  ln phi_i = d(n g)/dn_i at T and P, with Z, H^r, S^r, C_p^r and ln phi's T, P
  and n derivatives, all by mpmath's differentiation of n g.

Lee and Kesler, AIChE J. 21, 510-527 (1975), Table 1; Ploecker, Knapp and
Prausnitz, Ind. Eng. Chem. Process Des. Dev. 17, 324-332 (1978), their kij
(Table I) for the pairs below. The compounds' Tc, Pc and omega are ChemSep's,
as reflux's component files have them.
"""
import json
import sys
from pathlib import Path

import mpmath as mp

mp.mp.dps = 40
R = mp.mpf("1.380649e-23") * mp.mpf("6.02214076e23")  # J/(mol K), exact
OMEGA_R = mp.mpf("0.3978")
ETA = mp.mpf("0.25")

SIMPLE = dict(b1="0.1181193", b2="0.265728", b3="0.154790", b4="0.030323",
              c1="0.0236744", c2="0.0186984", c3="0.0", c4="0.042724",
              d1="0.155488e-4", d2="0.623689e-4", beta="0.65392", gamma="0.060167")
REFERENCE = dict(b1="0.2026579", b2="0.331511", b3="0.027655", b4="0.203488",
                 c1="0.0313385", c2="0.0503618", c3="0.016901", c4="0.041577",
                 d1="0.48736e-4", d2="0.0740336e-4", beta="1.226", gamma="0.03754")


class Fluid:
    def __init__(self, name, k):
        self.name = name
        for key, v in k.items():
            setattr(self, key, mp.mpf(v))

    def alphar(self, tr, vr):
        b = self.b1 - self.b2 / tr - self.b3 / tr**2 - self.b4 / tr**3
        c = self.c1 - self.c2 / tr + self.c3 / tr**3
        d = self.d1 + self.d2 / tr
        u = self.gamma / vr**2
        e = self.c4 / (2 * tr**3 * self.gamma) * (self.beta + 1 - (self.beta + 1 + u) * mp.exp(-u))
        return b / vr + c / (2 * vr**2) + d / (5 * vr**5) + e

    def z(self, tr, vr):
        # Lee and Kesler's eq. 3 as printed, not alpha^r's derivative: the two
        # agreeing checks the integral.
        b = self.b1 - self.b2 / tr - self.b3 / tr**2 - self.b4 / tr**3
        c = self.c1 - self.c2 / tr + self.c3 / tr**3
        d = self.d1 + self.d2 / tr
        g = self.gamma / vr**2
        return 1 + b / vr + c / vr**2 + d / vr**5 + self.c4 / (tr**3 * vr**2) * (self.beta + g) * mp.exp(-g)

    def pr_of(self, tr, vr):
        return tr * self.z(tr, vr) / vr

    def roots(self, tr, pr):
        """Every Vr with Pr = Tr Z/Vr, Vr from 10^-2 to 10^6: sign changes on a
        grid in ln Vr, each refined at 40 digits. Then the branches' roots:
        the liquid's is the first root reached from the smallest Vr with Pr
        falling all the way, the vapour's the first reached from the largest
        with Pr rising all the way. A root past a turn of Pr(Vr) is on another
        branch: at Tr 0.3 the equation has a loop beyond its vapour spinodal,
        and a third, spurious root past it."""
        grid = [mp.mpf(10) ** (mp.mpf(k) / 200) for k in range(-400, 1201)]
        f = lambda v: self.pr_of(tr, v) - pr
        vals = [f(v) for v in grid]
        out = []
        for k in range(len(grid) - 1):
            if vals[k] == 0 or (vals[k] < 0) != (vals[k + 1] < 0):
                out.append(mp.findroot(f, (grid[k], grid[k + 1]), solver="anderson"))
        liquid = vapour = None
        for k in range(len(grid) - 1):
            if (vals[k] < 0) != (vals[k + 1] < 0):
                liquid = min(out)
                break
            if vals[k + 1] > vals[k]:
                break  # Pr turned before reaching pr
        for k in range(len(grid) - 1, 0, -1):
            if (vals[k] < 0) != (vals[k - 1] < 0):
                vapour = max(out)
                break
            if vals[k - 1] < vals[k]:
                break
        return out, liquid, vapour

    def root_near(self, tr, pr, v0):
        return mp.findroot(lambda v: self.pr_of(tr, v) - pr, v0, tol=mp.mpf(10) ** -35)

    def g(self, tr, pr, vr):
        z = pr * vr / tr
        return self.alphar(tr, vr) + z - 1 - mp.log(z)


S = Fluid("simple", SIMPLE)
REF = Fluid("reference", REFERENCE)


def alpha_rows():
    rows = []
    for fl in (S, REF):
        for tr, vr in (("0.3", "0.06"), ("0.7", "0.08"), ("0.9", "0.25"), ("1.0", "0.29"), ("1.3", "2.5"),
                       ("2.5", "0.4"), ("4.0", "40"), ("0.55", "120")):
            tr, vr = mp.mpf(tr), mp.mpf(vr)
            a = lambda t, v: fl.alphar(t, v)
            d = lambda i, j: mp.diff(a, (tr, vr), (i, j))
            rows.append(dict(fluid=fl.name, tr=float(tr), vr=float(vr),
                             alpha=[float(a(tr, vr)), float(d(1, 0)), float(d(0, 1)), float(d(2, 0)),
                                    float(d(1, 1)), float(d(0, 2))],
                             z=float(fl.z(tr, vr)), z_from_alpha=float(1 - vr * d(0, 1))))
    return rows


def fluid_rows():
    rows = []
    trs = ["0.3", "0.5", "0.7", "0.85", "0.95", "1.05", "1.2", "2.0", "4.0"]
    prs = ["0.01", "0.2", "1.0", "3.0", "10.0"]
    for fl in (S, REF):
        for tr in trs:
            for pr in prs:
                tr_, pr_ = mp.mpf(tr), mp.mpf(pr)
                rs, liq, vap = fl.roots(tr_, pr_)
                if liq is None and vap is None:
                    continue
                # solve_tp's answer: the branch asked for, or else the other.
                row = dict(fluid=fl.name, tr=float(tr_), pr=float(pr_), roots=[float(v) for v in rs],
                           branches=[None if liq is None else float(liq), None if vap is None else float(vap)])
                for label, v0 in (("liquid", liq if liq is not None else vap), ("vapour", vap if vap is not None else liq)):
                    def gf(t, p, v0=v0):
                        return fl.g(t, p, fl.root_near(t, p, v0))
                    d = lambda i, j: mp.diff(gf, (tr_, pr_), (i, j))
                    row[label] = dict(vr=float(v0), z=float(pr_ * v0 / tr_), g=float(gf(tr_, pr_)),
                                      g_t=float(d(1, 0)), g_p=float(d(0, 1)), g_tt=float(d(2, 0)),
                                      g_tp=float(d(1, 1)), g_pp=float(d(0, 2)))
                rows.append(row)
    return rows


COMPOUNDS = {  # ChemSep's Tc (K), Pc (Pa), omega, as data/components has them
    "methane": ("190.56", "4.599e6", "0.011"),
    "ethane": ("305.32", "4.872e6", "0.099"),
    "propane": ("369.83", "4.248e6", "0.152"),
    "n-butane": ("425.12", "3.796e6", "0.199"),
    "n-decane": ("617.7", "2.11e6", "0.491"),
    "carbon dioxide": ("304.21", "7.383e6", "0.223621"),
    "hydrogen": ("33.19", "1.313e6", "-0.215993"),
    "nitrogen": ("126.2", "3.398e6", "0.037"),
}

# Ploecker et al.'s Table I (kij; Clapeyron's LKP_unlike.csv holds 1 - kij).
# One pair's is T-dependent here, a made-up line about Ploecker's 1.533, to
# hold D9's T-derivatives through T_c,m.
MIXTURES = [
    dict(name="natural gas", compounds=["methane", "ethane", "propane", "n-butane"],
         kij=[("methane", "ethane", "1.052"), ("methane", "propane", "1.113"), ("methane", "n-butane", "1.171"),
              ("ethane", "propane", "1.010"), ("ethane", "n-butane", "1.029"), ("propane", "n-butane", "1.003")],
         states=[(250, 2e6, [0.85, 0.08, 0.05, 0.02], "vapour"), (200, 3e6, [0.5, 0.2, 0.2, 0.1], "liquid"),
                 (330, 8e6, [0.7, 0.15, 0.1, 0.05], "vapour"), (300, 1e5, [0.25, 0.25, 0.25, 0.25], "vapour")]),
    dict(name="methane and n-decane", compounds=["methane", "n-decane"],
         kij=[("methane", "n-decane", "1.533 + 2e-4*((T in K) - 400)")],
         states=[(400, 1e5, [0.5, 0.5], "vapour"), (400, 5e6, [0.3, 0.7], "liquid"),
                 (300, 2e7, [0.2, 0.8], "liquid"), (450, 1e7, [0.9, 0.1], "vapour")]),
    dict(name="light gases", compounds=["hydrogen", "nitrogen", "carbon dioxide", "methane"],
         kij=[("hydrogen", "methane", "1.216"), ("nitrogen", "methane", "0.977"), ("carbon dioxide", "methane", "0.975"),
              ("hydrogen", "nitrogen", "1.080"), ("hydrogen", "carbon dioxide", "1.624"),
              ("nitrogen", "carbon dioxide", "1.110")],
         states=[(300, 5e6, [0.3, 0.2, 0.1, 0.4], "vapour"), (220, 6e6, [0.05, 0.05, 0.6, 0.3], "liquid")]),
]


def kij_value(text, t):
    if "T" not in text:
        return mp.mpf(text)
    a, b = text.split(" + ")
    return mp.mpf(a) + mp.mpf("2e-4") * (t - 400)


def pseudo(n, comps, kij, t):
    tot = sum(n)
    x = [ni / tot for ni in n]
    m = len(n)
    vc = [(mp.mpf("0.2905") - mp.mpf("0.085") * c[2]) * R * c[0] / c[1] for c in comps]
    vcij = [[(mp.cbrt(vc[i]) + mp.cbrt(vc[j])) ** 3 / 8 for j in range(m)] for i in range(m)]
    vcm = sum(x[i] * x[j] * vcij[i][j] for i in range(m) for j in range(m))
    tcm = sum(x[i] * x[j] * vcij[i][j] ** ETA * kij(i, j, t) * mp.sqrt(comps[i][0] * comps[j][0])
              for i in range(m) for j in range(m)) / vcm ** ETA
    wm = sum(xi * c[2] for xi, c in zip(x, comps))
    pcm = (mp.mpf("0.2905") - mp.mpf("0.085") * wm) * R * tcm / vcm
    return tcm, pcm, wm


def mixture_rows():
    out = []
    for mix in MIXTURES:
        names = mix["compounds"]
        comps = [tuple(mp.mpf(v) for v in COMPOUNDS[c]) for c in names]
        table = {}
        for a, b, text in mix["kij"]:
            table[(names.index(a), names.index(b))] = text
            table[(names.index(b), names.index(a))] = text
        kij = lambda i, j, t: mp.mpf(1) if i == j else kij_value(table.get((i, j), "1"), t)
        for T, P, x, label in mix["states"]:
            T, P, n0 = mp.mpf(T), mp.mpf(P), [mp.mpf(str(v)) for v in x]
            tcm, pcm, wm = pseudo(n0, comps, kij, T)
            tr0, pr0 = T / tcm, P / pcm
            # Both fluids on one branch: the one asked for where both have
            # it, else the other where both have that, else each its own
            # (eos/lkp.v's fluid_roots).
            found = {fl.name: fl.roots(tr0, pr0)[1:] for fl in (S, REF)}
            both_l = all(found[k][0] is not None for k in found)
            both_v = all(found[k][1] is not None for k in found)
            want = 1 if label == "vapour" else 0
            if (both_v if want else both_l):
                branch = want
            elif (both_l if want else both_v):
                branch = 1 - want
            else:
                branch = None
            roots = {}
            for k, (liq, vap) in found.items():
                if branch is not None:
                    roots[k] = (liq, vap)[branch]
                else:
                    roots[k] = (liq if liq is not None else vap) if want == 0 else (vap if vap is not None else liq)

            def big_g(t, p, n):
                """n g = G^r/RT, each fluid's root followed from the state's."""
                tcm, pcm, wm = pseudo(n, comps, kij, t)
                tr, pr = t / tcm, p / pcm
                g0 = S.g(tr, pr, S.root_near(tr, pr, roots["simple"]))
                gr = REF.g(tr, pr, REF.root_near(tr, pr, roots["reference"]))
                return sum(n) * (g0 + wm / OMEGA_R * (gr - g0))

            nc = len(n0)

            def lnphi(i, t, p, n):
                def f(v):
                    nn = list(n)
                    nn[i] = v
                    return big_g(t, p, nn)
                return mp.diff(f, n[i])

            ln_phi = [lnphi(i, T, P, n0) for i in range(nc)]
            g_t = mp.diff(lambda t: big_g(t, P, n0), T)
            g_p = mp.diff(lambda p: big_g(T, p, n0), P)
            g_tt = mp.diff(lambda t: big_g(t, P, n0), T, 2)
            ntot = sum(n0)
            z = 1 + P * g_p / ntot
            hr = -R * T**2 * g_t
            gr = R * T * big_g(T, P, n0)
            cp = -2 * R * T * g_t - R * T**2 * g_tt
            dt = [mp.diff(lambda t: lnphi(i, t, P, n0), T) for i in range(nc)]
            dp = [mp.diff(lambda p: lnphi(i, T, p, n0), P) for i in range(nc)]
            dn = []
            for i in range(nc):
                for j in range(nc):
                    def f(v, i=i, j=j):
                        nn = list(n0)
                        nn[j] = v
                        return lnphi(i, T, P, nn)
                    dn.append(float(ntot * mp.diff(f, n0[j])))
            out.append(dict(mixture=mix["name"], compounds=names,
                            tc=[float(c[0]) for c in comps], pc=[float(c[1]) for c in comps],
                            omega=[float(c[2]) for c in comps],
                            kij=[dict(a=a, b=b, k=text) for a, b, text in mix["kij"]],
                            T=float(T), P=float(P), n=[float(v) for v in n0], label=label,
                            tc_m=float(tcm), pc_m=float(pcm), omega_m=float(wm),
                            z=float(z), ln_phi=[float(v) for v in ln_phi], h=float(hr),
                            s=float((hr - gr) / T), cp=float(cp),
                            dt=[float(v) for v in dt], dp=[float(v) for v in dp], dn=dn))
            print(f"  {mix['name']} {float(T)} K {float(P)} Pa {label}", file=sys.stderr)
    return out


def main():
    out = Path(__file__).resolve().parent.parent / "testdata" / "m12_lkp.json"
    data = dict(
        source=("tools/gen_m12_lkp.py: Lee and Kesler (1975) Table 1's two fluids and Ploecker et al. (1978)'s "
                "pseudo-critical rules by mpmath at 40 digits; R exact"),
        alpha=alpha_rows(),
        fluids=fluid_rows(),
        mixtures=mixture_rows(),
    )
    out.write_bytes((json.dumps(data, indent=1, ensure_ascii=False) + "\n").encode("utf-8"))
    print(f"wrote {out}", file=sys.stderr)


if __name__ == "__main__":
    main()
