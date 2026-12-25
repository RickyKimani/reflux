# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["mpmath==1.3.0"]
# ///
"""ChemSep's Peng-Robinson against PR by mpmath on the PCD's constants
(M7 step 0).

    uv run --python <3.13> spike/chemsep/pr_check.py LOG CASE.sep

LOG is the solver's output with "Log thermodynamics" on; each fugacity call
there prints T to 17 digits, x and ln phi to 10.  Each call's ln phi is
recomputed at 40 digits for both roots, with the case's kij and each gas
constant tried, and the worst difference over the calls reported.
"""

import re
import sys
from pathlib import Path

import mpmath as mp

sys.path.insert(0, str(Path(__file__).parent))
import pcd  # noqa: E402
import sep  # noqa: E402

mp.mp.dps = 40


def case_data(path):
    text = sep.read(path)
    s = sep.sections(text)
    names = [line.split("=", 1)[1].strip() for line in s["Components"] if line.startswith("Name=")]
    kij = {}
    for key in s:
        if key.endswith("Data") and ("Peng" in key or "Soave" in key) and not key.startswith("Applied"):
            for line in s[key]:
                p = line.split()
                if len(p) >= 3 and p[0].isdigit() and p[1].isdigit():
                    kij[(int(p[0]) - 1, int(p[1]) - 1)] = mp.mpf(p[2])
    p = [line for line in s["Pressures"] if "Top pressure" in line][0].split()[0]
    return names, kij, mp.mpf(p)


def calls(log):
    """Each fugacity call: T, P, x, ln phi (as printed), and what asked
    for it: the last routine's line before it, and the call's options."""
    out = []
    # The solver's stdout, saved through Python, has \r\r\n line ends.
    lines = [line for line in log.replace("\r", "\n").split("\n") if line.strip()]
    i = 0
    p = None
    asker = ""
    while i < len(lines):
        if re.match(r"\* [A-Za-z]", lines[i]):
            asker = lines[i].split(":")[0].strip("* ")
        mp_ = re.search(r"\sP=\s*(\S+)", lines[i])
        if mp_ and "Fugacities" not in lines[i]:
            p = mp.mpf(mp_.group(1))
        m = re.match(r"\s*\* Fugacities: T=\s*(\S+)", lines[i])
        if m:
            t = mp.mpf(m.group(1))
            x, lnphi = [], []
            j = i + 1
            while j < len(lines) and re.match(r"\s*x\[", lines[j]):
                x.append(mp.mpf(lines[j].split("=")[1]))
                j += 1
            while j < len(lines) and "Ln(phi[" in lines[j]:
                lnphi.append(float(lines[j].split("=")[1]))
                j += 1
            if x and lnphi:
                out.append((t, p, x, lnphi, asker + " " + lines[i].split("iOpt=")[1].strip()))
            i = j
        else:
            i += 1
    return out


OMEGA_A = mp.mpf("0.45723552892138218938")  # exact: the cubic's own
OMEGA_B = mp.mpf("0.077796073903888455972")


def pr_lnphi(t, p, x, tc, pc, w, kij, r, oa=OMEGA_A, ob=OMEGA_B):
    n = len(x)
    s = sum(x)
    x = [xi / s for xi in x]
    a, b = [], []
    for i in range(n):
        k = mp.mpf("0.37464") + mp.mpf("1.54226") * w[i] - mp.mpf("0.26992") * w[i] ** 2
        al = (1 + k * (1 - mp.sqrt(t / tc[i]))) ** 2
        a.append(oa * r**2 * tc[i] ** 2 / pc[i] * al)
        b.append(ob * r * tc[i] / pc[i])
    aij = [[mp.sqrt(a[i] * a[j]) * (1 - kij.get((min(i, j), max(i, j)), 0)) for j in range(n)] for i in range(n)]
    am = sum(x[i] * x[j] * aij[i][j] for i in range(n) for j in range(n))
    bm = sum(x[i] * b[i] for i in range(n))
    A = am * p / (r * t) ** 2
    B = bm * p / (r * t)
    roots = mp.polyroots([1, -(1 - B), A - 3 * B**2 - 2 * B, -(A * B - B**2 - B**3)], maxsteps=200, extraprec=200)
    real = sorted(mp.re(z) for z in roots if abs(mp.im(z)) < mp.mpf(10) ** -30 and mp.re(z) > B)
    out = []
    for z in (real[0], real[-1]):
        lp = []
        for i in range(n):
            sa = sum(x[j] * aij[i][j] for j in range(n))
            lp.append(
                b[i] / bm * (z - 1)
                - mp.log(z - B)
                - A / (2 * mp.sqrt(2) * B) * (2 * sa / am - b[i] / bm) * mp.log((z + (1 + mp.sqrt(2)) * B) / (z + (1 - mp.sqrt(2)) * B))
            )
        out.append(lp)
    return out


def main():
    log = Path(sys.argv[1]).read_text(encoding="latin-1")
    names, kij, p = case_data(sys.argv[2])
    b = pcd.load()
    recs = pcd.records(b)
    data = [pcd.record(b, recs[n]) for n in names]
    tc = [mp.mpf(d["tc"]) for d in data]
    pc = [mp.mpf(d["pc"]) for d in data]
    w = [mp.mpf(d["omega"]) for d in data]
    cs = calls(log)
    print(f"{len(cs)} fugacity calls; P = {p}")
    for label, r in [("8.31446261815324", mp.mpf("8.31446261815324")), ("8.314462618", mp.mpf("8.314462618")),
                     ("8.31447", mp.mpf("8.31447")), ("8.3144", mp.mpf("8.3144")), ("8.314", mp.mpf("8.314"))]:
        worst = 0.0
        for t, pcall, x, printed, _ in cs[-200:]:
            roots = pr_lnphi(t, pcall, x, tc, pc, w, kij, r)
            best = min(max(abs(float(u) - v) for u, v in zip(root, printed)) for root in roots)
            worst = max(worst, best)
        print(f"R = {label}: worst |ln phi difference| over the last {min(200, len(cs))} calls {worst:.3e}")


if __name__ == "__main__":
    main()
