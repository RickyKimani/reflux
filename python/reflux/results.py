"""A flowsheet's results as Python data (M10b's D5 and D7): a solve's report
arranged for NumPy and pandas, and a study's, an optimisation's, a fit's, a
reconciliation's and a run's through time.
Each keeps the report it came from, the command line's JSON, as text (json)
and parsed (report, docs/report-format.md), and every number in it is the
report's, so the same double. SI throughout.
"""

import json
from collections.abc import Mapping

import numpy as np

__all__ = ["Derivatives", "DynamicResult", "FitResult", "Input", "OptimizeResult", "PhaseArrays",
           "ReconcileResult", "Solution", "Stream", "Streams", "StudyResult"]

# A stream's phases, by their labels (M6's D9), in the order Streams.phases
# keeps them.
LABELS = ("vapour", "liquid", "liquid2")

# A stream's values, each one number, by their names in the report.
SCALARS = ("T", "P", "vapour_fraction", "molar_flow", "mass_flow", "volume_flow", "H", "S", "V")

# A stream's values for each compound.
VECTORS = ("molar_flows", "mass_flows", "mole_fractions", "mass_fractions")

# A phase's values, each one number, by their names in the report.
PHASE_SCALARS = ("fraction", "H", "S", "V", "viscosity", "thermal_conductivity",
                 "surface_tension")

# Each label's place in reflux_flowsheet_streams' row (reflux.h): liquid,
# vapour, liquid2, as reflux_flash's.
PLACES = {"liquid": 0, "vapour": 1, "liquid2": 2}


def _number(x):
    """A report's number, or NaN for its null."""
    return np.nan if x is None else float(x)


def _frozen(a):
    a = np.asarray(a, dtype=np.float64)
    a.flags.writeable = False
    return a


class Input:
    """A number a flowsheet's feed or unit reads, which set() may change: its
    key (such as "unit.cooler.outlet_T"), value in SI, SI unit ("" for a pure
    number), text as the file writes it, and line in the text it was loaded
    from (0 for one set since)."""

    __slots__ = ("key", "value", "unit", "text", "line")

    def __init__(self, entry):
        self.key = entry["key"]
        self.value = float(entry["value"])
        self.unit = entry["unit"]
        self.text = entry["text"]
        self.line = entry["line"]

    def __repr__(self):
        unit = f" {self.unit}" if self.unit else ""
        return f"Input({self.key!r}, {self.value!r}{unit})"


class Stream:
    """One stream of a solution: its state and flows, as the report gives
    them. T, P, H, S, V and the flows are numbers; molar_flows, mass_flows,
    mole_fractions and mass_fractions arrays by compound; phases each a dict
    as the report has it, the less dense first. data is its report's entry;
    from a solve with report=False, the same but for each phase's
    transport_notes, which only the report has."""

    def __init__(self, entry):
        self.name = entry["name"]
        self.from_ = entry["from"]
        self.to = entry["to"]
        for k in SCALARS:
            setattr(self, k, float(entry[k]))
        for k in VECTORS:
            setattr(self, k, _frozen(entry[k]))
        self.phases = entry["phases"]
        self.data = entry

    @property
    def F(self):
        """The molar flow, mol/s."""
        return self.molar_flow

    def __repr__(self):
        return f"Stream({self.name!r}, T={self.T!r}, P={self.P!r}, F={self.molar_flow!r})"


class PhaseArrays:
    """One phase label's values across the streams, NaN where a stream lacks
    the phase (or the value): fraction of the stream's moles, H, S and V per
    mole of the phase, its transport, and mole_fractions by compound."""

    def __init__(self, label, entries, nc):
        self.label = label
        values = {k: np.full(len(entries), np.nan) for k in PHASE_SCALARS}
        x = np.full((len(entries), nc), np.nan)
        for i, e in enumerate(entries):
            for p in e["phases"]:
                if p["phase"] == label:
                    for k in PHASE_SCALARS:
                        values[k][i] = _number(p.get(k))
                    x[i] = p["mole_fractions"]
        for k, v in values.items():
            setattr(self, k, _frozen(v))
        self.mole_fractions = _frozen(x)

    def __repr__(self):
        return f"PhaseArrays({self.label!r})"


class Streams(Mapping):
    """A solution's streams in the report's order, the feeds first, then
    each unit's outlets (D5): as arrays across them, streams.T,
    streams.molar_flows[:, j] and the like, and one at a time by name,
    streams["gas"]. names and components say what the rows and columns are.
    phases["vapour"] (and "liquid", "liquid2") are each label's values."""

    def __init__(self, entries, components):
        self.names = [e["name"] for e in entries]
        self.components = list(components)
        self.from_ = [e["from"] for e in entries]
        self.to = [e["to"] for e in entries]
        nc = len(self.components)
        for k in SCALARS:
            setattr(self, k, _frozen([e[k] for e in entries]))
        for k in VECTORS:
            setattr(self, k, _frozen(np.array([e[k] for e in entries], dtype=np.float64)
                                     .reshape(len(entries), nc)))
        self.phases = {label: PhaseArrays(label, entries, nc) for label in LABELS}
        self._streams = {e["name"]: Stream(e) for e in entries}

    @classmethod
    def _of_rows(cls, rows, layout):
        """The streams from reflux_flowsheet_streams' rows (reflux.h), a
        solve's without its report: the same doubles as the report's, by
        slices of one array, each Stream made when it's first asked for."""
        self = cls.__new__(cls)
        ends = layout["streams"]
        self.names = [e["name"] for e in ends]
        self.components = list(layout["components"])
        self.from_ = [e["from"] for e in ends]
        self.to = [e["to"] for e in ends]
        nc = len(self.components)
        rows = rows.reshape(len(ends), -1)
        rows.flags.writeable = False
        for k, name in enumerate(SCALARS):
            setattr(self, name, rows[:, k])
        at = len(SCALARS)
        for name in VECTORS:
            setattr(self, name, rows[:, at:at + nc])
            at += nc
        self.phases = {}
        for label in LABELS:
            base = at + PLACES[label] * (len(PHASE_SCALARS) + nc)
            ph = PhaseArrays.__new__(PhaseArrays)
            ph.label = label
            for k, name in enumerate(PHASE_SCALARS):
                setattr(ph, name, rows[:, base + k])
            ph.mole_fractions = rows[:, base + len(PHASE_SCALARS):base + len(PHASE_SCALARS) + nc]
            self.phases[label] = ph
        self._streams = {}
        return self

    def _entry(self, i):
        """Stream i as its report's entry, but for transport_notes."""
        e = {"name": self.names[i], "from": self.from_[i], "to": self.to[i]}
        for k in SCALARS:
            e[k] = float(getattr(self, k)[i])
        for k in VECTORS:
            e[k] = getattr(self, k)[i].tolist()
        e["phases"] = []
        for label in LABELS:  # the less dense first, as the report has them
            ph = self.phases[label]
            if np.isnan(ph.fraction[i]):
                continue
            p = {"phase": label, "fraction": float(ph.fraction[i]),
                 "mole_fractions": ph.mole_fractions[i].tolist()}
            for k in PHASE_SCALARS[1:]:
                x = float(getattr(ph, k)[i])
                p[k] = None if np.isnan(x) else x
            e["phases"].append(p)
        return e

    @property
    def F(self):
        """The molar flows, mol/s."""
        return self.molar_flow

    def __getitem__(self, name):
        s = self._streams.get(name)
        if s is None:
            s = self._streams[name] = Stream(self._entry(self.names.index(name)))
        return s

    def __iter__(self):
        return iter(self.names)

    def __len__(self):
        return len(self.names)

    def __repr__(self):
        return f"Streams({', '.join(self.names)})"

    def to_dataframe(self):
        """The streams as a pandas.DataFrame, a row each, indexed by name: from,
        to, each value with its SI unit in its column's name, and each
        compound's molar flow and mole fraction. It needs pandas, which
        nothing else here does."""
        try:
            import pandas as pd
        except ImportError as e:
            raise ImportError("to_dataframe needs pandas: pip install pandas") from e
        units = {"T": "K", "P": "Pa", "vapour_fraction": "", "molar_flow": "mol/s",
                 "mass_flow": "kg/s", "volume_flow": "m3/s", "H": "J/mol", "S": "J/(mol K)",
                 "V": "m3/mol"}
        columns = {"from": self.from_, "to": self.to}
        for k, unit in units.items():
            columns[f"{k} [{unit}]" if unit else k] = getattr(self, k)
        for j, c in enumerate(self.components):
            columns[f"molar_flows[{c}] [mol/s]"] = self.molar_flows[:, j]
        for j, c in enumerate(self.components):
            columns[f"mole_fractions[{c}]"] = self.mole_fractions[:, j]
        return pd.DataFrame(columns, index=pd.Index(self.names, name="stream"))


class Solution:
    """A flowsheet solved (D5): its streams as arrays (Streams), its units'
    results as the report has them, by name, the whole report as a dict
    (report) and as `reflux solve --json` writes it (json), and
    to_dataframe() for the stream table. SI throughout. A solve with
    report=False has its streams alone (has_report False), the same numbers:
    its report, units, specs, balance and worst_unit aren't made."""

    has_report = True

    def __init__(self, text):
        self.json = text
        self.report = report = json.loads(text)
        self.status = report["status"]
        self.components = [c["name"] for c in report["components"]]
        self.streams = Streams(report["streams"], self.components)
        self.units = {u["name"]: u for u in report["units"]}
        self.balance = report["balance"]
        self.worst_unit = report["worst_unit"]
        self.specs = {s["name"]: s for s in report["specs"]}

    @classmethod
    def _of_streams(cls, streams):
        """A solve's streams alone, without its report."""
        self = cls.__new__(cls)
        self.has_report = False
        self.status = "solved"
        self.components = streams.components
        self.streams = streams
        return self

    def __getattr__(self, name):
        # Only for what a solve with report=False hasn't: the report's parts.
        if name in ("json", "report", "units", "balance", "worst_unit", "specs"):
            raise AttributeError(f"this solution has its streams alone (solve(report=False)), "
                                 f"so no {name}: solve(report=True) for its report")
        raise AttributeError(name)

    def to_dataframe(self):
        """The stream table as a pandas.DataFrame: see Streams.to_dataframe."""
        return self.streams.to_dataframe()

    def __repr__(self):
        if not self.has_report:
            return f"Solution({len(self.streams)} streams, without its report)"
        return f"Solution({len(self.streams)} streams, {len(self.units)} units)"


class StudyResult:
    """A study run (D7): its points as arrays, a row each in the grid's order,
    with each one's status and, where something has no value, why. inputs
    are each point's input values (points by inputs), outputs its outputs'
    (points by outputs, NaN with no value); status "solved", "no_value" or
    "failed" each; reasons each output's reason for having none ("" where it
    has one); errors why a failed point failed. report is the whole of
    `reflux study --json`'s."""

    def __init__(self, text):
        self.json = text
        self.report = report = json.loads(text)
        self.name = report["study"]
        self.input_keys = [i["key"] for i in report["inputs"]]
        self.input_units = [i["unit"] for i in report["inputs"]]
        self.output_names = [o["name"] for o in report["outputs"]]
        self.output_units = [o["unit"] for o in report["outputs"]]
        points = report["points"]
        self.inputs = _frozen(np.array([p["inputs"] for p in points], dtype=np.float64)
                              .reshape(len(points), len(self.input_keys)))
        self.outputs = _frozen(np.array([[_number(v["value"]) for v in p["outputs"]]
                                         for p in points], dtype=np.float64)
                               .reshape(len(points), len(self.output_names)))
        self.status = [p["status"] for p in points]
        self.reasons = [[v["reason"] for v in p["outputs"]] for p in points]
        self.errors = [p["error"] for p in points]
        self.passes = np.array([p["passes"] for p in points], dtype=np.int64)

    def __getitem__(self, output):
        """One output's values at every point, by its name."""
        return self.outputs[:, self.output_names.index(output)]

    def __len__(self):
        return len(self.status)

    def to_dataframe(self):
        """The points as a pandas.DataFrame: each input's values, each output's,
        and the status; it needs pandas."""
        try:
            import pandas as pd
        except ImportError as e:
            raise ImportError("to_dataframe needs pandas: pip install pandas") from e
        columns = {k: self.inputs[:, i] for i, k in enumerate(self.input_keys)}
        columns.update({k: self.outputs[:, i] for i, k in enumerate(self.output_names)})
        columns["status"] = self.status
        return pd.DataFrame(columns)

    def __repr__(self):
        return f"StudyResult({self.name!r}, {len(self)} points)"


class OptimizeResult:
    """An optimisation run (D7): ok, and its optimum (the inputs' values by
    key, the objective's value) or why there's none in reason. report is the
    whole of `reflux optimize --json`'s, multipliers and iterates with it."""

    def __init__(self, text):
        self.json = text
        self.report = report = json.loads(text)
        self.name = report["optimize"]
        self.ok = report["status"] == "optimal"
        self.reason = report["reason"]
        self.objective = _number(report["objective"]["value"])
        self.inputs = {v["key"]: float(v["value"]) for v in report["inputs"]}

    def __repr__(self):
        state = f"objective {self.objective!r}" if self.ok else f"failed: {self.reason}"
        return f"OptimizeResult({self.name!r}, {state})"


class Derivatives:
    """How outputs move with inputs at a solution (M13): values, a row for each
    output and a column for each input, SI, NaN where there's none, so
    values[i, j] is ∂outputs[i]/∂inputs[j]. exact says which are the chain rule
    over every unit's own exact derivatives; the others come from differences,
    each error's estimate in errors (0 for an exact one), with what was
    differenced in notes. reasons say why there's no value ("" where there is).
    output_units and input_units are their SI units. d["gas.F", "feed.f.T"] is
    one of them."""

    def __init__(self, text, outputs, inputs):
        self.json = text
        self.report = report = json.loads(text)
        self.outputs, self.inputs = list(outputs), list(inputs)
        self.output_units = [o["unit"] for o in report["outputs"]]
        self.input_units = [i["unit"] for i in report["inputs"]]
        rows = report["derivatives"]
        shape = (len(self.outputs), len(self.inputs))
        self.values = _frozen(np.array([[_number(d["value"]) for d in row] for row in rows])
                              .reshape(shape))
        self.exact = np.array([[d["source"] == "exact" for d in row] for row in rows],
                              dtype=bool).reshape(shape)
        self.errors = _frozen(np.array(
            [[0.0 if d["source"] == "exact" else _number(d["error"]) for d in row]
             for row in rows]).reshape(shape))
        self.notes = [[d["note"] for d in row] for row in rows]
        self.reasons = [[d["reason"] for d in row] for row in rows]

    def __getitem__(self, place):
        output, key = place
        return float(self.values[self.outputs.index(output), self.inputs.index(key)])

    def __repr__(self):
        return f"Derivatives({len(self.outputs)} outputs by {len(self.inputs)} inputs)"


class ReconcileResult:
    """A reconciliation run (M13): ok, or why there's none in reason. inputs
    are the inputs' reconciled values by key, and standard_errors theirs; reads,
    errors, reconciled and off are arrays over the readings, in the file's
    order: each reading, its own error, the value the reconciled flowsheet has,
    and how far that is from it in standard errors (NaN where nothing else
    checks it). of are the readings' expressions, and suspects those too far off
    to be chance. agree is whether the readings agree with each other, by their
    sum of squares and by each alone. report is the whole of `reflux reconcile
    --json`'s."""

    def __init__(self, text):
        self.json = text
        self.report = report = json.loads(text)
        self.name = report["reconcile"]
        self.status = report["status"]
        self.ok = self.status != "failed"
        self.reason = report["reason"]
        readings = report["readings"]
        self.of = [r["of"] for r in readings]
        self.units = [r["unit"] for r in readings]
        self.reads = _frozen([r["read"] for r in readings])
        self.errors = _frozen([r["error"] for r in readings])
        self.reconciled = _frozen([_number(r["reconciled"]) for r in readings])
        self.off = _frozen([_number(r["standard_errors"]) for r in readings])
        self.suspects = [r["of"] for r in readings if r["suspect"]]
        self.inputs = {v["key"]: _number(v["value"]) for v in report["inputs"]}
        self.standard_errors = {v["key"]: _number(v["standard_error"])
                                for v in report["inputs"]}

    @property
    def agree(self):
        """Whether the readings agree, as far as anything checks them."""
        return self.ok and self.status != "disagree"

    def __repr__(self):
        state = f"{self.status}, {len(self.of)} readings" if self.ok else f"failed: {self.reason}"
        return f"ReconcileResult({self.name!r}, {state})"


class TimeSeries:
    """What a run wrote of one vessel, stream, controller or valve: an array
    over its times for each of its values, by its name in the report (level, T,
    P, flow, opening, …). A vessel's holds and a stream's flows are 2-D, times
    by components."""

    def __init__(self, entry):
        self.name = entry["name"]
        for k, v in entry.items():
            if not isinstance(v, list):
                if k != "name":
                    setattr(self, k, v)
            elif v and isinstance(v[0], dict):
                setattr(self, k, _frozen(np.array([s["values"] for s in v]).T))
                self.components = [s["component"] for s in v]
            elif v and isinstance(v[0], bool):
                setattr(self, k, np.array(v, dtype=bool))
            else:
                setattr(self, k, _frozen([_number(x) for x in v]))

    def __repr__(self):
        return f"TimeSeries({self.name!r})"


class DynamicResult:
    """A flowsheet's run through time (M13): times (s; one at which something is
    changed at once is there twice, just before and just after), and an array over them
    for each of the expressions it records, records["level"] or
    run["level"]; and its vessels, streams, controllers and valves by name, a
    TimeSeries each, vessels["drum"].P. status is "finished", "stopped" part-way,
    at stopped_at for reason, with everything up to then, or "failed" before it
    began. closure is the run's own balance. report is the whole of `reflux
    dynamic --json`'s."""

    def __init__(self, text):
        self.json = text
        self.report = report = json.loads(text)
        self.name = report["dynamic"]
        self.status = report["status"]
        self.ok = self.status == "finished"
        self.reason = report["reason"]
        self.stopped_at = report["stopped_at"]
        self.times = _frozen(report["times"])
        self.records = {r["name"]: _frozen([_number(x) for x in r["values"]])
                        for r in report["records"]}
        self.record_units = {r["name"]: r["unit"] for r in report["records"]}
        self.vessels = {e["name"]: TimeSeries(e) for e in report["vessels"]}
        self.streams = {e["name"]: TimeSeries(e) for e in report["streams"]}
        self.controllers = {e["name"]: TimeSeries(e) for e in report["controllers"]}
        self.valves = {e["name"]: TimeSeries(e) for e in report["valves"]}
        self.closure = report["closure"]
        self.warnings = report["warnings"]

    def __getitem__(self, record):
        """One record's values at every time, by its name."""
        return self.records[record]

    def __len__(self):
        return len(self.times)

    def to_dataframe(self):
        """The records as a pandas.DataFrame, a row for each time; it needs
        pandas."""
        try:
            import pandas as pd
        except ImportError as e:
            raise ImportError("to_dataframe needs pandas: pip install pandas") from e
        columns = {(f"{k} [{self.record_units[k]}]" if self.record_units[k] else k): v
                   for k, v in self.records.items()}
        return pd.DataFrame(columns, index=pd.Index(self.times, name="time [s]"))

    def __repr__(self):
        state = f"{self.status}, {len(self)} times" if self.ok else f"{self.status}: {self.reason}"
        return f"DynamicResult({self.name!r}, {state})"


class FitResult:
    """A fit run (D7): ok, and each parameter's value, standard error and 95%
    interval in SI by name, or why there's no fit in reason. section is the
    fitted constants as the file writes them. report is the whole of
    `reflux fit --json`'s."""

    def __init__(self, text):
        self.json = text
        self.report = report = json.loads(text)
        self.name = report["fit"]
        self.ok = report["status"] == "fitted"
        self.reason = report["reason"]
        self.parameters = {p["name"]: p for p in report["parameters"]}
        self.section = report["section"]

    def __repr__(self):
        state = f"{len(self.parameters)} parameters" if self.ok else f"failed: {self.reason}"
        return f"FitResult({self.name!r}, {state})"
