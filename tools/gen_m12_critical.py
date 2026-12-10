# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["numpy==2.2.6", "teqp==0.23.1"]
# ///
"""M12 step 9's reference (criterion 7): critical points by teqp 0.23.1,
pure fluids' (solve_pure_critical) and binary critical curves
(trace_critical_arclength_binary, from the first component's critical
point), on Peng-Robinson (canonical_PR: Soave's alpha with PR's kappa,
Omega_a and Omega_b exact, as reflux's) and Gross and Sadowski's PC-SAFT
(its Table 1 constants, as reflux's; the records Gross and Sadowski 2001's,
as FeOS's gross2001.json and testdata/m12_pcsaft.json carry them).

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_critical.py

Writes testdata/m12_critical.json. Each binary curve keeps every point teqp
gives whose mole fraction of the first component lies in (0.02, 0.98), every
k-th so that about twenty remain, with T, P and the molar density; each
pure fluid T, P and the density. R is teqp's, 8.31446261815324, reflux's.
"""
import json
from pathlib import Path

import numpy as np
import teqp

OUT = Path(__file__).resolve().parent.parent / "testdata" / "m12_critical.json"

# Tc (K), Pc (Pa), omega: a set of constants, the same in both programs.
# canonical_PR takes PR78's kappa above omega = 0.491 (reflux's PR is PR76's
# at every omega), so n-decane's omega is DIPPR's 0.4884, below it, not
# ChemSep's 0.4923.
PR = {
    "methane": (190.564, 4.599e6, 0.0115),
    "carbon dioxide": (304.21, 7.383e6, 0.2236),
    "n-decane": (617.7, 2.11e6, 0.4884),
}
# m, sigma (A), epsilon/k (K), and Tc (K) for reflux's floor (D6): Gross
# and Sadowski 2001's Table 2.
SAFT = {
    "methane": (1.0, 3.7039, 150.03, 190.56),
    "carbon dioxide": (2.0729, 2.7852, 169.21, 304.21),
    "n-decane": (4.6627, 3.8384, 243.87, 617.7),
}


def pr_model(names, k):
    tc = [PR[n][0] for n in names]
    pc = [PR[n][1] for n in names]
    om = [PR[n][2] for n in names]
    kmat = np.array([[0.0, k], [k, 0.0]]) if len(names) == 2 else np.zeros((1, 1))
    return teqp.canonical_PR(tc, pc, om, kmat)


def saft_model(names, k):
    coeffs = [{"name": n, "m": SAFT[n][0], "sigma_Angstrom": SAFT[n][1], "epsilon_over_k": SAFT[n][2],
               "BibTeXKey": "Gross-IECR-2001"} for n in names]
    model = {"coeffs": coeffs}
    if len(names) == 2:
        model["kmat"] = [[0.0, k], [k, 0.0]]
    return teqp.make_model({"kind": "PCSAFT", "model": model})


def pure(kind, name):
    m = pr_model([name], 0.0) if kind == "PR" else saft_model([name], 0.0)
    tc0 = PR[name][0] if kind == "PR" else SAFT[name][3]
    # a start from the critical Z of PR, 0.307: close enough for both
    pc0 = PR[name][1]
    rho0 = pc0 / (0.307 * 8.31446261815324 * tc0)
    tc, rhoc = m.solve_pure_critical(tc0, rho0)
    z = np.array([1.0])
    p = float(rhoc * m.get_R(z) * tc * (1.0 + m.get_Ar01(tc, rhoc, z)))
    return {"model": kind, "name": name, "t": float(tc), "p": p, "rho": float(rhoc)}


def curve(kind, names, k):
    m = pr_model(names, k) if kind == "PR" else saft_model(names, k)
    first = pure(kind, names[0])
    rhovec0 = np.array([first["rho"], 0.0])
    opt = teqp.TCABOptions()
    opt.polish = True
    opt.max_step_count = 5000
    pts = m.trace_critical_arclength_binary(first["t"], rhovec0, None, opt)
    rows = []
    for d in pts:
        rho = [d["rho0 / mol/m^3"], d["rho1 / mol/m^3"]]
        x0 = rho[0] / (rho[0] + rho[1])
        if 0.02 < x0 < 0.98:
            rows.append({"x": [x0, 1.0 - x0], "t": d["T / K"], "p": d["p / Pa"], "rho": rho[0] + rho[1]})
    every = max(1, len(rows) // 20)
    rows = rows[::every]
    return {"model": kind, "names": names, "kij": k, "points": rows, "teqp_points": len(pts)}


def main():
    pures = [pure(kind, n) for kind in ("PR", "PC-SAFT") for n in ("methane", "carbon dioxide", "n-decane")]
    curves = [
        curve("PR", ["carbon dioxide", "n-decane"], 0.0),
        curve("PR", ["methane", "carbon dioxide"], 0.1),
        curve("PC-SAFT", ["methane", "carbon dioxide"], 0.03),
        curve("PC-SAFT", ["carbon dioxide", "n-decane"], 0.0),
    ]
    out = {
        "source": ("teqp 0.23.1: solve_pure_critical and trace_critical_arclength_binary (each point "
                   "polished), on canonical_PR and PC-SAFT (Gross and Sadowski 2001's records); "
                   "tools/gen_m12_critical.py"),
        "pr": {n: {"tc": v[0], "pc": v[1], "omega": v[2]} for n, v in PR.items()},
        "pcsaft": {n: {"m": v[0], "sigma": v[1], "eps": v[2], "tc": v[3]} for n, v in SAFT.items()},
        "pure": pures,
        "curves": curves,
    }
    OUT.write_text(json.dumps(out, indent=1, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
    for c in curves:
        print(c["model"], c["names"], c["kij"], len(c["points"]), "of", c["teqp_points"])


if __name__ == "__main__":
    main()
