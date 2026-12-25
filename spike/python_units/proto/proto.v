@[has_globals]
module proto

// M10b step 0's prototype handle: a flowsheet loaded from text and kept by
// id, solved cold or warm, its report as JSON or its streams as arrays, an
// input changed by key, a file's study run, and a `python` unit calling a
// C callback. Enough to measure what a solve costs from Python, and what a
// unit written in Python costs, before step 1 designs the real thing. Built
// like the C API's library:
//
//     v -cc gcc -prod -shared -cflags -DCAPI_LIBRARY -cflags -ffp-contract=off -o proto spike/python_units/proto
//
// Nothing here is the C API's: no error is typed, one callback serves every
// `python` unit, and a handle has no lock of its own.
import columns
import flash
import flowsheet
import math
import numeric
import reactors
import study
import sync
import thermo

#flag -I @VMODROOT/capi
#flag -I @VEXEROOT/thirdparty/libgc/include
#include "gc_threads.h"

fn C.capi_gc_enter() int
fn C.capi_gc_leave(registered int)

// Handle is a loaded flowsheet with its last two solutions, and the values
// of the input last set at each, for a study's predictor.
struct Handle {
mut:
	loaded   flowsheet.Loaded
	last     ?flowsheet.Solution
	before   ?flowsheet.Solution
	x        []f64
	last_x   []f64
	before_x []f64
	failure  string // the last solve's report, if it failed: JSON
}

struct Registry {
mut:
	mu    &sync.Mutex = sync.new_mutex()
	next  i64
	items map[i64]&Handle
}

__global registry = Registry{}

// UnitCallback is what Python gives for its unit (D8's shape, roughly): each
// inlet's flows, T, P and H in a row of nc + 3; it writes the outlet's flows,
// T and P, nc + 2, and a duty, left NaN to take the energy balance's.
type UnitCallback = fn (ctx voidptr, nc i64, n_in i64, inlets &f64, outlet &f64, duty &f64) int

struct Callback {
	f   voidptr
	ctx voidptr
}

__global unit_callback = Callback{}

// outlet_mode is how a `python` unit's outlet is flashed
// (proto_normalise_first): 0 on its flows, as flowsheet.feed_tp does; 1 on
// them normalised; 2 on its inlet's composition where its flows are the
// inlet's, bit for bit, as a heater flashes, else as 1.
__global outlet_mode = 0

// PyUnit is a `python` unit: one inlet, one outlet, its work the callback's.
struct PyUnit {
pub:
	name  string
	class string
}

fn (u PyUnit) inlet_ports() []string {
	return ['in']
}

fn (u PyUnit) outlet_ports() []string {
	return ['out']
}

fn (u PyUnit) energy_ports() []string {
	return ['duty']
}

fn (u PyUnit) calculate(fl thermo.Fluid, inlets []flowsheet.Stream) !flowsheet.Outcome {
	nc := fl.model.components().len
	if inlets.len != 1 {
		return error('${u.name}: one inlet, not ${inlets.len}')
	}
	mut rows := []f64{cap: (nc + 3) * inlets.len}
	for s in inlets {
		rows << s.flows
		rows << [s.t, s.p, s.h]
	}
	mut out := []f64{len: nc + 2, init: math.nan()}
	mut duty := math.nan()
	if unit_callback.f == unsafe { nil } {
		return error('${u.name}: no callback is registered')
	}
	f := unsafe { UnitCallback(unit_callback.f) }
	code := f(unit_callback.ctx, nc, inlets.len, rows.data, out.data, &duty)
	if code != 0 {
		return error('${u.name}: its callback failed with code ${code}')
	}
	inlet := inlets[0]
	flows := out[..nc].clone()
	outlet := match outlet_mode {
		0 {
			flowsheet.feed_tp(fl, flows, out[nc], out[nc + 1])!
		}
		else {
			total := numeric.sum(flows)
			z := if outlet_mode == 2 && flows == inlet.flows {
				inlet.result.z
			} else {
				flows.map(it / total)
			}
			outlet_tp(fl, flows, z, out[nc], out[nc + 1])!
		}
	}
	// With the inlet's flows, the heater's own form for its duty, so that the
	// two can be the same bits.
	rate := if !math.is_nan(duty) {
		duty
	} else if flows == inlet.flows {
		inlet.total() * (outlet.h - inlet.h)
	} else {
		outlet.total() * outlet.h - inlet.total() * inlet.h
	}
	return flowsheet.Outcome{
		outlets: [outlet]
		energy:  [flowsheet.EnergyStream{'duty', rate}]
	}
}

// outlet_tp is flowsheet.feed_tp with the flash given a composition z, and
// the stream made as flowsheet's of_flash makes it.
fn outlet_tp(fl thermo.Fluid, flows []f64, z []f64, t f64, p f64) !flowsheet.Stream {
	r := flash.pt(fl.model, t, p, z)!
	mut h, mut s, mut v := 0.0, 0.0, 0.0
	for phase in r.phases {
		pr := fl.props(phase.state)
		h += phase.fraction * pr.h
		s += phase.fraction * pr.s
		v += phase.fraction * phase.state.v
	}
	return flowsheet.Stream{
		flows:  flows.clone()
		t:      r.t
		p:      r.p
		beta:   r.beta
		h:      h
		s:      s
		v:      v
		result: r
	}
}

fn make_python(mut s flowsheet.Section) !flowsheet.Unit {
	return PyUnit{
		name:  s.name
		class: s.text('class')!
	}
}

fn makers() map[string]flowsheet.Maker {
	mut m := reactors.makers()
	for kind, maker in columns.makers() {
		m[kind] = maker
	}
	m['python'] = flowsheet.Maker(make_python)
	return m
}

fn write_text(buf &char, len i64, needed &i64, text string) i32 {
	if needed != unsafe { nil } {
		unsafe {
			*needed = i64(text.len + 1)
		}
	}
	if buf == unsafe { nil } || len <= i64(text.len) {
		return -3
	}
	unsafe {
		vmemcpy(buf, text.str, text.len)
		buf[text.len] = char(0)
	}
	return 0
}

fn get(id i64) !&Handle {
	registry.mu.lock()
	defer {
		registry.mu.unlock()
	}
	return registry.items[id] or { return error('no handle ${id}') }
}

// proto_load reads a flowsheet from text, its data paths relative to dir.
// It returns a handle, or -1 with the reason in ebuf.
@[export: 'proto_load']
pub fn proto_load(text &char, dir &char, ebuf &char, ebuf_len i64) i64 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	t := unsafe { cstring_to_vstring(text) }
	d := unsafe { cstring_to_vstring(dir) }
	l := flowsheet.load_text(t, dir: d, makers: makers()) or {
		write_text(ebuf, ebuf_len, unsafe { nil }, flowsheet.load_failure(err).json())
		return -1
	}
	registry.mu.lock()
	defer {
		registry.mu.unlock()
	}
	registry.next++
	registry.items[registry.next] = &Handle{
		loaded: l
	}
	return registry.next
}

// proto_free drops a handle.
@[export: 'proto_free']
pub fn proto_free(id i64) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	registry.mu.lock()
	defer {
		registry.mu.unlock()
	}
	registry.items.delete(id)
	return 0
}

// ratio is study's: this step over the last along the one input that moved.
fn ratio(a []f64, b []f64, c []f64) ?f64 {
	if a.len == 0 || a.len != b.len || b.len != c.len {
		return none
	}
	mut axis := -1
	for k in 0 .. a.len {
		if a[k] != b[k] || b[k] != c[k] {
			if axis >= 0 || a[k] == b[k] || b[k] == c[k] {
				return none
			}
			axis = k
		}
	}
	if axis < 0 {
		return none
	}
	q := (c[axis] - b[axis]) / (b[axis] - a[axis])
	return if q > 0 && math.is_finite(q) { q } else { none }
}

// proto_solve solves cold (warm == 0) or from the last solution, as a
// study's point does: 0 solved, 1 failed (proto_report has why), -2 no
// handle.
@[export: 'proto_solve']
pub fn proto_solve(id i64, warm i32) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	mut h := get(id) or { return -2 }
	mut sol := flowsheet.Solution{}
	last := h.last
	if warm == 0 {
		// A cold solve starts a chunk, as a study's does: nothing before it.
		h.last = none
	}
	if warm != 0 && last != none {
		mut q := 1.0
		mut a := ?flowsheet.Solution(none)
		if s := h.before {
			if k := ratio(h.before_x, h.last_x, h.x) {
				a, q = s, k
			}
		}
		sol = h.loaded.solve_from(flowsheet.Start{
			last:   last
			before: a
			ratio:  q
		}) or {
			h.failure = h.loaded.failure(err).json()
			h.last, h.before = none, none
			return 1
		}
	} else {
		sol = h.loaded.solve() or {
			h.failure = h.loaded.failure(err).json()
			h.last, h.before = none, none
			return 1
		}
	}
	h.before, h.before_x = h.last, h.last_x.clone()
	h.last, h.last_x = sol, h.x.clone()
	h.failure = ''
	return 0
}

// proto_report writes the last solve's report, report format 6's JSON.
@[export: 'proto_report']
pub fn proto_report(id i64, buf &char, len i64, needed &i64) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	h := get(id) or { return -2 }
	if h.failure != '' {
		return write_text(buf, len, needed, h.failure)
	}
	sol := h.last or { return -4 }
	return write_text(buf, len, needed, h.loaded.report(sol).json())
}

// proto_streams writes each stream of the last solution as a row: T, P, F,
// H, S, V, β, then each component's flow; streams in the solution's order.
@[export: 'proto_streams']
pub fn proto_streams(id i64, out &f64, cap i64, needed &i64) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	h := get(id) or { return -2 }
	sol := h.last or { return -4 }
	nc := h.loaded.names.len
	row := 7 + nc
	n := i64(sol.streams.len * row)
	unsafe {
		*needed = n
	}
	if cap < n {
		return -3
	}
	mut k := 0
	for _, s in sol.streams {
		unsafe {
			out[k] = s.t
			out[k + 1] = s.p
			out[k + 2] = s.total()
			out[k + 3] = s.h
			out[k + 4] = s.s
			out[k + 5] = s.v
			out[k + 6] = s.beta
			for i in 0 .. nc {
				out[k + 7 + i] = s.flows[i]
			}
		}
		k += row
	}
	return 0
}

// proto_set changes one input by key (M8's D4), keeping the last solutions
// to start the next solve from: 0, or -1 with the reason in ebuf.
@[export: 'proto_set']
pub fn proto_set(id i64, key &char, value f64, ebuf &char, ebuf_len i64) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	mut h := get(id) or { return -2 }
	k := unsafe { cstring_to_vstring(key) }
	input := h.loaded.input(k) or {
		write_text(ebuf, ebuf_len, unsafe { nil }, err.msg())
		return -1
	}
	h.loaded = h.loaded.with([input], [value]) or {
		write_text(ebuf, ebuf_len, unsafe { nil }, err.msg())
		return -1
	}
	h.x = [value]
	return 0
}

// proto_study runs the file's study by name on workers threads, and writes
// each point's outputs (point-major) and status (0 solved, 1 no value, 2
// failed); its passes in all go in passes.
@[export: 'proto_study']
pub fn proto_study(id i64, name &char, workers i32, out &f64, cap i64, statuses &i32, passes &i64) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	h := get(id) or { return -2 }
	n := unsafe { cstring_to_vstring(name) }
	for plan in h.loaded.studies {
		if plan.name != n {
			continue
		}
		res := study.run(h.loaded, plan, workers: int(workers))
		no := plan.outputs.len
		if cap < i64(res.points.len * no) {
			return -3
		}
		mut total := i64(0)
		for i, p in res.points {
			unsafe {
				statuses[i] = i32(int(p.status))
				for k in 0 .. no {
					out[i * no + k] = p.outputs[k]
				}
			}
			total += p.passes
		}
		unsafe {
			*passes = total
		}
		return 0
	}
	return -1
}

// proto_unit_callback registers the callback every `python` unit calls.
@[export: 'proto_unit_callback']
pub fn proto_unit_callback(f voidptr, ctx voidptr) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	unit_callback = Callback{f, ctx}
	return 0
}

// proto_heater_cb is a callback written in V, doing the reference
// flowsheet's cooler's work (230 K, no drop): registered by its address, it
// measures a `python` unit's path without Python.
@[export: 'proto_heater_cb']
pub fn proto_heater_cb(ctx voidptr, nc i64, n_in i64, inlets &f64, outlet &f64, duty &f64) int {
	unsafe {
		for i in 0 .. nc {
			outlet[i] = inlets[i]
		}
		outlet[nc] = 230.0
		outlet[nc + 1] = inlets[nc + 1]
	}
	return 0
}

// proto_normalise_first chooses how a `python` unit's outlet is flashed
// (outlet_mode).
@[export: 'proto_normalise_first']
pub fn proto_normalise_first(mode i32) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	outlet_mode = int(mode)
	return 0
}
