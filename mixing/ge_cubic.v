// Package mixing is M12's EoS/Gᴱ mixing rules (D10, D11): a cubic whose a
// and b mix by an activity model's excess Gibbs energy, so that one model
// holds polar liquids and supercritical gases together. Huron and Vidal's
// rule, Michelsen's MHV1, Dahl and Michelsen's MHV2, Wong and Sandler's, and
// PSRK (MHV1 on SRK with Holderbaum and Gmehling's constant and UNIFAC on
// PSRK's table). It's imported by nothing until bundle E (D2).
module mixing

import activity
import math
import numeric
import thermo

// Rule is a mixing rule.
pub enum Rule {
	hv   // Huron and Vidal 1979: Gᴱ at infinite pressure
	mhv1 // Michelsen 1990: Gᴱ at zero pressure, q(α) linear
	mhv2 // Dahl and Michelsen 1990: q(α) quadratic
	ws   // Wong and Sandler 1992: the second virial coefficient quadratic
	psrk // Holderbaum and Gmehling 1991: MHV1 on SRK, A₁ = −0.64663
}

pub fn (r Rule) name() string {
	return match r {
		.hv { 'Huron–Vidal' }
		.mhv1 { 'MHV1' }
		.mhv2 { 'MHV2' }
		.ws { 'Wong–Sandler' }
		.psrk { 'PSRK' }
	}
}

// psrk_a1 is Holderbaum and Gmehling's A₁, MHV1's q₁ for PSRK: −0.593
// (Michelsen's) changed for better results at high pressure.
pub const psrk_a1 = -0.64663

// WsPair is one pair's Wong–Sandler kᵢⱼ, which may depend on T (D9).
pub struct WsPair {
pub:
	i int
	j int
	k activity.Param
}

// GeOptions holds what a rule may take beyond its cubic and Gᴱ model.
@[params]
pub struct GeOptions {
pub:
	// q1 and q2 replace MHV1's or MHV2's published constants: for a cubic
	// the papers don't give them for (MHV2 on PR).
	q1 ?f64
	q2 ?f64
	// pairs are Wong–Sandler's kᵢⱼ, 0 where none is given.
	pairs []WsPair
}

// GeCubic is a cubic equation of state with an EoS/Gᴱ mixing rule (D10):
//
//     F = −n·ln(1 − B/V) − Q·f(V, B),   f = ln((V + δ₁B)/(V + δ₂B)) / (B(δ₁ − δ₂)),
//
// with Q = n²a/RT and B = n·b, a and b the mixture's, from the cubic's pure
// aᵢ(T) and bᵢ (its Ωa, Ωb and α functions), αᵢ = aᵢ/(bᵢRT), and gᴱ =
// Gᴱ/RT = Σ xᵢ ln γᵢ from the activity model at x = n/n:
//
// - HV, MHV1, MHV2 and PSRK: b = Σ xᵢbᵢ, and the mixture's α = a/(bRT)
//   solves h(α) = Σ xᵢ h(αᵢ) + gᴱ + L·Σ xᵢ ln(b/bᵢ), with h(α) = q₁α + q₂α²:
//   HV's q₁ = −Λ, q₂ = 0, L = 0, Λ = ln((1 + δ₁)/(1 + δ₂))/(δ₁ − δ₂) (ln 2
//   for SRK); MHV1's q₁ (−0.593 SRK, −0.53 PR, −0.85 van der Waals) with
//   q₂ = 0, L = 1; MHV2's −0.478 and −0.0047 for SRK; PSRK's MHV1 with
//   q₁ = A₁ = −0.64663. α is the root that is αᵢ for pure i.
// - Wong–Sandler: b − a/RT = ΣΣ xᵢxⱼ(b − a/RT)ᵢⱼ, (b − a/RT)ᵢⱼ = ((bᵢ −
//   aᵢ/RT) + (bⱼ − aⱼ/RT))(1 − kᵢⱼ)/2, and α = Σ xᵢαᵢ + gᴱ/C, C = −Λ, so that
//   B = D/(n − W), D = ΣΣ nᵢnⱼ(b − a/RT)ᵢⱼ, W = n·α, and Q = B·W.
//
// Every derivative is exact: T's through α's and kᵢⱼ's own and ln γ's jets,
// n's through ln γ's composition derivatives (activity.eval's dn). A state
// where the activity model refuses, MHV2's α has no root, or B isn't
// positive gives NaNs, which the volume solvers and flashes refuse
// (thermo.Model's methods can't fail).
pub struct GeCubic {
pub:
	rule   Rule
	kind   thermo.CubicKind
	comps  []thermo.Component
	alphas []thermo.Alpha
	ac     []f64 // aᵢ at Tr = 1, Pa·m⁶/mol²
	b      []f64 // bᵢ, m³/mol
	delta1 f64
	delta2 f64
	lambda f64 // Λ
	q1     f64 // h's: −Λ for HV, C = −Λ for Wong–Sandler
	q2     f64
	ge     activity.Model
	pairs  []WsPair
}

// ge_cubic is cubic's pure components with rule on ge's Gᴱ. The cubic's
// own kᵢⱼ must be zero: the rule mixes a in their place.
pub fn ge_cubic(cubic thermo.Cubic, ge activity.Model, rule Rule, opts GeOptions) !GeCubic {
	nc := cubic.comps.len
	name := rule.name()
	if ge.size() != nc {
		return refuse(name, 'the activity model has ${ge.size()} components and the cubic ${nc}')
	}
	if cubic.kij.any(it != 0.0) {
		return refuse(name, "the cubic's kᵢⱼ mix a by van der Waals' rule, which ${name} replaces: they must be 0")
	}
	lambda := if cubic.delta1 == cubic.delta2 {
		1.0 / (1.0 + cubic.delta1)
	} else {
		math.log((1.0 + cubic.delta1) / (1.0 + cubic.delta2)) / (cubic.delta1 - cubic.delta2)
	}
	if rule == .psrk && cubic.kind != .srk {
		return refuse(name, "it's SRK's (Holderbaum and Gmehling), not ${cubic.name()}'s")
	}
	if rule != .ws && opts.pairs.len > 0 {
		return refuse(name, 'kᵢⱼ are Wong–Sandler’s alone')
	}
	if rule !in [.mhv1, .mhv2] && (opts.q1 != none || opts.q2 != none) {
		return refuse(name, 'q₁ and q₂ are MHV1’s and MHV2’s alone')
	}
	if rule == .mhv1 && opts.q2 != none {
		return refuse(name, 'q₂ is MHV2’s')
	}
	srk_like := cubic.kind in [.srk, .rk]
	mut q1, mut q2 := 0.0, 0.0
	match rule {
		.hv, .ws {
			q1 = -lambda
		}
		.mhv1 {
			q1 = opts.q1 or {
				match cubic.kind {
					.srk, .rk { -0.593 }
					.pr { -0.53 }
					.vdw { -0.85 }
				}
			}
		}
		.mhv2 {
			if !srk_like && (opts.q1 == none || opts.q2 == none) {
				return refuse(name, 'Dahl and Michelsen give q₁ and q₂ for SRK alone: give both for ${cubic.name()}')
			}
			q1 = opts.q1 or { -0.478 }
			q2 = opts.q2 or { -0.0047 }
		}
		.psrk {
			q1 = psrk_a1
		}
	}
	if !(q1 < 0.0) || !(q2 <= 0.0) || !math.is_finite(q1) || !math.is_finite(q2) {
		return refuse(name, 'q₁ must be negative and q₂ not positive (finite), not ${q1} and ${q2}')
	}
	mut given := []bool{len: nc * nc}
	for p in opts.pairs {
		if p.i < 0 || p.j < 0 || p.i >= nc || p.j >= nc || p.i == p.j {
			return refuse(name, 'a kᵢⱼ names components ${p.i} and ${p.j}, of ${nc}: it needs two different ones')
		}
		if given[p.i * nc + p.j] {
			return refuse(name, '${cubic.comps[p.i].name} and ${cubic.comps[p.j].name} have two kᵢⱼ')
		}
		given[p.i * nc + p.j] = true
		given[p.j * nc + p.i] = true
	}
	return GeCubic{
		rule:   rule
		kind:   cubic.kind
		comps:  cubic.comps.clone()
		alphas: cubic.alphas.clone()
		ac:     cubic.ac.clone()
		b:      cubic.b.clone()
		delta1: cubic.delta1
		delta2: cubic.delta2
		lambda: lambda
		q1:     q1
		q2:     q2
		ge:     ge
		pairs:  opts.pairs.clone()
	}
}

// components implements thermo.Model.
pub fn (m &GeCubic) components() []thermo.Component {
	return m.comps
}

// min_volume implements thermo.Model: the covolume Σnᵢbᵢ, which is B for
// every rule but Wong–Sandler's, whose B depends on T (see branches).
pub fn (m &GeCubic) min_volume(n []f64) f64 {
	return numeric.dot(n, m.b)
}

// branches implements thermo.Branches. Wong–Sandler's B depends on T, and
// thermo.Model's min_volume(n) has none, so the volume solvers would walk
// from a covolume that isn't its own: until bundle E gives the contract a
// covolume at T (D3), Wong–Sandler has no state for the solvers, which then
// refuse it, and its F is tested at given volumes alone.
pub fn (m &GeCubic) branches(t f64, n []f64) thermo.BranchLimits {
	return thermo.BranchLimits{
		no_state: m.rule == .ws
	}
}

// Pure is the pure components' αᵢ = aᵢ/(bᵢRT) at T with their first two
// T-derivatives.
struct Pure {
mut:
	al    []f64
	al_t  []f64
	al_tt []f64
}

fn (m &GeCubic) pure(t f64) Pure {
	nc := m.comps.len
	rt := thermo.r_gas * t
	mut p := Pure{
		al:    []f64{len: nc}
		al_t:  []f64{len: nc}
		al_tt: []f64{len: nc}
	}
	for i in 0 .. nc {
		tc := m.comps[i].tc
		r, d1, d2 := m.alphas[i].root(t / tc)
		sq := math.sqrt(m.ac[i])
		s, s_t, s_tt := sq * r, sq * d1 / tc, sq * d2 / (tc * tc)
		a := s * s
		a_t := 2.0 * s * s_t
		a_tt := 2.0 * (s_t * s_t + s * s_tt)
		brt := m.b[i] * rt
		p.al[i] = a / brt
		p.al_t[i] = (a_t - a / t) / brt
		p.al_tt[i] = (a_tt - 2.0 * a_t / t + 2.0 * a / (t * t)) / brt
	}
	return p
}

// Mix is B = n·b and Q = n²a/RT with their derivatives in T and n, to the
// order asked for: 0, the values; 1, the first; 2, the second. The n×n
// ones are row-major.
struct Mix {
mut:
	b    f64
	b_t  f64
	b_tt f64
	b_n  []f64
	b_tn []f64
	b_nn []f64
	q    f64
	q_t  f64
	q_tt f64
	q_n  []f64
	q_tn []f64
	q_nn []f64
}

fn new_mix(nc int) Mix {
	return Mix{
		b_n:  []f64{len: nc}
		b_tn: []f64{len: nc}
		b_nn: []f64{len: nc * nc}
		q_n:  []f64{len: nc}
		q_tn: []f64{len: nc}
		q_nn: []f64{len: nc * nc}
	}
}

// Excess is nGᴱ/RT = Σ nᵢ ln γᵢ with its derivatives: g_n is ln γ, g_tn
// ∂ln γ/∂T, g_nn ∂ln γᵢ/∂nⱼ.
struct Excess {
	g    f64
	g_t  f64
	g_tt f64
	g_n  []f64
	g_tn []f64
	g_nn []f64
}

fn (m &GeCubic) excess(t f64, n []f64, order int) !Excess {
	nc := n.len
	nt := numeric.sum(n)
	x := n.map(it / nt)
	mut w := m.ge.work()
	want := match order {
		0 { activity.ln_gamma_only }
		1 { activity.Want.t }
		else { activity.Want.t | .n }
	}
	activity.eval(m.ge, t, x, want, mut w)!
	e := Excess{
		g_n:  w.ln_gamma.clone()
		g_tn: if order >= 1 { w.dt.clone() } else { []f64{} }
		g_nn: if order >= 2 { w.dn.map(it / nt) } else { []f64{} }
	}
	mut g, mut g_t, mut g_tt := 0.0, 0.0, 0.0
	for i in 0 .. nc {
		g += n[i] * w.ln_gamma[i]
		if order >= 1 {
			g_t += n[i] * w.dt[i]
			g_tt += n[i] * w.dtt[i]
		}
	}
	return Excess{
		...e
		g:    g
		g_t:  g_t
		g_tt: g_tt
	}
}

// mix is B and Q at (T, n) to the order asked for, or why there's none.
fn (m &GeCubic) mix(t f64, n []f64, order int) !Mix {
	if !(t > 0.0) || !math.is_finite(t) {
		return refuse(m.rule.name(), 'a temperature of ${t} K')
	}
	p := m.pure(t)
	e := m.excess(t, n, order)!
	mx := if m.rule == .ws {
		m.wong_sandler(t, n, p, e, order)!
	} else {
		m.huron_vidal(n, p, e, order)!
	}
	if !(mx.b > 0.0) || !math.is_finite(mx.b) || !math.is_finite(mx.q) {
		return refuse(m.rule.name(), 'B = ${mx.b} m³ and Q = ${mx.q} at ${t} K, n = ${n}: no phase')
	}
	return mx
}

// huron_vidal is HV's, MHV1's, MHV2's and PSRK's B and Q: B = Σnᵢbᵢ and Q =
// B·n·α, α = h⁻¹(φ), φ = R/n, R = Σ nᵢh(αᵢ) + nGᴱ/RT + L·(n ln(B/n) −
// Σ nᵢ ln bᵢ). α's derivatives come from φ's by dα/dφ = 1/h′ and d²α/dφ² =
// −h″/h′³.
fn (m &GeCubic) huron_vidal(n []f64, p Pure, e Excess, order int) !Mix {
	nc := n.len
	nt := numeric.sum(n)
	q1, q2 := m.q1, m.q2
	lb := if m.rule == .hv { 0.0 } else { 1.0 } // L
	bb := numeric.dot(n, m.b)
	mut r := e.g
	for i in 0 .. nc {
		a := p.al[i]
		r += n[i] * (q1 * a + q2 * a * a)
		if lb != 0.0 {
			r += n[i] * math.log(bb / (nt * m.b[i]))
		}
	}
	phi := r / nt
	disc := q1 * q1 + 4.0 * q2 * phi
	if !(disc >= 0.0) {
		return refuse(m.rule.name(), 'h(α) = ${phi} has no root: the mixture has no α')
	}
	// −2φ/(−q₁ + √disc): the root that is αᵢ for pure i, with no
	// cancellation, q₁ being negative.
	al := -2.0 * phi / (-q1 + math.sqrt(disc))
	w := nt * al
	mut mx := new_mix(nc)
	mx.b = bb
	mx.q = bb * w
	if order == 0 {
		return mx
	}
	h1 := q1 + 2.0 * q2 * al // h′(α), negative
	a1 := 1.0 / h1
	a2 := -2.0 * q2 / (h1 * h1 * h1)
	// R's derivatives, then φ's, α's and W's.
	mut r_n := []f64{len: nc}
	mut r_tn := []f64{len: nc}
	mut r_t, mut r_tt := e.g_t, e.g_tt
	for i in 0 .. nc {
		a := p.al[i]
		hp := q1 + 2.0 * q2 * a
		r_n[i] = q1 * a + q2 * a * a + e.g_n[i]
		if lb != 0.0 {
			r_n[i] += math.log(bb / (nt * m.b[i])) + nt * m.b[i] / bb - 1.0
		}
		r_tn[i] = hp * p.al_t[i] + e.g_tn[i]
		r_t += n[i] * hp * p.al_t[i]
		r_tt += n[i] * (2.0 * q2 * p.al_t[i] * p.al_t[i] + hp * p.al_tt[i])
	}
	phi_t := r_t / nt
	al_t := a1 * phi_t
	mut phi_n := []f64{len: nc}
	mut al_n := []f64{len: nc}
	for i in 0 .. nc {
		phi_n[i] = (r_n[i] - phi) / nt
		al_n[i] = a1 * phi_n[i]
	}
	mut w_n := []f64{len: nc}
	for i in 0 .. nc {
		w_n[i] = al + nt * al_n[i]
		mx.b_n[i] = m.b[i]
		mx.q_n[i] = m.b[i] * w + bb * w_n[i]
	}
	w_t := nt * al_t
	mx.q_t = bb * w_t
	if order == 1 {
		return mx
	}
	phi_tt := r_tt / nt
	al_tt := a1 * phi_tt + a2 * phi_t * phi_t
	mx.q_tt = bb * nt * al_tt
	for i in 0 .. nc {
		phi_tn := (r_tn[i] - phi_t) / nt
		al_tn := a1 * phi_tn + a2 * phi_t * phi_n[i]
		w_tn := al_t + nt * al_tn
		mx.q_tn[i] = m.b[i] * w_t + bb * w_tn
		for j in 0 .. nc {
			mut r_ij := e.g_nn[i * nc + j]
			if lb != 0.0 {
				r_ij += (m.b[i] + m.b[j]) / bb - 1.0 / nt - nt * m.b[i] * m.b[j] / (bb * bb)
			}
			phi_ij := (r_ij - phi_n[i] - phi_n[j]) / nt
			al_ij := a1 * phi_ij + a2 * phi_n[i] * phi_n[j]
			w_ij := al_n[i] + al_n[j] + nt * al_ij
			mx.q_nn[i * nc + j] = m.b[i] * w_n[j] + m.b[j] * w_n[i] + bb * w_ij
		}
	}
	return mx
}

// wong_sandler is Wong and Sandler's B = D/E, E = n − W, W = Σ nᵢαᵢ +
// (nGᴱ/RT)/C, and Q = B·W.
fn (m &GeCubic) wong_sandler(t f64, n []f64, p Pure, e Excess, order int) !Mix {
	nc := n.len
	nt := numeric.sum(n)
	c := m.q1 // C = −Λ
	// kᵢⱼ with its T-derivatives, 0 where no pair gives one.
	mut k := []numeric.Jet{len: nc * nc, init: numeric.constant(0.0)}
	for pr in m.pairs {
		j := pr.k.at(t)
		if !math.is_finite(j.v) || !math.is_finite(j.d) || !math.is_finite(j.dd) {
			return refuse(m.rule.name(), 'kᵢⱼ of ${m.comps[pr.i].name} and ${m.comps[pr.j].name}, ${pr.k.text()}, is ${j.v} at ${t} K')
		}
		k[pr.i * nc + pr.j] = j
		k[pr.j * nc + pr.i] = j
	}
	// cᵢ = bᵢ − aᵢ/RT = bᵢ(1 − αᵢ), and the pair terms mᵢⱼ = (cᵢ + cⱼ)(1 − kᵢⱼ)/2.
	ci := []f64{len: nc, init: m.b[index] * (1.0 - p.al[index])}
	ci_t := []f64{len: nc, init: -m.b[index] * p.al_t[index]}
	ci_tt := []f64{len: nc, init: -m.b[index] * p.al_tt[index]}
	mut dd, mut dd_t, mut dd_tt := 0.0, 0.0, 0.0
	mut dd_n := []f64{len: nc}
	mut dd_tn := []f64{len: nc}
	mut mm := []f64{len: nc * nc}
	for i in 0 .. nc {
		for j in 0 .. nc {
			kj := k[i * nc + j]
			s, s_t, s_tt := ci[i] + ci[j], ci_t[i] + ci_t[j], ci_tt[i] + ci_tt[j]
			v := 0.5 * s * (1.0 - kj.v)
			v_t := 0.5 * (s_t * (1.0 - kj.v) - s * kj.d)
			v_tt := 0.5 * (s_tt * (1.0 - kj.v) - 2.0 * s_t * kj.d - s * kj.dd)
			mm[i * nc + j] = v
			dd += n[i] * n[j] * v
			dd_t += n[i] * n[j] * v_t
			dd_tt += n[i] * n[j] * v_tt
			dd_n[i] += 2.0 * n[j] * v
			dd_tn[i] += 2.0 * n[j] * v_t
		}
	}
	mut w := e.g / c
	mut w_t := e.g_t / c
	mut w_tt := e.g_tt / c
	mut w_n := []f64{len: nc}
	mut w_tn := []f64{len: nc}
	for i in 0 .. nc {
		w += n[i] * p.al[i]
		w_t += n[i] * p.al_t[i]
		w_tt += n[i] * p.al_tt[i]
		w_n[i] = p.al[i] + e.g_n[i] / c
		if order >= 1 {
			w_tn[i] = p.al_t[i] + e.g_tn[i] / c
		}
	}
	ee := nt - w
	bb := dd / ee
	mut mx := new_mix(nc)
	mx.b = bb
	mx.q = bb * w
	if order == 0 {
		return mx
	}
	// B = D/E: B′ = (D′ − B·E′)/E, B″ = (D″ − 2B′E′ − B·E″)/E, E = n − W.
	ee_t := -w_t
	mx.b_t = (dd_t - bb * ee_t) / ee
	mx.q_t = mx.b_t * w + bb * w_t
	for i in 0 .. nc {
		ee_i := 1.0 - w_n[i]
		mx.b_n[i] = (dd_n[i] - bb * ee_i) / ee
		mx.q_n[i] = mx.b_n[i] * w + bb * w_n[i]
	}
	if order == 1 {
		return mx
	}
	mx.b_tt = (dd_tt - 2.0 * mx.b_t * ee_t + bb * w_tt) / ee
	mx.q_tt = mx.b_tt * w + 2.0 * mx.b_t * w_t + bb * w_tt
	for i in 0 .. nc {
		ee_i := 1.0 - w_n[i]
		mx.b_tn[i] = (dd_tn[i] - mx.b_n[i] * ee_t - mx.b_t * ee_i + bb * w_tn[i]) / ee
		mx.q_tn[i] = mx.b_tn[i] * w + mx.b_n[i] * w_t + mx.b_t * w_n[i] + bb * w_tn[i]
		for j in 0 .. nc {
			ee_j := 1.0 - w_n[j]
			w_ij := e.g_nn[i * nc + j] / c
			b_ij := (2.0 * mm[i * nc + j] - mx.b_n[i] * ee_j - mx.b_n[j] * ee_i + bb * w_ij) / ee
			mx.b_nn[i * nc + j] = b_ij
			mx.q_nn[i * nc + j] = b_ij * w + mx.b_n[i] * w_n[j] + mx.b_n[j] * w_n[i] + bb * w_ij
		}
	}
	return mx
}
