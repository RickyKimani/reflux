module flowsheet

import expr
import flash

// Tangents carried through a calculated flowsheet (M13's D2): from what
// moves, a feed's or a unit's input, a tear or a spec's value, to every
// stream and energy stream, a unit at a time in the order the units were
// calculated, and from those to any expression over them. Newton's matrix is
// made of these (newton.v), and so is a study's sensitivity (slopes.v).

// Carry is how what's been reached so far moves, a column for each of m
// things. A stream it hasn't doesn't move.
struct Carry {
	m     int
	loop  int  // the first column of the tears' variables of the block in hand
	tears int  // and how many they are, 0 with none
	edges bool // whether to say where a derivative is one side's (D7)
	once  bool // Moving's
	// disturbed are units' outcomes moving by themselves, a column for each.
	disturbed []Disturbed
mut:
	inputs  []MovingInput // the file's inputs that move
	streams map[string]Tangent
	loops   map[string][]f64 // how what a closed loop is given moves, by its stream, as a Tangent's n
	energy  map[int][][]f64  // by unit, a row for each of its energy streams, W
	states  map[string]flash.Tangents
	vessels map[int]VesselMoves // what the vessels of a run hold
	notes   []OneSided
	ties    []Tie
	parts   []Inexact
}

// Inexact is a unit whose derivatives came, in part or whole, from differences:
// what did, and their error's estimates, in the shape of the unit's outlets
// and energy streams.
struct Inexact {
	unit   int
	what   []string
	errors []Tangent
	energy [][]f64
}

// outcome is what the unit calculated, as its derivatives take it.
fn (r UnitResult) outcome() Outcome {
	return Outcome{
		outlets:   r.outlets
		energy:    r.energy
		conserved: r.conserved
		profile:   r.profile
		warnings:  r.warnings
		column:    r.column
		shortcut:  r.shortcut
		exchanger: r.exchanger
		extractor: r.extractor
		pipe:      r.pipe
		yields:    r.yields
	}
}

// stream is how a stream moves.
fn (c Carry) stream(name string, nc int) Tangent {
	return c.streams[name] or { still(nc, c.m) }
}

// carry_feeds is how the feeds that have an input moving move.
fn (s Solver) carry_feeds(mut c Carry) ! {
	l := s.now or { return }
	for i, feed in s.sheet.feeds {
		mine := c.inputs.filter(it.input.table == 'feed' && it.input.index == i)
		if mine.len == 0 {
			continue
		}
		g, notes := l.feed_tangent(i, c.m, mine, c.edges)!
		c.streams[feed.name] = g
		for note in notes {
			c.notes << OneSided{s.takers[feed.name], 'feed ${feed.name}: ${note}', c.touched([], mine)}
		}
	}
}

// carry_loops is how what goes round each closed loop moves, where an input of its own
// does.
fn (s Solver) carry_loops(mut c Carry) ! {
	l := s.now or { return }
	for i, x in s.sheet.loops {
		mine := c.inputs.filter(it.input.table == 'loop' && it.input.index == i)
		if mine.len > 0 {
			c.loops[x.stream] = l.loop_flows_tangent(i, c.m, mine)
		}
	}
}

// carry takes the tangents through units, as each was last calculated.
fn (s Solver) carry(units []int, mut c Carry) ! {
	for i in units {
		p := s.sheet.units[i]
		r := s.runs[i]
		mine := c.inputs.filter(it.input.table == 'unit' && it.input.index == i)
		mut tangents := []Tangent{cap: p.inlets.len}
		pushed := c.disturbed.any(it.unit == i)
		mut quiet := mine.len == 0
		for k, name in p.inlets {
			tangents << s.entering_tangent(i, k, name, c)!
			quiet = quiet && tangents[k].is_still()
		}
		if quiet && !pushed {
			for name in p.outlets {
				c.streams.delete(name)
			}
			c.energy.delete(i)
			continue
		}
		at := Moving{
			fl:       s.unit_fluid(i)
			inlets:   r.inlets
			tangents: tangents
			outcome:  r.outcome()
			m:        c.m
			loop:     c.loop
			tears:    c.tears
			edges:    c.edges
			once:     c.once
		}
		mut got := if quiet {
			none_moving(at.outcome, c.m)
		} else if other := r.stand {
			// What it does now isn't what it's asked, so none of its own keys move it.
			whole_unit(other, at)!
		} else if l := s.now {
			l.unit_tangents(i, at, mine)!
		} else {
			whole_unit(p.unit, at)!
		}
		if pushed {
			places := at.outcome.vector().len
			for j, d in c.disturbed {
				if d.unit == i {
					put(column(places, d.place), column(c.m, j), at.outcome, mut got.outlets, mut got.energy)
				}
			}
		}
		for k, name in p.outlets {
			c.streams[name] = got.outlets[k]
		}
		c.energy[i] = got.energy
		for note in got.notes {
			c.notes << OneSided{i, '${p.unit.name}: ${note}', c.touched(tangents, mine)}
		}
		if got.tied.len > 0 {
			c.ties << Tie{i, got.tied.map(p.inlets[it])}
		}
		if got.differenced.len > 0 {
			c.parts << Inexact{i, got.differenced, got.errors, got.energy_errors}
		}
	}
}

// is_still is whether nothing moves it.
fn (t Tangent) is_still() bool {
	return !t.n.any(it != 0.0) && !t.p.any(it != 0.0) && !t.h.any(it != 0.0)
}

// torn is a stream as the unit that takes it last had it: for a tear, a
// pass behind the one its maker gave.
fn (s Solver) torn(name string) Stream {
	return s.tears_from[name] or { s.streams[name] }
}

// entering_tangent is unit i's inlet k's tangent, in the unit's own model: a
// stream made in another is flashed again at its T and P (D16), so what
// crosses is its T's and P's tangents.
fn (s Solver) entering_tangent(i int, k int, name string, c Carry) !Tangent {
	g := c.stream(name, s.nc)
	if s.stream_model(name) == s.sheet.units[i].model || g.is_still() {
		return g
	}
	unit := s.sheet.units[i].unit.name
	x, y := s.torn(name), s.runs[i].inlets[k]
	if x.total() == 0.0 {
		return no_derivative(unit, error('${name} comes from another model, and has no flow to flash again'))
	}
	from := state_tangents(s.stream_fluid(name), x, g) or { return no_derivative(unit, err) }
	to := y.result.tangents(s.unit_fluid(i), y.total(), [flash.Held.p, .t]!, flash.Moves{g.n, g.p, from.t}) or {
		return no_derivative(unit, err)
	}
	return Tangent{
		n: g.n
		p: g.p
		h: to.h()
	}
}

// seed_tears makes a block's tears move, each variable of theirs (flows, P
// and molar H, as tear_values has them) a column of its own from column at
// on.
fn (s Solver) seed_tears(tears []string, at int, mut c Carry) {
	n := s.nc + 2
	for t, name in tears {
		x := s.torn(name)
		mut g := still(s.nc, c.m)
		for i in 0 .. s.nc {
			g.n[i * c.m + at + t * n + i] = 1.0
			g.h[at + t * n + i] = x.h
		}
		g.p[at + t * n + s.nc] = 1.0
		g.h[at + t * n + s.nc + 1] = x.total()
		c.streams[name] = g
	}
}

// closing is how a block's equations move, a row for each and m columns: how
// far each tear's variables come back from where they started, then each
// spec's two sides apart, over scale. The tears' own variables are the columns
// from at on.
fn (s Solver) closing(b Block, at int, specs bool, mut c Carry) ![]f64 {
	n := s.nc + 2
	nt := b.tears.len * n
	mut out := []f64{cap: (nt + b.specs.len) * c.m}
	for name in b.tears {
		g, made := c.stream(name, s.nc), s.streams[name]
		if s.given(name) == none {
			out << g.n
		} else {
			// What goes round a closed loop is given, so it's that its flows are held to.
			out << c.loops[name] or { []f64{len: s.nc * c.m} }
		}
		out << g.p
		out << molar(g, made)
	}
	for q in 0 .. nt {
		out[q * c.m + at + q] -= 1.0
	}
	if !specs || b.specs.len == 0 {
		return out
	}
	l := s.file or { return out }
	mut sides := []expr.Expr{}
	for k in b.specs {
		sides << l.specs[k].until.lhs
		sides << l.specs[k].until.rhs
	}
	rows := s.expression_rows(l.variables, sides, mut c)!
	for j, k in b.specs {
		_, _, scale := s.sides(k)!
		out << []f64{len: c.m, init: (rows[2 * j][index] - rows[2 * j + 1][index]) / scale}
	}
	return out
}

// molar is how a stream's molar enthalpy moves. An empty one's is its
// state's, which nothing on its way to it changes.
fn molar(g Tangent, s Stream) []f64 {
	total := s.total()
	if total == 0.0 {
		return []f64{len: g.p.len}
	}
	df := g.flow()
	return []f64{len: g.p.len, init: (g.h[index] - s.h * df[index]) / total}
}

// expression_rows is how each expression's value moves: its derivative by
// each variable it names, from its tape, times that variable's own.
fn (s Solver) expression_rows(v Variables, exprs []expr.Expr, mut c Carry) ![][]f64 {
	tape := expr.compile(v.context, &no_definitions, exprs)
	x, _ := v.fill(s.streams, s.runs)
	mut buf := tape.buffer()
	tape.eval(x, mut buf)
	mut by := []f64{len: exprs.len * tape.inputs}
	tape.gradient(mut buf, mut by)
	mut out := [][]f64{len: exprs.len, init: []f64{len: c.m}}
	for q in 0 .. tape.inputs {
		if !exprs_use(by, exprs.len, tape.inputs, q) {
			continue
		}
		row := s.slot_row(v.slots[q], mut c)!
		for k in 0 .. exprs.len {
			for j, d in row {
				out[k][j] += by[k * tape.inputs + q] * d
			}
		}
	}
	return out
}

// exprs_use is whether any expression moves with variable q.
fn exprs_use(by []f64, n int, inputs int, q int) bool {
	for k in 0 .. n {
		if by[k * inputs + q] != 0.0 {
			return true
		}
	}
	return false
}

// slot_row is how one of an expression's variables moves.
fn (s Solver) slot_row(slot Slot, mut c Carry) ![]f64 {
	if slot.measure == .energy {
		rows := c.energy[slot.unit] or { return []f64{len: c.m} }
		for k, e in s.runs[slot.unit].energy {
			if e.name == slot.energy {
				return rows[k]
			}
		}
		return []f64{len: c.m}
	}
	if slot.measure in held_measures {
		if v := c.vessels[slot.unit] {
			return match slot.measure {
				.held_t { v.t }
				.held_p { v.p }
				.level { v.level }
				else { v.amount }
			}
		}
		// A steady one's are its outlets'.
		for name in s.sheet.units[slot.unit].outlets {
			if s.streams[name].total() > 0.0 || slot.measure == .held_p {
				return s.slot_row(Slot{
					stream:  name
					measure: if slot.measure == .held_t { Measure.t } else { Measure.p }
				}, mut c)!
			}
		}
		return []f64{len: c.m}
	}
	name := slot.stream
	g, x := c.stream(name, s.nc), s.streams[name]
	if slot.measure == .n {
		return slot.flow_row(g.n, c.m)
	}
	if slot.measure == .p {
		return g.p
	}
	if slot.measure == .f {
		return g.flow()
	}
	total := x.total()
	if total == 0.0 && name in c.streams {
		// What makes it moves, and its T may, which its tangent can't say.
		return no_derivative('', error('${name} has no flow, so its state has none'))
	}
	if g.is_still() {
		return []f64{len: c.m}
	}
	df := g.flow()
	return match slot.measure {
		.h {
			molar(g, x)
		}
		.y {
			y := slot.flow(x.flows) / total
			dn := slot.flow_row(g.n, c.m)
			[]f64{len: c.m, init: (dn[index] - y * df[index]) / total}
		}
		.vf {
			mut vapour := []f64{len: c.m}
			for w, ph in s.state_of(name, mut c)!.phases {
				if x.result.phases[w].label == .vapor {
					for q, d in ph.n {
						vapour[q % c.m] += d
					}
				}
			}
			[]f64{len: c.m, init: (vapour[index] - x.beta * df[index]) / total}
		}
		else {
			s.state_of(name, mut c)!.t
		}
	}
}

// state_of is how a stream's T and phases move, kept for the next variable
// that asks.
fn (s Solver) state_of(name string, mut c Carry) !flash.Tangents {
	if got := c.states[name] {
		return got
	}
	got := state_tangents(s.stream_fluid(name), s.streams[name], c.stream(name, s.nc)) or {
		return no_derivative('', error('stream ${name}: ${err.msg()}'))
	}
	c.states[name] = got
	return got
}
