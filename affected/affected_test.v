// What a change asks for (M12's step 0): over the real tree, a change to
// `numeric` names nearly every test and a change to a module nothing imports
// names its own tests alone; over made-up trees, each rule by itself.
import affected { File }

fn paths(p affected.Plan) []string {
	return p.tests.map(it.path)
}

fn test_imports_reads_each_form() {
	text := 'module x\n\nimport math\nimport thermo { Component, Root }\nimport water.if97\nimport x.json2 as j\n// import nothing\n  import indented\nimport math\n'
	assert affected.imports(text) == ['math', 'thermo', 'water.if97', 'x.json2']
}

fn test_module_of() {
	assert affected.module_of('main.v') == 'main'
	assert affected.module_of('flash/pt.v') == 'flash'
	assert affected.module_of('water/if97/region1.v') == 'water.if97'
	assert affected.module_of('columns/idealised/models.v') == 'columns.idealised'
}

// The real tree: numeric is under almost everything, so nearly every test
// runs, and reflux is built. What doesn't run is in a module that can't reach
// numeric, each checked here by its own imports.
fn test_numeric_names_nearly_everything() {
	files := affected.read_tree(@VMODROOT)
	all := files.filter(affected.is_test(it.path) && !it.path.starts_with('spike/')).map(it.path)
	p := affected.plan(files, ['numeric/lu.v'])
	for m in ['numeric', 'thermo', 'flash', 'components', 'flowsheet', 'columns', 'water', 'capi',
		'study', 'main'] {
		assert m in p.modules, m
	}
	assert p.build
	assert p.reasons['flash'].ends_with('numeric/lu.v changed')
	run := paths(p)
	skipped := all.filter(it !in run)
	// Measured on 2026-12-08: 173 test files, 163 run; the 10 skipped are in
	// the modules below, whose code imports only `quantity` of reflux's, or
	// none of it (cmdline, which came later).
	assert run.len >= all.len * 9 / 10, '${run.len} of ${all.len}'
	for s in skipped {
		m := affected.module_of(s)
		assert m in ['affected', 'chem', 'cmdline', 'hydraulics', 'quantity', 'release', 'water.if97'], s
	}
	// The C API sees it, so the Python tests are named.
	assert p.notes.any(it.contains('python.vsh'))
}

// A module nothing imports yet, as `eos` was until step 12: its own tests
// alone, and no build. Its name, `fresh`, is no module of the tree's, so
// nothing in the tree reaches it.
fn test_a_new_module_names_itself_alone() {
	mut files := affected.read_tree(@VMODROOT)
	assert !files.any(it.path.starts_with('fresh/'))
	files << File{'fresh/lkp.v', 'module fresh\n\nimport math\nimport thermo\nimport numeric\n'}
	files << File{'fresh/lkp_test.v', 'module fresh\n\nimport math\n'}
	files << File{'fresh/cpa_test.v', 'import fresh\nimport components\n'}
	p := affected.plan(files, ['fresh/lkp.v'])
	assert p.modules == ['fresh']
	assert paths(p) == ['fresh/cpa_test.v', 'fresh/lkp_test.v']
	assert !p.build
	assert p.sources == ['fresh/lkp.v']
	assert p.notes == []
}

// A test file changed alone runs alone; a change to a test changes nothing
// its module's importers see.
fn test_a_changed_test_runs_alone() {
	files := [
		File{'a/a.v', 'module a\n'},
		File{'a/a_test.v', 'module a\n'},
		File{'b/b.v', 'module b\nimport a\n'},
		File{'b/b_test.v', 'module b\n'},
	]
	p := affected.plan(files, ['a/a_test.v'])
	assert p.modules == []
	assert paths(p) == ['a/a_test.v']
	assert p.tests[0].why == 'changed'
	assert p.sources == ['a/a_test.v']
}

// Importers are followed to the end, each reason a shortest chain, and an
// external test outside its module is found by its imports.
fn test_importers_are_followed() {
	files := [
		File{'a/a.v', 'module a\n'},
		File{'b/b.v', 'module b\nimport a\n'},
		File{'c/c.v', 'module c\nimport b\nimport a\n'},
		File{'d/d.v', 'module d\nimport c\n'},
		File{'d/d_test.v', 'module d\n'},
		File{'e/e.v', 'module e\n'},
		File{'e/e_test.v', 'import e\n'},
		File{'e/uses_c_test.v', 'import e\nimport c\n'},
		File{'main.v', 'module main\nimport e\n'},
		// A spike is a program of its own, kept for the record: never run.
		File{'spike/x/x_test.v', 'import a\n'},
	]
	p := affected.plan(files, ['a/a.v'])
	assert p.modules == ['a', 'b', 'c', 'd']
	assert p.reasons['c'] == 'imports a, which a/a.v changed'
	assert p.reasons['d'] == 'imports c, which imports a, which a/a.v changed'
	assert paths(p) == ['d/d_test.v', 'e/uses_c_test.v']
	assert !p.build
	q := affected.plan(files, ['e/e.v'])
	assert q.modules == ['e', 'main']
	assert q.build
}

// A deleted file still changes its module, and isn't given to fmt.
fn test_a_deleted_file_changes_its_module() {
	files := [File{'a/a.v', 'module a\n'}, File{'a/a_test.v', 'module a\n'}]
	p := affected.plan(files, ['a/gone.v'])
	assert p.modules == ['a']
	assert paths(p) == ['a/a_test.v']
	assert p.sources == []
}

// Data: a test that names a file, its stem or its directory runs; `data/`
// is the components' module.
fn test_data_is_found_by_name() {
	files := [
		File{'components/db.v', 'module components\n'},
		File{'flash/flash.v', 'module flash\n'},
		File{'flash/pt_test.v', "import flash\nconst f = os.join_path(@VMODROOT, 'testdata', 'm3_thermo.json')\n"},
		File{'flowsheet/golden_test.v', "const g = os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'golden')\n"},
		File{'flowsheet/load_test.v', "const names = ['reference', 'rankine']\n"},
		File{'thermo/model_test.v', 'import components\n'},
		File{'tdep/tdep_test.v', '// testdata is read nowhere here\n'},
	]
	assert paths(affected.plan(files, ['testdata/m3_thermo.json'])) == ['flash/pt_test.v']
	assert paths(affected.plan(files, ['testdata/flowsheets/golden/reference.json'])) == [
		'flowsheet/golden_test.v',
		'flowsheet/load_test.v',
	]
	// golden_test.v quotes 'flowsheets' too: it reads that directory.
	assert paths(affected.plan(files, ['testdata/flowsheets/rankine.toml'])) == [
		'flowsheet/golden_test.v',
		'flowsheet/load_test.v',
	]
	p := affected.plan(files, ['data/components/methane.toml'])
	assert p.modules == ['components']
	assert paths(p) == ['thermo/model_test.v']
	assert paths(affected.plan(files, ['docs/design.md', 'README.md'])) == []
}

// A name counts whole and in code: not inside a longer name, not in a
// comment.
fn test_a_name_counts_whole_and_in_code() {
	files := [
		File{'flash/dwsim_test.v', "const f = os.join_path(@VMODROOT, 'tools', 'gen_m3_dwsim.py')
"},
		File{'flowsheet/report_test.v', '// as docs/report-format.md says
const d = 1
'},
		File{'study/study_test.v', "text := os.read_file(os.join_path(@VMODROOT, 'docs', 'report-format.md'))
"},
	]
	assert paths(affected.plan(files, ['spike/m12/dwsim.py'])) == []
	assert paths(affected.plan(files, ['tools/gen_m3_dwsim.py'])) == ['flash/dwsim_test.v']
	assert paths(affected.plan(files, ['docs/report-format.md'])) == ['study/study_test.v']
	// A dotfile names nothing by an empty string's quotes.
	empty := [File{'flash/pt_test.v', "x := ''
"}]
	assert paths(affected.plan(empty, ['.gitignore'])) == []
	assert paths(affected.plan(empty, ['tools/.gitignore'])) == []
}

// Scripts and programs outside the modules are type-checked; the notes name
// what this can't run.
fn test_programs_and_notes() {
	files := [
		File{'tools/check.vsh', ''},
		File{'tools/bench.v', 'module main\n'},
		File{'capi/capi.v', 'module capi\n'},
		File{'tools/tools_test.v', 'import capi\n'},
	]
	p := affected.plan(files, ['tools/check.vsh', 'tools/bench.v', 'tools/tools_test.v', 'capi/capi.v',
		'.v-version'])
	// A test is run, not type-checked as a program.
	assert paths(p) == ['tools/tools_test.v']
	assert p.programs == ['tools/check.vsh', 'tools/bench.v']
	assert p.notes.len == 2
	q := affected.plan(files, ['python/reflux/flowsheet.py'])
	assert q.notes.len == 1
	assert q.modules == []
	assert affected.plan(files, ['v.mod']).notes.len == 1
}
