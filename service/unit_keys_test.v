module service

import columns
import flowsheet
import json2
import os
import reactors

// The application's forms (M14, the owner's review of 2026-12-23): what each
// unit type's table may hold, as its maker reads it, held to the fixture that
// ui/test/unitform.test.ts holds the forms to. So a key added to a type fails
// here, then there, until its form has it. REFLUX_UI_UPDATE=1 writes it.

const fixture = os.join_path(@VMODROOT, 'ui', 'test', 'fixtures', 'unit_keys.json')

fn test_every_unit_types_keys_are_the_forms_fixture() {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	// A file with reactions, which the reactors read by name.
	path := os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'methanol.toml')
	l := flowsheet.load(path, makers: makers)!
	mut all := flowsheet.built_in_makers()
	for kind, maker in makers {
		all[kind] = maker
	}
	mut kinds := all.keys()
	kinds.sort()
	assert kinds.len == 23
	mut out := []string{}
	for kind in kinds {
		keys := flowsheet.unit_keys(kind, makers, flowsheet.Context{ ...l.context, format: 11 })
		assert keys.len > 0, kind
		mut rows := []string{}
		for k in keys {
			named := if n := k.named { n.str() } else { '' }
			dim := if d := k.dim { d.str() } else { '' }
			rows << '\t\t{ "key": ${json2.encode(k.key)}, "kind": "${k.kind}", "quantity": "${named}", "dim": ${json2.encode(dim)}, "one_of": [${k.one_of.map(json2.encode(it)).join(', ')}], "words": [${k.words.map(json2.encode(it)).join(', ')}] }'
		}
		out << '\t"${kind}": [\n${rows.join(',\n')}\n\t]'
	}
	got := '{\n${out.join(',\n')}\n}\n'
	if os.getenv('REFLUX_UI_UPDATE') != '' {
		os.write_file(fixture, got)!
	}
	assert os.read_file(fixture)! == got
}
