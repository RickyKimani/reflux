module reactors

import equilibrium
import flash
import flowsheet
import math
import numeric
import thermo

// The reactors' exact derivatives (M13 step 3). Each says how the flows it
// makes move with its inlet's, with P, with T and with its own numbers; the
// temperature is then its thermal mode's, given or where the energy balance
// puts it, and that's the same for all five. A PFR's are in pfr_tangents.v.

// Pushes is what moves a reactor's outlet flows, a column for each of w
// things: the inlet's flows, the outlet's pressure, and a last column that's
// the outlet's T alone.
struct Pushes {
	w int
	n []f64 // a row of w for each species
	p []f64
	t []f64
}

// of_unit is one of the reactor's own inputs' rows, as long as the pushes.
fn (by Pushes) of_unit(at flowsheet.Moving, key string) []f64 {
	mut row := at.input(key).clone()
	row << 0.0
	return row
}

// Reacts is how a reactor's outlet flows move, in the shape of Pushes.n.
interface Reacts {
	name string
	flows_moved(at flowsheet.Moving, by Pushes) ![]f64
}

fn no_derivative(unit string, err IError) IError {
	if err is flowsheet.NotExact || err is flowsheet.FlowsheetError {
		return err
	}
	if err is equilibrium.Appears {
		return flowsheet.NotExact{
			reason: err.msg()
		}
	}
	return failed(unit, 'its derivatives: ${err.msg()}')
}

// thermal_tangents is a reactor's, from its flows' and its thermal mode.
fn thermal_tangents(u Reacts, at flowsheet.Moving, thermal Thermal, t f64) !flowsheet.UnitTangents {
	m, w := at.m, at.m + 1
	inlet, g := at.inlets[0], at.tangents[0]
	outlet := at.outcome.outlets[0]
	nc := inlet.flows.len
	mut n := []f64{len: nc * w}
	for i in 0 .. nc {
		for j in 0 .. m {
			n[i * w + j] = g.n[i * m + j]
		}
	}
	mut p := []f64{len: w}
	fall := at.input('pressure_drop')
	for j in 0 .. m {
		p[j] = g.p[j] - fall[j]
	}
	mut alone := []f64{len: w}
	alone[m] = 1.0
	made := u.flows_moved(at, Pushes{w, n, p, alone}) or { return no_derivative(u.name, err) }
	ph := outlet.result.phases[0]
	d := flash.phase_derivs(at.fl, ph.state, outlet.total(), ph.label) or { return no_derivative(u.name, err) }
	// Its enthalpy with T, the flows it makes at each T with it.
	mut h_t := d.h_t
	for i in 0 .. nc {
		h_t += d.h_n[i] * made[i * w + m]
	}
	mut d_t := []f64{len: m}
	mut h := []f64{len: m}
	mut energy := [][]f64{}
	duty := at.input('duty')
	if thermal == .isothermal {
		d_t = if t > 0 {
			at.input('T').clone()
		} else {
			flowsheet.state_tangents(at.fl, inlet, g) or { return no_derivative(u.name, err) }.t
		}
	}
	for j in 0 .. m {
		mut rest := d.h_p * p[j]
		for i in 0 .. nc {
			rest += d.h_n[i] * made[i * w + j]
		}
		if thermal == .isothermal {
			h[j] = h_t * d_t[j] + rest
		} else {
			h[j] = g.h[j] + duty[j]
			d_t[j] = (h[j] - rest) / h_t
		}
	}
	match thermal {
		.isothermal { energy << []f64{len: m, init: h[index] - g.h[index]} }
		.adiabatic {}
		.duty { energy << duty.clone() }
	}
	mut out := []f64{len: nc * m}
	for i in 0 .. nc {
		for j in 0 .. m {
			out[i * m + j] = made[i * w + j] + made[i * w + m] * d_t[j]
		}
	}
	return flowsheet.UnitTangents{
		outlets: [flowsheet.Tangent{out, p[..m].clone(), h}]
		energy:  energy
		notes:   at.edge(outlet.result, 'its outlet')
	}
}

// exact_inputs are what every reactor's table may hold, and each step's
// conversion where it's a number.
pub fn (c ConversionReactor) exact_inputs() []string {
	return ['T', 'duty', 'pressure_drop', 'conversions']
}

// tangents is the conversion reactor's: its steps are linear in the flows,
// and a conversion's slope in T is its expression's.
pub fn (c ConversionReactor) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	return thermal_tangents(c, at, c.thermal, c.t)!
}

fn (c ConversionReactor) flows_moved(at flowsheet.Moving, by Pushes) ![]f64 {
	w, t := by.w, at.outcome.outlets[0].t
	mut n := at.inlets[0].flows.clone()
	mut d := by.n.clone()
	for k, s in c.steps {
		r := s.reaction
		each := -1.0 / r.nu[r.species.index(s.key)]
		x := c.conversion_at(s, t)!
		mut dx := by.of_unit(at, 'conversions[${k}].conversion')
		if e := s.expression {
			mut slots := []numeric.Jet{len: c.ctx.slots()}
			slots[0] = numeric.along(t)
			slope := e.jet(&c.defs, slots).d
			for j in 0 .. w {
				dx[j] += slope * by.t[j]
			}
		}
		before := n[s.key]
		moved := []f64{len: w, init: (x * d[s.key * w + index] + dx[index] * before) * each}
		for q, i in r.species {
			n[i] = math.max(n[i] + r.nu[q] * x * before * each, 0.0)
			for j in 0 .. w {
				d[i * w + j] += r.nu[q] * moved[j]
			}
		}
	}
	return d
}

// exact_inputs are what every reactor's table may hold.
pub fn (g Gibbs) exact_inputs() []string {
	return ['T', 'duty', 'pressure_drop']
}

// tangents is the Gibbs reactor's, from its equilibrium's own equations.
pub fn (g Gibbs) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	return thermal_tangents(g, at, g.thermal, g.t)!
}

fn (g Gibbs) flows_moved(at flowsheet.Moving, by Pushes) ![]f64 {
	o := at.outcome.outlets[0]
	m := equilibrium.Mixture{
		species: g.species
		model:   at.fl.helmholtz()!
	}
	return equilibrium.gibbs_moves(m, o.t, o.p, at.inlets[0].flows, g.inert, o.flows,
		n: by.n
		t: by.t
		p: by.p
	)!
}

// exact_inputs are what every reactor's table may hold.
pub fn (e EquilibriumReactor) exact_inputs() []string {
	return ['T', 'duty', 'pressure_drop']
}

// tangents is the equilibrium reactor's, from its equilibrium's equations.
pub fn (e EquilibriumReactor) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	return thermal_tangents(e, at, e.thermal, e.t)!
}

fn (e EquilibriumReactor) flows_moved(at flowsheet.Moving, by Pushes) ![]f64 {
	o := at.outcome.outlets[0]
	m := equilibrium.Mixture{
		species: e.species
		model:   at.fl.helmholtz()!
	}
	return equilibrium.over_reactions_moves(m, e.reactions, o.t, o.p, at.inlets[0].flows, o.flows,
		n: by.n
		t: by.t
		p: by.p
	)!
}

// exact_inputs are what every reactor's table may hold, with the tank's
// volume and its catalyst's loading, and what only a run asks of its vessel, with which
// a steady answer doesn't move.
pub fn (c Cstr) exact_inputs() []string {
	return ['T', 'duty', 'pressure_drop', 'volume', 'catalyst_loading', 'start', 'outlet_flow']
}

// tangents is the CSTR's, from its balances.
pub fn (c Cstr) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	return thermal_tangents(c, at, c.thermal, c.t)!
}

// flows_moved solves for how far each rate it runs has gone, V·r, which
// keeps the elements to the bit: with νᵀ the reactions' columns,
//
//     ∂F = ∂F₀ + νᵀ∂ξ,   (I − V·∂r/∂F·νᵀ)·∂ξ = V·∂r/∂F·∂F₀ + V·(∂r/∂T·∂T + …) + r·∂V.
fn (c Cstr) flows_moved(at flowsheet.Moving, by Pushes) ![]f64 {
	o := at.outcome.outlets[0]
	nc, w := o.flows.len, by.w
	mut src := new_source(c.name, c.k, c.reactions, c.loading, at.fl.helmholtz()!)!
	s := src.slopes(at.fl, o.t, o.p, o.flows)!
	many := src.rates.len
	size, loading := by.of_unit(at, 'volume'), by.of_unit(at, 'catalyst_loading')
	mut a := []f64{len: many * many}
	mut rhs := [][]f64{len: w, init: []f64{len: many}}
	for q in 0 .. many {
		for l in 0 .. many {
			for i in 0 .. nc {
				a[q * many + l] -= c.volume * s.f[q * nc + i] * src.nu[l][i]
			}
		}
		a[q * many + q] += 1.0
		// A rate per mass of catalyst is in proportion to it.
		by_load := if per(c.k.laws[src.rates[q]]) == .mass { s.r[q] / c.loading } else { 0.0 }
		for j in 0 .. w {
			mut x := s.t[q] * by.t[j] + s.p[q] * by.p[j] + by_load * loading[j]
			for i in 0 .. nc {
				x += s.f[q * nc + i] * by.n[i * w + j]
			}
			rhs[j][q] = c.volume * x + s.r[q] * size[j]
		}
	}
	// Each row over its largest entry: a fast rate's is 1e6 times a slow
	// one's.
	for q in 0 .. many {
		mut most := 0.0
		for l in 0 .. many {
			most = math.max(most, math.abs(a[q * many + l]))
		}
		for l in 0 .. many {
			a[q * many + l] /= most
		}
		for j in 0 .. w {
			rhs[j][q] /= most
		}
	}
	lu := numeric.lu_factor(a, many)!
	mut out := by.n.clone()
	for j in 0 .. w {
		x := lu.solve(rhs[j])!
		for q in 0 .. many {
			for i in 0 .. nc {
				out[i * w + j] += src.nu[q][i] * x[q]
			}
		}
	}
	return out
}

// Slopes are the rates a reactor runs, sⱼrⱼ in mol/(m³·s), and how each
// moves with each flow, T and P, φ and Z moving with them.
struct Slopes {
	r []f64
	f []f64 // a row of the species for each rate
	t []f64
	p []f64
	// The phase's volume, m³/s, and its slopes, for Ergun's drop.
	volume f64
	v_f    []f64
	v_t    f64
	v_p    f64
}

// slopes is the rates' at a state. derivs holds φ and Z still, which serves
// an integrator's steps (D5 of M9); these are the whole derivatives, a rate on
// fugacities moving by f·∂ln φ and one on concentrations by −c·∂ln Z.
fn (mut s Source) slopes(fl thermo.Fluid, t f64, p f64, flows []f64) !Slopes {
	n, many := flows.len, s.rates.len
	st := s.state(t, p, flows)!
	mut skip := []f64{len: n}
	s.at(st, mut skip)!
	s.k.jacobian(st, &s.pt, mut s.buf, mut s.g, mut s.d)
	d := fl.model.ln_phi_derivs(s.st)!
	res := fl.model.phase_residual(s.st)
	mut total := 0.0
	for x in flows {
		total += math.max(x, 0)
	}
	rt := thermo.r_gas * t
	v_f := []f64{len: n, init: rt * (d.dp[index] + 1.0 / p)}
	v_t, v_p := res.dv_dt, 1.0 / res.dp_dv
	// ln Z = ln(PV/(n·RT)).
	z_t, z_p := v_t / s.volume - 1.0 / t, v_p / s.volume + 1.0 / p
	mut r := []f64{len: many}
	mut by_f, mut by_t, mut by_p := []f64{len: many * n}, []f64{len: many}, []f64{len: many}
	w, inputs := 2 + n, s.k.tape.inputs
	for q, j in s.rates {
		c := s.scale[q]
		r[q] = c * s.out[j]
		row, tape := j * w, j * inputs
		mut z := 0.0
		mut mean := 0.0
		mut phi := []f64{len: n}
		for l in 0 .. n {
			f, x := s.k.ctx.slot(1, l), s.k.ctx.slot(2, l)
			phi[l] = s.g[tape + f] * s.pt.x[f]
			z -= s.g[tape + x] * s.pt.x[x]
			mean += s.d[row + 2 + l] * s.y[l]
		}
		by_t[q] = s.d[row] + z * z_t
		by_p[q] = s.d[row + 1] + z * z_p
		for l in 0 .. n {
			by_t[q] += phi[l] * d.dt[l]
			by_p[q] += phi[l] * d.dp[l]
		}
		by_t[q] *= c
		by_p[q] *= c
		for i in 0 .. n {
			mut x := (s.d[row + 2 + i] - mean) / total + z * (v_f[i] / s.volume - 1.0 / total)
			for l in 0 .. n {
				if phi[l] != 0.0 {
					x += phi[l] * d.dn[l * n + i] / total
				}
			}
			by_f[q * n + i] = c * x
		}
	}
	return Slopes{r, by_f, by_t, by_p, s.volume, v_f, v_t, v_p}
}
