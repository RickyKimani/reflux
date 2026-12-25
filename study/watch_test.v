// M14 step 5 (D14): a study and an optimisation watched and stopped. A
// watcher hears every point once, from whichever worker solved it, and
// moves no bit; told to stop, the run solves no other point and says which
// it didn't; an optimisation stops at its next solve.
module study

import flowsheet
import reactors
import os
import sync

fn flowsheet_text(name string) string {
	return os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', name)) or { panic(err) }
}

fn load(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, makers: reactors.makers())
}

fn plan_of(l flowsheet.Loaded, name string) flowsheet.OptimizePlan {
	return l.optimizations.filter(it.name == name)[0]
}

// Heard hears a study's points, from several workers at once, and stops
// after some.
@[heap]
struct Heard {
mut:
	mu     &sync.Mutex = sync.new_mutex()
	points []int
	after  int = -1
	asked  int
	// asks counted when each point was heard
	asks []int
}

fn (mut h Heard) point(p Point) {
	h.mu.lock()
	h.points << p.index
	h.asks << h.asked
	h.mu.unlock()
}

fn (mut h Heard) stop() bool {
	h.mu.lock()
	h.asked++
	stop := h.after >= 0 && h.points.len >= h.after
	h.mu.unlock()
	return stop
}

fn reference_study() !flowsheet.Loaded {
	return load(flowsheet_text('reference.toml').replace('format = 1', 'format = 3') +
		'\n[study.s]\nvary = [{ key = "unit.cooler.outlet_T", from = "230 K", to = "210 K", points = 11 }]\nreport = { gas = "gas.F", cold = "cold.T" }\nchunk = 3\n')
}

// heater_study meets a heater's spec at each feed T: each point starts
// its spec from its neighbour's value (warm), which the reference's
// Wegstein tears don't.
const heater_study = 'format = 3\n\n[components]\nnames = ["methane", "propane", "n-pentane"]\n\n[model]\nequation = "PR"\n\n[feed.f]\nT = "300 K"\nP = "10 bar"\nflow = "100 mol/s"\nmole_fractions = { methane = 0.6, propane = 0.3, n-pentane = 0.1 }\n\n[unit.heat]\ntype = "heater"\nin = "f"\nout = "out"\nduty = "0 W"\n\n[spec.cool]\nvary = "unit.heat.duty"\nbetween = ["-2 MW", "1 MW"]\nuntil = "out.T = 250 K"\n\n[study.feed]\nvary = [{ key = "feed.f.T", from = "280 K", to = "320 K", points = 11 }]\nreport = { duty = "heat.duty", T = "out.T" }\n'

// A warm study watched is the same bits as unwatched: each warm point
// solved from its neighbour, as unwatched, its evaluations the same.
fn test_a_watched_warm_study_is_the_same_bits() {
	// The spec's, and the reference's tears by direct substitution, which
	// start from the neighbour's.
	for l in [load(heater_study)!, load(flowsheet_text('reference.toml').replace('format = 1',
		'format = 3').replace('method = "wegstein"', 'method = "direct"') +
		'\n[study.s]\nvary = [{ key = "unit.cooler.outlet_T", from = "230 K", to = "210 K", points = 11 }]\nreport = { gas = "gas.F" }\n')!] {
		plain := run(l, l.studies[0])
		mut h := &Heard{}
		r := run(l, l.studies[0], watch: h)
		assert r.report('f', []).json() == plain.report('f', []).json()
		assert r.points.map(it.evaluations) == plain.points.map(it.evaluations)
		// each chunk of 8 but its first point
		assert r.points.filter(it.warm).len == 9
	}
	// And warm, watched: the spec's evaluations fewer than cold, its
	// neighbour's value its start (measured: 62 against 88).
	l := load(heater_study)!
	mut h := &Heard{}
	warm := run(l, l.studies[0], watch: h)
	cold := run(l, l.studies[0], warm: false, watch: h)
	mut w, mut c := 0, 0
	for k in 0 .. 11 {
		w += warm.points[k].evaluations
		c += cold.points[k].evaluations
	}
	assert w < c, '${w} ${c}'
}

// Watched, on one worker and on three, every point is heard once and is
// the same bits as unwatched.
fn test_a_watched_study_is_the_same_bits() {
	l := reference_study()!
	plain := run(l, l.studies[0])
	for workers in [1, 3] {
		mut h := &Heard{}
		r := run(l, l.studies[0], workers: workers, watch: h)
		assert !r.cancelled
		assert r.report('f', []).json() == plain.report('f', []).json()
		mut heard := h.points.clone()
		heard.sort()
		assert heard == []int{len: 11, init: index}
		assert h.asked >= 11
	}
}

// Stopped after three points, on one worker, the rest aren't solved: each
// failed and cancelled, the three solved the same bits as unwatched; on
// three workers, every point is either solved as unwatched or cancelled.
fn test_a_stopped_study_says_which_points_it_did_not_solve() {
	l := reference_study()!
	plain := run(l, l.studies[0])
	for workers in [1, 3] {
		mut h := &Heard{
			after: 3
		}
		r := run(l, l.studies[0], workers: workers, watch: h)
		assert r.cancelled
		mut solved := 0
		for k, p in r.points {
			if p.cancelled {
				assert p.status == .failed && p.error == 'cancelled'
				assert p.outputs.all(it != it)
			} else {
				solved++
				assert p.outputs == plain.points[k].outputs
			}
		}
		if workers == 1 {
			assert solved == 3, '${solved}'
		}
		assert solved < 11
		// Every point is heard once, those not reached too.
		mut heard := h.points.clone()
		heard.sort()
		assert heard == []int{len: 11, init: index}
	}
}

// A point with no loop is asked before it, as before its one pass:
// stopped after three, on one worker, it solves no other.
fn test_a_study_with_no_loop_stops_between_points() {
	l := load(flowsheet_text('no_recycle.toml').replace('format = 1', 'format = 3') +
		'\n[study.s]\nvary = [{ key = "unit.chill.outlet_T", from = "250 K", to = "260 K", points = 8 }]\nreport = { t = "chilled.T" }\n')!
	mut h := &Heard{
		after: 3
	}
	r := run(l, l.studies[0], watch: h)
	assert r.cancelled
	assert r.points.filter(!it.cancelled).len == 3
	assert h.points.len == 8
}

// Each warm point's solve is asked before each pass, as a cold one's: a
// recycle's point asked at least twice, before it and before its first
// pass.
fn test_a_warm_point_is_asked_before_its_passes() {
	l := reference_study()!
	mut h := &Heard{}
	r := run(l, l.studies[0], workers: 1, watch: h)
	mut warm := 0
	for k in 1 .. h.points.len {
		p := r.points[h.points[k]]
		if p.warm {
			warm++
			assert h.asks[k] - h.asks[k - 1] >= 2, 'point ${p.index}'
		}
	}
	assert warm >= 7
}

// Stopped, an optimisation fails cancelled at its next solve; watched and
// never stopped, it's the same bits.
fn test_an_optimisation_stops() {
	l := load(flowsheet_text('series.toml'))!
	plan := plan_of(l, 'best')
	plain := optimize(l, plan)
	mut never := &Heard{}
	watched := optimize(l, plan, watch: never)
	assert watched.report('f', []).json() == plain.report('f', []).json()
	assert never.asked > 0
	mut h := &Heard{
		after: 0
	}
	o := optimize(l, plan, watch: h)
	assert !o.ok && o.cancelled && o.error == 'cancelled'
	assert o.solves <= 1, '${o.solves}'
}

// A point that can't be made (a negative flow) is heard as the rest are,
// so a run's progress reaches its total.
fn test_a_failed_point_is_heard() {
	l := load(flowsheet_text('reference.toml').replace('format = 1', 'format = 3') +
		'\n[study.feed]\nvary = [{ key = "feed.feed.flow", values = ["100 mol/s", "-1 mol/s", "50 mol/s"] }]\nreport = { gas = "gas.F" }\n')!
	mut h := &Heard{}
	r := run(l, l.studies[0], watch: h)
	assert r.points.map(it.status) == [Status.solved, .failed, .solved]
	assert h.points == [0, 1, 2]
}
