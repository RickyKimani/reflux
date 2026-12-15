module flash

import components
import math
import thermo

// invariant.v's state from a bracket about T*, on water and 1-butanol's
// heteroazeotrope at 1 atm (M12 step 15): an H inside the jump is the three
// phases at T*, and one outside it, above or below, is refused, a fraction
// from the balances not positive. components/three_phase_test.v holds the
// PH and PS flashes across the band, each answer checked from scratch.
fn test_an_invariant_state_is_inside_its_jump() {
	db := components.load_default()!
	gp := db.gamma_phi(['water', '1-butanol'])!.fluid
	fl := thermo.Fluid{
		...gp
		model: thermo.for_one_thread(gp.model)
	}
	z := [0.7, 0.3]
	p := 101325.0
	mut hs := []f64{}
	for t in [366.0, 366.5] {
		r := pt(fl.model, t, p, z)!
		mut h := 0.0
		for ph in r.phases {
			h += ph.fraction * fl.props(ph.state).h
		}
		hs << h
	}
	mid := ph(fl, p, 0.5 * (hs[0] + hs[1]), z)!
	assert mid.phases.len == 3
	// The PT flashes 1e-9 either side of T* are two liquids and a vapour
	// and liquid (the PT flash's switch is 3.2e-10 of T below T*, its
	// stability test's tolerance), as the search's own bracket, a few ulps
	// wide, is about T*. Much wider, and the liquid on both sides moves by
	// more than same_phase's 1e-6 (1e-6 of T: four phases).
	lo, hi := mid.t * (1.0 - 1e-9), mid.t * (1.0 + 1e-9)
	for h, inside in {
		0.5 * (hs[0] + hs[1]): true
		hs[0]:                 false
		hs[1]:                 false
	} {
		s := StateFlash{
			fl:      fl
			spec:    .h
			value:   h
			p:       p
			z:       z
			present: [0, 1]
			params:  StateParams{}
		}
		if r := s.invariant(lo, hi, 0) {
			assert inside, 'H = ${h} answered at ${r.t} K'
			// Newton's T* from this bracket's lo, to its convergence
			assert math.abs(r.t / mid.t - 1.0) <= 1e-12, '${r.t} ${mid.t}'
			assert r.phases.len == 3
		} else {
			assert !inside, 'H = ${h}: ${err.msg()}'
			assert err.msg().contains('outside the jump'), err.msg()
		}
	}
}
