module flowsheet

import expr
import math
import quantity
import toml.ast

// ReconcilePlan is a [reconcile.NAME] as read (M13's D13): what a plant's
// instruments read, and the inputs that may move so that the flowsheet agrees with
// them. The study module runs it.
pub struct ReconcilePlan {
pub:
	name     string
	readings []Measurement
	vary     []Movable
	line     int
}

// Measurement is what one instrument read: the expression over the flowsheet's
// variables that says what it measures, its value, and its error, one standard
// deviation, both in SI. One that isn't used is compared with the answer and has no
// part in it.
pub struct Measurement {
pub:
	expr  expr.Expr
	value f64
	error f64
	unit  string // the value's SI unit, '' for a pure number
	used  bool
}

// Movable is an input a reconciliation may move, from the file's value, and its
// least and most values in SI, −∞ and ∞ where it has none.
pub struct Movable {
pub:
	input Input
	least f64
	most  f64
	unit  string // the values' SI unit, '' for a pure number
}

// finest is the least error a reading may have, over its value: a flowsheet is
// solved to 1e-12 of each flow, and an error has to stand well above that.
const finest = 1e-9

// read_reconciliations reads [reconcile.NAME] (D13): readings, a list, each { of =
// "gas.F", value = "67.7 mol/s", error = "1 mol/s" } with use = false for one
// left out; and vary, the inputs that may move, each { key = "..." } with an
// optional least and most.
fn read_reconciliations(mut tables Section, l Loaded) ![]ReconcilePlan {
	mut out := []ReconcilePlan{}
	for name in tables.table.keys() {
		mut t := tables.child(name)!
		mut readings := []Measurement{}
		mut listed := t.tables('readings')!
		for mut r in listed {
			readings << read_reading(mut r, l)!
		}
		mut varying := t.tables('vary')!
		if varying.len == 0 {
			return t.fail('vary', 'a reconciliation lets at least one input move, as [{ key = "feed.gas.flow" }]',
				[])
		}
		mut vary := []Movable{}
		for mut a in varying {
			key := a.text('key')!
			a.mark('key', .input)
			input := l.input(key) or { return at_key(err, a.line('key'), a.full('key')) }
			for spec in l.specs {
				if spec.input.key == key {
					return a.fail('key', "spec ${spec.name} varies ${key}, to meet its target, so a reconciliation can't",
						[])
				}
			}
			if vary.any(it.input.key == key) {
				return a.fail('key', '${key} is varied twice', [])
			}
			least := if a.has('least') {
				input.value_in(a, 'least', a.require('least')!)!
			} else {
				math.inf(-1)
			}
			most := if a.has('most') {
				input.value_in(a, 'most', a.require('most')!)!
			} else {
				math.inf(1)
			}
			if !(least < most) {
				return a.fail('least', 'the least value must be below the most', [])
			}
			if !(input.value >= least && input.value <= most) {
				return a.fail(if input.value < least { 'least' } else { 'most' }, "the file's ${key}, ${input.text}, is outside it: a reconciliation starts from the file's values",
					[])
			}
			a.finish()!
			vary << Movable{
				input: input
				least: least
				most:  most
				unit:  unit_of(input.dim)
			}
		}
		t.finish()!
		out << ReconcilePlan{
			name:     name
			readings: readings
			vary:     vary
			line:     tables.line_of_root('reconcile.${name}')
		}
	}
	return out
}

// read_reading reads one of a reconciliation's readings.
fn read_reading(mut r Section, l Loaded) !Measurement {
	text := r.text('of')!
	r.mark('of', .expression)
	e := l.expression(text) or {
		if err is expr.ExprError {
			return file_error(r.line('of'), r.full('of'), 'column ${err.column}: ${err.reason}',
				err.suggestions)
		}
		return r.fail('of', err.msg(), [])
	}
	value := read_measured(mut r, 'value', text, e.dim, reads_as(e))!
	sigma := read_error(mut r, text, e.dim, value)!
	used := if r.has('use') { r.boolean('use')! } else { true }
	r.finish()!
	return Measurement{
		expr:  e
		value: value
		error: sigma
		unit:  unit_of(e.dim)
		used:  used
	}
}

// read_error reads a reading's error, one standard deviation: a difference, so
// 0.5 degC is 0.5 K, or a percentage of the reading.
fn read_error(mut r Section, of string, d quantity.Dim, value f64) !f64 {
	v := r.require('error')!
	sigma := if v is ast.Quoted && v.text.trim_space().ends_with('%') {
		r.mark_dim('error', .quantity, d)
		share := quantity.parse(v.text, .fraction) or {
			return file_error(v.pos.line_nr, r.full('error'), reason_of(err), []string{})
		}
		if d.is_dimensionless() {
			return r.fail('error', 'it could be ${v.text} of the reading or of the whole: give it as a plain number, ${share} for ${v.text} of the whole',
				[])
		}
		share * math.abs(value)
	} else {
		read_measured(mut r, 'error', of, d, difference_as(d))!
	}
	if !(sigma > 0.0) {
		return r.fail('error', "it must be above 0: it's how far off the instrument usually is, one standard deviation",
			[])
	}
	if sigma < finest * math.abs(value) {
		return r.fail('error', "it's under a billionth of the reading, finer than a flowsheet is solved to",
			[])
	}
	return sigma
}

// read_measured reads a reading's value or error, a number for a pure number and
// otherwise a quantity with its unit, in SI.
fn read_measured(mut r Section, key string, of string, d quantity.Dim, named ?quantity.Dimension) !f64 {
	v := r.require(key)!
	return Input{
		key:   of
		dim:   d
		named: named
	}.value_in(r, key, v)
}

// reads_as is the named dimension a value to compare an expression with is read as. A
// stream's or a unit's own T or P is absolute, and may read in °C or barg. Anything
// worked out from several is taken as a difference, for which 5 °C is 5 K.
fn reads_as(e expr.Expr) ?quantity.Dimension {
	return if e.nodes[e.root].kind == .var { measured_as(e.dim) } else { difference_as(e.dim) }
}

// measured_as is the named dimension an absolute value of d is read as, and
// difference_as a difference's; none for one whose units have no offsets.
fn measured_as(d quantity.Dim) ?quantity.Dimension {
	return if d.eq(quantity.Dimension.temperature.dim()) {
		.temperature
	} else if d.eq(quantity.Dimension.pressure.dim()) {
		.pressure
	} else {
		none
	}
}

fn difference_as(d quantity.Dim) ?quantity.Dimension {
	return if d.eq(quantity.Dimension.temperature.dim()) {
		.temperature_difference
	} else if d.eq(quantity.Dimension.pressure.dim()) {
		.pressure_difference
	} else {
		none
	}
}
