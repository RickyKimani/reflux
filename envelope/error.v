module envelope

// EnvelopeError is why a critical point, an envelope, a saturation line or
// a binary diagram has no answer: what was asked and the reason.
pub struct EnvelopeError {
	Error
pub:
	what   string // 'critical point', 'envelope', 'saturation', 'binary diagram'
	reason string
}

// msg is what was asked and why it has no answer.
pub fn (e EnvelopeError) msg() string {
	return '${e.what}: ${e.reason}'
}

fn refuse(what string, reason string) IError {
	return EnvelopeError{
		what:   what
		reason: reason
	}
}
