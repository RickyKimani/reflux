module columns

import flash
import flowsheet
import math
import thermo

// A column's derivatives (M13 step 3), from the Jacobian it's solved with.
// At its answer every row of the bordered system is 0, and stays 0 as
// anything the column was given moves, so
//
//     J·(∂x, ∂u) = −∂(F, G)
//
// with the right side the rows' own derivative in what moved: a feed's flows
// and enthalpy, a pressure, a draw, a heater, a subcooling, a spec's number.
// One factorisation serves every column of it.
//
// A component in no feed has no variables here (D5 of M7), but a recycle may
// ask what it does as it begins to flow. The Jacobian has a limit there: the
// component's own flows only enter its own rows, by v/l = K·V/L. So the
// column is laid out with a trace of it, small enough that every other entry
// keeps its bits, and the linear system is solved as it stands.

// trace_of is such a trace, over a stage's flow: its square is still a
// double, and nothing added to it notices.
const trace_of = 1e-60

// exact_inputs are all the numbers a column reads. An estimate only starts
// the solver, so its derivative is 0, not a difference of rounding.
pub fn (u ColumnUnit) exact_inputs() []string {
	return ['pressure', 'pressure_drop', 'bottom_pressure', 'condenser_pressure', 'efficiency',
		'efficiencies', 'reflux_T', 'subcooling', 'draws', 'heaters', 'specs', 'estimates']
}

// tangents is the column's, at the answer it has.
pub fn (u ColumnUnit) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	answer := at.outcome.column or { return u.no_derivative('it was calculated with no answer') }
	posed := u.column(at.fl, at.inlets)!
	col, x := posed.with_traces(answer.x, at) or { return u.no_derivative(err.msg()) }
	mv := col.moves(u.config, at) or { return u.no_derivative(err.msg()) }
	moved := col.answered(x, answer.u, mv) or { return u.no_derivative(err.msg()) }
	mut outlets := moved.outlets.clone()
	mut energy := [][]f64{cap: at.outcome.energy.len}
	for border in [col.qc, col.qr] {
		if border >= 0 {
			energy << moved.u[border]
		}
	}
	energy << mv.heaters
	// Each product's enthalpy, by its phase's T, P and flows. A vapour from a tray with
	// an efficiency is that phase as it leaves, whatever the stream it makes settles to.
	defs := col.product_defs()
	for q, s in at.outcome.outlets {
		mut ph := s.result.phases[0]
		if u.settles(col, defs[q]) {
			st := col.leaving_vapour(x, defs[q].stage) or { return u.no_derivative(err.msg()) }
			ph = flash.Phase{.vapor, st, 1.0}
		}
		outlets[q].h = enthalpy_moved(at.fl, ph, s.total(), outlets[q], moved.t[q]) or {
			return u.no_derivative(err.msg())
		}
	}
	return flowsheet.UnitTangents{
		outlets: outlets
		energy:  energy
	}
}

// Answered is how a column's answer moves: its products, but their enthalpies, each one's
// T, and the border's unknowns, a row of m for each.
struct Answered {
	outlets []flowsheet.Tangent
	t       [][]f64
	u       [][]f64
}

// answered is how the answer (x, u) moves with what the column was given.
fn (col &Column) answered(x []f64, u []f64, mv ColumnMoves) !Answered {
	m := mv.m
	mut w := col.work()
	w.up = col.scales_up(mv)
	col.jacobian(x, u, mut w.jac)!
	rf, rg := col.rows_moved(x, u, mv)!
	col.factor(x, u, true, mut w)!

	defs := col.product_defs()
	mut outlets := []flowsheet.Tangent{len: defs.len, init: flowsheet.still(col.nc, m)}
	mut border := [][]f64{len: col.nb, init: []f64{len: m}}
	mut d_t := [][]f64{len: defs.len, init: []f64{len: m}}
	mut deps := [][][]Dep{len: defs.len, init: [][]Dep{len: col.c}}
	mut flows := [][]f64{len: defs.len, init: []f64{len: col.c}}
	for q, d in defs {
		for k in 0 .. col.c {
			flows[q][k], deps[q][k] = col.product_flow(x, u, d, k)
		}
	}
	for j in 0 .. m {
		dx, du := col.solve_step(rf[j], rg[j], mut w)!
		for q, d in defs {
			for k, i in col.active {
				mut dn := mv.drawn(col, q, j) * flows[q][k]
				for e in deps[q][k] {
					dn += e.d * if e.i < col.nvar { dx[e.i] } else { du[e.i - col.nvar] }
				}
				outlets[q].n[i * m + j] = dn
			}
			outlets[q].p[j] = mv.p[d.stage][j]
			d_t[q][j] = dx[col.t_at(d.stage)]
			if col.config.condenser == .total && d.kind == .liquid_distillate {
				d_t[q][j] = mv.t_out[j] + if col.config.subcool_t != 0.0 { 0.0 } else { d_t[q][j] }
			}
		}
		for k in 0 .. col.nb {
			border[k][j] = du[k]
		}
	}
	return Answered{
		outlets: outlets
		t:       d_t
		u:       border
	}
}

// scales_up is how far each component's unknowns are scaled past its own flows: by
// everything fed over what's fed of it, where its feed moves and there's little of it. As a
// Newton step's, each is a change over the flow itself, and for a trace that begins to come
// in that's 1e60. What the trace does to the rest is then 1e-60 of its rows, and in a liquid
// far from ideal the elimination takes the trace's own row for a pivot and loses it.
fn (col &Column) scales_up(mv ColumnMoves) []f64 {
	mut out := []f64{len: col.c, init: 1.0}
	for k in 0 .. col.c {
		mut fed, mut moves := 0.0, false
		for j in 0 .. col.n {
			fed += col.feed[j][k]
			moves = moves || moves_row(mv.feed[j], k, mv.m)
		}
		if moves && fed < little * col.fref {
			out[k] = col.fref / fed
		}
	}
	return out
}

// little is what's little of a component, over everything fed: what's left of a double's
// digits is then well past what any answer is held to.
const little = 1e-3

// enthalpy_moved is how a product's enthalpy moves, total of this phase, as its flows and P
// do by t and its T by dt.
fn enthalpy_moved(fl thermo.Fluid, ph flash.Phase, total f64, t flowsheet.Tangent, dt []f64) ![]f64 {
	g := flash.phase_derivs(fl, ph.state, total, ph.label)!
	m := dt.len
	mut out := []f64{len: m}
	for j in 0 .. m {
		mut dh := g.h_t * dt[j] + g.h_p * t.p[j]
		for i, h in g.h_n {
			dh += h * t.n[i * m + j]
		}
		out[j] = dh
	}
	return out
}

fn (u ColumnUnit) no_derivative(reason string) IError {
	return flowsheet.FlowsheetError{
		kind:   .column_failed
		unit:   u.name
		reason: 'its derivatives: ${reason}'
	}
}

// with_traces is the column and its answer with a trace of each component
// that isn't in its feeds and begins to be: v/l = K·V/L at every stage, K by
// that stage's phases, where the component is infinitely dilute; or on a tray with an
// efficiency what its E row makes of that and of the vapour below, from the bottom up.
fn (col Column) with_traces(x []f64, at flowsheet.Moving) !(Column, []f64) {
	mut grows := []int{}
	for i in 0 .. col.nc {
		if i !in col.active && at.tangents.any(moves_row(it.n, i, at.m)) {
			grows << i
		}
	}
	if grows.len == 0 {
		return col, x
	}
	mut feeds := col.config.feeds.clone()
	mut flows := feeds[0].flows.clone()
	for i in grows {
		flows[i] = trace_of * col.fref
	}
	feeds[0] = Feed{
		...feeds[0]
		flows: flows
	}
	wide := new_column(col.fluid, Config{
		...col.config
		feeds: feeds
	})!
	mut y := []f64{len: wide.nvar}
	for j := col.n - 1; j >= 0; j-- {
		t := x[col.t_at(j)]
		l := x[col.l_at(j, 0)..col.l_at(j, 0) + col.c]
		v := x[col.v_at(j, 0)..col.v_at(j, 0) + col.c]
		liq := col.fluid.model.phase(t, col.p[j], col.full(l), .liquid)!
		vap := col.fluid.model.phase(t, col.p[j], col.full(v), col.config.up)!
		y[wide.t_at(j)] = t
		for k, i in wide.active {
			old := col.active.index(i)
			y[wide.l_at(j, k)] = if old >= 0 { l[old] } else { trace_of * sum(l) }
			y[wide.v_at(j, k)] = if old >= 0 {
				v[old]
			} else {
				trace_of * sum(v) * math.exp(liq.ln_phi[i] - vap.ln_phi[i])
			}
		}
		if wide.eff[j] < 1.0 {
			tr := wide.tray(y, j, liq, vap)
			for k, i in wide.active {
				if i !in col.active {
					y[wide.v_at(j, k)] = tr.s[k] * sum(v)
				}
			}
		}
	}
	return wide, y
}

fn moves_row(n []f64, i int, m int) bool {
	return n[i * m..(i + 1) * m].any(it != 0.0)
}

// ColumnMoves is how what the column was given moves, a row of m for each.
struct ColumnMoves {
	m      int
	feed   [][]f64 // each stage's feeds' flows, of the active components: c rows of m
	feed_h [][]f64 // each stage's feeds' enthalpy
	p      [][]f64 // each stage's pressure
	eff    [][]f64 // each stage's efficiency
	rises  [][]f64 // the vapour rising into the bottom stage, as Column.rises: c rows of m
	// The liquid and the vapour drawn from each stage over what flows on, where
	// the file gives them: by a rate, U/L's own part, and by a fraction, U/L.
	liq     [][]f64
	vap     [][]f64
	heaters [][]f64 // each heater's duty
	t_out   []f64   // a total condenser's liquid's T, its own part
	held    []f64   // the T its stages are held at, where they are
	specs   [][]f64 // each spec's number
}

// moves reads a column's moves from the unit's.
fn (col &Column) moves(config Config, at flowsheet.Moving) !ColumnMoves {
	m, n := at.m, col.n
	feed, feed_h := col.fed_moved(config, at)
	// The pressures, as layout gives them to the stages.
	pr := config.pressure
	first := if config.condenser != .none { 1 } else { 0 }
	mut p := [][]f64{len: n, init: []f64{len: m}}
	for s in 0 .. n {
		if s < first && pr.condenser > 0.0 {
			p[s] = at.input('condenser_pressure').clone()
			continue
		}
		top := at.input('pressure')
		if s < first {
			p[s] = top.clone()
		} else if pr.bottom > 0.0 && n - 1 > first {
			way := f64(s - first) / f64(n - 1 - first)
			bottom := at.input('bottom_pressure')
			p[s] = []f64{len: m, init: top[index] + (bottom[index] - top[index]) * way}
		} else {
			drop := at.input('pressure_drop')
			p[s] = []f64{len: m, init: top[index] + drop[index] * f64(s - first)}
		}
	}
	mut liq := [][]f64{len: n, init: []f64{len: m}}
	mut vap := [][]f64{len: n, init: []f64{len: m}}
	for q, d in config.draws {
		rate := at.input('draws[${q}].rate')
		// A fraction φ of a phase is φ/(1 − φ) of what flows on.
		by := if d.rate > 0.0 { 1.0 } else { 1.0 / ((1.0 - d.fraction) * (1.0 - d.fraction)) }
		if d.phase == .liquid {
			liq[d.stage - 1] = rate.map(it * by)
		} else {
			vap[d.stage - 1] = rate.map(it * by)
		}
	}
	// The column's one efficiency on every tray but those a run gives its own.
	mut eff := [][]f64{len: n, init: []f64{len: m}}
	for s in 0 .. n {
		if col.eff[s] < 1.0 || (s >= first && (s < n - 1 || config.reboiler == .none)) {
			eff[s] = at.input('efficiency').clone()
		}
	}
	for q, e in config.efficiencies {
		for s in e.from - 1 .. e.to {
			eff[s] = at.input('efficiencies[${q}].efficiency').clone()
		}
	}
	t_out := if config.subcool_t != 0.0 {
		at.input('reflux_T').clone()
	} else {
		at.input('subcooling').map(-it)
	}
	return ColumnMoves{
		m:       m
		feed:    feed
		feed_h:  feed_h
		p:       p
		eff:     eff
		rises:   if col.eff[n - 1] < 1.0 { col.rising_moved(config, at, p[n - 1])! } else { [] }
		liq:     liq
		vap:     vap
		heaters: [][]f64{len: config.heaters.len, init: at.input('heaters[${index}].duty').clone()}
		t_out:   t_out
		specs:   [][]f64{len: config.specs.len, init: at.input('specs[${index}]').clone()}
	}
}

// fed_moved is how each stage's feeds' flows of the active components move, and their
// enthalpy.
fn (col &Column) fed_moved(config Config, at flowsheet.Moving) ([][]f64, [][]f64) {
	m, n := at.m, col.n
	mut feed := [][]f64{len: n, init: []f64{len: col.c * m}}
	mut feed_h := [][]f64{len: n, init: []f64{len: m}}
	for f, d in config.feeds {
		g := at.tangents[f]
		for j in 0 .. m {
			for k, i in col.active {
				feed[d.stage - 1][k * m + j] += g.n[i * m + j]
			}
			feed_h[d.stage - 1][j] += g.h[j]
		}
	}
	return feed, feed_h
}

// rising_moved is how the vapour rising into the bottom stage changes, as mole fractions:
// its feeds' vapour, by each one's flash at the stage's pressure.
fn (col &Column) rising_moved(config Config, at flowsheet.Moving, dp []f64) ![][]f64 {
	m := at.m
	mut flows := []f64{len: col.c}
	mut dn := [][]f64{len: col.c, init: []f64{len: m}}
	for f, d in config.feeds {
		s := at.inlets[f]
		if d.stage != col.n || s.total() == 0.0 {
			continue
		}
		total := s.total()
		g := at.tangents[f]
		r := flash.ph(at.fl, col.p[col.n - 1], s.h, s.flows.map(it / total)) or {
			for k, i in col.active {
				flows[k] += s.flows[i]
				for j in 0 .. m {
					dn[k][j] += g.n[i * m + j]
				}
			}
			continue
		}
		moved := r.tangents(at.fl, total, [flash.Held.p, .h]!, flash.Moves{g.n, dp, g.h})!
		for q, ph in r.phases {
			if ph.label == .vapor {
				for k, i in col.active {
					flows[k] += total * ph.fraction * ph.state.n[i]
					for j in 0 .. m {
						dn[k][j] += moved.phases[q].n[i * m + j]
					}
				}
			}
		}
	}
	total := sum(flows)
	mut out := [][]f64{len: col.c, init: []f64{len: m}}
	for j in 0 .. m {
		mut all := 0.0
		for k in 0 .. col.c {
			all += dn[k][j]
		}
		for k in 0 .. col.c {
			out[k][j] = (dn[k][j] - flows[k] / total * all) / total
		}
	}
	return out
}

// drawn is what a draw's own rate or fraction adds to product q's flows,
// over those flows.
fn (mv ColumnMoves) drawn(col &Column, q int, j int) f64 {
	d := col.product_defs()[q]
	s := d.stage
	if d.kind == .liquid_draw {
		by := if col.liq_rate[s] > 0.0 { col.liq_rate[s] } else { col.liq_s[s] }
		return if col.liq_free[s] >= 0 { 0.0 } else { mv.liq[s][j] / by }
	}
	if d.kind == .vapour_draw {
		by := if col.vap_rate[s] > 0.0 { col.vap_rate[s] } else { col.vap_s[s] }
		return if col.vap_free[s] >= 0 { 0.0 } else { mv.vap[s][j] / by }
	}
	return 0.0
}

// pressed is ∂H/∂P of a phase at its T and flows: V − T·∂V/∂T, and 0 where the
// model's ln φ doesn't feel the pressure through its volume.
fn (col &Column) pressed(st thermo.State) f64 {
	m := col.fluid.model
	if m is thermo.OwnVolumes {
		if _ := m.own_volumes(st) {
			return 0.0
		}
	}
	return st.v - st.t * m.phase_residual(st).dv_dt
}

// rows_moved is how each row of F and of G moves with what the column was
// given, its own variables held still: a vector of each for each column of m.
fn (col &Column) rows_moved(x []f64, u []f64, mv ColumnMoves) !([][]f64, [][]f64) {
	m, c, n := mv.m, col.c, col.n
	sd := col.sides(x, u)!
	mut f := [][]f64{len: m, init: []f64{len: col.nvar}}
	mut g := [][]f64{len: m, init: []f64{len: col.nb}}
	leaves := []Leaving{len: n, init: col.leaving(x, u, index)}
	// Each stage's liquid and vapour drawn, over what flows on.
	mut da := [][]f64{len: n}
	mut db := [][]f64{len: n}
	mut out_p := []f64{len: n}
	mut vap_p := []f64{len: n}
	trays := []Tray{len: n, init: if col.eff[index] < 1.0 {
		col.tray(x, index, sd[index].liq.st, sd[index].vap.st)
	} else {
		Tray{}
	}}
	for s in 0 .. n {
		by_l := if col.liq_rate[s] > 0.0 { 1.0 / leaves[s].l } else { 1.0 }
		by_v := if col.vap_rate[s] > 0.0 { 1.0 / leaves[s].v } else { 1.0 }
		da[s] = mv.liq[s].map(it * by_l)
		db[s] = mv.vap[s].map(it * by_v)
		out_p[s], vap_p[s] = col.pressed(sd[s].out.st), col.pressed(sd[s].vap.st)
	}
	total := col.config.condenser == .total
	for j in 0 .. m {
		for s in 0 .. n {
			o := col.offsets[s]
			lv := leaves[s]
			for k in 0 .. c {
				i := col.active[k]
				f[j][o + k] = (da[s][j] * x[col.l_at(s, k)] + db[s][j] * x[col.v_at(s, k)] - mv.feed[s][k * m + j]) / col.fref
				f[j][o + c + k] = (sd[s].vap.d.dp[i] - sd[s].liq.d.dp[i]) * mv.p[s][j]
				if col.eff[s] < 1.0 {
					tr, eta := trays[s], col.eff[s]
					f[j][o + c + k] *= eta * tr.kx[k] / tr.s[k]
					f[j][o + c + k] -= (tr.kx[k] - tr.from[k]) / tr.s[k] * mv.eff[s][j]
					if s == n - 1 {
						f[j][o + c + k] -= (1.0 - eta) / tr.s[k] * mv.rises[k][j]
					}
				}
			}
			if col.config.held > 0.0 {
				f[j][o + 2 * c] = -x[col.t_at(s)] / (col.config.held * col.config.held) * mv.held[j]
				continue
			}
			// The liquid leaving moves with P, and a total condenser's with the
			// T it's subcooled to.
			mut h := da[s][j] * sd[s].out.h + lv.a * out_p[s] * mv.p[s][j] - mv.feed_h[s][j]
			if s == 0 && total {
				h += lv.a * sd[0].out.cp * mv.t_out[j]
			}
			if lv.vout {
				h += db[s][j] * sd[s].vap.h + lv.b * vap_p[s] * mv.p[s][j]
			}
			if s > 0 {
				h -= out_p[s - 1] * mv.p[s - 1][j]
			}
			if s == 1 && total {
				h -= sd[0].out.cp * mv.t_out[j]
			}
			if s < n - 1 {
				h -= vap_p[s + 1] * mv.p[s + 1][j]
			}
			for q, d in col.config.heaters {
				if d.stage - 1 == s {
					h -= mv.heaters[q][j]
				}
			}
			if s == 0 && total {
				g[j][0] = h / col.href
			} else {
				f[j][o + 2 * c] = h / col.href
			}
		}
	}
	col.specs_moved(x, u, mv, mut g)
	return f, g
}

// specs_moved is the same of the specs' rows: each spec's number, and the
// names in it that aren't the column's variables alone.
fn (col &Column) specs_moved(x []f64, u []f64, mv ColumnMoves, mut g [][]f64) {
	sp, m := col.specs, mv.m
	defs := col.product_defs()
	values, _ := col.name_values(x, u, sp.slots)
	inputs := values.len
	mut buf := sp.tape.buffer()
	sp.tape.eval(values, mut buf)
	mut grad := []f64{len: 2 * sp.specs.len * inputs}
	sp.tape.gradient(mut buf, mut grad)
	first := if col.config.condenser == .total { 1 } else { 0 }
	for k, spec in sp.specs {
		for j in 0 .. m {
			g[j][first + k] -= mv.specs[k][j] / spec.scale
		}
	}
	for s, sl in sp.slots {
		for j in 0 .. m {
			mut moved := 0.0
			match sl.kind {
				.feeds_f, .feeds_n {
					ks := if sl.kind == .feeds_n { col.places(sl) } else { []int{} }
					for stage in mv.feed {
						for q in 0 .. col.c {
							if sl.kind == .feeds_f || q in ks {
								moved += stage[q * m + j]
							}
						}
					}
				}
				.product_f, .product_n {
					moved = mv.drawn(col, sl.product, j) * values[s]
				}
				.product_t {
					if defs[sl.product].kind == .liquid_distillate && col.config.condenser == .total {
						moved = mv.t_out[j]
					}
				}
				else {}
			}
			if moved == 0.0 {
				continue
			}
			for k, spec in sp.specs {
				g[j][first + k] += (grad[2 * k * inputs + s] - grad[(2 * k + 1) * inputs + s]) / spec.scale * moved
			}
		}
	}
}
