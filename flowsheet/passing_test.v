module flowsheet

import math

// Units taken one at a time, as a run takes them (M13 step 12), and what an expression
// reads of a vessel in a steady answer.

const passing_toml = '
format = 10
[components]
names = ["n-butane", "n-pentane"]
[model]
equation = "PR"
[feed.one]
T = "302 K"
P = "3 bar"
flow = "10 mol/s"
mole_fractions = { n-butane = 0.6, n-pentane = 0.4 }
[feed.two]
T = "298 K"
P = "2 bar"
flow = "5 mol/s"
mole_fractions = { n-butane = 0.2, n-pentane = 0.8 }
[unit.mixer]
type = "mixer"
in = ["one", "two"]
out = "mixed"
[unit.heater]
type = "heater"
in = "mixed"
out = "warm"
duty = "100 kW"
[unit.drum]
type = "flash_drum"
in = "warm"
vapour = "gas"
liquid = "oil"
P = "1.5 bar"
duty = "0 W"
volume = "2 m3"
[unit.valve]
type = "valve"
in = "oil"
out = "low"
outlet_P = "1 bar"
opening = 0.5
'

fn none_of(s Stream) Stream {
	return Stream{
		...s
		flows: s.flows.map(0.0)
	}
}

// With nothing going into them, a mixer's outlet has the lowest of its inlets'
// pressures and no flow, and a heater takes no heat, whatever its duty.
fn test_a_unit_with_nothing_going_into_it() {
	l := load_text(passing_toml)!
	feeds := l.sheet.feeds.map(none_of(it.stream))
	mut p := l.passing()
	p.begin(l, 2, [])
	p.put('one', feeds[0], still(2, 2))
	p.put('two', feeds[1], still(2, 2))
	p.run(0)!
	mixed, g := p.stream('mixed')
	assert mixed.total() == 0.0 && mixed.p == 2e5
	assert g.n.all(it == 0.0) && g.n.len == 4
	p.run(1)!
	warm, _ := p.stream('warm')
	assert warm.total() == 0.0
	units := p.solution().units
	assert units[1].energy == [EnergyStream{'duty', 0.0}]
	assert p.added_alone() == 0.0
}

// added is added's energy alone.
fn (p Passing) added_alone() f64 {
	q, _ := p.added()
	return q
}

// The liquid standing over a valve lets it into a pressure above its stream's own.
fn test_a_valve_under_a_head() {
	l := load_text(passing_toml)!
	oil := l.solve()!.streams['oil']
	assert oil.total() > 1.0
	mut p := l.passing()
	p.begin(l, 0, [])
	p.put('oil', oil, still(2, 0))
	p.run_valve(3, oil.p + 1e4, []f64{}, 2e4)!
	low, _ := p.stream('low')
	assert math.abs(low.p - oil.p - 1e4) <= 1e-9 * low.p, '${low.p}, ${oil.p}'
	assert math.abs(low.h - oil.h) <= 1e-6, '${low.h}, ${oil.h}'
	if _ := p.run_valve(3, oil.p + 1e4, []f64{}, 5e3) {
		assert false, 'it went uphill'
	} else {
		assert err.msg().contains('valve'), err.msg()
	}
}

// A steady answer has a vessel's T and P, its outlets', and how they move, but not its
// level.
fn test_a_vessels_own_names_in_a_steady_answer() {
	l := load_text(passing_toml)!
	sol := l.solve()!
	t, p := l.expression('drum.T')!, l.expression('drum.P')!
	assert l.value(t, sol)! == sol.streams['oil'].t
	assert l.value(p, sol)! == 1.5e5
	inputs := [l.input('unit.heater.duty')!, l.input('unit.drum.P')!]
	got := l.slopes(sol, inputs, [t, l.expression('gas.T')!, p, l.expression('gas.P')!])!
	for by in got {
		assert by[0].value == by[1].value && by[2].value == by[3].value, '${by.map(it.value)}'
	}
	assert got[0][0].value > 0.0 && got[0][2].value == 0.0
	assert got[1][0].value > 0.0 && math.abs(got[1][2].value - 1.0) <= 1e-12
	l.value(l.expression('drum.level')!, sol) or {
		assert err.msg().contains('only a run through time has it')
		return
	}
	assert false, 'a steady answer has no level'
}

// Where a stream has the vessel's name, that name's T is the stream's.
fn test_a_stream_named_like_its_vessel() {
	l := load_text(passing_toml.replace('"warm"', '"drum"'))!
	sol := l.solve()!
	assert l.value(l.expression('drum.T')!, sol)! == sol.streams['drum'].t
	assert sol.streams['drum'].t != sol.streams['oil'].t
	l.expression('drum.level')!
	l.expression('drum.amount')!
}
