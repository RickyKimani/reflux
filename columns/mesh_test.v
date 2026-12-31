module columns

import columns.idealised
import components
import flash
import math
import numeric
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

// mpmath's answers, rounded to doubles, are answers in reflux's equations:
// the residual vanishes to the rounding of its terms, and the check passes.
fn test_mpmath_answers_solve_the_equations() {
	mut worst := 0.0
	mut cases := mesh_cases()
	cases << tray_cases()
	for mc in cases {
		assert mc.column.active == ints(field(mc.raw, 'active')), mc.name
		f, g := mc.column.rows(mc.x, mc.u)!
		// The rows' terms are flows over the feeds: R = 1e5's reflux is 5e4
		// of them, so its row's rounding is that much more.
		col := mc.column
		mut scale := 1.0
		for j in 0 .. col.n {
			for k in 0 .. col.c {
				scale = math.max(scale, math.max(mc.x[col.l_at(j, k)], mc.x[col.v_at(j, k)]) / col.fref)
			}
		}
		e := norm_inf(f) / scale
		// Measured up to 2.7e-15.
		assert e <= 1e-13, '${mc.name}: |F| ${e} of its terms'
		worst = math.max(worst, e)
		// The border's rows too, a total condenser's energy balance and the
		// specs, each over its scale.
		assert norm_inf(g) <= 1e-13 * scale, '${mc.name}: border ${g}'
		ch := mc.column.check(mc.x, mc.u) or { panic('${mc.name}: ${err}') }
		assert ch.balance <= 1e-14 && ch.column <= 1e-14 && ch.lnf <= 1e-13, '${mc.name}: ${ch}'
		assert ch.energy <= 1e-13 && ch.spec <= 1e-13, '${mc.name}: ${ch}'
	}
	assert worst > 0.0
}

fn norm_inf(f []f64) f64 {
	mut s := 0.0
	for v in f {
		s = math.max(s, math.abs(v))
	}
	return s
}

fn case_named(name string) MeshCase {
	for mc in mesh_cases() {
		if mc.name == name {
			return mc
		}
	}
	panic(name)
}

// Kremser's equation follows on constant K with a trace solute, L and V
// all but constant: the solute's fraction absorbed, (A^(N+1) − A)/(A^(N+1)
// − 1) with A = L/(KV).
fn test_kremser_follows() {
	mc := case_named('kremser')
	col := mc.column
	x := mc.x
	n := col.n
	// The solute is component 1, active index 1.
	gas_in := 4e-7
	gas_out := x[col.v_at(0, 1)]
	absorbed := 1.0 - gas_out / gas_in
	mut l := 0.0
	mut v := 0.0
	for k in 0 .. col.c {
		l += x[col.l_at(n - 1, k)]
		v += x[col.v_at(0, k)]
	}
	a := l / (0.8 * v)
	kremser := (math.pow(a, f64(n + 1)) - a) / (math.pow(a, f64(n + 1)) - 1.0)
	// L/V varies with the carrier's millionth that dissolves and the
	// solvent's that strips: measured 6.2e-8.
	assert math.abs(absorbed - kremser) <= 1e-6, '${absorbed} against ${kremser}'
}

// Fenske follows near total reflux: at R = 1e5 a binary's separation is
// α^N for its N − 1 equilibrium stages below a total condenser.
fn test_fenske_follows() {
	mc := case_named('fenske')
	col := mc.column
	x := mc.x
	n := col.n
	l0 := x[col.l_at(0, 0)] + x[col.l_at(0, 1)]
	d := mc.u[col.sb] * l0
	xd := x[col.l_at(0, 0)] / l0
	lb := x[col.l_at(n - 1, 0)] + x[col.l_at(n - 1, 1)]
	xb := x[col.l_at(n - 1, 0)] / lb
	sep := (xd / (1.0 - xd)) * ((1.0 - xb) / xb)
	fenske := math.pow(2.0, f64(n - 1))
	assert d > 49.99 && d < 50.01
	// The gap is of order N/R: measured 8.8e-5.
	assert math.abs(sep / fenske - 1.0) <= 1e-3, '${sep} against ${fenske}'
}

// full_rows is (F, G) at z = (x, u), the border's rows after the stages'.
fn full_rows(col Column, z []f64) ![]f64 {
	mut f, g := col.rows(z[..col.nvar], z[col.nvar..])!
	f << g
	return f
}

// full_jacobian is the bordered system's Jacobian in z = (x, u), dense:
// [A B; C D].
fn full_jacobian(col Column, x []f64, u []f64) ![]f64 {
	mut j := col.new_jacobian()
	col.jacobian(x, u, mut j)!
	a := j.a.dense()
	b := j.b
	c := j.c
	d := j.d
	n := col.nvar
	m := n + col.nb
	mut full := []f64{len: m * m}
	for r in 0 .. n {
		for q in 0 .. n {
			full[r * m + q] = a[r * n + q]
		}
		for k in 0 .. col.nb {
			full[r * m + n + k] = b[k][r]
		}
	}
	for k in 0 .. col.nb {
		for q in 0 .. n {
			full[(n + k) * m + q] = c[k][q]
		}
		for q in 0 .. col.nb {
			full[(n + k) * m + n + q] = d[k][q]
		}
	}
	return full
}

// jacobian_gap is the exact Jacobian's worst gap from central differences,
// the bordered system's, the specs' rows and the border's columns too, less
// each difference's rounding, over each entry's size plus 1e-8 of its row's
// largest, each entry the best of
// three steps: 1e-4 and 1e-6 of its variable, and 1e-6 of the feeds (half
// the variable at most; 1e-4 and 1e-6 of a duty, and 1 W). A small
// difference of large terms, as E's diagonal is, loses digits in the
// differences at a large step; a trace's flow moves a row by less than its
// rounding at a step relative to itself.
fn jacobian_gap(col Column, x []f64, u []f64) !f64 {
	a := full_jacobian(col, x, u)!
	mut z := x.clone()
	z << u
	m := z.len
	mut rowmax := []f64{len: m}
	for r in 0 .. m {
		for q in 0 .. m {
			rowmax[r] = math.max(rowmax[r], math.abs(a[r * m + q]))
		}
	}
	mut worst := 0.0
	for q in 0 .. m {
		mut best := []f64{len: m, init: math.inf(1)}
		third := if q < col.nvar {
			math.min(1e-6 * col.fref, 0.5 * math.abs(z[q]))
		} else {
			math.min(1.0, 0.5 * math.abs(z[q]))
		}
		for h in [1e-4 * math.abs(z[q]), 1e-6 * math.abs(z[q]), third] {
			if h == 0.0 {
				continue
			}
			mut zp := z.clone()
			mut zm := z.clone()
			zp[q] += h
			zm[q] -= h
			fp := full_rows(col, zp)!
			fm := full_rows(col, zm)!
			for r in 0 .. m {
				fd := (fp[r] - fm[r]) / (2.0 * h)
				// Less the difference's own rounding, 64ε of the row over 2h:
				// a spec x_a/x_b = 30's derivative in a third component's
				// flow is exactly 0, and its difference 3.6e-11.
				noise := 64.0 * 2.220446049250313e-16 * (math.abs(fp[r]) + math.abs(fm[r])) / (2.0 * h)
				gap := math.max(0.0, math.abs(a[r * m + q] - fd) - noise)
				best[r] = math.min(best[r], gap / (math.abs(a[r * m + q]) + 1e-8 * rowmax[r]))
			}
		}
		for r in 0 .. m {
			worst = math.max(worst, best[r])
		}
	}
	return worst
}

// The Jacobian is exact on every configuration the fixture has, at its
// answer and away from it.
fn test_jacobian_idealised() {
	mut cases := mesh_cases()
	cases << tray_cases()
	for mc in cases {
		g := jacobian_gap(mc.column, mc.x, mc.u)!
		mut away := mc.x.clone()
		for q in 0 .. away.len {
			away[q] *= 1.0 + 0.05 * math.sin(f64(q))
		}
		mut uaway := mc.u.clone()
		for q in 0 .. uaway.len {
			uaway[q] *= 1.0 + 0.05 * math.cos(f64(q))
		}
		g2 := jacobian_gap(mc.column, away, uaway)!
		// Measured up to 1.8e-6 (the Kremser case's traces), else 8.2e-9.
		assert g <= 1e-5 && g2 <= 1e-5, '${mc.name}: ${g} ${g2}'
	}
}

// A real column's state: each stage's liquid linear between two
// compositions, at its bubble point, its vapour the bubble point's, with
// flows of a column's size; s 0.3 (0.4 against R = 2.5 makes the reflux
// spec's ∂/∂l exactly 0, and the differences' noise over a zero looks like
// a gap). Not an answer: a place to test the Jacobian, with both phases at
// every stage.
fn bubble_state(col Column, top []f64, bottom []f64, l f64, v f64) ([]f64, []f64) {
	mut x := []f64{len: col.nvar}
	for j in 0 .. col.n {
		w := f64(j) / f64(col.n - 1)
		mut z := []f64{len: col.nc}
		for k, i in col.active {
			z[i] = (1.0 - w) * top[k] + w * bottom[k]
		}
		b := flash.pvf(col.fluid.model, col.p[j], 0.0, z) or { panic(err) }
		for k, i in col.active {
			x[col.v_at(j, k)] = v * b.phases[0].state.n[i] / sum(b.phases[0].state.n)
			x[col.l_at(j, k)] = l * z[i]
		}
		x[col.t_at(j)] = b.t
	}
	// The border: duties of a column's size; a condenser's s and each free
	// draw's ratio 0.3.
	mut u := []f64{len: col.nb}
	if col.qc >= 0 {
		u[col.qc] = -2e6
	}
	if col.qr >= 0 {
		u[col.qr] = 2.5e6
	}
	for r in col.ratios {
		u[r] = 0.3
	}
	return x, u
}

fn pr_column(condenser Condenser, reboiler Reboiler, subcool_t f64) Column {
	db := components.load_default() or { panic(err) }
	fluid := db.fluid(.pr, ['74-84-0', '74-98-6', '106-97-8', '109-66-0']) or { panic(err) }
	// Specs of every kind between the configurations.
	mut specs := match condenser {
		.total, .partial { ['reflux_ratio = 2.5'] }
		.partial_mixed { ['reflux_ratio = 2.5', 'vapour.F = 5 mol/s'] }
		.none { []string{} }
	}
	if reboiler == .partial {
		specs << 'bottoms.x[propane] = 0.01'
	}
	return new_column(fluid, Config{
		stages:         12
		condenser:      condenser
		reboiler:       reboiler
		feeds:          [Feed{
			name:  'feed'
			stage: 6
			flows: [10.0, 30.0, 50.0, 10.0]
			h:     -1.2e7
			p:     1.6e6
		}]
		draws:          [Draw{
			name:  'side'
			stage: 4
			phase: .liquid
			rate:  3.0
		}, Draw{
			name:     'vside'
			stage:    9
			phase:    .vapour
			fraction: 0.05
		}, Draw{
			name:  'vrate'
			stage: 7
			phase: .vapour
			rate:  4.0
		}, Draw{
			name:     'lfrac'
			stage:    10
			phase:    .liquid
			fraction: 0.1
		}]
		heaters:        [Heater{
			name:  'h'
			stage: 8
			duty:  1e4
		}]
		pressure:       Pressure{
			top:       1.5e6
			drop:      5e3
			condenser: 1.45e6
		}
		subcool_margin: if condenser == .total && subcool_t == 0.0 { 3.0 } else { 0.0 }
		subcool_t:      subcool_t
		specs:          specs
	}) or { panic(err) }
}

// On PR (through VolumeRoots) and NRTL (through the γ–φ fluid), every
// configuration: the Jacobian against differences.
fn test_jacobian_real_models() {
	top := [0.25, 0.73, 0.02, 0.0001]
	bottom := [0.0001, 0.01, 0.83, 0.16]
	for cond in [Condenser.total, .partial, .partial_mixed, .none] {
		for reb in [Reboiler.partial, .none] {
			col := pr_column(cond, reb, 0.0)
			x, u := bubble_state(col, top, bottom, 120.0, 140.0)
			g := jacobian_gap(col, x, u)!
			// Measured up to 3.6e-9.
			assert g <= 1e-6, 'PR ${cond} ${reb}: ${g}'
		}
	}
	// A total condenser's reflux subcooled to a given T, whose H then
	// doesn't move with the condenser's T.
	col0 := pr_column(.total, .partial, 290.0)
	x0, u0 := bubble_state(col0, top, bottom, 120.0, 140.0)
	g0 := jacobian_gap(col0, x0, u0)!
	assert g0 <= 1e-6, 'PR subcooled to a T: ${g0}'
	// And with the condenser's duty given, so its own energy row is there.
	col1 := new_column(col0.fluid, Config{
		...col0.config
		specs: ['condenser.duty = -2 MW', 'distillate.n[ethane] = 0.999*feeds.n[ethane]']
	})!
	x1, u1 := bubble_state(col1, top, bottom, 120.0, 140.0)
	g1 := jacobian_gap(col1, x1, u1)!
	assert g1 <= 1e-6, 'PR subcooled to a T, a duty: ${g1}'
	db := components.load_default()!
	nrtl := db.gamma_phi(['methanol', 'water'], liquid: .nrtl)!.fluid
	col := new_column(nrtl, Config{
		stages:    10
		condenser: .total
		reboiler:  .partial
		feeds:     [Feed{
			name:  'feed'
			stage: 5
			flows: [50.0, 50.0]
			h:     -2.8e7
		}]
		pressure:  Pressure{
			top: 101325.0
		}
		specs:     ['reflux_ratio = 1.5', 'stage7.T = 350 K']
	})!
	x, u := bubble_state(col, [0.98, 0.02], [0.02, 0.98], 80.0, 120.0)
	g := jacobian_gap(col, x, u)!
	// Measured 7.2e-9.
	assert g <= 1e-6, 'NRTL: ${g}'
}

// The check refuses each kind of planted defect, naming the stage.
fn test_check_refuses_defects() {
	mc := case_named('cmo_total')
	col := mc.column
	// A stage out of balance: one liquid flow moved by 1e-8 of itself, a
	// few 1e-10 of the flows through the stage, just past the tolerance.
	mut x := mc.x.clone()
	x[col.l_at(3, 1)] *= 1.0 + 1e-8
	col.check(x, mc.u) or {
		assert err is CheckError
		e := err as CheckError
		assert e.stage == 4 && e.reason.contains('component'), err.msg()
		unequal_lnf(mc)
		return
	}
	assert false, 'an unbalanced stage passed'
}

// T moved by 1e-6 K: the balances still hold (no sensible heat), ln f
// doesn't.
fn unequal_lnf(mc MeshCase) {
	col := mc.column
	mut x := mc.x.clone()
	x[col.t_at(5)] += 1e-6
	col.check(x, mc.u) or {
		e := err as CheckError
		assert e.stage == 6 && e.reason.contains('ln f'), err.msg()
		unmet_spec(mc)
		return
	}
	assert false, 'unequal ln f passed'
}

// A spec 1e-7 from what the answer has.
fn unmet_spec(mc MeshCase) {
	col := mc.column
	cfg := Config{
		...col.config
		specs: [col.config.specs[0], 'bottoms.F = 55.0000055 mol/s']
	}
	c2 := new_column(col.fluid, cfg) or { panic(err) }
	c2.check(mc.x, mc.u) or {
		e := err as CheckError
		assert e.stage == 0 && e.reason.contains('spec 2'), err.msg()
		return
	}
	assert false, 'an unmet spec passed'
}

// A variable that isn't positive is refused at its own stage, past a
// condenser's larger block.
fn test_check_refuses_nonpositive_variable() {
	mc := case_named('cmo_total')
	col := mc.column
	mut x := mc.x.clone()
	x[col.v_at(5, 2)] = -1e-9
	col.check(x, mc.u) or {
		e := err as CheckError
		assert e.stage == 6 && e.reason.contains('variable'), err.msg()
		return
	}
	assert false, 'a negative flow passed'
}

// A draw by fraction takes that fraction of its stage's phase leaving:
// U/(U + L) = f, as a ratio U/L = f/(1 − f).
fn test_draws_by_fraction() {
	mc := case_named('cmo_total')
	col := new_column(mc.column.fluid, Config{
		...mc.column.config
		draws: [Draw{
			name:     'side liquid'
			stage:    3
			phase:    .liquid
			fraction: 0.2
		}, Draw{
			name:     'side vapour'
			stage:    6
			phase:    .vapour
			fraction: 0.1
		}]
	})!
	x := mc.x
	for p in col.products(x, mc.u) {
		j := p.stage - 1
		if p.name == 'side liquid' {
			mut l := 0.0
			for k in 0 .. col.c {
				l += x[col.l_at(j, k)]
			}
			u := sum(p.flows)
			assert math.abs(u / (u + l) - 0.2) <= 1e-15
		}
		if p.name == 'side vapour' {
			mut v := 0.0
			for k in 0 .. col.c {
				v += x[col.v_at(j, k)]
			}
			w := sum(p.flows)
			assert math.abs(w / (w + v) - 0.1) <= 1e-15
		}
	}
	assert col.products(x, mc.u).len == 4
}

// one_stage is a column of one stage, no condenser or reboiler: a flash,
// at T with liquid composition xl and both phases' flows 50 mol/s, its feed
// and enthalpy whatever balances it.
fn one_stage(fluid thermo.Fluid, t f64, xl []f64) (Column, []f64) {
	ls := fluid.model.phase(t, 1e5, xl.map(it * 50.0), .liquid) or { panic(err) }
	vs0 := fluid.model.phase(t, 1e5, xl, .vapor) or { panic(err) }
	mut y := []f64{len: xl.len}
	for i in 0 .. xl.len {
		y[i] = xl[i] * math.exp(ls.ln_phi[i] - vs0.ln_phi[i])
	}
	sy := sum(y)
	y = y.map(it / sy)
	vs := fluid.model.phase(t, 1e5, y.map(it * 50.0), .vapor) or { panic(err) }
	feed := []f64{len: xl.len, init: 50.0 * (xl[index] + y[index])}
	col := new_column(fluid, Config{
		stages:    1
		condenser: .none
		reboiler:  .none
		feeds:     [Feed{
			name:  'feed'
			stage: 1
			flows: feed
			h:     fluid.props(ls).h + fluid.props(vs).h
		}]
		pressure:  Pressure{
			top: 1e5
		}
	}) or { panic(err) }
	mut x := []f64{len: col.nvar}
	for k in 0 .. xl.len {
		x[col.v_at(0, k)] = 50.0 * y[k]
		x[col.l_at(0, k)] = 50.0 * xl[k]
	}
	x[col.t_at(0)] = t
	return col, x
}

// A liquid that would split is refused, at the bubble point that makes
// it otherwise an answer: Margules' A = 3 at x = ½ is past A = 2's spinodal.
fn test_check_refuses_unstable_liquid() {
	comps := idealised.components(2)
	alpha := [1.2, 1.0]
	mut m := idealised.Alpha{
		comps:    comps
		alpha:    alpha
		a:        10.0
		b:        3500.0
		p_ref:    1e5
		margules: 3.0
	}
	fluid := thermo.new_phase_fluid(m, idealised.gases(2, 0.0))!
	// T where Σ Kᵢxᵢ = 1 at x = ½, by bisection.
	t := numeric.bisect(idealised.BubbleGap{ fluid: fluid, x: [0.5, 0.5] }, 250.0, 450.0)!
	col, x := one_stage(fluid, t, [0.5, 0.5])
	// Everything else holds: the residual vanishes.
	f, _ := col.rows(x, [])!
	assert norm_inf(f) <= 1e-14
	col.check(x, []) or {
		e := err as CheckError
		assert e.stage == 1 && e.reason.contains('split'), err.msg()
		// With A = 1, the same stage passes.
		m = idealised.Alpha{
			...m
			margules: 1.0
		}
		f1 := thermo.new_phase_fluid(m, idealised.gases(2, 0.0))!
		t1 := numeric.bisect(idealised.BubbleGap{ fluid: f1, x: [0.5, 0.5] }, 250.0, 450.0)!
		c1, x1 := one_stage(f1, t1, [0.5, 0.5])
		c1.check(x1, [])!
		return
	}
	assert false, 'an unstable liquid passed'
}

// One phase twice, as a cubic beyond its critical point gives: refused as
// a trivial solution, though its balances and ln f hold.
fn test_check_refuses_trivial_stage() {
	fluid := thermo.new_phase_fluid(idealised.Twin{ comps: idealised.components(3) }, idealised.gases(3, 50.0))!
	col, x := one_stage(fluid, 350.0, [0.2, 0.3, 0.5])
	f, _ := col.rows(x, [])!
	assert norm_inf(f) <= 1e-14
	col.check(x, []) or {
		e := err as CheckError
		assert e.stage == 1 && e.reason.contains('trivial'), err.msg()
		return
	}
	assert false, 'a trivial stage passed'
}

fn test_config_refusals() {
	fluid := fixture_fluid(case_named('cmo_total').raw)
	ok := case_named('cmo_total').column.config
	bad_configs := [
		Config{
			...ok
			stages: 1
		},
		// Too few specs; a name the column hasn't (a total condenser has no
		// vapour product); units that differ; a bound, not an equation; a
		// component it hasn't; a spec that doesn't parse.
		Config{
			...ok
			specs: ['reflux_ratio = 2']
		},
		Config{
			...ok
			specs: ['reflux_ratio = 2', 'vapour.F = 2 mol/s']
		},
		Config{
			...ok
			specs: ['reflux_ratio = 2', 'bottoms.F = 55 K']
		},
		Config{
			...ok
			specs: ['reflux_ratio <= 2', 'bottoms.F = 55 mol/s']
		},
		Config{
			...ok
			specs: ['reflux_ratio = 2', 'bottoms.x[water] = 0.1']
		},
		Config{
			...ok
			specs: ['reflux_ratio = 2', 'bottoms.F = (55 mol/s']
		},
		Config{
			...ok
			feeds: [Feed{
				name:  'f'
				stage: 9
				flows: [1.0, 1.0, 1.0]
			}]
		},
		Config{
			...ok
			feeds: []
		},
		Config{
			...ok
			draws: [Draw{
				name:  'd'
				stage: 1
				phase: .liquid
				rate:  1.0
			}]
		},
		Config{
			...ok
			draws: [Draw{
				name:     'd'
				stage:    3
				phase:    .liquid
				rate:     1.0
				fraction: 0.5
			}]
		},
		Config{
			...ok
			pressure: Pressure{
				top:    1e5
				drop:   100.0
				bottom: 2e5
			}
		},
		Config{
			...ok
			subcool_t:      340.0
			subcool_margin: 2.0
		},
	]
	for k, cfg in bad_configs {
		if _ := new_column(fluid, cfg) {
			assert false, 'config ${k} was accepted'
		} else {
			assert err is ConfigError, '${k}: ${err}'
		}
	}
	// A feed below its stage's pressure is taken, with a warning.
	col := new_column(fluid, Config{
		...ok
		feeds: [Feed{
			name:  'low'
			stage: 4
			flows: [30.0, 40.0, 30.0]
			h:     -8.7e6
			p:     5e4
		}]
	})!
	assert col.warnings.len == 1 && col.warnings[0].contains('below its stage')
	// A component in no feed has no variables.
	c2 := new_column(fluid, Config{
		...ok
		feeds: [Feed{
			name:  'two'
			stage: 4
			flows: [30.0, 0.0, 30.0]
			h:     -5.8e6
		}]
	})!
	assert c2.active == [0, 2] && c2.c == 2 && c2.nvar == 5 * 8
}

// Step 6: every kind of name in a spec, its row's derivatives exact,
// against differences: each product's F, T, n and x, a draw's (at a rate,
// by a fraction, free), the duties, the ratios, the feeds, a stage's T,
// and sums, products, quotients and a T in degC of them. The specs needn't
// be consistent: only their derivatives are tested.
fn test_jacobian_every_name() {
	top := [0.25, 0.73, 0.02, 0.0001]
	bottom := [0.0001, 0.01, 0.83, 0.16]
	free := Draw{
		name:  'free'
		stage: 3
		phase: .liquid
	}
	vfree := Draw{
		name:  'vfree'
		stage: 11
		phase: .vapour
	}
	sets := {
		Condenser.total:         [
			['boilup_ratio = 3', 'reboiler.duty = 2 MW', 'free.F = 2 mol/s', 'vfree.x[propane] = 0.2'],
			['bottoms.T = 400 K', 'distillate.T = 300 K', 'free.x[propane] = 0.5', 'vfree.T = 350 K'],
			["side.x['n-butane'] = 0.3", 'vside.n[propane] = 0.2 mol/s', 'vrate.T = 350 K',
				'lfrac.F*vfree.F = 3 mol^2/s^2'],
			['0.4*feeds.F = distillate.F', 'stage3.T - stage9.T = -40 K', 'free.n[ethane] = 0.1 mol/s',
				'(stage10.T in degC) = 80'],
			["distillate.x[propane]/distillate.x['n-butane'] = 30",
				'bottoms.n[propane] = 0.01*feeds.n[propane]', 'lfrac.T = 360 K',
				'condenser.duty = -2 MW'],
		]
		Condenser.partial:       [
			['vapour.T = 290 K', 'vapour.x[ethane] = 0.3', 'free.F = 1 mol/s',
				'vfree.n[ethane] = 0.01 mol/s'],
		]
		Condenser.partial_mixed: [
			['distillate.F = 20 mol/s', 'vapour.F = 5 mol/s', 'reflux_ratio = 2', 'free.F = 1 mol/s',
				'vfree.F = 2 mol/s'],
		]
	}
	for cond, list in sets {
		base := pr_column(cond, .partial, 0.0)
		for specs in list {
			mut draws := base.config.draws.clone()
			draws << free
			draws << vfree
			col := new_column(base.fluid, Config{
				...base.config
				draws: draws
				specs: specs
			})!
			x, u := bubble_state(col, top, bottom, 120.0, 140.0)
			g := jacobian_gap(col, x, u)!
			// Measured up to 3.6e-9, as the other real columns'.
			assert g <= 1e-6, '${cond} ${specs}: ${g}'
		}
	}
}

// What a tray's efficiency can't be, and where it can't be given.
fn test_efficiencies_refused() {
	fluid := fixture_fluid(case_named('cmo_total').raw)
	ok := case_named('cmo_total').column.config // 10 stages, a condenser and a reboiler
	for name, c in {
		"the trays' efficiency is 0, ":                                     Config{
			...ok
			efficiency: 0.0
		}
		"the trays' efficiency is 1.2":                                     Config{
			...ok
			efficiency: 1.2
		}
		"the trays' efficiency is nan":                                     Config{
			...ok
			efficiency: math.nan()
		}
		"stage 3's efficiency is 1.01":                                     Config{
			...ok
			efficiencies: [Efficiency{3, 3, 1.01}]
		}
		"stages 3 to 4's efficiency is -0.1":                               Config{
			...ok
			efficiencies: [Efficiency{3, 4, -0.1}]
		}
		'given to stages 5 to 4: the first of them comes first':            Config{
			...ok
			efficiencies: [Efficiency{5, 4, 0.5}]
		}
		'given to stages 0 to 4, outside 1 to ${ok.stages}':                Config{
			...ok
			efficiencies: [Efficiency{0, 4, 0.5}]
		}
		'given to stages 4 to ${ok.stages + 1}, outside 1 to ${ok.stages}': Config{
			...ok
			efficiencies: [Efficiency{4, ok.stages + 1, 0.5}]
		}
		'stage 1 is the condenser':                                         Config{
			...ok
			efficiencies: [Efficiency{1, 4, 0.5}]
		}
		'stage ${ok.stages} is the reboiler':                               Config{
			...ok
			efficiencies: [Efficiency{4, ok.stages, 0.5}]
		}
		'stage 5 is given two efficiencies':                                Config{
			...ok
			efficiencies: [Efficiency{3, 5, 0.5}, Efficiency{5, 6, 0.5}]
		}
	} {
		new_column(fluid, c) or {
			assert err is ConfigError && err.msg().contains(name), '${name}: ${err.msg()}'
			continue
		}
		assert false, '${name}: taken'
	}
	// One for the column, and every stage but the ends has it; a run's own is instead.
	col := new_column(fluid, Config{
		...ok
		efficiency:   0.5
		efficiencies: [Efficiency{2, 3, 0.25}, Efficiency{ok.stages - 1, ok.stages - 1, 1.0}]
	})!
	mut want := []f64{len: ok.stages, init: 0.5}
	want[0], want[1], want[2] = 1.0, 0.25, 0.25
	want[ok.stages - 2], want[ok.stages - 1] = 1.0, 1.0
	assert col.eff == want
	// With neither end a condenser or a reboiler, all of them.
	a := case_named('absorber_k')
	bare := new_column(a.column.fluid, Config{
		...a.column.config
		efficiency: 0.5
	})!
	assert bare.eff == []f64{len: a.column.n, init: 0.5}
}

// What rises into a bottom tray with no reboiler below it: its feeds' vapour, and with
// none of that the tray is an equilibrium one, and the column says so.
fn test_what_rises_into_the_bottom_tray() {
	a := case_named('absorber_k')
	cfg := a.column.config
	gas := cfg.feeds.filter(it.stage == a.column.n)[0]
	total := sum(gas.flows)
	col := new_column(a.column.fluid, Config{
		...cfg
		efficiency: 0.5
	})!
	assert col.warnings.len == a.column.warnings.len
	for k, i in col.active {
		assert math.abs(col.rises[k] - gas.flows[i] / total) <= 1e-15
	}
	// Its oil fed there instead, and the gas a stage up.
	turned := new_column(a.column.fluid, Config{
		...cfg
		efficiency: 0.5
		feeds:      cfg.feeds.map(Feed{
			...it
			stage: if it.stage == a.column.n { it.stage - 1 } else { a.column.n }
		})
	})!
	assert turned.eff[turned.n - 1] == 1.0 && turned.eff[turned.n - 2] == 0.5
	assert turned.rises.len == 0
	assert turned.warnings.last() == "no vapour rises into stage 6, the bottom one, so it's an equilibrium stage and not one of its efficiency"
}

// A tray's own check in ln f's place, and in the liquid's stability's: a T moved by 1e-6
// K, and an efficiency that isn't the answer's.
fn test_check_refuses_a_trays_defects() {
	mc := tray_cases()[0]
	mut x := mc.x.clone()
	x[mc.column.t_at(4)] += 1e-6
	why := fn (col Column, x []f64, u []f64) CheckError {
		col.check(x, u) or { return err as CheckError }
		panic('passed')
	}
	moved := why(mc.column, x, mc.u)
	assert moved.stage == 5 && moved.reason.contains("isn't what an efficiency of 0.7 gives"), moved.msg()
	other := new_column(mc.column.fluid, Config{
		...mc.column.config
		efficiencies: [Efficiency{2, 5, 0.7}, Efficiency{6, 6, 0.70001}, Efficiency{7, 7, 0.7}]
	})!
	off := why(other, mc.x, mc.u)
	assert off.stage == 6 && off.reason.contains('an efficiency of 0.70001 gives'), off.msg()
}

// A liquid that would split in two is refused on a tray with an efficiency too, though
// one a little past its bubble point isn't: Margules' A = 3 at x = ½, the vapour rising
// into the tray leaner in the first than the one in equilibrium.
fn test_check_refuses_two_liquids_on_a_tray() {
	for a in [3.0, 1.0] {
		m := idealised.Alpha{
			comps:    idealised.components(2)
			alpha:    [1.2, 1.0]
			a:        10.0
			b:        3500.0
			p_ref:    1e5
			margules: a
		}
		fluid := thermo.new_phase_fluid(m, idealised.gases(2, 0.0))!
		t := numeric.bisect(idealised.BubbleGap{ fluid: fluid, x: [0.5, 0.5] }, 250.0, 450.0)!
		equal, x := one_stage(fluid, t, [0.5, 0.5])
		// The tray at 50 %, what rises to it the composition that leaves its vapour as it
		// is: its own.
		y := [x[equal.v_at(0, 0)] / 50.0, x[equal.v_at(0, 1)] / 50.0]
		col := Column{
			...equal
			eff:   [0.5]
			rises: y
		}
		if a == 1.0 {
			col.check(x, [])!
			continue
		}
		col.check(x, []) or {
			e := err as CheckError
			assert e.stage == 1 && e.reason.contains('split'), err.msg()
			continue
		}
		assert false, 'two liquids on a tray passed'
	}
}
