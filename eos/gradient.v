module eos

import math
import numeric
import thermo

// Gradient is a model at one state whose first derivatives in T and n can be taken again
// along any one direction of (T, V, n): u is 1/V.
interface Gradient {
	gradient_along(t numeric.Jet, u numeric.Jet, n []numeric.Jet, mut f_n []numeric.Jet) numeric.Jet
}

// sweeps is thermo.Residual2 from the gradient, r being the first derivatives and F_VV
// already: a sweep along V, one along T and one along each nᵢ, nc + 2 in all.
fn sweeps(m Gradient, r thermo.Residual, t f64, v f64, n []f64) thermo.Residual2 {
	nc := n.len
	mut f_vn := []f64{len: nc}
	mut f_tn := []f64{len: nc}
	mut f_nn := []f64{len: nc * nc}
	if math.is_nan(r.f) {
		nan := math.nan()
		return thermo.Residual2{
			Residual: r
			f_tt:     nan
			f_tv:     nan
			f_vn:     []f64{len: nc, init: nan}
			f_tn:     []f64{len: nc, init: nan}
			f_nn:     []f64{len: nc * nc, init: nan}
		}
	}
	u := 1.0 / v
	tc, uc := numeric.constant(t), numeric.constant(u)
	mut nj := []numeric.Jet{len: nc, init: numeric.constant(n[index])}
	mut g := []numeric.Jet{len: nc}
	f_tv := m.gradient_along(tc, numeric.Jet{ v: u, d: -u * u }, nj, mut g).d
	for i in 0 .. nc {
		f_vn[i] = g[i].d
	}
	f_tt := m.gradient_along(numeric.along(t), uc, nj, mut g).d
	for i in 0 .. nc {
		f_tn[i] = g[i].d
	}
	for j in 0 .. nc {
		nj[j] = numeric.along(n[j])
		m.gradient_along(tc, uc, nj, mut g)
		nj[j] = numeric.constant(n[j])
		// Each ∂²F/∂nᵢ∂nⱼ once, so that the matrix is symmetric to the bit.
		for i in 0 .. j + 1 {
			f_nn[i * nc + j] = g[i].d
			f_nn[j * nc + i] = g[i].d
		}
	}
	return thermo.Residual2{
		Residual: r
		f_tt:     f_tt
		f_tv:     f_tv
		f_vn:     f_vn
		f_tn:     f_tn
		f_nn:     f_nn
	}
}
