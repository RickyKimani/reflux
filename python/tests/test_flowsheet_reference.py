"""Flowsheets through the library against the V API, bit for bit (M10b's
D10, criteria 2, 5 and 6): every golden flowsheet's report, a study's on any
number of workers, an optimisation's and a fit's, byte for byte as
tools/capi_reference.v writes them with the library's compiler and flags.
Run through `v run tools/python.vsh test`, which sets REFLUX_REFERENCE;
without it, these tests are skipped."""

import json
import os

import pytest

import reflux
from support import ROOT

PATH = os.environ.get("REFLUX_REFERENCE")
pytestmark = pytest.mark.skipif(not PATH, reason="tools/python.vsh test writes the V reference")


@pytest.fixture(scope="module")
def reference():
    with open(PATH, encoding="utf-8") as f:
        return json.load(f)["flowsheets"]


def read(file):
    path = ROOT / file
    return reflux.read_text(path.read_text(encoding="utf-8"), dir=path.parent, file=file)


def test_every_golden_flowsheets_report_is_the_v_apis(reference):
    assert len(reference["reports"]) == 15
    for file, want in reference["reports"].items():
        fs = read(file)
        assert fs.solve(warm=False).json == want, file
        # Built in Python, the same but for the file's name.
        fs.close()


def test_a_study_is_the_v_apis_on_any_number_of_workers(reference):
    fs = read("testdata/flowsheets/methanol_study.toml")
    for workers in (1, 2, 4):
        assert fs.run_study(workers=workers).json == reference["study"], workers


def test_an_optimisation_and_a_fit_are_the_v_apis(reference):
    fs = read("testdata/flowsheets/series.toml")
    assert fs.run_optimize("best", workers=1).json == reference["optimize"]
    assert fs.run_optimize("best", workers=3).json == reference["optimize"]
    path = ROOT / "testdata" / "m8_fit" / "ethylene.toml"
    got = reflux.fit(path)
    assert got.report["file"] == str(path)
    want = json.loads(reference["fit"])
    want["file"] = str(path)
    assert got.report == want
    # Through its text, named as the reference names it: byte for byte.
    from reflux.flowsheet import _fit
    assert _fit(path.read_text(encoding="utf-8"), str(path.parent), "testdata/m8_fit/ethylene.toml",
                None, None).json == reference["fit"]
