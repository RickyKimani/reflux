// M10b step 0: what the cost spike's Python loop does, in V, for its V side.
// The reference flowsheet (format 3, with a 50-point study of the cooler's
// outlet T) loaded once, then timed: solves cold and warm, the report made
// and written as JSON, the study by study.run, and a loop of warm solves
// over the study's points. Build it as the library is built:
//
//     v -cc gcc -prod -cflags -ffp-contract=off -o vloop spike/python_units/vloop.v
//     vloop [solves]
//
// It prints one JSON object of nanoseconds per operation, for cost.py.
import columns
import flowsheet
import os
import reactors
import study
import time

fn makers() map[string]flowsheet.Maker {
	mut m := reactors.makers()
	for kind, maker in columns.makers() {
		m[kind] = maker
	}
	return m
}

// text is the reference flowsheet as cost.py makes it: format 3, and the
// study.
fn text() string {
	base := os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml')) or {
		panic(err)
	}
	return base.replace('format = 1', 'format = 3') + study_table
}

const study_table = '
[study.cooler]
vary = [{ key = "unit.cooler.outlet_T", from = "210 K", to = "259 K", points = 50 }]
report = { gas = "gas.F", product = "product.F", duty = "cooler.duty" }
'

fn per(sw time.StopWatch, n int) f64 {
	return f64(sw.elapsed().nanoseconds()) / f64(n)
}

fn main() {
	n := if os.args.len > 1 { os.args[1].int() } else { 1000 }
	l := flowsheet.load_text(text(), makers: makers())!
	mut sol := l.solve()!
	mut sw := time.new_stopwatch()
	for _ in 0 .. n {
		sol = l.solve()!
	}
	cold := per(sw, n)
	sw.restart()
	for _ in 0 .. n {
		sol = l.solve_from(flowsheet.Start{ last: sol })!
	}
	warm := per(sw, n)
	sw.restart()
	mut r := l.report(sol)
	for _ in 0 .. n {
		r = l.report(sol)
	}
	report := per(sw, n)
	sw.restart()
	mut j := ''
	for _ in 0 .. n {
		j = r.json()
	}
	json := per(sw, n)
	plan := l.studies[0]
	runs := 20
	sw.restart()
	mut passes := 0
	for _ in 0 .. runs {
		res := study.run(l, plan, workers: 1)
		passes = 0
		for p in res.points {
			passes += p.passes
		}
	}
	built_in := per(sw, runs)
	// The loop: each point set by key and solved from the last two, as
	// cost.py's Python loop does through the prototype: in the study's chunks
	// of 8, each chunk's first point cold, and all warm.
	input := l.input('unit.cooler.outlet_T')!
	values := []f64{len: 50, init: 210.0 + f64(index)}
	sw.restart()
	for _ in 0 .. runs {
		sweep(l, input, values, plan.chunk)!
	}
	chunked := per(sw, runs)
	sw.restart()
	for _ in 0 .. runs {
		sweep(l, input, values, values.len)!
	}
	looped := per(sw, runs)
	println('{"solves": ${n}, "cold_ns": ${cold}, "warm_ns": ${warm}, "report_ns": ${report}, "json_ns": ${json}, "json_bytes": ${j.len}, "study_ns": ${built_in}, "study_passes": ${passes}, "loop_chunked_ns": ${chunked}, "loop_ns": ${looped}}')
}

// sweep solves each value in turn, each chunk's first cold and the rest from
// the last two solutions; the values are 1 K apart, so the predictor's ratio
// is 1.
fn sweep(l flowsheet.Loaded, input flowsheet.Input, values []f64, chunk int) ! {
	mut last := ?flowsheet.Solution(none)
	mut before := ?flowsheet.Solution(none)
	for i, v in values {
		lv := l.with([input], [v])!
		mut s := flowsheet.Solution{}
		if i % chunk == 0 {
			s = lv.solve()!
			before = none
		} else {
			b := last or { return error('no last solution at ${i}') }
			s = lv.solve_from(flowsheet.Start{
				last:   b
				before: before
			})!
			before = last
		}
		last = s
	}
}
