// Module phasediff is M13's step 0 spike of a flash's exact derivatives: one
// square linear system for every kind of flash. Its unknowns are each
// phase's amounts, T and ln P; its equations are equal fugacities, each
// component's balance and two specifications, which alone tell a PT flash
// from a PH or a UV one. Solved for a unit change of each input, it's the
// flash's derivatives (the implicit function theorem); solved for its own
// residuals, it's Newton's step. Not part of the simulator.
module phasediff

import flash
import math
import numeric
import thermo

const r_gas = thermo.r_gas

// Spec is what one of the two specifications holds fixed.
pub enum Spec {
	t
	p
	h    // the whole's enthalpy, J
	s    // the whole's entropy, J/K
	v    // the whole's volume, m³
	u    // the whole's internal energy, J
	beta // the vapour's share of the moles
}

// Eval is one phase at (T, P, n), with its first derivatives. Extensive.
pub struct Eval {
pub:
	label  thermo.PhaseLabel
	n      []f64
	total  f64
	h      f64
	s      f64
	v      f64
	h_t    f64 // Cp
	h_p    f64
	s_t    f64
	s_p    f64
	v_t    f64
	v_p    f64
	h_n    []f64 // partial molar
	s_n    []f64
	v_n    []f64
	mu     []f64 // J/mol
	ln_f   []f64 // ln(xᵢφᵢP), and its derivatives
	ln_phi []f64
	f_t    []f64
	f_p    []f64
	f_n    []f64 // nc×nc: ∂ln fᵢ/∂nⱼ, without the δᵢⱼ/nᵢ
}

// evaluate is the phase of amounts n at (T, P) that root asks for.
pub fn evaluate(fl thermo.Fluid, t f64, p f64, n []f64, root thermo.Root, label thermo.PhaseLabel) !Eval {
	total := numeric.sum(n)
	st := fl.model.phase(t, p, n.map(it / total), root)!
	return of_state(fl, st, total, label)!
}

// of_state is a solved State, of one mole, taken total times.
pub fn of_state(fl thermo.Fluid, st thermo.State, total f64, label thermo.PhaseLabel) !Eval {
	d := fl.model.ln_phi_derivs(st)!
	pr := fl.props(st)
	res := fl.model.phase_residual(st)
	t, p, rt := st.t, st.p, r_gas * st.t
	nc := st.n.len
	mut h_n, mut s_n, mut v_n := []f64{len: nc}, []f64{len: nc}, []f64{len: nc}
	mut mu, mut ln_f := []f64{len: nc}, []f64{len: nc}
	mut f_n := []f64{len: nc * nc}
	for i in 0 .. nc {
		ig := fl.ideal[i]
		h_ig := (ig.dhf or { 0.0 }) + ig.cp.int_cp(thermo.t_ref, t)
		s_ig := (ig.s0 or { 0.0 }) + ig.cp.int_cp_over_t(thermo.t_ref, t)
		ln_f[i] = math.log(st.n[i] * p) + st.ln_phi[i]
		mu[i] = h_ig - t * s_ig + rt * (ln_f[i] - math.log(thermo.p_ref))
		h_n[i] = h_ig - rt * t * d.dt[i]
		s_n[i] = (h_n[i] - mu[i]) / t
		v_n[i] = rt * (d.dp[i] + 1.0 / p)
		for j in 0 .. nc {
			f_n[i * nc + j] = (d.dn[i * nc + j] - 1.0) / total
		}
	}
	return Eval{
		label:  label
		n:      st.n.map(it * total)
		total:  total
		h:      pr.h * total
		s:      pr.s * total
		v:      st.v * total
		h_t:    pr.cp * total
		h_p:    (st.v - t * res.dv_dt) * total
		s_t:    pr.cp / t * total
		s_p:    -res.dv_dt * total
		v_t:    res.dv_dt * total
		v_p:    total / res.dp_dv
		h_n:    h_n
		s_n:    s_n
		v_n:    v_n
		mu:     mu
		ln_f:   ln_f
		ln_phi: st.ln_phi
		f_t:    d.dt
		f_p:    d.dp.map(it + 1.0 / p)
		f_n:    f_n
	}
}

// of_flash is a flash's phases, for F moles of it. One at no moles, a bubble
// or a dew point's, is left out: the derivatives follow the phases there are.
pub fn of_flash(fl thermo.Fluid, r flash.FlashResult, total f64) ![]Eval {
	mut out := []Eval{}
	for ph in r.phases {
		if ph.fraction > 0.0 {
			out << of_state(fl, ph.state, ph.fraction * total, ph.label)!
		}
	}
	return out
}

// row is a specification's row over (n of each phase, T, ln P), and its value.
fn row(sp Spec, phases []Eval, t f64, p f64, beta f64, mut a []f64) f64 {
	nc := phases[0].n.len
	m := phases.len * nc
	match sp {
		.t {
			a[m] = 1.0
			return t
		}
		.p {
			a[m + 1] = p
			return p
		}
		.beta {
			mut got := 0.0
			for k, ph in phases {
				own := if ph.label == .vapor { 1.0 } else { 0.0 }
				for i in 0 .. nc {
					a[k * nc + i] = own - beta
				}
				got += (own - beta) * ph.total
			}
			return got
		}
		else {}
	}
	mut got := 0.0
	for k, ph in phases {
		x, x_t, x_p, x_n := match sp {
			.h { ph.h, ph.h_t, ph.h_p, ph.h_n }
			.s { ph.s, ph.s_t, ph.s_p, ph.s_n }
			.v { ph.v, ph.v_t, ph.v_p, ph.v_n }
			else { ph.h - p * ph.v, ph.h_t - p * ph.v_t, ph.h_p - ph.v - p * ph.v_p, []f64{} }
		}
		got += x
		a[m] += x_t
		a[m + 1] += x_p * p
		for i in 0 .. nc {
			a[k * nc + i] = if sp == .u { ph.h_n[i] - p * ph.v_n[i] } else { x_n[i] }
		}
	}
	return got
}

// System is the linear system at a set of phases, factored, each row divided
// by its largest term.
pub struct System {
pub:
	lu     numeric.LU
	scale  []f64
	values []f64 // the two specifications' values as the phases have them
	gaps   []f64 // ln f of each later phase less the first's
}

// system builds and factors it.
pub fn system(phases []Eval, t f64, p f64, specs [2]Spec, beta f64) !System {
	nc := phases[0].n.len
	np := phases.len
	m := np * nc
	size := m + 2
	mut a := []f64{len: size * size}
	mut gaps := []f64{cap: m - nc}
	for k in 1 .. np {
		for i in 0 .. nc {
			at := ((k - 1) * nc + i) * size
			if !(phases[0].n[i] > 0.0) || !(phases[k].n[i] > 0.0) {
				// None of it anywhere: a first trace shares out by the phases'
				// totals over φ, the row's limit times that trace.
				a[at + k * nc + i] = math.exp(phases[k].ln_phi[i]) / phases[k].total
				a[at + i] = -math.exp(phases[0].ln_phi[i]) / phases[0].total
				gaps << 0.0
				continue
			}
			for j in 0 .. nc {
				a[at + k * nc + j] = phases[k].f_n[i * nc + j]
				a[at + j] = -phases[0].f_n[i * nc + j]
			}
			a[at + k * nc + i] += 1.0 / phases[k].n[i]
			a[at + i] -= 1.0 / phases[0].n[i]
			a[at + m] = phases[k].f_t[i] - phases[0].f_t[i]
			a[at + m + 1] = (phases[k].f_p[i] - phases[0].f_p[i]) * p
			gaps << phases[k].ln_f[i] - phases[0].ln_f[i]
		}
	}
	for i in 0 .. nc {
		at := ((np - 1) * nc + i) * size
		for k in 0 .. np {
			a[at + k * nc + i] = 1.0
		}
	}
	mut values := []f64{len: 2}
	for q in 0 .. 2 {
		mut line := []f64{len: size}
		values[q] = row(specs[q], phases, t, p, beta, mut line)
		for j in 0 .. size {
			a[(m + q) * size + j] = line[j]
		}
	}
	mut scale := []f64{len: size}
	for i in 0 .. size {
		mut big := 0.0
		for j in 0 .. size {
			big = math.max(big, math.abs(a[i * size + j]))
		}
		scale[i] = 1.0 / big
		for j in 0 .. size {
			a[i * size + j] *= scale[i]
		}
	}
	return System{
		lu:     numeric.lu_factor(a, size)!
		scale:  scale
		values: values
		gaps:   gaps
	}
}

// Derivs are a flash's derivatives in its inputs: each feed amount, then its
// two specifications' values.
pub struct Derivs {
pub:
	inputs int
	dn     [][]f64 // by phase: nc rows of inputs
	dt     []f64
	dp     []f64
	dh     [][]f64 // by phase
	dv     [][]f64
}

// derivs are the derivatives of a flash whose phases are given.
pub fn derivs(phases []Eval, t f64, p f64, specs [2]Spec, beta f64) !Derivs {
	sy := system(phases, t, p, specs, beta)!
	nc, np := phases[0].n.len, phases.len
	m := np * nc
	inputs := nc + 2
	mut dn := [][]f64{len: np, init: []f64{len: nc * inputs}}
	mut dt, mut dp := []f64{len: inputs}, []f64{len: inputs}
	mut dh := [][]f64{len: np, init: []f64{len: inputs}}
	mut dv := [][]f64{len: np, init: []f64{len: inputs}}
	mut b, mut x := []f64{len: m + 2}, []f64{len: m + 2}
	for q in 0 .. inputs {
		for i in 0 .. m + 2 {
			b[i] = 0.0
		}
		at := if q < nc { (np - 1) * nc + q } else { m + q - nc }
		b[at] = sy.scale[at]
		sy.lu.solve_into(b, mut x)!
		dt[q] = x[m]
		dp[q] = x[m + 1] * p
		for k, ph in phases {
			mut h, mut v := ph.h_t * dt[q] + ph.h_p * dp[q], ph.v_t * dt[q] + ph.v_p * dp[q]
			for i in 0 .. nc {
				dn[k][i * inputs + q] = x[k * nc + i]
				h += ph.h_n[i] * x[k * nc + i]
				v += ph.v_n[i] * x[k * nc + i]
			}
			dh[k][q], dv[k][q] = h, v
		}
	}
	return Derivs{
		inputs: inputs
		dn:     dn
		dt:     dt
		dp:     dp
		dh:     dh
		dv:     dv
	}
}
