"""M10b step 0: ctypes callbacks called by a V shared library (probe/probe.v),
on the calling thread and on V's own threads, while the collector runs,
calling back into the library, raising, and under Python threads at once.

    uv run --no-project --with numpy python spike/python_units/probe.py <library>

Prints each check, and exits 1 if any fails, so that CI's step fails.
"""
import ctypes
import sys
import threading

import numpy as np

lib = ctypes.CDLL(sys.argv[1])
CB = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_double, ctypes.POINTER(ctypes.c_double))
lib.probe_map.argtypes = [CB, ctypes.c_void_p, ctypes.POINTER(ctypes.c_double), ctypes.c_int64, ctypes.c_int32,
                          ctypes.POINTER(ctypes.c_double), ctypes.POINTER(ctypes.c_int32)]
lib.probe_map.restype = ctypes.c_int32
lib.probe_square.argtypes = [ctypes.c_double, ctypes.POINTER(ctypes.c_double)]
lib.probe_square.restype = ctypes.c_int32
lib.probe_collections.argtypes = [ctypes.POINTER(ctypes.c_int64)]
lib.probe_collections.restype = ctypes.c_int32

# The library's first call, alone, as the package makes it at import.
lib.probe_square(0.0, ctypes.byref(ctypes.c_double()))

failures = []


def check(what, ok):
    print(f"{'ok  ' if ok else 'FAIL'} {what}")
    if not ok:
        failures.append(what)


def collections():
    n = ctypes.c_int64()
    lib.probe_collections(ctypes.byref(n))
    return n.value


def square(_ctx, x, out):
    # Re-enters the library, and uses NumPy, on whichever thread V calls it.
    y = ctypes.c_double()
    if lib.probe_square(x, ctypes.byref(y)) != 0:
        return 1
    out[0] = float(np.sqrt(y.value) + np.float64(1.0))
    return 0


def failing(_ctx, x, out):
    try:
        if x > 5:
            raise ValueError("too big")
        out[0] = x
        return 0
    except Exception:
        return 7


def uncaught(_ctx, x, out):
    raise ValueError("not caught")


cb_square = CB(square)
cb_failing = CB(failing)
cb_uncaught = CB(uncaught)


def run(cb, threads, n=200):
    xs = np.arange(n, dtype=np.float64)
    out = np.full(n, np.nan)
    codes = np.full(n, -1, dtype=np.int32)

    def p(a, t):
        return a.ctypes.data_as(ctypes.POINTER(t))

    rc = lib.probe_map(cb, None, p(xs, ctypes.c_double), n, threads, p(out, ctypes.c_double),
                       p(codes, ctypes.c_int32))
    return rc, xs, out, codes


before = collections()
for threads in (0, 1, 4, 8):
    rc, xs, out, codes = run(cb_square, threads)
    check(f"{threads} V threads: 200 callbacks, each re-entering, every answer right",
          rc == 0 and (codes == 0).all() and np.array_equal(out, xs + 1))
check(f"the collector ran during them ({collections() - before} collections)", collections() > before)

rc, xs, out, codes = run(cb_failing, 4, 10)
check(f"a raising callback's code, per point, on 4 V threads: {codes.tolist()}",
      rc == 0 and codes.tolist() == [0] * 6 + [7] * 4 and np.array_equal(out[:6], xs[:6]))

# An exception the callback doesn't catch: ctypes prints it and returns, and
# what V sees is a note, not a check (step 8's wrapper catches everything).
print("an uncaught exception in a callback, 3 times (ctypes prints each):", flush=True)
rc, xs, out, codes = run(cb_uncaught, 0, 3)
sys.stderr.flush()
print(f"note V saw codes {codes.tolist()} and outputs {out.tolist()}")

# Python threads, each calling into V, which spawns its own threads that call
# back into Python: all at once.
errors = []


def pythread(k):
    for _ in range(20):
        rc, xs, out, codes = run(cb_square, 4, 100)
        if rc != 0 or not (codes == 0).all() or not np.array_equal(out, xs + 1):
            errors.append(k)


before = collections()
ts = [threading.Thread(target=pythread, args=(k,)) for k in range(4)]
for t in ts:
    t.start()
for t in ts:
    t.join()
check(f"4 Python threads x 20 calls x 4 V threads x 100 points, {collections() - before} collections: "
      f"{len(errors)} wrong calls", not errors)

# A Python thread that ends after its calls, then more calls from others: on
# Linux the collector must not signal a thread that's gone.
t = threading.Thread(target=lambda: run(cb_square, 2, 50))
t.start()
t.join()
rc, xs, out, codes = run(cb_square, 8, 400)
check("after a Python thread ended: 400 more callbacks on 8 V threads",
      rc == 0 and (codes == 0).all() and np.array_equal(out, xs + 1))

print("done:", "all passed" if not failures else f"{len(failures)} failed")
sys.exit(1 if failures else 0)
