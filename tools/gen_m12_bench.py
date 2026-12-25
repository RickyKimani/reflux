# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pythonnet==3.0.5", "feos==0.11.0", "teqp==0.23.1", "numpy==2.2.6"]
# ///
"""Write testdata/m12_bench.json: M12's speed (step 17, criterion 12), each
model's PT flash and an envelope by reflux, DWSIM 9's same packages and
FeOS, and teqp's fugacity coefficients, in one session.
tools/benchmarks.vsh adds it to docs/benchmarks.md.

Run from the repository root, on Windows with DWSIM 9 installed and V on
the PATH:

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_bench.py [--exe BENCH_M12_EXE]

About twenty minutes, half of it building tools/bench_m12.v with gcc -prod
(--exe takes one built so). The cases (tools/bench_m12.v's):

- a natural gas, nitrogen 0.02, methane 0.85, ethane 0.07, propane 0.04,
  n-butane 0.02 (tools/gen_m12_dwsim.py's), by PR, LKP and PC-SAFT: PT
  flashes at 200 K and 3 MPa, 220 K and 4 MPa, 180 K and 1 MPa, each
  two-phase; its envelope; and, for teqp, ln phi at 250 K and 5 MPa's
  vapour volume;
- water-methanol by CPA and CO2-methanol by PSRK, three PT flashes each,
  reflux's alone: DWSIM 9 has neither package (its list is recorded), FeOS
  neither model, and teqp no flash.

- reflux: bench_m12.exe, 20 rounds (an envelope 5), before the others' runs
  and again after; it prints each gas model's parameters, from which FeOS's
  and teqp's fluids are built, so all three hold the same numbers.
- DWSIM: its Peng-Robinson, Lee-Kesler-Plocker and PC-SAFT packages at
  their defaults on its own ChemSep constants, CalculateEquilibrium by PT,
  20 rounds; DW_ReturnPhaseEnvelope (bubble and dew lines by its flashes),
  3 rounds.
- FeOS: PhaseEquilibrium.tp_flash on PC-SAFT and PR, 20 rounds; its dew
  and bubble point lines (100 points each, from 120 K) for the envelope, 3
  rounds. Its PR has no kij here (reflux's pr.ipd kij for these pairs are
  given it as BinaryRecords).
- teqp: get_fugacity_coefficients on PC-SAFT and PR at reflux's state,
  2,000 calls a round, 20 rounds; ln phi recorded.

Timings vary from run to run, so this can't reproduce its output byte for
byte.
"""
import datetime
import importlib.metadata
import json
import os
import pathlib
import platform
import re
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "testdata" / "m12_bench.json"
sys.path.insert(0, str(ROOT / "tools"))
cwd = os.getcwd()
import gen_m12_dwsim as gd  # noqa: E402  loads DWSIM, and changes to its directory

os.chdir(cwd)
import feos  # noqa: E402
import numpy as np  # noqa: E402
import si_units as si  # noqa: E402
import teqp  # noqa: E402
from DWSIM.Interfaces.Enums import FlashCalculationType  # noqa: E402

REFLUX_ROUNDS, OTHER_ROUNDS, ENVELOPE_ROUNDS, TEQP_CALLS = 20, 20, 3, 2000
STATES = [(200.0, 3e6), (220.0, 4e6), (180.0, 1e6)]
F_STATE = (250.0, 5e6)


def cpu_name():
    """The processor's name, as tools/gen_m3_bench.py gives it."""
    try:
        out = subprocess.run(["powershell", "-NoProfile", "-Command", "(Get-CimInstance Win32_Processor).Name"],
                             capture_output=True, text=True, timeout=60).stdout
        return out.strip() or platform.processor()
    except (OSError, subprocess.SubprocessError):
        return platform.processor()


def build(tmp):
    exe = pathlib.Path(tmp) / "bench_m12.exe"
    env = dict(os.environ, V_C_ERROR_BUG_REPORT_DISABLED="1")
    subprocess.run(["v", "-prod", "-cc", "gcc", "-nocache", "-o", str(exe), "tools/bench_m12.v"], cwd=ROOT,
                   check=True, env=env)
    return exe


def reflux_round(exe):
    out = subprocess.run([str(exe), str(REFLUX_ROUNDS)], cwd=ROOT, capture_output=True, text=True, check=True)
    return json.loads(out.stdout)


def timed(model, kind, calls, rounds, reps=1):
    """A case's answers, then each round's microseconds per call; or the
    error its first call raised."""
    try:
        answers = [c() for c in calls]
    except Exception as e:  # noqa: BLE001  a failure is a result to record
        return {"model": model, "kind": kind, "error": f"{type(e).__name__}: {str(e).splitlines()[0][:200]}"}
    us = []
    for _ in range(rounds):
        t0 = time.perf_counter_ns()
        for _ in range(reps):
            for c in calls:
                c()
        us.append((time.perf_counter_ns() - t0) / 1e3 / len(calls) / reps)
    flat = []
    for a in answers:
        flat.extend(a if isinstance(a, list) else [a])
    return {"model": model, "kind": kind, "us": us, "answers": flat}


def dwsim_cases():
    out = []
    for model, key in [("PR", gd.PR), ("LKP", gd.LKP), ("PC-SAFT", gd.SAFT)]:
        _, pp = gd.package(key, gd.GAS, gd.GAS_Z)
        z = gd.vec(gd.GAS_Z)
        pt = [lambda t=t, p=p: pp.CalculateEquilibrium(FlashCalculationType.PressureTemperature, p, t, z, None, 0.0)
              .GetVaporPhaseMoleFraction() for t, p in STATES]
        out.append(timed(model, "pt", pt, OTHER_ROUNDS))
        opts = next(t for a in gd.System.AppDomain.CurrentDomain.GetAssemblies()
                    for t in (a.GetTypes() if "DWSIM" in a.FullName else []) if t.Name == "PhaseEnvelopeOptions")

        def envelope(pp=pp):
            res = pp.DW_ReturnPhaseEnvelope(gd.System.Activator.CreateInstance(opts))
            td, pd = list(res[5]), list(res[6])
            tb, pb = list(res[0]), list(res[1])
            pts = [(t, p) for t, p in zip(td + tb, pd + pb) if t > 0 and p > 0]
            ct = max(pts, key=lambda q: q[0])
            cb = max(pts, key=lambda q: q[1])
            return [ct[0], ct[1], cb[0], cb[1], float(len(tb) + len(td))]
        out.append(timed(model, "envelope", [envelope], ENVELOPE_ROUNDS))
        print("DWSIM", model, [(c["kind"], c.get("answers", c.get("error"))) for c in out[-2:]], flush=True)
    return out


def numbers(text):
    return [float(v) for v in re.findall(r"[-+]?\d+(?:\.\d+)?(?:e[-+]?\d+)?", text)]


def feos_eos(par):
    """FeOS's PC-SAFT or PR on reflux's parameters, as bench_m12 printed them."""
    names = par["names"]
    nc = len(names)
    recs, binary = [], []
    for i, name in enumerate(names):
        ident = feos.Identifier(name=name)
        if par["model"] == "PC-SAFT":
            m, sigma, eps = numbers(par["texts"][i])[:3]
            recs.append(feos.PureRecord(ident, 1.0, m=m, sigma=sigma, epsilon_k=eps))
        else:
            recs.append(feos.PureRecord(ident, 1.0, tc=par["tc"][i], pc=par["pc"][i], acentric_factor=par["omega"][i]))
    for p in par["pairs"]:
        i, j, k = p.split(" ", 2)
        binary.append(feos.BinaryRecord(feos.Identifier(name=names[int(i)]), feos.Identifier(name=names[int(j)]),
                                        k_ij=float(k)))
    if par["kij"]:
        for i in range(nc):
            for j in range(i + 1, nc):
                k = par["kij"][i * nc + j]
                if k != 0.0:
                    binary.append(feos.BinaryRecord(feos.Identifier(name=names[i]), feos.Identifier(name=names[j]),
                                                    k_ij=k))
    params = feos.Parameters.from_records(recs, binary)
    if par["model"] == "PC-SAFT":
        return feos.EquationOfState.pcsaft(params)
    return feos.EquationOfState.peng_robinson(params)


def feos_cases(parameters):
    out = []
    z = np.array(gd.GAS_Z)
    for par in parameters:
        if par["model"] not in ("PC-SAFT", "PR"):
            continue
        eos = feos_eos(par)
        pt = [lambda t=t, p=p: beta(eos, t, p, z) for t, p in STATES]
        out.append(timed(par["model"], "pt", pt, OTHER_ROUNDS))

        def envelope(eos=eos):
            dew = feos.PhaseDiagram.dew_point_line(eos, z, 120 * si.KELVIN, 100)
            bub = feos.PhaseDiagram.bubble_point_line(eos, z, 120 * si.KELVIN, 100)
            t = list(np.asarray(dew.vapor.temperature / si.KELVIN)) + list(np.asarray(bub.liquid.temperature / si.KELVIN))
            p = list(np.asarray(dew.vapor.pressure / si.PASCAL)) + list(np.asarray(bub.liquid.pressure / si.PASCAL))
            pts = [(a, b) for a, b in zip(t, p) if np.isfinite(a) and np.isfinite(b)]
            ct = max(pts, key=lambda q: q[0])
            cb = max(pts, key=lambda q: q[1])
            return [float(ct[0]), float(ct[1]), float(cb[0]), float(cb[1]), float(len(pts))]
        out.append(timed(par["model"], "envelope", [envelope], ENVELOPE_ROUNDS))
        print("FeOS", par["model"], [(c["kind"], c.get("answers", c.get("error"))) for c in out[-2:]], flush=True)
    return out


def beta(eos, t, p, z):
    """FeOS's PT flash, its vapour fraction: its phases are intensive, so
    beta is the balance's least-squares fit, z = x + beta (y - x)."""
    e = feos.PhaseEquilibrium.tp_flash(eos, t * si.KELVIN, p * si.PASCAL, z)
    x, y = np.asarray(e.liquid.molefracs), np.asarray(e.vapor.molefracs)
    return float(np.dot(z - x, y - x) / np.dot(y - x, y - x))


def teqp_model(par):
    names = par["names"]
    nc = len(names)
    if par["model"] == "PC-SAFT":
        coeffs = []
        for i, name in enumerate(names):
            m, sigma, eps = numbers(par["texts"][i])[:3]
            coeffs.append({"name": name, "m": m, "sigma_Angstrom": sigma, "epsilon_over_k": eps, "BibTeXKey": "reflux"})
        k = [[0.0] * nc for _ in range(nc)]
        for p in par["pairs"]:
            i, j, v = p.split(" ", 2)
            k[int(i)][int(j)] = k[int(j)][int(i)] = float(v)
        return teqp.make_model({"kind": "PCSAFT", "model": {"coeffs": coeffs, "kmat": k}})
    k = [[par["kij"][i * nc + j] for j in range(nc)] for i in range(nc)]
    return teqp.make_model({"kind": "PR", "model": {"Tcrit / K": par["tc"], "pcrit / Pa": par["pc"],
                                                     "acentric": par["omega"], "kmat": k}})


def teqp_cases(parameters, reflux):
    out = []
    for par in parameters:
        if par["model"] not in ("PC-SAFT", "PR"):
            continue
        case = next(c for c in reflux["cases"] if c["model"] == par["model"] and c["kind"] == "residual")
        v = case["answers"][0]  # m3 for one mole of the gas
        rhovec = np.array(gd.GAS_Z) / v
        model = teqp_model(par)
        t = F_STATE[0]
        call = [lambda: [float(v) for v in np.log(model.get_fugacity_coefficients(t, rhovec))]]
        out.append(timed(par["model"], "ln_phi", call, OTHER_ROUNDS, reps=TEQP_CALLS))
        print("teqp", par["model"], out[-1].get("answers", out[-1].get("error")), flush=True)
    return out


def main():
    t_start = time.perf_counter()
    exe = None
    if "--exe" in sys.argv:
        exe = pathlib.Path(sys.argv[sys.argv.index("--exe") + 1]).resolve()
    else:
        exe = build(tempfile.mkdtemp())
    info = json.loads(subprocess.run([str(exe), "--build"], capture_output=True, text=True, check=True).stdout)
    print("reflux, before", flush=True)
    before = reflux_round(exe)
    feos_out = feos_cases(before["parameters"])
    teqp_out = teqp_cases(before["parameters"], before)
    dwsim = dwsim_cases()
    print("reflux, after", flush=True)
    after = reflux_round(exe)
    data = {
        "source": {
            "generated": datetime.date.today().isoformat(),
            "generator": "tools/gen_m12_bench.py",
            "python": platform.python_version(),
            "dwsim": gd.VERSION,
            "feos": importlib.metadata.version("feos"),
            "teqp": importlib.metadata.version("teqp"),
            "pythonnet": importlib.metadata.version("pythonnet"),
        },
        "machine": {"cpu": cpu_name(), "logical_cpus": os.cpu_count(), "os": platform.platform()},
        "reflux_build": info,
        "dwsim_packages": [k.strip() for k in gd.KEYS],
        "note": ("M12's speed: a natural gas's PT flashes (200 K 3 MPa, 220 K 4 MPa, 180 K 1 MPa) and envelope by PR, "
                 "LKP and PC-SAFT in reflux (gcc -prod), DWSIM 9 and FeOS; ln phi at 250 K and 5 MPa's vapour volume "
                 "by reflux's residual and teqp; CPA's and PSRK's PT flashes, reflux's alone. Each round's "
                 "microseconds per call, and each call's answers: the vapour fraction; the envelope's "
                 "cricondentherm T, P and cricondenbar T, P and its points; V and F's first derivatives; ln phi."),
        "reflux_before": before["cases"],
        "reflux_after": after["cases"],
        "parameters": before["parameters"],
        "dwsim": dwsim,
        "feos": feos_out,
        "teqp": teqp_out,
        "seconds": round(time.perf_counter() - t_start, 1),
    }
    OUT.write_text(json.dumps(data, indent=1) + "\n", encoding="utf-8", newline="\n")
    print(f"wrote {OUT.relative_to(ROOT)}", flush=True)
    sys.stdout.flush()
    os._exit(0)


if __name__ == "__main__":
    main()
