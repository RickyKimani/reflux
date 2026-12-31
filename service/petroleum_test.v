module service

import columns
import components
import json2
import os

// Petroleum cuts and distillation curves (M16's steps 9 and 10) in the application's
// service: each named wherever the file names it, put in, renamed and taken out; what
// they are, hovered and in the Components editor's list; what completion offers.

const oil_uri = 'file:///oil.toml'

const oil_doc = '
format = 11

[components]
names = ["methane", "naphtha", "n-butane", "residue"]

[cut.residue]
boiling_point = "420 degC"
api_gravity = 20.65

[assay.naphtha]
kind = "D86"
distilled = ["0 %", "10 %", "30 %", "50 %", "70 %", "90 %", "95 %"]
temperatures = ["45 degC", "62 degC", "85 degC", "108 degC", "134 degC", "165 degC", "178 degC"]
specific_gravity = 0.74
cuts = 3

[model]
equation = "PR"
kij_overrides = [{ a = "methane", b = "naphtha", k = 0.03 }, { a = "naphtha_2", b = "residue", k = 0.01 }]

[feed.crude]
T = "150 degC"
P = "3 bar"
molar_flows = { methane = "1 mol/s", n-butane = "2 mol/s", naphtha = "10 mol/s", residue = "5 mol/s" }

[unit.drum]
type = "flash_drum"
in = "crude"
vapour = "gas"
liquid = "oil"
T = "430 K"

[study.oil]
vary = [{ key = "feed.crude.molar_flows.naphtha", values = ["9 mol/s", "11 mol/s"] }]
report = { light = "gas.n[naphtha] + gas.n[naphtha_1]", heavy = "oil.y[residue]" }

[study.heavier]
vary = [{ key = "cut.residue.boiling_point", values = ["410 degC", "430 degC"] }]
report = { heavy = "oil.n[residue]" }

[study.curve]
vary = [{ key = "assay.naphtha.temperatures[3]", values = ["108 degC", "110 degC"] }]
report = { light = "gas.F" }
'.trim_left('\n')

struct OilDoc {
mut:
	s       &Server
	rec     &Recorder
	text    string
	version int = 1
}

fn oil_opened(text string) OilDoc {
	mut rec := &Recorder{}
	mut s := new_server(mut rec,
		db:     components.open(components.data_root(), []string{}) or { panic(err) }
		makers: columns.makers()
	)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"${oil_uri}","version":1,"text":${str_json(text)}}}}')
	return OilDoc{
		s:    s
		rec:  rec
		text: text
	}
}

fn (mut d OilDoc) now(text string) {
	d.text = text
	d.version++
	d.s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"${oil_uri}","version":${d.version}},"contentChanges":[{"text":${str_json(text)}}]}}')
}

fn (mut d OilDoc) edit(ops string) ![]string {
	got := d.s.edit(oil_uri, json2.decode[json2.Any](ops)! as []json2.Any)!
	d.now(apply_edits(d.text, got.edits))
	return got.notes
}

// refused is why an edit isn't made, which leaves the text as it was.
fn (mut d OilDoc) refused(ops string) string {
	was := d.text
	d.edit(ops) or {
		assert d.text == was
		return err.msg()
	}
	return 'made'
}

fn (mut d OilDoc) clean() bool {
	st := d.s.state(oil_uri) or { return false }
	for x in st.checked.diagnostics {
		eprintln('${x.severity}: ${x.message}')
	}
	return st.checked.clean && st.checked.diagnostics.len == 0
}

fn (mut d OilDoc) asked(method string) map[string]json2.Any {
	d.s.handle('{"jsonrpc":"2.0","id":7,"method":"${method}","params":{"textDocument":{"uri":"${oil_uri}"}}}')
	last := json2.decode[json2.Any](d.rec.messages.last()) or { panic(err) }
	return (last.as_map()['result'] or { panic(d.rec.messages.last()) }).as_map()
}

fn (mut d OilDoc) hovered(part string, into int) string {
	at := d.text.index(part) or { panic(part) }
	h := d.s.hover(oil_uri, at + into) or { return '' }
	return h.text
}

// A curve renamed is renamed wherever it's written, its cuts' names with it, each quoted
// as its place needs; and a cut the same.
fn test_renamed_everywhere() {
	mut d := oil_opened(oil_doc)
	assert d.clean()
	assert d.edit('[{"op":"rename","kind":"assay","from":"naphtha","to":"light oil"}]')! == []string{}
	assert d.clean(), d.text
	assert !d.text.contains('naphtha')
	for part in ['names = ["methane", "light oil", "n-butane", "residue"]', '[assay."light oil"]',
		'b = "light oil", k = 0.03', 'a = "light oil_2", b = "residue"', '"light oil" = "10 mol/s"',
		'key = "feed.crude.molar_flows.light oil"', "gas.n['light oil'] + gas.n['light oil_1']",
		'key = "assay.light oil.temperatures[3]"'] {
		assert d.text.contains(part), '${part}\n${d.text}'
	}
	// And back again, to the text it was.
	d.edit('[{"op":"rename","kind":"assay","from":"light oil","to":"naphtha"}]')!
	assert d.text == oil_doc, d.text

	d.edit('[{"op":"rename","kind":"cut","from":"residue","to":"bottoms"}]')!
	assert d.clean() && !d.text.contains('residue')
	assert d.text.contains('bottoms = "5 mol/s"') && d.text.contains('oil.y[bottoms]')
	assert d.text.contains('"cut.bottoms.boiling_point"') && d.text.contains('[cut.bottoms]')
}

fn test_names_it_cant_have() {
	mut d := oil_opened(oil_doc)
	for ops, want in {
		'[{"op":"rename","kind":"cut","from":"residue","to":"naphtha"}]':                                 "there's already a distillation curve naphtha"
		'[{"op":"rename","kind":"assay","from":"naphtha","to":"residue"}]':                               "there's already a petroleum cut residue"
		'[{"op":"rename","kind":"cut","from":"naphtha","to":"x"}]':                                       "there's no petroleum cut naphtha"
		'[{"op":"rename","kind":"cut","from":"residu","to":"x"}]':                                        'did you mean residue?'
		'[{"op":"rename","kind":"cut","from":"residue","to":"propane"}]':                                 'propane is a compound in the data already'
		'[{"op":"rename","kind":"cut","from":"residue","to":"naphtha_3"}]':                               'naphtha_3 is'
		'[{"op":"add","table":["cut","a.b"],"values":{"boiling_point":"500 K","specific_gravity":0.8}}]': 'a name has no quote'
	} {
		got := d.refused(ops)
		assert got.contains(want), '${ops}: ${got}'
	}
}

// A first cut put into an older file: its table, its place in the list, and the file's
// format moved on; then taken out with all that names it.
fn test_put_in_and_taken_out() {
	plain := oil_doc.all_before('[study.oil]').replace('format = 11', 'format = 9').replace('[cut.residue]\nboiling_point = "420 degC"\napi_gravity = 20.65\n\n',
		'').replace(oil_doc.all_after('[assay.naphtha]').all_before('[model]'), '').replace('[assay.naphtha]',
		'').replace(', "naphtha", "n-butane", "residue"]', ', "n-butane"]').replace(oil_doc.all_after('equation = "PR"').all_before('\n\n[feed'),
		'').replace(', naphtha = "10 mol/s", residue = "5 mol/s"', '')
	mut d := oil_opened(plain)
	assert d.clean(), plain
	notes := d.edit('[{"op":"add","table":["cut","oil"],"values":{"boiling_point":"200 degC","specific_gravity":0.8}},{"op":"compound","add":"oil"}]')!
	assert notes == ['format 9 moved to 11, since a petroleum cut needs format 11'], '${notes}'
	assert d.clean() && d.text.contains('names = ["methane", "n-butane", "oil"]')
	// It goes where reflux writes it, before the model.
	assert d.text.index('[components]')? < d.text.index('[cut.oil]')?
	assert d.text.index('[cut.oil]')? < d.text.index('[model]')?
	curve := '{"kind":"TBP","distilled":[0,0.5,1],"temperatures":["50 degC","100 degC","170 degC"],"specific_gravity":0.74,"cuts":3}'
	d.edit('[{"op":"add","table":["assay","naphtha"],"values":${curve}},{"op":"compound","add":"naphtha","at":0}]')!
	assert d.clean() && d.text.contains('names = ["naphtha", "methane", "n-butane", "oil"]')
	assert d.text.index('[cut.oil]')? < d.text.index('[assay.naphtha]')?
	assert d.text.index('[assay.naphtha]')? < d.text.index('[model]')?
	d.edit('[{"op":"set","key":["feed","crude","molar_flows","naphtha"],"value":"3 mol/s"},{"op":"pair","list":"kij","a":"naphtha","b":"methane","values":{"k":0.02}}]')!
	assert d.clean() && d.text.contains('b = "methane"')
	// Taken out: its table, its place in the feed and its pair. The compounds after it
	// in the list keep theirs.
	out := d.edit('[{"op":"compound","remove":"naphtha","uses":true}]')!
	assert out == ['[assay.naphtha] taken out with it'], '${out}'
	assert d.clean() && !d.text.contains('naphtha'), d.text
	assert d.text.contains('methane = "1 mol/s"') && d.text.contains('n-butane = "2 mol/s"')
	d.edit('[{"op":"compound","remove":"oil","uses":true}]')!
	assert d.clean() && !d.text.contains('oil]')
}

// One of a curve's cuts named on its own goes with the curve, and a composition's other
// fractions are scaled to be the whole; a compound listed after a curve is still itself.
fn test_uses_of_a_curves_cuts() {
	fractions := oil_doc.all_before('[study.oil]').replace('molar_flows = { methane = "1 mol/s", n-butane = "2 mol/s", naphtha = "10 mol/s", residue = "5 mol/s" }',
		'flow = "10 mol/s"\nmole_fractions = { methane = 0.1, n-butane = 0.3, naphtha = 0.4, residue = 0.2 }')
	mut d := oil_opened(fractions)
	assert d.clean()
	d.edit('[{"op":"compound","remove":"naphtha","uses":true}]')!
	assert d.clean() && !d.text.contains('naphtha'), d.text
	assert !d.text.contains('k = 0.03') && !d.text.contains('k = 0.01'), d.text
	line := d.text.all_after('mole_fractions = {').all_before('}')
	parts := line.split(',').map(it.all_after('=').trim_space().f64())
	assert parts.len == 3
	for i, want in [0.1 / 0.6, 0.3 / 0.6, 0.2 / 0.6] {
		assert parts[i] >= want - 1e-12 && parts[i] <= want + 1e-12, line
	}
	// A compound listed after the curve, whose cuts are more components than names.
	d = oil_opened(fractions)
	d.edit('[{"op":"compound","remove":"n-butane","uses":true}]')!
	assert d.clean() && !d.text.contains('n-butane'), d.text
	kept := d.text.all_after('mole_fractions = {').all_before('}').split(',').map(it.all_before('=').trim_space())
	assert kept == ['methane', 'naphtha', 'residue']
	// Of two curves, the one that stays keeps its place.
	curve := oil_doc.all_after('[assay.naphtha]').all_before('[model]')
	two := oil_doc.replace('[model]', '[assay.kerosene]' + curve + '[model]').replace('"residue"]', '"residue", "kerosene"]').replace('naphtha = "10 mol/s"',
		'naphtha = "10 mol/s", kerosene = "3 mol/s"')
	d = oil_opened(two)
	assert d.clean()
	d.edit('[{"op":"compound","remove":"kerosene","uses":true}]')!
	assert d.clean() && d.text.contains('naphtha = "10 mol/s"') && !d.text.contains('kerosene'), d.text
}

// What each is, under the cursor, by its table's name, in the list, in a table by
// component and in an expression; a curve's cut too.
fn test_hover() {
	mut d := oil_opened(oil_doc)
	cut := d.hovered('[cut.residue]', 6)
	assert cut.starts_with('**petroleum cut residue**') && cut.contains('boils at 693.15 K'), cut
	assert cut.contains('SG 0.93')
	assert d.hovered('"residue"]', 2) == cut
	assert d.hovered('oil.n[residue]', 7) == cut
	curve := d.hovered('[assay.naphtha]', 8)
	assert curve.starts_with('**distillation curve naphtha**') && curve.contains('3 cuts:'), curve
	assert curve.contains('- naphtha_1: boils at') && curve.contains('- naphtha_3: boils at')
	assert d.hovered('gas.n[naphtha]', 8) == curve
	one := d.hovered('gas.n[naphtha_1]', 8)
	assert one.starts_with('**petroleum cut naphtha_1**') && curve.contains(one.all_after('\n\n')), one
	// One that isn't read yet says what it is.
	d.now(oil_doc.replace('api_gravity = 20.65', 'api_gravity = "heavy"'))
	assert d.hovered('[cut.residue]', 6).starts_with('**petroleum cut residue**')
}

// Where a name is defined, and everywhere it's written.
fn test_navigation() {
	mut d := oil_opened(oil_doc)
	at := oil_doc.index('gas.n[naphtha_1]')? + 8
	def := d.s.definition_of(oil_uri, at) or { panic('nowhere') }
	assert def.start == oil_doc.index('[assay.naphtha]')? + 7 && def.name == 'naphtha'
	all := d.s.references_of(oil_uri, at, true)
	assert all.len == oil_doc.count('naphtha'), '${all.len}'
	for o in all {
		assert oil_doc[o.start..o.end] == 'naphtha${o.tail}'
	}
	// Its cuts are numbered as reflux writes them, so naphtha_01 isn't one.
	d.now(oil_doc.replace('gas.n[naphtha_1]', 'gas.n[naphtha_01]'))
	assert d.s.references_of(oil_uri, oil_doc.index('[assay.naphtha]')? + 8, true).len == all.len - 1
	d.now(oil_doc)
	// Both are the simulation's basis, in the outline.
	st := d.s.state(oil_uri)?
	basis := outline(oil_doc, st)[0]
	assert basis.children.any(it.name == 'residue') && basis.children.any(it.name == 'naphtha')
}

fn test_completion() {
	mut d := oil_opened(oil_doc.replace('api_gravity = 20.65\n', 'api_gravity = 20.65\n\n').replace('cuts = 3\n',
		'cuts = 3\n\n'))
	keys := d.s.complete(oil_uri, d.text.index('20.65\n')? + 6).map(it.label)
	assert keys == ['molar_mass', 'critical_temperature', 'critical_pressure', 'acentric_factor'], '${keys}'
	assert d.s.complete(oil_uri, d.text.index('cuts = 3\n')? + 9) == []
	d.now(oil_doc.replace('cuts = 3\n', '\n'))
	rest := d.s.complete(oil_uri, d.text.index('0.74\n')? + 5).map(it.label)
	assert rest == ['cuts'], '${rest}'
	d.now(oil_doc)
	kinds := d.s.complete(oil_uri, oil_doc.index('"D86"')? + 1).map(it.label)
	assert 'D86' in kinds && 'TBP' in kinds
	inside := d.s.complete(oil_uri, oil_doc.index('gas.n[naphtha]')? + 6).map(it.label)
	assert inside == ['methane', 'naphtha', 'naphtha_1', 'naphtha_2', 'naphtha_3', 'n-butane',
		'residue'], '${inside}'
}

// The Components editor's list: a compound as it was, a cut with what it's made from and
// each constant's source, a curve with its cuts; the Models editor's pairs, each cut's;
// and what a study may vary.
fn test_what_the_editors_ask() {
	mut d := oil_opened(oil_doc)
	listed := d.asked('reflux/compounds')['compounds']!.as_array().map(it.as_map())
	assert listed.map(it['as']!.str()) == ['methane', 'naphtha', 'n-butane', 'residue']
	assert listed[0]['cas']!.str() == '74-82-8' && listed[2]['cas']!.str() == '106-97-8'
	assert 'table' !in listed[0]
	cut := listed[3].clone()
	assert cut['table']!.str() == 'cut' && cut['name']!.str() == 'residue' && cut['cas']!.str() == ''
	constants := cut['constants']!.as_array().map(it.as_map())
	assert constants.map(it['name']!.str()) == ['boiling point', 'specific gravity', 'Watson K',
		'molar mass', 'Tc', 'Pc', 'omega']
	assert constants[0]['value']!.f64() == 693.15 && constants[0]['source']!.str() == 'the file'
	assert constants[3]['source']!.str().starts_with('Riazi and Daubert')
	assert constants[4]['source']!.str().starts_with('Kesler and Lee')
	curve := listed[1].clone()
	assert curve['table']!.str() == 'assay'
	cuts := curve['cuts']!.as_array().map(it.as_map())
	assert cuts.map(it['name']!.str()) == ['naphtha_1', 'naphtha_2', 'naphtha_3']
	assert cuts[1]['constants']!.as_array().len == 7

	pairs := d.asked('reflux/model')['pairs']!.as_array().map(it.as_map())
	assert pairs.len == 15
	mine := pairs.filter(it['source']!.str().contains('this file') || (it['has']!.bool()
		&& it['b']!.str().starts_with('naphtha') && it['a']!.str() == 'methane'))
	assert mine.len >= 3, '${pairs}'

	inputs := d.asked('reflux/inputs')['petroleum']!.as_array().map(it.as_map())
	assert inputs.map('${it['table']!.str()}.${it['name']!.str()}') == ['cut.residue', 'assay.naphtha']
	first := inputs[0]['inputs']!.as_array().map(it.as_map())
	assert first.map(it['key']!.str()) == ['cut.residue.boiling_point', 'cut.residue.api_gravity']
	assert first[0]['quantity']!.str() == 'temperature' && first[0]['why']!.str() == ''

	// A list with one that isn't read: the rest as they were, and why.
	d.now(oil_doc.replace('"residue"]', '"residue", "gas oil"]') + '\n[cut."gas oil"]\nboiling_point = "300 degC"\n')
	again := d.asked('reflux/compounds')['compounds']!.as_array().map(it.as_map())
	assert again.len == 5 && again[4]['table']!.str() == 'cut'
	assert again[4]['why']!.str().contains('its diagnostics say why')
	assert again[3]['constants']!.as_array().len == 7
}

// A solve through the service has each cut's flows, and the study's by the curve's name.
fn test_a_file_of_the_repositorys() {
	text := os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'oil_absorber.toml'))!
	mut d := oil_opened(text)
	assert d.clean()
	d.edit('[{"op":"rename","kind":"cut","from":"oil","to":"absorption oil"}]')!
	assert d.clean() && d.text.contains('names = ["methane", "ethane", "propane", "n-butane", "n-pentane", "absorption oil"]')
	// The column's port of that name is its own.
	assert d.text.contains('feeds = { oil = 1, gas = 6 }')
	assert d.text.count('"absorption oil" = ') == 2
}
