"""Phase envelopes, critical points and binary diagrams (M12 step 14), from
reflux_envelope, reflux_critical_points and reflux_binary_diagram: each the
JSON of `reflux envelope`'s report (docs/report-format.md), as NumPy arrays
in SI."""

import json
from dataclasses import dataclass

import numpy as np

from . import _native

__all__ = ["Azeotrope", "BinaryDiagram", "Branch", "CriticalPoint", "Envelope"]


def _frozen(values, shape=None, dtype=np.float64):
    a = np.array(values, dtype=dtype)
    if shape is not None:
        a = a.reshape(shape)
    a.flags.writeable = False
    return a


def _tp(d):
    return None if d is None else (d["t"], d["p"])


@dataclass(frozen=True)
class Envelope:
    """A composition's line of one vapour fraction, traced from a low
    pressure through its critical point and back: T (K) and P (Pa) at each
    point, the liquid's and vapour's mole fractions (one row a point, a
    column a compound; 0 for a compound z lacks), and whether each point is
    metastable (a third phase would split it). criticals are where its K
    pass through 1, (T, P) each; cricondenbar and cricondentherm (T, P), or
    None where the trace ended before them. ended says why it stopped, and
    complete whether it came back down to its start's P."""

    beta: float
    T: np.ndarray
    P: np.ndarray
    liquid: np.ndarray
    vapour: np.ndarray
    metastable: np.ndarray
    criticals: list
    cricondenbar: tuple
    cricondentherm: tuple
    ended: str
    complete: bool

    @classmethod
    def _from(cls, text, beta, nc):
        d = json.loads(text)
        pts = d["points"]
        return cls(beta,
                   _frozen([p["t"] for p in pts]),
                   _frozen([p["p"] for p in pts]),
                   _frozen([p["liquid"] for p in pts], (len(pts), nc)),
                   _frozen([p["vapour"] for p in pts], (len(pts), nc)),
                   _frozen([p["metastable"] for p in pts], dtype=bool),
                   [_tp(c) for c in d["criticals"]],
                   _tp(d["cricondenbar"]), _tp(d["cricondentherm"]),
                   d["ended"], d["complete"])


@dataclass(frozen=True)
class CriticalPoint:
    """A critical point of a composition, by Heidemann and Khalil's criteria:
    T (K), P (Pa), V (m³/mol), and whether it's stable (an unstable one has
    a phase of lower Gibbs energy at its T and P)."""

    T: float
    P: float
    V: float
    stable: bool


@dataclass(frozen=True)
class Branch:
    """One trace of a binary diagram, from a pure compound (`start`): the
    first compound's liquid and vapour mole fractions x and y, with T (K) and
    P (Pa), at each point. end is "pure", "critical", "split" or
    "no_answer", and ended says why in words."""

    start: str
    x: np.ndarray
    y: np.ndarray
    T: np.ndarray
    P: np.ndarray
    end: str
    ended: str


@dataclass(frozen=True)
class Azeotrope:
    """A binary's azeotrope: the first compound's mole fraction x, T (K), P
    (Pa), and whether it boils lowest (a maximum in P on a P–x–y)."""

    x: float
    T: float
    P: float
    minimum_boiling: bool


@dataclass(frozen=True)
class BinaryDiagram:
    """Two compounds' P–x–y diagram at a temperature (kind "pxy") or T–x–y at
    a pressure ("txy"), the fluid's other compounds absent: x and y are the
    first compound's (`components[0]`)."""

    components: tuple
    kind: str
    at: float
    branches: list
    azeotropes: list
    notes: list

    @classmethod
    def _from(cls, text):
        d = json.loads(text)
        branches = [Branch(b["from"],
                           _frozen([p["x"] for p in b["points"]]),
                           _frozen([p["y"] for p in b["points"]]),
                           _frozen([p["t"] for p in b["points"]]),
                           _frozen([p["p"] for p in b["points"]]),
                           b["end"], b["ended"]) for b in d["branches"]]
        azeotropes = [Azeotrope(a["x"], a["t"], a["p"], a["minimum_boiling"])
                      for a in d["azeotropes"]]
        return cls(tuple(d["components"]), d["kind"], d["at"], branches, azeotropes,
                   list(d["notes"]))


def _amounts(fluid, z):
    """z as the fluid's nc amounts, contiguous float64; a pure fluid needs
    none."""
    if z is None:
        if fluid.nc != 1:
            raise ValueError(f"z is needed: the fluid has {fluid.nc} compounds")
        z = [1.0]
    a = np.ascontiguousarray(z, dtype=np.float64)
    if a.shape != (fluid.nc,):
        raise ValueError(f"z has shape {a.shape}: one amount for each of the fluid's "
                         f"{fluid.nc} compounds")
    return a


def envelope(fluid, z, beta, p_start):
    """Fluid.envelope's work."""
    a = _amounts(fluid, z)
    text = _native.text_out(_native.lib.reflux_envelope, fluid.handle,
                            a.ctypes.data_as(_native.doubles_type), float(beta),
                            float(p_start))
    return Envelope._from(text, float(beta), fluid.nc)


def critical_points(fluid, z):
    """Fluid.critical_points' work."""
    a = _amounts(fluid, z)
    text = _native.text_out(_native.lib.reflux_critical_points, fluid.handle,
                            a.ctypes.data_as(_native.doubles_type))
    return [CriticalPoint(c["t"], c["p"], c["v"], c["stable"])
            for c in json.loads(text)["critical_points"]]


def binary_diagram(fluid, a, b, T, P):
    """Fluid.binary_diagram's work."""
    if (T is None) == (P is None):
        raise ValueError("give T for a P–x–y diagram or P for a T–x–y, not both or neither")
    kind, at = (_native.PXY, T) if T is not None else (_native.TXY, P)
    text = _native.text_out(_native.lib.reflux_binary_diagram, fluid.handle, fluid.index(a),
                            fluid.index(b), kind, float(at))
    return BinaryDiagram._from(text)
