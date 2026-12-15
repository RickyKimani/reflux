module study

import flowsheet

// Watching a study or an optimisation as it goes, and stopping it (M14's
// D14), for the service's worker. An interface, as numeric's are.

// Watcher hears each point of a study as it's done (solved, failed or not
// reached for a stop), once, from whichever worker had it, so it must be
// safe to call from several threads at once; and
// it's asked before each point, and before each pass of each point's solve,
// whether to stop. Once it says stop it must go on saying so. Its answers
// are the only thing a run reads from it: a study's points are the same
// bits watched or not.
pub interface Watcher {
mut:
	point(p Point)
	stop() bool
}

// Unwatched is no watcher.
pub struct Unwatched {}

// point hears nothing.
pub fn (mut u Unwatched) point(_ Point) {}

// stop is never.
pub fn (mut u Unwatched) stop() bool {
	return false
}

// watched solves a point's file, from its neighbour or cold, stopping
// when w says so.
fn watched(l flowsheet.Loaded, warm bool, from flowsheet.Start, mut w Watcher) !flowsheet.Solution {
	mut by := flowsheet.stopping(mut w)
	if warm {
		return l.solve_from_watched(from, mut by)
	}
	return l.solve_watched(mut by)
}

// was_cancelled is whether a solve's failure is its watcher's stop.
fn was_cancelled(err IError) bool {
	return err is flowsheet.FlowsheetError && err.kind == .cancelled
}
