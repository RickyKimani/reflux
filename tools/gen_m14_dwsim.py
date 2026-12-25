# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["pythonnet==3.0.5", "chemicals==1.5.2", "mpmath==1.3.0", "thermo==0.6.1"]
# ///
"""Save the reference flowsheet as a DWSIM file, for M14's criterion 13:
DWSIM's application opening and solving it, timed beside reflux's
(testdata/m14_dwsim_app.json, tools/watch_dwsim.ps1).

The flowsheet is tools/gen_m4_dwsim.py's, built through DWSIM's automation on
PR at DWSIM's default recycle tolerances, and saved unsolved. The script then
loads the file back and solves it, refusing it if any unit fails, so the file
is known to solve as saved. The file goes where it's told, never into the
repository: it's DWSIM's own format, made again by this script.

Run from the repository root, on Windows with DWSIM 9 installed:

    uv run --python 3.13 tools/gen_m14_dwsim.py OUT.dwxmz
"""

import pathlib
import sys

OUT = pathlib.Path(sys.argv[1]).resolve()
sys.argv = sys.argv[:1]  # gen_m4_dwsim reads its parts from argv at import
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import gen_m3_dwsim as gd  # noqa: E402  DWSIM's loader
import gen_m4_dwsim as g4  # noqa: E402  the reference flowsheet in DWSIM


def main():
    gd.load_dwsim()
    from DWSIM.Automation import Automation3

    auto = Automation3()
    sh, _ = g4.reference(auto, tol_scale=1.0, max_iter=50)
    auto.SaveFlowsheet(sh.sim, str(OUT), True)
    print(f"saved {OUT} ({OUT.stat().st_size} bytes)")
    sim = auto.LoadFlowsheet(str(OUT))
    errs = auto.CalculateFlowsheet2(sim)
    bad = [str(e) for e in errs] if errs else []
    for obj in sim.SimulationObjects.Values:
        kind = obj.GraphicObject.ObjectType.ToString()
        if kind not in ("MaterialStream", "EnergyStream") and (not obj.Calculated or (obj.ErrorMessage or "")):
            bad.append(f"{obj.GraphicObject.Tag}: {obj.ErrorMessage!r}")
    if bad:
        raise SystemExit(f"the saved file doesn't solve: {bad}")
    print("loaded back and solved")


if __name__ == "__main__":
    main()
