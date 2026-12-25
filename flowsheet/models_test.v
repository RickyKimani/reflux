// Models per unit (M7 step 9, D16, criterion 11): [model.NAME] tables
// beside [model], a unit's `model`, a stream flashed again where it enters
// a unit of another model, its enthalpy's jump reported and counted in the
// whole flowsheet's balance, and what the file refuses.
import flowsheet
import json2
import math
import os

const text = 'format = 6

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

[feed.wash]
T = "300 K"
P = "1 atm"
flow = "10 mol/s"
mole_fractions = { methanol = 0, water = 1 }

[unit.cooler]
type = "heater"
in = "feed"
out = "cooled"
outlet_T = "352 K"

[unit.mix]
type = "mixer"
model = "nrtl"
in = ["cooled", "wash"]
out = "mixed"

[unit.drum]
type = "flash_drum"
model = "nrtl"
in = "mixed"
vapour = "vapour"
liquid = "liquid"
duty = "0 W"
'

// A PR cooler's vapour enters an NRTL mixer: flashed again at its T and P
// in NRTL, its enthalpy jumps by the two models' difference there, which
// the report gives and the whole balance counts. The wash is a feed into
// the NRTL mixer, read in NRTL, so it crosses nothing.
fn test_a_stream_crosses_models() {
	l := flowsheet.load_text(text)!
	assert l.models.map(it.name) == ['nrtl']
	assert l.sheet.units.map(it.model) == ['', 'nrtl', 'nrtl']
	sol := l.solve()!
	assert sol.crossings.len == 1
	c := sol.crossings[0]
	assert c.stream == 'cooled' && c.from == '' && c.to == 'nrtl'
	// The jump, from the two models apart: the cooler's outlet in PR, the
	// same flows at its T and P in NRTL.
	cooled := sol.streams['cooled']
	nrtl := l.models[0].fluid
	again := flowsheet.feed_tp(nrtl, cooled.flows, cooled.t, cooled.p)!
	want := (again.h - cooled.h) * cooled.total()
	assert math.abs(c.jump - want) <= 1e-9 * math.abs(want), '${c.jump} against ${want}'
	assert math.abs(c.jump) > 1.0, 'the two models agree to ${c.jump} W: no test of the jump'
	// The mixer took it in NRTL: its inlet is the stream flashed again.
	mix := sol.units[1]
	assert mix.inlets[0].h == again.h
	// The whole balance closes with the jump counted, and wouldn't without:
	// the feeds' enthalpy and the duties less the products', from the
	// streams themselves, is the jump's negative.
	assert sol.balance.energy <= 1e-10, '${sol.balance}'
	mut open := 0.0
	for f in ['feed', 'wash'] {
		open += sol.streams[f].h * sol.streams[f].total()
	}
	for u in sol.units {
		for e in u.energy {
			open += e.rate
		}
	}
	for name in sol.products {
		open -= sol.streams[name].h * sol.streams[name].total()
	}
	assert math.abs(open + c.jump) <= 1e-9 * math.abs(c.jump), '${open} against ${c.jump}'
	// The wash, a feed into the NRTL mixer, is read in NRTL: its H is
	// NRTL's at 300 K and 1 atm.
	wash := flowsheet.feed_tp(nrtl, [0.0, 10.0], 300.0, 101325.0)!
	assert sol.streams['wash'].h == wash.h
	// The report gives the model and the crossing, and each stream in its
	// own model.
	r := l.report(sol)
	assert r.models.len == 1 && r.models[0].name == 'nrtl' && r.models[0].model.liquid == 'NRTL'
	assert r.crossings.len == 1 && r.crossings[0].jump == c.jump
	vapour := r.streams.filter(it.name == 'vapour')[0]
	assert vapour.h == sol.streams['vapour'].h
}

// A tear's estimate is read in the model of the unit that makes it (D16),
// as a feed is in its taker's: a recycle made by an NRTL splitter, its
// estimate NRTL's at its T and P, not [model]'s PR. One [model.NAME] is
// enough for the estimates to be read so (M14 step 17 reads them only
// where a unit has a model of its own).
fn test_an_estimate_is_read_in_its_makers_model() {
	looped := text.replace('in = ["cooled", "wash"]', 'in = ["cooled", "wash", "back"]').replace('liquid = "liquid"',
		'liquid = "bottoms"') + '
[unit.split]
type = "splitter"
model = "nrtl"
in = "bottoms"
out = ["back", "liquid"]
fractions = [0.2, 0.8]

[estimate.back]
T = "330 K"
P = "1 atm"
flow = "10 mol/s"
mole_fractions = { methanol = 0.3, water = 0.7 }
'
	l := flowsheet.load_text(looped)!
	assert l.sheet.units.map(it.model) == ['', 'nrtl', 'nrtl', 'nrtl']
	nrtl := flowsheet.feed_tp(l.models[0].fluid, [3.0, 7.0], 330.0, 101325.0)!
	pr := flowsheet.feed_tp(l.fluid, [3.0, 7.0], 330.0, 101325.0)!
	back := l.params.estimates['back'] or { panic('no estimate') }
	assert back.h == nrtl.h, "${back.h} against NRTL's ${nrtl.h}"
	assert back.h != pr.h, 'the two models agree: no test'
	assert l.plan.blocks.any('back' in it.tears)
}

// Without a [model.NAME] nothing crosses, and nothing is reported.
fn test_one_model_has_no_crossings() {
	one := text.replace('model = "nrtl"\n', '')
	l := flowsheet.load_text(one)!
	sol := l.solve()!
	assert sol.crossings.len == 0
	r := l.report(sol)
	assert r.crossings.len == 0 && r.models.len == 1
}

fn refused(t string) string {
	flowsheet.load_text(t) or { return err.msg() }
	return 'loaded'
}

// A model a unit names must be the file's; and models per unit are format 6.
fn test_refused() {
	assert refused(text) == 'loaded'
	got := refused(text.replace('model = "nrtl"\nin = ["cooled", "wash"]', 'model = "uniquac"\nin = ["cooled", "wash"]'))
	assert got.contains('unit.mix.model: no model uniquac in the file: its models are nrtl'), got
	five := text.replace('format = 6', 'format = 5')
	assert refused(five).contains('model.nrtl: a model of its own, [model.nrtl], needs format 6 (M7), and this file is format 5')
	bare := five.replace('[model.nrtl]\nliquid = "NRTL"\n', '')
	assert refused(bare).contains('unit.mix.model: a unit of its own model needs format 6 (M7), and this file is format 5')
}

// The report's models and crossings have the keys report format 6
// documents, in order.
fn test_the_report_is_as_documented() {
	l := flowsheet.load_text(text)!
	r := l.report(l.solve()!)
	j := (json2.decode[json2.Any](r.json())!).as_map()
	doc := documented()
	models := (j['models'] or { panic('') }).as_array()
	assert models[0].as_map().keys() == doc['models[]']
	crossings := (j['crossings'] or { panic('') }).as_array()
	assert crossings[0].as_map().keys() == doc['crossings[]']
}

// documented is each object's keys in docs/report-format.md, in order, by
// its path, as flowsheet/report_test.v reads them.
fn documented() map[string][]string {
	t := os.read_file(os.join_path(@VMODROOT, 'docs', 'report-format.md')) or { panic(err) }
	mut out := map[string][]string{}
	mut paths := []string{}
	for line in t.split_into_lines() {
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
