"""Units written in Python (M10b's D8): a flowsheet's `type = "python"`
unit (file format 7) names a class registered with the flowsheet, and
reflux calls its calculate with the unit's inlets and parameters, flashes
the outlets it gives, and checks the unit's balances as any unit's.

    class Cooler(reflux.Unit):
        def calculate(self, inlets, T):
            feed = inlets[0]
            return reflux.Outlet(feed.molar_flows, T=T, P=feed.P)

    fs = reflux.read("plant.toml", units=[Cooler])

with the file's unit

    [unit.cooler]
    type = "python"
    class = "Cooler"
    in = "mixed"
    out = "cold"
    parameters = { T = "230 K" }

The library calls one function, a ctypes callback into this module, which
finds the class by the context it was registered with (reflux.h's
reflux_unit_fn). Nothing it raises escapes: an exception is the unit's
failure with its traceback, never a crash.
"""

import ctypes
import itertools
import math
import threading
import traceback

import numpy as np

from . import _native

__all__ = ["Inlet", "InletPhase", "Outcome", "Outlet", "Unit"]

# A stream's phases in the places reflux_flash writes them (REFLUX_PHASES),
# by the report's labels.
PLACES = ("liquid", "vapour", "liquid2")


class Unit:
    """A unit operation written in Python. Subclass it and write calculate,
    register the class with a flowsheet (units=[MyUnit]), and a file's unit
    of type "python" with class = "MyUnit" is one of it.

    An instance is made for each unit of the class, by name (self.name),
    the first time it's calculated. A solve calls it many times, a study
    from several threads (one at a time, as Python runs), so calculate
    should give the same outlets for the same inlets and keep nothing from
    one call to the next: what it needs is in its inlets and parameters.
    """

    def __init__(self, name):
        self.name = name

    def calculate(self, inlets, **parameters):
        """The unit's work: given its inlets, an Inlet each in the order of
        its ports, and its file's parameters as keywords, each in SI (a
        number, or a quantity with its unit, "230 K", read in SI: 230.0),
        return its outlets in the order of its ports: an Outlet each (one
        Outlet for one port), or an Outcome with its duty and warnings."""
        raise NotImplementedError(f"{type(self).__name__} has no calculate")


class InletPhase:
    """One phase of an inlet: its fraction of the inlet's moles, and per mole
    of it, V (m³/mol), H (J/mol) and S (J/(mol·K)), and its mole_fractions."""

    __slots__ = ("label", "fraction", "V", "H", "S", "mole_fractions")

    def __init__(self, label, values, x):
        self.label = label
        self.fraction, self.V, self.H, self.S = (float(v) for v in values)
        self.mole_fractions = x

    def __repr__(self):
        return f"InletPhase({self.label!r}, fraction={self.fraction!r})"


class Inlet:
    """An inlet as calculate is given it, SI throughout: molar_flows (mol/s,
    an array by compound) and F, their sum; T, P, vapour_fraction, and H, S
    and V per mole; mole_fractions, the whole's; and phases, an InletPhase by
    label ("liquid", "vapour", "liquid2") for each it has."""

    __slots__ = ("molar_flows", "T", "P", "vapour_fraction", "H", "S", "V", "phases")

    def __init__(self, row, nc):
        self.molar_flows = row[:nc]
        self.vapour_fraction, self.T, self.P, self.H, self.S, self.V = \
            (float(v) for v in row[nc:nc + 6])
        self.phases = {}
        at = nc + 6
        for label in PLACES:
            values, x = row[at:at + 4], row[at + 4:at + 4 + nc]
            at += 4 + nc
            if not math.isnan(values[0]):
                self.phases[label] = InletPhase(label, values, x)

    @property
    def F(self):
        """The molar flow, mol/s: the flows summed in order, as reflux sums
        them, so that H + Q/F is a heater's own outlet H to the bit (NumPy's
        sum and Python's own add in other orders)."""
        total = 0.0
        for x in self.molar_flows.tolist():
            total += x
        return total

    @property
    def mole_fractions(self):
        """The whole's composition: its flows over F."""
        return self.molar_flows / self.F

    def __repr__(self):
        return f"Inlet(T={self.T!r}, P={self.P!r}, F={self.F!r})"


class Outlet:
    """An outlet as calculate gives it: its molar_flows (mol/s, by compound)
    and its state, T and P, or P and molar H (J/mol, on the fluid's basis,
    as an inlet's H). reflux flashes it: on an inlet's composition where its
    flows are that inlet's, bit for bit, as the built-in units do."""

    __slots__ = ("molar_flows", "T", "P", "H")

    def __init__(self, molar_flows, *, P, T=None, H=None):
        if (T is None) == (H is None):
            raise TypeError("an outlet is given by T and P, or by P and H: one of T and H")
        self.molar_flows = np.array(molar_flows, dtype=np.float64)
        if self.molar_flows.ndim != 1:
            raise ValueError(f"molar_flows should be one value per compound, not an array of "
                             f"shape {self.molar_flows.shape}")
        self.P = float(P)
        self.T = None if T is None else float(T)
        self.H = None if H is None else float(H)

    def __repr__(self):
        state = f"T={self.T!r}" if self.H is None else f"H={self.H!r}"
        return f"Outlet({state}, P={self.P!r})"


class Outcome:
    """What calculate may return to say more than its outlets: duty, the heat
    into the unit (W), None for the energy balance's (ΣF·H out less ΣF·H in,
    which a duty given is checked against); and warnings, what its results
    should be read with, each a line of the unit's warnings in the report."""

    __slots__ = ("outlets", "duty", "warnings")

    def __init__(self, outlets, *, duty=None, warnings=()):
        self.outlets = outlets
        self.duty = None if duty is None else float(duty)
        if isinstance(warnings, str):
            warnings = [warnings]
        self.warnings = [str(w) for w in warnings]


# ---- The registry the library calls back into ----------------------------------

class _Binding:
    """A class registered with one load: its instances by unit name."""

    def __init__(self, cls):
        self.cls = cls
        self.instances = {}
        self.lock = threading.Lock()

    def instance(self, name):
        with self.lock:
            unit = self.instances.get(name)
            if unit is None:
                unit = self.instances[name] = self.cls(name)
            return unit


_contexts = {}
_ids = itertools.count(1)
_lock = threading.Lock()


def classes(units):
    """A flowsheet's units as {name: class}: a list of Unit subclasses, by
    their __name__, or a dict of them by the name a file gives."""
    if units is None:
        return {}
    if isinstance(units, dict):
        named = dict(units)
    elif isinstance(units, type):
        named = {units.__name__: units}
    else:
        named = {cls.__name__ if isinstance(cls, type) else repr(cls): cls for cls in units}
    for name, cls in named.items():
        if not isinstance(name, str) or not name:
            raise TypeError(f"a unit's class is named by a non-empty str, not {name!r}")
        if not (isinstance(cls, type) and issubclass(cls, Unit)):
            raise TypeError(f"{name}: a python unit's class should subclass reflux.Unit, "
                            f"not be {cls!r}")
    return named


def register(named):
    """Register a load's classes: their names, contexts and the callback, as
    reflux_flowsheet_load takes them, and the contexts to release after."""
    with _lock:
        ids = [next(_ids) for _ in named]
        for k, cls in zip(ids, named.values()):
            _contexts[k] = _Binding(cls)
    names, n = _native.texts_in(list(named), "units")
    return UNIT_FN_POINTER, names, (ctypes.c_int64 * n)(*ids), n, ids


def release(ids):
    """Forget a freed flowsheet's contexts: the library calls them no more."""
    with _lock:
        for k in ids:
            _contexts.pop(k, None)


def _write(text, size, message):
    """Put a message in the library's buffer, cut at a character to fit."""
    if not text or size <= 0:
        return
    data = message.encode("utf-8", "replace")[:size - 1]
    data = data.decode("utf-8", "ignore").encode("utf-8")
    ctypes.memmove(text, data, len(data))
    ctypes.memset(text + len(data), 0, 1)


def _outcome(result, n_out, nc):
    """calculate's answer as outlets, duty and warnings, each checked."""
    duty, warnings = None, []
    if isinstance(result, Outcome):
        result, duty, warnings = result.outlets, result.duty, result.warnings
    if isinstance(result, Outlet):
        outlets = [result]
    elif isinstance(result, (list, tuple)):
        outlets = list(result)
    else:
        what = "None" if result is None else f"a {type(result).__name__}"
        raise TypeError(f"calculate returned {what}: it should return its outlets, a "
                        "reflux.Outlet each, or a reflux.Outcome")
    if len(outlets) != n_out:
        ports = "port" if n_out == 1 else "ports"
        raise ValueError(f"calculate gave {len(outlets)} outlets, for the unit's {n_out} outlet "
                         f"{ports}")
    for j, o in enumerate(outlets):
        if not isinstance(o, Outlet):
            raise TypeError(f"outlet {j} is a {type(o).__name__}, not a reflux.Outlet")
        if len(o.molar_flows) != nc:
            raise ValueError(f"outlet {j} has {len(o.molar_flows)} molar flows, for {nc} "
                             "compounds")
    return outlets, duty, warnings


class _Raised(Exception):
    """calculate's own exception, as its traceback from calculate down."""

    def __init__(self, message):
        super().__init__(message)
        self.message = message


def _call(obj, given, kw):
    """obj.calculate(given, **kw), an exception it raises (a KeyboardInterrupt
    too) as its traceback from calculate's frame: the user's code, not this
    package's."""
    try:
        return obj.calculate(given, **kw)
    except BaseException as e:  # noqa: BLE001
        tb = e.__traceback__.tb_next if e.__traceback__ is not None else None
        raise _Raised("".join(traceback.format_exception(type(e), e, tb)).rstrip()) from None


def _dispatch(context, unit, nc, n_in, inlets, n_params, names, params, n_out, outlets, specs,
              duty, text, text_len):
    """reflux_unit_fn: find the class, call its calculate, write its outlets.
    It returns 0, or 1 with the reason in text: calculate's traceback, or
    what's wrong with what it returned, a line. Nothing escapes it."""
    try:
        binding = _contexts[context]
        obj = binding.instance(unit.decode("utf-8"))
        row = nc + len(_native.FLASH_VALUES) + _native.PHASES * (len(_native.PHASE_VALUES) + nc)
        a = np.ctypeslib.as_array(inlets, shape=(n_in * row,)).copy() if n_in > 0 else \
            np.zeros(0)
        given = [Inlet(a[k * row:(k + 1) * row], nc) for k in range(n_in)]
        kw = {names[k].decode("utf-8"): params[k] for k in range(n_params)}
        result = _call(obj, given, kw)
        outs, q, warnings = _outcome(result, n_out, nc)
        o = np.ctypeslib.as_array(outlets, shape=(n_out * (nc + 2),))
        for j, out in enumerate(outs):
            base = j * (nc + 2)
            o[base:base + nc] = out.molar_flows
            if out.H is None:
                o[base + nc], o[base + nc + 1] = out.T, out.P
                specs[j] = _native.FLASHES["pt"]
            else:
                o[base + nc], o[base + nc + 1] = out.P, out.H
                specs[j] = _native.FLASHES["ph"]
        duty[0] = math.nan if q is None else q
        _write(text, text_len, "\n".join(warnings))
        return 0
    except BaseException as e:  # noqa: BLE001: nothing may cross into the library
        try:
            if isinstance(e, _Raised):
                message = e.message
            else:
                message = "".join(traceback.format_exception_only(type(e), e)).rstrip()
            _write(text, text_len, message)
        except BaseException:  # noqa: BLE001
            pass
        return 1


UNIT_FN_POINTER = _native.UNIT_FN(_dispatch)
