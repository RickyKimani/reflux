# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["mpmath==1.3.0", "numpy==2.2.6", "teqp==0.23.1", "feos==0.11.0"]
# ///
"""M12 step 4's reference (criterion 4): PC-SAFT by mpmath, written from
Gross and Sadowski (Ind. Eng. Chem. Res. 40, 1244-1260, 2001; 41,
5510-5515, 2002), FeOS 0.11.0's PC-SAFT and teqp 0.23.1's where they reach.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_pcsaft.py FEOS_DIR

FEOS_DIR holds FeOS's parameter files (feos-org/feos, parameters/pcsaft/,
Apache-2.0) saved as feos_gross2001.json, feos_gross2002.json,
feos_gross2002_binary.json and feos_esper2023.json; each case's records are
copied into testdata/m12_pcsaft.json, so the test needs no file of FeOS's.
Writes testdata/m12_pcsaft.json. The model, n in mol, V in m3, rho the number
density in 1/A^3 (rho = N N_A 1e-30 / V), x_i = n_i/N:

    F = N (a_hc + a_disp) + sum_g n_g m_g (ln X_g - X_g/2 + 1/2)
    d_i = sigma_i (1 - 0.12 exp(-3 eps_i/T)),  zeta_k = (pi/6) rho sum x_i m_i d_i^k
    a_hs = [3 z1 z2/(1 - z3) + z2^3/(z3 (1 - z3)^2) + (z2^3/z3^2 - z0) ln(1 - z3)] / z0
    g_ij = 1/(1 - z3) + D_ij 3 z2/(1 - z3)^2 + D_ij^2 2 z2^2/(1 - z3)^3,  D_ij = d_i d_j/(d_i + d_j)
    a_hc = mbar a_hs - sum x_i (m_i - 1) ln g_ii
    a_disp = -2 pi rho I1 m2es3 - pi rho mbar C1 I2 m2e2s3, eps_ij = sqrt(eps_i eps_j)(1 - k_ij(T)),
    sigma_ij = (sigma_i + sigma_j)/2, with Table 1's universal constants;
    Delta_ij = g_ij (sigma_i sigma_j)^(3/2) kappa_ij (exp(epsAB_ij/T) - 1) N_A 1e-30 (m3/mol),
    epsAB_ij = (epsAB_i + epsAB_j)/2, kappa_ij = sqrt(kappa_i kappa_j) (CR-1, as
    Wolbach and Sandler's with their size factor folded into (sigma_i sigma_j)^(3/2)),
    or a cross pair's own epsAB_ij(T), kappa_ij(T) (solvation).

X is solved at 40 digits by Newton on the mass action law; F's first and
second derivatives in T, V and n by mpmath's differentiation.

FeOS gives F and, through its residual properties (its dual numbers), each
derivative: F_V from P, F_n from mu, F_T from S, F_TT from Cv, F_TV from
dP/dT, F_VV from dP/dV, F_Tn from dmu/dT, F_Vn from n dP/dn_i, F_nn from n
dmu_i/dn_j. It takes constant k_ij only and no cross pairs. Its universal
constants are Gross's code's, longer than Table 1's (FEOS_A, FEOS_B), so
each state also has mpmath's model on them, "mp_feos", which FeOS's is. teqp's PC-SAFT
has no association: its Ar_nm on the non-associating cases.
"""
import json
import sys
import tempfile
from pathlib import Path

import feos
import mpmath as mp
import numpy as np
import si_units as si
import teqp

mp.mp.dps = 40
NA = mp.mpf("6.02214076e23")
KB = mp.mpf("1.380649e-23")
R = NA * KB
RF = float(R)

# Gross and Sadowski 2001, Table 1.
A = [["0.9105631445", "-0.3084016918", "-0.0906148351"],
     ["0.6361281449", "0.1860531159", "0.4527842806"],
     ["2.6861347891", "-2.5030047259", "0.5962700728"],
     ["-26.547362491", "21.419793629", "-1.7241829131"],
     ["97.759208784", "-65.255885330", "-4.1302112531"],
     ["-159.59154087", "83.318680481", "13.776631870"],
     ["91.297774084", "-33.746922930", "-8.6728470368"]]
B = [["0.7240946941", "-0.5755498075", "0.0976883116"],
     ["2.2382791861", "0.6995095521", "-0.2557574982"],
     ["-4.0025849485", "3.8925673390", "-9.1558561530"],
     ["-21.003576815", "-17.215471648", "20.642075974"],
     ["26.855641363", "192.67226447", "-38.804430052"],
     ["206.55133841", "-161.82646165", "93.626774077"],
     ["-355.60235612", "-165.20769346", "-29.666905585"]]
# FeOS 0.11.0's own, read from its library (feos.pyd) as doubles: Gross's
# code's, Table 1's to 13 or 14 digits. They move F by up to 1e-9 in a
# liquid, so FeOS is compared with this model on these, and reflux keeps
# the paper's (D7).
FEOS_A = [["0.91056314451539", "-0.3084016918272", "-0.09061483509767"],
          ["0.63612814494991", "0.18605311591713", "0.4527842806392"],
          ["2.68613478913903", "-2.50300472586548", "0.59627007280101"],
          ["-26.5473624914884", "21.4197936296668", "-1.72418291311787"],
          ["97.7592087835073", "-65.2558853303492", "-4.13021125311661"],
          ["-159.5915408656", "83.3186804808856", "13.7766318697211"],
          ["91.2977740839123", "-33.7469229297323", "-8.67284703679646"]]
FEOS_B = [["0.72409469413165", "-0.5755498075345", "0.09768831158356"],
          ["2.2382791860938", "0.69950955214436", "-0.255757498161"],
          ["-4.00258494846342", "3.89256733895307", "-9.15585615297321"],
          ["-21.00357681484648", "-17.21547164777212", "20.64207597439724"],
          ["26.8556413626615", "192.6722644652495", "-38.80443005206285"],
          ["206.5513384066188", "-161.8264616487648", "93.6267740770146"],
          ["-355.60235612207947", "-165.2076934555607", "-29.66690558514725"]]
A, B, FEOS_A, FEOS_B = ([[mp.mpf(v) for v in r] for r in x] for x in (A, B, FEOS_A, FEOS_B))


def comp(rec, tc):
    """A FeOS record as the fixture's component; Tc (ChemSep's) for D6's floor."""
    s = (rec.get("association_sites") or [{}])[0]
    return dict(name=rec["identifier"]["name"], tc=tc, m=rec["m"], sigma=rec["sigma"], eps=rec["epsilon_k"],
                na=int(s.get("na", 0)), nb=int(s.get("nb", 0)), nc=int(s.get("nc", 0)),
                eps_ab=s.get("epsilon_k_ab", 0.0), kappa=s.get("kappa_ab", 0.0), record=rec)


class Case:
    def __init__(self, name, comps, kij=(), cross=(), states=(), feos_ok=True):
        self.name, self.comps, self.kij, self.cross, self.states = name, comps, kij, cross, states
        self.feos_ok = feos_ok
        self.A, self.B = A, B
        self.teqp_ok = not any(c["na"] or c["nb"] or c["nc"] for c in comps) and all(
            p.get("const") for p in kij)
        self.groups = []
        for i, c in enumerate(comps):
            for kind, key in ((0, "na"), (1, "nb"), (2, "nc")):
                if c[key] > 0:
                    self.groups.append((i, kind, c[key]))

    @staticmethod
    def selfassoc(c):
        return ((c["na"] > 0 and c["nb"] > 0) or c["nc"] > 0) and c["kappa"] > 0 and c["eps_ab"] > 0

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
        """K_ij: Delta_ij without g_ij, m3/mol."""
        if not self.active(i, j):
            return mp.mpf(0)
        ci, cj = self.comps[i], self.comps[j]
        size = (mp.mpf(ci["sigma"]) * mp.mpf(cj["sigma"])) ** mp.mpf(1.5) * NA * mp.mpf("1e-30")
        p = self.pair_of(i, j)
        if p is not None:
            return size * p["beta_f"](T) * (mp.exp(p["eps_f"](T) / T) - 1)
        eps = (mp.mpf(ci["eps_ab"]) + mp.mpf(cj["eps_ab"])) / 2
        kappa = mp.sqrt(mp.mpf(ci["kappa"]) * mp.mpf(cj["kappa"]))
        return size * kappa * (mp.exp(eps / T) - 1)

    def f(self, T, V, n):
        nc = len(self.comps)
        N = sum(n)
        x = [v / N for v in n]
        rho = N * NA * mp.mpf("1e-30") / V
        m = [mp.mpf(c["m"]) for c in self.comps]
        sg = [mp.mpf(c["sigma"]) for c in self.comps]
        ep = [mp.mpf(c["eps"]) for c in self.comps]
        d = [sg[i] * (1 - mp.mpf("0.12") * mp.exp(-3 * ep[i] / T)) for i in range(nc)]
        z = [mp.pi / 6 * rho * sum(x[i] * m[i] * d[i] ** k for i in range(nc)) for k in range(4)]
        z0, z1, z2, z3 = z
        om = 1 - z3
        ahs = (3 * z1 * z2 / om + z2 ** 3 / (z3 * om ** 2) + (z2 ** 3 / z3 ** 2 - z0) * mp.log(om)) / z0

        def g(i, j):
            dij = d[i] * d[j] / (d[i] + d[j])
            return 1 / om + dij * 3 * z2 / om ** 2 + dij ** 2 * 2 * z2 ** 2 / om ** 3

        mbar = sum(x[i] * m[i] for i in range(nc))
        ahc = mbar * ahs - sum(x[i] * (m[i] - 1) * mp.log(g(i, i)) for i in range(nc))
        eta = z3
        i1 = sum((self.A[k][0] + (mbar - 1) / mbar * self.A[k][1] + (mbar - 1) * (mbar - 2) / mbar ** 2 * self.A[k][2]) * eta ** k
                 for k in range(7))
        i2 = sum((self.B[k][0] + (mbar - 1) / mbar * self.B[k][1] + (mbar - 1) * (mbar - 2) / mbar ** 2 * self.B[k][2]) * eta ** k
                 for k in range(7))
        s1 = s2 = mp.mpf(0)
        for i in range(nc):
            for j in range(nc):
                e = mp.sqrt(ep[i] * ep[j]) * (1 - self.k_of(i, j, T)) / T
                s = (sg[i] + sg[j]) / 2
                w = x[i] * x[j] * m[i] * m[j] * e * s ** 3
                s1 += w
                s2 += w * e
        c1 = 1 / (1 + mbar * (8 * eta - 2 * eta ** 2) / om ** 4
                  + (1 - mbar) * (20 * eta - 27 * eta ** 2 + 12 * eta ** 3 - 2 * eta ** 4) / (om * (2 - eta)) ** 2)
        adisp = -2 * mp.pi * rho * i1 * s1 - mp.pi * rho * mbar * c1 * i2 * s2
        F = N * (ahc + adisp)
        G = len(self.groups)
        if G == 0:
            return F
        w = [n[i] * mm for i, _, mm in self.groups]
        bonds = [[(self.groups[p][1], self.groups[q][1]) in ((0, 1), (1, 0), (2, 2))
                  and self.active(self.groups[p][0], self.groups[q][0]) for q in range(G)] for p in range(G)]
        if not any(any(r) for r in bonds):
            return F
        dl = [[g(self.groups[p][0], self.groups[q][0]) * self.strength(self.groups[p][0], self.groups[q][0], T)
               if bonds[p][q] else mp.mpf(0) for q in range(G)] for p in range(G)]
        X = [mp.mpf(1)] * G
        for _ in range(8):
            X = [1 / (1 + sum(w[q] * X[q] * dl[p][q] for q in range(G)) / V) for p in range(G)]
        for _ in range(200):
            s = [sum(w[q] * X[q] * dl[p][q] for q in range(G)) / V for p in range(G)]
            r = mp.matrix([X[p] * (1 + s[p]) - 1 for p in range(G)])
            J = mp.matrix(G, G)
            for p in range(G):
                for q in range(G):
                    J[p, q] = (1 + s[p] if p == q else 0) + X[p] * w[q] * dl[p][q] / V
            step = mp.lu_solve(J, -r)
            X = [X[p] + step[p] for p in range(G)]
            if max(abs(step[p]) for p in range(G)) < mp.mpf(10) ** -36:
                break
        else:
            raise RuntimeError(f"{self.name}: X did not converge")
        return F + sum(n[i] * mm * (mp.log(X[p]) - X[p] / 2 + mp.mpf(1) / 2)
                       for p, (i, _, mm) in enumerate(self.groups))

    def volume(self, T, eta, n):
        """V at which zeta_3 is eta, rounded to a double."""
        T = mp.mpf(T)
        s = sum(mp.mpf(v) * mp.mpf(c["m"]) * (mp.mpf(c["sigma"]) * (1 - mp.mpf("0.12") * mp.exp(
            -3 * mp.mpf(c["eps"]) / T))) ** 3 for v, c in zip(n, self.comps))
        return float(mp.pi / 6 * NA * mp.mpf("1e-30") * s / mp.mpf(eta))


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


def feos_eos(case, T):
    recs = []
    for c in case.comps:
        r = json.loads(json.dumps(c["record"]))
        r["identifier"]["name"] = f"c{len(recs)}"
        recs.append(r)
    binary = []
    for p in case.kij:
        binary.append({"id1": recs[p["i"]]["identifier"], "id2": recs[p["j"]]["identifier"],
                       "k_ij": float(p["f"](mp.mpf(T)))})
    with tempfile.TemporaryDirectory() as d:
        pure = Path(d) / "pure.json"
        pure.write_text(json.dumps(recs), encoding="utf-8")
        names = [r["identifier"]["name"] for r in recs]
        if binary:
            bp = Path(d) / "binary.json"
            bp.write_text(json.dumps(binary), encoding="utf-8")
            par = feos.Parameters.from_json(names, str(pure), str(bp))
        else:
            par = feos.Parameters.from_json(names, str(pure))
    return feos.EquationOfState.pcsaft(par)


def feos_row(case, T, V, n):
    eos = feos_eos(case, T)
    st = feos.State(eos, temperature=T * si.KELVIN, volume=V * si.METER ** 3, composition=np.array(n) * si.MOL)
    res = feos.Contributions.Residual
    N = sum(n)
    assert abs(N - 1.0) <= 1e-15, "FeOS's derivatives are taken at N = 1 mol"
    RT = RF * T
    J, MOL, PA, K = si.JOULE, si.MOL, si.PASCAL, si.KELVIN
    f = st.helmholtz_energy(res) / J / RT
    f_v = -(st.pressure(res) / PA) / RT
    f_n = [float(v) for v in np.asarray(st.chemical_potential(res) / (J / MOL)) / RT]
    s_res = st.entropy(res) / (J / K)
    f_t = -(s_res / RF + f) / T
    cv = st.molar_isochoric_heat_capacity(res) / (J / MOL / K) * N
    f_tt = -(cv / RF + 2 * T * f_t) / T ** 2
    dpdt = st.dp_dt(res) / (PA / K)
    f_tv = -(dpdt + RF * f_v) / RT
    # FeOS's dP/dV is per molar volume (Pa mol/m3): at N = 1 mol, per V.
    f_vv = -(st.dp_dv(res) / (PA * MOL / si.METER ** 3)) / RT
    dmudt = np.asarray(st.dmu_dt(res) / (J / MOL / K))
    f_tn = [float((dmudt[i] / RF - f_n[i]) / T) for i in range(len(n))]
    ndp = np.asarray(st.n_dp_dni(res) / PA)
    f_vn = [float(-ndp[i] / (N * RT)) for i in range(len(n))]
    ndmu = np.asarray(st.n_dmu_dni(res) / (J / MOL))
    f_nn = [float(ndmu[i][j] / (N * RT)) for i in range(len(n)) for j in range(len(n))]
    return dict(f=float(f), f_t=float(f_t), f_v=float(f_v), f_n=f_n, f_tt=float(f_tt), f_tv=float(f_tv),
                f_vv=float(f_vv), f_tn=f_tn, f_vn=f_vn, f_nn=f_nn)


def teqp_row(case, T, V, n):
    coeffs = [{"name": c["name"], "m": c["m"], "sigma_Angstrom": c["sigma"], "epsilon_over_k": c["eps"],
               "BibTeXKey": "Gross-IECR-2001"} for c in case.comps]
    nc = len(coeffs)
    model = {"coeffs": coeffs}
    if case.kij:
        kmat = [[0.0] * nc for _ in range(nc)]
        for p in case.kij:
            kmat[p["i"]][p["j"]] = kmat[p["j"]][p["i"]] = float(p["f"](mp.mpf(T)))
        model["kmat"] = kmat
    m = teqp.make_model({"kind": "PCSAFT", "model": model})
    N = sum(n)
    z = np.array([v / N for v in n])
    rho = N / V
    return {f"Ar{a}{b}": float(m.get_Arxy(a, b, T, rho, z)) for a, b in ((0, 0), (1, 0), (0, 1), (2, 0), (1, 1),
                                                                         (0, 2))}


def kconst(c, i, j):
    return dict(i=i, j=j, text=repr(c), const=True, f=lambda T: mp.mpf(repr(c)))


def build(feos_dir):
    recs = {}
    for f, tag in (("feos_gross2001.json", "gs"), ("feos_gross2002.json", "gs"), ("feos_esper2023.json", "esper")):
        for r in json.loads((feos_dir / f).read_text(encoding="utf-8")):
            recs[(tag, r["identifier"]["name"])] = r
    binary = {}
    for r in json.loads((feos_dir / "feos_gross2002_binary.json").read_text(encoding="utf-8")):
        binary[(r["id1"]["name"], r["id2"]["name"])] = r["k_ij"]

    # Tc from ChemSep (data/components), for D6's floor alone.
    def c(name, tc, tag="gs"):
        return comp(recs[(tag, name)], tc)

    methane = c("methane", 190.56)
    decane = c("decane", 617.7)
    co2 = c("carbon dioxide", 304.21)
    cyclohexane = c("cyclohexane", 553.5)
    butane = c("butane", 425.12)
    pentanol = c("1-pentanol", 588.15)
    water = c("water", 647.14)
    methanol = c("methanol", 512.64)
    ethanol = c("ethanol", 513.92)
    acetic = c("acetic acid", 594.45)
    ethoxy = c("2-ethoxyethanol", 585.0, "esper")
    butoxy = c("2-butoxyethanol", 600.0, "esper")
    octanal = c("octanal", 621.0, "esper")
    solv = dict(i=0, j=1, eps="1500 K", beta="0.01 + 2e-5*((T in K) - 300)",
                eps_f=lambda T: mp.mpf(1500), beta_f=lambda T: mp.mpf("0.01") + mp.mpf("2e-5") * (T - 300))
    kt = dict(i=0, j=1, text="0.028 + 1e-4*((T in K) - 300)",
              f=lambda T: mp.mpf("0.028") + mp.mpf("1e-4") * (T - 300))

    def st(case, rows):
        case.states = [(T, case.volume(T, eta, n), n) for T, eta, n in rows]
        return case

    return [
        st(Case("methane", [methane]), [(120.0, 0.35, [1.0]), (300.0, 0.002, [1.0]), (200.0, 0.2, [1.0])]),
        st(Case("decane", [decane]), [(400.0, 0.42, [1.0]), (600.0, 0.01, [1.0])]),
        st(Case("methane-decane-CO2", [methane, decane, co2],
                kij=[kconst(0.03, 0, 2), kconst(0.12, 1, 2)]), [(350.0, 0.3, [0.5, 0.3, 0.2]),
                                                                 (450.0, 0.02, [0.2, 0.1, 0.7])]),
        st(Case("water 2B", [water]), [(300.0, 0.45, [1.0]), (450.0, 0.002, [1.0]), (550.0, 0.3, [1.0])]),
        st(Case("methanol 2B", [methanol]), [(300.0, 0.42, [1.0]), (420.0, 0.005, [1.0])]),
        st(Case("acetic acid 2B", [acetic]), [(350.0, 0.4, [1.0])]),
        st(Case("methanol-cyclohexane", [methanol, cyclohexane],
                kij=[kconst(binary[("methanol", "cyclohexane")], 0, 1)]), [(320.0, 0.38, [0.4, 0.6]),
                                                                           (320.0, 0.01, [0.9, 0.1])]),
        st(Case("water-1-pentanol", [water, pentanol], kij=[kconst(binary[("water", "1-pentanol")], 0, 1)]),
           [(330.0, 0.4, [0.7, 0.3]), (330.0, 0.42, [0.999, 0.001])]),
        st(Case("water-methanol-ethanol", [water, methanol, ethanol]), [(340.0, 0.4, [0.5, 0.3, 0.2])]),
        st(Case("ethanol-butane, kij in T", [ethanol, butane], kij=[kt], feos_ok=False),
           [(330.0, 0.35, [0.3, 0.7])]),
        st(Case("2-ethoxyethanol 1A2B (Esper)", [ethoxy]), [(400.0, 0.4, [1.0]), (500.0, 0.01, [1.0])]),
        st(Case("2-butoxyethanol, kappa at its bound (Esper)", [butoxy]), [(420.0, 0.4, [1.0])]),
        st(Case("methanol-octanal, acceptor not bonded (Esper)", [methanol, octanal]),
           [(330.0, 0.4, [0.5, 0.5])]),
        st(Case("methanol-octanal, solvation (Esper)", [methanol, octanal], cross=[solv], feos_ok=False),
           [(330.0, 0.4, [0.5, 0.5])]),
        st(Case("water-methanol-decane, methanol absent", [water, methanol, decane]),
           [(320.0, 0.4, [0.4, 0.0, 0.6])]),
    ]


def main():
    feos_dir = Path(sys.argv[1])
    out = Path(__file__).resolve().parent.parent / "testdata" / "m12_pcsaft.json"
    cases = []
    for c in build(feos_dir):
        rows = []
        for T, V, n in c.states:
            r = mp_row(c, T, V, n)
            r["feos"] = feos_row(c, T, V, n) if c.feos_ok else None
            if c.feos_ok:
                c.A, c.B = FEOS_A, FEOS_B
                r["mp_feos"] = {k: v for k, v in mp_row(c, T, V, n).items() if k not in ("T", "V", "n")}
                c.A, c.B = A, B
            else:
                r["mp_feos"] = None
            r["teqp"] = teqp_row(c, T, V, n) if c.teqp_ok else None
            rows.append(r)
            print(f"  {c.name} {T} K {V} m3 {n}", file=sys.stderr)
        comps = [{k: v for k, v in x.items() if k != "record"} for x in c.comps]
        cases.append(dict(name=c.name, comps=comps, kij=[dict(i=p["i"], j=p["j"], k=p["text"]) for p in c.kij],
                          cross=[{k: v for k, v in p.items() if not k.endswith("_f")} for p in c.cross],
                          states=rows))
    data = dict(source=("tools/gen_m12_pcsaft.py: PC-SAFT (Gross and Sadowski 2001, 2002) by mpmath at 40 digits, "
                        "F and its derivatives by mpmath's differentiation, and on FeOS's longer universal constants (mp_feos); "
                        "FeOS 0.11.0's residual properties and "
                        "teqp 0.23.1's Ar_nm where they take the case; parameters from FeOS's gross2001, gross2002, "
                        "gross2002_binary and esper2023 files (Apache-2.0)"),
                cases=cases)
    out.write_bytes((json.dumps(data, indent=1, ensure_ascii=False) + "\n").encode("utf-8"))
    print(f"wrote {out}", file=sys.stderr)


if __name__ == "__main__":
    main()
