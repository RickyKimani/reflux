module flowsheet

import thermo

// Tank mixes its inlets and holds what it mixes, open above its liquid (M13's D18).
// Steady, it's a mixer at a temperature or a duty: what comes in goes out. In a run
// its level moves.
pub struct Tank {
pub:
	name  string
	spec  FlashDrum // its inlets, T or duty, and P, as a flash drum's
	holds Holdup
}

// new_tank is a tank with its specification.
pub fn new_tank(name string, params DrumParams, holds Holdup) !Tank {
	// With its vessel, the drum it's calculated by may have no inlet.
	return Tank{name, new_flash_drum(name, DrumParams{
		...params
		holds: holds
	})!, holds}
}

// inlet_ports are in1, in2, and so on.
pub fn (t Tank) inlet_ports() []string {
	return t.spec.inlet_ports()
}

// outlet_ports is out.
pub fn (t Tank) outlet_ports() []string {
	return ['out']
}

// energy_ports names its energy stream, for an expression (M8's D3).
pub fn (t Tank) energy_ports() []string {
	return ['duty']
}

// holdup is what it holds in a run.
pub fn (t Tank) holdup() ?Holdup {
	return t.holds
}

// calculate mixes the inlets and flashes them.
pub fn (t Tank) calculate(fl thermo.Fluid, inlets []Stream) !Outcome {
	b := t.spec.mixed(fl, inlets)!
	p := b.outlet_pressure(t.name, t.spec.outlet_p)!
	r := t.spec.flash_mixture(fl, b, p) or { return flash_failed(t.name, err) }
	out := of_flash(fl, b.flows, r)
	return Outcome{
		outlets: [out]
		energy:  [EnergyStream{'duty', out.total() * out.h - b.enthalpy}]
	}
}

// exact_inputs are a flash drum's, with its own outlet's flow.
pub fn (t Tank) exact_inputs() []string {
	return ['T', 'duty', 'P', 'volume', 'height_to_diameter', 'level', 'start', 'outlet_flow']
}

// tangents is a flash drum's, every phase in one.
pub fn (t Tank) tangents(at Moving) !UnitTangents {
	return t.spec.separate_tangents(at, [[thermo.PhaseLabel.vapor, .liquid, .liquid2]])
}

// make_tank reads a tank (M13's D18, format 10).
fn make_tank(mut s Section) !Unit {
	if s.context.format < 10 {
		return s.fail('type', 'a tank needs format 10 (M13), and this file is format ${s.context.format}',
			[])
	}
	// Left out it has no inlet, and "" is one, open.
	inlets := if v := s.table['in'] {
		if left_open(v) { 1 } else { 0 }
	} else {
		0
	}
	params := drum_params(mut s, s.inlets(inlets)!.len)!
	vessel := read_vessel(mut s)!
	return new_tank(s.name, params, Holdup{
		...vessel
		open:  true
		drawn: read_drawn(mut s, ['out'])!
	})!
}
