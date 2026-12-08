// M10b's benchmark (step 12, exit criterion 12, and criterion 5): what was
// timed, criterion 5's bound on a Python loop of warm solves, and that the
// committed report shows it. The timings depend on the machine, so they
// aren't asserted beyond that; tools/benchmarks.vsh writes them to
// docs/benchmarks.md.
import benchmarks
import os

fn test_everything_was_timed() {
	f := benchmarks.load_m10b()!
	for xs in [f.solve.v_us, f.solve.python_us, f.solve.command_us, f.study.v_ms, f.study.python_ms,
		f.study.loop_ms, f.unit.heater_us, f.unit.python_us] {
		assert xs.len >= 8 && xs.all(it > 0.0)
	}
	assert f.study.loop_ms.len == f.study.python_ms.len
	assert f.study.bare_ms.len == f.study.python_ms.len
	assert f.pfr.study_ms.len > 0 && f.pfr.loop_ms.len == f.pfr.study_ms.len
	assert f.pfr.bare_ms.len == f.pfr.study_ms.len && f.pfr.report_bytes > 0
	// A unit written in Python doing the heater's work gives its streams, bit
	// for bit (D8 as amended), and is called on each of the recycle's passes.
	assert f.unit.same_bits
	assert f.unit.calls > 0 && f.unit.inside_us > 0.0
}

fn test_a_python_loop_is_within_criterion_5s_bound() {
	// Criterion 5: a Python loop of warm solves over the study's points takes
	// at most 1.2 times the built-in study's time on one worker, the median
	// over rounds of each round's ratio, both timed in the same round. On
	// M4's flowsheet with each solve's report or without; on the reformer's
	// PFR, whose report carries its profile, without (solve(report=False)).
	f := benchmarks.load_m10b()!
	for name, pair in {
		'the reference, with reports':    [f.study.loop_ms, f.study.python_ms]
		'the reference, without reports': [f.study.bare_ms, f.study.python_ms]
		'the PFR, without reports':       [f.pfr.bare_ms, f.pfr.study_ms]
	} {
		median := median_of_ratios(pair[0], pair[1])
		println('a Python loop over ${name} takes ${median:.3f} times the built-in study')
		assert median <= benchmarks.m10b_loop_bound, name
	}
	// With reports the PFR's loop is over the bound: why the fallback is.
	println('with reports, the PFR: ${median_of_ratios(f.pfr.loop_ms, f.pfr.study_ms):.3f}')
}

// median_of_ratios is the median of a[i]/b[i], worked out here apart from
// the section's median_ratio.
fn median_of_ratios(a []f64, b []f64) f64 {
	n := a.len
	mut ratios := []f64{len: n, init: a[index] / b[index]}
	ratios.sort()
	return if n % 2 == 1 { ratios[n / 2] } else { 0.5 * (ratios[n / 2 - 1] + ratios[n / 2]) }
}

fn test_the_study_timed_is_reference_toml_with_its_study() {
	text := benchmarks.m10b_text()!
	assert text.starts_with('# M4') && text.contains('format = 3\n')
	assert text.ends_with(benchmarks.m10b_study_table)
	assert text.count('[study.') == 1 && text.contains('points = ${benchmarks.m10b_points} }')
}

fn test_the_v_timings_leave_out_their_first_run() {
	// Each warms its caches with a run it doesn't count, as the Python side
	// does.
	assert benchmarks.m10b_solve_us(2)!.len == 2
	assert benchmarks.m10b_study_ms(1)!.len == 1
}

fn test_the_committed_report_has_the_m10b_section() {
	f := benchmarks.load_m10b()!
	text := os.read_file(benchmarks.report_path)!
	assert text.contains(benchmarks.m10b_section(f))
}
