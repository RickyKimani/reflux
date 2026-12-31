# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5"]
# ///
"""M16 step 0: which correlations a petroleum cut should take (D9).

Each correlation is written here from its published form (K, bar, g/mol),
held to DWSIM's own function where it has one, and measured on reflux's
hydrocarbons, whose Tb, SG, Tc, Pc, omega, molar mass and ideal-gas Cp
ChemSep gives.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> spike/m16/cuts/correlations.py
"""
import math
import os
import pathlib
import re
import sys
import tomllib

ROOT = pathlib.Path(__file__).resolve().parents[3]
exp, log, sqrt = math.exp, math.log, math.sqrt

# --- Tc (K) and Pc (bar) -------------------------------------------------


def watson(tb, sg):
    return (1.8 * tb) ** (1 / 3) / sg


def kl_tc(tb, sg):  # Kesler and Lee 1976
    return 189.8 + 450.6 * sg + (0.4244 + 0.1174 * sg) * tb + (0.1441 - 1.0069 * sg) * 1e5 / tb


def kl_pc(tb, sg):
    return exp(5.689 - 0.0566 / sg - (0.43639 + 4.1216 / sg + 0.21343 / sg**2) * 1e-3 * tb
               + (0.47579 + 1.182 / sg + 0.15302 / sg**2) * 1e-6 * tb**2
               - (2.4505 + 9.9099 / sg**2) * 1e-10 * tb**3)


def kl_mw(tb, sg):
    return (-12272.6 + 9486.4 * sg + (8.3741 - 5.9917 * sg) * tb
            + (1 - 0.77084 * sg - 0.02058 * sg**2) * (0.7465 - 222.466 / tb) * 1e7 / tb
            + (1 - 0.80882 * sg + 0.02226 * sg**2) * (0.3228 - 17.335 / tb) * 1e12 / tb**3)


def rd80_tc(tb, sg):  # Riazi and Daubert 1980
    return 19.06232 * tb**0.58848 * sg**0.3596


def rd80_pc(tb, sg):
    return 5.53027e7 * tb**-2.3125 * sg**2.3201


def rd80_mw(tb, sg):
    return 1.6607e-4 * tb**2.1962 * sg**-1.0164


def rd87_tc(tb, sg):  # Riazi and Daubert 1987
    return 9.5233 * exp(-9.314e-4 * tb - 0.544442 * sg + 6.4791e-4 * tb * sg) * tb**0.81067 * sg**0.53691


def rd87_pc(tb, sg):
    return 3.1958e5 * exp(-8.505e-3 * tb - 4.8014 * sg + 5.749e-3 * tb * sg) * tb**-0.4844 * sg**4.0846


def rd87_mw(tb, sg):
    return 42.965 * exp(2.097e-4 * tb - 7.78712 * sg + 2.08476e-3 * tb * sg) * tb**1.26007 * sg**4.98308


def twu(tb, sg):  # Twu 1984: a perturbation of the n-alkane of the same Tb
    tc0 = tb / (0.533272 + 0.34383e-3 * tb + 2.52617e-7 * tb**2 - 1.658481e-10 * tb**3 + 4.60774e24 / tb**13)
    a = 1 - tb / tc0
    pc0 = (1.00661 + 0.31412 * sqrt(a) + 9.16106 * a + 9.5041 * a**2 + 27.35886 * a**4) ** 2
    vc0 = (0.34602 + 0.30171 * a + 0.93307 * a**3 + 5655.414 * a**14) ** -8
    sg0 = 0.843593 - 0.128624 * a - 3.36159 * a**3 - 13749.5 * a**12
    r = sqrt(tb)
    d = exp(5 * (sg0 - sg)) - 1
    f = d * (-0.27016 / r + (0.0398285 - 0.706691 / r) * d)
    tc = tc0 * ((1 + 2 * f) / (1 - 2 * f)) ** 2
    d = exp(4 * (sg0**2 - sg**2)) - 1
    f = d * (0.347776 / r + (-0.182421 + 2.248896 / r) * d)
    vc = vc0 * ((1 + 2 * f) / (1 - 2 * f)) ** 2
    d = exp(0.5 * (sg0 - sg)) - 1
    f = d * ((2.53262 - 34.4321 / r - 2.30193 * tb / 1000) + (-11.4277 + 187.934 / r + 4.11963 * tb / 1000) * d)
    return tc, pc0 * (tc / tc0) * (vc0 / vc) * ((1 + 2 * f) / (1 - 2 * f)) ** 2


# --- omega and the ideal gas's Cp ----------------------------------------


def lk_omega(tb, tc, pc, k=None):
    """Lee and Kesler 1975 up to Tbr = 0.8; Kesler and Lee 1976 above, given k."""
    t = tb / tc
    if t > 0.8 and k is not None:
        return -7.904 + 0.1352 * k - 0.007465 * k**2 + 8.359 * t + (1.408 - 0.01063 * k) / t
    return ((-log(pc / 1.01325) - 5.92714 + 6.09648 / t + 1.28862 * log(t) - 0.169347 * t**6)
            / (15.2518 - 15.6875 / t - 13.4721 * log(t) + 0.43577 * t**6))


def edmister(tb, tc, pc):
    t = tb / tc
    return 3 / 7 * t / (1 - t) * math.log10(pc / 1.01325) - 1


def kl_cp(k, w, t, always=False):
    """Kesler and Lee 1976, kJ/(kg K), 255 to 922 K. Its last term is for
    10 < K < 12.8 alone; `always` takes it everywhere, as step 0 tried first."""
    c = ((12.8 - k) * (10 - k) / (10 * w)) ** 2 if always or 10 < k < 12.8 else 0.0
    return (-1.41779 + 0.11828 * k - (6.99724 - 8.69326 * k + 0.27715 * k**2) * 1e-4 * t - 2.2582e-6 * t**2
            - c * (1.09223 - 2.48245 * w - (3.434 - 7.14 * w) * 1e-3 * t - (7.2661 - 9.2561 * w) * 1e-7 * t**2))


# --- reflux's hydrocarbons -----------------------------------------------


def cp_chemsep(c, t):  # J/(kmol K)
    a = c["coeffs"]
    if c["eq"] == 16:
        return a[0] + exp(a[1] / t + a[2] + a[3] * t + a[4] * t**2)
    if c["eq"] == 107:
        x, y = a[2] / t, a[4] / t
        return a[0] + a[1] * (x / math.sinh(x)) ** 2 + a[3] * (y / math.cosh(y)) ** 2
    if c["eq"] == 100:
        return sum(q * t**i for i, q in enumerate(a))
    return None


def density_sg(c, tc, mw):
    """SG from the file's own liquid density at 60 F, or None out of its range."""
    t = 288.706
    lo, hi = c["t_range"]
    if not lo <= t <= hi:
        return None
    a = c["coeffs"]
    if c["eq"] == 105:
        rho = a[0] / a[1] ** (1 + (1 - t / a[2]) ** a[3])
    elif c["eq"] == 106:
        x = t / tc
        rho = a[0] * (1 - x) ** sum(q * x**i for i, q in enumerate(a[1:]))
    elif c["eq"] == 100:
        rho = sum(q * t**i for i, q in enumerate(a))
    else:
        return None
    return rho * mw / 999.016


def pr_psat(t, tc, pc, w):
    """PR's vapour pressure in bar by its own fugacities, or None."""
    m = 0.37464 + 1.54226 * w - 0.26992 * w * w
    al = (1 + m * (1 - sqrt(t / tc))) ** 2
    a0, b0 = 0.45723552892138218 * al * (tc / t) ** 2 / pc, 0.07779607390388846 * tc / t / pc
    p = pc * exp(5.37 * (1 + w) * (1 - tc / t))
    for _ in range(200):
        a, b = a0 * p, b0 * p
        c2, c1, c0 = b - 1, a - 3 * b * b - 2 * b, -(a * b - b * b - b**3)
        q, r = (3 * c1 - c2 * c2) / 9, (9 * c2 * c1 - 27 * c0 - 2 * c2**3) / 54
        d = q**3 + r * r
        if d >= 0:
            return None
        th = math.acos(r / sqrt(-(q**3)))
        zs = sorted(2 * sqrt(-q) * math.cos((th + 2 * math.pi * i) / 3) - c2 / 3 for i in range(3))
        f = [z - 1 - log(z - b) - a / (2 * sqrt(2) * b) * log((z + (1 + sqrt(2)) * b) / (z + (1 - sqrt(2)) * b)) for z in (zs[0], zs[2])]
        step = f[0] - f[1]
        p *= exp(step)
        if abs(step) < 1e-12:
            return p
    return None


def psat(h, t):
    a = h["pv"]["coeffs"]
    return exp(a[0] + a[1] / t + a[2] * log(t) + a[3] * t ** a[4]) / 1e5


def family(smiles):
    if "c" in smiles:
        return "aromatic"
    if "=" in smiles or "#" in smiles:
        return "olefin"
    return "naphthene" if re.search(r"\d", smiles) else "paraffin"


def hydrocarbons():
    out = []
    for f in sorted((ROOT / "data/components").glob("*.toml")):
        d = tomllib.loads(f.read_text(encoding="utf-8"))
        s, k, p = d.get("ids", {}).get("smiles"), d.get("constants", {}), d.get("parameters", {})
        if not s or re.search(r"[A-BD-GI-Za-bd-z\[]", s.replace("H", "")):
            continue
        if any(x not in k for x in ("tc", "pc", "omega", "mw", "tb")) or "specific_gravity" not in p:
            continue
        out.append(dict(name=d["name"], fam=family(s), tb=k["tb"], sg=p["specific_gravity"], tc=k["tc"], pc=k["pc"] / 1e5,
                        w=k["omega"], mw=k["mw"] * 1e3, own=d.get("correlations", {}).get("liquid_density"), pv=d["correlations"].get("vapor_pressure"), cp=d.get("correlations", {}).get("ideal_gas_cp")))
    return out


def line(label, errs):
    n = len(errs)
    worst = max(errs, key=lambda e: abs(e[0]))
    print(f"  {label:34s} {n:4d}  mean {100*sum(abs(e[0]) for e in errs)/n:6.2f}  bias {100*sum(e[0] for e in errs)/n:+6.2f}"
          f"  worst {100*worst[0]:+7.1f}  {worst[1]}")


def main():
    hc = [h for h in hydrocarbons()]
    print(f"{len(hc)} hydrocarbons with everything, Tb {min(h['tb'] for h in hc):.0f} to {max(h['tb'] for h in hc):.0f} K")
    cut = [h for h in hc if h["tb"] >= 300]  # what a cut can be: nothing lighter than C5
    print(f"{len(cut)} of them boil at 300 K or above")
    solid = [h for h in cut if not h["own"] or density_sg(h["own"], h["tc"], h["mw"]) is None]
    wrong = [h for h in cut if h not in solid and abs(density_sg(h["own"], h["tc"], h["mw"]) / h["sg"] - 1) > 0.01]
    print(f"left out: {len(solid)} with no liquid density at 60 F;", f"{len(wrong)} whose SG isn't their own density's to 1%:")
    for h in sorted(wrong, key=lambda h: h["tb"]):
        print(f"    {h['name']:32s} SG {h['sg']:.4f}, its density's {density_sg(h['own'], h['tc'], h['mw']):.4f}")
    cut = [h for h in cut if h not in solid and h not in wrong]
    # An open chain is lighter than polyethylene's melt; ChemSep's 2-methyl-1-alkenes aren't.
    dense = [h for h in cut if h["fam"] in ("paraffin", "olefin") and h["sg"] > 0.82]
    print("left out too, open chains denser than one can be:", ", ".join(f"{h['name']} ({h['sg']:.3f})" for h in dense))
    off = [h for h in cut if h["pv"] and h["pv"]["eq"] == 101 and abs(psat(h, h["tb"]) / 1.01325 - 1) > 0.05]
    print("and those whose vapour pressure at their Tb isn't 1 atm to 5%:", ", ".join(f"{h['name']} ({psat(h, h['tb'])/1.01325:.2f} atm)" for h in off))
    cut = [h for h in cut if h not in dense and h not in off]
    print(f"{len(cut)} left; errors in % (omega: x100)\n")
    tcs = {"Kesler-Lee": kl_tc, "Riazi-Daubert 1980": rd80_tc, "Riazi-Daubert 1987": rd87_tc, "Twu": lambda t, s: twu(t, s)[0]}
    pcs = {"Kesler-Lee": kl_pc, "Riazi-Daubert 1980": rd80_pc, "Riazi-Daubert 1987": rd87_pc, "Twu": lambda t, s: twu(t, s)[1]}
    mws = {"Kesler-Lee": kl_mw, "Riazi-Daubert 1980": rd80_mw, "Riazi-Daubert 1987": rd87_mw}
    for what, key, table in (("Tc", "tc", tcs), ("Pc", "pc", pcs), ("Molar mass", "mw", mws)):
        print(what)
        for n, f in table.items():
            line(n, [(f(h["tb"], h["sg"]) / h[key] - 1, h["name"]) for h in cut])
    print("\nMean error by family and boiling point, Tc then Pc")
    groups = {f: [h for h in cut if h["fam"] == f] for f in ("paraffin", "naphthene", "aromatic", "olefin")}
    groups |= {"300-450 K": [h for h in cut if h["tb"] < 450], "450-600 K": [h for h in cut if 450 <= h["tb"] < 600],
               "above 600 K": [h for h in cut if h["tb"] >= 600]}
    for g, hs in groups.items():
        row = [f"{100*sum(abs(f(h['tb'], h['sg'])/h[k]-1) for h in hs)/len(hs):6.2f}" for k, t in (("tc", tcs), ("pc", pcs)) for f in t.values()]
        print(f"  {g:12s}{len(hs):4d}  Tc", *row[:4], "  Pc", *row[4:])
    print("\nMolar mass by boiling point: Kesler-Lee, Riazi-Daubert 1980, 1987 (mean, then bias)")
    for lo, hi in ((300, 400), (400, 500), (500, 600), (600, 800)):
        hs = [h for h in cut if lo <= h["tb"] < hi]
        e = [[f(h["tb"], h["sg"]) / h["mw"] - 1 for h in hs] for f in mws.values()]
        print(f"  {lo}-{hi} K {len(hs):4d} ", *[f"{100*sum(map(abs, x))/len(x):6.2f}" for x in e], "  ", *[f"{100*sum(x)/len(x):+6.2f}" for x in e])
    print("\nomega, from the compound's own Tc and Pc")
    line("Lee-Kesler", [(lk_omega(h["tb"], h["tc"], h["pc"]) - h["w"], h["name"]) for h in cut])
    line("Edmister", [(edmister(h["tb"], h["tc"], h["pc"]) - h["w"], h["name"]) for h in cut])
    print("omega, from each pair's own estimates (as a cut would have it)")
    for n in tcs:
        for tag, usek in (("", False), (" (K above Tbr 0.8)", True)):
            line(n + tag, [(lk_omega(h["tb"], tcs[n](h["tb"], h["sg"]), pcs[n](h["tb"], h["sg"]),
                            watson(h["tb"], h["sg"]) if usek else None) - h["w"], h["name"]) for h in cut])
    print("\nPR's vapour pressure on a cut's estimates against the compound's own correlation (omega by Lee-Kesler), %")
    for off in (-100, -50, 0, 50):
        for n in ["the compound's own"] + list(tcs):
            es = []
            for h in cut:
                t = h["tb"] + off
                if not h["pv"] or h["pv"]["eq"] != 101 or not h["pv"]["t_range"][0] <= t <= h["pv"]["t_range"][1] or t > 0.95 * h["tc"]:
                    continue
                real = psat(h, t)
                x = (h["tb"], h["sg"])
                tc, pc = (tcs[n](*x), pcs[n](*x)) if n in tcs else (h["tc"], h["pc"])
                w = lk_omega(h["tb"], tc, pc, watson(*x)) if n in tcs else h["w"]
                got = pr_psat(t, tc, pc, w)
                if got:
                    es.append((got / real - 1, h["name"]))
            line(f"Tb {off:+d} K, {n}", es)
    print("\nIdeal-gas Cp per kg, Kesler-Lee")
    for t in (300.0, 450.0, 600.0, 900.0):
        line(f"at {t:.0f} K, own omega", [(kl_cp(watson(h["tb"], h["sg"]), h["w"], t) * h["mw"] * 1e3 / cp_chemsep(h["cp"], t) - 1, h["name"])
                               for h in cut if h["cp"] and cp_chemsep(h["cp"], t)])
    dwsim(cut)


def dwsim(cut):
    import pythonnet
    pythonnet.load("netfx")
    import clr
    home = os.path.join(os.environ["LOCALAPPDATA"], "DWSIM")
    sys.path.append(home)
    os.chdir(home)
    clr.AddReference("DWSIM.Thermodynamics")
    from DWSIM.Thermodynamics.PetroleumCharacterization.Methods import PropertyMethods
    from DWSIM.Thermodynamics.Utilities.PetroleumCharacterization.Methods import PropertyMethods as Other
    from DWSIM.Thermodynamics.PropertyPackages.Auxiliary import PROPS
    m, props = PropertyMethods(), PROPS()  # DWSIM has two copies of the first
    print("\nAgainst DWSIM's functions: the worst relative difference over the same compounds")
    r = [Other().Pc_LeeKesler(h["tb"], h["sg"]) / m.Pc_LeeKesler(h["tb"], h["sg"]) for h in cut]
    print(f"  its other copy's Pc Lee-Kesler over this one's: {min(r):.6f} to {max(r):.6f}, which is 10/1.01325")
    print("  its Cp over the published one, by K:", ", ".join(f"{watson(h['tb'], h['sg']):.2f}: {props.Cpig_lk(watson(h['tb'], h['sg']), h['w'], 450.0)/kl_cp(watson(h['tb'], h['sg']), h['w'], 450.0):.4f}" for h in sorted(cut, key=lambda h: watson(h["tb"], h["sg"]))[::12]))
    pairs = [("Tc Kesler-Lee", kl_tc, m.Tc_LeeKesler, 1), ("Pc Kesler-Lee", kl_pc, m.Pc_LeeKesler, 1e5),
             ("Tc Riazi-Daubert 1987", rd87_tc, m.Tc_RiaziDaubert, 1),
             ("Pc Riazi-Daubert 1987", rd87_pc, m.Pc_RiaziDaubert, 1e5),
             ("MW Riazi-Daubert 1987", rd87_mw, m.MW_Riazi, 1)]
    for n, f, g, u in pairs:
        print(f"  {n:24s} {max(abs(g(h['tb'], h['sg'])/u/f(h['tb'], h['sg'])-1) for h in cut):.3g}")
    print(f"  its MW_LeeKesler gives n-heptane {m.MW_LeeKesler(371.57, 0.686815):.2f} g/mol, where the published gives {kl_mw(371.57, 0.686815):.1f}")
    print("  omega Lee-Kesler        ", f"{max(abs(m.AcentricFactor_LeeKesler(h['tc'], h['pc']*1e5, h['tb'])-lk_omega(h['tb'], h['tc'], h['pc'])) for h in cut):.3g}")
    print("  Cp Kesler-Lee, 450 K    ", f"{max(abs(props.Cpig_lk(watson(h['tb'], h['sg']), h['w'], 450.0)/kl_cp(watson(h['tb'], h['sg']), h['w'], 450.0)-1) for h in cut):.3g}")


main()
