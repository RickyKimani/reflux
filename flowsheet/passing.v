module flowsheet

import expr
import flash
import math
import thermo

// A flowsheet's units taken one at a time (M13 step 12), by whoever knows what goes
// into them: at an instant of a run, what the vessels hold sets what leaves them,
// and the rest is calculated from that in the order it's asked for, with how each
// stream moves carried along as Newton's and a study's are (carry.v).

// VesselMoves is how what a vessel holds moves, a column for each of m things.
pub struct VesselMoves {
pub:
	t      []f64
	p      []f64
	level  []f64
	amount []f64
}

// Passing is the units of a file on their way through an instant.
pub struct Passing {
mut:
	s Solver
	c Carry
}

// passing is a file's units with nothing calculated.
pub fn (l Loaded) passing() Passing {
	mut s := Solver{
		sheet:  l.sheet
		fl:     l.fluid
		params: l.params
		nc:     l.fluid.model.components().len
		runs:   []UnitResult{len: l.sheet.units.len}
	}
	s.join_up()
	return Passing{
		s: s
	}
}

// begin starts an instant, with the file as it is then, m things that move, and the
// file's inputs that do. With m 0 nothing is differentiated.
pub fn (mut p Passing) begin(now Loaded, m int, inputs []MovingInput) {
	p.s.sheet = Flowsheet{
		units: now.sheet.units.clone()
		feeds: now.sheet.feeds.clone()
		loops: now.sheet.loops.clone()
	}
	p.s.now = Loaded{
		...now
		sheet: p.s.sheet
	}
	p.s.streams = map[string]Stream{}
	p.s.jumps = map[string]f64{}
	p.c = Carry{
		m:      m
		inputs: inputs
		once:   true
	}
}

// feed is feed i as the file has it now.
pub fn (mut p Passing) feed(i int) ! {
	feed := p.s.sheet.feeds[i]
	mut g := still(p.s.nc, p.c.m)
	mine := p.c.inputs.filter(it.input.table == 'feed' && it.input.index == i)
	if mine.len > 0 {
		if l := p.s.now {
			g, _ = l.feed_tangent(i, p.c.m, mine, false)!
		}
	}
	p.put(feed.name, feed.stream, g)
}

// put is a stream from outside the units, and how it moves.
pub fn (mut p Passing) put(name string, s Stream, g Tangent) {
	p.s.streams[name] = s
	p.c.streams[name] = g
	p.c.states.delete(name)
}

// stream is a stream made so far, and how it moves.
pub fn (p Passing) stream(name string) (Stream, Tangent) {
	return p.s.streams[name], p.c.stream(name, p.s.nc)
}

// fluid is the fluid a stream is in.
pub fn (p Passing) fluid(name string) thermo.Fluid {
	return p.s.stream_fluid(name)
}

// state is how a stream's T, phases and volumes move.
pub fn (mut p Passing) state(name string) !flash.Tangents {
	return p.s.state_of(name, mut p.c)!
}

// run calculates unit i from its inlets, its balances checked. With nothing going into
// it, nothing comes out.
pub fn (mut p Passing) run(i int) ! {
	placed := p.s.sheet.units[i]
	if placed.inlets.all(p.s.streams[it].total() == 0.0) {
		p.idle(i)!
		return
	}
	for name in placed.outlets {
		p.c.states.delete(name)
	}
	p.s.pass(Block{ units: [i] })!
	b := p.s.runs[i].balance()
	if !(b.component <= unit_tolerance) || !(b.energy <= unit_tolerance) {
		return FlowsheetError{
			kind:   .unbalanced
			unit:   placed.unit.name
			reason: 'it closes to ${b.component} of its flow and ${b.energy} of F·RT'
		}
	}
	if p.c.m > 0 {
		p.s.carry([i], mut p.c)!
	}
}

// turn is how streams and the units between them move once their flow does: worked out
// with the last of the m things that move being their flow itself, which now moves by
// dw with the others and not on its own.
pub fn (mut p Passing) turn(names []string, units []int, dw []f64) {
	m := p.c.m
	for name in names {
		g := p.c.stream(name, p.s.nc)
		p.c.streams[name] = Tangent{
			n: turned(g.n, m, dw)
			p: turned(g.p, m, dw)
			h: turned(g.h, m, dw)
		}
		p.c.states.delete(name)
	}
	for i in units {
		p.c.energy[i] = p.c.energy[i].map(turned(it, m, dw))
	}
}

// turned is rows of m with the last column's share of the others put into them.
fn turned(rows []f64, m int, dw []f64) []f64 {
	mut out := rows.clone()
	for q in 0 .. rows.len / m {
		own := rows[q * m + m - 1]
		for j in 0 .. m - 1 {
			out[q * m + j] += own * dw[j]
		}
		out[q * m + m - 1] = 0.0
	}
	return out
}

// run_valve is run for a valve, to an outlet pressure that moves by row, with head Pa
// of liquid standing over it.
pub fn (mut p Passing) run_valve(i int, outlet_p f64, row []f64, head f64) ! {
	u := p.s.sheet.units[i].unit
	mut near := ?flash.FlashResult(none)
	last := p.s.runs[i].outlets
	if last.len == 1 && last[0].total() > 0.0 {
		near = last[0].result
	}
	if u is Valve {
		p.s.sheet.units[i] = Placed{
			...p.s.sheet.units[i]
			unit: Valve{
				...u
				mode:  .outlet_p
				value: outlet_p
				head:  head
				near:  near
			}
		}
		if l := p.s.now {
			p.s.now = Loaded{
				...l
				sheet: p.s.sheet
			}
		}
		p.c.inputs = p.c.inputs.filter(!(it.input.table == 'unit' && it.input.index == i))
		p.c.inputs << MovingInput{
			input: Input{
				table: 'unit'
				name:  u.name
				index: i
				path:  'outlet_P'
				value: outlet_p
			}
			row:   row
		}
		p.run(i)!
	}
}

// idle is a unit with nothing going into it. What would come out of it, were there a
// little, is what it does to a stream like its first inlet: only a unit of one inlet
// says so.
fn (mut p Passing) idle(i int) ! {
	placed := p.s.sheet.units[i]
	inlets := placed.inlets.map(p.s.streams[it])
	empty := inlets[0] or { return bad_spec(placed.unit.name, 'nothing goes into it') }
	lowest := inlets.map(it.p).sorted(a < b)[0]
	mut outlets := []Stream{cap: placed.outlets.len}
	for name in placed.outlets {
		out := Stream{
			...empty
			p: lowest
		}
		p.put(name, out, still(p.s.nc, p.c.m))
		outlets << out
	}
	u := placed.unit
	energy := if u is Energies {
		u.energy_ports().map(EnergyStream{it, 0.0})
	} else {
		[]EnergyStream{}
	}
	p.s.runs[i] = UnitResult{
		name:    u.name
		inlets:  inlets
		outlets: outlets
		energy:  energy
	}
	p.c.energy[i] = [][]f64{len: energy.len, init: []f64{len: p.c.m}}
}

// entering is a vessel's inlets, in its own model, and how they move. Its outlets are
// put already, and what it holds is given with them.
pub fn (mut p Passing) entering(i int) !([]Stream, []Tangent) {
	placed := p.s.sheet.units[i]
	inlets := p.s.crossed(i, placed.inlets.map(p.s.streams[it]))!
	p.s.runs[i] = UnitResult{
		...p.s.runs[i]
		name:    placed.unit.name
		inlets:  inlets
		outlets: placed.outlets.map(p.s.streams[it])
	}
	mut tangents := []Tangent{cap: inlets.len}
	if p.c.m > 0 {
		for k, name in placed.inlets {
			tangents << p.s.entering_tangent(i, k, name, p.c)!
		}
	}
	return inlets, tangents
}

// holds is what vessel i holds now, and how it moves.
pub fn (mut p Passing) holds(i int, state VesselState, moves VesselMoves) {
	p.s.runs[i] = UnitResult{
		name:   p.s.sheet.units[i].unit.name
		vessel: state
	}
	p.c.vessels[i] = moves
}

// takes is the energy vessel i takes, and how that moves.
pub fn (mut p Passing) takes(i int, energy []EnergyStream, rows [][]f64) {
	p.s.runs[i] = UnitResult{
		...p.s.runs[i]
		energy: energy
	}
	p.c.energy[i] = rows
}

// added is the energy the units and the crossings between models take in all, W, and
// how it moves: but for a crossing's, which is as it was.
pub fn (p Passing) added() (f64, []f64) {
	mut q := 0.0
	mut row := []f64{len: p.c.m}
	for i, r in p.s.runs {
		q += added(r.energy)
		for own in p.c.energy[i] {
			for j, x in own {
				row[j] += x
			}
		}
	}
	for _, jump in p.s.jumps {
		q += jump
	}
	return q, row
}

// values are what expressions over the file's variables are now, or why there's none.
pub fn (p Passing) values(exprs []expr.Expr) []Known {
	l := p.s.now or { return [] }
	x, why := l.variables.fill(p.s.streams, p.s.runs)
	mut out := []Known{cap: exprs.len}
	for e in exprs {
		v := e.value(&no_definitions, x, why) or {
			out << Known{math.nan(), err.msg()}
			continue
		}
		out << Known{v, ''}
	}
	return out
}

// held_alone is whether an expression reads nothing but what vessels hold, which is
// known before anything flows.
pub fn (l Loaded) held_alone(e expr.Expr) bool {
	for n in e.nodes {
		if n.kind in [.var, .member] && l.variables.slots[n.index].measure !in held_measures {
			return false
		}
	}
	return true
}

// Known is an expression's value, or NaN with why it has none.
pub struct Known {
pub:
	value f64
	why   string
}

// rows are how expressions move.
pub fn (mut p Passing) rows(exprs []expr.Expr) ![][]f64 {
	l := p.s.now or { return [][]f64{} }
	return p.s.expression_rows(l.variables, exprs, mut p.c)!
}

// solution is the instant as a solution, for its streams and what its units did.
pub fn (p Passing) solution() Solution {
	return Solution{
		streams:  p.s.streams.clone()
		units:    p.s.runs.clone()
		products: p.s.sheet.products()
	}
}
