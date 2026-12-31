module columns

import flash
import math
import quantity
import thermo

// D9's check: a column answer is returned only once this passes, from
// scratch, not through the solver's residuals: every stage's balances and
// equilibrium from the phase model called afresh, every spec met, every
// stage's two phases distinct and its liquid stable. A tray with an efficiency is
// checked for that in equilibrium's place: its vapour as far as it says from the one
// rising to it towards the one in equilibrium with its liquid (M16's D12).

// check_tol is D9's: balances, ln f and specs to 1e-10 of their scales.
pub const check_tol = 1e-10

// alike is how near each other's mole fractions two liquids are one: Newton's trivial
// answer has them equal to its tolerance, and a tie line this short is within 1e-10 K or
// so of the point where the two mix, since its length goes as the root of the distance.
const alike = 1e-6

// CheckError is an answer refused by the check: what, and where.
pub struct CheckError {
	Error
pub:
	stage  int // 1-based; 0 for the whole column
	reason string
}

// msg says where and why.
pub fn (e CheckError) msg() string {
	return if e.stage == 0 { 'the column: ${e.reason}' } else { 'stage ${e.stage}: ${e.reason}' }
}

fn refused(stage int, reason string) IError {
	return CheckError{
		stage:  stage
		reason: reason
	}
}

// Product is a stream leaving the column: the state of its stage's phase.
pub struct Product {
pub:
	name  string // distillate, vapour, overhead, bottoms, or a draw's
	stage int    // 1-based
	phase Phase
	flows []f64 // mol/s, each of the fluid's components
	t     f64
	p     f64
}

// Checked is how close a checked answer came to each limit.
pub struct Checked {
pub:
	balance f64 // the worst stage's component balance, over the flows through it
	column  f64 // the column's, over its feeds
	energy  f64 // the worst energy balance, over the enthalpy through the stage
	// the worst |ln fᵢⱽ − ln fᵢᴸ|, over its rounding where a flow is denormal
	// (log_rounding); on a tray with an efficiency, |ln yᵢ − ln(ηKᵢxᵢ + (1 − η)yᵢ,ⱼ₊₁)|
	lnf  f64
	spec f64 // the worst spec, over its scale
	// the duties as results, W: the condenser's and the reboiler's, 0
	// without one
	condenser_duty f64
	reboiler_duty  f64
}

// Through is a stage's flows in and out, each active component's, its
// liquid and vapour draws, and their enthalpies, worked out afresh.
struct Through {
	inflow  []f64
	outflow []f64
	h_in    f64 // W
	h_out   f64
	h_abs   f64 // Σ|H| of every stream in and out, the energy balance's scale
}

// draws is stage j's liquid and vapour draws, mol/s: the liquid distillate
// for a total or mixed condenser.
fn (col &Column) draws(x []f64, bu []f64, j int) (f64, f64) {
	mut l := 0.0
	mut v := 0.0
	for k in 0 .. col.c {
		l += x[col.l_at(j, k)]
		v += x[col.v_at(j, k)]
	}
	u := if col.liq_free[j] >= 0 {
		bu[col.liq_free[j]] * l
	} else if col.liq_rate[j] > 0.0 {
		col.liq_rate[j]
	} else {
		col.liq_s[j] * l
	}
	w := if col.vap_free[j] >= 0 {
		bu[col.vap_free[j]] * v
	} else if col.vap_rate[j] > 0.0 {
		col.vap_rate[j]
	} else {
		col.vap_s[j] * v
	}
	return u, w
}

// products is each stream leaving the column at (x, u).
pub fn (col &Column) products(x []f64, u []f64) []Product {
	mut out := []Product{}
	for d in col.product_defs() {
		mut flows := []f64{len: col.nc}
		for k, i in col.active {
			v, _ := col.product_flow(x, u, d, k)
			flows[i] = v
		}
		liquid := d.kind in [.liquid_distillate, .bottoms, .liquid_draw]
		t := if d.kind == .liquid_distillate { col.t_out(x) } else { x[col.t_at(d.stage)] }
		out << Product{
			name:  d.name
			stage: d.stage + 1
			phase: if liquid { Phase.liquid } else { Phase.vapour }
			flows: flows
			t:     t
			p:     col.p[d.stage]
		}
	}
	return out
}

// t_out is the T of the liquid leaving the top stage: a total condenser's
// subcooled reflux and distillate, or the stage's own.
fn (col &Column) t_out(x []f64) f64 {
	if col.config.condenser == .total {
		if col.config.subcool_t != 0.0 {
			return col.config.subcool_t
		}
		return x[col.t_at(0)] - col.config.subcool_margin
	}
	return x[col.t_at(0)]
}

// enthalpy is a phase's total enthalpy at T, from the model called afresh.
fn (col &Column) enthalpy(j int, t f64, flows []f64, root thermo.Root) !f64 {
	st := col.fluid.model.phase(t, col.p[j], col.full(flows), root)!
	return col.fluid.props(st).h
}

fn (col &Column) through(x []f64, bu []f64, j int) !Through {
	c := col.c
	n := col.n
	l := x[col.l_at(j, 0)..col.l_at(j, 0) + c]
	v := x[col.v_at(j, 0)..col.v_at(j, 0) + c]
	lt := sum(l)
	vt := sum(v)
	t := x[col.t_at(j)]
	u, w := col.draws(x, bu, j)
	mut inflow := col.feed[j].clone()
	mut outflow := []f64{len: c}
	tl := if j == 0 { col.t_out(x) } else { t }
	h_l := col.enthalpy(j, tl, l, .liquid)!
	mut h_in := col.feed_h[j]
	mut h_out := h_l * (1.0 + u / lt)
	mut h_abs := math.abs(col.feed_h[j]) + math.abs(h_out)
	for k in 0 .. c {
		outflow[k] = l[k] * (1.0 + u / lt)
	}
	if !col.incipient(j) {
		h_v := col.enthalpy(j, t, v, col.config.up)!
		h_out += h_v * (1.0 + w / vt)
		h_abs += math.abs(h_v * (1.0 + w / vt))
		for k in 0 .. c {
			outflow[k] += v[k] * (1.0 + w / vt)
		}
	}
	if j > 0 {
		lp := x[col.l_at(j - 1, 0)..col.l_at(j - 1, 0) + c]
		tp := if j - 1 == 0 { col.t_out(x) } else { x[col.t_at(j - 1)] }
		h := col.enthalpy(j - 1, tp, lp, .liquid)!
		h_in += h
		h_abs += math.abs(h)
		for k in 0 .. c {
			inflow[k] += lp[k]
		}
	}
	if j < n - 1 {
		vn := x[col.v_at(j + 1, 0)..col.v_at(j + 1, 0) + c]
		h := col.enthalpy(j + 1, x[col.t_at(j + 1)], vn, col.config.up)!
		h_in += h
		h_abs += math.abs(h)
		for k in 0 .. c {
			inflow[k] += vn[k]
		}
	}
	return Through{
		inflow:  inflow
		outflow: outflow
		h_in:    h_in
		h_out:   h_out
		h_abs:   h_abs
	}
}

// second_liquid is whether any trial phase that proves stage j's liquid unstable is a
// liquid.
fn (col &Column) second_liquid(j int, t f64, s flash.Stability) bool {
	m := col.fluid.model
	for tr in s.trials {
		if tr.trivial || tr.tm >= -flash.StabilityParams{}.tol {
			continue
		}
		st := m.phase(t, col.p[j], tr.w, .stable) or { continue }
		if m.phase_label(st) == .liquid {
			return true
		}
	}
	return false
}

// check is D9's check of a column answer (x, u). It returns how close each
// test came, or a CheckError naming the first stage that fails, and why.
pub fn (col &Column) check(x []f64, u []f64) !Checked {
	if x.len != col.nvar || u.len != col.nb {
		return refused(0, 'a column state has ${col.nvar} variables and ${col.nb} in the border, not ${x.len} and ${u.len}')
	}
	for j in 0 .. col.n {
		for q in col.offsets[j] .. col.offsets[j] + col.sizes[j] {
			if !(x[q] > 0.0) || !math.is_finite(x[q]) {
				return refused(j + 1, 'a variable is ${x[q]}')
			}
		}
	}
	for v in u {
		if !math.is_finite(v) {
			return refused(0, 'a border unknown is ${v}')
		}
	}
	for r in col.ratios {
		if !(u[r] > 0.0) {
			return refused(0, "a ratio in the border (s, or a draw's) is ${u[r]}")
		}
	}
	c := col.c
	n := col.n
	rising, falling := col.phases()
	mut balance := 0.0
	mut energy := 0.0
	mut lnf := 0.0
	for j in 0 .. n {
		th := col.through(x, u, j) or { return refused(j + 1, err.msg()) }
		// The component balances, over the flows through the stage.
		total := sum(th.inflow)
		for k in 0 .. c {
			e := math.abs(th.inflow[k] - th.outflow[k]) / total
			if !(e <= check_tol) {
				return refused(j + 1, "component ${col.active[k]}'s balance is out by ${e:.2e} of the flows through the stage")
			}
			balance = math.max(balance, e)
		}
		// The energy balance, with the answer's duty on the condenser and
		// the reboiler.
		held := col.config.held
		duty, _ := col.duty(u, j)
		e := if held > 0.0 {
			// Its T is what's held, and its heat whatever that takes.
			math.abs(x[col.t_at(j)] / held - 1.0)
		} else {
			math.abs(th.h_out - th.h_in - col.heat[j] - duty) / th.h_abs
		}
		if !(e <= check_tol) {
			return refused(j + 1, if held > 0.0 {
				"it's at ${quantity.said(x[col.t_at(j)], .temperature)}, and not the ${quantity.said(held, .temperature)} it's held at"
			} else {
				'the energy balance is out by ${e:.2e} of the enthalpy through the stage'
			})
		}
		energy = math.max(energy, e)
		// Equilibrium, from the phase model afresh.
		l := x[col.l_at(j, 0)..col.l_at(j, 0) + c]
		v := x[col.v_at(j, 0)..col.v_at(j, 0) + c]
		t := x[col.t_at(j)]
		ls := col.fluid.model.phase(t, col.p[j], col.full(l), .liquid) or {
			return refused(j + 1, 'no ${falling} phase: ${err.msg()}')
		}
		vs := col.fluid.model.phase(t, col.p[j], col.full(v), col.config.up) or {
			return refused(j + 1, 'no ${rising} phase: ${err.msg()}')
		}
		lt := sum(l)
		vt := sum(v)
		mut apart := 0.0
		eta := col.eff[j]
		below := if j == n - 1 { col.rises } else { x[col.v_at(j + 1, 0)..col.v_at(j + 1, 0) + c] }
		vb := sum(below)
		for k, i in col.active {
			ef := if eta < 1.0 {
				kx := l[k] / lt * math.exp(ls.ln_phi[i] - vs.ln_phi[i])
				math.abs(math.log(v[k] / vt / (eta * kx + (1.0 - eta) * below[k] / vb)))
			} else {
				math.abs(math.log(v[k] / vt) + vs.ln_phi[i] - math.log(l[k] / lt) - ls.ln_phi[i])
			}
			if !(ef <= check_tol * log_rounding(v[k], l[k])) {
				if eta < 1.0 {
					return refused(j + 1, "component ${i}'s vapour isn't what an efficiency of ${quantity.said(eta, .fraction)} gives, by ${ef:.2e} in its log")
				}
				return refused(j + 1, "component ${i}'s ln f differs between the phases by ${ef:.2e}")
			}
			lnf = math.max(lnf, ef / log_rounding(v[k], l[k]))
			apart = math.max(apart, math.abs(v[k] / vt - l[k] / lt))
		}
		// The two phases distinct: not one phase twice, as near a critical
		// point a trivial solution has it.
		if col.config.up != .vapor && apart <= alike {
			return refused(j + 1, 'its extract and raffinate are the same liquid')
		}
		vv := vs.v / vt
		vl := ls.v / lt
		if apart <= 1e-8 && math.abs(vv - vl) <= 1e-8 * vl {
			return refused(j + 1, 'its vapour and liquid are one phase (the same composition and molar volume): a trivial solution')
		}
	}
	// The column's balance, over its feeds.
	mut out := []f64{len: col.nc}
	for prod in col.products(x, u) {
		for i in 0 .. col.nc {
			out[i] += prod.flows[i]
		}
	}
	mut column := 0.0
	for k, i in col.active {
		mut fed := 0.0
		for j in 0 .. n {
			fed += col.feed[j][k]
		}
		e := math.abs(fed - out[i]) / col.fref
		if !(e <= check_tol) {
			return refused(0, "component ${i}'s balance is out by ${e:.2e} of the feeds")
		}
		column = math.max(column, e)
	}
	// The specs, each by its tree from the answer.
	mut spec := 0.0
	sides := col.spec_values(x, u) or { return refused(0, 'a spec has no value: ${err.msg()}') }
	for k, s in col.specs.specs {
		l, r := sides[k][0], sides[k][1]
		e := math.abs(l - r) / math.max(s.scale, math.abs(r))
		if !(e <= check_tol) {
			return refused(0, 'spec ${k + 1}, "${s.text}", is out by ${e:.2e} of its scale: ${l} against ${r}')
		}
		spec = math.max(spec, e)
	}
	// Each liquid stable, by the tangent-plane test (M3's).
	for j in 0 .. n {
		l := x[col.l_at(j, 0)..col.l_at(j, 0) + c]
		lt := sum(l)
		st := flash.stability(col.fluid.model, x[col.t_at(j)], col.p[j], col.full(l.map(it / lt))) or {
			return refused(j + 1, "its ${falling}'s stability can't be tested: ${err.msg()}")
		}
		if !st.stable && col.config.up != .vapor {
			return refused(j + 1, if col.second_liquid(j, x[col.t_at(j)], st) {
				'its liquids would come to three, or to two others'
			} else {
				'it would boil at ${quantity.said(x[col.t_at(j)], .temperature)} and ${quantity.said(col.p[j], .pressure)}'
			})
		}
		// The liquid on a tray is at its bubble point by the K values of the vapour it
		// leaves, not of the one it would be in equilibrium with, so it may lie a little
		// past the bubble point that one gives: a vapour that would form there is no fault.
		if !st.stable && (col.eff[j] == 1.0 || col.second_liquid(j, x[col.t_at(j)], st)) {
			return refused(j + 1, "its liquid would split into two: a two-phase stage can't hold it (three-phase columns come later)")
		}
	}
	qc, _ := col.duty(u, 0)
	qr, _ := col.duty(u, n - 1)
	return Checked{
		balance:        balance
		column:         column
		energy:         energy
		lnf:            lnf
		spec:           spec
		condenser_duty: qc
		reboiler_duty:  qr
	}
}
