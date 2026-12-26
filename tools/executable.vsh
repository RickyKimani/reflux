#!/usr/bin/env -S v

// executable.vsh holds a built reflux to what only a process can show: its
// exit status, stdout apart from stderr, no colour in a pipe or a file, and
// where it finds its data.
//
//     v run tools/executable.vsh path/to/reflux
//
// check.vsh and affected.vsh run it on each reflux they build, so CI does on
// Windows and Linux, with tcc and gcc. What each command says is
// main_test.v's to check, in process, where a run costs milliseconds.

// Ran is what one run of reflux came to.
struct Ran {
	args string
	code int
	out  string
	err  string
}

// reflux runs the program with its streams in pipes, line ends as `\n`.
fn reflux(exe string, args []string) Ran {
	mut p := new_process(exe)
	p.set_args(args)
	p.set_redirect_stdio()
	p.run()
	out := p.stdout_slurp()
	err := p.stderr_slurp()
	p.wait()
	defer {
		p.close()
	}
	return Ran{args.join(' '), p.code, out.replace('\r\n', '\n'), err.replace('\r\n', '\n')}
}

// must stops the script, showing the run, unless ok.
fn (r Ran) must(ok bool, what string) {
	if !ok {
		eprintln('\nFAILED: reflux ${r.args}: ${what}\nexit ${r.code}\nstdout:\n${r.out}\nstderr:\n${r.err}')
		exit(1)
	}
}

// answers is a run that worked: exit status 0, and nothing on stderr.
fn (r Ran) answers() {
	r.must(r.code == 0, 'it should exit 0')
	r.must(r.out != '' && r.err == '', 'its answer goes to stdout, and nothing to stderr')
	r.must(!r.out.contains('\x1b'), 'a pipe gets no escape sequences')
}

// fails is a run that didn't: its status, and the reason, which begins with
// what, on stderr alone.
fn (r Ran) fails(status int, what string) {
	r.must(r.code == status, 'it should exit ${status}')
	r.must(r.out == '', 'a failure leaves stdout empty')
	r.must(r.err.starts_with(what), 'stderr should begin: ${what}')
	r.must(!r.err.contains('\x1b'), 'a pipe gets no escape sequences')
}

exe := arguments()[1] or {
	eprintln('usage: v run tools/executable.vsh REFLUX')
	exit(2)
}
if !is_file(exe) {
	eprintln('${exe}: no such program; build one with `v -o reflux .`')
	exit(2)
}
// The caller's own colour settings, which a run would inherit.
unsetenv('NO_COLOR')
unsetenv('CLICOLOR_FORCE')
unsetenv('REFLUX_DATA')

// 0: the version and the help, asked for either way.
version := reflux(exe, ['--version'])
version.answers()
version.must(version.out.starts_with('reflux ') && version.out.count('\n') == 1,
	'a line, reflux and its version')
version.must(version == Ran{
	...reflux(exe, ['version'])
	args: version.args
}, '`reflux version` says the same')
help := reflux(exe, ['--help'])
help.answers()
solve := reflux(exe, ['solve', '--help'])
solve.answers()
solve.must(solve.out == reflux(exe, ['help', 'solve']).out && solve.out != help.out,
	"it's solve's own help, as `reflux help solve` is")

// 2: a wrong command, with its own usage. reflux alone is one, and prints
// the help.
nothing := reflux(exe, [])
nothing.fails(2, help.out)
reflux(exe, ['solv']).fails(2, 'reflux: no command solv (did you mean solve?)\n')
slip := reflux(exe, ['solve', 'plant.toml', '--jason', 'out.json'])
slip.fails(2, 'reflux solve: no option --jason (did you mean --json?)\n')
slip.must(slip.err.contains('\nUsage: reflux solve FILE '), "solve's usage follows")

// 1: a command that's right, on a file that isn't there.
reflux(exe, ['solve', 'missing.toml']).fails(1, "reflux: missing.toml: it can't be read")

// A report goes to its file, and a script that forces colour still gets a
// plain table and a plain report: only help and errors have any.
report := join_path(temp_dir(), 'reflux_executable_${getpid()}.json')
steam := ['water', 'T=450degC', 'P=40bar', '--json', report]
plain := reflux(exe, steam)
plain.answers()
json := read_file(report)!
plain.must(json.starts_with('{') && !json.contains('\x1b'), 'its report is JSON')
setenv('CLICOLOR_FORCE', '1', true)
again := reflux(exe, steam)
again.must(again == plain && read_file(report)! == json, 'colour changes no table and no report')
rm(report)!
forced := reflux(exe, ['--help'])
forced.must(forced.code == 0 && forced.out.contains('\x1b[') && forced.err == '',
	'CLICOLOR_FORCE colours help in a pipe')
wrong := reflux(exe, ['solv'])
wrong.must(wrong.code == 2 && wrong.err.contains('\x1b[') && wrong.out == '',
	'CLICOLOR_FORCE colours an error in a pipe')
setenv('NO_COLOR', '1', true)
still := reflux(exe, ['--help'])
still.must(still == help, 'NO_COLOR turns it off again')
reflux(exe, ['solv']).fails(2, 'reflux: no command solv')
unsetenv('NO_COLOR')
unsetenv('CLICOLOR_FORCE')

// Its data (M15's D14): $REFLUX_DATA, then the data folder beside the program,
// then the source tree's. The data beside this copy of it has methane alone,
// so which one a run used shows in whether it knows water.
tree := join_path(dir(dir(real_path(@FILE))))
source := join_path(tree, 'data')
folder := join_path(temp_dir(), 'reflux_executable_${getpid()}')
beside := join_path(folder, 'data')
mkdir_all(join_path(beside, 'components'))!
defer {
	rmdir_all(folder) or {}
}
moved := join_path(folder, file_name(exe))
cp(exe, moved)!
chmod(moved, 0o755)!
cp(join_path(source, 'components', '74-82-8.toml'), join_path(beside, 'components', '74-82-8.toml'))!
water := ['solve', join_path(tree, 'examples', 'mixing-water.toml')]
// A folder called data that isn't a data root is somebody else's.
tree_s := reflux(moved, water)
tree_s.answers()
mkdir_all(join_path(beside, 'vendor', 'chemsep'))!
own := reflux(moved, water)
own.must(own.code == 1 && own.err.contains('no compound water'), 'it should use the data beside it')
setenv('REFLUX_DATA', source, true)
named := reflux(moved, water)
named.must(named == tree_s, 'REFLUX_DATA goes before the data beside it')
unsetenv('REFLUX_DATA')
println("${exe}: its exit statuses, streams, colours and data are the command line's contract")
