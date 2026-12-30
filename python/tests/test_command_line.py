"""Flowsheets from Python against the command line, bit for bit (M10b step
10, D10, criteria 2, 3, 5 and 6): every golden flowsheet's report, read from
its file and built in Python, a study's on any number of workers, an
optimisation's, a fit's, a failure's, and the exit script's solution and
sweep (criterion 11), byte for byte as `reflux solve --json` and the others
write them, the command line built with the library's compiler and flags. Run through `v run tools/python.vsh test`,
which builds it and sets REFLUX_COMMAND; without it, these tests are
skipped."""

import contextlib
import io
import json
import os
import re
import runpy
import subprocess
import sys

import pytest

import reflux
from support import FLOWSHEETS, ROOT, built, goldens

COMMAND = os.environ.get("REFLUX_COMMAND")
pytestmark = pytest.mark.skipif(not COMMAND, reason="tools/python.vsh test builds the command line")


def command(out, *args, status=0):
    """Run `reflux ARGS --json OUT` from the repository's root, as someone
    would, and return what it wrote to OUT, as it wrote it."""
    r = subprocess.run([COMMAND, *args, "--json", str(out)], cwd=ROOT, capture_output=True,
                       text=True, encoding="utf-8", timeout=900)
    assert r.returncode == status, f"exit {r.returncode}\n{r.stdout}\n{r.stderr}"
    return out.read_bytes().decode("utf-8")


def read(file):
    """A file read through the library, named as the command line names it."""
    path = ROOT / file
    return reflux.read_text(path.read_text(encoding="utf-8"), dir=path.parent, file=file)


def test_there_are_twenty_three_goldens():
    # M12 step 13 added four: LKP, CPA, MHV2 and PSRK; and M16 step 7 four, closed loops.
    assert len(goldens()) == 25


@pytest.mark.parametrize("path", goldens(), ids=lambda p: p.stem)
def test_every_golden_flowsheets_report_is_the_command_lines(path, tmp_path):
    file = path.relative_to(ROOT).as_posix()
    want = command(tmp_path / "out.json", "solve", file)
    with read(file) as fs:
        assert fs.solve(warm=False).json == want
    # Built from Python objects and named so, the same bytes (criterion 2).
    with built(path, file=file) as fs:
        assert fs.solve(warm=False).json == want


def test_a_study_is_the_command_lines_on_any_number_of_workers(tmp_path):
    file = "testdata/flowsheets/methanol_study.toml"
    want = command(tmp_path / "out.json", "study", file, "--workers", "1")
    with read(file) as fs:
        for workers in (1, 2, 4):
            assert fs.run_study(workers=workers).json == want, workers


def test_an_optimisation_is_the_command_lines(tmp_path):
    file = "testdata/flowsheets/series.toml"
    want = command(tmp_path / "out.json", "optimize", file, "best", "--workers", "1")
    with read(file) as fs:
        assert fs.run_optimize("best", workers=1).json == want
        assert fs.run_optimize("best", workers=3).json == want


def test_a_reconciliation_is_the_command_lines(tmp_path):
    file = "testdata/m13_reconcile/bypass.toml"
    want = command(tmp_path / "out.json", "reconcile", file, "wrong")
    with read(file) as fs:
        assert fs.run_reconcile("wrong").json == want


def test_a_run_through_time_is_the_command_lines(tmp_path):
    file = "testdata/m13_dynamic/separator.toml"
    want = command(tmp_path / "out.json", "dynamic", file, "step")
    with read(file) as fs:
        assert fs.run_dynamic("step").json == want


def test_a_fit_is_the_command_lines(tmp_path):
    file = "testdata/m8_fit/ethylene.toml"
    want = command(tmp_path / "out.json", "fit", file)
    # Through its text, named as the command line names it: byte for byte.
    # (A fit file isn't a flowsheet, so read_text, which loads one, refuses
    # it: reflux.fit runs it, through this.)
    from reflux.flowsheet import _fit
    path = ROOT / file
    assert _fit(path.read_text(encoding="utf-8"), str(path.parent), file, None, None).json == want
    # reflux.fit names the path it's given; the rest is the same.
    got = reflux.fit(path).report
    assert got["file"] == str(path)
    assert {**got, "file": file} == json.loads(want)


def test_a_failure_is_the_command_lines(tmp_path):
    # Criterion 3: a failure's report is the command line's, whether the
    # reader refuses the file or the solve fails, carried by the exception.
    # The files are written outside the tree, each named by its whole path.
    text = (FLOWSHEETS / "reference.toml").read_text(encoding="utf-8")
    cases = {
        "refused": (text.replace('outlet_T = "230 K"', 'outlet_T = "230 bar"'), reflux.LoadError),
        "unsolved": (text.replace('method = "wegstein"', 'method = "wegstein"\nmax_iterations = 2'),
                     reflux.SolveError),
    }
    for name, (changed, error) in cases.items():
        assert changed != text, name
        path = tmp_path / f"{name}.toml"
        path.write_text(changed, encoding="utf-8", newline="\n")
        want = command(tmp_path / f"{name}.json", "solve", str(path), status=1)
        with pytest.raises(error) as e:
            with reflux.read_text(changed, dir=FLOWSHEETS, file=str(path)) as fs:
                fs.solve()
        assert e.value.report == json.loads(want), name
        assert e.value.report["status"] != "solved", name


SCRIPT = ROOT / "python" / "examples" / "reference_flowsheet.py"


@pytest.fixture(scope="module")
def script(tmp_path_factory):
    """The exit script's namespace, run as a whole, its figure in a temporary
    directory."""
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


def unnamed(report):
    """A report's text with the file it names left out: a flowsheet built in
    Python names none, and the command line names the one it's given."""
    return re.sub(r'^  "file": .*,$', '  "file": "",', report, count=1, flags=re.M)


def test_the_exit_scripts_numbers_are_the_command_lines(script, tmp_path):
    # Criterion 11: its flowsheet, built from Python objects, is
    # reference.toml's, its cold solve `reflux solve`'s byte for byte.
    want = command(tmp_path / "solve.json", "solve", "testdata/flowsheets/reference.toml")
    assert unnamed(script["solution"].json) == unnamed(want)
    # Its sweep is `reflux study` on the same flowsheet with the sweep as a
    # [study.sweep] table, each T as its exact double in kelvins.
    fs = script["build"]()
    fs.study("sweep", vary=[{"key": "unit.cooler.outlet_T",
                             "values": [f"{t!r} K" for t in script["SWEEP_T"].tolist()]}],
             report=script["REPORT"])
    path = tmp_path / "swept.toml"
    path.write_text(fs.to_toml(), encoding="utf-8", newline="\n")
    want = command(tmp_path / "study.json", "study", str(path), "--workers", "1")
    assert unnamed(script["swept"].json) == unnamed(want)
    assert script["swept"].status == ["solved"] * 17
