# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5"]
# ///
"""Write M12's DWSIM references (step 16, criteria 1, 4 and 8):
testdata/m12_dwsim.json.

DWSIM 9.0.5's Lee-Kesler-Plocker and PC-SAFT packages by state, and its
phase envelope on Peng-Robinson, by script, each with the constants it
holds (its ChemSep database, data/pcsaft.dat, its interaction parameters),
so that each difference from reflux can be explained (DWSIM is GPL: its
numbers are compared, never vendored into the simulator). From its code
(DanWBR/dwsim, read for step 0):

- LeeKeslerPlocker.vb: Lee and Kesler's (T, P) form (D5's), with
  T_c,ij = k_ij sqrt(T_ci T_cj), a k_ij of 0 read as 1 (its matrix, as
  RET_VKij gives it, holds some pairs one way round only, so T_c,m's sum
  over i and j takes their mean with 1), and
  V_c,ij = (V_ci^(1/3) + V_cj^(1/3))^3/8 from each compound's own critical
  volume (ChemSep's), where Plocker takes V_ci = Z_ci R T_ci/P_ci with
  Z_ci = 0.2905 - 0.085 omega_i; P_c,m = (0.2905 - 0.085 omega_m) 8.314
  T_c,m/V_c,m, so a pure compound's P_c,m isn't its P_c. Enthalpies with
  R = 8.314, in kJ/kg;
- PCSAFT2.vb: Gross and Sadowski's PC-SAFT (Table 1's constants, as
  reflux's) on data/pcsaft.dat (Gross and Sadowski's parameters), Z solved
  at (T, P) and the number density P/(Z k_B T) with k_B = 1.3806504e-23
  (CODATA 2006; the SI's is 1.380649e-23), the k_ij its package holds;
- DW_ReturnPhaseEnvelope: the bubble and dew lines by flashes (TVF from
  0.3 Tb, PVF from 1 atm, in steps of 1 K and 0.25 bar), and its critical
  point.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_dwsim.py

On Windows with DWSIM 9 installed, about a minute. It reproduces its
output byte for byte on the same day.
"""
import datetime
import json
import os
import pathlib
import sys

import pythonnet

pythonnet.load("netfx")
import clr  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parent.parent
HOME = os.path.join(os.environ["LOCALAPPDATA"], "DWSIM")
sys.path.append(HOME)
os.chdir(HOME)  # DWSIM finds its databases relative to the working directory
for name in ["CapeOpen", "DWSIM.Automation", "DWSIM.Interfaces", "DWSIM.GlobalSettings", "DWSIM.SharedClasses",
             "DWSIM.Thermodynamics", "DWSIM.UnitOperations", "DWSIM.Inspector", "System.Buffers"]:
    clr.AddReference(name)

import System  # noqa: E402
from System import Array, Double  # noqa: E402
from DWSIM.Automation import Automation3  # noqa: E402
from DWSIM.Interfaces.Enums.GraphicObjects import ObjectType  # noqa: E402
from DWSIM.Thermodynamics.PropertyPackages import State  # noqa: E402

vec = lambda xs: Array[Double](list(xs))  # noqa: E731
auto = Automation3()
VERSION = str(auto.GetVersion())
KEYS = [str(k) for k in auto.AvailablePropertyPackages.Keys]
LKP = next(k for k in KEYS if "plöcker" in k.lower() or "plocker" in k.lower())
SAFT = next(k for k in KEYS if "saft" in k.lower())
PR = next(k for k in KEYS if k.strip() == "Peng-Robinson (PR)")

# (name, compounds, z, states (T K, P Pa, phase)): each state's phase one
# the mixture has there alone, or the root asked for in a two-phase state
METHANE_ETHANE = ["Methane", "Ethane"]
METHANE_DECANE = ["Methane", "N-decane"]
GAS = ["Nitrogen", "Methane", "Ethane", "Propane", "N-butane"]
GAS_Z = [0.02, 0.85, 0.07, 0.04, 0.02]
STATES = [
    ("methane-ethane", METHANE_ETHANE, [0.5, 0.5],
     [(300.0, 1e5, "V"), (300.0, 5e6, "V"), (250.0, 2e6, "V"), (200.0, 5e6, "L"), (170.0, 1e6, "L")]),
    ("methane-n-decane", METHANE_DECANE, [0.5, 0.5],
     [(500.0, 1e5, "V"), (600.0, 2e6, "V"), (400.0, 5e6, "L"), (350.0, 1e7, "L"), (450.0, 2e7, "L")]),
    ("natural gas", GAS, GAS_Z,
     [(300.0, 1e5, "V"), (300.0, 5e6, "V"), (250.0, 1e7, "V"), (200.0, 2e6, "V"), (150.0, 5e6, "L")]),
]
ENVELOPES = [("methane-ethane", METHANE_ETHANE, [0.5, 0.5]), ("natural gas", GAS, GAS_Z)]


def package(key, compounds, z):
    sim = auto.CreateFlowsheet()
    for c in compounds:
        comp = sim.AvailableCompounds[c]
        assert comp.OriginalDB == "ChemSep", (c, comp.OriginalDB)
        sim.SelectedCompounds.Add(c, comp)
    pp = sim.CreateAndAddPropertyPackage(key).__implementation__
    s = sim.AddObject(ObjectType.MaterialStream, 50, 50, "feed").GetAsObject()
    s.SetTemperature(300.0)
    s.SetPressure(1e5)
    s.SetMolarFlow(1.0)
    s.SetOverallComposition(vec(z))
    pp.CurrentMaterialStream = s
    return sim, pp


def matrix(m, n):
    return [[m[i, j] for j in range(n)] for i in range(n)]


def constants(sim, pp, compounds):
    """Each compound's constants as the package holds them, SI: Tc K, Pc Pa,
    Vc m3/kmol as ChemSep's, M kg/mol."""
    out = []
    for i, c in enumerate(compounds):
        cp = sim.SelectedCompounds[c]
        out.append({"name": c, "cas": cp.CAS_Number, "tc": list(pp.RET_VTC())[i], "pc": list(pp.RET_VPC())[i],
                    "omega": list(pp.RET_VW())[i], "vc_m3_kmol": list(pp.RET_VVC())[i],
                    "mw": cp.Molar_Weight / 1000.0})
    return out


def phase_state(p):
    return State.Liquid if p == "L" else State.Vapor


def lkp():
    out = []
    for name, compounds, z, states in STATES:
        sim, pp = package(LKP, compounds, z)
        n = len(compounds)
        rows = []
        for t, p, ph in states:
            phi = list(pp.DW_CalcFugCoeff(vec(z), t, p, phase_state(ph)))
            hdep = pp.DW_CalcEnthalpyDeparture(vec(z), t, p, phase_state(ph))
            rows.append({"T": t, "P": p, "phase": ph, "phi": phi, "h_departure_kj_kg": hdep})
        out.append({"system": name, "z": z, "compounds": constants(sim, pp, compounds),
                    "kij": matrix(pp.RET_VKij(), n), "states": rows})
    return out


def pcsaft():
    out = []
    for name, compounds, z, states in STATES:
        sim, pp = package(SAFT, compounds, z)
        n = len(compounds)
        params = []
        for c in compounds:
            cas = sim.SelectedCompounds[c].CAS_Number
            row = pp.CompoundParameters[cas]
            text = str(row.associationparams or "")
            # its association: a site count, then two site-by-site matrices
            # of kappa and epsilon, all zero for a compound that doesn't
            # associate (PCSAFT2.vb then sets NumAss to 0)
            numbers = [float(v) for line in text.splitlines()[1:] for v in line.strip("[] ").replace(";", " ").split()]
            params.append({"cas": cas, "m": row.m, "sigma": row.sigma, "epsilon_k": row.epsilon,
                           "associates": any(v != 0.0 for v in numbers)})
        kij = [[0.0] * n for _ in range(n)]
        for i in range(n):
            for j in range(n):
                if i == j:
                    continue
                a, b = params[i]["cas"], params[j]["cas"]
                ip = pp.InteractionParameters
                if ip.ContainsKey(a) and ip[a].ContainsKey(b):
                    kij[i][j] = ip[a][b].kij
                elif ip.ContainsKey(b) and ip[b].ContainsKey(a):
                    kij[i][j] = ip[b][a].kij
        rows = []
        for t, p, ph in states:
            phi = list(pp.DW_CalcFugCoeff(vec(z), t, p, phase_state(ph)))
            rows.append({"T": t, "P": p, "phase": ph, "phi": phi})
        out.append({"system": name, "z": z, "compounds": constants(sim, pp, compounds), "parameters": params,
                    "kij": kij, "states": rows})
    return out


def envelopes():
    out = []
    opts_type = next(t for a in System.AppDomain.CurrentDomain.GetAssemblies()
                     for t in (a.GetTypes() if "DWSIM" in a.FullName else []) if t.Name == "PhaseEnvelopeOptions")
    for name, compounds, z in ENVELOPES:
        sim, pp = package(PR, compounds, z)
        n = len(compounds)
        res = pp.DW_ReturnPhaseEnvelope(System.Activator.CreateInstance(opts_type))
        tb, pb, td, pd = list(res[0]), list(res[1]), list(res[5]), list(res[6])
        out.append({"system": name, "z": z, "package": PR.strip(), "compounds": constants(sim, pp, compounds),
                    "kij": matrix(pp.RET_VKij(), n),
                    "bubble": [[t, p] for t, p in zip(tb, pb)], "dew": [[t, p] for t, p in zip(td, pd)],
                    "critical": [[c[0], c[1], c[2]] for c in (list(x) for x in res[15])]})
    return out


def main():
    out = {
        "source": {"generator": "tools/gen_m12_dwsim.py", "dwsim": VERSION, "generated": datetime.date.today().isoformat(),
                   "packages": [LKP, SAFT, PR.strip()]},
        "note": ("SI but where named: T K, P Pa; phi each compound's fugacity coefficient in the phase asked for (L "
                 "or V); LKP's enthalpy departure H - H_ig in kJ/kg on its R = 8.314; the envelopes' bubble and dew "
                 "points [T, P] and critical points [T, P, V m3/mol] as DW_ReturnPhaseEnvelope gives them."),
        "lkp": lkp(),
        "pcsaft": pcsaft(),
        "envelopes": envelopes(),
    }
    (ROOT / "testdata" / "m12_dwsim.json").write_text(json.dumps(out, indent=1) + "\n", encoding="utf-8", newline="\n")
    for e in out["envelopes"]:
        print(e["system"], len(e["bubble"]), "bubble points,", len(e["dew"]), "dew points, critical", e["critical"])


if __name__ == "__main__":
    main()
