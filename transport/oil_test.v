// A petroleum cut's transport (M16's D11, amended in step 12) against `chemicals`
// (tools/gen_m16_pipe.py), and as a mixture's phases take it.
import json2
import math
import os
import transport

fn oil_cases() []map[string]json2.Any {
	raw := json2.decode[json2.Any](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm16_pipe.json')) or {
		panic(err)
	}) or { panic(err) }
	all := raw.as_map()['oils'] or { panic('no oils') }
	return all.as_array().map(it.as_map())
}

fn num(c map[string]json2.Any, key string) f64 {
	return (c[key] or { panic('no ${key}') }).f64()
}

fn oil_of(c map[string]json2.Any) transport.Pure {
	return transport.new_oil(
		name:  'oil'
		cas:   'cut:oil'
		tb:    num(c, 'Tb')
		sg:    num(c, 'SG')
		tc:    num(c, 'Tc')
		pc:    num(c, 'Pc')
		omega: num(c, 'omega')
		mw:    num(c, 'M')
	)
}

// Each estimate is chemicals' to its own rounding. Its Twu's viscosity is by volume: over
// the density here it's the same number.
fn test_each_estimate() {
	mut worst := map[string]f64{}
	for c in oil_cases() {
		p := oil_of(c)
		at := (c['at'] or { panic('no at') }).as_array()
		for a in at {
			r := a.as_map()
			t := num(r, 'T')
			rho := p.value(.liquid_density, t)!.value
			got := {
				'density': rho
				'nu':      p.value(.liquid_viscosity, t)!.value / (rho * p.mw) * 1e6
				'sigma':   p.value(.surface_tension, t)!.value
				'Psat':    p.value(.vapour_pressure, t)!.value
				'gas':     p.value(.vapour_viscosity, t)!.value
			}
			for key, x in got {
				worst[key] = math.max(worst[key], math.abs(x / num(r, key) - 1.0))
			}
		}
	}
	println(worst)
	assert worst.len == 5
	for key, w in worst {
		assert w <= 2e-13, key
	}
}

// Its density at 60 °F is what its specific gravity says, over water's.
fn test_as_dense_as_it_is() {
	for c in oil_cases() {
		p := oil_of(c)
		rho := p.value(.liquid_density, 288.70555555555556)!.value * p.mw
		assert math.abs(rho / 999.016 / num(c, 'SG') - 1.0) <= 1e-14
		assert p.dipole == 0.0 && p.oil
		// Lee and Kesler's own Zc and Vc, for Lucas's rules and Stiel and Thodos'.
		assert math.abs(p.zc - (0.2905 - 0.085 * p.omega)) <= 1e-16
		assert math.abs(p.vc * p.pc / (p.zc * 8.31446261815324 * p.tc) - 1.0) <= 1e-15
	}
}

// A mixture with a cut in it has a viscosity and a surface tension, says whose they are,
// and has no conductivity, saying why. Above its Tc the cut has no liquid.
fn test_a_mixture_with_a_cut() {
	oil := oil_of(oil_cases()[2])
	m := transport.Mixture{
		pures: [oil, oil_of(oil_cases()[3])]
	}
	x := [0.5, 0.5]
	liquid := m.phase(.liquid, 350.0, 5e5, x, 3e-4)
	mu := liquid.viscosity
	assert mu.ok() && mu.value > oil.value(.liquid_viscosity, 350.0)!.value
	assert liquid.surface_tension.ok()
	assert liquid.conductivity.why == 'oil (a petroleum cut) has no estimate of its liquid thermal conductivity'
	gas := m.phase(.vapor, 800.0, 1e5, x, 0.066)
	assert gas.viscosity.ok(), gas.viscosity.why
	assert !gas.conductivity.ok()
	assert liquid.notes.len == 0 && gas.notes.len == 0
	oils := m.methods().filter(it.method.contains('petroleum cut'))
	assert oils.map('${it.property} ${it.phase}') == ['viscosity vapour', 'viscosity liquid',
		'surface_tension liquid']
	assert transport.Mixture{}.methods().len == 5
	oil.value(.liquid_viscosity, 746.0) or {
		assert err.msg().contains("isn't below its Tc")
		return
	}
	assert false
}
