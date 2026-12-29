module service

import columns
import components
import json2
import os
import reactors
import flowsheet
import toml

// The language features (M14 step 3, criterion 5): tokens by what each key
// was read as, hover, completion, definitions and references, the outline.

const sheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')

fn session() (&Server, &Recorder) {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	mut rec := &Recorder{}
	mut s := new_server(mut rec,
		makers: makers
		db:     components.open(components.data_root(), []string{}) or { panic(err) }
	)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{},"initializationOptions":{"units":"engineering"}}}')
	return s, rec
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

// toks is each token as its text and type's name.
fn toks(text string, st &State) []string {
	return semantic_tokens(text, st).map('${text[it.start..it.end]}:${token_types[it.typ]}${if it.mods > 0 {
		'+reading'
	} else {
		''
	}}')
}

// within is the tokens inside the first string value holding needle.
fn within(text string, st &State, needle string) []string {
	at := text.index(needle) or { panic('no ${needle}') }
	end := at + needle.len
	return semantic_tokens(text, st).filter(it.start >= at && it.end <= end).map('${text[it.start..it.end]}:${token_types[it.typ]}${if it.mods > 0 {
		'+reading'
	} else {
		''
	}}')
}

fn test_tokens_follow_what_each_key_was_read_as() {
	mut s, _ := session()
	text := file('methanol.toml')
	uri := opened(mut s, 'methanol.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean
	// A reading: in, and the unit after it, read on its scale.
	assert within(text, st, '"0.85 - 0.0018*(T in degC)"') == ['0.85:number', '-:operator',
		'0.0018:number', '*:operator', '(:operator', 'T:variable', 'in:keyword',
		'degC:unitOfMeasure+reading', '):operator']
	// A quantity, a stream, a species and a chemical equation.
	assert within(text, st, '"1500 kg/h"') == ['1500:number', 'kg/h:unitOfMeasure']
	assert within(text, st, 'in = "syngas"') == ['in:property', 'syngas:stream']
	assert within(text, st, 'key = "carbon monoxide"') == ['key:property', 'carbon monoxide:species']
	assert within(text, st, '"CO + 2 H2 = CH3OH"') == ['CO:species', '+:operator', '2:number',
		'H2:species', '=:operator', 'CH3OH:species']
	// A table by component: its keys are species.
	assert within(text, st, '{ "carbon monoxide" = 0.2, hydrogen = 0.8 }') == [
		'"carbon monoxide":species',
		'hydrogen:species',
	]
	// Tokens are in order and never overlap.
	all := semantic_tokens(text, st)
	for k in 1 .. all.len {
		assert all[k - 1].end <= all[k].start
	}
}

fn test_a_bracketed_unit_is_a_unit_and_in_a_reading() {
	mut s, _ := session()
	base := file('methanol.toml')
	// [in] is inches after a number; in after a value reads it on a scale.
	text := base.replace('"0.85 - 0.0018*(T in degC)"', '"0.85 - 0.0018*(T in [degC]) + 0*(2 [in]/(1 m))"')
	uri := opened(mut s, 'methanol.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean, '${st.checked.diagnostics}'
	got := within(text, st, '"0.85 - 0.0018*(T in [degC]) + 0*(2 [in]/(1 m))"')
	assert 'in:keyword' in got
	assert 'degC:unitOfMeasure+reading' in got
	assert 'in:unitOfMeasure' in got, '${got}'
	assert got.filter(it == 'in:keyword').len == 1
}

fn test_tokens_survive_a_failed_load_from_the_last_clean_one() {
	mut s, _ := session()
	text := file('methanol.toml')
	uri := opened(mut s, 'methanol.toml', text)
	// Checked once clean, as publishing its diagnostics does.
	first := s.state(uri) or { panic('no state') }
	assert first.checked.clean
	// The model misspelt: the load stops before the units, whose keys keep
	// what the clean load read them as.
	broken := text.replace('equation = "PR"', 'equation = "PQ"')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(uri)},"version":2},"contentChanges":[{"text":${str_json(broken)}}]}}')
	st := s.state(uri) or { panic('no state') }
	assert !st.checked.clean
	got := within(broken, st, '"0.85 - 0.0018*(T in degC)"')
	assert 'degC:unitOfMeasure+reading' in got, '${got} ${st.reads.current.list.len}'
}

fn test_every_flowsheets_tokens_are_in_its_values() {
	mut s, _ := session()
	mut files := os.ls(sheets) or { panic(err) }
	files.sort()
	mut n := 0
	for name in files.filter(it.ends_with('.toml')) {
		text := file(name)
		uri := opened(mut s, name, text)
		st := s.state(uri) or { panic('no state') }
		if !st.checked.clean {
			continue
		}
		n++
		all := semantic_tokens(text, st)
		for k, t in all {
			assert 0 <= t.start && t.start < t.end && t.end <= text.len, '${name}: ${t}'
			if k > 0 {
				assert all[k - 1].end <= t.start, '${name}: ${all[k - 1]} ${t}'
			}
		}
		// LSP's encoding takes them all, five numbers each.
		doc := s.docs[uri] or { panic('no doc') }
		assert encode(&doc, all, .utf16).len == 5 * all.len
		// Every expression read as one is coloured whole, to its last rune,
		// so the parser read all of it.
		for sp in st.checked.spans {
			r := read_of(st.reads, sp.path) or { continue }
			if r.kind == .expression && sp.value == .text {
				_, b, _ := string_content(text, sp)
				mut e := b
				for e > sp.start && text[e - 1] == ` ` {
					e--
				}
				assert all.any(it.end == e), '${name}: ${sp.path} not coloured to its end'
			}
		}
	}
	assert n >= 14
}

fn test_hover_explains_quantities_units_and_readings() {
	mut s, _ := session()
	text := file('methanol.toml')
	uri := opened(mut s, 'methanol.toml', text)
	// The feed's T, in SI and the session's units (engineering: °C).
	t := s.hover(uri, (text.index('"320 degC"') or { 0 }) + 2) or { panic('no hover') }
	assert t.text == '**320 degC** = 593.15 K = 320 degC, a temperature', t.text
	assert text[t.start..t.end] == '320 degC'
	// Its key: what it's read as, and its value.
	k := s.hover(uri, text.index('T = "320') or { 0 }) or { panic('no hover') }
	assert k.text.starts_with('**T**: a temperature'), k.text
	// A flow converts by the session's set.
	f := s.hover(uri, (text.index('"1500 kg/h"') or { 0 }) + 1) or { panic('no hover') }
	assert f.text == '**1500 kg/h** = 0.416667 kg/s = 1500 kg/h, a mass flow', f.text
	// A reading's unit: its scale.
	at := text.index('degC)"') or { panic('no reading') }
	r := s.hover(uri, at) or { panic('no hover') }
	assert r.text.starts_with("**in degC**: the value read on degC's scale"), r.text
	assert r.text.contains('− 273.15'), r.text
	// A stream: its ends.
	st := s.hover(uri, (text.index('"product"') or { 0 }) + 1) or { panic('no hover') }
	assert st.text == '**stream product**\n\nfrom reactor (out)', st.text
	// A component: its record.
	c := s.hover(uri, (text.index('key = "carbon monoxide"') or { 0 }) + 8) or { panic('no hover') }
	assert c.text.contains('CAS 630-08-0'), c.text
}

fn test_hover_explains_a_number_with_its_unit_and_a_constant() {
	mut s, _ := session()
	base := file('methanol.toml')
	text := base.replace('"0.85 - 0.0018*(T in degC)"', '"0.85 - 0*R*T/(240.1 kJ/mol)"')
	uri := opened(mut s, 'methanol.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean, '${st.checked.diagnostics}'
	n := s.hover(uri, text.index('240.1') or { 0 }) or { panic('no hover') }
	assert n.text == '**240.1 kJ/mol** = 240100 J/mol, a molar enthalpy', n.text
	u := s.hover(uri, text.index('kJ/mol)') or { 0 }) or { panic('no hover') }
	assert u.text == '**kJ/mol**: a molar enthalpy, 1 kJ/mol = 1000 J/mol', u.text
	r := s.hover(uri, text.index('R*T') or { 0 }) or { panic('no hover') }
	assert r.text.starts_with('**R**: the molar gas constant'), r.text
}

fn item_labels(items []Item) []string {
	return items.map(it.label)
}

fn test_completion_offers_a_units_keys_and_values() {
	mut s, _ := session()
	base := file('methanol.toml')
	// A new heater: after its type, the keys a heater reads.
	text := base + '\n[unit.warm]\ntype = "heater"\nin = "product"\nout = "hot"\n\n'
	uri := opened(mut s, 'methanol.toml', text)
	keys := item_labels(s.complete(uri, text.len - 1))
	for k in ['outlet_T', 'delta_T', 'duty', 'outlet_vapour_fraction', 'pressure_drop', 'model'] {
		assert k in keys, '${k} not in ${keys}'
	}
	assert 'in' !in keys && 'type' !in keys
	// One of a choice given, the others go.
	given := text + 'duty = "1 kW"\n'
	uri2 := opened(mut s, 'methanol2.toml', given)
	left := item_labels(s.complete(uri2, given.len))
	assert 'outlet_T' !in left && 'pressure_drop' in left, '${left}'
	// A type's value: the unit types.
	at := text.index('"heater"') or { 0 }
	types := item_labels(s.complete(uri, at + 1))
	assert 'heater' in types && 'pfr' in types && 'column' in types
	// A port's value: the streams.
	streams := item_labels(s.complete(uri, (text.index('in = "product"') or { 0 }) + 6))
	assert streams == ['syngas', 'product', 'hot'], '${streams}'
	// A key that names a component.
	comps := item_labels(s.complete(uri, (text.index('key = "carbon') or { 0 }) + 7))
	assert comps == ['carbon monoxide', 'hydrogen', 'methanol']
}

fn test_completion_after_in_offers_units_of_the_dimension() {
	mut s, _ := session()
	base := file('methanol.toml')
	text := base.replace('"0.85 - 0.0018*(T in degC)"', '"0.85 - 0.0018*(T in "')
	_ = text
	// The string as typed so far, closed: T in |.
	typed := base.replace('"0.85 - 0.0018*(T in degC)"', '"0.85 - 0.0018*(T in )"')
	uri := opened(mut s, 'methanol.toml', typed)
	at := (typed.index('(T in )') or { 0 }) + 6
	units := item_labels(s.complete(uri, at))
	assert 'degC' in units && 'K' in units && 'degF' in units, '${units}'
	assert 'bar' !in units && 'kg/h' !in units
	// A quantity's unit, after its number: units of its dimension.
	p := base.index('"30 bar"') or { 0 }
	pressures := item_labels(s.complete(uri, p + 4))
	assert 'bar' in pressures && 'psi' in pressures && 'degC' !in pressures
	// Names in an expression: constants, functions, T.
	names := item_labels(s.complete(uri, (typed.index('0.85 -') or { 0 }) + 1))
	for n in ['R', 'exp', 'T', 'in'] {
		assert n in names
	}
}

fn test_definitions_and_references_of_streams_and_units() {
	mut s, _ := session()
	text := file('reference.toml')
	uri := opened(mut s, 'reference.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean
	all := occurrences(text, st)
	// Every stream that's used is defined once: at its feed, or at the
	// outlet that makes it.
	mut defined := map[string]int{}
	for o in all {
		if o.defines && o.kind == .stream {
			defined[o.name]++
		}
	}
	for o in all {
		if o.kind == .stream {
			assert defined[o.name] == 1, '${o.name}: ${defined[o.name]}'
		}
	}
	// From a use to its definition: an outlet's value.
	for o in all.filter(it.kind == .stream && !it.defines) {
		d := s.definition_of(uri, o.start) or { panic('no definition of ${o.name}') }
		assert text[d.start..d.end] == o.name
		refs := s.references_of(uri, d.start, true)
		assert refs.any(it.start == o.start)
		assert refs.filter(it.defines).len == 1
	}
}

fn test_a_unit_is_referred_to_by_a_specs_names() {
	mut s, _ := session()
	text := file('compression_dwsim.toml')
	uri := opened(mut s, 'compression_dwsim.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean, '${st.checked.diagnostics}'
	units := occurrences(text, st).filter(it.kind == .unit)
	// Each unit is defined by its header; a spec's vary and until name some.
	for u in units.filter(it.defines) {
		assert text[u.start - 5..u.start] == 'unit.'
	}
	used := units.filter(!it.defines)
	assert used.len > 0
	for u in used {
		d := s.definition_of(uri, u.start) or { panic('no definition of ${u.name}') }
		assert d.name == u.name && d.defines
	}
}

fn test_the_outline_is_the_model_trees_sections() {
	mut s, _ := session()
	text := file('reference.toml')
	uri := opened(mut s, 'reference.toml', text)
	st := s.state(uri) or { panic('no state') }
	tree := outline(text, st)
	assert tree.map(it.name)[..2] == ['Basis', 'Flowsheet']
	sheet := tree[1]
	units := sheet.children.filter(it.kind == s_class)
	assert units.len > 0
	for u in units {
		assert u.detail != '', '${u.name} has no type'
		assert u.start <= u.sel_from && u.sel_to <= u.end
		assert text[u.sel_from..u.sel_to] == u.name
	}
}

// M13's tables are among the analyses, each by its own name.
fn test_the_outline_has_controllers_runs_and_reconciliations() {
	mut s, _ := session()
	for path, want in {
		'm13_dynamic/separator.toml': ['pressure', 'level', 'quiet', 'step']
		'm13_reconcile/plant.toml':   ['monday', 'tuesday', 'wednesday']
	} {
		text := os.read_file(os.join_path(@VMODROOT, 'testdata', path))!
		uri := opened(mut s, path.all_after('/'), text)
		st := s.state(uri) or { panic('no state') }
		of := outline(text, st).filter(it.name == 'Analysis')
		assert of.len == 1
		assert of[0].children.map(it.name) == want
		assert of[0].children.all(it.kind == s_function)
	}
}

fn test_the_methods_answer_in_lsps_shapes() {
	mut s, rec := session()
	text := file('methanol.toml')
	uri := opened(mut s, 'methanol.toml', text)
	n := rec.messages.len
	td := '"textDocument":{"uri":${str_json(uri)}}'
	at := s.docs[uri] or { panic('') }.position_in(text.index('"syngas"') or { 0 } + 2, .utf16)
	pos := '"position":{"line":${at.line},"character":${at.character}}'
	for method in ['textDocument/semanticTokens/full', 'textDocument/documentSymbol'] {
		s.handle('{"jsonrpc":"2.0","id":1,"method":"${method}","params":{${td}}}')
	}
	for method in ['textDocument/hover', 'textDocument/completion', 'textDocument/definition',
		'textDocument/references'] {
		s.handle('{"jsonrpc":"2.0","id":2,"method":"${method}","params":{${td},${pos},"context":{"includeDeclaration":true}}}')
	}
	got := rec.messages[n..].map((json2.decode[json2.Any](it) or { panic(it) }).as_map())
	assert got.len == 6
	for g in got {
		assert 'result' in g, '${g}'
	}
	data := (got[0]['result'] or { panic('') }).as_map()['data'] or { panic('') }
	assert data.as_array().len % 5 == 0 && data.as_array().len > 0
	hover := (got[2]['result'] or { panic('') }).as_map()
	assert (hover['contents'] or { panic('') }).as_map()['kind'] or { panic('') }.str() == 'markdown'
	location := (got[4]['result'] or { panic('') }).as_map()
	assert (location['uri'] or { panic('') }).str() == uri
	assert (got[5]['result'] or { panic('') }).as_array().len >= 2
	// initialize's legend is the tokens' types.
	s2, rec2 := session()
	_ = s2
	init := (json2.decode[json2.Any](rec2.messages[0]) or { panic('') }).as_map()
	caps := (init['result'] or { panic('') }).as_map()['capabilities'] or { panic('') }.as_map()
	legend := (caps['semanticTokensProvider'] or { panic('') }).as_map()['legend'] or { panic('') }.as_map()
	assert (legend['tokenTypes'] or { panic('') }).as_array().map(it.str()) == token_types
}

fn test_an_unknown_unit_set_is_refused() {
	mut rec := &Recorder{}
	mut s := new_server(mut rec)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{},"initializationOptions":{"units":"imperial"}}}')
	assert rec.messages[0].contains('no unit set imperial')
	assert !s.initialized
}

// Every key of every unit in the test files, reactors and columns too, is
// one completion offers: its type's probe finds it, or it's the loaded
// unit's own port (a column's feeds and draws).
fn test_completion_knows_every_unit_key_in_the_test_files() {
	mut s, _ := session()
	mut files := os.walk_ext(os.join_path(@VMODROOT, 'testdata'), '.toml')
	files.sort()
	mut checked := 0
	mut kinds := map[string]bool{}
	for f in files {
		text := os.read_file(f) or { continue }
		l := flowsheet.load_text(text, dir: os.dir(f), makers: s.makers, db: s.db) or {
			continue
		}
		doc := toml.parse_text(text) or { continue }
		units := doc.value('unit')
		if units is toml.Null {
			continue
		}
		for name, u in units.as_map() {
			t := u.as_map()
			kind := (t['type'] or { continue }).string()
			kinds[kind] = true
			keys := flowsheet.unit_keys(kind, s.makers, l.context).map(it.key)
			mut ports := []string{}
			for x in l.sheet.units {
				if x.unit.name == name {
					ports << x.unit.inlet_ports()
					ports << x.unit.outlet_ports()
				}
			}
			for k, _ in t {
				assert k in keys || k in ports, '${f}: ${name} (${kind}) has ${k}, which its probe misses'
				checked++
			}
		}
	}
	assert checked > 300
	for k in ['pfr', 'gibbs_reactor', 'conversion_reactor', 'column', 'shortcut_column'] {
		assert kinds[k], '${k} in no test file'
	}
}

// decoded is LSP's relative tokens made absolute: line, character, length.
fn decoded(data []int) [][]int {
	mut out := [][]int{}
	mut line, mut ch := 0, 0
	for k := 0; k + 4 < data.len; k += 5 {
		if data[k] > 0 {
			line += data[k]
			ch = data[k + 1]
		} else {
			ch += data[k + 1]
		}
		out << [line, ch, data[k + 2], data[k + 3], data[k + 4]]
	}
	return out
}

// The encoding decodes back to each token's own place and length, in
// UTF-16 and UTF-8, with CRLF lines and a non-ASCII expression.
fn test_the_encoding_decodes_to_each_tokens_place() {
	mut s, _ := session()
	base := file('methanol.toml').replace('"0.85 - 0.0018*(T in degC)"', '"0.85 − 0.0018·(T in degC)"')
	text := base.replace('\n', '\r\n')
	uri := opened(mut s, 'methanol.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean, '${st.checked.diagnostics}'
	doc := s.docs[uri] or { panic('no document') }
	all := semantic_tokens(text, st)
	assert all.len > 20
	for enc in [Encoding.utf16, .utf8] {
		got := decoded(encode(doc, all, enc))
		assert got.len == all.len
		for k, t in all {
			p := doc.position_in(t.start, enc)
			q := doc.position_in(t.end, enc)
			assert got[k] == [p.line, p.character, q.character - p.character, t.typ, t.mods]
			assert !text[t.start..t.end].contains('\r')
		}
	}
	// · and − are one UTF-16 unit and two UTF-8 bytes.
	k := all.index(all.filter(text[it.start..it.end] == '·')[0])
	assert decoded(encode(doc, all, .utf16))[k][2] == 1
	assert decoded(encode(doc, all, .utf8))[k][2] == 2
	// A token across lines is cut at each, its CR left out.
	two := new_document('x', 1, 'ab\r\ncd')
	assert encode(two, [Tok{0, 6, 3, 0}], .utf16) == [0, 0, 2, 3, 0, 1, 0, 2, 3, 0]
}

// An escape in a string is one character of the value but all its bytes
// in the text: the tokens after it keep their places.
fn test_an_escape_moves_no_token() {
	mut s, _ := session()
	base := file('methanol.toml')
	text := base.replace('"0.85 - 0.0018*(T in degC)"', '"0.85 -\\t0.0018*(T \\u0069n degC)"')
	uri := opened(mut s, 'methanol.toml', base)
	clean := s.state(uri) or { panic('no state') }
	assert clean.checked.clean
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(uri)},"version":2},"contentChanges":[{"text":${str_json(text)}}]}}')
	st := s.state(uri) or { panic('no state') }
	assert within(text, st, '"0.85 -\\t0.0018*(T \\u0069n degC)"') == ['0.85:number', '-:operator',
		'0.0018:number', '*:operator', '(:operator', 'T:variable', '\\u0069n:keyword',
		'degC:unitOfMeasure+reading', '):operator']
}

// A quantity's number takes its sign and exponent.
fn test_a_quantitys_number_is_coloured_to_its_end() {
	mut s, _ := session()
	text := file('methanol.toml').replace('"320 degC"', '"-5.0e1 degC"').replace('"30 bar"',
		'"3.0e+1  bar "')
	uri := opened(mut s, 'methanol.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert within(text, st, '"-5.0e1 degC"') == ['-5.0e1:number', 'degC:unitOfMeasure']
	assert within(text, st, '"3.0e+1  bar "') == ['3.0e+1:number', 'bar:unitOfMeasure']
}

// After in, a dotted name's units and a bare P's.
fn test_completion_after_in_knows_a_variables_dimension() {
	mut s, _ := session()
	base := file('methanol.toml')
	cases := [['(reactor.duty in )', 'kW', 'bar'], ['(P in )', 'bar', 'kW'],
		['(syngas.T in )', 'degC', 'kW']]
	// The variables are the last clean load's: the text as typed doesn't load.
	uri := opened(mut s, 'methanol.toml', base)
	clean := s.state(uri) or { panic('no state') }
	assert clean.checked.clean
	for k, c in cases {
		typed := base.replace('"0.85 - 0.0018*(T in degC)"', '"0.85 - 0*${c[0]}"')
		s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(uri)},"version":${k + 2}},"contentChanges":[{"text":${str_json(typed)}}]}}')
		at := (typed.index(c[0]) or { panic(c[0]) }) + c[0].len - 1
		units := item_labels(s.complete(uri, at))
		assert c[1] in units && c[2] !in units, '${c[0]}: ${units}'
	}
}

// includeDeclaration counts the definition, or leaves it out.
fn test_references_with_and_without_the_declaration() {
	mut s, rec := session()
	text := file('methanol.toml')
	uri := opened(mut s, 'methanol.toml', text)
	at := s.docs[uri] or { panic('') }.position_in((text.index('in = "syngas"') or { 0 }) + 7,
		.utf16)
	mut counts := []int{}
	for decl in [true, false] {
		n := rec.messages.len
		s.handle('{"jsonrpc":"2.0","id":3,"method":"textDocument/references","params":{"textDocument":{"uri":${str_json(uri)}},"position":{"line":${at.line},"character":${at.character}},"context":{"includeDeclaration":${decl}}}}')
		got := (json2.decode[json2.Any](rec.messages[n]) or { panic('') }).as_map()
		counts << (got['result'] or { panic('') }).as_array().len
	}
	// syngas: its feed's header and the reactor's inlet.
	assert counts == [2, 1]
}

// The outline's JSON nests each section's items as children.
fn test_the_outline_json_has_its_children() {
	mut s, rec := session()
	text := file('methanol.toml')
	uri := opened(mut s, 'methanol.toml', text)
	n := rec.messages.len
	s.handle('{"jsonrpc":"2.0","id":4,"method":"textDocument/documentSymbol","params":{"textDocument":{"uri":${str_json(uri)}}}}')
	got := (json2.decode[json2.Any](rec.messages[n]) or { panic('') }).as_map()
	tree := (got['result'] or { panic('') }).as_array().map(it.as_map())
	mut names := map[string][]string{}
	for g in tree {
		kids := (g['children'] or { panic('') }).as_array().map((it.as_map()['name'] or {
			panic('')
		}).str())
		names[(g['name'] or { panic('') }).str()] = kids
	}
	assert 'reactor' in names['Flowsheet'], '${names}'
	assert 'syngas' in names['Flowsheet'], '${names}'
	assert 'synthesis' in names['Basis'], '${names}'
}

// A bound's quantity is read as the key's own: hover names its dimension.
fn test_hover_on_a_bound_names_its_dimension() {
	mut s, _ := session()
	text := file('compression_dwsim.toml')
	uri := opened(mut s, 'compression_dwsim.toml', text)
	h := s.hover(uri, (text.index('"1.5 bar"') or { 0 }) + 1) or { panic('no hover') }
	assert h.text == '**1.5 bar** = 150000 Pa = 1.5 bar, a pressure', h.text
}

// A spec's equation: its sides and the relation between them; a reading in a
// gauge unit says its offset.
fn test_a_specs_equation_is_coloured() {
	mut s, _ := session()
	text := file('reference.toml').replace('format = 1', 'format = 3') +
		'\n[spec.gas]\nvary = "unit.cooler.outlet_T"\nbetween = ["200 K", "260 K"]\nuntil = "gas.F = 60 mol/s"\n\n[spec.drop]\nvary = "unit.valve.outlet_P"\nbetween = ["2 bar", "20 bar"]\nuntil = "(product.P in psig) = 60"\n'
	uri := opened(mut s, 'reference.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean, '${st.checked.diagnostics}'
	assert within(text, st, '"gas.F = 60 mol/s"') == ['gas:namespace', 'F:variable', '=:operator',
		'60:number', 'mol/s:unitOfMeasure']
	r := s.hover(uri, text.index('psig)') or { panic('no reading') }) or { panic('no hover') }
	assert r.text.contains('x = (v − 101325)'), r.text
}

// A family's member is a component.
fn test_a_member_is_a_species() {
	mut s, _ := session()
	text := file('series.toml')
	uri := opened(mut s, 'series.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean, '${st.checked.diagnostics}'
	got := within(text, st, 'maximize = "product.n[isopentane]"')
	assert 'isopentane:species' in got, '${got}'
}

// A feed no unit takes yet is still a stream to offer.
fn test_a_new_feed_is_offered() {
	mut s, _ := session()
	text := file('methanol.toml') + '\n[feed.spare]\nT = "300 K"\n'
	uri := opened(mut s, 'methanol.toml', text)
	streams := item_labels(s.complete(uri, (text.index('in = "syngas"') or { 0 }) + 6))
	assert 'spare' in streams, '${streams}'
}

// Inside a member's brackets, the components; after them, the names.
fn test_completion_inside_and_after_a_members_brackets() {
	mut s, _ := session()
	text := file('methanol_study.toml')
	uri := opened(mut s, 'methanol_study.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean
	inside := item_labels(s.complete(uri, (text.index('syngas.n[CO]') or { 0 }) + 9))
	assert 'carbon monoxide' in inside, '${inside}'
	after := item_labels(s.complete(uri, (text.index('syngas.n[CO] -') or { 0 }) + 13))
	assert 'carbon monoxide' !in after && 'exp' in after, '${after}'
}

// An estimate's header names a stream an outlet defines; a dotted scope in
// an expression names a unit; a cursor just after a name is on it.
fn test_estimates_scopes_and_a_cursor_after_a_name() {
	mut s, _ := session()
	text := file('cat1.toml')
	uri := opened(mut s, 'cat1.toml', text)
	st := s.state(uri) or { panic('no state') }
	assert st.checked.clean, '${st.checked.diagnostics}'
	all := occurrences(text, st)
	estimates := all.filter(it.start >= 9 && text[it.start - 9..it.start] == 'estimate.')
	assert estimates.len > 0
	for e in estimates {
		assert !e.defines, e.name
		d := s.definition_of(uri, e.start) or { panic('no definition of ${e.name}') }
		assert d.start != e.start && d.defines
	}
	used := all.filter(it.kind == .stream && !it.defines)
	d := s.definition_of(uri, used[0].end) or { panic('nothing at the end of ${used[0].name}') }
	assert d.name == used[0].name
	text2 := file('compression_dwsim.toml')
	uri2 := opened(mut s, 'compression_dwsim.toml', text2)
	st2 := s.state(uri2) or { panic('no state') }
	from := text2.index('minimize = "c1.work + c2.work"') or { panic('no minimize') }
	scoped := occurrences(text2, st2).filter(it.start > from && it.start < from + 30)
	assert scoped.map('${it.kind}:${it.name}') == ['unit:c1', 'unit:c2']
}

// The outline's ranges end at their last text, not the blank lines after.
fn test_the_outlines_ranges_end_at_their_text() {
	mut s, _ := session()
	text := file('reference.toml')
	uri := opened(mut s, 'reference.toml', text)
	st := s.state(uri) or { panic('no state') }
	for g in outline(text, st) {
		for c in g.children {
			assert text[c.end - 1] !in [` `, `\t`, `\n`, `\r`], c.name
		}
	}
}

// A document's check is made once a version.
fn test_a_check_is_made_once_a_version() {
	mut s, _ := session()
	uri := opened(mut s, 'methanol.toml', file('methanol.toml'))
	first := voidptr((s.state(uri) or { panic('no state') }).checked.reads)
	again := voidptr((s.state(uri) or { panic('no state') }).checked.reads)
	assert first == again
}

// An open port (format 9, the owner's notes of 2026-12-23): its "" says
// what it is and what to do, and its unit's header shows it open.
fn test_hover_on_an_open_port() {
	mut s, _ := session()
	text := file('reference.toml').replace('format = 1', 'format = 9').replace('in = ["feed", "recycle"]',
		'in = ["feed", ""]').replace('out = "recycle"', 'out = ""')
	uri := opened(mut s, 'reference.toml', text)
	at := (text.index('"feed", ""') or { panic('no list') }) + 8
	h := s.hover(uri, at) or { panic('no hover') }
	assert h.text.starts_with('**an open port**'), h.text
	assert text[h.start..h.end] == '""', text[h.start..h.end]
	u := s.hover(uri, (text.index('[unit.mixer]') or { 0 }) + 6) or { panic('no hover') }
	assert u.text == '**unit mixer**\n\nin: feed, (open)\n\nout: mixed', u.text
	// A port with its stream is the stream's.
	p := s.hover(uri, (text.index('"feed", ""') or { 0 }) + 1) or { panic('no hover') }
	assert p.text.starts_with('**stream feed**'), p.text
}
