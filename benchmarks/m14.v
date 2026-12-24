module benchmarks

import json2
import os
import strings

// M14's speed (step 17, exit criterion 13): the application against step 0's
// targets, and opening and solving the reference flowsheet beside DWSIM's
// application. ui/e2e/speed.test.ts times reflux's release build and writes
// testdata/m14_bench.json (REFLUX_UI_BENCH=1); DWSIM's application was timed
// by hand through tools/watch_dwsim.ps1 into testdata/m14_dwsim_app.json;
// tools/benchmarks.vsh adds both to docs/benchmarks.md.

pub const m14_fixture_path = os.join_path(@VMODROOT, 'testdata', 'm14_bench.json')

pub const m14_dwsim_path = os.join_path(@VMODROOT, 'testdata', 'm14_dwsim_app.json')

// Step 0's targets (docs/m14-plan.md, step 0's write-up): start to window in
// s, open to colours and errors, a keystroke to its diagnostics and solve to
// table beyond the solve in ms, frames a second.
pub const m14_target_window_s = 2.0
pub const m14_target_open_ms = 300.0
pub const m14_target_keystroke_ms = 150.0
pub const m14_target_table_ms = 100.0
pub const m14_target_fps = 60.0

pub struct M14Source {
pub:
	measured string
	app      string
	webview  string
	how      string
}

pub struct M14Big {
pub:
	units                       int
	bytes                       int
	open_to_diagram_ms          f64   @[json: 'open_to_diagram_ms']
	keystroke_to_diagnostics_ms []f64 @[json: 'keystroke_to_diagnostics_ms']
}

pub struct M14Frames {
pub:
	fps      f64
	worst_ms f64 @[json: 'worst_ms']
}

pub struct M14FrameRate {
pub:
	units int
	pan   M14Frames
	zoom  M14Frames
	move  M14Frames
}

pub struct M14Fixture {
pub:
	source             M14Source
	machine            Machine
	start_to_window_s  []f64 @[json: 'start_to_window_s']
	start_to_ready_s   []f64 @[json: 'start_to_ready_s']
	open_to_diagram_ms []f64 @[json: 'open_to_diagram_ms']
	first_solve_ms     []f64 @[json: 'first_solve_ms']
	solve_again_ms     []f64 @[json: 'solve_again_ms']
	solve_to_table_ms  []f64 @[json: 'solve_to_table_ms']
	big                M14Big
	frame_rate         M14FrameRate @[json: 'frame_rate']
}

pub struct M14DwsimSource {
pub:
	measured string
	dwsim    string
	how      string
}

pub struct M14Dwsim {
pub:
	source               M14DwsimSource
	machine              Machine
	start_to_window_s    []f64 @[json: 'start_to_window_s']
	start_to_flowsheet_s []f64 @[json: 'start_to_flowsheet_s']
	start_to_settled_s   []f64 @[json: 'start_to_settled_s']
	open_to_flowsheet_s  []f64 @[json: 'open_to_flowsheet_s']
	open_to_settled_s    []f64 @[json: 'open_to_settled_s']
	first_solve_s        []f64 @[json: 'first_solve_s']
	solve_again_s        []f64 @[json: 'solve_again_s']
}

// load_m14 reads M14's two fixtures: reflux's application and DWSIM's.
pub fn load_m14() !(M14Fixture, M14Dwsim) {
	text := os.read_file(m14_fixture_path) or {
		return error('${m14_fixture_path}: ${err}. Regenerate it on Windows from ui/ with the release build: `REFLUX_UI_BENCH=1 node --test e2e/speed.test.ts`.')
	}
	dtext := os.read_file(m14_dwsim_path) or {
		return error('${m14_dwsim_path}: ${err}. DWSIM 9 timed by hand: tools/watch_dwsim.ps1.')
	}
	return json2.decode[M14Fixture](text)!, json2.decode[M14Dwsim](dtext)!
}

// median_s prints a median of seconds as a duration.
fn median_s(xs []f64) string {
	return long_duration(median_of(xs) * 1e6)
}

// over prints how many times a's median is b's.
fn over(a []f64, a_scale f64, b []f64, b_scale f64) string {
	r := median_of(a) * a_scale / (median_of(b) * b_scale)
	return '${sig(r, 2)}×'
}

// m14_section is M14's part of docs/benchmarks.md.
pub fn m14_section(f M14Fixture, w M14Dwsim) string {
	mut b := strings.new_builder(4096)
	b.writeln('')
	b.writeln('## M14 the application: opening and solving, beside DWSIM')
	b.writeln('')
	b.writeln("M14 step 17, exit criterion 13: reflux's application (`${f.source.app}`, WebView2 ${f.source.webview}) and DWSIM ${w.source.dwsim.all_before(' ')}'s Classic UI on the reference flowsheet, on ${f.machine.cpu}, ${f.machine.os}; reflux's timed by `ui/e2e/speed.test.ts` on ${f.source.measured}, DWSIM's by hand on ${w.source.measured} (`tools/watch_dwsim.ps1`, its windows' titles every 10 ms). Each is the median of three starts after one not counted (each the first since a build or a boot). DWSIM was started with the file on its command line; reflux takes no file there, so its start is to its start page and its open is apart.")
	b.writeln('')
	b.writeln('| | reflux | DWSIM | DWSIM over reflux |')
	b.writeln('|---|---|---|---|')
	b.writeln('| Start to its window | ${median_s(f.start_to_window_s)} | ${median_s(w.start_to_window_s)} | ${over(w.start_to_window_s, 1.0, f.start_to_window_s, 1.0)} |')
	b.writeln('| Start to ready: its service answering, DWSIM settled with the file | ${median_s(f.start_to_ready_s)} | ${median_s(w.start_to_settled_s)} | ${over(w.start_to_settled_s, 1.0, f.start_to_ready_s, 1.0)} |')
	b.writeln('| Open the file to its flowsheet drawn and checked | ${ms_duration(median_of(f.open_to_diagram_ms))} | ${median_s(w.open_to_flowsheet_s)} | ${over(w.open_to_flowsheet_s, 1e3, f.open_to_diagram_ms, 1.0)} |')
	b.writeln('| Open the file to settled | — | ${median_s(w.open_to_settled_s)} | — |')
	b.writeln('| The first solve | ${ms_duration(median_of(f.first_solve_ms))} | ${median_s(w.first_solve_s)} | ${over(w.first_solve_s, 1e3, f.first_solve_ms, 1.0)} |')
	b.writeln('| A solve again | ${ms_duration(median_of(f.solve_again_ms))} | ${median_s(w.solve_again_s)} | ${over(w.solve_again_s, 1e3, f.solve_again_ms, 1.0)} |')
	b.writeln('')
	b.writeln("reflux's solve is its round trip from the application to the service and back, a new outlet temperature each time; DWSIM's is the time in its Messages panel, its flowsheet solved again from its last answer.")
	b.writeln('')
	b.writeln("Criterion 13's numbers against step 0's targets, each to the end of the main thread's work on the frame that draws it:")
	b.writeln('')
	b.writeln('| | target | reflux |')
	b.writeln('|---|---|---|')
	b.writeln('| Start to window | under ${sig(m14_target_window_s, 1)} s | ${median_s(f.start_to_window_s)} |')
	b.writeln('| Open to colours and errors: the reference flowsheet to its diagram drawn and its diagnostics heard | under ${sig(m14_target_open_ms, 3)} ms | ${ms_duration(median_of(f.open_to_diagram_ms))} |')
	b.writeln('| The same, ${f.big.units} units (${sig(f64(f.big.bytes) / 1e3, 3)} kB) | — | ${ms_duration(f.big.open_to_diagram_ms)} |')
	b.writeln('| A keystroke to its diagnostics, ${f.big.units} units | under ${sig(m14_target_keystroke_ms, 3)} ms | ${ms_duration(median_of(f.big.keystroke_to_diagnostics_ms))}, at most ${ms_duration(maximum(f.big.keystroke_to_diagnostics_ms))} |')
	b.writeln('| Solve to table, beyond the solve | under ${sig(m14_target_table_ms, 3)} ms | ${ms_duration(median_of(f.solve_to_table_ms))}, at most ${ms_duration(maximum(f.solve_to_table_ms))} |')
	for what, r in {
		'panned':       f.frame_rate.pan
		'zoomed':       f.frame_rate.zoom
		'a unit moved': f.frame_rate.move
	} {
		b.writeln('| The diagram of ${f.frame_rate.units} units ${what}, frames a second | ${sig(m14_target_fps, 2)} | ${sig(r.fps, 3)}, the longest frame ${ms_duration(r.worst_ms)} |')
	}
	return b.str()
}
