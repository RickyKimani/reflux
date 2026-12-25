"""What the package's tests share: the repository's paths, the header's
declarations, and running code in a Python process of its own, so that a
crash is reported as one rather than taking the whole run with it (D11)."""

import json
import os
import pathlib
import re
import subprocess
import sys
import tomllib

ROOT = pathlib.Path(__file__).resolve().parents[2]
HEADER = (ROOT / "capi" / "reflux.h").read_text(encoding="utf-8")
FLOWSHEETS = ROOT / "testdata" / "flowsheets"


def goldens():
    """The golden flowsheets' files, by their reports in
    testdata/flowsheets/golden/, sorted by name."""
    top = FLOWSHEETS / "golden"
    names = sorted(p.stem for d in (top, top / "reactors", top / "columns") for p in d.glob("*.json"))
    return [FLOWSHEETS / f"{n}.toml" for n in names]


def built(path, file=None):
    """The flowsheet a file holds, built in Python: each of its tables by the
    builder's method for it, each key a keyword or the dict's; named file in
    its reports, as the command line names the file it's given."""
    import reflux  # here, so that what imports support alone doesn't load the library
    d = tomllib.loads(path.read_text(encoding="utf-8"))
    fs = reflux.Flowsheet(dir=path.parent, file=file)
    for kind, table in d.items():
        if kind == "format":
            continue
        if kind in ("components", "transport", "solver", "definitions"):
            fs.table(kind, None, table)
        elif kind == "model":
            fs.model(table)
        elif kind == "unit":
            for name, t in table.items():
                t = dict(t)
                fs.add(t.pop("type"), name, t)
        else:
            method = getattr(fs, kind)
            for name, t in table.items():
                method(name, t)
    return fs


def header_functions():
    """The functions capi/reflux.h declares."""
    return re.findall(r"^\w[\w \*]*?\b(reflux_\w+)\(", HEADER, re.M)


def header_declarations():
    """Each function capi/reflux.h declares: its result's C type and its
    parameters' types, spaces removed ("int64_t", "double*", "char**")."""
    out = {}
    for result, name, params in re.findall(r"^(\w[\w \*]*?)\s*\b(reflux_\w+)\(([^)]*)\);", HEADER,
                                           re.M):
        types = []
        for p in params.split(","):
            p = " ".join(p.split())
            if p and p != "void":
                types.append(re.match(r"^(.*?)\w+$", p)[1].replace(" ", ""))
        out[name] = (result.replace(" ", ""), types)
    return out


def header_defines():
    """The header's #define REFLUX_* values, without the prefix."""
    return {name: int(value) for name, value in
            re.findall(r"^#define REFLUX_(\w+) \(?(-?\d+)\)?", HEADER, re.M)}


def v_mod_version():
    """v.mod's version."""
    return re.search(r"version:\s*'([^']+)'", (ROOT / "v.mod").read_text())[1]


def isolated(code, timeout=300, env=None):
    """Run code in a Python process of its own, with this package importable
    and env's variables set, and return what it printed. A crash fails the
    test with its exit status."""
    env = {**os.environ, **(env or {}), "PYTHONPATH": str(ROOT / "python")}
    r = subprocess.run([sys.executable, "-c", code], env=env, capture_output=True, text=True,
                       timeout=timeout)
    assert r.returncode == 0, f"exit {r.returncode}\n{r.stdout}\n{r.stderr}"
    return r.stdout


# M3's flash references (testdata/m3_thermo.json), from thermo 0.6.1, and the
# CAS numbers of their eleven compounds.
M3 = json.loads((ROOT / "testdata" / "m3_thermo.json").read_text(encoding="utf-8"))
M3_CAS = {"methane": "74-82-8", "ethane": "74-84-0", "propane": "74-98-6",
          "n-butane": "106-97-8", "n-pentane": "109-66-0", "n-hexane": "110-54-3",
          "n-heptane": "142-82-5", "n-decane": "124-18-5", "carbon dioxide": "124-38-9",
          "nitrogen": "7727-37-9", "isobutane": "75-28-5"}


def m3_compounds(directory):
    """Write M3's eleven compounds into directory as the caller's own: each
    the database's file with M3's Tc, Pc, ω and molar mass. Their ideal-gas Cp
    stays ChemSep's, so only what the model alone decides compares with the
    fixture: splits, volumes, boundaries."""
    for c in M3["components"]:
        cas = M3_CAS[c["name"]]
        text = (ROOT / "data" / "components" / f"{cas}.toml").read_text(encoding="utf-8")
        for key in ("tc", "pc", "omega", "mw"):
            text, n = re.subn(rf"^{key} = .*$", f"{key} = {c[key]!r}", text, flags=re.M)
            assert n == 1, (cas, key)
        (directory / f"{cas}.toml").write_text(text, encoding="utf-8")
    return directory


def m3_fluid(db, case):
    """A fixture case's fluid from M3's database: its equation, compounds and
    kij, every pair set by hand."""
    names = [M3["components"][i]["name"] for i in case["components"]]
    nc = len(names)
    k = case["kij"]
    overrides = {(names[i], names[j]): k[i * nc + j] for i in range(nc) for j in range(i + 1, nc)}
    return db.fluid(case.get("eos", "pr"), [M3_CAS[n] for n in names], kij=False,
                    overrides=overrides)
