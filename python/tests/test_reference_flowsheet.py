"""M10b's exit script, python/examples/reference_flowsheet.py (exit criterion
11): it runs as a script and draws its figure, and what it prints and sweeps
is checked from the claims alone: the flowsheet closes its balances at every
point, the sweep's 230 K point is the solve's to the solver's tolerance, and
a colder cooler takes more heat and sends more back. Its numbers against
the command line's, bit for bit, are test_command_line.py's."""

import contextlib
import io
import os
import runpy
import struct
import subprocess
import sys
import tomllib

import numpy as np
import pytest

from support import ROOT

SCRIPT = ROOT / "python" / "examples" / "reference_flowsheet.py"


def test_the_script_runs_and_draws_its_figure(tmp_path):
    # tools/python.vsh installs matplotlib, so in CI it's never skipped.
    if not os.environ.get("REFLUX_REFERENCE"):
        pytest.importorskip("matplotlib")
    out = tmp_path / "figure.png"
    env = {**os.environ, "PYTHONPATH": str(ROOT / "python"), "PYTHONIOENCODING": "utf-8"}
    r = subprocess.run([sys.executable, str(SCRIPT), str(out)], env=env, capture_output=True,
                       text=True, encoding="utf-8", timeout=600)
    assert r.returncode == 0, f"exit {r.returncode}\n{r.stdout}\n{r.stderr}"
    lines = r.stdout.splitlines()
    assert lines[0] == "solved: 11 streams, 7 units"
    assert lines[2].split() == ["feed", "300.00", "30.00", "100.0000", "0.9071"]
    assert "swept: 17 of 17 points solved" in lines
    assert lines[-1] == f"wrote {out}"
    png = out.read_bytes()
    # A PNG's IHDR gives its size: 11 by 4.2 inches at 110 dots an inch.
    assert png[:8] == b"\x89PNG\r\n\x1a\n" and png[12:16] == b"IHDR"
    assert struct.unpack(">II", png[16:24]) == (1210, 462)


@pytest.fixture(scope="module")
def script(tmp_path_factory):
    if not os.environ.get("REFLUX_REFERENCE"):
        pytest.importorskip("matplotlib")
    figure = tmp_path_factory.mktemp("figure") / "figure.png"
    argv = sys.argv
    sys.argv = [str(SCRIPT), str(figure)]
    try:
        with contextlib.redirect_stdout(io.StringIO()):
            namespace = runpy.run_path(str(SCRIPT), run_name="reference_flowsheet")
    finally:
        sys.argv = argv
    yield namespace
    namespace["fs"].close()


def test_its_flowsheet_is_reference_toml(script):
    # Built from Python objects, it writes the file's tables, every key and
    # value as the file has it (its solver's method too, though Wegstein is
    # the default), all but the format: and it reads back to the same text.
    import reflux
    text = script["fs"].to_toml()
    path = ROOT / "testdata" / "flowsheets" / "reference.toml"
    built, file = tomllib.loads(text), tomllib.loads(path.read_text(encoding="utf-8"))
    assert built.pop("format") == 11 and file.pop("format") == 1
    assert built == file
    with reflux.read(path) as f:
        assert {k: (i.value, i.unit) for k, i in f.inputs().items()} == \
            {k: (i.value, i.unit) for k, i in script["fs"].inputs().items()}
    assert reflux.read_text(text).to_toml() == text


def test_its_sweep_closes_its_balances_and_meets_the_solve(script):
    swept, solution = script["swept"], script["solution"]
    t = swept.inputs[:, 0]
    # 210 to 250 K in 17 points, as the script and docs/python.md say: each
    # exact in binary, so 230 K is a point.
    assert np.array_equal(t, script["SWEEP_T"])
    assert t.tolist() == [210.0 + 2.5 * k for k in range(17)]
    # What leaves is what came in, 100 mol/s, at every point: to the tears'
    # tolerance (1e-9 of each one's scale), measured 8.4e-13 of the feed.
    out = swept["gas"] + swept["flash gas"] + swept["product"]
    assert np.abs(out - 100.0).max() <= 1e-9 * 100.0
    # Its 230 K point is the cold solve's, to the bit: M4's units have no
    # warm start, and with Wegstein a point's tears start cold (M8's D6,
    # warm only with direct substitution or specs), so each point is its
    # own cold solve, in 4 passes.
    k = int(np.flatnonzero(t == 230.0)[0])
    s = solution.streams
    for name in ("gas", "flash gas", "product", "recycle"):
        assert swept[name][k] == s[name].F, name
    duty = next(e["rate"] for e in solution.units["cooler"]["energy"] if e["name"] == "duty")
    assert swept["duty"][k] == duty
    assert swept.passes.tolist() == [4] * 17
    # Colder, the cooler takes more heat, more condenses, and more goes back.
    assert (np.diff(swept["duty"]) > 0).all() and (swept["duty"] < 0).all()
    assert (np.diff(swept["gas"]) > 0).all() and (np.diff(swept["recycle"]) < 0).all()
