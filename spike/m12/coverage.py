# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["thermo==0.6.1"]
# ///
"""M12 step 0 spike: which of reflux's compounds each parameter source covers.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> spike/m12/coverage.py FEOS_DIR CLAPEYRON_DIR

FEOS_DIR holds FeOS's gross2001.json, gross2002.json, gross2002_binary.json and
esper2023.json, each saved with a feos_ prefix (feos-org/feos,
parameters/pcsaft/; Apache-2.0); CLAPEYRON_DIR
Clapeyron.jl's database CSVs (ClapeyronThermo/Clapeyron.jl, database/; MIT):
PCSAFT_like.csv, CPA_like.csv, LKP_unlike.csv, PSRK_groups.csv and the rest.
reflux's compounds are data/components/*.toml. FeOS matches by CAS; Clapeyron
names its species, so it matches by name (its `~|~` synonyms, lower case, an
`n-` dropped), and by FeOS's names for the same CAS.
"""
import csv
import glob
import json
import os
import sys
import tomllib


def norm(s):
    s = s.strip().lower().replace(" ", "")
    return s[2:] if s.startswith("n-") else s


def clapeyron_rows(path, key_cols):
    with open(path, encoding="utf-8-sig") as f:
        rows = list(csv.reader(f))
    head = rows[2]
    out = []
    for r in rows[3:]:
        if not r or not r[0].strip():
            continue
        d = dict(zip(head, r))
        out.append(tuple(set(norm(n) for n in d[c].split("~|~")) for c in key_cols) + (d,))
    return out


def main():
    feos, clap = sys.argv[1], sys.argv[2]
    comps = {}
    for p in glob.glob("data/components/*.toml"):
        if p.endswith("index.toml"):
            continue
        with open(p, "rb") as f:
            t = tomllib.load(f)
        comps[t["ids"]["cas"]] = t
    names = {cas: {norm(t["name"])} for cas, t in comps.items()}
    print(f"reflux: {len(comps)} compounds")

    # FeOS, by CAS
    for fn in ("feos_gross2001.json", "feos_gross2002.json", "feos_esper2023.json"):
        recs = json.load(open(os.path.join(feos, fn), encoding="utf-8"))
        cas = {r["identifier"]["cas"] for r in recs}
        hit = cas & comps.keys()
        for r in recs:
            c = r["identifier"]["cas"]
            if c in names:
                names[c] |= {norm(r["identifier"].get("name") or ""), norm(r["identifier"].get("iupac_name") or "")}
        print(f"FeOS {fn}: {len(recs)} records, {len(hit)} of reflux's by CAS")
    pairs = json.load(open(os.path.join(feos, "feos_gross2002_binary.json"), encoding="utf-8"))
    print(f"FeOS gross2002_binary: {len(pairs)} pairs")

    by_name = {}
    for cas, ns in names.items():
        for n in ns:
            if n:
                by_name.setdefault(n, cas)

    def match(nameset):
        for n in nameset:
            if n in by_name:
                return by_name[n]
        return None

    for fn, cols in (("PCSAFT_like.csv", ["species"]), ("CPA_like.csv", ["species"])):
        rows = clapeyron_rows(os.path.join(clap, fn), cols)
        hit = {match(r[0]) for r in rows} - {None}
        print(f"Clapeyron {fn}: {len(rows)} species, {len(hit)} of reflux's by name")
    for fn in ("LKP_unlike.csv", "PCSAFT_unlike.csv", "CPA_unlike.csv"):
        rows = clapeyron_rows(os.path.join(clap, fn), ["species1", "species2"])
        both = sum(1 for r in rows if match(r[0]) and match(r[1]))
        print(f"Clapeyron {fn}: {len(rows)} pairs, {both} with both compounds in reflux")

    # PSRK: thermo's subgroups are UNIFAC's numbers, gases added. A compound is
    # covered if every one of its UNIFAC (VLE) subgroups is in PSRK's table and
    # every pair of their main groups has PSRK's parameters.
    from thermo.unifac import PSRKSG, PSRKIP
    covered = 0
    pairs_missing = 0
    with_groups = 0
    for cas, t in comps.items():
        g = t.get("groups", {}).get("unifac_vle")
        if not g:
            continue
        with_groups += 1
        sgs = [int(k) for k in g]
        if not all(s in PSRKSG for s in sgs):
            continue
        mains = {PSRKSG[s].main_group_id for s in sgs}
        ok = all(a == b or (b in PSRKIP.get(a, {})) for a in mains for b in mains)
        covered += ok
        pairs_missing += not ok
    print(f"PSRK (thermo's table): {with_groups} reflux compounds with UNIFAC groups, {covered} fully covered, "
          f"{pairs_missing} with a main-group pair missing")
    mc = sum(1 for t in comps.values() if t.get("parameters", {}).get("mathias_copeman_c1", 0) != 0)
    print(f"Mathias-Copeman constants: {mc} of reflux's compounds")


if __name__ == "__main__":
    main()
