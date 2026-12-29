module study

import arrays
import encoding.csv
import flowsheet
import json2
import math
import quantity
import strings

// The study report's own format (M8's D17), which docs/report-format.md
// describes beside the solve's: it changes only with a new number. Format 2
// (M13) gives each derivative's source, and its note.
pub const report_format = 2

// Report is a study's results, or why it couldn't run: what `reflux study`
// writes as JSON and CSV, and prints as a table. Every number is SI.
pub struct Report {
pub:
	format  int
	reflux  string
	file    string
	study   string
	status  string // 'ran', even with failed points, or 'failed'
	error   ?flowsheet.ErrorReport @[json_null]
	inputs  []InputReport
	outputs []OutputReport
	specs   []string // the file's specs, whose values each point gives
	chunk   int
	// sensitivities are the derivatives each point gives (D10), in order.
	sensitivities []SensitivityReport
	points        []PointReport
}

// SensitivityReport is a derivative the study reports at each point: of an
// output, with respect to an input, in SI.
pub struct SensitivityReport {
pub:
	output string
	input  string
	unit   string // the derivative's, in SI: '' for a pure number
}

// DerivativeReport is a derivative at a point: its value, or null and why
// there's none; whether it's exact or has anything from differences, with its
// error's estimate then, null for an exact one; and what was differenced, or
// where it's one side's alone.
pub struct DerivativeReport {
pub:
	value  ?f64 @[json_null]
	source string // 'exact', 'differences' or, with no value, ''
	error  ?f64 @[json_null]
	note   string
	reason string
}

// InputReport is an input a study varies.
pub struct InputReport {
pub:
	key  string
	unit string // its values', in SI: '' for a pure number
}

// OutputReport is an expression a study reports.
pub struct OutputReport {
pub:
	name       string
	expression string // as reflux writes it back
	unit       string // its values', in SI: '' for a pure number
}

// PointReport is a point of a study.
pub struct PointReport {
pub:
	index            int
	inputs           []f64
	status           string // 'solved', 'no_value' or 'failed'
	outputs          []Value
	error            string // why a failed point failed, else ''
	specs            []f64
	passes           int
	spec_evaluations int
	steps            int
	warm             bool
	derivatives      []DerivativeReport // as the study's sensitivities
}

// Value is an output at a point: its value, or null and why it has none.
pub struct Value {
pub:
	value  ?f64 @[json_null]
	reason string
}

// report is a run study's report.
pub fn (r Result) report(file string, specs []string) Report {
	plan := r.plan
	return Report{
		format:        report_format
		reflux:        flowsheet.version()
		file:          file
		study:         plan.name
		status:        'ran'
		inputs:        plan.axes.map(InputReport{
			key:  it.input.key
			unit: it.unit
		})
		outputs:       plan.outputs.map(OutputReport{
			name:       it.name
			expression: it.expr.plain()
			unit:       it.unit
		})
		specs:         specs
		chunk:         plan.chunk
		sensitivities: sensitivity_reports(plan)
		points:        r.points.map(point_report(it))
	}
}

// sensitivity_reports are a plan's derivatives, each input's every output.
fn sensitivity_reports(plan flowsheet.StudyPlan) []SensitivityReport {
	mut out := []SensitivityReport{}
	for input in plan.to {
		for o in plan.of {
			output := plan.outputs[o]
			d := output.expr.dim.div(input.dim) or { input.dim }
			out << SensitivityReport{
				output: output.name
				input:  input.key
				unit:   unit_text(d)
			}
		}
	}
	return out
}

// unit_text is a dimension's SI unit, '' for a pure number's.
fn unit_text(d quantity.Dim) string {
	return if d.is_dimensionless() { '' } else { flowsheet.si_text(d) }
}

fn derivative_report(d Derivative) DerivativeReport {
	if math.is_finite(d.value) {
		return DerivativeReport{
			value:  d.value
			source: d.source.str()
			error:  if d.source == .exact { none } else { d.error }
			note:   d.note
		}
	}
	return DerivativeReport{
		value:  none
		error:  none
		reason: d.reason
	}
}

fn point_report(p Point) PointReport {
	mut cells := []Value{}
	for k, x in p.outputs {
		cells << if math.is_finite(x) {
			Value{
				value: x
			}
		} else {
			Value{
				value:  none
				reason: p.reasons[k]
			}
		}
	}
	return PointReport{
		index:            p.index
		inputs:           p.inputs
		status:           p.status.str()
		outputs:          cells
		error:            p.error
		specs:            p.specs
		passes:           p.passes
		spec_evaluations: p.evaluations
		steps:            p.steps
		warm:             p.warm
		derivatives:      p.derivatives.map(derivative_report(it))
	}
}

// load_failure is the report of a study whose file didn't load.
pub fn load_failure(file string, err IError) Report {
	return Report{
		format: report_format
		reflux: flowsheet.version()
		file:   file
		status: 'failed'
		error:  flowsheet.error_report(err)
	}
}

// json is the report as JSON, a value to a line.
pub fn (r Report) json() string {
	return json2.encode(r, prettify: true, indent_string: '  ') + '\n'
}

// with_unit is a column's name with its unit, as the CSV and the table
// write it.
fn with_unit(name string, unit string) string {
	return if unit == '' { name } else { '${name} [${unit}]' }
}

// csv is a row for each point, in the grid's order: its index, its inputs,
// its outputs, NaN where one has no value, each derivative with its error's
// estimate, NaN for an exact one, and its source, and its status. Each number
// reads back as the same double.
pub fn (r Report) csv() string {
	mut head := ['point']
	head << r.inputs.map(with_unit(it.key, it.unit))
	head << r.outputs.map(with_unit(it.name, it.unit))
	for d in r.sensitivities {
		head << with_unit('d(${d.output})/d(${d.input})', d.unit)
		head << with_unit('error of d(${d.output})/d(${d.input})', d.unit)
		head << 'source of d(${d.output})/d(${d.input})'
	}
	head << 'status'
	mut w := csv.new_writer()
	w.write(head) or {}
	for p in r.points {
		mut row := [p.index.str()]
		row << p.inputs.map(it.str())
		for v in p.outputs {
			row << if x := v.value { x.str() } else { 'NaN' }
		}
		for k in 0 .. r.sensitivities.len {
			d := p.derivatives[k] or { DerivativeReport{} }
			row << if x := d.value { x.str() } else { 'NaN' }
			row << if x := d.error { x.str() } else { 'NaN' }
			row << d.source
		}
		row << p.status
		w.write(row) or {}
	}
	return w.str()
}

// table is the study for a person to read: what ran, a row for each point
// to 5 significant figures, whether its derivatives are exact, and why any
// output had no value or any point failed.
pub fn (r Report) table() string {
	mut b := strings.new_builder(4096)
	n_solved := r.points.filter(it.status == 'solved').len
	none_ := r.points.filter(it.status == 'no_value').len
	failed_ := r.points.filter(it.status == 'failed').len
	warm := r.points.filter(it.warm).len
	b.writeln('${r.file}, study ${r.study}: ${r.points.len} points, ${n_solved} solved, ${none_} with an output that has no value, ${failed_} failed; in chunks of ${r.chunk}, ${warm} from a neighbour and ${r.points.len - warm} cold.')
	mut head := r.inputs.map(with_unit(it.key, it.unit))
	head << r.outputs.map(with_unit(it.name, it.unit))
	head << r.sensitivities.map(with_unit('d(${it.output})/d(${it.input})', it.unit))
	mut rows := [][]string{}
	for p in r.points {
		mut row := p.inputs.map(flowsheet.figures(it))
		for k, v in p.outputs {
			row << if x := v.value {
				flowsheet.figures(x)
			} else if p.status == 'failed' && k == 0 {
				'failed'
			} else {
				'—'
			}
		}
		for k in 0 .. r.sensitivities.len {
			d := p.derivatives[k] or { DerivativeReport{} }
			row << if x := d.value { flowsheet.figures(x) } else { '—' }
		}
		rows << row
	}
	mut widths := head.map(math.max(10, it.runes().len))
	for row in rows {
		for i, cell in row {
			widths[i] = math.max(widths[i], cell.runes().len)
		}
	}
	b.writeln('')
	mut titles := []string{}
	for i, h in head {
		titles << pad(h, widths[i])
	}
	b.writeln(titles.join('  '))
	for row in rows {
		mut cells := []string{}
		for i, cell in row {
			cells << pad(cell, widths[i])
		}
		b.writeln(cells.join('  '))
	}
	// Each output's and derivative's reasons, once each, with how many
	// points had it, and each derivative's notes.
	mut lacking, mut noted := Said{}, Said{}
	for p in r.points {
		for k, v in p.outputs {
			lacking.say(r.outputs[k].name, v.reason)
		}
		for k, d in p.derivatives {
			s := r.sensitivities[k] or { SensitivityReport{} }
			lacking.say('d(${s.output})/d(${s.input})', d.reason)
			noted.say('d(${s.output})/d(${s.input})', d.note)
		}
	}
	if r.sensitivities.len > 0 {
		made := r.points.map(it.derivatives.filter(it.source != ''))
		by := made.map(it.filter(it.source == 'differences').len)
		all, differenced := arrays.sum(made.map(it.len)) or { 0 }, arrays.sum(by) or { 0 }
		if all > 0 {
			b.writeln('')
			b.writeln(if differenced == 0 {
				'Every derivative is exact.'
			} else {
				'Of ${all} derivatives, ${differenced} are from differences and the rest exact.'
			})
		}
	}
	noted.write(mut b, 'About the derivatives:', r.points.len)
	lacking.write(mut b, 'With no value:', r.points.len)
	failures := r.points.filter(it.status == 'failed')
	if failures.len > 0 {
		b.writeln('')
		b.writeln('Failed points:')
		for p in failures {
			mut at := []string{}
			for i, x in p.inputs {
				at << '${r.inputs[i].key} = ${with_unit(flowsheet.figures(x), r.inputs[i].unit).replace('[', '').replace(']', '')}'
			}
			b.writeln('  point ${p.index} (${at.join(', ')}): ${p.error}')
		}
	}
	return b.str()
}

// Said is what's to be said of outputs or derivatives, once each, with how many
// points it's said of.
struct Said {
mut:
	times map[string]int
	order []string
}

fn (mut s Said) say(name string, what string) {
	if what == '' {
		return
	}
	key := '${name}\n${what}'
	if key !in s.times {
		s.order << key
	}
	s.times[key]++
}

fn (s Said) write(mut b strings.Builder, title string, points int) {
	if s.order.len == 0 {
		return
	}
	b.writeln('')
	b.writeln(title)
	for key in s.order {
		where := if s.times[key] == points {
			'at every point'
		} else if s.times[key] == 1 {
			'at 1 point'
		} else {
			'at ${s.times[key]} points'
		}
		b.writeln('  ${key.all_before('\n')}, ${where}: ${key.all_after('\n')}')
	}
}

// pad right-aligns a cell.
fn pad(s string, width int) string {
	n := s.runes().len
	return if n >= width { s } else { ' '.repeat(width - n) + s }
}
