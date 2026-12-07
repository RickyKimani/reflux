"""Units written in Python (M10b steps 7 and 8, criterion 7): a reflux.Unit
doing a heater's work is the heater's flowsheet bit for bit inside a
recycle; one using SciPy converges; one that reacts is checked on its
elements; a study over one runs on workers and 8 Python threads solve their
own at once, each the serial answer; and whatever calculate raises or gives
that reflux can't use is the unit's failure, saying what, never a crash."""

import math
import threading

import numpy as np
import pytest
from scipy.optimize import brentq

import reflux
from support import ROOT

FLOWSHEETS = ROOT / "testdata" / "flowsheets"
REFERENCE = (FLOWSHEETS / "reference.toml").read_text(encoding="utf-8").replace(
    "format = 1", "format = 7")
HEATER = 'type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"'
assert HEATER in REFERENCE


def cooler(lines):
    """The reference flowsheet with its cooler's specification replaced."""
    return REFERENCE.replace(HEATER, 'in = "mixed"\nout = "cold"\n' + lines)


def read(text, **kw):
    return reflux.read_text(text, dir=FLOWSHEETS, **kw)


def as_python(report):
    """A heater's report as a python unit's: the cooler's type alone."""
    return report.replace('"name": "cooler",\n      "type": "heater"',
                          '"name": "cooler",\n      "type": "python"')


class ByT(reflux.Unit):
    """A heater's work by T: the inlet's flows at T and its P."""

    def calculate(self, inlets, T):
        f = inlets[0]
        return reflux.Outlet(f.molar_flows, T=T, P=f.P)


class ByDuty(reflux.Unit):
    """A heater's work by duty, by its own arithmetic: H + Q/F at its P."""

    def calculate(self, inlets, Q):
        f = inlets[0]
        return reflux.Outlet(f.molar_flows, P=f.P, H=f.H + Q / f.F)


@pytest.mark.parametrize("heater, python", [
    ('type = "heater"\noutlet_T = "230 K"',
     'type = "python"\nclass = "ByT"\nparameters = { T = "230 K" }'),
    ('type = "heater"\nduty = "-1.5 MW"',
     'type = "python"\nclass = "ByDuty"\nparameters = { Q = "-1.5 MW" }'),
], ids=["T", "duty"])
def test_a_python_heater_is_the_heaters_flowsheet(heater, python):
    want = read(cooler(heater)).solve().json
    got = read(cooler(python), units=[ByT, ByDuty]).solve().json
    assert got == as_python(want) and got != want


class ToDuty(reflux.Unit):
    """Cools to a duty by Brent's method on T, H(T) by the package's own PT
    flash of the same fluid: NumPy, SciPy and the C API from inside a
    callback."""

    fluid = None

    def calculate(self, inlets, Q):
        f = inlets[0]
        z = f.mole_fractions

        def gap(T):
            return f.F * (float(self.fluid.flash_pt(T, f.P, z).h) - f.H) - Q

        T = brentq(gap, 150.0, f.T, xtol=1e-12, rtol=4 * np.finfo(float).eps)
        return reflux.Outlet(f.molar_flows, T=T, P=f.P)


def test_a_unit_using_scipy_converges_inside_a_recycle():
    db = reflux.Database()
    ToDuty.fluid = db.fluid("PR", ["methane", "ethane", "propane", "n-butane", "n-pentane"])
    heater = read(cooler('type = "heater"\nduty = "-1.5 MW"')).solve()
    sol = read(cooler('type = "python"\nclass = "ToDuty"\nparameters = { Q = "-1.5 MW" }'),
               units=[ToDuty]).solve()
    # Its duty is the energy balance's, which Brent's T meets to its
    # tolerance; the heater's PH flash meets it to its own.
    duty = sol.units["cooler"]["energy"][0]["rate"]
    assert abs(duty + 1.5e6) <= 1e-6 * 1.5e6, duty
    assert abs(sol.streams["cold"].T - heater.streams["cold"].T) <= 1e-7


class Burner(reflux.Unit):
    """CH4 + 2 O2 = CO2 + 2 H2O, every CH4 burnt, at T: methane, oxygen,
    carbon dioxide, water and nitrogen."""

    def calculate(self, inlets, T, extra=0.0):
        n = inlets[0].molar_flows
        out = n + n[0] * np.array([-1.0, -2.0, 1.0, 2.0, 0.0])
        out[2] += extra
        return reflux.Outcome([reflux.Outlet(out, T=T, P=inlets[0].P)],
                              warnings=["every CH4 burnt"])


BURNER = """format = 7

[components]
names = ["methane", "oxygen", "carbon dioxide", "water", "nitrogen"]

[model]
equation = "PR"

[feed.air]
T = "300 K"
P = "1 bar"
molar_flows = { methane = "1 mol/s", oxygen = "3 mol/s", nitrogen = "10 mol/s" }

[unit.burner]
type = "python"
class = "Burner"
in = "air"
out = "flue"
reacts = true
parameters = { T = "1500 K" }
"""


def test_a_unit_that_reacts_is_checked_on_its_elements():
    sol = read(BURNER, units=[Burner]).solve()
    u = sol.units["burner"]
    assert u["balance"]["component"] <= 1e-15 and u["balance"]["energy"] <= 1e-15
    assert u["warnings"] == ["every CH4 burnt"]
    assert sol.streams["flue"].T == 1500.0
    # Said not to react, its components don't balance; said to, its
    # elements must: CO2 from nothing doesn't.
    for text in (BURNER.replace("reacts = true\n", ""),
                 BURNER.replace('{ T = "1500 K" }', '{ T = "1500 K", extra = 0.01 }')):
        with pytest.raises(reflux.SolveError) as e:
            read(text, units=[Burner]).solve()
        assert e.value.kind == "unbalanced" and e.value.unit == "burner"


def test_a_study_over_a_python_unit_runs_on_workers():
    report = {"cold": "cold.T", "duty": "cooler.duty", "gas": "gas.F"}
    values = [f"{t} K" for t in np.linspace(220.0, 240.0, 9)]
    heater = read(cooler('type = "heater"\noutlet_T = "230 K"'))
    want = heater.sweep({"unit.cooler.outlet_T": values}, report, workers=1)
    fs = read(cooler('type = "python"\nclass = "ByT"\nparameters = { T = "230 K" }'),
              units=[ByT])
    for workers in (1, 4):
        got = fs.sweep({"unit.cooler.parameters.T": values}, report, workers=workers)
        assert got.status == ["solved"] * 9
        assert np.array_equal(got.outputs, want.outputs) and np.array_equal(got.inputs, want.inputs)


def test_eight_threads_solve_their_own_flowsheets_with_python_units():
    # Criterion 10 with a Python unit: each thread's answers the serial ones,
    # bit for bit.
    temperatures = [220.0 + 2.5 * k for k in range(8)]
    text = cooler('type = "python"\nclass = "ByT"\nparameters = { T = "230 K" }')

    def answers(t):
        fs = read(text, units=[ByT])
        fs.set({"unit.cooler.parameters.T": t})
        return [fs.solve(warm=False).json, fs.solve().json]

    serial = [answers(t) for t in temperatures]
    got = [None] * len(temperatures)
    failures = []

    def run(k):
        try:
            for _ in range(3):
                got[k] = answers(temperatures[k])
                assert got[k] == serial[k]
        except BaseException as e:  # noqa: BLE001
            failures.append((k, e))

    threads = [threading.Thread(target=run, args=(k,)) for k in range(8)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert not failures, failures
    assert got == serial


class Capture(reflux.Unit):
    """Keeps what it was given, and does ByT's work."""

    given = []

    def calculate(self, inlets, **parameters):
        Capture.given.append((self.name, inlets, parameters))
        return ByT.calculate(self, inlets, parameters["T"])


def test_an_inlet_is_its_flash():
    text = """format = 7

[components]
names = ["methane", "ethane", "propane", "n-butane", "n-pentane"]

[model]
equation = "PR"

[feed.feed]
T = "230 K"
P = "30 bar"
molar_flows = { methane = "70 mol/s", ethane = "10 mol/s", propane = "8 mol/s", n-butane = "7 mol/s", n-pentane = "5 mol/s" }

[unit.warm]
type = "python"
class = "Capture"
in = "feed"
out = "warmed"
parameters = { T = "300 K", n = 3, V = "2 L" }
"""
    Capture.given = []
    sol = read(text, units=[Capture]).solve()
    assert sol.streams["warmed"].T == 300.0
    name, inlets, parameters = Capture.given[-1]
    assert name == "warm" and parameters == {"T": 300.0, "n": 3.0, "V": 2e-3}
    (f,) = inlets
    fl = reflux.Database().fluid("PR", ["methane", "ethane", "propane", "n-butane", "n-pentane"])
    r = fl.flash_pt(230.0, 30e5, f.mole_fractions)
    assert np.array_equal(f.molar_flows, [70.0, 10, 8, 7, 5]) and f.F == 100.0
    assert (f.T, f.P) == (230.0, 30e5)
    assert (f.vapour_fraction, f.H, f.S, f.V) == (float(r.beta), float(r.h), float(r.s),
                                                   float(r.v))
    assert sorted(f.phases) == ["liquid", "vapour"]
    for label, view in (("liquid", r.liquid), ("vapour", r.vapor)):
        ph = f.phases[label]
        assert (ph.fraction, ph.V, ph.H, ph.S) == (float(view.fraction), float(view.v),
                                                   float(view.h), float(view.s))
        assert np.array_equal(ph.mole_fractions, view.x)
    # Its stream in the report is the same state.
    assert sol.streams["feed"].H == f.H and sol.streams["feed"].vapour_fraction == f.vapour_fraction


class Counted(ByT):
    """ByT counting the instances made and each one's calls."""
    made = []

    def __init__(self, name):
        super().__init__(name)
        self.calls = 0
        Counted.made.append(self)

    def calculate(self, inlets, T):
        self.calls += 1
        return ByT.calculate(self, inlets, T)


def test_one_instance_is_made_for_a_unit_and_kept():
    # The recycle calls the cooler many times, and a second solve again: all
    # on the one instance, made by its name the first time.
    Counted.made = []
    fs = read(cooler('type = "python"\nclass = "Counted"\nparameters = { T = "230 K" }'),
              units=[Counted])
    fs.solve()
    (unit,) = Counted.made
    first = unit.calls
    assert unit.name == "cooler" and first > 1
    fs.solve()
    assert Counted.made == [unit] and unit.calls > first


def test_an_inlet_at_its_bubble_point_has_its_incipient_vapour():
    # A phase is in an inlet if its flash gave it, at fraction 0 too.
    text = """format = 7

[components]
names = ["propane", "n-butane"]

[model]
equation = "PR"

[feed.feed]
P = "10 bar"
vapour_fraction = 0
molar_flows = { propane = "4 mol/s", n-butane = "6 mol/s" }

[unit.warm]
type = "python"
class = "Capture"
in = "feed"
out = "warmed"
parameters = { T = "300 K" }
"""
    Capture.given = []
    read(text, units=[Capture]).solve()
    (f,) = Capture.given[-1][1]
    fl = reflux.Database().fluid("PR", ["propane", "n-butane"])
    r = fl.flash_pvf(10e5, 0.0, f.mole_fractions)
    assert f.vapour_fraction == 0.0 and sorted(f.phases) == ["liquid", "vapour"]
    assert f.phases["vapour"].fraction == 0.0
    assert np.array_equal(f.phases["vapour"].mole_fractions, r.vapor.x)


def test_a_closed_flowsheets_classes_are_released():
    # Each load registers its classes under fresh contexts, and closing the
    # flowsheet forgets them, so their instances can go.
    before = set(reflux.units._contexts)
    fs = read(cooler('type = "python"\nclass = "ByT"\nparameters = { T = "230 K" }'),
              units=[ByT])
    fs.solve()
    assert len(set(reflux.units._contexts) - before) == 1
    fs.close()
    assert set(reflux.units._contexts) == before


def test_an_inlets_f_adds_its_flows_in_order():
    # As reflux's numeric.sum does, so a heater's H + Q/F is reflux's to the
    # bit. One then eight half-ulps: in order each rounds away, to exactly 1;
    # NumPy's sum (eight accumulators) and Python's sum (compensated) both
    # keep them, 1 + 4 ulps.
    flows = [1.0] + [2.0**-53] * 8
    nc = len(flows)
    row = np.array(flows + [0.0, 300.0, 1e5, 0.0, 0.0, 1e-3]
                   + [math.nan] * (3 * (4 + nc)))
    f = reflux.Inlet(row, nc)
    assert f.F == 1.0 and float(np.sum(f.molar_flows)) != 1.0 and sum(flows) != 1.0
    assert f.phases == {}


class Wrong(reflux.Unit):
    """A mistake each, by its parameter."""

    def calculate(self, inlets, mistake):
        f = inlets[0]
        ok = reflux.Outlet(f.molar_flows, T=300.0, P=f.P)
        match int(mistake):
            case 0:
                return 1 / 0
            case 1:
                return [ok, ok]
            case 2:
                return reflux.Outlet(f.molar_flows[1:], T=300.0, P=f.P)
            case 3:
                return None
            case 4:
                return "out"
            case 5:
                return reflux.Outlet(f.molar_flows, T=float("nan"), P=f.P)
            case 6:
                return reflux.Outlet(f.molar_flows * np.array([1, 1, -1, 1, 1]), T=300.0, P=f.P)
            case 7:
                return reflux.Outlet(f.molar_flows, T=300.0, H=1.0, P=f.P)
            case 8:
                return reflux.Outcome([ok], duty=1e5)
            case 9:
                return ok
            case 10:
                # Its own flowsheet, from inside its own solve.
                Wrong.flowsheet.solve()
            case 11:
                raise KeyboardInterrupt
            case 12:
                return [{"T": 300.0}]


def wrong(mistake):
    text = cooler(f'type = "python"\nclass = "Wrong"\nparameters = {{ mistake = {mistake} }}')
    fs = read(text, units=[Wrong])
    Wrong.flowsheet = fs
    try:
        fs.solve()
    except reflux.SolveError as e:
        return e.kind, e.unit, e.reason
    return "solved", None, None


@pytest.mark.parametrize("mistake, kind, says", [
    (0, "unit_failed", ['Traceback (most recent call last):\n  File "', 'in calculate\n',
                        "return 1 / 0", "ZeroDivisionError: division by zero"]),
    (1, "unit_failed", ["ValueError: calculate gave 2 outlets, for the unit's 1 outlet port"]),
    (2, "unit_failed", ["ValueError: outlet 0 has 4 molar flows, for 5 compounds"]),
    (3, "unit_failed", ["TypeError: calculate returned None: it should return its outlets, a "
                        "reflux.Outlet each, or a reflux.Outcome"]),
    (4, "unit_failed", ["TypeError: calculate returned a str: it should return its outlets"]),
    (5, "unit_failed", ["outlet out's T is nan K"]),
    (6, "unit_failed", ["outlet out's flow of Propane is -"]),
    (7, "unit_failed", ["TypeError: an outlet is given by T and P, or by P and H: one of T and H"]),
    (8, "unbalanced", ["it closes to 0.0 of its flow and "]),
    (10, "unit_failed", ["reflux._native.Busy: ", "in use by another call"]),
    (11, "unit_failed", ['Traceback (most recent call last):\n  File "', "in calculate\n",
                         "raise KeyboardInterrupt", "\nKeyboardInterrupt"]),
    (12, "unit_failed", ["TypeError: outlet 0 is a dict, not a reflux.Outlet"]),
])
def test_what_a_unit_gives_that_reflux_cant_use_is_its_failure(mistake, kind, says):
    k, unit, reason = wrong(mistake)
    assert (k, unit) == (kind, "cooler"), reason
    for s in says:
        assert s in reason, reason
    # The package's own frames aren't the user's to read: its checks are a
    # line, calculate's exception its traceback from calculate down.
    assert "in _call" not in reason and "in _dispatch" not in reason
    if mistake in (1, 2, 3, 4, 12):
        assert "\n" not in reason
    assert wrong(9)[0] == "solved"


def test_a_units_class_is_registered():
    text = cooler('type = "python"\nclass = "ByT"\nparameters = { T = "230 K" }')
    with pytest.raises(reflux.LoadError) as e:
        read(text)
    assert e.value.reason == "no class ByT is registered: none is" and e.value.key == "unit.cooler.class"
    with pytest.raises(reflux.LoadError) as e:
        read(text, units=[ByDuty])
    assert e.value.reason == "no class ByT is registered: ByDuty is"
    # By another name, as the file gives it.
    assert read(text, units={"ByT": Capture}).solve().status == "solved"
    # One class alone, not in a list.
    assert read(text, units=ByT).solve().status == "solved"
    with pytest.raises(TypeError, match="should subclass reflux.Unit"):
        read(text, units={"ByT": object})
    with pytest.raises(TypeError, match="should subclass reflux.Unit"):
        read(text, units=[lambda inlets: inlets])
    # Registered later, the flowsheet loads again.
    fs = reflux.Flowsheet(["methane", "n-butane"], model="PR")
    fs.feed("feed", T="250 K", P="20 bar", flow="10 mol/s",
            mole_fractions={"methane": 0.6, "n-butane": 0.4})
    fs.add("python", "warm", class_=ByT, in_="feed", out="hot", parameters={"T": "350 K"})
    assert 'class = "ByT"' in fs.to_toml()
    assert fs.solve().streams["hot"].T == 350.0
    assert list(fs.units) == ["ByT"]
