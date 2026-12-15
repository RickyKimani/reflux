# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = []
# ///
"""Write M12's published data (step 16): testdata/m12_published.json.

Measured data for criteria 1, 3, 4, 5, 7, 8 and 9, each value as printed, a
string, with its source:

- from the NIST TRC ThermoML Archive (doi:10.18434/mds2-2422), each file
  fetched by its paper's DOI from https://trc.nist.gov/ThermoML/ (the
  archive's terms: NIST's open licence, NIST acknowledged as the source;
  the files shared with the journals' permission), chosen by
  spike/m12/thermoml_search.py and by the archive's search of single
  compounds:
  - criterion 1, LKP: methane with ethane, propane, 2-methylpropane and
    butane, bubble pressures and vapours (May et al.'s files);
  - criterion 3, CPA: methanol-hexane's LLE, hexane in water, and
    methanol + hexane + water's tie lines;
  - criterion 4, PC-SAFT: vapour pressures of ethane, propane, hexane,
    heptane, octane and decane, and liquid densities of hexane and decane;
  - criterion 5, PSRK: carbon dioxide and methane in methanol;
  - criterion 7: binary critical points (methanol, hexane and carbon
    dioxide; carbon dioxide with pentane, heptane and decane; methane with
    propane and decane);
  - criterion 8: methane + ethane + pentane's dew points;
  - criterion 9: ethanol-water's azeotrope at 101.3 kPa;
- typed from the papers' tables (facts, transcribed; the papers, the
  owner's copies, stay out of the repository):
  - Tsonopoulos and Wilson 1983, AIChE J. 29, 990 (doi:10.1002/aic.690290618),
    Table 3c, n-hexane and water's mutual solubilities (criterion 3);
  - Gonzalez and Lee 1968, J. Chem. Eng. Data 13, 172 (doi:10.1021/je60037a008),
    Tables II and III, the dew and bubble points of the three samples with
    no helium, 5, 6 and 10 (criterion 8);
  - Avila et al. 2002, Ind. Eng. Chem. Res. 41, 3714 (doi:10.1021/ie0110282),
    Tables 1 and 2, five synthetic natural gases' dew points (criterion 8);
  - Hiaki, Kurihara and Kojima 1994, J. Chem. Eng. Data 39, 714
    (doi:10.1021/je00016a017), Table 5, the azeotropes of acetone,
    chloroform and methanol at 101.3 kPa (criterion 9).

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_published.py

The files are cached in $REFLUX_THERMOML_CACHE, or the system's temporary
directory. It reproduces its output byte for byte on the same day.
"""
import datetime
import json
import os
import pathlib
import tempfile
import urllib.request
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent
# ThermoML's common names, each the CAS number of reflux's component file
CAS = {
    "methane": "74-82-8",
    "ethane": "74-84-0",
    "propane": "74-98-6",
    "2-methylpropane": "75-28-5",
    "butane": "106-97-8",
    "pentane": "109-66-0",
    "hexane": "110-54-3",
    "heptane": "142-82-5",
    "octane": "111-65-9",
    "decane": "124-18-5",
    "methanol": "67-56-1",
    "ethanol": "64-17-5",
    "water": "7732-18-5",
    "carbon dioxide": "124-38-9",
}
# the papers' names, each a CAS number
PAPER_CAS = {
    "nitrogen": "7727-37-9",
    "carbon dioxide": "124-38-9",
    "methane": "74-82-8",
    "ethane": "74-84-0",
    "propane": "74-98-6",
    "isobutane": "75-28-5",
    "n-butane": "106-97-8",
    "isopentane": "78-78-4",
    "n-pentane": "109-66-0",
    "n-hexane": "110-54-3",
    "n-heptane": "142-82-5",
    "n-octane": "111-65-9",
    "acetone": "67-64-1",
    "chloroform": "67-66-3",
    "methanol": "67-56-1",
    "water": "7732-18-5",
}


def local(tag):
    return tag.split("}", 1)[-1]


def child(e, name):
    return [c for c in e if local(c.tag) == name]


def text(e, path):
    for name in path:
        found = child(e, name)
        if not found:
            return None
        e = found[0]
    return e.text


def fetch(doi):
    cache = pathlib.Path(os.environ.get("REFLUX_THERMOML_CACHE", pathlib.Path(tempfile.gettempdir()) / "reflux_thermoml"))
    cache.mkdir(parents=True, exist_ok=True)
    f = cache / (doi.replace("/", "_") + ".xml")
    if not f.exists():
        req = urllib.request.Request(f"https://trc.nist.gov/ThermoML/{doi}.xml", headers={"User-Agent": "curl/8.0"})
        with urllib.request.urlopen(req, timeout=120) as r:
            f.write_bytes(r.read())
    return ET.parse(f).getroot()


def citation(root):
    c = child(root, "Citation")[0]
    return {
        "authors": [a.text for a in child(c, "sAuthor")],
        "title": text(c, ["sTitle"]),
        "journal": text(c, ["sPubName"]),
        "year": text(c, ["yrPubYr"]),
        "volume": text(c, ["sVol"]),
        "pages": text(c, ["sPage"]),
        "doi": text(c, ["sDOI"]),
    }


def names_of(root):
    return {text(c, ["RegNum", "nOrgNum"]): text(c, ["sCommonName"]) for c in child(root, "Compound")}


def data_set(root, k):
    """A set's components, its constraints and its rows, each column keyed
    by (name, phase, compound) and each value as printed."""
    names = names_of(root)
    d = child(root, "PureOrMixtureData")[k]
    cons = {}
    for c in child(d, "Constraint"):
        cid = child(c, "ConstraintID")[0]
        ct = list(child(cid, "ConstraintType")[0])[0].text
        cons[(ct, names.get(text(cid, ["RegNum", "nOrgNum"])))] = text(c, ["nConstraintValue"])
    cols = {}
    for v in child(d, "Variable"):
        vt = child(v, "VariableID")[0]
        t = list(child(vt, "VariableType")[0])[0].text
        cols[("v", text(v, ["nVarNumber"]))] = (t, text(v, ["VarPhaseID", "eVarPhase"]), names.get(text(vt, ["RegNum", "nOrgNum"])))
    for p in child(d, "Property"):
        pm = child(p, "Property-MethodID")[0]
        grp = [x for x in pm if local(x.tag) == "PropertyGroup"][0]
        pg = list(grp)[0]
        cols[("p", text(p, ["nPropNumber"]))] = (text(pg, ["ePropName"]), text(p, ["PropPhaseID", "ePropPhase"]),
                                                 names.get(text(pm, ["RegNum", "nOrgNum"])))
    rows = []
    for row in child(d, "NumValues"):
        r = {}
        for x in child(row, "VariableValue"):
            r[cols[("v", text(x, ["nVarNumber"]))]] = text(x, ["nVarValue"])
        for x in child(row, "PropertyValue"):
            r[cols[("p", text(x, ["nPropNumber"]))]] = text(x, ["nPropValue"])
        rows.append(r)
    comps = [names.get(text(c, ["RegNum", "nOrgNum"])) for c in child(d, "Component")]
    for c in comps:
        assert c in CAS, (c, "not one of CAS's names")
    return comps, cons, rows


def only(row, name, phase=None, compound=None):
    hits = [v for (n, ph, c), v in row.items() if n == name and (phase is None or ph == phase)
            and (compound is None or c == compound)]
    assert len(hits) == 1, (name, phase, compound, row)
    return hits[0]


def source(doi, sets):
    return {"doi": doi, "citation": citation(fetch(doi)), "sets": sets}


# Criterion 1: May et al.'s methane binaries, each a P set and a y set
# over the same (T, x) rows.
LKP_DOI = "10.1021/acs.jced.5b00610"


def lkp_vle():
    root = fetch(LKP_DOI)
    out = []
    for p_set, y_set in [(0, 1), (2, 3), (4, 5), (6, 7)]:
        comps, _, prows = data_set(root, p_set)
        comps2, _, yrows = data_set(root, y_set)
        assert comps == comps2 and comps[0] == "methane", comps
        other = comps[1]
        points = []
        for rp, ry in zip(prows, yrows):
            t, x = only(rp, "Temperature, K"), only(rp, "Mole fraction", "Liquid", "methane")
            assert (t, x) == (only(ry, "Temperature, K"), only(ry, "Mole fraction", "Liquid", "methane"))
            points.append({"T": t, "x_methane": x, "P_kPa": only(rp, "Vapor or sublimation pressure, kPa"),
                           "y_other": only(ry, "Mole fraction", "Gas", other)})
        out.append({"system": ["methane", other], "cas": [CAS["methane"], CAS[other]],
                    **source(LKP_DOI, [p_set, y_set]), "points": points})
    return out


def cpa():
    # methanol-hexane's binodal at 100 kPa: one liquid's methanol fraction
    # and the T where a second appears
    doi = "10.1021/je0505321"
    comps, cons, rows = data_set(fetch(doi), 0)
    assert comps == ["methanol", "hexane"]
    binodal = {"system": comps, "cas": [CAS[c] for c in comps], **source(doi, [0]),
               "P_kPa": cons[("Pressure, kPa", None)],
               "points": [{"x_methanol": only(r, "Mole fraction", "Liquid mixture 1", "methanol"),
                           "T": only(r, "Liquid-liquid equilibrium temperature, K")} for r in rows]}
    # hexane's solubility in water, the aqueous liquid's hexane fraction
    doi = "10.1016/j.fluid.2008.09.008"
    comps, _, rows = data_set(fetch(doi), 0)
    assert comps == ["hexane", "water"]
    in_water = {"system": comps, "cas": [CAS[c] for c in comps], **source(doi, [0]),
                "points": [{"T": only(r, "Temperature, K"), "P_kPa": only(r, "Pressure, kPa"),
                            "x_hexane": only(r, "Mole fraction", "Liquid mixture 1", "hexane")} for r in rows]}
    # methanol + hexane + water at 101.3 kPa: the aqueous liquid (methanol,
    # hexane, the rest water) and the hexane liquid (methanol, water)
    doi = "10.1021/acs.jced.6b00022"
    comps, cons, rows = data_set(fetch(doi), 0)
    assert sorted(comps) == ["hexane", "methanol", "water"]
    ternary = {"system": ["methanol", "hexane", "water"], "cas": [CAS[c] for c in ["methanol", "hexane", "water"]],
               **source(doi, [0]), "P_kPa": cons[("Pressure, kPa", None)],
               "tie_lines": [{"T": only(r, "Temperature, K"),
                              "hexane_liquid": {"methanol": only(r, "Mole fraction", "Liquid mixture 2", "methanol"),
                                                "water": only(r, "Mole fraction", "Liquid mixture 2", "water")},
                              "aqueous": {"methanol": only(r, "Mole fraction", "Liquid mixture 1", "methanol"),
                                          "hexane": only(r, "Mole fraction", "Liquid mixture 1", "hexane")}}
                             for r in rows]}
    return {"methanol_hexane_lle": binodal, "hexane_in_water": in_water,
            "hexane_water_tsonopoulos": TSONOPOULOS, "ternary": ternary,
            "water_methanol_vle": "testdata/m6_published.json's methanol-water sets"}


# Tsonopoulos and Wilson 1983, Table 3c: n-hexane (hc) and water (w), the
# three-phase pressure P3 where given, x_hc the hexane in the aqueous
# liquid and x_w the water in the hexane liquid. The two values the paper
# marks as discarded are left out, and "" is a value not given. Table
# 4's three-phase line,
# ln(P3/MPa) = 9.8127 - 4047.70/T, gives a P for the rows without one.
TSONOPOULOS = {
    "system": ["n-hexane", "water"], "cas": [PAPER_CAS["n-hexane"], PAPER_CAS["water"]],
    "citation": "Tsonopoulos, C.; Wilson, G. M. High-temperature mutual solubilities of hydrocarbons and water. "
                "Part I: Benzene, cyclohexane and n-hexane. AIChE J. 1983, 29, 990-999, Table 3c",
    "doi": "10.1002/aic.690290618",
    "three_phase_line": {"a": "9.8127", "b": "4047.70", "form": "ln(P3/MPa) = a - b/(T/K)"},
    "points": [
        {"T": "313.15", "P3_MPa": "0.04537", "x_hc": "", "x_w": "1.23e-3"},
        {"T": "373.15", "P3_MPa": "0.3482", "x_hc": "6.21e-6", "x_w": "7.09e-3"},
        {"T": "423.15", "P3_MPa": "1.2548", "x_hc": "3.39e-5", "x_w": "3.11e-2"},
        {"T": "473.15", "P3_MPa": "3.516", "x_hc": "1.85e-4", "x_w": "1.10e-1"},
        {"T": "367.55", "P3_MPa": "", "x_hc": "5.35e-6", "x_w": "5.95e-3"},
        {"T": "313.15", "P3_MPa": "", "x_hc": "", "x_w": "1.17e-3"},
        {"T": "310.93", "P3_MPa": "", "x_hc": "2.38e-6", "x_w": ""},
        {"T": "366.48", "P3_MPa": "", "x_hc": "5.73e-6", "x_w": ""},
        {"T": "422.04", "P3_MPa": "", "x_hc": "2.71e-5", "x_w": ""},
    ],
}

# Criterion 4: (compound, DOI, set) of each pure compound's vapour
# pressures and of its liquid's densities at (T, P).
PSAT_SETS = [
    ("ethane", "10.1016/j.jct.2017.03.002", 4),
    ("propane", "10.1016/j.jct.2017.03.002", 6),
    ("hexane", "10.1021/je100832h", 2),
    ("heptane", "10.1021/je100832h", 4),
    ("octane", "10.1021/je100832h", 6),
    ("decane", "10.1021/je100832h", 10),
]
DENSITY_SETS = [
    ("hexane", "10.1021/je8006875", 0),
    ("decane", "10.1021/je8006875", 3),
]


def pcsaft_pure():
    psat, density = [], []
    for name, doi, k in PSAT_SETS:
        comps, _, rows = data_set(fetch(doi), k)
        assert comps == [name], (doi, k, comps)
        psat.append({"compound": name, "cas": CAS[name], **source(doi, [k]),
                     "points": [{"T": only(r, "Temperature, K"), "P_kPa": only(r, "Vapor or sublimation pressure, kPa")}
                                for r in rows]})
    for name, doi, k in DENSITY_SETS:
        comps, _, rows = data_set(fetch(doi), k)
        assert comps == [name], (doi, k, comps)
        density.append({"compound": name, "cas": CAS[name], **source(doi, [k]),
                        "points": [{"T": only(r, "Temperature, K"), "P_kPa": only(r, "Pressure, kPa"),
                                    "rho_kg_m3": only(r, "Mass density, kg/m3")} for r in rows]})
    return {"psat": psat, "density": density}


def psrk():
    out = []
    doi = "10.1016/j.fluid.2018.04.014"
    comps, _, rows = data_set(fetch(doi), 0)
    assert comps == ["carbon dioxide", "methanol"]
    out.append({"system": comps, "cas": [CAS[c] for c in comps], **source(doi, [0]),
                "points": [{"T": only(r, "Temperature, K"), "x_gas": only(r, "Mole fraction", "Liquid", "carbon dioxide"),
                            "P_kPa": only(r, "Vapor or sublimation pressure, kPa")} for r in rows]})
    doi = "10.1021/acs.jced.5b00793"
    comps, cons, rows = data_set(fetch(doi), 0)
    assert comps == ["methanol", "methane"]
    t = cons[("Temperature, K", None)]
    out.append({"system": ["methane", "methanol"], "cas": [CAS["methane"], CAS["methanol"]], **source(doi, [0]),
                "points": [{"T": t, "x_gas": only(r, "Mole fraction", "Liquid", "methane"),
                            "P_kPa": only(r, "Pressure, kPa")} for r in rows]})
    return out


# Criterion 7: (DOI, the Tc set, the Pc set) of each binary's critical
# points, by one compound's fraction.
CRITICAL_SETS = [
    ("10.1021/je034127q", 7, 6),
    ("10.1021/je034127q", 9, 8),
    ("10.1021/je034127q", 11, 10),
    ("10.1016/j.fluid.2012.04.010", 1, 0),
    ("10.1016/j.fluid.2012.04.010", 5, 4),
    ("10.1016/j.fluid.2012.04.010", 3, 2),
    ("10.1016/j.jct.2017.03.002", 10, 11),
    ("10.1016/j.fluid.2018.12.016", 1, 2),
]


def critical():
    out = []
    for doi, t_set, p_set in CRITICAL_SETS:
        root = fetch(doi)
        comps, _, trows = data_set(root, t_set)
        comps2, _, prows = data_set(root, p_set)
        assert sorted(comps) == sorted(comps2) and len(comps) == 2, (doi, comps, comps2)
        xs = [c for (n, ph, c) in trows[0] if n == "Mole fraction"]
        assert len(xs) == 1, (doi, trows[0])
        of = xs[0]
        pcs = {only(r, "Mole fraction", "Liquid", of): only(r, "Critical pressure, kPa") for r in prows}
        points = []
        for r in trows:
            x = only(r, "Mole fraction", "Liquid", of)
            points.append({"x": x, "Tc": only(r, "Critical temperature, K"), "Pc_kPa": pcs.get(x)})
        assert all(p["Pc_kPa"] is not None for p in points), (doi, "a Tc without its Pc")
        other = [c for c in comps if c != of][0]
        out.append({"system": [of, other], "cas": [CAS[of], CAS[other]], "x_of": of, **source(doi, [t_set, p_set]),
                    "points": points})
    return out


# Criterion 8's ThermoML dew points: methane + ethane + pentane, the gas's
# composition the sets' constraints.
DEW_SETS = [("10.1016/j.fluid.2005.11.010", 0), ("10.1021/acs.jced.8b00706", 0)]


def dew_points():
    out = []
    for doi, k in DEW_SETS:
        comps, cons, rows = data_set(fetch(doi), k)
        assert comps == ["methane", "ethane", "pentane"], comps
        z = {c: cons[("Mole fraction", c)] for c in ["methane", "ethane"]}
        out.append({"name": f"methane + ethane + pentane ({doi})",
                    "compounds": [{"name": "methane", "cas": CAS["methane"], "amount": z["methane"]},
                                  {"name": "ethane", "cas": CAS["ethane"], "amount": z["ethane"]},
                                  {"name": "pentane", "cas": CAS["pentane"], "amount": "the rest"}],
                    "basis": "mole fraction", **source(doi, [k]), "units": {"T": "K", "P": "kPa"},
                    "dew": [{"T": only(r, "Temperature, K"), "P": only(r, "Vapor or sublimation pressure, kPa")}
                            for r in rows],
                    "bubble": []})
    return out


# Gonzalez and Lee 1968: Table II's compositions (mole %) and Table III's
# dew and bubble points (psia, °F, g/cc) of the three samples with no
# helium, in the table's order; "c" marks the point the table calls
# critical. Its C4 to C7 are the normal alkanes (Table I).
GONZALEZ_LEE_CITATION = ("Gonzalez, M. H.; Lee, A. L. Dew and bubble points of simulated natural gases. "
                         "J. Chem. Eng. Data 1968, 13, 172-176, Tables II and III")
GONZALEZ_LEE = {
    "5": {"composition": {"nitrogen": "3.30", "methane": "91.00", "ethane": "5.60", "propane": "0.12"},
          "total": "100.02",
          "dew": "67.4 -170.0 0.006; 123.6 -150.0 0.009; 215.9 -130.0 0.016; 241.6 -130.0 0.023; 434.9 -110.0 0.043; "
                 "643.9 -100.0 0.074; 804.6 -98.0 0.141; 781.9 -99.0 0.147; 776.4 -100.0 0.154; 774.6c -101.0 0.161",
          "bubble": "760.1 -104.4 0.209; 721.6 -110.0 0.235; 747.4 -110.0 0.235; 644.9 -120.0 0.258; "
                    "475.9 -140.0 0.302; 337.6 -160.0 0.329; 233.6 -180.0 0.348; 152.4 -200.0 0.348"},
    "6": {"composition": {"nitrogen": "3.10", "methane": "81.40", "ethane": "11.10", "propane": "1.80",
                          "n-butane": "0.26", "n-hexane": "2.30"},
          "total": "99.96",
          "dew": "45.4 -70.0 0.006; 61.4 -50.0 0.007; 69.6 -20.0 0.005; 112.6 0.0 0.008; 190.4 20.0 0.010; "
                 "244.6 30.0 0.053; 277.4 35.0 0.054; 333.4 40.0 0.058; 378.4 44.0 0.061; 419.6 47.0 0.063; "
                 "521.9 51.0 0.070; 609.4 51.7 0.077; 649.9 51.0 0.081; 732.9 49.0 0.082; 816.9 45.0 0.083; "
                 "816.6 45.0 0.082; 1143.4 35.0 0.090",
          "bubble": "913.9 -80.0 0.275; 745.1 -100.0 0.316; 582.9 -120.0 0.350; 433.6 -140.0 0.375; "
                    "313.4 -160.0 0.394; 186.4 -190.0 0.432; 121.6 -220.0 0.455"},
    "10": {"composition": {"nitrogen": "1.40", "methane": "94.30", "ethane": "2.70", "propane": "0.74",
                           "n-butane": "0.49", "n-pentane": "0.10", "n-hexane": "0.27"},
           "total": "100.00",
           "dew": "30.4 -140.0 0.003; 62.4 -100.0 0.006; 114.1 -80.0 0.009; 178.8 -60.0 0.013; 277.3 -50.0 0.020; "
                  "378.9 -40.0 0.027; 604.4 -30.0 0.051; 431.2 -35.0 0.031; 473.8 -30.0 0.044; 831.7 -31.0 0.073; "
                  "940.4 -35.0 0.089; 941.2 -40.0 0.097; 1028.4 -50.0 0.118; 1029.6 -60.0 0.127; 1010.4 -70.0 0.142; "
                  "948.6 -80.0 0.146; 840.0 -93.9 0.158; 822.4 -95.7 0.169; 809.1c -97.7 0.171",
           "bubble": "768.4 -105.0 0.171; 720.4 -110.0 0.200; 536.0 -130.0 0.252; 311.4 -160.0 0.289; "
                     "163.4 -190.0 0.321; 105.4 -210.0 0.343"},
}

# Avila et al. 2002: Table 1's gases (mol %, methane the rest) and Table
# 2's dry dew points (T/K, P/1e5 Pa), in the table's order.
AVILA_CITATION = ("Avila, S.; Blanco, S. T.; Velasco, I.; Rauzy, E.; Otin, S. Thermodynamic properties of synthetic "
                  "natural gases. 1. Dew-point curves of synthetic natural gases and their mixtures with water and "
                  "methanol. Measurement and correlation. Ind. Eng. Chem. Res. 2002, 41, 3714-3721, Tables 1 and 2")
AVILA_COMPONENTS = ["nitrogen", "carbon dioxide", "ethane", "propane", "isobutane", "n-butane", "isopentane",
                    "n-pentane", "n-hexane", "n-heptane", "n-octane"]
AVILA = {
    "1": {"composition": "0.618 0.187 0.082 0.065 0.050 - 0.017 - 0.032 0.0027 0.0033",
          "dew": "229.7 2.3; 236.4 4.9; 241.8 9.9; 244.4 14.9; 245.3 19.7; 245.5 25.1; 245.2 29.3; 244.1 34.6; "
                 "242.5 39.3; 240.8 44.1; 238.4 49.0; 234.9 54.1; 229.4 59.1; 225.4 62.4; 219.8 63.9; 213.1 63.5; "
                 "210.0 62.3; 204.7 59.6"},
    "2": {"composition": "0.313 0.202 8.038 0.801 0.081 0.123 0.010 0.0079 0.0047 0.0011 -",
          "dew": "205.8 2.5; 212.1 5.5; 219.5 10.0; 224.5 14.9; 227.4 19.4; 228.5 24.8; 229.1 29.8; 228.7 34.3; "
                 "228.5 40.6; 228.0 45.0; 228.0 49.7; 227.7 53.9; 226.6 58.8; 224.9 65.8; 221.1 69.7; 213.8 67.5; "
                 "211.6 62.7"},
    "3": {"composition": "2.80 0.20 0.18 0.1029 0.0499 0.0095 0.0166 - 0.0160 0.0054 0.0038",
          "dew": "236.8 4.7; 241.8 8.9; 245.0 15.1; 246.5 20.0; 246.4 25.0; 245.5 30.0; 244.7 35.6; 243.3 40.0; "
                 "241.5 45.0; 238.9 50.3; 235.8 54.7; 230.0 59.0; 221.2 64.1; 213.4 63.8; 203.0 59.7; 197.0 54.7; "
                 "195.5 50.4"},
    "4": {"composition": "6.90 0.51 2.72 0.85 0.17 0.32 0.0850 0.0940 0.119 0.0258 0.0180",
          "dew": "247.7 1.9; 252.8 3.0; 260.7 5.2; 266.5 9.2; 271.3 14.4; 274.1 19.9; 275.8 25.0; 276.6 29.4; "
                 "277.1 35.0; 277.3 39.3; 277.0 44.5; 276.5 49.5; 275.5 54.8; 274.8 60.0; 273.4 64.9; 272.4 70.3; "
                 "270.9 75.9; 268.8 81.1; 267.1 84.4; 265.6 87.7; 263.7 91.4; 262.0 95.5; 258.7 100.0; "
                 "249.7 105.3; 247.6 106.0; 245.3 105.9; 241.5 105.8; 237.7 102.2; 231.8 99.2; 229.2 95.1; "
                 "226.1 90.2; 222.7 85.4; 221.3 82.8; 218.5 78.2; 216.4 73.7; 211.6 67.9"},
    "5": {"composition": "5.651 0.284 7.526 2.009 0.305 0.520 0.120 0.144 0.068 0.0138 0.011",
          "dew": "243.4 2.0; 249.8 3.4; 254.1 5.0; 258.3 7.0; 262.4 9.9; 266.7 14.7; 269.7 20.1; 271.4 24.6; "
                 "272.7 30.6; 273.2 35.1; 273.3 40.0; 273.5 45.0; 273.2 50.0; 272.5 55.0; 271.8 60.1; 269.4 66.2; "
                 "267.6 71.4; 264.6 75.3; 262.1 80.2; 257.9 84.8; 252.1 88.5; 246.1 91.4; 241.9 92.3; 231.4 90.5; "
                 "228.1 88.7; 223.3 82.8; 215.7 74.2"},
}
AVILA_AAD = {"1": "0.8", "2": "3.0", "3": "1.2", "4": "3.7", "5": "1.7"}


def rows(s, keys):
    out = []
    for row in s.split(";"):
        vals = row.split()
        assert len(vals) == len(keys), (row, keys)
        out.append(dict(zip(keys, vals)))
    return out


def gonzalez_lee():
    out = []
    for sample, d in GONZALEZ_LEE.items():
        out.append({"name": f"Gonzalez and Lee's sample {sample}",
                    "compounds": [{"name": n, "cas": PAPER_CAS[n], "amount": v} for n, v in d["composition"].items()],
                    "total": d["total"], "basis": "mole %",
                    "citation": GONZALEZ_LEE_CITATION, "doi": "10.1021/je60037a008",
                    "units": {"T": "degF", "P": "psia", "rho": "g/cm3"},
                    "accuracy": "dew and bubble points within 0.1 degF and 0.3 psi; densities 1.5% (vapour), 1.0% (liquid)",
                    "dew": rows(d["dew"], ["P", "T", "rho"]), "bubble": rows(d["bubble"], ["P", "T", "rho"])})
    return out


def avila():
    out = []
    for gas, d in AVILA.items():
        comp = {}
        for name, v in zip(AVILA_COMPONENTS, d["composition"].split()):
            if v != "-":
                comp[name] = v
        comp["methane"] = "the rest"
        out.append({"name": f"Avila et al.'s gas {gas}",
                    "compounds": [{"name": n, "cas": PAPER_CAS[n], "amount": v} for n, v in comp.items()],
                    "basis": "mole %", "citation": AVILA_CITATION, "doi": "10.1021/ie0110282",
                    "units": {"T": "K", "P": "1e5 Pa"},
                    "accuracy": "dew-point T within 0.1 K, P within 0.1% of the range",
                    "papers_aad_K": AVILA_AAD[gas], "dew": rows(d["dew"], ["T", "P"]), "bubble": []})
    return out


def azeotropes():
    doi = "10.1016/j.jct.2013.08.020"
    root = fetch(doi)
    comps, _, trows = data_set(root, 10)
    comps2, _, xrows = data_set(root, 11)
    assert comps == comps2 == ["ethanol", "water"]
    assert only(trows[0], "Pressure, kPa") == only(xrows[0], "Pressure, kPa")
    out = [{"system": comps, "cas": [CAS[c] for c in comps], **source(doi, [10, 11]),
            "P_kPa": only(trows[0], "Pressure, kPa"),
            "x1": only(xrows[0], "Azeotropic composition: mole fraction", "Liquid", "ethanol"),
            "T": only(trows[0], "Azeotropic temperature, K")}]
    hiaki = ("Hiaki, T.; Kurihara, K.; Kojima, K. Vapor-liquid equilibria for acetone + chloroform + methanol and "
             "constituent binary systems at 101.3 kPa. J. Chem. Eng. Data 1994, 39, 714-719, Table 5")
    for a, b, x1, t, kind in [("acetone", "chloroform", "0.363", "337.62", "maximum boiling"),
                              ("chloroform", "methanol", "0.650", "326.48", "minimum boiling"),
                              ("methanol", "acetone", "0.225", "328.39", "minimum boiling")]:
        out.append({"system": [a, b], "cas": [PAPER_CAS[a], PAPER_CAS[b]], "doi": "10.1021/je00016a017",
                    "citation": hiaki, "P_kPa": "101.3", "x1": x1, "T": t, "kind": kind})
    return out


def main():
    out = {
        "source": {"generator": "tools/gen_m12_published.py", "archive": "NIST TRC ThermoML Archive, doi:10.18434/mds2-2422",
                   "terms": "NIST's open licence, NIST acknowledged as the source; shared with the journals' permission",
                   "papers": "typed from the papers' tables, each set's citation and doi; the papers stay out of the repository",
                   "generated": datetime.date.today().isoformat()},
        "note": ("Each value as printed, a string, in the units its keys or the set's units name. lkp_vle: x_methane "
                 "the liquid's methane, y_other the vapour's other compound, at T and the bubble P. cpa: the binodal's "
                 "one liquid; hexane in water; the ternary's two liquids; Tsonopoulos and Wilson's x_hc (hexane in the "
                 "aqueous liquid) and x_w (water in the hexane). critical: x the fraction of x_of. envelopes: dew and "
                 "bubble points, a trailing c on P the table's critical point; each compound's amount in the basis named, 'the rest' the remainder."),
        "lkp_vle": lkp_vle(),
        "cpa": cpa(),
        "pcsaft_pure": pcsaft_pure(),
        "psrk": psrk(),
        "critical": critical(),
        "envelopes": dew_points() + gonzalez_lee() + avila(),
        "azeotropes": azeotropes(),
    }
    (ROOT / "testdata" / "m12_published.json").write_text(json.dumps(out, indent=1, ensure_ascii=False) + "\n",
                                                         encoding="utf-8", newline="\n")
    print(len(out["lkp_vle"]), "LKP sets,", sum(len(s["points"]) for s in out["lkp_vle"]), "points")
    print(len(out["critical"]), "critical sets,", sum(len(s["points"]) for s in out["critical"]), "points")
    print(len(out["envelopes"]), "envelopes,", sum(len(s["dew"]) + len(s["bubble"]) for s in out["envelopes"]), "points")
    print(len(out["azeotropes"]), "azeotropes")


if __name__ == "__main__":
    main()
