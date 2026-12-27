module flowsheet

import quantity

// A spec's messages give a value to six figures, on a unit of its dimension
// (M15 step 5): never one with an offset, which would move a difference.
fn test_a_messages_value_has_six_figures_and_a_unit_with_no_offset() {
	kelvin := quantity.unit('K')!.dim
	assert shown_in(300.0, kelvin, 'degC') == '300 K'
	assert shown_in(300.0, kelvin, 'R') == '540 R'
	assert shown_in(300.0, kelvin, 'bar') == '300 K'
	assert shown_in(300.1234567, kelvin, '') == '300.123 K'
	assert six_figures(0.0123456789) == '0.0123457' && six_figures(-1234567.0) == '-1234570'
	assert six_figures(0.0) == '0' && to_figures(1.23456789012, 10) == '1.23456789'
}

// An input put at a value is written in the unit it was in, however its
// number was written, and in SI where that unit isn't one a number can be put
// in by scaling alone.
fn test_an_inputs_text_keeps_its_unit() {
	litres := Input{
		text: '500 L'
		dim:  quantity.unit('m^3')!.dim
	}
	assert litres.text_at(0.25) == '250 L'
	stage := Input{
		text: 'stage5.T = 350 K'
		dim:  quantity.unit('K')!.dim
	}
	assert stage.text_at(361.5) == 'stage5.T = 361.5 K'
	assert Input{
		...stage
		text: '80 degC'
	}.text_at(361.5) == '361.5 K'
	for text in ['3.0e01 bar', '+30bar', '.3E+2  bar', '3e1 bar'] {
		pressure := Input{
			text:  text
			dim:   quantity.unit('Pa')!.dim
			named: quantity.Dimension.pressure
		}
		assert pressure.text_at(3.1e6) == '31 bar', text
	}
	// More than a number and its unit is written whole, in SI.
	for text in ['10 bar + 20 bar', '(30) bar'] {
		pressure := Input{
			text:  text
			dim:   quantity.unit('Pa')!.dim
			named: quantity.Dimension.pressure
		}
		assert pressure.text_at(3.1e6) == '3100000 Pa', text
	}
}
