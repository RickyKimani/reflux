"""ChemSep LITE 8.50's column solver, run by script (M7 step 0).

A .sep file is ChemSep's case: sections in brackets, most lines a value then
its description ("20 Maximum iterations").  `gf-col2.exe CASE.sep` reads
the case, solves it, and writes [Results] and [ChemSep Output] back into
the same file, with no window.  This module points a case's paths at this
install, sets its solve options, runs the solver with a timeout, and reads
the answer back.

    uv run --python <3.13> spike/chemsep/sep.py CASE.sep [--tol 1e-12]
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

CHEMSEP = Path(os.environ.get("LOCALAPPDATA", "")) / "ChemSepL8v50"
SOLVER = CHEMSEP / "bin" / "gf-col2.exe"


def read(path):
    """The file's text: ChemSep writes Latin-1 with CRLF."""
    return Path(path).read_bytes().decode("latin-1").replace("\r\n", "\n")


def write(path, text):
    Path(path).write_bytes(text.replace("\n", "\r\n").encode("latin-1"))


def sections(text):
    """{name: [lines]} in order, the bracketed names stripped of padding."""
    out = {}
    name = None
    for line in text.split("\n"):
        m = re.match(r"^\[(.+?)\]\s*$", line)
        if m:
            name = m.group(1).strip()
            out[name] = []
        elif name is not None:
            out[name].append(line)
    return out


def set_value(text, section, description, value):
    """Sets the value of the line `value description` in `section`."""
    lines = text.split("\n")
    inside = False
    for i, line in enumerate(lines):
        m = re.match(r"^\[(.+?)\]\s*$", line)
        if m:
            inside = m.group(1).strip() == section
            continue
        if inside:
            parts = line.split(None, 1)
            if len(parts) == 2 and parts[1].strip() == description:
                lines[i] = f"{value} {description}"
                return "\n".join(lines)
    raise KeyError(f"[{section}] has no line '{description}'")


def localise(text, workdir, keep_results=False):
    """Points the case's paths at this install and its temporary files at
    `workdir`, and strips any results already in it unless the case starts
    from them ("Initialization Old results")."""
    root = str(CHEMSEP) + "\\"
    paths = {
        "Device drivers path": root + "bin\\",
        "Help and Info path": root + "help\\",
        "Component data path": root + "pcd\\",
        "Property data path": root + "ipd\\",
        "Section data path": root + "ild\\",
        "Executables path": root + "bin\\",
        "Temporary path": str(workdir) + "\\",
        "Scripts path": root + "bin\\",
    }
    for key, value in paths.items():
        text = re.sub(
            r"^" + re.escape(key) + r"=.*$",
            lambda _m, k=key, v=value: f"{k}={v}",
            text,
            flags=re.M,
        )
    # Each component names its library file by the author's install path.
    text = re.sub(
        r"^Lib=.*\\([^\\]+\.pcd)\s*$",
        lambda m: f"Lib={root}pcd\\{m.group(1)}",
        text,
        flags=re.M | re.I,
    )
    end = text.find("[End of Input]")
    if end >= 0 and not keep_results:
        text = text[: end + len("[End of Input]")] + "\n"
    return text


def solve_options(text, tol=None, iterations=None, history=None, vectors=False):
    if tol is not None:
        text = set_value(text, "Solve options", "Accuracy", repr(tol))
    if iterations is not None:
        text = set_value(text, "Solve options", "Maximum iterations", iterations)
    if history is not None:
        # 1 screen, 2 file, 3 both (the GUI's list, in its order).
        text = set_value(text, "Solve options", "History Screen", 3)
        text = re.sub(
            r"^History file=.*$",
            lambda _m: f"History file={history}",
            text,
            flags=re.M,
        )
    if vectors:
        text = set_value(text, "Solve options", "Variable and function vectors", 1)
        text = set_value(text, "Solve options", "T/V/L profiles", 1)
    return text


def run(case_text, workdir, timeout=60.0):
    """Writes the case into `workdir`, solves it, and returns the solved
    text, the solver's stdout and the wall time."""
    workdir = Path(workdir)
    workdir.mkdir(parents=True, exist_ok=True)
    case = workdir / "case.sep"
    write(case, case_text)
    t0 = time.perf_counter()
    proc = subprocess.Popen(
        [str(SOLVER), str(case)],
        cwd=workdir,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    try:
        out, _ = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        subprocess.run(
            ["taskkill", "/F", "/T", "/PID", str(proc.pid)],
            capture_output=True,
        )
        out, _ = proc.communicate()
        raise RuntimeError(f"timed out after {timeout} s: {out.decode('latin-1')[-2000:]}")
    wall = time.perf_counter() - t0
    return read(case), out.decode("latin-1"), wall


def floats(line):
    return [float(x.replace("D", "E")) for x in line.split()]


def results(text):
    """The answer: converged, iterations, the profile (T, P, V, L, Q per
    stage), x and y per stage, K per stage, and the products' blocks."""
    s = sections(text)
    res = {"sections": s}
    head = "\n".join(s.get("Results", []))
    res["converged"] = "Converged" in head and "Not" not in head
    m = re.search(r"(\d+)\s+Iterations", head)
    res["iterations"] = int(m.group(1)) if m else None
    prof = []
    for line in s.get("Profiles", []):
        parts = line.split()
        if len(parts) >= 6 and parts[0].isdigit():
            prof.append([int(parts[0])] + [float(p) for p in parts[1:6]])
    res["profile"] = prof
    res["x"] = matrix(s.get("Liquid phase compositions", []))
    res["y"] = matrix(s.get("Vapour phase compositions", []))
    res["K"] = matrix(s.get("K-values", []))
    res["H"] = [
        floats(line)[1:3]
        for line in s.get("Enthalpies/Entropies", [])
        if line.split() and line.split()[0].isdigit()
    ]
    res["products"] = {}
    for name, lines in s.items():
        if name.endswith("product") or name.startswith("Sidestream"):
            res["products"][name] = product(lines)
    m = re.search(r"Time\s+(\d+)\s+milliseconds", "\n".join(s.get("ChemSep Output", [])))
    res["solve_ms"] = int(m.group(1)) if m else None
    return res


def matrix(lines):
    """A stage-by-component table printed in blocks of five stages:
    returns rows[component][stage]."""
    rows = {}
    for line in lines:
        parts = line.split()
        if len(parts) >= 2 and parts[0].isdigit() and "E" in parts[1].upper():
            rows.setdefault(int(parts[0]), []).extend(float(p) for p in parts[1:])
    return [rows[k] for k in sorted(rows)]


def product(lines):
    out = {"x": []}
    for line in lines:
        parts = line.split(None, 1)
        if len(parts) != 2:
            continue
        try:
            v = float(parts[0])
        except ValueError:
            continue
        key = parts[1].strip()
        if key.startswith("Mole fraction of component"):
            out["x"].append(v)
        else:
            out.setdefault(key, v)
    # The block lists the overall composition, then the liquid's: keep the first.
    n = len(out["x"]) // 2 if len(out["x"]) % 2 == 0 else len(out["x"])
    out["x"] = out["x"][:n]
    return out


def main():
    args = sys.argv[1:]
    tol = None
    keep = "--keep" in args
    if keep:
        args.remove("--keep")
    if "--tol" in args:
        i = args.index("--tol")
        tol = float(args[i + 1])
        del args[i : i + 2]
    src = Path(args[0])
    work = Path(tempfile.mkdtemp(prefix="sep-"))
    text = solve_options(localise(read(src), work, keep_results=keep), tol=tol, iterations=100)
    solved, out, wall = run(text, work)
    r = results(solved)
    print(f"{src.name}: converged={r['converged']} iterations={r['iterations']} "
          f"solve={r['solve_ms']} ms wall={wall:.3f} s")
    for row in r["profile"]:
        print("  ", row)
    shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
