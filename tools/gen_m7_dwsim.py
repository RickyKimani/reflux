# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["pythonnet==3.0.5", "chemicals==1.5.2", "mpmath==1.3.0", "thermo==0.6.1"]
# ///
"""Generate DWSIM 9's references for M7 (step 14, criteria 1, 6 and 12).

Run from the repository root, on Windows with DWSIM 9.0.5 installed:

    uv run --python 3.13 tools/gen_m7_dwsim.py [column] [absorber] [shortcut] [exchanger] [cat1]

with the parts to run (all by default); a part not named keeps what the file
has. It writes:

testdata/m7_dwsim/components/*.toml
    DWSIM's constants for the six compounds, as reflux component files (M4's
    form, tools/gen_m4_dwsim.py): Tc, Pc, ω, molar mass and its ideal-gas Cp.
testdata/m7_dwsim.json
    DWSIM's kij, and each part's answer:
    - column: step 0's depropanizer (ChemSep's case: ethane to n-pentane, 20
      stages with the condenser and reboiler, the feed on 10, R = 2.5,
      B = 60 mol/s, 15 bar) by Naphtali–Sandholm at 1e-10, the one of its
      three solvers that converges that tight (step 0); every stage's T, P,
      V, L and x, the duties and the products;
    - absorber: step 0's 8-stage absorber, lean n-decane over a rich gas at
      27.6 bar, its top product made the overhead vapour by hand (step 0:
      as ConnectTopProduct builds it, every solver fails);
    - shortcut: its shortcut column on the depropanizer's feed, propane and
      n-butane the keys, each 1% in the other product, R = 2.5;
    - exchanger: its heat exchanger, counter-current, given UA;
    - cat1: the owner's CAT 1 (D18), its .dwxmz named by REFLUX_CAT1 and
      kept out of the repository, loaded, solved, and every unit's duty and
      the reactors' outlets recorded (not run unless named, or the variable
      is set).

Every unit's Calculated and ErrorMessage is checked before a number is used
(DWSIM's failures are silent, M4). CI never runs it: its output is committed.
"""

import json
import os
import pathlib
import sys
import time
import tomllib

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import gen_m3_dwsim as gd  # noqa: E402  DWSIM's loader (it changes the working directory)

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "testdata" / "m7_dwsim.json"
COMPONENTS_DIR = ROOT / "testdata" / "m7_dwsim" / "components"
ALL = ["Methane", "Ethane", "Propane", "N-butane", "N-pentane", "N-decane", "N-octane", "N-heptane"]
PARTS = set(sys.argv[1:]) or {"column", "absorber", "shortcut", "exchanger"} | (
    {"cat1"} if os.environ.get("REFLUX_CAT1") else set())
TOL = "1E-10"

DEPROP = ["Ethane", "Propane", "N-butane", "N-pentane"]
FEED = dict(t=320.0, p=15e5, f=100.0, z=[0.1, 0.3, 0.5, 0.1])
STAGES, FEED_STAGE, REFLUX, BOTTOMS = 20, 10, 2.5, 60.0

ABS = ["Methane", "Ethane", "Propane", "N-butane", "N-decane"]
LEAN = dict(t=300.0, p=27.6e5, f=30.0, z=[0, 0, 0, 0, 1.0])
RICH = dict(t=305.0, p=27.6e5, f=55.0, z=[45 / 55, 5 / 55, 3 / 55, 2 / 55, 0])


class Sheet:
    """A DWSIM flowsheet on its PR package, flash tolerances at 1e-10."""

    def __init__(self, auto, comps):
        from System import Array, Double
        from DWSIM.Interfaces.Enums import FlashSetting
        from DWSIM.Interfaces.Enums.GraphicObjects import ObjectType

        self.auto, self.OT = auto, ObjectType
        self.vec = lambda xs: Array[Double](list(xs))
        self.sim = auto.CreateFlowsheet()
        self.comps = comps
        for c in comps:
            compound = self.sim.AvailableCompounds[c]
            assert compound.OriginalDB == "ChemSep", (c, compound.OriginalDB)
            self.sim.SelectedCompounds.Add(c, compound)
        self.pp = self.sim.CreateAndAddPropertyPackage("Peng-Robinson (PR)").__implementation__
        for key in (FlashSetting.PTFlash_External_Loop_Tolerance, FlashSetting.PTFlash_Internal_Loop_Tolerance,
                    FlashSetting.PHFlash_External_Loop_Tolerance, FlashSetting.PHFlash_Internal_Loop_Tolerance):
            self.pp.FlashSettings[key] = TOL
        self.x = 0
        self.units = []

    def add(self, kind, name):
        self.x += 100
        obj = self.sim.AddObject(getattr(self.OT, kind), self.x, 100, name)
        if kind not in ("MaterialStream", "EnergyStream"):
            self.units.append(obj)
        return obj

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
        """Solve, and refuse any failure: DWSIM's solver reports none of a unit's."""
        t0 = time.perf_counter()
        errs = self.auto.CalculateFlowsheet2(self.sim)
        dt = time.perf_counter() - t0
        bad = [str(e) for e in errs] if errs else []
        for u in self.units:
            o = u.GetAsObject()
            if not o.Calculated or (o.ErrorMessage or ""):
                bad.append(f"{u.GraphicObject.Tag}: calculated {o.Calculated}, {o.ErrorMessage!r}")
        if bad:
            raise RuntimeError(f"DWSIM failed: {bad}")
        return dt

    def stream(self, s):
        m = s.GetAsObject()
        ph = m.Phases[0].Properties
        return dict(t=ph.temperature, p=ph.pressure, f=ph.molarflow, h=ph.molar_enthalpy,
                    flows=[m.Phases[0].Compounds[c].MolarFlow for c in self.comps],
                    z=[m.Phases[0].Compounds[c].MoleFraction for c in self.comps])

    def constants(self):
        out = []
        for c in self.comps:
            d = self.sim.SelectedCompounds[c]
            assert d.IdealgasCpEquation == "16", (c, d.IdealgasCpEquation)
            mw = float(repr(d.Molar_Weight) + "e-3")
            out.append({"dwsim_name": c, "cas": d.CAS_Number, "tc": d.Critical_Temperature, "pc": d.Critical_Pressure,
                        "omega": d.Acentric_Factor, "mw": mw,
                        "cp": [d.Ideal_Gas_Heat_Capacity_Const_A, d.Ideal_Gas_Heat_Capacity_Const_B,
                               d.Ideal_Gas_Heat_Capacity_Const_C, d.Ideal_Gas_Heat_Capacity_Const_D,
                               d.Ideal_Gas_Heat_Capacity_Const_E]})
        k = self.pp.RET_VKij()
        kij = [[k.GetValue(i, j) for j in range(len(self.comps))] for i in range(len(self.comps))]
        return out, kij


def write_components(constants):
    """DWSIM's constants as reflux component files (M4's form)."""
    COMPONENTS_DIR.mkdir(parents=True, exist_ok=True)
    for c in constants:
        builtin = tomllib.loads((ROOT / "data" / "components" / f"{c['cas']}.toml").read_text(encoding="utf-8"))
        t_range = builtin["correlations"]["ideal_gas_cp"]["t_range"]
        text = "\n".join([
            f"# {c['dwsim_name']} ({c['cas']}), with DWSIM 9's constants for its Peng-Robinson.",
            "# Generated by tools/gen_m7_dwsim.py: don't edit.",
            "format = 1",
            f'name = "{c["dwsim_name"]}"',
            f'source = "DWSIM 9, {c["dwsim_name"]} from its ChemSep database (tools/gen_m7_dwsim.py)"',
            "",
            "[ids]",
            f'cas = "{c["cas"]}"',
            "",
            "[constants]",
            f"tc = {c['tc']!r}",
            f"pc = {c['pc']!r}",
            f"omega = {c['omega']!r}",
            f"mw = {c['mw']!r}",
            "",
            "[correlations.ideal_gas_cp]",
            "eq = 16",
            f"coeffs = [{', '.join(repr(x) for x in c['cp'])}]",
            f"t_range = [{', '.join(repr(float(x)) for x in t_range)}]",
            'units = "J/kmol/K"',
            "",
        ])
        (COMPONENTS_DIR / f"{c['cas']}.toml").write_bytes(text.encode("utf-8"))
    (COMPONENTS_DIR / "README.md").write_bytes((
        "# DWSIM 9's constants\n\n"
        "Written by [tools/gen_m7_dwsim.py](../../../tools/gen_m7_dwsim.py) from DWSIM 9's copy of the ChemSep\n"
        "database, for M7's comparisons with DWSIM's columns. They're ChemSep's data,\n"
        "under its Artistic License 2.0, as [data/components](../../../data/components/README.md) are.\n").encode("utf-8"))


def profile(col, comps):
    """The answer, from the column's own arrays (Tf, Vf, Lf, xf, yf, in
    compids' order): each stage's l and v dictionaries are empty after a
    solve, and its Vout and Lout 0."""
    ids = [str(c) for c in col.compids]
    idx = [ids.index(c) for c in comps]
    out = []
    for j, st in enumerate(col.Stages):
        out.append(dict(name=str(st.Name), t=col.Tf[j], p=st.P, v=col.Vf[j], l=col.Lf[j],
                        x=[float(col.xf[j][k]) for k in idx], y=[float(col.yf[j][k]) for k in idx]))
    return out


def column(auto):
    sh = Sheet(auto, DEPROP)
    feed = sh.feed("feed", FEED["t"], FEED["p"], FEED["f"], FEED["z"])
    colo = sh.add("DistillationColumn", "COL")
    dist = sh.add("MaterialStream", "dist")
    bott = sh.add("MaterialStream", "bott")
    qc = sh.add("EnergyStream", "Qc")
    qr = sh.add("EnergyStream", "Qr")
    col = colo.GetAsObject()
    col.SetNumberOfStages(STAGES)
    col.SetTopPressure(FEED["p"])
    for st in col.Stages:  # SetTopPressure leaves the other stages at 0 Pa (step 0)
        st.P = FEED["p"]
    col.ColumnPressureDrop = 0.0
    col.CondenserDeltaP = 0.0
    col.ConnectFeed(feed.GetAsObject(), FEED_STAGE - 1)  # 0-based from the condenser (step 0)
    col.ConnectDistillate(dist.GetAsObject())
    col.ConnectBottoms(bott.GetAsObject())
    col.ConnectCondenserDuty(qc.GetAsObject())
    col.ConnectReboilerDuty(qr.GetAsObject())
    col.SetCondenserSpec("Stream_Ratio", REFLUX, "", "")
    col.SetReboilerSpec("Product_Molar_Flow_Rate", BOTTOMS, "mol/s", "")
    col.SolvingMethodName = "Napthali-Sandholm (Simultaneous Correction)"
    col.ExternalLoopTolerance = 1e-10
    col.InternalLoopTolerance = 1e-10
    col.MaxIterations = 500
    wall = sh.solve()
    constants, kij = sh.constants()
    return dict(comps=DEPROP, feed=FEED, stages=STAGES, feed_stage=FEED_STAGE, reflux=REFLUX, bottoms=BOTTOMS,
                wall_s=wall, condenser_duty=col.CondenserDuty, reboiler_duty=col.ReboilerDuty,
                profile=profile(col, DEPROP), dist=sh.stream(dist), bott=sh.stream(bott)), constants, kij


def absorber(auto):
    import System

    sh = Sheet(auto, ABS)
    lean = sh.feed("lean", LEAN["t"], LEAN["p"], LEAN["f"], LEAN["z"])
    rich = sh.feed("rich", RICH["t"], RICH["p"], RICH["f"], RICH["z"])
    colo = sh.add("AbsorptionColumn", "ABS")
    top = sh.add("MaterialStream", "top")
    bot = sh.add("MaterialStream", "bot")
    col = colo.GetAsObject()
    col.SetNumberOfStages(8)
    for st in col.Stages:
        st.P = LEAN["p"]
    col.ColumnPressureDrop = 0.0
    col.ConnectFeed(lean.GetAsObject(), 0)
    col.ConnectFeed(rich.GetAsObject(), 7)
    col.ConnectTopProduct(top.GetAsObject())
    col.ConnectBottoms(bot.GetAsObject())
    asm = [a for a in System.AppDomain.CurrentDomain.GetAssemblies() if a.GetName().Name == "DWSIM.UnitOperations"][0]
    si_type = asm.GetType("DWSIM.UnitOperations.UnitOperations.Auxiliary.SepOps.StreamInformation")
    for si in col.MaterialStreams.Values:
        if str(si.StreamBehavior) == "Distillate":
            si.StreamPhase = System.Enum.Parse(si_type.GetNestedType("Phase"), "V")
            si.StreamBehavior = System.Enum.Parse(si_type.GetNestedType("Behavior"), "OverheadVapor")
    col.ExternalLoopTolerance = 1e-10
    col.InternalLoopTolerance = 1e-10
    col.MaxIterations = 500
    wall = sh.solve()
    constants, kij = sh.constants()
    return dict(comps=ABS, lean=LEAN, rich=RICH, stages=8, wall_s=wall, profile=profile(col, ABS),
                top=sh.stream(top), bot=sh.stream(bot)), constants, kij


def shortcut(auto):
    sh = Sheet(auto, DEPROP)
    feed = sh.feed("feed", FEED["t"], FEED["p"], FEED["f"], FEED["z"])
    sco = sh.add("ShortcutColumn", "SC")
    dist = sh.add("MaterialStream", "dist")
    bott = sh.add("MaterialStream", "bott")
    qc = sh.add("EnergyStream", "Qc")
    qr = sh.add("EnergyStream", "Qr")
    conn = lambda a, b, i, j: sh.sim.ConnectObjects(a.GraphicObject, b.GraphicObject, i, j)  # noqa: E731
    conn(feed, sco, 0, 0)
    conn(sco, dist, 0, 0)
    conn(sco, bott, 1, 0)
    conn(sco, qc, 2, 0)
    conn(qr, sco, 0, 1)
    sc = sco.GetAsObject()
    sc.m_lightkey, sc.m_heavykey = "Propane", "N-butane"
    sc.m_lightkeymolarfrac, sc.m_heavykeymolarfrac = 0.01, 0.01
    sc.m_refluxratio = REFLUX
    sc.m_condenserpressure = sc.m_boilerpressure = FEED["p"]
    wall = sh.solve()
    # Its α are K(i)/K(HK) from DW_CalcKvalue at the feed's T and P with its
    # composition (ShortcutColumn.vb), with no average over the column; for
    # this subcooled feed the K values sum against z to 1, as an incipient
    # vapour's normalised would (step 14).
    sh.pp.CurrentMaterialStream = feed.GetAsObject()
    k = [float(v) for v in sh.pp.DW_CalcKvalue(sh.vec(FEED["z"]), FEED["t"], FEED["p"])]
    fo = feed.GetAsObject()
    return dict(comps=DEPROP, feed=FEED, k=k, q=fo.Phases[3].Properties.molarfraction or 0.0,
                light_key="Propane", heavy_key="N-butane", x_lk_bottoms=0.01,
                x_hk_distillate=0.01, reflux=REFLUX, wall_s=wall, n_min=sc.m_Nmin, n=sc.m_N, r_min=sc.m_Rmin,
                feed_stage=sc.ofs, qc=sc.m_Qc, qb=sc.m_Qb, dist=sh.stream(dist), bott=sh.stream(bott))


HX = ["N-octane", "N-heptane"]
HOT = dict(t=420.0, p=5e5, f=10.0, z=[1.0, 0.0])
COLD = dict(t=300.0, p=5e5, f=15.0, z=[0.0, 1.0])


def exchanger_case(auto, mode, value):
    """reflux's exchanger test (flowsheet/exchanger_test.v): n-octane at
    420 K against n-heptane at 300 K, both 5 bar, counter-current, no
    pressure drop; by UA (U on 1 m²) or by the hot outlet's T."""
    sh = Sheet(auto, HX)
    hot = sh.feed("hot", HOT["t"], HOT["p"], HOT["f"], HOT["z"])
    cold = sh.feed("cold", COLD["t"], COLD["p"], COLD["f"], COLD["z"])
    hxo = sh.add("HeatExchanger", "HX")
    hot_out = sh.add("MaterialStream", "hot_out")
    cold_out = sh.add("MaterialStream", "cold_out")
    conn = lambda a, b, i, j: sh.sim.ConnectObjects(a.GraphicObject, b.GraphicObject, i, j)  # noqa: E731
    conn(hot, hxo, 0, 0)
    conn(cold, hxo, 0, 1)
    conn(hxo, hot_out, 0, 0)
    conn(hxo, cold_out, 1, 0)
    hx = hxo.GetAsObject()
    enum = hx.CalculationMode.GetType()
    import System

    hx.CalculationMode = System.Enum.Parse(enum, mode)
    hx.HotSidePressureDrop = 0.0
    hx.ColdSidePressureDrop = 0.0
    if mode == "CalcBothTemp_UA":
        hx.OverallCoefficient = value
        hx.Area = 1.0
    else:
        hx.HotSideOutletTemperature = value
    wall = sh.solve()
    return dict(mode=mode, value=value, wall_s=wall, q=hx.Q, lmtd=hx.LMTD, ua=hx.OverallCoefficient * hx.Area,
                hot_out=sh.stream(hot_out), cold_out=sh.stream(cold_out)), sh.constants()


def exchanger(auto):
    out = {"comps": HX, "hot": HOT, "cold": COLD, "cases": []}
    consts = None
    for mode, value in [("CalcBothTemp_UA", 3000.0), ("CalcTempColdOut", 340.0)]:
        r, consts = exchanger_case(auto, mode, value)
        out["cases"].append(r)
        print("exchanger", mode, value, "Q", r["q"], "hot out", r["hot_out"]["t"], "cold out", r["cold_out"]["t"])
    return out, consts[0], consts[1]


CAT1_UNITS = ["REFORMER PREHEATER", "REFORMER", "OXYGEN PREHEATER", "FUEL CELL", "AFTERBURNER"]
CAT1_STREAMS = ["REFORMER OVERHEAD", "FUEL CELL OVERHEAD", "AFTERBURNER OVERHEAD", "STEAM INLET"]


def cat1(auto):
    fs = auto.LoadFlowsheet(os.environ["REFLUX_CAT1"])
    t0 = time.perf_counter()
    errs = auto.CalculateFlowsheet2(fs)
    wall = time.perf_counter() - t0
    if errs:
        raise RuntimeError(f"DWSIM failed: {[str(e) for e in errs]}")
    comps = [str(c) for c in fs.SelectedCompounds.Keys]
    objs = {str(o.GraphicObject.Tag): o.__implementation__ for o in fs.SimulationObjects.Values}
    for tag, o in objs.items():
        if hasattr(o, "Calculated") and (not o.Calculated or (o.ErrorMessage or "")):
            raise RuntimeError(f"{tag}: calculated {o.Calculated}, {o.ErrorMessage!r}")
    units = {tag: objs[tag].DeltaQ for tag in CAT1_UNITS}
    streams = {}
    for tag in CAT1_STREAMS:
        m = objs[tag]
        ph = m.Phases[0].Properties
        streams[tag] = dict(t=ph.temperature, p=ph.pressure, f=ph.molarflow,
                            flows=[m.Phases[0].Compounds[c].MolarFlow for c in comps])
    return dict(comps=comps, wall_s=wall, duties_kw=units, streams=streams)


def main():
    gd.load_dwsim()
    from DWSIM.Automation import Automation3

    auto = Automation3()
    data = json.loads(OUT.read_text(encoding="utf-8")) if OUT.exists() else {}
    data["source"] = "DWSIM 9.0.5 by tools/gen_m7_dwsim.py, its PR package, flashes at 1e-10"
    consts = {}
    kijs = data.get("kij", {})
    if "column" in PARTS:
        data["column"], c, k = column(auto)
        consts.update({x["cas"]: x for x in c})
        kijs["column"] = k
        p = data["column"]["profile"]
        print("column:", f"{data['column']['wall_s']:.1f} s", "T top", p[0]["t"], "bottom", p[-1]["t"],
              "Qc", data["column"]["condenser_duty"], "Qr", data["column"]["reboiler_duty"])
    if "absorber" in PARTS:
        data["absorber"], c, k = absorber(auto)
        consts.update({x["cas"]: x for x in c})
        kijs["absorber"] = k
        p = data["absorber"]["profile"]
        print("absorber:", f"{data['absorber']['wall_s']:.1f} s", "T top", p[0]["t"], "bottom", p[-1]["t"],
              "gas", data["absorber"]["top"]["f"])
    if "exchanger" in PARTS:
        data["exchanger"], c, k = exchanger(auto)
        consts.update({x["cas"]: x for x in c})
        kijs["exchanger"] = k
    if "cat1" in PARTS:
        data["cat1"] = cat1(auto)
        print("cat1:", data["cat1"]["duties_kw"])
    if "shortcut" in PARTS:
        data["shortcut"] = shortcut(auto)
        s = data["shortcut"]
        print("shortcut:", s["n_min"], s["r_min"], s["n"], s["feed_stage"])
    data["kij"] = kijs
    if consts:
        write_components(sorted(consts.values(), key=lambda x: x["cas"]))
    OUT.write_bytes((json.dumps(data, indent=1, default=str) + "\n").encode("utf-8"))
    print("wrote", OUT)


if __name__ == "__main__":
    main()
