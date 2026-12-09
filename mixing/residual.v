module mixing

import math
import numeric
import thermo

// F = −n·g(V, B) − Q·f(V, B) and its derivatives, from B(T, n) and Q(T, n)
// with theirs (Mix). g = ln(1 − B/V) and f are the cubic's; that B moves
// with T and n (Wong–Sandler's with T too) is what each row's B terms are:
//
//     F_V  = −n g_V − Q f_V
//     F_T  = −n g_B B_T − Q_T f − Q f_B B_T
//     F_i  = −g − n g_B B_i − Q_i f − Q f_B B_i
//     F_Vi = −g_V − n g_BV B_i − Q_i f_V − Q f_BV B_i
//     F_TV = −n g_BV B_T − Q_T f_V − Q f_BV B_T
//     F_TT = −n(g_BB B_T² + g_B B_TT) − Q_TT f − 2Q_T f_B B_T − Q(f_BB B_T² + f_B B_TT)
//     F_Ti = −g_B B_T − n(g_BB B_i B_T + g_B B_Ti) − Q_Ti f − Q_i f_B B_T − Q_T f_B B_i
//            − Q(f_BB B_i B_T + f_B B_Ti)
//     F_ij = −g_B(B_i + B_j) − n(g_BB B_i B_j + g_B B_ij) − Q_ij f − Q_i f_B B_j − Q_j f_B B_i
//            − Q(f_BB B_i B_j + f_B B_ij)

// VbTerms is g and f with their derivatives at one (V, B): the cubic's own
// (thermo/cubic.v), which thermo keeps private (D2: no existing file
// changes before bundle E).
struct VbTerms {
	g    f64
	g_v  f64
	g_vv f64
	g_b  f64
	g_bv f64
	g_bb f64
	f    f64
	f_v  f64
	f_vv f64
	f_b  f64
	f_bv f64
	f_bb f64
}

fn (m &GeCubic) vb_terms(v f64, bb f64) VbTerms {
	d1 := v + m.delta1 * bb
	d2 := v + m.delta2 * bb
	// For van der Waals δ₁ = δ₂ and f takes its limit, 1/(V + δB).
	f := if m.delta1 == m.delta2 {
		1.0 / d1
	} else {
		math.log(d1 / d2) / (bb * (m.delta1 - m.delta2))
	}
	f_v := -1.0 / (d1 * d2)
	// f is homogeneous of degree −1 in (V, B) and f_B of degree −2.
	f_b := -(f + v * f_v) / bb
	f_bv := (m.delta1 * d2 + m.delta2 * d1) / (d1 * d1 * d2 * d2)
	vb := v - bb
	return VbTerms{
		g:    math.log(1.0 - bb / v)
		g_v:  bb / (v * vb)
		g_vv: 1.0 / (v * v) - 1.0 / (vb * vb)
		g_b:  -1.0 / vb
		g_bv: 1.0 / (vb * vb)
		g_bb: -1.0 / (vb * vb)
		f:    f
		f_v:  f_v
		f_vv: (d1 + d2) / (d1 * d1 * d2 * d2)
		f_b:  f_b
		f_bv: f_bv
		f_bb: -(2.0 * f_b + v * f_bv) / bb
	}
}

// GeAtTn is the model at a fixed T and n: its VolumeFunction, B and Q and
// their first derivatives computed once.
struct GeAtTn {
	m    &GeCubic
	t    f64
	ntot f64
	mx   Mix
	ok   bool // false where the rule has no B and Q here: then F is NaN
}

// volume_function implements thermo.Model.
pub fn (m &GeCubic) volume_function(t f64, n []f64) thermo.VolumeFunction {
	mx := m.mix(t, n, 1) or { new_mix(n.len) }
	return GeAtTn{
		m:    m
		t:    t
		ntot: numeric.sum(n)
		mx:   mx
		ok:   mx.b > 0.0
	}
}

fn (s GeAtTn) at(v f64) thermo.VolumeDerivs {
	if !s.ok {
		return thermo.VolumeDerivs{math.nan(), math.nan(), math.nan()}
	}
	q := s.m.vb_terms(v, s.mx.b)
	return thermo.VolumeDerivs{
		f:    -s.ntot * q.g - s.mx.q * q.f
		f_v:  -s.ntot * q.g_v - s.mx.q * q.f_v
		f_vv: -s.ntot * q.g_vv - s.mx.q * q.f_vv
	}
}

fn (s GeAtTn) residual(v f64) thermo.Residual {
	if !s.ok {
		return nan_residual(s.mx.b_n.len)
	}
	return first(s.m.vb_terms(v, s.mx.b), s.mx, s.ntot)
}

fn first(q VbTerms, mx Mix, nt f64) thermo.Residual {
	nc := mx.b_n.len
	f_n := []f64{len: nc, init: -q.g - nt * q.g_b * mx.b_n[index] - mx.q_n[index] * q.f - mx.q * q.f_b * mx.b_n[index]}
	return thermo.Residual{
		f:    -nt * q.g - mx.q * q.f
		f_v:  -nt * q.g_v - mx.q * q.f_v
		f_vv: -nt * q.g_vv - mx.q * q.f_vv
		f_t:  -nt * q.g_b * mx.b_t - mx.q_t * q.f - mx.q * q.f_b * mx.b_t
		f_n:  f_n
	}
}

fn nan_residual(nc int) thermo.Residual {
	nan := math.nan()
	return thermo.Residual{
		f:    nan
		f_v:  nan
		f_vv: nan
		f_t:  nan
		f_n:  []f64{len: nc, init: nan}
	}
}

// residual implements thermo.Model.
pub fn (m &GeCubic) residual(t f64, v f64, n []f64) thermo.Residual {
	return m.volume_function(t, n).residual(v)
}

// residual2 implements thermo.Model: each line one of the rows above.
pub fn (m &GeCubic) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	nc := n.len
	mx := m.mix(t, n, 2) or {
		nan := math.nan()
		return thermo.Residual2{
			Residual: nan_residual(nc)
			f_tt:     nan
			f_tv:     nan
			f_vn:     []f64{len: nc, init: nan}
			f_tn:     []f64{len: nc, init: nan}
			f_nn:     []f64{len: nc * nc, init: nan}
		}
	}
	nt := numeric.sum(n)
	q := m.vb_terms(v, mx.b)
	mut f_vn := []f64{len: nc}
	mut f_tn := []f64{len: nc}
	mut f_nn := []f64{len: nc * nc}
	bt := mx.b_t
	for i in 0 .. nc {
		bi := mx.b_n[i]
		qi := mx.q_n[i]
		f_vn[i] = -q.g_v - nt * q.g_bv * bi - qi * q.f_v - mx.q * q.f_bv * bi
		f_tn[i] = -q.g_b * bt - nt * (q.g_bb * bi * bt + q.g_b * mx.b_tn[i]) - mx.q_tn[i] * q.f - qi * q.f_b * bt - mx.q_t * q.f_b * bi - mx.q * (q.f_bb * bi * bt +
			q.f_b * mx.b_tn[i])
		for j in 0 .. nc {
			bj := mx.b_n[j]
			bij := mx.b_nn[i * nc + j]
			f_nn[i * nc + j] = -q.g_b * (bi + bj) - nt * (q.g_bb * bi * bj + q.g_b * bij) - mx.q_nn[i * nc + j] * q.f - qi * q.f_b * bj - mx.q_n[j] * q.f_b * bi - mx.q * (q.f_bb * bi * bj +
				q.f_b * bij)
		}
	}
	return thermo.Residual2{
		Residual: first(q, mx, nt)
		f_tt:     -nt * (q.g_bb * bt * bt + q.g_b * mx.b_tt) - mx.q_tt * q.f - 2.0 * mx.q_t * q.f_b * bt - mx.q * (q.f_bb * bt * bt +
			q.f_b * mx.b_tt)
		f_tv:     -nt * q.g_bv * bt - mx.q_t * q.f_v - mx.q * q.f_bv * bt
		f_vn:     f_vn
		f_tn:     f_tn
		f_nn:     f_nn
	}
}
