# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["thermo==0.6.1"]
# ///
"""M12 step 7's reference (D11, criterion 5): PSRK's UNIFAC table and
thermo 0.6.1's PSRK.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_psrk.py

writes testdata/m12_psrk_table.json:

- `table`: thermo's PSRK table (PSRKSG's subgroups, PSRKMG's main groups,
  PSRKIP's a, b, c by main group) with the papers' digits put back where
  thermo's are the same number rounded or in float32 (step 0, "The
  papers"): Horstmann et al. 2005's Table 2, six values, and Holderbaum and
  Gmehling 1991's Table 4, five b and CO2-H2's a (3048.9, float32 in thermo). Each is in `corrections`. The rest of the
  matrix is in no paper in hand, and stays thermo's.
- `holderbaum1991` and `horstmann2005`: the papers' tables as printed
  (Table 3's gas groups and Table 4's pairs, c as printed x100; Table 1's
  new subgroups and Table 2's pairs), typed from the papers, which stay out
  of the repository, for the test to hold the table against, with each
  difference that's left named in `kept`: later revisions thermo has, and
  CO-CH4's a, unsettled.
- `pure`: Holderbaum and Gmehling's Table 1, the Mathias-Copeman constants
  for SRK of the compounds the tests use (c1, c2, c3; Tc K, Pc bar), and
  thermo's docstring's n-hexane and CO2.
- `states`: thermo's PSRK (MHV1 with A1 = -0.64663 on SRK, Mathias-Copeman
  alpha truncated above Tc) at a few mixtures: a alpha with its first two
  T-derivatives, b, and the volume roots; and thermo's UNIFAC on the table
  there, ln gamma and its T-derivatives, for the activity side alone.
"""
import json
import sys
from pathlib import Path

from thermo.eos_mix import PSRK
from thermo.unifac import PSRKIP, PSRKMG, PSRKSG, UNIFAC

# Holderbaum and Gmehling 1991, Table 3: the gas groups' R and Q.
# The paper prints no subgroup numbers: these are the table's (PSRKSG's).
HG_T3 = {"CO2": (117, 1.300, 0.982), "CH4": (118, 1.129, 1.124), "N2": (115, 0.856, 0.930),
         "H2S": (114, 1.235, 1.202), "H2": (113, 0.416, 0.571), "CO": (112, 0.711, 0.828)}
# Table 4: n, m, a_nm, a_mn, b_nm, b_mn, c_nm x100, c_mn x100, by the groups'
# names; CH2 is main group 1.
HG_T4 = """CO CH2 165.81 -78.389 -1.1490 1.8727 0.0 0.0
CO CH4 71.623 62.419 0 0 0 0
CO CO2 4.2038 161.54 0 0 0 0
CO H2S 116.97 665.70 0 0 0 0
CO H2 494.67 863.18 -8.1869 -12.309 4.7180 4.6316
CO N2 6.4230 25.060 0.57946 -0.77261 0 0
H2S CH2 742.31 893.01 -5.7074 -3.1342 1.2651 0.13022
H2S CH4 295.70 91.023 0 0 0 0
H2S CO2 114.96 78.980 0 0 0 0
H2S N2 648.20 862.84 -0.30072 -2.1569 0 0
N2 CH2 -101.96 527.33 0.68629 -2.1596 -0.20660 0.43234
N2 CH4 11.865 64.108 0 0 0 0
N2 CO2 694.28 -580.82 -3.0173 3.6997 0 0
N2 H2 77.701 247.42 0 0 0 0
CO2 CH2 -38.672 919.80 0.86149 -3.9132 -0.17906 0.46309
CO2 CH4 73.563 196.16 0 0 0 0
CO2 H2 838.06 3048.9 -1.0158 -10.247 0 0
H2 CH2 361.79 175.92 -1.0651 1.1966 0 0
H2 CH4 128.55 253.92 0 0 0 0
CH4 CH2 68.141 -39.101 -0.73860 0.84587 0 0"""

# Horstmann et al. 2005, Table 1: the new subgroups (main, sub, name, R, Q).
HO_T1 = [(78, 142, "F2", 0.7500, 0.8800), (79, 143, "Cl2", 1.5300, 1.4400), (80, 144, "Br2", 1.9000, 1.6600),
         (81, 145, "HCN", 1.2000, 1.1900), (82, 146, "NO2", 1.0000, 1.1000), (83, 147, "CF4", 1.7800, 1.8200),
         (84, 148, "O3", 1.1000, 1.2700), (85, 149, "ClNO", 1.4800, 1.3400)]
# Table 2: i, j, a_ij, b_ij, c_ij, a_ji, b_ji, c_ji by main group (None
# where the paper leaves the column empty).
N = None
HO_T2 = [
    (1, 67, 205.51, N, N, 7.1644, N, N), (1, 79, 678.27, N, N, -284.66, N, N),
    (1, 83, 184.05, N, N, 12.039, N, N), (1, 85, 562.89, N, N, -134.73, N, N),
    (2, 83, 372.06, -0.9896, N, 497.34, -1.6778, N), (3, 55, 998.74, -1.6454, N, 534.6, -0.8484, N),
    (3, 83, 87.262, N, N, 3329.2, N, N), (4, 55, 594.75, N, N, 432.46, N, N),
    (4, 63, 348.35, N, N, -16.621, N, N), (4, 83, 3339.6, N, N, -68.983, N, N),
    (5, 61, -111.34, N, N, 3156.0, N, N), (5, 83, 4479.8, N, N, 4760.3, N, N),
    (6, 59, 213.64, N, N, -8.5326, N, N), (6, 81, 101.79, N, N, -101.54, N, N),
    (7, 57, -1573.2, 11.993, -0.01225, -1149.1, 5.8604, -0.005122), (7, 80, 525.98, N, N, 944.1, N, N),
    (7, 81, 261.73, N, N, 79.524, N, N), (11, 85, 39.903, N, N, -98.18, N, N),
    (13, 55, 322.12, N, N, -106.55, N, N), (13, 61, -96.1, N, N, -178.3, N, N),
    (14, 55, 43.048, N, N, 49.145, N, N), (15, 55, 17.885, N, N, 27.888, N, N),
    (16, 55, 74.728, N, N, -45.258, N, N), (18, 65, -442.89, N, N, -369.7, N, N),
    (18, 85, 0.09021, N, N, -75.338, N, N), (19, 58, 434.74, N, N, -7.7389, N, N),
    (19, 81, -245.39, N, N, 188.14, N, N), (20, 57, 1102.1, N, N, 698.17, N, N),
    (20, 61, -85.001, N, N, 671.59, N, N), (21, 56, -6.3973, N, N, 41.589, N, N),
    (22, 56, 337.09, N, N, -132.38, N, N), (22, 63, 284.02, N, N, 288.17, N, N),
    (23, 51, 126.47, N, N, -291.14, N, N), (23, 55, -237.66, N, N, 709.31, N, N),
    (23, 85, 81.611, N, N, -36.23, N, N), (24, 62, 589.06, N, N, 290.17, N, N),
    (24, 80, -34.521, N, N, 236.96, N, N), (25, 55, 347.79, N, N, 152.67, N, N),
    (25, 61, 69.383, N, N, 157.35, N, N), (28, 57, 214.1, N, N, 42.987, N, N),
    (28, 61, 162.98, N, N, 14.907, N, N), (28, 62, 774.56, N, N, 353.99, N, N),
    (29, 57, 338.87, -0.8372, N, 26.901, 0.8674, N), (29, 61, -0.1486, N, N, 87.264, N, N),
    (31, 51, 137.27, N, N, 156.35, N, N), (31, 60, 1390.3, N, N, -150.8, N, N),
    (31, 61, 521.38, N, N, -186.4, N, N), (34, 35, 137.4, N, N, -121.0, N, N),
    (34, 44, -22.589, N, N, -125.98, N, N), (36, 81, 8.7996, N, N, -67.392, N, N),
    (37, 65, 365.54, N, N, -43.958, N, N), (38, 83, 37.65, N, N, -4.7649, N, N),
    (40, 56, 332.65, N, N, -213.34, N, N), (40, 62, 330.73, N, N, 136.8, N, N),
    (40, 83, 288.2, N, N, -158.17, N, N), (48, 57, 350.68, -0.5043, N, 146.01, 0.003833, N),
    (48, 61, -151.94, N, N, -20.807, N, N), (56, 67, -108.91, N, N, 144.4, N, N),
    (56, 68, 38.274, N, N, 198.92, N, N), (56, 79, 234.93, N, N, 109.11, N, N),
    (57, 61, 511.99, -1.1761, N, 278.1, -0.23, N), (57, 83, 72.986, N, N, 142.06, N, N),
    (58, 84, 448.22, -3.535, N, 373.66, -2.6684, N), (59, 83, 97.117, N, N, -58.35, N, N),
    (60, 83, 19.597, -0.001177, N, 85.38, -0.3801, N), (62, 83, 166.92, 5.4092, N, 522.68, -1.5559, N),
    (65, 79, 308.78, -0.9455, N, 471.48, -0.3501, N), (66, 82, 4516.5, 140.84, N, -3859.3, 4.0664, N),
    (67, 68, 0.792, N, N, 280.06, N, N), (68, 83, -243.01, N, N, 534.14, N, N),
    (69, 78, 168.03, N, N, 273.45, N, N), (73, 78, 158.2, N, N, 630.21, N, N),
    (73, 79, 515.25, N, N, 783.19, N, N), (74, 79, 2.0069, N, N, 132.0, N, N),
    (79, 85, 584.43, N, N, -205.3, N, N),
]

# Holderbaum and Gmehling's Table 1 (Tc K, Pc bar, c1, c2, c3), the
# compounds the tests use; n-hexane's is thermo's docstring's too.
PURE = {
    "methane": (190.6, 46.0, 0.4926, 0.0, 0.0),
    "methanol": (512.6, 81.0, 1.4371, -0.7994, 0.3278),
    "carbon dioxide": (304.2, 73.8, 0.8252, 0.2515, -1.7039),
    "ethane": (305.4, 48.8, 0.6326, 0.0407, -0.2626),
    "acetone": (508.1, 47.0, 0.9795, -0.2747, 0.2784),
    "propane": (369.8, 42.5, 0.7152, -0.1625, 0.4284),
    "n-hexane": (507.4, 29.7, 1.1061, -1.4411, 2.9173),
    "water": (647.3, 220.5, 1.0783, -0.5832, 0.5462),
    "nitrogen": (126.2, 33.9, 0.5427, 0.0, 0.0),
}
# Each compound's PSRK subgroups.
GROUPS = {"methane": {118: 1}, "methanol": {15: 1}, "carbon dioxide": {117: 1}, "ethane": {1: 2},
          "acetone": {1: 1, 18: 1}, "propane": {1: 2, 2: 1}, "n-hexane": {1: 2, 2: 4}, "water": {16: 1},
          "nitrogen": {115: 1}}
# The acentric factors thermo's PSRK takes but doesn't use (its alpha is
# Mathias-Copeman's); the docstring's two, 0 for the rest.
OMEGA = {"carbon dioxide": 0.2252, "n-hexane": 0.2975}

# thermo's docstring's critical pressures, bar, for its state.
DOCSTRING_PC = {"carbon dioxide": 73.7646, "n-hexane": 30.14419}

# (names, x, T, P, Pc in place of Table 1's): the docstring's state first.
STATES = [
    (["carbon dioxide", "n-hexane"], [0.5, 0.5], 313.0, 1e6, DOCSTRING_PC),
    (["carbon dioxide", "n-hexane"], [0.2, 0.8], 400.0, 3e6),
    (["methane", "methanol"], [0.1, 0.9], 300.0, 5e6),
    (["acetone", "water"], [0.3, 0.7], 373.0, 2e5),
    (["methane", "carbon dioxide", "n-hexane"], [0.3, 0.2, 0.5], 350.0, 4e6),
    (["nitrogen", "propane", "methanol", "water"], [0.05, 0.25, 0.3, 0.4], 330.0, 1e6),
]


def table_value(m, n):
    return PSRKIP.get(m, {}).get(n)


def close(a, b):
    return abs(a - b) <= 1e-9 * max(1.0, abs(a))


def main():
    out = Path(__file__).resolve().parent.parent / "testdata" / "m12_psrk_table.json"
    mains = {g.group: g.main_group_id for g in PSRKSG.values()}
    ip = {m: {n: list(v) for n, v in row.items()} for m, row in PSRKIP.items()}
    corrections = []

    def put_back(m, n, k, paper, source):
        old = ip[m][n][k]
        assert not close(paper, old) and abs(paper - old) <= 1e-3 * max(1.0, abs(paper)), (m, n, k, paper, old)
        ip[m][n][k] = paper
        corrections.append(dict(i=m, j=n, which="abc"[k], paper=paper, thermo=old, source=source))

    # Holderbaum and Gmehling's five b, which thermo rounds to four
    # decimals, and Horstmann et al.'s six: three in float32, three rounded.
    hg = []
    for line in HG_T4.splitlines():
        a, b, anm, amn, bnm, bmn, cnm, cmn = line.split()
        n, m = mains[a], mains[b]
        hg.append(dict(i=n, j=m, gi=a, gj=b, a_ij=float(anm), a_ji=float(amn), b_ij=float(bnm), b_ji=float(bmn),
                       c_ij=float(cnm) / 100, c_ji=float(cmn) / 100))
    for p in hg:
        for (i, j, pre) in ((p["i"], p["j"], "ij"), (p["j"], p["i"], "ji")):
            t = table_value(i, j)
            for k, w in enumerate("abc"):
                v = p[w + "_" + pre]
                if close(v, t[k]):
                    continue
                if abs(v - t[k]) <= 1e-6 * abs(v):
                    put_back(i, j, k, v, "Holderbaum and Gmehling 1991, Table 4 (thermo: float32)")
                elif k == 1 and close(p["a_" + pre], t[0]) and abs(round(v, 4) - t[1]) <= 1e-12:
                    put_back(i, j, k, v, "Holderbaum and Gmehling 1991, Table 4 (thermo: four decimals)")
    for (i, j, aij, bij, cij, aji, bji, cji) in HO_T2:
        for (m, n, vals) in ((i, j, (aij, bij, cij)), (j, i, (aji, bji, cji))):
            t = table_value(m, n)
            for k, v in enumerate(vals):
                if v is None or close(v, t[k]):
                    continue
                why = ("Horstmann et al. 2005, Table 2 (thermo: float32)" if abs(v - t[k]) <= 1e-6 * abs(v)
                       else "Horstmann et al. 2005, Table 2 (thermo: four decimals)")
                put_back(m, n, k, v, why)
    # What's left between the papers and the table: later revisions thermo
    # has, and CO-CH4's a.
    kept = []
    for p in hg:
        for (i, j, pre) in ((p["i"], p["j"], "ij"), (p["j"], p["i"], "ji")):
            v = ip[i][j]
            paper = (p["a_" + pre], p["b_" + pre], p["c_" + pre])
            if not all(close(x, y) for x, y in zip(paper, v)):
                kept.append(dict(i=i, j=j, paper=list(paper), table=v))
    for (i, j, aij, bij, cij, aji, bji, cji) in HO_T2:
        for (m, n, vals) in ((i, j, (aij, bij, cij)), (j, i, (aji, bji, cji))):
            assert all(v is None or close(v, w) for v, w in zip(vals, ip[m][n])), (m, n)
    print(f"corrections {len(corrections)}, kept {len(kept)}", file=sys.stderr)
    for k in kept:
        print("  kept", k, file=sys.stderr)
    assert len(corrections) == 12 and len(kept) == 7, (len(corrections), len(kept))

    for name, (k, r, q) in HG_T3.items():
        assert PSRKSG[k].group.upper() == name.upper(), (name, k, PSRKSG[k].group)
    sub = sorted(PSRKSG)
    table = dict(
        subgroups=[dict(id=k, name=PSRKSG[k].group, main=PSRKSG[k].main_group_id, r=PSRKSG[k].R, q=PSRKSG[k].Q)
                   for k in sub],
        mains=[dict(id=k, name=v[0]) for k, v in sorted(PSRKMG.items())],
        interactions=[[m, n] + ip[m][n] for m in sorted(ip) for n in sorted(ip[m])])

    states = []
    # thermo's UNIFAC on the table as corrected, so that both sides have
    # one table.
    corrected = {m: {n: tuple(v) for n, v in row.items()} for m, row in ip.items()}
    for names, x, T, P, *pc_over in STATES:
        pc_over = pc_over[0] if pc_over else {}
        tcs = [PURE[c][0] for c in names]
        pcs = [pc_over.get(c, PURE[c][1]) * 1e5 for c in names]
        mc = [[PURE[c][4], PURE[c][3], PURE[c][2], 1.0] for c in names]
        om = [OMEGA.get(c, 0.0) for c in names]
        ge = UNIFAC.from_subgroups(T=T, xs=x, chemgroups=[GROUPS[c] for c in names], subgroups=PSRKSG,
                                   interaction_data=corrected, version=0)
        eos = PSRK(Tcs=tcs, Pcs=pcs, omegas=om, zs=x, alpha_coeffs=mc, ge_model=ge, T=T, P=P)
        a, da, d2a = eos.a_alpha_and_derivatives(T)
        roots = sorted(v for v in (getattr(eos, "V_l", None), getattr(eos, "V_g", None)) if v is not None)
        comps = [dict(name=c, tc=tc, pc=pc, c1=PURE[c][2], c2=PURE[c][3], c3=PURE[c][4],
                      groups=[[g, k] for g, k in GROUPS[c].items()]) for c, tc, pc in zip(names, tcs, pcs)]
        states.append(dict(comps=comps, x=x, T=T, P=P, a_alpha=a, da_alpha_dT=da, d2a_alpha_dT2=d2a, b=eos.b,
                           volumes=roots, ln_gamma=list(ge.lngammas()), dln_gamma_dT=list(ge.dlngammas_dT()),
                           d2ln_gamma_dT2=list(ge.d2lngammas_dT2())))
        print(f"  {names} {T} K {P} Pa: a alpha {a}, roots {roots}", file=sys.stderr)

    data = dict(
        source=("tools/gen_m12_psrk.py: thermo 0.6.1's PSRK table (PSRKSG, PSRKMG, PSRKIP) with the papers' "
                "digits put back where thermo's are them rounded or in float32; the papers' tables as typed; "
                "thermo's PSRK and UNIFAC at a few states"),
        table=table, corrections=corrections, kept=kept,
        holderbaum1991=dict(table3=[dict(name=k, id=v[0], r=v[1], q=v[2]) for k, v in HG_T3.items()], table4=hg),
        horstmann2005=dict(table1=[dict(main=m, id=s, name=nm, r=r, q=q) for m, s, nm, r, q in HO_T1],
                           table2=[dict(i=r[0], j=r[1], ij=list(r[2:5]), ji=list(r[5:8])) for r in HO_T2]),
        pure=[dict(name=k, tc=v[0], pc=v[1] * 1e5, c1=v[2], c2=v[3], c3=v[4], groups=[[g, c] for g, c in
                                                                                     GROUPS[k].items()])
              for k, v in PURE.items()],
        states=states)
    out.write_bytes((json.dumps(data, indent=1, ensure_ascii=False) + "\n").encode("utf-8"))
    print(f"wrote {out}", file=sys.stderr)


if __name__ == "__main__":
    main()
