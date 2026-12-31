module dynamics

import flowsheet
import math
import os
import reactors
import thermo

// Runs against what they must be (criteria 9 to 11): closed forms, the steady solver's
// own answers, and each run's balances.

fn ran(text string, name string) !Result {
	l := flowsheet.load_text(text, makers: reactors.makers())!
	for p in l.dynamics {
		if p.name == name {
			return run(l, p)!
		}
	}
	return error('no run ${name}')
}

fn file(name string) !flowsheet.Loaded {
	return flowsheet.load('${@VMODROOT}/testdata/m13_dynamic/${name}.toml',
		makers: reactors.makers()
	)!
}

fn os_text(name string) !string {
	return os.read_file('${@VMODROOT}/testdata/m13_dynamic/${name}.toml')!
}

fn planned(l flowsheet.Loaded, name string) flowsheet.DynamicPlan {
	return l.dynamics.filter(it.name == name)[0]
}

// apart is the largest relative difference between two series.
fn apart(a []f64, b []f64) f64 {
	mut worst := 0.0
	for k, x in a {
		worst = math.max(worst, math.abs(x - b[k]) / math.max(math.abs(b[k]), 1e-300))
	}
	return worst
}

// A run from a solved flowsheet with nothing changed doesn't move (criterion 11).
fn test_steady_stays_steady() {
	l := file('separator')!
	r := run(l, planned(l, 'quiet'))!
	assert r.stopped == none
	assert r.times.len == 11
	assert r.times.last() == 600.0
	sol := r.start or { panic('it started from the steady answer') }
	for s in r.streams {
		was := sol.streams[s.name]
		for k in 0 .. r.times.len {
			assert math.abs(s.t[k] - was.t) <= 1e-9 * was.t, s.name
			assert math.abs(s.p[k] - was.p) <= 1e-9 * was.p, s.name
			assert math.abs(s.flow[k] - was.total()) <= 1e-9 * was.total(), s.name
		}
	}
	v := r.vessels[0]
	assert math.abs(v.level.last() - 0.5) <= 1e-9
	assert v.phases.all(it == 2)
	assert r.closure.component <= 1e-14 && r.closure.energy <= 1e-12
	// The liquid leaves at its bubble point, so its valve is choked (step 0's finding).
	assert r.warnings.any(it.contains('oil_valve is choked all the time'))
}

// After a change that settles, it ends at the steady solver's own answer for what the
// file has become (criterion 11). The level's set point is what the steady answer
// doesn't know, and the controllers put the pressure and the level where they're set.
fn test_it_settles_at_the_steady_answer() {
	text := os_text('separator')!.replace('lasts = "30 min"', 'lasts = "20 h"').replace('every = "1 min"',
		'every = "1 h"')
	r := ran(text, 'step')!
	assert r.stopped == none
	v := r.vessels[0]
	assert math.abs(v.p.last() / 12e5 - 1.0) <= 1e-7
	assert math.abs(v.level.last() - 0.5) <= 1e-7
	mut l := flowsheet.load_text(text, makers: reactors.makers())!
	l = l.with([l.input('unit.drum.P')!, l.input('feed.feed.flow')!], [12e5, 12.0])!
	sol := l.solve()!
	for name in ['gas', 'oil', 'fuel', 'product'] {
		s := r.streams.filter(it.name == name)[0]
		was := sol.streams[name]
		assert math.abs(s.t.last() - was.t) <= 1e-5, name
		assert math.abs(s.flow.last() / was.total() - 1.0) <= 1e-6, name
		for i, x in was.flows {
			assert math.abs(s.flows.last()[i] - x) <= 1e-6 * was.total(), name
		}
	}
	// What it recorded is what its streams say.
	fuel := r.streams.filter(it.name == 'fuel')[0]
	product := r.streams.filter(it.name == 'product')[0]
	assert r.records.map(it.name) == ['gas', 'split']
	for k in 0 .. r.times.len {
		assert r.records[1].value[k] == fuel.flow[k] / (fuel.flow[k] + product.flow[k])
	}
}

const tank_toml = '
format = 10
[components]
names = ["n-hexane"]
[model]
equation = "PR"
[unit.tank]
type = "tank"
in = []
out = "drain"
T = "300 K"
P = "2 bar"
volume = "4 m3"
start = { T = "300 K", P = "2 bar", mole_fractions = { n-hexane = 1 } }
level = 0.8
[unit.outlet]
type = "valve"
in = "drain"
out = "product"
outlet_P = "2 bar"
opening = 1
Kv = "10 m3/h"
[dynamic.run]
lasts = "1 h"
every = "5 min"
from = "start"
tol = 1e-9
'

// A tank draining through a valve by its own weight: w = K·√(ρ·ρgh) and ρA·dh/dt = −w,
// so √h falls in proportion to time, √h = √h₀ − K√g/(2A)·t.
fn test_a_tank_drains_by_its_weight() {
	r := ran(tank_toml, 'run')!
	assert r.stopped == none
	d := math.pow(4.0 * 4.0 / (math.pi * 3.0), 1.0 / 3.0)
	height, area := 3.0 * d, math.pi / 4.0 * d * d
	fall := 10.0 / 3600.0 / 10.0 * math.sqrt(gravity) / (2.0 * area)
	v := r.vessels[0]
	mut worst := 0.0
	for k, t in r.times {
		h := math.pow(math.sqrt(0.8 * height) - fall * t, 2)
		worst = math.max(worst, math.abs(v.level[k] * height / h - 1.0))
	}
	println('a draining tank: ${worst:.2e}')
	// √ΔP's softening near none is (1 Pa/ΔP)²/4 of it, 8e-7 at the end's 500 Pa.
	assert worst <= 1e-6
	assert v.level.last() < 0.03
}

fn test_a_lying_tank_drains_by_its_weight_too() {
	// Lying, its surface is as wide as its liquid's: checked by its volume's rate,
	// −K√(gh), over the whole run, by the area under what that gives at each time.
	text := tank_toml.replace('level = 0.8', 'level = 0.8\nshape = "lying"').replace('every = "5 min"',
		'every = "10 s"')
	r := ran(text, 'run')!
	v := r.vessels[0]
	d := math.pow(4.0 * 4.0 / (math.pi * 3.0), 1.0 / 3.0)
	k := 10.0 / 3600.0 / 10.0
	rho := v.amount[0] / v.level_share(d, 0)
	mut out := 0.0
	for j in 0 .. (r.times.len - 1) / 2 {
		a, b, c := v.level[2 * j] * d, v.level[2 * j + 1] * d, v.level[2 * j + 2] * d
		// Simpson's rule over 20 s.
		out += 20.0 / 6.0 * (math.sqrt(a) + 4.0 * math.sqrt(b) + math.sqrt(c))
	}
	drained := k * math.sqrt(gravity) * out
	was, is_now := v.level_share(d, 0), v.level_share(d, r.times.len - 1)
	println('a lying tank: ${(was - is_now) / drained - 1.0:.2e}')
	assert math.abs((was - is_now) / drained - 1.0) <= 5e-8
	assert math.abs(v.amount.last() / rho / is_now - 1.0) <= 1e-9
}

// level_share is the volume of liquid at one of its times, by integrating the width of a
// circle of diameter d from the bottom to the level, times its length 3d.
fn (v VesselRun) level_share(d f64, at int) f64 {
	h := v.level[at] * d
	n := 20000
	mut area := 0.0
	// x = h·s², which takes the infinite slope at the bottom away.
	for j in 0 .. n {
		s := (f64(j) + 0.5) / f64(n)
		x := h * s * s
		area += 2.0 * math.sqrt(x * (d - x)) * 2.0 * h * s / f64(n)
	}
	return area * 3.0 * d
}

const filling_toml = '
format = 10
[components]
names = ["argon"]
[model]
equation = "PR"
[feed.line]
T = "400 K"
P = "20 Pa"
flow = "2e-4 mol/s"
mole_fractions = { argon = 1 }
[unit.vessel]
type = "flash_drum"
in = "line"
vapour = "gas"
liquid = "liquid"
duty = "0 W"
volume = "1 m3"
vapour_flow = "0 mol/s"
liquid_flow = "0 mol/s"
start = { T = "300 K", P = "1 Pa", mole_fractions = { argon = 1 } }
[dynamic.run]
lasts = "10 s"
every = "1 s"
from = "start"
tol = 1e-9
'

// A closed vessel filled with an ideal gas of constant Cp, with no heat: its energy is
// n·cv·T = n₀·cv·T₀ + F·t·cp·T_in.
fn test_a_vessel_filled_with_an_ideal_gas() {
	r := ran(filling_toml, 'run')!
	assert r.stopped == none
	v := r.vessels[0]
	// Argon's, by its own correlation, ChemSep's equation 16 with nothing in its
	// exponential: 20.786 J/(mol·K) and exp(0) J/(kmol·K).
	gamma := 20.787 / (20.787 - thermo.r_gas)
	n0 := v.amount[0]
	mut worst := 0.0
	for k, t in r.times {
		n := n0 + 2e-4 * t
		hot := (n0 * 300.0 + gamma * 2e-4 * t * 400.0) / n
		worst = math.max(worst, math.abs(v.t[k] / hot - 1.0))
		worst = math.max(worst, math.abs(v.p[k] / (n * thermo.r_gas * hot) - 1.0))
		assert math.abs(v.amount[k] / n - 1.0) <= 1e-12
	}
	println('filling with an ideal gas: ${worst:.2e}')
	assert worst <= 1e-6
	assert v.t.last() > 500.0
}

const reactor_toml = '
format = 10
[components]
names = ["n-pentane", "isopentane"]
[model]
equation = "PR"
[feed.feed]
T = "400 K"
P = "10 Pa"
flow = "1e-3 mol/s"
mole_fractions = { n-pentane = 1 }
[reaction.first]
equation = "n-pentane = isopentane"
law = "power_law"
k = { A = "1.5e-4 mol/(m^3*s*Pa)", Ea = "0 J/mol" }
orders = { n-pentane = 1 }
K = "none"
per = "volume"
[unit.reactor]
type = "cstr"
in = "feed"
out = "made"
reactions = ["first"]
volume = "1 m3"
T = "400 K"
start = { T = "400 K", P = "10 Pa", mole_fractions = { isopentane = 1 } }
[dynamic.run]
lasts = "20 s"
every = "1 s"
from = "start"
tol = 1e-9
'

// A stirred reactor starting up full of product: with a first-order reaction at one T
// and P, C = C∞ + (C₀ − C∞)·exp(−(1/τ + k)t), C∞ = C_in/(1 + kτ).
fn test_a_stirred_reactor_starts_up() {
	r := ran(reactor_toml, 'run')!
	assert r.stopped == none
	v := r.vessels[0]
	rt := thermo.r_gas * 400.0
	total := 10.0 / rt // mol, in 1 m³
	tau, k := total / 1e-3, 1.5e-4 * rt
	mut worst := 0.0
	for j, t in r.times {
		want := total / (1.0 + k * tau) * (1.0 - math.exp(-(1.0 / tau + k) * t))
		worst = math.max(worst, math.abs(v.n[j][0] - want) / total)
		assert math.abs(v.p[j] - 10.0) <= 1e-8
	}
	println('a reactor starting up: ${worst:.2e}')
	// An ideal gas to its B·P/RT, 4e-6 at 10 Pa.
	assert worst <= 1e-6
	// It keeps its elements, though not its compounds.
	assert r.closure.component <= 1e-12
	assert math.abs(r.closure.after[0] - r.closure.before[0] - r.closure.came[0] + r.closure.went[0]) > 0.1 * total
}

const level_toml = '
format = 10
[components]
names = ["n-hexane"]
[model]
equation = "PR"
[feed.feed]
T = "300 K"
P = "3 bar"
flow = "10 mol/s"
mole_fractions = { n-hexane = 1 }
[unit.tank]
type = "tank"
in = "feed"
out = "drain"
T = "300 K"
P = "2 bar"
volume = "2 m3"
outlet_flow = "10 mol/s"
[controller.level]
reads = "tank.level"
set_point = 0.5
moves = "unit.tank.outlet_flow"
between = ["0 mol/s", "40 mol/s"]
action = "direct"
gain = 5
integral_time = "200 s"
derivative_time = "20 s"
[dynamic.step]
lasts = "20 min"
every = "10 s"
changes = [{ at = "0 s", set = "controller.level.set_point", to = 0.52 }]
tol = 1e-9
[dynamic.far]
lasts = "50 min"
every = "10 s"
changes = [
	{ at = "0 s", set = "controller.level.set_point", to = 0.9 },
	{ at = "30 min", set = "controller.level.set_point", to = 0.6 },
]
'

// A controller on a tank's level, linear while it's within its limits: a level z above
// its start, its integral I and its smoothed reading f move by
//
//     z' = S·K·(e + I − 10(z − f))/N,  I' = e/T_i,  f' = 10(z − f)/T_d,  e = r − z,
//
// N the moles it holds full, S the output's span: x' = M·x, whose answer is exp(M·t).
fn test_a_controller_on_a_first_order_tank() {
	l := flowsheet.load_text(level_toml, makers: reactors.makers())!
	r := run(l, planned(l, 'step'))!
	assert r.stopped == none
	v, c := r.vessels[0], r.controllers[0]
	full := v.amount[0] / v.level[0]
	a := 40.0 * 5.0 / full
	m := [
		[-a * 11.0, a, a * 10.0, a * 0.02],
		[-1.0 / 200.0, 0.0, 0.0, 0.02 / 200.0],
		[10.0 / 20.0, 0.0, -10.0 / 20.0, 0.0],
		[0.0, 0.0, 0.0, 0.0],
	]
	step := exponential(m, 10.0)
	mut x := [0.0, 0.0, 0.0, 1.0]
	mut worst := 0.0
	for k in 0 .. r.times.len {
		worst = math.max(worst, math.abs(v.level[k] - 0.5 - x[0]))
		out := 10.0 - 40.0 * 5.0 * (0.02 - x[0] + x[1] - 10.0 * (x[0] - x[2]))
		worst = math.max(worst, math.abs(c.output[k] - out) / 40.0)
		x = step.map(dot(it, x))
	}
	println('a controlled level: ${worst:.2e}')
	assert worst <= 1e-7
	assert c.set_point.all(it == 0.52)
	assert !c.limited.any(it)
	assert math.abs(v.level.last() - 0.52) <= 1e-3
}

// exponential is e^(M·t), by its series on M·t/1024, squared ten times.
fn exponential(m [][]f64, t f64) [][]f64 {
	n := m.len
	mut out := [][]f64{len: n, init: unit_row(n, index)}
	mut term := out.clone()
	for k in 1 .. 20 {
		term = product_of(term, m).map(it.map(it * t / 1024.0 / f64(k)))
		for i in 0 .. n {
			for j in 0 .. n {
				out[i][j] += term[i][j]
			}
		}
	}
	for _ in 0 .. 10 {
		out = product_of(out, out)
	}
	return out
}

fn product_of(a [][]f64, b [][]f64) [][]f64 {
	n := a.len
	mut out := [][]f64{len: n, init: []f64{len: n}}
	for i in 0 .. n {
		for j in 0 .. n {
			for k in 0 .. n {
				out[i][j] += a[i][k] * b[k][j]
			}
		}
	}
	return out
}

// Held at a limit it doesn't wind up: when its set point falls below the level after
// twenty minutes shut, it opens at once.
fn test_a_controller_does_not_wind_up() {
	l := flowsheet.load_text(level_toml, makers: reactors.makers())!
	r := run(l, planned(l, 'far'))!
	assert r.stopped == none
	c, v := r.controllers[0], r.vessels[0]
	assert c.limited[1] && c.output[1] == 0.0
	at := r.times.index(1800.0) + 1 // just after it's changed
	assert r.times[at] == 1800.0 && c.output[at - 1] < 10.0
	// It has filled to its set point by then, overshooting little.
	mut most := 0.0
	for k in 0 .. at {
		most = math.max(most, v.level[k])
	}
	assert most <= 0.94, '${most}'
	assert c.output[at] > 30.0
	assert math.abs(v.level.last() - 0.6) <= 1e-3
}

// A tighter tolerance is a smaller error (criterion 9).
fn test_the_error_falls_with_the_tolerance() {
	text := os_text('separator')!
	best := ran(text.replace('lasts = "30 min"', 'lasts = "30 min"\ntol = 1e-9'), 'step')!
	mut errors := []f64{}
	for tol in ['1e-3', '1e-5', '1e-7'] {
		r := ran(text.replace('lasts = "30 min"', 'lasts = "30 min"\ntol = ${tol}'), 'step')!
		errors << math.max(apart(r.vessels[0].p, best.vessels[0].p), apart(r.vessels[0].amount,
			best.vessels[0].amount))
	}
	println('errors at 1e-3, 1e-5 and 1e-7: ${errors.map('${it:.1e}')}')
	assert errors[1] < 0.2 * errors[0] && errors[2] < 0.2 * errors[1]
	assert errors[2] <= 1e-6
}

// A run that can't go on says when and why, and what it was until then.
fn test_a_run_that_cannot_go_on() {
	// With nothing leaving, it's full when 10 mol/s have filled the half that was empty.
	r := ran(level_toml.replace('outlet_flow = "10 mol/s"', 'outlet_flow = "0 mol/s"').all_before('[controller') +
		'[dynamic.run]\nlasts = "1 h"\nfrom = "start"\n'.replace('from = "start"\n', ''), 'run') or {
		// Steady, what comes in leaves, so it starts from the steady answer all the same.
		assert false, err.msg()
		return
	}
	s := r.stopped or { panic('it overflows') }
	assert s.why.contains('tank overflows'), s.why
	// In the vessel's words, without the integrator's.
	assert !s.why.contains('the step fell to'), s.why
	full := r.vessels[0].amount[0] / r.vessels[0].level[0]
	assert math.abs(s.t / (0.5 * full / 10.0) - 1.0) <= 1e-6, '${s.t}'
	assert r.times.last() == s.t
	assert math.abs(r.vessels[0].level.last() - 1.0) <= 1e-6
}

struct Refusal {
	what string
	text string
	name string // the run
	says string
}

fn changed(text string, old string, new string) string {
	assert text.contains(old), 'no ${old}'
	return text.replace(old, new)
}

fn test_what_cannot_be_run_says_why() {
	s := os_text('separator')!
	cases := [
		Refusal{'nothing holds anything', changed(changed(s, 'volume = "0.5 m3"\nlevel = 0.5\n', ''), 'reads = "drum.level"', 'reads = "0*oil.T/(1 [K]) + 0.5"').replace('reads = "drum.P"',
			'reads = "gas.P"'), 'quiet', 'nothing here holds anything, so nothing changes with time'},
		Refusal{'no setter', changed(s, 'outlet_P = "4 bar"\nopening = 0.5', 'outlet_P = "4 bar"').all_before('[controller.level]').replace('[controller.pressure]',
			'[dynamic.quiet]\nlasts = "1 min"\n[controller.pressure]'), 'quiet', 'drum: nothing sets the flow of oil, out of it: give a valve on it an opening, or give it liquid_flow'},
		Refusal{'two setters', changed(s, 'level = 0.5\n', 'level = 0.5\nliquid_flow = "4 mol/s"\n'), 'quiet', 'drum: the flow it is given and valve oil_valve would both set the flow of oil'},
		Refusal{'held and a valve', changed(s, 'level = 0.5\n', 'level = 0.5\npressure = "held"\n'), 'quiet', 'its steady pressure and valve gas_valve would both set the flow of gas'},
		Refusal{'an opening that sets nothing', changed(s, '[controller.pressure]', '
[unit.split]
type = "splitter"
in = "product"
out = ["a", "b"]
fractions = [0.5, 0.5]
[unit.late]
type = "valve"
in = "a"
out = "c"
outlet_P = "2 bar"
opening = 0.5
[controller.pressure]'), 'quiet', "late: its opening can't set a flow here"},
		Refusal{'a start at another T than its own', changed(tank_toml, 'start = { T = "300 K"', 'start = { T = "310 K"'), 'run', "tank: it's held at 300 K, so it can't start at 310 K"},
		Refusal{'its own start and a valve of no size', changed(tank_toml, 'Kv = "10 m3/h"\n', ''), 'run', "outlet: a run from each vessel's own start has no steady flow to size it by: give it its Kv"},
		Refusal{'its own start and a valve by its drop', changed(tank_toml, 'outlet_P = "2 bar"', 'delta_P = "0.1 bar"'), 'run', 'outlet: what it lets into has no pressure of its own in a run: give it its outlet_P'},
		Refusal{'from its own start with none', changed(s, 'lasts = "10 min"', 'lasts = "10 min"\nfrom = "start"'), 'quiet', "drum: a run from each vessel's own start needs its start"},
		Refusal{'a T that jumps', changed(changed(s, 'duty = "0 W"', 'T = "300 K"'), 'every = "1 min"\n\n', 'every = "1 min"\nchanges = [{ at = "1 min", set = "unit.drum.T", to = "310 K" }]\n\n'), 'quiet', "drum: it's held at its T, which can't jump"},
		Refusal{'a controller on what a vessel is held at', changed(changed(s, 'duty = "0 W"', 'T = "300 K"'), 'moves = "unit.gas_valve.opening"', 'moves = "unit.drum.T"\nbetween = ["280 K", "320 K"]'), 'quiet', "so controller pressure can't move it"},
	]
	for c in cases {
		ran(c.text, c.name) or {
			assert err.msg().contains(c.says), '${c.what}: ${err.msg()}'
			continue
		}
		assert false, '${c.what} ran'
	}
}

fn test_a_column_is_not_taken_as_settled() {
	// Its trays hold minutes of liquid (D19), and so do an extractor's stages (M16's D18).
	for type, says in {
		'column':    "gas_valve: a column's trays hold minutes of liquid"
		'extractor': "gas_valve: an extractor's stages hold minutes of liquid"
	} {
		mut l := file('separator')!
		mut types := l.types.clone()
		types[1] = type
		l = flowsheet.Loaded{
			...l
			types: types
		}
		run(l, planned(l, 'quiet')) or {
			assert err.msg().contains(says), err.msg()
			continue
		}
		assert false, type
	}
}

// What goes round a closed loop is given for a steady state (M16's D18), whatever else the
// flowsheet holds: a vessel beside the loop makes no difference.
fn test_a_closed_loop_is_not_run() {
	fridge := os.read_file('${@VMODROOT}/testdata/flowsheets/fridge.toml')!
	text := fridge + '
[feed.water]
T = "300 K"
P = "20 bar"
flow = "1 mol/s"
mole_fractions = { propane = 1 }

[unit.drum]
type = "flash_drum"
in = "water"
vapour = "gas"
liquid = "oil"
duty = "0 W"
volume = "0.5 m3"
level = 0.5

[dynamic.quiet]
lasts = "1 min"
every = "10 s"
'
	ran(text, 'quiet') or {
		why := "a run through time doesn't take a closed loop, loop refrigerant: what goes round it is given"
		assert err.msg().contains(why), err.msg()
		none_run := flows(flowsheet.load_text(text)!)
		assert none_run.why.contains(why), none_run.why
		return
	}
	assert false
}

// The paper's examples (criterion 9): Gonçalves, Castier and Araújo, Braz. J. Chem. Eng.
// 24(2), 277–291 (2007), with Peng and Robinson's equation and no interaction
// parameters. Its constants are Reid, Prausnitz and Poling's of 1987 and these are
// ChemSep's, so what its text and tables give is met to what those move, and its
// figures to what can be read off them. Its first example has their heat capacity too
// (testdata/m13_dynamic/components): 22% low at 127 K, it brings the liquid 20 minutes
// sooner.
fn test_the_papers_first_example() {
	l := file('paper_1a')!
	a := run(l, l.dynamics[0])!
	v := a.vessels[0]
	hot, at := peak(v.t)
	assert math.abs(hot - 327.0) <= 0.5
	assert math.abs(a.times[at] / 60.0 - 630.0) <= 10.0
	assert math.abs(v.t.last() - 315.0) <= 0.5
	assert math.abs(v.p[0] / 1e6 - 0.076) <= 0.0005
	assert math.abs(v.p.last() / 1e6 - 0.167) <= 0.001
	assert v.phases.all(it == 1)
	assert a.warnings == []

	l2 := file('paper_1b')!
	b := run(l2, l2.dynamics[0])!
	w := b.vessels[0]
	hottest, when := peak(w.t)
	assert math.abs(hottest - 362.0) <= 1.0
	assert math.abs(b.times[when] / 60.0 - 500.0) <= 10.0
	most, then := peak(w.p)
	assert math.abs(most / 1e6 - 0.645) <= 0.005
	assert math.abs(b.times[then] / 60.0 - 610.0) <= 15.0
	// Its second phase comes at about 829 min, near 127 K and 0.30 MPa.
	first := w.phases.index(2)
	assert math.abs(b.times[first] / 60.0 - 829.0) <= 5.0
	assert math.abs(w.t[first] - 127.0) <= 1.0
	assert math.abs(w.p[first] / 1e6 - 0.30) <= 0.005
	assert math.abs(w.t.last() - 110.0) <= 0.5
	assert math.abs(w.p.last() / 1e6 - 0.09) <= 0.002
}

fn peak(x []f64) (f64, int) {
	mut at := 0
	for k, v in x {
		if v > x[at] {
			at = k
		}
	}
	return x[at], at
}

fn test_the_papers_second_and_third_examples() {
	l := file('paper_2')!
	a := run(l, l.dynamics[0])!
	v := a.vessels[0]
	// 0.46327 MPa at its start, with the liquid gone at about 439 min.
	println('example 2 starts at ${v.p[0] / 1e6:.5f} MPa')
	assert math.abs(v.p[0] / 1e6 / 0.46327 - 1.0) <= 2e-3
	gone := v.phases.index(1)
	assert math.abs(a.times[gone] / 60.0 - 439.0) <= 12.0
	assert math.abs(v.t.last() - 329.0) <= 1.0
	assert math.abs(v.p.last() / 1e6 - 0.458) <= 0.001
	assert a.warnings == []

	l3 := file('paper_3')!
	b := run(l3, l3.dynamics[0])!
	w := b.vessels[0]
	least, at := peak(w.p.map(-it))
	println('example 3: ${-least / 1e6:.4f} MPa at ${b.times[at] / 60.0:.0f} min, ${w.p.last() / 1e6:.4f} at the end, ${w.t.last():.2f} K, holding ${w.n.last().map('${it / 1e3:.3f}')}')
	assert math.abs(-least / 1e6 / 0.4478 - 1.0) <= 0.01
	assert math.abs(b.times[at] / 60.0 - 24.0) <= 3.0
	cold, when := peak(w.t.map(-it))
	assert math.abs(-cold - 292.0) <= 0.5
	assert math.abs(b.times[when] / 60.0 - 70.0) <= 10.0
	assert math.abs(w.p.last() / 1e6 / 0.4557 - 1.0) <= 0.015
	assert math.abs(w.t.last() - 292.2) <= 0.5
	for i, kmol in [0.48, 0.77, 0.82, 1.14, 1.25, 1.53] {
		// Read off its last figure, to about 0.02.
		assert math.abs(w.n.last()[i] / 1e3 - kmol) <= 0.06, '${i}'
	}
}

// Its fourth: the second's vessel closed, with 10·sin(0.01·t) kJ/min of heat, t in
// minutes. A file says that in straight ramps, 64 to the period, each with its curve's
// own area to one part in a thousand. After a period it's back where it began.
fn test_the_papers_fourth_example() {
	mut ramps := []string{}
	period := 200.0 * math.pi
	for k in 1 .. 65 {
		to := 10.0 * math.sin(2.0 * math.pi * f64(k) / 64.0)
		ramps << '{ at = "${period * f64(k - 1) / 64.0:.9f} min", set = "unit.vessel.duty", to = "${to:.12f} kJ/min", over = "${period / 64.0:.9f} min" }'
	}
	mut text := changed(os_text('paper_2')!, 'duty = "4 kJ/min"', 'duty = "0 W"')
	text = changed(text, 'vapour_flow = "0.0002 kmol/min"', 'vapour_flow = "0 mol/s"')
	text = changed(text, 'lasts = "1000 min"', 'lasts = "${period:.9f} min"')
	text = changed(text, 'every = "10 min"', 'every = "${period / 64.0:.9f} min"')
	text = changed(text, 'from = "start"', 'from = "start"\nchanges = [\n${ramps.join(',\n')},\n]')
	r := ran(text, 'run')!
	assert r.stopped == none
	v := r.vessels[0]
	most, at := peak(v.p)
	println('example 4: ${v.p[0] / 1e6:.4f} to ${most / 1e6:.4f} MPa')
	assert at == 32
	assert math.abs(v.p[0] / 1e6 / 0.4633 - 1.0) <= 2e-3
	assert math.abs(most / 1e6 / 0.5155 - 1.0) <= 3e-3
	dry := []int{len: r.times.len, init: index}.filter(v.phases[it] == 1)
	assert math.abs(r.times[dry[0]] / 60.0 - 245.0) <= 12.0
	assert math.abs(r.times[dry.last()] / 60.0 - 385.0) <= 12.0
	assert math.abs(v.t.last() / v.t[0] - 1.0) <= 1e-6
	assert math.abs(v.p.last() / v.p[0] - 1.0) <= 1e-6
	assert r.closure.energy <= 1e-12
}

// A stirred reactor, its temperature held by a controller on its heat: it settles at what
// the steady solver has for a reactor at that temperature, from its steady answer or
// from a start full of cold feed.
fn test_a_reactor_settles_at_its_set_point() {
	text := os_text('reactor')!
	mut l := flowsheet.load_text(changed(text.all_before('[controller'), 'duty = "0 W"', 'T = "365 K"'),
		makers: reactors.makers()
	)!
	sol := l.solve()!
	made := sol.streams['made']
	duty := sol.units.filter(it.name == 'reactor')[0].energy[0].rate
	for name in ['controlled', 'started'] {
		r := ran(text, name)!
		assert r.stopped == none
		v := r.vessels[0]
		out := r.streams.filter(it.name == 'made')[0]
		assert math.abs(v.t.last() - 365.0) <= 1e-5, name
		assert math.abs(out.flow.last() / made.total() - 1.0) <= 1e-6, name
		for i, x in made.flows {
			assert math.abs(out.flows.last()[i] - x) <= 1e-6 * made.total(), name
		}
		assert math.abs(r.controllers[0].output.last() / duty - 1.0) <= 1e-4, name
		// What the reaction makes of one it takes of the other, and isopentane is let be.
		c := r.closure
		assert c.component <= 1e-9 && c.energy <= 1e-9, name
	}
}

const held_toml = '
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
[unit.drum]
type = "flash_drum"
in = "feed"
vapour = "gas"
liquid = "oil"
P = "10 bar"
T = "300 K"
volume = "0.5 m3"
pressure = "held"
liquid_flow = "4.5 mol/s"
'

// A vessel held at a T and a P follows both as they're moved: what it lets out, and the
// heat it takes, know how fast each is going.
fn test_a_held_vessel_follows_what_it_is_held_at() {
	r := ran(held_toml + '[dynamic.run]
lasts = "9 min"
every = "15 s"
tol = 1e-9
changes = [
	{ at = "1 min", over = "3 min", set = "unit.drum.T", to = "310 K" },
	{ at = "2 min", over = "5 min", set = "unit.drum.P", to = "9 bar" },
]
', 'run')!
	assert r.stopped == none
	v := r.vessels[0]
	mut worst := 0.0
	for k, time in r.times {
		t := 300.0 + 10.0 * math.max(0.0, math.min(1.0, (time - 60.0) / 180.0))
		p := 10e5 - 1e5 * math.max(0.0, math.min(1.0, (time - 120.0) / 300.0))
		assert math.abs(v.t[k] - t) <= 1e-9, '${time}'
		worst = math.max(worst, math.abs(v.p[k] / p - 1.0))
	}
	println('held at a pressure that moves: ${worst:.2e}')
	assert worst <= 1e-7
	assert r.closure.component <= 1e-9 && r.closure.energy <= 1e-7
}

// It can only let out: where its pressure falls with nothing leaving, nothing leaves, and
// it falls.
fn test_a_held_vessel_only_lets_out() {
	r := ran(changed(held_toml, 'T = "300 K"\nvolume', 'duty = "0 W"\nvolume') + '[dynamic.run]
lasts = "10 min"
every = "15 s"
changes = [
	{ at = "1 min", set = "unit.drum.duty", to = "-50 kW" },
	{ at = "1 min", set = "feed.feed.flow", to = "0.1 mol/s" },
	{ at = "3 min", set = "unit.drum.duty", to = "0 W" },
	{ at = "3 min", set = "feed.feed.flow", to = "10 mol/s" },
]
', 'run')!
	assert r.stopped == none
	v := r.vessels[0]
	gas := r.streams.filter(it.name == 'gas')[0]
	assert gas.flow[0] > 4.0 && math.abs(v.p[0] / 10e5 - 1.0) <= 1e-9
	at := r.times.index(180.0) // just before it's fed again
	assert gas.flow[at] == 0.0
	assert v.p[at] < 9.9e5, '${v.p[at]}'
	// Fed again, it fills to its pressure and is held there.
	assert gas.flow.last() > 4.0 && math.abs(v.p.last() / 10e5 - 1.0) <= 1e-6, '${v.p.last()}'
}

// A tank kept at its T as the air on it is pressed: the air's work goes in, and the heat
// taken out is what keeps its T, so its energy closes.
fn test_a_tank_pressed_at_its_temperature() {
	r := ran(changed(tank_toml, 'lasts = "1 h"\nevery = "5 min"', 'lasts = "10 min"') + 'changes = [{ at = "1 min", over = "2 min", set = "unit.tank.P", to = "20 bar" }]\n',
		'run')!
	assert r.stopped == none
	assert r.vessels[0].t.all(it == 300.0) && r.vessels[0].p.last() == 20e5
	assert r.closure.energy <= 1e-10, '${r.closure.energy}'
	// Pressed at one T, a liquid that shrinks as it cools gives out heat: T·(∂V/∂T)·dP/dt.
	k := r.times.index(120.0)
	assert r.vessels[0].duty[k] < -100.0, '${r.vessels[0].duty[k]}'
}

// What a spec has met at the start stays as it was met: the run begins at the steady
// answer, and with nothing changed it stays there.
fn test_a_spec_is_met_at_the_start() {
	r := ran(os_text('separator')! + '
[spec.gas]
vary = "feed.feed.T"
between = ["290 K", "340 K"]
until = "gas.F = 5.3 mol/s"
', 'quiet')!
	assert r.stopped == none
	gas := r.streams.filter(it.name == 'gas')[0]
	for x in gas.flow {
		assert math.abs(x / 5.3 - 1.0) <= 1e-9, '${x}'
	}
	feed := r.streams.filter(it.name == 'feed')[0]
	assert math.abs(feed.t[0] - 310.0) > 0.5 && feed.t.all(it == feed.t[0])
}

// A controller with a derivative starts at rest, its smoothed reading what it reads, on
// an instrument whose range doesn't begin at nothing.
fn test_a_derivative_starts_at_rest() {
	r := ran(changed(changed(os_text('separator')!, 'range = ["0 bar", "20 bar"]', 'range = ["5 bar", "20 bar"]'), 'integral_time = "60 s"', 'integral_time = "60 s"\nderivative_time = "20 s"'),
		'quiet')!
	assert r.stopped == none
	for c in r.controllers {
		for x in c.output {
			assert math.abs(x - c.output[0]) <= 1e-9, '${c.plan.name}: ${x}'
		}
	}
}

// Its times are every so often and its end, whether or not that's one of them.
fn test_a_run_ends_when_it_ends() {
	r := ran(changed(os_text('separator')!, 'lasts = "10 min"\nevery = "1 min"', 'lasts = "10 min"\nevery = "3 min"'),
		'quiet')!
	assert r.times == [0.0, 180.0, 360.0, 540.0, 600.0]
}

// What's changed at once is kept twice, as it was and as it became, whether or not a run
// would keep that time; what's changed over a time isn't.
fn test_a_run_keeps_both_sides_of_a_step() {
	text := changed(os_text('separator')!, 'lasts = "30 min"\nevery = "1 min"', 'lasts = "4 min"\nevery = "1 min"')
	r := ran(changed(changed(text, 'at = "5 min"', 'at = "90 s"'), 'at = "15 min"', 'at = "150 s"').replace('over = "2 min"', 'over = "50 s"'),
		'step')!
	assert r.times == [0.0, 60.0, 90.0, 90.0, 120.0, 180.0, 240.0]
	drum, gas := r.vessels[0], r.streams.filter(it.name == 'gas')[0]
	c := r.controllers.filter(it.plan.name == 'pressure')[0]
	assert c.set_point[2] == 10e5 && c.set_point[3] == 12e5
	// What the vessel holds is the same, what its controller does at once isn't.
	assert drum.n[2] == drum.n[3] && math.abs(drum.p[3] - drum.p[2]) <= 1e-9 * drum.p[2]
	assert math.abs(gas.flow[2] - gas.flow[0]) <= 1e-6 * gas.flow[0]
	assert math.abs((c.output[3] - c.output[2]) - 4.0 * (10e5 - 12e5) / 20e5) <= 1e-9
		|| c.limited[3], '${c.output[2]} ${c.output[3]}'
	assert gas.flow[3] < 0.5 * gas.flow[2]
	// At a time it keeps anyway, the same two.
	s := ran(changed(text, 'at = "5 min"', 'at = "2 min"').replace('at = "15 min"', 'at = "150 s"').replace('over = "2 min"', 'over = "50 s"'),
		'step')!
	assert s.times == [0.0, 60.0, 120.0, 120.0, 180.0, 240.0]
	// One that every so often lands beside by a rounding is that one.
	near := ran(changed(changed(text, 'every = "1 min"', 'every = "0.1 min"'), 'at = "5 min"', 'at = "42 s"').replace('at = "15 min"', 'at = "150 s"').replace('over = "2 min"', 'over = "50 s"'),
		'step')!
	assert near.times.len == 42 && near.times.filter(it == 42.0).len == 2
}

fn test_a_warning_says_from_when_to_when() {
	mut s := Spans{}
	s.add('one', 15.0)
	s.add('two', 30.0)
	s.add('one', 45.0)
	assert s.said() == ['one, from 15 to 45 s', 'two, from 30 to 30 s']
}

// Two models meeting on the way out: the energy a stream gains by crossing is counted, so
// the run closes.
fn test_a_run_through_two_models_closes() {
	text := changed(changed(os_text('separator')!, '[unit.gas_valve]\ntype = "valve"', '[model.other]\nequation = "SRK"\n[unit.gas_valve]\ntype = "valve"'), 'out = "fuel"', 'out = "fuel_in"') + '
[unit.warmer]
type = "heater"
model = "other"
in = "fuel_in"
out = "fuel"
duty = "1 kW"
'
	r := ran(text, 'quiet')!
	assert r.stopped == none
	assert r.closure.energy <= 1e-10, '${r.closure.energy}'
}

// A vessel its contents fill has no level to name; its amount, T and P it has.
fn test_a_full_vessel_has_no_level() {
	names := file('reactor')!.variables.context.variables.map(it.name)
	assert 'reactor.amount' in names && 'reactor.T' in names && 'reactor.level' !in names
	assert 'drum.level' in file('separator')!.variables.context.variables.map(it.name)
}

// Until stops a run once it's got that far.
struct Until {
	t f64
mut:
	at    f64 = -1.0
	heard int
}

fn (mut u Until) at(t f64) {
	assert t >= u.at, 'told ${t} s after ${u.at}'
	u.at = t
	u.heard++
}

fn (mut u Until) stop() bool {
	return u.at >= u.t
}

// A run its watcher stops keeps what it did, which is the whole run's as far as it goes,
// and says it was stopped; one stopped before it moved has nothing to keep.
fn test_a_run_stopped_keeps_what_it_did() {
	l := file('separator')!
	plan := l.dynamics.filter(it.name == 'step')[0]
	whole := run(l, plan)!
	mut by := Until{
		t: 420.0
	}
	r := run_watched(l, plan, mut by)!
	assert r.cancelled && !whole.cancelled && by.heard > 5
	end := (r.stopped or { panic('not stopped') }).t
	assert r.stopped?.why == was_stopped && end >= 420.0 && end < 600.0
	// Each minute's, then where it was stopped.
	assert r.times == whole.times.filter(it <= end) || r.times[..r.times.len - 1] == whole.times.filter(it < end)
	assert r.times.last() == end
	for k in 0 .. r.times.len - 1 {
		assert r.vessels[0].p[k] == whole.vessels[0].p[k] && r.streams[1].flow[k] == whole.streams[1].flow[k]
	}
	report := r.report(l, 'a.toml')
	assert report.status == 'stopped' && report.reason == was_stopped
	mut at_once := Until{
		t: -1.0
	}
	run_watched(l, plan, mut at_once) or {
		assert err.msg().contains('stopped') || err.msg().contains('cancelled'), err.msg()
		return
	}
	assert false
}

// A pipe and a yield reactor in a run through time (M16's D18): each settles at once, so
// at every moment it's the steady unit on what flows into it then.

// piped is the separator with its gas piped to its valve, and what's let down made into
// something else, by the mass.
fn piped() !string {
	text := changed(changed(os_text('separator')!, 'format = 10', 'format = 11'), 'lasts = "30 min"',
		'lasts = "4 min"')
	fed := changed(changed(text, '{ at = "5 min", set = "controller.pressure.set_point", to = "12 bar" },', ''),
		'{ at = "15 min", set = "feed.feed.flow", to = "12 mol/s", over = "2 min" }',
		'{ at = "1 min", set = "feed.feed.flow", to = "20 mol/s", over = "1 min" }')
	return changed(fed, '[unit.gas_valve]\ntype = "valve"\nin = "gas"\nout = "fuel"', '[unit.gas_line]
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
in = "fuel"
out = "cracked"
reactant = "n-butane"
conversion = "50 %"
yields = { methane = "70 %" }
rest = "n-hexane"
T = "700 K"

[unit.gas_valve]
type = "valve"
in = "far"
out = "fuel"')
}

fn stream_of(r Result, name string) StreamRun {
	return r.streams.filter(it.name == name)[0]
}

fn test_a_pipe_and_a_yield_reactor_settle_at_once() {
	text := piped()!
	l := flowsheet.load_text(text, makers: reactors.makers())!
	quiet := run(l, planned(l, 'quiet'))!
	assert quiet.stopped == none && quiet.closure.component <= 1e-13 && quiet.closure.energy <= 1e-11
	sol := quiet.start or { panic('it started from the steady answer') }
	for s in quiet.streams {
		was := sol.streams[s.name]
		assert math.abs(s.p.last() - was.p) <= 1e-8 * was.p && math.abs(s.t.last() - was.t) <= 1e-8 * was.t, s.name
		assert math.abs(s.flow.last() - was.total()) <= 1e-8 * was.total(), s.name
	}
	r := run(l, planned(l, 'step'))!
	assert r.stopped == none
	assert r.settled.contains('gas_line') && r.settled.contains('cracker')
	gas, far, fuel, cracked := stream_of(r, 'gas'), stream_of(r, 'far'), stream_of(r, 'fuel'), stream_of(r, 'cracked')
	pipe, reactor := l.sheet.units.filter(it.unit.name == 'gas_line')[0].unit, l.sheet.units.filter(it.unit.name == 'cracker')[0].unit
	mut most, mut least := 0.0, 1e9
	mw := l.fluid.model.components().map(it.mw)
	for k in 0 .. r.times.len {
		into := flowsheet.feed_tp(l.fluid, gas.flows[k], gas.t[k], gas.p[k])!
		alone := pipe.calculate(l.fluid, [into])!.outlets[0]
		assert math.abs(alone.p - far.p[k]) <= 1e-6 * alone.p, '${r.times[k]} s: ${alone.p} and ${far.p[k]}'
		assert math.abs(alone.t - far.t[k]) <= 1e-6 * alone.t
		drop := gas.p[k] - far.p[k]
		most, least = math.max(most, drop), math.min(least, drop)
		made := reactor.calculate(l.fluid, [
			flowsheet.feed_tp(l.fluid, fuel.flows[k], fuel.t[k], fuel.p[k])!,
		])!.outlets[0]
		mut kept := 0.0
		for i in 0 .. 3 {
			assert math.abs(made.flows[i] - cracked.flows[k][i]) <= 1e-12 * made.total()
			kept += mw[i] * (cracked.flows[k][i] - fuel.flows[k][i])
		}
		assert math.abs(kept) <= 1e-13 * made.total()
	}
	// More gas goes through it as the run goes on.
	assert most > 1.05 * least, '${least} to ${most}'
	// The whole closes on its mass, which is all that's kept.
	assert r.closure.component <= 1e-9 && r.closure.energy <= 1e-9, '${r.closure.component}, ${r.closure.energy}'
	heat := r.energies.filter(it.unit == 'gas_line').map(it.name)
	assert heat == ['duty', 'lift']
}

// With a reactor that keeps its atoms beside it, the whole's mass closes to how well the
// components' molar masses are their atoms'.
fn test_a_yield_reactor_beside_another() {
	text := changed(piped()!, '[unit.gas_valve]', '[unit.converter]
type = "conversion_reactor"
in = "cracked"
out = "converted"
conversions = [{ reaction = "swap", key = "n-butane", conversion = 0.5 }]

[reaction.swap]
equation = "5 n-butane = 2 methane + 3 n-hexane"

[unit.gas_valve]')
	l := flowsheet.load_text(text, makers: reactors.makers())!
	defect := l.context.mass_defect()
	mut worst := 0.0
	for i, x in l.fluid.model.components() {
		f := l.context.species[i].formula or { panic('no formula') }
		worst = math.max(worst, 1e3 * math.abs(x.mw - f.mass()!))
	}
	// g/mol, of molar masses to two or three decimals.
	assert defect == worst && defect > 0.0 && defect <= 2e-2, '${defect}'
	r := run(l, planned(l, 'step'))!
	assert r.stopped == none && r.closure.component <= 1e-9 && r.closure.energy <= 1e-9, '${r.closure.component}, ${r.closure.energy}'
	cracked, converted := stream_of(r, 'cracked'), stream_of(r, 'converted')
	assert math.abs(converted.flows.last()[1] - 0.5 * cracked.flows.last()[1]) <= 1e-12
}
