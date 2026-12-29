module service

import components
import dynamics
import envelope
import fit
import flowsheet
import json2
import math
import quantity
import study
import sync

// Runs (M14 step 5, D14): solves, studies, optimisations, reconciliations,
// runs through time, fits, envelopes, binary diagrams, steam tables and
// kinetics checks, each on the service's
// worker thread so the reader keeps reading. A run's answer comes when it's
// done, as the command line's own JSON report and its tables in the
// session's unit set (D12). Its progress comes as reflux/progress
// notifications, and $/cancelRequest stops it within a pass, a point or a
// trace's point, answered as cancelled with what it had done.

// Tools are the runs whose code is the command line's, in module main,
// which the service can't import: main gives them, as it gives the unit
// makers (M4's D1). Each answers the command's own JSON, or refuses.
pub interface Tools {
	envelope(loaded flowsheet.Loaded, file string, stream string, stop envelope.Stops) !string
	binary(loaded flowsheet.Loaded, file string, a string, b string, at string, stop envelope.Stops) !string
	water(a string, b string, if97 bool) !string
	kinetics(text string, file string, state []string) !string
	rates(text string, file string, state []string) !string
}

// NoTools is a session without main's runs: the protocol's tests.
pub struct NoTools {}

// envelope refuses: the protocol's tests have no envelope.
pub fn (t NoTools) envelope(_ flowsheet.Loaded, _ string, _ string, _ envelope.Stops) !string {
	return error("this session has no envelopes: they're reflux serve's")
}

// binary refuses: the protocol's tests have no binary.
pub fn (t NoTools) binary(_ flowsheet.Loaded, _ string, _ string, _ string, _ string, _ envelope.Stops) !string {
	return error("this session has no binary diagrams: they're reflux serve's")
}

// water refuses: the protocol's tests have no water.
pub fn (t NoTools) water(_ string, _ string, _ bool) !string {
	return error("this session has no steam tables: they're reflux serve's")
}

// kinetics refuses: the protocol's tests have no kinetics.
pub fn (t NoTools) kinetics(_ string, _ string, _ []string) !string {
	return error("this session has no kinetics checks: they're reflux serve's")
}

// rates refuses: the protocol's tests have no rates.
pub fn (t NoTools) rates(_ string, _ string, _ []string) !string {
	return error("this session has no rates explained: they're reflux serve's")
}

// Flag is a run's cancel: set by the reader, read by the worker between
// passes. Once set it stays set.
@[heap]
pub struct Flag {
mut:
	mu  &sync.Mutex = sync.new_mutex()
	set bool
}

// stop is whether the run has been cancelled.
pub fn (mut f Flag) stop() bool {
	f.mu.lock()
	v := f.set
	f.mu.unlock()
	return v
}

// cancel cancels the run.
pub fn (mut f Flag) cancel() {
	f.mu.lock()
	f.set = true
	f.mu.unlock()
}

// The methods that run on the worker.
const run_methods = ['reflux/solve', 'reflux/study', 'reflux/optimize', 'reflux/reconcile',
	'reflux/dynamic', 'reflux/fit', 'reflux/envelope', 'reflux/binary', 'reflux/water',
	'reflux/kinetics', 'reflux/rates']

// Job is a run as the reader prepared it: everything it needs, taken from
// the session while the reader held it, so the worker touches nothing the
// reader changes.
@[heap]
struct Job {
	id      string // the request's id, as JSON
	method  string
	flag    &Flag = &Flag{}
	units   UnitSet
	file    string // the document's path, for the reports
	dir     string
	text    string
	loaded  ?flowsheet.Loaded
	db      ?components.Database
	name    string // the study's, or whatever else the file names
	workers int = 1 // a study's or optimisation's
	args    []string // the envelope's stream; the binary's two and at; water's two and IF97; a kinetics state
	// the document's, for keeping what its solve gave (M15 step 4)
	uri     string
	version int
	solves  &Solves = &Solves{}
	// a drain's: no run, only its turn in the queue
	drained ?chan bool
}

// Runs are the runs asked for and not yet answered, by request id.
@[heap]
struct Runs {
mut:
	mu    &sync.Mutex = sync.new_mutex()
	flags map[string]&Flag
}

fn (mut r Runs) add(id string, f &Flag) {
	r.mu.lock()
	r.flags[id] = f
	r.mu.unlock()
}

fn (mut r Runs) done(id string) {
	r.mu.lock()
	r.flags.delete(id)
	r.mu.unlock()
}

// cancel cancels the run of a request id, if it's asked for and not yet
// answered.
fn (mut r Runs) cancel(id string) {
	r.mu.lock()
	if mut f := r.flags[id] {
		f.cancel()
	}
	r.mu.unlock()
}

// worker answers the queue's jobs in order, until it's closed.
fn worker(mut out Sink, jobs chan &Job, tools Tools, mut runs Runs) {
	for {
		j := <-jobs or { break }
		if done := j.drained {
			done <- true
			continue
		}
		out.send(run_job(j, mut out, tools))
		runs.done(j.id)
	}
}

// enqueue takes a run's request: its params read and its document's
// state taken here, on the reader, then the job queued for the worker,
// which answers it. A request it can't run is answered at once.
fn (mut s Server) enqueue(m Message) {
	j := s.job(m) or {
		code := if err is RpcError { err.code } else { request_failed }
		s.out.send(error_response(m.id, code, err.msg()))
		return
	}
	s.start_worker()
	s.runs.add(j.id, j.flag)
	s.jobs <- j
}

fn (mut s Server) start_worker() {
	if s.working {
		return
	}
	s.working = true
	spawn worker(mut s.out, s.jobs, s.tools, mut s.runs)
}

// drain waits until every run asked for so far is answered: the tests'.
pub fn (mut s Server) drain() {
	if !s.working {
		return
	}
	done := chan bool{cap: 1}
	s.jobs <- &Job{
		drained: done
	}
	_ := <-done
}

// cancel_request is $/cancelRequest: the run stops at its next pass, or
// isn't begun. A request that isn't running, or is answered, is ignored.
fn (mut s Server) cancel_request(params json2.Any) ! {
	raw := need(params, '', 'id')!
	id := id_text(raw) or { return rpc_error(invalid_params, 'id: a number or a string') }
	s.runs.cancel(id)
}

// job reads a run's params and takes what it needs from the session.
fn (mut s Server) job(m Message) !&Job {
	if !s.initialized {
		return rpc_error(server_not_initialized, 'initialize comes first')
	}
	if s.shut_down {
		return rpc_error(invalid_request, 'the server is shut down: only exit is left')
	}
	p := m.params
	match m.method {
		'reflux/water' {
			a := need_string(p, '', 'a')!
			b := need_string(p, '', 'b')!
			if97 := if v := field(p, 'if97') { v is bool && v as bool } else { false }
			return &Job{
				id:     m.id
				method: m.method
				units:  s.units
				args:   [a, b, if97.str()]
			}
		}
		else {}
	}
	uri := need_string(need_object(p, '', 'textDocument')!, 'textDocument.', 'uri')!
	doc := s.docs[uri] or { return rpc_error(invalid_params, '${uri} is not open') }
	doc_file := uri_path(uri) or { uri }
	mut j := &Job{
		id:      m.id
		method:  m.method
		units:   s.units
		file:    doc_file
		dir:     file_dir(uri)
		text:    doc.text
		uri:     uri
		version: doc.version
		solves:  s.solves
	}
	if m.method in ['reflux/fit', 'reflux/kinetics', 'reflux/rates'] {
		// Neither is a flowsheet: each is read on the worker from its text.
		s.open_db()
		j = &Job{
			...j
			db:   s.db
			name: if v := field(p, 'name') { v.str() } else { '' }
			args: if v := field(p, 'state') { strings_of(v) } else { []string{} }
		}
		return j
	}
	st := s.state(uri) or { return rpc_error(invalid_params, '${uri} is not open') }
	loaded := if st.checked.clean { st.checked.loaded } else { none }
	l := loaded or {
		first := st.checked.diagnostics[0] or {
			return rpc_error(request_failed, "${uri} doesn't load as a flowsheet")
		}
		return rpc_error(request_failed, "${uri} doesn't load: line ${doc.text[..math.min(first.start, doc.text.len)].count('\n') + 1}: ${first.message}")
	}
	workers := if v := field(p, 'workers') { as_int(v) or { 1 } } else { 1 }
	if workers < 1 || workers > 64 {
		return rpc_error(invalid_params, 'workers: from 1 to 64')
	}
	mut name := ''
	mut args := []string{}
	match m.method {
		'reflux/study' {
			name = pick_run('study', l.studies.map(it.name), p)!
		}
		'reflux/optimize' {
			name = pick_run('optimisation', l.optimizations.map(it.name), p)!
		}
		'reflux/reconcile' {
			name = pick_run('reconciliation', l.reconciliations.map(it.name), p)!
		}
		'reflux/dynamic' {
			name = pick_run('run through time', l.dynamics.map(it.name), p)!
		}
		'reflux/envelope' {
			args = [if v := field(p, 'stream') { v.str() } else { '' }]
		}
		'reflux/binary' {
			args = [need_string(p, '', 'a')!, need_string(p, '', 'b')!, need_string(p, '', 'at')!]
		}
		else {}
	}
	return &Job{
		...j
		loaded:  l
		name:    name
		workers: workers
		args:    args
	}
}

// pick_run is the study named, or whatever else it is, or the file's only one.
fn pick_run(what string, names []string, p json2.Any) !string {
	if v := field(p, 'name') {
		n := v.str()
		if n !in names {
			return rpc_error(invalid_params, 'name: the file has no ${what} ${n}${if names.len > 0 {
				': it has ' + names.join(', ')
			} else {
				''
			}}')
		}
		return n
	}
	if names.len == 1 {
		return names[0]
	}
	if names.len == 0 {
		return rpc_error(request_failed, 'the file has no ${what}')
	}
	return rpc_error(invalid_params, 'name: the file has ${names.len}, ${names.join(', ')}: name one')
}

fn strings_of(v json2.Any) []string {
	if v is []json2.Any {
		return v.map(it.str())
	}
	return []string{}
}

// Progress tells the client a run's progress, as reflux/progress
// notifications, and stops it when its flag is set. It's every watcher a
// run takes: a solve's (flowsheet.Watcher), a study's, an optimisation's and
// a reconciliation's (study.Watcher), a run through time's
// (dynamics.Watcher), a trace's (envelope.Stops). A study's workers share
// it, so what it counts is behind a lock.
@[heap]
struct Progress {
mut:
	out   &Sink
	id    string
	flag  &Flag
	mu    &sync.Mutex = sync.new_mutex()
	done  int
	total int
	lasts f64 // s, a run through time's
	said  f64 = -1 // how far it had got when last told
}

fn (mut p Progress) say(fields string) {
	p.out.send(notification('reflux/progress', '{"id":${p.id},${fields}}'))
}

fn (mut p Progress) began(b flowsheet.Began) {
	p.say('"kind":"block","block":${b.block},"units":${strings_json(b.units)},"tears":${strings_json(b.tears)},"specs":${strings_json(b.specs)}')
}

fn (mut p Progress) passed(q flowsheet.Pass) {
	p.say('"kind":"pass","block":${q.block},"number":${q.number},"tears":${numbers_json(q.tears)},"specs":${numbers_json(q.specs)}')
}

fn (mut p Progress) ended(block int) {
	p.say('"kind":"ended","block":${block}')
}

fn (mut p Progress) point(q study.Point) {
	p.mu.lock()
	p.done++
	done := p.done
	p.mu.unlock()
	p.say('"kind":"point","index":${q.index},"status":"${q.status}","done":${done},"total":${p.total}')
}

// at is how far a run through time has got, told at each hundredth of it.
fn (mut p Progress) at(t f64) {
	if t - p.said < 0.01 * p.lasts && t < p.lasts {
		return
	}
	p.said = t
	p.say('"kind":"time","at":${json_number(t)},"lasts":${json_number(p.lasts)}')
}

fn (mut p Progress) stop() bool {
	return p.flag.stop()
}

fn strings_json(a []string) string {
	return '[' + a.map(str_json(it)).join(',') + ']'
}

fn numbers_json(a []f64) string {
	return '[' + a.map(json_number(it)).join(',') + ']'
}

// answered is a run's answer: its report, the command's own JSON; its
// tables in the unit set; and its CSV, the command's --csv, or null where
// the command writes none.
fn (j &Job) answered(report string, tables []string, csv ?string) string {
	return result(j.id, j.answer_body(report, tables, csv))
}

fn (j &Job) answer_body(report string, tables []string, csv ?string) string {
	c := if text := csv { str_json(text) } else { 'null' }
	said := said_json(report, j.units)
	more := if said == '' { '' } else { ',"said":${said}' }
	return '{"report":${compact(report)},"tables":[${tables.join(',')}],"csv":${c}${more}}'
}

// said_in are the keys of a report's messages, whatever the report. A spec's text, a
// parameter's or a name is the file's own, and stays as it's written there.
const said_in = ['message', 'reason', 'why', 'warnings', 'notes', 'note', 'transport_notes', 'ended']

// said_json is what a report's messages say in the reader's units (M16's D16): an
// object of each that has an SI amount in it, as the report has it, to how it's to be
// shown. The report itself stays the command's own, in SI. Empty where there are none.
pub fn said_json(report string, set UnitSet) string {
	mut out := []string{}
	mut seen := map[string]bool{}
	mut said := false // under the last key read
	mut i := 0
	for i < report.len {
		if report[i] != `"` {
			i++
			continue
		}
		from := i
		i++
		for i < report.len && report[i] != `"` {
			i += if report[i] == `\\` { 2 } else { 1 }
		}
		i++
		if i > report.len {
			break
		}
		literal := report[from..i]
		if i < report.len && report[i] == `:` {
			said = literal[1..literal.len - 1] in said_in
			continue
		}
		if !said || literal in seen {
			continue
		}
		seen[literal] = true
		text := json2.decode[string](literal) or { continue }
		in_units := restated(text, set)
		if in_units != text {
			out << '${literal}:${str_json(in_units)}'
		}
	}
	return if out.len == 0 { '' } else { '{${out.join(',')}}' }
}

// compact is a JSON text without the whitespace outside its strings: a
// report as one line, for the lines framing, its numbers' text untouched.
pub fn compact(json string) string {
	mut out := []u8{cap: json.len}
	mut in_string, mut escaped := false, false
	for c in json.bytes() {
		if in_string {
			out << c
			if escaped {
				escaped = false
			} else if c == `\\` {
				escaped = true
			} else if c == `"` {
				in_string = false
			}
		} else if c == `"` {
			in_string = true
			out << c
		} else if c !in [` `, `\n`, `\r`, `\t`] {
			out << c
		}
	}
	return out.bytestr()
}

// cancelled_answer is a cancelled run's answer: LSP's RequestCancelled,
// with what the run had done as its data, where it has a report.
fn (j &Job) cancelled_answer(reason string, report string, tables []string, csv ?string) string {
	data := if report == '' { '' } else { ',"data":${j.answer_body(report, tables, csv)}' }
	return '{"jsonrpc":"2.0","id":${j.id},"error":{"code":${request_cancelled},"message":${str_json(reason)}${data}}}'
}

// run_job runs one job and returns its answer.
fn run_job(j &Job, mut out Sink, tools Tools) string {
	mut prog := &Progress{
		out:  out
		id:   j.id
		flag: j.flag
	}
	if prog.stop() {
		return j.cancelled_answer('cancelled before it began', '', [], none)
	}
	return match j.method {
		'reflux/solve' { run_solve(j, mut prog) }
		'reflux/study' { run_study(j, mut prog) }
		'reflux/optimize' { run_optimize(j, mut prog) }
		'reflux/reconcile' { run_reconcile(j, mut prog) }
		'reflux/dynamic' { run_dynamic(j, mut prog) }
		'reflux/fit' { run_fit(j, mut prog) }
		'reflux/envelope' { run_envelope(j, tools, mut prog) }
		'reflux/binary' { run_binary(j, tools, mut prog) }
		'reflux/water' { run_water(j, tools) }
		'reflux/kinetics' { run_kinetics(j, tools) }
		'reflux/rates' { run_rates(j, tools) }
		else { error_response(j.id, method_not_found, 'no run ${j.method}') }
	}
}

// kept keeps what a document's solve gave, for its expressions' values.
fn (j &Job) kept(v &Solved) {
	mut solves := unsafe { j.solves }
	solves.keep(j.uri, v)
}

fn run_solve(j &Job, mut prog Progress) string {
	l := j.loaded or { return error_response(j.id, internal_error, 'no flowsheet') }
	sol := l.solve_watched(mut prog) or {
		r := flowsheet.Report{
			...l.failure(err)
			file: j.file
		}
		if err is flowsheet.FlowsheetError && err.kind == .cancelled {
			return j.cancelled_answer(err.reason, r.json(), [], none)
		}
		j.kept(&Solved{ version: j.version, failed: true })
		// A failed solve writes no CSV: the command takes away its file.
		return j.answered(r.json(), [], none)
	}
	x, why := l.variables.values(sol)
	mut found := map[string]f64{}
	for spec in sol.specs {
		found[spec.key] = spec.value
	}
	j.kept(&Solved{
		version: j.version
		loaded:  l
		x:       x
		why:     why
		found:   found
	})
	r := flowsheet.Report{
		...l.report(sol)
		file: j.file
	}
	mut tables := stream_tables(r, j.units)
	tables << energy_tables(r, j.units)
	tables << unit_tables(r, j.units)
	return j.answered(r.json(), tables, r.csv())
}

fn run_study(j &Job, mut prog Progress) string {
	l := j.loaded or { return error_response(j.id, internal_error, 'no flowsheet') }
	k := l.studies.map(it.name).index(j.name)
	plan := l.studies[k] or { return error_response(j.id, internal_error, 'no study ${j.name}') }
	prog.total = study.order(plan).len
	res := study.run(l, plan, workers: j.workers, watch: prog)
	r := res.report(j.file, l.specs.map(it.name))
	tables := [study_table(r, plan, j.units)]
	if res.cancelled {
		n := res.points.filter(it.cancelled).len
		return j.cancelled_answer('cancelled, ${n} of ${res.points.len} points not solved',
			r.json(), tables, r.csv())
	}
	return j.answered(r.json(), tables, r.csv())
}

fn run_optimize(j &Job, mut prog Progress) string {
	l := j.loaded or { return error_response(j.id, internal_error, 'no flowsheet') }
	k := l.optimizations.map(it.name).index(j.name)
	plan := l.optimizations[k] or {
		return error_response(j.id, internal_error, 'no optimisation ${j.name}')
	}
	o := study.optimize(l, plan, workers: j.workers, watch: prog)
	r := o.report(j.file, l.specs.map(it.name))
	tables := optimize_tables(r, plan, j.units)
	if o.cancelled {
		return j.cancelled_answer('cancelled', r.json(), tables, r.csv())
	}
	return j.answered(r.json(), tables, r.csv())
}

fn run_reconcile(j &Job, mut prog Progress) string {
	l := j.loaded or { return error_response(j.id, internal_error, 'no flowsheet') }
	k := l.reconciliations.map(it.name).index(j.name)
	plan := l.reconciliations[k] or {
		return error_response(j.id, internal_error, 'no reconciliation ${j.name}')
	}
	done := study.reconcile(l, plan, watch: prog)
	r := done.report(j.file, l.specs.map(it.name))
	if done.cancelled {
		return j.cancelled_answer('cancelled', r.json(), [], none)
	}
	return j.answered(r.json(), reconcile_tables(r, plan, j.units), r.csv())
}

fn run_dynamic(j &Job, mut prog Progress) string {
	l := j.loaded or { return error_response(j.id, internal_error, 'no flowsheet') }
	k := l.dynamics.map(it.name).index(j.name)
	plan := l.dynamics[k] or {
		return error_response(j.id, internal_error, 'no run through time ${j.name}')
	}
	prog.lasts = plan.lasts
	done := dynamics.run_watched(l, plan, mut prog) or {
		if prog.stop() {
			return j.cancelled_answer('cancelled before it moved', '', [], none)
		}
		return j.answered(dynamics.failure(plan, j.file, err).json(), [], none)
	}
	r := done.report(l, j.file)
	tables := [run_table(r, l, plan, j.units)]
	if done.cancelled {
		return j.cancelled_answer('cancelled', r.json(), tables, r.csv())
	}
	return j.answered(r.json(), tables, r.csv())
}

fn run_fit(j &Job, mut _ Progress) string {
	fits := flowsheet.load_fits_text(j.text, db: j.db, dir: j.dir) or {
		r := fit.load_failure(j.file, err)
		return j.answered(r.json(), [], none)
	}
	fit_names := fits.fits.map(it.name)
	name := pick_run('fit', fit_names, if j.name == '' {
		json2.Any(map[string]json2.Any{})
	} else {
		json2.Any({
			'name': json2.Any(j.name)
		})
	}) or { return error_response(j.id, invalid_params, err.msg()) }
	fitted := fit.run(fits, fits.fits[fit_names.index(name)])
	r := fitted.report(j.file, fits)
	return j.answered(r.json(), fit_tables(r, j.units), r.csv())
}

fn run_envelope(j &Job, tools Tools, mut prog Progress) string {
	l := j.loaded or { return error_response(j.id, internal_error, 'no flowsheet') }
	report := tools.envelope(l, j.file, j.args[0] or { '' }, prog) or {
		if prog.stop() {
			return j.cancelled_answer('cancelled', '', [], none)
		}
		return error_response(j.id, request_failed, restated(err.msg(), j.units))
	}
	return j.answered(report, envelope_tables(report, j.units), none)
}

fn run_binary(j &Job, tools Tools, mut prog Progress) string {
	l := j.loaded or { return error_response(j.id, internal_error, 'no flowsheet') }
	report := tools.binary(l, j.file, j.args[0], j.args[1], j.args[2], prog) or {
		if prog.stop() {
			return j.cancelled_answer('cancelled', '', [], none)
		}
		return error_response(j.id, request_failed, restated(err.msg(), j.units))
	}
	return j.answered(report, binary_tables(report, j.units), none)
}

fn run_water(j &Job, tools Tools) string {
	report := tools.water(j.args[0], j.args[1], j.args[2] == 'true') or {
		return error_response(j.id, request_failed, restated(err.msg(), j.units))
	}
	return j.answered(report, water_tables(report, j.units), none)
}

fn run_kinetics(j &Job, tools Tools) string {
	report := tools.kinetics(j.text, j.file, j.args) or {
		return error_response(j.id, request_failed, restated(err.msg(), j.units))
	}
	return j.answered(report, [], none)
}

// run_rates is each rate as reflux reads it, and at a state its factors:
// `reflux kinetics explain FILE [STATE] --json`.
fn run_rates(j &Job, tools Tools) string {
	report := tools.rates(j.text, j.file, j.args) or {
		return error_response(j.id, request_failed, restated(err.msg(), j.units))
	}
	return j.answered(report, [], none)
}

// Tables (D12): each a run's numbers in the session's unit set, a row a
// stream or a point, a column a quantity with its unit; null where there's
// no number. Copying gives the report's numbers, which are SI.

struct Column {
	name string
	dim  ?quantity.Dimension // none: shown in its SI unit, si
	si   string
}

// table_json is a table: its columns' units are the set's for their
// dimension, each value converted to it.
fn table_json(name string, label string, cols []Column, labels []string, rows [][]f64, set UnitSet) string {
	mut heads := []string{}
	for c in cols {
		heads << '{"name":${str_json(c.name)},"unit":${str_json(column_unit(c, set))}}'
	}
	mut out := []string{}
	for i, row in rows {
		mut vs := []string{}
		for k, x in row {
			vs << json_number(converted(x, cols[k], set))
		}
		out << '{"label":${str_json(labels[i])},"values":[${vs.join(',')}]}'
	}
	return '{"name":${str_json(name)},"label":${str_json(label)},"columns":[${heads.join(',')}],"rows":[${out.join(',')}]}'
}

fn column_unit(c Column, set UnitSet) string {
	if d := c.dim {
		return display_unit(set, d)
	}
	return c.si
}

fn converted(x f64, c Column, set UnitSet) f64 {
	if !math.is_finite(x) {
		return math.nan()
	}
	if d := c.dim {
		return in_unit(x, d, display_unit(set, d)) or { math.nan() }
	}
	return x
}
