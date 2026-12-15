"""M12's C API from Python (step 14, exit criterion 11): Database.fluid's new
models, Fluid.envelope, Fluid.critical_points and Fluid.binary_diagram, and
the exit script, python/examples/envelopes.py. Its numbers are the V API's
bit for bit, against tools/capi_reference.v's "m12"; the rest is checked
from the claims: a dew line whose K pass through 1 where its two branches
meet, critical points between the compounds' own, a ternary's two liquids
in equilibrium."""

import importlib.util
import json
import os
import struct
import subprocess
import sys

import numpy as np
import pytest

import reflux
from support import ROOT

SCRIPT = ROOT / "python" / "examples" / "envelopes.py"
REFERENCE = os.environ.get("REFLUX_REFERENCE")

_spec = importlib.util.spec_from_file_location("envelopes", SCRIPT)
script = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(script)


def same(got, hs):
    """got's bits are exactly hs's (the hex of each double's)."""
    got = np.ascontiguousarray(np.asarray(got, dtype=np.float64)).ravel().view(np.uint64)
    want = np.array([int(h, 16) for h in hs], dtype=np.uint64)
    return np.array_equal(got, want)


def bits(h):
    return struct.unpack("<d", int(h, 16).to_bytes(8, "little"))[0]


@pytest.fixture(scope="module")
def db():
    with reflux.Database() as d:
        yield d


@pytest.fixture(scope="module")
def lines(db):
    return script.envelopes(db)


@pytest.fixture(scope="module")
def split(db):
    return script.lle(db)


@pytest.fixture(scope="module")
def diagram(db):
    return script.txy(db)


def test_the_new_models_by_name(db):
    for equation, names in (("LKP", ["methane", "ethane"]), ("cpa", ["water", "methanol"]),
                            ("PC-SAFT", ["methane", "propane"]), ("psrk", ["acetone", "water"])):
        with db.fluid(equation, names) as fl:
            assert fl.equation == equation.upper() and fl.nc == 2
            assert fl.mixing is None and fl.liquid is None
            assert all(c["parameters"] for c in fl.setup["components"])
    with db.fluid("SRK", ["acetone", "water"], mixing="MHV2") as fl:
        assert (fl.equation, fl.mixing, fl.liquid) == ("SRK with MHV2", "MHV2", "NRTL")
        assert fl.setup["liquid_pairs"][0]["source"]
    # CPA's combining rule is the one its pairs were fitted with: the file's
    # water–methanol pair's, ECR; a pair's k given by hand replaces the
    # file's pair, rule and all, so the rule is CPA's default, CR-1.
    with db.fluid("CPA", ["water", "methanol"]) as fl:
        assert fl.kij[0, 1] == -0.09 and fl.rule == "ECR"
    with db.fluid("CPA", ["water", "methanol"], overrides={("water", "methanol"): -0.05}) as fl:
        assert fl.kij[0, 1] == -0.05 and fl.rule == "CR-1"
        assert fl.setup["pairs"][0]["source"] == "given"
    with db.fluid("PR", ["acetone", "water"], mixing="WS", liquid="UNIQUAC",
                  overrides={("acetone", "water"): 0.25}) as fl:
        assert fl.mixing == "WS" and fl.kij[0, 1] == 0.25


def test_their_mistakes_are_refused(db):
    for kwargs, error, match in (
        ({"equation": "LKP", "alpha": "mathias_copeman"}, ValueError, "LKP has no α"),
        ({"equation": "CPA", "kij": False}, ValueError, "its parameter file's"),
        ({"equation": "LKP", "vapour": "PR"}, ValueError, "vapour is a γ–φ fluid's"),
        ({"equation": "PSRK", "overrides": {("acetone", "water"): 0.1}},
         reflux.BadArgument, "PSRK's pairs are its groups'"),
        ({"equation": "PR", "liquid": "NRTL"}, ValueError, "give mixing too"),
        ({"equation": "LKP", "mixing": "MHV2"}, ValueError, "a mixing rule is a cubic's"),
        ({"equation": "SRK", "mixing": "MHV3"}, ValueError, "no mixing rule 'MHV3'"),
        ({"equation": "SRK", "mixing": "HV", "liquid": "NRTX"}, ValueError, "no liquid"),
        ({"equation": "SRK", "mixing": "HV", "kij": True}, ValueError, "kij isn't a mixing"),
        ({"equation": "SRK", "mixing": "HV", "overrides": {("acetone", "water"): 0.1}},
         reflux.BadArgument, "Wong–Sandler's"),
        ({"equation": "PR", "mixing": "MHV2"}, reflux.DataError, "SRK alone"),
        ({"equation": "LKP", "poynting": False}, ValueError, "missing and poynting are a γ–φ"),
        ({"equation": "SRK", "mixing": "HV", "poynting": False}, ValueError,
         "poynting is a γ–φ fluid's"),
        ({"equation": "SRK", "mixing": "HV", "missing": "x"}, ValueError,
         "missing is 'refuse' or 'ideal'"),
    ):
        with pytest.raises(error, match=match):
            db.fluid(names=["acetone", "water"], **kwargs)
    # IAPWS-95's water has a code past the cubics', which the C API refuses.
    with pytest.raises(reflux.BadArgument, match="a mixing rule is a cubic's"):
        db.fluid("IAPWS-95", ["water"], mixing="HV")
    with pytest.raises(reflux.DataError):
        db.fluid("PC-SAFT", ["benzaldehyde", "methane"])
    with pytest.raises(reflux.DataError, match="doesn't list"):
        db.fluid("SRK", ["water", "n-hexane"], mixing="MHV2")
    db.fluid("SRK", ["water", "n-hexane"], mixing="MHV2", missing="ideal").close()


def test_an_envelope_goes_through_its_critical_point(lines):
    for model, (env, crit) in lines.items():
        assert env.T.size > 100 and env.complete, (model, env.ended)
        assert env.liquid.shape == env.vapour.shape == (env.T.size, 5)
        # From the dew points at 1 bar to the bubble points back at 1 bar.
        assert env.P[0] == pytest.approx(1e5, rel=1e-12) and env.P[-1] < 2e5
        assert np.allclose(env.vapour[0], script.GAS_Z / script.GAS_Z.sum(), atol=1e-12)
        assert np.allclose(env.liquid[-1], script.GAS_Z / script.GAS_Z.sum(), atol=1e-12)
        # One crossing, between the cricondenbar's T and the line's coldest.
        assert len(env.criticals) == 1
        tc, pc = env.criticals[0]
        assert env.T.min() < tc < env.cricondentherm[0] and pc < env.cricondenbar[1]
        # Where the two branches meet, their compositions agree.
        k = np.argmin(np.abs(env.T - tc) + np.abs(env.P - pc) / 1e5)
        assert np.abs(env.liquid[k] - env.vapour[k]).max() < 0.05
        if crit is not None:
            # Heidemann and Khalil's point is the line's own to within its
            # interpolation.
            assert crit[0].T == pytest.approx(tc, rel=2e-3) and crit[0].stable
            assert crit[0].P == pytest.approx(pc, rel=1e-2)


def test_critical_points_need_f_of_t_v_n(db):
    with db.fluid("LKP", ["methane", "ethane"]) as fl:
        with pytest.raises(reflux.DataError, match=r"critical points need F\(T, V, n\)"):
            fl.critical_points([0.5, 0.5])
    with db.fluid("PR", ["methane", "ethane"]) as fl:
        with pytest.raises(reflux.BadArgument, match="above 0"):
            fl.critical_points([1.0, 0.0])
        with pytest.raises(ValueError, match="one amount for each"):
            fl.critical_points([1.0])
        c = fl.critical_points([0.5, 0.5])
        assert len(c) == 1 and 190.0 < c[0].T < 306.0


def test_an_envelope_leaves_out_what_z_lacks(db):
    with db.fluid("PR", ["methane", "ethane", "propane"]) as fl:
        env = fl.envelope([0.0, 0.7, 0.3])
        assert (env.liquid[:, 0] == 0).all() and (env.vapour[:, 0] == 0).all()
        with db.fluid("PR", ["ethane", "propane"]) as two:
            alone = two.envelope([0.7, 0.3])
        assert np.array_equal(env.T, alone.T) and np.array_equal(env.liquid[:, 1:], alone.liquid)
        with pytest.raises(reflux.BadArgument, match="one compound"):
            fl.envelope([1.0, 0.0, 0.0])
        with pytest.raises(reflux.BadArgument, match="beta is 1.5"):
            fl.envelope([0.5, 0.3, 0.2], beta=1.5)


def test_what_an_envelope_reports(db):
    # The cases envelope/ and capi/'s tests hold, each a field the exit
    # script's lines leave at its usual value. CO₂–n-hexadecane on PR with
    # its bank's kᵢⱼ: the dew line of 90% CO₂ passes through a liquid–liquid
    # region, 19 points marked metastable; its arrays are read-only.
    with db.fluid("PR", ["carbon dioxide", "n-hexadecane"]) as fl:
        env = fl.envelope([0.9, 0.1])
        assert env.complete and int(env.metastable.sum()) == 19
        for a in (env.T, env.P, env.liquid, env.vapour, env.metastable):
            with pytest.raises(ValueError, match="read-only"):
                a[0] = a[0]
        # From 2 bar, the line's first point is there.
        assert fl.envelope([0.9, 0.1], p_start=2e5).P[0] == pytest.approx(2e5, rel=1e-12)
        with pytest.raises(ValueError, match="z is needed"):
            fl.envelope(None)
    # LKP's methane–n-decane at half each: the dew line leaves Lee and
    # Kesler's range before its critical point.
    with db.fluid("LKP", ["methane", "n-decane"]) as fl:
        env = fl.envelope([0.5, 0.5])
        assert not env.complete and env.ended
    # CO₂–n-decane on PR with kᵢⱼ 0.114 at 95% CO₂: two critical points,
    # each inside a liquid–liquid region, unstable.
    with db.fluid("PR", ["carbon dioxide", "n-decane"],
                  overrides={("carbon dioxide", "n-decane"): 0.114}) as fl:
        cs = fl.critical_points([0.95, 0.05])
        assert len(cs) == 2 and not any(c.stable for c in cs)
    # Acetone–chloroform on NRTL: a maximum-boiling azeotrope at 1 atm.
    with db.fluid("NRTL", ["acetone", "chloroform"]) as fl:
        d = fl.binary_diagram("acetone", "chloroform", P=101325.0)
        assert len(d.azeotropes) == 1 and not d.azeotropes[0].minimum_boiling
        with pytest.raises(ValueError, match="not both"):
            fl.binary_diagram("acetone", "chloroform", T=330.0, P=101325.0)


def test_the_lle_is_two_liquids_in_equilibrium(db, split):
    assert split.ok.all()
    two = split.phases == 2
    assert two.sum() >= 20
    # Each split's liquids: one hexane-rich, the other water- or
    # methanol-rich (methanol and n-hexane are partly miscible at 25 °C,
    # below their upper critical solution temperature, about 42 °C), their
    # fugacities equal over the compounds present, every compound's balance
    # closed.
    with db.fluid("CPA", script.LLE_NAMES) as fl:
        for i in np.flatnonzero(two):
            x1, x2 = split.liquid.x[i], split.liquid2.x[i]
            assert sorted([np.argmax(x1) == 2, np.argmax(x2) == 2]) == [False, True]
            p1 = fl.props(script.LLE_T, script.LLE_P, x1, root="liquid")
            p2 = fl.props(script.LLE_T, script.LLE_P, x2, root="liquid")
            on = script.LLE_FEEDS[i] > 0
            assert np.allclose(np.log(x1[on]) + p1.ln_phi[on], np.log(x2[on]) + p2.ln_phi[on],
                               atol=1e-8)
            z = script.LLE_FEEDS[i] / 10
            b = split.liquid.fraction[i]
            assert np.allclose(b * x1 + (1 - b) * x2, z, atol=1e-10)


def test_the_binary_diagram_finds_its_azeotrope(diagram):
    assert diagram.components == ("Acetone", "Methanol") and diagram.kind == "txy"
    assert len(diagram.azeotropes) == 1
    a = diagram.azeotropes[0]
    assert a.minimum_boiling and 0.75 < a.x < 0.85
    for b in diagram.branches:
        # Each branch starts from a pure compound at its boiling point, and
        # boils below both ends' only at the azeotrope.
        assert b.start in diagram.components
        assert b.T.min() >= a.T - 1e-6


def test_the_script_draws_its_figure(tmp_path):
    if not REFERENCE:
        pytest.importorskip("matplotlib")
    out = tmp_path / "figure.png"
    env = {**os.environ, "PYTHONPATH": str(ROOT / "python"), "PYTHONIOENCODING": "utf-8"}
    r = subprocess.run([sys.executable, str(SCRIPT), str(out)], env=env, capture_output=True,
                       text=True, encoding="utf-8", timeout=900)
    assert r.returncode == 0, f"exit {r.returncode}\n{r.stdout}\n{r.stderr}"
    lines = r.stdout.splitlines()
    assert [ln.split(":")[0] for ln in lines[:4]] == ["PR", "LKP", "PC-SAFT", "CPA"]
    assert "Heidemann and Khalil" in lines[0] and "Heidemann" not in lines[1]
    assert lines[4].startswith("azeotrope: x acetone 0.8")
    assert lines[-1] == f"wrote {out}"
    png = out.read_bytes()
    assert png[:8] == b"\x89PNG\r\n\x1a\n"
    assert struct.unpack(">II", png[16:24]) == (1760, 550)


@pytest.mark.skipif(not REFERENCE, reason="tools/python.vsh test writes the V reference")
def test_its_numbers_are_the_v_apis(lines, split, diagram, db):
    with open(REFERENCE, encoding="utf-8") as f:
        ref = json.load(f)["m12"]
    for model, (env, crit) in lines.items():
        want = ref["envelopes"][model]
        assert same(env.T, want["t"]) and same(env.P, want["p"]), model
        assert same(env.liquid, want["liquid"]) and same(env.vapour, want["vapour"]), model
        assert env.metastable.tolist() == want["metastable"]
        assert same([x for c in env.criticals for x in c], want["criticals"])
        assert env.ended == want["ended"] and env.complete == want["complete"]
        if crit is None:
            assert model not in ref["critical_points"]
            continue
        cs = ref["critical_points"][model]
        assert len(crit) == len(cs)
        for c, w in zip(crit, cs):
            assert same([c.T, c.P, c.V], [w["t"], w["p"], w["v"]]) and c.stable == w["stable"]
    # The diagrams, the script's T–x–y and a P–x–y the other way round.
    with db.fluid("SRK", script.TXY_NAMES, mixing="MHV2", liquid="NRTL") as fl:
        pxy = fl.binary_diagram(2, 0, T=330.0)
    for d, w in zip((diagram, pxy), ref["diagrams"]):
        assert d.kind == w["kind"] and same([d.at], [w["at"]])
        assert len(d.branches) == len(w["branches"])
        for b, wb in zip(d.branches, w["branches"]):
            assert b.start == wb["from"] and b.end == wb["end"]
            for name in ("x", "y", "T", "P"):
                assert same(getattr(b, name), wb[name.lower()]), name
        assert len(d.azeotropes) == len(w["azeotropes"])
        for a, wa in zip(d.azeotropes, w["azeotropes"]):
            assert same([a.x, a.T, a.P], [wa["x"], wa["t"], wa["p"]])
    # The ternary's flashes.
    assert len(ref["lle"]) == split.status.size
    for i, p in enumerate(ref["lle"]):
        assert split.status[i] == p["status"] and split.phases[i] == p["n_phases"]
        assert same([split.beta[i], split.t[i], split.p[i], split.h[i], split.s[i], split.v[i]],
                    p["out"]), i
        for view, name in ((split.liquid, "liquid"), (split.vapor, "vapor"),
                           (split.liquid2, "liquid2")):
            assert same(view.x[i], p["x_" + name]), (i, name)
