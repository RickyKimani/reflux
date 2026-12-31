// A column's and a shortcut column's exact derivatives (M13 step 3, and step
// 2's shortcut), by each feed's flows, pressure and enthalpy and by every
// number their tables hold, against differences of the unit alone and
// against what it conserves.
import columns
import expr
import flowsheet
import flowsheet.tangentcheck
import math

const head = 'format = 9

[components]
names = ["ethane", "propane", "n-butane", "n-pentane"]

[model]
equation = "PR"

[feed.feed]
T = "320 K"
P = "15 bar"
flow = "100 mol/s"
mole_fractions = { ethane = 0.1, propane = 0.3, n-butane = 0.5, n-pentane = 0.1 }
'

fn load(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, makers: columns.makers())
}

fn shortcut(lines string) string {
	return head + '
[unit.short]
type = "shortcut_column"
feed = "feed"
distillate = "top"
bottoms = "bottom"
light_key = "propane"
heavy_key = "n-butane"
recoveries = [0.98, 0.02]
pressure = "15 bar"
${lines}
'
}

fn test_a_shortcut_column() {
	for name, lines in {
		'total, a factor':   'reflux_factor = 1.3\ncondenser = "total"'
		'partial, a ratio':  'reflux_ratio = 2.0\ncondenser = "partial"'
		'partial, a factor': 'reflux_factor = 1.2\ncondenser = "partial"'
	} {
		tangentcheck.hold(load(shortcut(lines))!, name, {
			'': tangentcheck.Limits{
				off:      1e-5
				conserve: 1e-13
			}
		})!
	}
}

// Its keys apart, so that a component between them distributes at minimum
// reflux, with a root of Underwood's on each side of it.
fn test_a_component_between_the_keys() {
	text := shortcut('reflux_factor = 1.3\ncondenser = "total"').replace('light_key = "propane"',
		'light_key = "ethane"').replace('[0.98, 0.02]', '[0.95, 0.05]')
	tangentcheck.hold(load(text)!, 'between', {
		'': tangentcheck.Limits{
			off:      1e-5
			conserve: 1e-13
		}
	})!
}

// Few stages, so that it's quick: a total condenser and a reboiler, with the
// pressure falling up the column.
const small = head + '
[unit.column]
type = "column"
stages = 7
feeds = { feed = 4 }
feed = "feed"
distillate = "top"
bottoms = "bottom"
condenser = "total"
reboiler = "partial"
pressure = "15 bar"
specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]
'

fn test_a_column() {
	tangentcheck.hold(load(small)!, 'small', {
		'': tangentcheck.Limits{
			off:      1e-5
			conserve: 1e-12
		}
	})!
}

// Every number a column's table holds, over all three kinds of draw, both
// kinds of condenser's product, heaters, two feeds, one with a component
// the other lacks, and specs that name the feeds and draws of a given rate.
fn test_every_number_of_a_column() {
	text := head + '
[feed.light]
T = "300 K"
P = "16 bar"
molar_flows = { ethane = "5 mol/s", propane = "5 mol/s" }

[unit.column]
type = "column"
stages = 8
feeds = { feed = 5, light = 3 }
feed = "feed"
light = "light"
vapour = "gas"
distillate = "top"
side = "side"
vside = "vside"
free = "free"
part = "part"
bottoms = "bottom"
condenser = "partial-mixed"
reboiler = "partial"
pressure = "15 bar"
pressure_drop = "0.05 bar"
condenser_pressure = "14.8 bar"
draws = [{ port = "side", stage = 3, phase = "liquid", rate = "3 mol/s" },
	{ port = "vside", stage = 6, phase = "vapour", rate = 0.05 },
	{ port = "free", stage = 4, phase = "liquid" },
	{ port = "part", stage = 5, phase = "vapour", rate = "2 mol/s" }]
heaters = [{ name = "intercooler", stage = 4, duty = "-50 kW" }]
specs = ["reflux_ratio = 2.5", "vapour.F = 0.08*feeds.F", "bottoms.n[propane] + part.n[propane] + side.F = 0.3*feeds.n[propane] + 4 mol/s", "free.F = 2 mol/s"]
estimates = { T_top = "290 K", T_bottom = "380 K", distillate = "40 mol/s", bottoms = "55 mol/s", reflux_ratio = 2.5 }
'
	l := load(text)!
	assert l.inputs_of('column').map(it.path) == ['pressure', 'pressure_drop', 'condenser_pressure',
		'draws[0].rate', 'draws[1].rate', 'draws[3].rate', 'heaters[0].duty', 'estimates.T_top',
		'estimates.T_bottom', 'estimates.distillate', 'estimates.bottoms', 'estimates.reflux_ratio',
		'specs[0]', 'specs[3]']
	tangentcheck.hold(l, 'every number', {
		'': tangentcheck.Limits{
			off:      1e-5
			conserve: 1e-12
		}
	})!
}

// Trays with Murphree efficiencies (M16's step 11): one for the column and another for a
// run of its stages, each a number that can be varied.
const trayed = small.replace('format = 9', 'format = 11').replace('specs = [', 'efficiency = "70 %"
specs = [') + '
[[unit.column.efficiencies]]
from = 3
to = 4
efficiency = "55 %"

[[unit.column.efficiencies]]
from = 6
to = 6
efficiency = 0.9
'

fn test_trays_with_efficiencies() {
	l := load(trayed)!
	assert l.inputs_of('column').map(it.path) == ['pressure', 'efficiency', 'efficiencies[0].efficiency',
		'efficiencies[1].efficiency', 'specs[0]', 'specs[1]']
	tangentcheck.hold(l, 'trays', {
		'': tangentcheck.Limits{
			off:      1e-5
			conserve: 1e-12
		}
	})!
}

// The same with a vapour product, which leaves its tray short of equilibrium, from the
// top of a column with a reboiler alone and from the side.
fn test_vapour_from_a_tray_with_an_efficiency() {
	text := head.replace('format = 9', 'format = 11') + '
[unit.column]
type = "column"
stages = 6
feeds = { feed = 1 }
feed = "feed"
vapour = "top"
side = "side"
bottoms = "bottom"
condenser = "none"
reboiler = "partial"
pressure = "15 bar"
efficiency = "60 %"
draws = [{ port = "side", stage = 3, phase = "vapour", rate = "4 mol/s" }]
specs = ["bottoms.F = 40 mol/s"]
'
	tangentcheck.hold(load(text)!, 'vapour products', {
		'': tangentcheck.Limits{
			off:      1e-5
			conserve: 1e-12
		}
	})!
}

// A total condenser's reflux subcooled to a T and by a margin, its product's
// T in a spec, and the pressure given at both ends.
fn test_a_subcooled_reflux() {
	for name, lines in {
		'to a T':      'reflux_T = "280 K"\nbottom_pressure = "15.6 bar"'
		'by a margin': 'subcooling = "8 K"\nbottom_pressure = "15.6 bar"'
	} {
		text := small.replace('specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]', lines +
			'\nspecs = ["reflux_ratio*distillate.T = 700 K", "bottoms.F = 60 mol/s"]')
		tangentcheck.hold(load(text)!, name, {
			'': tangentcheck.Limits{
				off:      1e-5
				conserve: 1e-12
			}
		})!
	}
}

// No condenser and no reboiler: an absorber, whose oil has none of what it
// takes up, and a component in neither feed. What each does as it begins to
// flow is the limit of the column's own equations.
fn test_an_absorber_with_components_that_are_not_there() {
	text := 'format = 9

[components]
names = ["methane", "propane", "n-pentane", "n-decane"]

[model]
equation = "PR"

[feed.gas]
T = "300 K"
P = "20 bar"
molar_flows = { methane = "80 mol/s", propane = "20 mol/s" }

[feed.oil]
T = "300 K"
P = "20 bar"
molar_flows = { n-decane = "60 mol/s" }

[unit.column]
type = "column"
stages = 5
feeds = { oil = 1, gas = 5 }
oil = "oil"
gas = "gas"
vapour = "lean"
bottoms = "rich"
condenser = "none"
reboiler = "none"
pressure = "20 bar"
'
	tangentcheck.hold(load(text)!, 'absorber', {
		'': tangentcheck.Limits{
			off:      1e-5
			conserve: 1e-12
		}
	})!
	// With real trays, the bottom one's rising vapour the gas's own; and with the gas
	// cooled until part of it is liquid, only what of it is vapour.
	trays := text.replace('format = 9', 'format = 11').replace('stages = 5', 'stages = 5
efficiency = "50 %"')
	// The cold gas's differences are 1.3e-5 off, a quarter of their own estimate.
	for name, gas in {
		'absorber, trays':      trays
		'absorber, a cold gas': trays.replace_once('T = "300 K"', 'T = "250 K"')
	} {
		tangentcheck.hold(load(gas)!, name, {
			'': tangentcheck.Limits{
				off:      2e-5
				conserve: 1e-12
			}
		})!
	}
}

// On an activity model, whose liquid has Poynting's term or none, and a
// product's composition in a spec.
fn test_a_column_on_an_activity_model() {
	for poynting in [true, false] {
		text := 'format = 9

[components]
names = ["methanol", "water"]

[model]
liquid = "NRTL"
poynting = ${poynting}

[feed.feed]
T = "340 K"
P = "1.2 atm"
flow = "10 mol/s"
mole_fractions = { methanol = 0.4, water = 0.6 }

[unit.column]
type = "column"
stages = 7
feeds = { feed = 5 }
feed = "feed"
distillate = "top"
bottoms = "bottom"
condenser = "total"
reboiler = "partial"
pressure = "1 atm"
specs = ["distillate.x[methanol] = 0.9", "reflux_ratio = 2"]
'
		tangentcheck.hold(load(text)!, 'NRTL', {
			'': tangentcheck.Limits{
				off:      1e-5
				conserve: 1e-12
			}
		})!
	}
}

// A shortcut column whose feed begins to have a component it lacked has no
// θ for it yet, so that's by differences, and says so. What they give is what
// the exact ones give once there's a little of it.
fn test_a_shortcut_column_gains_a_component() {
	text := shortcut('reflux_factor = 1.3\ncondenser = "total"')
	mut got := []flowsheet.UnitTangents{}
	for pentane in ['0 mol/s', '1e-4 mol/s'] {
		l := load(text.replace('flow = "100 mol/s"', '').replace('mole_fractions = { ethane = 0.1, propane = 0.3, n-butane = 0.5, n-pentane = 0.1 }',
			'molar_flows = { ethane = "10 mol/s", propane = "30 mol/s", n-butane = "50 mol/s", n-pentane = "${pentane}" }'))!
		x := l.sheet.feeds[0].stream
		mut g := flowsheet.still(4, 1)
		g.n[3] = 1.0
		g.h[0] = x.h
		at := flowsheet.Moving{
			fl:       l.fluid
			inlets:   [x]
			tangents: [g]
			outcome:  l.sheet.units[0].unit.calculate(l.fluid, [x])!
			m:        1
		}
		got << l.unit_tangents(0, at, [])!
		// Without it moving there's nothing to wait for.
		mut others := flowsheet.still(4, 1)
		others.n[1] = 1.0
		others.h[0] = x.h
		assert l.unit_tangents(0, flowsheet.Moving{
			...at
			tangents: [others]
		}, [])!.differenced == []
	}
	assert got[0].differenced == ['the unit'] && got[1].differenced == []
	assert got[0].notes.last() == 'by differences: component 3 is not in its feed, and Underwood has no root for it yet', '${got[0].notes}'
	for k in 0 .. 2 {
		for i in 0 .. 4 {
			a, b := got[0].outlets[k].n[i], got[1].outlets[k].n[i]
			assert math.abs(a - b) <= 1e-4 + got[0].errors[k].n[i], '${k}, ${i}: ${a} and ${b}'
		}
		a, b := got[0].energy[k][0], got[1].energy[k][0]
		println('gains a component: duty ${k} by ${a} ± ${got[0].energy_errors[k][0]:.1e}, and ${b}')
		assert math.abs(a - b) <= 1e-3 * math.abs(b) + got[0].energy_errors[k][0]
	}
}

// How a column answers to a component nobody has fed it yet, in a liquid far from ideal:
// what it answers to a nanomole of it, and what a step to that gives.
fn test_a_first_trace_of_a_component() {
	mut exact := [][]f64{}
	mut flows := [][]f64{}
	little := 1e-9
	for much in ['0', '${little}'] {
		l := flowsheet.load_text('format = 6
[components]
names = ["methanol", "water", "1-propanol"]
[model]
liquid = "UNIFAC"
[feed.feed]
T = "70 degC"
P = "1 atm"
molar_flows = { methanol = "50 mol/s", water = "50 mol/s", "1-propanol" = "${much} mol/s" }
[unit.column]
type = "column"
stages = 12
feeds = { "feed" = 7 }
feed = "feed"
distillate = "distillate"
bottoms = "bottoms"
condenser = "total"
reboiler = "partial"
pressure = "1 atm"
specs = ["reflux_ratio = 1.5", "distillate.F = 50 mol/s"]
',
			makers: columns.makers()
		)!
		sol := l.solve()!
		mut asked := []expr.Expr{}
		for name in ['methanol', 'water', "'1-propanol'"] {
			asked << l.expression('distillate.n[${name}]')!
		}
		asked << l.expression('column.reboiler')!
		got := l.slopes(sol, [l.input('feed.feed.molar_flows.1-propanol')!], asked)!
		exact << got[0].map(it.value)
		flows << sol.streams['distillate'].flows
	}
	println('by a first trace of propanol: ${exact[0]}')
	for k, d in exact[0] {
		assert math.abs(d - exact[1][k]) <= 1e-7 * math.max(1.0, math.abs(exact[1][k])), 'output ${k}: ${d} against ${exact[1][k]}'
		if k < 3 {
			// The step's own rounding, 1e-14 of 50 mol/s over it.
			step := (flows[1][k] - flows[0][k]) / little
			assert math.abs(d - step) <= 1e-3, 'output ${k}: ${d} against ${step}'
		}
	}
	assert math.abs(exact[0][0] + exact[0][1] + exact[0][2]) <= 1e-12
}
