module service

import components
import flowsheet
import json2
import os

// Closed loops (M16 step 7) in the application's service: what's still to do of one, its
// [loop] through edits on the diagram, and what the forms ask of it.

fn loop_session() (&Server, &Recorder) {
	mut rec := &Recorder{}
	mut s := new_server(mut rec,
		db: components.open(components.data_root(), []string{}) or { panic(err) }
	)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}')
	return s, rec
}

fn loop_file(name string) string {
	return os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', '${name}.toml')) or {
		panic(err)
	}
}

// Opened is a document the test edits, each request's edits put in its text.
struct Opened {
	uri string
mut:
	text    string
	version int = 1
}

fn open_loop(mut s Server, text string) Opened {
	uri := 'file:///loops.toml'
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"${uri}","version":1,"text":${str_json(text)}}}}')
	return Opened{
		uri:  uri
		text: text
	}
}

fn change(mut s Server, mut d Opened, request string) !Edited {
	list := json2.decode[json2.Any](request)! as []json2.Any
	got := s.edit(d.uri, list)!
	d.text = apply_edits(d.text, got.edits)
	d.version++
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"${d.uri}","version":${d.version}},"contentChanges":[{"text":${str_json(d.text)}}]}}')
	return got
}

// asked is a request's result.
fn asked(mut s Server, rec &Recorder, method string, params string) map[string]json2.Any {
	s.handle('{"jsonrpc":"2.0","id":7,"method":"${method}","params":{"textDocument":{"uri":"file:///loops.toml"}${params}}}')
	last := json2.decode[json2.Any](rec.messages.last()) or { panic(err) }
	return (last.as_map()['result'] or { panic(rec.messages.last()) }).as_map()
}

fn table_text(text string, header string) string {
	return '[${header}]\n' + text.all_after('[${header}]\n').all_before('\n[')
}

fn findings(mut s Server, d Opened) []Diagnostic {
	st := s.state(d.uri) or { panic('not open') }
	return st.checked.diagnostics
}

fn test_a_loop_nobody_filled_is_still_to_do() {
	text := loop_file('fridge')
	empty := text.replace(table_text(text, 'loop.refrigerant'), '').replace('format = 11', 'format = 9')
	mut s, rec := loop_session()
	mut d := open_loop(mut s, empty)
	found := findings(mut s, d)
	assert found.len == 1, '${found}'
	f := found[0]
	assert f.code == unfinished && f.severity == .information
	assert f.message == 'nothing feeds the loop of valve, evaporator, compressor, condenser, so nothing says what goes round it: a [loop] at one of its streams does'
	assert d.text[f.start..f.end] == 'valve'
	round := '"units":["valve","evaporator","compressor","condenser"],"streams":["cold","vapour","hot","liquid"]'
	assert flowsheet_json(s.state(d.uri)?.loaded?).contains('"loops":[{"name":"","stream":"",${round}}]')
	// Filled from its form: the file moves to the format that reads it, and says so.
	got := change(mut s, mut d, '[{"op":"add","table":["loop","refrigerant"],"values":{"stream":"liquid","flow":"1 mol/s","mole_fractions":{"propane":1}}}]')!
	assert got.notes == ['format 9 moved to 11, since a closed loop needs format 11'], '${got.notes}'
	assert findings(mut s, d).len == 0
	assert d.text.index('[loop.refrigerant]')? < d.text.index('[unit.valve]')?
	assert flowsheet_json(s.state(d.uri)?.loaded?).contains('"loops":[{"name":"refrigerant","stream":"liquid","units":["valve","evaporator","compressor","condenser"],"streams":["cold","vapour","hot","liquid"]}]')
	// What the forms ask: its flow varies, its one fraction can't, and its first guess isn't there.
	inputs := asked(mut s, rec, 'reflux/inputs', '')
	loops := inputs['loops']!.as_array()
	assert loops.len == 1 && loops[0].as_map()['name']!.str() == 'refrigerant'
	items := loops[0].as_map()['inputs']!.as_array().map(it.as_map())
	assert items.map(it['key']!.str()) == ['loop.refrigerant.mole_fractions.propane',
		'loop.refrigerant.flow']
		|| items.map(it['key']!.str()) == ['loop.refrigerant.flow',
			'loop.refrigerant.mole_fractions.propane'], '${items}'
	for x in items {
		assert (x['why']!.str() == '') == (x['path']!.str() == 'flow'), '${x}'
	}
	assert !inputs['units']!.as_array().any(it.as_map()['name']!.str() == 'refrigerant')
}

fn test_names_follow_a_loop() {
	mut s, rec := loop_session()
	mut d := open_loop(mut s, loop_file('fridge') +
		'\n[spec.size]\nvary = "loop.refrigerant.flow"\nbetween = ["0.1 mol/s", "5 mol/s"]\nuntil = "evaporator.duty = 10 kW"\n')
	change(mut s, mut d, '[{"op":"rename","kind":"loop","from":"refrigerant","to":"propane"}]')!
	assert d.text.contains('[loop.propane]') && d.text.contains('vary = "loop.propane.flow"')
	change(mut s, mut d, '[{"op":"rename","kind":"stream","from":"liquid","to":"condensed"}]')!
	assert d.text.contains('stream = "condensed"') && !d.text.contains('"liquid"')
	change(mut s, mut d, '[{"op":"input","key":"loop.propane.flow","value":0.5}]')!
	assert d.text.contains('flow = "0.5 mol/s"'), d.text
	assert flowsheet.load_text(d.text)!.sheet.loops[0].total() == 0.5
	if _ := change(mut s, mut d, '[{"op":"rename","kind":"loop","from":"propan","to":"x"}]') {
		assert false
	} else {
		assert err.msg().contains("there's no closed loop propan"), err.msg()
	}
	line := d.text.all_before('[loop.propane]').count('\n')
	shown := asked(mut s, rec, 'textDocument/hover', ',"position":{"line":${line},"character":8}')
	assert shown['contents']!.as_map()['value']!.str() == '**closed loop propane**\n\nround valve, evaporator, compressor, condenser, known at condensed'
	st := s.state(d.uri)?
	mut listed := []string{}
	for section in outline(d.text, st) {
		listed << section.children.map('${section.name}: ${it.name}')
	}
	assert listed.any(it == 'Flowsheet: propane' || it == 'Flowsheet: loop propane'), '${listed}'
}

// A unit taken out of a loop leaves what goes round it known, at the next of its streams.
fn test_a_loop_is_known_elsewhere_when_its_stream_goes() {
	text := loop_file('fridge').replace('mole_fractions = { propane = 1 }', 'mole_fractions = { propane = 1 }\nT = "300 K"\nP = "12 bar"')
	mut s, _ := loop_session()
	mut d := open_loop(mut s, text)
	// As the diagram's Delete does: the condenser, and its inlet's end of the valve.
	got := change(mut s, mut d, '[{"op":"remove","key":["unit","condenser"]},{"op":"connect","unit":"valve","port":"in","stream":""}]')!
	assert got.notes == ['closed loop refrigerant is known by cold now, since liquid went'], '${got.notes}'
	assert table_text(d.text, 'loop.refrigerant') == '[loop.refrigerant]\nstream = "cold"\nflow = "1 mol/s"\nmole_fractions = { propane = 1 }\n'
	// Another condenser put in, and the loop closed again.
	change(mut s, mut d, '[{"op":"add","table":["unit","cooler"],"values":{"type":"heater","in":"hot","out":"new","outlet_T":"30 degC"}},{"op":"connect","unit":"valve","port":"in","stream":"new"}]')!
	assert findings(mut s, d).len == 0
	assert flowsheet.load_text(d.text)!.solve()!.loops[0].stream == 'cold'
	// The outlet that makes its stream makes another: the loop's follows.
	again := change(mut s, mut d, '[{"op":"connect","unit":"valve","port":"out","stream":"chilled"},{"op":"connect","unit":"evaporator","port":"in","stream":"chilled"}]')!
	assert again.notes == [] && d.text.contains('stream = "chilled"'), '${again.notes}'
	// Every unit gone, so does it.
	all := ['valve', 'evaporator', 'compressor', 'cooler'].map('{"op":"remove","key":["unit","${it}"]}')
	last := change(mut s, mut d, '[${all.join(',')}]')!
	assert last.notes == ['closed loop refrigerant went with its streams'] && !d.text.contains('\n[loop'), '${last.notes}'
}

fn test_two_loops_are_kept_apart() {
	mut s, _ := loop_session()
	mut d := open_loop(mut s, loop_file('cascade'))
	l := s.state(d.uri)?.loaded?
	assert l.sheet.nets()!.map(it.streams.len) == [4, 4]
	got := change(mut s, mut d, '[{"op":"remove","key":["unit","condenser"]},{"op":"connect","unit":"high valve","port":"in","stream":""}]')!
	assert got.notes == ['closed loop high is known by propane cold now, since propane liquid went'], '${got.notes}'
	assert d.text.contains('[loop.low]\nstream = "ethane liquid"')
	if _ := change(mut s, mut d, '[{"op":"set","key":["loop","low","stream"],"value":"nowhere"}]') {
		assert false
	} else {
		assert err.msg().contains('there is no stream nowhere'), err.msg()
	}
}

fn test_a_loops_keys_are_offered() {
	mut s, _ := loop_session()
	text := loop_file('fridge').replace('mole_fractions = { propane = 1 }\n\n[unit.valve]', '\n\n[unit.valve]')
	d := open_loop(mut s, text)
	at := text.index('\n\n[unit.valve]')?
	offered := s.complete(d.uri, at).map(it.label)
	assert offered.contains('mole_fractions') && offered.contains('T') && offered.contains('P'), '${offered}'
	assert !offered.contains('stream') && !offered.contains('H') && !offered.contains('vapour_fraction'), '${offered}'
	stream := text.index('"liquid"')? + 1
	names := s.complete(d.uri, stream).map(it.label)
	assert names.contains('cold') && names.contains('hot'), '${names}'
}

// A loop that's open already, a unit of it gone, is still known at a stream that's there:
// the next on, or where there's none after it, the nearest before.
fn test_an_open_loop_is_taken_apart() {
	mut s, rec := loop_session()
	mut d := open_loop(mut s, loop_file('fridge'))
	assert asked(mut s, rec, 'reflux/flowsheet', '')['loops']!.as_array().len == 1
	mut notes := []string{}
	for request in [
		'[{"op":"remove","key":["unit","condenser"]},{"op":"connect","unit":"valve","port":"in","stream":""}]',
		'[{"op":"remove","key":["unit","valve"]},{"op":"connect","unit":"evaporator","port":"in","stream":""}]',
		'[{"op":"remove","key":["unit","evaporator"]},{"op":"connect","unit":"compressor","port":"in","stream":""}]',
	] {
		notes << change(mut s, mut d, request)!.notes
		assert asked(mut s, rec, 'reflux/flowsheet', '')['loops']!.as_array().len == 0
	}
	assert notes == ['closed loop refrigerant is known by cold now, since liquid went',
		'closed loop refrigerant is known by vapour now, since cold went',
		'closed loop refrigerant is known by hot now, since vapour went'], '${notes}'
	// The other way: known at what's left at its end.
	d = open_loop(mut s, loop_file('fridge').replace('stream = "liquid"', 'stream = "hot"'))
	change(mut s, mut d, '[{"op":"remove","key":["unit","condenser"]},{"op":"connect","unit":"valve","port":"in","stream":""}]')!
	last := change(mut s, mut d, '[{"op":"remove","key":["unit","compressor"]}]')!
	assert last.notes == ['closed loop refrigerant is known by vapour now, since hot went'], '${last.notes}'
}

// The propane through a chiller's one side, never the gas on its other; its stream's
// outlet found by its own port; and a table that the same edit takes out, or an outlet
// that it only lets go of.
fn test_a_loop_through_an_exchanger_keeps_to_its_side() {
	mut s, _ := loop_session()
	mut d := open_loop(mut s, loop_file('chiller').replace('stream = "liquid"', 'stream = "cold"'))
	got := change(mut s, mut d, '[{"op":"remove","key":["unit","valve"]},{"op":"connect","unit":"chiller","port":"cold_in","stream":""}]')!
	assert got.notes == ['closed loop refrigerant is known by suction now, since cold went'], '${got.notes}'
	renamed := change(mut s, mut d, '[{"op":"connect","unit":"chiller","port":"cold_out","stream":"warm"},{"op":"connect","unit":"compressor","port":"in","stream":"warm"}]')!
	assert renamed.notes == [] && d.text.contains('stream = "warm"'), '${renamed.notes}'
	let_go := change(mut s, mut d, '[{"op":"connect","unit":"chiller","port":"cold_out","stream":""},{"op":"connect","unit":"compressor","port":"in","stream":""}]')!
	assert let_go.notes == ['closed loop refrigerant is known by hot now, since warm went'], '${let_go.notes}'
	both := change(mut s, mut d, '[{"op":"remove","key":["loop","refrigerant"]},{"op":"remove","key":["unit","compressor"]},{"op":"connect","unit":"condenser","port":"in","stream":""}]')!
	assert both.notes == [] && !d.text.contains('\n[loop'), '${both.notes}'
}

// A compound taken out goes from what goes round, the rest scaled to 1, as from a feed's
// fractions; and one that goes round alone is refused with what to do about it.
fn test_a_compound_goes_from_a_loop() {
	mut s, _ := loop_session()
	mixture := loop_file('fridge').replace('names = ["propane"]', 'names = ["propane", "n-butane"]').replace('mole_fractions = { propane = 1 }',
		'mole_fractions = { propane = 0.8, "n-butane" = 0.2 }')
	mut d := open_loop(mut s, mixture)
	got := change(mut s, mut d, '[{"op":"compound","remove":"n-butane","uses":true}]')!
	assert d.text.contains('mole_fractions = { propane = 1 }'), d.text
	assert got.notes == ['loop.refrigerant.mole_fractions scaled by 1/0.8 to sum to 1 without n-butane'], '${got.notes}'
	mut other, _ := loop_session()
	mut c := open_loop(mut other, loop_file('cascade'))
	if _ := change(mut other, mut c, '[{"op":"compound","remove":"ethane","uses":true}]') {
		assert false, 'taken out of the loop it goes round alone'
	} else {
		assert err.msg().contains('loop.low.mole_fractions is ethane alone: take it out, or give it another compound, first'), err.msg()
	}
}
