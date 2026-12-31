module flowsheet

import flash
import math
import sync
import thermo

// A Python unit's own derivatives (M13's D15): its class may have a jacobian
// beside its calculate, from JAX say. calculate is taken as a function of what an
// inlet is, its molar flows, T, P and molar H, each moving alone, and of the unit's
// parameters. How those move in the flowsheet is reflux's, so the class need know
// nothing of a stream's heat capacity. One that isn't its calculate's would show only
// as a slow solve or a wrong sensitivity, so it's checked against differences the
// first time each unit's is asked for.

// Jacobians are classes some of which have a jacobian.
pub interface Jacobians {
	// has_jacobian is whether a class does.
	has_jacobian(class string) bool
	// jacobian is a class's, at what its calculate was given, which gave answer. An
	// error is the unit's failure, with the reason the class gave.
	jacobian(class string, call ExternalCall, answer ExternalAnswer) !ExternalJacobian
	// checks are which units' have been checked.
	checks() &Checks
}

// ExternalJacobian is how what calculate gave moves with what it was given: a row for
// each outlet's molar flows and its state's two values, in the outlets' order, then one
// for the duty; and a column for each inlet's molar flows, T, P and molar H, then one
// for each parameter. The duty's row is NaN where calculate gave no duty, and so is the
// column of a parameter it leaves to differences.
pub struct ExternalJacobian {
pub:
	by []f64
}

// Checks are the units whose jacobian has been held to its calculate, by name. Every
// thread a study runs on shares them.
@[heap]
pub struct Checks {
mut:
	mu    &sync.Mutex = sync.new_mutex()
	units map[string]bool
}

fn (c &Checks) done(unit string) bool {
	mut all := unsafe { c }
	all.mu.lock()
	defer {
		all.mu.unlock()
	}
	return all.units[unit]
}

fn (c &Checks) pass(unit string) {
	mut all := unsafe { c }
	all.mu.lock()
	defer {
		all.mu.unlock()
	}
	all.units[unit] = true
}

// has_jacobian is whether its class gives its derivatives.
fn (u ExternalUnit) has_jacobian() bool {
	c := u.classes
	return if c is Jacobians { c.has_jacobian(u.class) } else { false }
}

// has_own is whether a unit has derivatives of its own.
fn has_own(u Unit) bool {
	if u is ExternalUnit {
		return u.has_jacobian()
	}
	return u is Differentiable
}

// jacobian_failed is what's wrong with a class's jacobian, which fails the unit.
fn jacobian_failed(unit string, why string) IError {
	return unit_failed(unit, 'its jacobian ${why}')
}

// exact_inputs are its parameters: one its class leaves out is differenced here.
pub fn (u ExternalUnit) exact_inputs() []string {
	return ['parameters']
}

// tangents is what its class's jacobian gives, checked the first time.
pub fn (u ExternalUnit) tangents(at Moving) !UnitTangents {
	classes := u.classes
	if classes is Jacobians {
		call := u.call(at.fl, at.inlets)
		ans := u.classes.run(u.class, call) or { return unit_failed(u.name, err.msg()) }
		j := classes.jacobian(u.class, call, ans) or { return jacobian_failed(u.name, 'failed: ${err.msg()}') }
		have := u.shaped(at, ans, j)!
		mut out := have.tangents(at)!
		if !classes.checks().done(u.name) && have.agrees(at)! {
			classes.checks().pass(u.name)
		}
		for k, name in u.names {
			row := at.input('parameters.${name}')
			if have.gives(k) || row.all(it == 0.0) {
				continue
			}
			out.add_difference(u.name, AlongParameter{u, k, at.fl, at.inlets}, 'parameters.${name}',
				u.values[k], row, at)!
		}
		return out
	}
	return differenced(u, at)
}

// call is what its class is given.
fn (u ExternalUnit) call(fl thermo.Fluid, inlets []Stream) ExternalCall {
	return ExternalCall{
		unit:   u.name
		fluid:  fl
		inlets: inlets
		names:  u.names
		values: u.values
		ports:  u.outlet_ports()
	}
}

// Shaped is a class's jacobian with what it's of.
struct Shaped {
	u     ExternalUnit
	ans   ExternalAnswer
	by    []f64
	nc    int
	width int
}

// shaped is a jacobian of the shape it must have, each of its numbers one.
fn (u ExternalUnit) shaped(at Moving, ans ExternalAnswer, j ExternalJacobian) !Shaped {
	nc := at.inlets[0].flows.len
	height, width := u.n_out * (nc + 2) + 1, u.n_in * (nc + 3) + u.names.len
	if j.by.len != height * width {
		return jacobian_failed(u.name, 'has ${j.by.len} numbers, for ${height} rows by ${width} columns')
	}
	s := Shaped{u, ans, j.by, nc, width}
	duty := !math.is_nan(ans.duty)
	if duty && j.by[(height - 1) * width..].all(math.is_nan(it)) {
		return jacobian_failed(u.name, 'has no row for the duty, which its calculate gives')
	}
	for q, x in j.by {
		row, place := q / width, q % width
		if (row == height - 1 && !duty) || !s.gives(place - u.n_in * (nc + 3)) || math.is_finite(x) {
			continue
		}
		if math.is_nan(x) {
			return jacobian_failed(u.name, 'gives no number for ${s.row_name(at, row)} by ${s.column_name(at, place)}')
		}
		return NotExact{
			reason: 'its own derivatives are infinite at this answer'
		}
	}
	return s
}

// gives is whether it has the column of parameter k, as it has every inlet's.
fn (s Shaped) gives(k int) bool {
	if k < 0 {
		return true
	}
	for q := s.width - s.u.names.len + k; q < (s.u.n_out * (s.nc + 2)) * s.width; q += s.width {
		if !math.is_nan(s.by[q]) {
			return true
		}
	}
	return false
}

fn (s Shaped) row_name(at Moving, row int) string {
	k, i := row / (s.nc + 2), row % (s.nc + 2)
	if k == s.u.n_out {
		return 'the duty'
	}
	names := at.fl.model.components().map(it.name)
	of := if i < s.nc {
		'flow of ${names[i]}'
	} else if s.ans.outlets[k].spec == .pt {
		['T', 'P'][i - s.nc]
	} else {
		['P', 'H'][i - s.nc]
	}
	return "outlet ${s.u.outlet_ports()[k]}'s ${of}"
}

fn (s Shaped) column_name(at Moving, column int) string {
	k, i := column / (s.nc + 3), column % (s.nc + 3)
	if k >= s.u.n_in {
		return s.u.names[column - s.u.n_in * (s.nc + 3)]
	}
	names := at.fl.model.components().map(it.name)
	of := if i < s.nc { 'flow of ${names[i]}' } else { ['T', 'P', 'H'][i - s.nc] }
	return "inlet ${s.u.inlet_ports()[k]}'s ${of}"
}

// tangents takes the chain rule through it: how each inlet's flows, T, P and H move and
// each parameter does, then each outlet's enthalpy from how its state is given.
fn (s Shaped) tangents(at Moving) !UnitTangents {
	nc, m := s.nc, at.m
	mut moves := [][]f64{cap: s.width}
	for k, x in at.inlets {
		g := at.tangents[k]
		if g.is_still() {
			moves << [][]f64{len: nc + 3, init: []f64{len: m}}
			continue
		}
		if x.total() == 0.0 {
			return NotExact{
				reason: 'inlet ${s.u.inlet_ports()[k]} is empty'
			}
		}
		for i in 0 .. nc {
			moves << g.n[i * m..(i + 1) * m].clone()
		}
		state := state_tangents(at.fl, x, g) or { return no_derivative(s.u.name, err) }
		moves << state.t
		moves << g.p.clone()
		moves << molar(g, x)
	}
	for k, name in s.u.names {
		moves << if s.gives(k) { at.input('parameters.${name}') } else { []f64{len: m} }
	}
	mut out := UnitTangents{
		energy: [[]f64{len: m}]
	}
	for k, o in at.outcome.outlets {
		mut dn := []f64{cap: nc * m}
		for i in 0 .. nc {
			dn << s.through(k * (nc + 2) + i, moves, m)
		}
		a, b := s.through(k * (nc + 2) + nc, moves, m), s.through(k * (nc + 2) + nc + 1, moves, m)
		total := o.total()
		if total == 0.0 && dn.any(it != 0.0) {
			return NotExact{
				reason: 'outlet ${s.u.outlet_ports()[k]} is empty'
			}
		}
		if s.ans.outlets[k].spec == .ph {
			mut h := b.map(it * total)
			for q, x in dn {
				h[q % m] += o.h * x
			}
			out.outlets << Tangent{dn, a, h}
			continue
		}
		mut h := []f64{len: m}
		if total > 0.0 {
			to := o.result.tangents(at.fl, total, [flash.Held.p, .t]!, flash.Moves{dn, b, a}) or {
				return no_derivative(s.u.name, err)
			}
			h = to.h()
		}
		out.outlets << Tangent{dn, b, h}
	}
	if !math.is_nan(s.ans.duty) {
		out.energy[0] = s.through(s.u.n_out * (nc + 2), moves, m)
		return out
	}
	// The energy balance's.
	for g in out.outlets {
		for j, x in g.h {
			out.energy[0][j] += x
		}
	}
	for g in at.tangents {
		for j, x in g.h {
			out.energy[0][j] -= x
		}
	}
	return out
}

// through is one of its rows times how everything it's by moves.
fn (s Shaped) through(row int, moves [][]f64, m int) []f64 {
	mut out := []f64{len: m}
	for q, move in moves {
		x := s.by[row * s.width + q]
		if x == 0.0 || math.is_nan(x) {
			continue
		}
		for j, d in move {
			out[j] += x * d
		}
	}
	return out
}

// AlongParameter is the unit with one of its parameters a step away.
struct AlongParameter {
	u      ExternalUnit
	k      int
	fl     thermo.Fluid
	inlets []Stream
}

fn (s AlongParameter) at(x f64) !Outcome {
	mut values := s.u.values.clone()
	values[s.k] += x
	return ExternalUnit{
		...s.u
		values: values
	}.calculate(s.fl, s.inlets)
}

// jacobian_agrees is how far a derivative may be from its difference, over the most
// that anything it's by, at its own size, moves its row: one worked out approximately
// passes, and one with a term missing doesn't.
const jacobian_agrees = 1e-3

// HeldTo is one column of it beside its difference: everything calculate gives by one
// thing, whose own size is size.
struct HeldTo {
	by    string
	size  f64
	mine  []f64
	diff  []f64
	error []f64
}

// agrees holds it to differences of calculate, by each inlet's flows, P and enthalpy
// and by each parameter it gives, and fails where one isn't what calculate does. It's
// false where there's nothing to hold it to here, with an inlet empty say. A parameter
// at 0 has no step to take, nor has one calculate can't take a step of, so nothing's
// said of it.
fn (s Shaped) agrees(at Moving) !bool {
	nc, w := s.nc, s.nc + 2
	n := s.u.n_in * w
	alone := Moving{
		...at
		tangents: []Tangent{len: s.u.n_in, init: own_variables(nc, n, index * w)}
		m:        n
		inputs:   map[string][]f64{}
	}
	mine := s.tangents(alone) or { return false }
	diff := differenced(s.u, alone) or { return false }
	mut whole, mut t := 0.0, 0.0
	for x in at.inlets {
		whole += x.total()
		t = math.max(t, x.t)
	}
	ports := s.u.inlet_ports()
	components := at.fl.model.components().map(it.name)
	mut columns := []HeldTo{cap: n + s.u.names.len}
	for j in 0 .. n {
		k, i := j / w, j % w
		what, size := if i < nc {
			'flow of ${components[i]}', whole
		} else if i == nc {
			'P', at.inlets[k].p
		} else {
			'enthalpy, F·H', whole * thermo.r_gas * t
		}
		columns << HeldTo{"inlet ${ports[k]}'s ${what}", size, column_of(mine.outlets, mine.energy,
			j), column_of(diff.outlets, diff.energy, j), column_of(diff.errors, diff.energy_errors, j)}
	}
	for k, name in s.u.names {
		v := s.u.values[k]
		if v == 0.0 || !s.gives(k) {
			continue
		}
		d := difference(AlongParameter{s.u, k, at.fl, at.inlets}, at.outcome, difference_step * math.abs(v), false) or {
			continue
		}
		by := s.tangents(Moving{
			...at
			tangents: []Tangent{len: s.u.n_in, init: still(nc, 1)}
			m:        1
			inputs:   {
				'parameters.${name}': [1.0]
			}
		}) or { return false }
		columns << HeldTo{name, math.abs(v), column_of(by.outlets, by.energy, 0), d.slope, d.error}
	}
	// Its flows first, then its pressures: a mistake in either is one in an enthalpy too.
	last := s.u.n_out * w
	flows := []int{len: last, init: index}.filter(it % w < nc)
	pressures := []int{len: s.u.n_out, init: index * w + nc}
	enthalpies := []int{len: s.u.n_out, init: index * w + nc + 1}
	// A duty it doesn't say is the balance's, so the outlets' own say it.
	duty := if math.is_nan(s.ans.duty) { []int{} } else { [last] }
	for rows in [flows, pressures, enthalpies, duty] {
		mut worst, mut why := 1.0, ''
		for r in rows {
			// A pressure the class holds is moved by nothing, and its differences are 0
			// with no error of their own.
			mut most := if r in pressures { 1e-6 * at.outcome.outlets[r / w].p } else { 0.0 }
			for c in columns {
				most = math.max(most, math.abs(c.diff[r]) * c.size)
			}
			for c in columns {
				gap := math.abs(c.mine[r] - c.diff[r]) * c.size
				off := gap / (jacobian_agrees * most + 10.0 * c.error[r] * c.size)
				if !(off <= worst) {
					worst = off
					what := if r == last {
						'the duty'
					} else {
						"outlet ${s.u.outlet_ports()[r / w]}'s " + if r % w < nc {
							'flow of ${components[r % w]}'
						} else if r % w == nc {
							'P'
						} else {
							'enthalpy, F·H'
						}
					}
					why = "isn't its calculate's: it moves ${what} by ${c.mine[r]:.5g} for each of ${c.by}, and calculate by ${c.diff[r]:.5g}"
				}
			}
		}
		if why != '' {
			return jacobian_failed(s.u.name, why)
		}
	}
	return true
}
