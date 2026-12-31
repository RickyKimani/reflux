module service

import json2
import quantity

// Unit sets (D12, step 8): reflux's three as they were before sets of
// one's own, a set of one's own read and refused at the quantity and unit
// it gets wrong, and initialize taking one.

const all_dims = [quantity.Dimension.temperature, .temperature_difference, .pressure,
	.pressure_difference, .molar_flow, .mass_flow, .volume_flow, .power, .molar_enthalpy,
	.specific_enthalpy, .fraction]

// reflux's sets are step 7's, each dimension's unit as it was.
fn test_reflux_sets_are_as_they_were() {
	want := {
		'SI':          ['K', 'K', 'Pa', 'Pa', 'mol/s', 'kg/s', 'm3/s', 'W', 'J/mol', 'J/kg', '']
		'engineering': ['degC', 'degC', 'bar', 'bar', 'kmol/h', 'kg/h', 'm3/h', 'kW', 'kJ/mol',
			'kJ/kg', '%']
		'field':       ['degF', 'degF', 'psi', 'psi', 'lbmol/h', 'lb/h', 'gal/min', 'Btu/h', 'Btu/lbmol',
			'Btu/lb', '%']
	}
	for name, units in want {
		set := unit_set_of(name.to_upper()) or { panic(name) }
		assert set.name == name
		assert all_dims.map(display_unit(set, it)) == units, name
	}
	assert UnitSet{} == si_set
	assert unit_set_of('imperial') == none
}

// Every unit of reflux's sets is among its quantity's choices, and a gauge
// pressure, which has no difference, is not.
fn test_each_quantitys_choices_show_it_and_its_difference() {
	for set in [si_set, engineering_set, field_set] {
		for d in set_quantities {
			u := display_unit(set, d)
			assert u == '' || u in unit_choices(d), '${set.name}: ${u}'
		}
	}
	p := unit_choices(.pressure)
	assert 'bar' in p && 'psia' in p && 'barg' !in p && 'psig' !in p
	assert 'R' in unit_choices(.temperature)
	assert unit_choices(.fraction) == ['%']
	assert set_quantities.len == 9
	// The JSON of the choices reads back as them, in set_quantities' order.
	c := (json2.decode[json2.Any](choices_json()) or { panic(err) }).as_map()
	assert c.keys() == set_quantities.map(quantity_key(it))
	for d in set_quantities {
		assert (c[quantity_key(d)] or { panic('') }).as_array().map(it.str()) == unit_choices(d)
	}
}

// A set of one's own: the quantities it names in its units, the rest SI's.
fn test_a_set_of_ones_own_takes_its_units_the_rest_si() {
	set := unit_set_from(json2.decode[json2.Any]('{"name":"Plant","temperature":"R","pressure":"psia","power":"hp"}')!)!
	assert set.name == 'Plant'
	assert all_dims.map(display_unit(set, it)) == ['R', 'R', 'psia', 'psia', 'mol/s', 'kg/s', 'm3/s',
		'hp', 'J/mol', 'J/kg', '']
	// Shown in its units: 300 K is 540 R, a 10 K difference 18 R.
	assert shown(300, .temperature, set) == '540 R'
	assert shown(10, .temperature_difference, set) == '18 R'
	assert shown(745.69987158227022, .power, set) == '1 hp'
	// Its JSON reads back as the same set.
	back := unit_set_from(json2.decode[json2.Any](set_json(set))!)!
	assert back == set
	// A unit left blank is the quantity bare: a fraction, as SI shows it.
	assert unit_set_from(json2.decode[json2.Any]('{"name":"x","fraction":""}')!)!.fraction == ''
	// By a name, reflux's.
	assert unit_set_from(json2.Any('Field'))! == field_set
}

// Each wrong set is refused, saying what's wrong and what would do.
fn test_a_wrong_set_is_refused_with_why() {
	cases := {
		'"metric"':                                  'no unit set metric'
		'3':                                         'a name or a table'
		'{"temperature":"K"}':                       'needs a name'
		'{"name":"  "}':                             'needs a name'
		'{"name":"si"}':                             "reflux's own"
		'{"name":"p","heat":"W"}':                   'no quantity heat: temperature, pressure'
		'{"name":"p","temperature":"kg"}':           'kg is no unit of temperature that shows its differences too: K, degC'
		'{"name":"p","pressure":"barg"}':            'barg is no unit of pressure'
		'{"name":"p","molar_flow":"kg/s"}':          'kg/s is no unit of molar flow: mol/s'
		'{"name":"p","temperature_difference":"K"}': 'no quantity temperature_difference'
	}
	for text, why in cases {
		unit_set_from(json2.decode[json2.Any](text)!) or {
			assert err.msg().contains(why), '${text}: ${err.msg()}'
			continue
		}
		assert false, '${text} was taken'
	}
}

fn init_session(units string) (&Server, &Recorder, map[string]json2.Any) {
	mut rec := &Recorder{}
	mut s := new_server(mut rec)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{},"initializationOptions":{"units":${units}}}}')
	reply := (json2.decode[json2.Any](rec.messages[0]) or { panic(err) }).as_map()
	return s, rec, reply
}

// initialize takes a set of one's own and says it back with the choices;
// a wrong one is refused with why, the session not begun.
fn test_initialize_takes_a_set_and_says_the_choices() {
	s, _, reply := init_session('{"name":"Plant","temperature":"R"}')
	assert s.initialized
	assert display_unit(s.units, .temperature) == 'R' && display_unit(s.units, .pressure) == 'Pa'
	r := (reply['result'] or { panic('${reply}') }).as_map()
	mine := (r['reflux'] or { panic('') }).as_map()
	// json2 writes a map's keys sorted: the sets and choices are compared, not their text.
	assert unit_set_from(mine['units'] or { panic('') })! == s.units
	choices := (mine['unitChoices'] or { panic('') }).as_map()
	for d in set_quantities {
		assert (choices[quantity_key(d)] or { panic('') }).as_array().map(it.str()) == unit_choices(d)
	}
	s2, _, reply2 := init_session('{"name":"Plant","temperature":"Pa"}')
	assert !s2.initialized
	e := (reply2['error'] or { panic('${reply2}') }).as_map()
	assert (e['code'] or { panic('') }).int() == invalid_params
	assert (e['message'] or { panic('') }).str().starts_with('initializationOptions.units: Plant: Pa is no unit of temperature')
	// No set named: SI.
	s3, _, _ := init_session('"engineering"')
	assert s3.units == engineering_set
	mut rec := &Recorder{}
	mut s4 := new_server(mut rec)
	s4.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}')
	assert s4.units == si_set && s4.initialized
}

// A message in the units shown: a temperature with its offset, a difference without
// one, and what a set doesn't change left as it is.
fn test_a_message_in_the_units_shown() {
	text := 'an outlet at 11000000 Pa is above the lowest inlet, 10000000 Pa, at 373.15 K, 20 kelvins off, 277.778 mol/s and 3 W/K'
	assert restated(text, si_set) == text
	assert restated(text, engineering_set) == 'an outlet at 110 bar is above the lowest inlet, 100 bar, at 100 degC, 20 degC off, 1000 kmol/h and 3 W/K'
	assert restated('a drop of 500000 pascals from 293.428 K', field_set) == 'a drop of 72.519 psi from 68.5 degF'
	assert restated('kᵢⱼ is 300 K / T at 0 K', engineering_set) == 'kᵢⱼ is 300 K / T at -273.15 degC'
	// Bar is read too, and stays where it's what is shown.
	assert restated('at 593.15 K and 30 bar', engineering_set) == 'at 320 degC and 30 bar'
	assert restated('at 593.15 K and 30 bar', field_set) == 'at 608 degF and 435.11 psi'
	// In a report, whose own text stays: its messages alone, each once, the escapes in
	// them read, and none that says the same in these units. A name, a spec or a key
	// with an amount in it is the file's.
	report := '{"why 5 K": 5, "why": "it\\u2019s \\"at\\" 300 K", "spec": "a.T = 5 K", "units": [{"name": "at 6 K", "warnings": ["at 300 K", "at 300 K", "5 stages"], "type": "at 7 K"}], "ended": "4 K\\\\"}'
	assert said_json(report, engineering_set) == '{"it\\u2019s \\"at\\" 300 K":"it’s \\"at\\" 26.85 degC","at 300 K":"at 26.85 degC","4 K\\\\":"-269.15 degC\\\\"}'
	assert said_json(report, si_set) == '' && said_json('{"why":"no"}', field_set) == ''
	assert said_json('{"why": "at 300 K', field_set) == ''
}
