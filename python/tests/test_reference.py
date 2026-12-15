"""The C API against the V API, bit for bit (M10a, D12 and exit criterion 3).
tools/capi_reference.v, built by tools/python.vsh with the library's own
compiler and flags, writes the V API's answers for a reference set of states
covering every function; here the package computes them again, through the
library, and every bit must agree: values, NaN where there's no answer,
statuses, phases and the text the library writes. Bits can differ between
compilers and between maths libraries, so the two must come from one build,
and the reference is never committed. Run through `v run tools/python.vsh
test`, which sets REFLUX_REFERENCE; without it, these tests are skipped."""

import json
import os
import struct

import numpy as np
import pytest

import reflux
from reflux import _native, points

PATH = os.environ.get("REFLUX_REFERENCE")
pytestmark = pytest.mark.skipif(not PATH, reason="tools/python.vsh test writes the V reference")


def value(h):
    """A double from the hex of its bits."""
    return struct.unpack("<d", int(h, 16).to_bytes(8, "little"))[0]


def values(hs):
    return np.array([value(h) for h in hs], dtype=np.float64)


def same(got, hs):
    """got's bits are exactly hs's."""
    got = np.ascontiguousarray(np.asarray(got, dtype=np.float64)).ravel().view(np.uint64)
    want = np.array([int(h, 16) for h in hs], dtype=np.uint64)
    return np.array_equal(got, want)


@pytest.fixture(scope="module")
def ref():
    with open(PATH, encoding="utf-8") as f:
        return json.load(f)


@pytest.fixture(scope="module")
def db():
    with reflux.Database() as d:
        yield d


def gamma_phi(c):
    """Whether a reference fluid is γ–φ (ABI 2): its equation is a liquid's."""
    return c["equation"].upper() in _native.LIQUIDS


def no_helmholtz(c):
    """Whether a reference fluid has no F(T, V, n): IF97's phases, a γ–φ
    fluid's, LKP's (M12)."""
    return c["equation"] in ("IF97", "LKP") or gamma_phi(c)


def fluid_of(db, c):
    if c.get("mixing"):
        # A cubic with an EoS/Gᴱ rule (M12): pairs its liquid's, overrides
        # Wong–Sandler's kᵢⱼ.
        keys = {"NRTL": ("tau_ab", "tau_ba", "alpha"), "UNIQUAC": ("tau_ab", "tau_ba")}
        pairs = {(p[0], p[1]): dict(zip(keys[c["liquid"]], p[2:])) for p in c["pairs"]}
        overrides = {(a, b): value(k) for (a, b), k in zip(c["overrides"], c["ks"])}
        return db.fluid(c["equation"], c["names"], mixing=c["mixing"], liquid=c["liquid"],
                        pairs=pairs, overrides=overrides)
    if gamma_phi(c):
        keys = {"NRTL": ("tau_ab", "tau_ba", "alpha"), "UNIQUAC": ("tau_ab", "tau_ba")}
        pairs = {(p[0], p[1]): dict(zip(keys[c["equation"]], p[2:])) for p in c["pairs"]}
        return db.fluid(c["equation"], c["names"], kij=c["kij"],
                        vapour=None if c["vapour"] == "ideal gas" else c["vapour"],
                        poynting=c["poynting"], henry=c["henry"],
                        missing="ideal" if c["ideal"] else "refuse", pairs=pairs)
    overrides = {(a, b): value(k) for (a, b), k in zip(c["overrides"], c["ks"])}
    return db.fluid(c["equation"], c["names"], alpha=c["alpha"], kij=c["kij"], overrides=overrides)


def test_the_reference_has_abi_2s_fluids(ref):
    # IF97, γ–φ fluids, two liquids and three phases are all in it.
    equations = {c["equation"] for c in ref["fluids"]}
    assert {"IAPWS-95", "IF97", "NRTL", "UNIQUAC"} <= equations
    # And M12's: LKP, CPA, PC-SAFT, PSRK and two EoS/Gᴱ rules.
    assert {"LKP", "CPA", "PC-SAFT", "PSRK"} <= equations
    assert {c["mixing"] for c in ref["fluids"]} >= {"MHV2", "WS"}
    flashes = [p for c in ref["fluids"] for p in c["flash"]]
    assert any(p["n_phases"] == 3 for p in flashes)
    assert any(p["n_phases"] == 2 and not np.isnan(value(p["liquid2"][0])) for p in flashes)


def test_the_text_is_the_v_apis(ref, db):
    for c in ref["fluids"]:
        with fluid_of(db, c) as f:
            assert _native.text_out(_native.lib.reflux_fluid_setup, f.handle) == c["setup"]
    for name, text in ref["compounds"].items():
        assert _native.text_out(_native.lib.reflux_compound, db.handle, name.encode()) == text


def test_properties_are_the_v_apis(ref, db):
    checked = 0
    for c in ref["fluids"]:
        with fluid_of(db, c) as f:
            for root in ("liquid", "vapor", "stable"):
                pts = [p for p in c["props"] if p["root"] == root]
                r = f.props(values([p["t"] for p in pts]), values([p["p"] for p in pts]),
                            np.array([values(p["z"]) for p in pts]), root=root)
                for i, p in enumerate(pts):
                    at = f"{c['names']} {root} point {i}"
                    assert r.status[i] == p["status"], at
                    assert same([getattr(r, n)[i] for n in _native.PROPS], p["values"]), at
                    assert same(r.ln_phi[i], p["ln_phi"]) and r.phase[i] == p["phase"], at
                    checked += 1
    assert checked == len(ref["fluids"]) * 3 * 20
    # A γ–φ liquid is incompressible: no cv nor w, at a point that's answered.
    assert any(gamma_phi(c) and p["status"] == 0 and np.isnan(value(p["values"][8]))
               for c in ref["fluids"] for p in c["props"])


def test_vapour_pressures_are_the_v_apis(ref, db):
    checked = 0
    for c in ref["fluids"]:
        with fluid_of(db, c) as f:
            if gamma_phi(c) or c["equation"] == "LKP":
                # None of the fluid's own: the call is refused (ABI 2; LKP's
                # has no F(T, V, n), M12).
                assert c["psat"] == []
                with pytest.raises(reflux.DataError, match="a vapour pressure needs a pure fluid"):
                    f.psat(300.0, 0)
                continue
            for j in range(len(c["names"])):
                pts = [p for p in c["psat"] if p["component"] == j]
                r = f.psat(values([p["t"] for p in pts]), j)
                for i, p in enumerate(pts):
                    assert r.status[i] == p["status"] and same([r.p[i]], [p["p"]])
                    checked += 1
    assert checked == 4 * sum(len(c["names"]) for c in ref["fluids"]
                              if not gamma_phi(c) and c["equation"] != "LKP")


def test_stability_is_the_v_apis(ref, db):
    for c in ref["fluids"]:
        with fluid_of(db, c) as f:
            pts = c["stability"]
            r = f.stability(values([p["t"] for p in pts]), values([p["p"] for p in pts]),
                            np.array([values(p["z"]) for p in pts]))
            for i, p in enumerate(pts):
                assert r.status[i] == p["status"] and r.stable[i] == (p["stable"] == 1)
                assert same([r.tm[i]], [p["tm"]]) and same(r.w[i], p["w"])


def test_transport_is_the_v_apis(ref, db):
    # M5b's criterion 11: every value, its status, and each point's reasons.
    checked = 0
    for c in ref["fluids"]:
        with fluid_of(db, c) as f:
            for label in ("liquid", "vapor", "liquid2"):
                pts = [p for p in c["transport"] if p["label"] == label]
                r = f.transport(values([p["t"] for p in pts]), values([p["p"] for p in pts]),
                                np.array([values(p["z"]) for p in pts]), phase=label)
                for i, p in enumerate(pts):
                    at = f"{c['names']} {label} point {i}"
                    assert r.status[i].tolist() == p["status"], at
                    assert same([getattr(r, n)[i] for n in r.PROPERTIES], p["values"]), at
                    assert r.reason(i) == p["reason"], at
                    checked += 1
    assert checked == len(ref["fluids"]) * 3 * 20


def test_every_flash_is_the_v_apis(ref, db):
    seen = {}
    for c in ref["fluids"]:
        with fluid_of(db, c) as f:
            for spec in _native.FLASHES:
                pts = [p for p in c["flash"] if p["spec"] == spec]
                if not pts:
                    continue
                r = points.flash(f, spec, values([p["a"] for p in pts]), values([p["b"] for p in pts]),
                                 np.array([values(p["z"]) for p in pts]))
                for i, p in enumerate(pts):
                    at = f"{c['names']} {spec} point {i}"
                    assert r.status[i] == p["status"] and r.phases[i] == p["n_phases"], at
                    assert same([getattr(r, n)[i] for n in _native.FLASH_VALUES], p["out"]), at
                    for view, name in ((r.liquid, "liquid"), (r.vapor, "vapor"),
                                       (r.liquid2, "liquid2")):
                        assert same([view.fraction[i], view.v[i], view.h[i], view.s[i]], p[name]), at
                        assert same(view.x[i], p["x_" + name]), at
                    seen[spec] = seen.get(spec, 0) + (p["status"] == 0)
    # Every flash has answers among them, not only failures.
    assert set(seen) == set(_native.FLASHES) and all(n > 0 for n in seen.values()), seen


def test_tv_and_uv_need_f_of_t_v_n(ref, db):
    # IF97's phases and a γ–φ fluid's have none (ABI 2): the reference has no
    # TV or UV point for them, and the call is refused as a whole.
    for c in ref["fluids"]:
        if not no_helmholtz(c):
            continue
        assert not any(p["spec"] in ("tv", "uv") for p in c["flash"])
        with fluid_of(db, c) as f:
            z = [1.0 / f.nc] * f.nc
            for name, call in (("TV", f.flash_tv), ("UV", f.flash_uv)):
                with pytest.raises(reflux.BadArgument, match=f"a {name} flash needs F\\(T, V, n\\)"):
                    call(300.0, 1e-3, z)
