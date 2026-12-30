module capi

// Flowsheets through the C API (M10b steps 1, 4 and 5), called in process:
// every golden flowsheet's report is the V API's, byte for byte, and so is
// every failure's; a warm solve is a study's point; inputs change by key as
// Loaded.with changes them; studies, optimisations and fits are the
// command line's reports; and misuse is refused, a busy flowsheet among it.
import dynamics
import fit
import flowsheet
import json2
import math
import os
import study

const flowsheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')
const reference_path = os.join_path(flowsheets, 'reference.toml')
const reference = os.read_file(reference_path) or { panic(err) }

// c_string reads a NUL-terminated string out of a buffer. (Each _test.v file
// is a program of its own, so each has its own.)
fn c_string(buf []u8) string {
	return unsafe { cstring_to_vstring(&char(buf.data)) }
}

// cs is a V string as C text. V keeps a NUL after a string's bytes.
fn cs(s string) &char {
	return &char(s.str)
}

// Text is a function that writes text: (out, out_len, needed, err, err_len).
type Text = fn (&char, i32, &i32, &char, i32) i32

// text_of calls f twice, as reflux.h says to: first for the room the text
// takes, then with that room. A failure is its code and reason.
fn text_of(f Text) !string {
	mut needed := i32(-1)
	mut reason := []u8{len: 4096}
	code := f(unsafe { nil }, 0, &needed, &char(reason.data), 4096)
	if code != too_small {
		return error('code ${code}: ${c_string(reason)}')
	}
	mut out := []u8{len: int(needed)}
	again := f(&char(out.data), needed, unsafe { nil }, &char(reason.data), 4096)
	if again != ok {
		return error('code ${again}: ${c_string(reason)}')
	}
	return c_string(out)
}

// Load is a load's outcome: its code, handle, reason and failure report.
struct Load {
	code   i32
	id     i64
	reason string
	report string
}

fn load(text string, file string) Load {
	mut id := i64(0)
	mut needed := i32(-1)
	mut reason := []u8{len: 4096}
	mut out := []u8{len: 1 << 20}
	code := reflux_flowsheet_load(0, cs(text), cs(flowsheets), cs(file), unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &id, &char(out.data),
		i32(out.len), &needed, &char(reason.data), 4096)
	return Load{code, id, c_string(reason), if code == flowsheet_error { c_string(out) } else { '' }}
}

fn solve(id i64, warm int) (i32, string) {
	mut reason := []u8{len: 4096}
	code := reflux_flowsheet_solve(id, i32(warm), &char(reason.data), 4096)
	return code, c_string(reason)
}

fn report_of(id i64) !string {
	return text_of(fn [id] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_flowsheet_report(id, o, l, n, b, bl)
	})
}

fn text_now(id i64) !string {
	return text_of(fn [id] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_flowsheet_text(id, o, l, n, b, bl)
	})
}

// set sets one input by its key.
fn set(id i64, key string, value f64) (i32, string) {
	keys := [cs(key)]
	mut reason := []u8{len: 4096}
	code := reflux_flowsheet_set(id, unsafe { &&char(keys.data) }, &value, 1, &char(reason.data),
		4096)
	return code, c_string(reason)
}

fn free(id i64) {
	assert reflux_free(id, unsafe { nil }, 0) == ok
}

// v_report is the V API's report of a text, solved cold, as the command
// line writes it for a file of that name.
fn v_report(text string, file string) !string {
	l := flowsheet.load_text(text, dir: flowsheets, makers: unit_makers())!
	sol := l.solve() or {
		return flowsheet.Report{
			...l.failure(err)
			file: file
		}.json()
	}
	return flowsheet.Report{
		...l.report(sol)
		file: file
	}.json()
}

// goldens are the golden flowsheets' reports, each naming its file.
fn goldens() []string {
	mut out := []string{}
	top := os.join_path(flowsheets, 'golden')
	for dir in [top, os.join_path(top, 'reactors'), os.join_path(top, 'columns')] {
		for f in os.ls(dir) or { []string{} } {
			if f.ends_with('.json') {
				out << os.join_path(dir, f)
			}
		}
	}
	return out
}

fn test_every_golden_flowsheet_is_the_v_apis() {
	files := goldens()
	assert files.len == 25, '${files}'
	for g in files {
		file := json2.decode[flowsheet.Report](os.read_file(g)!)!.file
		path := os.join_path(@VMODROOT, file)
		text := os.read_file(path)!
		l := flowsheet.load(path, makers: unit_makers())!
		want := flowsheet.Report{
			...l.report(l.solve()!)
			file: file
		}.json()
		a := load(text, file)
		assert a.code == ok && a.id > 0, '${file}: ${a.reason}'
		code, reason := solve(a.id, 0)
		assert code == ok, '${file}: ${reason}'
		got := report_of(a.id)!
		assert got == want, file
		// The text it writes loads to the same flowsheet.
		b := load(text_now(a.id)!, file)
		assert b.code == ok, '${file}: ${b.reason}'
		code2, _ := solve(b.id, 0)
		assert code2 == ok && report_of(b.id)! == want, file
		free(a.id)
		free(b.id)
	}
}

fn test_a_flowsheet_that_doesnt_load_is_its_report() {
	for text in [
		'format = 1\n[components\n', // TOML that doesn't parse
		'format = 99\n', // a format this reflux doesn't read
		reference.replace('type = "heater"', 'type = "heatre"'), // a misspelt type
		reference.replace('in = "mixed"', 'in = "nowhere"'), // streams that don't join up
		reference.replace('outlet_T = "230 K"', 'outlet_T = "230 bar"'), // a wrong unit
	] {
		got := load(text, 'bad.toml')
		assert got.code == flowsheet_error && got.id == 0, got.reason
		flowsheet.load_text(text, dir: flowsheets, makers: unit_makers()) or {
			assert got.reason == err.msg()
			assert got.report == flowsheet.Report{
				...flowsheet.load_failure(err)
				file: 'bad.toml'
			}.json()
			continue
		}
		assert false, 'it loaded: ${text}'
	}
	// A report that doesn't fit is REFLUX_TOO_SMALL with the room it takes, as
	// any text out is, and then comes in full.
	text := reference.replace('type = "heater"', 'type = "heatre"')
	mut id := i64(0)
	mut needed := i32(-1)
	mut small := []u8{len: 16, init: 0xff}
	mut reason := []u8{len: 4096}
	code := reflux_flowsheet_load(0, cs(text), cs(flowsheets), unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &id, &char(small.data),
		16, &needed, &char(reason.data), 4096)
	assert code == too_small && id == 0 && needed > 16 && small.all(it == 0xff)
	mut out := []u8{len: int(needed)}
	again := reflux_flowsheet_load(0, cs(text), cs(flowsheets), unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &id, &char(out.data),
		needed, &needed, &char(reason.data), 4096)
	assert again == flowsheet_error && json2.decode[flowsheet.Report](c_string(out))!.status == 'failed'
	assert c_string(reason).contains('heatre')
	// One that loads writes nothing there, and needs nothing.
	mut untouched := []u8{len: 16, init: 0xff}
	assert reflux_flowsheet_load(0, cs(reference), cs(flowsheets), unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &id,
		&char(untouched.data), 16, &needed, &char(reason.data), 4096) == ok
	assert needed == 0 && untouched.all(it == 0xff) && id > 0
	free(id)
}

fn test_a_solve_that_fails_is_its_report() {
	spec := reference.replace('format = 1', 'format = 3') + '
[spec.vapour]
vary = "unit.cooler.outlet_T"
between = ["200 K", "260 K"]
until = "gas.F = 200 mol/s"
'
	for kind, text in {
		'no_convergence':    reference.replace('method = "wegstein"', 'method = "direct"\nmax_iterations = 3')
		'bad_specification': reference.replace('outlet_P = "5 bar"', 'outlet_P = "40 bar"')
		'flash_failed':      reference.replace('outlet_T = "230 K"', 'outlet_T = "1 K"')
		'spec_not_met':      spec
	} {
		a := load(text, 'failing.toml')
		assert a.code == ok, a.reason
		code, reason := solve(a.id, 1)
		assert code == flowsheet_error, kind
		got := report_of(a.id)!
		assert got == v_report(text, 'failing.toml')!, kind
		e := json2.decode[flowsheet.Report](got)!.error or { panic('no error') }
		assert e.kind == kind && reason == e.message, '${kind}: ${reason}'
		free(a.id)
	}
}

fn test_a_report_needs_a_solve() {
	a := load(reference, '')
	mut reason := []u8{len: 4096}
	mut needed := i32(-1)
	assert reflux_flowsheet_report(a.id, unsafe { nil }, 0, &needed, &char(reason.data), 4096) == bad_argument
	assert c_string(reason).contains('solve it first')
	free(a.id)
}

// stream_table is reflux_flowsheet_streams' table, called twice as
// reflux.h says: first for its size, then with that room.
fn stream_table(id i64) ![]f64 {
	mut needed := i64(-1)
	mut reason := []u8{len: 4096}
	code := reflux_flowsheet_streams(id, unsafe { nil }, 0, &needed, &char(reason.data), 4096)
	if code != too_small {
		return error('code ${code}: ${c_string(reason)}')
	}
	mut out := []f64{len: int(needed), init: -7.0}
	again := reflux_flowsheet_streams(id, out.data, needed, unsafe { nil }, &char(reason.data),
		4096)
	if again != ok {
		return error('code ${again}: ${c_string(reason)}')
	}
	return out
}

// same is a and b as the same double, NaN for none.
fn same(a f64, b ?f64) bool {
	x := b or { return math.is_nan(a) }
	return a == x && math.signbit(a) == math.signbit(x)
}

fn test_every_goldens_stream_table_is_its_reports() {
	for g in goldens() {
		file := json2.decode[flowsheet.Report](os.read_file(g)!)!.file
		path := os.join_path(@VMODROOT, file)
		l := flowsheet.load(path, makers: unit_makers())!
		want := l.report(l.solve()!)
		a := load(os.read_file(path)!, file)
		code, reason := solve(a.id, 0)
		assert code == ok, '${file}: ${reason}'
		// The layout is the report's compounds and streams, ends and all.
		layout := json2.decode[flowsheet.Layout](text_of(fn [a] (o &char, l i32, n &i32, b &char, bl i32) i32 {
			return reflux_flowsheet_layout(a.id, o, l, n, b, bl)
		})!)!
		assert layout.components == want.components.map(it.name), file
		assert layout.streams.map(it.name) == want.streams.map(it.name), file
		assert layout.streams.map(it.from or { '-' }) == want.streams.map(it.from or { '-' }), file
		assert layout.streams.map(it.to or { '-' }) == want.streams.map(it.to or { '-' }), file
		// Each row is its stream's report, every number the same double, in
		// reflux.h's order, a place with no phase NaN.
		nc := want.components.len
		w := stream_values + 4 * nc + n_places * (stream_phase_values + nc)
		rows := stream_table(a.id)!
		assert rows.len == want.streams.len * w, file
		for i, s in want.streams {
			row := rows[i * w..(i + 1) * w]
			mut values := [s.t, s.p, s.vapour_fraction, s.molar_flow, s.mass_flow, s.volume_flow,
				s.h, s.s, s.v]
			values << s.molar_flows
			values << s.mass_flows
			values << s.mole_fractions
			values << s.mass_fractions
			for k, x in values {
				assert same(row[k], x), '${file} ${s.name} ${k}'
			}
			for j, label in ['liquid', 'vapour', 'liquid2'] {
				at := values.len + j * (stream_phase_values + nc)
				place := row[at..at + stream_phase_values + nc]
				phases := s.phases.filter(it.phase == label)
				if phases.len == 0 {
					assert place.all(math.is_nan(it)), '${file} ${s.name} ${label}'
					continue
				}
				ph := phases[0]
				for k, x in [?f64(ph.fraction), ?f64(ph.h), ?f64(ph.s), ?f64(ph.v), ph.viscosity,
					ph.thermal_conductivity, ph.surface_tension] {
					assert same(place[k], x), '${file} ${s.name} ${label} ${k}'
				}
				for c, x in ph.mole_fractions {
					assert same(place[stream_phase_values + c], x), '${file} ${s.name} ${label}'
				}
			}
		}
		free(a.id)
	}
}

fn test_a_stream_table_needs_a_solution_and_room() {
	a := load(reference, '')
	mut reason := []u8{len: 4096}
	mut needed := i64(-1)
	mut room := []f64{len: 4096}
	// The layout is there before a solve; the table isn't.
	assert text_of(fn [a] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_flowsheet_layout(a.id, o, l, n, b, bl)
	})!.contains('"name":"gas","from":"drum","to":null')
	assert reflux_flowsheet_streams(a.id, room.data, room.len, &needed, &char(reason.data),
		4096) == bad_argument
	assert c_string(reason).contains('solve it first') && needed == -1
	code, _ := solve(a.id, 0)
	assert code == ok
	// One double short is too small, nothing written; then it fits.
	reflux_flowsheet_streams(a.id, unsafe { nil }, 0, &needed, &char(reason.data), 4096)
	n := int(needed)
	assert n == 11 * (9 + 4 * 5 + 3 * (7 + 5)), '${n}'
	room = []f64{len: n, init: -7.0}
	assert reflux_flowsheet_streams(a.id, room.data, n - 1, &needed, &char(reason.data),
		4096) == too_small
	assert c_string(reason).contains('takes ${n} numbers') && room.all(it == -7.0)
	assert reflux_flowsheet_streams(a.id, room.data, n, unsafe { nil }, &char(reason.data),
		4096) == ok
	assert !room.any(it == -7.0)
	// After a failed solve, the table is refused: its report says why.
	set(a.id, 'unit.cooler.outlet_T', 1.0)
	code2, _ := solve(a.id, 0)
	assert code2 == flowsheet_error
	assert reflux_flowsheet_streams(a.id, room.data, n, &needed, &char(reason.data), 4096) == bad_argument
	assert c_string(reason).contains('failed its last solve')
	// A handle that isn't one, and a database's, are refused as ever.
	assert reflux_flowsheet_streams(987654321, room.data, n, &needed, &char(reason.data),
		4096) == bad_handle
	free(a.id)
}

// The study whose points a warm loop follows: the reference flowsheet by
// direct substitution, whose tears start from a warm start's (with Wegstein
// they start cold, M8's D6, and a warm solve is a cold one to the bit), its
// cooler from 220 to 236 K in uneven steps, so that the predictor's ratio
// isn't 1, in chunks of 4.
const studied = reference.replace('format = 1', 'format = 3').replace('method = "wegstein"', 'method = "direct"') +
	'
[study.cooler]
vary = [{ key = "unit.cooler.outlet_T", values = ["220 K", "221 K", "223 K", "226 K", "227 K", "229 K", "232 K", "233 K", "236 K", "235 K"] }]
report = { gas = "gas.F", product = "product.F", duty = "cooler.duty" }
chunk = 4
'

fn test_warm_solves_are_a_studys_points() {
	// Set by key and solved warm, each chunk's first cold, the solutions are
	// a study's points to the bit: the same starts, the predictor's included.
	l := flowsheet.load_text(studied, dir: flowsheets)!
	plan := l.studies[0]
	points := study.run(l, plan).points
	a := load(studied, '')
	assert a.code == ok, a.reason
	key := 'unit.cooler.outlet_T'
	for i, x in plan.axes[0].values {
		c, set_why := set(a.id, key, x)
		assert c == ok, set_why
		code, why := solve(a.id, if i % plan.chunk == 0 { 0 } else { 1 })
		assert code == ok, why
		mut st := claim(a.id)!
		sol := st.last or { panic('no solution') }
		for k, o in plan.outputs {
			assert st.loaded.value(o.expr, sol)! == points[i].outputs[k], '${i} ${o.name}'
		}
		release(mut st)
		// Each warm point but a chunk's second used the predictor, and each
		// started from its neighbour: fewer passes than cold.
		if i % plan.chunk != 0 {
			assert points[i].warm && points[i].passes < cold_passes(studied, key, x)!, '${i}'
		}
	}
	free(a.id)
}

// cold_passes is the passes a cold solve of a text takes with an input set.
fn cold_passes(text string, key string, x f64) !int {
	l := flowsheet.load_text(text, dir: flowsheets)!
	sol := l.with([l.input(key)!], [x])!.solve()!
	mut passes := 0
	for h in sol.history {
		passes += h.residuals.len
	}
	return passes
}

fn test_a_warm_solve_after_a_failure_starts_cold() {
	// A failure leaves nothing to start from, as in a study: the next warm
	// solve is a cold one, to the bit, where a start from the solution before
	// the failure would differ (by direct substitution, whose tears start warm).
	a := load(studied, '')
	key := 'unit.cooler.outlet_T'
	mut code, mut why := set(a.id, key, 221.0)
	assert code == ok, why
	code, why = solve(a.id, 0)
	assert code == ok, why
	code, why = set(a.id, key, 1.0)
	assert code == ok, why
	code, why = solve(a.id, 1)
	assert code == flowsheet_error, why
	code, why = set(a.id, key, 223.0)
	assert code == ok, why
	code, why = solve(a.id, 1)
	assert code == ok, why
	warm := report_of(a.id)!
	l := flowsheet.load_text(studied, dir: flowsheets)!
	assert warm == flowsheet.Report{
		...l.report(l.with([l.input(key)!], [223.0])!.solve()!)
		file: ''
	}.json()
	// And from a solution, it isn't.
	code, why = set(a.id, key, 224.0)
	assert code == ok, why
	code, why = solve(a.id, 1)
	assert code == ok, why
	assert report_of(a.id)! != flowsheet.Report{
		...l.report(l.with([l.input(key)!], [224.0])!.solve()!)
		file: ''
	}.json()
	free(a.id)
}

fn test_inputs_are_the_files_numbers() {
	l := flowsheet.load(reference_path)!
	want := l.inputs()
	a := load(reference, '')
	got := json2.decode[[]InputEntry](text_of(fn [a] (o &char, n i32, nd &i32, b &char, bl i32) i32 {
		return reflux_flowsheet_inputs(a.id, unsafe { nil }, o, n, nd, b, bl)
	})!)!
	assert got.len == want.len && got.len > 10
	for k, w in want {
		assert got[k].key == w.key && got[k].value == w.value && got[k].text == w.text
		assert got[k].line == w.line && got[k].unit == if w.dim.is_dimensionless() {
			''
		} else {
			flowsheet.si_text(w.dim)
		}
	}
	assert got.any(it.key == 'unit.cooler.outlet_T' && it.unit == 'K' && it.text == '230 K')
	// One by its key, and one that isn't one with the file's reason.
	one := json2.decode[[]InputEntry](text_of(fn [a] (o &char, n i32, nd &i32, b &char, bl i32) i32 {
		return reflux_flowsheet_inputs(a.id, cs('unit.pump.efficiency'), o, n, nd, b, bl)
	})!)!
	assert one.len == 1 && one[0].value == 0.75 && one[0].unit == ''
	mut reason := []u8{len: 4096}
	mut needed := i32(0)
	assert reflux_flowsheet_inputs(a.id, cs('unit.cooler.outlet_t'), unsafe { nil }, 0, &needed,
		&char(reason.data), 4096) == flowsheet_error
	l.input('unit.cooler.outlet_t') or { assert c_string(reason) == err.msg() }
	assert c_string(reason).contains('unit.cooler.outlet_T')
	free(a.id)
}

fn test_every_input_set_is_the_changed_file() {
	// Each input of the reference flowsheet moved by 1% (or 0 to 1 kW): refused
	// as Loaded.with refuses it, changing nothing, or solved cold to the
	// report of the changed file loaded afresh, byte for byte. A fraction moved
	// alone breaks its sum, so the feed's five and the splitter's two are
	// refused.
	l := flowsheet.load(reference_path)!
	mut refused := []string{}
	mut solved := 0
	for input in l.inputs() {
		value := if input.value == 0.0 { 1e3 } else { input.value * 1.01 }
		a := load(reference, '')
		before := text_now(a.id)!
		code, reason := set(a.id, input.key, value)
		if code != ok {
			assert code == flowsheet_error, input.key
			l.with([input], [value]) or { assert reason == err.msg() }
			assert text_now(a.id)! == before, input.key
			refused << input.key
			free(a.id)
			continue
		}
		changed := text_now(a.id)!
		assert changed != before, input.key
		c, why := solve(a.id, 0)
		assert c == ok, '${input.key}: ${why}'
		assert report_of(a.id)! == v_report(changed, '')!, input.key
		solved++
		free(a.id)
	}
	assert solved == 9, '${solved} solved'
	assert refused.len == 7 && refused.all(it.contains('fractions')), '${refused}'
}

fn test_studies_optimisations_and_fits_are_the_command_lines() {
	// A file's study, on 1 and 3 workers, and the same study given as text.
	path := os.join_path(flowsheets, 'methanol_study.toml')
	text := os.read_file(path)!
	l := flowsheet.load(path, makers: unit_makers())!
	want := study.run(l, l.studies[0]).report('m.toml', l.specs.map(it.name)).json()
	a := load(text, 'm.toml')
	assert a.code == ok, a.reason
	for workers in [1, 3] {
		got := text_of(fn [a, workers] (o &char, n i32, nd &i32, b &char, bl i32) i32 {
			return reflux_flowsheet_study(a.id, unsafe { nil }, unsafe { nil }, i32(workers), o, n,
				nd, b, bl)
		})!
		assert got == want, '${workers} workers'
	}
	table := '[study.temperature]\n' + text.all_after('[study.temperature]')
	given := text_of(fn [a, table] (o &char, n i32, nd &i32, b &char, bl i32) i32 {
		return reflux_flowsheet_study(a.id, cs('temperature'), cs(table), 1, o, n, nd, b, bl)
	})!
	assert given == want
	// A study given as text that its reader refuses is its failure report.
	mut reason := []u8{len: 4096}
	mut needed := i32(0)
	mut out := []u8{len: 1 << 16}
	bad := '[study.x]\nvary = [{ key = "feed.syngas.TT", values = [1] }]\nreport = { a = "1" }\n'
	assert reflux_flowsheet_study(a.id, unsafe { nil }, cs(bad), 1, &char(out.data), i32(out.len),
		&needed, &char(reason.data), 4096) == flowsheet_error
	assert c_string(reason).contains('feed.syngas has no TT'), c_string(reason)
	assert json2.decode[study.Report](c_string(out))!.status == 'failed'
	// Text with no study says so.
	assert reflux_flowsheet_study(a.id, unsafe { nil }, cs('[feed.more]
T = "300 K"
'), 1,
		&char(out.data), i32(out.len), &needed, &char(reason.data), 4096) == flowsheet_error
	assert c_string(reason).contains('the text has no [study.NAME] table'), c_string(reason)
	// Studies' text holds studies alone: a flowsheet's table there is refused.
	extra := table + '
[feed.more]
T = "300 K"
'
	assert reflux_flowsheet_study(a.id, unsafe { nil }, cs(extra), 1, &char(out.data),
		i32(out.len), &needed, &char(reason.data), 4096) == flowsheet_error
	assert c_string(reason).contains('feed'), c_string(reason)
	// A study that isn't one names those there are.
	assert reflux_flowsheet_study(a.id, cs('pressure'), unsafe { nil }, 1, &char(out.data),
		i32(out.len), &needed, &char(reason.data), 4096) == bad_argument
	assert c_string(reason) == 'no study pressure: the flowsheet has temperature'
	free(a.id)

	// An optimisation of the file's, by name.
	series := os.join_path(flowsheets, 'series.toml')
	ls := flowsheet.load(series, makers: unit_makers())!
	k := ls.optimizations.map(it.name).index('best')
	best := study.optimize(ls, ls.optimizations[k]).report('s.toml', ls.specs.map(it.name)).json()
	b := load(os.read_file(series)!, 's.toml')
	got := text_of(fn [b] (o &char, n i32, nd &i32, bf &char, bl i32) i32 {
		return reflux_flowsheet_optimize(b.id, cs('best'), 2, o, n, nd, bf, bl)
	})!
	assert got == best
	// Two of them: name one.
	assert reflux_flowsheet_optimize(b.id, unsafe { nil }, 1, &char(out.data), i32(out.len),
		&needed, &char(reason.data), 4096) == bad_argument
	assert c_string(reason).contains('best, impossible')
	free(b.id)

	// A fit, from its file's text.
	fits_path := os.join_path(@VMODROOT, 'testdata', 'm8_fit', 'ethylene.toml')
	fits := flowsheet.load_fits(fits_path)!
	fitted := fit.run(fits, fits.fits[0]).report('e.toml', fits).json()
	dir := os.dir(fits_path)
	fits_text := os.read_file(fits_path)!
	assert text_of(fn [fits_text, dir] (o &char, n i32, nd &i32, bf &char, bl i32) i32 {
		return reflux_fit(0, cs(fits_text), cs(dir), cs('e.toml'), unsafe { nil }, o, n, nd, bf,
			bl)
	})! == fitted
}

// M13's: each is the command line's report, and names what there is to run.
fn test_reconciliations_and_runs_are_the_command_lines() {
	folder := os.join_path(@VMODROOT, 'testdata')
	path := os.join_path(folder, 'm13_reconcile', 'bypass.toml')
	l := flowsheet.load(path, makers: unit_makers())!
	k := l.reconciliations.map(it.name).index('wrong')
	want := study.reconcile(l, l.reconciliations[k]).report('b.toml', l.specs.map(it.name)).json()
	a := load(os.read_file(path)!, 'b.toml')
	assert a.code == ok, a.reason
	assert text_of(fn [a] (o &char, n i32, nd &i32, b &char, bl i32) i32 {
		return reflux_flowsheet_reconcile(a.id, cs('wrong'), o, n, nd, b, bl)
	})! == want
	mut reason := []u8{len: 4096}
	mut needed := i32(0)
	r := &char(reason.data)
	assert reflux_flowsheet_reconcile(a.id, cs('noon'), unsafe { nil }, 0, &needed, r, 4096) == bad_argument
	assert c_string(reason) == 'no reconciliation noon: the flowsheet has ${l.reconciliations.map(it.name).join(', ')}'
	assert reflux_flowsheet_dynamic(a.id, unsafe { nil }, unsafe { nil }, 0, &needed, r, 4096) == bad_argument
	assert c_string(reason) == 'name which run through time to run: the flowsheet has none'
	free(a.id)

	// One of a file with a specification says what it varied came to.
	spec := '\n[spec.held]\nuntil = "f5.P = 4.7 bar"\nvary = "unit.bypass.outlet_P"\nbetween = ["4.5 bar", "4.9 bar"]\n'
	held := flowsheet.load_text(os.read_file(path)! + spec,
		makers: unit_makers()
		dir:    os.dir(path)
	)!
	of_held := study.reconcile(held, held.reconciliations[k]).report('b.toml', held.specs.map(it.name)).json()
	assert of_held.contains('"held"')
	e := load(os.read_file(path)! + spec, 'b.toml')
	assert e.code == ok, e.reason
	assert text_of(fn [e] (o &char, n i32, nd &i32, bf &char, bl i32) i32 {
		return reflux_flowsheet_reconcile(e.id, cs('wrong'), o, n, nd, bf, bl)
	})! == of_held
	free(e.id)

	runs := os.join_path(folder, 'm13_dynamic', 'separator.toml')
	d := flowsheet.load(runs, makers: unit_makers())!
	b := load(os.read_file(runs)!, 's.toml')
	assert b.code == ok, b.reason
	for plan in d.dynamics {
		done := dynamics.run(d, plan)!.report(d, 's.toml').json()
		assert text_of(fn [b, plan] (o &char, n i32, nd &i32, bf &char, bl i32) i32 {
			return reflux_flowsheet_dynamic(b.id, cs(plan.name), o, n, nd, bf, bl)
		})! == done, plan.name
	}
	free(b.id)
	// One that can't start is its report, saying why.
	text := os.read_file(runs)!.replace('T = "', 'T = "1')
	c := load(text, 's.toml')
	assert c.code == ok, c.reason
	said := text_of(fn [c] (o &char, n i32, nd &i32, bf &char, bl i32) i32 {
		return reflux_flowsheet_dynamic(c.id, cs('quiet'), o, n, nd, bf, bl)
	})!
	assert said.contains('"status": "failed"') && !said.contains('"reason": ""'), said
	assert said.contains('"file": "s.toml"'), said
	free(c.id)
}

fn test_misuse_is_refused() {
	mut reason := []u8{len: 4096}
	mut needed := i32(0)
	mut id := i64(0)
	r := &char(reason.data)
	// NULLs where a value belongs.
	assert reflux_flowsheet_load(0, unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &id,
		unsafe { nil }, 0, &needed, r, 4096) == bad_argument
	assert reflux_flowsheet_load(0, cs(reference), unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, unsafe { nil },
		unsafe { nil }, 0, &needed, r, 4096) == bad_argument
	// A database's handle that isn't one.
	assert reflux_flowsheet_load(99999, cs(reference), unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &id,
		unsafe { nil }, 0, &needed, r, 4096) == bad_handle
	a := load(reference, '')
	// warm is 0 or 1.
	assert reflux_flowsheet_solve(a.id, 2, r, 4096) == bad_argument
	// A key twice, a value that isn't finite, values missing.
	keys := [cs('unit.cooler.outlet_T'), cs('unit.cooler.outlet_T')]
	twice := unsafe { &&char(keys.data) }
	values := [230.0, 231.0]
	assert reflux_flowsheet_set(a.id, twice, values.data, 2, r, 4096) == bad_argument
	nan := math.nan()
	assert reflux_flowsheet_set(a.id, twice, &nan, 1, r, 4096) == bad_argument
	assert reflux_flowsheet_set(a.id, twice, unsafe { nil }, 1, r, 4096) == bad_argument
	// Workers, 1 or more: refused for that, before anything else is looked at.
	assert reflux_flowsheet_study(a.id, unsafe { nil }, unsafe { nil }, 0, unsafe { nil }, 0,
		&needed, r, 4096) == bad_argument
	assert c_string(reason) == 'workers is 0: 1 or more'
	assert reflux_flowsheet_optimize(a.id, unsafe { nil }, -2, unsafe { nil }, 0, &needed, r, 4096) == bad_argument
	assert c_string(reason) == 'workers is -2: 1 or more'
	// A study it hasn't.
	assert reflux_flowsheet_study(a.id, unsafe { nil }, unsafe { nil }, 1, unsafe { nil }, 0,
		&needed, r, 4096) == bad_argument
	assert c_string(reason) == 'name which study to run: the flowsheet has none'
	// A busy flowsheet: another thread's call is refused while one runs.
	mut st := claim(a.id)!
	assert reflux_flowsheet_solve(a.id, 0, r, 4096) == busy
	assert c_string(reason).contains('in use by another call')
	assert reflux_flowsheet_text(a.id, unsafe { nil }, 0, &needed, r, 4096) == busy
	release(mut st)
	code, why := solve(a.id, 0)
	assert code == ok, why
	// A handle of another kind, and one freed.
	mut db := i64(0)
	assert reflux_database_open(unsafe { nil }, unsafe { nil }, 0, &db, r, 4096) == ok
	assert reflux_flowsheet_solve(db, 0, r, 4096) == bad_handle
	assert c_string(reason) == 'handle ${db} is a database, not a flowsheet'
	free(db)
	free(a.id)
	assert reflux_flowsheet_solve(a.id, 0, r, 4096) == bad_handle
	assert c_string(reason) == 'handle ${a.id} was freed already'
	assert reflux_flowsheet_report(a.id, unsafe { nil }, 0, &needed, r, 4096) == bad_handle
}

fn test_a_flowsheet_loads_with_a_database() {
	mut db := i64(0)
	mut reason := []u8{len: 4096}
	assert reflux_database_open(unsafe { nil }, unsafe { nil }, 0, &db, &char(reason.data), 4096) == ok
	mut id := i64(0)
	mut needed := i32(0)
	assert reflux_flowsheet_load(db, cs(reference), cs(flowsheets), unsafe { nil }, unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &id,
		unsafe { nil }, 0, &needed, &char(reason.data), 4096) == ok
	code, why := solve(id, 0)
	assert code == ok, why
	assert report_of(id)! == v_report(reference, '')!
	free(id)
	free(db)
}
