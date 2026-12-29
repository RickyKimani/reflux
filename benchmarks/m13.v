module benchmarks

import json2
import math
import os
import strings

// M13's speed (step 18, exit criterion 14): every flowsheet that solves, by v0.12.0
// and by this version in turns, and by Newton's method where it iterates; a study with
// derivatives, optimisations and a spec; and a vessel through time against DWSIM 9's.
// tools/gen_m13_bench.py times them, reflux through tools/bench_m13.v and
// bench_m13_new.v, and writes testdata/m13_bench.json; tools/benchmarks.vsh adds it to
// docs/benchmarks.md.

pub const m13_fixture_path = os.join_path(@VMODROOT, 'testdata', 'm13_bench.json')

// M13Timed is one thing timed: each round's median, ms, and what it took.
pub struct M13Timed {
pub:
	ms     []f64
	passes int
	solves int
	values []f64
}

pub struct M13Solve {
pub:
	file   string
	ratio  f64 // the median of the rounds' now over before
	before M13Timed
	now    M13Timed
	newton ?M13Timed // where it iterates
}

pub struct M13Case {
pub:
	before M13Timed
	now    M13Timed
	newton ?M13Timed // where it has a recycle
}

// M13New is a run through time, or a reconciliation.
pub struct M13New {
pub:
	ms     f64
	steps  int
	solves int
	times  int
	t      []f64 @[json: 'T'] // the vessel's at the end, K
	p      []f64 @[json: 'P'] // and Pa
	values []f64
}

pub struct M13Vessel {
pub:
	step  f64 // s
	steps int
	s     f64
	t     f64 @[json: 'T']
	p     f64 @[json: 'P']
}

pub struct M13Dwsim {
pub:
	vessel   []M13Vessel
	spec     M8DwsimSpec
	optimize M8DwsimOptimize
}

pub struct M13Fixture {
pub:
	source        Source
	machine       Machine
	reflux_build  Build
	before        string
	solves        []M13Solve
	study         M13Case
	series        M13Case
	compression   M13Case
	three         M13Case
	spec          M13Case
	reflux_before map[string]M13New
	reflux_after  map[string]M13New
	dwsim         M13Dwsim
	seconds       f64
}

// load_m13 reads M13's benchmark's fixture.
pub fn load_m13() !M13Fixture {
	text := os.read_file(m13_fixture_path) or {
		return error('${m13_fixture_path}: ${err}. Regenerate it on Windows with DWSIM 9: `uv run --python 3.13 tools/gen_m13_bench.py`.')
	}
	return json2.decode[M13Fixture](text)!
}

// slowest is the flowsheet whose solve now takes the most of what it took.
pub fn (f M13Fixture) slowest() M13Solve {
	mut worst := f.solves[0]
	for s in f.solves {
		if s.ratio > worst.ratio {
			worst = s
		}
	}
	return worst
}

// of is what reflux ran before DWSIM's vessel or after, whichever was faster.
fn (f M13Fixture) of(name string) M13New {
	a, b := f.reflux_before[name] or { M13New{} }, f.reflux_after[name] or { M13New{} }
	return if a.ms <= b.ms { a } else { b }
}

fn timed_ms(t M13Timed) string {
	return ms(t.ms, median_of)
}

// took is a time and what it took, '—' where there's none.
fn took(t ?M13Timed, what fn (M13Timed) string) string {
	x := t or { return '—' }
	return '${timed_ms(x)}, ${what(x)}'
}

fn in_passes(t M13Timed) string {
	return '${t.passes}'
}

fn in_solves(t M13Timed) string {
	return '${t.solves}'
}

// m13_section is M13's benchmark's part of docs/benchmarks.md.
pub fn m13_section(f M13Fixture) string {
	mut b := strings.new_builder(6000)
	b.writeln('')
	b.writeln('## Newton on whole flowsheets, and a vessel through time')
	b.writeln('')
	b.writeln("M13 step 18, exit criterion 14. `tools/gen_m13_bench.py` writes `testdata/m13_bench.json`, on ${f.machine.cpu}, ${f.machine.os}, on ${f.source.generated}, with DWSIM ${dwsim_version(f.source.dwsim)} and reflux built with ${f.reflux_build.compiler}. ${f.before}, built from its own sources the same way, and this version took turns, and each time is the median of the rounds' own medians.")
	b.writeln('')
	b.writeln('### Every recycle')
	b.writeln('')
	b.writeln('Each by the file\'s own method, then by `method = "newton"`, with the passes its blocks took.')
	b.writeln('')
	b.writeln('| | ${f.before}, passes | Now, passes | By Newton, passes |')
	b.writeln('|---|---|---|---|')
	loops := f.solves.filter(it.newton != none)
	for s in loops {
		b.writeln('| `${os.file_name(s.file)}` | ${took(s.before, in_passes)} | ${took(s.now, in_passes)} | ${took(s.newton, in_passes)} |')
	}
	b.writeln('')
	worst := f.slowest()
	mut ratios := f.solves.map(it.ratio)
	b.writeln("Of the ${f.solves.len} flowsheets in `testdata/flowsheets` and `examples` that solve, these and ${f.solves.len - loops.len} with no recycle, the median takes ${sig(median_of(ratios), 3)} times ${f.before}'s time by its own method, and the slowest, `${os.file_name(worst.file)}`, ${sig(worst.ratio, 3)} times. A Newton pass carries every unit's derivatives round the loop, so it takes longer than another method's, and there are fewer.")
	b.writeln('')
	b.writeln('### Derivatives instead of more solves')
	b.writeln('')
	b.writeln('| | ${f.before} | Now | By Newton | DWSIM |')
	b.writeln('|---|---|---|---|---|')
	b.writeln('| A study of the ammonia loop, 21 points with four derivatives each | ${timed_ms(f.study.before)} | ${timed_ms(f.study.now)} | ${took_ms(f.study.newton)} | |')
	b.writeln('| Series reactions in a PFR, the most of the middle one (`series.toml`) | ${took(f.series.before, in_solves)} solves | ${took(f.series.now, in_solves)} solves | | |')
	b.writeln('| Two-stage compression, the least work (`compression_dwsim.toml`) | ${took(f.compression.before, in_solves)} solves | ${took(f.compression.now, in_solves)} solves | | ${seconds(f.dwsim.optimize.s)}, bounded Brent, ${f.dwsim.optimize.evaluations} solves |')
	b.writeln('| Three inputs of the reference flowsheet, its recycle solved at each | ${took(f.three.before, in_solves)} solves | ${took(f.three.now, in_solves)} solves | ${took(f.three.newton, in_solves)} solves | |')
	b.writeln("| The reference flowsheet's spec (`reference_dwsim.toml`) | ${took(f.spec.before, in_passes)} passes | ${took(f.spec.now, in_passes)} passes | ${took(f.spec.newton, in_passes)} passes | ${seconds(f.dwsim.spec.s)}, an Adjust's secant at 1e-4, ${f.dwsim.spec.solves} solves |")
	b.writeln('')
	b.writeln("${f.before} took each derivative from five solves about its point. They come from the solution as it stands now. DWSIM's study gives none.")
	b.writeln('')
	b.writeln('### A vessel through time')
	b.writeln('')
	b.writeln("A 2 m³ vessel of methane and n-butane at 10 bar, fed at 350 K, its gas valve closed by a quarter at the start, for three minutes. DWSIM's own integrator, run from a script by its button's handler, takes a step you choose; reflux takes its own, to a tolerance.")
	b.writeln('')
	b.writeln('| | Steps | Time | DWSIM over reflux |')
	b.writeln('|---|---|---|---|')
	usual, tight := f.of('default'), f.of('tight')
	for v in f.dwsim.vessel {
		b.writeln('| DWSIM, ${sig(v.step, 2)} s steps | ${v.steps} | ${seconds(v.s)} | ${times(v.s * 1e3, usual.ms)} |')
	}
	b.writeln('| reflux, at its default tolerance, 1e-6 | ${usual.steps} | ${ms([
		usual.ms,
	], median_of)} | 1 |')
	b.writeln('| reflux, at 1e-9 | ${tight.steps} | ${ms([tight.ms], median_of)} | |')
	b.writeln('')
	gap := if usual.t.len == 1 && tight.t.len == 1 {
		math.abs(usual.t[0] - tight.t[0])
	} else {
		0.0
	}
	b.writeln("At its default, reflux ends ${sig(gap * 1e3, 1)} mK from where it does at 1e-9. The two programs' answers differ by 4.9 K for a reason that isn't their steps (`docs/m13-plan.md`, step 15): DWSIM keeps the vessel's enthalpy where a closed one keeps its internal energy.")
	b.writeln('')
	sep, rec := f.of('separator'), f.of('reconcile')
	b.writeln("Half an hour of a flash drum with a controller on each of its two valves (`testdata/m13_dynamic/separator.toml`) takes reflux ${ms([
		sep.ms,
	], median_of)}, and a plant's eight readings reconciled with the reference flowsheet's recycle (`testdata/m13_reconcile/plant.toml`) ${ms([
		rec.ms,
	], median_of)}, in ${rec.solves} solves.")
	return b.str()
}

fn took_ms(t ?M13Timed) string {
	x := t or { return '—' }
	return timed_ms(x)
}
