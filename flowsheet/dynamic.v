module flowsheet

import expr
import math
import quantity
import toml.ast

// ControllerPlan is a [controller.NAME] as read (M13's D21): a PID in the ISA
// standard's form, from what it reads to the input it moves.
pub struct ControllerPlan {
pub:
	name       string
	reads      expr.Expr
	unit       string // the reading's SI unit, '' for a pure number
	set_point  f64
	set_text   string // as the file writes it
	moves      Input
	moves_unit string // its SI unit
	// direct is whether what it moves rises as its reading does.
	direct     bool
	lo         f64 // the least and the most of what it moves
	hi         f64
	gain       f64 // of a reading over its range, in what it moves over lo to hi
	integral   f64 // s, or 0 with none
	derivative f64 // s
	low        f64 // the instrument's range
	high       f64
	lag        f64 // s: how slowly it hears a reading that isn't a vessel's own
	line       int
}

// DynamicPlan is a [dynamic.NAME] as read (M13's D22): how long, from where, what
// changes when, and what's kept.
pub struct DynamicPlan {
pub:
	name  string
	lasts f64 // s
	every f64 // s, between the times it keeps
	// steady starts it from the steady solution, and else each vessel from its own
	// start.
	steady  bool
	changes []Change
	record  []Output
	tol     f64
	line    int
}

// Change is one thing a run changes: an input of the file, or a controller's set
// point, at a time, in a step or over a while.
pub struct Change {
pub:
	at         f64 // s
	until      f64 // s, at itself for a step
	key        string
	input      ?Input
	controller int = -1 // whose set point, if it isn't an input
	to         f64
}

// What a vessel is can't change as a run goes on, only what's done to it.
const fixed_in_a_run = ['volume', 'level', 'height_to_diameter', 'start', 'loading', 'catalyst_loading']

// duration reads a time in seconds.
fn (mut s Section) duration(key string) !f64 {
	return s.measure(key, quantity.dim(0, 0, 1, 0, 0, 0), 'a time')!
}

// fixed_key is why an input can't move in a run, or ''.
fn (l Loaded) fixed_key(input Input) string {
	if input.of_petroleum() {
		return "it's what the components are made from, which a run can't change"
	}
	if input.table != 'unit' || base_key(input.path) !in fixed_in_a_run {
		return ''
	}
	u := l.sheet.units[input.index].unit
	if u is Holds && u.holdup() != none {
		return "it's what the vessel is, or how it starts, which a run can't change"
	}
	return ''
}

// still_in_a_run is why a run, or a controller, can't move an input, or ''.
pub fn (l Loaded) still_in_a_run(input Input) string {
	for spec in l.specs {
		if spec.input.key == input.key {
			return "spec ${spec.name} varies it, to meet its target at the start, so a run can't"
		}
	}
	return l.fixed_key(input)
}

// input is a controller's set point, which a run may change, as an input.
pub fn (c ControllerPlan) input() Input {
	return Input{
		key:   'controller.${c.name}.set_point'
		table: 'controller'
		name:  c.name
		path:  'set_point'
		dim:   c.reads.dim
		value: c.set_point
		text:  c.set_text
		line:  c.line
		named: reads_as(c.reads)
	}
}

// expression_at reads an expression at one of a table's keys.
fn (mut s Section) flowsheet_expression(key string, l Loaded) !expr.Expr {
	text := s.text(key)!
	s.mark(key, .expression)
	return l.expression(text) or {
		if err is expr.ExprError {
			return file_error(s.line(key), s.full(key), 'column ${err.column}: ${err.reason}',
				err.suggestions)
		}
		return s.fail(key, err.msg(), [])
	}
}

// moving_input is the input a key of a table names, which a run may move.
fn (mut s Section) moving_input(key string, name string, l Loaded) !Input {
	input := l.input(name) or { return at_key(err, s.line(key), s.full(key)) }
	why := l.fixed_key(input)
	if why != '' {
		return s.fail(key, '${name}: ${why}', [])
	}
	for spec in l.specs {
		if spec.input.key == name {
			return s.fail(key, "spec ${spec.name} varies ${name}, to meet its target at the start, so a run can't",
				[])
		}
	}
	return input
}

// pair reads a list of two values, the first below the second.
fn (mut s Section) pair(key string, d quantity.Dim, named ?quantity.Dimension) !(f64, f64) {
	v := s.require(key)!
	if v !is []ast.Value || (v as []ast.Value).len != 2 {
		return s.fail(key, 'it needs two values, the least and the most, as [0, 1]', [])
	}
	both := v as []ast.Value
	as_read := Input{
		key:   s.full(key)
		dim:   d
		named: named
	}
	mut ends := []f64{cap: 2}
	for v2 in both {
		ends << as_read.value_in(s, key, v2) or {
			// An instrument may read from nothing, and nothing is no absolute pressure:
			// what's moved is refused there when its unit is made of it.
			nothing := Input{
				...as_read
				named: difference_as(d)
			}.value_in(s, key, v2) or { return err }
			if nothing != 0.0 {
				return err
			}
			nothing
		}
	}
	lo, hi := ends[0], ends[1]
	if !(lo < hi) {
		return s.fail(key, 'its first value must be below its second', [])
	}
	return lo, hi
}

// read_controllers reads [controller.NAME] (D21): reads, an expression; set_point;
// moves, an input; action, direct or reverse; between, the least and the most of what
// it moves; gain, integral_time and derivative_time; and range, the instrument's.
fn read_controllers(mut tables Section, l Loaded) ![]ControllerPlan {
	mut out := []ControllerPlan{}
	for name in tables.table.keys() {
		mut t := tables.child(name)!
		e := t.flowsheet_expression('reads', l)!
		set_point := read_measured(mut t, 'set_point', name, e.dim, reads_as(e))!
		key := t.text('moves')!
		t.mark('moves', .input)
		moves := t.moving_input('moves', key, l)!
		if out.any(it.moves.key == key) {
			return t.fail('moves', '${key} is moved by two controllers', [])
		}
		direct := t.chosen('action', ['direct', 'reverse'])! == 'direct'
		mut lo, mut hi := 0.0, 1.0
		if t.has('between') {
			lo, hi = t.pair('between', moves.dim, moves.named)!
		} else if !moves.dim.is_dimensionless() {
			return t.fail('between', 'give the least and the most ${key} may be, as ["0 kW", "50 kW"]',
				[])
		}
		for end in [lo, hi] {
			l.takes(moves, end) or {
				return t.fail(if t.has('between') { 'between' } else { 'moves' }, '${key}: ${err.msg()}',
					[])
			}
		}
		if !(moves.value >= lo && moves.value <= hi) {
			return t.fail(if t.has('between') { 'between' } else { 'moves' }, "the file's ${key}, ${moves.text}, is outside ${lo} to ${hi}: a controller starts from the file's value",
				[])
		}
		mut low, mut high := 0.0, 1.0
		if t.has('range') {
			low, high = t.pair('range', e.dim, reads_as(e))!
		} else if !e.dim.is_dimensionless() {
			return t.fail('range', 'give the range its instrument reads over, as ["0 bar", "50 bar"]: its gain is of a reading over that',
				[])
		}
		gain := t.number('gain')!
		if !(gain > 0.0) {
			return t.fail('gain', 'a gain is above 0: action says which way it works', [])
		}
		mut times := [0.0, 0.0, 1.0]
		for k, time in ['integral_time', 'derivative_time', 'lag'] {
			if t.has(time) {
				times[k] = t.duration(time)!
				if !(times[k] > 0.0) {
					return t.fail(time, 'a time above 0, or none', [])
				}
			}
		}
		t.finish()!
		out << ControllerPlan{
			name:       name
			reads:      e
			unit:       unit_of(e.dim)
			set_point:  set_point
			set_text:   text_of(t.require('set_point')!)
			moves:      moves
			moves_unit: unit_of(moves.dim)
			direct:     direct
			lo:         lo
			hi:         hi
			gain:       gain
			integral:   times[0]
			derivative: times[1]
			lag:        times[2]
			low:        low
			high:       high
			line:       tables.line_of_root('controller.${name}')
		}
	}
	return out
}

// most_kept is the most times a run keeps.
const most_kept = 100_000

// read_dynamics reads [dynamic.NAME] (D22): lasts; every, a hundredth of it if left
// out; from, steady or start; changes, each { at, set, to } with an optional over;
// record, named expressions; and tol.
fn read_dynamics(mut tables Section, l Loaded) ![]DynamicPlan {
	mut out := []DynamicPlan{}
	for name in tables.table.keys() {
		mut t := tables.child(name)!
		lasts := t.duration('lasts')!
		if !(lasts > 0.0) {
			return t.fail('lasts', 'a run lasts some time', [])
		}
		every := if t.has('every') { t.duration('every')! } else { lasts / 100.0 }
		if !(every > 0.0) || lasts / every > most_kept {
			return t.fail('every', 'a run keeps its answer at most ${most_kept} times', [])
		}
		steady := !t.has('from') || t.chosen('from', ['steady', 'start'])! == 'steady'
		mut changes := []Change{}
		if t.has('changes') {
			mut listed := t.tables('changes')!
			for mut c in listed {
				changes << read_change(mut c, l, lasts)!
			}
			changes = met(changes, lasts)
		}
		for k, b in changes {
			for a in changes[..k] {
				if a.key != b.key {
					continue
				}
				first, then := if a.at <= b.at { a, b } else { b, a }
				if first.at == then.at {
					return t.fail('changes', '${a.key} changes twice at ${a.at:.6g} s', [])
				}
				if then.at < first.until {
					return t.fail('changes', '${a.key} is still changing, from ${first.at:.6g} s until ${first.until:.6g} s, when it changes again at ${then.at:.6g} s', [])
				}
			}
		}
		mut record := []Output{}
		if t.has('record') {
			mut r := t.child('record')!
			for k in r.table.keys() {
				e := r.flowsheet_expression(k, l)!
				record << Output{
					name: k
					expr: e
					unit: unit_of(e.dim)
				}
			}
			r.finish()!
		}
		tol := if t.has('tol') { t.number('tol')! } else { 1e-6 }
		if !(tol >= 1e-10 && tol <= 1e-2) {
			return t.fail('tol', 'a tolerance from 1e-10 to 1e-2', [])
		}
		t.finish()!
		out << DynamicPlan{
			name:    name
			lasts:   lasts
			every:   every
			steady:  steady
			changes: changes
			record:  record
			tol:     tol
			line:    tables.line_of_root('dynamic.${name}')
		}
	}
	return out
}

// met is each change with its times made the same where they differ by their rounding
// alone, as one's end and the next's beginning may: 1e-9 of the run.
fn met(changes []Change, lasts f64) []Change {
	mut times := [0.0, lasts]
	mut out := []Change{}
	for c in changes {
		mut both := [c.at, c.until]
		for mut t in both {
			mut known := false
			for x in times {
				if math.abs(x - t) <= 1e-9 * lasts {
					t = x
					known = true
					break
				}
			}
			if !known {
				times << t
			}
		}
		out << Change{
			...c
			at:    both[0]
			until: both[1]
		}
	}
	return out
}

fn read_change(mut c Section, l Loaded, lasts f64) !Change {
	at := c.duration('at')!
	if !(at >= 0.0 && at < lasts) {
		return c.fail('at', "it's outside the run, which lasts ${lasts} s", [])
	}
	over := if c.has('over') { c.duration('over')! } else { 0.0 }
	if !(over >= 0.0) {
		return c.fail('over', 'a change over ${over} s', [])
	}
	key := c.text('set')!
	c.mark('set', .input)
	if key.starts_with('controller.') {
		names := l.controllers.map('controller.${it.name}.set_point')
		k := names.index(key)
		if k < 0 {
			return c.fail('set', 'no ${key}: a run changes a controller by its set_point',
				quantity.closest(key, names))
		}
		e := l.controllers[k].reads
		to := read_measured(mut c, 'to', key, e.dim, reads_as(e))!
		c.finish()!
		return Change{
			at:         at
			until:      at + over
			key:        key
			controller: k
			to:         to
		}
	}
	input := c.moving_input('set', key, l)!
	for x in l.controllers {
		if x.moves.key == key {
			return c.fail('set', "controller ${x.name} moves ${key}, so a run can't: change its set point",
				[])
		}
	}
	to := input.value_in(c, 'to', c.require('to')!)!
	l.takes(input, to) or { return c.fail('to', err.msg(), []) }
	c.finish()!
	return Change{
		at:    at
		until: at + over
		key:   key
		input: input
		to:    to
	}
}

// drawn_flow is what a run draws from a unit's outlet by a flow it's given, mol/s, of
// a stream of molar mass mw, or none.
pub fn (h Holdup) drawn_flow(port string, mw f64) ?f64 {
	for d in h.drawn {
		if d.port == port {
			return if d.by_mass { d.flow / mw } else { d.flow }
		}
	}
	return none
}

// opening_share is how much of its wide-open flow a valve passes at an opening, and how
// that moves with it. An equal-percentage one multiplies by the same factor for each
// step of its opening, 50 times from shut to open, less what it would pass shut.
pub fn (s Sizing) opening_share(opening f64) (f64, f64) {
	x := math.max(0.0, math.min(1.0, opening))
	if s.kind == .linear {
		return x, 1.0
	}
	grown := math.pow(50.0, x)
	return (grown - 1.0) / 49.0, grown * math.log(50.0) / 49.0
}
