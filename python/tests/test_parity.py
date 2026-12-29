"""The parity table's Python side (M14's D19): each action in
ui/parity.json that names a Python twin names a test in
test_command_line.py, which holds Python's answer to the command line's
`--json` byte for byte, as parity_test.v holds the service's. So the
service, the command line and Python answer an action with the same bytes,
and renaming or dropping that test without the table fails here."""

import json

import test_command_line
from support import ROOT


def actions():
    return json.loads((ROOT / "ui" / "parity.json").read_text(encoding="utf-8"))["actions"]


def test_each_python_twin_is_a_test_of_the_command_lines_bytes():
    named = [a for a in actions() if "python" in a]
    # Whatever a file has to run: Python runs each, as the service does.
    kinds = ["solve", "study", "optimize", "fit", "reconcile", "dynamic"]
    assert {a["method"] for a in named} == {f"reflux/{kind}" for kind in kinds}
    for a in named:
        test = getattr(test_command_line, a["python"], None)
        assert callable(test), f"{a['action']}: test_command_line.py has no {a['python']}"
        assert a["python"].startswith("test_"), a["python"]
