module benchmarks

import flowsheet
import json2
import os
import strings
import study
import time

// M10b's speed (step 12, exit criterion 12, and 5's loop): M4's reference
// flowsheet solved in V, from Python and by the command line; a 50-point
// study of its cooler in V, from Python, and as a Python loop of warm
// solves, with each solve's report and without; the same loops over the
// reformer's PFR, whose report carries its profile; and a unit written in
// Python against the built-in heater it stands in for. tools/gen_m10b_bench.py times them, V through
// tools/bench_m10b.v, and writes testdata/m10b_bench.json;
// tools/benchmarks.vsh adds it to docs/benchmarks.md.

pub const m10b_fixture_path = os.join_path(@VMODROOT, 'testdata', 'm10b_bench.json')

// The study's points, and criterion 5's bound on a Python loop of warm
// solves over them against the built-in study on one worker.
pub const m10b_points = 50
pub const m10b_loop_bound = 1.2

// m10b_study_table is the study, as the generator appends it to the file.
pub const m10b_study_table = '
[study.cooler]
vary = [{ key = "unit.cooler.outlet_T", from = "210 K", to = "259 K", points = 50 }]
report = { gas = "gas.F", product = "product.F", duty = "cooler.duty" }
'

// m10b_text is the flowsheet timed: reference.toml at format 3, with the
// study. tools/bench_m10b.v --text gives it to the generator, so both time
// the same text.
pub fn m10b_text() !string {
	base := os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml'))!
	return base.replace('format = 1', 'format = 3') + m10b_study_table
}

// m10b_solve_us times n cold solves in V, each with its report made and
// written as JSON, as the C API's solve and report do: each one's µs, after
// one untimed.
pub fn m10b_solve_us(n int) ![]f64 {
	l := flowsheet.load_text(m10b_text()!)!
	mut bytes := 0
	mut us := []f64{}
	for i in 0 .. n + 1 {
		t0 := time.sys_mono_now()
		sol := l.solve()!
		bytes += l.report(sol).json().len
		if i > 0 {
			us << f64(time.sys_mono_now() - t0) / 1e3
		}
	}
	if bytes == 0 {
		return error('no report')
	}
	return us
}

// m10b_study_ms times n runs of the study in V on one worker, each with
// its report written as JSON, as the C API's study does: each one's ms,
// after one untimed.
pub fn m10b_study_ms(n int) ![]f64 {
	l := flowsheet.load_text(m10b_text()!)!
	plan := l.studies[0]
	mut runs_ms := []f64{}
	for i in 0 .. n + 1 {
		t0 := time.sys_mono_now()
		r := study.run(l, plan, workers: 1)
		text := r.report('', l.specs.map(it.name)).json()
		if i > 0 {
			runs_ms << f64(time.sys_mono_now() - t0) / 1e6
		}
		if r.points.any(it.status != .solved) || text.len == 0 {
			return error('a point of the study has no answer')
		}
	}
	return runs_ms
}

pub struct M10bSource {
pub:
	generated string
	generator string
	python    string
	numpy     string
}

// M10bSolve is a cold solve and its report, each one's µs: in V, from
// Python (Flowsheet.solve(warm=False), its report parsed into a Solution),
// and by the command line (`reflux solve --json`, a process each: start,
// load, solve, report written).
pub struct M10bSolve {
pub:
	v_us       []f64
	python_us  []f64
	command_us []f64
}

// M10bStudy is the study on one worker, each run's ms: in V, from Python
// (run_study(workers=1), as a StudyResult), and as a Python loop of set()
// and a warm solve() at each point, criterion 5's, with each solve's report
// (loop_ms) and without it (bare_ms, solve(report=False)).
pub struct M10bStudy {
pub:
	v_ms      []f64
	python_ms []f64
	loop_ms   []f64
	bare_ms   []f64
}

// M10bPfr is the reformer's PFR over its feed's T on one worker, each run's
// ms: a sweep from Python, and the Python loop with each solve's report
// (report_bytes of it, the profile's steps nearly all) and without.
pub struct M10bPfr {
pub:
	file         string
	key          string
	points       int
	report_bytes int
	study_ms     []f64
	loop_ms      []f64
	bare_ms      []f64
}

// M10bUnit is a cold solve from Python with the cooler as the built-in
// heater and as a unit written in Python doing its work, each solve's µs;
// the Python unit's calls a solve, and the µs inside its calculate a call.
pub struct M10bUnit {
pub:
	heater_us []f64
	python_us []f64
	calls     int
	inside_us f64
	same_bits bool
}

pub struct M10bFixture {
pub:
	source       M10bSource
	machine      Machine
	reflux_build Build
	solve        M10bSolve
	study        M10bStudy
	pfr          M10bPfr
	unit         M10bUnit
}

// load_m10b reads the fixture.
pub fn load_m10b() !M10bFixture {
	text := os.read_file(m10b_fixture_path) or {
		return error('${m10b_fixture_path}: ${err}. Regenerate it: `uv run --python <3.11 or later> tools/gen_m10b_bench.py`.')
	}
	return json2.decode[M10bFixture](text)!
}

// ms_duration prints ms as duration prints µs.
fn ms_duration(ms f64) string {
	return long_duration(ms * 1e3)
}

// median_ratio is the median of each round's ratio a[i]/b[i]: the rounds
// time both in turn, so the laptop's power state moves both alike.
pub fn median_ratio(a []f64, b []f64) f64 {
	return median_of([]f64{len: a.len, init: a[index] / b[index]})
}

// middle_half is the span of xs' middle half, its third quartile less its
// first, each by nearest rank.
fn middle_half(xs []f64) f64 {
	mut s := xs.clone()
	s.sort()
	if s.len == 0 {
		return 0.0
	}
	return s[(3 * s.len) / 4] - s[s.len / 4]
}

// m10b_section is M10b's part of docs/benchmarks.md.
pub fn m10b_section(f M10bFixture) string {
	mut b := strings.new_builder(4096)
	b.writeln('')
	b.writeln('## Flowsheets from Python')
	b.writeln('')
	b.writeln("M10b step 12, exit criterion 12, and criterion 5's loop: M4's reference flowsheet (`testdata/flowsheets/reference.toml`, Wegstein's method) and a 50-point study of its cooler's outlet T, 210 to 259 K. `tools/gen_m10b_bench.py` writes `testdata/m10b_bench.json`, on ${f.machine.cpu}, ${f.machine.os}, on ${f.source.generated}, with Python ${f.source.python} and NumPy ${f.source.numpy}. V's side is `tools/bench_m10b.v`, the library and the command line built alike, ${f.reflux_build.compiler} with `-ffp-contract=off`, as `tools/python.vsh` builds them; each is timed in turn, round after round, so that the laptop's power state moves all alike.")
	b.writeln('')
	s := f.solve
	v, py, cmd := median_of(s.v_us), median_of(s.python_us), median_of(s.command_us)
	b.writeln('### A solve')
	b.writeln('')
	b.writeln('| | A cold solve and its report | Over V |')
	b.writeln('|---|---|---|')
	b.writeln('| V | ${long_duration(v)} | |')
	b.writeln('| From Python | ${long_duration(py)} | ${signed_duration(py - v)} |')
	b.writeln('| The command line | ${long_duration(cmd)} | ${signed_duration(cmd - v)} |')
	b.writeln('')
	st := f.study
	sv, sp, sl := median_of(st.v_ms), median_of(st.python_ms), median_of(st.loop_ms)
	b.writeln("Medians. From Python is `Flowsheet.solve(warm=False)`, the report's JSON parsed into a `Solution` with its arrays; the command line is `reflux solve --json`, a process each, its start, the file's load and the report written included. Most of what Python adds isn't the crossing: V's code runs slower inside the library in a Python process than in a V program, M10a's finding (1.3 to 1.8 times, its step 7), and the study below, whose points never cross, is ${sig(sp / sv, 3)} times V's from Python, where a solve is ${sig(py / v, 3)} times.")
	b.writeln('')
	sb := median_of(st.bare_ms)
	loop_ratio := median_ratio(st.loop_ms, st.python_ms)
	bare_ratio := median_ratio(st.bare_ms, st.python_ms)
	b.writeln('### A study')
	b.writeln('')
	b.writeln('| | ${m10b_points} points, one worker | Per point |')
	b.writeln('|---|---|---|')
	b.writeln('| V, `study.run` | ${ms_duration(sv)} | ${long_duration(sv * 1e3 / m10b_points)} |')
	b.writeln('| From Python, `run_study` | ${ms_duration(sp)} | ${long_duration(sp * 1e3 / m10b_points)} |')
	b.writeln('| A Python loop of `set` and a warm `solve` | ${ms_duration(sl)} | ${long_duration(sl * 1e3 / m10b_points)} |')
	b.writeln('| The same, `solve(report=False)` | ${ms_duration(sb)} | ${long_duration(sb * 1e3 / m10b_points)} |')
	b.writeln('')
	b.writeln("From Python, a study costs ${signed_duration((sp - sv) * 1e3 / m10b_points)} a point over V's, the library's slower code. The loop takes ${sig(loop_ratio, 3)} times the built-in study's time from Python, and ${sig(bare_ratio, 3)} without each solve's report, the median of each round's ratio, against criterion 5's ${m10b_loop_bound}: both run in the same library, and the loop's extra is each solve crossing, its report as JSON and parsed, or its stream table as doubles, where the study's points stay in the library. Both start each point from its neighbour's solution, which here changes nothing: M4's units have no warm start, and with Wegstein's method the tears start cold (M8's D6).")
	b.writeln('')
	r := f.pfr
	rs, rl, rb := median_of(r.study_ms), median_of(r.loop_ms), median_of(r.bare_ms)
	b.writeln('### A study of a PFR')
	b.writeln('')
	b.writeln("The reformer's PFR (`${r.file}`), ${r.points} points of its feed's T (`${r.key}`), 5 K either side of the file's, on one worker. Its report is ${sig(f64(r.report_bytes) / 1e3, 3)} kB, nearly all its profile's steps.")
	b.writeln('')
	b.writeln('| | ${r.points} points, one worker | Per point | Over the study |')
	b.writeln('|---|---|---|---|')
	b.writeln('| From Python, `sweep` | ${ms_duration(rs)} | ${long_duration(rs * 1e3 / r.points)} | |')
	b.writeln('| A Python loop of `set` and a warm `solve` | ${ms_duration(rl)} | ${long_duration(rl * 1e3 / r.points)} | ${sig(median_ratio(r.loop_ms, r.study_ms), 3)} |')
	b.writeln('| The same, `solve(report=False)` | ${ms_duration(rb)} | ${long_duration(rb * 1e3 / r.points)} | ${sig(median_ratio(r.bare_ms, r.study_ms), 3)} |')
	b.writeln('')
	b.writeln("Each solve's report is made, copied out and parsed into a `Solution`, profile and all, where `solve(report=False)` takes the stream table alone, the report's own doubles: criterion 5's ${m10b_loop_bound} holds on a PFR's loop only so.")
	b.writeln('')
	u := f.unit
	h, p := median_of(u.heater_us), median_of(u.python_us)
	b.writeln('### A unit written in Python')
	b.writeln('')
	b.writeln('| | A cold solve from Python |')
	b.writeln('|---|---|')
	b.writeln('| The cooler as the built-in heater | ${long_duration(h)} |')
	b.writeln('| As a `reflux.Unit` doing its work | ${long_duration(p)} |')
	b.writeln('')
	same := if u.same_bits { 'the same streams, bit for bit' } else { 'streams that differ' }
	b.writeln("The Python cooler is called ${u.calls} times a solve, and gives ${same}, ${long_duration(u.inside_us)} a call inside its `calculate`. A whole solve can't resolve a call's cost beyond that: the two medians differ by ${signed_duration(p - h)} a solve, and the heater's own solves' middle half spans ${long_duration(middle_half(u.heater_us))}. M10b's step 0 timed the crossing alone, 3.8 µs a call.")
	return b.str()
}
