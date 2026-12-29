# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5", "chemicals==1.5.2", "mpmath==1.3.0", "thermo==0.6.1", "scipy==1.14.1"]
# ///
"""Writes testdata/m13_dwsim.json: DWSIM 9's vessel, run through time (M13's step 15).

    uv run --python 3.13 tools/gen_m13_dwsim.py [CASE:STEP_S:STEPS ...]

Two cases, each a vessel with a feed let down into it and a valve on its gas, from its
own steady state with its gas valve closed by a quarter at the start: `gas`, one phase
throughout, and `separator`, half full of liquid, its liquid shut in. DWSIM steps by a
fixed time, so the first runs at two. The second's few steps are for what its
constant-volume flash does with a liquid (dynamics/dwsim_test.v). Each step leaves
windows behind, and after some two hundred Windows gives the process no more, so each
run is a process of its own. Run it from the repository root, on Windows with DWSIM 9
installed: about ten minutes.
"""

import importlib.util
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
ARGS = sys.argv[1:]
NAMES = ["Methane", "N-butane", "N-pentane"]
CASES = {
    "gas": {"T": 350.0, "P": 20e5, "flows": [9.0, 1.0, 0.0], "volume": 2.0},
    "separator": {"T": 310.0, "P": 20e5, "flows": [5.0, 3.0, 2.0], "volume": 0.5},
}
RUNS = ["gas:5:36", "gas:2.5:72", "separator:5:3"]
P_VESSEL, P_OUT = 10e5, 4e5
OPENING, STEADY_OPENING = 30.0, 40.0


def load():
    sys.argv = sys.argv[:1]
    spec = importlib.util.spec_from_file_location("dwsim_study", ROOT / "spike/dwsim_study/run.py")
    study = importlib.util.module_from_spec(spec)
    sys.modules["dwsim_study"] = study
    spec.loader.exec_module(study)
    return study


def plain(o):
    return o.__implementation__ if hasattr(o, "__implementation__") else o


def choose(o, prop, name):
    from System import Enum

    setattr(o, prop, Enum.Parse(type(getattr(o, prop)), name))


def state(s):
    """A stream, or what the vessel holds, whose flow is then an amount."""
    p = s.Phases[0].Properties
    if not p.massflow:
        return None  # nothing flows, and DWSIM leaves its numbers undefined
    return {"T": p.temperature, "P": p.pressure, "n": p.molarflow, "m": p.massflow, "h": p.enthalpy,
            "vapour_fraction": s.Phases[2].Properties.molarfraction, "V": p.volumetric_flow,
            "V_liquid": s.Phases[1].Properties.volumetric_flow,
            "z": [s.Phases[0].Compounds[c].MoleFraction for c in NAMES]}


def build(dw, case):
    """The flowsheet, solved as it's drawn, then loaded into the classic app."""
    from System import Array, Double
    from DWSIM.Interfaces.Enums import FlashSetting
    from DWSIM.Interfaces.Enums.GraphicObjects import ObjectType

    sim = dw.a3.CreateFlowsheet()
    for c in NAMES:
        sim.SelectedCompounds.Add(c, sim.AvailableCompounds[c])
    pp = plain(sim.CreateAndAddPropertyPackage("Peng-Robinson (PR)"))
    objs = {}
    for k, (kind, name) in enumerate([("MaterialStream", "feed"), ("Valve", "inlet"), ("MaterialStream", "in"),
                                      ("Vessel", "drum"), ("MaterialStream", "gas"), ("MaterialStream", "oil"),
                                      ("Valve", "gas_valve"), ("Valve", "oil_valve"), ("MaterialStream", "fuel"),
                                      ("MaterialStream", "product")]):
        objs[name] = sim.AddObject(getattr(ObjectType, kind), 100 * (k + 1), 100, name)
    for a, b, i in [("feed", "inlet", -1), ("inlet", "in", -1), ("in", "drum", -1), ("drum", "gas", 0),
                    ("drum", "oil", 1), ("gas", "gas_valve", -1), ("gas_valve", "fuel", -1),
                    ("oil", "oil_valve", -1), ("oil_valve", "product", -1)]:
        sim.ConnectObjects(objs[a].GraphicObject, objs[b].GraphicObject, i, -1)
    f = objs["feed"].GetAsObject()
    f.SetTemperature(case["T"])
    f.SetPressure(case["P"])
    f.SetMolarFlow(sum(case["flows"]))
    f.SetOverallComposition(Array[Double]([x / sum(case["flows"]) for x in case["flows"]]))
    for v, p in [("inlet", P_VESSEL), ("gas_valve", P_OUT), ("oil_valve", P_OUT)]:
        o = objs[v].GetAsObject()
        choose(o, "CalcMode", "OutletPressure")
        o.OutletPressure = p
    tighten(pp, FlashSetting)
    errs = dw.a3.CalculateFlowsheet2(sim)
    print("solved:", [str(e)[:200] for e in errs] if errs else "no errors")
    fs = dw.to_classic(sim)
    pp = plain(list(fs.PropertyPackages.Values)[0])
    tighten(pp, FlashSetting)
    return fs, pp


def tighten(pp, settings):
    """Tight flashes, and volumes by the equation of state, as reflux's."""
    for key in (settings.PTFlash_External_Loop_Tolerance, settings.PTFlash_Internal_Loop_Tolerance,
                settings.PHFlash_External_Loop_Tolerance, settings.PHFlash_Internal_Loop_Tolerance):
        pp.FlashSettings[key] = "1E-8"
    choose(pp, "LiquidDensityCalculationMode_Subcritical", "EOS")
    choose(pp, "LiquidDensityCalculationMode_Supercritical", "EOS")
    pp.LiquidDensity_UsePenelouxVolumeTranslation = False


def run(name, step, count, clock=None):
    """The case's rows; the seconds its steps took go in clock, a list."""
    case = CASES[name]
    volume = case["volume"]
    study = load()
    dw = study.Dwsim()
    from System import Array, Boolean, Double, Int32, Object, TimeSpan

    fs, pp = build(dw, case)
    objs = {str(o.GraphicObject.Tag): plain(o) for o in fs.SimulationObjects.Values}
    drum = objs["drum"]
    start = {n: state(objs[n]) for n in ("feed", "in", "gas", "oil", "fuel")}
    # What it holds: gas alone, or as much gas as liquid by volume, by their own
    # densities.
    n = [0.0] * len(NAMES)
    phases = [start["gas"]] if name == "gas" else [start["gas"], start["oil"]]
    for s in phases:
        for i, z in enumerate(s["z"]):
            n[i] += volume / len(phases) / (s["V"] / s["n"]) * z

    def hold(s, t, p, n):
        pp.CurrentMaterialStream = s
        s.PropertyPackage = pp
        s.SetOverallComposition(Array[Double]([x / sum(n) for x in n]))
        s.SetTemperature(t)
        s.SetPressure(p)
        s.SetMolarFlow(sum(n))
        s.SetFlashSpec("PT")
        s.Calculate(True, True)

    held = plain(objs["in"].Clone())
    held.SetFlowsheet(fs)
    hold(held, start["gas"]["T"], P_VESSEL, n)
    start["held"] = state(held)
    drum.CreateDynamicProperties()
    drum.AccumulationStream = held
    height = 3 * (4 * volume / (3 * 3.141592653589793)) ** (1 / 3)
    for key, v in [("Volume", volume), ("Height", height), ("Operating Pressure", P_VESSEL),
                   ("Liquid Level", height / 2 * (len(phases) - 1)), ("Initialize using Inlet Stream", 0)]:
        drum.SetDynamicProperty(key, v)

    # The gas valve's Kv, by DWSIM's own choked flow, 259.5·Kv·P1·√(ρN/T1) in kg/h and
    # bar, passes the steady flow at its steady opening.
    pp.CurrentMaterialStream = objs["gas"]
    rho = pp.AUX_VAPDENS(273.15, 101325.0)
    gas = start["gas"]
    kv = gas["m"] * 3600.0 / (259.5 * gas["P"] / 1e5 * (rho / gas["T"]) ** 0.5) / (STEADY_OPENING / 100.0)
    for valve, mode, k, opening in [("gas_valve", "Kv_Gas", kv, OPENING), ("oil_valve", "Kv_Liquid", 1.0, 0.0)]:
        choose(objs[valve], "CalcMode", mode)
        objs[valve].Kv = k
        objs[valve].EnableOpeningKvRelationship = True
        objs[valve].OpeningPct = opening
        objs[valve].CreateDynamicProperties()
    objs["inlet"].CreateDynamicProperties()
    for stream, what in [("feed", "Pressure"), ("in", "Flow"), ("gas", "Pressure"), ("oil", "Pressure"),
                         ("fuel", "Pressure"), ("product", "Pressure")]:
        choose(objs[stream], "DynamicsSpec", what)

    from DWSIM.DynamicsManager import Integrator, Schedule

    manager = fs.DynamicsManager
    integrator, schedule = Integrator(), Schedule()
    integrator.ID, schedule.ID = "steps", "run"
    schedule.CurrentIntegrator = "steps"
    schedule.UseCurrentStateAsInitial = True
    schedule.UsesEventList = False
    integrator.IntegrationStep = TimeSpan.FromSeconds(step)
    integrator.Duration = TimeSpan.FromSeconds(step * count)
    manager.IntegratorList.Add("steps", integrator)
    manager.ScheduleList.Add("run", schedule)
    manager.CurrentSchedule = "run"
    fs.DynamicMode = True
    form = dw.field(fs, "FormIntegratorControls")
    go = form.GetType().GetMethod("RunIntegrator", dw.all)
    for p in ("Flowsheet", "flowsheet"):
        for x in (form.GetType().GetField(p, dw.all), form.GetType().GetProperty(p, dw.all)):
            if x is not None:
                x.SetValue(form, fs)
    rows = []
    t0 = time.perf_counter()
    for k in range(count):
        task = go.Invoke(form, Array[Object]([Boolean(False), Boolean(True), Boolean(False), Boolean(True), Int32(k)]))
        done = dw.pump(lambda: task.IsCompleted, 60)
        if task.IsFaulted or not done:
            e = task.Exception
            while e is not None:
                print("fault:", e.Message, str(e.StackTrace)[:700])
                e = e.InnerException
            raise SystemExit(1)
        rows.append({"held": state(plain(drum.AccumulationStream)), "level": float(str(dict(props(drum))["Liquid Level"])) / height,
                     **{n: state(objs[n]) for n in ("in", "gas", "oil", "fuel")}})
        if k < 2 or k % 6 == 5:
            h = rows[-1]["held"]
            print(f"  step {k}, {time.perf_counter() - t0:.0f} s: {h['T']} K {h['P']} Pa {h['n']} mol, level {rows[-1]['level']}, "
                  f"gas {rows[-1]['gas']['n']}", flush=True)
    if clock is not None:
        clock.append(time.perf_counter() - t0)
    return {"case": name, "volume": volume, "step": step, "opening": OPENING / 100, "Kv": kv, "rho_normal": rho, "start": start, "rows": rows}


def props(o):
    from System import Object, String
    from System.Collections.Generic import IDictionary

    d = o.GetType().GetProperty("ExtraProperties").GetValue(o)
    return [(str(kv.Key), kv.Value) for kv in IDictionary[String, Object](d)]


def main():
    if ARGS[:1] == ["--one"]:
        out = run(ARGS[1], float(ARGS[2]), int(ARGS[3]))
        pathlib.Path(ARGS[4]).write_text(json.dumps(out))
        sys.stdout.flush()
        os._exit(0)
    runs = []
    for what in ARGS or RUNS:
        path = pathlib.Path(tempfile.mkdtemp(prefix="reflux_m13_")) / "run.json"
        subprocess.run([sys.executable, str(pathlib.Path(__file__).resolve()), "--one", *what.split(":"), str(path)], check=True)
        runs.append(json.loads(path.read_text()))
    data = {"source": "DWSIM 9.0.5, by tools/gen_m13_dwsim.py", "components": NAMES, "runs": runs}
    out = ROOT / "testdata/m13_dwsim.json"
    out.write_bytes((json.dumps(data, indent=1) + "\n").encode())
    print("wrote", out)


if __name__ == "__main__":
    main()
