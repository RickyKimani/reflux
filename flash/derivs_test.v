// M13 step 1's checks: a flash's exact derivatives, held against differences
// of the flash itself, and against what its phases must conserve.
module flash_test

import components
import flash { Held }
import math
import numeric
import thermo

// Case is a fluid and a state its flashes are taken at.
struct Case {
	name   string
	fl     thermo.Fluid
	z      []f64
	t      f64
	p      f64
	phases int
	held   [][2]Held
}

const gas = ['methane', 'propane', 'n-pentane']
const gas_z = [0.7, 0.2, 0.1]

const by_pt = [Held.p, .t]!
const by_ph = [Held.p, .h]!
const by_ps = [Held.p, .s]!
const by_pb = [Held.p, .beta]!
const by_tb = [Held.t, .beta]!
const by_tv = [Held.t, .v]!
const by_uv = [Held.u, .v]!

// Each kind of flash on a cubic's phases, and on each other family's the
// kinds its own terms could show in: CPA's at T and P alone, each of its flashes
// taking ten times a cubic's.
fn cases() ![]Case {
	db := components.load_default()!
	pr := db.fluid(.pr, gas)!
	wine := db.gamma_phi(['ethanol', 'water'])!.fluid
	dry := db.gamma_phi(['ethanol', 'water'], poynting: false)!.fluid
	split := db.gamma_phi(['1-butanol', 'water'])!.fluid
	wet := db.fluid(.pr, ['methane', 'n-hexane', 'water'])!
	return [
		Case{'PR gas', pr, gas_z, 400.0, 30e5, 1, [by_pt, by_ph, by_ps, by_tv, by_uv]},
		Case{'PR liquid', pr, gas_z, 170.0, 60e5, 1, [by_ph]},
		Case{'PR split', pr, gas_z, 230.0, 30e5, 2, [by_pt, by_ph, by_ps, by_pb, by_tb, by_tv,
			by_uv]},
		Case{'PR three phases', wet, [0.3, 0.3, 0.4], 300.0, 10e5, 3, [by_pt, by_ph]},
		Case{'NRTL liquid', wine, [0.3, 0.7], 300.0, 101325.0, 1, [by_pt, by_ph, by_ps]},
		Case{'NRTL split', wine, [0.3, 0.7], 356.0, 101325.0, 2, [by_pt, by_ph, by_ps, by_pb, by_tb]},
		Case{'NRTL without Poynting', dry, [0.3, 0.7], 356.0, 101325.0, 2, [by_ph, by_ps, by_tb]},
		Case{'NRTL two liquids', split, [0.2, 0.8], 320.0, 101325.0, 2, [by_pt, by_ph]},
		Case{'CPA split', db.cpa(['methanol', 'water'])!.fluid, [0.4, 0.6], 350.0, 1e5, 2, [by_pt]},
		Case{'LKP split', db.lkp(gas)!.fluid, gas_z, 230.0, 30e5, 2, [by_ph, by_pb]},
	]
}

// total is the whole's value of what's held, per mole.
fn total(fl thermo.Fluid, r flash.FlashResult, held Held) f64 {
	mut out := 0.0
	for ph in r.phases {
		pr := fl.props(ph.state)
		out += ph.fraction * match held {
			.h { pr.h }
			.s { pr.s }
			.v { ph.state.v }
			.u { pr.u }
			else { 0.0 }
		}
	}
	return match held {
		.t { r.t }
		.p { r.p }
		.beta { r.beta }
		else { out }
	}
}

// solve is the flash that holds these two at a and b, totals of all of n,
// started from t0. The differences' own needn't be verified: the answer they
// surround is.
fn solve(fl thermo.Fluid, held [2]Held, n []f64, a f64, b f64, t0 f64, p0 f64, verify bool) !flash.FlashResult {
	f := numeric.sum(n)
	z := n.map(it / f)
	m := fl.model
	if held == by_pt {
		return flash.pt(m, b, a, z, verify: verify)
	}
	if held == by_ph {
		return flash.ph(fl, a, b / f, z, estimate: t0, etol: 1e-12, verify: verify)
	}
	if held == by_ps {
		return flash.ps(fl, a, b / f, z, estimate: t0, etol: 1e-12, verify: verify)
	}
	if held == by_pb {
		return flash.pvf(m, a, b, z, estimate: t0, verify: verify)
	}
	if held == by_tb {
		return flash.tvf(m, a, b, z, estimate: p0, verify: verify)
	}
	if held == by_tv {
		return flash.tv(fl.helmholtz()!, a, b / f, z)
	}
	if held == by_uv {
		return flash.uv(fl, a / f, b / f, z)
	}
	return error('no flash holds ${held}')
}

// answer is everything the tangents are of, as one list: T, P and each
// phase's amounts, fractions, enthalpy, volume and entropy. A phase of no
// moles has its fractions alone.
fn answer(fl thermo.Fluid, r flash.FlashResult, f f64) []f64 {
	mut out := [r.t, r.p]
	for ph in r.phases {
		out << ph.state.n.map(it * ph.fraction * f)
		out << ph.state.n
		pr := fl.props(ph.state)
		out << pr.h * ph.fraction * f
		out << ph.state.v * ph.fraction * f
		out << pr.s * ph.fraction * f
	}
	return out
}

fn column(g flash.Tangents, nc int, j int) []f64 {
	mut out := [g.t[j], g.p[j]]
	for ph in g.phases {
		for i in 0 .. nc {
			out << ph.n[i * g.m + j]
		}
		for i in 0 .. nc {
			out << ph.x[i * g.m + j]
		}
		out << ph.h[j]
		out << ph.v[j]
		out << ph.s[j]
	}
	return out
}

// identity is what's given moving one at a time: each amount, then each of
// the two held.
fn identity(nc int) flash.Moves {
	m := nc + 2
	mut n := []f64{len: nc * m}
	for i in 0 .. nc {
		n[i * m + i] = 1.0
	}
	return flash.Moves{
		n:      n
		first:  []f64{len: m, init: if index == nc { 1.0 } else { 0.0 }}
		second: []f64{len: m, init: if index == nc + 1 { 1.0 } else { 0.0 }}
	}
}

// off is how far a flash's tangents are from its own differences, each over
// the larger of itself and a hundredth of its answer over what moved.
fn off(c Case, held [2]Held, f f64) !f64 {
	fl, nc := c.fl, c.z.len
	r0 := flash.pt(fl.model, c.t, c.p, c.z)!
	assert r0.phases.len == c.phases, '${c.name}: ${r0.phases.len} phases'
	n := c.z.map(it * f)
	size := fn [f] (h Held) f64 {
		return if h in [.h, .s, .v, .u] { f } else { 1.0 }
	}
	a, b := total(fl, r0, held[0]) * size(held[0]), total(fl, r0, held[1]) * size(held[1])
	return against(c.name, fl, held, n, a, b, r0.t, r0.p, 0.0)!
}

// against is off for amounts n and values a and b held. The differences are
// Richardson's, on h and h/2, or one-sided for a component that isn't there,
// and where side is 1 or −1, for the second held.
fn against(name string, fl thermo.Fluid, held [2]Held, n []f64, a f64, b f64, t0 f64, p0 f64, side f64) !f64 {
	nc := n.len
	r := solve(fl, held, n, a, b, t0, p0, true)!
	f := numeric.sum(n)
	g := r.tangents(fl, f, held, identity(nc))!
	base := answer(fl, r, f)
	mut worst := 0.0
	for j in 0 .. nc + 2 {
		x := if j < nc {
			n[j]
		} else if j == nc {
			a
		} else {
			b
		}
		// A scale for the step where the value is near 0.
		span := if j < nc {
			if x > 0.0 { x } else { 0.3 * f }
		} else {
			q := held[j - nc]
			match q {
				.h, .u { math.max(math.abs(x), 1e4 * f) }
				.s { math.max(math.abs(x), 10.0 * f) }
				.beta { 1.0 }
				else { math.abs(x) }
			}
		}
		one_sided := if j == nc + 1 {
			side
		} else if j < nc && n[j] == 0.0 {
			1.0
		} else {
			0.0
		}
		h := 3e-4 * span
		ks := if one_sided == 0.0 {
			[1.0, -1.0, 0.5, -0.5]
		} else {
			[1.0, 0.5, 0.25, 0.0].map(it * one_sided)
		}
		mut at := [][]f64{}
		for k in ks {
			mut moved := n.clone()
			mut va, mut vb := a, b
			if j < nc {
				moved[j] += k * h
			} else if j == nc {
				va += k * h
			} else {
				vb += k * h
			}
			s := solve(fl, held, moved, va, vb, t0, p0, r.phases.len > 2)!
			at << answer(fl, s, numeric.sum(moved))
		}
		got := column(g, nc, j)
		for i, mine in got {
			if j < nc && n[j] == 0.0 && i >= 2 && (i - 2) % (2 * nc + 3) == 2 * nc + 2 {
				assert math.is_inf(mine, 1), "entropy's slope in a first trace: ${mine}"
				continue
			}
			assert math.is_finite(mine), '${name} ${held}: column ${j}, row ${i}: ${mine}'
			want := if one_sided == 0.0 {
				(4.0 * (at[2][i] - at[3][i]) - 0.5 * (at[0][i] - at[1][i])) / (3.0 * h)
			} else {
				// D(s) = f(s) − f(0) over s, extrapolated twice.
				s := one_sided * h
				d1, d2, d4 := (at[0][i] - at[3][i]) / s, (at[1][i] - at[3][i]) / (0.5 * s), (at[2][i] - at[3][i]) / (0.25 * s)
				(8.0 * d4 - 6.0 * d2 + d1) / 3.0
			}
			scale := math.max(math.abs(want), 0.01 * math.abs(base[i]) / span)
			e := if scale == 0.0 { math.abs(mine) } else { math.abs(mine - want) / scale }
			if !(e <= worst) {
				worst = e
			}
			if !(e <= 1e-4) {
				println('${name} ${held}: column ${j}, row ${i}: ${mine} against ${want}')
			}
		}
	}
	return worst
}

// Every flash's derivatives, in one phase, two and three, on each family of
// models, are its own differences' to what those are good to.
fn test_every_flash_against_its_differences() {
	mut worst := map[string]f64{}
	for c in cases()! {
		for held in c.held {
			k := '${held[0]}, ${held[1]}'
			worst[k] = math.max(worst[k], off(c, held, 2.5)!)
		}
	}
	println(worst)
	// NRTL's split at P and T is 1 K from its dew point, where the
	// differences' own truncation is 2e-7.
	for k, limit in {
		'p, t':    3e-7
		'p, h':    5e-8
		'p, s':    2e-8
		'p, beta': 5e-9
		't, beta': 5e-9
		't, v':    1e-9
		'u, v':    2e-9
	} {
		assert worst[k] <= limit, '${k}: ${worst[k]}'
	}
}

// What the phases gain adds up to what's given, for each component, and the
// whole's H and V move as the two held do.
fn test_what_moves_is_conserved() {
	mut worst := 0.0
	for c in cases()! {
		r := flash.pt(c.fl.model, c.t, c.p, c.z)!
		nc, m := c.z.len, c.z.len + 2
		for held in [by_pt, by_ph] {
			moves := identity(nc)
			g := r.tangents(c.fl, 3.0, held, moves)!
			for j in 0 .. m {
				for i in 0 .. nc {
					mut got := 0.0
					for ph in g.phases {
						got += ph.n[i * m + j]
					}
					mut size := 1.0
					for ph in g.phases {
						size = math.max(size, math.abs(ph.n[i * m + j]))
					}
					worst = math.max(worst, math.abs(got - moves.n[i * m + j]) / size)
				}
				if held[1] == .h {
					// To the rounding of its terms, partial molar enthalpies
					// of 1e5 J/mol.
					want := moves.second[j]
					mut size := 1e5
					for ph in g.phases {
						size = math.max(size, math.abs(ph.h[j]))
					}
					worst = math.max(worst, math.abs(g.h()[j] - want) / size)
				} else {
					assert g.t[j] == moves.second[j]
				}
				assert math.abs(g.p[j] - moves.first[j]) <= 1e-15 * math.abs(moves.first[j])
			}
		}
	}
	println('conserved to ${worst:.1e}')
	assert worst <= 1e-12
}

// A pure compound boils at one T: with P held its T doesn't move, and with
// H its vapour does. IF97's line is region 4's, off its own phases'
// Clapeyron slope by their inconsistency.
fn test_a_pure_compound_boiling() {
	db := components.load_default()!
	for name, fl in {
		'PR':       db.fluid(.pr, ['propane'])!
		'IAPWS-95': db.iapws95('water')!.fluid
		'IF97':     db.if97('water')!.fluid
		'γ–φ':      db.gamma_phi(['water'])!.fluid
	} {
		p0 := 2e5
		r := flash.pvf(fl.model, p0, 0.4, [1.0])!
		h := 2.5 * total(fl, r, .h)
		for held in [by_ph, by_pb, by_tb] {
			a := if held[0] == .p { p0 } else { r.t }
			b := if held[1] == .h { h } else { 0.4 }
			e := against('${name}', fl, held, [2.5], a, b, r.t, p0, 0.0)!
			println('${name}, ${held[0]}, ${held[1]}: ${e:.1e}')
			assert e <= 1e-7
		}
		g := r.tangents(fl, 2.5, by_ph, identity(1))!
		// Not the feed's amount, nor its enthalpy, moves T.
		assert g.t[0] == 0.0 && g.t[2] == 0.0
	}
}

// A bubble or a dew point is where one phase has no moles: its drop's
// fractions move with what's held, and by the vapour fraction itself the
// derivative is one side's, the drop growing.
fn test_a_bubble_and_a_dew_point() {
	db := components.load_default()!
	for name, fl in {
		'PR':   db.fluid(.pr, gas)!
		'NRTL': db.gamma_phi(['ethanol', 'water', '1-butanol'], ideal: true)!.fluid
	} {
		z := if name == 'PR' { gas_z } else { [0.3, 0.5, 0.2] }
		for beta in [0.0, 1.0] {
			p := if name == 'PR' { 20e5 } else { 1e5 }
			r := flash.pvf(fl.model, p, beta, z)!
			for held in [by_pb, by_tb] {
				a := if held[0] == .p { p } else { r.t }
				e := against(name, fl, held, z.map(it * 2.5), a, beta, r.t, r.p, if beta == 0.0 {
					1.0
				} else {
					-1.0
				})!
				println('${name}, β = ${beta}, ${held[0]}: ${e:.1e}')
				assert e <= 2e-7
			}
		}
	}
}

// A component that isn't there: its first trace is shared by the phases'
// totals over φ, whatever its size.
fn test_an_absent_component() {
	db := components.load_default()!
	fl := db.fluid(.pr, ['methane', 'n-pentane', 'propane'])!
	n := [1.5, 1.0, 0.0]
	for c in [[230.0, 30e5], [400.0, 5e5]] {
		r := flash.pt(fl.model, c[0], c[1], n.map(it / 2.5))!
		for held in [by_pt, by_ph] {
			b := if held[1] == .t { c[0] } else { 2.5 * total(fl, r, .h) }
			e := against('absent', fl, held, n, c[1], b, c[0], c[1], 0.0)!
			println('${r.phases.len} phases, ${held[1]}: ${e:.1e}')
			assert e <= 2e-7
		}
	}
	r := flash.pt(fl.model, 230.0, 30e5, [0.6, 0.4, 0.0])!
	if _ := r.tangents(fl, 1.0, by_ps, identity(3)) {
		assert false, "entropy's slope in a first trace is infinite"
	} else {
		assert err.msg().contains("component 2 isn't there"), err.msg()
	}
}

// A phase's ln f's are its own, not only right beside another phase's: a
// mole's move with P by its volume over RT, whatever the model.
fn test_a_phase_by_itself() {
	for c in cases()! {
		r := flash.pt(c.fl.model, c.t, c.p, c.z)!
		for ph in r.phases {
			if c.name == 'NRTL without Poynting' && ph.label != .vapor {
				// Its ln φ doesn't feel P, so its volume isn't in them.
				continue
			}
			d := flash.phase_derivs(c.fl, ph.state, 2.0, ph.label)!
			mut by_p := 0.0
			for i, x in ph.state.n {
				by_p += x * d.f_p[i]
			}
			v := ph.state.v / (thermo.r_gas * c.t)
			assert math.abs(by_p - v) <= 1e-9 * v, '${c.name}, ${ph.label}: ${by_p} against ${v}'
		}
	}
}

// A stream of 1e-12 mol/s has a kilomole's derivatives, but for its size.
fn test_a_small_stream() {
	db := components.load_default()!
	fl := db.fluid(.pr, gas)!
	r := flash.pt(fl.model, 230.0, 30e5, gas_z)!
	big := r.tangents(fl, 1e3, by_ph, identity(3))!
	small := r.tangents(fl, 1e-12, by_ph, identity(3))!
	for j in 0 .. 5 {
		// By an amount or an enthalpy T moves as 1/F; by P, not with F.
		k := if j == 3 { 1.0 } else { 1e-15 }
		assert math.abs(small.t[j] * k - big.t[j]) <= 1e-13 * math.abs(big.t[j])
	}
}

// edge says where the derivatives are one side's: a bubble point, a liquid
// that has just left a drum, two liquids that have just left a vapour; and
// nothing where every phase is well inside.
fn test_an_edge_is_said() {
	db := components.load_default()!
	fl := db.fluid(.pr, gas)!
	split := flash.pt(fl.model, 230.0, 30e5, gas_z)!
	assert split.edge(fl.model)! == ''
	assert flash.pt(fl.model, 400.0, 30e5, gas_z)!.edge(fl.model)! == ''
	bubble := flash.pvf(fl.model, 20e5, 0.0, gas_z)!
	assert bubble.edge(fl.model)!.starts_with('its vapour is just appearing at '), bubble.edge(fl.model)!
	for ph in split.phases {
		alone := flash.pt(fl.model, 230.0, 30e5, ph.state.n)!
		why := alone.edge(fl.model)!
		assert why.contains('just appearing at 230.00 K and 30 bar'), why
	}
	wet := db.fluid(.pr, ['methane', 'n-hexane', 'water'])!
	three := flash.pt(wet.model, 300.0, 10e5, [0.3, 0.3, 0.4])!
	assert three.phases.len == 3
	assert three.edge(wet.model)! == ''
	mut both := []f64{len: 3}
	for ph in three.phases {
		if ph.label != .vapor {
			for i in 0 .. 3 {
				both[i] += ph.fraction * ph.state.n[i]
			}
		}
	}
	liquids := flash.pt(wet.model, 300.0, 10e5, both)!
	assert liquids.edge(wet.model)!.contains('just appearing at 300.00 K and 10 bar')
	water := db.fluid(.pr, ['water'])!
	assert flash.pvf(water.model, 1e5, 0.5, [1.0])!.edge(water.model)! == ''
}

fn test_what_cannot_be_held_is_refused() {
	db := components.load_default()!
	fl := db.fluid(.pr, gas)!
	r := flash.pt(fl.model, 230.0, 30e5, gas_z)!
	one := flash.pt(fl.model, 400.0, 30e5, gas_z)!
	for why, got in {
		'p is held twice':                 refusal(r, fl, 1.0, [Held.p, .p]!, identity(3))
		'a vapour fraction is held of':    refusal(r, fl, 1.0, [Held.h, .beta]!, identity(3))
		'a vapour fraction is held of a':  refusal(one, fl, 1.0, by_pb, identity(3))
		'a flash of 0 mol':                refusal(r, fl, 0.0, by_pt, identity(3))
		'moves of 8 amounts and 4 values': refusal(r, fl, 1.0, by_pt, identity(2))
	} {
		assert got.contains(why), '${why}: ${got}'
	}
	// T and P together leave a boiling compound's vapour open.
	water := db.fluid(.pr, ['water'])!
	boiling := flash.pvf(water.model, 1e5, 0.5, [1.0])!
	got := refusal(boiling, water, 1.0, by_pt, identity(1))
	assert got.contains("what's held doesn't fix it"), got
}

fn refusal(r flash.FlashResult, fl thermo.Fluid, f f64, held [2]Held, moves flash.Moves) string {
	r.tangents(fl, f, held, moves) or { return err.msg() }
	return 'none'
}
