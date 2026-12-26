"""try.py is the wheel tried where it was installed (M15's criterion 8): run by the
Python of a fresh environment, on a machine with no V, gcc or repository, by
try.sh or try.ps1.

    python try.py reference.toml by-the-command-line.json

It solves the reference flowsheet on the wheel's own data, and holds its report
to the command line's, byte for byte.
"""

import os
import pathlib
import sys

import reflux

flowsheet, theirs = sys.argv[1:]
package = pathlib.Path(reflux.__file__).parent
print(f"reflux {reflux.version()} on Python {sys.version.split()[0]}, in {package}")
assert "REFLUX_DATA" not in os.environ and "REFLUX_LIB" not in os.environ
assert pathlib.Path(reflux.data_root()) == package / "data", reflux.data_root()

# A flowsheet's compounds, and everything else a data root holds: ChemSep's
# banks, the UNIFAC tables, and the equations of state's parameters.
sol = reflux.read(flowsheet).solve()
with open(theirs, encoding="utf-8", newline="") as f:
    assert sol.json == f.read(), "the command line's report is another"
db = reflux.Database()
for model, compounds in {"PR": ["methane", "n-butane"], "NRTL": ["ethanol", "water"],
                         "UNIFAC": ["ethanol", "water"], "PC-SAFT": ["methane", "n-hexane"],
                         "PSRK": ["methanol", "water"], "IAPWS-95": ["water"]}.items():
    r = db.fluid(model, compounds).flash_pt(330.0, 1e5, [1.0 / len(compounds)] * len(compounds))
    assert r.ok.all(), f"{model}: {r.reason(0)}"
print("the wheel solved the reference flowsheet as the command line does, on its own data")
