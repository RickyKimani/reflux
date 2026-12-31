module service

import json2
import math
import quantity

// Unit sets (D12): a session shows quantities in one, converted here by
// quantity's own units; the frontend never converts. The file's meaning,
// the service's and the reports' stay SI. A set is reflux's (SI,
// engineering, field) or the user's own, a unit for each quantity, any
// quantity it doesn't name SI's (M14 step 8).

// UnitSet is the unit each quantity is shown in. A temperature or pressure
// difference is shown in its quantity's unit, without the offsets. Its zero
// value is SI.
pub struct UnitSet {
pub:
	name              string = 'SI'
	temperature       string = 'K'
	pressure          string = 'Pa'
	molar_flow        string = 'mol/s'
	mass_flow         string = 'kg/s'
	volume_flow       string = 'm3/s'
	power             string = 'W'
	molar_enthalpy    string = 'J/mol'
	specific_enthalpy string = 'J/kg'
	fraction          string
}

pub const si_set = UnitSet{}

// engineering_set is SI with °C, bar, kmol/h and kW.
pub const engineering_set = UnitSet{
	name:              'engineering'
	temperature:       'degC'
	pressure:          'bar'
	molar_flow:        'kmol/h'
	mass_flow:         'kg/h'
	volume_flow:       'm3/h'
	power:             'kW'
	molar_enthalpy:    'kJ/mol'
	specific_enthalpy: 'kJ/kg'
	fraction:          '%'
}

// field_set is °F, psi, lbmol/h and Btu/h.
pub const field_set = UnitSet{
	name:              'field'
	temperature:       'degF'
	pressure:          'psi'
	molar_flow:        'lbmol/h'
	mass_flow:         'lb/h'
	volume_flow:       'gal/min'
	power:             'Btu/h'
	molar_enthalpy:    'Btu/lbmol'
	specific_enthalpy: 'Btu/lb'
	fraction:          '%'
}

// set_quantities are the quantities a set names, by their keys in a set's
// JSON: each dimension but the two differences, which take their
// quantity's unit.
pub const set_quantities = [
	quantity.Dimension.temperature,
	.pressure,
	.molar_flow,
	.mass_flow,
	.volume_flow,
	.power,
	.molar_enthalpy,
	.specific_enthalpy,
	.fraction,
]

// quantity_key is a quantity's key in a set's JSON: its enum name.
pub fn quantity_key(d quantity.Dimension) string {
	return d.str()
}

// unit_set_of is reflux's set by the name a client gives it.
pub fn unit_set_of(name string) ?UnitSet {
	return match name.to_lower() {
		'si' { si_set }
		'engineering' { engineering_set }
		'field' { field_set }
		else { none }
	}
}

// display_unit is the unit a set shows a dimension in.
pub fn display_unit(set UnitSet, d quantity.Dimension) string {
	return match d {
		.temperature, .temperature_difference { set.temperature }
		.pressure, .pressure_difference { set.pressure }
		.molar_flow { set.molar_flow }
		.mass_flow { set.mass_flow }
		.volume_flow { set.volume_flow }
		.power { set.power }
		.molar_enthalpy { set.molar_enthalpy }
		.specific_enthalpy { set.specific_enthalpy }
		.fraction { set.fraction }
	}
}

// unit_choices are the units a set may give a quantity: quantity's common
// ones that also show its difference (a gauge pressure has none), for the
// Units of measure editor.
pub fn unit_choices(d quantity.Dimension) []string {
	return quantity.units(d).filter(shows(it, d))
}

// shows is whether a unit can show a quantity, and its difference too.
fn shows(unit string, d quantity.Dimension) bool {
	quantity.to_unit(1.0, unit, d) or { return false }
	diff := match d {
		.temperature { quantity.Dimension.temperature_difference }
		.pressure { quantity.Dimension.pressure_difference }
		else { d }
	}
	quantity.to_unit(1.0, unit, diff) or { return false }
	return true
}

// unit_set_from is a set as a client sends it: reflux's by its name, or the
// user's own, `{"name": …, "temperature": "R", …}`, each quantity it names
// in a unit that shows it, the rest SI's.
pub fn unit_set_from(a json2.Any) !UnitSet {
	if a is string {
		// A local first: ${a} itself inside the or block makes C that tcc
		// refuses (v-for-go).
		name := a
		return unit_set_of(name) or { error('no unit set ${name}: SI, engineering, field, or a set of its units') }
	}
	if a !is map[string]json2.Any {
		return error('a unit set is a name or a table of quantities and units')
	}
	m := a.as_map()
	name := if n := m['name'] { n.str() } else { '' }
	if name.trim_space() == '' {
		return error('a unit set of your own needs a name')
	}
	if _ := unit_set_of(name) {
		return error("${name} is reflux's own set's name")
	}
	mut units := map[string]string{}
	for k, v in m {
		if k == 'name' {
			continue
		}
		d := set_quantities.filter(quantity_key(it) == k)
		if d.len == 0 {
			return error('${name}: no quantity ${k}: ${set_quantities.map(quantity_key(it)).join(', ')}')
		}
		unit := v.str()
		if unit != '' && !shows(unit, d[0]) {
			too := if d[0] in [.temperature, .pressure] {
				' that shows its differences too'
			} else {
				''
			}
			return error('${name}: ${unit} is no unit of ${d[0].name()}${too}: ${unit_choices(d[0]).join(', ')}')
		}
		units[k] = unit
	}
	return UnitSet{
		name:              name
		temperature:       unit_in(units, .temperature)
		pressure:          unit_in(units, .pressure)
		molar_flow:        unit_in(units, .molar_flow)
		mass_flow:         unit_in(units, .mass_flow)
		volume_flow:       unit_in(units, .volume_flow)
		power:             unit_in(units, .power)
		molar_enthalpy:    unit_in(units, .molar_enthalpy)
		specific_enthalpy: unit_in(units, .specific_enthalpy)
		fraction:          unit_in(units, .fraction)
	}
}

// unit_in is the unit a set of one's own names for a quantity, or SI's.
fn unit_in(units map[string]string, d quantity.Dimension) string {
	return units[quantity_key(d)] or { display_unit(si_set, d) }
}

// set_json is a set as JSON, as unit_set_from reads it: its name and each
// quantity's unit, for initialize's answer.
pub fn set_json(set UnitSet) string {
	units := set_quantities.map('${str_json(quantity_key(it))}:${str_json(display_unit(set, it))}')
	return '{"name":${str_json(set.name)},${units.join(',')}}'
}

// choices_json is each quantity's choices, in set_quantities' order.
pub fn choices_json() string {
	return '{${set_quantities.map('${str_json(quantity_key(it))}:[${unit_choices(it).map(str_json(it)).join(',')}]').join(',')}}'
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
	x := in_unit(si, d, unit) or { return '${sig(si)} ${display_unit(si_set, d)}'.trim_space() }
	return '${sig(x)} ${unit}'.trim_space()
}

// restated is a message with its SI amounts (quantity.said) in a set's units: to five
// figures, as six of one unit's aren't quite six of another's.
pub fn restated(text string, set UnitSet) string {
	mut out := text
	for a in quantity.amounts(text).reverse() {
		unit := display_unit(set, a.dimension)
		if unit == display_unit(si_set, a.dimension) {
			continue
		}
		x := in_unit(a.si, a.dimension, unit) or { continue }
		out = '${out[..a.from]}${quantity.figures(x, 5)} ${unit}${out[a.to..]}'
	}
	return out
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
