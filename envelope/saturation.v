module envelope

import math
import numeric
import numeric.continuation
import quantity
import thermo

// Saturated is a pure fluid's liquid and vapour in equilibrium.
pub struct Saturated {
pub:
	t        f64 // K
	p        f64 // Pa
	v_liquid f64 // m³/mol
	v_vapour f64 // m³/mol
}

// SaturationLine is a pure fluid's saturation line, from t0 to the model's
// own critical point, which ends it.
pub struct SaturationLine {
pub:
	points   []Saturated
	critical Critical
}

// The equations, in x = [ln Vᴸ, ln Vⱽ, ln T] for one mole, from F alone:
//
//     e₁ = b(Pᴸ − Pⱽ)/RT = b(1/Vᴸ − F_V(Vᴸ) − 1/Vⱽ + F_V(Vⱽ)),
//     e₂ = ln fᴸ − ln fⱽ = F_n(Vᴸ) − F_n(Vⱽ) + ln(Vⱽ/Vᴸ),
//
// b the model's smallest volume, so that e₁ is of order one; ln f = F_n +
// ln(RT/V) for a pure fluid. Every Vᴸ = Vⱽ is a solution too, at any T,
// which meets the line at the critical point.
fn saturation_equations(m thermo.Model, b f64, x []f64, mut f []f64, mut jac []f64, with_t bool) ! {
	vl, vv, t := math.exp(x[0]), math.exp(x[1]), math.exp(x[2])
	if !(vl > b) || !(vv > b) || !math.is_finite(vv) || !math.is_finite(t) {
		return error('a volume below the smallest')
	}
	rl := m.residual2(t, vl, [1.0])
	rv := m.residual2(t, vv, [1.0])
	f[0] = b * (1.0 / vl - rl.f_v - 1.0 / vv + rv.f_v)
	f[1] = rl.f_n[0] - rv.f_n[0] + x[1] - x[0]
	cols := if with_t { 3 } else { 2 }
	jac[0] = b * vl * (-1.0 / (vl * vl) - rl.f_vv)
	jac[1] = -b * vv * (-1.0 / (vv * vv) - rv.f_vv)
	jac[cols] = vl * rl.f_vn[0] - 1.0
	jac[cols + 1] = -vv * rv.f_vn[0] + 1.0
	if with_t {
		jac[2] = b * t * (-rl.f_tv + rv.f_tv)
		jac[5] = t * (rl.f_tn[0] - rv.f_tn[0])
	}
	for v in f {
		if !math.is_finite(v) {
			return error('not finite')
		}
	}
}

// near_critical is where the saturation line ends, short of its critical
// point: ln(Vⱽ/Vᴸ) a thousandth. The trivial solution Vᴸ = Vⱽ meets the
// line there, and the line's points grow ill-conditioned as it's neared.
const near_critical = 1e-3

// Gap is ln(Vⱽ/Vᴸ) less near_critical, an event: zero where the line ends.
struct Gap {}

fn (g Gap) at(x []f64, _ []f64) f64 {
	return x[1] - x[0] - near_critical
}

// SaturationCurve is the line as a continuation.Curve.
struct SaturationCurve {
	m thermo.Model
	b f64
mut:
	n int
}

fn (mut c SaturationCurve) eval(x []f64, mut f []f64, mut jac []f64) ! {
	saturation_equations(c.m, c.b, x, mut f, mut jac, true)!
}

fn (mut c SaturationCurve) accept(p continuation.Point) ?string {
	c.n++
	// past the critical point, on the line's mirror
	if p.x[1] - p.x[0] < near_critical {
		return 'at the critical point'
	}
	if c.n > 5000 {
		return 'too long'
	}
	return none
}

// saturation_line traces a pure fluid's saturation line from t0 (its
// saturation_pressure's start) up to the model's own critical point
// (critical_points), the line's last point.
pub fn saturation_line(model thermo.Model, t0 f64) !SaturationLine {
	if model.components().len != 1 {
		return refuse('saturation', "a saturation line is a pure fluid's")
	}
	crit := pure_critical(model)!
	if !(t0 > 0.0) || !(t0 < crit.t) {
		return refuse('saturation', 'T = ${quantity.said(t0, .temperature)} is not below the critical point, ${quantity.said(crit.t, .temperature)}')
	}
	s0 := saturation_pressure(model, t0)!
	b := model.min_volume([1.0])
	mut c := SaturationCurve{
		m: model
		b: b
	}
	tr := continuation.trace(mut c, [math.log(s0.v_liquid), math.log(s0.v_vapour), math.log(t0)],
		2, true,
		step:     0.02
		max_step: 0.2
		tol:      1e-12
	) or {
		return refuse('saturation', err.msg())
	}
	if !tr.accepted {
		return refuse('saturation', 'the line stopped short of the critical point: ${tr.ended}')
	}
	// the line's end located between the last two points, where
	// ln(Vⱽ/Vᴸ) is near_critical: the last point stepped to it or past it
	// (n-butane on PR: located to 2.4e-9 of the thousandth, the points'
	// condition there)
	mut traced := tr.points[..tr.points.len - 1].clone()
	last := tr.points.last()
	before := tr.points[tr.points.len - 2]
	end := continuation.locate(mut c, before, last, Gap{}, tol: 1e-12) or {
		return refuse('saturation', 'the end near the critical point: ${err.msg()}')
	}
	traced << end
	mut pts := []Saturated{}
	for p in traced {
		t := math.exp(p.x[2])
		vv := math.exp(p.x[1])
		pts << Saturated{
			t:        t
			p:        thermo.pressure(model, t, vv, [1.0])
			v_liquid: math.exp(p.x[0])
			v_vapour: vv
		}
	}
	pts << Saturated{
		t:        crit.t
		p:        crit.p
		v_liquid: crit.v
		v_vapour: crit.v
	}
	return SaturationLine{
		points:   pts
		critical: crit
	}
}

// pure_critical is a pure model's one stable critical point.
fn pure_critical(model thermo.Model) !Critical {
	cs := critical_points(model, [1.0])!
	for c in cs {
		if c.stable {
			return c
		}
	}
	return refuse('saturation', 'the model has no critical point')
}

// saturation_pressure is a pure fluid's saturated liquid and vapour at T,
// from F by Newton on e₁ and e₂ in (ln Vᴸ, ln Vⱽ) at T held. Its starts:
// below 0.85 Tc, the liquid at P → 0 (the volume root of P = 0, or the
// liquid's at 1 Pa) and the vapour at its fugacity, the ideal gas's
// RT/fᴸ; nearer Tc, the line from 0.85 Tc on, Vⱽ/Vᴸ going as √(Tc − T) to
// the model's critical point, stepping in T where Newton needs it. An
// answer has its two volumes apart and both equations to rounding; one
// below the smallest positive double in P says so.
pub fn saturation_pressure(model thermo.Model, t f64) !Saturated {
	if model.components().len != 1 {
		return refuse('saturation', "a saturation pressure is a pure fluid's")
	}
	if !(t > 0.0) || !math.is_finite(t) {
		return refuse('saturation', 'T = ${quantity.said(t, .temperature)}')
	}
	crit := pure_critical(model)!
	if !(t < crit.t) {
		return refuse('saturation', 'T = ${quantity.said(t, .temperature)} is not below the critical point, ${quantity.said(crit.t, .temperature)}')
	}
	b := model.min_volume([1.0])
	t1 := 0.85 * crit.t
	if t <= t1 {
		return saturated_from_zero(model, b, t)
	}
	// from 0.85 Tc, by the √ law through the last answer and the critical
	// point, halving the step where Newton needs it
	mut last := saturated_from_zero(model, b, t1)!
	mut tt := t
	for _ in 0 .. 200 {
		if r := newton_at(model, b, tt, start_near_critical(last, crit, tt)) {
			if tt == t {
				return r
			}
			last = r
			tt = t
		} else {
			tt = 0.5 * (last.t + tt)
			if !(tt - last.t > 1e-15 * crit.t) {
				break
			}
		}
	}
	return refuse('saturation', 'no convergence approaching ${quantity.said(t, .temperature)} from ${quantity.said(last.t, .temperature)}')
}

// start_near_critical is [ln Vᴸ, ln Vⱽ] at T from the √ law: their mean
// linear in T and their difference as √(Tc − T), through the last answer
// and the critical point.
fn start_near_critical(last Saturated, crit Critical, t f64) []f64 {
	ml := 0.5 * (math.log(last.v_liquid) + math.log(last.v_vapour))
	dl := 0.5 * (math.log(last.v_vapour) - math.log(last.v_liquid))
	mc := math.log(crit.v)
	r := (crit.t - t) / (crit.t - last.t)
	m := mc + (ml - mc) * r
	d := dl * math.sqrt(r)
	return [m - d, m + d]
}

fn saturated_from_zero(model thermo.Model, b f64, t f64) !Saturated {
	// the liquid at (nearly) zero pressure, and its fugacity
	st := thermo.solve_tp(model, t, 1.0, [1.0], .liquid) or {
		return refuse('saturation', 'no liquid at ${quantity.said(t, .temperature)}: ${err.msg()}')
	}
	vl := st.v
	r := model.residual(t, vl, [1.0])
	ln_f := r.f_n[0] + math.log(thermo.r_gas * t / vl)
	ln_vv := math.log(thermo.r_gas * t) - ln_f
	if ln_vv > 700.0 {
		return refuse('saturation', 'Psat at ${quantity.said(t, .temperature)} is about exp(${ln_f:.1f}) Pa, below the smallest double')
	}
	return newton_at(model, b, t, [math.log(vl), ln_vv])
}

// AtT is e₁ and e₂ at T held, a numeric.System in (ln Vᴸ, ln Vⱽ).
struct AtT {
	m thermo.Model
	b f64
	t f64
}

fn (s AtT) eval(x []f64, mut f []f64, mut jac []f64) ! {
	saturation_equations(s.m, s.b, [x[0], x[1], math.log(s.t)], mut f, mut jac, false)!
}

fn newton_at(model thermo.Model, b f64, t f64, x0 []f64) !Saturated {
	sol := numeric.newton(AtT{model, b, t}, x0, ftol: 1e-13, xtol: 1e-15, max_iter: 100) or {
		return refuse('saturation', 'no convergence at ${quantity.said(t, .temperature)}: ${err.msg()}')
	}
	vl, vv := math.exp(sol.x[0]), math.exp(sol.x[1])
	// the two volumes apart: not the trivial solution
	if !(sol.x[1] - sol.x[0] > 1e-7) {
		return refuse('saturation', 'Newton reached one volume twice at ${quantity.said(t, .temperature)}')
	}
	p := thermo.pressure(model, t, vv, [1.0])
	if !(p > 0.0) {
		return refuse('saturation', 'Psat at ${quantity.said(t, .temperature)} is below the smallest double')
	}
	return Saturated{
		t:        t
		p:        p
		v_liquid: vl
		v_vapour: vv
	}
}
