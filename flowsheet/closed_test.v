// M16 step 7: closed loops solved (D5 to D7), held to the same units drawn as lines
// (criterion 3), and refused where something in one is left open.
import columns
import components
import flowsheet { FlowsheetError, Loaded, Solution }
import math
import os
import reactors

const db = components.load_default() or { panic(err) }

fn load(text string) !Loaded {
	mut m := reactors.makers()
	for k, v in columns.makers() {
		m[k] = v
	}
	return flowsheet.load_text(text, db: db, makers: m)!
}

fn sheet(name string) string {
	return os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', '${name}.toml')) or {
		panic(err)
	}
}

// table is a file's table of this header, its header and its blank line with it.
fn table(text string, header string) string {
	rest := '[${header}]\n' + text.all_after('[${header}]\n').all_before('\n[')
	assert text.contains(rest), header
	return rest
}

// swapped is text with one thing in it another.
fn swapped(text string, old string, new string) string {
	assert text.count(old) == 1, '${old}: ${text.count(old)} times'
	return text.replace(old, new)
}

// line is a flowsheet's closed loop cut at its stream: a feed of what goes round at this
// state, and what comes back a product, `NAME back`.
fn line(text string, loop string, state string) string {
	t := table(text, 'loop.${loop}')
	stream := t.all_after('stream = "').all_before('"')
	flows := t.split_into_lines().filter(it.starts_with('flow') || it.starts_with('mole'))
	cut := swapped(text, t, '[feed."${stream}"]\n${state}\n${flows.join('\n')}\n')
	return swapped(cut, 'out = "${stream}"', 'out = "${stream} back"')
}

// same holds two solutions' streams and energy to each other: each flow and enthalpy to
// 1e-9 of their size, and each P (criterion 3).
fn same(what string, a Solution, b Solution) {
	for name, x in a.streams {
		y := b.streams[name] or {
			assert false, '${what}: no ${name}'
			continue
		}
		flow := math.max(x.total(), 1e-3)
		for i, n in x.flows {
			assert math.abs(n - y.flows[i]) <= 1e-9 * flow, '${what}: ${name} ${n} ${y.flows[i]}'
		}
		assert math.abs(x.p - y.p) <= 1e-9 * x.p, '${what}: ${name} ${x.p} ${y.p}'
		assert math.abs(x.h - y.h) <= 1e-9 * 8.314 * x.t, '${what}: ${name} ${x.h} ${y.h}'
	}
}

// rate is a unit's heat or work, W.
fn rate(sol Solution, unit string) f64 {
	for r in sol.units {
		if r.name == unit {
			return r.energy[0].rate
		}
	}
	panic('no ${unit}')
}

fn close(what string, x f64, want f64, digits f64) {
	assert math.abs(x - want) <= digits * math.abs(want), '${what}: ${x}, not ${want}'
}

// stands checks a closed flowsheet's answer from its numbers alone: each loop's heat and
// work add up to nothing, and its flow is what the file gives.
fn stands(what string, l Loaded, sol Solution) {
	assert sol.loops.len == l.sheet.loops.len, what
	for k, x in sol.loops {
		mut sum, mut most := 0.0, 0.0
		for e in x.energy {
			sum += e.rate
			most = math.max(most, math.abs(e.rate))
		}
		assert sum == x.sum, what
		assert math.abs(sum) <= 1e-9 * most, '${what}: ${sum} W of ${most}'
		at := sol.streams[x.stream]
		given := l.sheet.loops[k].flows
		for i, n in at.flows {
			assert math.abs(n - given[i]) <= 1e-13 * x.flow, '${what}: ${n}, not ${given[i]}'
		}
		assert x.t == at.t && x.p == at.p && x.beta == at.beta, what
	}
	for b in sol.history {
		assert b.solved_by == 'newton', '${what}: ${b.solved_by}'
	}
}

fn test_a_closed_loop_is_its_line() {
	fridge, steam := sheet('fridge'), sheet('steam_cycle')
	cascade := line(line(sheet('cascade'), 'low', 'T = "-35 degC"\nP = "14 bar"'), 'high',
		'T = "30 degC"\nP = "12 bar"')
	for name, open in {
		'fridge':      line(fridge, 'refrigerant', 'T = "30 degC"\nP = "12 bar"')
		'chiller':     line(sheet('chiller'), 'refrigerant', 'T = "30 degC"\nP = "12 bar"')
		'cascade':     cascade
		'steam_cycle': line(steam, 'water', 'T = "45 degC"\nP = "10 kPa"')
	} {
		l := load(sheet(name))!
		sol := l.solve()!
		stands(name, l, sol)
		same(name, sol, load(open)!.solve()!)
	}
	// The spike's own numbers, from flowsheets closed in Python (docs/m16-plan.md, step 0).
	sol := load(fridge)!.solve()!
	close('evaporator', rate(sol, 'evaporator'), 12020.2, 1e-5)
	close('compressor', rate(sol, 'compressor'), 4318.24, 1e-5)
	// Water by IAPWS-95 in place of IF97: the same cycle within the two's differences.
	a := load(steam)!.solve()!
	b := load(swapped(steam, '"IF97"', '"IAPWS-95"'))!.solve()!
	for unit in ['pump', 'boiler', 'turbine', 'condenser'] {
		close(unit, rate(b, unit), rate(a, unit), 2e-3)
	}
}

fn test_a_loop_may_be_known_at_any_of_its_streams() {
	text := sheet('fridge')
	want := load(text)!.solve()!
	for name in ['cold', 'vapour', 'hot'] {
		l := load(swapped(text, 'stream = "liquid"', 'stream = "${name}"'))!
		got := l.solve()!
		stands(name, l, got)
		same(name, got, want)
		assert got.loops[0].stream == name
		assert l.report(got).loops[0].units[0] == {
			'cold':   'evaporator'
			'vapour': 'compressor'
			'hot':    'condenser'
		}[name]
	}
}

fn test_a_first_guess_far_off_or_impossible_still_closes() {
	text := sheet('fridge')
	want := load(text)!.solve()!
	for guess in ['T = "360 K"\nP = "3 bar"', 'T = "900 K"\nP = "0.1 bar"', 'T = "250 K"',
		'P = "11 bar"'] {
		l := load(swapped(text, 'mole_fractions = { propane = 1 }', 'mole_fractions = { propane = 1 }\n${guess}'))!
		got := l.solve()!
		same(guess, got, want)
		assert got.history[0].iterations <= 6, '${guess}: ${got.history[0].iterations}'
	}
}

// The liquid warms the vapour on its way to the compressor, so the exchanger's two sides
// are both in the one loop, and one [loop] closes it.
fn suction_warmed(stream string) string {
	return swapped(swapped(swapped(sheet('fridge'), 'stream = "liquid"', 'stream = "${stream}"'),
		'type = "valve"\nin = "liquid"', 'type = "valve"\nin = "cooled"'), 'type = "compressor"\nin = "vapour"',
		'type = "compressor"\nin = "suction"') +
		'\n[unit.exchanger]\ntype = "heat_exchanger"\nhot_in = "liquid"\nhot_out = "cooled"\ncold_in = "vapour"\ncold_out = "suction"\nUA = "0.1 kW/K"\n'
}

fn test_a_liquid_that_warms_its_own_suction_closes_with_one_loop() {
	text := swapped(suction_warmed('liquid'), 'outlet_T = "30 degC"', 'outlet_vapour_fraction = 0')
	l := load(text)!
	sol := l.solve()!
	stands('warmed', l, sol)
	assert l.sheet.nets()!.len == 1
	close('suction', sol.streams['suction'].t, 289.07, 1e-5)
	close('cooled', sol.streams['cooled'].t, 287.313, 1e-5)
	close('evaporator', rate(sol, 'evaporator'), 13968.6, 1e-5)
	close('compressor', rate(sol, 'compressor'), 5054.32, 1e-5)
	// Cut where the condenser makes its liquid, it's an ordinary recycle of heat.
	open := line(text, 'refrigerant', 'P = "12 bar"\nvapour_fraction = 0')
	same('warmed', sol, load(open)!.solve()!)
	// Known on either side of the exchanger.
	for name in ['suction', 'cooled'] {
		same(name, load(swapped(text, 'stream = "liquid"', 'stream = "${name}"'))!.solve()!,
			sol)
	}
}

// Two stages on a mixture, the flash drum's vapour joining between them: what goes round
// parts and meets again, and comes back as it was.
const two_stages = '
format = 11

[components]
names = ["propane", "n-butane"]

[model]
equation = "PR"

[loop.refrigerant]
stream = "liquid"
flow = "1 mol/s"
mole_fractions = { propane = 0.6, n-butane = 0.4 }

[unit."first valve"]
type = "valve"
in = "liquid"
out = "between"
outlet_P = "5 bar"

[unit.drum]
type = "flash_drum"
in = "between"
vapour = "flash"
liquid = "low"
duty = "0 W"

[unit."second valve"]
type = "valve"
in = "low"
out = "cold"
outlet_P = "1.5 bar"

[unit.evaporator]
type = "heater"
in = "cold"
out = "vapour"
outlet_vapour_fraction = 1

[unit."first compressor"]
type = "compressor"
in = "vapour"
out = "warm"
outlet_P = "5 bar"
efficiency = 0.75

[unit.mixer]
type = "mixer"
in = ["warm", "flash"]
out = "both"

[unit."second compressor"]
type = "compressor"
in = "both"
out = "hot"
outlet_P = "14 bar"
efficiency = 0.75

[unit.condenser]
type = "heater"
in = "hot"
out = "liquid"
outlet_vapour_fraction = 0
'

fn test_what_goes_round_may_part_and_meet_again() {
	l := load(two_stages)!
	sol := l.solve()!
	stands('two stages', l, sol)
	same('two stages', sol, load(line(two_stages, 'refrigerant', 'P = "14 bar"\nvapour_fraction = 0'))!.solve()!)
	same('known hot', load(swapped(two_stages, 'stream = "liquid"', 'stream = "hot"'))!.solve()!,
		sol)
	// Known at the drum's liquid, what goes round has to be found from a part of it. It may
	// fail, and then says where else to look.
	load(swapped(two_stages, 'stream = "liquid"', 'stream = "low"'))!.solve() or {
		assert err.msg().contains('a stream that all of it goes through'), err.msg()
	}
}

fn test_a_duty_may_settle_it_where_the_equations_do() {
	text := sheet('fridge')
	// The condenser at a duty.
	cooled := swapped(text, 'outlet_T = "30 degC"', 'duty = "-17 kW"')
	a := load(cooled)!
	sa := a.solve()!
	stands('condenser', a, sa)
	close('liquid', sa.streams['liquid'].t, 297.931, 1e-5)
	close('evaporator', rate(sa, 'evaporator'), 12681.8, 1e-5)
	// Both at duties: the compressor's work must be the difference, and that sets the
	// enthalpy it's done at.
	b := load(swapped(cooled, 'outlet_vapour_fraction = 1', 'duty = "13 kW"'))!
	sb := b.solve()!
	stands('both', b, sb)
	close('work', rate(sb, 'compressor'), 4000.0, 1e-9)
	close('liquid', sb.streams['liquid'].t, 286.2, 1e-4)
}

const hot_water = '
format = 11

[components]
names = ["water"]

[model]
equation = "PR"

[loop.water]
stream = "back"
flow = "1 mol/s"
mole_fractions = { water = 1 }

[unit.pump]
type = "pump"
in = "back"
out = "pushed"
outlet_P = "4 bar"
efficiency = 0.75

[unit.boiler]
type = "heater"
in = "pushed"
out = "warm"
duty = "1 kW"

[unit.radiator]
type = "heater"
in = "warm"
out = "cooled"
outlet_T = "320 K"

[unit.pipe]
type = "valve"
in = "cooled"
out = "back"
outlet_P = "3 bar"
'

fn test_hot_water_round_a_radiator() {
	l := load(hot_water)!
	sol := l.solve()!
	stands('water', l, sol)
	close('back', sol.streams['back'].t, 320.02, 1e-5)
	close('pump', rate(sol, 'pump'), 2.87341, 1e-5)
	close('radiator', rate(sol, 'radiator'), -1002.87, 1e-5)
}

// refused checks a flowsheet that loads and can't be solved: where, and what it says.
fn refused(text string, key string, said string) {
	l := load(text) or {
		assert false, 'not loaded: ${err}'
		return
	}
	if _ := l.solve() {
		assert false, 'solved: ${said}'
	} else {
		if err is FlowsheetError {
			assert err.reason.contains(said), err.reason
			assert err.key == key, '${err.key}: ${err.reason}'
			if key != '' {
				assert text.split_into_lines()[err.line - 1] == '[${key}]', '${err.line}'
			}
		} else {
			assert false, err.msg()
		}
	}
}

fn test_a_loop_left_open_is_refused_with_what_would_settle_it() {
	text := sheet('fridge')
	open_p := 'nothing sets the pressure in the closed loop of valve, evaporator, compressor, condenser: each unit there says only by how much it changes it. Give one the pressure it leaves at, its outlet_P'
	// Every pressure by a difference, whether or not the differences add up to nothing.
	for drop in ['9.5 bar', '9 bar'] {
		refused(swapped(swapped(text, 'outlet_P = "2.5 bar"', 'delta_P = "${drop}"'), 'outlet_P = "12 bar"',
			'delta_P = "9.5 bar"'), 'loop.refrigerant', open_p)
	}
	// Every heat given: two rates, whether or not they're equal and opposite, and any T
	// would nearly do, so rounding would choose the answer.
	for duty in ['-1 kW', '-0.9 kW', '-1.0028734 kW'] {
		refused(swapped(hot_water, 'outlet_T = "320 K"', 'duty = "${duty}"'), 'loop.water',
			'nothing sets the temperature in the closed loop of pump, boiler, radiator, pipe: with every heat in it given, it could run at any. Give one heater the temperature or the vapour fraction it leaves at instead')
	}
	// A unit asked for what it can't do says so in its own words.
	refused(swapped(text, 'outlet_P = "2.5 bar"', 'outlet_P = "15 bar"'), '', "it can't raise 1200000 Pa to 1500000 Pa")
	refused(swapped(sheet('chiller'), '"2 mol/s"', '"1.2 mol/s"'), '', 'its temperatures cross inside it')
	// And what's said is what came of the likeliest start, not of a wild one tried after it,
	// which would have the pump take steam.
	refused(swapped(sheet('steam_cycle'), 'outlet_P = "10 kPa"', 'outlet_P = "9 MPa"'), '',
		"it can't lower 9000000 Pa to 8000000 Pa")
}

// Butane made isobutane, and back again in a second reactor.
const reacting = '
format = 11

[components]
names = ["n-butane", "isobutane"]

[model]
equation = "PR"

[reaction.on]
equation = "n-butane = isobutane"

[reaction.off]
equation = "isobutane = n-butane"

[loop.carrier]
stream = "cool"
flow = "1 mol/s"
mole_fractions = { n-butane = 1 }

[unit.first]
type = "conversion_reactor"
in = "cool"
out = "made"
T = "400 K"
conversions = [{ reaction = "on", key = "n-butane", conversion = 0.5 }]

[unit.second]
type = "conversion_reactor"
in = "made"
out = "undone"
T = "450 K"
conversions = [{ reaction = "off", key = "isobutane", conversion = 1.0 }]

[unit.cooler]
type = "heater"
in = "undone"
out = "cooled"
outlet_T = "350 K"

[unit.blower]
type = "compressor"
in = "cooled"
out = "cool"
outlet_P = "2 bar"
efficiency = 0.8
'

fn test_what_reacts_has_to_react_back() {
	l := load(reacting)!
	sol := l.solve()!
	stands('reacting', l, sol)
	close('made', sol.streams['made'].flows[1], 0.5, 1e-12)
	refused(swapped(reacting, 'conversion = 1.0', 'conversion = 0.9'), 'loop.carrier', 'cool comes back with 0.05 mol/s less N-butane than it left with: nothing may be made or taken in a closed loop')
	// No other guess would put that right, so none is tried.
	load(swapped(reacting, 'conversion = 1.0', 'conversion = 0.9'))!.solve() or {
		if err is FlowsheetError {
			assert err.history[0].residuals.len <= 2, '${err.history[0].residuals.len}'
		}
	}
}

fn test_a_loop_nobody_filled_loads_and_only_its_solve_is_refused() {
	text := sheet('fridge')
	t := table(text, 'loop.refrigerant')
	for format in [9, 10, 11] {
		empty := swapped(swapped(text, t, ''), 'format = 11', 'format = ${format}')
		l := load(empty)!
		assert l.sheet.unfilled().len == 1
		refused(empty, '', 'nothing feeds the loop of valve, evaporator, compressor, condenser, so nothing says what goes round it: a [loop] at one of its streams does')
		// As the application solves it, too.
		mut w := flowsheet.Unwatched{}
		if _ := l.solve_watched(mut w) {
			assert false, 'solved, watched'
		} else {
			assert err.msg().contains('nothing feeds the loop of valve'), err.msg()
		}
	}
	// Before format 9 a file had to be whole to load.
	chiller := sheet('chiller')
	if _ := load(swapped(swapped(chiller, table(chiller, 'loop.refrigerant'), ''), 'format = 11',
		'format = 8'))
	{
		assert false, 'loaded in format 8'
	} else {
		assert err.msg().contains('nothing feeds the loop of'), err.msg()
	}
	assert load(text)!.sheet.unfilled().len == 0
}

// unread checks a file that isn't read: at which key, and what it says.
fn unread(text string, key string, said string) {
	load(text) or {
		if err is FlowsheetError {
			assert err.key == key, '${err.key}: ${err.reason}'
			assert err.reason.contains(said), err.reason
			assert err.line > 0
		} else {
			assert false, err.msg()
		}
		return
	}
	assert false, 'read: ${said}'
}

fn test_a_loop_the_file_gives_wrongly_is_refused_at_its_key() {
	text := sheet('fridge')
	at := 'loop.refrigerant'
	unread(swapped(text, 'format = 11', 'format = 10'), 'loop', 'a closed loop needs format 11 (M16), and this file is format 10')
	unread(swapped(text, 'stream = "liquid"', 'stream = "liqiud"'), '${at}.stream', 'there is no stream liqiud')
	unread(swapped(text, 'stream = "liquid"\n', ''), at, 'stream is missing')
	unread(swapped(text, 'flow = "1 mol/s"', 'flow = "0 mol/s"'), at, 'something has to go round it, not 0 mol/s')
	unread(swapped(text, 'flow = "1 mol/s"', 'flow = "1 mol/s"\nH = "1 kJ/mol"'), '${at}.H',
		'no key H')
	unread(text + '\n[loop.second]\nstream = "hot"\nflow = "1 mol/s"\nmole_fractions = { propane = 1 }\n',
		'loop.second', 'loop refrigerant says what goes round valve, evaporator, compressor, condenser already, at liquid, and hot is the same loop')
	unread(text + '\n[estimate.liquid]\nT = "300 K"\nP = "12 bar"\nflow = "1 mol/s"\nmole_fractions = { propane = 1 }\n',
		'${at}.stream', "liquid has an [estimate] too: a closed loop's first guess is its own T and P")
	// Something's fed to it after all: a make-up, and a purge to go with it.
	fed := swapped(text, 'type = "valve"\nin = "liquid"', 'type = "mixer"\nin = ["liquid", "more"]') +
		'\n[feed.more]\nT = "300 K"\nP = "12 bar"\nflow = "1 mol/s"\nmole_fractions = { propane = 1 }\n'
	unread(swapped(fed, '\nout = "cold"\noutlet_P = "2.5 bar"', '\nout = "cold"'), at, 'liquid')
	// The gas's own line through the chiller is no loop.
	unread(swapped(sheet('chiller'), 'stream = "liquid"', 'stream = "chilled"'), at, 'chilled')
}

fn test_what_would_go_round_mustnt_leave() {
	text := swapped(sheet('fridge'), 'type = "valve"\nin = "liquid"\nout = "cold"\noutlet_P = "2.5 bar"',
		'type = "splitter"\nin = "liquid"\nout = ["cold", "away"]\nfractions = [0.9, 0.1]')
	assert load(text)!.sheet.unfilled().len == 1
	refused(text, '', 'nothing feeds the loop of valve, evaporator, compressor, condenser, and what would go round it leaves by away: feed it, or let nothing out')
}

fn test_a_file_with_loops_writes_itself_back() {
	for name in ['fridge', 'cascade'] {
		l := load(sheet(name))!
		again := load(l.write())!
		assert again.sheet.loops.map(it.name) == l.sheet.loops.map(it.name)
		assert again.write() == l.write()
		assert again.report(again.solve()!).json() == l.report(l.solve()!).json()
	}
}

fn test_a_report_says_what_goes_round_and_what_it_takes() {
	l := load(sheet('chiller'))!
	sol := l.solve()!
	r := l.report(sol)
	assert r.format == 10 && r.loops.len == 1
	x := r.loops[0]
	assert x.name == 'refrigerant' && x.stream == 'liquid' && x.molar_flow == 2.0
	assert x.units == ['valve', 'chiller', 'compressor', 'condenser']
	close('T', x.t, 303.15, 1e-9)
	close('P', x.p, 1.2e6, 1e-9)
	assert x.vapour_fraction == 0.0
	// The exchanger's heat, as the gas gave it: 27.8 mol/s of methane from 20 to 0 °C.
	assert x.energy.map(it.unit) == ['chiller', 'compressor', 'condenser']
	assert x.energy.map(it.name) == ['duty', 'work', 'duty']
	gas, chilled := sol.streams['gas'], sol.streams['chilled']
	close('chiller', x.energy[0].rate, gas.total() * (gas.h - chilled.h), 1e-9)
	assert r.blocks.map(it.loops) == [['refrigerant']]
	assert r.table().contains('solved by Newton, to') && !r.table().contains('finished by'), r.table()
	assert r.table().contains('The closed loop refrigerant: 2.0000 mol/s round valve, chiller, compressor, condenser, at 303.15 K and 12.000 bar in liquid. Its heat and work add up to')
}

// A gas with a recycle of its own through the chiller, and another recycle after it: the
// refrigerant's loop and the first are one block, solved together, and the second is the
// file's method's as ever.
fn test_a_loop_beside_recycles() {
	text := swapped(swapped(sheet('chiller'), 'hot_in = "gas"', 'hot_in = "mixed"'), 'hot_outlet_T = "0 degC"',
		'UA = "1 kW/K"') + '
[unit.mixer]
type = "mixer"
in = ["gas", "back"]
out = "mixed"

[unit.split]
type = "splitter"
in = "chilled"
out = ["on", "round"]
fractions = [0.7, 0.3]

[unit.fan]
type = "compressor"
in = "round"
out = "back"
outlet_P = "20 bar"
efficiency = 0.75

[unit."second mixer"]
type = "mixer"
in = ["on", "again"]
out = "both"

[unit.warmer]
type = "heater"
in = "both"
out = "warm"
outlet_T = "300 K"

[unit."second split"]
type = "splitter"
in = "warm"
out = ["product", "again"]
fractions = [0.8, 0.2]

[solver]
tol = 1e-12
'
	l := load(text)!
	sol := l.solve()!
	assert sol.plan.blocks.filter(it.loops.len > 0).len == 1
	assert sol.history.map(it.solved_by) == ['newton', 'wegstein'], '${sol.history.map(it.solved_by)}'
	assert sol.loops.len == 1 && math.abs(sol.loops[0].sum) <= 1e-4, '${sol.loops[0].sum}'
	same('beside', sol, load(line(text, 'refrigerant', 'T = "30 degC"\nP = "12 bar"'))!.solve()!)
}

// A loop's units may have a model of their own (M7's D16): what crosses to another is
// flashed there again, and the energy that takes is told apart.
fn test_a_loop_across_two_models() {
	text := swapped(swapped(sheet('fridge'), '\n[loop.refrigerant]', '\n[model.other]\nequation = "SRK"\n\n[loop.refrigerant]'),
		'efficiency = 0.75', 'efficiency = 0.75\nmodel = "other"')
	l := load(text)!
	sol := l.solve()!
	assert sol.crossings.len == 2
	x := sol.loops[0]
	jumps := x.energy.filter(it.name == 'model')
	assert jumps.map(it.unit) == ['condenser', 'compressor'] || jumps.map(it.unit) == [
		'compressor',
		'condenser',
	], '${jumps}'
	for c in sol.crossings {
		assert jumps.any(it.rate == c.jump), '${c.jump}'
	}
	assert math.abs(jumps[0].rate) > 1.0 && math.abs(x.sum) <= 1e-6, '${x}'
	same('two models', sol, load(line(text, 'refrigerant', 'T = "30 degC"\nP = "12 bar"'))!.solve()!)
}

// Some of the hot gas goes back by a valve, so the suction is a recycle inside the loop.
const bypass = '
format = 11

[components]
names = ["propane"]

[model]
equation = "PR"

[loop.refrigerant]
stream = "liquid"
flow = "1 mol/s"
mole_fractions = { propane = 1 }

[unit.valve]
type = "valve"
in = "liquid"
out = "cold"
outlet_P = "2.5 bar"

[unit.evaporator]
type = "heater"
in = "cold"
out = "gas"
outlet_vapour_fraction = 1

[unit.mixer]
type = "mixer"
in = ["gas", "back"]
out = "suction"

[unit.compressor]
type = "compressor"
in = "suction"
out = "hot"
outlet_P = "12 bar"
efficiency = 0.75

[unit.split]
type = "splitter"
in = "hot"
out = ["on", "round"]
fractions = [0.9, 0.1]

[unit.let_down]
type = "valve"
in = "round"
out = "back"
outlet_P = "2.5 bar"

[unit.condenser]
type = "heater"
in = "on"
out = "liquid"
outlet_T = "30 degC"
'

// Closed to less than usual, what a loop's streams leave open is allowed for: its flows
// come back, and its heat and work add up, to what the tolerance asked for leaves.
fn test_a_loosely_closed_loop_still_stands() {
	warmed := swapped(suction_warmed('liquid'), 'outlet_T = "30 degC"', 'outlet_vapour_fraction = 0')
	for name, text in {
		'fridge': sheet('fridge')
		'warmed': warmed
		'stages': two_stages
		'bypass': bypass
	} {
		tight := load(text)!.solve()!
		for tol in ['0.2', '1e-1', '1e-2', '1e-4'] {
			sol := load(text + '\n[solver]\ntol = ${tol}\n')!.solve()!
			assert sol.streams.len == tight.streams.len
			for stream, x in tight.streams {
				assert math.abs(sol.streams[stream].t - x.t) <= 100.0 * tol.f64() * x.t, '${name} ${tol} ${stream}'
			}
		}
	}
}

// How many of Newton's steps each takes from its own first guess, which can't grow: a
// guess that's exact takes none. And from a neighbour's answer, fewer than from cold.
fn test_a_loop_closes_in_few_steps() {
	for name, text in {
		'0 fridge':  sheet('fridge')
		'0 chiller': sheet('chiller')
		'0 cascade': sheet('cascade')
		'0 steam':   sheet('steam_cycle')
		'0 stages':  two_stages
		'1 warmed':  swapped(suction_warmed('liquid'), 'outlet_T = "30 degC"', 'outlet_vapour_fraction = 0')
		'3 bypass':  bypass
		'1 water':   hot_water
	} {
		n := load(text)!.solve()!.history[0].iterations
		assert n <= name.int(), '${name}: ${n}'
	}
	both := swapped(swapped(sheet('fridge'), 'outlet_T = "30 degC"', 'duty = "-17 kW"'), 'outlet_vapour_fraction = 1',
		'duty = "13 kW"')
	last := load(both)!.solve()!
	next := load(swapped(both, '"13 kW"', '"13.02 kW"'))!
	cold, warm := next.solve()!, next.solve_from(last: last)!
	same('warm', warm, cold)
	assert warm.history[0].iterations < cold.history[0].iterations
}
