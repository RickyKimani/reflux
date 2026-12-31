module columns

import flowsheet
import math
import thermo

// A column as a flowsheet's unit (D14): its feeds are its inlets, each on
// its stage; its products leave by its outlet ports, each the state of its
// stage's phase (criterion 2); its condenser's and reboiler's duties, and
// its heaters', are its energy streams. A shortcut column (D4) is a unit
// too.

// ColumnUnit is a column in a flowsheet: its configuration as the file
// gives it, each feed's stage by its inlet port, whose stream gives it its
// flows and enthalpy.
pub struct ColumnUnit {
pub:
	name   string
	config Config // its feeds' flows and enthalpies unset
	method Method
}

// inlet_ports are its feeds, in the order the file gives them.
pub fn (u ColumnUnit) inlet_ports() []string {
	return u.config.feeds.map(it.name)
}

// outlet_ports are its products: the top's, each draw's, the bottoms.
pub fn (u ColumnUnit) outlet_ports() []string {
	return products_of(u.config).map(it.name)
}

// energy_ports are its duties, condenser and reboiler, and its heaters'
// (flowsheet.Energies).
pub fn (u ColumnUnit) energy_ports() []string {
	mut out := []string{}
	if u.config.condenser != .none {
		out << 'condenser'
	}
	if u.config.reboiler != .none {
		out << 'reboiler'
	}
	for h in u.config.heaters {
		out << h.name
	}
	return out
}

// column is the column with its inlets as its feeds.
fn (u ColumnUnit) column(fl thermo.Fluid, inlets []flowsheet.Stream) !Column {
	if inlets.len != u.config.feeds.len {
		return u.refused('got ${inlets.len} inlets for ${u.config.feeds.len} feeds')
	}
	mut feeds := []Feed{cap: inlets.len}
	for k, f in u.config.feeds {
		s := inlets[k]
		feeds << Feed{
			name:  f.name
			stage: f.stage
			flows: s.flows
			h:     s.h * s.total()
			p:     s.p
		}
	}
	return new_column(fl, Config{
		...u.config
		feeds: feeds
	}) or { return u.refused(err.msg()) }
}

// calculate solves the column by D7's strategy.
pub fn (u ColumnUnit) calculate(fl thermo.Fluid, inlets []flowsheet.Stream) !flowsheet.Outcome {
	col := u.column(fl, inlets)!
	sol := col.solve(method: u.method) or { return u.failed(err) }
	return u.outcome(col, sol)
}

// calculate_from starts Naphtali–Sandholm from the last point's answer
// (flowsheet.Warm, M8's D6), where the column has the same variables; and
// where it fails from there, solves as calculate does.
pub fn (u ColumnUnit) calculate_from(fl thermo.Fluid, inlets []flowsheet.Stream, last flowsheet.UnitResult) !flowsheet.Outcome {
	col := u.column(fl, inlets)!
	if c := last.column {
		if u.method != .inside_out && c.x.len == col.nvar && c.u.len == col.nb {
			if sol := col.newton(c.x, c.u) {
				return u.outcome(col, Solution{
					...sol
					method: 'Naphtali–Sandholm, from the last answer'
				})
			}
		}
	}
	sol := col.solve(method: u.method) or { return u.failed(err) }
	return u.outcome(col, sol)
}

// resume starts a column in a recycle from its answer in the pass before
// (flowsheet.Resumes), as calculate_from does from a neighbouring point's.
pub fn (u ColumnUnit) resume(fl thermo.Fluid, inlets []flowsheet.Stream, last flowsheet.UnitResult) !flowsheet.Outcome {
	return u.calculate_from(fl, inlets, last)
}

// outcome is a solved column's products, duties and report.
fn (u ColumnUnit) outcome(col Column, sol Solution) !flowsheet.Outcome {
	fl := col.fluid
	mut outlets := []flowsheet.Stream{cap: sol.products.len}
	for q, d in col.product_defs() {
		p := sol.products[q]
		total := sum(p.flows)
		z := p.flows.map(it / total)
		root := if p.phase == .liquid { thermo.Root.liquid } else { thermo.Root.vapor }
		st := fl.model.phase(p.t, p.p, z, root) or { return u.failed(err) }
		if u.settles(col, d) {
			// The vapour a tray lets go short of equilibrium may be colder than its dew
			// point. As a stream it's what its flows, P and enthalpy make it, as
			// every stream is: a little warmer, with a little of it liquid. One the
			// flash can't take, a gas with nothing to dissolve in, is all vapour.
			if s := flowsheet.feed_ph(fl, p.flows, p.p, fl.props(st).h) {
				outlets << s
				continue
			}
		}
		outlets << flowsheet.phase_stream(fl, p.flows, st)
	}
	mut energy := []flowsheet.EnergyStream{}
	if col.qc >= 0 {
		energy << flowsheet.EnergyStream{'condenser', sol.u[col.qc]}
	}
	if col.qr >= 0 {
		energy << flowsheet.EnergyStream{'reboiler', sol.u[col.qr]}
	}
	for h in col.config.heaters {
		energy << flowsheet.EnergyStream{h.name, h.duty}
	}
	return flowsheet.Outcome{
		outlets:  outlets
		energy:   energy
		warnings: col.warnings
		column:   u.result(col, sol)!
	}
}

// settles is whether a product is the vapour of a tray with an efficiency, which needn't
// be at equilibrium with itself.
fn (u ColumnUnit) settles(col &Column, d ProductDef) bool {
	return d.kind in [.vapour_top, .vapour_draw] && col.eff[d.stage] < 1.0
}

// leaving_vapour is the vapour leaving stage j as it is, one mole of it.
fn (col &Column) leaving_vapour(x []f64, j int) !thermo.State {
	v := x[col.v_at(j, 0)..col.v_at(j, 0) + col.c]
	total := sum(v)
	return col.fluid.model.phase(x[col.t_at(j)], col.p[j], col.full(v.map(it / total)), .vapor)!
}

// result is the column's answer as the flowsheet reports it.
fn (u ColumnUnit) result(col Column, sol Solution) !flowsheet.ColumnResult {
	fl := col.fluid
	x := sol.x
	mut stages := []flowsheet.StageResult{cap: col.n}
	for j in 0 .. col.n {
		l := x[col.l_at(j, 0)..col.l_at(j, 0) + col.c]
		v := x[col.v_at(j, 0)..col.v_at(j, 0) + col.c]
		lt := sum(l)
		vt := sum(v)
		t := x[col.t_at(j)]
		mut xf := []f64{len: col.nc}
		mut yf := []f64{len: col.nc}
		mut kf := []f64{len: col.nc}
		for k, i in col.active {
			xf[i] = l[k] / lt
			yf[i] = v[k] / vt
			kf[i] = yf[i] / xf[i]
		}
		tl := if j == 0 { col.t_out(x) } else { t }
		liq := fl.model.phase(tl, col.p[j], xf, .liquid) or { return u.failed(err) }
		vap := fl.model.phase(t, col.p[j], yf, .vapor) or { return u.failed(err) }
		if col.eff[j] < 1.0 {
			for i in col.active {
				kf[i] = math.exp(liq.ln_phi[i] - vap.ln_phi[i])
			}
		}
		hl := fl.props(liq).h
		hv := fl.props(vap).h
		stages << flowsheet.StageResult{
			t:          t
			p:          col.p[j]
			v:          if col.incipient(j) { 0.0 } else { vt }
			l:          lt
			x:          xf
			y:          yf
			k:          kf
			h_liquid:   hl
			h_vapour:   hv
			efficiency: col.eff[j]
		}
	}
	sides := col.spec_values(sol.x, sol.u) or { return u.failed(err) }
	mut specs := []flowsheet.ColumnSpecResult{cap: sides.len}
	for k, s in col.specs.specs {
		lhs, rhs := sides[k][0], sides[k][1]
		specs << flowsheet.ColumnSpecResult{
			text:     s.text
			lhs:      lhs
			rhs:      rhs
			residual: (lhs - rhs) / math.max(s.scale, math.abs(rhs))
		}
	}
	return flowsheet.ColumnResult{
		stages:     stages
		specs:      specs
		method:     sol.method
		iterations: sol.iterations
		norms:      sol.norms
		outer:      sol.outer
		inner:      sol.inner
		fallback:   sol.fallback
		x:          sol.x
		u:          sol.u
	}
}

// refused is a column the flowsheet can't build as given.
fn (u ColumnUnit) refused(reason string) IError {
	return flowsheet.FlowsheetError{
		kind:   .bad_specification
		unit:   u.name
		reason: reason
	}
}

// failed is a column's solve failing, saying how far it got.
fn (u ColumnUnit) failed(err IError) IError {
	return flowsheet.FlowsheetError{
		kind:   .column_failed
		unit:   u.name
		reason: err.msg()
	}
}

// ShortcutUnit is a shortcut column in a flowsheet (D4): one feed, the
// distillate at its bubble point (its dew point from a partial condenser)
// and the bottoms at theirs, by Fenske's distribution at the design's
// stages; its condenser's and reboiler's duties.
pub struct ShortcutUnit {
pub:
	name string
	// the design's spec, its keys by component index
	spec ShortcutSpec
}

// inlet_ports is its one feed.
pub fn (u ShortcutUnit) inlet_ports() []string {
	return ['feed']
}

// outlet_ports are its two products.
pub fn (u ShortcutUnit) outlet_ports() []string {
	return ['distillate', 'bottoms']
}

// energy_ports are its condenser's and reboiler's duties.
pub fn (u ShortcutUnit) energy_ports() []string {
	return ['condenser', 'reboiler']
}

// calculate designs the column for its feed.
pub fn (u ShortcutUnit) calculate(fl thermo.Fluid, inlets []flowsheet.Stream) !flowsheet.Outcome {
	if inlets.len != 1 {
		return flowsheet.FlowsheetError{
			kind:   .bad_specification
			unit:   u.name
			reason: 'got ${inlets.len} inlets for one feed'
		}
	}
	feed := inlets[0]
	d := shortcut(fl, feed.flows, feed.h * feed.total(), u.spec) or {
		return flowsheet.FlowsheetError{
			kind:   .column_failed
			unit:   u.name
			reason: err.msg()
		}
	}
	top := if u.spec.condenser == .partial { thermo.Root.vapor } else { thermo.Root.liquid }
	dist := fl.model.phase(d.t_top, u.spec.pressure, normalised(d.distillate), top) or {
		return flowsheet.FlowsheetError{
			kind:   .column_failed
			unit:   u.name
			reason: err.msg()
		}
	}
	bott := fl.model.phase(d.t_bottom, u.spec.pressure, normalised(d.bottoms), .liquid) or {
		return flowsheet.FlowsheetError{
			kind:   .column_failed
			unit:   u.name
			reason: err.msg()
		}
	}
	return flowsheet.Outcome{
		outlets:  [flowsheet.phase_stream(fl, d.distillate, dist),
			flowsheet.phase_stream(fl, d.bottoms, bott)]
		energy:   [flowsheet.EnergyStream{'condenser', d.condenser_duty},
			flowsheet.EnergyStream{'reboiler', d.reboiler_duty}]
		shortcut: flowsheet.ShortcutResult{
			n_min:      d.n_min
			r_min:      d.r_min
			r:          d.r
			n:          d.n
			n_rect:     d.n_rect
			n_strip:    d.n_strip
			feed_stage: d.feed_stage
			alpha:      d.alpha
			q:          d.q
			t_top:      d.t_top
			t_bottom:   d.t_bottom
		}
	}
}
