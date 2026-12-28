# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5", "chemicals==1.5.2", "mpmath==1.3.0", "thermo==0.6.1", "scipy==1.14.1"]
# ///
"""M13 step 0: DWSIM 9's dynamics, headless, on the samples it ships.

    uv run --python 3.13 spike/m13/dwsim_dynamics.py [look|run] [SAMPLE] [STEP_S] [MINUTES]

look prints a sample's schedule, integrator, controllers, vessels and valves;
run drives its integrator, as its control panel's button does, and prints what
the integrator monitored and a vessel's state at the end. Nothing here
re-implements DWSIM's integrator. Run it from the repository root, on Windows
with DWSIM 9 installed.
"""

import importlib.util
import os
import pathlib
import shutil
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
ARGS = sys.argv[1:]
sys.argv = sys.argv[:1]
spec = importlib.util.spec_from_file_location("dwsim_study", ROOT / "spike/dwsim_study/run.py")
study = importlib.util.module_from_spec(spec)
sys.modules["dwsim_study"] = study
spec.loader.exec_module(study)

SAMPLES = pathlib.Path(os.environ["LOCALAPPDATA"]) / "DWSIM/samples"
LIMIT = float(os.environ.get("REFLUX_LIMIT", "75"))  # s of stepping
VESSEL = ("Volume", "Height", "Diameter", "OperatingPressure", "LiquidLevel", "DimensionRatio", "ResidenceTime")


def load(dw, name):
    """A sample, copied so that nothing is written beside DWSIM's own, in the
    classic app, as its active simulation."""
    src = next(p for p in sorted(SAMPLES.glob("Dynamic*")) if name.lower() in p.name.lower())
    path = pathlib.Path(tempfile.mkdtemp(prefix="reflux_m13_")) / "case.dwxmz"
    shutil.copyfile(src, path)
    fs = dw.classic.LoadFlowsheet(str(path)).__implementation__
    my = dw.clr.GetClrType(type(fs)).Assembly.GetType("DWSIM.My.MyProject")
    app = my.GetProperty("Application", dw.all).GetValue(None)
    app.GetType().GetProperty("ActiveSimulation", dw.all).SetValue(app, fs)
    print("sample:", src.name)
    return fs


def value(o, name):
    p = o.GetType().GetProperty(name)
    return None if p is None else p.GetValue(o)


def dynamic(o):
    """An object's dynamic properties, those with a value."""
    from System import Object, String
    from System.Collections.Generic import IDictionary

    d = value(o, "ExtraProperties")
    return {} if d is None else {str(kv.Key): kv.Value for kv in IDictionary[String, Object](d)}


def look(fs):
    m = fs.DynamicsManager
    print("dynamic mode:", fs.DynamicMode)
    for s in m.ScheduleList.Values:
        print("schedule:", s.Description, "| integrator", s.CurrentIntegrator, "| events", s.UsesEventList, "| steady start", s.UseCurrentStateAsInitial, "| initial state", s.InitialFlowsheetStateID)
    for i in m.IntegratorList.Values:
        print("integrator:", i.ID, "step", i.IntegrationStep.TotalSeconds, "s, for", i.Duration.TotalSeconds, "s; equilibrium every", i.CalculationRateEquilibrium, "pressure-flow", i.CalculationRatePressureFlow, "control", i.CalculationRateControl)
        print("   monitors:", [(v.Description, v.PropertyID, v.PropertyUnits) for v in i.MonitoredVariables])
    for e in m.EventSetList.Values:
        for ev in e.Events.Values:
            print("event:", ev.Description, ev.TimeStamp, ev.SimulationObjectID, ev.SimulationObjectProperty, ev.SimulationObjectPropertyValue, ev.SimulationObjectPropertyUnits)
    for o in fs.SimulationObjects.Values:
        o = o.__implementation__
        kind = o.GetType().Name
        if kind == "MaterialStream":
            ph = o.Phases[0].Properties
            print(f"  stream {o.GraphicObject.Tag}: spec {o.DynamicsSpec}, T {ph.temperature}, P {ph.pressure}, flow {ph.molarflow} mol/s, {ph.massflow} kg/s, vapour {o.Phases[2].Properties.molarfraction}")
        elif kind == "PIDController":
            keys = ("Kp", "Ki", "Kd", "SPValue", "PVValue", "MVValue", "OutputMin", "OutputMax", "Offset", "ReverseActing", "WindupGuard", "Active", "ManualOverride")
            print(f"  PID {o.GraphicObject.Tag}:", {k: value(o, k) for k in keys}, "from", o.ControlledObjectData.PropertyName, o.ControlledObjectData.Units, "to", o.ManipulatedObjectData.PropertyName)
        elif kind in ("Valve",):
            print(f"  valve {o.GraphicObject.Tag}: Kv {o.Kv}, mode {o.CalcMode}, opening {o.OpeningPct}, by Kv {o.EnableOpeningKvRelationship} {o.PercentOpeningVersusPercentKvExpression}", dynamic(o))
        else:
            print(f"  {kind} {o.GraphicObject.Tag}:", {k: value(o, k) for k in VESSEL if value(o, k) is not None}, dynamic(o))


def run(dw, fs, step, minutes):
    from System import Array, Boolean, Int32, Object, TimeSpan

    m = fs.DynamicsManager
    sched = m.ScheduleList[m.CurrentSchedule] if m.CurrentSchedule in [k for k in m.ScheduleList.Keys] else list(m.ScheduleList.Values)[0]
    integ = m.IntegratorList[sched.CurrentIntegrator]
    if step:
        integ.IntegrationStep = TimeSpan.FromSeconds(step)
    if minutes:
        integ.Duration = TimeSpan.FromMinutes(minutes)
    fs.DynamicMode = True
    form = dw.field(fs, "FormIntegratorControls")
    fn = form.GetType().GetMethod("RunIntegrator", dw.all)
    print("RunIntegrator(", ", ".join(f"{p.ParameterType.Name} {p.Name}" for p in fn.GetParameters()), ")")
    for p in ("Flowsheet", "flowsheet"):
        f, q = form.GetType().GetField(p, dw.all), form.GetType().GetProperty(p, dw.all)
        for x in (f, q):
            if x is not None:
                x.SetValue(form, fs)
                print("set the form's", p)
    # guiless, waiting, nstep steps: the button's own way updates windows that
    # were never shown, and throws.
    count = int(integ.Duration.TotalSeconds / integ.IntegrationStep.TotalSeconds)
    t0 = time.perf_counter()
    vessels = [o.__implementation__ for o in fs.SimulationObjects.Values if o.GetType().Name == "Vessel"]
    rows = []
    for k in range(count):
        # One step a call: guiless, the form's method does its nstep-th alone.
        # Each leaves windows behind, and after some two hundred Windows gives
        # the process no more: stop there with what there is.
        try:
            task = fn.Invoke(form, Array[Object]([Boolean(False), Boolean(True), Boolean(False), Boolean(True), Int32(k)]))
        except Exception as e:
            print("stopped at step", k, str(e)[-160:])
            break
        done = dw.pump(lambda: task.IsCompleted, 60)
        if task.IsFaulted or not done:
            break
        rows.append([k * integ.IntegrationStep.TotalSeconds] + [(dynamic(v).get("Operating Pressure"), dynamic(v).get("Liquid Level")) for v in vessels])
        print("  ", rows[-1], f"{time.perf_counter() - t0:.0f} s", flush=True)
        if time.perf_counter() - t0 > LIMIT:
            break
    print("finished:", done, "status", task.Status, "fault:", str(task.Exception)[:400] if task.IsFaulted else None, f"{time.perf_counter() - t0:.1f} s for {count} steps")
    vals = integ.MonitoredVariableValues
    print("records:", vals.Count)
    keys = sorted(k for k in vals.Keys)
    for k in keys[:: max(1, len(keys) // 12)] + keys[-1:]:
        print("  ", k, [(v.Description, v.PropertyValue) for v in vals[k]])


if __name__ == "__main__":
    dw = study.Dwsim()
    what = ARGS[0] if ARGS else "look"
    fs = load(dw, ARGS[1] if len(ARGS) > 1 else "Separator")
    look(fs)
    if what == "run":
        run(dw, fs, float(ARGS[2]) if len(ARGS) > 2 else 0, float(ARGS[3]) if len(ARGS) > 3 else 0)
        look(fs)
    sys.stdout.flush()
    os._exit(0)
