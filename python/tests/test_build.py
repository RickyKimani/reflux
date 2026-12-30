"""Flowsheets built in Python (M10b step 3, D3): every golden flowsheet built
from Python objects writes text that loads to the same flowsheet, whose
report is the file's; each table the format documents has its method; a
bad value is refused with the file's reason, naming its table and key."""

import re
import tomllib

import numpy as np
import pytest

import reflux
from reflux import flowsheet as fsm
from support import FLOWSHEETS, ROOT, built, goldens


@pytest.mark.parametrize("path", goldens(), ids=lambda p: p.stem)
def test_every_golden_built_in_python_is_the_file(path):
    # Criterion 2: the text it writes is format 11 (M16), loads, and its cold solve
    # is the file's, byte for byte (neither names a file).
    fs = built(path)
    text = fs.to_toml()
    assert text.startswith("format = 11\n")
    again = reflux.read_text(text, dir=path.parent)
    assert again.to_toml() == text
    want = reflux.read_text(path.read_text(encoding="utf-8"), dir=path.parent).solve(warm=False)
    assert fs.solve(warm=False).json == want.json


def test_each_table_the_format_documents_has_its_method():
    doc = (ROOT / "docs" / "flowsheet-format.md").read_text(encoding="utf-8")
    kinds = set(re.findall(r"^#+ `\[\[?(\w+)(?:\.NAME)?\]?\]`", doc, re.M))
    assert {"components", "model", "transport", "solver", "feed", "estimate", "unit", "definitions",
            "site", "reaction"} <= kinds, kinds
    # Specs, studies, optimisations and fits are documented under their own
    # words, each with its table.
    kinds |= {"spec", "study", "optimize", "fit"}
    fs = reflux.Flowsheet()
    for kind in kinds:
        # [components] is the constructor's, and table()'s; [unit.NAME] add's.
        method = {"unit": "add", "components": "table"}.get(kind, kind)
        assert callable(getattr(fs, method)), kind
        # [diagram] is the layout's (format 9): diagram()'s alone.
        assert kind in fsm._SINGLE + fsm._NAMED or kind == "diagram", kind


def test_a_layout_is_written_last_and_read():
    # Format 9's [diagram] (M14 step 4): written after every other table, as
    # the file's own writer puts it; it loads, and the solve reads past it.
    fs = reflux.Flowsheet(["methane", "ethane"], model="PR", format=9)
    fs.feed("feed", T="300 K", P="30 bar", flow="100 mol/s",
            mole_fractions={"methane": 0.9, "ethane": 0.1})
    fs.diagram("unit", "letdown", at=[6, 4], flip="vertical")
    fs.add("valve", "letdown", in_="feed", out="low", outlet_P="5 bar")
    fs.diagram("stream", "feed", at=[0, 4])
    fs.diagram("stream", "low", bends=[[12, 4], [12, 8]])
    text = fs.to_toml()
    assert text.endswith('\n[diagram.unit.letdown]\nat = [6, 4]\nflip = "vertical"\n'
                         '\n[diagram.stream.feed]\nat = [0, 4]\n'
                         '\n[diagram.stream.low]\nbends = [[12, 4], [12, 8]]\n'), text
    assert tomllib.loads(text)["diagram"]["stream"]["low"]["bends"] == [[12, 4], [12, 8]]
    assert fs.solve().streams["low"].P == 5e5
    # A name the flowsheet hasn't is the file's refusal.
    fs.diagram("unit", "letdwn", at=[0, 0])
    with pytest.raises(reflux.LoadError) as e:
        fs.solve()
    assert "letdwn" in str(e.value) and "letdown" in str(e.value)
    with pytest.raises(ValueError):
        fs.diagram("block", "letdown", at=[0, 0])


def test_a_bad_value_is_refused_naming_its_table_and_key():
    fs = reflux.Flowsheet(["methane", "ethane"], model="PR")
    fs.feed("feed", T="300 K", P="30 bar", flow="100 mol/s",
            mole_fractions={"methane": 0.9, "ethane": 0.1})
    fs.add("heater", "cooler", in_="feed", out="cold", outlet_T="230 bar")
    with pytest.raises(reflux.LoadError) as e:
        fs.solve()
    assert e.value.key == "unit.cooler.outlet_T" and e.value.kind == "bad_file"
    assert "unit.cooler.outlet_T" in str(e.value) and "temperature" in e.value.reason
    # Fixed, it loads and solves, cold: the change reloads it.
    fs.add("heater", "cooler", outlet_T="230 K")
    assert fs.solve().streams["cold"].T == 230.0
    # A key no table takes is the file's reason too.
    fs.feed("feed", Temperature="300 K")
    with pytest.raises(reflux.LoadError) as e:
        fs.solve()
    assert e.value.key == "feed.feed" or "Temperature" in str(e.value)


def test_values_and_keys_are_written_as_the_file_takes_them():
    fs = reflux.Flowsheet(["methane", "n-butane"], model={"equation": "PR"}, solver={"tol": 1e-10})
    fs.feed("hot feed", {"T": "300 K", "P": "30 bar"}, flow="100 mol/s",
            mole_fractions={"methane": np.float64(0.7), "n-butane": 0.3})
    fs.add("valve", "let down", in_="hot feed", out="low", outlet_P="5 bar")
    fs.study("s", vary=[{"key": "feed.hot feed.T", "from": "290 K", "to": "300 K", "points": 3}],
             report={"T": "low.T"})
    text = fs.to_toml()
    assert '[feed."hot feed"]' in text and '[unit."let down"]' in text
    assert 'in = "hot feed"' in text and 'T = "300 K"' in text
    assert "mole_fractions = { methane = 0.7, n-butane = 0.3 }" in text and "tol = 1e-10" in text
    assert 'vary = [{ key = "feed.hot feed.T", from = "290 K", to = "300 K", points = 3 }]' in text
    loaded = reflux.read_text(text)
    assert loaded.solve().streams["low"].P == 5e5
    assert loaded.run_study(workers=1).status == ["solved"] * 3
    # A quantity is a string with its unit, as the file takes it (D3 as
    # amended in step 3); a bare number is the file's refusal, naming its key.
    with pytest.raises(reflux.LoadError) as e:
        reflux.read_text(text.replace('flow = "100 mol/s"', "flow = 100"))
    assert e.value.key == "feed.hot feed.flow" and "needs a unit" in e.value.reason
    # A name with a backslash, quotes and control characters in it survives
    # the trip.
    odd = reflux.Flowsheet(["methane"], model="PR")
    name = 'c:\\a "b"\x01\x1f\x7f'
    odd.feed(name, T="300 K", P="1 bar", flow="1 mol/s", mole_fractions={"methane": 1})
    odd.add("valve", "v", in_=name, out="low", outlet_P="0.5 bar")
    assert odd.solve().streams.names == [name, "low"]
    # A list of numbers is a list.
    assert "[1.0, 2.5]" in reflux.Flowsheet().solver(tears=np.array([1, 2.5])).to_toml()
    assert r'note = "a\u0001b\u007f"' in fs.add("valve", "x", note="a\x01b\x7f").to_toml()
    with pytest.raises(TypeError):
        reflux.Flowsheet(["methane"]).feed("f", T=object()).to_toml()
    with pytest.raises(ValueError):
        reflux.Flowsheet().table("nonsense", None, a=1)
    with pytest.raises(ValueError):
        reflux.Flowsheet().feed(None, T=1)
    with pytest.raises(TypeError):
        reflux.Flowsheet("methane")
    # A flowsheet read from a file has its file's tables.
    with pytest.raises(TypeError):
        reflux.read(FLOWSHEETS / "reference.toml").add("valve", "v")


def test_a_change_reloads_it_cold():
    fs = reflux.Flowsheet(["methane", "ethane"], model="PR")
    fs.feed("feed", T="300 K", P="30 bar", flow="100 mol/s",
            mole_fractions={"methane": 0.9, "ethane": 0.1})
    fs.add("valve", "v", in_="feed", out="low", outlet_P="10 bar")
    fs.solve()
    first = fs.handle
    fs.add("heater", "h", in_="low", out="cold", outlet_T="200 K")
    assert fs._handle is None
    sol = fs.solve()
    assert fs.handle != first and sol.streams["cold"].T == 200.0


def test_a_fit_file_built_in_python_is_the_files():
    # A fit file's tables built here, at format 3 as fits need, run as the
    # file runs (D7 as amended): the same report, its file's name aside.
    path = ROOT / "testdata" / "m8_fit" / "ethane_propane.toml"
    d = tomllib.loads(path.read_text(encoding="utf-8"))
    fs = reflux.Flowsheet(d["components"]["names"], d["model"], dir=path.parent, format=3)
    for name, table in d["fit"].items():
        fs.fit(name, table)
    got = fs.run_fit()
    want = reflux.fit(path)
    assert got.ok and got.report["file"] == ""
    got.report.pop("file"), want.report.pop("file")
    assert got.report == want.report
    # As a flowsheet it's refused: fits aren't a flowsheet's.
    with pytest.raises(reflux.LoadError) as e:
        fs.solve()
    assert "feed is missing" in str(e.value) or "fit" in str(e.value)
