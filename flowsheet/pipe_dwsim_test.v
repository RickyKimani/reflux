// The pipe against DWSIM 9.0.5's (M16 step 12, criterion 6), on testdata/m16_dwsim.json
// (tools/gen_m16_dwsim.py): a gas, a gas that cools, a liquid up a hill, and two phases
// along, up and down. Its own formulas are worked out here first, from its own table, so
// that what differs is known; then reflux's pipe is solved on DWSIM's viscosities, and
// each difference is one of these:
//
//  1. DWSIM's friction factor is Chen's explicit fit of Colebrook's equation with its last
//     power round 5.8506/Re, not Re alone: 0.1% above the root in a gas pipe here, and
//     0.5% in a liquid's.
//  2. Its Beggs and Brill divides the liquid velocity number by gravity, 32.2 ft/s²,
//     though 1.938 has gravity in it already. A level pipe doesn't use the number. Going
//     up, 2.3 degrees here, the holdup comes out 2.4% too high; going down, 0.8%.
//  3. One phase's weight is on g = 9.8.
//  4. Each step's loss is taken at the pressure where the step begins, and at the
//     temperature where the step before it did, so its error is of a step's length.
//  5. What the flow gains in speed isn't in it.
//  6. The rise takes nothing from the enthalpy: a liquid lifted 40 m comes out as warm as
//     its friction left it.
//  7. Its U is on the outside of the wall; reflux's is on the inside.
import components
import flash
import flowsheet
import hydraulics
import json2
import math
import os
import thermo
import transport

const cas = ['74-82-8', '74-98-6', '109-66-0', '124-18-5']
const wall = 0.01 // m, what the generator gives DWSIM's pipes between their two diameters

fn cases() []map[string]json2.Any {
	raw := json2.decode[json2.Any](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm16_dwsim.json')) or {
		panic(err)
	}) or { panic(err) }
	return (raw.as_map()['cases'] or { panic('no cases') }).as_array().map(it.as_map())
}

fn at(c map[string]json2.Any, key string) json2.Any {
	return c[key] or { panic('no ${key}') }
}

fn num(c map[string]json2.Any, key string) f64 {
	return at(c, key).f64()
}

fn places(c map[string]json2.Any) []map[string]json2.Any {
	return at(c, 'places').as_array().map(it.as_map())
}

// Given is a transport of DWSIM's numbers: each viscosity a line in T from one end of its
// pipe to the other.
struct Given {
	t      f64
	gas    f64
	liquid f64
	sigma  f64
	gas_t  f64 // Pa·s/K
	liq_t  f64
}

fn given(q []map[string]json2.Any) Given {
	a, b := q[0].clone(), q.last()
	t := num(a, 'Temperature_Initial')
	dt := num(b, 'Temperature_Initial') - t
	return Given{
		t:      t
		gas:    num(a, 'MUv')
		liquid: num(a, 'MUl')
		sigma:  num(a, 'Surft')
		gas_t:  (num(b, 'MUv') - num(a, 'MUv')) / dt
		liq_t:  (num(b, 'MUl') - num(a, 'MUl')) / dt
	}
}

fn (g Given) phase(label thermo.PhaseLabel, t f64, _ f64, _ []f64, _ f64) transport.PhaseTransport {
	return transport.PhaseTransport{
		viscosity:       transport.Result{if label == .vapor {
			g.gas + g.gas_t * (t - g.t)
		} else {
			g.liquid + g.liq_t * (t - g.t)
		}, ''}
		surface_tension: transport.Result{g.sigma, ''}
	}
}

fn (g Given) methods() []transport.MethodUsed {
	return []
}

// chen is DWSIM's friction factor above a Reynolds number of 4,000. Chen's own (1979) has
// 5.8506/Re^0.8981.
fn chen(re f64, rough f64) f64 {
	a := math.log10(math.pow(rough, 1.1096) / 2.8257 + math.pow(5.8506 / re, 0.8961))
	b := -2.0 * math.log10(rough / 3.7065 - 5.0452 / re * a)
	return 1.0 / (b * b)
}

// Loss is a step's pressure drop, to friction and to its rise, Pa.
struct Loss {
	friction f64
	rise     f64
}

// theirs_at is DWSIM's loss over one of its steps by its own formulas, from its own
// densities, viscosities and surface tension there; ours_at is hydraulics' from the same.
fn theirs_at(c map[string]json2.Any, q map[string]json2.Any) Loss {
	d := num(c, 'diameter')
	step, up := num(c, 'length') / num(c, 'steps'), num(c, 'rise') / num(c, 'steps')
	area := 0.25 * math.pi * d * d
	vl, vg := num(q, 'Ql') / area, num(q, 'Qv') / area
	rl, rg, ml, mg := num(q, 'RHOl'), num(q, 'RHOv'), num(q, 'MUl'), num(q, 'MUv')
	if vl == 0.0 || vg == 0.0 {
		v, rho, mu := if vl == 0.0 { vg, rg, mg } else { vl, rl, ml }
		return Loss{chen(rho * v * d / mu, 4.5e-5 / d) * step / d * 0.5 * rho * v * v, rho * 9.8 * up}
	}
	// In feet, pounds and dynes, as it has them; every case here is intermittent.
	assert at(q, 'FlowRegime').str() == 'Intermittent'
	g := 32.2 / 3.28084
	v := vl + vg
	lam := vl / v
	fr := v * v / (g * d)
	number := 1.938 * vl * 3.28084 * math.pow(rl * 0.062428 / (32.2 * num(q, 'Surft') * 1000.0), 0.25)
	level := 0.845 * math.pow(lam, 0.5351) / math.pow(fr, 0.0173)
	incline := math.asin(up / step)
	slope := if up > 0.0 {
		(1.0 - lam) * math.log(2.96 * math.pow(lam, 0.305) * math.pow(fr, 0.0978) / math.pow(number,
			0.4473))
	} else {
		(1.0 - lam) * math.log(4.7 * math.pow(number, 0.1244) / (math.pow(lam, 0.3692) * math.pow(fr,
			0.5056)))
	}
	sin := math.sin(1.8 * incline)
	held := level * (1.0 + math.max(slope, 0.0) * (sin - 0.3333 * sin * sin * sin))
	assert math.abs(held / num(q, 'LiquidHoldup') - 1.0) <= 2e-6
	rho, mu := lam * rl + (1.0 - lam) * rg, lam * ml + (1.0 - lam) * mg
	y := math.log(lam / (held * held))
	s := y / (-0.0523 + 3.182 * y - 0.8725 * y * y + 0.01853 * y * y * y * y)
	f := chen(rho * v * d / mu, 4.5e-5 / d) * math.exp(s)
	return Loss{f * step / d * 0.5 * rho * v * v * 9.80665 / g, (held * rl + (1.0 - held) * rg) * 9.80665 * up}
}

fn ours_at(c map[string]json2.Any, q map[string]json2.Any) Loss {
	d := num(c, 'diameter')
	step, up := num(c, 'length') / num(c, 'steps'), num(c, 'rise') / num(c, 'steps')
	area := 0.25 * math.pi * d * d
	vl, vg := num(q, 'Ql') / area, num(q, 'Qv') / area
	if vl == 0.0 || vg == 0.0 {
		v, rho, mu := if vl == 0.0 {
			vg, num(q, 'RHOv'), num(q, 'MUv')
		} else {
			vl, num(q, 'RHOl'), num(q, 'MUl')
		}
		return Loss{hydraulics.friction_factor(rho * v * d / mu, 4.5e-5 / d) * step / d * 0.5 * rho * v * v, rho * hydraulics.gravity * up}
	}
	o := hydraulics.TwoPhase{
		liquid_speed:     vl
		gas_speed:        vg
		liquid_density:   num(q, 'RHOl')
		gas_density:      num(q, 'RHOv')
		liquid_viscosity: num(q, 'MUl')
		gas_viscosity:    num(q, 'MUv')
		surface_tension:  num(q, 'Surft')
		pressure:         num(q, 'Pressure_Initial')
		diameter:         d
		rough:            4.5e-5 / d
		rise:             up / step
	}.flow()
	return Loss{o.friction * step, o.weight * step}
}

// Each step of DWSIM's is its own formulas on its own properties, as above.
fn test_dwsims_steps() {
	mut worst := 0.0
	for c in cases() {
		for q in places(c)#[..-1] {
			x := theirs_at(c, q)
			worst = math.max(worst, math.abs(num(q, 'DpFriction') / x.friction - 1.0))
			if x.rise == 0.0 {
				assert num(q, 'DpStatic') == 0.0
			} else {
				worst = math.max(worst, math.abs(num(q, 'DpStatic') / x.rise - 1.0))
			}
		}
	}
	println("DWSIM's steps by its own formulas: ${worst:.1e}")
	assert worst <= 1e-5
}

// The whole pipe, on DWSIM's viscosities: what it says is lost to friction and to the
// rise, with differences 1 to 4 taken off, is what reflux says. What's left is the two
// equations of state's constants and the steps' second order.
fn test_whole_pipes() {
	fl := components.open(components.data_root(), [])!.fluid(.pr, cas)!
	mut steps := map[string]f64{}
	for c in cases() {
		name := at(c, 'name').str()
		d := num(c, 'diameter')
		q := places(c)
		first, mid, last := q[0].clone(), q[q.len - 2].clone(), q.last()
		inlet := flowsheet.feed_tp(fl, at(c, 'flows').as_array().map(it.f64()), num(c, 'T'), num(c, 'P'))!
		u := num(c, 'U')
		o := flowsheet.new_pipe('line',
			length:    num(c, 'length')
			diameter:  d
			rise:      num(c, 'rise')
			transport: given(q)
			heat:      if u > 0.0 { flowsheet.PipeHeat.through_wall } else { .none_ }
			u:         u * (d + wall) / d
			outside:   num(c, 'outside_T')
		)!.calculate(fl, [inlet])!
		r := o.pipe or { panic('no pipe') }
		theirs, ours := theirs_at(c, mid), ours_at(c, mid)
		// Half a step by its pressure; and by its temperature, which is a step later still:
		// its second step has the first one's.
		assert num(q[1], 'Pressure_Initial') < num(first, 'Pressure_Initial')
		assert math.abs(num(q[1], 'Temperature_Initial') - num(first, 'Temperature_Initial')) < 1e-5
		late := if u > 0.0 { 1.5 } else { 0.5 }
		friction := (num(c, 'friction') + late * (num(last, 'DpFriction') - num(first, 'DpFriction'))) * ours.friction / theirs.friction
		off := r.friction / friction - 1.0
		mut off_rise := 0.0
		if num(c, 'rise') != 0.0 {
			rise := (num(c, 'static') +
				late * (num(last, 'DpStatic') - num(first, 'DpStatic'))) * ours.rise / theirs.rise
			off_rise = r.lift / rise - 1.0
		} else {
			assert r.lift == 0.0 && num(c, 'static') == 0.0
		}
		// Its outlet has its inlet's enthalpy less the heat it says it lost, whatever the rise took.
		out := at(c, 'out').as_map()
		warm := flash.ph(fl, num(out, 'P'), inlet.h - num(c, 'heat') * 1e3 / inlet.total(), inlet.flows.map(it / inlet.total()))!
		println('${name}, ${num(c, 'steps')} steps: friction ${off:.1e} off, the rise ${off_rise:.1e}, T ${num(out, 'T') - warm.t:.1e} K; ours is ${o.outlets[0].t - warm.t:.3f} K from it; ${r.acceleration:.0f} Pa for speed')
		steps['${name} ${int(num(c, 'steps'))}'] = off
		assert math.abs(off) <= if num(c, 'steps') == 10 {
			2e-3
		} else if u > 0.0 {
			3e-3
		} else {
			8e-4
		}
		assert math.abs(off_rise) <= 6e-4
		assert math.abs(num(out, 'T') - warm.t) <= 5e-3
		if u > 0.0 {
			assert math.abs(o.energy[0].rate / (-1e3 * num(c, 'heat')) - 1.0) <= 5e-4
		}
	}
	assert steps.len == 8
	// And its own steps close on reflux's pipe as they get shorter.
	assert steps['gas 10'] > 10.0 * math.abs(steps['gas 40'])
}
