// Petroleum cuts and distillation curves in a file (M16's steps 9 and 10, D8 to D11,
// format 11): what a curve's name stands for in each table, varying what a cut is made
// from, what an expression reads, the report, and each refusal at its key.
import components
import flowsheet { FlowsheetError, Input, Loaded }
import math
import os
import reactors
import study

const cut_db = components.load_default() or { panic(err) }

const oil_text = '
format = 11

[components]
names = ["methane", "n-butane", "naphtha", "residue"]

[cut.residue]
boiling_point = "420 degC"
api_gravity = 20.65

[assay.naphtha]
kind = "D86"
distilled = ["0 %", "10 %", "30 %", "50 %", "70 %", "90 %", "95 %"]
temperatures = ["45 degC", "62 degC", "85 degC", "108 degC", "134 degC", "165 degC", "178 degC"]
specific_gravity = 0.74
cuts = 4

[model]
equation = "PR"

[feed.crude]
T = "150 degC"
P = "3 bar"
molar_flows = { methane = "1 mol/s", n-butane = "2 mol/s", naphtha = "10 mol/s", residue = "5 mol/s" }

[unit.valve]
type = "valve"
in = "crude"
out = "let down"
outlet_P = "1.5 bar"

[unit.drum]
type = "flash_drum"
in = "let down"
vapour = "gas"
liquid = "oil"
T = "430 K"
'.trim_left('\n')

fn oil_load(text string) !Loaded {
	return flowsheet.load_text(text, db: cut_db, makers: reactors.makers())!
}

// oil_with is the text with one part of it, there once, another.
fn oil_with(a string, b string) string {
	assert oil_text.count(a) == 1, a
	return oil_text.replace(a, b)
}

fn oil_line(text string, part string) int {
	assert text.contains(part), part
	return text.all_before(part).count('\n') + 1
}

fn oil_refused(text string, at string, key string, want string) {
	oil_load(text) or {
		assert err is FlowsheetError, err.msg()
		e := err as FlowsheetError
		assert e.reason.contains(want), '${err.msg()}\n  not ${want}'
		assert e.key == key, '${key}: ${err.msg()}'
		assert e.line == oil_line(text, at), '${e.line}: ${err.msg()}'
		return
	}
	assert false, 'accepted, not ${want}'
}

fn oil_close(a f64, b f64, tol f64) bool {
	return math.abs(a - b) <= tol * math.max(math.abs(a), math.abs(b))
}

fn oil_assay(l Loaded) components.Assay {
	return l.petroleum.assays[0]
}

// A curve is its cuts written out: the same flowsheet with each one typed as a cut of
// its own, with its boiling point, its density and its flow, solves to the same streams.
fn test_a_curve_is_its_cuts() {
	l := oil_load(oil_text)!
	a := oil_assay(l)
	assert l.names == ['methane', 'n-butane', 'naphtha_1', 'naphtha_2', 'naphtha_3', 'naphtha_4',
		'residue']
	mut tables, mut flows, mut names := '', []string{}, []string{}
	for i, c in a.cuts {
		tables += '[cut.part${i}]\nboiling_point = "${c.tb} K"\nspecific_gravity = ${c.sg}\n\n'
		flows << 'part${i} = "${10.0 * a.mole[i]} mol/s"'
		names << '"part${i}"'
	}
	typed := oil_text.all_before('[assay.naphtha]') + tables + '[model]' + oil_text.all_after('[model]')
	m := oil_load(typed.replace('"naphtha"', names.join(', ')).replace('naphtha = "10 mol/s"', flows.join(', ')))!
	sol, other := l.solve()!, m.solve()!
	for name, s in sol.streams {
		o := other.streams[name]
		assert oil_close(s.t, o.t, 1e-13) && oil_close(s.p, o.p, 1e-13)
		for i, f in s.flows {
			assert oil_close(f, o.flows[i], 1e-10), '${name} ${l.names[i]}: ${f} ${o.flows[i]}'
		}
	}
	// It does split, so the two agree on more than the feed.
	gas := sol.streams['gas']
	assert gas.total() > 5.0 && gas.total() < 17.0
	assert gas.flows[2] / l.sheet.feeds[0].stream.flows[2] > 2.0 * gas.flows[5] / l.sheet.feeds[0].stream.flows[5]
}

// What a curve's name is worth in each table: shares of the moles in one of moles, of the
// mass in one of mass, and the same for every cut where it's no amount.
fn test_a_curve_in_each_table() {
	base := oil_load(oil_text)!
	a := oil_assay(base)
	comps := base.fluid.model.components()
	by := {
		'molar_flows = { naphtha = "3 mol/s", methane = "1 mol/s" }':              [
			3.0,
			1.0,
		]
		'mole_fractions = { naphtha = 0.75, methane = "25 %" }\nflow = "4 mol/s"': [
			3.0,
			1.0,
		]
		'mass_flows = { naphtha = "0.5 kg/s", methane = "0.02 kg/s" }':            [
			0.5,
			0.02,
		]
		'mass_fractions = { naphtha = 0.9, methane = 0.1 }\nflow = "0.5 kg/s"':    [
			0.45,
			0.05,
		]
	}
	was := oil_text.find_between('P = "3 bar"\n', '\n')
	for text, want in by {
		l := oil_load(oil_with(was, text))!
		x := l.sheet.feeds[0].stream.flows
		mass := text.starts_with('mass')
		mut whole := 0.0
		for k in 0 .. 4 {
			got := if mass { x[2 + k] * comps[2 + k].mw } else { x[2 + k] }
			share := if mass { a.mass[k] } else { a.mole[k] }
			assert oil_close(got, want[0] * share, 1e-13), '${text} ${k}'
			whole += got
		}
		assert oil_close(whole, want[0], 1e-13)
		assert oil_close(if mass { x[0] * comps[0].mw } else { x[0] }, want[1], 1e-13)
		assert x[1] == 0.0 && x[6] == 0.0
	}
	// Of a component separator, each cut the same fraction; and one can be named alone,
	// with none of the others.
	split := '\n[unit.wash]\ntype = "component_separator"\nin = "oil"\nout = ["heavy", "light"]\nfractions = { NAME = 0.25 }\nT = "430 K"\nP = "1 bar"\n'
	for name, which in {
		'naphtha':   [2, 3, 4, 5]
		'naphtha_3': [4]
	} {
		l := oil_load(oil_text + split.replace('NAME', name))!
		sol := l.solve()!
		for i, f in sol.streams['oil'].flows {
			got := sol.streams['heavy'].flows[i]
			assert if i in which { oil_close(got, 0.25 * f, 1e-13) } else { got == 0.0 }, '${name} ${i}'
		}
	}
	oil_refused(oil_with('naphtha = "10 mol/s"', 'naphtha = "10 mol/s", naphtha_3 = "1 mol/s"'), 'molar_flows',
		'feed.crude.molar_flows', "naphtha_3 is one of a curve's cuts")
	oil_refused(oil_with('naphtha = "10 mol/s"', 'naphtha_3 = "10 mol/s", naphtha = "1 mol/s"'), 'molar_flows',
		'feed.crude.molar_flows', "naphtha_3 is one of a curve's cuts")
}

// A pair's kᵢⱼ by a curve's name is every cut's with the other, PR's and LKP's.
fn test_a_curve_in_a_pair() {
	pair := '{ a = "naphtha", b = "methane", k = 0.03 }'
	each := [1, 2, 3, 4].map('{ a = "methane", b = "naphtha_${it}", k = 0.03 }').join(', ')
	for eq, key in {
		'PR':  'kij_overrides'
		'LKP': 'eos_pairs'
	} {
		mut flows := [][]u64{}
		for list in ['', pair, each] {
			mut text := oil_with('equation = "PR"', 'equation = "${eq}"' + if list == '' {
				''
			} else {
				'\n${key} = [${list}]'
			})
			if eq == 'LKP' {
				text = text.replace('k = 0.03', 'k = "0.03"')
			}
			flows << oil_load(text)!.solve()!.streams['gas'].flows.map(math.f64_bits(it))
		}
		assert flows[1] == flows[2] && flows[0] != flows[1], eq
	}
	text := oil_with('equation = "PR"', 'equation = "PR"\nkij_overrides = [{ a = "A", b = "B", k = 0.03 }]')
	for a, b in {
		'naphtha':   'naphtha'
		'naphtha_2': 'naphtha'
	} {
		oil_refused(text.replace('"A"', '"${a}"').replace('"B"', '"${b}"'), 'kij_overrides',
			'model.kij_overrides[0].b', 'a pair is of two components')
	}
	oil_refused(text.replace('"A"', '"methane"').replace('"B"', '"nafta"'), 'kij_overrides', 'model.kij_overrides[0].b',
		'nafta is not one of the components')
	for whole, bad in {
		text.replace('"A"', '"methane"').replace('"B"', '"naphta"'): 'a pair'
		oil_with('naphtha = "10 mol/s"', 'naphta = "10 mol/s"'):     'a composition'
	} {
		oil_load(whole) or {
			assert (err as FlowsheetError).suggestions == ['naphtha'], bad
			continue
		}
		assert false, bad
	}
}

// In an expression, a curve's name is its cuts' together, and its derivatives with it:
// by its own flow, exactly, each as differences of the whole have it.
fn test_a_curve_in_an_expression() {
	l := oil_load(oil_text)!
	sol := l.solve()!
	gas := sol.streams['gas']
	mut n := 0.0
	for f in gas.flows[2..6] {
		n += f
	}
	assert l.value(l.expression('gas.n[naphtha]')!, sol)! == n
	assert l.value(l.expression('gas.y[naphtha]')!, sol)! == n / gas.total()
	for e in [
		'gas.n[naphtha] - gas.n[naphtha_1] - gas.n[naphtha_2] - gas.n[naphtha_3] - gas.n[naphtha_4]',
		'gas.y[naphtha] - gas.y[naphtha_1] - gas.y[naphtha_2] - gas.y[naphtha_3] - gas.y[naphtha_4]',
	] {
		assert math.abs(l.value(l.expression(e)!, sol)!) <= 1e-15, e
	}
	exprs := ['gas.n[naphtha]', 'gas.y[naphtha]', 'oil.n[residue]', 'gas.F'].map(l.expression(it)!)
	for key in ['feed.crude.molar_flows.naphtha', 'feed.crude.molar_flows.residue', 'unit.drum.T'] {
		input := l.input(key)!
		slopes := l.slopes(sol, [input], exprs)![0]
		h := 1e-4 * input.value
		up, down := l.with([input], [input.value + h])!, l.with([input], [input.value - h])!
		a, b := up.solve()!, down.solve()!
		for k, e in exprs {
			assert slopes[k].reason == '' && slopes[k].differenced == []
			d := (up.value(e, a)! - down.value(e, b)!) / (2.0 * h)
			// The solves' own rounding over the step, beside the difference's error.
			assert math.abs(slopes[k].value - d) <= 5e-7 * math.abs(d) + 1e-10, '${key} ${k}: ${slopes[k].value} ${d}'
		}
	}
}

// A feed in each of the four ways, by the curve's name: its number's derivatives, and its
// flow's, which every share of the curve moves with, are the whole's differences.
fn test_a_curves_share_in_the_derivatives() {
	was := oil_text.find_between('P = "3 bar"\n', '\n')
	for text, keys in {
		'mole_fractions = { naphtha = 0.75, methane = 0.25 }\nflow = "4 mol/s"': ['flow']
		'mass_fractions = { naphtha = 0.9, methane = 0.1 }\nflow = "0.5 kg/s"':  ['flow']
		'mass_fractions = { naphtha = 0.9, methane = 0.1 }\nflow = "4 mol/s"':   ['flow']
		'mass_flows = { naphtha = "0.5 kg/s", methane = "0.02 kg/s" }':          [
			'mass_flows.naphtha',
			'mass_flows.methane',
		]
		'molar_flows = { naphtha = "3 mol/s", methane = "1 mol/s" }':            [
			'molar_flows.naphtha',
		]
	} {
		l := oil_load(oil_with(was, text))!
		sol := l.solve()!
		exprs := ['gas.n[naphtha_1]', 'oil.n[naphtha_4]', 'gas.y[naphtha]'].map(l.expression(it)!)
		for key in keys {
			input := l.input('feed.crude.${key}')!
			slopes := l.slopes(sol, [input], exprs)![0]
			h := 1e-4 * input.value
			up, down := l.with([input], [input.value + h])!, l.with([input], [input.value - h])!
			a, b := up.solve()!, down.solve()!
			for k, e in exprs {
				d := (up.value(e, a)! - down.value(e, b)!) / (2.0 * h)
				assert slopes[k].reason == '' && slopes[k].differenced == []
				assert math.abs(slopes[k].value - d) <= 5e-7 * math.abs(d) + 1e-9, '${text} ${key} ${k}: ${slopes[k].value} ${d}'
			}
		}
	}
}

// Asked with a cut's among them, the rest keep their own derivatives, in their places.
fn test_a_cuts_derivatives_beside_others() {
	l := oil_load(oil_text)!
	sol := l.solve()!
	keys := ['unit.drum.T', 'cut.residue.boiling_point', 'feed.crude.molar_flows.naphtha',
		'assay.naphtha.specific_gravity', 'unit.valve.outlet_P']
	inputs := keys.map(l.input(it)!)
	e := l.expression('gas.F')!
	got := l.slopes(sol, inputs, [e])!
	for j, input in inputs {
		if input.table in flowsheet.petroleum_tables {
			assert got[j][0].reason == "every stream's properties move with ${keys[j]}, which no unit's own derivatives follow"
			continue
		}
		alone := l.slopes(sol, [input], [e])![0][0]
		assert got[j][0].reason == '' && got[j][0].value != 0.0
		assert oil_close(got[j][0].value, alone.value, 1e-12), keys[j]
	}
}

// Every number a cut or a curve is made from may be varied, and the file at another is
// the file typed with it, to the bit.
fn test_what_cuts_are_made_from_varied() {
	l := oil_load(oil_text)!
	keys := l.inputs().map(it.key)
	assert keys[keys.len - 17..] == ['cut.residue.boiling_point', 'cut.residue.api_gravity', ...[
		0,
		1,
		2,
		3,
		4,
		5,
		6,
	].map('assay.naphtha.distilled[${it}]'), ...[
		0,
		1,
		2,
		3,
		4,
		5,
		6,
	].map('assay.naphtha.temperatures[${it}]'), 'assay.naphtha.specific_gravity']
	was := oil_line(oil_text, 'temperatures = [')
	assert l.input('assay.naphtha.temperatures[3]')!.line == was
	cases := {
		'cut.residue.boiling_point':      ['"420 degC"', '"690 K"']
		'cut.residue.api_gravity':        ['20.65', '19.5']
		'assay.naphtha.temperatures[3]':  ['"108 degC"', '"382.5 K"']
		'assay.naphtha.distilled[1]':     ['"10 %"', '0.12']
		'assay.naphtha.specific_gravity': ['0.74', '0.75']
	}
	mut inputs, mut values := []Input{}, []f64{}
	mut all := oil_text
	for key, c in cases {
		x := l.input(key)!
		v := c[1].trim('"').f64()
		text := oil_with(c[0], c[1])
		all = all.replace(c[0], c[1])
		inputs << x
		values << v
		l.takes(x, v)!
		got := l.with([x], [v])!
		same_solution(got.solve()!, oil_load(text)!.solve()!, key)
		assert got.input(key)!.value == v
		// And it did move something.
		assert got.solve()!.streams['gas'].total() != l.solve()!.streams['gas'].total(), key
		// Back again, it's the first file.
		same_solution(got.with([x], [x.value])!.solve()!, l.solve()!, key)
	}
	// All of them at once, with a unit's own beside them, from a file already varied.
	drum := l.input('unit.drum.T')!
	first := l.with([drum], [425.0])!
	inputs << l.input('feed.crude.P')!
	values << 2.5e5
	same_solution(first.with(inputs, values)!.solve()!, oil_load(all.replace('"430 K"', '"425 K"').replace('"3 bar"',
		'"2.5 bar"'))!.solve()!, 'all')
	// What a caller set stays set: a derivative's solves are at a tolerance of their own.
	tight := Loaded{
		...l
		params: flowsheet.SolveParams{
			...l.params
			tol: 1e-12
		}
	}
	assert tight.with([inputs[0]], [690.0])!.params.tol == 1e-12
	// A cut that couldn't be, said by its key, and how many cuts there are isn't one to
	// vary.
	if _ := l.takes(inputs[0], 1e4) {
		assert false
	}
	l.with([inputs[0]], [1e4]) or {
		assert err.msg().contains('cut.residue.boiling_point'), err.msg()
	}
	l.input('assay.naphtha.cuts') or {
		assert err.msg().contains("it isn't a number the assay reads as one"), err.msg()
	}
	l.input('cut.naphtha.boiling_point') or {
		assert err.msg().contains('naphtha'), err.msg()
	}
}

fn same_solution(a flowsheet.Solution, b flowsheet.Solution, what string) {
	assert a.streams.len == b.streams.len
	for name, s in a.streams {
		o := b.streams[name]
		assert s.t == o.t && s.p == o.p && s.flows == o.flows, '${what}: ${name}'
		assert s.h == o.h, '${what}: ${name}'
	}
}

// A study over a cut's number, with derivatives by one, which come from differences of
// the whole flowsheet and say so; the rest stay exact.
fn test_a_study_of_a_cut() {
	text := oil_text + '
[study.cut]
vary = [{ key = "cut.residue.boiling_point", values = ["400 degC", "420 degC", "440 degC"] }]
report = { F = "gas.F", light = "oil.n[naphtha]" }
sensitivities = { outputs = ["F"], inputs = ["cut.residue.boiling_point", "unit.drum.T"] }
'
	l := oil_load(text)!
	r := study.run(l, l.studies[0])
	mut last := 0.0
	for i, p in r.points {
		at := l.with([l.input('cut.residue.boiling_point')!], [673.15 + 20.0 * i])!
		assert oil_close(p.outputs[0], at.solve()!.streams['gas'].total(), 1e-10)
		assert p.outputs[0] != last
		last = p.outputs[0]
		by_cut, by_t := p.derivatives[0], p.derivatives[1]
		assert by_cut.source == .differences && by_t.source == .exact
		assert by_cut.note == "the whole flowsheet differenced: every stream's properties move with cut.residue.boiling_point, which no unit's own derivatives follow", by_cut.note
		h := 0.05
		up := l.with([l.input('cut.residue.boiling_point')!], [673.15 + 20.0 * i + h])!.solve()!
		down := l.with([l.input('cut.residue.boiling_point')!], [673.15 + 20.0 * i - h])!.solve()!
		d := (up.streams['gas'].total() - down.streams['gas'].total()) / (2 * h)
		assert oil_close(by_cut.value, d, 1e-6), '${by_cut.value} ${d}'
		assert by_cut.error <= 2e-6 * math.abs(by_cut.value)
	}
}

// What can't move a cut: a spec, a controller and a run, each at its key.
fn test_what_cant_vary_a_cut() {
	oil_refused(oil_text + '
[spec.s]
vary = "cut.residue.boiling_point"
between = ["400 degC", "440 degC"]
until = "gas.F = 7 mol/s"
', 'vary = "cut', 'spec.s.vary', "a spec can't vary it")
	oil_refused(oil_text + '
[dynamic.d]
lasts = "10 s"
every = "1 s"
changes = [{ at = "1 s", set = "assay.naphtha.specific_gravity", to = 0.75 }]
', 'changes', 'dynamic.d.changes[0].set', "which a run can't change")
}

// The report has each cut's numbers and which were estimated, each curve and its cuts,
// and nothing of either where a file has none.
fn test_the_report() {
	l := oil_load(oil_text)!
	r := l.report(l.solve()!)
	a := oil_assay(l)
	assert r.components[0].cut == none
	assert r.components.map(it.name) == l.names
	first := r.components[2].cut or { panic('no cut') }
	assert first.assay == 'naphtha' && first.boiling_point == a.cuts[0].tb
	assert first.specific_gravity == a.cuts[0].sg && first.watson_k == a.watson
	last := r.components[6].cut or { panic('no cut') }
	c := l.petroleum.cuts[0]
	assert last.assay == '' && last.boiling_point == 693.15
	assert last.critical_temperature == c.tc && last.critical_pressure == c.pc
	assert last.acentric_factor == c.omega && r.components[6].molar_mass == c.mw
	assert last.estimated == ['molar_mass', 'critical_temperature', 'critical_pressure',
		'acentric_factor']
	curve := (r.assays or { panic('no curves') })[0]
	assert curve.name == 'naphtha' && curve.kind == 'D86' && curve.specific_gravity == 0.74
	assert curve.distilled == a.data.distilled && curve.temperatures == a.data.temperatures
	assert curve.true_distilled == [0.0, 0.1, 0.3, 0.5, 0.7, 0.9, 0.95, 1.0]
	assert curve.true_temperatures == a.curve.map(it.t)
	assert curve.molar_mass == a.mw && curve.watson_k == a.watson && curve.notes == a.notes
	assert curve.cuts.map(it.name) == ['naphtha_1', 'naphtha_2', 'naphtha_3', 'naphtha_4']
	assert curve.cuts.map(it.from) == [0.0, 0.25, 0.5, 0.75]
	assert curve.cuts.map(it.to) == [0.25, 0.5, 0.75, 1.0]
	assert curve.cuts.map(it.mass_fraction) == a.mass && curve.cuts.map(it.mole_fraction) == a.mole
	model := r.model or { panic('no model') }
	assert model.warnings == []
	assert model.notes == [
		"a petroleum cut's Tc, Pc and acentric factor are estimated by Kesler and Lee's correlations (1976) where the file doesn't give them",
		"a petroleum cut's molar mass is estimated by Riazi and Daubert's (1987) where the file doesn't give it",
		"a petroleum cut's ideal gas has the heat capacity Kesler and Lee's correlation gives it",
		"naphtha: its D86 temperatures are turned into true boiling points by the API's method (Riazi and Daubert's)",
		'naphtha: it carries on in a straight line past 95 %',
	]
	// What's measured is used and isn't called an estimate, one by one.
	given := oil_load(oil_with('api_gravity = 20.65', 'api_gravity = 20.65\nmolar_mass = "350 g/mol"\ncritical_temperature = "860 K"\ncritical_pressure = "12 bar"\nacentric_factor = 1.01'))!
	x := given.petroleum.cuts[0]
	assert oil_close(x.mw, 0.35, 1e-15) && x.tc == 860.0 && x.pc == 12e5 && x.omega == 1.01 && x.estimated == []
	comp := given.fluid.model.components()[6]
	assert comp.mw == x.mw && comp.tc == 860.0 && comp.pc == 12e5 && comp.omega == 1.01
	// With nothing estimated but its gas's heat capacity, that's all the model says.
	alone := oil_load(oil_text.replace('"naphtha", "residue"]', '"residue"]').replace('naphtha = "10 mol/s", ',
		'').replace('api_gravity = 20.65', 'api_gravity = 20.65\nmolar_mass = "350 g/mol"\ncritical_temperature = "860 K"\ncritical_pressure = "12 bar"\nacentric_factor = 1.01'))!
	assert (alone.report(alone.solve()!).model or { panic('no model') }).notes == [
		"a petroleum cut's ideal gas has the heat capacity Kesler and Lee's correlation gives it",
	]
	// A cut beyond what its estimates were made for is solved, and said.
	far := oil_load(oil_with('"420 degC"', '"600 degC"'))!
	warned := (far.report(far.solve()!).model or { panic('no model') }).warnings
	assert warned == [
		'residue is beyond what its estimates were made for: it boils at 873.15 K, and they were made for 293.15 K to 833.15 K',
	]
	// Read but not among the components, nothing says anything of them; and the first
	// three components are as they were.
	idle := oil_load(oil_with('"n-butane", "naphtha", "residue"]', '"n-butane"]').replace(', naphtha = "10 mol/s", residue = "5 mol/s"',
		''))!
	left := idle.report(idle.solve()!)
	assert left.assays == none && (left.model or { panic('') }).notes == []
	assert left.components.len == 2 && left.components.all(it.cut == none)
	assert !left.json().contains('"assays"') && !left.json().contains('"cut"')
}

fn test_refusals_at_their_keys() {
	names := 'names = ['
	oil_refused(oil_with('format = 11', 'format = 10'), 'boiling_point', 'cut', 'a petroleum cut needs format 11')
	oil_refused(oil_with('format = 11', 'format = 10').replace('[cut.residue]\nboiling_point = "420 degC"\napi_gravity = 20.65\n',
		''), 'kind = ', 'assay', 'a distillation curve needs format 11')
	oil_refused(oil_with('"naphtha", "residue"', '"naphtha_1", "residue"'), names, 'components.names',
		"naphtha_1 is one of the curve naphtha's cuts")
	oil_refused(oil_text.replace('[cut.residue]', '[cut.water]'), '[cut.water]', 'cut.water',
		'water is a compound in the data already, Water (7732-18-5)')
	oil_refused(oil_text.replace('[cut.residue]', '[cut.naphtha_2]'), '[assay.naphtha]', 'assay.naphtha',
		'naphtha_2 is a cut already')
	oil_refused(oil_text.replace('[cut.residue]', '[cut.naphtha]'), '[assay.naphtha]', 'assay.naphtha',
		'naphtha is a cut already')
	oil_refused(oil_with('"residue"]', '"residue", "tar"]'), names, 'components.names', 'tar')
	oil_refused(oil_with('"residue"]', '"residue", "residue"]'), names, 'components.names', 'residue is listed twice')
	api := 'api_gravity = 20.65'
	for text, want in {
		'': 'give one of specific_gravity, api_gravity'
	} {
		oil_refused(oil_with(api, text), '[cut.residue]', 'cut.residue', want)
	}
	for text, c in {
		'api_gravity = -140':                        ['api_gravity',
			'no liquid has an API gravity of -140']
		'specific_gravity = 0':                      ['specific_gravity',
			'a specific gravity is over 0, not 0.0']
		'specific_gravity = 0.93\napi_gravity = 20': ['api_gravity', 'give only one of']
		'${api}\nviscosity = 3':                     ['viscosity', 'no key viscosity']
		'${api}\nmolar_mass = "360 g"':              ['molar_mass', 'a molar mass must be']
		'${api}\nmolar_mass = "-1 g/mol"':           ['molar_mass', 'its molar mass, -1 g/mol,']
		'${api}\ncritical_temperature = "400 degC"': ['critical_temperature',
			'its critical temperature, 673.15 K, is not above its boiling point, 693.15 K']
		'${api}\ncritical_pressure = "1 atm"':       ['critical_pressure',
			'its critical pressure, 101325 Pa, is not above the 101325 Pa it boils at']
	} {
		oil_refused(oil_with(api, text), '${c[0]} =', 'cut.residue.${c[0]}', c[1])
	}
	for a, c in {
		'"D86"':     ['"D68"', 'kind', "no kind of curve D68: it's"]
		'"10 %"':    ['10', 'distilled', '10 is more than all of it: 10 % is written "10 %" or 0.1']
		'"30 %"':    ['"10 %"', 'distilled', '10 % distilled comes after 10 %']
		'"62 degC"': ['"92 degC"', 'temperatures',
			'358.15 K at 30 % distilled is below the 365.15 K at 10 %']
		'"85 degC"': ['85', 'temperatures', 'it needs a unit']
		'"95 %"]':   ['"95 %", "96 %"]', 'temperatures', '8 distilled volumes and 7 temperatures']
		'0.74':      ['-0.74', 'specific_gravity', 'a specific gravity is over 0']
		'cuts = 4':  ['cuts = 0', 'cuts', '0 cuts: a curve is cut into 1 to 50']
	} {
		text := oil_with(a, c[0])
		oil_refused(text, '${c[1]} = ', 'assay.naphtha.${c[1]}', c[2])
	}
	oil_refused(oil_with('cuts = 4', 'cuts = 51'), 'cuts = ', 'assay.naphtha.cuts', '51 cuts')
	oil_refused(oil_with('naphtha = "10 mol/s"', 'nafta = "10 mol/s"'), 'molar_flows', 'feed.crude.molar_flows',
		'nafta is not one of the components')
}

// Which models take a cut (D11), and which reactors.
fn test_what_a_cut_cant_do() {
	for eq in ['PR', 'SRK', 'RK', 'vdW', 'LKP'] {
		oil_load(oil_with('"PR"', '"${eq}"'))!.solve()!
	}
	for model, key in {
		'equation = "CPA"':                                                      'equation'
		'equation = "PC-SAFT"':                                                  'equation'
		'equation = "PSRK"':                                                     'equation'
		'equation = "IAPWS-95"':                                                 'equation'
		'equation = "IF97"':                                                     'equation'
		'liquid = "NRTL"\nmissing = "ideal"':                                    'liquid'
		'liquid = "UNIFAC"':                                                     'liquid'
		'equation = "SRK"\nmixing = "MHV2"\nliquid = "NRTL"\nmissing = "ideal"': 'liquid'
	} {
		text := oil_with('equation = "PR"', model)
		oil_refused(text, '${key} = "', 'model.${key}', 'naphtha_1 is a petroleum cut, which has no parameters for ')
	}
	hot := oil_with('"methane", ', '"methane", "water", "hydrogen", "carbon monoxide", ').replace('"150 degC"',
		'"900 K"').replace('methane = "1 mol/s"', 'methane = "1 mol/s", water = "3 mol/s"').all_before('[unit.valve]')
	gibbs := '[unit.r]\ntype = "gibbs_reactor"\nin = "crude"\nout = "syngas"\nT = "900 K"\n'
	// From format 9 a unit may be unfinished, so it's the solve that says so.
	for inert, want in {
		'':                      'naphtha and residue are petroleum cuts, with no formulas to react by: list them in inert'
		'inert = ["residue"]\n': 'naphtha is a petroleum cut, with no formula to react by: list it in inert'
	} {
		oil_load(hot + gibbs + inert)!.solve() or {
			assert err.msg().contains(want), err.msg()
			continue
		}
		assert false, want
	}
	l := oil_load(hot + gibbs + 'inert = ["residue", "naphtha"]\n')!
	sol := l.solve()!
	feed, out := sol.streams['crude'], sol.streams['syngas']
	assert out.flows[5..] == feed.flows[5..] && out.flows[2] > 0.5
	oil_refused(hot + '[reaction.crack]\nequation = "naphtha_1 = residue"\n', 'equation = "naphtha_1', 'reaction.crack.equation',
		'naphtha_1 has no formula')
}

// A cut's viscosity is an estimate (D11, amended in step 12), which a report and Ergun's
// equation take. It has no conductivity, and the report says so.
fn test_a_cuts_viscosity_is_an_estimate() {
	oil := '[cut.oil]\nboiling_point = "200 degC"\nspecific_gravity = 0.8\n\n[model]'
	reformer := os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reformer.toml'))!
	with_oil := 'format = 11\n' + reformer.all_after_first('format = ').all_after_first('\n').replace_once('names = [',
		'names = ["oil", ').replace_once('[model]', oil).replace_once('molar_flows = {', 'molar_flows = { oil = "0.01 mol/s",')
	assert with_oil.contains('names = ["oil", ') && with_oil.contains('{ oil = "0.01 mol/s",')
	assert with_oil.contains('pressure_drop = "ergun"')
	l := oil_load(with_oil)!
	sol := l.solve()!
	assert oil_close(sol.streams['product'].flows[0], 0.01, 1e-12)
	assert sol.streams['product'].p < sol.streams['feed'].p
	r := l.report(sol)
	for x in r.streams {
		for p in x.phases {
			assert p.viscosity or { 0.0 } > 1e-5 && p.thermal_conductivity == none
			assert p.transport_notes[0] == 'no thermal conductivity: oil (a petroleum cut) has no estimate of its vapor thermal conductivity', '${p.transport_notes}'
		}
	}
	model := r.model or { panic('no model') }
	how := model.transport or { panic('no transport') }
	assert how.methods.any(it.method.contains('Twu (1985)'))
}

// A file of kinetics alone, and one of fits, have cuts too.
fn test_cuts_in_the_other_files() {
	head := 'format = 11\n\n' + oil_text.all_after('format = 11\n\n').all_before('[model]')
	k := flowsheet.load_kinetics_text(head.replace('"methane", ', '"methane", "water", "hydrogen", "carbon monoxide", ') +
		'[reaction.reforming]\nequation = "CH4 + H2O = CO + 3 H2"\n',
		db: cut_db
	)!
	assert k.names[5..] == ['naphtha_1', 'naphtha_2', 'naphtha_3', 'naphtha_4', 'residue']
	flowsheet.load_kinetics_text(head.replace('"residue"]', '"residue", "naphtha_1"]'), db: cut_db) or {
		assert err.msg().contains("naphtha_1 is one of the curve naphtha's cuts"), err.msg()
		return
	}
	assert false
}

// The file written out again has its cuts and curves.
fn test_written_out() {
	l := oil_load(oil_text)!
	again := oil_load(l.write())!
	assert again.names == l.names && again.petroleum == l.petroleum
	same_solution(again.solve()!, l.solve()!, 'written')
}

// A stream of cuts heated and cooled comes back to its temperature from its enthalpy,
// from near where their heat capacity begins to where it ends.
fn test_enthalpies_there_and_back() {
	l := oil_load(oil_text)!
	n := l.sheet.feeds[0].stream.flows
	fl := l.fluid
	mut last := -1e99
	for t in [220.0, 300.0, 400.0, 500.0, 650.0, 800.0, 1000.0] {
		at := flowsheet.feed_tp(fl, n, t, 3e5)!
		assert at.h > last
		last = at.h
		back := flowsheet.feed_ph(fl, n, 3e5, at.h)!
		assert oil_close(back.t, t, 1e-9), '${t}: ${back.t}'
	}
}
