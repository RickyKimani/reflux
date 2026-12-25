"""ChemSep's binary component library, chemsep1.pcd (M7 step 0).

gf-col2.exe reads only .pcd files ("File is not PCD file" for the XML).  A
record starts on a 1024-byte block, the block a case names as its "Library
Offset"; its numbers are little-endian float32.  The offsets below were
found by searching methane's record for its XML values; `check()` holds
them for every compound in reflux's chemsep1 files.

The PCD's constants are the XML's rounded to float32, but its correlation
coefficients carry about 7 digits where the XML has 6: methane's vapour
pressure A is 39.98844147 in the PCD and 39.9884 in the XML.
"""

import os
import struct
from pathlib import Path

PCD = Path(os.environ.get("LOCALAPPDATA", "")) / "ChemSepL8v50" / "pcd" / "chemsep1.pcd"

# Byte offsets within a record.
CONSTANTS = {"tc": 106, "pc": 110, "tb": 122, "omega": 146}
# A correlation: its equation number's byte, then Tmin, Tmax, A, B, C, D, E.
CORRELATIONS = {"vapor_pressure": 252, "ideal_gas_cp": 368, "heat_of_vaporization": 281, "antoine_vapor_pressure": 629}


def load():
    return PCD.read_bytes()


def records(b):
    """{name: block offset} for every record."""
    out = {}
    for off in range(1024, len(b), 1024):
        n = b[off + 3]
        if 0 < n < 80:
            name = b[off + 4 : off + 4 + n]
            if name.isascii() and name.decode().strip() and name[:1].isalnum():
                out.setdefault(name.decode(), off)
    return out


def f32(b, at):
    return struct.unpack("<f", b[at : at + 4])[0]


def record(b, off):
    out = {k: f32(b, off + o) for k, o in CONSTANTS.items()}
    for name, o in CORRELATIONS.items():
        out[name] = {
            "eq": b[off + o],
            "t_range": [f32(b, off + o + 1), f32(b, off + o + 5)],
            "coeffs": [f32(b, off + o + 9 + 4 * i) for i in range(5)],
        }
    return out


def overrides(cas_list, out_dir, root=None):
    """Writes each compound's reflux component file into out_dir with the
    PCD's own Tc, Pc, ω and correlations (vapour pressure, ideal-gas Cp,
    ΔHvap, Antoine) in place of the XML's: what ChemSep's solver reads, for
    `components.open(root, [out_dir])` to replace the root's compounds."""
    import re
    import tomllib

    root = Path(root) if root else Path(__file__).resolve().parents[2] / "data"
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    b = load()
    recs = records(b)
    for cas in cas_list:
        src = (root / "components" / f"{cas}.toml").read_text(encoding="utf-8")
        name = tomllib.loads(src)["name"]
        r = record(b, recs[name])
        lines = src.split("\n")
        section = ""
        n = len(r[next(iter(CORRELATIONS))]["coeffs"])
        for i, line in enumerate(lines):
            m = re.match(r"^\[(.+)\]$", line)
            if m:
                section = m.group(1)
                continue
            key = line.split("=")[0].strip()
            if section == "constants" and key in CONSTANTS:
                lines[i] = f"{key} = {r[key]!r}"
            elif section.startswith("correlations.") and section.split(".", 1)[1] in CORRELATIONS:
                c = r[section.split(".", 1)[1]]
                if key == "coeffs":
                    count = len(tomllib.loads(line)["coeffs"])
                    lines[i] = "coeffs = [" + ", ".join(repr(v) for v in c["coeffs"][:count]) + "]"
                elif key == "t_range":
                    lines[i] = f"t_range = [{c['t_range'][0]!r}, {c['t_range'][1]!r}]"
        del n
        (out_dir / f"{cas}.toml").write_bytes("\n".join(lines).encode("utf-8"))
