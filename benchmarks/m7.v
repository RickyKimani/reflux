module benchmarks

import json2
import os
import strings

// M7's speed (step 15, D21, exit criterion 13): step 0's depropanizer
// solved, and a 50-point study of its reflux ratio, by reflux, ChemSep LITE
// and DWSIM 9 in one session. tools/gen_m7_bench.py times them, reflux
// through tools/bench_m7.v, and writes testdata/m7_bench.json;
// tools/benchmarks.vsh adds it to docs/benchmarks.md.

pub const m7_fixture_path = os.join_path(@VMODROOT, 'testdata', 'm7_bench.json')

// The reflux studies timed, in the report's order.
pub const m7_studies = ['warm', 'cold', 'warm, 4 workers']!

pub struct M7Source {
pub:
	generated string
	python    string
	dwsim     string
	chemsep   string
}

pub struct M7Times {
pub:
	ms []f64
}

pub struct M7Study {
pub:
	ms      []f64
	propane []f64
}

// M7Round is everything reflux ran, once: before the others' runs, or after.
pub struct M7Round {
pub:
	solve M7Times
	study map[string]M7Study
}

pub struct M7ChemSep {
pub:
	solve_ms []f64
	wall_ms  []f64
	accuracy f64
}

pub struct M7Dwsim {
pub:
	solve_ms []f64
	study_ms f64   // all 50, or the points before it hung
	point_ms []f64 // each point's
	propane  []f64
	hung_at  f64 // the reflux ratio whose solve never returned, or 0
}

pub struct M7Fixture {
pub:
	source       M7Source
	machine      Machine
	reflux_build Build
	points       []f64
	reflux       []M7Round
	chemsep      M7ChemSep
	dwsim        M7Dwsim
}

// load_m7 reads M7's benchmark's fixture.
pub fn load_m7() !M7Fixture {
	text := os.read_file(m7_fixture_path) or {
		return error('${m7_fixture_path}: ${err}. Regenerate it on Windows with ChemSep LITE and DWSIM 9: `uv run --python 3.13 tools/gen_m7_bench.py`.')
	}
	return json2.decode[M7Fixture](text)!
}

// m7_best is reflux's fastest time, over its two rounds.
fn m7_best(f M7Fixture, pick fn (M7Round) []f64) f64 {
	mut all := []f64{}
	for r in f.reflux {
		all << minimum(pick(r))
	}
	return minimum(all)
}

// m7_section is M7's benchmark's part of docs/benchmarks.md.
pub fn m7_section(f M7Fixture) string {
	mut b := strings.new_builder(4096)
	b.writeln('')
	b.writeln('## A column')
	b.writeln('')
	b.writeln("M7 step 15, D21, exit criterion 13: step 0's depropanizer (ethane to n-pentane on PR, 20 stages, the feed on 10, R = 2.5, B = 60 mol/s, 15 bar), `testdata/flowsheets/depropanizer.toml`'s column, by reflux, ChemSep LITE and DWSIM, in one session. `tools/gen_m7_bench.py` writes `testdata/m7_bench.json`, on ${f.machine.cpu}, ${f.machine.os}, on ${f.source.generated}, with DWSIM ${dwsim_version(f.source.dwsim)} and reflux built with ${f.reflux_build.compiler}. reflux ran before ChemSep's runs and again after, each the best of three after an untimed run; the faster is shown. DWSIM ran last. Recorded, with no target.")
	b.writeln('')
	solve := m7_best(f, fn (r M7Round) []f64 {
		return r.solve.ms
	})
	cs := minimum(f.chemsep.solve_ms)
	csw := minimum(f.chemsep.wall_ms)
	dw := minimum(f.dwsim.solve_ms)
	b.writeln('### One solve')
	b.writeln('')
	b.writeln('| | Time | Over reflux |')
	b.writeln('|---|---|---|')
	b.writeln('| reflux, inside-out then Naphtali–Sandholm, to 1e-12 | ${ms([solve], minimum)} | 1 |')
	b.writeln('| ChemSep, Naphtali–Sandholm to 1e-6, by its own clock | ${ms([cs], minimum)} | ${times(cs, solve)} |')
	b.writeln("| ChemSep, the program's run, its start included | ${ms([csw], minimum)} | ${times(csw, solve)} |")
	b.writeln('| DWSIM, Naphtali–Sandholm at its defaults | ${ms([dw], minimum)} | ${times(dw, solve)} |')
	b.writeln('')
	b.writeln('### Its reflux ratio, 1.5 to 4 in 50 points')
	b.writeln('')
	b.writeln('| | All 50 | Over reflux, warm |')
	b.writeln('|---|---|---|')
	warm := m7_best(f, fn (r M7Round) []f64 {
		return (r.study['warm'] or { M7Study{} }).ms
	})
	for label in m7_studies {
		x := m7_best(f, fn [label] (r M7Round) []f64 {
			return (r.study[label] or { M7Study{} }).ms
		})
		b.writeln('| reflux, ${label} | ${ms([x], minimum)} | ${times(x, warm)} |')
	}
	n := f.dwsim.point_ms.len
	if f.dwsim.hung_at > 0.0 {
		per := f.dwsim.study_ms / f64(n)
		b.writeln('| DWSIM, 50 solves in a loop | hung at R = ${sig(f.dwsim.hung_at, 4)}, its ${n} points before in ${ms([
			f.dwsim.study_ms,
		], minimum)} | ${times(per * 50.0, warm)}, by their rate |')
	} else {
		b.writeln('| DWSIM, 50 solves in a loop | ${ms([f.dwsim.study_ms], minimum)} | ${times(f.dwsim.study_ms, warm)} |')
	}
	b.writeln('')
	b.writeln("A study's warm points start from their neighbours (M8's D6); DWSIM's loop starts each from its last answer. DWSIM's sensitivity form can't vary a column's spec, so its study is the loop, in a thread: a point not done in 120 s is where it hung (its solve can't be interrupted).")
	return b.str()
}
