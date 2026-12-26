"""Flowsheets from Python (M10b steps 2, 4 and 5): read, solved, their
results as arrays equal to their reports' numbers, a failure as an exception
carrying its report, inputs changed by key, warm solves, and studies,
optimisations and fits. Bit for bit against the command line is
test_command_line.py's, and built in Python test_build.py's."""

import json
import threading

import numpy as np
import pytest

import reflux
from reflux import results
from support import ROOT, isolated

FLOWSHEETS = ROOT / "testdata" / "flowsheets"
REFERENCE = (FLOWSHEETS / "reference.toml").read_text(encoding="utf-8")
R = 8.31446261815324


def line_of(text):
    """The 1-based line of a text in the reference flowsheet."""
    return REFERENCE.splitlines().index(text) + 1


def goldens():
    """The golden flowsheets' reports, each naming its file."""
    top = FLOWSHEETS / "golden"
    return sorted(p for d in (top, top / "reactors", top / "columns") for p in d.glob("*.json"))


def read(name, **kw):
    return reflux.read_text((FLOWSHEETS / name).read_text(encoding="utf-8"), dir=FLOWSHEETS, **kw)


@pytest.mark.parametrize("golden", goldens(), ids=lambda p: p.stem)
def test_a_solution_is_its_reports_numbers(golden):
    # Criterion 3: the streams as arrays and the units as data, each number
    # the report's own, and the report the golden's to its test's 1e-9.
    want = json.loads(golden.read_text(encoding="utf-8"))
    fs = reflux.read_text((ROOT / want["file"]).read_text(encoding="utf-8"),
                          dir=(ROOT / want["file"]).parent, file=want["file"])
    sol = fs.solve(warm=False)
    r = sol.report
    assert sol.status == "solved" and r["file"] == want["file"]
    entries = r["streams"]
    s = sol.streams
    assert s.names == [e["name"] for e in entries] == [e["name"] for e in want["streams"]]
    assert s.components == [c["name"] for c in r["components"]]
    for k in results.SCALARS:
        assert np.array_equal(getattr(s, k), [e[k] for e in entries]), k
    for k in results.VECTORS:
        assert np.array_equal(getattr(s, k), np.array([e[k] for e in entries]).reshape(len(entries), -1)), k
    assert np.array_equal(s.F, s.molar_flow)
    for i, e in enumerate(entries):
        one = s[e["name"]]
        assert one.T == e["T"] and one.F == e["molar_flow"] and one.from_ == e["from"]
        assert np.array_equal(one.mole_fractions, e["mole_fractions"])
        for label, ph in s.phases.items():
            mine = [p for p in e["phases"] if p["phase"] == label]
            if mine:
                assert ph.fraction[i] == mine[0]["fraction"] and ph.H[i] == mine[0]["H"]
                assert np.array_equal(ph.mole_fractions[i], mine[0]["mole_fractions"])
            else:
                assert np.isnan(ph.fraction[i]) and np.isnan(ph.mole_fractions[i]).all()
    assert list(sol.units) == [u["name"] for u in r["units"]] == [u["name"] for u in want["units"]]
    for u in r["units"]:
        assert sol.units[u["name"]] == u
    feed = sum(e["molar_flow"] for e in want["streams"] if e["from"] is None)
    for e, w in zip(entries, want["streams"]):
        assert abs(e["T"] - w["T"]) <= 1e-9 * w["T"], e["name"]
        assert abs(e["H"] - w["H"]) <= 1e-9 * R * w["T"], e["name"]
        assert np.allclose(e["molar_flows"], w["molar_flows"], rtol=0, atol=1e-9 * feed), e["name"]
    fs.close()


def test_a_flowsheet_that_doesnt_load_is_a_load_error():
    with pytest.raises(reflux.LoadError) as e:
        reflux.read_text(REFERENCE.replace('type = "heater"', 'type = "heatre"'), dir=FLOWSHEETS,
                         file="bad.toml")
    err = e.value
    assert err.kind == "bad_file" and err.key == "unit.cooler.type"
    assert err.line == line_of('type = "heater"')
    assert "heater" in err.suggestions and "did you mean" in str(err)
    assert err.report["status"] == "failed" and err.report["file"] == "bad.toml"
    assert isinstance(err, reflux.FlowsheetError) and err.code == -6
    with pytest.raises(FileNotFoundError):
        reflux.read(FLOWSHEETS / "nowhere.toml")


def test_a_flowsheet_uses_the_database_its_given(tmp_path):
    # Methane with another Tc replaces the root's, and the let-down gas is then
    # at another temperature.
    methane = (ROOT / "data" / "components" / "74-82-8.toml").read_text("utf-8")
    assert methane.count("tc = 190.56\n") == 1
    (tmp_path / "74-82-8.toml").write_text(methane.replace("tc = 190.56\n", "tc = 200.0\n"), "utf-8")

    def let_down(database):
        fs = reflux.Flowsheet(["methane", "n-butane"], "PR", database=database)
        fs.feed("feed", T="300 K", P="20 bar", flow="1 mol/s",
                mole_fractions={"methane": 0.9, "n-butane": 0.1})
        fs.add("valve", "valve", {"in": "feed", "outlet_P": "2 bar", "out": "gas"})
        return fs.solve().streams["gas"].T

    with reflux.Database(extra=[tmp_path]) as mine, reflux.Database() as its_own:
        assert let_down(None) == let_down(its_own)
        assert abs(let_down(mine) - let_down(None)) > 0.1


def test_a_solve_that_fails_is_a_solve_error_with_its_report():
    fs = reflux.read_text(REFERENCE.replace('method = "wegstein"', 'method = "direct"\nmax_iterations = 3'),
                          dir=FLOWSHEETS)
    with pytest.raises(reflux.SolveError) as e:
        fs.solve()
    err = e.value
    assert err.kind == "no_convergence" and err.report["status"] == "failed"
    assert [len(b["residuals"]) for b in err.report["blocks"]] == [3, 0, 0]
    assert str(err) == err.report["error"]["message"]
    # A flash's failure says which unit, and the flash's own cause.
    fs = reflux.read_text(REFERENCE.replace('outlet_T = "230 K"', 'outlet_T = "1 K"'), dir=FLOWSHEETS)
    with pytest.raises(reflux.SolveError) as e:
        fs.solve()
    assert e.value.kind == "flash_failed" and e.value.unit == "cooler" and e.value.cause


def test_to_dataframe_is_the_stream_table():
    pd = pytest.importorskip("pandas")
    sol = reflux.read(FLOWSHEETS / "reference.toml").solve()
    df = sol.to_dataframe()
    assert isinstance(df, pd.DataFrame) and list(df.index) == sol.streams.names
    assert df.index.name == "stream"
    assert np.array_equal(df["T [K]"].to_numpy(), sol.streams.T)
    assert np.array_equal(df["molar_flows[methane] [mol/s]"].to_numpy(), sol.streams.molar_flows[:, 0])
    # A feed comes from nowhere: None in the report, missing in pandas.
    assert [None if pd.isna(x) else x for x in df["from"]] == sol.streams.from_


def test_pandas_is_optional():
    # Criterion 3: nothing but to_dataframe needs pandas, which says so.
    out = isolated(f"""
import sys
sys.modules["pandas"] = None
import reflux
sol = reflux.read({str(FLOWSHEETS / "reference.toml")!r}).solve()
print(sol.streams["gas"].F > 60)
try:
    sol.to_dataframe()
except ImportError as e:
    print(e)
""")
    assert out.split("\n")[:2] == ["True", "to_dataframe needs pandas: pip install pandas"]


def test_inputs_are_the_files_numbers():
    fs = read("reference.toml")
    ins = fs.inputs()
    assert list(ins)[:2] == ["feed.feed.mole_fractions.methane", "feed.feed.mole_fractions.ethane"]
    t = ins["unit.cooler.outlet_T"]
    assert (t.value, t.unit, t.text, t.line) == (230.0, "K", "230 K", line_of('outlet_T = "230 K"'))
    assert ins["feed.feed.P"].value == 30e5 and ins["unit.pump.efficiency"].unit == ""
    assert fs.get("unit.cooler.outlet_T") == 230.0
    with pytest.raises(reflux.FlowsheetError) as e:
        fs.get("unit.cooler.outlet_t")
    assert "did you mean unit.cooler.outlet_T" in str(e.value)


def test_every_input_changed_and_solved_cold_is_the_changed_file():
    # Criterion 4: each input moved by 1% (0 to 1 kW), solved cold, gives the
    # report of the changed file loaded afresh, byte for byte; a fraction moved
    # alone breaks its sum and is refused, changing nothing.
    keys = list(read("reference.toml").inputs())
    refused = []
    for key in keys:
        fs = read("reference.toml")
        v = fs.get(key)
        before = fs.to_toml()
        try:
            fs.set({key: v * 1.01 if v else 1e3})
        except reflux.FlowsheetError as e:
            assert "sum to" in str(e)
            assert fs.to_toml() == before
            refused.append(key)
            continue
        changed = fs.to_toml()
        assert changed != before
        again = reflux.read_text(changed, dir=FLOWSHEETS)
        assert fs.solve(warm=False).json == again.solve(warm=False).json, key
    assert len(refused) == 7 and all("fractions" in k for k in refused), refused


def test_set_refuses_what_it_cant_use():
    fs = read("reference.toml")
    with pytest.raises(reflux.FlowsheetError) as e:
        fs.set({"unit.cooler.outlet_t": 225.0})
    assert "unit.cooler has no outlet_t" in str(e.value)
    with pytest.raises(reflux.BadArgument):
        fs.set({"unit.cooler.outlet_T": float("nan")})
    with pytest.raises(reflux.FlowsheetError):
        fs.set({"unit.cooler.outlet_T": -5.0})
    assert fs.get("unit.cooler.outlet_T") == 230.0


# A warm solve against a cold one along a sweep of the cooler (criterion 4):
# direct substitution starts its tears from the last answer, and stops within
# its tolerance (1e-9 of each tear variable's scale) of it, so the two differ
# by tolerances. Measured on the laptop: flows 6.8e-10 of the feed, T 3.7e-10
# of itself, H 2.2e-8 RT; the bounds are 15, 27 and 4.6 times that. (With
# Wegstein, the reference's own method, a warm solve's tears start cold, M8's
# D6, and it is the cold one to the bit.)
DIRECT = REFERENCE.replace('method = "wegstein"', 'method = "direct"')


def test_a_warm_solve_is_a_cold_one_within_the_tolerance():
    warm = reflux.read_text(DIRECT, dir=FLOWSHEETS)
    cold = reflux.read_text(DIRECT, dir=FLOWSHEETS)
    fewer = 0
    for t in np.arange(220.0, 232.0, 1.0):
        warm.set({"unit.cooler.outlet_T": t})
        cold.set({"unit.cooler.outlet_T": t})
        w, c = warm.solve(), cold.solve(warm=False)
        feed = c.streams["feed"].F
        assert np.max(np.abs(w.streams.molar_flows - c.streams.molar_flows)) <= 1e-8 * feed
        assert np.all(np.abs(w.streams.T - c.streams.T) <= 1e-8 * c.streams.T)
        assert np.max(np.abs(w.streams.H - c.streams.H)) <= 1e-7 * R * c.streams.T.max()
        passes = [sum(len(b["residuals"]) for b in s.report["blocks"]) for s in (w, c)]
        fewer += passes[0] < passes[1]
    # Every point after the first started from its neighbour, in fewer passes.
    assert fewer == 11


def test_a_spec_starts_warm_from_its_last_value():
    text = REFERENCE.replace("format = 1", "format = 3") + """
[spec.vapour]
vary = "unit.cooler.outlet_T"
between = ["200 K", "260 K"]
until = "gas.F = 60 mol/s"
"""
    fs = reflux.read_text(text, dir=FLOWSHEETS)
    first = fs.solve()
    fs.set({"unit.pump.outlet_P": 32e5})
    again = fs.solve()
    cold = fs.solve(warm=False)
    evaluations = [len(b["spec_residuals"]) for s in (first, again, cold) for b in s.report["blocks"]
                   if b["specs"]]
    assert evaluations[1] < evaluations[2], evaluations
    assert abs(again.specs["vapour"]["value"] - cold.specs["vapour"]["value"]) <= 1e-9 * 230


def test_a_files_study_runs_on_any_number_of_workers():
    fs = read("methanol_study.toml", file="m.toml")
    one = fs.run_study(workers=1)
    assert one.json == fs.run_study("temperature", workers=3).json
    assert one.name == "temperature" and len(one) == 4
    assert one.input_keys == ["feed.syngas.T"] and one.inputs.shape == (4, 1)
    assert one.output_names == ["CO_conversion", "methanol_conversion", "T_out"]
    # Methanol's conversion has no value: the syngas has none (Tutorial 2).
    assert one.outputs.shape == (4, 3) and one.status == ["no_value"] * 4
    assert "divides by syngas.n[CH4O]" in one.reasons[0][1] and not one.reasons[0][0]
    assert np.array_equal(one["T_out"], one.outputs[:, 2])
    assert one.report["file"] == "m.toml"


def test_workers_dont_change_a_studys_bits():
    # Criterion 5: 12 points in chunks of 3, so 4 chunks for the workers to
    # share; on 1, 2 and 8 workers, the same report to the byte.
    fs = read("reference.toml")
    vary = {"unit.cooler.outlet_T": [215.0 + 1.5 * k for k in range(12)]}
    report = {"gas": "gas.F", "duty": "cooler.duty"}
    one = fs.sweep(vary, report, chunk=3, workers=1)
    assert one.status == ["solved"] * 12 and one.report["chunk"] == 3
    for workers in (2, 8):
        assert fs.sweep(vary, report, chunk=3, workers=workers).json == one.json, workers


def test_a_sweep_is_the_study_the_file_would_hold():
    fs = read("methanol_study.toml")
    files = fs.run_study(workers=1)
    swept = fs.sweep({"feed.syngas.T": ["200 degC", "240 degC", "280 degC", "320 degC"]},
                     {"CO_conversion": "(syngas.n[CO] - product.n[CO]) / syngas.n[CO]",
                      "methanol_conversion": "(syngas.n[methanol] - product.n[methanol]) / syngas.n[methanol]",
                      "T_out": "(product.T in degC)"}, workers=2)
    assert np.array_equal(swept.inputs, files.inputs)
    assert np.array_equal(swept.outputs, files.outputs, equal_nan=True)
    assert swept.status == files.status and swept.reasons == files.reasons
    # Numbers in SI take the input's unit.
    si = fs.sweep({"feed.syngas.T": files.inputs[:, 0]}, ["(product.T in degC)"], workers=1)
    assert np.array_equal(si.outputs[:, 0], files["T_out"])


def test_a_sweep_takes_its_numbers_to_the_bit():
    # A number crosses as text, its shortest repr, so it reads back to the
    # same double: 230 + 1/3 needs all 17 digits, and 0.1 + 0.2 isn't 0.3.
    fs = read("reference.toml")
    values = [230.0 + 1.0 / 3.0, 230.1 + 0.2]
    r = fs.sweep({"unit.cooler.outlet_T": values}, {"T": "cold.T"}, workers=1)
    assert r.inputs[:, 0].tolist() == values
    assert r.outputs[:, 0].tolist() == values


def test_a_point_that_fails_and_one_with_no_value_say_why():
    fs = read("reference.toml")
    r = fs.sweep({"unit.cooler.outlet_T": [230.0, 1.0, 231.0]},
                 {"gas": "gas.F", "inv": "1 / (back.F - back.F)"}, workers=1)
    assert r.status == ["no_value", "failed", "no_value"]
    assert "cooler: flash" in r.errors[1] and r.errors[0] == ""
    assert r.reasons[0] == ["", "it divides by back.F - back.F, which is zero here"]
    assert np.isnan(r.outputs[1]).all() and np.isnan(r.outputs[0, 1]) and r.outputs[0, 0] > 60


def test_a_study_that_isnt_one_is_refused():
    fs = read("reference.toml")
    with pytest.raises(reflux.BadArgument) as e:
        fs.run_study()
    assert str(e.value) == "name which study to run: the flowsheet has none"
    with pytest.raises(reflux.LoadError) as e:
        fs.sweep({"unit.cooler.outlet_T": ["230 bar"]}, ["gas.F"])
    assert e.value.key and "study.sweep" in e.value.key
    with pytest.raises(reflux.FlowsheetError):
        fs.sweep({"unit.cooler.outlet_t": [230.0]}, ["gas.F"])


def test_optimisations_and_fits_run():
    fs = read("series.toml")
    best = fs.run_optimize("best", workers=2)
    assert best.ok and best.name == "best" and np.isfinite(best.objective)
    assert best.report["status"] == "optimal" and list(best.inputs) == [v["key"] for v in best.report["inputs"]]
    impossible = fs.run_optimize("impossible", workers=1)
    assert not impossible.ok and impossible.reason
    with pytest.raises(reflux.BadArgument) as e:
        fs.run_optimize()
    assert "best, impossible" in str(e.value)
    fitted = reflux.fit(ROOT / "testdata" / "m8_fit" / "ethylene.toml")
    assert fitted.ok and fitted.name == "rates" and len(fitted.parameters) == 7
    assert fitted.section.startswith("# k1")
    with pytest.raises(reflux.LoadError):
        reflux.fit(FLOWSHEETS / "reference.toml")


def test_a_flowsheet_is_used_by_one_thread_at_a_time():
    # Criterion 9's misuse: a call while another thread's runs is Busy, never a
    # race; the first finishes as it would alone.
    fs = read("reference.toml")
    done = []

    def sweep():
        # Its own first call may be the one refused, if this thread's came first.
        while True:
            try:
                done.append(fs.sweep({"unit.cooler.outlet_T": list(np.linspace(215.0, 235.0, 40))},
                                     ["gas.F"], workers=1))
                return
            except reflux.Busy:
                continue

    thread = threading.Thread(target=sweep)
    thread.start()
    busy = 0
    while thread.is_alive():
        try:
            fs.inputs()
        except reflux.Busy as e:
            busy += 1
            assert "one thread at a time" in str(e)
    thread.join()
    assert busy > 0 and done[0].status == ["solved"] * 40


def test_a_flowsheet_closed_loads_again_cold():
    fs = read("reference.toml")
    first = fs.solve()
    fs.set({"unit.cooler.outlet_T": 225.0})
    fs.close()
    # Its text is the file's again, comments and all, before anything loads it.
    assert fs.to_toml() == REFERENCE
    assert fs.get("unit.cooler.outlet_T") == 230.0
    assert fs.solve().json == first.json
    with fs:
        pass
    assert fs._handle is None


@pytest.mark.parametrize("golden", goldens(), ids=lambda p: p.stem)
def test_a_solve_without_its_report_has_the_reports_streams(golden):
    # The risk table's fallback for criterion 5: the stream table straight
    # from the solution, the report's own doubles, every one, NaN where the
    # report has null or no phase.
    want = json.loads(golden.read_text(encoding="utf-8"))
    path = ROOT / want["file"]
    fs = reflux.read_text(path.read_text(encoding="utf-8"), dir=path.parent, file=want["file"])
    full = fs.solve(warm=False)
    bare = fs.solve(warm=False, report=False)
    assert full.has_report and not bare.has_report and bare.status == "solved"
    a, b = full.streams, bare.streams
    assert b.names == a.names and b.from_ == a.from_ and b.to == a.to
    assert b.components == a.components == bare.components
    for k in results.SCALARS + results.VECTORS:
        assert np.array_equal(getattr(b, k), getattr(a, k)), k
        assert not getattr(b, k).flags.writeable, k
    for label in results.LABELS:
        for k in results.PHASE_SCALARS + ("mole_fractions",):
            assert np.array_equal(getattr(b.phases[label], k), getattr(a.phases[label], k),
                                  equal_nan=True), (label, k)
    # Each stream is its report's entry but for transport_notes, which only
    # the report has; phases in the report's order.
    for e in full.report["streams"]:
        e = dict(e, phases=[{k: v for k, v in p.items() if k != "transport_notes"} for p in e["phases"]])
        assert b[e["name"]].data == e, e["name"]
        assert b[e["name"]] is b[e["name"]]
    assert list(b) == a.names and len(b) == len(a)
    assert bare.to_dataframe().equals(full.to_dataframe())
    fs.close()


def test_a_solution_without_its_report_says_so():
    fs = read("reference.toml")
    sol = fs.solve(report=False)
    for name in ("json", "report", "units", "balance", "worst_unit", "specs"):
        with pytest.raises(AttributeError, match=f"no {name}: solve.report=True"):
            getattr(sol, name)
    with pytest.raises(AttributeError):
        sol.nothing
    assert repr(sol) == "Solution(11 streams, without its report)"
    # A failed solve raises with its report, whatever was asked.
    fs.set({"unit.cooler.outlet_T": 1.0})
    with pytest.raises(reflux.SolveError) as e:
        fs.solve(report=False)
    assert e.value.kind == "flash_failed" and e.value.report["status"] == "failed"


def test_a_loop_without_reports_is_the_loop_with_them():
    # Warm solves give the same bits whether or not each makes its report,
    # and the layout follows a flowsheet loaded again after close.
    with_ = reflux.read_text(DIRECT, dir=FLOWSHEETS)
    bare = reflux.read_text(DIRECT, dir=FLOWSHEETS)
    for t in np.arange(220.0, 232.0, 1.0):
        with_.set({"unit.cooler.outlet_T": t})
        bare.set({"unit.cooler.outlet_T": t})
        w, b = with_.solve(), bare.solve(report=False)
        assert np.array_equal(w.streams.molar_flows, b.streams.molar_flows)
        assert np.array_equal(w.streams.H, b.streams.H)
    bare.close()
    again = bare.solve(report=False)
    assert again.streams.names == w.streams.names


def test_a_flowsheet_built_on_solves_without_its_report_in_its_new_layout():
    # A unit added loads the flowsheet again, with a stream table of another
    # shape: the layout kept for the old handle mustn't serve the new one.
    plant = reflux.Flowsheet(["methane", "ethane", "propane"], model="PR")
    plant.feed("feed", T="300 K", P="30 bar", flow="100 mol/s",
               mole_fractions={"methane": 0.8, "ethane": 0.15, "propane": 0.05})
    plant.add("heater", "cooler", in_="feed", out="cold", outlet_T="200 K")
    assert plant.solve(report=False).streams.names == ["feed", "cold"]
    plant.add("flash_drum", "drum", in_="cold", vapour="gas", liquid="liquid", duty="0 W")
    bare = plant.solve(report=False).streams
    full = plant.solve(warm=False).streams
    assert bare.names == full.names == ["feed", "cold", "gas", "liquid"]
    assert bare.to == full.to and np.array_equal(bare.molar_flows, full.molar_flows)
    plant.close()
