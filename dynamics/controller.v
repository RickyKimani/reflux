module dynamics

import math

// A controller in the ISA standard's form (D21), its error and its output each over
// their own range:
//
//     u = u₀ ± K·(e + (1/Tᵢ)∫e dt − T_d·dy_f/dt),   e = r − y,
//
// + where what it moves must fall as its reading rises (reverse), − for direct. Its
// derivative acts on the reading smoothed over T_d/10, so a set point's step gives no
// kick. At its limits the integral is drawn back to what the limit allows over Tᵢ, so
// it doesn't wind up. It starts from what the file gives, whatever its error is then.

// filter is how much shorter than its derivative time a reading is smoothed over.
const filter = 10.0

// Act is what a controller does: what it moves, and how its own states move.
struct Act {
	u       f64
	du      []f64
	limited bool
	states  []int
	rates   []f64
	drates  [][]f64
}

// act is a controller's doing at a reading x and a set point.
fn (c Loop) act(y []f64, x f64, dx []f64, point f64, dpoint []f64, exact bool) Act {
	p := c.plan
	m := dx.len
	wide := p.high - p.low
	span := p.hi - p.lo
	way := if p.direct { -span * p.gain } else { span * p.gain }
	e := (point - x) / wide
	de := []f64{len: m, init: (dpoint[index] - dx[index]) / wide}
	mut raw := p.moves.value + way * e
	mut draw := de.map(it * way)
	if c.sum >= 0 {
		raw += way * y[c.sum]
		if exact {
			draw[c.sum] += way
		}
	}
	mut states := []int{}
	mut rates := []f64{}
	mut drates := [][]f64{}
	if c.smooth >= 0 {
		// y_f' = (y − y_f)/(T_d/10), and the derivative's part is −T_d·y_f'.
		gap := (x - p.low) / wide - y[c.smooth]
		mut dgap := dx.map(it / wide)
		if exact {
			dgap[c.smooth] -= 1.0
		}
		raw -= way * filter * gap
		for j in 0 .. m {
			draw[j] -= way * filter * dgap[j]
		}
		states << c.smooth
		rates << gap * filter / p.derivative
		drates << dgap.map(it * filter / p.derivative)
	}
	u := math.max(p.lo, math.min(p.hi, raw))
	limited := u != raw
	if c.sum >= 0 {
		states << c.sum
		rates << (e + (u - raw) / way) / p.integral
		drates << []f64{len: m, init: (de[index] - if limited { draw[index] / way } else { 0.0 }) / p.integral}
	}
	return Act{
		u:       u
		du:      if limited { []f64{len: m} } else { draw }
		limited: limited
		states:  states
		rates:   rates
		drates:  drates
	}
}
