module dynamics

import flash
import flowsheet
import math
import reactors
import thermo

// What a vessel holds when a run starts (D18): from the steady answer or from its own
// start, each worked out here from its phases' molar volumes, not by what filled it.

fn test_a_lying_cylinders_level_is_its_circles() {
	c := Cylinder{
		volume: 2.0
		lying:  true
		height: 1.0
		round:  1.0
	}
	assert c.share(0.0) == 0.0
	assert math.abs(c.share(1.0) - 1.0) <= 1e-15
	assert math.abs(c.share(0.5) - 0.5) <= 1e-15
	for k in 1 .. 200 {
		height := f64(k) / 200.0
		// The part of a circle of radius ½ below a height, by its integral.
		x := 2.0 * height - 1.0
		want := 0.5 + (math.asin(x) + x * math.sqrt(1.0 - x * x)) / math.pi
		share := c.share(height)
		assert math.abs(share - want) <= 1e-15, '${height}'
		back, slope := c.level(share)
		assert math.abs(back - height) <= 1e-14, '${height}'
		// Its slope is one over the surface's width, 4/π·√(h − h²).
		assert math.abs(slope * 4.0 / math.pi * math.sqrt(height - height * height) * 2.0 - 1.0) <= 1e-12, '${height}: ${slope}'
	}
	// Nearly empty, its height goes as the share to the two thirds, and its slope, which
	// has no limit there, is held at a number.
	thin, _ := c.level(1e-12)
	assert math.abs(thin / (0.25 * math.pow(12.0 * math.pi * 1e-12, 2.0 / 3.0) / 4.0) - 1.0) <= 1e-6
	for end in [0.0, 1.0] {
		at, slope := c.level(end)
		assert at == end
		assert slope > 1e5 && slope < 1e7
	}
	assert Cylinder{
		volume: 2.0
		height: 3.0
		round:  1.0
	}.share(0.3) == 0.3
}

const start_mix_toml = '
format = 10
[components]
names = ["methane", "n-butane", "n-hexane"]
[model]
equation = "PR"
[feed.feed]
T = "310 K"
P = "20 bar"
flow = "10 mol/s"
mole_fractions = { methane = 0.5, n-butane = 0.3, n-hexane = 0.2 }
'

const start_drum_toml = '[unit.vessel]
type = "flash_drum"
in = "feed"
vapour = "gas"
liquid = "oil"
P = "10 bar"
duty = "0 W"
volume = "0.5 m3"
height_to_diameter = 2
'

const start_oil_toml = '
format = 10
[components]
names = ["n-hexane", "n-heptane"]
[model]
equation = "PR"
[feed.feed]
T = "300 K"
P = "3 bar"
flow = "10 mol/s"
mole_fractions = { n-hexane = 0.6, n-heptane = 0.4 }
'

const start_tank_toml = '[unit.vessel]
type = "tank"
in = "feed"
out = "drain"
duty = "0 W"
P = "1.1 bar"
volume = "2 m3"
outlet_flow = "10 mol/s"
'

const start_run_toml = '
[dynamic.run]
lasts = "10 min"
'

// started is what a file's one vessel holds as its run starts, and the vessel.
fn started(text string) !(Vessel, Contents) {
	l := flowsheet.load_text(text + start_run_toml, makers: reactors.makers())!
	vessels, _ := vessels_of(l)!
	assert vessels.len == 1
	v := vessels[0]
	return v, if text.contains('start = {') {
		v.from_own(l)!
	} else {
		v.from_steady(l.solve()!, l)!
	}
}

// no_start is why it doesn't start.
fn no_start(text string) string {
	started(text) or { return err.msg() }
	return 'it started'
}

// spaces are the volumes of a vessel's vapour and of its liquid, m³, and its moles.
fn spaces(c Contents) (f64, f64, f64) {
	mut total := 0.0
	for x in c.n {
		total += x
	}
	mut gas, mut oil := 0.0, 0.0
	for ph in c.state.phases {
		if ph.label == .vapor {
			gas += ph.fraction * total * ph.state.v
		} else {
			oil += ph.fraction * total * ph.state.v
		}
	}
	return gas, oil, total
}

// segment is a circle's share below a height.
fn segment(height f64) f64 {
	x := 2.0 * height - 1.0
	return 0.5 + (math.asin(x) + x * math.sqrt(1.0 - x * x)) / math.pi
}

fn within(a f64, b f64, tol f64) bool {
	return math.abs(a - b) <= tol * math.abs(b)
}

fn test_a_drum_starts_with_the_steady_answers_phases_at_its_level() {
	for shape, share in {
		'':                  0.3
		'shape = "lying"\n': segment(0.3)
	} {
		text := start_mix_toml + start_drum_toml + shape + 'level = 0.3\n'
		v, c := started(text)!
		gas, oil, total := spaces(c)
		assert within(oil, share * 0.5, 1e-13), '${oil}'
		assert within(gas, (1.0 - share) * 0.5, 1e-13), '${gas}'
		// Its phases are the outlets', and all it holds is what they hold.
		l := flowsheet.load_text(text)!
		sol := l.solve()!
		streams := [sol.streams['gas'], sol.streams['oil']]
		n_gas := gas / streams[0].result.phases.filter(it.label == .vapor)[0].state.v
		n_oil := oil / streams[1].result.phases.filter(it.label != .vapor)[0].state.v
		mut energy := 0.0
		for i in 0 .. 3 {
			want := n_gas * streams[0].flows[i] / streams[0].total() +
				n_oil * streams[1].flows[i] / streams[1].total()
			assert within(c.n[i], want, 1e-13), '${i}: ${c.n[i]} ${want}'
		}
		assert within(c.state.beta, n_gas / (n_gas + n_oil), 1e-13)
		assert within(total, n_gas + n_oil, 1e-13)
		// It's kept by its volume and duty, so its energy is U = H − P·V.
		energy = n_gas * streams[0].h + n_oil * streams[1].h - 1e6 * 0.5
		assert math.abs(c.energy - energy) <= 1e-12 * total * 1e5, '${c.energy} ${energy}'
		assert v.basis == [flash.Held.u, .v]!
	}
	// Full of either: the other's outlet is there, with nothing behind it.
	_, gas := started(start_mix_toml + start_drum_toml + 'level = 0\n')!
	assert gas.state.phases.len == 1 && gas.state.beta == 1.0
	_, oil := started(start_mix_toml + start_drum_toml + 'level = 1\n')!
	assert oil.state.phases.len == 1 && oil.state.beta == 0.0
}

fn test_a_drum_whose_steady_answer_has_one_phase() {
	hot := start_mix_toml.replace('310 K', '450 K')
	assert no_start(hot + start_drum_toml + 'level = 0.4\n').contains('its steady answer has no liquid')
	_, gas := started(hot + start_drum_toml + 'level = 0\n')!
	a, b, _ := spaces(gas)
	assert within(a, 0.5, 1e-13) && b == 0.0
	// With no level in the file, that's what it starts with.
	_, same := started(hot + start_drum_toml)!
	assert same.n == gas.n
	cold := start_oil_toml + start_drum_toml.replace('10 bar', '2 bar')
	full := no_start(cold + 'level = 0.4\n')
	assert full.contains('its steady answer has no vapour'), full
	assert no_start(cold).contains('its steady answer has no vapour')
	_, oil := started(cold + 'level = 1\n')!
	c, d, _ := spaces(oil)
	assert c == 0.0 && within(d, 0.5, 1e-13)
}

fn test_a_tank_starts_at_its_level_or_with_its_own() {
	for shape, share in {
		'':                  0.3
		'shape = "lying"\n': segment(0.3)
	} {
		v, c := started(start_oil_toml + start_tank_toml + shape + 'level = 0.3\n')!
		gas, oil, total := spaces(c)
		assert gas == 0.0 && within(oil, share * 2.0, 1e-13)
		assert within(c.n[0], 0.6 * total, 1e-13)
		assert c.state.t == 300.0 || math.abs(c.state.t - 300.0) < 1.0
		assert within(c.state.p, 1.1e5, 1e-15)
		// Open, it's kept by its pressure, and its energy is H.
		assert v.basis == [flash.Held.h, .p]!
		// Its own start at a P is to its level, at its own T and mixture.
		_, own := started(start_oil_toml + start_tank_toml + shape +
			'level = 0.3\nstart = { T = "320 K", P = "1.2 bar", mole_fractions = { n-hexane = 0.1, n-heptane = 0.9 } }\n')!
		_, filled, held := spaces(own)
		assert within(filled, share * 2.0, 1e-13), '${filled} ${held}'
		assert own.state.t == 320.0 && within(own.state.p, 1.2e5, 1e-15)
		assert within(own.n[1], 0.9 * held, 1e-13)
	}
	_, some := started(start_oil_toml + start_tank_toml +
		'level = 0.3\nstart = { T = "320 K", amount = "1.5 kmol", mole_fractions = { n-hexane = 0.1, n-heptane = 0.9 } }\n')!
	_, _, held := spaces(some)
	assert within(held, 1500.0, 1e-15) && within(some.state.p, 1.1e5, 1e-15)

	hot := 'start = { T = "360 K", amount = "1 kmol", mole_fractions = { n-hexane = 0.6, n-heptane = 0.4 } }\n'
	assert no_start(start_oil_toml + start_tank_toml + hot).contains('its start boils at 360')
	boiling := start_oil_toml.replace('"300 K"', '"390 K"') + start_tank_toml
	assert no_start(boiling + 'level = 0.3\n').contains('it boils in the steady answer')
	unset := start_oil_toml + start_tank_toml.replace('P = "1.1 bar"\n', '')
	assert no_start(unset +
		'start = { T = "300 K", amount = "1 kmol", mole_fractions = { n-hexane = 0.6, n-heptane = 0.4 } }\n').contains('needs its P')
	_, given := started(unset +
		'start = { T = "300 K", P = "2 bar", mole_fractions = { n-hexane = 0.6, n-heptane = 0.4 } }\n')!
	assert given.state.p == 2e5
}

// Its own start in a closed vessel: at a T and P, as much as fills it; or so much at a
// T, whose pressure is found, from a gas's, one half boiled or a liquid's.
fn test_a_closed_vessel_starts_with_its_own() {
	mix := 'mole_fractions = { methane = 0.5, n-butane = 0.3, n-hexane = 0.2 } }\n'
	_, at := started(start_mix_toml + start_drum_toml + 'start = { T = "300 K", P = "5 bar", ' + mix)!
	gas, oil, _ := spaces(at)
	assert within(gas + oil, 0.5, 1e-13)
	assert at.state.t == 300.0 && at.state.p == 5e5
	mut kinds := []int{}
	for amount in ['10 mol', '1 kmol', '6 kmol'] {
		_, c := started(start_mix_toml + start_drum_toml + 'start = { T = "300 K", amount = "${amount}", ' + mix)!
		g, o, total := spaces(c)
		assert within(g + o, 0.5, 1e-9), amount
		assert within(total, if amount == '10 mol' {
			10.0
		} else if amount == '1 kmol' {
			1000.0
		} else {
			6000.0
		}, 1e-14)
		assert c.state.t == 300.0
		// The flash at the pressure it found has the same phases.
		l := flowsheet.load_text(start_mix_toml + start_drum_toml)!
		again := flash.pt(l.fluid.model, 300.0, c.state.p, [0.5, 0.3, 0.2])!
		assert again.phases.len == c.state.phases.len, amount
		assert math.abs(again.beta - c.state.beta) <= 1e-7, amount
		kinds << c.state.phases.len
	}
	assert kinds == [1, 2, 1]
	why := no_start(start_mix_toml + start_drum_toml + 'start = { T = "300 K", amount = "50 kmol", ' + mix)
	assert why.contains('its start, 50000.0 mol at 300.0 K in 0.5 m³, has no state'), why
	none_given := no_start(start_mix_toml + start_drum_toml + 'level = 0.3\n# start = {\n')
	assert none_given.contains('needs its start'), none_given
}

const start_reactor_toml = '
format = 10
[components]
names = ["n-butane", "isobutane"]
[model]
equation = "PR"
[feed.feed]
T = "400 K"
P = "3 bar"
flow = "2 mol/s"
mole_fractions = { n-butane = 0.9, isobutane = 0.1 }
[reaction.isomerisation]
equation = "n-butane = isobutane"
law = "power_law"
k = { A = "0.2 mol/(m^3*s*Pa)", Ea = "35 kJ/mol" }
orders = { n-butane = 1 }
K = "none"
per = "volume"
[unit.vessel]
type = "cstr"
in = "feed"
out = "made"
reactions = ["isomerisation"]
volume = "0.5 m3"
'

fn test_a_reactor_starts_full_of_what_it_makes() {
	for keys, basis in {
		'adiabatic = true\n':                    [flash.Held.h, .p]!
		'T = "400 K"\n':                         [flash.Held.t, .p]!
		'adiabatic = true\npressure = "free"\n': [flash.Held.u, .v]!
		'T = "400 K"\npressure = "free"\n':      [flash.Held.t, .v]!
	} {
		v, c := started(start_reactor_toml + keys)!
		gas, oil, total := spaces(c)
		assert within(gas + oil, 0.5, 1e-13), keys
		assert v.basis == basis, keys
		l := flowsheet.load_text(start_reactor_toml + keys, makers: reactors.makers())!
		made := l.solve()!.streams['made']
		assert within(c.n[1] / total, made.flows[1] / made.total(), 1e-13), keys
		// By its pressure its energy is H, and by its volume U.
		want := made.h - if basis[1] == .v { made.p * 0.5 / total } else { 0.0 }
		assert math.abs(c.energy / total - want) <= 1e-9, keys
	}
}

// vessel_run is a file's run, its vessel started as it says.
fn vessel_run(text string) !Result {
	l := flowsheet.load_text(text, makers: reactors.makers())!
	return run(l, l.dynamics[0])!
}

// A drum kept at a temperature as its pressure falls: the heat it takes is what its
// contents gained and its outlets took, U's and H's, which its closure adds up, to what
// its steps leave.
fn test_the_heat_a_vessel_kept_at_its_temperature_takes() {
	text := start_mix_toml + start_drum_toml.replace('duty = "0 W"', 'T = "300 K"') + 'level = 0.4\n' + '
[unit.gas_valve]
type = "valve"
in = "gas"
out = "fuel"
outlet_P = "4 bar"
opening = 0.4
[unit.oil_valve]
type = "valve"
in = "oil"
out = "product"
outlet_P = "4 bar"
opening = 0.5
[dynamic.run]
lasts = "10 min"
every = "10 s"
tol = 1e-9
changes = [{ at = "1 min", over = "1 min", set = "unit.gas_valve.opening", to = 0.8 }]
'
	r := vessel_run(text)!
	assert r.stopped == none
	v := r.vessels[0]
	assert v.t.all(it == 300.0)
	assert v.p.last() < 0.75 * v.p[0]
	assert r.closure.energy <= 1e-7, '${r.closure.energy}'
	// Its duty over a time in which it changes, from the first law: worked out from what
	// it holds and what passes, by the trapezium rule on ten-second steps. The heats of
	// formation go with the amounts, so they're left out.
	l := flowsheet.load_text(text, makers: reactors.makers())!
	fl := l.fluid
	mut gained, mut net := []f64{}, []f64{}
	duty := r.energies.filter(it.unit == 'vessel')[0].rate
	feed := l.solve()!.streams['feed']
	gas, oil := r.streams.filter(it.name == 'gas')[0], r.streams.filter(it.name == 'oil')[0]
	for k in 0 .. r.times.len {
		total := v.amount[k]
		at := flash.pt(fl.model, 300.0, v.p[k], v.n[k].map(it / total))!
		mut h, mut goes := 0.0, 0.0
		for ph in at.phases {
			each := fl.props(ph.state).h
			h += ph.fraction * each
			goes += each * if ph.label == .vapor { gas.flow[k] } else { oil.flow[k] }
		}
		mut formed, mut passes := 0.0, 0.0
		for i, c in fl.ideal {
			dhf := c.dhf or { 0.0 }
			formed += v.n[k][i] * dhf
			passes += (feed.flows[i] - gas.flows[k][i] - oil.flows[k][i]) * dhf
		}
		gained << h * total - v.p[k] * 0.5 - formed
		net << duty[k] + feed.total() * feed.h - goes - passes
	}
	mut worst := 0.0
	for k in 1 .. r.times.len {
		by := (net[k] + net[k - 1]) / 2.0 * (r.times[k] - r.times[k - 1])
		worst = math.max(worst, math.abs(gained[k] - gained[k - 1] - by))
	}
	// The trapezium's own, 3 kJ, where a step moves 500 kJ of heat and V·P by 20.
	println('kept at its T: ${worst:.3g} J a step')
	assert worst <= 4e3
}

// What isn't there can't be held: a step that would take a compound below nothing is
// refused, but for rounding, and so is an empty vessel.
fn test_a_vessel_holds_no_less_than_nothing() {
	l := flowsheet.load_text(start_oil_toml + start_tank_toml + 'level = 0.3\n' + start_run_toml)!
	vessels, _ := vessels_of(l)!
	v := vessels[0].based(300.0)
	c := v.from_steady(l.solve()!, l)!
	mut y := c.n.clone()
	y << c.energy - c.n[0] * v.base[0] - c.n[1] * v.base[1]
	kept := Kept{
		p: 1.1e5
	}
	assert v.state(y, 0, false, kept, c.state)!.n == c.n
	total := c.n[0] + c.n[1]
	// By rounding alone: none of it, with the energy of what's left.
	y[2] = c.n[0] * (v.fl.props(v.from_own_pure(l)!).h - v.base[0])
	y[0], y[1] = c.n[0], -1e-12 * total
	now := v.state(y, 0, false, kept, c.state)!
	assert now.n == [c.n[0], 0.0]
	assert now.total == c.n[0]
	y[1] = -1e-3 * total
	if _ := v.state(y, 0, false, kept, c.state) {
		assert false, 'less than nothing'
	} else {
		assert err.msg().contains('would hold -') && err.msg().contains('mol of component 2')
	}
	if _ := v.state([0.0, 0.0, 0.0], 0, false, kept, c.state) {
		assert false, 'nothing'
	} else {
		assert err.msg() == 'vessel is empty', err.msg()
	}
}

// from_own_pure is hexane alone as the tank would have it.
fn (v Vessel) from_own_pure(l flowsheet.Loaded) !thermo.State {
	return flash.pt(l.fluid.model, 300.0, 1.1e5, [1.0, 0.0])!.phases[0].state
}

// A tank that boils and a reactor that condenses are nothing these equations hold, so the
// run stops there, with what it had.
fn test_what_a_vessel_cannot_hold_stops_a_run() {
	boils := vessel_run(start_oil_toml + start_tank_toml.replace('duty = "0 W"', 'duty = "2 MW"') +
		'level = 0.3\nstart = { T = "300 K", P = "1.1 bar", mole_fractions = { n-hexane = 0.6, n-heptane = 0.4 } }\n[dynamic.run]\nlasts = "2 h"\nfrom = "start"\n')!
	why := (boils.stopped or { panic('it went on') }).why
	assert why.contains('vessel boils, at 354.4'), why
	assert why.contains('a tank open to the air holds a liquid'), why
	t := boils.vessels[0].t.last()
	assert t > 340.0 && t < 354.47

	over := vessel_run(start_oil_toml + start_tank_toml.replace('outlet_flow = "10 mol/s"', 'outlet_flow = "0 mol/s"') +
		'level = 0.3\nstart = { T = "300 K", P = "1.1 bar", mole_fractions = { n-hexane = 0.6, n-heptane = 0.4 } }\n[dynamic.run]\nlasts = "2 h"\nfrom = "start"\n')!
	filled := (over.stopped or { panic('it went on') }).why
	assert filled.contains('vessel overflows'), filled
	assert over.vessels[0].level.last() > 0.9

	wet := vessel_run(start_reactor_toml + 'duty = "0 W"\n[dynamic.run]\nlasts = "2 h"\nchanges = [{ at = "1 min", set = "unit.vessel.duty", to = "-60 kW" }]\n')!
	cold := (wet.stopped or { panic('it went on') }).why
	assert cold.contains('vessel is in 2 phases'), cold
	assert cold.contains('a stirred reactor takes one'), cold
	assert wet.times.last() >= 60.0
}

// So much of a mixture in its volume, from next to nothing to nearly all it could take,
// at temperatures from cold to above every critical one: each is found.
fn test_own_starts_of_any_amount() {
	l := flowsheet.load_text(start_mix_toml + start_drum_toml + start_run_toml)!
	vessels, _ := vessels_of(l)!
	mut phases := map[int]int{}
	for t in [220.0, 260.0, 300.0, 380.0, 460.0, 560.0] {
		for total in [0.1, 10.0, 100.0, 500.0, 1500.0, 3000.0, 4500.0] {
			v := Vessel{
				...vessels[0]
				holds: flowsheet.Holdup{
					...vessels[0].holds
					own: flowsheet.OwnStart{t, [0.5, 0.3, 0.2], total, 0.0}
				}
			}
			c := v.from_own(l) or {
				assert false, '${total} mol at ${t} K: ${err.msg()}'
				continue
			}
			gas, oil, all := spaces(c)
			assert within(gas + oil, 0.5, 1e-9) && within(all, total, 1e-13), '${total} mol at ${t} K'
			assert c.state.t == t
			phases[c.state.phases.len]++
		}
	}
	println('phases: ${phases}')
	assert phases[1] > 10 && phases[2] > 10
}

// A reactor's contents fill it, so its start is a state, and heats of reaction need a heat
// of formation for all that reacts.
fn test_what_a_reactors_start_needs() {
	why := no_start(start_reactor_toml + 'adiabatic = true\nstart = { T = "300 K", amount = "10 mol", mole_fractions = { n-butane = 1 } }\n')
	assert why.contains('its contents fill it, so its P says how much there is'), why
	for keys, needs in {
		'adiabatic = true\n': true
		'T = "400 K"\n':      false
	} {
		l := flowsheet.load_text(start_reactor_toml + keys, makers: reactors.makers())!
		u := l.sheet.units[0].unit
		fl := thermo.Fluid{
			...l.fluid
			ideal: l.fluid.ideal.map(thermo.IdealGas{
				...it
				dhf: none
			})
		}
		if u is reactors.Cstr {
			u.making(fl) or {
				assert needs && err.msg().contains('has no ΔH°f'), err.msg()
				continue
			}
			assert !needs, keys
		}
	}
}
