import components
import flash
import math
import thermo

// A flow's state followed along a path of pressures and enthalpies (M16's step 12),
// against a flash at each place, which knows nothing of the place before.

fn enthalpy(fl thermo.Fluid, r flash.FlashResult) f64 {
	mut h := 0.0
	for x in r.phases {
		h += x.fraction * fl.props(x.state).h
	}
	return h
}

struct Trip {
	names []string
	z     []f64
	from  [2]f64 // K and Pa
	to    [2]f64
	kinds []string // the phases met, in order
}

// The state is a flash's all the way: through a dew point and a bubble point, both ways,
// past the critical point where a gas becomes a liquid with nothing between, and for one
// compound that boils.
fn test_a_path_is_its_flashes() {
	db := components.load_default()!
	for c in [
		Trip{['methane', 'propane', 'n-pentane'], [0.8, 0.15, 0.05], [340.0, 40e5]!, [
			260.0,
			35e5,
		]!, ['vapour', 'vapour liquid']},
		Trip{['methane', 'propane', 'n-pentane'], [0.8, 0.15, 0.05], [260.0, 35e5]!, [
			340.0,
			40e5,
		]!, ['vapour liquid', 'vapour']},
		Trip{['propane', 'n-butane'], [0.5, 0.5], [300.0, 12e5]!, [330.0, 9e5]!, ['liquid',
			'vapour liquid', 'vapour']},
		Trip{['methane', 'propane'], [0.6, 0.4], [250.0, 140e5]!, [480.0, 140e5]!, ['liquid', 'vapour']},
		Trip{['propane'], [1.0], [290.0, 10e5]!, [310.0, 9.5e5]!, ['liquid', 'vapour liquid', 'vapour']},
	] {
		fl := db.fluid(.pr, c.names)!
		start, end := flash.pt(fl.model, c.from[0], c.from[1], c.z)!, flash.pt(fl.model, c.to[0], c.to[1],
			c.z)!
		h0, h1 := enthalpy(fl, start), enthalpy(fl, end)
		mut f := flash.follow(fl, start)
		mut kinds := []string{}
		for k in 0 .. 81 {
			// There and a little back each time, as an integrator's stages go.
			for x in [f64(k) / 80.0, math.max(0.0, f64(k) - 0.7) / 80.0] {
				p, h := c.from[1] + x * (c.to[1] - c.from[1]), h0 + x * (h1 - h0)
				got, want := f.ph(p, h)!, flash.ph(fl, p, h, c.z)!
				what := '${c.names}, ${x}'
				kind := want.phases.map(it.label.name()).join(' ')
				assert got.phases.map(it.label.name()).join(' ') == kind, what
				assert math.abs(got.p - p) <= 1e-13 * p && math.abs(got.t - want.t) <= 1e-9 * want.t, '${what}: ${got.t} and ${want.t}'
				assert math.abs(enthalpy(fl, got) - h) <= 1e-9 * thermo.r_gas * got.t, what
				for i, a in got.phases {
					assert math.abs(a.fraction - want.phases[i].fraction) <= 1e-7, what
				}
				if kind !in kinds {
					kinds << kind
				}
			}
		}
		assert kinds == c.kinds, '${c.names}: ${kinds}'
	}
}

// A phase nobody was looking for isn't met on the way, and proving the place finds it: a
// wet gas with a little decane is nearest to its oil while it's hot, and it's water that
// comes out of it first.
fn test_a_phase_not_looked_for_is_proved() {
	db := components.load_default()!
	fl := db.fluid(.pr, ['methane', 'n-decane', 'water'])!
	z := [0.9535, 0.0065, 0.04]
	start := flash.pt(fl.model, 400.0, 40e5, z)!
	assert start.phases.len == 1
	wet := flash.pt(fl.model, 383.2, 40e5, z)!
	assert wet.phases.len == 2 && wet.phases[1].state.n[2] > 0.99
	h0, h1 := enthalpy(fl, start), enthalpy(fl, wet)
	mut f := flash.follow(fl, start)
	for k in 0 .. 21 {
		assert f.ph(40e5, h0 + (h1 - h0) * f64(k) / 20.0)!.phases.len == 1
	}
	got := f.ended(40e5, h1)!
	assert got.phases.len == 2 && math.abs(got.t - 383.2) <= 1e-7
	// With every place proved it's found on the way.
	mut g := flash.Following{
		...flash.follow(fl, start)
		every: true
	}
	assert g.ph(40e5, h0)!.phases.len == 1 && g.ph(40e5, h1)!.phases.len == 2
	// So does keeping it: what's kept is proved, and here it isn't what was followed.
	mut k := flash.follow(fl, start)
	assert k.kept(40e5, h0)!.phases.len == 1
	if _ := k.kept(40e5, h1) {
		assert false, 'a split gas was kept as one phase'
	} else {
		assert err.msg().starts_with('it splits at 38') && err.msg().ends_with('and was followed as one phase'), err.msg()
	}
	assert g.kept(40e5, h1)!.phases.len == 2
	// What has just gone is what's looked for next: the water, back 2 K after it went.
	mut w := flash.follow(fl, start)
	assert w.ph(40e5, h0)!.phases.len == 1
	w.last = wet
	assert w.ph(40e5, enthalpy(fl, flash.pt(fl.model, 385.2, 40e5, z)!))!.phases.len == 1
	assert w.ph(40e5, h1)!.phases.len == 2
}

// Where no phase is near, the whole test is made again once T or P has moved: a gas of propane
// and pentane at 1 bar is near nothing, and at 15 bar it's part liquid. Each goes there at one
// leap, the first at one T, where P alone says it has moved.
fn test_a_leap_past_where_a_phase_appears() {
	db := components.load_default()!
	for c in [
		Trip{['propane', 'n-pentane'], [0.3, 0.7], [400.0, 1e5]!, [400.0, 15e5]!, []},
		Trip{['methane', 'propane', 'n-pentane'], [0.8, 0.15, 0.05], [500.0, 35e5]!, [
			260.0,
			35e5,
		]!, []},
		Trip{['methane', 'propane', 'n-pentane'], [0.8, 0.15, 0.05], [340.0, 35e5]!, [
			240.0,
			35e5,
		]!, []},
	] {
		fl := db.fluid(.pr, c.names)!
		start := flash.pt(fl.model, c.from[0], c.from[1], c.z)!
		assert start.phases.len == 1
		// The gas as it would be there, if nothing came out of it.
		h := fl.props(fl.model.phase(c.to[0], c.to[1], c.z, .vapor)!).h
		mut f := flash.follow(fl, start)
		assert f.ph(c.from[1], enthalpy(fl, start))!.phases.len == 1
		got, want := f.ph(c.to[1], h)!, flash.ph(fl, c.to[1], h, c.z)!
		assert want.phases.len == 2 && got.phases.len == 2, '${c.names} from ${c.from}'
		assert math.abs(got.t - want.t) <= 1e-9 * want.t
	}
}

// Two liquids followed past where they boil stay two while they're followed, and proving
// the place finds the vapour, whatever was proved near it before.
fn test_two_phases_kept_are_proved() {
	db := components.load_default()!
	fl := db.fluid(.pr, ['water', 'n-hexane'])!
	p := 1.0e6
	// Where water and hexane boil together, and what boils off.
	mut cold, mut hot := 330.0, 450.0
	for _ in 0 .. 40 {
		mid := 0.5 * (cold + hot)
		if flash.pt(fl.model, mid, p, [0.5, 0.5])!.phases.any(it.label == .vapor) {
			hot = mid
		} else {
			cold = mid
		}
	}
	steam := flash.pt(fl.model, hot + 1e-6, p, [0.5, 0.5])!.phases.filter(it.label == .vapor)[0]
	total := steam.state.n[0] + steam.state.n[1]
	boiling := [steam.state.n[0] / total, steam.state.n[1] / total]
	for richer in [0.0, 0.02] {
		// By the vapour it makes, all of it goes at once. A little more water, and some is left.
		z := [boiling[0] + richer, boiling[1] - richer]
		liquids := flash.pt(fl.model, cold - 0.01, p, z)!
		assert liquids.phases.map(it.label) == [thermo.PhaseLabel.liquid, .liquid2]
		// A kelvin past it: nearer, no trial phase of the stability test finds the vapour.
		h := enthalpy(fl, liquids) + 300.0
		assert flash.ph(fl, p, h, z)!.phases.len == 3
		after := flash.pt(fl.model, hot + 0.3, p, z)!
		assert after.phases.len == if richer == 0.0 { 1 } else { 2 }
		mut f := flash.follow(fl, after)
		assert f.kept(p, enthalpy(fl, after))!.phases.len == after.phases.len
		f.last = liquids
		assert f.ph(p, h)!.phases.map(it.label) == [thermo.PhaseLabel.liquid, .liquid2]
		f.last = liquids
		if _ := f.kept(p, h) {
			assert false, 'two liquids that boil were kept as two'
		} else {
			assert err.msg() == 'it has 3 phases, and not the 2 it was followed with'
		}
	}
}
