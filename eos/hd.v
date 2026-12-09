module eos

import math
import numeric
import thermo

// Hd is a hyper-dual number (Fike and Alonso, AIAA 2011-886),
//
//     a = re + e1·ε₁ + e2·ε₂ + e12·ε₁ε₂,    ε₁² = ε₂² = 0, ε₁ε₂ ≠ 0,
//
// so that f(x + h₁ε₁ + h₂ε₂) = f + h₁f′ε₁ + h₂f′ε₂ + h₁h₂f″ε₁ε₂ exactly: a
// formula evaluated once on hyper-duals gives its value, its first
// derivatives along two directions and its mixed second derivative, each to
// rounding, with no step size. CPA's and PC-SAFT's F are written once, on
// Hd, and every derivative thermo.Model asks for is a sweep of directions
// (residual_of, residual2_of). Like numeric.Jet, the real part is computed
// as f64 arithmetic computes it.
pub struct Hd {
pub:
	re  f64
	e1  f64
	e2  f64
	e12 f64
}

// hd is the constant x.
@[inline]
pub fn hd(x f64) Hd {
	return Hd{
		re: x
	}
}

// hd_nan is NaN in every part: a model's answer where it has none, so that
// no derivative of it looks finite.
pub fn hd_nan() Hd {
	nan := math.nan()
	return Hd{nan, nan, nan, nan}
}

pub fn (a Hd) + (b Hd) Hd {
	return Hd{a.re + b.re, a.e1 + b.e1, a.e2 + b.e2, a.e12 + b.e12}
}

pub fn (a Hd) - (b Hd) Hd {
	return Hd{a.re - b.re, a.e1 - b.e1, a.e2 - b.e2, a.e12 - b.e12}
}

pub fn (a Hd) * (b Hd) Hd {
	return Hd{a.re * b.re, a.e1 * b.re + a.re * b.e1, a.e2 * b.re + a.re * b.e2, a.e12 * b.re +
		a.e1 * b.e2 + a.e2 * b.e1 + a.re * b.e12}
}

pub fn (a Hd) / (b Hd) Hd {
	return a * b.inv()
}

// neg is −a.
@[inline]
pub fn (a Hd) neg() Hd {
	return Hd{-a.re, -a.e1, -a.e2, -a.e12}
}

// scale is c·a.
@[inline]
pub fn (a Hd) scale(c f64) Hd {
	return Hd{c * a.re, c * a.e1, c * a.e2, c * a.e12}
}

// add is a + c.
@[inline]
pub fn (a Hd) add(c f64) Hd {
	return Hd{a.re + c, a.e1, a.e2, a.e12}
}

// chain is f(a) given f, f′ and f″ at a.re.
@[inline]
fn (a Hd) chain(f f64, f1 f64, f2 f64) Hd {
	return Hd{f, f1 * a.e1, f1 * a.e2, f1 * a.e12 + f2 * a.e1 * a.e2}
}

// inv is 1/a.
pub fn (a Hd) inv() Hd {
	r := 1.0 / a.re
	return a.chain(r, -r * r, 2.0 * r * r * r)
}

// exp is eᵃ.
pub fn (a Hd) exp() Hd {
	e := math.exp(a.re)
	return a.chain(e, e, e)
}

// log is ln a.
pub fn (a Hd) log() Hd {
	r := 1.0 / a.re
	return a.chain(math.log(a.re), r, -r * r)
}

// sqrt is √a.
pub fn (a Hd) sqrt() Hd {
	s := math.sqrt(a.re)
	return a.chain(s, 0.5 / s, -0.25 / (s * a.re))
}

// pow is aᶜ for a real c.
pub fn (a Hd) pow(c f64) Hd {
	p := math.pow(a.re, c - 2.0)
	return a.chain(p * a.re * a.re, c * p * a.re, c * (c - 1.0) * p)
}

// jet_hd is a T-dependent parameter at T, from its jet at T's real part:
// p(T) with T's own two directions.
fn jet_hd(j numeric.Jet, t Hd) Hd {
	return t.chain(j.v, j.d, j.dd)
}

// HdFunction is F(T, V, n) on hyper-duals at one state, prepared: what
// depends on the state alone (association's fractions) is solved once,
// and f_hd only differentiates. It returns NaN where the model has no F.
interface HdFunction {
	f_hd(t Hd, v Hd, n []Hd) Hd
}

// seed is the state with the direction of variable p (0 is T, 1 is V,
// 2 + i is nᵢ) on ε₁ and of q on ε₂.
fn seed(t f64, v f64, n []f64, p int, q int) (Hd, Hd, []Hd) {
	mut nh := []Hd{len: n.len}
	for i, x in n {
		nh[i] = Hd{x, if p == 2 + i { 1.0 } else { 0.0 }, if q == 2 + i { 1.0 } else { 0.0 }, 0.0}
	}
	th := Hd{t, if p == 0 { 1.0 } else { 0.0 }, if q == 0 { 1.0 } else { 0.0 }, 0.0}
	vh := Hd{v, if p == 1 { 1.0 } else { 0.0 }, if q == 1 { 1.0 } else { 0.0 }, 0.0}
	return th, vh, nh
}

// volume_derivs_of is F, F_V and F_VV: one evaluation, both directions V.
fn volume_derivs_of(f HdFunction, t f64, v f64, n []f64) thermo.VolumeDerivs {
	th, vh, nh := seed(t, v, n, 1, 1)
	r := f.f_hd(th, vh, nh)
	return thermo.VolumeDerivs{
		f:    r.re
		f_v:  r.e1
		f_vv: r.e12
	}
}

// residual_of is thermo.Residual: F, F_V and F_VV from one evaluation, then
// F_T and each F_nᵢ two at a time, 1 + ⌈(nc + 1)/2⌉ evaluations in all.
fn residual_of(f HdFunction, t f64, v f64, n []f64) thermo.Residual {
	vd := volume_derivs_of(f, t, v, n)
	nc := n.len
	mut first := []f64{len: nc + 2}
	first[1] = vd.f_v
	mut rest := [0]
	for i in 0 .. nc {
		rest << 2 + i
	}
	for k := 0; k < rest.len; k += 2 {
		p := rest[k]
		q := if k + 1 < rest.len { rest[k + 1] } else { 1 }
		th, vh, nh := seed(t, v, n, p, q)
		r := f.f_hd(th, vh, nh)
		first[p] = r.e1
		if q != 1 {
			first[q] = r.e2
		}
	}
	return thermo.Residual{
		f:    vd.f
		f_v:  vd.f_v
		f_vv: vd.f_vv
		f_t:  first[0]
		f_n:  first[2..].clone()
	}
}

// residual2_of is thermo.Residual2: every pair of variables, (nc + 2)(nc +
// 3)/2 evaluations, each giving its mixed second derivative and both first
// derivatives.
fn residual2_of(f HdFunction, t f64, v f64, n []f64) thermo.Residual2 {
	nc := n.len
	k := nc + 2
	mut h := []f64{len: k * k}
	mut g := []f64{len: k}
	mut f0 := 0.0
	for p in 0 .. k {
		for q in p .. k {
			th, vh, nh := seed(t, v, n, p, q)
			r := f.f_hd(th, vh, nh)
			h[p * k + q] = r.e12
			h[q * k + p] = r.e12
			if p == q {
				g[p] = r.e1
				if p == 0 {
					f0 = r.re
				}
			}
		}
	}
	mut f_vn := []f64{len: nc}
	mut f_tn := []f64{len: nc}
	mut f_nn := []f64{len: nc * nc}
	for i in 0 .. nc {
		f_vn[i] = h[1 * k + 2 + i]
		f_tn[i] = h[0 * k + 2 + i]
		for j in 0 .. nc {
			f_nn[i * nc + j] = h[(2 + i) * k + 2 + j]
		}
	}
	return thermo.Residual2{
		Residual: thermo.Residual{
			f:    f0
			f_v:  g[1]
			f_vv: h[1 * k + 1]
			f_t:  g[0]
			f_n:  g[2..].clone()
		}
		f_tt:     h[0]
		f_tv:     h[1]
		f_vn:     f_vn
		f_tn:     f_tn
		f_nn:     f_nn
	}
}

// nan_residual2 is a Residual2 of NaNs: a model's answer where it has no F
// (thermo.Model's methods can't fail; the volume solvers and flashes
// refuse a non-finite F).
fn nan_residual2(nc int) thermo.Residual2 {
	nan := math.nan()
	return thermo.Residual2{
		Residual: thermo.Residual{
			f:    nan
			f_v:  nan
			f_vv: nan
			f_t:  nan
			f_n:  []f64{len: nc, init: nan}
		}
		f_tt:     nan
		f_tv:     nan
		f_vn:     []f64{len: nc, init: nan}
		f_tn:     []f64{len: nc, init: nan}
		f_nn:     []f64{len: nc * nc, init: nan}
	}
}
