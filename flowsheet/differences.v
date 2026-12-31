module flowsheet

import flash
import math
import numeric
import thermo

// A unit differenced alone (M13's D5 and D8): one with no derivatives of its
// own, a Python unit say, or an input no unit takes exactly. Only that unit is
// calculated again, on its inlets as they were or a step away, so its noise is
// its own and not a recycle's. Each derivative keeps its error's estimate.

// difference_step is how far an input or an inlet moves, over its own size
// (M8's D10: the truncation of a difference and its noise balance near 1e-4).
const difference_step = 1e-4

// Swept is a unit's outcome a step x along something: an inlet's tangent or
// one of its inputs.
interface Swept {
	at(x f64) !Outcome
}

// vector is all of an outcome that a derivative is of: each outlet's flows,
// pressure and enthalpy, then each energy stream.
fn (o Outcome) vector() []f64 {
	mut out := []f64{}
	for s in o.outlets {
		out << s.flows
		out << s.p
		out << s.total() * s.h
	}
	for e in o.energy {
		out << e.rate
	}
	return out
}

// own_error is how far off a unit's answer may be, in vector's order: what
// its balances are checked to, unit_tolerance of its flow and of F·RT. Every
// step of a difference may carry that, whatever the steps between them show.
fn (o Outcome) own_error() []f64 {
	mut flow, mut t := 0.0, 0.0
	for s in o.outlets {
		flow += s.total()
		t = math.max(t, s.t)
	}
	power := unit_tolerance * flow * thermo.r_gas * t
	mut out := []f64{}
	for s in o.outlets {
		out << []f64{len: s.flows.len, init: unit_tolerance * flow}
		out << 0.0
		out << power
	}
	for _ in o.energy {
		out << power
	}
	return out
}

// phases_of is which phases each outlet has, which a difference shouldn't
// step across (D7).
fn (o Outcome) phases_of() string {
	return o.outlets.map(it.phase_names()).join('; ')
}

// phase_names is which phases a stream has, by name, or none if it's empty.
pub fn (s Stream) phase_names() string {
	if s.total() == 0.0 {
		return 'none'
	}
	return s.result.phases.filter(it.fraction > 0.0).map(it.label.name()).join(', ')
}

// Difference is an outcome's slope along something, and its error's
// estimate, in vector's order.
struct Difference {
	slope []f64
	error []f64
	note  string // one side's alone, and why
}

// difference is a slope over steps of h: about 0 (v ± h, v ± h/2) where both
// ways can be calculated with the phases there are, else to the side that
// can. The formulas and their estimates are M8's (study's derivatives), with
// what the unit's own tolerance may add.
// With once it's v ± h alone, with no estimate, where both can be calculated.
fn difference(s Swept, base Outcome, h f64, once bool) !Difference {
	mut why := ''
	up, down := s.at(h) or {
		why = err.msg()
		Outcome{}
	}, s.at(-h) or {
		why = err.msg()
		Outcome{}
	}
	have := base.phases_of()
	mut ok_up, mut ok_down := up.outlets.len > 0, down.outlets.len > 0
	if !ok_up && !ok_down {
		return error('it can be calculated a step to neither side: ${why}')
	}
	if ok_up && ok_down {
		same_up, same_down := up.phases_of() == have, down.phases_of() == have
		if same_up != same_down {
			ok_up, ok_down = same_up, same_down
			why = 'its phases change on the other, from ${have}'
		}
	}
	f0, own := base.vector(), base.own_error()
	if ok_up && ok_down && once {
		lo, hi := down.vector(), up.vector()
		return Difference{[]f64{len: f0.len, init: (hi[index] - lo[index]) / (2.0 * h)}, []f64{len: f0.len}, ''}
	}
	if ok_up && ok_down {
		a, b := s.at(-0.5 * h)!.vector(), s.at(0.5 * h)!.vector()
		lo, hi := down.vector(), up.vector()
		mut slope := []f64{len: f0.len}
		mut off := []f64{len: f0.len}
		for k in 0 .. f0.len {
			wide, narrow := (hi[k] - lo[k]) / (2.0 * h), (b[k] - a[k]) / h
			noise := lo[k] - 4.0 * a[k] + 6.0 * f0[k] - 4.0 * b[k] + hi[k]
			slope[k] = narrow + (narrow - wide) / 3.0
			off[k] = math.abs(narrow - wide) + (math.abs(noise) + 3.0 * own[k]) / h
		}
		return Difference{slope, off, ''}
	}
	d := if ok_up { h } else { -h }
	f4 := if ok_up { up.vector() } else { down.vector() }
	f1, f2, f3 := s.at(0.25 * d)!.vector(), s.at(0.5 * d)!.vector(), s.at(0.75 * d)!.vector()
	mut slope := []f64{len: f0.len}
	mut off := []f64{len: f0.len}
	for k in 0 .. f0.len {
		whole, half, quarter := (f4[k] - f0[k]) / d, (f2[k] - f0[k]) / (0.5 * d), (f1[k] - f0[k]) / (0.25 * d)
		r1, r2 := 2.0 * half - whole, 2.0 * quarter - half
		noise := f0[k] - 4.0 * f1[k] + 6.0 * f2[k] - 4.0 * f3[k] + f4[k]
		slope[k] = r2
		off[k] = 4.0 / 3.0 * math.abs(r1 - r2) + (math.abs(noise) + 20.0 * own[k]) / h
	}
	side := if ok_up { 'above' } else { 'below' }
	return Difference{slope, off, 'its differences are of one side, from ${side}: ${why}'}
}

// put adds a slope times a row to m columns of a unit's tangents.
fn put(slope []f64, row []f64, base Outcome, mut outlets []Tangent, mut energy [][]f64) {
	m := row.len
	mut at := 0
	for k, s in base.outlets {
		nc := s.flows.len
		for j, x in row {
			if x == 0.0 {
				continue
			}
			for i in 0 .. nc {
				outlets[k].n[i * m + j] += slope[at + i] * x
			}
			outlets[k].p[j] += slope[at + nc] * x
			outlets[k].h[j] += slope[at + nc + 1] * x
		}
		at += nc + 2
	}
	for k in 0 .. base.energy.len {
		for j, x in row {
			energy[k][j] += slope[at + k] * x
		}
	}
}

// Path is an inlet's way: how fast its flows, T, P and enthalpy move.
struct Path {
	n []f64
	p f64
	t f64
	h f64
	// by_h moves a pure compound that boils, whose T doesn't say its state.
	by_h bool
}

// moved is an inlet a step x along its path. One phase stays that phase, as a
// drum's liquid does at its bubble point; two are flashed again.
fn (p Path) moved(fl thermo.Fluid, s Stream, x f64) !Stream {
	flows := []f64{len: s.flows.len, init: s.flows[index] + x * p.n[index]}
	if flows.any(it < 0.0) {
		return error('a flow would fall below 0')
	}
	total := numeric.sum(flows)
	if total == 0.0 {
		return Stream{
			...s
			flows: flows
		}
	}
	if p.by_h {
		return feed_ph_from(fl, flows, s.p + x * p.p, (s.total() * s.h + x * p.h) / total, s.t)
	}
	t, pressure := s.t + x * p.t, s.p + x * p.p
	real := s.result.phases.filter(it.fraction > 0.0)
	if real.len == 1 {
		root := if real[0].label == .vapor { thermo.Root.vapor } else { thermo.Root.liquid }
		st := fl.model.phase(t, pressure, flows.map(it / total), root)!
		return phase_stream(fl, flows, st)
	}
	return feed_tp(fl, flows, t, pressure)
}

// AlongInlets is a unit calculated with its inlets moved together.
struct AlongInlets {
	unit   Unit
	fl     thermo.Fluid
	inlets []Stream
	paths  []Path
}

fn (s AlongInlets) at(x f64) !Outcome {
	mut moved := []Stream{cap: s.inlets.len}
	for k, p in s.paths {
		moved << if p.n.len == 0 { s.inlets[k] } else { p.moved(s.fl, s.inlets[k], x)! }
	}
	return s.unit.calculate(s.fl, moved)
}

// size_of is how much of its own size an inlet's path covers for each step of
// what moves it; flow is the unit's largest inlet's, for one that's empty. A
// flow's size is the whole stream's, a trace's too: what a unit does bends
// over that, and a step no larger than a trace would be lost in its noise.
fn (p Path) size_of(s Stream, flow f64) f64 {
	mut most := math.abs(p.p) / s.p
	if s.total() > 0.0 {
		most = math.max(most, math.abs(p.h) / (s.total() * thermo.r_gas * s.t))
	}
	whole := if s.total() > 0.0 { s.total() } else { flow }
	for x in p.n {
		most = math.max(most, math.abs(x) / whole)
	}
	return most
}

// differenced is a unit's derivatives by its inlets, by differences of it
// alone: along each column that moves, or, where it's less work or a column
// would take a flow below 0 both ways, along each inlet's flows, pressure and
// enthalpy in turn.
fn differenced(u Unit, at Moving) !UnitTangents {
	nc, m := at.outcome.outlets[0].flows.len, at.m
	mut out := none_moving(at.outcome, m)
	mut columns := []int{}
	mut own := 0
	for j in 0 .. m {
		for g in at.tangents {
			if g.moves(j) {
				columns << j
				break
			}
		}
	}
	if columns.len == 0 {
		return out
	}
	mut flow := 0.0
	mut blocked := false
	mut states := []flash.Tangents{len: at.inlets.len}
	mut still_ones := []bool{len: at.inlets.len}
	for k, s in at.inlets {
		g := at.tangents[k]
		flow = math.max(flow, s.total())
		still_ones[k] = g.n.all(it == 0.0) && g.p.all(it == 0.0) && g.h.all(it == 0.0)
		if still_ones[k] {
			continue
		}
		own += nc + 2
		if s.total() > 0.0 {
			states[k] = state_tangents(at.fl, s, g) or { return no_derivative(u.name, err) }
		}
	}
	for j in columns {
		mut rises, mut falls := false, false
		for k, s in at.inlets {
			for i, n in s.flows {
				if n == 0.0 {
					rises = rises || at.tangents[k].n[i * m + j] > 0.0
					falls = falls || at.tangents[k].n[i * m + j] < 0.0
				}
			}
		}
		blocked = blocked || (rises && falls)
	}
	if (blocked || columns.len > own) && !is_identity(at.tangents, still_ones, nc, own) {
		return by_variables(u, at, still_ones, own)
	}
	out.differenced = ['the unit']
	for j in columns {
		mut paths := []Path{len: at.inlets.len}
		mut most := 0.0
		for k, s in at.inlets {
			g := at.tangents[k]
			if still_ones[k] {
				continue
			}
			empty := s.total() == 0.0
			paths[k] = Path{
				n:    []f64{len: nc, init: g.n[index * m + j]}
				p:    g.p[j]
				t:    if empty { 0.0 } else { states[k].t[j] }
				h:    g.h[j]
				by_h: empty || (nc == 1 && s.result.phases.filter(it.fraction > 0.0).len > 1)
			}
			most = math.max(most, paths[k].size_of(s, flow))
		}
		d := difference(AlongInlets{u, at.fl, at.inlets, paths}, at.outcome, difference_step / most,
			at.once) or {
			return no_derivative(u.name, err)
		}
		mut row := []f64{len: m}
		row[j] = 1.0
		put(d.slope, row, at.outcome, mut out.outlets, mut out.energy)
		put(d.error, row, at.outcome, mut out.errors, mut out.energy_errors)
		if d.note != '' && d.note !in out.notes {
			out.notes << d.note
		}
	}
	return out
}

// none_moving is a unit's derivatives before any is known.
fn none_moving(o Outcome, m int) UnitTangents {
	nc := o.outlets[0].flows.len
	return UnitTangents{
		outlets:       []Tangent{len: o.outlets.len, init: still(nc, m)}
		energy:        [][]f64{len: o.energy.len, init: []f64{len: m}}
		errors:        []Tangent{len: o.outlets.len, init: still(nc, m)}
		energy_errors: [][]f64{len: o.energy.len, init: []f64{len: m}}
	}
}

// is_identity is whether the inlets' tangents are already their own
// variables, one a column.
fn is_identity(ts []Tangent, still_ones []bool, nc int, own int) bool {
	if ts[0].p.len != own {
		return false
	}
	mut at := 0
	for k, g in ts {
		if still_ones[k] {
			continue
		}
		one := own_variables(nc, own, at)
		if g.n != one.n || g.p != one.p || g.h != one.h {
			return false
		}
		at += nc + 2
	}
	return true
}

// own_variables is a stream's tangent by its own flows, P and enthalpy, from
// column at on.
fn own_variables(nc int, m int, at int) Tangent {
	mut t := still(nc, m)
	for i in 0 .. nc {
		t.n[i * m + at + i] = 1.0
	}
	t.p[at + nc] = 1.0
	t.h[at + nc + 1] = 1.0
	return t
}

// by_variables differences a unit by its moving inlets' own variables, then
// takes the chain rule.
fn by_variables(u Unit, at Moving, still_ones []bool, own int) !UnitTangents {
	nc, m := at.outcome.outlets[0].flows.len, at.m
	mut ts := []Tangent{cap: at.inlets.len}
	mut rows := [][]f64{cap: own}
	for k, g in at.tangents {
		if still_ones[k] {
			ts << still(nc, own)
			continue
		}
		ts << own_variables(nc, own, rows.len)
		for i in 0 .. nc {
			rows << g.n[i * m..(i + 1) * m].clone()
		}
		rows << g.p
		rows << g.h
	}
	d := differenced(u, Moving{
		...at
		tangents: ts
		m:        own
	})!
	mut out := none_moving(at.outcome, m)
	out.differenced = d.differenced.clone()
	out.notes = d.notes.clone()
	for q, row in rows {
		put(column_of(d.outlets, d.energy, q), row, at.outcome, mut out.outlets, mut out.energy)
		put(column_of(d.errors, d.energy_errors, q), row.map(math.abs(it)), at.outcome, mut
			out.errors, mut out.energy_errors)
	}
	return out
}

// column_of is one column of a unit's tangents, in vector's order.
fn column_of(outlets []Tangent, energy [][]f64, j int) []f64 {
	mut out := []f64{}
	for t in outlets {
		m := t.p.len
		for q := j; q < t.n.len; q += m {
			out << t.n[q]
		}
		out << t.p[j]
		out << t.h[j]
	}
	for e in energy {
		out << e[j]
	}
	return out
}
