// M16 step 8: a closed loop varied. A specification sizes one, a study and an
// optimisation take its flow, and their derivatives are held to differences.
module study

import flowsheet
import math
import os
import quantity

fn loop_sheet(name string) string {
	return os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', '${name}.toml')) or {
		panic(err)
	}
}

fn with_text(text string, old string, new string) string {
	assert text.count(old) == 1, '${old}: ${text.count(old)} times'
	return text.replace(old, new)
}

fn tightly(l flowsheet.Loaded) flowsheet.Loaded {
	return flowsheet.Loaded{
		...l
		params: flowsheet.SolveParams{
			...l.params
			tol: sensitivity_tol
		}
	}
}

fn spec(until string, between string) string {
	return '\n[spec.size]\nvary = "loop.refrigerant.flow"\nbetween = [${between}]\nuntil = "${until}"\n'
}

fn worth_of(l flowsheet.Loaded, sol flowsheet.Solution, text string) f64 {
	return l.value(l.expression(text) or { panic(err) }, sol) or { panic(err) }
}

fn test_a_specification_sizes_a_loop() {
	// 10 kW from the cold side: the duty is the flow's, so it's the flow at 1 mol/s over it.
	text := loop_sheet('fridge')
	one := flowsheet.load_text(text)!
	per_mole := worth_of(one, one.solve()!, 'evaporator.duty')
	l := flowsheet.load_text(text + spec('evaporator.duty = 10 kW', '"0.1 mol/s", "5 mol/s"'))!
	sol := l.solve()!
	found := sol.specs[0].value
	assert math.abs(found - 1e4 / per_mole) <= 1e-9, '${found}'
	assert math.abs(found - 0.831933) <= 1e-6, '${found}'
	assert sol.history[0].solved_by == 'newton', sol.history[0].solved_by
	assert math.abs(sol.loops[0].flow - found) <= 1e-15
	assert math.abs(sol.streams['hot'].total() - found) <= 1e-12
	// A target of nothing is met to a part of what the loop carries, as it's fed nothing.
	zero := flowsheet.load_text(text +
		'\n[spec.size]\nvary = "unit.condenser.outlet_T"\nbetween = ["10 degC", "30 degC"]\nuntil = "evaporator.duty - 13 kW = 0 W"\n')!
	cold := zero.solve()!
	assert math.abs(worth_of(zero, cold, 'evaporator.duty') - 13e3) <= 1e-4
	assert math.abs(cold.specs[0].value - 295.3615) <= 1e-4, '${cold.specs[0].value}'
}

// The chiller's flow for a suction 6 K above boiling. A start at 2 mol/s or over leaves
// the suction wet, where its T doesn't move with the flow and Newton's step has nothing to
// go by; and below 1.6 mol/s or so there's no chiller at all, the propane too little.
fn test_a_specification_is_met_from_where_nothing_moves() {
	text := loop_sheet('chiller')
	for start, by in {
		'1.65': 'newton'
		'2':    'nested'
		'2.4':  'nested'
		'2.8':  'nested'
	} {
		l := flowsheet.load_text(with_text(text, '"2 mol/s"', '"${start} mol/s"') +
			spec('suction.T = 260 K', '"0.5 mol/s", "10 mol/s"'))!
		sol := l.solve()!
		assert math.abs(sol.specs[0].value - 1.6834) <= 1e-4, '${start}: ${sol.specs[0].value}'
		assert math.abs(sol.streams['suction'].t - 260.0) <= 1e-6, start
		assert sol.history[0].solved_by == by, '${start}: ${sol.history[0].solved_by}'
	}
	// From 2.4 the first step down, 1.925, is wet still, the next, 1.45, has its suction at
	// 288 K, and the one after has no chiller: 290 K is between those two.
	edge := flowsheet.load_text(with_text(text, '"2 mol/s"', '"2.4 mol/s"') +
		spec('suction.T = 290 K', '"0.5 mol/s", "10 mol/s"'))!.solve()!
	assert math.abs(edge.specs[0].value - 1.4347) <= 1e-4, '${edge.specs[0].value}'
	// Every pass is told, those of the values with no chiller too; and those aren't gone
	// over from every guess again each time, which would take 82.
	passes, tries := edge.history[0].residuals.len, edge.history[0].spec_residuals.len
	assert passes > tries && passes <= 16, '${passes} passes, ${tries} tries'
	l := flowsheet.load_text(text + spec('suction.T = 200 K', '"0.5 mol/s", "10 mol/s"'))!
	if _ := l.solve() {
		assert false, 'a suction at 200 K'
	} else {
		msg := err.msg()
		assert msg.contains('its target is out of reach: with loop.refrigerant.flow from'), msg
		assert msg.contains("in the rest of its range the loop can't be closed: chiller: its temperatures cross inside it"), msg
	}
	// It's looked for from the file's value, not from where Newton's method left it.
	left := flowsheet.load_text(with_text(text, '"2 mol/s"', '"1.65 mol/s"') +
		spec('suction.T = 200 K', '"0.5 mol/s", "10 mol/s"'))!
	if _ := left.solve() {
		assert false, 'a suction at 200 K'
	} else {
		assert err.msg().contains('never 200 K (at 9 values)'), err.msg()
	}
}

// Each value's loop is closed from the last one's, which is nearer than a guess where the
// guess isn't exact: 18 of Newton's steps without that.
fn test_each_value_is_closed_from_the_last() {
	text := with_text(with_text(loop_sheet('fridge'), 'outlet_T = "30 degC"', 'duty = "-17 kW"'),
		'outlet_vapour_fraction = 1', 'duty = "13 kW"') +
		spec('(hot.F - 1 mol/s)^2 = 0.04 mol^2/s^2', '"0.9 mol/s", "1.3 mol/s"')
	sol := flowsheet.load_text(text)!.solve()!
	assert math.abs(sol.specs[0].value - 1.2) <= 1e-6, '${sol.specs[0].value}'
	assert sol.history[0].solved_by == 'nested', sol.history[0].solved_by
	assert sol.history[0].iterations <= 9, '${sol.history[0].iterations}'
}

// But the last one's may be no start at all: with the valve's pressure climbing 4 bar at a
// time and the compressor's 3 bar above it, the last value's liquid is below what the valve
// is now asked for. Then it's closed from its own guess.
fn test_a_value_the_last_ones_answer_is_no_start_for() {
	text := with_text(with_text(loop_sheet('fridge'), 'outlet_P = "2.5 bar"', 'outlet_P = "1 bar"'),
		'outlet_P = "12 bar"', 'delta_P = "3 bar"') +
		'\n[spec.climb]\nvary = "unit.valve.outlet_P"\nbetween = ["1 bar", "17 bar"]\nuntil = "(cold.P - 1 bar)^2 = 100 bar^2"\n'
	sol := flowsheet.load_text(text)!.solve()!
	assert math.abs(sol.specs[0].value - 11e5) <= 1e-1, '${sol.specs[0].value}'
	assert math.abs(sol.streams['liquid'].p - 14e5) <= 1e-1, '${sol.streams['liquid'].p}'
}

// What goes round may change what it is, not only how much: a mixture given by each
// compound's flow, one of them varied. The more propane the colder the valve makes it, till
// it no longer all condenses at 320 K, and then it's warmer: the coldest of the values
// tried is at 0.95 mol/s and the warmest at 2, each as a flowsheet with that much in it.
fn test_a_mixture_changes_as_its_varied() {
	text := with_text(with_text(with_text(with_text(loop_sheet('fridge'), 'names = ["propane"]',
		'names = ["propane", "n-butane"]'), 'flow = "1 mol/s"\nmole_fractions = { propane = 1 }',
		'molar_flows = { propane = "0.6 mol/s", "n-butane" = "0.4 mol/s" }'), 'outlet_vapour_fraction = 1',
		'outlet_T = "300 K"'), 'outlet_T = "30 degC"', 'outlet_T = "320 K"')
	vary := '\n[spec.mix]\nvary = "loop.refrigerant.molar_flows.propane"\nbetween = ["0.1 mol/s", "2 mol/s"]\n'
	sol := flowsheet.load_text(text + vary + 'until = "cold.T = 268 K"\n')!.solve()!
	alone := flowsheet.load_text(with_text(text, '"0.6 mol/s"', '"${sol.specs[0].value} mol/s"'))!.solve()!
	assert math.abs(alone.streams['cold'].t - 268.0) <= 1e-6, '${alone.streams['cold'].t}'
	if _ := flowsheet.load_text(text + vary + 'until = "cold.T = 265 K"\n')!.solve() {
		assert false, 'a valve that cools to 265 K'
	} else {
		for much in ['0.95', '2'] {
			end := flowsheet.load_text(with_text(text, '"0.6 mol/s"', '"${much} mol/s"'))!.solve()!
			said := quantity.said(end.streams['cold'].t, .temperature)
			assert err.msg().contains(said), '${much} mol/s: ${said}: ${err.msg()}'
		}
	}
}

// What Newton's step can say nothing of from where it starts is looked for each way, in
// steps, so a target the bounds are both short of isn't missed: (F − 2)²(6 − F) is 8 at its
// top, between them, and flat at the start.
fn test_a_target_that_both_bounds_fall_short_of() {
	text := with_text(loop_sheet('fridge'), '"1 mol/s"', '"2 mol/s"') +
		spec('(hot.F - 2 mol/s)^2 * (6 mol/s - hot.F) = 7 mol^3/s^3', '"1.9 mol/s", "10 mol/s"')
	sol := flowsheet.load_text(text)!.solve()!
	f := sol.specs[0].value
	assert math.abs((f - 2.0) * (f - 2.0) * (6.0 - f) - 7.0) <= 1e-6, '${f}'
	assert f > 2.0 && f < 6.0
	assert sol.history[0].solved_by == 'nested', sol.history[0].solved_by
}

// Every heat given leaves hot water's temperature open; a specification on one of them
// that says what it should be closes it, with a first guess near enough.
fn test_a_specification_may_be_what_settles_a_loop() {
	text := 'format = 11

[components]
names = ["water"]

[model]
equation = "PR"

[loop.water]
stream = "back"
flow = "1 mol/s"
mole_fractions = { water = 1 }
T = "320 K"
P = "3 bar"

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
duty = "-0.9 kW"

[unit.pipe]
type = "valve"
in = "cooled"
out = "back"
outlet_P = "3 bar"
'
	open := flowsheet.load_text(text)!
	if _ := open.solve() {
		assert false, 'closed with every heat given'
	}
	l := flowsheet.load_text(text +
		'\n[spec.warm]\nvary = "unit.radiator.duty"\nbetween = ["-2 kW", "0 kW"]\nuntil = "back.T = 330 K"\n')!
	sol := l.solve()!
	assert math.abs(sol.streams['back'].t - 330.0) <= 1e-6
	// What the pump puts in and the boiler, the radiator takes out.
	assert math.abs(sol.specs[0].value + 1000.0 + worth_of(l, sol, 'pump.work')) <= 1e-5
	// Begun at its answer, met at the first pass, it's the specification that settles it
	// still.
	warm := '\n[spec.warm]\nvary = "unit.radiator.duty"\nbetween = ["-2 kW", "0 kW"]\nuntil = "back.T = 330 K"\n'
	there := with_text(with_text(text, 'duty = "-0.9 kW"', 'duty = "${sol.specs[0].value} W"'),
		'T = "320 K"', 'T = "330 K"')
	again := flowsheet.load_text(there + warm)!.solve()!
	assert again.history[0].iterations == 0 && math.abs(again.streams['back'].t - 330.0) <= 1e-6, '${again.history[0].iterations}'
	// One that can't be met says so, not that the loop's open: without it, it is.
	far := flowsheet.load_text(text +
		warm.replace('"-2 kW", "0 kW"', '"-0.95 kW", "-0.85 kW"'))!
	if _ := far.solve() {
		assert false, 'met with a duty that leaves heat over'
	} else {
		assert !err.msg().contains('nothing sets the temperature'), err.msg()
	}
}

// A first guess is no input: no answer depends on it, so it's in no list of what can be
// varied, and asking for it says why.
fn test_a_first_guess_is_not_varied() {
	l := flowsheet.load_text(with_text(loop_sheet('fridge'), 'flow = "1 mol/s"\n', 'flow = "1 mol/s"\nT = "300 K"\nP = "12 bar"\n'))!
	assert l.inputs().filter(it.table == 'loop').map(it.key) == [
		'loop.refrigerant.mole_fractions.propane',
		'loop.refrigerant.flow',
	], '${l.inputs().map(it.key)}'
	for key in ['loop.refrigerant.T', 'loop.refrigerant.P'] {
		if _ := l.input(key) {
			assert false, key
		} else {
			assert err.msg().contains("it's a first guess, which no answer depends on"), err.msg()
		}
	}
	// What does go round, given in another way, is.
	kg := flowsheet.load_text(with_text(loop_sheet('fridge'), 'flow = "1 mol/s"', 'flow = "0.044 kg/s"'))!
	made := kg.with([kg.input('loop.refrigerant.flow')!], [0.088])!
	assert math.abs(made.sheet.loops[0].total() - 2.0 * kg.sheet.loops[0].total()) <= 1e-15
	assert kg.sheet.loops[0].total() < 1.0
	// But something has to.
	for much in [0.0, -1.0, math.nan()] {
		if _ := l.with([l.input('loop.refrigerant.flow')!], [much]) {
			assert false, '${much} goes round'
		} else {
			assert err.msg().contains('something has to go round it') || err.msg().contains('flow'), err.msg()
		}
	}
}

fn test_a_study_of_what_goes_round() {
	text := loop_sheet('chiller') + '
[study.flow]
vary = [{ key = "loop.refrigerant.flow", from = "1.4 mol/s", to = "2.4 mol/s", points = 6 }]
report = { suction = "suction.T", work = "compressor.work", duty = "condenser.duty" }
sensitivities = { outputs = ["suction", "work"], inputs = ["loop.refrigerant.flow", "feed.gas.T"] }
'
	l := flowsheet.load_text(text)!
	r := run(l, l.studies[0], workers: 2)
	assert r.points.len == 6
	mut failed := 0
	for p in r.points {
		flow := p.inputs[0]
		cold := flowsheet.load_text(with_text(text, '"2 mol/s"', '"${flow} mol/s"'))!
		if p.status == .failed {
			failed++
			assert p.error.contains('its temperatures cross inside it'), p.error
			continue
		}
		sol := cold.solve()!
		for k, name in ['suction.T', 'compressor.work', 'condenser.duty'] {
			want := worth_of(cold, sol, name)
			assert math.abs(p.outputs[k] - want) <= 1e-8 * math.abs(want), '${flow}: ${name} ${p.outputs[k]}, not ${want}'
		}
		assert p.derivatives.len == 4 && p.derivatives.all(it.source == .exact), '${flow}: ${p.derivatives}'
		// A wet suction is at its boiling point whatever goes round.
		if flow > 1.7 {
			assert math.abs(p.derivatives[0].value) <= 1e-9
		} else {
			assert p.derivatives[0].value < -10.0
		}
	}
	assert failed == 1, '${failed}'
}

// Each number of each flowsheet with a loop, its derivatives against differences of the
// whole solved again: every kind of unit's, through an exchanger, and a loop's flow.
fn test_every_derivative_round_a_loop() {
	mut checked, mut worst, mut at := 0, 0.0, ''
	sized := loop_sheet('fridge') + spec('evaporator.duty = 10 kW', '"0.1 mol/s", "5 mol/s"')
	for name, text in {
		'fridge':      loop_sheet('fridge')
		'sized':       sized
		'chiller':     loop_sheet('chiller')
		'dry':         with_text(loop_sheet('chiller'), '"2 mol/s"', '"1.65 mol/s"')
		'cascade':     loop_sheet('cascade')
		'steam_cycle': loop_sheet('steam_cycle')
	} {
		l := tightly(flowsheet.load_text(text)!)
		sol := l.solve()!
		mut names := []string{}
		for i, u in l.sheet.units {
			for o in u.outlets {
				names << ['F', 'T', 'P', 'h'].map("'${o}'.${it}")
			}
			names << sol.units[i].energy.map("'${u.unit.name}'.${it.name}")
		}
		exprs := names.map(l.expression(it)!)
		loops := l.inputs().filter(it.table == 'loop').map(it.key)
		assert loops.any(it.ends_with('.flow')) && !loops.any(it.ends_with('.T') || it.ends_with('.P')), '${loops}'
		for input in l.inputs() {
			if input.key in l.specs.map(it.input.key) || input.path.starts_with('mole_fractions') {
				continue
			}
			got := l.slopes(sol, [input], exprs)!
			by := differences(l, sol, exprs, names, input, sensitivity_step * math.abs(input.value),
				.both).by
			for k, s in got[0] {
				what := '${name}: ${names[k]} by ${input.key}'
				assert s.reason == '', '${what}: ${s.reason}'
				if by[k].reason != '' || s.notes.len > 0 {
					continue
				}
				size := math.max(math.abs(by[k].value), math.max(1.0, math.abs(worth_of(l, sol,
					names[k]))) / math.abs(input.value))
				gap := math.abs(s.value - by[k].value)
				assert gap <= by[k].error + 1e-7 * size, '${what}: ${s} against ${by[k]}'
				checked++
				if gap / size > worst {
					worst, at = gap / size, what
				}
			}
		}
	}
	println('${checked} derivatives, ${worst:.1e} apart at most, ${at}')
	assert checked >= 400, '${checked}'
}

// The work of cooling the gas, least over the propane's flow: more than enough costs work,
// and too little can't do it, so the least is where the suction is as hot as it's let be.
fn test_an_optimisation_over_what_goes_round() {
	text := with_text(loop_sheet('chiller'), '"2 mol/s"', '"1.65 mol/s"') + '
[optimize.least]
minimize = "compressor.work"
vary = [{ key = "loop.refrigerant.flow", between = ["1.6 mol/s", "1.9 mol/s"] }]
subject_to = ["suction.T <= 260 K"]
'
	l := flowsheet.load_text(text)!
	got := optimize(l, l.optimizations[0])
	assert got.ok, got.error
	assert math.abs(got.inputs[0] - 1.6834) <= 1e-4, '${got.inputs}'
}
