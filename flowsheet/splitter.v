module flowsheet

import math
import numeric
import quantity
import thermo

// Splitter divides its inlet by fractions of the total (D4), or (M7's D18)
// gives one of two outlets a flow and the other the rest. Each outlet has
// the inlet's intensive state, so nothing is flashed.
pub struct Splitter {
pub:
	name      string
	fractions []f64 // one per outlet, summing to 1
	// by_flow is the outlet given a flow, −1 for fractions; flow is it,
	// mol/s
	by_flow int = -1
	flow    f64
}

// new_splitter_by_flow is a splitter of two outlets, one of which (0 or 1)
// takes a flow, mol/s, and the other the rest (D18): DWSIM's flow spec.
pub fn new_splitter_by_flow(name string, outlet int, flow f64) !Splitter {
	if outlet !in [0, 1] {
		return bad_spec(name, 'a splitter by flow has two outlets, so outlet ${outlet} is not one')
	}
	if !(flow >= 0.0) || !math.is_finite(flow) {
		return bad_spec(name, 'an outlet flow of ${quantity.said(flow, .molar_flow)}')
	}
	return Splitter{
		name:      name
		fractions: [0.5, 0.5]
		by_flow:   outlet
		flow:      flow
	}
}

// new_splitter is a splitter with a fraction for each outlet, at least 2.
// The fractions must sum to 1 within 1e-9, a sum no typing slip can reach.
pub fn new_splitter(name string, fractions []f64) !Splitter {
	if fractions.len < 2 {
		return bad_spec(name, 'a splitter needs at least 2 outlets, not ${fractions.len}')
	}
	for f in fractions {
		if !(f >= 0.0) {
			return bad_spec(name, 'a split fraction of ${f}')
		}
	}
	sum := numeric.sum(fractions)
	if math.abs(sum - 1.0) > 1e-9 {
		return bad_spec(name, 'the split fractions sum to ${to_figures(sum, 12)}, not 1')
	}
	return Splitter{
		name:      name
		fractions: fractions.map(it / sum)
	}
}

// inlet_ports is in.
pub fn (s Splitter) inlet_ports() []string {
	return ['in']
}

// outlet_ports are out1, out2, and so on.
pub fn (s Splitter) outlet_ports() []string {
	return []string{len: s.fractions.len, init: 'out${index + 1}'}
}

// calculate splits the inlet.
pub fn (s Splitter) calculate(fl thermo.Fluid, inlets []Stream) !Outcome {
	check_inlets(s.name, fl, inlets, 1)!
	inlet := inlets[0]
	mut fractions := s.fractions.clone()
	if s.by_flow >= 0 {
		total := inlet.total()
		if s.flow > total {
			return bad_spec(s.name, 'its outlet ${s.by_flow + 1} is to take ${quantity.said(s.flow, .molar_flow)}, more than the ${quantity.said(total, .molar_flow)} coming in')
		}
		f := if total > 0.0 { s.flow / total } else { 0.0 }
		fractions[s.by_flow] = f
		fractions[1 - s.by_flow] = 1.0 - f
	}
	mut outlets := []Stream{cap: fractions.len}
	for f in fractions {
		outlets << Stream{
			...inlet
			flows: inlet.flows.map(it * f)
		}
	}
	return Outcome{
		outlets: outlets
	}
}
