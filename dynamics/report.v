module dynamics

import encoding.csv
import flowsheet
import json2
import math
import strings

// The dynamic report's own format (M13's D14), which docs/report-format.md describes:
// it changes only with a new number.
pub const report_format = 1

// Report is a run through time, or why there was none: what `reflux dynamic` writes as
// JSON and CSV, and prints as a table. Every number is SI, and every list of values has
// one for each of times.
pub struct Report {
pub:
	format  int
	reflux  string
	file    string
	dynamic string
	// status is 'finished', 'stopped' part-way, with when and why, or 'failed', with
	// its reason or error.
	status      string
	error       ?flowsheet.ErrorReport @[json_null] // the file's, if it didn't load
	reason      string // why it stopped or failed, else ''
	stopped_at  ?f64 @[json_null] // s
	from        string // 'steady' or 'start'
	lasts       f64
	tolerance   f64
	times       []f64
	records     []RecordReport
	vessels     []VesselReport
	controllers []ControllerReport
	valves      []ValveReport
	streams     []StreamReport
	energies    []EnergyReport
	warnings    []string
	// settled are the units taken as settled at each moment, holding nothing.
	settled     []string
	closure     ?ClosureReport @[json_null]
	steps       int
	rejected    int
	evaluations int
}

// RecordReport is one of the expressions the run records, null where it has no value,
// with why in note the last time.
pub struct RecordReport {
pub:
	name   string
	of     string
	unit   string
	values []?f64
	note   string
}

// VesselReport is a vessel: its state and what it holds.
pub struct VesselReport {
pub:
	name          string
	type          string
	volume        f64
	temperature   []f64 @[json: 'T']
	pressure      []f64 @[json: 'P']
	level         []f64
	amount        []f64 // mol
	vapour_volume []f64
	phases        []int
	holds         []SeriesReport // mol of each component
}

// has_level is whether its level says anything: a vessel its contents fill has none.
fn (v VesselReport) has_level() bool {
	return v.level.any(it != 1.0)
}

// SeriesReport is a component's values.
pub struct SeriesReport {
pub:
	component string
	values    []f64
}

// ControllerReport is a controller: what it read, where it was asked to be, and what it
// moved.
pub struct ControllerReport {
pub:
	name       string
	reads      string
	unit       string
	moves      string
	moves_unit string
	reading    []f64
	set_point  []f64
	output     []f64
	limited    []bool // at an end of what it may move
}

// ValveReport is a valve whose opening sets its flow. sized is one with no Kv of its
// own, found from the steady answer.
pub struct ValveReport {
pub:
	name    string
	kv      f64 // m³/s of water at 1 bar
	sized   bool
	opening []f64
	flow    []f64 // mol/s
	choked  []bool
}

// StreamReport is a stream.
pub struct StreamReport {
pub:
	name            string
	temperature     []f64 @[json: 'T']
	pressure        []f64 @[json: 'P']
	flow            []f64 // mol/s
	vapour_fraction []?f64
	flows           []SeriesReport // mol/s of each component
}

// EnergyReport is a unit's heat or work, W, above 0 into what's in it.
pub struct EnergyReport {
pub:
	unit string
	name string
	rate []f64
}

// ClosureReport is the run's balance: what was held, came and went, and how far that is
// from closing, over all that was held or passed.
pub struct ClosureReport {
pub:
	material   f64
	energy     f64
	heat       f64 // J, taken by the units
	components []ComponentClosure
}

// ComponentClosure is a component's own balance, mol. made is what reactions made of it.
pub struct ComponentClosure {
pub:
	component string
	before    f64
	came      f64 @[json: 'in']
	went      f64 @[json: 'out']
	made      f64
	after     f64
}

// finite is a value, or none for one that isn't.
fn finite(x f64) ?f64 {
	return if math.is_finite(x) { x } else { none }
}

fn finites(x []f64) []?f64 {
	mut out := []?f64{cap: x.len}
	for v in x {
		out << finite(v)
	}
	return out
}

// by_component turns a row for each time into a list for each component.
fn by_component(names []string, rows [][]f64) []SeriesReport {
	mut out := []SeriesReport{}
	for i, name in names {
		out << SeriesReport{name, rows.map(it[i])}
	}
	return out
}

// report is a run's report, of a file as the reader named it.
pub fn (r Result) report(l flowsheet.Loaded, file string) Report {
	names := l.names
	mut components := []ComponentClosure{}
	for i, name in names {
		c := r.closure
		components << ComponentClosure{
			component: name
			before:    c.before[i]
			came:      c.came[i]
			went:      c.went[i]
			made:      c.after[i] - c.before[i] - (c.came[i] - c.went[i])
			after:     c.after[i]
		}
	}
	mut records := []RecordReport{}
	for k, x in r.records {
		records << RecordReport{x.name, r.plan.record[k].expr.plain(), x.unit, finites(x.value), x.why}
	}
	mut vessels := []VesselReport{}
	for v in r.vessels {
		u := l.sheet.units[v.unit].unit
		vessels << VesselReport{
			name:          v.name
			type:          l.types[v.unit]
			volume:        if u is flowsheet.Holds {
				if h := u.holdup() { h.volume } else { 0.0 }
			} else {
				0.0
			}
			temperature:   v.t
			pressure:      v.p
			level:         v.level
			amount:        v.amount
			vapour_volume: v.vapour
			phases:        v.phases
			holds:         by_component(names, v.n)
		}
	}
	return Report{
		format:      report_format
		reflux:      flowsheet.version()
		file:        file
		dynamic:     r.name
		status:      if r.stopped == none { 'finished' } else { 'stopped' }
		reason:      if s := r.stopped { s.why } else { '' }
		stopped_at:  if s := r.stopped { finite(s.t) } else { ?f64(none) }
		from:        if r.plan.steady { 'steady' } else { 'start' }
		lasts:       r.plan.lasts
		tolerance:   r.plan.tol
		times:       r.times
		records:     records
		vessels:     vessels
		controllers: r.controllers.map(ControllerReport{it.plan.name, it.plan.reads.plain(), it.plan.unit, it.plan.moves.key, it.plan.moves_unit, it.reading, it.set_point, it.output, it.limited})
		valves:      r.valves.map(ValveReport{it.name, it.kv, it.sized, it.opening, it.flow, it.choked})
		streams:     r.streams.map(StreamReport{it.name, it.t, it.p, it.flow, finites(it.beta), by_component(names,
			it.flows)})
		energies:    r.energies.map(EnergyReport{it.unit, it.name, it.rate})
		warnings:    r.warnings
		settled:     r.settled
		closure:     ClosureReport{r.closure.component, r.closure.energy, r.closure.heat, components}
		steps:       r.steps
		rejected:    r.rejected
		evaluations: r.evaluations
	}
}

// failure is the report of a run that couldn't start.
pub fn failure(plan flowsheet.DynamicPlan, file string, err IError) Report {
	return Report{
		format:     report_format
		reflux:     flowsheet.version()
		file:       file
		dynamic:    plan.name
		status:     'failed'
		reason:     err.msg()
		stopped_at: none
		from:       if plan.steady { 'steady' } else { 'start' }
		lasts:      plan.lasts
		tolerance:  plan.tol
		closure:    none
	}
}

// load_failure is the report of a run whose file didn't load.
pub fn load_failure(file string, err IError) Report {
	return Report{
		format:     report_format
		reflux:     flowsheet.version()
		file:       file
		status:     'failed'
		error:      flowsheet.error_report(err)
		stopped_at: none
		closure:    none
	}
}

// json is the report as JSON, a value to a line.
pub fn (r Report) json() string {
	return json2.encode(r, prettify: true, indent_string: '  ') + '\n'
}

// Column is a column of the CSV: a value for each time, in SI, NaN where there's none.
pub struct Column {
pub:
	name   string
	unit   string
	values []f64
	yes_no bool // 1 for yes and 0 for no, which the CSV has as true and false
}

fn numbers(name string, unit string, values []f64) Column {
	return Column{
		name:   name
		unit:   unit
		values: values
	}
}

fn with_unit(name string, unit string) string {
	return if unit == '' { name } else { '${name} [${unit}]' }
}

// some_numbers is numbers where there may be none.
fn some_numbers(name string, unit string, values []?f64) Column {
	mut out := []f64{cap: values.len}
	for v in values {
		out << v or { math.nan() }
	}
	return numbers(name, unit, out)
}

// cell is one of its values as the CSV has it.
fn (c Column) cell(k int) string {
	x := c.values[k]
	return if c.yes_no {
		(x != 0.0).str()
	} else if math.is_nan(x) {
		'NaN'
	} else {
		x.str()
	}
}

// columns are the CSV's: the time, then what's recorded, each vessel, controller,
// valve and stream, and each unit's heat or work.
pub fn (r Report) columns() []Column {
	mut out := [numbers('time', 's', r.times)]
	for x in r.records {
		out << some_numbers(x.name, x.unit, x.values)
	}
	for v in r.vessels {
		out << numbers('${v.name}.T', 'K', v.temperature)
		out << numbers('${v.name}.P', 'Pa', v.pressure)
		out << numbers('${v.name}.level', '', v.level)
		out << numbers('${v.name}.amount', 'mol', v.amount)
		out << numbers('${v.name}.vapour_volume', 'm^3', v.vapour_volume)
		for x in v.holds {
			out << numbers('${v.name}.holds.${x.component}', 'mol', x.values)
		}
	}
	for c in r.controllers {
		out << numbers('${c.name}.reading', c.unit, c.reading)
		out << numbers('${c.name}.set_point', c.unit, c.set_point)
		out << numbers('${c.name}.output', c.moves_unit, c.output)
	}
	for v in r.valves {
		out << numbers('${v.name}.opening', '', v.opening)
		out << numbers('${v.name}.flow', 'mol/s', v.flow)
		out << Column{
			name:   '${v.name}.choked'
			values: v.choked.map(if it { 1.0 } else { 0.0 })
			yes_no: true
		}
	}
	for s in r.streams {
		out << numbers('${s.name}.T', 'K', s.temperature)
		out << numbers('${s.name}.P', 'Pa', s.pressure)
		out << numbers('${s.name}.F', 'mol/s', s.flow)
		out << some_numbers('${s.name}.vapour_fraction', '', s.vapour_fraction)
		for x in s.flows {
			out << numbers('${s.name}.n.${x.component}', 'mol/s', x.values)
		}
	}
	for e in r.energies {
		out << numbers('${e.unit}.${e.name}', 'W', e.rate)
	}
	return out
}

// csv is a row for each time it kept. Each number reads back as the same double, and one
// there's none of is NaN.
pub fn (r Report) csv() string {
	columns := r.columns()
	mut w := csv.new_writer()
	w.write(columns.map(with_unit(it.name, it.unit))) or {}
	for k in 0 .. r.times.len {
		w.write(columns.map(it.cell(k))) or {}
	}
	return w.str()
}

// clock is the unit a run of a length is told in, and how many seconds it has.
fn clock(lasts f64) (string, f64) {
	return match true {
		lasts < 600.0 { 's', 1.0 }
		lasts < 36000.0 { 'min', 60.0 }
		else { 'h', 3600.0 }
	}
}

// table is the run for a person to read: how it went, then a row for each time with each
// vessel's state, what each controller moved, and what's recorded, to 5 significant
// figures.
pub fn (r Report) table() string {
	mut b := strings.new_builder(4096)
	if r.status == 'failed' {
		b.writeln('${r.file}, run ${r.dynamic}: no answer: ${r.reason}')
		return b.str()
	}
	unit, each := clock(r.lasts)
	from := if r.from == 'steady' {
		'the steady answer'
	} else {
		"its vessels' own start"
	}
	b.writeln('${r.file}, run ${r.dynamic}: ${flowsheet.figures(r.times.last() / each)} ${unit} from ${from}, in ${counted(r.steps, 'step')}.')
	if at := r.stopped_at {
		b.writeln("It couldn't go on after ${flowsheet.figures(at / each)} ${unit}, of ${flowsheet.figures(r.lasts / each)}: ${r.reason}")
	}
	b.writeln('')
	mut head := ['time [${unit}]']
	for v in r.vessels {
		head << ['${v.name}.T [K]', '${v.name}.P [bar]']
		if v.has_level() {
			head << '${v.name}.level'
		}
	}
	for c in r.controllers {
		head << with_unit(c.moves.all_after('.'), c.moves_unit)
	}
	for x in r.records {
		head << with_unit(x.name, x.unit)
	}
	mut rows := [head]
	for k, t in r.times {
		mut row := [flowsheet.figures(t / each)]
		for v in r.vessels {
			row << [flowsheet.figures(v.temperature[k]), flowsheet.figures(v.pressure[k] / 1e5)]
			if v.has_level() {
				row << flowsheet.figures(v.level[k])
			}
		}
		for c in r.controllers {
			row << flowsheet.figures(c.output[k])
		}
		for x in r.records {
			row << if v := x.values[k] { flowsheet.figures(v) } else { '—' }
		}
		rows << row
	}
	flowsheet.write_rows(mut b, rows)
	for x in r.records {
		if x.note != '' {
			b.writeln('')
			b.writeln('${x.name} has no value where it says —: ${x.note}')
		}
	}
	for v in r.valves {
		if v.sized {
			b.writeln('')
			b.writeln('${v.name} has a Kv of ${flowsheet.figures(v.kv * 3600.0)} m³/h, which passes its steady flow.')
		}
	}
	if r.warnings.len > 0 {
		b.writeln('')
		for w in r.warnings {
			b.writeln('warning: ${w}')
		}
	}
	if c := r.closure {
		b.writeln('')
		b.writeln('What went in, came out and stayed closes to ${flowsheet.figures(c.material)} of its material and ${flowsheet.figures(c.energy)} of its energy.')
	}
	return b.str()
}

fn counted(n int, what string) string {
	return if n == 1 { '1 ${what}' } else { '${n} ${what}s' }
}
