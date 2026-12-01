module idealised

import math
import thermo

// Idealised phase models for the columns' tests (M7, steps 2 to 7), each a
// thermo.PhaseModel and consistent: its residual enthalpy is
// −RT²Σnᵢ∂ln φᵢ/∂T, so a column's h̄ᵢ are its own. tools/gen_m7_mesh.py
// solves columns on the first two at 40 digits (criterion 3). They are a
// module of their own because V builds each test file alone, and several
// share them; nothing outside the tests uses them.

// Alpha is constant relative volatility (tools/gen_m7_mesh.py's "alpha"):
// an ideal-gas vapour, and a liquid with ln φᵢ = ln αᵢ + A − B/T +
// ln(P_ref/P) + margules·x_other² (two components only, for an unstable
// liquid; 0 otherwise), so that its residual enthalpy is −RB a mole.
pub struct Alpha {
pub:
	comps    []thermo.Component
	alpha    []f64
	a        f64
	b        f64
	p_ref    f64
	margules f64
}

// components is n made-up components, each with a critical point and a
// molar mass of a plausible size, named c0, c1, ….
pub fn components(n int) []thermo.Component {
	return []thermo.Component{len: n, init: thermo.Component{
		name:  'c${index}'
		tc:    400.0 + 60.0 * f64(index)
		pc:    4e6 - 3e5 * f64(index)
		omega: 0.1 + 0.05 * f64(index)
		mw:    0.05 + 0.02 * f64(index)
	}}
}

// components is the model's components (thermo.PhaseModel).
pub fn (m Alpha) components() []thermo.Component {
	return m.comps
}

fn ideal_state(t f64, p f64, n []f64, root thermo.Root, ln_phi []f64) thermo.State {
	nt := total(n)
	v := if root == .liquid { 1e-4 * nt } else { nt * thermo.r_gas * t / p }
	return thermo.State{
		t:      t
		p:      p
		n:      n.clone()
		v:      v
		z:      p * v / (nt * thermo.r_gas * t)
		ln_phi: ln_phi
	}
}

// lower is whichever of two states has the lower Gibbs energy, Σnᵢ ln φᵢ
// (their ideal parts being the same): what .stable asks for.
fn lower(a thermo.State, b thermo.State) thermo.State {
	mut ga := 0.0
	mut gb := 0.0
	for i in 0 .. a.n.len {
		ga += a.n[i] * a.ln_phi[i]
		gb += b.n[i] * b.ln_phi[i]
	}
	return if ga <= gb { a } else { b }
}

// phase is a phase at (T, P, n) on a root (thermo.PhaseModel).
pub fn (m Alpha) phase(t f64, p f64, n []f64, root thermo.Root) !thermo.State {
	if root == .stable {
		return lower(m.phase(t, p, n, .liquid)!, m.phase(t, p, n, .vapor)!)
	}
	if root == .vapor {
		return ideal_state(t, p, n, root, []f64{len: n.len})
	}
	nt := total(n)
	mut lp := []f64{len: n.len}
	for i in 0 .. n.len {
		lp[i] = math.log(m.alpha[i]) + m.a - m.b / t + math.log(m.p_ref / p)
		if m.margules != 0.0 {
			other := n[1 - i] / nt
			lp[i] += m.margules * other * other
		}
	}
	return ideal_state(t, p, n, root, lp)
}

// ln_phi_derivs is ln φ's derivatives at a state (thermo.PhaseModel).
pub fn (m Alpha) ln_phi_derivs(st thermo.State) !thermo.LnPhiDerivs {
	nc := st.n.len
	mut dn := []f64{len: nc * nc}
	if st.v < 1e-3 * total(st.n) && m.margules != 0.0 {
		// n·∂(A x₂²)/∂nⱼ for a binary: [−2Ax₂², 2Ax₁x₂; 2Ax₁x₂, −2Ax₁²].
		x1 := st.n[0] / total(st.n)
		x2 := 1.0 - x1
		dn = [-2.0 * m.margules * x2 * x2, 2.0 * m.margules * x1 * x2, 2.0 * m.margules * x1 * x2,
			-2.0 * m.margules * x1 * x1]
	}
	liquid := st.v < 1e-3 * total(st.n)
	return thermo.LnPhiDerivs{
		dt: []f64{len: nc, init: if liquid { m.b / (st.t * st.t) } else { 0.0 }}
		dp: []f64{len: nc, init: if liquid { -1.0 / st.p } else { 0.0 }}
		dn: dn
	}
}

// phase_label is a state's label (thermo.PhaseModel).
pub fn (m Alpha) phase_label(st thermo.State) thermo.PhaseLabel {
	return if st.v < 1e-3 * total(st.n) {
		thermo.PhaseLabel.liquid
	} else {
		thermo.PhaseLabel.vapor
	}
}

// phase_residual is a state's residual properties (thermo.PhaseModel).
pub fn (m Alpha) phase_residual(st thermo.State) thermo.PhaseResidual {
	liquid := st.v < 1e-3 * total(st.n)
	nt := total(st.n)
	return thermo.PhaseResidual{
		h:     if liquid { -thermo.r_gas * m.b * nt } else { 0.0 }
		s:     0.0
		cp:    0.0
		cv:    0.0
		dv_dt: 0.0
		dp_dv: -1.0
	}
}

// ConstK is constant K (the generator's "k"): ln φᵢᴸ = ln Kᵢ, no latent
// heat; the ideal gas's Cp gives every phase its enthalpy.
pub struct ConstK {
pub:
	comps []thermo.Component
	k     []f64
}

// components is the model's components (thermo.PhaseModel).
pub fn (m ConstK) components() []thermo.Component {
	return m.comps
}

// phase is a phase at (T, P, n) on a root (thermo.PhaseModel).
pub fn (m ConstK) phase(t f64, p f64, n []f64, root thermo.Root) !thermo.State {
	if root == .stable {
		return lower(m.phase(t, p, n, .liquid)!, m.phase(t, p, n, .vapor)!)
	}
	lp := if root == .vapor { []f64{len: n.len} } else { m.k.map(math.log(it)) }
	return ideal_state(t, p, n, root, lp)
}

// ln_phi_derivs is ln φ's derivatives at a state (thermo.PhaseModel).
pub fn (m ConstK) ln_phi_derivs(st thermo.State) !thermo.LnPhiDerivs {
	nc := st.n.len
	return thermo.LnPhiDerivs{
		dt: []f64{len: nc}
		dp: []f64{len: nc}
		dn: []f64{len: nc * nc}
	}
}

// phase_label is a state's label (thermo.PhaseModel).
pub fn (m ConstK) phase_label(st thermo.State) thermo.PhaseLabel {
	return if st.v < 1e-3 * total(st.n) {
		thermo.PhaseLabel.liquid
	} else {
		thermo.PhaseLabel.vapor
	}
}

// phase_residual is a state's residual properties (thermo.PhaseModel).
pub fn (m ConstK) phase_residual(_ thermo.State) thermo.PhaseResidual {
	return thermo.PhaseResidual{
		dp_dv: -1.0
	}
}

// Twin is one phase for either root, ln φ = 0: what a cubic gives at a
// stage beyond its critical point, the trivial solution D9 refuses.
pub struct Twin {
pub:
	comps []thermo.Component
}

// components is the model's components (thermo.PhaseModel).
pub fn (m Twin) components() []thermo.Component {
	return m.comps
}

// phase is a phase at (T, P, n) on a root (thermo.PhaseModel).
pub fn (m Twin) phase(t f64, p f64, n []f64, _ thermo.Root) !thermo.State {
	return ideal_state(t, p, n, .vapor, []f64{len: n.len})
}

// ln_phi_derivs is ln φ's derivatives at a state (thermo.PhaseModel).
pub fn (m Twin) ln_phi_derivs(st thermo.State) !thermo.LnPhiDerivs {
	nc := st.n.len
	return thermo.LnPhiDerivs{
		dt: []f64{len: nc}
		dp: []f64{len: nc}
		dn: []f64{len: nc * nc}
	}
}

// phase_label is a state's label (thermo.PhaseModel).
pub fn (m Twin) phase_label(_ thermo.State) thermo.PhaseLabel {
	return .vapor
}

// phase_residual is a state's residual properties (thermo.PhaseModel).
pub fn (m Twin) phase_residual(_ thermo.State) thermo.PhaseResidual {
	return thermo.PhaseResidual{
		dp_dv: -1.0
	}
}

// gases is n ideal gases with a constant Cp, J/(mol·K), and no formation
// enthalpy.
pub fn gases(n int, cp f64) []thermo.IdealGas {
	terms := if cp == 0.0 {
		[]thermo.PowerTerm{}
	} else {
		[thermo.PowerTerm{
			c: cp
			p: 0
		}]
	}
	return []thermo.IdealGas{len: n, init: thermo.IdealGas{
		cp: thermo.Polynomial{
			terms: terms
		}
	}}
}

// BubbleGap is Σ Kᵢxᵢ − 1 at T and 1 bar, for numeric.bisect.
pub struct BubbleGap {
pub:
	fluid thermo.Fluid
	x     []f64
}

// at is Σ Kᵢxᵢ − 1 at T (numeric.Function).
pub fn (b BubbleGap) at(t f64) f64 {
	ls := b.fluid.model.phase(t, 1e5, b.x, .liquid) or { return math.nan() }
	vs := b.fluid.model.phase(t, 1e5, b.x, .vapor) or { return math.nan() }
	mut s := 0.0
	for i in 0 .. b.x.len {
		s += b.x[i] * math.exp(ls.ln_phi[i] - vs.ln_phi[i])
	}
	return s - 1.0
}

fn total(a []f64) f64 {
	mut s := 0.0
	for v in a {
		s += v
	}
	return s
}

// Cmo is a phase model's K values with constant molar overflow, ChemSep's
// "Enthalpy None" (M7 step 13, criterion 4): ln φ the inner model's, but
// each phase's enthalpy a constant a mole, the liquid's −λ and the vapour's
// 0 (with an ideal gas of no Cp, idealised.gases(n, 0)), so that every h̄ᵢ
// is that too and each section's flows are constant. The liquid's ∂ln φᵢ/∂T
// is reported as λ/(RT²) to match its enthalpy, the vapour's as 0: not the
// inner model's, so a column's Jacobian is K's T-dependence only roughly
// (Clausius and Clapeyron's), and Naphtali–Sandholm converges on it more
// slowly, to the same equations' answer.
pub struct Cmo {
pub:
	inner  thermo.PhaseModel
	lambda f64 // J/mol
}

// components is the inner model's (thermo.PhaseModel).
pub fn (m Cmo) components() []thermo.Component {
	return m.inner.components()
}

// phase is the inner model's (thermo.PhaseModel).
pub fn (m Cmo) phase(t f64, p f64, n []f64, root thermo.Root) !thermo.State {
	return m.inner.phase(t, p, n, root)!
}

fn (m Cmo) liquid(st thermo.State) bool {
	return m.inner.phase_label(st) != .vapor
}

// ln_phi_derivs is the inner model's in P and n, and constant molar
// overflow's in T (thermo.PhaseModel).
pub fn (m Cmo) ln_phi_derivs(st thermo.State) !thermo.LnPhiDerivs {
	d := m.inner.ln_phi_derivs(st)!
	dt := if m.liquid(st) { m.lambda / (thermo.r_gas * st.t * st.t) } else { 0.0 }
	return thermo.LnPhiDerivs{
		dt: []f64{len: st.n.len, init: dt}
		dp: d.dp
		dn: d.dn
	}
}

// phase_label is the inner model's (thermo.PhaseModel).
pub fn (m Cmo) phase_label(st thermo.State) thermo.PhaseLabel {
	return m.inner.phase_label(st)
}

// phase_residual is −λ a mole for a liquid, 0 for a vapour
// (thermo.PhaseModel).
pub fn (m Cmo) phase_residual(st thermo.State) thermo.PhaseResidual {
	return thermo.PhaseResidual{
		h:     if m.liquid(st) { -m.lambda * total(st.n) } else { 0.0 }
		s:     0.0
		cp:    0.0
		cv:    0.0
		dv_dt: 0.0
		dp_dv: -1.0
	}
}

// ScaledDeparture is a model with its enthalpy departures scaled by f, its
// ln φ unchanged (M7 step 13): ChemSep's departures take R = 8.3143
// J/(mol·K), which ln φ doesn't depend on, so a cubic's are reflux's times
// 8.3143/R. Each ∂ln φᵢ/∂T is scaled with them, so that the column's h̄ᵢ
// are the scaled ones too.
pub struct ScaledDeparture {
pub:
	inner thermo.PhaseModel
	f     f64
}

// components is the inner model's (thermo.PhaseModel).
pub fn (m ScaledDeparture) components() []thermo.Component {
	return m.inner.components()
}

// phase is the inner model's (thermo.PhaseModel).
pub fn (m ScaledDeparture) phase(t f64, p f64, n []f64, root thermo.Root) !thermo.State {
	return m.inner.phase(t, p, n, root)!
}

// ln_phi_derivs is the inner model's, ∂/∂T scaled by f (thermo.PhaseModel).
pub fn (m ScaledDeparture) ln_phi_derivs(st thermo.State) !thermo.LnPhiDerivs {
	d := m.inner.ln_phi_derivs(st)!
	return thermo.LnPhiDerivs{
		dt: d.dt.map(it * m.f)
		dp: d.dp
		dn: d.dn
	}
}

// phase_label is the inner model's (thermo.PhaseModel).
pub fn (m ScaledDeparture) phase_label(st thermo.State) thermo.PhaseLabel {
	return m.inner.phase_label(st)
}

// phase_residual is the inner model's, its enthalpy and Cp scaled by f
// (thermo.PhaseModel).
pub fn (m ScaledDeparture) phase_residual(st thermo.State) thermo.PhaseResidual {
	r := m.inner.phase_residual(st)
	return thermo.PhaseResidual{
		...r
		h:  r.h * m.f
		cp: r.cp * m.f
	}
}
