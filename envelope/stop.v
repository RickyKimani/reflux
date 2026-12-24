module envelope

// Stopping a trace (M14's D14): the service's cancel, asked at every point
// a trace keeps, which then ends there and its answer is refused as
// cancelled. An interface, as numeric's are.

// Stops says whether to stop; once it says so it must go on saying so.
pub interface Stops {
mut:
	stop() bool
}

// Unstopped never stops.
pub struct Unstopped {}

// stop is never.
pub fn (mut u Unstopped) stop() bool {
	return false
}

// is_cancelled is whether an error is a trace refused as cancelled.
pub fn is_cancelled(err IError) bool {
	return err is EnvelopeError && err.reason == 'cancelled'
}
