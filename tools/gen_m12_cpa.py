# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["mpmath==1.3.0", "numpy==2.2.6", "teqp==0.23.1"]
# ///
"""M12 step 3's reference (criteria 2 and 3): CPA by mpmath, written from
Kontogeorgis et al.'s "Ten years with CPA" (parts 1 and 2, Ind. Eng. Chem.
Res. 45, 2006), and teqp 0.23.1's CPA where it reaches.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_cpa.py

writes testdata/m12_cpa.json. The model, with n in mol and V in m3:

    F = -N ln(1 - B/V) - A/(R T B) ln(1 + B/V)
        + sum_g n_g m_g (ln X_g - X_g/2 + 1/2)
    A = sum_ij n_i n_j sqrt(a_i a_j) (1 - k_ij(T)),  a_i = a0_i (1 + c1_i (1 - sqrt(T/Tc_i)))^2
    B = sum_i n_i b_i,  Delta_ij = K_ij(T) / (1 - 1.9 B/(4V)),
    K_ij = b_ij beta_ij (exp(eps_ij/T) - 1),  b_ij = (b_i + b_j)/2,
    CR-1: eps_ij = (eps_i + eps_j)/2, beta_ij = sqrt(beta_i beta_j); ECR:
    K_ij = sqrt(K_ii K_jj); a cross pair's own eps_ij(T), beta_ij(T) in
    place of either (solvation),

eps as eps/R in K. X solved at 40 digits by Newton on the mass action law;
F's first and second derivatives in T, V and n by mpmath's differentiation.

The parameters are Part 1's Table 4 (b in L/mol, a0 in bar L2/mol2, eps in
bar L/mol, beta x 1e3) and Table A1's experimental Tc, converted to SI here;
an inert compound's from Table A2's Tcm, Pcm and m by eqs A.2 (a0 =
0.42748 R^2 Tcm^2/Pcm, b = 0.08664 R Tcm/Pcm, c1 = m, Tc = Tcm). Water-
"aromatic" solvation is illustrative: hexane's physical part with one
acceptor site and a cross eps and beta of the size Folas et al. fitted for
water-aromatics; the papers print none.

teqp (CR-1 only; "sites" e and H; its CPA without "options", which is the
papers' form: with options it switches to another association code) gives
alpha^r and its (1/T, rho) derivatives, Ar_nm, at each state it can take:
two-site kinds, no inert component (teqp returns NaN), no cross pairs.
"""
import json
import sys
from pathlib import Path

import mpmath as mp
import numpy as np
import teqp

mp.mp.dps = 40
R = mp.mpf("8.31446261815324")
RF = 8.31446261815324


def table4(name, b, a0, c1, eps, beta1e3, tc, na, nb, nc):
    """Part 1's Table 4 row in its units, to SI and eps/R in K."""
    return dict(name=name, tc=tc, a0=a0 * 0.1, b=b * 1e-3, c1=c1, eps=float(mp.mpf(eps) * 100 / R),
                beta=beta1e3 * 1e-3, na=na, nb=nb, nc=nc)


def table_a2(name, tcm, pcm_bar, m, na=0, nb=0, eps=0.0, beta=0.0):
    pcm = mp.mpf(pcm_bar) * 100000
    return dict(name=name, tc=tcm, a0=float(mp.mpf("0.42748") * R ** 2 * mp.mpf(tcm) ** 2 / pcm),
                b=float(mp.mpf("0.08664") * R * mp.mpf(tcm) / pcm), c1=m, eps=eps, beta=beta, na=na, nb=nb, nc=0)


WATER = table4("water", 0.0145, 1.2277, 0.6736, 166.55, 69.2, 647.29, 2, 2, 0)
WATER3B = dict(WATER, name="water 3B", na=1, nb=2)
METHANOL = table4("methanol", 0.0309, 4.0531, 0.4310, 245.91, 16.1, 512.64, 1, 1, 0)
ETHANOL = table4("ethanol", 0.0491, 8.6716, 0.7369, 215.32, 8.0, 513.92, 1, 1, 0)
ACETIC = table4("acetic acid", 0.0468, 9.1196, 0.4644, 403.23, 4.5, 591.95, 0, 0, 1)
MEG = table4("MEG", 0.0514, 10.8190, 0.6744, 197.52, 14.1, 720.00, 2, 2, 0)
HEXANE = table_a2("n-hexane", 522.32, 34.874, 0.85348)
AROMATIC = table_a2("hexane with an acceptor (illustrative)", 522.32, 34.874, 0.85348, nb=1)


def kconst(c):
    return dict(text=repr(c), f=lambda T: mp.mpf(repr(c)))


class Case:
    def __init__(self, name, comps, rule="cr1", kij=(), cross=(), states=(), teqp_ok=False):
        self.name, self.comps, self.rule, self.kij, self.cross, self.states = name, comps, rule, kij, cross, states
        self.teqp_ok = teqp_ok
        self.groups = []
        for i, c in enumerate(comps):
            for kind, key in ((0, "na"), (1, "nb"), (2, "nc")):
                if c[key] > 0:
                    self.groups.append((i, kind, c[key]))

    @staticmethod
    def selfassoc(c):
        return (c["na"] > 0 and c["nb"] > 0) or c["nc"] > 0

    @staticmethod
    def can_bond(a, b):
        return (a["na"] > 0 and b["nb"] > 0) or (a["nb"] > 0 and b["na"] > 0) or (a["nc"] > 0 and b["nc"] > 0)

    def pair_of(self, i, j):
        for p in self.cross:
            if {p["i"], p["j"]} == {i, j}:
                return p
        return None

    def active(self, i, j):
        if self.pair_of(i, j) is not None:
            return True
        a, b = self.comps[i], self.comps[j]
        return self.selfassoc(a) and self.selfassoc(b) and self.can_bond(a, b)

    def k_of(self, i, j, T):
        for p in self.kij:
            if {p["i"], p["j"]} == {i, j}:
                return p["f"](T)
        return mp.mpf(0)

    def strength(self, i, j, T):
        if not self.active(i, j):
            return mp.mpf(0)
        ci, cj = self.comps[i], self.comps[j]
        bij = (mp.mpf(ci["b"]) + mp.mpf(cj["b"])) / 2
        p = self.pair_of(i, j)
        if p is not None:
            return bij * p["beta_f"](T) * (mp.exp(p["eps_f"](T) / T) - 1)
        if self.rule == "ecr":
            kii = mp.mpf(ci["b"]) * mp.mpf(ci["beta"]) * (mp.exp(mp.mpf(ci["eps"]) / T) - 1)
            kjj = mp.mpf(cj["b"]) * mp.mpf(cj["beta"]) * (mp.exp(mp.mpf(cj["eps"]) / T) - 1)
            return mp.sqrt(kii * kjj)
        eps = (mp.mpf(ci["eps"]) + mp.mpf(cj["eps"])) / 2
        beta = mp.sqrt(mp.mpf(ci["beta"]) * mp.mpf(cj["beta"]))
        return bij * beta * (mp.exp(eps / T) - 1)

    def f(self, T, V, n):
        nc = len(self.comps)
        a = [mp.mpf(c["a0"]) * (1 + mp.mpf(c["c1"]) * (1 - mp.sqrt(T / mp.mpf(c["tc"])))) ** 2 for c in self.comps]
        A = sum(n[i] * n[j] * mp.sqrt(a[i] * a[j]) * (1 - self.k_of(i, j, T)) for i in range(nc) for j in range(nc))
        B = sum(n[i] * mp.mpf(c["b"]) for i, c in enumerate(self.comps))
        N = sum(n)
        F = -N * mp.log(1 - B / V) - A / (R * T * B) * mp.log(1 + B / V)
        if not self.groups:
            return F
        g = 1 / (1 - mp.mpf("1.9") * B / (4 * V))
        G = len(self.groups)
        w = [n[i] * m for i, _, m in self.groups]
        bonds = [[(self.groups[p][1], self.groups[q][1]) in ((0, 1), (1, 0), (2, 2))
                  and self.active(self.groups[p][0], self.groups[q][0]) for q in range(G)] for p in range(G)]
        d = [[g * self.strength(self.groups[p][0], self.groups[q][0], T) for q in range(G)] for p in range(G)]
        x = [mp.mpf(1)] * G
        for _ in range(8):
            x = [1 / (1 + sum(w[q] * x[q] * d[p][q] for q in range(G) if bonds[p][q]) / V) for p in range(G)]
        for _ in range(200):
            s = [sum(w[q] * x[q] * d[p][q] for q in range(G) if bonds[p][q]) / V for p in range(G)]
            r = mp.matrix([x[p] * (1 + s[p]) - 1 for p in range(G)])
            J = mp.matrix(G, G)
            for p in range(G):
                for q in range(G):
                    J[p, q] = (1 + s[p] if p == q else 0) + (x[p] * w[q] * d[p][q] / V if bonds[p][q] else 0)
            step = mp.lu_solve(J, -r)
            x = [x[p] + step[p] for p in range(G)]
            if max(abs(step[p]) for p in range(G)) < mp.mpf(10) ** -36:
                break
        else:
            raise RuntimeError(f"{self.name}: X did not converge")
        return F + sum(n[i] * m * (mp.log(x[p]) - x[p] / 2 + mp.mpf(1) / 2) for p, (i, _, m) in enumerate(self.groups))


def mp_row(case, T, V, n):
    T, V, n = mp.mpf(T), mp.mpf(V), [mp.mpf(v) for v in n]
    nc = len(n)
    k = nc + 2

    def F(*a):
        return case.f(a[0], a[1], list(a[2:]))

    at = [T, V] + n
    d1 = []
    for p in range(k):
        o = [0] * k
        o[p] = 1
        d1.append(mp.diff(F, at, tuple(o)))
    d2 = [[None] * k for _ in range(k)]
    for p in range(k):
        for q in range(p, k):
            o = [0] * k
            o[p] += 1
            o[q] += 1
            d2[p][q] = d2[q][p] = mp.diff(F, at, tuple(o))
    fl = float
    return dict(T=float(T), V=float(V), n=[float(v) for v in n], f=fl(case.f(T, V, n)), f_t=fl(d1[0]),
                f_v=fl(d1[1]), f_n=[fl(v) for v in d1[2:]], f_tt=fl(d2[0][0]), f_tv=fl(d2[0][1]),
                f_vv=fl(d2[1][1]), f_tn=[fl(d2[0][2 + i]) for i in range(nc)],
                f_vn=[fl(d2[1][2 + i]) for i in range(nc)],
                f_nn=[fl(d2[2 + i][2 + j]) for i in range(nc) for j in range(nc)])


def teqp_row(case, T, V, n):
    pures = []
    for c in case.comps:
        pures.append({"a0i / Pa m^6/mol^2": c["a0"], "bi / m^3/mol": c["b"], "c1": c["c1"], "Tc / K": c["tc"],
                      "epsABi / J/mol": c["eps"] * RF, "betaABi": c["beta"],
                      "sites": ["e"] * c["na"] + ["H"] * c["nb"]})
    nc = len(pures)
    kmat = [[0.0] * nc for _ in range(nc)]
    for p in case.kij:
        kmat[p["i"]][p["j"]] = kmat[p["j"]][p["i"]] = float(p["f"](mp.mpf(T)))
    model = {"cubic": "SRK", "radial_dist": "KG", "pures": pures, "R_gas / J/mol/K": RF}
    if case.kij:
        model["kmat"] = kmat
    m = teqp.make_model({"kind": "CPA", "model": model, "validate": False})
    N = sum(n)
    z = np.array([v / N for v in n])
    rho = N / V
    out = {}
    for a, b in ((0, 0), (1, 0), (0, 1), (2, 0), (1, 1), (0, 2)):
        out[f"Ar{a}{b}"] = float(m.get_Arxy(a, b, T, rho, z))
    return out


AROMATIC_PAIR = dict(i=0, j=1, eps="1001.6 K", beta="0.079 + 2e-4*((T in K) - 300)",
                     eps_f=lambda T: mp.mpf("1001.6"), beta_f=lambda T: mp.mpf("0.079") + mp.mpf("2e-4") * (T - 300))
HEXANE_KIJ = dict(i=0, j=1, text="-0.0315 + 1.83e-4*(T in K)",
                  f=lambda T: mp.mpf("-0.0315") + mp.mpf("1.83e-4") * T)

CASES = [
    Case("water 4C", [WATER], states=[(300.0, 1.8e-5, [1.0]), (450.0, 2.0e-5, [1.0]), (500.0, 0.03, [1.0]),
                                      (700.0, 5.0e-5, [1.0])], teqp_ok=True),
    Case("water 3B", [WATER3B], states=[(300.0, 1.8e-5, [1.0]), (500.0, 0.03, [1.0])], teqp_ok=True),
    Case("methanol 2B", [METHANOL], states=[(300.0, 4.1e-5, [1.0]), (420.0, 0.025, [1.0])], teqp_ok=True),
    Case("ethanol 2B", [ETHANOL], states=[(330.0, 6.0e-5, [1.0])], teqp_ok=True),
    Case("acetic acid 1A", [ACETIC], states=[(330.0, 6.0e-5, [1.0]), (420.0, 0.03, [1.0])]),
    Case("MEG 4C", [MEG], states=[(400.0, 6.0e-5, [1.0])], teqp_ok=True),
    Case("n-hexane inert", [HEXANE], states=[(300.0, 1.35e-4, [1.0]), (400.0, 0.03, [1.0])]),
    Case("water-methanol CR-1, kij", [WATER, METHANOL], kij=[dict(kconst(-0.09), i=0, j=1)],
         states=[(330.0, 3.0e-5, [0.4, 0.6]), (360.0, 0.028, [0.7, 0.3])], teqp_ok=True),
    Case("water-methanol ECR", [WATER, METHANOL], rule="ecr", kij=[dict(kconst(0.035), i=0, j=1)],
         states=[(330.0, 3.0e-5, [0.4, 0.6])]),
    Case("water-ethanol-MEG CR-1", [WATER, ETHANOL, MEG],
         kij=[dict(kconst(-0.11), i=0, j=1), dict(kconst(-0.115), i=0, j=2)],
         states=[(340.0, 3.6e-5, [0.5, 0.3, 0.2])], teqp_ok=True),
    Case("water-hexane, kij in T", [WATER, HEXANE], kij=[HEXANE_KIJ],
         states=[(350.0, 1.9e-5, [0.999, 0.001]), (350.0, 1.38e-4, [0.0005, 0.9995]), (350.0, 1.0e-4, [0.5, 0.5])]),
    Case("water-aromatic solvation", [WATER, AROMATIC], cross=[AROMATIC_PAIR],
         states=[(330.0, 1.2e-4, [0.3, 0.7])]),
    Case("water-methanol-hexane, methanol absent", [WATER, METHANOL, HEXANE],
         states=[(320.0, 1.1e-4, [0.4, 0.0, 0.6])]),
]


def main():
    out = Path(__file__).resolve().parent.parent / "testdata" / "m12_cpa.json"
    cases = []
    for c in CASES:
        rows = []
        for T, V, n in c.states:
            r = mp_row(c, T, V, n)
            r["teqp"] = teqp_row(c, T, V, n) if c.teqp_ok else None
            rows.append(r)
            print(f"  {c.name} {T} K {V} m3 {n}", file=sys.stderr)
        cases.append(dict(name=c.name, comps=c.comps, rule=c.rule,
                          kij=[dict(i=p["i"], j=p["j"], k=p["text"]) for p in c.kij],
                          cross=[{k: v for k, v in p.items() if not k.endswith("_f")} for p in c.cross], states=rows))
    data = dict(source=("tools/gen_m12_cpa.py: CPA (Kontogeorgis et al. 2006) by mpmath at 40 digits, F and its "
                        "derivatives by mpmath's differentiation; teqp 0.23.1's Ar_nm where it takes the case"),
                cases=cases)
    out.write_bytes((json.dumps(data, indent=1, ensure_ascii=False) + "\n").encode("utf-8"))
    print(f"wrote {out}", file=sys.stderr)


if __name__ == "__main__":
    main()
