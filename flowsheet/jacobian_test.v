module flowsheet

// A Python unit's own derivatives (M13's D15), with classes in V standing in for
// Python's: what they give is the built-in unit's, one that's wrong is refused with
// where, the first time it's used, and what one leaves out is differenced.
import math
import os

const jacobian_sheet = os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml')) or {
	panic(err)
}

@[heap]
struct Count {
mut:
	jacobians map[string]int
	runs      int
	// The runs left before a class fails, or -1 for as many as are asked.
	left int = -1
}

// Wrong is one number of a jacobian put in the place of what's right: its row, the
// duty's last, and its column, or a parameter's by its name.
struct Wrong {
	row    int
	column int
	by     f64
	of     string
}

// Sloped are classes with a jacobian: each a formula for its outlets and its
// derivatives, and a way of getting them wrong.
struct Sloped {
	mistake string
	wrong   []Wrong
	made    &Checks = &Checks{}
	count   &Count  = &Count{}
}

fn (c Sloped) names() []string {
	return ['heater', 'warm', 'mix', 'plain', 'plain_warm', 'fixed', 'noisy', 'named']
}

fn (c Sloped) has_jacobian(class string) bool {
	return !class.starts_with('plain')
}

fn (c Sloped) checks() &Checks {
	return c.made
}

fn value_of(call ExternalCall, name string) f64 {
	return call.values[call.names.index(name)]
}

fn (c Sloped) run(class string, call ExternalCall) !ExternalAnswer {
	mut count := unsafe { c.count }
	count.runs++
	if count.left == 0 {
		return error('no more runs')
	}
	if count.left > 0 {
		count.left--
	}
	a := call.inlets[0]
	if class == 'mix' {
		// Two inlets into one outlet at the first's pressure, a tenth of the second's
		// first component's flow lost to nothing: to a second outlet.
		b := call.inlets[1]
		mut whole := []f64{len: a.flows.len, init: a.flows[index] + b.flows[index]}
		mut off := []f64{len: a.flows.len}
		off[0] = 0.1 * b.flows[0]
		whole[0] -= off[0]
		return ExternalAnswer{
			outlets: [ExternalOutlet{whole, .pt, 0.5 * (a.t + b.t), a.p},
				ExternalOutlet{off, .pt, b.t, a.p}]
		}
	}
	if class.ends_with('warm') {
		// So much heat, over a pressure drop in proportion to the flow, and its duty said.
		q, drop := value_of(call, 'Q'), value_of(call, 'drop')
		f := a.total()
		return ExternalAnswer{
			outlets: [ExternalOutlet{a.flows.clone(), .ph, a.p - drop * f, a.h + q / f}]
			duty:    q
		}
	}
	t, p := match class {
		// At a T and a pressure of its own, whatever comes in.
		'fixed' {
			250.0, 1e5 + value_of(call, 'over')
		}
		// Its T has noise that a step of a difference is lost in.
		'noisy' {
			set := value_of(call, 'T')
			set + 2e-4 * math.sin(3e6 * (a.t / 300.0 + a.p / 5e5 + a.total() / 8.0 + set / 250.0)), a.p
		}
		'named' {
			value_of(call, 'methane'), a.p
		}
		else {
			value_of(call, 'T'), a.p
		}
	}
	return ExternalAnswer{
		outlets: [ExternalOutlet{a.flows.clone(), .pt, t, p}]
	}
}

fn (c Sloped) jacobian(class string, call ExternalCall, ans ExternalAnswer) !ExternalJacobian {
	mut count := unsafe { c.count }
	count.jacobians[call.unit]++
	if c.mistake == 'raises' {
		return error('Traceback (most recent call last):\n  ValueError: no')
	}
	a := call.inlets[0]
	nc := a.flows.len
	rows, w := ans.outlets.len * (nc + 2) + 1, call.inlets.len * (nc + 3) + call.names.len
	mut by := []f64{len: rows * w}
	set := fn [mut by, w] (row int, column int, x f64) {
		by[row * w + column] = x
	}
	last := rows - 1
	for j in 0 .. w {
		set(last, j, math.nan())
	}
	for i in 0 .. nc {
		set(i, i, 1.0)
	}
	match class {
		'mix' {
			b := nc + 3
			for i in 0 .. nc {
				set(i, b + i, 1.0)
			}
			set(0, b, 0.9)
			set(nc + 2, b, 0.1)
			set(nc, nc, 0.5)
			set(nc, b + nc, 0.5)
			set(nc + 1, nc + 1, 1.0)
			set(2 * nc + 2, b + nc, 1.0)
			set(2 * nc + 3, nc + 1, 1.0)
		}
		'warm' {
			q, drop, f := value_of(call, 'Q'), value_of(call, 'drop'), a.total()
			at_q, at_drop := nc + 3 + call.names.index('Q'), nc + 3 + call.names.index('drop')
			set(nc, nc + 1, 1.0)
			set(nc + 1, nc + 2, 1.0)
			for i in 0 .. nc {
				set(nc, i, -drop)
				if c.mistake != 'missing' {
					set(nc + 1, i, -q / (f * f))
				}
			}
			set(nc + 1, at_q, 1.0 / f)
			set(nc, at_drop, if c.mistake == 'parameter' { f } else { -f })
			if c.mistake != 'no duty' {
				for j in 0 .. w {
					set(last, j, 0.0)
				}
				set(last, at_q, 1.0)
			}
			if c.mistake == 'left out' {
				for r in 0 .. rows {
					set(r, at_drop, math.nan())
				}
			}
			if c.mistake == 'nan' {
				set(nc, 1, math.nan())
			}
			if c.mistake == 'infinite' {
				set(nc, 1, math.inf(1))
			}
		}
		'fixed' {
			set(nc + 1, nc + 3, 1.0)
		}
		else {
			set(nc, nc + 3, 1.0)
			set(nc + 1, nc + 1, 1.0)
		}
	}
	for x in c.wrong {
		place := if x.of == '' { x.column } else { w - call.names.len + call.names.index(x.of) }
		set(x.row, place, x.by)
	}
	if c.mistake == 'short' {
		return ExternalJacobian{by[1..].clone()}
	}
	return ExternalJacobian{by}
}

// with_cooler is the reference flowsheet with its cooler another unit.
fn with_cooler(keys string) string {
	return jacobian_sheet.replace('format = 1', 'format = 10').replace('type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"',
		keys + 'in = "mixed"\nout = "cold"')
}

// solved_with is a file with its [solver] this one.
fn solved_with(text string, keys string) string {
	return text.all_before('[solver]') + '[solver]\n' + keys + '\n' +
		text.all_after('[solver]').all_after('\n\n')
}

const py_heater = 'type = "python"\nclass = "heater"\nparameters = { T = "230 K" }\n'

// moves_of are every stream's T, flow and P, and the cooler's duty, by some of a
// file's inputs, at its solution.
fn moves_of(text string, c Sloped, keys []string, tol f64) ![][]Slope {
	l0 := load_text(text, classes: c)!
	l := Loaded{
		...l0
		params: SolveParams{
			...l0.params
			tol: tol
		}
	}
	sol := l.solve()!
	mut exprs := []string{}
	for name in l.sheet.stream_names() {
		exprs << ["'${name}'.T", "'${name}'.F", "'${name}'.P"]
	}
	exprs << 'cooler.duty'
	mut inputs := []Input{}
	for k in keys {
		inputs << l.input(k)!
	}
	return l.slopes(sol, inputs, exprs.map(l.expression(it)!))
}

fn worst_gap(a [][]Slope, b [][]Slope) f64 {
	mut worst := 0.0
	for j, row in a {
		mut most := 1e-300
		for s in b[j] {
			most = math.max(most, math.abs(s.value))
		}
		for k, s in row {
			assert s.reason == '' && b[j][k].reason == '', '${s.reason} ${b[j][k].reason}'
			scale := math.max(math.abs(b[j][k].value), 1e-9 * most)
			worst = math.max(worst, math.abs(s.value - b[j][k].value) / scale)
		}
	}
	return worst
}

fn test_a_class_with_a_jacobian_is_the_built_in_unit() {
	feeds := ['feed.feed.T', 'feed.feed.flow', 'feed.feed.P']
	built_in := moves_of(with_cooler('type = "heater"\noutlet_T = "230 K"\n'), Sloped{}, [
		...feeds,
		'unit.cooler.outlet_T',
	], 1e-12)!
	c := Sloped{}
	mine := moves_of(with_cooler(py_heater), c, [
		...feeds,
		'unit.cooler.parameters.T',
	], 1e-12)!
	gap := worst_gap(mine, built_in)
	println('a heater in another language: ${gap:.2e}')
	assert gap <= 1e-9
	assert mine.all(it.all(it.differenced.len == 0 && it.error == 0.0))
	assert c.made.units['cooler']
	// Without one it's the same to its differences, and says they are.
	plain := moves_of(with_cooler(py_heater.replace('"heater"', '"plain"')), Sloped{}, [
		...feeds,
		'unit.cooler.parameters.T',
	], 1e-12)!
	assert plain.all(it.any(it.differenced.len > 0))
	assert worst_gap(plain, built_in) <= 1e-5
}

// Newton's method on a recycle with one takes the passes it takes with the heater, and its
// check is made once, however many solves share it.
fn test_newton_with_a_jacobian_takes_the_same_steps() {
	newton := 'method = "newton"\ntol = 1e-12'
	a := load_text(solved_with(with_cooler('type = "heater"\noutlet_T = "230 K"\n'), newton))!
	c := Sloped{}
	b := load_text(solved_with(with_cooler(py_heater), newton), classes: c)!
	x, y := a.solve()!, b.solve()!
	assert x.history.map(it.iterations) == y.history.map(it.iterations)
	assert y.history.any(it.solved_by == 'newton')
	for name, s in x.streams {
		assert math.abs(s.t - y.streams[name].t) <= 1e-9 * s.t, name
	}
	made := c.count.jacobians['cooler']
	assert made > 1 && made < 10
	b.with([b.input('unit.cooler.parameters.T')!], [231.0])!.solve()!
	assert c.made.units.len == 1
}

const warm = 'type = "python"\nclass = "warm"\nparameters = { Q = "-900 kW", drop = "2 kPa*s/mol" }\n'

// By P and H, with a duty and two parameters, beside differences of the unit.
fn test_an_outlet_by_its_enthalpy_a_duty_and_parameters() {
	keys := ['feed.feed.T', 'feed.feed.flow', 'feed.feed.P', 'unit.cooler.parameters.Q',
		'unit.cooler.parameters.drop']
	want := moves_of(with_cooler(warm.replace('"warm"', '"plain_warm"')), Sloped{}, keys, 1e-12)!
	got := moves_of(with_cooler(warm), Sloped{}, keys, 1e-12)!
	gap := worst_gap(got, want)
	println('heat, by P and H: ${gap:.2e}')
	assert gap <= 1e-5
	assert got.all(it.all(it.differenced.len == 0))
	// Its duty is what its parameter says: 0 by anything else, and 1 by itself.
	assert got.map(it.last().value) == [0.0, 0.0, 0.0, 1.0, 0.0]
	// A parameter it leaves out is differenced, and says so; the rest is as it was.
	left := moves_of(with_cooler(warm), Sloped{ mistake: 'left out' }, keys, 1e-12)!
	assert worst_gap(left, want) <= 1e-5
	assert left[..4].map(it.map(it.value)) == got[..4].map(it.map(it.value))
	assert left[..4].all(it.all(it.differenced.len == 0))
	assert left[4].any(it.differenced == ['cooler (parameters.drop)'] && it.error > 0.0)
}

const mixing = 'format = 10
[components]
names = ["methane", "n-butane", "n-hexane"]
[model]
equation = "PR"
[feed.a]
T = "300 K"
P = "5 bar"
molar_flows = { methane = "5 mol/s", n-butane = "3 mol/s", n-hexane = "1 mol/s" }
[feed.b]
T = "340 K"
P = "6 bar"
molar_flows = { methane = "2 mol/s", n-butane = "1 mol/s" }
[unit.cooler]
type = "python"
class = "mix"
in = ["a", "b"]
out = ["c", "d"]
'

// Two inlets and two outlets, one of them a pure gas, two of a feed's compounds or none
// of the third.
fn test_two_inlets_and_two_outlets() {
	keys := ['feed.a.T', 'feed.b.T', 'feed.a.P', 'feed.b.P', 'feed.a.molar_flows.n-butane',
		'feed.b.molar_flows.methane']
	got := moves_of(mixing, Sloped{}, keys, 1e-12)!
	l := load_text(mixing, classes: Sloped{})!
	sol := l.solve()!
	names := l.sheet.stream_names()
	t := fn [names] (stream string) int {
		return 3 * names.index(stream)
	}
	// By hand: c's T is the mean of theirs, d's b's, both at a's P, and a tenth of b's
	// methane goes to d.
	assert math.abs(got[0][t('c')].value - 0.5) <= 1e-12
	assert math.abs(got[1][t('c')].value - 0.5) <= 1e-12
	assert math.abs(got[1][t('d')].value - 1.0) <= 1e-12
	assert math.abs(got[2][t('d') + 2].value - 1.0) <= 1e-12 && got[3][t('d') + 2].value == 0.0
	assert math.abs(got[4][t('c') + 1].value - 1.0) <= 1e-12
	assert math.abs(got[5][t('c') + 1].value - 0.9) <= 1e-12
	assert math.abs(got[5][t('d') + 1].value - 0.1) <= 1e-12
	assert sol.streams['d'].total() == 0.1 * 2.0
	assert got.all(it.all(it.differenced.len == 0))
	// Where an inlet is empty its T moves nothing that can be said, so it's differenced.
	none_of_b := mixing.replace('in = ["a", "b"]', 'in = ["a", "some"]') +
		'[unit.part]\ntype = "splitter"\nin = "b"\nout = ["some", "rest"]\nfractions = [0, 1]\n'
	empty := moves_of(none_of_b, Sloped{}, ['unit.part.fractions[0]'], 1e-12)!
	of_c := empty[0][3 * load_text(none_of_b, classes: Sloped{})!.sheet.stream_names().index('c') + 1]
	assert math.abs(of_c.value - 2.8) <= 1e-6, '${of_c}'
	assert of_c.differenced.len == 1
	assert of_c.notes.any(it.contains('inlet in2 is empty')), '${of_c.notes}'
	// One that's empty and stays so is no matter.
	still := moves_of(none_of_b, Sloped{}, ['feed.a.T'], 1e-12)!
	assert still[0].all(it.differenced.len == 0) && still[0][0].notes.len == 0

	// An empty outlet that begins to flow brings an enthalpy its jacobian can't say, and
	// one that stays empty brings none.
	dry := mixing.replace('{ methane = "2 mol/s", n-butane', '{ methane = "0 mol/s", n-butane')
	flow_of_d := t('d') + 1
	begins := moves_of(dry, Sloped{}, ['feed.b.molar_flows.methane'], 1e-12)![0][flow_of_d]
	assert math.abs(begins.value - 0.1) <= 1e-9 && begins.differenced.len == 1, '${begins}'
	assert begins.notes.any(it.contains('outlet out2 is empty')), '${begins.notes}'
	stays := moves_of(dry, Sloped{}, ['feed.a.T'], 1e-12)![0]
	assert stays[flow_of_d].value == 0.0 && stays[flow_of_d].differenced.len == 0, '${stays}'
	assert math.abs(stays[t('c')].value - 0.5) <= 1e-12
}

// A mistake in the second outlet is found as one in the first is: in a flow, its P, and
// its T, which its enthalpy says.
fn test_a_mistake_in_the_second_outlet() {
	for want, wrong in {
		"it moves outlet out2's flow of Methane by 0.2 for each of inlet in2's flow of Methane, and calculate by 0.1": Wrong{5, 6, 0.2, ''}
		"it moves outlet out2's P by 0.9 for each of inlet in1's P, and calculate by 1":                               Wrong{9, 4, 0.9, ''}
		"it moves outlet out2's enthalpy, F·H by":                                                                     Wrong{8, 9, 0.9, ''}
	} {
		mut said := ''
		moves_of(mixing, Sloped{ wrong: [wrong] }, ['feed.a.T'], 1e-10) or { said = err.msg() }
		assert said.contains(want), '${want}: ${said}'
	}
}

// one_unit is a feed with none of its third compound, into a Python unit.
fn one_unit(class string, parameters string) string {
	return mixing.all_before('[feed.b]').replace(', n-hexane = "1 mol/s"', '') + '[unit.cooler]
type = "python"
class = "${class}"
parameters = { ${parameters} }
in = "a"
out = "c"
'
}

const one_warm = one_unit('warm', 'Q = "-20 kW", drop = "2 kPa*s/mol"')

// what_is_said is why a file has no derivatives by its feed's T, or '', and whether the
// class's jacobian was passed.
fn what_is_said(text string, wrong []Wrong) (string, bool) {
	c := Sloped{
		wrong: wrong
	}
	mut said := ''
	moves_of(text, c, ['feed.a.T'], 1e-10) or { said = err.msg() }
	return said, c.made.units['cooler']
}

// Each number of a jacobian is held to a difference, whichever row and column it's in,
// and a compound the feed has none of doesn't let one by.
fn test_every_number_is_held_to_a_difference() {
	right, passed := what_is_said(one_warm, [])
	assert right == '' && passed
	// One worked out a twentieth of a percent off is near enough.
	near, near_passed := what_is_said(one_warm, [Wrong{4, 0, 1.0005 / 8.0, 'Q'}])
	assert near == '' && near_passed, near
	// So is one that's off by little beside what the inlet's own enthalpy does.
	little, little_passed := what_is_said(one_unit('warm', 'Q = "-100 W", drop = "2 kPa*s/mol"'), [
		Wrong{4, 0, 100.0 / 64.0 + 0.15, ''},
	])
	assert little == '' && little_passed, little
	wrong := "its jacobian isn't its calculate's: it moves outlet out's "
	missing := 'its jacobian gives no number for '
	for why, w in {
		wrong + 'enthalpy, F·H by ':                                                  Wrong{4, 5, 1.1, ''}
		wrong + "P by 0.9 for each of inlet in's P, and calculate by 1":              Wrong{3, 4, 0.9, ''}
		wrong + 'P by -7 for each of drop, and calculate by -8':                      Wrong{3, 0, -7.0, 'drop'}
		wrong + "flow of N-hexane by 0.5 for each of inlet in's flow of N-hexane":    Wrong{2, 2, 0.5, ''}
		"its jacobian isn't its calculate's: it moves the duty by 0.9 for each of Q": Wrong{5, 0, 0.9, 'Q'}
		missing + "outlet out's P by inlet in's P":                                   Wrong{3, 4, math.nan(), ''}
		missing + "outlet out's H by inlet in's T":                                   Wrong{4, 3, math.nan(), ''}
		missing + "outlet out's H by inlet in's H":                                   Wrong{4, 5, math.nan(), ''}
		missing + "outlet out's H by Q":                                              Wrong{4, 0, math.nan(), 'Q'}
		missing + "outlet out's P by drop":                                           Wrong{3, 0, math.nan(), 'drop'}
		missing + "the duty by inlet in's flow of Methane":                           Wrong{5, 0, math.nan(), ''}
	} {
		said, let_by := what_is_said(one_warm, [w])
		assert said.contains(why) && !let_by, '${why}: ${said}'
	}
	heater := one_unit('heater', 'T = "250 K"')
	for row, name in {
		3: 'T'
		4: 'P'
	} {
		said, _ := what_is_said(heater, [Wrong{row, 0, math.nan(), ''}])
		assert said.contains(missing + "outlet out's ${name} by inlet in's flow of Methane"), said
	}
	// Of two, the worse is told, wherever it is.
	both, _ := what_is_said(one_warm, [Wrong{0, 0, 0.5, ''}, Wrong{1, 1, 1.05, ''}])
	assert both.contains(wrong + "flow of Methane by 0.5 for each of inlet in's flow of Methane"), both
	// And a flow or a pressure before the enthalpy it takes with it.
	taken, _ := what_is_said(one_warm, [Wrong{3, 0, -7.0, 'drop'}, Wrong{4, 0, 0.5, 'Q'}])
	assert taken.contains(wrong + 'P by -7 for each of drop'), taken
}

// A pressure the class holds is moved by nothing: that's right, and a little that moves
// it is still held to.
fn test_a_pressure_of_its_own() {
	fixed := one_unit('fixed', 'over = "20 Pa"')
	for wrong in [[]Wrong{}, []Wrong{len: 5, init: Wrong{index, 0, math.nan(), 'over'}}] {
		said, passed := what_is_said(fixed, wrong)
		assert said == '' && passed, said
	}
	said, passed := what_is_said(fixed, [Wrong{4, 0, 0.5, 'over'}])
	assert said.contains("outlet out's P by 0.5 for each of over, and calculate by 1") && !passed, said
	// At 0 a parameter has no step, so nothing's said of it.
	at_none, let_by := what_is_said(one_unit('fixed', 'over = "0 Pa"'), [Wrong{4, 0, 0.5, 'over'}])
	assert at_none == '' && let_by
}

// What a calculate's own noise does to its differences isn't its jacobian's fault.
fn test_noise_is_not_a_mistake() {
	said, passed := what_is_said(one_unit('noisy', 'T = "250 K"'), [])
	assert said == '' && passed, said
}

// Its check is made the first time it's asked for, and not again.
fn test_it_is_checked_once() {
	c := Sloped{}
	l := load_text(one_warm, classes: c)!
	sol := l.solve()!
	mut runs := []int{}
	for _ in 0 .. 3 {
		before := c.count.runs
		l.slopes(sol, [l.input('feed.a.T')!], [l.expression('c.T')!])!
		runs << c.count.runs - before
	}
	assert runs[1] == runs[2] && runs[0] > 5 * runs[1], '${runs}'
}

// Where calculate can't be differenced there's nothing to hold a jacobian to, so it
// isn't passed: the next state that can be differenced finds what's wrong with it.
fn test_a_check_that_could_not_be_made_is_made_later() {
	mut count := &Count{}
	c := Sloped{
		wrong: [Wrong{0, 0, 0.9, ''}]
		count: count
	}
	l := load_text(one_warm, classes: c)!
	sol := l.solve()!
	inputs, exprs := [l.input('feed.a.T')!], [l.expression('c.F')!]
	count.left = 1
	l.slopes(sol, inputs, exprs)!
	assert count.left == 0 && !c.made.units['cooler']
	count.left = -1
	mut said := ''
	l.slopes(sol, inputs, exprs) or { said = err.msg() }
	assert said.contains("it moves outlet out's flow of Methane by 0.9 for each of inlet in's flow of Methane, and calculate by 1"), said
	assert !c.made.units['cooler']
}

// A parameter may have a compound's name, and is still the parameter.
fn test_a_parameter_named_as_a_compound() {
	key := 'unit.cooler.parameters.'
	named := moves_of(one_unit('named', 'methane = "250 K"'), Sloped{}, [key + 'methane'], 1e-12)!
	plain := moves_of(one_unit('heater', 'T = "250 K"'), Sloped{}, [key + 'T'], 1e-12)!
	assert named == plain && plain[0].last().value > 100.0
}

// One it leaves out of its outlets is differenced whole, its duty's row too.
fn test_a_parameter_left_out_but_for_the_duty() {
	c := Sloped{
		wrong: []Wrong{len: 5, init: Wrong{index, 0, math.nan(), 'Q'}}
	}
	got := moves_of(one_warm, c, ['unit.cooler.parameters.Q'], 1e-12)!
	duty := got[0].last()
	assert math.abs(duty.value - 1.0) <= 1e-9 && duty.differenced == ['cooler (parameters.Q)'], '${duty}'
}

// By differences an input at 0 has no step to take, which is told where it moves, and
// how one moves the unit keeps its sign while its error has none.
fn test_an_input_by_differences() {
	at_none := load_text(one_unit('plain_warm', 'Q = "-20 kW", drop = "0 kPa*s/mol"'),
		classes: Sloped{}
	)!
	x := at_none.sheet.feeds[0].stream
	at := Moving{
		fl:       at_none.fluid
		inlets:   [x]
		outcome:  at_none.sheet.units[0].unit.calculate(at_none.fluid, [x])!
		m:        1
		tangents: [still(3, 1)]
	}
	drop, q := at_none.input('unit.cooler.parameters.drop')!, at_none.input('unit.cooler.parameters.Q')!
	resting := at_none.unit_tangents(0, at, [MovingInput{drop, [0.0]}])!
	assert resting.outlets[0].p == [0.0] && resting.outlets[0].h == [0.0]
	mut said := ''
	at_none.unit_tangents(0, at, [MovingInput{drop, [1.0]}]) or { said = err.msg() }
	assert said.contains('unit.cooler.parameters.drop is 0 here, which gives its difference no step'), said
	one := at_none.unit_tangents(0, at, [MovingInput{q, [1.0]}])!
	other := at_none.unit_tangents(0, at, [MovingInput{q, [-2.0]}])!
	assert other.outlets[0].h[0] == -2.0 * one.outlets[0].h[0] && one.outlets[0].h[0] > 0.9
	assert other.errors[0].h[0] == 2.0 * one.errors[0].h[0] && one.errors[0].h[0] > 0.0
}

// With a spec to meet, a jacobian that's wrong is the unit's failure as it is without
// one: Newton's method doesn't go back to Wegstein's and leave it unsaid.
fn test_a_wrong_jacobian_under_a_spec() {
	spec := '
[spec.cold]
vary = "unit.cooler.parameters.T"
between = ["215 K", "245 K"]
until = "cold.T = 228 K"
'
	text := solved_with(with_cooler(py_heater), 'method = "newton"') + spec
	met := load_text(text, classes: Sloped{})!.solve()!
	assert math.abs(met.streams['cold'].t - 228.0) <= 1e-6
	l := load_text(text, classes: Sloped{ wrong: [Wrong{5, 5, 0.9, ''}] })!
	if _ := l.solve() {
		assert false, 'it solved'
	} else {
		assert err is FlowsheetError && err.kind == .unit_failed && err.unit == 'cooler', err.msg()
		assert err.msg().contains("its jacobian isn't its calculate's"), err.msg()
	}
}

fn why_not(c Sloped, text string) string {
	moves_of(text, c, ['feed.feed.T'], 1e-10) or { return err.msg() }
	return ''
}

fn test_a_jacobian_that_is_wrong_is_refused_saying_where() {
	text := with_cooler(warm)
	for mistake, why in {
		'missing':   "its jacobian isn't its calculate's: it moves outlet out's enthalpy, F·H by "
		'parameter': "its jacobian isn't its calculate's: it moves outlet out's P by "
		'short':     'its jacobian has '
		'nan':       "its jacobian gives no number for outlet out's P by inlet in's flow of "
		'no duty':   'its jacobian has no row for the duty, which its calculate gives'
		'raises':    'its jacobian failed: Traceback (most recent call last):'
	} {
		c := Sloped{
			mistake: mistake
		}
		said := why_not(c, text)
		assert said.contains(why), '${mistake}: ${said}'
		assert !c.made.units['cooler'], mistake
	}
	assert why_not(Sloped{ mistake: 'missing' }, text).contains(' for each of inlet in')
	assert why_not(Sloped{ mistake: 'parameter' }, text).contains(' for each of drop, and calculate by ')
	// Newton's says so too, and doesn't go on without it; Wegstein never asks.
	for method in ['newton', 'wegstein'] {
		l := load_text(solved_with(text, 'method = "${method}"'),
			classes: Sloped{ mistake: 'missing' }
		)!
		if _ := l.solve() {
			assert method == 'wegstein'
		} else {
			assert method == 'newton' && err.msg().contains("its jacobian isn't its calculate's"), err.msg()
			assert err is FlowsheetError && err.kind == .unit_failed && err.unit == 'cooler'
		}
	}
	// One that's infinite here is differenced here, as a built-in unit's is.
	assert why_not(Sloped{ mistake: 'infinite' }, text) == ''
	here := moves_of(text, Sloped{ mistake: 'infinite' }, ['unit.cooler.parameters.Q'], 1e-10)!
	assert here[0].any(it.differenced.len > 0 && it.notes.any(it.contains('its own derivatives are infinite at this answer')))
}
