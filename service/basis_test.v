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
