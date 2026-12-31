module flash

import math
import numeric
import quantity
import thermo

// A flash's exact derivatives (M13 step 1), by the implicit function
// theorem. One square linear system serves every kind of flash. Its
// unknowns are each phase's amounts, T and ln P; its rows are
//
// - equal fugacities: ln fᵢ of each later phase less the first's, 0;
// - each component's balance, Σₖ nᵢₖ = nᵢ;
// - the two specifications, which alone tell a PT flash from a PH, a PS or a
//   vapour-fraction one.
//
// At the answer its rows hold, so when what the flash is given moves, the
// unknowns move by the system's solution for that. The derivatives follow
// the phases the answer has (M13's D7): where one is just appearing they're
// one side's, and edge says so.

// Held is what one of a flash's two specifications holds, of the whole
// answer.
pub enum Held {
	t    // K
	p    // Pa
	h    // the whole's enthalpy, J, or W for a stream's
	s    // the whole's entropy, J/K
	v    // the whole's volume, m³
	u    // the whole's internal energy, J
	beta // the vapour's share of the moles
}

// Moves is what a flash is given, moving with m things at once, a column for
// each: the feed's amounts (nc rows of m, row by row) and the two
// specifications' values.
pub struct Moves {
pub:
	n      []f64
	first  []f64
	second []f64
}

// Tangents is how a flash's answer moves, a column for each of m things.
pub struct Tangents {
pub:
	m      int
	t      []f64          // K
	p      []f64          // Pa
	phases []PhaseTangent // in the order of the result's phases
}

// PhaseTangent is how one phase of it moves: its amounts, its enthalpy,
// entropy and volume, all of it, and its mole fractions. A phase of no moles
// doesn't move, but where the vapour fraction is held: there it's the
// bubble's or the dew's first drop, whose fractions move, and whose amount
// moves with the vapour fraction held.
pub struct PhaseTangent {
pub mut:
	n []f64 // nc rows of m
	x []f64 // nc rows of m
	h []f64
	s []f64 // infinite where a component that isn't there begins to be
	v []f64
}

// h is how the whole's enthalpy moves.
pub fn (g Tangents) h() []f64 {
	mut out := []f64{len: g.m}
	for ph in g.phases {
		for j, x in ph.h {
			out[j] += x
		}
	}
	return out
}

// s is how the whole's entropy moves.
pub fn (g Tangents) s() []f64 {
	mut out := []f64{len: g.m}
	for ph in g.phases {
		for j, x in ph.s {
			out[j] += x
		}
	}
	return out
}

// v is how the whole's volume moves.
pub fn (g Tangents) v() []f64 {
	mut out := []f64{len: g.m}
	for ph in g.phases {
		for j, x in ph.v {
			out[j] += x
		}
	}
	return out
}

// PhaseDerivs is one phase at (T, P, n) with its first derivatives, all
// extensive but the partial molar ones and ln f's.
pub struct PhaseDerivs {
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
	s_n    []f64 // ∞ where there's none of a component
	v_n    []f64
	ln_phi []f64
	// ln f's: in T, in P, and in each amount without its own 1/nᵢ.
	f_t []f64
	f_p []f64
	f_n []f64 // nc×nc
}

// phase_derivs is a solved phase of one mole, taken total times. H and S
// move with P by the volume, V − T·∂V/∂T and −∂V/∂T, as every model whose ln φ
// feels the pressure through its volume has them. One whose ln φ doesn't
// (thermo.OwnVolumes, a γ–φ liquid without Poynting's term) has an H and an
// S that don't either.
pub fn phase_derivs(fl thermo.Fluid, st thermo.State, total f64, label thermo.PhaseLabel) !PhaseDerivs {
	d := fl.model.ln_phi_derivs(st)!
	pr := fl.props(st)
	res := fl.model.phase_residual(st)
	t, p, rt := st.t, st.p, thermo.r_gas * st.t
	nc := st.n.len
	mut h_n := []f64{len: nc}
	mut s_n := []f64{len: nc}
	mut v_n := []f64{len: nc}
	mut f_n := []f64{len: nc * nc}
	for i, ig in fl.ideal {
		h_ig := (ig.dhf or { 0.0 }) + ig.cp.int_cp(thermo.t_ref, t)
		s_ig := (ig.s0 or { 0.0 }) + ig.cp.int_cp_over_t(thermo.t_ref, t)
		h_n[i] = h_ig - rt * t * d.dt[i]
		s_n[i] = s_ig - thermo.r_gas * (math.log(st.n[i] * p / thermo.p_ref) + st.ln_phi[i] + t * d.dt[i])
		v_n[i] = rt * (d.dp[i] + 1.0 / p)
		for j in 0 .. nc {
			// One compound's ln φ has no composition to move with.
			dn := if nc == 1 { 0.0 } else { d.dn[i * nc + j] }
			f_n[i * nc + j] = (dn - 1.0) / total
		}
	}
	mut h_p, mut s_p := st.v - t * res.dv_dt, -res.dv_dt
	m := fl.model
	if m is thermo.OwnVolumes {
		if own := m.own_volumes(st) {
			h_p, s_p, v_n = 0.0, 0.0, own.clone()
		}
	}
	return PhaseDerivs{
		label:  label
		n:      st.n.map(it * total)
		total:  total
		h:      pr.h * total
		s:      pr.s * total
		v:      st.v * total
		h_t:    pr.cp * total
		h_p:    h_p * total
		s_t:    pr.cp / t * total
		s_p:    s_p * total
		v_t:    res.dv_dt * total
		v_p:    total / res.dp_dv
		h_n:    h_n
		s_n:    s_n
		v_n:    v_n
		ln_phi: st.ln_phi
		f_t:    d.dt
		f_p:    d.dp.map(it + 1.0 / p)
		f_n:    f_n
	}
}

// Response is the system at an answer, factored: what each move is solved
// on. It's for one mole of feed, so a small stream is no worse conditioned
// than a large one.
struct Response {
	nc     int
	phases []PhaseDerivs
	// which is each phase's place in the result, and drop the place in
	// phases of the first drop of a held bubble or dew point, or −1.
	which []int
	drop  int
	held  [2]Held
	t     f64
	p     f64
	beta  f64
	lu    numeric.LU
	scale []f64 // each row's: 1 over its largest entry
}

// tangents is how the answer moves when what it was given does: a flash of
// total moles that held these two of its whole's. Amounts and totals are of
// all of it, as a stream's are.
pub fn (r FlashResult) tangents(fl thermo.Fluid, total f64, held [2]Held, moves Moves) !Tangents {
	nc, m := r.z.len, moves.first.len
	if moves.n.len != nc * m || moves.second.len != m {
		return fail(.bad_input, 'moves of ${moves.n.len} amounts and ${moves.second.len} values for ${nc} components and ${m} columns')
	}
	if !(total > 0.0) || !math.is_finite(total) {
		return fail(.bad_input, "a flash of ${quantity.figures(total, 6)} mol has no derivatives of its own: an empty stream's are its state's, per mole")
	}
	s := r.response(fl, held)!
	if .s in held {
		for i in 0 .. nc {
			if r.z[i] == 0.0 && moves.n[i * m..(i + 1) * m].any(it != 0.0) {
				return fail(.bad_input, "component ${i} isn't there, and entropy's slope in its first trace is infinite")
			}
		}
	}
	at := s.phases.len * nc
	mut t := []f64{len: m}
	mut p := []f64{len: m}
	mut phases := []PhaseTangent{len: r.phases.len, init: PhaseTangent{
		n: []f64{len: nc * m}
		x: []f64{len: nc * m}
		h: []f64{len: m}
		s: []f64{len: m}
		v: []f64{len: m}
	}}
	mut b := []f64{len: at + 2}
	mut x := []f64{len: at + 2}
	for j in 0 .. m {
		for i in 0 .. at + 2 {
			b[i] = 0.0
		}
		mut d_beta := 0.0
		for q, move in [moves.first[j], moves.second[j]] {
			match held[q] {
				.t, .p { b[at + q] = move }
				.beta { d_beta = move }
				else { b[at + q] = move / total }
			}
			if held[q] == .beta && s.drop < 0 {
				b[at + q] = move
			}
		}
		// What the drop takes, the other phase gives up.
		take := if s.drop >= 0 && s.phases[s.drop].label != .vapor { -d_beta } else { d_beta }
		for i in 0 .. nc {
			b[at - nc + i] = moves.n[i * m + j] / total
			if s.drop >= 0 {
				b[at - nc + i] -= s.phases[s.drop].n[i] * take
			}
		}
		for i in 0 .. at + 2 {
			b[i] *= s.scale[i]
		}
		s.lu.solve_into(b, mut x)!
		t[j] = x[at]
		p[j] = x[at + 1] * r.p
		for k, ph in s.phases {
			w := s.which[k]
			dn := x[k * nc..(k + 1) * nc].clone()
			moved := numeric.sum(dn)
			for i in 0 .. nc {
				phases[w].x[i * m + j] = (dn[i] - ph.n[i] / ph.total * moved) / ph.total
			}
			if k == s.drop {
				for i in 0 .. nc {
					phases[w].n[i * m + j] = total * take * ph.n[i]
				}
				phases[w].h[j] = total * take * ph.h
				phases[w].s[j] = total * take * ph.s
				phases[w].v[j] = total * take * ph.v
				continue
			}
			mut h, mut v := ph.h_t * t[j] + ph.h_p * p[j], ph.v_t * t[j] + ph.v_p * p[j]
			mut entropy := ph.s_t * t[j] + ph.s_p * p[j]
			for i in 0 .. nc {
				phases[w].n[i * m + j] = total * dn[i]
				h += ph.h_n[i] * dn[i]
				v += ph.v_n[i] * dn[i]
				if dn[i] != 0.0 {
					entropy += ph.s_n[i] * dn[i]
				}
			}
			phases[w].h[j] = total * h
			phases[w].s[j] = total * entropy
			phases[w].v[j] = total * v
		}
	}
	return Tangents{
		m:      m
		t:      t
		p:      p
		phases: phases
	}
}

// response builds the system and factors it.
fn (r FlashResult) response(fluid thermo.Fluid, held [2]Held) !Response {
	fl := thermo.Fluid{
		...fluid
		model: thermo.for_one_thread(fluid.model)
	}
	nc := r.z.len
	mut phases := []PhaseDerivs{}
	mut which := []int{}
	mut drop := -1
	for k, ph in r.phases {
		if ph.fraction > 0.0 {
			phases << phase_derivs(fl, ph.state, ph.fraction, ph.label)!
			which << k
		} else if .beta in held {
			drop = phases.len
			phases << phase_derivs(fl, ph.state, 1.0, ph.label)!
			which << k
		}
	}
	if held[0] == held[1] {
		return fail(.bad_input, '${held[0]} is held twice')
	}
	if .beta in held && (phases.len < 2 || (held[0] !in [.t, .p] && held[1] !in [.t, .p])) {
		return fail(.bad_input, 'a vapour fraction is held of a vapour and a liquid, with T or P')
	}
	size := phases.len * nc + 2
	a, scale := equations(fl.model, phases, held, drop, r.t, r.p, r.beta)!
	lu := numeric.lu_factor(a, size) or {
		return fail(.no_convergence, "the answer at ${quantity.said(r.t, .temperature)} and ${quantity.said(r.p, .pressure)} has no derivatives: what's held doesn't fix it (${err.msg()})")
	}
	return Response{
		nc:     nc
		phases: phases
		which:  which
		drop:   drop
		held:   held
		t:      r.t
		p:      r.p
		beta:   r.beta
		lu:     lu
		scale:  scale
	}
}

// equations is the system's matrix over (each phase's amounts, T, ln P), row by
// row as the top of this file has them, and 1 over each row's largest entry,
// which it's already multiplied by.
fn equations(m thermo.PhaseModel, phases []PhaseDerivs, held [2]Held, drop int, t f64, p f64, beta f64) !([]f64, []f64) {
	nc := phases[0].n.len
	np := phases.len
	at := np * nc
	size := at + 2
	mut a := []f64{len: size * size}
	for k in 1 .. np {
		if nc == 1 {
			if m is thermo.Saturates {
				// A pure model's own line (M5b's D13) stands for equal
				// fugacities, as it does in its flash.
				row := (k - 1) * size
				a[row + at] = m.saturation_slope(t)!
				a[row + at + 1] = -p
				continue
			}
		}
		for i in 0 .. nc {
			row := ((k - 1) * nc + i) * size
			one, two := phases[0], phases[k]
			if !(one.n[i] > 0.0) || !(two.n[i] > 0.0) {
				// None of it: a first trace is shared by the phases' totals
				// over φ, which is this row times that trace.
				big := math.max(one.ln_phi[i], two.ln_phi[i])
				a[row + k * nc + i] = math.exp(two.ln_phi[i] - big) / two.total
				a[row + i] = -math.exp(one.ln_phi[i] - big) / one.total
				continue
			}
			for j in 0 .. nc {
				a[row + k * nc + j] = two.f_n[i * nc + j]
				a[row + j] = -one.f_n[i * nc + j]
			}
			a[row + k * nc + i] += 1.0 / two.n[i]
			a[row + i] -= 1.0 / one.n[i]
			a[row + at] = two.f_t[i] - one.f_t[i]
			a[row + at + 1] = (two.f_p[i] - one.f_p[i]) * p
		}
	}
	for i in 0 .. nc {
		row := (at - nc + i) * size
		for k in 0 .. np {
			a[row + k * nc + i] = if k == drop { 0.0 } else { 1.0 }
		}
	}
	for q in 0 .. 2 {
		for j, x in held_row(held[q], phases, drop, p, beta) {
			a[(at + q) * size + j] = x
		}
	}
	mut scale := []f64{len: size}
	for i in 0 .. size {
		mut big := 0.0
		for j in 0 .. size {
			big = math.max(big, math.abs(a[i * size + j]))
		}
		if !(big > 0.0) || !math.is_finite(big) {
			return fail(.no_convergence, "the answer's derivatives can't be found: a row of them is ${big}")
		}
		scale[i] = 1.0 / big
		for j in 0 .. size {
			a[i * size + j] *= scale[i]
		}
	}
	return a, scale
}

// held_row is a specification's row over (each phase's amounts, T, ln P).
fn held_row(held Held, phases []PhaseDerivs, drop int, p f64, beta f64) []f64 {
	nc := phases[0].n.len
	at := phases.len * nc
	mut a := []f64{len: at + 2}
	match held {
		.t {
			a[at] = 1.0
		}
		.p {
			a[at + 1] = p
		}
		.beta {
			// The vapour's moles less β of all of them; at a bubble or a dew
			// point the drop stays a mole, only its fractions moving.
			for k, ph in phases {
				own := if ph.label == .vapor { 1.0 } else { 0.0 }
				for i in 0 .. nc {
					a[k * nc + i] = if drop >= 0 {
						if k == drop { 1.0 } else { 0.0 }
					} else {
						own - beta
					}
				}
			}
		}
		.h, .s, .v, .u {
			for k, ph in phases {
				dt, dp := match held {
					.h { ph.h_t, ph.h_p }
					.s { ph.s_t, ph.s_p }
					.v { ph.v_t, ph.v_p }
					else { ph.h_t - p * ph.v_t, ph.h_p - ph.v - p * ph.v_p }
				}
				a[at] += dt
				a[at + 1] += dp * p
				for i in 0 .. nc {
					a[k * nc + i] = match held {
						.h { ph.h_n[i] }
						.s {
							if ph.n[i] > 0.0 { ph.s_n[i] } else { 0.0 }
						}
						.v { ph.v_n[i] }
						else { ph.h_n[i] - p * ph.v_n[i] }
					}
				}
			}
		}
	}
	return a
}

// edge_tol is how near another phase, in tm, or in a phase's share of the
// moles, an answer is taken to be at its edge: a flash's own tolerance,
// 1e-12, times what the units between two flashes may lose.
pub const edge_tol = 1e-9

// edge is why the answer's derivatives are one side's alone (M13's D7), or
// '' where they aren't: a phase of it has just appeared or is about to go, or
// one it hasn't is about to appear, its tangent plane distance 0. The first
// is seen from the answer; the second takes a stability test of a split's
// first phase, and of a lone phase it's the flash's own.
pub fn (r FlashResult) edge(model thermo.PhaseModel) !string {
	at := 'at ${r.t:.2f} K and ${r.p / 1e5:.4g} bar'
	for ph in r.phases {
		if ph.fraction <= edge_tol {
			return 'its ${ph.label.name()} is just appearing ${at}'
		}
	}
	stab := if r.phases.len == 1 {
		r.stability
	} else if r.z.filter(it > 0.0).len == 1 {
		// A pure compound boiling has no third phase to gain, short of its
		// triple point.
		return ''
	} else {
		stability(model, r.t, r.p, r.phases[0].state.n)!
	}
	for tr in stab.trials {
		if tr.trivial || !tr.converged || math.abs(tr.tm) > edge_tol {
			continue
		}
		if r.phases[1..].any(same_phase(it.state.n, tr.w)) {
			continue
		}
		return 'another phase is just appearing ${at}'
	}
	return ''
}
