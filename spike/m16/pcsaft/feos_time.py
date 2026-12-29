# /// script
# requires-python = ">=3.10"
# dependencies = ["feos==0.11.0", "si-units", "numpy==2.2.6"]
# ///
import subprocess, sys, time, statistics as st
import numpy as np, feos, si_units as si
rows = [("nitrogen", 1.2053, 3.3130, 90.96), ("methane", 1.0, 3.7039, 150.03), ("ethane", 1.6069, 3.5206, 191.42),
        ("propane", 2.0020, 3.6184, 208.11), ("n-butane", 2.3316, 3.7086, 222.88)]
recs = [feos.PureRecord(feos.Identifier(name=n), 1.0, m=m, sigma=s, epsilon_k=e) for n, m, s, e in rows]
eos = feos.EquationOfState.pcsaft(feos.Parameters.from_records(recs, []))
z = np.array([0.02, 0.85, 0.07, 0.04, 0.02])
S = [(200.0, 3e6), (220.0, 4e6), (180.0, 1e6)]
def med(f, reps, rounds=15):
    out = []
    for _ in range(rounds):
        t0 = time.perf_counter()
        for _ in range(reps): f()
        out.append((time.perf_counter() - t0) / reps * 1e6)
    return st.median(out)
def flash(t, p, **k): return feos.PhaseEquilibrium.tp_flash(eos, t * si.KELVIN, p * si.PASCAL, z, **k)
def three():
    for t, p in S: flash(t, p)
def beta(e):
    x, y = np.asarray(e.liquid.molefracs), np.asarray(e.vapor.molefracs)
    return float(np.dot(z - x, y - x) / np.dot(y - x, y - x))
for t, p in S: print("beta", beta(flash(t, p)))
T, P = 200.0 * si.KELVIN, 3e6 * si.PASCAL
for turn in range(2):
    print(subprocess.run([sys.argv[1]], capture_output=True, text=True, encoding="utf-8").stdout)
    print(f"FeOS: PT flash {med(three, 5) / 3:.0f} us; a state at T, P: vapour {med(lambda: feos.State(eos, T, pressure=P, composition=z, density_initialization='vapor'), 200):.1f} us, liquid {med(lambda: feos.State(eos, T, pressure=P, composition=z, density_initialization='liquid'), 200):.1f} us, stable {med(lambda: feos.State(eos, T, pressure=P, composition=z), 200):.1f} us")
    s = feos.State(eos, T, pressure=P, composition=z)
    v = s.density
    print(f"  from T and density {med(lambda: feos.State(eos, T, density=v, composition=z), 500):.1f} us, with ln phi {med(lambda: feos.State(eos, T, density=v, composition=z).ln_phi(), 500):.1f}, with its n derivatives {med(lambda: feos.State(eos, T, density=v, composition=z).n_dln_phi_dnj(), 200):.1f}")
print("iterations:", flush=True)
flash(*S[0], verbosity=feos.Verbosity.Iter)
