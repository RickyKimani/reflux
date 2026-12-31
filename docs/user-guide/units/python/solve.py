# Solves the example with its unit, and writes its report beside it.
import os
import pathlib
import sys

here = pathlib.Path(__file__).parent
sys.path.insert(0, str(here))
os.chdir(here)  # so that the report names the flowsheet as python.toml, not by where it is here

import reflux
from membrane import Membrane

with reflux.read("python.toml", units=[Membrane]) as flowsheet:
    solution = flowsheet.solve()
    (here / "results").mkdir(exist_ok=True)
    (here / "results" / "base.json").write_bytes(solution.json.encode())
