// Runs (M14 step 5, D14, criterion 1): each golden flowsheet solved on
// the worker is its command line's report; progress is every pass as it's
// made; a run cancelled says so with what it had done, a queued one is
// never begun; a run that can't begin is refused at once; and its tables
// are in the session's unit set (D12).
module service

import columns
import envelope
import components
import fit
import flowsheet
import json2
import math
import os
import reactors
import time

const sheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')

fn all_makers() map[string]flowsheet.Maker {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	return makers
}

const run_db = components.open(components.data_root(), []string{}) or { panic(err) }

fn session(units string) (&Server, &Recorder) {
	return session_in('"${units}"')
}

// session_in starts a session in a set as initialize takes it: JSON.
fn session_in(units string) (&Server, &Recorder) {
	mut rec := &Recorder{}
	mut s := new_server(mut rec, makers: all_makers(), db: run_db)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{},"initializationOptions":{"units":${units}}}}')
	return s, rec
}

fn uri_of(path string) string {
	return 'file:///' + path.replace('\\', '/').trim_left('/')
}

fn opened(mut s Server, path string, text string) string {
	uri := uri_of(path)
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":${str_json(uri)},"version":1,"text":${str_json(text)}}}}')
	return uri
}

// written is what the session has written so far, taken under its lock: the
// worker writes while the test reads.
fn written(mut s Server, rec &Recorder) []string {
	s.out.mu.lock()
	out := rec.messages.clone()
	s.out.mu.unlock()
	return out
}

fn decoded(text string) map[string]json2.Any {
	return (json2.decode[json2.Any](text) or { panic('${err}: ${text}') }).as_map()
}

// answer_to is the response to request id, once the worker has given it.
fn answer_to(mut s Server, rec &Recorder, id int) map[string]json2.Any {
	s.drain()
	for m in written(mut s, rec) {
		d := decoded(m)
		if i := d['id'] {
			if i.str() == id.str() {
				return d
			}
		}
	}
	panic('no answer to ${id}')
}

fn ask(mut s Server, id int, method string, params string) {
	s.handle('{"jsonrpc":"2.0","id":${id},"method":"${method}","params":${params}}')
}

fn doc_params(uri string, rest string) string {
	return '{"textDocument":{"uri":${str_json(uri)}}${rest}}'
}

// same_json is whether two JSON texts are the same values.
fn same_json(a json2.Any, b string) bool {
	return a.json_str() == (json2.decode[json2.Any](b) or { return false }).json_str()
}

const goldens = ['reference', 'no_recycle', 'every_unit', 'interlocking', 'saturated_loop', 'decanter',
	'rankine', 'rankine_if97', 'lkp_gas', 'cpa_decanter', 'mhv2_nrtl', 'psrk_absorber', 'butanol',
	'depropanizer', 'methanol_column', 'two_columns', 'cat1', 'methanol', 'reformer']

// Each golden solved on the worker is the report the command line writes
// for it, every number; and its progress is each pass of each block, in
// order, as its history has them.
fn test_every_golden_solves_as_its_report() {
	mut s, rec := session('SI')
	for k, name in goldens {
		path := os.join_path(sheets, '${name}.toml')
		text := os.read_file(path)!
		uri := opened(mut s, path, text)
		before := written(mut s, rec).len
		ask(mut s, 100 + k, 'reflux/solve', doc_params(uri, ''))
		a := answer_to(mut s, rec, 100 + k)
		res := (a['result'] or { panic('${name}: ${a}') }).as_map()
		l := flowsheet.load_text(text, dir: sheets, makers: all_makers(), db: run_db)!
		sol := l.solve()!
		want := flowsheet.Report{
			...l.report(sol)
			file: path
		}
		assert same_json(res['report']!, want.json()), name
		// The passes heard, block by block, are the history's rows.
		mut rows := map[int][][]f64{}
		mut numbers := map[int]int{}
		for m in written(mut s, rec)[before..] {
			d := decoded(m)
			if (d['method'] or { continue }).str() != 'reflux/progress' {
				continue
			}
			p := d['params']!.as_map()
			assert p['id']!.int() == 100 + k
			if p['kind']!.str() == 'pass' {
				block := p['block']!.int()
				numbers[block]++
				assert p['number']!.int() == numbers[block], name
				tears := p['tears']!.as_array().map(it.f64())
				if tears.len > 0 {
					rows[p['block']!.int()] << tears
				}
			}
		}
		mut kept := [][]f64{}
		for _, r in rows {
			kept << r
		}
		mut history := [][]f64{}
		for h in sol.history {
			history << h.residuals
		}
		assert kept == history, name
	}
}

// A run's tables are in the session's set: the reference flowsheet's
// streams in °C, bar and kmol/h, each the report's number converted.
fn test_tables_are_in_the_sessions_unit_set() {
	mut s, rec := session('engineering')
	path := os.join_path(sheets, 'reference.toml')
	uri := opened(mut s, path, os.read_file(path)!)
	ask(mut s, 1, 'reflux/solve', doc_params(uri, ''))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	report := json2.decode[flowsheet.Report](res['report']!.json_str())!
	tables := res['tables']!.as_array()
	assert tables.map(it.as_map()['name']!.str()) == ['streams', 'component flows', 'mass flows',
		'mole fractions', 'mass fractions', 'vapour', 'vapour mole fractions', 'liquid',
		'liquid mole fractions']
	t := tables[0].as_map()
	cols := t['columns']!.as_array().map(it.as_map())
	assert cols.map(it['unit']!.str())[..4] == ['degC', 'bar', '', 'kmol/h']
	rows := t['rows']!.as_array().map(it.as_map())
	assert rows.map(it['label']!.str()) == report.streams.map(it.name)
	for i, r in rows {
		v := r['values']!.as_array().map(it.f64())
		st := report.streams[i]
		assert math.abs(v[0] - (st.t - 273.15)) <= 1e-12 * st.t
		assert math.abs(v[1] - st.p / 1e5) <= 1e-15 * st.p
		assert v[2] == st.vapour_fraction
		assert math.abs(v[3] - st.molar_flow * 3.6) <= 1e-14 * v[3]
	}
}

// In SI a solve's tables are its report's numbers to the bit: each
// stream's mass flows and fractions, and each phase's share, properties and
// composition, NaN (null) in a stream without that phase.
fn test_a_solves_tables_are_its_reports_numbers() {
	mut s, rec := session('SI')
	path := os.join_path(sheets, 'reference.toml')
	uri := opened(mut s, path, os.read_file(path)!)
	ask(mut s, 1, 'reflux/solve', doc_params(uri, ''))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	report := json2.decode[flowsheet.Report](res['report']!.json_str())!
	mut by := map[string][][]f64{}
	for t in res['tables']!.as_array() {
		m := t.as_map()
		by[m['name']!.str()] = m['rows']!.as_array().map(it.as_map()['values']!.as_array().map(fn (x json2.Any) f64 {
			return if x is json2.Null { math.nan() } else { x.f64() }
		}))
	}
	mut absent := 0
	for i, st in report.streams {
		assert by['mass flows'][i] == st.mass_flows
		assert by['mole fractions'][i] == st.mole_fractions
		assert by['mass fractions'][i] == st.mass_fractions
		for phase in ['vapour', 'liquid'] {
			row := by[phase][i]
			k := st.phases.map(it.phase).index(phase)
			if k < 0 {
				assert row.all(math.is_nan(it)), '${st.name} has no ${phase}'
				assert by['${phase} mole fractions'][i].all(math.is_nan(it))
				absent++
				continue
			}
			q := st.phases[k]
			assert row[..4] == [q.fraction, q.h, q.s, q.v]
			assert by['${phase} mole fractions'][i] == q.mole_fractions
			if mu := q.viscosity {
				assert row[4] == mu
			} else {
				assert math.is_nan(row[4])
			}
		}
	}
	// The reference flowsheet has one-phase streams: the NaNs were reached.
	assert absent > 0
	// Its CSV is the command's: the parity test holds it byte for byte.
	assert res['csv']!.str().starts_with('stream,')
}

// A solve that fails answers its failure: the report, with its passes, no
// tables, and no CSV, as the command writes none.
fn test_a_failed_solve_has_no_tables_and_no_csv() {
	mut s, rec := session('SI')
	path := os.join_path(sheets, 'reference.toml')
	text := os.read_file(path)!.replace('method = "wegstein"', 'method = "direct"\nmax_iterations = 3')
	uri := opened(mut s, path, text)
	ask(mut s, 1, 'reflux/solve', doc_params(uri, ''))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	report := json2.decode[flowsheet.Report](res['report']!.json_str())!
	assert report.status == 'failed' && report.blocks[0].residuals.len == 3
	assert res['tables']!.as_array().len == 0
	assert res['csv']! is json2.Null
}

// A set of one's own: the streams in R, psia and SI's mol/s, each the
// report's number converted.
fn test_tables_are_in_a_set_of_ones_own() {
	mut s, rec := session_in('{"name":"Plant","temperature":"R","pressure":"psia"}')
	path := os.join_path(sheets, 'reference.toml')
	uri := opened(mut s, path, os.read_file(path)!)
	ask(mut s, 1, 'reflux/solve', doc_params(uri, ''))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	report := json2.decode[flowsheet.Report](res['report']!.json_str())!
	t := res['tables']!.as_array()[0].as_map()
	cols := t['columns']!.as_array().map(it.as_map())
	assert cols.map(it['unit']!.str())[..4] == ['R', 'psia', '', 'mol/s']
	for i, r in t['rows']!.as_array().map(it.as_map()) {
		v := r['values']!.as_array().map(it.f64())
		st := report.streams[i]
		assert math.abs(v[0] - st.t * 1.8) <= 1e-15 * v[0]
		assert math.abs(v[1] - st.p / 6894.757293168361) <= 1e-14 * v[1]
		assert v[3] == st.molar_flow
	}
}

// A study cancelled mid-run answers RequestCancelled with its report so
// far, solving no point after the cancel but the one it was on; a run
// queued behind it is never begun.
fn test_a_cancelled_run_says_so_with_what_it_did() {
	mut s, rec := session('SI')
	path := os.join_path(sheets, 'reference.toml')
	text := os.read_file(path)!.replace('format = 1', 'format = 3') +
		'\n[study.s]\nvary = [{ key = "unit.cooler.outlet_T", from = "230 K", to = "210 K", points = 400 }]\nreport = { gas = "gas.F" }\n'
	uri := opened(mut s, path, text)
	ask(mut s, 1, 'reflux/study', doc_params(uri, ''))
	ask(mut s, 2, 'reflux/solve', doc_params(uri, ''))
	// Wait for two points, then cancel both.
	deadline := time.now().add(120 * time.second)
	for time.now() < deadline {
		if written(mut s, rec).filter(it.contains('"kind":"point"')).len >= 2 {
			break
		}
		time.sleep(5 * time.millisecond)
	}
	s.handle('{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":1}}')
	s.handle('{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":2}}')
	at := written(mut s, rec).filter(it.contains('"kind":"point"')).len
	a := answer_to(mut s, rec, 1)
	// Each point heard counts one more done, of the study's 400.
	for k, m in written(mut s, rec).filter(it.contains('"kind":"point"')) {
		q := decoded(m)['params']!.as_map()
		assert q['done']!.int() == k + 1 && q['total']!.int() == 400
	}
	e := a['error']!.as_map()
	assert e['code']!.int() == request_cancelled
	assert e['message']!.str().starts_with('cancelled, '), e.str()
	points := e['data']!.as_map()['report']!.as_map()['points']!.as_array()
	assert points.len == 400
	solved := points.filter(it.as_map()['status']!.str() != 'failed').len
	// what it heard by the cancel, and at most the point it was on
	assert solved >= 2 && solved <= at + 1, '${solved} ${at}'
	assert points.filter(it.as_map()['error']!.str() == 'cancelled').len == 400 - solved
	// What it did, as the command's CSV would have it: a header and a row a point.
	csv := e['data']!.as_map()['csv']!.str()
	assert csv.trim_right('\n').split('\n').len == 401
	b := answer_to(mut s, rec, 2)
	assert b['error']!.as_map()['message']!.str() == 'cancelled before it began'
	// A cancel for a request that's answered, or never asked, is ignored.
	n := written(mut s, rec).len
	s.handle('{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":1}}')
	s.handle('{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":"x"}}')
	assert written(mut s, rec).len == n
}

// A run that can't begin is refused at once, saying why.
fn test_a_run_that_cannot_begin_is_refused() {
	mut s, rec := session('SI')
	path := os.join_path(sheets, 'reference.toml')
	good := os.read_file(path)!
	bad := opened(mut s, os.join_path(sheets, 'typo.toml'), good.replace('type = "heater"',
		'type = "heatr"'))
	uri := opened(mut s, path, good)
	cases := {
		'reflux/solve':    [doc_params(bad, ''), "doesn't load: line 26: "]
		'reflux/study':    [doc_params(uri, ''), 'the file has no study']
		'reflux/optimize': [doc_params(uri, ',"name":"x"'), 'name: the file has no optimisation x']
		'reflux/water':    ['{"a":"T=450degC","b":"P=40bar"}', "they're reflux serve's"]
		'reflux/fit':      [doc_params('file:///nowhere.toml', ''), 'is not open']
	}
	for k, method in cases.keys() {
		c := cases[method]!
		ask(mut s, 10 + k, method, c[0])
		e := answer_to(mut s, rec, 10 + k)['error']!.as_map()
		assert e['message']!.str().contains(c[1]), '${method}: ${e}'
	}
	ask(mut s, 30, 'reflux/solve', doc_params(uri, ',"workers":0'))
	assert answer_to(mut s, rec, 30)['error']!.as_map()['code']!.int() == invalid_params
	// Loaded once and changed so it doesn't: refused, not the last that did.
	ask(mut s, 31, 'reflux/solve', doc_params(uri, ''))
	assert 'result' in answer_to(mut s, rec, 31)
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(uri)},"version":2},"contentChanges":[{"text":${str_json(good.replace('type = "heater"', 'type = "heatr"'))}}]}}')
	ask(mut s, 32, 'reflux/solve', doc_params(uri, ''))
	e := answer_to(mut s, rec, 32)['error']!.as_map()
	assert e['message']!.str().contains("doesn't load: line 26: "), e.str()
}

// Shutdown answers every run asked before it first.
fn test_shutdown_answers_the_runs_first() {
	mut s, rec := session('SI')
	path := os.join_path(sheets, 'reference.toml')
	uri := opened(mut s, path, os.read_file(path)!)
	ask(mut s, 1, 'reflux/solve', doc_params(uri, ''))
	ask(mut s, 2, 'shutdown', 'null')
	ids := written(mut s, rec).map(decoded(it)).filter('id' in it).map(it['id']!.int())
	assert ids == [0, 1, 2], ids.str()
}

// A report's unit converts only where it's the SI unit of a dimension a
// set shows: a scaled unit, or one of another dimension, stays.
fn test_a_column_converts_by_its_si_unit_alone() {
	assert unit_dimension('K')? == .temperature
	assert unit_dimension('J/mol')? == .molar_enthalpy
	for si in ['kJ/mol', 'bar', 'kmol/h', 'J/(mol K)', '', 'x'] {
		assert unit_dimension(si) == none, si
	}
}

// Echo is tools that answer with what they were given.
struct Echo {}

fn (t Echo) envelope(_ flowsheet.Loaded, file string, stream string, _ envelope.Stops) !string {
	return '{"file":${str_json(file)},"stream":${str_json(stream)}}'
}

fn (t Echo) binary(_ flowsheet.Loaded, _ string, a string, b string, at string, _ envelope.Stops) !string {
	return '{"a":${str_json(a)},"b":${str_json(b)},"at":${str_json(at)}}'
}

fn (t Echo) water(a string, b string, if97 bool) !string {
	return '{"a":${str_json(a)},"b":${str_json(b)},"if97":${if97}}'
}

fn (t Echo) kinetics(_ string, _ string, state []string) !string {
	return '{"state":[${state.map(str_json(it)).join(',')}]}'
}

fn (t Echo) rates(text string, _ string, state []string) !string {
	return '{"rates":[${state.map(str_json(it)).join(',')}],"text":${text.len > 0}}'
}

// What a run asks of main's tools is what the request gave.
fn test_the_tools_are_given_the_requests_values() {
	mut rec := &Recorder{}
	mut s := new_server(mut rec, makers: all_makers(), db: run_db, tools: Echo{})
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{}}')
	path := os.join_path(@VMODROOT, 'testdata', 'kinetics', 'xu_froment.toml')
	kin := opened(mut s, path, os.read_file(path)!)
	ask(mut s, 1, 'reflux/kinetics', doc_params(kin, ',"state":["T=900 K","P=10 bar"]'))
	assert answer_to(mut s, rec, 1)['result']!.as_map()['report']!.json_str() == '{"state":["T=900 K","P=10 bar"]}'
	ask(mut s, 30, 'reflux/rates', doc_params(kin, ',"state":["900 K","15 bar","CH4=1"]'))
	assert answer_to(mut s, rec, 30)['result']!.as_map()['report']!.json_str() == '{"rates":["900 K","15 bar","CH4=1"],"text":true}'
	ask(mut s, 31, 'reflux/rates', doc_params(kin, ''))
	assert answer_to(mut s, rec, 31)['result']!.as_map()['report']!.json_str() == '{"rates":[],"text":true}'
	ask(mut s, 2, 'reflux/water', '{"a":"T=450degC","b":"P=40bar","if97":true}')
	assert answer_to(mut s, rec, 2)['result']!.as_map()['report']!.json_str() == '{"a":"T=450degC","b":"P=40bar","if97":true}'
	sheet := os.join_path(sheets, 'lkp_gas.toml')
	uri := opened(mut s, sheet, os.read_file(sheet)!)
	ask(mut s, 3, 'reflux/envelope', doc_params(uri, ',"stream":"gas"'))
	assert answer_to(mut s, rec, 3)['result']!.as_map()['report']!.as_map()['stream']!.str() == 'gas'
}

// A fit on the worker is the command line's report of it.
fn test_a_fit_is_its_report() {
	mut s, rec := session('SI')
	path := os.join_path(@VMODROOT, 'testdata', 'm8_fit', 'ethylene.toml')
	text := os.read_file(path)!
	uri := opened(mut s, path, text)
	ask(mut s, 1, 'reflux/fit', doc_params(uri, ''))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	fits := flowsheet.load_fits_text(text, db: run_db, dir: os.dir(path))!
	want := fit.run(fits, fits.fits[0]).report(path, fits)
	assert same_json(res['report']!, want.json())
	// Its tables, in SI, are the report's numbers: each parameter a column.
	ps := want.parameters
	assert table_rows(res, 'parameters') == [ps.map(it.start), ps.map(it.value or { math.nan() }),
		ps.map(it.standard_error or { math.nan() }), ps.map(it.lower or { math.nan() }),
		ps.map(it.upper or { math.nan() })]
	assert table_rows(res, 'residuals') == want.residuals.map([it.measured, it.model, it.weighted])
	assert want.residuals.len > 0
	// A name the file hasn't is refused with the ones it has (step 6).
	ask(mut s, 2, 'reflux/fit', doc_params(uri, ',"name":"kij"'))
	e := answer_to(mut s, rec, 2)['error']!.as_map()
	assert e['code']!.int() == invalid_params
	assert e['message']!.str() == 'name: the file has no fit kij: it has rates', e['message']!.str()
}

// An optimisation's tables, in SI, are its report's numbers: each input's
// bounds, start and optimum, the objective there, and each iterate.
fn test_an_optimisations_tables_are_its_reports_numbers() {
	mut s, rec := session('SI')
	path := os.join_path(sheets, 'series.toml')
	uri := opened(mut s, path, os.read_file(path)!)
	ask(mut s, 1, 'reflux/optimize', doc_params(uri, ',"name":"best"'))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	r := res['report']!.as_map()
	inputs := r['inputs']!.as_array().map(it.as_map())
	num := fn (m map[string]json2.Any, k string) f64 {
		return m[k] or { json2.Any(json2.null) }.f64()
	}
	assert table_rows(res, 'inputs') == ['lower', 'upper', 'start', 'value'].map(fn [inputs, num] (k string) []f64 {
		return inputs.map(num(it, k))
	})
	assert table_rows(res, 'objective') == [[num(r['objective']!.as_map(), 'value')]]
	cs := r['constraints']!.as_array().map(it.as_map())
	assert cs.len == 1
	assert table_rows(res, 'constraints') == [cs.map(num(it, 'lhs')), cs.map(num(it, 'rhs'))]
	its := r['iterations']!.as_array().map(it.as_map())
	assert its.len > 1
	got := table_rows(res, 'iterations')
	assert got.len == its.len
	for i, it in its {
		mut want := it['inputs']!.as_array().map(it.f64())
		want << [num(it, 'objective'), num(it, 'violation'), num(it, 'stationarity'), num(it, 'step')]
		assert got[i] == want
	}
	// Its CSV is the command's: the parity test holds it byte for byte.
	assert res['csv']!.str() != ''
}

// table_rows is a run's table's values by row, a null as NaN.
fn table_rows(res map[string]json2.Any, name string) [][]f64 {
	for t in res['tables']!.as_array() {
		m := t.as_map()
		if m['name']!.str() == name {
			return m['rows']!.as_array().map(it.as_map()['values']!.as_array().map(fn (x json2.Any) f64 {
				return if x is json2.Null { math.nan() } else { x.f64() }
			}))
		}
	}
	panic('no table ${name}')
}

// A report goes out as one line, for the lines framing: whitespace outside
// strings dropped, a string's own kept, escapes and all, numbers as written.
fn test_a_report_goes_out_as_one_line() {
	text := '{\n  "a": "x y\\" \\\\ z",\n\t"b": [1.50, -2e-7 ],\r\n "c": " "\n}\n'
	assert compact(text) == '{"a":"x y\\" \\\\ z","b":[1.50,-2e-7],"c":" "}'
	assert json2.decode[json2.Any](compact(text))!.json_str() == json2.decode[json2.Any](text)!.json_str()
	mut s, rec := session('SI')
	path := os.join_path(sheets, 'reference.toml')
	uri := opened(mut s, path, os.read_file(path)!)
	ask(mut s, 1, 'reflux/solve', doc_params(uri, ''))
	s.drain()
	for m in written(mut s, rec) {
		assert !m.trim_right('\n').contains('\n')
	}
}

// The heap stays flat over 4,000 runs on the worker, after 1,000 to warm
// it, as over the reader's requests (fuzz_test.v): each run's job, progress
// and answer collected. Measured: 0.1 MB after 8,000 runs from 300, growing
// a few bytes a run, the collector's noise; 0.6 MB from 200 to 2,200.
fn test_the_heap_is_flat_over_4000_runs() {
	mut s, _ := session('SI')
	text := 'format = 1

[components]
names = ["methane", "propane"]

[model]
equation = "PR"

[feed.f]
T = "300 K"
P = "10 bar"
flow = "10 mol/s"
mole_fractions = { methane = 0.6, propane = 0.4 }

[unit.warm]
type = "heater"
in = "f"
out = "out"
outlet_T = "350 K"
'
	uri := opened(mut s, os.join_path(sheets, 'small.toml'), text)
	round := fn [mut s, uri] (k int) {
		ask(mut s, k, 'reflux/solve', doc_params(uri, ''))
		if k % 50 == 0 {
			s.drain()
		}
	}
	for k in 0 .. 1000 {
		round(k)
	}
	s.drain()
	s.out.mu.lock()
	s.out.w = Counter{}
	s.out.mu.unlock()
	gc_collect()
	before := i64(gc_memory_use())
	for k in 0 .. 4000 {
		round(10000 + k)
	}
	s.drain()
	gc_collect()
	after := i64(gc_memory_use())
	assert after - before < 256 * 1024, 'the live heap grew ${after - before} bytes'
}

@[heap]
struct Counter {
mut:
	n int
}

fn (mut c Counter) write(_ string) {
	c.n++
}
