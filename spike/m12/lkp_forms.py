# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["mpmath==1.3.0", "numpy==2.2.6", "teqp==0.23.1"]
# ///
"""M12 step 0 spike (D5): Lee-Kesler-Plocker's two forms, by mpmath.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> spike/m12/lkp_forms.py [teqp]

Lee and Kesler (AIChE J. 21, 510-527, 1975) give a simple fluid and a
reference fluid (n-octane, omega_r = 0.3978), each a modified BWR equation in
(Tr, Vr), Vr = Pc V / (R Tc). Two ways to make a fluid of acentric factor
omega from them:

  (T, P) form, Lee and Kesler's own (their eq. 2 and Table 1; DWSIM's
  LeeKeslerPlocker.vb): each fluid's own volume root at the same (Tr, Pr),
  then Z, H^r and ln phi interpolated linearly in omega / omega_r.

  Helmholtz form, teqp's and TREND's: alpha^r interpolated at the same
  (Tr, Vr), one volume root of the interpolated pressure.

At omega = 0 and omega_r the two are the same model. In between they aren't.
This measures how far apart they are, pure fluids and Plocker's mixtures, and
checks the Helmholtz form against teqp's LKP.
"""
import math
import sys

import mpmath as mp

mp.mp.dps = 40

# Table 1, as printed (the owner's copy of the paper) and as DWSIM types it.
SIMPLE = dict(b1="0.1181193", b2="0.265728", b3="0.154790", b4="0.030323",
              c1="0.0236744", c2="0.0186984", c3="0.0", c4="0.042724",
              d1="0.155488e-4", d2="0.623689e-4", beta="0.65392", gamma="0.060167")
REFERENCE = dict(b1="0.2026579", b2="0.331511", b3="0.027655", b4="0.203488",
                 c1="0.0313385", c2="0.0503618", c3="0.016901", c4="0.041577",
                 d1="0.48736e-4", d2="0.0740336e-4", beta="1.226", gamma="0.03754")
OMEGA_R = mp.mpf("0.3978")
R = mp.mpf("8.31446261815324")


class Fluid:
    """One of Lee and Kesler's two fluids, in reduced (Tr, Vr)."""

    def __init__(self, k):
        for name, v in k.items():
            setattr(self, name, mp.mpf(v))
        self.f = {name: float(v) for name, v in k.items()}

    def zf(self, tr, vr):
        """Z in float64, for the scan that brackets the roots."""
        k = self.f
        b = k["b1"] - k["b2"] / tr - k["b3"] / tr**2 - k["b4"] / tr**3
        c = k["c1"] - k["c2"] / tr + k["c3"] / tr**3
        d = k["d1"] + k["d2"] / tr
        g = k["gamma"] / vr**2
        return (1 + b / vr + c / vr**2 + d / vr**5
                + k["c4"] / (tr**3 * vr**2) * (k["beta"] + g) * math.exp(-g))

    def bcd(self, tr):
        b = self.b1 - self.b2 / tr - self.b3 / tr**2 - self.b4 / tr**3
        c = self.c1 - self.c2 / tr + self.c3 / tr**3
        d = self.d1 + self.d2 / tr
        return b, c, d

    def z(self, tr, vr):
        b, c, d = self.bcd(tr)
        g = self.gamma / vr**2
        return (1 + b / vr + c / vr**2 + d / vr**5
                + self.c4 / (tr**3 * vr**2) * (self.beta + g) * mp.exp(-g))

    def alphar(self, tr, vr):
        """A^r/RT, the integral of (Z - 1)/Vr' over the ideal gas's 1/Vr'."""
        b, c, d = self.bcd(tr)
        e = self.c4 / (2 * tr**3 * self.gamma) * (
            self.beta + 1 - (self.beta + 1 + self.gamma / vr**2) * mp.exp(-self.gamma / vr**2))
        return b / vr + c / (2 * vr**2) + d / (5 * vr**5) + e

    def hr(self, tr, vr):
        """H^r/(R Tc), Lee and Kesler's eq. for (H - H°)/RTc."""
        z = self.z(tr, vr)
        e = self.c4 / (2 * tr**3 * self.gamma) * (
            self.beta + 1 - (self.beta + 1 + self.gamma / vr**2) * mp.exp(-self.gamma / vr**2))
        return tr * (z - 1 - (self.b2 + 2 * self.b3 / tr + 3 * self.b4 / tr**2) / (tr * vr)
                     - (self.c2 - 3 * self.c3 / tr**2) / (2 * tr * vr**2)
                     + self.d2 / (5 * tr * vr**5) + 3 * e)


S = Fluid(SIMPLE)
REF = Fluid(REFERENCE)


GRID = [10 ** (k / 400) for k in range(-1000, 2001)]  # Vr from 10^-2.5 to 10^5


def roots(zfun, tr, pr, zfloat):
    """Every Vr with Pr = Z Tr / Vr: a float64 scan in ln Vr brackets each,
    mpmath refines it at 40 digits."""
    f = lambda vr: pr * vr / tr - zfun(vr)
    trf, prf = float(tr), float(pr)
    fs = [prf * v / trf - zfloat(v) for v in GRID]
    out = []
    for k in range(len(GRID) - 1):
        if fs[k] == 0 or (fs[k] < 0) != (fs[k + 1] < 0):
            out.append(mp.findroot(f, (mp.mpf(GRID[k]), mp.mpf(GRID[k + 1])), solver="anderson"))
    return out


def pick(rs, label):
    return min(rs) if label == "liquid" else max(rs)


def stable(rs, gres, label):
    """The stable root (least G^r/RT) if it has the label asked: `single`
    for an equation with one root, else `liquid` or `vapour` for the
    smallest or largest of several. None otherwise: a state is compared only
    where every equation's stable phase is the same kind."""
    best = min(rs, key=gres)
    kind = "single" if len(rs) == 1 else "liquid" if best == min(rs) else "vapour" if best == max(rs) else "middle"
    return best if kind == label else None


def tp_form(tr, pr, w, label, by_stability=False):
    """Z, H^r/RTc, ln phi by Lee and Kesler's own form, or None."""
    vals = []
    for fl in (S, REF):
        rs = roots(lambda v: fl.z(tr, v), tr, pr, lambda v: fl.zf(float(tr), v))
        if not rs:
            return None
        if by_stability:
            g = lambda v: fl.z(tr, v) - 1 - mp.log(fl.z(tr, v)) + fl.alphar(tr, v)
            vr = stable(rs, g, label)
            if vr is None:
                return None
        else:
            vr = pick(rs, label)
        z = fl.z(tr, vr)
        vals.append((z, fl.hr(tr, vr), z - 1 - mp.log(z) + fl.alphar(tr, vr)))
    t = w / OMEGA_R
    return tuple(a + t * (b - a) for a, b in zip(*vals))


def h_alphar(tr, vr, w):
    t = w / OMEGA_R
    return (1 - t) * S.alphar(tr, vr) + t * REF.alphar(tr, vr)


def h_z(tr, vr, w):
    t = w / OMEGA_R
    return (1 - t) * S.z(tr, vr) + t * REF.z(tr, vr)


def h_zf(tr, vr, w):
    t = float(w / OMEGA_R)
    return (1 - t) * S.zf(tr, vr) + t * REF.zf(tr, vr)


def h_form(tr, pr, w, label, by_stability=False):
    """The Helmholtz form's Z, H^r/RTc, ln phi, or None."""
    rs = roots(lambda v: h_z(tr, v, w), tr, pr, lambda v: h_zf(float(tr), v, w))
    if not rs:
        return None
    if by_stability:
        vr = stable(rs, lambda v: h_z(tr, v, w) - 1 - mp.log(h_z(tr, v, w)) + h_alphar(tr, v, w), label)
        if vr is None:
            return None
    else:
        vr = pick(rs, label)
    z = h_z(tr, vr, w)
    t = w / OMEGA_R
    hr = (1 - t) * S.hr(tr, vr) + t * REF.hr(tr, vr)  # linear in alpha^r at fixed (Tr, Vr)
    return z, hr, z - 1 - mp.log(z) + h_alphar(tr, vr, w)


def check_fluids():
    # Z - 1 = -Vr d(alpha^r)/dVr, and H^r/RTc = Tr(-Tr d(alpha^r)/dTr + Z - 1).
    worst = 0
    for fl in (S, REF):
        for tr, vr in ((mp.mpf("0.7"), mp.mpf("0.05")), (mp.mpf("1.3"), mp.mpf("2.5"))):
            z = 1 - vr * mp.diff(lambda v: fl.alphar(tr, v), vr)
            hr = tr * (-tr * mp.diff(lambda t: fl.alphar(t, vr), tr) + z - 1)
            worst = max(worst, abs(z - fl.z(tr, vr)), abs(hr - fl.hr(tr, vr)))
    print(f"each fluid's Z and H^r from its alpha^r: worst {mp.nstr(worst, 3)}")
    # Table 5's corners (the paper's Z(0)): 0.0029 at (0.30, 0.010) liquid,
    # 0.2901 at the simple fluid's critical point, (1, 1).
    print("Z0(0.30, 0.010, liquid) =", mp.nstr(tp_form(mp.mpf("0.3"), mp.mpf("0.01"), 0, "liquid")[0], 5),
          "(Table 5: 0.0029)")
    print("Z0(1.00, 1.000) =", mp.nstr(tp_form(mp.mpf(1), mp.mpf(1), 0, "vapour")[0], 5), "(Table 5: 0.2901)")


def pure_scan():
    trs = [mp.mpf(x) for x in ("0.3", "0.4", "0.5", "0.6", "0.7", "0.8", "0.9", "0.95", "1.0", "1.05",
                               "1.1", "1.2", "1.5", "2.0", "3.0", "4.0")]
    prs = [mp.mpf(x) for x in ("0.01", "0.1", "0.5", "1.0", "2.0", "5.0", "10.0")]
    print("\npure fluids: the two forms' differences, at each omega the worst state")
    print(f"{'omega':>6} {'label':>7} {'|dZ|/Z':>10} {'at (Tr, Pr)':>14} {'|dHr|/RTc':>10} {'|d ln phi|':>10} {'states':>5}")
    for w in ("0", "0.1", "0.2", "0.3978", "0.5", "0.6"):
        w = mp.mpf(w)
        for label in ("liquid", "vapour", "single"):
            worst = [0, None, 0, 0, 0]
            for tr in trs:
                for pr in prs:
                    a = tp_form(tr, pr, w, label, True)
                    b = h_form(tr, pr, w, label, True)
                    if a is None or b is None:
                        continue
                    worst[4] += 1
                    dz = abs(a[0] - b[0]) / a[0]
                    if dz > worst[0]:
                        worst[:2] = dz, (float(tr), float(pr))
                    worst[2] = max(worst[2], abs(a[1] - b[1]))
                    worst[3] = max(worst[3], abs(a[2] - b[2]))
            print(f"{float(w):6.4f} {label:>7} {mp.nstr(worst[0], 3):>10} {str(worst[1]):>14} "
                  f"{mp.nstr(worst[2], 3):>10} {mp.nstr(worst[3], 3):>10} {worst[4]:>5}")


# Plocker's mixtures: Vc,i = Zc,i R Tc,i / Pc,i with Zc,i = 0.2905 - 0.085 omega_i,
# Vc,ij = (Vc,i^(1/3) + Vc,j^(1/3))^3 / 8, Tc,ij = k_ij sqrt(Tc,i Tc,j),
# Vc,m = sum x_i x_j Vc,ij, Tc,m = sum x_i x_j Vc,ij^0.25 Tc,ij / Vc,m^0.25,
# omega_m = sum x_i omega_i, Pc,m = (0.2905 - 0.085 omega_m) R Tc,m / Vc,m.
def pseudo(n, tc, pc, w, k):
    tot = sum(n)
    x = [ni / tot for ni in n]
    vc = [(mp.mpf("0.2905") - mp.mpf("0.085") * wi) * R * tci / pci for tci, pci, wi in zip(tc, pc, w)]
    m = len(n)
    vcij = [[(vc[i] ** (mp.mpf(1) / 3) + vc[j] ** (mp.mpf(1) / 3)) ** 3 / 8 for j in range(m)] for i in range(m)]
    vcm = sum(x[i] * x[j] * vcij[i][j] for i in range(m) for j in range(m))
    tcm = sum(x[i] * x[j] * vcij[i][j] ** mp.mpf("0.25") * k[i][j] * mp.sqrt(tc[i] * tc[j])
              for i in range(m) for j in range(m)) / vcm ** mp.mpf("0.25")
    wm = sum(xi * wi for xi, wi in zip(x, w))
    pcm = (mp.mpf("0.2905") - mp.mpf("0.085") * wm) * R * tcm / vcm
    return tcm, pcm, wm


def tp_lnphi(T, P, n, comp, label):
    """ln phi_i by the (T, P) form: d(n g^r)/dn_i at T and P, by mpmath."""
    def ng(i, ni):
        nn = list(n)
        nn[i] = ni
        tcm, pcm, wm = pseudo(nn, *comp)
        return sum(nn) * tp_form(T / tcm, P / pcm, wm, label)[2]
    return [mp.diff(lambda v: ng(i, v), n[i]) for i in range(len(n))]


def h_lnphi(T, P, n, comp, label):
    """ln phi_i by the Helmholtz form: d(n alpha^r)/dn_i at T and V, less ln Z."""
    tcm, pcm, wm = pseudo(n, *comp)
    tr = T / tcm
    rs = roots(lambda v: h_z(tr, v, wm), tr, P / pcm, lambda v: h_zf(float(tr), v, wm))
    vr = pick(rs, label)
    V = vr * R * tcm / pcm * sum(n)  # total volume
    z = h_z(tr, vr, wm)

    def na(i, ni):
        nn = list(n)
        nn[i] = ni
        tcm, pcm, wm = pseudo(nn, *comp)
        return sum(nn) * h_alphar(T / tcm, pcm * V / (sum(nn) * R * tcm), wm)
    return [mp.diff(lambda v: na(i, v), n[i]) - mp.log(z) for i in range(len(n))]


def mixtures():
    # Methane and n-decane, ChemSep's constants, k_ij = 1: the forms differ in
    # their structure, which k_ij doesn't change. (Plocker's own k_ij for the
    # pair is 1.533; Clapeyron's LKP_unlike.csv holds 1 - k_ij, -0.533.)
    comp = ([mp.mpf("190.564"), mp.mpf("617.7")], [mp.mpf("4.599e6"), mp.mpf("2.11e6")],
            [mp.mpf("0.0115478"), mp.mpf("0.492328")], [[1, 1], [1, 1]])
    print("\nmethane + n-decane, ln phi_i by each form, and their difference")
    for T, P, n, label in ((400, 1e5, [1, 1], "vapour"), (400, 5e6, [0.3, 0.7], "liquid"),
                           (300, 2e7, [0.2, 0.8], "liquid"), (450, 1e7, [0.9, 0.1], "vapour")):
        T, P, n = mp.mpf(T), mp.mpf(P), [mp.mpf(v) for v in n]
        a = tp_lnphi(T, P, n, comp, label)
        b = h_lnphi(T, P, n, comp, label)
        print(f"  {float(T):5.0f} K {float(P) / 1e5:5.0f} bar x1={float(n[0] / sum(n)):.2f} {label:>7}: "
              + "  ".join(f"{mp.nstr(ai, 6)} / {mp.nstr(bi, 6)} ({mp.nstr(ai - bi, 2)})" for ai, bi in zip(a, b)))


def against_teqp():
    """The Helmholtz form against teqp's LKP (include/teqp/models/LKP.hpp),
    pure fluids and mixtures, dilute and dense. teqp types the simple fluid's
    d1 as 0.155428e-4, where Lee and Kesler's Table 1 has 0.155488e-4 (so
    does DWSIM): with the paper's d1 the dense states differ by up to 2e-5;
    with teqp's, every state agrees to rounding."""
    import numpy as np
    import teqp
    tc, pc, w = [190.564, 617.7], [4.599e6, 2.11e6], [0.0115478, 0.492328]
    model = teqp.make_model({"kind": "LKP", "model": {
        "Tcrit / K": tc, "pcrit / Pa": pc, "acentric": w, "R / J/mol/K": float(R),
        "kmat": [[1, 1], [1, 1]]}})
    comp = ([mp.mpf(v) for v in tc], [mp.mpf(v) for v in pc], [mp.mpf(v) for v in w], [[1, 1], [1, 1]])
    states = ((300.0, 100.0, [0.5, 0.5]), (250.0, 20.0, [1.0, 0.0]), (150.0, 25000.0, [1.0, 0.0]),
              (450.0, 3000.0, [0.0, 1.0]), (600.0, 4000.0, [0.0, 1.0]), (450.0, 3000.0, [0.3, 0.7]),
              (300.0, 9000.0, [0.5, 0.5]))
    paper = S.d1
    for label, d1 in (("the paper's d1 = 0.155488e-4", paper), ("teqp's d1 = 0.155428e-4", mp.mpf("0.155428e-4"))):
        S.d1 = d1
        worst = 0
        for T, rho, x in states:
            n = [mp.mpf(v) if v > 0 else mp.mpf("1e-40") for v in x]
            tcm, pcm, wm = pseudo(n, *comp)
            mine = h_alphar(mp.mpf(T) / tcm, pcm / (mp.mpf(rho) * R * tcm), wm)
            theirs = model.get_Ar00(T, rho, np.array(x))
            worst = max(worst, abs(float(mine) - theirs) / abs(theirs))
        print(f"the Helmholtz form against teqp at {len(states)} states, {label}: worst relative {worst:.2e}")
    S.d1 = paper


if __name__ == "__main__":
    if sys.argv[1:] == ["teqp"]:
        against_teqp()
        sys.exit()
    check_fluids()
    pure_scan()
    mixtures()
    try:
        against_teqp()
    except Exception as e:  # teqp's key names are read from its docs; say so if wrong
        print("teqp:", type(e).__name__, e)
