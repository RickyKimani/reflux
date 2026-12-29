# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5", "feos==0.11.0", "teqp==0.23.1", "numpy==2.2.6"]
# ///
"""Write testdata/m16_bench.json: PC-SAFT's and CPA's speed after M16's steps 5
and 6 (criterion 2), v0.13.0's, this version's and FeOS's by turns, and DWSIM's
PC-SAFT flash. tools/benchmarks.vsh adds it to docs/benchmarks.md.

Run from the repository root, on Windows with DWSIM 9 installed:

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m16_bench.py OLD_EXE NEW_EXE

OLD_EXE and NEW_EXE are tools/bench_m12.v built with `v -prod -cc gcc -nocache`,
the first in v0.13.0's own source. The cases, FeOS's fluids and DWSIM's package
are tools/gen_m12_bench.py's: a natural gas by PC-SAFT (three two-phase PT
flashes, its envelope, F and its first derivatives) and water-methanol by CPA
(three PT flashes).

Five turns, each the old program, FeOS, then the new one, and in the next turn the
other way round, so that a machine that speeds up or slows down favours neither;
then DWSIM's flashes, five rounds. About four minutes. Timings vary from run to
run, so this can't reproduce its output byte for byte.
"""
import datetime
import importlib.metadata
import json
import os
import pathlib
import platform
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "testdata" / "m16_bench.json"
sys.path.insert(0, str(ROOT / "tools"))
import gen_m12_bench as m12  # noqa: E402  loads DWSIM

TURNS, ROUNDS, DWSIM_ROUNDS = 5, 9, 5
KINDS = [("PC-SAFT", "pt"), ("PC-SAFT", "envelope"), ("PC-SAFT", "residual"), ("CPA", "pt")]


def reflux(exe):
    out = subprocess.run([exe, str(ROUNDS)], cwd=ROOT, capture_output=True, text=True, check=True)
    data = json.loads(out.stdout)
    return data, [c for c in data["cases"] if (c["model"], c["kind"]) in KINDS]


def dwsim():
    gd = m12.gd
    _, pp = gd.package(gd.SAFT, gd.GAS, gd.GAS_Z)
    z = gd.vec(gd.GAS_Z)
    pt = [lambda t=t, p=p: pp.CalculateEquilibrium(m12.FlashCalculationType.PressureTemperature, p, t, z, None, 0.0)
          .GetVaporPhaseMoleFraction() for t, p in m12.STATES]
    return [m12.timed("PC-SAFT", "pt", pt, DWSIM_ROUNDS)]


def main():
    start = time.perf_counter()
    old, new = [str(pathlib.Path(a).resolve()) for a in sys.argv[1:3]]
    m12.OTHER_ROUNDS = ROUNDS
    first, _ = reflux(new)
    saft = [p for p in first["parameters"] if p["model"] == "PC-SAFT"]
    turns = []
    for k in range(TURNS):
        steps = [("before", lambda: reflux(old)[1]), ("feos", lambda: m12.feos_cases(saft)), ("now", lambda: reflux(new)[1])]
        turn = {name: run() for name, run in (steps if k % 2 == 0 else reversed(steps))}
        turns.append({name: turn[name] for name in ("before", "now", "feos")})
        print(f"turn {k + 1}", flush=True)
    build = json.loads(subprocess.run([new, "--build"], capture_output=True, text=True, check=True).stdout)
    data = {
        "source": {
            "generated": datetime.date.today().isoformat(),
            "generator": "tools/gen_m16_bench.py",
            "python": platform.python_version(),
            "dwsim": m12.gd.VERSION,
            "feos": importlib.metadata.version("feos"),
            "teqp": importlib.metadata.version("teqp"),
            "pythonnet": importlib.metadata.version("pythonnet"),
        },
        "machine": {"cpu": m12.cpu_name(), "logical_cpus": os.cpu_count(), "os": platform.platform()},
        "reflux_build": build,
        "before": "v0.13.0",
        "note": ("PC-SAFT's and CPA's speed (M16's criterion 2): tools/bench_m12.v's cases by v0.13.0, by this version "
                 "and by FeOS, in turns; each round's microseconds per call and each call's answers, as in "
                 "m12_bench.json; and DWSIM's PC-SAFT flash."),
        "turns": turns,
        "dwsim": dwsim(),
        "seconds": round(time.perf_counter() - start, 1),
    }
    OUT.write_text(json.dumps(data, indent=1) + "\n", encoding="utf-8", newline="\n")
    print(f"wrote {OUT.relative_to(ROOT)}", flush=True)
    os._exit(0)


if __name__ == "__main__":
    main()
