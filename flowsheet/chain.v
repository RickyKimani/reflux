module flowsheet

import flash
import math
import numeric
import quantity
import thermo

// The chain rule over a file's own feeds and units (M13 step 4): a feed's
// tangent by its inputs, and a unit's by its inlets' and its inputs', each
// input exact where the unit takes it so (D8) and by differences of that one
// unit where it doesn't.

// MovingInput is one of the file's inputs that moves, by its row of m, in SI.
pub struct MovingInput {
pub:
	input Input
	row   []f64
}

// unit_tangents is how unit i's outlets and energy streams move. at.inputs are
// made from inputs here.
pub fn (l Loaded) unit_tangents(i int, at Moving, inputs []MovingInput) !UnitTangents {
	u := l.sheet.units[i].unit
	mut exact := []string{}
	if has_own(u) && u is Differentiable {
		exact = u.exact_inputs()
	}
	mut own := map[string][]f64{}
	mut rest := []MovingInput{}
	for x in inputs {
		if base_key(x.input.path) in exact {
			own[l.placed_key(x.input.path)] = x.row
		} else {
			rest << x
		}
	}
	out := of_unit(u, Moving{
		...at
		inputs: own
	}) or {
		if err !is NotExact {
			return err
		}
		// Not here: by differences, its inputs too.
		mut alone := l.unit_differences(i, at, inputs)!
		alone.notes << 'by differences: ${err.msg()}'
		return alone
	}
	return l.with_differences(i, at, rest, out)
}

// unit_differences is the same with every one of them by differences: what a
// unit gives where it has no exact ones, and what they're checked against.
pub fn (l Loaded) unit_differences(i int, at Moving, inputs []MovingInput) !UnitTangents {
	return l.with_differences(i, at, inputs, differenced(l.sheet.units[i].unit, at)!)
}

// with_differences adds the inputs a unit doesn't take exactly, each by
// remaking that one unit.
fn (l Loaded) with_differences(i int, at Moving, rest []MovingInput, known UnitTangents) !UnitTangents {
	u := l.sheet.units[i].unit
	mut out := known
	for x in rest {
		if x.row.any(it != 0.0) {
			out.add_difference(u.name, AlongInput{l, i, x.input, at.fl, at.inlets}, x.input.path,
				x.input.value, x.row, at)!
		}
	}
	return out
}

// add_difference adds how a unit moves with one of its inputs, at v, by differences.
fn (mut out UnitTangents) add_difference(unit string, along Swept, path string, v f64, row []f64, at Moving) ! {
	if out.errors.len == 0 {
		zero := none_moving(at.outcome, at.m)
		out.errors = zero.errors.clone()
		out.energy_errors = zero.energy_errors.clone()
	}
	if v == 0.0 {
		return bad_spec(unit, 'unit.${unit}.${path} is 0 here, which gives its difference no step')
	}
	d := difference(along, at.outcome, difference_step * math.abs(v)) or {
		return no_derivative(unit, err)
	}
	put(d.slope, row, at.outcome, mut out.outlets, mut out.energy)
	put(d.error, row.map(math.abs(it)), at.outcome, mut out.errors, mut out.energy_errors)
	out.differenced << path
	if d.note != '' {
		out.notes << '${path}: ${d.note}'
	}
}

// whole_unit is a unit's tangents by its inlets alone, its own, or by
// differences where it has none here.
fn whole_unit(u Unit, at Moving) !UnitTangents {
	return of_unit(u, at) or {
		if err !is NotExact {
			return err
		}
		mut alone := differenced(u, at)!
		alone.notes << 'by differences: ${err.msg()}'
		return alone
	}
}

// base_key is a key without its component's name or its place in a list.
fn base_key(path string) string {
	return path.all_before('.').all_before('[')
}

// placed_key is a key with a component's place for its name, as a unit knows
// its components: fractions.methane is fractions[0]. A Python unit's parameter keeps
// its own name, a component's or not.
fn (l Loaded) placed_key(path string) string {
	if path.starts_with('parameters.') {
		return path
	}
	i := l.names.index(path.all_after('.'))
	return if path.contains('.') && i >= 0 { '${path.all_before('.')}[${i}]' } else { path }
}

// of_unit is a unit's tangents, its own where it has them.
fn of_unit(u Unit, at Moving) !UnitTangents {
	if at.inlets.len == 1 && at.inlets[0].total() == 0.0 {
		return from_empty(u, at)
	}
	if has_own(u) && u is Differentiable {
		got := u.tangents(at)!
		if !got.is_finite() {
			// The square root of a pressure that is 0, for one.
			return NotExact{
				reason: 'its own derivatives are infinite at this answer'
			}
		}
		return got
	}
	return differenced(u, at)
}

fn (g UnitTangents) is_finite() bool {
	return g.outlets.all(it.n.all(math.is_finite(it)) && it.p.all(math.is_finite(it))
		&& it.h.all(math.is_finite(it))) && g.energy.all(it.all(math.is_finite(it)))
}

// from_empty is a unit's whose one inlet has no flow. What such a unit does
// is in proportion to its flow, so what an empty one does as it begins to
// flow is what it does to a stream of that composition and enthalpy. Its
// outlets' pressures are those of a mole a second of it.
fn from_empty(u Unit, at Moving) !UnitTangents {
	inlet, g := at.inlets[0], at.tangents[0]
	nc, m := inlet.flows.len, at.m
	one := Stream{
		...inlet
		flows: inlet.result.z.clone()
	}
	mut quiet := still(nc, m)
	quiet.p = g.p.clone()
	mut out := of_unit(u, Moving{
		...at
		inlets:   [one]
		tangents: [quiet]
		outcome:  u.calculate(at.fl, [one])!
	})!
	for k in 0 .. out.outlets.len {
		out.outlets[k].n = []f64{len: out.outlets[k].n.len}
		out.outlets[k].h = []f64{len: m}
	}
	for k in 0 .. out.energy.len {
		out.energy[k] = []f64{len: m}
	}
	for j in 0 .. m {
		d := []f64{len: nc, init: g.n[index * m + j]}
		rises, falls := d.any(it > 0.0), d.any(it < 0.0)
		if !rises && !falls {
			continue
		}
		if rises && falls {
			return bad_spec(u.name, 'its inlet is empty, and a derivative would take a flow below 0')
		}
		sign := if rises { 1.0 } else { -1.0 }
		flows := d.map(it * sign)
		s := feed_ph_from(at.fl, flows, inlet.p, sign * g.h[j] / numeric.sum(flows), inlet.t) or {
			return no_derivative(u.name, err)
		}
		o := u.calculate(at.fl, [s]) or { return no_derivative(u.name, err) }
		for k, x in o.outlets {
			for i, n in x.flows {
				out.outlets[k].n[i * m + j] = sign * n
			}
			out.outlets[k].h[j] = sign * x.total() * x.h
		}
		for k, e in o.energy {
			out.energy[k][j] = sign * e.rate
		}
	}
	return out
}

// AlongInput is a unit remade with one of its inputs a step away, on the
// same inlets.
struct AlongInput {
	l      Loaded
	i      int
	input  Input
	fl     thermo.Fluid
	inlets []Stream
}

fn (s AlongInput) at(x f64) !Outcome {
	l := s.l.with([s.input], [s.input.value + x])!
	return l.sheet.units[s.i].unit.calculate(s.fl, s.inlets)
}

// feed_tangent is how feed i moves with its own inputs, every one of them
// exact: its flows by whichever basis they're given, its state by the two it
// has. The notes say where it's one side's (D7), if edges are asked for.
pub fn (l Loaded) feed_tangent(i int, m int, inputs []MovingInput, edges bool) !(Tangent, []string) {
	feed := l.sheet.feeds[i]
	fl := l.sheet.taker_fluid(feed.name) or { l.fluid }
	given, rows, n := l.given_flows('feed', feed.name, m, inputs)
	s := feed.stream
	mut held := [flash.Held.p, .t]!
	mut first, mut second := rows['P'].clone(), rows['T'].clone()
	mut notes := []string{}
	if 'vapour_fraction' in given {
		held = [if 'P' in given { flash.Held.p } else { flash.Held.t }, .beta]!
		first = rows[if 'P' in given { 'P' } else { 'T' }].clone()
		second = rows['vapour_fraction'].clone()
		if given['vapour_fraction'] in [0.0, 1.0] && second.any(it != 0.0) {
			notes << 'its vapour fraction is ${given['vapour_fraction']}, which moves one way alone'
		}
	} else if 'H' in given {
		held = [flash.Held.p, .h]!
		second = rows['H'].clone()
		for j, df in (Tangent{
			n: n
			p: []f64{len: m}
		}).flow() {
			second[j] = second[j] * s.total() + s.h * df
		}
	}
	g := s.result.tangents(fl, s.total(), held, flash.Moves{n, first, second}) or {
		return no_derivative(feed.name, err)
	}
	if held == [flash.Held.p, .t]! {
		at := Moving{
			fl:    fl
			edges: edges
		}
		notes << at.edge(s.result, 'it')
	}
	return Tangent{
		n: n
		p: g.p
		h: g.h()
	}, notes
}

// loop_flows_tangent is how what goes round closed loop i moves with its own inputs.
fn (l Loaded) loop_flows_tangent(i int, m int, inputs []MovingInput) []f64 {
	_, _, n := l.given_flows('loop', l.sheet.loops[i].name, m, inputs)
	return n
}

// given_flows is what a feed's or a closed loop's table gives, by key, how each of those
// moves with these inputs, and how the molar flows do.
fn (l Loaded) given_flows(table string, name string, m int, inputs []MovingInput) (map[string]f64, map[string][]f64, []f64) {
	mut given := map[string]f64{}
	mut rows := map[string][]f64{}
	mut by_mass_flow := false
	for x in l.inputs_in(table, name) {
		given[l.placed_key(x.path)] = x.value
		rows[l.placed_key(x.path)] = []f64{len: m}
		if x.path == 'flow' {
			by_mass_flow = x.dim.eq(quantity.Dimension.mass_flow.dim())
		}
	}
	for x in inputs {
		rows[l.placed_key(x.input.path)] = x.row
	}
	return given, rows, flow_tangent(given, rows, l.fluid.model.components().map(it.mw),
		by_mass_flow, m)
}

// flow_tangent is how a feed's molar flows move, nc rows of m, as read_flows
// makes them from its fractions and flow, or gives them.
fn flow_tangent(given map[string]f64, rows map[string][]f64, mw []f64, by_mass_flow bool, m int) []f64 {
	nc := mw.len
	mut n := []f64{len: nc * m}
	for basis in ['molar_flows', 'mass_flows'] {
		for i in 0 .. nc {
			for j, x in rows['${basis}[${i}]'] or { continue } {
				n[i * m + j] = if basis == 'mass_flows' { x / mw[i] } else { x }
			}
		}
	}
	flow := given['flow'] or { return n }
	df := rows['flow']
	by_mass := given.keys().any(it.starts_with('mass_fractions'))
	basis := if by_mass { 'mass_fractions' } else { 'mole_fractions' }
	x := []f64{len: nc, init: given['${basis}[${index}]'] or { 0.0 }}
	sum := numeric.sum(x)
	per := x.map(it / sum)
	// n = w·per·flow/D: w is 1 or 1/M, by the fractions, and D the mixture's
	// amount in the flow's own unit, 1 where they agree.
	w := []f64{len: nc, init: if by_mass { 1.0 / mw[index] } else { 1.0 }}
	size := []f64{len: nc, init: if by_mass == by_mass_flow {
		1.0
	} else if by_mass {
		1.0 / mw[index]
	} else {
		mw[index]
	}}
	mut whole := 0.0
	for i in 0 .. nc {
		whole += per[i] * size[i]
	}
	for j in 0 .. m {
		// How their sum moves is no matter: it cancels from the flow.
		mut dx := []f64{len: nc}
		mut dwhole := 0.0
		for i in 0 .. nc {
			dx[i] = (rows['${basis}[${i}]'] or { []f64{len: m} })[j] / sum
			dwhole += dx[i] * size[i]
		}
		for i in 0 .. nc {
			n[i * m + j] = w[i] / whole * (dx[i] * flow + per[i] * (df[j] - flow * dwhole / whole))
		}
	}
	return n
}
