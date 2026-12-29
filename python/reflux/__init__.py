"""reflux from Python (M10a): thermodynamics and flashes on NumPy arrays,
through reflux's C API, capi/reflux.h. Units are SI throughout: K, Pa, mol, J.

    import reflux
    db = reflux.Database()
    fl = db.fluid("PR", ["methane", "n-butane"])
    pr = fl.props(T=300.0, P=[1e5, 10e5, 50e5], z=[0.3, 0.7])
    pr.h, pr.status

It has component data, fluids, properties, vapour pressures, stability
and every flash: PT, PH, PS, TV, UV and the vapour-fraction flashes, with
bubble and dew points (docs/m10a-plan.md). And flowsheets (M10b,
docs/m10b-plan.md): read from a file or built here, solved cold or warm,
their inputs changed by key, their studies, optimisations and fits run,
and units written in Python (reflux.Unit) solved inside them:

    fs = reflux.read("testdata/flowsheets/reference.toml")
    sol = fs.solve()
    sol.streams["gas"].T, sol.to_dataframe()
"""

import ctypes

from ._native import (ABI_VERSION, BadArgument, BadHandle, Busy, DataError, FlowsheetError,
                      NotFound, RefluxError, check, lib)
from .database import Database, data_root
from .envelopes import Azeotrope, BinaryDiagram, Branch, CriticalPoint, Envelope
from .flowsheet import Flowsheet, LoadError, SolveError, fit, read, read_text
from .fluid import Fluid
from .points import (FlashResult, Phase, PhaseView, Properties, Saturation, Stability,
                     Status, Transport)
from .results import (Derivatives, DynamicResult, FitResult, Input, OptimizeResult, PhaseArrays,
                      ReconcileResult, Solution, Stream, Streams, StudyResult)
from .units import Inlet, InletPhase, Outcome, Outlet, Unit

__all__ = ["ABI_VERSION", "Azeotrope", "BadArgument", "BadHandle", "BinaryDiagram", "Branch",
           "Busy", "CriticalPoint", "DataError", "Database", "Derivatives", "DynamicResult",
           "Envelope", "FitResult", "FlashResult", "Flowsheet", "FlowsheetError", "Fluid", "Inlet",
           "InletPhase", "Input", "LoadError", "NotFound", "OptimizeResult", "Outcome", "Outlet",
           "Phase", "PhaseArrays", "PhaseView", "Properties", "ReconcileResult", "RefluxError",
           "Saturation",
           "Solution", "SolveError", "Stability", "Status", "Stream", "Streams", "StudyResult",
           "Transport", "Unit", "abi_version", "collect", "data_root", "fit", "read",
           "read_text", "version"]


def abi_version():
    """The library's ABI version, which this package checked when it loaded it."""
    return lib.reflux_abi_version()


def version():
    """reflux's version, v.mod's, such as "0.1.0"."""
    buf = ctypes.create_string_buffer(64)
    check(lib.reflux_version(buf, len(buf)), None)
    return buf.value.decode("utf-8")


def collect():
    """Run a full garbage collection in the library, and return the bytes live
    after it: what the library holds, for watching memory over many calls. Not
    its heap's size, which the collector grows in large steps and never gives
    back (it was that before 0.4.0)."""
    live = ctypes.c_int64()
    check(lib.reflux_collect(ctypes.byref(live)), None)
    return live.value


__version__ = version()
