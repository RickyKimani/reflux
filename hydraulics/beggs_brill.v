module hydraulics

import math

// Two phases in a pipe at any slope, by D. H. Beggs and J. P. Brill, A Study of Two-Phase
// Flow in Inclined Pipes, Journal of Petroleum Technology 25(5), 607–617 (1973), with the
// flow patterns' edges as they were redrawn after it (Brill and Beggs, Two-Phase Flow in
// Pipes; `fluids` has them so too). The liquid runs slower than the gas and so fills more
// of the pipe than its share of the flow: how much more, and the friction it makes, are
// fits to air and water in pipes of 25 and 38 mm.

// gravity is the standard acceleration of free fall, m/s².
pub const gravity = 9.80665

// Pattern is how the two phases share the pipe.
pub enum Pattern {
	segregated   // the liquid along the bottom
	transition   // between that and the next
	intermittent // in slugs
	distributed  // in bubbles, or as a mist
}

// TwoPhase is a gas and a liquid flowing up a pipe, or along it or down it.
pub struct TwoPhase {
pub:
	liquid_speed     f64 // each phase's flow over the whole of the pipe's section, m/s
	gas_speed        f64
	liquid_density   f64 // kg/m³
	gas_density      f64
	liquid_viscosity f64 // Pa·s
	gas_viscosity    f64
	surface_tension  f64 // N/m
	pressure         f64 // Pa
	diameter         f64 // m
	rough            f64 // the pipe's roughness over its diameter
	rise             f64 // how far the pipe rises over its length: the sine of its slope
}

// TwoPhaseFlow is what Beggs and Brill make of it.
pub struct TwoPhaseFlow {
pub:
	pattern  Pattern
	holdup   f64 // the share of the pipe that's full of liquid
	reynolds f64 // the two as one, at the shares they flow in
	factor   f64 // the friction factor, Darcy's
	friction f64 // the pressure's fall by friction, Pa/m
	weight   f64 // and by the rise: below 0 going down
	// surge is the share of the whole fall that speeds the two up as they expand,
	// which is (friction + weight)/(1 − surge). At 1 nothing more goes through.
	surge f64
	// forced is whether the fit for the liquid's share left what a pipe can hold, none
	// to all of it, and was held there.
	forced bool
}

// Fit is one pattern's: its holdup level, a·λᵇ/Frᶜ, and what C is made of going up.
struct Fit {
	a f64
	b f64
	c f64
	d f64
	e f64
	f f64
	g f64
}

const level_fits = {
	Pattern.segregated: Fit{0.98, 0.4846, 0.0868, 0.011, -3.768, 3.539, -1.614}
	.intermittent:      Fit{0.845, 0.5351, 0.0173, 2.96, 0.305, -0.4473, 0.0978}
	.distributed:       Fit{1.065, 0.5824, 0.0609, 0.0, 0.0, 0.0, 0.0}
}

// pattern_of is the flow pattern at a liquid's share of the flow and a Froude number.
fn pattern_of(share f64, froude f64) Pattern {
	l1 := 316.0 * math.pow(share, 0.302)
	l2 := 0.0009252 * math.pow(share, -2.4684)
	l3 := 0.1 * math.pow(share, -1.4516)
	l4 := 0.5 * math.pow(share, -6.738)
	if (share < 0.01 && froude < l1) || (share >= 0.01 && froude < l2) {
		return .segregated
	}
	if share >= 0.01 && froude <= l3 {
		return .transition
	}
	if (share < 0.4 && froude <= l1 && share >= 0.01) || (share >= 0.4 && froude <= l4) {
		return .intermittent
	}
	return .distributed
}

// holdup_of is the liquid's share of the pipe in a pattern that isn't the transition.
fn (x TwoPhase) holdup_of(p Pattern, share f64, froude f64) f64 {
	k := level_fits[p] or { Fit{} }
	level := math.max(k.a * math.pow(share, k.b) * math.pow(froude, -k.c), share)
	if x.rise == 0.0 || (x.rise > 0.0 && p == .distributed) {
		return level
	}
	number := x.liquid_speed * math.pow(x.liquid_density / (gravity * x.surface_tension), 0.25)
	c := if x.rise > 0.0 {
		k.d * math.pow(share, k.e) * math.pow(number, k.f) * math.pow(froude, k.g)
	} else {
		4.70 * math.pow(share, -0.3692) * math.pow(number, 0.1244) * math.pow(froude, -0.5056)
	}
	s := math.sin(1.8 * math.asin(x.rise))
	return level * (1.0 + math.max(0.0, (1.0 - share) * math.log(c)) * (s - s * s * s / 3.0))
}

// flow is the two phases' pattern, holdup and pressure gradient.
pub fn (x TwoPhase) flow() TwoPhaseFlow {
	speed := x.liquid_speed + x.gas_speed
	share := x.liquid_speed / speed
	froude := speed * speed / (gravity * x.diameter)
	pattern := pattern_of(share, froude)
	fitted := if pattern == .transition {
		l2 := 0.0009252 * math.pow(share, -2.4684)
		l3 := 0.1 * math.pow(share, -1.4516)
		a := (l3 - froude) / (l3 - l2)
		a * x.holdup_of(.segregated, share, froude) +
			(1.0 - a) * x.holdup_of(.intermittent, share, froude)
	} else {
		x.holdup_of(pattern, share, froude)
	}
	holdup := math.min(1.0, math.max(0.0, fitted))
	// One fluid at the shares they flow in, for the Reynolds number and the friction.
	density := x.liquid_density * share + x.gas_density * (1.0 - share)
	viscosity := x.liquid_viscosity * share + x.gas_viscosity * (1.0 - share)
	reynolds := density * speed * x.diameter / viscosity
	factor := friction_factor(reynolds, x.rough) * math.exp(slip(share, holdup))
	held := x.liquid_density * holdup + x.gas_density * (1.0 - holdup)
	return TwoPhaseFlow{
		pattern:  pattern
		holdup:   holdup
		reynolds: reynolds
		factor:   factor
		friction: factor * density * speed * speed / (2.0 * x.diameter)
		weight:   gravity * x.rise * held
		surge:    x.gas_speed * speed * held / x.pressure
		forced:   fitted != holdup
	}
}

// slip is the log of how many times the two phases' friction is one's at the same speed.
// It's a fit in y = λ/H², with a line of its own from 1 to 1.2, where the fit has a pole.
// It's held under 7, as `fluids` does, and with no liquid held it's the fit's limit, 0.
fn slip(share f64, holdup f64) f64 {
	if holdup == 0.0 {
		return 0.0
	}
	y := share / (holdup * holdup)
	if y > 1.0 && y < 1.2 {
		return math.log(2.2 * y - 1.2)
	}
	l := math.log(y)
	return math.min(7.0, l / (-0.0523 + l * (3.182 + l * (-0.8725 + 0.01853 * l * l))))
}
