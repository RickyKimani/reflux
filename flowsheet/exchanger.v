module flowsheet

import flash
import math
import numeric
import quantity
import thermo

// The heat exchanger (M7's D17): a hot and a cold stream, counter- or
// co-current, a pressure drop on each side, and one spec: either outlet's
// T, the duty, the minimum approach, or UA by zones along each side's H–T
// curve. Every answer is checked along both curves for an internal
// temperature cross, which a check of the two ends misses where a stream
// changes phase; a cross is refused, saying where.

// ExchangerFlow is how the two streams run.
pub enum ExchangerFlow {
	counter
	co
}

// ExchangerMode says what an exchanger's value is.
pub enum ExchangerMode {
	hot_outlet_t  // K
	cold_outlet_t // K
	duty          // W, from the hot side to the cold
	min_approach  // K, the least of hot less cold along the curves
	ua            // W/K, by zones along the curves
}

// HeatExchanger is a two-stream exchanger.
pub struct HeatExchanger {
pub:
	name      string
	flow      ExchangerFlow
	mode      ExchangerMode
	value     f64
	hot_drop  f64  // Pa
	cold_drop f64  // Pa
	past      bool // both streams go past each other, exchanging nothing (stand_in)
}

// ExchangerParams are an exchanger's specification.
@[params]
pub struct ExchangerParams {
pub:
	flow      ExchangerFlow = .counter
	mode      ExchangerMode @[required]
	value     f64           @[required]
	hot_drop  f64
	cold_drop f64
}

// How many equal steps of the duty the curves are taken at, besides each
// side's bubble and dew points.
const exchanger_steps = 24

// new_heat_exchanger is an exchanger with its specification.
pub fn new_heat_exchanger(name string, params ExchangerParams) !HeatExchanger {
	if !(params.value > 0.0) || !math.is_finite(params.value) {
		return bad_spec(name, 'an exchanger with ${params.mode} ${params.value}: it must be above 0')
	}
	for d in [params.hot_drop, params.cold_drop] {
		if !(d >= 0.0) || !math.is_finite(d) {
			return bad_spec(name, 'a pressure drop of ${quantity.said(d, .pressure_difference)}')
		}
	}
	return HeatExchanger{
		name:      name
		flow:      params.flow
		mode:      params.mode
		value:     params.value
		hot_drop:  params.hot_drop
		cold_drop: params.cold_drop
	}
}

// inlet_ports are the hot side's and the cold side's.
pub fn (x HeatExchanger) inlet_ports() []string {
	return ['hot_in', 'cold_in']
}

// outlet_ports are the hot side's and the cold side's.
pub fn (x HeatExchanger) outlet_ports() []string {
	return ['hot_out', 'cold_out']
}

// Curves is both sides' temperatures at points along the exchanger, each
// point at a fraction of the duty from the hot inlet.
struct Curves {
	fractions []f64
	hot       []f64 // K
	cold      []f64
}

// Sides is what the curves need of the two inlets.
struct Sides {
	hot    Stream
	cold   Stream
	fh     f64 // mol/s
	fc     f64
	p_hot  f64 // the outlets' pressures
	p_cold f64
}

// side_at is one side's state at a fraction f of the duty Q from the hot
// inlet: its molar enthalpy and pressure.
fn (x HeatExchanger) side_at(s Sides, hot bool, f f64, q f64) (f64, f64) {
	if hot {
		return s.hot.h - f * q / s.fh, s.hot.p - f * x.hot_drop
	}
	// The cold side's share of the duty at this point: from its outlet
	// counter-current, from its inlet co-current.
	g := if x.flow == .counter { 1.0 - f } else { f }
	return s.cold.h + g * q / s.fc, s.cold.p - g * x.cold_drop
}

// Node is a point the curves are taken at: a step of the duty, or where a
// side meets its bubble or dew point.
struct Node {
	f    f64 // the fraction of the duty from the hot inlet
	side int = -1 // the side that's saturated here, 0 the hot, 1 the cold; −1 for a step
	beta f64 // 0 at its bubble point, 1 at its dew point
}

// boundaries are where along the duty a side meets its bubble or dew point,
// at its mean pressure, where its curve has a kink.
fn (x HeatExchanger) boundaries(fl thermo.Fluid, s Sides, q f64) []Node {
	mut out := []Node{}
	for hot in [true, false] {
		st := if hot { s.hot } else { s.cold }
		z := st.result.z
		p := if hot { st.p - 0.5 * x.hot_drop } else { st.p - 0.5 * x.cold_drop }
		for beta in [0.0, 1.0] {
			r := flash.pvf(fl.model, p, beta, z) or { continue }
			mut h := 0.0
			for ph in r.phases {
				h += ph.fraction * fl.props(ph.state).h
			}
			f := if hot {
				(st.h - h) * s.fh / q
			} else if x.flow == .counter {
				1.0 - (h - st.h) * s.fc / q
			} else {
				(h - st.h) * s.fc / q
			}
			if f > 0.0 && f < 1.0 {
				out << Node{f, if hot { 0 } else { 1 }, beta}
			}
		}
	}
	return out
}

// curves is both sides' temperatures along the exchanger at a duty Q, by a
// PH flash at each point.
fn (x HeatExchanger) curves(fl thermo.Fluid, s Sides, q f64) !Curves {
	mut fs := []f64{len: exchanger_steps + 1, init: f64(index) / f64(exchanger_steps)}
	fs << x.boundaries(fl, s, q).map(it.f)
	fs.sort()
	mut hot := []f64{cap: fs.len}
	mut cold := []f64{cap: fs.len}
	for f in fs {
		for side in [true, false] {
			h, p := x.side_at(s, side, f, q)
			z := if side { s.hot.result.z } else { s.cold.result.z }
			r := flash.ph(fl, p, h, z) or { return flash_failed(x.name, err) }
			if side {
				hot << r.t
			} else {
				cold << r.t
			}
		}
	}
	return Curves{fs, hot, cold}
}

// approach is the least of hot less cold along the curves, and where.
fn (c Curves) approach() (f64, int) {
	mut least := math.inf(1)
	mut at := 0
	for k in 0 .. c.hot.len {
		d := c.hot[k] - c.cold[k]
		if d < least {
			least = d
			at = k
		}
	}
	return least, at
}

// ua is the curves' UA at a duty Q: each zone's duty over its log-mean
// temperature difference, W/K.
fn (c Curves) ua(q f64) f64 {
	mut ua := 0.0
	for k in 0 .. c.hot.len - 1 {
		dq := (c.fractions[k + 1] - c.fractions[k]) * q
		if dq <= 0.0 {
			continue
		}
		a := c.hot[k] - c.cold[k]
		b := c.hot[k + 1] - c.cold[k + 1]
		lm := if math.abs(a - b) <= 1e-12 * math.max(a, b) {
			0.5 * (a + b)
		} else {
			(a - b) / math.log(a / b)
		}
		ua += dq / lm
	}
	return ua
}

// ExchangerGap is one of the duty's equations, for Brent: the approach or
// the UA at a duty, less the spec.
struct ExchangerGap {
	x      HeatExchanger
	fl     thermo.Fluid
	s      Sides
	target f64
	ua     bool
}

fn (g ExchangerGap) at(q f64) !f64 {
	if q <= 0.0 {
		if g.ua {
			return -g.target
		}
		return g.s.hot.t - g.s.cold.t - g.target
	}
	c := g.x.curves(g.fl, g.s, q)!
	if g.ua {
		least, _ := c.approach()
		if !(least > 0.0) {
			return math.inf(1)
		}
		return c.ua(q) - g.target
	}
	least, _ := c.approach()
	return least - g.target
}

// limit is the most duty the inlets could exchange: the hot side cooled to
// the cold inlet's T, or the cold heated to the hot inlet's, the less.
fn (x HeatExchanger) limit(fl thermo.Fluid, s Sides) !f64 {
	hot := feed_tp(fl, s.hot.flows, s.cold.t, s.p_hot) or { return flash_failed(x.name, err) }
	cold := feed_tp(fl, s.cold.flows, s.hot.t, s.p_cold) or { return flash_failed(x.name, err) }
	return math.min(s.fh * (s.hot.h - hot.h), s.fc * (cold.h - s.cold.h))
}

// duty is the duty its spec gives.
fn (x HeatExchanger) duty(fl thermo.Fluid, s Sides) !f64 {
	return match x.mode {
		.duty {
			x.value
		}
		.hot_outlet_t {
			if x.value <= s.cold.t {
				return bad_spec(x.name, 'its hot outlet is asked for at ${quantity.said(x.value, .temperature)}, and what would cool it comes in at ${quantity.said(s.cold.t, .temperature)}')
			}
			out := feed_tp(fl, s.hot.flows, x.value, s.p_hot) or { return flash_failed(x.name, err) }
			s.fh * (s.hot.h - out.h)
		}
		.cold_outlet_t {
			if x.value >= s.hot.t {
				return bad_spec(x.name, 'its cold outlet is asked for at ${quantity.said(x.value, .temperature)}, and what would heat it comes in at ${quantity.said(s.hot.t, .temperature)}')
			}
			out := feed_tp(fl, s.cold.flows, x.value, s.p_cold) or {
				return flash_failed(x.name, err)
			}
			s.fc * (out.h - s.cold.h)
		}
		.min_approach {
			cap := x.limit(fl, s)!
			g := ExchangerGap{x, fl, s, x.value, false}
			if !(g.at(0.0)! > 0.0) {
				return bad_spec(x.name, 'the inlets are ${quantity.said(s.hot.t - s.cold.t, .temperature_difference)} apart, no more than the approach of ${quantity.said(x.value, .temperature_difference)}')
			}
			numeric.brent(g, 0.0, cap, xtol: 1e-9 * cap)!.x
		}
		.ua {
			cap := x.limit(fl, s)!
			// The duty at which the curves touch, then UA short of it: inside,
			// or at the limit itself, where one end's two temperatures meet
			// and the approach is 0 to rounding.
			touch := ExchangerGap{x, fl, s, 0.0, false}
			pinch := if touch.at(cap)! >= 0.0 {
				cap
			} else {
				numeric.brent(touch, 0.0, cap, xtol: 1e-12 * cap)!.x
			}
			g := ExchangerGap{x, fl, s, x.value, true}
			top := pinch * (1.0 - 1e-9)
			if !(g.at(top)! > 0.0) {
				return bad_spec(x.name, 'a UA of ${quantity.figures(x.value, 6)} W/K is more than any duty short of the curves touching reaches')
			}
			numeric.brent(g, 0.0, top, xtol: 1e-12 * top)!.x
		}
	}
}

// calculate exchanges its spec's duty from the hot side to the cold.
pub fn (x HeatExchanger) calculate(fl thermo.Fluid, inlets []Stream) !Outcome {
	check_inlets(x.name, fl, inlets, 2)!
	if x.past {
		return Outcome{
			outlets: inlets.clone()
		}
	}
	hot, cold := inlets[0], inlets[1]
	if hot.total() == 0.0 || cold.total() == 0.0 {
		return bad_spec(x.name, 'an inlet has no flow, so there is nothing to exchange')
	}
	if !(hot.t > cold.t) {
		return bad_spec(x.name, 'its hot inlet, at ${quantity.said(hot.t, .temperature)}, is no hotter than its cold, at ${quantity.said(cold.t, .temperature)}')
	}
	s := Sides{
		hot:    hot
		cold:   cold
		fh:     hot.total()
		fc:     cold.total()
		p_hot:  hot.p - x.hot_drop
		p_cold: cold.p - x.cold_drop
	}
	if !(s.p_hot > 0.0) || !(s.p_cold > 0.0) {
		return bad_spec(x.name, 'a pressure drop takes an outlet to ${quantity.said(math.min(s.p_hot, s.p_cold), .pressure)}')
	}
	q := x.duty(fl, s) or {
		if err is FlowsheetError {
			return err
		}
		return bad_spec(x.name, err.msg())
	}
	if !(q > 0.0) {
		return bad_spec(x.name, 'its spec gives a duty of ${quantity.said(q, .power)}: heat would go from the cold side to the hot')
	}
	hot_out := feed_ph(fl, hot.flows, s.p_hot, hot.h - q / s.fh) or {
		return flash_failed(x.name, err)
	}
	cold_out := feed_ph(fl, cold.flows, s.p_cold, cold.h + q / s.fc) or {
		return flash_failed(x.name, err)
	}
	// The check: no cross along the curves, at the answer.
	c := x.curves(fl, s, q)!
	least, at := c.approach()
	if !(least > 0.0) {
		return bad_spec(x.name, 'its temperatures cross inside it, at ${c.fractions[at] * 100.0:.1f}% of the duty from the hot inlet: the hot side at ${quantity.said(c.hot[at], .temperature)}, the cold at ${quantity.said(c.cold[at], .temperature)}')
	}
	return Outcome{
		outlets:   [hot_out, cold_out]
		exchanger: ExchangerResult{
			duty:         q
			ua:           c.ua(q)
			min_approach: least
			approach_at:  c.fractions[at]
			points:       []ExchangerPoint{len: c.hot.len, init: ExchangerPoint{
				duty:   c.fractions[index] * q
				t_hot:  c.hot[index]
				t_cold: c.cold[index]
			}}
		}
	}
}

// ExchangerResult is an exchanger's answer: its duty, its UA by zones, its
// least approach and where, and both curves.
pub struct ExchangerResult {
pub:
	duty         f64 // W, from the hot side to the cold
	ua           f64 // W/K
	min_approach f64 // K
	approach_at  f64 // the fraction of the duty from the hot inlet at which it is
	points       []ExchangerPoint
}

// ExchangerPoint is a point along an exchanger, from its hot inlet.
pub struct ExchangerPoint {
pub:
	duty   f64 // W exchanged from the hot inlet to here
	t_hot  f64 // K
	t_cold f64
}
