// bench_m13 times reflux for M13 step 18 (criterion 14), as tools/gen_m13_bench.py runs
// it: this tree's and v0.12.0's, which it builds from the same file, in turns.
//
//     v -prod -cc gcc -o bench_m13.exe tools/bench_m13.v
//     bench_m13.exe --build                         # how it was built
//     bench_m13.exe solve FILE REPEATS              # one solve, by the file's own method
//     bench_m13.exe study FILE NAME REPEATS         # a study on one worker
//     bench_m13.exe optimize FILE NAME REPEATS      # an optimisation
//
// Each mode loads the file once, runs once untimed, then times REPEATS runs, and prints
// one JSON object. Runs through time and reconciliations, which v0.12.0 hasn't, are
// bench_m13_new.v's. It's a .v program, not a .vsh script, because a script runs whenever V
// compiles it (docs/v-for-go.md, §1).
module main

import benchmarks
import flowsheet
import json2
import os
import reactors
import study
import time

struct Timed {
	ms     []f64
	values []f64 // the products' flows, a study's outputs or an optimum's inputs
	passes int   // of every block a solve iterated
	solves int
	error  string
}

fn ms_since(t0 u64) f64 {
	return f64(time.sys_mono_now() - t0) / 1e6
}

fn run_solve(path string, repeats int) !Timed {
	l := flowsheet.load(path, makers: reactors.makers())!
	mut sol := l.solve()!
	mut ms := []f64{}
	for _ in 0 .. repeats {
		t0 := time.sys_mono_now()
		sol = l.solve()!
		ms << ms_since(t0)
	}
	mut passes := 0
	for h in sol.history {
		passes += h.residuals.len
	}
	mut names := sol.streams.keys()
	names.sort()
	return Timed{
		ms:     ms
		passes: passes
		values: names.map((sol.streams[it] or { panic(it) }).total())
	}
}

fn run_study(path string, name string, repeats int) !Timed {
	l := flowsheet.load(path, makers: reactors.makers())!
	plan := l.studies.filter(it.name == name)[0] or { return error('no study ${name}') }
	mut last := study.run(l, plan, workers: 1)
	mut ms := []f64{}
	for _ in 0 .. repeats {
		t0 := time.sys_mono_now()
		last = study.run(l, plan, workers: 1)
		ms << ms_since(t0)
	}
	if !last.points.all(it.status == .solved) {
		return error('a point did not solve')
	}
	mut values := []f64{}
	for p in last.points {
		values << p.outputs
	}
	return Timed{
		ms:     ms
		values: values
	}
}

fn run_optimize(path string, name string, repeats int) !Timed {
	l := flowsheet.load(path, makers: reactors.makers())!
	plan := l.optimizations.filter(it.name == name)[0] or {
		return error('no optimisation ${name}')
	}
	mut o := study.optimize(l, plan)
	mut ms := []f64{}
	for _ in 0 .. repeats {
		t0 := time.sys_mono_now()
		o = study.optimize(l, plan)
		ms << ms_since(t0)
	}
	if !o.ok {
		return error(o.error)
	}
	return Timed{
		ms:     ms
		values: o.inputs
		solves: o.solves
	}
}

// dispatch runs the mode the arguments name.
fn dispatch(args []string) !Timed {
	mode, path := args[0] or { '' }, args[1] or { '' }
	if mode == 'solve' {
		return run_solve(path, (args[2] or { '1' }).int())
	}
	name, repeats := args[2] or { '' }, (args[3] or { '1' }).int()
	if mode == 'study' {
		return run_study(path, name, repeats)
	}
	if mode == 'optimize' {
		return run_optimize(path, name, repeats)
	}
	return error('usage: bench_m13 --build | solve FILE REPEATS | study FILE NAME REPEATS | optimize FILE NAME REPEATS')
}

fn main() {
	$if !prod {
		eprintln('build with -prod: v -prod -cc gcc -o bench_m13.exe tools/bench_m13.v')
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
