module study

import encoding.csv
import flowsheet
import json2
import math
import strings

// The reconciliation report's own format (M13's D14), which
// docs/report-format.md describes beside the study's: it changes only with a new
// number.
pub const reconcile_report_format = 1

// ReconcileReport is a reconciliation's outcome, or why it couldn't run: what
// `reflux reconcile` writes as JSON and CSV, and prints as a table. Every number is
// SI.
pub struct ReconcileReport {
pub:
	format    int
	reflux    string
	file      string
	reconcile string
	// status is 'agree' or 'disagree', whether chance explains how far the
	// readings are from the flowsheet; 'unchecked' where there are only as many as
	// it takes to find the inputs; or 'failed', with its reason or error.
	status   string
	error    ?flowsheet.ErrorReport @[json_null] // the file's, if it didn't load
	reason   string // why there's no answer, else ''
	message  string // what the tests say, in words
	readings []ReadingReport
	inputs   []MovedReport
	// The sum of squares' own test: chance alone keeps it under its limit 95 times
	// in 100.
	sum_of_squares     ?f64 @[json_null]
	degrees_of_freedom int
	limit              ?f64 @[json_null]
	// standard_errors_limit is each reading's: 95 times in 100, chance alone keeps
	// all of them within it.
	standard_errors_limit ?f64 @[json_null]
	specs                 []SpecValue
	iterations            int
	evaluations           int // solves at points the least squares chose
	solves                int // every solve, any derivative's included
}

// ReadingReport is a reading: what was read, with its error, and what the
// reconciled flowsheet has. standard_errors is the difference, reconciled less
// read, over its own standard error, null with why in note where there's none.
pub struct ReadingReport {
pub:
	of              string
	unit            string
	read            f64
	error           f64
	used            bool
	reconciled      ?f64 @[json_null]
	standard_error  ?f64 @[json_null] // the reconciled value's own
	check           ?f64 @[json_null] // how much the others check it, 0 to 1
	standard_errors ?f64 @[json_null]
	suspect         bool
	note            string
}

// MovedReport is an input a reconciliation moved: the file's value, its limits, or
// null, and its value with its standard error and 95% interval, null where a
// limit holds it.
pub struct MovedReport {
pub:
	key            string
	unit           string
	start          f64
	least          ?f64 @[json_null]
	most           ?f64 @[json_null]
	value          ?f64 @[json_null]
	standard_error ?f64 @[json_null]
	lower          ?f64 @[json_null]
	upper          ?f64 @[json_null]
	at             string // the limit it's at, 'least' or 'most', else ''
}

// some is a number, or none for one that isn't finite.
fn some(x f64) ?f64 {
	return if math.is_finite(x) { x } else { none }
}

// report is a reconciliation's report.
pub fn (r Reconciled) report(file string, specs []string) ReconcileReport {
	plan := r.plan
	mut readings := []ReadingReport{}
	for k, q in plan.readings {
		c := r.readings[k] or { Checked{math.nan(), math.nan(), '', math.nan(), math.nan(), false} }
		readings << ReadingReport{
			of:              q.expr.plain()
			unit:            q.unit
			read:            q.value
			error:           q.error
			used:            q.used
			reconciled:      some(c.value)
			standard_error:  some(c.standard_error)
			check:           some(c.check)
			standard_errors: some(c.off)
			suspect:         c.suspect
			note:            if !r.ok {
				''
			} else if c.why != '' {
				c.why
			} else if math.is_nan(c.off) {
				'nothing else checks this reading'
			} else {
				''
			}
		}
	}
	mut inputs := []MovedReport{}
	for k, v in plan.vary {
		x := r.inputs[k] or { Moved{math.nan(), math.nan(), math.nan(), math.nan(), 0} }
		inputs << MovedReport{
			key:            v.input.key
			unit:           v.unit
			start:          v.input.value
			least:          some(v.least)
			most:           some(v.most)
			value:          some(x.value)
			standard_error: some(x.standard_error)
			lower:          some(x.lower)
			upper:          some(x.upper)
			at:             match x.at {
				-1 { 'least' }
				1 { 'most' }
				else { '' }
			}
		}
	}
	mut spec_values := []SpecValue{}
	for k, name in specs {
		if v := r.specs[k] {
			spec_values << SpecValue{
				name:  name
				value: v
			}
		}
	}
	return ReconcileReport{
		format:                reconcile_report_format
		reflux:                flowsheet.version()
		file:                  file
		reconcile:             plan.name
		status:                if !r.ok {
			'failed'
		} else if r.dof == 0 {
			'unchecked'
		} else if r.agree() {
			'agree'
		} else {
			'disagree'
		}
		reason:                r.error
		message:               r.message()
		readings:              readings
		inputs:                inputs
		sum_of_squares:        some(r.sum)
		degrees_of_freedom:    r.dof
		limit:                 some(r.limit)
		standard_errors_limit: some(r.each)
		specs:                 spec_values
		iterations:            r.iterations
		evaluations:           r.evaluations
		solves:                r.solves
	}
}

// message is what the tests say, in words.
pub fn (r Reconciled) message() string {
	if !r.ok {
		return ''
	}
	if r.dof == 0 {
		return 'There are only as many readings as it takes to find the inputs, so nothing checks them.'
	}
	suspects := []int{len: r.readings.len, init: index}.filter(r.readings[it].suspect)
	if suspects.len > 0 {
		names := suspects.map(reading_name(r.plan, it))
		off := one_figure(math.abs(r.readings[suspects[0]].off))
		most := one_figure(r.each)
		if suspects.len > 1 {
			return "${listed(names)} disagree most, all by ${off} standard errors, where ${most} is the most chance explains: the readings can't tell which of them is wrong."
		}
		return '${names[0]} disagrees most: ${off} standard errors, where ${most} is the most chance explains.'
	}
	if r.sum > r.limit {
		return "The readings don't agree, though no one of them stands out."
	}
	return 'The readings agree with the flowsheet and with each other.'
}

// one_figure is a number of standard errors to one decimal place.
fn one_figure(x f64) string {
	t := i64(math.round(x * 10.0))
	return '${t / 10}.${t % 10}'
}

// reconcile_load_failure is the report of a reconciliation whose file didn't load.
pub fn reconcile_load_failure(file string, err IError) ReconcileReport {
	return ReconcileReport{
		format:                reconcile_report_format
		reflux:                flowsheet.version()
		file:                  file
		status:                'failed'
		error:                 flowsheet.error_report(err)
		sum_of_squares:        none
		limit:                 none
		standard_errors_limit: none
	}
}

// json is the report as JSON, a value to a line.
pub fn (r ReconcileReport) json() string {
	return json2.encode(r, prettify: true, indent_string: '  ') + '\n'
}

// csv is a row for each reading. Each number reads back as the same double, and one
// there's none of is empty.
pub fn (r ReconcileReport) csv() string {
	mut w := csv.new_writer()
	w.write(['reading', 'unit', 'used', 'read', 'error', 'reconciled', 'its standard error', 'check',
		'standard errors off', 'suspect']) or {}
	for q in r.readings {
		w.write([q.of, q.unit, q.used.str(), q.read.str(), q.error.str(), given(q.reconciled),
			given(q.standard_error), given(q.check), given(q.standard_errors), q.suspect.str()]) or {}
	}
	return w.str()
}

// given is an optional number in full, '' for none.
fn given(x ?f64) string {
	return if v := x { v.str() } else { '' }
}

// shown is an optional number to 5 significant figures, '—' for none.
fn shown(x ?f64) string {
	return if v := x { flowsheet.figures(v) } else { '—' }
}

// table is the reconciliation for a person to read: what the tests say, each
// reading beside what it should have been, and each input with its interval, to 5
// significant figures.
pub fn (r ReconcileReport) table() string {
	mut b := strings.new_builder(4096)
	effort := '${counted(r.iterations, 'iteration')} and ${counted(r.solves, 'solve')}'
	if r.status == 'failed' {
		b.writeln('${r.file}, reconciliation ${r.reconcile}: no answer, after ${counted(r.solves, 'solve')}: ${r.reason}')
		return b.str()
	}
	b.writeln('${r.file}, reconciliation ${r.reconcile}, in ${effort}.')
	b.writeln(r.message)
	if limit := r.limit {
		b.writeln('The sum of squares is ${shown(r.sum_of_squares)}: chance alone keeps it under ${flowsheet.figures(limit)}, 95 times in 100.')
	}
	b.writeln('')
	mut rows := [
		['reading', 'read', 'error', 'reconciled', 'change', 'standard errors', ''],
	]
	for q in r.readings {
		// A change of a millionth of the reading's error is the solve's rounding.
		change := if v := q.reconciled {
			if math.abs(v - q.read) < 1e-6 * q.error { 0.0 } else { v - q.read }
		} else {
			math.nan()
		}
		note := if !q.used {
			if q.note == '' { 'left out' } else { 'left out: ${q.note}' }
		} else if q.suspect {
			'suspect'
		} else {
			q.note
		}
		rows << [with_unit(q.of, q.unit), flowsheet.figures(q.read), flowsheet.figures(q.error),
			shown(q.reconciled), shown(some(change)), if v := q.standard_errors {
				if v < 0.0 { '-${one_figure(-v)}' } else { one_figure(v) }
			} else {
				'—'
			}, note]
	}
	flowsheet.write_rows(mut b, rows)
	b.writeln('')
	mut i_rows := [['input', 'in the file', 'reconciled', 'from', 'to', '']]
	for v in r.inputs {
		i_rows << [with_unit(v.key, v.unit), flowsheet.figures(v.start), shown(v.value),
			shown(v.lower), shown(v.upper), if v.at == '' {
				''
			} else {
				'at its ${v.at}: the readings would take it further'
			}]
	}
	flowsheet.write_rows(mut b, i_rows)
	return b.str()
}
