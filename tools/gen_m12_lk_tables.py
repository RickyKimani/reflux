# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pymupdf==1.24.14"]
# ///
"""M12 step 1's printed reference: a sample of Lee and Kesler's Tables 5 to
14, as printed, into testdata/m12_lk_tables.json.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m12_lk_tables.py LK.pdf

LK.pdf is Lee and Kesler, AIChE J. 21, 510-527 (1975), the owner's copy (it
isn't in the repository). Its tables are a scan with an OCR text layer, set
sideways: a table's row (Tr) is a line of words at one x, its column (Pr) a
y. Ten of the forty rows are kept (SAMPLE), every column, nine tables from
the text layer and Table 6 (Z1), whose page has no text, typed from the page
image (TABLE6).

The OCR misreads: '.' as m, a, e or a comma, 0 as O or U, a minus as 9 or m,
a digit dropped. So a cell is read as every string its characters allow
(candidates), and the one nearest the model's value is kept only if it is
within 1.5 units of the last printed digit: a misread lands that close by
chance hardly ever. Every other cell was read from the page image, by eye,
and is in BY_EYE as printed, the near-critical cells of Table 14 printed as
asterisks among them (None: nothing printed). A cell neither close nor in
BY_EYE stops the script, naming it, and nothing is written.

The model here (Lee and Kesler's Table 1, plain floats, derivatives by
differences) only picks among a cell's readings and its phase, the branch
whose value it is (liquid or vapour, "either" where the fluid has one root);
the test compares eos's values with the printed digits.
"""
import itertools
import json
import math
import re
import sys
from functools import lru_cache
from pathlib import Path

import pymupdf

TR = [0.30, 0.35, 0.40, 0.45, 0.50, 0.55, 0.60, 0.65, 0.70, 0.75, 0.80, 0.85, 0.90, 0.93, 0.95, 0.97, 0.98, 0.99,
      1.00, 1.01, 1.02, 1.05, 1.10, 1.15, 1.20, 1.30, 1.40, 1.50, 1.60, 1.70, 1.80, 1.90, 2.00, 2.20, 2.40, 2.60,
      2.80, 3.00, 3.50, 4.00]
PR = [0.010, 0.050, 0.100, 0.200, 0.400, 0.600, 0.800, 1.000, 1.200, 1.500, 2.000, 3.000, 5.000, 7.000, 10.000]
SAMPLE = [0.30, 0.50, 0.70, 0.90, 0.99, 1.01, 1.10, 1.50, 2.00, 4.00]

# table: (page, quantity, fluid, decimals). Quantities, each a function of
# g = G^r/RT at reduced (Tr, Pr): z; h = (H0 - H)/RTc = Tr^2 dg/dTr;
# s = (S0 - S)/R = Tr dg/dTr + g (S0 the ideal gas at T and P, as the
# tables' values show); f = log10(f/P) = g/ln 10; cp = (Cp - Cp0)/R
# = -(2 Tr dg/dTr + Tr^2 d2g/dTr2). "deviation" is (reference - simple)/omega_r.
TABLES = {5: (6, "z", "simple", 4), 6: (7, "z", "deviation", 4), 7: (8, "h", "simple", 3),
          8: (9, "h", "deviation", 3), 9: (10, "s", "simple", 3), 10: (11, "s", "deviation", 3),
          11: (12, "f", "simple", 3), 12: (13, "f", "deviation", 3), 13: (14, "cp", "simple", 3),
          14: (15, "cp", "deviation", 3)}

# Table 6, read from its page's image.
TABLE6 = {
    0.30: "-0.0008 -0.0040 -0.0081 -0.0161 -0.0323 -0.0484 -0.0645 -0.0806 -0.0966 -0.1207 -0.1608 -0.2407 -0.3996 -0.5572 -0.7915",
    0.50: "-0.0009 -0.0045 -0.0090 -0.0181 -0.0360 -0.0539 -0.0716 -0.0893 -0.1069 -0.1330 -0.1762 -0.2611 -0.4253 -0.5831 -0.8099",
    0.70: "-0.0093 -0.0507 -0.1161 -0.0148 -0.0294 -0.0438 -0.0579 -0.0718 -0.0855 -0.1057 -0.1385 -0.2013 -0.3184 -0.4270 -0.5785",
    0.90: "-0.0019 -0.0099 -0.0205 -0.0442 -0.1118 -0.0396 -0.0503 -0.0604 -0.0701 -0.0840 -0.1059 -0.1463 -0.2195 -0.2862 -0.3788",
    0.99: "-0.0008 -0.0039 -0.0079 -0.0161 -0.0335 -0.0531 -0.0796 -0.0680 -0.0646 -0.0715 -0.0861 -0.1162 -0.1728 -0.2254 -0.2989",
    1.01: "-0.0006 -0.0030 -0.0060 -0.0120 -0.0240 -0.0351 -0.0429 -0.0223 -0.0473 -0.0621 -0.0778 -0.1072 -0.1615 -0.2116 -0.2816",
    1.10: "-0.0000 0.0000 0.0001 0.0007 0.0038 0.0106 0.0236 0.0476 0.0897 0.1630 0.0698 -0.0373 -0.1021 -0.1469 -0.2056",
    1.50: "0.0008 0.0039 0.0078 0.0158 0.0323 0.0497 0.0677 0.0864 0.1055 0.1345 0.1806 0.2433 0.2309 0.1717 0.1058",
    2.00: "0.0008 0.0039 0.0078 0.0155 0.0310 0.0464 0.0617 0.0767 0.0916 0.1133 0.1476 0.2069 0.2819 0.3097 0.3096",
    4.00: "0.0005 0.0023 0.0046 0.0091 0.0182 0.0270 0.0357 0.0443 0.0527 0.0651 0.0849 0.1219 0.1857 0.2378 0.2994",
}

# Cells read from the page images: the text layer's misreads, and every cell
# more than 1.5 units from the model (the low-Tr rows of the deviation and
# Cp tables, the near-critical Cp), each as printed. None: printed as
# asterisks.
BY_EYE = {
    (5, 0.70, 5.0): "0.8161", (5, 1.10, 1.5): "0.4580", (5, 1.50, 0.05): "0.9954", (5, 1.50, 0.1): "0.9909",
    (5, 1.50, 1.2): "0.8933",
    (7, 1.01, 0.6): "0.728",
    (8, 0.30, 0.01): "11.098", (8, 0.30, 0.05): "11.096", (8, 0.30, 0.1): "11.095", (8, 0.30, 0.2): "11.091",
    (8, 0.30, 0.4): "11.083", (8, 0.30, 0.6): "11.076", (8, 0.30, 0.8): "11.069", (8, 0.30, 1.0): "11.062",
    (8, 0.30, 1.2): "11.055", (8, 0.30, 1.5): "11.044", (8, 0.30, 2.0): "11.027", (8, 0.30, 3.0): "10.992",
    (8, 0.50, 1.5): "8.899", (8, 0.70, 0.05): "0.185", (8, 0.90, 1.5): "4.268", (8, 1.10, 0.6): "0.381",
    (9, 0.50, 0.6): "6.089", (9, 0.50, 5.0): "4.282", (9, 1.50, 1.0): "0.246", (9, 2.00, 7.0): "0.620",
    (10, 0.30, 0.01): "16.782", (10, 0.30, 0.05): "16.774", (10, 0.30, 0.1): "16.764", (10, 0.30, 0.2): "16.744",
    (10, 0.30, 0.4): "16.705", (10, 0.30, 0.6): "16.665", (10, 0.30, 0.8): "16.626", (10, 0.30, 1.0): "16.586",
    (10, 0.30, 1.2): "16.547", (10, 0.30, 1.5): "16.488", (10, 0.30, 2.0): "16.390", (10, 0.30, 3.0): "16.195",
    (10, 0.30, 10.0): "14.925", (10, 0.50, 0.01): "11.202", (10, 0.50, 0.05): "11.200", (10, 0.50, 1.0): "11.153",
    (10, 0.50, 2.0): "11.107", (10, 0.50, 5.0): "10.985", (10, 0.70, 0.6): "6.941", (10, 0.90, 3.0): "4.267",
    (11, 0.50, 0.1): "-1.336", (11, 0.50, 10.0): "-2.468", (11, 0.70, 1.2): "-1.045", (11, 1.10, 10.0): "-0.482",
    (11, 2.00, 0.6): "-0.007", (11, 4.00, 0.05): "0.000",
    (12, 0.30, 0.4): "-8.790", (12, 0.30, 0.6): "-8.797", (12, 0.30, 0.8): "-8.804", (12, 0.30, 1.0): "-8.811",
    (12, 0.30, 1.2): "-8.818", (12, 0.30, 1.5): "-8.828", (12, 0.30, 2.0): "-8.845", (12, 0.30, 3.0): "-8.880",
    (12, 0.50, 10.0): "-3.208", (12, 0.99, 1.5): "-0.056", (12, 1.50, 1.5): "0.055",
    (13, 0.30, 0.05): "2.807", (13, 0.30, 0.1): "2.809", (13, 0.30, 0.2): "2.814", (13, 0.30, 3.0): "2.989",
    (13, 0.99, 1.0): "21.948", (13, 0.99, 1.2): "10.362", (13, 0.99, 1.5): "6.897", (13, 0.99, 10.0): "2.144",
    (13, 1.01, 1.2): "18.967", (13, 1.01, 2.0): "5.569",
    (14, 0.30, 0.01): "8.462", (14, 0.30, 0.05): "8.445", (14, 0.30, 0.1): "8.424", (14, 0.30, 0.2): "8.381",
    (14, 0.30, 0.4): "8.281", (14, 0.30, 0.6): "8.192", (14, 0.30, 0.8): "8.102", (14, 0.30, 1.0): "8.011",
    (14, 0.30, 1.2): "7.920", (14, 0.30, 1.5): "7.785", (14, 0.30, 2.0): "7.558", (14, 0.30, 3.0): "7.103",
    (14, 0.50, 0.01): "13.111", (14, 0.50, 0.05): "13.106", (14, 0.50, 0.1): "13.099", (14, 0.50, 0.2): "13.084",
    (14, 0.50, 0.4): "13.055", (14, 0.50, 0.6): "13.025", (14, 0.50, 0.8): "12.995", (14, 0.50, 1.0): "12.964",
    (14, 0.50, 1.2): "12.933", (14, 0.50, 1.5): "12.886", (14, 0.50, 2.0): "12.805", (14, 0.50, 3.0): "12.639",
    (14, 0.50, 5.0): "12.288",
    (14, 0.70, 0.4): "11.564", (14, 0.70, 1.2): "11.536", (14, 0.70, 1.5): "11.524", (14, 0.70, 2.0): "11.495",
    (14, 0.70, 3.0): "11.416", (14, 0.70, 5.0): "11.208", (14, 0.70, 7.0): "10.985",
    (14, 0.90, 0.6): "9.793", (14, 0.90, 0.8): "10.180", (14, 0.90, 1.0): "10.349", (14, 0.90, 1.2): "10.409",
    (14, 0.90, 2.0): "10.279", (14, 0.90, 10.0): "8.592",
    (14, 0.99, 0.8): None, (14, 0.99, 1.0): None, (14, 0.99, 1.2): None, (14, 0.99, 1.5): None,
    (14, 0.99, 2.0): "12.388", (14, 1.01, 1.0): None, (14, 1.01, 1.2): None, (14, 1.01, 1.5): None,
    (14, 1.01, 2.0): None, (14, 1.01, 7.0): "8.236", (14, 1.10, 2.0): None, (14, 1.10, 3.0): None,
    (14, 1.10, 7.0): "7.759",
}

SIMPLE = dict(b1=0.1181193, b2=0.265728, b3=0.154790, b4=0.030323, c1=0.0236744, c2=0.0186984, c3=0.0,
              c4=0.042724, d1=0.155488e-4, d2=0.623689e-4, beta=0.65392, gamma=0.060167)
REFERENCE = dict(b1=0.2026579, b2=0.331511, b3=0.027655, b4=0.203488, c1=0.0313385, c2=0.0503618, c3=0.016901,
                 c4=0.041577, d1=0.48736e-4, d2=0.0740336e-4, beta=1.226, gamma=0.03754)
FLUIDS = {"simple": SIMPLE, "reference": REFERENCE}
OMEGA_R = 0.3978


def coefficients(k, tr):
    b = k["b1"] - k["b2"] / tr - k["b3"] / tr**2 - k["b4"] / tr**3
    c = k["c1"] - k["c2"] / tr + k["c3"] / tr**3
    d = k["d1"] + k["d2"] / tr
    return b, c, d


def alphar(k, tr, vr):
    b, c, d = coefficients(k, tr)
    u = k["gamma"] / vr**2
    e = k["c4"] / (2 * tr**3 * k["gamma"]) * (k["beta"] + 1 - (k["beta"] + 1 + u) * math.exp(-u))
    return b / vr + c / (2 * vr**2) + d / (5 * vr**5) + e


def z(k, tr, vr):
    b, c, d = coefficients(k, tr)
    u = k["gamma"] / vr**2
    return 1 + b / vr + c / vr**2 + d / vr**5 + k["c4"] / (tr**3 * vr**2) * (k["beta"] + u) * math.exp(-u)


def bisect(k, tr, pr, a, b):
    fa = tr * z(k, tr, a) / a - pr
    for _ in range(200):
        m = 0.5 * (a + b)
        fm = tr * z(k, tr, m) / m - pr
        if (fm < 0) == (fa < 0):
            a, fa = m, fm
        else:
            b = m
    return 0.5 * (a + b)


@lru_cache(maxsize=None)
def roots(name, tr, pr):
    """The liquid and vapour branches' roots: each the first crossing from
    its end of Vr with Pr monotonic on the way (None where the walk meets a
    turn first)."""
    k = FLUIDS[name]
    grid = [10 ** (i / 150) for i in range(-300, 901)]
    f = [tr * z(k, tr, v) / v - pr for v in grid]
    liquid = vapour = None
    for i in range(len(grid) - 1):
        if (f[i] < 0) != (f[i + 1] < 0):
            liquid = bisect(k, tr, pr, grid[i], grid[i + 1])
            break
        if f[i + 1] > f[i]:
            break
    for i in range(len(grid) - 1, 0, -1):
        if (f[i] < 0) != (f[i - 1] < 0):
            vapour = bisect(k, tr, pr, grid[i - 1], grid[i])
            break
        if f[i - 1] < f[i]:
            break
    return liquid, vapour


def g_at(name, tr, pr, phase):
    liquid, vapour = roots(name, tr, pr)
    v = (liquid if liquid is not None else vapour) if phase == "liquid" else (vapour if vapour is not None else liquid)
    zz = pr * v / tr
    return alphar(FLUIDS[name], tr, v) + zz - 1 - math.log(zz), zz


def quantity(name, qty, tr, pr, phase):
    h = 1e-4
    g0, zz = g_at(name, tr, pr, phase)
    gp = g_at(name, tr + h, pr, phase)[0]
    gm = g_at(name, tr - h, pr, phase)[0]
    gt = (gp - gm) / (2 * h)
    gtt = (gp - 2 * g0 + gm) / (h * h)
    return dict(z=zz, h=tr * tr * gt, s=tr * gt + g0, f=g0 / math.log(10), cp=-(2 * tr * gt + tr * tr * gtt))[qty]


def model(qty, fluid, tr, pr):
    out = {}
    for phase in ("liquid", "vapour"):
        a = quantity("simple", qty, tr, pr, phase)
        out[phase] = a if fluid == "simple" else (quantity("reference", qty, tr, pr, phase) - a) / OMEGA_R
    return out


MAP = {"O": "0", "o": "0", "U": "0", "u": "0", "D": "0", "Q": "0", "l": "1", "I": "1", "i": "1", "|": "1",
       "S": "5", "s": "5", "Y": "9", "y": "9", "B": "8", "&": "8", "Z": "2", "z": "2", "G": "6", "g": "9",
       "T": "7", "%": "4", "?": "7", "q": "9", "b": "6"}
SEP = set("mae*.,~cr'`^:;-_ ")
AMBIGUOUS = {"A": "48", "a": "8"}  # or a separator


def candidates(text, decimals):
    """Every number the OCR's text can be: each character a digit, a
    separator or either; one or two digits before the point; a digit
    dropped where one too many was read; a leading 0 read for a minus."""
    stripped = text.strip()
    negative = stripped.startswith("-")
    t = stripped.lstrip("-").strip()
    options = []
    for ch in t:
        if ch.isdigit():
            options.append([ch])
        elif ch in MAP:
            options.append([MAP[ch]])
        elif ch in AMBIGUOUS:
            options.append(list(AMBIGUOUS[ch]) + ["."])
        elif ch in SEP:
            options.append(["."])
        else:
            options.append([""])
    out = set()
    for combo in itertools.product(*options):
        digits = "".join(combo).replace(".", "")
        for k in (1, 2):
            forms = [digits]
            if len(digits) == k + decimals + 1:
                forms.append(digits[:k] + digits[k + 1:])
            for d in forms:
                if len(d) == k + decimals and d.isdigit():
                    out.add(("-" if negative else "") + d[:k] + "." + d[k:])
                    if not negative and k == 2 and d[0] == "0":
                        out.add("-" + d[1:2] + "." + d[2:])
    return sorted(out)


# The rows' x on Table 5's page, whose words cluster cleanly into its forty
# rows; every other page's are these moved by one shift, the one that fits
# most of its words.
ROWS_X = [100.3, 109.4, 118.6, 127.7, 136.9, 155.6, 164.8, 173.9, 183.0, 192.2, 211.1, 220.3, 229.4, 238.6, 247.8,
          266.8, 276.0, 285.2, 294.5, 303.7, 322.6, 331.8, 341.1, 350.3, 359.5, 378.4, 387.6, 396.8, 406.0, 415.4,
          434.2, 443.4, 452.6, 461.9, 471.1, 489.9, 499.1, 508.4, 517.6, 526.8]


def page_grid(doc, pno):
    """The page's cells as the OCR's text, [row][column], None where empty."""
    words = doc[pno - 1].get_text("words")
    near = [w for w in words if 95 < w[0] < 545 and 20 < w[1] and w[3] < 745]
    shift = max((sum(1 for w in near if min(abs(w[0] - a - s) for a in ROWS_X) < 2.5), s)
                for s in [i / 4 for i in range(-40, 41)])[1]
    anchors = []
    for a in ROWS_X:
        xs = sorted(w[0] for w in near if abs(w[0] - a - shift) < 3.0)
        anchors.append(xs[len(xs) // 2] if xs else a + shift)
    data = [w for w in words if 95 < w[0] < 545 and w[1] < 700 and w[3] > 20]
    rows = [[] for _ in anchors]
    for w in data:
        i = min(range(40), key=lambda i: abs(anchors[i] - w[0]))
        if abs(anchors[i] - w[0]) < 5.0:
            rows[i].append(w)
    cells = []
    for r in rows:
        r.sort(key=lambda w: -w[3])  # down the page is along the row
        merged = []
        for w in r:
            if merged and merged[-1][1] - w[3] < 9.0:  # a number split into words
                m = merged[-1]
                merged[-1] = (m[0] + w[4], min(m[1], w[1]), m[2])
            else:
                merged.append((w[4], w[1], w[3]))
        cells.append([(t, 0.5 * (y0 + y1)) for t, y0, y1 in merged])
    full = [c for c in cells if len(c) == 15]
    centres = [sorted(c[j][1] for c in full)[len(full) // 2] for j in range(15)]
    grid = [[None] * 15 for _ in range(40)]
    for i, c in enumerate(cells):
        for t, y in c:
            j = min(range(15), key=lambda j: abs(centres[j] - y))
            if abs(centres[j] - y) < 15:
                grid[i][j] = t if grid[i][j] is None else grid[i][j] + t
    return grid


def main():
    doc = pymupdf.open(sys.argv[1])
    tables = []
    unread = []
    for number, (pno, qty, fluid, decimals) in TABLES.items():
        unit = 10.0 ** -decimals
        grid = page_grid(doc, pno) if number != 6 else None
        cells = []
        for tr in SAMPLE:
            i = TR.index(tr)
            for j, pr in enumerate(PR):
                m = model(qty, fluid, tr, pr)
                key = (number, tr, pr)
                if number == 6:
                    printed = TABLE6[tr].split()[j]
                elif key in BY_EYE:
                    printed = BY_EYE[key]
                    if printed is None:
                        continue
                else:
                    text = grid[i][j] or ""
                    best = min(candidates(text, decimals), default=None,
                               key=lambda c: min(abs(float(c) - v) for v in m.values()))
                    if best is None or min(abs(float(best) - v) for v in m.values()) > 1.5 * unit:
                        unread.append((number, tr, pr, text, {k: round(v, decimals + 2) for k, v in m.items()}))
                        continue
                    printed = best
                if not re.fullmatch(r"-?\d{1,2}\.\d{%d}" % decimals, printed):
                    sys.exit(f"Table {number} at ({tr}, {pr}): {printed!r} isn't a number of {decimals} decimals")
                value = float(printed)
                if abs(m["liquid"] - m["vapour"]) <= 1e-9 * max(1.0, abs(m["liquid"])):
                    phase = "either"
                else:
                    phase = min(m, key=lambda p: abs(m[p] - value))
                cells.append(dict(tr=tr, pr=pr, printed=printed, phase=phase))
        tables.append(dict(table=number, quantity=qty, fluid=fluid, decimals=decimals, cells=cells))
        worst = max(min(abs(float(c["printed"]) - v) for v in model(qty, fluid, c["tr"], c["pr"]).values())
                    for c in cells) / unit
        print(f"Table {number}: {len(cells)} cells, model within {worst:.2f} units", file=sys.stderr)
    if unread:
        for u in unread:
            print("read by eye:", u, file=sys.stderr)
        sys.exit(f"{len(unread)} cells to read by eye; nothing written")
    out = Path(__file__).resolve().parent.parent / "testdata" / "m12_lk_tables.json"
    data = dict(
        source=("tools/gen_m12_lk_tables.py: Lee and Kesler, AIChE J. 21, 510-527 (1975), Tables 5-14 as printed, "
                "rows " + ", ".join(f"{t:.2f}" for t in SAMPLE) + " of Tr, every Pr; the OCR text layer, or by eye"),
        pr=PR,
        omega_r=OMEGA_R,
        tables=tables,
    )
    out.write_bytes((json.dumps(data, indent=1, ensure_ascii=False) + "\n").encode("utf-8"))
    print(f"wrote {out}", file=sys.stderr)


if __name__ == "__main__":
    main()
