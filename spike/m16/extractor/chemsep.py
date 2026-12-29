"""M16 step 0: does ChemSep LITE's solver run an extractor from a script?

Seader's example 10.5, case A, written as a .sep case: a "Simple Extractor"
(operation kind 8 in wincs.exe's list) with the liquid-liquid K model
(gamma, 7) on NRTL. ChemSep flashes each feed and calls it the light phase
or the heavy one, and the light one must rise: the solvent goes in at the
top and the heptane at the bottom, Seader's cascade upside down. Its
"vapour" is then the raffinate, and its "liquid" the extract.

    uv run --python <python 3.13> spike/m16/extractor/chemsep.py
"""
import re
import sys
import tempfile
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "chemsep"))
import pcd  # noqa: E402
import sep  # noqa: E402
import write_case as wc  # noqa: E402

CAS = ["142-82-5", "71-43-2", "68-12-2", "7732-18-5"]
T, P, R = 293.15, 137895.0, 8.3144  # M7's step 13: ChemSep's NRTL takes R = 8.3144
PAIRS = {(3, 1): (2.036, 1.910, 0.25), (4, 1): (7.038, 4.806, 0.15), (2, 1): (1.196, -0.355, 0.30),
         (4, 3): (2.506, -2.128, 0.253), (2, 3): (-0.240, 0.676, 0.425), (2, 4): (3.639, 5.750, 0.203)}


def case(kind="8 Operation kind Simple Extractor", k="7 K model Liquid-Liquid (gamma)", solvent=(0, 0, 750.0, 250.0), stages=5):
    recs = pcd.records(pcd.load())
    root = str(sep.CHEMSEP) + "\\"
    names, lines = [], ["4 Number of Components"]
    for cas in CAS:
        name, index = wc.component(cas)
        lines += [f"{recs[name] // 1024} {index} Library Offset, Index CAS={cas} CID={name.replace(' ', '_')}", f"Name={name}", f"Lib={root}pcd\\chemsep1.pcd"]
        names.append(name)
    text = sep.read(sep.CHEMSEP / "AcetoneAbsorber_HenrysLaw.sep")
    text = text[: text.find("[End of Input]") + len("[End of Input]")] + "\n"
    text = re.sub(r"^\[Henry Components\].*?(?=^\[Enthalpy\])", "", text, flags=re.M | re.S)
    put = lambda n, b: wc.replace_section(text, n, "\n".join(b))  # noqa: E731
    text = put("Components", lines)
    text = put("Operation", ["2 Operation Column", kind, "5 Condenser None", "5 Reboiler None", f"{stages} Stages", "2 Feed stages",
                             "0 Sidestream stages", f"F=1,{stages}", "S=", "0 Pumparound stages", "P=", "0 Interconnections", "I="])
    text = put("Thermodynamics", [k, "6 1 Activity coefficient NRTL", "*  Wilson model *", "*  UNIQUAC model *", "*  Equation of State *", "*  Cubic EOS *",
                                  "*  Virial EOS *", "1 Vapour pressure Antoine", "0 Henry's law", "*  Henry's default *"])
    text = put("Enthalpy", ["1 Enthalpy None", "1 Enthalpy reference state Vapour", "298.15 Enthalpy reference temperature",
                            "1 Formation enthalpies Excluded", "298.15 Exergy surroundings temperature"])
    rows = ["      i      j          Aij          Aji          aij  Component Component"]
    for (i, j), (a, b, al) in PAIRS.items():
        i, j, a, b = (i, j, a, b) if i < j else (j, i, b, a)
        rows.append(f"{i:7d}{j:7d}{a * R * T:13.6f}{b * R * T:13.6f}{al:13.4f}  {names[i-1]}/{names[j-1]}")
    text = put("NRTL Data", rows)
    text = put("Pressures", ["1 Column pressure Constant pressure", "* Condenser pressure", f"{P} Top pressure", "* Pressure Drop", "* Bottom pressure"])
    feeds = ["2 Number"]
    for n, (stage, flows) in enumerate(((1, solvent), (stages, (300.0, 100.0, 0, 0))), 1):
        feeds += ["1 Feed state T & p", f"{stage} Stage Feed{n}{{not-split}}", f"{T} Temperature", f"{P} Pressure", "* Vapour fraction", "4 componentflows"]
        feeds += [f"{v} Component {i + 1} flow" for i, v in enumerate(flows)]
    text = put("Feeds", feeds)
    text = re.sub(r"^\d+ Last stage", f"{stages} Last stage", text, flags=re.M)
    return text


def go(label, text):
    work = Path(tempfile.mkdtemp(prefix="sep-ext-"))
    text = sep.solve_options(sep.localise(text, work), tol=1e-12, iterations=200)
    try:
        solved, out, wall = sep.run(text, work, timeout=20)
    except RuntimeError as e:
        print(f"{label}: {str(e)[-600:]}")
        return
    r = sep.results(solved)
    print(f"{label}: converged {r['converged']}, {r['iterations']} iterations, {wall:.2f} s")
    if not r["converged"]:
        print("   ", out[-900:].replace("\n", "\n    "))
        return
    for row in r["profile"]:
        print("    stage T P V L", row)
    for tag, m in (("raffinate, its vapour", r["y"]), ("extract, its liquid", r["x"])):
        print("   ", tag)
        for name, vals in zip(CAS, m):
            print("     ", f"{name:10s}", *[f"{v:.6g}" for v in vals])


if __name__ == "__main__":
    go("as written", case())
