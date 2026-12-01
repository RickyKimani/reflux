module columns

import components
import flash
import math

// Step 6: specs as equations over the column's names (D10), each kind met
// by Newton and checked from scratch (D9), on PR.

// depropanizer is step 0's PR depropanizer (20 stages, the feed on 10),
// with the condenser, draws and specs given.
fn depropanizer(condenser Condenser, draws []Draw, specs []string) !Column {
	db := components.load_default()!
	fluid := db.fluid(.pr, ['74-84-0', '74-98-6', '106-97-8', '109-66-0'])!
	feed := [10.0, 30.0, 50.0, 10.0]
	r := flash.pt(fluid.model, 320.0, 1.5e6, feed.map(it / 100.0))!
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * 100.0 * fluid.props(ph.state).h
	}
	return new_column(fluid, Config{
		stages:    20
		condenser: condenser
		reboiler:  .partial
		feeds:     [Feed{
			name:  'feed'
			stage: 10
			flows: feed
			h:     h
			p:     1.5e6
		}]
		draws:     draws
		pressure:  Pressure{
			top: 1.5e6
		}
		specs:     specs
	})
}

// solved is the column by D7's strategy, which some specs need: a purity
// on a partial condenser's vapour isn't solved by Naphtali–Sandholm from
// D8's start alone (solve_test.v).
fn solved(col Column) !Solution {
	return col.solve()!
}

// value_of is a name's value at (x, u), as a spec reads it, a component
// by any of its keys.
fn value_of(col Column, x []f64, u []f64, name string) f64 {
	mut full := name
	if name.contains('[') {
		key := name.all_after('[').all_before(']').trim("'")
		full = '${name.all_before('[')}[${col.members[col.keys[key] or { -1 }] or { key }}]'
	}
	i := col.specs.names.index(full)
	assert i >= 0, 'no name ${name}'
	values, _ := col.name_values(x, u, col.specs.slots)
	return values[i]
}

// gap is the worst of each variable's difference from the base answer's
// over its size, and each border unknown's over its size or href's 1e-6.
fn gap(col Column, a Solution, b Solution) f64 {
	mut worst := 0.0
	for q in 0 .. a.x.len {
		worst = math.max(worst, math.abs(a.x[q] - b.x[q]) / math.abs(b.x[q]))
	}
	for k in 0 .. a.u.len {
		worst = math.max(worst, math.abs(a.u[k] - b.u[k]) / math.max(math.abs(b.u[k]), 1e-6 * col.href))
	}
	return worst
}

// same_answer solves the column again with each set of specs, each set
// written from the base answer's values, and holds each answer to the
// base's: the same column, specified another way.
fn same_answer(base Solution, condenser Condenser, draws []Draw, sets [][]string, tol f64) ! {
	for set in sets {
		col := depropanizer(condenser, draws, set)!
		sol := solved(col) or { return error('${set}: ${err.msg()}') }
		g := gap(col, sol, base)
		assert g <= tol, '${set}: ${g} from the base answer, in ${sol.iterations} iterations'
		assert sol.checked.spec <= check_tol
	}
}

fn g17(v f64) string {
	return '${v:.17g}'
}

// Every kind of name, on a total condenser and a reboiler: each set of
// specs taken from one answer gives that answer again. Measured up to
// 6.3e-11 (a T spec: T moves little with the flows), so 1e-9.
fn test_every_name_kind() {
	col := depropanizer(.total, [], ['reflux_ratio = 2.5', 'bottoms.F = 60 mol/s'])!
	base := solved(col)!
	x, u := base.x, base.u
	v := fn [col, x, u] (name string) string {
		return g17(value_of(col, x, u, name))
	}
	sets := [
		['boilup_ratio = ${v('boilup_ratio')}', 'bottoms.F = 60 mol/s'],
		['condenser.duty = ${v('condenser.duty')} W', 'bottoms.F = 60 mol/s'],
		['reflux_ratio = 2.5', 'reboiler.duty = ${v('reboiler.duty')} W'],
		['reflux_ratio = 2.5', 'distillate.F = 0.4*feeds.F'],
		['reflux_ratio = 2.5', 'bottoms.x[propane] = ${v('bottoms.x[propane]')}'],
		['reflux_ratio = 2.5',
			'distillate.n[propane] = ${g17(value_of(col, x, u, 'distillate.n[propane]') / 30.0)}*feeds.n[propane]'],
		['reflux_ratio = 2.5', 'stage15.T = ${v('stage15.T')} K'],
		['bottoms.T = ${v('bottoms.T')} K', 'bottoms.F = 60 mol/s'],
		['distillate.T = ${v('distillate.T')} K', 'bottoms.F = 60 mol/s'],
		['reflux_ratio = 2.5',
			'(stage12.T in degC) = ${g17(value_of(col, x, u, 'stage12.T') - 273.15)}'],
		['reflux_ratio = 2.5',
			"distillate.x[propane]/distillate.x['n-butane'] = ${g17(value_of(col, x, u, 'distillate.x[propane]') / value_of(col, x, u, 'distillate.x[n-butane]'))}"],
		['bottoms.n[ethane] + bottoms.n[propane] = ${g17(value_of(col, x, u, 'bottoms.n[ethane]') +
			value_of(col, x, u, 'bottoms.n[propane]'))} mol/s', 'reflux_ratio = 2.5'],
	]
	same_answer(base, .total, [], sets, 1e-9)!
}

// A partial condenser's vapour product, and draws: one at a rate, one
// free, its ratio an unknown that a spec fixes (D10's one more degree of
// freedom).
fn test_vapour_product_and_draws() {
	draws := [Draw{
		name:  'side'
		stage: 6
		phase: .liquid
	}, Draw{
		name:  'vside'
		stage: 15
		phase: .vapour
		rate:  3.0
	}]
	specs := ['reflux_ratio = 3', 'bottoms.F = 55 mol/s', 'side.F = 4 mol/s']
	col := depropanizer(.partial, draws, specs)!
	base := solved(col)!
	x, u := base.x, base.u
	assert math.abs(value_of(col, x, u, 'side.F') - 4.0) <= 1e-10 * col.fref
	assert math.abs(value_of(col, x, u, 'vside.F') - 3.0) <= 1e-12
	v := fn [col, x, u] (name string) string {
		return g17(value_of(col, x, u, name))
	}
	sets := [
		['vapour.x[ethane] = ${v('vapour.x[ethane]')}', 'bottoms.F = 55 mol/s', 'side.F = 4 mol/s'],
		['reflux_ratio = 3', 'vapour.F = ${v('vapour.F')} mol/s', 'side.F = 4 mol/s'],
		['reflux_ratio = 3', 'bottoms.F = 55 mol/s', 'side.n[propane] = ${v('side.n[propane]')} mol/s'],
		['vapour.T = ${v('vapour.T')} K', 'bottoms.F = 55 mol/s', 'side.F = 4 mol/s'],
		['reflux_ratio = 3', 'bottoms.F = 55 mol/s', 'side.T + vside.T = ${g17(value_of(col, x, u, 'side.T') +
			value_of(col, x, u, 'vside.T'))} K'],
	]
	same_answer(base, .partial, draws, sets, 1e-9)!
}

// A mixed condenser: a vapour and a liquid distillate, one more spec.
fn test_mixed_condenser() {
	specs := ['reflux_ratio = 2.5', 'vapour.F = 10 mol/s', 'bottoms.F = 60 mol/s']
	col := depropanizer(.partial_mixed, [], specs)!
	base := solved(col)!
	x, u := base.x, base.u
	assert math.abs(value_of(col, x, u, 'distillate.F') - 30.0) <= 1e-9
	v := fn [col, x, u] (name string) string {
		return g17(value_of(col, x, u, name))
	}
	sets := [
		['reflux_ratio = 2.5', 'distillate.F = 30 mol/s', 'bottoms.F = 60 mol/s'],
		['reflux_ratio = 2.5', 'vapour.F = 10 mol/s',
			'bottoms.x[propane] = ${v('bottoms.x[propane]')}'],
		['condenser.duty = ${v('condenser.duty')} W', 'vapour.F = 10 mol/s', 'bottoms.F = 60 mol/s'],
	]
	same_answer(base, .partial_mixed, [], sets, 1e-9)!
}

// A spec is refused with which and why: a name the column hasn't, a
// component it hasn't, sides of different units, a bound, text that
// doesn't parse; and a count that isn't the degrees of freedom.
fn test_spec_refusals() {
	cases := {
		'vapour.F = 2 mol/s':       'vapour'
		'bottoms.x[water] = 0.1':   'water'
		'bottoms.F = 55 K':         'unit'
		'reflux_ratio <= 2':        'bound'
		'bottoms.F = (55 mol/s':    '('
		'stage21.T = 300 K':        'stage21'
		'distillate.F = feeds.n':   'feeds.n'
		'condenser.duty = 2 mol/s': 'unit'
	}
	for text, word in cases {
		depropanizer(.total, [], ['reflux_ratio = 2.5', text]) or {
			assert err is ConfigError, err.msg()
			msg := err.msg()
			assert msg.contains('spec 2') && msg.contains(text), msg
			assert msg.to_lower().contains(word.to_lower()), '${text}: ${msg}'
			continue
		}
		assert false, '${text} was accepted'
	}
	for specs in [['reflux_ratio = 2.5'], ['reflux_ratio = 2.5', 'bottoms.F = 60 mol/s',
		'distillate.F = 40 mol/s']] {
		depropanizer(.total, [], specs) or {
			assert err.msg().contains('2 degrees of freedom'), err.msg()
			continue
		}
		assert false, '${specs.len} specs were accepted'
	}
	// A free draw is one more.
	depropanizer(.total, [Draw{
		name:  'side'
		stage: 5
		phase: .liquid
	}], ['reflux_ratio = 2.5', 'bottoms.F = 60 mol/s']) or {
		assert err.msg().contains('3 degrees of freedom'), err.msg()
		return
	}
	assert false, 'a free draw took no spec'
}
