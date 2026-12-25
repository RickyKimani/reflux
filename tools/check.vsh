#!/usr/bin/env -S v

// check.vsh runs the same checks as CI, so "it passes locally" means the
// same thing as "CI is green".
//
//     v run tools/check.vsh            # tcc
//     v run tools/check.vsh -cc gcc    # gcc, plus an optimised -prod build
//     v run tools/check.vsh --list     # the paths it would check, and stop
//
// A .vsh file is a V script: top-level statements run in order, and the
// `os` module is imported implicitly, so `system_args`, `chdir` and friends
// need no `os.` prefix. It's the V answer to a Makefile or a shell script,
// and it runs the same on Windows, Linux and any shell, nushell included.

// run executes one command and stops the script if it fails. Commands are
// argument arrays, not strings: no shell parses them, so paths with spaces
// need no quoting and nothing can be injected.
fn run(cmd []string) {
	println('\n> ${cmd.join(' ')}')
	code := system_args(cmd)
	if code != 0 {
		eprintln('\nFAILED (exit ${code}): ${cmd.join(' ')}')
		exit(code)
	}
}

// expect runs a command that must exit with `want`, such as a failure.
fn expect(cmd []string, want int) {
	println('\n> ${cmd.join(' ')}    (should exit ${want})')
	code := system_args(cmd)
	if code != want {
		eprintln('\nFAILED (exit ${code}, not ${want}): ${cmd.join(' ')}')
		exit(1)
	}
}

// smoke runs a built reflux as someone would: the demo, the reference
// flowsheet with both its reports, and a flowsheet that isn't there, which must
// fail with exit status 1 (criterion 8); and M9's kinetics check and explain
// on Xu and Froment's kinetics.
fn smoke(exe string, reports string) {
	run([exe, 'demo'])
	run([exe, 'solve', 'testdata/flowsheets/reference.toml', '--json', '${reports}.json', '--csv',
		'${reports}.csv'])
	expect([exe, 'solve', 'testdata/flowsheets/no such file.toml'], 1)
	run([exe, 'kinetics', 'check', 'testdata/kinetics/xu_froment.toml'])
	run([exe, 'kinetics', 'explain', 'testdata/kinetics/xu_froment.toml', '900 K', '15 bar', 'CH4=0.2',
		'H2O=0.45', 'H2=0.2', 'CO=0.1', 'CO2=0.05'])
	serve_smoke(exe)
	rm('${reports}.json') or {}
	rm('${reports}.csv') or {}
}

// serve_smoke runs one reflux serve session through a pipe (M14 step 1):
// initialize, shutdown and exit, a CRLF among them, as a client would.
fn serve_smoke(exe string) {
	println('\n> ${exe} serve    (initialize, a steam table on its worker, shutdown, exit)')
	mut p := new_process(exe)
	p.set_args(['serve'])
	p.set_redirect_stdio()
	p.run()
	p.stdin_write('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\r\n' +
		'{"jsonrpc":"2.0","id":3,"method":"reflux/water","params":{"a":"T=450degC","b":"P=40bar"}}\n' +
		'{"jsonrpc":"2.0","id":2,"method":"shutdown"}\n{"jsonrpc":"2.0","method":"exit"}\n')
	out := p.stdout_slurp()
	p.wait()
	if p.code != 0 || !out.contains('"serverInfo":{"name":"reflux"')
		|| !out.contains('{"jsonrpc":"2.0","id":2,"result":null}')
		|| !out.contains('{"jsonrpc":"2.0","id":3,"result":{"report":{') {
		eprintln('\nFAILED (exit ${p.code}): reflux serve answered\n${out}')
		exit(1)
	}
}

// own_paths is the tree's own top-level paths, what CI's checkout holds:
// every directory and file whose name doesn't start with a dot, that holds a
// test (tests) or V source (otherwise). It's `.` without what a dot hides:
// .claude/worktrees/ holds whole copies of reflux, one per worktree the
// desktop app made, and `v test .` walks into them. On 2026-12-08 two merged
// worktrees there held 287 of the 459 test files a full check compiled
// (M12's step 0). V reads each directory recursively, as it read `.`.
fn own_paths(tests bool) []string {
	mut names := ls('.') or { [] }
	names.sort()
	mut paths := []string{}
	for name in names {
		if name.starts_with('.') {
			continue
		}
		if is_dir(name) {
			found := if tests { walk_ext(name, '_test.v') } else { walk_ext(name, '.v') }
			if found.len > 0 || (!tests && walk_ext(name, '.vsh').len > 0) {
				paths << name
			}
		} else if tests && name.ends_with('_test.v') {
			paths << name
		} else if !tests && (name.ends_with('.v') || name.ends_with('.vsh')) {
			paths << name
		}
	}
	return paths
}

// count_tests is how many test files the paths hold, for the log.
fn count_tests(paths []string) int {
	mut n := 0
	for p in paths {
		n += if is_dir(p) { walk_ext(p, '_test.v').len } else { 1 }
	}
	return n
}

// vcc is `v -cc <cc>` followed by args. With gcc, V's module cache
// makes every build about three times slower: 40 s against 12 s for a small
// test on Windows, most of it spent scanning cached objects' dependencies
// and replaying a build that V's cached path gives up on. On Linux it does
// the same to tcc's: 144 s of processor time against 50 s for
// flowsheet/units_test.v, and 3.7 GB of memory against 0.5 (M15's step 1).
// So only Windows' tcc, which is as fast either way, builds with the cache.
// V has no `+` for arrays: `<<` appends one element, or every element of
// another array, like Go's append(a, b...).
fn vcc(cc string, args []string) []string {
	mut cmd := ['v', '-cc', cc]
	if cc != 'tcc' || user_os() != 'windows' {
		cmd << '-nocache'
	}
	cmd << args
	return cmd
}

args := arguments()
i := args.index('-cc') // -1 when absent; index does not return an Option
cc := if i < 0 {
	'tcc'
} else {
	args[i + 1] or {
		eprintln('-cc needs a value, e.g. -cc gcc')
		exit(2)
	}
}

// Run from the project root, wherever the script was started from.
chdir(dir(dir(@FILE)))!

// CI builds the V commit pinned in .v-version. @VCURRENTHASH is the commit
// of the V that compiled this script, filled in at compile time. Warn
// rather than fail: a local V that differs from CI's is fine while
// experimenting, but it explains "passes here, fails in CI".
pinned := read_file('.v-version')!.trim_space()
if !pinned.starts_with(@VCURRENTHASH) {
	eprintln('warning: local V is ${@VCURRENTHASH} but CI pins ${pinned[..7]} (.v-version)')
}

// `$if` is evaluated at compile time, like a Go build tag but inline.
ext := $if windows { '.exe' } $else { '' }
// A fresh name per run, removed at the end: on Windows the previous run's
// binary can still be locked (antivirus scanning it, typically) when the
// next build tries to overwrite it.
tag := '${cc}_${getpid()}'
exe := join_path(temp_dir(), 'reflux_check_${tag}${ext}')
exe_prod := join_path(temp_dir(), 'reflux_check_${tag}_prod${ext}')

// `v test` builds the tests of one folder into one program, up to 32 of them,
// and runs them file by file if it fails. A build peaks near 1 GB, so run 4
// at a time. It stops a program after 300 s unless told otherwise, and six of
// reflux's tests take longer alone, eos/flash_test.v up to 51 minutes on a
// busy laptop: an hour, so that a test that hangs is still named. VJOBS and
// VTEST_TIMEOUT set by hand win.
if getenv('VJOBS') == '' {
	setenv('VJOBS', '4', true)
}
if getenv('VTEST_TIMEOUT') == '' {
	setenv('VTEST_TIMEOUT', '3600', true)
}
sources := own_paths(false)
tests := own_paths(true)
println("checking the tree's own ${tests.len} test paths (${count_tests(tests)} test files), never .claude/")
if '--list' in args {
	println('sources: ${sources.join(' ')}')
	println('tests: ${tests.join(' ')}')
	exit(0)
}
mut fmt_cmd := ['v', 'fmt', '-verify']
fmt_cmd << sources
run(fmt_cmd)
mut vet_cmd := ['v', 'vet']
vet_cmd << sources
run(vet_cmd)
mut test_args := ['-W', 'test']
test_args << tests
run(vcc(cc, test_args))
run(vcc(cc, ['-W', '-o', exe, '.']))
smoke(exe, join_path(temp_dir(), 'reflux_check_${tag}'))
if cc != 'tcc' {
	// tcc does no optimisation, so -prod only means something with gcc or clang.
	run(vcc(cc, ['-prod', '-o', exe_prod, '.']))
	smoke(exe_prod, join_path(temp_dir(), 'reflux_check_${tag}_prod'))
}
rm(exe) or {}
rm(exe_prod) or {}
println('\nAll checks passed with ${cc}.')
