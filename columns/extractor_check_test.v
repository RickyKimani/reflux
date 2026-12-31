module columns

import flowsheet
import math

// What the check from scratch refuses of an extractor, whatever solved it: each planted in
// a right answer.

const water_acetone_toluene = 'format = 11
[components]
names = ["water", "acetone", "toluene"]
[model]
liquid = "UNIFAC-LLE"
[feed.oil]
T = "20 degC"
P = "1 atm"
molar_flows = { water = "60 mol/s", acetone = "30 mol/s" }
[feed.solvent]
T = "20 degC"
P = "1 atm"
molar_flows = { toluene = "50 mol/s" }
[unit.washer]
type = "extractor"
feed = "oil"
solvent = "solvent"
raffinate = "raffinate"
extract = "extract"
stages = 3
T = "20 degC"
'

struct Right {
	fl     flowsheet.Loaded
	inlets []flowsheet.Stream
	x      Extractor
	col    Column
	sol    Solution
}

fn right() !Right {
	l := flowsheet.load_text(water_acetone_toluene, makers: makers())!
	inlets := [l.sheet.feeds[0].stream, l.sheet.feeds[1].stream]
	x := new_extractor('washer', stages: 3, t: 293.15)!
	col := x.column(l.fluid, inlets)!
	return Right{l, inlets, x, col, x.solve(col)!.sol}
}

fn judged(col &Column, x []f64) string {
	col.check(x, []) or { return err.msg() }
	col.right_way(x) or { return err.msg() }
	return 'right'
}

fn test_what_the_check_refuses() {
	r := right()!
	col := r.col
	assert judged(col, r.sol.x) == 'right'
	// Another T than it's held at.
	mut x := r.sol.x.clone()
	x[col.t_at(1)] += 0.1
	assert judged(col, x) == "stage 2: it's at 293.25 K, and not the 293.15 K it's held at"
	// A balance out.
	x = r.sol.x.clone()
	x[col.l_at(2, 0)] *= 1.0 + 1e-8
	assert judged(col, x).starts_with('stage 3: '), judged(col, x)
	// Its two liquids each in the other's place: every stage is in balance, but the feed's
	// end isn't the feed's.
	x = r.sol.x.clone()
	for j in 0 .. 3 {
		for k in 0 .. col.c {
			x[col.l_at(j, k)], x[col.v_at(j, k)] = x[col.v_at(j, k)], x[col.l_at(j, k)]
		}
	}
	col.right_way(x) or {
		// The one that's furthest wrong: the solvent's end, where they differ most.
		assert err.msg() == 'stage 3: its raffinate has more of the solvent in it than its extract'
		return
	}
	assert false
}

// A flow that can't be is said by its own liquid's name, not a vapour's.
fn test_its_liquids_go_by_their_names() {
	r := right()!
	for q, said in {
		r.col.l_at(1, 0): 'raffinate flow of component 0 is 0 mol/s'
		r.col.v_at(0, 2): 'extract flow of component 2 is 0 mol/s'
	} {
		mut x := r.sol.x.clone()
		x[q] = 0.0
		why := if _, _ := r.col.rows(x, []) { 'none' } else { err.msg() }
		assert why.contains(said), why
	}
}

// One liquid twice is every stage's trivial answer: it meets each balance, and each
// component's fugacities are equal.
fn test_the_trivial_answer_is_refused() {
	r := right()!
	one := Extractor{
		...r.x
		stages: 1
	}
	col := one.column(r.fl.fluid, r.inlets)!
	mut x := []f64{len: col.nvar}
	for k in 0 .. col.c {
		x[col.l_at(0, k)] = 0.5 * (r.inlets[0].flows[k] + r.inlets[1].flows[k])
		x[col.v_at(0, k)] = x[col.l_at(0, k)]
	}
	x[col.t_at(0)] = 293.15
	assert judged(col, x) == 'stage 1: its extract and raffinate are the same liquid'
}

// One stage's two liquids in each other's places meet its every equation, and where they come
// out is still wrong. What Newton comes to is judged so before it's an answer.
fn test_an_answer_the_wrong_way_round_is_refused() {
	r := right()!
	one := Extractor{
		...r.x
		stages: 1
	}
	col := one.column(r.fl.fluid, r.inlets)!
	sol := one.solve(col)!.sol
	mut x := sol.x.clone()
	for k in 0 .. col.c {
		x[col.l_at(0, k)], x[col.v_at(0, k)] = x[col.v_at(0, k)], x[col.l_at(0, k)]
	}
	col.check(x, [])!
	col.extracted(x) or {
		assert err.msg() == 'stage 1: its raffinate has more of the solvent in it than its extract'
		return
	}
	assert false
}

// The same liquids at a pressure they'd boil at.
fn test_a_stage_that_would_boil() {
	r := right()!
	mut inlets := []flowsheet.Stream{}
	for s in r.inlets {
		inlets << flowsheet.feed_tp(r.fl.fluid, s.flows, s.t, 8000.0)!
	}
	col := r.x.column(r.fl.fluid, inlets)!
	got, _, _ := col.stepped(r.sol.x, 1e-12, 30)!
	said := judged(col, got)
	assert said.contains('it would boil at 293.15 K and 8000 Pa'), said
	whole := if _ := col.extracted(r.sol.x) { 'solved' } else { err.msg() }
	assert whole == said
	r.x.solve(col) or {
		assert err.msg().contains('would boil'), err.msg()
		return
	}
	assert false
}

// A stand-in lets both by, with no heat.
fn test_what_stands_in() {
	r := right()!
	other := r.x.stand_in(r.inlets) or { panic('none') }
	o := other.calculate(r.fl.fluid, r.inlets)!
	assert o.outlets == r.inlets
	assert o.energy.len == 1 && o.energy[0].rate == 0.0
	assert o.extractor == none
	// An empty solvent is what it stands in for.
	empty := flowsheet.Stream{
		...r.inlets[1]
		flows: [0.0, 0, 0]
	}
	r.x.calculate(r.fl.fluid, [r.inlets[0], empty]) or {
		assert err.msg().contains('its solvent has no flow'), err.msg()
		return
	}
	assert false
}

// The extract is known by the solvent's part of what's in it over the feed's, so a solvent
// that brings more of the feed's own liquid than of itself is still told apart.
fn test_which_liquid_is_the_extract() {
	r := right()!
	poor := flowsheet.feed_tp(r.fl.fluid, [40.0, 0, 30], 293.15, 101325.0)!
	col := r.x.column(r.fl.fluid, [r.inlets[0], poor])!
	watery, oily := [90.0, 9, 1], [1.0, 9, 90]
	assert col.solvent_like(oily) > col.solvent_like(watery)
	// It goes by what's in a liquid, not by how much of it there is.
	assert math.abs(col.solvent_like(oily.map(it * 1e3)) - col.solvent_like(oily)) <= 1e-12
	whole := col.together(1.0)!
	assert whole.liquids[0][2] > whole.liquids[0][0] && whole.liquids[1][0] > whole.liquids[1][2]
	r.x.solve(col)!
}

// More of the solvent brings more of its heat with it.
fn test_more_solvent_brings_its_own_heat() {
	r := right()!
	cold := flowsheet.feed_tp(r.fl.fluid, r.inlets[1].flows, 278.15, 101325.0)!
	loose := new_extractor('washer', stages: 3)!
	col := loose.column(r.fl.fluid, [r.inlets[0], cold])!
	a, b := col.together(3.0)!, col.with_solvent(3.0)!.together(1.0)!
	assert a.t < col.together(1.0)!.t - 1.0
	assert math.abs(a.t - b.t) <= 1e-9
	for q in 0 .. 2 {
		for k in 0 .. 3 {
			assert math.abs(a.liquids[q][k] - b.liquids[q][k]) <= 1e-9 * col.fref
		}
	}
}

// Where both come in at one pressure and none is given, its derivatives are one side's, and
// say so.
fn test_two_inlets_at_one_pressure() {
	r := right()!
	for p, tied in {
		'0':     [0, 1]
		'90000': []int{}
	} {
		x := Extractor{
			...r.x
			p: p.f64()
		}
		at := flowsheet.Moving{
			fl:       r.fl.fluid
			inlets:   r.inlets
			outcome:  x.calculate(r.fl.fluid, r.inlets)!
			m:        1
			tangents: [flowsheet.still(3, 1), flowsheet.still(3, 1)]
			inputs:   {
				'P': [0.0]
				'T': [0.0]
			}
		}
		assert x.tangents(at)!.tied == tied
	}
}

// What a way to an answer ends for: that much solvent and the feed being one liquid, and the
// first stage's extract going, which leaves its two liquids as far apart as ever; and it
// stops at the steps it's given.
fn test_a_way_that_ends_for_something_else() {
	r := right()!
	said := fn [r] (solvent f64, much f64, most int) !string {
		s := flowsheet.feed_tp(r.fl.fluid, [0.0, 0, solvent], 293.15, 101325.0)!
		water := flowsheet.feed_tp(r.fl.fluid, [60.0, 0, 0], 293.15, 101325.0)!
		col := r.x.column(r.fl.fluid, [water, s])!
		return if _, _ := col.led(much, most) { 'led' } else { err.msg() }
	}
	assert said(50.0, 1.0e4, 100)! == 'one liquid'
	assert said(50.0, 2.0, 1)! == 'led'
	assert said(1e-3, 100.0, 100)! == 'no way there'
	assert said(1e-3, 100.0, 5)! == 'no way there in 5 steps'
}
