// What the forms for specs, studies and optimisations ask (M15 step 4, D11):
// reflux/inputs, held to what a study may vary; reflux/variables and
// reflux/expression, held to the report of the solve they're worth at; and the
// edits those forms make, on every key the file format gives the three tables.
module service

import columns
import components
import flowsheet
import json2
import math
import os
import reactors

const sheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')
const forms_db = components.open(components.data_root(), []string{}) or { panic(err) }

fn all_makers() map[string]flowsheet.Maker {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	return makers
}

// Forms is a session with one document, its requests numbered.
struct Forms {
	uri string
mut:
	s       &Server
	rec     &Recorder
	text    string
	version int = 1
	next    int = 1
}

fn forms_of(name string, text string, units string) Forms {
	mut rec := &Recorder{}
	mut s := new_server(mut rec, makers: all_makers(), db: forms_db)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{},"initializationOptions":{"units":"${units}"}}}')
	uri := 'file:///' + os.join_path(sheets, name).replace('\\', '/').trim_left('/')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":${str_json(uri)},"version":1,"text":${str_json(text)}}}}')
	return Forms{
		uri:  uri
		s:    s
		rec:  rec
		text: text
	}
}

fn sheet_text(name string) string {
	return os.read_file(os.join_path(sheets, name)) or { panic(err) }
}

fn load(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, dir: sheets, makers: all_makers(), db: forms_db)
}

// reply is a request's whole answer.
fn (mut f Forms) reply(method string, rest string) map[string]json2.Any {
	id := f.next
	f.next++
	f.s.handle('{"jsonrpc":"2.0","id":${id},"method":"${method}","params":{"textDocument":{"uri":${str_json(f.uri)}}${rest}}}')
	f.s.drain()
	for m in f.rec.messages {
		if m.starts_with('{"jsonrpc":"2.0","id":${id},') {
			return (json2.decode[json2.Any](m) or { panic('${err}: ${m}') }).as_map()
		}
	}
	panic('no answer to ${method}')
}

fn (mut f Forms) ask(method string, rest string) map[string]json2.Any {
	a := f.reply(method, rest)
	return (a['result'] or { panic('${method}${rest}: ${a}') }).as_map()
}

fn (mut f Forms) change(text string) {
	f.version++
	f.text = text
	f.s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(f.uri)},"version":${f.version}},"contentChanges":[{"text":${str_json(text)}}]}}')
}

// edit makes a request's operations and sends the text they leave.
fn (mut f Forms) edit(request string) !Edited {
	v := json2.decode[json2.Any](request)!
	got := f.s.edit(f.uri, v as []json2.Any)!
	after := apply_edits(f.text, got.edits)
	assert apply_edits(after, undo_edits(f.text, got.edits)) == f.text, request
	f.change(after)
	return got
}

fn (mut f Forms) expression(text string, equation bool) map[string]json2.Any {
	return f.ask('reflux/expression', ',"text":${str_json(text)},"equation":${equation}')
}

fn pick(m map[string]json2.Any, keys ...string) json2.Any {
	mut v := json2.Any(m)
	for k in keys {
		v = v.as_map()[k] or { panic('no ${k} in ${v}') }
	}
	return v
}

fn texts(v json2.Any) []string {
	return v.as_array().map(it.str())
}

fn every_input(a map[string]json2.Any) []map[string]json2.Any {
	mut out := []map[string]json2.Any{}
	for group in ['feeds', 'units'] {
		for g in pick(a, group).as_array() {
			for i in pick(g.as_map(), 'inputs').as_array() {
				out << i.as_map()
			}
		}
	}
	return out
}

const with_a_spec = '\n[spec.stable]\nvary = "unit.valve.outlet_P"\nbetween = ["1 bar", "20 bar"]\nuntil = "product.y[CH4] = 0.02"\n'

fn reference() string {
	return sheet_text('reference.toml').replace('format = 1', 'format = 9')
}

// Every input of every golden is Loaded.inputs', which Python's inputs() is:
// the same keys in the same order, the same values. One said to be free is
// taken by its reader at another value, and one said to be fixed is refused
// at 1% either side.
fn test_inputs_are_what_a_study_may_vary() {
	mut fixed_of := map[string]int{}
	mut seen := 0
	for name in golden_names {
		text := sheet_text('${name}.toml')
		mut f := forms_of('${name}.toml', text, 'SI')
		a := f.ask('reflux/inputs', '')
		assert !pick(a, 'stale').bool()
		l := load(text)!
		want := l.inputs()
		got := every_input(a)
		assert got.map(pick(it, 'key').str()) == want.map(it.key), name
		for k, i in want {
			g := got[k].clone()
			assert pick(g, 'value').f64() == i.value, i.key
			assert pick(g, 'path').str() == i.path
			// In SI the session shows the value itself.
			assert pick(g, 'shown', 'value').f64() == i.value, i.key
			mut taken := 0
			for by in [1.01, 0.99] {
				v := if i.value == 0.0 { by - 1.0 } else { i.value * by }
				if _ := l.with([i], [v]) {
					taken++
				}
			}
			if pick(g, 'why').str() == '' {
				assert taken > 0, '${name}: ${i.key}'
			} else {
				assert taken == 0, '${name}: ${i.key}: ${pick(g, 'why').str()}'
				fixed_of[name]++
			}
			seen++
		}
		// One feed's or unit's alone, as its own form asks: the same.
		for group in ['feeds', 'units'] {
			for g in pick(a, group).as_array() {
				who := pick(g.as_map(), 'name').str()
				one := f.ask('reflux/inputs', ',"of":${str_json(who)}')
				assert pick(one, group).as_array().map(it.str()) == [g.str()], '${name}: ${who}'
			}
		}
	}
	// The reference's five mole fractions and two split fractions, as
	// Python's own test of set() counts them.
	assert fixed_of['reference'] == 7
	assert seen > 200, '${seen}'
}

fn input_named(a map[string]json2.Any, key string) map[string]json2.Any {
	for i in every_input(a) {
		if pick(i, 'key').str() == key {
			return i
		}
	}
	panic('no ${key}')
}

fn test_an_input_says_why_it_cannot_vary_and_how_the_file_writes_it() {
	mut f := forms_of('reference.toml', reference() + with_a_spec, 'engineering')
	a := f.ask('reflux/inputs', '')
	valve := input_named(a, 'unit.valve.outlet_P')
	assert pick(valve, 'spec').str() == 'stable'
	assert pick(valve, 'why').str() == 'spec stable varies it, to meet its target'
	assert pick(valve, 'found') is json2.Null, 'nothing is solved yet'
	// What the last solve found it to be, in the session's units, and still
	// once the text has moved on.
	report := pick(f.ask('reflux/solve', ''), 'report').as_map()
	met := pick(pick(report, 'specs').as_array()[0].as_map(), 'value').f64()
	for _ in 0 .. 2 {
		b := input_named(f.ask('reflux/inputs', ''), 'unit.valve.outlet_P')
		assert pick(b, 'found', 'unit').str() == 'bar'
		assert math.abs(pick(b, 'found', 'value').f64() - met / 1e5) < 1e-12
		assert pick(b, 'shown', 'value').f64() == 5.0
		f.change(f.text + '# more\n')
	}
	assert pick(input_named(f.ask('reflux/inputs', ''), 'unit.cooler.outlet_T'), 'found') is json2.Null
	// Its specification taken out, it's the file's number again.
	with_it := f.text
	f.change(reference())
	assert pick(input_named(f.ask('reflux/inputs', ''), 'unit.valve.outlet_P'), 'found') is json2.Null
	f.change(with_it)
	f.change(f.text.replace('= 0.02', '= 0.9999'))
	f.ask('reflux/solve', '')
	assert pick(input_named(f.ask('reflux/inputs', ''), 'unit.valve.outlet_P'), 'found') is json2.Null
	split := input_named(a, 'unit.split.fractions[0]')
	assert pick(split, 'why').str() == "they sum to 1, so one can't change alone"
	assert pick(split, 'spec').str() == ''
	methane := input_named(a, 'feed.feed.mole_fractions.methane')
	assert pick(methane, 'why').str() == "they sum to 1, so one can't change alone"
	cooler := input_named(a, 'unit.cooler.outlet_T')
	assert pick(cooler, 'text').str() == '230 K' && pick(cooler, 'why').str() == ''
	assert pick(cooler, 'quantity').str() == 'temperature' && pick(cooler, 'unit').str() == 'K'
	assert pick(cooler, 'shown', 'unit').str() == 'degC'
	assert math.abs(pick(cooler, 'shown', 'value').f64() + 43.15) < 1e-12
	assert pick(pick(a, 'units').as_array()[0].as_map(), 'type').str() == 'mixer'
		|| pick(pick(a, 'units').as_array()[0].as_map(), 'type').str() == 'heater'
	// A feed of one component: its fraction is the whole.
	mut one := forms_of('rankine.toml', sheet_text('rankine.toml'), 'SI')
	b := one.ask('reflux/inputs', '')
	lone := every_input(b).filter(pick(it, 'path').str().contains('fractions.'))
	assert lone.len > 0
	for i in lone {
		assert pick(i, 'why').str() == "it's the whole of it, so it can't change"
	}
	// A column's specification is an equation; its number is what varies.
	mut col := forms_of('depropanizer.toml', sheet_text('depropanizer.toml'), 'SI')
	c := col.ask('reflux/inputs', '')
	specs := every_input(c).filter(pick(it, 'path').str().starts_with('specs['))
	assert specs.len > 0
	for i in specs {
		assert !pick(i, 'text').str().contains('=') && pick(i, 'text').str() != ''
	}
	// A feed named as the first unit with numbers is still a feed.
	mut twins := forms_of('reference.toml', reference().replace('[feed.feed]', '[feed.cooler]').replace('["feed", ',
		'["cooler", '), 'SI')
	t := twins.ask('reflux/inputs', '')
	assert pick(t, 'feeds').as_array().map(pick(it.as_map(), 'name').str()) == ['cooler']
	assert pick(t, 'units').as_array().map(pick(it.as_map(), 'name').str()) == pick(a, 'units').as_array().map(pick(it.as_map(),
		'name').str())
	// A difference is shown without a scale's offset.
	mut d := forms_of('reference.toml', reference().replace('outlet_T = "230 K"', 'delta_T = "-60 K"'),
		'engineering')
	delta := input_named(d.ask('reflux/inputs', ''), 'unit.cooler.delta_T')
	assert pick(delta, 'shown', 'value').f64() == -60.0
	assert pick(delta, 'quantity').str() == 'temperature_difference'
}

// A quantity that's 1 in SI is no whole of anything: what its reader said is
// why it can't change.
fn test_a_refused_quantity_is_never_a_whole() {
	l := load(reference())!
	t := l.inputs_of('cooler').filter(it.path == 'outlet_T')[0]
	one := flowsheet.Input{
		...t
		path:  'gone'
		value: 1.0
	}
	why, by := fixed(l, one, [one])
	assert why.starts_with("it can't change alone: ") && why.contains('not in the file') && by == ''
}

fn test_a_document_that_has_not_loaded_says_so() {
	mut f := forms_of('new.toml', 'format = 9\n', 'SI')
	assert pick(f.ask('reflux/inputs', ''), 'why').str().starts_with('the file has not loaded yet: ')
	assert pick(f.ask('reflux/variables', ''), 'why').str().starts_with('the file has not loaded yet: ')
	e := f.expression('product.T', false)
	assert !pick(e, 'reads').bool() && pick(e, 'why').str().starts_with('the file has not loaded yet: ')
	// One that loaded and no longer does answers as it last loaded, stale.
	f.change(reference())
	assert !pick(f.ask('reflux/inputs', ''), 'stale').bool()
	f.change(reference().replace('outlet_T = "230 K"', 'outlet_T = "230"'))
	a := f.ask('reflux/inputs', '')
	assert pick(a, 'stale').bool() && every_input(a).len > 0
	assert pick(f.ask('reflux/variables', ''), 'stale').bool()
}

fn stream_of(report json2.Any, name string) map[string]json2.Any {
	for x in pick(report.as_map(), 'streams').as_array() {
		if pick(x.as_map(), 'name').str() == name {
			return x.as_map()
		}
	}
	panic('no stream ${name}')
}

// Every variable of every stream and unit of the reference flowsheet is its
// solve's number, in SI and in the session's units; and before a solve, after
// a change and after a failure, each says so.
fn test_variables_are_the_last_solves_numbers() {
	mut f := forms_of('reference.toml', reference(), 'engineering')
	before := f.ask('reflux/variables', ',"of":"product"')
	assert pick(before, 'solve').str() == 'none'
	for v in pick(before, 'variables').as_array() {
		assert pick(v.as_map(), 'why').str() == 'nothing is solved yet'
		assert pick(v.as_map(), 'value') is json2.Null
	}
	solved := f.ask('reflux/solve', '')
	report := pick(solved, 'report')
	all := f.ask('reflux/variables', '')
	assert pick(all, 'solve').str() == 'solved'
	names := texts(pick(all, 'components'))
	assert names[0] == 'methane'
	mut streams, mut units := 0, 0
	for scope in pick(all, 'scopes').as_array() {
		name := pick(scope.as_map(), 'name').str()
		one := f.ask('reflux/variables', ',"of":${str_json(name)}')
		if pick(scope.as_map(), 'what').str() == 'stream' {
			streams++
			s := stream_of(report, name)
			assert pick(scope.as_map(), 'type').str() == ''
			mut got := map[string]f64{}
			for v in pick(one, 'variables').as_array() {
				m := v.as_map()
				got[pick(m, 'name').str()] = pick(m, 'value').f64()
				if pick(m, 'name').str() == 'T' {
					assert pick(m, 'shown', 'unit').str() == 'degC'
					assert math.abs(pick(m, 'shown', 'value').f64() - (pick(m, 'value').f64() - 273.15)) < 1e-9
					assert pick(m, 'words').str() == 'the temperature of ${name}'
				}
			}
			assert got['T'] == pick(s, 'T').f64() && got['P'] == pick(s, 'P').f64()
			assert got['F'] == pick(s, 'molar_flow').f64() && got['h'] == pick(s, 'H').f64()
			assert got['vf'] == pick(s, 'vapour_fraction').f64()
			for fam in pick(one, 'families').as_array() {
				key := if pick(fam.as_map(), 'name').str() == 'n' {
					'molar_flows'
				} else {
					'mole_fractions'
				}
				want := pick(s, key).as_array().map(it.f64())
				for k, v in pick(fam.as_map(), 'members').as_array() {
					m := v.as_map()
					assert math.abs(pick(m, 'value').f64() - want[k]) <= 1e-15 * math.abs(want[k]), '${name} ${key} ${k}'
					assert pick(m, 'component').str() == names[k]
					// What it's called reads back as itself.
					back := f.expression(pick(m, 'text').str(), false)
					assert pick(back, 'reads').bool() && pick(back, 'words').str() == pick(m, 'words').str()
					assert pick(back, 'variable').bool()
				}
			}
		} else {
			units++
			for u in pick(report.as_map(), 'units').as_array() {
				if pick(u.as_map(), 'name').str() != name {
					continue
				}
				assert pick(scope.as_map(), 'type').str() == pick(u.as_map(), 'type').str()
				energy := pick(u.as_map(), 'energy').as_array()
				vs := pick(one, 'variables').as_array()
				assert vs.len == energy.len, name
				for k, v in vs {
					assert pick(v.as_map(), 'value').f64() == pick(energy[k].as_map(), 'rate').f64()
					assert pick(v.as_map(), 'shown', 'unit').str() == 'kW'
				}
			}
		}
	}
	assert streams == stream_count(report) && units > 0
	// A mixer has no energy stream, so nothing to name.
	assert !pick(all, 'scopes').as_array().any(pick(it.as_map(), 'name').str() == 'mixer')
	// Changed since: the numbers are the last solve's, and said to be.
	f.change(f.text.replace('"230 K"', '"231 K"'))
	stale := f.ask('reflux/variables', ',"of":"product"')
	assert pick(stale, 'solve').str() == 'stale'
	assert pick(pick(stale, 'variables').as_array()[0].as_map(), 'value').f64() == pick(stream_of(report, 'product'), 'T').f64()
	// Failed: none.
	f.change(f.text + '\n[spec.no]\nvary = "unit.cooler.outlet_T"\nbetween = ["200 K", "260 K"]\nuntil = "gas.F = 200 mol/s"\n')
	assert pick(f.ask('reflux/solve', ''), 'report', 'status').str() == 'failed'
	failed := f.ask('reflux/variables', ',"of":"product"')
	assert pick(failed, 'solve').str() == 'failed'
	assert pick(pick(failed, 'variables').as_array()[0].as_map(), 'why').str() == 'the last solve failed'
	wrong := f.reply('reflux/variables', ',"of":"nothing"')
	assert pick(wrong, 'error', 'message').str() == 'of: no stream or unit nothing has a variable'
}

fn stream_count(report json2.Any) int {
	return pick(report.as_map(), 'streams').as_array().len
}

// Isomers share a formula, so each is named as the file has it, in quotes
// where that's not a word; what the form is given reads back.
fn test_isomers_are_named_as_the_file_has_them() {
	mut f := forms_of('reference.toml', reference().replace('n-pentane', 'isobutane'), 'SI')
	for fam in pick(f.ask('reflux/variables', ',"of":"let down"'), 'families').as_array() {
		letter := pick(fam.as_map(), 'name').str()
		text := pick(fam.as_map(), 'members').as_array().map(pick(it.as_map(), 'text').str())
		assert text == ['CH4', 'C2H6', 'C3H8', "'n-butane'", 'isobutane'].map("'let down'.${letter}[${it}]")
		for t in text {
			assert pick(f.expression(t, false), 'variable').bool(), t
		}
	}
}

fn test_a_closed_document_forgets_its_solve() {
	mut f := forms_of('reference.toml', reference(), 'SI')
	f.ask('reflux/solve', '')
	assert f.s.solve_state(f.uri) == 'solved'
	f.s.handle('{"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{"uri":${str_json(f.uri)}}}}')
	assert f.s.solves.last.len == 0 && f.s.solves.open.len == 0
	// A run that ends after it keeps nothing.
	f.s.solves.keep(f.uri, &Solved{ version: 1 })
	assert f.s.solves.last.len == 0
	f.s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":${str_json(f.uri)},"version":1,"text":${str_json(f.text)}}}}')
	assert f.s.solve_state(f.uri) == 'none'
	// Opened again with no close between, it's as new.
	f.ask('reflux/solve', '')
	assert f.s.solve_state(f.uri) == 'solved'
	f.s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":${str_json(f.uri)},"version":1,"text":${str_json(f.text)}}}}')
	assert f.s.solve_state(f.uri) == 'none'
}

fn test_an_expression_is_what_it_reads_as() {
	mut f := forms_of('reference.toml', reference(), 'engineering')
	report := pick(f.ask('reflux/solve', ''), 'report')
	product, gas := stream_of(report, 'product'), stream_of(report, 'gas')
	// One name alone, in words, on the session's units, with an offset's.
	t := f.expression("'let down'.T", false)
	assert pick(t, 'variable').bool() && pick(t, 'words').str() == 'the temperature of let down'
	assert pick(t, 'quantity').str() == 'temperature'
	assert texts(pick(t, 'units')) == ['degC', 'K', 'degF', 'R']
	assert texts(pick(t, 'names', 'streams')) == ['let down'] && texts(pick(t, 'names', 'units')) == []
	y := f.expression('product.y[CH4]', false)
	assert pick(y, 'words').str() == 'the mole fraction of methane in product'
	// The report's is the flash's own, the expression's its flow over the
	// total, summed again: a few roundings apart, which way by the compiler.
	want := pick(product, 'mole_fractions').as_array()[0].f64()
	assert math.abs(pick(y, 'value').f64() - want) <= 1e-15 * want
	assert texts(pick(y, 'units')) == ['', '%'] && pick(y, 'shown', 'unit').str() == ''
	duty := f.expression('cooler.duty', false)
	assert pick(duty, 'words').str() == 'the heat added in cooler'
	assert pick(duty, 'shown', 'unit').str() == 'kW' && texts(pick(duty, 'names', 'units')) == ['cooler']
	// Arithmetic: typeset, not worded, its value its parts'.
	r := f.expression('product.n[propane] / feed.n[propane]', false)
	assert !pick(r, 'variable').bool() && pick(r, 'words').str() == ''
	assert pick(r, 'latex').str().contains('\\frac')
	assert texts(pick(r, 'names', 'streams')) == ['product', 'feed']
	// What it reads, each once.
	twice := f.expression('product.n[CH4]*cooler.duty / (product.F*(cooler.duty + pump.work))', false)
	assert texts(pick(twice, 'names', 'streams')) == ['product']
	assert texts(pick(twice, 'names', 'units')) == ['cooler', 'pump']
	// A side heater may be called T: it's its column's all the same.
	mut col := forms_of('depropanizer.toml', sheet_text('depropanizer.toml').replace('stages = 20\n',
		'stages = 20\nheaters = [{ name = "T", stage = 5, duty = "1 kW" }]\n'), 'SI')
	heat := col.expression('column.T + feed.h*feed.F', false)
	assert texts(pick(heat, 'names', 'units')) == ['column'], '${heat}'
	assert texts(pick(heat, 'names', 'streams')) == ['feed']
	// A difference of temperatures is no temperature: K, never °C.
	d := f.expression('product.T - gas.T', false)
	assert pick(d, 'quantity').str() == '' && pick(d, 'shown', 'unit').str() == 'K'
	assert pick(d, 'shown', 'value').f64() == pick(product, 'T').f64() - pick(gas, 'T').f64()
	assert texts(pick(d, 'units')) == ['K']
	dp := f.expression('feed.P - product.P', false)
	assert pick(dp, 'quantity').str() == 'pressure_difference' && 'barg' !in texts(pick(dp, 'units'))
	assert pick(dp, 'shown', 'unit').str() == 'bar'
	c := f.expression('(product.T in degC)', false)
	assert pick(c, 'words').str() == 'the temperature of product, in degC'
	assert math.abs(pick(c, 'value').f64() - (pick(product, 'T').f64() - 273.15)) < 1e-9
	// Why it doesn't read, and where; and why it has no value.
	bad := f.expression('product.T + gs.T', false)
	assert !pick(bad, 'reads').bool() && pick(bad, 'column').int() == 13
	assert texts(pick(bad, 'suggestions')).contains('gas.T'), '${bad}'
	assert pick(f.expression('  ', false), 'why').str() == 'nothing is typed yet'
	zero := f.expression('product.T / (gas.F - gas.F)', false)
	assert pick(zero, 'reads').bool() && pick(zero, 'value') is json2.Null
	assert pick(zero, 'why').str().contains('which is zero here')
	// A stream the last solve didn't have.
	f.change(f.text.replace('"product"', '"bottoms"'))
	other := f.expression('bottoms.T', false)
	assert pick(other, 'reads').bool() && pick(other, 'why').str() == "the last solve didn't have it"
	assert pick(other, 'solve').str() == 'stale'
}

fn test_an_equation_is_a_forms_fields() {
	mut f := forms_of('reference.toml', reference(), 'SI')
	f.ask('reflux/solve', '')
	for text, want in {
		'gas.F = 60 mol/s':               ['gas.F', '=', '60', 'mol/s']
		'cooler.duty >= -650 kW':         ['cooler.duty', '>=', '-650', 'kW']
		'product.y[CH4]  =  5 %':         ['product.y[CH4]', '=', '5', '%']
		'product.y[CH4] ≤ 0.02':          ['product.y[CH4]', '<=', '0.02', '']
		'(product.T in degC) = 25':       ['product.T', '=', '25', 'degC']
		"('let down'.P in barg) <= -0.5": ["'let down'.P", '<=', '-0.5', 'barg']
		'(product.P in bar) = 5':         ['(product.P in bar)', '=', '5', '']
		'gas.n[CH4] / feed.n[CH4] = 0.9': ['gas.n[CH4] / feed.n[CH4]', '=', '0.9', '']
	} {
		a := f.expression(text, true)
		assert pick(a, 'reads').bool(), text
		t := pick(a, 'target').as_map()
		assert [pick(t, 'text').str(), pick(a, 'relation').str(), pick(t, 'number').str(),
			pick(t, 'unit').str()] == want, text
	}
	// Two expressions: no number, both sides as they're typed.
	two := f.expression('product.T = gas.T + 5 K', true)
	assert pick(two, 'target') is json2.Null
	assert pick(two, 'left', 'text').str() == 'product.T' && pick(two, 'right', 'text').str() == 'gas.T + 5 K'
	assert pick(two, 'met').str() == 'false'
	// Over several lines, each side is what's either side of the relation.
	long := f.expression('gas.F\n  + product.F\n  >= 90 mol/s\n  - feed.F', true)
	assert pick(long, 'left', 'text').str() == 'gas.F\n  + product.F'
	assert pick(long, 'right', 'text').str() == '90 mol/s\n  - feed.F'
	assert pick(f.expression('feed.T = 310 K', true), 'met').str() == pick(f.expression('feed.T >= 310 K',
		true), 'met').str()
	assert pick(f.expression('feed.T <= 1000 K', true), 'met').bool()
	assert !pick(f.expression('feed.T >= 1000 K', true), 'met').bool()
	// Met to six figures: what a solve leaves is not a constraint broken.
	for limit, holds in {
		'300.00015': ['true', 'true', 'true']
		'299.99985': ['true', 'true', 'true']
		'300.0006':  ['false', 'true', 'false']
		'299.9994':  ['false', 'false', 'true']
	} {
		for k, relation in ['=', '<=', '>='] {
			assert pick(f.expression('feed.T ${relation} ${limit} K', true), 'met').str() == holds[k], '${relation} ${limit}'
		}
	}
	bad := f.expression('product.T = 5 bar', true)
	assert pick(bad, 'why').str().contains('must have the same units')
	assert pick(f.expression('product.T < 5 K', true), 'why').str().contains('a strict <')
}

// A study's own columns: a temperature difference it varies is one, not a
// temperature 273 below zero; the difference it reports is in K; and each
// derivative it's asked for has its column.
fn test_a_studys_table_shows_differences_as_differences() {
	text := reference().replace('outlet_T = "230 K"', 'delta_T = "-80 K"') +
		'\n[study.s]\nvary = [{ key = "unit.cooler.delta_T", values = ["-80 K", "-70 K"] }]\nreport = { T = "cold.T", warmer = "mixed.T - cold.T", F = "gas.F" }\nsensitivities = { outputs = ["T", "F"], inputs = ["feed.feed.P"] }\n'
	mut f := forms_of('reference.toml', text, 'engineering')
	a := f.ask('reflux/study', ',"name":"s"')
	t := pick(a, 'tables').as_array()[0].as_map()
	cols := pick(t, 'columns').as_array().map([pick(it.as_map(), 'name').str(),
		pick(it.as_map(), 'unit').str()])
	assert cols == [['unit.cooler.delta_T', 'degC'], ['T', 'degC'], ['warmer', 'K'], ['F', 'kmol/h'],
		['d(T)/d(feed.feed.P)', 'm*s^2*K/kg'], ['d(F)/d(feed.feed.P)', 'm*s*mol/kg']], '${cols}'
	points := pick(a, 'report', 'points').as_array()
	for k, row in pick(t, 'rows').as_array() {
		v := pick(row.as_map(), 'values').as_array().map(it.f64())
		p := points[k].as_map()
		outs := pick(p, 'outputs').as_array().map(pick(it.as_map(), 'value').f64())
		ds := pick(p, 'derivatives').as_array().map(pick(it.as_map(), 'value').f64())
		assert v[0] == [-80.0, -70.0][k] && math.abs(v[1] - (outs[0] - 273.15)) < 1e-9
		assert v[2] == outs[1] && math.abs(v[2] + v[0]) < 1e-9
		assert v[4] == ds[0] && v[5] == ds[1] && ds[0] != ds[1]
	}
}

// Go to a study's definition and it's [study.s], not a table within it.
fn test_a_table_within_a_study_names_it_and_defines_nothing() {
	text := reference() +
		'\n[study.s]\nvary = [{ key = "unit.cooler.outlet_T", values = ["220 K"] }]\n\n[study.s.report]\nF = "gas.F"\n'
	mut f := forms_of('reference.toml', text, 'SI')
	found := occurrences(text, f.s.state(f.uri) or { panic(f.uri) }).filter(it.kind == .study)
	assert found.map(it.defines) == [true, false] && found.all(it.name == 's')
}

fn test_renaming_a_spec_a_study_an_optimisation_and_an_output() {
	mut f := forms_of('reference.toml', reference() + with_a_spec + '
# Two ways to write a study.
[study.first]
vary = [{ key = "unit.cooler.outlet_T", from = "220 K", to = "240 K", points = 3 }]
report = { gas = "gas.F", "T out" = "product.T" } # both
sensitivities = { outputs = ["gas", "T out"], inputs = ["unit.cooler.outlet_T"] }

[study.second]
vary = [{ key = "unit.cooler.outlet_T", values = ["230 K"] }]
[study.second.report]
gas = "gas.F"

[optimize.best]
vary = [{ key = "unit.cooler.outlet_T", between = ["200 K", "260 K"] }]
maximize = "gas.F"
subject_to = ["cooler.duty >= -2 MW", "gas.y[CH4] >= 0.5"]
',
		'SI')
	before := f.text
	f.edit('[{"op":"rename","kind":"spec","from":"stable","to":"dew point"}]')!
	assert f.text == before.replace('[spec.stable]', '[spec."dew point"]')
	f.edit('[{"op":"rename","kind":"study","from":"second","to":"third"}]')!
	assert f.text.contains('[study.third]') && f.text.contains('[study.third.report]')
	f.edit('[{"op":"rename","kind":"optimize","from":"best","to":"most"}]')!
	assert f.text.contains('[optimize.most]')
	f.edit('[{"op":"rename","kind":"output","study":"first","from":"T out","to":"warmth"}]')!
	assert f.text.contains('report = { gas = "gas.F", warmth = "product.T" } # both')
	assert f.text.contains('outputs = ["gas", "warmth"]')
	f.edit('[{"op":"rename","kind":"output","study":"third","from":"gas","to":"flow"}]')!
	assert f.text.contains('[study.third.report]\nflow = "gas.F"')
	// A unit's and a stream's new name reach a derivative's input and a
	// constraint, which lists read as lists hid.
	f.edit('[{"op":"rename","kind":"unit","from":"cooler","to":"chiller"}]')!
	assert !f.text.all_after('[spec.').contains('cooler')
	assert f.text.contains('subject_to = ["chiller.duty >= -2 MW"') && f.text.contains('inputs = ["unit.chiller.outlet_T"]')
	f.edit('[{"op":"rename","kind":"stream","from":"gas","to":"off gas"}]')!
	assert f.text.contains('"\'off gas\'.y[CH4] >= 0.5"')
	l := load(f.text)!
	assert l.specs[0].name == 'dew point' && l.studies.map(it.name) == ['first', 'third']
	assert l.optimizations[0].name == 'most' && l.studies[0].outputs.map(it.name) == [
		'gas',
		'warmth',
	]
	for request, why in {
		'{"op":"rename","kind":"study","from":"first","to":"third"}':                 "there's already a study third"
		'{"op":"rename","kind":"spec","from":"dew","to":"x"}':                        "there's no specification dew"
		'{"op":"rename","kind":"optimize","from":"best","to":"x"}':                   "there's no optimisation best"
		'{"op":"rename","kind":"study","from":"first","to":"a.b"}':                   'no quote, backslash, dot'
		'{"op":"rename","kind":"output","study":"first","from":"gas","to":"warmth"}': 'study first already reports warmth'
		'{"op":"rename","kind":"output","study":"first","from":"nothing","to":"x"}':  'study first reports no nothing'
		'{"op":"rename","kind":"output","from":"gas","to":"x"}':                      'study'
		'{"op":"rename","kind":"thing","from":"gas","to":"x"}':                       'kind is unit, stream, definition, reaction, spec, study, optimize, reconcile, controller, dynamic, loop, cut, assay or output, not thing'
	} {
		f.edit('[${request}]') or {
			assert err.msg().contains(why), '${request}: ${err.msg()}'
			continue
		}
		assert false, request
	}
	// A study may have the name of a spec: they're never confused.
	f.edit('[{"op":"rename","kind":"study","from":"first","to":"dew point"}]')!
	assert f.text.contains('[study."dew point"]') && f.text.contains('[spec."dew point"]')
}

// Each key the file format gives the three tables, set, added and taken out as
// the forms do it: one request a change, every other byte kept, the file
// reading as it's meant to.
fn test_every_key_of_the_three_tables_is_edited() {
	mut f := forms_of('reference.toml', sheet_text('reference.toml'), 'SI')
	// The first moves an old file to the format that has them, and says so.
	got := f.edit('[{"op":"add","table":["spec","stable"],"values":{"vary":"unit.valve.outlet_P","between":["1 bar","20 bar"],"until":"product.y[CH4] = 0.02"}}]')!
	assert got.notes == ['format 1 moved to 9, since specs need format 3'], '${got.notes}'
	mut l := load(f.text)!
	assert l.specs.len == 1 && l.specs[0].lo == 1e5 && l.specs[0].hi == 20e5
	f.edit('[{"op":"set","key":["spec","stable","between",0],"value":"2 bar"}]')!
	assert f.text.contains('between = ["2 bar", "20 bar"]')
	f.edit('[{"op":"set","key":["spec","stable","until"],"value":"(product.T in degC) = -60"}]')!
	f.edit('[{"op":"set","key":["spec","stable","vary"],"value":"unit.cooler.outlet_T"},{"op":"set","key":["spec","stable","between"],"value":["200 K","260 K"]}]')!
	l = load(f.text)!
	assert l.specs[0].input.key == 'unit.cooler.outlet_T' && l.specs[0].hi == 260.0
	f.edit('[{"op":"remove","key":["spec","stable"]}]')!
	assert !f.text.contains('spec')

	f.edit('[{"op":"add","table":["study","s"],"values":{"vary":[{"key":"unit.cooler.outlet_T","from":"220 K","to":"240 K","points":5}],"report":{"gas":"gas.F"}}}]')!
	for request in [
		'[{"op":"set","key":["study","s","vary",0,"from"],"value":"215 K"}]',
		'[{"op":"set","key":["study","s","vary",0,"to"],"value":"-20 degC"}]',
		'[{"op":"set","key":["study","s","vary",0,"points"],"value":8}]',
		'[{"op":"set","key":["study","s","vary",1],"value":{"key":"unit.valve.outlet_P","values":["2 bar","5 bar"]}}]',
		'[{"op":"set","key":["study","s","vary",1,"values",2],"value":"8 bar"}]',
		'[{"op":"set","key":["study","s","report","T out"],"value":"product.T"}]',
		'[{"op":"set","key":["study","s","chunk"],"value":4}]',
		'[{"op":"set","key":["study","s","sensitivities"],"value":{"outputs":["gas"],"inputs":["unit.cooler.outlet_T"]}}]',
		'[{"op":"set","key":["study","s","sensitivities","outputs",1],"value":"T out"}]',
	] {
		f.edit(request)!
	}
	l = load(f.text)!
	s := l.studies[0]
	assert s.axes.map(it.values.len) == [8, 3] && s.axes[0].values[0] == 215.0
	assert math.abs(s.axes[0].values[7] - 253.15) <= 1e-9 && s.axes[1].values[2] == 8e5
	assert s.outputs.map(it.name) == ['gas', 'T out'] && s.chunk == 4
	assert s.of == [0, 1] && s.to.map(it.key) == ['unit.cooler.outlet_T']
	// A range becomes a list, an output goes with its derivatives, the second
	// input goes, and each setting left out is the format's own.
	for request in [
		'[{"op":"set","key":["study","s","vary",0],"value":{"key":"unit.cooler.outlet_T","values":["220 K","230 K"]}}]',
		'[{"op":"remove","key":["study","s","sensitivities","outputs",1]},{"op":"remove","key":["study","s","report","T out"]}]',
		'[{"op":"remove","key":["study","s","vary",1]}]',
		'[{"op":"set","key":["study","s","sensitivities"],"value":null}]',
		'[{"op":"set","key":["study","s","chunk"],"value":null}]',
	] {
		f.edit(request)!
	}
	assert f.text.contains('[study.s]\nvary = [{ key = "unit.cooler.outlet_T", values = ["220 K", "230 K"] }]\nreport = { gas = "gas.F" }\n'), f.text
	f.edit('[{"op":"set","key":["study","s","report"],"value":{}}]') or {
		assert err.msg().contains('a study reports at least one expression'), err.msg()
		f.edit('[{"op":"remove","key":["study","s"]}]')!
		Edited{}
	}
	assert !f.text.contains('study')

	f.edit('[{"op":"add","table":["optimize","best"],"values":{"vary":[{"key":"unit.cooler.outlet_T","between":["200 K","260 K"]}],"maximize":"gas.F"}}]')!
	for request in [
		'[{"op":"set","key":["optimize","best","vary",0,"start"],"value":"225 K"}]',
		'[{"op":"set","key":["optimize","best","vary",0,"between",1],"value":"250 K"}]',
		'[{"op":"set","key":["optimize","best","vary",1],"value":{"key":"unit.valve.outlet_P","between":["2 bar","10 bar"]}}]',
		'[{"op":"set","key":["optimize","best","subject_to"],"value":["cooler.duty >= -2 MW"]}]',
		'[{"op":"set","key":["optimize","best","subject_to",1],"value":"gas.y[CH4] >= 0.5"}]',
		'[{"op":"set","key":["optimize","best","maximize"],"value":null},{"op":"set","key":["optimize","best","minimize"],"value":"cooler.duty"}]',
	] {
		f.edit(request)!
	}
	l = load(f.text)!
	o := l.optimizations[0]
	assert o.vary.map(it.start) == [225.0, o.vary[1].input.value] && o.vary[0].hi == 250.0
	assert !o.maximize && o.constraints.len == 2
	f.edit('[{"op":"remove","key":["optimize","best","subject_to",0]},{"op":"remove","key":["optimize","best","vary",1]},{"op":"set","key":["optimize","best","vary",0,"start"],"value":null}]')!
	l = load(f.text)!
	assert l.optimizations[0].constraints.len == 1 && l.optimizations[0].vary[0].start == 230.0
	f.edit('[{"op":"remove","key":["optimize","best"]}]')!
	// All of it taken out again, only the format has moved.
	assert f.text.trim_space() == sheet_text('reference.toml').replace('format = 1', 'format = 9').trim_space()
}

// golden_names are the flowsheets whose inputs the forms name.
const golden_names = ['reference', 'no_recycle', 'every_unit', 'interlocking', 'saturated_loop',
	'decanter', 'rankine', 'rankine_if97', 'lkp_gas', 'cpa_decanter', 'mhv2_nrtl', 'psrk_absorber',
	'butanol', 'depropanizer', 'methanol_column', 'two_columns', 'cat1', 'methanol', 'reformer',
	'cracker', 'real_trays']

// fixture holds a file the forms' tests read (ui/test) to what's made here;
// REFLUX_UI_UPDATE=1 writes it.
fn fixture(name string, got string) ! {
	path := os.join_path(@VMODROOT, 'ui', 'test', 'fixtures', name)
	if os.getenv('REFLUX_UI_UPDATE') != '' {
		os.write_file(path, got)!
	}
	assert os.read_file(path)! == got, name
}

// A file written by hand may have a study's rows as tables of their own,
// [[study.s.vary]], its outputs under [study.s.report] or as dotted keys,
// and no [study.s] at all: the forms' edits are the same, in its own form.
// A form takes a refusal to its field by the setting it's of, sent as the
// error's data: the words don't name it where the text can be pointed at.
fn test_a_refused_edit_names_the_setting_its_of() {
	mut f := forms_of('reference.toml', reference(), 'SI')
	vary := '"vary":[{"key":"unit.cooler.outlet_T","from":"225 K","to":"260 K","points":8}]'
	between := '"vary":[{"key":"unit.cooler.outlet_T","between":["225 K","260 K"]}]'
	cooler := '"vary":"unit.cooler.outlet_T"'
	for c in [
		['study', '{${vary},"report":{"T":"product.T","r":"fed.T"}}', 'study.s.report.r',
			'column 1: no stream or unit fed here'],
		['study', '{${vary.replace('8', '1')},"report":{"T":"product.T"}}', 'study.s.vary[0].points',
			''],
		['study', '{${vary.replace('225 K', '225 bar')},"report":{"T":"product.T"}}',
			'study.s.vary[0].from', ''],
		['study', '{${vary},"report":{"T":"product.T"},"sensitivities":{"outputs":["U"]}}',
			'study.s.sensitivities.outputs', ''],
		['study', '{${vary}}', 'study.s', 'report is missing'],
		['spec', '{${cooler},"between":["260 K","225 K"],"until":"product.T = 240 K"}', 'spec.s.between',
			'its least value must be below its most'],
		['spec', '{${cooler},"between":["225 K","260 K"],"until":"product.T = fed.T"}', 'spec.s.until',
			'column 13: no stream or unit fed here'],
		['spec',
			'{"vary":"unit.cooled.outlet_T","between":["225 K","260 K"],"until":"product.T = 240 K"}',
			'spec.s.vary', ''],
		['optimize', '{${between},"minimize":"fed.T"}', 'optimize.s.minimize',
			'column 1: no stream or unit fed here'],
		['optimize', '{${between},"minimize":"product.T","subject_to":["product.T <= fed.T"]}',
			'optimize.s.subject_to', '"product.T <= fed.T", column 14'],
	] {
		a := f.reply('reflux/edit', ',"operations":[{"op":"set","key":["${c[0]}","s"],"value":${c[1]}}]')
		assert pick(a, 'error', 'code').int() == request_failed, c.str()
		assert pick(a, 'error', 'data', 'key').str() == c[2], '${a}'
		why := pick(a, 'error', 'message').str()
		assert why.starts_with('it would leave the file not loading: line '), why
		assert why.contains(': ${c[3]}'), why
	}
	// What a table with a header of its own would lack.
	mut own := forms_of('reference.toml', reference() +
		'\n[study.s]\nvary = [{ key = "unit.cooler.outlet_T", from = "225 K", to = "260 K", points = 3 }]\nreport = { T = "product.T" }\n',
		'SI')
	lacks := own.reply('reflux/edit', ',"operations":[{"op":"remove","key":["study","s","report"]}]')
	assert pick(lacks, 'error', 'data', 'key').str() == 'study.s', '${lacks}'
	assert pick(lacks, 'error', 'message').str().ends_with(': report is missing'), '${lacks}'
	// One that never was an edit is of no setting.
	a := f.reply('reflux/edit', ',"operations":[{"op":"remove","key":["study","none"]}]')
	assert pick(a, 'error', 'code').int() == request_failed && 'data' !in pick(a, 'error').as_map()
}

fn test_the_three_tables_written_as_tables_of_their_own() {
	base := sheet_text('reference.toml').replace('format = 1', 'format = 9')
	apart := base + '\n[[study.s.vary]] # the first\nkey = "unit.cooler.outlet_T"\nfrom = "220 K"\nto = "240 K"\npoints = 3\n\n[study.s.report]\ngas = "gas.F" # how much\n\n[optimize.best]\nmaximize = "gas.F"\n\n[[optimize.best.vary]]\nkey = "unit.cooler.outlet_T"\nbetween = ["200 K", "260 K"]\n'
	assert load(apart)!.studies.len == 1
	mut f := forms_of('reference.toml', apart, 'SI')
	for request in [
		'[{"op":"set","key":["study","s","vary",0,"to"],"value":"250 K"}]',
		'[{"op":"set","key":["study","s","vary",1],"value":{"key":"unit.valve.outlet_P","values":["2 bar","5 bar"]}}]',
		'[{"op":"set","key":["study","s","vary",1,"values",2],"value":"8 bar"}]',
		'[{"op":"set","key":["study","s","report","T out"],"value":"product.T"}]',
		'[{"op":"set","key":["study","s","chunk"],"value":4}]',
		'[{"op":"set","key":["study","s","sensitivities"],"value":{"outputs":["gas"],"inputs":["unit.cooler.outlet_T"]}}]',
		'[{"op":"rename","kind":"output","study":"s","from":"gas","to":"gas flow"}]',
		'[{"op":"rename","kind":"study","from":"s","to":"both"}]',
		'[{"op":"set","key":["optimize","best","vary",1],"value":{"key":"unit.valve.outlet_P","between":["2 bar","10 bar"],"start":"4 bar"}}]',
		'[{"op":"set","key":["optimize","best","vary",0,"start"],"value":"225 K"}]',
	] {
		f.edit(request) or { assert false, '${request}: ${err.msg()}\n${f.text}' }
	}
	// A row after the next, or in place of one there: neither is this one's to do.
	for index, why in {
		0: 'is a table: set its keys'
		1: 'is a table: set its keys'
		3: 'has 2 elements: 3 is past the next'
	} {
		mut said := ''
		f.edit('[{"op":"set","key":["study","both","vary",${index}],"value":{"key":"unit.valve.outlet_P","values":["3 bar"]}}]') or {
			said = err.msg()
		}
		assert said.contains(why), '${index}: ${said}'
	}
	l := load(f.text)!
	s := l.studies[0]
	assert s.name == 'both' && s.axes.map(it.values.len) == [3, 3], '${s.axes}'
	assert s.axes[0].values[2] == 250.0 && s.axes[1].values[2] == 8e5 && s.chunk == 4
	assert s.outputs.map(it.name) == ['gas flow', 'T out'] && s.of == [0]
	assert l.optimizations[0].vary.map(it.start) == [225.0, 4e5]
	// Every line it had and no edit named is there yet, comments and all.
	assert f.text.contains('[[study.both.vary]] # the first\n') && f.text.contains('# how much')
	assert f.text.starts_with(base)
	f.edit('[{"op":"remove","key":["study","both","vary",1]},{"op":"remove","key":["optimize","best","vary",0]}]')!
	assert load(f.text)!.optimizations[0].vary.map(it.start) == [4e5]
	f.edit('[{"op":"remove","key":["study","both"]},{"op":"remove","key":["optimize","best"]}]')!
	assert f.text.trim_space() == base.trim_space(), f.text

	// Dotted keys, and an edit that would mix the two forms.
	mut g := forms_of('reference.toml', base + '\n[study.s]\nvary = [{ key = "unit.cooler.outlet_T", values = ["220 K"] }]\nreport.gas = "gas.F"\n', 'SI')
	g.edit('[{"op":"set","key":["study","s","report","T out"],"value":"product.T"}]')!
	assert g.text.contains('report.gas = "gas.F"\nreport."T out" = "product.T"\n'), g.text
	assert load(g.text)!.studies[0].outputs.len == 2
}

// An optimum put in the flowsheet (M15's D19): any input at a value in SI,
// written where the file has it in the unit the file has it in, and nothing
// else changed.
fn test_an_input_is_written_as_the_file_writes_it() {
	mut seen := 0
	for name in ['reference', 'every_unit', 'depropanizer', 'methanol', 'rankine'] {
		mut f := forms_of('${name}.toml', sheet_text('${name}.toml'), 'SI')
		l := load(f.text)!
		for i in every_input(f.ask('reflux/inputs', '')) {
			if pick(i, 'why').str() != '' {
				continue
			}
			key := pick(i, 'key').str()
			was := l.input(key)!
			want := if was.value == 0.0 { 1.0 } else { was.value * 1.0123456789012 }
			l.takes(was, want) or { continue }
			before := f.text
			f.edit('[{"op":"input","key":${str_json(key)},"value":${want}}]')!
			now := load(f.text)!.input(key)!
			// Ten figures: within half of the tenth.
			assert math.abs(now.value - want) <= 5.001e-10 * math.abs(want), '${name}: ${key}'
			assert unit_words(now.text) == unit_words(was.text), '${key}: ${was.text} to ${now.text}'
			// Its own value's bytes alone.
			assert f.text.split_into_lines().len == before.split_into_lines().len
			assert f.text.replace(now.text, '#') == before.replace(was.text, '#')
				|| f.text.len - now.text.len == before.len - was.text.len, key
			f.change(before)
			seen++
		}
	}
	assert seen > 40, '${seen}'

	mut f := forms_of('reference.toml', reference(), 'SI')
	f.edit('[{"op":"input","key":"unit.valve.outlet_P","value":3100000},{"op":"input","key":"unit.cooler.outlet_T","value":234.73012345678901}]')!
	assert f.text.contains('outlet_P = "31 bar"') && f.text.contains('outlet_T = "234.7301235 K"')
	// A pure number is one however small, not text.
	f.edit('[{"op":"input","key":"unit.pump.efficiency","value":2.5e-7}]')!
	assert f.text.contains('efficiency = 2.5e-'), f.text
	assert load(f.text)!.input('unit.pump.efficiency')!.value == 2.5e-7
	for request, why in {
		'{"op":"input","key":"unit.valve.outlet_Q","value":1}':       'has no outlet_Q'
		'{"op":"input","key":"unit.valve.outlet_P","value":"5 bar"}': 'value is a number, in SI'
		'{"op":"input","key":"unit.valve.outlet_P"}':                 'value is missing'
		'{"op":"input","value":1}':                                   'key'
		'{"op":"input","key":"unit.valve.outlet_P","value":-1}':      'not above zero'
	} {
		mut said := ''
		f.edit('[${request}]') or { said = err.msg() }
		assert said.contains(why), '${request}: ${said}'
	}
	mut empty := forms_of('new.toml', 'format = 9\n[unit]\nx = 1\n', 'SI')
	mut said := ''
	empty.edit('[{"op":"input","key":"unit.x.T","value":1}]') or { said = err.msg() }
	assert said.contains('has not loaded yet'), said
}

// unit_words is a text without its number: 'K' of '230 K'.
fn unit_words(text string) string {
	return text.all_after('=').trim_space().fields()#[1..].join(' ')
}

const plan_kinds = ['spec', 'study', 'optimize', 'reconcile', 'controller', 'dynamic']

// What the forms hold is what the readers read: every key they ask for, there
// or not, in files with a table of each kind and each way of giving an input.
fn test_each_tables_keys_are_the_forms_fixture() {
	mut keys := map[string][]string{}
	for tables in [
		'[spec.x]
vary = "unit.valve.outlet_P"
between = ["1 bar", "20 bar"]
until = "product.y[CH4] = 0.02"
',
		'[study.x]
vary = [{ key = "unit.cooler.outlet_T", from = "220 K", to = "240 K", points = 3 }, { key = "unit.valve.outlet_P", values = ["2 bar"] }]
report = { x = "gas.F" }
sensitivities = { outputs = ["x"], inputs = ["unit.cooler.outlet_T"] }
',
		'[optimize.x]
vary = [{ key = "unit.cooler.outlet_T", between = ["200 K", "260 K"], start = "220 K" }]
minimize = "cooler.duty"
',
		'[optimize.x]
vary = [{ key = "unit.cooler.outlet_T", between = ["200 K", "260 K"] }]
maximize = "gas.F"
subject_to = ["gas.F <= 1 mol/s"]
',
		'[reconcile.x]
readings = [{ of = "gas.F", value = "60 mol/s", error = "1 mol/s" }, { of = "gas.T", value = "230 K", error = "1 K", use = false }]
vary = [{ key = "unit.cooler.outlet_T", least = "200 K", most = "260 K" }]
',
		'[controller.x]
reads = "gas.P"
set_point = "20 bar"
moves = "unit.valve.outlet_P"
action = "direct"
between = ["1 bar", "20 bar"]
range = ["0 bar", "50 bar"]
gain = 2
integral_time = "1 min"
derivative_time = "1 s"
lag = "5 s"
',
		'[dynamic.x]
lasts = "10 min"
every = "1 min"
changes = [{ at = "1 min", set = "unit.cooler.outlet_T", to = "240 K", over = "1 min" }]
record = { x = "gas.F" }
',
		'[dynamic.x]
lasts = "10 min"
from = "start"
',
	] {
		mut reads := &flowsheet.Reads{
			asking: true
		}
		flowsheet.load_text(reference().replace('format = 9', 'format = 10') + '\n' + tables,
			dir:    sheets
			makers: all_makers()
			db:     forms_db
			reads:  reads
		)!
		mut all := reads.list.map(it.key)
		all << reads.asked
		for key in all {
			for kind in plan_kinds {
				if key.starts_with('${kind}.x.') {
					// Every input's and output's alike.
					k := key.all_after('${kind}.x.').replace('[0]', '[]').replace('[1]', '[]')
					if k !in keys[kind] {
						keys[kind] << k
					}
				}
			}
		}
	}
	mut out := []string{}
	for kind in plan_kinds {
		mut own := keys[kind].clone()
		own.sort()
		out << '\t"${kind}": [${own.map(json2.encode(it)).join(', ')}]'
	}
	fixture('plan_keys.json', '{\n${out.join(',\n')}\n}\n')!
}

// Each input of every golden, for the forms' words for it (lib/planform.ts).
fn test_every_inputs_fixture_is_the_forms() {
	mut out := []string{}
	mut seen := map[string]bool{}
	for name in golden_names {
		mut f := forms_of('${name}.toml', sheet_text('${name}.toml'), 'SI')
		a := f.ask('reflux/inputs', '')
		for group in ['feeds', 'units'] {
			for g in pick(a, group).as_array() {
				of := g.as_map()
				kind := if group == 'feeds' { 'feed' } else { pick(of, 'type').str() }
				for i in pick(of, 'inputs').as_array() {
					x := i.as_map()
					id := '${kind}.${pick(x, 'path').str()}'
					if id in seen {
						continue
					}
					seen[id] = true
					out << '\t{ "type": "${kind}", "path": ${str_json(pick(x, 'path').str())}, "text": ${str_json(pick(x, 'text').str())}, "quantity": "${pick(x, 'quantity').str()}", "unit": ${str_json(pick(x, 'unit').str())} }'
				}
			}
		}
	}
	out.sort()
	fixture('inputs.json', '[\n${out.join(',\n')}\n]\n')!
}

// An equation as the service takes it apart, which the forms do for
// themselves as a file is read (lib/planform.ts).
fn test_the_equations_fixture_is_the_services() {
	mut f := forms_of('reference.toml', reference(), 'SI')
	mut out := []string{}
	for text in ['gas.F = 60 mol/s', 'gas.F=60 mol/s', 'cooler.duty >= -650 kW',
		'product.y[CH4]  =  5 %', 'product.y[CH4] ≤ 0.02', 'gas.y[CH4] ≥ 9e-1',
		'(product.T in degC) = 25', "('let down'.P in barg) <= -0.5", '(product.P in bar) = 5',
		'gas.n[CH4] / feed.n[CH4] = 0.9', 'product.T = gas.T + 5 K', '(gas.T in degF) >= -40.5',
		'product.T = (300 K)', 'gas.P = 0.5*feed.P', '-cooler.duty <= 1.5e3 kW',
		'(gas.T in degC) = (feed.T in degC)', '(gas.T - feed.T in K) = 5', 'gas.F = +60 mol/s',
		'cooler.duty / gas.F = -5 kJ/mol', "(gas.T in 'degC') = 5"] {
		a := f.expression(text, true)
		if !pick(a, 'reads').bool() {
			out << '\t{ "equation": ${str_json(text)}, "reads": false }'
			continue
		}
		mut parts := '"left": ${str_json(pick(a, 'left', 'text').str())}, "right": ${str_json(pick(a, 'right', 'text').str())}, "target": null'
		t := pick(a, 'target')
		if t is map[string]json2.Any {
			parts = parts.all_before('"target"') +
				'"target": { "text": ${str_json(pick(t, 'text').str())}, "number": ${str_json(pick(t, 'number').str())}, "unit": ${str_json(pick(t, 'unit').str())} }'
		}
		out << '\t{ "equation": ${str_json(text)}, "reads": true, "relation": "${pick(a, 'relation').str()}", ${parts} }'
	}
	fixture('equations.json', '[\n${out.join(',\n')}\n]\n')!
}

const held_file = os.join_path(@VMODROOT, 'testdata', 'm13_dynamic', 'separator.toml')

fn held() string {
	return os.read_file(held_file) or { panic(err) }
}

// What a run through time needs takes an older file to format 10, saying what for: a
// table of its own, a vessel's volume, a valve's opening, a tank, and Newton's method.
// What the file loads with as it is leaves its format, and what format 10 refuses too is
// refused.
fn test_what_a_run_needs_moves_the_file_to_format_10() {
	old := sheet_text('reference.toml')
	nine := old.replace('format = 1\n', 'format = 9\n')
	for request, want in {
		'[{"op":"add","table":["reconcile","x"],"values":{"readings":[{"of":"gas.F","value":"60 mol/s","error":"1 mol/s"}],"vary":[{"key":"unit.cooler.outlet_T"}]}}]': 'since reconciliations need format 10'
		'[{"op":"add","table":["dynamic","x"],"values":{"lasts":"10 min"}}]':                                                                                           'since runs through time need format 10'
		'[{"op":"set","key":["unit","flash","volume"],"value":"2 m3"}]':                                                                                                'for what a run through time needs'
		'[{"op":"set","key":["unit","let down","opening"],"value":0.5}]':                                                                                               'for what a run through time needs'
		'[{"op":"set","key":["solver","method"],"value":"newton"}]':                                                                                                    "since Newton's method needs format 10"
		'[{"op":"add","table":["unit","tank"],"values":{"type":"tank"}}]':                                                                                              'since a tank needs format 10'
	} {
		for text, format in {
			old:  1
			nine: 9
		} {
			mut f := forms_of('reference.toml', text, 'SI')
			mut asked := request
			if request.contains('"flash"') || request.contains('"let down"') {
				kind := if request.contains('"flash"') { 'flash_drum' } else { 'valve' }
				l := load(text)!
				asked = request.replace('"flash"', str_json(l.sheet.units[l.types.index(kind)].unit.name)).replace('"let down"',
					str_json(l.sheet.units[l.types.index(kind)].unit.name))
			}
			got := f.edit(asked) or { panic('${asked} in ${format}: ${err.msg()}') }
			assert got.notes == ['format ${format} moved to 10, ${want}'], '${got.notes}'
			assert f.text.contains('format = 10\n')
			load(f.text)!
		}
	}
	mut f := forms_of('reference.toml', nine, 'SI')
	f.edit('[{"op":"add","table":["dynamic","x"],"values":{"lasts":"10 bar"}}]') or {
		assert err.msg().starts_with('it would leave the file not loading: line '), err.msg()
		return
	}
	assert false, 'a run of ten bars'
}

// What sets each flow, asked of the document: the runs' own answer, with the controller
// that moves what does.
fn test_the_flows_are_the_runs() {
	mut f := forms_of('separator.toml', held(), 'SI')
	a := f.ask('reflux/flows', '')
	flows := pick(a, 'flows').as_array().map(it.as_map())
	assert pick(a, 'why').str() == '' && !pick(a, 'stale').bool()
	assert flows.map(pick(it, 'stream').str()) == ['feed', 'gas', 'oil']
	assert flows.map(pick(it, 'setter').str()) == ['feed', 'valve', 'valve']
	assert flows.map(pick(it, 'controller').str()) == ['', 'pressure', 'level']
	assert flows.map(pick(it, 'feed').bool()) == [true, false, false]
	assert flows.map(pick(it, 'from').str()) == ['feed', 'drum', 'drum'] && flows.map(pick(it, 'into').str()) == [
		'drum',
		'',
		'',
	]
	assert texts(pick(flows[1], 'along')) == ['gas', 'fuel']
	assert texts(pick(flows[1], 'gives')) == ['vapour_flow', 'pressure']
	assert flows.map(pick(it, 'key').str()) == ['feed.feed.flow', 'unit.gas_valve.opening',
		'unit.oil_valve.opening']
	assert pick(a, 'unit').str() == ''
	f.change(held().all_before('[controller.pressure]').replace('opening = 0.4\n', ''))
	open := pick(f.ask('reflux/flows', ''), 'flows').as_array()[1].as_map()
	assert pick(open, 'setter').str() == '' && pick(open, 'why').str().contains('nothing sets the flow of gas')
	// While the text doesn't load, they're those of the last that did.
	f.change(held() + '[unit.')
	old := f.ask('reflux/flows', '')
	assert pick(old, 'stale').bool() && pick(old, 'flows').as_array().len == 3
	// A fault that's a unit's own names it.
	mut trays := forms_of('depropanizer.toml', sheet_text('depropanizer.toml').replace('\r\n', '\n').replace('format = 6', 'format = 10') + '
[unit.store]
type = "tank"
in = "bottom"
out = "sold"
volume = "10 m3"
level = 0.5
duty = "0 W"
outlet_flow = "60 mol/s"
', 'SI')
	c := trays.ask('reflux/flows', '')
	assert pick(c, 'unit').str() == 'column' && pick(c, 'why').str().contains("a column's trays"), '${c}'
	// A flowsheet nothing holds anything in, and a text that doesn't load.
	mut plain := forms_of('reference.toml', reference(), 'SI')
	none_ := plain.ask('reflux/flows', '')
	assert pick(none_, 'flows').as_array() == [] && pick(none_, 'why').str().contains('nothing here holds anything')
	mut bad := forms_of('bad.toml', 'format = 10\n[unit.a]\ntype = "tonk"\n', 'SI')
	b := bad.ask('reflux/flows', '')
	assert pick(b, 'flows') is json2.Null && pick(b, 'why').str() != '' && pick(b, 'stale').bool()
}

// The drawing's controllers: what each reads and where, and whose input it moves.
fn test_the_drawing_has_the_controllers() {
	mut f := forms_of('separator.toml', held().all_before('[dynamic.').replace('[controller.level]', '[controller.warm]
reads = "gas.T - feed.T"
set_point = "0 K"
moves = "feed.feed.flow"
action = "reverse"
between = ["1 mol/s", "20 mol/s"]
range = ["-50 K", "50 K"]
gain = 1

[controller.level]'), 'SI')
	all := pick(f.ask('reflux/flowsheet', ''), 'controllers').as_array().map(it.as_map())
	assert all.map(pick(it, 'name').str()) == ['pressure', 'warm', 'level']
	assert all.map(pick(it, 'measures').str()) == ['pressure', '', 'level'], all.str()
	assert all.map(texts(pick(it, 'units')).join(' ')) == ['drum', '', 'drum']
	assert all.map(texts(pick(it, 'streams')).join(' ')) == ['', 'gas feed', '']
	assert all.map(pick(it, 'moves', 'key').str()) == ['unit.gas_valve.opening', 'feed.feed.flow',
		'unit.oil_valve.opening']
	assert all.map(pick(it, 'moves', 'table').str()) == ['unit', 'feed', 'unit']
	assert all.map(pick(it, 'moves', 'name').str()) == ['gas_valve', 'feed', 'oil_valve']
	mut none_ := forms_of('reference.toml', reference(), 'SI')
	assert pick(none_.ask('reflux/flowsheet', ''), 'controllers').as_array() == []
}

// What a run may change: every input but what a vessel is, what a spec varies and what a
// controller moves, and each controller's set point, in the units it would be typed in.
fn test_what_a_run_may_change() {
	mut f := forms_of('separator.toml', held().replace('pressure.set_point", to = "12 bar"',
		'pressure.set_point", to = "12e5 Pa"'), 'engineering')
	a := f.ask('reflux/inputs', '')
	all := every_input(a)
	at := fn [all] (key string) map[string]json2.Any {
		return all.filter(pick(it, 'key').str() == key)[0]
	}
	assert pick(at('unit.gas_valve.opening'), 'controller').str() == 'pressure'
	assert pick(at('unit.gas_valve.opening'), 'still').str() == ''
	assert pick(at('unit.drum.volume'), 'still').str().contains('what the vessel is')
	assert pick(at('feed.feed.flow'), 'still').str() == '' && pick(at('feed.feed.flow'), 'controller').str() == ''
	groups := pick(a, 'controllers').as_array().map(it.as_map())
	assert groups.map(pick(it, 'name').str()) == ['pressure', 'level']
	p := pick(groups[0], 'inputs').as_array()[0].as_map()
	assert pick(p, 'key').str() == 'controller.pressure.set_point' && pick(p, 'path').str() == 'set_point'
	assert pick(p, 'text').str() == '10 bar' && pick(p, 'value').f64() == 10e5
	assert pick(p, 'quantity').str() == 'pressure' && pick(p, 'shown', 'unit').str() == 'bar'
	assert pick(p, 'why').str() == '' && pick(p, 'still').str() == ''
	level := pick(groups[1], 'inputs').as_array()[0].as_map()
	assert pick(level, 'text').str() == '0.5' && pick(level, 'quantity').str() == ''
	// One a spec varies is the spec's, in a run as in a study.
	mut s := forms_of('separator.toml', held().replace('[dynamic.quiet]', '[spec.s]
vary = "unit.drum.duty"
between = ["-50 kW", "50 kW"]
until = "gas.T = 300 K"

[dynamic.quiet]'), 'SI')
	duty := every_input(s.ask('reflux/inputs', '')).filter(pick(it, 'key').str() == 'unit.drum.duty')[0]
	assert pick(duty, 'still').str().starts_with('spec s varies it')
	// A unit's own are its own.
	assert pick(s.ask('reflux/inputs', ',"of":"drum"'), 'controllers').as_array() == []
}

// A vessel's level and amount are named beside a stream's, in words, and a steady solve
// says why they have no value.
fn test_a_vessels_variables_in_words() {
	mut f := forms_of('separator.toml', held(), 'SI')
	f.ask('reflux/solve', '')
	drum := pick(f.ask('reflux/variables', ',"of":"drum"'), 'variables').as_array().map(it.as_map())
	names := drum.map(pick(it, 'name').str())
	for name, words in {
		'level':  'the level in drum'
		'amount': 'the amount held in drum'
		'T':      'the temperature of drum'
		'P':      'the pressure of drum'
	} {
		v := drum[names.index(name)]
		assert pick(v, 'words').str() == words
		if name in ['level', 'amount'] {
			assert pick(v, 'value') is json2.Null && pick(v, 'why').str() != ''
		} else {
			assert pick(v, 'value').f64() > 0.0
		}
	}
}

// A list of tables too long to read across is a row to each, by the file's own line
// ends, and one that isn't stays on its key's line.
fn test_a_long_list_of_tables_is_a_row_to_each() {
	base := sheet_text('reference.toml').replace('\r\n', '\n').replace('format = 1',
		'format = 10')
	add := '[{"op":"add","table":["reconcile","noon"],"values":{"readings":[{"of":"gas.F","value":"60 mol/s","error":"1 mol/s"},{"of":"gas.T","value":"230 K","error":"1 K"}],"vary":[{"key":"unit.cooler.outlet_T"},{"key":"feed.feed.flow"}]}}]'
	want := '
[reconcile.noon]
readings = [
    { of = "gas.F", value = "60 mol/s", error = "1 mol/s" },
    { of = "gas.T", value = "230 K", error = "1 K" },
]
vary = [{ key = "unit.cooler.outlet_T" }, { key = "feed.feed.flow" }]
'
	for nl in ['\n', '\r\n'] {
		mut f := forms_of('reference.toml', base.replace('\n', nl), 'SI')
		f.edit(add)!
		assert f.text == (base + want).replace('\n', nl)
		// Set again it's written so too, and one more reading is one more row.
		f.edit('[{"op":"set","key":["reconcile","noon","readings"],"value":[{"of":"gas.F","value":"61 mol/s","error":"1 mol/s"},{"of":"gas.T","value":"230 K","error":"1 K"}]}]')!
		f.edit('[{"op":"set","key":["reconcile","noon","readings",2],"value":{"of":"gas.P","value":"30 bar","error":"1 bar"}}]')!
		assert f.text == (base + want.replace('"60 mol', '"61 mol').replace('error = "1 K" },\n', 'error = "1 K" },\n    { of = "gas.P", value = "30 bar", error = "1 bar" },\n')).replace('\n', nl)
	}
	// One alone has no rows to make, however long.
	alone := '{ key = "unit.cooler.outlet_T", least = "200.00000000000001 K", most = "300.000000000000000006 K" }'
	mut f := forms_of('reference.toml', base + want, 'SI')
	f.edit('[{"op":"set","key":["reconcile","noon","vary"],"value":[{"key":"unit.cooler.outlet_T","least":"200.00000000000001 K","most":"300.000000000000000006 K"}]}]')!
	assert alone.len + 2 > most_across
	assert f.text.ends_with('\nvary = [${alone}]\n')
}

// A list set whole is laid out as the file had it: along one line however long, and a row
// to each however short. One that was short enough for a line goes to rows as it outgrows it.
fn test_a_list_keeps_the_files_layout() {
	base := sheet_text('reference.toml').replace('\r\n', '\n').replace('format = 1', 'format = 10')
	reading := '{ of = "gas.F", value = "60 mol/s", error = "1 mol/s" }'
	other := '{ of = "gas.T", value = "230 K", error = "1 K" }'
	third := '{ of = "gas.P", value = "30 bar", error = "1 bar" }'
	both := '{"of":"gas.F","value":"60 mol/s","error":"1 mol/s"},{"of":"gas.T","value":"230 K","error":"1 K"}'
	for was, sets in {
		'[${third}, ${other}]':               ['[${reading}, ${other}]', '[${reading}]']
		'[\n    ${third},\n    ${other},\n]': ['[\n    ${reading},\n    ${other},\n]',
			'[\n    ${reading},\n]']
		'[${third}]':                         ['[\n    ${reading},\n    ${other},\n]', '[${reading}]']
	} {
		table := fn [base] (readings string) string {
			return '${base}\n[reconcile.noon]\nreadings = ${readings}\nvary = [{ key = "unit.cooler.outlet_T" }]\n'
		}
		for k, list in [both, both.all_before(',{')] {
			mut f := forms_of('reference.toml', table(was), 'SI')
			f.edit('[{"op":"set","key":["reconcile","noon","readings"],"value":[${list}]}]')!
			assert f.text == table(sets[k])
		}
	}
	// One of anything but tables goes along its line.
	mut f := forms_of('reference.toml', base.replace('names = ["methane", ', 'names = [\n    "methane",\n    '), 'SI')
	f.edit('[{"op":"set","key":["components","names"],"value":["methane","ethane","propane","n-butane","n-pentane"]}]')!
	assert f.text == base
}

// Compounds a row to each stay so, wherever one is moved to or put, and so do
// those along one line.
fn test_compounds_stay_as_they_are_listed() {
	base := sheet_text('reference.toml').replace('\r\n', '\n')
	listed := base.find_between('names = [', ']').split(', ')
	assert listed.len == 5
	for by_row in [true, false] {
		with := fn [base, listed, by_row] (names []string) string {
			list := if by_row { '\n    ' + names.join(',\n    ') + ',\n' } else { names.join(', ') }
			return base.replace('names = [' + listed.join(', ') + ']', 'names = [' + list + ']')
		}
		for op, want in {
			'"move":"n-pentane","to":0': [4, 0, 1, 2, 3]
			'"move":"methane","to":2':   [1, 2, 0, 3, 4]
			'"move":"methane","to":4':   [1, 2, 3, 4, 0]
		} {
			mut f := forms_of('reference.toml', with(listed), 'SI')
			f.edit('[{"op":"compound",${op}}]')!
			assert f.text == with(want.map(listed[it])), op
		}
		mut f := forms_of('reference.toml', with(listed), 'SI')
		f.edit('[{"op":"compound","add":"nitrogen","at":1}]')!
		mut six := listed.clone()
		six.insert(1, '"nitrogen"')
		assert f.text == with(six)
	}
}

// A row put in a list that has one to each keeps what's said beside each, with a comma
// after the last or none, and with its bracket on a line of its own or not.
fn test_a_row_put_among_rows() {
	base := sheet_text('reference.toml').replace('\r\n', '\n').replace('format = 1', 'format = 10')
	gas, more := '{ of = "gas.F", value = "60 mol/s", error = "1 mol/s" }', '{ of = "gas.T", value = "230 K", error = "1 K" }'
	added := '{ of = "gas.P", value = "30 bar", error = "1 bar" }'
	for was, want in {
		'[\n\t${gas}, # the meter\n\t${more}, # the probe\n]': '[\n\t${gas}, # the meter\n\t${more}, # the probe\n\t${added},\n]'
		'[\n  ${gas},\n  ${more} # the probe\n]':              '[\n  ${gas},\n  ${more}, # the probe\n  ${added}\n]'
		'[\n  ${gas},\n  ${more}]':                            '[\n  ${gas},\n  ${more},\n  ${added}]'
		'[${gas},\n  ${more}]':                                '[${gas},\n  ${more}, ${added}]'
		'[${gas}, ${more}]':                                   '[${gas}, ${more}, ${added}]'
	} {
		table := fn [base] (readings string) string {
			return '${base}\n[reconcile.noon]\nreadings = ${readings}\nvary = [{ key = "unit.cooler.outlet_T" }]\n'
		}
		mut f := forms_of('reference.toml', table(was), 'SI')
		f.edit('[{"op":"set","key":["reconcile","noon","readings",2],"value":{"of":"gas.P","value":"30 bar","error":"1 bar"}}]')!
		assert f.text == table(want)
	}
}
