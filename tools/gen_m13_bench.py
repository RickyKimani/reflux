# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5", "chemicals==1.5.2", "mpmath==1.3.0", "thermo==0.6.1", "scipy==1.14.1"]
# ///
"""Write testdata/m13_bench.json: M13's speed (step 18, criterion 14), against v0.12.0 and
against DWSIM 9 by its own forms. tools/benchmarks.vsh adds it to docs/benchmarks.md.

Run from the repository root, on Windows with DWSIM 9 installed and V on the PATH:

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m13_bench.py [--exe DIR]

About an hour, half of it building three programs with gcc -prod; --exe names a folder
that has them already (now.exe, before.exe, new.exe).

- Every flowsheet of testdata/flowsheets and examples that v0.12.0 solves, by its own
  method then and now, and those that iterate by Newton's method too. v0.12.0's program is
  tools/bench_m13.v built on its own sources, from its tag.
- A study of the ammonia loop with four derivatives a point, which v0.12.0 takes from five
  solves an input and M13 from the solution as it stands.
- Three optimisations: series reactions, the two-stage compression's least work on DWSIM's
  constants, and three inputs of the reference flowsheet with its recycle.
- DWSIM's own: an Adjust's secant for the reference flowsheet's spec and its optimiser's
  bounded Brent for the compression, as tools/gen_m8_bench.py runs them; and its vessel of
  gas through three minutes, by its integrator's own steps (tools/gen_m13_dwsim.py), in 5 s
  and 2.5 s.
- A plant's readings reconciled, which DWSIM has nothing for.

Each time is a round's median of its own runs after an untimed one, a quick solve's run
often enough to take LEAST ms, and the rounds take turns, each the other way round from
the last, since a laptop's clock moves by a factor of three. Timings vary from run to run,
so this can't reproduce its output byte for byte.
"""

import datetime
import importlib.util
import json
import os
import pathlib
import platform
import re
import statistics
import subprocess
import sys
import tarfile
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "testdata" / "m13_bench.json"
ARGS = sys.argv[1:]
BEFORE = "v0.12.0"
ROUNDS, MORE = 4, 16  # MORE for a flowsheet the first rounds have over 4% apart
REPEATS, LEAST = 7, 300.0
STEPS = [(5.0, 36), (2.5, 72)]


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    m = importlib.util.module_from_spec(spec)
    sys.modules[name] = m
    spec.loader.exec_module(m)
    return m


def separator(step, count, out):
    """DWSIM's vessel, in this process: a run leaves windows behind."""
    gd = module("gen_m13_dwsim", "tools/gen_m13_dwsim.py")
    clock = []
    r = gd.run("gas", step, count, clock)
    last = r["rows"][-1]["held"]
    pathlib.Path(out).write_text(json.dumps({"step": step, "steps": count, "s": clock[0], "T": last["T"],
                                             "P": last["P"]}))
    sys.stdout.flush()
    os._exit(0)


def build(tmp):
    env = dict(os.environ, V_C_ERROR_BUG_REPORT_DISABLED="1")
    if ARGS[:1] == ["--exe"]:
        d = pathlib.Path(ARGS[1])
        exes = {n: d / f"{n}.exe" for n in ("now", "before", "new")}
    else:
        old = pathlib.Path(tmp) / "before"
        old.mkdir()
        with subprocess.Popen(["git", "archive", BEFORE], cwd=ROOT, stdout=subprocess.PIPE) as p:
            with tarfile.open(fileobj=p.stdout, mode="r|") as t:
                t.extractall(old, filter="data")
        (old / "tools/bench_m13.v").write_bytes((ROOT / "tools/bench_m13.v").read_bytes())
        exes = {}
        for name, tree, source in [("now", ROOT, "bench_m13"), ("before", old, "bench_m13"),
                                   ("new", ROOT, "bench_m13_new")]:
            exes[name] = pathlib.Path(tmp) / f"{name}.exe"
            subprocess.run(["v", "-prod", "-cc", "gcc", "-nocache", "-o", str(exes[name]), f"tools/{source}.v"],
                           cwd=tree, check=True, env=env)
    info = json.loads(subprocess.run([str(exes["now"]), "--build"], capture_output=True, text=True,
                                     check=True).stdout)
    return exes, info


def bench(exe, *args):
    r = subprocess.run([str(exe), *map(str, args)], cwd=ROOT, capture_output=True, text=True, encoding="utf-8",
                       env=dict(os.environ, REFLUX_DATA=str(ROOT / "data")))
    if not r.stdout.strip():
        raise RuntimeError(f"{args}: exit {r.returncode}: {r.stderr[-400:]}")
    out = json.loads(r.stdout)
    out["ms"] = statistics.median(out["ms"]) if out["ms"] else None
    return out


def newton(text):
    """A file's text with Newton's method asked for."""
    text = re.sub(r"(?m)^format = \d+", "format = 10", text, count=1)
    if "[solver]" not in text:
        return text + '\n[solver]\nmethod = "newton"\n'
    if re.search(r'(?m)^method = "', text):
        return re.sub(r'(?m)^method = ".*"', 'method = "newton"', text, count=1)
    return text.replace("[solver]\n", '[solver]\nmethod = "newton"\n', 1)


def written(tmp, name, source, extra="", change=lambda t: t):
    """source's text with extra tables, as a file of its own that finds its data."""
    text = (ROOT / source).read_text(encoding="utf-8").replace("\r\n", "\n")
    here = (ROOT / source).parent
    text = re.sub(r'(?m)^data = \["(.*)"\]', lambda m: f'data = ["{(here / m[1]).resolve().as_posix()}"]', text)
    path = pathlib.Path(tmp) / f"{name}.toml"
    path.write_text(change(text) + extra, encoding="utf-8", newline="\n")
    return path


def turns(runs, rounds):
    """Each of runs, a name to a call, once a round: its medians in order, and its last answer."""
    ms, last = {k: [] for k in runs}, {}
    for i in range(rounds):
        for k, f in list(runs.items())[:: -1 if i % 2 else 1]:
            last[k] = f()
            ms[k].append(last[k]["ms"])
    return ms, last


def solves(exes, tmp):
    rows = []
    files = sorted((ROOT / "testdata/flowsheets").glob("*.toml")) + sorted((ROOT / "examples").glob("*.toml"))
    for f in files:
        name = f.relative_to(ROOT).as_posix()
        first = bench(exes["before"], "solve", name, REPEATS)
        if first["error"]:
            continue  # one to refuse, a study's alone, or a fit's
        times = max(REPEATS, round(LEAST / first["ms"]))
        runs = {k: (lambda e=exes[k]: bench(e, "solve", name, times)) for k in ("before", "now")}
        if first["passes"] > 0:
            by = written(tmp, "newton_" + f.stem, name, change=newton)
            runs["newton"] = lambda: bench(exes["now"], "solve", by, times)
        ms, last = turns(runs, ROUNDS)
        ratio = lambda: statistics.median(b / a for a, b in zip(ms["before"], ms["now"]))  # noqa: E731
        if abs(ratio() - 1) > 0.04:
            more, last = turns(runs, MORE)
            for k in ms:
                ms[k] += more[k]
        for k, r in last.items():
            assert not r["error"], f"{name} {k}: {r['error']}"
            off = max(abs(a - b) / max(abs(a), 1e-9 * max(map(abs, last["before"]["values"])))
                      for a, b in zip(last["before"]["values"], r["values"]))
            assert off <= 1e-6, f"{name}: {k} is {off:.1e} from {BEFORE}'s"
        rows.append({"file": name, "ratio": ratio(),
                     **{k: {"ms": ms[k], "passes": last[k]["passes"]} for k in runs}})
        print(f"  {name}: {statistics.median(ms['before']):.2f} ms then, {statistics.median(ms['now']):.2f} now, "
              f"x{ratio():.3f}" + (f", {statistics.median(ms['newton']):.2f} by Newton in {last['newton']['passes']} "
                                   f"passes against {last['now']['passes']}" if "newton" in runs else ""), flush=True)
    return rows


STUDY = '''
[study.settler]
vary = [{ key = "unit.drum1.T", from = "-20 degC", to = "20 degC", points = 21 }]
report = { ammonia = "product.n[ammonia]", purge = "purge.F" }
sensitivities = { outputs = ["ammonia", "purge"], inputs = ["unit.drum1.T", "feed.fresh.flow"] }
'''
THREE = '''
[optimize.three]
vary = [{ key = "unit.cooler.outlet_T", between = ["200 K", "280 K"] }, { key = "unit.valve.outlet_P", between = ["2 bar", "25 bar"] }, { key = "unit.pump.outlet_P", between = ["30.5 bar", "60 bar"] }]
maximize = "gas.n[methane] - 3*gas.n['n-butane'] - 2*gas.n[propane] + 1e-5 [mol/J]*cooler.duty + 0.5*'flash gas'.n[methane] - 'flash gas'.n[propane]"
'''
SPEC = '''
[spec.vapour]
vary = "unit.cooler.outlet_T"
between = ["200 K", "260 K"]
until = "gas.F = 60 mol/s"
'''


def many(exes, tmp):
    """The study, the optimisations and the spec: then, now, and by Newton."""
    ref = lambda t: t.replace("format = 1\n", "format = 9\n", 1)  # noqa: E731
    cases = {
        "study": ("study", "settler", "examples/ammonia-loop.toml", STUDY, lambda t: t),
        "series": ("optimize", "best", "testdata/flowsheets/series.toml", "", lambda t: t),
        "compression": ("optimize", "least_work", "testdata/flowsheets/compression_dwsim.toml", "", lambda t: t),
        "three": ("optimize", "three", "testdata/flowsheets/reference.toml", THREE, ref),
        "spec": ("solve", "", "testdata/flowsheets/reference_dwsim.toml", SPEC, ref),
    }
    out = {}
    for case, (mode, name, source, extra, change) in cases.items():
        own = written(tmp, case, source, extra, change)
        by = written(tmp, case + "_newton", source, extra, lambda t, c=change: newton(c(t)))
        named = [name] if name else []
        runs = {"before": lambda: bench(exes["before"], mode, own, *named, 3),
                "now": lambda: bench(exes["now"], mode, own, *named, 3)}
        if case not in ("series", "compression"):  # they've no recycle for a method to close
            runs["newton"] = lambda: bench(exes["now"], mode, by, *named, 3)
        ms, last = turns(runs, 5)
        for k, r in last.items():
            assert not r["error"], f"{case} {k}: {r['error']}"
        out[case] = {k: {"ms": ms[k], "passes": last[k]["passes"], "solves": last[k]["solves"],
                         "values": last[k]["values"][:6]} for k in runs}
        print(f"  {case}: " + ", ".join(f"{k} {statistics.median(v):.1f} ms" for k, v in ms.items()), flush=True)
    return out


def vessel(exe):
    """The vessel of gas through three minutes, and the liquid one, by reflux."""
    out = {}
    for label, args in {
        "default": ("dynamic", "testdata/m13_dynamic/dwsim.toml", "closed_a_quarter", "1e-6", 5),
        "tight": ("dynamic", "testdata/m13_dynamic/dwsim.toml", "closed_a_quarter", "1e-9", 5),
        "separator": ("dynamic", "testdata/m13_dynamic/separator.toml", "step", "1e-6", 5),
        "reconcile": ("reconcile", "testdata/m13_reconcile/plant.toml", "tuesday", 5),
    }.items():
        r = bench(exe, *args)
        assert not r["error"], f"{label}: {r['error']}"
        out[label] = {"ms": r["ms"], "steps": r["steps"], "solves": r["solves"], "values": r["values"],
                      "times": len(r["times"]), "T": r["t"][-1:], "P": r["p"][-1:]}
        print(f"  reflux, {label}: {r['ms']:.1f} ms", flush=True)
    return out


def main():
    t_start = time.perf_counter()
    tmp = tempfile.mkdtemp()
    exes, info = build(tmp)
    print("every flowsheet, then and now", flush=True)
    rows = solves(exes, tmp)
    print("a study, three optimisations and a spec", flush=True)
    others = many(exes, tmp)
    before = vessel(exes["new"])
    print("DWSIM's vessel", flush=True)
    runs = []
    for step, count in STEPS:
        path = pathlib.Path(tmp) / "run.json"
        subprocess.run([sys.executable, str(pathlib.Path(__file__).resolve()), "--separator", str(step), str(count),
                        str(path)], check=True, cwd=ROOT)
        runs.append(json.loads(path.read_text()))
        print(f"  {count} steps of {step} s: {runs[-1]['s']:.0f} s", flush=True)
    after = vessel(exes["new"])
    print("DWSIM's Adjust and its optimiser", flush=True)
    m8 = module("gen_m8_bench", "tools/gen_m8_bench.py")
    dw = m8.study.Dwsim()
    spec = m8.dwsim_spec(dw)
    opt = m8.dwsim_optimize(dw)
    print(f"  {spec['s']:.1f} s, {opt['s']:.1f} s", flush=True)
    data = {
        "source": {
            "generated": datetime.date.today().isoformat(),
            "generator": "tools/gen_m13_bench.py",
            "python": platform.python_version(),
            "dwsim": str(dw.a3.GetVersion()),
            "pythonnet": __import__("importlib.metadata").metadata.version("pythonnet"),
        },
        "machine": {"cpu": m8.gb.cpu_name(), "logical_cpus": os.cpu_count(), "os": platform.platform()},
        "reflux_build": info,
        "note": f"M13's speed: every flowsheet that solves, by {BEFORE} and by this version in turns, each time a "
                "round's median in ms, and by Newton's method where it iterates; a study with derivatives, three "
                "optimisations and a spec the same way; DWSIM 9's vessel by its integrator's own steps, its Adjust "
                "and its optimiser, in seconds, with reflux's runs of the vessel before and after.",
        "before": BEFORE,
        "solves": rows,
        **others,
        "reflux_before": before,
        "reflux_after": after,
        "dwsim": {"vessel": runs, "spec": spec, "optimize": opt},
        "seconds": round(time.perf_counter() - t_start, 1),
    }
    OUT.write_text(json.dumps(data, indent=1) + "\n", encoding="utf-8", newline="\n")
    print(f"wrote {OUT.relative_to(ROOT)}")
    sys.stdout.flush()
    os._exit(0)


if __name__ == "__main__":
    if ARGS[:1] == ["--separator"]:
        separator(float(ARGS[1]), int(ARGS[2]), ARGS[3])
    main()
