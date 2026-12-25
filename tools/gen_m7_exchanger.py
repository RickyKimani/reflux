# /// script
# requires-python = ">=3.11"
# dependencies = ["mpmath==1.3.0"]
# ///
"""M7 step 10's reference (criterion 12): a heat exchanger between two
single-phase streams of constant Cp, by ε–NTU's closed form at 40 digits.

For each case, the hot and cold inlets at 500 K and 300 K, each side's
molar flow and Cp (so its capacity rate C = F·Cp), counter- or co-current,
and UA = NTU·C_min:
- counter-current, ε = (1 − e^(−NTU(1 − Cr)))/(1 − Cr·e^(−NTU(1 − Cr))),
  or NTU/(1 + NTU) at Cr = 1;
- co-current, ε = (1 − e^(−NTU(1 + Cr)))/(1 + Cr);
then the duty Q = ε·C_min·(T_h,in − T_c,in), each outlet's T, and the
least approach: counter-current, the lesser of the two ends' differences;
co-current, the outlets'.

With constant Cp each side's H–T curve is a line, on which the log-mean
temperature difference is exact, so an exchanger's UA by zones is UA's
closed form whatever its zones.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m7_exchanger.py

writes testdata/m7_exchanger.json.
"""
import json
from pathlib import Path

from mpmath import mp, mpf, exp

mp.dps = 40

ROOT = Path(__file__).resolve().parent.parent
CP = 30.0  # J/(mol·K), each side's
T_HOT, T_COLD = 500.0, 300.0


def case(flow, fh, fc, ntu):
    cp = mpf(CP)
    ch, cc = mpf(fh) * cp, mpf(fc) * cp
    cmin, cmax = min(ch, cc), max(ch, cc)
    cr = cmin / cmax
    ua = mpf(ntu) * cmin
    n = mpf(ntu)
    if flow == "counter":
        eps = n / (1 + n) if cr == 1 else (1 - exp(-n * (1 - cr))) / (1 - cr * exp(-n * (1 - cr)))
    else:
        eps = (1 - exp(-n * (1 + cr))) / (1 + cr)
    q = eps * cmin * (mpf(T_HOT) - mpf(T_COLD))
    th = mpf(T_HOT) - q / ch
    tc = mpf(T_COLD) + q / cc
    approach = min(mpf(T_HOT) - tc, th - mpf(T_COLD)) if flow == "counter" else th - tc
    return {
        "flow": flow,
        "hot_flow": fh,
        "cold_flow": fc,
        "ntu": ntu,
        "UA": float(ua),
        "duty": float(q),
        "T_hot_out": float(th),
        "T_cold_out": float(tc),
        "min_approach": float(approach),
    }


def main():
    cases = []
    for flow in ["counter", "co"]:
        for fh, fc in [(10.0, 40.0), (20.0, 40.0), (40.0, 40.0), (40.0, 10.0)]:
            for ntu in [0.5, 1.0, 3.0]:
                cases.append(case(flow, fh, fc, ntu))
    out = {
        "provenance": "tools/gen_m7_exchanger.py, mpmath 1.3.0 at 40 digits: epsilon-NTU's closed form for two single-phase streams of constant Cp (M7 step 10, criterion 12)",
        "Cp": CP,
        "T_hot_in": T_HOT,
        "T_cold_in": T_COLD,
        "cases": cases,
    }
    path = ROOT / "testdata" / "m7_exchanger.json"
    path.write_bytes((json.dumps(out, indent=1) + "\n").encode("utf-8"))
    print(f"wrote {path}: {len(cases)} cases")


if __name__ == "__main__":
    main()
