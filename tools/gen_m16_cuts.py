# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5", "mpmath==1.3.0"]
# ///
"""Write testdata/m16_cuts.json: petroleum cuts and distillation curves (M16's
steps 9 and 10, criterion 4).

Run from the repository root, on Windows with DWSIM 9 installed (a few seconds):

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m16_cuts.py

- published.fractions: nine petroleum fractions whose molar mass and critical point
  were measured by J. M. Lenoir and H. G. Hipkin (Hydrocarbon Processing, May 1971,
  95; J. Chem. Eng. Data 18, 195, 1973), with what Kesler and Lee's correlations give
  for each, as Table 4 of "Prediction of petroleum fraction enthalpies
  from the second (alpha) modification of the van der Waals equation" prints them
  (www.crktech.com, part 4). It gives a volume average boiling point, F, and an API
  gravity.
- published.d86: an ASTM D86 curve turned into true boiling points by the API's
  method, the example of J. P. Wauquier's Petroleum Refining 1 (Technip), p. 98 to
  104, as a user of cheresources.com copied it out (topic 10051, post 3).
- cuts: each correlation at 30 digits by mpmath, from its published form in K, bar,
  g/mol and kJ/(kg K), and by DWSIM's own functions. Kesler and Lee's Cp is as
  V. L. Malyshev and E. F. Moiseeva print it (J. Chem. Petrol. Eng. 59, 405, 2025,
  Eq. 2); DWSIM's differs from it between K 10 and 12.8, so it isn't here.
- curves: a D86 and a TBP curve cut up by mpmath, each cut's boiling point an
  integral by quadrature.
- hydrocarbons: the compounds of data/components/ a cut's estimates are measured on,
  and those left out, each with why.
"""
import datetime
import json
import os
import pathlib
import re
import sys
import tomllib

import mpmath as mp

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "testdata" / "m16_cuts.json"
mp.mp.dps = 30
ATM = mp.mpf("1.01325")  # bar

# VABP F, API, K as printed, then measured and predicted M, Tc F and Pc psia; None where
# the table has none (its first row's critical point).
FRACTIONS = [
    ("light naphtha", 196, "60.6", "102.4", "97.9", None, None, None, None),
    ("Alaska naphtha", 283, "50.5", "131", "124.5", "626.5", "616.9", "414.7", "414.9"),
    ("jet naphtha", 322, "44.4", "144", "135.9", "665", "664.0", "440", "403.9"),
    ("aromatic naphtha", 255, "34.5", "126", "106.1", "626", "624.4", "709", "551.9"),
    ("low-boiling naphtha", 267, "59.9", "120", "123", "605", "585.4", "463", "384.0"),
    ("high-boiling naphtha", 318, "54.2", "142.4", "139.5", "646", "640.0", "371", "356.0"),
    ("kerosine", 407, "43.5", "162.3", "169.9", "739", "737.4", "361", "323.4"),
    ("fuel oil", 547, "33.0", "227.5", "229.5", "879", "876.1", "290", "264.7"),
    ("gas oil", 539, "35.3", "214", "227.3", "868", "862.9", "280", "259.4"),
]
WAUQUIER = [(0, "36.5", "14.1"), (10, "54.1", "33.4"), (30, "76.9", "68.9"), (50, "101.5", "101.6"),
            (70, "131.0", "135.1"), (90, "171.0", "180.5"), (95, "186.5", "194.1")]
D86 = {0: ("0.9177", "1.0019"), 10: ("0.5564", "1.0900"), 30: ("0.7617", "1.0425"), 50: ("0.9013", "1.0176"),
       70: ("0.8821", "1.0226"), 90: ("0.9552", "1.0110"), 95: ("0.8177", "1.0355")}
# Boiling point K and specific gravity: paraffinic to aromatic, light to heavy, both
# sides of a reduced boiling point of 0.8 and of the Cp's K of 10 and 12.8.
STATES = [("310", "0.64"), ("350", "0.70"), ("353.24", "0.8829"), ("371.57", "0.6868"), ("400", "0.95"), ("423.15", "0.775"),
          ("450", "0.80"), ("500", "0.76"), ("500", "0.84"), ("560", "0.86"), ("620", "0.88"), ("700", "0.93"), ("800", "0.96")]


def watson(tb, sg):
    return mp.cbrt(mp.mpf("1.8") * tb) / sg


def tc(tb, sg):
    return mp.mpf("189.8") + mp.mpf("450.6") * sg + (mp.mpf("0.4244") + mp.mpf("0.1174") * sg) * tb + (mp.mpf("0.1441") - mp.mpf("1.0069") * sg) * 10**5 / tb


def pc(tb, sg):
    ln = mp.mpf("5.689") - mp.mpf("0.0566") / sg
    ln -= (mp.mpf("0.43639") + mp.mpf("4.1216") / sg + mp.mpf("0.21343") / sg**2) * tb / 10**3
    ln += (mp.mpf("0.47579") + mp.mpf("1.182") / sg + mp.mpf("0.15302") / sg**2) * tb**2 / 10**6
    ln -= (mp.mpf("2.4505") + mp.mpf("9.9099") / sg**2) * tb**3 / mp.mpf(10) ** 10
    return mp.exp(ln)


def mw(tb, sg):
    e = mp.mpf("2.097e-4") * tb - mp.mpf("7.78712") * sg + mp.mpf("2.08476e-3") * tb * sg
    return mp.mpf("42.965") * mp.exp(e) * tb ** mp.mpf("1.26007") * sg ** mp.mpf("4.98308")


def omega(tb, tcr, pcr, k):
    t = tb / tcr
    if t > mp.mpf("0.8"):
        return -mp.mpf("7.904") + mp.mpf("0.1352") * k - mp.mpf("0.007465") * k**2 + mp.mpf("8.359") * t + (mp.mpf("1.408") - mp.mpf("0.01063") * k) / t
    top = -mp.log(pcr / ATM) - mp.mpf("5.92714") + mp.mpf("6.09648") / t + mp.mpf("1.28862") * mp.log(t) - mp.mpf("0.169347") * t**6
    return top / (mp.mpf("15.2518") - mp.mpf("15.6875") / t - mp.mpf("13.4721") * mp.log(t) + mp.mpf("0.43577") * t**6)


def cp(k, w, t):  # kJ/(kg K)
    c = ((mp.mpf("12.8") - k) * (10 - k) / (10 * w)) ** 2 if 10 < k < mp.mpf("12.8") else 0
    plain = -mp.mpf("1.41779") + mp.mpf("0.11828") * k - (mp.mpf("6.99724") - mp.mpf("8.69326") * k + mp.mpf("0.27715") * k**2) * t / 10**4 - mp.mpf("2.2582e-6") * t**2
    part = mp.mpf("1.09223") - mp.mpf("2.48245") * w - (mp.mpf("3.434") - mp.mpf("7.14") * w) * t / 10**3 - (mp.mpf("7.2661") - mp.mpf("9.2561") * w) * t**2 / 10**7
    return plain - c * part


def f(x):
    return float(mp.nstr(x, 17))


def cuts(props):
    out = []
    for a, b in STATES:
        tb, sg = mp.mpf(a), mp.mpf(b)
        k, t, p, m = watson(tb, sg), tc(tb, sg), pc(tb, sg), mw(tb, sg)
        w = omega(tb, t, p, k)
        row = dict(Tb=float(a), SG=float(b), watson=f(k), M=f(m), Tc=f(t), Pc=f(p * 10**5), omega=f(w),
                   Cp=[[x, f(cp(k, w, mp.mpf(x)) * m)] for x in (298.15, 450.0, 900.0)])
        ft, fs = float(a), float(b)
        row["dwsim"] = dict(M=props.MW_Riazi(ft, fs), Tc=props.Tc_LeeKesler(ft, fs), Pc=props.Pc_LeeKesler(ft, fs),
                            omega=props.AcentricFactor_LeeKesler(f(t), f(p * 10**5), ft))
        out.append(row)
    return out


def curve(kind, pct, t_c, sg, n):
    """One curve, C against volume %, cut up: every step by mpmath's quadrature."""
    measured = [(mp.mpf(p) / 100, mp.mpf(t) + mp.mpf("273.15")) for p, t in zip(pct, t_c)]

    def line(points, v):
        for (a, ta), (b, tb) in zip(points, points[1:]):
            if v <= b:
                return ta + (tb - ta) * (v - a) / (b - a)
        return points[-1][1]

    points = measured
    if kind == "D86":
        points = [(mp.mpf(p) / 100, mp.mpf(a) * line(measured, mp.mpf(p) / 100) ** mp.mpf(b)) for p, (a, b) in D86.items()
                  if measured[0][0] <= mp.mpf(p) / 100 <= measured[-1][0]]
    (a, ta), (b, tb) = points[:2]
    if a > 0:
        points = [(mp.mpf(0), ta - (tb - ta) / (b - a) * a)] + points
    (a, ta), (b, tb) = points[-2:]
    if b < 1:
        points = points + [(mp.mpf(1), tb + (tb - ta) / (b - a) * (1 - b))]
    knots = [p[0] for p in points]
    tbs = []
    for k in range(n):
        lo, hi = mp.mpf(k) / n, mp.mpf(k + 1) / n
        tbs.append(mp.quad(lambda v: line(points, v), [lo] + [x for x in knots if lo < x < hi] + [hi]) / (hi - lo))
    whole = mp.mpf(sg)
    k = sum(mp.cbrt(mp.mpf("1.8") * t) for t in tbs) / n / whole
    sgs = [mp.cbrt(mp.mpf("1.8") * t) / k for t in tbs]
    ms = [mw(t, s) for t, s in zip(tbs, sgs)]
    moles = [s / m for s, m in zip(sgs, ms)]
    return dict(kind=kind, distilled=[p / 100 for p in pct], T=[f(t) for _, t in measured], SG=float(sg), n=n,
                curve=[[f(v), f(t)] for v, t in points], watson=f(k), Tb=[f(t) for t in tbs], cut_SG=[f(s) for s in sgs],
                M=[f(m) for m in ms], mass=[f(s / sum(sgs)) for s in sgs], mole=[f(x / sum(moles)) for x in moles],
                whole_M=f(sum(sgs) / sum(moles)))


# --- which of reflux's compounds the estimates are measured on ------------


def rackett_sg(d, tcr, m):
    """Specific gravity at 60 F from a compound's own liquid density, or None out of its range."""
    if not d or d["eq"] not in (105, 106) or not d["t_range"][0] <= 288.706 <= d["t_range"][1]:
        return None
    c, t = d["coeffs"], 288.706
    if d["eq"] == 105:
        rho = c[0] / c[1] ** (1 + (1 - t / c[2]) ** c[3])
    else:
        x = t / tcr
        rho = c[0] * (1 - x) ** sum(v * x**i for i, v in enumerate(c[1:5]))
    return rho * m / 999.016


def family(smiles):
    if "c" in smiles:
        return "aromatic"
    if "=" in smiles or "#" in smiles:
        return "olefin"
    return "naphthene" if re.search(r"\d", smiles) else "paraffin"


def hydrocarbons():
    used, left = [], []
    for path in sorted((ROOT / "data/components").glob("*.toml")):
        d = tomllib.loads(path.read_text(encoding="utf-8"))
        s, k, p = d.get("ids", {}).get("smiles"), d.get("constants", {}), d.get("parameters", {})
        if not s or re.search(r"[A-BD-GI-Za-bd-z\[]", s.replace("H", "")):
            continue
        if any(x not in k for x in ("tc", "pc", "omega", "mw", "tb")) or "specific_gravity" not in p or k["tb"] < 300:
            continue
        c, sg, name = d.get("correlations", {}), p["specific_gravity"], (d["ids"]["cas"], d["name"])
        own = rackett_sg(c.get("liquid_density"), k["tc"], k["mw"] * 1e3)
        pv = c.get("vapor_pressure")
        if own is None:
            left.append([*name, "no liquid density at 60 F to check its specific gravity by"])
        elif abs(own / sg - 1) > 0.01:
            left.append([*name, f"its specific gravity is {sg}, and its liquid density's is {own:.4f}"])
        elif not re.search(r"[c\d]", s) and sg > 0.82:
            left.append([*name, f"a specific gravity of {sg}, denser than an open chain can be"])
        elif pv and pv["eq"] == 101 and abs((at := vapour(pv, k["tb"])) / 101325 - 1) > 0.05:
            left.append([*name, f"its vapour pressure at its boiling point is {at / 101325:.2f} atm"])
        else:
            used.append([*name, family(s)])
    return dict(used=used, left_out=left)


def vapour(d, t):
    a = d["coeffs"]
    return float(mp.exp(a[0] + a[1] / t + a[2] * mp.log(t) + a[3] * t ** a[4]))


def dwsim():
    import pythonnet
    pythonnet.load("netfx")
    import clr
    home = os.path.join(os.environ["LOCALAPPDATA"], "DWSIM")
    sys.path.append(home)
    os.chdir(home)
    clr.AddReference("DWSIM.Thermodynamics")
    from System import Array, Double
    from DWSIM.Thermodynamics.PetroleumCharacterization.Methods import PropertyMethods
    from DWSIM.Thermodynamics.Utilities.PetroleumCharacterization.Methods import DistillationCurveConversion
    return PropertyMethods(), lambda t: list(DistillationCurveConversion().ASTMD86ToPEV_Riazi(Array[Double](t)))


def main():
    names = ("name", "Tb_F", "API", "M_measured", "M", "Tc_F_measured", "Tc_F", "Pc_psia_measured", "Pc_psia")
    data = hydrocarbons()
    props, d86 = dwsim()
    d86_t = [float(t) + 273.15 for _, t, _ in WAUQUIER]
    out = dict(
        generator="tools/gen_m16_cuts.py", date=datetime.date.today().isoformat(), dwsim="9.0.5", mpmath=mp.__version__,
        published=dict(fractions=[dict(zip(names, r)) for r in FRACTIONS],
                       d86=[dict(distilled=p / 100, D86_C=a, TBP_C=b) for p, a, b in WAUQUIER]),
        dwsim_d86=dict(D86=d86_t, TBP=d86(d86_t)),
        cuts=cuts(props),
        curves=[
            curve("D86", [0, 10, 30, 50, 70, 90, 95], [165, 180, 196, 210, 226, 248, 256], "0.80", 6),
            curve("D86", [5, 20, 40, 60, 80, 100], [95, 118, 141, 163, 190, 236], "0.7575", 9),
            curve("TBP", [0, 10, 30, 50, 70, 90, 100], [35, 95, 205, 310, 420, 560, 640], "0.865", 12),
            curve("TBP", [10, 50], [120, 160], "0.75", 1),
        ],
        hydrocarbons=data)
    OUT.write_bytes((json.dumps(out, indent=1, ensure_ascii=False) + "\n").encode("utf-8"))
    print(len(data["used"]), "used,", len(data["left_out"]), "left out")
    print(f"{OUT}: {OUT.stat().st_size} bytes")


main()
