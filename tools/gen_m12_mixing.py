# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["mpmath==1.3.0"]
# ///
"""M12 step 6's and 7's reference (criterion 5): the EoS/gE mixing rules
by mpmath, each written from its paper.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_mixing.py

writes testdata/m12_mixing.json. Every rule is a cubic,

    F = -N ln(1 - B/V) - Q f(V, B),  f = ln((V + d1 B)/(V + d2 B)) / (B (d1 - d2)),

Q = n^2 a/RT, with the pure a_i(T) and b_i of the cubic (SRK or PR, Omega_a
and Omega_b solved here at 40 digits), alpha_i = a_i/(b_i R T), and gE/RT
= sum x_i ln gamma_i from the activity model at x = n/N:

- Huron and Vidal 1979: b = sum x_i b_i, alpha = sum x_i alpha_i - gE/(RT L),
  L = ln((1 + d1)/(1 + d2))/(d1 - d2), the cubic's own (ln 2 for SRK).
- MHV1 (Michelsen 1990): alpha = sum x_i alpha_i + (gE/RT + sum x_i
  ln(b/b_i))/q1, q1 -0.593 for SRK, -0.53 for PR.
- MHV2 (Dahl and Michelsen 1990): q1 (alpha - sum x alpha_i) + q2 (alpha^2 -
  sum x alpha_i^2) = gE/RT + sum x ln(b/b_i), q1 -0.478, q2 -0.0047 (SRK),
  alpha the root that is alpha_i for pure i.
- Wong and Sandler 1992: b - a/RT = sum_ij x_i x_j (b - a/RT)_ij with
  (b - a/RT)_ij = ((b_i - a_i/RT) + (b_j - a_j/RT))(1 - k_ij)/2, and a/(bRT) =
  sum x_i alpha_i + gE/(C RT), C = -L (ln(sqrt 2 - 1)/sqrt 2 for PR).
- PSRK (Holderbaum and Gmehling 1991): MHV1 with A1 = -0.64663 on SRK, the
  Mathias-Copeman alpha (only c1 above Tc), and UNIFAC on PSRK's table
  (testdata/m12_psrk_table.json, which tools/gen_m12_psrk.py writes).

The activity models: NRTL, tau_ij = a + b/T and alpha_ij = a + s (T/300 K - 1),
and UNIFAC in its original form (Fredenslund et al.) with psi = exp(-(a + b T
+ c T^2)/T), each by its formula at 40 digits. F's first and second
derivatives in T, V and n are mpmath's differentiation of F.
"""
import json
import sys
from pathlib import Path

import mpmath as mp

mp.mp.dps = 40
R = mp.mpf("8.31446261815324")
ROOT = Path(__file__).resolve().parent.parent


def critical(d1, d2):
    """Omega_a and Omega_b of the cubic with d1, d2, as thermo's cubic.v
    finds them: the cubic in Z matched to (Z - Zc)^3."""
    s, m = d1 + d2, d1 * d2

    def eq(b):
        zc = (1 - (s - 1) * b) / 3
        a = 3 * zc * zc - m * b * b + s * b * (b + 1)
        return m * b * b * (b + 1) + a * b - zc ** 3

    b = mp.findroot(eq, (mp.mpf("1e-6"), mp.mpf("0.3")), solver="bisect")
    zc = (1 - (s - 1) * b) / 3
    return 3 * zc * zc - m * b * b + s * b * (b + 1), b


KINDS = {"srk": (mp.mpf(1), mp.mpf(0)), "pr": (1 + mp.sqrt(2), 1 - mp.sqrt(2))}


def lam(kind):
    d1, d2 = KINDS[kind]
    return mp.log((1 + d1) / (1 + d2)) / (d1 - d2)


def sqrt_alpha(c, kind, tr):
    """sqrt(alpha) as thermo's Alpha.root gives it: Soave's by the
    equation's own m(omega), or Mathias-Copeman's, truncated at Tc."""
    u = 1 - mp.sqrt(tr)
    if "mc" in c:
        c1, c2, c3 = (mp.mpf(v) for v in c["mc"])
        if tr >= 1:
            c2 = c3 = 0
        return 1 + u * (c1 + u * (c2 + u * c3))
    w = mp.mpf(c["omega"])
    m = (mp.mpf("0.480") + mp.mpf("1.574") * w - mp.mpf("0.176") * w * w if kind == "srk"
         else mp.mpf("0.37464") + mp.mpf("1.54226") * w - mp.mpf("0.26992") * w * w)
    return 1 + m * u


def nrtl(ge, T, x):
    nc = len(x)
    tau = [[mp.mpf(0)] * nc for _ in range(nc)]
    al = [[mp.mpf(0)] * nc for _ in range(nc)]
    for p in ge["pairs"]:
        i, j = p["i"], p["j"]
        tau[i][j] = mp.mpf(p["tau_ij"][0]) + mp.mpf(p["tau_ij"][1]) / T
        tau[j][i] = mp.mpf(p["tau_ji"][0]) + mp.mpf(p["tau_ji"][1]) / T
        al[i][j] = al[j][i] = mp.mpf(p["alpha"][0]) + mp.mpf(p["alpha"][1]) * (T / 300 - 1)
    G = [[mp.exp(-al[i][j] * tau[i][j]) for j in range(nc)] for i in range(nc)]
    out = []
    for i in range(nc):
        s1 = sum(tau[j][i] * G[j][i] * x[j] for j in range(nc))
        d1 = sum(G[k][i] * x[k] for k in range(nc))
        t = s1 / d1
        for j in range(nc):
            dj = sum(G[k][j] * x[k] for k in range(nc))
            t += x[j] * G[i][j] / dj * (tau[i][j] - sum(x[m] * tau[m][j] * G[m][j] for m in range(nc)) / dj)
        out.append(t)
    return out


class Unifac:
    def __init__(self, table, groups):
        sub = {s["id"]: s for s in table["subgroups"]}
        self.ip = {(r[0], r[1]): r[2:] for r in table["interactions"]}
        self.ids = sorted({g for gs in groups for g, _ in gs})
        self.main = [sub[g]["main"] for g in self.ids]
        self.Q = [mp.mpf(sub[g]["q"]) for g in self.ids]
        self.nu = [[mp.mpf(dict((g, c) for g, c in gs).get(k, 0)) for k in self.ids] for gs in groups]
        self.r = [sum(nu[k] * mp.mpf(sub[g]["r"]) for k, g in enumerate(self.ids)) for nu in self.nu]
        self.q = [sum(nu[k] * self.Q[k] for k in range(len(self.ids))) for nu in self.nu]

    def psi(self, T):
        ng = len(self.ids)
        out = [[mp.mpf(1)] * ng for _ in range(ng)]
        for k in range(ng):
            for l in range(ng):
                if self.main[k] != self.main[l]:
                    a, b, c = (mp.mpf(v) for v in self.ip[(self.main[k], self.main[l])])
                    out[k][l] = mp.exp(-(a + b * T + c * T * T) / T)
        return out

    def lngroups(self, psi, x):
        ng = len(self.ids)
        X = [sum(self.nu[i][k] * x[i] for i in range(len(x))) for k in range(ng)]
        tot = sum(X)
        X = [v / tot for v in X]
        th = [self.Q[k] * X[k] for k in range(ng)]
        st = sum(th)
        th = [v / st for v in th]
        S = [sum(th[m] * psi[m][k] for m in range(ng)) for k in range(ng)]
        return [self.Q[k] * (1 - mp.log(S[k]) - sum(th[m] * psi[k][m] / S[m] for m in range(ng)))
                for k in range(ng)]

    def __call__(self, T, x):
        nc = len(x)
        psi = self.psi(T)
        lg = self.lngroups(psi, x)
        rx = sum(x[j] * self.r[j] for j in range(nc))
        qx = sum(x[j] * self.q[j] for j in range(nc))
        out = []
        for i in range(nc):
            V, F = self.r[i] / rx, self.q[i] / qx
            comb = 1 - V + mp.log(V) - 5 * self.q[i] * (1 - V / F + mp.log(V / F))
            pure = self.lngroups(psi, [mp.mpf(1) if j == i else mp.mpf(0) for j in range(nc)])
            res = sum(self.nu[i][k] * (lg[k] - pure[k]) for k in range(len(self.ids)))
            out.append(comb + res)
        return out


class Case:
    def __init__(self, name, kind, rule, comps, ge, states, ws=()):
        self.name, self.kind, self.rule, self.comps, self.ge, self.states = name, kind, rule, comps, ge, states
        self.ws = list(ws)
        oa, ob = critical(*KINDS[kind])
        self.ac = [oa * R * R * mp.mpf(c["tc"]) ** 2 / mp.mpf(c["pc"]) for c in comps]
        self.b = [ob * R * mp.mpf(c["tc"]) / mp.mpf(c["pc"]) for c in comps]
        self.unifac = Unifac(PSRK_TABLE, [c["groups"] for c in comps]) if ge["kind"] == "unifac" else None

    def lngamma(self, T, x):
        return self.unifac(T, x) if self.unifac else nrtl(self.ge, T, x)

    def f(self, T, V, n):
        d1, d2 = KINDS[self.kind]
        N = sum(n)
        x = [v / N for v in n]
        nc = len(n)
        al = [self.ac[i] * sqrt_alpha(c, self.kind, T / mp.mpf(c["tc"])) ** 2 / (self.b[i] * R * T)
              for i, c in enumerate(self.comps)]
        ge = sum(x[i] * g for i, g in enumerate(self.lngamma(T, x)))
        L = lam(self.kind)
        if self.rule == "ws":
            k = [[mp.mpf(0)] * nc for _ in range(nc)]
            for p in self.ws:
                k[p["i"]][p["j"]] = k[p["j"]][p["i"]] = mp.mpf(p["k"][0]) + mp.mpf(p["k"][1]) * (T / 300 - 1)
            c = [self.b[i] * (1 - al[i]) for i in range(nc)]
            D = sum(n[i] * n[j] * (c[i] + c[j]) * (1 - k[i][j]) / 2 for i in range(nc) for j in range(nc))
            W = sum(n[i] * al[i] for i in range(nc)) + N * ge / (-L)
            B = D / (N - W)
            Q = B * W
        else:
            b = sum(x[i] * self.b[i] for i in range(nc))
            B = N * b
            lnb = sum(x[i] * mp.log(b / self.b[i]) for i in range(nc))
            sa = sum(x[i] * al[i] for i in range(nc))
            if self.rule == "hv":
                am = sa - ge / L
            elif self.rule in ("mhv1", "psrk"):
                q1 = {"psrk": mp.mpf("-0.64663"), "srk": mp.mpf("-0.593"), "pr": mp.mpf("-0.53")}[
                    "psrk" if self.rule == "psrk" else self.kind]
                am = sa + (ge + lnb) / q1
            else:
                q1, q2 = mp.mpf("-0.478"), mp.mpf("-0.0047")
                phi = q1 * sa + q2 * sum(x[i] * al[i] ** 2 for i in range(nc)) + ge + lnb
                am = -2 * phi / (-q1 + mp.sqrt(q1 * q1 + 4 * q2 * phi))
            Q = B * N * am
        if not (0 < B < V):
            raise ValueError(f"{self.name}: B = {B} against V = {V}")
        f = mp.log((V + d1 * B) / (V + d2 * B)) / (B * (d1 - d2))
        return -N * mp.log(1 - B / V) - Q * f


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


PSRK_TABLE = json.loads((ROOT / "testdata" / "m12_psrk_table.json").read_text(encoding="utf-8"))["table"]

# The compounds (Tc K, Pc Pa, omega, molar mass kg/mol): Holderbaum and
# Gmehling's Table 1's Tc and Pc, each with its Mathias-Copeman constants
# for SRK where PSRK takes them, and its PSRK groups.
def comp(name, tc, pc_bar, omega, mw, groups, mc=None):
    c = dict(name=name, tc=tc, pc=pc_bar * 1e5, omega=omega, mw=mw, groups=groups)
    if mc:
        c["mc"] = mc
    return c


ACETONE = comp("acetone", 508.1, 47.0, 0.307, 0.05808, [[1, 1], [18, 1]])
WATER = comp("water", 647.3, 220.5, 0.344, 0.018015, [[16, 1]])
ETHANOL = comp("ethanol", 516.2, 63.8, 0.643, 0.04607, [[1, 1], [2, 1], [14, 1]])
METHANE = comp("methane", 190.6, 46.0, 0.011, 0.016043, [[118, 1]])
HEXANE = comp("n-hexane", 507.4, 29.7, 0.2975, 0.086178, [[1, 2], [2, 4]])
CO2 = comp("carbon dioxide", 304.2, 73.8, 0.2252, 0.04401, [[117, 1]])
METHANOL = comp("methanol", 512.6, 81.0, 0.565, 0.032042, [[15, 1]])
PSRK_CO2 = dict(CO2, pc=7.37646e6, mc=[0.8252, 0.2515, -1.7039])
PSRK_HEXANE = dict(HEXANE, pc=3.014419e6, mc=[1.1061, -1.4411, 2.9173])
PSRK_N2 = comp("nitrogen", 126.2, 33.9, 0.037, 0.028014, [[115, 1]], [0.5427, 0.0, 0.0])
PSRK_PROPANE = comp("propane", 369.8, 42.5, 0.152, 0.044097, [[1, 2], [2, 1]], [0.7152, -0.1625, 0.4284])
PSRK_METHANOL = dict(METHANOL, mc=[1.4371, -0.7994, 0.3278])
PSRK_WATER = dict(WATER, mc=[1.0783, -0.5832, 0.5462])


def nrtl_pair(i, j, tij, tji, alpha):
    return dict(i=i, j=j, tau_ij=tij, tau_ji=tji, alpha=alpha)


AW = dict(kind="nrtl", pairs=[nrtl_pair(0, 1, [-0.85, 520.0], [1.2, 120.0], [0.3, 0.0])])
EW = dict(kind="nrtl", pairs=[nrtl_pair(0, 1, [0.25, -78.0], [-0.4, 690.0], [0.29, 0.04])])
EWM = dict(kind="nrtl", pairs=[nrtl_pair(0, 1, [0.25, -78.0], [-0.4, 690.0], [0.29, 0.04]),
                               nrtl_pair(0, 2, [0.0, 300.0], [0.0, 200.0], [0.3, 0.0]),
                               nrtl_pair(1, 2, [2.0, 900.0], [1.0, 400.0], [0.2, 0.0])])
UNIFAC = dict(kind="unifac")

CASES = [
    Case("HV SRK acetone–water NRTL", "srk", "hv", [ACETONE, WATER], AW,
         [(340.0, 4.0e-5, [0.3, 0.7]), (380.0, 0.03, [0.6, 0.4])]),
    Case("HV PR ethanol–water NRTL", "pr", "hv", [ETHANOL, WATER], EW,
         [(350.0, 3.5e-5, [0.4, 0.6]), (420.0, 0.02, [0.5, 0.5])]),
    Case("MHV1 SRK acetone–water NRTL", "srk", "mhv1", [ACETONE, WATER], AW,
         [(340.0, 4.0e-5, [0.3, 0.7]), (380.0, 0.03, [0.6, 0.4])]),
    Case("MHV1 PR methane–n-hexane UNIFAC", "pr", "mhv1", [METHANE, HEXANE], UNIFAC,
         [(320.0, 1.6e-4, [0.1, 0.9]), (320.0, 2.0e-3, [0.8, 0.2])]),
    Case("MHV2 SRK acetone–water NRTL", "srk", "mhv2", [ACETONE, WATER], AW,
         [(340.0, 4.0e-5, [0.3, 0.7]), (380.0, 0.03, [0.6, 0.4])]),
    Case("MHV2 SRK carbon dioxide–methanol–water UNIFAC", "srk", "mhv2", [CO2, METHANOL, WATER], UNIFAC,
         [(330.0, 3.5e-5, [0.05, 0.45, 0.5]), (400.0, 5.0e-3, [0.7, 0.2, 0.1]), (330.0, 3.6e-5, [0.0, 0.4, 0.6])]),
    Case("WS PR acetone–water NRTL", "pr", "ws", [ACETONE, WATER], AW,
         [(340.0, 4.0e-5, [0.3, 0.7]), (380.0, 0.03, [0.6, 0.4])], ws=[dict(i=0, j=1, k=[0.25, 0.0])]),
    Case("WS PR ethanol–water–methane NRTL, kij in T", "pr", "ws", [ETHANOL, WATER, METHANE], EWM,
         [(350.0, 3.5e-5, [0.4, 0.6, 0.0]), (400.0, 2.0e-3, [0.3, 0.3, 0.4])],
         ws=[dict(i=0, j=1, k=[0.3, 0.05]), dict(i=1, j=2, k=[0.45, -0.1])]),
    Case("PSRK carbon dioxide–n-hexane", "srk", "psrk", [PSRK_CO2, PSRK_HEXANE], UNIFAC,
         [(313.0, 1.1088970573461296e-4, [0.5, 0.5]), (313.0, 1.975201536401236e-3, [0.5, 0.5])]),
    Case("PSRK nitrogen–propane–methanol–water", "srk", "psrk", [PSRK_N2, PSRK_PROPANE, PSRK_METHANOL, PSRK_WATER],
         UNIFAC, [(330.0, 5.0e-5, [0.05, 0.25, 0.3, 0.4]), (330.0, 2.3e-3, [0.05, 0.25, 0.3, 0.4])]),
]


def main():
    out = ROOT / "testdata" / "m12_mixing.json"
    cases = []
    for c in CASES:
        rows = []
        for T, V, n in c.states:
            rows.append(mp_row(c, T, V, n))
            print(f"  {c.name} {T} K {V} m3 {n}", file=sys.stderr)
        cases.append(dict(name=c.name, kind=c.kind, rule=c.rule, comps=c.comps, ge=c.ge, ws=c.ws, states=rows))
    data = dict(source=("tools/gen_m12_mixing.py: HV, MHV1, MHV2, Wong-Sandler and PSRK by mpmath at 40 digits "
                        "from their papers, on NRTL and UNIFAC (PSRK's table), F and its derivatives by "
                        "mpmath's differentiation"), cases=cases)
    out.write_bytes((json.dumps(data, indent=1, ensure_ascii=False) + "\n").encode("utf-8"))
    print(f"wrote {out}", file=sys.stderr)


if __name__ == "__main__":
    main()
