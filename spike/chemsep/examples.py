"""ChemSep LITE's shipped examples, re-solved at 1e-12 against the
profiles they ship with (M7 step 0).

    uv run --python <3.13> spike/chemsep/examples.py [OUT.json]

Each example that holds [Results] is solved again from ChemSep's automatic
start, at an accuracy of 1e-12 and up to 200 iterations, and its stage T,
flows, x and y and products compared with the shipped answer, which was
solved at the file's own accuracy.  The shipped T has 0.01 K, x and y 10
significant figures, flows 7, the products 14.
"""

import json
import shutil
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import sep  # noqa: E402


def value(lines, description):
    for line in lines:
        parts = line.split(None, 1)
        if len(parts) == 2 and parts[1].strip() == description:
            return parts[0]
    return None


def describe(text):
    s = sep.sections(text)
    op = s.get("Operation", [])
    th = s.get("Thermodynamics", [])
    so = s.get("Solve options", [])
    kind = next((line.split(None, 3)[3] for line in op if "Operation kind" in line), "?")
    kmodel = next((line.split(None, 3)[3] for line in th if "K model" in line), "?")
    extra = ""
    for line in th:
        if "Activity coefficient" in line and not line.startswith("*"):
            extra = line.split("Activity coefficient", 1)[1].strip()
        if "Cubic EOS" in line and not line.startswith("*"):
            extra = line.split("Cubic EOS", 1)[1].strip()
    enth = next((line.split(None, 2)[2] for line in s.get("Enthalpy", []) if " Enthalpy " in line and "reference" not in line), "?")
    model = next((line for line in s.get("Simulation Model", []) if not line.startswith("*") and line.strip()), "")
    return {
        "kind": kind,
        "K": f"{kmodel} {extra}".strip(),
        "H": enth,
        "accuracy": value(so, "Accuracy"),
        "init": next((line.split(None, 2)[2] for line in so if " Initialization " in line), "?"),
        "operation": next((line.split(None, 2)[2] for line in op if " Operation " in line and "kind" not in line), "?"),
        "rate_based": bool(model),
        "condenser": next((line.split(None, 2)[2] for line in op if " Condenser " in line), "?"),
        "reboiler": next((line.split(None, 2)[2] for line in op if " Reboiler " in line), "?"),
    }


def compare(a, b):
    """Worst differences between two results: |ΔT| (K), relative Δ in V
    and L, |Δx| and |Δy|, and relative Δ in the products' flows."""
    out = {}
    pa, pb = a["profile"], b["profile"]
    if len(pa) != len(pb) or not pa:
        return {"stages": (len(pa), len(pb))}
    out["dT"] = max(abs(r[1] - s[1]) for r, s in zip(pa, pb))
    out["dV"] = max(abs(r[3] - s[3]) / max(abs(s[3]), 1e-300) for r, s in zip(pa, pb) if s[3])
    out["dL"] = max(abs(r[4] - s[4]) / max(abs(s[4]), 1e-300) for r, s in zip(pa, pb) if s[4])
    for key in ("x", "y"):
        if a[key] and len(a[key]) == len(b[key]):
            out["d" + key] = max(abs(u - v) for ra, rb in zip(a[key], b[key]) for u, v in zip(ra, rb))
    flows = []
    for name, prod in b["products"].items():
        if name in a["products"] and "Flow rate" in prod and prod["Flow rate"]:
            flows.append(abs(a["products"][name]["Flow rate"] - prod["Flow rate"]) / abs(prod["Flow rate"]))
            ta, tb = a["products"][name].get("Temperature [K]"), prod.get("Temperature [K]")
            if ta is not None and tb is not None:
                out.setdefault("dT_products", 0.0)
                out["dT_products"] = max(out["dT_products"], abs(ta - tb))
    if flows:
        out["dF_products"] = max(flows)
    return out


def main():
    out_path = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    rows = []
    for path in sorted(sep.CHEMSEP.glob("*.sep")):
        text = sep.read(path)
        info = {"file": path.name, **describe(text)}
        if "[Results]" not in text:
            info["status"] = "no shipped results"
            rows.append(info)
            print(f"{path.name:58s} no shipped results")
            continue
        shipped = sep.results(text)
        info["shipped_converged"] = shipped["converged"]
        info["shipped_iterations"] = shipped["iterations"]
        work = Path(tempfile.mkdtemp(prefix="sep-"))
        try:
            # A case shipped to start from its own results keeps them.
            case = sep.localise(text, work, keep_results=info["init"] == "Initialization Old results")
            case = sep.solve_options(case, tol=1e-12, iterations=200)
            solved, stdout, wall = sep.run(case, work, timeout=120)
            r = sep.results(solved)
            info.update(
                status="solved" if r["converged"] else "not converged",
                iterations=r["iterations"],
                wall_s=round(wall, 3),
                diff=compare(r, shipped) if shipped["profile"] else {},
            )
            if not r["converged"]:
                info["tail"] = stdout[-600:]
        except Exception as e:  # noqa: BLE001
            info["status"] = f"error: {e}"[:300]
        finally:
            shutil.rmtree(work, ignore_errors=True)
        rows.append(info)
        d = info.get("diff", {})
        print(
            f"{path.name:58s} {info['status']:14s} it={info.get('iterations')!s:>4} "
            f"(shipped {info['shipped_iterations']!s:>3} at {info['accuracy']}) "
            f"dT={d.get('dT', float('nan')):.2e} dx={d.get('dx', float('nan')):.1e} "
            f"dF={d.get('dF_products', float('nan')):.1e} {info['K']} | {info['H']}"
        )
    if out_path:
        out_path.write_text(json.dumps(rows, indent=1), encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
