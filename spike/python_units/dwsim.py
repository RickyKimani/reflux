# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5", "chemicals==1.5.2", "mpmath==1.3.0", "thermo==0.6.1"]
# ///
"""M10b step 0: DWSIM 9.0.5's Python Script block (`PythonScriptUO`, the
Custom Unit Operation), headless. Run from the repository root, on Windows
with DWSIM 9 installed:

    uv run --python <3.13> spike/python_units/dwsim.py

It runs what a user writes there (the CAPE-OPEN calls of DWSIM's own
hydrocyclone sample: an outlet's T, P, mole fractions and molar flow, which
DWSIM flashes) as M4's reference flowsheet's cooler, in its recycle, against
DWSIM's own cooler, and shows what DWSIM does with a script that raises and
one that breaks the mass balance.
"""

import sys
import time

sys.path.insert(0, "tools")
sys.path.insert(0, "spike/dwsim_flowsheet")
import run as m4  # noqa: E402  M4 step 0's spike: DWSIM's loader and the reference flowsheet

# The cooler's work, as a user writes it in IronPython: CAPE-OPEN calls on
# the inlet ims1 and the outlet oms1 (each value a one-element vector).
COOLER = """
P = ims1.GetProp("pressure", "Overall", None, "", "")
x = ims1.GetProp("fraction", "Overall", None, "", "mole")
F = ims1.GetProp("totalFlow", "Overall", None, "", "mole")
oms1.Clear()
oms1.SetProp("temperature", "Overall", None, "", "", [230.0])
oms1.SetProp("pressure", "Overall", None, "", "", P)
oms1.SetProp("fraction", "Overall", None, "", "mole", x)
oms1.SetProp("totalFlow", "Overall", None, "", "mole", F)
"""
RAISES = "raise ValueError('the script failed on purpose')\n"
DOUBLES = COOLER.replace('"mole", F)', '"mole", [2.0 * F[0]])')


def custom(auto, script):
    """The reference flowsheet with its cooler a Python Script block."""
    sh, o = m4.reference(auto, tol_scale=m4.TIGHT)
    # Swap the cooler for the block, on the same streams.
    sim = sh.sim
    from System import EventArgs

    sim.DeleteSelectedObject(None, EventArgs.Empty, o["COOL"].GraphicObject, False, False)
    sim.DeleteSelectedObject(None, EventArgs.Empty, o["Qcool"].GraphicObject, False, False)
    uo = sh.add("CustomUO", "PYCOOL")
    sh.link(o["s1"], uo, -1, 0)
    sh.link(uo, o["s2"], 0, -1)
    u = uo.GetAsObject()
    u.ScriptText = script
    o["PYCOOL"] = uo
    return sh, o, u


def timed(sh, runs=5):
    times = []
    for _ in range(runs):
        dt, errs = sh.solve()
        times.append(dt)
    return sorted(times)[len(times) // 2], errs


def main():
    auto = m4.load()
    sh, o = m4.reference(auto, tol_scale=m4.TIGHT)
    t_cool, errs = timed(sh)
    s2 = sh.state(o["s2"])
    print(f"DWSIM's cooler: a solve {t_cool * 1e3:.0f} ms (median of 5), errors {errs}, "
          f"unit errors {sh.unit_errors([o[u] for u in m4.UNITS])}; cold stream {s2['t']:.6f} K, "
          f"{s2['f']:.9f} mol/s")

    sp, op, u = custom(auto, COOLER)
    print(f"the block's engine: {u.ExecutionEngine}")
    t_py, errs = timed(sp)
    p2 = sp.state(op["s2"])
    units = [op[n] for n in m4.UNITS if n != "COOL"] + [op["PYCOOL"]]
    print(f"the Python Script block as the cooler: a solve {t_py * 1e3:.0f} ms (median of 5), "
          f"{t_py / t_cool:.1f} times the cooler's; errors {errs}, unit errors {sp.unit_errors(units)}; "
          f"cold stream {p2['t']:.6f} K, {p2['f']:.9f} mol/s, its flow {abs(p2['f'] - s2['f']) / s2['f']:.1e} "
          f"from the cooler's")
    t0 = time.perf_counter()
    n = 20
    for _ in range(n):
        u.Calculate()
    print(f"  the block's Calculate alone: {(time.perf_counter() - t0) / n * 1e3:.1f} ms a call "
          f"(an IronPython engine made each time, and the outlet flashed)")

    sr, orr, ur = custom(auto, RAISES)
    _, errs = sr.solve()
    print(f"a script that raises: the solver's errors {errs[:2]}; the block's ErrorMessage "
          f"{ur.ErrorMessage!r:.200}; Calculated {ur.Calculated}")

    # Once through, with no recycle to hide it: the block's outlet at twice
    # its inlet's flow.
    sd = m4.Sheet(auto)
    feed = sd.feed("feed", 300.0, 30e5, 100.0, m4.Z)
    uo = sd.add("CustomUO", "DOUBLE")
    out = sd.add("MaterialStream", "out")
    sd.link(feed, uo, -1, 0)
    sd.link(uo, out, 0, -1)
    du = uo.GetAsObject()
    du.ScriptText = DOUBLES
    _, errs = sd.solve()
    fo, fi = sd.state(out), sd.state(feed)
    print(f"a script that doubles the flow: the solver's errors {errs}, unit errors {sd.unit_errors([uo])}; "
          f"in {fi['f']:.3f} mol/s, out {fo['f']:.3f} mol/s")


if __name__ == "__main__":
    main()
