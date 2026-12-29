module benchmarks

import json2
import os
import strings

// PC-SAFT's and CPA's speed after M16's steps 5 and 6 (criterion 2): M12's cases by v0.13.0,
// by this version and by FeOS, in turns, and DWSIM's PC-SAFT flash. tools/gen_m16_bench.py
// times them, reflux through tools/bench_m12.v, and writes testdata/m16_bench.json;
// tools/benchmarks.vsh adds it to docs/benchmarks.md.

pub const m16_fixture_path = os.join_path(@VMODROOT, 'testdata', 'm16_bench.json')

// M16Turn is one turn's cases, each with its rounds' µs per call and its answers.
pub struct M16Turn {
pub:
	before []M12Case
	now    []M12Case
	feos   []M12Case
}

pub struct M16Fixture {
pub:
	source       M12Source
	machine      Machine
	reflux_build Build
	before       string
	turns        []M16Turn
	dwsim        []M12Case
	seconds      f64
}

// load_m16 reads M16's benchmark's fixture.
pub fn load_m16() !M16Fixture {
	text := os.read_file(m16_fixture_path) or {
		return error('${m16_fixture_path}: ${err}. Regenerate it on Windows with DWSIM 9: `uv run --python 3.13 tools/gen_m16_bench.py OLD_EXE NEW_EXE`.')
	}
	return json2.decode[M16Fixture](text)!
}

// M16Times is one case's µs per call, the median over the turns of each turn's own median:
// NaN where a program has no such case.
pub struct M16Times {
pub:
	before f64
	now    f64
	feos   f64
}

// times_of is a case's times.
pub fn (f M16Fixture) times_of(model string, kind string) M16Times {
	mut b, mut n, mut e := []f64{}, []f64{}, []f64{}
	for t in f.turns {
		b << m12_us(t.before, model, kind)
		n << m12_us(t.now, model, kind)
		e << m12_us(t.feos, model, kind)
	}
	return M16Times{median_of(b), median_of(n), median_of(e)}
}

// m16_section is M16's benchmark's part of docs/benchmarks.md.
pub fn m16_section(f M16Fixture) string {
	mut b := strings.new_builder(3000)
	b.writeln('')
	b.writeln('## PC-SAFT and CPA, made faster')
	b.writeln('')
	b.writeln("M16 steps 5 and 6, criterion 2: M12's natural gas by PC-SAFT and its water–methanol by CPA. `tools/gen_m16_bench.py` writes `testdata/m16_bench.json`, on ${f.machine.cpu}, ${f.machine.os}, on ${f.source.generated}, reflux built with ${f.reflux_build.compiler}. ${f.before}, this version and FeOS ${f.source.feos} took ${f.turns.len} turns, and each time is the median of the turns' own medians, per call.")
	b.writeln('')
	b.writeln('| | ${f.before} | Now | FeOS | ${f.before} over now | Now over FeOS |')
	b.writeln('|---|---|---|---|---|---|')
	for row in [['PC-SAFT', 'pt', 'PC-SAFT, PT flash'], ['PC-SAFT', 'envelope', 'PC-SAFT, envelope'],
		['PC-SAFT', 'residual', 'PC-SAFT, F and its first derivatives'],
		['CPA', 'pt', 'CPA, PT flash']] {
		t := f.times_of(row[0], row[1])
		b.writeln('| ${row[2]} | ${long_duration(t.before)} | ${long_duration(t.now)} | ${m12_cell(t.feos)} | ${times(t.before, t.now)} | ${if t.feos == t.feos {
			times(t.now, t.feos)
		} else {
			'—'
		}} |')
	}
	b.writeln('')
	d := m12_us(f.dwsim, 'PC-SAFT', 'pt')
	b.writeln("DWSIM ${dwsim_version(f.source.dwsim)}'s PC-SAFT flash takes ${long_duration(d)}. FeOS has no CPA, and its envelope is two lines of 100 points that stop short of the critical point, where reflux's is one traced through it. FeOS is called from Python, which costs it a few microseconds a call.")
	b.writeln('')
	b.writeln('${f.before} worked out the whole of F at every volume it tried, on hyper-dual numbers. What depends on T and the composition alone is now worked out once, F\'s gradient is by hand, and an association\'s fractions are looked for from the last volume\'s (`docs/design.md`, "One gradient, swept"). M12\'s section above has the times of its day.')
	return b.str()
}
