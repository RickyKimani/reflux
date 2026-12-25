module flowsheet

import math

// Watching a solve as it goes, and stopping it (M14's D14): M4's carried
// callback for --trace as it happens, and the service's progress and cancel.
// A Watcher is an interface, as numeric's are: V never frees a closure.

// Watcher hears a solve as it goes, and may stop it. The solve reads
// nothing from it but stop(), so its answer is the same bits watched or
// not. A study's workers each solve on their own thread: a watcher given to
// more than one solve at once must be safe for that.
pub interface Watcher {
	// began is a block with tears or specs starting.
mut:
	began(b Began)
	// passed is one of its evaluations: a pass of its tears, an evaluation
	// of its specs, or both at once (Broyden on tears and specs together).
	passed(p Pass)
	// ended is the block done, converged or not.
	ended(block int)
	// stop is asked before every pass of every block: true stops the solve,
	// a FlowsheetError of kind .cancelled.
	stop() bool
}

// Began is a block with tears or specs, as it starts: its place in the
// plan, its units, its tears and its specs, by name.
pub struct Began {
pub:
	block int
	units []string
	tears []string
	specs []string
}

// Pass is one evaluation of a block: number counts them from 1, tears has
// each tear's largest change as a fraction of its scale (TearHistory's
// row), and specs each spec's residual (spec_residuals'); either may be
// empty, where the evaluation was of the other alone.
pub struct Pass {
pub:
	block  int
	number int
	tears  []f64
	specs  []f64
}

// Unwatched is no watcher: a solve with nobody following it.
pub struct Unwatched {}

// began hears nothing.
pub fn (mut u Unwatched) began(_ Began) {}

// passed hears nothing.
pub fn (mut u Unwatched) passed(_ Pass) {}

// ended hears nothing.
pub fn (mut u Unwatched) ended(_ int) {}

// stop is never.
pub fn (mut u Unwatched) stop() bool {
	return false
}

// Stops is what a study asks, for the solve of each of its points: only
// whether to stop.
pub interface Stops {
mut:
	stop() bool
}

// Stopping is a Watcher over a Stops alone.
pub struct Stopping {
mut:
	by Stops
}

// stopping watches a solve only to stop it when by says so.
pub fn stopping(mut by Stops) Stopping {
	return Stopping{
		by: by
	}
}

// began hears nothing: a Stopping only stops.
pub fn (mut w Stopping) began(_ Began) {}

// passed hears nothing: a Stopping only stops.
pub fn (mut w Stopping) passed(_ Pass) {}

// ended hears nothing: a Stopping only stops.
pub fn (mut w Stopping) ended(_ int) {}

// stop is what its Stops says.
pub fn (mut w Stopping) stop() bool {
	return w.by.stop()
}

// Lines takes text a line at a time: the command line's console.
pub interface Lines {
mut:
	line(s string)
}

// Tracing is --trace as it happens (M4's carried callback, M14's D14):
// each block's passes printed as they're made, in Report.trace's layout. A
// block of tears alone, or of specs alone, prints as trace() does; one with
// both has a column for each tear, then each spec, and a row's other
// columns left blank.
pub struct Tracing {
mut:
	to     Lines
	widths []int
	tears  int
	any    bool
	rows   int
}

// tracing prints a solve's passes to to as they're made.
pub fn tracing(mut to Lines) Tracing {
	return Tracing{
		to: to
	}
}

// began prints its part of the trace.
pub fn (mut t Tracing) began(b Began) {
	t.any = true
	t.rows = 0
	t.tears = b.tears.len
	names := arrays_concat(b.tears, b.specs)
	t.widths = names.map(math.max(10, it.runes().len))
	mut head := ''
	if b.specs.len == 0 {
		t.to.line('The loop of ${b.units.join(', ')}, torn at ${b.tears.join(', ')}:')
		head = '  ${'pass':6}'
	} else if b.tears.len == 0 {
		t.to.line('The specs ${b.specs.join(', ')}, with ${b.units.join(', ')}:')
		head = '  ${'try':6}'
	} else {
		t.to.line('The loop of ${b.units.join(', ')}, torn at ${b.tears.join(', ')}, with the specs ${b.specs.join(', ')}:')
		head = '  ${'pass':6}'
	}
	for i, name in names {
		head += '  ${pad_left(name, t.widths[i])}'
	}
	t.to.line(head)
}

// passed prints its part of the trace.
pub fn (mut t Tracing) passed(p Pass) {
	t.rows++
	mut line := '  ${p.number:6}'
	for i in 0 .. t.widths.len {
		group, k := if i < t.tears { p.tears, i } else { p.specs, i - t.tears }
		cell := if group.len == 0 { '' } else { scientific(group[k] or { math.nan() }, 3) }
		line += '  ${pad_left(cell, t.widths[i])}'
	}
	t.to.line(line.trim_right(' '))
}

// ended prints its part of the trace.
pub fn (mut t Tracing) ended(_ int) {
	if t.rows == 0 {
		t.to.line('  (no pass finished)')
	}
}

// stop is never: --trace only watches.
pub fn (mut t Tracing) stop() bool {
	return false
}

// finish says so where nothing was iterated, as trace() does.
pub fn (mut t Tracing) finish() {
	if !t.any {
		t.to.line('No loops, so nothing was iterated.')
	}
}

fn arrays_concat(a []string, b []string) []string {
	mut out := a.clone()
	out << b
	return out
}
