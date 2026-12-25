"""M10b step 0: a `python` unit doing the reference flowsheet's cooler's work,
its report against the built-in heater's, number by number, with its outlet
flashed on its flows (as flowsheet.feed_tp does), on them normalised, and on
its inlet's composition where its flows are its inlet's (as a heater is). Its callback in Python and
in V (proto_heater_cb).

    uv run --no-project --with numpy python spike/python_units/bits.py <proto library>
"""
import ctypes
import json
import pathlib
import sys

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[2]
lib = ctypes.CDLL(sys.argv[1])
P = ctypes.POINTER
c_double, c_int64, c_void_p = ctypes.c_double, ctypes.c_int64, ctypes.c_void_p
lib.proto_load.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, c_int64]
lib.proto_load.restype = c_int64
lib.proto_solve.argtypes = [c_int64, ctypes.c_int32]
lib.proto_report.argtypes = [c_int64, ctypes.c_char_p, c_int64, P(c_int64)]
lib.proto_unit_callback.argtypes = [c_void_p, c_void_p]
lib.proto_normalise_first.argtypes = [ctypes.c_int32]
UNIT = ctypes.CFUNCTYPE(ctypes.c_int, c_void_p, c_int64, c_int64, P(c_double), P(c_double), P(c_double))

REFERENCE = (ROOT / "testdata" / "flowsheets" / "reference.toml").read_text(encoding="utf-8")
HEATER = 'type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"\n'
PYTHON = 'type = "python"\nclass = "Cooler"\nin = "mixed"\nout = "cold"\n'
assert HEATER in REFERENCE
BUF = ctypes.create_string_buffer(1 << 22)


def solved(text):
    err = ctypes.create_string_buffer(1 << 16)
    h = lib.proto_load(text.encode(), str(ROOT / "testdata" / "flowsheets").encode(), err, len(err))
    assert h > 0, err.value
    assert lib.proto_solve(h, 0) == 0
    n = c_int64()
    lib.proto_report(h, BUF, len(BUF), ctypes.byref(n))
    r = json.loads(BUF.value)
    for u in r["units"]:
        u.pop("type")  # "heater" or "python"
    return r


def differences(a, b, path=""):
    if isinstance(a, dict):
        return [d for k in a for d in differences(a[k], b.get(k), f"{path}.{k}")]
    if isinstance(a, list):
        return [d for i, (x, y) in enumerate(zip(a, b)) for d in differences(x, y, f"{path}[{i}]")]
    if isinstance(a, float) and a != b:
        return [(path, abs(a - b) / max(abs(a), 1e-300))]
    return []


def cooler(_ctx, nc, n_in, inlets, outlet, duty):
    try:
        a = np.ctypeslib.as_array(inlets, shape=(n_in * (nc + 3),))
        o = np.ctypeslib.as_array(outlet, shape=(nc + 2,))
        o[:nc] = a[:nc]
        o[nc] = 230.0
        o[nc + 1] = a[nc + 1]
        return 0
    except BaseException:
        return 1


cb = UNIT(cooler)
heater = solved(REFERENCE)
for name, f in (("Python", ctypes.cast(cb, c_void_p)), ("V", ctypes.cast(lib.proto_heater_cb, c_void_p))):
    lib.proto_unit_callback(f, None)
    for mode, how in ((0, "on its flows"), (1, "on them normalised"), (2, "on its inlet's composition")):
        lib.proto_normalise_first(mode)
        d = differences(heater, solved(REFERENCE.replace(HEATER, PYTHON)))
        parts = {}
        for path, x in d:
            k = path.split(".")[1].split("[")[0]
            parts[k] = max(parts.get(k, 0.0), x)
        print(f"{name} callback, outlet flashed {how}: {len(d)} numbers of the report apart from the heater's"
              + "".join(f"; in {k} at most {x:.1e}" for k, x in parts.items()))
