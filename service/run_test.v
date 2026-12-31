// Runs (M14 step 5, D14, criterion 1): each golden flowsheet solved on
// the worker is its command line's report; progress is every pass as it's
// made; a run cancelled says so with what it had done, a queued one is
// never begun; a run that can't begin is refused at once; and its tables
// are in the session's unit set (D12).
module service

import columns
import envelope
import components
import dynamics
import fit
import flowsheet
import json2
import math
import os
import reactors
import study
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
	'depropanizer', 'methanol_column', 'two_columns', 'cat1', 'methanol', 'reformer', 'fridge',
	'chiller', 'cascade', 'steam_cycle', 'oil_absorber', 'naphtha_stabiliser', 'cracker', 'real_trays']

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
		'liquid mole fractions', 'energy']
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

// What a run refuses is said in the session's units beside its report, which has it in
// SI as the command does (M16's D16); in SI there's nothing more to say.
fn test_a_refusal_is_in_the_sessions_units() {
	path := os.join_path(sheets, 'reference.toml')
	text := os.read_file(path)!.replace('outlet_P = "5 bar"', 'outlet_P = "110 bar"')
	mut messages := []string{}
	for units, want in {
		'SI':          ''
		'engineering': "can't raise 30 bar to 110 bar"
		'field':       "can't raise 435.11 psi to 1595.4 psi"
	} {
		mut s, rec := session(units)
		uri := opened(mut s, path, text)
		ask(mut s, 1, 'reflux/solve', doc_params(uri, ''))
		res := answer_to(mut s, rec, 1)['result']!.as_map()
		report := json2.decode[flowsheet.Report](res['report']!.json_str())!
		e := report.error or { panic(units) }
		assert e.message.contains("can't raise 3000000 Pa to 11000000 Pa"), e.message
		messages << e.message
		said := res['said'] or {
			assert want == '', units
			continue
		}
		for of in [e.message, e.reason] {
			got := (said.as_map()[of] or { panic('${units}: ${of}') }).str()
			assert got.contains(want) && want != '', got
		}
	}
	assert messages.len == 3 && messages.all(it == messages[0])
}

// A shortcut design's stages in a column: with a partial condenser, itself an
// equilibrium stage, there are as many as the design has.
fn test_a_partial_condenser_is_an_equilibrium_stage() {
	mut s, rec := session('SI')
	path := os.join_path(sheets, 'depropanizer.toml')
	was := os.read_file(path)!
	head, tail := was.all_before('[unit.shortcut]'), was.all_after('[unit.shortcut]')
	uri := opened(mut s, path, head + '[unit.shortcut]' + tail.replace('condenser = "total"',
		'condenser = "partial"'))
	ask(mut s, 1, 'reflux/solve', doc_params(uri, ''))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	_, equilibrium := table_column(res, 'design shortcut', 'equilibrium stages')
	_, column := table_column(res, 'design shortcut', 'stages in a column')
	assert equilibrium[0] > 2.0 && column == [math.round(equilibrium[0])]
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
		'reflux/solve':     [doc_params(bad, ''), "doesn't load: line 26: "]
		'reflux/study':     [doc_params(uri, ''), 'the file has no study']
		'reflux/optimize':  [doc_params(uri, ',"name":"x"'), 'name: the file has no optimisation x']
		'reflux/water':     ['{"a":"T=450degC","b":"P=40bar"}', "they're reflux serve's"]
		'reflux/fit':       [doc_params('file:///nowhere.toml', ''), 'is not open']
		'reflux/reconcile': [doc_params(uri, ''), 'the file has no reconciliation']
		'reflux/dynamic':   [doc_params(uri, ',"name":"x"'), 'name: the file has no run through time x']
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
// and answer collected. A reading can be high by what the collector hasn't let
// go of yet, 0.2 MB just after the warm-up and gone 400 runs later (a single
// one at each end failed once in CI, by 0.3 MB), so each end is the least of
// sixteen, 25 runs apart: a leak raises them all. Measured: 20 kB either way.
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
	least := fn [mut s, round] (from int) i64 {
		mut low := max_i64
		for k in 0 .. 400 {
			round(from + k)
			if k % 25 == 24 {
				s.drain()
				gc_collect()
				low = math.min(low, i64(gc_memory_use()))
			}
		}
		return low
	}
	before := least(10_000)
	for k in 0 .. 3200 {
		round(20_000 + k)
	}
	after := least(30_000)
	assert after - before < 128 * 1024, 'the live heap grew ${after - before} bytes'
}

@[heap]
struct Counter {
mut:
	n int
}

fn (mut c Counter) write(_ string) {
	c.n++
}

// A table's row labels and numbers, a null as NaN.
struct Shown {
	name   string
	heads  []string // each column's name and unit, `T [K]`
	labels []string
	rows   [][]f64
}

fn table_of(text string) Shown {
	m := json2.decode[json2.Any](text) or { panic(err) }.as_map()
	rows := m['rows']!.as_array().map(it.as_map())
	return Shown{
		name:   m['name']!.str()
		heads:  m['columns']!.as_array().map(fn (c json2.Any) string {
			h := c.as_map()
			return '${h['name']!.str()} [${h['unit']!.str()}]'
		})
		labels: rows.map(it['label']!.str())
		rows:   rows.map(it['values']!.as_array().map(fn (x json2.Any) f64 {
			return if x is json2.Null { math.nan() } else { x.f64() }
		}))
	}
}

// Rows the same to the bit, a NaN equal to a NaN (a gap in a line).
fn same_rows(a [][]f64, b [][]f64) bool {
	if a.len != b.len {
		return false
	}
	for i, r in a {
		if r.len != b[i].len {
			return false
		}
		for k, x in r {
			if !(x == b[i][k] || (math.is_nan(x) && math.is_nan(b[i][k]))) {
				return false
			}
		}
	}
	return true
}

// A solve's units along their length, for the plots: a PFR's profile, a
// column's stages and their fractions, an exchanger's curves, a pipe's profile and a
// yield reactor's products and elements, each the report's numbers to the bit in SI,
// each column named with its unit, each row a point from 0 or a stage from 1. The
// reformer made 2 m long, so its
// length isn't its volume's number.
fn test_a_solves_unit_tables_are_its_reports_numbers() {
	exchanger := os.read_file(os.join_path(@VMODROOT, 'flowsheet', 'exchanger_test.v'))!.all_after("const exchanger_file = '").all_before("'\n")
	reformer := os.read_file(os.join_path(sheets, 'reformer.toml'))!
	longer := reformer.replace('length = "1 m"', 'length = "2 m"')
	assert longer != reformer
	mut seen := map[string]int{}
	for k, name in ['reformer', 'depropanizer', 'exchanger', 'cracker', 'real_trays', 'extraction'] {
		mut s, rec := session('SI')
		path := os.join_path(sheets, '${name}.toml')
		text := match name {
			'exchanger' { exchanger }
			'reformer' { longer }
			else { os.read_file(path)! }
		}
		uri := opened(mut s, path, text)
		ask(mut s, k + 1, 'reflux/solve', doc_params(uri, ''))
		answer := answer_to(mut s, rec, k + 1)
		res := (answer['result'] or { panic('${name}: ${answer}') }).as_map()
		report := json2.decode[flowsheet.Report](res['report']!.json_str())!
		compounds := report.components.map(it.name)
		shown := res['tables']!.as_array().map(table_of(it.json_str()))
		table := fn [shown] (name string) Shown {
			for t in shown {
				if t.name == name {
					return t
				}
			}
			panic('no table ${name}')
		}
		// Each unit's heat and work under its own name, an exchanger's duty
		// as what it exchanged, and nothing where a unit has none.
		energy := table('energy')
		assert energy.labels == report.units.filter(it.energy.len > 0 || it.exchanger != none).map(it.name)
		for i, unit in energy.labels {
			u := report.units[report.units.map(it.name).index(unit)]
			mut want := map[string]f64{}
			for e in u.energy {
				want['${e.name} [W]'] = e.rate
			}
			if x := u.exchanger {
				want['exchanged [W]'] = x.duty
			}
			mut got := map[string]f64{}
			for j, head in energy.heads {
				if !math.is_nan(energy.rows[i][j]) {
					got[head] = energy.rows[i][j]
				}
			}
			assert got == want
			seen['energy'] += want.len
		}
		for u in report.units {
			if c := u.shortcut {
				t := table('design ${u.name}')
				mut heads := ['equilibrium stages []', 'least stages []', 'stages in a column []',
					'feed stage []', 'reflux ratio []', 'least reflux ratio []', 'top temperature [K]',
					'bottom temperature [K]']
				heads << compounds.map('relative volatility of ${it} []')
				assert t.heads == heads
				// The golden's condenser is total, so a column has one stage more.
				mut want := [c.n, c.n_min, math.round(c.n) + 1.0, f64(c.feed_stage), c.r, c.r_min,
					c.t_top, c.t_bottom]
				want << c.alpha
				assert t.rows == [want]
				seen['shortcut']++
			}
			if x := u.exchanger {
				t := table('design ${u.name}')
				assert t.heads == ['UA [W/K]', 'least approach [K]']
				assert t.rows == [[x.ua, x.min_approach]]
			}
			if profile := u.profile {
				t := table('profile ${u.name}')
				assert t.rows.len == profile.len && t.rows.len > 1
				mut heads := ['volume [m3]', 'length [m]', 'T [K]', 'P [Pa]']
				heads << compounds.map('${it} [mol/s]')
				assert t.heads == heads
				assert t.labels == []string{len: profile.len, init: index.str()}
				for i, q in profile {
					mut want := [q.volume, q.length, q.t, q.p]
					want << q.molar_flows
					assert t.rows[i] == want
				}
				assert profile.any(it.length != it.volume)
				seen['profile']++
			}
			if c := u.column {
				stages := []string{len: c.stages.len, init: (index + 1).str()}
				t := table('column ${u.name}')
				mut heads := ['T [K]', 'P [Pa]', 'V [mol/s]', 'L [mol/s]', 'H liquid [J/mol]',
					'H vapour [J/mol]']
				real := c.stages.any(it.efficiency != none)
				if real {
					heads << 'efficiency []'
					seen['efficiency']++
				}
				assert t.heads == heads
				assert t.labels == stages
				assert t.rows.map(it[..6]) == c.stages.map([it.t, it.p, it.v, it.l, it.h_liquid,
					it.h_vapour])
				for i, s in c.stages {
					if eta := s.efficiency {
						assert t.rows[i][6] == eta
					} else if real {
						assert math.is_nan(t.rows[i][6])
					}
				}
				for side in ['x', 'y'] {
					f := table('column ${u.name} ${side}')
					assert f.heads == compounds.map('${it} []')
					assert f.labels == stages
					assert f.rows == if side == 'x' {
						c.stages.map(it.x)
					} else {
						c.stages.map(it.y)
					}
				}
				seen['column']++
			}
			if x := u.extractor {
				t := table('extractor ${u.name}')
				held := u.energy.len > 0
				mut heads := ['T [K]', 'P [Pa]', 'raffinate [mol/s]', 'extract [mol/s]']
				if held {
					heads << 'duty [W]'
				}
				assert t.heads == heads
				assert t.labels == []string{len: x.stages.len, init: (index + 1).str()}
				for i, s in x.stages {
					assert t.rows[i][..4] == [s.t, s.p, s.raffinate, s.extract]
					assert !held || t.rows[i][4] == s.duty
				}
				for side in ['raffinate', 'extract'] {
					f := table('extractor ${u.name} ${side}')
					assert f.heads == compounds.map('${it} []')
					assert f.labels == t.labels
					assert f.rows == if side == 'raffinate' {
						x.stages.map(it.x)
					} else {
						x.stages.map(it.y)
					}
				}
				taken, lost := table('taken ${u.name}'), table('lost ${u.name}')
				assert taken.heads == ['in the extract []'] && lost.heads == [
					'in the raffinate []',
				]
				assert taken.labels == x.taken.map(it.component)
				assert taken.rows == x.taken.map([it.fraction])
				assert lost.labels == x.lost.map(it.component)
				assert lost.rows == x.lost.map([it.fraction])
				seen['extractor']++
			}
			if x := u.pipe {
				t := table('profile ${u.name}')
				assert t.heads == ['length [m]', 'T [K]', 'P [Pa]', 'vapour fraction []', 'speed [m/s]',
					'liquid holdup []', 'Reynolds number []', 'friction factor []']
				assert t.labels == []string{len: x.points.len, init: index.str()}
				assert t.rows == x.points.map([it.length, it.t, it.p, it.vapour_fraction, it.speed,
					it.liquid_holdup, it.reynolds, it.friction_factor])
				d := table('design ${u.name}')
				assert d.heads == ['lost to friction [Pa]', 'lost to rise [Pa]',
					'lost to acceleration [Pa]']
				assert d.rows == [[x.friction, x.rise, x.acceleration]]
				seen['pipe']++
			}
			if y := u.yields {
				t := table('yields ${u.name}')
				assert t.heads == ['made [kg/s]'] && t.labels == y.made.map(it.component)
				assert t.rows == y.made.map([it.rate])
				e := table('elements ${u.name}')
				assert e.heads == ['in [mol/s]', 'out [mol/s]'] && e.labels == y.elements.map(it.element)
				assert e.rows == y.elements.map([it.into, it.out])
				seen['yields']++
			}
			if e := u.exchanger {
				t := table('exchanger ${u.name}')
				assert t.heads == ['duty [W]', 'T hot [K]', 'T cold [K]']
				assert t.labels == []string{len: e.curves.len, init: index.str()}
				assert t.rows == e.curves.map([it.duty, it.t_hot, it.t_cold])
				assert e.curves.len > 1
				seen['exchanger']++
			}
		}
	}
	assert seen == {
		// The reformer's duty, three columns' condensers and reboilers, what the exchanger
		// exchanged, the cracker's four duties and its wet line's lift, and what holds the
		// washer's T.
		'energy':     14
		'profile':    1
		'column':     2
		'efficiency': 1
		'shortcut':   1
		'exchanger':  1
		'pipe':       2
		'yields':     1
		'extractor':  2
	}
}

// Units of every kind of heat and work together: a column for each name they
// give, in the order they come, null where a unit has none by it, and no row
// for a unit with none at all.
fn test_an_energy_table_has_a_row_for_each_unit_with_any() {
	report := flowsheet.Report{
		units: [
			flowsheet.UnitReport{
				name:   'heater'
				energy: [flowsheet.EnergyStream{'duty', 5.0}]
			},
			flowsheet.UnitReport{
				name: 'valve'
			},
			flowsheet.UnitReport{
				name:      'exchanger'
				exchanger: flowsheet.ExchangerReport{
					duty: 7.0
				}
			},
			flowsheet.UnitReport{
				name:   'pump'
				energy: [flowsheet.EnergyStream{'work', 3.0}]
			},
		]
	}
	t := energy_tables(report, si_set).map(table_of(it))
	nan := math.nan()
	assert t.len == 1
	assert t[0].heads == ['duty [W]', 'exchanged [W]', 'work [W]']
	assert t[0].labels == ['heater', 'exchanger', 'pump']
	assert same_rows(t[0].rows, [[5.0, nan, nan], [nan, 7.0, nan], [nan, nan, 3.0]])
	assert energy_tables(flowsheet.Report{ units: report.units[1..2] }, si_set) == []
}

// An envelope's line in two sides, each crossing (a critical point) ending
// one side's run and beginning the other's, a side's runs apart by a null;
// its marks; its metastable points. A line through two critical points:
// p0 p1 dew, c1, p2 p3 bubble, c2, p4 dew again.
fn test_an_envelopes_sides_split_at_its_critical_points() {
	report := '{"points":[{"t":200,"p":1e6},{"t":220,"p":2e6},{"t":240,"p":3e6},{"t":250,"p":3.2e6,"metastable":true},{"t":260,"p":3e6}],
		"criticals":[{"t":230,"p":2.5e6},{"t":255,"p":3.1e6}],"cricondenbar":{"t":250,"p":3.2e6},"cricondentherm":null,
		"critical_points":[{"t":230,"p":2.5e6,"stable":true},{"t":256,"p":3.05e6,"stable":false}]}'
	tables := envelope_tables(report, si_set).map(table_of(it))
	assert tables.map(it.name) == ['points', 'dew points', 'bubble points', 'marks', 'metastable points']
	nan := math.nan()
	assert tables[0].rows == [[200.0, 1e6], [220.0, 2e6], [240.0, 3e6], [250.0, 3.2e6], [260.0,
		3e6]]
	assert same_rows(tables[1].rows, [[200.0, 1e6], [220.0, 2e6], [230.0, 2.5e6], [nan, nan],
		[255.0, 3.1e6], [260.0, 3e6]])
	assert tables[2].rows == [[230.0, 2.5e6], [240.0, 3e6], [250.0, 3.2e6], [255.0, 3.1e6]]
	assert tables[3].labels == ['critical point', 'critical point', 'cricondenbar',
		'critical point, unstable']
	assert tables[3].rows == [[230.0, 2.5e6], [255.0, 3.1e6], [250.0, 3.2e6], [256.0, 3.05e6]]
	assert tables[4].rows == [[250.0, 3.2e6]]
	// In bar and °C, as any table.
	set := unit_set_of('engineering') or { panic('no set') }
	assert envelope_tables(report, set).map(table_of(it))[2].rows[0] == [
		230.0 - 273.15,
		25.0,
	]
	// A crossing between the line's first two points; a cricondentherm.
	// A point that isn't metastable, a critical point that doesn't say it's
	// unstable: neither marked.
	early := '{"points":[{"t":200,"p":1e6,"metastable":false},{"t":220,"p":2e6},{"t":240,"p":3e6}],"criticals":[{"t":210,"p":1.5e6}],
		"cricondentherm":{"t":240,"p":3e6},"critical_points":[{"t":210,"p":1.5e6}]}'
	sides := envelope_tables(early, si_set).map(table_of(it))
	assert sides[1].rows == [[200.0, 1e6], [210.0, 1.5e6]]
	assert sides[2].rows == [[210.0, 1.5e6], [220.0, 2e6], [240.0, 3e6]]
	assert sides[3].labels == ['critical point', 'cricondentherm']
	assert sides[3].rows == [[210.0, 1.5e6], [240.0, 3e6]]
	assert sides[4].rows == [][]f64{}
	// A crossing at a point's own T: between it and the point before.
	at_t := '{"points":[{"t":200,"p":1e6},{"t":220,"p":2e6},{"t":240,"p":3e6}],"criticals":[{"t":220,"p":1.5e6}]}'
	assert envelope_tables(at_t, si_set).map(table_of(it))[1].rows == [[200.0, 1e6], [220.0, 1.5e6]]
	// The line turning back in T: a critical point between two points in T
	// alone isn't between them; it's where it lies between two in both.
	back := '{"points":[{"t":200,"p":1e6},{"t":240,"p":2e6},{"t":230,"p":3e6},{"t":220,"p":2.5e6}],
		"criticals":[{"t":225,"p":2.8e6}]}'
	turned := envelope_tables(back, si_set).map(table_of(it))
	assert turned[1].rows == [[200.0, 1e6], [240.0, 2e6], [230.0, 3e6], [225.0, 2.8e6]]
	assert turned[2].rows == [[225.0, 2.8e6], [220.0, 2.5e6]]
}

// A binary diagram's branches, each a table, and its azeotropes.
fn test_a_binary_diagrams_tables_are_its_branches_and_azeotropes() {
	report := '{"kind":"txy","branches":[{"from":"water","points":[{"x":0,"y":0,"t":373.1,"p":101325},{"x":0.1,"y":0.4,"t":360,"p":101325}]}],
		"azeotropes":[{"x":0.89,"t":351.3,"p":101325,"minimum_boiling":true},{"x":0.3,"t":380,"p":101325,"minimum_boiling":false}]}'
	tables := binary_tables(report, si_set).map(table_of(it))
	assert tables.map(it.name) == ['from water', 'azeotropes']
	assert tables[0].rows == [[0.0, 0, 373.1, 101325], [0.1, 0.4, 360, 101325]]
	assert tables[1].labels == ['minimum-boiling azeotrope', 'maximum-boiling azeotrope']
	assert tables[1].rows == [[0.89, 351.3, 101325], [0.3, 380, 101325]]
}

// table_column is a table's column by its name: its unit and its values.
fn table_column(res map[string]json2.Any, table string, name string) (string, []f64) {
	for t in res['tables'] or { panic('no tables') }.as_array() {
		m := t.as_map()
		if m['name'] or { json2.Any('') }.str() != table {
			continue
		}
		heads := m['columns'] or { panic('no columns') }.as_array().map(it.as_map())
		k := heads.map(it['name'] or { json2.Any('') }.str()).index(name)
		assert k >= 0, '${table} has no ${name}'
		rows := m['rows'] or { panic('no rows') }.as_array().map(it.as_map()['values'] or { panic('no values') }.as_array())
		return heads[k]['unit'] or { json2.Any('') }.str(), rows.map(if it[k] is json2.Null {
			math.nan()
		} else {
			it[k].f64()
		})
	}
	panic('no table ${table}')
}

const time_file = os.join_path(@VMODROOT, 'testdata', 'm13_dynamic', 'separator.toml')

// A run through time is its report, told as it goes, and its table is its CSV's
// columns in the session's units: a temperature on its scale, a difference of two not.
fn test_a_run_through_time_is_its_report() {
	mut s, rec := session('engineering')
	text := os.read_file(time_file)!.replace('record = { gas = "gas.F",', 'record = { warmer = "gas.T - feed.T", hot = "gas.T", more = "gas.P - fuel.P", gas = "gas.F",').replace('(fuel.F + product.F)" }', '(fuel.F + product.F)", last = "oil.T - feed.T" }')
	uri := opened(mut s, time_file, text)
	ask(mut s, 1, 'reflux/dynamic', doc_params(uri, ',"name":"step"'))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	l := flowsheet.load_text(text, makers: all_makers(), dir: os.dir(time_file))!
	plan := l.dynamics.filter(it.name == 'step')[0]
	want := dynamics.run(l, plan)!.report(l, uri_path(uri)?)
	assert same_json(res['report']!, want.json())
	assert res['csv']!.str() == want.csv()
	assert res['tables']!.as_array().len == 1
	_, secs := table_column(res, 'run', 'time')
	assert secs == want.times
	t_unit, t := table_column(res, 'run', 'gas.T')
	assert t_unit == 'degC'
	hot_unit, hot := table_column(res, 'run', 'hot')
	warmer_unit, warmer := table_column(res, 'run', 'warmer')
	more_unit, more := table_column(res, 'run', 'more')
	reading_unit, reading := table_column(res, 'run', 'pressure.reading')
	point_unit, point := table_column(res, 'run', 'pressure.set_point')
	open_unit, open := table_column(res, 'run', 'pressure.output')
	last_unit, _ := table_column(res, 'run', 'last')
	assert last_unit == 'K'
	assert hot_unit == 'degC' && warmer_unit == 'K' && more_unit == 'bar', '${hot_unit} ${warmer_unit} ${more_unit}'
	assert reading_unit == 'bar' && point_unit == 'bar' && open_unit == ''
	gas := want.streams.filter(it.name == 'gas')[0]
	fed := want.streams.filter(it.name == 'feed')[0]
	fuel := want.streams.filter(it.name == 'fuel')[0]
	for k in 0 .. want.times.len {
		assert math.abs(t[k] - (gas.temperature[k] - 273.15)) <= 1e-12 && hot[k] == t[k]
		assert math.abs(warmer[k] - (gas.temperature[k] - fed.temperature[k])) <= 1e-12
		assert math.abs(more[k] - (gas.pressure[k] - fuel.pressure[k]) / 1e5) <= 1e-13
		assert math.abs(reading[k] - want.controllers[0].reading[k] / 1e5) <= 1e-13
		assert math.abs(point[k] - want.controllers[0].set_point[k] / 1e5) <= 1e-13
		assert open[k] == want.controllers[0].output[k]
	}
	// It says how far it's got, at each hundredth at most, and at its end.
	mut before := -1.0
	mut told := 0
	mut short := 0
	for m in written(mut s, rec).filter(it.contains('"kind":"time"')) {
		q := decoded(m)['params']!.as_map()
		at := q['at']!.f64()
		assert q['lasts']!.f64() == 1800.0 && (at >= before + 18.0 || at == 1800.0 || before < 0.0)
		before = at
		told++
		if at < 1800.0 {
			short++
		}
	}
	assert before == 1800.0 && told > 10 && told <= 101, '${told}'
	assert short > 10, '${short} told before its end'
	// Its end is told however near the last was.
	mut prog := &Progress{
		out:   s.out
		id:    '7'
		flag:  &Flag{}
		lasts: 100.0
	}
	for moment in [0.0, 0.5, 99.5, 99.9, 100.0] {
		prog.at(moment)
	}
	ats := written(mut s, rec).filter(it.contains('"kind":"time"') && it.contains('"id":7,')).map(decoded(it)['params']!.as_map()['at']!.f64())
	assert ats == [0.0, 99.5, 100.0]
}

// What a controller moves is in its own quantity's unit, a feed's temperature here.
fn test_a_controllers_output_is_in_its_inputs_unit() {
	mut s, rec := session('engineering')
	text := os.read_file(time_file)! + '
[controller.warm]
reads = "gas.T"
set_point = "300 K"
moves = "feed.feed.T"
between = ["290 K", "330 K"]
action = "reverse"
range = ["250 K", "350 K"]
gain = 0.5
integral_time = "5 min"

[dynamic.short]
lasts = "1 min"
every = "10 s"
'
	uri := opened(mut s, time_file, text)
	ask(mut s, 1, 'reflux/dynamic', doc_params(uri, ',"name":"short"'))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	unit, fed := table_column(res, 'run', 'warm.output')
	_, t := table_column(res, 'run', 'feed.T')
	assert unit == 'degC' && fed.len == 7 && math.abs(fed[0] - 36.85) <= 1e-9, '${unit} ${fed}'
	for k in 0 .. t.len {
		assert math.abs(fed[k] - t[k]) <= 1e-9, '${fed} ${t}'
	}
}

// One stopped answers with what it had done; one that can't start says why, as its
// command's report does.
fn test_a_run_through_time_stopped_or_refused() {
	mut s, rec := session('SI')
	text := os.read_file(time_file)!
	uri := opened(mut s, time_file, text.replace('lasts = "30 min"\nevery = "1 min"', 'lasts = "300 min"\nevery = "1 s"'))
	ask(mut s, 1, 'reflux/dynamic', doc_params(uri, ',"name":"step"'))
	deadline := time.now().add(120 * time.second)
	for time.now() < deadline {
		if written(mut s, rec).filter(it.contains('"kind":"time"')).len >= 2 {
			break
		}
		time.sleep(2 * time.millisecond)
	}
	s.handle('{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":1}}')
	e := answer_to(mut s, rec, 1)['error']!.as_map()
	assert e['code']!.int() == request_cancelled && e['message']!.str() == 'cancelled'
	data := e['data']!.as_map()
	report := data['report']!.as_map()
	assert report['status']!.str() == 'stopped' && report['reason']!.str() == 'the run was stopped'
	_, secs := table_column(data, 'run', 'time')
	assert secs.len > 100 && secs.last() < 18000.0 && secs.last() == report['stopped_at']!.f64()
	assert data['csv']!.str().trim_right('\n').split('\n').len == secs.len + 1

	shut := opened(mut s, time_file.replace('separator', 'shut'), text.all_before('[controller.pressure]').replace('opening = 0.4\n', '') +
		'[dynamic.run]\nlasts = "10 min"\n')
	ask(mut s, 2, 'reflux/dynamic', doc_params(shut, ''))
	res := answer_to(mut s, rec, 2)['result']!.as_map()
	failed := res['report']!.as_map()
	assert failed['status']!.str() == 'failed' && failed['reason']!.str().contains('nothing sets the flow of gas'), failed.str()
	assert failed['file']!.str() == uri_path(shut)?
	assert res['tables']!.as_array().len == 0 && res['csv']! is json2.Null
	// Stopped before it moved at all, it was stopped, and didn't fail.
	mut flag := &Flag{}
	flag.cancel()
	mut prog := &Progress{
		out:  s.out
		id:   '9'
		flag: flag
	}
	said := run_dynamic(&Job{
		id:     '9'
		loaded: flowsheet.load_text(text, makers: all_makers(), dir: os.dir(time_file))!
		name:   'step'
	}, mut prog)
	none_ := decoded(said)['error']!.as_map()
	assert none_['code']!.int() == request_cancelled && none_['message']!.str() == 'cancelled before it moved'
}

// A reconciliation is its report, and its tables are its numbers in the session's units:
// what's read on its scale, an error and a change as differences.
fn test_a_reconciliation_is_its_report() {
	mut s, rec := session('engineering')
	path := os.join_path(@VMODROOT, 'testdata', 'm13_reconcile', 'bypass.toml')
	text := os.read_file(path)! + '
[reconcile.warm]
readings = [
	{ of = "f4.T", value = "48 degC", error = "0.5 degC" },
	{ of = "f6.T", value = "315 K", error = "1 K", use = false },
	{ of = "f1.F", value = "101 mol/s", error = "2 %" },
	{ of = "f5.P", value = "3.9 barg", error = "0.1 bar" },
]
vary = [
	{ key = "unit.exchanger.outlet_T", least = "310 K" },
	{ key = "unit.bypass.outlet_P", most = "9 bar" },
]
'
	uri := opened(mut s, path, text)
	ask(mut s, 1, 'reflux/reconcile', doc_params(uri, ',"name":"warm"'))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	l := flowsheet.load_text(text, makers: all_makers(), dir: os.dir(path))!
	plan := l.reconciliations.filter(it.name == 'warm')[0]
	want := study.reconcile(l, plan).report(uri_path(uri)?, []string{})
	assert want.reason == '', want.reason
	assert same_json(res['report']!, want.json()) && res['csv']!.str() == want.csv()
	unit, warm := table_column(res, 'readings', 'f4.T')
	assert unit == 'degC' && math.abs(warm[0] - 48.0) <= 1e-12 && math.abs(warm[1] - (want.readings[0].reconciled? - 273.15)) <= 1e-12
	by_unit, by := table_column(res, 'differences', 'f4.T')
	assert by_unit == 'degC' && math.abs(by[0] - 0.5) <= 1e-12
	assert math.abs(by[1] - (want.readings[0].reconciled? - want.readings[0].read)) <= 1e-12
	assert math.abs(by[2] - want.readings[0].standard_error?) <= 1e-12
	p_unit, p := table_column(res, 'readings', 'f5.P')
	q_unit, q := table_column(res, 'differences', 'f5.P')
	assert p_unit == 'bar' && q_unit == 'bar' && math.abs(p[0] - 4.91325) <= 1e-12 && math.abs(q[0] - 0.1) <= 1e-14
	_, off := table_column(res, 'checks', 'standard errors')
	_, check := table_column(res, 'checks', 'check')
	for k, r in want.readings {
		assert off[k] == r.standard_errors or { math.nan() } || (r.standard_errors == none && math.is_nan(off[k])), r.of
		assert check[k] == r.check or { math.nan() } || (r.check == none && math.is_nan(check[k])), r.of
	}
	key_unit, moved := table_column(res, 'inputs', 'unit.exchanger.outlet_T')
	i := want.inputs[0]
	assert key_unit == 'degC' && moved.len == 6
	assert math.abs(moved[0] - 46.85) <= 1e-12 && math.abs(moved[1] - 36.85) <= 1e-12 && math.is_nan(moved[2])
	for k, x in [i.value?, i.lower?, i.upper?] {
		assert math.abs(moved[3 + k] - (x - 273.15)) <= 1e-12
	}
	_, held := table_column(res, 'inputs', 'unit.bypass.outlet_P')
	assert math.is_nan(held[1]) && math.abs(held[2] - 9.0) <= 1e-14
	d_unit, d := table_column(res, 'input differences', 'unit.exchanger.outlet_T')
	assert d_unit == 'degC' && math.abs(d[0] - (i.value? - i.start)) <= 1e-12 && math.abs(d[1] - i.standard_error?) <= 1e-13
}

// A reconciliation that has no answer says so in its report, with no numbers made up.
fn test_a_reconciliation_cancelled_or_with_no_answer() {
	mut s, rec := session('SI')
	path := os.join_path(@VMODROOT, 'testdata', 'm13_reconcile', 'bypass.toml')
	text := os.read_file(path)! + '\n[reconcile.few]\nreadings = [{ of = "f1.F", value = "101 mol/s", error = "1 mol/s" }]\nvary = [{ key = "feed.f1.flow" }, { key = "unit.split.flows.f2" }]\n'
	uri := opened(mut s, path, text)
	ask(mut s, 1, 'reflux/reconcile', doc_params(uri, ',"name":"few"'))
	res := answer_to(mut s, rec, 1)['result']!.as_map()
	assert res['report']!.as_map()['status']!.str() == 'failed'
	unit, read := table_column(res, 'readings', 'f1.F')
	assert unit == 'mol/s' && read[0] == 101.0 && math.is_nan(read[1])
	// Stopped as it began, it has no answer to keep.
	l := flowsheet.load_text(text, makers: all_makers(), dir: os.dir(path))!
	mut flag := &Flag{}
	flag.cancel()
	mut prog := &Progress{
		out:  s.out
		id:   '9'
		flag: flag
	}
	said := run_reconcile(&Job{
		id:     '9'
		loaded: l
		name:   'all'
	}, mut prog)
	e := decoded(said)['error']!.as_map()
	assert e['code']!.int() == request_cancelled && e['data']!.as_map()['report']!.as_map()['status']!.str() == 'failed'
}
