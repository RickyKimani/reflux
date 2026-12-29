"""A solved flowsheet's derivatives from Python (M13 step 16, criterion 12): an
array, the same doubles as a study's report of them; and a Python unit's own,
its jacobian (D15): one that's right gives the built-in unit's derivatives and
Newton's passes, and one that isn't its calculate's is refused saying where."""

import numpy as np
import pytest

import reflux
from support import ROOT

FLOWSHEETS = ROOT / "testdata" / "flowsheets"
REFERENCE = (FLOWSHEETS / "reference.toml").read_text(encoding="utf-8").replace(
    "format = 1", "format = 10")
HEATER = 'type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"'
NEWTON = 'method = "newton"\ntol = 1e-12'
assert HEATER in REFERENCE and 'method = "wegstein"' in REFERENCE

OUTPUTS = ["gas.F", "cold.T", "cooler.duty", "gas.n[methane]", "liquid.T"]
FEEDS = ["feed.feed.T", "feed.feed.flow", "feed.feed.P"]


def cooler(lines, solver='method = "wegstein"\ntol = 1e-12'):
    return REFERENCE.replace('method = "wegstein"', solver).replace(
        HEATER, 'in = "mixed"\nout = "cold"\n' + lines)


def read(text, **kw):
    return reflux.read_text(text, dir=FLOWSHEETS, **kw)


class Plain(reflux.Unit):
    """A heater's work by T, saying nothing of its derivatives."""

    def calculate(self, inlets, T):
        f = inlets[0]
        return reflux.Outlet(f.molar_flows, T=T, P=f.P)


class Sloped(Plain):
    """The same with its jacobian, or one with a mistake."""

    mistake = None
    calls = 0

    def jacobian(self, inlets, T):
        type(self).calls += 1
        f = inlets[0]
        nc = len(f.molar_flows)
        assert np.array_equal(f.vector, [*f.molar_flows, f.T, f.P, f.H])
        # Rows: the outlet's flows, T and P. Columns: the inlet's flows, T, P and H,
        # and the parameter T.
        j = np.zeros((nc + 2, nc + 4))
        j[:nc, :nc] = np.eye(nc)
        j[nc, nc + 3] = 1.0
        j[nc + 1, nc + 1] = 1.0
        if self.mistake == "a wrong number":
            j[0, 0] = 0.5
        if self.mistake == "a shape":
            return j[:, 1:]
        if self.mistake == "raises":
            raise ZeroDivisionError("no slopes")
        if self.mistake == "a parameter left out":
            return j[:, :-1]
        return j


class Duty(reflux.Unit):
    """A heater by its duty, which it says, through a drop in P with the flow."""

    def calculate(self, inlets, Q, drop):
        f = inlets[0]
        return reflux.Outcome([reflux.Outlet(f.molar_flows, P=f.P - drop * f.F, H=f.H + Q / f.F)],
                              duty=Q)

    def jacobian(self, inlets, Q, drop):
        f = inlets[0]
        nc = len(f.molar_flows)
        j = np.zeros((nc + 3, nc + 5))
        j[:nc, :nc] = np.eye(nc)
        j[nc, :nc] = -drop
        j[nc, nc + 1] = 1.0
        j[nc, nc + 4] = -f.F
        j[nc + 1, :nc] = -Q / f.F**2
        j[nc + 1, nc + 2] = 1.0
        j[nc + 1, nc + 3] = 1.0 / f.F
        j[nc + 2, nc + 3] = 1.0
        return j


class Mixer(reflux.Unit):
    """The mixer: its inlets together, at the lowest pressure of them."""

    def calculate(self, inlets):
        n = sum(f.molar_flows for f in inlets)
        return reflux.Outlet(n, P=min(f.P for f in inlets), H=sum(f.F * f.H for f in inlets) / n.sum())

    def jacobian(self, inlets):
        nc = len(inlets[0].molar_flows)
        n = sum(f.F for f in inlets)
        h = sum(f.F * f.H for f in inlets) / n
        low = min(range(len(inlets)), key=lambda k: inlets[k].P)
        j = np.zeros((nc + 2, len(inlets) * (nc + 3)))
        for k, f in enumerate(inlets):
            at = k * (nc + 3)
            j[:nc, at:at + nc] = np.eye(nc)
            j[nc, at + nc + 1] = float(k == low)
            j[nc + 1, at:at + nc] = (f.H - h) / n
            j[nc + 1, at + nc + 2] = f.F / n
        return j


def by_t(cls):
    return f'type = "python"\nclass = "{cls}"\nparameters = {{ T = "230 K" }}'


def test_derivatives_are_an_array_and_a_studys():
    fs = read(cooler('type = "heater"\noutlet_T = "230 K"'))
    with pytest.raises(reflux.BadArgument, match="solve it first"):
        fs.derivatives("gas.F", "feed.feed.T")
    fs.solve()
    d = fs.derivatives(OUTPUTS, [*FEEDS, "unit.cooler.outlet_T"])
    assert d.values.shape == (5, 4) and d.exact.all() and not d.errors.any()
    assert d.output_units == ["mol/s", "K", "W", "mol/s", "K"]
    assert d.input_units == ["K", "mol/s", "Pa", "K"]
    # What's plain without a solve: the cooler's outlet is at its T, and a flow in
    # proportion to the feed's is itself over it.
    assert d["cold.T", "unit.cooler.outlet_T"] == pytest.approx(1.0, abs=1e-12)
    gas = fs.solve().streams["gas"].F
    assert d["gas.F", "feed.feed.flow"] == pytest.approx(gas / fs.get("feed.feed.flow"), rel=1e-9)
    # A study's report of the same, at the same point.
    s = read(cooler('type = "heater"\noutlet_T = "230 K"') + f"""
[study.one]
vary = [{{ key = "feed.feed.T", values = ["300 K"] }}]
report = {{ {", ".join(f'o{i} = "{e}"' for i, e in enumerate(OUTPUTS))} }}
sensitivities = {{ outputs = [{", ".join(f'"o{i}"' for i in range(5))}], inputs = ["feed.feed.flow", "feed.feed.P"] }}
""")
    point = s.run_study().report["points"][0]["derivatives"]
    s.solve(warm=False)
    mine = s.derivatives(OUTPUTS, ["feed.feed.flow", "feed.feed.P"])
    assert [x["value"] for x in point] == mine.values.T.ravel().tolist()
    # One of each alone, as text.
    one = s.derivatives("gas.F", "feed.feed.P")
    assert one.values.shape == (1, 1) and one.values[0, 0] == mine["gas.F", "feed.feed.P"]
    # On more threads they're the same doubles, and on none there are none.
    more = s.derivatives(OUTPUTS, ["feed.feed.flow", "feed.feed.P"], workers=3)
    assert np.array_equal(more.values, mine.values)
    with pytest.raises(ValueError, match="workers is 0: 1 or more"):
        s.derivatives("gas.F", "feed.feed.P", workers=0)
    # Set since, it wants a solve.
    s.set({"feed.feed.T": 301.0})
    with pytest.raises(reflux.BadArgument, match="set since its last solution"):
        s.derivatives("gas.F", "feed.feed.P")
    for outputs, inputs, why in (("nothing.T", "feed.feed.P", "nothing"),
                                 ("gas.F", "feed.feed.X", "feed.feed")):
        s.solve()
        with pytest.raises(reflux.FlowsheetError, match=why):
            s.derivatives(outputs, inputs)


def test_what_has_no_derivative_says_why():
    # A square root at 0: infinite by the chain rule, and with nothing below it for a
    # difference. Beside it, one of 0 whatever the feed, which differences do give.
    fs = read(REFERENCE)
    fs.solve()
    d = fs.derivatives(["gas.F", "sqrt(feed.F - 100 mol/s)", "sqrt(gas.F - gas.F)"], "feed.feed.flow")
    assert np.isnan(d.values).tolist() == [[False], [True], [False]] and d.values[2, 0] == 0.0
    assert d.reasons[0] == d.reasons[2] == [""] and "the square root" in d.reasons[1][0]
    assert d.exact.tolist() == [[True], [False], [False]]
    assert d.notes[0] == [""] and "its derivative is infinite here" in d.notes[2][0]


def test_a_units_own_jacobian_is_the_heaters():
    heater = read(cooler('type = "heater"\noutlet_T = "230 K"'))
    heater.solve()
    want = heater.derivatives(OUTPUTS, [*FEEDS, "unit.cooler.outlet_T"])
    keys = [*FEEDS, "unit.cooler.parameters.T"]
    scale = np.abs(want.values).max(axis=1, keepdims=True)
    got = {}
    for cls in (Plain, Sloped):
        fs = read(cooler(by_t(cls.__name__)), units=[cls])
        fs.solve()
        got[cls] = fs.derivatives(OUTPUTS, keys)
    assert got[Sloped].exact.all()
    assert np.all(np.abs(got[Sloped].values - want.values) <= 1e-12 * scale)
    # Without one it's differenced, near enough, saying so and by how much it may be off.
    plain = got[Plain]
    assert not plain.exact.any(axis=0).any() or not plain.exact.all()
    assert np.all(np.abs(plain.values - want.values) <= 1e-6 * scale)
    assert any("cooler" in n for row in plain.notes for n in row)


def test_a_jacobian_of_none_is_none_given():
    class Undone(Sloped):
        jacobian = None
    notes = []
    for cls in (Undone, Plain):
        fs = read(cooler(by_t(cls.__name__)), units=[cls])
        fs.solve()
        d = fs.derivatives("cold.T", "unit.cooler.parameters.T")
        assert not d.exact[0, 0]
        notes += d.notes[0]
    assert notes[0] == notes[1] and "cooler" in notes[0]


def test_newton_takes_the_heaters_passes():
    def passes(fs):
        return [b["iterations"] for b in fs.solve(warm=False).report["blocks"]]
    heater = read(cooler('type = "heater"\noutlet_T = "230 K"', NEWTON))
    Sloped.calls = 0
    assert passes(read(cooler(by_t("Sloped"), NEWTON), units=[Sloped])) == passes(heater)
    assert Sloped.calls > 0
    # Substitution has no use for it.
    Sloped.calls = 0
    read(cooler(by_t("Sloped")), units=[Sloped]).solve()
    assert Sloped.calls == 0


def test_a_duty_two_parameters_and_an_outlet_by_its_enthalpy():
    text = cooler('type = "python"\nclass = "Duty"\nparameters = { Q = "-900 kW", drop = "2 kPa*s/mol" }')
    keys = [*FEEDS, "unit.cooler.parameters.Q", "unit.cooler.parameters.drop"]

    class Bare(reflux.Unit):
        calculate = Duty.calculate
    mine, plain = (read(text, units={"Duty": c}) for c in (Duty, Bare))
    mine.solve()
    plain.solve()
    a, b = mine.derivatives(OUTPUTS, keys), plain.derivatives(OUTPUTS, keys)
    assert a.exact.all() and not b.exact.all()
    scale = np.abs(a.values).max(axis=1, keepdims=True)
    assert np.all(np.abs(a.values - b.values) <= 1e-5 * scale)
    assert a["cooler.duty", "unit.cooler.parameters.Q"] == 1.0


@pytest.mark.parametrize("mistake, why", [
    ("a wrong number", "its jacobian isn't its calculate's: it moves outlet out's flow of "),
    ("a shape", "its jacobian failed: ValueError: jacobian gave an array of shape (7, 8): it "
                "should have 7 rows, and 8 columns, or 9 with the parameters'"),
    ("one dimension", "its jacobian failed: ValueError: jacobian gave an array of shape (7,): it should "),
    ("raises", "ZeroDivisionError: no slopes"),
])
def test_a_wrong_jacobian_fails_the_unit(mistake, why):
    class Wrong(Sloped):
        pass
    Wrong.mistake = mistake
    fs = read(cooler(by_t("Wrong"), NEWTON), units=[Wrong])
    if mistake == "a shape":
        # An array without its first column is one without the parameter's.
        Wrong.jacobian = lambda self, inlets, T: np.zeros((7, 7))
        why = why.replace("(7, 8)", "(7, 7)")
    if mistake == "one dimension":
        Wrong.jacobian = lambda self, inlets, T: np.zeros(7)
    with pytest.raises(reflux.SolveError) as e:
        fs.solve()
    assert why in str(e.value) and e.value.unit == "cooler" and e.value.kind == "unit_failed"
    if mistake == "raises":
        assert "in jacobian" in str(e.value) and "units.py" not in str(e.value)
    # Its calculate is right, so without Newton it solves, and its derivatives say why not.
    fs = read(cooler(by_t("Wrong")), units=[Wrong])
    fs.solve()
    d = fs.derivatives("gas.F", "feed.feed.T")
    assert not d.exact[0, 0] and "jacobian" in d.notes[0][0]


def test_a_mixer_of_two_inlets_is_the_mixer():
    # Each inlet its own, in the unit's order: the recycle's differs from the feed.
    text = cooler('type = "heater"\noutlet_T = "230 K"', NEWTON)
    want, mine = read(text), read(text.replace('type = "mixer"', 'type = "python"\nclass = "Mixer"'),
                                  units=[Mixer])
    a, b = want.solve(), mine.solve()
    assert np.allclose(a.streams["mixed"].molar_flows, b.streams["mixed"].molar_flows, rtol=1e-10)
    assert b.streams["mixed"].T == pytest.approx(a.streams["mixed"].T, rel=1e-10)
    a, b = (fs.derivatives(OUTPUTS, FEEDS) for fs in (want, mine))
    assert b.exact.all()
    assert np.all(np.abs(a.values - b.values) <= 1e-9 * np.abs(a.values).max(axis=1, keepdims=True))


def test_a_duty_given_wants_its_row():
    class Short(Duty):
        def jacobian(self, inlets, **kw):
            return super().jacobian(inlets, **kw)[:-1]
    text = cooler('type = "python"\nclass = "Short"\nparameters = { Q = "-900 kW", drop = "2 kPa*s/mol" }',
                  NEWTON)
    with pytest.raises(reflux.SolveError, match="it should have 8 rows, the last the duty's, and"):
        read(text, units=[Short]).solve()


def test_a_parameter_left_out_is_differenced():
    class Partly(Sloped):
        mistake = "a parameter left out"
    fs = read(cooler(by_t("Partly")), units=[Partly])
    fs.solve()
    d = fs.derivatives(OUTPUTS, ["feed.feed.T", "unit.cooler.parameters.T"])
    assert d.exact[:, 0].all() and not d.exact[:, 1].all()
    assert d["cold.T", "unit.cooler.parameters.T"] == pytest.approx(1.0, abs=1e-7)


def test_one_whose_jacobians_are_refused_is_closed(monkeypatch):
    # The library's refusal, which the package's own names never meet: what was loaded
    # goes with it, so the next call loads it again.
    fs = read(cooler(by_t("Sloped")), units=[Sloped])
    fs.close()
    with monkeypatch.context() as m:
        m.setattr(reflux.flowsheet._units, "with_jacobian", lambda units: ["Nobody"])
        with pytest.raises(reflux.RefluxError, match="Nobody"):
            fs.solve()
        assert fs._handle is None
    assert fs.solve().streams["cold"].T == pytest.approx(230.0)
