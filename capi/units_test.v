module capi

// Python units through the C API (M10b step 7, D8 as amended), with V
// functions standing in for the package's callback: a heater's work is the
// heater's flowsheet bit for bit inside a recycle, by T or by duty; each
// inlet arrives as reflux_flash writes a point; a study over the unit runs
// on workers; whatever the callback writes that reflux can't use is the
// unit's failure, saying what; and a load's registration is checked.
import flowsheet
import json2
import math
import numeric
import os
import study

const flowsheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')
const reference = os.read_file(os.join_path(flowsheets, 'reference.toml')) or { panic(err) }

// c_string reads a NUL-terminated string out of a buffer. (Each _test.v file
// is a program of its own, so each has its own.)
fn c_string(buf []u8) string {
	return unsafe { cstring_to_vstring(&char(buf.data)) }
}

// cs is a V string as C text. V keeps a NUL after a string's bytes.
fn cs(s string) &char {
	return &char(s.str)
}

// param is a unit's parameter by name, or NaN.
fn param(n_params i32, names &&char, params &f64, name string) f64 {
	for k in 0 .. int(n_params) {
		if unsafe { cstring_to_vstring(names[k]) } == name {
			return unsafe { params[k] }
		}
	}
	return math.nan()
}

// say writes text for the unit, as the package does.
fn say(text &char, text_len i32, msg string) {
	write_message(text, text_len, msg)
}

// heater_mode is a heater's work: the inlet's flows at T and its P (mode
// 1), or at its H plus Q over its flow and its P (mode 2), each by the
// heater's own arithmetic.
fn heater_mode(mode i64, nc int, inlets &f64, n_params i32, names &&char, params &f64, outlets &f64, specs &i32) {
	unsafe {
		mut flows := []f64{len: nc}
		for i in 0 .. nc {
			flows[i] = inlets[i]
			outlets[i] = inlets[i]
		}
		p := inlets[nc + 2]
		if mode == 2 {
			outlets[nc] = p
			outlets[nc + 1] = inlets[nc + 3] + param(n_params, names, params, 'Q') / numeric.sum(flows)
			specs[0] = flash_ph
		} else {
			outlets[nc] = param(n_params, names, params, 'T')
			outlets[nc + 1] = p
			specs[0] = flash_pt
		}
	}
}

// v_unit is a reflux_unit_fn whose context says what it does: 1 and 2 a
// heater's work; 3 to 9 a mistake each; and 10 a heater with two outlets.
fn v_unit(context i64, _ &char, nc i32, _ i32, inlets &f64, n_params i32, names &&char, params &f64, _ i32, outlets &f64, specs &i32, said_duty &f64, text &char, text_len i32) i32 {
	n := int(nc)
	match context {
		1, 2 {
			heater_mode(context, n, inlets, n_params, names, params, outlets, specs)
		}
		3 {
			say(text, text_len, 'Traceback (most recent call last):\n  File "unit.py", line 3, in calculate\nZeroDivisionError: division by zero')
			return 1
		}
		4 {
			return 7
		}
		5 {
			// Writes nothing, and returns 0: as ctypes' uncaught exception may.
		}
		6 {
			heater_mode(1, n, inlets, n_params, names, params, outlets, specs)
			unsafe {
				text[0] = char(0xff)
				text[1] = char(0)
			}
		}
		7 {
			heater_mode(1, n, inlets, n_params, names, params, outlets, specs)
			say(text, text_len, 'one\ntwo')
		}
		8 {
			heater_mode(1, n, inlets, n_params, names, params, outlets, specs)
			unsafe {
				specs[0] = 9
			}
		}
		9 {
			// Text to the last byte of its room, with no NUL of its own.
			heater_mode(1, n, inlets, n_params, names, params, outlets, specs)
			unsafe { vmemset(text, 97, int(text_len)) }
		}
		10 {
			// Heated by its duty, which it says, and out in two halves.
			heater_mode(2, n, inlets, n_params, names, params, outlets, specs)
			unsafe {
				for q in 0 .. n + 2 {
					if q < n {
						outlets[q] *= 0.5
					}
					outlets[n + 2 + q] = outlets[q]
				}
				specs[1] = flash_ph
				*said_duty = param(n_params, names, params, 'Q')
			}
		}
		else {
			return 2
		}
	}
	return 0
}

// Capture is what a call was given, for the test to look at.
@[heap]
struct Capture {
mut:
	unit   string
	nc     int
	n_in   int
	n_out  int
	inlets []f64
	names  []string
	params []f64
}

// v_capture is a reflux_unit_fn whose context is a Capture's address: it
// keeps what it was given, and does a heater's work.
fn v_capture(context i64, unit &char, nc i32, n_in i32, inlets &f64, n_params i32, names &&char, params &f64, n_out i32, outlets &f64, specs &i32, _ &f64, _ &char, _ i32) i32 {
	mut c := unsafe { &Capture(voidptr(context)) }
	n := int(nc)
	row := n + n_flash + n_places * (n_phase + n)
	c.unit = unsafe { cstring_to_vstring(unit) }
	c.nc, c.n_in, c.n_out = n, int(n_in), int(n_out)
	c.inlets = unsafe { []f64{len: row * int(n_in), init: inlets[index]} }
	c.names = unsafe { []string{len: int(n_params), init: cstring_to_vstring(names[index])} }
	c.params = unsafe { []f64{len: int(n_params), init: params[index]} }
	heater_mode(1, n, inlets, n_params, names, params, outlets, specs)
	return 0
}

// Load is a load's outcome: its code, handle, reason and failure report.
struct Load {
	code   i32
	id     i64
	reason string
	report string
}

// load loads text with classes, each served by f with its context.
fn load(text string, f UnitFn, classes []string, contexts []i64) Load {
	mut id := i64(0)
	mut needed := i32(-1)
	mut reason := []u8{len: 4096}
	mut out := []u8{len: 1 << 20}
	ptrs := classes.map(cs(it))
	code := reflux_flowsheet_load(0, cs(text), cs(flowsheets), cs('p.toml'), f, unsafe { &&char(ptrs.data) },
		contexts.data, i32(classes.len), &id, &char(out.data), i32(out.len), &needed, &char(reason.data),
		4096)
	return Load{code, id, c_string(reason), if code == flowsheet_error { c_string(out) } else { '' }}
}

fn solve(id i64) (i32, string) {
	mut reason := []u8{len: 4096}
	code := reflux_flowsheet_solve(id, 0, &char(reason.data), 4096)
	return code, c_string(reason)
}

fn report_of(id i64) string {
	mut needed := i32(0)
	mut out := []u8{len: 1 << 20}
	assert reflux_flowsheet_report(id, &char(out.data), i32(out.len), &needed, unsafe { nil },
		0) == ok
	return c_string(out)
}

fn free(id i64) {
	assert reflux_free(id, unsafe { nil }, 0) == ok
}

// v_report is the V API's report of a text, solved cold, as the command
// line writes it for p.toml.
fn v_report(text string) !string {
	l := flowsheet.load_text(text, dir: flowsheets, makers: unit_makers())!
	return flowsheet.Report{
		...l.report(l.solve()!)
		file: 'p.toml'
	}.json()
}

// cooler is the reference flowsheet at format 7 with its cooler's lines
// replaced by these.
fn cooler(lines string) string {
	return reference.replace('format = 1', 'format = 7').replace('type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"',
		'in = "mixed"\nout = "cold"\n${lines}')
}

const as_python = '"name": "cooler",\n      "type": "python"'
const as_heater = '"name": "cooler",\n      "type": "heater"'

fn test_a_python_heater_is_the_heaters_flowsheet() {
	for heater, python in {
		'type = "heater"\noutlet_T = "230 K"': 'type = "python"\nclass = "by_t"\nparameters = { T = "230 K" }'
		'type = "heater"\nduty = "-1.5 MW"':   'type = "python"\nclass = "by_duty"\nparameters = { Q = "-1.5 MW" }'
	} {
		want := v_report(cooler(heater))!
		a := load(cooler(python), v_unit, ['by_t', 'by_duty'], [i64(1), 2])
		assert a.code == ok, a.reason
		code, why := solve(a.id)
		assert code == ok, why
		got := report_of(a.id)
		assert got == want.replace(as_heater, as_python), python
		assert got != want
		free(a.id)
	}
}

fn test_the_callback_is_given_each_inlet_as_reflux_flash_writes_it() {
	// A two-phase feed straight in, and parameters of two dimensions.
	text := 'format = 7

[components]
names = ["methane", "ethane", "propane", "n-butane", "n-pentane"]

[model]
equation = "PR"

[feed.feed]
T = "230 K"
P = "30 bar"
flow = "100 mol/s"
mole_fractions = { methane = 0.7, ethane = 0.1, propane = 0.08, n-butane = 0.07, n-pentane = 0.05 }

[unit.warm]
type = "python"
class = "capture"
in = "feed"
out = "warmed"
parameters = { T = "300 K", n = 3 }
'
	mut c := &Capture{}
	a := load(text, v_capture, ['capture'], [i64(voidptr(c))])
	assert a.code == ok, a.reason
	code, why := solve(a.id)
	assert code == ok, why
	free(a.id)
	assert c.unit == 'warm' && c.nc == 5 && c.n_in == 1 && c.n_out == 1
	assert c.names == ['T', 'n'] && c.params == [300.0, 3]
	// The row: molar flows, then reflux_flash's point for the feed.
	l := flowsheet.load_text(text,
		classes: flowsheet.Classes(PyClasses{
			f:       v_capture
			classes: ['capture']
		})
	)!
	feed := l.sheet.feeds[0].stream
	pt := flash_point(flash_pt, l.fluid, 230.0, 30e5, feed.result.z)!
	assert pt.n_phases == 2
	mut want := feed.flows.clone()
	want << pt.values
	for j in 0 .. n_places {
		want << pt.phase[j]
		want << pt.x[j]
	}
	assert c.inlets.len == want.len
	for i, x in want {
		assert x.str() == c.inlets[i].str(), '${i}'
	}
}

fn test_what_the_callback_writes_that_reflux_cant_use_is_refused() {
	for context, want in {
		i64(3): 'Traceback (most recent call last):\n  File "unit.py", line 3, in calculate\nZeroDivisionError: division by zero'
		4:      'its calculate failed with code 7'
		5:      'outlet out is given by spec -1: REFLUX_FLASH_PT (0) or REFLUX_FLASH_PH (1)'
		6:      "its text isn't UTF-8"
		8:      'outlet out is given by spec 9: REFLUX_FLASH_PT (0) or REFLUX_FLASH_PH (1)'
	} {
		a := load(cooler('type = "python"\nclass = "c"\nparameters = { T = "230 K" }'), v_unit,
			['c'], [context])
		assert a.code == ok, a.reason
		code, why := solve(a.id)
		assert code == flowsheet_error && why == 'flowsheet: cooler: ${want}', why
		r := report_of(a.id)
		assert r.contains('"kind": "unit_failed",') && r.contains('"unit": "cooler",\n    "reason": '), r
		free(a.id)
	}
	// Its warnings are its unit's.
	a := load(cooler('type = "python"\nclass = "c"\nparameters = { T = "230 K" }'), v_unit,
		['c'], [i64(7)])
	code, why := solve(a.id)
	assert code == ok, why
	assert report_of(a.id).contains('"warnings": [\n        "one",\n        "two"\n      ]')
	free(a.id)
	// Text to the last byte of its room is cut there: its last byte becomes
	// the NUL, and nothing past the room is read.
	b := load(cooler('type = "python"\nclass = "c"\nparameters = { T = "230 K" }'), v_unit,
		['c'], [i64(9)])
	code2, why2 := solve(b.id)
	assert code2 == ok, why2
	assert report_of(b.id).contains('"warnings": [\n        "${'a'.repeat(unit_text - 1)}"\n      ]')
	free(b.id)
}

fn test_a_study_over_a_python_unit_runs_on_workers() {
	table := '\n[study.cold]\nvary = [{ key = "unit.cooler.KEY", from = "220 K", to = "240 K", points = 9 }]\nreport = { cold = "cold.T", duty = "cooler.duty", gas = "gas.F" }\n'
	heater := flowsheet.load_text(cooler('type = "heater"\noutlet_T = "230 K"') +
		table.replace('KEY', 'outlet_T'))!
	want := study.run(heater, heater.studies[0]).report('p.toml', []).json().replace('unit.cooler.outlet_T',
		'unit.cooler.parameters.T')
	a := load(cooler('type = "python"\nclass = "by_t"\nparameters = { T = "230 K" }') +
		table.replace('KEY', 'parameters.T'), v_unit, ['by_t'], [i64(1)])
	assert a.code == ok, a.reason
	for workers in [1, 4] {
		mut needed := i32(0)
		mut out := []u8{len: 1 << 20}
		mut reason := []u8{len: 4096}
		code := reflux_flowsheet_study(a.id, unsafe { nil }, unsafe { nil }, i32(workers),
			&char(out.data), i32(out.len), &needed, &char(reason.data), 4096)
		assert code == ok, c_string(reason)
		assert c_string(out) == want, '${workers} workers'
	}
	free(a.id)
}

fn test_a_loads_classes_are_checked() {
	text := cooler('type = "python"\nclass = "by_t"\nparameters = { T = "230 K" }')
	for classes, want in {
		'none':       'unit_fn is NULL, with 1 classes'
		'NULL names': 'classes is NULL'
		'NULL ctx':   'contexts is NULL'
		'empty':      'classes[0] is empty'
		'twice':      'classes[1], by_t, is registered twice'
		'not UTF-8':  "classes[0] isn't UTF-8"
		'negative':   'classes has -1 entries'
	} {
		junk := [u8(0xff), 0]
		names := match classes {
			'empty' { [cs('')] }
			'twice' { [cs('by_t'), cs('by_t')] }
			'not UTF-8' { [&char(junk.data)] }
			else { [cs('by_t')] }
		}
		contexts := [i64(1), 1]
		mut id := i64(0)
		mut needed := i32(0)
		mut reason := []u8{len: 4096}
		f := if classes == 'none' { UnitFn(unsafe { nil }) } else { v_unit }
		n := match classes {
			'twice' { i32(2) }
			'negative' { -1 }
			else { 1 }
		}
		code := reflux_flowsheet_load(0, cs(text), cs(flowsheets), unsafe { nil }, f, if classes == 'NULL names' {
			unsafe { &&char(nil) }
		} else {
			unsafe { &&char(names.data) }
		}, if classes == 'NULL ctx' { unsafe { &i64(nil) } } else { contexts.data }, n,
			&id, unsafe { nil }, 0, &needed, &char(reason.data), 4096)
		assert code == bad_argument && c_string(reason) == want, classes
	}
	// No callback: the command line's refusal.
	a := load(text, unsafe { nil }, [], [])
	assert a.code == flowsheet_error
	assert a.reason == "flowsheet: line 28: unit.cooler.type: a python unit's class is Python's: reflux's Python package loads such a file, with the class registered, and the command line can't", a.reason
	// A class it doesn't register.
	b := load(text, v_unit, ['by_duty'], [i64(2)])
	assert b.code == flowsheet_error
	assert b.reason == 'flowsheet: line 29: unit.cooler.class: no class by_t is registered: by_duty is', b.reason
}

// threaded is a flowsheet's reports, loaded on this thread and solved cold
// then warm, with the cooler at t: a python unit's for python, else the
// heater's.
fn threaded(t f64, python bool) []string {
	text := if python {
		cooler('type = "python"\nclass = "by_t"\nparameters = { T = "${t} K" }')
	} else {
		cooler('type = "heater"\noutlet_T = "${t} K"')
	}
	a := load(text, v_unit, ['by_t'], [i64(1)])
	assert a.code == ok, a.reason
	mut out := []string{}
	for warm in [i32(0), 1] {
		mut reason := []u8{len: 4096}
		assert reflux_flowsheet_solve(a.id, warm, &char(reason.data), 4096) == ok, c_string(reason)
		out << report_of(a.id)
	}
	free(a.id)
	return out
}

fn test_eight_threads_solve_their_own_flowsheets() {
	// Criterion 10 in V: 8 threads, each loading and solving its own
	// flowsheet three times, half of them with a python unit, get the serial
	// answers bit for bit.
	temperatures := []f64{len: 8, init: 220.0 + 2.5 * f64(index)}
	serial := temperatures.map(threaded(it, int(it) % 2 == 0))
	mut threads := []thread [][]string{}
	for t in temperatures {
		threads << spawn fn (t f64) [][]string {
			return [threaded(t, int(t) % 2 == 0), threaded(t, int(t) % 2 == 0),
				threaded(t, int(t) % 2 == 0)]
		}(t)
	}
	got := threads.wait()
	for k, rounds in got {
		for r in rounds {
			assert r == serial[k], '${temperatures[k]} K'
		}
	}
	assert serial.any(it[0].contains(as_python)) && serial.any(it[0].contains(as_heater))
}

// v_jacobian is a reflux_jacobian_fn for heater_mode's work, or a mistake by its context:
// 1 and 2 are right, 3 fails saying why, 4 says nothing, 5 writes nothing, and 6 has T's
// row a tenth too large.
fn v_jacobian(context i64, _ &char, nc i32, n_in i32, inlets &f64, n_params i32, names &&char, params &f64, n_out i32, outlets &f64, specs &i32, duty f64, jacobian &f64, text &char, text_len i32) i32 {
	n := int(nc)
	rows, w := int(n_out) * (n + 2) + 1, int(n_in) * (n + 3) + int(n_params)
	if context == 3 {
		say(text, text_len, 'ValueError: no slopes')
		return 1
	}
	if context == 4 {
		return 9
	}
	if context == 5 {
		return 0
	}
	if context == 10 {
		return halves_jacobian(n, w, inlets, n_params, names, params, n_out, outlets, duty, jacobian)
	}
	assert math.is_nan(duty) && n_out == 1
	unsafe {
		assert outlets[n] == if specs[0] == flash_ph {
			inlets[n + 2]
		} else {
			param(n_params, names, params, 'T')
		}
		for q in 0 .. (rows - 1) * w {
			assert math.is_nan(jacobian[q])
			jacobian[q] = 0.0
		}
		mut flow := 0.0
		for i in 0 .. n {
			assert outlets[i] == inlets[i]
			flow += inlets[i]
			jacobian[i * w + i] = 1.0
		}
		if specs[0] == flash_ph {
			// P the inlet's, H its H and Q over the flow.
			jacobian[n * w + n + 1] = 1.0
			jacobian[(n + 1) * w + n + 2] = 1.0
			jacobian[(n + 1) * w + w - 1] = 1.0 / flow
			for i in 0 .. n {
				jacobian[(n + 1) * w + i] = -param(n_params, names, params, 'Q') / (flow * flow)
			}
		} else {
			jacobian[n * w + w - 1] = if context == 6 { 1.1 } else { 1.0 }
			jacobian[(n + 1) * w + n + 1] = 1.0
		}
	}
	return 0
}

// halves_jacobian is the heater's with two outlets, and a duty of its own.
fn halves_jacobian(n int, w int, inlets &f64, n_params i32, names &&char, params &f64, n_out i32, outlets &f64, duty f64, jacobian &f64) i32 {
	q := param(n_params, names, params, 'Q')
	if n_out != 2 || duty != q {
		return 1
	}
	unsafe {
		mut flow := 0.0
		for i in 0 .. n {
			flow += inlets[i]
		}
		for x in 0 .. (2 * (n + 2) + 1) * w {
			jacobian[x] = 0.0
		}
		for k in 0 .. 2 {
			at := k * (n + 2)
			if outlets[at + n] != inlets[n + 2] {
				return 1
			}
			for i in 0 .. n {
				jacobian[(at + i) * w + i] = 0.5
				jacobian[(at + n + 1) * w + i] = -q / (flow * flow)
			}
			jacobian[(at + n) * w + n + 1] = 1.0
			jacobian[(at + n + 1) * w + n + 2] = 1.0
			jacobian[(at + n + 1) * w + w - 1] = 1.0 / flow
		}
		jacobian[2 * (n + 2) * w + w - 1] = 1.0
	}
	return 0
}

// v_wrong is v_jacobian's mistake whatever its context.
fn v_wrong(_ i64, unit &char, nc i32, n_in i32, inlets &f64, n_params i32, names &&char, params &f64, n_out i32, outlets &f64, specs &i32, duty f64, jacobian &f64, text &char, text_len i32) i32 {
	return v_jacobian(6, unit, nc, n_in, inlets, n_params, names, params, n_out, outlets, specs,
		duty, jacobian, text, text_len)
}

// slopes are a flowsheet's derivatives through the C API, or its code and reason.
fn slopes(id i64, outputs []string, keys []string, workers int) (i32, string) {
	mut out := []u8{len: 1 << 18}
	mut needed := i32(0)
	mut reason := []u8{len: 4096}
	of, by := outputs.map(cs(it)), keys.map(cs(it))
	code := reflux_flowsheet_derivatives(id, unsafe { &&char(of.data) }, i32(of.len),
		unsafe { &&char(by.data) }, i32(by.len), i32(workers), &char(out.data), i32(out.len),
		&needed, &char(reason.data), 4096)
	return code, if code == ok { c_string(out) } else { c_string(reason) }
}

fn give_jacobians(id i64, f JacobianFn, classes []string) (i32, string) {
	mut reason := []u8{len: 4096}
	ptrs := classes.map(cs(it))
	code := reflux_flowsheet_jacobians(id, f, unsafe { &&char(ptrs.data) }, i32(classes.len),
		&char(reason.data), 4096)
	return code, c_string(reason)
}

const some_outputs = ['gas.F', 'cold.T', 'cooler.duty', 'gas.n[methane]']

fn test_derivatives_through_a_units_own_are_the_heaters() {
	for heater, python in {
		'type = "heater"\noutlet_T = "230 K"': 'type = "python"\nclass = "by_t"\nparameters = { T = "230 K" }'
		'type = "heater"\nduty = "-1.5 MW"':   'type = "python"\nclass = "by_duty"\nparameters = { Q = "-1.5 MW" }'
	} {
		key := if heater.contains('duty') { ['duty', 'Q'] } else { ['outlet_T', 'T'] }
		h := load(cooler(heater), unsafe { nil }, [], [])
		p := load(cooler(python), v_unit, ['by_t', 'by_duty'], [i64(1), 2])
		assert h.code == ok && p.code == ok, h.reason + p.reason
		// Nothing is asked before a solve.
		code0, why0 := slopes(p.id, some_outputs, ['feed.feed.T'], 1)
		assert code0 == bad_argument && why0 == 'flowsheet ${p.id} has no solution: solve it first'
		for id in [h.id, p.id] {
			code, why := solve(id)
			assert code == ok, why
		}
		keys := ['feed.feed.T', 'feed.feed.flow', 'feed.feed.P']
		c1, built_in := slopes(h.id, some_outputs, [...keys, 'unit.cooler.${key[0]}'], 1)
		// Without its own it's differenced alone, and says so.
		c2, plain := slopes(p.id, some_outputs, [...keys, 'unit.cooler.parameters.${key[1]}'], 1)
		c3, _ := give_jacobians(p.id, v_jacobian, ['by_duty', 'by_t'])
		c4, own := slopes(p.id, some_outputs, [...keys, 'unit.cooler.parameters.${key[1]}'], 2)
		assert [c1, c2, c3, c4] == [ok, ok, ok, ok], '${built_in} ${plain} ${own}'
		a := json2.decode[study.SlopesReport](built_in)!
		b := json2.decode[study.SlopesReport](plain)!
		c := json2.decode[study.SlopesReport](own)!
		assert a.outputs == c.outputs && a.outputs.map(it.unit) == ['mol/s', 'K', 'W', 'mol/s']
		assert c.inputs.map(it.unit) == a.inputs.map(it.unit)
		assert c.inputs.last().key == 'unit.cooler.parameters.${key[1]}'
		// A duty that a heater's own says doesn't move is, from the balance, what two
		// enthalpies of 1e6 W leave.
		floors := [1e-6, 1e-6, 1.0, 1e-6]
		mut worst := 0.0
		for i, row in a.derivatives {
			for j, d in row {
				x, y := d.value or { panic('none') }, c.derivatives[i][j].value or { panic('none') }
				worst = math.max(worst, math.abs(x - y) / math.max(math.abs(x), floors[i]))
				assert d.source == 'exact' && c.derivatives[i][j].source == 'exact'
			}
		}
		println('${key[1]}: ${worst:.2e}')
		assert worst <= 1e-9
		assert b.derivatives.any(it.any(it.source == 'differences'))
		// None again: as it was.
		c5, _ := give_jacobians(p.id, unsafe { nil }, [])
		c6, again := slopes(p.id, some_outputs, [...keys, 'unit.cooler.parameters.${key[1]}'], 1)
		assert c5 == ok && c6 == ok && again == plain
		free(h.id)
		free(p.id)
	}
}

// Of two classes each has its own context, a unit of two outlets and a duty is given
// both back, and another jacobian given in one's place is checked in its turn.
fn test_each_class_has_its_own_jacobian() {
	text := reference.all_before('[unit.') + '[unit.halves]
type = "python"
class = "halves"
parameters = { Q = "-0.4 MW" }
in = "feed"
out = ["one", "two"]

[unit.warm]
type = "python"
class = "by_t"
parameters = { T = "290 K" }
in = "one"
out = "warm"
'
	a := load(text.replace('format = 1', 'format = 10'), v_unit, ['by_t', 'halves'], [
		i64(1),
		10,
	])
	assert a.code == ok, a.reason
	code, why := solve(a.id)
	assert code == ok, why
	outputs, keys := ['two.F', 'two.h*two.F', 'halves.duty', 'warm.T', 'warm.duty'], [
		'unit.halves.parameters.Q',
		'feed.feed.flow',
		'unit.warm.parameters.T',
	]
	c1, plain := slopes(a.id, outputs, keys, 1)
	c2, _ := give_jacobians(a.id, v_jacobian, ['by_t', 'halves'])
	c3, own := slopes(a.id, outputs, keys, 1)
	assert [c1, c2, c3] == [ok, ok, ok], '${plain} ${own}'
	x, y := json2.decode[study.SlopesReport](plain)!, json2.decode[study.SlopesReport](own)!
	for i, row in y.derivatives {
		for j, d in row {
			assert d.source == 'exact', '${outputs[i]} by ${keys[j]}: ${d}'
			value, other := d.value or { panic('none') }, x.derivatives[i][j].value or { panic('none') }
			size := math.max(math.abs(value), if i in [1, 4] { 1.0 } else { 1e-3 })
			assert math.abs(value - other) <= 1e-5 * size, '${outputs[i]} by ${keys[j]}: ${value} ${other}'
		}
	}
	// Half its duty goes with each half, and all of it is said.
	assert math.abs((y.derivatives[1][0].value or { 0.0 }) - 0.5) <= 1e-9
	assert y.derivatives[2][0].value or { 0.0 } == 1.0
	// The one that's right has been passed: another's isn't.
	c4, _ := give_jacobians(a.id, v_wrong, ['by_t'])
	_, said := slopes(a.id, outputs, keys, 1)
	assert c4 == ok && said.contains("its jacobian isn't its calculate's"), said
	free(a.id)
}

fn test_a_jacobian_that_goes_wrong_is_the_units_failure() {
	by_t := cooler('type = "python"\nclass = "by_t"\nparameters = { T = "230 K" }')
	newton := by_t.replace('method = "wegstein"', 'method = "newton"').replace('format = 7',
		'format = 10')
	assert newton != by_t
	for context, why in {
		3: 'its jacobian failed: ValueError: no slopes'
		4: 'its jacobian failed: it returned 9, with no reason'
		5: "its jacobian gives no number for outlet out's flow of Methane by inlet in's flow of Methane"
		6: "its jacobian isn't its calculate's: it moves outlet out's enthalpy, F·H by "
	} {
		// Its calculate is right, whatever its jacobian is.
		a := load(newton, v_right, ['by_t'], [i64(context)])
		assert a.code == ok, a.reason
		give_jacobians(a.id, v_jacobian, ['by_t'])
		code, said := solve(a.id)
		assert code == flowsheet_error && said.contains(why), '${context}: ${said}'
		assert report_of(a.id).contains('"kind": "unit_failed"')
		// Without it, it solves.
		give_jacobians(a.id, unsafe { nil }, [])
		code2, said2 := solve(a.id)
		assert code2 == ok, said2
		free(a.id)
	}
	// What a call can get wrong.
	b := load(by_t, v_unit, ['by_t'], [i64(1)])
	c1, why1 := give_jacobians(b.id, v_jacobian, ['by_t', 'by_duty'])
	assert c1 == bad_argument
	assert why1 == 'classes[1], by_duty, was not registered when flowsheet ${b.id} was loaded'
	c2, why2 := give_jacobians(b.id, unsafe { nil }, ['by_t'])
	assert c2 == bad_argument && why2 == 'jacobian_fn is NULL, with 1 classes'
	solve(b.id)
	for outputs, bad in {
		'gas.F|nothing.T': 'output nothing.T: '
		'gas.F|1/':        'output 1/: '
	} {
		c3, why3 := slopes(b.id, outputs.split('|'), ['feed.feed.T'], 1)
		assert c3 == flowsheet_error && why3.contains(bad), why3
	}
	c4, why4 := slopes(b.id, ['gas.F'], ['unit.cooler.Q'], 1)
	assert c4 == flowsheet_error && why4.contains('cooler'), why4
	c5, why5 := slopes(b.id, ['gas.F'], [], 1)
	assert c5 == bad_argument && why5.contains('at least one input'), why5
	c9, why9 := slopes(b.id, [], ['feed.feed.T'], 1)
	assert c9 == bad_argument && why9.contains('of at least one output'), why9
	c6, why6 := slopes(b.id, ['gas.F'], ['feed.feed.T'], 0)
	assert c6 == bad_argument && why6 == 'workers is 0: 1 or more'
	// Set since the solution, it's another flowsheet's.
	keys, values := [cs('feed.feed.T')], [301.0]
	assert reflux_flowsheet_set(b.id, unsafe { &&char(keys.data) }, values.data, 1, unsafe { nil }, 0) == ok
	c7, why7 := slopes(b.id, ['gas.F'], ['feed.feed.T'], 1)
	assert c7 == bad_argument && why7.contains('were set since its last solution'), why7
	solve(b.id)
	c8, why8 := slopes(b.id, ['gas.F'], ['feed.feed.T'], 1)
	assert c8 == ok, why8
	free(b.id)
}

// v_right is a heater's calculate whatever its context.
fn v_right(_ i64, unit &char, nc i32, n_in i32, inlets &f64, n_params i32, names &&char, params &f64, n_out i32, outlets &f64, specs &i32, duty &f64, text &char, text_len i32) i32 {
	return v_unit(1, unit, nc, n_in, inlets, n_params, names, params, n_out, outlets, specs,
		duty, text, text_len)
}
