module flash

import math
import numeric
import quantity
import thermo

// A flow's state followed from place to place, by its pressure and enthalpy (M16's
// D13), each started from the last. A pipe asks for hundreds, a few kelvins or less
// apart, and proving one stable costs twice what finding it does: Michelsen's test starts
// from every phase there might be. So on the way only the phase nearest to appearing is
// looked for, from where it was last found; where there's none, the whole test is made
// again each time the state has moved a kelvin or so, well before one could appear; and
// two phases that share everything are taken as they are. Whoever follows proves the
// places it keeps, by kept, and begins again with every place proved where one isn't
// what was followed.

// Following is such a state.
pub struct Following {
	fl thermo.Fluid
	z  []f64
pub mut:
	last FlashResult
	// every is with every place proved.
	every bool
mut:
	// near is the composition of the phase nearest to appearing beside the one there is,
	// empty where every trial phase falls back to that one.
	near []f64
	// Where the whole test was last made.
	tested_t f64
	tested_p f64
	// The last place kept that was proved, and its phases.
	proved_t  f64
	proved_p  f64
	proved_as []Phase
	// How the one phase last found warms, from where it was: its molar enthalpy there, its
	// Cp and its Joule–Thomson coefficient; a Cp of 0 for none.
	was_h  f64
	was_cp f64
	was_mu f64
}

// look_t and look_p are how far a state may move, as shares of its T and P, before it's
// tested whole again where no phase is near. A trial phase that isn't the one there is
// comes with a tangent-plane distance of some 0.05 RT or more (a butane and propane
// liquid's vapour 0.07, 4 K before it boils), which takes about 0.5 % of T to use up, or
// 5 % of P.
const look_t = 3e-3
const look_p = 2e-2

// follow begins at a state, whatever flash gave it.
pub fn follow(fluid thermo.Fluid, from FlashResult) Following {
	fl := thermo.Fluid{
		...fluid
		model: thermo.for_one_thread(fluid.model)
	}
	return Following{
		fl:   fl
		z:    from.z
		last: from
	}
}

// look is the whole test of the one phase there is, for the phase nearest to appearing:
// whether it's stable.
fn (mut f Following) look(t f64, p f64) !bool {
	s := stability(f.fl.model, t, p, f.z)!
	f.near = []f64{}
	f.tested_t, f.tested_p = t, p
	mut least := math.inf(1)
	for x in s.trials {
		if !x.trivial && x.converged && x.tm < least {
			least = x.tm
			f.near = x.w.clone()
		}
	}
	return s.stable
}

// kept is the state at a place whoever follows keeps: ph's, and with its phases proved
// but where they're those of the last place proved, within look_t and look_p. It's an
// error where they aren't what was followed.
pub fn (mut f Following) kept(p f64, h f64) !FlashResult {
	by := f.ph(p, h)!
	if f.every {
		return by
	}
	if math.abs(by.t / f.proved_t - 1.0) <= look_t && math.abs(by.p / f.proved_p - 1.0) <= look_p
		&& same_phases(by, f.proved_as) {
		return by
	}
	// One phase is proved as it stands, by the whole test. Two are flashed again.
	alone := by.phases.len == 1
	if alone && !f.look(by.t, by.p)! {
		return error('it splits at ${quantity.said(by.t, .temperature)} and ${quantity.said(by.p, .pressure)}, and was followed as one phase')
	}
	r := if alone { by } else { f.proved(p, h)! }
	if !same_phases(r, by.phases) {
		return error('it has ${r.phases.len} phases, and not the ${by.phases.len} it was followed with')
	}
	f.proved_t, f.proved_p, f.proved_as = r.t, r.p, r.phases
	return r
}

fn same_phases(r FlashResult, phases []Phase) bool {
	if r.phases.len != phases.len {
		return false
	}
	for k, x in r.phases {
		if x.label != phases[k].label {
			return false
		}
	}
	return true
}

// ph is the state at a pressure and an enthalpy, J/mol.
pub fn (mut f Following) ph(p f64, h f64) !FlashResult {
	if f.every {
		return f.proved(p, h)!
	}
	if f.last.phases.len == 1 {
		if r := f.one_phase(p, h) {
			f.last = r
			return r
		}
	}
	return f.held(p, h, f.last.phases.len > 1)!
}

// proved is ph with its phases proved stable.
fn (mut f Following) proved(p f64, h f64) !FlashResult {
	return f.held(p, h, false)!
}

// ended is the state at the last place, which is a stream's: ph's where a flash there that
// knows nothing of the place before finds the same, and that flash's by P and enthalpy
// where it doesn't. One compound boiling has every share of vapour at one T, so it's the
// second's.
pub fn (mut f Following) ended(p f64, h f64) !FlashResult {
	by := f.ph(p, h)!
	if r := pt(f.fl.model, by.t, p, f.z) {
		mut off := 0.0
		if same_phases(r, by.phases) {
			for k, x in r.phases {
				off = math.max(off, math.abs(x.fraction - by.phases[k].fraction))
			}
			if off <= 1e-7 {
				return by
			}
		}
	}
	return ph(f.fl, p, h, f.z, estimate: by.t)!
}

fn (mut f Following) held(p f64, h f64, trusted bool) !FlashResult {
	r := f.last.settling(f.fl, Hold{f.z, [.h, .p]!, h, p}, trusted) or {
		ph(f.fl, p, h, f.z,
			estimate: f.last.t
		)!
	}
	if r.phases.len == 1 && f.last.phases.len > 1 {
		// What has just gone is the first to come back.
		mut gone := f.last.phases[0]
		for x in f.last.phases {
			if x.label != r.phases[0].label {
				gone = x
			}
		}
		f.near = normalised(gone.state.n)
	}
	f.last = r
	f.was_cp = 0.0
	return r
}

// one_phase is the state with the one phase it had, or none where that may not be all.
fn (mut f Following) one_phase(p f64, h f64) ?FlashResult {
	m := f.fl.model
	root := if f.last.phases[0].label == .vapor { thermo.Root.vapor } else { thermo.Root.liquid }
	// It starts where the last place's Cp and Joule–Thomson coefficient put it.
	mut t := f.last.t
	if f.was_cp > 0.0 {
		by := (h - f.was_h) / f.was_cp + f.was_mu * (p - f.last.p)
		t += math.max(-0.1 * t, math.min(0.1 * t, by))
	}
	mut st := thermo.State{}
	mut warm := thermo.Props{}
	for tried in 0 .. 20 {
		st = m.phase(t, p, f.z, root) or { return none }
		x := f.fl.heat(st)
		off := h - x.h
		warm = x
		if math.abs(off) <= holding_tol * thermo.r_gas * t {
			break
		}
		if tried == 19 || !(x.cp > 0.0) || !math.is_finite(off) {
			return none
		}
		t += math.max(-0.1 * t, math.min(0.1 * t, off / x.cp))
	}
	// The same root as the stable one, which is all a pure compound has to be told by.
	best := m.phase(t, p, f.z, .stable) or { return none }
	if !(math.abs(best.v / st.v - 1.0) <= 1e-6) || f.appears(st) {
		return none
	}
	f.was_h, f.was_cp, f.was_mu = warm.h, warm.cp, warm.mu_jt
	return labelled(m, t, p, f.z, [st], [1.0], .newton, 0, Stability{
		stable: true
	}) or { return none }
}

// appears is whether the phase nearest to appearing does, or may: Michelsen's
// tangent-plane test by substitution, from where that phase was last.
fn (mut f Following) appears(st thermo.State) bool {
	if f.near.len == 0 {
		if math.abs(st.t / f.tested_t - 1.0) <= look_t && math.abs(st.p / f.tested_p - 1.0) <= look_p {
			return false
		}
		return !(f.look(st.t, st.p) or { return true })
	}
	mut w := f.near.clone()
	for _ in 0 .. 40 {
		x := f.fl.model.phase(st.t, st.p, w, .stable) or { return true }
		mut next := []f64{len: w.len}
		for i, z in f.z {
			if z > 0.0 {
				next[i] = z * math.exp(st.ln_phi[i] - x.ln_phi[i])
			}
		}
		total := numeric.sum(next)
		mut moved, mut apart := 0.0, 0.0
		for i in 0 .. w.len {
			next[i] /= total
			moved += math.abs(next[i] - w[i])
			apart += math.abs(next[i] - f.z[i])
		}
		w = next.clone()
		if !math.is_finite(total) {
			return true
		}
		if apart <= 1e-3 {
			// It's the phase that's there: there may be another.
			return !(f.look(st.t, st.p) or { return true })
		}
		// The distance is stationary in the trial phase, so a rough one tells it from 0 well.
		if moved <= 1e-8 || (moved <= 1e-4 && 1.0 - total > 1e-3) {
			f.near = w.clone()
			return 1.0 - total < -1e-10
		}
	}
	return true
}
