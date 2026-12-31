module columns

import math
import numeric
import quantity
import thermo

// Russell's inside-out method (D7; Russell, Comp. Chem. Eng. 7, 1983;
// Seader, Henley and Roper, §10.5), which gives Naphtali–Sandholm a profile
// close to the answer.
//
// The outer loop fits simple models at each stage j, at its T*ⱼ, from the
// phase model:
//
//     ln Kᵢⱼ = ln αᵢⱼ + ln K_b,j,   ln K_b,j = Aⱼ − Bⱼ/T,
//
// K_b Russell's weighted base, wᵢ ∝ yᵢ·∂ln Kᵢ/∂(1/T), whose slope is
// Bⱼ = −Σ wᵢ ∂ln Kᵢ/∂(1/T). Its value cancels between αᵢ and A (each
// simple ln Kᵢ is ln Kᵢ(T*) − B(1/T − 1/T*) whatever it is: a planted
// mistake in it survived), so it's taken as 0 at T*: αᵢ = Kᵢ(T*),
// A = B/T*. And each phase's enthalpy departure from the
// ideal gas, per mole, linear in T: Δh = c + d·(T − T*), d its Cp's
// departure. Each component's ideal-gas enthalpy is linear in T about T*
// too, by its Cp there (as amended in step 5: exactly, it's a quadrature for
// ChemSep's equation 16 at every evaluation, and step 6's test of every
// name took 19.6 s, against 8.0 s so).
//
// The inner loop's unknowns are the stripping factors ln S_b,j = ln(K_b,j
// Vⱼ/Lⱼ) of every stage a vapour leaves, and the logs of every ratio a
// stage's leaving phase is drawn by: the condenser's s, each free draw's
// (D10), and each draw at a rate's, whose rate is then an equation. Given
// them, each component's balances are one tridiagonal system in its liquid
// flows, vᵢⱼ = αᵢⱼS_b,j·lᵢⱼ; each stage's T is its liquid's bubble point in
// the simple model, K_b,j = 1/Σαᵢⱼxᵢⱼ; and the equations are the energy
// balances of the stages without a duty unknown, the specs, and the draws'
// rates. A condenser's or reboiler's duty is its energy balance. The inner
// loop is Newton's method (numeric.newton) on a Jacobian by differences,
// each evaluation being only c tridiagonal solves (D7 as amended in step
// 5: not Broyden's, whose saving in evaluations buys nothing here).
//
// The outer loop fits the models again at the inner loop's answer, until
// they agree with the phase model there: each ln K and each phase's
// departure, over RT, to within tol. Then Naphtali–Sandholm finishes.

// InsideOutParams are the inside-out method's options.
@[params]
pub struct InsideOutParams {
pub:
	// the simple models against the phase model at the inner answer, when
	// Naphtali–Sandholm takes over: 1e-2 cost PR columns 7 or 8 iterations
	// in all, outer and Newton's (3 of them, quadratic), against 11 to 13 at
	// 1e-6, an outer iteration costing a Jacobian's calls to the model
	tol       f64 = 1e-2
	max_outer int = 30
}

// InsideOutError is inside-out not converged: how far it got, and why.
pub struct InsideOutError {
	Error
pub:
	outer  int
	reason string
}

// msg says how far it got, and why.
pub fn (e InsideOutError) msg() string {
	return 'inside-out: ${e.reason} after ${e.outer} outer iterations'
}

// InsideOut is the inside-out method's answer: Naphtali–Sandholm's start.
pub struct InsideOut {
pub:
	x     []f64
	u     []f64
	outer int // outer iterations, each a fit of the simple models
	inner int // inner Newton iterations, in all
	// the simple models' worst disagreement with the phase model at each
	// outer iteration's answer, over the tolerance's measure
	misfit []f64
}

// Simple is the inner loop's models, one set per stage.
struct Simple {
mut:
	tstar    []f64
	ln_alpha [][]f64
	a        []f64
	b        []f64
	cv       []f64 // the vapour's departure, J/mol, at T*
	dv       []f64 // its slope, J/(mol·K)
	cl       []f64 // the liquid's
	dl       []f64
	hig      [][]f64 // each component's ideal-gas enthalpy at T*, J/mol
	cpig     [][]f64 // and its Cp there, J/(mol·K)
}

// Inner is the inner loop's unknowns' layout, and the column it's on.
struct Inner {
	col      &Column
	stripped []int // the stages a vapour leaves, whose ln S_b is an unknown
	sz       []int // each stage's place among the unknowns, or −1
	liq_r    []int // each stage's liquid ratio's place among the unknowns, or −1
	vap_r    []int
	nz       int
	simple   Simple
	// the residuals' layout: each stage's energy balance's row, or −1 for
	// a stage whose duty is an unknown; then the specs; then each rate's
	// row (−1 for a stage drawn otherwise)
	eq_h   []int
	eq_liq []int
	eq_vap []int
	nspec  int
	first  int // the specs' first row
}

// State is a column's flows and Ts from the inner loop's unknowns, as x and
// u, with what the residuals need.
struct InnerState {
mut:
	x  []f64
	u  []f64
	hl []f64 // each stage's liquid's enthalpy as it leaves, W, in the simple model
	hv []f64
	l  []f64 // each stage's L and V
	v  []f64
	ra []f64 // each stage's liquid ratio drawn, U/L (s on a condenser)
	rv []f64
}

fn (col &Column) new_inner(simple Simple) Inner {
	n := col.n
	mut stripped := []int{}
	mut sz := []int{len: n, init: -1}
	mut nz := 0
	for j in 0 .. n {
		if !col.incipient(j) {
			stripped << j
			sz[j] = nz
			nz++
		}
	}
	mut liq_r := []int{len: n, init: -1}
	mut vap_r := []int{len: n, init: -1}
	for j in 0 .. n {
		if col.liq_free[j] >= 0 || col.liq_rate[j] > 0.0 {
			liq_r[j] = nz
			nz++
		}
	}
	for j in 0 .. n {
		if col.vap_free[j] >= 0 || col.vap_rate[j] > 0.0 {
			vap_r[j] = nz
			nz++
		}
	}
	mut eq_h := []int{len: n, init: -1}
	mut row := 0
	for j in 0 .. n {
		_, qcol := col.duty([]f64{len: col.nb}, j)
		if qcol < 0 {
			eq_h[j] = row
			row++
		}
	}
	first := row
	nspec := col.specs.specs.len
	row += nspec
	mut eq_liq := []int{len: n, init: -1}
	mut eq_vap := []int{len: n, init: -1}
	for j in 0 .. n {
		if col.liq_rate[j] > 0.0 {
			eq_liq[j] = row
			row++
		}
	}
	for j in 0 .. n {
		if col.vap_rate[j] > 0.0 {
			eq_vap[j] = row
			row++
		}
	}
	return Inner{
		col:      col
		stripped: stripped
		sz:       sz
		liq_r:    liq_r
		vap_r:    vap_r
		nz:       nz
		simple:   simple
		eq_h:     eq_h
		eq_liq:   eq_liq
		eq_vap:   eq_vap
		nspec:    nspec
		first:    first
	}
}

// fit is the simple models fitted at (x, u), each stage at its own T.
fn (col &Column) fit(x []f64) !Simple {
	n := col.n
	c := col.c
	mut s := Simple{
		tstar:    []f64{len: n}
		ln_alpha: [][]f64{len: n, init: []f64{len: c}}
		a:        []f64{len: n}
		b:        []f64{len: n}
		cv:       []f64{len: n}
		dv:       []f64{len: n}
		cl:       []f64{len: n}
		dl:       []f64{len: n}
		hig:      [][]f64{len: n, init: []f64{len: c}}
		cpig:     [][]f64{len: n, init: []f64{len: c}}
	}
	for j in 0 .. n {
		t := x[col.t_at(j)]
		l := x[col.l_at(j, 0)..col.l_at(j, 0) + c]
		v := x[col.v_at(j, 0)..col.v_at(j, 0) + c]
		hig := col.h_ig(t)
		liq := col.side(j, t, l, .liquid, hig)!
		vap := col.side(j, t, v, .vapor, hig)!
		lt := sum(l)
		vt := sum(v)
		mut lnk := []f64{len: c}
		mut slope := []f64{len: c} // ∂ln K/∂(1/T) = −T²·∂ln K/∂T
		mut num := 0.0
		mut den := 0.0
		for k, i in col.active {
			lnk[k] = liq.st.ln_phi[i] - vap.st.ln_phi[i]
			slope[k] = -t * t * (liq.d.dt[i] - vap.d.dt[i])
			y := v[k] / vt
			num += y * slope[k] * slope[k]
			den += y * slope[k]
		}
		if !(math.abs(den) > 1e-9 * t) {
			return InsideOutError{
				reason: "stage ${j + 1}'s K values don't depend on T, so the simple models can't give its T"
			}
		}
		b := -num / den
		s.tstar[j] = t
		s.b[j] = b
		s.a[j] = b / t
		for k in 0 .. c {
			s.ln_alpha[j][k] = lnk[k]
		}
		mut igv := 0.0
		mut igl := 0.0
		mut cpv := 0.0
		mut cpl := 0.0
		for k, i in col.active {
			igv += v[k] * hig[k]
			igl += l[k] * hig[k]
			cp := col.fluid.ideal[i].cp.cp(t)
			cpv += v[k] * cp
			cpl += l[k] * cp
			s.hig[j][k] = hig[k]
			s.cpig[j][k] = cp
		}
		s.cv[j] = (vap.h - igv) / vt
		s.dv[j] = (vap.cp - cpv) / vt
		s.cl[j] = (liq.h - igl) / lt
		s.dl[j] = (liq.cp - cpl) / lt
	}
	return s
}

// liquid_h is a liquid's enthalpy at T in stage j's simple model, W.
fn (inn &Inner) liquid_h(j int, t f64, l []f64) f64 {
	return simple_h(inn.simple, j, t, l, inn.simple.cl[j], inn.simple.dl[j])
}

fn (inn &Inner) vapour_h(j int, t f64, v []f64) f64 {
	return simple_h(inn.simple, j, t, v, inn.simple.cv[j], inn.simple.dv[j])
}

// simple_h is a phase's enthalpy at T in stage j's simple model, its
// departure c + d·(T − T*), W.
fn simple_h(s Simple, j int, t f64, flows []f64, c f64, d f64) f64 {
	dt := t - s.tstar[j]
	mut h := 0.0
	for k in 0 .. flows.len {
		h += flows[k] * (s.hig[j][k] + s.cpig[j][k] * dt)
	}
	return h + sum(flows) * (c + d * dt)
}

// state is the column's flows and Ts at the inner unknowns z, with the
// duties left at 0.
fn (inn &Inner) state(z []f64) !InnerState {
	col := inn.col
	n := col.n
	c := col.c
	s := inn.simple
	mut ra := []f64{len: n}
	mut rv := []f64{len: n}
	for j in 0 .. n {
		ra[j] = if inn.liq_r[j] >= 0 { math.exp(z[inn.liq_r[j]]) } else { col.liq_s[j] }
		rv[j] = if inn.vap_r[j] >= 0 { math.exp(z[inn.vap_r[j]]) } else { col.vap_s[j] }
	}
	mut x := []f64{len: col.nvar}
	mut sk := []f64{len: n}
	mut diag := []f64{len: n}
	mut rhs := []f64{len: n}
	mut l := []f64{len: n}
	for k in 0 .. c {
		for j in 0 .. n {
			sk[j] = if inn.sz[j] >= 0 { math.exp(s.ln_alpha[j][k] + z[inn.sz[j]]) } else { 0.0 }
		}
		// −l(j−1) + (aⱼ + bⱼSⱼ)lⱼ − Sⱼ₊₁lⱼ₊₁ = fⱼ, by Thomas.
		for j in 0 .. n {
			diag[j] = 1.0 + ra[j] + (1.0 + rv[j]) * sk[j]
			rhs[j] = col.feed[j][k]
		}
		for j in 1 .. n {
			m := -1.0 / diag[j - 1]
			diag[j] -= m * -sk[j]
			rhs[j] -= m * rhs[j - 1]
		}
		l[n - 1] = rhs[n - 1] / diag[n - 1]
		for j := n - 2; j >= 0; j-- {
			l[j] = (rhs[j] + sk[j + 1] * l[j + 1]) / diag[j]
		}
		for j in 0 .. n {
			if !(l[j] > 0.0) || !math.is_finite(l[j]) {
				return InsideOutError{
					reason: "stage ${j + 1}'s liquid flow of component ${col.active[k]} is ${quantity.said(l[j], .molar_flow)}"
				}
			}
			x[col.l_at(j, k)] = l[j]
			x[col.v_at(j, k)] = sk[j] * l[j]
		}
	}
	mut lt := []f64{len: n}
	mut vt := []f64{len: n}
	mut hl := []f64{len: n}
	mut hv := []f64{len: n}
	for j in 0 .. n {
		lj := x[col.l_at(j, 0)..col.l_at(j, 0) + c].clone()
		lt[j] = sum(lj)
		mut sax := 0.0
		for k in 0 .. c {
			sax += math.exp(s.ln_alpha[j][k]) * lj[k] / lt[j]
		}
		// T at the liquid's bubble point: K_b = 1/Σαx.
		den := s.a[j] + math.log(sax)
		t := s.b[j] / den
		if !(den > 0.0) || !(t > 0.0) || !math.is_finite(t) {
			return error("stage ${j + 1}'s bubble point in the simple model has no T (ln K_b = ${-math.log(sax)})")
		}
		x[col.t_at(j)] = t
		if col.incipient(j) {
			// The incipient vapour, scaled to the reflux (V₀ = L₀).
			for k in 0 .. c {
				x[col.v_at(j, k)] = lt[j] * math.exp(s.ln_alpha[j][k]) * lj[k] / lt[j] / sax
			}
		}
		vj := x[col.v_at(j, 0)..col.v_at(j, 0) + c].clone()
		vt[j] = sum(vj)
		tout := if j == 0 { col.t_out(x) } else { t }
		hl[j] = inn.liquid_h(j, tout, lj)
		hv[j] = inn.vapour_h(j, t, vj)
	}
	mut u := []f64{len: col.nb}
	for j in 0 .. n {
		if col.liq_free[j] >= 0 {
			u[col.liq_free[j]] = ra[j]
		}
		if col.vap_free[j] >= 0 {
			u[col.vap_free[j]] = rv[j]
		}
	}
	return InnerState{
		x:  x
		u:  u
		hl: hl
		hv: hv
		l:  lt
		v:  vt
		ra: ra
		rv: rv
	}
}

// residuals is the inner loop's equations at z, with the duties set in
// the state's u from their energy balances. An energy balance is over
// href times the flows through its stage over the feeds' (1 at least), as
// Naphtali–Sandholm's convergence test takes it (row_scales): near total
// reflux those flows are 5e4 times the feeds', and an unscaled row's
// rounding stalled the inner loop at 3e-7. A spec's row is over its scale
// alone: its terms would have to pass 1e6 of it to stall the inner loop's
// 1e-10 (R = 1e5's round at 1e-11).
fn (inn &Inner) residuals(z []f64, mut f []f64) !InnerState {
	col := inn.col
	n := col.n
	mut st := inn.state(z)!
	for j in 0 .. n {
		mut h := (1.0 + st.ra[j]) * st.hl[j] - col.feed_h[j] - col.heat[j]
		if !col.incipient(j) {
			h += (1.0 + st.rv[j]) * st.hv[j]
		}
		if j > 0 {
			h -= st.hl[j - 1]
		}
		if j < n - 1 {
			h -= st.hv[j + 1]
		}
		if inn.eq_h[j] >= 0 {
			mut through := sum(col.feed[j]) + (1.0 + st.ra[j]) * st.l[j] + (1.0 + st.rv[j]) * st.v[j]
			if j > 0 {
				through += st.l[j - 1]
			}
			if j < n - 1 {
				through += st.v[j + 1]
			}
			f[inn.eq_h[j]] = h / (col.href * math.max(1.0, through / col.fref))
		} else {
			_, qcol := col.duty(st.u, j)
			st.u[qcol] = h
		}
	}
	mut nc := [][]f64{}
	mut nd := [][]f64{}
	g := col.spec_rows(st.x, st.u, false, mut nc, mut nd, 0)
	for k in 0 .. inn.nspec {
		f[inn.first + k] = g[k]
	}
	for j in 0 .. n {
		if inn.eq_liq[j] >= 0 {
			f[inn.eq_liq[j]] = (st.ra[j] * st.l[j] - col.liq_rate[j]) / col.fref
		}
		if inn.eq_vap[j] >= 0 {
			f[inn.eq_vap[j]] = (st.rv[j] * st.v[j] - col.vap_rate[j]) / col.fref
		}
	}
	return st
}

// InnerSystem is the inner loop's equations for numeric.newton, their
// Jacobian by forward differences in the logs.
struct InnerSystem {
	inn &Inner
}

fn (s InnerSystem) eval(z []f64, mut f []f64, mut jac []f64) ! {
	s.inn.residuals(z, mut f)!
	m := z.len
	mut zp := z.clone()
	mut fp := []f64{len: m}
	for q in 0 .. m {
		h := 1e-7 * math.max(1.0, math.abs(z[q]))
		zp[q] = z[q] + h
		s.inn.residuals(zp, mut fp)!
		for r in 0 .. m {
			jac[r * m + q] = (fp[r] - f[r]) / h
		}
		zp[q] = z[q]
	}
}

// unknowns is the inner loop's unknowns at the column state (x, u), in the
// simple models s: each ln S_b from its stage's flows and K_b at its T, and
// each ratio's log.
fn (inn &Inner) unknowns(x []f64, u []f64) []f64 {
	col := inn.col
	s := inn.simple
	mut z := []f64{len: inn.nz}
	for j in 0 .. col.n {
		mut lt := 0.0
		mut vt := 0.0
		for k in 0 .. col.c {
			lt += x[col.l_at(j, k)]
			vt += x[col.v_at(j, k)]
		}
		if inn.sz[j] >= 0 {
			lnkb := s.a[j] - s.b[j] / x[col.t_at(j)]
			z[inn.sz[j]] = lnkb + math.log(vt / lt)
		}
		if inn.liq_r[j] >= 0 {
			z[inn.liq_r[j]] = math.log(if col.liq_free[j] >= 0 {
				u[col.liq_free[j]]
			} else {
				col.liq_rate[j] / lt
			})
		}
		if inn.vap_r[j] >= 0 {
			z[inn.vap_r[j]] = math.log(if col.vap_free[j] >= 0 {
				u[col.vap_free[j]]
			} else {
				col.vap_rate[j] / vt
			})
		}
	}
	return z
}

// misfit is the simple models s's worst disagreement with the phase model
// at (x), whose own fit there is t_fit (at T* = T): each ln K, and each
// phase's molar enthalpy over RT, at its stage's T and composition.
fn (col &Column) misfit(s Simple, t_fit Simple, x []f64) f64 {
	mut worst := 0.0
	c := col.c
	for j in 0 .. col.n {
		t := x[col.t_at(j)]
		lnkb := s.a[j] - s.b[j] / t
		lnkb2 := t_fit.a[j] - t_fit.b[j] / t
		for k in 0 .. c {
			worst = math.max(worst, math.abs(s.ln_alpha[j][k] + lnkb - t_fit.ln_alpha[j][k] - lnkb2))
		}
		rt := thermo.r_gas * t
		l := x[col.l_at(j, 0)..col.l_at(j, 0) + c]
		v := x[col.v_at(j, 0)..col.v_at(j, 0) + c]
		hl := simple_h(s, j, t, l, s.cl[j], s.dl[j]) - simple_h(t_fit, j, t, l, t_fit.cl[j], t_fit.dl[j])
		hv := simple_h(s, j, t, v, s.cv[j], s.dv[j]) - simple_h(t_fit, j, t, v, t_fit.cv[j], t_fit.dv[j])
		worst = math.max(worst, math.abs(hl) / (sum(l) * rt))
		worst = math.max(worst, math.abs(hv) / (sum(v) * rt))
	}
	return worst
}

// inside_out runs Russell's method from (x0, u0), D8's start, and returns
// a profile for Naphtali–Sandholm.
pub fn (col &Column) inside_out(x0 []f64, u0 []f64, params InsideOutParams) !InsideOut {
	mut simple := col.fit(x0)!
	mut x := x0.clone()
	mut u := u0.clone()
	mut inner := 0
	mut misfits := []f64{}
	for outer in 1 .. params.max_outer + 1 {
		inn := col.new_inner(simple)
		z0 := inn.unknowns(x, u)
		sol := numeric.newton(InnerSystem{ inn: &inn }, z0, ftol: 1e-10, max_iter: 100) or {
			return InsideOutError{
				outer:  outer
				reason: 'the inner loop: ${err.msg()}'
			}
		}
		inner += sol.iterations
		mut f := []f64{len: inn.nz}
		st := inn.residuals(sol.x, mut f)!
		x = st.x.clone()
		u = st.u.clone()
		refit := col.fit(x) or {
			return InsideOutError{
				outer:  outer
				reason: "the phase model at the inner loop's answer: ${err.msg()}"
			}
		}
		m := col.misfit(simple, refit, x)
		misfits << m
		if m <= params.tol {
			return InsideOut{
				x:      x
				u:      u
				outer:  outer
				inner:  inner
				misfit: misfits
			}
		}
		simple = refit
	}
	return InsideOutError{
		outer:  params.max_outer
		reason: 'the simple models still disagree with the phase model by ${misfits.last():.2e}'
	}
}

// Method is which solver a column uses (D7): auto is inside-out, then
// Naphtali–Sandholm from its profile, falling back to Naphtali–Sandholm from
// D8's start; the others force one, for comparisons. The answer is always
// Naphtali–Sandholm's, checked (D9).
pub enum Method {
	auto
	newton
	inside_out
}

// SolveParams are a column solve's options.
@[params]
pub struct SolveParams {
pub:
	method     Method = .auto
	newton     NewtonParams
	inside_out InsideOutParams
	start      StartKind = .products // D8's start the strategy begins from
	// second_start lets the strategy, where everything from its start fails,
	// try again from the other start (D7 as amended in step 12).
	second_start bool = true
}

// solve solves the column by D7's strategy from D8's start. One with efficiencies
// starts from its answer with perfect trays (continuation.v).
pub fn (col &Column) solve(params SolveParams) !Solution {
	if col.imperfect() && params.method != .newton {
		return col.from_perfect_trays(params)
	}
	return col.solve_from(params.start, params) or {
		first := err
		ends := int(col.config.condenser != .none) + int(col.config.reboiler != .none)
		if params.method != .auto || !params.second_start || ends == 0 {
			return first
		}
		if ends == 1 {
			return col.from_an_easier_spec(params) or {
				if first is SolveError {
					e := first as SolveError
					return SolveError{
						...e
						reason: '${e.reason}; and ${err.msg()}'
					}
				}
				return first
			}
		}
		other := if params.start == .products { StartKind.linear_t } else { StartKind.products }
		sol := col.solve_from(other, SolveParams{
			...params
			start:        other
			second_start: false
		}) or { return first }
		return Solution{
			...sol
			method:   '${sol.method}, from the ${other} start'
			fallback: 'from the ${params.start} start: ${first.msg()}'
		}
	}
}

// solve_from is D7's strategy from D8's start of the kind given.
fn (col &Column) solve_from(kind StartKind, params SolveParams) !Solution {
	x0, u0 := col.start_as(kind)!
	if params.method == .newton {
		return col.newton(x0, u0, params.newton)!
	}
	io := col.inside_out(x0, u0, params.inside_out) or {
		if params.method == .inside_out {
			return err
		}
		return col.from_start_or_fewer(x0, u0, params, err.msg())
	}
	sol := col.newton(io.x, io.u, params.newton) or {
		if params.method == .inside_out {
			return err
		}
		return col.from_start_or_fewer(x0, u0, params, 'Naphtali–Sandholm from its profile: ${err.msg()}')
	}
	return Solution{
		...sol
		method: 'inside-out, then Naphtali–Sandholm'
		outer:  io.outer
		inner:  io.inner
	}
}

// from_start_or_fewer is Naphtali–Sandholm from D8's start, after
// inside-out failed for the reason given, and where that fails too, from
// the answer of fewer stages (continuation.v).
fn (col &Column) from_start_or_fewer(x0 []f64, u0 []f64, params SolveParams, why string) !Solution {
	return col.from_start(x0, u0, params.newton, why) or {
		first := err
		sol := col.from_fewer_stages(params) or {
			if first is SolveError {
				e := first as SolveError
				return SolveError{
					...e
					reason: '${e.reason}; and from fewer stages: ${err.msg()}'
				}
			}
			return first
		}
		return Solution{
			...sol
			fallback: "${why}; Naphtali–Sandholm from D8's start: ${first.msg()}"
		}
	}
}

// from_start is Naphtali–Sandholm from D8's start, after inside-out failed
// for the reason given.
fn (col &Column) from_start(x0 []f64, u0 []f64, params NewtonParams, why string) !Solution {
	sol := col.newton(x0, u0, params) or {
		if err is SolveError {
			e := err as SolveError
			return SolveError{
				method:    e.method
				iteration: e.iteration
				residual:  e.residual
				stage:     e.stage
				row:       e.row
				reason:    '${e.reason} (inside-out first: ${why})'
			}
		}
		return err
	}
	return Solution{
		...sol
		fallback: why
	}
}
