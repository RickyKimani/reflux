"""A ChemSep case written from reflux's data, solved, and read back at full
precision (M7 step 0).

    uv run --python <3.13> spike/chemsep/write_case.py [OUT.json]

The case is a PR depropanizer on reflux's own models: each compound found
in chemsep1.pcd by the name in its reflux component file, kij from the
vendored pr.ipd (the first entry for a pair, as `components` takes it; a
missing pair zero), the equation of state's enthalpies, the T correlation
for the ideal-gas Cp, feeds not split, and an accuracy of 1e-12.

The profile prints T to 0.01 K, so the case is solved twice: once to learn
its iterations, then again with the thermodynamics log on from its last
iteration, whose report phase prints each stage's T to 17 digits.
"""

import json
import re
import sys
import tempfile
import tomllib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import pcd  # noqa: E402
import sep  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
TEMPLATE = sep.CHEMSEP / "Depropanizer.sep"

CONDENSER = {"total": "1 Condenser Total (Liquid product)", "partial": "3 Condenser Partial (Vapour product)", "none": "5 Condenser None"}
REBOILER = {"partial": "1 Reboiler Partial (Liquid product)", "none": "5 Reboiler None"}
# [Condenser] and [Reboiler] "Type" codes, from wincs.exe's lists.
CONDENSER_SPEC = {"reflux_ratio": 1, "duty": 2, "temperature": 3, "distillate": 4, "reflux_flow": 5, "component_flow": 6, "mole_fraction": 7, "recovery": 8}
REBOILER_SPEC = {"boilup_ratio": 1, "duty": 2, "temperature": 3, "bottoms": 4, "boilup_flow": 5, "component_flow": 6, "mole_fraction": 7, "recovery": 8}


def component(cas):
    d = tomllib.loads((ROOT / "data" / "components" / f"{cas}.toml").read_text(encoding="utf-8"))
    return d["name"], d["ids"]["chemsep_index"]


def kij_pr(cas):
    """The first pr.ipd entry for each pair, as `components` takes it."""
    out = {}
    for line in (ROOT / "data" / "vendor" / "chemsep" / "pr.ipd").read_text(encoding="latin-1").splitlines():
        p = line.split()
        if len(p) >= 3 and re.match(r"^\d+-\d+-\d$", p[0]) and re.match(r"^\d+-\d+-\d$", p[1]):
            if p[0] in cas and p[1] in cas:
                i, j = sorted((cas.index(p[0]), cas.index(p[1])))
                out.setdefault((i, j), p[2])
    return out


def replace_section(text, name, body):
    pat = re.compile(r"^\[" + re.escape(name) + r"\]\s*\n(.*?)(?=^\[)", re.M | re.S)
    if not pat.search(text):
        raise KeyError(name)
    return pat.sub(lambda _m: f"[{name}]\n{body.rstrip()}\n\n", text, count=1)


def build(case):
    b = pcd.load()
    recs = pcd.records(b)
    root = str(sep.CHEMSEP) + "\\"
    lines = [f"{len(case['cas'])} Number of Components"]
    names = []
    for cas in case["cas"]:
        name, index = component(cas)
        off = recs[name] // 1024
        # gf-col2 needs CID= (any id; the examples have a formula or the name), not DT= or CHK=.
        lines += [f"{off} {index} Library Offset, Index CAS={cas} CID={name.replace(' ', '_')}", f"Name={name}", f"Lib={root}pcd\\chemsep1.pcd"]
        names.append(name)
    text = sep.read(TEMPLATE)
    text = text[: text.find("[End of Input]") + len("[End of Input]")] + "\n"
    text = replace_section(text, "Components", "\n".join(lines))
    n = case["stages"]
    feed_stages = ",".join(str(f["stage"]) for f in case["feeds"])
    text = replace_section(text, "Operation", "\n".join([
        "2 Operation Column", "1 Operation kind Simple Distillation",
        CONDENSER[case["condenser"]], REBOILER[case["reboiler"]],
        f"{n} Stages", f"{len(case['feeds'])} Feed stages", "0 Sidestream stages", f"F={feed_stages}", "S=",
        "0 Pumparound stages", "P=", "0 Interconnections", "I=",
    ]))
    text = replace_section(text, "Thermodynamics", "\n".join([
        "2 K model EOS", "* * Activity coefficient *", "*  Wilson model *", "*  UNIQUAC model *",
        "3 Equation of State Cubic", "5 Cubic EOS Peng-Robinson 76", "*  Virial EOS *", "*  Vapour pressure *",
        "0 Henry's law", "*  Henry's default *",
    ]))
    text = replace_section(text, "Enthalpy", "\n".join([
        case.get("enthalpy", "6 Enthalpy Peng-Robinson 76"), "1 Enthalpy reference state Vapour", "298.15 Enthalpy reference temperature",
        "1 Formation enthalpies Excluded", "298.15 Exergy surroundings temperature",
    ]))
    text = re.sub(r"^\d+ Vapour component Cp .*$", "1 Vapour component Cp T correlation", text, flags=re.M)
    kij = kij_pr(case["cas"])
    rows = ["      i      j          kij  Component Component"]
    for (i, j), k in sorted(kij.items()):
        rows.append(f"{i + 1:7d}{j + 1:7d}{k:>13s}  {names[i]}/{names[j]}")
    text = replace_section(text, "Peng-Robinson 76 Data", "\n".join(rows))
    text = replace_section(text, "Pressures", "\n".join([
        "1 Column pressure Constant pressure", f"{case['pressure']} Condenser pressure", f"{case['pressure']} Top pressure",
        "* Pressure Drop", "* Bottom pressure",
    ]))
    feeds = [f"{len(case['feeds'])} Number"]
    for k, f in enumerate(case["feeds"]):
        feeds += ["1 Feed state T & p", f"{f['stage']} Stage Feed{k + 1}{{not-split}}", f"{f['T']} Temperature", f"{f['P']} Pressure",
                  "0 Vapour fraction", f"{len(case['cas'])} componentflows"]
        feeds += [f"{v} Component {i + 1} flow" for i, v in enumerate(f["flows"])]
    text = replace_section(text, "Feeds", "\n".join(feeds))
    (ck, cv), (rk, rv) = case["specs"]
    text = replace_section(text, "Condenser", f"{CONDENSER_SPEC[ck]} Type x\n{cv} Value Qcondenser\n*  Type *\n* Initialization guess")
    text = replace_section(text, "Reboiler", f"{REBOILER_SPEC[rk]} Type x\n{rv} Value Qreboiler\n*  Type *\n* Initialization guess")
    text = set_initialisation(text)
    return text, names, kij


def set_initialisation(text):
    text = re.sub(r"^\d+ Initialization .*$", "1 Initialization Automatic", text, count=1, flags=re.M)
    return re.sub(r"^\d+ Method .*$", "1 Method Newton's method", text, count=1, flags=re.M)


def full_t(log, profile):
    """Each stage's T from the report phase, to 17 digits: the report
    evaluates the stages in order, so each stage's T is the first fugacity
    call's T after the last stage's that rounds to its profile's 0.01 K.
    (An enthalpy's second call, at T + float32(1e-3), comes after it.)"""
    i = log.find("Run level: Report")
    ts = [float(m.group(1)) for m in re.finditer(r"\* Fugacities: T=\s*(\S+)", log[i:])]
    out, k = [], 0
    for row in profile:
        while k < len(ts) and round(ts[k], 2) != row[1]:
            k += 1
        if k == len(ts):
            raise ValueError(f"stage {row[0]}: no logged T rounds to {row[1]}")
        out.append(ts[k])
    return out


def solve(case, work):
    text, names, kij = build(case)
    text = sep.solve_options(text, tol=1e-12, iterations=200)
    text = sep.localise(text, work)
    first, out1, wall = sep.run(text, work / "1")
    r1 = sep.results(first)
    if not r1["converged"]:
        raise RuntimeError(out1[-1500:])
    logged = sep.set_value(text, "Solve options", "Log thermodynamics", 1)
    logged = sep.set_value(logged, "Solve options", "Log from iteration", max(r1["iterations"], 1))
    second, out2, _ = sep.run(logged, work / "2")
    r2 = sep.results(second)
    t = full_t(out2, r1["profile"])
    return names, kij, r1, r2, t, wall


DEPROPANIZER = {
    "cas": ["74-84-0", "74-98-6", "106-97-8", "109-66-0"],
    "stages": 20,
    "condenser": "total",
    "reboiler": "partial",
    "pressure": 1500000,
    "feeds": [{"stage": 10, "T": 320.0, "P": 1500000, "flows": [0.01, 0.03, 0.05, 0.01]}],
    "specs": [("reflux_ratio", 2.5), ("bottoms", 0.06)],
}


def main():
    """With a second argument `cmo`, the case has no energy balances
    ("Enthalpy None": constant molar overflow in each section)."""
    work = Path(tempfile.mkdtemp(prefix="sepcase-"))
    case = dict(DEPROPANIZER)
    if "cmo" in sys.argv[2:]:
        case["enthalpy"] = "1 Enthalpy None"
    names, kij, r1, r2, t, wall = solve(case, work)
    print("components", names, "kij", kij)
    print(f"converged {r1['converged']} in {r1['iterations']} iterations, {wall:.3f} s; logged rerun {r2['iterations']} iterations")
    same = all(abs(a[1] - b[1]) < 1e-9 for a, b in zip(r1["profile"], r2["profile"]))
    print("rerun's profile the same:", same)
    for row, tt in zip(r1["profile"], t):
        print(f"  stage {row[0]:3d}  T {row[1]:8.2f}  full {tt:.14f}  rounds to profile: {round(tt, 2) == row[1]}")
    if len(sys.argv) > 1:
        Path(sys.argv[1]).write_text(json.dumps({"case": case, "T": t, "x": r1["x"], "y": r1["y"],
                                                 "profile": r1["profile"], "products": r1["products"]}, indent=1),
                                     encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
