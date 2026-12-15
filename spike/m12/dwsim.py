# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5"]
# ///
"""M12 step 0 spike: DWSIM 9.0.5's LKP and PC-SAFT packages and its phase
envelope, each run once from a script, to show step 16 can use them.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> spike/m12/dwsim.py

Its code (DanWBR/dwsim, read for this step): LeeKeslerPlocker.vb's Z_LK finds
each fluid's own Vr at the mixture's (Tr, Pr) and interpolates Z, H and ln phi
in omega/0.3978 (Lee and Kesler's (T, P) form, D5's), with R = 8.314, a k_ij
of 0 read as 1, and each compound's own Vc (ChemSep's) in Plocker's Vc,ij
where Plocker has Zc = 0.2905 - 0.085 omega. PCSAFT2.vb is Gross and
Sadowski's PC-SAFT with association, its 94 compounds in Data/pcsaft.dat.
DW_ReturnPhaseEnvelope steps T and P by flashes (TVF from 0.3 Tb, PVF from
1 atm, 1 K and 0.25 bar steps), not by Michelsen's continuation.
"""
import os
import sys

import pythonnet

pythonnet.load("netfx")
import clr  # noqa: E402

HOME = os.path.join(os.environ["LOCALAPPDATA"], "DWSIM")
sys.path.append(HOME)
os.chdir(HOME)
for name in ["CapeOpen", "DWSIM.Automation", "DWSIM.Interfaces", "DWSIM.GlobalSettings", "DWSIM.SharedClasses",
             "DWSIM.Thermodynamics", "DWSIM.UnitOperations", "DWSIM.Inspector", "System.Buffers"]:
    clr.AddReference(name)

from System import Array, Double  # noqa: E402
from DWSIM.Automation import Automation3  # noqa: E402
from DWSIM.Interfaces.Enums.GraphicObjects import ObjectType  # noqa: E402
from DWSIM.Thermodynamics.PropertyPackages import State  # noqa: E402

vec = lambda xs: Array[Double](list(xs))  # noqa: E731
auto = Automation3()
print("DWSIM", auto.GetVersion())
names = [str(k) for k in auto.AvailablePropertyPackages.Keys]
print("packages:", [n for n in names if any(s in n.lower() for s in ("lee", "saft", "psrk", "plock", "ws", "mhv"))])


def package(name, compounds, z):
    sim = auto.CreateFlowsheet()
    for c in compounds:
        sim.SelectedCompounds.Add(c, sim.AvailableCompounds[c])
    pp = sim.CreateAndAddPropertyPackage(name).__implementation__
    s = sim.AddObject(ObjectType.MaterialStream, 50, 50, "feed").GetAsObject()
    s.SetTemperature(300.0)
    s.SetPressure(1e5)
    s.SetMolarFlow(1.0)
    s.SetOverallComposition(vec(z))
    pp.CurrentMaterialStream = s
    return pp, s


lkp = next(n for n in names if "plock" in n.lower() or "lee-kesler-pl" in n.lower())
saft = next(n for n in names if "saft" in n.lower())
for name in (lkp, saft):
    pp, _ = package(name, ["Methane", "N-decane"], [0.5, 0.5])
    for t, p, st in ((400.0, 1e5, State.Vapor), (400.0, 5e6, State.Liquid)):
        phi = list(pp.DW_CalcFugCoeff(vec([0.5, 0.5]), t, p, st))
        print(f"{name}: methane-n-decane 50/50 {t} K {p / 1e5} bar {st}: phi {phi}")

# The envelope, on PR, methane-ethane 50/50.
pr = next(n for n in names if n.strip() == "Peng-Robinson (PR)")
pp, s = package(pr, ["Methane", "Ethane"], [0.5, 0.5])
opts_type = next(t for a in __import__("System").AppDomain.CurrentDomain.GetAssemblies()
                 for t in (a.GetTypes() if "DWSIM" in a.FullName else []) if t.Name == "PhaseEnvelopeOptions")
opts = __import__("System").Activator.CreateInstance(opts_type)
res = pp.DW_ReturnPhaseEnvelope(opts)
tb, pb, td, pd, cp = list(res[0]), list(res[1]), list(res[5]), list(res[6]), list(res[15])
print(f"PR envelope ({opts_type.FullName}): {len(tb)} bubble points, {len(td)} dew points, critical {[list(c) for c in cp]}")
