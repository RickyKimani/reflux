// The extractor (M16's D14, criterion 7): the published cases, a second source at 40
// digits, decanters joined in reflux, and each stage's liquids found again by a flash.
import columns
import flash
import flowsheet
import flowsheet.tangentcheck
import json2
import math
import os
import reactors

struct Pair {
	i      string
	j      string
	tau_ij f64
	tau_ji f64
	alpha  f64
}

struct Case {
	name      string
	feed      []f64
	solvent   []f64
	extract   [][]f64
	raffinate [][]f64
	moves     map[string][]Move
}

// Move is each product's slopes with one flow.
struct Move {
	extract   []f64
	raffinate []f64
}

struct Example {
	extract   []f64
	raffinate []f64
	stages    [][]f64
}

struct Fixture {
	source     string
	components []string
	pairs      []Pair
	printed    map[string]Example
	cases      []Case
}

const from_file = os.read_file(os.join_path(@VMODROOT, 'testdata', 'm16_extractor.json')) or {
	panic(err)
}
const fixture = json2.decode[Fixture](from_file) or { panic(err) }

fn makers() map[string]flowsheet.Maker {
	mut m := columns.makers()
	for kind, maker in reactors.makers() {
		m[kind] = maker
	}
	return m
}

fn load(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, makers: makers())
}

fn solved(text string) !(flowsheet.Loaded, flowsheet.Solution) {
	l := load(text)!
	return l, l.solve()!
}

// model is the fixture's liquids, which are Seader's.
fn model() string {
	mut out := 'format = 11
[components]
names = [${fixture.components.map('"${it}"').join(', ')}]
[model]
liquid = "NRTL"
'
	for p in fixture.pairs {
		out += '[[model.pairs]]
a = "${p.i}"
b = "${p.j}"
tau_ab = "${p.tau_ij}"
tau_ba = "${p.tau_ji}"
alpha = "${p.alpha}"
'
	}
	return out
}

fn feed(name string, t string, flows []f64) string {
	mut parts := []string{}
	for i, f in flows {
		if f > 0.0 {
			parts << '"${fixture.components[i]}" = "${f} mol/s"'
		}
	}
	return '[feed.${name}]
T = "${t}"
P = "1 atm"
molar_flows = { ${parts.join(', ')} }
'
}

// washer is an extractor on the fixture's liquids, both fed at 25 °C.
fn washer(stages int, hydrocarbons []f64, solvent []f64, how string) string {
	return model() + feed('oil', '25 degC', hydrocarbons) + feed('solvent', '25 degC', solvent) + '[unit.washer]
type = "extractor"
feed = "oil"
solvent = "solvent"
raffinate = "raffinate"
extract = "extract"
stages = ${stages}
${how}
'
}

const cold = 'T = "20 degC"'
const apart = 'adiabatic = true'

fn refusal(text string) string {
	_, _ := solved(text) or { return err.msg() }
	return 'solved'
}

fn seader_a(how string) string {
	return washer(5, [300.0, 100, 0, 0], [0.0, 0, 750, 250], how)
}

// Every flow of every stage is the second source's, held at a T and with no heat added:
// this NRTL's constants don't move with T, so no more do its answers.
fn test_each_stage_is_the_second_sources() {
	mut worst := 0.0
	for c in fixture.cases {
		for how in [cold, apart] {
			_, sol := solved(washer(c.extract.len, c.feed, c.solvent, how))!
			x := sol.units[0].extractor or { panic('no stages') }
			total := total_of(c.feed) + total_of(c.solvent)
			assert x.stages.len == c.extract.len
			for j, s in x.stages {
				for i in 0 .. 4 {
					worst = math.max(worst, math.abs(s.raffinate * s.x[i] - c.raffinate[j][i]) / total)
					worst = math.max(worst, math.abs(s.extract * s.y[i] - c.extract[j][i]) / total)
				}
			}
			raffinate, extract := sol.streams['raffinate'], sol.streams['extract']
			for i in 0 .. 4 {
				worst = math.max(worst, math.abs(raffinate.flows[i] - c.raffinate.last()[i]) / total)
				worst = math.max(worst, math.abs(extract.flows[i] - c.extract[0][i]) / total)
			}
			assert x.iterations <= 9, '${c.name}: ${x.iterations}'
			assert x.start == 'the two liquids its feed and solvent make together'
		}
	}
	println('each flow over the whole: ${worst:.2e}')
	assert worst <= 1e-12
}

fn total_of(x []f64) f64 {
	mut s := 0.0
	for v in x {
		s += v
	}
	return s
}

// Seader, Henley and Roper's example 10.5, to the figures it prints: its flows, and all
// but three of a stage's forty mole fractions, which are one more or less in the last.
fn test_the_published_example() {
	for name, solvent in {
		'A': [0.0, 0, 750, 250]
		'B': [0.0, 0, 500, 500]
	} {
		want := fixture.printed[name]
		_, sol := solved(washer(5, [300.0, 100, 0, 0], solvent, cold))!
		x := sol.units[0].extractor or { panic('no stages') }
		for i in 0 .. 4 {
			assert math.abs(sol.streams['extract'].flows[i] - want.extract[i]) <= 0.0501, '${name} ${i}'
			assert math.abs(sol.streams['raffinate'].flows[i] - want.raffinate[i]) <= 0.0501, '${name} ${i}'
		}
		for j, row in want.stages {
			s := x.stages[j]
			assert math.abs(s.extract - row[0]) <= 0.0501, 'stage ${j + 1}: ${s.extract} against ${row[0]}'
			for i in 0 .. 4 {
				assert math.abs(s.y[i] - row[1 + i]) <= 0.00013, 'stage ${j + 1} y${i}: ${s.y[i]} against ${row[1 + i]}'
				assert math.abs(s.x[i] - row[5 + i]) <= 0.00013, 'stage ${j + 1} x${i}: ${s.x[i]} against ${row[5 + i]}'
			}
		}
	}
}

// One stage is a decanter, which finds its liquids by a flash.
fn test_one_stage_is_the_decanter() {
	for how in [cold, apart] {
		text := washer(1, [300.0, 100, 0, 0], [20.0, 5, 700, 200], how)
		_, one := solved(text)!
		_, other := solved(text.all_before('[unit.washer]') + '[unit.pot]
type = "decanter"
in = ["oil", "solvent"]
vapour = "none"
light = "raffinate"
heavy = "extract"
${if how == cold { how } else { 'duty = "0 W"' }}
')!
		for name in ['raffinate', 'extract'] {
			same(one.streams[name], other.streams[name], 1e-11, '${how} ${name}')
		}
		if how == cold {
			d, e := one.units[0].energy[0].rate, other.units[0].energy[0].rate
			assert math.abs(d - e) <= 1e-9 * math.abs(e), '${d} against ${e}'
		}
	}
}

fn same(a flowsheet.Stream, b flowsheet.Stream, tol f64, at string) {
	for i, n in a.flows {
		assert math.abs(n - b.flows[i]) <= tol * b.total(), '${at}: flow ${i} ${n} against ${b.flows[i]}'
	}
	assert math.abs(a.t - b.t) <= tol * b.t, '${at}: ${a.t} K against ${b.t} K'
	assert math.abs(a.h - b.h) <= tol * 8.314 * 300.0 * 100.0, '${at}: H ${a.h} against ${b.h}'
	assert a.p == b.p
}

// Five stages are five decanters, each fed by its neighbours, solved as a flowsheet.
fn test_five_stages_are_five_decanters() {
	for how in [cold, apart] {
		mut text := seader_a(how).all_before('[unit.washer]') +
			'[solver]\nmethod = "newton"\ntol = 1e-12\n'
		for j in 1 .. 6 {
			if j > 1 {
				text += feed('e${j}', '20 degC', [20.0, 50, 740, 250]).replace('feed.', 'estimate.')
			}
			text += '[unit.pot${j}]
type = "decanter"
in = ["${if j == 1 { 'oil' } else { 'r${j - 1}' }}", "${if j == 5 { 'solvent' } else { 'e${j + 1}' }}"]
vapour = "none${j}"
light = "r${j}"
heavy = "e${j}"
${if how == cold { how } else { 'duty = "0 W"' }}
'
		}
		_, joined := solved(text)!
		_, sol := solved(seader_a(how))!
		x := sol.units[0].extractor or { panic('no stages') }
		same(sol.streams['raffinate'], joined.streams['r5'], 1e-9, how)
		same(sol.streams['extract'], joined.streams['e1'], 1e-9, how)
		for j, s in x.stages {
			r, e := joined.streams['r${j + 1}'], joined.streams['e${j + 1}']
			assert math.abs(s.t - r.t) <= 1e-9 * r.t, '${how} stage ${j + 1}'
			assert math.abs(s.raffinate - r.total()) <= 1e-9 * r.total(), '${how} stage ${j + 1}'
			assert math.abs(s.extract - e.total()) <= 1e-9 * e.total(), '${how} stage ${j + 1}'
			for i in 0 .. 4 {
				assert math.abs(s.x[i] - r.result.z[i]) <= 1e-9, '${how} stage ${j + 1}'
				assert math.abs(s.y[i] - e.result.z[i]) <= 1e-9, '${how} stage ${j + 1}'
				if s.x[i] > 0.0 {
					assert math.abs(s.k[i] - s.y[i] / s.x[i]) <= 1e-12 * s.k[i]
				}
			}
		}
	}
}

// systems are liquids of other kinds: each its model, the feed, the solvent, and how.
const systems = [
	['["water", "acetic acid", "ethyl acetate"]', 'liquid = "UNIFAC-LLE"', '70, 20, 0', '1, 0, 150',
		apart],
	['["water", "acetone", "toluene"]', 'liquid = "UNIFAC-LLE"', '60, 40, 0', '0, 0, 50', apart],
	['["n-hexane", "methanol", "water"]', 'equation = "CPA"', '50, 30, 0', '0, 0, 40', cold],
	['["n-hexane", "ethanol", "water"]', 'equation = "PSRK"', '50, 10, 0', '0, 0, 40', apart],
]

// Whatever the model, each stage's flows are its neighbours', its heat too, and what's
// on it comes to the same two liquids by a flash that knows nothing of the rest.
fn test_every_stage_from_scratch() {
	mut texts := [seader_a(cold), seader_a(apart)]
	for s in systems {
		names := s[0].trim('[]').split(', ')
		mut text := 'format = 11\n[components]\nnames = ${s[0]}\n[model]\n${s[1]}\n'
		for k, name in ['oil', 'solvent'] {
			flows := s[2 + k].split(', ')
			mut parts := []string{}
			for i, n in names {
				if flows[i] != '0' {
					parts << '${n} = "${flows[i]} mol/s"'
				}
			}
			text += '[feed.${name}]\nT = "${25 + 5 * k} degC"\nP = "1 atm"\nmolar_flows = { ${parts.join(', ')} }\n'
		}
		texts << text + '[unit.washer]' +
			washer(4, []f64{}, []f64{}, s[4]).all_after('[unit.washer]')
	}
	for text in texts {
		l, sol := solved(text)!
		x := sol.units[0].extractor or { panic('no stages') }
		oil, solvent := sol.streams['oil'], sol.streams['solvent']
		whole := oil.total() + solvent.total()
		held := text.contains(cold)
		mut heat := 0.0
		for j, s in x.stages {
			mut z := []f64{}
			mut left := []f64{}
			for i in 0 .. s.x.len {
				from_feed := if j == 0 {
					oil.flows[i]
				} else {
					x.stages[j - 1].raffinate * x.stages[j - 1].x[i]
				}
				from_solvent := if j == x.stages.len - 1 {
					solvent.flows[i]
				} else {
					x.stages[j + 1].extract * x.stages[j + 1].y[i]
				}
				z << from_feed + from_solvent
				left << from_feed + from_solvent - s.raffinate * s.x[i] - s.extract * s.y[i]
			}
			for d in left {
				assert math.abs(d) <= 1e-11 * whole
			}
			assert math.abs(total_of(s.x) - 1.0) <= 1e-12 && math.abs(total_of(s.y) - 1.0) <= 1e-12
			r := flash.pt(l.fluid.model, s.t, s.p, z)!
			assert r.phases.len == 2, 'stage ${j + 1}: ${r.phases.len} phases'
			for want in [s.x, s.y] {
				mut off := 9.0
				for ph in r.phases {
					mut far := 0.0
					for i, n in ph.state.n {
						far = math.max(far, math.abs(n - want[i]))
					}
					off = math.min(off, far)
				}
				assert off <= 1e-8, 'stage ${j + 1}: ${off} from its flash'
			}
			// Its heat, each liquid's enthalpy from the model afresh.
			mut h := s.raffinate * enthalpy(l, s.t, s.p, s.x)! + s.extract * enthalpy(l, s.t,
				s.p, s.y)!
			if j == 0 {
				h -= oil.h * oil.total()
			} else {
				b := x.stages[j - 1]
				h -= b.raffinate * enthalpy(l, b.t, b.p, b.x)!
			}
			if j == x.stages.len - 1 {
				h -= solvent.h * solvent.total()
			} else {
				b := x.stages[j + 1]
				h -= b.extract * enthalpy(l, b.t, b.p, b.y)!
			}
			assert math.abs(h - s.duty) <= 1e-8 * 8.314 * 300.0 * whole, 'stage ${j + 1}: ${h} W against ${s.duty}'
			heat += s.duty
			if held {
				assert math.abs(s.t - 293.15) <= 1e-9
				// The two ends cool what's fed.
				assert (j > 0 && j < x.stages.len - 1) || s.duty != 0.0
			} else {
				assert s.duty == 0.0
			}
		}
		if held {
			d := sol.units[0].energy[0]
			assert d.name == 'duty'
			assert math.abs(d.rate - heat) <= 1e-9 * 8.314 * 300.0 * whole
		} else {
			assert sol.units[0].energy.len == 0
		}
		assert sol.streams['raffinate'].flows.len == x.stages.last().x.len
	}
}

fn enthalpy(l flowsheet.Loaded, t f64, p f64, x []f64) !f64 {
	return l.fluid.props(l.fluid.model.phase(t, p, x, .liquid)!).h
}

// What each side took of the other.
fn test_what_was_taken_and_lost() {
	c := fixture.cases.filter(it.name == 'some of everything')[0]
	_, sol := solved(washer(c.extract.len, c.feed, c.solvent, cold))!
	x := sol.units[0].extractor or { panic('no stages') }
	assert x.taken.map(it.component) == [0, 1]
	assert x.lost.map(it.component) == [2, 3]
	for s in x.taken {
		i := s.component
		assert math.abs(s.fraction - c.extract[0][i] / (c.feed[i] + c.solvent[i])) <= 1e-11
	}
	for s in x.lost {
		i := s.component
		assert math.abs(s.fraction - c.raffinate.last()[i] / (c.feed[i] + c.solvent[i])) <= 1e-11
	}
}

// With no answer, the stage where the liquids would be one, and what would part them.
fn test_what_is_refused_and_why() {
	too_much := refusal(washer(7, [160.0, 240, 0, 0], [0.0, 0, 3800, 200], cold))
	assert too_much == 'flowsheet: washer: stage 7 would have no raffinate, since all the solvent there is dissolves all of the feed at 293.15 K and 101325 Pa: with less solvent there would be two liquids'
	too_little := refusal(washer(3, [160.0, 240, 0, 0], [0.0, 0, 0, 0.2], cold))
	assert too_little.contains('stage 1 would have no extract, since the feed dissolves all the solvent there is at 293.15 K'), too_little
	never := refusal(washer(3, [0.0, 0, 100, 0], [0.0, 0, 0, 100], apart))
	assert never.contains('its feed and solvent mix fully at 29'), never
	assert never.contains('whatever there is of each, so stage 1 would have one liquid'), never
	boils := refusal(washer(3, [300.0, 100, 0, 0], [0.0, 0, 750, 250], 'T = "95 degC"'))
	assert boils.contains('its feed and solvent together would boil at 368.15 K and 101325 Pa, and its stages take liquids alone'), boils
	dry := refusal(washer(3, [300.0, 100, 0, 0], [0.0, 0, 750, 250], '${cold}\nP = "2 atm"'))
	assert dry.contains('washer') && dry.contains('202650 Pa'), dry
}

// The file's own refusals, each at its line.
fn test_the_table_is_read() {
	good := seader_a(cold)
	for change in [
		['stages = 5', 'stages = 0', 'unit.washer.stages: an extractor needs at least one stage, not 0'],
		['stages = 5', 'stages = 2.5', 'stages'],
		['T = "20 degC"\n', '', 'T'],
		['T = "20 degC"', 'T = "20 degC"\nadiabatic = true', 'adiabatic'],
		['T = "20 degC"', 'adiabatic = false',
			'give T for stages held at a temperature, or adiabatic = true for no heat added'],
		['T = "20 degC"', 'T = "20 bar"', 'T'],
		['T = "20 degC"', 'T = "20 degC"\nreflux = 2', 'reflux'],
		['format = 11', 'format = 10', 'an extractor needs format 11 (M16), and this file is format 10'],
	] {
		text := good.all_before('[unit.washer]').replace(change[0], change[1]) + '[unit.washer]' +
			good.all_after('[unit.washer]').replace(change[0], change[1])
		assert text != good, change[0]
		why := refusal(text)
		assert why.contains(change[2]), '${change[1]}: ${why}'
		assert why.contains('line ') || why.contains('washer: '), why
	}
	// With no stages yet it's a unit still to finish, which only a solve refuses.
	unfinished := load(good.replace('stages = 5\n', ''))!
	why := if _ := unfinished.solve() { 'solved' } else { err.msg() }
	assert why.contains('stages is missing'), why
	for p in [columns.ExtractorParams{
		stages: 0
	}, columns.ExtractorParams{
		stages: 2
		t:      -1.0
	}, columns.ExtractorParams{
		stages: 2
		t:      math.nan()
	}, columns.ExtractorParams{
		stages: 2
		p:      math.inf(1)
	}] {
		columns.new_extractor('x', p) or { continue }
		assert false, '${p}'
	}
	// Its pressure, where it's given, is every stage's and both products'.
	_, sol := solved(washer(2, [300.0, 100, 0, 0], [0.0, 0, 750, 250], '${cold}\nP = "0.9 atm"'))!
	assert sol.streams['extract'].p == 0.9 * 101325.0
	x := sol.units[0].extractor or { panic('no stages') }
	assert x.stages.all(it.p == 0.9 * 101325.0)
}

// leaves is water with a solute in it, fed at 20 °C to so many stages against a solvent.
fn leaves(solute string, solvent string, n int, water f64, taken f64, much f64, how string) string {
	return 'format = 11
[components]
names = ["water", "${solute}", "${solvent}"]
[model]
liquid = "UNIFAC-LLE"
[feed.oil]
T = "20 degC"
P = "1 atm"
molar_flows = { water = "${water} mol/s", "${solute}" = "${taken} mol/s" }
[feed.solvent]
T = "20 degC"
P = "1 atm"
molar_flows = { "${solvent}" = "${much} mol/s" }
[unit.washer]' +
		washer(n, []f64{}, []f64{}, how).all_after('[unit.washer]')
}

// Where all of it is nearly one liquid, Newton starts too far off, and is led there from
// more solvent, by steps that halve. How many is a number that can't grow.
fn test_near_the_edge_it_is_led_there() {
	for c in [
		// n, water, acetone, toluene, no heat added, the solvent it's led from, the steps
		[6.0, 4.0036200187883875, 3.257550206122903, 0.2315301471583002, 0, 4, 21],
		[7.0, 4.09983003673028, 4.192960649788362, 0.38654579293464814, 1, 2, 19],
	] {
		_, sol := solved(leaves('acetone', 'toluene', int(c[0]), c[1], c[2], c[3], if c[4] == 0.0 {
			cold
		} else {
			apart
		}))!
		x := sol.units[0].extractor or { panic('no stages') }
		println('${x.stages.len} stages from ${x.start}, in ${x.iterations}')
		assert x.start.starts_with('the answer with ${int(c[5])} times its solvent, followed in ')
		steps := x.start.all_after('followed in ').int()
		assert steps > 5 && steps <= int(c[6]) && x.iterations <= 3
		// With no heat added it was led there at one T, and then its heat was balanced.
		if c[4] == 1.0 {
			assert math.abs(x.stages[0].t - x.stages.last().t) > 0.1
		}
	}
}

// The feed's end gathers what's taken out, until a stage's two liquids are one: there the
// answer ends, though the feed and all its solvent still make two. It's said how much solvent
// that is, and there's an answer just above it and none just below.
fn test_a_stage_whose_liquids_become_one() {
	water, acid, much := 9.280996268465195, 1.8553187071204271, 0.425076232128921
	why := refusal(leaves('acetic acid', 'ethyl acetate', 9, water, acid, much, cold))
	assert why == "flowsheet: washer: stage 1's two liquids would mix: they become one at about 1.32 times its solvent, and it needs more than that, or fewer stages"
	_, above := solved(leaves('acetic acid', 'ethyl acetate', 9, water, acid, 1.325 * much, cold))!
	x := above.units[0].extractor or { panic('no stages') }
	apart_by := x.stages.map(math.abs(it.x[0] - it.y[0]))
	println('stage 1 apart by ${apart_by[0]}, stage 2 by ${apart_by[1]}')
	assert apart_by[0] < 0.005 && apart_by[1] > 0.2
	below := refusal(leaves('acetic acid', 'ethyl acetate', 9, water, acid, 1.315 * much, cold))
	assert below.contains("stage 1's two liquids would mix: they become one at about 1.004 times"), below
	// One stage has the two liquids that all of it makes.
	_, _ := solved(leaves('acetic acid', 'ethyl acetate', 1, water, acid, much, cold))!
	// With no heat added it's found at the T it all comes to together, near where it is. On the
	// way there Newton can take stage 3's two liquids for one, which isn't where it ends.
	for by, there in {
		'1':    false
		'1.07': false
		'1.09': true
	} {
		text := leaves('acetone', 'toluene', 3, 3.4264098025092693, 2.1425041375321894, by.f64() * 0.11204518523223271,
			apart)
		why_not := refusal(text)
		assert (why_not == 'solved') == there, '${by}: ${why_not}'
		assert there || why_not.contains("stage 1's two liquids would mix"), why_not
		assert by != '1' || why_not.contains('at about 1.08'), why_not
	}
}

// Four hundred times as much solvent takes nearly all the acetone at every stage, and the
// last has a part of it in 1e50. Newton has steps enough to come to that.
fn test_a_solvent_that_takes_nearly_everything() {
	_, sol := solved(leaves('acetone', 'toluene', 16, 9.63230241275495, 1.6206368053258204,
		4389.165570761049, apart))!
	x := sol.units[0].extractor or { panic('no stages') }
	assert x.start == 'the two liquids its feed and solvent make together'
	last := x.stages.last().x[1]
	println('${x.iterations} iterations to an acetone of ${last}')
	assert last > 0.0 && last < 1e-40
	assert x.iterations <= 66
}

// Its derivatives, held to differences and to what it conserves, and to the slopes the
// second source solved for.
fn test_its_derivatives() {
	for k, how in [cold, '${apart}\nP = "0.95 atm"', cold] {
		// The solvent's pressure is the lower, and so the stages'. The last is one stage,
		// which both inlets enter.
		text := washer([3, 3, 1][k], [300.0, 100, 0, 0], [5.0, 2, 750, 250], how).replace_once('"1 atm"',
			'"1.2 atm"')
		tangentcheck.hold(load(text)!, 'washer', {
			'': tangentcheck.Limits{
				off:      1e-5
				conserve: 1e-12
			}
		})!
	}
	// Water in neither inlet, and then some in either.
	dry := washer(3, [300.0, 100, 0, 0], [0.0, 0, 750, 0], cold).replace_once('"1 atm"',
		'"1.2 atm"')
	tangentcheck.hold(load(dry)!, 'washer', {
		'': tangentcheck.Limits{
			off:      1e-5
			conserve: 1e-12
		}
	})!
	c := fixture.cases[0]
	l, sol := solved(seader_a(cold))!
	mut inputs := []flowsheet.Input{}
	mut want := []Move{}
	for i, name in fixture.components {
		fed, at := if c.feed[i] > 0.0 { 'oil', 'feed' } else { 'solvent', 'solvent' }
		inputs << l.input('feed.${fed}.molar_flows.${name}')!
		want << c.moves[at][i]
	}
	mut outputs := []string{}
	for product in ['extract', 'raffinate'] {
		outputs << fixture.components.map("${product}.n['${it}']")
	}
	got := l.slopes(sol, inputs, outputs.map(l.expression(it)!))!
	mut worst := 0.0
	for k in 0 .. outputs.len {
		for j, w in want {
			slope := if k < 4 { w.extract[k] } else { w.raffinate[k - 4] }
			worst = math.max(worst, math.abs(got[j][k].value - slope))
		}
	}
	println('its slopes with each flow fed: ${worst:.2e}')
	assert worst <= 1e-10
}

// On a recycle it's stood in for till there's solvent for it, and no answer has one; from
// its last answer it has nothing left to do.
fn test_in_a_recycle_and_again() {
	path := os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'extraction.toml')
	l := flowsheet.load(path, makers: makers())!
	sol := l.solve()!
	for u in sol.units {
		if x := u.extractor {
			assert x.start == 'the last answer', 'its last pass from ${x.start}'
		}
	}
	assert sol.units.filter(it.extractor != none).len == 2
	again := l.solve_from(flowsheet.Start{ last: sol })!
	for u in again.units {
		if x := u.extractor {
			assert x.start == 'the last answer'
			assert x.iterations <= 1
		}
	}
}

// Its report has every key the format documents, in order, and nothing more.
fn test_the_report_is_as_documented() {
	text := os.read_file(os.join_path(@VMODROOT, 'docs', 'report-format.md'))!
	mut doc := map[string][]string{}
	mut paths := []string{}
	for line in text.split_into_lines() {
		if line.starts_with('#') {
			paths = if line.starts_with('### ') {
				line.split('`').filter(it.starts_with('units'))
			} else {
				[]string{}
			}
		} else if line.starts_with('| `') {
			for p in paths {
				doc[p] << line.all_after('| `').all_before('`')
			}
		}
	}
	l, sol := solved(seader_a(cold))!
	j := json2.decode[json2.Any](l.report(sol).json())!.as_map()
	x := (j['units']!.as_array()[0].as_map()['extractor']!).as_map()
	assert x.keys() == doc['units[].extractor']
	for part in ['stages', 'taken', 'lost'] {
		keys := x[part]!.as_array()[0].as_map().keys()
		assert keys == doc['units[].extractor.${part}[]'], part
	}
	taken := x['taken']!.as_array()[0].as_map()
	assert taken['component']!.str() == 'n-heptane'
	assert x['iterations']!.int() == x['residuals']!.as_array().len - 1
	// And each is the answer's own.
	got := l.report(sol).units[0].extractor or { panic('no stages') }
	want := sol.units[0].extractor or { panic('no stages') }
	assert got.stages.len == 5 && got.start == want.start && got.residuals == want.norms
	for q, s in got.stages {
		w := want.stages[q]
		assert [s.t, s.p, s.raffinate, s.extract, s.duty] == [w.t, w.p, w.raffinate, w.extract,
			w.duty]
		assert s.x == w.x && s.y == w.y && s.k == w.k
		for i in 0 .. 4 {
			assert math.abs(s.k[i] - s.y[i] / s.x[i]) <= 1e-13 * s.k[i]
		}
	}
	assert got.taken.map(it.component) == ['n-heptane', 'benzene']
	assert got.taken.map(it.fraction) == want.taken.map(it.fraction)
	assert got.lost.map(it.component) == ['N,N-dimethylformamide', 'water']
	assert got.lost.map(it.fraction) == want.lost.map(it.fraction)
}
