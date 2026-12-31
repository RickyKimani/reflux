# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5"]
# ///
"""Writes testdata/m16_dwsim.json: DWSIM 9's pipe (M16's step 12, criterion 6).

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m16_dwsim.py

Each case is a pipe of one section on DWSIM's Peng-Robinson package, by its Beggs and
Brill, cut into equal steps: a gas, a liquid up a hill, and a gas and a liquid along,
up and down. For each: the streams in and out, and what DWSIM's own table has at some of
its steps, its densities, viscosities and surface tension among it, so that its formulas
can be told apart from its properties (flowsheet/pipe_dwsim_test.v). A gas is solved at
three numbers of steps, since a step's loss is taken at its start. Run it from the
repository root, on Windows with DWSIM 9 installed: about two minutes.
"""
import datetime
import json
import os
import pathlib
import sys

OUT = pathlib.Path(__file__).resolve().parents[1] / "testdata" / "m16_dwsim.json"
NAMES = ["Methane", "Propane", "N-pentane", "N-decane"]
INCH = 0.0254
GAS = [80.0, 2.0, 0.0, 0.0]
LIQUID = [0.0, 0.0, 5.0, 80.0]
BOTH = [40.0, 20.0, 15.0, 20.0]
# name, flows (mol/s), T (K), P (Pa), length (m), inside diameter (m), rise (m), U and T outside, steps
CASES = [
    ("gas", GAS, 300.0, 20e5, 2000.0, 4 * INCH, 0.0, None, 10),
    ("gas", GAS, 300.0, 20e5, 2000.0, 4 * INCH, 0.0, None, 40),
    ("gas", GAS, 300.0, 20e5, 2000.0, 4 * INCH, 0.0, None, 160),
    ("gas, cooled", GAS, 400.0, 20e5, 2000.0, 6 * INCH, 0.0, (20.0, 280.0), 40),
    ("liquid", LIQUID, 300.0, 20e5, 1000.0, 6 * INCH, 40.0, None, 20),
    ("two phases", BOTH, 300.0, 20e5, 1000.0, 6 * INCH, 0.0, None, 40),
    ("two phases, up", BOTH, 300.0, 20e5, 1000.0, 6 * INCH, 40.0, None, 40),
    ("two phases, down", BOTH, 300.0, 20e5, 1000.0, 6 * INCH, -40.0, None, 40),
]
KEEP = ["Pressure_Initial", "Temperature_Initial", "DpFriction", "DpStatic", "LiquidHoldup", "LiqRe", "VapRe",
        "LiqVel", "VapVel", "HeatTransferred", "FlowRegime", "MUv", "MUl", "Qv", "Ql", "RHOv", "RHOl", "Surft", "HTC"]


def plain(o):
    return o.__implementation__ if hasattr(o, "__implementation__") else o


def choose(o, prop, name):
    from System import Enum

    p = o.GetType().GetProperty(prop)
    p.SetValue(o, Enum.Parse(p.PropertyType, name))


def number(x):
    """A number of its table's, or none where it has none or a NaN: a phase that isn't there."""
    return x if isinstance(x, str) else None if x is None or x != x else float(x)


def state(s):
    p = s.Phases[0].Properties
    return {"T": p.temperature, "P": p.pressure, "h": p.enthalpy, "m": p.massflow, "n": p.molarflow,
            "vapour_fraction": s.Phases[2].Properties.molarfraction}


def solve(a3, case):
    from System import Array, Double
    from DWSIM.Interfaces.Enums import FlashSetting
    from DWSIM.Interfaces.Enums.GraphicObjects import ObjectType
    from DWSIM.UnitOperations.UnitOperations.Auxiliary.Pipe import PipeSection

    name, flows, t, p, length, diameter, rise, wall, steps = case
    sim = a3.CreateFlowsheet()
    for c in NAMES:
        sim.SelectedCompounds.Add(c, sim.AvailableCompounds[c])
    pp = plain(sim.CreateAndAddPropertyPackage("Peng-Robinson (PR)"))
    for key in (FlashSetting.PTFlash_External_Loop_Tolerance, FlashSetting.PTFlash_Internal_Loop_Tolerance,
                FlashSetting.PHFlash_External_Loop_Tolerance, FlashSetting.PHFlash_Internal_Loop_Tolerance):
        pp.FlashSettings[key] = "1E-8"
    # Volumes by the equation of state, as reflux's.
    choose(pp, "LiquidDensityCalculationMode_Subcritical", "EOS")
    choose(pp, "LiquidDensityCalculationMode_Supercritical", "EOS")
    pp.LiquidDensity_UsePenelouxVolumeTranslation = False
    objs = {n: sim.AddObject(getattr(ObjectType, k), 100 * i, 100, n) for i, (k, n) in enumerate(
        [("MaterialStream", "in"), ("Pipe", "line"), ("MaterialStream", "out"), ("EnergyStream", "heat")])}
    for a, b in [("in", "line"), ("line", "out"), ("line", "heat")]:
        sim.ConnectObjects(objs[a].GraphicObject, objs[b].GraphicObject, -1, -1)
    f = objs["in"].GetAsObject()
    f.SetTemperature(t)
    f.SetPressure(p)
    f.SetMolarFlow(sum(flows))
    f.SetOverallComposition(Array[Double]([x / sum(flows) for x in flows]))
    pipe = plain(objs["line"].GetAsObject())
    pipe.SelectedFlowPackage = type(pipe.SelectedFlowPackage).Beggs_Brill
    # Its diameters are in inches.
    section = PipeSection(1, "Tubulaosimples", 1, steps, "User-Defined", length, rise, (diameter + 0.01) / INCH,
                          diameter / INCH)
    section.PipeWallRugosity = 4.5e-5
    section.PipeWallThermalConductivityExpression = "50"
    pipe.Profile.Sections.Clear()
    pipe.Profile.Sections.Add(1, section)
    pipe.Profile.Status = type(pipe.Profile.Status).OK
    pipe.TolP, pipe.TolT = 0.01, 1e-6
    pipe.MaxPressureIterations = pipe.MaxTemperatureIterations = 200
    pipe.CalculateHeatBalance = True
    th = pipe.ThermalProfile
    u, outside = wall or (0.0, 298.15)
    th.TipoPerfil = type(th.TipoPerfil).Definir_CGTC
    th.CGTC_Definido, th.Temp_amb_definir, th.AmbientTemperatureGradient = u, outside, 0.0
    errs = a3.CalculateFlowsheet2(sim)
    if errs or not pipe.Calculated:
        return {"name": name, "error": [str(e)[:300] for e in errs or []] + [str(pipe.ErrorMessage)]}
    rows = list(section.Results)
    kept = [rows[i] for i in sorted({0, 1, len(rows) // 2, len(rows) - 1})]
    return {
        "name": name, "flows": flows, "T": t, "P": p, "length": length, "diameter": diameter, "rise": rise,
        "U": u, "outside_T": outside, "steps": steps,
        "in": state(f), "out": state(objs["out"].GetAsObject()),
        "friction": pipe.PressureDrop_Friction, "static": pipe.PressureDrop_Static,
        "heat": objs["heat"].GetAsObject().EnergyFlow,
        "places": [{"at": int(rows.index(r)), **{k: number(getattr(r, k)) for k in KEEP}} for r in kept],
        "rows": len(rows),
    }


def main():
    import pythonnet

    pythonnet.load("netfx")
    import clr

    home = os.path.join(os.environ["LOCALAPPDATA"], "DWSIM")
    sys.path.append(home)
    os.chdir(home)
    for name in ["DWSIM.Automation", "DWSIM.Interfaces", "DWSIM.UnitOperations"]:
        clr.AddReference(name)
    from DWSIM.Automation import Automation3

    a3 = Automation3()
    cases = []
    for c in CASES:
        r = solve(a3, c)
        cases.append(r)
        print(r["name"], r.get("error") or (r["out"], r["friction"], r["static"]))
    out = {"generator": "tools/gen_m16_dwsim.py", "date": datetime.date.today().isoformat(), "dwsim": "9.0.5",
           "components": NAMES, "roughness": 4.5e-5, "cases": cases}
    OUT.write_bytes((json.dumps(out, indent=1) + "\n").encode())
    os._exit(0)


main()
