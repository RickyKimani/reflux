module probe

// M10b step 0's probe for Python units: a V shared library calls a C function
// pointer that Python gave it (a ctypes callback), on the calling thread and
// on threads V spawns, while the collector runs, and the callback calls back
// into the library. Built like the C API's library, with capi's own thread
// registration (capi/gc_threads.h) and -DCAPI_LIBRARY:
//
//     v -cc gcc -shared -cflags -DCAPI_LIBRARY -o probe spike/python_units/probe
//     uv run --no-project --with numpy python spike/python_units/probe.py probe.dll
//
// Nothing here is the C API's: step 7 builds the Python unit on what this
// shows.

#flag -I @VMODROOT/capi
#flag -I @VEXEROOT/thirdparty/libgc/include
#include "gc_threads.h"

fn C.capi_gc_enter() int
fn C.capi_gc_leave(registered int)

// Callback is what Python gives: it fills out with f(x) and returns 0, or
// non-zero for a failure.
type Callback = fn (ctx voidptr, x f64, out &f64) int

struct Job {
	cb  Callback @[required]
	ctx voidptr
	x   f64
	i   i64
}

// run calls the callback once. It allocates around the call, and every
// sixteenth job collects in full, so that collections run while other
// threads are inside Python, holding or waiting for the GIL: on Linux the
// collector stops each thread it knows by a signal, there in the middle of
// Python's own code.
fn (j Job) run() (f64, int) {
	mut out := 0.0
	mut junk := []string{}
	for i in 0 .. 200 {
		junk << 'x${i}'.repeat(10)
	}
	if j.i % 16 == 0 {
		gc_collect()
	}
	code := j.cb(j.ctx, j.x, &out)
	for i in 0 .. 50 {
		junk << 'y${i}'.repeat(10)
	}
	if junk.len != 250 {
		return 0.0, -1
	}
	return out, code
}

// probe_square is what a callback calls back into: x².
@[export: 'probe_square']
pub fn probe_square(x f64, out &f64) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	unsafe {
		*out = x * x
	}
	return 0
}

// probe_collections is how many collections the collector has made, so the
// runner can show that they happened during its calls.
@[export: 'probe_collections']
pub fn probe_collections(out &i64) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	unsafe {
		*out = i64(C.GC_get_gc_no())
	}
	return 0
}

// GC_word: 64 bits on 64-bit Windows and Linux alike.
fn C.GC_get_gc_no() u64

// probe_map calls cb for each of xs, on the calling thread (threads == 0)
// or spread over that many V threads, and writes each result and code.
@[export: 'probe_map']
pub fn probe_map(cb voidptr, ctx voidptr, xs &f64, n i64, threads i32, out &f64, codes &i32) i32 {
	r := C.capi_gc_enter()
	defer {
		C.capi_gc_leave(r)
	}
	f := unsafe { Callback(cb) }
	if threads <= 0 {
		for i in 0 .. n {
			j := Job{f, ctx, unsafe { xs[i] }, i}
			v, c := j.run()
			unsafe {
				out[i] = v
				codes[i] = i32(c)
			}
		}
		return 0
	}
	mut handles := []thread []Result{}
	for t in 0 .. threads {
		handles << spawn worker(f, ctx, xs, n, t, threads)
	}
	for h in handles {
		for res in h.wait() {
			unsafe {
				out[res.i] = res.v
				codes[res.i] = i32(res.code)
			}
		}
	}
	return 0
}

struct Result {
	i    i64
	v    f64
	code int
}

fn worker(f Callback, ctx voidptr, xs &f64, n i64, t int, threads int) []Result {
	mut res := []Result{}
	for i := i64(t); i < n; i += threads {
		j := Job{f, ctx, unsafe { xs[i] }, i}
		v, c := j.run()
		res << Result{i, v, c}
	}
	return res
}
