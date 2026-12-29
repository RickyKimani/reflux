module main

import components
import flash
import math
import numeric
import spike.m13.phasediff
import thermo
import time

// watched is the vessel's state with each phase tested for stability on its
// own (Michelsen's trials): an unstable one gives a little of its trial phase
// as a new one, and Newton shares it out. A PT flash can't do this for two
// compounds: three phases are at one P for each T, so none ever shows them.
fn (k Vessel) watched(h Held, n []f64, u f64) !(Held, int) {
	mut now := h
	mut tests := 0
	for _ in 0 .. 8 {
		got := k.state(now, n, u, false)!
		mut add := []phasediff.Eval{}
		for i, ph in got.phases {
			x := ph.n.map(it / ph.total)
			s := flash.stability(k.fl.model, got.t, got.p, x)!
			tests++
			if s.stable {
				continue
			}
			trial := s.incipient() or { return error('unstable, with no trial') }
			// A hundredth of what the trial could take from it.
			mut most := math.inf(1)
			for j, w in trial.w {
				most = math.min(most, ph.n[j] / w)
			}
			amount := 0.01 * most
			for j, other in got.phases {
				add << if j == i {
					phasediff.evaluate(k.fl, got.t, got.p, []f64{len: n.len, init: ph.n[index] - amount * trial.w[index]},
						root_of(ph.label), ph.label)!
				} else {
					other
				}
			}
			has := got.phases.any(it.label == .vapor)
			made := if !has && k.light(got, trial.w) {
				thermo.PhaseLabel.vapor
			} else {
				thermo.PhaseLabel.liquid
			}
			add << phasediff.evaluate(k.fl, got.t, got.p, trial.w.map(it * amount), root_of(made),
				made)!
			break
		}
		if add.len == 0 {
			return got, tests
		}
		now = Held{
			t:      got.t
			p:      got.p
			phases: add
		}
	}
	return error('its phases come and go')
}

// light is whether a composition's stable phase here is a gas.
fn (k Vessel) light(h Held, w []f64) bool {
	st := k.fl.model.phase(h.t, h.p, w, .stable) or { return false }
	return st.v * h.p / (numeric.sum(w) * thermo.r_gas * h.t) > 0.5
}

// three heats a closed vessel of water and 1-butanol, in three phases, until
// a liquid has gone and the other is boiling away, and cools it back.
fn three() ! {
	db := components.load_default()!
	fl := db.gamma_phi(['water', '1-butanol'])!.fluid
	z := [0.8, 0.2]
	cold := flash.pt(fl.model, 360.0, 101325.0, z)!
	mut h0 := 0.0
	for ph in phasediff.of_flash(fl, cold, 1.0)! {
		h0 += ph.h
	}
	r := flash.ph(fl, 101325.0, h0 + 1.2e4, z)!
	first := phasediff.of_flash(fl, r, 1.0)!
	println('at 1 atm: ${r.t:.4f} K, ${first.map('${it.label} ${it.total:.3f} mol, x ${it.n[0] / it.total:.4f}').join('; ')}')
	mut phases := []phasediff.Eval{}
	mut n, mut u, mut v := [0.0, 0.0], 0.0, 0.0
	for ph in first {
		// 2 mol of vapour over 0.6 of the organic liquid and 3 of the aqueous.
		amount := match ph.label {
			.vapor { 2.0 }
			.liquid { 0.6 }
			else { 3.0 }
		}
		x := ph.n.map(it / ph.total)
		e := phasediff.evaluate(fl, r.t, r.p, x.map(it * amount), root_of(ph.label), ph.label)!
		phases << e
		n[0] += e.n[0]
		n[1] += e.n[1]
		u += e.h - r.p * e.v
		v += e.v
	}
	k := Vessel{fl, v}
	mut h := Held{r.t, r.p, phases, 0, 0}
	mut up := []Held{}
	t0 := time.sys_mono_now()
	mut steps, mut tests, mut was := 0, 0, phases.len
	points := 120
	for i in 0 .. 2 * points + 1 {
		j := if i <= points { i } else { 2 * points - i }
		du := 1000.0 * f64(j - 20) // J, first cooled below where it began
		mut made := 0
		h, made = k.watched(h, n, u + du)!
		tests += made
		steps += h.steps
		if h.phases.len != was || i == 0 || i == points {
			println('  ${if i <= points { 'heating' } else { 'cooling' }}, ${du / 1e3:.0f} kJ: ${h.phases.len} phases, T ${h.t:.4f} K, P ${h.p / 1e5:.5f} bar: ${h.phases.map('${it.label} ${it.total:.4f}').join(', ')}')
			was = h.phases.len
		}
		if i <= points {
			up << h
		} else {
			d := math.abs(h.t - up[j].t)
			if d > 1e-6 || h.phases.len != up[j].phases.len {
				println('  not the same state at ${du / 1e3:.0f} kJ: ${h.phases.len} phases at ${h.t:.5f} K, ${up[j].phases.len} at ${up[j].t:.5f} K')
			}
		}
	}
	println('${2 * points + 1} states, ${steps} Newton steps, ${tests} stability tests, ${f64(time.sys_mono_now() - t0) / 1e6:.0f} ms')
}
