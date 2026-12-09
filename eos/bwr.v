module eos

import math
import thermo

// Bwr is one of Lee and Kesler's two fluids (AIChE J. 21, 510–527, 1975,
// their eq. 3 and Table 1): a modified Benedict–Webb–Rubin equation in the
// reduced temperature Tr = T/Tc and the reduced ideal volume
// Vr = Pc·v/(R·Tc),
//
//     Z = 1 + B/Vr + C/Vr² + D/Vr⁵ + c₄/(Tr³Vr²)·(β + γ/Vr²)·exp(−γ/Vr²)
//
// with B = b₁ − b₂/Tr − b₃/Tr² − b₄/Tr³, C = c₁ − c₂/Tr + c₃/Tr³ and
// D = d₁ + d₂/Tr. Its residual Helmholtz energy, the integral of
// (Z − 1)/Vr over the ideal gas's 1/Vr, is
//
//     αʳ = B/Vr + C/(2Vr²) + D/(5Vr⁵) + E,
//     E  = c₄/(2γTr³)·[β + 1 − (β + 1 + γ/Vr²)·exp(−γ/Vr²)],
//
// whose derivatives are the paper's departure functions (its eqs. 9 to 16).
pub struct Bwr {
pub:
	name  string
	omega f64 // the fluid's acentric factor: 0, or ω_r = 0.3978
	b1    f64
	b2    f64
	b3    f64
	b4    f64
	c1    f64
	c2    f64
	c3    f64
	c4    f64
	d1    f64
	d2    f64
	beta  f64
	gamma f64
}

// simple_fluid is Lee and Kesler's simple fluid (ω = 0), Table 1. Its d₁ is
// the paper's 0.155488e-4; Plöcker et al.'s Table A-I misprints it as
// 0.155428e-4, which teqp took (M12 step 0).
pub const simple_fluid = Bwr{
	name:  'simple fluid'
	omega: 0.0
	b1:    0.1181193
	b2:    0.265728
	b3:    0.154790
	b4:    0.030323
	c1:    0.0236744
	c2:    0.0186984
	c3:    0.0
	c4:    0.042724
	d1:    0.155488e-4
	d2:    0.623689e-4
	beta:  0.65392
	gamma: 0.060167
}

// reference_fluid is Lee and Kesler's reference fluid, n-octane's
// constants (ω_r = 0.3978), Table 1.
pub const reference_fluid = Bwr{
	name:  'reference fluid'
	omega: omega_r
	b1:    0.2026579
	b2:    0.331511
	b3:    0.027655
	b4:    0.203488
	c1:    0.0313385
	c2:    0.0503618
	c3:    0.016901
	c4:    0.041577
	d1:    0.48736e-4
	d2:    0.0740336e-4
	beta:  1.226
	gamma: 0.03754
}

// omega_r is the reference fluid's acentric factor.
pub const omega_r = 0.3978

// Alpha is a fluid's αʳ with its derivatives in Tr (t) and Vr (v).
pub struct Alpha {
pub:
	a    f64
	a_t  f64
	a_v  f64
	a_tt f64
	a_tv f64
	a_vv f64
}

// alpha is αʳ(Tr, Vr) with its first and second derivatives, each written
// out from the formula above.
pub fn (k Bwr) alpha(tr f64, vr f64) Alpha {
	t2 := tr * tr
	t3 := t2 * tr
	b := k.b1 - k.b2 / tr - k.b3 / t2 - k.b4 / t3
	bt := k.b2 / t2 + 2.0 * k.b3 / t3 + 3.0 * k.b4 / (t3 * tr)
	btt := -2.0 * k.b2 / t3 - 6.0 * k.b3 / (t3 * tr) - 12.0 * k.b4 / (t3 * t2)
	c := k.c1 - k.c2 / tr + k.c3 / t3
	ct := k.c2 / t2 - 3.0 * k.c3 / (t3 * tr)
	ctt := -2.0 * k.c2 / t3 + 12.0 * k.c3 / (t3 * t2)
	d := k.d1 + k.d2 / tr
	dt := -k.d2 / t2
	dtt := 2.0 * k.d2 / t3
	// E = K(Tr)·Φ(Vr): K = c₄/(2γTr³), Φ = β + 1 − (β + 1 + u)e⁻ᵘ, u = γ/Vr².
	kk := k.c4 / (2.0 * k.gamma * t3)
	kt := -3.0 * kk / tr
	ktt := 12.0 * kk / t2
	v2 := vr * vr
	v3 := v2 * vr
	v5 := v3 * v2
	u := k.gamma / v2
	eu := math.exp(-u)
	phi := k.beta + 1.0 - (k.beta + 1.0 + u) * eu
	// dΦ/du = (β + u)e⁻ᵘ and du/dVr = −2u/Vr, so Φ_v = −2h/Vr with
	// h = u(β + u)e⁻ᵘ, and Φ_vv = (4u·h′ + 2h)/Vr², h′ = (β + 2u − βu − u²)e⁻ᵘ.
	h := u * (k.beta + u) * eu
	hu := (k.beta + 2.0 * u - k.beta * u - u * u) * eu
	phi_v := -2.0 * h / vr
	phi_vv := (4.0 * u * hu + 2.0 * h) / v2
	return Alpha{
		a:    b / vr + c / (2.0 * v2) + d / (5.0 * v5) + kk * phi
		a_t:  bt / vr + ct / (2.0 * v2) + dt / (5.0 * v5) + kt * phi
		a_v:  -b / v2 - c / v3 - d / (v5 * vr) + kk * phi_v
		a_tt: btt / vr + ctt / (2.0 * v2) + dtt / (5.0 * v5) + ktt * phi
		a_tv: -bt / v2 - ct / v3 - dt / (v5 * vr) + kt * phi_v
		a_vv: 2.0 * b / v3 + 3.0 * c / (v2 * v2) + 6.0 * d / (v5 * v2) + kk * phi_vv
	}
}

// FluidPoint is one fluid at a reduced (Tr, Pr), on one of its volume
// roots: its Vr and Z, and g = Gʳ/RT (its ln φ) with g's derivatives in Tr
// (t) and Pr (p) at fixed Pr and Tr. These are all D5's interpolation
// needs: Hʳ/RTc = −Tr²·g_t, Sʳ/R = −Tr·g_t − g, Z − 1 = Pr·g_p.
pub struct FluidPoint {
pub:
	vr   f64
	zm1  f64 // Z − 1, as −Vr·∂αʳ/∂Vr: no cancellation in a dilute gas
	g    f64
	g_t  f64
	g_p  f64
	g_tt f64
	g_tp f64
	g_pp f64
}

// z is the fluid's compressibility factor.
pub fn (f FluidPoint) z() f64 {
	return 1.0 + f.zm1
}

// point is the fluid at reduced volume vr and its root's (Tr, Pr).
//
// With Pr(Tr, Vr) = Tr/Vr − Tr·α_v, Vr's derivatives at fixed Pr and Tr
// are Vr_p = 1/(∂Pr/∂Vr) and Vr_t = −(∂Pr/∂Tr)/(∂Pr/∂Vr). Then
//
//     g    = αʳ + Z − 1 − ln Z,          g_p  = (Z − 1)/Pr,
//     g_t  = α_t − (Z − 1)/Tr,           g_pp = Z_p/Pr − (Z − 1)/Pr²,
//     g_tp = Z_t/Pr,                     g_tt = α_tt + α_tv·Vr_t − Z_t/Tr + (Z − 1)/Tr²,
//
// with Z = Pr·Vr/Tr's own derivatives Z_p = (Vr + Pr·Vr_p)/Tr and
// Z_t = (Pr·Vr_t − Z)/Tr.
pub fn (k Bwr) point(tr f64, pr f64, vr f64) FluidPoint {
	al := k.alpha(tr, vr)
	zm1 := -vr * al.a_v
	z := 1.0 + zm1
	prv := -tr / (vr * vr) - tr * al.a_vv
	prt := 1.0 / vr - al.a_v - tr * al.a_tv
	vr_p := 1.0 / prv
	vr_t := -prt / prv
	z_p := (vr + pr * vr_p) / tr
	z_t := (pr * vr_t - z) / tr
	return FluidPoint{
		vr:   vr
		zm1:  zm1
		g:    al.a + zm1 - math.log1p(zm1)
		g_t:  al.a_t - zm1 / tr
		g_p:  zm1 / pr
		g_tt: al.a_tt + al.a_tv * vr_t - z_t / tr + zm1 / (tr * tr)
		g_tp: z_t / pr
		g_pp: z_p / pr - zm1 / (pr * pr)
	}
}

// at is the fluid at reduced (Tr, Pr) on the root asked for: its liquid
// branch's for .liquid, its vapour branch's for .vapor, and the one of
// lower g for .stable; where it has only one of them, that one, as
// thermo.solve_tp does.
pub fn (k Bwr) at(tr f64, pr f64, root thermo.Root) !FluidPoint {
	if !(tr > 0.0) || !(pr > 0.0) || !math.is_finite(tr) || !math.is_finite(pr) {
		return refuse('Lee–Kesler', 'the ${k.name} needs a positive, finite Tr and Pr, not ${tr} and ${pr}')
	}
	vl := k.liquid_vr(tr, pr)
	vv := k.vapour_vr(tr, pr)
	vr := match root {
		.liquid {
			vl or { vv or { return k.no_root(tr, pr) } }
		}
		.vapor {
			vv or { vl or { return k.no_root(tr, pr) } }
		}
		.stable {
			a := vl or { vv or { return k.no_root(tr, pr) } }
			b := vv or { a }
			if a == b || k.point(tr, pr, a).g < k.point(tr, pr, b).g { a } else { b }
		}
	}
	return k.point(tr, pr, vr)
}

fn (k Bwr) no_root(tr f64, pr f64) IError {
	return refuse('Lee–Kesler', 'the ${k.name} has no volume root on either branch at Tr = ${tr}, Pr = ${pr}')
}

// vr_min is the smallest Vr the liquid walk looks at. Pr → ∞ as Vr → 0, as
// D/Vr⁶, so it's only where the walk starts: at 0.0105 Pr is above 1e7 at
// every Tr of the tables, and every liquid root of Lee and Kesler's tables
// is above 0.05.
const vr_min = 0.01

const bwr_max_iter = 200
const bwr_rtol = 1e-12

// PrSlope is Pr(Vr) with its slope and how closely it can be computed,
// a few roundings of its two terms, Tr/Vr and Tr·α_v (thermo's PDpdv.noise).
struct PrSlope {
	pr    f64
	slope f64
	noise f64
}

fn (k Bwr) pr_slope(tr f64, vr f64) PrSlope {
	al := k.alpha(tr, vr)
	return PrSlope{
		pr:    tr / vr - tr * al.a_v
		slope: -tr / (vr * vr) - tr * al.a_vv
		noise: 16.0 * 2.220446049250313e-16 * tr * (1.0 / vr + math.abs(al.a_v))
	}
}

// liquid_vr is the liquid branch's root: the first reached from vr_min,
// where Pr is huge, by Newton steps rightwards. On the liquid's convex,
// falling Pr(Vr) a step can't pass the root, but where the branch has no
// root (just below Tc at low Pr, its spinodal's Pr positive) an unbounded
// step can leap the spinodal and land on the vapour's root: so each step
// is at most half the way from vr_min, and the walk stops at the spinodal
// with none. None too where Pr at its start is already below the Pr asked
// for (a root below vr_min).
fn (k Bwr) liquid_vr(tr f64, pr f64) ?f64 {
	mut v := 1.05 * vr_min
	if k.pr_slope(tr, v).pr <= pr {
		return none
	}
	for _ in 0 .. bwr_max_iter {
		s := k.pr_slope(tr, v)
		if s.slope >= 0.0 {
			return none // past the liquid spinodal
		}
		mut dv := -(s.pr - pr) / s.slope
		if math.abs(s.pr - pr) <= s.noise && math.abs(dv) > bwr_rtol * v {
			return v
		}
		dv = math.clamp(dv, -0.5 * (v - vr_min), 0.5 * (v - vr_min))
		v += dv
		if math.abs(dv) <= bwr_rtol * v {
			return v
		}
	}
	return none
}

// vapour_vr is the vapour branch's root, by Newton in ρ = 1/Vr from the
// dilute side, each step at most half of ρ, and none where the walk meets
// the vapour spinodal (dPr/dρ ≤ 0) first.
//
// thermo's vapour walk starts at the ideal gas's ρ = Pr/Tr. That's no good
// here: at Tr = 0.3 the equation has a second loop between its vapour and
// its liquid, and above the vapour spinodal's pressure the ideal gas's ρ
// lies past it, on a spurious branch with a root of its own (step 1's
// scan). So the walk starts no denser than 0.1/|B|, where the second virial
// term is a tenth of the ideal gas's: the vapour spinodal lies near
// ρ = 1/(2|B|), five times denser.
fn (k Bwr) vapour_vr(tr f64, pr f64) ?f64 {
	b := k.b1 - k.b2 / tr - k.b3 / (tr * tr) - k.b4 / (tr * tr * tr)
	mut rho := pr / tr
	if b < 0.0 {
		rho = math.min(rho, -0.1 / b)
	}
	for _ in 0 .. bwr_max_iter {
		v := 1.0 / rho
		s := k.pr_slope(tr, v)
		slope := -s.slope * v * v // dPr/dρ
		if slope <= 0.0 {
			return none // past the vapour spinodal
		}
		mut drho := -(s.pr - pr) / slope
		if math.abs(s.pr - pr) <= s.noise && math.abs(drho) > bwr_rtol * rho {
			return v
		}
		drho = math.clamp(drho, -0.5 * rho, 0.5 * rho)
		rho += drho
		if math.abs(drho) <= bwr_rtol * rho {
			return 1.0 / rho
		}
	}
	return none
}
