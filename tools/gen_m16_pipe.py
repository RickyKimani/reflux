# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["chemicals==1.5.2", "fluids==1.3.1", "mpmath==1.3.0"]
# ///
"""M16 step 12's references for a pipe's formulas (criterion 6): testdata/m16_pipe.json.

- `friction`: Darcy's friction factor over Reynolds numbers and roughnesses, laminar and
  turbulent: `fluids`' own at its default (64/Re under 2040, Clamond's solution of
  Colebrook's equation past it), and Colebrook's by mpmath at 40 digits.
- `oils`: a petroleum cut's transport by `chemicals` (Twu_1985's kinematic viscosity and
  API10A32) and by formulas of its own (Rackett's density through its density at 60 F,
  Lee_Kesler's vapour pressure, viscosity_gas_Lucas's Z1), on cuts with typed constants.
- `two_phase`: Beggs and Brill's gradient by `fluids.two_phase.Beggs_Brill`, with its
  acceleration's term and without, over states drawn with a fixed seed until every flow
  pattern has some going up, along and down. The pattern and the liquid's share of the
  pipe are worked out beside it as `fluids`' own lines do, since it returns neither, and
  held to its gradient.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m16_pipe.py
"""
import json
import math
import random
from pathlib import Path

import mpmath as mp
from chemicals.interface import API10A32
from chemicals.vapor_pressure import Lee_Kesler
from chemicals.viscosity import Lucas_gas, Twu_1985_internal
from chemicals.volume import Rackett
from fluids import two_phase
from fluids.friction import friction_factor

OUT = Path(__file__).resolve().parents[1] / "testdata" / "m16_pipe.json"
G = 9.80665
PATTERNS = {0: "segregated", 1: "transition", 2: "intermittent", 3: "distributed"}


def friction():
    mp.mp.dps = 40
    out = []
    for rough in [0.0, 1e-6, 1e-4, 2e-3, 0.03, 0.05]:
        for re in [1.0, 300.0, 2039.0, 2040.0, 2500.0, 4e3, 1e4, 1.234e5, 1e6, 3e7, 1e9]:
            row = {"Re": re, "rough": rough, "fluids": friction_factor(Re=re, eD=rough)}
            if re >= 2040:
                r, k = mp.mpf(re), mp.mpf(rough)
                x = mp.findroot(
                    lambda x: x + 2 * mp.log10(k / mp.mpf("3.7") + mp.mpf("2.51") * x / r),
                    1 / mp.sqrt(row["fluids"]))
                row["colebrook"] = float(1 / x**2)
            out.append(row)
    return out


def oils():
    out = []
    # Tb (K), SG, Tc (K), Pc (Pa), omega, M (kg/mol)
    for tb, sg, tc, pc, omega, m in [
        (333.15, 0.66, 507.0, 30.5e5, 0.27, 0.084),
        (420.0, 0.77, 610.0, 26.0e5, 0.37, 0.128),
        (560.0, 0.85, 745.0, 17.5e5, 0.62, 0.219),
        (700.0, 0.92, 870.0, 12.0e5, 0.9, 0.365),
        (480.0, 0.95, 700.0, 30.0e5, 0.40, 0.150),
    ]:
        z = mp.mpf(pc) * mp.mpf(m) / (mp.mpf("8.31446261815324") * mp.mpf(tc) * mp.mpf(sg) * mp.mpf("999.016"))
        t60 = (mp.mpf(60) + mp.mpf("459.67")) / mp.mpf("1.8")
        z = float(z ** (1 / (1 + (1 - t60 / mp.mpf(tc)) ** (mp.mpf(2) / 7))))
        kw = (1.8 * tb) ** (1 / 3) / sg
        rows = []
        for t in [280.0, 300.0, 350.0, 420.0, 0.95 * tc]:
            rows.append({
                "T": t, "nu": Twu_1985_internal(1.8 * t, 1.8 * tb, sg),
                "density": 1 / Rackett(t, tc, pc, z), # In mN/m, whatever its documentation says: 29.6 for its own example, an oil.
                "sigma": 1e-3 * API10A32(t, tc, kw),
                "Psat": Lee_Kesler(t, tc, pc, omega),
                "gas": Lucas_gas(t, tc, pc, 0.27, 1e3 * m, dipole=0.0),
            })
        out.append({"Tb": tb, "SG": sg, "Tc": tc, "Pc": pc, "omega": omega, "M": m, "at": rows})
    return out


def pattern(share, fr):
    """As Beggs_Brill's own lines choose it."""
    l1 = 316.0 * share**0.302
    l2 = 0.0009252 * share**-2.4684
    l3 = 0.1 * share**-1.4516
    l4 = 0.5 * share**-6.738
    if (share < 0.01 and fr < l1) or (share >= 0.01 and fr < l2):
        return 0
    if share >= 0.01 and l2 <= fr <= l3:
        return 1
    if (0.01 <= share < 0.4 and l3 < fr <= l1) or (share >= 0.4 and l3 < fr <= l4):
        return 2
    return 3


def holdup(p, share, fr, angle, lv):
    if p != 1:
        return two_phase._Beggs_Brill_holdup(p, share, fr, angle, lv)
    l2 = 0.0009252 * share**-2.4684
    l3 = 0.1 * share**-1.4516
    a = (l3 - fr) / (l3 - l2)
    return (a * two_phase._Beggs_Brill_holdup(0, share, fr, angle, lv)
            + (1.0 - a) * two_phase._Beggs_Brill_holdup(2, share, fr, angle, lv))


def gradient(c):
    """The gradient by the holdup here, to hold it to fluids'."""
    v = c["vl"] + c["vg"]
    share = c["vl"] / v
    h = c["holdup"]
    mixed = c["rhol"] * share + c["rhog"] * (1 - share)
    mu = c["mul"] * share + c["mug"] * (1 - share)
    f = friction_factor(Re=mixed * v * c["D"] / mu, eD=c["rough"])
    y = share / h**2
    if 1 < y < 1.2:
        s = math.log(2.2 * y - 1.2)
    else:
        z = math.log(y)
        s = min(7.0, z / (-0.0523 + 3.182 * z - 0.8725 * z**2 + 0.01853 * z**4))
    held = c["rhol"] * h + c["rhog"] * (1 - h)
    return f * math.exp(s) * mixed * v * v / (2 * c["D"]) + G * c["rise"] * held


def case(rng, slope):
    d = 10 ** rng.uniform(-1.8, 0.0)
    v = 10 ** rng.uniform(-1.5, 1.7)
    share = 10 ** rng.uniform(-3.5, -0.0005)
    c = {
        "D": d, "rough": rng.choice([0.0, 1e-5, 1e-3]), "rise": slope,
        "vl": v * share, "vg": v * (1 - share),
        "rhol": rng.uniform(450, 1050), "rhog": 10 ** rng.uniform(-0.3, 2.0),
        "mul": 10 ** rng.uniform(-4, -2), "mug": 10 ** rng.uniform(-5.2, -4.5),
        "sigma": 10 ** rng.uniform(-2.7, -1.15), "P": 10 ** rng.uniform(5.3, 7.2),
    }
    area = 0.25 * math.pi * d * d
    ml, mg = c["rhol"] * c["vl"] * area, c["rhog"] * c["vg"] * area
    angle = math.degrees(math.asin(slope))
    args = dict(m=ml + mg, x=mg / (ml + mg), rhol=c["rhol"], rhog=c["rhog"], mul=c["mul"],
                mug=c["mug"], sigma=c["sigma"], P=c["P"], D=d, angle=angle,
                roughness=c["rough"] * d, L=1.0, g=G)
    fr = v * v / (G * d)
    p = pattern(share, fr)
    lv = c["vl"] * (c["rhol"] / (G * c["sigma"])) ** 0.25
    c["pattern"] = PATTERNS[p]
    c["holdup"] = holdup(p, share, fr, math.radians(angle), lv)
    if not 0 < c["holdup"] <= 1:
        # Outside what a pipe can hold: fluids takes it so, reflux doesn't.
        return c, "outside"
    c["dP"] = two_phase.Beggs_Brill(acceleration=False, **args)
    # Up to where it chokes.
    whole = two_phase.Beggs_Brill(**args)
    c["surge"] = c["vg"] * v * (c["rhol"] * c["holdup"] + c["rhog"] * (1 - c["holdup"])) / c["P"]
    c["dP_accelerating"] = whole
    mine = gradient(c)
    assert abs(mine - c["dP"]) <= 1e-11 * (abs(c["dP"]) + 1e-3 * G * c["rhol"]), (c, mine)
    return c, "inside"


def two_phases():
    rng = random.Random(1612)
    want = {}
    out, outside = [], []
    for slope in [0.0, 1.0, -1.0, 0.5, -0.5, 0.05, -0.05]:
        left = {p: 6 for p in PATTERNS.values()}
        for _ in range(20000):
            c, where = case(rng, slope)
            if where == "outside":
                if len([x for x in outside if x["rise"] == slope]) < 3:
                    outside.append(c)
                continue
            if left[c["pattern"]] > 0 and c["surge"] < 0.99:
                left[c["pattern"]] -= 1
                out.append(c)
            if not any(left.values()):
                break
        want[slope] = left
    assert all(not any(x.values()) for x in want.values()), want
    return out, outside


def main():
    cases, outside = two_phases()
    data = {
        "source": "tools/gen_m16_pipe.py: fluids 1.3.1, chemicals 1.5.2, mpmath 1.3.0",
        "friction": friction(),
        "oils": oils(),
        "two_phase": cases,
        "outside": outside,
    }
    OUT.write_bytes((json.dumps(data, indent=1) + "\n").encode())
    print(len(data["friction"]), len(cases), len(outside), OUT.stat().st_size)


main()
