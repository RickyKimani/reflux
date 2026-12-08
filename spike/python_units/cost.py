"""M10b step 0: what a flowsheet solve costs from Python, through the
prototype handle (proto/proto.v), against the command line and the same work
in V (vloop.v); what a report costs to make and parse; a 50-point study as
arrays against a Python loop; and what a `python` unit costs against the
built-in heater. All three programs built alike, gcc -prod -ffp-contract=off
(the README in this folder has the commands).

    uv run --no-project --with numpy python spike/python_units/cost.py <proto library> <vloop> <reflux> [solves]

Prints what it measures, and a JSON object of it last.
"""
import ctypes
import json
import os
import pathlib
import re
import statistics
import subprocess
import sys
import tempfile
import time

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[2]
lib = ctypes.CDLL(sys.argv[1])
VLOOP, REFLUX = sys.argv[2], sys.argv[3]
N = int(sys.argv[4]) if len(sys.argv) > 4 else 1000

c_char_p, c_double, c_int64, c_int32, c_void_p = (ctypes.c_char_p, ctypes.c_double, ctypes.c_int64,
                                                  ctypes.c_int32, ctypes.c_void_p)
P = ctypes.POINTER
lib.proto_load.argtypes = [c_char_p, c_char_p, c_char_p, c_int64]
lib.proto_load.restype = c_int64
lib.proto_free.argtypes = [c_int64]
lib.proto_solve.argtypes = [c_int64, c_int32]
lib.proto_solve.restype = c_int32
lib.proto_report.argtypes = [c_int64, c_char_p, c_int64, P(c_int64)]
lib.proto_report.restype = c_int32
lib.proto_streams.argtypes = [c_int64, P(c_double), c_int64, P(c_int64)]
lib.proto_streams.restype = c_int32
lib.proto_set.argtypes = [c_int64, c_char_p, c_double, c_char_p, c_int64]
lib.proto_set.restype = c_int32
lib.proto_study.argtypes = [c_int64, c_char_p, c_int32, P(c_double), c_int64, P(c_int32), P(c_int64)]
lib.proto_study.restype = c_int32
UNIT = ctypes.CFUNCTYPE(ctypes.c_int, c_void_p, c_int64, c_int64, P(c_double), P(c_double), P(c_double))
lib.proto_unit_callback.argtypes = [c_void_p, c_void_p]
lib.proto_unit_callback.restype = c_int32

REFERENCE = (ROOT / "testdata" / "flowsheets" / "reference.toml").read_text(encoding="utf-8")
STUDY = """
[study.cooler]
vary = [{ key = "unit.cooler.outlet_T", from = "210 K", to = "259 K", points = 50 }]
report = { gas = "gas.F", product = "product.F", duty = "cooler.duty" }
"""
TEXT = REFERENCE.replace("format = 1", "format = 3") + STUDY
HEATER = """[unit.cooler]
type = "heater"
in = "mixed"
out = "cold"
outlet_T = "230 K"
"""
PYTHON = """[unit.cooler]
type = "python"
class = "Cooler"
in = "mixed"
out = "cold"
"""
assert HEATER in REFERENCE
DIR = str(ROOT / "testdata" / "flowsheets").encode()
out = {}


def load(text):
    err = ctypes.create_string_buffer(1 << 16)
    h = lib.proto_load(text.encode(), DIR, err, len(err))
    if h < 0:
        raise RuntimeError(err.value.decode())
    return h


BUF = ctypes.create_string_buffer(1 << 22)


def report(h):
    needed = c_int64()
    rc = lib.proto_report(h, BUF, len(BUF), ctypes.byref(needed))
    assert rc == 0, rc
    return BUF.value


def streams(h, nc=5):
    needed = c_int64()
    arr = np.empty(64 * (7 + nc))
    rc = lib.proto_streams(h, arr.ctypes.data_as(P(c_double)), arr.size, ctypes.byref(needed))
    assert rc == 0, rc
    return arr[:needed.value].reshape(-1, 7 + nc)


def per_call(f, n):
    t = time.perf_counter_ns()
    for _ in range(n):
        f()
    return (time.perf_counter_ns() - t) / n


def turns(fns, rounds):
    """Each function once a round, the order rotated each round, so that a
    drift in the laptop's speed falls on all alike (M9 step 11's taking
    turns). Returns each one's times in ns."""
    names = list(fns)
    times = {k: [] for k in names}
    for r in range(rounds):
        for k in names[r % len(names):] + names[:r % len(names)]:
            t = time.perf_counter_ns()
            fns[k]()
            times[k].append(time.perf_counter_ns() - t)
    return times


def ratio(times, a, b):
    """The median over rounds of a's time over b's in the same round."""
    return statistics.median(x / y for x, y in zip(times[a], times[b]))


def differences(a, b, path=""):
    """Every number that differs between two parsed reports: (path, relative)."""
    if isinstance(a, dict):
        return [d for k in a for d in differences(a[k], b.get(k), f"{path}.{k}")]
    if isinstance(a, list):
        return [d for i, (x, y) in enumerate(zip(a, b)) for d in differences(x, y, f"{path}[{i}]")]
    if isinstance(a, float) and a != b:
        return [(path, abs(a - b) / max(abs(a), 1e-300))]
    return []


def solve(h, warm):
    rc = lib.proto_solve(h, warm)
    if rc != 0:
        raise RuntimeError(report(h).decode()[:2000])


# --- A solve, cold and warm, its report and its streams -----------------------
h = load(TEXT)
solve(h, 0)
t = turns({"cold": lambda: solve(h, 0), "warm": lambda: solve(h, 1)}, N)
out["cold_ns"] = statistics.median(t["cold"])
out["warm_ns"] = statistics.median(t["warm"])
# What crossing into the library costs: a call that returns at once (a
# handle that isn't one), ctypes, the thread's registration and the lookup.
out["call_ns"] = per_call(lambda: lib.proto_solve(-1, 0), 100_000)
out["report_call_ns"] = per_call(lambda: report(h), N)
text = report(h)
out["report_bytes"] = len(text)
out["json_loads_ns"] = per_call(lambda: json.loads(text), N)
out["streams_ns"] = per_call(lambda: streams(h), N)
print(f"from Python, {N} each by turns, medians: cold {out['cold_ns'] / 1e3:.0f} µs, warm (from its own "
      f"answer) {out['warm_ns'] / 1e3:.0f} µs; a call that does nothing {out['call_ns'] / 1e3:.2f} µs; report made and copied {out['report_call_ns'] / 1e3:.0f} µs "
      f"({len(text)} bytes), json.loads {out['json_loads_ns'] / 1e3:.0f} µs; streams as an array "
      f"{out['streams_ns'] / 1e3:.1f} µs")

# --- The same in V ------------------------------------------------------------
v = json.loads(subprocess.run([VLOOP, str(N)], capture_output=True, text=True, check=True).stdout)
out["v"] = v
print(f"in V: cold {v['cold_ns'] / 1e3:.0f} µs, warm {v['warm_ns'] / 1e3:.0f} µs, report "
      f"{v['report_ns'] / 1e3:.0f} µs, its JSON {v['json_ns'] / 1e3:.0f} µs ({v['json_bytes']} bytes); study "
      f"{v['study_ns'] / 1e6:.1f} ms ({v['study_passes']} passes), a loop in chunks "
      f"{v['loop_chunked_ns'] / 1e6:.1f} ms, all warm {v['loop_ns'] / 1e6:.1f} ms")

# --- The command line, a process each ---------------------------------------
with tempfile.TemporaryDirectory() as tmp:
    path = os.path.join(tmp, "out.json")
    runs = []
    for _ in range(20):
        t = time.perf_counter_ns()
        subprocess.run([REFLUX, "solve", str(ROOT / "testdata" / "flowsheets" / "reference.toml"), "--json", path],
                       check=True, capture_output=True)
        runs.append(time.perf_counter_ns() - t)
    cli = pathlib.Path(path).read_bytes()
out["cli_ns"] = statistics.median(runs)
h1 = load(REFERENCE)
solve(h1, 0)
# The report names the file it was given, and text from Python has none: the
# rest must be the same bytes.
same = re.sub(rb'"file": "[^"]*"', b'"file": ""', cli) == report(h1)
out["cli_same_bytes"] = same
print(f"the command line: {out['cli_ns'] / 1e6:.1f} ms a run (median of 20: start, load, solve, report); "
      f"its report the prototype's byte for byte, the file's name aside: {same}")

# --- A 50-point study, built in and as a Python loop ------------------------
R = 20
vals = np.arange(210.0, 260.0)
outs = np.empty(50 * 3)
stat = np.empty(50, dtype=np.int32)
passes = c_int64()


def built_in():
    rc = lib.proto_study(h, b"cooler", 1, outs.ctypes.data_as(P(c_double)), outs.size,
                         stat.ctypes.data_as(P(c_int32)), ctypes.byref(passes))
    assert rc == 0 and (stat == 0).all(), (rc, stat)


def loop(chunk, with_report=False):
    err = ctypes.create_string_buffer(4096)
    rows = []
    for i, x in enumerate(vals):
        if lib.proto_set(h, b"unit.cooler.outlet_T", x, err, len(err)) != 0:
            raise RuntimeError(err.value)
        solve(h, 0 if i % chunk == 0 else 1)
        if with_report:
            rows.append(json.loads(report(h)))
        else:
            rows.append(streams(h))
    return rows


t = turns({"study": built_in, "chunked": lambda: loop(8), "warm": lambda: loop(50),
           "reports": lambda: loop(8, True)}, R)
out["study_passes"] = passes.value
for k in t:
    out[f"study_{k}_ns"] = statistics.median(t[k])
    out[f"study_{k}_ratio"] = ratio(t, k, "study")
print(f"50-point study, {R} rounds by turns, medians: built in {out['study_study_ns'] / 1e6:.0f} ms; a Python "
      f"loop of set, warm solve and streams in the study's chunks {out['study_chunked_ns'] / 1e6:.0f} ms "
      f"({out['study_chunked_ratio']:.3f}× in the same round), all warm {out['study_warm_ns'] / 1e6:.0f} ms "
      f"({out['study_warm_ratio']:.3f}×), in chunks with each report parsed {out['study_reports_ns'] / 1e6:.0f} ms "
      f"({out['study_reports_ratio']:.3f}×); the slowest round over the fastest, built in: "
      f"{max(t['study']) / min(t['study']):.2f}")

# --- A `python` unit doing the cooler's work ---------------------------------
calls = [0, 0]


def cooler(_ctx, nc, n_in, inlets, outlet, duty):
    t = time.perf_counter_ns()
    try:
        a = np.ctypeslib.as_array(inlets, shape=(n_in * (nc + 3),))
        o = np.ctypeslib.as_array(outlet, shape=(nc + 2,))
        o[:nc] = a[:nc]
        o[nc] = 230.0
        o[nc + 1] = a[nc + 1]
        return 0
    except BaseException:
        return 1
    finally:
        calls[0] += 1
        calls[1] += time.perf_counter_ns() - t


cb = UNIT(cooler)
M = N // 2
hh = load(REFERENCE)
hp = load(REFERENCE.replace(HEATER, PYTHON))
solve(hh, 0)
lib.proto_unit_callback(ctypes.cast(cb, c_void_p), None)
solve(hp, 0)
heater_streams = json.loads(report(hh))["streams"]
python_streams = json.loads(report(hp))["streams"]
out["python_unit_same_streams"] = heater_streams == python_streams
d = differences(heater_streams, python_streams)
out["python_unit_differences"] = len(d)
out["python_unit_worst_relative"] = max((x for _, x in d), default=0.0)
out["python_unit_differing"] = sorted({k.split(".")[-1] for k, _ in d})
hv = load(REFERENCE.replace(HEATER, PYTHON))
py_cb = ctypes.cast(cb, c_void_p)
v_cb = ctypes.cast(lib.proto_heater_cb, c_void_p)


def with_callback(h, f):
    lib.proto_unit_callback(f, None)
    solve(h, 0)


with_callback(hv, v_cb)
out["v_callback_same_streams"] = json.loads(report(hv))["streams"] == heater_streams
out["v_callback_same_as_python"] = json.loads(report(hv))["streams"] == python_streams
calls[:] = [0, 0]
t = turns({"heater": lambda: solve(hh, 0), "python": lambda: with_callback(hp, py_cb),
           "v": lambda: with_callback(hv, v_cb)}, M)
out["python_calls_per_solve"] = calls[0] / M
out["python_callback_ns"] = calls[1] / calls[0]
for k in t:
    out[f"unit_{k}_ns"] = statistics.median(t[k])
out["unit_python_ratio"] = ratio(t, "python", "heater")
out["unit_v_ratio"] = ratio(t, "v", "heater")
print(f"a python unit in the recycle, {M} cold solves each by turns, medians: the heater "
      f"{out['unit_heater_ns'] / 1e3:.0f} µs; the Python callback {out['unit_python_ns'] / 1e3:.0f} µs "
      f"({out['unit_python_ratio']:.3f}×), {out['python_calls_per_solve']:.0f} calls a solve, "
      f"{out['python_callback_ns'] / 1e3:.1f} µs inside each; the V callback {out['unit_v_ns'] / 1e3:.0f} µs "
      f"({out['unit_v_ratio']:.3f}×). The heater's streams: Python's the same {out['python_unit_same_streams']} "
      f"({out['python_unit_differences']} numbers apart, at most {out['python_unit_worst_relative']:.1e}, in "
      f"{out['python_unit_differing']}); V's the same {out['v_callback_same_streams']}; V's Python's "
      f"{out['v_callback_same_as_python']}")

# --- A study over the python unit, on workers ---------------------------------
# The callback is then called from V's worker threads, each taking the GIL.
FEED_STUDY = """
[study.feed]
vary = [{ key = "feed.feed.T", from = "290 K", to = "310 K", points = 40 }]
report = { gas = "gas.F", product = "product.F", duty = "pump.work" }
"""
sh = load(REFERENCE.replace("format = 1", "format = 3") + FEED_STUDY)
sp = load(REFERENCE.replace("format = 1", "format = 3").replace(HEATER, PYTHON) + FEED_STUDY)
lib.proto_unit_callback(ctypes.cast(cb, c_void_p), None)
fouts = {k: np.empty(40 * 3) for k in ("h1", "p1", "p4")}
fstat = np.empty(40, dtype=np.int32)


def feed_study(h, workers, key):
    rc = lib.proto_study(h, b"feed", workers, fouts[key].ctypes.data_as(P(c_double)), fouts[key].size,
                         fstat.ctypes.data_as(P(c_int32)), ctypes.byref(passes))
    assert rc == 0 and (fstat == 0).all(), (rc, fstat)


RS = 10
t = turns({"h1": lambda: feed_study(sh, 1, "h1"), "p1": lambda: feed_study(sp, 1, "p1"),
           "p4": lambda: feed_study(sp, 4, "p4")}, RS)
out["feed_study_heater_ns"] = statistics.median(t["h1"])
out["feed_study_python_1_ns"] = statistics.median(t["p1"])
out["feed_study_python_4_ns"] = statistics.median(t["p4"])
out["feed_study_same"] = bool(np.array_equal(fouts["h1"], fouts["p1"]) and np.array_equal(fouts["p1"], fouts["p4"]))
print(f"a 40-point study over the feed's T: with the heater {out['feed_study_heater_ns'] / 1e6:.1f} ms; with the "
      f"Python unit on 1 worker {out['feed_study_python_1_ns'] / 1e6:.1f} ms, on 4 workers "
      f"{out['feed_study_python_4_ns'] / 1e6:.1f} ms; every output the same bits: {out['feed_study_same']}")
print(json.dumps(out))
