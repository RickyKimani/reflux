// affected is what a change to the tree can break: the modules whose code
// can reach a changed file, by their imports, and the test files that can
// see one of them (M12's step 0, D17). tools/affected.vsh runs what it
// names; a full check (tools/check.vsh) runs everything.
//
// It knows the tree only as files and their text, so its tests can build a
// tree that doesn't exist, as a module `eos` before step 1 does.
module affected

import os

// File is one file of the tree: its path from the root, with `/`, and for a
// V file its text, whose import lines it reads.
pub struct File {
pub:
	path string
	text string
}

// Test is a test file to run and why: the first reason found.
pub struct Test {
pub:
	path string
	why  string
}

// Plan is what a change asks for.
pub struct Plan {
pub:
	// modules is every module whose code can reach the change, sorted, each
	// with the chain of imports that reaches it in `reasons`.
	modules []string
	reasons map[string]string
	// tests is every test file to run, sorted by path.
	tests []Test
	// build is whether reflux itself (module main, the top-level files) can
	// reach the change, so it's built and run as check.vsh does.
	build bool
	// sources is the changed V files still in the tree, for fmt and vet;
	// programs the changed scripts and programs outside any module's
	// tests (tools/, spike/), to type-check with `v -check`.
	sources  []string
	programs []string
	// notes is what this can't run: the Python tests, for one.
	notes []string
}

// module_of is the module a V file belongs to, named as an import names it:
// `water/if97/x.v` is `water.if97`, and a top-level file is `main`.
pub fn module_of(path string) string {
	i := path.last_index('/') or { return 'main' }
	return path[..i].replace('/', '.')
}

// read_tree is the tree under root as tools/affected.vsh sees it: every file
// outside a dot-directory (.git, .claude/worktrees), with each V file's text.
pub fn read_tree(root string) []File {
	mut files := []File{}
	mut names := os.ls(root) or { [] }
	names.sort()
	for name in names {
		if name.starts_with('.') {
			continue
		}
		full := os.join_path(root, name)
		paths := if os.is_dir(full) { os.walk_ext(full, '') } else { [full] }
		for p in paths {
			rel := p[root.len + 1..].replace('\\', '/')
			text := if is_v(rel) { os.read_file(p) or { '' } } else { '' }
			files << File{rel, text}
		}
	}
	return files
}

// is_v is whether a path is V source: a module's file, a test or a script.
pub fn is_v(path string) bool {
	return path.ends_with('.v') || path.ends_with('.vsh')
}

// is_test is whether a path is a test file, which V compiles as a program of
// its own.
pub fn is_test(path string) bool {
	return path.ends_with('_test.v')
}

// imports is the modules a V file imports: the first word after each
// `import` at a line's start, so `import thermo { Root }` is `thermo` and
// `import water.if97` is `water.if97`. V allows imports only at the top, but
// the whole text is read: a later line can't start with `import`.
pub fn imports(text string) []string {
	mut names := []string{}
	for line in text.split_into_lines() {
		if !line.starts_with('import ') {
			continue
		}
		name := line['import '.len..].trim_space().all_before(' ').all_before('{')
		if name != '' && name !in names {
			names << name
		}
	}
	return names
}

// changed_module is the module a changed file stands for: its own for V
// source, and `components` for the data under `data/`, which a
// `components.Database` reads and every model is built from. Anything else
// is data a test may read by name (`mentions`), or nothing a V test sees.
fn changed_module(path string) ?string {
	if is_v(path) && !is_test(path) {
		return module_of(path)
	}
	if path.starts_with('data/') {
		return 'components'
	}
	return none
}

// mentions is why a test can read a changed file that isn't V: its text
// names the file, or the file's stem or directory as a quoted string. Tests
// build paths as `os.join_path(@VMODROOT, 'testdata', 'flowsheets',
// 'golden')` and `'${name}.toml'` over a list of names, so a path's text
// alone wouldn't be found. A directory that names nothing (`testdata`, the
// root) doesn't count. It errs towards running a test, never past one: any
// test that reads the file names it somewhere.
fn mentions(test string, path string) bool {
	base := path.all_after_last('/')
	stem := base.all_before_last('.')
	dir := if i := path.last_index('/') { path[..i].all_after_last('/') } else { '' }
	for line in test.split_into_lines() {
		// A comment names a file for its reader; only code opens one.
		if line.trim_space().starts_with('//') {
			continue
		}
		if names_whole(line, base) {
			return true
		}
		// A dotfile's stem is empty, and every '' would name it (M14 step 2:
		// .gitignore ran 35 tests that read no file).
		if stem != '' && stem != base && line.contains("'${stem}'") {
			return true
		}
		if dir != '' && dir !in ['testdata', 'data', 'docs'] && line.contains("'${dir}'") {
			return true
		}
	}
	return false
}

// names_whole is whether the line has the file's name whole: not the tail of a
// longer one, as `dwsim.py` is of `gen_m3_dwsim.py`.
fn names_whole(line string, base string) bool {
	mut from := 0
	for {
		i := line.index_after(base, from) or { return false }
		if i == 0 || !is_name_char(line[i - 1]) {
			return true
		}
		from = i + 1
	}
	return false
}

fn is_name_char(c u8) bool {
	return c.is_letter() || c.is_digit() || c in [`_`, `-`, `.`]
}

// plan is what changing the paths asks for, over the tree's files. A path
// may be one no longer in the tree (deleted), which still changes its
// module.
pub fn plan(files []File, changed []string) Plan {
	// Each module's code imports, its tests left out: a test's imports
	// change what it runs, not what its module's importers see.
	mut code := map[string][]string{}
	for f in files {
		if is_v(f.path) && !is_test(f.path) {
			m := module_of(f.path)
			mut deps := code[m] or { []string{} }
			deps << imports(f.text)
			code[m] = deps
		}
	}
	// The modules each changed path stands for, then everything that imports
	// one of them, breadth first, so each reason is a shortest chain.
	mut reasons := map[string]string{}
	mut queue := []string{}
	for path in changed {
		if m := changed_module(path) {
			if m !in reasons {
				reasons[m] = '${path} changed'
				queue << m
			}
		}
	}
	mut names := code.keys()
	names.sort()
	for k := 0; k < queue.len; k++ {
		m := queue[k]
		for other in names {
			if other !in reasons && m in code[other] {
				reasons[other] = 'imports ${m}, which ${reasons[m]}'
				queue << other
			}
		}
	}
	mut modules := reasons.keys()
	modules.sort()
	// The test files: one changed itself, one in an affected module (its
	// internal tests compile with its code, its external tests import it),
	// one importing an affected module from elsewhere, one that names a
	// changed file of data.
	data := changed.filter(!is_v(it) || it.starts_with('data/'))
	mut tests := []Test{}
	for f in files {
		if !is_test(f.path) || f.path.starts_with('spike/') {
			continue
		}
		mut why := ''
		if f.path in changed {
			why = 'changed'
		} else if module_of(f.path) in reasons {
			m := module_of(f.path)
			why = 'in ${m}, which ${reasons[m]}'
		} else {
			for name in imports(f.text) {
				if name in reasons {
					why = 'imports ${name}, which ${reasons[name]}'
					break
				}
			}
			if why == '' {
				for path in data {
					if mentions(f.text, path) {
						why = 'names ${path}, changed'
						break
					}
				}
			}
		}
		if why != '' {
			tests << Test{f.path, why}
		}
	}
	tests.sort(a.path < b.path)
	// What's left to check by hand. The paths still in the tree are the
	// files given.
	present := files.map(it.path)
	sources := changed.filter(is_v(it) && it in present)
	programs := sources.filter(!is_test(it) && (it.starts_with('tools/') || it.ends_with('.vsh')))
	mut notes := []string{}
	if 'capi' in reasons || changed.any(it.starts_with('python/')) {
		notes << 'the C API or the Python package can see the change: run `v run tools/python.vsh test` (gcc)'
	}
	if changed.any(it.starts_with('.github/') || it == '.v-version' || it == 'v.mod') {
		notes << "CI's setup or V's version changed: a full check (tools/check.vsh) is what CI will run"
	}
	return Plan{
		modules:  modules
		reasons:  reasons
		tests:    tests
		build:    'main' in reasons
		sources:  sources
		programs: programs
		notes:    notes
	}
}
