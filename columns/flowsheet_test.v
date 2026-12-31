// Columns in a flowsheet file (M7 step 8, D14, D15, criterion 10): a column
// and a shortcut column read from format 6 and solved, the report's profile,
// every key, every refusal at its line, a column in a recycle, a study over
// its reflux ratio warm against cold, a flowsheet's spec on a column's
// input, and every number a column reads varied.
import columns
import flowsheet
import json2
import math
import os
import study

const head = 'format = 6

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

// depropanizer is step 0's PR column, as a file: 20 stages, the feed on
// 10, a total condenser and a reboiler.
const depropanizer = head + '
[unit.column]
type = "column"
stages = 20
feeds = { feed = 10 }
feed = "feed"
distillate = "top"
bottoms = "bottom"
condenser = "total"
reboiler = "partial"
pressure = "15 bar"
specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]
'

fn load(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, makers: columns.makers())
}

fn refused(text string) string {
	load(text) or { return err.msg() }
	return 'loaded'
}

fn unit_named(r flowsheet.Report, name string) flowsheet.UnitReport {
	return r.units.filter(it.name == name)[0]
}

// The depropanizer from a file: step 0's answer (stage 1 at 295.4091792138
// K, the condenser at −1967.549846 kW), the products the states of their
// stages' phases, the whole balanced, and report format 6's profile.
fn test_a_column_in_a_file() {
	l := load(depropanizer)!
	sol := l.solve()!
	assert sol.balance.component <= 1e-12 && sol.balance.energy <= 1e-12, '${sol.balance}'
	r := l.report(sol)
	assert r.format == flowsheet.report_format
	u := unit_named(r, 'column')
	c := u.column or { panic('no column in the report') }
	assert c.stages.len == 20
	assert math.abs(c.stages[0].t - 295.4091792138) <= 1e-9
	assert math.abs(u.energy[0].rate / 1e3 - -1967.549846) <= 1e-6, '${u.energy}'
	assert u.energy.map(it.name) == ['condenser', 'reboiler']
	assert c.method == 'inside-out, then Naphtali–Sandholm'
	for s in c.specs {
		assert math.abs(s.residual) <= 1e-10, '${s}'
	}
	// The products: the distillate at stage 1's T (no subcooling), the
	// bottoms at stage 20's, each a single liquid.
	top := r.streams.filter(it.name == 'top')[0]
	bottom := r.streams.filter(it.name == 'bottom')[0]
	assert top.t == c.stages[0].t && bottom.t == c.stages[19].t
	assert math.abs(bottom.molar_flow - 60.0) <= 1e-9
	assert top.vapour_fraction == 0.0 && bottom.vapour_fraction == 0.0
	// Each stage's K is its y over its x.
	for s in c.stages[1..] {
		for i in 0 .. 4 {
			assert math.abs(s.k[i] - s.y[i] / s.x[i]) <= 1e-12 * s.k[i]
		}
	}
	// The JSON reads back as it was written.
	back := json2.decode[flowsheet.Report](r.json())!
	bc := unit_named(back, 'column').column or { panic('no column read back') }
	assert bc.stages[5].t == c.stages[5].t && bc.specs.len == 2
	assert unit_named(back, 'column').shortcut == none
}

// Every key a column takes, at once: draws at a rate, by a fraction and
// free, a heater, a pressure drop and the condenser's own pressure, a
// subcooled reflux, estimates and a method, a mixed condenser; and a
// shortcut column on the same feed.
fn test_every_key() {
	text := head + '
[unit.column]
type = "column"
stages = 22
feeds = { feed = 11 }
feed = "feed"
vapour = "gas"
distillate = "top"
side = "side"
vside = "vside"
free = "free"
bottoms = "bottom"
condenser = "partial-mixed"
reboiler = "partial"
pressure = "15 bar"
pressure_drop = "0.01 bar"
condenser_pressure = "14.8 bar"
draws = [{ port = "side", stage = 5, phase = "liquid", rate = "3 mol/s" },
	{ port = "vside", stage = 16, phase = "vapour", rate = 0.05 },
	{ port = "free", stage = 7, phase = "liquid" }]
heaters = [{ name = "intercooler", stage = 4, duty = "-50 kW" }]
specs = ["reflux_ratio = 2.5", "vapour.F = 5 mol/s", "bottoms.F = 55 mol/s", "free.F = 2 mol/s"]
estimates = { T_top = "290 K", T_bottom = "380 K", distillate = "40 mol/s", bottoms = "55 mol/s", reflux_ratio = 2.5 }
method = "auto"

[unit.short]
type = "shortcut_column"
feed = "feed2"
distillate = "top2"
bottoms = "bottom2"
light_key = "propane"
heavy_key = "n-butane"
recoveries = [0.98, 0.02]
reflux_factor = 1.3
pressure = "15 bar"
condenser = "total"

[feed.feed2]
T = "320 K"
P = "15 bar"
flow = "100 mol/s"
mole_fractions = { ethane = 0.1, propane = 0.3, n-butane = 0.5, n-pentane = 0.1 }
'
	l := load(text)!
	sol := l.solve()!
	assert sol.balance.component <= 1e-12 && sol.balance.energy <= 1e-10, '${sol.balance}'
	r := l.report(sol)
	u := unit_named(r, 'column')
	assert u.outlets == ['gas', 'top', 'side', 'vside', 'free', 'bottom']
	assert u.energy.map(it.name) == ['condenser', 'reboiler', 'intercooler']
	assert u.energy[2].rate == -50e3
	streams := r.streams.map(it.name)
	flow := fn [r] (name string) f64 {
		return r.streams.filter(it.name == name)[0].molar_flow
	}
	assert 'free' in streams
	assert math.abs(flow('side') - 3.0) <= 1e-12 && math.abs(flow('free') - 2.0) <= 1e-9
	assert math.abs(flow('gas') - 5.0) <= 1e-9
	c := u.column or { panic('no column') }
	// The condenser at its own pressure, the stages below 0.01 bar apart.
	assert c.stages[0].p == 14.8e5 && c.stages[1].p == 15e5 && c.stages[2].p == 15.01e5
	s := unit_named(r, 'short')
	sc := s.shortcut or { panic('no shortcut design') }
	assert sc.n > sc.n_min && sc.r > sc.r_min && sc.feed_stage > 1
	assert s.column == none
}

// real_trays are the depropanizer's with a Murphree efficiency for the column and another
// for its stripping section (M16's step 11, file format 11).
const real_trays = depropanizer.replace('format = 6', 'format = 11').replace('stages = 20', 'stages = 20
efficiency = "75 %"') + '
[[unit.column.efficiencies]]
from = 11
to = 19
efficiency = 0.6
'

// Efficiencies in a file, and in its report: each tray's beside its stage, and its K
// what the vapour in equilibrium with its liquid would have.
fn test_efficiencies_in_a_file() {
	l := load(real_trays)!
	sol := l.solve()!
	r := l.report(sol)
	c := unit_named(r, 'column').column or { panic('no column') }
	assert c.method == 'Naphtali–Sandholm, from perfect trays'
	for i, s in c.stages {
		eta := match true {
			i == 0 || i == 19 { 1.0 }
			i < 10 { 0.75 }
			else { 0.6 }
		}
		assert (s.efficiency or { 1.0 }) == eta && (s.efficiency == none) == (eta == 1.0), 'stage ${i + 1}'
		if i == 19 {
			break
		}
		for k, y in s.y {
			want := eta * s.k[k] * s.x[k] + (1.0 - eta) * c.stages[i + 1].y[k]
			assert math.abs(y - want) <= 1e-10, 'stage ${i + 1}, ${k}: ${y} against ${want}'
		}
	}
	perfect := load(depropanizer)!
	pure := perfect.solve()!
	p := perfect.report(pure)
	// More butane goes over the top.
	assert sol.units[0].outlets[0].flows[2] > pure.units[0].outlets[0].flows[2] + 0.5
	assert unit_named(p, 'column').column or { panic('') }.stages.all(it.efficiency == none)
	assert !p.json().contains('"efficiency"')
	// Every one of them can be varied, and is the same column at its own value.
	for key in ['unit.column.efficiency', 'unit.column.efficiencies[0].efficiency'] {
		input := l.input(key)!
		again := l.with([input], [input.value])!
		u := again.sheet.units[0].unit.calculate(l.fluid, sol.units[0].inlets)!
		assert u.outlets[0].flows == sol.units[0].outlets[0].flows, key
		better := l.with([input], [0.9])!.solve()!
		assert better.units[0].outlets[0].flows[2] < sol.units[0].outlets[0].flows[2], key
	}
}

// The vapour an absorber's top tray lets go isn't at equilibrium with anything, and as a
// stream it's what its flows, P and enthalpy make it, so that the column's balance and
// whatever takes the stream next agree.
fn test_a_vapour_product_of_a_real_tray() {
	text := 'format = 11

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
efficiency = "40 %"
'
	l := load(text)!
	sol := l.solve()!
	assert sol.balance.component <= 1e-12 && sol.balance.energy <= 1e-10, '${sol.balance}'
	c := l.report(sol).units[0].column or { panic('no column') }
	lean := sol.units[0].outlets[0]
	assert math.abs(lean.h - c.stages[0].h_vapour) <= 1e-9 * math.abs(lean.h)
	again := flowsheet.feed_ph(l.fluid, lean.flows, 20e5, lean.h)!
	assert math.abs(again.t - lean.t) <= 1e-9
	// The oil it carries over is more than the tray's T would let stay a gas.
	assert lean.t > c.stages[0].t
	assert lean.result.phases.len == 2, '${lean.result.phases.len}'
	// A draw's is by its own tray, whatever the top one's: here an equilibrium stage, whose
	// vapour is a stream as it stands.
	drawn := load(text.replace('bottoms = "rich"', 'side = "side"\nbottoms = "rich"\ndraws = [{ port = "side", stage = 2, phase = "vapour", rate = "5 mol/s" }]') + '
[[unit.column.efficiencies]]
from = 1
to = 1
efficiency = "100 %"
')!
	ds := drawn.solve()!
	dc := drawn.report(ds).units[0].column or { panic('no column') }
	side := ds.units[0].outlets[drawn.sheet.units[0].outlets.index('side')]
	top := ds.units[0].outlets[drawn.sheet.units[0].outlets.index('lean')]
	assert top.t == dc.stages[0].t && top.result.phases.len == 1
	assert math.abs(side.h - dc.stages[1].h_vapour) <= 1e-9 * math.abs(side.h)
	assert side.t > dc.stages[1].t && side.result.phases.len == 2
}

// What a column's table refuses, each at its line, with why.
fn test_refused() {
	ok := depropanizer
	assert refused(ok) == 'loaded'
	// Each: what replaces what, the key at fault, and why; and, where the
	// line isn't the replacement's, what is on it.
	cases := [
		['format = 6', 'format = 5', 'unit.column.type',
			'a column needs format 6 (M7), and this file is format 5', 'type = "column"'],
		['stages = 20', 'stages = 0', 'unit.column.stages', 'a column needs at least one stage, not 0'],
		['feeds = { feed = 10 }', 'feeds = { feed = 21 }', 'unit.column.feeds.feed',
			'feed feed is on stage 21, outside 1 to 20'],
		['condenser = "total"', 'condenser = "full"', 'unit.column.condenser',
			'a condenser is total, partial, partial-mixed or none'],
		['reboiler = "partial"', 'reboiler = "kettle"', 'unit.column.reboiler',
			'a reboiler is partial or none'],
		['specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]', 'specs = ["reflux_ratio = 2.5"]',
			'unit.column.specs', 'this column has 2 degrees of freedom'],
		['specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]',
			'specs = ["reflux_ratio = 2.5", "bottoms.F = 60 K"]', 'unit.column.specs',
			'spec 2, "bottoms.F = 60 K"'],
		['specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]',
			'specs = ["vapour.F = 2.5 mol/s", "bottoms.F = 60 mol/s"]', 'unit.column.specs',
			'spec 1, "vapour.F = 2.5 mol/s"'],
		['specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]',
			'specs = ["reflux_ratio <= 2.5", "bottoms.F = 60 mol/s"]', 'unit.column.specs',
			'spec 1, "reflux_ratio <= 2.5": a column\'s spec is an equation, with =, not a bound'],
		['specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]',
			'specs = ["reflux_ratio = 2.5", "bottoms.x[water] = 0.1"]', 'unit.column.specs',
			'spec 2, "bottoms.x[water] = 0.1": line 1, column 11: no water in bottoms.x[ ]'],
	]
	for c in cases {
		text := ok.replace(c[0], c[1])
		at := if c.len > 4 { c[4] } else { c[1] }
		line := text[..text.index(at) or { 0 }].count('\n') + 1
		got := refused(text)
		assert got.contains('line ${line}: ${c[2]}: ${c[3]}'), '${c[1]}: ${got}'
	}
	for c in [
		['format = 11', 'format = 10', 'unit.column.efficiency',
			"a tray's efficiency needs format 11 (M16), and this file is format 10",
			'efficiency = "75 %"'],
		['efficiency = "75 %"', 'efficiency = "130 %"', 'unit.column.efficiency', '', ''],
		['to = 19', 'to = 20', 'unit.column.efficiencies',
			'an efficiency is given to stages 11 to 20, and stage 20 is the reboiler', 'from = '],
		['to = 19', 'to = 19\nvalue = 2', 'unit.column.efficiencies[0].value', 'no key value here',
			'value = 2'],
	] {
		text := real_trays.replace(c[0], c[1])
		at := if c[4] == '' { c[1] } else { c[4] }
		line := text[..text.index(at) or { panic(at) }].count('\n') + 1
		got := refused(text)
		assert got.contains('line ${line}: ${c[2]}: ${c[3]}'), '${c[1]}: ${got}'
	}
	// Left out, it's a file not finished yet (format 9): it loads, and only a solve is refused.
	unfinished := load(real_trays.replace('to = 19', ''))!
	if _ := unfinished.solve() {
		assert false, 'it solved with no end to a run of trays'
	} else {
		assert err.msg().contains('to is missing'), err.msg()
	}
	assert refused(ok.replace('pressure = "15 bar"', 'pressure = "15 bar"\npressure_drop = "1 kPa"\nbottom_pressure = "16 bar"')).contains('unit.column.bottom_pressure: give a pressure drop or the bottom pressure, not both')
	// A draw on the condenser, refused at the column's table.
	draw := ok.replace('pressure = "15 bar"', 'pressure = "15 bar"\nside = "side"\ndraws = [{ port = "side", stage = 1, phase = "liquid", rate = "1 mol/s" }]')
	got := refused(draw)
	assert got.contains('unit.column: draw side is on the condenser or the reboiler'), got
	// A key nothing reads.
	assert refused(ok.replace('stages = 20', 'stages = 20\nstage = 3')).contains('unit.column.stage: no key stage here (did you mean stages?)')
	short := head + '
[unit.short]
type = "shortcut_column"
feed = "feed"
distillate = "top"
bottoms = "bottom"
light_key = "propane"
heavy_key = "n-butane"
recoveries = [0.98, 0.02]
reflux_factor = 1.3
pressure = "15 bar"
condenser = "total"
'
	assert refused(short) == 'loaded'
	assert refused(short.replace('recoveries = [0.98, 0.02]', 'recoveries = [0.98]')).contains("unit.short.recoveries: it's the light key's and the heavy key's fractions in the distillate")
	assert refused(short.replace('heavy_key = "n-butane"', 'heavy_key = "butane"')).contains('unit.short.heavy_key: no component butane')
	assert refused(short.replace('reflux_factor = 1.3', 'reflux_factor = 1.3\nreflux_ratio = 2')).contains('reflux_factor')
}

// What the feeds can't make, whatever the stages do, is refused before anything is
// solved: a distillate of 101 from a feed of 100 took 17 s to fail, and never said why.
fn test_asked_for_more_than_its_feeds() {
	ask := fn (specs string, more string) string {
		text := depropanizer.replace('specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]',
			'specs = [${specs}]\n${more}')
		l := load(text) or { return 'not loaded: ${err.msg()}' }
		l.solve() or { return err.msg() }
		return 'solved'
	}
	r := '"reflux_ratio = 2.5", '
	for specs, says in {
		'${r}"distillate.F = 101 mol/s"':                           'column: distillate is asked for at 101 mol/s, and its feeds bring 100 mol/s'
		'${r}"120 mol/s = bottoms.F"':                              'column: bottoms is asked for at 120 mol/s, and its feeds bring 100 mol/s'
		'${r}"distillate.F = 100 mol/s"':                           'column: distillate is asked for at 100 mol/s, all that its feeds bring, which leaves nothing for bottoms'
		'"distillate.F = 60 mol/s", "bottoms.F = 60 mol/s"':        'column: distillate and bottoms are asked for at 120 mol/s in all, and its feeds bring 100 mol/s'
		'${r}"distillate.n[propane] = 31 mol/s"':                   'column: Propane is asked for at 31 mol/s, and its feeds bring 30 mol/s of it'
		'${r}"distillate.x[propane] = 1.2"':                        'column: distillate is asked for with a mole fraction of 1.2 of Propane'
		'"distillate.F = 40 mol/s", "distillate.x[propane] = 0.8"': 'column: distillate is asked for at 40 mol/s with a mole fraction of 0.8 of Propane, which takes 32 mol/s of it, and its feeds bring 30 mol/s'
	} {
		got := ask(specs, '')
		assert got == 'flowsheet: ${says}', '${specs}: ${got}'
	}
	// A draw's own rate counts, by itself and beside a product's.
	draw := 'side = "side"\ndraws = [{ port = "side", stage = 5, phase = "liquid", rate = "RATE mol/s" }]\n'
	assert ask('${r}"distillate.F = 40 mol/s"', draw.replace('RATE', '100')).contains('distillate and side are asked for at 140 mol/s in all')
	assert ask('${r}"distillate.F = 40 mol/s"', draw.replace('RATE', '5')) == 'solved'
	// As much as there is of one, or nearly, isn't refused before it's tried.
	assert !ask('${r}"distillate.n[propane] = 29.7 mol/s"', '').contains('is asked for')
}

// A column in a recycle that's asked for more than its fresh feed: on the first pass
// the recycle has nothing in it, which is said, and an estimate of it gets past.
fn test_asked_for_more_than_its_fresh_feed() {
	text := '${head}
[unit.mixer]
type = "mixer"
in = ["feed", "back"]
out = "to column"
[unit.column]
type = "column"
stages = 20
feeds = { feed = 10 }
feed = "to column"
distillate = "top"
bottoms = "bottom"
condenser = "total"
reboiler = "partial"
pressure = "15 bar"
specs = ["reflux_ratio = 2.5", "bottoms.F = 120 mol/s"]
[unit.splitter]
type = "splitter"
in = "bottom"
out = ["product", "back"]
fractions = [0.5, 0.5]
'
	load(text)!.solve() or {
		assert err.msg().contains('column: bottoms is asked for at 120 mol/s, and its feeds bring 100 mol/s ('), err.msg()
		assert err.msg().contains('with no flow, on the way round a recycle: if there is an answer, an [estimate] of it may reach it)'), err.msg()
		tear := err.msg().all_after('mol/s (').all_before(' begins')
		assert tear in ['back', 'bottom', 'to column'], tear
		sol := load(text + '
[estimate."${tear}"]
T = "390 K"
P = "15 bar"
flow = "${if tear == 'back' { 60 } else { 120 }} mol/s"
mole_fractions = { ethane = 0.001, propane = 0.05, n-butane = 0.75, n-pentane = 0.199 }
')!.solve()!
		assert math.abs(sol.streams['bottom'].total() - 120.0) <= 1e-6
		assert math.abs(sol.streams['top'].total() - 40.0) <= 1e-6
		return
	}
	assert false
}

// A column in a recycle: part of its bottoms goes back to mix with the
// feed. The tears converge, the whole balances, and the column starts each
// pass from its answer in the pass before (flowsheet.Resumes).
fn test_a_recycle_through_a_column() {
	text := head + '
[unit.mix]
type = "mixer"
in = ["feed", "back"]
out = "mixed"

[unit.column]
type = "column"
stages = 20
feeds = { mixed = 10 }
mixed = "mixed"
distillate = "top"
bottoms = "bottom"
condenser = "total"
reboiler = "partial"
pressure = "15 bar"
specs = ["reflux_ratio = 2.5", "distillate.F = 40 mol/s"]

[unit.split]
type = "splitter"
in = "bottom"
out = ["back", "product"]
fractions = [0.2, 0.8]
'
	l := load(text)!
	sol := l.solve()!
	assert sol.history.len == 1
	assert sol.balance.component <= 1e-9 && sol.balance.energy <= 1e-9, '${sol.balance}'
	c := sol.units[1].column or { panic('no column') }
	assert c.method == 'Naphtali–Sandholm, from the last answer', c.method
	// By Newton (M13): the same answer, the column's derivatives its own
	// matrix's, and with the reflux ratio varied to a purity too.
	newton := load(text.replace('format = 6', 'format = 10') + '[solver]\nmethod = "newton"\n')!.solve()!
	b := newton.history[0]
	println('a column in a recycle: ${sol.history[0].residuals.len} passes, ${b.residuals.len} by Newton')
	assert b.solved_by == 'newton' && b.residuals.len <= 5
	same_streams(sol, newton, 1e-8)
	want := sol.streams['top'].result.z[1] + 0.002
	spec := '
[spec.purity]
vary = "unit.column.specs[0]"
between = [1.5, 8]
until = "top.y[propane] = ${want}"
'
	old := load(text + spec)!.solve()!
	both := load(text.replace('format = 6', 'format = 10') + spec + '[solver]\nmethod = "newton"\n')!.solve()!
	t := both.history[0]
	println('with a purity: ${old.history[0].spec_residuals.len} evaluations, ${t.spec_residuals.len} by Newton')
	assert t.solved_by == 'newton' && t.spec_residuals.len <= 7
	assert math.abs(both.specs[0].value - old.specs[0].value) <= 1e-6 * old.specs[0].value, '${both.specs[0].value} against ${old.specs[0].value}'
	same_streams(old, both, 1e-6)
}

fn same_streams(a flowsheet.Solution, b flowsheet.Solution, tol f64) {
	for name, s in a.streams {
		o := b.streams[name]
		for i, x in s.flows {
			assert math.abs(x - o.flows[i]) <= tol * (1.0 + s.total()), '${name} ${i}: ${x} against ${o.flows[i]}'
		}
		assert math.abs(s.t - o.t) <= tol * s.t && math.abs(s.p - o.p) <= tol * s.p, name
	}
}

// A study over the column's reflux ratio (criterion 10): the spec's right
// side is a number with its unit, so it can be varied as
// unit.column.specs[0]. Warm and cold give the same outputs to 1e-9 of
// themselves, and from its neighbour a point takes fewer of
// Naphtali–Sandholm's iterations than from D8's start.
fn test_a_study_over_the_reflux_ratio() {
	text := depropanizer.replace('format = 6', 'format = 6') + '
[study.reflux]
vary = [{ key = "unit.column.specs[0]", from = 2, to = 4, points = 9 }]
report = { propane = "top.y[propane]", condenser = "column.condenser" }
'
	l := load(text)!
	plan := l.studies[0]
	warm := study.run(l, plan)
	cold := study.run(l, plan, warm: false)
	assert warm.points.len == 9
	for k, p in warm.points {
		assert p.status == .solved, p.error
		for i, v in p.outputs {
			assert math.abs(v - cold.points[k].outputs[i]) <= 1e-9 * math.abs(v), '${k} ${i}'
		}
	}
	// One step of the study by hand: R = 2.75 from R = 2.5's answer.
	input := l.input('unit.column.specs[0]')!
	assert input.value == 2.5 && input.dim.is_dimensionless()
	base := l.solve()!
	next := l.with([input], [2.75])!
	from := next.solve_from(flowsheet.Start{
		last: base
	})!
	fresh := next.solve()!
	fc := from.units[0].column or { panic('no column') }
	cc := fresh.units[0].column or { panic('no column') }
	assert fc.method == 'Naphtali–Sandholm, from the last answer'
	assert fc.iterations < cc.iterations + cc.outer, '${fc.iterations} against ${cc.iterations} + ${cc.outer}'
	assert math.abs(from.streams['top'].t - fresh.streams['top'].t) <= 1e-9
}

// A flowsheet's spec (M8's D5) on a column's input: the reflux ratio for a
// distillate of 0.75 propane.
fn test_a_spec_on_a_column_input() {
	text := depropanizer.replace('format = 6', 'format = 6') + '
[spec.purity]
vary = "unit.column.specs[0]"
between = [1.5, 6]
until = "top.y[propane] = 0.74"
'
	l := load(text)!
	sol := l.solve()!
	assert math.abs(sol.streams['top'].result.z[1] - 0.74) <= 1e-9
	assert sol.specs[0].value > 1.5 && sol.specs[0].value < 6.0
	newton := load(text.replace('format = 6', 'format = 10') + '[solver]\nmethod = "newton"\n')!.solve()!
	b := newton.history[0]
	println('a purity by the reflux ratio: ${sol.history[0].spec_residuals.len} evaluations, ${b.spec_residuals.len} by Newton')
	assert b.solved_by == 'newton' && b.spec_residuals.len <= 7
	assert math.abs(newton.specs[0].value - sol.specs[0].value) <= 1e-7 * sol.specs[0].value
}

// Every number a column reads can be varied: made again at its own value,
// the column gives the same products, to the bit.
fn test_every_column_number_can_be_varied() {
	text := head + '
[unit.column]
type = "column"
stages = 20
feeds = { feed = 10 }
feed = "feed"
distillate = "top"
side = "side"
bottoms = "bottom"
condenser = "total"
reboiler = "partial"
pressure = "15 bar"
pressure_drop = "0.01 bar"
subcooling = "2 K"
draws = [{ port = "side", stage = 5, phase = "liquid", rate = "3 mol/s" }]
heaters = [{ name = "h", stage = 15, duty = "20 kW" }]
specs = ["reflux_ratio = 2.5", "bottoms.F = 60 mol/s"]
'
	l := load(text)!
	sol := l.solve()!
	mut keys := []string{}
	for r in l.readings_of('unit', 'column') {
		input := l.input(r.key)!
		assert input.value == r.value, r.key
		u := l.with([input], [input.value])!.sheet.units[0].unit
		o := u.calculate(l.fluid, sol.units[0].inlets)!
		assert o.outlets[0].flows == sol.units[0].outlets[0].flows, r.key
		keys << r.key
	}
	for want in ['unit.column.pressure', 'unit.column.pressure_drop', 'unit.column.subcooling',
		'unit.column.draws[0].rate', 'unit.column.heaters[0].duty', 'unit.column.specs[0]',
		'unit.column.specs[1]'] {
		assert want in keys, '${want}: ${keys}'
	}
	assert l.value(l.expression('column.condenser')!, sol)! == sol.units[0].energy[0].rate
}

// documented is each object's keys in docs/report-format.md, in order, by
// its path ('units[].column'), as flowsheet/report_test.v reads them.
fn documented() map[string][]string {
	text := os.read_file(os.join_path(@VMODROOT, 'docs', 'report-format.md')) or { panic(err) }
	mut out := map[string][]string{}
	mut paths := []string{}
	for line in text.split_into_lines() {
		if line.starts_with('## ') {
			paths = []
		} else if line.starts_with('### ') {
			paths = []
			for i, part in line.split('`') {
				if i % 2 == 1 {
					paths << part
					out[part] = []
				}
			}
		} else if line.starts_with('| `') {
			for p in paths {
				out[p] << line.all_after('| `').all_before('`')
			}
		}
	}
	return out
}

// A column's report and a shortcut column's have every key report format 6
// documents, in order, and nothing more.
fn test_the_column_report_is_as_documented() {
	doc := documented()
	l := load(testdata('depropanizer.toml'))!
	j := (json2.decode[json2.Any](l.report(l.solve()!).json())!).as_map()
	units := (j['units'] or { panic('no units') }).as_array().map(it.as_map())
	column := units.filter((it['name'] or { json2.Any('') }).str() == 'column')[0]
	assert column.keys() == doc['units[]']
	c := (column['column'] or { panic('no column') }).as_map()
	assert c.keys() == doc['units[].column']
	// Only a tray with an efficiency has the last.
	stage := doc['units[].column.stages[]']
	assert stage.last() == 'efficiency'
	assert (c['stages'] or { panic('') }).as_array()[1].as_map().keys() == stage[..stage.len - 1]
	assert (c['specs'] or { panic('') }).as_array()[0].as_map().keys() == doc['units[].column.specs[]']
	short := units.filter((it['name'] or { json2.Any('') }).str() == 'shortcut')[0]
	assert (short['shortcut'] or { panic('no shortcut') }).as_map().keys() == doc['units[].shortcut']
	assert (short['column'] or { panic('') }) is json2.Null
}

fn testdata(name string) string {
	return os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', name)) or { panic(err) }
}

// Models per unit (D16, criterion 11): a PR cooler feeds an NRTL column.
// The cooled stream crosses into NRTL at its T and P, its jump in the
// report, and the whole flowsheet balances with it counted; the column's
// products are NRTL's.
fn test_a_pr_cooler_feeding_an_nrtl_column() {
	text := 'format = 6

[components]
names = ["methanol", "water"]

[model]
equation = "PR"

[model.nrtl]
liquid = "NRTL"

[feed.feed]
T = "420 K"
P = "1 atm"
flow = "100 mol/s"
mole_fractions = { methanol = 0.5, water = 0.5 }

[unit.cooler]
type = "heater"
in = "feed"
out = "cooled"
outlet_T = "345 K"

[unit.column]
type = "column"
model = "nrtl"
stages = 15
feeds = { cooled = 8 }
cooled = "cooled"
distillate = "top"
bottoms = "bottom"
condenser = "total"
reboiler = "partial"
pressure = "1 atm"
specs = ["reflux_ratio = 1.5", "bottoms.F = 50 mol/s"]
'
	l := load(text)!
	sol := l.solve()!
	assert sol.crossings.len == 1 && sol.crossings[0].stream == 'cooled'
	assert sol.crossings[0].to == 'nrtl' && math.abs(sol.crossings[0].jump) > 1.0
	assert sol.balance.energy <= 1e-10 && sol.balance.component <= 1e-12, '${sol.balance}'
	// The distillate is NRTL's bubble-point liquid at stage 1's T.
	top := sol.streams['top']
	nrtl := l.models[0].fluid
	again := flowsheet.feed_tp(nrtl, top.flows, top.t, top.p)!
	assert math.abs(again.h - top.h) <= 1e-6 * math.abs(top.h)
}
