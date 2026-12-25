module service

import columns
import components
import flowsheet
import json2
import kinetics
import math
import os
import quantity
import reactors
import toml

// The basis queries (M14 step 3, D17): compounds by any name, the file's
// model with its pairs' coverage, a reaction's balance and standard values.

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

fn rpc_result(mut s Server, rec &Recorder, method string, params string) map[string]json2.Any {
	n := rec.messages.len
	s.handle('{"jsonrpc":"2.0","id":7,"method":"${method}","params":${params}}')
	assert rec.messages.len == n + 1
	m := (json2.decode[json2.Any](rec.messages[n]) or { panic(rec.messages[n]) }).as_map()
	assert 'result' in m, '${m}'
	return (m['result'] or { panic('') }).as_map()
}

fn searched(mut s Server, query string) []Compound {
	return s.search(query) or { panic(err) }
}

fn coverage(c Compound, model string) Coverage {
	for m in c.models {
		if m.model == model {
			return m
		}
	}
	panic('${c.name} has no row for ${model}')
}

fn test_compounds_are_found_by_name_formula_cas_and_part_of_a_name() {
	mut s, _ := session()
	by_name := searched(mut s, 'Methane')
	assert by_name[0].name == 'Methane' && by_name[0].cas == '74-82-8'
	assert searched(mut s, 'CH4')[0].cas == '74-82-8'
	assert searched(mut s, '74-82-8')[0].name == 'Methane'
	// A part of a name: n-butane and isobutane both hold "butane".
	butanes := searched(mut s, 'butane').map(it.name.to_lower())
	assert 'n-butane' in butanes && 'isobutane' in butanes
	// Butane by itself is n-butane, then the names nearest it: not in the
	// order of their CAS numbers, which put 1,2-epoxybutane first.
	assert butanes[..3] == ['n-butane', 'isobutane', 'cyclobutane'], '${butanes}'
	assert butanes.index('1,2-epoxybutane') > 2
	// Names as near as each other go by the alphabet.
	assert searched(mut s, 'xylene')[..3].map(it.name.to_lower()) == ['m-xylene', 'o-xylene', 'p-xylene']
	// A formula's own compounds, then those it begins (C4H10O's).
	assert searched(mut s, 'C4H10')[..2].map(it.name.to_lower()) == ['n-butane', 'isobutane']
	assert searched(mut s, 'no such compound at all').len == 0
	// Each says which models have parameters for it, and from where.
	m := by_name[0]
	assert coverage(m, 'PR, SRK').has
	assert !coverage(m, 'UNIFAC').has // ChemSep gives methane no UNIFAC groups
	hexane := searched(mut s, 'n-hexane')[0]
	assert coverage(hexane, 'UNIFAC').has && coverage(hexane, 'Dortmund').has
	saft := coverage(m, 'PC-SAFT')
	assert saft.has && saft.source != ''
	water := searched(mut s, 'water')[0]
	assert coverage(water, 'IAPWS-95, IF97').has
	assert coverage(water, 'CPA').has
	// A search answers at most most_found.
	assert searched(mut s, 'a').len == most_found
	// Each compound once, in its rank.
	for q in ['a', 'butane', 'Methane'] {
		found := searched(mut s, q).map(it.cas)
		mut seen := map[string]bool{}
		for c in found {
			assert !seen[c], '${q}: ${c} twice'
			seen[c] = true
		}
	}
}

fn test_the_compounds_method_answers_the_catalogue() {
	mut s, rec := session()
	r := rpc_result(mut s, rec, 'reflux/compounds', '{"query":"CH4"}')
	cs := (r['compounds'] or { panic('') }).as_array()
	first := cs[0].as_map()
	assert (first['name'] or { panic('') }).str() == 'Methane'
	assert (first['formula'] or { panic('') }).str() == 'CH4'
	assert (first['models'] or { panic('') }).as_array().len >= 7
}

// Each compound's constants are its file's, with their sources, and its
// file (M14 step 8, the Components editor's columns and inspector).
fn test_a_compounds_constants_and_file_are_its_records() {
	mut s, rec := session()
	db := components.open(components.data_root(), []string{}) or { panic(err) }
	r := rpc_result(mut s, rec, 'reflux/compounds', '{"query":"1-butanol"}')
	first := (r['compounds'] or { panic('') }).as_array()[0].as_map()
	assert (first['name'] or { panic('') }).str() == '1-Butanol'
	rec_ := db.find('71-36-3') or { panic(err) }
	consts := (first['constants'] or { panic('') }).as_array().map(it.as_map())
	assert consts.map((it['name'] or { panic('') }).str()) == ['molar mass', 'Tc', 'Pc', 'omega',
		'Tb']
	want := [rec_.constants.mw, rec_.constants.tc, rec_.constants.pc, rec_.constants.omega,
		rec_.constants.tb]
	for i, c in consts {
		w := want[i] or { panic('1-butanol has every one') }
		assert (c['value'] or { panic('') }).f64() == w
		assert (c['source'] or { panic('') }).str() != ''
	}
	assert consts.map((it['unit'] or { panic('') }).str()) == ['kg/mol', 'K', 'Pa', '', 'K']
	assert (first['structure'] or { panic('') }).str() == rec_.ids.structure or { '' }
	assert (first['smiles'] or { panic('') }).str() == rec_.ids.smiles or { '' }
	assert (first['file'] or { panic('') }).str() == 'components/71-36-3.toml'
	// A constant the file lacks is null, never a number.
	no_tb := s.catalogue() or { panic(err) }
	for c in no_tb {
		dbr := db.find(c.cas) or { continue }
		if dbr.constants.tb == none {
			j := json2.decode[json2.Any](compound_json(c, si_set)) or { panic(err) }
			tb := j.as_map()['constants'] or { panic('') }
			assert (tb.as_array()[4].as_map()['value'] or { panic('') }) is json2.Null
			in_set := (tb.as_array()[4].as_map()['shown'] or { panic('') }).as_map()
			assert (in_set['value'] or { panic('') }) is json2.Null
			assert (in_set['unit'] or { panic('') }).str() == 'K'
			break
		}
	}
}

// A document's own compounds: in its order, each with the name the file
// gives it, from its last load or else the data root, or why not.
fn test_a_documents_own_compounds_are_its_names_in_order() {
	mut s, rec := session()
	uri := opened(mut s, 'reference.toml', file('reference.toml'))
	td := '{"textDocument":{"uri":${str_json(uri)}}}'
	r := rpc_result(mut s, rec, 'reflux/compounds', td)
	cs := (r['compounds'] or { panic('') }).as_array().map(it.as_map())
	assert cs.map((it['as'] or { panic('') }).str()) == ['methane', 'ethane', 'propane', 'n-butane',
		'n-pentane']
	assert cs.map((it['cas'] or { panic('') }).str()) == ['74-82-8', '74-84-0', '74-98-6', '106-97-8',
		'109-66-0']
	assert cs.all((it['models'] or { panic('') }).as_array().len >= 7)
	// Each constant in SI and in the session's set (engineering here): a
	// temperature in °C, a pressure in bar, a molar mass in g/mol, the others
	// as in SI.
	ks := (cs[0]['constants'] or { panic('') }).as_array().map(it.as_map())
	for k in ks {
		si := (k['value'] or { panic('') }).f64()
		set := (k['shown'] or { panic('') }).as_map()
		v := (set['value'] or { panic('') }).f64()
		si_unit := (k['unit'] or { panic('') }).str()
		set_unit := (set['unit'] or { panic('') }).str()
		if si_unit == 'K' {
			assert set_unit == 'degC'
			assert math.abs(v - (si - 273.15)) <= 1e-12 * si
		} else if si_unit == 'Pa' {
			assert set_unit == 'bar'
			assert math.abs(v - si / 1e5) <= 1e-15 * v
		} else if si_unit == 'kg/mol' {
			assert set_unit == 'g/mol'
			assert math.abs(v - si * 1000) <= 1e-15 * v
		} else {
			assert set_unit == si_unit
			assert v == si
		}
	}
	assert ks.map((it['name'] or { panic('') }).str()) == ['molar mass', 'Tc', 'Pc', 'omega', 'Tb']
	// A name that isn't a compound, in a text that doesn't load: the others
	// found in the data root, it with why.
	bad := file('reference.toml').replace('"n-pentane"', '"n-pentanol-x"')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(uri)},"version":2},"contentChanges":[{"text":${str_json(bad)}}]}}')
	r2 := rpc_result(mut s, rec, 'reflux/compounds', td)
	cs2 := (r2['compounds'] or { panic('') }).as_array().map(it.as_map())
	assert cs2.len == 5
	assert (cs2[0]['cas'] or { panic('') }).str() == '74-82-8'
	assert (cs2[4]['as'] or { panic('') }).str() == 'n-pentanol-x'
	assert 'cas' !in cs2[4]
	assert (cs2[4]['why'] or { panic('') }).str().contains('n-pentanol-x')
}

// reflux/values is the text's TOML as JSON, the file's key order kept,
// every string escaped; a text that doesn't parse answers its last that did,
// marked stale.
fn test_a_documents_values_are_its_toml_in_order() {
	mut s, rec := session()
	// A key with a quote in it, and a false, are written as JSON has them.
	text := 'format = 9\n"q \\"k\\"" = "a \\"quoted\\" \\\\ word"\n[components]\nnames = ["b", "a"]\n[unit.z]\ntype = "heater"\nx = 1.5\nn = 3\nt = true\nf = false\n[unit.a]\ntype = "valve"\n[[estimate]]\nT = "300 K"\n'
	uri := opened(mut s, 'values.toml', text)
	td := '{"textDocument":{"uri":${str_json(uri)}}}'
	n := rec.messages.len
	s.handle('{"jsonrpc":"2.0","id":7,"method":"reflux/values","params":${td}}')
	got := rec.messages[n]
	assert got.contains('"result":{"values":{"format":9,"q \\"k\\"":"a \\"quoted\\" \\\\ word","components":{"names":["b","a"]},"unit":{"z":{"type":"heater","x":1.5,"n":3,"t":true,"f":false},"a":{"type":"valve"}},"estimate":[{"T":"300 K"}]},"stale":false}'), got
	// Broken TOML: the last values, stale.
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(uri)},"version":2},"contentChanges":[{"text":"[unit\n"}]}}')
	r := rpc_result(mut s, rec, 'reflux/values', td)
	assert (r['stale'] or { panic('') }).bool()
	assert ((r['values'] or { panic('') }).as_map()['format'] or { panic('') }).int() == 9
	// Closed, its values go with it: opened again broken, it has none.
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didClose","params":${td}}')
	opened(mut s, 'values.toml', '[unit\n')
	gone := rpc_result(mut s, rec, 'reflux/values', td)
	assert gone['values'] or { panic('') } is json2.Null
	// Every golden flowsheet's values are its TOML's.
	for f in os.ls(sheets) or { [] } {
		if !f.ends_with('.toml') {
			continue
		}
		u := opened(mut s, f, file(f))
		v := rpc_result(mut s, rec, 'reflux/values', '{"textDocument":{"uri":${str_json(u)}}}')
		assert !(v['stale'] or { panic('') }).bool(), f
		assert (v['values'] or { panic('') }).as_map().len > 0, f
	}
	// A document never parsed has none, and says why.
	u3 := opened(mut s, 'never.toml', '[x\n')
	r3 := rpc_result(mut s, rec, 'reflux/values', '{"textDocument":{"uri":${str_json(u3)}}}')
	assert r3['values'] or { panic('') } is json2.Null
	assert (r3['why'] or { panic('') }).str() != ''
	// A non-finite float has no JSON: null.
	assert toml_json(toml.Any(math.inf(1))) == 'null'
	assert toml_json(toml.Any(f64(-0.5))) == '-0.5'
}

fn test_the_model_method_gives_the_report_and_each_pairs_source() {
	mut s, rec := session()
	uri := opened(mut s, 'decanter.toml', file('decanter.toml'))
	r := rpc_result(mut s, rec, 'reflux/model', '{"textDocument":{"uri":${str_json(uri)}}}')
	model := (r['model'] or { panic('') }).as_map()
	assert (model['liquid'] or { panic('') }).str() != ''
	pairs := (r['pairs'] or { panic('') }).as_array()
	st := s.state(uri) or { panic('') }
	l := st.loaded or { panic('not loaded') }
	n := l.context.records.len
	assert pairs.len == n * (n - 1) / 2
	// Each pair the report gives is marked had, with the report's source.
	for p in l.model.pairs {
		assert pairs.any((it.as_map()['source'] or { json2.Any('') }).str() == p.source
			&& (it.as_map()['has'] or { json2.Any(false) }).bool())
	}
	assert !(r['stale'] or { panic('') }).bool()
	// Its streams, as a report of it lists them, an open port none of them.
	solved := l.report(l.solve()!)
	assert (r['streams'] or { panic('') }).as_array().map(it.str()) == solved.streams.map(it.name)
	open := opened(mut s, 'open.toml', '# Open.\nformat = 9\n\n[components]\nnames = ["methane"]\n\n[model]\nequation = "PR"\n\n[unit.heater1]\ntype = "heater"\nin = ""\nout = "hot"\nduty = "0 W"\n\n[unit.valve1]\ntype = "valve"\nin = "hot"\nout = ""\ndelta_P = "0 Pa"\n')
	o := rpc_result(mut s, rec, 'reflux/model', '{"textDocument":{"uri":${str_json(open)}}}')
	assert (o['streams'] or { panic('') }).as_array().map(it.str()) == ['hot']
}

fn test_a_reaction_is_balanced_with_its_standard_values() {
	mut s, rec := session()
	uri := opened(mut s, 'methanol.toml', file('methanol.toml'))
	td := '"textDocument":{"uri":${str_json(uri)}}'
	r := rpc_result(mut s, rec, 'reflux/reaction', '{${td},"equation":"CO + 2 H2 = CH3OH","T":"250 degC"}')
	assert (r['balanced'] or { panic('') }).bool()
	std := (r['standard'] or { panic('') }).as_map()
	// The same bits as kinetics' own, on the same species.
	st := s.state(uri) or { panic('') }
	l := st.loaded or { panic('') }
	species := l.context.records.map(flowsheet.species_of(it))
	re := kinetics.parse_equation('', 'CO + 2 H2 = CH3OH', species)!
	want := re.standard(species, 523.15)!
	assert (std['dG'] or { panic('') }).f64() == want.dg
	assert (std['ln_K'] or { panic('') }).f64() == want.ln_k
	// ΔG° = −RT ln K, to rounding.
	g := (std['dG'] or { panic('') }).f64()
	assert math.abs(g + quantity.molar_gas_constant * 523.15 * want.ln_k) <= 1e-9 * math.abs(g)
	// Unbalanced: the balanced equation offered, and each element's counts.
	u := rpc_result(mut s, rec, 'reflux/reaction', '{${td},"equation":"CO + H2 = CH3OH"}')
	assert !(u['balanced'] or { panic('') }).bool()
	assert (u['suggestion'] or { panic('') }).str() == 'CO + 2 H2 = CH3OH'
	assert (u['imbalances'] or { panic('') }).as_array().len == 1
}

fn test_a_reaction_over_components_named() {
	mut s, rec := session()
	r := rpc_result(mut s, rec, 'reflux/reaction', '{"components":["methane","water","carbon monoxide","hydrogen"],"equation":"CH4 + H2O = CO + 3 H2","T":"900 K"}')
	assert (r['balanced'] or { panic('') }).bool()
	std := (r['standard'] or { panic('') }).as_map()
	// Steam reforming is endothermic, about 220 kJ/mol at 900 K.
	dh := (std['dH'] or { panic('') }).f64()
	assert dh > 2.0e5 && dh < 2.4e5, '${dh}'
	assert (std['source'] or { panic('') }).str() != ''
}
