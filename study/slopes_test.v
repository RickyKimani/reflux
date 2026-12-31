// A study's exact derivatives (M13 step 7, D11, criteria 4 and 8) where the
// closed forms of sensitivity_test.v don't reach: every flowsheet reflux has,
// against differences of the whole of it; a unit with no derivatives of its
// own, in a recycle; one whose derivatives fail; and at a phase's edge.
module study

import columns
import expr
import flash
import flowsheet
import math
import os
import reactors
import thermo

fn solved_to(l flowsheet.Loaded, tol f64) flowsheet.Loaded {
	return flowsheet.Loaded{
		...l
		params: flowsheet.SolveParams{
			...l.params
			tol: tol
		}
	}
}

// Every flowsheet's streams and duties, by a few of the numbers its file has:
// each derivative is the differences' within what those may be off, one side's
// where it says it's one side's, and none is refused but an empty stream's state,
// what comes after two inlets at one pressure moved apart, and all of them by what a
// petroleum cut or a distillation curve is made from (M16's D8). A pipe alone is
// differenced (its D17), and what comes after one says so, with how far off it may be.
// Which few moves on from one flowsheet to the next, so that every kind of key has its
// turn; REFLUX_SLOPES=1 takes them all.
fn test_every_flowsheet() {
	mut paths := os.walk_ext(os.join_path(@VMODROOT, 'testdata', 'flowsheets'), '.toml')
	paths << os.walk_ext(os.join_path(@VMODROOT, 'examples'), '.toml')
	// Not what the lessons' script wrote on this machine alone (examples/lessons/*/results),
	// so that which numbers have their turn is the same everywhere.
	paths = paths.filter(os.file_name(os.dir(it)) != 'results')
	paths.sort()
	every := if os.getenv('REFLUX_SLOPES') != '' { 1 } else { 31 }
	mut checked, mut turn, mut flowsheets, mut worst, mut at := 0, 0, 0, 0.0, ''
	mut empty, mut edges, mut tied, mut made, mut piped := 0, 0, 0, 0, 0
	mut makers := reactors.makers()
	for name, maker in columns.makers() {
		makers[name] = maker
	}
	for path in paths {
		base := flowsheet.load(path, makers: makers) or { continue }
		l := solved_to(base, sensitivity_tol)
		sol := l.solve() or { continue }
		name := os.file_name(path)
		flowsheets++
		// Each with a size that isn't nothing: a duty of 0 W is one of F·RT.
		mut names, mut sizes := []string{}, []f64{}
		for i, u in l.sheet.units {
			mut power := 1.0
			for o in u.outlets {
				names << ['F', 'T', 'P', 'h'].map("'${o}'.${it}")
				sizes << [1.0, 1.0, 1.0, 1.0]
				power += sol.streams[o].total() * thermo.r_gas * sol.streams[o].t
			}
			for e in sol.units[i].energy {
				names << "'${u.unit.name}'.${e.name}"
				sizes << power
			}
		}
		exprs := names.map(l.expression(it)!)
		varied := l.specs.map(it.input.key)
		pipes := l.sheet.units.filter(it.unit is flowsheet.Pipe).map(it.unit.name)
		for input in l.inputs() {
			turn++
			// The first a cut is made from has its turn, wherever the count has got to.
			due := turn % every == 0 || input.path == 'P'
				|| (made == 0 && input.table in ['cut', 'assay'])
			if input.key in varied || input.value == 0.0 || !due {
				continue
			}
			got := l.slopes(sol, [input], exprs) or {
				assert false, '${name} by ${input.key}: ${err.msg()}'
				return
			}
			by := differences(l, sol, exprs, names, input, sensitivity_step * math.abs(input.value),
				.both).by
			for k, s in got[0] {
				if by[k].reason != '' {
					continue
				}
				what := '${name}: ${names[k]} by ${input.key}'
				if s.reason != '' {
					// By differences instead, as a study has them.
					if s.reason.ends_with('has no flow, so its state has none') {
						empty++
					} else if input.table in ['cut', 'assay'] {
						assert s.reason == "every stream's properties move with ${input.key}, which no unit's own derivatives follow", '${what}: ${s}'
						made++
					} else {
						assert s.reason.contains('at its lowest pressure'), '${what}: ${s}'
						tied++
					}
					continue
				}
				assert s.differenced.all(it.all_before(' (') in pipes), '${what}: ${s}'
				assert (s.error == 0.0) == (s.differenced.len == 0), '${what}: ${s}'
				piped += s.differenced.len
				mut d := by[k]
				if s.notes.len > 0 {
					edges++
					h := sensitivity_step * math.abs(input.value)
					for side in [Side.above, .below] {
						one := differences(l, sol, [exprs[k]], [names[k]], input, h, side).by[0]
						if one.reason == '' && math.abs(one.value - s.value) < math.abs(d.value - s.value) {
							d = one
						}
					}
				}
				value := l.value(exprs[k], sol)!
				size := math.max(sizes[k] / math.abs(input.value), math.max(math.abs(d.value), math.abs(value / input.value)))
				gap := math.abs(s.value - d.value)
				assert gap <= d.error + s.error + 1e-7 * size, '${what}: ${s} against ${d}'
				checked++
				if gap / size > worst {
					worst, at = gap / size, what
				}
			}
		}
	}
	println('${checked} derivatives of ${flowsheets} flowsheets, ${edges} one-sided, ${empty} of an empty stream, ${tied} behind two pressures the same and ${made} by what a cut is made from left to differences, ${piped} times through a pipe; ${worst:.1e} apart at most, ${at}')
	assert flowsheets >= 47 && checked >= 250 && made > 0 && piped > 0
}

// Plain is a heater with nothing but what it calculates, as a unit written in
// Python is.
struct Plain {
	name string
	real flowsheet.Heater
}

fn (p Plain) inlet_ports() []string {
	return p.real.inlet_ports()
}

fn (p Plain) outlet_ports() []string {
	return p.real.outlet_ports()
}

fn (p Plain) calculate(fl thermo.Fluid, inlets []flowsheet.Stream) !flowsheet.Outcome {
	return p.real.calculate(fl, inlets)!
}

// Mute is one whose derivatives fail.
struct Mute {
	Plain
}

fn (m Mute) tangents(_ flowsheet.Moving) !flowsheet.UnitTangents {
	return error('not today')
}

fn (m Mute) exact_inputs() []string {
	return ['outlet_T']
}

fn heater_of(mut s flowsheet.Section) !flowsheet.Heater {
	return flowsheet.new_heater(s.name,
		mode:  .outlet_t
		value: s.quantity('outlet_T', .temperature)!
	)!
}

fn make_plain(mut s flowsheet.Section) !flowsheet.Unit {
	return Plain{s.name, heater_of(mut s)!}
}

fn make_mute(mut s flowsheet.Section) !flowsheet.Unit {
	return Mute{Plain{s.name, heater_of(mut s)!}}
}

// make_shy is one that can't be asked for more than 500 K.
fn make_shy(mut s flowsheet.Section) !flowsheet.Unit {
	if s.quantity('outlet_T', .temperature)! > 500.0 {
		return error('too hot')
	}
	return make_mute(mut s)!
}

const loop_study = '
[study.s]
vary = [{ key = "unit.cooler.outlet_T", values = ["230 K"] }]
report = { gas = "gas.F", work = "pump.work", purity = "gas.y[methane]" }
sensitivities = { outputs = ["gas", "work", "purity"], inputs = ["unit.cooler.outlet_T", "feed.feed.T", "unit.pump.efficiency"] }
'

fn reference_with(cooler string) !flowsheet.Loaded {
	text := os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml'))!.replace('format = 1',
		'format = 3')
	table := text.all_after('[unit.cooler]').all_before('[')
	assert table.contains('type = "heater"') && table.contains('outlet_T')
	return flowsheet.load_text(text.replace(table, table.replace('"heater"', '"${cooler}"')) +
		loop_study,
		makers: {
			'plain': flowsheet.Maker(make_plain)
			'mute':  make_mute
		}
	)
}

// A unit with no derivatives of its own, in the recycle: it's differenced
// alone, the outputs' derivatives say so, and each is within the error it
// says, which the recycle has carried, and which is no wide one.
fn test_a_unit_differenced_in_a_recycle() {
	exact, plain := reference_with('heater')!, reference_with('plain')!
	want := run(exact, exact.studies[0]).points[0].derivatives
	r := run(plain, plain.studies[0])
	mut widest := 0.0
	for k, d in r.points[0].derivatives {
		e := want[k]
		assert e.source == .exact && e.note == '' && e.reason == ''
		assert d.source == .differences && d.reason == '', '${k}: ${d}'
		assert d.note == 'differenced alone: cooler (the unit, outlet_T)', '${k}: ${d.note}'
		assert math.abs(d.value - e.value) <= d.error, '${k}: ${d.value} ± ${d.error} against ${e.value}'
		size := math.max(math.abs(e.value), math.abs(r.points[0].outputs[k % 3] / plain.input(plain.studies[0].to[k / 3].key)!.value))
		widest = math.max(widest, d.error / size)
	}
	println('differenced alone: each within its error, at most ${widest:.1e} of its size')
	// Measured: 3.9e-3, where the values are right to 1.5e-11. It allows for all
	// a unit's balance would let through, at every step, in every one of the
	// recycle's unknowns, and never less than there is.
	assert widest <= 1e-2
	report := r.report('x', [])
	assert report.points[0].derivatives.all(it.source == 'differences' && it.error or { 0.0 } > 0.0)
	table := report.table()
	assert table.contains('Of 9 derivatives, 9 are from differences and the rest exact.'), table
	assert table.contains('About the derivatives:\n  d(gas)/d(unit.cooler.outlet_T), at every point: differenced alone: cooler (the unit, outlet_T)'), table
}

// A unit whose derivatives fail: the whole flowsheet is differenced for what
// it's a part of, and says why; what no input moves through it stays exact.
fn test_a_unit_whose_derivatives_fail() {
	exact, mute := reference_with('heater')!, reference_with('mute')!
	want := run(exact, exact.studies[0]).points[0].derivatives
	for k, d in run(mute, mute.studies[0]).points[0].derivatives {
		assert d.source == .differences && d.reason == '', '${k}: ${d}'
		assert d.note.starts_with('the whole flowsheet differenced: ') && d.note.ends_with('not today'), d.note
		assert math.abs(d.value - want[k].value) <= d.error, '${k}: ${d.value} ± ${d.error} against ${want[k].value}'
	}
	// Two heaters side by side, one of them mute.
	text := 'format = 3
[components]
names = ["propane", "n-butane"]
[model]
equation = "PR"
[feed.f]
T = "300 K"
P = "20 bar"
flow = "10 mol/s"
mole_fractions = { propane = 0.5, n-butane = 0.5 }
[unit.a]
type = "mute"
in = "f"
out = "warm"
outlet_T = "310 K"
[unit.b]
type = "heater"
in = "warm"
out = "warmer"
outlet_T = "320 K"
[study.s]
vary = [{ key = "unit.b.outlet_T", values = ["320 K"] }]
report = { duty = "b.duty", first = "warm.h" }
sensitivities = { outputs = ["duty", "first"], inputs = ["unit.b.outlet_T", "unit.a.outlet_T"] }
'
	l := flowsheet.load_text(text,
		makers: {
			'mute': flowsheet.Maker(make_mute)
		}
	)!
	ds := run(l, l.studies[0]).points[0].derivatives
	assert ds[0].source == .exact && ds[0].value > 0.0 && ds[1].source == .exact && ds[1].value == 0.0
	assert ds[2].source == .differences && ds[3].source == .differences
	assert ds[2].value < 0.0 && ds[3].value > 0.0
	// Five solves for the one input that needs them, on any number of workers.
	steps := ['unit.b.outlet_T', 'unit.a.outlet_T'].map(Step{
		input: l.input(it)!
		h:     0.03
	})
	for workers in [1, 2] {
		got := derivatives_by(l, l.solve()!, [l.expression('b.duty')!], ['duty'], steps, workers)
		assert got.solves == 5 && got.by[0][0].source == .exact && got.by[1][0].source == .differences
	}
}

// Differences are about the value an input has at the point, not the file's: at
// each value of a study that varies it, and at each iterate of an optimiser.
fn test_differences_where_the_input_is() {
	text := fn (kind string) string {
		return one_heater.replace('type = "heater"', 'type = "${kind}"') + '
[study.s]
vary = [{ key = "unit.heat.outlet_T", values = ["400 K", "600 K"] }]
report = { h = "out.h" }
sensitivities = { outputs = ["h"], inputs = ["unit.heat.outlet_T"] }
[optimize.o]
vary = [{ key = "unit.heat.outlet_T", between = ["360 K", "700 K"] }]
minimize = "((out.h - f.h)/(20 kJ/mol) - 1)^2"
'
	}
	mute := flowsheet.load_text(text('mute'),
		makers: {
			'mute': flowsheet.Maker(make_mute)
		}
	)!
	exact := flowsheet.load_text(text('heater'))!
	ds := run(mute, mute.studies[0]).points.map(it.derivatives[0])
	want := run(exact, exact.studies[0]).points.map(it.derivatives[0])
	assert want[1].value > 1.2 * want[0].value
	for k, d in ds {
		assert d.source == .differences && math.abs(d.value - want[k].value) <= d.error + 1e-9 * want[k].value, '${d} against ${want[k]}'
	}
	a, b := optimize(mute, mute.optimizations[0]), optimize(exact, exact.optimizations[0])
	assert a.ok && b.ok, '${a.error} ${b.error}'
	assert math.abs(a.inputs[0] - b.inputs[0]) <= 1e-4 && a.iterations.len <= b.iterations.len + 1
	assert b.solves == b.evaluations && a.solves >= a.evaluations + 5 * (a.iterations.len - 1)
	println('by differences ${a.solves} solves, exactly ${b.solves}')

	// At a bound that's as far as the unit goes, they're to the inside of it.
	shy := flowsheet.load_text(text('shy').replace('"600 K"', '"450 K"').replace('"700 K"', '"500 K"'),
		makers: {
			'shy': flowsheet.Maker(make_shy)
		}
	)!
	c := optimize(shy, shy.optimizations[0])
	assert c.ok && c.inputs[0] == 500.0 && c.upper[0] > 0.0, '${c.error} ${c.inputs}'
}

// At a phase's edge (criterion 8): a liquid heated to its bubble point, whose
// duty rises by its heat capacity below and by its latent heat too above. The
// exact derivative is the liquid's, and says it's one side's. Differences of
// the whole are kept to one side as well, and say which. The average of the
// two would be neither's.
fn test_a_derivative_at_an_edge() {
	names := ['propane', 'n-butane']
	text := fn [names] (t string) string {
		return 'format = 3
[components]
names = ["${names.join('", "')}"]
[model]
equation = "PR"
[feed.f]
T = "280 K"
P = "10 bar"
flow = "10 mol/s"
mole_fractions = { propane = 0.5, n-butane = 0.5 }
[unit.a]
type = "heater"
in = "f"
out = "warm"
outlet_T = "${t} K"
'
	}
	z := [0.5, 0.5]
	fl := flowsheet.load_text(text('300'))!.fluid
	bubble := flash.pvf(fl.model, 1e6, 0.0, z)!.t
	l := solved_to(flowsheet.load_text(text('${bubble}'))!, sensitivity_tol)
	sol := l.solve()!
	input := l.input('unit.a.outlet_T')!
	e := l.expression('a.duty')!
	s := l.slopes(sol, [input], [e])![0][0]
	liquid := l.slopes(solved_to(flowsheet.load_text(text('${bubble - 1e-3}'))!, sensitivity_tol).solve()!,
		[input], [e])![0][0]
	boiling := l.slopes(solved_to(flowsheet.load_text(text('${bubble + 1e-3}'))!, sensitivity_tol).solve()!,
		[input], [e])![0][0]
	println('at ${bubble} K: ${s.value} (${s.notes[0]}); ${liquid.value} below, ${boiling.value} above')
	assert liquid.notes == [] && boiling.notes == [] && boiling.value > 3.0 * liquid.value
	assert s.notes.len == 1 && s.notes[0].starts_with('a: ') && s.notes[0].contains('at an edge'), '${s.notes}'
	assert math.abs(s.value - liquid.value) <= 1e-4 * liquid.value
	got := differences(l, sol, [e], ['duty'], input, 1e-4 * bubble, .both)
	d := got.by[0]
	assert got.solves == 10 // about it, then to one side
	assert d.note.starts_with('of one side, from below: above it, the phases of warm change'), d.note
	assert math.abs(d.value - s.value) <= d.error && d.error <= 1e-4 * s.value
}

// The note goes to what comes after the edge, along the streams and through a
// spec, and to the inputs that reach it, and to nothing else.
fn test_where_an_edges_note_goes() {
	text := fn (t string) string {
		return 'format = 3
[components]
names = ["propane", "n-butane"]
[model]
equation = "PR"
[feed.f]
T = "270 K"
P = "10 bar"
flow = "10 mol/s"
mole_fractions = { propane = 0.5, n-butane = 0.5 }
[feed.g]
T = "270 K"
P = "10 bar"
flow = "10 mol/s"
mole_fractions = { propane = 0.5, n-butane = 0.5 }
[unit.before]
type = "heater"
in = "f"
out = "cool"
outlet_T = "280 K"
[unit.edge]
type = "heater"
in = "cool"
out = "warm"
outlet_T = "${t} K"
[unit.after]
type = "heater"
in = "warm"
out = "hot"
outlet_T = "340 K"
[unit.beside]
type = "heater"
in = "g"
out = "other"
outlet_T = "290 K"
[spec.same]
vary = "unit.beside.outlet_T"
between = ["275 K", "400 K"]
until = "beside.duty = 1.2*edge.duty"
'
	}
	fl := flowsheet.load_text(text('300'))!.fluid
	bubble := flash.pvf(fl.model, 1e6, 0.0, [0.5, 0.5])!.t
	l := solved_to(flowsheet.load_text(text('${bubble}'))!, sensitivity_tol)
	names := ['before.duty', 'edge.duty', 'after.duty', 'beside.duty', 'other.T']
	keys := ['unit.before.outlet_T', 'unit.edge.outlet_T', 'unit.after.outlet_T', 'feed.g.T']
	got := l.slopes(l.solve()!, keys.map(l.input(it)!), names.map(l.expression(it)!))!
	for j, key in keys {
		for k, name in names {
			told := key in ['unit.before.outlet_T', 'unit.edge.outlet_T'] && name != 'before.duty'
			assert got[j][k].reason == '' && (got[j][k].notes.len > 0) == told, '${name} by ${key}: ${got[j][k]}'
			assert got[j][k].notes.all(it.starts_with('edge: ')), '${got[j][k].notes}'
		}
	}
	// In a recycle, what comes after the edge reaches it by the tear.
	round := flowsheet.load_text(text('${bubble}').all_before('[feed.g]') + '[unit.mix]
type = "mixer"
in = ["f", "back"]
out = "mixed"
[unit.edge]
type = "heater"
in = "mixed"
out = "warm"
outlet_T = "${bubble} K"
[unit.after]
type = "heater"
in = "warm"
out = "cool"
outlet_T = "285 K"
[unit.split]
type = "splitter"
in = "cool"
out = ["back", "product"]
fractions = [0.5, 0.5]
')!
	r := solved_to(round, sensitivity_tol)
	back := r.slopes(r.solve()!, [r.input('unit.after.outlet_T')!], [
		r.expression('edge.duty')!,
		r.expression('f.T')!,
	])![0]
	assert back[0].value < 0.0 && back[0].notes.len == 1 && back[1].notes == [], '${back}'
}

// A feed a spec varies moves with whatever the spec answers to.
fn test_a_feed_that_a_spec_varies() {
	l := solved_to(flowsheet.load_text(one_heater + '
[spec.flow]
vary = "feed.f.flow"
between = ["10 mol/s", "1000 mol/s"]
until = "heat.duty = 1 MW"
')!, sensitivity_tol)
	sol := l.solve()!
	input := l.input('unit.heat.outlet_T')!
	exprs := [l.expression('f.F')!, l.expression('out.F')!]
	got := l.slopes(sol, [input], exprs)![0]
	by := differences(l, sol, exprs, ['f.F', 'out.F'], input, 0.04, .both).by
	for k, s in got {
		assert s.value < 0.0 && math.abs(s.value - by[k].value) <= by[k].error + 1e-8 * math.abs(s.value), '${s} against ${by[k]}'
	}
}

// Feeds mixed at one pressure: raise one's and the mixture stays at the other's,
// lower it and the mixture follows. A second mixer has a tie of its own. The
// exact derivative refuses to choose for each, and the differences are from
// above for the whole of it, where a central one's would be half.
fn test_a_corner_in_the_pressure() {
	feed := fn (name string, p string) string {
		return '[feed.${name}]\nT = "300 K"\nP = "${p}"\nflow = "10 mol/s"\nmole_fractions = { propane = 0.5, n-butane = 0.5 }\n'
	}
	head := 'format = 3
[components]
names = ["propane", "n-butane"]
[model]
equation = "PR"
'
	units := '[unit.one]
type = "mixer"
in = ["a", "b"]
out = "ab"
[unit.two]
type = "mixer"
in = ["ab", "c"]
out = "abc"
[study.s]
vary = [{ key = "feed.a.T", values = ["300 K"] }]
report = { P = "abc.P", h = "abc.h", first = "a.P" }
sensitivities = { outputs = ["P", "h", "first"], inputs = ["feed.a.P", "feed.a.T"] }
'
	l := flowsheet.load_text(head + feed('a', '2 bar') + feed('b', '2 bar') + feed('c', '2 bar') +
		units)!
	d := run(l, l.studies[0]).points[0].derivatives
	assert d[0].value == 0.0 && d[0].source == .differences
	assert d[0].note == 'of one side, from above: P turns a corner here; the whole flowsheet differenced: feed.a.P moves one of the inlets of one that are at its lowest pressure, 2 bar, and not the others', d[0].note
	turned := differences(l, l.solve()!, [l.expression('abc.P')!, l.expression('a.P')!], [
		'P',
		'first',
	], l.input('feed.a.P')!, 20.0, .both)
	assert turned.solves == 10 && turned.by[0].value == 0.0 && math.abs(turned.by[1].value - 1.0) <= 1e-9
	// What a feed's own pressure is has no corner, and T's no pressure to choose.
	assert d[2].value == 1.0 && d[2].source == .exact && d[2].note == ''
	assert d[3].value == 0.0 && d[4].source == .exact && d[4].value > 0.0 && d[4].note == ''
	// Two at 2 bar and one below them: no tie that matters.
	m := flowsheet.load_text(head + feed('a', '1 bar') + feed('b', '2 bar') + feed('c', '2 bar') +
		units)!
	e := run(m, m.studies[0]).points[0].derivatives
	assert e[0].value == 1.0 && e[0].source == .exact && e[0].note == ''
	// Nor where the mixer is told its pressure.
	n := flowsheet.load_text(head + feed('a', '2 bar') + feed('b', '2 bar') + feed('c', '2 bar') +
		units.replace('type = "mixer"', 'type = "mixer"\nP = "1 bar"'))!
	g := run(n, n.studies[0]).points[0].derivatives
	assert g[0].value == 0.0 && g[0].source == .exact && g[0].note == '', '${g[0]}'
}

// has_corner tells a corner from a curve, however sharp, and from noise.
fn test_has_corner() {
	h := 1e-4
	at := fn [h] (f fn (f64) f64) []f64 {
		return [-h, -0.5 * h, 0.0, 0.5 * h, h].map(f(it))
	}
	assert has_corner(at(fn (x f64) f64 {
		return 1.0 + 0.01 * math.abs(x)
	}))
	assert !has_corner(at(fn (x f64) f64 {
		return 1.0 + 100.0 * x * x
	}))
	assert !has_corner(at(fn (x f64) f64 {
		return math.exp(x) + 1e-13 * math.sin(1e9 * x)
	}))
	assert !has_corner(at(fn (x f64) f64 {
		return 0.0
	}))
	// A solve's last digits, about the middle one.
	assert !has_corner([1.0, 1.0 + 1e-12, 1.0, 1.0 + 1e-12, 1.0])
}

// What an input moves on its way into a recycle, out of a specification, and
// both together: a block before, one with a spec, and one after.
fn test_blocks_one_after_another() {
	reference := os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml'))!
	text := reference.replace('format = 1', 'format = 10') + '
[unit.before]
type = "heater"
in = "raw"
out = "feed"
outlet_T = "290 K"
[unit.after]
type = "heater"
in = "gas"
out = "sold"
outlet_T = "300 K"
[spec.gas]
vary = "unit.cooler.outlet_T"
between = ["200 K", "260 K"]
until = "gas.F = 60 mol/s"
'
	l := solved_to(flowsheet.load_text(text.replace('[feed.feed]', '[feed.raw]'))!, sensitivity_tol)
	sol := l.solve()!
	names := ['gas.F', 'pump.work', 'after.duty', 'gas.T', 'before.duty', 'cooler.duty', 'cold.vf',
		'cold.y[propane]', 'cold.h']
	exprs := names.map(l.expression(it)!)
	for key in ['feed.raw.T', 'unit.before.outlet_T', 'unit.pump.efficiency', 'unit.after.outlet_T',
		'feed.raw.P'] {
		input := l.input(key)!
		got := l.slopes(sol, [input], exprs)![0]
		by := differences(l, sol, exprs, names, input, sensitivity_step * input.value, .both).by
		for k, s in got {
			size := math.abs(l.value(exprs[k], sol)! / input.value)
			assert math.abs(s.value - by[k].value) <= by[k].error + 1e-8 * size, '${names[k]} by ${key}: ${s} against ${by[k]}'
			assert s.reason == '' && s.differenced.len == 0
		}
		// The spec holds the gas whatever moves.
		assert math.abs(got[0].value) <= 1e-12 * 60.0 / input.value, '${key}: ${got[0].value}'
	}
	// An input the spec varies is the spec's to say: moved, it's moved back.
	varied := l.slopes(sol, [l.input('unit.cooler.outlet_T')!], exprs)![0]
	for k, s in varied {
		assert math.abs(s.value) <= 1e-12 * math.abs(l.value(exprs[k], sol)!) && s.reason == '', '${names[k]}: ${s}'
	}
}

// A drum on another model than the units before and after it, in a recycle: what
// crosses is flashed again at its T and P, so its enthalpy moves as the
// other model has it (M7's D16).
fn test_a_stream_between_two_models() {
	reference := os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml'))!
	text := reference.replace('format = 1', 'format = 10').replace('[unit.drum]\n', '[model.other]\nequation = "SRK"\n\n[unit.drum]\nmodel = "other"\n')
	l := solved_to(flowsheet.load_text(text)!, sensitivity_tol)
	sol := l.solve()!
	names := ['gas.F', 'gas.T', 'cooler.duty', 'pump.work', 'product.T', 'gas.vf', 'cold.vf',
		'cold.y[propane]']
	exprs := names.map(l.expression(it)!)
	for key in ['feed.feed.T', 'feed.feed.P', 'unit.cooler.outlet_T', 'unit.pump.outlet_P'] {
		input := l.input(key)!
		got := l.slopes(sol, [input], exprs)![0]
		by := differences(l, sol, exprs, names, input, sensitivity_step * input.value, .both).by
		for k, s in got {
			size := math.abs(l.value(exprs[k], sol)! / input.value)
			assert math.abs(s.value - by[k].value) <= by[k].error + 1e-8 * size, '${names[k]} by ${key}: ${s} against ${by[k]}'
			assert s.reason == '' && s.differenced.len == 0
		}
	}
	// Newton's steps cross them too.
	n := flowsheet.load_text(text.replace('method = "wegstein"', 'method = "newton"\ntol = 1e-12'))!.solve()!
	println('between two models: ${n.history[0].residuals.len} passes')
	assert n.history[0].solved_by == 'newton' && n.history[0].residuals.len <= 5
}

const one_heater = 'format = 3
[components]
names = ["methane", "propane"]
[model]
equation = "PR"
[feed.f]
T = "350 K"
P = "10 bar"
flow = "100 mol/s"
mole_fractions = { methane = 0.6, propane = 0.4 }
[unit.heat]
type = "heater"
in = "f"
out = "out"
outlet_T = "400 K"
'

// An expression over what has none: an empty stream's T has no derivative by
// anything that moves its state.
fn test_what_has_no_slope() {
	l := flowsheet.load_text(one_heater)!
	sol := l.solve()!
	mut exprs := []expr.Expr{}
	for text in ['heat.duty', 'sqrt(out.F - out.F)', 'out.T'] {
		exprs << l.expression(text)!
	}
	got := l.slopes(sol, [l.input('feed.f.flow')!, l.input('unit.heat.outlet_T')!], exprs)!
	assert got[0][0].reason == '' && got[0][1].reason == 'its derivative is infinite here'
	assert math.abs(got[1][2].value - 1.0) <= 1e-12 && math.abs(got[0][2].value) <= 1e-12, '${got}'
}

// What names no empty stream has its derivatives, whatever's empty beside it.
fn test_an_empty_stream_beside() {
	l := flowsheet.load_text(one_heater + '
[unit.drum]
type = "flash_drum"
in = "out"
vapour = "gas"
liquid = "none"
duty = "0 W"
')!
	sol := l.solve()!
	assert sol.streams['none'].total() == 0.0
	got := l.slopes(sol, [l.input('unit.heat.outlet_T')!], [l.expression('gas.T')!,
		l.expression('none.T')!])![0]
	assert got[0].reason == '' && math.abs(got[0].value - 1.0) <= 1e-9, '${got[0]}'
	assert got[1].reason.contains('no flow'), '${got[1]}'
}

fn make_mute_duty(mut s flowsheet.Section) !flowsheet.Unit {
	return Mute{Plain{s.name, flowsheet.new_heater(s.name,
		mode:  .duty
		value: s.quantity('duty', .power)!
	)!}}
}

// Asked for outside a study they're a table: by output, by each input, with the units
// of both, and what has none is refused by name.
fn test_a_table_of_slopes() {
	cooled := one_heater.replace('outlet_T = "400 K"', 'duty = "-100 kW"')
	exact := flowsheet.load_text(cooled)!
	mute := flowsheet.load_text(cooled.replace('type = "heater"', 'type = "mute"'),
		makers: {
			'mute': flowsheet.Maker(make_mute_duty)
		}
	)!
	outputs, keys := ['out.h', 'out.T', 'out.F'], ['unit.heat.duty', 'feed.f.flow', 'feed.f.T']
	want := slopes_at(exact, exact.solve()!, outputs, keys, 1)!
	got := slopes_at(mute, mute.solve()!, outputs, keys, 1)!
	assert want.inputs.map(it.key) == keys && want.outputs.map(it.name) == outputs
	assert want.inputs.map(it.unit) == ['W', 'mol/s', 'K']
	assert want.outputs.map(it.unit) == ['J/mol', 'K', 'mol/s']
	for i, row in want.derivatives {
		for j, d in row {
			assert d.source == 'exact'
			// By an input below 0 too, a difference's error is one, not less than none.
			b := got.derivatives[i][j]
			off := b.error or { -1.0 }
			assert b.source == 'differences' && off >= 0.0, '${outputs[i]} by ${keys[j]}: ${b}'
			gap := math.abs((b.value or { math.nan() }) - (d.value or { math.nan() }))
			assert gap <= off + 1e-9, '${outputs[i]} by ${keys[j]}: ${b} against ${d}'
		}
	}
	met := flowsheet.load_text(cooled + '
[spec.warm]
vary = "unit.heat.duty"
between = ["-500 kW", "500 kW"]
until = "out.T = 340 K"
')!
	mut why := ''
	slopes_at(met, met.solve()!, ['out.h'], ['unit.heat.duty'], 1) or { why = err.msg() }
	assert why == 'spec warm varies unit.heat.duty, to meet its target, so nothing has a derivative by it'
}
