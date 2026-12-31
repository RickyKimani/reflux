# /// script
# requires-python = ">=3.11"
# dependencies = ["mpmath==1.3.0"]
# ///
"""M16 step 11's references (criterion 5): columns whose trays have Murphree
efficiencies.

- `mpmath` solves M7's idealised columns (tools/gen_m7_mesh.py's, its equations and
  its Newton at 40 digits) with a tray's equilibrium rows replaced:

      ln y_ij = ln(eta_j K_ij x_ij + (1 - eta_j) y_i,j+1),

  y_i,j+1 the vapour rising from the stage below, or at the bottom of a column with no
  reboiler its feeds' own vapour. A condenser and a reboiler are equilibrium stages.
- `chemsep` solves with ChemSep LITE 8.50 at an accuracy of 1e-12: its own example with
  an efficiency, Seader's exercise 8-27 as shipped (50 %), which M7 left out; the
  absorber of Seader's 10-39 given 50 % trays, as shipped and with its gas cooled to
  270 K so that a tenth of it enters the bottom tray as liquid; and M7's PR
  depropanizer given 70 % trays. Each is in the form of m7_chemsep_examples.json, with
  its efficiency.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m16_trays.py

writes testdata/m16_trays.json, and the compounds' ChemSep numbers beside M7's in
testdata/m7_chemsep/components. A few minutes.
"""
import json
import re
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import mpmath as mp

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import gen_m7_chemsep as cs  # noqa: E402
import gen_m7_mesh as mesh  # noqa: E402

OUT = ROOT / "testdata" / "m16_trays.json"

# The case of gen_m7_mesh.py, its new name, and each run of trays' efficiency.
TRAYS = [
    ("cmo_total", "distillation", [(2, 7, 0.7)]),
    # Two runs, a tray between them left at 100 %.
    ("cmo_partial", "two_runs", [(2, 4, 0.5), (6, 9, 0.8)]),
    ("alpha_subcooled", "subcooled", [(2, 8, 0.6)]),
    ("absorber_k", "absorber", [(1, 6, 0.6)]),
]


class Trays(mesh.Column):
    def __init__(self, c, runs):
        super().__init__(c)
        self.eta = [mp.mpf(1)] * self.n
        for a, b, e in runs:
            for j in range(a - 1, b):
                self.eta[j] = mp.mpf(e)
        # The bottom stage's feeds' vapour, where nothing else rises into it.
        up = [mp.mpf(0)] * self.k
        for f in c["feeds"]:
            if f["stage"] == self.n and f["phase"] == "vapour":
                for q, i in enumerate(self.active):
                    up[q] += mesh.m(f["flows"][i])
        self.up = [v / sum(up) for v in up] if sum(up) > 0 else None

    def residual(self, x):
        f = super().residual(x)
        for j in range(self.n):
            eta = self.eta[j]
            if eta == 1:
                continue
            v, l, t = self.unpack(x, j)
            lt, vt = sum(l), sum(v)
            if j < self.n - 1:
                vn = self.unpack(x, j + 1)[0]
                rising = [q / sum(vn) for q in vn]
            else:
                rising = self.up
            for q, i in enumerate(self.active):
                kx = mp.exp(self.model.ln_k(i, t, self.p[j])) * l[q] / lt
                f[self.off[j] + self.k + q] = mp.log(v[q] / vt) - mp.log(eta * kx + (1 - eta) * rising[q])
        return f


def by_mpmath(case):
    name, new, runs = case
    c = next(c for c in mesh.CASES if c["name"] == name)
    col = Trays(c, runs)
    x, iterations = mesh.solve(col)
    assert max(abs(v) for v in col.residual(x)) < mp.mpf(10) ** -33
    assert all(v > 0 for v in x)
    xs, u = mesh.border(col, x)
    rec = dict(c, name=new, efficiencies=[list(r) for r in runs], active=col.active,
               x=[float(v) for v in xs], u=[float(v) for v in u], specs=mesh.equations(col))
    for k in ("condenser_specs", "reboiler_specs"):
        rec[k] = [list(s) for s in c[k]]
    print(f"{new:14s} {iterations} Newton iterations", flush=True)
    return rec


def with_efficiency(text, eta):
    return re.sub(r"^\S+ Default efficiency$", f"{eta!r} Default efficiency", text, flags=re.M)


def by_chemsep():
    work = Path(tempfile.mkdtemp(prefix="septrays-"))
    out = []

    def add(name, text, case, eta, settings):
        rec = {"file": name, **case, "efficiency": eta, "own": None, "k_values": None, "own_matched": None}
        if "own" in settings:
            rec["own"] = cs.solved(text, work, f"{name}_own")
        if "k_values" in settings:
            k = cs.replace_line(text, "Enthalpy", "Enthalpy ", "1 Enthalpy None")
            if case["model"]["kind"] == "gamma_phi":
                k = cs.replace_line(k, "Thermodynamics", "Vapour pressure", "3 Vapour pressure T correlation")
            rec["k_values"] = cs.solved(k, work, f"{name}_k")
        out.append(rec)
        print(f"{name:32s} {[(s, rec[s]['iterations']) for s in settings]} iterations", flush=True)

    def example(file):
        """A shipped example's text and setup, read as at 100 %."""
        text = cs.sep.read(cs.sep.CHEMSEP / file)
        return text, cs.read_example(with_efficiency(text, 1))

    text, case = example("Seader_Ex_8-27.sep")
    add("Seader_Ex_8-27.sep", text, case, 0.5, ["own", "k_values"])
    text, case = example("Seader_Ex_10-39_Absorber.sep")
    add("absorber", with_efficiency(text, 0.5), case, 0.5, ["own"])
    # Not on their K values alone: with no energy balance ChemSep's Newton wanders for
    # minutes on an absorber's 50 % trays.
    # What the gas brings to the bottom tray is then its vapour's composition, not its own.
    cold = text.replace("304.8167 Temperature", "270.0 Temperature")
    add("absorber, its gas part liquid", with_efficiency(cold, 0.5), cs.read_example(cold), 0.5, ["own"])
    index = cs.component_index()
    text = cs.build(cs.as_sweep_case(cs.MODEL_CASES[0]), index, enthalpy="eos")
    # Its feed is a liquid, so whether ChemSep would split it doesn't matter.
    add("depropanizer", with_efficiency(text, 0.7),
        cs.read_example(with_efficiency(text, 1).replace("not-split", "split")), 0.7, ["own", "k_values"])
    cas = sorted({c for r in out for c in r["model"]["cas"]})
    cs.pcd.overrides(cas, cs.MODELS_COMPONENTS)
    return out


def main():
    # mpmath's columns take a minute or two each: one a process.
    with ProcessPoolExecutor(len(TRAYS)) as pool:
        trays = pool.map(by_mpmath, TRAYS)
        chemsep = by_chemsep()
        trays = list(trays)
    OUT.write_bytes((json.dumps({
        "source": "tools/gen_m16_trays.py: columns whose trays have Murphree efficiencies. trays: M7's idealised "
                  "columns at 40 digits (mpmath 1.3.0), x and the border u in columns/stage.v's layout. chemsep: "
                  "ChemSep LITE 8.50 (gf-col2.exe) at an accuracy of 1e-12, each case as "
                  "m7_chemsep_examples.json has it, with its one efficiency",
        "trays": trays,
        "chemsep": chemsep,
    }, indent=1) + "\n").encode("utf-8"))
    print("wrote", OUT)


if __name__ == "__main__":
    main()
