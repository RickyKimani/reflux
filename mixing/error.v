module mixing

// MixingError is a mixing rule's refusal of a state or a model, with why:
// an activity model the cubic doesn't match, or an α with no root. Every
// failure here is typed, as everywhere in reflux: the C API can't catch a
// panic.
pub struct MixingError {
	Error
pub:
	rule   string
	reason string
}

// msg says which rule refused, and why.
pub fn (e MixingError) msg() string {
	return '${e.rule}: ${e.reason}'
}

fn refuse(rule string, reason string) IError {
	return MixingError{
		rule:   rule
		reason: reason
	}
}
