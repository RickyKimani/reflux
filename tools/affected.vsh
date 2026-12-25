#!/usr/bin/env -S v

// affected.vsh checks what a change can break, and nothing else (M12's step
// 0, D17): the test files that can see a file changed since BASE, by the
// imports, then fmt and vet on the changed files, `v -check` on changed
// scripts and programs, and reflux's build and smoke runs if reflux can see
// the change. The `affected` module decides; this runs it.
//
//     v run tools/affected.vsh                # changed since main, tcc
//     v run tools/affected.vsh m12-thermo~3   # changed since a commit
//     v run tools/affected.vsh -cc gcc        # gcc, as check.vsh -cc gcc
//     v run tools/affected.vsh --list         # what it would run, and why
//
// "Changed" is the tree as it stands against where it left BASE (their merge
// base), so committed, staged, unstaged and untracked files all count. It is
// not a full check: tools/check.vsh is, and CI runs it on every push.
import affected

// lines is a command's output, a line each, or the script stops.
fn lines(cmd []string) []string {
	r := exec(cmd)
	if r.exit_code != 0 {
		eprintln('${cmd.join(' ')} failed: ${r.output}')
		exit(1)
	}
	return r.output.split_into_lines().map(it.trim_space()).filter(it != '')
}

// run executes one command and stops the script if it fails, as check.vsh's.
fn run(cmd []string) {
	println('\n> ${cmd.join(' ')}')
	code := system_args(cmd)
	if code != 0 {
		eprintln('\nFAILED (exit ${code}): ${cmd.join(' ')}')
		exit(code)
	}
}

// expect runs a command that must exit with `want`, as check.vsh's.
fn expect(cmd []string, want int) {
	println('\n> ${cmd.join(' ')}    (should exit ${want})')
	code := system_args(cmd)
	if code != want {
		eprintln('\nFAILED (exit ${code}, not ${want}): ${cmd.join(' ')}')
		exit(1)
	}
}

// smoke is check.vsh's smoke runs; keep the two the same.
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

// vcc is `v -cc <cc>`, with -nocache for all but Windows' tcc, as
// check.vsh's, which says why.
fn vcc(cc string, args []string) []string {
	mut cmd := ['v', '-cc', cc]
	if cc != 'tcc' || user_os() != 'windows' {
		cmd << '-nocache'
	}
	cmd << args
	return cmd
}

args := arguments()[1..]
mut cc := 'tcc'
mut since := 'main'
mut list := false
for k := 0; k < args.len; k++ {
	a := args[k]
	if a == '-cc' {
		k++
		cc = args[k] or {
			eprintln('-cc needs a value, e.g. -cc gcc')
			exit(2)
		}
	} else if a == '--list' {
		list = true
	} else if a.starts_with('-') {
		eprintln('unknown option ${a}; usage: v run tools/affected.vsh [BASE] [-cc CC] [--list]')
		exit(2)
	} else {
		since = a
	}
}

chdir(dir(dir(@FILE)))!
from := lines(['git', 'merge-base', since, 'HEAD'])[0]
mut changed := lines(['git', 'diff', '--name-only', from])
changed << lines(['git', 'ls-files', '--others', '--exclude-standard'])
changed = changed.filter(!it.starts_with('.claude/'))
changed.sort()
p := affected.plan(affected.read_tree(getwd()), changed)

println('changed since ${since} (${from[..10]}): ${changed.len} files')
for m in p.modules {
	println('  module ${m}: ${p.reasons[m]}')
}
println('${p.tests.len} test files:')
for t in p.tests {
	println('  ${t.path}: ${t.why}')
}
println('build and smoke reflux: ${p.build}')
for n in p.notes {
	println('note: ${n}')
}
if list {
	exit(0)
}

if p.sources.len > 0 {
	mut fmt_cmd := ['v', 'fmt', '-verify']
	fmt_cmd << p.sources
	run(fmt_cmd)
	mut vet_cmd := ['v', 'vet']
	vet_cmd << p.sources
	run(vet_cmd)
}
for program in p.programs {
	run(vcc(cc, ['-W', '-check', program]))
}
if p.tests.len > 0 {
	if getenv('VJOBS') == '' {
		setenv('VJOBS', '4', true)
	}
	if getenv('VTEST_TIMEOUT') == '' {
		setenv('VTEST_TIMEOUT', '3600', true) // as check.vsh, which says why
	}
	mut test_args := ['-W', 'test']
	test_args << p.tests.map(it.path)
	run(vcc(cc, test_args))
}
if p.build {
	ext := $if windows { '.exe' } $else { '' }
	tag := '${cc}_${getpid()}'
	exe := join_path(temp_dir(), 'reflux_affected_${tag}${ext}')
	run(vcc(cc, ['-W', '-o', exe, '.']))
	smoke(exe, join_path(temp_dir(), 'reflux_affected_${tag}'))
	rm(exe) or {}
}
println('\nAll affected checks passed with ${cc}${if p.notes.len > 0 {
	'; see the notes above'
} else {
	''
}}.')
