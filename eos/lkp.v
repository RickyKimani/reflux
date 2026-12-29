module eos

import math
import numeric
import quantity
import thermo

// Lkp is Lee–Kesler–Plöcker in Lee and Kesler's own form (D5): a
// thermo.PhaseModel, not a Helmholtz energy. At a mixture's pseudo-critical
// point (Tc,m, Pc,m, ω_m) each of the two fluids takes its own volume root
// at the same (Tr, Pr) = (T/Tc,m, P/Pc,m), and the mixture's residual Gibbs
// energy is interpolated between them,
//
//     Gʳ/RT = n·g,    g = g⁽⁰⁾ + (ω_m/ω_r)·(g⁽ʳ⁾ − g⁽⁰⁾),
//
// so that its Z, Hʳ and Sʳ are the paper's interpolated ones, being g's
// derivatives, and ln φᵢ = ∂(n·g)/∂nᵢ at T and P.
//
// The pseudo-critical rules are Plöcker, Knapp and Prausnitz's (Ind. Eng.
// Chem. Process Des. Dev. 17, 324–332, 1978):
//
//     v_c,i  = (0.2905 − 0.085ωᵢ)·R·Tc,i/Pc,i,
//     v_c,ij = (v_c,i^⅓ + v_c,j^⅓)³/8,       T_c,ij = kᵢⱼ·√(Tc,i·Tc,j),
//     v_c,m  = ΣΣ xᵢxⱼ·v_c,ij,               T_c,m = ΣΣ xᵢxⱼ·v_c,ij^η·T_c,ij / v_c,m^η,
//     ω_m    = Σ xᵢωᵢ,                        P_c,m = (0.2905 − 0.085ω_m)·R·T_c,m/v_c,m,
//
// with η = 0.25. Their v_c,i is the one their eq. 14 needs to give back a
// pure fluid's Pc (step 0), not a compound's own critical volume, which
// DWSIM takes.
//
// Its liquid takes each fluid's liquid root, its vapour each fluid's
// vapour root, and the stable phase the lower Gʳ of the two (D5). It has no
// F(T, V): TV and UV refuse it, as they do IF97.
pub struct Lkp {
pub:
	comps []thermo.Component
mut:
	kij  []Param // nc×nc, row-major, symmetric, 1 on the diagonal
	vcij []f64   // v_c,ij, m³/mol
	wij  []f64   // v_c,ij^η·√(Tc,i·Tc,j): T_c,ij's part without kᵢⱼ
}

// eta is Plöcker et al.'s exponent in T_c,m's rule.
const eta = 0.25

// tr_min is the least reduced temperature Lee–Kesler–Plöcker answers at,
// Lee and Kesler's tables' first row. Below it their equations aren't fitted
// to anything, and the reference fluid's liquid has no root at high
// pressure.
pub const tr_min = 0.30

// LkpPair is one of Plöcker's kᵢⱼ: a pair by its components' places, and
// the parameter, which may depend on T (D9).
pub struct LkpPair {
pub:
	i int
	j int
	k Param
}

// lkp is the model on comps, with kᵢⱼ = 1 for every pair not given.
pub fn lkp(comps []thermo.Component, pairs []LkpPair) !Lkp {
	nc := comps.len
	if nc == 0 {
		return refuse('Lee–Kesler–Plöcker', 'it needs at least one component')
	}
	mut vc := []f64{len: nc}
	for i, c in comps {
		if !(c.tc > 0.0) || !(c.pc > 0.0) || !math.is_finite(c.tc) || !math.is_finite(c.pc) {
			return refuse('Lee–Kesler–Plöcker', '${c.name} needs a positive, finite Tc and Pc, not ${quantity.said(c.tc, .temperature)} and ${quantity.said(c.pc, .pressure)}')
		}
		zc := 0.2905 - 0.085 * c.omega
		if !(zc > 0.0) || !math.is_finite(c.omega) {
			return refuse('Lee–Kesler–Plöcker', "${c.name}'s acentric factor, ${c.omega}, makes Plöcker's critical Z, 0.2905 − 0.085ω, ${zc}: it must be positive")
		}
		vc[i] = zc * thermo.r_gas * c.tc / c.pc
	}
	mut kij := []Param{len: nc * nc, init: constant(1.0)}
	for p in pairs {
		if p.i < 0 || p.j < 0 || p.i >= nc || p.j >= nc || p.i == p.j {
			return refuse('Lee–Kesler–Plöcker', 'a kᵢⱼ names components ${p.i} and ${p.j}, of ${nc}: it needs two different ones')
		}
		kij[p.i * nc + p.j] = p.k
		kij[p.j * nc + p.i] = p.k
	}
	mut vcij := []f64{len: nc * nc}
	mut wij := []f64{len: nc * nc}
	for i in 0 .. nc {
		for j in 0 .. nc {
			c := math.cbrt(vc[i]) + math.cbrt(vc[j])
			vcij[i * nc + j] = c * c * c / 8.0
			wij[i * nc + j] = math.pow(vcij[i * nc + j], eta) * math.sqrt(comps[i].tc * comps[j].tc)
		}
	}
	return Lkp{
		comps: comps
		kij:   kij
		vcij:  vcij
		wij:   wij
	}
}

// components implements thermo.PhaseModel.
pub fn (m &Lkp) components() []thermo.Component {
	return m.comps
}

// Pseudo is a mixture's pseudo-critical point at (T, n) and the
// derivatives D5's interpolation needs of a = ln T_c,m, b = ln P_c,m and
// w = ω_m/ω_r: in T (b's are a's, v_c,m and ω_m having none) and in the
// mole numbers, first and second. Each is homogeneous of degree 0 in n.
struct Pseudo {
	tc    f64
	pc    f64
	omega f64
	zc    f64
	a_t   f64
	a_tt  f64
	a_n   []f64
	b_n   []f64
	w_n   []f64
	a_nt  []f64
	a_nn  []f64
	b_nn  []f64
	w_nn  []f64
}

// pseudo is the mixture's pseudo-critical point at t and n. With
// S₁ = ΣΣ nᵢnⱼ·v_c,ij, S₂ = ΣΣ nᵢnⱼ·v_c,ij^η·T_c,ij and N = Σnᵢ,
//
//     a = ln S₂ + (2η − 2)·ln N − η·ln S₁,     ln v_c,m = ln S₁ − 2 ln N,
//     b = ln(0.2905 − 0.085ω_m) + ln R + a − ln v_c,m,
//
// and each derivative follows from S₁'s and S₂'s, which are quadratic.
fn (m &Lkp) pseudo(t f64, n []f64) !Pseudo {
	nc := n.len
	nt := numeric.sum(n)
	mut s1 := 0.0
	mut s2 := 0.0
	mut s2t := 0.0
	mut s2tt := 0.0
	mut s1n := []f64{len: nc}
	mut s2n := []f64{len: nc}
	mut s2nt := []f64{len: nc}
	mut w2 := []f64{len: nc * nc} // T_c,ij·v_c,ij^η at t
	mut w2t := []f64{len: nc * nc}
	mut om := 0.0
	for i in 0 .. nc {
		for j in 0 .. nc {
			k := m.kij[i * nc + j].at(t)
			if !math.is_finite(k.v) || !math.is_finite(k.d) || !math.is_finite(k.dd) || !(k.v > 0.0) {
				return refuse('Lee–Kesler–Plöcker', 'the kᵢⱼ of ${m.comps[i].name} and ${m.comps[j].name}, ${m.kij[i * nc + j].text}, is ${k.v} at ${quantity.said(t, .temperature)}, with T-derivatives ${k.d} and ${k.dd}: it must be positive and finite')
			}
			w := m.wij[i * nc + j]
			w2[i * nc + j] = w * k.v
			w2t[i * nc + j] = w * k.d
			s1n[i] += 2.0 * m.vcij[i * nc + j] * n[j]
			s2n[i] += 2.0 * w * k.v * n[j]
			s2nt[i] += 2.0 * w * k.d * n[j]
			s2t += n[i] * n[j] * w * k.d
			s2tt += n[i] * n[j] * w * k.dd
		}
		s1 += 0.5 * n[i] * s1n[i]
		s2 += 0.5 * n[i] * s2n[i]
		om += n[i] * m.comps[i].omega
	}
	omega := om / nt
	zc := 0.2905 - 0.085 * omega
	a := math.log(s2) + (2.0 * eta - 2.0) * math.log(nt) - eta * math.log(s1)
	tc := math.exp(a)
	vcm := s1 / (nt * nt)
	pc := zc * thermo.r_gas * tc / vcm
	if !(tc > 0.0) || !(pc > 0.0) || !math.is_finite(tc) || !math.is_finite(pc) {
		return refuse('Lee–Kesler–Plöcker', 'its pseudo-critical point at ${n} is ${quantity.said(tc, .temperature)} and ${quantity.said(pc, .pressure)}')
	}
	a_t := s2t / s2
	mut a_n := []f64{len: nc}
	mut b_n := []f64{len: nc}
	mut w_n := []f64{len: nc}
	mut a_nt := []f64{len: nc}
	mut a_nn := []f64{len: nc * nc}
	mut b_nn := []f64{len: nc * nc}
	mut w_nn := []f64{len: nc * nc}
	for i in 0 .. nc {
		om_i := (m.comps[i].omega - omega) / nt
		lnvc_i := s1n[i] / s1 - 2.0 / nt
		a_n[i] = s2n[i] / s2 + (2.0 * eta - 2.0) / nt - eta * s1n[i] / s1
		b_n[i] = -0.085 * om_i / zc + a_n[i] - lnvc_i
		w_n[i] = om_i / omega_r
		a_nt[i] = s2nt[i] / s2 - s2n[i] * s2t / (s2 * s2)
	}
	for i in 0 .. nc {
		om_i := (m.comps[i].omega - omega) / nt
		for j in 0 .. nc {
			om_j := (m.comps[j].omega - omega) / nt
			om_ij := -(om_i + om_j) / nt
			s1ij := 2.0 * m.vcij[i * nc + j]
			s2ij := 2.0 * w2[i * nc + j]
			lnvc_ij := s1ij / s1 - s1n[i] * s1n[j] / (s1 * s1) + 2.0 / (nt * nt)
			aij := s2ij / s2 - s2n[i] * s2n[j] / (s2 * s2) - (2.0 * eta - 2.0) / (nt * nt) - eta * (s1ij / s1 - s1n[i] * s1n[j] / (s1 * s1))
			lnzc_ij := -0.085 * om_ij / zc - 0.085 * 0.085 * om_i * om_j / (zc * zc)
			a_nn[i * nc + j] = aij
			b_nn[i * nc + j] = lnzc_ij + aij - lnvc_ij
			w_nn[i * nc + j] = om_ij / omega_r
		}
	}
	return Pseudo{
		tc:    tc
		pc:    pc
		omega: omega
		zc:    zc
		a_t:   a_t
		a_tt:  s2tt / s2 - a_t * a_t
		a_n:   a_n
		b_n:   b_n
		w_n:   w_n
		a_nt:  a_nt
		a_nn:  a_nn
		b_nn:  b_nn
		w_nn:  w_nn
	}
}

// LkpPoint is a phase of the mixture: its pseudo-critical point, each
// fluid on its root, and their interpolation's derivatives in
// x = (ln Tr, ln Pr, w), w = ω_m/ω_r:
//
//     G₁ = Tr·g_t,   G₂ = Pr·g_p,   G₃ = g⁽ʳ⁾ − g⁽⁰⁾,
//     G₁₁ = Tr·g_t + Tr²·g_tt,   G₂₂ = Pr·g_p + Pr²·g_pp,   G₁₂ = Tr·Pr·g_tp,
//     G₁₃ = Tr·(g⁽ʳ⁾_t − g⁽⁰⁾_t),   G₂₃ = Pr·(g⁽ʳ⁾_p − g⁽⁰⁾_p),   G₃₃ = 0.
struct LkpPoint {
	ps     Pseudo
	tr     f64
	pr     f64
	simple FluidPoint
	ref    FluidPoint
	g      f64 // the mixture's g = Gʳ/(nRT)
	gx     [3]f64
	gxx    [9]f64
}

fn (m &Lkp) point(t f64, p f64, ps Pseudo, f0 FluidPoint, fr FluidPoint) LkpPoint {
	w := ps.omega / omega_r
	tr := t / ps.tc
	pr := p / ps.pc
	gt := lerp(f0.g_t, fr.g_t, w)
	gp := lerp(f0.g_p, fr.g_p, w)
	gtt := lerp(f0.g_tt, fr.g_tt, w)
	gtp := lerp(f0.g_tp, fr.g_tp, w)
	gpp := lerp(f0.g_pp, fr.g_pp, w)
	g13 := tr * (fr.g_t - f0.g_t)
	g23 := pr * (fr.g_p - f0.g_p)
	g12 := tr * pr * gtp
	return LkpPoint{
		ps:     ps
		tr:     tr
		pr:     pr
		simple: f0
		ref:    fr
		g:      lerp(f0.g, fr.g, w)
		gx:     [tr * gt, pr * gp, fr.g - f0.g]!
		gxx:    [tr * gt + tr * tr * gtt, g12, g13, g12, pr * gp + pr * pr * gpp, g23, g13, g23,
			0.0]!
	}
}

// lerp is D5's interpolation, a + w·(b − a).
@[inline]
fn lerp(a f64, b f64, w f64) f64 {
	return a + w * (b - a)
}

fn (m &Lkp) check(t f64, p f64, n []f64) ! {
	if !(t > 0.0) || !math.is_finite(t) {
		return thermo.InputError{
			what:  'temperature (K)'
			value: t
		}
	}
	if !(p > 0.0) || !math.is_finite(p) {
		return thermo.InputError{
			what:  'pressure (Pa)'
			value: p
		}
	}
	if n.len != m.comps.len {
		return refuse('Lee–Kesler–Plöcker', 'the composition has ${n.len} entries but the model has ${m.comps.len} components')
	}
	if n.any(!(it >= 0.0) || !math.is_finite(it)) || !(numeric.sum(n) > 0.0) {
		return refuse('Lee–Kesler–Plöcker', 'mole numbers must be finite and non-negative with a positive total, not ${n}')
	}
}

// at is the phase at (T, P, n) that root asks for: each fluid's liquid
// root, or each one's vapour root, or of those two phases the one of lower
// Gʳ. Where a fluid has one root it's that root either way.
fn (m &Lkp) at(t f64, p f64, n []f64, root thermo.Root) !LkpPoint {
	m.check(t, p, n)!
	ps := m.pseudo(t, n)!
	tr := t / ps.tc
	pr := p / ps.pc
	if !(tr >= tr_min) {
		return refuse('Lee–Kesler–Plöcker', "Tr = T/Tc,m is ${tr} (${quantity.said(t, .temperature)} over ${quantity.said(ps.tc, .temperature)}): Lee and Kesler's equations are fitted from Tr = ${tr_min}")
	}
	if root == .stable {
		liq := m.at(t, p, n, .liquid)!
		vap := m.at(t, p, n, .vapor)!
		return if liq.g < vap.g { liq } else { vap }
	}
	f0, fr := fluid_roots(tr, pr, root)!
	q := m.point(t, p, ps, f0, fr)
	if !(1.0 + q.gx[1] > 0.0) {
		return refuse('Lee–Kesler–Plöcker', 'its ${root} at Tr = ${tr}, Pr = ${pr} has Z = ${1.0 + q.gx[1]}: no phase')
	}
	return q
}

// fluid_roots are the two fluids at (Tr, Pr) on one branch: both on the
// branch asked for, else both on the other, where the model has only that
// phase. A phase is never one fluid's liquid and the other's vapour: ω_m/ω_r
// above 1 extrapolates between them, and a vapour Z with a liquid Z went
// below 0 (methane–propane–n-decane at 400 K, 5 bar, the flash test's trial
// of 85% decane). Where no branch holds both, it refuses: a scan of Tr 0.30
// to 3.3 and Pr 0.01 to 100 (480,000 states) found none. So a liquid and a
// vapour asked for fail together, the same pair whenever only one branch
// holds both. at() refuses a Z that isn't positive, which a large ω_m can
// still extrapolate to on one branch (lkp_test.v's ω = 3).
fn fluid_roots(tr f64, pr f64, root thermo.Root) !(FluidPoint, FluidPoint) {
	l0 := simple_fluid.liquid_vr(tr, pr)
	v0 := simple_fluid.vapour_vr(tr, pr)
	lr := reference_fluid.liquid_vr(tr, pr)
	vr := reference_fluid.vapour_vr(tr, pr)
	mut liquid := false
	mut vapour := false
	if _ := l0 {
		if _ := lr {
			liquid = true
		}
	}
	if _ := v0 {
		if _ := vr {
			vapour = true
		}
	}
	on_liquid := if root == .vapor { liquid && !vapour } else { liquid }
	on_vapour := if root == .vapor { vapour } else { vapour && !liquid }
	if on_liquid {
		return simple_fluid.point(tr, pr, l0 or { 0.0 }), reference_fluid.point(tr, pr, lr or { 0.0 })
	}
	if on_vapour {
		return simple_fluid.point(tr, pr, v0 or { 0.0 }), reference_fluid.point(tr, pr, vr or { 0.0 })
	}
	return refuse('Lee–Kesler', 'its two fluids have no branch in common at Tr = ${tr}, Pr = ${pr}')
}

// of is the phase a State is, recomputed at its (T, P, n): the liquid's
// roots or the vapour's, whichever gives its molar volume more nearly (the
// same bits, for a State this model gave).
fn (m &Lkp) of(st thermo.State) !LkpPoint {
	liq := m.at(st.t, st.p, st.n, .liquid)!
	vap := m.at(st.t, st.p, st.n, .vapor)!
	v := st.v / numeric.sum(st.n)
	dl := math.abs(liq.molar_volume(st.t, st.p) - v)
	dv := math.abs(vap.molar_volume(st.t, st.p) - v)
	return if dl <= dv { liq } else { vap }
}

// molar_volume is v = RT·Z/P, Z = 1 + G₂.
fn (q &LkpPoint) molar_volume(t f64, p f64) f64 {
	return thermo.r_gas * t * (1.0 + q.gx[1]) / p
}

// x_t is x's T-derivatives at fixed P and n: ∂ln Tr/∂T = 1/T − a_T and
// ∂ln Pr/∂T = −b_T = −a_T.
fn (q &LkpPoint) x_t(t f64) [3]f64 {
	return [1.0 / t - q.ps.a_t, -q.ps.a_t, 0.0]!
}

fn (q &LkpPoint) x_n(i int) [3]f64 {
	return [-q.ps.a_n[i], -q.ps.b_n[i], q.ps.w_n[i]]!
}

fn dot3(g [3]f64, x [3]f64) f64 {
	return g[0] * x[0] + g[1] * x[1] + g[2] * x[2]
}

fn quad3(h [9]f64, x [3]f64, y [3]f64) f64 {
	mut s := 0.0
	for k in 0 .. 3 {
		for l in 0 .. 3 {
			s += h[3 * k + l] * x[k] * y[l]
		}
	}
	return s
}

// ln_phi is ln φᵢ = ∂(N·g)/∂nᵢ = g + N·Σₖ Gₖ·∂xₖ/∂nᵢ.
fn (q &LkpPoint) ln_phi(n []f64) []f64 {
	nt := numeric.sum(n)
	mut out := []f64{len: n.len}
	for i in 0 .. n.len {
		out[i] = q.g + nt * dot3(q.gx, q.x_n(i))
	}
	return out
}

fn (q &LkpPoint) state(t f64, p f64, n []f64) thermo.State {
	z := 1.0 + q.gx[1]
	return thermo.State{
		t:      t
		p:      p
		n:      n.clone()
		v:      numeric.sum(n) * q.molar_volume(t, p)
		z:      z
		ln_phi: q.ln_phi(n)
	}
}

// phase implements thermo.PhaseModel.
pub fn (m &Lkp) phase(t f64, p f64, n []f64, root thermo.Root) !thermo.State {
	q := m.at(t, p, n, root)!
	return q.state(t, p, n)
}

// ln_phi_derivs implements thermo.PhaseModel: the derivatives of
// ln φᵢ = g + N·Σₖ Gₖ·xₖ,ᵢ, with Gₖₗ for g's second derivatives in x,
//
//     ∂ln φᵢ/∂T = Σₖ Gₖ·xₖ,T + N·Σₖₗ Gₖₗ·xₖ,ᵢ·xₗ,T + N·Σₖ Gₖ·xₖ,ᵢT,
//     ∂ln φᵢ/∂P = (G₂ + N·Σₖ Gₖ₂·xₖ,ᵢ)/P,
//     N·∂ln φᵢ/∂nⱼ = N·(Σₖ Gₖ·(xₖ,ᵢ + xₖ,ⱼ) + N·Σₖₗ Gₖₗ·xₖ,ᵢ·xₗ,ⱼ + N·Σₖ Gₖ·xₖ,ᵢⱼ).
pub fn (m &Lkp) ln_phi_derivs(st thermo.State) !thermo.LnPhiDerivs {
	q := m.of(st)!
	nc := st.n.len
	nt := numeric.sum(st.n)
	xt := q.x_t(st.t)
	xp := [0.0, 1.0 / st.p, 0.0]!
	mut dt := []f64{len: nc}
	mut dp := []f64{len: nc}
	mut dn := []f64{len: nc * nc}
	for i in 0 .. nc {
		xi := q.x_n(i)
		xit := [-q.ps.a_nt[i], -q.ps.a_nt[i], 0.0]!
		dt[i] = dot3(q.gx, xt) + nt * quad3(q.gxx, xi, xt) + nt * dot3(q.gx, xit)
		dp[i] = q.gx[1] / st.p + nt * quad3(q.gxx, xi, xp)
		for j in 0 .. nc {
			xj := q.x_n(j)
			xij := [-q.ps.a_nn[i * nc + j], -q.ps.b_nn[i * nc + j], q.ps.w_nn[i * nc + j]]!
			dn[i * nc + j] = nt * (dot3(q.gx, xi) + dot3(q.gx, xj) + nt * quad3(q.gxx, xi, xj) +
				nt * dot3(q.gx, xij))
		}
	}
	return thermo.LnPhiDerivs{
		dt: dt
		dp: dp
		dn: dn
	}
}

// phase_label implements thermo.PhaseModel. Where the fluids' liquid roots
// and vapour roots give two phases, a phase is the one it is. Where they
// give one, it's vapour if less dense than the critical point's, Vr,m =
// Z·Tr/Pr above Plöcker's critical Z, 0.2905 − 0.085ω_m, and liquid
// otherwise: the density rule of M3's D6 on Lee and Kesler's own critical
// volume.
//
// Two roots are one where they agree to 1e-9: each is solved to 1e-12 of
// Vr, so one root found from both sides differs by a few of those, and an
// exact != labelled the vapour of a split liquid one ulp of T from where
// it was vapour (M12 step 13, a drum's PH flash on a natural gas at
// 60 bar, its roots 5e-14 apart).
pub fn (m &Lkp) phase_label(st thermo.State) thermo.PhaseLabel {
	// A liquid and a vapour are asked for alike (fluid_roots): where one is
	// refused, so is the other.
	liq := m.at(st.t, st.p, st.n, .liquid) or { return .vapor }
	vap := m.at(st.t, st.p, st.n, .vapor) or { return .vapor }
	v := st.v / numeric.sum(st.n)
	vl := liq.molar_volume(st.t, st.p)
	vv := vap.molar_volume(st.t, st.p)
	if math.abs(vl - vv) > 1e-9 * vv {
		return if math.abs(vl - v) <= math.abs(vv - v) { .liquid } else { .vapor }
	}
	return by_density(liq)
}

// by_density labels the model's only phase by D6's density rule on Lee and
// Kesler's critical volume.
fn by_density(q LkpPoint) thermo.PhaseLabel {
	vr := (1.0 + q.gx[1]) * q.tr / q.pr
	return if vr > q.ps.zc { .vapor } else { .liquid }
}

// phase_residual implements thermo.PhaseModel: with Ψ = Gʳ/RT = N·g,
//
//     Hʳ = −RT²·∂Ψ/∂T,   Sʳ = (Hʳ − RTΨ)/T,   Cpʳ = ∂Hʳ/∂T,
//     V = NRT(1 + G₂)/P,  (∂V/∂T)_P = NR/P·(1 + G₂ + T·Σₗ G₂ₗ·xₗ,T),
//     (∂V/∂P)_T = NRT/P²·(G₂₂ − 1 − G₂),
//
// and Cvʳ = Cpʳ + NR + T·(∂V/∂T)²·(∂P/∂V), Cv less the ideal gas's Cp − R.
// It can't fail: where the model has no phase, each value is NaN.
pub fn (m &Lkp) phase_residual(st thermo.State) thermo.PhaseResidual {
	q := m.of(st) or {
		return thermo.PhaseResidual{
			h:     math.nan()
			s:     math.nan()
			cp:    math.nan()
			cv:    math.nan()
			dv_dt: math.nan()
			dp_dv: math.nan()
		}
	}
	t, p := st.t, st.p
	nt := numeric.sum(st.n)
	r := thermo.r_gas
	xt := q.x_t(t)
	xtt := [-1.0 / (t * t) - q.ps.a_tt, -q.ps.a_tt, 0.0]!
	psi_t := nt * dot3(q.gx, xt)
	h := -r * t * t * psi_t
	cp := -2.0 * r * t * psi_t - r * t * t * nt * (quad3(q.gxx, xt, xt) + dot3(q.gx, xtt))
	g2t := q.gxx[3] * xt[0] + q.gxx[4] * xt[1] + q.gxx[5] * xt[2]
	dv_dt := nt * r / p * (1.0 + q.gx[1] + t * g2t)
	dv_dp := nt * r * t / (p * p) * (q.gxx[4] - 1.0 - q.gx[1])
	dp_dv := 1.0 / dv_dp
	return thermo.PhaseResidual{
		h:     h
		s:     (h - r * t * nt * q.g) / t
		cp:    cp
		cv:    cp + nt * r + t * dv_dt * dv_dt * dp_dv
		dv_dt: dv_dt
		dp_dv: dp_dv
	}
}

// no_state implements thermo.NoState: below tr_min of every component's
// Tc, where no composition has a state (a mixture's T_c,m lies among its
// components' but for kᵢⱼ below 1, which Plöcker's table has only within a
// few per cent). A flash's search then steps back into the range.
pub fn (m &Lkp) no_state(t f64, _ f64) bool {
	if !(t > 0.0) || !math.is_finite(t) {
		return true
	}
	for c in m.comps {
		if t >= tr_min * c.tc {
			return false
		}
	}
	return true
}
