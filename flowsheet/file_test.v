// The file format (exit criterion 6, and the rest of criterion 1): a file builds
// the same flowsheet as code does, loading, writing and loading again changes
// nothing, every wrong value is refused with its line and reason and with
// suggestions for a misspelt name, and fuzzed files never panic.
import components
import flowsheet { Flowsheet, FlowsheetError, Loaded, Section, Solution, Unit }
import math
import os
import thermo

const db = components.load_default() or { panic(err) }

fn read_flowsheet(name string) string {
	path := os.join_path(@VMODROOT, 'testdata', 'flowsheets', name)
	return os.read_file(path) or { panic(err) }
}

fn reference_text() string {
	return read_flowsheet('reference.toml')
}

fn load(text string) !Loaded {
	return flowsheet.load_text(text, db: db)!
}

// same_numbers asserts that two solutions are the same to the last bit.
fn same_numbers(a Solution, b Solution, at string) {
	assert a.streams.len == b.streams.len, at
	for name, x in a.streams {
		y := b.streams[name] or { panic('${at}: no ${name}') }
		assert x.t == y.t && x.p == y.p && x.h == y.h && x.flows == y.flows, '${at}: ${name}'
	}
}

fn test_a_file_builds_what_code_builds() {
	// The same flowsheet in V, unit by unit: every stream is the same to the last
	// bit, since nothing about a file should change a number.
	l := load(reference_text())!
	fl := db.fluid(.pr, ['methane', 'ethane', 'propane', 'n-butane', 'n-pentane'])!
	mut f := Flowsheet{}
	z := [0.7, 0.1, 0.08, 0.07, 0.05]
	mut flows := []f64{}
	for x in z {
		flows << x * 100.0
	}
	f.add_feed('feed', flowsheet.feed_tp(fl, flows, 300.0, 30e5)!)!
	f.add_unit(flowsheet.new_mixer('mixer', 2)!, {
		'in1': 'feed'
		'in2': 'recycle'
		'out': 'mixed'
	})!
	f.add_unit(flowsheet.new_heater('cooler', mode: .outlet_t, value: 230.0)!, {
		'in':  'mixed'
		'out': 'cold'
	})!
	f.add_unit(flowsheet.new_flash_drum('drum', mode: .duty, value: 0.0)!, {
		'in1':    'cold'
		'vapour': 'gas'
		'liquid': 'liquid'
	})!
	f.add_unit(flowsheet.new_splitter('split', [0.5, 0.5])!, {
		'in':   'liquid'
		'out1': 'back'
		'out2': 'on'
	})!
	f.add_unit(flowsheet.new_pump('pump', mode: .outlet_p, value: 31e5, efficiency: 0.75)!, {
		'in':  'back'
		'out': 'recycle'
	})!
	f.add_unit(flowsheet.new_valve('valve', mode: .outlet_p, value: 5e5)!, {
		'in':  'on'
		'out': 'let down'
	})!
	f.add_unit(flowsheet.new_flash_drum('second', mode: .duty, value: 0.0)!, {
		'in1':    'let down'
		'vapour': 'flash gas'
		'liquid': 'product'
	})!
	same_numbers(l.solve()!, f.solve(fl)!, 'file and code')
}

// every_unit has one of each unit type, each specified a different way from
// the reference flowsheet.
const every_unit = read_flowsheet('every_unit.toml')

fn test_every_unit_type_loads_and_solves() {
	l := load(every_unit)!
	assert l.sheet.units.len == 9
	assert l.params.method == .direct && l.params.tol == 1e-8
	assert l.params.max_iterations == 200 && l.params.tears == ['back']
	assert l.params.estimates['back'].t == 300.0
	// The model is what the file says: SRK, with its one kᵢⱼ set by hand.
	cas := ['74-82-8', '74-98-6', '109-66-0']
	mine := db.fluid(.srk, cas,
		kij:       false
		overrides: [components.Kij{
			cas1: cas[0]
			cas2: cas[1]
			k:    0.01
		}]
	)!
	assert flowsheet.feed_tp(mine, [1.0, 1.0, 1.0], 250.0, 20e5)!.h == flowsheet.feed_tp(l.fluid, [
		1.0,
		1.0,
		1.0,
	], 250.0, 20e5)!.h
	s := l.solve()!
	// The duty is what the file says.
	warm := s.units.filter(it.name == 'warm')[0].energy[0].rate
	assert math.abs(warm + 10e3) <= 1e-5, '${warm}'
	assert s.plan.blocks.filter(it.tears.len > 0)[0].tears == ['back']
	// The kij override reached the model, and the units their specifications.
	assert s.streams['eased'].p == 4.5e5
	assert s.streams['top'].p == 2e5 && s.streams['top'].t == 290.0
	assert s.streams['lifted'].p == 12e5
	assert math.abs(s.streams['warmed'].p - 19.5e5) <= 1e-6
	assert math.abs(s.streams['turned'].p - 7.5e5) <= 1e-6
	// 25% of what the separator's rich outlet carries goes back.
	assert math.abs(s.streams['back'].total() - 0.25 * s.streams['eased'].total()) <= 1e-7
	// In the second feed, 1800 kg/h is half a kg/s, half of it each compound.
	mw := l.fluid.model.components()
	oil := l.sheet.feeds[1].stream
	assert math.abs(oil.flows[1] - 0.25 / mw[1].mw) <= 1e-10
	assert math.abs(oil.flows[2] - 0.25 / mw[2].mw) <= 1e-10
	assert oil.flows[0] == 0.0 && oil.t == 300.15 && oil.beta == 0.0
}

// stream_flows loads a feed of four bases into one flowsheet.
fn with_feed(lines string) string {
	base := reference_text()
	head := base.all_before('[feed.feed]')
	tail := '[unit.mixer]' + base.all_after('[unit.mixer]')
	return '${head}[feed.feed]\nT = "300 K"\nP = "30 bar"\n${lines}\n\n${tail}'
}

fn test_each_basis_gives_the_same_flows() {
	// One mixture stated four ways (D9), with the molar masses from the file's own
	// fluid: methane and n-pentane, as moles of 0.75 and 0.25, say.
	l := load(reference_text())!
	mw := l.fluid.model.components().map(it.mw)
	mole := [0.75, 0.0, 0.0, 0.0, 0.25]
	f := 8.0 // mol/s
	mut mass := 0.0
	for i, x in mole {
		mass += x * mw[i]
	}
	kg := f * mass
	m0, m4 := 0.75 * mw[0] / mass, 0.25 * mw[4] / mass
	texts := [
		'flow = "8 mol/s"\nmole_fractions = { methane = 0.75, n-pentane = 0.25 }',
		'flow = "${kg} kg/s"\nmole_fractions = { methane = 0.75, n-pentane = 0.25 }',
		'flow = "8 mol/s"\nmass_fractions = { methane = ${m0}, n-pentane = ${m4} }',
		'flow = "${kg} kg/s"\nmass_fractions = { methane = ${m0}, n-pentane = ${m4} }',
		'molar_flows = { methane = "6 mol/s", n-pentane = "2 mol/s" }',
		'mass_flows = { methane = "${6.0 * mw[0]} kg/s", n-pentane = "${2.0 * mw[4]} kg/s" }',
	]
	for t in texts {
		s := load(with_feed(t))!.sheet.feeds[0].stream
		for i, want in [6.0, 0.0, 0.0, 0.0, 2.0] {
			assert math.abs(s.flows[i] - want) <= 1e-12, '${t}: ${i}: ${s.flows[i]}'
		}
	}
	// Fractions a little off 1 are taken as they stand, shared out of the flow.
	off := load(with_feed('flow = "8 mol/s"\nmole_fractions = { methane = 0.7500004, n-pentane = 0.25 }'))!
	assert math.abs(off.sheet.feeds[0].stream.total() - 8.0) <= 1e-12
	// Each state a feed can be given by (D2).
	for t in [
		'[feed.feed]\nP = "30 bar"\nH = "-90 kJ/mol"\n',
		'[feed.feed]\nT = "230 K"\nvapour_fraction = 0.5\n',
		'[feed.feed]\nP = "30 bar"\nvapour_fraction = "50 %"\n',
	] {
		text := reference_text().replace('[feed.feed]\nT = "300 K"\nP = "30 bar"\n', t)
		assert text != reference_text()
		load(text)!
	}
}

fn test_load_write_load_is_the_same_flowsheet() {
	// Criterion 6. Writing is a fixed point after the first, and the flowsheet
	// solves to the same numbers exactly, in the units the file used.
	for text in [reference_text(), every_unit] {
		a := load(text)!
		written := a.write()
		b := load(written)!
		assert b.write() == written
		same_numbers(a.solve()!, b.solve()!, 'written')
		assert b.params.method == a.params.method && b.params.tol == a.params.tol
		assert b.params.tears == a.params.tears
		assert b.params.max_iterations == a.params.max_iterations
		assert b.params.estimates.len == a.params.estimates.len
		assert b.sheet.units.len == a.sheet.units.len
		assert written.starts_with('format = 1\n')
	}
	written := load(every_unit)!.write()
	assert written.contains('[unit.share]')
	assert written.contains('fractions = ["25 %", "75 %"]')
	assert written.contains('flow = "1800 kg/h"')
	assert written.contains('T = "27 degC"')
}

// refused asserts that a file fails as a bad file, with this line and reason.
fn refused(text string, line int, key string, want string, suggestion string) {
	load(text) or {
		assert err is FlowsheetError, err.msg()
		e := err as FlowsheetError
		assert e.line == line, 'line ${e.line}, not ${line}: ${err.msg()}'
		assert e.key == key, 'key ${e.key}, not ${key}: ${err.msg()}'
		assert e.reason.contains(want), err.msg()
		if suggestion != '' {
			assert suggestion in e.suggestions, err.msg()
			assert err.msg().contains('did you mean'), err.msg()
		}
		return
	}
	assert false, 'accepted: ${want}'
}

// lined is the 1-based line of the first occurrence of a text in the reference.
fn lined(text string) int {
	return reference_text().all_before(text).count('\n') + 1
}

fn sub(a string, b string) string {
	t := reference_text()
	assert t.count(a) == 1, a
	return t.replace(a, b)
}

fn test_a_wrong_field_is_refused_with_its_line_and_reason() {
	feed := '[feed.feed]\n'
	// The format.
	refused(sub('format = 1', 'format = 12'), lined('format = 1'), 'format', 'reads format 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 or 11, not 12',
		'')
	refused(sub('format = 1', 'format = "1"'), lined('format = 1'), 'format', 'a whole number',
		'')
	refused(sub('format = 1', 'format = 1.5'), lined('format = 1'), 'format', 'a whole number',
		'')
	refused(sub('format = 1\n', ''), 0, '', 'format is missing', '')
	// Components.
	names := lined('names =')
	refused(sub('"n-pentane"]', '"n-pentan"]'), names, 'components.names', 'no compound n-pentan',
		'N-pentane (109-66-0)')
	refused(sub('["methane", "ethane", "propane", "n-butane", "n-pentane"]', '[]'), lined('[components]'),
		'components.names', 'at least one component', '')
	refused(sub('"ethane", ', '"methane", '), names, 'components.names', 'listed twice', '')
	refused(sub('names = [', 'nmaes = ['), lined('[components]'), 'components', 'names is missing',
		'')
	refused(sub('[model]\n', 'color = "blue"\n\n[model]\n'), names + 2, 'components.color', 'no key color',
		'')
	// The model.
	eq := lined('equation =')
	refused(sub('equation = "PR"', 'equation = "Pr"'), eq, 'model.equation', 'no equation Pr',
		'PR')
	refused(sub('equation = "PR"', 'equation = 1'), eq, 'model.equation', 'should be a string',
		'')
	refused(sub('equation = "PR"', 'equation = "PR"\nalpha = "soave"'), eq + 1, 'model.alpha',
		'no alpha soave', '')
	refused(sub('equation = "PR"', 'equation = "PR"\nkij = "yes"'), eq + 1, 'model.kij', 'true or false',
		'')
	refused(sub('equation = "PR"', 'equation = "SRK"\nalpha = "mathias_copeman"'), eq, 'model.equation',
		'fitted for PR', '')
	refused(sub('equation = "PR"', 'equation = "PR"\nkij_overrides = [{ a = "methane", b = "ethan", k = 0.1 }]'),
		eq + 1, 'model.kij_overrides[0].b', 'ethan is not one of the components', 'ethane')
	refused(sub('equation = "PR"', 'equation = "PR"\nequaton = "SRK"'), eq + 1, 'model.equaton',
		'no key equaton', 'equation')
	// The solver.
	m := lined('method =')
	refused(sub('method = "wegstein"', 'method = "wegstien"'), m, 'solver.method', 'no method wegstien',
		'wegstein')
	refused(sub('method = "wegstein"', 'tol = -1.0'), m, 'solver.tol', 'a tolerance of', '')
	refused(sub('method = "wegstein"', 'max_iterations = 0'), m, 'solver.max_iterations', '0 iterations',
		'')
	refused(sub('method = "wegstein"', 'max_iterations = 2.5'), m, 'solver.max_iterations', 'a whole number',
		'')
	refused(sub('method = "wegstein"', 'tears = ["nothing"]'), 0, '', 'tear nothing is not a stream',
		'')
	// A feed.
	t := lined('T = "300 K"')
	refused(sub('T = "300 K"', 'T = 300'), t, 'feed.feed.T', 'needs a unit', '')
	refused(sub('T = "300 K"', 'T = "300"'), t, 'feed.feed.T', 'needs a unit', '')
	refused(sub('T = "300 K"', 'T = "300 k"'), t, 'feed.feed.T', 'no unit k', 'K')
	refused(sub('T = "300 K"', 'T = "30 bar"'), t, 'feed.feed.T', 'is a unit of pressure', '')
	refused(sub('T = "300 K"', 'T = "-300 degC"'), t, 'feed.feed.T', 'absolute zero', '')
	refused(sub('T = "300 K"', 'Temp = "300 K"'), lined(feed), 'feed.feed', 'a feed needs T and P',
		'')
	refused(sub('T = "300 K"', 'T = "300 K"\nH = "1 kJ/mol"'), lined(feed), 'feed.feed', 'a feed needs T and P',
		'')
	refused(sub('P = "30 bar"', 'H = "1 kJ/mol"'), lined(feed), 'feed.feed', 'a feed needs T and P',
		'')
	refused(sub('T = "300 K"\nP = "30 bar"', 'H = "1 kJ/mol"\nvapour_fraction = 0.5'), lined(feed),
		'feed.feed', 'a feed needs T and P', '')
	refused(sub('T = "300 K"', 'T = "300 K"\nnotes = "hot"'), t + 1, 'feed.feed.notes', 'no key notes',
		'')
	refused(sub('flow = "100 mol/s"', 'flow = "100 W"'), lined('flow ='), 'feed.feed.flow', 'is a unit of power',
		'')
	refused(sub('flow = "100 mol/s"\n', ''), lined(feed), 'feed.feed', 'flow is missing', '')
	fractions := lined('mole_fractions')
	refused(sub('methane = 0.7', 'methane = 0.8'), fractions, 'feed.feed.mole_fractions', 'they sum to',
		'')
	refused(sub('methane = 0.7', 'methan = 0.7'), fractions, 'feed.feed.mole_fractions', 'methan is not one of the components',
		'methane')
	refused(sub('mole_fractions', 'mole_fraction'), lined(feed), 'feed.feed', 'a specification is missing',
		'')
	refused(sub('flow = "100 mol/s"', 'flow = "100 mol/s"\nmolar_flows = { methane = "1 mol/s" }'),
		fractions, 'feed.feed.molar_flows', 'give only one of', '')
	refused(sub('methane = 0.7', 'methane = "x"'), fractions, 'feed.feed.mole_fractions', 'not a number',
		'')
	refused(sub('P = "30 bar"', 'P = "-5 bar"'), lined('P = "30 bar"'), 'feed.feed.P', 'not above zero',
		'')
	// A unit.
	u := lined('[unit.cooler]')
	refused(sub('type = "heater"', 'type = "heatr"'), u + 1, 'unit.cooler.type', 'no unit type heatr',
		'heater')
	refused(sub('type = "heater"', 'type = 1'), u + 1, 'unit.cooler.type', 'should be a string',
		'')
	refused(sub('type = "heater"\n', ''), u, 'unit.cooler', 'type is missing', '')
	refused(sub('outlet_T = "230 K"', 'outlet_t = "230 K"'), u, 'unit.cooler', 'a specification is missing',
		'')
	refused(sub('outlet_T = "230 K"', 'outlet_T = "230 K"\nduty = "1 W"'), u + 5, 'unit.cooler.duty',
		'give only one of', '')
	refused(sub('outlet_T = "230 K"', 'outlet_T = "230 K"\ncolor = "red"'), u + 5, 'unit.cooler.color',
		'no key color', '')
	refused(sub('out = "cold"', 'out = ["cold", "other"]'), u + 3, 'unit.cooler.out', 'needs 1 streams',
		'')
	refused(sub('in = "mixed"\n', ''), u, 'unit.cooler', 'in is missing', '')
	refused(sub('out = "cold"\n', ''), u, 'unit.cooler', 'out is missing', '')
	refused(sub('efficiency = 0.75', 'efficiency = 1.5'), lined('[unit.pump]'), 'unit.pump', 'an efficiency of',
		'')
	refused(sub('efficiency = 0.75\n', ''), lined('[unit.pump]'), 'unit.pump', 'efficiency is missing',
		'')
	refused(sub('fractions = [0.5, 0.5]', 'fractions = [0.5, 0.4]'), lined('[unit.split]'), 'unit.split',
		'sum to 0.9', '')
	// Said to twelve figures: 0.7 + 0.1 is 0.7999999999999999 in doubles.
	refused(sub('fractions = [0.5, 0.5]', 'fractions = [0.7, 0.1]'), lined('[unit.split]'), 'unit.split',
		'sum to 0.8, not 1', '')
	refused(sub('methane = 0.7', 'methane = 0.6'), lined('mole_fractions = {'), 'feed.feed.mole_fractions',
		'they sum to 0.9, not 1', '')
	refused(sub('fractions = [0.5, 0.5]', 'fractions = 0.5'), lined('fractions = ['), 'unit.split.fractions',
		'a list of fractions', '')
	// A temperature rise isn't a temperature, and a cooler's is below zero.
	cooled := load(sub('outlet_T = "230 K"', 'delta_T = "-70 K"'))!
	solved := cooled.solve()!
	assert math.abs(solved.streams['mixed'].t - solved.streams['cold'].t - 70.0) <= 1e-9
	// A header with a comment after it still has its line.
	refused(sub('[unit.cooler]\n', '[unit.cooler] # the cooler\n').replace('outlet_T = "230 K"',
		'outlet_t = "230 K"'), u, 'unit.cooler', 'a specification is missing', '')
	// An estimate tears its stream, and that stream has to be in a loop.
	refused(sub('[unit.mixer]', '[estimate.on]\nT = "300 K"\nP = "1 bar"\nmolar_flows = { methane = "1 mol/s" }\n\n[unit.mixer]'),
		0, '', 'tear on is in no loop', '')
	// A flowsheet that doesn't join up, from the unit at fault.
	refused(sub('out = "cold"', 'out = "mixed"'), lined('[unit.cooler]'), 'unit.cooler', 'two sources',
		'')
	refused(sub('in = "on"', 'in = "back"'), lined('[unit.valve]'), 'unit.valve', 'goes to two inlets',
		'')
	refused(sub('in = "on"', 'in = "nothing"'), lined('[unit.valve]'), 'unit.valve', 'comes from no feed',
		'')
}

// An open port, "" (file format 9: M14, the owner's notes of 2026-12-23):
// the file loads with no plan, the streams' checks made past it; every
// solve is refused at its unit; and before format 9 it's refused at its key.
fn test_an_open_port_loads_and_only_solving_refuses_it() {
	nine := sub('format = 1', 'format = 9').replace('in = ["feed", "recycle"]', 'in = ["feed", ""]').replace('out = "recycle"',
		'out = ""') + '
[unit.spare]
type = "heater"
in = ""
out = ""
duty = "0 W"
'
	l := load(nine)!
	assert l.sheet.open_ports().map('${it.unit}.${it.port}') == ['mixer.in2', 'pump.out', 'spare.in',
		'spare.out']
	assert l.plan.blocks.len == 0
	want := 'port in2 is open: join it to a stream to solve'
	if _ := l.solve() {
		assert false, 'solved with open ports'
	} else {
		assert err is FlowsheetError && (err as FlowsheetError).kind == .bad_flowsheet
			&& (err as FlowsheetError).unit == 'mixer', err.msg()
		assert err.msg().contains(want), err.msg()
	}
	mut watcher := flowsheet.Unwatched{}
	if _ := l.solve_watched(mut watcher) {
		assert false, 'solved with open ports'
	} else {
		assert err.msg().contains(want), err.msg()
		assert l.failure(err).status == 'failed'
	}
	// The stream table's shape names no stream for an open port: the pump's
	// recycle is gone, and its outlet is no row.
	assert l.layout().streams.map(it.name) == ['feed', 'mixed', 'cold', 'gas', 'liquid', 'back',
		'on', 'let down', 'flash gas', 'product']
	assert l.layout().streams.all(it.name != '')
	// Nor does an expression, nor the diagram: no stream "" to read or draw.
	assert l.variables.context.scopes.all(it.name != '')
	assert l.variables.context.scopes.any(it.name == 'mixed')
	if _ := load(nine + '\n[diagram.stream.""]\nbends = [[1, 2]]\n') {
		assert false, 'a stream named "" was drawn'
	} else {
		assert err.msg().contains('the flowsheet has no stream'), err.msg()
	}
	// Written back, the open ports are kept.
	again := load(l.write())!
	assert again.sheet.open_ports() == l.sheet.open_ports()
	// The streams are still checked: a drum's liquid open leaves the
	// splitter's inlet from nowhere.
	if _ := load(nine.replace('liquid = "liquid"', 'liquid = ""')) {
		assert false, 'a stream from nowhere loaded'
	} else {
		assert err.msg().contains('stream liquid comes from no feed or outlet'), err.msg()
		assert (err as FlowsheetError).line > 0, err.msg()
	}
	// Before format 9, an open port is refused where it's written.
	refused(sub('in = ["feed", "recycle"]', 'in = ["feed", ""]'), lined('in = ["feed", "recycle"]'),
		'unit.mixer.in', 'port in2 is open, which needs format 9 (M14): name its stream', '')
	refused(sub('liquid = "liquid"', 'liquid = ""'), lined('liquid = "liquid"'), 'unit.drum.liquid',
		'port liquid is open, which needs format 9 (M14)', '')
	// Format 8, the last before it, too.
	refused(sub('format = 1', 'format = 8').replace('in = ["feed", "recycle"]', 'in = ["feed", ""]'),
		lined('in = ["feed", "recycle"]'), 'unit.mixer.in', 'port in2 is open, which needs format 9 (M14)',
		'')
}

fn test_an_empty_flowsheet_loads_and_only_solving_refuses_it() {
	// A new flowsheet's start (the application's File › New flowsheet): its
	// basis, and no feed or unit yet. From format 9 it loads with no plan,
	// as a file with an open port does, so the diagram can be drawn on.
	empty := 'format = 9\n\n[components]\nnames = ["methane"]\n\n[model]\nequation = "PR"\n'
	l := load(empty)!
	assert l.sheet.units.len == 0 && l.sheet.feeds.len == 0
	assert l.plan.blocks.len == 0
	assert l.layout().streams.len == 0
	if _ := l.solve() {
		assert false, 'an empty flowsheet solved'
	} else {
		assert err is FlowsheetError && (err as FlowsheetError).kind == .bad_flowsheet, err.msg()
		assert err.msg().contains('a flowsheet needs a unit'), err.msg()
	}
	mut watcher := flowsheet.Unwatched{}
	if _ := l.solve_watched(mut watcher) {
		assert false, 'an empty flowsheet solved'
	} else {
		assert err.msg().contains('a flowsheet needs a unit'), err.msg()
		assert l.failure(err).status == 'failed'
	}
	assert load(l.write())!.sheet.units.len == 0
	// A unit dropped on it, its ports open, with no feed yet: it loads.
	dropped := load(empty + '\n[unit.heater1]\ntype = "heater"\nin = ""\nout = ""\nduty = "0 W"\n')!
	assert dropped.sheet.open_ports().len == 2 && dropped.sheet.feeds.len == 0
	// A feed and no unit loads too, and solving says what's missing.
	fed := load(empty +
		'\n[feed.feed]\nT = "300 K"\nP = "1 bar"\nflow = "1 mol/s"\nmole_fractions = { methane = 1 }\n')!
	assert fed.sheet.feeds.len == 1 && fed.plan.blocks.len == 0
	if _ := fed.solve() {
		assert false, 'a feed alone solved'
	} else {
		assert err.msg().contains('a flowsheet needs a unit'), err.msg()
	}
	// Before format 9 each is still refused.
	if _ := load(empty.replace('format = 9', 'format = 8')) {
		assert false, 'a format-8 file with no feed loaded'
	} else {
		assert err.msg().contains('feed is missing'), err.msg()
	}
	if _ := load(empty.replace('format = 9', 'format = 8') + '\n[feed.feed]\nT = "300 K"\nP = "1 bar"\nflow = "1 mol/s"\nmole_fractions = { methane = 1 }\n') {
		assert false, 'a format-8 file with no unit loaded'
	} else {
		assert err.msg().contains('unit is missing'), err.msg()
	}
	// A component is still needed: the model is built at load.
	if _ := load(empty.replace('names = ["methane"]', 'names = []')) {
		assert false, 'a flowsheet with no component loaded'
	} else {
		assert err.msg().contains('needs at least one component'), err.msg()
	}
}

fn test_a_feed_no_unit_takes_loads_and_only_solving_refuses_it() {
	// The application's palette puts a feed on the diagram before it's
	// joined to a unit (after M14 step 18): from format 9 it loads, as an
	// open port does, with no plan, and a solve says what's missing.
	spare := '\n[feed.spare]\nT = "300 K"\nP = "1 bar"\nflow = "1 mol/s"\nmole_fractions = { methane = 1 }\n'
	nine := sub('format = 1', 'format = 9') + spare
	l := load(nine)!
	assert l.sheet.untaken_feeds() == ['spare']
	assert l.plan.blocks.len == 0
	want := 'feed spare goes to no inlet: join it to a unit to solve'
	if _ := l.solve() {
		assert false, 'solved with a feed going nowhere'
	} else {
		assert err is FlowsheetError && (err as FlowsheetError).kind == .bad_flowsheet, err.msg()
		assert err.msg().contains(want), err.msg()
	}
	mut watcher := flowsheet.Unwatched{}
	if _ := l.solve_watched(mut watcher) {
		assert false, 'solved with a feed going nowhere'
	} else {
		assert err.msg().contains(want), err.msg()
	}
	assert load(l.write())!.sheet.untaken_feeds() == ['spare']
	// Taken by a unit, it plans and solves as any feed.
	taken := load(nine + '\n[unit.warmer]\ntype = "heater"\nin = "spare"\nout = "warm"\noutlet_T = "310 K"\n')!
	assert taken.sheet.untaken_feeds().len == 0 && taken.plan.blocks.len > 0
	taken.solve()!
	// Beside a unit with its ports open, before either is joined: an open
	// port is said first.
	empty := 'format = 9\n\n[components]\nnames = ["methane"]\n\n[model]\nequation = "PR"\n'
	both := load(empty + spare + '\n[unit.heater1]\ntype = "heater"\nin = ""\nout = ""\nduty = "0 W"\n')!
	assert both.sheet.untaken_feeds() == ['spare'] && both.sheet.open_ports().len == 2
	if _ := both.solve() {
		assert false, 'solved with open ports'
	} else {
		assert err.msg().contains('port in is open'), err.msg()
	}
	// Before format 9 it's refused, as it always was.
	if _ := load(reference_text() + spare) {
		assert false, 'a format-1 feed going nowhere loaded'
	} else {
		assert err.msg().contains('feed spare goes to no inlet'), err.msg()
	}
	if _ := load(sub('format = 1', 'format = 8') + spare) {
		assert false, 'a format-8 feed going nowhere loaded'
	} else {
		assert err.msg().contains('feed spare goes to no inlet'), err.msg()
	}
}

fn test_the_top_level_is_checked_too() {
	// A table where none should be, misspelt.
	refused(sub('[model]\n', '[modle]\nequation = "PR"\n\n[model]\n'), lined('[model]') + 1, 'modle',
		'no key modle', 'model')
	// A value where a table should be.
	refused(sub('[feed.feed]\nT = "300 K"\nP = "30 bar"\nflow = "100 mol/s"\nmole_fractions = { methane = 0.7, ethane = 0.1, propane = 0.08, n-butane = 0.07, n-pentane = 0.05 }\n',
		'[feed]\nfeed = 1\n'), lined('[feed.feed]') + 1, 'feed.feed', 'should be a table', '')
}

fn test_an_empty_file_is_refused() {
	refused('', 0, '', 'format is missing', '')
	refused('# nothing but a comment\n', 0, '', 'format is missing', '')
}

fn test_names_with_quotes_and_spaces_survive_a_round_trip() {
	// A name is whatever TOML allows, and writing mustn't break it.
	// The stream's name has a backslash, a tab and quotes in it.
	name := r'"c:\\temp\t \"x\""'
	text := sub('[unit.cooler]', '[unit."the cold one"]').replace('out = "cold"', 'out = ${name}').replace('in = "cold"',
		'in = ${name}')
	a := load(text)!
	written := a.write()
	b := load(written)!
	assert b.write() == written
	assert a.sheet.units.map(it.unit.name) == b.sheet.units.map(it.unit.name)
	same_numbers(a.solve()!, b.solve()!, 'odd names')
	assert a.solve()!.streams['c:\\temp\t "x"'].t == 230.0
	// The same for a literal string, whose backslashes are its own.
	lit := sub('out = "mixed"', "out = 'c:\\users'").replace('in = "mixed"', "in = 'c:\\users'")
	c := load(lit)!
	assert c.write().contains("out = 'c:\\users'")
	d := load(c.write())!
	same_numbers(c.solve()!, d.solve()!, 'a literal string')
}

fn test_a_syntax_error_has_its_line() {
	load('format = 1\n\n[components\n') or {
		e := err as FlowsheetError
		assert e.kind == .bad_file, err.msg()
		return
	}
	assert false, 'accepted'
}

fn test_vs_syntax_errors_have_their_lines() {
	// V gives no line, but an excerpt 10 bytes either side of the token,
	// found in the text (M14 step 2); an escape's bracketed place is inside
	// its string, and was taken for line 1.
	cases := {
		'format = 1\nb = 2\nc = "x\\dy"':          'unknown basic string escape character'
		'format = 1\nb = 2\nc = 01':               'can not start with a zero'
		'format = 1\nb = 2\nc = 1.':               'can not end with'
		'format = 1\nb = 2\nb = 3':                'is already initialized'
		'format = 1\nb = 2\nc = fals':             'value expected'
		'format = 1\nb = 2\nc = { d = 1, d = 2 }': 'is already initialized'
		'format = 1\nb = 2\nc = """x\n\\dy"""':    'unknown basic string escape character'
	}
	for text, why in cases {
		load(text) or {
			e := err as FlowsheetError
			assert e.reason.contains(why), e.reason
			assert !e.reason.contains('...') && !e.reason.contains('\n'), e.reason
			// The string's token starts on line 3, where its escape is too or one
			// line on.
			assert e.line == 3, '${text}: line ${e.line}, ${e.reason}'
			continue
		}
		assert false, '${text} accepted'
	}
}

fn test_a_key_given_twice_is_refused() {
	// Exactly one of each (D3): the parser refuses the same key twice.
	load(sub('outlet_T = "230 K"', 'outlet_T = "230 K"\noutlet_T = "240 K"')) or {
		assert err is FlowsheetError
		assert (err as FlowsheetError).kind == .bad_file
		return
	}
	assert false, 'accepted'
}

fn test_escapes_by_number_are_read() {
	// V's checker ran off the end of a string with a \u escape the right
	// distance from its end, a panic, so reflux refused them all until M15.
	l := load(sub('out = "mixed"', r'out = "mix\u00e9d"').replace('in = "mixed"', r'in = "mix\U000000e9d"'))!
	assert l.sheet.units.any('mixéd' in it.outlets)
	// Written back as itself, and a control character as its escape.
	assert l.write().contains('"mixéd"')
	odd := load(sub('out = "mixed"', r'out = "mix\u0001\u007fd"').replace('in = "mixed"',
		r'in = "mix\u0001\u007fd"'))!
	assert odd.write().contains(r'"mix\u0001\u007fd"')
	assert load(odd.write())!.sheet.units.map(it.outlets) == odd.sheet.units.map(it.outlets)
	// One that names no character is refused at its line, V's words kept.
	for bad in [r'\u12recycle', r'\u00', r'\u00e', r'\ud800', r'\U00110000'] {
		refused('format = 1\na = "' + bad + '"\n', 2, '', 'escaped Unicode is invalid', '')
	}
}

fn test_a_number_with_something_after_it_is_refused() {
	// V reads 1e5x as 100000 and 1e as 0, and until 0.5.3 read 1x as 1.
	for bad in ['1x', '1e5x', '1e', '1e+', '-1x', '+1x', '1_000x', '2.5x', '2.5e3x', '1.5e-3x',
		'1.5.2', '1e5.2', '1kmol', '1e5-2', '1-x'] {
		refused('format = 1\nb = 2\nc = ${bad}\nd = 4\n', 3, '', '`${bad}` is not a number', '')
		refused('format = 1\nb = [\n  1,\n  ${bad}, 2]\n', 4, '', '`${bad}` is not a number', '')
		refused('format = 1\nb = { c = 1, d = ${bad} }\n', 2, '', '`${bad}` is not a number', '')
		refused('format = 1\nb = [[1, 2], [${bad}]]\n', 2, '', '`${bad}` is not a number', '')
		refused('format = 1\nb = [1, ${bad}]\n', 2, '', '`${bad}` is not a number', '')
	}
	// In a setting of the flowsheet's own.
	refused(sub('efficiency = 0.75', 'efficiency = 0.75x'), lined('efficiency = 0.75'), '',
		'`0.75x` is not a number', '')
	// A whole number past what V holds, with the way to write it.
	for long in ['99999999999999999999', '18446744073709551616', '-9223372036854775809',
		'100_000_000_000_000_000_000'] {
		refused('format = 1\na = ${long}\n', 2, '', 'is too long for a whole number: write it as ${long}.0',
			'')
		flowsheet.check_text('format = 1\na = ${long}.0\n')!
	}
	// Numbers, dates, times and other bases are left alone, and so are keys, strings
	// and comments that look like a bad number.
	for good in ['1', '-1', '+1', '1e5', '1E5', '1e+5', '1.5e-3', '1_000', '0', '0.0', '-0.0',
		'6.02e23', '0x1F', '0o17', '0b101', '18446744073709551615', '-9223372036854775808', '1979-05-27',
		'1979-05-27T07:32:00Z', '1979-05-27 07:32:00.999-07:00', '07:32:00', '"1x"', "'1x'", '1 # 1x',
		'[1, 2.5, 1e3]', '{ 1x = 1, 2-b = 2 }', '"""\n1x\n"""'] {
		flowsheet.check_text('format = 1\na = ${good}\n') or { assert false, '${good}: ${err.msg()}' }
	}
	for key in ['1x = 1', '-1x = 1', 'a = { -1x = 1 }', '[1x]\na = 1', '[a.1x]', '1x.2y = 3', '[[1x]]'] {
		flowsheet.check_text('format = 1\n${key}\n') or { assert false, '${key}: ${err.msg()}' }
	}
}

// V reads a second key on a line in a table such as [[model.pairs]], and a key after its
// header, where TOML refuses both; the service's spans are a line's own.
fn test_a_second_key_on_a_line_is_refused() {
	for bad in ['a = "x"b = "y"', 'a = 1 b = 2', "a = 'x'\tb = 2", 'a = [1, 2]b = 3', 'a = [\n1\n] b = 2',
		'a = { c = 1 } b = 2', 'a = """x\ny""" b = 2', 'a.b = 1 c.d = 2', '[[t.u]]a = 1', '[t] a = 1',
		'a = 1 [t]', '[t][u]', '[[t.u]] [[t.u]]', 'a = "x"[[t.u]]'] {
		at := 3 + bad.count('\n')
		for text in ['format = 1\n[[m.p]]\n${bad}\nz = 1\n', 'format = 1\r\n[m]\r\n${bad}'] {
			refused(text, at, '', 'a key or a table begins a line of its own', '')
		}
	}
	for good in ['a = "x" # b = 2', 'a = "b = 2"', "a = 'b = 2'", 'a = { b = 1, c = 2 }',
		'a = [{ b = 1 }, { b = 2 }]', 'a = [\n[1],\n[2]]\nb = 2', 'a = """\nb = 1\nc = 2"""\nd = 1',
		'[ t . u ] # a = 1\na = 1', '[[ t.u ]]\r\na = 1\r\n[[t.u]]', 'a = 1\n\n[t]\nb = [ ]\n[u]'] {
		flowsheet.check_text('format = 1\n${good}\n') or { assert false, '${good}: ${err.msg()}' }
	}
}

fn test_infinity_and_nan_are_no_settings() {
	for bad in ['inf', '-inf', 'nan'] {
		load(sub('efficiency = 0.75', 'efficiency = ${bad}')) or {
			// The pump's own check, at its table's line.
			assert (err as FlowsheetError).unit == 'pump', err.msg()
			continue
		}
		assert false, '${bad} accepted'
	}
}

fn test_what_the_parser_misreads_is_refused_first() {
	// Comments and literal strings don't count, so a Windows path is fine.
	load(reference_text() + '\n# ' + r'"C:\users\me"' + '\n')!
	load(sub('out = "mixed"', "out = '" + r'"\users' + "'").replace('in = "mixed"', "in = '" +
		r'"\users' + "'"))!
	load(sub('[model]\n', "[model]\n# 'a comment's quote\n"))!
	text := sub('names = [', "data = ['" + r'.' + "']\nnames = [")
	load(text)!
	// And a depth no flowsheet comes near, which would overflow the stack.
	deep := 'format = 1\na = ' + '['.repeat(100000)
	refused(deep, 2, '', 'nests more than', '')
	refused('format = 1\na = ' + '{ a = '.repeat(50000), 2, '', 'nests more than', '')
	// Until 0.5.3 V's parser read a key of digits and a dash until an =, a . or
	// a ], past the end of the text for ever (M10b's fuzz, a text cut after
	// `1-butanol`). Now it refuses them, most with no line. With neither = nor ]
	// after it on its line, outside strings and comments, it's refused first.
	for hangs in ['mole_fractions = { water = 0.75, 1-butanol', 'a = { 1-b }', '1-b', '12-b\n',
		'1-', '1-2', '[1-b', '[t]\n  1-b', 'a.1-b', '1-b # = in a comment', '1-b "= in a string"'] {
		refused('format = 1\n' + hangs, 2 + hangs.trim_right('\n').count('\n'), '', 'a key of digits and a dash needs its =',
			'')
	}
	// With an = later on, V read such a key up to it, whatever came
	// between, as one key (M14 step 2's fuzz): refused too.
	for misread in [
		'mole_fractions = { water = 0.75, 1-butanol  0.2, methanol = 0.05 }',
		'a = { 1-b,ol = 0.2 }',
		'a = { 1-buta:ol = 0.25 }',
		'a = { 1-but[anol = 0.25 }',
		'1-b c = 1',
		'a = { 1-butano}l = 0.2 }',
	] {
		refused('format = 1\n' + misread, 2, '', 'a key of digits and a dash needs its =', '')
	}
	// A value of digits and a dash is no key: dates in an array, on lines of
	// their own, and a time's fraction before its offset.
	for value in ['a = [1979-05-27, 2000-01-01]', 'a = [\n  1979-05-27,\n  2000-01-01,\n]',
		'a = 1979-05-27T07:32:00.999-07:00', 'a = { b = 1979-05-27 }'] {
		flowsheet.check_text('format = 1\n' + value)!
	}
	// With its = or ], it's the parser's to read: a table, a compound's
	// fraction by its name, a key's value.
	for reads in ['[1-b]', 'a = { 1-b = 2 }', '1-b = 2', '1-b.c = 2', '"1-b" = 2', "'1-b'", 'a = 0.5'] {
		load('format = 1\n' + reads) or {
			assert !err.msg().contains('a key of digits and a dash'), '${reads}: ${err.msg()}'
			continue
		}
	}
	load(sub('mole_fractions = {', 'mole_fractions = { 1-butanol = 0, ')) or {
		assert err.msg().contains('1-butanol'), err.msg()
	}
}

fn test_the_database_given_is_the_one_used() {
	// With an empty one, no compound is found.
	dir := os.join_path(os.vtmp_dir(), 'reflux_empty_db_${os.getpid()}')
	os.mkdir_all(os.join_path(dir, 'components'))!
	os.mkdir_all(os.join_path(dir, 'vendor', 'chemsep'))!
	defer {
		os.rmdir_all(dir) or {}
	}
	empty := components.open(dir, [])!
	flowsheet.load_text(reference_text(), db: empty) or {
		assert err.msg().contains('no compound methane'), err.msg()
		return
	}
	assert false, 'found methane in an empty database'
}

fn test_your_own_component_data_overrides_the_database() {
	// data is relative to the file, and read after the built-in data.
	dir := os.join_path(os.vtmp_dir(), 'reflux_file_test_${os.getpid()}')
	os.mkdir_all(os.join_path(dir, 'mine'))!
	defer {
		os.rmdir_all(dir) or {}
	}
	methane := os.join_path(@VMODROOT, 'data', 'components', '74-82-8.toml')
	original := os.read_file(methane)!
	line := original.split_into_lines().filter(it.starts_with('critical_temperature'))
	assert line.len <= 1
	os.write_file(os.join_path(dir, 'mine', '74-82-8.toml'), original)!
	path := os.join_path(dir, 'plant.toml')
	os.write_file(path, sub('names = [', 'data = ["mine"]\nnames = ['))!
	l := flowsheet.load(path)!
	assert l.fluid.model.components().len == 5
	if _ := flowsheet.load(os.join_path(dir, 'no such file.toml')) {
		assert false, 'read a file that is not there'
	} else {
		assert err.msg().contains("can't be read"), err.msg()
	}
}

fn test_a_files_data_follows_the_databases_root() {
	// A file's own data directories go after the compounds of the database's
	// root, whose kᵢⱼ come with them (M10a's D9): here a copy of the data whose
	// pr.ipd lists 0.0313 for methane/n-butane, where the source tree's lists
	// 0.0244.
	root := os.join_path(os.vtmp_dir(), 'reflux_file_root_${os.getpid()}')
	comps := os.join_path(root, 'components')
	vendor := os.join_path(root, 'vendor', 'chemsep')
	os.mkdir_all(comps)!
	os.mkdir_all(vendor)!
	os.mkdir_all(os.join_path(root, 'mine'))!
	defer {
		os.rmdir_all(root) or {}
	}
	for cas in ['74-82-8', '74-84-0', '74-98-6', '106-97-8', '109-66-0'] {
		os.cp(os.join_path(components.default_dir, '${cas}.toml'), os.join_path(comps,
			'${cas}.toml'))!
	}
	ipd := os.read_file(os.join_path(components.vendor_dir, 'pr.ipd'))!
	os.write_file(os.join_path(vendor, 'pr.ipd'), ipd.replace('106-97-8   .244e-1',
		'106-97-8   .313e-1'))!
	copy := components.open(root, [])!
	l := flowsheet.load_text(sub('names = [', 'data = ["mine"]\nnames = ['), db: copy, dir: root)!
	m := l.fluid.helmholtz()!
	if m is thermo.Cubic {
		// Methane is the first of five compounds, and n-butane the fourth.
		assert m.kij[3] == 0.0313 && m.kij[15] == 0.0313
	} else {
		assert false, 'not a cubic'
	}
}

// Doubler is a unit from outside this module, as a later family's will be: it
// sends its inlet straight out.
struct Doubler {
	name string
}

fn (d Doubler) inlet_ports() []string {
	return ['in']
}

fn (d Doubler) outlet_ports() []string {
	return ['out']
}

fn (d Doubler) calculate(_ thermo.Fluid, inlets []flowsheet.Stream) !flowsheet.Outcome {
	return flowsheet.Outcome{
		outlets: [inlets[0]]
	}
}

fn make_doubler(mut s Section) !Unit {
	return Doubler{s.name}
}

fn test_a_later_unit_family_plugs_in() {
	// D1: the loader takes a table of makers, and needn't import a family's module.
	text := sub('type = "valve"\nin = "on"\nout = "let down"\noutlet_P = "5 bar"', 'type = "passes"\nin = "on"\nout = "let down"')
	refused(text, lined('[unit.valve]') + 1, 'unit.valve.type', 'no unit type passes', '')
	mut makers := map[string]flowsheet.Maker{}
	makers['passes'] = make_doubler
	l := flowsheet.load_text(text, db: db, makers: makers)!
	assert l.sheet.units.map(it.unit.name).contains('valve')
	assert l.solve()!.streams['let down'].p == 30e5
}

// Rng is a small seeded generator for the fuzzing: splitmix64.
struct Rng {
mut:
	state u64
}

fn (mut r Rng) below(n int) int {
	r.state += 0x9e3779b97f4a7c15
	mut z := r.state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return int((z ^ (z >> 31)) % u64(n))
}

const pieces = ['"', "'", '[', ']', '[[', ']]', '{', '}', '=', ',', '.', '#', '\n', ' ', '\t',
	r'\ ', r'\u12', '"""', "'''", '1e', '0x', '-', '+', '_', '1979-05-27', 'T', ':', 'true', 'nan',
	'inf', 'é', '\r\n', '\x7f', 'a.b', '[a]', '[a.b]', 'x = 1', '[unit.x]', 'type = "mixer"',
	'[feed.x]', '"0 K"', '"-1 bar"', '1e400', '-1', '0', '[]', '{}', '""', 'in = "feed"', 'out = "gas"']

fn mutate(mut r Rng, text string) string {
	mut s := text
	for _ in 0 .. 1 + r.below(4) {
		i := r.below(s.len)
		j := i + r.below(12)
		e := if j < s.len { j } else { s.len }
		p := pieces[r.below(pieces.len)]
		s = match r.below(4) {
			0 { s[..i] + p + s[i..] }
			1 { s[..i] + s[e..] }
			2 { s[..i] + p + s[e..] }
			else { s[..i] + s[i..e] + s[i..] }
		}
		if s == '' {
			s = 'x'
		}
	}
	return s
}

fn test_fuzzed_files_never_panic() {
	// 4,000 seeded mutations of the reference flowsheet and of every_unit: any
	// answer is fine as long as there is one, and a failure is typed. A panic
	// would end the test. Whatever loads is written and loaded again.
	mut r := Rng{20261103}
	mut accepted, mut refusals := 0, 0
	bases := [reference_text(), every_unit]
	for _ in 0 .. 4000 {
		t := mutate(mut r, bases[r.below(2)])
		l := load(t) or {
			assert err is FlowsheetError, '${t}\n${err.msg()}'
			refusals++
			continue
		}
		accepted++
		written := l.write()
		again := load(written) or {
			assert false, 'it loaded, and what it wrote did not: ${err.msg()}\n${written}'
			continue
		}
		assert again.write() == written
	}
	println('fuzz: ${accepted} accepted, ${refusals} refused')
	assert accepted > 0 && refusals > 0
}
