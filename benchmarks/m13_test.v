// M13's benchmark (step 18, exit criterion 14): that every program timed solved the same
// thing, that no solve by a file's own method takes over 10% more than v0.12.0's, that
// reflux is faster than DWSIM's own forms, and that the committed report shows it. The
// timings themselves depend on the machine; tools/benchmarks.vsh writes them to
// docs/benchmarks.md.
import benchmarks
import math
import os

// Each flowsheet was solved by both, and by Newton where it iterates (the generator held
// every stream's flow to 1e-6 of v0.12.0's).
fn test_no_solve_by_its_own_method_is_slower() {
	f := benchmarks.load_m13()!
	assert f.solves.len >= 40, '${f.solves.len}'
	for s in f.solves {
		assert s.ratio <= 1.1, '${s.file}: ${s.ratio:.3f} times its time before'
		assert s.before.ms.len == s.now.ms.len && s.before.ms.len >= 3, s.file
		if n := s.newton {
			assert s.now.passes > 0 && n.passes <= s.now.passes, '${s.file}: ${n.passes} by Newton, ${s.now.passes} by its own'
		} else {
			assert s.now.passes == 0, s.file
		}
	}
	println('the slowest: ${f.slowest().file}, ${f.slowest().ratio:.3f}')
}

// The study's outputs, the optima and the spec's answer are v0.12.0's, by either method.
fn test_the_same_answers() {
	f := benchmarks.load_m13()!
	for name, c in {
		'study':       f.study
		'series':      f.series
		'compression': f.compression
		'three':       f.three
		'spec':        f.spec
	} {
		assert c.before.values.len > 0, name
		mut others := [c.now]
		if n := c.newton {
			others << n
		}
		for o in others {
			for i, x in c.before.values {
				assert math.abs(o.values[i] - x) <= 1e-6 * math.abs(x), '${name}: ${o.values[i]} against ${x}'
			}
		}
	}
	// Exact derivatives take no solves of their own.
	for c in [f.series, f.compression, f.three] {
		assert 2 * c.now.solves <= c.before.solves
	}
	// DWSIM's Adjust and optimiser ended where M8 found them.
	assert math.abs(f.dwsim.spec.t - 219.7546705) <= 1e-6
	assert math.abs(f.dwsim.optimize.p - 405502.5) <= 1.0
}

fn test_reflux_is_faster_than_dwsim() {
	f := benchmarks.load_m13()!
	assert f.dwsim.vessel.map(it.steps) == [36, 72]
	for round in [f.reflux_before, f.reflux_after] {
		usual := round['default'] or { panic('no run') }
		tight := round['tight'] or { panic('no run at 1e-9') }
		for v in f.dwsim.vessel {
			assert v.s * 1e3 > 100.0 * tight.ms, '${v.s} s against ${tight.ms} ms'
			// The two differ by what DWSIM keeps, its enthalpy, not by its steps.
			assert math.abs(v.t - tight.t[0]) <= 6.0 && math.abs(v.t - tight.t[0]) >= 4.0
		}
		assert math.abs(usual.t[0] - tight.t[0]) <= 0.01, '${usual.t[0]} against ${tight.t[0]}'
	}
	assert f.dwsim.spec.s * 1e3 > fastest(f.spec.now.ms)
	assert f.dwsim.optimize.s * 1e3 > fastest(f.compression.now.ms)
}

fn test_the_committed_report_has_the_m13_section() {
	f := benchmarks.load_m13()!
	text := os.read_file(benchmarks.report_path)!
	assert text.contains(benchmarks.m13_section(f))
}

fn fastest(xs []f64) f64 {
	mut m := math.inf(1)
	for x in xs {
		m = math.min(m, x)
	}
	return m
}
