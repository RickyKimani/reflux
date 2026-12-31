// Module hydraulics is what a flow loses to a pipe (M16's D13): the friction factor of
// one phase, and Beggs and Brill's gradient of two. It knows nothing of fluids'
// models: the numbers come in, in SI.
module hydraulics

import math

// laminar_limit is the Reynolds number a flow in a pipe is turbulent from. Turbulence
// there first outlives its own decay at 2040 ± 10: K. Avila, D. Moxey, A. de Lozar,
// M. Avila, D. Barkley and B. Hof, The Onset of Turbulence in Pipe Flow, Science 333,
// 192–196 (2011).
pub const laminar_limit = 2040.0

// friction_factor is Darcy's, four times Fanning's, for a Reynolds number and a pipe's
// roughness over its diameter: 64/Re in laminar flow, and Colebrook's past it. It jumps
// between them, as a pipe's does.
pub fn friction_factor(re f64, rough f64) f64 {
	return if re < laminar_limit { 64.0 / re } else { colebrook(re, rough) }
}

// colebrook solves C. F. Colebrook's equation (Journal of the Institution of Civil
// Engineers 11, 133–156, 1939),
//
//     1/√f = −2 log₁₀(ε/(3.7 D) + 2.51/(Re √f)),
//
// for x = 1/√f, by Newton from Haaland's formula. The equation in x is convex and
// rises, so Newton can't leave it.
pub fn colebrook(re f64, rough f64) f64 {
	mut x := -1.8 * math.log10(math.pow(rough / 3.7, 1.11) + 6.9 / re)
	for _ in 0 .. 20 {
		inside := rough / 3.7 + 2.51 * x / re
		step := (x + 2.0 * math.log10(inside)) / (1.0 + 2.0 / math.ln10 * 2.51 / re / inside)
		x -= step
		if math.abs(step) <= 1e-15 * x {
			break
		}
	}
	return 1.0 / (x * x)
}
