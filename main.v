// reflux's command line (M4, D11; M9, D12):
//
//     reflux solve plant.toml [--json results.json] [--csv streams.csv] [--trace]
//     reflux study plant.toml [NAME] [--json study.json] [--csv study.csv] [--workers N]
//     reflux optimize plant.toml [NAME] [--json optimum.json] [--csv iterations.csv] [--workers N]
//     reflux fit reactions.toml [NAME] [--json fit.json] [--csv residuals.csv]
//     reflux kinetics check FILE [T P NAME=y ...] [--json OUT]
//     reflux kinetics explain FILE T P NAME=y ...
//     reflux water SPEC SPEC [--if97] [--json OUT]
//     reflux demo [T P]
//
// From the source, `v run . solve testdata/flowsheets/reference.toml`.
module main

import columns
import flowsheet
import os
import quantity
import reactors
import strings

const usage = 'usage:
  reflux solve FILE [--json OUT] [--csv OUT] [--trace]
      Solve a flowsheet file (docs/flowsheet-format.md) and print its stream
      table. --json writes the results (docs/report-format.md), --csv the
      streams, and --trace prints every pass of every loop.
  reflux study FILE [NAME] [--json OUT] [--csv OUT] [--workers N]
      Run a study in the file, by NAME if it has more than one, and print
      its points; --json and --csv write them (docs/report-format.md).
      --workers runs it on N threads, the processors by default.
  reflux optimize FILE [NAME] [--json OUT] [--csv OUT] [--workers N]
      Run an optimisation in the file, by NAME if it has more than one, and
      print its optimum and iterations; --json and --csv write them
      (docs/report-format.md). --workers differentiates by N inputs at once,
      the processors by default.
  reflux fit FILE [NAME] [--json OUT] [--csv OUT]
      Fit constants in the file to its data, by NAME if it has more than
      one fit: rate constants to rates, or kij or the pairs of an activity
      model to bubble points. It prints each with its 95% interval; --json
      and --csv write the fit and its residuals (docs/report-format.md).
  reflux kinetics check FILE [T P NAME=y ...] [--json OUT]
  reflux kinetics explain FILE T P NAME=y ...
      Check the reactions in a file, or explain its rates at a state:
      reflux kinetics help says more.
  reflux water SPEC SPEC [--if97] [--json OUT]
      The properties of water at a state, as T=450degC P=40bar, by IAPWS-95 or
      IF97: reflux water help says more.
  reflux envelope FILE [--stream NAME] [--json OUT]
  reflux envelope FILE --binary A B --at "300 K" [--json OUT]
      The phase envelope and critical points of a stream on the file\'s
      model, or a P-x-y or T-x-y diagram of two of its compounds: reflux
      envelope help says more.
  reflux serve [--lsp]
      The service the application talks to (docs/service.md): JSON-RPC 2.0
      on stdin and stdout, one message a line, or LSP\'s Content-Length
      headers with --lsp, as a language server for an editor.
  reflux demo [T P]
      The thermodynamics and the flash, on compounds from the database:
      n-butane at T in K and P in bar, by default 350 K and 9.4573 bar.
  reflux version
  reflux help

The exit status is 0 when it worked, 1 when the flowsheet failed or a report
could not be written, and 2 when the command is wrong. A study that ran is 0,
even with failed points, which its table lists; an optimisation is 0 only
with an optimum, and a fit only with a fit.'

fn main() {
	mut c := Console{
		live: true
	}
	exit(run(os.args[1..], mut c))
}

// Console is where a command's output goes: printed as it comes when the
// program runs, and kept for main_test.v to read when it doesn't.
struct Console {
	live bool
mut:
	out strings.Builder = strings.new_builder(1024)
	err strings.Builder = strings.new_builder(256)
}

fn (mut c Console) say(s string) {
	if c.live {
		println(s)
	} else {
		c.out.writeln(s)
	}
}

// line is say, for flowsheet.Lines: --trace's passes as they're made.
fn (mut c Console) line(s string) {
	c.say(s)
}

fn (mut c Console) complain(s string) {
	if c.live {
		eprintln(s)
	} else {
		c.err.writeln(s)
	}
}

// run runs the command in args, and returns its exit status.
fn run(args []string, mut c Console) int {
	command := args[0] or { '' }
	match command {
		'solve' {
			return solve(args[1..], mut c)
		}
		'study' {
			return study_command(args[1..], mut c)
		}
		'optimize' {
			return optimize_command(args[1..], mut c)
		}
		'fit' {
			return fit_command(args[1..], mut c)
		}
		'demo' {
			return demo(args[1..], mut c)
		}
		'kinetics' {
			return kinetics_command(args[1..], mut c)
		}
		'water' {
			return water_command(args[1..], mut c)
		}
		'envelope' {
			return envelope_command(args[1..], mut c)
		}
		'serve' {
			return serve_command(args[1..], mut c)
		}
		'version', '--version' {
			c.say('reflux ${flowsheet.version()}')
			return 0
		}
		'help', '--help', '-h' {
			c.say(usage)
			return 0
		}
		'' {
			c.complain(usage)
			return 2
		}
		else {
			hint := did_you_mean(command, ['solve', 'study', 'optimize', 'fit', 'kinetics', 'water',
				'envelope', 'serve', 'demo', 'version', 'help'])
			c.complain('reflux: no command ${command}${hint}\n\n${usage}')
			return 2
		}
	}
}

fn did_you_mean(name string, accepted []string) string {
	close := quantity.closest(name, accepted)
	return if close.len > 0 { ' (did you mean ${close.join(', ')}?)' } else { '' }
}

// Options are solve's.
struct Options {
mut:
	file  string
	json  string
	csv   string
	trace bool
}

// options reads solve's arguments. An option's file can follow it, or an `=`.
fn options(args []string) !Options {
	mut o := Options{}
	mut i := 0
	for i < args.len {
		arg := args[i]
		i++
		name := arg.all_before('=')
		if name in ['--json', '--csv'] {
			mut value := arg.all_after_first('=')
			if !arg.contains('=') {
				if i >= args.len || args[i].starts_with('-') {
					return error('${name} needs a file name')
				}
				value = args[i]
				i++
			}
			if value == '' {
				return error('${name} needs a file name')
			}
			if (name == '--json' && o.json != '') || (name == '--csv' && o.csv != '') {
				return error('${name} is given twice')
			}
			if name == '--json' {
				o.json = value
			} else {
				o.csv = value
			}
		} else if arg == '--trace' {
			o.trace = true
		} else if arg.starts_with('-') {
			return error('no option ${arg}${did_you_mean(name, ['--json', '--csv', '--trace'])}')
		} else if o.file != '' {
			return error('one flowsheet at a time, not ${o.file} and ${arg}')
		} else {
			o.file = arg
		}
	}
	if o.file == '' {
		return error('it needs a flowsheet file')
	}
	// A report mustn't be written over the flowsheet, or over the other report.
	for flag, path in {
		'--json': o.json
		'--csv':  o.csv
	} {
		if path != '' && same_file(path, o.file) {
			return error('${flag} ${path} would overwrite the flowsheet')
		}
	}
	// os.real_path('') is '', so no file is the same as no --csv.
	if o.json != '' && same_file(o.json, o.csv) {
		return error('--json and --csv name the same file, ${o.json}')
	}
	return o
}

// same_file is whether two paths name one file. On Windows names differ in
// case and still name one file.
fn same_file(a string, b string) bool {
	x, y := os.real_path(a), os.real_path(b)
	return $if windows { x.to_lower() == y.to_lower() } $else { x == y }
}

// solve solves a flowsheet file and reports it (D11): a stream table on
// stdout, and the JSON and CSV it's asked for.
fn solve(args []string, mut c Console) int {
	o := options(args) or {
		c.complain('reflux solve: ${err.msg()}\n\n${usage}')
		return 2
	}
	loaded := flowsheet.load(o.file, makers: unit_makers()) or {
		return failed(o, flowsheet.load_failure(err), false, mut c)
	}
	// --trace prints each pass as it's made, before the table (M14's D14).
	mut t := flowsheet.tracing(mut c)
	sol := solved(loaded, o.trace, mut t) or {
		if o.trace {
			t.finish()
		}
		return failed(o, loaded.failure(err), o.trace, mut c)
	}
	if o.trace {
		t.finish()
	}
	r := flowsheet.Report{
		...loaded.report(sol)
		file: o.file
	}
	c.say(r.table())
	if o.json != '' && !write(o.json, r.json(), mut c) {
		return 1
	}
	if o.csv != '' && !write(o.csv, r.csv(), mut c) {
		return 1
	}
	return 0
}

// solved is the file solved, its passes traced as they're made if asked.
fn solved(loaded flowsheet.Loaded, trace bool, mut t flowsheet.Tracing) !flowsheet.Solution {
	if trace {
		return loaded.solve_watched(mut t)
	}
	return loaded.solve()
}

// failed reports a failure: on stderr, and as JSON if that was asked for;
// with --trace, a solve's passes were printed as they were made (traced),
// and a file that didn't load says that nothing was iterated. A CSV left from an earlier run is removed,
// so that nothing on disk can be taken for this run's streams.
fn failed(o Options, report flowsheet.Report, traced bool, mut c Console) int {
	r := flowsheet.Report{
		...report
		file: o.file
	}
	if o.trace && !traced {
		c.say(r.trace())
	}
	e := r.error or { flowsheet.ErrorReport{} }
	c.complain('reflux: ${located(o.file, e)}')
	if !o.trace && r.blocks.any(it.residuals.len > 0) {
		c.complain('(--trace shows every pass)')
	}
	if o.csv != '' && os.exists(o.csv) {
		os.rm(o.csv) or { c.complain('reflux: ${o.csv}: ${err.msg()}') }
	}
	if o.json != '' {
		write(o.json, r.json(), mut c)
	}
	return 1
}

// located is a failure as a compiler puts one: the file and line first, which
// an editor can jump to, then what and why.
fn located(file string, e flowsheet.ErrorReport) string {
	mut place := file
	if e.line > 0 {
		place += ':${e.line}'
	}
	// A file that can't be read is its own key.
	what := if e.key != '' && e.key != file {
		'${e.key}: '
	} else if e.unit != '' {
		'${e.unit}: '
	} else {
		''
	}
	hint := if e.suggestions.len > 0 { ' (did you mean ${e.suggestions.join(', ')}?)' } else { '' }
	return '${place}: ${what}${e.reason}${hint}'
}

// write writes a report's file, and says so if it can't.
fn write(path string, text string, mut c Console) bool {
	os.write_file(path, text) or {
		c.complain('reflux: ${path}: ${err.msg()}')
		return false
	}
	return true
}

// unit_makers is every unit type the command line's files may use beyond
// M4's: the reactors' (M9) and the columns' (M7).
fn unit_makers() map[string]flowsheet.Maker {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	return makers
}
