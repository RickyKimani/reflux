module capi

// Flowsheets through the C API (M10b steps 1, 4 and 5): a flowsheet crosses
// as a file's text, loaded by the file's own reader with the command line's
// unit types, and its results as the command line's reports, JSON (D2). A
// handle holds the flowsheet and its last two solutions, so that a solve
// can start from them as a study's next point does (D4), and its inputs
// change by key (D6). A handle is used by one thread at a time: another
// thread's call while one runs is REFLUX_BUSY, never a race.
import columns
import components
import dynamics
import fit
import flowsheet
import json2
import math
import reactors
import study

// The codes beyond M10a's (reflux.h).
const flowsheet_error = i32(-6)
const busy = i32(-7)

// FlowsheetState is what a flowsheet's handle refers to, and changes as it's
// solved and its inputs set.
@[heap]
struct FlowsheetState {
mut:
	loaded  flowsheet.Loaded
	file    string    // the name its reports give it, as the command line's give the path
	classes PyClasses // its `python` units'
	busy    bool      // a call is using it: set and cleared under the registry's lock
	// The last solve: its solution and the one before, for a warm start, or
	// its failure's report.
	last    ?flowsheet.Solution
	before  ?flowsheet.Solution
	failure ?flowsheet.Report
	// The inputs set since it was loaded, in the order first set, and their
	// values now, at the last solution and at the one before: a study's
	// predictor's points (M8's D6).
	keys     []string
	x        []f64
	last_x   []f64
	before_x []f64
}

// FlowsheetItem is a flowsheet's handle's item: the state it shares with
// every call, behind its busy flag.
struct FlowsheetItem {
	state &FlowsheetState
}

// unit_makers is every unit type the command line's files may use beyond
// M4's: the reactors' (M9) and the columns' (M7), as main.v's are.
fn unit_makers() map[string]flowsheet.Maker {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	return makers
}

// optional_text reads a text that may be NULL, which is ''.
fn optional_text(p &char, what string) !string {
	if p == unsafe { nil } {
		return ''
	}
	return text_in(p, what)
}

// database_or_default is the database of a handle, or none for 0: the data
// root's, which the loader opens itself. (V has no Result of an Option.)
fn database_or_default(db i64, buf &char, buf_len i32) (?components.Database, i32) {
	if db == 0 {
		return none, ok
	}
	d := database_of(db) or { return none, failed(err, buf, buf_len) }
	return d, ok
}

// load_failed writes a failure's report, and returns REFLUX_FLOWSHEET_ERROR
// with its reason, or REFLUX_TOO_SMALL if the report doesn't fit.
fn load_failed(report string, reason string, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	code := write_text(report, out, out_len, needed, buf, buf_len)
	if code != ok {
		return code
	}
	return fail(flowsheet_error, buf, buf_len, reason)
}

// reflux_flowsheet_load reads a flowsheet from its text.
@[export: 'reflux_flowsheet_load']
pub fn reflux_flowsheet_load(db i64, text &char, dir &char, file &char, unit_fn UnitFn, classes &&char, contexts &i64, n_classes i32, fs &i64, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	if fs == unsafe { nil } {
		return fail(bad_argument, buf, buf_len, 'flowsheet is NULL')
	}
	if needed != unsafe { nil } {
		unsafe {
			*needed = 0
		}
	}
	t := text_in(text, 'text') or { return failed(err, buf, buf_len) }
	d := optional_text(dir, 'dir') or { return failed(err, buf, buf_len) }
	name := optional_text(file, 'file') or { return failed(err, buf, buf_len) }
	py, has := classes_of(unit_fn, classes, contexts, n_classes) or {
		return failed(err, buf, buf_len)
	}
	database, code := database_or_default(db, buf, buf_len)
	if code != ok {
		return code
	}
	registered := if has { ?flowsheet.Classes(py) } else { none }
	l := flowsheet.load_text(t,
		db:      database
		dir:     d
		makers:  unit_makers()
		classes: registered
	) or {
		report := flowsheet.Report{
			...flowsheet.load_failure(err)
			file: name
		}
		return load_failed(report.json(), err.msg(), out, out_len, needed, buf, buf_len)
	}
	unsafe {
		*fs = add(FlowsheetItem{&FlowsheetState{
			loaded:  l
			file:    name
			classes: py
		}})
	}
	return ok
}

// solve solves the flowsheet, cold or from its last two solutions as a
// study's next point starts (M8's D6): the last solution, and the one
// before it for the predictor where the inputs set between them moved along
// one input in one direction. A cold solve starts afresh, as a study's
// chunk does: the next warm one has only it to start from. A failure leaves
// nothing to start from, as in a study.
fn (mut st FlowsheetState) solve(warm bool) ! {
	mut from := ?flowsheet.Start(none)
	if warm {
		if b := st.last {
			mut q := 1.0
			mut a := ?flowsheet.Solution(none)
			if s := st.before {
				if k := study.ratio(st.before_x, st.last_x, st.x) {
					a, q = s, k
				}
			}
			from = flowsheet.Start{
				last:   b
				before: a
				ratio:  q
			}
		}
	}
	sol := st.attempt(from) or {
		st.failure = flowsheet.Report{
			...st.loaded.failure(err)
			file: st.file
		}
		st.last, st.before = none, none
		return err
	}
	st.failure = none
	if from != none {
		st.before, st.before_x = st.last, st.last_x.clone()
	} else {
		st.before, st.before_x = none, []f64{}
	}
	st.last, st.last_x = sol, st.x.clone()
}

// attempt is one solve, from a start or cold.
fn (st &FlowsheetState) attempt(from ?flowsheet.Start) !flowsheet.Solution {
	if f := from {
		return st.loaded.solve_from(f)
	}
	return st.loaded.solve()
}

// reflux_flowsheet_solve solves a flowsheet, cold or warm.
@[export: 'reflux_flowsheet_solve']
pub fn reflux_flowsheet_solve(fs i64, warm i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	if warm !in [i32(0), 1] {
		return fail(bad_argument, buf, buf_len, 'warm is ${warm}: 1 starts from the last solution, 0 cold')
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	st.solve(warm == 1) or { return fail(flowsheet_error, buf, buf_len, err.msg()) }
	return ok
}

// reflux_flowsheet_report writes the last solve's report.
@[export: 'reflux_flowsheet_report']
pub fn reflux_flowsheet_report(fs i64, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	if f := st.failure {
		return write_text(f.json(), out, out_len, needed, buf, buf_len)
	}
	sol := st.last or {
		return fail(bad_argument, buf, buf_len, 'flowsheet ${fs} has no solve to report: solve it first')
	}
	report := flowsheet.Report{
		...st.loaded.report(sol)
		file: st.file
	}
	return write_text(report.json(), out, out_len, needed, buf, buf_len)
}

// What reflux_flowsheet_streams writes of each stream (reflux.h): the
// stream's own values, and each phase's beside its composition.
const stream_values = 9
const stream_phase_values = 7

// stream_width is a stream's row: its values, four values per compound, and
// each place's values and composition.
fn stream_width(nc int) int {
	return stream_values + 4 * nc + n_places * (stream_phase_values + nc)
}

// or_nan is a report's number, or NaN for its null.
fn or_nan(x ?f64) f64 {
	return x or { math.nan() }
}

// stream_rows is a stream table's numbers, a row each, as reflux.h has
// them: every one the report's own, NaN for its null and a place with no
// phase.
fn stream_rows(streams []flowsheet.StreamReport, nc int) []f64 {
	w := stream_width(nc)
	mut out := []f64{len: streams.len * w, init: math.nan()}
	for i, s in streams {
		mut k := i * w
		for x in [s.t, s.p, s.vapour_fraction, s.molar_flow, s.mass_flow, s.volume_flow, s.h, s.s,
			s.v] {
			out[k] = x
			k++
		}
		for v in [s.molar_flows, s.mass_flows, s.mole_fractions, s.mass_fractions] {
			for x in v {
				out[k] = x
				k++
			}
		}
		for ph in s.phases {
			j := match ph.phase {
				'liquid' { 0 }
				'vapour' { 1 }
				else { 2 }
			}
			mut at := i * w + stream_values + 4 * nc + j * (stream_phase_values + nc)
			for x in [ph.fraction, ph.h, ph.s, ph.v, or_nan(ph.viscosity),
				or_nan(ph.thermal_conductivity), or_nan(ph.surface_tension)] {
				out[at] = x
				at++
			}
			for x in ph.mole_fractions {
				out[at] = x
				at++
			}
		}
	}
	return out
}

// reflux_flowsheet_layout writes the shape of the flowsheet's stream table,
// which no solve or input changes.
@[export: 'reflux_flowsheet_layout']
pub fn reflux_flowsheet_layout(fs i64, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	return write_text(json2.encode(st.loaded.layout()), out, out_len, needed, buf, buf_len)
}

// reflux_flowsheet_streams writes the last solution's stream table as
// numbers, without the rest of its report (M10b step 12's fallback).
@[export: 'reflux_flowsheet_streams']
pub fn reflux_flowsheet_streams(fs i64, out &f64, out_len i64, needed &i64, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	if st.failure != none {
		return fail(bad_argument, buf, buf_len, 'flowsheet ${fs} failed its last solve: its report says why')
	}
	sol := st.last or {
		return fail(bad_argument, buf, buf_len, 'flowsheet ${fs} has no solution: solve it first')
	}
	streams := st.loaded.stream_reports(sol)
	nc := if streams.len > 0 { streams[0].molar_flows.len } else { 0 }
	n := i64(streams.len) * stream_width(nc)
	if needed != unsafe { nil } {
		unsafe {
			*needed = n
		}
	}
	if out == unsafe { nil } || out_len < n {
		return fail(too_small, buf, buf_len, 'the stream table takes ${n} numbers, and the room is ${out_len}')
	}
	rows := stream_rows(streams, nc)
	unsafe { vmemcpy(out, rows.data, int(n) * int(sizeof(f64))) }
	return ok
}

// reflux_flowsheet_text writes the flowsheet's file as it stands.
@[export: 'reflux_flowsheet_text']
pub fn reflux_flowsheet_text(fs i64, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	return write_text(st.loaded.write(), out, out_len, needed, buf, buf_len)
}

// InputEntry is an input as reflux_flowsheet_inputs writes it.
struct InputEntry {
	key   string
	value f64    // SI
	unit  string // its SI unit, '' for a pure number
	text  string // as the file writes it now
	line  int    // in the text it was loaded from, 0 for one set since
}

fn entry(i flowsheet.Input) InputEntry {
	return InputEntry{
		key:   i.key
		value: i.value
		unit:  if i.dim.is_dimensionless() { '' } else { flowsheet.si_text(i.dim) }
		text:  i.text
		line:  i.line
	}
}

// reflux_flowsheet_inputs writes every input of the flowsheet, or one.
@[export: 'reflux_flowsheet_inputs']
pub fn reflux_flowsheet_inputs(fs i64, key &char, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	k := optional_text(key, 'key') or { return failed(err, buf, buf_len) }
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	if k == '' {
		entries := st.loaded.inputs().map(entry(it))
		return write_text(json2.encode(entries), out, out_len, needed, buf, buf_len)
	}
	i := st.loaded.input(k) or { return fail(flowsheet_error, buf, buf_len, err.msg()) }
	return write_text(json2.encode([entry(i)]), out, out_len, needed, buf, buf_len)
}

// reflux_flowsheet_set changes inputs by key.
@[export: 'reflux_flowsheet_set']
pub fn reflux_flowsheet_set(fs i64, keys &&char, values &f64, n i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	ks := texts_in(keys, n, 'keys') or { return failed(err, buf, buf_len) }
	if n > 0 && values == unsafe { nil } {
		return fail(bad_argument, buf, buf_len, 'values is NULL')
	}
	mut vs := []f64{cap: int(n)}
	for i in 0 .. int(n) {
		v := unsafe { values[i] }
		if !math.is_finite(v) {
			return fail(bad_argument, buf, buf_len, 'values[${i}] is ${v}')
		}
		if ks[i] in ks[..i] {
			return fail(bad_argument, buf, buf_len, 'keys[${i}] is ${ks[i]}, set already in this call')
		}
		vs << v
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	mut chosen := []flowsheet.Input{cap: ks.len}
	for k in ks {
		chosen << st.loaded.input(k) or { return fail(flowsheet_error, buf, buf_len, err.msg()) }
	}
	st.loaded = st.loaded.with(chosen, vs) or {
		return fail(flowsheet_error, buf, buf_len, err.msg())
	}
	for i, k in ks {
		j := st.keys.index(k)
		if j >= 0 {
			st.x[j] = vs[i]
		} else {
			st.keys << k
			st.x << vs[i]
		}
	}
	return ok
}

// plan_index is the plan a call names, by its name, or the only one for ''.
// (Not `pick`: capi's fuzz test has its own, and an internal test's
// functions share the module's names.)
fn plan_index(names []string, name string, what string) !int {
	if name == '' {
		if names.len == 1 {
			return 0
		}
		listed := if names.len == 0 { 'none' } else { names.join(', ') }
		return bad('name which ${what} to run: the flowsheet has ${listed}')
	}
	k := names.index(name)
	if k < 0 {
		listed := if names.len == 0 { 'none' } else { names.join(', ') }
		return bad('no ${what} ${name}: the flowsheet has ${listed}')
	}
	return k
}

// reflux_flowsheet_study runs a study, the file's own or one given as text.
@[export: 'reflux_flowsheet_study']
pub fn reflux_flowsheet_study(fs i64, name &char, text &char, workers i32, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	n := optional_text(name, 'name') or { return failed(err, buf, buf_len) }
	given := optional_text(text, 'text') or { return failed(err, buf, buf_len) }
	if workers < 1 {
		return fail(bad_argument, buf, buf_len, 'workers is ${workers}: 1 or more')
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	plans := if given == '' {
		st.loaded.studies
	} else {
		st.loaded.studies_from(given) or {
			report := study.load_failure(st.file, err)
			return load_failed(report.json(), err.msg(), out, out_len, needed, buf, buf_len)
		}
	}
	k := plan_index(plans.map(it.name), n, 'study') or { return failed(err, buf, buf_len) }
	result := study.run(st.loaded, plans[k], workers: int(workers))
	report := result.report(st.file, st.loaded.specs.map(it.name))
	return write_text(report.json(), out, out_len, needed, buf, buf_len)
}

// reflux_flowsheet_optimize runs one of the file's optimisations.
@[export: 'reflux_flowsheet_optimize']
pub fn reflux_flowsheet_optimize(fs i64, name &char, workers i32, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	n := optional_text(name, 'name') or { return failed(err, buf, buf_len) }
	if workers < 1 {
		return fail(bad_argument, buf, buf_len, 'workers is ${workers}: 1 or more')
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	plans := st.loaded.optimizations
	k := plan_index(plans.map(it.name), n, 'optimisation') or { return failed(err, buf, buf_len) }
	optimum := study.optimize(st.loaded, plans[k], workers: int(workers))
	report := optimum.report(st.file, st.loaded.specs.map(it.name))
	return write_text(report.json(), out, out_len, needed, buf, buf_len)
}

// reflux_flowsheet_reconcile runs one of the file's reconciliations.
@[export: 'reflux_flowsheet_reconcile']
pub fn reflux_flowsheet_reconcile(fs i64, name &char, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	n := optional_text(name, 'name') or { return failed(err, buf, buf_len) }
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	plans := st.loaded.reconciliations
	k := plan_index(plans.map(it.name), n, 'reconciliation') or { return failed(err, buf, buf_len) }
	report := study.reconcile(st.loaded, plans[k]).report(st.file, st.loaded.specs.map(it.name))
	return write_text(report.json(), out, out_len, needed, buf, buf_len)
}

// reflux_flowsheet_dynamic runs one of the file's runs through time.
@[export: 'reflux_flowsheet_dynamic']
pub fn reflux_flowsheet_dynamic(fs i64, name &char, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	n := optional_text(name, 'name') or { return failed(err, buf, buf_len) }
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	plans := st.loaded.dynamics
	k := plan_index(plans.map(it.name), n, 'run through time') or { return failed(err, buf, buf_len) }
	report := if done := dynamics.run(st.loaded, plans[k]) {
		done.report(st.loaded, st.file)
	} else {
		dynamics.failure(plans[k], st.file, err)
	}
	return write_text(report.json(), out, out_len, needed, buf, buf_len)
}

// reflux_flowsheet_derivatives writes the derivatives of expressions by inputs at the
// last solution.
@[export: 'reflux_flowsheet_derivatives']
pub fn reflux_flowsheet_derivatives(fs i64, outputs &&char, n_outputs i32, keys &&char, n_keys i32, workers i32, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	of := texts_in(outputs, n_outputs, 'outputs') or { return failed(err, buf, buf_len) }
	by := texts_in(keys, n_keys, 'keys') or { return failed(err, buf, buf_len) }
	if of.len == 0 || by.len == 0 {
		return fail(bad_argument, buf, buf_len, 'a derivative is of at least one output, by at least one input')
	}
	if workers < 1 {
		return fail(bad_argument, buf, buf_len, 'workers is ${workers}: 1 or more')
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	sol := st.last or {
		return fail(bad_argument, buf, buf_len, 'flowsheet ${fs} has no solution: solve it first')
	}
	if st.x != st.last_x {
		return fail(bad_argument, buf, buf_len, "flowsheet ${fs}'s inputs were set since its last solution: solve it again first")
	}
	report := study.slopes_at(st.loaded, sol, of, by, int(workers)) or {
		return fail(flowsheet_error, buf, buf_len, err.msg())
	}
	return write_text(json2.encode(report), out, out_len, needed, buf, buf_len)
}

// reflux_fit reads a file's fits from its text and runs one.
@[export: 'reflux_fit']
pub fn reflux_fit(db i64, text &char, dir &char, file &char, name &char, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	t := text_in(text, 'text') or { return failed(err, buf, buf_len) }
	d := optional_text(dir, 'dir') or { return failed(err, buf, buf_len) }
	f := optional_text(file, 'file') or { return failed(err, buf, buf_len) }
	n := optional_text(name, 'name') or { return failed(err, buf, buf_len) }
	database, code := database_or_default(db, buf, buf_len)
	if code != ok {
		return code
	}
	fits := flowsheet.load_fits_text(t, db: database, dir: d) or {
		report := fit.load_failure(f, err)
		return load_failed(report.json(), err.msg(), out, out_len, needed, buf, buf_len)
	}
	k := plan_index(fits.fits.map(it.name), n, 'fit') or { return failed(err, buf, buf_len) }
	fitted := fit.run(fits, fits.fits[k])
	return write_text(fitted.report(f, fits).json(), out, out_len, needed, buf, buf_len)
}
