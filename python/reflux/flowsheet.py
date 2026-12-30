"""Flowsheets from Python (M10b): read from a file or built here, solved
cold or warm, their inputs changed by key, and their studies, optimisations,
fits, reconciliations and runs through time run, all inside the library. A
flowsheet crosses as a flowsheet
file's text (docs/flowsheet-format.md), read by the file's own reader, and
its results as the command line's reports (docs/report-format.md), so a
script and the command line give the same numbers (D2).

    fs = reflux.read("testdata/flowsheets/reference.toml")
    sol = fs.solve()
    sol.streams["gas"].T, sol.streams.molar_flows

    fs = reflux.Flowsheet(["methane", "n-butane"], model="PR")
    fs.feed("feed", T="300 K", P="30 bar", flow="100 mol/s",
            mole_fractions={"methane": 0.7, "n-butane": 0.3})
    fs.add("heater", "cooler", in_="feed", out="cold", outlet_T="230 K")
    fs.solve()
"""

import ctypes
import json
import math
import numbers
import os
import re
import weakref

import numpy as np

from . import _native, units as _units
from .database import handle_of
from .results import (Derivatives, DynamicResult, FitResult, Input, OptimizeResult,
                      ReconcileResult, Solution, Streams, StudyResult)

__all__ = ["FORMAT", "Flowsheet", "LoadError", "SolveError", "fit", "read", "read_text"]

# The format a Flowsheet writes (D11): format 6's tables and the `python`
# unit (M10b step 7), format 8's equations of state and mixing rules (M12
# step 14), format 10's Newton's method, reconciliations, vessels,
# controllers and runs (M13 step 16), and format 11's closed loops (M16).
FORMAT = 11


class LoadError(_native.FlowsheetError):
    """A flowsheet the file's reader refused: report is its failure report,
    and kind, line, key and reason say where and why."""


class SolveError(_native.FlowsheetError):
    """A solve that failed: report is its failure report, with how far the
    tears got, and kind, unit and reason say why."""


def _code_error(code, reason, report, cls=_native.FlowsheetError):
    """The error a call's code stands for, its report with it."""
    if code == _native.FLOWSHEET_ERROR:
        return cls(code, reason, json.loads(report) if report else None)
    return _native._ERRORS.get(code, _native.RefluxError)(code, reason or
                                                          f"reflux failed with code {code}")


def read(path, *, database=None, units=None):
    """A flowsheet from its file, loaded now: LoadError if its reader refuses
    it. Its data directories are relative to the file's, and its reports
    give its path as the command line's do. database is a Database for its
    compounds, or None for the data root's. units are the classes its
    `python` units name: a list of reflux.Unit subclasses, by their names,
    or a dict of them by the names its file gives."""
    path = os.fspath(path)
    with open(path, "rb") as f:
        text = f.read().decode("utf-8")
    return read_text(text, dir=os.path.dirname(path), file=path, database=database, units=units)


def read_text(text, *, dir=None, file=None, database=None, units=None):
    """A flowsheet from a file's text, loaded now: its data directories
    relative to dir (the working directory if None), file the name its
    reports give it, units the classes its `python` units name."""
    fs = Flowsheet.__new__(Flowsheet)
    fs._init(dir=dir, file=file, database=database, units=units)
    fs._source = _native.text_in(text, "text").decode("utf-8")
    fs._load()
    return fs


def fit(path, name=None, *, database=None):
    """Run a file's fit, named name or its only one (M8's [fit.NAME]), and
    return its FitResult: `reflux fit --json`'s report. LoadError if the
    file's reader refuses it."""
    path = os.fspath(path)
    with open(path, "rb") as f:
        text = f.read().decode("utf-8")
    return _fit(text, os.path.dirname(path), path, name, database)


def _fit(text, dir, file, name, database):
    code, out, reason = _native.text_or_failure(
        _native.lib.reflux_fit, handle_of(database), _native.text_in(text, "text"),
        _native.text_in(dir or "", "dir"), _native.text_in(file or "", "file"),
        _native.text_in(name or "", "name"))
    if code != _native.OK:
        raise _code_error(code, reason, out, LoadError)
    return FitResult(out)


# ---- Writing a file's text ---------------------------------------------------

_BARE = re.compile(r"^[A-Za-z0-9_-]+$")


def _key(k):
    """A key as TOML: bare if it can be, else a quoted string."""
    k = str(k)
    return k if _BARE.match(k) else _string(k)


def _string(s):
    """Text as a TOML basic string, a control character as its escape."""
    out = []
    for ch in s:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch in "\b\t\n\f\r":
            out.append({"\b": "\\b", "\t": "\\t", "\n": "\\n", "\f": "\\f", "\r": "\\r"}[ch])
        elif ord(ch) < 0x20 or ord(ch) == 0x7f:
            out.append(f"\\u{ord(ch):04x}")
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


def _value(v, where):
    """A value as TOML: a number (in SI) or a string (with its unit, as the
    file takes it), a bool, a list, or a dict as an inline table."""
    if isinstance(v, (bool, np.bool_)):
        return "true" if v else "false"
    if isinstance(v, numbers.Integral):
        return str(int(v))
    if isinstance(v, numbers.Real):
        x = float(v)
        if math.isnan(x):
            return "nan"
        if math.isinf(x):
            return "inf" if x > 0 else "-inf"
        return repr(x)
    if isinstance(v, str):
        return _string(v)
    if isinstance(v, dict):
        if not v:
            return "{}"
        return "{ " + ", ".join(f"{_key(k)} = {_value(x, f'{where}.{k}')}" for k, x in v.items()) + " }"
    if isinstance(v, (list, tuple, np.ndarray)):
        return "[" + ", ".join(_value(x, f"{where}[{i}]") for i, x in enumerate(v)) + "]"
    raise TypeError(f"{where}: a {type(v).__name__} isn't a number, a string, a bool, a list or a dict")


def _keys(mapping, kwargs, where):
    """A table's keys: a dict's, then keywords', a keyword's trailing _ dropped
    so that Python's own words can be keys (in_ for in, from_ for from)."""
    out = dict(mapping or {})
    for k, v in kwargs.items():
        out[k[:-1] if k.endswith("_") else k] = v
    for k in out:
        if not isinstance(k, str) or not k:
            raise TypeError(f"{where}: a key should be a non-empty str, not {k!r}")
    return out


# The tables, in the order to_toml writes them: those a file has one of, then
# those it has by name (Loaded.write's order).
_SINGLE = ("components", "model", "transport", "solver", "definitions")
_NAMED = ("cut", "assay", "feed", "loop", "estimate", "unit", "site", "reaction", "spec", "study", "optimize",
          "fit", "reconcile", "controller", "dynamic")
# The layout's tables, [diagram.unit.NAME] and [diagram.stream.NAME] (format 9,
# M14's D6), written last, as Loaded.write puts them.
_LAYOUT = ("unit", "stream")


class Flowsheet:
    """A flowsheet, read from a file (reflux.read) or built here (D3):

        fs = reflux.Flowsheet(["methane", "ethane"], model="PR")
        fs.feed("feed", T="300 K", P="30 bar", flow="100 mol/s",
                mole_fractions={"methane": 0.9, "ethane": 0.1})
        fs.add("valve", "letdown", in_="feed", out="low", outlet_P="5 bar")

    Each table of the file has a method, and each keyword is the file's own
    key, its value a number in SI or a string with its unit ("320 K"), as
    the file takes it; a key that's Python's own word takes a trailing _
    (in_, from_), and a dict before the keywords gives any key. to_toml() is
    the file's text, and the file's reader checks it when the flowsheet is
    first solved, or read: docs/flowsheet-format.md is this API's reference.

    A unit written in Python is a `python` unit whose class is registered
    with the flowsheet: units=[Cooler] here or in reflux.read, or
    register(Cooler), or the class itself as add("python", ..., class_=Cooler).

    Solved, it holds its last two solutions, so a solve after set() starts
    warm from them unless asked to be cold (D4). Close it with close(), or use
    it in a `with` block; otherwise it's freed when it's garbage. One thread
    uses it at a time.
    """

    def __init__(self, components=None, model=None, *, data=None, solver=None, dir=None,
                 file=None, database=None, format=FORMAT, units=None):
        self._init(dir=dir, file=file, database=database, units=units)
        self._format = format
        self._tables = {}
        if components is not None:
            if isinstance(components, str):
                raise TypeError("components should be a list of compounds, not one str")
            self.table("components", None, names=list(components),
                       **({"data": list(data)} if data is not None else {}))
        if model is not None:
            if isinstance(model, str):
                self.model(equation=model)
            else:
                self.model(model)
        if solver is not None:
            self.solver(solver)

    def _init(self, *, dir, file, database, units=None):
        self.dir = os.fspath(dir) if dir is not None else os.getcwd()
        self.file = os.fspath(file) if file is not None else ""
        self.database = database
        self.units = _units.classes(units)
        self._source = None  # a read flowsheet's text
        self._tables = None
        self._handle = None
        self._finalizer = None
        self._layout = None  # (handle, the stream table's layout), once asked for
        self._set = False  # inputs set since it was loaded

    # ---- Building ---------------------------------------------------------

    def table(self, kind, name=None, mapping=None, /, **keys):
        """Add or extend a table: [kind] for name None, else [kind.name]. The
        other methods are this for each kind the format has."""
        if self._tables is None:
            raise TypeError("a flowsheet read from a file has its file's tables: change its "
                            "inputs with set(), or build one with reflux.Flowsheet")
        where = kind if name is None else f"{kind}.{name}"
        values = _keys(mapping, keys, where)
        if kind not in _SINGLE + _NAMED:
            raise ValueError(f"no table {kind!r}: the format has "
                             f"{', '.join(_SINGLE + _NAMED)}")
        if name is None:
            if kind in _NAMED:
                raise ValueError(f"[{kind}.NAME] tables need a name")
            self._tables.setdefault(kind, {}).update(values)
        else:
            if kind in ("components", "transport", "solver", "definitions"):
                raise ValueError(f"[{kind}] has no named tables")
            self._tables.setdefault(kind, {}).setdefault(str(name), {}).update(values)
        self._changed()
        return self

    def model(self, name=None, mapping=None, /, **keys):
        """[model], the flowsheet's fluid, or [model.NAME] for a name: a model
        of its own that a unit takes by name (format 6)."""
        if isinstance(name, dict):
            name, mapping = None, name
        return self.table("model", name, mapping, **keys)

    def solver(self, mapping=None, /, **keys):
        """[solver]: the method, tolerance, passes and tears."""
        return self.table("solver", None, mapping, **keys)

    def transport(self, mapping=None, /, **keys):
        """[transport]: liquid pairs' Grunberg–Nissan G (format 5)."""
        return self.table("transport", None, mapping, **keys)

    def definitions(self, mapping=None, /, **keys):
        """[definitions]: named expressions the reactions use (format 2)."""
        return self.table("definitions", None, mapping, **keys)

    def cut(self, name, mapping=None, /, **keys):
        """[cut.NAME]: a petroleum cut, by where it boils and how dense it is
        (format 11). It's a component by its name, listed among them."""
        return self.table("cut", name, mapping, **keys)

    def assay(self, name, mapping=None, /, **keys):
        """[assay.NAME]: a distillation curve cut up (format 11). Its name,
        listed among the components, stands for all of its cuts."""
        return self.table("assay", name, mapping, **keys)

    def feed(self, name, mapping=None, /, **keys):
        """[feed.NAME]: a feed stream."""
        return self.table("feed", name, mapping, **keys)

    def loop(self, name, mapping=None, /, **keys):
        """[loop.NAME]: what goes round a closed loop, at one of its streams
        (format 11)."""
        return self.table("loop", name, mapping, **keys)

    def estimate(self, name, mapping=None, /, **keys):
        """[estimate.NAME]: a torn stream's first values."""
        return self.table("estimate", name, mapping, **keys)

    def add(self, kind, name, mapping=None, /, **keys):
        """[unit.NAME] of type kind: "mixer", "heater", "flash_drum",
        "pfr", "column", … with its ports (in_, out, …) and specification. A
        "python" unit's class_ may be the class itself, which is registered."""
        cls = keys.get("class_")
        if kind == "python" and isinstance(cls, type):
            self.register(cls)
            keys["class_"] = cls.__name__
        return self.table("unit", name, mapping, type=kind, **keys)

    def register(self, *units, **named):
        """Register the classes `python` units name: reflux.Unit subclasses,
        by their names, or by keyword the names a file gives. A registered
        name is replaced. The flowsheet loads again, cold, when next used."""
        added = _units.classes(list(units))
        added.update(_units.classes(named))
        self.units.update(added)
        self._changed()
        return self

    def site(self, name, mapping=None, /, **keys):
        """[site.NAME]: a catalyst site's adsorption terms (format 2)."""
        return self.table("site", name, mapping, **keys)

    def reaction(self, name, mapping=None, /, **keys):
        """[reaction.NAME]: a reaction, its equation and its rate (format 2)."""
        return self.table("reaction", name, mapping, **keys)

    def spec(self, name, mapping=None, /, **keys):
        """[spec.NAME]: an input varied until an equation holds (format 3)."""
        return self.table("spec", name, mapping, **keys)

    def study(self, name, mapping=None, /, **keys):
        """[study.NAME]: a study the file holds, which run_study runs (format 3).
        sweep runs one without adding it."""
        return self.table("study", name, mapping, **keys)

    def optimize(self, name, mapping=None, /, **keys):
        """[optimize.NAME]: an optimisation the file holds, which run_optimize
        runs (format 3)."""
        return self.table("optimize", name, mapping, **keys)

    def fit(self, name, mapping=None, /, **keys):
        """[fit.NAME]: a fit, which run_fit runs. A file with fits is a fit file
        (format 3, or 4 or 5 for an activity model), not a flowsheet: the
        flowsheet's reader refuses [fit.NAME], so such a builder is run_fit's
        alone, built with format=3."""
        return self.table("fit", name, mapping, **keys)

    def reconcile(self, name, mapping=None, /, **keys):
        """[reconcile.NAME]: a reconciliation the file holds, which
        run_reconcile runs (format 10)."""
        return self.table("reconcile", name, mapping, **keys)

    def controller(self, name, mapping=None, /, **keys):
        """[controller.NAME]: a controller, which works in a run through time
        (format 10)."""
        return self.table("controller", name, mapping, **keys)

    def dynamic(self, name, mapping=None, /, **keys):
        """[dynamic.NAME]: a run through time the file holds, which run_dynamic
        runs (format 10)."""
        return self.table("dynamic", name, mapping, **keys)

    def diagram(self, kind, name, mapping=None, /, **keys):
        """[diagram.unit.NAME] or [diagram.stream.NAME]: where the application
        draws a unit (at, its top left cell [x, y]; flip) or a stream (bends,
        [[x, y], ...]; at, a feed's start or a product's end), in the grid's
        cells (format 9, M14's D6)."""
        if self._tables is None:
            raise TypeError("a flowsheet read from a file has its file's tables: change its "
                            "inputs with set(), or build one with reflux.Flowsheet")
        if kind not in _LAYOUT:
            raise ValueError(f"no table [diagram.{kind}.NAME]: the layout has "
                             f"{', '.join(_LAYOUT)}")
        values = _keys(mapping, keys, f"diagram.{kind}.{name}")
        self._tables.setdefault("diagram", {}).setdefault(kind, {}).setdefault(str(name), {}).update(values)
        self._changed()
        return self

    def _changed(self):
        """A change to the structure: what's loaded is the old flowsheet, so
        the next call loads the new one, and solves it cold."""
        self.close()

    def to_toml(self):
        """The flowsheet as a file's text. A flowsheet read from a file is its
        text as read, unless inputs were set since, when it's written again
        with them (its comments gone)."""
        if self._tables is None:
            if self._set:
                return _native.text_out(_native.lib.reflux_flowsheet_text, self.handle)
            return self._source
        if self._set:
            return _native.text_out(_native.lib.reflux_flowsheet_text, self.handle)
        lines = [f"format = {int(self._format)}"]
        for kind in _SINGLE:
            if kind in self._tables:
                lines.append(f"\n[{kind}]")
                for k, v in self._tables[kind].items():
                    lines.append(f"{_key(k)} = {_value(v, f'{kind}.{k}')}")
        for kind in _NAMED:
            for name, table in self._tables.get(kind, {}).items():
                lines.append(f"\n[{kind}.{_key(name)}]")
                for k, v in table.items():
                    lines.append(f"{_key(k)} = {_value(v, f'{kind}.{name}.{k}')}")
        for kind in _LAYOUT:
            for name, table in self._tables.get("diagram", {}).get(kind, {}).items():
                lines.append(f"\n[diagram.{kind}.{_key(name)}]")
                for k, v in table.items():
                    lines.append(f"{_key(k)} = {_value(v, f'diagram.{kind}.{name}.{k}')}")
        return "\n".join(lines) + "\n"

    # ---- Loading ------------------------------------------------------------

    def _load(self):
        text = self.to_toml() if self._tables is not None else self._source
        handle = ctypes.c_int64()
        fn, names, contexts, n, ids = _units.register(self.units)
        code, report, reason = _native.text_or_failure(
            lambda *rest: _native.lib.reflux_flowsheet_load(
                handle_of(self.database), _native.text_in(text, "text"),
                _native.text_in(self.dir, "dir"), _native.text_in(self.file, "file"),
                fn, names, contexts, n, ctypes.byref(handle), *rest))
        if code != _native.OK:
            _units.release(ids)
            raise _code_error(code, reason, report, LoadError)
        self._handle = handle.value
        self._finalizer = weakref.finalize(self, _free, self._handle, ids)
        self._set = False
        own, n = _native.texts_in(_units.with_jacobian(self.units), "units")
        if n:
            code, reason = self._call(_native.lib.reflux_flowsheet_jacobians, self._handle,
                                      _units.JACOBIAN_FN_POINTER, own, n)
            if code != _native.OK:
                self.close()
                raise _code_error(code, reason, None)

    @property
    def handle(self):
        """The library's handle, loading the flowsheet first if it isn't."""
        if self._handle is None:
            self._load()
        return self._handle

    def close(self):
        """Free the flowsheet in the library. It loads again, cold and without
        the inputs set since, when it's next used."""
        if self._finalizer is not None:
            self._finalizer()
        self._finalizer = None
        self._handle = None
        self._set = False

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def __repr__(self):
        where = f" {self.file!r}" if self.file else ""
        return f"Flowsheet({where.strip()})"

    def _call(self, f, *args):
        buf = _native.message_buffer()
        code = f(*args, buf, _native.MESSAGE_SIZE)
        return code, buf.value.decode("utf-8", "replace")

    # ---- Solving --------------------------------------------------------------

    def solve(self, warm=True, report=True):
        """Solve, and return its Solution. warm starts from the last solution,
        and the one before for a predictor, as a study's next point does (M8's
        D6), agreeing with a cold solve to the solver's tolerance; warm=False,
        or nothing to start from, solves cold, the command line's bits.
        report=False gives the streams alone, the report's own numbers,
        without making the report: for a loop of solves, where a reactor's
        profile makes each report large. A solve that fails raises SolveError
        with its report."""
        handle = self.handle
        code, reason = self._call(_native.lib.reflux_flowsheet_solve, handle, 1 if warm else 0)
        if code == _native.OK and not report:
            return Solution._of_streams(Streams._of_rows(self._stream_rows(handle),
                                                         self._stream_layout(handle)))
        text = _native.text_out(_native.lib.reflux_flowsheet_report, handle) \
            if code in (_native.OK, _native.FLOWSHEET_ERROR) else None
        if code != _native.OK:
            raise _code_error(code, reason, text, SolveError)
        return Solution(text)

    def _stream_layout(self, handle):
        """The stream table's shape, which no solve or input changes: kept
        for the handle it came from."""
        if self._layout is None or self._layout[0] != handle:
            text = _native.text_out(_native.lib.reflux_flowsheet_layout, handle)
            self._layout = (handle, json.loads(text))
        return self._layout[1]

    def _stream_rows(self, handle):
        """The last solution's stream table, a row a stream (reflux.h)."""
        layout = self._stream_layout(handle)
        nc = len(layout["components"])
        n = len(layout["streams"]) * (_native.STREAM_VALUES + 4 * nc + _native.PHASES
                                      * (_native.STREAM_PHASE_VALUES + nc))
        out = np.empty(n, dtype=np.float64)
        needed = ctypes.c_int64()
        buf = _native.message_buffer()
        code = _native.lib.reflux_flowsheet_streams(
            handle, out.ctypes.data_as(ctypes.POINTER(ctypes.c_double)), n, ctypes.byref(needed),
            buf, _native.MESSAGE_SIZE)
        _native.check(code, buf)
        return out

    # ---- Inputs ---------------------------------------------------------------

    def inputs(self):
        """Every number the flowsheet's feeds and units read, which set() may
        change, by key (as a study names it): an Input each, with its value in
        SI, its unit, and its text and line in the file."""
        text = _native.text_out(_native.lib.reflux_flowsheet_inputs, self.handle,
                                _native.text_in("", "key"))
        return {e["key"]: Input(e) for e in json.loads(text)}

    def get(self, key):
        """One input's value in SI. FlowsheetError if the key isn't an input,
        with the file's reason, naming those like it."""
        code, out, reason = _native.text_or_failure(
            _native.lib.reflux_flowsheet_inputs, self.handle, _native.text_in(key, "key"))
        if code != _native.OK:
            raise _code_error(code, reason, None)
        return float(json.loads(out)[0]["value"])

    def set(self, values):
        """Set inputs, {key: value in SI}, each feed or unit they touch made
        again by its reader, which checks each value as it checks the file's
        (D6). A key or value it refuses raises FlowsheetError with its reason,
        and changes nothing. The next solve starts warm from the solutions
        before, unless asked not to."""
        items = list(dict(values).items())
        keys, n = _native.texts_in([k for k, _ in items], "keys")
        vs = (ctypes.c_double * n)(*[float(v) for _, v in items])
        code, reason = self._call(_native.lib.reflux_flowsheet_set, self.handle, keys, vs, n)
        if code != _native.OK:
            raise _code_error(code, reason, None)
        self._set = True
        return self

    # ---- Derivatives ------------------------------------------------------------

    def derivatives(self, outputs, inputs, *, workers=1):
        """How outputs move with inputs at the last solution, its recycles
        closed and its specs met as they do: a Derivatives, whose values are a
        NumPy array, a row for each output and a column for each input, SI
        (M13). outputs are expressions, as a study's report has them ("gas.F",
        "cooler.duty"), inputs keys ("feed.feed.T"), each a list, or one alone.
        They're exact and nothing is solved again, but for what only
        differences can give: a `python` unit without a jacobian of its own,
        which is differenced alone, and its errors' estimates with it. Solve
        first, and again after set()."""
        outputs = [outputs] if isinstance(outputs, str) else list(outputs)
        inputs = [inputs] if isinstance(inputs, str) else list(inputs)
        of, n = _native.texts_in(outputs, "outputs")
        by, m = _native.texts_in(inputs, "inputs")
        return Derivatives(self._report_call(_native.lib.reflux_flowsheet_derivatives, of, n, by,
                                             m, _workers(workers)), outputs, inputs)

    # ---- Studies, optimisations and fits ---------------------------------------

    def _report_call(self, f, *args, cls=_native.FlowsheetError):
        code, out, reason = _native.text_or_failure(f, self.handle, *args)
        if code != _native.OK:
            raise _code_error(code, reason, out if code == _native.FLOWSHEET_ERROR else None, cls)
        return out

    def run_study(self, name=None, *, workers=None):
        """Run the file's study named name, or its only one, on workers threads
        (all the processors for None), and return its StudyResult: every point
        with its status and, where it has no value, why (D7). The points are the
        same bits on any number of workers."""
        return StudyResult(self._report_call(
            _native.lib.reflux_flowsheet_study, _native.text_in(name or "", "name"),
            _native.text_in("", "text"), _workers(workers)))

    def sweep(self, vary, report, *, chunk=None, workers=None, name="sweep"):
        """Run a study defined here, as a [study.NAME] table would define it,
        without adding it: vary {key: values} for one input or two, each value
        a number in SI or a string with its unit; report {name: expression}, or
        a list of expressions, each its own name. Returns its StudyResult. See
        run_study."""
        if isinstance(report, (list, tuple)):
            report = {f"y{i}": e for i, e in enumerate(report)}
        units = None
        axes = []
        for key, values in dict(vary).items():
            if isinstance(values, (str, bytes)) or np.ndim(values) != 1:
                raise TypeError(f"{key}: its values should be a list, not {values!r}")
            if any(not isinstance(v, str) for v in values):
                if units is None:
                    units = {k: i.unit for k, i in self.inputs().items()}
                if key not in units:
                    self.get(key)  # the file's reason it isn't one
            unit = (units or {}).get(key, "")
            axes.append({"key": key, "values": [v if isinstance(v, str) else
                                                (f"{float(v)!r} {unit}" if unit else float(v))
                                                for v in values]})
        table = {"vary": axes, "report": dict(report)}
        if chunk is not None:
            table["chunk"] = int(chunk)
        text = f"[study.{_key(name)}]\n" + "\n".join(
            f"{_key(k)} = {_value(v, f'study.{name}.{k}')}" for k, v in table.items()) + "\n"
        return StudyResult(self._report_call(
            _native.lib.reflux_flowsheet_study, _native.text_in(name, "name"),
            _native.text_in(text, "text"), _workers(workers), cls=LoadError))

    def run_optimize(self, name=None, *, workers=None):
        """Run the file's optimisation named name, or its only one, its
        gradients on workers threads, and return its OptimizeResult: its
        optimum, with its multipliers in its report, or why there's none (D7)."""
        return OptimizeResult(self._report_call(
            _native.lib.reflux_flowsheet_optimize, _native.text_in(name or "", "name"),
            _workers(workers)))

    def run_reconcile(self, name=None):
        """Run the file's reconciliation named name, or its only one, and return
        its ReconcileResult: the readings as the reconciled flowsheet has them,
        those that disagree with the rest, and the inputs moved, or why there's
        none (M13)."""
        return ReconcileResult(self._report_call(
            _native.lib.reflux_flowsheet_reconcile, _native.text_in(name or "", "name")))

    def run_dynamic(self, name=None):
        """Run the file's run through time named name, or its only one, and
        return its DynamicResult: what it records, its vessels, streams,
        controllers and valves as arrays over its times (M13)."""
        return DynamicResult(self._report_call(
            _native.lib.reflux_flowsheet_dynamic, _native.text_in(name or "", "name")))

    def run_fit(self, name=None):
        """Run the fit named name, or the only one, of this text read as a fit
        file (reflux.fit's), and return its FitResult (D7). It needs no
        flowsheet, so it's never loaded as one."""
        return _fit(self.to_toml(), self.dir, self.file, name, self.database)


def _free(handle, ids):
    """Free a flowsheet, then forget its classes' contexts, which the library
    no longer calls."""
    _native.free_quietly(handle)
    _units.release(ids)


def _workers(workers):
    if workers is None:
        return os.cpu_count() or 1
    if int(workers) < 1:
        raise ValueError(f"workers is {workers}: 1 or more")
    return int(workers)
