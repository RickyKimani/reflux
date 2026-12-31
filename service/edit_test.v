module service

import columns
import components
import json2
import math
import os
import rand
import reactors
import flowsheet
import toml
import toml.ast
import quantity

// reflux/edit (M14 step 4, criterion 3): every kind of edit on every golden
// flowsheet, applied and reloaded, gives the model it meant; every byte
// outside the edits is the file's; undo gives the file back byte for byte.

const sheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')

fn session() (&Server, &Recorder) {
	mut rec := &Recorder{}
	mut s := new_server(mut rec,
		makers: all_makers()
		db:     components.open(components.data_root(), []string{}) or { panic(err) }
	)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}')
	return s, rec
}

fn all_makers() map[string]flowsheet.Maker {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	return makers
}

fn uri_of(name string) string {
	return 'file:///' + os.join_path(sheets, name).replace('\\', '/').trim_left('/')
}

fn opened(mut s Server, name string, text string) string {
	uri := uri_of(name)
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":${str_json(uri)},"version":1,"text":${str_json(text)}}}}')
	return uri
}

fn file(name string) string {
	return os.read_file(os.join_path(sheets, name)) or { panic(err) }
}

fn ops(text string) []json2.Any {
	v := json2.decode[json2.Any](text) or { panic('${err}: ${text}') }
	return v as []json2.Any
}

fn load(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, dir: sheets, makers: all_makers())
}

// Doc is an open document the test edits, as the application does: each
// request's edits applied, its undo checked, the text sent back.
struct Doc {
	uri string
mut:
	text    string
	version int = 1
}

fn open_doc(mut s Server, name string, text string) Doc {
	return Doc{
		uri:  opened(mut s, name, text)
		text: text
	}
}

// step makes a request's operations, checks its edits keep every other byte
// and undo, and sends the new text.
fn step(mut s Server, mut d Doc, request string) !Edited {
	got := s.edit(d.uri, ops(request))!
	assert are_apart(got.edits, d.text.len), request
	after := apply_edits(d.text, got.edits)
	assert apply_edits(after, undo_edits(d.text, got.edits)) == d.text, request
	kept_outside(d.text, after, got.edits)
	d.text = after
	d.version++
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(d.uri)},"version":${d.version}},"contentChanges":[{"text":${str_json(after)}}]}}')
	return got
}

// are_apart is whether edits are sorted, apart and inside the text.
fn are_apart(edits []TextEdit, n int) bool {
	mut at := 0
	for e in edits {
		if e.start < at || e.end < e.start || e.end > n {
			return false
		}
		at = e.end
	}
	return true
}

// kept_outside: each of the file's spans that no edit touches is in the new
// text, at its place shifted by the edits before it.
fn kept_outside(before string, after string, edits []TextEdit) {
	spans := scan(before) or { return }
	for sp in spans {
		mut shift := 0
		mut touched := false
		for e in edits {
			if e.end <= sp.start && !(e.start == e.end && e.start == sp.start) {
				shift += e.text.len - (e.end - e.start)
			} else if e.start < sp.end {
				touched = true
			}
		}
		if !touched {
			assert after[sp.start + shift..sp.end + shift] == before[sp.start..sp.end]
		}
	}
}

// flat is a parsed file's every value, by its path, but format and
// [diagram], which the edits on the diagram move.
fn flat(root map[string]ast.Value) map[string]string {
	mut out := map[string]string{}
	for k, v in root {
		if k !in ['format', 'diagram'] {
			flatten(v, k, mut out)
		}
	}
	return out
}

fn flatten(v ast.Value, path string, mut out map[string]string) {
	match v {
		map[string]ast.Value {
			for k, x in v {
				flatten(x, '${path}.${k}', mut out)
			}
		}
		[]ast.Value {
			for i, x in v {
				flatten(x, '${path}[${i}]', mut out)
			}
		}
		ast.Quoted {
			out[path] = '"${v.text}"'
		}
		ast.Number {
			out[path] = v.text
		}
		ast.Bool {
			out[path] = v.text
		}
		else {
			out[path] = v.str()
		}
	}
}

// differ is what two flat files have apart, for a failure's message.
fn differ(a map[string]string, b map[string]string) string {
	mut out := []string{}
	for k, v in a {
		if b[k] or { '(none)' } != v {
			out << '${k}: ${v} against ${b[k] or { '(none)' }}'
		}
	}
	for k, v in b {
		if k !in a {
			out << '${k}: (none) against ${v}'
		}
	}
	return out.join('; ')
}

fn without(m map[string]string, prefix string) map[string]string {
	mut out := map[string]string{}
	for k, v in m {
		if !k.starts_with(prefix) {
			out[k] = v
		}
	}
	return out
}

fn renamed(m map[string]string, from string, to string) map[string]string {
	mut out := map[string]string{}
	for k, v in m {
		out[k.replace(from, to)] = v.replace(from, to)
	}
	return out
}

// as_json is a TOML value as JSON, a whole number as a double.
fn as_json(a toml.Any) string {
	return match a {
		string { str_json(a) }
		bool { a.str() }
		f64 { json2.encode(a) }
		i64 { json2.encode(f64(a)) }
		int { json2.encode(f64(a)) }
		[]toml.Any { '[' + a.map(as_json(it)).join(',') + ']' }
		map[string]toml.Any {
			'{' + a.keys().map(str_json(it) + ':' + as_json(a[it] or { toml.Null{} })).join(',') + '}'
		}
		else { a.to_toml() }
	}
}

fn goldens() []string {
	mut out := []string{}
	golden := os.join_path(sheets, 'golden')
	for sub in ['', 'columns', 'reactors'] {
		for f in os.ls(os.join_path(golden, sub)) or { [] } {
			if f.ends_with('.json') {
				out << f.all_before_last('.json') + '.toml'
			}
		}
	}
	out.sort()
	return out
}

fn test_fold_keeps_edits_on_the_original() {
	// Random edits made one after another on the text as it is: the folded
	// edits on the original give the same text, sorted and apart, and their
	// undo gives the original.
	rand.seed([u32(7), 11])
	for _ in 0 .. 400 {
		original := rand.string_from_set('abc\n=[] ', rand.intn(40) or { 0 })
		mut e := Editing{
			original: original
			text:     original
		}
		for _ in 0 .. rand.intn(6) or { 0 } + 1 {
			n := rand.intn(3) or { 0 } + 1
			mut edits := []TextEdit{}
			mut at := 0
			for _ in 0 .. n {
				if at > e.text.len {
					break
				}
				a := at + rand.intn(e.text.len - at + 1) or { 0 }
				b := a + rand.intn(e.text.len - a + 1) or { 0 } / 2
				edits << TextEdit{a, b, rand.string_from_set('XYZ', rand.intn(4) or { 0 })}
				at = b + 1
			}
			e.change(edits)
			assert are_apart(e.done, original.len)
			assert apply_edits(original, e.done) == e.text
		}
		assert apply_edits(e.text, undo_edits(original, e.done)) == original
	}
}

fn test_values_are_written_as_toml_reads_them() {
	// A control character with no escape of its own, by its number.
	assert toml_value(json2.Any('a\x01b\x1f\x7f'))! == r'"a\u0001b\u001f\u007f"'
	assert toml_value(json2.Any('a\tb'))! == '"a\\tb"'
	cases := ['"300 K"', '0.7', '24', '-3', '1e-20', 'true', '[24, 10]', '[[30, 10], [30, 14]]',
		'{"a":"methane","b":"ethane","k":0.01}', '"tab\\there \\"q\\" back\\\\slash é"']
	for c in cases {
		v := json2.decode[json2.Any](c)!
		t := toml_value(v)!
		parsed := toml.parse_text('x = ${t}')!
		// Back to JSON, the same value.
		back := json2.decode[json2.Any](as_json(parsed.value('x')))!
		assert back.json_str() == v.json_str(), c
	}
	assert toml_key('outlet_T') == 'outlet_T'
	assert toml_key('let down') == '"let down"'
	assert toml_key('n-butane') == 'n-butane'
	assert toml_number(1.0 / 3.0)! == '0.3333333333333333'
	if _ := toml_number(math.inf(1)) {
		assert false
	}
	assert name_problem('let down') == ''
	assert name_problem(' x') != ''
	assert name_problem('a.b') != ''
	assert name_problem("it's") != ''
	assert expression_name('cooler', `"`) == 'cooler'
	assert expression_name('let down', `"`) == "'let down'"
	assert expression_name('let down', `'`) == '"let down"'
}

fn test_the_diagram_is_read_written_and_refused_with_why() {
	text := file('reference.toml').replace('format = 1', 'format = 9') +
		'\n[diagram.unit.cooler]\nat = [24, 10]\nflip = "both"\n\n[diagram.stream.feed]\nat = [2, 10]\nbends = [[5, 10], [5, 12]]\n\n[diagram.stream.cold]\nbends = []\n'
	l := load(text)!
	assert l.diagram.units['cooler'] == flowsheet.UnitDrawing{flowsheet.Cell{24, 10}, flowsheet.Flip{true, true}}
	assert l.diagram.streams['feed'].bends == [flowsheet.Cell{5, 10}, flowsheet.Cell{5, 12}]
	at := l.diagram.streams['feed'].at or { panic('no at') }
	assert at == flowsheet.Cell{2, 10}
	assert l.diagram.streams['cold'].bends.len == 0
	// Written again, it reads the same.
	again := load(l.write())!
	assert again.diagram == l.diagram
	assert l.write().contains('[diagram.unit.cooler]\nat = [24, 10]\nflip = "both"\n')
	// Each flip, written in the file and read as it says.
	for w in flowsheet.flips {
		f := load(text.replace('flip = "both"', 'flip = "${w}"'))!.diagram.units['cooler'].flip
		assert f == flowsheet.flip_of(w) && f.word() == w
	}
	assert flowsheet.Flip{}.word() == 'none' && flowsheet.flip_of('none') == flowsheet.Flip{}
	assert flowsheet.flip_of('horizontal') == flowsheet.Flip{true, false}
	assert flowsheet.flip_of('vertical') == flowsheet.Flip{false, true}
	// Refused, with why.
	for bad, why in {
		'[diagram.unit.coller]\nat = [1, 2]\n':                    'no unit coller (did you mean cooler?)'
		'[diagram.unit.cooler]\nat = [1.5, 2]\n':                  'it should be a cell'
		'[diagram.unit.cooler]\nat = [1, 2, 3]\n':                 'it should be a cell'
		'[diagram.unit.cooler]\nat = [1, 1e9]\n':                  'within 100000 of 0'
		'[diagram.unit.cooler]\nat = [1, 200000]\n':               'within 100000 of 0'
		'[diagram.unit.cooler]\nflip = "both"\n':                  'at is missing'
		'[diagram.unit.cooler]\nat = [1, 2]\nflip = true\n':       'it should be a string'
		'[diagram.unit.cooler]\nat = [1, 2]\nflip = "up"\n':       'a flip is "horizontal", "vertical" or "both"'
		'[diagram.unit.cooler]\nat = [1, 2]\nflip = "verticle"\n': 'did you mean vertical'
		'[diagram.unit.cooler]\nat = [1, 2]\nflp = true\n':        'no key flp here'
		'[diagram.stream.cold]\nat = [1, 2]\n':                    'runs between two units'
		'[diagram.stream.cold]\nbends = [[1, 2], 3]\n':            'its cell 2 should be'
		'[diagram.stream.colt]\nbends = []\n':                     'no stream colt'
		'[diagram.block.cooler]\nat = [1, 2]\n':                   'no key block here'
	} {
		bad_text := file('reference.toml').replace('format = 1', 'format = 9') + '\n' + bad
		load(bad_text) or {
			assert err.msg().contains(why), '${bad}: ${err.msg()}'
			continue
		}
		assert false, bad
	}
	// A product's end is free: `gas` leaves the drum and goes nowhere.
	_ := load(file('reference.toml').replace('format = 1', 'format = 9') +
		'\n[diagram.stream.gas]\nat = [40, 2]\n')!
	// Format 8 doesn't have it, nor any before.
	for f in ['format = 1', 'format = 8'] {
		load(file('reference.toml').replace('format = 1', f) + '\n[diagram.unit.cooler]\nat = [1, 2]\n') or {
			assert err.msg().contains('[diagram] needs format 9'), err.msg()
			continue
		}
		assert false, f
	}
}

// The text's own structure, apart from any file: what each edit writes
// where a golden flowsheet has no such place.
fn test_edits_where_the_goldens_have_no_such_place() {
	// An item into an empty inline table, spaced as TOML writes one, and
	// into an empty array, not.
	t := 'x = {}\ny = []\n'
	mut e := Editing{
		original: t
		text:     t
	}
	e.set_text(names_parts('x', 'a'), '1')!
	assert e.text.starts_with('x = { a = 1 }\n'), e.text
	mut e2 := Editing{
		original: t
		text:     t
	}
	e2.set_text([Part{'y', -1}, Part{'', 0}], '2')!
	assert e2.text == 'x = {}\ny = [2]\n', e2.text
	// A new array table goes after the last of its own, not after the
	// last of its parent's.
	m := '[model]\nequation = "PR"\n\n[[model.pairs]]\na = 1\n\n[model.cold]\nequation = "SRK"\n\n[unit.a]\ntype = "pump"\n'
	at := table_place(m, scan(m)!, names_parts('model', 'pairs'), true)
	assert at > m.index('a = 1') or { 0 } && at <= m.index('[model.cold]') or { 0 }, '${at}'
	// A table taken out goes with its sub-tables.
	r := '[a]\nx = 1\n\n[a.b]\ny = 2\n\n[[a.c]]\nz = 3\n\n[d]\nw = 4\n'
	mut e3 := Editing{
		original: r
		text:     r
	}
	assert e3.remove_key('a')!
	assert e3.text == '[d]\nw = 4\n', e3.text
}

fn test_edits_that_reach_past_one_table() {
	mut s, _ := session()
	// An estimate, in a file with none, goes after the feeds, before the
	// units (write()'s order).
	mut d := open_doc(mut s, 'reference.toml', file('reference.toml'))
	step(mut s, mut d, '[{"op":"add","table":["estimate","recycle"],"values":{"T":"230 K","P":"30 bar","flow":"10 mol/s","mole_fractions":{"methane":0.7,"ethane":0.1,"propane":0.08,"n-butane":0.07,"n-pentane":0.05}}}]')!
	assert d.text.contains('n-pentane = 0.05 }\n\n[estimate.recycle]\nT = "230 K"'), d.text
	assert d.text.contains('n-pentane = 0.05 }\n\n[unit.mixer]')
	// A feed taken out takes its stream's drawing.
	step(mut s, mut d, '[{"op":"add","table":["feed","extra"],"values":{"T":"300 K","P":"2 bar","flow":"1 mol/s","mole_fractions":{"methane":1}}},{"op":"add","table":["unit","warmer"],"values":{"type":"heater","in":"extra","out":"warm extra","outlet_T":"310 K"}},{"op":"move","stream":"extra","at":[1,1]},{"op":"move","unit":"warmer","at":[3,1]}]')!
	assert d.text.contains('[diagram.stream.extra]')
	step(mut s, mut d, '[{"op":"remove","key":["unit","warmer"]},{"op":"remove","key":["feed","extra"]}]')!
	assert !d.text.contains('extra') && !d.text.contains('warmer'), d.text
	// A unit renamed to two words: its header quoted, its references too.
	step(mut s, mut d, '[{"op":"rename","kind":"unit","from":"cooler","to":"two words"}]')!
	assert d.text.contains('[unit."two words"]')
	assert load(d.text)!.sheet.units.any(it.unit.name == 'two words')
	// A compound removed takes a [[model.pairs]] table naming it.
	mut p := open_doc(mut s, 'decanter.toml', file('decanter.toml'))
	step(mut s, mut p, '[{"op":"pair","list":"pairs","a":"water","b":"methanol","values":{"tau_ab":"3317.08 J/mol / (R*T)","tau_ba":"-790.97 J/mol / (R*T)","alpha":"0.3"}}]')!
	assert p.text.contains('[[model.pairs]]')
	step(mut s, mut p, '[{"op":"compound","remove":"methanol","uses":true}]')!
	assert !p.text.contains('[[model.pairs]]') && !p.text.all_after('format = 4').contains('methanol'), p.text
}

// listed_in is the components as the file lists them: a distillation curve once, by its
// own name, where Loaded.names has each of its cuts.
fn listed_in(flat_file map[string]string) []string {
	mut out := []string{}
	for {
		name := flat_file['components.names[${out.len}]'] or { break }
		out << name.trim('"')
	}
	return out
}

// components_of are the components a listed name stands for.
fn components_of(name string, listed []string, names []string) []string {
	return names.filter(it == name || (it !in listed && it.starts_with('${name}_')))
}

fn test_every_kind_of_edit_on_every_golden_flowsheet() {
	// REFLUX_EDIT_QUICK=1 skips this loop (about a minute and a half) for
	// the planted mistakes' first pass; a mistake the rest miss runs it.
	if os.getenv('REFLUX_EDIT_QUICK') != '' {
		return
	}
	mut s, _ := session()
	mut refused := []string{}
	mut kinds := 0
	for name in goldens() {
		original := file(name)
		base := load(original) or { panic('${name}: ${err}') }
		mut d := open_doc(mut s, name, original)
		mut flat0 := flat(base.root)
		unit := base.sheet.units[0].unit.name
		// Move a block, flip it, bend a stream, place a feed's start, each
		// on the diagram alone.
		outlet := base.sheet.units[0].outlets[0]
		// A closed loop alone has no feed to place.
		feeds := base.sheet.feeds.map(it.name)
		mut requests := [
			'[{"op":"move","unit":${str_json(unit)},"at":[3,4]}]',
			'[{"op":"flip","unit":${str_json(unit)},"flip":"vertical"}]',
			'[{"op":"bends","stream":${str_json(outlet)},"bends":[[5,4],[5,9]]}]',
		]
		if feeds.len > 0 {
			requests << '[{"op":"move","stream":${str_json(feeds[0])},"at":[0,4]}]'
		}
		drawn_in := (base.root['format'] or { ast.Null{} }).str().int()
		for request in requests {
			got := step(mut s, mut d, request) or { panic('${name}: ${request}: ${err}') }
			l := load(d.text)!
			assert flat(l.root) == flat0, '${name}: ${request}'
			if drawn_in < 9 {
				assert got.notes.any(it.contains('moved to 9')) || l.root['format'] or {
					ast.Null{}
				}.str() == '9'
			}
		}
		l := load(d.text)!
		assert l.diagram.units[unit] == flowsheet.UnitDrawing{flowsheet.Cell{3, 4}, flowsheet.Flip{false, true}}
		assert l.diagram.streams[outlet].bends == [flowsheet.Cell{5, 4}, flowsheet.Cell{5, 9}]
		if feeds.len > 0 {
			assert l.diagram.streams[feeds[0]].at or { flowsheet.Cell{} } == flowsheet.Cell{0, 4}
		}
		kinds = 4
		// Unflipped and unbent, the drawing has only what's asked.
		step(mut s, mut d, '[{"op":"flip","unit":${str_json(unit)},"flip":"none"},{"op":"bends","stream":${str_json(outlet)},"bends":[]}]')!
		l2 := load(d.text)!
		assert l2.diagram.units[unit].flip == flowsheet.Flip{} && outlet !in l2.diagram.streams
		kinds++
		// Set a value, in another unit: a unit's first quantity, a quarter more.
		mut input := flowsheet.Input{}
		for x in base.inputs() {
			// Not a fraction: a quarter more may pass 1, which is refused.
			if x.table == 'unit' && x.value != 0 && !x.path.contains('[') && x.named != none
				&& x.named or { quantity.Dimension.fraction } != .fraction {
				input = x
				break
			}
		}
		if input.key != '' {
			named := input.named or { panic('') }
			v := input.value * 1.25
			value := '${toml_number(v)!} ${display_unit(si_set, named)}'
			step(mut s, mut d, '[{"op":"set","key":["unit",${str_json(input.name)},${str_json(input.path)}],"value":${str_json(value)}}]') or {
				panic('${name}: ${input.key}: ${err}')
			}
			l3 := load(d.text)!
			got := l3.input(input.key)!
			assert got.value == v, '${name}: ${input.key} ${got.value} ${v}'
			assert without(flat(l3.root), input.key) == without(flat0, input.key)
			flat0 = flat(l3.root)
		} else {
			refused << '${name}: set: no unit quantity'
		}
		kinds++
		// Rename the first unit, and the first unit's first outlet (with a
		// space, so it's quoted where it must be).
		step(mut s, mut d, '[{"op":"rename","kind":"unit","from":${str_json(unit)},"to":"renamed"}]') or {
			panic('${name}: rename unit: ${err}')
		}
		l4 := load(d.text)!
		assert l4.sheet.units[0].unit.name == 'renamed'
		assert l4.sheet.units.len == base.sheet.units.len
		assert l4.types == base.types
		step(mut s, mut d, '[{"op":"rename","kind":"stream","from":${str_json(outlet)},"to":"new name"}]') or {
			panic('${name}: rename stream: ${err}')
		}
		l5 := load(d.text)!
		assert l5.sheet.units[0].outlets[0] == 'new name'
		for k, u in l5.sheet.units {
			assert u.inlets == base.sheet.units[k].inlets.map(if it == outlet {
				'new name'
			} else {
				it
			})
		}
		// Back, by renaming again: the model is the file's.
		step(mut s, mut d, '[{"op":"rename","kind":"stream","from":"new name","to":${str_json(outlet)}},{"op":"rename","kind":"unit","from":"renamed","to":${str_json(unit)}}]')!
		back := flat(load(d.text)!.root)
		assert back == flat0, '${name}: ${differ(back, flat0)}'
		kinds += 2
		// Add a unit on a product, then take it out.
		mut taken := []string{}
		for u in base.sheet.units {
			taken << u.inlets
		}
		mut product := ''
		for u in base.sheet.units {
			for o in u.outlets {
				if o !in taken && product == '' {
					product = o
				}
			}
		}
		if product != '' {
			step(mut s, mut d, '[{"op":"add","table":["unit","added"],"values":{"type":"heater","in":${str_json(product)},"out":"added out","outlet_T":"300 K"}}]') or {
				panic('${name}: add: ${err}')
			}
			l6 := load(d.text)!
			assert l6.sheet.units.len == base.sheet.units.len + 1
			assert l6.sheet.units.last().unit.name == 'added'
			assert without(flat(l6.root), 'unit.added.') == flat0
			step(mut s, mut d, '[{"op":"move","unit":"added","at":[9,9]},{"op":"remove","key":["unit","added"]}]')!
			l7 := load(d.text)!
			assert flat(l7.root) == flat0 && 'added' !in l7.diagram.units
		} else {
			refused << '${name}: add: no product'
		}
		kinds += 2
		// Add a feed with a unit to take it (a feed alone goes to no inlet,
		// refused before format 9), and take both out.
		first := base.names[0]
		if _ := step(mut s, mut d, '[{"op":"add","table":["feed","extra"],"values":{"T":"300 K","P":"2 bar","flow":"1 mol/s","mole_fractions":{${str_json(first)}:1}}},{"op":"add","table":["unit","warmer"],"values":{"type":"heater","in":"extra","out":"warm extra","outlet_T":"310 K"}}]') {
			assert load(d.text)!.sheet.feeds.len == base.sheet.feeds.len + 1
			step(mut s, mut d, '[{"op":"remove","key":["unit","warmer"]},{"op":"remove","key":["feed","extra"]}]')!
			assert flat(load(d.text)!.root) == flat0
		} else {
			refused << '${name}: add feed: ${err.msg()}'
		}
		kinds += 2
		// The basis: a compound moved, added and removed with its uses; a pair
		// set by hand.
		listed := listed_in(flat0)
		assert listed.len > 0, name
		of_last := components_of(listed.last(), listed, base.names)
		if listed.len >= 2 {
			last := listed.last()
			step(mut s, mut d, '[{"op":"compound","move":${str_json(last)},"to":0}]') or {
				panic('${name}: move compound: ${err}')
			}
			mut order := of_last.clone()
			order << base.names[..base.names.len - of_last.len]
			assert load(d.text)!.names == order
			step(mut s, mut d, '[{"op":"compound","move":${str_json(last)},"to":${listed.len - 1}}]')!
			assert load(d.text)!.names == base.names
		} else {
			refused << '${name}: move compound: one compound'
		}
		kinds++
		extra := if 'nitrogen' !in base.names { 'nitrogen' } else { 'argon' }
		step(mut s, mut d, '[{"op":"compound","add":${str_json(extra)}}]') or {
			refused << '${name}: add compound: ${err.msg()}'
		}
		if load(d.text)!.names.len > base.names.len {
			assert load(d.text)!.names.last() == extra
			step(mut s, mut d, '[{"op":"compound","remove":${str_json(extra)},"uses":true}]')!
			assert flat(load(d.text)!.root) == flat0
		}
		kinds += 2
		if base.names.len >= 2 {
			gone := listed.last()
			before := d.text
			step(mut s, mut d, '[{"op":"compound","remove":${str_json(gone)},"uses":true}]') or {
				refused << '${name}: remove compound: ${err.msg()}'
			}
			if d.text != before {
				l8 := load(d.text)!
				assert l8.names == base.names[..base.names.len - of_last.len]
				// Nor anything that names it, its own table among them; a column's inlet
				// may be called the same.
				mut ports := map[string]bool{}
				for u in base.sheet.units {
					if gone in u.unit.inlet_ports() {
						ports['unit.${u.unit.name}.${gone}'] = true
						ports['unit.${u.unit.name}.feeds.${gone}'] = true
					}
				}
				left := flat(l8.root).keys()
				named := left.filter(it.ends_with('.${gone}') && it !in ports)
				assert named == [], name
				assert !left.any(it.starts_with('cut.${gone}.') || it.starts_with('assay.${gone}.')), name
				// Undone, by the editor: the file's own text again.
				d.text = original
			}
		}
		kinds++
		// With one compound, a pair of it with itself: refused.
		mut pair := '[{"op":"pair","list":"kij","a":${str_json(base.names[0])},"b":${str_json(base.names[0])},"values":{"k":0.01}}]'
		if base.names.len >= 2 {
			pair = '[{"op":"pair","list":"kij","a":${str_json(base.names[0])},"b":${str_json(base.names[1])},"values":{"k":0.01}}]'
		}
		mut dd := open_doc(mut s, 'p_' + name, original)
		step(mut s, mut dd, pair) or { refused << '${name}: kij: ${err.msg()}' }
		if dd.text != original {
			lp := load(dd.text)!
			overrides := flat(lp.root).keys().filter(it.contains('kij_overrides'))
			assert overrides.len >= 3
		}
		kinds++
	}
	assert kinds == 17
	// Every kind of edit on every golden flowsheet, each refusal the model's
	// or the file's own, with its reason: file, kind, and a piece of why.
	expected := {
		'butanol.toml: kij':                        "kij_overrides is an equation of state's"
		'cascade.toml: add':                        'no product'
		'cascade.toml: remove compound':            'loop.low.mole_fractions is ethane alone'
		'cat1.toml: remove compound':               'feed.oxygen.mole_fractions is oxygen alone'
		'chiller.toml: remove compound':            'feed.gas.mole_fractions is methane alone'
		'cpa_decanter.toml: add compound':          'no CPA parameters for Nitrogen'
		'cpa_decanter.toml: kij':                   "a cubic's, and CPA has none"
		'cracker.toml: remove compound':            'no species n-pentane'
		'decanter.toml: kij':                       "kij_overrides is an equation of state's"
		'extraction.toml: add compound':            "Nitrogen has a Henry's-law constant in none of the solvents present"
		'extraction.toml: remove compound':         'a feed needs a finite total flow above zero'
		'extraction.toml: kij':                     "an equation of state's"
		'fridge.toml: add':                         'no product'
		'fridge.toml: move compound':               'one compound'
		'fridge.toml: kij':                         'a pair is two compounds'
		'lkp_gas.toml: kij':                        "a cubic's, and LKP has none"
		'methanol.toml: set':                       'no unit quantity'
		'methanol.toml: remove compound':           'no reaction synthesis'
		'methanol_column.toml: remove compound':    'feed.water.mole_fractions is water alone'
		'mhv2_nrtl.toml: add compound':             "nrtl.ipd doesn't list Acetone with Nitrogen"
		'mhv2_nrtl.toml: kij':                      'in place of kᵢⱼ'
		'naphtha_stabiliser.toml: remove compound': 'no naphtha in distillate.x[ ]'
		'psrk_absorber.toml: remove compound':      'feed.solvent.mole_fractions is methanol alone'
		'psrk_absorber.toml: kij':                  "a cubic's, and PSRK has none"
		'rankine.toml: move compound':              'one compound'
		'rankine.toml: add compound':               "IAPWS-95 is water's alone"
		'rankine.toml: kij':                        'a pair is two compounds'
		'rankine_if97.toml: move compound':         'one compound'
		'rankine_if97.toml: add compound':          "IF97 is water's alone"
		'rankine_if97.toml: kij':                   'a pair is two compounds'
		'reformer.toml: set':                       'no unit quantity'
		'saturated_loop.toml: set':                 'no unit quantity'
		'saturated_loop.toml: move compound':       'one compound'
		'saturated_loop.toml: kij':                 'a pair is two compounds'
		'steam_cycle.toml: add':                    'no product'
		'steam_cycle.toml: move compound':          'one compound'
		'steam_cycle.toml: add compound':           "IF97 is water's alone"
		'steam_cycle.toml: kij':                    'a pair is two compounds'
	}
	mut got := map[string]string{}
	for r in refused {
		f := r.split_nth(': ', 3)
		got['${f[0]}: ${f[1]}'] = f[2] or { '' }
	}
	mut keys := got.keys()
	keys.sort()
	mut want := expected.keys()
	want.sort()
	assert keys == want, refused.join('\n')
	for k, why in expected {
		assert got[k].contains(why), '${k}: ${got[k]}'
	}
}

fn test_a_set_changes_only_its_value() {
	mut s, _ := session()
	text := file('reference.toml')
	mut d := open_doc(mut s, 'reference.toml', text)
	got := step(mut s, mut d, '[{"op":"set","key":["unit","cooler","outlet_T"],"value":"250 K"}]')!
	at := text.index('"230 K"') or { panic('') }
	assert got.edits == [TextEdit{at, at + 7, '"250 K"'}]
	assert d.text == text.replace('"230 K"', '"250 K"')
	// A new key goes at its table's end; a key of a table not there yet,
	// in a new table at its place.
	step(mut s, mut d, '[{"op":"set","key":["unit","cooler","pressure_drop"],"value":"1 bar"}]')!
	assert d.text.contains('outlet_T = "250 K"\npressure_drop = "1 bar"\n\n[unit.drum]')
	step(mut s, mut d, '[{"op":"add","table":["feed","makeup"],"values":{"T":"300 K","P":"30 bar","flow":"1 mol/s","mole_fractions":{"methane":1}}},{"op":"connect","unit":"mixer","port":"in","stream":"makeup","index":2}]')!
	assert d.text.contains('n-pentane = 0.05 }\n\n[feed.makeup]\nT = "300 K"\nP = "30 bar"\nflow = "1 mol/s"\nmole_fractions = { methane = 1 }\n\n[unit.mixer]')
	step(mut s, mut d, '[{"op":"add","table":["unit","after"],"values":{"type":"heater","in":"product","out":"warm","outlet_T":"300 K"}}]')!
	assert d.text.ends_with('duty = "0 W"\n\n[unit.after]\ntype = "heater"\nin = "product"\nout = "warm"\noutlet_T = "300 K"\n')
	// The comments at the top are the file's.
	assert d.text.starts_with(text.all_before('format = 1'))
	// A value set to null goes, with its line.
	step(mut s, mut d, '[{"op":"set","key":["unit","cooler","pressure_drop"],"value":null}]')!
	assert d.text.contains('outlet_T = "250 K"\n\n[unit.drum]')
}

fn test_a_unit_between_two_goes_with_the_connect_that_bridges_it() {
	mut s, _ := session()
	mut d := open_doc(mut s, 'reference.toml', file('reference.toml'))
	// Alone, it would leave `let down` taken and made by nothing.
	step(mut s, mut d, '[{"op":"remove","key":["unit","valve"]}]') or {
		assert err.msg().starts_with('it would leave the file not loading: line '), err.msg()
		assert err.msg().contains('let down')
		step(mut s, mut d, '[{"op":"remove","key":["unit","valve"]},{"op":"connect","unit":"second","port":"in","stream":"on"}]')!
		l := load(d.text)!
		assert !l.sheet.units.any(it.unit.name == 'valve')
		assert l.sheet.units.filter(it.unit.name == 'second')[0].inlets == ['on']
		// A port written as a list, by its place in it: a mixer's third inlet.
		step(mut s, mut d, '[{"op":"add","table":["feed","more"],"values":{"T":"300 K","P":"30 bar","flow":"1 mol/s","mole_fractions":{"methane":1}}},{"op":"connect","unit":"mixer","port":"in","stream":"more","index":2}]')!
		assert d.text.contains('in = ["feed", "recycle", "more"]')
		assert load(d.text)!.sheet.units[0].inlets == ['feed', 'recycle', 'more']
		// Past the list's end, refused.
		s.edit(d.uri, ops('[{"op":"connect","unit":"mixer","port":"in","stream":"more","index":5}]')) or {
			assert err.msg().contains('has 3 elements'), err.msg()
			return
		}
		assert false, 'an inlet set past the list'
		return
	}
	assert false, 'a unit between two went alone'
}

fn test_a_rename_reaches_every_reference_quoted_as_each_needs() {
	mut s, _ := session()
	text := file('reference.toml').replace('format = 1', 'format = 3') +
		'\n[spec.gas]\nvary = "unit.cooler.outlet_T"\nbetween = ["200 K", "260 K"]\nuntil = "gas.F = 60 mol/s"\n\n[spec.drop]\nvary = "unit.valve.outlet_P"\nbetween = ["2 bar", "10 bar"]\nuntil = "\'let down\'.T = 220 K"\n'
	assert load(text)!.specs.len == 2
	mut d := open_doc(mut s, 'reference.toml', text)
	step(mut s, mut d, '[{"op":"rename","kind":"unit","from":"cooler","to":"chiller"}]')!
	assert d.text.contains('[unit.chiller]') && d.text.contains('vary = "unit.chiller.outlet_T"')
	step(mut s, mut d, '[{"op":"rename","kind":"stream","from":"gas","to":"gas out"}]')!
	assert d.text.contains('vapour = "gas out"') && d.text.contains('until = "\'gas out\'.F = 60 mol/s"')
	step(mut s, mut d, '[{"op":"rename","kind":"stream","from":"let down","to":"letdown"}]')!
	assert d.text.contains('out = "letdown"') && d.text.contains('in = "letdown"')
	// In quotes no longer, needing none.
	assert d.text.contains('until = "letdown.T = 220 K"')
	l := load(d.text)!
	assert l.specs.len == 2
	// Refused, with why.
	for request, why in {
		'[{"op":"rename","kind":"unit","from":"chiller","to":"drum"}]':                                  "there's already a unit drum"
		'[{"op":"rename","kind":"stream","from":"cold","to":"mixer"}]':                                  "there's already a unit mixer"
		'[{"op":"rename","kind":"unit","from":"chiler","to":"x"}]':                                      'did you mean chiller'
		'[{"op":"rename","kind":"unit","from":"chiller","to":"a.b"}]':                                   'no quote, backslash, dot'
		'[{"op":"rename","kind":"block","from":"chiller","to":"x"}]':                                    'kind is unit, stream'
		'[{"op":"move","unit":"nothing","at":[1,1]}]':                                                   "there's no unit nothing"
		'[{"op":"flip","unit":"drum","flip":"horizontal"}]':                                             'move it first'
		'[{"op":"move","unit":"drum","at":[1,1]},{"op":"flip","unit":"drum","flip":true}]':              'a flip is none, horizontal, vertical or both'
		'[{"op":"move","unit":"drum","at":[1,1]},{"op":"flip","unit":"drum","flip":"up"}]':              'a flip is none, horizontal, vertical or both'
		'[{"op":"move","unit":"drum","at":[1,1]},{"op":"flip","unit":"drum"}]':                          'flip is missing: none, horizontal'
		'[{"op":"flip","stream":"cold","flip":"vertical"}]':                                             'flip takes a unit'
		'[{"op":"bends","unit":"drum","bends":[]}]':                                                     'bends takes a stream'
		'[{"op":"add","table":["unit","drum"],"values":{"type":"pump"}}]':                               "there's already a [unit.drum]"
		'[{"op":"add","table":["feed","drum"],"values":{"T":"1 K"}}]':                                   "there's already a unit drum"
		'[{"op":"remove","key":["unit","nothing"]}]':                                                    'the file has no unit.nothing'
		'[{"op":"fly"}]':                                                                                'no operation fly (did you mean flip?)'
		'[{"op":"set","key":["unit","drum","duty"],"value":"0 K"}]':                                     'it would leave the file not loading'
		'[{"op":"move","unit":"drum","at":[1,1]},{"op":"set","key":["components","names"],"value":[]}]': 'line 6: a flowsheet needs at least one component'
		'[{"op":"move","unit":"drum","at":[1,1]},{"op":"fly"}]':                                         'operation 2: no operation fly'
		'[{"op":"set","key":["unit","drum"],"value":"x"}]':                                              'unit.drum is a table: set its keys'
		'[{"op":"compound","add":"methane"}]':                                                           'methane is listed already'
	} {
		s.edit(d.uri, ops(request)) or {
			assert err.msg().contains(why), '${request}: ${err.msg()}'
			continue
		}
		assert false, request
	}
}

// A reconciliation's readings and inputs name streams and units as a study's outputs do, so
// they follow a rename (M13's D13); its limits keep their values, and a new study goes
// before it, where the file's order has it.
fn test_a_rename_reaches_a_reconciliation() {
	mut s, _ := session()
	text := os.read_file(os.join_path(@VMODROOT, 'testdata', 'm13_reconcile', 'plant.toml'))!
	before := load(text)!
	mut d := open_doc(mut s, 'plant.toml', text)
	step(mut s, mut d, '[{"op":"rename","kind":"unit","from":"cooler","to":"chiller"}]')!
	step(mut s, mut d, '[{"op":"rename","kind":"stream","from":"gas","to":"gas out"}]')!
	step(mut s, mut d, '[{"op":"rename","kind":"stream","from":"feed","to":"raw"}]')!
	after := load(d.text)!
	assert after.reconciliations.len == 3
	for k, r in after.reconciliations {
		was := before.reconciliations[k]
		assert r.vary.map(it.input.key) == was.vary.map(it.input.key.replace('unit.cooler.', 'unit.chiller.').replace('feed.feed.',
			'feed.raw.'))
		assert r.readings.map(it.value) == was.readings.map(it.value)
		names := r.readings.map(it.expr.plain())
		assert !names.any(it.starts_with('gas.') || it.starts_with('feed.') || it.starts_with('cooler.')), '${names}'
		assert names.any(it.starts_with("'gas out'.")) && names.any(it.starts_with('raw.')), '${names}'
	}
	step(mut s, mut d, '[{"op":"add","table":["study","s"],"values":{"vary":[{"key":"feed.raw.T","from":"300 K","to":"310 K","points":2}],"report":{"F":"raw.F"}}}]')!
	assert d.text.index('[study.s]')? < d.text.index('[reconcile.monday]')?
}

// What a controller reads and moves, and what a run changes and records, follow a unit's,
// a stream's or a controller's new name (M13's D21 and D22); and each of the three kinds of
// table is renamed itself, where [reconcile.NAME] is one too.
fn test_a_rename_reaches_controllers_and_runs() {
	mut s, _ := session()
	text := os.read_file(os.join_path(@VMODROOT, 'testdata', 'm13_dynamic', 'separator.toml'))!
	mut d := open_doc(mut s, 'separator.toml', text)
	for op in [
		'{"op":"rename","kind":"unit","from":"drum","to":"big drum"}',
		'{"op":"rename","kind":"unit","from":"gas_valve","to":"PV"}',
		'{"op":"rename","kind":"stream","from":"feed","to":"raw"}',
		'{"op":"rename","kind":"stream","from":"gas","to":"top"}',
		'{"op":"rename","kind":"controller","from":"pressure","to":"PC"}',
		'{"op":"rename","kind":"dynamic","from":"step","to":"up"}',
	] {
		step(mut s, mut d, '[${op}]')!
	}
	l := load(d.text)!
	assert l.controllers.map(it.name) == ['PC', 'level']
	assert l.controllers.map(it.reads.plain()) == ["'big drum'.P", "'big drum'.level"]
	assert l.controllers.map(it.moves.key) == ['unit.PV.opening', 'unit.oil_valve.opening']
	assert l.dynamics.map(it.name) == ['quiet', 'up']
	run := l.dynamics[1]
	assert run.changes.map(it.key) == ['controller.PC.set_point', 'feed.raw.flow']
	assert run.record.map(it.expr.plain())[0] == 'top.F'
	// The rest of the text is as it was.
	assert d.text.count('\n') == text.count('\n')
	assert d.text.contains('{ at = "5 min", set = "controller.PC.set_point", to = "12 bar" },')

	for kind, why in {
		'controller': "there's no controller pressure"
		'dynamic':    "there's no run step"
		'reconcile':  "there's no reconciliation monday"
	} {
		from := {
			'controller': 'pressure'
			'dynamic':    'step'
			'reconcile':  'monday'
		}[kind]
		if _ := s.edit(d.uri, ops('[{"op":"rename","kind":"${kind}","from":"${from}","to":"x"}]')) {
			assert false, kind
		} else {
			assert err.msg().starts_with(why), err.msg()
		}
	}
	if _ := s.edit(d.uri, ops('[{"op":"rename","kind":"controller","from":"PC","to":"level"}]')) {
		assert false, 'two controllers of one name'
	} else {
		assert err.msg() == "there's already a controller level"
	}
	// A new one goes in a table of its own, whichever comes first in the file; and a name
	// that's no name is refused.
	step(mut s, mut d, '[{"op":"add","table":["dynamic","long"],"values":{"lasts":"2 h"}},{"op":"set","key":["dynamic","long","every"],"value":"5 min"}]')!
	assert load(d.text)!.dynamics.map(it.every) == [60.0, 60.0, 300.0]
	step(mut s, mut d, '[{"op":"add","table":["reconcile","monday"],"values":{"vary":[{"key":"feed.raw.T"}],"readings":[{"of":"raw.T","value":"311 K","error":"1 K"}]}}]')!
	assert d.text.index('[reconcile.monday]')? < d.text.index('[controller.PC]')?
	for table in ['controller', 'dynamic', 'reconcile'] {
		if _ := s.edit(d.uri, ops('[{"op":"add","table":["${table}"," x"],"values":{}}]')) {
			assert false, table
		} else {
			assert err.msg() == 'a name has no space at its start or end', '${table}: ${err.msg()}'
		}
	}
	step(mut s, mut d, '[{"op":"rename","kind":"reconcile","from":"monday","to":"tuesday"}]')!
	assert load(d.text)!.reconciliations.map(it.name) == ['tuesday']
}

fn test_a_model_changed_takes_out_the_keys_it_no_longer_reads() {
	mut s, _ := session()
	text := file('decanter.toml').replace('liquid = "NRTL"\n', 'liquid = "NRTL"\nvapour = "PR"\npoynting = false\nmissing = "ideal"\n')
	_ := load(text)!
	mut d := open_doc(mut s, 'decanter.toml', text)
	got := step(mut s, mut d, '[{"op":"set","key":["model","liquid"],"value":null},{"op":"set","key":["model","equation"],"value":"PR","prune":true}]')!
	assert got.edits.len >= 1
	assert d.text.contains('[model]\nequation = "PR"\n\n[feed.feed]'), d.text
	// A key the request sets is never pruned: a family mistyped is refused
	// for itself, not taken out.
	mut d3 := open_doc(mut s, 'decanter3.toml', text)
	step(mut s, mut d3, '[{"op":"set","key":["model","liquid"],"value":"NRLT","prune":true}]') or {
		assert err.msg().contains('NRLT'), err.msg()
	}
	assert d3.text == text
	// Without prune, the same change is refused, with the key in the way:
	// the loader still reads vapour, and refuses it.
	mut d2 := open_doc(mut s, 'decanter2.toml', text)
	step(mut s, mut d2, '[{"op":"set","key":["model","liquid"],"value":null},{"op":"set","key":["model","equation"],"value":"PR"}]') or {
		assert err.msg().contains("vapour is a γ–φ fluid's"), err.msg()
		return
	}
	assert false
}

fn test_pairs_set_by_hand() {
	mut s, _ := session()
	text := file('decanter.toml')
	mut d := open_doc(mut s, 'decanter.toml', text)
	step(mut s, mut d, '[{"op":"pair","list":"pairs","a":"water","b":"methanol","values":{"tau_ab":"3317.08 J/mol / (R*T)","tau_ba":"-790.97 J/mol / (R*T)","alpha":"0.3"}}]')!
	assert d.text.contains('liquid = "NRTL"\n\n[[model.pairs]]\na = "water"\nb = "methanol"\ntau_ab = "3317.08 J/mol / (R*T)"\ntau_ba = "-790.97 J/mol / (R*T)"\nalpha = "0.3"\n\n[feed.feed]')
	l := load(d.text)!
	assert l.model.pairs.any(it.a == 'water' && it.b == 'methanol' && it.source.contains('file'))
	step(mut s, mut d, '[{"op":"pair","list":"pairs","a":"water","b":"methanol","values":{"alpha":"0.2"}}]')!
	assert d.text.contains('alpha = "0.2"\n') && !d.text.contains('alpha = "0.3"')
	s.edit(d.uri, ops('[{"op":"pair","list":"pairs","a":"methanol","b":"water","values":{"alpha":"0.1"}}]')) or {
		assert err.msg().contains('the file has the pair as water–methanol')
	}
	step(mut s, mut d, '[{"op":"pair","list":"pairs","a":"water","b":"methanol","values":null}]')!
	assert d.text == text
	// kij_overrides, either way round.
	mut r := open_doc(mut s, 'reference.toml', file('reference.toml'))
	step(mut s, mut r, '[{"op":"pair","list":"kij","a":"methane","b":"ethane","values":{"k":0.01}}]')!
	assert r.text.contains('equation = "PR"\nkij_overrides = [{ a = "methane", b = "ethane", k = 0.01 }]\n')
	step(mut s, mut r, '[{"op":"pair","list":"kij","a":"ethane","b":"propane","values":{"k":0.002}},{"op":"pair","list":"kij","a":"ethane","b":"methane","values":{"k":0.02}}]')!
	assert r.text.contains('kij_overrides = [{ a = "methane", b = "ethane", k = 0.02 }, { a = "ethane", b = "propane", k = 0.002 }]\n')
	step(mut s, mut r, '[{"op":"pair","list":"kij","a":"ethane","b":"methane","values":null}]')!
	assert r.text.contains('kij_overrides = [{ a = "ethane", b = "propane", k = 0.002 }]\n')
}

fn test_a_compound_goes_with_its_uses() {
	mut s, _ := session()
	text := file('reference_dwsim.toml')
	mut d := open_doc(mut s, 'reference_dwsim.toml', text)
	got := step(mut s, mut d, '[{"op":"compound","remove":"n-pentane","uses":true}]')!
	l := load(d.text)!
	assert l.names == ['methane', 'ethane', 'propane', 'n-butane']
	assert !d.text.contains('n-pentane')
	assert got.notes.any(it.contains('scaled by 1/0.95 to sum to 1 without n-pentane')), got.notes.str()
	assert d.text.contains('methane = 0.7368421052631579')
	// Alone, the feed still names it: refused, with where.
	mut d2 := open_doc(mut s, 'reference_dwsim2.toml', text)
	step(mut s, mut d2, '[{"op":"compound","remove":"n-pentane"}]') or {
		assert err.msg().contains('n-pentane'), err.msg()
		return
	}
	assert false
}

fn test_reactions_naming_a_compound_go_with_it() {
	mut s, _ := session()
	// Carbon dioxide: the two reactions whose equations name it go, and
	// the feed's zero flow of it; the reformer keeps reforming.
	mut d := open_doc(mut s, 'reformer.toml', file('reformer.toml'))
	got := step(mut s, mut d, '[{"op":"compound","remove":"carbon dioxide","uses":true}]')!
	assert got.notes == [
		'[reaction.shift] taken out: its equation names carbon dioxide',
		'[reaction.overall] taken out: its equation names carbon dioxide',
	]
	assert !d.text.contains('carbon dioxide') && !d.text.contains('CO2')
	kin := load(d.text)!.context.kinetics or { panic('the reformer has reactions') }
	assert kin.reactions.map(it.name) == ['reforming']
	// A reactor's list naming a reaction taken out loses it.
	mut l := open_doc(mut s, 'reformer listed.toml', file('reformer.toml'))
	step(mut s, mut l, '[{"op":"set","key":["unit","reformer","reactions"],"value":["reforming","shift"]}]')!
	step(mut s, mut l, '[{"op":"compound","remove":"carbon dioxide","uses":true}]')!
	assert l.text.contains('reactions = ["reforming"]\n'), l.text
	// Carbon monoxide, named CO by every reaction and by a site's term:
	// both reactions naming it go, and the term whose powers were CO's
	// alone, so the site keeps three.
	mut c := open_doc(mut s, 'reformer co.toml', file('reformer.toml'))
	got2 := step(mut s, mut c, '[{"op":"compound","remove":"carbon monoxide","uses":true}]')!
	assert got2.notes.any(it == 'site.Ni.terms[0] taken out: its a was CO alone'), got2.notes.str()
	assert !c.text.contains('K_CO') && !c.text.contains('CO =')
	kin2 := load(c.text)!.context.kinetics or { panic('the reformer has reactions') }
	assert kin2.reactions.map(it.name) == ['overall']
	assert kin2.sites[0].terms.len == 3
	// Methanol written CH3OH: its reaction goes, and with it the
	// conversion reactor's only one, which is refused, with why.
	mut m := open_doc(mut s, 'methanol.toml', file('methanol.toml'))
	step(mut s, mut m, '[{"op":"compound","remove":"methanol","uses":true}]') or {
		assert err.msg().contains("a reactor of this type needs the file's reactions, and it has none"), err.msg()
		return
	}
	assert false, 'a reactor left with no reaction'
}

fn test_a_crlf_file_gets_crlf_lines() {
	mut s, _ := session()
	text := file('reference.toml').replace('\n', '\r\n')
	mut d := open_doc(mut s, 'reference.toml', text)
	step(mut s, mut d, '[{"op":"move","unit":"cooler","at":[2,3]},{"op":"set","key":["unit","cooler","pressure_drop"],"value":"1 bar"}]')!
	assert d.text.contains('outlet_T = "230 K"\r\npressure_drop = "1 bar"\r\n\r\n[unit.drum]')
	assert d.text.ends_with('duty = "0 W"\r\n\r\n[diagram.unit.cooler]\r\nat = [2, 3]\r\n')
	assert !d.text.replace('\r\n', '').contains('\n')
	assert load(d.text)!.diagram.units['cooler'].at == flowsheet.Cell{2, 3}
}

fn test_the_request_over_json_rpc() {
	mut s, mut rec := session()
	text := '# ·\n' + file('reference.toml')
	uri := opened(mut s, 'reference.toml', text)
	s.handle('{"jsonrpc":"2.0","id":7,"method":"reflux/edit","params":{"textDocument":{"uri":${str_json(uri)},"version":2},"operations":[]}}')
	assert rec.messages.last().contains('"code":-32801') && rec.messages.last().contains('version 1, not 2')
	s.handle('{"jsonrpc":"2.0","id":8,"method":"reflux/edit","params":{"textDocument":{"uri":${str_json(uri)},"version":1},"operations":[{"op":"set","key":["unit","cooler","outlet_T"],"value":"250 K"}]}}')
	line := text[..text.index('"230 K"') or { 0 }].count('\n')
	assert rec.messages.last().contains('{"version":1,"edits":[{"range":{"start":{"line":${line},"character":11},"end":{"line":${line},"character":18}},"newText":"\\"250 K\\""}],"notes":[]}'), rec.messages.last()
	s.handle('{"jsonrpc":"2.0","id":9,"method":"reflux/edit","params":{"textDocument":{"uri":${str_json(uri)}},"operations":[{"op":"move"}]}}')
	assert rec.messages.last().contains('"code":-32803') && rec.messages.last().contains('move takes a unit or a stream')
}

fn test_the_basis_editors_other_edits() {
	mut s, _ := session()
	// A named model, and a unit given it (format 6 has them).
	mut r := open_doc(mut s, 'reference.toml', file('reference.toml'))
	step(mut s, mut r, '[{"op":"set","key":["format"],"value":6},{"op":"add","table":["model","cold"],"values":{"equation":"SRK"}},{"op":"set","key":["unit","cooler","model"],"value":"cold"}]')!
	assert r.text.contains('[model]\nequation = "PR"\n\n[model.cold]\nequation = "SRK"\n\n[solver]')
	l := load(r.text)!
	assert l.models.len == 1 && l.models[0].name == 'cold'
	assert l.sheet.units.filter(it.unit.name == 'cooler')[0].model == 'cold'
	// An EoS's pair by hand.
	mut g := open_doc(mut s, 'lkp_gas.toml', file('lkp_gas.toml'))
	step(mut s, mut g, '[{"op":"pair","list":"eos_pairs","a":"methane","b":"ethane","values":{"k":"1.05"}}]')!
	assert g.text.contains('[[model.eos_pairs]]\na = "methane"\nb = "ethane"\nk = "1.05"\n')
	eos := load(g.text)!.model.eos or { panic('LKP has its report') }
	assert eos.pairs.any(it.a == 'methane' && it.b == 'ethane' && it.source == 'the file')
	// A reactor's reactions ticked, then left to its default; a reaction
	// taken out; a site's key changed; a definition added and taken out.
	text := file('reformer.toml')
	mut d := open_doc(mut s, 'reformer.toml', text)
	step(mut s, mut d, '[{"op":"set","key":["unit","reformer","reactions"],"value":["reforming","shift"]}]')!
	assert d.text.contains('pressure_drop = "ergun"\nreactions = ["reforming", "shift"]\n')
	step(mut s, mut d, '[{"op":"remove","key":["reaction","overall"]}]')!
	assert !d.text.contains('[reaction.overall]') && d.text.ends_with('site_power = 2\n\n')
	step(mut s, mut d, '[{"op":"set","key":["unit","reformer","reactions"],"value":null}]')!
	step(mut s, mut d, '[{"op":"set","key":["reaction","shift","k","Ea"],"value":"67.5 kJ/mol"},{"op":"set","key":["site","Ni","terms",0,"K","dH"],"value":"-70.7 kJ/mol"}]')!
	assert d.text.contains('k = { A = "1.955e6 kmol/(kg*h*bar)", Ea = "67.5 kJ/mol" }')
	assert d.text.contains('{ name = "K_CO", K = { A = "8.23e-5 bar^-1", dH = "-70.7 kJ/mol" }, a = { CO = 1 } },')
	step(mut s, mut d, '[{"op":"set","key":["definitions","scale"],"value":"2"}]')!
	assert d.text.contains('equation = "PR"\n\n[definitions]\nscale = "2"\n\n[feed.feed]')
	step(mut s, mut d, '[{"op":"remove","key":["definitions"]}]')!
	loaded := load(d.text)!
	assert loaded.sheet.units.len == 1
	// A reaction added: a second shift by a power law.
	step(mut s, mut d, '[{"op":"add","table":["reaction","slow"],"values":{"equation":"CO + H2O = CO2 + H2","law":"power_law","k":{"A":"1 kmol/(kg*h*bar)","Ea":"100 kJ/mol"},"orders":{"CO":1},"K":"none"}}]') or {
		panic('reformer, a reaction added: ${err.msg()}')
	}
	kin := load(d.text)!.context.kinetics or { panic('the reformer has reactions') }
	assert kin.reactions.len == 3
}

// reflux/flowsheet (step 12): every golden flowsheet's units, their ports
// in order with the loaded streams, the feeds and products; each port's
// key and index are where the file names it, so connecting the port to its
// own stream there loads the same flowsheet; the layout is [diagram]'s.
fn test_the_diagrams_flowsheet_names_each_port_where_the_file_does() {
	mut lists := 0
	for name in goldens() {
		mut s, _ := session()
		text := file(name)
		mut d := open_doc(mut s, name, text)
		l := load(text)!
		got := json2.decode[json2.Any](s.flowsheet_request(json2.decode[json2.Any]('{"textDocument":{"uri":${str_json(d.uri)}}}')!)!)!.as_map()
		assert got['stale']!.bool() == false
		units := got['units']!.as_array()
		assert units.len == l.sheet.units.len, name
		mut made := []string{}
		mut taken := []string{}
		for i, u in units {
			m := u.as_map()
			p := l.sheet.units[i]
			assert m['name']!.str() == p.unit.name
			assert m['type']!.str() == l.types[i]
			ports := m['ports']!.as_array().map(it.as_map())
			assert ports.map(it['name']!.str()) == arrays_concat(p.unit.inlet_ports(), p.unit.outlet_ports()), name
			assert ports.map(it['stream']!.str()) == arrays_concat(p.inlets, p.outlets), name
			for port in ports {
				stream := port['stream']!.str()
				if port['dir']!.str() == 'in' {
					taken << stream
				} else {
					made << stream
				}
				mut op := '{"op":"connect","unit":${str_json(p.unit.name)},"port":${str_json(port['key']!.str())},"stream":${str_json(stream)}'
				if port['index']! !is json2.Null {
					op += ',"index":${port['index']!.int()}'
					lists++
				}
				step(mut s, mut d, '[${op}}]')!
				again := load(d.text)!
				assert again.sheet.units.map(it.inlets) == l.sheet.units.map(it.inlets), '${name}: ${op}'
				assert again.sheet.units.map(it.outlets) == l.sheet.units.map(it.outlets), '${name}: ${op}'
			}
		}
		assert got['feeds']!.as_array().map(it.str()) == l.sheet.feeds.map(it.name)
		products := got['products']!.as_array().map(it.str())
		for m in made {
			assert (m in products) == (m !in taken), '${name}: ${m}'
		}
		assert got['layout']!.as_map()['units']!.as_array().len == l.diagram.units.len
	}
	// Every list's port was reached: a mixer's, a drum's two inlets.
	assert lists > 0
	// A layout, as [diagram] has it; a text that doesn't load, the last
	// that did, stale.
	mut s, _ := session()
	text := file('reference.toml').replace('format = 1', 'format = 9') +
		'\n[diagram.unit.cooler]\nat = [24, 10]\nflip = "horizontal"\n\n[diagram.stream.feed]\nat = [2, 10]\nbends = [[5, 10], [5, 12]]\n'
	mut d := open_doc(mut s, 'reference.toml', text)
	params := json2.decode[json2.Any]('{"textDocument":{"uri":${str_json(d.uri)}}}')!
	assert s.flowsheet_request(params)!.contains('"layout":{"units":[{"name":"cooler","at":[24,10],"flip":"horizontal"}],"streams":[{"name":"feed","bends":[[5,10],[5,12]],"at":[2,10]}]},"stale":false}')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(d.uri)},"version":2},"contentChanges":[{"text":${str_json(text.replace('type = "heater"', 'type = "heaterx"'))}}]}}')
	stale := json2.decode[json2.Any](s.flowsheet_request(params)!)!.as_map()
	assert stale['stale']!.bool()
	assert stale['units']!.as_array().len == 7
}

fn arrays_concat(a []string, b []string) []string {
	mut out := a.clone()
	out << b
	return out
}

// Open ports (M14, the owner's notes of 2026-12-23): a unit added with
// none of its ports joined is taken, the file still loading; the diagram's
// flowsheet gives each open port's stream as "", none of them a product;
// two connects join an open outlet to an open inlet by a new stream; a
// connect to "" opens a port; and an edit that would leave a stream from
// nowhere is still refused (D5).
fn test_a_new_flowsheet_is_drawn_and_takes_a_unit() {
	// The application's new flowsheet (`ui/src/lib/documents.ts`), its
	// first component added: clean, drawn empty, and a heater dropped on it
	// is added with its ports open.
	mut s, _ := session()
	start := '# A new flowsheet: its components and model first, then its units.\nformat = 9\n\n[components]\nnames = ["methane"]\n\n[model]\nequation = "PR"\n'
	mut d := open_doc(mut s, 'new.toml', start)
	st := s.state(d.uri) or { panic('no state') }
	assert st.checked.clean
	assert st.checked.diagnostics.map(it.message) == ['there is no unit yet: add one to solve']
	params := json2.decode[json2.Any]('{"textDocument":{"uri":${str_json(d.uri)}}}')!
	got := json2.decode[json2.Any](s.flowsheet_request(params)!)!.as_map()
	assert got['units']!.as_array().len == 0
	assert got['feeds']!.as_array().len == 0
	assert got['products']!.as_array().len == 0
	step(mut s, mut d, '[{"op":"add","table":["unit","heater1"],"values":{"type":"heater","in":"","out":"","duty":"0 W"}},{"op":"move","unit":"heater1","at":[4,4]}]')!
	assert d.text.starts_with(start)
	assert d.text.contains('[unit.heater1]\ntype = "heater"\nin = ""\nout = ""\nduty = "0 W"\n')
	l := load(d.text)!
	assert l.sheet.open_ports().map('${it.unit}.${it.port}') == ['heater1.in', 'heater1.out']
	again := json2.decode[json2.Any](s.flowsheet_request(params)!)!.as_map()
	assert again['units']!.as_array().len == 1
	// With no component yet it isn't loaded, and says why at the list.
	e := open_doc(mut s, 'none.toml', start.replace('["methane"]', '[]'))
	none_ := s.state(e.uri) or { panic('no state') }
	assert !none_.checked.clean
	assert none_.checked.diagnostics.any(it.message.contains('needs at least one component'))
	// The drawing says so in place of the units.
	nothing := json2.decode[json2.Any](s.flowsheet_request(json2.decode[json2.Any]('{"textDocument":{"uri":${str_json(e.uri)}}}')!)!)!.as_map()
	assert nothing['units']! is json2.Null
	assert nothing['why']!.str() == 'the file has not loaded yet: a flowsheet needs at least one component', nothing['why']!.str()
}

fn test_a_feed_from_the_palette_is_placed_then_joined() {
	// As the palette puts a feed (after M14 step 18): its table with the
	// state the form was given and its end's place, one edit; it loads,
	// marked at its name until a unit takes it, and a connect joins it.
	mut s, _ := session()
	start := 'format = 9\n\n[components]\nnames = ["methane"]\n\n[model]\nequation = "PR"\n\n[unit.heater1]\ntype = "heater"\nin = ""\nout = ""\nduty = "0 W"\n'
	mut d := open_doc(mut s, 'feed.toml', start)
	step(mut s, mut d, '[{"op":"add","table":["feed","feed1"],"values":{"T":"300 K","P":"1 bar","flow":"10 mol/s","mole_fractions":{"methane":1}}},{"op":"move","stream":"feed1","at":[2,6]}]')!
	assert d.text.contains('[feed.feed1]\nT = "300 K"\nP = "1 bar"\nflow = "10 mol/s"\nmole_fractions = { methane = 1 }\n')
	assert d.text.contains('[diagram.stream.feed1]\nat = [2, 6]\n')
	st := s.state(d.uri) or { panic('no state') }
	assert st.checked.clean
	mark := st.checked.diagnostics.filter(it.message.starts_with('feed feed1 goes to no inlet'))
	assert mark.len == 1
	assert d.text[mark[0].start..mark[0].end] == 'feed1'
	assert d.text[mark[0].start - 6..mark[0].end] == '[feed.feed1'
	params := json2.decode[json2.Any]('{"textDocument":{"uri":${str_json(d.uri)}}}')!
	got := json2.decode[json2.Any](s.flowsheet_request(params)!)!.as_map()
	assert got['feeds']!.as_array().map(it.str()) == ['feed1']
	// Its tag dragged to the heater's open inlet: one connect.
	step(mut s, mut d, '[{"op":"connect","unit":"heater1","port":"in","stream":"feed1"}]')!
	assert d.text.contains('in = "feed1"')
	after := s.state(d.uri) or { panic('no state') }
	assert !after.checked.diagnostics.any(it.message.contains('goes to no inlet'))
	assert load(d.text)!.sheet.untaken_feeds().len == 0
}

fn test_a_product_placed_then_taken_by_a_unit_has_no_end_to_place() {
	// Lay out places a product's end; taken by a unit's inlet, it has none,
	// and its place goes in the same edit (the worked examples: refused, "mid
	// runs between two units"). A feed's start stays placed.
	mut s, _ := session()
	start := 'format = 9\n\n[components]\nnames = ["methane"]\n\n[model]\nequation = "PR"\n\n[feed.feed1]\nT = "300 K"\nP = "1 bar"\nflow = "10 mol/s"\nmole_fractions = { methane = 1 }\n\n[unit.heater1]\ntype = "heater"\nin = "feed1"\nout = "mid"\nduty = "0 W"\n\n[unit.heater2]\ntype = "heater"\nin = ""\nout = ""\nduty = "0 W"\n\n[diagram.stream.feed1]\nat = [2, 6]\n'
	join := '[{"op":"connect","unit":"heater2","port":"in","stream":"mid"}]'
	mut d := open_doc(mut s, 'mid.toml', start + '\n[diagram.stream.mid]\nat = [20, 6]\n')
	step(mut s, mut d, join)!
	assert d.text.contains('in = "mid"')
	assert !d.text.contains('diagram.stream.mid')
	assert d.text.contains('[diagram.stream.feed1]\nat = [2, 6]\n')
	assert 'mid' !in load(d.text)!.sheet.products()
	// Its bends are the line's, not the end's.
	mut b := open_doc(mut s, 'bends.toml', start + '\n[diagram.stream.mid]\nat = [20, 6]\nbends = [[9, 8]]\n')
	step(mut s, mut b, join)!
	assert b.text.contains('[diagram.stream.mid]\nbends = [[9, 8]]\n')
	assert !b.text.contains('[20, 6]')
	// A product another unit makes now is still one, and keeps its place.
	mut p := open_doc(mut s, 'product.toml', start + '\n[diagram.stream.mid]\nat = [20, 6]\n')
	step(mut s, mut p, '[{"op":"connect","unit":"heater1","port":"out","stream":""},{"op":"connect","unit":"heater2","port":"out","stream":"mid"}]')!
	assert p.text.contains('[diagram.stream.mid]\nat = [20, 6]\n')
	// Joined in the one edit with a feed, the feed keeps its place.
	mut both := open_doc(mut s, 'both.toml', start.replace('in = "feed1"', 'in = ""') +
		'\n[diagram.stream.mid]\nat = [20, 6]\n')
	step(mut s, mut both, '[{"op":"connect","unit":"heater1","port":"in","stream":"feed1"},{"op":"connect","unit":"heater2","port":"in","stream":"mid"}]')!
	assert both.text.contains('[diagram.stream.feed1]\nat = [2, 6]\n')
	assert !both.text.contains('diagram.stream.mid')
	// A feed taken by an inlet keeps its place, whatever else is refused.
	mut f := open_doc(mut s, 'feed.toml', start.replace('in = "feed1"', 'in = ""'))
	step(mut s, mut f, '[{"op":"connect","unit":"heater1","port":"in","stream":"feed1"}]')!
	assert f.text.contains('[diagram.stream.feed1]\nat = [2, 6]\n')
	if _ := s.edit(f.uri, ops('[{"op":"connect","unit":"heater1","port":"in","stream":"feed1"},{"op":"connect","unit":"heater2","port":"in","stream":"feed1"}]')) {
		assert false, 'one feed into two units'
	} else {
		assert !err.msg().contains('diagram'), err.msg()
	}
}

// A unit added on the way to a product takes the stream, by whichever of its ports: the
// tag's place goes to the product it makes now.
fn test_a_unit_added_on_the_way_to_a_product() {
	mut s, _ := session()
	start := 'format = 9\n\n[components]\nnames = ["methane"]\n\n[model]\nequation = "PR"\n\n[feed.feed1]\nT = "300 K"\nP = "1 bar"\nflow = "10 mol/s"\nmole_fractions = { methane = 1 }\n\n[unit.heater1]\ntype = "heater"\nin = "feed1"\nout = "mid"\nduty = "0 W"\n\n[diagram.stream.feed1]\nat = [2, 6]\n\n[diagram.stream.mid]\nat = [30, 6]\n'
	for values in [
		'{"type":"valve","in":"mid","out":"made"}',
		'{"type":"mixer","in":["","mid"],"out":"made"}',
		'{"type":"heat_exchanger","hot_in":"mid","cold_in":"","hot_out":"made","cold_out":""}',
		'{"type":"heat_exchanger","hot_in":"","cold_in":"mid","hot_out":"","cold_out":"made"}',
		'{"type":"column","top":"mid","distillate":"made","bottoms":"low","feeds":{"top":""}}',
	] {
		mut d := open_doc(mut s, 'on.toml', start)
		step(mut s, mut d, '[{"op":"add","table":["unit","new"],"values":${values}},{"op":"move","stream":"made","at":[30,6]},{"op":"move","unit":"new","at":[16,4]}]') or {
			assert false, '${values}: ${err.msg()}'
		}
		assert !d.text.contains('diagram.stream.mid') && d.text.contains('[diagram.stream.made]\nat = [30, 6]\n'), d.text
		assert d.text.contains('[diagram.stream.feed1]\nat = [2, 6]\n')
		assert 'made' in load(d.text)!.sheet.products()
	}
	// Added on nothing, no tag moves.
	mut d := open_doc(mut s, 'off.toml', start)
	step(mut s, mut d, '[{"op":"add","table":["unit","new"],"values":{"type":"valve","in":"","out":""}}]')!
	assert d.text.contains('[diagram.stream.mid]\nat = [30, 6]\n')
}

// Drawn on, a file of a later format than [diagram]'s keeps its own.
fn test_a_file_drawn_on_keeps_its_format() {
	mut s, _ := session()
	text := os.read_file(os.join_path(@VMODROOT, 'testdata', 'm13_dynamic', 'separator.toml'))!
	mut d := open_doc(mut s, 'separator.toml', text)
	got := step(mut s, mut d, '[{"op":"move","unit":"drum","at":[30,4]}]')!
	assert d.text.contains('format = 10\n') && d.text.contains('[diagram.unit.drum]')
	assert !got.notes.any(it.contains('format')), got.notes.str()
	load(d.text)!
}

fn test_open_ports_are_added_drawn_joined_and_opened() {
	mut s, _ := session()
	mut d := open_doc(mut s, 'reference.toml', file('reference.toml'))
	// A heater from the palette, dropped off every stream: format 1 has no
	// open port, and the move takes the file to format 9 in the same edit.
	step(mut s, mut d, '[{"op":"add","table":["unit","heater1"],"values":{"type":"heater","in":"","out":"","duty":"0 W"}},{"op":"move","unit":"heater1","at":[30,4]}]')!
	assert d.text.contains('format = 9')
	assert d.text.contains('[unit.heater1]\ntype = "heater"\nin = ""\nout = ""\nduty = "0 W"\n')
	mut l := load(d.text)!
	assert l.sheet.open_ports().map('${it.unit}.${it.port}') == ['heater1.in', 'heater1.out']
	params := json2.decode[json2.Any]('{"textDocument":{"uri":${str_json(d.uri)}}}')!
	got := json2.decode[json2.Any](s.flowsheet_request(params)!)!.as_map()
	heater := got['units']!.as_array().map(it.as_map()).filter(it['name']!.str() == 'heater1')[0]
	assert heater['ports']!.as_array().map(it.as_map()['stream']!.str()) == ['', '']
	assert '' !in got['products']!.as_array().map(it.str())
	// Its outlet joined to the mixer's recycle, opened first: a new stream,
	// one edit of two connects.
	step(mut s, mut d, '[{"op":"connect","unit":"mixer","port":"in","index":1,"stream":""}]')!
	assert d.text.contains('in = ["feed", ""]')
	l = load(d.text)!
	assert l.sheet.open_ports().map('${it.unit}.${it.port}') == ['mixer.in2', 'heater1.in',
		'heater1.out']
	step(mut s, mut d, '[{"op":"connect","unit":"heater1","port":"out","stream":"warm"},{"op":"connect","unit":"mixer","port":"in","index":1,"stream":"warm"}]')!
	l = load(d.text)!
	assert l.sheet.open_ports().map('${it.unit}.${it.port}') == ['heater1.in']
	// The pump's outlet, recycle, now goes nowhere: a product.
	again := json2.decode[json2.Any](s.flowsheet_request(params)!)!.as_map()
	assert 'recycle' in again['products']!.as_array().map(it.str())
	// Opening the valve's outlet would leave the second drum's inlet from
	// nowhere: refused, the text unchanged.
	if _ := s.edit(d.uri, ops('[{"op":"connect","unit":"valve","port":"out","stream":""}]')) {
		assert false, 'a stream from nowhere was made'
	} else {
		assert err.msg().contains('let down'), err.msg()
	}
	// Removed with the connect that bridges it, as the diagram's delete
	// sends it: the mixer takes the heater's inlet, an open port.
	step(mut s, mut d, '[{"op":"remove","key":["unit","heater1"]},{"op":"connect","unit":"mixer","port":"in","index":1,"stream":""}]')!
	assert !d.text.contains('heater1')
	l = load(d.text)!
	assert l.sheet.open_ports().map('${it.unit}.${it.port}') == ['mixer.in2']
	// An open outlet with every inlet joined is no product: tail takes the
	// second drum's product, and its own outlet is open.
	mut e := open_doc(mut s, 'tail.toml', file('reference.toml').replace('format = 1', 'format = 9') +
		'\n[unit.tail]\ntype = "heater"\nin = "product"\nout = ""\nduty = "0 W"\n\n[unit.spare]\ntype = "heater"\nin = ""\nout = ""\nduty = "0 W"\n\n[diagram.stream.feed]\nat = [2, 10]\n\n[diagram.stream.gas]\nbends = [[5, 10]]\n')
	// A unit removed with its outlet open takes no other stream's drawing.
	step(mut s, mut e, '[{"op":"remove","key":["unit","spare"]}]')!
	assert !e.text.contains('spare')
	assert e.text.contains('[diagram.stream.feed]\nat = [2, 10]\n')
	assert e.text.contains('[diagram.stream.gas]\nbends = [[5, 10]]\n')
	// Spare gone, no inlet is open: tail's open outlet is still no product.
	tail := json2.decode[json2.Any](s.flowsheet_request(json2.decode[json2.Any]('{"textDocument":{"uri":${str_json(e.uri)}}}')!)!)!.as_map()['products']!.as_array().map(it.str())
	assert '' !in tail && 'product' !in tail && 'gas' in tail, '${tail}'
}

// A column's feeds may be written in `in = [...]`: each feed's port is then
// that list's element, as Section.bind reads it, for the diagram's connect
// and an open port's mark alike (found by the open ports' planted
// mistakes: the port's own key was named, which the file doesn't have).
fn test_a_columns_feed_in_a_list_is_its_element() {
	mut s, _ := session()
	text := file('depropanizer.toml').replace('format = 6', 'format = 9').replace('feed = "feed"\n',
		'in = [""]\n') + '\n[unit.pre]\ntype = "heater"\nin = "feed"\nout = ""\nduty = "0 W"\n'
	mut d := open_doc(mut s, 'depropanizer.toml', text)
	params := json2.decode[json2.Any]('{"textDocument":{"uri":${str_json(d.uri)}}}')!
	got := json2.decode[json2.Any](s.flowsheet_request(params)!)!.as_map()
	column := got['units']!.as_array().map(it.as_map()).filter(it['name']!.str() == 'column')[0]
	feed := column['ports']!.as_array().map(it.as_map())[0]
	assert feed['name']!.str() == 'feed'
	assert feed['stream']!.str() == ''
	assert feed['key']!.str() == 'in' && feed['index']!.int() == 0
	// Its open port marked at its "" in the list.
	st := s.state(d.uri) or { panic('no state') }
	assert st.checked.clean
	open := st.checked.diagnostics.filter(it.message.starts_with('port feed is open'))
	assert open.len == 1
	assert d.text[open[0].start..open[0].end] == '""'
	assert d.text[open[0].start - 6..open[0].end] == 'in = [""'
	// Joined as the diagram joins an open outlet to an open inlet: into the
	// list, and the column's file reads the same.
	step(mut s, mut d, '[{"op":"connect","unit":"pre","port":"out","stream":"hot"},{"op":"connect","unit":"column","port":"in","index":0,"stream":"hot"}]')!
	assert d.text.contains('in = ["hot"]')
	assert !d.text.contains('\nfeed = "hot"')
	l := load(d.text)!
	assert l.sheet.open_ports().len == 0
	assert l.sheet.units.filter(it.unit.name == 'column')[0].inlets == ['hot']
}
