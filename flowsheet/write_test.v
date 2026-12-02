// Loaded.write for every format's tables (M10b step 1 found that it wrote
// M4's alone, and left out a file's reactions, specs, studies,
// optimisations and fits): every flowsheet in testdata/flowsheets/ writes a
// text that loads to a flowsheet with the same tables, specs, studies and
// optimisations, and writes the same text again.
import columns
import flowsheet
import os
import reactors

fn makers() map[string]flowsheet.Maker {
	mut m := reactors.makers()
	for kind, maker in columns.makers() {
		m[kind] = maker
	}
	return m
}

fn test_every_flowsheet_writes_what_loads_to_it_again() {
	dir := os.join_path(@VMODROOT, 'testdata', 'flowsheets')
	files := os.ls(dir)!.filter(it.ends_with('.toml'))
	assert files.len >= 20, '${files}'
	mut later := 0
	for f in files {
		a := flowsheet.load(os.join_path(dir, f), makers: makers())!
		written := a.write()
		b := flowsheet.load_text(written, dir: dir, makers: makers()) or {
			assert false, '${f}: what it wrote did not load: ${err.msg()}\n${written}'
			continue
		}
		assert b.write() == written, f
		assert b.root.keys().sorted() == a.root.keys().sorted(), f
		assert b.specs.map(it.name) == a.specs.map(it.name), f
		assert b.studies.map(it.name) == a.studies.map(it.name), f
		assert b.optimizations.map(it.name) == a.optimizations.map(it.name), f
		assert b.sheet.units.len == a.sheet.units.len && b.sheet.feeds.len == a.sheet.feeds.len, f
		if a.root.keys().any(it in ['reaction', 'site', 'spec', 'study', 'optimize', 'definitions']) {
			later++
		}
	}
	// Files with tables beyond M4's: the reactors', specs, studies and
	// optimisations.
	assert later >= 6, '${later}'
}

fn test_format_7_is_format_6() {
	// M10b's D11: the Python package writes format 7, which reads as format 6
	// until step 7 adds its python unit.
	dir := os.join_path(@VMODROOT, 'testdata', 'flowsheets')
	for f in ['reference.toml', 'depropanizer.toml'] {
		text := os.read_file(os.join_path(dir, f))!
		six := flowsheet.load_text(text, dir: dir, makers: makers())!
		lines := text.split_into_lines().map(if it.starts_with('format = ') {
			'format = 7'
		} else {
			it
		})
		seven := flowsheet.load_text(lines.join('
'), dir: dir, makers: makers()) or {
			assert false, '${f}: ${err.msg()}'
			continue
		}
		assert seven.write() == six.write().replace_once(six.write().all_before('
'), 'format = 7'), f
		assert seven.solve()!.streams.len == six.solve()!.streams.len
	}
}

fn test_a_files_definitions_are_written() {
	// No file in testdata/flowsheets/ has [definitions]: methanol.toml's
	// conversion, made a definition, writes and loads to the same answer.
	dir := os.join_path(@VMODROOT, 'testdata', 'flowsheets')
	text := os.read_file(os.join_path(dir, 'methanol.toml'))!
	conversion := '"0.85 - 0.0018*(T in degC)"'
	assert text.count(conversion) == 1
	defined := text.replace(conversion, '"X"') + '
[definitions]
X = ' + conversion + '
'
	a := flowsheet.load_text(defined, dir: dir, makers: makers())!
	written := a.write()
	assert written.contains('[definitions]
X = ')
	b := flowsheet.load_text(written, dir: dir, makers: makers())!
	assert b.write() == written
	plain := flowsheet.load_text(text, dir: dir, makers: makers())!
	assert b.report(b.solve()!).json() == plain.report(plain.solve()!).json()
}
