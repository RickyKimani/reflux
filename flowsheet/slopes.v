module flowsheet

import expr
import math
import numeric

// A solved flowsheet's exact derivatives (M13's D2 and D11): how anything an
// expression reads moves with any of the file's inputs, its recycles closed and
// its specs met as the input moves. Nothing is solved again. What a block's
// tears and specs' values do is the answer of one linear system, the matrix
// Newton's step has (newton.v), and the rest is the chain rule (carry.v).

// Slope is an expression's derivative by one input.
pub struct Slope {
pub:
	value f64
	// differenced names the units this one has anything of from differences,
	// each with what was differenced, and error is its estimate then. Both are
	// empty where all of it is exact.
	differenced []string
	error       f64
	notes       []string // where it's one side's alone (D7)
	reason      string   // why there's none, else ''
}

// slopes are the derivatives of exprs by each of the file's inputs, at sol, the
// solution of this file as it stands: by input, each expression's. It fails
// where a unit has no derivative at its answer. An input that a spec varies is
// the spec's to say, so nothing moves with it.
pub fn (l Loaded) slopes(sol Solution, inputs []Input, exprs []expr.Expr) ![][]Slope {
	if inputs.any(it.of_petroleum()) {
		return l.slopes_but_petroleum(sol, inputs, exprs)
	}
	mut s := l.at_solution(sol)!
	np := inputs.len
	mut moving := []MovingInput{}
	for j, input in inputs {
		moving << MovingInput{
			input: input
			row:   column(np, j)
		}
	}
	mut c := s.through(sol.plan.blocks, Carry{
		m:      np
		inputs: moving
		edges:  true
	})!
	// Each error a unit's differences may have, and what it does to all after.
	mut wrong := []Disturbed{}
	mut by := [][]f64{}
	for part in c.parts {
		vectors := [][]f64{len: np, init: column_of(part.errors, part.energy, index)}
		for q in 0 .. vectors[0].len {
			row := vectors.map(it[q])
			if row.any(it != 0.0) {
				wrong << Disturbed{part.unit, q, part.what}
				by << row
			}
		}
	}
	mut off := Carry{}
	if wrong.len > 0 {
		off = s.through(sol.plan.blocks, Carry{
			m:         wrong.len
			disturbed: wrong
		})!
	}
	// Which units come after each edge, whose outcomes it may bend. A 0 there is
	// one side's as much as any other value is.
	after := c.notes.map(l.after(it.unit)!)
	behind := c.ties.map(l.after(it.unit)!)
	mut out := [][]Slope{len: np, init: []Slope{cap: exprs.len}}
	for e in exprs {
		from := l.read_from(e)
		row := s.slope_row(l.variables, e, mut c) or {
			for j in 0 .. np {
				out[j] << no_slope(err.msg())
			}
			continue
		}
		mut much := []f64{}
		mut why := ''
		if wrong.len > 0 {
			much = s.slope_row(l.variables, e, mut off) or {
				why = err.msg()
				[]f64{}
			}
		}
		for j in 0 .. np {
			if why != '' {
				out[j] << no_slope(why)
				continue
			}
			mut parted := ''
			for q, tie in c.ties {
				if tie.apart(c, s.nc, j) && from.any(behind[q][it]) {
					parted = '${inputs[j].key} moves one of the inlets of ${s.sheet.units[tie.unit].unit.name} that are at its lowest pressure, ${s.streams[tie.inlets[0]].p / 1e5:.4g} bar, and not the others'
				}
			}
			if parted != '' {
				out[j] << no_slope(parted)
				continue
			}
			mut most := 0.0
			mut named := []string{}
			for d, g in much {
				if g == 0.0 || by[d][j] == 0.0 {
					continue
				}
				most += math.abs(g) * by[d][j]
				what := '${s.sheet.units[wrong[d].unit].unit.name} (${wrong[d].what.join(', ')})'
				if what !in named {
					named << what
				}
			}
			mut notes := []string{}
			for q, note in c.notes {
				if note.by[j] && from.any(after[q][it]) && note.text !in notes {
					notes << note.text
				}
			}
			out[j] << Slope{
				value:       row[j]
				differenced: named
				error:       most
				notes:       notes
			}
		}
	}
	return out
}

// slopes_but_petroleum are slopes where some of the inputs are what petroleum cuts are
// made from: every stream's properties move with those, which nothing here follows.
fn (l Loaded) slopes_but_petroleum(sol Solution, inputs []Input, exprs []expr.Expr) ![][]Slope {
	rest := inputs.filter(!it.of_petroleum())
	found := if rest.len > 0 { l.slopes(sol, rest, exprs)! } else { [][]Slope{} }
	mut out := [][]Slope{cap: inputs.len}
	mut next := 0
	for input in inputs {
		if input.of_petroleum() {
			out << []Slope{len: exprs.len, init: no_slope("every stream's properties move with ${input.key}, which no unit's own derivatives follow")}
			continue
		}
		out << found[next]
		next++
	}
	return out
}

fn no_slope(why string) Slope {
	return Slope{
		value:  math.nan()
		error:  math.nan()
		reason: why
	}
}

// slope_row is how one expression moves, each of it finite.
fn (s Solver) slope_row(v Variables, e expr.Expr, mut c Carry) ![]f64 {
	row := s.expression_rows(v, [e], mut c)![0]
	if !row.all(math.is_finite(it)) {
		return error('its derivative is infinite here')
	}
	return row
}

// at_solution is a solver as it was when it finished with sol: each unit's run,
// each stream, and the file with its specs' values.
fn (l Loaded) at_solution(sol Solution) !Solver {
	mut now := l
	if l.specs.len > 0 {
		now = l.with(l.specs.map(it.input), sol.specs.map(it.value))!
	}
	mut s := Solver{
		sheet:   now.sheet
		fl:      l.fluid
		params:  l.params
		nc:      l.fluid.model.components().len
		runs:    sol.units
		streams: sol.streams.clone()
		file:    l
		now:     now
		values:  sol.specs.map(it.value)
	}
	s.join_up()
	return s
}

// Disturbed is a unit's outcome moving by itself, in one of its places in
// vector's order: what an error in its derivatives does to all after it.
struct Disturbed {
	unit  int
	place int
	what  []string
}

// OneSided is a derivative of one side's alone (D7): the unit it's of, or the
// one that takes a feed, and which columns move it.
struct OneSided {
	unit int
	text string
	by   []bool
}

// Tie is a unit with more than one inlet at the lowest pressure, which sets its
// own, by their streams' names.
struct Tie {
	unit   int
	inlets []string
}

// apart is whether a tie's inlets move apart with column j. If they do, the
// unit's pressure follows one above and another below, and with two such units
// a choice for each alone could be neither side's.
fn (t Tie) apart(c Carry, nc int, j int) bool {
	p := t.inlets.map(c.stream(it, nc).p[j])
	return p.any(math.abs(it - p[0]) > 1e-9 * (math.abs(it) + math.abs(p[0])))
}

// after is which units a unit's outcome reaches, itself among them, along the
// streams and through the specs that read them.
fn (l Loaded) after(unit int) ![]bool {
	links := l.links()!
	mut reached := []bool{len: l.sheet.units.len}
	mut next := [unit]
	for next.len > 0 {
		i := next.pop()
		if reached[i] {
			continue
		}
		reached[i] = true
		for k, p in l.sheet.units {
			if p.inlets.any(it in l.sheet.units[i].outlets) {
				next << k
			}
		}
		for link in links {
			if link.from == i {
				next << link.to
			}
		}
	}
	return reached
}

// touched is which columns move a unit's or a feed's inlets or inputs.
fn (c Carry) touched(tangents []Tangent, mine []MovingInput) []bool {
	mut out := []bool{len: c.m}
	for j in 0 .. c.m {
		out[j] = tangents.any(it.moves(j)) || mine.any(it.row[j] != 0.0)
	}
	return out
}

// column is one row of m, 1 at j.
fn column(m int, j int) []f64 {
	mut row := []f64{len: m}
	row[j] = 1.0
	return row
}

// through carries what moves through every block in turn, each one's tears and
// specs' values solved for: with y those and x what moves, the block's equations
// stay met, R_y·dy + R_x·dx = 0.
fn (mut s Solver) through(blocks []Block, from Carry) !Carry {
	mut done := from
	s.carry_feeds(mut done)!
	for b in blocks {
		if b.tears.len == 0 && b.specs.len == 0 {
			s.carry(b.units, mut done)!
			continue
		}
		if b.specs.len == 0 && s.untouched(b, done) {
			continue
		}
		s.block = b
		s.flow, s.t_in = s.entering(b)
		scale, width := s.tear_scales(), s.spec_widths(b)
		size, m := scale.len + width.len, done.m + scale.len + width.len
		mut wide := done.widened(m, scale.len)
		wide.inputs << s.spec_inputs(b, done.m + scale.len, m)
		s.carry_feeds(mut wide)!
		s.carry_loops(mut wide)!
		s.seed_tears(b.tears, done.m, mut wide)
		s.carry(b.units, mut wide)!
		rows := s.closing(b, done.m, true, mut wide)!
		lu := numeric.lu_factor(square(rows, m, done.m, scale, width), size) or {
			return FlowsheetError{
				kind:   .no_convergence
				reason: 'the derivatives of ${b.units.map(s.sheet.units[it].unit.name).join(', ')} have no one answer: ${err.msg()}'
			}
		}
		// dy, a row for each of the block's unknowns.
		mut dy := []f64{len: size * done.m}
		for j in 0 .. done.m {
			f := []f64{len: size, init: rows[index * m + j] / (if index < scale.len {
				scale[index]
			} else {
				1.0
			})}
			for q, x in lu.solve(f)! {
				dy[q * done.m + j] = -x * if q < scale.len {
					scale[q]
				} else {
					width[q - scale.len]
				}
			}
		}
		s.narrow(b, wide, dy, mut done)
	}
	return done
}

// untouched is whether nothing that moves reaches a block.
fn (s Solver) untouched(b Block, c Carry) bool {
	return s.fed(b).all(c.stream(it, s.nc).is_still())
		&& !c.inputs.any((it.input.table == 'unit' && it.input.index in b.units)
			|| (it.input.table == 'loop' && it.input.index in b.loops))
		&& !c.disturbed.any(it.unit in b.units)
}

// spec_widths are the ranges a block's specs' values are looked for in, the
// scales of theirs.
fn (s Solver) spec_widths(b Block) []f64 {
	l := s.file or { return [] }
	return b.specs.map(l.specs[it].hi - l.specs[it].lo)
}

// spec_inputs are what a block's specs vary, each moving with a column of its
// own of m, from column at on.
fn (s Solver) spec_inputs(b Block, at int, m int) []MovingInput {
	l := s.file or { return [] }
	mut out := []MovingInput{}
	for j, k in b.specs {
		out << MovingInput{
			input: Input{
				...l.specs[k].input
				value: s.values[k]
			}
			row:   column(m, at + j)
		}
	}
	return out
}

// square is the part of a block's equations' derivatives that's its own
// unknowns', from column at on of m, both scaled: a tear's equation as its
// variable is, a spec's as closing has it.
fn square(rows []f64, m int, at int, scale []f64, width []f64) []f64 {
	size, nt := scale.len + width.len, scale.len
	mut jac := []f64{len: size * size}
	for i in 0 .. size {
		for j in 0 .. size {
			x := rows[i * m + at + j] * if j < nt { scale[j] } else { width[j - nt] }
			jac[i * size + j] = if i < nt { x / scale[i] } else { x }
		}
	}
	return jac
}

// widened is what's been carried so far with room for m columns, a block's
// tears' the first of the new.
fn (c Carry) widened(m int, tears int) Carry {
	mut out := Carry{
		m:         m
		loop:      c.m
		tears:     tears
		edges:     c.edges
		disturbed: c.disturbed
		inputs:    c.inputs.map(MovingInput{
			input: it.input
			row:   wider(it.row, c.m, m)
		})
	}
	for name, g in c.streams {
		out.streams[name] = Tangent{
			n: wider(g.n, c.m, m)
			p: wider(g.p, c.m, m)
			h: wider(g.h, c.m, m)
		}
	}
	for i, rows in c.energy {
		out.energy[i] = rows.map(wider(it, c.m, m))
	}
	return out
}

// wider is rows of `from` with columns of zeros after, `to` in all.
fn wider(x []f64, from int, to int) []f64 {
	mut out := []f64{len: x.len / from * to}
	for q, v in x {
		out[q / from * to + q % from] = v
	}
	return out
}

// narrow takes a block's streams, energies, errors and edges back to what moves
// outside it, its own unknowns moving by dy.
fn (s Solver) narrow(b Block, wide Carry, dy []f64, mut done Carry) {
	m := done.m
	mut names := []string{}
	for i in b.units {
		names << s.sheet.units[i].outlets
		done.energy.delete(i)
		if rows := wide.energy[i] {
			done.energy[i] = rows.map(chained(it, wide.m, m, dy))
		}
	}
	for x in wide.inputs {
		if x.input.table == 'feed' {
			names << x.input.name
		}
	}
	for name in names {
		if g := wide.streams[name] {
			done.streams[name] = g.chained(m, dy)
		}
	}
	size := dy.map(math.abs(it))
	for part in wide.parts {
		done.parts << Inexact{
			...part
			errors: part.errors.map(it.chained(m, size))
			energy: part.energy.map(chained(it, wide.m, m, size))
		}
	}
	done.ties << wide.ties
	for note in wide.notes {
		mut by := note.by[..m].clone()
		for q in 0 .. wide.m - m {
			for j in 0 .. m {
				by[j] = by[j] || (note.by[m + q] && dy[q * m + j] != 0.0)
			}
		}
		done.notes << OneSided{note.unit, note.text, by}
	}
}

// chained is rows of `from` columns taken to their first `to`, the rest moving
// with those by dy.
fn chained(x []f64, from int, to int, dy []f64) []f64 {
	mut out := []f64{len: x.len / from * to}
	for i in 0 .. x.len / from {
		for j in 0 .. to {
			out[i * to + j] = x[i * from + j]
		}
		for q in 0 .. from - to {
			v := x[i * from + to + q]
			if v == 0.0 {
				continue
			}
			for j in 0 .. to {
				out[i * to + j] += v * dy[q * to + j]
			}
		}
	}
	return out
}

fn (t Tangent) chained(to int, dy []f64) Tangent {
	m := t.p.len
	return Tangent{
		n: chained(t.n, m, to, dy)
		p: chained(t.p, m, to, dy)
		h: chained(t.h, m, to, dy)
	}
}
