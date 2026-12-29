module dynamics

import flash
import flowsheet
import math
import quantity
import thermo

// A valve's flow by its opening and the pressures either side (D20), by IEC
// 60534-2-1's equations, in kg/s:
//
//     gas:     w = K·Y·√(x·P₁·ρ₁),   x = (P₁ − P₂)/P₁ at most F_γ·x_T,
//              Y = 1 − x/(3·F_γ·x_T),   F_γ = γ/1.4
//     liquid:  w = K·√(ρ·ΔP),        ΔP at most F_L²·(P₁ − F_F·P_v),
//              F_F = 0.96 − 0.28·√(P_v/P_c)
//
// with K = Kv/10, Kv in m³/s of water at 1 bar, times how open it is. At its most it's
// choked, and P₂ no longer matters. Nothing flows back: a valve here has a check
// valve's one way. A gas and a liquid together go as each would alone, 1/w = Σ f/wₖ, f
// each one's share of the mass.

// soft is the pressure drop, Pa, near which √ΔP, whose slope has no limit at 0,
// becomes ΔP's own multiple. It's 1e-9 of √ΔP at 0.2 bar.
const soft = 1.0

// root is √d as the equations use it, and its slope.
fn root(d f64) (f64, f64) {
	s := d * d + soft * soft
	return d / math.pow(s, 0.25), (0.5 * d * d + soft * soft) / math.pow(s, 1.25)
}

// Through is a flow through a valve of K = 1, and how it moves with what sets it.
struct Through {
	w      f64 // kg/s
	p1     f64
	p2     f64
	rho    f64
	xc     f64 // by F_γ·x_T, for a gas
	pv     f64 // by P_v, for a liquid
	pc     f64 // by P_c, for a liquid
	choked bool
}

// gas_through is a gas's. xc is F_γ·x_T.
fn gas_through(p1 f64, p2 f64, rho f64, xc f64) Through {
	dp := p1 - p2
	if !(dp > 0.0) {
		return Through{}
	}
	a := math.sqrt(rho)
	limit := xc * p1
	if dp >= limit {
		g, slope := root(limit)
		w := a * g * 2.0 / 3.0
		return Through{
			w:      w
			p1:     a * slope * xc * 2.0 / 3.0
			rho:    0.5 * w / rho
			xc:     a * slope * p1 * 2.0 / 3.0
			choked: true
		}
	}
	g, slope := root(dp)
	y := 1.0 - dp / (3.0 * limit)
	w := a * y * g
	by_dp := a * (y * slope - g / (3.0 * limit))
	return Through{
		w:   w
		p1:  by_dp + a * g * dp / (3.0 * limit * p1)
		p2:  -by_dp
		rho: 0.5 * w / rho
		xc:  a * g * dp / (3.0 * limit * xc)
	}
}

// liquid_limit is the most a liquid's pressure drop counts for.
fn liquid_limit(p1 f64, fl f64, pv f64, pc f64) f64 {
	return fl * fl * (p1 - (0.96 - 0.28 * math.sqrt(math.max(pv, 0.0) / pc)) * pv)
}

// liquid_through is a liquid's, whose vapour pressure is pv and critical pressure pc.
fn liquid_through(p1 f64, p2 f64, rho f64, fl f64, pv f64, pc f64) Through {
	dp := p1 - p2
	if !(dp > 0.0) {
		return Through{}
	}
	a := math.sqrt(rho)
	limit := liquid_limit(p1, fl, pv, pc)
	if dp >= limit {
		if !(limit > 0.0) {
			return Through{
				choked: true
			}
		}
		ratio := math.sqrt(math.max(pv, 0.0) / pc)
		g, slope := root(limit)
		w := a * g
		return Through{
			w:      w
			p1:     a * slope * fl * fl
			rho:    0.5 * w / rho
			pv:     a * slope * fl * fl * (0.42 * ratio - 0.96)
			pc:     -a * slope * fl * fl * 0.14 * ratio * pv / pc
			choked: true
		}
	}
	g, slope := root(dp)
	w := a * g
	return Through{
		w:   w
		p1:  a * slope
		p2:  -a * slope
		rho: 0.5 * w / rho
	}
}

// Part is the gas or the liquid going into a valve: its mass, amounts and volume, all of
// the flow's, and how each moves.
struct Part {
	n    []f64 // mol/s
	mass f64   // kg/s
	vol  f64   // m³/s
	dn   []f64 // nc rows of m
	dvol []f64
}

// Entry is what goes into a valve.
struct Entry {
	t      f64
	dt     []f64
	p      f64
	dp     []f64
	gas    ?Part
	liquid ?Part
	// boils is a liquid with its own vapour, whose vapour pressure is P.
	boils bool
}

// Setting is how a valve stands: how open, times its size, and what it lets into.
struct Setting {
	k     f64
	dk    []f64
	head  f64 // Pa, of the liquid over it
	dhead []f64
	p2    f64
	dp2   []f64
	xt    f64
	fl    f64
}

// Passed is what a valve lets through.
struct Passed {
	w      f64 // kg/s
	dw     []f64
	choked bool
	pv     f64 // Pa, where it was asked for
}

// part is a phase, or two liquids together.
fn part(phases []flash.Phase, tangents []flash.PhaseTangent, total f64, mws []f64, m int) ?Part {
	if phases.len == 0 {
		return none
	}
	mut n := []f64{len: mws.len}
	mut vol := 0.0
	for ph in phases {
		vol += ph.fraction * total * ph.state.v
		for i, x in ph.state.n {
			n[i] += ph.fraction * total * x
		}
	}
	if !(vol > 0.0) {
		return none
	}
	mut dn := []f64{len: n.len * m}
	mut dvol := []f64{len: m}
	if m > 0 {
		for g in tangents {
			for q, x in g.n {
				dn[q] += x
			}
			for j, x in g.v {
				dvol[j] += x
			}
		}
	}
	return Part{n, dot(n, mws), vol, dn, dvol}
}

// entry is a stream going into a valve.
fn entry(s flowsheet.Stream, g flash.Tangents, fl thermo.Fluid, m int) Entry {
	mws := fl.model.components().map(it.mw)
	total := s.total()
	mut kinds := [][]flash.Phase{len: 2}
	mut moves := [][]flash.PhaseTangent{len: 2}
	for k, ph in s.result.phases {
		if ph.fraction > 0.0 {
			q := if ph.label == .vapor { 0 } else { 1 }
			kinds[q] << ph
			if m > 0 {
				moves[q] << g.phases[k]
			}
		}
	}
	return Entry{
		t:      s.t
		p:      s.p
		dt:     g.t
		dp:     g.p
		gas:    part(kinds[0], moves[0], total, mws, m)
		liquid: part(kinds[1], moves[1], total, mws, m)
		boils:  kinds[0].len > 0
	}
}

// through is what a valve lets through of what goes into it. near is its liquid's
// vapour pressure the last time it was asked for.
fn (e Entry) through(at Setting, fl thermo.Fluid, near f64, m int) !Passed {
	comps := fl.model.components()
	mws := comps.map(it.mw)
	p1 := e.p + at.head
	dp1 := []f64{len: m, init: e.dp[index] + at.dhead[index]}
	mut whole := 0.0
	mut dwhole := []f64{len: m}
	for x in [e.gas, e.liquid] {
		p := x or { continue }
		whole += p.mass
		if m > 0 {
			for q, d in p.dn {
				dwhole[q % m] += d * mws[q / m]
			}
		}
	}
	mut slow := 0.0 // Σ f/w
	mut dslow := []f64{len: m}
	mut choked, mut shut := false, false
	mut pv := 0.0
	for q, x in [e.gas, e.liquid] {
		p := x or { continue }
		rho := p.mass / p.vol
		mut one := Through{}
		mut by_state := []f64{len: m} // by its x_T's factor, or its vapour pressure
		if q == 0 {
			cp, dcp := ideal_cp(fl, e.t, p.n, e.dt, p.dn, m)
			r := thermo.r_gas
			gamma := cp / (cp - r)
			one = gas_through(p1, at.p2, rho, gamma / 1.4 * at.xt)
			by_state = dcp.map(-one.xc * r / ((cp - r) * (cp - r)) / 1.4 * at.xt * it)
		} else {
			amount := total_of(p.n)
			pcs := comps.map(it.pc)
			pc := dot(p.n, pcs) / amount
			// Where it's choked whatever its vapour pressure, or never is, there's no
			// need of one.
			if e.boils {
				pv = e.p
			} else if p1 - at.p2 >= liquid_limit(p1, at.fl, math.min(p1, pc), pc) {
				pv = vapour_pressure(fl, e.t, p.n, near)!
			}
			one = liquid_through(p1, at.p2, rho, at.fl, pv, pc)
			if m > 0 && one.choked {
				dpv := if e.boils {
					e.dp
				} else {
					vapour_pressure_moves(fl, e.t, p.n, pv, e.dt, p.dn, m)!
				}
				for j in 0 .. m {
					by_state[j] = one.pv * dpv[j]
				}
				for k, d in p.dn {
					by_state[k % m] += one.pc * (pcs[k / m] - pc) * d / amount
				}
			}
		}
		choked = choked || one.choked
		if one.w == 0.0 {
			shut = true
			continue
		}
		f := p.mass / whole
		slow += f / one.w
		if m == 0 {
			continue
		}
		mut dmass := []f64{len: m}
		for k, d in p.dn {
			dmass[k % m] += d * mws[k / m]
		}
		for j in 0 .. m {
			drho := (dmass[j] - rho * p.dvol[j]) / p.vol
			dw := one.p1 * dp1[j] + one.p2 * at.dp2[j] + one.rho * drho + by_state[j]
			df := (dmass[j] - f * dwhole[j]) / whole
			dslow[j] += (df - f * dw / one.w) / one.w
		}
	}
	if shut || slow == 0.0 {
		return Passed{
			dw:     []f64{len: m}
			choked: choked
			pv:     pv
		}
	}
	w := 1.0 / slow
	return Passed{
		w:      at.k * w
		dw:     []f64{len: m, init: at.dk[index] * w - at.k * w * w * dslow[index]}
		choked: choked
		pv:     pv
	}
}

fn total_of(n []f64) f64 {
	mut out := 0.0
	for x in n {
		out += x
	}
	return out
}

// ideal_cp is a gas's Cp as an ideal one, by its amounts, and how it moves.
fn ideal_cp(fl thermo.Fluid, t f64, n []f64, dt []f64, dn []f64, m int) (f64, []f64) {
	total := total_of(n)
	step := 1e-4 * t
	mut cp, mut by_t := 0.0, 0.0
	mut each := []f64{len: n.len}
	for i, g in fl.ideal {
		each[i] = g.cp.cp(t)
		cp += n[i] / total * each[i]
		if m > 0 && n[i] > 0.0 {
			by_t += n[i] / total * (g.cp.cp(t + step) - g.cp.cp(t - step)) / (2.0 * step)
		}
	}
	mut out := []f64{len: m}
	for j in 0 .. m {
		out[j] = by_t * dt[j]
	}
	if m > 0 {
		for q, d in dn {
			out[q % m] += (each[q / m] - cp) * d / total
		}
	}
	return cp, out
}

// vapour_pressure is a liquid's bubble pressure at T.
fn vapour_pressure(fl thermo.Fluid, t f64, n []f64, near f64) !f64 {
	total := total_of(n)
	r := flash.tvf(fl.model, t, 0.0, n.map(it / total), estimate: near) or {
		return error("its liquid's vapour pressure at ${quantity.said(t, .temperature)}, which says when it chokes, couldn't be found: ${err.msg()}")
	}
	return r.p
}

// vapour_pressure_moves is how it moves, by differences: only a valve choked on a
// liquid that isn't at its bubble point asks.
fn vapour_pressure_moves(fl thermo.Fluid, t f64, n []f64, pv f64, dt []f64, dn []f64, m int) ![]f64 {
	h := 1e-5
	by_t := (vapour_pressure(fl, t * (1.0 + h), n, pv)! - vapour_pressure(fl, t * (1.0 - h), n, pv)!) / (2.0 * h * t)
	mut out := dt.map(it * by_t)
	total := total_of(n)
	for i in 0 .. n.len {
		if n[i] == 0.0 {
			continue
		}
		mut more := n.clone()
		more[i] += h * total
		by := (vapour_pressure(fl, t, more, pv)! - pv) / (h * total)
		for j in 0 .. m {
			out[j] += by * dn[i * m + j]
		}
	}
	return out
}
