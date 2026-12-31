module dynamics

import flash
import flowsheet
import math
import reactors

// The Jacobian of everything (D17) against differences of how fast it all moves, on
// flowsheets with each kind of vessel, setter and controller; and what sets each flow
// (D20), the vessel a valve lets into and how far above its pressure its outlet is, with
// the flow that gives worked out here from the pressures.

const three_toml = '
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

const drum_toml = '
[unit.drum]
type = "flash_drum"
in = "feed"
vapour = "gas"
liquid = "oil"
P = "10 bar"
volume = "0.5 m3"
'

const valves_toml = '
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
characteristic = "equal percentage"
'

fn loaded(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, makers: reactors.makers())!
}

// ready is a file's first run, ready to move, and its start in its own units.
fn ready(text string) !(Motion, []f64) {
	l := loaded(text)!
	plan := l.dynamics[0]
	mut w := Watcher(Unwatched{})
	mut sol := ?flowsheet.Solution(none)
	if plan.steady {
		sol = l.solve()!
	}
	mut r, y := motion(l, plan, sol, mut w)!
	r.size = r.sizes_of(r.instant(0.0, y, false)!.now)
	return r, y
}

// jacobian_error is the largest difference between an entry of the Jacobian and the
// central differences' of the same, over that row's largest, in the integrator's units.
fn jacobian_error(mut r Motion, t f64, y []f64, h f64) !(f64, int, int) {
	n := y.len
	got := r.instant(t, y, true)!
	r.near = got.now.map(it.r)
	r.guess = got.flows.clone()
	mut worst, mut row, mut col := 0.0, -1, -1
	mut by := []f64{len: n * (n + 1)}
	for j in 0 .. n + 1 {
		mut up, mut down := y.clone(), y.clone()
		mut dt := 0.0
		if j < n {
			up[j] += h * r.size[j]
			down[j] -= h * r.size[j]
		} else {
			dt = h
		}
		a := r.instant(t + dt, up, false)!.dy
		b := r.instant(t - dt, down, false)!.dy
		for i in 0 .. n {
			by[i * (n + 1) + j] = (a[i] - b[i]) / (2.0 * h) / r.size[i]
		}
	}
	for i in 0 .. n {
		// A row slower than 1e-4 a second is measured by that: its differences are rounding.
		mut most := 1e-4
		for j in 0 .. n + 1 {
			most = math.max(most, math.abs(by[i * (n + 1) + j]))
		}
		for j in 0 .. n + 1 {
			mine := if j < n {
				got.jac[i * n + j] * r.size[j] / r.size[i]
			} else {
				got.dfdt[i] / r.size[i]
			}
			e := math.abs(mine - by[i * (n + 1) + j]) / most
			if !(e <= worst) {
				worst, row, col = e, i, j
			}
		}
	}
	return worst, row, col
}

// Off a heater, through a valve into a second vessel, drained_toml by its own weight.
const two_toml = '
[unit.heater]
type = "heater"
in = "oil"
out = "warm"
duty = "10 kW"
pressure_drop = "0.2 bar"
[unit.let_down]
type = "valve"
in = "warm"
out = "wet"
outlet_P = "3 bar"
opening = 0.5
[unit.second]
type = "flash_drum"
in = "wet"
vapour = "gas2"
liquid = "oil2"
duty = "0 W"
volume = "0.3 m3"
shape = "lying"
level = 0.3
vapour_flow = "3 mol/s"
liquid_flow = "5 mol/s"
[unit.gas_valve]
type = "valve"
in = "gas"
out = "fuel"
outlet_P = "8 bar"
opening = 0.4
'

const hexane_toml = '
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
[unit.inlet]
type = "valve"
in = "feed"
out = "in"
outlet_P = "1.1 bar"
opening = 0.3
[unit.tank]
type = "tank"
in = "in"
out = "drain"
P = "1.1 bar"
volume = "2 m3"
shape = "lying"
level = 0.4
'

const drained_toml = '
[unit.outlet]
type = "valve"
in = "drain"
out = "product"
outlet_P = "1 bar"
opening = 0.7
'

const making_toml = '
format = 10
[components]
names = ["n-butane", "isobutane", "propane"]
[model]
equation = "PR"
[feed.feed]
T = "400 K"
P = "3 bar"
flow = "2 mol/s"
mole_fractions = { n-butane = 0.8, isobutane = 0.1, propane = 0.1 }
[reaction.isomerisation]
equation = "n-butane = isobutane"
law = "power_law"
k = { A = "0.2 mol/(m^3*s*Pa)", Ea = "35 kJ/mol" }
orders = { n-butane = 1 }
K = "none"
per = "volume"
[unit.reactor]
type = "cstr"
in = "feed"
out = "made"
reactions = ["isomerisation"]
volume = "0.5 m3"
'

// Two liquids that boil far apart, hot enough to choke a valve and too cold to boil.
const choked_toml = '
format = 10
[components]
names = ["n-butane", "n-pentane"]
[model]
equation = "PR"
[feed.feed]
T = "350 K"
P = "12 bar"
molar_flows = { n-butane = "6 mol/s", n-pentane = "4 mol/s" }
[unit.inlet]
type = "valve"
in = "feed"
out = "wet"
outlet_P = "3 bar"
opening = 0.5
[unit.drum]
type = "flash_drum"
in = "wet"
vapour = "gas"
liquid = "oil"
P = "3 bar"
duty = "0 W"
volume = "0.5 m3"
vapour_flow = "2 mol/s"
liquid_flow = "8 mol/s"
'

// Its gas by a pipe and a reactor to its valve: the pipe can only be differenced, so what
// goes through is found by its values (M16's D18). A controller reads what's on the way.
const piped_toml = three_toml.replace('format = 10', 'format = 11') + drum_toml + 'duty = "0 W"\n' +
	valves_toml.replace('in = "gas"', 'in = "cracked"') + '
[unit.gas_line]
type = "pipe"
in = "gas"
out = "far"
length = "400 m"
diameter = "60 mm"
rise = "20 m"
U = "10 W/(m^2*K)"
outside_T = "320 K"
[unit.cracker]
type = "yield_reactor"
in = "far"
out = "cracked"
reactant = "n-butane"
conversion = "50 %"
yields = { methane = "70 %" }
rest = "n-hexane"
duty = "50 kW"
[controller.heat]
reads = "gas_line.duty + (far.T + cracked.T - 700 K)*(10 [W/K])"
set_point = "1 kW"
moves = "unit.drum.duty"
between = ["-50 kW", "50 kW"]
action = "reverse"
range = ["0 kW", "10 kW"]
gain = 0.5
'

struct Case {
	name string
	text string
	most f64
}

// Cases started where an outlet is closing, whose differences take a smaller step than
// 1e-5 of each state's size.
const nearly = {
	'nearly out of liquid':                     1e-6
	'nearly full of liquid':                    1e-8
	'nearly out of what it is told to let out': 1e-6
}

fn test_the_jacobian_is_the_differences() {
	run := '[dynamic.run]\nlasts = "10 min"\n'
	flows := three_toml.replace('flow = "10 mol/s"\nmole_fractions = { methane = 0.5, n-butane = 0.3, n-hexane = 0.2 }',
		'molar_flows = { methane = "5 mol/s", n-butane = "3 mol/s", n-hexane = "2 mol/s" }')
	cases := [
		// Within the last ten-thousandth of its liquid, and of its vapour, where an
		// outlet closes: a tenth of that is 1e-7 of all it holds.
		Case{'nearly out of liquid', three_toml + drum_toml + 'duty = "0 W"\nlevel = 6e-5\n' + valves_toml + run, 1e-6},
		Case{'nearly full of liquid', three_toml + drum_toml + 'duty = "0 W"\nlevel = 0.99994\n' + valves_toml + run, 1e-6},
		Case{'nearly out of what it is told to let out', three_toml + drum_toml + 'duty = "0 W"\nlevel = 6e-5\nvapour_flow = "5 mol/s"\nliquid_flow = "0.3 kg/s"\n' + run, 1e-6},
		Case{'fed through a valve', flows + drum_toml.replace('in = "feed"', 'in = "wet"') + 'duty = "0 W"\nvapour_flow = "5 mol/s"\nliquid_flow = "4 mol/s"\n' + '
[unit.inlet]
type = "valve"
in = "feed"
out = "wet"
outlet_P = "12 bar"
opening = 0.5
[dynamic.run]
lasts = "10 min"
changes = [
	{ at = "0 s", over = "4 min", set = "feed.feed.molar_flows.methane", to = "6 mol/s" },
	{ at = "0 s", over = "4 min", set = "feed.feed.T", to = "320 K" },
]
', 1e-6},
		Case{'choked on a liquid that is not boiling', choked_toml + '
[dynamic.run]
lasts = "10 min"
changes = [
	{ at = "0 s", over = "4 min", set = "feed.feed.molar_flows.n-butane", to = "7 mol/s" },
	{ at = "0 s", over = "3 min", set = "feed.feed.T", to = "345 K" },
]
', 1e-6},
		Case{'held at its pressure, fed by one after it', three_toml + '
[unit.low]
type = "flash_drum"
in = "wet"
vapour = "gas2"
liquid = "oil2"
P = "3 bar"
duty = "0 W"
volume = "0.3 m3"
pressure = "held"
liquid_flow = "4 mol/s"
' + drum_toml + 'duty = "0 W"\n' + valves_toml.replace('out = "product"\noutlet_P = "4 bar"', 'out = "wet"\noutlet_P = "3 bar"') + run, 1e-6},
		Case{'a tank kept at its T as its pressure changes', hexane_toml + 'T = "310 K"\n' + drained_toml + '
[dynamic.run]
lasts = "10 min"
changes = [
	{ at = "0 s", over = "1 min", set = "unit.tank.P", to = "3 bar" },
	{ at = "0 s", over = "5 min", set = "unit.tank.T", to = "315 K" },
]
', 1e-6},
		Case{'valves', three_toml + drum_toml + 'duty = "0 W"\n' + valves_toml + run, 1e-6},
		Case{'held at its T', three_toml + drum_toml + 'T = "300 K"\n' + valves_toml + run, 1e-6},
		Case{'held at its pressure', three_toml + drum_toml + 'duty = "5 kW"\npressure = "held"\nliquid_flow = "4 mol/s"\n' + run, 1e-6},
		Case{'both', three_toml + drum_toml + 'T = "300 K"\npressure = "held"\nliquid_flow = "0.3 kg/s"\n' + run, 1e-6},
		Case{'two in a row, with a heater between', three_toml + drum_toml + 'duty = "0 W"\n' + two_toml + run, 1e-6},
		Case{'controlled', three_toml + drum_toml + 'duty = "0 W"\n' + valves_toml + '
[controller.pressure]
reads = "drum.P"
set_point = "10.1 bar"
moves = "unit.gas_valve.opening"
action = "direct"
range = ["0 bar", "20 bar"]
gain = 4
integral_time = "60 s"
derivative_time = "5 s"
[controller.heat]
reads = "gas.F + drum.amount*(1e-3 [1/s])"
set_point = "6 mol/s"
moves = "unit.drum.duty"
between = ["-50 kW", "50 kW"]
action = "reverse"
range = ["0 mol/s", "20 mol/s"]
gain = 0.5
lag = "3 s"
' + run, 1e-6},
		Case{'through a pipe and a yield reactor to its valve', piped_toml + run, 1e-6},
		Case{'a tank kept at its T', hexane_toml + 'T = "310 K"\n' + drained_toml + run, 1e-6},
		Case{'a tank heated', hexane_toml + 'duty = "3 kW"\n' + drained_toml + run, 1e-6},
		Case{'as things change', flows + drum_toml + 'T = "300 K"\npressure = "held"\nliquid_flow = "4 mol/s"\n' + '
[dynamic.run]
lasts = "10 min"
changes = [
	{ at = "0 s", over = "5 min", set = "unit.drum.T", to = "310 K" },
	{ at = "0 s", over = "4 min", set = "unit.drum.P", to = "12 bar" },
	{ at = "0 s", over = "4 min", set = "unit.drum.liquid_flow", to = "5 mol/s" },
	{ at = "0 s", over = "4 min", set = "feed.feed.molar_flows.methane", to = "6 mol/s" },
	{ at = "0 s", over = "4 min", set = "feed.feed.T", to = "320 K" },
]
', 1e-6},
		Case{'a tank as its pressure changes', hexane_toml + 'duty = "3 kW"\n' + drained_toml + 'characteristic = "equal percentage"\n' + '
[dynamic.run]
lasts = "10 min"
changes = [
	{ at = "0 s", over = "5 min", set = "unit.tank.P", to = "1.3 bar" },
	{ at = "0 s", over = "5 min", set = "unit.outlet.outlet_P", to = "0.9 bar" },
	{ at = "0 s", over = "5 min", set = "unit.outlet.opening", to = 0.9 },
]
', 1e-6},
		Case{'a reactor at its pressure', making_toml + 'adiabatic = true\n' + run, 1e-6},
		Case{'a reactor kept at its T', making_toml + 'T = "410 K"\n' + run, 1e-6},
		Case{'a reactor let out by a valve', making_toml + 'duty = "1 kW"\npressure = "free"\n' + '
[unit.outlet]
type = "valve"
in = "made"
out = "product"
outlet_P = "1 bar"
opening = 0.7
' + run, 1e-6},
	]
	mut wrong := []string{}
	for c in cases {
		mut r, y := ready(c.text) or { panic('${c.name}: ${err.msg()}') }
		mut at := y.clone()
		// Off the steady answer, where nothing cancels, but where that opens the outlet.
		for k in 0 .. r.vessels[0].states() {
			at[k] += r.size[k] * if c.name in nearly { 0.0 } else { 0.003 } * f64(k % 3 - 1)
		}
		e, i, j := jacobian_error(mut r, 0.0, at, nearly[c.name] or { 1e-5 })!
		println('${c.name}: ${e:.2e} at ${i}, ${j} of ${y.len}')
		if !(e <= c.most) {
			wrong << c.name
		}
	}
	assert wrong == []
}

const feeding_toml = '
format = 10
[components]
names = ["n-butane", "n-pentane", "n-hexane"]
[model]
equation = "PR"
[feed.feed]
T = "330 K"
P = "8 bar"
flow = "10 mol/s"
mole_fractions = { n-butane = 0.5, n-pentane = 0.3, n-hexane = 0.2 }
[unit.high]
type = "flash_drum"
in = "feed"
vapour = "gas"
liquid = "oil"
P = "3.5 bar"
duty = "0 W"
volume = "0.5 m3"
level = 0.4
vapour_flow = "1 mol/s"
[unit.let_down]
type = "valve"
in = "oil"
out = "let"
outlet_P = "2.5 bar"
opening = 0.5
Kv = "2 m3/h"
'

const second_toml = '
[unit.low]
type = "flash_drum"
in = "wet"
vapour = "gas2"
liquid = "oil2"
duty = "0 W"
volume = "0.3 m3"
vapour_flow = "1 mol/s"
liquid_flow = "8 mol/s"
[dynamic.run]
lasts = "10 min"
'

// by_hand is what a path's valve lets through from its vessel's liquid to p2, mol/s.
fn by_hand(r Motion, got Instant, k int, p2 f64) !f64 {
	p := r.net.paths[k]
	s := opened(r.l.sheet.units[p.valve].unit) or { return error('no opening') }
	src := r.vessels[p.vessel].leaving(got.now[p.vessel], if p.port == 0 {
		'vapour'
	} else {
		'liquid'
	}, 0)
	one := src.entry.through(Setting{
		k:    s.kv / 10.0 * s.opening
		head: src.head
		p2:   p2
		xt:   s.xt
		fl:   s.fl
	}, r.vessels[p.vessel].fl, 0.0, 0)!
	return one.w / src.mw
}

struct Way {
	text string
	into int
	over f64 // Pa
}

// on_gas is that drum with its valve on its gas: its liquid boils, so a valve on that is
// choked and what's after it doesn't matter.
fn on_gas() string {
	return feeding_toml.replace('vapour_flow = "1 mol/s"', 'liquid_flow = "8 mol/s"').replace('in = "oil"',
		'in = "gas"')
}

fn test_what_a_valve_lets_into() {
	for name, way in {
		'at once':            Way{'', 1, 0.0}
		'a heater':           Way{'type = "heater"\nduty = "1 kW"\npressure_drop = "0.2 bar"', 1, 0.2e5}
		'a valve by a drop':  Way{'type = "valve"\ndelta_P = "0.5 bar"', 1, 0.5e5}
		'a valve to a P':     Way{'type = "valve"\noutlet_P = "2 bar"', -1, 0.0}
		'a mixer':            Way{'type = "mixer"', 1, 0.0}
		'a mixer with its P': Way{'type = "mixer"\nP = "2 bar"', -1, 0.0}
	} {
		mut text := on_gas()
		if way.text == '' {
			text += second_toml.replace('"wet"', '"let"')
		} else {
			ins := if way.text.contains('mixer') { 'in = ["let", "more"]' } else { 'in = "let"' }
			if way.text.contains('mixer') {
				text += '[feed.more]\nT = "320 K"\nP = "5 bar"\nflow = "1 mol/s"\nmole_fractions = { n-butane = 1 }\n'
			}
			text += '[unit.between]\n${way.text}\n${ins}\nout = "wet"\n' + second_toml
		}
		mut r, y := ready(text) or { panic('${name}: ${err.msg()}') }
		k := r.net.paths.index_of('gas')
		p := r.net.paths[k]
		assert p.setter == .valve && p.into == way.into, name
		assert math.abs(p.over - way.over) <= 1e-9, '${name}: ${p.over}'
		got := r.instant(0.0, y, false)!
		p2 := if way.into < 0 { 2.5e5 } else { got.now[1].r.p + way.over }
		want := by_hand(r, got, k, p2)!
		assert want > 0.1 && !got.choked[k], '${name}: ${want}'
		assert math.abs(got.flows[k] / want - 1.0) <= 1e-13, '${name}: ${got.flows[k]}, not ${want}'
	}
}

fn (p []Path) index_of(name string) int {
	for k, x in p {
		if x.name == name {
			return k
		}
	}
	return -1
}

// Machines, by the drop or the rise the file gives them.
fn test_what_a_machine_does_on_the_way() {
	for name, way in {
		'a pump':       Way{'type = "pump"\ndelta_P = "3 bar"\nefficiency = 0.7', 1, -3e5}
		'a compressor': Way{'type = "compressor"\ndelta_P = "3 bar"\nefficiency = 0.75', 1, -3e5}
		'an expander':  Way{'type = "expander"\ndelta_P = "0.5 bar"\nefficiency = 0.75', 1, 0.5e5}
	} {
		text := on_gas() + '[unit.between]\n${way.text}\nin = "let"\nout = "wet"\n' + second_toml
		l := loaded(text)!
		vessels, _ := vessels_of(l)!
		paths := network(l, vessels)!.paths
		p := paths[paths.index_of('gas')]
		assert p.into == way.into && math.abs(p.over - way.over) <= 1e-9, '${name}: ${p.over}'
	}
}

// A valve by its drop, to the end of the flowsheet: it keeps the outlet pressure the
// steady answer gave it, which is no difference from the vessel's.
fn test_a_valve_by_its_drop_keeps_its_steady_outlet() {
	mut r, y := ready(on_gas().replace('outlet_P = "2.5 bar"', 'delta_P = "1.5 bar"') +
		'[dynamic.run]\nlasts = "10 min"\n')!
	mut at := y.clone()
	for i in 0 .. 3 {
		at[i] *= 1.02
	}
	got := r.instant(0.0, at, false)!
	assert math.abs(got.now[0].r.p - 3.5e5) > 100.0
	k := r.net.paths.index_of('gas')
	want := by_hand(r, got, k, 2e5)!
	assert !got.choked[k]
	assert math.abs(got.flows[k] / want - 1.0) <= 1e-13, '${got.flows[k]}, not ${want}'
}

// Through a pipe to a valve a hair open, as one that has shut begins to open again: next to
// nothing flows, in proportion to its opening, and it's found from what flowed before.
fn test_a_valve_a_hair_open_beyond_a_pipe() {
	mut per := map[string]f64{}
	for opening in ['1e-20', '1e-14', '1e-10', '1e-7'] {
		mut r, y := ready(piped_toml.replace('duty = "50 kW"', 'adiabatic = true') + '
[dynamic.run]
lasts = "10 min"
changes = [{ at = "0 s", set = "unit.gas_valve.opening", to = ${opening} }]
')!
		k := r.net.paths.index_of('gas')
		assert r.guess[k] > 1.0
		got := r.instant(0.0, y, false)!
		per[opening] = got.flows[k] / opening.f64()
	}
	assert per['1e-20'] > 1.0
	for opening, x in per {
		assert math.abs(x / per['1e-10'] - 1.0) <= 1e-6, '${opening}: ${x}, not ${per['1e-10']}'
	}
}

fn refused_by_network(text string) string {
	ready(text) or { return err.msg() }
	return 'it was ready'
}

fn test_what_sets_nothing_is_refused() {
	joined := feeding_toml + '
[feed.more]
T = "320 K"
P = "5 bar"
flow = "1 mol/s"
mole_fractions = { n-hexane = 1 }
[unit.join]
type = "mixer"
in = ["let", "more"]
out = "both"
[unit.late]
type = "valve"
in = "both"
out = "end"
outlet_P = "2 bar"
opening = 0.4
[dynamic.run]
lasts = "10 min"
'
	assert refused_by_network(joined).contains("late: its opening can't set a flow here")
	why := refused_by_network(feeding_toml.replace('vapour_flow = "1 mol/s"\n', '') +
		'[dynamic.run]\nlasts = "10 min"\n')
	assert why.contains('high: nothing sets the flow of gas, out of it') && why.contains('or give it vapour_flow, or pressure = "held"'), why
	oil := refused_by_network(feeding_toml.replace('opening = 0.5\nKv = "2 m3/h"\n', '') +
		'[dynamic.run]\nlasts = "10 min"\n')
	assert oil.contains('nothing sets the flow of oil') && oil.contains('or give it liquid_flow') && !oil.contains('held'), oil
}

// While the run's start is worked out each controller holds what it moves, so a valve
// without a Kv is given the size that passes the steady flow, however far off its set
// point the controller is.
fn test_a_valve_is_sized_by_the_steady_flow() {
	run := '[dynamic.run]\nlasts = "10 min"\n'
	for kv in ['', 'Kv = "3 m3/h"\n'] {
		valves := valves_toml.replace('opening = 0.4\n', 'opening = 0.4\n${kv}')
		plain, _ := ready(three_toml + drum_toml + 'duty = "0 W"\n' + valves + run)!
		controlled, y := ready(three_toml + drum_toml + 'duty = "0 W"\n' + valves + '
[controller.pressure]
reads = "drum.P"
set_point = "12 bar"
moves = "unit.gas_valve.opening"
action = "direct"
range = ["5 bar", "20 bar"]
gain = 1
[controller.gas]
reads = "gas.F"
set_point = "4 mol/s"
moves = "unit.oil_valve.opening"
action = "direct"
range = ["0 mol/s", "20 mol/s"]
gain = 1
' + run)!
		// What the second hears at the start is the flow with the valves as the file has
		// them, though the first moves one at once.
		gas := plain.guess[plain.net.paths.index_of('gas')]
		assert controlled.loops[1].late >= 0 && math.abs(y[controlled.loops[1].late] / gas - 1.0) <= 1e-9, kv
		assert plain.sizes.filter(it > 0.0).len == if kv == '' { 2 } else { 1 }
		assert plain.sizes == controlled.sizes
	}
}

// Running out is only said where something would flow.
fn test_a_shut_outlet_is_not_starved() {
	low := three_toml + drum_toml + 'duty = "0 W"\nlevel = 6e-5\n'
	for oil, wants in {
		'liquid_flow = "4 mol/s"\n': true
		'liquid_flow = "0 mol/s"\n': false
		'opening = 0.5':             true
		'opening = 0':               false
	} {
		mut text := low
		if oil.starts_with('liquid') {
			text += oil + valves_toml.all_before('[unit.oil_valve]')
		} else {
			text += valves_toml.replace('opening = 0.5', '${oil}\nKv = "10 m3/h"')
		}
		mut r, y := ready(text + '[dynamic.run]\nlasts = "10 min"\n') or { panic('${oil}: ${err.msg()}') }
		got := r.instant(0.0, y, false)!
		k := r.net.paths.index_of('oil')
		assert got.starved[k] == wants, oil
		assert r.instant(0.0, y, true)!.starved[k] == wants, oil
		if oil.contains('4 mol/s') {
			// Closed by 0.6 of its last ten-thousandth, 3·0.6² − 2·0.6³ open.
			assert math.abs(got.flows[k] / 4.0 - 0.648) <= 1e-9, '${got.flows[k]}'
		}
	}
}

// A vessel its contents fill has no liquid's weight standing over its outlet.
fn test_a_full_reactor_has_no_head() {
	text := making_toml.replace('T = "400 K"\nP = "3 bar"', 'T = "300 K"\nP = "20 bar"') + 'adiabatic = true\npressure = "free"\n' + '
[unit.outlet]
type = "valve"
in = "made"
out = "product"
outlet_P = "15 bar"
opening = 0.7
Kv = "1 m3/h"
[dynamic.run]
lasts = "10 min"
'
	mut r, y := ready(text)!
	got := r.instant(0.0, y, false)!
	assert got.now[0].r.phases.map(it.label) == [.liquid]
	assert r.vessels[0].leaving(got.now[0], 'out', 0).head == 0.0
	ph := got.now[0].r.phases[0]
	mw := dot(got.now[0].r.z, r.vessels[0].fl.model.components().map(it.mw))
	w := 1.0 / 36000.0 * 0.7 * math.sqrt(mw / ph.state.v * (got.now[0].r.p - 15e5))
	k := r.net.paths.index_of('made')
	assert math.abs(got.flows[k] * mw / w - 1.0) <= 1e-9, '${got.flows[k] * mw}, not ${w}'
}

// IEC 60534-2-1's liquid by hand, through each of its regions: a small drop, one where
// it might choke and doesn't, and two where it does, the first below the most it could
// take with no vapour pressure.
fn test_a_liquids_flow_is_the_standards() {
	l := loaded(choked_toml)!
	fl := l.fluid
	z := [0.6, 0.4]
	at := flash.pt(fl.model, 350.0, 12e5, z)!
	assert at.phases.len == 1
	comps := fl.model.components()
	mw := 0.6 * comps[0].mw + 0.4 * comps[1].mw
	pc := 0.6 * comps[0].pc + 0.4 * comps[1].pc
	pv := flash.tvf(fl.model, 350.0, 0.0, z)!.p
	most := 0.81 * (12e5 - (0.96 - 0.28 * math.sqrt(pv / pc)) * pv)
	assert most > 4e5 && most < 6e5
	e := Entry{
		t:      350.0
		p:      12e5
		liquid: part(at.phases, [], 3.0, comps.map(it.mw), 0)
	}
	rho := mw / at.phases[0].state.v
	for dp, choked in {
		1e5:  false
		4e5:  false
		7e5:  true
		11e5: true
	} {
		got := e.through(Setting{
			k:  0.02
			p2: 12e5 - dp
			xt: 0.7
			fl: 0.9
		}, fl, 0.0, 0)!
		want := 0.02 * math.sqrt(rho * math.min(dp, most))
		assert got.choked == choked, '${dp}'
		assert math.abs(got.w / want - 1.0) <= 1e-9, '${dp}: ${got.w}, not ${want}'
		assert (got.pv == 0.0) == (dp == 1e5)
		if dp > 1e5 {
			assert math.abs(got.pv / pv - 1.0) <= 1e-9
		}
	}
}
