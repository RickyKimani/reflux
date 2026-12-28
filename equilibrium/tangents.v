module equilibrium

import kinetics
import math
import numeric
import thermo

// How an equilibrium moves with its feed's amounts, T and P (M13 step 3). At
// the answer every species has
//
//     gⱼ(T) + ln(nⱼP/(n·p°)) + ln φⱼ = Σₖ cₖⱼπₖ,   C·n = C·n₀,
//
// and keeps it as anything moves, which is linear in the moves: for
// xⱼ = ∂nⱼ/nⱼ, so that a species at 1e-30 mol is as well conditioned as any,
//
//     xⱼ + Σₗ (n·∂ln φⱼ/∂nₗ − 1)·(nₗ/n)·xₗ − Σₖ cₖⱼ ∂πₖ
//         = (h̄ⱼ/RT²)·∂T − (∂ln φⱼ/∂P + 1/P)·∂P,
//     Σⱼ cₖⱼnⱼxⱼ = Σⱼ cₖⱼ ∂n₀ⱼ.
//
// h̄ⱼ is the partial molar enthalpy, g's slope being −h°/RT². The same holds
// for an equilibrium over chosen reactions, C what they conserve: the
// potentials take up whatever the reactions don't see.

// Moves is how the feed, T and P move, a column for each of m things.
pub struct Moves {
pub:
	n []f64 // the feed's amounts: a row of m for each species
	t []f64
	p []f64
}

// Appears is a species that begins to be, with what the feed had none of: an
// element, say. How much of which species it makes at first isn't linear.
pub struct Appears {
	Error
pub:
	name string
}

// msg says which.
pub fn (e Appears) msg() string {
	return 'its feed has nothing that makes ${e.name} yet'
}

// gibbs_moves is how gibbs' answer n moves, in the shape of Moves.n.
pub fn gibbs_moves(m Mixture, t f64, p f64, n0 []f64, inert []int, n []f64, by Moves) ![]f64 {
	rows := element_rows(m, inert)!
	return m.moved(rows, active_rows(rows, [], n0), t, p, n, by)!
}

// over_reactions_moves is how over_reactions' answer n moves, each reaction's
// K from its Gibbs energies (ln_k_gibbs).
pub fn over_reactions_moves(m Mixture, reactions []kinetics.Reaction, t f64, p f64, n0 []f64, n []f64, by Moves) ![]f64 {
	mut nu := [][]f64{}
	for r in reactions {
		mut row := []f64{len: m.species.len}
		for j, k in r.species {
			row[k] = r.nu[j]
		}
		nu << row
	}
	rows := conserved(nu, m.species.len)
	return m.moved(rows, active_rows(rows, element_rows(m, [])!, n0), t, p, n, by)!
}

fn (m Mixture) moved(rows [][]f64, cons Constraints, t f64, p f64, n []f64, by Moves) ![]f64 {
	s, w := m.species.len, by.t.len
	a, c := cons.active.len, cons.rows.len
	total := numeric.sum(n)
	mut out := []f64{len: s * w}
	// A species the feed lacks passes through as it comes, if nothing makes it
	// or takes it.
	mut passing := []int{}
	for j in 0 .. s {
		if j in cons.active || by.n[j * w..(j + 1) * w].all(it == 0.0) {
			continue
		}
		if !rows.any(it[j] != 0.0 && it.filter(it != 0.0).len == 1) {
			return Appears{
				name: m.species[j].name
			}
		}
		passing << j
		for q in 0 .. w {
			out[j * w + q] = by.n[j * w + q]
		}
	}
	mut d := thermo.LnPhiDerivs{
		dt: []f64{len: s}
		dp: []f64{len: s}
		dn: []f64{len: s * s}
	}
	if model := m.model {
		d = thermo.ln_phi_derivs(model, thermo.solve_tp(model, t, p, n, .stable)!)
	}
	size := a + c
	mut k := []f64{len: size * size}
	mut rhs := [][]f64{len: w, init: []f64{len: size}}
	for q, j in cons.active {
		for l, i in cons.active {
			k[q * size + l] = (d.dn[j * s + i] - 1.0) * n[i] / total
		}
		k[q * size + q] += 1.0
		for r, row in cons.rows {
			k[q * size + a + r] = -row[q]
		}
		// A species held alone has a potential of its own, and no need of an
		// enthalpy.
		mut h := 0.0
		if gas := m.species[j].gas {
			if dhf := gas.dhf {
				h = dhf + gas.cp.int_cp(thermo.t_ref, t)
			}
		}
		for x in 0 .. w {
			rhs[x][q] = (h / (thermo.r_gas * t * t) - d.dt[j]) * by.t[x] - (d.dp[j] + 1.0 / p) * by.p[x]
			for i in passing {
				rhs[x][q] -= (d.dn[j * s + i] - 1.0) / total * by.n[i * w + x]
			}
		}
	}
	for r, row in cons.rows {
		// Each over its largest term, so that a scarce element's is one like
		// any other.
		mut most := 0.0
		for q, j in cons.active {
			most = math.max(most, math.abs(row[q] * n[j]))
		}
		for q, j in cons.active {
			k[(a + r) * size + q] = row[q] * n[j] / most
			for x in 0 .. w {
				rhs[x][a + r] += row[q] * by.n[j * w + x] / most
			}
		}
	}
	lu := numeric.lu_factor(k, size) or {
		return fail(.not_converged, "the answer's slopes are singular: ${err.msg()}")
	}
	for x in 0 .. w {
		y := lu.solve(rhs[x]) or { return fail(.not_converged, err.msg()) }
		for q, j in cons.active {
			out[j * w + x] = n[j] * y[q]
		}
	}
	return out
}
