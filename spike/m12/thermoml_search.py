"""M12 step 16: which ThermoML archive entries hold data for criteria 1, 3,
4, 5, 7, 8 and 9. It asks the archive's public search API (NIST TRC,
https://trc.nist.gov/ThermoML/) for every entry with the named compounds,
keeps those with binary (or ternary) phase-equilibrium or critical data,
in files of any number of compounds (M6 found its methanol–water inside
other papers' files), and lists each with its DOI, year, compound count,
title and those properties with their data points.

    PYTHONIOENCODING=utf-8 python spike/m12/thermoml_search.py [GROUP ...]

Not part of the simulator: tools/gen_m12_published.py fetches the chosen
files themselves. As spike/thermoml/search.py (M6 step 0).
"""
import json
import sys
import urllib.parse
import urllib.request

API = "https://trc.nist.gov/ThermoML-API/objects"
CONTEXT = json.dumps({"Citation": True, "data_summary": True, "Compound": True})
GROUPS = {
    # criterion 1: LKP's light hydrocarbons
    "lkp": [("methane", "propane"), ("ethane", "propane"), ("methane", "butane"), ("propane", "butane"),
            ("methane", "ethane")],
    # criterion 3: CPA's water, alcohols and hydrocarbons
    "cpa": [("water", "hexane"), ("water", "heptane"), ("water", "methanol"), ("methanol", "hexane"),
            ("methanol", "heptane"), ("methanol", "cyclohexane"), ("water", "methanol", "hexane"),
            ("water", "methanol", "heptane"), ("water", "ethanol", "heptane")],
    # criterion 5: PSRK's gases in solvents
    "psrk": [("carbon dioxide", "methanol"), ("methane", "methanol"), ("carbon dioxide", "water"),
             ("nitrogen", "methanol"), ("carbon dioxide", "acetone"), ("hydrogen sulfide", "methanol")],
    # criteria 7 and 8: critical points and envelopes
    "crit": [("methane", "decane"), ("carbon dioxide", "decane"), ("methane", "ethane"),
             ("carbon dioxide", "propane"), ("methane", "carbon dioxide")],
    # criterion 9: azeotropes
    "azeo": [("acetone", "chloroform"), ("ethanol", "water"), ("methanol", "cyclohexane"),
             ("ethanol", "hexane"), ("acetone", "hexane")],
}


WORDS = ["Mole fraction", "Mass fraction", "equilibrium", "Equilibrium", "Boiling", "Critical", "critical",
         "Henry", "Azeotrop", "Upper consolute", "Lower consolute", "Vapor or sublimation pressure"]


def search(names):
    q = "type:TRCTml4 AND (" + " AND ".join(f"/Compound/_/sCommonName/_:{n!r}".replace("'", '"')
                                             for n in names) + ")"
    out, page = [], 0
    while True:
        url = API + "?" + urllib.parse.urlencode({"query": q, "pageNum": page, "pageSize": 100,
                                                  "requestContext": CONTEXT})
        req = urllib.request.Request(url, headers={"User-Agent": "curl/8.0"})  # the API refuses urllib's own
        with urllib.request.urlopen(req, timeout=120) as r:
            d = json.load(r)
        out += d["results"]
        if len(out) >= d["size"] or not d["results"]:
            return out
        page += 1


def walk(node, path=()):
    """Every property in a data summary, with its data points."""
    for k, v in node.items():
        if isinstance(v, dict):
            if "data_points" in v and not any(isinstance(x, dict) for x in v.values()):
                yield path + (k,), v["data_points"]
            else:
                yield from walk(v, path + (k,))


def main(groups):
    for g in groups:
        for names in GROUPS[g]:
            hits = search(names)
            key = {2: "binary", 3: "ternary"}[len(names)]
            rows = []
            for h in hits:
                c = h["content"]
                part = c.get("data_summary", {}).get(key)
                if not part:
                    continue
                props = [(p, n) for p, n in walk(part) if any(w in " ".join(p) for w in WORDS)]
                if not props:
                    continue
                cit = c["Citation"]
                title = cit.get("sTitle", "")
                title = title[0] if isinstance(title, list) and title else title
                rows.append((cit.get("TRCRefID", {}).get("yrYrPub", "?"), h["id"].split("/", 1)[1], title, props,
                             len(c.get("Compound", []))))
            rows.sort()
            print(f"\n== [{g}] {' + '.join(names)}: {len(hits)} entries, {len(rows)} with {key} data")
            for yr, doi, title, props, nc in rows:
                print(f"  {yr} {doi} ({nc} compounds): {str(title)[:100]}")
                print("       " + "; ".join(f"{p[-1]} ({n})" for p, n in props[:5])[:220])


main(sys.argv[1:] or list(GROUPS))
