# /// script
# requires-python = ">=3.13"
# dependencies = []
# ///
"""ChemSep LITE 8.50 by script, for M7 (steps 12 and 13).

    uv run --python <3.13> tools/gen_m7_chemsep.py sweep [COUNT]

`sweep` runs ChemSep on the column sweep's cases (D20, criterion 7): it asks
`v run tools/column_sweep.vsh --cases FILE` for them (so V must be on the
PATH), writes each case ChemSep can model as a .sep file, solves it from
ChemSep's automatic start with `gf-col2.exe` at an accuracy of 1e-8 and up
to 100 iterations or 15 s, and writes whether it converged, in how many iterations,
into testdata/m7_sweep_chemsep.json. A case it can't model is recorded with
why. `tools/column_sweep.vsh` reads the file into docs/column-robustness.md.

Each case is ChemSep's model of the same name on its own library's data
(chemsep1.pcd), with the case's interaction parameters written into it from
reflux's banks (an empty table is all zeros to ChemSep):
- PR: kij from the vendored pr.ipd, the equation of state's enthalpies;
- NRTL: DECHEMA (an ideal gas, γ, the vapour pressure's T correlation),
  the bank's pairs converted from cal/mol to J/mol, the excess enthalpy;
- Henry's law: each gas in water by the bank's henrys_law.ipd row (reflux
  takes IAPWS's constants there, so the absorbers' numbers differ a
  little; only convergence is compared).
Not modelled: UNIFAC (the case would need its groups and their
parameters written in), and (R, purity), whose two specs are both the
condenser's.

    uv run --python <3.13> tools/gen_m7_chemsep.py examples

`examples` reads each of ChemSep's shipped examples that is an
equilibrium column reflux can model into its setup (criterion 4 as amended
in step 13): its compounds by CAS, its model with the file's own kᵢⱼ or
pairs (ChemSep's τ, A/(8.3144·T) in J/mol), its feeds (each a "split" feed:
flashed at its stage's pressure, its vapour onto the stage above), side
streams, heaters, pressures and end specs as reflux's equations. A liquid
side stream from a partial condenser is a mixed condenser's liquid
distillate. It solves each with ChemSep at 1e-12 three ways: on its own
settings; on them with the library's vapour pressure and ideal-gas Cp (the
T correlations, reflux's), where the file's differ; and on its K values
alone (enthalpy None and the vapour pressure's T correlation). Each stage's
T comes from the thermodynamics log, past every call at the last stage's T
(in a pinch the stages print the same 0.01 K). It writes
testdata/m7_chemsep_examples.json, each example not modelled with why,
and the compounds' library numbers into testdata/m7_chemsep/components.
About ten minutes.

ChemSep, its examples and its library are ChemSep LITE's own, at
%LOCALAPPDATA%\\ChemSepL8v50; the run takes about 0.2 to 0.5 s a case.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "spike" / "chemsep"))
import pcd  # noqa: E402
import sep  # noqa: E402

TEMPLATE = sep.CHEMSEP / "Depropanizer.sep"
SWEEP_OUT = ROOT / "testdata" / "m7_sweep_chemsep.json"

CONDENSER = {
    "total": "1 Condenser Total (Liquid product)",
    "partial": "3 Condenser Partial (Vapour product)",
    "none": "5 Condenser None",
}
REBOILER = {"partial": "1 Reboiler Partial (Liquid product)", "none": "5 Reboiler None"}


def component_index():
    """{name in lower case: (CAS, ChemSep's index, ChemSep's name)} from
    reflux's component files, which keep ChemSep's names."""
    out = {}
    for f in (ROOT / "data" / "components").glob("*.toml"):
        d = tomllib.loads(f.read_text(encoding="utf-8"))
        ids = d.get("ids", {})
        if "chemsep_index" in ids:
            out[d["name"].lower()] = (f.stem, ids["chemsep_index"], d["name"])
    return out


def bank_pairs(file, cas, columns):
    """The first entry for each pair in an .ipd bank, as `components`
    takes it: {(i, j): (fields, swapped)} with i < j in the case's order."""
    out = {}
    for line in (ROOT / "data" / "vendor" / "chemsep" / file).read_text(encoding="latin-1").splitlines():
        p = line.split()
        if len(p) >= 2 + columns and re.match(r"^\d+-\d+-\d$", p[0]) and re.match(r"^\d+-\d+-\d$", p[1]):
            if p[0] in cas and p[1] in cas and p[0] != p[1]:
                a, b = cas.index(p[0]), cas.index(p[1])
                key = (min(a, b), max(a, b))
                if key not in out:
                    out[key] = (p[2 : 2 + columns], a > b)
    return out


def henry_rows(cas):
    """Each gas's row in henrys_law.ipd, by (gas CAS, solvent CAS)."""
    out = {}
    for line in (ROOT / "data" / "vendor" / "chemsep" / "henrys_law.ipd").read_text(encoding="latin-1").splitlines():
        p = line.split()
        if len(p) >= 10 and re.match(r"^\d+-\d+-\d$", p[0]) and re.match(r"^\d+-\d+-\d$", p[1]):
            out.setdefault((p[0], p[1]), p[2:11])
    return out


def replace_section(text, name, body):
    pat = re.compile(r"^\[" + re.escape(name) + r"\]\s*\n(.*?)(?=^\[)", re.M | re.S)
    if not pat.search(text):
        raise KeyError(name)
    return pat.sub(lambda _m: f"[{name}]\n{body.rstrip()}\n\n", text, count=1)


def drop_section(text, name):
    pat = re.compile(r"^\[" + re.escape(name) + r"\]\s*\n(.*?)(?=^\[)", re.M | re.S)
    return pat.sub("", text, count=1)


def insert_before(text, before, name, body):
    i = text.find(f"[{before}]")
    if i < 0:
        raise KeyError(before)
    return text[:i] + f"[{name}]\n{body.rstrip()}\n\n" + text[i:]


# The bank's NRTL energies are cal/mol over DECHEMA's R, 1.98721 (M6's D7);
# ChemSep's case takes J/mol over its own R, which for τ is 8.3144 J/(mol·K)
# (step 13: its logged ln γ give both τ 1.2e-5 below reflux's on 8.3143, its
# enthalpies' R), so each is written times 8.3144/1.98721, to 6 decimals.
CAL_TO_J = 8.3144 / 1.98721


class NotModelled(Exception):
    pass


def build(case, index, enthalpy=None):
    """A case of the sweep (or of `models`, in its form) as a .sep text, or
    NotModelled. enthalpy "none" is ChemSep's constant molar overflow."""
    if case["liquid"] == "UNIFAC":
        raise NotModelled("UNIFAC: the script doesn't write its groups")
    if case["pair"] == "(R, purity)":
        raise NotModelled("(R, purity): both specs are the condenser's")
    names = [index[n.lower()][2] for n in case["names"]]
    cas = [index[n.lower()][0] for n in case["names"]]
    b = pcd.load()
    recs = pcd.records(b)
    root = str(sep.CHEMSEP) + "\\"
    lines = [f"{len(names)} Number of Components"]
    for name, c in zip(names, cas):
        # ChemSep's library names compounds as its XML does; reflux's files
        # keep those names.
        if name not in recs:
            raise NotModelled(f"{name} isn't in chemsep1.pcd by that name")
        off = recs[name] // 1024
        lines += [
            f"{off} {index[name.lower()][1]} Library Offset, Index CAS={c} CID={name.replace(' ', '_')}",
            f"Name={name}",
            f"Lib={root}pcd\\chemsep1.pcd",
        ]
    text = sep.read(TEMPLATE)
    text = text[: text.find("[End of Input]") + len("[End of Input]")] + "\n"
    text = replace_section(text, "Components", "\n".join(lines))
    n = case["stages"]
    absorber = case["condenser"] == "none"
    feeds = case["feeds"]
    text = replace_section(
        text,
        "Operation",
        "\n".join(
            [
                "2 Operation Column",
                "4 Operation kind Simple Absorber/Stripper" if absorber else "1 Operation kind Simple Distillation",
                CONDENSER[case["condenser"]],
                REBOILER[case["reboiler"]],
                f"{n} Stages",
                f"{len(feeds)} Feed stages",
                "0 Sidestream stages",
                "F=" + ",".join(str(f["stage"]) for f in feeds),
                "S=",
                "0 Pumparound stages",
                "P=",
                "0 Interconnections",
                "I=",
            ]
        ),
    )
    if case["liquid"] in ("PR", "SRK"):
        pr = case["liquid"] == "PR"
        text = replace_section(
            text,
            "Thermodynamics",
            "\n".join(
                [
                    "2 K model EOS",
                    "* * Activity coefficient *",
                    "*  Wilson model *",
                    "*  UNIQUAC model *",
                    "3 Equation of State Cubic",
                    "5 Cubic EOS Peng-Robinson 76" if pr else "3 Cubic EOS Soave-RK",
                    "*  Virial EOS *",
                    "*  Vapour pressure *",
                    "0 Henry's law",
                    "*  Henry's default *",
                ]
            ),
        )
        h_line = "6 Enthalpy Peng-Robinson 76" if pr else "4 Enthalpy Soave-RK"
        rows = ["      i      j          kij  Component Component"]
        for (i, j), (f, _) in sorted(bank_pairs("pr.ipd" if pr else "srk.ipd", cas, 1).items()):
            rows.append(f"{i + 1:7d}{j + 1:7d}{f[0]:>13s}  {names[i]}/{names[j]}")
        if pr:
            text = replace_section(text, "Peng-Robinson 76 Data", "\n".join(rows))
        else:
            text = drop_section(text, "Peng-Robinson 76 Data")
            text = insert_before(text, "Reaction data", "Soave-RK Data", "\n".join(rows))
    else:
        henry = [index[g.lower()][2] for g in case["henry"]]
        text = replace_section(
            text,
            "Thermodynamics",
            "\n".join(
                [
                    "4 K model DECHEMA",
                    "6 1 Activity coefficient NRTL",
                    "*  Wilson model *",
                    "*  UNIQUAC model *",
                    "*  Equation of State *",
                    "*  Cubic EOS *",
                    "*  Virial EOS *",
                    "3 Vapour pressure T correlation",
                    f"{1 if henry else 0} Henry's law",
                    "5 Henry's default Peng-Robinson 76" if henry else "*  Henry's default *",
                ]
            ),
        )
        h_line = "3 Enthalpy Excess"
        text = drop_section(text, "Peng-Robinson 76 Data")
        nrtl = bank_pairs("nrtl.ipd", cas, 3)
        rows = ["      i      j          Aij          Aji          aij  Component Component"]
        solvents = [k for k, nm in enumerate(names) if nm not in henry]
        for a in range(len(names)):
            for c in range(a + 1, len(names)):
                if (a, c) in nrtl:
                    f, swapped = nrtl[(a, c)]
                    aij, aji = float(f[0]) * CAL_TO_J, float(f[1]) * CAL_TO_J
                    if swapped:
                        aij, aji = aji, aij
                    rows.append(f"{a + 1:7d}{c + 1:7d}{aij:16.6f}{aji:16.6f}{float(f[2]):13.4f}  {names[a]}/{names[c]}")
                elif a in solvents and c in solvents:
                    raise NotModelled(f"no NRTL pair for {names[a]} and {names[c]}")
                else:
                    rows.append(f"{a + 1:7d}{c + 1:7d}            *            *            *  {names[a]}/{names[c]}")
        text = insert_before(text, "Reaction data", "NRTL Data", "\n".join(rows))
        if henry:
            hr = henry_rows(cas)
            data = []
            for g in henry:
                gi = names.index(g)
                for s in solvents:
                    row = hr.get((cas[gi], cas[s]))
                    if row:
                        data.append(f"{gi + 1} {s + 1} " + " ".join(row) + f" {g} in {names[s]}")
                    else:
                        data.append(f"{gi + 1} {s + 1} 1 0 * * * * * * * {g} in {names[s]}")
            text = insert_before(text, "Enthalpy", "Henry Components", f"{len(henry)} " + " ".join(g.title() for g in henry))
            text = insert_before(text, "Enthalpy", "Henry Data", f"{len(data)}\ni j b # t T A B C D E\n" + "\n".join(data))
    text = replace_section(
        text,
        "Enthalpy",
        "\n".join(
            [
                "1 Enthalpy None" if enthalpy == "none" else h_line,
                "1 Enthalpy reference state Vapour",
                "298.15 Enthalpy reference temperature",
                "1 Formation enthalpies Excluded",
                "298.15 Exergy surroundings temperature",
            ]
        ),
    )
    text = re.sub(r"^\d+ Vapour component Cp .*$", "1 Vapour component Cp T correlation", text, flags=re.M)
    p = case["P"]
    text = replace_section(
        text,
        "Pressures",
        "\n".join(
            [
                "1 Column pressure Constant pressure",
                f"{p!r} Condenser pressure",
                f"{p!r} Top pressure",
                "* Pressure Drop",
                "* Bottom pressure",
            ]
        ),
    )
    out = [f"{len(feeds)} Number"]
    for k, f in enumerate(feeds):
        out += [
            "1 Feed state T & p",
            f"{f['stage']} Stage Feed{k + 1}{{not-split}}",
            f"{f['T']!r} Temperature",
            f"{f['P']!r} Pressure",
            "* Vapour fraction",
            f"{len(names)} componentflows",
        ]
        out += [f"{v / 1000.0!r} Component {i + 1} flow" for i, v in enumerate(f["flows"])]
    text = replace_section(text, "Feeds", "\n".join(out))
    if absorber:
        text = drop_section(text, "Condenser")
        text = drop_section(text, "Reboiler")
    else:
        v = case["values"]
        lk, hk = case["keys"]
        if case["pair"] == "(D, R)":
            cond = f"1 Type Reflux ratio\n{v[1]!r} Value Qcondenser"
            reb = f"4 Type Bottom product flow rate\n{(100.0 - v[0]) / 1000.0!r} Value Qreboiler"
        elif case["pair"] == "(B, boil-up)":
            cond = f"4 Type Top product flow rate\n{(100.0 - v[0]) / 1000.0!r} Value Qcondenser"
            reb = f"1 Type Reboil ratio\n{v[1]!r} Value Qreboiler"
        else:
            cond = f"8 Type Recovery of a component\n{v[0]!r} Value Qcondenser\n{lk + 1} 1st comp."
            reb = f"8 Type Recovery of a component\n{v[1]!r} Value Qreboiler\n{hk + 1} 1st comp."
        text = replace_section(text, "Condenser", cond + "\n*  Type *\n* Initialization guess")
        text = replace_section(text, "Reboiler", reb + "\n*  Type *\n* Initialization guess")
    text = re.sub(r"^\d+ Initialization .*$", "1 Initialization Automatic", text, count=1, flags=re.M)
    text = re.sub(r"^\d+ Method .*$", "1 Method Newton's method", text, count=1, flags=re.M)
    return text


def sweep_cases(count):
    with tempfile.TemporaryDirectory() as d:
        path = Path(d) / "cases.json"
        # `v run`, not `v -o`: a .vsh built with -o is run as well, with no
        # arguments (the whole sweep). A sweep running at the same time holds
        # tools/column_sweep.exe, so run this after it.
        cmd = ["v", "run", str(ROOT / "tools" / "column_sweep.vsh")]
        if count:
            cmd.append(str(count))
        cmd += ["--cases", str(path)]
        subprocess.run(cmd, check=True, cwd=ROOT)
        return json.loads(path.read_text(encoding="utf-8"))


def sweep_one(case, index, work):
    """One case of the sweep: its record, ChemSep's outcome or why it can't
    model it."""
    rec = {"index": case["index"]}
    try:
        text = build(case, index)
    except NotModelled as e:
        why = str(e)
        rec.update(modelled=False, why=why.split(":")[0] if "UNIFAC" in why or "R, purity" in why else why)
        return rec
    here = work / str(case["index"])
    text = sep.solve_options(text, tol=1e-8, iterations=100)
    text = sep.localise(text, here)
    try:
        solved, _, _ = sep.run(text, here, timeout=15)
        r = sep.results(solved)
        rec.update(modelled=True, converged=bool(r["converged"]), iterations=r["iterations"] or 0)
        # A convergence to an empty column isn't an answer: case 81's
        # "converged" in 2 iterations with flows of 1e-7 to 1e-16 kmol/s
        # between its stages and T jumping 185, 422, 208 K.
        inner = r["profile"][1:-1]
        feed = sum(sum(f["flows"]) for f in case["feeds"]) / 1000.0
        if rec["converged"] and inner and min(min(row[3], row[4]) for row in inner) < 1e-6 * feed:
            rec.update(converged=False, why="converged to vanishing flows")
    except RuntimeError as e:
        rec.update(modelled=True, converged=False, iterations=0,
                   why="no answer in 15 s" if "timed out" in str(e) else str(e)[:200])
    shutil.rmtree(here, ignore_errors=True)
    return rec


def sweep(count=None):
    """Four cases at once: gf-col2.exe is single-threaded, and each case
    runs in a folder of its own."""
    from concurrent.futures import ThreadPoolExecutor

    data = sweep_cases(count)
    index = component_index()
    work = Path(tempfile.mkdtemp(prefix="sepsweep-"))
    with ThreadPoolExecutor(4) as pool:
        out = list(pool.map(lambda c: sweep_one(c, index, work), data["cases"]))
    for rec in out:
        print(rec, flush=True)
    shutil.rmtree(work, ignore_errors=True)
    SWEEP_OUT.write_bytes(
        (
            json.dumps(
                {
                    "source": "ChemSep LITE 8.50 (gf-col2.exe), automatic start, accuracy 1e-8, 100 iterations, 15 s at most a case, by tools/gen_m7_chemsep.py sweep",
                    "seed": data["seed"],
                    "cases": out,
                },
                indent=1,
            )
            + "\n"
        ).encode("utf-8")
    )
    print("wrote", SWEEP_OUT)


# Criterion 4's cases on reflux's own models: ChemSep's library numbers
# written as reflux component files (MODELS_COMPONENTS), each solved by
# ChemSep at 1e-12 with constant molar overflow ("none") and, for the cubics,
# the equation of state's enthalpies ("eos"); each stage's T read to 17
# digits from its log.
MODELS_OUT = ROOT / "testdata" / "m7_chemsep.json"
MODELS_COMPONENTS = ROOT / "testdata" / "m7_chemsep" / "components"
DEPROPANIZER = ["ethane", "propane", "n-butane", "n-pentane"]
MODEL_CASES = [
    dict(name="pr_depropanizer", liquid="PR", names=DEPROPANIZER, stages=20, feed_stage=10, P=15e5, T=320.0,
         flows=[10.0, 30.0, 50.0, 10.0], R=2.5, B=60.0, enthalpies=["none", "eos"]),
    dict(name="srk_depropanizer", liquid="SRK", names=DEPROPANIZER, stages=20, feed_stage=10, P=15e5, T=320.0,
         flows=[10.0, 30.0, 50.0, 10.0], R=2.5, B=60.0, enthalpies=["none", "eos"]),
    # γ–φ compares its K values alone (criterion 4 as amended in step 0):
    # ChemSep's DECHEMA liquid enthalpy isn't reflux's.
    dict(name="nrtl_methanol_water", liquid="NRTL", names=["methanol", "water"], stages=15, feed_stage=8, P=101325.0,
         T=330.0, flows=[50.0, 50.0], R=1.5, B=50.0, enthalpies=["none"]),
]


def as_sweep_case(m):
    """A model case in the sweep's form, for build: (D, R) with D = F − B."""
    total = sum(m["flows"])
    return {
        "index": 0,
        "names": m["names"],
        "liquid": m["liquid"],
        "henry": [],
        "pair": "(D, R)",
        "values": [total - m["B"], m["R"]],
        "keys": [0, 1],
        "stages": m["stages"],
        "condenser": "total",
        "reboiler": "partial",
        "P": m["P"],
        "feeds": [{"stage": m["feed_stage"], "T": m["T"], "P": m["P"], "flows": m["flows"]}],
    }


def full_t(log, profile):
    """Each stage's T from the report phase's log, to 17 digits: the report
    evaluates the stages in order, so each stage's T is the first fugacity
    (an equation of state) or activity (γ–φ) call's T after the last
    stage's that rounds to its profile's 0.01 K (step 0's write_case.py)."""
    i = log.find("Run level: Report")
    ts = [float(m.group(1)) for m in re.finditer(r"\* (?:Fugacities|Activities): T=\s*(\S+)", log[i:])]
    out, k = [], 0
    for row in profile:
        while k < len(ts) and round(ts[k], 2) != row[1]:
            k += 1
        if k == len(ts):
            raise ValueError(f"stage {row[0]}: no logged T rounds to {row[1]}")
        out.append(ts[k])
    return out


def models():
    index = component_index()
    cas = sorted({index[n][0] for m in MODEL_CASES for n in m["names"]})
    pcd.overrides(cas, MODELS_COMPONENTS)
    out = []
    work = Path(tempfile.mkdtemp(prefix="sepmodels-"))
    for m in MODEL_CASES:
        for h in m["enthalpies"]:
            text = build(as_sweep_case(m), index, enthalpy=h)
            text = sep.solve_options(text, tol=1e-12, iterations=200)
            text = sep.localise(text, work)
            first, out1, wall = sep.run(text, work / f"{m['name']}_{h}_1")
            r1 = sep.results(first)
            if not r1["converged"]:
                raise RuntimeError(f"{m['name']} {h}: not converged: {out1[-800:]}")
            logged = sep.set_value(text, "Solve options", "Log thermodynamics", 1)
            logged = sep.set_value(logged, "Solve options", "Log from iteration", max(r1["iterations"], 1))
            _, out2, _ = sep.run(logged, work / f"{m['name']}_{h}_2")
            ts = full_t(out2, r1["profile"])
            rec = {
                "name": m["name"],
                "model": m["liquid"],
                "enthalpy": h,
                "cas": [index[n][0] for n in m["names"]],
                "stages": m["stages"],
                "feed_stage": m["feed_stage"],
                "P": m["P"],
                "T_feed": m["T"],
                "flows": m["flows"],
                "R": m["R"],
                "B": m["B"],
                "iterations": r1["iterations"],
                "T": ts,
                "V": [row[3] * 1000.0 for row in r1["profile"]],
                "L": [row[4] * 1000.0 for row in r1["profile"]],
                "x": r1["x"],
                "y": r1["y"],
                "duties": [row[5] for row in r1["profile"]],
            }
            out.append(rec)
            print(m["name"], h, "iterations", r1["iterations"], f"{wall:.2f} s", "T top", ts[0], "bottom", ts[-1])
    shutil.rmtree(work, ignore_errors=True)
    MODELS_OUT.write_bytes((json.dumps({
        "source": "ChemSep LITE 8.50 (gf-col2.exe) at an accuracy of 1e-12, by tools/gen_m7_chemsep.py models; "
                  "each stage's T from its thermodynamics log, x and y to the 10 figures its profile prints",
        "cases": out,
    }, indent=1) + "\n").encode("utf-8"))
    print("wrote", MODELS_OUT, "and", MODELS_COMPONENTS)


# ---------------------------------------------------------------------------
# examples: ChemSep's shipped examples (criterion 4 as amended in step 13).

EXAMPLES_OUT = ROOT / "testdata" / "m7_chemsep_examples.json"
CHEMSEP_R = 8.3144  # ChemSep's τ = A/(R·T) for its J/mol parameters (step 13)
DECHEMA_R = 1.98721  # reflux's bank form, A K / (1.98721*T), A in cal/mol


class NotModelled(Exception):
    pass


def lines_of(s, name):
    return [l for l in s.get(name, []) if l.strip() and not l.strip().startswith("*")]


def line_value(lines, description):
    """The number before `description` (a line `value description`)."""
    for l in lines:
        parts = l.split(None, 1)
        if len(parts) == 2 and parts[1].strip().startswith(description):
            return parts[0], parts[1].strip()
    return None, None


def data_rows(s, name):
    """A [... Data] table's rows: i, j and the numbers, '*' as None."""
    out = []
    for l in s.get(name, []):
        parts = l.split()
        if len(parts) >= 3 and parts[0].isdigit() and parts[1].isdigit():
            nums = []
            for t in parts[2:]:
                if t == "*":
                    nums.append(None)
                    continue
                try:
                    nums.append(float(t))
                except ValueError:
                    break
            out.append((int(parts[0]), int(parts[1]), nums))
    return out


SPEC_KINDS = {
    "Reflux ratio": "reflux",
    "Boilup ratio": "boilup",
    "Bottom product flow rate": "bottoms",
    "Top product flow rate": "top",
    "Distillate flow rate": "top",
    "Mole fraction of a component": "x",
    "Fraction of combined feeds recovered": "recovered",
    "Component recovery": "recovered",
    "Reflux flow rate": "reflux_flow",
}


def end_spec(lines, end, condenser, ncomp):
    """A condenser's or reboiler's spec as reflux's equation over keys c1, c2…"""
    _, desc = line_value(lines, "Type")
    if desc is None:
        raise NotModelled(f"no {end} spec")
    kind = desc[len("Type"):].strip()
    val = float(line_value(lines, "Value")[0])
    comp = None
    for l in lines:
        parts = l.split(None, 1)
        if len(parts) == 2 and parts[1].strip().endswith("comp."):
            comp = int(parts[0])
    k = SPEC_KINDS.get(kind)
    top = "vapour" if condenser in ("partial", "partial_mixed") else "distillate"
    product = top if end == "condenser" else "bottoms"
    if k == "reflux" and end == "condenser":
        return f"reflux_ratio = {val!r}"
    if k == "reflux_flow" and end == "condenser":
        return f"reflux_ratio*{top}.F = {val * 1000.0!r} mol/s"
    if k == "boilup" and end == "reboiler":
        return f"boilup_ratio = {val!r}"
    if k == "bottoms":
        return f"bottoms.F = {val * 1000.0!r} mol/s"
    if k == "top":
        return f"{top}.F = {val * 1000.0!r} mol/s"
    if k == "x" and comp is not None:
        return f"{product}.x[c{comp}] = {val!r}"
    if k == "recovered":
        if comp is not None:
            return f"{product}.n[c{comp}] = {val!r}*feeds.n[c{comp}]"
        return f"{product}.F = {val!r}*feeds.F"
    raise NotModelled(f"the {end}'s spec '{kind}'" + (f" of component {comp}" if comp else ""))


def read_example(text):
    """An example's column as reflux would build it, or NotModelled."""
    s = sep.sections(text)
    op = lines_of(s, "Operation")
    kind = (line_value(op, "Operation kind")[1] or "").replace("Operation kind", "").strip()
    if not kind or kind == "*":
        raise NotModelled("not a column (a flash or a property table)")
    if "NonEquilibrium" in (line_value(op, "Operation ")[1] or ""):
        raise NotModelled("rate-based (a nonequilibrium column)")
    cond_t = line_value(op, "Condenser")[1]
    reb_t = line_value(op, "Reboiler")[1]
    condenser = {"Condenser Total (Liquid product)": "total", "Condenser Partial (Vapour product)": "partial",
                 "Condenser None": "none"}.get(cond_t)
    reboiler = {"Reboiler Partial (Liquid product)": "partial", "Reboiler None": "none"}.get(reb_t)
    if condenser is None:
        raise NotModelled(f"a {cond_t[len('Condenser '):].lower()} condenser")
    if reboiler is None:
        raise NotModelled(f"a {reb_t[len('Reboiler '):].lower()} reboiler")
    stages = int(line_value(op, "Stages")[0])
    if int(line_value(op, "Pumparound stages")[0] or 0) or int(line_value(op, "Interconnections")[0] or 0):
        raise NotModelled("pumparounds or interconnections")
    if int(line_value(lines_of(s, "Reaction data"), "Number of reactions")[0] or 0):
        raise NotModelled("reactions on the stages")
    eff = lines_of(s, "Efficiencies")
    if float(line_value(eff, "Default efficiency")[0]) != 1.0 or int(line_value(eff, "Number")[0] or 0):
        raise NotModelled("stage efficiencies")
    # Heaters, and a column duty spread evenly over its stages, as heaters.
    heat = lines_of(s, "Heaters/Coolers")
    heaters = []
    hs = [l.split(None, 1) for l in heat]
    for q, (v, d) in enumerate(hs):
        if d.strip() == "Stage" and q + 1 < len(hs) and hs[q + 1][1].strip().startswith("Duty"):
            heaters.append({"stage": int(v), "duty": float(hs[q + 1][0])})
    qcol = float(line_value(heat, "Column duty")[0] or 0)
    if qcol:
        if float(line_value(heat, "Qcolumn lost")[0] or 0):
            raise NotModelled("a column duty lost to the surroundings")
        first = int(line_value(heat, "First stage")[0])
        last = int(line_value(heat, "Last stage")[0])
        for st in range(first, last + 1):
            heaters.append({"stage": st, "duty": qcol / (last - first + 1)})
    # Components, by CAS.
    cas = [m.group(1) for m in re.finditer(r"CAS=(\S+)", "\n".join(s.get("Components", [])))]
    nc = len(cas)
    # The model.
    th = lines_of(s, "Thermodynamics")
    kmodel = (line_value(th, "K model")[1] or "").replace("K model", "").strip()
    model = {"cas": cas, "henry": [], "pairs": [], "kij": []}
    act = next((l.split("Activity coefficient", 1)[1].strip() for l in th if "Activity coefficient" in l), None)
    cubic = next((l.split("Cubic EOS", 1)[1].strip() for l in th if "Cubic EOS" in l), None)
    vp = (line_value(th, "Vapour pressure")[1] or "").replace("Vapour pressure", "").strip()
    if kmodel == "EOS":
        model["kind"] = {"Peng-Robinson 76": "PR", "Soave-RK": "SRK"}.get(cubic)
        if model["kind"] is None:
            raise NotModelled(f"the equation of state {cubic}")
        for i, j, nums in data_rows(s, f"{cubic} Data"):
            if nums and nums[0]:
                model["kij"].append([i - 1, j - 1, nums[0]])
    elif kmodel in ("DECHEMA", "Gamma-Phi"):
        model["kind"] = "gamma_phi"
        model["vapour"] = "ideal" if kmodel == "DECHEMA" else {"Soave-RK": "SRK", "Peng-Robinson 76": "PR"}.get(cubic)
        if model["vapour"] is None:
            raise NotModelled(f"a γ–φ vapour by {cubic}")
        liquid = {"UNIFAC": "unifac", "NRTL": "nrtl", "UNIQUAC": "uniquac", "Wilson": "wilson",
                  "Ideal solution": "ideal"}.get(act)
        if liquid is None:
            raise NotModelled(f"the activity model {act}")
        if liquid == "uniquac":
            um = (line_value(th, "UNIQUAC model")[1] or "").replace("UNIQUAC model", "").strip()
            if um and um != "Original":
                raise NotModelled(f"UNIQUAC with {um}")
        if int(line_value(th, "Henry's law")[0] or 0):
            raise NotModelled("Henry's law: ChemSep's own constants, where reflux takes IAPWS's for a gas in water")
        model["liquid"] = liquid
        names = {"nrtl": "NRTL Data", "uniquac": "UNIQUAC Data", "wilson": "Wilson Data"}
        if liquid in names:
            for i, j, nums in data_rows(s, names[liquid]):
                if not nums or nums[0] is None:
                    continue
                # ChemSep's τ, A in J/mol over its R: NRTL's A/(R·T),
                # UNIQUAC's exp(−A/(R·T)); A/R in kelvins.
                a_ij, a_ji = (v / CHEMSEP_R for v in nums[:2])
                if liquid == "nrtl":
                    texts = [f"{a_ij!r} K / T", f"{a_ji!r} K / T", repr(nums[2])]
                elif liquid == "uniquac":
                    texts = [f"exp({-a_ij!r} K / T)", f"exp({-a_ji!r} K / T)"]
                else:
                    raise NotModelled("Wilson's pairs with ChemSep's volumes")
                model["pairs"].append({"a": cas[i - 1], "b": cas[j - 1], "texts": texts})
    else:
        raise NotModelled(f"the K model {kmodel}")
    model["vapour_pressure"] = vp
    model["vapour_cp"] = next((l.split("Vapour component Cp", 1)[1].strip() for l in lines_of(s, "Physical property models")
                               if "Vapour component Cp" in l), "")
    enth = (line_value(lines_of(s, "Enthalpy"), "Enthalpy")[1] or "").replace("Enthalpy", "").strip()
    # Pressures.
    pl = lines_of(s, "Pressures")
    how = (line_value(pl, "Column pressure")[1] or "").replace("Column pressure", "").strip()
    pressure = {"top": float(line_value(pl, "Top pressure")[0])}
    if condenser != "none":
        pressure["condenser"] = float(line_value(pl, "Condenser pressure")[0] or pressure["top"])
    if how == "Bottom & top pressures":
        pressure["bottom"] = float(line_value(pl, "Bottom pressure")[0])
    elif how == "Fixed pressure drop/stage":
        pressure["drop"] = float(line_value(pl, "Pressure Drop")[0])
    elif how != "Constant pressure":
        raise NotModelled(f"pressures by {how}")
    # Feeds.
    feeds = []
    fl = lines_of(s, "Feeds")
    i = 0
    while i < len(fl):
        l = fl[i]
        if "Feed state" in l:
            state = l.split("Feed state", 1)[1].strip()
            f = {"state": state}
            j = i + 1
            flows = []
            while j < len(fl) and "Feed state" not in fl[j]:
                v, d = fl[j].split(None, 1)
                d = d.strip()
                if d.startswith("Stage"):
                    f["stage"] = int(v)
                    f["split"] = d[d.index("{") + 1:d.index("}")] if "{" in d else ""
                elif d == "Temperature":
                    f["T"] = float(v)
                elif d == "Pressure":
                    f["P"] = float(v)
                elif d == "Vapour fraction":
                    f["V"] = float(v)
                elif d.startswith("Component") and d.endswith("flow"):
                    flows.append(float(v) * 1000.0)
                j += 1
            f["flows"] = flows
            if f["split"] not in ("split", "split-below", ""):
                raise NotModelled(f"a feed's '{f['split']}'")
            if state not in ("T & p", "p & V"):
                raise NotModelled(f"a feed given by {state}")
            if state == "p & V" and not 0.0 <= f["V"] <= 1.0:
                raise NotModelled(f"a feed's vapour fraction of {f['V']}")
            feeds.append(f)
            i = j
        else:
            i += 1
    # Side streams.
    draws = []
    ss = lines_of(s, "SideStreams")
    k = 0
    while k < len(ss):
        if len(ss[k].split(None, 1)) == 2 and ss[k].split(None, 1)[1].startswith("Stage"):
            stage = int(ss[k].split()[0])
            phase = ss[k + 1].split(None, 1)[1].replace("Phase", "").strip().lower()
            spec = ss[k + 2].split(None, 1)[1].replace("Specification", "").strip()
            value = float(ss[k + 3].split()[0])
            if spec != "Molar flow":
                raise NotModelled(f"a side stream by {spec}")
            draws.append({"stage": stage, "phase": "liquid" if phase == "liquid" else "vapour", "rate": value * 1000.0})
            k += 4
        else:
            k += 1
    # A liquid side stream from a partial condenser is a mixed condenser's
    # liquid distillate; ChemSep's reflux ratio is then over its vapour
    # product alone, reflux's over both.
    top_liquid = [d for d in draws if d["stage"] == 1 and d["phase"] == "liquid"]
    if condenser == "partial" and top_liquid:
        draws = [d for d in draws if d not in top_liquid]
        condenser = "partial_mixed"
    specs = []
    if condenser != "none":
        specs.append(end_spec(lines_of(s, "Condenser"), "condenser", condenser, nc))
    if reboiler != "none":
        specs.append(end_spec(lines_of(s, "Reboiler"), "reboiler", condenser, nc))
    if condenser == "partial_mixed":
        r = next((x for x in specs if x.startswith("reflux_ratio = ")), None)
        if r is None:
            raise NotModelled("a mixed condenser without a reflux ratio")
        specs[specs.index(r)] = f"reflux_ratio*(distillate.F + vapour.F) = {r.split('= ')[1]}*vapour.F"
        specs.append(f"distillate.F = {top_liquid[0]['rate']!r} mol/s")
    return {"kind": kind, "model": model, "enthalpy": enth, "stages": stages, "condenser": condenser,
            "reboiler": reboiler, "pressure": pressure, "feeds": feeds, "draws": draws, "heaters": heaters,
            "specs": specs}


def replace_line(text, section, starts, new):
    """Replaces the first line in `section` whose description starts with
    `starts` (after its number) by `new`."""
    lines = text.split("\n")
    inside = False
    for i, line in enumerate(lines):
        m = re.match(r"^\[(.+?)\]\s*$", line)
        if m:
            inside = m.group(1).strip() == section
            continue
        parts = line.split(None, 1)
        if inside and len(parts) == 2 and parts[1].startswith(starts):
            lines[i] = new
            return "\n".join(lines)
    raise KeyError(f"[{section}] has no line '{starts}'")


def solved(text, work, tag):
    """ChemSep's answer at 1e-12, each stage's T to 17 digits from its log."""
    text = sep.solve_options(text, tol=1e-12, iterations=200)
    text = sep.localise(text, work)
    first, out1, _ = sep.run(text, work / f"{tag}_1", timeout=120)
    r = sep.results(first)
    if not r["converged"]:
        raise RuntimeError(f"{tag}: not converged: {out1[-400:]}")
    logged = sep.set_value(text, "Solve options", "Log thermodynamics", 1)
    logged = sep.set_value(logged, "Solve options", "Log from iteration", max(r["iterations"], 1))
    _, out2, _ = sep.run(logged, work / f"{tag}_2", timeout=120)
    # A file whose log has no thermodynamics in its report (Seader's 11.4)
    # gives its T to the profile's 0.01 K.
    try:
        ts, printed = full_t_near(out2, r["profile"]), False
    except ValueError:
        ts, printed = [row[1] for row in r["profile"]], True
    return {
        "iterations": r["iterations"],
        "T_printed": printed,
        "T": ts,
        "V": [row[3] * 1000.0 for row in r["profile"]],
        "L": [row[4] * 1000.0 for row in r["profile"]],
        "x": r["x"],
        "y": r["y"],
        "duties": [row[5] for row in r["profile"]],
    }


def full_t_near(log, profile):
    """Each stage's T from the report's log, as full_t, but past every
    logged call at the last stage's exact T before matching the next: in a
    pinch the stages print the same 0.01 K, and full_t gives them all the
    first T that rounds to it (C7-MEK's stages 9 to 15). A T within 0.005 K
    of the printed one where none rounds to it exactly."""
    i = log.find("Run level: Report")
    ts = [float(m.group(1)) for m in re.finditer(r"\* (?:Fugacities|Activities): T=\s*(\S+)", log[i:])]
    out, k = [], 0
    for row in profile:
        start = k
        while k < len(ts) and round(ts[k], 2) != row[1]:
            k += 1
        if k == len(ts):
            k = start
            while k < len(ts) and abs(ts[k] - row[1]) > 0.005 + 1e-9:
                k += 1
        if k == len(ts):
            raise ValueError(f"stage {row[0]}: no logged T near {row[1]}")
        out.append(ts[k])
        t = ts[k]
        while k < len(ts) and ts[k] == t:
            k += 1
    return out


def examples():
    """Each shipped equilibrium column ChemSep solves: its setup as reflux
    builds it, ChemSep's answer on its own settings, and on its K values
    alone (enthalpy None, the vapour pressure's T correlation)."""
    work = Path(tempfile.mkdtemp(prefix="sepex-"))
    out, skipped, all_cas = [], [], set()
    for path in sorted(sep.CHEMSEP.glob("*.sep")):
        text = sep.read(path)
        name = path.stem
        if "[Results]" not in text:
            skipped.append({"file": path.name, "why": "no shipped results"})
            continue
        try:
            case = read_example(text)
        except NotModelled as e:
            skipped.append({"file": path.name, "why": str(e)})
            print(f"{path.name:56s} not modelled: {e}")
            continue
        missing = [c for c in case["model"]["cas"] if not (ROOT / "data" / "components" / f"{c}.toml").exists()]
        if missing:
            skipped.append({"file": path.name, "why": f"compounds reflux hasn't: {', '.join(missing)}"})
            print(f"{path.name:56s} not modelled: compounds {missing}")
            continue
        try:
            own = solved(text, work, f"{name}_own")
            k = text
            k = replace_line(k, "Enthalpy", "Enthalpy ", "1 Enthalpy None") if "[Enthalpy]" in k else k
            if case["model"]["kind"] == "gamma_phi":
                k = replace_line(k, "Thermodynamics", "Vapour pressure", "3 Vapour pressure T correlation")
            kvals = solved(k, work, f"{name}_k")
            # Its own settings with the library's vapour pressure and
            # ideal-gas Cp, the T correlations reflux takes: what's left
            # against reflux is the enthalpy model alone.
            m = text
            if case["model"]["kind"] == "gamma_phi" and case["model"]["vapour_pressure"] != "T correlation":
                m = replace_line(m, "Thermodynamics", "Vapour pressure", "3 Vapour pressure T correlation")
            if case["model"]["vapour_cp"] not in ("", "T correlation"):
                m = replace_line(m, "Physical property models", "Vapour component Cp", "1 Vapour component Cp T correlation")
            matched = solved(m, work, f"{name}_m") if m != text else None
        except RuntimeError as e:
            skipped.append({"file": path.name, "why": f"ChemSep at 1e-12: {str(e)[:200]}"})
            print(f"{path.name:56s} ChemSep at 1e-12: {str(e)[:120]}")
            continue
        all_cas.update(case["model"]["cas"])
        out.append({"file": path.name, **case, "own": own, "k_values": kvals, "own_matched": matched})
        print(f"{path.name:56s} {case['model']['kind']:9s} {case['enthalpy']:16s} own {own['iterations']}, "
              f"K alone {kvals['iterations']} iterations; {case['specs']}")
    pcd.overrides(sorted(all_cas), MODELS_COMPONENTS)
    shutil.rmtree(work, ignore_errors=True)
    EXAMPLES_OUT.write_bytes((json.dumps({
        "source": "ChemSep LITE 8.50's shipped examples (gf-col2.exe) at an accuracy of 1e-12, by "
                  "tools/gen_m7_chemsep.py examples: each on its own settings, on them with the library's "
                  "vapour pressure and ideal-gas Cp (own_matched, where they differ), and on its K values "
                  "alone (enthalpy None, the vapour pressure's T correlation); each stage's T from its "
                  "thermodynamics log, x and y to the 10 figures its profile prints",
        "cases": out,
        "not_modelled": skipped,
    }, indent=1) + "\n").encode("utf-8"))
    print("wrote", EXAMPLES_OUT, f"({len(out)} cases, {len(skipped)} not modelled)")


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        sys.exit(2)
    if args[0] == "sweep":
        sweep(int(args[1]) if len(args) > 1 else None)
    elif args[0] == "models":
        models()
    elif args[0] == "examples":
        examples()
    else:
        sys.exit(f"unknown part {args[0]}")


if __name__ == "__main__":
    main()
