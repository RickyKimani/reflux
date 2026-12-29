// Module dynamics takes a flowsheet through time (M13): its vessels fill, drain,
// heat and cool, and everything else follows from what they hold.
module dynamics

import flowsheet
import math

// Cylinder is a vessel's shape: a cylinder with flat ends, standing or lying (D18).
struct Cylinder {
	volume f64
	lying  bool
	height f64 // m, from its bottom to its top: a lying one's diameter
	round  f64 // m, its diameter
}

// cylinder is a vessel's, V = π/4·D²·L with L = ratio·D.
fn cylinder(h flowsheet.Holdup) Cylinder {
	d := math.pow(4.0 * h.volume / (math.pi * h.ratio), 1.0 / 3.0)
	return Cylinder{
		volume: h.volume
		lying:  h.shape == .lying
		height: if h.shape == .lying { d } else { h.ratio * d }
		round:  d
	}
}

// level is how high a liquid filling this share of it stands, over its whole height,
// and how that moves with the share. In a lying one the liquid's end is a circle's
// segment of angle θ: its share is (θ − sin θ)/2π, and its height (1 − cos(θ/2))/2.
fn (c Cylinder) level(share f64) (f64, f64) {
	s := math.max(0.0, math.min(1.0, share))
	if !c.lying {
		return s, 1.0
	}
	low := math.min(s, 1.0 - s)
	// From what a thin segment's is, θ³/12π.
	mut a := math.min(math.pi, math.pow(12.0 * math.pi * low, 1.0 / 3.0))
	for _ in 0 .. 50 {
		slope := 1.0 - math.cos(a)
		if slope == 0.0 {
			break
		}
		step := (a - math.sin(a) - 2.0 * math.pi * low) / slope
		a = math.max(0.0, math.min(math.pi, a - step))
		if math.abs(step) <= 1e-15 * a {
			break
		}
	}
	height := 0.5 * (1.0 - math.cos(0.5 * a))
	// Its surface narrows to nothing at the bottom, where its height moves without
	// limit: held at a millionth of the diameter's.
	by := math.pi / (4.0 * math.max(math.sin(0.5 * a), 1e-6))
	return if s > 0.5 { 1.0 - height } else { height }, by
}

// share is how much of it a liquid this high fills.
fn (c Cylinder) share(level f64) f64 {
	if !c.lying {
		return level
	}
	a := 2.0 * math.acos(1.0 - 2.0 * math.max(0.0, math.min(1.0, level)))
	return (a - math.sin(a)) / (2.0 * math.pi)
}
