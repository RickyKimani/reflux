# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5", "chemicals==1.5.2", "mpmath==1.3.0", "thermo==0.6.1"]
# ///
"""M7 step 0: DWSIM 9's columns, headless.

Run from the repository root, on Windows with DWSIM 9.0.5 installed:

    uv run --python 3.13 spike/dwsim_column/run.py [sections] [--json OUT]

with sections among `solvers`, `absorber`, `shortcut`, `failure` (all by
default).  It answers step 0's questions (docs/m7-plan.md):
- whether a script builds and solves DWSIM's rigorous distillation and
  absorption columns and its shortcut column, and reads their profiles;
- which of its five solvers converge, on a PR depropanizer that is also
  ChemSep's case in spike/chemsep/write_case.py;
- its specs, its stage numbering and its feed-stage convention;
- its shortcut column's correlations;
- how it reports a column that failed.
"""

import json
import math
import sys
import time

sys.path.insert(0, r"tools")
import gen_m3_dwsim as gd  # noqa: E402  DWSIM's loader (it changes the working directory)

COMPS = ["Ethane", "Propane", "N-butane", "N-pentane"]
FEED = dict(t=320.0, p=15e5, f=100.0, z=[0.1, 0.3, 0.5, 0.1])  # K, Pa, mol/s
STAGES = 20  # with the condenser and the reboiler, as ChemSep's case
FEED_STAGE = 10  # ChemSep's numbering, the condenser stage 1
REFLUX, BOTTOMS = 2.5, 60.0  # -, mol/s
SECTIONS = {a for a in sys.argv[1:] if not a.startswith("--") and not a.endswith(".json")} or {"solvers", "absorber", "shortcut", "failure"}
OUT = sys.argv[sys.argv.index("--json") + 1] if "--json" in sys.argv else None


def load():
    gd.load_dwsim()
    from DWSIM.Automation import Automation3

    return Automation3()


class Sheet:
    """A DWSIM flowsheet on its PR package, flash tolerances at 1e-8 as in M3."""

    def __init__(self, auto, comps=COMPS, package="Peng-Robinson (PR)"):
        from System import Array, Double
        from DWSIM.Interfaces.Enums import FlashSetting
        from DWSIM.Interfaces.Enums.GraphicObjects import ObjectType

        self.auto, self.OT = auto, ObjectType
        self.vec = lambda xs: Array[Double](list(xs))
        self.sim = auto.CreateFlowsheet()
        self.comps = comps
        for c in comps:
            self.sim.SelectedCompounds.Add(c, self.sim.AvailableCompounds[c])
        self.pp = self.sim.CreateAndAddPropertyPackage(package).__implementation__
        for key in (FlashSetting.PTFlash_External_Loop_Tolerance, FlashSetting.PTFlash_Internal_Loop_Tolerance,
                    FlashSetting.PHFlash_External_Loop_Tolerance, FlashSetting.PHFlash_Internal_Loop_Tolerance):
            self.pp.FlashSettings[key] = "1E-8"
        self.x = 0

    def add(self, kind, name):
        self.x += 100
        return self.sim.AddObject(getattr(self.OT, kind), self.x, 100, name)

    def feed(self, name, t, p, f, z):
        s = self.add("MaterialStream", name)
        o = s.GetAsObject()
        o.SetTemperature(t)
        o.SetPressure(p)
        o.SetMolarFlow(f)
        o.SetOverallComposition(self.vec(z))
        if self.pp.CurrentMaterialStream is None:
            self.pp.CurrentMaterialStream = o
        return s

    def solve(self):
        t0 = time.perf_counter()
        errs = self.auto.CalculateFlowsheet2(self.sim)
        return time.perf_counter() - t0, [str(e) for e in errs] if errs else []

    def stream(self, s):
        m = s.GetAsObject()
        ph = m.Phases[0].Properties
        return dict(t=ph.temperature, p=ph.pressure, f=ph.molarflow,
                    z=[m.Phases[0].Compounds[c].MoleFraction for c in self.comps])


def solver_names():
    """Each solver class's own name, as SolvingMethodName takes it."""
    import System

    asm = [a for a in System.AppDomain.CurrentDomain.GetAssemblies() if a.GetName().Name == "DWSIM.UnitOperations"][0]
    out = {}
    for cls in ["WangHenkeMethod", "WangHenkeMethod2", "NaphtaliSandholmMethod", "BurninghamOttoMethod", "Tomich"]:
        t = asm.GetType("DWSIM.UnitOperations.UnitOperations.Auxiliary.SepOps.SolvingMethods." + cls)
        inst = System.Activator.CreateInstance(t)
        try:
            out[cls] = str(t.GetProperty("Name").GetValue(inst))
        except Exception as e:  # noqa: BLE001  BurninghamOttoMethod.Name throws NotImplementedException
            out[cls] = f"error: {type(e).__name__}: {str(e).splitlines()[0][:120]}"
        try:
            out[cls + ".Description"] = str(t.GetProperty("Description").GetValue(inst))
        except Exception as e:  # noqa: BLE001
            out[cls + ".Description"] = f"error: {str(e).splitlines()[0][:120]}"
    return out


def profile(col):
    out = []
    for st in col.Stages:
        out.append(dict(name=str(st.Name), t=st.T, p=st.P, v=st.Vout.Value, l=st.Lout.Value,
                        x=[st.l[c] if st.l.ContainsKey(c) else float("nan") for c in COMPS] if st.l is not None else None))
    return out


def distillation(auto, method, scheme=None, reflux=REFLUX, bottoms=BOTTOMS, tol=None, iters=None):
    sh = Sheet(auto)
    feed = sh.feed("feed", FEED["t"], FEED["p"], FEED["f"], FEED["z"])
    colo = sh.add("DistillationColumn", "COL")
    dist = sh.add("MaterialStream", "dist")
    bott = sh.add("MaterialStream", "bott")
    qc = sh.add("EnergyStream", "Qc")
    qr = sh.add("EnergyStream", "Qr")
    col = colo.GetAsObject()
    col.SetNumberOfStages(STAGES)
    col.SetTopPressure(FEED["p"])
    for st in col.Stages:  # SetTopPressure leaves the other stages at 0 Pa
        st.P = FEED["p"]
    col.ColumnPressureDrop = 0.0
    col.CondenserDeltaP = 0.0
    names = [str(st.Name) for st in col.Stages]
    # ConnectFeed's index: found below, by where the feed lands.
    col.ConnectFeed(feed.GetAsObject(), FEED_STAGE - 1)
    col.ConnectDistillate(dist.GetAsObject())
    col.ConnectBottoms(bott.GetAsObject())
    col.ConnectCondenserDuty(qc.GetAsObject())
    col.ConnectReboilerDuty(qr.GetAsObject())
    col.SetCondenserSpec("Stream_Ratio", reflux, "", "")
    col.SetReboilerSpec("Product_Molar_Flow_Rate", bottoms, "mol/s", "")
    col.SolvingMethodName = method
    if scheme is not None:
        col.SolverScheme = scheme
    if tol is not None:
        col.ExternalLoopTolerance = tol
        col.InternalLoopTolerance = tol
    if iters is not None:
        col.MaxIterations = iters
    wall, errs = sh.solve()
    feeds = [(str(si.AssociatedStage), str(si.StreamBehavior)) for si in col.MaterialStreams.Values]
    res = dict(method=method, wall_s=wall, flowsheet_errors=errs, calculated=bool(col.Calculated),
               error=str(col.ErrorMessage or ""), stages_named=names, streams=feeds,
               condenser_duty=col.CondenserDuty, reboiler_duty=col.ReboilerDuty,
               report=str(col.ColumnSolverConvergenceReport or "")[-1500:])
    if col.Calculated:
        res["profile"] = profile(col)
        res["dist"] = sh.stream(dist)
        res["bott"] = sh.stream(bott)
    return res


WORKING = ["Wang-Henke (Bubble Point)", "Modified Wang-Henke (Bubble Point)", "Napthali-Sandholm (Simultaneous Correction)"]


def balance(r):
    """The column's component balance, from its streams: the worst
    |feed − distillate − bottoms| over the components, over the feed."""
    worst = 0.0
    for i in range(len(COMPS)):
        fin = FEED["f"] * FEED["z"][i]
        out = r["dist"]["f"] * r["dist"]["z"][i] + r["bott"]["f"] * r["bott"]["z"][i]
        worst = max(worst, abs(fin - out) / FEED["f"])
    return worst


ABS_COMPS = ["Methane", "Ethane", "Propane", "N-butane", "N-decane"]
LEAN = dict(t=300.0, p=27.6e5, f=30.0, z=[0, 0, 0, 0, 1.0])
RICH = dict(t=305.0, p=27.6e5, f=55.0, z=[45 / 55, 5 / 55, 3 / 55, 2 / 55, 0])


FIX_TOP = True


def absorber(auto, method):
    """An 8-stage absorber: lean n-decane on the top stage, the rich gas
    below the bottom one, both at 27.6 bar."""
    sh = Sheet(auto, ABS_COMPS)
    lean = sh.feed("lean", LEAN["t"], LEAN["p"], LEAN["f"], LEAN["z"])
    rich = sh.feed("rich", RICH["t"], RICH["p"], RICH["f"], RICH["z"])
    colo = sh.add("AbsorptionColumn", "ABS")
    top = sh.add("MaterialStream", "top")
    bot = sh.add("MaterialStream", "bot")
    col = colo.GetAsObject()
    default = str(col.SolvingMethodName)
    col.SetNumberOfStages(8)
    for st in col.Stages:
        st.P = LEAN["p"]
    col.ColumnPressureDrop = 0.0
    col.ConnectFeed(lean.GetAsObject(), 0)
    col.ConnectFeed(rich.GetAsObject(), 7)
    col.ConnectTopProduct(top.GetAsObject())
    col.ConnectBottoms(bot.GetAsObject())
    # ConnectTopProduct registers the top product as a liquid distillate, and
    # then every solver fails ("Failed to fulfill mass balance for Methane:
    # Relative Error = 0.906"): it's the overhead vapour.
    import System

    asm = [a for a in System.AppDomain.CurrentDomain.GetAssemblies() if a.GetName().Name == "DWSIM.UnitOperations"][0]
    si_type = asm.GetType("DWSIM.UnitOperations.UnitOperations.Auxiliary.SepOps.StreamInformation")
    for si in col.MaterialStreams.Values:
        if str(si.StreamBehavior) == "Distillate" and FIX_TOP:
            si.StreamPhase = System.Enum.Parse(si_type.GetNestedType("Phase"), "V")
            si.StreamBehavior = System.Enum.Parse(si_type.GetNestedType("Behavior"), "OverheadVapor")
    if method is not None:
        col.SolvingMethodName = method
    wall, errs = sh.solve()
    res = dict(method=method or f"default: {default}", wall_s=wall, flowsheet_errors=errs, calculated=bool(col.Calculated),
               error=str(col.ErrorMessage or ""), stages_named=[str(st.Name) for st in col.Stages])
    if col.Calculated:
        res["profile"] = [dict(name=str(st.Name), t=st.T) for st in col.Stages]
        res["top"] = sh.stream(top)
        res["bot"] = sh.stream(bot)
    return res


def shortcut(auto):
    """DWSIM's shortcut column on the depropanizer's feed: propane and
    n-butane the keys, each 1% in the other product, R = 2.5."""
    sh = Sheet(auto)
    feed = sh.feed("feed", FEED["t"], FEED["p"], FEED["f"], FEED["z"])
    sco = sh.add("ShortcutColumn", "SC")
    dist = sh.add("MaterialStream", "dist")
    bott = sh.add("MaterialStream", "bott")
    qc = sh.add("EnergyStream", "Qc")
    qr = sh.add("EnergyStream", "Qr")
    go = sco.GraphicObject
    conn = lambda a, b, i, j: sh.sim.ConnectObjects(a.GraphicObject, b.GraphicObject, i, j)  # noqa: E731
    conn(feed, sco, 0, 0)
    conn(sco, dist, 0, 0)
    conn(sco, bott, 1, 0)
    conn(sco, qc, 2, 0)  # energy out of the condenser
    conn(qr, sco, 0, 1)  # energy into the reboiler
    sc = sco.GetAsObject()
    sc.m_lightkey, sc.m_heavykey = "Propane", "N-butane"
    sc.m_lightkeymolarfrac, sc.m_heavykeymolarfrac = 0.01, 0.01
    sc.m_refluxratio = REFLUX
    sc.m_condenserpressure = sc.m_boilerpressure = FEED["p"]
    wall, errs = sh.solve()
    res = dict(wall_s=wall, flowsheet_errors=errs, calculated=bool(sc.Calculated), error=str(sc.ErrorMessage or ""),
               inputs=[go.InputConnectors.Count, go.OutputConnectors.Count])
    if sc.Calculated:
        res.update(Nmin=sc.m_Nmin, N=sc.m_N, Rmin=sc.m_Rmin, R=sc.m_refluxratio, feed_stage=sc.ofs, Qc=sc.m_Qc, Qb=sc.m_Qb,
                   Tc=sc.m_Tc, Tb=sc.m_Tb, dist=sh.stream(dist), bott=sh.stream(bott))
        x = (res["R"] - res["Rmin"]) / (res["R"] + 1)
        y = (res["N"] - res["Nmin"]) / (res["N"] + 1)
        res["gilliland"] = dict(X=x, Y=y,
                                molokanov=1 - math.exp((1 + 54.4 * x) / (11 + 117.2 * x) * (x - 1) / math.sqrt(x)),
                                eduljee=0.75 * (1 - x**0.5668))
    return res


def main():
    auto = load()
    out = {}
    if "solvers" in SECTIONS:
        names = solver_names()
        print("solver names:", names)
        out["solver_names"] = names
        out["solvers"] = []
        sh = Sheet(auto)
        default = sh.add("DistillationColumn", "probe").GetAsObject()
        out["default_method"] = str(default.SolvingMethodName)
        print("a new column's SolvingMethodName:", out["default_method"])
        # The column's own names (from the DLL's strings), not the solvers' Name.
        tried = ["Wang-Henke (Bubble Point)", "Modified Wang-Henke (Bubble Point)",
                 "Napthali-Sandholm (Simultaneous Correction)", "Burningham-Otto (Sum Rates)", "Tomich TDM Solver"]
        for name in tried:
            r = distillation(auto, name)
            out["solvers"].append(r)
            line = f"{name:45s} calculated={r['calculated']} {r['wall_s']:.2f} s err={r['error'][:80]!r} {r['flowsheet_errors'][:1]}"
            if r["calculated"]:
                p = r["profile"]
                line += f" Ttop={p[0]['t']:.6f} Tbot={p[-1]['t']:.6f} Qc={r['condenser_duty']:.6g} Qr={r['reboiler_duty']:.6g}"
            print(line)
        print("stages:", out["solvers"][0]["stages_named"][:3], "...", out["solvers"][0]["stages_named"][-2:])
        print("streams:", out["solvers"][0]["streams"])
        # Tight tolerances: do the three agree then, and with each other?
        out["tight"] = []
        for name in WORKING:
            for tol in (1e-6, 1e-8, 1e-10):
                r = distillation(auto, name, tol=tol, iters=500)
                out["tight"].append(dict(tol=tol, **r))
                line = f"{name:45s} tol={tol:.0e} calculated={r['calculated']} {r['wall_s']:.2f} s err={r['error'][:60]!r}"
                if r["calculated"]:
                    p = r["profile"]
                    line += f" Ttop={p[0]['t']:.9f} Tbot={p[-1]['t']:.9f} D={r['dist']['f']:.10f}"
                    line += f" balance={balance(r):.2e}"
                print(line)
    if "failure" in SECTIONS:
        out["failure"] = []
        for label, kw in [("bottoms above the feed", dict(bottoms=120.0)), ("reflux 0.01", dict(reflux=0.01)),
                          ("bottoms 99.999", dict(bottoms=99.999))]:
            for name in WORKING:
                r = distillation(auto, name, **kw)
                out["failure"].append(dict(case=label, **r))
                line = f"{label:24s} {name:45s} calculated={r['calculated']} flowsheet errors={len(r['flowsheet_errors'])} err={r['error'][:90]!r}"
                if r["calculated"]:
                    line += f" D={r['dist']['f']:.6f} B={r['bott']['f']:.6f} balance={balance(r):.2e}"
                print(line)
    if "absorber" in SECTIONS:
        out["absorber"] = []
        global FIX_TOP
        FIX_TOP = False
        r = absorber(auto, None)
        print(f"absorber as ConnectTopProduct leaves it: calculated={r['calculated']} err={r['error'][:100]!r}")
        out["absorber_unfixed"] = r
        FIX_TOP = True
        for name in [None] + WORKING:
            r = absorber(auto, name)
            out["absorber"].append(r)
            line = f"absorber {str(name):45s} calculated={r['calculated']} {r['wall_s']:.2f} s err={r['error'][:90]!r}"
            if r["calculated"]:
                p = r["profile"]
                line += f" Ttop={p[0]['t']:.6f} Tbot={p[-1]['t']:.6f} gas={r['top']['f']:.10f} stages={len(p)}"
                line += f" methane balance={abs(RICH['f'] * RICH['z'][0] - r['top']['f'] * r['top']['z'][0] - r['bot']['f'] * r['bot']['z'][0]) / (RICH['f'] * RICH['z'][0]):.2e}"
            print(line)
    if "shortcut" in SECTIONS:
        out["shortcut"] = shortcut(auto)
        print("shortcut:", {k: v for k, v in out["shortcut"].items() if k != "props"})
    if OUT:
        with open(OUT, "w", encoding="utf-8", newline="\n") as f:
            json.dump(out, f, indent=1, default=str)


if __name__ == "__main__":
    main()
