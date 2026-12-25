# /// script
# requires-python = ">=3.11"
# dependencies = ["mpmath==1.3.0"]
# ///
"""M7 step 2's reference (criterion 3): the MESH equations of columns on
idealised models, solved at 40 digits.

The models (the same in columns/mesh_test.v's test-only phase models):
- "alpha": constant relative volatility. The vapour is an ideal gas; the
  liquid's ln φ_i = ln α_i + A − B/T + ln(P_ref/P), so K_i = α_i e^(A−B/T)
  P_ref/P. Its residual enthalpy is −RB a mole (−RT²∂ln φ/∂T), the same
  latent heat for every component; each component's ideal-gas Cp is cp,
  0 for constant molar overflow.
- "k": constant K_i (ln φ_i = ln K_i in the liquid), no latent heat, an
  ideal-gas Cp of cp for every component, so H = cp(T − 298.15) a mole in
  either phase.

The equations are D5's, as docs/design.md writes them, in the variables
columns/stage.v lays out: each stage's vapour and liquid flows, its T, and a
total or mixed condenser's liquid-distillate ratio s. Newton's method with
a central-difference Jacobian at 40 digits, from a crude start, damped (a
flow kept above a tenth of itself, T within 10 K a step), polishes each to
|F| < 1e-33 (near total reflux, R = 1e5 stops it at 3e-36).

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> tools/gen_m7_mesh.py

writes testdata/m7_mesh.json.
"""
import json
from pathlib import Path

import mpmath as mp

mp.mp.dps = 40
R = mp.mpf("1.380649e-23") * mp.mpf("6.02214076e23")
T_REF = mp.mpf("298.15")

CASES = [
    # Constant molar overflow: a total condenser and a partial reboiler,
    # one saturated-liquid feed, the reflux ratio and the bottoms given.
    dict(name="cmo_total", model="alpha", alpha=[2.5, 1.0, 0.4], A=10.0, B=3500.0, P_ref=1e5,
         cp=0.0, stages=8, condenser="total", reboiler="partial",
         pressure=dict(top=1e5, drop=0.0, bottom=0.0, condenser=0.0),
         feeds=[dict(stage=4, flows=[30.0, 40.0, 30.0], T=350.0, phase="liquid")],
         draws=[], heaters=[], condenser_specs=[("reflux_ratio", 2.0)],
         reboiler_specs=[("bottoms", 55.0)]),
    # A partial condenser with its own pressure, a drop down the column, a
    # liquid and a vapour feed, a liquid draw at a rate, a heater, the
    # reflux and boilup ratios.
    dict(name="cmo_partial", model="alpha", alpha=[4.0, 2.2, 1.0, 0.5], A=10.0, B=3500.0,
         P_ref=1e5, cp=0.0, stages=10, condenser="partial", reboiler="partial",
         pressure=dict(top=1.0e5, drop=1000.0, bottom=0.0, condenser=0.98e5),
         feeds=[dict(stage=4, flows=[10.0, 30.0, 40.0, 20.0], T=360.0, phase="liquid"),
                dict(stage=7, flows=[5.0, 10.0, 15.0, 10.0], T=380.0, phase="vapour")],
         draws=[dict(stage=3, phase="liquid", rate=5.0, fraction=0.0)],
         heaters=[dict(stage=6, duty=20000.0)],
         condenser_specs=[("reflux_ratio", 3.0)], reboiler_specs=[("boilup_ratio", 2.5)]),
    # Sensible heat with the latent: a total condenser subcooling its reflux
    # 5 K, a vapour draw by fraction, a bottom pressure, the distillate and
    # the reboiler's duty given.
    dict(name="alpha_subcooled", model="alpha", alpha=[3.0, 1.5, 1.0], A=10.0, B=3500.0,
         P_ref=1e5, cp=120.0, stages=9, condenser="total", reboiler="partial",
         pressure=dict(top=1.2e5, drop=0.0, bottom=1.3e5, condenser=1.1e5), subcool_margin=5.0,
         feeds=[dict(stage=5, flows=[25.0, 35.0, 40.0], T=345.0, phase="liquid")],
         draws=[dict(stage=7, phase="vapour", rate=0.0, fraction=0.1)], heaters=[],
         condenser_specs=[("distillate", 40.0)], reboiler_specs=[("duty", 2.4e6)]),
    # A mixed condenser: a vapour and a liquid distillate, two specs.
    dict(name="alpha_mixed", model="alpha", alpha=[6.0, 2.0, 1.0], A=10.0, B=3500.0, P_ref=1e5,
         cp=0.0, stages=7, condenser="partial_mixed", reboiler="partial",
         pressure=dict(top=1e5, drop=500.0, bottom=0.0, condenser=0.0),
         feeds=[dict(stage=4, flows=[20.0, 30.0, 50.0], T=350.0, phase="liquid")],
         draws=[], heaters=[],
         condenser_specs=[("reflux_ratio", 2.0), ("vapour_distillate", 10.0)],
         reboiler_specs=[("bottoms", 60.0)]),
    # An absorber on constant K: a lean solvent on the top stage, a rich gas
    # on the bottom one, no condenser or reboiler.
    dict(name="absorber_k", model="k", K=[40.0, 0.6, 0.002], cp=100.0, stages=6,
         condenser="none", reboiler="none",
         pressure=dict(top=2e6, drop=0.0, bottom=0.0, condenser=0.0),
         feeds=[dict(stage=1, flows=[0.0, 0.0, 30.0], T=300.0, phase="liquid"),
                dict(stage=6, flows=[50.0, 5.0, 0.0], T=320.0, phase="vapour")],
         draws=[], heaters=[], condenser_specs=[], reboiler_specs=[]),
    # A trace solute, a carrier gas a millionth soluble and a solvent a
    # millionth volatile, so that L and V stay all but constant and Kremser's
    # equation holds.
    dict(name="kremser", model="k", K=[1e6, 0.8, 1e-6], cp=100.0, stages=6,
         condenser="none", reboiler="none",
         pressure=dict(top=2e6, drop=0.0, bottom=0.0, condenser=0.0),
         feeds=[dict(stage=1, flows=[0.0, 0.0, 50.0], T=300.0, phase="liquid"),
                dict(stage=6, flows=[40.0, 4e-7, 0.0], T=300.0, phase="vapour")],
         draws=[], heaters=[], condenser_specs=[], reboiler_specs=[]),
    # Near total reflux, a binary approaches Fenske's α^N.
    dict(name="fenske", model="alpha", alpha=[2.0, 1.0], A=10.0, B=3500.0, P_ref=1e5, cp=0.0,
         stages=10, condenser="total", reboiler="partial",
         pressure=dict(top=1e5, drop=0.0, bottom=0.0, condenser=0.0),
         feeds=[dict(stage=5, flows=[50.0, 50.0], T=350.0, phase="liquid")],
         draws=[], heaters=[], condenser_specs=[("reflux_ratio", 1e5)],
         reboiler_specs=[("bottoms", 50.0)]),
]


def m(x):
    return mp.mpf(float(x))


class Model:
    def __init__(self, c):
        self.kind = c["model"]
        self.cp = m(c["cp"])
        if self.kind == "alpha":
            self.alpha = [m(a) for a in c["alpha"]]
            self.A, self.B, self.P_ref = m(c["A"]), m(c["B"]), m(c["P_ref"])
        else:
            self.K = [m(k) for k in c["K"]]

    def ln_k(self, i, t, p):
        if self.kind == "alpha":
            return mp.log(self.alpha[i]) + self.A - self.B / t + mp.log(self.P_ref / p)
        return mp.log(self.K[i])

    def h(self, phase, t, flows):
        """A phase's total enthalpy."""
        n = sum(flows)
        h = n * self.cp * (t - T_REF)
        if phase == "liquid" and self.kind == "alpha":
            h -= n * R * self.B
        return h


class Column:
    def __init__(self, c):
        self.c = c
        self.model = Model(c)
        self.n = c["stages"]
        self.nc = len(c["alpha"] if c["model"] == "alpha" else c["K"])
        fed = [any(f["flows"][i] > 0 for f in c["feeds"]) for i in range(self.nc)]
        self.active = [i for i in range(self.nc) if fed[i]]
        self.k = len(self.active)
        self.cond, self.reb = c["condenser"], c["reboiler"]
        self.has_s = self.cond in ("total", "partial_mixed")
        self.sizes = [2 * self.k + 1 + (1 if (j == 0 and self.has_s) else 0) for j in range(self.n)]
        self.off = [sum(self.sizes[:j]) for j in range(self.n)]
        self.nvar = sum(self.sizes)
        pr = c["pressure"]
        first = 1 if self.cond != "none" else 0
        self.p = []
        for j in range(self.n):
            if j < first:
                self.p.append(m(pr["condenser"]) if pr["condenser"] > 0 else m(pr["top"]))
            elif pr["bottom"] > 0 and self.n - 1 > first:
                self.p.append(m(pr["top"]) + (m(pr["bottom"]) - m(pr["top"])) * (j - first)
                              / (self.n - 1 - first))
            else:
                self.p.append(m(pr["top"]) + m(pr["drop"]) * (j - first))
        self.feed = [[mp.mpf(0)] * self.k for _ in range(self.n)]
        self.feed_h = [mp.mpf(0)] * self.n
        self.fref = mp.mpf(0)
        for f in c["feeds"]:
            j = f["stage"] - 1
            flows = [m(f["flows"][i]) for i in self.active]
            for q in range(self.k):
                self.feed[j][q] += flows[q]
            self.feed_h[j] += self.model.h(f["phase"], m(f["T"]), flows)
            self.fref += sum(flows)
        self.heat = [mp.mpf(0)] * self.n
        for h in c["heaters"]:
            self.heat[h["stage"] - 1] += m(h["duty"])
        self.lrate = [mp.mpf(0)] * self.n
        self.ls = [mp.mpf(0)] * self.n
        self.vrate = [mp.mpf(0)] * self.n
        self.vs = [mp.mpf(0)] * self.n
        for d in c["draws"]:
            j = d["stage"] - 1
            frac = m(d["fraction"])
            if d["phase"] == "liquid":
                self.lrate[j], self.ls[j] = m(d["rate"]), frac / (1 - frac)
            else:
                self.vrate[j], self.vs[j] = m(d["rate"]), frac / (1 - frac)
        self.href = self.fref * 10000
        self.subcool_t = m(c.get("subcool_t", 0.0))
        self.subcool_margin = m(c.get("subcool_margin", 0.0))

    def unpack(self, x, j):
        o, k = self.off[j], self.k
        v = list(x[o:o + k])
        l = list(x[o + k:o + 2 * k])
        return v, l, x[o + 2 * k]

    def t_out(self, x):
        t0 = self.unpack(x, 0)[2]
        if self.cond == "total" and self.subcool_t > 0:
            return self.subcool_t
        if self.cond == "total":
            return t0 - self.subcool_margin
        return t0

    def a_b(self, x, j):
        v, l, _ = self.unpack(x, j)
        lt, vt = sum(l), sum(v)
        if j == 0 and self.has_s:
            a = 1 + x[self.off[0] + 2 * self.k + 1]
        elif self.lrate[j] > 0:
            a = 1 + self.lrate[j] / lt
        else:
            a = 1 + self.ls[j]
        if j == 0 and self.cond == "total":
            b = mp.mpf(0)
        elif self.vrate[j] > 0:
            b = 1 + self.vrate[j] / vt
        else:
            b = 1 + self.vs[j]
        return a, b

    def h_liq_out(self, x, j):
        v, l, t = self.unpack(x, j)
        return self.model.h("liquid", self.t_out(x) if j == 0 else t, l)

    def energy(self, x, j, q):
        v, l, t = self.unpack(x, j)
        a, b = self.a_b(x, j)
        h = a * self.h_liq_out(x, j) + b * self.model.h("vapour", t, v) - self.feed_h[j] \
            - self.heat[j] - q
        if j > 0:
            h -= self.h_liq_out(x, j - 1)
        if j < self.n - 1:
            vn, _, tn = self.unpack(x, j + 1)
            h -= self.model.h("vapour", tn, vn)
        return h / self.href

    def spec(self, x, j, kind, value):
        value = m(value)
        if kind == "duty":
            return self.energy(x, j, value)
        v, l, _ = self.unpack(x, j)
        lt, vt = sum(l), sum(v)
        s = x[self.off[0] + 2 * self.k + 1] if (j == 0 and self.has_s) else mp.mpf(0)
        vd = 1 if (j == 0 and self.cond != "total") else 0
        d = vd * vt + s * lt
        g = {"reflux_ratio": lambda: lt - value * d, "distillate": lambda: d - value,
             "liquid_distillate": lambda: s * lt - value, "vapour_distillate": lambda: vt - value,
             "bottoms": lambda: lt - value, "boilup_ratio": lambda: vt - value * lt}[kind]()
        return g / self.fref

    def residual(self, x):
        f = []
        for j in range(self.n):
            v, l, t = self.unpack(x, j)
            a, b = self.a_b(x, j)
            for q in range(self.k):
                mm = a * l[q] + b * v[q] - self.feed[j][q]
                if j > 0:
                    mm -= self.unpack(x, j - 1)[1][q]
                if j < self.n - 1:
                    mm -= self.unpack(x, j + 1)[0][q]
                f.append(mm / self.fref)
            lt, vt = sum(l), sum(v)
            for q, i in enumerate(self.active):
                # ln y + ln φⱽ (0) − ln x − ln φᴸ (ln K).
                f.append(mp.log(v[q] / vt) - mp.log(l[q] / lt) - self.model.ln_k(i, t, self.p[j]))
            top = j == 0 and self.cond != "none"
            bottom = j == self.n - 1 and self.reb != "none"
            if top:
                specs = self.c["condenser_specs"]
                if self.cond == "total":
                    f.append((vt - lt) / self.fref)
                    f.append(self.spec(x, j, *specs[0]))
                elif self.cond == "partial":
                    f.append(self.spec(x, j, *specs[0]))
                else:
                    f.append(self.spec(x, j, *specs[0]))
                    f.append(self.spec(x, j, *specs[1]))
            elif bottom:
                f.append(self.spec(x, j, *self.c["reboiler_specs"][0]))
            else:
                f.append(self.energy(x, j, 0))
        return f

    def start(self):
        """Every stage the same: the feeds' composition, a vapour of K's
        weight, flows of the feeds' size, a T of 350 K (300 K for an
        absorber); s = 0.5."""
        z = [sum(self.feed[j][q] for j in range(self.n)) / self.fref for q in range(self.k)]
        t0 = mp.mpf(350) if self.model.kind == "alpha" else mp.mpf(310)
        x = []
        for j in range(self.n):
            ks = [mp.exp(self.model.ln_k(i, t0, self.p[j])) for i in self.active]
            y = [ks[q] * z[q] for q in range(self.k)]
            sy = sum(y)
            x += [self.fref * yi / sy for yi in y] + [self.fref * zi for zi in z] + [t0]
            if j == 0 and self.has_s:
                x.append(mp.mpf("0.5"))
        return x

    def is_t(self, q):
        for j in range(self.n):
            if q == self.off[j] + 2 * self.k:
                return True
        return False

    def is_s(self, q):
        return self.has_s and q == self.off[0] + 2 * self.k + 1


def norm2(f):
    return mp.sqrt(sum(v * v for v in f))


def solve(col):
    x = col.start()
    n = col.nvar
    for it in range(200):
        f = col.residual(x)
        nf = max(abs(v) for v in f)
        if nf < mp.mpf(10) ** -33:
            return x, it
        jac = mp.matrix(n, n)
        for q in range(n):
            h = mp.mpf(10) ** -18 * max(abs(x[q]), 1)
            xp, xm = list(x), list(x)
            xp[q] += h
            xm[q] -= h
            fp, fm = col.residual(xp), col.residual(xm)
            for r in range(n):
                jac[r, q] = (fp[r] - fm[r]) / (2 * h)
        dx = mp.lu_solve(jac, mp.matrix([-v for v in f]))
        alpha = mp.mpf(1)
        for q in range(n):
            if col.is_t(q) and abs(dx[q]) > 10:
                alpha = min(alpha, 10 / abs(dx[q]))
        f0 = norm2(f)
        for _ in range(40):
            xn = []
            for q in range(n):
                v = x[q] + alpha * dx[q]
                if not col.is_t(q):
                    v = max(v, x[q] / 10)
                xn.append(v)
            try:
                fn = col.residual(xn)
            except (ValueError, ZeroDivisionError):
                alpha /= 2
                continue
            if norm2(fn) <= (1 - alpha / 10000) * f0:
                break
            alpha /= 2
        x = xn
    raise RuntimeError(f"{col.c['name']}: no convergence, |F| {nf}")


def border(col, x):
    """The answer in columns/stage.v's layout (D6 as amended in M7 step 4):
    the stages' variables, a total or mixed condenser's s taken out of its
    block, and the border, u = [the condenser's duty, the reboiler's, s],
    each duty its stage's energy balance."""
    u = []
    if col.cond != "none":
        u.append(col.energy(x, 0, 0) * col.href)
    if col.reb != "none":
        u.append(col.energy(x, col.n - 1, 0) * col.href)
    xs = list(x)
    if col.has_s:
        si = col.off[0] + 2 * col.k + 1
        u.append(xs[si])
        del xs[si]
    return xs, u


UNITS = {"reflux_ratio": ("reflux_ratio", ""), "boilup_ratio": ("boilup_ratio", ""),
         "distillate": ("distillate.F", " mol/s"), "vapour_distillate": ("vapour.F", " mol/s"),
         "liquid_distillate": ("distillate.F", " mol/s"), "bottoms": ("bottoms.F", " mol/s")}


def equations(col):
    """Each spec as the equation a file writes (D10)."""
    out = []
    for where, specs in (("condenser", col.c["condenser_specs"]), ("reboiler", col.c["reboiler_specs"])):
        for kind, value in specs:
            if kind == "duty":
                out.append(f"{where}.duty = {value!r} W")
            else:
                name, unit = UNITS[kind]
                out.append(f"{name} = {value!r}{unit}")
    return out


def main():
    cases = []
    for c in CASES:
        col = Column(c)
        x, iters = solve(col)
        f = col.residual(x)
        assert max(abs(v) for v in f) < mp.mpf(10) ** -33
        assert all(v > 0 for v in x)
        rec = dict(c)
        rec["condenser_specs"] = [list(s) for s in c["condenser_specs"]]
        rec["reboiler_specs"] = [list(s) for s in c["reboiler_specs"]]
        rec["active"] = col.active
        xs, u = border(col, x)
        rec["x"] = [float(v) for v in xs]
        rec["u"] = [float(v) for v in u]
        rec["specs"] = equations(col)
        rec["newton_iterations"] = iters
        cases.append(rec)
        print(f"{c['name']:16s} {col.nvar:3d} variables, {iters} Newton iterations; "
              f"T {float(x[col.off[0] + 2 * col.k]):.6f} .. {float(x[col.off[-1] + 2 * col.k]):.6f}")
    out = {
        "provenance": "tools/gen_m7_mesh.py: mpmath 1.3.0 at 40 digits; D5's MESH equations on "
        "the idealised models alpha (constant relative volatility, one latent heat RB, an "
        "ideal-gas Cp) and k (constant K, Cp alone), solved by Newton from a crude start to "
        "|F| < 1e-33; x and the border u (the duties, a condenser's s) in "
        "columns/stage.v's layout, rounded to doubles, with each spec as an equation",
        "R": float(R),
        "cases": cases,
    }
    path = Path(__file__).resolve().parent.parent / "testdata" / "m7_mesh.json"
    path.write_bytes((json.dumps(out, indent=1) + "\n").encode())
    print(f"wrote {path}")


if __name__ == "__main__":
    main()
