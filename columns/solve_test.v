module columns

import columns.idealised
import components
import flash
import math
import os
import thermo
import x.json2

// The fixture's helpers (each test file is compiled on its own).

fn floats(a json2.Any) []f64 {
	return a.as_array().map(it.f64())
}

fn ints(a json2.Any) []int {
	return a.as_array().map(it.int())
}

fn field(c map[string]json2.Any, key string) json2.Any {
	return c[key] or { panic('no ${key}') }
}

// rel is |a − b| over |b|, or |a − b| where b is 0.
fn rel(a f64, b f64) f64 {
	return if b == 0.0 { math.abs(a) } else { math.abs(a - b) / math.abs(b) }
}

// The fixture's columns, rebuilt.

struct MeshCase {
	name   string
	column Column
	x      []f64
	u      []f64
	raw    map[string]json2.Any
}

fn mesh_cases() []MeshCase {
	raw := json2.decode[json2.Any](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm7_mesh.json')) or {
		panic(err)
	}) or { panic(err) }
	return read_cases(field(raw.as_map(), 'cases'))
}

// tray_cases are M7's columns with Murphree efficiencies on their trays, by mpmath too
// (tools/gen_m16_trays.py, M16's criterion 5).
fn tray_cases() []MeshCase {
	raw := json2.decode[json2.Any](os.read_file(os.join_path(@VMODROOT, 'testdata',
		'm16_trays.json')) or { panic(err) }) or { panic(err) }
	return read_cases(field(raw.as_map(), 'trays'))
}

fn read_cases(cases json2.Any) []MeshCase {
	mut out := []MeshCase{}
	for a in cases.as_array() {
		c := a.as_map()
		out << MeshCase{
			name:   field(c, 'name').str()
			column: fixture_column(c)
			x:      floats(field(c, 'x'))
			u:      floats(field(c, 'u'))
			raw:    c
		}
	}
	return out
}

fn fixture_fluid(c map[string]json2.Any) thermo.Fluid {
	cp := field(c, 'cp').f64()
	if field(c, 'model').str() == 'alpha' {
		alpha := floats(field(c, 'alpha'))
		m := idealised.Alpha{
			comps: idealised.components(alpha.len)
			alpha: alpha
			a:     field(c, 'A').f64()
			b:     field(c, 'B').f64()
			p_ref: field(c, 'P_ref').f64()
		}
		return thermo.new_phase_fluid(m, idealised.gases(alpha.len, cp)) or { panic(err) }
	}
	k := floats(field(c, 'K'))
	return thermo.new_phase_fluid(idealised.ConstK{ comps: idealised.components(k.len), k: k }, idealised.gases(k.len,
		cp)) or {
		panic(err)
	}
}

fn run_of(r []f64) Efficiency {
	return Efficiency{int(r[0]), int(r[1]), r[2]}
}

fn fixture_column(c map[string]json2.Any) Column {
	fluid := fixture_fluid(c)
	mut feeds := []Feed{}
	for a in field(c, 'feeds').as_array() {
		f := a.as_map()
		flows := floats(field(f, 'flows'))
		root := if field(f, 'phase').str() == 'liquid' {
			thermo.Root.liquid
		} else {
			thermo.Root.vapor
		}
		st := fluid.model.phase(field(f, 'T').f64(), 1e5, flows, root) or { panic(err) }
		feeds << Feed{
			name:  'feed${feeds.len}'
			stage: field(f, 'stage').int()
			flows: flows
			h:     fluid.props(st).h
		}
	}
	mut draws := []Draw{}
	for a in field(c, 'draws').as_array() {
		d := a.as_map()
		draws << Draw{
			name:     'draw${draws.len}'
			stage:    field(d, 'stage').int()
			phase:    if field(d, 'phase').str() == 'liquid' { Phase.liquid } else { Phase.vapour }
			rate:     field(d, 'rate').f64()
			fraction: field(d, 'fraction').f64()
		}
	}
	heaters := field(c, 'heaters').as_array().map(Heater{
		name:  'heater'
		stage: field(it.as_map(), 'stage').int()
		duty:  field(it.as_map(), 'duty').f64()
	})
	p := field(c, 'pressure').as_map()
	config := Config{
		stages:         field(c, 'stages').int()
		condenser:      match field(c, 'condenser').str() {
			'total' { Condenser.total }
			'partial' { Condenser.partial }
			'partial_mixed' { Condenser.partial_mixed }
			else { Condenser.none }
		}
		reboiler:       if field(c, 'reboiler').str() == 'partial' {
			Reboiler.partial
		} else {
			Reboiler.none
		}
		feeds:          feeds
		draws:          draws
		heaters:        heaters
		pressure:       Pressure{
			top:       field(p, 'top').f64()
			drop:      field(p, 'drop').f64()
			bottom:    field(p, 'bottom').f64()
			condenser: field(p, 'condenser').f64()
		}
		subcool_t:      (c['subcool_t'] or { json2.Any(0.0) }).f64()
		subcool_margin: (c['subcool_margin'] or { json2.Any(0.0) }).f64()
		specs:          field(c, 'specs').as_array().map(it.str())
		efficiencies:   (c['efficiencies'] or { json2.Any([]json2.Any{}) }).as_array().map(run_of(floats(it)))
	}
	return new_column(fluid, config) or { panic(err) }
}

fn case_named(name string) MeshCase {
	for mc in mesh_cases() {
		if mc.name == name {
			return mc
		}
	}
	panic(name)
}

fn norm_inf(f []f64) f64 {
	mut s := 0.0
	for v in f {
		s = math.max(s, math.abs(v))
	}
	return s
}

// Steps 4 and 5: Naphtali–Sandholm from D8's start, inside-out, and D7's
// strategy.

// Criterion 3: Naphtali–Sandholm from D8's start reaches mpmath's answer of
// the same equations on each idealised column, to 1e-12 of each variable.
// Near total reflux (R = 1e5) the products are differences of flows R times
// theirs, D = V₁ − L₀, and each variable's rounding is that much more: so
// the bound is 100ε times the largest flow over the feeds' where that's
// larger (1.1e-9 there; measured 3.2e-10, and 5.6e-15 on the others).
fn test_newton_reaches_mpmath() {
	mut worst := 0.0
	mut worst_u := 0.0
	mut cases := mesh_cases()
	cases << tray_cases()
	for mc in cases {
		col := mc.column
		x0, u0 := col.start()!
		sol := col.newton(x0, u0)!
		mut big := 0.0
		for j in 0 .. col.n {
			for k in 0 .. col.c {
				big = math.max(big, math.max(mc.x[col.l_at(j, k)], mc.x[col.v_at(j, k)]))
			}
		}
		tol := math.max(1e-12, 100.0 * 2.220446049250313e-16 * big / col.fref)
		for q, v in mc.x {
			e := math.abs(sol.x[q] - v) / math.abs(v)
			assert e <= tol, '${mc.name}: variable ${q}, ${sol.x[q]} against ${v}'
			worst = math.max(worst, e)
		}
		for k, v in mc.u {
			e := math.abs(sol.u[k] - v) / math.max(math.abs(v), col.href * 1e-6)
			assert e <= tol, '${mc.name}: border ${k}, ${sol.u[k]} against ${v}'
			worst_u = math.max(worst_u, e)
		}
		want := newton_iterations[mc.name] or { panic(mc.name) }
		assert sol.iterations <= want, '${mc.name}: ${sol.iterations} iterations, held to ${want}'
	}
	assert worst > 0.0 && worst_u >= 0.0
}

// Each idealised column's Newton iterations from D8's start, measured,
// which can't grow.
const newton_iterations = {
	'cmo_total':       6
	'cmo_partial':     9
	'alpha_subcooled': 6
	'alpha_mixed':     7
	'absorber_k':      5
	'kremser':         2
	'fenske':          5
	// With efficiencies on their trays (M16's step 11).
	'distillation':    6
	'two_runs':        8
	'subcooled':       6
	'absorber':        6
}

// Convergence is quadratic at the end: each of the last steps' residual
// within a modest multiple of the square of the one before.
fn test_quadratic_convergence() {
	for name in ['cmo_total', 'alpha_subcooled', 'absorber_k'] {
		mc := case_named(name)
		x0, u0 := mc.column.start()!
		sol := mc.column.newton(x0, u0)!
		nm := sol.norms
		assert nm.len >= 3, name
		// The last step from above 1e-6 to below 1e-12 can only be quadratic.
		mut quadratic := false
		for k in 1 .. nm.len {
			if nm[k - 1] < 1e-4 && nm[k] <= 100.0 * nm[k - 1] * nm[k - 1] + 1e-15 {
				quadratic = true
			}
		}
		assert quadratic, '${name}: ${nm}'
	}
}

fn pr_depropanizer(spec2 string) !Column {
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
		condenser: .total
		reboiler:  .partial
		feeds:     [Feed{
			name:  'feed'
			stage: 10
			flows: feed
			h:     h
			p:     1.5e6
		}]
		pressure:  Pressure{
			top: 1.5e6
		}
		specs:     ['reflux_ratio = 2.5', spec2]
	})
}

// Step 0's PR depropanizer: solved, checked, and the prototype's answer
// (its stage 1 T 295.4091792138 K, its condenser −1967.549846 kW).
fn test_pr_depropanizer() {
	col := pr_depropanizer('bottoms.F = 60 mol/s')!
	x0, u0 := col.start()!
	sol := col.newton(x0, u0)!
	assert math.abs(sol.x[col.t_at(0)] - 295.4091792138) <= 1e-9
	assert math.abs(sol.u[col.qc] / 1e3 - -1967.549846) <= 1e-6
	// The prototype's 10 iterations, measured again.
	assert sol.iterations <= 10, '${sol.iterations}'
	// The same column specified by its distillate's propane instead: the
	// answer's bottoms flow comes back as the other spec's. (Not by its
	// propane fraction, which peaks near D = 40 mol/s, where ethane and
	// propane are all of it: two answers, 61.4 mol/s the other.)
	xb := sol.products.filter(it.name == 'distillate')[0]
	col2 := pr_depropanizer('distillate.n[propane] = ${xb.flows[1]:.17g} mol/s')!
	x2, u2 := col2.start()!
	s2 := col2.newton(x2, u2)!
	b := s2.products.filter(it.name == 'bottoms')[0]
	assert math.abs(sum(b.flows) - 60.0) <= 1e-8, '${sum(b.flows)}'
}

// Step 0's NRTL methanol–water: solved and checked.
fn test_nrtl_methanol_water() {
	db := components.load_default()!
	fluid := db.gamma_phi(['methanol', 'water'], liquid: .nrtl)!.fluid
	r := flash.pt(fluid.model, 330.0, 101325.0, [0.5, 0.5])!
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * 100.0 * fluid.props(ph.state).h
	}
	col := new_column(fluid, Config{
		stages:    15
		condenser: .total
		reboiler:  .partial
		feeds:     [Feed{
			name:  'feed'
			stage: 8
			flows: [50.0, 50.0]
			h:     h
		}]
		pressure:  Pressure{
			top: 101325.0
		}
		specs:     ['reflux_ratio = 1.5', 'bottoms.F = 50 mol/s']
	})!
	x0, u0 := col.start()!
	sol := col.newton(x0, u0)!
	// The prototype's: stage 1 at 337.9263029848 K.
	assert math.abs(sol.x[col.t_at(0)] - 337.9263029848) <= 1e-9
	// The prototype's 6 iterations, measured again.
	assert sol.iterations <= 6, '${sol.iterations}'
}

// A failure says how far the solver got: here, bottoms hotter than any of the feed
// boils at 15 bar, which no answer meets (measured: no step along Newton's direction
// after 11 iterations, the spec the worst row at 0.37 of its scale). More bottoms than
// feed, as this asked until M16, is refused before anything's solved.
fn test_failure_says_how_far() {
	col := pr_depropanizer('bottoms.T = 600 K')!
	x0, u0 := col.start()!
	col.newton(x0, u0, max_iterations: 30) or {
		assert err is SolveError, err.msg()
		e := err as SolveError
		assert e.method == 'Naphtali–Sandholm' && e.iteration > 0 && e.row in ['M', 'E', 'H',
			'scale', 'spec']
		assert e.residual > 0.1 && err.msg().contains('worst residual'), err.msg()
		return
	}
	assert false, 'bottoms at 600 K were met'
}

// Inside-out's iterations on each idealised column, outer and inner, and
// Naphtali–Sandholm's after it, measured, which can't grow; none where it
// refuses a constant-K column, whose T it can't get from K.
const inside_out_iterations = {
	'cmo_total':       [1, 4, 0]
	'cmo_partial':     [1, 5, 0]
	'alpha_subcooled': [1, 5, 0]
	'alpha_mixed':     [1, 4, 0]
	'fenske':          [1, 3, 1]
}

// Step 5 on criterion 3's columns: on constant relative volatility the
// simple models are the model itself, so one outer iteration gives the
// answer, and Naphtali–Sandholm, from it, mpmath's; on constant K inside-out
// refuses, and the strategy falls back to Naphtali–Sandholm from the start.
fn test_inside_out_idealised() {
	for mc in mesh_cases() {
		col := mc.column
		x0, u0 := col.start()!
		want := inside_out_iterations[mc.name] or {
			col.inside_out(x0, u0) or {
				assert err is InsideOutError && err.msg().contains("don't depend on T"), err.msg()
				sol := col.solve()!
				assert sol.outer == 0 && sol.fallback.contains('depend on T')
				assert sol.method == 'Naphtali–Sandholm'
				continue
			}
			assert false, '${mc.name}: inside-out took constant K'
			continue
		}
		io := col.inside_out(x0, u0)!
		assert io.outer <= want[0] && io.inner <= want[1], '${mc.name}: ${io.outer} outer, ${io.inner} inner'
		sol := col.solve()!
		assert sol.method == 'inside-out, then Naphtali–Sandholm' && sol.fallback == ''
		assert sol.iterations <= want[2], '${mc.name}: ${sol.iterations} Newton iterations'
		mut big := 0.0
		for j in 0 .. col.n {
			for k in 0 .. col.c {
				big = math.max(big, math.max(mc.x[col.l_at(j, k)], mc.x[col.v_at(j, k)]))
			}
		}
		tol := math.max(1e-12, 100.0 * 2.220446049250313e-16 * big / col.fref)
		for q, v in mc.x {
			assert math.abs(sol.x[q] - v) <= tol * math.abs(v), '${mc.name}: variable ${q}'
		}
	}
}

// A column with efficiencies is solved with perfect trays first, and Newton brings them
// in: from that answer it's a different way to mpmath's than from D8's start.
fn test_trays_from_perfect_ones() {
	for mc in tray_cases() {
		col := mc.column
		assert col.imperfect()
		sol := col.solve()!
		assert sol.method == 'Naphtali–Sandholm, from perfect trays', sol.method
		// Constant K has no inside-out, so its perfect trays were Newton's too.
		assert (sol.outer == 0) == (mc.name == 'absorber'), '${mc.name}: ${sol.outer}'
		assert sol.fallback.contains('depend on T') == (mc.name == 'absorber'), sol.fallback
		for q, v in mc.x {
			assert math.abs(sol.x[q] - v) <= 1e-12 * math.abs(v), '${mc.name}: variable ${q}'
		}
	}
}

// with_trays is a column whose trays all have one efficiency.
fn with_trays(plain &Column, specs []string, eta f64) !Column {
	return new_column(plain.fluid, Config{
		...plain.config
		specs:        specs
		efficiency:   eta
		efficiencies: []
	})!
}

// Trays of 5 % are too far from perfect ones to go to at once, and are reached in steps:
// more of Newton's iterations than any one step may take. What only trays of 1 % could
// have can't be, and it says how far it got.
fn test_poor_trays_are_reached_in_steps() {
	plain := pr_depropanizer('bottoms.F = 60 mol/s')!
	sol := with_trays(plain, plain.config.specs, 0.05)!.solve()!
	assert sol.method == 'Naphtali–Sandholm, from perfect trays'
	assert sol.iterations > step_iterations && sol.iterations <= 21, '${sol.iterations}'
	assert sol.fallback == ''
	if s := with_trays(plain, ['distillate.x[propane] = 0.7', 'bottoms.F = 60 mol/s'], 0.2)!.solve() {
		assert false, s.method
	} else {
		said := err.msg()
		assert said.starts_with('it was solved with perfect trays, and 75 % of the way from them to the efficiencies given: Naphtali–Sandholm'), said
	}
}

// A distillate as poor as real trays leave it is one that perfect trays can't give, even
// with next to no reflux: Newton takes the real ones from their own start, and says why.
// Where that fails too, both reasons are given.
fn test_what_perfect_trays_cant_give() {
	plain := tray_cases().filter(it.name == 'distillation')[0].column
	b := 0.5 * sum(plain.config.feeds[0].flows)
	bottoms := 'bottoms.F = ${b:.17g} mol/s'
	real := with_trays(plain, ['reflux_ratio = 1', bottoms], 0.2)!.solve()!
	assert real.method == 'Naphtali–Sandholm, from perfect trays'
	poor := real.products[0].flows[0] / b
	least := with_trays(plain, ['reflux_ratio = 0.02', bottoms], 1.0)!.solve()!
	assert least.products[0].flows[0] / b > poor + 0.04
	name := plain.fluid.model.components()[0].name
	sol := with_trays(plain, [bottoms, 'distillate.x[${name}] = ${poor:.17g}'], 0.2)!.solve()!
	assert sol.method == 'Naphtali–Sandholm' && sol.fallback.starts_with('with perfect trays: '), sol.fallback
	for q, v in real.x {
		assert math.abs(sol.x[q] - v) <= 1e-9 * math.abs(v), 'variable ${q}'
	}
	pr := pr_depropanizer('bottoms.F = 60 mol/s')!
	if s := with_trays(pr, ['bottoms.F = 60 mol/s', 'stage19.T = 340.36491987145592 K'], 0.05)!.solve() {
		assert false, s.method
	} else {
		own, perfect := err.msg().split_once('; and with perfect trays: ') or { panic(err.msg()) }
		assert own.starts_with('Naphtali–Sandholm: ') && perfect.contains('Naphtali–Sandholm: '), err.msg()
	}
}

// Trays at 100 % are the column without any: the same bits by the same way.
fn test_perfect_trays_are_no_trays() {
	plain := pr_depropanizer('bottoms.F = 60 mol/s')!
	perfect := new_column(plain.fluid, Config{
		...plain.config
		efficiency:   1.0
		efficiencies: [Efficiency{3, 7, 1.0}]
	})!
	assert !plain.imperfect() && !perfect.imperfect()
	a, b := plain.solve()!, perfect.solve()!
	assert a.method == b.method && a.iterations == b.iterations
	assert a.x.map(math.f64_bits(it)) == b.x.map(math.f64_bits(it))
	assert a.u.map(math.f64_bits(it)) == b.u.map(math.f64_bits(it))
}

// Every tray's vapour from scratch: y as far from the vapour rising to it towards the
// one in equilibrium with its liquid as its own efficiency says, on PR, whose K moves
// with y; the condenser and the reboiler at equilibrium.
fn test_each_tray_has_its_own_efficiency() {
	plain := pr_depropanizer('bottoms.F = 60 mol/s')!
	col := new_column(plain.fluid, Config{
		...plain.config
		efficiency:   0.7
		efficiencies: [Efficiency{4, 6, 0.4}, Efficiency{12, 12, 1.0}]
	})!
	sol := col.solve()!
	y := fn [col, sol] (j int) []f64 {
		v := sol.x[col.v_at(j, 0)..col.v_at(j, 0) + col.c]
		return v.map(it / sum(v))
	}
	for j in 0 .. col.n {
		eta := match j + 1 {
			1, 12, col.n { 1.0 }
			4, 5, 6 { 0.4 }
			else { 0.7 }
		}
		l := sol.x[col.l_at(j, 0)..col.l_at(j, 0) + col.c]
		x := l.map(it / sum(l))
		t := sol.x[col.t_at(j)]
		vap := col.fluid.model.phase(t, col.p[j], y(j), .vapor)!
		liq := col.fluid.model.phase(t, col.p[j], x, .liquid)!
		mut bubble := 0.0
		for k in 0 .. col.c {
			ks := math.exp(liq.ln_phi[k] - vap.ln_phi[k])
			below := if j < col.n - 1 { y(j + 1)[k] } else { 0.0 }
			want := eta * ks * x[k] + (1.0 - eta) * below
			assert math.abs(y(j)[k] - want) <= 1e-10, 'stage ${j + 1}, ${k}: ${y(j)[k]} against ${want}'
			bubble += ks * x[k]
		}
		// The compositions add up, so every tray's liquid is at its bubble point.
		assert math.abs(bubble - 1.0) <= 1e-9, 'stage ${j + 1}: ${bubble}'
	}
	// They separate less, at the same flows.
	perfect := plain.solve()!
	assert sol.products[0].flows[1] < perfect.products[0].flows[1] - 0.5
	assert sol.products[0].flows[2] > perfect.products[0].flows[2] + 0.5
}

fn nrtl_column(specs []string) !Column {
	db := components.load_default()!
	fluid := db.gamma_phi(['methanol', 'water'], liquid: .nrtl)!.fluid
	r := flash.pt(fluid.model, 330.0, 101325.0, [0.5, 0.5])!
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * 100.0 * fluid.props(ph.state).h
	}
	return new_column(fluid, Config{
		stages:    15
		condenser: .total
		reboiler:  .partial
		feeds:     [Feed{
			name:  'feed'
			stage: 8
			flows: [50.0, 50.0]
			h:     h
		}]
		pressure:  Pressure{
			top: 101325.0
		}
		specs:     specs
	})
}

// gap_between is the worst difference between two answers' variables, each
// over its size or 1e-6 of the feeds, and their border's, over its size or
// 1e-6 href. Each M row is met to 1e-12 of the flows through its stage
// (3e-10 mol/s on the deep trace's column), so two answers agree in a small
// flow to that, not to its own digits: the deep trace's differ by 1.8e-14
// mol/s in a flow below 1e-10, and a 1e-20 mol/s flow has none of its
// digits fixed.
fn gap_between(col Column, a Solution, b Solution) f64 {
	mut worst := 0.0
	for q in 0 .. a.x.len {
		worst = math.max(worst, math.abs(a.x[q] - b.x[q]) / math.max(math.abs(b.x[q]), 1e-6 * col.fref))
	}
	for k in 0 .. a.u.len {
		worst = math.max(worst, math.abs(a.u[k] - b.u[k]) / math.max(math.abs(b.u[k]), 1e-6 * col.href))
	}
	return worst
}

// On PR and NRTL: the strategy's answer is Naphtali–Sandholm's from the
// start, to 1e-10 (measured up to 8.9e-14), in iterations recorded: outer,
// inner, Newton's.
fn test_inside_out_pr_nrtl() {
	cases := {
		'PR':   [5, 19, 3]
		'NRTL': [4, 20, 3]
	}
	for name, want in cases {
		col := if name == 'PR' {
			pr_depropanizer('bottoms.F = 60 mol/s')!
		} else {
			nrtl_column(['reflux_ratio = 1.5', 'bottoms.F = 50 mol/s'])!
		}
		sol := col.solve()!
		assert sol.method == 'inside-out, then Naphtali–Sandholm', '${name}: ${sol.fallback}'
		assert sol.outer <= want[0] && sol.inner <= want[1] && sol.iterations <= want[2], '${name}: ${sol.outer} outer, ${sol.inner} inner, ${sol.iterations} Newton'
		direct := col.solve(method: .newton)!
		assert direct.outer == 0 && direct.method == 'Naphtali–Sandholm'
		g := gap_between(col, sol, direct)
		assert g <= 1e-10, '${name}: ${g}'
	}
}

// Why the strategy: a purity spec on a partial condenser's vapour, which
// Naphtali–Sandholm from D8's start doesn't solve (its blocks go singular
// after 45 iterations), and inside-out, then Naphtali–Sandholm, does.
fn test_strategy_solves_what_newton_alone_does_not() {
	db := components.load_default()!
	fluid := db.fluid(.pr, ['74-84-0', '74-98-6', '106-97-8', '109-66-0'])!
	feed := [10.0, 30.0, 50.0, 10.0]
	r := flash.pt(fluid.model, 320.0, 1.5e6, feed.map(it / 100.0))!
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * 100.0 * fluid.props(ph.state).h
	}
	col := new_column(fluid, Config{
		stages:    20
		condenser: .partial
		reboiler:  .partial
		feeds:     [Feed{
			name:  'feed'
			stage: 10
			flows: feed
			h:     h
			p:     1.5e6
		}]
		draws:     [Draw{
			name:  'side'
			stage: 6
			phase: .liquid
		}, Draw{
			name:  'vside'
			stage: 15
			phase: .vapour
			rate:  3.0
		}]
		pressure:  Pressure{
			top: 1.5e6
		}
		specs:     ['vapour.x[ethane] = 0.25998110752495746', 'bottoms.F = 55 mol/s', 'side.F = 4 mol/s']
	})!
	if _ := col.solve(method: .newton) {
		assert false, 'Naphtali–Sandholm alone solved it: the test needs a harder case'
	}
	sol := col.solve()!
	assert sol.method == 'inside-out, then Naphtali–Sandholm'
	// Measured: 5 outer, 35 inner, 3 Newton.
	assert sol.outer <= 5 && sol.inner <= 35 && sol.iterations <= 3, '${sol.outer} ${sol.inner} ${sol.iterations}'
	// And forcing inside-out gives the same; a failure under it is its own.
	forced := col.solve(method: .inside_out)!
	assert gap_between(col, forced, sol) == 0.0
}

// Forcing inside-out on a column it can't do is its own error, not a
// fallback.
fn test_forced_inside_out_fails_alone() {
	mc := case_named('kremser')
	mc.column.solve(method: .inside_out) or {
		assert err is InsideOutError, err.msg()
		return
	}
	assert false, 'inside-out took constant K'
}

// A deep trace: heavy n-octane and n-decane in a depropanizer's feed reach
// its distillate at about 1e-20 mol/s. Scaled by its flows (D7 as amended
// in step 0), such a component's M row is that small in every entry, so
// A's rows are each scaled by their largest entry too; without that, the
// condenser's block was singular to the LU's test (a pivot of 5.5e-22
// against 1.2), from inside-out's profile and from the start alike.
fn test_a_deep_trace() {
	db := components.load_default()!
	fluid := db.fluid(.pr, ['74-84-0', '74-98-6', '106-97-8', '109-66-0', '111-65-9', '124-18-5'])!
	feed := [10.0, 30.0, 45.0, 10.0, 3.0, 2.0]
	r := flash.pt(fluid.model, 320.0, 1.5e6, feed.map(it / 100.0))!
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * 100.0 * fluid.props(ph.state).h
	}
	col := new_column(fluid, Config{
		stages:    25
		condenser: .total
		reboiler:  .partial
		feeds:     [Feed{
			name:  'feed'
			stage: 13
			flows: feed
			h:     h
			p:     1.5e6
		}]
		pressure:  Pressure{
			top: 1.5e6
		}
		specs:     ['reflux_ratio = 3', 'bottoms.F = 60 mol/s']
	})!
	sol := col.solve()!
	assert sol.method == 'inside-out, then Naphtali–Sandholm', sol.fallback
	d := sol.products.filter(it.name == 'distillate')[0]
	assert d.flows[5] < 1e-15, '${d.flows}'
	direct := col.solve(method: .newton)!
	// The traces are determined only to the rows' tolerance, 1e-12 of the
	// flows through a stage (up to 4 times the feed's here), so to 4e-12
	// mol/s, 4e-6 of gap_between's floor of 1e-6 of the feed. Since step
	// 12 the direct solve leaves n-decane at 1.9e-12 mol/s on stage 2, where
	// inside-out's has 5.2e-18: 7.1e-8 of the floor. Each meets D9's check.
	assert gap_between(col, sol, direct) <= 1e-5
}

// D7's limit: no step moves a T more than 10 K, the whole step scaled.
// From estimates that put NRTL methanol–water's profile 30 to 40 K low,
// Naphtali–Sandholm's first steps want far more, and some step takes the
// whole 10 K. (On PR, a start that far off leaves the condenser's
// incipient vapour with no vapour root, D12's case.)
fn test_steps_held_to_10_k() {
	col0 := nrtl_column(['reflux_ratio = 1.5', 'bottoms.F = 50 mol/s'])!
	col := new_column(col0.fluid, Config{
		...col0.config
		estimates: Estimates{
			t_top:    305.0
			t_bottom: 335.0
		}
	})!
	sol := col.solve(method: .newton)!
	mut most := 0.0
	for m in sol.t_moves {
		most = math.max(most, m)
	}
	assert most <= 10.0 + 1e-9, '${sol.t_moves}'
	assert most >= 9.999, '${sol.t_moves}'
	direct := col0.solve(method: .newton)!
	assert gap_between(col, sol, direct) <= 1e-9
}
