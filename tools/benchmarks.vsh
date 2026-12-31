#!/usr/bin/env -S v

// benchmarks.vsh writes docs/benchmarks.md from testdata/m3_bench.json,
// M3's benchmarks (decision D10, exit criterion 8), which
// tools/gen_m3_bench.py writes with all three programs' timings, and
// testdata/m4_bench.json, M4's flowsheet benchmark (D14, criterion 9), which
// tools/gen_m4_bench.py writes, testdata/m10a_bench.json, M10a's calls
// from Python (criterion 10), which tools/gen_m10a_bench.py writes, and
// testdata/m9_bench.json, M9's reforming PFR against DWSIM (criterion 9),
// which tools/gen_m9_bench.py writes, and testdata/m8_bench.json, M8's
// studies, optimisation and spec against DWSIM (criterion 11), which
// tools/gen_m8_bench.py writes, and testdata/m6_bench.json, M6's γ–φ
// flashes against DWSIM and thermo (criterion 12), which
// tools/gen_m6_bench.py writes, and testdata/m5_bench.json, M5a's water
// against DWSIM, CoolProp and the iapws package (criterion 10), which
// tools/gen_m5_bench.py writes, and testdata/m5b_bench.json, M5b's
// transport against DWSIM and thermo and IF97 behind the flash (criterion
// 10), which tools/gen_m5b_bench.py writes, and testdata/m7_bench.json, M7's
// column against ChemSep and DWSIM (criterion 13), which
// tools/gen_m7_bench.py writes, and testdata/m10b_bench.json, M10b's
// flowsheets from Python (criteria 12 and 5), which tools/gen_m10b_bench.py
// writes, and testdata/m12_bench.json, M12's models' flashes and envelopes
// against DWSIM, FeOS and teqp (criterion 12), which tools/gen_m12_bench.py
// writes, and testdata/m14_bench.json and testdata/m14_dwsim_app.json, M14's
// application beside DWSIM's (criterion 13), which ui/e2e/speed.test.ts and
// tools/watch_dwsim.ps1 write, and testdata/m13_bench.json, M13's Newton,
// derivatives and runs through time against v0.12.0 and DWSIM (criterion
// 14), which tools/gen_m13_bench.py writes, and testdata/m16_bench.json,
// M16's PC-SAFT and CPA against v0.13.0 and FeOS (criterion 2), which
// tools/gen_m16_bench.py writes:
//
//     v run tools/benchmarks.vsh          # write the report
//     v -prod -cc gcc run tools/benchmarks.vsh --time
//                                         # also time reflux now, for regressions
//
// --time prints today's reflux next to the fixture's, without changing the
// report: the fixture's were timed case by case with thermo's and DWSIM's,
// and a reflux timed later is timed on a machine in another state.
import benchmarks
import flowsheet

fx := benchmarks.load()!
ff := benchmarks.load_flowsheets()!
pf := benchmarks.load_python()!
rf := benchmarks.load_reactor()!
mf := benchmarks.load_m8()!
gf := benchmarks.load_m6()!
wf := benchmarks.load_m5()!
tf := benchmarks.load_m5b()!
cf := benchmarks.load_m7()!
nf := benchmarks.load_m10b()!
qf := benchmarks.load_m12()!
af, aw := benchmarks.load_m14()!
df := benchmarks.load_m13()!
hf := benchmarks.load_m16()!
write_file(benchmarks.report_path, benchmarks.report(fx) + benchmarks.flowsheet_section(ff) +
	benchmarks.reactor_section(rf) + benchmarks.m8_section(mf) + benchmarks.m6_section(gf) +
	benchmarks.m5_section(wf) + benchmarks.m5b_section(tf) + benchmarks.m7_section(cf) +
	benchmarks.python_section(pf) + benchmarks.m10b_section(nf) + benchmarks.m12_section(qf) +
	benchmarks.m14_section(af, aw) + benchmarks.m13_section(df) +
	benchmarks.m16_section(hf))!
println('wrote ${benchmarks.report_path}')
if '--time' in arguments() {
	$if !prod {
		eprintln('time with -prod: v -prod -cc gcc run tools/benchmarks.vsh --time')
		exit(1)
	}
	println('reflux now against the fixture (${fx.source.generated}), median µs:')
	for c in fx.cases {
		s := fx.systems[c.system]
		t := benchmarks.time_calls(c.kind, benchmarks.prepare(benchmarks.fluid(s)!, s, c)!)!
		println('  ${s.name}, ${c.kind}: ${t.median_us:.1f} now, ${c.reflux.median_us:.1f} then')
	}
	path := join_path(@VMODROOT, ff.flowsheet)
	for method in [flowsheet.Method.wegstein, .direct] {
		t := benchmarks.time_flowsheet(path, method, 3, 10)!
		mut cold := t.cold_ms.clone()
		cold.sort()
		println('  ${t.label}: first solve ${cold[cold.len / 2]:.1f} ms now (fixture ${ff.source.generated})')
	}
}
