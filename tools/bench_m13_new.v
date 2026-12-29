// bench_m13_new times what M13 added (step 18, criterion 14), as tools/gen_m13_bench.py
// runs it between DWSIM's own runs of the same vessel:
//
//     v -prod -cc gcc -o bench_m13_new.exe tools/bench_m13_new.v
//     bench_m13_new.exe dynamic FILE NAME TOL REPEATS     # a run through time, at a tolerance
//     bench_m13_new.exe reconcile FILE NAME REPEATS       # a reconciliation
//
// As bench_m13: loaded once, run once untimed, then timed.
module main

import dynamics
import flowsheet
import json2
import os
import reactors
import study
import time

struct Timed {
	ms     []f64
	steps  int
	times  []f64 // s
	t      []f64 // the first vessel's, K
	p      []f64 // and Pa
	values []f64 // a reconciliation's inputs
	solves int
	error  string
}

fn ms_since(t0 u64) f64 {
	return f64(time.sys_mono_now() - t0) / 1e6
}

fn run_dynamic(path string, name string, tol f64, repeats int) !Timed {
	l := flowsheet.load(path, makers: reactors.makers())!
	found := l.dynamics.filter(it.name == name)[0] or { return error('no run ${name}') }
	plan := flowsheet.DynamicPlan{
		...found
		tol: tol
	}
	mut r := dynamics.run(l, plan)!
	mut ms := []f64{}
	for _ in 0 .. repeats {
		t0 := time.sys_mono_now()
		r = dynamics.run(l, plan)!
		ms << ms_since(t0)
	}
	v := r.vessels[0]
	return Timed{
		ms:    ms
		steps: r.steps
		times: r.times
		t:     v.t
		p:     v.p
	}
}

fn run_reconcile(path string, name string, repeats int) !Timed {
	l := flowsheet.load(path, makers: reactors.makers())!
	plan := l.reconciliations.filter(it.name == name)[0] or {
		return error('no reconciliation ${name}')
	}
	mut r := study.reconcile(l, plan)
	mut ms := []f64{}
	for _ in 0 .. repeats {
		t0 := time.sys_mono_now()
		r = study.reconcile(l, plan)
		ms << ms_since(t0)
	}
	if !r.ok {
		return error(r.error)
	}
	return Timed{
		ms:     ms
		values: r.inputs.map(it.value)
		solves: r.solves
	}
}

// dispatch runs the mode the arguments name.
fn dispatch(args []string) !Timed {
	mode, path, name := args[0] or { '' }, args[1] or { '' }, args[2] or { '' }
	if mode == 'dynamic' {
		return run_dynamic(path, name, (args[3] or { '1e-6' }).f64(), (args[4] or { '1' }).int())
	}
	if mode == 'reconcile' {
		return run_reconcile(path, name, (args[3] or { '1' }).int())
	}
	return error('usage: bench_m13_new dynamic FILE NAME TOL REPEATS | reconcile FILE NAME REPEATS')
}

fn main() {
	$if !prod {
		eprintln('build with -prod: v -prod -cc gcc -o bench_m13_new.exe tools/bench_m13_new.v')
		exit(1)
	}
	t := dispatch(os.args[1..]) or {
		Timed{
			error: err.msg()
		}
	}
	println(json2.encode(t))
	if t.error != '' {
		exit(1)
	}
}
