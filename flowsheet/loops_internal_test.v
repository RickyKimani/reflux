module flowsheet

import math
import os

// Where a closed loop starts (M16's D6): the first guesses its units give, each the
// pressure and the temperature or vapour fraction that the last unit before the stream to
// set one does, with what the units since have added. A wrong one costs iterations, and
// not answers, so closed_test.v wouldn't notice it.

fn round_sheet(name string) string {
	return os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', '${name}.toml')) or {
		panic(err)
	}
}

// guessed are a text's first loop's guesses, as a message says them.
fn guessed(text string) ![]string {
	l := load_text(text)!
	net := l.sheet.nets()!.filter(it.loop == 0)[0]
	return l.sheet.guesses(l.sheet.loops[0], net).map(it.said())
}

fn altered(text string, pairs ...string) string {
	mut out := text
	for i := 0; i < pairs.len; i += 2 {
		assert out.count(pairs[i]) == 1, '${pairs[i]}: ${out.count(pairs[i])} times'
		out = out.replace(pairs[i], pairs[i + 1])
	}
	return out
}

fn test_a_loops_first_guess_is_its_units() {
	fridge := round_sheet('fridge')
	at := fn [fridge] (stream string) string {
		return altered(fridge, 'stream = "liquid"', 'stream = "${stream}"')
	}
	// The condenser gives the T, and the compressor behind it the P.
	assert guessed(at('liquid'))! == ['303.15 K and 1200000 Pa',
		'a vapour fraction of 0.0 and 1200000 Pa', 'a vapour fraction of 1.0 and 1200000 Pa',
		'300 K and 1200000 Pa', '400 K and 1200000 Pa', '250 K and 1200000 Pa', '600 K and 1200000 Pa']
	assert guessed(at('hot'))![0] == 'a vapour fraction of 1.0 and 1200000 Pa'
	assert guessed(at('vapour'))![0] == 'a vapour fraction of 1.0 and 250000 Pa'
	assert guessed(at('cold'))![0] == '303.15 K and 250000 Pa'
	// A drop on the way is taken off, and one before the pressure was set isn't.
	drops := altered(at('liquid'), 'outlet_T = "30 degC"', 'outlet_T = "30 degC"\npressure_drop = "0.5 bar"',
		'outlet_vapour_fraction = 1', 'outlet_vapour_fraction = 1\npressure_drop = "0.1 bar"')
	assert guessed(drops)![0] == '303.15 K and 1150000 Pa'
	assert guessed(altered(drops, 'stream = "liquid"', 'stream = "vapour"'))![0] == 'a vapour fraction of 1.0 and 240000 Pa'
	// Two in a row add up, and a machine by its rise adds, a valve by its drop takes off.
	raised := altered(drops, 'outlet_P = "12 bar"', 'delta_P = "9 bar"')
	assert guessed(raised)![0] == '303.15 K and 1090000 Pa'
	let_down := altered(drops, 'outlet_P = "2.5 bar"', 'delta_P = "9 bar"', 'stream = "liquid"',
		'stream = "vapour"')
	assert guessed(let_down)![0] == 'a vapour fraction of 1.0 and 240000 Pa'
	// Where every pressure is a difference, enough that no stream is left without one:
	// the liquid is 9 bar over the cold at 1 atm.
	open := altered(at('liquid'), 'outlet_P = "12 bar"', 'delta_P = "9 bar"', 'outlet_P = "2.5 bar"',
		'delta_P = "9 bar"')
	assert guessed(open)![0] == '303.15 K and 1001330 Pa'
}

fn test_a_files_own_guess_comes_first() {
	fridge := round_sheet('fridge')
	given := fn [fridge] (what string) string {
		return altered(fridge, 'flow = "1 mol/s"\n', 'flow = "1 mol/s"\n${what}\n')
	}
	units := '303.15 K and 1200000 Pa'
	assert guessed(given('T = "310 K"\nP = "10 bar"'))![..2] == ['310 K and 1000000 Pa', units]
	assert guessed(given('T = "310 K"'))![..2] == ['310 K and 1200000 Pa', units]
	assert guessed(given('P = "10 bar"'))![..2] == ['303.15 K and 1000000 Pa', units]
	// A pressure alone, where a vapour fraction is what the units give, and where nothing is.
	boiling := altered(given('P = "10 bar"'), 'outlet_T = "30 degC"', 'outlet_vapour_fraction = 0.25')
	assert guessed(boiling)![..2] == ['a vapour fraction of 0.25 and 1000000 Pa',
		'a vapour fraction of 0.25 and 1200000 Pa']
	bare := altered(given('P = "10 bar"'), 'outlet_T = "30 degC"', 'duty = "-15 kW"', 'outlet_vapour_fraction = 1',
		'duty = "10 kW"')
	assert guessed(bare)![..2] == ['a vapour fraction of 0.0 and 1000000 Pa',
		'a vapour fraction of 0.0 and 1200000 Pa']
}

// An exchanger's two sides are apart: each has its own drop and its own outlet's T.
fn test_an_exchangers_side_gives_its_own() {
	chiller := round_sheet('chiller')
	at := altered(chiller, 'stream = "liquid"', 'stream = "suction"', 'hot_outlet_T = "0 degC"',
		'cold_outlet_T = "10 degC"\ncold_pressure_drop = "0.2 bar"\nhot_pressure_drop = "0.7 bar"')
	assert guessed(at)![0] == '283.15 K and 230000 Pa'
	// The gas's own T says nothing of the propane, which starts from the condenser's.
	assert guessed(altered(chiller, 'stream = "liquid"', 'stream = "suction"'))![0] == '303.15 K and 250000 Pa'
	// The other side: a propane condenser cooled by the gas.
	turned := altered(at, 'hot_in = "gas"', 'hot_in = "cold"', 'hot_out = "chilled"', 'hot_out = "suction"',
		'cold_in = "cold"', 'cold_in = "gas"', 'cold_out = "suction"', 'cold_out = "chilled"')
	assert guessed(turned)![0] == '303.15 K and 180000 Pa'
	assert guessed(altered(turned, 'cold_outlet_T = "10 degC"', 'hot_outlet_T = "5 degC"'))![0] == '278.15 K and 180000 Pa'
}

// Drums, mixers, pumps and expanders give theirs too, by the way that was gone.
fn test_every_unit_that_sets_a_state_says_so() {
	cycle := round_sheet('steam_cycle')
	at := fn [cycle] (stream string) string {
		return altered(cycle, 'stream = "condensate"', 'stream = "${stream}"')
	}
	assert guessed(at('condensate'))![0] == '318.15 K and 10000 Pa'
	assert guessed(at('feedwater'))![0] == '318.15 K and 8000000 Pa'
	assert guessed(at('steam'))![0] == '773.15 K and 8000000 Pa'
	assert guessed(at('exhaust'))![0] == '773.15 K and 10000 Pa'
	assert guessed(altered(at('feedwater'), 'outlet_P = "8 MPa"', 'delta_P = "7 MPa"'))![0] == '318.15 K and 7010000 Pa'
	assert guessed(altered(at('exhaust'), 'outlet_P = "10 kPa"', 'delta_P = "7.9 MPa"'))![0] == '773.15 K and 100000 Pa'
	drum := at('wet') + '
[unit.drum]
type = "flash_drum"
in = "exhaust"
vapour = "wet"
liquid = "drops"
T = "320 K"
P = "9 kPa"

[unit.join]
type = "mixer"
in = ["wet", "drops"]
out = "both"
P = "8 kPa"
'
	mut text := altered(drum, 'in = "exhaust"\nout = "condensate"', 'in = "both"\nout = "condensate"')
	assert guessed(text)![0] == '320 K and 9000 Pa'
	assert guessed(altered(text, 'stream = "wet"', 'stream = "both"'))![0] == '320 K and 8000 Pa'
	text = altered(text, 'T = "320 K"\nP = "9 kPa"', 'duty = "0 W"', '\nP = "8 kPa"\n', '')
	assert guessed(text)![0] == '773.15 K and 10000 Pa'
	assert guessed(altered(text, 'stream = "wet"', 'stream = "both"'))![0] == '773.15 K and 10000 Pa'
}

// A loop's units and streams are on the way round from its stream, each once, whatever
// order the file has them in; where it parts, the first outlet's way first.
fn test_a_loop_is_told_on_the_way_round() {
	fridge := round_sheet('fridge')
	l := load_text(altered(fridge, 'stream = "liquid"', 'stream = "vapour"'))!
	net := l.sheet.nets()![0]
	assert net.units.map(l.sheet.units[it].unit.name) == ['compressor', 'condenser', 'valve',
		'evaporator']
	assert net.streams == ['hot', 'liquid', 'cold', 'vapour']
	parted := altered(fridge, 'in = "cold"', 'in = "one"') + '
[unit.split]
type = "splitter"
in = "cold"
out = ["two", "first"]
fractions = [0.4, 0.6]

[unit.pipe]
type = "heater"
in = "two"
out = "past"
duty = "0 W"

[unit.join]
type = "mixer"
in = ["first", "past"]
out = "one"
'
	p := load_text(parted)!
	way := p.sheet.nets()![0]
	assert way.units.map(p.sheet.units[it].unit.name) == ['valve', 'split', 'pipe', 'join', 'evaporator',
		'compressor', 'condenser']
	assert way.streams == ['cold', 'two', 'first', 'past', 'one', 'vapour', 'hot', 'liquid']
	// Both sides of an exchanger in one loop are one unit.
	warmed := altered(fridge, 'in = "liquid"', 'in = "cooled"', 'in = "vapour"', 'in = "suction"') +
		'\n[unit.exchanger]\ntype = "heat_exchanger"\nhot_in = "liquid"\nhot_out = "cooled"\ncold_in = "vapour"\ncold_out = "suction"\nUA = "0.1 kW/K"\n'
	w := load_text(warmed)!
	both := w.sheet.nets()![0]
	assert both.units.map(w.sheet.units[it].unit.name) == ['exchanger', 'valve', 'evaporator',
		'compressor', 'condenser']
	assert both.streams == ['cooled', 'cold', 'vapour', 'suction', 'hot', 'liquid']
	// What's let out of it isn't in it, nor is the unit that takes that.
	out := load_text(altered(fridge, 'out = "cold"', 'out = "damp"') +
		'\n[unit.drum]\ntype = "flash_drum"\nin = "damp"\nvapour = "lost"\nliquid = "cold"\nduty = "0 W"\n' +
		'\n[unit.vent]\ntype = "valve"\nin = "lost"\nout = "away"\noutlet_P = "1 bar"\n')!
	leaky := out.sheet.nets()![0]
	assert leaky.leaves == 'lost', leaky.leaves
	assert leaky.units.map(out.sheet.units[it].unit.name) == ['valve', 'drum', 'evaporator',
		'compressor', 'condenser']
}

// Two ports left open aren't joined to each other: with one on each side of a gap there's
// no loop, and what's near a stream has no name for either.
fn test_open_ports_join_nothing() {
	fridge := round_sheet('fridge')
	l := load_text(altered(fridge, 'out = "hot"', 'out = ""', 'in = "hot"', 'in = ""'))!
	assert l.sheet.near('liquid') == ['cold', 'vapour']
	assert l.sheet.near('vapour') == ['cold', 'liquid']
	if nets := l.sheet.nets() {
		assert nets.len == 0, '${nets}'
	} else {
		assert err.msg() != ''
	}
	whole := load_text(fridge)!
	assert whole.sheet.near('liquid') == ['cold', 'vapour', 'hot']
	assert whole.sheet.near('hot') == ['liquid', 'cold', 'vapour']
	assert whole.sheet.near('nowhere') == []string{}
}

// held_by is how firmly loops are held whose pressures and enthalpies do this to each other,
// with one compound: a row for each, in the order they're in.
fn held_by(rows [][]f64) Firm {
	loops := rows.len / 2
	names := []string{len: loops, init: 'tear ${index}'}
	n := 3
	mut jac := []f64{len: 9 * loops * loops}
	for a in 0 .. loops {
		jac[(a * n) * (n * loops) + a * n] = -1.0
	}
	for i, row in rows {
		for j, x in row {
			jac[(i / 2 * n + 1 + i % 2) * (n * loops) + j / 2 * n + 1 + j % 2] = x
		}
	}
	s := Solver{
		nc:    1
		sheet: Flowsheet{
			loops: names.map(Loop{ stream: it, name: it })
		}
		block: Block{
			tears: names
			loops: []int{len: loops, init: index}
		}
	}
	return s.firmness(jac, n * loops)
}

// The firmness is the least singular value of what a loop's pressure and enthalpy do to
// each other, and which of them is the larger part of the way that moves the least.
fn test_how_firmly_a_loop_is_held() {
	near := fn (x f64, want f64) bool {
		return math.abs(x - want) <= 1e-9 * want
	}
	one := held_by([[-1.0, 0.0], [0.0, -1.0]])
	assert near(one.least, 1.0)
	loose := held_by([[-1.0, 0.0], [0.0, -0.02]])
	assert near(loose.least, 0.02) && !loose.pressure
	assert held_by([[-0.03, 0.0], [0.0, -1.0]]).pressure
	// Two that lean on each other: neither's own number says how little is needed. With
	// σ₁σ₂ = 1 and σ₁² + σ₂² = 10⁴ + 2, the enthalpy does 100 to the pressure, so it's the
	// pressure that a hair of either moves the most.
	leaning := held_by([[1.0, 100.0], [0.0, 1.0]])
	want := math.sqrt((10002.0 - math.sqrt(10002.0 * 10002.0 - 4.0)) / 2.0)
	assert math.abs(leaning.least - want) <= 1e-6 * want, '${leaning} ${want}'
	assert leaning.pressure
	assert !held_by([[1.0, 0.0], [100.0, 1.0]]).pressure
	// Nothing at all in one way, and which way that is.
	open := held_by([[-1.0, 0.0], [0.5, 0.0]])
	assert open.least < 1e-6 && !open.pressure, '${open}'
	open_p := held_by([[0.0, 0.3], [0.0, -1.0]])
	assert open_p.least < 1e-6 && open_p.pressure, '${open_p}'
	// Of two loops, the one that's held the least.
	second := held_by([[-1.0, 0.1, 0.0, 0.0], [0.0, -1.0, 0.0, 0.0], [0.0, 0.0, -1.0, 0.0],
		[0.2, 0.0, 0.0, -0.01]])
	assert second.loop == 1 && !second.pressure && second.least < 0.0101, '${second}'
	first := held_by([[-0.01, 0.0, 0.0, 0.0], [0.0, -1.0, 0.0, 0.0], [0.0, 0.0, -1.0, 0.0],
		[0.0, 0.0, 0.0, -1.0]])
	assert first.loop == 0 && first.pressure && near(first.least, 0.01), '${first}'
}

// Raises is a Python unit whose class raises every time, and counts them.
struct Raises {
	calls &int
}

fn (r Raises) names() []string {
	return ['cooler']
}

fn (r Raises) run(_ string, _ ExternalCall) !ExternalAnswer {
	unsafe {
		*r.calls += 1
	}
	return error('ValueError: no')
}

// A Python unit that raises stops the solve at once, in a loop as anywhere (M10b): it isn't
// called again for each of the other guesses.
fn test_a_python_unit_that_raises_is_called_once() {
	text := altered(round_sheet('fridge'), 'type = "heater"\nin = "hot"\nout = "liquid"\noutlet_T = "30 degC"',
		'type = "python"\nclass = "cooler"\nin = "hot"\nout = "liquid"')
	mut calls := 0
	l := load_text(text, classes: Raises{ calls: &calls })!
	if _ := l.solve() {
		assert false, 'solved'
	} else {
		assert err is FlowsheetError && err.kind == .unit_failed, err.msg()
		assert err.msg().contains('ValueError: no'), err.msg()
	}
	assert calls == 1, '${calls} calls'
}
