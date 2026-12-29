// Reconciling a flowsheet with a plant's readings (M13's D13, criterion 7): flows
// straight in their inputs against Lagrange's equations at 50 digits, a reactor
// against its closed form, the reference flowsheet against SciPy, and how often
// each test raises a false alarm.
module study

import flowsheet
import json2
import math
import os
import rand
import reactors

struct ReadingWant {
	reconciled     f64
	standard_error f64
	check          f64
	off            ?f64
}

struct ReconcileWant {
	name            string
	sum             f64
	dof             int
	limit           ?f64
	each            ?f64
	inputs          []f64
	standard_errors []f64
	readings        []ReadingWant
	solves          int
}

struct ReconcileFixture {
	bypass []ReconcileWant
	pfr    []ReconcileWant
	plant  []ReconcileWant
}

fn reconcile_fixture() !ReconcileFixture {
	return json2.decode[ReconcileFixture](os.read_file(os.join_path(@VMODROOT, 'testdata',
		'm13_reconcile.json'))!)!
}

fn reconcile_file(name string) !flowsheet.Loaded {
	return flowsheet.load(os.join_path(@VMODROOT, 'testdata', 'm13_reconcile', name + '.toml'),
		makers: reactors.makers()
	)!
}

fn reconcile_text(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, makers: reactors.makers())!
}

// close holds a reconciliation to its reference: each value within tol of its own
// standard error or its reading's error, each statistic within tol of itself.
fn close(l flowsheet.Loaded, w ReconcileWant, tol f64) !Reconciled {
	k := l.reconciliations.map(it.name).index(w.name)
	plan := l.reconciliations[k]
	r := reconcile(l, plan)
	assert r.ok, '${w.name}: ${r.error}'
	mut worst := math.abs(r.sum - w.sum) / math.max(1.0, w.sum)
	assert r.dof == w.dof && r.readings.len == w.readings.len
	if limit := w.limit {
		assert math.abs(r.limit - limit) <= 1e-12 * limit, w.name
	}
	if each := w.each {
		assert math.abs(r.each - each) <= 1e-12 * each, w.name
	}
	for i, want in w.inputs {
		x := r.inputs[i]
		scale := if x.at == 0 { x.standard_error } else { 1e-3 * math.abs(want) }
		worst = math.max(worst, math.abs(x.value - want) / scale)
		if se := w.standard_errors[i] {
			worst = math.max(worst, math.abs(x.standard_error / se - 1.0))
		}
	}
	for i, want in w.readings {
		c, q := r.readings[i], plan.readings[i]
		worst = math.max(worst, math.abs(c.value - want.reconciled) / q.error)
		worst = math.max(worst, math.abs(c.standard_error - want.standard_error) / q.error)
		worst = math.max(worst, math.abs(c.check - want.check))
		if off := want.off {
			worst = math.max(worst, math.abs(c.off - off) / math.max(1.0, math.abs(off)))
		} else {
			assert math.is_nan(c.off) && c.check <= 1e-12, '${w.name} ${i}: ${c}'
		}
	}
	println('${w.name}: ${worst:.1e} at worst, ${r.iterations} iterations, ${r.solves} solves')
	assert worst <= tol, '${w.name}: ${worst}'
	return r
}

// Every flow straight in its inputs, seven ways: each value, standard error and
// statistic against the balances solved apart.
fn test_flows_against_their_closed_form() {
	l := reconcile_file('bypass')!
	f := reconcile_fixture()!
	assert f.bypass.len == 7
	mut by := map[string]Reconciled{}
	for w in f.bypass {
		by[w.name] = close(l, w, 1e-6)!
	}
	names := fn (r Reconciled) []int {
		return []int{len: r.readings.len, init: index}.filter(r.readings[it].suspect)
	}
	// f3's meter reads ten errors high, and is found, though it pulls f5's past what
	// chance explains with it. Left out, the rest agree.
	assert by['all'].agree() && names(by['all']) == []
	assert !by['wrong'].agree() && names(by['wrong']) == [2]
	assert math.abs(by['wrong'].readings[4].off) > by['wrong'].each
	assert by['left_out'].agree() && names(by['left_out']) == []
	assert math.abs(by['left_out'].readings[2].off) > 6.0
	assert by['left_out'].dof == by['wrong'].dof - 1
	// One balance over three meters: any of them could be wrong, and it says so.
	assert names(by['one_balance']) == [0, 1, 2] && !by['one_balance'].agree()
	// At its most, the feed has no interval, and is as good as given: one more
	// degree of freedom.
	held := by['at_a_limit']
	assert held.inputs.map(it.at) == [1, 0] && held.inputs[0].value == 100.5
	assert math.is_nan(held.inputs[0].standard_error) && math.is_nan(held.inputs[0].lower)
	assert held.readings[0].standard_error <= 1e-12 && held.dof == by['all'].dof + 1
	// f4's thermometer is all that says how hot the exchanger's outlet is: it reads
	// back, and nothing is said of it.
	alone := by['unchecked_reading']
	assert alone.agree() && alone.readings[6].standard_error > 0.49999
	assert alone.dof == by['all'].dof
	exact := by['just_enough']
	assert exact.dof == 0 && math.is_nan(exact.limit) && math.is_nan(exact.each) && exact.agree()
	for name, r in by {
		for x in r.inputs.filter(it.at == 0) {
			half := 1.959963984540054 * x.standard_error
			assert math.abs(x.upper - x.value - half) <= 1e-9 * half + 1e-13 * x.value, name
			assert math.abs(x.value - x.lower - half) <= 1e-9 * half + 1e-13 * x.value, name
		}
	}
}

// A reactor's outlet, far from straight in its volume and T, against its closed
// form's own least squares.
fn test_a_reactor_against_its_closed_form() {
	l := reconcile_file('pfr')!
	for w in reconcile_fixture()!.pfr {
		close(l, w, 1e-6)!
	}
}

// The reference flowsheet against SciPy's least squares on reflux's own solves, and
// how many solves each takes.
fn test_the_reference_flowsheet_against_scipy() {
	l := reconcile_file('plant')!
	f := reconcile_fixture()!
	most := {
		'monday':    5
		'tuesday':   5
		'wednesday': 6
	}
	for w in f.plant {
		r := close(l, w, 1e-5)!
		assert r.solves <= most[w.name], '${w.name}: ${r.solves}'
		assert r.agree() == (w.name != 'tuesday')
		sol := r.solution or {
			assert false
			return
		}
		// It closes every balance: what goes in comes out, each component's, worked out
		// here, and the file solved afresh at the answer reads the same.
		for c in 0 .. l.names.len {
			fed := sol.streams['feed']!.flows[c]
			out := sol.streams['gas']!.flows[c] + sol.streams['flash gas']!.flows[c] + sol.streams['product']!.flows[c]
			assert math.abs(out - fed) <= 1e-9 * fed, '${w.name} ${l.names[c]}: ${out} of ${fed}'
		}
		plan := r.plan
		at := l.with(plan.vary.map(it.input), r.inputs.map(it.value))!
		again := at.solve()!
		for i, q in plan.readings {
			x := at.value(q.expr, again)!
			assert math.abs(x - r.readings[i].value) <= 1e-7 * q.error, '${w.name} ${q.expr.plain()}'
		}
	}
}

// deviate is a standard normal deviate, by Box and Muller.
fn deviate() f64 {
	u := 1.0 - rand.f64()
	v := rand.f64()
	return math.sqrt(-2.0 * math.log(u)) * math.cos(2.0 * math.pi * v)
}

// By hand is the bypass's reconciliation without its flowsheet: the meters read f1, f2, f1 −
// f2, f2, f1 − f2 and f1, so its least squares are two linear equations.
struct ByHand {
	sigma []f64
	left  []f64 // each reading's 1 − h
	m     []f64 // JᵀJ
}

const meters = [[1.0, 0.0], [0.0, 1.0], [1.0, -1.0], [0.0, 1.0], [1.0, -1.0], [1.0, 0.0]]

fn by_hand(sigma []f64) ByHand {
	mut m := []f64{len: 4}
	for i, a in meters {
		for p in 0 .. 2 {
			for q in 0 .. 2 {
				m[2 * p + q] += a[p] * a[q] / (sigma[i] * sigma[i])
			}
		}
	}
	det := m[0] * m[3] - m[1] * m[2]
	mut left := []f64{}
	for i, a in meters {
		left << 1.0 - (a[0] * a[0] * m[3] - 2.0 * a[0] * a[1] * m[1] + a[1] * a[1] * m[0]) / det / (sigma[i] * sigma[i])
	}
	return ByHand{sigma, left, m}
}

// off is each reading's difference in its own standard errors, and the sum of squares.
fn (b ByHand) off(read []f64) ([]f64, f64) {
	mut v := [0.0, 0.0]
	for i, a in meters {
		for p in 0 .. 2 {
			v[p] += a[p] * read[i] / (b.sigma[i] * b.sigma[i])
		}
	}
	det := b.m[0] * b.m[3] - b.m[1] * b.m[2]
	x0, x1 := (b.m[3] * v[0] - b.m[1] * v[1]) / det, (b.m[0] * v[1] - b.m[2] * v[0]) / det
	mut off := []f64{}
	mut sum := 0.0
	for i, a in meters {
		r := (a[0] * x0 + a[1] * x1 - read[i]) / b.sigma[i]
		sum += r * r
		off << r / math.sqrt(b.left[i])
	}
	return off, sum
}

// How often honest instruments raise an alarm, and how often a bad one is the one
// named. Forty plants go through the flowsheet, each with honest readings and then one
// far out, and give what's worked out by hand; so a hundred thousand by hand say how
// often each happens. Six hundred through the flowsheet had 14 alarms of the
// sum of squares, and so had the same six hundred by hand: chance, three standard
// deviations of it.
fn test_false_alarms_and_bad_instruments() {
	l := reconcile_file('bypass')!
	base := l.reconciliations.filter(it.name == 'all')[0]
	truth := [102.0, 63.0, 39.0, 63.0, 39.0, 102.0]
	hand := by_hand(base.readings.map(it.error))
	rand.seed([u32(2027), 1228])
	mut limit, mut each := 0.0, 0.0
	for trial in 0 .. 40 {
		mut read := []f64{len: 6, init: truth[index]}
		for i in 0 .. 6 {
			read[i] += hand.sigma[i] * deviate()
		}
		for bad in [-1, trial % 6] {
			if bad >= 0 {
				read[bad] += 8.0 * hand.sigma[bad]
			}
			r := reconcile(l, flowsheet.ReconcilePlan{
				...base
				readings: []flowsheet.Measurement{len: 6, init: flowsheet.Measurement{
					...base.readings[index]
					value: read[index]
				}}
			})
			assert r.ok, r.error
			off, sum := hand.off(read)
			assert math.abs(r.sum - sum) <= 1e-9 * math.max(1.0, sum)
			mut worst := 0
			for i in 0 .. 6 {
				assert math.abs(r.readings[i].off - off[i]) <= 1e-8 * math.max(1.0, math.abs(off[i]))
				if math.abs(off[i]) > math.abs(off[worst]) {
					worst = i
				}
			}
			limit, each = r.limit, r.each
			for i in 0 .. 6 {
				assert r.readings[i].suspect == (i == worst && math.abs(off[i]) > each)
			}
			assert r.agree() == (sum <= limit && math.abs(off[worst]) <= each)
		}
	}
	n := 100_000
	mut alarms, mut named, mut either := 0, 0, 0
	mut found, mut another := 0, 0
	for trial in 0 .. n {
		mut read := []f64{len: 6, init: truth[index]}
		for i in 0 .. 6 {
			read[i] += hand.sigma[i] * deviate()
		}
		mut off, sum := hand.off(read)
		mut most := 0.0
		for x in off {
			most = math.max(most, math.abs(x))
		}
		alarms += int(sum > limit)
		named += int(most > each)
		either += int(sum > limit || most > each)
		bad := trial % 6
		read[bad] += 8.0 * hand.sigma[bad]
		off, _ = hand.off(read)
		mut worst := 0
		for i in 0 .. 6 {
			if math.abs(off[i]) > math.abs(off[worst]) {
				worst = i
			}
		}
		if math.abs(off[worst]) > each {
			found += int(worst == bad)
			another += int(worst != bad)
		}
	}
	share := fn [n] (k int) f64 {
		return 100.0 * f64(k) / f64(n)
	}
	println('false alarms: the sum of squares ${share(alarms):.2f}%, one instrument ${share(named):.2f}%, either ${share(either):.2f}%; a bad one named ${share(found):.2f}%, another ${share(another):.2f}%')
	// 5% of 100,000 is known to 0.07%: within 3.3 of those. The instruments' limit takes
	// them as independent, and is cautious. Measured: 4.5%, and 6.3% for either.
	assert math.abs(share(alarms) - 5.0) <= 0.23
	assert share(named) > 4.0 && share(named) <= 5.0
	assert share(either) <= 6.6
	// Measured: 98.9% and 1.0%.
	assert share(found) >= 98.0 && share(another) <= 1.5
}

// What has no answer says why, in the plant's words: inputs no reading depends on, two
// the readings can't tell apart, and too few readings.
fn test_what_the_readings_cant_settle() {
	l := reconcile_file('bypass')!
	for name, want in {
		'no_say':  "no reading in use depends on unit.exchanger.outlet_T: add one that does, or don't let it move"
		'alike':   "the readings can't tell feed.f1.flow and unit.split.flows.f2 apart: moving them together leaves every reading in use as it is. Add a reading that tells them apart, or let one fewer move"
		'too_few': "1 reading in use can't say what 2 inputs should be: there must be at least as many"
	} {
		plan := l.reconciliations.filter(it.name == name)[0]
		r := reconcile(l, plan)
		assert !r.ok && !r.cancelled && r.error == want, r.error
		assert !r.agree() && r.message() == '' && r.inputs.len == 0
		report := r.report('f.toml', [])
		assert report.status == 'failed' && report.reason == want
		assert report.readings.len == plan.readings.len && report.inputs.len == plan.vary.len
		assert report.readings.all(it.reconciled == none && it.note == '')
	}
}

// drum_plan is a drum whose vapour runs out above 5.3 bar or so, and what its
// instruments read.
fn drum_plan(readings string, vary string) !(flowsheet.Loaded, flowsheet.ReconcilePlan) {
	l := reconcile_text('format = 10

[components]
names = ["n-butane", "n-pentane"]

[model]
equation = "PR"

[feed.fed]
T = "330 K"
P = "10 bar"
flow = "100 mol/s"
mole_fractions = { n-butane = 0.4, n-pentane = 0.6 }

[unit.drum]
type = "flash_drum"
in = "fed"
vapour = "gas"
liquid = "liquid"
duty = "0 W"
P = "2 bar"

[reconcile.r]
readings = [${readings}]
vary = [${vary}]
')!
	return l, l.reconciliations[0]
}

// One instrument twice is told apart by its place in the list; two that share all the
// blame are both named.
fn test_two_instruments_on_one_stream() {
	l, plan := drum_plan('{ of = "fed.F", value = "100 mol/s", error = "1 mol/s" }, { of = "fed.F", value = "110 mol/s", error = "1 mol/s" }',
		'{ key = "feed.fed.flow" }')!
	r := reconcile(l, plan)
	assert r.ok && r.dof == 1 && math.abs(r.inputs[0].value - 105.0) <= 1e-7
	// Halfway between, each five errors off, of a standard error of √½.
	assert math.abs(r.readings[0].off - 5.0 * math.sqrt2) <= 1e-7
	assert math.abs(r.inputs[0].standard_error - math.sqrt(0.5)) <= 1e-9
	assert r.message() == "fed.F (reading 1) and fed.F (reading 2) disagree most, all by 7.1 standard errors, where 2.2 is the most chance explains: the readings can't tell which of them is wrong."
}

// The sum of squares can be too much with no one reading past its limit.
fn test_none_stands_out() {
	l := reconcile_file('bypass')!
	base := l.reconciliations.filter(it.name == 'all')[0]
	hand := by_hand(base.readings.map(it.error))
	// Each 1.9 errors off, the signs so that no flows explain it.
	read := [102.0 + 1.9 * 1.5, 63.0 + 1.9 * 0.8, 39.0 + 1.9 * 0.5, 63.0 - 1.9 * 1.0, 39.0 - 1.9 * 0.7,
		102.0 - 1.9 * 1.2]
	off, sum := hand.off(read)
	r := reconcile(l, flowsheet.ReconcilePlan{
		...base
		readings: []flowsheet.Measurement{len: 6, init: flowsheet.Measurement{
			...base.readings[index]
			value: read[index]
		}}
	})
	assert sum > r.limit && off.all(math.abs(it) < r.each), '${off} ${sum}'
	assert r.ok && !r.agree() && !r.readings.any(it.suspect)
	assert r.report('f', []).status == 'disagree'
	assert r.message() == "The readings don't agree, though no one of them stands out."
}

// A reading with no value at the answer: used, it's why there's no answer; left out, it says
// so and the rest go on. And a flowsheet that can't be solved where it starts.
fn test_a_reading_with_no_value() {
	// At 8 bar there's no vapour, so no composition of it.
	cold := '{ of = "gas.y[\'n-butane\']", value = 0.7, error = 0.01'
	flow := '{ of = "fed.F", value = "101 mol/s", error = "1 mol/s" }, { of = "liquid.F", value = "102 mol/s", error = "1 mol/s" }'
	l, plan := drum_plan('${flow}, ${cold}, use = false }', '{ key = "feed.fed.flow" }')!
	at := l.with([l.input('unit.drum.P')!], [8e5])!
	r := reconcile(at, plan)
	assert r.ok && math.abs(r.inputs[0].value - 101.5) <= 1e-7, r.error
	left := r.readings[2]
	assert math.is_nan(left.value) && math.is_nan(left.off) && left.why != '' && !left.suspect
	report := r.report('f', [])
	assert report.readings[2].note == left.why && report.readings[2].reconciled == none
	assert report.table().contains('left out: ${left.why}')
	used := reconcile(at, flowsheet.ReconcilePlan{
		...plan
		readings: [plan.readings[0], plan.readings[1], flowsheet.Measurement{
			...plan.readings[2]
			used: true
		}]
	})
	assert !used.ok && used.error == 'at the start: gas.y[C4H10] has no value here: gas has no flow', used.error
	assert used.evaluations == 1
}

// A left-out reading has its own error and the answer's: with one other meter, the two
// together.
fn test_a_reading_left_out_by_hand() {
	l, plan := drum_plan('{ of = "fed.F", value = "100 mol/s", error = "3 mol/s" }, { of = "2*fed.F", value = "210 mol/s", error = "8 mol/s", use = false }',
		'{ key = "feed.fed.flow" }')!
	r := reconcile(l, plan)
	assert r.ok && r.dof == 0 && r.report('f', []).status == 'unchecked'
	// 200 against 210: errors of 8 its own, and 2·3 the answer's.
	assert math.abs(r.readings[1].value - 200.0) <= 1e-7
	assert math.abs(r.readings[1].standard_error - 6.0) <= 1e-8
	assert math.abs(r.readings[1].off + 1.0) <= 1e-9
	assert math.is_nan(r.readings[0].off) && math.abs(r.readings[0].standard_error - 3.0) <= 1e-9
}

// Stopped before its first solve and part-way, it says it was cancelled.
fn test_a_reconciliation_can_be_stopped() {
	l := reconcile_file('plant')!
	mut never := &StopsAt{}
	plain := reconcile(l, l.reconciliations[0])
	watched := reconcile(l, l.reconciliations[0], watch: never)
	assert watched.report('f', []).json() == plain.report('f', []).json() && never.asked > 10
	// The last time it's asked is before it's done, so a stop never takes back an answer.
	for after in [1, 5, never.asked / 2, never.asked] {
		mut w := &StopsAt{
			at: after
		}
		r := reconcile(l, l.reconciliations[0], watch: w)
		assert !r.ok && r.cancelled && r.error == 'cancelled', '${after}: ${r.error}'
		assert r.solves <= plain.solves
	}
}

// StopsAt counts how often it's asked, and stops from the at-th time on, or never.
@[heap]
struct StopsAt {
	at int
mut:
	asked int
}

fn (mut w StopsAt) point(_ Point) {}

fn (mut w StopsAt) stop() bool {
	w.asked++
	return w.at > 0 && w.asked >= w.at
}

// A specification is met at every point the least squares tries, and what it varies
// follows: the cooler's T here, held so that the drum's gas is 66 mol/s. A file's own loose
// tolerance doesn't loosen the solves the least squares stands on.
fn test_a_reconciliation_with_a_specification() {
	text := os.read_file(os.join_path(@VMODROOT, 'testdata', 'm13_reconcile', 'plant.toml'))!
	l := reconcile_text(text.all_before('[reconcile.monday]').replace('method = "wegstein"', 'method = "wegstein"\ntol = 1e-3') + '
[spec.cold]
vary = "unit.cooler.outlet_T"
between = ["200 K", "260 K"]
until = "gas.F = 66 mol/s"

[reconcile.met]
readings = [
    { of = "feed.F", value = "102 mol/s", error = "1 mol/s" },
    { of = "product.F", value = "25 mol/s", error = "0.4 mol/s" },
    { of = "gas.F", value = "67 mol/s", error = "1 mol/s" },
]
vary = [{ key = "feed.feed.flow" }]
')!
	assert l.params.tol == 1e-3
	r := reconcile(l, l.reconciliations[0])
	assert r.ok, r.error
	sol := r.solution or { return }
	assert math.abs(sol.streams['gas']!.total() - 66.0) <= 1e-9
	// gas.F can't move, so it's all its own error, and the others share one input.
	assert math.abs(r.readings[2].off + 1.0) <= 1e-9 && math.abs(r.readings[2].check - 1.0) <= 1e-9
	assert r.dof == 2 && r.report('f', ['cold']).specs[0].name == 'cold'
}

// An input held at its least, the mirror of at_a_limit's at its most: every reading 7% low
// would take the feed to 94, and it may not go below 97.
fn test_an_input_at_its_least() {
	l := reconcile_file('bypass')!
	base := l.reconciliations.filter(it.name == 'all')[0]
	plan := flowsheet.ReconcilePlan{
		...base
		readings: base.readings.map(flowsheet.Measurement{
			...it
			value: 0.93 * it.value
		})
		vary:     [
			flowsheet.Movable{
				...base.vary[0]
				least: 97.0
			},
			base.vary[1],
		]
	}
	r := reconcile(l, plan)
	assert r.ok && r.inputs.map(it.at) == [-1, 0] && r.inputs[0].value == 97.0, r.error
	report := r.report('f.toml', [])
	x, y := report.inputs[0], report.inputs[1]
	assert x.least or { 0.0 } == 97.0 && x.most == none && x.at == 'least' && x.start == 100.0
	assert x.value or { 0.0 } == 97.0 && x.standard_error == none && x.lower == none && x.upper == none
	assert y.at == '' && y.least == none && y.standard_error != none
	assert report.table().contains('at its least: the readings would take it further')
}

// The report's three forms on one bad instrument and one left out: what each row says, and
// every number of the CSV the JSON's.
fn test_the_report_of_a_bad_instrument() {
	l := reconcile_file('bypass')!
	by := fn [l] (name string) ReconcileReport {
		return reconcile(l, l.reconciliations.filter(it.name == name)[0]).report('b.toml', [])
	}
	wrong := by('wrong')
	assert wrong.format == 1 && wrong.reconcile == 'wrong' && wrong.status == 'disagree' && wrong.reason == ''
	table := wrong.table().split_into_lines()
	f3 := table.filter(it.trim_space().starts_with('f3.F ['))[0]
	assert f3.ends_with('  -6.8  suspect'), f3
	f5 := table.filter(it.trim_space().starts_with('f5.F ['))[0]
	assert !f5.contains('suspect') && !f5.contains(' -'), f5
	// What's read, its error, what it should have been, and the change between them.
	assert f5.split(' ').filter(it != '')[2..6] == ['38.544', '0.70000', '41.663', '3.1197'], f5
	f4 := table.filter(it.trim_space().starts_with('f4.F ['))[0]
	assert f4.split(' ').filter(it != '')[5] == '-0.61638', f4
	feed := table.filter(it.trim_space().starts_with('feed.f1.flow ['))[0]
	assert !feed.contains('limit') && !feed.contains(' at its '), feed
	rows := wrong.csv().split_into_lines().map(it.split(','))
	assert rows.len == 7
	for i, q in wrong.readings {
		row := rows[i + 1]
		assert row[0] == q.of && row[1] == 'mol/s' && row[2] == 'true' && row[9] == q.suspect.str()
		assert row[3].f64() == q.read && row[4].f64() == q.error
		assert row[5].f64() == q.reconciled or { math.nan() }
		assert row[6].f64() == q.standard_error or { math.nan() }
		assert row[7].f64() == q.check or { math.nan() }
		assert row[8].f64() == q.standard_errors or { math.nan() }
	}
	left := by('left_out').table().split_into_lines().filter(it.trim_space().starts_with('f3.F ['))[0]
	assert left.ends_with('  -6.8  left out'), left
	// Nothing checks these: no statistic, and a change of 0, not the solve's rounding.
	exact := by('just_enough')
	assert exact.status == 'unchecked' && exact.degrees_of_freedom == 0 && exact.limit == none
	assert exact.message == 'There are only as many readings as it takes to find the inputs, so nothing checks them.'
	assert exact.readings.all(it.note == 'nothing else checks this reading' && it.standard_errors == none)
	f1 := exact.table().split_into_lines().filter(it.trim_space().starts_with('f1.F ['))[0]
	assert f1.split_any(' ').filter(it != '')[5] == '0', f1
	assert exact.csv().split_into_lines()[1].ends_with(',,false')
}

// Where a derivative can't be exact, a thermometer in an empty vapour line for one, the
// flowsheet is differenced about where the least squares is, five solves an input, to the
// answer the liquid's own thermometer gives.
fn test_derivatives_by_differences() {
	reading := 'value = "318 K", error = "0.5 K" }, { of = "fed.T", value = "316 K", error = "0.5 K" }'
	l, plan := drum_plan('{ of = "liquid.T", ${reading}, { of = "gas.T", ${reading}', '{ key = "feed.fed.T" }')!
	at := l.with([l.input('unit.drum.P')!], [8e5])!
	exact := reconcile(at, flowsheet.ReconcilePlan{
		...plan
		readings: plan.readings[..2]
	})
	assert exact.ok && exact.solves == exact.evaluations, exact.error
	differenced := reconcile(at, flowsheet.ReconcilePlan{
		...plan
		readings: plan.readings[2..]
	})
	assert differenced.ok, differenced.error
	assert differenced.solves == 6 * differenced.evaluations
	x, y := exact.inputs[0], differenced.inputs[0]
	println('differenced: ${math.abs(x.value - y.value) / x.standard_error:.1e} and ${math.abs(x.standard_error / y.standard_error - 1.0):.1e}')
	assert math.abs(x.value - y.value) <= 1e-7 * x.standard_error
	assert math.abs(x.standard_error / y.standard_error - 1.0) <= 1e-8
	// The step is a part of where the input is now, not of where it began: a feed a
	// millionth of the plant's would leave its derivatives nothing but rounding.
	small := l.with([l.input('unit.drum.P')!, l.input('feed.fed.flow')!], [8e5, 1e-4])!
	flow := reconcile(small, flowsheet.ReconcilePlan{
		...plan
		readings: [
			plan.readings[2],
			flowsheet.Measurement{
				...plan.readings[2]
				expr:  small.expression('liquid.F')!
				value: 100.0
				error: 1.0
				unit:  'mol/s'
			},
		]
		vary:     [flowsheet.Movable{small.input('feed.fed.flow')!, 0.0, math.inf(1), 'mol/s'}]
	})
	assert flow.ok && flow.solves == 6 * flow.evaluations, flow.error
	println('a feed from 1e-4: ${math.abs(flow.inputs[0].value - 100.0):.1e} and ${math.abs(flow.inputs[0].standard_error - 1.0):.1e}')
	assert math.abs(flow.inputs[0].value - 100.0) <= 1e-7 && math.abs(flow.inputs[0].standard_error - 1.0) <= 1e-7
	// One that's 0 has no step to difference it over, and says so.
	stuck := reconcile(at, flowsheet.ReconcilePlan{
		...plan
		readings: plan.readings[2..]
		vary:     [flowsheet.Movable{l.input('unit.drum.duty')!, math.inf(-1), math.inf(1), 'W'}]
	})
	assert !stuck.ok && stuck.error == 'at the start: how the readings move with unit.drum.duty: unit.drum.duty is 0 here, which gives its step no scale', stuck.error
}
