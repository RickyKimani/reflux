// M14's benchmark (step 17, exit criterion 13): what was timed, that it meets
// step 0's targets, that it's faster than DWSIM's application at each step
// both took, and that the committed report shows it. The timings depend on
// the machine, so beyond that they're held where they were taken
// (ui/e2e/speed.test.ts asserts the targets on each run there).
import benchmarks
import os

fn test_everything_was_timed() {
	f, w := benchmarks.load_m14()!
	// Three starts each, counted after one that isn't, as DWSIM's were.
	for xs in [f.start_to_window_s, f.start_to_ready_s, f.open_to_diagram_ms, f.first_solve_ms] {
		assert xs.len == 3 && xs.all(it > 0.0)
	}
	// Two solves again a start, and each start's three to their table.
	assert f.solve_again_ms.len == 6 && f.solve_again_ms.all(it > 0.0)
	assert f.solve_to_table_ms.len == 9 && f.solve_to_table_ms.all(it >= 0.0)
	assert f.big.units == 1050 && f.big.bytes > 100_000 && f.big.open_to_diagram_ms > 0.0
	assert f.big.keystroke_to_diagnostics_ms.len == 12
	assert f.frame_rate.units == 105
	for r in [f.frame_rate.pan, f.frame_rate.zoom, f.frame_rate.move] {
		assert r.fps > 0.0 && r.worst_ms > 0.0
	}
	assert f.machine.cpu == w.machine.cpu, 'both on one machine'
	for xs in [w.start_to_window_s, w.start_to_flowsheet_s, w.start_to_settled_s,
		w.open_to_flowsheet_s, w.open_to_settled_s, w.first_solve_s] {
		assert xs.len == 3 && xs.all(it > 0.0)
	}
	assert w.solve_again_s.len == 6
}

fn test_criterion_13s_targets_were_met() {
	f, _ := benchmarks.load_m14()!
	assert median(f.start_to_window_s) <= benchmarks.m14_target_window_s
	assert median(f.open_to_diagram_ms) <= benchmarks.m14_target_open_ms
	assert median(f.big.keystroke_to_diagnostics_ms) <= benchmarks.m14_target_keystroke_ms
	assert largest(f.solve_to_table_ms) <= benchmarks.m14_target_table_ms
	for r in [f.frame_rate.pan, f.frame_rate.zoom, f.frame_rate.move] {
		// 60 a second is the display's; held as 55, as the speed test holds it.
		assert r.fps >= benchmarks.m14_target_fps - 5.0
	}
}

fn test_each_step_is_quicker_than_dwsims() {
	f, w := benchmarks.load_m14()!
	assert median(f.start_to_window_s) < median(w.start_to_window_s)
	assert median(f.start_to_ready_s) < median(w.start_to_settled_s)
	assert median(f.open_to_diagram_ms) < 1e3 * median(w.open_to_flowsheet_s)
	assert median(f.first_solve_ms) < 1e3 * median(w.first_solve_s)
}

fn test_the_committed_report_has_the_m14_section() {
	f, w := benchmarks.load_m14()!
	text := os.read_file(benchmarks.report_path)!
	assert text.contains(benchmarks.m14_section(f, w)), 'docs/benchmarks.md is stale: v run tools/benchmarks.vsh'
}

fn median(xs []f64) f64 {
	mut s := xs.clone()
	s.sort()
	return if s.len % 2 == 1 { s[s.len / 2] } else { 0.5 * (s[s.len / 2 - 1] + s[s.len / 2]) }
}

fn largest(xs []f64) f64 {
	mut m := xs[0]
	for x in xs {
		if x > m {
			m = x
		}
	}
	return m
}
