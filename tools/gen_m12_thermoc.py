# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Write M12's ThermoC references (step 16, criterion 7 as amended in step
9): testdata/m12_thermoc.json.

ThermoC (U. K. Deiters), as shipped inside DWSIM 9.0.5
(%LOCALAPPDATA%/DWSIM/ThermoCS), states no licence, so it's run, and
nothing of it is copied: its crit2 traces a binary's critical curve, and
this script writes the parameter files it reads, its own, on reflux's data
(the component files' Tc, Pc, omega and M; PR's k_ij, the first listed in
data/vendor/chemsep/pr.ipd for the pair, as components takes it; PC-SAFT's
m, sigma and epsilon/k from data/parameters/pcsaft.toml, k_ij 0 as reflux
has none for these pairs), into a scratch folder that crit2 runs in, since
it opens ./ThermoCS/parameters/EOS/NAME;ID from its working directory, and
its equations' libraries as ./ThermoCS/libthEOS.dll: the scratch folder's
ThermoCS holds hard links to ThermoC's DLLs and junctions to its data
folders (nothing copied), and this script's parameters alone. Its
file formats, read from its own files:

- PR, a compound: pc MPa, Tc K, vc cm3/mol (PR's own, 0.3074 R Tc/pc),
  par[0] M g/mol, par[1] a/(8 R b) K, par[2] b cm3/mol, par[3] omega, on the
  exact Omega_a and Omega_b; a pair (mixing theory 1FS): par[1]
  a_12/(8 R b_12) with a_12 = (1 - k_ij) sqrt(a_1 a_2), par[2] b_12 =
  (b_1 + b_2)/2. 1FS is reflux's PR mixture, each a_i(T) mixed by vdW1
  (checkN's P at 200 cm3/mol, 250 K, x = 0.5 is reflux's to its seven
  printed digits, 1.690483 MPa, and kij = 0's would be 1.633446). ThermoC's
  1F is another model: a one-fluid corresponding-states theory, a_c and b
  mixed by vdW1, omega linearly, alpha taken at the mixture's pseudo-
  critical T (2.262650 MPa there, matched by hand to its digits);
- PC-SAFT, a compound: pc, Tc, vc (a start only: here PC-SAFT's critical
  point from ThermoC's own file for the compound, read at run time and not
  recorded), par[0] M, par[1] epsilon/k K, par[2] pi/6 N_A sigma^3 cm3/mol,
  par[3] m; a pair (1FGS): par[1] (1 - k_ij) sqrt(eps_1 eps_2), par[2]
  pi/6 N_A ((sigma_1 + sigma_2)/2)^3.

crit2 prints x_1, V cm3/mol, T K and p MPa to four decimals, so a point is
judged against what its rounding allows, not to 1e-8. A run still going
after two minutes is stopped, and recorded as unfinished with what it
printed (its output comes in blocks, so perhaps nothing).

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_thermoc.py

On Windows with DWSIM 9 installed; a few seconds. It reproduces its output
byte for byte.
"""
import datetime
import json
import math
import os
import pathlib
import re
import subprocess
import tempfile
import tomllib
import _winapi

ROOT = pathlib.Path(__file__).resolve().parent.parent
THERMOC = pathlib.Path(os.environ["LOCALAPPDATA"]) / "DWSIM" / "ThermoCS"
R = 8.31446261815324
N_A = 6.02214076e23
OMEGA_A = 0.457235528921382
OMEGA_B = 0.0777960739038885
ZC = 0.307401308698737

# ThermoC's names, reflux's CAS numbers
COMPOUNDS = {"methane": "74-82-8", "propane": "74-98-6", "decane": "124-18-5", "carbon_dioxide": "124-38-9"}
PAIRS = [("methane", "propane"), ("methane", "decane"), ("carbon_dioxide", "decane")]
TIMEOUT = 120  # s: each curve takes a few seconds, but some runs never end
ID = 1  # the set id this script's files carry: crit2 overflows its stack on 9


def constants(cas):
    d = tomllib.loads((ROOT / "data" / "components" / f"{cas}.toml").read_text(encoding="utf-8"))["constants"]
    return {"tc": d["tc"], "pc": d["pc"], "omega": d["omega"], "mw": d["mw"]}


def pcsaft_record(cas):
    d = tomllib.loads((ROOT / "data" / "parameters" / "pcsaft.toml").read_text(encoding="utf-8"))
    r = next(c for c in d["compounds"] if c["cas"] == cas)
    return {"m": r["m"], "sigma": r["sigma"], "epsilon_k": r["epsilon_k"], "mw": r["molarweight"] / 1000.0}


def pr_kij(a, b):
    """The first entry pr.ipd lists for the pair, either way round, or 0."""
    for line in (ROOT / "data" / "vendor" / "chemsep" / "pr.ipd").read_text(encoding="latin-1").splitlines():
        f = line.split()
        if len(f) >= 3 and {f[0], f[1]} == {a, b} and f[0] != f[1]:
            return float(f[2])
    return 0.0


def num(x):
    return f"{x:.16e}"


def write(path, fields):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes("".join(f"{k}:\t{v}\n" for k, v in fields).encode("ascii"))


def thermoc_start(name):
    """PC-SAFT's critical point as ThermoC's own file for the compound has
    it: crit2's start, read here, never recorded."""
    text = (THERMOC / "parameters" / "PCSAFT" / f"{name};3").read_text(encoding="latin-1")
    return {k: float(re.search(rf"^{k}:\s*(\S+)", text, re.M).group(1)) for k in ("pc", "Tc", "vc")}


def pr_files(base, names):
    out = {}
    for n in names:
        c = constants(COMPOUNDS[n])
        b = OMEGA_B * R * c["tc"] / c["pc"] * 1e6
        tstar = OMEGA_A / (8 * OMEGA_B) * c["tc"]
        out[n] = (b, tstar)
        write(base / "PR" / f"{n};{ID}", [("name", n), ("id", ID), ("text", "reflux"), ("pc", num(c["pc"] / 1e6)),
                                          ("Tc", num(c["tc"])), ("vc", num(ZC * R * c["tc"] / c["pc"] * 1e6)),
                                          ("par[0]", num(c["mw"] * 1e3)), ("par[1]", num(tstar)), ("par[2]", num(b)),
                                          ("par[3]", num(c["omega"]))])
    return out


def pr_pair(base, a, b, pure, k):
    (b1, t1), (b2, t2) = pure[a], pure[b]
    b12 = (b1 + b2) / 2
    a12 = (1 - k) * math.sqrt(b1 * t1 * b2 * t2)  # a/(8R)
    write(base / "PR" / "1FS" / f"{a}+{b};{ID}", [("name1", a), ("id1", ID), ("name2", b), ("id2", ID), ("id", ID),
                                                ("text", "reflux"), ("par[1]", num(a12 / b12)), ("par[2]", num(b12))])


def saft_files(base, names):
    out = {}
    for n in names:
        r = pcsaft_record(COMPOUNDS[n])
        s = thermoc_start(n)
        out[n] = r
        write(base / "PCSAFT" / f"{n};{ID}", [("name", n), ("id", ID), ("text", "reflux"), ("pc", num(s["pc"])),
                                              ("Tc", num(s["Tc"])), ("vc", num(s["vc"])), ("par[0]", num(r["mw"] * 1e3)),
                                              ("par[1]", num(r["epsilon_k"])),
                                              ("par[2]", num(math.pi / 6 * N_A * (r["sigma"] * 1e-8) ** 3)),
                                              ("par[3]", num(r["m"]))])
    return out


def saft_pair(base, a, b, pure):
    ra, rb = pure[a], pure[b]
    eps = math.sqrt(ra["epsilon_k"] * rb["epsilon_k"])
    sigma = (ra["sigma"] + rb["sigma"]) / 2
    write(base / "PCSAFT" / "1FGS" / f"{a}+{b};{ID}",
          [("name1", a), ("id1", ID), ("name2", b), ("id2", ID), ("id", ID), ("text", "reflux"), ("par[1]", num(eps)),
           ("par[2]", num(math.pi / 6 * N_A * (sigma * 1e-8) ** 3))])


def crit2(work, eos, mth, a, b):
    """crit2's critical curves: each a list of [x1, V cm3/mol, T K, p MPa].
    It asks the number of components, their names and the pair's set id (a
    compound's only when it has more than one), then a filter level and a
    preferred x1c, which it takes at end of input as 0 (stable points only)
    and its own start; an answer it can't use there it asks again for ever."""
    try:
        run = subprocess.run([str(THERMOC / "crit2.exe"), eos, mth], cwd=work, input=f"2\n{a}\n{b}\n{ID}\n",
                             capture_output=True, text=True, timeout=TIMEOUT)
        out, finished = run.stdout, True
        if "failed" in out or "error" in out.lower():
            raise RuntimeError(out + run.stderr)
    except subprocess.TimeoutExpired as e:  # killed: what it printed before
        out, finished = (e.stdout or b"").decode("latin-1") if isinstance(e.stdout, bytes) else (e.stdout or ""), False
    curves = []
    for line in out.splitlines():
        if line.startswith("critical curve #"):
            curves.append([])
        elif curves:
            f = line.split()
            if len(f) == 6:
                try:
                    curves[-1].append([float(v) for v in f[:4]])
                except ValueError:
                    pass
    return curves, finished


def main():
    out = {"source": {"generator": "tools/gen_m12_thermoc.py", "program": "ThermoC crit2, as shipped in DWSIM 9.0.5",
                      "generated": datetime.date.today().isoformat()},
           "note": ("Each system's curves as crit2 printed them, [x1, V cm3/mol, T K, p MPa] to four decimals, on the "
                    "constants recorded beside them (reflux's own); PR's k_ij as pr.ipd's first entry."),
           "systems": []}
    with tempfile.TemporaryDirectory() as tmp:
        work = pathlib.Path(tmp)
        base = work / "ThermoCS" / "parameters"
        base.mkdir(parents=True)
        for f in THERMOC.glob("*.dll"):
            os.link(f, work / "ThermoCS" / f.name)
        for d in ("data", "gradient", "ideal", "reaction", "solid", "viscosity"):
            _winapi.CreateJunction(str(THERMOC / d), str(work / "ThermoCS" / d))
        names = sorted({n for p in PAIRS for n in p})
        pr = pr_files(base, names)
        saft = saft_files(base, names)
        for a, b in PAIRS:
            ca, cb = COMPOUNDS[a], COMPOUNDS[b]
            k = pr_kij(ca, cb)
            pr_pair(base, a, b, pr, k)
            saft_pair(base, a, b, saft)
            curves, finished = crit2(work, "PR", "1FS", a, b)
            out["systems"].append({"model": "PR", "mixing": "1FS", "system": [a, b], "cas": [ca, cb], "kij": k,
                                   "constants": [constants(ca), constants(cb)], "finished": finished,
                                   "curves": curves})
            curves, finished = crit2(work, "PCSAFT", "1FGS", a, b)
            out["systems"].append({"model": "PC-SAFT", "mixing": "1FGS", "system": [a, b], "cas": [ca, cb], "kij": 0.0,
                                   "constants": [constants(ca), constants(cb)],
                                   "parameters": [saft[a], saft[b]], "finished": finished, "curves": curves})
    (ROOT / "testdata" / "m12_thermoc.json").write_text(json.dumps(out, indent=1) + "\n", encoding="utf-8",
                                                        newline="\n")
    for s in out["systems"]:
        print(s["model"], s["system"], [len(c) for c in s["curves"]], "points", "" if s["finished"] else "(unfinished)")


if __name__ == "__main__":
    main()
