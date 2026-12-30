"""Reconciliations and runs through time from Python (M13 step 16, criterion 12):
each report's numbers as arrays, a flowsheet with them built from Python objects,
and what goes wrong. Their reports are the command line's (test_command_line.py)."""

import re
import tomllib

import numpy as np
import pytest

import reflux
from support import ROOT, built

RECONCILE = ROOT / "testdata" / "m13_reconcile"
DYNAMIC = ROOT / "testdata" / "m13_dynamic"


def test_a_reconciliation_as_arrays():
    fs = reflux.read(RECONCILE / "bypass.toml")
    r = fs.run_reconcile("wrong")
    # By hand: every reading is straight in the two flows, so it's least squares on a
    # 6 by 2 matrix.
    of = ["f1.F", "f2.F", "f3.F", "f4.F", "f5.F", "f6.F"]
    a = np.array([[1, 0], [0, 1], [1, -1], [0, 1], [1, -1], [1, 0]], dtype=float)
    assert r.of == of and r.units == ["mol/s"] * 6
    w = a / r.errors[:, None]
    x, *_ = np.linalg.lstsq(w, r.reads / r.errors, rcond=None)
    assert list(r.inputs) == ["feed.f1.flow", "unit.split.flows.f2"]
    assert np.allclose(list(r.inputs.values()), x, rtol=1e-9)
    assert np.allclose(r.reconciled, a @ x, rtol=1e-9)
    assert np.allclose(list(r.standard_errors.values()),
                       np.sqrt(np.diag(np.linalg.inv(w.T @ w))), rtol=1e-7)
    # The meter that's 5 mol/s high is the one it names.
    assert r.ok and not r.agree and r.suspects[0] == "f3.F"
    assert np.argmax(np.abs(r.off)) == 2
    assert fs.run_reconcile("all").agree
    with pytest.raises(reflux.BadArgument, match="no reconciliation noon: the flowsheet has all"):
        fs.run_reconcile("noon")


def test_a_run_as_arrays():
    fs = reflux.read(DYNAMIC / "separator.toml")
    r = fs.run_dynamic("step")
    # The set point steps at 5 min, kept just before and just after.
    assert r.ok and r.status == "finished" and len(r) == 32
    assert np.array_equal(r.times, 60.0 * np.insert(np.arange(31), 5, 5))
    drum, controller = r.vessels["drum"], r.controllers["pressure"]
    # Before anything changes it stays where it was; asked for 12 bar, it goes there.
    assert np.all(np.abs(drum.P[:6] - 10e5) <= 1.0)
    assert np.array_equal(controller.set_point[[0, 5, 6, 31]], [10e5, 10e5, 12e5, 12e5])
    assert abs(drum.P[31] - 12e5) <= 0.01e5
    assert np.array_equal(controller.reading, drum.P)
    # What it records, by name, is what the streams say.
    assert list(r.records) == ["gas", "split"]
    assert np.array_equal(r["gas"], r.streams["gas"].flow)
    fuel, product = r.streams["fuel"], r.streams["product"]
    assert np.allclose(r["split"], fuel.flow / (fuel.flow + product.flow), rtol=1e-15)
    assert fuel.flows.shape == (32, 3) and fuel.components == ["methane", "n-butane", "n-hexane"]
    assert np.allclose(fuel.flows.sum(axis=1), fuel.flow, rtol=1e-14)
    assert drum.holds.shape == (32, 3) and drum.volume == 0.5
    assert np.allclose(drum.holds.sum(axis=1), drum.amount, rtol=1e-14)
    assert r.valves["gas_valve"].choked.dtype == bool
    assert not r.valves["gas_valve"].opening.flags.writeable
    assert r.closure["material"] <= 1e-9
    frame = r.to_dataframe()
    assert list(frame.columns) == ["gas [mol/s]", "split"] and len(frame) == 32
    with pytest.raises(reflux.BadArgument, match="flowsheet has quiet, step"):
        fs.run_dynamic()


def test_a_run_follows_what_is_set():
    # An input set from Python is the run's too: the same as a file with it.
    path = DYNAMIC / "separator.toml"
    text = path.read_text(encoding="utf-8")
    fs = reflux.read(path)
    fs.set({"feed.feed.flow": 11.0})
    changed = text.replace('flow = "10 mol/s"', 'flow = "11 mol/s"')
    assert changed != text
    got = fs.run_dynamic("quiet").report
    want = reflux.read_text(changed, dir=DYNAMIC, file=str(path)).run_dynamic("quiet").report
    assert got == want


def test_one_that_cannot_start_says_why():
    text = (DYNAMIC / "separator.toml").read_text(encoding="utf-8").replace("310 K", "1310 K")
    r = reflux.read_text(text, dir=DYNAMIC).run_dynamic("quiet")
    assert not r.ok and r.status == "failed" and r.reason and len(r) == 0
    assert r.stopped_at is None
    # Nor a reconciliation of no readings, which agree on nothing for that.
    text = (RECONCILE / "bypass.toml").read_text(encoding="utf-8")
    text = re.sub(r'(error = "[^"]*") }', r"\1, use = false }", text)
    r = reflux.read_text(text, dir=RECONCILE).run_reconcile("all")
    assert r.status == "failed" and not r.ok and not r.agree and "0 readings in use" in r.reason


TANK = """format = 10

[components]
names = ["water"]

[model]
equation = "PR"

[feed.f]
T = "300 K"
P = "2 bar"
flow = "10 mol/s"
mole_fractions = { water = 1 }

[unit.tank]
type = "tank"
in = "f"
out = "out"
T = "300 K"
volume = "1 m3"
level = 0.5
outlet_flow = "0 mol/s"

[dynamic.fill]
lasts = "1 h"
"""


def test_one_that_stops_keeps_what_it_has():
    r = reflux.read_text(TANK).run_dynamic()
    assert r.status == "stopped" and not r.ok and "tank overflows" in r.reason
    # Half full to begin with, it's full when as much again has come in.
    tank = r.vessels["tank"]
    assert r.stopped_at == r.times[-1] == pytest.approx(tank.amount[0] / 10.0, rel=1e-6)
    assert tank.level[[0, -1]] == pytest.approx([0.5, 1.0], abs=1e-6)
    assert len(r) > 2


@pytest.mark.parametrize("path", [RECONCILE / "bypass.toml", DYNAMIC / "separator.toml"],
                         ids=lambda p: p.stem)
def test_built_in_python_they_are_the_files(path):
    fs = built(path)
    ours, file = tomllib.loads(fs.to_toml()), tomllib.loads(path.read_text(encoding="utf-8"))
    # Written in the newest format, whichever the file is in.
    assert ours.pop("format") == 11 and file.pop("format") == 10
    assert ours == file
    from_file = reflux.read_text(path.read_text(encoding="utf-8"), dir=path.parent)
    if path.stem == "bypass":
        assert fs.run_reconcile("wrong").json == from_file.run_reconcile("wrong").json
    else:
        assert fs.run_dynamic("quiet").json == from_file.run_dynamic("quiet").json
