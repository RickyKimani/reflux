module reactors

import flash
import flowsheet
import math
import numeric
import thermo
import transport

// A PFR's exact derivatives (M13 step 3): its equations' own, followed along
// the steps it took (step 0 of M13). With ξ how far each rate has gone,
// ∂F = ∂F₀ + νᵀ∂ξ, and
//
//     d∂ξ/dV = ∂r/∂F·∂F + ∂r/∂T·∂T + ∂r/∂P·∂P + r/s·∂s,
//     d∂P/dV = ∂G·…                       (Ergun's, G)
//
// linear in what moves, so Radau IIA's three stages solve each step at once.
// T is no variable of its own: where it moves, the enthalpy is the inlet's and
// the heat so far, whatever reacts, so
//
//     ∂T = (∂H₀ + ∂(qV) − H_P·∂P − Σ h̄ᵢ·∂Fᵢ)/Cp,
//
// which needs no second derivative of the model. The states between two
// steps' ends are the cubic's through both ends and their slopes.

const s6 = math.sqrt(6.0)
const radau_c = [(4.0 - s6) / 10.0, (4.0 + s6) / 10.0, 1.0]
const radau_a = [(88.0 - 7.0 * s6) / 360.0, (296.0 - 169.0 * s6) / 1800.0, (-2.0 + 3.0 * s6) / 225.0,
	(296.0 + 169.0 * s6) / 1800.0, (88.0 + 7.0 * s6) / 360.0, (-2.0 - 3.0 * s6) / 225.0,
	(16.0 - s6) / 36.0, (16.0 + s6) / 36.0, 1.0 / 9.0]

// exact_inputs are what every reactor's table may hold, with the tube's
// size and its catalyst's. A tolerance is the integrator's, and the answer
// doesn't move with it.
pub fn (r Pfr) exact_inputs() []string {
	return ['T', 'duty', 'pressure_drop', 'volume', 'length', 'catalyst', 'rtol']
}

// Along is a PFR's linear equations at one point of it, for its unknowns
// ∂ξ and, under Ergun's drop, ∂P: how fast each moves with each, and, a row
// for each of m columns, with everything else.
struct Along {
	a []f64
	b [][]f64 // for each unknown, a row of m
}

// Moved is what a PFR was given, moving: rows of m.
struct PfrMoves {
	m        int
	f        []f64 // the inlet's flows
	p        []f64
	h        []f64
	t        []f64 // T, where it's given
	duty     []f64
	drop     []f64
	volume   []f64
	loading  []f64
	void     []f64
	diameter []f64
	length   []f64
}

// tangents follows the reactor's own steps.
pub fn (r Pfr) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	return r.followed(at) or { return no_derivative(r.name, err) }
}

fn (r Pfr) followed(at flowsheet.Moving) !flowsheet.UnitTangents {
	profile := at.outcome.profile or { return error('it was calculated with no profile') }
	inlet, g, m := at.inlets[0], at.tangents[0], at.m
	nc := inlet.flows.len
	if visc := r.viscosity {
		if r.drop == .ergun && visc !is transport.Wilke {
			return flowsheet.NotExact{
				reason: "its gas's viscosity has no slopes of its own"
			}
		}
	}
	mut o := r.ode(at.fl, inlet)!
	mv := PfrMoves{
		m:        m
		f:        g.n
		p:        g.p
		h:        g.h
		t:        if r.thermal != .isothermal {
			[]f64{len: m}
		} else if r.t > 0 {
			at.input('T').clone()
		} else {
			flowsheet.state_tangents(at.fl, inlet, g)!.t
		}
		duty:     at.input('duty').clone()
		drop:     at.input('pressure_drop').clone()
		volume:   at.input('volume').clone()
		loading:  at.input('catalyst.loading').clone()
		void:     at.input('catalyst.void_fraction').clone()
		diameter: at.input('catalyst.particle_diameter').clone()
		length:   at.input('length').clone()
	}
	many := o.src.rates.len
	u := many + int(o.has_p)
	mut z := []f64{len: u * m}
	if o.has_p {
		for j in 0 .. m {
			z[many * m + j] = g.p[j]
		}
	}
	size := nc + int(o.has_t) + int(o.has_p)
	mut before, mut after := []f64{len: size}, []f64{len: size}
	y0 := o.vector(profile.points[0])
	o.eval(0, y0, mut before)!
	mut y := []f64{len: size}
	w := 3 * u
	mut mat := []f64{len: w * w}
	mut x := []f64{len: w}
	for k in 1 .. profile.points.len {
		v0, v1 := profile.points[k - 1].volume, profile.points[k].volume
		h := v1 - v0
		from, to := o.vector(profile.points[k - 1]), o.vector(profile.points[k])
		o.eval(v1, to, mut after)!
		mut stages := []Along{cap: 3}
		for th in radau_c {
			for i in 0 .. size {
				y[i] = if th == 1.0 {
					to[i]
				} else {
					(1.0 - th) * from[i] + th * to[i] + th * (th - 1.0) * ((1.0 - 2.0 * th) * (to[i] - from[i]) +
						(th - 1.0) * h * before[i] + th * h * after[i])
				}
			}
			stages << o.linear(if th == 1.0 { v1 } else { v0 + th * h }, y, mv)!
		}
		for i in 0 .. 3 {
			for s, st in stages {
				e := h * radau_a[i * 3 + s]
				for q in 0 .. u {
					for l in 0 .. u {
						mat[(i * u + q) * w + s * u + l] = -e * st.a[q * u + l] + if i == s && q == l {
							1.0
						} else {
							0.0
						}
					}
				}
			}
		}
		lu := numeric.lu_factor(mat, w)!
		for j in 0 .. m {
			mut rhs := []f64{len: w}
			for i in 0 .. 3 {
				for q in 0 .. u {
					rhs[i * u + q] = z[q * m + j]
					for s, st in stages {
						rhs[i * u + q] += h * radau_a[i * 3 + s] * st.b[q][j]
					}
				}
			}
			lu.solve_into(rhs, mut x)!
			for q in 0 .. u {
				z[q * m + j] = x[2 * u + q]
			}
		}
		before = after.clone()
	}
	// The end moves with the volume.
	end := o.vector(profile.points.last())
	t_end, p_end := o.tp(r.volume, end)
	last := o.src.slopes(at.fl, t_end, p_end, end[..nc])!
	mut out := g.n.clone()
	mut dp := []f64{len: m, init: g.p[index] - mv.drop[index]}
	for j in 0 .. m {
		for q in 0 .. many {
			for i in 0 .. nc {
				out[i * m + j] += o.src.nu[q][i] * (z[q * m + j] + last.r[q] * mv.volume[j])
			}
		}
		if o.has_p {
			dp[j] = z[many * m + j] + after[size - 1] * mv.volume[j]
		}
	}
	mut h := []f64{len: m, init: g.h[index] + mv.duty[index]}
	mut energy := [][]f64{}
	outlet := at.outcome.outlets[0]
	if r.thermal == .isothermal {
		ph := outlet.result.phases[0]
		d := flash.phase_derivs(at.fl, ph.state, outlet.total(), ph.label)!
		for j in 0 .. m {
			h[j] = d.h_t * mv.t[j] + d.h_p * dp[j]
			for i in 0 .. nc {
				h[j] += d.h_n[i] * out[i * m + j]
			}
		}
		energy << []f64{len: m, init: h[index] - g.h[index]}
	} else if r.thermal == .duty {
		energy << mv.duty
	}
	return flowsheet.UnitTangents{
		outlets: [flowsheet.Tangent{out, dp, h}]
		energy:  energy
		notes:   at.edge(outlet.result, 'its outlet')
	}
}

// vector is a profile's point as the integrator had it.
fn (o PfrOde) vector(p flowsheet.ProfilePoint) []f64 {
	mut y := p.flows.clone()
	if o.has_t {
		y << p.t
	}
	if o.has_p {
		y << p.p
	}
	return y
}

// linear is the equations' slopes at V and the state there.
fn (mut o PfrOde) linear(v f64, y []f64, mv PfrMoves) !Along {
	r, n, m := o.r, o.n, mv.m
	t, p := o.tp(v, y)
	s := o.src.slopes(o.fl, t, p, y[..n])!
	many := o.src.rates.len
	u := many + int(o.has_p)
	share := v / r.volume
	// ∂F's and ∂P's own parts, whatever has reacted.
	mut dp := []f64{len: m}
	if !o.has_p {
		for j in 0 .. m {
			dp[j] = mv.p[j] - share * mv.drop[j] + if r.drop == .given {
				r.pressure_drop * share / r.volume * mv.volume[j]
			} else {
				0.0
			}
		}
	}
	// ∂T = known + Σ by_f·∂F's reacted part + by_p·∂P.
	mut dt := mv.t.clone()
	mut t_f := []f64{len: many}
	mut t_p := 0.0
	if o.has_t {
		st := o.src.st
		pr, d := o.fl.props(st), o.fl.model.ln_phi_derivs(st)!
		h_p := st.v - t * o.fl.model.phase_residual(st).dv_dt
		t_p = -h_p / pr.cp
		mut hbar := []f64{len: n}
		for i, ig in o.ideal {
			hbar[i] = (ig.dhf or { 0.0 }) + ig.cp.int_cp(thermo.t_ref, t) - thermo.r_gas * t * t * d.dt[i]
		}
		for q in 0 .. many {
			for i in 0 .. n {
				t_f[q] -= hbar[i] * o.src.nu[q][i] / pr.cp
			}
		}
		for j in 0 .. m {
			mut x := mv.h[j] + share * mv.duty[j] - r.duty * share / r.volume * mv.volume[j]
			for i in 0 .. n {
				x -= hbar[i] * mv.f[i * m + j]
			}
			dt[j] = x / pr.cp + t_p * dp[j]
		}
	}
	mut a := []f64{len: u * u}
	mut b := [][]f64{len: u, init: []f64{len: m}}
	for q in 0 .. many {
		for l in 0 .. many {
			a[q * u + l] = s.t[q] * t_f[l]
			for i in 0 .. n {
				a[q * u + l] += s.f[q * n + i] * o.src.nu[l][i]
			}
		}
		if o.has_p {
			a[q * u + many] = s.p[q] + s.t[q] * t_p
		}
		by_load := if per(r.k.laws[o.src.rates[q]]) == .mass {
			s.r[q] / r.catalyst.loading
		} else {
			0.0
		}
		for j in 0 .. m {
			b[q][j] = s.t[q] * dt[j] + s.p[q] * dp[j] + by_load * mv.loading[j]
			for i in 0 .. n {
				b[q][j] += s.f[q * n + i] * mv.f[i * m + j]
			}
		}
	}
	if o.has_p {
		e := o.bed(t, y[..n], s)!
		row := many
		for l in 0 .. many {
			a[row * u + l] = e.t * t_f[l]
			for i in 0 .. n {
				a[row * u + l] += e.f[i] * o.src.nu[l][i]
			}
		}
		a[row * u + many] = e.p + e.t * t_p
		c := r.catalyst
		for j in 0 .. m {
			// By the bed's own: each term's powers of ε, d and A.
			size := mv.void[j] / c.void
			less := mv.void[j] / (1.0 - c.void)
			grain := mv.diameter[j] / c.diameter
			area := mv.volume[j] / r.volume - mv.length[j] / r.length
			b[row][j] = e.t * dt[j] - e.viscous * (-2.0 * less - 3.0 * size - 2.0 * grain - 2.0 * area) - e.inertial * (-less - 3.0 * size - grain - 3.0 * area)
			for i in 0 .. n {
				b[row][j] += e.f[i] * mv.f[i * m + j]
			}
		}
	}
	return Along{a, b}
}

// Bed is Ergun's dP/dV as its two terms, each of its size, and how the whole
// moves with T, P and each flow.
struct Bed {
	viscous  f64
	inertial f64
	t        f64
	p        f64
	f        []f64
}

// bed is ergun's derivative, at the state slopes read: in the gas's volume
// flow Q and mass flow G, −(150μ(1 − ε)²Q/(ε³d²A²) + 1.75(1 − ε)GQ/(ε³dA³)).
fn (mut o PfrOde) bed(t f64, flows []f64, s Slopes) !Bed {
	c := o.r.catalyst
	visc := o.r.viscosity or { return error('no viscosity') }
	if visc !is transport.Wilke {
		return error('no slopes of its viscosity')
	}
	wilke := visc as transport.Wilke
	wilke.at(t, mut o.wilke)!
	mu := wilke.mixed(o.wilke, o.src.y)
	by := wilke.slopes(o.wilke, o.src.y)
	mut mass, mut total := 0.0, 0.0
	for i, f in flows {
		x := math.max(f, 0)
		mass += x * o.mw[i]
		total += x
	}
	e3 := c.void * c.void * c.void
	viscous := 150.0 * mu * (1.0 - c.void) * (1.0 - c.void) * s.volume / (e3 * c.diameter * c.diameter * o.area * o.area)
	// Wilke's rule is of the shares alone, Σ yᵢ·∂μ/∂yᵢ = 0, so μ moves with a
	// flow by ∂μ/∂yᵢ over the total.
	inertial := 1.75 * (1.0 - c.void) * mass * s.volume / (e3 * c.diameter * o.area * o.area * o.area)
	whole := viscous + inertial
	return Bed{
		viscous:  viscous
		inertial: inertial
		t:        -(whole * s.v_t / s.volume + viscous * by.t / mu)
		p:        -whole * s.v_p / s.volume
		f:        []f64{len: flows.len, init: -(whole * s.v_f[index] / s.volume +
			viscous * by.y[index] / total / mu + inertial * o.mw[index] / mass)}
	}
}
