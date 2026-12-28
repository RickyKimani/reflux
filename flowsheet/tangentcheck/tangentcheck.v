// Module tangentcheck is the tests' own: it holds a unit's exact derivatives
// (M13's criterion 3) two ways, against differences of the unit alone and
// against what it conserves. Units are in flowsheet, columns and reactors, so
// it stands beside them all.
module tangentcheck

import flowsheet
import math
import thermo

// Worst is the largest gap between a unit's exact derivatives and its
// differences, each over the size of what moves and of what it moves, and
// where.
pub struct Worst {
pub mut:
	off      f64
	where    string
	conserve f64 // what its outlets' derivatives leave of its inlets'
	margin   f64 // the least of the differences' estimates over the gap, where one shows
}

// Limits are what a unit is held to.
@[params]
pub struct Limits {
pub:
	off      f64 = 1e-6
	conserve f64 = 2e-15
	// skip are the inputs whose differences aren't to be had: a splitter's
	// fractions, one of which moved alone no longer adds up to 1.
	skip []string = ['fractions[0]', 'fractions[1]', 'fractions[2]']
}

// variables is a stream's tangent by its own flows, P and enthalpy, from
// column at on.
pub fn variables(nc int, m int, at int) flowsheet.Tangent {
	mut t := flowsheet.still(nc, m)
	for i in 0 .. nc {
		t.n[i * m + at + i] = 1.0
	}
	t.p[at + nc] = 1.0
	t.h[at + nc + 1] = 1.0
	return t
}

// one_at is a row of m with a 1.
pub fn one_at(m int, at int) []f64 {
	mut out := []f64{len: m}
	out[at] = 1.0
	return out
}

// sizes are what a unit's vector is measured by: its flow, P and F·RT.
fn sizes(o flowsheet.Outcome, flow f64, p f64, t f64) []f64 {
	mut out := []f64{}
	for s in o.outlets {
		out << []f64{len: s.flows.len, init: flow}
		out << p
		out << flow * thermo.r_gas * t
	}
	for _ in o.energy {
		out << flow * thermo.r_gas * t
	}
	return out
}

// column_of is one column of a unit's tangents, each outlet's flows, P and
// enthalpy and then each energy stream.
fn column_of(outlets []flowsheet.Tangent, energy [][]f64, j int) []f64 {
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

// unit compares one unit of a file on these inlets: by each inlet's own
// variables and by each of its inputs.
pub fn unit(l flowsheet.Loaded, i int, inlets []flowsheet.Stream, limits Limits) !Worst {
	p := l.sheet.units[i]
	fl := p.fluid or { l.fluid }
	o := p.unit.calculate(fl, inlets)!
	keys := l.inputs_of(p.unit.name)
	nc := o.outlets[0].flows.len
	own := inlets.len * (nc + 2)
	at := flowsheet.Moving{
		fl:       fl
		inlets:   inlets
		outcome:  o
		m:        own + keys.len
		tangents: []flowsheet.Tangent{len: inlets.len, init: variables(nc, own + keys.len, index * (nc + 2))}
	}
	moving := []flowsheet.MovingInput{len: keys.len, init: flowsheet.MovingInput{keys[index], one_at(at.m,
		own + index)}}
	mine := l.unit_tangents(i, at, moving)!
	assert mine.differenced == [], '${p.unit.name}: ${mine.differenced}, ${mine.notes}'
	theirs := l.unit_differences(i, at, [])!
	mut flow, mut t := 0.0, 0.0
	for s in inlets {
		flow += s.total()
		t = math.max(t, s.t)
	}
	size := sizes(o, flow, inlets[0].p, t)
	// A unit that reacts says what it conserves, its elements.
	kept := if o.conserved.len > 0 {
		o.conserved
	} else {
		[][]f64{len: nc, init: one_at(nc, index)}
	}
	mut worst := Worst{
		margin: 1e9
	}
	for j in 0 .. at.m {
		got := column_of(mine.outlets, mine.energy, j)
		mut want := column_of(theirs.outlets, theirs.energy, j)
		mut est := column_of(theirs.errors, theirs.energy_errors, j)
		by := match true {
			j >= own { math.abs(keys[j - own].value) }
			j % (nc + 2) < nc { flow }
			j % (nc + 2) == nc { inlets[0].p }
			else { flow * thermo.r_gas * t }
		}
		name := if j >= own { keys[j - own].path } else { 'inlet ${j / (nc + 2)}, ${j % (nc + 2)}' }
		if j >= own {
			if by == 0.0 || name in limits.skip {
				continue
			}
			g := l.unit_differences(i, flowsheet.Moving{
				...at
				m:        1
				tangents: []flowsheet.Tangent{len: inlets.len, init: flowsheet.still(nc, 1)}
			}, [flowsheet.MovingInput{keys[j - own], [1.0]}])!
			want = column_of(g.outlets, g.energy, 0)
			est = column_of(g.errors, g.energy_errors, 0)
		}
		for k, x in got {
			a, b := x * by / size[k], want[k] * by / size[k]
			e := math.abs(a - b) / math.max(math.abs(b), 0.01)
			if !(e <= worst.off) {
				worst.off = e
				worst.where = '${name}, row ${k}: ${x} against ${want[k]} ± ${est[k]:.1e}'
			}
			if e > 1e-9 {
				worst.margin = math.min(worst.margin, est[k] / math.abs(x - want[k]))
			}
		}
		// What goes in comes out: every component, or element, and energy.
		for e in kept {
			mut left, mut most := 0.0, flow / by
			for c in 0 .. nc {
				for s in mine.outlets {
					left += e[c] * s.n[c * at.m + j]
					most = math.max(most, math.abs(e[c] * s.n[c * at.m + j]))
				}
				for s in at.tangents {
					left -= e[c] * s.n[c * at.m + j]
				}
			}
			worst.conserve = math.max(worst.conserve, math.abs(left) / most)
		}
		mut left, mut most := 0.0, flow * thermo.r_gas * t / by
		for s in mine.outlets {
			left += s.h[j]
			most = math.max(most, math.abs(s.h[j]))
		}
		for s in at.tangents {
			left -= s.h[j]
		}
		for e in mine.energy {
			left -= e[j]
			most = math.max(most, math.abs(e[j]))
		}
		worst.conserve = math.max(worst.conserve, math.abs(left) / most)
	}
	return worst
}

// hold compares every unit of a solved file, each within the limits given
// by its name, or by '': its derivatives within them, what it conserves
// conserved, and no difference further from them than its estimate.
pub fn hold(l flowsheet.Loaded, name string, limits map[string]Limits) ! {
	sol := l.solve()!
	for i, r in sol.units {
		limit := limits[r.name] or { limits[''] }
		w := unit(l, i, r.inlets, limit)!
		println('${name}, ${r.name} (${l.types[i]}): ${w.off:.1e}, conserved to ${w.conserve:.1e}, margin ${w.margin:.1f}; ${w.where}')
		assert w.off <= limit.off, '${name}, ${r.name}: ${w.where}'
		assert w.conserve <= limit.conserve, '${name}, ${r.name}'
		assert w.margin >= 1.0, '${name}, ${r.name}: ${w.where}'
	}
}
