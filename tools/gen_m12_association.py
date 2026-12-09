# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["mpmath==1.3.0"]
# ///
"""M12 step 2's reference (criterion 2): Wertheim's association term by
mpmath, written from the theory here, sharing nothing with eos/ but the
numbers.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_association.py

writes testdata/m12_association.json. Each case is a set of components
with sites (na donors, nb acceptors, nc self-bonding), eps/R (K) and beta,
a combining rule (CR-1 or ECR) and cross pairs (solvation, eps and beta
possibly in T), on a contact value of CPA's form,

    Delta_ij = g * K_ij(T),  g = 1/(1 - 1.9 eta),  eta = B/(4V),  B = sum n_i b_i,
    K_ij = b_ij beta_ij (exp(eps_ij/T) - 1),  b_ij = (b_i + b_j)/2  (CR-1, pairs)
    K_ij = sqrt(K_ii K_jj)                                          (ECR),

so the term's T, V and n dependence is exercised through Delta as a model
would give it. At each state: X per group (in eos's order: each
component's donors, acceptors, then self-bonding sites) by Newton on the
mass action law X_g (1 + sum_h c_gh (n_h m_h / V) X_h Delta_gh) = 1 at 50
digits; F = A_assoc/RT = sum_g n_g m_g (ln X_g - X_g/2 + 1/2); and F's first
and second derivatives in T, V and n by mpmath's differentiation, X solved
again at every point.
"""
import json
import sys
from pathlib import Path

import mpmath as mp

mp.mp.dps = 50


class Case:
    def __init__(self, name, comps, rule, pairs, states):
        self.name, self.comps, self.rule, self.pairs, self.states = name, comps, rule, pairs, states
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
        for p in self.pairs:
            if {p["i"], p["j"]} == {i, j}:
                return p
        return None

    def active(self, i, j):
        a, b = self.comps[i], self.comps[j]
        if self.pair_of(i, j) is not None:
            return True
        return self.selfassoc(a) and self.selfassoc(b) and self.can_bond(a, b)

    def bonds(self, g, h):
        (i, ki, _), (j, kj, _) = self.groups[g], self.groups[h]
        kinds = (ki, kj) in ((0, 1), (1, 0), (2, 2))
        return kinds and self.active(i, j)

    def k(self, i, j, T):
        if not self.active(i, j):
            return mp.mpf(0)
        ci, cj = self.comps[i], self.comps[j]
        p = self.pair_of(i, j)
        bij = (mp.mpf(ci["b"]) + mp.mpf(cj["b"])) / 2
        if p is not None:
            return bij * p["beta_f"](T) * (mp.exp(p["eps_f"](T) / T) - 1)
        if self.rule == "ecr":
            kii = mp.mpf(ci["b"]) * mp.mpf(ci["beta"]) * (mp.exp(mp.mpf(ci["eps"]) / T) - 1)
            kjj = mp.mpf(cj["b"]) * mp.mpf(cj["beta"]) * (mp.exp(mp.mpf(cj["eps"]) / T) - 1)
            return mp.sqrt(kii * kjj)
        eps = (mp.mpf(ci["eps"]) + mp.mpf(cj["eps"])) / 2
        beta = mp.sqrt(mp.mpf(ci["beta"]) * mp.mpf(cj["beta"]))
        return bij * beta * (mp.exp(eps / T) - 1)

    def delta(self, T, V, n):
        B = sum(ni * mp.mpf(c["b"]) for ni, c in zip(n, self.comps))
        g = 1 / (1 - mp.mpf("1.9") * B / (4 * V))
        nc = len(self.comps)
        return [[g * self.k(i, j, T) for j in range(nc)] for i in range(nc)]

    def x(self, T, V, n):
        d = self.delta(T, V, n)
        G = len(self.groups)
        w = [n[i] * m for i, _, m in self.groups]
        c = [[self.bonds(g, h) for h in range(G)] for g in range(G)]
        dd = [[d[self.groups[g][0]][self.groups[h][0]] for h in range(G)] for g in range(G)]
        x = [mp.mpf(1)] * G
        for _ in range(8):
            x = [1 / (1 + sum(w[h] * x[h] * dd[g][h] for h in range(G) if c[g][h]) / V) for g in range(G)]
        for _ in range(200):
            s = [sum(w[h] * x[h] * dd[g][h] for h in range(G) if c[g][h]) / V for g in range(G)]
            r = mp.matrix([x[g] * (1 + s[g]) - 1 for g in range(G)])
            J = mp.matrix(G, G)
            for g in range(G):
                for h in range(G):
                    J[g, h] = (1 + s[g] if g == h else 0) + (x[g] * w[h] * dd[g][h] / V if c[g][h] else 0)
            step = mp.lu_solve(J, -r)
            x = [x[g] + step[g] for g in range(G)]
            if max(abs(step[g]) for g in range(G)) < mp.mpf(10) ** -45:
                return x
        raise RuntimeError(f"{self.name}: X did not converge")

    def f(self, T, V, n):
        x = self.x(T, V, n)
        return sum(n[i] * m * (mp.log(x[g]) - x[g] / 2 + mp.mpf(1) / 2) for g, (i, _, m) in enumerate(self.groups))


def row(case, T, V, n):
    T, V, n = mp.mpf(T), mp.mpf(V), [mp.mpf(v) for v in n]
    nc = len(n)
    k = nc + 2

    def F(*a):
        return case.f(a[0], a[1], list(a[2:]))

    at = [T, V] + n
    first = []
    for p in range(k):
        o = [0] * k
        o[p] = 1
        first.append(mp.diff(F, at, tuple(o)))
    second = [[None] * k for _ in range(k)]
    for p in range(k):
        for q in range(p, k):
            o = [0] * k
            o[p] += 1
            o[q] += 1
            second[p][q] = second[q][p] = mp.diff(F, at, tuple(o))
    fl = lambda v: float(v)
    return dict(T=float(T), V=float(V), n=[float(v) for v in n], X=[fl(v) for v in case.x(T, V, n)],
                f=fl(case.f(T, V, n)), f_t=fl(first[0]), f_v=fl(first[1]), f_n=[fl(v) for v in first[2:]],
                f_tt=fl(second[0][0]), f_tv=fl(second[0][1]), f_vv=fl(second[1][1]),
                f_tn=[fl(second[0][2 + i]) for i in range(nc)], f_vn=[fl(second[1][2 + i]) for i in range(nc)],
                f_nn=[fl(second[2 + i][2 + j]) for i in range(nc) for j in range(nc)])


# CPA's parameters (Kontogeorgis et al.; b in m3/mol, eps/R in K): methanol
# 2B, water 4C (and 3B), acetic acid 1A; benzene and n-hexane inert, benzene
# solvating water through a cross pair. Values are of the papers' size; the
# term is what's checked, not the compounds.
METHANOL = dict(name="methanol", na=1, nb=1, nc=0, b=3.09e-5, eps=2957.8, beta=0.0161)
WATER4C = dict(name="water", na=2, nb=2, nc=0, b=1.4515e-5, eps=2003.2, beta=0.0692)
WATER3B = dict(WATER4C, na=1, nb=2)
ACID = dict(name="acetic acid", na=0, nb=0, nc=1, b=4.68e-5, eps=4027.0, beta=0.0045)
BENZENE = dict(name="benzene", na=0, nb=1, nc=0, b=7.499e-5, eps=0.0, beta=0.0)
HEXANE = dict(name="n-hexane", na=0, nb=0, nc=0, b=1.0789e-4, eps=0.0, beta=0.0)

SOLVATION = dict(i=0, j=1, eps="1001.6 K", beta="0.079",
                 eps_f=lambda T: mp.mpf("1001.6"), beta_f=lambda T: mp.mpf("0.079"))
SOLVATION_T = dict(i=0, j=1, eps="1001.6 K", beta="0.079 + 2e-4*((T in K) - 300)",
                   eps_f=lambda T: mp.mpf("1001.6"), beta_f=lambda T: mp.mpf("0.079") + mp.mpf("2e-4") * (T - 300))

CASES = [
    Case("methanol 2B", [METHANOL], "cr1", [], [(298.15, 4.1e-5, [1.0]), (450.0, 4.6e-5, [1.0]), (400.0, 0.03, [1.0])]),
    Case("water 4C", [WATER4C], "cr1", [], [(298.15, 1.81e-5, [1.0]), (500.0, 2.2e-5, [1.0]), (373.15, 0.03, [1.0])]),
    Case("water 3B", [WATER3B], "cr1", [], [(298.15, 1.81e-5, [1.0]), (373.15, 0.03, [1.0])]),
    Case("acetic acid 1A", [ACID], "cr1", [], [(300.0, 5.8e-5, [1.0]), (420.0, 0.03, [1.0])]),
    Case("water-methanol CR-1", [WATER4C, METHANOL], "cr1", [],
         [(320.0, 2.9e-5, [0.4, 0.6]), (340.0, 0.025, [0.7, 0.3])]),
    Case("water-methanol ECR", [WATER4C, METHANOL], "ecr", [], [(320.0, 2.9e-5, [0.4, 0.6])]),
    Case("water-benzene solvation", [WATER4C, BENZENE], "cr1", [SOLVATION], [(330.0, 5.5e-5, [0.3, 0.7])]),
    Case("water-benzene solvation in T", [WATER4C, BENZENE], "cr1", [SOLVATION_T], [(360.0, 5.6e-5, [0.3, 0.7])]),
    Case("water-hexane-methanol", [WATER4C, HEXANE, METHANOL], "cr1", [],
         [(310.0, 6.0e-5, [0.3, 0.5, 0.2]), (310.0, 6.0e-5, [0.4, 0.6, 0.0])]),
]


def main():
    out = Path(__file__).resolve().parent.parent / "testdata" / "m12_association.json"
    cases = []
    for c in CASES:
        comps = [{k: v for k, v in x.items()} for x in c.comps]
        pairs = [{k: v for k, v in p.items() if not k.endswith("_f")} for p in c.pairs]
        rows = []
        for T, V, n in c.states:
            rows.append(row(c, T, V, n))
            print(f"  {c.name} {T} K {V} m3 {n}", file=sys.stderr)
        cases.append(dict(name=c.name, comps=comps, rule=c.rule, pairs=pairs, states=rows))
    data = dict(source=("tools/gen_m12_association.py: Wertheim's term (Michelsen and Hendriks' form) on CPA's "
                        "contact value, X and F by mpmath at 50 digits, derivatives by mpmath's differentiation"),
                cases=cases)
    out.write_bytes((json.dumps(data, indent=1, ensure_ascii=False) + "\n").encode("utf-8"))
    print(f"wrote {out}", file=sys.stderr)


if __name__ == "__main__":
    main()
