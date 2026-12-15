module service

import math
import quantity

// Unit sets (D12): a session shows quantities in one, converted here by
// quantity's own units; the frontend never converts. The file's meaning,
// the service's and the reports' stay SI.

pub enum UnitSet {
	si          // K, Pa, mol/s, W
	engineering // SI with °C, bar, kmol/h and kW
	field       // °F, psi, lbmol/h, Btu/h
}

// unit_set_of is a set by the name a client gives it.
pub fn unit_set_of(name string) ?UnitSet {
	return match name.to_lower() {
		'si' { UnitSet.si }
		'engineering' { UnitSet.engineering }
		'field' { UnitSet.field }
		else { none }
	}
}

// display_unit is the unit a set shows a dimension in.
pub fn display_unit(set UnitSet, d quantity.Dimension) string {
	return match set {
		.si {
			match d {
				.temperature, .temperature_difference { 'K' }
				.pressure, .pressure_difference { 'Pa' }
				.molar_flow { 'mol/s' }
				.mass_flow { 'kg/s' }
				.volume_flow { 'm3/s' }
				.power { 'W' }
				.molar_enthalpy { 'J/mol' }
				.specific_enthalpy { 'J/kg' }
				.fraction { '' }
			}
		}
		.engineering {
			match d {
				.temperature, .temperature_difference { 'degC' }
				.pressure, .pressure_difference { 'bar' }
				.molar_flow { 'kmol/h' }
				.mass_flow { 'kg/h' }
				.volume_flow { 'm3/h' }
				.power { 'kW' }
				.molar_enthalpy { 'kJ/mol' }
				.specific_enthalpy { 'kJ/kg' }
				.fraction { '%' }
			}
		}
		.field {
			match d {
				.temperature, .temperature_difference { 'degF' }
				.pressure, .pressure_difference { 'psi' }
				.molar_flow { 'lbmol/h' }
				.mass_flow { 'lb/h' }
				.volume_flow { 'gal/min' }
				.power { 'Btu/h' }
				.molar_enthalpy { 'Btu/lbmol' }
				.specific_enthalpy { 'Btu/lb' }
				.fraction { '%' }
			}
		}
	}
}

// in_unit is an SI value in a unit of its dimension: an absolute temperature
// or pressure with the unit's offsets, a difference without them.
pub fn in_unit(si f64, d quantity.Dimension, text string) !f64 {
	if text == '' {
		return si
	}
	return quantity.to_unit(si, text, d)
}

// shown is an SI value as a set shows it: to six significant figures, with
// its unit.
pub fn shown(si f64, d quantity.Dimension, set UnitSet) string {
	unit := display_unit(set, d)
	x := in_unit(si, d, unit) or { return '${sig(si)} ${display_unit(.si, d)}'.trim_space() }
	return '${sig(x)} ${unit}'.trim_space()
}

// sig is a number to six significant figures, rounded by math.round so tcc
// and gcc give the same text, and written without a trailing .0.
pub fn sig(x f64) string {
	if x == 0 || !math.is_finite(x) {
		return if x == 0 { '0' } else { x.str() }
	}
	e := int(math.floor(math.log10(math.abs(x))))
	digits := 5 - e
	r := if digits >= 0 {
		math.round(x * math.pow(10, digits)) / math.pow(10, digits)
	} else {
		math.round(x / math.pow(10, -digits)) * math.pow(10, -digits)
	}
	t := r.str()
	return if t.ends_with('.0') { t[..t.len - 2] } else { t }
}
