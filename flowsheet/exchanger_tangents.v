module flowsheet

import flash
import math

// A heat exchanger's derivatives (M13 step 2). Its outlets are its inlets'
// flows with Q taken off the hot side and given to the cold, so all there is
// to find is how Q moves. A duty gives it, an outlet's T gives it by that
// outlet's enthalpy, and an approach or a UA by the equation Q was found
// from, over the same points of the same curves.

// exact_inputs are its spec's and its pressure drops.
pub fn (x HeatExchanger) exact_inputs() []string {
	return ['hot_outlet_T', 'cold_outlet_T', 'duty', 'min_approach', 'UA', 'hot_pressure_drop',
		'cold_pressure_drop']
}

// tangents moves Q from the hot side to the cold.
pub fn (x HeatExchanger) tangents(at Moving) !UnitTangents {
	m := at.m
	mut outlets := []Tangent{cap: 2}
	for k, key in ['hot_pressure_drop', 'cold_pressure_drop'] {
		g := at.tangents[k]
		mut t := Tangent{
			n: g.n.clone()
			p: g.p.clone()
			h: g.h.clone()
		}
		for j, d in at.input(key) {
			t.p[j] -= d
		}
		outlets << t
	}
	mut dq := at.input('duty').clone()
	mut notes := []string{}
	match x.mode {
		.duty {}
		.hot_outlet_t, .cold_outlet_t {
			k := if x.mode == .hot_outlet_t { 0 } else { 1 }
			out := at.outcome.outlets[k]
			dt := at.input(if k == 0 { 'hot_outlet_T' } else { 'cold_outlet_T' })
			s := out.result.tangents(at.fl, out.total(), [flash.Held.p, .t]!, flash.Moves{outlets[k].n, outlets[k].p, dt}) or {
				return no_derivative(x.name, err)
			}
			for j, h in s.h() {
				dq[j] = if k == 0 { at.tangents[0].h[j] - h } else { h - at.tangents[1].h[j] }
			}
			notes << at.edge(out.result, if k == 0 { 'its hot outlet' } else { 'its cold outlet' })
		}
		.min_approach, .ua {
			got := x.implicit(at) or { return no_derivative(x.name, err) }
			dq = got.dq.clone()
			notes << got.notes
		}
	}
	for j in 0 .. m {
		outlets[0].h[j] -= dq[j]
		outlets[1].h[j] += dq[j]
	}
	return UnitTangents{
		outlets: outlets
		notes:   notes
	}
}

// Implicit is how Q moves with an approach or a UA held.
struct Implicit {
	dq    []f64
	notes []string
}

// implicit solves the held equation's own derivative for dQ: the last of its
// m + 1 columns is Q's own.
fn (x HeatExchanger) implicit(at Moving) !Implicit {
	m := at.m
	res := at.outcome.exchanger or { return error('it was calculated with no curves') }
	s := Sides{
		hot:    at.inlets[0]
		cold:   at.inlets[1]
		fh:     at.inlets[0].total()
		fc:     at.inlets[1].total()
		p_hot:  at.inlets[0].p - x.hot_drop
		p_cold: at.inlets[1].p - x.cold_drop
	}
	mut nodes := []Node{len: exchanger_steps + 1, init: Node{
		f: f64(index) / f64(exchanger_steps)
	}}
	nodes << x.boundaries(at.fl, s, res.duty)
	nodes.sort(a.f < b.f)
	if nodes.len != res.points.len {
		return error('its curves have ${res.points.len} points, and ${nodes.len} here')
	}
	mut slopes := []f64{len: m + 1} // of the approach or the UA
	mut notes := []string{}
	if x.mode == .min_approach {
		apart := res.points.map(it.t_hot - it.t_cold)
		mut least := 0
		for k, g in apart {
			if g < apart[least] {
				least = k
			}
		}
		for k, g in apart {
			if k != least && nodes[k].f != nodes[least].f && g - apart[least] <= 1e-9 * apart[least] {
				notes << 'its approach is as small at two places, ${nodes[least].f * 100:.1f}% and ${nodes[k].f * 100:.1f}% of the duty, and only the first is followed'
				break
			}
		}
		p := x.node_tangents(at, s, res.duty, nodes[least])!
		for j in 0 .. m + 1 {
			slopes[j] = p.hot[j] - p.cold[j]
		}
	} else {
		mut before := x.node_tangents(at, s, res.duty, nodes[0])!
		for k in 0 .. nodes.len - 1 {
			after := x.node_tangents(at, s, res.duty, nodes[k + 1])!
			df := nodes[k + 1].f - nodes[k].f
			if df > 0.0 {
				a := res.points[k].t_hot - res.points[k].t_cold
				b := res.points[k + 1].t_hot - res.points[k + 1].t_cold
				lm, by_a, by_b := log_mean(a, b)
				for j in 0 .. m + 1 {
					own := if j == m { 1.0 } else { 0.0 }
					d := by_a * (before.hot[j] - before.cold[j]) +
						by_b * (after.hot[j] - after.cold[j])
					slopes[j] += ((after.f[j] - before.f[j]) * res.duty + df * own) / lm - df * res.duty * d / (lm * lm)
				}
			}
			before = after
		}
	}
	mut dq := []f64{len: m}
	for j, v in at.input(if x.mode == .ua { 'UA' } else { 'min_approach' }) {
		dq[j] = (v - slopes[j]) / slopes[m]
	}
	return Implicit{dq, notes}
}

// log_mean is the log-mean of two temperature differences and its slopes by
// each. With L = ln(a/b), ∂/∂a = (1 − M/a)/L = Σ (−L)ⁿ/(n+2)!, and ∂/∂b the
// same in −L: by the series where L is small, as the closed form loses its
// digits there.
fn log_mean(a f64, b f64) (f64, f64, f64) {
	l := math.log(a / b)
	if math.abs(l) > 0.5 {
		lm := (a - b) / l
		return lm, (1.0 - lm / a) / l, (lm / b - 1.0) / l
	}
	mut by_a, mut by_b, mut one := 0.0, 0.0, 0.0
	mut term := 0.5 // Lⁿ/(n+2)!
	for n in 0 .. 16 {
		by_a += if n % 2 == 0 { term } else { -term }
		by_b += term
		one = by_b
		term *= l / f64(n + 3)
	}
	// M = b·(eᴸ − 1)/L = b·(1 + L·Σ Lⁿ/(n+2)!)
	return b * (1.0 + l * one), by_a, by_b
}

// NodeTangent is how a point of the curves moves, m + 1 columns: its place
// along the duty and both sides' temperatures.
struct NodeTangent {
	f    []f64
	hot  []f64
	cold []f64
}

// node_tangents is a point's. A step of the duty stays where it is; a side's
// bubble or dew point moves with that side's enthalpy there.
fn (x HeatExchanger) node_tangents(at Moving, s Sides, q f64, node Node) !NodeTangent {
	m := at.m
	mut df := []f64{len: m + 1}
	sides := [s.hot, s.cold]
	drops := [at.input('hot_pressure_drop'), at.input('cold_pressure_drop')]
	spans := [x.hot_drop, x.cold_drop]
	// The duty at the point on each side is g·Q, off the hot or into the cold.
	share := [node.f, if x.flow == .counter { 1.0 - node.f } else { node.f }]!
	turn := [1.0, if x.flow == .counter { -1.0 } else { 1.0 }]! // dg/df
	if node.side >= 0 {
		k := node.side
		st, g := sides[k], at.tangents[k]
		mut p := []f64{len: m, init: g.p[index] - 0.5 * drops[k][index]}
		r := flash.pvf(at.fl.model, st.p - 0.5 * spans[k], node.beta, st.result.z)!
		sat := r.tangents(at.fl, st.total(), [flash.Held.p, .beta]!, flash.Moves{g.n, p, []f64{len: m}})!
		h := sat.h()
		way := if k == 0 { -1.0 } else { 1.0 }
		for j in 0 .. m + 1 {
			gained := if j < m { way * (h[j] - g.h[j]) } else { 0.0 }
			own := if j == m { 1.0 } else { 0.0 }
			df[j] = turn[k] * (gained - share[k] * own) / q
		}
	}
	mut ts := [][]f64{cap: 2}
	for k, st in sides {
		g := at.tangents[k]
		nc := st.flows.len
		way := if k == 0 { -1.0 } else { 1.0 }
		h, p := x.side_at(s, k == 0, node.f, q)
		mut mv := flash.Moves{
			n:      []f64{len: nc * (m + 1)}
			first:  []f64{len: m + 1}
			second: []f64{len: m + 1}
		}
		mut n, mut dp, mut dh := mv.n.clone(), mv.first.clone(), mv.second.clone()
		for j in 0 .. m + 1 {
			dg := turn[k] * df[j]
			dp[j] = -dg * spans[k]
			dh[j] = way * dg * q
			if j == m {
				dh[j] += way * share[k]
				continue
			}
			for i in 0 .. nc {
				n[i * (m + 1) + j] = g.n[i * m + j]
			}
			dp[j] += g.p[j] - share[k] * drops[k][j]
			dh[j] += g.h[j]
		}
		r := flash.ph(at.fl, p, h, st.result.z)!
		ts << r.tangents(at.fl, st.total(), [flash.Held.p, .h]!, flash.Moves{n, dp, dh})!.t
	}
	return NodeTangent{df, ts[0], ts[1]}
}
