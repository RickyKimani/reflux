// Module eos holds M12's equations of state beyond the cubics:
// Lee–Kesler–Plöcker (a phase model, D5), Wertheim's association (D4), CPA
// (D8) and PC-SAFT (D7). It's imported by nothing until bundle E (D2), so a
// change here reaches only its own tests.
module eos

// ModelError is a model's refusal of a state or a parameter, with why:
// below Lee and Kesler's tables, say, or a kᵢⱼ that isn't finite at T.
// Every failure here is typed, as everywhere in reflux: the C API can't
// catch a panic.
pub struct ModelError {
	Error
pub:
	model  string
	reason string
}

// msg says which model refused, and why.
pub fn (e ModelError) msg() string {
	return '${e.model}: ${e.reason}'
}

fn refuse(model string, reason string) IError {
	return ModelError{
		model:  model
		reason: reason
	}
}
