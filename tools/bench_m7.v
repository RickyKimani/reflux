// bench_m7 times reflux for M7 step 15 (D21, criterion 13), as
// tools/gen_m7_bench.py runs it between ChemSep's and DWSIM's runs of the
// same:
//
//     v -prod -cc gcc -o bench_m7.exe tools/bench_m7.v
//     bench_m7.exe --build                          # how it was built
//     bench_m7.exe solve FILE REPEATS               # one solve of a file
//     bench_m7.exe study FILE WORKERS WARM REPEATS  # the 50-point study
//
// Each mode loads the file once, runs once untimed, then times REPEATS runs,
// and prints one JSON object. The study varies the column's reflux ratio,
// its first spec, from 1.5 to 4 in 50 points, the distillate's propane at
// each; WARM is 1 for each point from its neighbour, as a study runs. It's
// a .v program, not a .vsh script, because a script runs whenever V
// compiles it (docs/v-for-go.md).
module main

import benchmarks
import columns
import flowsheet
import json2
import os
import study
import time

struct Timed {
	ms     []f64
	values []f64 // the study's propane at each point
	error  string
}

fn ms_since(t0 u64) f64 {
	return f64(time.sys_mono_now() - t0) / 1e6
}

fn load_file(path string, extra string) !flowsheet.Loaded {
	return flowsheet.load_text(os.read_file(path)! + extra,
		makers: columns.makers()
		dir:    os.dir(path)
	)
}

const reflux_study = '\n[study.reflux]\nvary = [{ key = "unit.column.specs[0]", from = "1.5", to = "4", points = 50 }]\nreport = { propane = "top.n[propane] / top.F" }\n'

fn run_study(path string, workers int, warm bool, repeats int) !Timed {
	l := load_file(path, reflux_study)!
	plan := l.studies[0]
	mut ms := []f64{}
	mut last := study.run(l, plan, workers: workers, warm: warm)
	for _ in 0 .. repeats {
		t0 := time.sys_mono_now()
		last = study.run(l, plan, workers: workers, warm: warm)
		ms << ms_since(t0)
	}
	if !last.points.all(it.status == .solved) {
		return error('a point did not solve')
	}
	return Timed{
		ms:     ms
		values: last.points.map(it.outputs[0])
	}
}

fn run_solve(path string, repeats int) !Timed {
	l := load_file(path, '')!
	_ := l.solve()!
	mut ms := []f64{}
	for _ in 0 .. repeats {
		t0 := time.sys_mono_now()
		_ := l.solve()!
		ms << ms_since(t0)
	}
	return Timed{
		ms: ms
	}
}

// dispatch runs the mode the arguments name.
fn dispatch(args []string) !Timed {
	mode := args[0] or { '' }
	if mode == 'study' {
		return run_study(args[1] or { '' }, (args[2] or { '1' }).int(), (args[3] or { '1' }) == '1',
			(args[4] or { '1' }).int())
	}
	if mode == 'solve' {
		return run_solve(args[1] or { '' }, (args[2] or { '1' }).int())
	}
	return error('usage: bench_m7 --build | solve FILE REPEATS | study FILE WORKERS WARM REPEATS')
}

fn main() {
	$if !prod {
		eprintln('build with -prod: v -prod -cc gcc -o bench_m7.exe tools/bench_m7.v')
		exit(1)
	}
	args := os.args[1..]
	if args == ['--build'] {
		println(json2.encode(benchmarks.Build{
			compiler: benchmarks.compiler()
			v:        @VCURRENTHASH
		}))
		return
	}
	t := dispatch(args) or {
		Timed{
			error: err.msg()
		}
	}
	println(json2.encode(t))
	if t.error != '' {
		exit(1)
	}
}
