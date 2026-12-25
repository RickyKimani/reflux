# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy==2.5.4"]
# ///
"""Write testdata/m10b_bench.json: M10b's speed (step 12, exit criterion 12,
and criterion 5's loop). tools/benchmarks.vsh adds it to docs/benchmarks.md.

Run from the repository root, with V and gcc on the PATH:

    uv run --python <3.11 or later> tools/gen_m10b_bench.py

It builds the library (tools/python.vsh build), tools/bench_m10b.v and the
command line alike, gcc -prod -ffp-contract=off, then times, round after
round, each in turn so that the laptop's power state moves all alike:

- a cold solve of M4's reference flowsheet with its report: in V, from
  Python (Flowsheet.solve(warm=False), parsed into a Solution), and by the
  command line (`reflux solve --json`, a process each);
- a 50-point study of its cooler's outlet T on one worker: in V
  (study.run), from Python (run_study), and as a Python loop of set() and a
  warm solve() at each point, criterion 5's, with each solve's report and
  without it (solve(report=False));
- the same for the reformer's PFR (reformer.toml), whose report carries its
  profile: a 20-point sweep of its feed's T from Python, and the loop with
  and without reports;
- a cold solve from Python with the cooler as the built-in heater, and as a
  reflux.Unit doing its work, counting its calls and the time inside them.

About five minutes. Timings vary from run to run, so this can't reproduce
its output byte for byte.
"""
import datetime
import json
import os
import pathlib
import platform
import statistics
import subprocess
import sys
import tempfile
import time

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "testdata" / "m10b_bench.json"
ROUNDS = 8
SOLVES = 25  # a round's cold solves, each way
COMMANDS = 5  # a round's runs of the command line
STUDIES = 2  # a round's runs of the study, each way
REACTOR = "reformer.toml"  # a PFR, its profile in every report
REACTOR_KEY = "feed.feed.T"
REACTOR_POINTS = 20  # its feed's T, 5 K either side of the file's
ENV = dict(os.environ, V_C_ERROR_BUG_REPORT_DISABLED="1")
FLAGS = ["-cc", "gcc", "-nocache", "-cflags", "-ffp-contract=off", "-prod"]
KEY = "unit.cooler.outlet_T"
HEATER = 'type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"'
PYTHON = 'type = "python"\nclass = "Cooler"\nin = "mixed"\nout = "cold"\nparameters = { T = "230 K" }'


def cpu_name():
    try:
        out = subprocess.run(["powershell", "-NoProfile", "-Command",
                              "(Get-CimInstance Win32_Processor).Name"],
                             capture_output=True, text=True, timeout=60).stdout
        return out.strip() or platform.processor()
    except (OSError, subprocess.SubprocessError):
        return platform.processor()


def v_side(exe, *args):
    return json.loads(subprocess.run([str(exe), *args], capture_output=True, text=True,
                                     check=True).stdout)


def timed(f, n, scale):
    """n calls of f, each one's time in s times scale."""
    out = []
    for _ in range(n):
        t0 = time.perf_counter()
        f()
        out.append((time.perf_counter() - t0) * scale)
    return out


def main():
    subprocess.run(["v", "run", "tools/python.vsh", "build"], cwd=ROOT, check=True, env=ENV)
    sys.path.insert(0, str(ROOT / "python"))
    import reflux

    class Cooler(reflux.Unit):
        """The heater's work: its inlet's flows at T and the inlet's P."""
        calls = 0
        inside = 0.0

        def calculate(self, inlets, T):
            t0 = time.perf_counter()
            feed = inlets[0]
            out = reflux.Outlet(feed.molar_flows, T=T, P=feed.P)
            Cooler.calls += 1
            Cooler.inside += time.perf_counter() - t0
            return out

    with tempfile.TemporaryDirectory() as tmp:
        bench = pathlib.Path(tmp) / "bench_m10b"
        command = pathlib.Path(tmp) / "reflux"
        subprocess.run(["v", *FLAGS, "-o", str(bench), "tools/bench_m10b.v"], cwd=ROOT, check=True,
                       env=ENV)
        subprocess.run(["v", *FLAGS, "-o", str(command), "."], cwd=ROOT, check=True, env=ENV)
        suffix = ".exe" if os.name == "nt" else ""
        bench, command = pathlib.Path(str(bench) + suffix), pathlib.Path(str(command) + suffix)
        build = v_side(bench, "--build")
        text = subprocess.run([str(bench), "--text"], capture_output=True, text=True, encoding="utf-8",
                              check=True).stdout
        assert HEATER in text
        fs = reflux.read_text(text, dir=ROOT / "testdata" / "flowsheets")
        fs.solve(warm=False)
        values = np.arange(210.0, 260.0)
        reference = str(ROOT / "testdata" / "flowsheets" / "reference.toml")
        out_json = pathlib.Path(tmp) / "out.json"

        def loop(report=True):
            for i, t in enumerate(values):
                fs.set({KEY: t})
                fs.solve(warm=i > 0, report=report).streams["gas"].F
            fs.set({KEY: 230.0})

        reactor = reflux.read(ROOT / "testdata" / "flowsheets" / REACTOR)
        reactor_base = reactor.get(REACTOR_KEY)
        reactor_values = reactor_base + np.linspace(-5.0, 5.0, REACTOR_POINTS)
        reactor_bytes = len(reactor.solve(warm=False).json.encode("utf-8"))

        def reactor_study():
            r = reactor.sweep({REACTOR_KEY: reactor_values}, {"F": "product.F"}, workers=1)
            assert r.status == ["solved"] * REACTOR_POINTS, r.status

        def reactor_loop(report):
            for i, t in enumerate(reactor_values):
                reactor.set({REACTOR_KEY: float(t)})
                reactor.solve(warm=i > 0, report=report).streams["product"].F
            reactor.set({REACTOR_KEY: reactor_base})

        def run_command():
            subprocess.run([str(command), "solve", reference, "--json", str(out_json)], check=True,
                           capture_output=True)

        # The unit comparison needs no study, whose key is the heater's outlet_T.
        unit_text = text[:text.index("\n[study.cooler]")] + "\n"
        heater = reflux.read_text(unit_text, dir=ROOT / "testdata" / "flowsheets")
        python = reflux.read_text(unit_text.replace(HEATER, PYTHON).replace("format = 3", "format = 7"),
                                  dir=ROOT / "testdata" / "flowsheets", units=[Cooler])
        same = heater.solve(warm=False).streams.molar_flows.tobytes() == \
            python.solve(warm=False).streams.molar_flows.tobytes()
        Cooler.calls, Cooler.inside = 0, 0.0
        python.solve(warm=False)
        calls = Cooler.calls

        solve = {"v_us": [], "python_us": [], "command_us": []}
        study = {"v_ms": [], "python_ms": [], "loop_ms": [], "bare_ms": []}
        pfr = {"study_ms": [], "loop_ms": [], "bare_ms": []}
        unit = {"heater_us": [], "python_us": []}
        Cooler.calls, Cooler.inside = 0, 0.0
        for r in range(ROUNDS):
            solve["v_us"] += v_side(bench, "solve", str(SOLVES))["us"]
            solve["python_us"] += timed(lambda: fs.solve(warm=False), SOLVES, 1e6)
            solve["command_us"] += timed(run_command, COMMANDS, 1e6)
            study["v_ms"] += v_side(bench, "study", str(STUDIES))["ms"]
            study["python_ms"] += timed(lambda: fs.run_study(workers=1), STUDIES, 1e3)
            study["loop_ms"] += timed(loop, STUDIES, 1e3)
            study["bare_ms"] += timed(lambda: loop(False), STUDIES, 1e3)
            pfr["study_ms"] += timed(reactor_study, STUDIES, 1e3)
            pfr["loop_ms"] += timed(lambda: reactor_loop(True), STUDIES, 1e3)
            pfr["bare_ms"] += timed(lambda: reactor_loop(False), STUDIES, 1e3)
            unit["heater_us"] += timed(lambda: heater.solve(warm=False), SOLVES, 1e6)
            unit["python_us"] += timed(lambda: python.solve(warm=False), SOLVES, 1e6)
            print(f"round {r + 1}: solve V {statistics.median(solve['v_us']) / 1e3:.1f} ms, "
                  f"Python {statistics.median(solve['python_us']) / 1e3:.1f} ms, command "
                  f"{statistics.median(solve['command_us']) / 1e3:.1f} ms; study V "
                  f"{statistics.median(study['v_ms']):.0f} ms, Python "
                  f"{statistics.median(study['python_ms']):.0f} ms, loop "
                  f"{statistics.median(study['loop_ms']):.0f} ms, without reports "
                  f"{statistics.median(study['bare_ms']):.0f} ms; PFR study "
                  f"{statistics.median(pfr['study_ms']):.0f} ms, loop "
                  f"{statistics.median(pfr['loop_ms']):.0f} ms, without reports "
                  f"{statistics.median(pfr['bare_ms']):.0f} ms", flush=True)
        inside_us = Cooler.inside / Cooler.calls * 1e6
        fs.close(), heater.close(), python.close(), reactor.close()

    def rounded(d, digits):
        return {k: [round(x, digits) for x in v] for k, v in d.items()}

    fixture = {
        "source": {
            "generated": datetime.date.today().isoformat(),
            "generator": "tools/gen_m10b_bench.py",
            "python": platform.python_version(),
            "numpy": np.__version__,
        },
        "machine": {"cpu": cpu_name(), "logical_cpus": os.cpu_count(), "os": platform.platform()},
        "reflux_build": build,
        "solve": rounded(solve, 3),
        "study": rounded(study, 3),
        "pfr": {"file": f"testdata/flowsheets/{REACTOR}", "key": REACTOR_KEY,
                "points": REACTOR_POINTS, "report_bytes": reactor_bytes, **rounded(pfr, 3)},
        "unit": {**rounded(unit, 3), "calls": calls, "inside_us": round(inside_us, 3),
                 "same_bits": same},
    }
    OUT.write_text(json.dumps(fixture, indent=1) + "\n", encoding="utf-8", newline="\n")
    print(f"wrote {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
