module flowsheet

import quantity

// Maker builds a unit from its table in a file. Unit families of later
// milestones add theirs through LoadParams.makers, so that the loader needn't
// import them (D1). It reads the specification only: the ports are the
// loader's.
pub type Maker = fn (mut s Section) !Unit

// built_in_makers is the unit types of M4, with M6's decanter, M7's heat
// exchanger and M10b's python unit.
pub fn built_in_makers() map[string]Maker {
	return {
		'mixer':               Maker(make_mixer)
		'splitter':            make_splitter
		'valve':               make_valve
		'heater':              make_heater
		'pump':                make_pump
		'compressor':          make_compressor
		'expander':            make_expander
		'flash_drum':          make_flash_drum
		'decanter':            make_decanter
		'component_separator': make_component_separator
		'heat_exchanger':      make_heat_exchanger
		'python':              make_python
	}
}

// pressure_spec reads which of outlet_P and delta_P is given.
fn pressure_spec(mut s Section) !(PressureMode, f64) {
	key := s.one_of(['outlet_P', 'delta_P'])!
	if key == 'outlet_P' {
		return PressureMode.outlet_p, s.quantity(key, .pressure)!
	}
	return PressureMode.delta_p, s.quantity(key, .pressure_difference)!
}

// machine_spec reads a pump's, compressor's or expander's specification.
fn machine_spec(mut s Section) !MachineParams {
	mode, value := pressure_spec(mut s)!
	return MachineParams{
		mode:       mode
		value:      value
		efficiency: s.fraction('efficiency')!
	}
}

fn make_mixer(mut s Section) !Unit {
	inlets := s.strings('in')!
	p := if s.has('P') { s.quantity('P', .pressure)! } else { 0.0 }
	return new_mixer(s.name, inlets.len, outlet_p: p)!
}

fn make_splitter(mut s Section) !Unit {
	key := s.one_of(['fractions', 'flows'])!
	if key == 'fractions' {
		return new_splitter(s.name, s.fractions('fractions')!)!
	}
	// An outlet by its flow (M7's D18), `flows = { recycle = "3 mol/s" }`:
	// that outlet's stream, of two, takes it, and the other the rest.
	if s.context.format < 6 {
		return s.fail('flows', "a splitter by an outlet's flow needs format 6 (M7), and this file is format ${s.context.format}",
			[])
	}
	outlets := if s.has('out') {
		s.strings('out')!
	} else {
		mut named := []string{}
		for port in ['out1', 'out2'] {
			if s.has(port) {
				named << s.text(port)!
			}
		}
		named
	}
	if outlets.len != 2 {
		return s.fail('flows', "a splitter by an outlet's flow has two outlets, not ${outlets.len}", [])
	}
	mut fs := s.child('flows')!
	names := fs.table.keys()
	if names.len != 1 {
		return s.fail('flows', 'give one outlet its flow, the other taking the rest', [])
	}
	which := outlets.index(names[0])
	if which < 0 {
		return fs.fail(names[0], 'no outlet ${names[0]}: its outlets are ${outlets.join(' and ')}', quantity.closest(names[0], outlets))
	}
	return new_splitter_by_flow(s.name, which, fs.quantity(names[0], .molar_flow)!)!
}

fn make_valve(mut s Section) !Unit {
	mode, value := pressure_spec(mut s)!
	return new_valve(s.name, mode: mode, value: value)!
}

fn make_heater(mut s Section) !Unit {
	key := s.one_of(['outlet_T', 'delta_T', 'duty', 'outlet_vapour_fraction'])!
	mode, value := match key {
		'outlet_T' { HeaterMode.outlet_t, s.quantity(key, .temperature)! }
		'delta_T' { HeaterMode.delta_t, s.quantity(key, .temperature_difference)! }
		'duty' { HeaterMode.duty, s.quantity(key, .power)! }
		else { HeaterMode.outlet_vapour_fraction, s.fraction(key)! }
	}
	drop := if s.has('pressure_drop') {
		s.quantity('pressure_drop', .pressure_difference)!
	} else {
		0.0
	}
	return new_heater(s.name, mode: mode, value: value, pressure_drop: drop)!
}

fn make_pump(mut s Section) !Unit {
	return new_pump(s.name, machine_spec(mut s)!)!
}

fn make_compressor(mut s Section) !Unit {
	return new_compressor(s.name, machine_spec(mut s)!)!
}

fn make_expander(mut s Section) !Unit {
	return new_expander(s.name, machine_spec(mut s)!)!
}

fn make_flash_drum(mut s Section) !Unit {
	inlets := s.strings('in')!
	key := s.one_of(['T', 'duty'])!
	mode, value := if key == 'T' {
		DrumMode.outlet_t, s.quantity(key, .temperature)!
	} else {
		DrumMode.duty, s.quantity(key, .power)!
	}
	p := if s.has('P') { s.quantity('P', .pressure)! } else { 0.0 }
	return new_flash_drum(s.name, inlets: inlets.len, mode: mode, value: value, outlet_p: p)!
}

// make_decanter reads a decanter (M6's D11): its specification is a flash
// drum's.
fn make_decanter(mut s Section) !Unit {
	if s.context.format < 4 {
		return s.fail('type', 'a decanter needs format 4 (M6), and this file is format ${s.context.format}',
			[])
	}
	inlets := s.strings('in')!
	key := s.one_of(['T', 'duty'])!
	mode, value := if key == 'T' {
		DrumMode.outlet_t, s.quantity(key, .temperature)!
	} else {
		DrumMode.duty, s.quantity(key, .power)!
	}
	p := if s.has('P') { s.quantity('P', .pressure)! } else { 0.0 }
	return new_decanter(s.name, inlets: inlets.len, mode: mode, value: value, outlet_p: p)!
}

fn make_component_separator(mut s Section) !Unit {
	return new_component_separator(s.name,
		fractions: s.by_component('fractions', .fraction)!
		t:         s.quantity('T', .temperature)!
		p:         s.quantity('P', .pressure)!
	)!
}

// make_heat_exchanger reads a heat exchanger (M7's D17, format 6): which
// way its streams run, its pressure drops, and one spec.
fn make_heat_exchanger(mut s Section) !Unit {
	if s.context.format < 6 {
		return s.fail('type', 'a heat exchanger needs format 6 (M7), and this file is format ${s.context.format}',
			[])
	}
	flow := if s.has('flow') {
		match s.word('flow', ['counter', 'co'])! {
			'counter' { ExchangerFlow.counter }
			'co' { ExchangerFlow.co }
			else { return s.fail('flow', "an exchanger's streams run counter or co", []) }
		}
	} else {
		ExchangerFlow.counter
	}
	key := s.one_of(['hot_outlet_T', 'cold_outlet_T', 'duty', 'min_approach', 'UA'])!
	mode, value := match key {
		'hot_outlet_T' { ExchangerMode.hot_outlet_t, s.quantity(key, .temperature)! }
		'cold_outlet_T' { ExchangerMode.cold_outlet_t, s.quantity(key, .temperature)! }
		'duty' { ExchangerMode.duty, s.quantity(key, .power)! }
		'min_approach' { ExchangerMode.min_approach, s.quantity(key, .temperature_difference)! }
		else { ExchangerMode.ua, s.measure(key, quantity.dim(1, 2, -3, -1, 0, 0), 'a UA')! }
	}
	hot_drop := if s.has('hot_pressure_drop') {
		s.quantity('hot_pressure_drop', .pressure_difference)!
	} else {
		0.0
	}
	cold_drop := if s.has('cold_pressure_drop') {
		s.quantity('cold_pressure_drop', .pressure_difference)!
	} else {
		0.0
	}
	return new_heat_exchanger(s.name,
		flow:      flow
		mode:      mode
		value:     value
		hot_drop:  hot_drop
		cold_drop: cold_drop
	)!
}
