module flowsheet

import flash
import thermo

// Valve expands its inlet at constant enthalpy (D4).
pub struct Valve {
pub:
	name  string
	mode  PressureMode
	value f64
	// sizing is how its flow follows the pressures in a run (M13's D20), if it does.
	sizing ?Sizing
	// head is the weight of liquid standing over it in a run, Pa, which its inlet's
	// pressure leaves out.
	head f64
	// near is its outlet a moment ago in a run, which its flash starts from.
	near ?flash.FlashResult
}

// ValveParams are a valve's specification.
@[params]
pub struct ValveParams {
pub:
	mode   PressureMode @[required]
	value  f64          @[required]
	sizing ?Sizing
}

// new_valve is a valve with its specification.
pub fn new_valve(name string, params ValveParams) !Valve {
	check_pressure(name, params.mode, params.value)!
	return Valve{
		name:   name
		mode:   params.mode
		value:  params.value
		sizing: params.sizing
	}
}

// inlet_ports is in.
pub fn (v Valve) inlet_ports() []string {
	return ['in']
}

// outlet_ports is out.
pub fn (v Valve) outlet_ports() []string {
	return ['out']
}

// calculate expands the inlet to the outlet pressure, by a PH flash from
// the inlet's T.
pub fn (v Valve) calculate(fl thermo.Fluid, inlets []Stream) !Outcome {
	check_inlets(v.name, fl, inlets, 1)!
	inlet := inlets[0]
	p := pressure_down(v.name, v.mode, v.value, inlet.p + v.head)!
	if near := v.near {
		if r := near.holding(fl, flash.Hold{inlet.result.z, [flash.Held.h, .p]!, inlet.h, p}) {
			return Outcome{
				outlets: [of_flash(fl, inlet.flows, r)]
			}
		}
	}
	r := flash.ph(fl, p, inlet.h, inlet.result.z, estimate: inlet.t) or {
		return flash_failed(v.name, err)
	}
	return Outcome{
		outlets: [of_flash(fl, inlet.flows, r)]
	}
}
